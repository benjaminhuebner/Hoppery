//
//  ScreenshotGallery.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 05.09.26.
//

import AppKit
import BrewCore
import SwiftUI
import os

/// The product page screenshots: a horizontal row of thumbnails (the whole screenshot on the `brewFill` stage, with a
/// hairline edge so white screenshots don't melt into the canvas) with round glass arrows on hover. Clicking one
/// opens the large viewer over the whole window.
///
/// It bleeds to the window edges: place it without horizontal padding; the row itself is inset by the page margin.
/// Every thumbnail reserves its frame, and once the row is on screen every thumbnail loads, so scrolling the row or
/// paging the viewer finds them ready.
///
/// ```swift
/// ScreenshotGallery(urls: rest, viewerURLs: all)
/// ```
public struct ScreenshotGallery: View {
    private let urls: [URL]
    private let viewerURLs: [URL]
    private let placeholders: [URL: RemoteImagePlaceholder]
    private let height: CGFloat
    private let contentMargin = Theme.Spacing.pageMargin

    @EnvironmentModel private var model
    @Environment(\.screenshotViewer) private var viewerHost
    @State private var scrolledID: URL?
    @State private var viewer: ScreenshotViewerState.Request?

    /// - Parameters:
    ///   - urls: the screenshots in the row (duplicates are dropped).
    ///   - viewerURLs: every screenshot the viewer pages through, when the row leaves one out; nil: the row's.
    ///   - placeholders: copies already loaded elsewhere on the page, so the viewer shows them at once. They win over
    ///     the row's own thumbnails.
    ///   - height: thumbnail height; the width is 16:10 of it.
    public init(
        urls: [URL], viewerURLs: [URL]? = nil, placeholders: [URL: RemoteImagePlaceholder] = [:], height: CGFloat = 292
    ) {
        var seen = Set<URL>()
        self.urls = urls.filter { seen.insert($0).inserted }
        var seenAll = Set<URL>()
        self.viewerURLs = (viewerURLs ?? urls).filter { seenAll.insert($0).inserted }
        self.placeholders = placeholders
        self.height = height
    }

    private var width: CGFloat { (height * 1.6).rounded() }

    // Twice the width, for Retina.
    private var thumbnailPixels: CGFloat { width * 2 }

    public var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: Theme.Spacing.itemGap) {
                ForEach(Array(urls.enumerated()), id: \.element) { position, url in
                    Button { open(url) } label: {
                        ArtworkView(url: thumbnailURL(url), contentMode: .fit, maxPixelSize: thumbnailPixels)
                            .frame(width: width, height: height)
                            .clipShape(.rect(cornerRadius: Theme.Radius.image, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: Theme.Radius.image, style: .continuous)
                                    .strokeBorder(Color.brewHairline, lineWidth: 1)
                            }
                            .hoverScope()
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.zoomIn)
                    .accessibilityLabel("Screenshot \(position + 1) of \(urls.count)")
                    .accessibilityHint("Opens a larger view")
                }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.never)
        .swipePaging(.viewAligned(step: width + Theme.Spacing.itemGap))
        .scrollPosition(id: $scrolledID, anchor: .leading)
        .contentMargins(.horizontal, contentMargin, for: .scrollContent)
        .frame(height: height)
        .hoverPaging(
            canGoBack: currentIndex > 0, canGoForward: currentIndex < urls.count - 1,
            inset: Theme.Spacing.pageMargin + 12, go: go
        )
        // Without a window to show it over (a preview), the viewer is a sheet.
        .sheet(item: $viewer) { request in
            ScreenshotViewer(request: request) { viewer = nil }
                .frame(minWidth: 860, idealWidth: 1180, minHeight: 600, idealHeight: 820)
        }
        .task(id: urls) { await preloadThumbnails() }
    }

    private var currentIndex: Int {
        scrolledID.flatMap { urls.firstIndex(of: $0) } ?? 0
    }

    /// A Mac App Store screenshot comes at the thumbnail's size instead of 2880 px.
    private func thumbnailURL(_ url: URL) -> URL {
        ScreenshotURL.sized(url, width: Int(thumbnailPixels.rounded(.up)))
    }

    private func open(_ url: URL) {
        let all = viewerURLs.contains(url) ? viewerURLs : urls
        // The row's thumbnails are what's on screen; a given copy is larger (the banner's) and wins.
        let row = Dictionary(uniqueKeysWithValues: urls.map { url in
            (url, RemoteImagePlaceholder(url: thumbnailURL(url), maxPixelSize: thumbnailPixels))
        })
        let request = ScreenshotViewerState.Request(
            urls: all,
            startIndex: all.firstIndex(of: url) ?? 0,
            placeholders: row.merging(placeholders) { _, given in given }
        )
        if let viewerHost {
            viewerHost.present(request)
        } else {
            viewer = request
        }
    }

    private func go(_ delta: Int) {
        let target = min(max(currentIndex + delta, 0), urls.count - 1)
        guard urls.indices.contains(target) else { return }
        withBrewAnimation(Theme.Motion.page) { scrolledID = urls[target] }
    }

    /// Loads every thumbnail in row order, sharing the loads of those already on screen.
    private func preloadThumbnails() async {
        let artwork = model.services.artwork
        let pixels = thumbnailPixels
        for url in urls.map(thumbnailURL) {
            guard !Task.isCancelled else { return }
            await ImageCache.shared.preload(url, maxPixelSize: pixels, artwork: artwork)
        }
    }
}

