//
//  LocalizationTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 05.12.26.
//

import BrewCore
import Foundation
import Testing

struct LocalizationTests {
    /// The package's `Sources` folder, found from this file.
    private static let sources = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Sources")

    private static let viewModules = ["BrewDesign", "FeatureStore", "FeatureDetail", "FeatureLibrary",
                                      "FeatureOnboarding", "FeatureSettings"]

    // A SwiftUI title with a bare string literal in a package looks itself up in the app's catalog and stays English.
    nonisolated(unsafe) private static let bareTitle = #/
        \b(Text|Button|Label|Toggle|Section|Picker|TextField|SecureField|Link|Menu|LabeledContent|TableColumn|
        DisclosureGroup|GroupBox|ContentUnavailableView|Tab)\(\s*"(?!")
        |\.(help|navigationTitle|navigationSubtitle|accessibilityLabel|accessibilityHint|accessibilityValue|badge)\(\s*"
        /#

    @Test func viewTextsInPackagesNameTheirModulesCatalog() throws {
        var bare: [String] = []
        for module in Self.viewModules {
            let folder = Self.sources.appending(path: module)
            let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?
                .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
            #expect(!files.isEmpty, "no sources in \(module)")
            for file in files {
                let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
                var previewDepth: Int?
                for (index, line) in lines.enumerated() {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    // Previews show sample text; they never reach a person.
                    if trimmed.hasPrefix("#Preview") { previewDepth = 0 }
                    if var depth = previewDepth {
                        depth += line.count(where: { $0 == "{" }) - line.count(where: { $0 == "}" })
                        previewDepth = depth <= 0 && line.contains("}") ? nil : depth
                        continue
                    }
                    // Every match has a quote; the plain check spares the slow regex most lines.
                    guard !trimmed.hasPrefix("//"), line.contains("\""), line.contains(Self.bareTitle) else { continue }
                    let call = line + (index + 1 < lines.count ? lines[index + 1] : "")
                    if call.contains("bundle:") || call.contains("verbatim:") { continue }
                    bare.append("\(module)/\(file.lastPathComponent):\(index + 1): \(trimmed)")
                }
            }
        }
        #expect(bare.isEmpty, "Use Text(…, bundle: #bundle) or localized(…):\n\(bare.joined(separator: "\n"))")
    }
}
