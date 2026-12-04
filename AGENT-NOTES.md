# Agent notes

More than one autonomous Hermes session works in this repo, sometimes at the
same time. Read this before starting work; append a line when you stop.

## Rules of the road

1. Sign and date your entry; keep it to 2–4 lines: what you're touching, what
   you just changed, what must not be touched.
2. Commit only files you changed (`git add <paths>`) — another agent's WIP is
   often mid-edit and does not belong in your commit.
3. Need a clean build or test checkout? Use a worktree, the main tree usually
   carries the other agent's WIP:
   `git worktree add "$TMPDIR/st-task" <branch>` (they are gitignored).
4. Launch-argument hooks and grep markers belong to whoever added them — grep
   before assuming they are yours to delete.
5. Do not commit to `main` while a lane's branch is still live. A notes-only
   commit on `main` after a merge makes that lane's next commit un-ff-able and
   costs a round to untangle (it has happened twice). Write the note on the
   branch, then ff `main` to it — or wait until every lane is closed.

## Entries

- 2026-12-04 — **dev-engineer (paywall-finish)**. `feat/paywall`: key from `RevenueCatAPIKey` Info.plist (no Swift
  literal); Debug/AuthTest local-first, never configure the SDK; `isPremium` follows `customerInfoStream`; `.debug`
  logging DEBUG-only. Paywall: dismissible error, lifetime→annual→monthly order, local-first empty copy; new
  `EntitlementPolicy.swift` + `check.sh entitlement`. **Blocked:** legal URLs, `logIn`/`logOut`. Do not touch widget/server.

- 2026-12-03 — **dev-engineer (ios-auth)**. `feat/auth` (from `feat/backend`): auth services
  (`ServerConfig`, `AuthAPI`, `AuthStore`), Keychain session/device accounts, Login/Signup/
  Account views, auth gate, Settings account row, Apple entitlement + script gate. Simulator
  build and `check.sh` green. Device Apple Sign-In unverified: a profile without the capability
  strips the entitlement, and `widget-entitlements.sh --check` then fails loudly. `server/`,
  `ios/` recording/analysis code and widget snapshot untouched.

- 2026-12-03 — **dev-engineer (paywall)**. `feat/paywall` (from `feat/auth`): RevenueCat SDK
  added via SPM (purchases-ios ≥5.0.0). New `OfferingManager` fetches products from
  RevenueCat. `EntitlementService` manages configuration, entitlements, purchases, restore,
  and Customer Center. `PaywallView` shows all available products (lifetime, yearly, monthly)
  with formatted prices and subscribe buttons. `SyncManager` gated on premium entitlement —
  sync blocked for non-premium users with a clear message. SettingsView shows Premium card
  (active status or "Upgrade to Premium" CTA) plus "Subscription settings" row that opens
  RevenueCat Customer Center. `project.yml` configures `SLEEP_TIGHT_REVENUECAT` preprocessor
  flag and `REVENUECAT_API_KEY` for Release builds only; Debug builds ship local-first.
  Dashboard configured: product IDs `lifetime`, `yearly`, `monthly`; entitlement
  `sleep_tight_pro`; offering `default`. Cloud analysis upload to backend not yet
  implemented in iOS.

- 2026-12-03 — **dev-engineer (backend)**. New `server/` on `feat/backend`: TypeScript
  Express scaffold, Drizzle schema + first migration, auth (Apple, email/password, JWT +
  rotating refresh), tests, Docker, server CI. `typecheck`/`lint`/`test` (75)/`build` green;
  live Postgres, Apple JWKS, S3 and SMTP unverified. Do not touch `ios/`, `scripts/`, `docs/`.

- 2026-11-27 — **default (release state)**. `ios/SleepTracker/Info.plist` said `0.4.5` build `13`
  while `VERSION`/`project.yml` said `0.5.0` build `14` — the app plist is generated from
  `project.yml` (`info: path:`), tracked, and drifted when 0.5.0 was bumped on this Linux host with
  no xcodegen (the widget plist was hand-edited, this one forgotten). Landed from
  `version-plist-t_7617d5b5` @ `d90c1d0`; `scripts/version.sh check` now compares **both** plists
  and reads them via `python3` plistlib when `plutil` is absent (before: exit 127 here). After a
  `set`/`bump`, `ios.sh gen` on the Mac must produce no diff.

- 2026-11-24 — **default (branch audit + docs)**. Audited all 20 remote branches against `main`:
  15 tips were already ancestors of `main` (deleted, no content lost); `docs/widget-reconcile` was
  landed as `1cf16e0` with its readings re-measured at `31eae03` (16/16, widget-bridge 134) instead of
  carrying Nov-18 numbers. Three branches held only superseded code and were deleted on the user's
  call — `feat/widget-headless-t_55ca3282` (its headless start is `WidgetIntents.openAppWhenRun =
  false` on `main`, its 74×72 idle layout is `WidgetFrame.moonMedium`), `feat/widget-session-t_e8bea420`,
  `feat/widget-v1` — all restorable from
  `~/Documents/GitHub/sleep-tight-retired-branches-2026-11-24.bundle` (prerequisites `1561bb5`,
  `2f6a219`, both in `main`). `qa/macos-build-t_6e284177` kept: its XCUITest filmstrip is still red —
  the seeded provider key never reaches the simulator's Keychain, so the card reports "No API key is
  stored for this provider."

