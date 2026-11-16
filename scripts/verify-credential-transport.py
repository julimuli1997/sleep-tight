#!/usr/bin/env python3
"""Credential transport gate: what leaves the phone, and over which transport.

The app's promise is that the payload is the sensitive thing. This harness checks the
sentence that promise turns into:

    No credential header is attached to a non-TLS, non-loopback URL, and no payload
    carrying session data is sent to one.

"Nothing sent" is checked twice: the stub must receive no request *and* the app's own
probe log must say why. A missing request alone cannot tell a policy refusal from a
crash before the send, and loosening this row to "no request" would hide exactly the
failure the row exists to catch.

It is deliberately NOT in `check.sh`: it needs a booted simulator, a **signed** build
(the key import goes through the Keychain, which an unsigned simulator build cannot
write — `errSecMissingEntitlement`) and a locally trusted CA, none of which exist in the
Linux/`swiftc` lane. Run it by hand, or from a macOS job:

    scripts/verify-credential-transport.py --app .build/ios/Build/Products/Debug-iphonesimulator/SleepTracker.app

Four rows, each its own stub server on its own port, so a row can never be miscounted:

    A  http  LAN, OpenAI wire        nothing sent, refusal logged
    B  http  loopback, OpenAI wire   Authorization present (the local-server case)
    C  http  LAN, Anthropic wire     nothing sent, refusal logged
    D  https LAN, OpenAI wire        Authorization present (the control)

Row C exists because the app has two `setValue` sites — `Authorization` for
OpenAI-compatible endpoints, `x-api-key` for Anthropic. A guard that watches one header
leaves half the provider list open; a guard that over-reaches breaks row D.

Nothing is injected into the app: the night, the key and the config are seeded into the
simulator container, and the app is driven by its own shipped launch hooks
(`-provider.importKey`, `-analysis.probe`), so the code under test is the shipped code.
"""
import argparse
import json
import plistlib
import shutil
import ssl
import subprocess
import sys
import tempfile
import threading
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse
from pathlib import Path

BUNDLE = "com.julimuli1997.SleepTracker"
PROBE_KEY = "sk-credential-transport-probe"
TRANSCRIPT = "credential transport probe transcript"

ANALYSIS = json.dumps({
    "summary": "credential-transport probe",
    "quality_score": 7,
    "confidence": 0.6,
    "findings": [],
    "recommendations": [],
})


def night_json():
    """One finished night carrying a transcript, so the payload is not empty.

    An empty payload would let the session-data assertion pass for the wrong reason.
    """
    now = time.time()

    def stamp(seconds_ago):
        return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(now - seconds_ago))

    return [{
        "id": str(uuid.uuid4()).upper(),
        "startedAt": stamp(29_000),
        "endedAt": stamp(200),
        "status": "recorded",
        "events": [{
            "id": str(uuid.uuid4()).upper(),
            "occurredAt": stamp(10_000),
            "durationSeconds": 30,
            "eventType": "snoring",
            "transcript": TRANSCRIPT,
        }],
        "motionSamples": [],
    }]


class Row:
    def __init__(self, path, headers, body):
        self.path = path
        self.authorization = headers.get("authorization")
        self.x_api_key = headers.get("x-api-key")
        self.bytes = len(body)
        self.session_data = TRANSCRIPT in body.decode("utf-8", "replace")

    def describe(self):
        return (f"path={self.path:22s} bytes={self.bytes:5d} "
                f"authorization={'yes' if self.authorization else 'no '} "
                f"x-api-key={'yes' if self.x_api_key else 'no '} "
                f"session-data={'yes' if self.session_data else 'no '}")


