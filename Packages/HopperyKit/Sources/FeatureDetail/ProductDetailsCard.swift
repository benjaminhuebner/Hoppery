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

/// The column beside the main column, as rows (label on the left, value on the right) divided by hairlines in one
/// box under the title, the way System Settings groups rows.
///
/// Everyone sees what helps them choose: Developer, Category, Website, Mac App Store. Expert mode adds the technical
/// facts: Source Code, License, Package, Added to Homebrew. Where the app comes from shows for everyone only when it
/// matters (a developer's source, or more than one source offers it); expert mode always shows it.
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
            Text("Details").sectionTitle()

            VStack(alignment: .leading, spacing: 0) {
                DividedRows {
                    // The developer stands in the header too; here it's the first fact, linked to their apps.
                    if let name = developer.name {
                        DetailRow("Developer") {
                            if developer.linksDeveloper {
                                NavigationLink(value: StoreRoute.developer(name)) {
                                    Text(name)
                                        .lineLimit(2)
                                }
                                .buttonStyle(.brewText)
                                .accessibilityLabel("Developer: \(name)")
                                .accessibilityHint("Shows more apps from \(name)")
                            } else {
                                Text(name)
                            }
                        }
                    }
                    // Every category the app is in (at most three), each linked to its page.
                    if !app.categories.isEmpty {
                        DetailRow(app.categories.count == 1 ? "Category" : "Categories") {
                            ForEach(app.categories.prefix(3)) { category in
                                NavigationLink(value: StoreRoute.category(category, kind: app.listedKind)) {
                                    Text(category.title)
                                        .lineLimit(1)
                                }
                                .buttonStyle(.brewText)
                                .accessibilityHint("Shows more apps in \(category.title)")
                            }
                        }
                    }
                    if let appStoreURL {
                        DetailRow("Mac App Store") {
                            Button {
                                openURL(appStoreURL)
                            } label: {
                                HStack(spacing: 3) {
                                    Text("View in App Store")
                                    Image(systemName: "arrow.up.forward")
                                        .font(.system(size: 10, weight: .semibold))
                                        .accessibilityHidden(true)
                                }
                            }
                            .buttonStyle(.brewText)
                            .help("Opens \(app.name) in the App Store")
                            .accessibilityHint("Opens the App Store")
                        }
                    }
                    if let homepage = app.homepage {
                        DetailRow("Website") {
                            GoldLink(homepage.displayHost, destination: homepage)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    // The technical facts are for expert mode.
                    if expert, let githubRepository {
                        DetailRow("Source Code") {
                            GoldLink(Self.repositoryName(githubRepository), destination: githubRepository)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            if let stars = starsText {
                                Text(stars).secondaryText()
                            }
                        }
                    } else if expert, app.isOpenSource == true, !hasLicenseFact {
                        // With a license, the facts row says "Open source" under it already.
                        DetailRow("Source Code") { Text("Open source") }
                    }
                    // The facts row has the license; only one it had to shorten ("MIT or Apache…", the first of two)
                    // is spelled out here. "GPL-3.0+" for "GPL-3.0-or-later" says the same and isn't repeated.
                    if expert, let license = trimmedLicense, ProductMetrics.shortLicenseLeavesOut(license) {
                        DetailRow("License") { Text(license) }
                    }
                    if expert {
                        DetailRow("Package") {
                            Text(verbatim: packageText)
                                .font(Theme.Typography.code)
                                .foregroundStyle(.brewTextPrimary)
                                .textSelection(.enabled)
                        }
                    }
                    if expert, let added = app.addedDate {
                        DetailRow("Added to Homebrew") {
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
        return githubStars == 1 ? "1 star on GitHub" : "\(Formatters.compactCount(githubStars)) stars on GitHub"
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
    private let label: String
    private let value: Value

    init(_ label: String, @ViewBuilder value: () -> Value) {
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
