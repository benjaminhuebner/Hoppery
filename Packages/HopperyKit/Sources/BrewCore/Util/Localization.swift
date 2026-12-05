//
//  Localization.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 04.12.26.
//

import Foundation

/// `key` from the string catalog of the module that calls this, for SwiftUI titles (`Button(localized("Cancel"))`).
/// `#bundle` is expanded at the call site, so a package's views find their own catalog instead of the app's.
public func localized(_ key: String.LocalizationValue, bundle: Bundle = #bundle) -> LocalizedStringResource {
    LocalizedStringResource(key, bundle: bundle)
}

/// The locale for numbers, dates and lists: in English always US patterns, in another language the user's own when
/// Hoppery shows the user's language, else that language's home region; the user's clock and first weekday stay.
public enum AppLocale {
    public static let display: Locale = {
        let language = Bundle.main.preferredLocalizations.first.map { Locale.Language(identifier: $0) }
            ?? Locale.Language(identifier: "en")
        let current = Locale.current
        if language.languageCode != .english, current.language.languageCode == language.languageCode { return current }
        let home = Locale.Language(identifier: language.maximalIdentifier).region
        var components = Locale.Components(languageCode: language.languageCode, languageRegion: home)
        components.hourCycle = current.hourCycle
        components.firstDayOfWeek = current.firstDayOfWeek
        return Locale(components: components)
    }()
}
