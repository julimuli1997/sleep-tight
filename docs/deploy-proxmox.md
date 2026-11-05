# Backend auf Proxmox deployen

Runbook für die FastAPI-Anwendung in diesem Repo. Zielstand: ein Proxmox-Gast
(LXC oder VM), der die API auf Port 8001 serviert, per HTTPS im Tailnet
erreichbar ist und die iPhone-App ohne Änderungen am Code bedient.

Stand: 2026-11-05, abgeglichen mit `app/`, `pyproject.toml`, `.env.example` und
`docs/analysis-worker.md`. Alle Pfade und Werte sind aus dem Code abgeleitet,
nicht aus Erinnerung.

---

## Schnellweg: `install.sh`

Auf einem frischen Debian/Ubuntu-Gast ist das hier der ganze Deploy:

```bash
git clone https://github.com/julimuli1997/Sleep-tracker-app.git /tmp/st
sudo ANALYSIS_API_KEY='<provider-key>' /tmp/st/install.sh \
     --yes --tailscale --ufw --with-cron
```

Das Skript ist idempotent und macht alle Schritte aus diesem Dokument:
Pakete, Dienstbenutzer, Verzeichnisse unter `/var/lib/sleeptracker`, `uv` +
Python 3.12, Code-Checkout, `.env` mit generiertem `SECRET_KEY`, Whisper-Modell
vorladen, systemd-Unit, Health-Check inkl. Routen-Prüfung.

```bash
sudo /opt/sleeptracker/app/install.sh --update      # später: Code + Deps + Restart
sudo /opt/sleeptracker/app/install.sh --self-test   # Logik prüfen, ändert nichts
sudo /opt/sleeptracker/app/install.sh --dry-run     # zeigen, was passieren würde
sudo /opt/sleeptracker/app/install.sh --help        # alle Optionen
```

Wichtig: ohne `ANALYSIS_API_KEY` startet die Instanz im `inline`-Modus (nur
Transkription, keine LLM-Analyse). Ein späteres `.env`-Update wird **nicht**
überschrieben — das Skript fasst eine bestehende Datei nicht an, damit
`SECRET_KEY` und damit die gespeicherten Provider-Keys erhalten bleiben.

Die folgenden Abschnitte bleiben als Erklärung und für Handarbeit (Migration,
individuelle Abweichungen) stehen — das Skript ist die ausführbare Fassung
davon, keine Alternative mit anderem Verhalten.

---

## 0. Entscheidungen vorab

| Frage | Empfehlung | Warum |
| --- | --- | --- |
| LXC oder VM | **VM** (2 vCPU, 2 GB, 20 GB) wenn Tailscale im Gast läuft. LXC nur mit TUN-Passthrough, siehe §9 | Tailscale braucht `/dev/net/tun`; in einem unprivilegierten LXC ist das Handarbeit |
| Python-Version | **3.12** | `pyproject.toml` fordert `>=3.12`. `ctranslate2` (faster-whisper) hat für neuere Interpreter oft keine Linux-Wheels — nicht auf 3.13/3.14 pokern |
| Anzahl uvicorn-Worker | **genau 1** | Analyse-Queue lebt im Prozess (`app/services/analysis_queue.py`) und das Rate-Limit ist ein In-Memory-Deque (`app/services/rate_limit.py`). Mehrere Worker = doppelte Läufe und wirkungslose Limits |
| Datenbank | **SQLite** (bleibt) | Postgres ist im Code nicht vorbereitet: `create_tables()` legt Tabellen an, es gibt **kein Alembic**. SQLite trägt das hier locker (eine Handvoll Schreibvorgänge pro Nacht) |
| TLS | **Tailscale Serve** | Die App hat das Tailnet-HTTPS als Default; das iPhone ist bereits im Tailnet (`your-phone`, verifiziert) |
| Whisper | **`base`, int8, CPU** | ~150 MB Modell, ~5–15 s pro 30-s-Clip auf 2 vCPU. LLM-Aufrufe gehen remote raus, der Gast bleibt klein |

