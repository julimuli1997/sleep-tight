#!/usr/bin/env python3
"""QA probe for the analyse-card workstream (kanban t_6e284177).

Two modes:

    # 1. steady states, no tapping: a night that is not analysed (card offered) and one
    #    that is (card gone, page recentred). Writes one screenshot per state.
    python3 scripts/qa-probe-analyze-card.py steady --app <SleepTracker.app> --out <dir>

    # 2. seed only: a recorded night plus a loopback provider, for the UI test that taps
    #    the button (scripts/qa-ui-test-analyze-card.sh does the tapping through XCUITest).
    python3 scripts/qa-probe-analyze-card.py seed --data <app data container> --base-url <url>

The analysis directory is `Application Support/SleepTracker/Analysis` (`AppPaths.root`),
not Documents — only `sessions.json` and the legacy clips live in Documents.
"""
import argparse
import json
import subprocess
import sys
import time
import uuid
from pathlib import Path

BUNDLE = "com.julimuli1997.SleepTracker"
RUNTIME = "com.apple.CoreSimulator.SimRuntime.iOS-26-2"
PREFERRED = ["iPhone 17 Pro", "iPhone 17", "iPhone 16 Pro"]


def sh(cmd, check=True):
    print("+", " ".join(cmd), flush=True)
    p = subprocess.run(cmd, capture_output=True, text=True)
    if p.stdout.strip():
        print(p.stdout.strip(), flush=True)
    if p.stderr.strip():
        print(p.stderr.strip(), flush=True)
    if check and p.returncode != 0:
        raise SystemExit(f"failed ({p.returncode}): {' '.join(cmd)}")
    return p


def run_json(cmd):
    return json.loads(subprocess.run(cmd, capture_output=True, text=True, check=True).stdout)


def pick_device():
    devices = run_json(["xcrun", "simctl", "list", "devices", "available", "--json"])["devices"]
    found = {}
    for runtime, entries in devices.items():
        if RUNTIME not in runtime:
            continue
        for entry in entries:
            found.setdefault(entry["name"], entry["udid"])
    for name in PREFERRED:
        if name in found:
            return found[name], name
    if found:
        name = next(iter(found))
        return found[name], name
    raise SystemExit(f"no iPhone simulator on runtime {RUNTIME}")


def night(seconds_ago_start=29_000, seconds_ago_end=200):
    now = time.time()

    def stamp(ago):
        return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(now - ago))

    return {
        "id": str(uuid.uuid4()).upper(),
        "startedAt": stamp(seconds_ago_start),
        "endedAt": stamp(seconds_ago_end),
        "status": "recorded",
        "events": [],
        "motionSamples": [],
    }


def seed_night(data_dir: Path, session):
    sessions = data_dir / "Documents" / "SleepSessions"
    sessions.mkdir(parents=True, exist_ok=True)
    (sessions / "sessions.json").write_text(json.dumps([session]), encoding="utf-8")
    print(f"seeded {sessions / 'sessions.json'}", flush=True)


def seed_analysis(data_dir: Path, session):
    """What AnalysisStore writes, so `presence(for:)` answers `.analyzed`.

    JSONEncoder's default date strategy is seconds since 2001-01-01, and the store
    decodes with the same default — a string date would not decode.
    """
    analysis_dir = data_dir / "Library" / "Application Support" / "SleepTracker" / "Analysis"
    analysis_dir.mkdir(parents=True, exist_ok=True)
    created = time.time() - 978_307_200
    stored = {
        "analysis": {
            "summary": "QA seed: a recorded night, analysed.",
            "qualityScore": 7,
            "confidence": 0.6,
            "findings": [],
            "recommendations": [],
            "model": "qa-seed",
            "createdAt": created,
            "rawReply": "{}",
        },
        "payloadJSON": "{}",
        "promptFingerprint": "qa-seed",
    }
    path = analysis_dir / f"{session['id']}.json"
    path.write_text(json.dumps(stored), encoding="utf-8")
    print(f"seeded {path}", flush=True)


def seed_provider(udid, base_url, data_dir, model="qa-stub"):
    """Write the app's own `provider.config` into *its* preferences file.

    `defaults write <bundle id>` from `simctl spawn` lands in the simulator's shared
    preferences, which the app never reads; the app reads its container's
    `Library/Preferences/<bundle id>.plist`, and `defaults` accepts that path directly.
    """
    config = {
        "provider": "custom",
        "model": model,
        "base_url": base_url,
        "has_key": False,
        "key_hint": None,
    }
    plist = str(data_dir / "Library" / "Preferences" / BUNDLE)
    sh(["xcrun", "simctl", "spawn", udid, "defaults", "write", plist,
        "provider.config", "-data", json.dumps(config).encode().hex()])
    sh(["xcrun", "simctl", "spawn", udid, "defaults", "read", plist, "provider.config"])


