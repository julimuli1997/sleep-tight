# The Home Screen widget — plan and contract

> **Aktualisierung:** Für den iOS-18+-Start ohne App-UI und den getrennten In-App-Start
> siehe [widget-recording-plan.md](widget-recording-plan.md). Die Tap-Regeln unten sind historisch.

**Round 1** · landed on `main` @ `adf5c28` · VERSION 0.4.2 (build 10) · written 2026-11-18 by the
planning session, next to the scaffold it describes.

For the current four-family widget, see [PLAN.md § Sleep-Tight Widget v1](PLAN.md#sleep-tight-widget-v1) and [DESIGN-widget.md](DESIGN-widget.md).

Every count below is a reading, not a standing claim. §6 and §7 were first measured at `8f3636f`,
re-measured at `1561bb5` — the merge that landed v1 and the build guard on `main` — and again at
`31eae03` (0.5.0), where the analyse-card and score-v3 lanes had grown the suite. The harness, the
symbol list and the screenshot directory keep growing, so a number here is stated *as of* a commit
and the command's own output is the ledger.

> The brief: *"The widget should follow the same design language as the app, the moon should
> be the primary front and under it the length of the recording session — basically a more
> minimalist version of the real app UI. I should be able to start and stop my recordings via
> the widget."*

This document is the source of truth for the feature. §7 is a gate, §6 is the evidence
ledger, §8 is the deletion story. Every code comment that cites `docs/widget.md §n` means a
section here.

---

## 1. What ships

| Piece | Path | Why it exists |
|---|---|---|
| Widget extension | `ios/SleepTrackerWidget/` | `SleepTimeWidget` (timeline), `SleepTimeWidgetView` (the tile), `WidgetTheme` (mirrored palette) |
| The contract | `ios/Shared/` | `WidgetShared.swift` (snapshot, command, channel), `WidgetIntents.swift` (the two App Intents). **Compiled into both targets** — the app and the extension cannot disagree about a key, a value or a command |
| App side | `Services/WidgetSync.swift` | publishes the snapshot, drains pending presses. The *only* file that knows a widget exists |
| App side | `Services/WidgetProbe.swift` | `-widget.probe` — the runtime half of the gate (§6) |
| Gate | `scripts/verify-widget-bridge.swift` | 134 checks, no simulator (§7) — as of `31eae03` |
| Gate | `scripts/widget-entitlements.sh` | restores the two entitlements Xcode rewrites (§3) |
| Evidence | `docs/design/screenshots/widget-*.png` | the round-1 stills for this contract — two sizes × four states (§6) |

Two lines in `SleepTrackerApp.swift` (`WidgetSync.shared.attach`, `drainCommands()` on
`scenePhase == .active`) are the entire app integration.

## 2. The design: one moon, one number

The tile is the app's own composition, reduced to two elements.

- **The moon is the front.** Same SF Symbol (`moon.fill`), same crescent, same gradient
  family as `MoonButton` — just 68 pt instead of 172 pt, and no breathe.
- **The moon's fill carries the state**, exactly as in the app: cream→gold when idle,
  **gold** when a night is armed, warm cream→coral while listening.
- **One number under it.** Its meaning is fixed per state and never overloaded:

| State | Moon | Number | Caption (medium only) |
|---|---|---|---|
| idle, night recorded | cream→gold | `7h 13m` — last night's length | `Last night · tap to start` |
| idle, first launch | cream→gold | `No night yet` | `Tap the moon to start` |
| armed | **gold** | start time `Starts 00:30`, or last night's length if there is one | `Armed · tap to start now` |
| recording | **coral-warm** | live timer `3:41:22` | `Listening · tap to stop` |

- **Sizes.** `systemSmall` (155 × 155) is the brief literally: moon over number, nothing
  else. `systemMedium` (338 × 155) keeps the moon as the front and puts the number + caption
  beside it as one left-aligned block — a vertical stack in 338 × 155 leaves a dead band
  between the number and the caption (that is what the first render showed, §6).
- **The whole tile is the button — while the tile is idle.** One tap target; the intent behind it
  is the state's. A widget is 155 pt wide and "a small control next to a decoration" would be a
  second target for the same tap. **Recording is the exception**, and it is the one the audit
  called a defect: the card cannot be the stop button, because a mis-tap in the corner then ends
  the night. There the 44 pt action row is Stop and the open link is its sibling — the frame, the
  five slots and the allowed state changes are in **`docs/widget-frame.md`**.
- **No animation, no starfield.** A widget that animates is a battery question; a still sky
  is the honest still version of a moving one.
- **Wording is shared, not retyped.** `WidgetSnapshot.durationLabel` is asserted equal to
  `SleepSession.durationLabel` for 10 anchors (§7) — the tile and History must never
  describe the same night two different ways.

## 3. The channel: why one keychain item, and why it has to be restored

A widget extension **cannot** read the app's container, and it **cannot** open a
microphone. So "start/stop from the Home Screen" needs a bridge, and the bridge needs a
container both processes can see.

Options considered, and what this Mac can actually provision — measured 2026-11-18:

| Channel | Verdict |
|---|---|
| **App Group** (`group.com.julimuli1997.SleepTracker`) | **Not available.** A device build with `com.apple.security.application-groups` *succeeds*, and Xcode then strips the entitlement from the signed binary and rewrites the entitlements file to `<dict/>`: the 7-day profile grants no `application-groups` (verified with `security cms -D` on both profiles). |
| **Keychain access group** (`MGUHXFAC67.com.julimuli1997.SleepTracker.shared`) | **What ships.** Both profiles grant `keychain-access-groups = ["MGUHXFAC67.*"]`, which covers the group; one generic-password item per blob. |
| Shared file in the extension's own container | The app cannot write there. |
| Localhost HTTP / Darwin notification alone | The notification carries no payload; a socket needs a server the app would have to run for a decorative feature. |

So `WidgetStore` picks the channel **at runtime**, from what is actually granted, not from a
build flag: `WidgetBridge.container != nil` → App Group (files); else keychain; else
`unavailable` (logged, and the tile says so instead of pretending).

**Xcode owns the entitlements files, and it fights back.** On a signing run whose profile
cannot grant the group, `ProcessProductPackaging` rewrites both `ios/SleepTight.entitlements`
and `ios/SleepTrackerWidget/SleepTrackerWidget.entitlements` to `<dict/>` — comments and all
— and the build still succeeds. That was observed on this branch (both files emptied at
15:56 while `git status` showed nothing else wrong), which is why:

- the group is written by **`scripts/widget-entitlements.sh`**, not by hand,
- `scripts/check.sh` **fails loudly** when either file has lost it (§7),
- the fix is one command, and the script says so in its error message.

Upgrade path with a paid team: add the App Group key to both entitlements (and to
`WidgetBridge.appGroup` as it already is), and `WidgetStore` moves to the container on the
next launch with **no code change**. §9 carries that as the one open infrastructure item.

## 4. How a press becomes a recording

The two directions are not symmetric, and that asymmetry is an iOS constraint, not a choice:

- **Start needs the app in front.** No widget process can open a microphone.
  `StartRecordingIntent` sets `openAppWhenRun = true`, writes the command, and the app opens
  and drains it — the night then starts where it always starts
  (`SleepSessionManager.startSession()` / `startNow()` for an armed night, so an armed night
  keeps its identity instead of opening a second one).
- **Stop does not.** While a night records, the app is alive (it holds the audio session), so
  the extension writes the command and posts a Darwin notification; the app's observer drains
  it and stops, and the user's hand never has to reopen the app at 6 a.m.

Ordering invariant, and why it is safe: **the command item is written before the Darwin
notification is posted.** The app drains twice — once in `attach()` (a press that arrived
while it was not running) and once per notification/activation. Every interleaving therefore
lands on a drain that sees the item. A press is removed with `takePendingCommand()` before it
is acted on, so it is performed **exactly once** even across a relaunch (asserted, §7 and §6).

The app publishes the reverse direction through a single change-gated writer: `WidgetSync`
observes `state`, `currentSession` and `savedSessions`, writes only on a real change (a
metering tick must not become a file write plus a timeline reload), and then calls
`WidgetCenter.shared.reloadTimelines(ofKind:)`. The live timer needs none of that:
`Text(_, style: .timer)` is redrawn by the system, so a recording night is correct in the
tile without the process waking every second. The 15-minute timeline policy only covers the
handover between states, which the app announces anyway.

## 5. Where the tile may differ from the app

- **Rendering mode.** On a Home Screen with a tinted/vibrant appearance, iOS may draw the
  widget in a mode where custom gradients are flattened to the system tint. The tile stays
  legible (the number is monospaced and cream), but the crescent can lose its warmth. Round 2
  may adopt `widgetRenderingMode` explicitly; today the app's colours are simply what is
  drawn in the default mode.
- **Contrast.** The colours are the app's own, so the ratio is unchanged from the recording
  screen. What does change is the reader's distance — a Home Screen tile is read from across
  a room, which is why the number is 26 pt (38 pt in medium) rather than the app's 15–17 pt
  body sizes.
- **No state is colour-only.** The moon's fill and the number's shape both carry the state,
  so a reader who cannot separate cream from gold still has the timer's form and (medium) the
  caption.

## 6. Evidence ledger (what was actually run, re-measured at `31eae03`)

| Claim | How it was proven | Result |
|---|---|---|
| The extension compiles into the app and is embedded | `scripts/ios.sh build` (simulator, `CODE_SIGNING_ALLOWED=NO`) | **build succeeded**; `SleepTracker.app/PlugIns/SleepTrackerWidget.appex` present, `ValidateEmbeddedBinary` green |
| Signing produces per-target entitlements with the shared group | signed simulator build (`CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=-`), then `plutil -p …app-Simulated.xcent` | app `MGUHXFAC67.com.julimuli1997.SleepTracker` **and** extension `…SleepTracker.widget`, both with `keychain-access-groups = [MGUHXFAC67.com.julimuli1997.SleepTracker.shared]` |
| The channel resolves to the keychain, not to nothing | `-widget.probe stop` on the simulator | `channel: keychain`, `app group container: nil (entitlement not granted)` |
| Snapshot survives the round trip through the real channel | same log | `snapshot write: ok` → `read back … identical: yes` |
| A press is performed exactly once | same log | `first take: start`, `second take: nil (correct: exactly once)`, `pending after take: cleared` |
| **Start from a press starts a night** | same log | `pressing start the way a widget press does` → `recording, isRecording=true` |
| **Stop from a press stops it, and the night is saved** | same log | `pressing stop …` → `idle, isRecording=false`, `nights` 2 → 3 |
| The tile then shows the night's length | same log, after `republish()` | `phase=idle, … lastNight=1s (<1 min)` |
| The real view renders at both sizes in every state | `scripts/render-widget.swift` (ImageRenderer over the shipping view + theme) | **95** widget stills in `docs/design/screenshots/` after round 3 — 19 states × small, medium 338, medium 329, and the two accessory families. The Home Screen set now includes `score-only`, `disabled-start`, `stale-recording`, `mic-off`, `start-failure` and a 24-hour recording still; inspected: no lower-band gaps, no clipped disabled-start reason |
| Logic gates | `scripts/check.sh` | **18/18 checks** — `widget-bridge` alone = **143 checks**, `widget-frame` = **148 assertions**, `doctor-guard` = 12 assertions. Round 1 read 11/11 and 58; v1 added the accessory families' checks, the build-guard lane added the twelfth, and later lanes the remaining six |
| Symbols and version | `scripts/ios.sh symbols`, `scripts/version.sh check` | **43** symbols resolve as of `1561bb5` — not re-measured at `31eae03`, where the release host had no Xcode and no symbol probe; `scripts/version.sh check` passes: **0.5.0** matches project.yml and the widget `Info.plist` |

Reproduce:

```bash
scripts/check.sh                        # 16/16 as of 31eae03; widget-bridge 134 checks
scripts/ios.sh build && scripts/ios.sh symbols
swiftc -parse-as-library -O -o /tmp/render-widget \
  scripts/render-widget.swift \
  ios/SleepTrackerWidget/SleepTimeWidgetView.swift \
  ios/SleepTrackerWidget/WidgetTheme.swift \
  ios/Shared/WidgetShared.swift ios/Shared/WidgetIntents.swift \
  && /tmp/render-widget            # rewrites docs/design/screenshots/widget-*.png

# runtime half (simulator or device, needs a build that carries the entitlements):
scripts/widget-entitlements.sh
xcodebuild -project ios/SleepTracker.xcodeproj -scheme SleepTracker \
  -destination "generic/platform=iOS Simulator" -configuration Debug \
  -derivedDataPath .build/probe-ios build \
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=YES
xcrun simctl install booted .build/probe-ios/Build/Products/Debug-iphonesimulator/SleepTracker.app
xcrun simctl privacy booted grant microphone com.julimuli1997.SleepTracker
xcrun simctl launch --terminate-running-process booted com.julimuli1997.SleepTracker -widget.probe stop
xcrun simctl get_app_container booted com.julimuli1997.SleepTracker data   # → Documents/widget-probe.log
```

**Not proven, and cannot be from here:** that the widget appears in the system's widget
gallery and that a real finger press on the Home Screen runs the intent. That needs the
device, and the device build is the round's remaining step (§9).

## 7. The gate

`scripts/verify-widget-bridge.swift` compiles the shared code with plain `swiftc` and asserts
the parts that fail **silently**. The eight groups below are round 1's; v1 appended six more
(`docs/PLAN.md` §W6.2, checks W-1…W-6), which is why the harness reports **134 checks as of
`31eae03`** rather than the 58 this list was written against. The list is a contract, not a count;
the harness prints its own total at the end of every run.

1. **One wording.** `WidgetSnapshot.durationLabel` equals `SleepSession.durationLabel` at 10
   anchors (0 s, 59 s, 60 s, 3599 s, 3600 s, 3661 s, 7 h 13 m, 8 h, 9 h 59 m) — hand-written
   expectations, not a re-run of the code.
2. **Wire format.** Dates travel as ISO-8601 strings (`"startedAt":"2026-11-18T22:41:07Z"`),
   the keys are spelled as spelled, `armedStartsAt` is null when absent, and the snapshot
   round-trips unchanged.
3. **The command is one of two strings.** `"start"` / `"stop"`, exactly, in both directions.
   A press persisted by an older build must still mean what it meant.
4. **Shapes that must be refused.** `{}` is not a snapshot; `"paused"` and `"Recording"` are
   not phases (a fourth phase must not silently render as idle — that is how a running night
   becomes unstoppable); a recording without `startedAt` still decodes.
5. **Identifiers.** `widgetKind == "SleepTimeWidget"` (the `WidgetCenter` reload key), the app
   group and keychain names, and snapshot ≠ command.
6. **The same group in three places.** The entitlements files and `WidgetBridge.keychainGroup`
   must agree, and neither file may declare an App Group the profile cannot grant. This is
   the check that catches Xcode's `<dict/>` rewrite.
7. **The palette is a mirror, not an interpretation.** Every RGB triple in `WidgetTheme` must
   exist in `Theme.swift`; `violet`/`cream`/`gold` must be equal by value; the moon must use
   the app's dark-mode stops and end in the shared `cream, gold`.
8. **One writer.** Only `WidgetSync`, `WidgetProbe` and `SleepTrackerApp` may mention the
   widget; `SleepSessionManager` must mention it **zero** times; the extension may compile no
   audio code (`AVAudio*`, `AudioEventDetector`, `SleepSessionManager`, `AudioClipStore`).

## 8. Deleting the feature

Remove `ios/SleepTrackerWidget/`, `ios/Shared/`, `Services/WidgetSync.swift`,
`Services/WidgetProbe.swift`, the `SleepTrackerWidget` target in `ios/project.yml`, the two
`WidgetSync`/`WidgetProbe` lines in `SleepTrackerApp.swift`, and the `widget-bridge` block in
`scripts/check.sh`. Nothing else in the app learns a new concept: the state machine, the
recording path and every store are untouched by design, and check 8 of §7 keeps it that way.

## 9. Open items for round 2

1. **Device verification.** Add the widget to the Home Screen on the phone and press it. The
   profiles on this Mac expire 2026-11-23 (app) and 2026-11-25 (widget); a device build needs
   `scripts/widget-entitlements.sh` first, because signing may empty the files (§3).
2. **App Group when a paid team exists.** Two entitlement keys, zero code changes (§3).
3. **Live Activity.** The better "stop" surface at 6 a.m.: an `ActivityKit` activity shows
   the same moon + timer on the Lock Screen and in the Dynamic Island, and its buttons run
   via `LiveActivityIntent` **in the app's own process** — so a stop press would not even need
   the Darwin round trip. Deliberately out of this round (the brief asks for a widget; an
   activity also has its own lifecycle and a second design surface to rule on).
4. **Control Center control** (iOS 18 `ControlWidget`): a natural home for a bare
   start/stop button, no state to render. Same bridge, different chrome; worth doing once,
   not instead.
5. **Tinting.** Decide whether to pin the full-colour rendering mode on a tinted Home Screen
   (§5) or accept the system's flattening.
6. **`-widget.probe` on the device** should be run once with the real keychain, since the
   simulator's group is granted through `*-Simulated.xcent` and the device's comes from a
   profile — the same assertion, two different provers.
