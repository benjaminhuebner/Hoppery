//
//  ZerobrewDatabase.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 02.10.26.
//

import Foundation
import SQLite3

/// Read-only access to zerobrew's database (`installed_kegs.installed_at`).
enum ZerobrewDatabase {
    static func installedDates(databasePath: String) -> [String: Date] {
        guard FileManager.default.fileExists(atPath: databasePath) else { return [:] }
        var db: OpaquePointer?
        guard sqlite3_open_v2(databasePath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return [:]
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 500)

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT name, installed_at FROM installed_kegs", -1, &statement, nil) == SQLITE_OK else {
            return [:]
        }
        defer { sqlite3_finalize(statement) }

        var dates: [String: Date] = [:]
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let text = sqlite3_column_text(statement, 0) else { continue }
            let seconds = sqlite3_column_int64(statement, 1)
            guard seconds > 0 else { continue }
            dates[String(cString: text)] = Date(timeIntervalSince1970: TimeInterval(seconds))
        }
        return dates
    }
}
