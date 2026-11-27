# Doc index — welche Datei gilt, und wofür

**Kurzregel: eine Frage → eine Datei.** Widersprechen sich zwei Dateien, gewinnt die
weiter oben in dieser Tabelle (die neuere Schicht), nicht die ausführlichere. Der Code ist
die letzte Instanz: was hier und im Code verschieden ist, ist hier falsch.

Stand 2026-11-24 · 17 Dateien (rekursiv unter `docs/`). Diese Datei wird **nur** geändert,
wenn eine Datei hinzukommt oder ihren Status wechselt — nicht bei inhaltlichen Änderungen.
Prüfen: `repo-knowledge verify .`

---

## Verträge und Entscheidungen — kanonisch

| Datei | Beantwortet |
| --- | --- |
| `local-first.md` | Entscheidung: kein Backend, Audio bleibt auf dem Gerät. Was das Gerät verlässt und was nicht (hart) |
| `sleep-score.md` | Score v3: Formel, Komponenten, jede Zahl mit Harness. Die Spec, nicht die Erklärung |
| `DESIGN-color-and-contrast.md` | Farbe ist eine *Rolle*, nie ein Alpha-Wert; WCAG-Ziel; Zahlen aus `design/color/report.txt` |
| `widget-recording-plan.md` | Widget-Start/Stop: 8-Stunden-Deadline, kein App-Öffnen, welche Intents was tun |
| `widget-design.md` | Widget R3: Zustände, Texte, Tap-Modell. Erweitert `DESIGN-widget.md`, ändert `widget.md` §2/§4 |
| `widget-frame.md` | Widget-Geometrie: eine Kachel, zwei Zustände, das Tile springt beim Start nicht |
| `widget-integration.md` | Ist-Zustand nach dem Merge der drei Lanes: was tatsächlich läuft |
| `auto-start.md` | Armed Night: Zeitfenster, Weckpfad, Grenzen. „This document is the contract" |
| `insights.md` | Insights-Graph und Phasen-Schätzung aus Bewegung |
| `sounds.md` | Produktregel: Sounds sind Einschlaf-, kein Nacht-Feature |
| `versioning.md` | `VERSION` als einzige Quelle, `version.sh`, Build-Nummer |

## Vorgänger — nur lesen, wenn die neuere Datei schweigt

| Datei | Verhältnis |
| --- | --- |
| `DESIGN-widget.md` | R2-Design, die vier Familien — von `widget-design.md` (R3) erweitert |
| `widget.md` | R1, VERSION 0.4.2 — historisch, **außer §6 (Probe) und §7 (Messwerte)**, die der Code zitiert |

## Werkzeuge und Quellen — keine Doku, sondern Input

| Datei | Was es ist |
| --- | --- |
| `design/widget/states/README.md` | Generator-Notiz für die State-Sheets: Koordinaten, `1 CSS px = 1 pt`. Lesen, wenn du die Sheets in `widget-design.md` §3/§5 neu baust — nicht als Beschreibung des Verhaltens |

## Verlauf — nicht als Nachschlagewerk benutzen

| Datei | Was es ist |
| --- | --- |
| `PLAN.md` | Round-1-Plan vom 2026-11-13, Basis `43468db`. Überholt, aber die Herleitung |
| `design/sleep-score-contract.md` | UI-Entwurf 2026-11-13, sagt selbst „nothing here is implemented yet". Durch `sleep-score.md` (v3) ersetzt |
| `DESIGN-analyze-card-exit.md` | Lane-Record `analyze-card-exit`, abgeschlossen 2026-11-23 |

---

## Bekannte Zeiger-Fehler (Stand 2026-11-24)

- `widget-frame.md` verweist auf `WIDGET-SPEC-restored-frame.md` — **existiert nicht**.
  Diese Zeile ist der Grund, warum `repo-knowledge verify` sie nicht als Fehler zählt.
- `PLAN.md` wird **3×** aus dem Code zitiert. Beide Fundstellen sind **korrekt**: sie
  nennen §8.1 als Herkunft einer inzwischen geschlossenen Frage („now closed"). Kein
  Reparaturbedarf — deshalb steht es hier als Notiz und nicht als offener Punkt.
- Der Code zitiert `widget.md` **6×**. Beim Anfassen prüfen, ob §6/§7 gemeint ist oder ein
  Verweis auf den R1-Stand, den `widget-design.md` inzwischen ersetzt hat.

## Wenn keine Zeile passt

Dann ist die Frage entweder im Code beantwortet (die `///`-Kommentare sind die feinste
Quelle, die es gibt) oder noch offen. In beiden Fällen: nicht raten und keine 18. Datei
anlegen — erst klären, dann entscheiden, ob es hier eine Zeile bekommt.