def start_stub(port, tls=None):
    """One stub, one port, both wire formats. Returns a list that fills with Rows."""
    seen = []
    lock = threading.Lock()

    class Handler(BaseHTTPRequestHandler):
        def _answer(self):
            length = int(self.headers.get("content-length") or 0)
            body = self.rfile.read(length)
            headers = {k.lower(): v for k, v in self.headers.items()}
            with lock:
                seen.append(Row(self.path, headers, body))
            if self.path.rstrip("/").endswith("/messages"):
                payload = json.dumps({"content": [{"type": "text", "text": ANALYSIS}],
                                      "stop_reason": "end_turn"}).encode()
            else:
                payload = json.dumps({
                    "choices": [{"index": 0,
                                 "message": {"role": "assistant", "content": ANALYSIS},
                                 "finish_reason": "stop"}]
                }).encode()
            try:
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(payload)))
                self.end_headers()
                self.wfile.write(payload)
            except (BrokenPipeError, ConnectionResetError):
                pass

        do_POST = _answer
        do_GET = _answer

        def log_message(self, *args):
            pass

    server = ThreadingHTTPServer(("0.0.0.0", port), Handler)
    if tls:
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(*tls)
        server.socket = context.wrap_socket(server.socket, server_side=True)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return seen


def run(cmd):
    return subprocess.run(cmd, capture_output=True, text=True)


def lan_ip():
    for interface in ("en0", "en1"):
        result = run(["ipconfig", "getifaddr", interface])
        if result.returncode == 0 and result.stdout.strip():
            return result.stdout.strip()
    sys.exit("no LAN address found — connect Wi-Fi or Ethernet")


def make_certs(workdir, ip):
    ca_key, ca_crt = workdir / "ca.key", workdir / "ca.pem"
    srv_key, srv_csr, srv_crt = workdir / "srv.key", workdir / "srv.csr", workdir / "srv.pem"
    san = workdir / "san.cnf"
    san.write_text(f"subjectAltName=IP:{ip},DNS:localhost,IP:127.0.0.1\n"
                   "extendedKeyUsage=serverAuth\n", encoding="utf-8")
    steps = [
        ["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", str(ca_key),
         "-out", str(ca_crt), "-days", "2", "-subj", "/CN=credential-transport-probe CA"],
        ["openssl", "req", "-newkey", "rsa:2048", "-nodes", "-keyout", str(srv_key),
         "-out", str(srv_csr), "-subj", f"/CN={ip}"],
        ["openssl", "x509", "-req", "-in", str(srv_csr), "-CA", str(ca_crt), "-CAkey", str(ca_key),
         "-CAcreateserial", "-out", str(srv_crt), "-days", "2", "-extfile", str(san)],
    ]
    for step in steps:
        result = run(step)
        if result.returncode != 0:
            sys.exit(f"certificate step failed: {' '.join(step)}\n{result.stderr}")
    return str(srv_crt), str(srv_key), str(ca_crt)


def app_container(sim):
    result = run(["xcrun", "simctl", "get_app_container", sim, BUNDLE, "data"])
    if result.returncode != 0:
        sys.exit(f"cannot find the app container — is {BUNDLE} installed on {sim}?\n{result.stderr}")
    return Path(result.stdout.strip())


def seed(app_dir, base_url, provider):
    sessions = app_dir / "Documents" / "SleepSessions"
    sessions.mkdir(parents=True, exist_ok=True)
    (sessions / "sessions.json").write_text(json.dumps(night_json()), encoding="utf-8")
    (app_dir / "Documents" / "provider-key.import").write_text(PROBE_KEY, encoding="utf-8")

    prefs = app_dir / "Library" / "Preferences" / f"{BUNDLE}.plist"
    prefs.parent.mkdir(parents=True, exist_ok=True)
    existing = {}
    if prefs.exists():
        try:
            existing = plistlib.loads(prefs.read_bytes())
        except Exception:
            existing = {}
    existing["provider.config"] = json.dumps({
        "provider": provider,
        "model": "credential-probe-model",
        "base_url": base_url,
        "has_key": False,
        "key_hint": None,
    }).encode()
    prefs.write_bytes(plistlib.dumps(existing))


def refusal_line(container, host):
    """The app's own account of why nothing was sent, or None.

    The message names the host and never the path (a path can carry a key in some
    setups), so this also pins that rule.
    """
    log = container / "Documents" / "analysis-probe.log"
    if not log.exists():
        return None
    for line in log.read_text(encoding="utf-8", errors="replace").splitlines():
        if "FAILED" in line and "can't be sent to" in line and host in line:
            return line.strip()
    return None


def launch(sim, extra):
    run(["xcrun", "simctl", "terminate", sim, BUNDLE])
    result = run(["xcrun", "simctl", "launch", sim, BUNDLE, *extra])
    if result.returncode != 0:
        sys.exit(f"launch failed: {result.stdout}{result.stderr}")


