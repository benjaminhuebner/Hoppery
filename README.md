# Hoppery

A Mac App Store for Homebrew. Browse, install, update and cleanly uninstall Mac apps (casks) and, in expert mode,
command line tools (formulae), with Homebrew and zerobrew doing the work underneath.

- **Store**: Discover with featured apps, trending apps and collections, Charts from Homebrew's public install
  analytics, Categories, search, and a product page for every app (icon, screenshots, description, version history,
  information, similar apps).
- **Sources**: Homebrew installs everything; zerobrew (beta, expert mode) can install command line tools faster. A
  developer who wants their apps in Hoppery publishes a Homebrew tap; you add it in Settings → Sources (`user/repo` or
  its GitHub address), and its apps appear in search and Installed. When several sources offer the same app, Hoppery
  shows it once and uses the source highest in your list.
- **Updates**: automatic app updates, also while Hoppery is closed, plus updates of Homebrew and zerobrew themselves.
- **Clean uninstall**: removes the app with its support files, caches and preferences, always into the Trash.
- **Other Macs**: each Mac keeps its list of apps in your iCloud, so another Mac's apps can be installed here in one
  go. A list file (File menu) covers a Mac with another Apple ID.
- **Expert mode**: shows the exact `brew`/`zb` commands and their output, and a console for typing your own.
- **Guided setup**: the onboarding installs Homebrew, asks for the permissions Hoppery needs and gets everything ready.

Requires macOS 26 or later.

## Build

```sh
brew install xcodegen          # once
xcodegen generate              # creates Hoppery.xcodeproj from project.yml
open Hoppery.xcodeproj         # scheme "Hoppery"
```

Command line:

```sh
xcodebuild -project Hoppery.xcodeproj -scheme Hoppery -configuration Debug build
cd Packages/HopperyKit && swift test
```

Debug builds should be started with `-safeMode YES`: the package managers are then read-only and every install,
update and uninstall is simulated.

`Scripts/build-local-app.sh` builds a signed Release copy into `Build/Local/Hoppery.app`. `Scripts/sign-app.sh` signs a
build with the Developer ID certificate in the keychain; the root helper and iCloud work only in such a copy. Hoppery
is not sandboxed: it runs package managers and installs into /Applications.

## Structure

A thin app target (`Hoppery/`) composes the local Swift package `Packages/HopperyKit`:

| Module | Content |
|---|---|
| `BrewCore` | Models, service contracts, the observable app model, process runner |
| `BrewCatalog` | Homebrew JSON API and analytics, the Hoppery API, taps, product page extras |
| `BrewEngine` | Homebrew and zerobrew backends, their installers, output parsing |
| `BrewUninstall` | Finding an app's leftovers and moving them to the Trash |
| `BrewHelper` | The privileged helper's side: who may ask what, kept passwords, running as root |
| `BrewDesign` | Design tokens and shared components |
| `Feature*` | Store, product page, library, onboarding and settings UIs |

`HopperyAgent` (updates while the app is closed), `HopperyHelper` (the root helper) and `hoppery-askpass` are small
programs inside the app bundle.

## Data sources

- Homebrew JSON API and analytics: <https://formulae.brew.sh>
- App icons, categories and bundle identifiers: [CaskFlow](https://github.com/alielsokary/CaskFlow) (MIT)
- Descriptions, categories and the editorial selection for Discover: the Hoppery API
  (<https://hoppery.benjaminhuebner.com/api/v1>), with a copy in the app for offline use (`Scripts/update-seed.sh`)
- Product page extras: Mac App Store lookup by bundle identifier, GitHub repository data, homepage preview images
- The Homebrew and zerobrew logos are the projects' own (from <https://brew.sh> and
  <https://github.com/zerobrewhq/zerobrew>) and only name the package manager
