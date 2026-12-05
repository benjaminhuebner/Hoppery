//
//  ProductDetailsCard.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// Who made the app, for the Details column.
struct ProductDeveloper: Equatable {
    var name: String?
    /// The developer page exists only for developers the catalog knows.
    var linksDeveloper: Bool
}

/// The Details column: label/value rows in one hairline-divided box. Expert mode adds the technical facts; where the
/// app comes from shows for everyone only when it matters (a developer's source, or several sources offer it).
struct ProductDetailsCard: View {
    let app: CatalogApp
    let developer: ProductDeveloper
    let githubRepository: URL?
    let githubStars: Int?
    /// The app's Mac App Store page (`macappstore://`), when it is there too.
    let appStoreURL: URL?

    @EnvironmentModel private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        let expert = model.preferences.expertMode
        let showsSources = expert || ProductSources.matters(for: app)
        VStack(alignment: .leading, spacing: Theme.Spacing.titleGap) {
            Text("Details", bundle: #bundle).sectionTitle()

            VStack(alignment: .leading, spacing: 0) {
                DividedRows {
                    // The developer stands in the header too; here it's the first fact, linked to their apps.
                    if let name = developer.name {
                        DetailRow(localized("Developer")) {
                            if developer.linksDeveloper {
                                NavigationLink(value: StoreRoute.developer(name)) {
                                    Text(name)
                                        .lineLimit(2)
                                }
                                .buttonStyle(.brewText)
                                .accessibilityLabel(localized("Developer: \(name)"))
                                .accessibilityHint(localized("Shows more apps from \(name)"))
                            } else {
                                Text(name)
                            }
                        }
                    }
                    // Every category the app is in (at most three), each linked to its page.
                    if !app.categories.isEmpty {
                        DetailRow(app.categories.count == 1 ? localized("Category") : localized("Categories")) {
                            ForEach(app.categories.prefix(3)) { category in
                                NavigationLink(value: StoreRoute.category(category, kind: app.listedKind)) {
                                    Text(category.title)
                                        .lineLimit(1)
                                }
                                .buttonStyle(.brewText)
                                .accessibilityHint(localized("Shows more apps in \(category.title)"))
                            }
                        }
                    }
                    if let appStoreURL {
                        DetailRow(localized("Mac App Store")) {
                            Button {
                                openURL(appStoreURL)
                            } label: {
                                HStack(spacing: 3) {
                                    Text("View in App Store", bundle: #bundle)
                                    Image(systemName: "arrow.up.forward")
                                        .font(.system(size: 10, weight: .semibold))
                                        .accessibilityHidden(true)
                                }
                            }
                            .buttonStyle(.brewText)
                            .help(localized("Opens \(app.name) in the App Store"))
                            .accessibilityHint(localized("Opens the App Store"))
                        }
                    }
                    if let homepage = app.homepage {
                        DetailRow(localized("Website")) {
                            GoldLink(homepage.displayHost, destination: homepage)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    // The technical facts are for expert mode.
                    if expert, let githubRepository {
                        DetailRow(localized("Source Code")) {
                            GoldLink(Self.repositoryName(githubRepository), destination: githubRepository)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            if let stars = starsText {
                                Text(stars).secondaryText()
                            }
                        }
                    } else if expert, app.isOpenSource == true, !hasLicenseFact {
                        // With a license, the facts row says "Open source" under it already.
                        DetailRow(localized("Source Code")) { Text("Open source", bundle: #bundle) }
                    }
                    // The facts row has the license; only one it had to shorten ("MIT or Apache…", the first of two)
                    // is spelled out here. "GPL-3.0+" for "GPL-3.0-or-later" says the same and isn't repeated.
                    if expert, let license = trimmedLicense, ProductMetrics.shortLicenseLeavesOut(license) {
                        DetailRow(localized("License")) { Text(license) }
                    }
                    if expert {
                        DetailRow(localized("Package")) {
                            Text(verbatim: packageText)
                                .font(Theme.Typography.code)
                                .foregroundStyle(.brewTextPrimary)
                                .textSelection(.enabled)
                        }
                    }
                    if expert, let added = app.addedDate {
                        DetailRow(localized("Added to Homebrew")) {
                            Text(Formatters.date(added))
                        }
                    }
                }
                if showsSources {
                    Divider()
                    ProductSources(app: app, expertMode: expert)
                        .padding(.vertical, Theme.Spacing.m)
                }
            }
            .padding(.horizontal, Theme.Spacing.cardPadding)
            .padding(.vertical, Theme.Spacing.cardPadding - Theme.Spacing.rowPadding)
            .cardChrome()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The license as the facts row reads it (expert mode shows it there).
    private var trimmedLicense: String? {
        guard let license = app.license?.trimmingCharacters(in: .whitespaces), !license.isEmpty else { return nil }
        return license
    }

    /// The facts row shows a License fact (expert mode), with "Open source" under it when it is.
    private var hasLicenseFact: Bool { trimmedLicense != nil }

    private var starsText: String? {
        guard let githubStars, githubStars > 0 else { return nil }
        return githubStars == 1
            ? String(localized: "1 star on GitHub", bundle: #bundle)
            : String(localized: "\(Formatters.compactCount(githubStars)) stars on GitHub", bundle: #bundle)
    }

    /// "exelban/stats" from `https://github.com/exelban/stats`.
    private static func repositoryName(_ url: URL) -> String {
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return path.isEmpty ? url.displayHost : path
    }

    /// "cask firefox", "formula git".
    private var packageText: String {
        "\(app.kind.rawValue) \(app.token)"
    }
}

// MARK: - Rows

/// One fact of the Details column: the label (secondary) on the left, the value on the right. A value of several
/// lines is right-aligned line by line.
private struct DetailRow<Value: View>: View {
    private let label: LocalizedStringResource
    private let value: Value

    init(_ label: LocalizedStringResource, @ViewBuilder value: () -> Value) {
        self.label = label
        self.value = value()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.l) {
            Text(label)
                .secondaryText()
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                value
            }
            .font(Theme.Typography.body)
            .foregroundStyle(.brewTextPrimary)
            .multilineTextAlignment(.trailing)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, Theme.Spacing.rowPadding)
        .accessibilityElement(children: .combine)
    }
}

/// Rows with a hairline between every two.
private struct DividedRows<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 {
                        Divider()
                    }
                    row
                }
            }
        }
    }
}

// MARK: - Sources

/// Where the app comes from: the installed source (or the one Get uses), then every other enabled source that
/// offers it, each with its own Install button.
private struct ProductSources: View {
    let app: CatalogApp
    let expertMode: Bool

    @EnvironmentModel private var model

    /// Whether a normal person needs to know where the app comes from: a developer's source (a tap other than
    /// Homebrew's own), or more than one source offering it.
    static func matters(for app: CatalogApp) -> Bool {
        app.offers.count > 1 || app.offers.contains { offer in
            TapName.ofPackage(offer.token).map { !TapName.isOfficial($0) } ?? false
        }
    }

    var body: some View {
        let installed = model.installedPackage(for: app.id)
        let primaryID = installed.map { pkg in app.offers.first { $0.sourceID == pkg.sourceID }?.id }
            ?? (model.effectiveOffer(for: app) ?? app.preferredOffer)?.id
        let primary = app.offers.first { $0.id == primaryID }
        let others = app.offers.filter { $0.id != primaryID }

        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            InfoCell(localized("Source")) {
                if let primary {
                    OfferRow(app: app, offer: primary, installedSource: installed?.sourceID, isPrimary: true,
                             expertMode: expertMode)
                } else if let installed {
                    Text(model.sourceName(of: installed.sourceID))
                } else {
                    Text("None of your sources offers this app.", bundle: #bundle)
                        .secondaryText()
                }
            }
            if !others.isEmpty {
                // Which source a new install uses is a tooltip, not a paragraph in the side column. Expert mode has no
                // Sources pane in Settings: its sources are on the Homebrew page.
                InfoCell(localized("Also available from"),
                         help: ProductSourcesText.firstSource(expertMode: expertMode)) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.rowGap) {
                        ForEach(others) { offer in
                            OfferRow(app: app, offer: offer, installedSource: installed?.sourceID, isPrimary: false,
                                     expertMode: expertMode)
                        }
                    }
                    .padding(.top, 2)
                }
            } else if expertMode, let primary, skipsZerobrew(for: primary) {
                Text("zerobrew installs formulae and casks that are only command line programs, so this one comes from Homebrew.",
                     bundle: #bundle)
                    .secondaryText()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// zerobrew is ahead of the source in the user's list but can't install this package (it installs formulae
    /// and binary-only casks, not Mac apps).
    private func skipsZerobrew(for primary: SourceOffer) -> Bool {
        let enabled = model.sources.filter(\.isEnabled)
        guard let position = enabled.firstIndex(where: { $0.id == primary.sourceID }) else { return false }
        return enabled[..<position].contains(where: { $0.kind == .zerobrew })
            && !app.offers.contains(where: { $0.sourceKind == .zerobrew })
            && !app.isCommandLine
    }
}

private struct OfferRow: View {
    let app: CatalogApp
    let offer: SourceOffer
    let installedSource: SourceID?
    let isPrimary: Bool
    /// The version is in the facts row; the row repeats it only in expert mode, where sources can differ.
    let expertMode: Bool

    @EnvironmentModel private var model

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            SourceIcon(kind: offer.sourceKind, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(offer.sourceName)
                    .rowTitle()
                    .lineLimit(1)
                if expertMode, let version = offer.version {
                    Text("Version \(Formatters.version(version))", bundle: #bundle)
                        .secondaryText()
                        .lineLimit(1)
                }
            }
            Spacer(minLength: Theme.Spacing.s)
            if installedSource == offer.sourceID {
                Text("Installed", bundle: #bundle).secondaryText()
            } else if !isPrimary {
                let unavailable = unavailableReason
                Button(localized("Install")) {
                    model.install(app.id, using: offer)
                }
                .pillButton(.neutral)
                .disabled(unavailable != nil)
                .help(unavailable ?? String(localized: "Installs \(app.name) with \(offer.sourceName)", bundle: #bundle))
                .accessibilityLabel(localized("Install from \(offer.sourceName)"))
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var unavailableReason: String? {
        if model.activeOperation(for: app.id) != nil {
            return String(localized: "\(app.name) is busy", bundle: #bundle)
        }
        if let installedSource {
            let source = model.sourceName(of: installedSource)
            return String(
                localized: "\(app.name) is already installed from \(source). Uninstall it first to switch sources.",
                bundle: #bundle
            )
        }
        if model.externallyInstalled[app.id] != nil {
            return String(localized: "\(app.name) is already in your Applications folder.", bundle: #bundle)
        }
        if model.managerStatus[offer.sourceKind] == .unknown {
            return String(localized: "Checking for \(offer.sourceKind.displayName)…", bundle: #bundle)
        }
        if model.managerStatus[offer.sourceKind]?.isInstalled != true {
            return ProductSourcesText.requires(offer.sourceKind.displayName, expertMode: expertMode)
        }
        return nil
    }
}

/// Where a person finds the sources: Settings → Sources, or in expert mode, where Settings has no Sources pane, the
/// Homebrew page (package managers and sources).
enum ProductSourcesText {
    /// "Requires zerobrew. Install it in Settings → Sources." / "… on the Homebrew page."
    static func requires(_ manager: String, expertMode: Bool) -> String {
        expertMode
            ? String(localized: "Requires \(manager). Install it on the Homebrew page.", bundle: #bundle)
            : String(localized: "Requires \(manager). Install it in Settings → Sources.", bundle: #bundle)
    }

    /// Which source a new install uses.
    static func firstSource(expertMode: Bool) -> String {
        expertMode
            ? String(localized: "Hoppery uses the first source on the Homebrew page.", bundle: #bundle)
            : String(localized: "Hoppery uses the first source in Settings → Sources.", bundle: #bundle)
    }
}

#Preview("Details card") {
    let model = HopperyModel.preview(expertMode: true)
    return BrewPreviewPair(alignment: .topLeading) {
        HStack(alignment: .top, spacing: Theme.Spacing.xl) {
            ProductDetailsCard(
                app: SampleData.app("ghostty"),
                developer: ProductDeveloper(name: "Mitchell Hashimoto", linksDeveloper: true),
                githubRepository: URL(string: "https://github.com/ghostty-org/ghostty"), githubStars: 31_400,
                appStoreURL: URL(string: "macappstore://apps.apple.com/app/id1")
            )
            .frame(width: ProductLayout.sideWidth)
            ProductDetailsCard(app: SampleData.app("jq"), developer: ProductDeveloper(name: nil, linksDeveloper: false),
                               githubRepository: nil, githubStars: nil, appStoreURL: nil)
                .frame(width: ProductLayout.sideWidth)
        }
    }
    .frame(width: 1400, height: 560)
    .environment(model)
}