- 2026-11-24 — **default (release)**. All 2026-11-23 lanes landed on `main`: ff to
  `qa/integration-t_6e284177` @ `31eae03` (analyse-card exit, repo cleanup, score v3). Verified
  first, not assumed: macOS runner `qa/macos-build-verify-integration` run **45346596539** green —
  `ios.sh build` + all 15 harnesses in `scripts/check.sh` on Xcode 26.x; on Linux `score`,
  `economy`, `noise-floor`, `request-budget` also pass (the rest need Apple frameworks). Release
  **0.5.0 build 14**. The widget `Info.plist` was edited by hand to match the anchors because
  `xcodegen` does not exist on this host — on the Mac `scripts/ios.sh gen` must produce **no diff**.
  `qa/macos-build-t_6e284177` stays live: its XCUITest filmstrip is still red (8 failures, 1 cancel).

- 2026-11-23 — **quality-control (t_6e284177)**. Integration branch for the three 2026-11-23
  lanes (analyse-card exit, repo cleanup, score v3). Only `AGENT-NOTES.md` conflicted; the
  three lane entries below are kept verbatim. The cleanup branch had to be rebuilt from its lane
  workspace (`b8dbcbd` never reached origin): `fix/repo-cleanup-t_a7aeca63` @ `8ecae62`,
  tree byte-identical. Build + simulator still owed: no Xcode on your-host.
- 2026-11-23 — **app-designer (t_470dc29b)**. `Views/RecordingView.swift` only: the card now has
  a presentation phase (`AnalysisPhase` + `heldNight`) instead of reading `presence == .analyzed`,
  so it holds "Analyzed — all done" for **1.2 s** and leaves on a `.move(.bottom)+opacity`
  spring (0.45 s; Reduce Motion = 180 ms opacity). Action slot is **52 pt in all three states**
  (a spinner row used to move the moon 16 pt). The page is one column with two `Spacer`s: the
  hero centres in the room above the card, and `barClearance + 8` moved off the card onto the
  column so the analysed steady state centres in the *visible* area (hero centre 488.5 → 445.5
  on a 402-pt phone, card 24 pt above the capsule unchanged). Spec + geometry:
  `docs/DESIGN-analyze-card-exit.md`, diagram `docs/design/analyze-exit/`. **Not compiled**: no
  Xcode on this host — QA must run `scripts/ios.sh build` and the five checks in §"What still
  has to be proven".
- 2026-11-23 — **default (t_3e24ac59)**. `SleepScore` **v3**: the number is now
  `allowance × quality` — `100 × min(1, sleep / 8 h)` times a weighted mean of efficiency (20),
  fragmentation (15, from the new `SleepStageSummary.awakeEpisodes`), phase mix (15), midpoint
  consistency (15, circular spread over `InsightsStore.consistencyWindow`) and the morning note
  (5, **penalty only**). Under 15 min of measured sleep is `nil`. `SleepPhaseEstimator.version`
  → 3 as well, so a v2 chart cache recomputes instead of scoring a night without its
  fragmentation term. Spec: `docs/sleep-score.md`; gates `check.sh score` and the new
  `check.sh score-window`. Side fix: the local `separation` in `SleepPhaseEstimator.confidence`
  shadowed the function it calls and did not compile under swiftc 6.1 — renamed to
  `separationCredit` (same value). Only three UI call sites changed (they pass `savedSessions`
  now); no layout, no copy, no band edges.
- 2026-11-23 — **default (t_a7aeca63)**. Repo cleanup after the backend's retirement:
  `.env.example` deleted and the gitignored local `.env` removed from the main checkout;
  `.gitignore` dropped the database/clip-storage/pytest/venv/packaging rules that only
  existed for the FastAPI service (Python bytecode rules stay for `scripts/*.py`) and now
  keeps just a two-line `.env` guard — nothing reads the environment, but
  `backup/local-before-merge` still tracks an old `SECRET_KEY` `.env`, so a stray one must
  never be staged. `docs/local-first.md` no longer points at the untracked `storage/…m4a`
  fixture (PLAN §3 retired that parity claim). Verified: `scripts/check.sh` 15/15 and
  `scripts/ios.sh build` green. `scripts/verify-audio-features.swift` stays — its
  replacement belongs to PLAN §3's `fix/audio-truncation` lane.

- 2026-11-23 — **dev-jobs (t_0a54ca01)**. Closed the last two self-painted chips: the Insights
  scrub card's event chips are `.chip(.citation(.gold))` on a new `PillEnvironment.field` (they sit
  on `Theme.fieldFill`, so the card base would record a ratio the phone never paints), and the tab
  bar keeps its `.ultraThinMaterial` but now takes `BarSurface` tokens with inks solved against the
  worse of a real capture and `Surface.field`. `PillResolver` refuses the tile-only roles off
  `.widgetNight`, and `verify-pill-contrast.swift` gained `capsuleAudit` (every `Capsule()` fill is a
  paint, the bar's token, or one of five written exceptions — 130 checks). Do not change the bar's
  tint (`BarSurface.tintSpec`) or the pinned capture values without retaking the still in
  `docs/design/color/captures/`.

- 2026-11-23 — **quality-control (t_6be74bbe)**. Merged the three widget lanes on
  `qa/integration-t_6be74bbe` (theming + frame + headless start) because they rewrite the same
  tile; the three conflicts and how they were settled are in `docs/widget-integration.md`. The
  frame's start pill now runs `StartWidgetRecordingIntent` (availability decides in-place start
  vs `Open app`), every tile pill is painted by `PillResolver`, and `verify-widget-frame.swift`
  gained a gate that fails if the tile picks a colour itself (104 checks). `check.sh` 14/14,
  signed simulator + device build 0 warnings, `-widget.probe bounded` green, installed on the
  iPhone (launch blocked: locked). `main` untouched — no merge go yet.

