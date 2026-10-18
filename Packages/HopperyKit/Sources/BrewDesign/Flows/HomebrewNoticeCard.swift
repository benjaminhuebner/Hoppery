//
//  HomebrewNoticeCard.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 18.10.26.
//

import BrewCore
import SwiftUI

/// A `HomebrewNotice` from the health check that Hoppery can't settle alone, as a `NoticeCard`: what the user loses,
/// the fix, and a button when Hoppery can do it with their consent.
public struct HomebrewNoticeCard: View {
    let notice: HomebrewNotice
    let embedded: Bool

    /// - Parameter embedded: a plain row inside a group instead of a card.
    public init(notice: HomebrewNotice, embedded: Bool = false) {
        self.notice = notice
        self.embedded = embedded
    }

    @EnvironmentModel private var model
    @Environment(\.openURL) private var openURL
    @State private var failure: String?

    public var body: some View {
        NoticeCard(
            symbol: symbol,
            title: title,
            message: message,
            failure: failure,
            isWorking: model.housekeeping.isResolvingNotice,
            embedded: embedded,
            action: actionTitle.map { (title: $0, run: act) },
            dismiss: { model.dismissHomebrewNotice() }
        )
        .onChange(of: notice) { failure = nil }
    }

    private var symbol: String {
        switch notice {
        case .repairNeedsPermission: "wrench.and.screwdriver.fill"
        case .developerToolsMissing, .developerToolsOutdated, .xcodeOutdated: "hammer.fill"
        case .macOSUnsupported, .intelUnsupported: "exclamationmark.triangle.fill"
        }
    }

    private var title: String {
        switch notice {
        case .repairNeedsPermission: "Some apps may not install or update"
        case .developerToolsMissing: "Some apps can’t be installed yet"
        case .developerToolsOutdated: "Apple’s developer tools need an update"
        case .xcodeOutdated: "Xcode needs an update"
        case .macOSUnsupported: "Some apps may not install on this macOS"
        case .intelUnsupported: "Homebrew no longer supports Intel Macs"
        }
    }

    private var message: String {
        switch notice {
        case .repairNeedsPermission:
            "Homebrew’s folders need a repair. Hoppery can do it with your password."
        case .developerToolsMissing:
            "Apple’s developer tools are missing. Hoppery can install them with your password."
        case .developerToolsOutdated:
            "Some apps can’t be installed until then."
        case .xcodeOutdated:
            "Some apps can’t be installed until it’s updated in the App Store, or removed if you don’t use it."
        case .macOSUnsupported:
            "Updating macOS fixes this."
        case .intelUnsupported:
            "Most apps still install, but problems on this Mac won’t be fixed."
        }
    }

    private var actionTitle: String? {
        switch notice {
        case .repairNeedsPermission: "Repair…"
        case .developerToolsMissing: "Install…"
        case .developerToolsOutdated: "Software Update…"
        case .xcodeOutdated, .macOSUnsupported, .intelUnsupported: nil
        }
    }

    private func act() {
        if notice == .developerToolsOutdated {
            if let url = URL(string: "x-apple.systempreferences:com.apple.Software-Update-Settings.extension") {
                openURL(url)
            }
            return
        }
        Task {
            failure = nil
            failure = await model.resolveHomebrewNotice()
        }
    }
}
