//
//  ProductInformation.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// What getting a command line tool also installs (Homebrew's dependencies), under the title "Also Installs".
struct ProductInformation: View {
    let app: CatalogApp

    var body: some View {
        if !app.dependencies.isEmpty {
            PageSection(String(localized: "Also Installs", bundle: #bundle)) {
                DependencyList(dependencies: app.dependencies)
            }
        }
    }
}

/// A labeled value: the label above the value. Used by the sources in the Details card.
struct InfoCell<Value: View>: View {
    private let label: LocalizedStringResource
    private let help: String?
    private let value: Value

    /// - Parameters:
    ///   - label: what the value is.
    ///   - help: a tooltip on the label that explains it, instead of a paragraph under it.
    init(_ label: LocalizedStringResource, help: String? = nil, @ViewBuilder value: () -> Value) {
        self.label = label
        self.help = help
        self.value = value()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let help {
                Text(label)
                    .secondaryText()
                    .help(help)
            } else {
                Text(label)
                    .secondaryText()
            }
            VStack(alignment: .leading, spacing: 2) {
                value
            }
            .font(Theme.Typography.body)
            .foregroundStyle(.brewTextPrimary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

/// Formula dependencies, the first twelve shown with Show All for the rest. Dependencies in the catalog link to their
/// own page.
private struct DependencyList: View {
    let dependencies: [String]

    @EnvironmentModel private var model
    @State private var showsAll = false

    private static let shownFirst = 12
    private let columns = [GridItem(.adaptive(minimum: 140), spacing: Theme.Spacing.m, alignment: .leading)]

    var body: some View {
        let shown = showsAll ? dependencies : Array(dependencies.prefix(Self.shownFirst))
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            LazyVGrid(columns: columns, alignment: .leading, spacing: Theme.Spacing.s) {
                ForEach(shown, id: \.self) { name in
                    let id = AppID.formula(name)
                    if model.app(id) != nil {
                        NavigationLink(value: id) {
                            Text(verbatim: name)
                                .font(Theme.Typography.code)
                        }
                        .buttonStyle(.brewText)
                    } else {
                        Text(verbatim: name)
                            .font(Theme.Typography.code)
                            .foregroundStyle(.brewTextSecondary)
                            .textSelection(.enabled)
                    }
                }
            }
            if dependencies.count > Self.shownFirst {
                Button(showsAll ? localized("Show Fewer") : localized("Show All \(dependencies.count)")) {
                    withBrewAnimation { showsAll.toggle() }
                }
                .buttonStyle(.brewText)
            }
        }
        .frame(maxWidth: ProductLayout.textWidth, alignment: .leading)
    }
}

#Preview("Information") {
    let model = HopperyModel.preview(expertMode: true)
    return BrewPreviewPair(alignment: .topLeading) {
        VStack(alignment: .leading, spacing: Theme.Spacing.groupGap) {
            ProductInformation(app: SampleData.app("ghostty"))
            ProductInformation(app: SampleData.app("jq"))
        }
    }
    .frame(width: 1300, height: 420)
    .environment(model)
}