### Größenordnung der Daten
Ein 30-s-Clip ist **~80 KB** (gemessen: 80 279 B). Die App lädt nur Event-Clips
hoch, nicht die ganze Nacht.

| Events/Nacht | pro Nacht | pro Jahr |
| --- | --- | --- |
| 10 | 0,8 MB | 290 MB |
| 50 | 4 MB | 1,5 GB |
| 200 | 16 MB | 5,8 GB |

20 GB Disk reichen damit Jahre — vorausgesetzt, die serverseitige Retention wird
eingerichtet (§12, im Code fehlt sie).

---

## 1. Container/VM anlegen

Proxmox-GUI oder CLI. Werte: **2 vCPU, 2 GB RAM, 20 GB Disk**, Debian 12 oder 13.

```bash
# auf dem Proxmox-Host, VM-Variante
qm create 210 --name sleeptracker --memory 2048 --cores 2 \
  --net0 virtio,bridge=vmbr0 --scsihw virtio-scsi-single \
  --ostype l26 --agent enabled=1
# Debian-ISO booten und installieren (oder Cloud-Image), dann SSH-Key hinterlegen
```

Feste IP oder DHCP-Reservierung — der Client bekommt die Adresse in §10.

---

## 2. Grundsystem

```bash
apt update && apt upgrade -y
apt install -y git curl ca-certificates sqlite3 ufw

# Dienstbenutzer ohne Login-Shell
adduser --system --group --home /opt/sleeptracker --shell /usr/sbin/nologin sleeptracker

# Datenverzeichnis (bleibt bei Redeploys unangetastet)
install -d -o sleeptracker -g sleeptracker -m 750 /var/lib/sleeptracker
install -d -o sleeptracker -g sleeptracker -m 750 /var/lib/sleeptracker/storage
```

`ffmpeg` ist **nicht** nötig: PyAV bringt seine eigenen Bibliotheken mit, und
faster-whisper dekodiert über PyAV.

---

## 3. Code und Python-Umgebung

```bash
# uv installieren (schneller und reproduzierbarer als pip im System-Python)
curl -LsSf https://astral.sh/uv/install.sh | sh
mv /root/.local/bin/uv /usr/local/bin/uv

# Code holen
install -d -o sleeptracker -g sleeptracker /opt/sleeptracker/app
sudo -u sleeptracker git clone https://github.com/julimuli1997/Sleep-tracker-app.git /opt/sleeptracker/app

# Python 3.12 + Abhängigkeiten
cd /opt/sleeptracker/app
sudo -u sleeptracker uv venv --python 3.12 /opt/sleeptracker/venv
sudo -u sleeptracker uv pip install --python /opt/sleeptracker/venv/bin/python -e .
```

Zwei Dinge, die hier schiefgehen:

* **`av<19` muss greifen.** Der Pin steht in `pyproject.toml`, weil
  faster-whisper ≤1.2.1 `metadata_errors` an `av.open()` übergibt — mit PyAV 19
  stirbt jede Transkription. Installation prüfen:
  `sudo -u sleeptracker /opt/sleeptracker/venv/bin/python -c "import av, faster_whisper; print(av.__version__)"`
* **Kein `uv.lock` im Repo.** Die Abhängigkeiten sind Untergrenzen
  (`fastapi>=0.115` …), ein späterer Redeploy kann also andere Versionen ziehen.
  Wenn dir Reproduzierbarkeit wichtig ist: einmalig `uv lock` erzeugen und
  committen — dann ist `uv sync --frozen` möglich. (Das wäre eine Repo-Änderung,
  hier bewusst nicht gemacht.)

Privates Repo? Dann Deploy-Key statt Passwort:

```bash
sudo -u sleeptracker ssh-keygen -t ed25519 -f /opt/sleeptracker/.ssh/deploy -N ""
# Public Key bei GitHub → Repo → Settings → Deploy keys (read-only)
# clone-URL dann: git@github.com:julimuli1997/Sleep-tracker-app.git
```

