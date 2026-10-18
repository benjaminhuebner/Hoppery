//
//  AdminPasswordSheet.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 18.10.26.
//

import BrewCore
import SwiftUI

/// Asks once for the account password for Hoppery's helper, which checks it and keeps it in the System keychain, so
/// Homebrew's administrator steps run without a dialog.
public struct AdminPasswordSheet: View {
    @EnvironmentModel private var model
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var isSaving = false
    @State private var failure: String?
    @FocusState private var isFocused: Bool

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
            HStack(alignment: .top, spacing: Theme.Spacing.l) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 30, weight: .regular))
                    .foregroundStyle(.brewGoldText)
                    .frame(width: 44)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                    Text("Install Apps Without Your Password")
                        .panelTitle()
                    Text("Enter it once, and Hoppery installs and updates apps without asking again, also while it’s closed. It’s kept in this Mac’s keychain, for Hoppery’s helper only.")
                        .font(Theme.Typography.body)
                        .foregroundStyle(.brewTextSecondary)
                        .lineSpacing(Theme.Typography.bodyLineSpacing)
                        .fixedSize(horizontal: false, vertical: true)
                    SecureField("Password", text: $password)
                        .textFieldStyle(.roundedBorder)
                        .focused($isFocused)
                        .disabled(isSaving)
                        .onSubmit(save)
                        .padding(.top, Theme.Spacing.xs)
                    Text("To remove it, choose “Ask for my password” in Settings → Permissions.")
                        .secondaryText()
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill")
                    .font(Theme.Typography.body)
                    .foregroundStyle(.brewDanger)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: Theme.Spacing.s) {
                if isSaving {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Checking the password…")
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .pillButton(.neutral, size: .large)
                    .keyboardShortcut(.cancelAction)
                    .disabled(isSaving)
                // Saving a password installs nothing: the system's default button, not the yellow action pill.
                Button("Save", action: save)
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isSaving || password.isEmpty)
            }
        }
        .padding(Theme.Spacing.xl)
        .frame(width: 480)
        .background(Color.brewSurfaceRaised)
        .onAppear { isFocused = true }
    }

    private func save() {
        guard !password.isEmpty, !isSaving else { return }
        isSaving = true
        failure = nil
        Task {
            do {
                try await model.storeAdminPassword(password)
                dismiss()
            } catch {
                failure = error.brewMessage
                password = ""
                isFocused = true
            }
            isSaving = false
        }
    }
}
