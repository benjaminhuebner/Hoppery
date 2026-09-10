//
//  LibraryFormat.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 10.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

nonisolated enum LibraryFormat {
    /// "1 app", "32 apps".
    static func count(_ value: Int, _ singular: String, _ plural: String) -> String {
        "\(Formatters.count(value)) \(value == 1 ? singular : plural)"
    }
}

// MARK: - Views

/// Re-renders its content every `interval` with the current time, so relative dates stay true. A sleeping task, not
/// a timeline: nothing runs between ticks.
struct LiveDate<Content: View>: View {
    var interval: Duration = .seconds(30)
    @ViewBuilder let content: (Date) -> Content

    @State private var now = Date.now

    var body: some View {
        content(now)
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: interval)
                    now = .now
                }
            }
    }
}

/// "1.3.1 → 1.4.2" with the new version emphasized, or a single version when only one is known. Uses the system
/// label styles, so it turns white on a selected row.
struct VersionChangeText: View {
    let installed: String?
    let available: String?
    var font: Font = Theme.Typography.secondary

    var body: some View {
        Self.text(installed: installed, available: available)
            .font(font)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .lineLimit(1)
            // Short of room, the old version gives way ("…3.1 → 2.1.2"): the new one is what the row is about.
            .truncationMode(.head)
            .accessibilityLabel(Self.spoken(installed: installed, available: available))
    }

    /// "Version 1.3.1 to 1.4.2": VoiceOver reads "→" as "right arrow".
    private static func spoken(installed: String?, available: String?) -> String {
        let old = installed.map(Formatters.version).flatMap { $0.isEmpty ? nil : $0 }
        let new = available.map(Formatters.version).flatMap { $0.isEmpty ? nil : $0 }
        switch (old, new) {
        case let (old?, new?) where old != new: return "Version \(old) to \(new)"
        case let (_, new?): return "Version \(new)"
        case let (old?, nil): return "Version \(old)"
        case (nil, nil): return ""
        }
    }

    /// The version text, for building into a longer line; empty when no version is known.
    static func text(installed: String?, available: String?) -> Text {
        let old = installed.map(Formatters.version).flatMap { $0.isEmpty ? nil : $0 }
        let new = available.map(Formatters.version).flatMap { $0.isEmpty ? nil : $0 }
        switch (old, new) {
        case let (old?, new?) where old != new:
            return Text("\(old) → \(Text(new).fontWeight(.semibold).foregroundStyle(.primary))")
        case let (_, new?):
            return Text(verbatim: new)
        case let (old?, nil):
            return Text(verbatim: old)
        case (nil, nil):
            return Text(verbatim: "")
        }
    }
}

/// A warning triangle and the message in secondary text; the full message is the tooltip.
struct FailureLine: View {
    let message: String
    var lineLimit = 2

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.brewWarning)
                .accessibilityHidden(true)
            Text(message)
                .font(Theme.Typography.secondary)
                .foregroundStyle(.secondary)
                .lineLimit(lineLimit)
                .truncationMode(.tail)
        }
        .help(message)
        .accessibilityElement(children: .combine)
    }
}

/// The start of a failure line for an app: "Couldn’t update:".
nonisolated func failurePrefix(for kind: OperationKind) -> String {
    switch kind {
    case .uninstall: "Couldn’t uninstall:"
    case .update, .maintenance: "Couldn’t update:"
    case .install, .bootstrap: "Couldn’t install:"
    }
}
