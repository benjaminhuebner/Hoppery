//
//  Fixtures.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 17.09.26.
//

import Foundation

/// Test fixtures, captured from brew 7.0.13 and zb 0.2.1 with read-only commands (`brew info`, `brew outdated`,
/// `brew fetch` under a 200-column pseudo-terminal) and trimmed. Install and uninstall output is reconstructed from
/// the message strings in Homebrew's and zerobrew's sources.
enum Fixtures {
    // MARK: Homebrew PTY output

    /// Real `brew fetch --cask --force rectangle` bytes (frames thinned, long space runs shortened).
    /// Frames are redrawn with `ESC[K ESC[0G`, never with `\r`.
    static let brewRectangleDownloadPTY = "\u{1B}[34m==>\u{1B}[0m \u{1B}[1mFetching downloads for: rectangle\u{1B}[0m\r\n\u{1B}[?25l\u{1B}[?2026h\u{1B}[34m⠚\u{1B}[0m Cask rectangle (2.0.4)      Downloading  12.3KB/  5.0MB\u{1B}[K\u{1B}[0G\u{1B}[?2026l\u{1B}[?2026h\u{1B}[34m⠚\u{1B}[0m Cask rectangle (2.0.4) ####      Downloading 143.4KB/  5.0MB\u{1B}[K\u{1B}[0G\u{1B}[?2026l\u{1B}[?2026h\u{1B}[34m⠖\u{1B}[0m Cask rectangle (2.0.4) ###########################################################################################      Downloading   3.1MB/  5.0MB\u{1B}[K\u{1B}[0G\u{1B}[?2026l\u{1B}[?2026h\u{1B}[34m⠖\u{1B}[0m Cask rectangle (2.0.4) #####################################################################################################################################      Downloading   4.5MB/  5.0MB\u{1B}[K\u{1B}[0G\u{1B}[?2026l\u{1B}[?2026h\u{1B}[34m⠖\u{1B}[0m Cask rectangle (2.0.4) #####################################################################################################################################      Downloading   4.5MB/  5.0MB\u{1B}[K\u{1B}[0G\u{1B}[?2026l\u{1B}[?2026h\u{1B}[34m⠦\u{1B}[0m Cask rectangle (2.0.4) ################################################################################################################################################## Downloading   5.0MB/  5.0MB\u{1B}[K\u{1B}[0G\u{1B}[?2026l\u{1B}[?2026h\u{1B}[32m✔︎\u{1B}[0m Cask rectangle (2.0.4)      Verified      5.0MB/  5.0MB\r\n\u{1B}[K\u{1B}[?2026l\u{1B}[?2026l\u{1B}[?25h"

    /// What follows the download in `brew install --cask rectangle` (message strings from brew 7's cask installer).
    static let brewRectangleInstallTailPTY = "\u{1B}[34m==>\u{1B}[0m \u{1B}[1mInstalling Cask \u{1B}[32mrectangle\u{1B}[39m\u{1B}[0m\r\n\u{1B}[34m==>\u{1B}[0m \u{1B}[1mMoving App 'Rectangle.app' to '/Applications/Rectangle.app'\u{1B}[0m\r\n🍺  rectangle was successfully installed!\r\n"

    /// Real multi-line frames from `brew fetch --formula --deps wget`: inner lines end with `\r\n`,
    /// the frame ends with `ESC[1F` (cursor up to line start).
    static let brewOpensslMultiLinePTY = "\u{1B}[K\u{1B}[34m⠋\u{1B}[0m Bottle Manifest openssl@4 (4.1.0)\r\n\u{1B}[K\u{1B}[34m⠋\u{1B}[0m Bottle openssl@4 (4.1.0)\u{1B}[K\u{1B}[1F\u{1B}[?2026l\u{1B}[?2026h\u{1B}[34m⠙\u{1B}[0m Bottle Manifest openssl@4 (4.1.0)      Downloading   4.1KB/ 19.6KB\r\n\u{1B}[K\u{1B}[34m⠙\u{1B}[0m Bottle openssl@4 (4.1.0) ##      Downloading 512.0KB/ 11.5MB\u{1B}[K\u{1B}[1F\u{1B}[?2026l\u{1B}[?2026h\u{1B}[32m✔︎\u{1B}[0m Bottle Manifest openssl@4 (4.1.0)      Downloaded   19.6KB/ 19.6KB\r\n\u{1B}[K\u{1B}[34m⠚\u{1B}[0m Bottle openssl@4 (4.1.0) ##########      Downloading   5.8MB/ 11.5MB\u{1B}[K\u{1B}[0G\u{1B}[?2026l\u{1B}[?2026h\u{1B}[32m✔︎\u{1B}[0m Bottle openssl@4 (4.1.0)      Downloaded   11.5MB/ 11.5MB\r\n\u{1B}[K\u{1B}[?2026l\u{1B}[?25h"

