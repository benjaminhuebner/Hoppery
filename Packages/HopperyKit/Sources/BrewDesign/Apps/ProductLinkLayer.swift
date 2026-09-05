//
//  ProductLinkLayer.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 05.09.26.
//

import BrewCore
import SwiftUI

/// A clickable layer behind a card's content that opens the product page. Content above passes clicks through
/// (`allowsHitTesting(false)`) except its controls, so the Get pill stays its own button and buttons never nest.
///
/// ```swift
/// content.background { ProductLinkLayer(app: app) }
/// ```
public struct ProductLinkLayer: View {
    private let app: CatalogApp

    public init(app: CatalogApp) {
        self.app = app
    }

    public var body: some View {
        NavigationLink(value: app.id) {
            Color.clear.contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(app.name)
        .accessibilityHint("Shows details")
    }
}
