//
//  FileManager+Probing.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 27.08.26.
//

import Foundation

extension FileManager {
    /// `preferred` when it is an executable file, else the first of `candidates` that is.
    func firstExecutable(preferring preferred: String?, in candidates: [String]) -> String? {
        if let preferred, isExecutableFile(atPath: preferred) { return preferred }
        return candidates.first { isExecutableFile(atPath: $0) }
    }

    func modificationDate(atPath path: String) -> Date? {
        (try? attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }

    func isDirectory(atPath path: String) -> Bool {
        var isDir: ObjCBool = false
        return fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }

    /// Visible subdirectory names (no dot-entries, no symlinks such as renamed-cask aliases), unsorted.
    func subdirectoryNames(atPath path: String) -> [String] {
        ((try? contentsOfDirectory(atPath: path)) ?? []).filter { name in
            guard !name.hasPrefix(".") else { return false }
            let full = (path as NSString).appendingPathComponent(name)
            return (try? attributesOfItem(atPath: full))?[.type] as? FileAttributeType == .typeDirectory
        }
    }
}