---

## 4. Konfiguration: `.env`

`app/core/config.py` liest `.env` **relativ zum Arbeitsverzeichnis** des
Prozesses. Die Datei gehört deshalb nach `/opt/sleeptracker/app/.env`, und die
systemd-Unit muss `WorkingDirectory` genau dorthin setzen.

```bash
sudo -u sleeptracker tee /opt/sleeptracker/app/.env >/dev/null <<'ENV'
# --- Kern ---------------------------------------------------------------
SECRET_KEY=BITTE_NEU_GENERIEREN
DATABASE_URL=sqlite+aiosqlite:////var/lib/sleeptracker/sleep_tracker.db
STORAGE_DIR=/var/lib/sleeptracker/storage

# --- Whisper (lokal, CPU) ----------------------------------------------
WHISPER_MODEL=base
WHISPER_DEVICE=cpu
WHISPER_COMPUTE_TYPE=int8

# --- Upload-Härtung -----------------------------------------------------
MAX_AUDIO_BYTES=10485760
MAX_EVENTS_PER_SESSION=200
ALLOWED_AUDIO_EXTENSIONS=m4a,mp4,wav,mp3,caf,aac
ANALYSIS_RATE_LIMIT_PER_HOUR=12

# --- Analyse ------------------------------------------------------------
ANALYSIS_MODE=worker
ANALYSIS_BASE_URL=https://ollama.com/v1
ANALYSIS_MODEL=deepseek-v4.1-flash
ANALYSIS_API_KEY=HIER_DEN_ECHTEN_KEY
ANALYSIS_TIMEOUT_SECONDS=120
ANALYSIS_MAX_ATTEMPTS=2
ANALYSIS_CONCURRENCY=1
ANALYSIS_MAX_OUTPUT_TOKENS=1200
ANALYSIS_TEMPERATURE=0
ANALYSIS_MAX_INPUT_EVENTS=60
ANALYSIS_MAX_TRANSCRIPT_CHARS=2000

# CORS braucht nur ein Browser-Client; die iOS-App ignoriert es.
CORS_ORIGINS=http://localhost:8000
ENV

chmod 600 /opt/sleeptracker/app/.env
chown sleeptracker:sleeptracker /opt/sleeptracker/app/.env
```

**SECRET_KEY erzeugen** (nicht raten, nicht aus dem Mac kopieren — außer du willst
die dort gespeicherten Provider-Keys behalten, siehe §11):

```bash
openssl rand -hex 32
```

Wichtig, weil es später weh tut: `SECRET_KEY` schlüsselt **zwei** Dinge.

1. Die JWTs. Ändern = alle Clients müssen sich neu anmelden (harmlos).
2. Über Fernet die im Backend gespeicherten **Provider-API-Keys**
   (`app/core/keyvault.py`, Schlüssel = SHA-256 von `SECRET_KEY`). Ändern =
   gespeicherte Keys sind unlesbar, die App zeigt „kein Key" und du trägst ihn
   neu ein.

`DATABASE_URL` mit **vier Schrägstrichen** ist Absicht: `sqlite+aiosqlite:///…`
ist relativ, `////…` absolut. Ein relativer Pfad in Kombination mit einem
`WorkingDirectory`-Wechsel legt sonst still eine zweite, leere DB an.

---

## 5. Whisper-Modell vorladen

Der erste Analyse-Lauf lädt sonst ~150 MB herunter — mitten in der Nacht, mit
einem Request im Timeout. Also einmal proaktiv, als Dienstbenutzer und mit
demselben `HF_HOME`, das später die Unit nutzt:

```bash
sudo -u sleeptracker env HF_HOME=/var/lib/sleeptracker/hf \
  /opt/sleeptracker/venv/bin/python - <<'PY'
from faster_whisper import WhisperModel
m = WhisperModel("base", device="cpu", compute_type="int8")
print("Modell geladen:", m.model_path if hasattr(m, "model_path") else "ok")
PY
```

