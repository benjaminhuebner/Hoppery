//
//  TrashMover.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 23.09.26.
//

import BrewCore
import Foundation

/// Moves files to the Trash: user-owned items with `FileManager.trashItem`, everything that needs
/// administrator rights with shell lines meant for a single `AdminRunner` prompt.
struct TrashMover: Sendable {
    let homeDirectory: URL

    init(homeDirectory: URL = ShellEnvironment.homeDirectory) {
        self.homeDirectory = homeDirectory
    }

    struct UserOutcome: Sendable {
        var trashed: [URL] = []
        /// Items the user may not move (permission denied); retry them with administrator rights.
        var needsAdmin: [URL] = []
        /// One failure line per item that couldn't be moved (`FileErrors.describe`).
        var failures: [String] = []
        /// macOS blocked at least one of them (`EPERM`, App Management).
        var blockedByMacOS = false
    }

    /// Trashes items as the current user. Symlinks are removed as links and never followed.
    func trashAsUser(_ urls: [URL], reporter: OperationReporter) -> UserOutcome {
        var outcome = UserOutcome()
        let fm = FileManager.default
        for url in urls {
            let path = url.path
            guard FileProbe.exists(path) else { continue }
            do {
                if FileProbe.isSymbolicLink(path) {
                    // A link carries no data; removing it can never touch its target.
                    try fm.removeItem(atPath: path)
                    reporter.info("Removed link \(path)")
                } else if Self.isManagedContainer(url) {
                    try trashContents(ofContainer: url)
                    reporter.info("Moved to the Trash: what was in \(path)")
                } else {
                    try fm.trashItem(at: url, resultingItemURL: nil)
                    reporter.info("Moved to the Trash: \(path)")
                }
                outcome.trashed.append(url)
            } catch where FileErrors.isPermissionDenied(error) && !Self.isManagedContainer(url) {
                outcome.needsAdmin.append(url)
            } catch {
                // macOS's own reason, with the path, for the output and the console; the failure line names the item.
                reporter.output("\(path): \(error.localizedDescription)", stream: .stderr)
                outcome.failures.append(FileErrors.describe(error, trashing: path).brewMessage)
                // A container is kept by "data from other apps", which its own failure line names.
                if FileErrors.isOperationNotPermitted(error), !Self.isManagedContainer(url) { outcome.blockedByMacOS = true }
            }
        }
        return outcome
    }

    // MARK: Containers

    /// The file macOS's container manager keeps in every container it manages (`~/Library/Containers/<id>`, also the
    /// group containers).
    static let containerMetadataName = ".com.apple.containermanagerd.metadata.plist"

    /// Whether `url` is a container macOS manages: a folder with the container manager's file in it.
    static func isManagedContainer(_ url: URL) -> Bool {
        FileProbe.exists(url.appending(path: containerMetadataName).path)
    }

