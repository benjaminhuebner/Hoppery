//
//  HopperyModel+Blockers.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 23.10.26.
//

import Foundation

extension HopperyModel {
    // MARK: - Blocked managers
    //
    // A manager can be installed and still refuse every command: Homebrew does while Xcode's license agreement
    // isn't accepted (`BackendBlocker`). Hoppery then can't list, install or update anything from it. Instead of
    // showing Homebrew's Terminal instruction, it asks the user once (`blockerRequest`, a sheet), resolves the
    // blocker with their agreement and carries on with what they had started.

    /// What keeps an installed manager from running, if anything.
    func blocker(for kind: SourceKind) -> BackendBlocker? { managerStatus[kind]?.blocker }

    /// The first turned-on manager that is installed but blocked. Pages that can't show its apps say so.
    public var activeBlocker: BlockerRequest? {
        for kind in [SourceKind.homebrew, .zerobrew] {
            guard let blocker = blocker(for: kind),
                  source(kind.sourceID)?.isEnabled == true else { continue }
            return BlockerRequest(manager: kind, blocker: blocker)
        }
        return nil
    }

    /// The user declined. What they started while the manager was blocked doesn't run.
    public func dismissBlockerRequest() {
        guard !isResolvingBlocker else { return }
        blockerRequest = nil
        blockedActions = []
    }

    /// Resolves the blocker the user was asked about. When it is gone, the question closes, what they had
    /// started runs and the lists that couldn't load are loaded.
    /// - Returns: why it didn't work, or nil when it worked or the user cancelled the password prompt (the
    ///   question then stays open).
    public func resolveBlocker() async -> String? {
        guard let request = blockerRequest, !isResolvingBlocker,
              let backend = services.backends[request.manager] else { return nil }
        isResolvingBlocker = true
        defer { isResolvingBlocker = false }
        do {
            try await backend.resolve(request.blocker, reporter: .discard)
        } catch {
            return error.isCancellation ? nil : error.brewMessage
        }
        await refreshManagerStatus()
        guard blocker(for: request.manager) == nil else {
            switch request.blocker {
            case .xcodeLicense:
                return "Couldn’t accept the agreement. Open Xcode once, agree there, then try again."
            }
        }
        return nil
    }

    /// Asks before Get (or Manage with Homebrew) starts anything for an app of a tap the tap list says isn't trusted,
    /// so no operation fails first and leaves "Couldn't install" behind the question. What was asked for starts once
    /// the tap is trusted; Cancel leaves everything as it was. The refusal from Homebrew (`askAboutUntrustedTaps`)
    /// stays the fallback for a tap list that isn't current.
    /// - Returns: true when the user is asked first and nothing was started.
    func askFirstIfUntrusted(_ id: AppID, appName: String, then action: @escaping @MainActor () -> Void) -> Bool {
        guard let tap = id.tap, let known = tapCatalog.taps.first(where: { $0.name == tap }),
              !known.trusts(id.token) else { return false }
        // One tap at a time, as for the refusals.
        if let open = trustRequest, open.tap != tap { return false }
        trustActions.append(action)
        if trustRequest == nil { trustRequest = TapTrustRequest(tap: tap, appID: id, appName: appName) }
        return true
    }

    /// The user declined to trust the tap. What failed keeps its failure (and its Try Again).
    public func dismissTrustRequest() {
        guard !isTrustingTap else { return }
        trustRequest = nil
        trustActions = []
        askAboutUntrustedTaps()
    }
}