Danach läuft der Gast auch ohne Internet (LLM-Aufrufe ausgenommen).

---

## 6. systemd-Unit

```bash
cat >/etc/systemd/system/sleeptracker.service <<'UNIT'
[Unit]
Description=Sleep Tracker API
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=sleeptracker
Group=sleeptracker
WorkingDirectory=/opt/sleeptracker/app
Environment=PYTHONUNBUFFERED=1
Environment=PYTHONDONTWRITEBYTECODE=1
Environment=HF_HOME=/var/lib/sleeptracker/hf
# Secrets liest die App selbst aus /opt/sleeptracker/app/.env (pydantic-settings).
# Deshalb KEIN EnvironmentFile: sonst gibt es zwei Wahrheiten.
ExecStart=/opt/sleeptracker/venv/bin/uvicorn app.main:app --host 0.0.0.0 --port 8001 --workers 1
Restart=always
RestartSec=3
TimeoutStopSec=30

# Härtung — billig und wirksam
NoNewPrivileges=yes
PrivateTmp=yes
ProtectSystem=strict
ProtectHome=yes
ReadWritePaths=/var/lib/sleeptracker
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectControlGroups=yes
RestrictSUIDSGID=yes
LockPersonality=yes

[Install]
WantedBy=multi-user.target
UNIT

systemctl daemon-reload
systemctl enable --now sleeptracker
systemctl status sleeptracker --no-pager
```

`--workers 1` ist keine Vorsicht, sondern Voraussetzung (§0). Wenn du später
skalieren willst, müssen Queue und Rate-Limit zuerst aus dem Prozess raus.

`ProtectSystem=strict` macht das ganze Dateisystem read-only bis auf
`ReadWritePaths`. Das ist gewollt: DB, Clips und `HF_HOME` liegen alle unter
`/var/lib/sleeptracker`. Wenn du `STORAGE_DIR` woanders hin legst, dort
ergänzen — sonst schlägt der erste Upload mit `Read-only file system` fehl.

Logs:

```bash
journalctl -u sleeptracker -f
journalctl -u sleeptracker --since "1 hour ago" | grep -i error
```

---

## 7. Healthcheck

**Der Pfad ist `/health`, nicht `/healthz`.** `/healthz` gibt es nur im alten
SFH-Backend — wer das verwechselt, bekommt `{"detail":"Not Found"}` und sucht
am falschen Ende.

```bash
curl -s http://127.0.0.1:8001/health     # {"status":"ok","version":"0.1.0"}
```

Optional als Watchdog:

```bash
cat >/etc/systemd/system/sleeptracker-health.service <<'UNIT'
[Unit]
Description=Sleep Tracker health probe
[Service]
Type=oneshot
ExecStart=/usr/bin/curl -fsS --max-time 5 http://127.0.0.1:8001/health
UNIT
cat >/etc/systemd/system/sleeptracker-health.timer <<'UNIT'
[Unit]
Description=Probe Sleep Tracker every 5 minutes
[Timer]
OnBootSec=2min
OnUnitActiveSec=5min
[Install]
WantedBy=timers.target
UNIT
systemctl enable --now sleeptracker-health.timer
```

---

## 8. Netz und TLS

Drei Varianten, nach Aufwand sortiert. **Variante A ist die, für die die App
schon gebaut ist.**

### A. Tailscale im Gast (empfohlen)

```bash
curl -fsSL https://tailscale.com/install.sh | sh
tailscale up --ssh --hostname=your-host
# im Tailscale-Admin: MagicDNS und HTTPS-Zertifikate aktivieren (einmalig pro Tailnet)
tailscale serve --bg 8001
tailscale serve status
```

`--bg` und ein vollständiger Upstream-URL sind in der aktuellen CLI (1.104)
ausdrücklich erlaubt — `tailscale serve --help` nennt „a partial URL (e.g.,
localhost:3000), or a full URL". Damit lässt sich auch ein Upstream in einem
anderen Host angeben, siehe Variante für LXC unten.