    /// Whether a container holds nothing but the container manager's file: what is left once its contents went to
    /// the Trash (`trashContents(ofContainer:)`). Nil when it can't be read.
    static func isEmptiedContainer(_ url: URL) -> Bool? {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: url.path) else { return nil }
        return entries.allSatisfy { $0 == containerMetadataName }
    }

    /// Moves what is in a container to the Trash, into a folder with the container's name, and leaves the container
    /// itself with the container manager's file.
    ///
    /// macOS never lets another app move a container itself, short of Full Disk Access and not even as root
    /// (`trashItem` fails and leaves an empty folder of that name in the Trash); what is in it can be moved once
    /// "data from other apps" is allowed.
    ///
    /// Each child is moved as it is (a rename on the same volume): the links a container has to the user's
    /// Desktop, Documents and Downloads are moved as links and never followed.
    func trashContents(ofContainer container: URL) throws {
        let fm = FileManager.default
        let children = try fm.contentsOfDirectory(atPath: container.path).filter { $0 != Self.containerMetadataName }
        guard !children.isEmpty else { return }
        let plainTrash = homeDirectory.appending(path: ".Trash", directoryHint: .isDirectory)
        let trash = URL(fileURLWithPath: FileProbe.realPath(plainTrash.path) ?? plainTrash.path, isDirectory: true)
        // "com.example.app", then "com.example.app 2" as Finder would name it: a container's name is a bundle
        // identifier, whose last part is no file extension to keep at the end.
        var name = container.lastPathComponent
        var counter = 2
        while FileProbe.exists(trash.appending(path: name).path) {
            name = "\(container.lastPathComponent) \(counter)"
            counter += 1
        }
        let folder = trash.appending(path: name, directoryHint: .isDirectory)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for child in children {
            try fm.moveItem(at: container.appending(path: child), to: folder.appending(path: child))
        }
    }

    /// Shell lines that move `urls` into the user's Trash as root.
    ///
    /// Items keep their owner, as when Finder trashes system files: Finder asks for authentication when the Trash is
    /// emptied. Handing them back with a root `chown -R` would not be safe, because anything running as the user can
    /// swap the item in the user-writable Trash for a link to a root-owned file between the move and the chown.
    ///
    /// The names are chosen now, and the script may run only after a password dialog that stays open for a while, in
    /// folders the user can write to. So the script checks again, right before each move, and refuses with a message
    /// when anything changed: the item's folder must still be the same real folder (no symlink put in its place), the
    /// Trash must still be the real Trash folder and not a link, and nothing may be at the destination. `mv -h -n`
    /// then neither follows a link at the destination nor replaces anything there.
    /// Each line records failure in `$status` instead of aborting, so one stubborn item doesn't block the rest.
    private func adminScriptLines(for urls: [URL]) -> [String] {
        guard !urls.isEmpty else { return [] }
        let plainTrash = homeDirectory.appending(path: ".Trash", directoryHint: .isDirectory).path
        let trash = FileProbe.realPath(plainTrash) ?? plainTrash
        var reserved = Set<String>()
        let moves = urls.map { url in
            let folder = url.deletingLastPathComponent()
            let realFolder = FileProbe.realPath(folder.path) ?? folder.path
            let item = (realFolder == "/" ? "" : realFolder) + "/" + url.lastPathComponent
            let destination = trash + "/" + uniqueTrashName(for: url.lastPathComponent, in: trash, reserved: &reserved)
            let arguments = [item, realFolder, destination].map(ShellCommand.quote).joined(separator: " ")
            return "hoppery_trash \(arguments) || status=1"
        }
        return [Self.trashFunction(trash: trash)] + moves
    }

    /// `hoppery_trash <item> <its real folder> <destination>`: moves one item into `trash` after the checks above.
    /// Missing items are skipped.
    private static func trashFunction(trash: String) -> String {
        let t = ShellCommand.quote(trash)
        return """
        hoppery_trash() {
          [ -e "$1" ] || [ -L "$1" ] || return 0
          if [ "$(cd -P -- "$2" 2>/dev/null && pwd -P)" != "$2" ]; then
            printf 'Couldn’t move “%s” to the Trash because it changed after Hoppery checked it. Try again.\\n' "${1##*/}" >&2; return 1
          fi
          if [ -L \(t) ] || [ "$(cd -P -- \(t) 2>/dev/null && pwd -P)" != \(t) ]; then
            printf 'Couldn’t move “%s” to the Trash because the Trash folder changed after Hoppery checked it. Try again.\\n' "${1##*/}" >&2; return 1
          fi
          if [ -e "$3" ] || [ -L "$3" ]; then
            printf 'Couldn’t move “%s” to the Trash because something with its name is already there. Try again.\\n' "${1##*/}" >&2; return 1
          fi
          /bin/mv -h -n -- "$1" "$3" && [ ! -e "$1" ] && [ ! -L "$1" ]
        }
        """
    }

    /// Trashes user items directly and everything else in one administrator prompt.
    func trash(userItems: [URL], adminItems: [URL], prompt: String, reporter: OperationReporter) async throws {
        try Task.checkCancellation()
        var outcome = trashAsUser(userItems, reporter: reporter)
        var adminFailure: String?
        let privileged = adminItems.filter { FileProbe.exists($0.path) } + outcome.needsAdmin
        if !privileged.isEmpty {
            let lines = adminScript(for: privileged)
            try Task.checkCancellation()
            do {
                try await AdminRunner.run(lines.joined(separator: "\n"), prompt: prompt, reporter: reporter)
            } catch {
                if error.isCancellation { throw error }
                adminFailure = error.brewMessage
            }
            for url in privileged where !FileProbe.exists(url.path) {
                reporter.info("Moved to the Trash: \(url.path)")
            }
            for url in privileged where FileProbe.exists(url.path) {
                // The root script's own line names the item and says why (`trashFunction`); a refused password or
                // anything else says it for all of them.
                let own = adminFailure.flatMap { $0.hasPrefix("Couldn’t move “") ? $0 : nil }
                outcome.failures.append(own ?? "Couldn’t move “\(url.lastPathComponent)” to the Trash. Try again.")
            }
        }
        if let message = Self.failureMessage(outcome, adminFailure: adminFailure) {
            throw BrewError.unsupported(message)
        }
    }

    /// One failure line for everything that stayed: an item's own line when only one did, otherwise one summary
    /// ("Couldn’t move 5 items to the Trash.") with the next step once. Nil when nothing failed.
    static func failureMessage(_ outcome: UserOutcome, adminFailure: String?) -> String? {
        let nextStep = outcome.blockedByMacOS ? FileErrors.appManagementStep
            : adminFailure == AdminRunner.passwordNotAccepted ? AdminRunner.passwordNotAccepted : "Try again."
        switch outcome.failures.count {
        case 0:
            return adminFailure
        case 1:
            // A refused password is the reason, not the item.
            return adminFailure == AdminRunner.passwordNotAccepted ? adminFailure : outcome.failures[0]
        default:
            return "Couldn’t move \(outcome.failures.count) items to the Trash. \(nextStep)"
        }
    }

    /// The whole script `trash(userItems:adminItems:prompt:reporter:)` runs as root.
    func adminScript(for urls: [URL]) -> [String] {
        ["status=0"] + adminScriptLines(for: urls) + ["exit $status"]
    }

    /// "Name.plist", or "Name 14.32.07.plist" (plus a counter) when the Trash already has one.
    private func uniqueTrashName(for name: String, in trash: String, reserved: inout Set<String>) -> String {
        func taken(_ candidate: String) -> Bool {
            reserved.contains(candidate.lowercased()) || FileProbe.exists(trash + "/" + candidate)
        }
        var candidate = name
        if taken(candidate) {
            let ext = (name as NSString).pathExtension
            let base = ext.isEmpty ? name : (name as NSString).deletingPathExtension
            let stamp = Date().formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
                .replacingOccurrences(of: ":", with: ".")
            var counter = 1
            repeat {
                let suffix = counter == 1 ? " \(stamp)" : " \(stamp) \(counter)"
                candidate = base + suffix + (ext.isEmpty ? "" : ".\(ext)")
                counter += 1
            } while taken(candidate)
        }
        reserved.insert(candidate.lowercased())
        return candidate
    }
}
