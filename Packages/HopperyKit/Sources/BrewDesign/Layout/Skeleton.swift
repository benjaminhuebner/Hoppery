//
//  Skeleton.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 27.07.26.
//

import SwiftUI

/// A static `brewFill` rounded placeholder for loading layouts, sized like the content that will replace it. No
/// shimmer or pulse: the content fades in over it.
///
/// ```swift
/// VStack(alignment: .leading) {
///     SkeletonShape(width: 160, height: 12)
///     SkeletonShape(width: 220, height: 10)
/// }
/// ```
public struct SkeletonShape: View {
    private let width: CGFloat?
    private let height: CGFloat?
    private let radius: CGFloat

    /// - Parameters:
    ///   - width: fixed width, or nil to fill.
    ///   - height: fixed height, or nil to fill.
    ///   - radius: corner radius (default: half the height for text lines, else 6).
    public init(width: CGFloat? = nil, height: CGFloat? = nil, radius: CGFloat? = nil) {
        self.width = width
        self.height = height
        self.radius = radius ?? min((height ?? 12) / 2, 6)
    }

    /// The placeholder of a pill button of that size.
    public static func pill(_ size: PillSize = .small) -> SkeletonShape {
        SkeletonShape(width: size.minWidth, height: size.height, radius: size.height / 2)
    }

    public var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(.brewFill)
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil, maxHeight: height == nil ? .infinity : nil)
    }
}
