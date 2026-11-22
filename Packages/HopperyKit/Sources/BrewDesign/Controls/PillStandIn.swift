//
//  PillStandIn.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 22.11.26.
//

import SwiftUI

/// The native Get, Open or Update pill of a list as a picture of itself, for a row that comes into view while the
/// page scrolls. It takes the click like the button; when the page rests, `GetButton` puts the button in its place.
///
/// Every new system button makes SwiftUI rebuild the window's focus state (see `RowLinkStyle`); a picture doesn't.
/// The picture is the button itself drawn by `ImageRenderer` (`PillPictures`), so nothing changes on screen when the
/// button takes over. With increased contrast (which can't be passed to the renderer), and until the picture
/// exists, this is the button.
struct PillStandIn: View {
    let face: GetFace
    let size: PillSize
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var displayScale
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        let look = PillPictures.Look(colorScheme: colorScheme, appearsActive: appearsActive, scale: displayScale)
        if contrast == .standard, let picture = PillPictures.picture(of: face, in: look) {
            Image(decorative: picture, scale: displayScale)
                .colorMultiply(Self.marksPictures ? .red : .white)
                .onTapGesture(perform: action)
        } else {
            NativeGetButton(face: face, size: size, action: action)
        }
    }

    /// `-debugMarkPillPictures YES` (Debug builds): the pictures are drawn red, to see which pills are pictures.
    #if DEBUG
    private static let marksPictures = UserDefaults.standard.bool(forKey: "debugMarkPillPictures")
    #else
    private static let marksPictures = false
    #endif

    /// Whether a pill like this can be a picture: the list's size and look, and an enabled button face.
    static func covers(_ face: GetFace, size: PillSize) -> Bool {
        size == .small && PillPictures.Word(face) != nil
    }
}

/// The pictures `PillStandIn` shows: each of the list's three buttons, drawn once per look.
@MainActor
enum PillPictures {
    struct Look: Hashable {
        var colorScheme: ColorScheme
        // Inactive windows draw the buttons gray.
        var appearsActive: Bool
        var scale: CGFloat
    }

    enum Word: Hashable, CaseIterable {
        case get, open, update

        /// Nil for every face that isn't an enabled button (a disabled Get has a tooltip, so it stays a button).
        init?(_ face: GetFace) {
            switch face {
            case .get(enabled: true): self = .get
            case .open: self = .open
            case .update: self = .update
            default: return nil
            }
        }

        var face: GetFace {
            switch self {
            case .get: .get(enabled: true)
            case .open: .open
            case .update: .update
            }
        }
    }

    private struct Key: Hashable {
        var word: Word
        var look: Look
    }

    private static var pictures: [Key: CGImage] = [:]
    private static var prepared: Set<Look> = []

    /// The picture of `face` in `look`; nil until `prepare(_:)` drew it, and for a face that has none.
    static func picture(of face: GetFace, in look: Look) -> CGImage? {
        guard let word = Word(face) else { return nil }
        return pictures[Key(word: word, look: look)]
    }

    /// Draws the three pictures of `look`, once. Not during a view update: `ImageRenderer` runs an update of its own.
    static func prepare(_ look: Look) {
        guard prepared.insert(look).inserted else { return }
        for word in Word.allCases {
            let button = NativeGetButton(face: word.face, size: .small, action: {})
                .fixedSize()
                .environment(\.colorScheme, look.colorScheme)
                .environment(\.appearsActive, look.appearsActive)
                .environment(\.displayScale, look.scale)
            let renderer = ImageRenderer(content: button)
            renderer.scale = look.scale
            renderer.isOpaque = false
            pictures[Key(word: word, look: look)] = renderer.cgImage
        }
    }
}

/// Has the pills' pictures drawn for the look of the view it is on (`PillPictures.prepare`).
struct PillPicturePreparation: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.displayScale) private var displayScale

    func body(content: Content) -> some View {
        let look = PillPictures.Look(colorScheme: colorScheme, appearsActive: appearsActive, scale: displayScale)
        content.task(id: look) { PillPictures.prepare(look) }
    }
}
