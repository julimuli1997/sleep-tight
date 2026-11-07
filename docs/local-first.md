# Local-first: no backend

**Decision.** Sleep Tight runs entirely on the iPhone. Audio is cached on the
device and never uploaded anywhere. The only thing that leaves the phone is a
**text payload** (transcript + acoustic metrics + motion summary) sent straight to
the model provider the user configured.

That retires the FastAPI service, its SQLite database, the clip storage and the
account system. The full backend lives on in the `archive/backend` branch.

## What runs where

| Piece | Where | Notes |
| --- | --- | --- |
| Recording, event economy, clips | iPhone | already local; `AudioClipStore` keeps a byte/age budget |
| Session store | iPhone | `Documents/SleepSessions/sessions.json`, atomic writes |
| Acoustic metrics | iPhone | `AudioFeatures.swift` — port of the backend's `acoustics.py` |
| Transcription | iPhone | Apple Speech, `requiresOnDeviceRecognition` (offline) |
| Prompt assembly + privacy filter | iPhone | ported from `privacy.py`, whitelist not blacklist |
| Model call | iPhone → provider | user's key in the Keychain |
| Alarm | iPhone → AlarmKit | system alarm, see `docs/auto-start.md` |
| Server, database, clip hosting | — | **gone** |

Audio never crosses the network boundary. That is a hard rule, not a default: it is
why the transcript exists, and why the payload is a whitelist of documented keys.

## Verified so far

`AudioFeatures` reproduces the backend's numbers **exactly** for the reference clip
`storage/1_4bd89852cba3.m4a` — peak 0.1 dBFS, rms −29.9 dBFS, zcr 2186.6/s, centroid
960.0 Hz, band energies identical. The harness compares against values measured by
running the original Python implementation, not against notes:

```bash
swiftc -parse-as-library -O -o /tmp/verify-features \
  scripts/verify-audio-features.swift ios/SleepTracker/Services/AudioFeatures.swift
/tmp/verify-features storage/1_4bd89852cba3.m4a
```

## Built, not yet wired into the UI

* `Services/SpeechTranscriber.swift` — offline transcription (`requiresOnDeviceRecognition`).
  A missing on-device model throws; it never falls back to a network recognizer,
  because that would silently break the "audio stays here" promise.
* `Services/ProviderClient.swift` — both wire formats from the old `llm.py`
  (`openai` chat/completions with Bearer, `anthropic` messages with `x-api-key`),
  `max_tokens` 1200, temperature 0, optional JSON mode, ephemeral URLSession.
* `Services/PayloadBuilder.swift` — the egress whitelist and the prompt. Event ids are
  sent as 1-based indices (`eventIDMap` maps citations back to local UUIDs), the
  envelope key is fixed, transcripts are sanitized (control/ANSI stripped, collapsed,
  capped), and the budgets are 60 events / 2000 transcript chars.
* `Services/AnalysisEngine.swift` — enrich (acoustics + transcripts) → payload → one
  provider call → **closed-key** validation (extra or missing keys are errors),
  citations filtered against what was sent, one retry with the validator's complaint
  fed back as data, raw reply capped at 4 kB for audit. Transcription sits behind a
  `Transcriber` protocol; WhisperKit is the chosen implementation and lands next.
* `KeychainHelper` stores the provider key (`AfterFirstUnlock`); `project.yml` has
  `NSSpeechRecognitionUsageDescription`, and `NSAllowsArbitraryLoads` is gone — the
  only outbound call left is HTTPS (local networking stays for a LAN Ollama).

## Remaining work (in order)

1. *(done)* `Services/SpeechTranscriber.swift` — `SFSpeechRecognizer(locale:)`,
   `SFSpeechURLRecognitionRequest` with `requiresOnDeviceRecognition = true`,
   `supportsOnDeviceRecognition` checked before use. Transcribe at most the loudest
   N clips (`maximumTranscriptions`), because 60 clips would mean minutes of audio
   and the summary does not get better from the quiet ones. Needs
   `NSSpeechRecognitionUsageDescription`.
2. *(done)* `Services/ProviderClient.swift` — `POST {base}/chat/completions` with the model
   from settings and the key from the Keychain (`kSecAttrAccessibleAfterFirstUnlock`,
   never logged). Strict decoding of the answer; a malformed reply is an error, not a
   half-filled summary.
3. `Services/LocalAnalysis.swift` — build the payload (transcript + `AudioFeatures`
   + motion summary) honouring `PrivacyPolicy`, reuse the system prompt from
   `archive/backend:app/services/analysis_worker.py`, and validate the result shape.
4. Model: `SleepSession.analysis: SleepAnalysis?` (summary, quality score, insights,
   model, createdAt); per-event `features` + `transcript`. Optional fields, so old
   `sessions.json` files keep decoding.
5. `SleepSessionManager`: `stopSession()` → analyse instead of upload; delete
   `uploadSession`, `uploadStatus`, `remoteID` sending, `client_id` machinery.
6. `APIClient` → reduce to provider configuration; delete auth, sessions, events,
   motion, clip download, 429 handling.
7. `ContentView`: drop the `isAuthenticated` gate; delete `LoginView`.
8. `HistoryView`: render `session.analysis` (no `/agent` round trip).
9. `AISettingsView` / `PrivacyView`: write to UserDefaults/Keychain instead of the
   server.
10. `project.yml`: add `NSSpeechRecognitionUsageDescription`; drop
    `NSAllowsArbitraryLoads` — with no LAN backend every request is HTTPS.
11. Delete `scripts/api-smoke*.swift` and the `smoke` subcommand; `server.sh` and
    `scripts/serve.sh` are gone with the backend.
12. README: describe the local-first app, and how to set the provider key.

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
  (share sheet, zip of `sessions.json` + clips) is the natural next safeguard.
* The provider key now lives on the device. It is the one secret the app holds, so
  it belongs in the Keychain and nowhere else — not in UserDefaults, not in logs.
