# Sleep sounds

**Produktregel:** Schlafgeräusche sind ein *Einschlaf*-Feature, kein *Nacht*-Feature. Sie laufen,
während man müde wird, und sind weg, bevor die Aufnahme zählt.

Der Grund ist mechanisch, nicht ästhetisch: ein durchgehendes Geräusch öffnet ein Event, das nie
schließt (die 25 s Stille kommen nie), also endet die Nacht als **ein** achtstündiges „Schnarchen".
Die Akustik-Metriken beschreiben dann den Regen, nicht den Schläfer, und Transkripte sind wertlos.
Deshalb:

| Situation | Verhalten |
| --- | --- |
| Leerlauf, nicht bewaffnet | spielt, Timer optional |
| Bewaffnet, vor dem Fenster | spielt; **Fade über 45 s ab dem Aufwachen des Detektors** (Kalibrierungsminute) |
| Aufnahme läuft | Wiedergabe wird **abgelehnt** („Recording needs a quiet room"); läuft noch etwas, wird es sofort gestoppt |
| Manueller Start (Mond) | sofortiger Stopp **vor** `detector.startRecording()` |
| Timer (Default) | **60 Minuten**, danach 30-s-Fade (quadratisch) |

Der 1-Stunden-Default ist die Produktentscheidung („fade out after 1 hour"). Der Stopp bei
Aufnahmebeginn bleibt trotzdem hart: eine bewaffnete Nacht kann innerhalb der Stunde starten, und
ein überlappendes Geräusch wäre kein Geschmacksfehler, sondern eine kaputte Nacht.

## Speicher & Bibliothek

* `Application Support/SleepTracker/Sounds/` — **Geschwister von `Clips/`, nicht darin**.
  `AudioClipStore.enforceRetention()` (500 MB / 30 Tage) löscht Beweise; Geräusche sind
  Nutzerinhalt. Getrennte Wurzel, getrenntes JSON, keine gemeinsame Budgetrechnung.
* `sounds.json` neben den Dateien: id, filename, title, category, addedAt, lastPlayedAt, volume,
  favorite, softenLoop, isBundled. Atomic write, wie `sessions.json`.
* Dateiname statt URL im Datensatz — der Container-UUID-Wechsel bei einer Neuinstallation hat schon
  einmal alle `clipURL`s ungültig gemacht (`ClipLocator`).
* **iCloud-Backup ist an** (Gegenteil von Clips): eine gepflegte Bibliothek soll ein Reinstall
  überleben.
* Import: `fileImporter` → security scope öffnen → `AVURLAsset`-Probe (1 s … 12 h) → kopieren.
  Duplikat = gleiche Größe + gleiche erste 1 MB (SHA-256).
* Ein neues Geräusch startet bei **40 %**, nie bei 100 %.

## Wiedergabe

`SoundPlayer` = `AVAudioEngine` + `AVAudioPlayerNode` mit `scheduleBuffer(…, options: .loops)`.
**Kein `AVPlayer`**: der lässt die Encoder-Delay-Frames einer AAC-Datei in der Naht stehen, also
klickt ein 30-s-Loop bei jedem Durchlauf. Der PlayerNode wiederholt den *dekodierten* Puffer —
nahtlos per Konstruktion.

* **Loop-Glättung** (Default an): 1,5 s Equal-Power-Crossfade vom Ende in den Anfang. Eine
  Regenaufnahme klingt am Ende selten wie an ihrem Anfang; ohne das klickt sie.
* Fade-in 5 s, Fade-out über `SleepTimerController` (30 s, quadratische Kurve) — dieselbe Maschine,
  die schon die Clip-Wiedergabe nutzt.
* Route-Wechsel (Kopfhörer raus, AirPlay weg) → `AVAudioEngineConfigurationChange` → Graph neu
  bauen und neu schedulen; Interruption → pausieren, bei `shouldResume` weiter.
* `AVAudioSession` fasst **nur** `AudioSessionController` an. Zwei Player, ein Aufnehmer, ein
  Gatekeeper — jede direkte `setCategory` ist ein Bug.

## Beispiele: synthetisch, nicht lizenziert

`scripts/make-sound-samples.py` erzeugt vier Loops (je ~30 s, 44,1 kHz stereo, AAC 96 kbit/s,
~340 KB): **Rain, Water, Waves, Noise** — einer pro Kategorie.

```bash
uv run --with numpy python3 scripts/make-sound-samples.py   # → ios/SleepTracker/Resources/Sounds/
```

Kein numpy im System-Python; `uv run --with numpy` ist der Weg. Die Dateien werden versioniert, das
Skript liegt daneben, damit die Binaries reproduzierbar sind statt rätselhaft.

**xcodegen flacht `Resources/Sounds/*.m4a` in die Bundle-Wurzel ab.** Der Seed sucht deshalb per
Endung und filtert auf die Kategorienamen — ein fremdes Audiofile im Bundle kann nie zu einem
Bibliothekseintrag werden.

## Verifikation

```bash
# 8 Checks: Retention lässt Sounds/ unberührt, ClipLocator löst veraltete Container-Pfade über
# den Dateinamen auf (genau der Bug, der die Analyse-Metriken gekostet hat)
swiftc -parse-as-library -O -o /tmp/verify-retention \
  scripts/verify-sound-retention.swift \
  ios/SleepTracker/Services/AudioClipStore.swift ios/SleepTracker/Services/ClipLocator.swift \
  ios/SleepTracker/Models/SleepSession.swift ios/SleepTracker/Services/AudioFeatures.swift
/tmp/verify-retention

# Auf dem Gerät, ohne zu tippen:
#   -sounds.probe YES        Bibliothek + Playback, Ergebnis in Documents/analysis-probe.log
#   -ui.tab sounds           startet im Sounds-Tab
#   -ui.sound detail         öffnet das Blatt des ersten Geräuschs (headless: niemand tippt das ⓘ)
#   -ui.tab history -ui.history graph   startet im Graph-Segment
```

Gemessen (11. Nov 2026, iPhone): 4 Samples gefunden (1,4 MB), `isPlaying=true` nach 4,6 s,
`volume=0.40`, kein Fehler. Hörbar prüfen (Naht, Klang, Fade) muss ein Mensch — das kann kein
Logfile.
