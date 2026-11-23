# Sleep Tight: Aufnahme vom Home-Screen-Widget

## Zwei getrennte Startwege

| Weg | Was der Tipp auslöst | Dauer |
| --- | --- | --- |
| **Start recording · Up to 8 hours** (iOS 18+, Home-Bildschirm Small/Medium) | Startet die Aufnahme im App-Prozess über `StartWidgetRecordingIntent`, ohne eine App-Szene zu öffnen. Mikrofonfreigabe und Live Activities sind Voraussetzung. | Höchstens acht Stunden, mit aktiver Live Activity. |
| **Open app** → Start auf dem Sleep-Tab (iOS 17+) | Der Link navigiert nur; der Nutzer startet danach in der App. Er ersetzt den früheren Widget-Befehl **Open & start**. | Die normale In-App-Aufnahme hat **kein** 8-Stunden-Widget-Limit. Geplante Nächte behalten ihr Zeitfenster. |

Bei iOS 17, ausstehender/verweigerter Mikrofonfreigabe oder deaktivierten Live Activities zeigt das Home-Widget einen Hinweis und den separaten Link **Open app**. Kein Startpfad öffnet die App automatisch, und kein Start wird für später gespeichert. Der alte Intent-Typ bleibt für gecachte Widgets als reiner Refresh erhalten. Die Sperrbildschirm-Tiles starten keine Aufnahme; sie zeigen den Zustand und können eine laufende Session stoppen.

## Technischer Vertrag

- `StartWidgetRecordingIntent` kombiniert [`AudioRecordingIntent`](https://developer.apple.com/documentation/appintents/audiorecordingintent) und [`LiveActivityIntent`](https://developer.apple.com/documentation/appintents/liveactivityintent). Ab iOS 26 wird `.background` explizit gesetzt; auch auf iOS 18 ist `openAppWhenRun` aus. Der Intent ist in beiden Targets registriert, aber nur die App führt ihn aus. Es gibt keinen Szenenwechsel, Deep Link, Wartepfad auf `.active` oder Recorder in der Extension.
- `WidgetSync` prüft den gemeinsamen Datenkanal und die aktuellen Berechtigungen erneut. Es fordert eine lokale [`Activity`](https://developer.apple.com/documentation/activitykit/activity/request(attributes:content:pushtype:)) an, bevor der vorhandene `SleepSessionManager` die Aufnahme öffnet. Die `ActivityConfiguration` liegt im Widget-Target. Autorisierung oder Start können trotzdem scheitern; dann endet die angeforderte Activity und das Widget bleibt in einem Nicht-Aufnahmezustand. Die Berechtigungsabfrage im Headless-Pfad zeigt keinen Dialog.
- Die monotone Deadline ist **8 Stunden ab Activity-Anforderung**, nicht ab dem ersten Audiosample: Der kurze technische Start zählt mit, damit das Mikrofon nie über Apples [ActivityKit-Laufzeit](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities) hinausläuft. Es gibt keinen vorsorglichen früheren Abschlag und kein Nachstarten einer zweiten Activity. Recorder-Dauer und Session-Timer erzwingen dieselbe Deadline; die Recorder-Rückmeldung dient als zweiter Weg zur Persistierung. Falls iOS die Activity vorher beendet oder sie entfernt wird, stoppt die Aufnahme und die bisherige Nacht wird gespeichert. Erzwungenes Beenden des Prozesses durch iOS oder den Nutzer ist keine saubere Stopp-Aktion und nicht als persistierbarer Normalfall zugesichert.
- Ein erfolgreicher Start schreibt `sessionID`, `startedAt` und `recordingDeadline` in den bestehenden App-Group- bzw. Keychain-Snapshot. `Session active` zeigt den laufenden Timer und einen eigenen **Stop**-Button. Der Button beendet nur seine konkrete Session-ID und öffnet keine Szene. Beim Stopp wird zuerst die begrenzte Teilnacht im lokalen Verlauf geschrieben; der bestehende Export ergänzt die erkannten Audioclips. Das Widget zeigt danach wieder die letzte Nacht, ohne Rohdaten in den gemeinsamen Speicher zu kopieren.
- **Open app** ist kein Fallback aus `perform()`. Im startfähigen Idle-Zustand ist die Pille der Start-Button und die übrige Kachel trägt `widgetURL(sleeptight://sleep)`; in den Hinweis- und Fehlerzuständen ist die ganze Kachel ein `Link`, und die sichtbare Pille sagt nur, was ein Tipp tut. Wie bei anderen iOS-Widgets entscheidet WidgetKit über Taps außerhalb beschrifteter Controls; die Keine-App-UI-Zusage gilt für **Start** und **Stop**.

## Vor Freigabe auf einem signierten iPhone prüfen

Kompilierung, Vertrags-Tests und der Simulator-Host-Probe ersetzen keinen echten SpringBoard-Tap. Ohne Debugger Small und Medium separat testen:

1. Mikrofon in der App freigeben, Live Activities zulassen, dann die App suspendieren. Mit nicht laufendem Prozess und nach Nutzer-Force-Quit getrennt wiederholen. Bei **Start recording** muss der Home Screen sichtbar bleiben, während Mikrofonindikator/Live Activity erscheinen und echte Audio-Samples ankommen. Timer und Session-ID prüfen; ein zweiter Start darf keine weitere Session erzeugen.
2. **Stop** muss ohne App-UI genau diese Session beenden; eine alte ID ist wirkungslos. Anschließend Verlauf und abspielbaren Clip prüfen. Mikrofon- und Activity-Ende kontrollieren.
3. Für die Ablaufprobe auf einem separaten QA-Build `WidgetBridge.maximumRecordingSeconds` kurz setzen, denselben Stopp- und Persistierungspfad ausführen und die QA-Änderung **nicht** übernehmen. Produktionsgrenze `28_800` Sekunden im Vertrags-Test prüfen. Entfernen der Live Activity und App- bzw. Systemunterbrechungen gesondert testen.
4. iOS 17, verweigertes/nicht erteiltes Mikrofon, abgeschaltete Live Activities: kein automatisches Öffnen; nur der separate **Open app**-Link öffnet den Sleep-Tab. Auch den Start in der App, ihre geplante Nacht und Widget-Stopp einer In-App-Aufnahme regressionsprüfen.

`scripts/check.sh widget-bridge` prüft den Vertrag. `-widget.probe stop` prüft den In-App-Recorder und den sessiongebundenen Mailbox-Stopp; `-widget.probe bounded` ruft den Intent **direkt im Host** auf. Beide Proben sagen nichts über SpringBoards Intent-Dispatch oder den sichtbaren App-Wechsel aus.