// MARK: - Presenting over the window

/// Shows the large screenshot viewer over the whole window. The window's root view owns one, puts it in the
/// environment (`screenshotViewer`) and lays `ScreenshotViewerOverlay` over its content; galleries then open the
/// viewer there instead of in a sheet.
@MainActor
@Observable
public final class ScreenshotViewerState {
    public struct Request: Identifiable, Equatable {
        public let id = UUID()
        public var urls: [URL]
        public var startIndex: Int
        /// The thumbnails already loaded, shown while a screenshot loads at full size and used in the viewer's strip.
        public var placeholders: [URL: RemoteImagePlaceholder]

        public init(urls: [URL], startIndex: Int, placeholders: [URL: RemoteImagePlaceholder] = [:]) {
            self.urls = urls
            self.startIndex = startIndex
            self.placeholders = placeholders
        }
    }

    public private(set) var request: Request?

    /// Whether the window's toolbar is hidden, so no page chrome stands over the viewer. The root view applies it
    /// with `NSToolbar.isVisible`, which keeps the traffic lights: SwiftUI's `.toolbarVisibility(.hidden, for:
    /// .windowToolbar)` hides the whole title bar. It turns on once the viewer has faded in and off before it fades
    /// out, so the page never lays out again under a half-opaque ground.
    public private(set) var hidesWindowToolbar = false

    public init() {}

    /// Opens the viewer over the window; the toolbar hides once it is in.
    public func present(_ request: Request) {
        let id = request.id
        #if DEBUG
        ViewerDebugLog.log.notice("opened")
        #endif
        withAnimation(Theme.Motion.resolve(Theme.Motion.fade, reduceMotion: Theme.Motion.isReduced)) {
            self.request = request
        } completion: { [weak self] in
            // Closed (or replaced) before the fade ended: leave the toolbar as it is.
            guard let self, self.request?.id == id else { return }
            self.hidesWindowToolbar = true
        }
    }

    /// Closes the viewer: the toolbar comes back first, and the viewer fades out on the next main-actor turn, once
    /// the page has laid out again under it.
    public func dismiss() {
        guard let id = request?.id else { return }
        #if DEBUG
        ViewerDebugLog.log.notice("closed")
        #endif
        hidesWindowToolbar = false
        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self, self.request?.id == id else { return }
            withAnimation(Theme.Motion.resolve(Theme.Motion.fade, reduceMotion: Theme.Motion.isReduced)) {
                self.request = nil
            }
        }
    }
}

