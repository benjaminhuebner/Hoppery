//
//  StateViews.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 27.07.26.
//

import BrewCore
import SwiftUI

// MARK: - Empty

/// The native empty state (`ContentUnavailableView`): a symbol, a title in title case, one short message line and at
/// most one action, centered in the visible area. No illustrations, no card around it.
///
/// ```swift
/// EmptyStateView("Everything Is Up to Date", systemImage: "checkmark.circle",
///                message: "Last checked 5 min ago.") {
///     Button("Check for Updates") { … }.pillButton(.neutral)
/// }
/// ```
public struct EmptyStateView<Actions: View>: View {
    private let title: String
    private let systemImage: String
    private let message: String?
    private let actions: Actions

    public init(_ title: String, systemImage: String, message: String? = nil, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.systemImage = systemImage
        self.message = message
        self.actions = actions()
    }

    public var body: some View {
        StateLayout(systemImage: systemImage, title: title, message: message) { actions }
    }
}

extension EmptyStateView where Actions == EmptyView {
    public init(_ title: String, systemImage: String, message: String? = nil) {
        self.init(title, systemImage: systemImage, message: message) { EmptyView() }
    }
}

private struct StateLayout<Actions: View>: View {
    let systemImage: String
    let title: String
    let message: String?
    @ViewBuilder let actions: Actions

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            if let message {
                Text(message)
            }
        } actions: {
            actions
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Expert mode

/// Command line tools reached outside expert mode (a source that offers nothing else, a page that was open when
/// expert mode was turned off): says so and offers to turn it on.
///
/// ```swift
/// ExpertModeRequiredState("This source offers command line tools, which are part of expert mode.")
/// ```
public struct ExpertModeRequiredState: View {
    private let message: String

    @EnvironmentModel private var model

    public init(_ message: String) {
        self.message = message
    }

    public var body: some View {
        EmptyStateView("Only in Expert Mode", systemImage: "terminal", message: message) {
            Button("Turn On Expert Mode") { model.setExpertMode(true) }
                .pillButton(.neutral)
        }
    }
}

// MARK: - Error

/// The native error state (`ContentUnavailableView` with a warning triangle): what happened, what to do, and an
/// optional "Try Again" pill that shows a small spinner and "Trying Again…" while the retry runs.
///
/// ```swift
/// ErrorStateView(message: "You're offline. Connect to the internet and try again.") {
///     await model.refreshCatalog(policy: .reload)
/// }
/// ```
public struct ErrorStateView: View {
    private let title: String
    private let message: String
    private let retry: (@MainActor () async -> Void)?

    @State private var isRetrying = false

    public init(title: String = "Couldn’t Load", message: String, retry: (@MainActor () async -> Void)? = nil) {
        self.title = title
        self.message = message
        self.retry = retry
    }

    public var body: some View {
        StateLayout(systemImage: "exclamationmark.triangle", title: title, message: message) {
            if let retry {
                Button {
                    isRetrying = true
                    Task {
                        await retry()
                        isRetrying = false
                    }
                } label: {
                    HStack(spacing: Theme.Spacing.s) {
                        if isRetrying {
                            ProgressView().controlSize(.small)
                        }
                        Text(isRetrying ? "Trying Again…" : "Try Again")
                    }
                }
                .pillButton(.neutral)
                .disabled(isRetrying)
            }
        }
    }
}

// MARK: - Loading

/// Loading that reserves the final layout: nothing for the first 300 ms (a fast load never flashes a skeleton), then
/// still placeholder shapes fade in. Pick the layout that matches what will appear.
///
/// ```swift
/// if items.isEmpty, isLoading { LoadingStateView(layout: .list(rows: 8)) }
/// ```
public struct LoadingStateView: View {
    public enum Layout: Sendable, Hashable {
        /// Rows like `AppListRow`: an icon, two text lines and a pill.
        case list(rows: Int)
        /// A grid of tiles: an image area and two text lines each.
        case cards(count: Int)
        /// Product page header: icon, name, subtitle and pill, then the facts row.
        case product
    }

    private let label: String
    private let layout: Layout
    @State private var isShown = false

    private static let delay: Duration = .milliseconds(300)

    /// - Parameter label: what is loading, for VoiceOver.
    public init(_ label: String = "Loading…", layout: Layout = .list(rows: 6)) {
        self.label = label
        self.layout = layout
    }

    public var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .opacity(isShown ? 1 : 0)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .task {
                try? await Task.sleep(for: Self.delay)
                guard !Task.isCancelled else { return }
                withAnimation(Theme.Motion.fade) { isShown = true }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch layout {
        case .list(let rows):
            VStack(alignment: .leading, spacing: Theme.Spacing.rowGap + 8) {
                ForEach(0..<max(rows, 1), id: \.self) { index in
                    HStack(spacing: Theme.Spacing.m) {
                        SkeletonShape(width: Theme.IconSize.listCard, height: Theme.IconSize.listCard, radius: 9)
                        VStack(alignment: .leading, spacing: 6) {
                            SkeletonShape(width: 140 - CGFloat(index % 3) * 18, height: 11)
                            SkeletonShape(width: 200 - CGFloat(index % 2) * 40, height: 9)
                        }
                        Spacer(minLength: Theme.Spacing.m)
                        SkeletonShape.pill()
                    }
                }
            }
        case .cards(let count):
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: Theme.Spacing.itemGap)], spacing: Theme.Spacing.itemRowGap) {
                ForEach(0..<max(count, 1), id: \.self) { _ in
                    VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                        SkeletonShape(height: 120, radius: Theme.Radius.image)
                        SkeletonShape(width: 120, height: 11)
                        SkeletonShape(width: 80, height: 9)
                    }
                }
            }
        case .product:
            VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                HStack(alignment: .top, spacing: Theme.Spacing.xl) {
                    SkeletonShape(
                        width: Theme.IconSize.product * Theme.IconSize.gridScale,
                        height: Theme.IconSize.product * Theme.IconSize.gridScale,
                        radius: 24
                    )
                        .frame(width: Theme.IconSize.product, height: Theme.IconSize.product)
                    VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                        SkeletonShape(width: 220, height: 22)
                        SkeletonShape(width: 300, height: 12)
                        SkeletonShape.pill(.large)
                            .padding(.top, Theme.Spacing.m)
                    }
                }
                HStack(spacing: Theme.Spacing.m) {
                    ForEach(0..<5, id: \.self) { _ in
                        SkeletonShape(height: 72, radius: Theme.Radius.image)
                    }
                }
            }
        }
    }
}

#Preview("Empty and error") {
    BrewPreviewPair(padding: 0) {
        VStack(spacing: 0) {
            EmptyStateView("Everything Is Up to Date", systemImage: "checkmark.circle",
                           message: "Last checked 5 min ago.") {
                Button("Check for Updates") {}.pillButton(.neutral)
            }
            ErrorStateView(message: "You’re offline. Connect to the internet and try again.") {
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
    .frame(width: 900, height: 560)
}

#Preview("Loading") {
    BrewPreviewPair {
        VStack(alignment: .leading, spacing: Theme.Spacing.groupGap) {
            LoadingStateView(layout: .product)
            LoadingStateView(layout: .list(rows: 3))
        }
        .frame(width: 520)
    }
    .frame(width: 1140, height: 480)
}
