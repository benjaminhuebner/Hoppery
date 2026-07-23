//
//  MetricTile.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 23.07.26.
//

import SwiftUI

/// One fact of the product page's facts row: a label, the value and a one-line caption, centred in its column.
/// Every fact reserves its caption line, so the row keeps one baseline even while values load ("—").
public struct MetricTile: View {
    private let label: String
    private let value: String
    private let caption: String?

    public init(label: String, value: String, caption: String? = nil) {
        self.label = label
        self.value = value
        self.caption = caption
    }

    public var body: some View {
        VStack(alignment: .center, spacing: 0) {
            Text(label)
                .secondaryText()
                .lineLimit(1)
            Text(value)
                .font(Theme.Typography.figure)
                .monospacedDigit()
                .foregroundStyle(.brewTextPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.opacity)
                .padding(.top, 3)
            Text(caption ?? " ")
                .captionText()
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.top, 2)
        }
        .padding(.horizontal, Theme.Spacing.s)
        .frame(maxWidth: .infinity, alignment: .center)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([label, value, caption ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
    }
}

#Preview("Metric tiles") {
    BrewPreviewPair {
        HStack(spacing: Theme.Spacing.m) {
            MetricTile(label: "Downloads", value: Formatters.compactCount(11_900), caption: "Last 30 days")
            MetricTile(label: "Version", value: "3.0.26", caption: "6 days ago")
            MetricTile(label: "Size", value: "—")
        }
        .frame(width: 480)
    }
    .frame(width: 1060, height: 140)
}
