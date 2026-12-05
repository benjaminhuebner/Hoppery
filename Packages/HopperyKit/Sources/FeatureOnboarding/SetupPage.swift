//
//  SetupPage.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 25.10.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// The last page ("Setting Up Hoppery", then "Hoppery Is Ready"): one card with a row per enabled package manager
/// and the apps; a failed or cancelled row offers a retry. A permission put off gets one line on where to give it.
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
            StepHeader(isComplete
                           ? String(localized: "Hoppery Is Ready", bundle: #bundle)
                           : String(localized: "Setting Up Hoppery", bundle: #bundle),
                       lead: lead(isComplete: isComplete))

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
                NoteLine(text: String(localized: "You can allow what you skipped in Settings → Permissions.",
                                      bundle: #bundle),
                         systemImage: "info.circle")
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
        if isComplete { return String(localized: "Everything is set up. Find your first app.", bundle: #bundle) }
        let installing = String(
            localized: "Hoppery is installing Homebrew, the tool it uses to install your apps. This takes a few minutes.",
            bundle: #bundle
        )
        let needed = String(localized: "Hoppery needs Homebrew, the tool it uses to install your apps.", bundle: #bundle)
        switch flow.rowState(for: .homebrew, model: model) {
        case .waiting, .working:
            return installing
        case .missing:
            // Not started yet: it starts by itself. Cancelled: the row's Install is the way on.
            return flow.hasStartedOnItsOwn(.homebrew) ? needed : installing
        case .failed:
            return needed
        case .checking, .installed, .blocked:
            return String(localized: "Almost done. This only takes a moment.", bundle: #bundle)
        }
    }
}

// MARK: - Apps of another Mac

/// "Apps from <Mac>": the Mac's own picture, how many of its apps aren't here yet, and Choose Apps…, which ends the
/// onboarding and opens that Mac's list as a checklist (nothing installs before the user says which). A card of its
/// own under the setup rows: it is an offer, not a step.
private struct OtherMacAppsCard: View {
    let mac: MacAppList
    let count: Int
    let choose: () -> Void

    var body: some View {
        OnboardingGroup {
            HStack(spacing: Theme.Spacing.m) {
                // The system's device picture has wide empty margins: drawn larger than the status glyphs' 20-point
                // column it stands in, it looks their size.
                MacDeviceIconView(name: mac.name, size: 30)
                    .frame(width: 20, height: 20)
                RowLabel(title: String(localized: "Apps from \(mac.name)", bundle: #bundle), detail: detail)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                Button(localized("Choose Apps…"), action: choose)
                    .capsuleButton(large: false)
                    .help(localized("Choose which of them to install on this Mac"))
            }
            .onboardingRow()
        }
    }

    private var detail: String {
        String(localized: "\(count) apps aren’t on this Mac yet.", bundle: #bundle)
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
                        .accessibilityLabel(localized("Installing \(kind.displayName)"))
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

    /// The line under the name; nil for the name alone.
    private func detail(for state: ManagerRowState) -> Text? {
        switch state {
        case .checking:
            return Text("Checking…", bundle: #bundle)
        case .installed(let status):
            if model.preferences.expertMode {
                let path = Text(verbatim: kind.location(for: status)).font(OnboardingFont.terminal)
                return flow.didInstall(kind)
                    ? Text("Installed at \(path)", bundle: #bundle)
                    : Text("Found at \(path)", bundle: #bundle)
            }
            // "Ready" while other rows still work; once all are, "Hoppery Is Ready" and the checks say it.
            return isComplete ? nil : Text("Ready", bundle: #bundle)
        case .blocked(.xcodeLicense):
            return Text("Waiting for you to accept Xcode’s license", bundle: #bundle)
        case .missing:
            return flow.waitsForHelper(model)
                ? Text("Starts once the helper is allowed.", bundle: #bundle)
                : Text("Not installed", bundle: #bundle)
        case .waiting:
            return Text("Waiting…", bundle: #bundle)
        case .working(let operation):
            if operation.state == .queued { return Text("Waiting…", bundle: #bundle) }
            let action = operation.reportedPhase.map {
                $0.hasSuffix("…") ? $0 : String(localized: "\($0)…", bundle: #bundle, comment: "A step in progress.")
            } ?? String(localized: "Installing…", bundle: #bundle)
            guard let progress = operation.progress, operation.isRunning else { return Text(verbatim: action) }
            return Text(verbatim: "\(action) \(Formatters.percent(progress))")
        case .failed(_, let message):
            return Text(verbatim: message)
        }
    }

    @ViewBuilder
    private func trailing(for state: ManagerRowState) -> some View {
        switch state {
        case .missing:
            Button(localized("Install")) { flow.install(kind, model: model) }
                .capsuleButton(large: false)
                .help(flow.waitsForHelper(model)
                    ? localized("Install now with your password") : localized("Install \(kind.displayName)"))
        case .failed(let operation, _):
            Button(localized("Try Again")) { flow.install(kind, model: model) }
                .capsuleButton(large: false)
                .disabled(operation == nil)
        case .blocked:
            Button(localized("Review…")) { model.requestBlockerResolution(kind) }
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
            RowLabel(title: String(localized: "Apps", bundle: #bundle), detail: { () -> String? in
                switch state {
                case .waiting: String(localized: "Waiting…", bundle: #bundle)
                case .loading: String(localized: "Loading…", bundle: #bundle)
                case .loaded: isComplete ? nil : String(localized: "Ready", bundle: #bundle)
                case .failed(let message):
                    // The technical reason only in expert mode; it is already one whole "Couldn’t …" sentence.
                    model.preferences.expertMode
                        ? message
                        : String(localized: "Couldn’t load the apps. Check your internet connection and try again.",
                                 bundle: #bundle)
                }
            }())
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if case .failed = state {
                Button(localized("Try Again")) { Task { await model.refreshCatalog(policy: .preferCache) } }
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
        .help(localized("Cancel"))
        .accessibilityLabel(localized("Cancel"))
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

// MARK: - Details

/// "Show Details" with a chevron that turns down when open.
private struct DetailsToggle: View {
    @Binding var isExpanded: Bool

    var body: some View {
        Button {
            isExpanded.toggle()
        } label: {
            HStack(spacing: Theme.Spacing.xs) {
                DisclosureChevron(isExpanded: isExpanded)
                (isExpanded ? Text("Hide Details", bundle: #bundle) : Text("Show Details", bundle: #bundle))
                    .font(OnboardingFont.small.weight(.medium))
            }
            .foregroundStyle(OnboardingColor.text)
            .frame(height: 24)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(localized("Show the exact commands Hoppery runs and their output"))
        .accessibilityValue(isExpanded ? localized("Expanded") : localized("Collapsed"))
    }
}

/// 112 points of Terminal output on near-black, commands in amber, Hoppery's own notes dimmed. Follows the newest
/// line; scroll up for earlier ones.
private struct SetupTerminal: View {
    let operation: BrewOperation

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if operation.log.isEmpty {
                    (operation.isFinished
                        ? Text("No output.", bundle: #bundle)
                        : Text("Waiting for output…", bundle: #bundle))
                        .foregroundStyle(OnboardingColor.terminalQuiet)
                }
                ForEach(operation.log) { line in
                    Text(verbatim: text(of: line))
                        .foregroundStyle(color(of: line))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, Theme.Spacing.xxs)
                }
            }
            .font(OnboardingFont.terminal)
            .textSelection(.enabled)
            .padding(.vertical, Theme.Spacing.s)
            .padding(.horizontal, Theme.Spacing.m)
        }
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .frame(height: 112)
        // The setup group's radius above it (`Theme.Radius.card`).
        .background(OnboardingColor.terminal, in: .rect(cornerRadius: Theme.Radius.card, style: .continuous))
        .environment(\.colorScheme, .dark)
        .accessibilityLabel(localized("Setup output"))
    }

    private func text(of line: LogLine) -> String {
        let clean = ANSI.strip(line.text)
        return line.stream == .command ? "$ \(clean)" : clean
    }

    private func color(of line: LogLine) -> Color {
        switch line.stream {
        case .command: OnboardingColor.terminalCommand
        case .info: OnboardingColor.terminalQuiet
        case .stderr: OnboardingColor.terminalError
        case .stdout: OnboardingColor.terminalText
        }
    }
}

extension SourceKind {
    /// Where the package manager lives on this Mac.
    fileprivate var installLocation: String {
        switch self {
        case .homebrew: ShellEnvironment.isAppleSilicon ? "/opt/homebrew" : "/usr/local"
        case .zerobrew: "/opt/zerobrew"
        }
    }

    /// Where an installed manager was found: Homebrew's prefix from its `brew` executable, else the usual place.
    fileprivate func location(for status: BackendStatus?) -> String {
        if self == .homebrew, let path = status?.executablePath, path.hasSuffix("/bin/brew") {
            return String(path.dropLast("/bin/brew".count))
        }
        return installLocation
    }
}

#Preview("6 Setup, installing") {
    let model = HopperyModel.preview(onboarded: false)
    model.preferences.expertMode = true
    let flow = OnboardingFlow(step: .setup, detectsManagers: false)
    flow.prepare(model)
    flow.install(.zerobrew, model: model)
    return OnboardingView(onFinish: {}, flow: flow)
        .environment(model)
}

#Preview("6 Setup, dark") {
    OnboardingView(onFinish: {}, flow: OnboardingFlow(step: .setup, detectsManagers: false))
        .environment(HopperyModel.preview(onboarded: false))
        .preferredColorScheme(.dark)
}
