# Night auto-start ("Armed Night")

Scheduled capture that begins at 01:00 on its own. This document is the contract;
the reasoning behind the iOS constraints is in the plan it came from, summarised
in §1. **The feature is modular by requirement, not by convenience** — see §3.

## 1. The constraint

iOS does not wake a suspended app at a wall-clock time and let it open the
microphone. `BGTaskScheduler` is best-effort, silent pushes are throttled, and
neither starts an `AVAudioSession` cold. So "starts recording at 01:00" can only
mean: the app is **armed** before sleep, keeps the audio session alive, and begins
capturing at the deadline. Everything follows from that.

Go/no-go is an **empirical spike**, not a documentation question: does a *paused*
`AVAudioRecorder` keep the process background-alive overnight, and what does it
cost in battery? Run it before writing product code (Phase 0).

## 2. Scope

In: arming state, deadline timer, calibration lead, safety-net notification,
settings UI, missed-night marker.

Out: server-side scheduler, any new endpoint, auto-*stop*, Watch, changes to
`EventEconomy` constants or to upload idempotency.

## 2.1 Window, not a start time

The night is a **window** (from → until), decided per weekday group, and the window
end is the *hard stop*: recording ends there even if the alarm was dismissed,
snoozed in a loop or never heard. The alarm is the expected stop inside the window,
not the guarantee.

| Piece | Meaning | Failure it covers |
| --- | --- | --- |
| `von` | start (deterministic deadline) | nothing starts unless scheduled |
| alarm | expected stop, rings `alarmLeadMinutes` before `until` | "I woke up early" |
| `bis` | guaranteed stop | alarm off / missed / snooze loop |

Weekday and weekend windows are stored separately (Mon–Fri vs Sat–Sun) and the
**night's start** decides which applies: arming on Friday evening for Saturday
01:00 uses the weekend window. A window may wrap midnight (23:00 → 07:00).

`NightPlan` resolves arm time, start, end, alarm and the calibration wake once, at
arm time — after that nothing is recomputed, which is what makes DST irrelevant.

The UI: a star in the Sleep toolbar opens `ScheduleSheet` (window per group, alarm
toggle and time, arm/disarm, preview of the resolved night). Settings keeps only
the master switch; the times live with the window.

## 3. Modularity: one seam, not a scattered flag

The feature must be switchable and removable without touching the recording path.
That is achieved with **one protocol and one value type**; everything else is
wiring.

### 3.1 The two types

```swift
/// When a night begins. `.manual` is today's behaviour — the default, and the
/// only mode that exists unless somebody opts in.
enum ArmingMode: String, CaseIterable, Codable {
    case manual
    case scheduled
}

/// Pure configuration: no timers, no AVFoundation, so the arithmetic is testable
/// with the same swiftc harness pattern as `EventEconomy`.
struct ArmingPolicy: Equatable, Codable {
    var mode: ArmingMode = .manual
    var startHour: Int = 1              // local wall clock
    var startMinute: Int = 0
    var calibrationLead: TimeInterval = 60    // resume early to measure the room
    var safetyNetDelay: TimeInterval = 180    // 01:03 ping if capture never started

    static let `default` = ArmingPolicy()

    /// Tonight's deadline from the *local* calendar at arm time, never a repeating
    /// timer, so a DST change cannot move it.
    func deadline(after now: Date, calendar: Calendar = .current) -> Date?
}

/// The only thing `SleepSessionManager` knows about scheduling.
@MainActor
protocol NightScheduler: AnyObject {
    var policy: ArmingPolicy { get }
    /// Called when the moon is tapped. `.manual` performs the action immediately.
    func arm(now: Date, start: @escaping () -> Void) -> ArmingHandle?
    func cancel(_ handle: ArmingHandle)
}
```

Two implementations, chosen in **one factory**:

| Implementation | When | Does |
|---|---|---|
| `ManualScheduler` | `mode == .manual` (default) | calls `start()` immediately, returns `nil`, retains nothing |
| `DeadlineScheduler` | `mode == .scheduled` | `DispatchSourceTimer` on a wall-clock deadline (same pattern as `SleepTimerController`), calibration lead, safety-net handoff |

A third implementation is where a failed spike lands: `RecordAndDiscardScheduler`
records from arm time and discards events before the deadline. Same seam, same UI,
no rewrite — 80 % of the UX for 20 % of the work.

### 3.2 The contract when the feature is off

With `mode == .manual` the app must be **indistinguishable from today**:

- no `DispatchSourceTimer` allocated, no deadline computed;
- no notification permission request (the ask happens on first *arm*, never at launch);
- `armedAt` stays `nil` and `status` is never `"armed"`;
- tapping the moon calls `startSession()` exactly as it does now;
- upload, clip extraction, `EventEconomy`, `AudioSessionController` untouched.

That is testable without a device, and it is the acceptance criterion that
matters most: *the feature may be installed and off without a behavioural
difference.*

### 3.3 Three ways to turn it off

| Level | Mechanism | Use |
|---|---|---|
| User | Settings → Recording → toggle; writes `ArmingPolicy.mode = .manual` to `UserDefaults` | normal case |
| Operator / field | kill switch: `UserDefaults` key `arming.killSwitch` (launch argument `-arming.killSwitch YES`), factory returns `ManualScheduler` regardless of the toggle | a field bug, disabled without a UI change |
| Tester / support | `-arming.mode scheduled` selects the mode for one launch without storing it; `-arming.autoArm YES` arms on launch instead of on a tap | exercising the armed path on a device, reproducing a support case |
| Developer | delete the feature: the touchpoints in §3.5 | "we don't want this any more" |