#if DEBUG
/// Debug builds log when the viewer opens and closes, for checks where nothing can be captured. A Logger, not NSLog:
/// the system log redacts NSLog's text as "<private>".
private enum ViewerDebugLog {
    nonisolated static let log = Logger(subsystem: "com.benjaminhuebner.Hoppery.debug", category: "viewer")
}
#endif

// MARK: - Launch arguments

extension View {
    /// Debug builds: `-debugOpenViewer <n>` opens the viewer at screenshot n (1-based) once this view has its
    /// screenshots, and `-debugCloseViewer <seconds>` closes it that many seconds later (with
    /// `-debugCloseViewerVia menu|escape|command-w`, the way a user would). Once per launch.
    public func screenshotViewerLaunchArguments(
        urls: [URL], placeholders: [URL: RemoteImagePlaceholder] = [:]
    ) -> some View {
        #if DEBUG
        modifier(ScreenshotViewerLaunchArguments(urls: urls, placeholders: placeholders))
        #else
        self
        #endif
    }
}

#if DEBUG
private struct ScreenshotViewerLaunchArguments: ViewModifier {
    let urls: [URL]
    let placeholders: [URL: RemoteImagePlaceholder]

    @Environment(\.screenshotViewer) private var viewer

    @MainActor private static var didOpen = false

    func body(content: Content) -> some View {
        content.task(id: urls) {
            let defaults = UserDefaults.standard
            let position = defaults.integer(forKey: "debugOpenViewer")
            guard position > 0, !Self.didOpen, let viewer, !urls.isEmpty else { return }
            Self.didOpen = true
            // Let the page settle first.
            try? await Task.sleep(for: .milliseconds(600))
            viewer.present(.init(urls: urls, startIndex: min(position, urls.count) - 1, placeholders: placeholders))
            let closeAfter = defaults.double(forKey: "debugCloseViewer")
            guard closeAfter > 0 else { return }
            let via = defaults.string(forKey: "debugCloseViewerVia")
            // Not cancelled with the page: the close belongs to the launch, not to this view.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(closeAfter))
                if let via { Self.close(via: via) } else { viewer.dismiss() }
            }
        }
    }

    /// Closes the viewer the way a user would, inside this process (nothing is posted to the screen):
    /// - `menu`: `performClose:` along the window's responder chain, as File → Close Window sends it. It must close
    ///   the viewer, not the window.
    /// - `escape`: an Esc key-down sent to the window.
    /// - `command-w`: ⌘W offered to the window as a key equivalent, then to the main menu.
    private static func close(via: String) {
        let windows = NSApp.windows.filter(\.isVisible)
        guard let window = windows.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })
        else { return }
        let responder = window.firstResponder.map { String(describing: type(of: $0)) } ?? "none"
        NSLog("Hoppery debugCloseViewerVia %@: first responder %@", via, responder)
        switch via {
        case "menu":
            let handled = (window.firstResponder ?? window).tryToPerform(#selector(NSWindow.performClose(_:)), with: nil)
            NSLog("Hoppery debugCloseViewerVia menu: handled %d", handled ? 1 : 0)
        case "escape", "command-w":
            let isEscape = via == "escape"
            guard let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: isEscape ? [] : .command, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: isEscape ? "\u{1b}" : "w",
                charactersIgnoringModifiers: isEscape ? "\u{1b}" : "w", isARepeat: false, keyCode: isEscape ? 53 : 13
            ) else { return }
            if isEscape {
                window.sendEvent(event)
            } else if !window.performKeyEquivalent(with: event) {
                let handled = NSApp.mainMenu?.performKeyEquivalent(with: event) ?? false
                NSLog("Hoppery debugCloseViewerVia command-w: main menu handled %d", handled ? 1 : 0)
            }
        default:
            break
        }
    }
}
#endif

extension EnvironmentValues {
    /// Where galleries open the large screenshot viewer (nil: in a sheet).
    @Entry public var screenshotViewer: ScreenshotViewerState? = nil
}

/// The viewer over the whole window while one is open: lay it over the window's content, ignoring the safe area.
public struct ScreenshotViewerOverlay: View {
    private let state: ScreenshotViewerState

