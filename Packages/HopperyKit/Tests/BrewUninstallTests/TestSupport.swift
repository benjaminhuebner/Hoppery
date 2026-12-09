//
//  TestSupport.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 27.09.26.
//

import BrewCore
import Foundation
@testable import BrewUninstall

/// A fake home and /Library inside a temporary directory, removed on deinit.
final class Sandbox: Sendable {
    let root: URL
    let home: URL
    let systemLibrary: URL
    let validator: UninstallPathValidator

    init(_ name: String = #function) throws {
        let root = try Fixtures.temporaryDirectory(name)
        let home = root.appending(path: "home", directoryHint: .isDirectory)
        let systemLibrary = root.appending(path: "Library", directoryHint: .isDirectory)
        self.root = root
        self.home = home
        self.systemLibrary = systemLibrary
        validator = UninstallPathValidator(homeDirectory: home, systemLibrary: systemLibrary)
        // Created once initialized, so the folder is removed when one of these fails.
        let fm = FileManager.default
        for folder in UninstallLocations.userLibraryFolders + ["Preferences/ByHost"] {
            try fm.createDirectory(at: home.appending(path: "Library/\(folder)"), withIntermediateDirectories: true)
        }
        for folder in UninstallLocations.systemLibraryFolders {
            try fm.createDirectory(at: systemLibrary.appending(path: folder), withIntermediateDirectories: true)
        }
        try fm.createDirectory(at: home.appending(path: "Documents"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appending(path: "outside"), withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    @discardableResult
    func file(_ relative: String, in base: URL? = nil, contents: String = "x") throws -> URL {
        let url = (base ?? home).appending(path: relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
        return url
    }

    @discardableResult
    func folder(_ relative: String, in base: URL? = nil) throws -> URL {
        let url = (base ?? home).appending(path: relative, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

enum Fixtures {
    static func temporaryDirectory(_ name: String = #function) throws -> URL {
        let safe = name.filter { $0.isLetter || $0.isNumber }
        let url = FileManager.default.temporaryDirectory
            .appending(path: "BrewUninstallTests-\(safe)-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func realPath(_ url: URL) -> String {
        FileProbe.realPath(url.path) ?? url.path
    }
}
