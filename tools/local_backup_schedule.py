"""Run one scheduled encrypted backup against the local Supabase stack only.

This is an OS-scheduler entry point, not a background daemon. It never deletes
archives, stores secrets, or accepts a hosted Supabase URL.
"""
from __future__ import annotations

import argparse
import fcntl
import json
import os
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from urllib.parse import urlsplit


def _private_json_write(path: Path, value: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    fd, temp_name = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    try:
        os.fchmod(fd, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as stream:
            json.dump(value, stream, ensure_ascii=False, indent=2)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temp_name, path)
        os.chmod(path, 0o600)
    finally:
        if os.path.exists(temp_name):
            os.unlink(temp_name)


def _validate_config(config: dict) -> tuple[Path, Path, Path, str, Path]:
    if config.get("enabled") is not True:
        raise ValueError("Scheduled backup is disabled in the local config.")
    status_file = Path(os.path.expanduser(str(config["status_file"]))).resolve()
    backup_dir = Path(os.path.expanduser(str(config["backup_dir"]))).resolve()
    key_file = Path(os.path.expanduser(str(config["key_file"]))).resolve()
    state_file = Path(os.path.expanduser(str(config["state_file"]))).resolve()
    docker = str(config["docker"])
    status = json.loads(status_file.read_text(encoding="utf-8"))
    endpoint = urlsplit(str(status.get("API_URL", "")))
    if endpoint.hostname != "127.0.0.1":
        raise ValueError("Only the isolated local Supabase endpoint is allowed.")
    if not os.environ.get("DOCKER_HOST", "").startswith("unix://"):
        raise ValueError("A local Unix-socket Docker context is required.")
    if key_file.is_relative_to(backup_dir):
        raise ValueError("Keep the encryption key outside the archive directory.")
    if state_file.is_relative_to(backup_dir):
        raise ValueError("Keep scheduler state outside the archive directory.")
    if not Path(docker).is_absolute():
        raise ValueError("Use an absolute Docker executable path.")
    return status_file, backup_dir, key_file, docker, state_file


def _retention_review(backup_dir: Path, retention_days: int) -> dict:
    if not 1 <= retention_days <= 3650:
        raise ValueError("Retention review period must be 1–3650 days.")
    cutoff = time.time() - retention_days * 86400
    candidates = sorted(
        path.name for path in backup_dir.glob("sabiha-local-*.enc")
        if path.is_file() and path.stat().st_mtime < cutoff
    )
    return {
        "retention_days_report_only": retention_days,
        "expired_archive_review_count": len(candidates),
        "expired_archive_review_names": candidates[:100],
        "automatic_deletion": False,
    }


def run_job(config: dict, runner=subprocess.run) -> dict:
    status_file, backup_dir, key_file, docker, state_file = _validate_config(config)
    state_file.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    lock_path = state_file.with_suffix(state_file.suffix + ".lock")
    lock_path.touch(mode=0o600, exist_ok=True)
    os.chmod(lock_path, 0o600)
    with lock_path.open("r+") as lock:
        try:
            fcntl.flock(lock.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return {"state": "skipped", "reason": "another_backup_job_is_running"}
        command = [
            sys.executable,
            str(Path(__file__).with_name("local_backup.py")),
            "--status", str(status_file),
            "--backup-dir", str(backup_dir),
            "--key-file", str(key_file),
            "--docker", docker,
        ]
        completed = runner(
            command,
            check=False,
            capture_output=True,
            text=True,
            timeout=int(config.get("timeout_seconds", 900)),
            env=os.environ.copy(),
        )
        now = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
        if completed.returncode != 0:
            result = {
                "state": "failed",
                "completed_utc": now,
                "error": "local_backup_command_failed",
                "exit_code": int(completed.returncode),
            }
        else:
            try:
                evidence = json.loads(completed.stdout.strip().splitlines()[-1])
                filename = str(evidence["encrypted_file"])
                if Path(filename).name != filename or not filename.endswith(".enc"):
                    raise ValueError("unexpected archive name")
                archive = backup_dir / filename
                if not archive.is_file() or archive.stat().st_mode & 0o077:
                    raise ValueError("archive missing or permissions are not private")
                result = {
                    "state": "completed",
                    "completed_utc": now,
                    "encrypted_file": filename,
                    "encrypted_bytes": int(evidence["encrypted_bytes"]),
                    "storage_objects": int(evidence["storage_objects"]),
                    "restore_verified": evidence.get("restore_verified") is True,
                    "complete_storage_restore_verified": evidence.get(
                        "complete_storage_restore_verified"
                    ) is True,
                }
            except (KeyError, IndexError, TypeError, ValueError, json.JSONDecodeError):
                result = {
                    "state": "failed",
                    "completed_utc": now,
                    "error": "backup_evidence_invalid",
                }
        result["retention_review"] = _retention_review(
            backup_dir, int(config.get("retention_days_report_only", 90))
        )
        _private_json_write(state_file, result)
        return result


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", type=Path, required=True)
    args = parser.parse_args()
    try:
        config = json.loads(args.config.expanduser().read_text(encoding="utf-8"))
        result = run_job(config)
        print(json.dumps(result, ensure_ascii=False))
        return 0 if result["state"] in {"completed", "skipped"} else 1
    except Exception as error:
        # Avoid printing exception payloads, which can contain local paths.
        print(json.dumps({"state": "failed", "error": type(error).__name__}))
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
