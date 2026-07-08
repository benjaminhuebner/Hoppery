//
//  EnglishList.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.07.26.
//

import Foundation

extension Array where Element == String {
    /// "A", "A and B", "A, B, and C": names in a sentence of the English UI, whatever the Mac's language
    /// (`ListFormatter` would follow it and write "A und B").
    public var englishList: String {
        formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
    }
}