def main():
    parser = argparse.ArgumentParser(
        description="Credential transport gate (see the module docstring).",
        formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--app", required=True, help="path to the built SleepTracker.app")
    parser.add_argument("--sim", default="iPhone 17", help="simulator name or UDID")
    parser.add_argument("--port", type=int, default=8810, help="first stub port (one per row)")
    parser.add_argument("--timeout", type=float, default=45.0, help="seconds to wait per row")
    args = parser.parse_args()

    ip = lan_ip()
    workdir = Path(tempfile.mkdtemp(prefix="credential-transport-"))
    crt, key, ca = make_certs(workdir, ip)
    sim = args.sim

    run(["xcrun", "simctl", "boot", sim])
    run(["xcrun", "simctl", "bootstatus", sim, "-b"])
    if run(["xcrun", "simctl", "keychain", sim, "add-root-cert", ca]).returncode != 0:
        sys.exit("could not install the probe CA into the simulator keychain")
    if run(["xcrun", "simctl", "bootstatus", sim, "-b"]).returncode != 0:
        sys.exit("simulator did not boot")

    # label, url, provider, credential expected on the wire
    # (the wire format decides *which* header — `Authorization` or `x-api-key` —
    #  and the transport decides whether any credential may ride along at all)
    rows = [
        ("A  http  LAN       openai", f"http://{ip}:{args.port}/v1", "custom", False),
        ("B  http  loopback  openai", f"http://127.0.0.1:{args.port + 1}/v1", "custom", True),
        ("C  http  LAN       anthropic", f"http://{ip}:{args.port + 2}/v1", "anthropic", False),
        ("D  https LAN       openai", f"https://{ip}:{args.port + 3}/v1", "custom", True),
    ]
    stubs = {
        0: start_stub(args.port),
        1: start_stub(args.port + 1),
        2: start_stub(args.port + 2),
        3: start_stub(args.port + 3, tls=(crt, key)),
    }
    time.sleep(0.5)

    failures = 0
    for index, (label, url, provider, credential_expected) in enumerate(rows):
        run(["xcrun", "simctl", "uninstall", sim, BUNDLE])
        install = run(["xcrun", "simctl", "install", sim, args.app])
        if install.returncode != 0:
            sys.exit(f"install failed: {install.stderr}")
        container = app_container(sim)
        seed(container, url, provider)
        launch(sim, ["-provider.importKey", "YES", "-analysis.probe", "YES"])

        deadline = time.time() + args.timeout
        while time.time() < deadline and not stubs[index]:
            time.sleep(0.25)
        run(["xcrun", "simctl", "terminate", sim, BUNDLE])

        if not stubs[index]:
            if credential_expected:
                failures += 1
                print(f"FAIL  {label}: no request reached the stub, and this row needs one "
                      f"(probe log: {container / 'Documents' / 'analysis-probe.log'})")
                continue
            refusal = refusal_line(container, urlparse(url).hostname or "")
            if refusal is None:
                failures += 1
                print(f"FAIL  {label}: nothing was sent, but the app does not say why — "
                      f"a crash and a refusal look identical here")
            else:
                print(f"PASS  {label}: nothing sent, refusal logged\n      {refusal}")
            continue

        row = stubs[index][0]
        has_auth, has_api_key = bool(row.authorization), bool(row.x_api_key)
        if credential_expected:
            ok = has_auth or has_api_key
            detail = ("credential attached" if ok
                      else "no credential reached a row that needs one")
        else:
            violations = []
            if has_auth:
                violations.append("Authorization attached")
            if has_api_key:
                violations.append("x-api-key attached")
            if row.session_data:
                violations.append("session data on the wire")
            ok = not violations
            detail = "no credential header" if ok else "unencrypted non-loopback: " + ", ".join(violations)
        if not ok:
            failures += 1
        print(f"{'PASS' if ok else 'FAIL'}  {label}: {detail}\n      {row.describe()}")

    print(f"\n{len(rows) - failures}/{len(rows)} rows pass")
    print("Rows A and C pass only when nothing is sent AND the refusal is logged; "
          "B and D must never fail.")
    shutil.rmtree(workdir, ignore_errors=True)
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
