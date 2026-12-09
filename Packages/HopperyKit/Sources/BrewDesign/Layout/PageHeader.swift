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

/// The head of every page, with at most two trailing controls (primary last) centered on the title's line. The
/// subtitle runs under the controls, so they never shorten it; page controls go in the `ControlRow` below.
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

/// The row under a page header for the page's own controls: a segmented control leading, a `FilterField` trailing.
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

/// Every page's scroll container: a lazy stack with the page margins; the title moves into the toolbar once scrolled
/// away. `content`'s children are the stack's direct children, each built only near the window. Keep it lazy even
/// around lazy lists: a `VStack` here makes every Discover frame several times as expensive to commit.
public struct PageScroll<Content: View>: View {
    private let title: String
    private let content: Content
    // Starts at the last page's width, so a page opened in the same window lays out its rows in its first frame.
    @State private var contentWidth: CGFloat? = PageMetrics.lastContentWidth
    @Environment(\.pageVisibility) private var visibility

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
        // A kept page that goes behind another doesn't disappear.
        .onChange(of: visibility.isShown) { _, shown in
            if !shown { ScrollActivity.shared.isScrolling = false }
        }
        .navigationTitle(title)
        .toolbar(removing: .title)
    }
}

extension EnvironmentValues {
    /// The width between `PageScroll`'s margins; nil outside a page and before it was measured. For lists whose rows
    /// are direct children of the page's lazy stack, which have no container of their own to measure.
    @Entry public var pageContentWidth: CGFloat? = nil
    /// Whether the page is the one the window shows (`PageVisibility`).
    @Entry public var pageVisibility = PageVisibility.alwaysShown
}

/// Whether a page is the one the window shows or one it keeps behind it, which declares no toolbar items. An object,
/// not a Boolean in the environment: a changed environment value has every text and control of the page checked
/// again, which made switching pages slow.
@Observable
public final class PageVisibility {
    public var isShown: Bool

    /// For pages that are never kept behind another (a sheet, a preview).
    public static let alwaysShown = PageVisibility(isShown: true)

    public init(isShown: Bool) {
        self.isShown = isShown
    }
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
