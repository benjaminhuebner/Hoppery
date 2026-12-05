//
//  UninstallSheet.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 26.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// Confirms removing an app, optionally moving its settings and caches to the Trash; only items the package lists
/// start checked (`DeclaredLeftovers`). The red Uninstall is never the default button.
struct UninstallSheet: View {
    /// The installed (or manually installed) app to remove.
    let appID: AppID

    @EnvironmentModel private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let app = model.app(appID) {
            UninstallForm(app: app, removeDataByDefault: model.preferences.removeDataByDefault)
        } else {
            VStack(spacing: Theme.Spacing.l) {
                EmptyStateView(String(localized: "App Not Found", bundle: #bundle),
                               systemImage: "questionmark.app.dashed",
                               message: String(localized: "This app isn’t installed anymore.", bundle: #bundle))
                HStack {
                    Spacer()
                    Button(localized("Close")) { dismiss() }
                        .pillButton(.neutral, size: .large)
                        .keyboardShortcut(.cancelAction)
                }
            }
            .padding(Theme.Spacing.xl)
            .frame(width: 440, height: 280)
            .background(Color.brewSurfaceRaised)
        }
    }
}

// MARK: - Form

private struct UninstallForm: View {
    let app: CatalogApp

    @EnvironmentModel private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var removeData: Bool
    @State private var scan: LeftoverScan = .idle
    @State private var selection: Set<LeftoverItem.ID> = []
    @State private var showsItems = false

    init(app: CatalogApp, removeDataByDefault: Bool) {
        self.app = app
        _removeData = State(initialValue: removeDataByDefault)
    }

    var body: some View {
        let installed = model.installedPackage(for: app.id)
        let cleanup = packageCleanup
        let cleanupInfo = packageCleanupInfo(cleanup: cleanup, installed: installed)

        // The same frame as Installed's confirmation (`UninstallConfirmation`): one dialog for one action.
        VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
            HStack(alignment: .top, spacing: Theme.Spacing.l) {
                AppIconView(app: app, size: 56)
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text("Uninstall \(app.name)?", bundle: #bundle)
                        .panelTitle()
                    Text(explanation(installed: installed))
                        .font(Theme.Typography.body)
                        .foregroundStyle(.brewTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !isCommandLine {
                AppDataOptions(
                    appName: app.name,
                    removeData: $removeData.animation(Theme.Motion.resolve(Theme.Motion.smooth, reduceMotion: reduceMotion)),
                    scan: scan,
                    selection: $selection,
                    showsItems: $showsItems,
                    cleanup: cleanupInfo,
                    skipsPackageCleanup: installed != nil && !cleanup
                )
            }

            if model.preferences.expertMode, let command = expertCommand(cleanup: cleanup) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Command", bundle: #bundle).groupLabel()
                    Text(verbatim: "$ \(command)")
                        .font(Theme.Typography.code)
                        .foregroundStyle(.brewTextPrimary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, Theme.Spacing.m)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.brewFill, in: .rect(cornerRadius: Theme.Radius.image, style: .continuous))
                }
            }

            HStack(spacing: Theme.Spacing.m) {
                Spacer()
                Button(localized("Cancel"), role: .cancel) { dismiss() }
                    .pillButton(.neutral, size: .large)
                    .keyboardShortcut(.cancelAction)
                // Destructive, so never the default button: Return doesn't remove an app.
                Button(localized("Uninstall"), role: .destructive) {
                    uninstall(cleanup: cleanup)
                }
                .pillButton(.destructive, size: .large)
                .disabled(isScanning || model.installState(for: app.id).isBusy || !model.canUninstall(app.id))
            }
            .padding(.top, Theme.Spacing.xs)
        }
        .padding(Theme.Spacing.xl)
        .frame(width: 480)
        .background(Color.brewSurfaceRaised)
        .tint(.brewGold)
        // Read-only: finds the app's files so the option can say how much it frees.
        .task { await scanAppData() }
    }

    /// Command line tools get a plain confirmation: no app data, no scan.
    private var isCommandLine: Bool { model.uninstallsAsCommandLineTool(app) }

    private var wantsAppData: Bool { removeData && !isCommandLine }

    /// True until the app data list is ready, including the first frame before the scan starts: the Uninstall
    /// button must not run the package's cleanup for a list the user hasn't seen.
    private var isScanning: Bool {
        wantsAppData && !scan.isDone
    }

    /// What happens, in one line.
    private func explanation(installed: InstalledPackage?) -> String {
        if let installed {
            let sentence = model.removalSentence(for: app, installed: installed)
            guard isCommandLine else { return sentence }
            let others = String(localized: "Other tools that depend on it may stop working.", bundle: #bundle)
            return sentence + " " + others
        }
        if model.installState(for: app.id) == .installedExternally {
            return String(localized: "\(app.name) will be moved to the Trash.", bundle: #bundle)
        }
        return String(localized: "\(app.name) isn’t installed.", bundle: #bundle)
    }

    private var packageCleanup: Bool {
        model.usesPackageCleanup(for: app, removingData: removeData, scan: scan.result, selection: selection)
    }

    /// The package's own cleanup that runs on top of the checked items (Homebrew `--zap`).
    private func packageCleanupInfo(cleanup: Bool, installed: InstalledPackage?) -> PackageCleanupInfo? {
        guard cleanup, app.hasDeepUninstall, let installed else { return nil }
        return PackageCleanupInfo(
            sourceName: model.sourceName(of: installed.sourceID),
            appName: app.name,
            mayDeletePermanently: model.sourceKind(of: installed.sourceID) == .homebrew
        )
    }

    private func expertCommand(cleanup: Bool) -> String? {
        let action: PackageAction = cleanup ? .uninstallRemovingData : .uninstall
        return model.commandPreview(action, for: app.id)
    }

    private func scanAppData() async {
        guard !isCommandLine, !scan.isDone else { return }
        scan = .scanning
        let result = await model.scanLeftovers(for: app)
        guard !Task.isCancelled else { return }
        selection = result.owned
        withBrewAnimation(Theme.Motion.fade) {
            scan = .done(result, groups: LeftoverItem.grouped(result.items))
        }
    }

    private func uninstall(cleanup: Bool) {
        var leftovers: [LeftoverItem] = []
        if wantsAppData, let result = scan.result {
            leftovers = result.selected(selection)
        }
        let operation = model.uninstall(app.id, removeData: cleanup, leftovers: leftovers)
        // Nil also means the removal waits for the answer about a blocked package manager (Xcode's license): the
        // sheet asking it is up, and the removal runs once it's answered. That isn't a failure.
        if operation == nil, model.blockerRequest == nil {
            model.showBanner(String(localized: "\(app.name) isn’t installed anymore", bundle: #bundle), kind: .info)
        }
        dismiss()
    }
}

// MARK: - Package cleanup

/// The package's own cleanup that runs on top of the checked items: Homebrew's `--zap`.
struct PackageCleanupInfo {
    let sourceName: String
    let appName: String
    /// Homebrew's zap can remove files the checklist can't show, and some of them permanently.
    let mayDeletePermanently: Bool

    var alsoRuns: String {
        String(localized: "\(sourceName) also removes files it lists for \(appName). Some are deleted permanently.",
               bundle: #bundle)
    }
}

// MARK: - Previews

#Preview("Uninstall an app") {
    UninstallSheet(appID: .cask("firefox"))
        .environment(HopperyModel.preview())
}

#Preview("With app data, expert mode, dark") {
    let model = HopperyModel.preview(expertMode: true)
    model.preferences.removeDataByDefault = true
    return UninstallSheet(appID: .cask("iterm2"))
        .environment(model)
        .preferredColorScheme(.dark)
}

#Preview("Uninstall a command line tool") {
    UninstallSheet(appID: .formula("jq"))
        .environment(HopperyModel.preview(expertMode: true))
}
