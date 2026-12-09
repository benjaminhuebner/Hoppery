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
    /// The notices whose button runs an admin step: the password prompt without the helper.
    private static let buttonAsksForPassword: Set<HomebrewNotice> = [.repairNeedsPermission, .developerToolsMissing]

    /// The button runs through the helper when it keeps the password, so the card mustn't promise a password prompt;
    /// the other notices say the same either way.
    @Test(arguments: HomebrewNotice.allCases)
    func passwordIsNamedOnlyWhereTheButtonAsksForIt(_ notice: HomebrewNotice) {
        let withHelper = HomebrewNoticeCard.message(for: notice, helperAnswersSudo: true)
        let withoutHelper = HomebrewNoticeCard.message(for: notice, helperAnswersSudo: false)
        let asks = Self.buttonAsksForPassword.contains(notice)
        #expect(!withHelper.contains("password"))
        #expect(withoutHelper.hasSuffix("with your password.") == asks)
        if !asks { #expect(withHelper == withoutHelper) }
    }
}
