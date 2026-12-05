//
//  DeveloperTools.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 27.10.26.
//

import BrewCore
import Foundation

/// Apple's command line tools, which Homebrew needs and `Homebrew.pkg` doesn't install. Checked without anything that
/// could bring up macOS's "requires the command line developer tools" dialog; installed like `install.sh` does,
/// through Software Update as root.
enum DeveloperTools {
    /// Whether developer tools are selected and there: `xcode-select --print-path` answers without the dialog (unlike
    /// `xcrun` or `git`), and the folder it names exists.
    static func areInstalled(executor: any CommandExecuting) async -> Bool {
        let command = ShellCommand(executable: "/usr/bin/xcode-select", arguments: ["--print-path"])
        guard let result = try? await executor.run(command, timeout: .seconds(30)), result.succeeded else { return false }
        let folder = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return !folder.isEmpty && FileManager.default.isDirectory(atPath: folder)
    }

    /// The line `rootInstallScript` prints when Software Update doesn't list the command line tools.
    static let notListedLine = "Couldn’t find Apple’s command line tools in Software Update. Try again later."

    /// Homebrew's `install.sh` way: the placeholder file makes Software Update list the command line tools, the newest
    /// label is installed and selected. Runs as root.
    static let rootInstallScript = [
        "placeholder=/tmp/.com.apple.dt.CommandLineTools.installondemand.in-progress",
        "/usr/bin/touch \"$placeholder\"",
        "label=$(/usr/sbin/softwareupdate -l 2>/dev/null | /usr/bin/grep -B 1 -E 'Command Line Tools' | /usr/bin/awk -F'*' '/^ *\\*/ {print $2}' | /usr/bin/sed -e 's/^ *Label: //' -e 's/^ *//' | /usr/bin/sort -V | /usr/bin/tail -n1)",
        "if [ -n \"$label\" ]; then",
        "  echo \"Installing $label\"",
        "  /usr/sbin/softwareupdate -i \"$label\"; status=$?",
        "  [ $status -eq 0 ] && /usr/bin/xcode-select --switch /Library/Developer/CommandLineTools",
        "else",
        "  echo '\(notListedLine)' >&2; status=69",
        "fi",
        "/bin/rm -f \"$placeholder\"",
        "exit $status",
    ].joined(separator: "\n")
}

extension HomebrewBackend {
    /// Installs Apple's command line tools through Software Update, as root (`administrator`). Takes a few minutes.
    func installDeveloperTools(reporter: OperationReporter) async throws {
        reporter.phase(String(localized: "Installing Apple’s command line tools", bundle: #bundle))
        reporter.info(String(localized: "Homebrew needs Apple’s command line tools. Software Update downloads them, which takes a few minutes.", bundle: #bundle))
        do {
            try await administrator.run(DeveloperTools.rootInstallScript,
                                        String(localized: "Hoppery wants to install Apple’s command line tools for Homebrew.",
                                               bundle: #bundle),
                                        reporter)
        } catch BrewError.commandFailed(let command, let exitCode, let message, let detail)
                    where message == DeveloperTools.notListedLine {
            // The root script's own line is English; the user reads it in Hoppery's language.
            throw BrewError.commandFailed(
                command: command, exitCode: exitCode,
                message: String(localized: "Couldn’t find Apple’s command line tools in Software Update. Try again later.", bundle: #bundle),
                detail: detail)
        }
        guard await DeveloperTools.areInstalled(executor: executor) else {
            throw BrewError.commandFailed(command: "softwareupdate", exitCode: 0,
                                          message: String(localized: "Couldn’t install Apple’s command line tools. Try again later.",
                                                          bundle: #bundle))
        }
        reporter.info(String(localized: "Apple’s command line tools are installed.", bundle: #bundle))
    }
}
