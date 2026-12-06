#!/usr/bin/env python3
"""Loopback-only, authenticated CUPS bridge for Sabiha Hub cashier QA.

This service never handles invoice/payment data. It accepts an already-created
PDF print job, enforces an origin/queue/paper allowlist, and submits it once to
the local OS queue. Unknown spool outcomes are never retried automatically.
"""

from __future__ import annotations

import argparse
import base64
from contextlib import closing
import hashlib
import hmac
import json
import math
import os
import re
import secrets
import sqlite3
import subprocess
import threading
from urllib.parse import parse_qs, urlsplit
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any

MAX_PDF = 10 * 1024 * 1024
POINTS_PER_MM = 72.0 / 25.4
JOB_ID = re.compile(r"^[A-Za-z0-9_-]{1,160}$")
QUEUE = re.compile(r"^[A-Za-z0-9_.-]{1,128}$")
OPTION = re.compile(r"^[A-Za-z][A-Za-z0-9_-]{0,48}=[A-Za-z0-9_.-]{1,80}$")
MEDIA_BOX = re.compile(
    rb"/MediaBox\s*\[\s*(-?[0-9]+(?:\.[0-9]+)?)\s+"
    rb"(-?[0-9]+(?:\.[0-9]+)?)\s+(-?[0-9]+(?:\.[0-9]+)?)\s+"
    rb"(-?[0-9]+(?:\.[0-9]+)?)\s*\]"
)
PAGE_OBJECT = re.compile(rb"/Type\s*/Page\b")
BRANCH_ID = re.compile(
    r"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"
)
PROFILE_ID = BRANCH_ID


def cups_media_options(pdf: bytes, paper: str) -> list[str]:
    """Pin each job to the PDF's actual page size so CUPS cannot fit it to
    the printer's fixed 72x200 mm default roll.  These PDFs come from the app's
    invoice builder; malformed or mismatched page geometry fails closed.
    """
    boxes = MEDIA_BOX.findall(pdf)
    pages = PAGE_OBJECT.findall(pdf)
    if not boxes or len(boxes) != len(pages):
        raise ValueError("invoice PDF page geometry unavailable")

    dimensions = []
    for box in boxes:
        x0, y0, x1, y1 = (float(part) for part in box)
        width_pt, height_pt = x1 - x0, y1 - y0
        if not math.isfinite(width_pt) or not math.isfinite(height_pt):
            raise ValueError("invalid invoice PDF page geometry")
        dimensions.append((width_pt, height_pt))

    if paper == "A4":
        expected = (595.276, 841.89)
        if any(
            abs(width - expected[0]) > 1.5 or abs(height - expected[1]) > 1.5
            for width, height in dimensions
        ):
            raise ValueError("A4 profile requires A4 invoice pages")
        return ["PageSize=A4", "print-scaling=none"]

    # The Star PPD represents its nominal 58 mm roll as a 50.8 mm media box,
    # while its 80 mm roll uses a 72 mm media box. The PDF uses that same
    # media width and keeps content inside the printable area at 100%.
    expected_pdf_width_mm = {"58": 50.8, "80": 72.0}.get(paper)
    roll_media_width_mm = {"58": 50.8, "80": 72.0}.get(paper)
    if expected_pdf_width_mm is None or roll_media_width_mm is None or len(dimensions) != 1:
        raise ValueError("thermal profile requires one supported receipt page")
    width_pt, height_pt = dimensions[0]
    width_mm = width_pt / POINTS_PER_MM
    height_mm = height_pt / POINTS_PER_MM
    if (
        abs(width_mm - expected_pdf_width_mm) > 0.25
        or height_mm < 45
        or height_mm > 2000
    ):
        raise ValueError("invoice PDF dimensions do not match selected roll")

    # Star's PPD accepts Custom.WIDTHxHEIGHT in millimeters, up to 72 x 2000.
    # Round the length upward to the next half millimeter, preserving 100% scale.
    media_height_mm = math.ceil(height_mm * 2 - 1e-5) / 2
    media = f"Custom.{roll_media_width_mm:g}x{media_height_mm:.1f}mm"
    return [
        f"PageSize={media}",
        "PageType=0Variable",
        "print-scaling=none",
    ]


