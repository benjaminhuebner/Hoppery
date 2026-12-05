//
//  NewAppsView.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 01.08.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// "Just Added": the Mac apps Homebrew added most recently, grouped under the day they arrived ("Today",
/// "Yesterday", "Wednesday", "November 12"), newest first. Each group is a direct child of the page's lazy stack, so
/// groups are built as they scroll near the window.
struct NewAppsView: View {
    @EnvironmentModel private var model
    @State private var groups = Memo<CatalogStamp, [DayGroup]>()

    var body: some View {
        let title = String(localized: "Just Added", bundle: #bundle)
        CatalogGate(title: title) {
            // `newApps` filters and sorts the whole catalog, and the grouping walks it once: once per catalog version.
            let days = groups(CatalogStamp(model)) { DayGroup.make(model.newApps(limit: 120)) }
            StorePage(title: title, subtitle: String(localized: "The newest apps on Homebrew", bundle: #bundle)) {
                if days.isEmpty {
                    EmptyStateView(String(localized: "Nothing New Yet", bundle: #bundle), systemImage: "calendar",
                                   message: String(localized: "New apps appear here as Homebrew adds them.",
                                                   bundle: #bundle))
                } else {
                    ForEach(Array(days.enumerated()), id: \.element.id) { index, group in
                        DaySection(group: group)
                            .padding(.top, index == 0 ? 0 : Theme.Spacing.groupGap)
                    }
                }
            }
        }
    }
}

/// The apps added on one calendar day, newest day first.
private struct DayGroup: Identifiable {
    let day: Date
    /// "Today", "Yesterday", "Wednesday", "November 12" (`StoreText.addedDay`), made once with the group.
    let title: String
    var apps: [CatalogApp]

    var id: Date { day }

    /// Groups apps (already newest first) by the calendar day of `addedDate`.
    static func make(_ apps: [CatalogApp], calendar: Calendar = .current) -> [DayGroup] {
        var result: [DayGroup] = []
        for app in apps {
            guard let added = app.addedDate else { continue }
            let day = calendar.startOfDay(for: added)
            if result.last?.day == day {
                result[result.count - 1].apps.append(app)
            } else {
                result.append(DayGroup(day: day, title: StoreText.addedDay(day), apps: [app]))
            }
        }
        return result
    }
}

/// One day: its heading, then its apps as rows.
private struct DaySection: View {
    let group: DayGroup

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.groupHeaderGap) {
            Text(group.title)
                .cardTitle()
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            AppRows(group.apps)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
