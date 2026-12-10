//
//  TapRow.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 05.11.26.
//

import AppKit
import BrewCore
import BrewDesign
import SwiftUI

/// A developer's source (a Homebrew tap) in Settings → Sources, with Show Apps, which opens its page in the main
/// window, and a menu to trust or remove it.
struct TapRow: View {
    let tap: HomebrewTap

    @EnvironmentModel private var model
    @Environment(\.openWindow) private var openWindow
    @State private var isConfirmingRemoval = false
    @State private var isConfirmingTrust = false
    @State private var removalBlocker: String?
    @State private var isWorking = false
    @State private var failure: String?

    private static let avatarSize: CGFloat = 28

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            SourceAvatar(tap: tap, size: Self.avatarSize)
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(verbatim: tap.name)
                    .lineLimit(1)
                Text(subtitle)
                    .captionText()
                    .lineLimit(1)
                if let failure {
                    Text(failure)
                        .captionText()
                        .lineLimit(3)
                        .textSelection(.enabled)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(verbatim: "\(tap.name), \(subtitle)\(failure.map { ", \($0)" } ?? "")"))
            Spacer(minLength: Theme.Spacing.s)
            if isWorking {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel(localized("Working on \(tap.name)"))
            }
            if hasContents {
                Button(localized("Show Apps"), action: showApps)
                    .controlSize(.small)
                    .help(localized("Shows what \(tap.name) offers in the Hoppery window"))
                    .accessibilityLabel(localized("Show apps from \(tap.name)"))
            }
            moreMenu
        }
        .padding(.vertical, Theme.Spacing.xxs)
        .contextMenu { menuItems }
        .confirmationDialog(Text("Remove “\(tap.name)”?", bundle: #bundle), isPresented: $isConfirmingRemoval) {
            Button(localized("Remove"), role: .destructive) { run { try await model.removeTap(tap.name) } }
            Button(localized("Cancel"), role: .cancel) {}
        } message: {
            Text("Its apps disappear from Hoppery.", bundle: #bundle)
        }
        .confirmationDialog(Text("Trust “\(tap.name)”?", bundle: #bundle), isPresented: $isConfirmingTrust) {
            Button(localized("Trust")) { run { try await model.trustTap(tap.name) } }
            Button(localized("Cancel"), role: .cancel) {}
        } message: {
            Text("Nobody reviewed it. Its apps could do anything on your Mac. Trust it only if you know who publishes it.",
                 bundle: #bundle)
        }
        .alert(Text("“\(tap.name)” Can’t Be Removed Yet", bundle: #bundle), isPresented: Binding(
            get: { removalBlocker != nil },
            set: { if !$0 { removalBlocker = nil } }
        )) {
            Button(localized("OK"), role: .cancel) {}
        } message: {
            Text(removalBlocker ?? "")
        }
    }

    // MARK: Text

    /// The same rule as the expert table's Show Apps.
    private var hasContents: Bool { tap.listedCaskTokens.count + tap.formulaNames.count > 0 }

    /// "1 app · Not trusted". This pane exists only outside expert mode, where the store has no command line tools, so
    /// a source with nothing else says "Command line tools only", never "No apps" next to Show Apps.
    private var subtitle: String {
        let summary: String
        if !tap.listedCaskTokens.isEmpty {
            summary = PackageKind.cask.noun(expert: false).count(tap.listedCaskTokens.count)
        } else if !tap.formulaNames.isEmpty {
            summary = String(localized: "Command line tools only", bundle: #bundle)
        } else {
            summary = String(localized: "No apps", bundle: #bundle)
        }
        var parts = [summary]
        if !tap.isTrusted { parts.append(String(localized: "Not trusted", bundle: #bundle)) }
        return parts.joined(separator: " · ")
    }

    // MARK: Controls

    private var moreMenu: some View {
        Menu {
            menuItems
        } label: {
            Label(localized("More"), systemImage: "ellipsis.circle")
                .labelStyle(.iconOnly)
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(.brewTextSecondary)
        .help(localized("More"))
        .accessibilityLabel(localized("More options for \(tap.name)"))
        .disabled(isWorking)
    }

    @ViewBuilder
    private var menuItems: some View {
        let isExpert = model.preferences.expertMode
        if hasContents {
            Button(localized("Show Apps"), action: showApps)
        }
        // Only web addresses (`HomebrewTap.webURL`): a remote could also be an ssh: or file: address.
        if let page = tap.webURL {
            Button(isExpert ? localized("Open Repository") : localized("Open Website")) { NSWorkspace.shared.open(page) }
        }
        Button(isExpert ? localized("Copy Tap Name") : localized("Copy Name")) { Clipboard.copy(tap.name) }
        Divider()
        if !tap.isTrusted {
            Button(localized("Trust…")) { isConfirmingTrust = true }
        }
        Button(localized("Remove…"), role: .destructive) { askToRemove() }
    }

    /// The Settings window can't push the tap's page itself, so the main window shows it.
    private func showApps() {
        model.requestTapApps(tap.name)
        openWindow(id: "main")
        NSApplication.shared.activate()
    }

    private func askToRemove() {
        if let blocker = model.tapRemovalBlocker([tap.name]) {
            removalBlocker = blocker
        } else {
            isConfirmingRemoval = true
        }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        failure = nil
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await work()
            } catch {
                guard !error.isCancellation else { return }
                failure = error.brewMessage
            }
        }
    }
}

#Preview("Taps") {
    Form {
        TapRow(tap: HomebrewTap(name: "openai/tools", remote: "https://github.com/openai/homebrew-tools",
                                isTrusted: false, formulaNames: ["openai/tools/tart", "openai/tools/softnet"],
                                caskTokens: ["openai/tools/openai"]))
        TapRow(tap: HomebrewTap(name: "cirruslabs/cli", remote: "https://github.com/cirruslabs/homebrew-cli",
                                isTrusted: true, formulaNames: ["cirruslabs/cli/cirrus"]))
    }
    .formStyle(.grouped)
    .frame(width: 560)
    .environment(HopperyModel.preview(expertMode: true))
}

#Preview("Taps, standard mode, dark") {
    Form {
        ForEach(SampleData.tapCatalog.taps) { TapRow(tap: $0) }
    }
    .formStyle(.grouped)
    .frame(width: 560)
    .environment(HopperyModel.preview())
    .preferredColorScheme(.dark)
}