def load_config(path: Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    token = value.get("token")
    origins = value.get("allowed_origins")
    printers = value.get("printers")
    if not isinstance(token, str) or len(token) < 32 or len(token) > 512:
        raise ValueError("config token must contain 32..512 characters")
    def valid_origin(origin: Any) -> bool:
        if not isinstance(origin, str):
            return False
        parsed = urlsplit(origin)
        return (
            parsed.scheme in {"http", "https"}
            and bool(parsed.hostname)
            and parsed.username is None
            and parsed.password is None
            and parsed.path == ""
            and parsed.query == ""
            and parsed.fragment == ""
            and "*" not in origin
        )

    if not isinstance(origins, list) or not origins or any(not valid_origin(origin) for origin in origins):
        raise ValueError("configure exact cashier origins")
    if not isinstance(printers, dict) or not printers:
        raise ValueError("configure at least one local printer queue")
    for printer_id, record in printers.items():
        if not isinstance(printer_id, str) or not isinstance(record, dict):
            raise ValueError("invalid printer map")
        queue = record.get("queue")
        papers = record.get("papers")
        options = record.get("options", [])
        if not isinstance(queue, str) or not QUEUE.fullmatch(queue):
            raise ValueError("invalid CUPS queue name")
        if not isinstance(papers, list) or not papers or not set(papers) <= {"58", "80", "A4"}:
            raise ValueError("papers must be a non-empty subset of 58, 80, A4")
        if not isinstance(options, list) or any(
            not isinstance(option, str) or not OPTION.fullmatch(option)
            for option in options
        ):
            raise ValueError("invalid fixed CUPS options")
    return value


def initialize(path: Path, origin: str, printer_id: str, queue: str) -> None:
    if not QUEUE.fullmatch(queue) or not printer_id or len(printer_id) > 120:
        raise ValueError("invalid printer id or queue")
    value = {
        "token": secrets.token_urlsafe(36),
        "allowed_origins": [origin],
        "printers": {printer_id: {"queue": queue, "papers": ["58", "80", "A4"], "options": ["scaling=100", "PageCutType=1"]}},
    }
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, indent=2), encoding="utf-8")
    path.chmod(0o600)
    print(f"Created {path} (permissions 0600). Copy the token once into this cashier's device settings.")
    print(f"Pairing secret: {value['token']}")


