//
//  AppIconView.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 22.07.26.
//

import AppKit
import BrewCore
import SwiftUI
import UniformTypeIdentifiers

/// An app's icon at a given size.
///
/// Real icons are shown unmasked: macOS icons ship their own shape, padding and shadow. Only artwork that fills its
/// whole frame is put on the macOS icon grid (`ImageCache.icon`). An icon that loads within
/// `Theme.Motion.quickArrival` is simply there; a slower one gets a `brewFill` squircle and crossfades in over it.
/// Without an icon, macOS's generic application or Unix executable icon. Decorative for accessibility: the
/// surrounding row or card names the app.
///
/// ```swift
/// AppIconView(app: app, size: Theme.IconSize.card)
/// ```
public struct AppIconView: View {
    private enum Subject {
        case app(CatalogApp)
        case request(ArtworkRequest, isCommandLine: Bool)
    }

    private let subject: Subject
    private let size: CGFloat

    @EnvironmentModel private var model
    @Environment(\.displayScale) private var displayScale
    @State private var loaded: LoadedIcon?
    // The icon found in the cache when the view came into being, boxed: the body already drew it, and a state write
    // would be one more update pass for every icon a scrolling list creates. Holds it also when the cache lets go.
    @State private var held = HeldIcon()
    // The key whose icon has been loading for longer than `Theme.Motion.quickArrival`: its placeholder shows.
    @State private var slowKey: String?

    /// An installed app's own bundle icon wins over the web icon.
    public init(app: CatalogApp, size: CGFloat) {
        self.subject = .app(app)
        self.size = size
    }

    /// Icon for anything that isn't a catalog app, e.g. an installed package that left the catalog.
    public init(request: ArtworkRequest, isCommandLine: Bool = false, size: CGFloat) {
        self.subject = .request(request, isCommandLine: isCommandLine)
        self.size = size
    }

