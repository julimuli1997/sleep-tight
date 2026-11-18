#!/usr/bin/env python3
"""Page-end gate: does the last card of the Insights page clear the pill bar?

`BarClearance` proves the arithmetic (78 at rest, 86 at AX) but nothing proves SwiftUI
applied it. This measures the geometry instead of trusting the number:

    lastCardMaxY  the bottom edge of the page's last card, in global coordinates
    barMinY       the top edge of the pill bar
    clearance     barMinY - lastCardMaxY   — negative means the card is under the bar
    cardWidth     the measured width of the page content. `windowWidth` is the device
                  and stays 375 whatever `-ui.width` is pinned to, so it cannot show
                  which layout a clearance belongs to; `cardWidth` can.

The page is anchored with `.defaultScrollAnchor(.bottom)` behind `-ui.scrollBottom
YES`, so the capture lands on the true end without scrolling — `ScrollViewReader` does
not move a tall lazily-built stack, which is how an earlier probe measured the top of
the page and reported success.

    scripts/verify-page-end.py --app <signed build> --sim <udid>

Exit code 0 only when the measured clearance is at least `--clearance` (16 pt, the same
number the inset formula uses, so the gate and the implementation cannot drift).
"""
import argparse
import json
import subprocess
import sys
import time
import uuid
from pathlib import Path

BUNDLE = "com.julimuli1997.SleepTracker"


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
        "events": [],
        "motionSamples": [],
    }]


def seed(app_dir):
    sessions = app_dir / "Documents" / "SleepSessions"
    sessions.mkdir(parents=True, exist_ok=True)
    (sessions / "sessions.json").write_text(json.dumps(night_json()), encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description="Page-end clearance gate (see docstring).",
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--app", required=True)
    parser.add_argument("--sim", default="iPhone 17")
    parser.add_argument("--width", type=int, default=320, help="layout width to pin (0 = device width)")
    parser.add_argument("--text-size", default="accessibility-extra-extra-extra-large",
                        help="simctl content size; 'large' for the default size")
    parser.add_argument("--clearance", type=float, default=16.0)
    parser.add_argument("--timeout", type=float, default=40.0)
    args = parser.parse_args()

    sim = args.sim
    run(["xcrun", "simctl", "boot", sim])
    run(["xcrun", "simctl", "bootstatus", sim, "-b"])
    run(["xcrun", "simctl", "uninstall", sim, BUNDLE])
    install = run(["xcrun", "simctl", "install", sim, args.app])
    if install.returncode != 0:
        sys.exit(f"install failed: {install.stderr}")

    container = Path(run(["xcrun", "simctl", "get_app_container", sim, BUNDLE, "data"]).stdout.strip())
    seed(container)
    log = container / "Documents" / "page-end.log"
    log.unlink(missing_ok=True)

    if args.text_size:
        run(["xcrun", "simctl", "ui", sim, "content_size", args.text_size])

    launch_args = ["-ui.tab", "history", "-ui.history", "graph", "-ui.scrollBottom", "YES"]
    if args.width:
        launch_args += ["-ui.width", str(args.width)]
    run(["xcrun", "simctl", "terminate", sim, BUNDLE])
    launch = run(["xcrun", "simctl", "launch", sim, BUNDLE, *launch_args])
    if launch.returncode != 0:
        sys.exit(f"launch failed: {launch.stdout}{launch.stderr}")

    deadline = time.time() + args.timeout
    lines = []
    while time.time() < deadline:
        if log.exists():
            lines = [line for line in log.read_text(encoding="utf-8", errors="replace").splitlines() if line.strip()]
            if lines:
                break
        time.sleep(0.5)
    run(["xcrun", "simctl", "terminate", sim, BUNDLE])

    if not lines:
        print(f"FAIL  no geometry recorded — is the build signed and does it carry "
              f"PageEndProbe? (log: {log})")
        return 1

    last = lines[-1]
    values = dict(part.split("=", 1) for part in last.split() if "=" in part)
    clearance = float(values.get("clearance", "nan"))
    width = values.get("windowWidth", "?")
    card = values.get("cardWidth", "?")
    text = values.get("textSize", "?")
    ok = clearance >= args.clearance
    print(f"{'PASS' if ok else 'FAIL'}  clearance {clearance:.1f} pt at cardWidth={card} "
          f"(window {width}) textSize={text} (needs >= {args.clearance:.0f})")
    print(f"      {last}")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
