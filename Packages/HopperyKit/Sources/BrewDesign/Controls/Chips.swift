//
//  Chips.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 23.07.26.
//

import BrewCore
import SwiftUI

// MARK: - Chip

/// A chip that pushes a list page: an SF Symbol and a label in a bordered capsule button, large by default.
///
/// ```swift
/// Chip("Menu Bar", systemImage: "menubar.rectangle", route: .category(.menuBar, kind: .cask))
/// ```
public struct Chip: View {
    private let title: String
    private let systemImage: String
    private let route: StoreRoute
    private let controlSize: ControlSize

    public init(_ title: String, systemImage: String, route: StoreRoute, controlSize: ControlSize = .large) {
        self.title = title
        self.systemImage = systemImage
        self.route = route
        self.controlSize = controlSize
    }

    public var body: some View {
        NavigationLink(value: route) {
            Label(title, systemImage: systemImage).lineLimit(1)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(controlSize)
    }
}

// MARK: - Chip flow

/// Lays chips out in reading order at their own widths, wrapping to the next line when the width runs out. Unlike a
/// grid, the gap between two chips is always the same, whatever their labels' lengths.
///
public struct ChipFlow: Layout {
    private let spacing: CGFloat = Theme.Spacing.chipGap
    private let lineSpacing: CGFloat = Theme.Spacing.chipGap

    public init() {}

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = frames(in: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(in: bounds.width, subviews: subviews)) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading,
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    private func frames(in width: CGFloat, subviews: Subviews) -> [CGRect] {
        var frames: [CGRect] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        for subview in subviews {
            var size = subview.sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if x > 0, x + size.width > width {
                x = 0
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return frames
    }
}

// MARK: - Chip tabs

/// A segmented control over a list of options. The label isn't drawn; VoiceOver reads it ("Show, All, 1 of 3").
///
/// ```swift
/// ChipTabs("Period", selection: $period, options: ChartPeriod.allCases) { $0.title }
/// ```
public struct ChipTabs<Value: Hashable>: View {
    private let label: String
    @Binding private var selection: Value
    private let options: [Value]
    private let title: (Value) -> String

    /// - Parameter label: what the control chooses, for accessibility ("Show", "Search in").
    public init(_ label: String, selection: Binding<Value>, options: [Value], title: @escaping (Value) -> String) {
        self.label = label
        self._selection = selection
        self.options = options
        self.title = title
    }

    public var body: some View {
        Picker(label, selection: $selection) {
            ForEach(options, id: \.self) { option in
                Text(title(option)).tag(option)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }
}

#Preview("Chips and tabs") {
    struct Demo: View {
        @State private var period = ChartPeriod.days30
        @State private var scope = SearchScope.all
        var body: some View {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                ChipFlow {
                    ForEach([AppCategory.developerTools, .productivity, .design, .menuBar], id: \.self) { category in
                        Chip(category.title, systemImage: category.symbolName, route: .category(category, kind: .cask))
                    }
                }
                ChipTabs("Period", selection: $period, options: ChartPeriod.allCases) { $0.title }
                Card {
                    VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                        ChipTabs("Search in", selection: $scope, options: SearchScope.allCases) { $0.title }
                    }
                }
            }
            .frame(width: 400)
        }
    }
    return BrewPreviewPair { Demo() }
        .frame(width: 960, height: 340)
}
