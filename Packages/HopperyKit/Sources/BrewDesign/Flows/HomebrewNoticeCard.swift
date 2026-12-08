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
            message: Self.message(for: notice, helperAnswersSudo: model.helperAnswersSudo),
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
        case .repairNeedsPermission: String(localized: "Some apps may not install or update", bundle: #bundle)
        case .developerToolsMissing: String(localized: "Some apps can’t be installed yet", bundle: #bundle)
        case .developerToolsOutdated: String(localized: "Apple’s developer tools need an update", bundle: #bundle)
        case .xcodeOutdated: String(localized: "Xcode needs an update", bundle: #bundle)
        case .macOSUnsupported: String(localized: "Some apps may not install on this version of macOS", bundle: #bundle)
        case .intelUnsupported: String(localized: "Homebrew no longer supports Intel Macs", bundle: #bundle)
        }
    }

    /// What the card says. With the helper these two show only after its own attempt failed (Software Update was
    /// busy), and pressing the button asks for no password.
    nonisolated static func message(for notice: HomebrewNotice, helperAnswersSudo: Bool) -> String {
        switch notice {
        case .repairNeedsPermission where helperAnswersSudo:
            String(localized: "Homebrew’s folders need a repair. Hoppery can do it.", bundle: #bundle)
        case .repairNeedsPermission:
            String(localized: "Homebrew’s folders need a repair. Hoppery can do it with your password.", bundle: #bundle)
        case .developerToolsMissing where helperAnswersSudo:
            String(localized: "Apple’s developer tools are missing. Hoppery can install them.", bundle: #bundle)
        case .developerToolsMissing:
            String(localized: "Apple’s developer tools are missing. Hoppery can install them with your password.",
                   bundle: #bundle)
        case .developerToolsOutdated:
            String(localized: "Some apps can’t be installed until then.", bundle: #bundle,
                   comment: "Under “Apple’s developer tools need an update”: until they are updated.")
        case .xcodeOutdated:
            String(localized: "Some apps can’t be installed until it’s updated in the App Store, or removed if you don’t use it.",
                   bundle: #bundle, comment: "“It” is Xcode.")
        case .macOSUnsupported:
            String(localized: "Updating macOS fixes this.", bundle: #bundle)
        case .intelUnsupported:
            String(localized: "Most apps still install, but problems on this Mac won’t be fixed.", bundle: #bundle)
        }
    }

    private var actionTitle: String? {
        switch notice {
        case .repairNeedsPermission: String(localized: "Repair…", bundle: #bundle)
        case .developerToolsMissing: String(localized: "Install…", bundle: #bundle)
        case .developerToolsOutdated: String(localized: "Software Update…", bundle: #bundle,
                                             comment: "Opens System Settings → General → Software Update.")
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
