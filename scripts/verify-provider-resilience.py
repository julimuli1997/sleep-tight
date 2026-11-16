#!/usr/bin/env python3
"""Provider resilience gate: what one analysis run costs and how it fails.

Each row starts a misbehaving stub (`scripts/provider-stub.py`), seeds one night and a
config pointing at it, runs one real analysis through the app's own `-analysis.probe`
hook, and then reads two logs: the stub's (how many requests, how far apart) and the
app's (what the user would have seen).

The rules this encodes, from the slice's acceptance criteria:

    * a `Retry-After` is a floor — 3 s means at least 3 s
    * a `Retry-After` beyond the deadline means stop, not "retry anyway"
    * at most two HTTP requests per analysis run, across every retry layer
    * an oversized reply is refused, not buffered and parsed
    * a malformed reply is refused without a second request

Every row is a statement about behaviour that does not exist yet, so the gate arrives
red — that is the point: a row that already passes would be measuring the wrong thing.

    scripts/verify-provider-resilience.py --app <signed build> --sim <udid>
"""
import argparse
import json
import socket
import re
import subprocess
import sys
import time
import uuid
from pathlib import Path

BUNDLE = "com.julimuli1997.SleepTracker"
TRANSCRIPT = "provider resilience probe transcript"


def wait_for_port(port, seconds=5.0):
    """A stub that is not listening yet turns a harness bug into an app finding."""
    deadline = time.time() + seconds
    while time.time() < deadline:
        with socket.socket() as sock:
            sock.settimeout(0.25)
            if sock.connect_ex(("127.0.0.1", port)) == 0:
                return True
        time.sleep(0.1)
    return False


def run(cmd):
    return subprocess.run(cmd, capture_output=True, text=True)


def night_json():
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


def seed(app_dir, port):
    night = night_json()[0]
    sessions = app_dir / "Documents" / "SleepSessions"
    sessions.mkdir(parents=True, exist_ok=True)
    (sessions / "sessions.json").write_text(json.dumps([night]), encoding="utf-8")
    (app_dir / "Documents" / "provider-key.import").write_text("sk-provider-resilience-probe", encoding="utf-8")
    prefs = app_dir / "Library" / "Preferences" / f"{BUNDLE}.plist"
    prefs.parent.mkdir(parents=True, exist_ok=True)
    import plistlib
    existing = {}
    if prefs.exists():
        try:
            existing = plistlib.loads(prefs.read_bytes())
        except Exception:
            existing = {}
    existing["provider.config"] = json.dumps({
        "provider": "custom",
        "model": "probe-model",
        "base_url": f"http://127.0.0.1:{port}/v1",
        "has_key": False,
        "key_hint": None,
    }).encode()
    prefs.write_bytes(plistlib.dumps(existing))
    return night["id"]


def stub_requests(log: Path):
    """(count, [timestamps]) from the stub's log."""
    if not log.exists():
        return 0, []
    stamps = []
    for line in log.read_text(encoding="utf-8", errors="replace").splitlines():
        match = re.match(r"([0-9.]+) request=", line)
        if match:
            stamps.append(float(match.group(1)))
    return len(stamps), sorted(stamps)


def probe_outcome(log: Path):
    """'OK', 'FAILED', or None while the probe is still running — plus the message."""
    if not log.exists():
        return None, ""
    text = log.read_text(encoding="utf-8", errors="replace")
    for line in reversed(text.splitlines()):
        if "analysis probe: OK" in line:
            return "OK", line.strip()
        if "analysis probe: FAILED" in line:
            return "FAILED", line.strip()
    return None, ""


def outcome_after(log, offset):
    """Outcome from the part of the log written after `offset` — a stale OK is not a run."""
    if not log.exists():
        return None, ""
    data = log.read_bytes()[offset:]
    text = data.decode("utf-8", errors="replace")
    for line in reversed(text.splitlines()):
        if "analysis probe: OK" in line:
            return "OK", line.strip()
        if "analysis probe: FAILED" in line:
            return "FAILED", line.strip()
    return None, ""


