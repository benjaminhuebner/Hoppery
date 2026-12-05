//
//  ActivityToolbarItem.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 07.11.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// The window's activity indicator, the toolbar's trailing-most item; a click shows the Activity popover. Every page
/// declares it in an overlay (whose items come after the content's), since a pushed page shows only its own items.
/// The model is passed in: an `@Environment(HopperyModel.self)` here crashed on macOS 26 (hosts measured without one).
public struct ActivityToolbarItem: ToolbarContent {
    private let model: HopperyModel
    private let state: ActivityIndicatorState
    private let showLog: () -> Void
    private let showApp: (AppID) -> Void

    /// - Parameters:
    ///   - state: the window's one indicator state, shared by every page's item.
    ///   - showLog: opens the activity log window (`ActivityLogView`).
    ///   - showApp: shows the product page of an app whose row in the popover was clicked.
    public init(model: HopperyModel, state: ActivityIndicatorState, showLog: @escaping () -> Void,
                showApp: @escaping (AppID) -> Void = { _ in }) {
        self.model = model
        self.state = state
        self.showLog = showLog
        self.showApp = showApp
    }

    public var body: some ToolbarContent {
        let active = model.activeOperations
        let ending = active.isEmpty ? ActivityEnding(batch: state.batch, operations: model.operations) : nil
        let isVisible = !active.isEmpty || state.isPresented || ending != nil

        if isVisible {
            // Its own glass, apart from the page's items.
            ToolbarSpacer(.fixed, placement: .primaryAction)
        }
        ToolbarItem(placement: .primaryAction) {
            ActivityIndicatorButton(model: model, state: state, ending: ending, showLog: showLog, showApp: showApp)
        }
        .hidden(!isVisible)
    }
}

/// The activity indicator's state that outlives page changes; one per window.
@Observable
public final class ActivityIndicatorState {
    /// The item stays visible while the popover is open, even after the last operation finished.
    var isPresented = false
    /// The operations seen since the indicator appeared; how they ended picks the checkmark or the exclamation mark.
    /// Emptied when that ending is over.
    var batch: Set<BrewOperation.ID> = []

    public init() {}
}

/// How the batch ended, shown for a moment once nothing runs any more.
private enum ActivityEnding: Equatable {
    /// Everything finished; at least one succeeded.
    case done
    case failed([BrewOperation.ID])

    /// nil when nothing of `batch` finished or all of it was cancelled; the indicator then just goes.
    init?(batch: Set<BrewOperation.ID>, operations: [BrewOperation]) {
        guard !batch.isEmpty else { return nil }
        let finished = operations.filter { batch.contains($0.id) && $0.isFinished }
        let failed = finished.filter { $0.failureMessage != nil }
        if !failed.isEmpty {
            self = .failed(failed.map(\.id))
        } else if finished.contains(where: { $0.state == .succeeded }) {
            self = .done
        } else {
            return nil
        }
    }

    var duration: Duration {
        switch self {
        case .done: .milliseconds(1200)
        case .failed: .seconds(3)
        }
    }
}

private struct ActivityIndicatorButton: View {
    /// Handed in, not read from the environment (see `ActivityToolbarItem`).
    let model: HopperyModel
    @Bindable var state: ActivityIndicatorState
    let ending: ActivityEnding?
    let showLog: () -> Void
    let showApp: (AppID) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isFading = false

    var body: some View {
        let active = model.activeOperations
        let progress = Self.combinedProgress(of: active)
        let summary = summary(active: active)

        Button {
            state.isPresented.toggle()
        } label: {
            DownloadGlass(face: face(active: active, progress: progress))
                .opacity(isFading ? 0 : 1)
                .contentShape(.circle)
        }
        .help(summary)
        .accessibilityLabel(localized("Activity"))
        .accessibilityValue(summary + (progress.map { ", \(Formatters.percent($0))" } ?? ""))
        .accessibilityHint(localized("Shows what’s installing and updating"))
        .popover(isPresented: $state.isPresented, arrowEdge: .bottom) {
            ActivityPopover(
                showLog: {
                    state.isPresented = false
                    showLog()
                },
                showApp: { id in
                    state.isPresented = false
                    showApp(id)
                }
            )
            .environment(model)
        }
        // Work that starts while the indicator shows joins its batch; work after an ending starts a new one.
        .onChange(of: active.map(\.id), initial: true) { old, new in
            guard !new.isEmpty else { return }
            if old.isEmpty || ending != nil || state.batch.isEmpty {
                isFading = false
                state.batch = Set(new)
            } else {
                state.batch.formUnion(new)
            }
        }
        // While the popover is open, the ending waits for it to close.
        .task(id: ending) {
            guard let ending else { return }
            try? await Task.sleep(for: ending.duration)
            guard !Task.isCancelled, !state.isPresented else { return }
            await finish()
        }
        .onChange(of: state.isPresented) { _, presented in
            if !presented, ending != nil { Task { await finish() } }
        }
    }

