//
//  SupportInformationTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 29.11.26.
//

import Foundation
import Testing
@testable import BrewCore

@Suite("Support information")
@MainActor
struct SupportInformationTests {
    /// The report someone pastes into a message: the facts, never the account's home folder.
    @Test func reportsTheSetupWithoutTheHomeFolder() {
        let model = HopperyModel.preview()
        let report = model.supportInformation()
        #expect(report.hasPrefix("Hoppery "))
        #expect(report.contains("macOS "))
        #expect(report.contains("Homebrew"))
        #expect(report.contains("Administrator rights:"))
        #expect(!report.contains(ShellEnvironment.homeDirectory.path + "/"))
    }

    @Test func homeFolderBecomesTilde() {
        let home = ShellEnvironment.homeDirectory.path
        #expect(HopperyModel.homeRelative("\(home)/.local/bin/zb") == "~/.local/bin/zb")
        #expect(HopperyModel.homeRelative("/opt/homebrew/bin/brew") == "/opt/homebrew/bin/brew")
    }
}