def scenario_rows():
    return [
        # name, stub scenario, port, expectation
        ("ok", "ok", 8901, {"requests": 1, "outcome": "OK"}),
        ("retry-after 3s", "retry-after-3", 8902, {"min_gap": 3.0}),
        ("retry-after 1h", "retry-after-long", 8903, {"requests": 1}),
        ("nested error", "nested-error", 8904, {"max_requests": 2}),
        ("50 MB reply", "huge", 8905, {"outcome": "FAILED", "requests": 1,
                                        "message_any": ["too large", "limit", "size", "2 MB"]}),
        ("malformed reply", "bad-json", 8906, {"requests": 1, "outcome": "FAILED"}),
        # The reply is valid but arrives after the 90 s deadline. `slow` rows are opt-in:
        # this one costs real minutes, and it proves something the other six cannot.
        ("deadline 90 s", "slow", 8907,
         {"requests": 1, "outcome": "FAILED", "max_wall": 95.0, "no_analysis": True,
          "recovers": True, "slow": True}),
    ]


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--app", required=True)
    parser.add_argument("--sim", default="iPhone 17")
    parser.add_argument("--timeout", type=float, default=90.0)
    parser.add_argument("--only", default="", help="run rows whose name contains this")
    parser.add_argument("--include-slow", action="store_true",
                        help="also run the 90 s deadline row (adds ~2 minutes)")
    args = parser.parse_args()
    sim = args.sim

    run(["xcrun", "simctl", "boot", sim])
    run(["xcrun", "simctl", "bootstatus", sim, "-b"])

    failures = 0
    rows = [row for row in scenario_rows()
            if (args.include_slow or not row[3].get("slow"))
            and (not args.only or args.only.lower() in row[0].lower())]
    for name, scenario, port, expect in rows:
        stub_log = Path(f"/tmp/provider-stub-{port}.log")
        stub = subprocess.Popen([sys.executable, str(Path(__file__).with_name("provider-stub.py")),
                                 "--port", str(port), "--scenario", scenario],
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        time.sleep(0.6)
        try:
            run(["xcrun", "simctl", "uninstall", sim, BUNDLE])
            install = run(["xcrun", "simctl", "install", sim, args.app])
            if install.returncode != 0:
                sys.exit(f"install failed: {install.stderr}")
            container = Path(run(["xcrun", "simctl", "get_app_container", sim, BUNDLE, "data"]).stdout.strip())
            night_id = seed(container, port)
            probe_log = container / "Documents" / "analysis-probe.log"
            probe_log.unlink(missing_ok=True)

            started = time.time()
            run(["xcrun", "simctl", "terminate", sim, BUNDLE])
            launch = run(["xcrun", "simctl", "launch", sim, BUNDLE,
                          "-provider.importKey", "YES", "-analysis.probe", "YES"])
            if launch.returncode != 0:
                sys.exit(f"launch failed: {launch.stdout}{launch.stderr}")

            budget = args.timeout + (40.0 if expect.get("slow") else 0.0)
            deadline = time.time() + budget
            outcome = None
            while time.time() < deadline:
                outcome, _ = probe_outcome(probe_log)
                if outcome:
                    break
                time.sleep(0.5)
            elapsed = time.time() - started
            run(["xcrun", "simctl", "terminate", sim, BUNDLE])

            count, stamps = stub_requests(stub_log)
            gap = (stamps[1] - stamps[0]) if len(stamps) > 1 else None
            _, line = probe_outcome(probe_log)

            problems = []
            if expect.get("slow"):
                # The stub answers at 100 s; a run that respects its deadline is over before that.
                if elapsed > expect["max_wall"]:
                    problems.append(f"the run lasted {elapsed:.0f} s — it waited for a reply "
                                    f"that arrives after the 90 s deadline")
                analysis_dir = container / "Library" / "Application Support" / "SleepTracker" / "Analysis"
                stored = analysis_dir / f"{night_id.upper()}.json"
                if stored.exists():
                    problems.append("the late result was stored as an analysis")
                # "A fresh run must still be possible" is a claim about the manager, not
                # about the network: the app has to accept and start a second analysis.
                # Asserting a *successful* second run would fail for stub reasons and
                # report an app defect that is not there.
                # A second, manual run has to start. The slow stub is replaced by a healthy
                # one on the same port, so the second run is about the manager, not the wire.
                stub.terminate()
                time.sleep(0.5)
                recovery = subprocess.Popen(
                    [sys.executable, str(Path(__file__).with_name("provider-stub.py")),
                     "--port", str(port), "--scenario", "ok"],
                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                try:
                    if not wait_for_port(port):
                        raise RuntimeError("the replacement stub never listened")
                    seed(container, port)
                    offset = probe_log.stat().st_size if probe_log.exists() else 0
                    run(["xcrun", "simctl", "terminate", sim, BUNDLE])
                    run(["xcrun", "simctl", "launch", sim, BUNDLE,
                         "-provider.importKey", "YES", "-analysis.probe", "YES"])
                    deadline2 = time.time() + 60
                    second = None
                    while time.time() < deadline2:
                        second, _ = outcome_after(probe_log, offset)
                        if second:
                            break
                        time.sleep(0.5)
                    tail = probe_log.read_bytes()[offset:].decode("utf-8", errors="replace")
                    runs = 1 + tail.count("analysis probe: storage error:")
                    if second != "OK" or runs < 2:
                        problems.append(f"the next run after the deadline did not succeed "
                                        f"(outcome {second or 'none'}, {runs} run(s) in the log)")
                    else:
                        print(f"      second run after the deadline: OK ({runs} run(s))")
                finally:
                    recovery.terminate()
            if "requests" in expect and count != expect["requests"]:
                problems.append(f"{count} request(s), expected {expect['requests']}")
            if "max_requests" in expect and count > expect["max_requests"]:
                problems.append(f"{count} requests, at most {expect['max_requests']} allowed")
            if "min_gap" in expect and gap is not None and gap < expect["min_gap"]:
                problems.append(f"retried after {gap:.1f} s, Retry-After asked for {expect['min_gap']:.0f}")
            if "outcome" in expect and outcome != expect["outcome"]:
                problems.append(f"outcome {outcome or 'none'}, expected {expect['outcome']}")
            if "message_any" in expect:
                lowered = line.lower()
                if not any(needle.lower() in lowered for needle in expect["message_any"]):
                    problems.append("the failure does not name a size limit — it failed for "
                                    "another reason, which means the body was still buffered")

            gap_text = f"{gap:.1f} s" if gap is not None else "—"
            verdict = "PASS" if not problems else "FAIL"
            if problems:
                failures += 1
            print(f"{verdict}  {name:18s} requests={count} gap={gap_text} "
                  f"outcome={outcome or 'none':6s} wall={elapsed:.1f} s")
            for problem in problems:
                print(f"      {problem}")
            if line:
                print(f"      {line[:180]}")
        finally:
            stub.terminate()

    print(f"\n{len(rows) - failures}/{len(rows)} rows pass")
    print("Red is expected until the response cap, Retry-After handling and the shared "
          "request budget land; a row that passes today is asserting the wrong thing.")
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
