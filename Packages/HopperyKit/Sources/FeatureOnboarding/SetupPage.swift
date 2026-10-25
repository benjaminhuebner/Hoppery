//
//  SetupPage.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 25.10.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// The last page: "Setting Up Hoppery", then "Hoppery Is Ready". What's left to do by itself, as rows in one card:
/// the turned-on package managers (Homebrew, and zerobrew in expert mode when it's on), which usually started
/// installing pages ago, and the apps. A row that failed or was cancelled offers Try Again or Install. The lead says
/// why Homebrew is there while it installs. If a permission was put off, one line says where to give it later. Expert
/// mode can show the Terminal output.
struct SetupStep: View {
    let flow: OnboardingFlow
    /// The user wants to choose from the apps of their other Mac (the card under the rows).
    var chooseApps: (MacAppList) -> Void = { _ in }

    @EnvironmentModel private var model
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        let isComplete = flow.isSetupComplete(model)
        let putOff = OnboardingStep.allCases.filter { $0.isPermission && flow.steps.contains($0) && !flow.isGranted($0, model: model) }

        VStack(alignment: .leading, spacing: 0) {
            StepHeader(isComplete ? "Hoppery Is Ready" : "Setting Up Hoppery", lead: lead(isComplete: isComplete))

            OnboardingGroup {
                ForEach(flow.setupManagers(model), id: \.self) { kind in
                    ManagerSetupRow(kind: kind, flow: flow, isComplete: isComplete)
                }
                CatalogSetupRow(flow: flow, isComplete: isComplete)
            }
            .padding(.top, OnboardingMetrics.groupTop)

            // Another Mac of the user has apps this one doesn't: offered here, once everything is ready.
            if let mac = flow.appsOffer(model) {
                OtherMacAppsCard(mac: mac, count: model.installableCount(from: mac)) { chooseApps(mac) }
                    .padding(.top, Theme.Spacing.m)
                    .transition(.opacity)
            }

            if !putOff.isEmpty {
                NoteLine(text: "You can allow what you skipped in Settings → Permissions.", systemImage: "info.circle")
                    .padding(.top, Theme.Spacing.m)
            }

            if model.preferences.expertMode, let operation = flow.detailsOperation {
                DetailsToggle(isExpanded: Binding(
                    get: { flow.showsDetails },
                    set: { flow.setShowsDetails($0) }
                ))
                .padding(.top, Theme.Spacing.m)
                if flow.showsDetails {
                    SetupTerminal(operation: operation)
                        .id(operation.id)
                        .padding(.top, Theme.Spacing.s)
                        .transition(.opacity)
                }
            }
        }
        .brewAnimation(Theme.Motion.fade, value: isComplete)
        .brewAnimation(Theme.Motion.fade, value: flow.appsOffer(model)?.id)
        .brewAnimation(Theme.Motion.smooth, value: flow.showsDetails)
        .task { await flow.startSetup(model) }
        .onChange(of: flow.waitsForHelper(model)) { _, waits in
            if !waits { Task { await flow.startSetup(model) } }
        }
        .onChange(of: appearsActive) { _, active in
            if active { Task { await flow.redetect(model) } }
        }
    }

    /// Ready: what to do next. While Homebrew installs: what it is, since its row names it. Otherwise only a moment
    /// is left.
    private func lead(isComplete: Bool) -> String {
        if isComplete { return "Everything is set up. Find your first app." }
        let installing =
            "Hoppery is installing Homebrew, the tool it uses to install your apps. This takes a few minutes."
        let needed = "Hoppery needs Homebrew, the tool it uses to install your apps."
        switch flow.rowState(for: .homebrew, model: model) {
        case .waiting, .working:
            return installing
        case .missing:
            // Not started yet: it starts by itself. Cancelled: the row's Install is the way on.
            return flow.hasStartedOnItsOwn(.homebrew) ? needed : installing
        case .failed:
            return needed
        case .checking, .installed, .blocked:
            return "Almost done. This only takes a moment."
        }
    }
}

// MARK: - Rows

/// A package manager: status glyph, name, what's going on and, while it installs, the liquid progress bar.
private struct ManagerSetupRow: View {
    let kind: SourceKind
    let flow: OnboardingFlow
    /// Everything is ready: in standard mode the row is the check and the name, since the title and the checks
    /// already say "Ready".
    let isComplete: Bool

