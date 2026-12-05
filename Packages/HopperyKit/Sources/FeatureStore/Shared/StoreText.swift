//
//  StoreText.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 03.08.26.
//

import BrewDesign
import Foundation

/// Copy for the dates an app was added, and the search's text folding.
nonisolated enum StoreText {
    /// A short date for a caption: "Today", "Yesterday", "3 days ago" (up to 30 days), then "Oct 3", with the year
    /// when it isn't this year ("Oct 3, 2025").
    static func addedShort(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let day = calendar.startOfDay(for: date)
        let days = calendar.dateComponents([.day], from: day, to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ..<1: return String(localized: "Today", bundle: #bundle)
        case 1: return String(localized: "Yesterday", bundle: #bundle)
        case ..<30: return Formatters.relativeDate(day, now: now)
        default:
            return monthDay(date, wide: false, now: now, calendar: calendar)
        }
    }

    /// A day as a group header: "Today", "Yesterday", the weekday for 2–6 days ago ("Wednesday"), else
    /// "November 12", with the year when it isn't this year ("November 12, 2025").
    static func addedDay(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                           to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ..<1: return String(localized: "Today", bundle: #bundle)
        case 1: return String(localized: "Yesterday", bundle: #bundle)
        case 2...6:
            var style = Date.FormatStyle(locale: Formatters.locale, calendar: calendar).weekday(.wide)
            style.timeZone = calendar.timeZone
            return date.formatted(style)
        default:
            return monthDay(date, wide: true, now: now, calendar: calendar)
        }
    }

    /// "Oct 3" / "November 12", with the year when `date` isn't in this year.
    private static func monthDay(_ date: Date, wide: Bool, now: Date, calendar: Calendar) -> String {
        var style = Date.FormatStyle(locale: Formatters.locale, calendar: calendar)
            .month(wide ? .wide : .abbreviated).day()
        if calendar.component(.year, from: date) != calendar.component(.year, from: now) {
            style = style.year()
        }
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }
}