class PrintBridge:
    def __init__(self, config: dict[str, Any], database: Path, submitter=None):
        self.config = config
        self.database = database
        self.submitter = submitter or self._cups_submit
        self.lock = threading.Lock()
        with closing(sqlite3.connect(self.database)) as db:
            db.execute("CREATE TABLE IF NOT EXISTS jobs (job_id TEXT PRIMARY KEY, digest TEXT NOT NULL, state TEXT NOT NULL, cups_job TEXT, error TEXT)")
            db.execute("""CREATE TABLE IF NOT EXISTS device_settings (
                branch_id TEXT PRIMARY KEY, profile_id TEXT, device_identifier TEXT,
                paper TEXT, direct INTEGER NOT NULL DEFAULT 1,
                auto_print INTEGER NOT NULL DEFAULT 0
            )""")
            db.commit()

    def read_device_settings(self, branch_id: str) -> dict[str, Any]:
        if not BRANCH_ID.fullmatch(branch_id):
            raise ValueError("invalid branch")
        with closing(sqlite3.connect(self.database)) as db:
            row = db.execute(
                "SELECT profile_id,device_identifier,paper,direct,auto_print "
                "FROM device_settings WHERE branch_id=?", (branch_id,)
            ).fetchone()
        if row:
            profile_id, device_identifier, paper, direct, auto_print = row
        else:
            device_identifier = next(iter(self.config["printers"]), None)
            profile_id = paper = None
            direct, auto_print = 1, 0
        printer = self.config["printers"].get(device_identifier, {})
        return {
            "version": 1,
            "branch_id": branch_id,
            "profile_id": profile_id,
            "device_identifier": device_identifier,
            "paper": paper,
            "direct": bool(direct),
            "auto_print": bool(auto_print),
            "endpoint": "http://127.0.0.1:49321",
            "bridge_token": self.config["token"],
            "papers": list(printer.get("papers", [])),
        }

    def save_device_settings(self, value: dict[str, Any]) -> None:
        branch_id = value.get("branch_id")
        profile_id = value.get("profile_id")
        device_identifier = value.get("device_identifier")
        paper = value.get("paper")
        direct = value.get("direct")
        auto_print = value.get("auto_print")
        if (
            not isinstance(branch_id, str) or not BRANCH_ID.fullmatch(branch_id)
            or not isinstance(profile_id, str) or not PROFILE_ID.fullmatch(profile_id)
            or not isinstance(device_identifier, str)
            or device_identifier not in self.config["printers"]
            or paper not in self.config["printers"][device_identifier]["papers"]
            or not isinstance(direct, bool) or not isinstance(auto_print, bool)
        ):
            raise ValueError("invalid device settings")
        with closing(sqlite3.connect(self.database)) as db:
            db.execute(
                """INSERT INTO device_settings
                (branch_id,profile_id,device_identifier,paper,direct,auto_print)
                VALUES(?,?,?,?,?,?) ON CONFLICT(branch_id) DO UPDATE SET
                profile_id=excluded.profile_id,
                device_identifier=excluded.device_identifier,
                paper=excluded.paper,direct=excluded.direct,
                auto_print=excluded.auto_print""",
                (branch_id, profile_id, device_identifier, paper, int(direct), int(auto_print)),
            )
            db.commit()

    def _cups_submit(self, queue: str, name: str, options: list[str], pdf: bytes) -> str:
        result = subprocess.run(
            ["lp", "-d", queue, "-t", name, *[arg for option in options for arg in ("-o", option)], "-"],
            input=pdf,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            timeout=25,
            check=True,
        )
        return result.stdout.decode("utf-8", "replace")[:500]

    def submit(self, request: dict[str, Any]) -> tuple[int, dict[str, Any]]:
        printer_id = request.get("printer_id")
        paper = request.get("paper")
        job_id = request.get("job_id")
        if not isinstance(job_id, str) or not JOB_ID.fullmatch(job_id):
            return 400, {"error": "invalid_job_id"}
        profile = self.config["printers"].get(printer_id) if isinstance(printer_id, str) else None
        if not profile or paper not in profile["papers"]:
            return 403, {"error": "printer_not_allowed_for_paper"}
        try:
            pdf = base64.b64decode(request.get("pdf_base64", ""), validate=True)
        except (ValueError, TypeError):
            return 400, {"error": "invalid_pdf_encoding"}
        if len(pdf) < 5 or len(pdf) > MAX_PDF or not pdf.startswith(b"%PDF-"):
            return 400, {"error": "invalid_pdf"}
        try:
            media_options = cups_media_options(pdf, paper)
        except (TypeError, ValueError, OverflowError):
            return 400, {"error": "invalid_invoice_page_geometry"}
        name = request.get("document_name")
        if not isinstance(name, str) or not name.strip() or len(name) > 240 or any(ord(c) < 32 for c in name):
            return 400, {"error": "invalid_document_name"}
        digest = hashlib.sha256(pdf).hexdigest()
        # Persist the lease before invoking CUPS. A retry after timeout/crash can
        # observe uncertainty but can never duplicate a potentially sent receipt.
        with self.lock, sqlite3.connect(self.database) as db:
            existing = db.execute("SELECT digest,state,cups_job FROM jobs WHERE job_id=?", (job_id,)).fetchone()
            if existing:
                if not hmac.compare_digest(existing[0], digest):
                    return 409, {"error": "job_id_payload_mismatch"}
                if existing[1] == "accepted":
                    return 200, {"accepted": True, "job_id": job_id, "duplicate": True}
                return 409, {"error": "submission_outcome_uncertain", "job_id": job_id}
            db.execute("INSERT INTO jobs(job_id,digest,state) VALUES(?,?, 'submitting')", (job_id, digest))
        try:
            options = [*profile.get("options", []), *media_options]
            output = self.submitter(profile["queue"], name, options, pdf)
            with sqlite3.connect(self.database) as db:
                db.execute("UPDATE jobs SET state='accepted',cups_job=? WHERE job_id=?", (str(output)[:500], job_id))
            return 202, {"accepted": True, "job_id": job_id, "duplicate": False}
        except Exception as error:
            with sqlite3.connect(self.database) as db:
                db.execute("UPDATE jobs SET state='unknown',error=? WHERE job_id=?", (type(error).__name__, job_id))
            return 503, {"error": "submission_outcome_uncertain", "job_id": job_id}


