// swift-tools-version: 6.2
//
//  Package.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 06.07.26.
//

import PackageDescription

// Library targets (models, services, backends) are nonisolated by default so heavy work
// (JSON parsing, process I/O, downloads) never lands on the main actor by accident.
// UI targets default to MainActor isolation, matching SwiftUI.
let uiSettings: [SwiftSetting] = [
    .defaultIsolation(MainActor.self),
    .enableUpcomingFeature("InferIsolatedConformances"),
]

let package = Package(
    name: "HopperyKit",
    defaultLocalization: "en",
    platforms: [.macOS(.v26)],
    products: [
        .library(
            name: "HopperyKit",
            targets: [
                "BrewCore", "BrewDesign", "BrewCatalog", "BrewEngine", "BrewUninstall",
                "FeatureStore", "FeatureDetail", "FeatureLibrary", "FeatureOnboarding", "FeatureSettings",
            ]
        ),
        // HopperyAgent (updates while the app is closed) and hoppery-askpass: the model and services, no UI.
        .library(name: "HopperyServices", targets: ["BrewCore", "BrewCatalog", "BrewEngine", "BrewUninstall"]),
        // HopperyHelper, the root daemon.
        .library(name: "BrewHelper", targets: ["BrewHelper"]),
    ],
    targets: [
        // Contracts: models, service protocols, observable app model, process runner, preview fixtures.
        .target(name: "BrewCore", resources: [.process("Resources")]),

        // Visual language: tokens + shared components (icons, get button, shelves, cards).
        .target(name: "BrewDesign", dependencies: ["BrewCore"], resources: [.process("Resources")],
                swiftSettings: uiSettings),

        // Catalog: Homebrew JSON API, analytics/charts, Hoppery API, third-party taps, metadata, merging.
        .target(name: "BrewCatalog", dependencies: ["BrewCore"], resources: [.process("Resources")]),

        // Engine: zerobrew + Homebrew backends, their installers, askpass, output parsing.
        .target(name: "BrewEngine", dependencies: ["BrewCore"], resources: [.process("Resources")]),

        // Clean uninstall: finding an app's leftovers and moving them to the Trash.
        .target(name: "BrewUninstall", dependencies: ["BrewCore"], resources: [.process("Resources")]),

        // The root helper's side: who may ask what, the kept passwords, running scripts as root.
        .target(name: "BrewHelper", dependencies: ["BrewCore"]),

        // Feature UIs. They never depend on each other; navigation goes through BrewCore routes.
        .target(name: "FeatureStore", dependencies: ["BrewCore", "BrewDesign"], resources: [.process("Resources")],
                swiftSettings: uiSettings),
        .target(name: "FeatureDetail", dependencies: ["BrewCore", "BrewDesign"], resources: [.process("Resources")],
                swiftSettings: uiSettings),
        .target(name: "FeatureLibrary", dependencies: ["BrewCore", "BrewDesign"], resources: [.process("Resources")],
                swiftSettings: uiSettings),
        .target(name: "FeatureOnboarding", dependencies: ["BrewCore", "BrewDesign"], resources: [.process("Resources")],
                swiftSettings: uiSettings),
        .target(name: "FeatureSettings", dependencies: ["BrewCore", "BrewDesign"], resources: [.process("Resources")],
                swiftSettings: uiSettings),

        .testTarget(name: "BrewCoreTests", dependencies: ["BrewCore"]),
        .testTarget(name: "BrewCatalogTests", dependencies: ["BrewCatalog", "BrewCore"]),
        .testTarget(name: "BrewDesignTests", dependencies: ["BrewDesign"]),
        .testTarget(name: "BrewEngineTests", dependencies: ["BrewEngine", "BrewCore"]),
        .testTarget(name: "BrewUninstallTests", dependencies: ["BrewUninstall", "BrewCore"]),
        .testTarget(name: "BrewHelperTests", dependencies: ["BrewHelper", "BrewCore"]),
        // The onboarding's flow (which page, what a relaunch carries on with), without its views.
        .testTarget(name: "FeatureOnboardingTests", dependencies: ["FeatureOnboarding", "BrewCore"],
                    swiftSettings: uiSettings),
    ]
)
