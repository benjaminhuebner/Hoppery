//
//  LibraryPage.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 10.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// The header of one group in a My Apps list ("Apps 12"), with an optional subtitle, leading icon and trailing
/// control. The caller sets the space around it (`Theme.Spacing.groupGap`, `groupHeaderGap`).
struct LibrarySectionHeader<Icon: View, Trailing: View>: View {
    let title: String
    var count: Int?
    var subtitle: String?
    /// The subtitle one part per line, shown where it doesn't fit on one.
    var subtitleLines: [String]?
    @ViewBuilder let icon: Icon
    @ViewBuilder let trailing: Trailing

    init(_ title: String, count: Int? = nil, subtitle: String? = nil, subtitleLines: [String]? = nil,
         @ViewBuilder icon: () -> Icon, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.count = count
        self.subtitle = subtitle
        self.subtitleLines = subtitleLines
        self.icon = icon()
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.m) {
            icon
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(title)
                        .font(Theme.Typography.panelTitle)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let count {
                        Text(Formatters.count(count))
                            .font(.system(size: 17, weight: .regular))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize()
                            .contentTransition(.numericText(value: Double(count)))
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    ViewThatFits(in: .horizontal) {
                        Self.subtitleText(subtitle)
                        if let subtitleLines {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(subtitleLines.enumerated()), id: \.offset) { _, line in
                                    Self.subtitleText(line)
                                }
                            }
                        }
                    }
                }
            }
            Spacer(minLength: Theme.Spacing.m)
            // The controls keep their width: a longer translation wraps the subtitle, never a button.
            trailing
                .fixedSize()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func subtitleText(_ text: String) -> some View {
        Text(text)
            .font(Theme.Typography.secondary)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }
}

extension LibrarySectionHeader where Icon == EmptyView, Trailing == EmptyView {
    init(_ title: String, count: Int? = nil, subtitle: String? = nil) {
        self.init(title, count: count, subtitle: subtitle, icon: { EmptyView() }, trailing: { EmptyView() })
    }
}

extension LibrarySectionHeader where Icon == EmptyView {
    init(_ title: String, count: Int? = nil, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.init(title, count: count, subtitle: subtitle, icon: { EmptyView() }, trailing: trailing)
    }
}

/// Expert mode's switch between casks and formulae on Updates and Installed, each segment with its side's count.
/// Each page remembers its choice under its own key.
struct LibraryKindSwitch: View {
    @Binding var kind: PackageKind
    /// Each side's number of rows, regardless of the filter.
    let counts: [PackageKind: Int]

    @EnvironmentModel private var model

    static let updatesKey = "Hoppery.updatesKind"
    static let installedKey = "Hoppery.installedKind"

    var body: some View {
        ControlRow {
            ChipTabs(String(localized: "Show", bundle: #bundle), selection: $kind,
                     options: PackageKind.allCases) { kind in
                let noun = model.preferences.noun(for: kind).pluralTitle
                let count = counts[kind] ?? 0
                return count > 0 ? "\(noun) \(Formatters.count(count))" : noun
            }
        }
    }
}

extension View {
    /// Names the window and hides the toolbar title (the page shows it in large type).
    func libraryPageTitle(_ title: String) -> some View {
        navigationTitle(title)
            .toolbar(removing: .title)
    }
}

#Preview("Group headers") {
    BrewPreviewPair {
        VStack(alignment: .leading, spacing: Theme.Spacing.groupGap) {
            LibrarySectionHeader("Recently Updated", count: 2)
            LibrarySectionHeader("Apps", count: 38)
            LibrarySectionHeader("Recently Updated")
            LibrarySectionHeader("Alex’s MacBook Air", count: 4, subtitle: "Updated 2 hours ago",
                                 icon: { MacDeviceIconView(name: "Alex’s MacBook Air", size: Theme.IconSize.row) }) {
                Button("Install All…") {}.pillButton(.neutral)
            }
        }
        .frame(width: 560)
    }
    .frame(width: 1240, height: 360)
}
