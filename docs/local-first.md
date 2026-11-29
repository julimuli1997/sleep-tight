# Local-first: no backend

**Decision.** Sleep Tight runs entirely on the iPhone. Audio is cached on the
device, and automatic analysis never uploads it. What leaves the phone is a
**text payload** (transcript + acoustic metrics + motion summary) sent straight to
the model provider the user configured — plus, only when the user taps **Transcribe**
on one clip, that clip's 40-second WAV parts to the separate speech endpoint the user
configured.

That retires the FastAPI service, its SQLite database, the clip storage and the
account system. The full backend lives on in the `archive/backend` branch.

## What runs where

| Piece | Where | Notes |
| --- | --- | --- |
| Recording, event economy, clips | iPhone | already local; `AudioClipStore` keeps a byte/age budget |
| Session store | iPhone | `Documents/SleepSessions/sessions.json`, atomic writes |
| Acoustic metrics | iPhone | `AudioFeatures.swift` — port of the backend's `acoustics.py` |
| Transcription | iPhone | Apple Speech, `requiresOnDeviceRecognition` (offline) for analysis; manual per-clip Transcribe uses its own endpoint |
| Prompt assembly + privacy filter | iPhone | ported from `privacy.py`, whitelist not blacklist |
| Sleep phases (Insights tab) | iPhone | `SleepPhaseEstimator` — inferred from motion, see `docs/insights.md` |
| Model call | iPhone → provider | user's key in the Keychain |
| Alarm | iPhone → AlarmKit | system alarm, see `docs/auto-start.md` |
| Server, database, clip hosting | — | **gone** |

Audio never crosses the network boundary during recording or automatic analysis. That
is a hard rule, not a default: it is why the transcript exists, and why the payload is a
whitelist of documented keys. The one exception is explicit and manual: **Transcribe**
on a single clip uploads that clip to the separate speech endpoint.

## Verified so far

The parity claim that used to stand here — `AudioFeatures` reproducing the backend's
numbers exactly for the reference clip `storage/1_4bd89852cba3.m4a` — is **retired**.
That clip came from the old server's clip storage and was never tracked in any ref
(`archive/backend` included), so the comparison cannot be re-run by anyone.
`docs/PLAN.md` §3 records the sweep and the decision that replaced it.

`scripts/verify-audio-features.swift` still exists, but its expected values belong to
that one missing clip: it is a manual harness that only means something when pointed at
a clip you measured yourself, and it is deliberately not part of `scripts/check.sh`.

## The pieces, and where they run

* `Services/SpeechTranscriber.swift` — offline transcription (`requiresOnDeviceRecognition`).
  A missing on-device model throws; it never falls back to a network recognizer,
  because that would silently break the automatic-analysis promise.
* `Services/SpeechTranscriptionService.swift` — the explicit manual path. It converts
  one tapped clip to 16 kHz mono 16-bit WAV, splits it into 40-second parts, and uploads
  them sequentially with the separate speech key. Temporary files are deleted on success,
  throw and cancel; cleartext non-loopback addresses are refused.
* `Services/ProviderClient.swift` — both wire formats from the old `llm.py`
  (`openai` chat/completions with Bearer, `anthropic` messages with `x-api-key`),
  temperature 0, optional JSON mode, ephemeral URLSession.
* `Services/PayloadBuilder.swift` — the egress whitelist and the prompt. Event ids are
  sent as 1-based indices (`eventIDMap` maps citations back to local UUIDs), the
  envelope key is fixed, transcripts are sanitized (control/ANSI stripped, collapsed,
  capped), and the budgets are 60 events / 2000 transcript chars per event, 12 000 in
  total.
* `Services/AnalysisEngine.swift` — enrich (acoustics + transcripts) → payload → one
  provider call → **closed-key** validation (extra or missing keys are errors),
  citations filtered against what was sent, one retry with the validator's complaint
  fed back as data, raw reply capped at 4 kB for audit. Transcription sits behind a
  `Transcriber` protocol; WhisperKit is the chosen implementation and lands next.
* `KeychainHelper` stores **two** secrets under separate accounts: the model provider
  key and the manual speech key (`AfterFirstUnlock` each, never migrated into one
  another). `project.yml` has `NSSpeechRecognitionUsageDescription`, and
  `NSAllowsArbitraryLoads` is gone — the only outbound calls left are HTTPS (local
  networking stays for a LAN Ollama). There are two destinations: the provider address
  for analysis, and the speech address for one tapped clip.
* `Documents/SleepSessions/sessions.json` holds each event's transcript, so it is
  third-party speech: excluded from iCloud/iTunes backup and written with
  `completeFileProtectionUntilFirstUserAuthentication`, like the analysis files. An
  install upgrading from a build without either attribute gets both on the next read.

## Verified on the device (7 Nov 2026)

The whole path ran on the iPhone against `ollama.com/v1` +
`deepseek-v4.1-flash`, on the night of 7 Nov (1 event, 28 motion samples):

