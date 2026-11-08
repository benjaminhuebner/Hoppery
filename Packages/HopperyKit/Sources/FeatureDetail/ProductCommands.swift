//
//  ProductCommands.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.11.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// The exact commands Hoppery runs for this app (expert mode).
struct ProductCommands: View {
    let app: CatalogApp

    @EnvironmentModel private var model

    private struct Entry: Identifiable {
        let title: String
        let command: String
        var id: String { title }
    }

    var body: some View {
        let entries = makeEntries()
        if !entries.isEmpty {
            PageSection("Commands", subtitle: "What Hoppery runs") {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        if index > 0 { Divider() }
                        CommandLineRow(title: entry.title, command: entry.command)
                            .padding(.vertical, Theme.Spacing.rowPadding)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func makeEntries() -> [Entry] {
        var entries: [Entry] = []
        let state = model.installState(for: app.id)
        // Managed package: the commands for its source. Otherwise: the source Get would use.
        let offer: SourceOffer?
        let isInstalled: Bool
        if let pkg = model.installedPackage(for: app.id) {
            offer = SourceOffer(sourceID: pkg.sourceID, sourceKind: model.sourceKind(of: pkg.sourceID),
                                sourceName: model.sourceName(of: pkg.sourceID), token: pkg.token, kind: pkg.kind,
                                version: pkg.installedVersion)
            isInstalled = true
        } else {
            offer = model.installOffer(for: app) ?? app.offers.first
            isInstalled = false
        }
        if state == .installedExternally, app.kind == .cask, let adopt = model.commandPreview(.adopt, for: app.id) {
            entries.append(Entry(title: "Manage with Homebrew", command: adopt))
        }
        guard let offer, let backend = model.services.backends[offer.sourceKind] else { return entries }
        // "What Hoppery runs": for an app that isn't installed, the command Get runs on this Mac right now (a
        // reinstall for an app Homebrew still lists but that was moved to the Trash by hand).
        let install = isInstalled
            ? backend.commandPreview(.install, token: offer.token, kind: offer.kind)
            : backend.installCommandPreview(token: offer.token, kind: offer.kind)
        entries.append(Entry(title: "Install", command: install))
        entries.append(Entry(title: "Update", command: backend.commandPreview(.upgrade, token: offer.token, kind: offer.kind)))
        entries.append(Entry(title: "Uninstall", command: backend.commandPreview(.uninstall, token: offer.token, kind: offer.kind)))
        if offer.kind == .cask {
            entries.append(Entry(title: "Uninstall with data",
                                 command: backend.commandPreview(.uninstallRemovingData, token: offer.token, kind: offer.kind)))
        }
        return entries
    }
}

// MARK: - Command row

/// One command line with a copy button, for expert mode.
private struct CommandLineRow: View {
    let title: String
    let command: String

    @State private var didCopy = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.m) {
            Text(title)
                .secondaryText()
                .frame(width: 140, alignment: .leading)
            Text(verbatim: command)
                .font(Theme.Typography.code)
                .foregroundStyle(.brewTextPrimary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                Clipboard.copy(command)
                withBrewAnimation(Theme.Motion.fade) { didCopy = true }
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    withBrewAnimation(Theme.Motion.fade) { didCopy = false }
                }
            } label: {
                Label(didCopy ? "Copied" : "Copy", systemImage: didCopy ? "checkmark" : "doc.on.doc")
                    .labelStyle(.iconOnly)
                    .contentTransition(.opacity)
            }
            .buttonStyle(.brewText(.secondary))
            .help("Copy command")
            .accessibilityLabel("Copy \(title.lowercased()) command")
        }
    }
}

#Preview("Commands") {
    BrewPreviewPair(alignment: .topLeading) {
        ProductCommands(app: SampleData.app("firefox"))
    }
    .frame(width: 1400, height: 320)
    .environment(HopperyModel.preview(expertMode: true))
}
