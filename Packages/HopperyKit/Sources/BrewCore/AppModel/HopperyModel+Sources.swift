//
//  HopperyModel+Sources.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 02.11.26.
//

import Foundation

extension HopperyModel {
    // MARK: - Sources
    //
    // zerobrew and Homebrew, in priority order; Homebrew is required, zerobrew (beta) starts turned off. Third-party
    // taps aren't sources of their own here: they come through Homebrew and share its place (HopperyModel+Taps).

    public func moveSource(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        let moving = offsets.map { sources[$0] }
        var remaining = sources.enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
        let insertAt = destination - offsets.filter { $0 < destination }.count
        remaining.insert(contentsOf: moving, at: max(0, min(insertAt, remaining.count)))
        guard remaining != sources else { return }
        sources = remaining
        persist()
        rebuildSnapshot()
    }

    public func moveSource(_ id: SourceID, by delta: Int) {
        guard let index = sources.firstIndex(where: { $0.id == id }) else { return }
        let target = max(0, min(sources.count - 1, index + delta))
        guard target != index else { return }
        let item = sources.remove(at: index)
        sources.insert(item, at: target)
        persist()
        rebuildSnapshot()
    }

    public func setSource(_ id: SourceID, enabled: Bool) {
        guard let index = sources.firstIndex(where: { $0.id == id }), sources[index].isEnabled != enabled,
              enabled || sources[index].canBeTurnedOff else { return }
        sources[index].isEnabled = enabled
        persist()
        rebuildSnapshot()
    }

    private func persist() { persistence?.saveSources(sources) }

    /// zerobrew is in beta: shown (Settings → Sources, the Updates page's package managers) in expert mode, and
    /// wherever it's turned on, so it can be turned off again.
    public var showsZerobrew: Bool {
        preferences.expertMode || source(.zerobrew)?.isEnabled == true
    }

    /// The sources Settings lists, in priority order.
    public var shownSources: [PackageSource] {
        sources.filter { $0.kind != .zerobrew || showsZerobrew }
    }
}
