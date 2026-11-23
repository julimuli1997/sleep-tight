#!/usr/bin/env python3
"""QA probe for the analyse-card recentring (task t_6e284177).

Measures, on a real iOS simulator, the two states the design doc pins:

    card present  hero centred in the room above the card
    analysed      card gone, hero 73 pt lower (the page takes back the room)

It does not tap: the seeded night is either not analysed (card offered) or already
analysed (no card), which is exactly the pair of steady states in
docs/DESIGN-analyze-card-exit.md. Screenshots are written next to this log and
published as a workflow artifact, so the numbers can be re-measured from pixels.

    python3 scripts/qa-probe-analyze-card.py --app <SleepTracker.app> --out <dir>
"""
import argparse
import json
import os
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
    by_name = {}
    for runtime, entries in devices.items():
        if RUNTIME not in runtime:
            continue
        for entry in entries:
            by_name.setdefault(entry["name"], entry["udid"])
    for name in PREFERRED:
        if name in by_name:
            return by_name[name], name
    udids = list(by_name.values())
    if udids:
        return udids[0], next(k for k, v in by_name.items() if v == udids[0])
    raise SystemExit(f"no iPhone simulator on runtime {RUNTIME}")


def boot(udid):
    sh(["xcrun", "simctl", "boot", udid], check=False)
    sh(["xcrun", "simctl", "bootstatus", udid, "-b"])
    # A white status bar on a dark app, and a deterministic appearance.
    sh(["xcrun", "simctl", "ui", udid, "appearance", "dark"], check=False)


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
    """Write what AnalysisStore writes, so `presence(for:)` answers `.analyzed`.

    JSONEncoder's default date strategy is seconds since 2001-01-01, and the store
    decodes with the same default — a string date would not decode.
    """
    analysis_dir = data_dir / "Documents" / "Analysis"
    analysis_dir.mkdir(parents=True, exist_ok=True)
    created = time.time() - 978_307_200  # now, in seconds since the 2001 epoch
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


def launch_and_shot(udid, out_dir: Path, name, settle=4.0):
    sh(["xcrun", "simctl", "terminate", udid, BUNDLE], check=False)
    sh(["xcrun", "simctl", "launch", udid, BUNDLE])
    time.sleep(settle)
    shot = out_dir / f"{name}.png"
    sh(["xcrun", "simctl", "io", udid, "screenshot", str(shot)])
    print(f"shot {shot} ({shot.stat().st_size} bytes)", flush=True)
    return shot


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--app", required=True)
    ap.add_argument("--out", required=True)
    args = ap.parse_args()

    out_dir = Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)

    udid, device_name = pick_device()
    print(f"device: {device_name} ({udid})", flush=True)
    boot(udid)

    sh(["xcrun", "simctl", "uninstall", udid, BUNDLE], check=False)
    sh(["xcrun", "simctl", "install", udid, args.app])
    data_dir = Path(sh(["xcrun", "simctl", "get_app_container", udid, BUNDLE, "data"]).stdout.strip())

    session = night()
    seed_night(data_dir, session)

    # 1. The card is offered: hero centred above the card.
    launch_and_shot(udid, out_dir, "01-card-present")

    # 2. The analysis exists: card gone, hero takes the room back.
    seed_analysis(data_dir, session)
    launch_and_shot(udid, out_dir, "02-analysed")

    # 3. Relaunch again: still no card (the durable one-shot predicate).
    launch_and_shot(udid, out_dir, "03-analysed-relaunch")

    print(json.dumps({"device": device_name, "udid": udid, "session": session["id"]}),
          flush=True)


if __name__ == "__main__":
    main()
