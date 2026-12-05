//
//  SentenceList.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.07.26.
//

import Foundation

extension Array where Element == String {
    /// "A", "A and B", "A, B, and C" (without the last comma in German): names in a sentence, in the language Hoppery
    /// shows.
    public var sentenceList: String {
        formatted(.list(type: .and).locale(AppLocale.display))
    }
}