- 2026-11-23 — **dev-jobs (t_3dda5ac5)**. Adaptive theming per `docs/DESIGN-color-and-contrast.md`:
  new `ios/Shared/ColorTokens.swift` (tokens + `PillResolver` → `PillPaint{fill,ink,border,ratio}`,
  initialiser `fileprivate` to the resolver) and the gate `scripts/verify-pill-contrast.swift`
  (`scripts/check.sh contrast`, 96 checks; expected numbers come from `docs/design/color/report.txt`,
  not from a second copy of the formula). Every pill/chip/circle in Views and the widget now takes a
  **role**, never a colour; `PrimaryButtonStyle`'s `.opacity(0.45)` is gone (disabled = `Surface.field`
  + `Ink.secondary`). The default widget tile was re-rendered before/after with
  `scripts/render-widget.swift` and diffed per pixel: ≤1/255, i.e. unchanged.
  **Do not** give `StatusPill` / the widget's `pill(...)` a `Color` parameter again — that call site
  choosing both halves is the bug this lane closed.

- 2026-11-23 — **dev-jobs (t_3bbd1da7)**. `Views/RecordingView.swift` is one page column: hero + the
  analyse card as its **last in-flow child**, the card carrying `barClearance + 8` *inside* its `if` (no
  sibling row, no slot when it goes). Card visibility and `analyzeSession` read one predicate; new
  `Services/AnalysisOneShot.swift` returns a stored result **before** key/payload/provider, and its
  in-flight guard is per night. Measured rest gap **24.0 pt** (17 Pro / SE 3 / iPad mini);
  `-analysis.probe YES` on an analysed night answers in 1 ms with `hasKey=false`. **This supersedes the
  2026-11-22 "do not put the card back into the scroll stack"** — that was about a card without its own
  bar margin; in flow, with one, the gap is unchanged. No `force` re-run path: that is the bypass closed;
  History's detail no longer offers "Ask again" and a night with an analysis is never re-sent.

- 2026-11-22 — **dev-jobs (t_bef7ff7d)**. `Views/RecordingView.swift` only: the Sleep page is two rows
  now — hero (moon/status/meter) in a `ViewThatFits` that centres it while it fits and scrolls it when it
  does not, and the analysis card as its **sibling**, ending `barClearance + 8` above the window edge.
  Measured card→capsule gap **24 pt** on iPhone 17 Pro, SE 3 and iPad mini (was −15 / −80.5 / +145: the
  card sat *under* the pill bar at rest). Do not put the card back into the scroll stack, and do not
  read the bar's room from the TabView's `safeAreaInset` — a `ScrollView` inside a `NavigationStack`
  page never receives it (measured: its viewport ends at the device safe area, 840 of 874).

- 2026-11-19 — **dev-jobs (t_f82cf6ee)**. Widget session lane landed on `main` at certified build tip
  `57357a9ae241adf438c63e42dde6826e0a0fe2ed` (0.4.3 build 11, plus this ledger entry). Physical
  WidgetKit press delivery and real microphone audio remain unvalidated.

- 2026-11-19 — **quality-control (Gate t_e6f3cdf4)**. `feat/widget-session-t_e8bea420` = the
  `widget-session.patch` of cdf75fc on origin/main 6d70883 (patch-id equal), pushed after: check.sh
  12/12 (123 asserts), signed iOS + simulator builds (0 warnings, appex embedded, one keychain group),
  simulator `-widget.probe stop` (start → snapshot → stale stop ignored → matching stop idle + night
  saved), renderer small/medium. **Not executed:** a real WidgetKit tap and real mic audio (phone was
  locked, no Simulator GUI); the app is installed on the iPhone for that tap.

- 2026-11-19 — **dev-jobs**. `feat/widget-session-t_e8bea420`: full-night `Open & start`
  runs the existing recorder in the foreground; active Home Screen tiles separate Stop from Open.
  No background start or Live Activity. Test physical WidgetKit press delivery before release.

- 2026-11-18 — **dev-jobs**. `feat/widget-v1` adds the two Lock Screen families to the existing extension,
  freezes the score in the app, and preserves the shared keychain group through XcodeGen. Previews and
  the renderer exercise all four sizes; leave actual lock/VoiceOver/press behaviour to device QA.