### 3.4 Configuration lives in one place

Everything adjustable — on/off, time of day, calibration lead, safety-net delay —
is a field of `ArmingPolicy`. No magic numbers spread across the timer, the view
and the notification service. Persisted in `UserDefaults` (not Keychain: not a
secret; not the backend: it is none of the server's business).

### 3.5 Touchpoint inventory (what "remove it" means)

Exactly these, nothing else:

1. `Services/ArmingPolicy.swift` — new file, delete
2. `Services/NightScheduler.swift` — new file, delete
3. `Services/SleepSessionManager.swift` — one injected property plus `armedAt`
4. `Views/RecordingView.swift` — the armed branch of the moon tap
5. `Views/SettingsView.swift` — the toggle row
6. `Models/SleepSession.swift` — optional `armedAt` (harmless if left behind:
   it is additive, old `sessions.json` files still decode)
7. `scripts/ios.sh` / `project.yml` — nothing (files are globbed)

If a change needs an eighth touchpoint, the seam is being violated.

### 3.6 Not on the wire

`armedAt` is diagnostics for the client. It is **not** added to the upload
payload: the backend contract sees a normal session starting at 01:00, and turning
the feature off must not leave a residue in the API.

## 4. State machine

One enum, exclusive states — `idle`, `armed`, `recording`. Stop always disarms.
This kills a whole class of state bugs by construction, and it is what makes
"user armed, then started manually at 00:30" a non-event rather than an edge case.

## 5. Phases

| Phase | Content | Modularity hook |
|---|---|---|
| 0 — spike | paused recorder overnight: survival + battery | none; if it fails, the scheduler implementation changes, not the seam |
| 1 — core | `ArmingPolicy`, `NightScheduler`, factory, state enum, deadline timer, armed UI, settings row | **built first, ships with `mode == .manual`** |
| 2 — trust | interruption re-arm, 01:03 safety net, missed-night marker, battery pre-check | all inside `DeadlineScheduler` |
| 3 — optional | `BGProcessingTask` relaunch, evening reminder | another scheduler or a decorator |

Shipping Phase 1 with the default off is deliberate: the code path is reviewable
and testable before any user can arm a night.

## 5.1 Implementation status

| Item | State |
| --- | --- |
| `NightWindow` + `NightPlan` (wrap, weekday/weekend, alarm offset) | done — harness `scripts/verify_arming_policy.swift`, 19 checks |
| `ArmingPolicy` + `ArmingSettings` (pure, Codable, clamped, legacy migration) | done |
| `NightScheduler` seam, `ManualScheduler`, `DeadlineScheduler`, factory, kill switch | done |
| State enum (`idle` / `armed` / `recording`), `armedAt`, capture gate | done |
| Detector split: `prepareRecording` (paused placeholder) / `beginCapture(captureOpensAt:)` | done |
| Armed UI: window, countdown, alarm, "Start now", "Disarm", missed-night notice | done — verified on device |
| Star toolbar + `ScheduleSheet` (window per group, alarm, arm/disarm) | done |
| Hard stop at `until` (stop or disarm) | done |
| Settings: master switch only (times live in the sheet) | done |
| Safety net at deadline + delay, cancelled on start | done |
| Missed-night marker (`arming.pendingDeadline`) | done |
| **Phase 0 spike: does a paused recorder keep the process alive overnight?** | **open — nothing below is proven until this runs** |
| Interruption re-arm for capture (call at 00:55) | open — the safety net reports it, nothing retries it |
| Battery pre-check at arm time | open |
| `BGProcessingTask` relaunch path | out of scope (Phase 3) |
| Snooze button on the alarm | not built — AlarmKit's `secondaryButton` with `.countdown` behaviour. Until then the alarm only offers Stop, and `bis` caps everything. |
| **AlarmKit alarm** (`AlarmController`: schedule on arm, cancel on stop/disarm, dismiss → early stop) | **done and verified on device with a free Apple ID** — authorization granted, alarm scheduled by the product path (`id=29156ADE`), `alarm state alerting` at the planned second, hard stop still closes the window. |
| Alarm dismiss → early stop | wired (`AlarmManager.alarmUpdates` → `stopSession()`); needs a finger on the lock screen, so it is the one link not exercised end to end. |

## 6. Acceptance criteria

| # | Given | Then |
|---|---|---|
| 1 | `mode == .manual` | moon tap starts immediately; no timer, no notification permission, `armedAt == nil` |
| 2 | kill switch set, toggle on | behaves as #1 |
| 3 | `mode == .scheduled`, arm at 00:58, deadline 01:00 | calibration resumes 00:59, capture starts 01:00, `startedAt` = 01:00, no events before 01:00 |
| 4 | armed, user starts manually at 00:30 | one session, `armedAt` set, no timer left running |
| 5 | armed, call at 00:55 | re-arm on interruption end, or safety-net notification at 01:03 |
| 6 | armed, never started, app opened next morning | "last night wasn't recorded" line, not a silent empty night |
| 7 | feature deleted per §3.5 | app builds, all tests pass, no dead state in the model |

## 7. Failure modes the modularity changes

The plan's worst case was "the paused-recorder assumption is wrong". With this
seam that is a **policy change**, not a redesign: swap the implementation behind
`NightScheduler`, keep the UI, the state enum and the settings row. That is the
entire reason for the protocol.

A second-order effect worth stating: because the backend never learns about
arming, a buggy armed night cannot corrupt server data — the worst case is a
session that starts late or not at all, which the missed-night marker reports.