    /// Fades the indicator out and ends the batch, which hides the toolbar item.
    private func finish() async {
        withAnimation(Theme.Motion.resolve(.easeOut(duration: 0.25), reduceMotion: reduceMotion)) { isFading = true }
        try? await Task.sleep(for: .milliseconds(250))
        guard model.activeOperations.isEmpty, !state.isPresented else {
            isFading = false
            return
        }
        state.batch = []
        isFading = false
    }

    private func face(active: [BrewOperation], progress: Double?) -> DownloadGlass.Face {
        if !active.isEmpty { return .progress(progress) }
        switch ending {
        case .done: return .done
        case .failed: return .failed
        case nil: return .progress(0)
        }
    }

    /// Queued and indeterminate operations count as 0; nil while nothing reports progress yet.
    private static func combinedProgress(of operations: [BrewOperation]) -> Double? {
        let known = operations.compactMap { $0.isRunning ? $0.progress : nil }
        guard !known.isEmpty else { return nil }
        return known.reduce(0, +) / Double(operations.count)
    }

    private func summary(active: [BrewOperation]) -> String {
        switch active.count {
        case 0:
            switch ending {
            case .done: return String(localized: "Done", bundle: #bundle)
            case .failed(let ids):
                let failed = model.operations.filter { ids.contains($0.id) }
                if failed.count == 1, let operation = failed.first { return Self.failure(of: operation) }
                return String(localized: "Couldn’t finish \(ids.count) items", bundle: #bundle)
            case nil: return String(localized: "Nothing in progress", bundle: #bundle)
            }
        case 1: return Self.running(active[0])
        default: return String(localized: "\(active.count) in progress", bundle: #bundle)
        }
    }

    private static func running(_ operation: BrewOperation) -> String {
        switch operation.kind {
        case .install, .bootstrap: String(localized: "Installing \(operation.title)", bundle: #bundle)
        case .update, .maintenance: String(localized: "Updating \(operation.title)", bundle: #bundle)
        case .uninstall: String(localized: "Removing \(operation.title)", bundle: #bundle)
        }
    }

    private static func failure(of operation: BrewOperation) -> String {
        switch operation.kind {
        case .install, .bootstrap: String(localized: "Couldn’t install \(operation.title)", bundle: #bundle)
        case .update, .maintenance: String(localized: "Couldn’t update \(operation.title)", bundle: #bundle)
        case .uninstall: String(localized: "Couldn’t remove \(operation.title)", bundle: #bundle)
        }
    }
}

/// The symbol inside the toolbar item's system glass: a progress ring, beer rising with the progress, and the arrow
/// (a checkmark when done) drawn twice, in the label color above the beer and dark where the beer is behind it, so it
/// reads over both.
private struct DownloadGlass: View {
    enum Face: Equatable {
        /// Running; nil while no percent is known.
        case progress(Double?)
        case done
        case failed
    }

    let face: Face

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let size: CGFloat = 28
    private static let ringWidth: CGFloat = 2
    private static let beerDiameter: CGFloat = size - 2 * (ringWidth + 4)

    var body: some View {
        let level = fillLevel
        let ring = Circle().inset(by: Self.ringWidth / 2)
        ZStack {
            ring.stroke(Color.primary.opacity(0.12), lineWidth: Self.ringWidth)
            switch face {
            case .progress(nil):
                SpinningArc(ring: ring, lineWidth: Self.ringWidth)
            case .failed:
                EmptyView()
            case .progress, .done:
                ring.trim(from: 0, to: level)
                    .stroke(Color.brewLiquidBottom, style: StrokeStyle(lineWidth: Self.ringWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            ZStack {
                Beer(level: level, diameter: Self.beerDiameter)
                symbol(level: level)
            }
            .frame(width: Self.beerDiameter, height: Self.beerDiameter)
        }
        .frame(width: Self.size, height: Self.size)
        .animation(Theme.Motion.resolve(Theme.Motion.liquid, reduceMotion: reduceMotion), value: level)
        .animation(Theme.Motion.resolve(Theme.Motion.fade, reduceMotion: reduceMotion), value: face == .done)
    }

    private var fillLevel: Double {
        switch face {
        case .progress(let progress): min(max(progress ?? 0, 0), 1)
        case .done: 1
        case .failed: 0
        }
    }

    @ViewBuilder
    private func symbol(level: Double) -> some View {
        if face == .failed {
            Image(systemName: "exclamationmark")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.brewWarning)
        } else {
            let name = face == .done ? "checkmark" : "arrow.down"
            let image = Image(systemName: name)
                .font(.system(size: 11, weight: .bold))
                .frame(width: Self.beerDiameter, height: Self.beerDiameter)
            let beerHeight = Self.beerDiameter * level
            ZStack {
                image.foregroundStyle(.primary)
                    .mask(alignment: .top) {
                        Rectangle().frame(height: Self.beerDiameter - beerHeight)
                    }
                image.foregroundStyle(.brewOnAction)
                    .mask(alignment: .bottom) {
                        Rectangle().frame(height: beerHeight)
                    }
            }
            .contentTransition(.symbolEffect(.replace))
        }
    }
}

private struct Beer: View {
    let level: Double
    let diameter: CGFloat

    var body: some View {
        let height = diameter * level
        ZStack(alignment: .bottom) {
            LinearGradient(colors: [.brewLiquidTop, .brewLiquidBottom], startPoint: .top, endPoint: .bottom)
                .mask(alignment: .bottom) {
                    Rectangle().frame(height: height)
                }
            Rectangle()
                .fill(.brewFoam)
                .frame(height: 1.5)
                .offset(y: -max(height - 1.5, 0))
                .opacity(level > 0 ? 1 : 0)
        }
        .frame(width: diameter, height: diameter)
        .clipShape(.circle)
        .accessibilityHidden(true)
    }
}

/// The indeterminate ring: a quarter arc that turns, and stands still with Reduce Motion.
private struct SpinningArc<Ring: Shape>: View {
    let ring: Ring
    let lineWidth: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isTurning = false

    var body: some View {
        ring.trim(from: 0, to: 0.25)
            .stroke(Color.brewLiquidBottom, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            .rotationEffect(.degrees(-90))
            .rotationEffect(.degrees(isTurning ? 360 : 0))
            .animation(reduceMotion ? nil : .linear(duration: 1.2).repeatForever(autoreverses: false), value: isTurning)
            .onAppear { isTurning = !reduceMotion }
            .onChange(of: reduceMotion) { _, reduced in isTurning = !reduced }
    }
}

/// What's running, then the last 10 finished items.
private struct ActivityPopover: View {
    let showLog: () -> Void
    let showApp: (AppID) -> Void

    @EnvironmentModel private var model

    private static let width: CGFloat = 340
    private static let maxListHeight: CGFloat = 440

    var body: some View {
        let running = model.runningOperationsInOrder
        let recent = model.finishedOperations(limit: 10)

        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Activity", bundle: #bundle).panelTitle()
                Spacer(minLength: Theme.Spacing.m)
                if !recent.isEmpty {
                    Button(localized("Clear")) {
                        withBrewAnimation(Theme.Motion.smooth) { model.clearFinishedOperations() }
                    }
                    .buttonStyle(.brewText)
                    .help(localized("Remove finished items from this list"))
                }
            }
            .padding(.horizontal, Theme.Spacing.l)
            .padding(.top, Theme.Spacing.l)
            .padding(.bottom, Theme.Spacing.m)

            if running.isEmpty, recent.isEmpty {
                Text("Nothing in progress", bundle: #bundle)
                    .secondaryText()
                    .frame(maxWidth: .infinity)
                    .padding(.top, Theme.Spacing.s)
                    .padding(.bottom, Theme.Spacing.xl)
            } else {
                ViewThatFits(in: .vertical) {
                    list(running: running, recent: recent)
                    ScrollView { list(running: running, recent: recent) }
                }
                .frame(maxHeight: Self.maxListHeight, alignment: .top)
            }

            Divider()
            HStack {
                Spacer(minLength: 0)
                Button(localized("Show Activity Log"), action: showLog)
                    .buttonStyle(.brewText)
            }
            .padding(.horizontal, Theme.Spacing.l)
            .frame(height: 36)
        }
        .frame(width: Self.width)
        .brewAnimation(Theme.Motion.smooth, value: running.map(\.id))
    }

    private func list(running: [BrewOperation], recent: [BrewOperation]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            if !running.isEmpty {
                group(String(localized: "In Progress", bundle: #bundle), running)
            }
            if !recent.isEmpty {
                group(String(localized: "Recent", bundle: #bundle), recent)
            }
        }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.bottom, Theme.Spacing.l)
    }

    private func group(_ title: String, _ operations: [BrewOperation]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.groupHeaderGap) {
            Text(title).groupLabel()
            VStack(alignment: .leading, spacing: Theme.Spacing.rowGap) {
                ForEach(operations) { operation in
                    OperationProgressView(operation: operation, onSelect: operation.appID.map { id in
                        { showApp(id) }
                    })
                }
            }
        }
    }
}

// MARK: - Previews

#Preview("Toolbar item") {
    let model = HopperyModel.preview()
    model.previewStartInstall(.cask("ghostty"))
    model.previewStartInstall(.cask("raycast"))
    return NavigationStack {
        Color.brewCanvas
            .toolbar {
                ToolbarSpacer(.flexible)
                ActivityToolbarItem(model: model, state: ActivityIndicatorState(), showLog: {})
            }
    }
    .environment(model)
    .frame(width: 520, height: 320)
}

#Preview("Indicator faces") {
    BrewPreviewPair {
        HStack(spacing: Theme.Spacing.l) {
            DownloadGlass(face: .progress(nil))
            DownloadGlass(face: .progress(0.2))
            DownloadGlass(face: .progress(0.6))
            DownloadGlass(face: .done)
            DownloadGlass(face: .failed)
        }
    }
    .frame(width: 520, height: 120)
}

#Preview("Popover") {
    let model = HopperyModel.preview()
    model.previewStartInstall(.cask("ghostty"))
    model.update(.cask("iterm2"))
    return BrewPreviewPair(padding: 0) {
        ActivityPopover(showLog: {}, showApp: { _ in })
    }
    .environment(model)
    .frame(width: 760, height: 360)
}