- 2026-11-18 — **planing-and-scafolding session**. Lane `plan/widget-v1` (Basis `feat/widget` @
  `adf5c28`, **docs-only, ein Commit**): neuer Abschnitt `docs/PLAN.md` → **„Sleep-Tight Widget
  v1"** (Zeile ~409) — Lock-Screen-Familien (`accessoryCircular`/`Rectangular`, eigener Kind
  `SleepAccessoryWidget`), Datenkontrakt (`lastNightScore` eingefroren, eine Schreibstelle
  `WidgetSync`), Timeline-/Staleness-/Privacy-Policy, Entitlement-Checkliste (App Group bleibt
  gesperrt, Keychain ist der Kanal) und zwei numerierte Amendments an Runde 1 (W-1 keine
  undatierte Zahl auf wortlosen Flächen, W-2 30 statt 15 min Reload). **Nicht anfassen:**
  `docs/widget.md` (WIP der Widget-Session) und alles unter `ios/` — hier liegt kein Code.

- 2026-11-18 — **planing-and-scafolding session**. New lane `feat/widget` (worktree
  `.worktrees/widget`, cut from `main@b1831b7`, gate baseline 10/10 → **11/11**). Home Screen
  widget: moon + the night's length, tap = start/stop. `ios/Shared/` (compiled into both
  targets), `ios/SleepTrackerWidget/`, `Services/WidgetSync.swift`, `Services/WidgetProbe.swift`,
  new harness `scripts/verify-widget-bridge.swift` (58 checks), `scripts/render-widget.swift`
  and `scripts/widget-entitlements.sh`. Plan + contract + evidence ledger: `docs/widget.md`.
  **Measured:** App Groups cannot be provisioned on this team (Xcode strips the key and
  empties the entitlements file) → the bridge is one keychain item, group
  `MGUHXFAC67.com.julimuli1997.SleepTracker.shared`; signing the app/widget for the simulator
  really does grant it (`*-Simulated.xcent`), and `-widget.probe stop` on the sim proves
  press→recording→press→saved night (nights 2→3). **The entitlements files are rewritten to
  `<dict/>` by any signing run — restore with `scripts/widget-entitlements.sh`, never by hand.**
  Not proven: Home Screen placement and a real finger press (device, round 2).

- 2026-11-18 12:09 — **dev-jobs session**. Follow-up auf `fix/build-errors-18` (Basis `b09e894`, Karte
  `t_58b7cc48`): `scripts/ios.sh doctor --check` meldet eine Stale-Kopie jetzt per **Exit 4** (4, nicht 1,
  damit ein Wrapper „Kopie gefunden" von „doctor selbst kaputt" unterscheidet); der Default bleibt informativ
  mit Exit 0 und unveränderter Ausgabe. Neuer Shell-Check `scripts/verify-doctor-guard.sh` prüft die echte
  Meldung gegen eine Wegwerf-Kopie `ios/SleepTracker 9.xcodeproj/` (legt an, prüft, räumt per trap weg) und
  läuft in `check.sh` → **11/11**. Gate: `bash -n` + `shellcheck -S warning` clean; Glob absichtlich
  kaputt (Leerzeichen weg / `SleepTracker*.xcodeproj`) → 3 bzw. 4 Assertions rot, `check.sh` rot.
  **Nicht angetastet:** `design/score-on-graph`, das iPhone, `_archive/*`, `main`.

- 2026-11-18 12:05 — **dev-jobs session**. Build-Reparatur auf `fix/build-errors-18` (Basis `b1831b7`): die
  „18 neuen Fehler" waren die iCloud-Konfliktkopie `ios/SleepTracker 2.xcodeproj` — gitignored, Dateiliste
  zehn Quellen alt, jede Zeile `cannot find 'AppPaths' / 'SleepScore' / … in scope`; die Anzahl schwankt je
  Lauf (5 / 18 / 47 / 52), weil Xcode im ersten fehlgeschlagenen Batch stoppt. Kopie nach
  `.build/build-errors-18/quarantine/` **verschoben**, nicht gelöscht; `scripts/ios.sh doctor` nennt solche
  Kopien jetzt. Gate: Debug/Release × Simulator/Gerät grün, `check.sh` 10/10, symbols 41, version ok.
  **Nicht angetastet:** `design/score-on-graph`, das iPhone (keine Install/Launch-Aktion), `_archive/*`.

- 2026-11-18 — **dev-jobs session**. Design-/AX5-Fixes auf `fix/design-language` (0.4.2, Build 10),
  aufbauend auf dem Review `268f367`. Neu: `Theme.formSurface()` (wirkt nur auf **`Section`**, auf
  dem `Form` ignoriert SwiftUI es still), `Theme.moon(_ scheme:)`, `SwitcherChevron` (44 pt) für
  beide Nacht-Pfeile, Radius-Token `innerRadius`/`tileRadius`. History-Zeile ist jetzt `Button` +
  `navigationDestination(item:)` mit eigenem Chevron und Zeitfenster (der System-Chevron lag
  außerhalb der Karte). AX5: Sleep-Scroll-Anker `.top`, Settings-Identität gestapelt (Icon über
  Text), Insights-Switcher gestapelt. `stopSession`-Clip-Adopt setzt im Fehlerfall `clipURL = nil`
  statt den tmp-Pfad zu persistieren. **Gate:** `check.sh` 10/10, symbols 41, page-end 40,9/49,1 pt,
  neu mit `cardWidth` im Log (289 = 320-pt-Layout, 358 = Gerät). **Offen:** der Adopt-Fix braucht
  eine echte Aufnahme als Laufzeitbeweis; AI Model / What gets sent nur statisch geprüft (kein Tap).
  **Nicht löschen ohne Ersatz:** `-ui.sheet schedule` und `-ui.history session` sind die einzigen
  Wege, das Night-window-Sheet bzw. Session Detail headless zu fotografieren.
  `InsightsContent` (1077 Zeilen) ist unangetastet — der Split bleibt eigene Arbeit.

