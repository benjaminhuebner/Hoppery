//
//  StorageSection.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 30.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// Settings → Advanced → Storage outside expert mode: the automatic cleanup's last result, Clean Up Now, and the
/// cache. Command line tools nothing needs are removed only on request: someone who uses Terminal may rely on them.
struct StorageSection: View {
    @EnvironmentModel private var model
    @State private var isConfirmingRemoval = false

    var body: some View {
        let state = model.housekeeping
        let isBusy = state.isCleaningUp || state.isRemovingDependencies

        Section(localized("Storage")) {
            LabeledContent {
                HStack(spacing: Theme.Spacing.s) {
                    if state.isCleaningUp {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel(localized("Cleaning up"))
                    } else if let bytes = state.reclaimableBytes, bytes > 0 {
                        Text(Formatters.byteSize(bytes))
                            .monospacedDigit()
                            .foregroundStyle(.brewTextSecondary)
                            .accessibilityLabel(localized("\(Formatters.byteSize(bytes)) can be freed"))
                    }
                    Button(localized("Clean Up Now")) {
                        Task { await model.cleanUpNow() }
                    }
                    .disabled(isBusy || !model.canCleanUp)
                }
            } label: {
                Text("Old app versions and downloads", bundle: #bundle)
                Text(summary(state, now: .now))
            }

            if let failure = state.failure {
                InlineNotice(failure, style: .error)
            }

            if !state.unneededDependencies.isEmpty {
                LabeledContent {
                    HStack(spacing: Theme.Spacing.s) {
                        if state.isRemovingDependencies {
                            ProgressView()
                                .controlSize(.small)
                                .accessibilityLabel(localized("Removing"))
                        }
                        Button(localized("Remove…")) { isConfirmingRemoval = true }
                            .disabled(isBusy)
                    }
                } label: {
                    Text("Command line tools nothing uses", bundle: #bundle)
                    Text(state.unneededDependencies.sentenceList)
                }
            }

            CacheRow()
        }
        .task { await model.refreshStorageEstimate() }
        .unneededToolsRemovalDialog(isPresented: $isConfirmingRemoval, count: state.unneededDependencies.count,
                                    noun: model.preferences.noun(for: .formula)) {
            Task { await model.removeUnneededDependencies() }
        }
    }

    /// "Cleaned up weekly · last 3 days ago, 1.2 GB freed".
    private func summary(_ state: Housekeeping, now: Date) -> String {
        if state.isCleaningUp { return String(localized: "Cleaning up…", bundle: #bundle) }
        guard let last = state.record.lastCleanup else { return String(localized: "Cleaned up weekly", bundle: #bundle) }
        let when = Formatters.relativeDateInSentence(last.date, now: now)
        if let bytes = last.freedBytes, bytes > 0 {
            let freed = Formatters.byteSize(bytes)
            return String(localized: "Cleaned up weekly · last \(when), \(freed) freed", bundle: #bundle)
        }
        return String(localized: "Cleaned up weekly · last \(when)", bundle: #bundle)
    }
}

/// Clears the catalog data and decoded images, then the apps load again.
private struct CacheRow: View {
    @EnvironmentModel private var model
    @State private var state: ClearState = .idle

    private enum ClearState: Equatable {
        case idle, clearing, cleared(Date)
    }

    var body: some View {
        Group {
            LabeledContent {
                HStack(spacing: Theme.Spacing.s) {
                    if state == .clearing {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel(localized("Clearing cache"))
                    }
                    Button(localized("Clear Cache"), action: clear)
                        .disabled(state == .clearing)
                }
            } label: {
                Text("App info and images", bundle: #bundle)
                Text(detail)
            }
            if case .cleared = state, case .failed(let message) = model.catalogPhase {
                InlineNotice(String(localized: "Couldn’t reload the apps. \(message)", bundle: #bundle),
                             style: .error)
            }
        }
    }

    private var detail: String {
        switch state {
        case .idle:
            String(localized: "Clear it if apps or icons look out of date.", bundle: #bundle)
        case .clearing:
            String(localized: "Clearing…", bundle: #bundle)
        case .cleared(let date):
            String(localized: "Cleared \(Formatters.relativeDateInSentence(date))", bundle: #bundle)
        }
    }

    private func clear() {
        state = .clearing
        Task {
            await model.clearCatalogCache()
            state = .cleared(.now)
        }
    }
}

#Preview("Storage") {
    Form { StorageSection() }
        .formStyle(.grouped)
        .settingsPane()
        .environment(HopperyModel.previewHousekeeping())
}
