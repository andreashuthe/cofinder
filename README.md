# CoFinder

Dateimanager für macOS mit zwei Hälften, F-Tasten und Archiven, die sich wie Ordner öffnen.

## Bauen und starten

Voraussetzung: macOS 13 oder neuer und Xcode oder die Command Line Tools (`xcode-select --install`).

```bash
bash build.sh --run
```

Die App liegt danach in `dist/CoFinder.app` und lässt sich nach „Programme“ ziehen. Tests laufen mit `swift test` (braucht Xcode).

## Tasten

Auf MacBooks steuern die F-Tasten sonst Helligkeit und Ton. Entweder `fn` mitdrücken oder in den Systemeinstellungen unter Tastatur die F-Tasten als Standard-Funktionstasten festlegen.

| Taste | Funktion |
|---|---|
| ⇥ | Hälfte wechseln |
| ⏎ | Ordner, Archiv oder Datei öffnen |
| ⌫ oder ⌘↑ | Eine Ebene nach oben |
| F3 oder Leertaste | Schreibgeschützt ansehen, F3 oder Esc schließt |
| F4 | Mit festgelegtem Programm öffnen, sonst Standardprogramm |
| F5 / F6 | In die andere Hälfte kopieren / bewegen |
| ⇧F6 | Umbenennen |
| F7 / F8 | Neuer Ordner / Papierkorb |
| ⌥F3 | Zwei Dateien nebeneinander vergleichen |
| ⇧F2 | Ordner beider Hälften vergleichen, erneut drücken bricht ab |
| ⌘F | Suche nach Name und Inhalt |
| ⌘T / ⌘W | Tab öffnen / schließen |
| ⇧⌘. | Unsichtbare Dateien |
| ⌥⌘C | Dateipfad kopieren, auch per Rechtsklick |
| ⌃⌘T | Ordner zur Seitenleiste hinzufügen |

Welches Programm F4 je Dateiendung öffnet, legst du unter **CoFinder > Einstellungen** (⌘,) fest.

## Spalten

Ein Rechtsklick auf die Spaltenköpfe blendet Spalten ein und aus, für beide Hälften zugleich. Die Reihenfolge änderst du durch Ziehen der Köpfe. „Zuletzt geöffnet“, „Version“ und „Kommentare“ stammen aus dem Spotlight-Index und bleiben auf nicht indizierten Laufwerken leer.

## Syntaxfarben

F3 färbt Quelltext in 194 Sprachen ein. In der Leiste unten im Fenster wählst du Sprache und Theme oder schaltest die Farben ab. CoFinder merkt sich je ein Theme für das helle und das dunkle Erscheinungsbild. Texte über 1 Million Zeichen bleiben einfarbig.

Die Einfärbung stammt von [highlight.js](https://highlightjs.org) (BSD-3-Clause), Lizenzen in `Resources/Highlight/LICENSE-highlightjs.txt`. Zum Aktualisieren gibt es `tools/update-highlight.mjs`.

## Vergleichen

**Dateien (⌥F3):** Vergleicht je eine markierte Datei pro Hälfte oder zwei markierte in derselben Hälfte. Mit ⌘↓ und ⌘↑ springst du zwischen den Unterschieden. Bei Binärdateien und Texten über 20 MB nennt CoFinder nur die erste Abweichung.

**Ordner (⇧F2):** Vergleicht den Inhalt samt Unterordnern und wählt alle Abweichungen aus: Grün gibt es nur auf dieser Seite, Orange ist verschieden, Rot war nicht vergleichbar. Mit F5 kopierst du die Auswahl der aktiven Hälfte in die andere.

## Zugriffsrechte

macOS fragt beim ersten Öffnen von Schreibtisch, Dokumente und Downloads nach. Für alle übrigen geschützten Ordner braucht CoFinder „Festplattenvollzugriff“ (Systemeinstellungen > Datenschutz & Sicherheit). Nach jedem neuen Build kann macOS erneut fragen, weil die App nur lokal signiert ist.

## Grenzen

- Archive sind nur lesbar. Passwortgeschützte Archive öffnen sich nicht.
- Dateien, die du mit F4 aus einem Archiv öffnest, sind Kopien. Änderungen landen nicht im Archiv.
- Word- und Excel-Dateien durchsucht die Inhaltssuche nicht, PDF und Textdateien schon.

## Lizenz

CoFinder steht unter der [MIT-Lizenz](LICENSE). highlight.js und die mitgelieferten Themes haben eigene Lizenzen, siehe [`Resources/Highlight/LICENSE-highlightjs.txt`](Resources/Highlight/LICENSE-highlightjs.txt).

CoFinder ist ein unabhängiges Projekt und steht in keiner Verbindung zu Apple. Finder und macOS sind Marken von Apple Inc.