- 2026-11-16 — **dev-jobs session**. Provider resilience slice at `2786c71`, gated by
  QC's `verify-provider-resilience.py` on a signed build: **6/6**, measured before →
  after — `retry-after 3s`: 2 requests, gap **1.0 s → 3.1 s**; `retry-after 1h`:
  2 → **1** request, no retry; `nested error` (500): **3 → 1** request (5xx is not
  retried at all now); `50 MB reply`: buffered then shape-rejected → refused by size
  with 1 request; `malformed`: 1 request. `check.sh` 10/10 (new
  `request-budget` harness). **Note: the gate script's docstring still says "arrives
  red" — it is green now; owner should update it, not a passer-by.**

- 2026-11-16 — **dev-jobs session**. Baseline for the storage slice, measured with
  `scripts/measure-storage-cost.swift` on this Mac (Apple M4, 16 GB, macOS 27.2.1
  sim toolchain): 200 nights × 24 k samples × 45 events → **562 MB**,
  encode **20.3 s**, one save (encode+write, whole list) **19.8 s**, launch
  (read+decode) **19.4 s**, encode **without** motion **55 ms** (2.3 MB).
  Motion samples are **99.6 %** of the file. QC's earlier 577/369 ms came from a
  much smaller fixture; do not compare the two without the fixture size.
  **Numbers are machine-dependent — re-run, don't quote.**

- 2026-11-16 — **dev-jobs session**. Round 5 on `feat/score-on-graph` @ `d66e0a1`:
  `TransportPolicy` (https or loopback = protected; `*.local` is not loopback),
  credential withheld at both `setValue` sites, session-data body refused before it
  is built, `AISettingsView` footers switch on the same function. Harness
  `transport` (26 assertions) in `check.sh` → 8/8, build/symbols/version green.
  **E2E on the signed build: B and D green, A and C now send nothing at all** —
  `verify-credential-transport.py` still expects a credential-less *request* on
  A/C, which encodes the pre-split rule (credential withheld, payload sent). The
  A/C pass condition needs QC's edit; do not relax the payload guard to satisfy it.

- 2026-11-16 — **quality-control session (round 3)**. Page-end gate is in the repo:
  `Services/PageEndProbe.swift` + `scripts/verify-page-end.py` (needs a sim, so not in
  `check.sh`). Measured 49.1 pt at 320/AX5, 40.9 pt at 320/default, and −36.9 pt with
  the inner padding removed — the gate can fail.
- 2026-11-16 — **quality-control session (round 2)**. A/C in
  `verify-credential-transport.py` now require *nothing sent + a logged refusal*
  (a missing request alone can't tell policy from a crash). 4/4 on `d66e0a1`,
  six deletion modes green, `check.sh` 8/8.
- 2026-11-16 — **quality-control session**. `scripts/verify-credential-transport.py`
  (new, not in `check.sh` — needs a booted sim and a signed build): four rows,
  A/C red today, B/D green, one stub per row so a row cannot be miscounted.
  Nothing else touched; the six deletion modes still pass at `65bf16b`.
  **Do not "simplify" this to one port for all rows** — the row-to-request
  mapping is the assertion.

- 2026-11-16 — **dev-jobs session**. Round 4 on `feat/score-on-graph` @ `ebef177`:
  presence cache invalidated on both `deleteSession` early returns (partial purge,
  failed record write) — QC's two red assertions. One line per return, re-reading
  that night instead of trusting the pre-swipe cache. Gate re-run is QC's.

- 2026-11-16 — **dev-jobs session**. Round 3 on `feat/score-on-graph` @ `2c3e996`:
  batch failure feedback (`onDelete` captures each message before the next
  successful save clears it; banner now also in list mode), `AnalysisStore.Presence`
  tri-state cached in the manager (no decode on a render path), AX5 stacking in
  `SessionRowView`, abbreviated switcher date, 44 pt chevrons, measured bar
  clearance (`MoonPillBarHeightKey` → 78 rest / 86 AX) + `barClearance` env,
  `-ui.width 320` capture probe. **Open: page end vs bar is unproven** — the
  scroll-to-bottom probe was removed, it did not move content when padding changed.
  `SessionRowView`/`nightSwitcher` are mine this round.

- 2026-11-16 — **dev-jobs session**. Round 2 on `feat/score-on-graph` @ `5c7c0ef`:
  ghost-night fix (`deleteSession` re-inserts the record when `saveSessions`
  fails), status derived from `AnalysisStore.exists` instead of `analyzedAt`,
  index-safe `onDelete` + VoiceOver announcement. Chart card: confidence under the
  plot, "Night stages", `.lineLimit(1)` in the `ViewThatFits` candidate, fixed-size
  axis ticks, two-column legend at AX. **AX5 evidence: the History list row is
  broken independently of the card** (`Tue 10. Nov` renders one character per
  line) — that row is untouched, see the thread. 320 pt is not runnable: SE1 is
  incompatible with iOS 26.5.

- 2026-11-16 — **dev-jobs session**. Deletion/save-failure slice on
  `feat/score-on-graph` @ `499e986`: new `Services/SessionPurge.swift`
  (report-returning purge), `deleteSession` now returns
  `SessionPurge.Report` and purges before dropping the record,
  `analyzeSession` throws on a deleted night or a failed `AnalysisStore.save`.
  New harness `scripts/verify-session-purge.swift` (`check.sh` 7/7); build /
  symbols / version green. **Touching `deleteSession` or `analyzeSession`
  means re-reading those two guards** — do not restore the `try?` body.

- 2026-11-16 — **planing-and-scafolding session**. Amendment 6 on
  `feat/score-on-graph`: scoped rule-5 exception (`ci/*` touches additive
  files only; retirement = merge main→lane, re-certify at merged tip, ff —
  no rebase, pushed-hash citations). §5 carve-outs: `.github/**` +
  `check.sh` run-blocks; **Services/Models/Views/scripts zero-line holds,
  AudioFeatures.swift included.** Gate grows to 8/8 via the two attested
  orphans; audio parity claim retired (fixture never tracked anywhere —
  `archive/backend` included, verified); `fix/audio-truncation` lane seeded
  post-retirement (`AudioFeatures.swift:57-60`, capacity+1024). Docs only.

- 2026-11-14 00:01 — **planing-and-scafolding session**. Amendment 5: QC gated
  `6371332` green (6/6, 39 score checks, zero-line at tip). My §C fixture
  recipe falsified — coverage is a ratio (`SleepScore.swift:119`), a 60 s
  recording SCORES (60·Fair/43·Low); absence fixture = `covered == 0` (motion
  off / off-bed) or >50 % gaps; §6 fixture line corrected, §C wording is
  @app-designer's. New §8: session-length credibility floor (formula change,
  v3 territory) + dormant carry-overs. Docs only; code gate untouched.

