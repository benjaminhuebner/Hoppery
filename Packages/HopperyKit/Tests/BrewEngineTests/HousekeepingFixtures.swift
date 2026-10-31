//
//  HousekeepingFixtures.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 31.10.26.
//

import Foundation

/// Housekeeping fixtures. Captured from Homebrew 7.0.14 with read-only commands (`brew cleanup --dry-run`,
/// `brew doctor --json`), the home folder written as /Users/me and lists trimmed. Output that only a real cleanup or
/// removal prints is reconstructed from the message strings in Homebrew's source.
enum HousekeepingFixtures {
    /// `brew cleanup --dry-run` (real).
    static let cleanupDryRun = """
        Would remove: /Users/me/Library/Caches/Homebrew/portable-ruby-4.0.9.arm64_big_sur.bottle.tar.gz (12.7MB)
        Would remove: /Users/me/Library/Caches/Homebrew/Cask/deepseek-harness--0.2.2-rc.3.zip (362.8MB)
        Would remove: /Users/me/Library/Caches/Homebrew/Cask/postman--12.36.4 (210.1MB)
        Would remove: /Users/me/Library/Caches/Homebrew/bootsnap/7ec648e90b42df54aec63cc2646340a0d017b16f3fbe4965e82263be1c6a2145 (1,141 files, 11.7MB)
        Would remove: /Users/me/Library/Logs/Homebrew/python@3.13 (64B)
        Would remove: /Users/me/Library/Logs/Homebrew/openssl@3 (64B)
        Would remove: /opt/homebrew/Library/Homebrew/vendor/portable-ruby/4.0.7_1 (1,707 files, 34.6MB)
        Would remove: /opt/homebrew/Library/Homebrew/vendor/portable-ruby/4.0.9 (1,707 files, 34.6MB)
        ==> This operation would free approximately 666.6MB of disk space.

        """

    /// `brew cleanup` (reconstructed).
    static let cleanup = """
        Removing: /Users/me/Library/Caches/Homebrew/Cask/postman--12.36.4... (210.1MB)
        Removing: /opt/homebrew/Cellar/node/24.1.0... (2,465 files, 79.8MB)
        Removing: /Users/me/Library/Logs/Homebrew/openssl@3... (64B)
        ==> This operation has freed approximately 1.2GB of disk space.

        """

    /// `brew autoremove --dry-run` with something to remove (reconstructed).
    static let autoremoveDryRun = """
        ==> Would autoremove 3 unneeded formulae:
        lame
        user/tools/libthing
        x264

        """

    /// `brew uninstall --formula lame x264` (reconstructed).
    static let uninstallFormulae = "Uninstalling /opt/homebrew/Cellar/lame/3.100... (28 files, 2.2MB)\r\nUninstalling /opt/homebrew/Cellar/x264/r3222... (11 files, 4.4MB)\r\n"

    /// `brew info --json=v2 --formula ffmpeg`, trimmed to what the dependency closure reads.
    static let ffmpegInfo = """
        {"formulae": [{"name": "ffmpeg", "full_name": "ffmpeg", "installed": [{"version": "8.0", "installed_on_request": true,
          "runtime_dependencies": [{"full_name": "lame", "version": "3.100"}, {"full_name": "x264", "version": "r3222"},
                                   {"full_name": "openssl@3", "version": "3.6.0"}]}]}], "casks": []}
        """

    /// A cask that needs a formula (`depends_on formula:`), and that formula's info.
    static let caskWithFormulaInfo = """
        {"formulae": [], "casks": [{"token": "gqrx", "depends_on": {"formula": ["libusb"], "macos": {">=": ["14"]}}}]}
        """
    static let libusbInfo = """
        {"formulae": [{"name": "libusb", "installed": [{"version": "1.0.29", "runtime_dependencies": []}]}], "casks": []}
        """
    static let caskWithoutFormulaInfo = """
        {"formulae": [], "casks": [{"token": "firefox", "depends_on": {"macos": {">=": ["12"]}}}]}
        """

    /// `brew doctor --json` (real, lists trimmed). Exit status 1.
    static let doctor = """
        {
          "tier": 1,
          "findings": [
            {
              "text": "Some installed casks are deprecated or disabled.",
              "tier": 1,
              "affects": [
                "ultimate-vocal-remover"
              ],
              "links": [],
              "remediation": {
                "commands": [],
                "text": "You should find replacements for the following casks:\\n\\n  ultimate-vocal-remover\\n"
              }
            },
            {
              "text": "Some installed formulae are deprecated or disabled.",
              "tier": 1,
              "affects": [
                "python-tk@3.10",
                "python@3.10"
              ],
              "links": [],
              "remediation": {
                "commands": [],
                "text": "You should find replacements for the following formulae:\\n\\n  python-tk@3.10\\n  python@3.10\\n"
              }
            },
            {
              "text": "Root certificates in /etc/ssl/cert.pem can trust compromised CAs.\\nCommand-line tools using this file may accept forged TLS certificates:\\n  AAA Certificate Services\\n  emSign ECC Root CA - G3\\n",
              "tier": 1,
              "affects": [],
              "links": [
                "https://support.apple.com/en-us/149555"
              ],
              "remediation": {
                "commands": [],
                "text": "Run this script to create a backup and remove these roots:\\n  sudo /opt/homebrew/Library/Homebrew/vendor/portable-ruby/4.0.9_1/bin/ruby --disable=gems,rubyopt /opt/homebrew/Library/Homebrew/utils/emudhra_certificates.rb\\n"
              }
            },
            {
              "text": "The following taps are not trusted:\\n  example/tap\\n\\nHomebrew is currently ignoring formulae, casks and commands\\nfrom these taps because tap trust is required.",
              "tier": 1,
              "affects": [],
              "links": [
                "https://docs.brew.sh/Tap-Trust"
              ],
              "remediation": {
                "commands": [],
                "text": "Trust whole taps with:\\n  brew trust example/tap\\n"
              }
            }
          ]
        }

        """

    /// A report as `brew doctor --json` writes it, for findings the captured report doesn't have (texts and commands
    /// from Homebrew's diagnostic checks).
    static func doctor(_ findings: [(text: String, commands: [String])]) -> String {
        let encoded = findings.map { finding in
            let commands = finding.commands.map { "\"\(escape($0))\"" }.joined(separator: ", ")
            return """
                {"text": "\(escape(finding.text))", "tier": 1, "affects": [], "links": [],
                 "remediation": {"commands": [\(commands)], "text": ""}}
                """
        }
        return "{\"tier\": 1, \"findings\": [\(encoded.joined(separator: ", "))]}"
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
    }

    static let brokenSymlinks = (text: "Broken symlinks were found:\n  /opt/homebrew/bin/oldtool\n", commands: ["brew cleanup"])
    static let unlinkedKegs = (text: "You have unlinked kegs in your Cellar.\nLeaving kegs unlinked can lead to build-trouble and cause formulae that depend on\nthose kegs to fail to run properly once built.\n", commands: ["brew link node"])
    static let notWritable = (text: "The following directories are not writable by your user:\n  /opt/homebrew/share/man\n  /opt/homebrew/share/zsh\n",
                              commands: ["sudo chown -R me /opt/homebrew/share/man /opt/homebrew/share/zsh",
                                         "chmod u+w /opt/homebrew/share/man /opt/homebrew/share/zsh"])
    static let missingDependencies = (text: "Some installed formulae or casks are missing dependencies:\n  ffmpeg: lame, x264\n",
                                      commands: ["brew install --as-dependency lame x264"])
}
