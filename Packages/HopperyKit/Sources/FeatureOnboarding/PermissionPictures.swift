//
//  PermissionPictures.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 25.10.26.
//

import AppKit
import BrewCore
import BrewDesign
import SwiftUI

// The pictures on the permission pages: what the user will see in System Settings, or macOS's question, with the
// pointer moving onto the thing to click. Both stand at the column's leading edge, so title, lead, picture and
// caption share one left edge, with no well or shadow around them.

// MARK: - System Settings

/// A small System Settings window showing the pane where Hoppery must be turned on; once per appearance a pointer
/// presses its switch. Reduce Motion shows the last frame; once granted, the switch stays on and the pointer fades.
struct SystemSettingsPicture: View {
    /// The pane's title as System Settings shows it: "Login Items & Extensions", "App Management", "Full Disk Access".
    let pane: String
    /// The label above Hoppery's row, or nil.
    var section: String?
    /// The list has + and − buttons under it (App Management, Full Disk Access).
    var listButtons = false
    /// The permission is in place.
    var isGranted = false

    /// The section of Login Items & Extensions that lists Hoppery's helper, as System Settings names it: "App
    /// Background Activity" on macOS 26, "Background App Activity" from macOS 27 on.
    static var backgroundSection: String {
        if #available(macOS 27, *) {
            String(localized: "Background App Activity", bundle: #bundle)
        } else {
            String(localized: "App Background Activity", bundle: #bundle)
        }
    }

    static var loginItemsPane: String {
        String(localized: "Login Items & Extensions", bundle: #bundle)
    }

    var body: some View {
        PointerScene(isGranted: isGranted) { pose in
            window(switchOn: isGranted ? 1 : pose.toggle)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(localized("In System Settings, \(pane): turn on Hoppery."))
    }

    private func window(switchOn: Double) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Theme.Spacing.s) {
                Image(systemName: "chevron.left")
                    .font(Theme.Typography.groupLabel)
                    .foregroundStyle(Color.brewTextTertiary)
                Text(pane)
                    .font(Theme.Typography.rowTitle)
                    .foregroundStyle(OnboardingColor.text)
            }
            .padding(.horizontal, Theme.Spacing.m)
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            OnboardingSeparator()
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                if let section {
                    Text(section)
                        .font(Theme.Typography.secondary.weight(.medium))
                        .foregroundStyle(OnboardingColor.text2)
                        .padding(.leading, Theme.Spacing.xxs)
                }
                VStack(spacing: 0) {
                    HStack(spacing: Theme.Spacing.s) {
                        BrewIcon(size: 24)
                        Text(verbatim: "Hoppery")
                            .font(Theme.Typography.body.weight(.medium))
                            .foregroundStyle(OnboardingColor.text)
                        Spacer(minLength: 0)
                        MiniSwitch(progress: switchOn)
                            // The arrow's tip clicks the track left of the knob: its body then hangs below the
                            // switch, and the knob at the right end stays in view in the last frame.
                            .pointerTarget(at: UnitPoint(x: 0.3, y: 0.65))
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 40)
                    if listButtons {
                        OnboardingSeparator()
                        HStack(spacing: Theme.Spacing.m) {
                            Image(systemName: "plus")
                            Image(systemName: "minus")
                                .foregroundStyle(Color.brewTextTertiary)
                        }
                        .font(Theme.Typography.secondary.weight(.medium))
                        .foregroundStyle(OnboardingColor.text2)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
                    }
                }
                .background(Color.brewSurface, in: .rect(cornerRadius: 8, style: .continuous))
            }
            .padding(10)
        }
        .frame(width: 336)
        .background(shape.fill(Color.brewCanvas))
        .overlay(shape.strokeBorder(Color.brewHairline))
    }
}

extension Color {
    /// The accent macOS's own windows draw with (System Settings, the privacy alert): blue with Multicolor, the
    /// macOS default, else the user's chosen accent. Inside Hoppery `controlAccentColor` resolves Multicolor to
    /// Hoppery's gold AccentColor, which the real switch and alert never show. Only for the pictures of macOS; the
    /// onboarding's own selection keeps `Color.accentColor`.
    fileprivate static var systemAccent: Color {
        UserDefaults.standard.object(forKey: "AppleAccentColor") == nil
            ? Color(nsColor: .systemBlue)
            : Color(nsColor: .controlAccentColor)
    }
}

/// A drawn macOS switch (not a control): `progress` 0 is off (gray), 1 is on (macOS's accent, `systemAccent`).
private struct MiniSwitch: View {
    let progress: Double

    var body: some View {
        let knob: CGFloat = 15
        Capsule()
            .fill(Color.brewFill)
            .overlay(Capsule().fill(Color.systemAccent).opacity(progress))
            .frame(width: 32, height: 19)
            .overlay(alignment: .leading) {
                Circle()
                    .fill(.white)
                    .overlay(Circle().strokeBorder(Color.brewHairline, lineWidth: 0.5))
                    .frame(width: knob, height: knob)
                    .offset(x: 2 + (32 - knob - 4) * progress)
            }
    }
}

// MARK: - macOS's question

/// macOS's question about other apps' data, as it appears: Hoppery's icon, "“Hoppery” would like to access data
/// from other apps." and Don't Allow / Allow. The pointer moves onto Allow and presses it, once per appearance.
struct MacAlertPicture: View {
    /// The permission is in place: the pointer fades away.
    var isGranted = false

