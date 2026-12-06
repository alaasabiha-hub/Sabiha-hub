import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from local_backup_schedule import run_job


class LocalBackupScheduleTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.status = self.root / "local-status.json"
        self.status.write_text(json.dumps({"API_URL": "http://127.0.0.1:54321"}))
        os.chmod(self.status, 0o600)
        self.backups = self.root / "backups"
        self.key = self.root / "private" / "backup.key"
        self.state = self.root / "private" / "schedule.json"
        self.config = {
            "enabled": True,
            "status_file": str(self.status),
            "backup_dir": str(self.backups),
            "key_file": str(self.key),
            "state_file": str(self.state),
            "docker": "/usr/bin/docker",
        }

    def tearDown(self):
        self.temp.cleanup()

    def test_only_local_service_is_accepted_before_a_backup_command(self):
        self.status.write_text(json.dumps({"API_URL": "https://prod.example.test"}))
        called = False

        def runner(*_args, **_kwargs):
            nonlocal called
            called = True

        with patch.dict(os.environ, {"DOCKER_HOST": "unix:///tmp/docker.sock"}):
            with self.assertRaises(ValueError):
                run_job(self.config, runner=runner)
        self.assertFalse(called)

    def test_disabled_schedule_does_not_run_and_preserves_existing_files(self):
        self.config["enabled"] = False
        self.backups.mkdir()
        preserved = self.backups / "important.enc"
        preserved.write_bytes(b"preserve")
        with patch.dict(os.environ, {"DOCKER_HOST": "unix:///tmp/docker.sock"}):
            with self.assertRaises(ValueError):
                run_job(self.config, runner=lambda *_a, **_k: self.fail("must not run"))
        self.assertTrue(preserved.exists())

    def test_success_records_private_nonsecret_evidence_without_pruning(self):
        self.backups.mkdir()
        preserved = self.backups / "older-important.enc"
        preserved.write_bytes(b"preserve")
        old_archive = self.backups / "sabiha-local-20200101T000000Z-a1b2c3.enc"
        old_archive.write_bytes(b"encrypted")
        old_time = 1_600_000_000
        os.utime(old_archive, (old_time, old_time))

        def runner(_command, **_kwargs):
            archive = self.backups / "sabiha-local-20261125T023000Z-a1b2c3.enc"
            archive.write_bytes(b"encrypted")
            os.chmod(archive, 0o600)
            return type("Completed", (), {
                "returncode": 0,
                "stdout": json.dumps({
                    "encrypted_file": archive.name,
                    "encrypted_bytes": archive.stat().st_size,
                    "storage_objects": 2,
                    "restore_verified": True,
                    "complete_storage_restore_verified": False,
                }),
            })()

        with patch.dict(os.environ, {"DOCKER_HOST": "unix:///tmp/docker.sock"}):
            result = run_job(self.config, runner=runner)
        self.assertEqual(result["state"], "completed")
        self.assertTrue(preserved.exists())
        self.assertTrue(self.state.exists())
        self.assertEqual(self.state.stat().st_mode & 0o777, 0o600)
        self.assertNotIn("SERVICE_ROLE_KEY", self.state.read_text())
        state = json.loads(self.state.read_text())
        self.assertFalse(state["retention_review"]["automatic_deletion"])
        self.assertIn(old_archive.name, state["retention_review"]["expired_archive_review_names"])
        self.assertTrue(old_archive.exists())


if __name__ == "__main__":
    unittest.main()
