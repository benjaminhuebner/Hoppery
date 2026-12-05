//
//  AddSourceSheet.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 05.11.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// Adds a developer's source (a Homebrew tap) from whatever the developer hands out: `user/repository`, a GitHub
/// address or any git address Homebrew can clone (`TapReference`). Adding taps and trusts it in one go
/// (`HopperyModel.addTap`). Only expert mode says "tap".
struct AddSourceSheet: View {
    @EnvironmentModel private var model
    @Environment(\.dismiss) private var dismiss

    @State private var address: String
    @State private var errorMessage: String?
    @State private var isWorking = false
    @State private var work: Task<Void, Never>?
    @FocusState private var isAddressFocused: Bool

    /// - Parameter address: the field's initial text, such as a source another Mac has
    ///   (`HopperyModel.sourcesOnOtherMacs`).
    init(address: String = "") {
        _address = State(initialValue: address)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l + Theme.Spacing.xs) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                (isExpert ? Text("Add a Tap", bundle: #bundle) : Text("Add a Developer’s Source", bundle: #bundle))
                    .panelTitle()
                (isExpert
                     ? Text("user/repository or the address of a git repository.", bundle: #bundle)
                     : Text("Enter it as the developer gave it, like acme/apps.", bundle: #bundle))
                    .secondaryText()
                    .lineLimit(1)
            }

            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                TextField(localized("Source"), text: $address, prompt: isExpert
                    ? Text("user/repository or a git address", bundle: #bundle)
                    : Text("acme/apps or a GitHub address", bundle: #bundle))
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.large)
                    .labelsHidden()
                    .textContentType(.URL)
                    .autocorrectionDisabled()
                    .focused($isAddressFocused)
                    .onSubmit(add)
                    .disabled(isWorking)
                if let errorMessage {
                    InlineNotice(errorMessage, style: .error)
                } else if !isHomebrewReady {
                    InlineNotice(String(localized: "Install Homebrew first.", bundle: #bundle), style: .info)
                }
            }

            if let tapReference {
                SourceReview(reference: tapReference)
            }

            HStack(spacing: Theme.Spacing.s) {
                if isWorking {
                    ProgressView()
                        .controlSize(.small)
                    Text("Adding…", bundle: #bundle)
                        .foregroundStyle(.brewTextSecondary)
                }
                Spacer()
                Button(localized("Cancel"), role: .cancel) {
                    work?.cancel()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                // `brew tap` can't be stopped halfway through its clone; Cancel waits for it.
                .disabled(isWorking)
                Button(primaryTitle, action: add)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canAdd)
            }
        }
        .padding(Theme.Spacing.xl)
        .frame(width: 480)
        .background(Color.brewSurfaceRaised)
        .interactiveDismissDisabled(isWorking)
        .brewAnimation(Theme.Motion.smooth, value: tapReference)
        .onChange(of: address) { _, _ in errorMessage = nil }
        .onAppear { isAddressFocused = true }
        .onDisappear { work?.cancel() }
    }

    // MARK: State

    private var isExpert: Bool { model.preferences.expertMode }

    private var isHomebrewReady: Bool { model.managerStatus[.homebrew]?.isUsable == true }

    private var tapReference: TapReference? {
        TapReference.parse(address)
    }

    private var isAlreadyAdded: Bool {
        guard let tapReference else { return false }
        return model.tapCatalog.tap(named: tapReference.name)?.isTrusted == true
    }

    private var primaryTitle: String {
        // Tapped before but not trusted yet: only the trust is missing.
        if let tapReference, model.tapCatalog.tap(named: tapReference.name) != nil {
            return String(localized: "Trust", bundle: #bundle)
        }
        return isExpert
            ? String(localized: "Add and Trust", bundle: #bundle)
            : String(localized: "Add Source", bundle: #bundle)
    }

    private var canAdd: Bool {
        !isWorking && isHomebrewReady && !isAlreadyAdded
            && !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: Actions

    private func add() {
        guard canAdd else { return }
        guard let tapReference else {
            errorMessage = isExpert
                ? String(localized: "That isn’t a tap. Enter user/repository, or the address of a git repository.",
                         bundle: #bundle)
                : String(localized: "That doesn’t look like a source. Try acme/apps or a GitHub address.",
                         bundle: #bundle)
            return
        }
        errorMessage = nil
        isWorking = true
        work = Task {
            defer { isWorking = false }
            do {
                try await model.addTap(tapReference)
                dismiss()
            } catch {
                guard !error.isCancellation else { return }
                errorMessage = error.brewMessage
            }
        }
    }
}

// MARK: - Review

/// Who a source comes from and that nobody reviewed it; expert mode adds the commands. Nothing is fetched before it
/// is added.
private struct SourceReview: View {
    let reference: TapReference

    @EnvironmentModel private var model

    private static let avatarSize: CGFloat = 32

    var body: some View {
        let existing = model.tapCatalog.tap(named: reference.name)
        let isExpert = model.preferences.expertMode

        VStack(alignment: .leading, spacing: Theme.Spacing.l + Theme.Spacing.xs) {
            HStack(spacing: Theme.Spacing.m) {
                SourceAvatar(webURL: webURL, size: Self.avatarSize)
                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                    Text(verbatim: reference.name)
                        .rowTitle()
                        .lineLimit(1)
                    Text(verbatim: reference.displayRemote)
                        .secondaryText()
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
            }
            .padding(Theme.Spacing.m)
            .background(.brewSurface, in: .rect(cornerRadius: Theme.Radius.chip, style: .continuous))

            if existing?.isTrusted == true {
                InlineNotice(String(localized: "Already one of your sources.", bundle: #bundle), style: .info)
            } else {
                VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                    if existing != nil {
                        InlineNotice(String(localized: "Homebrew already has it, but it isn’t trusted yet.",
                                            bundle: #bundle), style: .info)
                    }
                    InlineNotice(warning(isExpert: isExpert, exists: existing != nil), style: .warning)
                }
            }

            if isExpert, existing?.isTrusted != true {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text("Commands", bundle: #bundle)
                        .groupLabel()
                    if existing == nil {
                        CodeText("brew tap \(([reference.name] + (reference.remote.map { [$0] } ?? [])).joined(separator: " "))")
                    }
                    CodeText("brew trust \(reference.name)")
                }
            }
        }
    }

    /// The address the developer's picture comes from; only GitHub has one.
    private var webURL: URL? {
        let remote = reference.displayRemote
        guard remote.lowercased().hasPrefix("https://") else { return nil }
        return URL(string: remote.hasSuffix(".git") ? String(remote.dropLast(4)) : remote)
    }

    private func warning(isExpert: Bool, exists: Bool) -> String {
        switch (isExpert, exists) {
        case (true, true):
            String(localized: "Nobody reviewed this tap. Trust it only if you know who publishes it.", bundle: #bundle)
        case (true, false):
            String(localized: "Nobody reviewed this tap. Add it only if you know who publishes it.", bundle: #bundle)
        case (false, true):
            String(localized: "Nobody reviewed this source. Trust it only if you know who publishes it.",
                   bundle: #bundle)
        case (false, false):
            String(localized: "Nobody reviewed this source. Add it only if you know who publishes it.", bundle: #bundle)
        }
    }
}

// MARK: - Previews

#Preview("Add Source") {
    AddSourceSheet()
        .environment(HopperyModel.preview())
}

#Preview("Add Source, expert mode") {
    AddSourceSheet()
        .environment(HopperyModel.preview(expertMode: true))
}

#Preview("Add Source, dark") {
    AddSourceSheet()
        .environment(HopperyModel.preview())
        .preferredColorScheme(.dark)
}
