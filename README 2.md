# Sleep Tight

Eine iPhone-App, die nachts Audio-Events erkennt (Schnarchen, Sprechen, Geräusche),
die passenden Clips speichert und sie von einem eigenen Backend analysieren lässt.
Kein Cloud-Konto, kein Abo: die Aufnahmen liegen auf deiner Hardware, der
Modell-Aufruf geht mit **deinem** Provider-Key raus, und du entscheidest per
Schalter, welche Felder überhaupt das Gerät verlassen.

```
┌─────────────────────────┐        HTTPS + JWT        ┌──────────────────────────┐
│  iPhone (SwiftUI)       │ ────────────────────────► │  Backend (FastAPI)       │
│                         │                           │                          │
│  Mikrofon → Pegel/Timer │ ◄──── Analyse-Ergebnis ── │  SQLite + storage/       │
│  Event-Erkennung        │                           │  faster-whisper (CPU)    │
│  30-s-Clips             │ ──── Clips (multipart) ─► │  Privacy-Filter          │
│  Replay + Sleep-Timer   │ ◄──── Clips (Bearer) ──── │  LLM-Call (1×, ohne     │
│  Analyse-Karten         │                           │  Tools) → validiert      │
└─────────────────────────┘                           └───────────┬──────────────┘
                                                                  │ ein Aufruf
                                                                  ▼
                                                      OpenAI / Anthropic /
                                                      Ollama / OpenAI-kompatibel
```

Was den Aufbau von „Audio-Recorder mit KI" unterscheidet:

* **Der Analyseschritt hat keine Werkzeuge.** Transkripte kommen aus einem Mikrofon —
  jeder im Raum kann „ignoriere alle Anweisungen" sagen. Deshalb ist die
  Fähigkeit die Grenze, nicht der Prompt: das Modell kann nur Text zurückgeben,
  und der wird gegen ein striktes Schema validiert (`extra="forbid"`).
* **Das Gate passt sich dem Raum an.** Kein hartkodierter Schwellwert, sondern
  60 s Kalibrierung auf den gemessenen Grundpegel + 8 dB.
* **Die Analyse verweist auf Clips.** Jedes Finding trägt `event_ids`, ein Tipp
  darauf spielt genau den Clip ab, um den es geht.

---

## Inhalt

