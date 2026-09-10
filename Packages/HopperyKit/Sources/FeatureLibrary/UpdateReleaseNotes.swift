//
//  UpdateReleaseNotes.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 10.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

enum FetchedNotes: Equatable {
    case idle
    case done(ReleaseNotes.Cleaned?)

    var isDone: Bool { self != .idle }

    var notes: ReleaseNotes.Cleaned? {
        if case .done(let notes) = self { return notes }
        return nil
    }
}

// MARK: - Views

/// Text clamped to `lineLimit` lines that reports whether it was cut off (measured against an unclamped, hidden
/// copy of itself).
struct TruncationAwareText: View {
    let text: String
    let lineLimit: Int
    @Binding var isTruncated: Bool

    @State private var clampedHeight: CGFloat = 0
    @State private var fullHeight: CGFloat = 0

    var body: some View {
        styled(Text(verbatim: text))
            .lineLimit(lineLimit)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                clampedHeight = height
                isTruncated = fullHeight > height + 1
            }
            .background(alignment: .topLeading) {
                styled(Text(verbatim: text))
                    .fixedSize(horizontal: false, vertical: true)
                    .hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        fullHeight = height
                        isTruncated = height > clampedHeight + 1
                    }
                    .accessibilityHidden(true)
            }
    }

    private func styled(_ text: Text) -> some View {
        text
            .font(Theme.Typography.body)
            .foregroundStyle(.brewTextSecondary)
            .lineSpacing(Theme.Typography.bodyLineSpacing)
    }
}