def launch_and_shot(udid, out_dir: Path, name, settle=4.0):
    sh(["xcrun", "simctl", "terminate", udid, BUNDLE], check=False)
    sh(["xcrun", "simctl", "launch", udid, BUNDLE])
    time.sleep(settle)
    shot = out_dir / f"{name}.png"
    sh(["xcrun", "simctl", "io", udid, "screenshot", str(shot)])
    print(f"shot {shot} ({shot.stat().st_size} bytes)", flush=True)
    return shot


def steady(args):
    out_dir = Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)
    udid, device_name = pick_device()
    print(f"device: {device_name} ({udid})", flush=True)
    sh(["xcrun", "simctl", "boot", udid], check=False)
    sh(["xcrun", "simctl", "bootstatus", udid, "-b"])
    # The design numbers are dark-theme numbers, and the pixel measurement needs the
    # moon to be the brightest thing on screen — a light background defeats both.
    sh(["xcrun", "simctl", "ui", udid, "appearance", "dark"])
    sh(["xcrun", "simctl", "uninstall", udid, BUNDLE], check=False)
    sh(["xcrun", "simctl", "install", udid, args.app])
    data_dir = Path(sh(["xcrun", "simctl", "get_app_container", udid, BUNDLE, "data"]).stdout.strip())

    session = night()
    seed_night(data_dir, session)
    launch_and_shot(udid, out_dir, "01-card-present")

    seed_analysis(data_dir, session)
    launch_and_shot(udid, out_dir, "02-analysed")
    launch_and_shot(udid, out_dir, "03-analysed-relaunch")

    print(json.dumps({"device": device_name, "udid": udid, "session": session["id"]}), flush=True)


def seed(args):
    data_dir = Path(args.data)
    session = night()
    seed_night(data_dir, session)
    seed_provider(args.udid, args.base_url, data_dir)
    print(f"session {session['id']}", flush=True)


def provider(args):
    """Bring the app's own analysis probe up against the stub and print its log.

    The probe runs `analyzeSession` from the manager, the same path the card's button
    takes, so its log is the ground truth for "does this configuration reach a model
    and store a result" — without needing a tap.
    """
    udid, device_name = pick_device()
    print(f"device: {device_name} ({udid})", flush=True)
    sh(["xcrun", "simctl", "boot", udid], check=False)
    sh(["xcrun", "simctl", "bootstatus", udid, "-b"])
    sh(["xcrun", "simctl", "ui", udid, "appearance", "dark"])
    sh(["xcrun", "simctl", "uninstall", udid, BUNDLE], check=False)
    sh(["xcrun", "simctl", "install", udid, args.app])
    data_dir = Path(sh(["xcrun", "simctl", "get_app_container", udid, BUNDLE, "data"]).stdout.strip())

    session = night()
    seed_night(data_dir, session)
    seed_provider(udid, args.base_url, data_dir)

    sh(["xcrun", "simctl", "terminate", udid, BUNDLE], check=False)
    sh(["xcrun", "simctl", "launch", udid, BUNDLE, "-analysis.probe", "YES"])

    log = data_dir / "Documents" / "analysis-probe.log"
    Path(args.out).mkdir(parents=True, exist_ok=True)
    deadline = time.time() + 90
    text = ""
    while time.time() < deadline:
        if log.exists():
            text = log.read_text(encoding="utf-8", errors="replace")
            if "probe end" in text or "error" in text.lower() or "OK in" in text:
                break
        time.sleep(1)
    print("=== analysis-probe.log ===", flush=True)
    print(text or "(no log written)", flush=True)
    sh(["xcrun", "simctl", "io", udid, "screenshot", str(Path(args.out) / "provider-run.png")], check=False)
    stored = list((data_dir / "Library" / "Application Support" / "SleepTracker" / "Analysis").glob("*.json"))
    print(f"stored analyses: {[p.name for p in stored]}", flush=True)
    print(json.dumps({"session": session["id"]}), flush=True)
    return 0 if stored else 1


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="mode", required=True)

    p_steady = sub.add_parser("steady")
    p_steady.add_argument("--app", required=True)
    p_steady.add_argument("--out", required=True)
    p_steady.set_defaults(func=steady)

    p_seed = sub.add_parser("seed")
    p_seed.add_argument("--data", required=True)
    p_seed.add_argument("--udid", required=True)
    p_seed.add_argument("--base-url", required=True)
    p_seed.set_defaults(func=seed)

    p_provider = sub.add_parser("provider")
    p_provider.add_argument("--app", required=True)
    p_provider.add_argument("--base-url", required=True)
    p_provider.add_argument("--out", required=True)
    p_provider.set_defaults(func=provider)

    args = ap.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
