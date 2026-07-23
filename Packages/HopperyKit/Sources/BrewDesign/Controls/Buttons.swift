//
//  Buttons.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 23.07.26.
//

import SwiftUI

// MARK: - Pill size

/// Height and minimum width of pills (buttons, the Get pill).
public enum PillSize: Sendable, Hashable {
    /// Rows, cards, lists.
    case small
    /// Product page and hero.
    case large

    public var height: CGFloat {
        switch self {
        case .small: 26
        case .large: 29
        }
    }

    /// Minimum width of the pills BrewDesign draws itself (the queued and liquid faces, the installed mark,
    /// placeholders), so they line up in columns. The native Get / Open / Update buttons size themselves.
    public var minWidth: CGFloat {
        switch self {
        case .small: 70
        case .large: 92
        }
    }

    var horizontalPadding: CGFloat {
        switch self {
        case .small: 14
        case .large: 20
        }
    }

    /// The label font of the action pills (Get, Update, `.pillButton(.primary)`).
    var font: Font {
        switch self {
        case .small: .system(size: 12, weight: .semibold)
        case .large: .system(size: 13, weight: .semibold)
        }
    }

    /// The label's minimum frame inside the native bezel, which sets the pill's height and minimum width.
    var labelMinWidth: CGFloat {
        switch self {
        case .small: 44
        case .large: 64
        }
    }

    /// See `labelMinWidth`.
    var labelMinHeight: CGFloat {
        switch self {
        case .small: 18
        case .large: 17
        }
    }

    /// Side of the stop square shown on a working Get pill.
    var stopSide: CGFloat {
        switch self {
        case .small: 8
        case .large: 10
        }
    }
}

// MARK: - Action label

/// The label color on the yellow action fill (`brewAction`), shared by Get, Update and `.pillButton(.primary)`.
///
/// In an inactive window, or disabled, macOS draws the prominent bezel gray, where the dark label would be nearly
/// invisible in Dark Mode, so the label takes the system's label color whenever the yellow isn't there.
struct ActionLabelStyle {
    let isEnabled: Bool
    let appearsActive: Bool

    /// Enabled in an active window: `brewOnAction`. Inactive window: `.primary`. Disabled: `.secondary`.
    var style: AnyShapeStyle {
        guard isEnabled else { return AnyShapeStyle(.secondary) }
        return appearsActive ? AnyShapeStyle(Color.brewOnAction) : AnyShapeStyle(.primary)
    }
}

// MARK: - Pill buttons

/// Visual weight of a pill button (`View.pillButton(_:size:)`).
public enum PillKind: Sendable, Hashable {
    /// The one main action on screen (at most one per view, besides the per-row Get/Update): yellow fill
    /// (`brewAction`), dark label, the same as the list Get pill.
    case primary
    /// Quiet actions (Open, Check for Updates, Try Again): bordered.
    case neutral
    /// Confirming something destructive (Uninstall in the sheet that confirms it): red fill. Never the default button.
    case destructive
}

extension View {
    /// Styles a button as a capsule built on the macOS controls (`.borderedProminent` / `.bordered`), so it draws
    /// its bezel, pressed and disabled states like every other Mac button. Labels are title case ("Update All"),
    /// never capitals.
    ///
    /// ```swift
    /// Button("Update All") { … }.pillButton(.primary)
    /// Button("Check for Updates") { … }.pillButton(.neutral, size: .large)
    /// ```
    public func pillButton(_ kind: PillKind = .primary, size: PillSize = .small) -> some View {
        modifier(PillButtonModifier(kind: kind, size: size))
    }
}

private struct PillButtonModifier: ViewModifier {
    let kind: PillKind
    let size: PillSize

    @ViewBuilder
    func body(content: Content) -> some View {
        let sized = content
            .buttonBorderShape(.capsule)
            .controlSize(size == .large ? .large : .regular)
        switch kind {
        case .neutral:
            sized.buttonStyle(.bordered)
        case .destructive:
            sized.buttonStyle(.borderedProminent).tint(.red)
        case .primary:
            sized.buttonStyle(ActionProminentButtonStyle(size: size))
        }
    }
}

/// The yellow prominent capsule with the dark label. macOS ignores a foreground style set on a prominent button, so
/// the label gets it directly; the system still draws the bezel, pressed and disabled states.
private struct ActionProminentButtonStyle: PrimitiveButtonStyle {
    let size: PillSize

    func makeBody(configuration: Configuration) -> some View {
        ActionProminentButton(configuration: configuration, size: size)
    }
}

private struct ActionProminentButton: View {
    let configuration: PrimitiveButtonStyleConfiguration
    let size: PillSize
    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(role: configuration.role, action: configuration.trigger) {
            configuration.label
                .font(size.font)
                .lineLimit(1)
                .frame(minWidth: size.labelMinWidth, minHeight: size.labelMinHeight)
                .foregroundStyle(ActionLabelStyle(isEnabled: isEnabled, appearsActive: appearsActive).style)
        }
        .buttonStyle(.borderedProminent)
        .tint(.brewAction)
    }
}

// MARK: - Text button style

/// A plain text button: "See All", a link, a quiet action next to a pill. No background and no hover change; it dims
/// only while pressed, and turns tertiary when disabled.
///
/// ```swift
/// Button("See All") { … }.buttonStyle(.brewText)
/// Button("Uninstall…") { … }.buttonStyle(.brewText(.secondary))
/// ```
public struct TextButtonStyle: ButtonStyle {
    public enum Tone: Sendable, Hashable {
        /// `brewGoldText`: links and "See All".
        case gold
        /// `brewTextSecondary`: secondary actions next to a pill.
        case secondary
    }

    private let tone: Tone

    public init(_ tone: Tone = .gold) {
        self.tone = tone
    }

    public func makeBody(configuration: Configuration) -> some View {
        TextButtonLabel(configuration: configuration, tone: tone)
    }

    private struct TextButtonLabel: View {
        let configuration: Configuration
        let tone: Tone
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(tone == .gold ? Theme.Typography.seeAll : Theme.Typography.body)
                .foregroundStyle(isEnabled ? color : Color.brewTextTertiary)
                .opacity(configuration.isPressed ? 0.55 : 1)
                .contentShape(.rect)
        }

        private var color: Color {
            switch tone {
            case .gold: .brewGoldText
            case .secondary: .brewTextSecondary
            }
        }
    }
}

extension ButtonStyle where Self == TextButtonStyle {
    /// Gold text button ("See All", links).
    public static var brewText: TextButtonStyle { TextButtonStyle() }

    public static func brewText(_ tone: TextButtonStyle.Tone) -> TextButtonStyle {
        TextButtonStyle(tone)
    }
}

#Preview("Pills and text buttons") {
    BrewPreviewPair {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            ForEach([PillSize.small, .large], id: \.self) { size in
                HStack(spacing: Theme.Spacing.m) {
                    Button("Update") {}.pillButton(.primary, size: size)
                    Button("Open") {}.pillButton(.neutral, size: size)
                    Button("Install") {}.pillButton(.primary, size: size).disabled(true)
                }
            }
            HStack(spacing: Theme.Spacing.m) {
                Button("Uninstall") {}.pillButton(.destructive)
                Button("Check for Updates") {}.pillButton(.neutral, size: .large)
                Button("Update All") {}.pillButton(.primary, size: .large)
            }
            HStack(spacing: Theme.Spacing.l) {
                Button("See All") {}.buttonStyle(.brewText)
                Button("Uninstall…") {}.buttonStyle(.brewText(.secondary))
            }
        }
    }
    .frame(width: 900, height: 260)
}