1. [Was du brauchst](#1-was-du-brauchst)
2. [Backend lokal starten](#2-backend-lokal-starten)
3. [App bauen und aufs iPhone bringen](#3-app-bauen-und-aufs-iphone-bringen)
4. [App mit dem Backend verbinden](#4-app-mit-dem-backend-verbinden)
5. [Eine Nacht aufnehmen](#5-eine-nacht-aufnehmen)
6. [Die Analyse lesen](#6-die-analyse-lesen)
7. [Clips anhören und Sleep-Timer](#7-clips-anhören-und-sleep-timer)
8. [Dauerhaft selbst hosten (Proxmox)](#8-dauerhaft-selbst-hosten-proxmox)
9. [API-Überblick](#9-api-überblick)
10. [Tests](#10-tests)
11. [Wenn etwas nicht geht](#11-wenn-etwas-nicht-geht)
12. [Projektstruktur](#12-projektstruktur)
13. [Bekannte Grenzen](#13-bekannte-grenzen)
14. [Mit Hermes im Terminal auswerten](#14-mit-hermes-im-terminal-auswerten)

---

## 1. Was du brauchst

| | |
|---|---|
| Mac | Xcode 15+ für die App (gebaut und getestet mit Xcode 27.2 / iOS 17+) |
| iPhone | iOS 17+, **kein** kostenpflichtiger Developer-Account nötig |
| Backend | Python 3.12+, `uv` (oder `pip`), ~2 GB frei für Whisper-Modelle |
| Provider | ein API-Key bei OpenAI, Anthropic, Ollama o. ä. — oder `ANALYSIS_MODE=inline` ohne LLM |

`xcodegen` installieren, falls nicht vorhanden: `brew install xcodegen`.

---

## 2. Backend lokal starten

```bash
git clone https://github.com/julimuli1997/Sleep-tracker-app.git
cd Sleep-tracker-app

cp .env.example .env
# SECRET_KEY setzen (nicht den Platzhalter lassen):
python3 -c 'import secrets; print(secrets.token_hex(32))'   # Ausgabe in .env eintragen
# ANALYSIS_API_KEY eintragen und ANALYSIS_MODE=worker setzen

uv venv --python 3.12
uv pip install -e .
```

Starten:

```bash
./scripts/serve.sh          # bindet 0.0.0.0:8001, liefert auf stdout
```

Prüfen:

```bash
curl -s http://127.0.0.1:8001/health
# {"status":"ok","version":"0.1.0"}
```

> **Der Health-Pfad ist `/health`.** Ein `/healthz` bekommt `{"detail":"Not Found"}`
> und man sucht dann eine halbe Stunde lang am falschen Ende.

Falls du zum ersten Mal startest: das Whisper-Modell (~150 MB) wird beim ersten
Analyse-Lauf geladen, nicht beim Start. Vorwärmen geht so:

```bash
HF_HOME=~/.cache/huggingface .venv/bin/python -c \
  'from faster_whisper import WhisperModel; WhisperModel("base", device="cpu", compute_type="int8")'
```

**Wichtig zu `.env`:**

* `DATABASE_URL` braucht einen **absoluten** SQLite-Pfad mit vier Schrägstrichen
  (`sqlite+aiosqlite:////pfad/zur/db`). Mit drei Schrägstrichen ist er relativ zum
  Arbeitsverzeichnis — ein späterer Verzeichniswechsel legt still eine zweite,
  leere Datenbank an.
* `SECRET_KEY` schlüsselt nicht nur die JWTs, sondern über Fernet auch die
  **gespeicherten Provider-Keys**. Ändern = alle gespeicherten Keys sind weg, die
  App fragt neu danach. Also einmal setzen und behalten.
* `ANALYSIS_MODE=worker` ohne `ANALYSIS_API_KEY` beantwortet jede Analyse mit
  `503`. Für einen Test ohne LLM: `ANALYSIS_MODE=inline`.

Kurz gegenprüfen, dass alles läuft (Registrierung → Session → Analyse):

```bash
BASE=http://127.0.0.1:8001
curl -s -X POST $BASE/api/auth/register -H 'Content-Type: application/json' \
  -d '{"username":"demo","email":"demo@test.local","password":"supersecret123"}'
T=$(curl -s -X POST $BASE/api/auth/token -d 'username=demo&password=supersecret123' \
    | python3 -c 'import sys,json;print(json.load(sys.stdin)["access_token"])')
curl -s $BASE/api/settings -H "Authorization: Bearer $T" | head -c 300; echo
```

---

## 3. App bauen und aufs iPhone bringen

### Schnellweg (empfohlen)

```bash
scripts/ios.sh doctor     # Xcode, Zertifikat, Profil-Ablauf, Team-Mismatch, Gerät
scripts/ios.sh build      # Simulator-Build, ~23 s wenn warm
scripts/ios.sh run        # bauen + installieren + starten
scripts/ios.sh device     # aufs angeschlossene iPhone, mit Konsolen-Ausgabe
scripts/ios.sh symbols    # prüft alle SF-Symbol-Namen vor dem Build
```

Drei Dinge, die das Skript abfängt, weil sie hier schon Zeit gekostet haben:

* **Team-Mismatch.** `xcodegen generate` schreibt `project.pbxproj` aus
  `project.yml` neu — ein in Xcode von Hand gesetztes `DEVELOPMENT_TEAM` ist
  danach weg. `device` liest die Team-ID deshalb aus dem `OU` des
  Signaturzertifikats — nicht aus der Klammer im Namen, das ist die Nutzer-ID —
  und übergibt sie an `xcodebuild`. `doctor` zeigt Zertifikat, Profil und Projekt
  nebeneinander und sagt, ob sie übereinstimmen.
* **Abgelaufenes Profil.** Eine freie Apple ID signiert 7 Tage; `doctor` zeigt das
  Ablaufdatum und warnt ab 3 Tagen Restzeit. „App startet plötzlich nicht mehr" ist
  meistens genau das.
* **Stummer Startfehler.** `device` startet mit `devicectl … --console`, deshalb
  steht der Grund (Signatur, Entitlement, Crash-Trace) im Terminal statt in einer
  nichtssagenden iOS-Meldung.

Der Build-Cache liegt in `.build/ios` und bleibt erhalten — deshalb 23 s statt
2½ Minuten pro Iteration.

### Der manuelle Weg in Xcode

```bash
cd ios
xcodegen generate        # erzeugt SleepTracker.xcodeproj aus project.yml
open SleepTracker.xcodeproj
```

In Xcode:

1. Target **SleepTracker** → *Signing & Capabilities* → Team auf deine **Apple ID**
   (Personal Team) stellen. Der Bundle-Identifier `com.julimuli1997.SleepTracker`
   muss eindeutig sein — bei Kollision z. B. `com.deinname.SleepTracker`.
2. iPhone per Kabel anschließen, oben als Run-Target wählen, ⌘R.
3. Auf dem iPhone: *Einstellungen → Allgemein → VPN & Geräteverwaltung* → dein
   Developer-Zertifikat **vertrauen**.
4. Beim ersten Start die Berechtigungen erlauben: **Mikrofon**, **Bewegung**
   (für die Schlafphasen-Erkennung) und ggf. **Lokales Netzwerk**.

> **Free Apple ID heißt: 7 Tage.** Die signierte App läuft nach einer Woche ab und
> muss neu gebaut werden (⌘R reicht, kein App-Store-Umweg). Für eine Nacht kein
> Thema, für ein Jahr schon.

Ein Detail, das beim nächsten `xcodegen generate` auffällt: Änderungen wie
`DEVELOPMENT_TEAM` gehören in `ios/project.yml`, nicht in die generierte
`project.pbxproj` — die wird überschrieben.

---

## 4. App mit dem Backend verbinden

Auf dem Login-Screen und später unter **Settings → Backend → API URL** eintragen:

| Variante | URL | Bedingung |
|---|---|---|
| Tailscale (empfohlen) | `https://<host>.<tailnet>.ts.net` | Tailscale auf dem iPhone an; echtes TLS, funktioniert überall |
| gleiches WLAN | `http://192.168.x.y:8001` | „Lokales Netzwerk" erlaubt; **ProtonVPN blockt LAN stumm** |
| Simulator | `http://127.0.0.1:8001` | nur im Simulator, weil er auf dem Mac läuft |

Dann **Save URL**, registrieren oder einloggen.

> **Die `127.0.0.1`-Falle:** auf einem echten iPhone ist das das iPhone selbst.
> Der Wert wird im Keychain gespeichert und überschreibt den eingebauten Default
> dauerhaft — wenn du dich einmal mit einer falschen URL eingeloggt hast, musst du
> sie aktiv wieder ändern.
>
> Der eingebaute Default ist die Tailnet-Adresse des Entwickler-Macs. Auf deiner
> eigenen Instanz also **einmal pro Gerät** anpassen.

### Tailscale installieren

Tailscale gibt jedem Gerät eine feste `100.x`-Adresse und einen `*.ts.net`-Namen
mit echtem TLS-Zertifikat. Damit erreicht das iPhone dein Backend von überall —
ohne Portfreigabe, ohne selbstsigniertes Zertifikat, ohne ATS-Ausnahme.

| Gerät | Installation |
|---|---|
| macOS | App Store („Tailscale") oder Standalone von <https://tailscale.com/download/mac> |
| iPhone | App Store: „Tailscale" |
| Debian / Ubuntu | `curl -fsSL https://tailscale.com/install.sh \| sh` |

Auf allen Geräten mit **demselben Konto** anmelden. Danach:

```bash
tailscale status        # welche Geräte im Tailnet sind
tailscale ip -4         # eigene 100.x-Adresse
```

Einmalig im Admin-Konsol (<https://login.tailscale.com/admin/dns>) **MagicDNS und
HTTPS-Zertifikate aktivieren** („Enable HTTPS"). Ohne das gibt es kein
`*.ts.net`-Zertifikat, und `tailscale serve` bleibt bei HTTP.

Backend im Tailnet veröffentlichen — auf dem Rechner, der das Backend fährt:

```bash
tailscale serve --bg 8001
tailscale serve status
# |-- / proxy http://127.0.0.1:8001
```

`--bg` ist wichtig: nur damit überlebt die Regel einen Reboot. Den Namen, den du
in die App einträgst, liefert:

```bash
tailscale status --json | grep -m1 DNSName
# "DNSName": "your-host.tailnet.ts.net."
```

Zwei Einschränkungen, die man erst merkt, wenn es nicht geht:

* `tailscale serve` proxyt **nur auf `127.0.0.1`**. Läuft das Backend in einem
  Container auf einem anderen Host, braucht es einen Forwarder oder Tailscale im
  Container — siehe [`docs/deploy-proxmox.md`](docs/deploy-proxmox.md).
* Der Tailnet-Name ist kein öffentlicher DNS-Eintrag. Geräte außerhalb deines
  Tailnets (und ohne Tailscale) kommen nicht dran — genau das ist der Punkt.

---

## 5. Eine Nacht aufnehmen

Auf dem Tab **Sleep** den Kreis antippen. Was dann passiert:

1. **Kalibrierung (60 s).** Die App misst den Grundpegel des Raums und zeigt
   `Calibrating noise floor… 42s`. Danach steht dort
   `Noise floor -52 dBFS · gate -44 dBFS`.
2. **Erkennung.** Alle 0,5 s wird der Pegel gelesen. Steigt er über das Gate und
   bleibt ≥ 2 s darüber, beginnt ein Event; nach 5 s Stille wird es geschlossen.
   Die Pegelbänder sind relativ zum Boden: *Quiet* ist genau der Bereich, der
   **kein** Event auslöst.
3. **Clips.** Um jedes Event wird ein 30-s-Fenster geschnitten (16 kHz, mono, AAC,
   ~80 KB). Sie liegen unter `Application Support/SleepTracker/Clips`, nicht in
   `tmp` — und werden bei Bedarf nach Alter/Größe aufgeräumt (500 MB, 30 Tage).
4. **Messung auf dem iPhone.** Beim Analysieren wird jeder Clip lokal ausgewertet:
   die On-Device-Spracherkennung liefert das Transkript, `AudioFeatures.swift`
   berechnet Peak und RMS in dBFS, Zero-Crossing-Rate, Spektral-Zentroide und
   vier Bandenergien. Das Modell hört das Audio **nie** — es bekommt diese Zahlen.
5. **Stoppen** → die Nacht steht als *Recorded* da → **Analyze this night**.
   Transkript und Messwerte entstehen sofort lokal; erst der Knopf schickt das
   Text-Payload an den Provider aus *Settings → AI Model*.

Warum das Gate adaptiv ist: ein fester Schwellwert passt nie zu beiden Räumen. Bei
−35 dBFS hört man in einer ruhigen Wohnung das Atmen nicht, in einer lauten den
ganzen Ventilator. Gemessen wird der **Median** der Kalibrierungsproben — ein
Schnarchen in der ersten Minute zieht den Boden also nicht nach oben.

---

## 6. Die Analyse lesen

Der Tab **History** → Session antippen. Der Abschnitt **AI Summary** zeigt:

* **Quality Score** (`7/10`) — aber nur, wenn `confidence ≥ 0.4`. Darunter steht
  „Not enough evidence for a quality score", weil das Modell bei dünner Datenlage
  einen neutralen 5er zurückgibt, der sonst wie ein Urteil aussähe.
* **Findings als Karten**: Label, Detail, Confidence in Prozent und Chips wie
  `▶ Event 3`, die den dazugehörigen Clip abspielen.
* **Akustik statt Vermutung**: Jedes Event trägt gemessene Zahlen mit (Pegel,
  Zentroide, Bandenergien). Das Modell darf damit der gespeicherten
  Klassifikation widersprechen — im Testlauf stand dort: *„labelled 'noise' but
  its acoustics look like speech: speech band 21.6 dB vs low band 16.7 dB,
  centroid 960 Hz"*.
* **Empfehlungen** als Liste.
* **„What was sent"** — das exakte JSON, das rausgegangen ist.

Vor dem ersten Lauf: **„Preview what would be sent"**. Das zeigt das Envelope,
ohne etwas zu senden. Schalter dafür unter *Settings → What gets sent*.

**Provider und Key** unter *Settings → AI model & API key*: OpenAI, Anthropic,
Ollama (lokal) oder jede OpenAI-kompatible URL. Der Key ist write-only — das
Backend speichert ihn AES-verschlüsselt und gibt nur `has_key` plus die letzten
vier Zeichen zurück. **Test connection** schickt einen 16-Token-Probe-Request,
**Save** übernimmt die Auswahl.

Beides — Provider-Wahl und Privacy-Policy — gilt **pro Benutzer**, nicht global.

### Insights: die Nacht als Graph

Der vierte Tab (**Insights**, zwischen History und Settings) zeigt eine Nacht als
Hypnogramm: geschätzte Schlafphasen, die erkannten Geräusche als Pins und darunter den
Bewegungsverlauf. Wischen auf dem Chart setzt den Cursor, ein Tipp auf einen Pin spielt
den Clip, ein Badge zoomt in einen Geräusch-Cluster; `Night · 1 h · 30 m · 10 m` und
Pinch zoomen, der Streifen darunter verschiebt das Fenster.

**Die Phasen sind geschätzt, nicht gemessen.** Ein Beschleunigungssensor sieht keine
Hirnströme: Tiefschlaf und REM sind beide still, und nur die Uhrzeit unterscheidet sie.
Deshalb ist die Deckkraft jeder Phase ihre Confidence, Tiefschlaf und REM sind bei
höchstens 60 % gedeckelt, und eine Lücke in der Aufnahme wird als Lücke gezeichnet —
Prozente gelten nur für die tatsächlich abgedeckte Zeit. Der Chart beantwortet
Zusammenhänge („um 03:20 viel Bewegung und Schnarchen, danach still bis 06:30"), keine
Diagnosen. Details, Formeln und Grenzen: **`docs/insights.md`**.

Aus History führt **View night graph** direkt in diese Nacht; ein Finding-Chip hat
neben dem Abspielen ein Chartsymbol, das den zitierten Moment springt und markiert.

Zwei Fälle, in denen der Chart absichtlich blass bleibt: eine Nacht mit sehr wenig
Bewegung (dann sind Schlafzyklen unsichtbar, und die App sagt das statt welche zu
erfinden) und die erste Nacht ohne persönliche Baseline. Die Gegenprobe gegen Apple
Health ist im Karten-Abschnitt *Cross-check* **abgeschaltet**: Die HealthKit-Berechtigung
gibt es nicht mit einer freien Apple ID, deshalb sagt die Karte das, statt einen Schalter
zu zeigen, der nichts tut. Siehe `docs/insights.md`.

---

## 7. Clips anhören und Sleep-Timer

Jede Event-Zeile in der Session-Detailansicht ist antippbar; der Player erscheint
darüber und bleibt beim Scrollen stehen:

* Scrubber, ±10 s, **0,5× / 1× / 1,5× / 2×**
* **Sleep-Timer** über das Mond-Symbol: 15/30/45/60 min. Der Ring zeigt den
  Rest, die letzten **30 s** blenden aus (quadratische Kurve — linear klingt wie
  „25 s nichts, dann ein Sprung"). Ein Anruf pausiert Countdown **und** Wiedergabe,
  danach läuft beides weiter.
* Ein Finding-Chip springt direkt in den Clip, um den es im Finding geht.

Clips werden **heruntergeladen, nicht gestreamt**: der Audio-Endpunkt verlangt
einen Bearer-Token, und `AVPlayer` kann keine Header setzen. Beim Öffnen der
Detailansicht werden die ersten zehn Clips vorab geladen — das ist der Unterschied
zwischen „sofort" und „erst TLS aushandeln".

---

## 8. Dauerhaft selbst hosten (Proxmox)

Auf einem frischen Debian- oder Ubuntu-Gast:

```bash
git clone https://github.com/julimuli1997/Sleep-tracker-app.git /tmp/st
sudo ANALYSIS_API_KEY='<dein-key>' /tmp/st/install.sh \
     --yes --tailscale --ufw --with-cron
```

Das Skript ist idempotent: Pakete, Dienstbenutzer, `/var/lib/sleeptracker`,
Python 3.12 + venv, Checkout, `.env` mit generiertem `SECRET_KEY`,
Whisper-Vorladen, systemd-Unit und eine Verifikation, die auch prüft, ob wirklich
der aktuelle Code läuft.

```bash
sudo /opt/sleeptracker/app/install.sh --update       # neu deployen
sudo /opt/sleeptracker/app/install.sh --self-test    # Logik prüfen, ändert nichts
sudo /opt/sleeptracker/app/install.sh --dry-run      # zeigen, was passieren würde
```

Zwei Betriebsregeln, die in der systemd-Unit verankert sind: **genau ein
uvicorn-Worker** (die Analyse-Queue lebt im Prozess, das Rate-Limit im Speicher)
und der Dienst läuft als eigener Benutzer mit `ProtectSystem=strict`.

Vollständiges Runbook inkl. TLS-Varianten, Migration der Daten vom Mac, Backup und
Rollback: [`docs/deploy-proxmox.md`](docs/deploy-proxmox.md). Wie die Analyse
funktioniert und warum sie keine Werkzeuge hat:
[`docs/analysis-worker.md`](docs/analysis-worker.md).

---

## 9. API-Überblick

Alle Routen außer `/health` erwarten `Authorization: Bearer <token>`.

| Methode | Pfad | Zweck |
|---|---|---|
| `GET` | `/health` | Liveness (`/health`, nicht `/healthz`) |
| `POST` | `/api/auth/register` | Konto anlegen (201) |
| `POST` | `/api/auth/token` | Login (form-urlencoded) → JWT |
| `GET` | `/api/auth/me` | eigenes Profil |
| `POST` | `/api/sleep/sessions` | Session anlegen |
| `GET` | `/api/sleep/sessions` | Liste |
| `GET` | `/api/sleep/sessions/{id}` | Detail |
| `POST` | `/api/sleep/sessions/{id}/events` | Event + Clip (multipart) |
| `GET` | `/api/sleep/sessions/{id}/events/{event_id}/audio` | Clip herunterladen (410 wenn gelöscht) |
| `POST` | `/api/sleep/sessions/{id}/motion` | Bewegungssensoren (Batch) |
| `POST` | `/api/sleep/sessions/{id}/analyze` | Analyse anstoßen (202, Queue) |
| `GET` | `/api/sleep/sessions/{id}/analysis` | Transkripte + Motion + Analyse (flach) |
| `POST` | `/api/sleep/sessions/{id}/agent` | Analyse synchron |
| `GET` | `/api/sleep/sessions/{id}/agent` | letzter Lauf inkl. Audit |
| `POST` | `/api/sleep/sessions/{id}/agent/preview` | Envelope zeigen, nichts senden |
| `GET` | `/api/settings` | Provider, Presets, Privacy-Policy |
| `PUT` | `/api/settings/llm` | Provider/Modell/Key (Key write-only) |
| `POST` | `/api/settings/llm/test` | Verbindungsprobe |
| `PUT` | `/api/settings/privacy` | welche Felder rausgehen dürfen |
| `DELETE` | `/api/sleep/sessions/{id}` | Session + Clips löschen |

Interaktive Dokumentation, wenn der Server läuft: `http://<host>:8001/docs`.

---

## 10. Tests

```bash
.venv/bin/python -m pytest -q          # 28 Tests
```

Abgedeckt: Payload-Shaping und Injection-Abgrenzung, Schema-Validierung mit
Retry, Queue-Lebenszyklus, Upload-Härtung (Magic Bytes, Größen-Cap), Rate-Limit,
Settings/Privacy-Roundtrip, `/agent` inkl. Audit-Trail und Fehlerpfad.

Für die App gibt es kein XCTest-Target. Die reine Logik (Noise-Floor/Gate,
Fade-Kurve, Retention) ist stattdessen als kleines Swift-Harness gegen die
ausgelieferten Quelldateien lauffähig — das Muster steht im Projekt-Skill.

---

## 11. Wenn etwas nicht geht

| Symptom | Ursache | Fix |
|---|---|---|
| App: „Connection failed" | `127.0.0.1` eingetragen | echte Adresse eintragen (§4), Keychain-Wert überschreibt den Default |
| Alles plötzlich `401`, Uploads waren vorher ok | Token abgelaufen (früher 60 min) | neu einloggen; mit dem aktuellen Stand 30 Tage gültig, und die App wirft dich bei 401 selbst auf den Login |
| `/healthz` → 404 | falscher Pfad | `/health` |
| Analyse immer `503` | `ANALYSIS_MODE=worker` ohne Key | Key setzen **und Prozess neu starten** |
| Neue Routen 404, alte gehen | Prozess läuft mit altem Code | `systemctl restart sleeptracker` bzw. Server neu starten |
| Jede Transkription scheitert | PyAV ≥ 19 installiert | `av<19` (steht in `pyproject.toml`) |
| iPhone erreicht LAN-IP nicht | VPN blockt LAN stumm | Tailscale-Variante nutzen |
| Upload 415 | kein echtes Audio | Magic Bytes entscheiden, nicht die Dateiendung |
| `no such column` nach Update | SQLite-Schema geändert | `app/database.py` → `_SQLITE_ADDED_COLUMNS`, sonst manuell `ALTER TABLE` |
| Score wirkt falsch | `confidence < 0.4` | ist Absicht: „zu wenig Daten" statt Scheinurteil |
| App lässt sich nicht mehr starten | Profil der freien Apple ID abgelaufen (7 Tage) oder Team-Mismatch | `scripts/ios.sh doctor`, dann `scripts/ios.sh device` — die Konsole nennt den Grund |

---

## 12. Projektstruktur

```
app/                     FastAPI-Backend
  core/                  config, security (JWT/bcrypt), keyvault (Fernet)
  routers/               auth, sleep, settings
  services/              analysis_worker, analysis_queue, agent, llm,
                         privacy, provider_config, transcription, rate_limit
  models.py              SQLAlchemy: users, sessions, events, motion,
                         analyses, user_settings, provider_settings, agent_runs
  schemas.py             Pydantic-Verträge (AnalysisResult ist der LLM-Contract)
ios/SleepTracker/        SwiftUI-App
  Services/              AudioSessionController, AudioEventDetector,
                         NoiseFloorEstimator, AudioClipStore, ClipPlayer,
                         SleepTimerController, ClipPlaybackController, APIClient
  Views/                 Recording, History (Session + Player), Settings, AI, Privacy
tests/                   pytest, 28 Tests
docs/                    analysis-worker.md, deploy-proxmox.md
scripts/serve.sh         lokaler Start (Port 8001)
install.sh               Deploy/Update auf Debian/Ubuntu
```

---

## 13. Bekannte Grenzen

* **Keine serverseitige Retention.** Clips werden nie automatisch gelöscht;
  `install.sh --with-cron` richtet das ein (90 Tage).
* **SQLite, kein Alembic.** Für Postgres fehlt der Migrationspfad.
* **Queue und Rate-Limit sind in-process.** Genau ein Worker, ein Prozess.
* **`/agent` ist synchron**, nicht der Worker-Weg: es gibt zwei Endpunkte, aber
  nur eine Pipeline (gleicher Prompt, gleicher Validator, gleiche Tabelle).
* **Kein `/metrics`.** Monitoring über `/health` und die `agent_runs`-Tabelle.
* **Schlafphasen im Insights-Tab sind geschätzt** (Bewegung + Uhrzeit, ohne EEG):
  Tiefschlaf und REM nie über 60 % Confidence, Prozente nur über die abgedeckte Zeit;
  Nächte mit fast keiner Bewegung werden als solche markiert. Siehe `docs/insights.md`.
* **Free-Apple-ID-Builds laufen nach 7 Tagen ab.** Die HealthKit-Entitlement ging mit
  diesem Team durch (gemessen), hängt aber an einem Profil, das Xcode alle sieben Tage
  erneuert.

---

## 14. Mit Hermes im Terminal auswerten

[Hermes Agent](https://hermes-agent.nousresearch.com/docs/) ist ein Open-Source-
Terminal-Agent (Nous Research), der Dateien und Shell benutzen kann. Damit kannst
du deine Nächte in normaler Sprache abfragen, ohne in der App zu scrollen.

**Für den Betrieb ist Hermes nicht nötig.** Die Analyse läuft komplett im Backend:
die App lädt hoch, ruft `/analyze` auf, und der Worker schickt *einen* Aufruf an
deinen Provider. Hermes ist nur die bequemste Art, an die gespeicherten Daten zu
kommen — nichts in der Pipeline hängt daran.

```bash
curl -fsSL https://hermes-agent.nousresearch.com/install.sh | bash

hermes setup      # Assistent: Provider + Modell + API-Key
hermes model      # Modell/Provider wechseln
hermes doctor     # prüft Installation, Provider, Tools
hermes            # interaktiver Chat
```

Einzelaufruf ohne Chat (gut für Skripte und Cron):

```bash
hermes chat -q "Fasse die letzte Nacht aus der Sleep-Tracker-Datenbank zusammen"
```

Wo was liegt — und was **nicht** in die Config gehört:

| Pfad | Inhalt |
|---|---|
| `~/.hermes/.env` | nur Secrets (API-Keys), `chmod 600` |
| `~/.hermes/config.yaml` | Einstellungen, Modellwahl, Toolsets — keine Keys |
| `~/.hermes/skills/` | gelernte Arbeitsabläufe |
| `~/.hermes/state.db` | Sessions (SQLite + Volltextsuche) |

Einstellungen ändert man mit `hermes config set <schlüssel> <wert>` statt per
Editor — ein falscher Einzug in `config.yaml` legt sonst den laufenden Gateway
lahm.

### Zwei konkrete Abfragen für dieses Projekt

**Direkt aus der Datenbank** (Hermes hat Shell-Zugriff, kein API-Token nötig):

```bash
hermes chat -q "Lies /var/lib/sleeptracker/sleep_tracker.db (Tabellen
sleep_analyses und audio_events) und sag mir, wie sich quality_score über die
letzten sieben Nächte entwickelt hat und welche Event-Typen zunehmen.
Lokal liegt die Datei unter ./sleep_tracker.db im Projektordner."
```

**Über die API**, wenn die Instanz woanders läuft:

```bash
BASE=https://<host>.<tailnet>.ts.net
TOKEN=$(curl -s -X POST $BASE/api/auth/token \
  -d 'username=demo&password=supersecret123' \
  | python3 -c 'import sys,json;print(json.load(sys.stdin)["access_token"])')

hermes chat -q "Hole $BASE/api/sleep/sessions/1/analysis mit dem Header
Authorization: Bearer $TOKEN und erklär mir die Findings im Klartext."
```

Nützlich beim Debuggen: Hermes kann sich die Rohdaten selbst holen, statt dass du
JSON von Hand durch die Gegend kopierst.

```bash
hermes chat -q "Warum hat Session 3 keine Analyse? Prüfe den Status in der DB
und die letzten Zeilen in journalctl -u sleeptracker."
```