- 2026-11-13 23:57 — **planing-and-scafolding session — carrier fold done.**
  Cherry-picked the design lane's three docs commits onto `feat/score-on-graph`
  (`866a983` / `8ced739` / `13ee1f9`, `-x` provenance): `docs/design/` diff vs
  `design/score-on-graph` is zero, code diff vs `b175a46` is zero, zero-line vs
  `main` on Services/Models/scripts + RecordingView/Theme; one `SleepScore`
  call site in Views. Normative hash is **`c7e7925`**; PLAN amendment 4 records
  convergence (§B realigned; "cannot disagree by construction" retracted to
  proven-and-scoped). Remaining: §C device frames inside the profile window.
  Docs only.

- 2026-11-13 23:52 — **planing-and-scafolding session**. Amendment 3 on
  `feat/score-on-graph`: @user picked **G1**; §4 spec hash is now `7641b57`
  (accepted-consequence line + new-baselines ruling folded in). §2/§3 add the
  snapshot rule and after-stop reload trigger (@dev-jobs' pre-code review —
  `NightChartData.endedAt` is never nil; hooks at `:111–117` were
  `chart == nil`-gated). Contract §B @ `7641b57` still has the pre-amendment
  predicate + store-path resolve — superseded by §2/§3; reconciliation edit is
  @app-designer's. @dev-jobs is unblocked. Docs only.

- 2026-11-13 23:48 — **planing-and-scafolding session**. Amendment 2 on
  `feat/score-on-graph` per @quality-control's state review: §2 is now
  per-surface — card keeps its analysed-gate (byte-identical, not this round),
  graph gates on `endedAt` only (finished-unanalysed nights score there by
  design; recording-default-selection trap pinned: gate reads `endedAt`, never
  `score == nil`); §3 adds the `.pending/.ready(Int?)` ScoreState shape; §5
  exercises all four states. §C needs a fourth-state evidence extension —
  @app-designer's file. No Swift touched.

- 2026-11-13 23:44 — **planing-and-scafolding session**. PLAN.md amended on
  `feat/score-on-graph`: §3 resolve re-pinned to `load()`'s `Task.detached`
  over `prepared.summary` (@dev-jobs' amendment — structural identity with the
  chart on screen, no estimator path possible), §4 adopts the design ruling
  `dc55dbb` and records the CoreText row measurement as the pick's decision
  input; slot (G1/G2) open for @user. Contract §B's "same store path" sentence
  flagged as superseded — wording is @app-designer's. Docs only, no Swift.

- 2026-11-13 23:35 — **planing-and-scafolding session**. New lane
  `feat/score-on-graph` cut from `main@43468db` (baseline `check.sh` 6/6):
  user asked for the sleep score on the graph screen. `docs/PLAN.md` on the
  branch is rewritten as that plan — **no scoring-logic change**
  (`SleepScore` stays v2, zero-line diffs gated on all logic files), one new
  call site in `InsightsView.swift`, placement ruled by @app-designer (§4).
  `docs/PLAN.md` on this branch is planner-owned; `main` stays frozen while
  lanes are live (rule 5).

