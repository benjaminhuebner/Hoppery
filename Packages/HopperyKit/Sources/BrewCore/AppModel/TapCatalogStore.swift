//
//  TapCatalogStore.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 03.11.26.
//

import Foundation

/// Keeps the last tap catalog read from Homebrew in Application Support (`taps.json`), so the apps of third-party taps
/// are there at launch, before Homebrew answered, and stay when a later read fails.
struct TapCatalogStore: Sendable {
    let directory: URL
    private var fileURL: URL { directory.appending(path: "taps.json") }

    init(directory: URL = ShellEnvironment.applicationSupportDirectory) {
        self.directory = directory
    }

    /// The saved catalog; empty when there is none or it can't be read (the next read from Homebrew replaces it).
    func load() -> TapCatalog {
        guard let data = try? Data(contentsOf: fileURL),
              let catalog = try? JSONDecoder.brew.decode(TapCatalog.self, from: data) else { return .empty }
        return catalog
    }

    func save(_ catalog: TapCatalog) {
        guard let data = try? JSONEncoder.brew.encode(catalog) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}
