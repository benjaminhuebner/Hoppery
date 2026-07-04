# Hoppery

A Mac App Store for Homebrew. Browse, install, update and cleanly uninstall Mac apps (casks) and, in expert mode,
command line tools (formulae), with Homebrew and zerobrew doing the work underneath.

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
