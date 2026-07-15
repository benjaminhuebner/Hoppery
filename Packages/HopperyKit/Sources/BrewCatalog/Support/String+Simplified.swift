//
//  String+Simplified.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 15.07.26.
//

import Foundation

extension String {
    /// Lower-cased letters and digits only, for comparing names loosely ("Visual Studio Code" → "visualstudiocode").
    var simplified: String {
        String(lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }
}
