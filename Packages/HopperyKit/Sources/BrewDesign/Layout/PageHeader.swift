//
//  PageHeader.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 27.07.26.
//

import BrewCore
import SwiftUI

// MARK: - Title line alignment

extension VerticalAlignment {
    /// The center line of a page title. `PageHeader` centers its trailing controls on it, so a pill sits level with
    /// the title, not with the title-and-subtitle block.
    public static let pageTitleLine = VerticalAlignment(PageTitleLine.self)

    private enum PageTitleLine: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat {
            context[VerticalAlignment.center]
        }
    }
}

// MARK: - Page header

/// The head of every page: the title, an optional one-line subtitle (nil or empty leaves it out), an optional 72 pt
/// icon before the text, and at most two trailing controls (secondary first, primary last) centered on the title's
/// line. The subtitle runs under the controls too, so they never shorten it.
///
/// Page controls (a segmented `ChipTabs`, a `FilterField`) go in the `ControlRow` under the header.
///
/// ```swift
/// PageHeader(title: "Updates", subtitle: "Last checked 5 min ago") {
///     Button("Check for Updates") { … }.pillButton(.neutral)
///     Button("Update All") { … }.pillButton(.primary)
/// }
/// PageHeader(title: "Homebrew", icon: { SourceIcon(kind: .homebrew, size: 72) }) { EmptyView() }
/// ```
public struct PageHeader<Icon: View, Trailing: View>: View {
    private let title: String
    private let subtitle: String?
    private let icon: Icon
    private let trailing: Trailing

    public init(title: String, subtitle: String? = nil, @ViewBuilder icon: () -> Icon,
                @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon()
        self.trailing = trailing()
    }

    public static var iconSize: CGFloat { 72 }

    public var body: some View {
        HStack(alignment: .center, spacing: 20) {
            if Icon.self != EmptyView.self {
                icon
                    .frame(width: Self.iconSize, height: Self.iconSize)
            }
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                HStack(alignment: .pageTitleLine, spacing: Theme.Spacing.l) {
                    Text(title)
                        .pageTitle()
                        .lineLimit(1)
                        .alignmentGuide(.pageTitleLine) { $0[VerticalAlignment.center] }
                    Spacer(minLength: 0)
                    HStack(spacing: Theme.Spacing.s) {
                        trailing
                    }
                    .alignmentGuide(.pageTitleLine) { $0[VerticalAlignment.center] }
                }
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .pageSubtitle()
                        .lineLimit(1)
                        .frame(maxWidth: Theme.textWidth, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension PageHeader where Icon == EmptyView {
    public init(title: String, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.init(title: title, subtitle: subtitle, icon: { EmptyView() }, trailing: trailing)
    }
}

extension PageHeader where Icon == EmptyView, Trailing == EmptyView {
    public init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle, icon: { EmptyView() }, trailing: { EmptyView() })
    }
}

// MARK: - Control row

/// The row under a page header for the page's own controls: a segmented control at the leading end, a `FilterField`
/// at the trailing end, `Theme.Spacing.headerGap` under the header and above the content.
///
/// ```swift
/// ControlRow {
///     ChipTabs("Show", selection: $scope, options: Scope.allCases) { $0.title }
/// } trailing: {
///     FilterField("Filter", text: $filter).frame(width: 200)
/// }
/// ```
public struct ControlRow<Leading: View, Trailing: View>: View {
    private let leading: Leading
    private let trailing: Trailing

    public init(@ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.leading = leading()
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            leading
            Spacer(minLength: Theme.Spacing.m)
            trailing
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension ControlRow where Trailing == EmptyView {
    public init(@ViewBuilder leading: () -> Leading) {
        self.init(leading: leading, trailing: { EmptyView() })
    }
}

// MARK: - Page scroll

/// The scroll container of every page: a lazy stack with the page margins, the soft scroll edge under the toolbar,
/// and the page's title in the toolbar once its large title has scrolled away. The window is named after the page.
///
/// The children of `content` are the lazy stack's direct children, so each is built only when it scrolls near the
/// window: put `PageHeader`, an optional `ControlRow`, then the sections (in `DividedSections` when there are
/// several), `Theme.Spacing.headerGap` apart.
///
/// Keep the stack lazy even when a long list on the page has a lazy container of its own: a `VStack` here makes
/// every frame of Discover several times as expensive to commit.
///
/// ```swift
/// PageScroll(title: "Charts") {
///     PageHeader(title: "Charts").padding(.bottom, Theme.Spacing.headerGap)
///     DividedSections { … }
/// }
/// ```
public struct PageScroll<Content: View>: View {
    private let title: String
    private let content: Content
    // Starts at the last page's width, so a page opened in the same window lays out its rows in its first frame.
    @State private var contentWidth: CGFloat? = PageMetrics.lastContentWidth

    public init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                content
            }
            .environment(\.pageContentWidth, contentWidth)
            .padding(.horizontal, Theme.Spacing.pageMargin)
            .padding(.top, Theme.Spacing.pageTop)
            .padding(.bottom, Theme.Spacing.pageBottom)
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            max((proxy.size.width - 2 * Theme.Spacing.pageMargin).rounded(), 0)
        } action: { width in
            guard width > 0 else { return }
            contentWidth = width
            PageMetrics.lastContentWidth = width
        }
        .modifier(PillPicturePreparation())
        .scrollEdgeEffectStyle(.soft, for: .top)
        .scrollingToolbarTitle(title)
        .onScrollPhaseChange { _, phase in
            ScrollActivity.shared.isScrolling = phase != .idle
        }
        .onDisappear { ScrollActivity.shared.isScrolling = false }
        .navigationTitle(title)
        .toolbar(removing: .title)
    }
}

extension EnvironmentValues {
    /// The width between `PageScroll`'s margins; nil outside a page and before it was measured. For lists whose rows
    /// are direct children of the page's lazy stack, which have no container of their own to measure.
    @Entry public var pageContentWidth: CGFloat? = nil
}

@MainActor
private enum PageMetrics {
    static var lastContentWidth: CGFloat?
}

// MARK: - Previews

#Preview("Page header") {
    BrewPreviewPair {
        VStack(alignment: .leading, spacing: 48) {
            PageHeader(title: "Updates", subtitle: "Last checked 5 min ago") {
                Button("Check for Updates") {}.pillButton(.neutral)
                Button("Update All") {}.pillButton(.primary)
            }
            PageHeader(title: "Homebrew", subtitle: "Version 4.6.1", icon: {
                RoundedRectangle(cornerRadius: Theme.Radius.icon(for: 72), style: .continuous).fill(.brewFill)
            }) {
                Button("Update to 4.6.2") {}.pillButton(.primary)
            }
            VStack(alignment: .leading, spacing: Theme.Spacing.headerGap) {
                PageHeader(title: "Installed", subtitle: "24 apps")
                ControlRow {
                    Picker("Show", selection: .constant(0)) {
                        Text("All").tag(0)
                        Text("Apps").tag(1)
                        Text("Command Line Tools").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                } trailing: {
                    FilterField("Filter", text: .constant("")).frame(width: 200)
                }
            }
        }
        .frame(width: 640)
    }
    .frame(width: 1400, height: 420)
}
