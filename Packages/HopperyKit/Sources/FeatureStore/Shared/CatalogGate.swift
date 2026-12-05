//
//  CatalogGate.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 02.08.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// Shows `content` once the catalog snapshot has apps the current settings can show. Until then the page keeps its
/// title and shows `placeholder` (shaped like the page) while loading, or a designed error with "Try Again".
struct CatalogGate<Placeholder: View, Content: View>: View {
    private let title: String
    private let placeholder: Placeholder
    private let content: Content

    @EnvironmentModel private var model

    init(title: String, @ViewBuilder placeholder: () -> Placeholder, @ViewBuilder content: () -> Content) {
        self.title = title
        self.placeholder = placeholder()
        self.content = content()
    }

    var body: some View {
        let state = gateState
        ZStack {
            switch state {
            case .loading:
                StorePage(title: title) {
                    placeholder
                }
                .transition(.opacity)
            case .failed(let message):
                CatalogErrorView(message: message)
                    .storePageChrome(title)
                    .transition(.opacity)
            case .nothingVisible:
                NoVisibleAppsView()
                    .storePageChrome(title)
                    .transition(.opacity)
            case .content:
                content
                    .transition(.opacity)
            }
        }
        .brewAnimation(Theme.Motion.fade, value: state)
    }

    private var gateState: GateState {
        if model.snapshot.isEmpty {
            switch model.catalogPhase {
            case .failed(let message): return .failed(message)
            case .loaded: return .nothingVisible
            case .idle, .loading: return .loading
            }
        }
        // A full snapshot can still have nothing to show: a turned-off zerobrew's packages and hidden command line
        // tools stay in it.
        let hasVisibleApps = model.snapshot.apps.values.contains(where: model.isVisible)
        return model.catalogPhase != .loaded || hasVisibleApps ? .content : .nothingVisible
    }

    private enum GateState: Hashable {
        case loading, failed(String), nothingVisible, content
    }
}

extension CatalogGate where Placeholder == LoadingStateView {
    /// A gate whose loading placeholder is one of the standard layouts.
    init(title: String, loading layout: LoadingStateView.Layout = .list(rows: 8), @ViewBuilder content: () -> Content) {
        self.init(title: title, placeholder: {
            LoadingStateView(String(localized: "Loading apps…", bundle: #bundle), layout: layout)
        }, content: content)
    }
}

/// "Couldn’t Load Apps" with "Try Again", which reloads the catalog.
struct CatalogErrorView: View {
    let message: String

    @EnvironmentModel private var model

    var body: some View {
        ErrorStateView(title: String(localized: "Couldn’t Load Apps", bundle: #bundle), message: message) {
            await model.refreshCatalog(policy: .reload)
        }
    }
}

/// The catalog loaded, but nothing in it can be shown: either it's being merged again after zerobrew or the command
/// line tools were turned on or off (it waits for the new snapshot), or the sources returned nothing (Try Again).
private struct NoVisibleAppsView: View {
    @EnvironmentModel private var model
    /// The settings and the snapshot current when they last changed; a newer snapshot for the same settings means
    /// the re-merge finished.
    @State private var waitStart: WaitStart?
    /// Settings for which no new snapshot arrived in time.
    @State private var gaveUpOn: SettingsKey?

    var body: some View {
        let settings = SettingsKey(zerobrew: model.source(.zerobrew)?.isEnabled == true,
                                   commandLine: model.preferences.showCommandLineTools)
        // An empty store right after a setting changed means the merge hasn't caught up yet.
        let isWaiting = gaveUpOn != settings
            && (waitStart?.settings != settings || waitStart?.generatedAt == model.snapshot.generatedAt)

        VStack {
            if isWaiting {
                LoadingStateView(String(localized: "Loading apps…", bundle: #bundle), layout: .list(rows: 6))
                    .padding(Theme.Spacing.pageMargin)
                Spacer(minLength: 0)
            } else {
                ErrorStateView(
                    title: String(localized: "No Apps to Show", bundle: #bundle),
                    message: String(localized: "Check your internet connection and try again.", bundle: #bundle)
                ) {
                    await model.refreshCatalog(policy: .reload)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: settings) {
            waitStart = WaitStart(settings: settings, generatedAt: model.snapshot.generatedAt)
            // A merge that downloads the formula index can take a while; stop waiting if no new snapshot arrives.
            try? await Task.sleep(for: .seconds(30))
            if !Task.isCancelled { gaveUpOn = settings }
        }
    }

    private struct SettingsKey: Hashable {
        let zerobrew: Bool
        let commandLine: Bool
    }

    private struct WaitStart: Equatable {
        let settings: SettingsKey
        let generatedAt: Date
    }
}

#Preview("Catalog loading, dark") {
    NavigationStack {
        CatalogGate(title: "Charts", loading: .list(rows: 6)) {
            Text(verbatim: "Never shown")
        }
    }
    .frame(width: 900, height: 500)
    .environment(HopperyModel.previewFirstLaunch())
    .preferredColorScheme(.dark)
}
