//
//  DisclosureChevron.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 23.07.26.
//

import SwiftUI

/// The small chevron of a "Show …" / "Hide …" control: it points right and turns down while the content is open.
/// It takes the foreground style around it.
///
/// ```swift
/// Button { isExpanded.toggle() } label: {
///     HStack(spacing: 4) {
///         Text(isExpanded ? "Hide Items" : "Show Items")
///         DisclosureChevron(isExpanded: isExpanded)
///     }
/// }
/// ```
public struct DisclosureChevron: View {
    private let isExpanded: Bool

    public init(isExpanded: Bool) {
        self.isExpanded = isExpanded
    }

    public var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 9, weight: .bold))
            .rotationEffect(.degrees(isExpanded ? 90 : 0))
    }
}