Ergebnis: `https://sleeptracker.<dein-tailnet>.ts.net` → Port 8001, echtes
Zertifikat, kein ATS-Sonderfall. Das iPhone ist im selben Tailnet, also reicht
dort die URL in der App (§10).

In einem **unprivilegierten LXC** scheitert `tailscale up` ohne TUN-Device. Dann
entweder (a) eine VM nehmen, (b) Tailscale auf dem Proxmox-Host laufen lassen und
dort einen Forwarder auf `127.0.0.1:8001` einrichten — `tailscale serve` proxyt
**ausschließlich auf `127.0.0.1`**, ein Container-IP-Upstream ist nicht erlaubt:

```bash
# auf dem Host: 127.0.0.1:8001 -> Container
socat TCP-LISTEN:8001,bind=127.0.0.1,fork,reuseaddr TCP:192.0.2.11:8001
tailscale serve --bg 8001
```

— oder (c) TUN durchreichen:

```bash
# im Container-Config auf dem Host (/etc/pve/lxc/<id>.conf)
lxc.cgroup2.devices.allow: c 10:200 rwm
lxc.mount.entry: /dev/net/tun dev/net/tun none bind,create=file
```

### B. Öffentlich mit Caddy

```bash
apt install -y caddy   # oder offizielles Repo
cat >/etc/caddy/Caddyfile <<'CFG'
sleeptracker.example.com {
    reverse_proxy 127.0.0.1:8001
    request_body {
        max_size 12MB
    }
}
CFG
systemctl reload caddy
```

DNS-A-Record auf die öffentliche IP, Port 80/443 offen. Danach die App-URL auf
die Domain stellen. **Nur diese Variante braucht offene Ports** — und dann
sollte ufw den Rest dichtmachen:

```bash
ufw default deny incoming
ufw allow 22/tcp
ufw allow 80,443/tcp      # nur bei Variante B
ufw allow in on tailscale0
ufw enable
```

### C. Nur LAN (zum Testen)

`http://<ip-des-gasts>:8001`. Die App erlaubt Klartext (`NSAllowsArbitraryLoads`
ist gesetzt), aber iOS verlangt die Berechtigung „Lokales Netzwerk", und
**ProtonVPN blockt LAN-Pakete stumm** — bei aktivem VPN auf dem iPhone geht nur
Variante A.

---

## 9. Abnahmetests

Kompletter Durchlauf gegen den frischen Server. Erwartet: jeder Schritt liefert
den genannten Code.