    public init(state: ScreenshotViewerState) {
        self.state = state
    }

    public var body: some View {
        ZStack {
            if let request = state.request {
                ScreenshotViewer(request: request) { state.dismiss() }
                    .id(request.id)
                    .transition(.opacity)
            }
        }
        .ignoresSafeArea()
    }
}

// MARK: - Viewer

/// The large screenshot viewer, a lightbox: one screenshot per page, each as large as the window allows, on an opaque
/// `brewLightbox` ground, with a count and a close button in the top bar, arrows at the sides and a thumbnail strip
/// along the bottom. Swipe or ← / → to page; the close button, Esc, Space, ⌘W and File → Close Window close the
/// viewer, never the window.
private struct ScreenshotViewer: View {
    let request: ScreenshotViewerState.Request
    let onClose: () -> Void

    // Scrolling sets it; the buttons and arrow keys scroll to it.
    @State private var current: URL?
    @State private var isIn = false
    // Asks the key responder to take the keyboard again after a click in the viewer.
    @State private var keyFocusRequest = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // The height of the window toolbar it stands in for; the traffic lights stay at its leading end.
    private static let barHeight: CGFloat = 52
    // The arrows sit in it and never cover the screenshot.
    private static let pagePadding: CGFloat = 80

    init(request: ScreenshotViewerState.Request, onClose: @escaping () -> Void) {
        self.request = request
        self.onClose = onClose
        let urls = request.urls
        self._current = State(initialValue: urls.indices.contains(request.startIndex) ? urls[request.startIndex] : urls.first)
    }

    private var urls: [URL] { request.urls }

    private var index: Int {
        current.flatMap { urls.firstIndex(of: $0) } ?? 0
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar

            pages
                .overlay {
                    HStack {
                        arrow("chevron.left", label: "Previous", enabled: index > 0) { step(-1) }
                        Spacer()
                        arrow("chevron.right", label: "Next", enabled: index < urls.count - 1) { step(1) }
                    }
                    .padding(.horizontal, 20)
                }

            if urls.count > 1 {
                ThumbnailStrip(urls: urls, placeholders: request.placeholders, index: index) { url in
                    withBrewAnimation(Theme.Motion.page) { current = url }
                    keyFocusRequest += 1
                }
            } else {
                Color.clear.frame(height: 20)
            }
        }
        .background {
            Color.brewLightbox
                .accessibilityHidden(true)
        }
        // An AppKit responder, so File → Close Window reaches it and closes the viewer instead of the window (which
        // would quit Hoppery).
        .background {
            ViewerKeyResponder(
                focusRequest: keyFocusRequest,
                onClose: onClose,
                onStep: step
            )
        }
        // ⌘W as a key: a view's shortcut wins over the menu's, also while the responder isn't first.
        .background {
            Button("Close Screenshots", action: onClose)
                .keyboardShortcut("w", modifiers: .command)
                .hidden()
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityLabel("Screenshots")
        .onAppear {
            withAnimation(Theme.Motion.resolve(Theme.Motion.smooth, reduceMotion: reduceMotion)) { isIn = true }
        }
    }

    // MARK: Top bar

    private var topBar: some View {
        ZStack {
            if urls.count > 1 {
                Text(verbatim: "\(index + 1) of \(urls.count)")
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Screenshot \(index + 1) of \(urls.count)")
            }
            HStack {
                Spacer()
                // It stands under the window's title bar, which would take its clicks.
                GlassCircleButton(systemImage: "xmark", label: "Close", diameter: 32, symbolSize: 13, action: onClose)
                    .clickableUnderTitleBar(onClose)
                    .help("Close (Esc)")
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.trailing, 16)
        }
        .frame(height: Self.barHeight)
    }

    // MARK: Pages