def handler_for(bridge: PrintBridge):
    class Handler(BaseHTTPRequestHandler):
        server_version = "SabihaQAPrintBridge/1"

        def _allowed_origin(self) -> str | None:
            origin = self.headers.get("Origin", "")
            host = self.headers.get("Host", "").lower()
            port = self.server.server_port
            return (
                origin
                if origin in bridge.config["allowed_origins"]
                and host in {f"127.0.0.1:{port}", f"localhost:{port}"}
                else None
            )

        def _cors(self, origin: str) -> None:
            self.send_header("Access-Control-Allow-Origin", origin)
            self.send_header("Vary", "Origin")
            self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
            self.send_header("Access-Control-Allow-Headers", "Authorization, Content-Type")
            self.send_header("Access-Control-Max-Age", "300")
            if self.headers.get("Access-Control-Request-Private-Network") == "true":
                self.send_header("Access-Control-Allow-Private-Network", "true")

        def _json(self, status: int, body: dict[str, Any], origin: str) -> None:
            payload = json.dumps(body, separators=(",", ":")).encode()
            self.send_response(status)
            self._cors(origin)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(payload)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(payload)

        def do_OPTIONS(self):
            origin = self._allowed_origin()
            if origin is None or self.path not in {
                "/v1/print-jobs", "/v1/device-settings"
            }:
                self.send_error(403)
                return
            self.send_response(204)
            self._cors(origin)
            self.end_headers()

        def do_GET(self):
            origin = self._allowed_origin()
            parsed = urlsplit(self.path)
            if origin is None or parsed.path != "/v1/device-settings":
                self.send_error(403)
                return
            query = parse_qs(parsed.query, keep_blank_values=True)
            branches = query.get("branch_id", [])
            if len(branches) != 1:
                self._json(400, {"error": "invalid_branch"}, origin)
                return
            try:
                settings = bridge.read_device_settings(branches[0])
            except ValueError:
                self._json(400, {"error": "invalid_branch"}, origin)
                return
            self._json(200, settings, origin)

        def do_POST(self):
            origin = self._allowed_origin()
            if origin is None or self.path not in {
                "/v1/print-jobs", "/v1/device-settings"
            }:
                self.send_error(403)
                return
            expected = "Bearer " + bridge.config["token"]
            if not hmac.compare_digest(self.headers.get("Authorization", ""), expected):
                self.send_error(401)
                return
            if self.headers.get("Content-Type", "").split(";", 1)[0].strip().lower() != "application/json":
                self.send_error(415)
                return
            try:
                length = int(self.headers.get("Content-Length", "-1"))
            except ValueError:
                length = -1
            limit = 8192 if self.path == "/v1/device-settings" else (MAX_PDF * 4 // 3 + 65536)
            if length < 1 or length > limit:
                self.send_error(413)
                return
            try:
                request = json.loads(self.rfile.read(length))
                if not isinstance(request, dict):
                    raise ValueError("object required")
                if self.path == "/v1/device-settings":
                    bridge.save_device_settings(request)
                    status, body = 200, {"saved": True}
                else:
                    status, body = bridge.submit(request)
            except ValueError:
                status, body = 400, {"error": "invalid_request"}
            except Exception:
                status, body = 400, {"error": "invalid_request"}
            self._json(status, body, origin)

        def log_message(self, *_args):
            return

    return Handler


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--config", type=Path, default=Path.home() / ".config/sabiha-print-qa/config.json")
    parser.add_argument("--database", type=Path, default=Path.home() / ".local/share/sabiha-print-qa/jobs.sqlite3")
    parser.add_argument("--init-origin")
    parser.add_argument("--printer-id")
    parser.add_argument("--queue")
    args = parser.parse_args()
    if args.init_origin:
        if not args.printer_id or not args.queue:
            parser.error("--init-origin requires --printer-id and --queue")
        initialize(args.config, args.init_origin, args.printer_id, args.queue)
        return
    config = load_config(args.config)
    args.database.parent.mkdir(parents=True, exist_ok=True)
    server = ThreadingHTTPServer(("127.0.0.1", 49321), handler_for(PrintBridge(config, args.database)))
    server.daemon_threads = True
    print("Sabiha QA print bridge listening on http://127.0.0.1:49321")
    server.serve_forever()


if __name__ == "__main__":
    main()