```bash
BASE=https://sleeptracker.<tailnet>.ts.net    # oder http://<ip>:8001
U=probe$RANDOM
P=supersecret123

# 1) Health
curl -s $BASE/health

# 2) Registrieren (201) und Token holen (200)
curl -s -o /dev/null -w "register: %{http_code}\n" -X POST $BASE/api/auth/register \
  -H 'Content-Type: application/json' \
  -d "{\"username\":\"$U\",\"email\":\"$U@test.local\",\"password\":\"$P\"}"

T=$(curl -s -X POST $BASE/api/auth/token \
  -d "username=$U&password=$P" | python3 -c 'import sys,json;print(json.load(sys.stdin)["access_token"])')
AUTH="Authorization: Bearer $T"

# 3) Session anlegen (201)
SID=$(curl -s -X POST $BASE/api/sleep/sessions -H "$AUTH" -H 'Content-Type: application/json' \
  -d '{"started_at":"2026-11-05T23:00:00+00:00","ended_at":"2026-11-06T06:30:00+00:00"}' \
  | python3 -c 'import sys,json;print(json.load(sys.stdin)["id"])')
echo "session=$SID"

# 4) Echten WAV-Clip erzeugen (die Upload-Prüfung entscheidet per Magic Bytes,
#    ein Textdateichen wird mit 415 abgelehnt)
python3 - <<'PY'
import wave, struct, math
with wave.open('/tmp/clip.wav','wb') as w:
    w.setnchannels(1); w.setsampwidth(2); w.setframerate(16000)
    w.writeframes(b''.join(struct.pack('<h', int(3000*math.sin(2*math.pi*220*i/16000)))
                           for i in range(16000)))
PY

# 5) Event + Clip hochladen (201) — Audio-Endpunkt braucht danach Bearer-Auth
EID=$(curl -s -X POST $BASE/api/sleep/sessions/$SID/events -H "$AUTH" \
  -F "occurred_at=2026-11-06T01:15:00+00:00" -F "event_type=snoring" -F "duration_seconds=1" \
  -F "audio=@/tmp/clip.wav;type=audio/wav" \
  | python3 -c 'import sys,json;print(json.load(sys.stdin)["id"])')
echo "event=$EID"

# 6) Privacy-Preview: was würde rausgehen? (200, kein Modellaufruf)
curl -s -X POST $BASE/api/sleep/sessions/$SID/agent/preview -H "$AUTH" | head -c 400; echo

# 7) Analyse synchron (200) — braucht ANALYSIS_API_KEY, sonst 503
curl -s -X POST $BASE/api/sleep/sessions/$SID/agent -H "$AUTH" \
  | python3 -c 'import sys,json;d=json.load(sys.stdin);print(d["status"], d.get("model"), (d.get("result") or {}).get("quality_score"))'

# 8) Flache Analyse-Form (200): findings muss eine LISTE sein
curl -s $BASE/api/sleep/sessions/$SID/analysis -H "$AUTH" \
  | python3 -c 'import sys,json;a=json.load(sys.stdin)["analysis"];print(sorted(a)); print(type(a["findings"]).__name__, len(a["findings"]))'

# 9) Clip-Download mit Token (200, ~80 KB)
curl -s -o /tmp/dl.wav -w "audio: %{http_code} %{size_download} bytes\n" \
  $BASE/api/sleep/sessions/$SID/events/$EID/audio -H "$AUTH"

# 10) Ohne Token muss es 401 sein (nicht 404)
curl -s -o /dev/null -w "ohne Token: %{http_code}\n" $BASE/api/sleep/sessions/$SID/analysis
```

Wenn 7) mit `503` antwortet: `ANALYSIS_API_KEY` fehlt in `.env` (oder der
Prozess wurde nach dem Eintragen nicht neu gestartet).

---

## 10. iPhone umstellen

In der App **Settings → Backend → API URL** auf die neue Adresse setzen und
**Save URL** drücken. Die URL wird im Keychain gespeichert und überschreibt den
eingebauten Default dauerhaft — deshalb muss sie bewusst geändert werden.

Danach einmal aus- und einloggen (oder neu registrieren). Konten von der alten
Instanz existieren nur, wenn du die DB mitnimmst (§11).

---

## 11. Bestehende Daten vom Mac übernehmen

Der aktuelle Stand auf dem Mac: `sleep_tracker.db` (152 KB) und `storage/`
(240 KB, 3 Clips). Vorgehen, damit SQLite konsistent bleibt:

```bash
# auf dem Mac: Server anhalten (sonst schreibt er mitten im Kopieren)
kill -TERM $(lsof -nP -iTCP:8001 -sTCP:LISTEN -t)

# konsistente Kopie statt rohem cp
sqlite3 sleep_tracker.db ".backup /tmp/sleep_tracker.db"

# übertragen
scp /tmp/sleep_tracker.db root@sleeptracker:/tmp/
scp -r storage root@sleeptracker:/tmp/storage_import

# auf dem Ziel
systemctl stop sleeptracker
install -o sleeptracker -g sleeptracker -m 640 /tmp/sleep_tracker.db /var/lib/sleeptracker/sleep_tracker.db
rsync -a --chown=sleeptracker:sleeptracker /tmp/storage_import/ /var/lib/sleeptracker/storage/
systemctl start sleeptracker
```