    private var pages: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(Array(urls.enumerated()), id: \.element) { position, url in
                        page(url)
                            .containerRelativeFrame(.horizontal)
                            .id(url)
                            .accessibilityElement(children: .contain)
                            .accessibilityLabel("Screenshot \(position + 1) of \(urls.count)")
                    }
                }
                .scrollTargetLayout()
            }
            .swipePaging(.paging)
            .scrollPosition(id: $current)
            .scrollIndicators(.never)
            .task {
                // The lazy row lays out its first page before it takes the starting position.
                guard let start = current, start != urls.first else { return }
                await Task.yield()
                proxy.scrollTo(start, anchor: .leading)
            }
        }
        // Only the picture moves: it grows from 96 % while the ground fades in (a crossfade with Reduce Motion).
        .scaleEffect(isIn || reduceMotion ? 1 : 0.96)
        .opacity(isIn ? 1 : 0)
    }

    /// One screenshot as large as the page allows (never past its own pixels). Until it has loaded at full size, the
    /// thumbnail stands in for it.
    private func page(_ url: URL) -> some View {
        RemoteImage(url: url, maxPixelSize: 3200, placeholder: request.placeholders[url]) { phase in
            switch phase {
            case .success(let image):
                // `NSImage.size` is half the pixel size (ImageCache decodes for 2x).
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .clipShape(.rect(cornerRadius: Theme.Radius.image, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: Theme.Radius.image, style: .continuous)
                            .strokeBorder(Color.brewHairline, lineWidth: 1)
                    }
                    .frame(maxWidth: image.size.width * 2, maxHeight: image.size.height * 2)
                    .contextMenu {
                        Button("Copy Image") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.writeObjects([image])
                        }
                    }
                    .transition(.opacity)
            case .empty:
                ProgressView()
                    .controlSize(.small)
                    .transition(.opacity)
            case .failure:
                VStack(spacing: Theme.Spacing.s) {
                    Image(systemName: "photo")
                        .font(.system(size: 28, weight: .regular))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                    Text("This screenshot couldn’t be loaded.")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, Self.pagePadding)
    }

    // MARK: Arrows

    private func arrow(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        GlassCircleButton(systemImage: symbol, label: label, diameter: 40, symbolSize: 15) {
            action()
            keyFocusRequest += 1
        }
        .opacity(enabled ? 1 : 0)
        .allowsHitTesting(enabled)
        .accessibilityHidden(!enabled)
        .animation(Theme.Motion.hover, value: enabled)
    }

    private func step(_ delta: Int) {
        let target = min(max(index + delta, 0), urls.count - 1)
        guard target != index, urls.indices.contains(target) else { return }
        withBrewAnimation(Theme.Motion.page) { current = urls[target] }
    }
}

// MARK: - Thumbnail strip

/// The screenshots as thumbnails along the bottom, the shown one at full strength, the others dimmed. Each is the
/// gallery's copy (already in the cache), else a small rendition, never the original.
private struct ThumbnailStrip: View {
    let urls: [URL]
    let placeholders: [URL: RemoteImagePlaceholder]
    let index: Int
    let select: (URL) -> Void

    static let size = CGSize(width: 90, height: 56)
    // Room around the row, so the scroll view doesn't clip the focus ring.
    private static let ringOutset: CGFloat = 3

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: Theme.Spacing.s) {
                    ForEach(Array(urls.enumerated()), id: \.element) { position, url in
                        StripThumbnail(
                            source: source(for: url),
                            isOn: position == index,
                            label: "Screenshot \(position + 1) of \(urls.count)"
                        ) { select(url) }
                        .id(url)
                    }
                }
                .padding(Self.ringOutset)
                .padding(.horizontal, Theme.Spacing.xl)
            }
            .scrollIndicators(.never)
            .defaultScrollAnchor(.center, for: .alignment)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onChange(of: index) { _, position in
                guard urls.indices.contains(position) else { return }
                withBrewAnimation(Theme.Motion.smooth) { proxy.scrollTo(urls[position], anchor: .center) }
            }
        }
        .frame(height: Self.size.height + 2 * Self.ringOutset)
        .padding(.top, 16 - Self.ringOutset)
        .padding(.bottom, 20 - Self.ringOutset)
    }

    private func source(for url: URL) -> RemoteImagePlaceholder {
        placeholders[url] ?? RemoteImagePlaceholder(url: ScreenshotURL.sized(url, width: 160), maxPixelSize: 160)
    }
}

