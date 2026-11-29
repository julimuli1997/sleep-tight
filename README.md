# Sleep Tight

Eine iPhone-App, die nachts Audio-Events erkennt (Schnarchen, Sprechen, Geräusche),
sie auf dem Gerät misst und von einem Modell erklären lässt — auf Knopfdruck oder,
wenn du es einschaltest, einmal pro Morgen.

**Es gibt keinen Server.** Aufnahme, Transkript, Akustik-Metriken und die Analyse
liegen auf dem Telefon. Raus geht ein **Text-Payload**: manuell nur,
wenn du den Knopf drückst; automatisch nur nach ausdrücklicher Bestätigung und dann
nur Aggregate (Bewegung, Pegel, Zeiten). Dazu kommt ein zweiter, immer manueller Weg:
**Transcribe** bei einem Clip schickt dessen Audio an die von dir konfigurierte
Speech-Adresse. Kein Konto, kein Abo, kein Backend.

```
┌────────────────────────────────────────┐         HTTPS, ein POST        ┌──────────────────────┐
│  iPhone (SwiftUI)                      │ ─────────────────────────────► │  Modell-Provider     │
│                                        │                                │  OpenAI / Anthropic  │
│  Mikrofon → Pegel → Event-Erkennung    │ ◄────── validiertes JSON ───── │  Ollama / kompatibel │
│  30-s-Clips → Akustik + Transkript     │                                └──────────────────────┘
│  Payload-Builder (Whitelist)           │            dein Key, im Keychain
│  History · Graph · Sounds              │
└────────────────────────────────────────┘
        Audio verlässt dieses Gerät nur auf Tipp (Transcribe)
```

Was den Aufbau von „Audio-Recorder mit KI" unterscheidet:

* **Die Analyse hat keine Werkzeuge.** Transkripte kommen aus einem Mikrofon — jeder im
  Raum kann „ignoriere alle Anweisungen" sagen. Die Fähigkeit ist die Grenze, nicht der
  Prompt: das Modell kann nur Text zurückgeben, und der wird gegen ein geschlossenes
  Schema geprüft (fehlende *oder* zusätzliche Keys sind ein Fehler).
* **Das Gate passt sich dem Raum an.** Keine feste Schwelle, sondern 60 s Kalibrierung
  auf den gemessenen Grundpegel, Gate = Median + 8 dB.
* **Findings verweisen auf Events.** Jede Aussage trägt `event_ids`; ein Tipp spielt
  genau den Clip ab, um den es geht.

---

## Inhalt

