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
                RowLabel(title: "Apps from \(mac.name)", detail: detail)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                Button("Choose Apps…", action: choose)
                    .capsuleButton(large: false)
                    .help("Choose which of them to install on this Mac")
            }
            .onboardingRow()
        }
    }

    private var detail: String {
        count == 1 ? "1 app isn’t on this Mac yet." : "\(Formatters.count(count)) apps aren’t on this Mac yet."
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

    /// The line under the name; nil for the name alone.
    private func detail(for state: ManagerRowState) -> Text? {
        switch state {
        case .checking:
            return Text(verbatim: "Checking…")
        case .installed(let status):
            if model.preferences.expertMode {
                return .path(flow.didInstall(kind) ? "Installed at" : "Found at", kind.location(for: status))
            }
            // "Ready" while other rows still work; once all are, "Hoppery Is Ready" and the checks say it.
            return isComplete ? nil : Text(verbatim: "Ready")
        case .blocked(.xcodeLicense):
            return Text(verbatim: "Waiting for you to accept Xcode’s license")
        case .missing:
            return Text(verbatim: flow.waitsForHelper(model) ? "Starts once the helper is allowed." : "Not installed")
        case .waiting:
            return Text(verbatim: "Waiting…")
        case .working(let operation):
            if operation.state == .queued { return Text(verbatim: "Waiting…") }
            let action = operation.reportedPhase.map { $0.hasSuffix("…") ? $0 : "\($0)…" } ?? "Installing…"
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
                Text(isExpanded ? "Hide Details" : "Show Details")
                    .font(OnboardingFont.small.weight(.medium))
            }
            .foregroundStyle(OnboardingColor.text)
            .frame(height: 24)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Show the exact commands Hoppery runs and their output")
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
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
                    Text(operation.isFinished ? "No output." : "Waiting for output…")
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
        .accessibilityLabel("Setup output")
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

extension Text {
    /// "Found at /opt/homebrew" with the path in the terminal font.
    fileprivate static func path(_ lead: String, _ path: String) -> Text {
        Text("\(lead) \(Text(verbatim: path).font(OnboardingFont.terminal))")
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
