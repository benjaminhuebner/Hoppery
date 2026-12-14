<div align="center">

[English](README.md) · **Deutsch**

<img src=".github/readme/icon.png" width="128" alt="App-Symbol von Hoppery">

# Hoppery

**Ein App-Store für die Mac-Apps und Befehlszeilen-Tools aus Homebrew.**

[![Lizenz: MIT](https://img.shields.io/badge/Lizenz-MIT-yellow?style=flat-square)](LICENSE) [![Plattform: macOS 26+](https://img.shields.io/badge/Plattform-macOS%2026%2B-blue?style=flat-square)](#installation) [![Swift 6](https://img.shields.io/badge/Swift-6-orange?style=flat-square)](#entwicklung) [![Neueste Version](https://img.shields.io/github/v/release/benjaminhuebner/Hoppery?style=flat-square&color=orange&label=Version)](https://github.com/benjaminhuebner/Hoppery/releases/latest)

[Website](https://hoppery.benjaminhuebner.com) · [Funktionen](#funktionen) · [Installation](#installation) · [Häufige Fragen](#häufige-fragen) · [Support](#support)

</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/readme/de/discover-dark.png">
  <img src=".github/readme/de/discover-light.png" width="100%" alt="Die Seite „Entdecken“ in Hoppery, einer grafischen Oberfläche für Homebrew, mit Firefox als empfohlener App">
</picture>

Hoppery ist eine kostenlose, quelloffene grafische Oberfläche für [Homebrew](https://brew.sh) auf dem Mac. Mac-Apps (Casks) installierst, aktualisierst und entfernst du damit per Klick, im Expertenmodus auch Befehlszeilen-Tools (Formulae). Ist Homebrew noch nicht auf deinem Mac, installiert Hoppery es bei der Einrichtung.

## Funktionen

- „Entdecken“ zeigt jede Woche neue Empfehlungen, „Charts“ die am häufigsten installierten Apps.
- Im Expertenmodus stehen auch die Befehlszeilen-Tools (Formulae) aus Homebrew im Store, mit eigenen Charts und Kategorien neben denen der Mac-Apps (Casks).
- Mit einem Klick aktualisierst du alle Apps. Automatische Updates laufen auch, wenn Hoppery geschlossen ist.
- Beim Deinstallieren zeigt Hoppery auch die Caches, Einstellungen und anderen Dateien, die eine App hinterlassen hat. Du wählst, welche davon mit in den Papierkorb kommen.
- Über iCloud zeigt Hoppery die Apps, die auf deinen anderen Macs installiert sind, aber nicht auf diesem.
- Fügst du den Homebrew-Tap eines Entwicklers hinzu, erscheinen dessen Apps im Store.
- Die Konsole des Expertenmodus zeigt jeden `brew`-Befehl, den Hoppery ausführt. Dort kannst du auch eigene Befehle eingeben.

<p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/readme/de/product-page-dark.png">
  <img src=".github/readme/de/product-page-light.png" width="100%" alt="Die Produktseite von Stats in Hoppery">
</picture>
</p>

<p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/readme/de/updates-dark.png">
  <img src=".github/readme/de/updates-light.png" width="100%" alt="Die Seite „Updates“ mit vier verfügbaren Updates">
</picture>
</p>

<p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/readme/de/uninstall-dark.png">
  <img src=".github/readme/de/uninstall-light.png" width="100%" alt="Der Dialog zum Deinstallieren von Obsidian mit den Daten der App im Ordner „Library“">
</picture>
</p>

## Installation

Hoppery erfordert macOS 26 oder neuer und einen Mac mit Apple Chip. Lade `Hoppery.dmg` von der [Release-Seite](https://github.com/benjaminhuebner/Hoppery/releases/latest) oder installiere Hoppery mit Homebrew:

```sh
brew install --cask benjaminhuebner/tap/hoppery
```

## Häufige Fragen

### Funktioniert Hoppery mit einem vorhandenen Homebrew?

Ja. Hoppery nutzt das Homebrew auf deinem Mac und zeigt die Apps, die du mit `brew install --cask` installiert hast, unter „Installiert“. Nach der Einrichtung fügt Hoppery seinen eigenen Tap `benjaminhuebner/tap` hinzu. Brauchst du ihn nicht, kannst du ihn jederzeit wieder entfernen.

### Warum fehlen manche Apps unter „Installiert“?

Hoppery verwaltet nur Apps, die Homebrew installiert hat. Was du aus dem Mac App Store oder von der Website eines Entwicklers geladen hast, aktualisiert sich weiter wie bisher.

### Wie lässt sich Hoppery deinstallieren?

Wähle im Menü „Hoppery“ den Befehl „Hoppery deinstallieren …“. Dann entfernt Hoppery auch sein Hilfsprogramm und den Hintergrund-Updater. Homebrew und deine Apps bleiben auf deinem Mac.

## Support

Für Fehler und Fragen gibt es das [Support-Formular](https://hoppery.benjaminhuebner.com/support). Du kannst auch an [hello@benjaminhuebner.com](mailto:hello@benjaminhuebner.com) schreiben oder [ein Issue erstellen](https://github.com/benjaminhuebner/Hoppery/issues/new/choose).

## Entwicklung

Zum Bauen brauchst du Xcode 27 und [XcodeGen](https://github.com/yonaskolb/XcodeGen). XcodeGen erzeugt das Xcode-Projekt aus `project.yml`:

```sh
brew install xcodegen
xcodegen generate
open Hoppery.xcodeproj
```

In `Packages/HopperyKit` laufen die Tests mit `swift test`. Starte Debug-Builds mit `-safeMode YES`. Dann ändert Hoppery nichts an Homebrew oder deinen Apps.

## Verwendete Projekte

| Projekt | Wofür |
| --- | --- |
| [Homebrew](https://brew.sh) | Installieren und Entfernen der Apps |
| [CaskFlow](https://github.com/alielsokary/CaskFlow) | App-Symbole und Kategorien |
| [Sparkle](https://github.com/sparkle-project/Sparkle) | Updates von Hoppery selbst |
| [zerobrew](https://github.com/zerobrewhq/zerobrew) | Befehlszeilen-Tools im Expertenmodus |

Hoppery gehört nicht zum Homebrew-Projekt.

## Lizenz

[MIT](LICENSE) © 2026 [Benjamin Hübner](https://benjaminhuebner.com)
