//
//  OnboardingComponents.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 25.10.26.
//

import BrewCore
import BrewDesign
import SwiftUI

// MARK: - Header

/// Step title (26 bold, one line) and one lead sentence (14, secondary). Every step puts it at the same place.
struct StepHeader: View {
    let title: String
    let lead: String

    init(_ title: String, lead: String) {
        self.title = title
        self.lead = lead
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text(title)
                .font(OnboardingFont.title)
                .foregroundStyle(OnboardingColor.text)
                // One line on every page: the longest title is 2 points wider than the column and shrinks by less
                // than half a point.
                .lineLimit(1)
                .minimumScaleFactor(0.9)
                .contentTransition(.opacity)
                .accessibilityAddTraits(.isHeader)
            // A lead of two lines breaks into two about equal lines.
            BalancedLines {
                Text(lead)
                    .font(OnboardingFont.lead)
                    .lineSpacing(4)
                    .foregroundStyle(OnboardingColor.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: OnboardingMetrics.columnWidth, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Balanced lines

/// Breaks a wrapping text into lines of about equal length, like CSS's `text-wrap: balance`: the text is laid out at
/// the narrowest width that still needs no more lines than the offered width does, so a paragraph never ends in one
/// stranded word. A text that fits on one line keeps its own width.
///
/// Measured once per offered width (a binary search of about nine measurements). Only for short texts that aren't in
/// a list.
struct BalancedLines: Layout {
    struct Cache {
        /// Offered width → the balanced width.
        var widths: [CGFloat: CGFloat] = [:]
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        guard let text = subviews.first else { return .zero }
        guard let width = balancedWidth(for: proposal, text: text, cache: &cache) else {
            return text.sizeThatFits(proposal)
        }
        return text.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        guard let text = subviews.first else { return }
        let width = balancedWidth(for: proposal, text: text, cache: &cache) ?? bounds.width
        text.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: width, height: nil))
    }

    /// Passes the text's baselines on, so a balanced text still lines up with a symbol beside it.
    func explicitAlignment(
        of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews,
        cache: inout Cache
    ) -> CGFloat? {
        guard let text = subviews.first else { return nil }
        let width = balancedWidth(for: proposal, text: text, cache: &cache) ?? bounds.width
        return bounds.minY + text.dimensions(in: ProposedViewSize(width: width, height: nil))[guide]
    }

    /// The narrowest width at which the text is as tall as at the offered width; nil without a finite offer.
    private func balancedWidth(for proposal: ProposedViewSize, text: LayoutSubview, cache: inout Cache) -> CGFloat? {
        guard let offered = proposal.width, offered.isFinite, offered > 0 else { return nil }
        if let known = cache.widths[offered] { return known }
        var result = offered
        let oneLine = text.sizeThatFits(.unspecified).width
        if oneLine <= offered {
            result = oneLine
        } else {
            // Height never grows with width, so the narrowest width with the offered width's height is found by
            // halving: `high` always keeps that height, `low` never does.
            let height = text.sizeThatFits(ProposedViewSize(width: offered, height: nil)).height
            var low: CGFloat = 0
            var high = offered
            while high - low > 1 {
                let middle = (low + high) / 2
                if text.sizeThatFits(ProposedViewSize(width: middle, height: nil)).height > height + 0.5 {
                    low = middle
                } else {
                    high = middle
                }
            }
            result = min(high.rounded(.up), offered)
        }
        cache.widths[offered] = result
        return result
    }
}

// MARK: - Grouped box

/// Rows in a card (`brewSurface`, hairline border, radius 12), divided by hairlines inset 16.
struct OnboardingGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { subviews in
                ForEach(subviews) { subview in
                    if subview.id != subviews.first?.id {
                        OnboardingSeparator()
                            .padding(.horizontal, Theme.Spacing.cardPadding)
                    }
                    subview
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardChrome()
    }
}

/// The 1-point hairline between the rows of a group.
struct OnboardingSeparator: View {
    var body: some View {
        Rectangle()
            .fill(OnboardingColor.separator)
            .frame(height: 1)
    }
}

extension View {
    /// A row in an `OnboardingGroup`: 44 points high at least, 16 points from the sides.
    func onboardingRow() -> some View {
        padding(.horizontal, Theme.Spacing.cardPadding)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }
}

/// A row's title (13 semibold) and one or more lines of secondary text (12) under it, or the title alone.
struct RowLabel: View {
    let title: String
    let detail: Text?

    /// - Parameter detail: the line under the title; nil shows the title alone.
    init(title: String, detail: String?) {
        self.title = title
        self.detail = detail.map { Text(verbatim: $0) }
    }

    /// A detail with its own styling, such as a monospaced path; nil shows the title alone.
    init(title: String, detailText: Text?) {
        self.title = title
        self.detail = detailText
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
            Text(title)
                .font(OnboardingFont.rowTitle)
                .foregroundStyle(OnboardingColor.text)
            if let detail {
                detail
                    .font(OnboardingFont.small)
                    .foregroundStyle(OnboardingColor.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
    }
}

// MARK: - Buttons

/// The label of the action button: dark text on the yellow action fill; the system's label color when the window is
/// inactive (macOS then draws the bezel gray), secondary when disabled. The same rule as the app's Get and Update
/// pills.
struct AccentButtonLabel: View {
    let title: String
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.appearsActive) private var appearsActive

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .fontWeight(.semibold)
            .foregroundStyle(!isEnabled ? AnyShapeStyle(.secondary)
                : appearsActive ? AnyShapeStyle(OnboardingColor.onAccent) : AnyShapeStyle(.primary))
    }
}

extension View {
    /// The onboarding's primary button: the native prominent capsule in the app's one action color (`brewAction`),
    /// whatever accent the user chose. Pair it with `AccentButtonLabel`.
    func accentCapsuleButton() -> some View {
        buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .tint(.brewAction)
    }

    /// A quiet button: the native bordered capsule in gray with label-color text. The window's accent tint is taken
    /// off, or the system would draw it in the accent.
    func capsuleButton(large: Bool = true) -> some View {
        buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(large ? .large : .regular)
            .tint(nil as Color?)
            .foregroundStyle(OnboardingColor.text)
    }
}

// MARK: - Permission pages

/// What to do for a permission page's step, under its picture (13, secondary). As high as the granted line that
/// takes its place, so the page doesn't move then.
struct PermissionCaption: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        // Two lines break evenly.
        BalancedLines {
            Text(text)
                .font(OnboardingFont.body)
                .lineSpacing(2)
                .foregroundStyle(OnboardingColor.text2)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
        }
        .frame(maxWidth: .infinity, minHeight: OnboardingMetrics.actionRowHeight, alignment: .leading)
    }
}

