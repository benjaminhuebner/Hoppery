//
//  StorePage.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 03.08.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// The scaffold of every store page on `PageScroll`: header, optional `ControlRow`, then the content, whose children
/// are direct children of the page's lazy stack, each built only when it scrolls near the window.
struct StorePage<Header: View, Controls: View, Content: View>: View {
    private let windowTitle: String
    private let header: Header
    private let controls: Controls
    private let content: Content

    /// A page with its own header view. Prefer the `title:` initializers, which draw the standard `PageHeader`.
    init(windowTitle: String, @ViewBuilder header: () -> Header, @ViewBuilder controls: () -> Controls,
         @ViewBuilder content: () -> Content) {
        self.windowTitle = windowTitle
        self.header = header()
        self.controls = controls()
        self.content = content()
    }

    var body: some View {
        PageScroll(title: windowTitle) {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                header
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, Theme.Spacing.headerGap)

            if Controls.self != EmptyView.self {
                controls
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, Theme.Spacing.headerGap)
            }

            content
        }
    }
}

extension StorePage where Controls == EmptyView {
    /// A page with its own header view and no control row.
    init(windowTitle: String, @ViewBuilder header: () -> Header, @ViewBuilder content: () -> Content) {
        self.init(windowTitle: windowTitle, header: header, controls: { EmptyView() }, content: content)
    }
}

extension StorePage where Header == PageHeader<EmptyView, EmptyView>, Controls == EmptyView {
    /// A page with the standard header: the title and an optional one-line subtitle.
    init(title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(windowTitle: title, header: { PageHeader(title: title, subtitle: subtitle) }, content: content)
    }
}

extension StorePage where Header == PageHeader<EmptyView, EmptyView> {
    /// A page with the standard header and a control row under it.
    init(title: String, subtitle: String? = nil, @ViewBuilder controls: () -> Controls,
         @ViewBuilder content: () -> Content) {
        self.init(windowTitle: title, header: { PageHeader(title: title, subtitle: subtitle) }, controls: controls,
                  content: content)
    }
}

extension View {
    /// The window title (the toolbar title is hidden: store pages show it in the content). `PageScroll` does this
    /// itself; use it for a page state that has no scroll view (an empty state).
    func storePageChrome(_ title: String) -> some View {
        self
            .navigationTitle(title)
            .toolbar(removing: .title)
    }
}

#Preview("Page scaffold") {
    NavigationStack {
        StorePage(title: "Developer Tools", subtitle: "1,148 apps") {
            DividedSections {
                PageSection("Popular", seeAll: .chart(.topCasks)) {
                    LoadingStateView(layout: .list(rows: 3))
                }
                PageSection("All Apps", count: 1148) {
                    LoadingStateView(layout: .list(rows: 2))
                }
            }
        }
    }
    .frame(width: 900, height: 600)
    .environment(HopperyModel.preview())
}
