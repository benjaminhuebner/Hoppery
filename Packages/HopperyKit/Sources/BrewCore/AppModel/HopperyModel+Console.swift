//
//  HopperyModel+Console.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 02.11.26.
//

import Foundation

// MARK: - Console input

/// Commands typed into the console (expert mode). One runs at a time; its command line, output and exit status go to
/// the console like everything else Hoppery runs. A command that may have changed what's installed makes Hoppery
/// read its lists again afterwards, so the store and My Apps follow.
extension HopperyModel {
    /// Runs a typed line ("brew info firefox"). A line Hoppery won't run is answered in the console.
    public func runConsoleCommand(_ line: String) {
        guard consoleCommand == nil else { return }
        let command: ConsoleCommand
        switch ConsoleCommand.parse(line) {
        case .success(let parsed):
            command = parsed
        case .failure(.empty):
            return
        case .failure(let error):
            CommandJournal.note("$ \(line.trimmingCharacters(in: .whitespaces))")
            CommandJournal.note(error.message)
            return
        }
        guard let backend = services.backends[command.manager], managerStatus[command.manager]?.isInstalled == true else {
            CommandJournal.note("$ \(command.displayString)")
            let manager = command.manager.displayName
            CommandJournal.note(String(localized: "\(manager) isn’t installed on this Mac.", bundle: #bundle,
                                       comment: "%@ is Homebrew or zerobrew."))
            return
        }
        consoleCommand = command
        consoleTask = Task { [weak self] in
            var ran = false
            do {
                _ = try await backend.runConsoleCommand(command.arguments) { line in
                    CommandJournal.output(line.text, isError: line.stream == .stderr)
                }
                ran = true
            } catch is CancellationError {
                // The console already says "cancelled" for the command.
                ran = true
            } catch let error as BrewError {
                switch error {
                case .launchFailed, .timedOut:
                    // The command line and how it ended are in the console already.
                    ran = true
                default:
                    // Refused before it started (safe mode, a missing program): the typed line and why.
                    CommandJournal.note("$ \(command.displayString)")
                }
                // The console is expert mode's: the technical text, with the command and the reason.
                CommandJournal.note(error.technicalDescription)
            } catch {
                CommandJournal.note("$ \(command.displayString)")
                CommandJournal.note(error.brewMessage)
            }
            guard let self else { return }
            self.consoleCommand = nil
            self.consoleTask = nil
            if ran, command.mayChangeInstalled {
                // `brew tap`, `brew untap`, an install that taps on the way: read the sources now, not only once
                // `tapCatalogMaxAge` has passed.
                if command.manager == .homebrew { await self.refreshTaps() }
                await self.refreshInstalled()
                await self.checkForUpdates(userInitiated: false)
            }
        }
    }

    /// Stops the typed command that runs (SIGTERM, then SIGKILL).
    public func stopConsoleCommand() {
        consoleTask?.cancel()
    }
}
