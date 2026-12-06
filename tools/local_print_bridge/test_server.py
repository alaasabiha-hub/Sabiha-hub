import base64
import http.client
import json
import tempfile
import threading
import unittest
from http.server import ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlencode

from server import PrintBridge, handler_for


class BridgeSafetyTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.calls = []
        config = {
            "token": "qa-test-only-token-that-is-long-enough-123456",
            "allowed_origins": [
                "http://127.0.0.1:8768",
                "http://127.0.0.1:8769",
            ],
            "printers": {
                "Star_TSP100III": {
                    "queue": "Star_TSP100III",
                    "papers": ["58", "80", "A4"],
                    "options": ["scaling=100", "PageCutType=1"],
                }
            },
        }
        self.bridge = PrintBridge(
            config,
            Path(self.tmp.name) / "jobs.sqlite3",
            lambda *args: self.calls.append(args) or "queued job",
        )
        # Synthetic single-page 80 mm receipt (72 x 287 mm); never submitted
        # to the real local queue by these tests.
        pdf_80 = b"%PDF-1.7\n1 0 obj << /Type /Page /MediaBox [0 0 204.09449 813.54331] >> endobj\n"
        self.request = {
            "job_id": "server-claim-123",
            "printer_id": "Star_TSP100III",
            "paper": "80",
            "document_name": "QA invoice preview",
            "pdf_base64": base64.b64encode(pdf_80).decode(),
        }

    def tearDown(self):
        self.tmp.cleanup()

    def test_accepted_job_is_never_spooled_twice(self):
        self.assertEqual(self.bridge.submit(self.request)[0], 202)
        options = self.calls[0][2]
        self.assertIn("scaling=100", options)
        self.assertIn("PageCutType=1", options)
        self.assertIn("PageSize=Custom.72x287.0mm", options)
        self.assertIn("PageType=0Variable", options)
        self.assertIn("print-scaling=none", options)
        status, body = self.bridge.submit(self.request)
        self.assertEqual(status, 200)
        self.assertTrue(body["duplicate"])
        self.assertEqual(len(self.calls), 1)

    def test_uncertain_spool_result_is_not_retried(self):
        def uncertain(*_):
            self.calls.append(True)
            raise TimeoutError()

        self.bridge.submitter = uncertain
        self.assertEqual(self.bridge.submit(self.request)[0], 503)
        self.assertEqual(self.bridge.submit(self.request)[0], 409)
        self.assertEqual(len(self.calls), 1)

    def test_printer_allowlist_and_job_payload_binding(self):
        bad = dict(self.request, printer_id="other-queue")
        self.assertEqual(self.bridge.submit(bad)[0], 403)
        self.assertEqual(len(self.calls), 0)
        self.bridge.submit(self.request)
        changed_pdf = b"%PDF-1.7\n% different content\n1 0 obj << /Type /Page /MediaBox [0 0 204.09449 813.54331] >> endobj\n"
        changed = dict(self.request, pdf_base64=base64.b64encode(changed_pdf).decode())
        self.assertEqual(self.bridge.submit(changed)[0], 409)
        self.assertEqual(len(self.calls), 1)

    def test_58mm_roll_uses_driver_media_width_without_scaling_the_48mm_pdf(self):
        pdf_58 = b"%PDF-1.7\n1 0 obj << /Type /Page /MediaBox [0 0 144 813.54331] >> endobj\n"
        request = dict(self.request, job_id="qa-58", paper="58",
                       pdf_base64=base64.b64encode(pdf_58).decode())
        self.assertEqual(self.bridge.submit(request)[0], 202)
        options = self.calls[0][2]
        # The PDF uses the 50.8 mm PPD media box with its content centered in
        # the 48 mm printable area. CUPS must preserve 1:1 scale.
        self.assertIn("PageSize=Custom.50.8x287.0mm", options)
        self.assertIn("PageType=0Variable", options)
        self.assertIn("print-scaling=none", options)

    def test_short_80mm_receipt_uses_its_actual_length_instead_of_fixed_200mm(self):
        short_pdf = b"%PDF-1.7\n1 0 obj << /Type /Page /MediaBox [0 0 204.09449 300] >> endobj\n"
        request = dict(self.request, job_id="qa-short-80", pdf_base64=base64.b64encode(short_pdf).decode())
        self.assertEqual(self.bridge.submit(request)[0], 202)
        options = self.calls[0][2]
        self.assertIn("PageSize=Custom.72x106.0mm", options)
        self.assertNotIn("PageSize=X72MMY200MM", options)
        self.assertIn("PageType=0Variable", options)
        self.assertIn("print-scaling=none", options)

    def test_a4_keeps_standard_page_size_and_mixed_roll_mismatch_fails_closed(self):
        pdf_a4 = b"%PDF-1.7\n1 0 obj << /Type /Page /MediaBox [0 0 595.276 841.89] >> endobj\n"
        self.bridge.config["printers"]["Star_TSP100III"]["papers"].append("A4")
        a4_request = dict(self.request, job_id="qa-a4", paper="A4",
                          pdf_base64=base64.b64encode(pdf_a4).decode())
        self.assertEqual(self.bridge.submit(a4_request)[0], 202)
        self.assertIn("PageSize=A4", self.calls[0][2])
        self.assertIn("print-scaling=none", self.calls[0][2])

        bad_width = b"%PDF-1.7\n1 0 obj << /Type /Page /MediaBox [0 0 136 813] >> endobj\n"
        invalid = dict(self.request, job_id="qa-width-mismatch",
                       pdf_base64=base64.b64encode(bad_width).decode())
        self.assertEqual(self.bridge.submit(invalid)[0], 400)

    def test_device_settings_are_stored_per_local_device_and_branch(self):
        branch = "22222222-2222-4222-8222-222222222222"
        profile = "11111111-1111-4111-8111-111111111111"
        initial = self.bridge.read_device_settings(branch)
        self.assertIsNone(initial["profile_id"])
        self.assertEqual(initial["device_identifier"], "Star_TSP100III")
        self.assertEqual(initial["papers"], ["58", "80", "A4"])
        self.assertFalse(initial["auto_print"])

        self.bridge.save_device_settings({
            "branch_id": branch,
            "profile_id": profile,
            "device_identifier": "Star_TSP100III",
            "paper": "80",
            "direct": True,
            "auto_print": True,
        })
        saved = self.bridge.read_device_settings(branch)
        self.assertEqual(saved["profile_id"], profile)
        self.assertEqual(saved["device_identifier"], "Star_TSP100III")
        self.assertEqual(saved["paper"], "80")
        self.assertTrue(saved["direct"])
        self.assertTrue(saved["auto_print"])

        for invalid in [
            {"branch_id": "bad", "profile_id": profile,
             "device_identifier": "Star_TSP100III", "paper": "80",
             "direct": True, "auto_print": False},
            {"branch_id": branch, "profile_id": profile,
             "device_identifier": "other-queue", "paper": "80",
             "direct": True, "auto_print": False},
            {"branch_id": branch, "profile_id": profile,
             "device_identifier": "Star_TSP100III", "paper": "72x200",
             "direct": True, "auto_print": False},
        ]:
            with self.assertRaises(ValueError):
                self.bridge.save_device_settings(invalid)

    def test_device_settings_http_bootstrap_is_qa_origin_scoped_and_authenticated_for_writes(self):
        server = ThreadingHTTPServer(("127.0.0.1", 0), handler_for(self.bridge))
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        self.addCleanup(thread.join, 2)
        port = server.server_port
        branch = "22222222-2222-4222-8222-222222222222"
        profile = "11111111-1111-4111-8111-111111111111"

        def request(method, path, origin, body=None, token=None):
            conn = http.client.HTTPConnection("127.0.0.1", port, timeout=2)
            headers = {"Origin": origin}
            if body is not None:
                headers["Content-Type"] = "application/json"
                headers["Content-Length"] = str(len(body))
            if token is not None:
                headers["Authorization"] = f"Bearer {token}"
            conn.request(method, path, body=body, headers=headers)
            response = conn.getresponse()
            payload = response.read()
            result = response.status, dict(response.getheaders()), payload
            conn.close()
            return result

        query = "/v1/device-settings?" + urlencode({"branch_id": branch})
        for origin in self.bridge.config["allowed_origins"]:
            status, headers, payload = request("GET", query, origin)
            self.assertEqual(status, 200)
            self.assertEqual(headers["Access-Control-Allow-Origin"], origin)
            self.assertEqual(json.loads(payload)["endpoint"], "http://127.0.0.1:49321")

        status, _, _ = request("GET", query, "http://127.0.0.1:8770")
        self.assertEqual(status, 403)

        body = json.dumps({
            "branch_id": branch,
            "profile_id": profile,
            "device_identifier": "Star_TSP100III",
            "paper": "80",
            "direct": True,
            "auto_print": False,
        }).encode()
        status, _, _ = request("POST", "/v1/device-settings",
                               "http://127.0.0.1:8768", body, "wrong-token")
        self.assertEqual(status, 401)
        status, _, payload = request("POST", "/v1/device-settings",
                                     "http://127.0.0.1:8769", body,
                                     self.bridge.config["token"])
        self.assertEqual(status, 200)
        self.assertTrue(json.loads(payload)["saved"])
        self.assertEqual(self.bridge.read_device_settings(branch)["paper"], "80")
        # Device-settings writes only persist configuration; they never enqueue
        # or print anything.
        self.assertEqual(self.calls, [])


if __name__ == "__main__":
    unittest.main()
