//
//  SourcesPersistence.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 03.11.26.
//

import Foundation

/// Stores the order and switches of the sources in Application Support (`sources.json`).
struct SourcesPersistence: Sendable {
    let directory: URL
    private var sourcesURL: URL { directory.appending(path: "sources.json") }

    init(directory: URL = ShellEnvironment.applicationSupportDirectory) {
        self.directory = directory
    }

    /// The sources in their saved order, or nil before the first save. Entries Hoppery doesn't know are left out; a
    /// built-in missing from the file is added at the end.
    func loadSources() -> [PackageSource]? {
        guard let data = try? Data(contentsOf: sourcesURL) else { return nil }   // no file: first launch
        guard let entries = try? JSONDecoder.brew.decode([Lossy<SavedSource>].self, from: data) else { return nil }
        var sources: [PackageSource] = []
        for entry in entries {
            guard let saved = entry.value,
                  var source = PackageSource.defaults.first(where: { $0.id == saved.id }),
                  !sources.contains(where: { $0.id == saved.id }) else { continue }
            // A source that can't be turned off (Homebrew) has no switch that could turn it back on.
            source.isEnabled = saved.isEnabled || !source.canBeTurnedOff
            sources.append(source)
        }
        for builtIn in PackageSource.defaults where !sources.contains(where: { $0.id == builtIn.id }) {
            sources.append(builtIn)
        }
        return sources
    }

    func saveSources(_ sources: [PackageSource]) {
        guard let data = try? JSONEncoder.brew.encode(sources) else { return }
        try? data.write(to: sourcesURL, options: .atomic)
    }

    /// What `loadSources` reads of an entry: which source it is and whether it's on.
    private struct SavedSource: Decodable {
        let id: SourceID
        let isEnabled: Bool
    }

    /// Decodes to nil instead of throwing, so one bad array element doesn't fail the whole array.
    private struct Lossy<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
    }
}