    /// Real first frame of a fetch with a fresh API cache: Homebrew's own index download, which isn't package progress.
    static let brewAPIRefreshLines = [
        "==> Downloading Homebrew API data",
        "⠞ JSON API packages.arm64_golden_gate.jws.json      Downloading  16.1MB/-------",
        "✔︎ JSON API packages.arm64_golden_gate.jws.json      Downloaded   16.1MB/ 16.1MB",
    ]

    /// `brew upgrade --cask firefox` (reconstructed from brew 7 message strings).
    static let brewUpgradeLines = [
        "==> Upgrading 1 outdated package:",
        "firefox 137.0.2 -> 160.0",
        "==> Fetching downloads for: firefox",
        "⠙ Cask firefox (160.0)      Downloading  70.0MB/140.0MB",
        "✔︎ Cask firefox (160.0)      Verified    140.0MB/140.0MB",
        "==> Upgrading firefox",
        "==> Backing App 'Firefox.app' up to '/opt/homebrew/Caskroom/firefox/137.0.2/Firefox.app'",
        "==> Removing App '/Applications/Firefox.app'",
        "==> Moving App 'Firefox.app' to '/Applications/Firefox.app'",
        "==> Purging files for version 137.0.2 of Cask firefox",
        "🍺  firefox was successfully upgraded!",
    ]

    /// `brew uninstall --cask --zap firefox` (reconstructed from brew 7 message strings).
    static let brewZapLines = [
        "==> Uninstalling Cask firefox",
        "==> Quitting application 'org.mozilla.firefox'...",
        "==> Backing App 'Firefox.app' up to '/opt/homebrew/Caskroom/firefox/137.0.2/Firefox.app'",
        "==> Removing App '/Applications/Firefox.app'",
        "==> Purging files for version 137.0.2 of Cask firefox",
        "==> Zapping Cask firefox",
        "==> Trashing files:",
        "~/Library/Application Support/Firefox",
        "~/Library/Caches/Firefox",
    ]

    // MARK: zerobrew PTY output

    /// `zb install jq` in a terminal (heading/bullet strings and indicatif templates from zerobrew 0.4.2's source).
    static let zbInstallPTY = "==> Installing jq...\r\n==> Resolving dependencies (2 packages)...\r\n    • oniguruma 6.9.10\r\n    • jq 1.8.1\r\n==> Downloading and installing formulas...\r\n"
        + "    oniguruma        ━━━━━━━━━━━━╸━━━━━━━━━━━━   1.20 MiB/2.40 MiB      1s\n    jq               ━━━━╸━━━━━━━━━━━━━━━━━━━━ 100.00 KiB/860.00 KiB    2s"
        + "\u{1B}[1A\r\u{1B}[2K    oniguruma        ⠙ unpacking...\n\u{1B}[2K    jq               ━━━━━━━━━━━━━━━━━━━━━━━━╸ 860.00 KiB/860.00 KiB    0s"
        + "\u{1B}[1A\r\u{1B}[2K    oniguruma        ⠹ linking...\n\u{1B}[2K    jq               ⠸ unpacking..."
        + "\u{1B}[1A\r\u{1B}[2K    oniguruma        ✓ installed\n\u{1B}[2K    jq               ⠼ linking..."
        + "\u{1B}[1A\r\u{1B}[2K    oniguruma        ✓ installed\n\u{1B}[2K    jq               ✓ installed\r\n"
        + "\r\n==> Installed 2 packages in 1.84s\r\n"

    static let zbListEmpty = "No formulas installed.\n"
    static let zbList = "jq 1.8.1\noniguruma 6.9.10\ncask:1password-cli 2.30.3\n"

    /// `zb outdated --json` (serde_json pretty format).
    static let zbOutdatedJSON = """
    [
      {
        "name": "jq",
        "installed_versions": [
          "1.7.1"
        ],
        "current_version": "1.8.1"
      },
      {
        "name": "cask:1password-cli",
        "installed_versions": [
          "2.30.0"
        ],
        "current_version": "2.30.3"
      }
    ]
    """

    // MARK: Homebrew JSON

