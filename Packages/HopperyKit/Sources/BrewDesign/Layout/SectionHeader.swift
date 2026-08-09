//
//  SectionHeader.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 27.07.26.
//

import BrewCore
import SwiftUI

/// A section title with an optional count ("Apps 2", never a badge), an optional one-line subtitle and trailing
/// content on the title's first baseline, usually a "See All" link. The content follows `titleGap` below.
///
/// ```swift
/// SectionHeader("Mac Essentials", seeAll: .collection("essentials"))
/// SectionHeader("Available Updates", count: 3) { Button("Update All") { … }.pillButton(.primary) }
/// ```
public struct SectionHeader<Trailing: View>: View {
    private let title: String
    private let count: Int?
    private let subtitle: String?
    private let trailing: Trailing

    public init(_ title: String, count: Int? = nil, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.count = count
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.m) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(title)
                        .sectionTitle()
                        .lineLimit(1)
                    if let count {
                        Text(Formatters.count(count))
                            .font(.system(size: 22, weight: .regular))
                            .monospacedDigit()
                            .foregroundStyle(.brewTextSecondary)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                .accessibilityElement(children: .combine)
                if let subtitle {
                    Text(subtitle)
                        .secondaryText()
                        .lineLimit(1)
                }
            }
            Spacer(minLength: Theme.Spacing.m)
            trailing
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension SectionHeader where Trailing == SeeAllLink {
    /// A header whose "See All" pushes `seeAll`; nil hides the link.
    public init(_ title: String, count: Int? = nil, subtitle: String? = nil, seeAll: StoreRoute?) {
        self.init(title, count: count, subtitle: subtitle) { SeeAllLink(route: seeAll) }
    }
}

// MARK: - Sections

/// A titled block of a page: `SectionHeader`, then the content `titleGap` below.
public struct PageSection<Trailing: View, Content: View>: View {
    private let header: SectionHeader<Trailing>
    private let content: Content

    public init(_ title: String, count: Int? = nil, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing,
                @ViewBuilder content: () -> Content) {
        header = SectionHeader(title, count: count, subtitle: subtitle, trailing: trailing)
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.titleGap) {
            header
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension PageSection where Trailing == SeeAllLink {
    public init(_ title: String, count: Int? = nil, subtitle: String? = nil, seeAll: StoreRoute?,
                @ViewBuilder content: () -> Content) {
        self.init(title, count: count, subtitle: subtitle, trailing: { SeeAllLink(route: seeAll) }, content: content)
    }
}

extension PageSection where Trailing == EmptyView {
    public init(_ title: String, count: Int? = nil, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, count: count, subtitle: subtitle, trailing: { EmptyView() }, content: content)
    }
}

// MARK: - Dividing sections

/// The hairline between two sections of a page. Groups inside one list are not sections: they are separated by
/// their header and `Theme.Spacing.groupGap`, without a line.
public struct SectionDivider: View {
    private let inset: CGFloat

    nonisolated public static let spaceAbove: CGFloat = 48
    nonisolated public static let spaceBelow: CGFloat = 28

    /// - Parameter inset: horizontal padding of the line, for sections that run to the page's edges themselves.
    public init(inset: CGFloat = 0) {
        self.inset = inset
    }

    public var body: some View {
        Divider()
            .padding(.horizontal, inset)
            .padding(.top, Self.spaceAbove)
            .padding(.bottom, Self.spaceBelow)
    }
}

/// Sections with a `SectionDivider` between every two. A section that renders nothing takes no line. The result is
/// a flat list of views: put it in the page's `VStack` or `LazyVStack` with spacing 0.
///
/// ```swift
/// DividedSections(inset: Theme.Spacing.pageMargin) {
///     section.padding(.horizontal, Theme.Spacing.pageMargin)
///     shelf            // edge to edge
/// }
/// ```
public struct DividedSections<Content: View>: View {
    private let inset: CGFloat
    private let content: Content

    public init(inset: CGFloat = 0, @ViewBuilder content: () -> Content) {
        self.inset = inset
        self.content = content()
    }

    public var body: some View {
        Group(subviews: content) { sections in
            ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                if index > 0 {
                    SectionDivider(inset: inset)
                }
                section
            }
        }
    }
}

/// The gold "See All" text link. Pushes `route` on the navigation stack, or runs `action`.
public struct SeeAllLink: View {
    private let route: StoreRoute?
    private let action: (() -> Void)?
    private let title: String

    /// A nil `route` renders nothing.
    public init(_ title: String = "See All", route: StoreRoute?) {
        self.title = title
        self.route = route
        self.action = nil
    }

    public init(_ title: String = "See All", action: @escaping () -> Void) {
        self.title = title
        self.route = nil
        self.action = action
    }

    public var body: some View {
        if let route {
            NavigationLink(value: route) { Text(title) }
                .buttonStyle(.brewText)
        } else if let action {
            Button(title, action: action)
                .buttonStyle(.brewText)
        }
    }
}

#Preview("Section headers") {
    BrewPreviewPair {
        VStack(spacing: Theme.Spacing.groupGap) {
            SectionHeader("Mac Essentials", seeAll: .collection("essentials"))
            SectionHeader("Top Apps", subtitle: "Most downloaded in the last 30 days", seeAll: .chart(.topCasks))
            SectionHeader("Available Updates", count: 3) {
                Button("Update All") {}.pillButton(.primary)
            }
            SectionHeader("Information", seeAll: nil)
        }
        .frame(width: 400)
    }
    .frame(width: 900, height: 340)
}