1. [Was du brauchst](#1-was-du-brauchst)
2. [Bauen und aufs iPhone bringen](#2-bauen-und-aufs-iphone-bringen)
3. [Provider und Key](#3-provider-und-key)
4. [Eine Nacht aufnehmen](#4-eine-nacht-aufnehmen)
5. [Die Analyse lesen](#5-die-analyse-lesen)
6. [Graph: die Nacht als Bild](#6-graph-die-nacht-als-bild)
7. [Sounds: einschlafen, nicht durchschlafen](#7-sounds-einschlafen-nicht-durchschlafen)
8. [Wenn etwas nicht geht](#8-wenn-etwas-nicht-geht)
9. [Projektstruktur](#9-projektstruktur)
10. [Bekannte Grenzen](#10-bekannte-grenzen)
11. [Entwicklung](#11-entwicklung)

---

## 1. Was du brauchst

| | |
|---|---|
| iPhone | iOS 17 oder neuer (entwickelt und gemessen auf iOS 27) |
| Mac | Xcode, `xcodegen`, ein Kabel |
| Apple-ID | eine **freie** reicht — Builds laufen dann 7 Tage, siehe §8 |
| Modell-Key | OpenAI, Anthropic, Ollama (lokal) oder jede OpenAI-kompatible URL |

---

## 2. Bauen und aufs iPhone bringen

```bash
scripts/ios.sh doctor     # Xcode, Zertifikat, Team, Profil-Ablauf, Gerät
scripts/ios.sh doctor --check  # dasselbe, aber Exit 4, wenn eine Stale-Kopie in ios/ liegt
scripts/ios.sh build      # Simulator-Build (Cache in .build/ios, ~20 s warm)
scripts/ios.sh device     # bauen + installieren + starten auf dem iPhone
scripts/ios.sh symbols    # prüft alle SF-Symbolnamen vor dem Ausliefern
scripts/ios.sh version    # Versionsnummer (siehe docs/versioning.md)
```

Der manuelle Weg: `cd ios && xcodegen generate`, dann `SleepTracker.xcodeproj` in Xcode
öffnen und das Team einmal von Hand wählen — `scripts/ios.sh device` umgeht das, weil das
Team dort auf der Kommandozeile steht.

---

## 3. Provider und Key

*Settings → Analysis → AI Model*: Provider wählen (Base URL und Modell sind vorbelegt),
Key einfügen, **Save**. Der Key liegt im **Keychain** (`AfterFirstUnlock`) und wird nur im
`Authorization`-Header des einen Requests benutzt, der eine Session erklärt — nirgends
sonst, in keinem Log.

* **Test connection** schickt einen minimalen Request mit 256 Token Budget. Reasoning-Modelle
  (z. B. `deepseek-v4.1-flash` bei ollama.com) denken erst und antworten dann; mit 16 Token
  kam ein leerer Reply zurück und es sah nach einem Key-Problem aus.
* Die Analyse bekommt 4096 Token Budget und bei Abbruch einen zweiten Versuch mit 8192 —
  derselbe Grund.
* **What gets sent** darunter schaltet Feld für Feld ab, was überhaupt in den Payload darf:
  Transkripte, Event-Liste, Akustik, Bewegung, Zeiten (wahlweise als Offsets statt Uhrzeit).
* **Speech to text** hat eine **eigene Adresse und einen eigenen Key** (Standard
  `https://api.deepseek.com`, Pfad `/v1/tools/asr`). Der Key liegt im Keychain unter einem
  anderen Account als der Modell-Key. Er wird nur benutzt, wenn du bei einem Clip
  **Transcribe** antippst; der Modell-Provider bekommt nie Audio.

---

## 4. Eine Nacht aufnehmen

Auf dem Tab **Sleep** den Mond antippen. Was dann passiert:

1. **Kalibrierung (60 s).** Die App misst den Grundpegel des Raums und zeigt
   `floor -52 dBFS · gate -44 dBFS`. Das Gate ist der **Median** + 8 dB, geklemmt auf
   −60 … −20 dBFS — ein Schnarchen in der ersten Minute zieht den Boden also nicht hoch.
2. **Erkennung.** Alle 0,5 s wird der Pegel gelesen. Steigt er über das Gate und bleibt
   ≥ 2 s darüber, beginnt ein Event; nach 25 s Stille wird es geschlossen.
3. **Event-Ökonomie.** Frühestens 120 s nach dem Ende des letzten Events beginnt ein neues,
   und eine Nacht erzeugt höchstens **60** Events. Ohne diese beiden Regeln wurde aus jeder
   Atemphase ein Event (248 in einer Nacht). Greift der Deckel, sagt die UI es:
   „Event limit for this night reached — still recording".
4. **Clips.** Um jedes Event wird ein 30-s-Fenster geschnitten (16 kHz mono AAC, ~80–90 KB)
   und liegt unter `Application Support/SleepTracker/Clips` — aufgeräumt nach Größe und
   Alter (500 MB, 30 Tage).
5. **Stoppen** → die Nacht steht als *Recorded* da. Transkript und Akustik entstehen sofort
   lokal; **Analyze this night** im Graph schickt das Payload.

**Analyse: manuell oder automatisch.** Standard ist **aus**. Ein Tipp im Graph analysiert
diese eine Nacht mit genau den Feldern, die unter *Settings → AI Model → What gets sent*
eingeschaltet sind. Wer **Automatic analysis** einschaltet, bestätigt vorher einen
Consent-Sheet: dann schickt die App nach jedem gespeicherten Morgen nur **Aggregate** —
Bewegungs-Zusammenfassung, Pegel-Metriken der Nacht und die Zeiten — ohne Transkript,
ohne Event-Liste und ohne Audio. Fehlt der Key, ist nichts gespeichert oder wurde
Provider/Adresse/Key geändert, bleibt der Schalter aus bzw. verlangt eine neue Bestätigung.
Schlägt ein automatischer Lauf fehl, steht im Graph eine neutrale Zeile („Automatic
analysis failed. Night saved.") — der Provider-Fehlertext erscheint dort nie.

**Automatisch starten:** der Stern oben rechts öffnet die Fenster pro Wochengruppe
(*Settings → Scheduled nights*). Die App armt sich vorher, hält den Audiokanal, startet zur
Uhrzeit und **stoppt garantiert** am Fensterende — auch wenn der Wecker verschlafen,
weggewischt oder gesnoozed wurde. Ein Telefonat blockiert die Aufnahme trotzdem; iOS sagt
das im Banner mit OSStatus. Details: `docs/auto-start.md`.

**Das Audio lebt eine Nacht.** Sobald die nächste Aufnahme das Mikrofon öffnet, werden die
Clips der vorherigen Nächte gelöscht; Transkript, Metriken und Analyse bleiben. Deshalb wird
schon beim Stoppen angereichert und nicht erst beim Öffnen von History.

---

## 5. Die Analyse lesen

*History → Nacht antippen.* Der Abschnitt **AI Summary** zeigt:

* **Sleep quality** (`7/10`) — nur ab `confidence ≥ 0.4`. Darunter steht „Not enough evidence
  for a quality score", weil das Modell bei dünner Datenlage einen neutralen 5er liefert, der
  sonst wie ein Urteil aussähe.
* **Findings als Karten** mit Label, Detail, Confidence und Chips wie `▶ Event 3`, die den
  passenden Clip abspielen. Zitate werden gegen das gesendete Payload gefiltert — ein
  erfundenes Event gibt es nicht.
* **Empfehlungen** als Liste, plus Modell und Zeitpunkt.
* **“What was sent”** — das exakte JSON, das rausgegangen ist.
* **“Preview what would be sent”** zeigt dasselbe vor dem Senden, ohne etwas zu senden.

Ein zweiter Lauf ist nur bei einer **veralteten** Analyse nötig — die Nacht hat seit dem
Lauf neue Events bekommen; dann ersetzt **Analyze again** die gespeicherte Analyse dieser
Nacht. Ist sie aktuell, steht dort nur die Anzahl der Findings ohne Aktion.

### Clips anhören

Jede Event-Zeile ist antippbar; der Player erscheint darüber und bleibt beim Scrollen stehen:
Scrubber, ±10 s, **0,5× / 1× / 1,5× / 2×**. Über das Mond-Symbol läuft ein **Sleep-Timer**
(15/30/45/60 min): der Ring zeigt den Rest, die letzten **30 s** blenden quadratisch aus —
linear klingt wie „25 s nichts, dann ein Sprung". Ein Anruf pausiert Countdown **und**
Wiedergabe und setzt beides danach fort.

Unter dem Player steht **Transcribe this clip**. Ein Tipp schätzt zuerst die Kosten
(40-Sekunden-Teile, ca. `$0.001` pro Teil), ein zweiter sendet — nach einer einmaligen
Bestätigung pro Nacht — das Audio an die Speech-Adresse aus *Settings → AI Model*.
Das Transkript erscheint direkt unter dem Player und in der Event-Zeile; die nächste
Analyse liest dasselbe Feld. Schließen des Players oder ein anderer Clip bricht den Lauf ab,
und die temporären WAV-Dateien werden gelöscht.

---

## 6. Graph: die Nacht als Bild

*History → Segment «Graph»* (der Graph hat keinen eigenen Tab mehr). Ein Strang pro Event,
gefärbt nach geschätzter Phase, mit Zoom auf 1 h / 30 min / 10 min und einem Cursor, der
Länge, Pegel und Zitat zeigt. **Die Phasen sind geschätzt** (Bewegung + Uhrzeit, ohne EEG):
Tiefschlaf und REM nie über 60 % Confidence, Prozente nur über die abgedeckte Zeit, und eine
Nacht ohne Bewegungsdaten zeigt ein leeres Diagramm statt eines plausiblen Hypnogramms.
Details: `docs/insights.md`.

---

## 7. Sounds: einschlafen, nicht durchschlafen

Tab **Sounds**: eine kleine Bibliothek (vier mitgelieferte, synthetische Loops — Rain, Water,
Waves, Noise) plus eigene Dateien über **Add sound**. Die Wiedergabe ist nahtlos
(`AVAudioPlayerNode`, `.loops`), neue Geräusche starten bei 40 %, und der Timer **fadet nach
einer Stunde** aus.

Die Regel dahinter: ein Geräusch während der Aufnahme wäre kein Geschmacksfehler, sondern
eine kaputte Nacht — es öffnet ein Event, das nie schließt, und die Metriken beschreiben dann
den Regen. Deshalb stoppt die Wiedergabe **vor** jedem Aufnahmebeginn (bewaffnet: 45-s-Fade ab
dem Kalibrierungs-Weckruf; manuell: sofort), und während einer Aufnahme wird sie abgelehnt.
Details: `docs/sounds.md`.

---

## 8. Wenn etwas nicht geht

| Symptom | Ursache | Fix |
|---|---|---|
| „Microphone access is off", kein Fehler | Mikrofon abgelehnt | iOS fragt eine abgelehnte App nicht erneut — *Open Settings* im Banner |
| Aufnahme startet nicht, Banner nennt einen OSStatus | ein Telefonat blockiert (`insufficientPriority`) | Anruf beenden; das ist die Umgebung, kein Codefehler |
| App lässt sich nicht mehr starten | Profil der freien Apple ID abgelaufen (7 Tage) oder Team-Mismatch | `scripts/ios.sh doctor`, dann `scripts/ios.sh device` — die Konsole nennt den Grund |
| `device` sagt „paired but not reachable" | Telefon gesperrt oder kein Kabel | entsperren, Kabel prüfen |
| Analyse scheitert mit „No API key" | kein Key gespeichert | *Settings → AI Model* |
| Analyse scheitert mit HTTP 4xx | falsche Base URL oder Modellname | Test connection, Fehlertext lesen |
| „model ran out of output tokens" | Reasoning-Modell mit zu kleinem Budget | anderes Modell oder Budget erhöhen (`ProviderClient`) |
| Score wirkt falsch | `confidence < 0.4` | ist Absicht: „zu wenig Daten" statt Scheinurteil |
| History zeigt „saved nights could not be read" | `sessions.json` nicht lesbar | Datei bleibt unangetastet — nichts überschreiben, Container sichern |

---

## 9. Projektstruktur

```
ios/SleepTracker/
  Services/   AudioSessionController (einziger Besitzer der AVAudioSession),
              AudioEventDetector + NoiseFloorEstimator + EventEconomy,
              AudioClipStore + ClipLocator, AudioFeatures (vDSP),
              SpeechTranscriber (Apple Speech, offline, nur Analyse),
              SpeechTranscriptionService (manuell pro Clip, eigener Endpoint),
              PayloadBuilder + AnalysisEngine + ProviderClient + AnalysisStore,
              LocalSettings + KeychainHelper + AppVersion,
              SoundLibrary + SoundPlayer, SleepTimerController,
              SleepSessionManager (+ NightScheduler, ArmingPolicy, AlarmController),
              InsightsStore + SleepPhaseEstimator, AnalysisProbe
  Views/      Recording, History (+ Session, Graph), Sounds, Settings, AI, Privacy,
              ScheduleSheet, ClipPlayerView, Theme, Starfield
  Models/     SleepSession, SleepStage
  Resources/  Sounds/*.m4a (synthetisch erzeugt, siehe scripts/make-sound-samples.py)
scripts/      ios.sh (doctor/build/device/symbols/gen/version), version.sh,
              make-sound-samples.py, verify-sound-retention.swift,
              verify-audio-features.swift, check-symbols.swift
docs/         local-first.md, sounds.md, insights.md, auto-start.md, versioning.md
```

---

## 10. Bekannte Grenzen

* **Audio liegt eine Nacht.** Replay älterer Nächte braucht die Clips — die sind weg,
  Transkript und Metriken bleiben.
* **Transkription braucht ein Offline-Modell** (Apple Speech, `de-DE`) für die Analyse.
  Fehlt es, wird übersprungen und gesagt — nie still über das Netz nachgeladen.
  **Transcribe** pro Clip ist der einzige Weg, der Audio überträgt: er geht an die
  konfigurierte Speech-Adresse, nie an den Modell-Provider. Zwei Ziele also, und zwei
  getrennte Keychain-Einträge: Modell-Key und Speech-Key werden nie vermischt.
* **`sessions.json` enthält Transkripte** (fremde Sprache) und ist deshalb vom
  iCloud-/iTunes-Backup ausgeschlossen und mit
  `completeFileProtectionUntilFirstUserAuthentication` geschrieben — wie die
  Analyse-Dateien.
* **Phasen sind geschätzt**, kein EEG: Tiefschlaf/REM nie über 60 % Confidence.
* **Free-Apple-ID-Builds laufen nach 7 Tagen ab.**
* **Kein Export.** Ein Neuinstallieren verliert die Nächte, sofern der Container nicht
  wiederhergestellt wird (Sounds sind im iCloud-Backup, Clips nicht — und
  `sessions.json` bewusst auch nicht, weil es Transkripte enthält).

---

## 11. Entwicklung

Jede Änderung auf einem eigenen Branch, gemergt wird erst, wenn sie läuft (Build grün +
Gerätelauf oder Harness):

```bash
git checkout -b feat/<thema> origin/main
# arbeiten, scripts/ios.sh build/device, verifizieren
git checkout main && git merge --ff-only feat/<thema> && git push origin main
```

Die Version steht in `VERSION` und wandert per `scripts/version.sh` in die App; Regel und
Befehle: `docs/versioning.md`. Prüfungen ohne Simulator — die Logik-Harnesse für
Event-Ökonomie, Noise-Floor, Payload-Whitelist, Reply-Validator und Retention:

```bash
scripts/check.sh             # alle Harnesse, ein Kommando
scripts/check.sh payload     # nur die, deren Name passt
```

`check.sh` kompiliert jedes Harness mit `swiftc` und lässt es laufen; der Exit-Code ist nur
dann 0, wenn jedes `ALL PASS` druckt — und wenn der Shell-Check `doctor-guard` grün ist:
`scripts/verify-doctor-guard.sh` legt eine Wegwerf-Kopie `ios/SleepTracker 9.xcodeproj/` an,
prüft die echte `doctor`-Meldung und räumt sie wieder weg. `scripts/ios.sh build` beweist,
dass die App baut — das hier beweist, dass die Arithmetik noch das tut, was der README
behauptet.

Was wo läuft und warum kein Server mehr: `docs/local-first.md`.
