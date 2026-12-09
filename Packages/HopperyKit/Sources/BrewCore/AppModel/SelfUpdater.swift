//
//  SelfUpdater.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.12.26.
//

import Foundation
import Observation

/// Updates of Hoppery itself. The app target implements it with Sparkle; the package only sees this protocol.
@MainActor
public protocol SelfUpdater: AnyObject {
    /// Downloads new versions in the background and installs them when Hoppery quits. Off, Hoppery still checks and
    /// asks before installing.
    var installsUpdatesAutomatically: Bool { get set }
    /// False while a check or an update is under way.
    var canCheckForUpdates: Bool { get }
    var lastUpdateCheck: Date? { get }
    func checkForUpdates()
}

/// A self updater that keeps its settings in memory, for previews and tests.
@MainActor
@Observable
public final class PreviewSelfUpdater: SelfUpdater {
    public var installsUpdatesAutomatically = true
    public private(set) var canCheckForUpdates = true
    public private(set) var lastUpdateCheck: Date?
    public private(set) var checkCount = 0

    public init(lastUpdateCheck: Date? = nil) {
        self.lastUpdateCheck = lastUpdateCheck
    }

    public func checkForUpdates() {
        checkCount += 1
        lastUpdateCheck = .now
    }
}
