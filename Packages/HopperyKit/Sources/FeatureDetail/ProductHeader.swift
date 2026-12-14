//
//  ProductHeader.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

// MARK: - Style

/// How the product page header presents the app. Chosen once when the page first shows (see `ProductPage`), so the
/// header never switches shape while someone reads it.
enum ProductHeaderStyle: Equatable {
    /// A real landscape screenshot fills the banner; the icon, the name and the actions sit under it. The first
    /// candidate is the one shown (or being checked); the page drops one that turns out unusable (portrait, tiny,
    /// broken, store art, mostly empty), so the first one left is always the one shown.
    case banner([URL])
    /// No usable screenshot: the icon beside the name and the actions.
    case plain
}

/// The text next to the icon: name, subtitle, developer.
struct ProductTitleInfo: Equatable {
    var subtitle: String?
    var developer: String?
    /// The developer page exists only for developers the catalog knows.
    var linksDeveloper: Bool
    /// The app's Mac App Store page (`macappstore://`), when it is there too.
    var appStoreURL: URL? = nil
}

// MARK: - Header

/// The product page header, starting with a banner when there's a usable screenshot. In a narrow window the actions
/// move under the name; Uninstall is always a visible button next to the main action.
struct ProductHeader: View {
    let app: CatalogApp
    let style: ProductHeaderStyle
    /// The banner screenshot checked before the page showed (no headline set into it), if any.
    var verifiedBanner: URL? = nil
    let info: ProductTitleInfo
    /// A banner candidate turned out unusable: the page drops it (and falls back to `.plain` when none is left).
    let onSkipBanner: (URL) -> Void
    /// A click on the banner: open that screenshot large.
    let onOpenBanner: (URL) -> Void
    let onUninstall: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
            if case .banner(let candidates) = style {
                ProductBanner(appName: app.name, candidates: candidates, verified: verifiedBanner,
                              onSkip: onSkipBanner, onOpen: onOpenBanner)
            }
            HeaderRow(app: app, info: info, onUninstall: onUninstall)
        }
    }
}

/// Icon, title block and actions in one row; the actions go under the title when the row is too narrow. In the wide
/// row the pills sit on the icon's centre line and the status line hangs below them, inside the icon's height.
/// A right-click on the icon shows the app's menu (without "Show Details": this is its page).
private struct HeaderRow: View {
    let app: CatalogApp
    let info: ProductTitleInfo
    let onUninstall: () -> Void