    /// Trimmed real `brew info --json=v2 --installed` (Homebrew 7.0.13).
    static let brewInfoInstalledJSON = """
    {
     "formulae": [
      {
       "name": "a52dec", "full_name": "a52dec", "tap": "homebrew/core",
       "desc": "Library for decoding ATSC A/52 streams (AKA 'AC-3')",
       "versions": {"stable": "0.8.0", "head": null, "bottle": true}, "revision": 0,
       "installed": [{"version": "0.8.0", "used_options": [], "built_as_bottle": true, "poured_from_bottle": true,
                      "time": 1747162378, "runtime_dependencies": [], "installed_on_request": false}],
       "linked_keg": "0.8.0", "pinned": false, "outdated": false
      },
      {
       "name": "axe", "full_name": "cameroncooke/axe/axe", "tap": "cameroncooke/axe",
       "desc": "CLI tool for interacting with iOS Simulators via accessibility and HID APIs",
       "versions": {"stable": "2.0.4", "head": null, "bottle": false}, "revision": 0,
       "installed": [{"version": "1.7.1", "used_options": [], "built_as_bottle": false, "poured_from_bottle": false,
                      "time": 1781883157, "runtime_dependencies": [], "installed_on_request": true}],
       "linked_keg": "1.7.1", "pinned": false, "outdated": true
      },
      {
       "name": "actionlint", "full_name": "actionlint", "tap": "homebrew/core",
       "desc": "Static checker for GitHub Actions workflow files",
       "versions": {"stable": "1.7.12", "head": "HEAD", "bottle": true}, "revision": 0,
       "installed": [{"version": "1.7.12", "used_options": [], "built_as_bottle": true, "poured_from_bottle": true,
                      "time": 1782353068,
                      "runtime_dependencies": [{"full_name": "gmp", "version": "6.3.0", "revision": 0, "bottle_rebuild": 0,
                                                "pkg_version": "6.3.0", "declared_directly": false}],
                      "installed_on_request": true}],
       "linked_keg": "1.7.12", "pinned": false, "outdated": false
      }
     ],
     "casks": [
      {
       "token": "firefox", "full_token": "firefox", "old_tokens": [], "tap": "homebrew/cask",
       "name": ["Mozilla Firefox"], "desc": "Web browser", "homepage": "https://www.mozilla.org/firefox/",
       "version": "160.0", "installed": "137.0.2", "installed_time": 1745264730, "outdated": false, "auto_updates": true,
       "artifacts": [{"uninstall": [{"quit": "org.mozilla.firefox"}]},
                     {"app": ["Firefox.app"], "target": "/Applications/Firefox.app"}],
       "pinned": false
      },
      {
       "token": "sikarugir", "full_token": "sikarugir-app/sikarugir/sikarugir", "old_tokens": [],
       "tap": "sikarugir-app/sikarugir", "name": [], "desc": null, "homepage": null,
       "version": "1.0", "installed": "1.0", "installed_time": 1761579798, "outdated": false, "auto_updates": null,
       "artifacts": [{"app": ["Creator.app", {"target": "Sikarugir Creator.app"}],
                      "target": "/Applications/Sikarugir Creator.app"}],
       "pinned": false
      },
      {
       "token": "codex", "full_token": "codex", "old_tokens": [], "tap": "homebrew/cask",
       "name": ["Codex"], "desc": "OpenAI's coding agent that runs in your terminal",
       "homepage": "https://github.com/openai/codex",
       "version": "0.169.0", "installed": "0.165.0", "installed_time": 1788853769, "outdated": true, "auto_updates": null,
       "artifacts": [{"binary": ["bin/codex"], "target": "/opt/homebrew/bin/codex"}],
       "pinned": false
      },
      {
       "token": "chatgpt", "full_token": "chatgpt", "old_tokens": [], "tap": "homebrew/cask",
       "name": ["ChatGPT"], "desc": "OpenAI's official ChatGPT desktop app", "homepage": "https://chatgpt.com/",
       "version": "26.1111.21308", "installed": "1.2024.346,1734386520", "installed_time": 1734786003,
       "outdated": false, "auto_updates": true,
       "artifacts": [{"uninstall": [{"quit": "com.openai.codex"}]},
                     {"app": ["ChatGPT.app"], "target": "/Applications/ChatGPT.app"}],
       "pinned": false
      }
     ]
    }
    """

    /// Trimmed real `brew outdated --json=v2 --greedy`. The `boost` entry is marked pinned for the test.
    static let brewOutdatedGreedyJSON = """
    {
     "formulae": [
      {"name": "ada-url", "installed_versions": ["4.0.0"], "current_version": "4.0.0_1", "pinned": false, "pinned_version": null},
      {"name": "cameroncooke/axe/axe", "installed_versions": ["1.7.1"], "current_version": "2.0.4", "pinned": false, "pinned_version": null},
      {"name": "boost", "installed_versions": ["1.92.0"], "current_version": "1.92.0_1", "pinned": true, "pinned_version": "1.92.0"}
     ],
     "casks": [
      {"name": "applite", "installed_versions": ["1.3.1"], "current_version": "1.4.2", "pinned": false, "pinned_version": null},
      {"name": "chatgpt", "installed_versions": ["1.2024.346,1734386520"], "current_version": "26.1111.21308", "pinned": false, "pinned_version": null},
      {"name": "discord", "installed_versions": ["0.0.334"], "current_version": "0.0.422", "pinned": false, "pinned_version": null},
      {"name": "firefox", "installed_versions": ["137.0.2"], "current_version": "160.0", "pinned": false, "pinned_version": null},
      {"name": "steam", "installed_versions": ["4.0"], "current_version": "6.1,1787598634,984652b88a9737e3f4e77c656d9ffa67d5042c2c", "pinned": false, "pinned_version": null}
     ]
    }
    """
}
