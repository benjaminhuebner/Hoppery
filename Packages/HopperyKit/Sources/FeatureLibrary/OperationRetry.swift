//
//  OperationRetry.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 10.09.26.
//

import BrewCore
import SwiftUI

/// Starting a failed operation again.
enum OperationRetry {
    static func canRetry(_ operation: BrewOperation) -> Bool {
        guard operation.failureMessage != nil else { return false }
        switch operation.kind {
        case .install, .update, .uninstall: return operation.appID != nil
        case .maintenance, .bootstrap: return managerKind(of: operation) != nil
        }
    }

    /// Starts the same work again, from the same source, or shows a banner when it can't start. Removals go through
    /// the uninstall confirmation instead (`RetryButton`).
    static func retry(_ operation: BrewOperation, model: HopperyModel) {
        let started: Bool
        switch operation.kind {
        case .install:
            guard let id = operation.appID else { return }
            // An install from Homebrew of an app that's already in /Applications was an adoption.
            if model.installState(for: id) == .installedExternally, operation.sourceID == .homebrew {
                started = model.adopt(id) != nil
            } else {
                // The source that was picked, not whichever source would win now.
                let offer = operation.sourceID.flatMap { sourceID in
                    model.app(id)?.offers.first { $0.sourceID == sourceID }
                }
                started = model.install(id, using: offer) != nil
            }
        case .update:
            guard let id = operation.appID else { return }
            started = model.update(id) != nil
        case .uninstall:
            return
        case .maintenance:
            if let kind = managerKind(of: operation) {
                started = model.updateManager(kind) != nil
            } else {
                started = !model.updateManagers().isEmpty
            }
        case .bootstrap:
            guard let kind = managerKind(of: operation) else { return }
            started = model.installManager(kind) != nil
        }
        // A start that waits for the answer about a blocked manager (the sheet is up) hasn't failed.
        if !started, model.bannerMessage == nil, model.blockerRequest == nil {
            model.showBanner(String(
                localized: "Couldn’t try \(operation.title) again. Its source may not be available right now.",
                bundle: #bundle
            ), kind: .problem)
        }
    }

    private static func managerKind(of operation: BrewOperation) -> SourceKind? {
        switch operation.sourceID {
        case .some(.homebrew): .homebrew
        case .some(.zerobrew): .zerobrew
        default: nil
        }
    }
}

/// "Try Again" for an operation `OperationRetry.canRetry(_:)` accepts, without a style of its own. A removal needs
/// its options (app data, leftovers) again, so it reads "Try Again…" and calls `uninstallAgain`.
struct RetryButton: View {
    let operation: BrewOperation
    let model: HopperyModel
    let uninstallAgain: (AppID) -> Void

    var body: some View {
        if operation.kind == .uninstall, let id = operation.appID {
            Button(localized("Try Again…")) { uninstallAgain(id) }
        } else {
            Button(localized("Try Again")) { OperationRetry.retry(operation, model: model) }
        }
    }
}

// MARK: - Operation lists

@MainActor
extension HopperyModel {
    /// The latest operation per app, for apps whose latest attempt failed.
    func latestFailures() -> [AppID: BrewOperation] {
        var latest: [AppID: BrewOperation] = [:]
        for operation in operations {
            guard let id = operation.appID else { continue }
            latest[id] = operation
        }
        return latest.filter { $0.value.failureMessage != nil }
    }

    /// Finished operations, newest first.
    func finishedOperations(limit: Int? = nil) -> [BrewOperation] {
        let finished = operations.filter(\.isFinished)
            .sorted { ($0.finishedAt ?? $0.createdAt) > ($1.finishedAt ?? $1.createdAt) }
        if let limit { return Array(finished.prefix(limit)) }
        return finished
    }

    /// Unfinished operations in execution order: running ones first, then the queue.
    var runningOperationsInOrder: [BrewOperation] {
        activeOperations.sorted { lhs, rhs in
            if lhs.isRunning != rhs.isRunning { return lhs.isRunning }
            return lhs.createdAt < rhs.createdAt
        }
    }
}
