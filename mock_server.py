#!/usr/bin/env python3
"""Mock upstream server — echoes the received path so we can verify strip_path."""
from http.server import HTTPServer, BaseHTTPRequestHandler
import json
import os

SERVICE_NAME = os.environ.get("SERVICE_NAME", "mock-service")
PORT = int(os.environ.get("PORT", 8080))


class MockHandler(BaseHTTPRequestHandler):
    def handle_request(self):
        # This log line is what proves strip_path is working:
        # if you see /v1/service-x here, the env prefix was correctly stripped.
        print(f"[{SERVICE_NAME}] {self.command} {self.path}", flush=True)

        body = json.dumps(
            {
                "service": SERVICE_NAME,
                "received_path": self.path,
                "method": self.command,
            },
            indent=2,
        ).encode()

        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    do_GET = do_POST = do_PUT = do_DELETE = handle_request

    def log_message(self, fmt, *args):
        pass  # suppress default access log; we print our own in handle_request


print(f"[{SERVICE_NAME}] Listening on :{PORT}", flush=True)
HTTPServer(("0.0.0.0", PORT), MockHandler).serve_forever()