private struct StripThumbnail: View {
    let source: RemoteImagePlaceholder
    let isOn: Bool
    let label: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            RemoteImage(url: source.url, maxPixelSize: source.maxPixelSize) { phase in
                if case .success(let image) = phase {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Color.primary.opacity(0.06)
                }
            }
            .frame(width: ThumbnailStrip.size.width, height: ThumbnailStrip.size.height)
            .clipShape(.rect(cornerRadius: Theme.Radius.thumb, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.Radius.thumb, style: .continuous)
                    .strokeBorder(Color.brewHairline, lineWidth: 1)
            }
            .opacity(isOn ? 1 : (isHovered ? 0.75 : 0.45))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(Theme.Motion.hover, value: isHovered)
        .animation(Theme.Motion.smooth, value: isOn)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - Keyboard

/// An invisible AppKit view that takes the keyboard while the viewer is open: ← / → page, Esc and Space close, and
/// `performClose:` (File → Close Window, ⌘W) closes the viewer, not the window behind it. It becomes first responder
/// when it joins the window and when the viewer asks (after a click on a button in it), nothing else, so it can't
/// loop.
private struct ViewerKeyResponder: NSViewRepresentable {
    let focusRequest: Int
    let onClose: () -> Void
    let onStep: (Int) -> Void

    func makeNSView(context: Context) -> ResponderView {
        let view = ResponderView()
        view.onClose = onClose
        view.onStep = onStep
        return view
    }

    func updateNSView(_ view: ResponderView, context: Context) {
        view.onClose = onClose
        view.onStep = onStep
        if view.focusRequest != focusRequest {
            view.focusRequest = focusRequest
            view.takeKeyboard()
        }
    }

    static func dismantleNSView(_ view: ResponderView, coordinator: ()) {
        view.giveUpKeyboard()
    }

    final class ResponderView: NSView {
        var onClose: () -> Void = {}
        var onStep: (Int) -> Void = { _ in }
        var focusRequest = 0

        override var acceptsFirstResponder: Bool { true }

        override init(frame: NSRect) {
            super.init(frame: frame)
            #if DEBUG
            // Lets an accessibility check see that this view has the keyboard (AXFocusedUIElement).
            setAccessibilityElement(true)
            setAccessibilityRole(.group)
            setAccessibilityLabel("Screenshot viewer keyboard")
            #else
            setAccessibilityElement(false)
            #endif
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        // Clicks go to the viewer's SwiftUI content, never to this view.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { takeKeyboard() }
        }

        // On the next turn, after SwiftUI's own focus pass for the same update.
        func takeKeyboard() {
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window, window.firstResponder !== self else { return }
                window.makeFirstResponder(self)
            }
        }

        func giveUpKeyboard() {
            if let window, window.firstResponder === self {
                window.makeFirstResponder(nil)
            }
        }

        override func keyDown(with event: NSEvent) {
            switch event.keyCode {
            case 123: onStep(-1) // ←
            case 124: onStep(1) // →
            case 49: onClose() // Space, like Quick Look
            case 53: onClose() // Esc
            default: super.keyDown(with: event)
            }
        }

        override func cancelOperation(_ sender: Any?) {
            onClose()
        }

        // File → Close Window and ⌘W send `performClose:` along the responder chain, which reaches this view first.
        @objc func performClose(_ sender: Any?) {
            onClose()
        }
    }
}

#Preview("Screenshot gallery") {
    let urls = (1...4).map { URL(string: "https://example.com/shot\($0).png")! }
    return BrewPreviewPair(padding: 0) {
        ScreenshotGallery(urls: urls, height: 180)
            .padding(.vertical, Theme.Spacing.xl)
    }
    .frame(width: 1100, height: 260)
    .environment(HopperyModel.preview())
}
