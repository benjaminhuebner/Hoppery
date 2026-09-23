//
//  String+Trimming.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 23.09.26.
//

import Foundation

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
