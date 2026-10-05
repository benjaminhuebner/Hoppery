//
//  SourceIcon.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 05.10.26.
//

import AppKit
import BrewCore
import SwiftUI

// MARK: - Source icons

/// Icon for a package manager: Homebrew's logo on a white tile (its outline is black), zerobrew's filling the tile.
/// Without the logo (previews) a neutral tile shows the kind's symbol.
public struct SourceIcon: View {
    private let kind: SourceKind
    private let size: CGFloat
    private let fillsFrame: Bool

    /// - Parameter fillsFrame: the tile takes the whole frame. By default it leaves the margin app icons have, so it
    ///   lines up with them in a list.
    public init(kind: SourceKind, size: CGFloat, fillsFrame: Bool = false) {
        self.kind = kind
        self.size = size
        self.fillsFrame = fillsFrame
    }

    public var body: some View {
        let inner = fillsFrame ? size : size * Theme.IconSize.gridScale
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.icon(for: inner), style: .continuous)
        Group {
            if let logo = SourceLogo.image(for: kind) {
                Group {
                    if kind == .homebrew {
                        shape.fill(.white)
                            .overlay {
                                Image(fixed: logo, side: inner)
                                    .resizable()
                                    .interpolation(.high)
                                    .scaledToFit()
                                    .padding(inner * 0.12)
                            }
                    } else {
                        Image(fixed: logo, side: inner)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFill()
                            .clipShape(shape)
                    }
                }
                // A hairline keeps a light tile visible on a light page.
                .overlay { shape.strokeBorder(.black.opacity(0.1), lineWidth: 0.5) }
            } else {
                shape
                    .fill(.brewFill)
                    .overlay {
                        Image(systemName: kind.symbolName)
                            .font(.system(size: inner * 0.44, weight: .medium))
                            .foregroundStyle(.brewTextSecondary)
                    }
            }
        }
        .frame(width: inner, height: inner)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The package managers' own logos from the app's asset catalog (`SourceHomebrew`, `SourceZerobrew`). Nil in
/// previews, which have no app bundle.
enum SourceLogo {
    static func image(for kind: SourceKind) -> NSImage? {
        switch kind {
        case .homebrew: homebrew
        case .zerobrew: zerobrew
        }
    }

    private static let homebrew = NSImage(named: "SourceHomebrew")
    private static let zerobrew = NSImage(named: "SourceZerobrew")
}