    @EnvironmentModel private var model

    var body: some View {
        let state = flow.rowState(for: kind, model: model)

        HStack(spacing: Theme.Spacing.m) {
            SetupStatusIcon(status: icon(for: state))
            VStack(alignment: .leading, spacing: 0) {
                RowLabel(title: kind.displayName, detailText: detail(for: state))
                if case .working(let operation) = state {
                    LiquidProgressBar(value: operation.state == .queued ? 0 : operation.progress)
                        .frame(maxWidth: 360)
                        .padding(.top, Theme.Spacing.s)
                        .accessibilityLabel("Installing \(kind.displayName)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            trailing(for: state)
        }
        .onboardingRow()
        .brewAnimation(Theme.Motion.smooth, value: StateKey(state))
    }

    private func icon(for state: ManagerRowState) -> SetupStatusIcon.Status {
        switch state {
        case .checking: .indeterminate
        case .installed: .done
        case .missing, .waiting, .blocked: .waiting
        case .working(let operation):
            if operation.state == .queued { .waiting } else if let progress = operation.progress { .progress(progress) } else { .indeterminate }
        case .failed: .failed
        }
    }

    @ViewBuilder
    private func trailing(for state: ManagerRowState) -> some View {
        switch state {
        case .missing:
            Button("Install") { flow.install(kind, model: model) }
                .capsuleButton(large: false)
                .help(flow.waitsForHelper(model) ? "Install now with your password" : "Install \(kind.displayName)")
        case .failed(let operation, _):
            Button("Try Again") { flow.install(kind, model: model) }
                .capsuleButton(large: false)
                .disabled(operation == nil)
        case .blocked:
            Button("Review…") { model.requestBlockerResolution(kind) }
                .capsuleButton(large: false)
        case .waiting:
            CancelButton { flow.cancelWaiting(kind) }
        case .working(let operation):
            CancelButton { model.cancel(operation) }
        case .checking, .installed:
            EmptyView()
        }
    }
}

/// The apps Hoppery shows (its catalog, loaded by the app at launch): this row shows how far it got.
private struct CatalogSetupRow: View {
    let flow: OnboardingFlow
    /// Everything is ready: the row is the check and "Apps" (in both modes; the expert rows' paths are facts, this
    /// "Ready" would only repeat the title).
    let isComplete: Bool

    @EnvironmentModel private var model

    var body: some View {
        let state = flow.catalogState(model)
        HStack(spacing: Theme.Spacing.m) {
            SetupStatusIcon(status: {
                switch state {
                case .waiting: .waiting
                case .loading: .indeterminate
                case .loaded: .done
                case .failed: .failed
                }
            }())
            RowLabel(title: "Apps", detail: { () -> String? in
                switch state {
                case .waiting: "Waiting…"
                case .loading: "Loading…"
                case .loaded: isComplete ? nil : "Ready"
                case .failed(let message):
                    // The technical reason only in expert mode; it is already one whole "Couldn’t …" sentence.
                    model.preferences.expertMode
                        ? message
                        : "Couldn’t load the apps. Check your internet connection and try again."
                }
            }())
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if case .failed = state {
                Button("Try Again") { Task { await model.refreshCatalog(policy: .preferCache) } }
                    .capsuleButton(large: false)
            }
        }
        .onboardingRow()
        .brewAnimation(Theme.Motion.smooth, value: state)
    }
}

private struct CancelButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 15))
                .foregroundStyle(Color.brewTextSecondary)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help("Cancel")
        .accessibilityLabel("Cancel")
    }
}

/// An equatable fingerprint of a row's state, for animating between states.
private struct StateKey: Equatable {
    let name: String

    init(_ state: ManagerRowState) {
        name = switch state {
        case .checking: "checking"
        case .installed: "installed"
        case .blocked: "blocked"
        case .missing: "missing"
        case .waiting: "waiting"
        case .working: "working"
        case .failed: "failed"
        }
    }
}

extension Text {
    /// "Found at /opt/homebrew" with the path in the terminal font.
    fileprivate static func path(_ lead: String, _ path: String) -> Text {
        Text("\(lead) \(Text(verbatim: path).font(OnboardingFont.terminal))")
    }
}
