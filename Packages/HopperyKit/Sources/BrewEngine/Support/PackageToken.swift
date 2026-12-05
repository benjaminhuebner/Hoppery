//
//  PackageToken.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 27.08.26.
//

import BrewCore
import Foundation

enum PackageToken {
    /// Rejects anything that could be read as a command-line option or isn't a plausible Homebrew/zerobrew name
    /// (`firefox`, `openssl@3`, `user/tap/name`, `cask:op`). A slash is accepted only in a tap package's full name
    /// (`TapName.ofPackage`), so no path gets through.
    static func validated(_ token: String) throws -> String {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789@._+-/:")
        guard !trimmed.isEmpty, trimmed.count <= 256, !trimmed.hasPrefix("-"),
              trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }),
              !trimmed.contains("/") || TapName.ofPackage(trimmed) != nil
        else {
            throw BrewError.unsupported(String(localized: "Couldn’t use “\(token)” because it isn’t a valid name.",
                                               bundle: #bundle))
        }
        return trimmed
    }
}
