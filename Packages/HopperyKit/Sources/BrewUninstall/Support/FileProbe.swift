//
//  FileProbe.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 22.09.26.
//

import BrewCore
import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Maps file system errors to messages a user can act on.
enum FileErrors {
    private static func posixCode(of error: Error) -> Int32? {
        let ns = error as NSError
        if ns.domain == NSPOSIXErrorDomain { return Int32(ns.code) }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError, underlying.domain == NSPOSIXErrorDomain {
            return Int32(underlying.code)
        }
        return nil
    }

    /// Plain permission problem (not writable by this user): worth retrying with administrator rights.
    static func isPermissionDenied(_ error: Error) -> Bool {
        if posixCode(of: error) == EACCES { return true }
        let ns = error as NSError
        return ns.domain == NSCocoaErrorDomain && ns.code == CocoaError.fileWriteNoPermission.rawValue
            && posixCode(of: error) != EPERM
    }

    /// `EPERM` on an app bundle usually means macOS' App Management protection blocked the change.
    static func isOperationNotPermitted(_ error: Error) -> Bool {
        posixCode(of: error) == EPERM
    }

    /// What to do when macOS blocked a change (`EPERM`), said once per failure line.
    static let appManagementStep = String(localized: "Allow Hoppery in System Settings → Privacy & Security → App Management, then try again.", bundle: #bundle)

    /// What to do when macOS kept Hoppery out of another app's data.
    static let appDataStep = String(localized: "Allow it in Hoppery’s Settings → Permissions → Remove app data, then try again.", bundle: #bundle)

    /// Why `path` couldn't be moved to the Trash, by its name only (no folder path in the failure line). macOS's own
    /// text ("“x” couldn’t be moved to the Trash because …") would say the same sentence again; the caller writes it
    /// to the output instead (`TrashMover.trashAsUser`).
    static func describe(_ error: Error, trashing path: String) -> BrewError {
        let name = (path as NSString).lastPathComponent
        if TrashMover.isManagedContainer(URL(fileURLWithPath: path)) {
            // Another app's data (its container): macOS decides by "data from other apps", not by App Management.
            return .unsupported(String(localized: "Couldn’t move the data in “\(name)” to the Trash because macOS blocked it. \(appDataStep)", bundle: #bundle))
        }
        if isOperationNotPermitted(error) {
            return .unsupported(String(localized: "Couldn’t move “\(name)” to the Trash because macOS blocked it. \(appManagementStep)", bundle: #bundle))
        }
        return .unsupported(String(localized: "Couldn’t move “\(name)” to the Trash. Try again, or drag it to the Trash in Finder.", bundle: #bundle))
    }
}

/// Small file system helpers that never follow a final symlink.
enum FileProbe {
    /// `lstat`-based existence check: true for broken symlinks too.
    static func exists(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }

    static func isSymbolicLink(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFLNK
    }

    /// `realpath(3)`: resolves every symlink. Nil when the path doesn't exist.
    static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