    var body: some View {
        PointerScene(isGranted: isGranted) { pose in
            alert(pressed: isGranted ? 0 : (1 - pose.press) * 10)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(localized("macOS asks whether “Hoppery” may access data from other apps. Click Allow."))
    }

    /// - Parameter pressed: 0…1, how far Allow is pressed down.
    private func alert(pressed: Double) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return VStack(spacing: 0) {
            BrewIcon(size: 40)
            // macOS's own wording, in the language macOS shows it.
            Text("“Hoppery” would like to access data from other apps.", bundle: #bundle)
                .font(Theme.Typography.rowTitle)
                .foregroundStyle(OnboardingColor.text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
            HStack {
                AlertButton(title: String(localized: "Don’t Allow", bundle: #bundle), fill: Color.brewFill,
                            label: OnboardingColor.text)
                Spacer(minLength: 0)
                AlertButton(title: String(localized: "Allow", bundle: #bundle), fill: Color.systemAccent, label: .white)
                    .brightness(-0.08 * pressed)
                    // Beside the word, so the pointer doesn't cover it.
                    .pointerTarget(at: UnitPoint(x: 0.8, y: 0.55))
            }
            .padding(.top, Theme.Spacing.m)
        }
        .padding(Theme.Spacing.cardPadding)
        .frame(width: 248)
        .background(shape.fill(Color.brewCanvas))
        .overlay(shape.strokeBorder(Color.brewHairline))
    }
}

/// A drawn alert button (not a control), 24 × 100.
private struct AlertButton: View {
    let title: String
    let fill: Color
    let label: Color

    var body: some View {
        Text(verbatim: title)
            .font(OnboardingFont.body)
            .foregroundStyle(label)
            .lineLimit(1)
            .frame(width: 100, height: 24)
            .background(fill, in: .capsule)
    }
}

// MARK: - Pointer

/// Where the pointer is during the picture's little film. Distances are from the target's center.
struct PointerPose {
    var dx: CGFloat = 64
    var dy: CGFloat = 36
    /// 1 at rest, 0.9 while pressing.
    var press: CGFloat = 1
    /// 0 → 1: the switch turning on.
    var toggle: Double = 0

    /// The last frame: the pointer on the target, the switch on.
    static let end = PointerPose(dx: 0, dy: 0, press: 1, toggle: 1)
}

/// Lays out a picture whose content marks one view with `.pointerTarget()`, draws the system's arrow pointer over it
/// and plays the film once per appearance: from 0.5 s to 1.1 s the pointer glides onto the target (ease in and out),
/// presses it for 0.12 s and at 1.2 s the switch turns on (0.22 s, no bounce). Reduce Motion shows the last frame.
private struct PointerScene<Content: View>: View {
    let isGranted: Bool
    @ViewBuilder let content: (PointerPose) -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var play = 0

    var body: some View {
        KeyframeAnimator(initialValue: reduceMotion || isGranted ? PointerPose.end : PointerPose(), trigger: play) { pose in
            content(pose)
                .overlayPreferenceValue(PointerTargetKey.self) { anchor in
                    GeometryReader { proxy in
                        if let anchor {
                            let target = proxy[anchor]
                            PointerImage(press: pose.press)
                                .position(x: target.x + pose.dx, y: target.y + pose.dy)
                        }
                    }
                    .opacity(isGranted ? 0 : 1)
                    .animation(.easeOut(duration: 0.2), value: isGranted)
                }
        } keyframes: { _ in
            KeyframeTrack(\.dx) {
                LinearKeyframe(64, duration: 0.5)
                LinearKeyframe(0, duration: 0.6, timingCurve: .easeInOut)
            }
            KeyframeTrack(\.dy) {
                LinearKeyframe(36, duration: 0.5)
                LinearKeyframe(0, duration: 0.6, timingCurve: .easeInOut)
            }
            KeyframeTrack(\.press) {
                LinearKeyframe(1, duration: 1.1)
                LinearKeyframe(0.9, duration: 0.05)
                LinearKeyframe(0.9, duration: 0.02)
                LinearKeyframe(1, duration: 0.05)
            }
            KeyframeTrack(\.toggle) {
                LinearKeyframe(0, duration: 1.2)
                SpringKeyframe(1, duration: 0.22, spring: Spring(duration: 0.22, bounce: 0))
            }
        }
        // At the column's leading edge, under the text it belongs to.
        .frame(maxWidth: .infinity, alignment: .leading)
        .allowsHitTesting(false)
        .onAppear {
            if !reduceMotion, !isGranted { play += 1 }
        }
    }
}

/// The system's arrow pointer, its hot spot on the point it's positioned at. Pressing scales it around the hot spot.
private struct PointerImage: View {
    let press: CGFloat

    var body: some View {
        let cursor = NSCursor.arrow
        let size = cursor.image.size
        let hotSpot = cursor.hotSpot
        Image(nsImage: cursor.image)
            .scaleEffect(press, anchor: UnitPoint(x: hotSpot.x / size.width, y: hotSpot.y / size.height))
            // `position` places the image's center; move it so the hot spot lands there instead.
            .offset(x: size.width / 2 - hotSpot.x, y: size.height / 2 - hotSpot.y)
            .accessibilityHidden(true)
    }
}

nonisolated private struct PointerTargetKey: PreferenceKey {
    static var defaultValue: Anchor<CGPoint>? { nil }

    static func reduce(value: inout Anchor<CGPoint>?, nextValue: () -> Anchor<CGPoint>?) {
        value = value ?? nextValue()
    }
}

extension View {
    /// Marks the point the pointer of a permission picture moves onto: the control's center, or `point` in it.
    fileprivate func pointerTarget(at point: UnitPoint = .center) -> some View {
        anchorPreference(key: PointerTargetKey.self, value: .unitPoint(point)) { $0 }
    }
}
