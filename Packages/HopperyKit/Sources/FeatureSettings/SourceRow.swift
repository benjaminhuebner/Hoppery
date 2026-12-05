//
//  SourceRow.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 05.11.26.
//

import AppKit
import BrewCore
import BrewDesign
import SwiftUI

/// A package manager in Settings → Sources: logo, name, status, Install or Update and, for zerobrew, its switch.
/// Homebrew is required and has no switch. The grip and Move Up / Move Down show only when there is an order to change.
struct SourceRow: View {
    let source: PackageSource
    /// 1-based priority among the rows shown.
    let position: Int
    let count: Int

    private var canReorder: Bool { count > 1 }

    @EnvironmentModel private var model

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            // The order is the priority. Move Up and Move Down are in the row's menu for the keyboard and VoiceOver.
            if canReorder {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.brewTextTertiary)
                    .frame(width: Theme.Spacing.l)
                    .help(localized("Drag to change the order. If more than one source offers an app, Hoppery uses the one highest in the list."))
                    .accessibilityHidden(true)
            }
            SourceIcon(kind: source.kind, size: Theme.IconSize.row)
                .frame(width: Theme.IconSize.row, height: Theme.IconSize.row)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(source.name)
                    .lineLimit(1)
                Text(subtitle)
                    .captionText()
                    .lineLimit(1)
                    .accessibilityLabel(accessibilityLabel)
                ManagerStatusLines(kind: source.kind, style: .actionable)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: Theme.Spacing.s)
            ManagerActionButton(kind: source.kind)
            if source.canBeTurnedOff {
                Toggle(localized("Use \(source.name)"), isOn: Binding(
                    get: { source.isEnabled },
                    set: { model.setSource(source.id, enabled: $0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .goldSwitch()
                .help(source.isEnabled ? localized("Turn off \(source.name)") : localized("Turn on \(source.name)"))
            }
            if canReorder {
                moreMenu
            }
        }
        .padding(.vertical, Theme.Spacing.xxs)
        .help(ifAny: source.canBeTurnedOff
            ? nil : String(localized: "Hoppery installs Mac apps with \(source.name), so it stays on.", bundle: #bundle))
        .contextMenu { menuItems }
        .modifier(MoveActions(isEnabled: canReorder, move: move(by:)))
    }

    // MARK: Text

    private var subtitle: String {
        var parts: [String] = []
        let status = model.managerStatus[source.kind]
        if status == .unknown {
            parts.append(String(localized: "Checking…", bundle: #bundle))
        } else if let status, !status.isInstalled {
            parts.append(String(localized: "Not installed", bundle: #bundle))
        } else {
            parts.append(source.kind == .homebrew
                ? String(localized: "Built in · reviewed by Homebrew", bundle: #bundle)
                : String(localized: "Faster installs of command line tools", bundle: #bundle))
        }
        if source.kind == .zerobrew { parts.append(String(localized: "Beta", bundle: #bundle)) }
        if !source.isEnabled { parts.append(String(localized: "Off", bundle: #bundle)) }
        return parts.joined(separator: " · ")
    }

    private var accessibilityLabel: String {
        let name = source.name
        switch (canReorder, source.canBeTurnedOff) {
        case (true, true):
            return String(localized: "Priority \(position) of \(count), \(name), \(subtitle)", bundle: #bundle)
        case (true, false):
            return String(localized: "Priority \(position) of \(count), \(name), \(subtitle), required", bundle: #bundle)
        case (false, true):
            return "\(name), \(subtitle)"
        case (false, false):
            return String(localized: "\(name), \(subtitle), required", bundle: #bundle)
        }
    }

    // MARK: Controls

    private var moreMenu: some View {
        Menu {
            menuItems
        } label: {
            Label(localized("More"), systemImage: "ellipsis.circle")
                .labelStyle(.iconOnly)
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(.brewTextSecondary)
        .help(localized("More"))
        .accessibilityLabel(localized("More options for \(source.name)"))
    }

    @ViewBuilder
    private var menuItems: some View {
        if canReorder {
            Button(localized("Move Up")) { move(by: -1) }
                .disabled(position <= 1)
            Button(localized("Move Down")) { move(by: 1) }
                .disabled(position >= count)
            Divider()
        }
        if let homepage = source.homepage, homepage.isWebURL {
            Button(localized("Open Website")) { NSWorkspace.shared.open(homepage) }
        }
    }

    private func move(by delta: Int) {
        withBrewAnimation(Theme.Motion.snappy) {
            model.moveSource(source.id, by: delta)
        }
    }
}

/// VoiceOver's Move Up and Move Down, only where there is an order to change.
private struct MoveActions: ViewModifier {
    let isEnabled: Bool
    let move: (Int) -> Void

    func body(content: Content) -> some View {
        if isEnabled {
            content
                .accessibilityAction(named: localized("Move Up")) { move(-1) }
                .accessibilityAction(named: localized("Move Down")) { move(1) }
        } else {
            content
        }
    }
}
