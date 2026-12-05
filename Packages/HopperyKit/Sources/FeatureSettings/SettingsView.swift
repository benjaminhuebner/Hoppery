//
//  SettingsView.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 30.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// The panes of the Settings window.
enum SettingsTab: String {
    case general, updates, permissions, sources, advanced

    var title: String {
        switch self {
        case .general: String(localized: "General", bundle: #bundle)
        case .updates: String(localized: "Updates", bundle: #bundle)
        case .permissions: String(localized: "Permissions", bundle: #bundle)
        case .sources: String(localized: "Sources", bundle: #bundle)
        case .advanced: String(localized: "Advanced", bundle: #bundle)
        }
    }

    var systemImage: String {
        switch self {
        case .general: "gearshape"
        case .updates: "arrow.down.circle"
        case .permissions: "lock.shield"
        case .sources: "shippingbox"
        case .advanced: "gearshape.2"
        }
    }

    /// The user defaults key of the selected pane.
    static let storageKey = "Hoppery.settingsTab"
}

/// The content of the `Settings` scene: one grouped `Form` per pane. It reopens on the pane it showed last; a saved
/// pane that isn't shown falls back to General. Expects the model in the environment.
public struct SettingsView: View {
    @AppStorage(SettingsTab.storageKey) private var selection: SettingsTab = .general
    @EnvironmentModel private var model

    public init() {}

    public var body: some View {
        // In expert mode the sources are on the Homebrew page.
        let showsSources = !model.preferences.expertMode
        TabView(selection: Binding(
            get: { !showsSources && selection == .sources ? .general : selection },
            set: { selection = $0 }
        )) {
            Tab(SettingsTab.general.title, systemImage: SettingsTab.general.systemImage, value: .general) {
                GeneralSettingsView().settingsPane()
            }
            Tab(SettingsTab.updates.title, systemImage: SettingsTab.updates.systemImage, value: .updates) {
                UpdatesSettingsView().settingsPane()
            }
            Tab(SettingsTab.permissions.title, systemImage: SettingsTab.permissions.systemImage, value: .permissions) {
                PermissionsSettingsView().settingsPane()
            }
            if showsSources {
                Tab(SettingsTab.sources.title, systemImage: SettingsTab.sources.systemImage, value: .sources) {
                    SourcesSettingsView().settingsPane()
                }
            }
            Tab(SettingsTab.advanced.title, systemImage: SettingsTab.advanced.systemImage, value: .advanced) {
                AdvancedSettingsView().settingsPane()
            }
        }
        .frame(width: SettingsMetrics.width)
    }
}

/// Sizes the pane to its form's content height within `SettingsMetrics`, since a grouped `Form` has none of its own.
/// Only the content height counts: values that follow the pane's own frame (such as the scroll view's top inset)
/// feed back into the layout and loop.
private struct SettingsPaneSize: ViewModifier {
    private struct ScrollMetrics: Equatable {
        var content: CGFloat
        var bottom: CGFloat
    }

    @State private var metrics: ScrollMetrics?

    func body(content: Content) -> some View {
        let natural = metrics.map { ($0.content + $0.bottom).rounded() }
        let height = min(max(natural ?? SettingsMetrics.minHeight, SettingsMetrics.minHeight), SettingsMetrics.maxHeight)
        content
            .onScrollGeometryChange(for: ScrollMetrics.self) { geometry in
                ScrollMetrics(content: geometry.contentSize.height.rounded(),
                              bottom: geometry.contentInsets.bottom.rounded())
            } action: { _, new in
                // Small changes (a row's text) shouldn't make the window twitch.
                if let metrics, abs(metrics.content - new.content) <= 1, metrics.bottom == new.bottom { return }
                metrics = new
            }
            .frame(width: SettingsMetrics.width, height: height)
    }
}

enum SettingsMetrics {
    static let width: CGFloat = 560
    /// Panes grow with their content up to this height, then scroll.
    static let maxHeight: CGFloat = 680
    static let minHeight: CGFloat = 240
}

extension View {
    /// Fixed width, the content's height (capped, so long panes scroll).
    func settingsPane() -> some View {
        modifier(SettingsPaneSize())
    }

    /// Applied per toggle: a pane-wide tint would also turn button and menu labels gold, which has too little
    /// contrast on the form background.
    func goldSwitch() -> some View {
        tint(.brewGold)
    }
}

#Preview("Settings") {
    SettingsView()
        .environment(HopperyModel.preview())
        .frame(height: 560)
}

#Preview("Settings, dark") {
    SettingsView()
        .environment(HopperyModel.preview())
        .frame(height: 560)
        .preferredColorScheme(.dark)
}
