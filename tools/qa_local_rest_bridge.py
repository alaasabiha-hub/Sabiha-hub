#!/usr/bin/env python3
"""Loopback-only bridge for the isolated QA loyalty HTTP test.

Run inside the existing local Supabase Docker network and publish only to
127.0.0.1:54391. The bridge exposes exactly two read/seal RPC paths, forwards
the caller's bearer session to local PostgREST, and never logs request headers
or bodies. It must not be deployed or pointed at a hosted Supabase project.
"""

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen


UPSTREAM = "http://rest:3000"
ALLOWED_PATHS = {
    "/rpc/seal_cashier_loyalty_draft",
    "/rpc/get_cashier_loyalty_draft_intent",
}
MAX_BODY_BYTES = 64 * 1024
FORWARDED_HEADERS = (
    "Authorization",
    "apikey",
    "Content-Type",
    "Accept",
    "Accept-Profile",
    "Content-Profile",
    "Prefer",
    "X-Client-Info",
)
RETURNED_HEADERS = ("Content-Type", "Content-Range", "Cache-Control")


class Handler(BaseHTTPRequestHandler):
    server_version = "SabihaQaLocalBridge/1.0"

    def do_POST(self) -> None:
        if self.path not in ALLOWED_PATHS:
            self.send_error(404)
            return

        try:
            content_length = int(self.headers.get("Content-Length", "-1"))
        except ValueError:
            self.send_error(400)
            return
        if content_length < 0 or content_length > MAX_BODY_BYTES:
            self.send_error(413)
            return

        body = self.rfile.read(content_length)
        headers = {
            name: value
            for name in FORWARDED_HEADERS
            if (value := self.headers.get(name)) is not None
        }
        request = Request(
            UPSTREAM + self.path,
            data=body,
            headers=headers,
            method="POST",
        )
        try:
            with urlopen(request, timeout=15) as response:
                self._relay(response.status, response.headers, response.read())
        except HTTPError as error:
            self._relay(error.code, error.headers, error.read())
        except (TimeoutError, URLError):
            self.send_error(502, "Local QA PostgREST unavailable")

    def _relay(self, status: int, headers, body: bytes) -> None:
        self.send_response(status)
        for name in RETURNED_HEADERS:
            value = headers.get(name)
            if value is not None:
                self.send_header(name, value)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self) -> None:
        self.send_error(405)

    def do_PUT(self) -> None:
        self.send_error(405)

    def do_PATCH(self) -> None:
        self.send_error(405)

    def do_DELETE(self) -> None:
        self.send_error(405)

    def log_message(self, _format: str, *_args) -> None:
        # Do not log bearer tokens, request bodies, or customer/session data.
        return


if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", 54391), Handler).serve_forever()
