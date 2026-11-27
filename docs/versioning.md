# Versionierung

**Eine Zahl, eine Quelle: `VERSION` im Repo-Root.** `scripts/version.sh` schreibt sie
in `ios/project.yml` (`CFBundleShortVersionString`), der Build traegt sie in die
Info.plist, und `AppVersion.display` liest sie dort wieder aus. In Swift steht **keine**
Versionsnummer — eine literale Zahl ist genau so lange richtig, bis jemand die Datei
bumpt, und danach behauptet die About-Zeile etwas Falsches.

```bash
scripts/version.sh show                      # 0.2.0 build 2
scripts/version.sh bump minor                # 0.3.0, build +1
scripts/version.sh bump patch                # 0.3.1
scripts/version.sh set 0.4.0                 # explizit, build +1
scripts/version.sh check                     # exit 1, wenn VERSION, project.yml oder eine der beiden Info.plists auseinanderlaufen
```

Nach jedem Bump `scripts/ios.sh gen`, sonst baut Xcode mit der alten Info.plist.

## Regel

* **Vor dem Release: `0.x.y`.** Jede ausgelieferte Runde (Feature, Umbau, eine
  Verhaltensaenderung, die man auf dem Geraet sieht) hebelt die **Minor**-Stelle:
  0.2.0, 0.3.0, 0.4.0. Ein Fix **innerhalb** einer Runde hebt die **Patch**-Stelle.
* **`1.0.0` setzt nur der Nutzer**, einmal, mit den Worten "das ist das Release".
  Kein Agent entscheidet das ueber eine Feature-Liste: eine 1.0 ist ein Versprechen,
  und ob die App es einloest, weiss nur, wer sie benutzt.
* **Der Build-Zaehler laeuft immer hoch**, auch bei `set` (z. B. eine Korrektur an
  derselben Version). Damit ist "welches Binary liegt auf dem Telefon" eindeutig:
  `0.2.0 (2)` gegen `0.2.0 (1)`.
* Die Version ist **kein** Ersatz fuer einen Commit: sie sagt, welcher Stand laeuft,
  nicht was sich geaendert hat. Beim Bump gehoert die Aenderung in die Commit-Message.

## Wo die Zahl auftaucht

| Ort | Quelle |
| --- | --- |
| Settings (About-Zeile) | `AppVersion.display` → Bundle |
| Info.plist des Builds | `project.yml` ← `scripts/version.sh` |
| `VERSION` | einzige Wahrheit, versioniert |
| README, Docs | nur wenn ausdruecklich gefragt — sonst veralten sie |

`scripts/ios.sh doctor` prueft zusaetzlich, ob `VERSION` und `project.yml`
auseinanderlaufen, weil genau das nach einem handgemachten Bump passiert.
