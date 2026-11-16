#!/usr/bin/env python3
"""A provider stub that misbehaves on purpose, one scenario per port.

Scenarios exist so the resilience rules have a failing case before they have an
implementation. Every request is logged with a timestamp, so the *number* of requests
and the *gap* between them are measurable rather than assumed.

    provider-stub.py --port 8901 --scenario retry-after-3
    provider-stub.py --port 8902 --scenario nested-error
    provider-stub.py --port 8903 --scenario huge
    provider-stub.py --port 8904 --scenario ok

Scenarios
    ok             200, one valid analysis, always
    retry-after-3  first request 429 + Retry-After: 3, then 200
    retry-after-long  first request 429 + Retry-After: 3600, then 200
    nested-error   first 500, second 200 with finish_reason "length" (truncated),
                   third 200 valid — three different retry layers in one run
    huge           200 with a 50 MB body that still parses
    bad-json       200 with a body that is not JSON
    slow           200 with a valid body after --delay seconds (default 100): the reply
                   arrives *after* the run's 90 s deadline, so the transfer has to be
                   abandoned rather than accepted late
"""
import argparse
import json
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ANALYSIS = json.dumps({
    "summary": "provider resilience probe",
    "quality_score": 7,
    "confidence": 0.6,
    "findings": [],
    "recommendations": [],
})

STATE = {"count": 0}


def reply(content, finish="stop"):
    return json.dumps({
        "choices": [{"index": 0,
                     "message": {"role": "assistant", "content": content},
                     "finish_reason": finish}],
        "usage": {"prompt_tokens": 10, "completion_tokens": 10},
    }).encode()


def make_handler(scenario, log_path, delay):
    class Handler(BaseHTTPRequestHandler):
        def do_POST(self):
            length = int(self.headers.get("content-length") or 0)
            body = self.rfile.read(length)
            STATE["count"] += 1
            n = STATE["count"]
            with open(log_path, "a") as fh:
                fh.write(f"{time.time():.3f} request={n} path={self.path} bytes={len(body)}\n")

            status, payload, extra = 200, reply(ANALYSIS), {}

            if scenario == "retry-after-3" and n == 1:
                status, payload = 429, b'{"error":"slow down"}'
                extra["Retry-After"] = "3"
            elif scenario == "retry-after-long" and n == 1:
                status, payload = 429, b'{"error":"slow down"}'
                extra["Retry-After"] = "3600"
            elif scenario == "nested-error" and n == 1:
                status, payload = 500, b'{"error":"server"}'
            elif scenario == "nested-error" and n == 2:
                # Truncated with no content: the app raises `.truncated` and retries with a
                # bigger budget — a third request, from a different retry layer than the
                # transport retry that already fired on the 500.
                payload = reply("", finish="length")
            elif scenario == "huge":
                payload = reply(ANALYSIS + " " + ("x" * (50 * 1024 * 1024)))
            elif scenario == "bad-json":
                payload = b"<html>not json at all</html>"
            elif scenario == "slow":
                time.sleep(delay)
                with open(log_path, "a") as fh:
                    fh.write(f"{time.time():.3f} answered request={n} after={delay:.0f}s\n")

            try:
                self.send_response(status)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(payload)))
                for key, value in extra.items():
                    self.send_header(key, value)
                self.end_headers()
                self.wfile.write(payload)
            except (BrokenPipeError, ConnectionResetError):
                with open(log_path, "a") as fh:
                    fh.write(f"{time.time():.3f} client-gone request={n}\n")

        def log_message(self, *args):
            pass

    return Handler


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, required=True)
    parser.add_argument("--scenario", required=True)
    parser.add_argument("--delay", type=float, default=100.0)
    args = parser.parse_args()
    log_path = f"/tmp/provider-stub-{args.port}.log"
    open(log_path, "w").close()
    ThreadingHTTPServer(("127.0.0.1", args.port),
                        make_handler(args.scenario, log_path, args.delay)).serve_forever()


if __name__ == "__main__":
    main()
