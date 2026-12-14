<div align="center">

**English** · [Deutsch](README.de.md)

<img src=".github/readme/icon.png" width="128" alt="Hoppery app icon">

# Hoppery

**An app store for Homebrew's Mac apps and command line tools.**

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow?style=flat-square)](LICENSE) [![Platform: macOS 26+](https://img.shields.io/badge/platform-macOS%2026%2B-blue?style=flat-square)](#install) [![Swift 6](https://img.shields.io/badge/Swift-6-orange?style=flat-square)](#development) [![Latest release](https://img.shields.io/github/v/release/benjaminhuebner/Hoppery?style=flat-square&color=orange)](https://github.com/benjaminhuebner/Hoppery/releases/latest)

[Website](https://hoppery.benjaminhuebner.com) · [Features](#features) · [Install](#install) · [FAQ](#faq) · [Support](#support)

</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/readme/discover-dark.png">
  <img src=".github/readme/discover-light.png" width="100%" alt="The Discover page of Hoppery, a Homebrew GUI for Mac, with Firefox as the featured app">
</picture>

Hoppery is a free, open-source [Homebrew](https://brew.sh) GUI for macOS. It installs, updates and removes Mac apps (casks) with a click. In expert mode, it does the same for command line tools (formulae). If Homebrew isn't on your Mac yet, Hoppery installs it during setup.

## Features

- Discover has new picks every week, and Charts shows the most installed apps.
- In expert mode, the store also lists Homebrew's command line tools (formulae), with charts and categories of their own next to those of the Mac apps (casks).
- One click updates all your apps. Automatic updates also run while Hoppery is closed.
- When you uninstall an app, Hoppery also lists the caches, settings and other files it left behind. You choose which of them go into the Trash with it.
- Through iCloud, Hoppery shows the apps installed on your other Macs but not on this one.
- Once you add a developer's Homebrew tap, its apps show up in the store.
- The expert mode console shows every `brew` command Hoppery runs and takes your own commands too.

<p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/readme/product-page-dark.png">
  <img src=".github/readme/product-page-light.png" width="100%" alt="The product page of Stats in Hoppery">
</picture>
</p>

<p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/readme/updates-dark.png">
  <img src=".github/readme/updates-light.png" width="100%" alt="The Updates page with four available updates">
</picture>
</p>

<p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/readme/uninstall-dark.png">
  <img src=".github/readme/uninstall-light.png" width="100%" alt="The dialog for uninstalling Obsidian, with the app's data in the Library folder">
</picture>
</p>

## Install

Hoppery requires macOS 26 or later and a Mac with Apple silicon. Download `Hoppery.dmg` from the [releases page](https://github.com/benjaminhuebner/Hoppery/releases/latest) or install it with Homebrew:

```sh
brew install --cask benjaminhuebner/tap/hoppery
```

## FAQ

### Does Hoppery work with my existing Homebrew?

Yes. Hoppery uses the Homebrew on your Mac, and the apps you installed with `brew install --cask` appear under Installed. After setup, Hoppery adds its own tap, `benjaminhuebner/tap`. If you don't need it, you can remove it at any time.

### Why are some of my apps missing under Installed?

Hoppery only manages apps that Homebrew installed. Anything you got from the Mac App Store or a developer's website keeps updating as before.

### How do I uninstall Hoppery?

Choose Uninstall Hoppery… in the Hoppery menu. Hoppery then also removes its helper and its background updater. Homebrew and your apps stay on your Mac.

## Support

Found a bug or have a question? Use the [support form](https://hoppery.benjaminhuebner.com/support), write to [hello@benjaminhuebner.com](mailto:hello@benjaminhuebner.com) or [open an issue](https://github.com/benjaminhuebner/Hoppery/issues/new/choose).

## Development

To build Hoppery, you need Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen), which generates the Xcode project from `project.yml`:

```sh
brew install xcodegen
xcodegen generate
open Hoppery.xcodeproj
```

Run the tests with `swift test` in `Packages/HopperyKit`. Start Debug builds with `-safeMode YES`: Homebrew is then read-only, and Hoppery doesn't install, update or remove anything.

## Credits

| Project | Used for |
| --- | --- |
| [Homebrew](https://brew.sh) | Installing and removing the apps |
| [CaskFlow](https://github.com/alielsokary/CaskFlow) | App icons and categories |
| [Sparkle](https://github.com/sparkle-project/Sparkle) | Hoppery's own updates |
| [zerobrew](https://github.com/zerobrewhq/zerobrew) | Command line tools in expert mode |

Hoppery is not affiliated with Homebrew.

## License

[MIT](LICENSE) © 2026 [Benjamin Hübner](https://benjaminhuebner.com)
