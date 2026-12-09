<div align="center">

<img src=".github/readme/icon.png" width="128" alt="Hoppery app icon: a hop cone in yellow and orange leaves on a brown square">

# Hoppery

**An app store for Homebrew. Install, update and remove Mac apps without opening Terminal.**

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow?style=flat-square)](LICENSE) [![Platform: macOS 26+](https://img.shields.io/badge/platform-macOS%2026%2B-blue?style=flat-square)](#install) [![Swift 6](https://img.shields.io/badge/Swift-6-orange?style=flat-square)](#for-developers) [![Latest release](https://img.shields.io/github/v/release/benjaminhuebner/Hoppery?style=flat-square&color=orange)](https://github.com/benjaminhuebner/Hoppery/releases/latest)

[Website](https://hoppery.benjaminhuebner.com) · [What it does](#what-it-does) · [Permissions](#what-hoppery-asks-for) · [Install](#install) · [Privacy](#privacy) · [FAQ](#faq) · [Support](#support) · [For developers](#for-developers)

</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/readme/discover-dark.png">
  <img src=".github/readme/discover-light.png" width="100%" alt="Hoppery's Discover page. A large card features Firefox with its artwork, the line Web browser, its downloads this month, its size and an Update button, with arrows to page through the other featured apps. Trending apps start below it. The sidebar lists Discover, Charts, the categories, and Updates and Installed under My Apps.">
</picture>

Hoppery is a free, open-source Mac app for the apps in [Homebrew](https://brew.sh). You browse them the way you would in the Mac App Store, click Get, and Homebrew installs the app underneath. Hoppery keeps those apps up to date, also while it is closed, and when you remove one, everything it left behind goes into the Trash with it.

Homebrew does the actual work, and Hoppery tells you in plain words what it is doing. Once you allow Hoppery's helper, you type your password one time and not for every install. If Homebrew isn't on your Mac yet, Hoppery installs it during setup.

## What it does

### The store

Discover opens with a few featured apps that change every week. Below them come trending apps and collections, and popular apps from the categories you already use. Charts ranks apps by how often Homebrew users installed them in the last 30 days, 90 days and year, side by side. Categories sorts the catalog by topic, and you can pin the ones you use to the sidebar.

Every app has a product page with its icon, screenshots, a description and the version history. For an app on GitHub, the version history comes from its releases, and its README stands in when no other description exists. When an app is also in the Mac App Store, the page says so and links there.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/readme/product-page-dark.png">
  <img src=".github/readme/product-page-light.png" width="100%" alt="The product page of Stats. A banner of its screenshots runs across the top. Below it are the app's icon, its name, the line System monitor in the menu bar, its developer and a Get button, then its downloads this month, its version and its size, and an About section with Details beside it.">
</picture>

### Updates

My Apps → Updates lists every app with a newer version. Update All updates them together, or you update one at a time. With automatic updates on (Settings → Updates), Hoppery's background updater installs them on a schedule you pick, also while Hoppery is closed, and you can leave single apps out. Apps with an updater of their own, like most browsers, are included as long as the copy on your Mac is older than Homebrew's; one switch in the same place leaves them to their own updater.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/readme/updates-dark.png">
  <img src=".github/readme/updates-light.png" width="100%" alt="The Updates page. Four apps have a newer version: Firefox, IINA, Obsidian and Visual Studio Code, each with its installed and its new version number and an Update button. Check for Updates and Update All sit at the top right, and the line under the title says that automatic updates are on.">
</picture>

### Clean uninstall

Installed lists what Homebrew installed on this Mac. Uninstall removes the app together with what it left behind, such as its support files, caches, settings, saved windows and logs. All of it goes into the Trash, so you can still put it back. Hoppery never removes files that belong to macOS or to Apple's apps.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/readme/uninstall-dark.png">
  <img src=".github/readme/uninstall-light.png" width="100%" alt="The dialog Uninstall Obsidian? over the Installed list. Also move app data to the Trash is ticked, and the list under it names six items in the Library folder with their sizes: Application Support, Caches, HTTPStorages, Logs, Preferences and Saved Application State. The three that the app's Homebrew package lists for removal are ticked, 486 MB together. Cancel and a red Uninstall button close the dialog.">
</picture>

### Your other Macs

Each Mac keeps its list of apps in your iCloud. My Apps → On Other Macs shows the apps your other Macs have and this one doesn't, and Install All… installs the ones you tick. For a Mac signed in with another Apple ID, File → Export App List… saves the list as a file, and File → Open App List… on the other Mac installs from it.

### Developers' own sources

A developer can publish apps in a Homebrew tap of their own. Add it in Settings → Sources → Add Source… with its name (`user/repo`) or its GitHub address, and its apps show up in search and in Installed. When two sources offer the same app, Hoppery lists it once and installs it from the source higher in your list.

### Expert mode

Expert mode is for people who know Homebrew. It adds the command line tools (formulae) to the store, next to the apps (casks), and shows the real `brew` commands and their output on every product page. A console at the bottom of the window lists every command Hoppery runs and takes your own `brew` and `zb` commands. Expert mode also brings a Homebrew page for its health check and cleanup, with all your taps in one table, and it offers [zerobrew](https://github.com/zerobrewhq/zerobrew), a faster installer for command line tools that is still in beta.

## What Hoppery asks for

Setup walks you through each permission and skips the ones your Mac has already granted.

| Permission | Why |
| --- | --- |
| Hoppery's helper (Login Items) | Installers that need administrator rights run through it, so you type your password one time instead of for every install. You can use Touch ID or your password each time instead. |
| App Management | macOS refuses to let one app update or remove another developer's app without it. |
| App data (Full Disk Access on macOS 27) | Sandboxed apps keep their data in a container that only an app with this permission can empty. Without it, Uninstall removes the app and leaves that data behind. |

Hoppery isn't sandboxed and isn't in the Mac App Store: it runs Homebrew and installs into `/Applications`, which a sandboxed app can't do.

## Install

Hoppery needs macOS 26 or later, on Apple silicon or Intel.

Download `Hoppery.dmg` from the [releases page](https://github.com/benjaminhuebner/Hoppery/releases/latest), open it and drag Hoppery to Applications. If you already use Homebrew:

```sh
brew install --cask benjaminhuebner/tap/hoppery
```

Hoppery is signed with a Developer ID and notarized by Apple. It updates itself through [Sparkle](https://sparkle-project.org), whichever way you installed it. Settings → Updates has the switch for that and a Check Now button.

To remove Hoppery, choose Uninstall Hoppery… in the Hoppery menu. It removes its background updater, its helper and the password the helper kept, its list in iCloud and its settings, then moves itself to the Trash. Homebrew and the apps you installed stay.

## Privacy

Hoppery has no account and collects no statistics about you. It downloads what it needs to show the catalog and to stay up to date:

- the app lists and install counts from Homebrew's public API (formulae.brew.sh)
- app descriptions and categories from Hoppery's own API (hoppery.benjaminhuebner.com), which also has Discover's weekly picks
- app icons from CaskFlow, through the jsDelivr CDN
- for a product page: the app's entry in Apple's Mac App Store lookup, its GitHub project and pictures from its homepage
- its own updates and, during setup, Homebrew's installer from GitHub

Homebrew sends anonymous install statistics of its own unless you turned them off. That is Homebrew's setting, and Hoppery doesn't change it; `brew analytics off` in Terminal or the expert mode console turns it off.

Help → Copy Support Information puts a short report on the clipboard for a bug report. Hoppery doesn't send it anywhere; you decide where to paste it.

## FAQ

### I already use Homebrew. What happens to my apps?

Hoppery works with the Homebrew you have. Apps you installed with `brew install --cask` appear under Installed, and you can keep using `brew` in Terminal next to it.

### Why doesn't Installed show all my apps?

It lists the apps Homebrew installed. An app from the Mac App Store or a download from a website isn't managed by Homebrew; its product page in Hoppery says Open instead of Get. Hoppery can't update or remove such apps, and it can't install anything Homebrew doesn't offer.

### Hoppery added a source I didn't add. What is it?

`benjaminhuebner/tap` is Hoppery's own source and holds Hoppery itself. It is added once, when setup is done. If you remove it in Settings → Sources, it doesn't come back.

### Can I get my apps from Hoppery onto a new Mac?

Install Hoppery on the new Mac and sign in with the same Apple ID. At the end of setup Hoppery offers your other Macs' apps, and later My Apps → On Other Macs has them.

## Support

Something doesn't work, or you have a question? Use the [support form](https://hoppery.benjaminhuebner.com/support), write to [hello@benjaminhuebner.com](mailto:hello@benjaminhuebner.com) or [open an issue](https://github.com/benjaminhuebner/Hoppery/issues/new/choose). In Hoppery, the Help menu has Contact Support and Report a Bug, which fills in your Hoppery and macOS versions. About Hoppery lists the same addresses.

## For developers

### Build

You need Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen), which creates `Hoppery.xcodeproj` from `project.yml`:

```sh
brew install xcodegen
xcodegen generate
open Hoppery.xcodeproj
```

From the command line:

```sh
xcodebuild -project Hoppery.xcodeproj -scheme Hoppery -configuration Debug build
cd Packages/HopperyKit && swift test
```

Start Debug builds with `-safeMode YES`. Homebrew and zerobrew are then read-only, and Hoppery only pretends to change apps. Debug builds never register the background updater or the helper.

`Scripts/build-local-app.sh` builds a Release copy into `Build/Local/Hoppery.app`, signed by `Scripts/sign-app.sh` with the Developer ID in your keychain. The helper and iCloud only work in a copy signed by the team.

### Structure

The app target (`Hoppery/`) is thin and composes the Swift package `Packages/HopperyKit`:

| Module | Content |
| --- | --- |
| `BrewCore` | Models, service contracts, the observable app model, the process runner |
| `BrewCatalog` | Homebrew's API and analytics, the Hoppery API, taps, product page extras |
| `BrewEngine` | The Homebrew and zerobrew backends, their installers, output parsing |
| `BrewUninstall` | Finding an app's leftovers and moving them to the Trash |
| `BrewHelper` | The helper's side: who may ask for what, kept passwords, running as root |
| `BrewDesign` | Design tokens and shared views |
| `Feature*` | Store, product page, library, onboarding and settings |

`HopperyAgent` (updates while the app is closed), `HopperyHelper` (the privileged helper) and `hoppery-askpass` are small programs inside the app bundle.

### Releases

A tag starts a release. After you push `v1.0.1`, `.github/workflows/release.yml`:

1. runs the tests and builds Hoppery for Apple silicon and Intel,
2. signs the app with the Developer ID and has Apple notarize it,
3. publishes `Hoppery.dmg` on a GitHub release,
4. adds the release to the update feed (`appcast.xml`, attached to the newest release),
5. asks the Homebrew tap to pick up the new version.

The release's text is what Hoppery shows in its update window. A `## Deutsch` and a `## Français` section at the end give German and French users their own text. Editing the release text later updates the feed too.

The workflow needs these repository secrets; `.github/scripts/release-secrets.sh` checks each one and stores it: `DEVELOPER_ID_P12`, `DEVELOPER_ID_P12_PASSWORD`, `HOPPERY_PROVISIONING_PROFILE`, `NOTARY_KEY`, `NOTARY_KEY_ID`, `NOTARY_ISSUER_ID`, `SPARKLE_PRIVATE_KEY` and `HOMEBREW_TAP_TOKEN`.

## Credits

| Project | Used for |
| --- | --- |
| [Homebrew](https://brew.sh) | Does all the installing and removing; its public API and install analytics fill the catalog |
| [zerobrew](https://github.com/zerobrewhq/zerobrew) | The faster installer for command line tools in expert mode |
| [CaskFlow](https://github.com/alielsokary/CaskFlow) | App icons, categories and bundle identifiers (MIT) |
| [Sparkle](https://github.com/sparkle-project/Sparkle) | Hoppery's own updates |

The Homebrew and zerobrew logos belong to their projects and only name the package manager. Hoppery is not affiliated with Homebrew. The interface is in English, with German and French translations.

## License

[MIT](LICENSE) © 2026 [Benjamin Hübner](https://benjaminhuebner.com)
