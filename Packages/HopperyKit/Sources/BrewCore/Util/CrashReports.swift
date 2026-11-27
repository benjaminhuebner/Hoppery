//
//  CrashReports.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 27.11.26.
//

import Foundation

/// A crash of Hoppery or HopperyAgent, read from the `.ips` report macOS wrote: when, which version, how it ended
/// and the first frames of the crashed thread. Nothing leaves the Mac unless the user copies it with Help → Copy
/// Support Information.
public struct CrashReport: Sendable, Equatable {
    /// "Hoppery" or "HopperyAgent".
    public let process: String
    public let date: Date
    public let version: String?
    /// "EXC_BREAKPOINT (SIGTRAP), thread 0 (com.apple.main-thread)".
    public let summary: String
    /// The crashed thread's first frames: the symbol where macOS had one, else image + offset.
    public let frames: [String]
}

public enum CrashReports {
    /// The programs of Hoppery whose crashes count.
    static let processes: Set<String> = ["Hoppery", "HopperyAgent"]

    public static var folder: URL {
        ShellEnvironment.homeDirectory.appending(path: "Library/Logs/DiagnosticReports", directoryHint: .isDirectory)
    }

    /// Crashes of Hoppery's programs after `since`, newest first.
    public static func recent(in folder: URL = folder, since: Date) -> [CrashReport] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names
            .filter { name in
                name.hasSuffix(".ips") && processes.contains { name.hasPrefix($0 + "-") }
            }
            .compactMap { name -> CrashReport? in
                let url = folder.appending(path: name)
                // Old reports are skipped without reading them (the folder keeps every app's reports).
                if let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
                   modified <= since { return nil }
                guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
                return parse(data)
            }
            .filter { $0.date > since }
            .sorted { $0.date > $1.date }
    }

    /// Reads a `.ips` crash report: one line of JSON metadata, then the report as JSON. Hangs and other report types
    /// (`bug_type` other than 309) are left out.
    static func parse(_ data: Data) -> CrashReport? {
        guard let newline = data.firstIndex(of: UInt8(ascii: "\n")),
              let header = try? JSONSerialization.jsonObject(with: data[..<newline]) as? [String: Any],
              header["bug_type"] as? String == "309",
              let process = (header["app_name"] as? String) ?? (header["name"] as? String),
              processes.contains(process),
              let body = try? JSONSerialization.jsonObject(with: data[data.index(after: newline)...]) as? [String: Any]
        else { return nil }

        let date = (header["timestamp"] as? String).flatMap(parseTimestamp) ?? .distantPast
        let version = (header["app_version"] as? String).flatMap { $0.isEmpty ? nil : $0 }

        let exception = body["exception"] as? [String: Any]
        var summary = [exception?["type"] as? String, (exception?["signal"] as? String).map { "(\($0))" }]
            .compactMap { $0 }
            .joined(separator: " ")
        if summary.isEmpty, let termination = body["termination"] as? [String: Any] {
            summary = termination["indicator"] as? String ?? "Terminated"
        }

        var frames: [String] = []
        if let index = body["faultingThread"] as? Int, let threads = body["threads"] as? [[String: Any]],
           threads.indices.contains(index) {
            let thread = threads[index]
            let name = (thread["queue"] as? String) ?? (thread["name"] as? String)
            summary += ", thread \(index)" + (name.map { " (\($0))" } ?? "")
            let images = (body["usedImages"] as? [[String: Any]]) ?? []
            for frame in ((thread["frames"] as? [[String: Any]]) ?? []).prefix(8) {
                if let symbol = frame["symbol"] as? String {
                    frames.append(symbol)
                } else {
                    let image = (frame["imageIndex"] as? Int).flatMap { images.indices.contains($0) ? images[$0]["name"] as? String : nil }
                    let offset = (frame["imageOffset"] as? Int).map { " + \($0)" } ?? ""
                    frames.append((image ?? "?") + offset)
                }
            }
        }
        return CrashReport(process: process, date: date, version: version, summary: summary, frames: frames)
    }

    /// "2026-11-18 14:16:22.00 +0100".
    static func parseTimestamp(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SS Z"
        return formatter.date(from: text)
    }
}