    public var body: some View {
        let key = cacheKey
        ZStack {
            if let image = image(for: key) {
                Image(cached: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .transition(.opacity)
            } else if showsFallback(for: key) {
                IconPlaceholder(size: size, symbol: fallbackSymbol)
                    .transition(.opacity)
            } else if slowKey == key {
                IconPlaceholder(size: size, symbol: nil)
                    .transition(.opacity)
            }
        }
        .frame(width: size, height: size)
        .task(id: key) { await load(key: key) }
        .task(id: key) { await showPlaceholderWhenSlow(key: key) }
        .accessibilityHidden(true)
    }

    // MARK: Subject

    private var appID: AppID {
        switch subject {
        case .app(let app): app.id
        case .request(let request, _): request.appID
        }
    }

    private var fallbackSymbol: String {
        switch subject {
        case .app(let app): app.isCommandLine ? "terminal" : "app"
        case .request(_, let isCommandLine): isCommandLine ? "terminal" : "app"
        }
    }

    // Part of the key, so the bundle's icon loads after an install.
    private var hasLocalBundle: Bool {
        switch subject {
        case .app(let app):
            model.installedPackage(for: app.id)?.appPath != nil || model.externallyInstalled[app.id] != nil
        case .request(let request, _):
            request.appPath != nil
        }
    }

    // The app and size, whether the icon comes from the installed bundle or the web.
    private var baseKey: String { "icon|\(appID.rawValue)|\(Int(size.rounded()))" }

    private var cacheKey: String { "\(baseKey)|\(hasLocalBundle ? "local" : "remote")" }

    private var request: ArtworkRequest {
        switch subject {
        case .app(let app): model.artworkRequest(for: app)
        case .request(let request, _): request
        }
    }

    // MARK: Loading

    private func image(for key: String) -> NSImage? {
        if let loaded, loaded.key == key { return loaded.image }
        if let icon = held.icon, icon.key == key { return icon.image }
        if let cached = ImageCache.shared.image(forKey: key) { return cached }
        // An install or uninstall changed only the local/remote part of the key: keep the icon we have until the
        // new one arrives, instead of blanking to the placeholder.
        if let loaded, loaded.base == baseKey { return loaded.image }
        if let icon = held.icon, icon.base == baseKey { return icon.image }
        return nil
    }

    private func showsFallback(for key: String) -> Bool {
        if let loaded, loaded.key == key { return loaded.image == nil }
        return ImageCache.shared.hasRecentFailure(forKey: key)
    }

    private func load(key: String) async {
        if let loaded, loaded.key == key, loaded.image != nil { return }
        let base = baseKey
        if let icon = held.icon, icon.key == key, icon.image != nil { return }
        if let cached = ImageCache.shared.image(forKey: key) {
            // Already on screen (the body reads the cache), so no state is written.
            held.icon = LoadedIcon(key: key, base: base, image: cached)
            return
        }
        let artwork = model.services.artwork
        let request = self.request
        let start = ContinuousClock.now
        // At least 2x, so an icon decoded on a 1x display stays sharp on a Retina screen.
        let image = await ImageCache.shared.icon(forKey: key, maxPixelSize: size * max(displayScale, 2)) {
            await artwork.iconData(for: request)
        }
        guard !Task.isCancelled else { return }
        withArrival(since: start) {
            loaded = LoadedIcon(key: key, base: base, image: image)
        }
    }

    private func showPlaceholderWhenSlow(key: String) async {
        guard image(for: key) == nil else { return }
        try? await Task.sleep(for: Theme.Motion.quickArrival)
        guard !Task.isCancelled, image(for: key) == nil, !showsFallback(for: key) else { return }
        withBrewAnimation(Theme.Motion.fade) { slowKey = key }
    }
}

private struct LoadedIcon {
    let key: String
    let base: String
    let image: NSImage?
}

/// An icon boxed so that setting it doesn't redraw the view (`AppIconView.held`).
@MainActor
private final class HeldIcon {
    var icon: LoadedIcon?
}

/// The neutral icon placeholder: a `brewFill` squircle on the icon grid, optionally with a symbol. For the symbols
/// "app" and "terminal", macOS's generic application and Unix executable icons instead.
private struct IconPlaceholder: View {
    let size: CGFloat
    var symbol: String?

    @MainActor private static let genericApp = NSWorkspace.shared.icon(for: .applicationBundle)
    @MainActor private static let genericTool = NSWorkspace.shared.icon(for: .unixExecutable)

    var body: some View {
        if symbol == "app" || symbol == "terminal" {
            Image(fixed: symbol == "app" ? Self.genericApp : Self.genericTool, side: size)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
        } else {
            squircle
        }
    }

    private var squircle: some View {
        let inner = size * Theme.IconSize.gridScale
        return RoundedRectangle(cornerRadius: Theme.Radius.icon(for: inner), style: .continuous)
            .fill(.brewFill)
            .frame(width: inner, height: inner)
            .overlay {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: inner * 0.42, weight: .regular))
                        .foregroundStyle(.brewTextTertiary)
                        .transition(.opacity)
                }
            }
            .frame(width: size, height: size)
    }
}

#Preview("App icons") {
    let model = HopperyModel.preview(expertMode: true)
    return BrewPreviewPair {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            HStack(spacing: Theme.Spacing.l) {
                IconPlaceholder(size: 64)
                IconPlaceholder(size: 64, symbol: "app")
                IconPlaceholder(size: 64, symbol: "terminal")
                AppIconView(app: SampleData.app("ghostty"), size: 64)
            }
            HStack(alignment: .bottom, spacing: Theme.Spacing.l) {
                AppIconView(app: SampleData.app("ghostty"), size: 112)
                AppIconView(app: SampleData.app("ghostty"), size: 48)
                AppIconView(app: SampleData.app("ghostty"), size: 32)
            }
            HStack(spacing: Theme.Spacing.l) {
                SourceIcon(kind: .zerobrew, size: 48)
                SourceIcon(kind: .homebrew, size: 48)
            }
        }
    }
    .frame(width: 760, height: 460)
    .environment(model)
}
