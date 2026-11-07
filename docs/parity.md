# Parity: what the backend did, and what does it now

The requirement is "the same functionality as with the backend, entirely on the
iPhone". This table is the definition of that, so it can be checked instead of
argued about.

| # | Backend capability | On-device equivalent | State |
| --- | --- | --- | --- |
| 1 | Auth, accounts, JWT, 30-day expiry | — (single user, device owns the data) | **removed** |
| 2 | Session / event / motion storage (SQLite) | `sessions.json` + `AudioClipStore` | **done** |
| 3 | Acoustic enrichment (PyAV + numpy) | `AudioFeatures` (vDSP), verified equal to the original | **done** |
| 4 | Transcription (faster-whisper) | `SpeechTranscriber` (Apple Speech, offline) | **done** — WhisperKit pending |
| 5 | `POST /analyze` + worker + status polling | `SleepSessionManager.analyzeSession` (on demand) | **done** |
| 6 | `GET/POST /agent`, latest run, history | `AnalysisStore` + `SessionAnalysis` | **done** |
| 7 | `/agent/preview` (payload before sending) | `PayloadBuilder` + `StoredAnalysis.payloadJSON` | **done**, UI pending |
| 8 | Privacy policy (6 switches) | `LocalSettings.policy()` (UserDefaults) | **done** |
| 9 | `GET/PUT /settings/llm`, provider presets, `/llm/test` | `LocalSettings` + Keychain + `ProviderClient.test` | **done**, UI pending |
| 10 | `GET /storage` (clips, bytes, disk) | `LocalSettings.storageSummary()` | **done**, UI pending |
| 11 | Session list from the server | `savedSessions` | **done** |
| 12 | `GET .../events/{id}/audio` | local clip in `Clips/` | **done** (until the next recording) |
| 13 | Findings with `event_ids` deep links | `AnalysisFinding.localEventIDs` | **done** |
| 14 | Audit trail (`agent_runs`: payload + raw reply) | `StoredAnalysis` (payload snapshot, raw reply, fingerprint) | **done** |

Everything in the data path is now local. What is left is UI that still calls the
deleted `APIClient`: `HistoryView` (analyze button, analysis display, preview),
`AISettingsView`, `PrivacyView`, and the upload card in `RecordingView`. Until those
are rewired, the screens are the only part that still expects a server.

## Deliberate differences

* **Audio lives one night.** The backend kept every clip; here the next recording
  deletes the previous night's audio and only transcript, metrics and analysis
  survive. This is why transcription runs right after a stop instead of waiting for
  an on-demand tap.
* **Event ids in the payload are indices.** `AudioEvent.id` is a UUID; the prompt
  wants small integers. `AnalysisStore` keeps the citation mapping.
* **No retry queue.** There is nothing to retry against: one call, one result, stored
  or not stored.

## Still open

1. WhisperKit behind `Transcriber` (measured on a real clip, model download verified).
2. Rewire the four views; delete `APIClient` and `APIClient+AI`.
3. Export (share sheet → ZIP of `sessions.json`, clips, analyses): without a server the
   phone is the only copy.
4. README + a small test target with the two properties worth keeping from the old
   suite: injected instructions travel as data, and hallucinated event ids are
   dropped.
