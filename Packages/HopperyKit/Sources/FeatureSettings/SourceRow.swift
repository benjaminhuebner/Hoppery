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
                    .help("Drag to change the order. The source highest in the list wins.")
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
                Toggle("Use \(source.name)", isOn: Binding(
                    get: { source.isEnabled },
                    set: { model.setSource(source.id, enabled: $0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .goldSwitch()
                .help(source.isEnabled ? "Turn off \(source.name)" : "Turn on \(source.name)")
            }
            if canReorder {
                moreMenu
            }
        }
        .padding(.vertical, Theme.Spacing.xxs)
        .help(ifAny: source.canBeTurnedOff ? nil : "Hoppery installs Mac apps with \(source.name), so it stays on.")
        .contextMenu { menuItems }
        .modifier(MoveActions(isEnabled: canReorder, move: move(by:)))
    }

    // MARK: Text

    private var subtitle: String {
        var parts: [String] = []
        let status = model.managerStatus[source.kind]
        if status == .unknown {
            parts.append("Checking…")
        } else if let status, !status.isInstalled {
            parts.append("Not installed")
        } else {
            parts.append(source.kind == .homebrew ? "Built in · reviewed by Homebrew" : "Faster installs of command line tools")
        }
        if source.kind == .zerobrew { parts.append("Beta") }
        if !source.isEnabled { parts.append("Off") }
        return parts.joined(separator: " · ")
    }

    private var accessibilityLabel: String {
        let required = source.canBeTurnedOff ? "" : ", required"
        return canReorder ? "Priority \(position) of \(count), \(source.name), \(subtitle)\(required)"
            : "\(source.name), \(subtitle)\(required)"
    }

    // MARK: Controls

    private var moreMenu: some View {
        Menu {
            menuItems
        } label: {
            Label("More", systemImage: "ellipsis.circle")
                .labelStyle(.iconOnly)
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(.brewTextSecondary)
        .help("More")
        .accessibilityLabel("More options for \(source.name)")
    }

    @ViewBuilder
    private var menuItems: some View {
        if canReorder {
            Button("Move Up") { move(by: -1) }
                .disabled(position <= 1)
            Button("Move Down") { move(by: 1) }
                .disabled(position >= count)
            Divider()
        }
        if let homepage = source.homepage, homepage.isWebURL {
            Button("Open Website") { NSWorkspace.shared.open(homepage) }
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
                .accessibilityAction(named: "Move Up") { move(-1) }
                .accessibilityAction(named: "Move Down") { move(1) }
        } else {
            content
        }
    }
}
