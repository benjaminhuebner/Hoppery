//
//  HomebrewNoticeCardTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.12.26.
//

@testable import BrewCore
@testable import BrewDesign
import Testing

@Suite struct HomebrewNoticeCardTests {
    /// The button runs through the helper when it keeps the password, so the card mustn't promise a password prompt.
    @Test func passwordIsMentionedOnlyWithoutTheHelper() {
        for notice in [HomebrewNotice.developerToolsMissing, .repairNeedsPermission] {
            let withHelper = HomebrewNoticeCard.message(for: notice, helperAnswersSudo: true)
            let withoutHelper = HomebrewNoticeCard.message(for: notice, helperAnswersSudo: false)
            #expect(!withHelper.contains("password"))
            #expect(withoutHelper.hasSuffix("with your password."))
        }
    }

    /// The other notices say the same either way.
    @Test func otherNoticesDontDependOnTheHelper() {
        for notice in [HomebrewNotice.developerToolsOutdated, .xcodeOutdated, .macOSUnsupported, .intelUnsupported] {
            #expect(HomebrewNoticeCard.message(for: notice, helperAnswersSudo: true)
                    == HomebrewNoticeCard.message(for: notice, helperAnswersSudo: false))
        }
    }
}
