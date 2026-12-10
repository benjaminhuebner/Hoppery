//
//  SourceAppsView.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 06.11.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// A developer's source (a third-party Homebrew tap): the header (its picture, name, what it is, what it offers and
/// where it lives), one trust row while it isn't trusted, then its apps and its command line tools as two sections,
/// A–Z. Outside expert mode it never says "tap".
struct SourceAppsView: View {
    private let tapName: String

    @EnvironmentModel private var model

    init(tap: String) {
        self.tapName = tap
    }

    var body: some View {
        VStack(spacing: 0) {
            if let tap = model.tapCatalog.tap(named: tapName) {
                StorePage(windowTitle: tap.name) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                        SourceHeader(tap: tap)
                        if !tap.isTrusted {
                            TrustRow(tap: tap)
                        }
                    }
                } content: {
                    SourceAppList(tap: tap)
                }
            } else {
                EmptyStateView(String(localized: "Source Not Found", bundle: #bundle), systemImage: "shippingbox",
                               message: String(localized: "It may have been removed.", bundle: #bundle,
                                               comment: "“It” is a developer’s source."))
                    .storePageChrome(String(localized: "Source", bundle: #bundle))
            }
        }
    }
}

// MARK: - Header

/// The source's picture (the GitHub owner's, else a glyph), then the name as the page title, what the source is, and
/// its facts line. The same layout as `PageHeader`, which takes only plain text (this header has a link).
private struct SourceHeader: View {
    let tap: HomebrewTap

    @EnvironmentModel private var model