**`SECRET_KEY` muss identisch sein**, sonst sind die im Backend gespeicherten
Provider-Keys (Fernet) unlesbar. Passwort-Hashes sind davon unabhängig, Logins
funktionieren also in jedem Fall.

Nicht mitkopieren: `.venv/`, `logs/`, `__pycache__/`, `.env` (der enthält den
Entwicklungs-Key).

---

## 12. Backup und Retention

### Was es im Code **nicht** gibt

* **Keine serverseitige Retention.** Clips werden nie automatisch gelöscht.
  `unlink()` passiert nur bei Upload-Rollback und bei
  `DELETE /api/sleep/sessions/{id}`.
* Keine Aufräumroutine für `agent_runs` (Audit-Tabelle, wächst langsam).

Solange das fehlt, ist es Betriebsaufgabe:

```bash
# /etc/cron.d/sleeptracker
# Clips älter als 90 Tage entfernen — nur nach abgeschlossener Analyse sinnvoll,
# die Transkripte stehen dann schon in der DB.
30 4 * * * sleeptracker find /var/lib/sleeptracker/storage -type f -name '*.m4a' -mtime +90 -delete

# Backups: nächtlich, konsistent, klein
15 4 * * * sleeptracker sqlite3 /var/lib/sleeptracker/sleep_tracker.db ".backup '/var/lib/sleeptracker/backup/sleep-$(date +\%F).db'"
45 4 * * * sleeptracker find /var/lib/sleeptracker/backup -name 'sleep-*.db' -mtime +30 -delete
```

Verzeichnis vorher anlegen: `install -d -o sleeptracker -g sleeptracker /var/lib/sleeptracker/backup`.

Den Backups-Fallback zusätzlich aufs Proxmox-Storage ziehen (`vzdump` erfasst
den Gast ohnehin komplett — das ist der einfachste Weg und deckt Clips mit ab).

**Folge des Clip-Löschens:** `GET …/events/{id}/audio` antwortet dann mit `410`.
Die App zeigt dafür „This clip is no longer stored on the backend." — kein
Absturz, aber Replay ist weg. Transkripte und Analyse bleiben erhalten.

---

## 13. Betrieb

```bash
systemctl restart sleeptracker          # nach .env- oder Code-Änderung
git -C /opt/sleeptracker/app pull       # Redeploy
sudo -u sleeptracker /opt/sleeptracker/venv/bin/pip install -e .   # wenn sich deps ändern
```

Wichtig: **ohne `--reload`** serviert ein laufender Prozess den alten Code.
Genau daran sind wir auf dem Mac schon einmal hängengeblieben (die neuen
`/api/settings`-Routen waren 404, bis der Prozess neu startete).

Nützliche Abfragen:

```bash
# letzte Analysen inkl. Latenz/Tokens (Audit-Tabelle)
sqlite3 -header -column /var/lib/sleeptracker/sleep_tracker.db \
  "select id, session_id, provider, model, status, latency_ms, prompt_tokens, completion_tokens, created_at
   from agent_runs order by id desc limit 10;"

# wie viele Nächte, wie viele Events
sqlite3 -header -column /var/lib/sleeptracker/sleep_tracker.db \
  "select s.id, s.status, count(e.id) as events from sleep_sessions s
   left join audio_events e on e.session_id = s.id group by s.id order by s.id desc limit 10;"

# was liegt an Clips
du -sh /var/lib/sleeptracker/storage
```

Neustart-Semantik, die man kennen sollte: Die Queue ist in-process. Bricht der
Prozess mitten in einer Analyse ab, steht die Session auf `analysis_queued`; beim
nächsten Start holt `resume_pending()` sie automatisch wieder ab. Es geht also
nichts verloren, aber eine Analyse kann nach einem Neustart doppelt laufen —
`analyze_session` ist pro Session idempotent (eine Zeile in `sleep_analyses`).

Das Rate-Limit (`ANALYSIS_RATE_LIMIT_PER_HOUR`, pro User) lebt im Speicher und
**startet bei jedem Neustart bei null**.

