//
//  Formatters.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 30.07.26.
//

import BrewCore
import Foundation

/// Display formatting, always with `Formatters.locale`: US conventions in English, so an `en_DE` system doesn't put
/// "11,9K" into English sentences, and the shown language's own elsewhere. Pure functions, safe from any context.
nonisolated public enum Formatters {
    /// The display locale: US patterns in English, the user's own region in other languages (`AppLocale`), with the
    /// user's hour cycle and first weekday.
    public static let locale = AppLocale.display

    // MARK: Numbers

    /// Compact count: `987`, `11.9K`, `1.2M`.
    public static func compactCount(_ value: Int) -> String {
        value.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)).locale(locale))
    }

    /// Full count with grouping: `12,654`.
    public static func count(_ value: Int) -> String {
        value.formatted(.number.locale(locale))
    }

    /// Whole percent for progress: `0.423` → `"42%"`.
    public static func percent(_ fraction: Double) -> String {
        min(max(fraction, 0), 1).formatted(.percent.precision(.fractionLength(0)).locale(locale))
    }

    /// Growth factor as a change: `1.8` → `"+80%"`, `0.9` → `"−10%"`.
    public static func growth(_ factor: Double) -> String {
        let change = factor - 1
        let text = abs(change).formatted(.percent.precision(.fractionLength(0)).locale(locale))
        return change >= 0 ? "+\(text)" : "−\(text)"
    }

    /// File size: `"4 KB"`, `"412 MB"`, `"1.4 GB"`.
    public static func byteSize(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file).locale(locale))
    }

    /// "2 of 6", for progress through a batch (Update All).
    public static func progressCount(_ done: Int, of total: Int) -> String {
        String(localized: "\(count(done)) of \(count(total))", bundle: #bundle,
               comment: "Progress through a batch of updates: the first number is done, the second the total.")
    }

    // MARK: Dates

    /// Absolute date: `"Jun 12, 2025"`.
    public static func date(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale))
    }

    /// Date and time: `"Jun 12, 2025 at 14:05"` (clock style follows the system).
    public static func dateTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale))
    }

    /// Relative time: `"Just now"`, `"5 min ago"`, `"3 hours ago"`, `"Yesterday"`, `"Last week"`,
    /// and the absolute date (`"Jun 12, 2025"`) after 30 days.
    public static func relativeDate(_ date: Date, now: Date = .now) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 0 { return relativePhrase(date, now: now) }
        if seconds >= 30 * 86_400 { return Self.date(date) }
        let phrase = relativePhrase(date, now: now)
        return phrase.prefix(1).uppercased() + phrase.dropFirst()
    }

    /// Relative time for the middle of a sentence: `"just now"`, `"5 min ago"`, `"yesterday"`, `"last week"`. For
    /// the last 30 days; `relativeDate` switches to the absolute date after that.
    public static func relativePhrase(_ date: Date, now: Date = .now) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds >= 0, seconds < 60 {
            return String(localized: "just now", bundle: #bundle, comment: "A time in the middle of a sentence.")
        }
        if seconds >= 60, seconds < 3600 {
            return String(localized: "\(Int(seconds / 60)) min ago", bundle: #bundle,
                          comment: "A time in the middle of a sentence, in minutes.")
        }
        return date.formatted(.relative(presentation: .named, unitsStyle: .wide).locale(locale))
    }

    /// A relative date in the middle of a sentence: `"just now"`, `"5 min ago"`, `"yesterday"`, and after 30 days
    /// `"on Jun 12, 2025"` ("Last checked on Jun 12, 2025").
    public static func relativeDateInSentence(_ date: Date, now: Date = .now) -> String {
        guard now.timeIntervalSince(date) >= 30 * 86_400 else { return relativePhrase(date, now: now) }
        return String(localized: "on \(Self.date(date))", bundle: #bundle,
                      comment: "A date in the middle of a sentence, as in “Last checked on Jun 12, 2025”.")
    }

    /// "Last checked 5 min ago", "Last checked just now", "Not checked yet".
    public static func lastChecked(_ date: Date?, now: Date = .now) -> String {
        guard let date else { return String(localized: "Not checked yet", bundle: #bundle) }
        // A stamp a moment after `now` still reads "just now".
        return String(localized: "Last checked \(relativeDateInSentence(min(date, now), now: now))", bundle: #bundle,
                      comment: "The variable is a relative time such as “5 min ago”, “yesterday” or “on Jun 12, 2025”.")
    }

    // MARK: Paths

    /// `"~/Applications"` for a path inside the home folder.
    public static func abbreviatedPath(_ path: String) -> String {
        (path as NSString).abbreviatingWithTildeInPath
    }

    public static func abbreviatedPath(_ url: URL) -> String {
        abbreviatedPath(url.path(percentEncoded: false))
    }

    // MARK: Versions

    /// Display version without Homebrew's build suffix: `"5.2.1,1234"` → `"5.2.1"`.
    public static func version(_ version: String) -> String {
        VersionComparator.marketing(version)
    }
}