    private var summary: String {
        let expert = model.preferences.expertMode
        if tap.isOfficial {
            return expert
                ? String(localized: "One of Homebrew’s own taps.", bundle: #bundle)
                : String(localized: "One of Homebrew’s own sources.", bundle: #bundle)
        }
        return expert
            ? String(localized: "A third-party tap. Neither Homebrew nor Hoppery reviews it.", bundle: #bundle)
            : String(localized: "A developer’s source you added. Neither Homebrew nor Hoppery reviews its apps.",
                     bundle: #bundle)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            SourceAvatar(tap: tap, size: 72)
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text(verbatim: tap.name)
                    .pageTitle()
                    .lineLimit(1)
                Text(summary)
                    .pageSubtitle()
                    .lineLimit(1)
                    .frame(maxWidth: Theme.textWidth, alignment: .leading)
                SourceFacts(tap: tap)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What the source offers on one secondary line with its web page as a link ("1 app · 5 command line tools ·
/// github.com"); in expert mode the git address under it, unless it is that page.
private struct SourceFacts: View {
    let tap: HomebrewTap

    @EnvironmentModel private var model

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(facts)
                    .secondaryText()
                // Only https pages (`HomebrewTap.webURL`): a remote could also be an ssh: or file: address.
                if let page = tap.webURL {
                    Text(verbatim: " · ")
                        .secondaryText()
                        .accessibilityHidden(true)
                    Link(page.host() ?? String(localized: "Website", bundle: #bundle), destination: page)
                        .buttonStyle(.brewText)
                        .help(page.absoluteString)
                }
            }
            .lineLimit(1)
            if model.preferences.expertMode, let remote = tap.remote, !Self.isSameAddress(remote, tap.webURL) {
                Text(verbatim: remote)
                    .font(Theme.Typography.code)
                    .foregroundStyle(.brewTextSecondary)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
    }

    /// "1 app", in expert mode "1 cask · 5 formulae", or "No apps yet". Formulae are counted only in expert mode,
    /// where the page lists them; a source with nothing else says "Command line tools only" otherwise.
    private var facts: String {
        let preferences = model.preferences
        var items: [String] = []
        if !tap.listedCaskTokens.isEmpty { items.append(preferences.noun(for: .cask).count(tap.listedCaskTokens.count)) }
        if preferences.showCommandLineTools, !tap.formulaNames.isEmpty {
            items.append(preferences.noun(for: .formula).count(tap.formulaNames.count))
        }
        if items.isEmpty {
            return tap.formulaNames.isEmpty
                ? String(localized: "No apps yet", bundle: #bundle)
                : String(localized: "Command line tools only", bundle: #bundle)
        }
        return items.joined(separator: " · ")
    }

    /// Whether the git remote is the web page the link already shows ("https://github.com/openai/homebrew-tools", with
    /// or without ".git" or a trailing slash).
    private static func isSameAddress(_ remote: String, _ page: URL?) -> Bool {
        guard let page else { return false }
        func normalized(_ address: String) -> String {
            var text = address.lowercased()
            while text.hasSuffix("/") { text.removeLast() }
            if text.hasSuffix(".git") { text.removeLast(4) }
            return text
        }
        return normalized(remote) == normalized(page.absoluteString)
    }
}

/// The one place the page speaks of trust: a warning symbol, one line, and "Trust…", which asks the same question as
/// Settings → Sources and then trusts the source (`brew trust`). Once the source is trusted the row is gone.
private struct TrustRow: View {
    let tap: HomebrewTap

    @EnvironmentModel private var model
    @State private var isConfirming = false
    @State private var isTrusting = false

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.s) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(.brewTextSecondary)
                .accessibilityHidden(true)
            Text("Not trusted yet. Some apps show only their names until you trust this source.", bundle: #bundle)
                .secondaryText()
                .fixedSize(horizontal: false, vertical: true)
            if isTrusting {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel(localized("Trusting \(tap.name)…"))
            }
            Button(localized("Trust…")) { isConfirming = true }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isTrusting)
        }
        .confirmationDialog(Text("Trust “\(tap.name)”?", bundle: #bundle), isPresented: $isConfirming) {
            Button(localized("Trust")) { trust() }
            Button(localized("Cancel"), role: .cancel) {}
        } message: {
            Text("Nobody reviewed it. Its apps could do anything on your Mac. Trust it only if you know who publishes it.",
                 bundle: #bundle, comment: "“It” is a developer’s source.")
        }
    }

    private func trust() {
        isTrusting = true
        Task {
            defer { isTrusting = false }
            do {
                try await model.trustTap(tap.name)
            } catch {
                guard !error.isCancellation else { return }
                model.showBanner(error.brewMessage, kind: .problem)
            }
        }
    }
}

// MARK: - Apps

/// The source's casks and formulae, A–Z, each kind under its own heading with its count, a hairline between them.
/// Outside expert mode only the apps (`HopperyModel.isVisible`), under "Apps".
private struct SourceAppList: View {
    let tap: HomebrewTap

    @EnvironmentModel private var model
    @State private var list: SourceListing?

    var body: some View {
        let key = ListingKey(stamp: CatalogStamp(model), tap: tap.name)
        ZStack(alignment: .topLeading) {
            if model.snapshot.isEmpty {
                SourceCatalogStatus()
            } else if let list, !(list.isEmpty && loadingText(stale: list.key != key) != nil) {
                Group {
                    if list.isEmpty {
                        SourceEmptyState(tap: tap)
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            DividedSections {
                                ForEach(PackageKind.allCases, id: \.self) { kind in
                                    let packages = list.packages(of: kind)
                                    if !packages.isEmpty {
                                        PageSection(model.preferences.noun(for: kind).pluralTitle, count: packages.count) {
                                            AppRows(packages)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            } else {
                LoadingStateView(list.flatMap { loadingText(stale: $0.key != key) }
                                    ?? String(localized: "Loading…", bundle: #bundle),
                                 layout: .list(rows: 6))
            }
        }
        // No fade when the list arrives: a list fading in while its page is pushed reads as apps flying in.
        .task(id: key) { await load(key) }
    }

    /// Shown instead of the empty state while the list may still fill in: expert mode was just turned on and the
    /// catalog is being rebuilt with the formulae, or the catalog changed and the list is being rebuilt from it.
    /// `nil` when the list really is empty.
    private func loadingText(stale: Bool) -> String? {
        if model.isLoadingFormulae, !tap.formulaNames.isEmpty {
            return String(localized: "Loading formulae…", bundle: #bundle)
        }
        return stale ? String(localized: "Loading…", bundle: #bundle) : nil
    }

    private func load(_ key: ListingKey) async {
        guard !model.snapshot.isEmpty else { return }
        let name = key.tap
        let offered = model.snapshot.apps.values.filter { $0.id.tap == name && model.isVisible($0) }
        let sorted = await CatalogSorting.byName(Array(offered))
        guard !Task.isCancelled else { return }
        list = SourceListing(key: key, packages: Dictionary(grouping: sorted, by: \.listedKind))
    }
}

private struct SourceListing {
    /// The catalog and tap the list was built for; a different key means it's being rebuilt.
    let key: ListingKey
    /// What the source offers on each side of the store, A–Z (the formulae's only in expert mode).
    let packages: [PackageKind: [CatalogApp]]

    var isEmpty: Bool { packages.isEmpty }

    func packages(of kind: PackageKind) -> [CatalogApp] { packages[kind] ?? [] }
}

private struct ListingKey: Hashable {
    let stamp: CatalogStamp
    let tap: String
}

private struct SourceCatalogStatus: View {
    @EnvironmentModel private var model

    var body: some View {
        VStack {
            if case .failed(let message) = model.catalogPhase {
                CatalogErrorView(message: message)
            } else {
                LoadingStateView(String(localized: "Loading apps…", bundle: #bundle), layout: .list(rows: 6))
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct SourceEmptyState: View {
    let tap: HomebrewTap

    @EnvironmentModel private var model

    var body: some View {
        if tap.listedCaskTokens.isEmpty, !tap.formulaNames.isEmpty, !model.preferences.showCommandLineTools {
            ExpertModeRequiredState(String(
                localized: "This source offers command line tools, which are part of expert mode.", bundle: #bundle
            ))
        } else {
            EmptyStateView(String(localized: "No Apps Yet", bundle: #bundle), systemImage: "shippingbox",
                           message: String(localized: "This source doesn’t offer any apps right now.", bundle: #bundle))
        }
    }
}

#Preview("Source") {
    NavigationStack {
        SourceAppsView(tap: "acme/apps")
    }
    .frame(width: 1000, height: 560)
    .environment(HopperyModel.preview(taps: true))
}

#Preview("Source, not trusted, expert mode, dark") {
    NavigationStack {
        SourceAppsView(tap: "openai/tools")
    }
    .frame(width: 900, height: 520)
    .environment(HopperyModel.preview(expertMode: true, taps: true))
    .preferredColorScheme(.dark)
}

#Preview("Source: missing") {
    NavigationStack {
        SourceAppsView(tap: "acme/gone")
    }
    .frame(width: 800, height: 400)
    .environment(HopperyModel.preview())
}
