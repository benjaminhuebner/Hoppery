//
//  URL+Lenient.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 15.07.26.
//

import BrewCore
import Foundation

extension URL {
    /// Parses a URL string from external JSON, tolerating stray whitespace and unescaped spaces.
    init?(lenient string: String?) {
        guard let raw = string?.nonBlank else { return nil }
        if let url = URL(string: raw), url.scheme != nil {
            self = url
            return
        }
        guard let escaped = raw.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed),
              let url = URL(string: escaped), url.scheme != nil else { return nil }
        self = url
    }
}