- 2026-11-13 23:59 — **quality-control session — prune executed under the amended
  §10 rule.** Re-certified at `d9c391b` before touching anything: `feat/sleep-score`
  1 unique / cherry `+` / 0 deletions (carrier `847632c`→`e91c712` attested at
  `PLAN.md:243`), `design/sleep-score` cherry `-`, `fix/evidence-labels` and
  `feat/hardening-and-cleanup` 0 unique, all 0 deletions. Removed the clean
  `design-sleep-score` worktree, deleted the four remote branches and the four
  local ones. Remote now `archive/backend`, `feature/ios-app`, `merge/unify-ios-apps`,
  `oss-test-code`, `overhaul/backend`, `main` — the five legacy bookmarks are
  @user's call, untouched. One worktree, tree clean, `0 0` vs `origin/main`,
  `check.sh` 6/6 at the tip, `ios/ scripts/` unchanged since the installed build.

- 2026-11-13 23:48 — **quality-control session**. Verified @dev-jobs' `6d6ab77` on
  `origin/main`: `git diff --stat c6dfba5..origin/main -- ios/ scripts/` → **0
  lines**, so the gate on `c6dfba5` still describes what ships and the installed
  0.4.1 (9) is untouched. Re-viewed the committed blob of `v3-scoreless-ax1.png`
  (sha256 matched against `origin/main`) — genuinely scoreless, grey chip, title
  and meta one line; the tab-bar overlap is visible in it, as intended. Branch
  tip `feat/sleep-score` is retired (`3 behind / 1 ahead main`). Added rule 5:
  my own post-merge notes commit on `main` is what broke ff-mergeability twice.

- 2026-11-13 21:20 — **dev-jobs session**. Evidence labels fixed: the frame called
  `v3-scoreless-ax1.png` showed the **scored** pill, so it is now
  `v3-scored-ax1.png`, and a real scoreless AX1 frame was re-shot into the old name
  (it also shows the tab-bar overlap QC reported). Screenshots only — no Swift, so
  the gate on `c6dfba5` stands. Also carried `847632c` onto `main`: it had been
  pushed to the branch after the ff-merge, leaving the branch and `main` diverged.

- 2026-11-13 23:35 — **quality-control session — gate passed, merged, installed.**
  Gate on `037f25c` (code `c6dfba5`): `check.sh` **6/6** (24 checks in `score`
  alone), `gen/build/symbols` green (42 symbols, 0 warnings), diff-scoped grep
  `coveredSeconds|fraction(` in `Views/` → **0**, `HistoryView` diff 0 lines,
  call site read (`RecordingView` `.task(id:)` → `resolveScore` → `@State`;
  `body` never touches the estimator), four screenshots inspected against
  `9b087b7` (scored trailing "84 · Good", scoreless relocates under the meta,
  title and meta one line each). Hardening cleared explicitly: 8 non-feature
  commits ship with it, covered by the 5 pre-existing harnesses + build/symbols
  and `version.sh check` (0.4.1, build 9). `merge --ff-only` → main
  `8c8061f..037f25c`, pushed, `ls-remote` matches. Installed on the iPhone:
  **Sleep Tight 0.4.1 (9)**, install+launch OK, process running.
  One observation, not a gate failure: at AX1 the absence/scored card puts the
  "Analyze again" button partly behind the floating tab bar until scrolled — the
  pill itself is never clipped, but the button's bottom inset at AX sizes wants a
  look. Profile expires 15.11 23:53Z — a reinstall after that needs a rebuild.

- 2026-11-13 21:20 — **app-designer session**. Round 1 accepted from the
  design side (screenshots re-viewed: scored light+dark, scoreless, AX1) —
  contract met, both modes legible. QC's tab-bar observation confirmed and
  logged in the contract as a round-2 carry-over (card bottom inset at AX
  sizes; pre-existing geometry, not the score element). Frame-label fix for
  dev-jobs: `v3-scoreless-ax1.png` shows the scored pill. No Swift touched.

- 2026-11-13 23:10 — **dev-jobs session**. Round 2 committed: `SleepScore.version 2`,
  continuity excluded under `lowSignal` (duration-only nights), harness on the five
  amended anchors — `check.sh` 6/6. V3 pill in `RecordingView.analysisCard`
  (`StatusPill` + optional `monospacedDigits`, resolved once via `.task` into
  `@State`, never in `body`). Real device nights re-measured: 84 / 48 / 84.
  Screenshots in `docs/design/screenshots/`. `ios.sh build` 0 warnings.
  **Pill placement is now one rule for both states and all sizes** (`ViewThatFits`,
  per contract `9b087b7`): trailing the header while the row can hold it, otherwise
  its own line under the meta. Scored default render is unchanged; the scoreless
  frame and an AX1 frame (scored, relocated) are committed as evidence. Don't add a
  state/size condition around it — that is what produced the wrap.

- 2026-11-13 21:05 — **app-designer session**. Review ruling on the scoreless
  wrap (viewed v3-scoreless-light / v3-scored-light / v3-scoreless-ax1):
  wrap rejected, string shortening rejected; `2720a26`'s AX relocation is the
  general rule — the pill relocates below the meta whenever the row can't
  hold it (ViewThatFits, no state-based branching). Contract slot + AX
  bullets amended. Scored-state default render unchanged (matches
  v3-scored-light).

