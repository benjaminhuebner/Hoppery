//
//  UpdateReleaseNotes.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 10.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

// The release notes of an update row: remembering what was fetched, and showing it.

// MARK: - Fetched notes

/// The release notes found for each update this session, so a row that scrolls back into view shows them at once.
@MainActor
final class FetchedNotesMemo {
    static let shared = FetchedNotesMemo()
    private var results: [String: FetchedNotes] = [:]

    subscript(key: String) -> FetchedNotes? {
        get { results[key] }
        set {
            if results.count > 400 { results.removeAll() }
            results[key] = newValue
        }
    }
}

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

/// The full release notes, selectable, scrolling when long.
struct ReleaseNotesPopover: View {
    let app: CatalogApp
    let version: String?
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            HStack(spacing: Theme.Spacing.m) {
                AppIconView(app: app, size: Theme.IconSize.row)
                VStack(alignment: .leading, spacing: 1) {
                    Text(app.name).rowTitle()
                    if let version {
                        Text("Version \(Formatters.version(version))", bundle: #bundle).secondaryText()
                    }
                }
            }
            ViewThatFits(in: .vertical) {
                notes
                ScrollView { notes }
            }
            .frame(maxHeight: 380)
        }
        .padding(Theme.Spacing.l)
        .frame(width: 440, alignment: .leading)
    }

    private var notes: some View {
        Text(verbatim: text)
            .bodyText()
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
