# CoFinder: Entwurf (freigegeben am 22.12.2026)

**Ziel:** Arbeitsweise des Total Commanders auf dem Mac, mit Optik und Bedienung des Finders.

## Ansätze
| Ansatz | Bewertung |
|---|---|
| Finder-Erweiterung | verworfen: nur Badges, Menüs und Toolbar-Buttons möglich |
| SwiftUI-App | verworfen: große Listen und Tastatursteuerung sind schwächer |
| **AppKit-App** | **gewählt**: dieselben nativen Bausteine, volle Tastaturkontrolle |

## Syntaxfarben (ergänzt am 22.12.2026)
| Technik | Bewertung |
|---|---|
| tree-sitter (Neon, CodeEditSourceEditor) | verworfen: genauer, aber ein eigener Parser je Sprache; lohnt sich vor allem beim Bearbeiten |
| Swift-Pakete um highlight.js (HighlighterSwift, Highlightr) | verworfen: Highlightr wird nicht mehr gepflegt; beide brächten ein Paket mit eigenen Ressourcen in den Build |
| **highlight.js direkt über JavaScriptCore** | **gewählt**: viele Sprachen und Themes, wenig eigener Code |

## Umfang
- Zwei Hälften mit eigenen Tabs, Seitenleiste, Funktionstastenleiste
- Archive wie Ordner (über `/usr/bin/bsdtar`), nur lesen und entpacken
- Suche nach Name und Inhalt, optional in Archiven
- Datei- und Ordnervergleich, nur lesend (ergänzt am 22.12.2026)
- F3 schreibgeschützt ansehen, F4 mit Standard- oder festgelegtem Programm öffnen
- F5 kopieren, F6 bewegen, F7 neuer Ordner, F8 Papierkorb

## Nicht enthalten
- Zusammenführen von Unterschieden
- Schreiben in Archive, passwortgeschützte Archive, Symbol-/Spalten-/Galerieansicht

## Regeln
- Beim Ersetzen landet die alte Datei im Papierkorb, nie direkt gelöscht.
- Dateien aus Archiven werden für F3/F4 als schreibgeschützte Kopie entpackt.
- Die Quarantäne-Markierung eines Archivs geht auf entpackte Dateien über.
- Nicht geladene iCloud-Dateien werden bei der Suche übersprungen und gezählt.
- Einzige Fremdbibliothek ist highlight.js für die Syntaxfarben, fest eingebunden und ohne Netzzugriff.

## Aufbau
| Baustein | Aufgabe |
|---|---|
| `CoFinderCore` | Alles ohne Oberfläche: Archive, Suche, Vergleich, Dateioperationen, Verlauf und Tabs, Sortierung |
| `MainWindowController` | Koordiniert beide Hälften, nimmt Menübefehle entgegen |
| `PaneViewController` | Eine Hälfte: lädt Orte, verbindet Tabs, Liste und Leisten |
| `FileListController` | Dateiliste mit Filter, Auswahl, Ziehen und Ablegen |
| `ColumnController` | Auswahl, Reihenfolge und Breite der Spalten |
| `FileCellView`, `PaneBars`, `TabBarView` | Reine Darstellung |

`CoFinderCore` kennt die Oberfläche nicht. Die Hälften kennen einander nicht.