```
analysis probe: 1 saved night(s) before the run
analysis probe: event E2AF663D type=talking … exists=false features=false
analysis probe: OK in 6605 ms — quality=5 confidence=0.15 findings=3 model=deepseek-v4.1-flash
analysis probe: finding Single short audio event at session start (90%) cites=[1] mapped=["E2AF663D"]
analysis probe: stored payload 1002 chars, fingerprint e4491f939a50
```

`Documents/analysis-probe.log` + `analysis-probe-payload.json` are pulled with
`devicectl device copy from`; `-analysis.probe YES` runs one analysis at launch, and
`-provider.importKey YES` stores the key from `Documents/provider-key.import` and
deletes the file (the key never appears in a launch argument). Both are inert without
the flag.

Two findings from that run that are now fixed in code, and both were silent:

* **The data container moves on reinstall.** `clipURL` is stored as an absolute
  `file://` path containing the container UUID; after an app update every stored path
  points at a directory that no longer exists. Playback greys out and `AudioFeatures`
  measures nothing, so the model receives a payload **without metrics while the audio
  is still on disk**. `ClipLocator` resolves by file name first, stored path second.
  Measured after the fix: payload 475 → 1002 chars, features persisted on the session
  (peak −0.6 dBFS, zcr 2376.2/s, centroid 557.2 Hz — identical to the macOS harness).
* **`deepseek-v4.1-flash` is a reasoning model.** At `max_tokens: 1200` it spent the
  whole budget on reasoning and returned `finish_reason: length` with empty content:
  measured 1200 completion tokens, ~4.7 kB of `reasoning`, no `content`. It answers at
  2048 (965 tokens, ~2.3 kB thinking). The analysis now asks for 4096 and retries once
  at 8192 on truncation; the connection test asks for 256 instead of 16.

## Remaining work (in order)

1. *(done)* On-device transcription, provider client, payload builder + validation.
2. *(done)* Remove the upload path: `uploadSession`, `UploadStatus`, `remoteID`
   sending, clip download, the `Cache/` directory, the 429 machinery.
3. *(done)* `APIClient` deleted. Settings, the sharing policy, the analysis run and the
   payload preview are wired to `LocalSettings` / `AnalysisStore` / `PayloadBuilder` /
   `ProviderClient` directly — there is no HTTP client class left at all.
4. *(done)* `HistoryView` renders the stored `SessionAnalysis` (no `/agent` round trip),
   with citations resolved to local event ids.
5. *(done)* `AISettingsView` / `PrivacyView` write to UserDefaults + Keychain, and
   *Settings → AI Model* is reachable (it never was before this round).
6. *(done)* `scripts/api-smoke*.swift` and the `smoke` subcommand are gone.
7. *(done)* `README.md` was rewritten for the local-first app: build with `scripts/ios.sh`,
   provider key in Settings, one night, the graph, sounds, limits, troubleshooting. The
   backend-era sections (ports, `install.sh`, login, `/docs`) and `docs/parity.md` are gone.
8. WhisperKit as the transcription engine (Apple Speech is what runs today).
9. An export (share sheet, zip of `sessions.json` + clips): reinstalling the app loses
   the nights unless the container survives.

## Audio lifecycle: one night, then gone

The audio is a cache, not an archive. The moment the next recording opens the
microphone, every clip from earlier nights is deleted and only what was derived from
it stays on the session: transcript, acoustic metrics, motion summary, analysis.

That rule forces one ordering decision: **transcription cannot wait for an on-demand
tap.** If it did, a night nobody analysed before bedtime would be deleted untranscribed
and keep nothing at all. So `stopSession()` enriches locally right away — metrics and
transcript, no network — and only the model call stays on demand.

`SleepSessionManager.discardAudio(ofEarlierNights:)` does the deletion and clears the
dangling `clipURL`s in the same pass, so History loses playback but keeps its content.
The byte/age budget in `AudioClipStore` remains as a backstop for the current night.

## Consequences worth stating

* No account, no token, no 30-day expiry problem — the login layer disappears.
* No idempotency problem: nothing is retried against a server, because nothing is
  sent. `client_id`/`unique(user_id, client_id)` exist only in the archive.
* Reinstalling the app loses the nights unless the container is restored; an export
  (share sheet, zip of `sessions.json` + clips) is the natural next safeguard. The
  night list is now outside the backup on purpose — it carries transcripts — so the
  export matters more, not less.
* **Two** secrets live on the device, in two Keychain accounts: the model provider key
  and the speech key. Both belong in the Keychain and nowhere else — not in
  UserDefaults, not in logs, never merged into one item.
* `sessions.json` is not the only local file with speech in it: `Analysis/<uuid>.json`
  keeps the payload snapshot, and both are backup-excluded and protected at rest.
* There is no `.env` and no environment variable to set. The app reads none, the
  scripts read none, and the backend's `.env.example` (secrets, database URL, CORS,
  Whisper and analysis-worker tuning) was deleted with the service; those values live
  on in `archive/backend` for reference only.