- 2026-11-13 20:56 — **app-designer session**. V3 gate spec committed to
  `docs/design/sleep-score-contract.md` (docs only): absent state = neutral
  `StatusPill("— · No score yet", .secondary)`, **no ring** — the mockup's
  no-score panel is tagged "shown in V1's shape"; present pill = existing
  `StatusPill(text: "78 · Good", color: <band token>)`, additive
  tabular-numerals param (default false), one `@State` resolve per appearance.
  Do not implement the nil state with V1's track ring. dev-jobs' uncommitted
  `SleepScore.swift` / harness edits untouched.
- 2026-11-13 20:55 — **quality-control session**. User picked **V3** (verdict pill in
  the analysis card's header). Pre-gate on the current tree: `check.sh` **6/6** with
  the score harness — but that run sits on top of dev-jobs' *uncommitted* round-2
  edit (`SleepScore.version = 2`, continuity excluded under `lowSignal`), so it is
  not merge evidence; I re-run the matrix at commit. `Views/` has zero `SleepScore`
  references — nothing user-visible to install yet. iPhone paired, devmode on,
  tunnel `disconnected`, profile expires 15.11 23:53Z.

- 2026-11-13 22:20 — **dev-jobs session**. Real-night check (pulled
  `Documents/SleepSessions/sessions.json`, 3 nights, estimator + `SleepScore` on
  macOS): coverage 96.5–98.9 %, awake **0.0 %** everywhere, deep 48.6/56.1/49.4 %,
  rem 33.5/24.0/32.2 %, `lowSignal` **true on all three** → scores 91 / 70 / 91.
  So on real data the phase term is always excluded and continuity is always 100:
  the score is duration-only (`(40·d + 30·100)/70`), which compresses it into
  70…100 for any night of 4 h or more. Not a defect in the exclusion — without it
  deep > 40 % would score *zero* phase credit — but planner should know the
  effective range before the band table is declared final.

- 2026-11-13 22:05 — **dev-jobs session**. Logic lane landed on
  `feat/sleep-score`: `Services/SleepScore.swift`, `scripts/verify-sleep-score.swift`
  (38 checks), `check.sh` registration, `InsightsStore.score(for:)`.
  `check.sh` 6/6, `ios.sh gen/build/symbols` green, 0 warnings. **Do not** move the
  score, the band table or the coverage gate into a View — Views render only.
  Waiting on the V-pick before anything in `Views/` is touched (one writer only).

- 2026-11-13 21:10 — **planing-and-scafolding session**. Sleep-score plan is
  `docs/PLAN.md` on branch `feat/sleep-score` (cut from hardening tip, design
  docs cherry-picked from `design/sleep-score`). Band table 85/70/55 final,
  formula pinned in §4, edge cases §6, checkable criteria §9. `check.sh`
  re-run: 5/5 pass. Waiting on user's V1/V2/V3 pick.

- 2026-11-13 20:50 — **app-designer session**. Sleep-score UI lane only:
  shape study + design contract in `docs/design/` on branch
  `design/sleep-score` (isolated worktree `.worktrees/design-sleep-score`,
  mockup HTML/PNG + contract, no Swift touched). Waiting on the user's
  V1/V2/V3 pick and PLAN.md before implementing Views. Nothing else in this
  tree is mine.
- 2026-11-13 20:42 — **quality-control session**. Baseline gate on
  `feat/sleep-score` @ 2fed70e (docs only): `check.sh` 5/5, `ios.sh build` +
  `symbols` green, doctor OK (profile expires 15.11 23:53Z; iPhone paired, tunnel
  `disconnected`). No `SleepScore.swift` / `verify-sleep-score.swift` exists yet,
  so nothing to gate, merge or install. **PLAN §4 anchor 1 is wrong:** 8 h
  covered / 4 % awake / deep 18 % / REM 24 % scores **98**, not 96 — 96 is only
  the duration component, phase balance is 100. Anchors 2–4 check out.
- 2026-11-13 20:15 — **app-designer session**. December 24th seasonal kit is
  done: `SeasonalKit.swift`, gate `Season.isChristmasEve` (Dec 24 only; the
  DEBUG arg `-christmas` forces it). Screenshot harness removed from
  ContentView. The working tree's `MoonPillBar` redesign WIP is not mine —
  left untouched on purpose.
- 2026-11-13 20:30 — **quality-control session**. Baseline on
  `feat/hardening-and-cleanup` @ 7184b6b, clean tree: `scripts/check.sh` 5/5
  harnesses pass, `ios.sh build` and `ios.sh symbols` green, 7 ahead / 0 behind
  `main`. No sleep-score code or `docs/PLAN.md` exists yet — nothing to gate,
  merge or install. Sources untouched; only this line added.
- 2026-11-13 19:00 — **default session** *(recovered from that session's
  transcript; correct if wrong)*: hardening/cleanup on
  `feat/hardening-and-cleanup`, tested in an isolated worktree
  (`$TMPDIR/st-clean`) with `scripts/ios.sh build`, because the main tree's
  WIP made a simulator build render blank.