Schema-Migration: `create_tables()` läuft beim Start und legt fehlende Tabellen
an. Für **bestehende** Tabellen gibt es nur eine Nachrüst-Liste für
`sleep_analyses` (`_SQLITE_ADDED_COLUMNS` in `app/database.py`). Wer künftig
Spalten ergänzt, muss sie dort eintragen oder von Hand `ALTER TABLE` fahren —
ein weiterer Grund, für Postgres irgendwann Alembic einzuführen.

---

## 14. Sicherheitscheckliste

- [ ] `SECRET_KEY` frisch generiert (`openssl rand -hex 32`), 32 Byte Hex
- [ ] `.env` Modus `600`, Eigentümer `sleeptracker`
- [ ] Dienst läuft als `sleeptracker`, nicht als root
- [ ] SSH: nur Keys, `PermitRootLogin no`, optional `fail2ban`
- [ ] `ufw` aktiv; Port 8001 **nicht** öffentlich (nur Tailnet oder Caddy)
- [ ] `unattended-upgrades` installiert
- [ ] Tailscale-ACL: wer im Tailnet ist, sieht die API — Geräte prüfen
- [ ] `ANALYSIS_API_KEY` als eigenen Key anlegen (nicht den Key einer anderen Anwendung wiederverwenden — eigener Verbrauch, eigene Sperre)
- [ ] Backups getestet, nicht nur eingerichtet: einmal DB zurückkopieren und Start prüfen
- [ ] Bei Verdacht auf Kompromittierung: `SECRET_KEY` rotieren (loggt alle aus,
      Provider-Keys müssen neu eingetragen werden) und Provider-Key beim Anbieter
      neu ausstellen

Was das Backend selbst schon tut: Passwörter als bcrypt mit SHA-256-Prehash,
JWTs HS256, Upload-Typprüfung per Magic Bytes (nicht per Dateiendung),
Größen- und Event-Caps, Provider-Keys AES-verschlüsselt at rest, Analyse ohne
Tool-Zugriff auf das Modell (Capability, nicht Prompt-Wortlaut), Modellausgabe
strikt gegen `AnalysisResult` validiert (`extra="forbid"`).

---

## 15. Rollback

```bash
# Code
git -C /opt/sleeptracker/app log --oneline -5
git -C /opt/sleeptracker/app checkout <vorheriger-sha>
systemctl restart sleeptracker

# Daten
systemctl stop sleeptracker
cp /var/lib/sleeptracker/backup/sleep-<datum>.db /var/lib/sleeptracker/sleep_tracker.db
chown sleeptracker:sleeptracker /var/lib/sleeptracker/sleep_tracker.db
systemctl start sleeptracker
```

Ein Rollback auf einen älteren Code-Stand ist gefahrlos, solange die neueren
Tabellen (`user_settings`, `provider_settings`, `agent_runs`) vorhanden bleiben —
sie werden von älterem Code einfach ignoriert.

---

## 16. Bekannte Lücken (bewusst offen, Stand heute)

1. **Keine serverseitige Retention** für Clips — §12 ist Betriebsarbeit.
2. **Kein Alembic / kein Postgres-Pfad.** SQLite only; Spaltenänderungen an
   bestehenden Tabellen brauchen manuelle `ALTER TABLE` plus Eintrag in
   `_SQLITE_ADDED_COLUMNS`.
3. **Queue und Rate-Limit sind in-process.** Genau ein Worker, ein Prozess.
4. **Kein `/metrics`.** Monitoring läuft über `/health` + `agent_runs`.
5. **Kein Request-Logging** außer uvicorn-Default auf stderr (landet im journald).
6. **CORS** ist nur für Browser-Clients relevant und in der `.env` entsprechend eng.
7. **Kein TLS im Code.** Terminierung macht Tailscale oder Caddy.
8. **faster-whisper lädt sein Modell beim ersten Lauf**, wenn §5 übersprungen
   wurde — dann hängt die erste Analyse am Download.