/// The way on without a page's permission (`OnboardingFlow.alternative`): one sentence saying what going without
/// means and a text button named for what it does, on one line above the footer. Quiet on purpose: the accent button
/// under it is the page's step.
struct PermissionAlternativeLine: View {
    let alternative: PermissionAlternative
    let choose: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
            Text(alternative.sentence)
                .font(OnboardingFont.body)
                .foregroundStyle(OnboardingColor.text2)
            Button(alternative.button, action: choose)
                .buttonStyle(.brewText)
                .disabled(!alternative.isEnabled)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// "Getting ready…" with a small spinner, where a button will appear once there is something to press.
struct PreparingLabel: View {
    let text: String

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            ProgressView()
                .controlSize(.small)
            Text(text)
                .font(OnboardingFont.body)
                .foregroundStyle(OnboardingColor.text2)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Where a permission page's button was, once the permission is in place: a quiet check and one line (13 semibold), at
/// the action row's height.
///
/// `isQuiet` is the outcome under steps whose checks already say it's done (the password page): no symbol, 13 regular
/// in the secondary color, so it reads as a status line and not as a third step title.
struct GrantedLabel: View {
    let text: String
    var systemImage = "checkmark.circle.fill"
    var isQuiet = false

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            if !isQuiet {
                Image(systemName: systemImage)
                    .font(.system(size: 18))
                    .foregroundStyle(OnboardingColor.success)
            }
            Text(text)
                .font(isQuiet ? OnboardingFont.body : OnboardingFont.rowTitle)
                .foregroundStyle(isQuiet ? OnboardingColor.text2 : OnboardingColor.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: OnboardingMetrics.actionRowHeight, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Where a numbered step stands.
enum PermissionStepState: Equatable {
    case current, done, upcoming
}

/// One numbered step of a page that needs two things done in order (the password page): a 22-point badge and the
/// step's title; only the current step shows its content, indented under the title. Done steps show a check, steps
/// still to come are dimmed.
struct PermissionStepRow<Content: View>: View {
    let number: Int
    let title: String
    let state: PermissionStepState
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Theme.Spacing.m) {
                badge
                Text(title)
                    .font(OnboardingFont.stepTitle)
                    .foregroundStyle(state == .upcoming ? OnboardingColor.text2 : OnboardingColor.text)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityTitle)
            .accessibilityAddTraits(.isHeader)
            if state == .current {
                content
                    .padding(.leading, OnboardingMetrics.stepContentInset)
                    .padding(.top, Theme.Spacing.m)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var badge: some View {
        switch state {
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .resizable()
                .scaledToFit()
                .foregroundStyle(OnboardingColor.success)
                .frame(width: OnboardingMetrics.stepBadge, height: OnboardingMetrics.stepBadge)
        case .current, .upcoming:
            let color = state == .current ? OnboardingColor.text : Color.brewTextTertiary
            Circle()
                .strokeBorder(color, lineWidth: state == .current ? 1.5 : 1)
                .frame(width: OnboardingMetrics.stepBadge, height: OnboardingMetrics.stepBadge)
                .overlay {
                    Text(verbatim: "\(number)")
                        .font(Theme.Typography.groupLabel)
                        .monospacedDigit()
                        .foregroundStyle(color)
                }
        }
    }

    private var accessibilityTitle: String {
        switch state {
        case .current: "Step \(number): \(title)"
        case .done: "Step \(number), done: \(title)"
        case .upcoming: "Step \(number), next: \(title)"
        }
    }
}

// MARK: - Notes and status

/// A quiet note: a symbol and secondary 12-point text. Warnings have the orange triangle and label-color text.
struct NoteLine: View {
    let text: String
    let systemImage: String
    var isWarning = false

    var body: some View {
        Label {
            // Two lines break evenly.
            BalancedLines {
                Text(text)
                    .foregroundStyle(isWarning ? OnboardingColor.text : OnboardingColor.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(isWarning ? Color.brewWarning : OnboardingColor.text2)
        }
        .labelStyle(NoteLabelStyle())
        .font(OnboardingFont.small)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(isWarning ? "Warning: \(text)" : text)
    }
}

private struct NoteLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
            configuration.icon
            configuration.title
        }
    }
}

/// The 20-point status glyph of a setup row: a quiet check when done, a ring that fills with the accent color while
/// something installs (a spinner while the amount of work is unknown), an empty ring while waiting.
struct SetupStatusIcon: View {
    enum Status: Equatable {
        case done
        case waiting
        case indeterminate
        case progress(Double)
        case failed
    }

