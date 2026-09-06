//
//  DetailComponents.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 06.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

// MARK: - Expandable text

/// Running text cut to a few lines with a gold "More" link, like App Store descriptions. The link only appears when
/// the text is actually cut; once open, "Less" folds a long text again. Bullet lines ("• …") hang: a wrapped line
/// continues under the text, not under the bullet.
///
/// With `isBoxed`, the text sits on the fill stage (radius 12, padding 16) across the column, and More / Less sit
/// under the box (Setup Notes).
struct ExpandableText: View {
    private let paragraphs: [Paragraph]
    private let collapsedLineLimit: Int
    private let font: Font
    private let isBoxed: Bool

    @State private var isExpanded = false
    @State private var fullHeight: CGFloat = 0
    @State private var lineHeight: CGFloat = 0

    /// Opened text taller than this offers "Less".
    private static let lessThreshold: CGFloat = 320

    /// - Parameters:
    ///   - text: the text; a line starting with "• " is a bullet.
    ///   - collapsedLineLimit: lines shown until More (6).
    ///   - font: the text's font (body; `Theme.Typography.code` for Setup Notes).
    ///   - isBoxed: the text sits on the fill stage, across the column.
    init(_ text: AttributedString, collapsedLineLimit: Int = 6, font: Font = Theme.Typography.body,
         isBoxed: Bool = false) {
        self.paragraphs = Paragraph.split(text)
        self.collapsedLineLimit = collapsedLineLimit
        self.font = font
        self.isBoxed = isBoxed
    }

    init(_ text: String, collapsedLineLimit: Int = 6) {
        self.init(AttributedString(text), collapsedLineLimit: collapsedLineLimit)
    }

    var body: some View {
        // Paragraphs are as far apart as the lines inside one (the body's line spacing), so every line sits on the
        // same pitch and cutting after a whole number of lines never cuts through one.
        let spacing = Theme.Typography.bodyLineSpacing
        let collapsedHeight = CGFloat(collapsedLineLimit) * (lineHeight + spacing) - spacing
        let isTruncated = lineHeight > 0 && fullHeight > collapsedHeight + 1
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            VStack(alignment: .leading, spacing: spacing) {
                ForEach(paragraphs) { paragraph in
                    ParagraphView(paragraph: paragraph, font: font)
                }
            }
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
            .frame(height: isTruncated && !isExpanded ? collapsedHeight : nil, alignment: .top)
            .clipped()
            .background(alignment: .topLeading) {
                // The text's own font wins over the one `bodyText()` puts in the environment.
                Text(verbatim: "X")
                    .font(font)
                    .bodyText()
                    .hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { lineHeight = $0 }
                    .accessibilityHidden(true)
            }
            .modifier(BoxedText(isBoxed: isBoxed))
            if isTruncated, !isExpanded {
                Button("More") {
                    withBrewAnimation { isExpanded = true }
                }
                .buttonStyle(.brewText)
                .accessibilityLabel("Show more")
            } else if isExpanded, fullHeight > Self.lessThreshold {
                // A long text (a README) can be folded again instead of scrolled past.
                Button("Less") {
                    withBrewAnimation { isExpanded = false }
                }
                .buttonStyle(.brewText)
                .accessibilityLabel("Show less")
            }
        }
        .frame(maxWidth: isBoxed ? .infinity : ProductLayout.textWidth, alignment: .leading)
    }

    /// The fill stage behind boxed text.
    private struct BoxedText: ViewModifier {
        let isBoxed: Bool

        func body(content: Content) -> some View {
            if isBoxed {
                content
                    .padding(Theme.Spacing.cardPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.brewFill, in: .rect(cornerRadius: Theme.Radius.image, style: .continuous))
            } else {
                content
            }
        }
    }

    /// One line of the text as written: a paragraph, a bullet, or an empty line between them.
    struct Paragraph: Identifiable {
        let id: Int
        let text: AttributedString
        let isBullet: Bool

        static func split(_ text: AttributedString) -> [Paragraph] {
            var result: [Paragraph] = []
            var start = text.startIndex
            var index = text.startIndex
            func add(_ range: Range<AttributedString.Index>) {
                var line = AttributedString(text[range])
                let isBullet = String(line.characters.prefix(2)) == "• "
                if isBullet {
                    line.removeSubrange(line.startIndex..<line.index(line.startIndex, offsetByCharacters: 2))
                }
                result.append(Paragraph(id: result.count, text: line, isBullet: isBullet))
            }
            while index < text.endIndex {
                if text.characters[index] == "\n" {
                    add(start..<index)
                    start = text.index(afterCharacter: index)
                }
                index = text.index(afterCharacter: index)
            }
            add(start..<text.endIndex)
            return result
        }
    }

    private struct ParagraphView: View {
        let paragraph: Paragraph
        let font: Font

        var body: some View {
            if paragraph.isBullet {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: "•")
                        .font(font)
                        .bodyText()
                        .accessibilityHidden(true)
                    Text(paragraph.text)
                        .font(font)
                        .bodyText()
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                // An empty line keeps its height: it separates paragraphs.
                Text(paragraph.text.characters.isEmpty ? AttributedString(" ") : paragraph.text)
                    .font(font)
                    .bodyText()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

// MARK: - Links

/// A text link in `brewGoldText`. SwiftUI's `Link` always draws in the system link color on macOS; a linked `Text`
/// follows the tint. Only web addresses become links: a `zoommtg://` or `smb://` "homepage" stays plain text.
struct GoldLink: View {
    private let text: AttributedString

    init(_ title: String, destination: URL) {
        var text = AttributedString(title)
        if destination.isWebURL {
            text.link = destination
        }
        self.text = text
    }

    var body: some View {
        Text(text)
            .foregroundStyle(.brewTextPrimary)
            .tint(.brewGoldText)
            .help(text.link?.absoluteString ?? "")
    }
}

// MARK: - Previews

#Preview("Components") {
    BrewPreviewPair(alignment: .topLeading) {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            GoldLink("github.com", destination: URL(string: "https://github.com")!)
                .font(Theme.Typography.body)
            ExpandableText(String(repeating: "Stats shows CPU, GPU, memory, network and battery in the menu bar. ", count: 8),
                           collapsedLineLimit: 3)
        }
    }
    .frame(width: 900, height: 380)
}