    /// Half the height of a page pill (29 pt): the actions stack is centred on the icon by its first row.
    nonisolated private static let pillCenter: CGFloat = 14.5

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: Theme.Spacing.xl) {
                icon
                titleBlock
                    .frame(minWidth: 220, maxWidth: .infinity, alignment: .leading)
                actions(alignment: .trailing)
                    .alignmentGuide(VerticalAlignment.center) { $0[.top] + Self.pillCenter }
            }
            HStack(alignment: .top, spacing: Theme.Spacing.xl) {
                icon
                VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                    titleBlock
                    actions(alignment: .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var icon: some View {
        AppIconView(app: app, size: Theme.IconSize.product)
            .contextMenu { AppContextMenu(app: app, showsDetails: false) }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(app.name)
                .font(Theme.Typography.productName)
                .lineLimit(2)
                .textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)
            if let subtitle = info.subtitle {
                Text(subtitle)
                    .pageSubtitle()
                    .lineLimit(2)
                    .padding(.top, Theme.Spacing.xxs)
            }
            if info.developer != nil || info.appStoreURL != nil {
                // One line, so the header keeps its height when the App Store lookup answers after the page showed.
                // Where the long label doesn't fit beside the developer, the short one does.
                ViewThatFits(in: .horizontal) {
                    creditLine(storeLabel: String(localized: "Also on the App Store", bundle: #bundle), fixed: true)
                    creditLine(storeLabel: String(localized: "App Store", bundle: #bundle), fixed: false)
                }
                .padding(.top, Theme.Spacing.s)
            }
            if app.isDeprecated {
                DeprecationNote(retirement: app.retirement)
                    .padding(.top, Theme.Spacing.s)
            }
        }
    }

    /// The developer and, for an app that is in the Mac App Store too, the link to it there.
    private func creditLine(storeLabel: String, fixed: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
            if let developer = info.developer {
                DeveloperLink(name: developer, isLink: info.linksDeveloper)
                    .fixedSize(horizontal: fixed, vertical: false)
            }
            if let appStoreURL = info.appStoreURL {
                if info.developer != nil {
                    Text(verbatim: "·")
                        .font(Theme.Typography.body)
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                AppStoreLink(appName: app.name, label: storeLabel, url: appStoreURL)
            }
        }
    }

    /// The buttons and, under them, what's going on (progress phase, a failure with Try Again, "Installed outside
    /// Hoppery").
    private func actions(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: Theme.Spacing.s) {
            ProductActionRow(app: app, onUninstall: onUninstall)
            ProductStatusArea(app: app, onRequestUninstall: onUninstall)
                .frame(maxWidth: 380, alignment: alignment == .trailing ? .trailing : .leading)
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

private struct DeveloperLink: View {
    let name: String
    let isLink: Bool

    var body: some View {
        if isLink {
            NavigationLink(value: StoreRoute.developer(name)) {
                Text(name).lineLimit(1)
            }
            .buttonStyle(.brewText)
            .accessibilityLabel(localized("Developer: \(name)"))
            .accessibilityHint(localized("Shows more apps from \(name)"))
        } else {
            Text(name)
                .font(Theme.Typography.body)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .accessibilityLabel(localized("Developer: \(name)"))
        }
    }
}

/// "Also on the App Store ↗": opens the app's page in the App Store app.
private struct AppStoreLink: View {
    let appName: String
    let label: String
    let url: URL

    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            openURL(url)
        } label: {
            HStack(spacing: 3) {
                Text(label)
                Image(systemName: "arrow.up.forward")
                    .font(.system(size: 10, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .lineLimit(1)
            .fixedSize()
        }
        .buttonStyle(.brewText)
        .help(localized("Opens \(appName) in the Mac App Store."))
        .accessibilityLabel(localized("Also on the App Store"))
        .accessibilityHint(localized("Opens \(appName) in the App Store"))
    }
}

// MARK: - Deprecation

/// "No longer maintained" or "Not verified by Apple": the same words as Installed, without Homebrew's ("deprecated",
/// "package"). Disabled: Homebrew no longer installs or updates it; deprecated: it still does, for now.
private struct DeprecationNote: View {
    let retirement: Retirement?

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "exclamationmark.triangle")
        }
        .font(Theme.Typography.secondary)
        .foregroundStyle(.brewTextSecondary)
        .accessibilityElement(children: .combine)
    }

    private var text: String {
        let isDisabled = retirement?.isDisabled == true
        if retirement?.failsGatekeeper == true {
            return isDisabled
                ? String(localized: "Not verified by Apple. Homebrew no longer updates it.", bundle: #bundle)
                : String(localized: "Not verified by Apple. Homebrew will soon stop updating it.", bundle: #bundle)
        }
        return isDisabled
            ? String(localized: "No longer maintained. Homebrew no longer updates it.", bundle: #bundle)
            : String(localized: "No longer maintained. It may stop getting updates.", bundle: #bundle)
    }
}

// MARK: - Previews

#Preview("Banner header") {
    let model = HopperyModel.preview()
    let app = SampleData.app("stats")
    return BrewPreviewPair(alignment: .topLeading) {
        ProductHeader(
            app: app,
            style: .banner([URL(string: "https://example.com/stats-1.png")!]),
            info: ProductTitleInfo(subtitle: app.subtitle, developer: "Serhiy Mytrovtsiy", linksDeveloper: true),
            onSkipBanner: { _ in },
            onOpenBanner: { _ in },
            onUninstall: {}
        )
    }
    .frame(width: 1500, height: 560)
    .environment(model)
}

#Preview("Plain header, installed") {
    let model = HopperyModel.preview()
    let app = SampleData.app("iterm2")
    return BrewPreviewPair(alignment: .topLeading) {
        ProductHeader(
            app: app,
            style: .plain,
            info: ProductTitleInfo(subtitle: app.subtitle, developer: "George Nachman", linksDeveloper: false),
            onSkipBanner: { _ in },
            onOpenBanner: { _ in },
            onUninstall: {}
        )
    }
    .frame(width: 1400, height: 320)
    .environment(model)
}