    let status: Status

    var body: some View {
        Group {
            switch status {
            case .done:
                Image(systemName: "checkmark.circle.fill")
                    .resizable()
                    .foregroundStyle(OnboardingColor.success)
                    .accessibilityLabel("Done")
            case .failed:
                Image(systemName: "exclamationmark.circle.fill")
                    .resizable()
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color.brewDanger)
                    .accessibilityLabel("Failed")
            case .waiting:
                ProgressRing(value: 0)
                    .accessibilityLabel("Waiting")
            case .progress(let value):
                ProgressRing(value: value)
                    .accessibilityLabel("In progress")
                    .accessibilityValue(Formatters.percent(value))
            case .indeterminate:
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("In progress")
            }
        }
        .scaledToFit()
        .frame(width: 20, height: 20)
    }
}

/// A progress ring: the empty-glass gray track with the accent arc on top, from 12 o'clock.
private struct ProgressRing: View {
    let value: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle()
                .stroke(OnboardingColor.track, lineWidth: 2)
            Circle()
                .trim(from: 0, to: max(0, min(value, 1)))
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(2.5)
        .animation(reduceMotion ? nil : .linear(duration: 0.2), value: value)
    }
}

// MARK: - Choice cards

/// One answer of a question as a card: the symbol and the answer on the first line with the radio mark at the
/// trailing edge, what it means under it, and "Recommended" under that on the default. Two answers stand side by
/// side, so the question reads as one decision. Only the selection uses the accent: a 1.5-point border and the filled
/// radio. Hover lays `brewHoverFill` over an unselected card; the card stays a Button, so it takes the focus ring and
/// Space selects it.
struct ChoiceCard: View {
    let title: String
    let detail: String
    let systemImage: String
    var badge: String?
    let isSelected: Bool
    let choose: () -> Void

    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Theme.Spacing.s) {
                    Image(systemName: systemImage)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(OnboardingColor.text)
                        .frame(height: 20)
                    Text(title)
                        .font(OnboardingFont.cardTitle)
                        .foregroundStyle(OnboardingColor.text)
                    Spacer(minLength: Theme.Spacing.s)
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 18))
                        .foregroundStyle(isSelected ? Color.accentColor : OnboardingColor.text2)
                }
                // Balanced, so a description of two or three lines never ends in one word.
                BalancedLines {
                    Text(detail)
                        .font(OnboardingFont.body)
                        .lineSpacing(2)
                        .foregroundStyle(OnboardingColor.text2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, Theme.Spacing.s)
                if let badge {
                    Text(badge)
                        .font(OnboardingFont.small)
                        .foregroundStyle(OnboardingColor.text2)
                        .padding(.top, Theme.Spacing.xs)
                }
            }
            .padding(Theme.Spacing.cardPadding)
            // As tall as its content: the row of cards (`ModeStep`'s grid) gives both the taller one's height, so
            // neither has a hollow bottom.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background {
                ZStack {
                    shape.fill(OnboardingColor.box)
                    shape.fill(Color.brewHoverFill).opacity(isHovered && !isSelected ? 1 : 0)
                }
            }
            .overlay {
                // The selection is the one thing the border says.
                shape.strokeBorder(isSelected ? Color.accentColor : OnboardingColor.separator,
                                   lineWidth: isSelected ? 1.5 : 1)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .brewAnimation(Theme.Motion.hover, value: isHovered)
        .brewAnimation(Theme.Motion.snappy, value: isSelected)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(badge.map { "\(title), \($0)" } ?? title)
        .accessibilityHint(detail)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// The running app's icon at `size`, the visible squircle filling the frame: macOS icons keep about 10 % transparent
/// margin around their squircle (the 824-of-1024 grid), so the image is drawn that much larger.
struct BrewIcon: View {
    let size: CGFloat

    var body: some View {
        Color.clear
            .frame(width: size, height: size)
            .overlay {
                Image(nsImage: .brewAppIcon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size * 1024 / 824, height: size * 1024 / 824)
            }
            .accessibilityHidden(true)
    }
}
