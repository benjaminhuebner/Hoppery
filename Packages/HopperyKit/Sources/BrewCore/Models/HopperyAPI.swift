//
//  HopperyAPI.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 10.10.26.
//

import Foundation

/// Addresses of the Hoppery API, and the CaskFlow addresses the catalog reads besides it.
public enum HopperyAPI {
    public static let baseURL = URL(string: "https://hoppery.benjaminhuebner.com/api/v1")!

    /// One of the API's files: `casks`, `formulae` or `discover`.
    public static func fileURL(_ name: String, base: URL) -> URL { base.appending(path: "\(name).json") }

    /// CaskFlow (MIT, https://github.com/alielsokary/CaskFlow): vendor icons extracted from casks.
    public static func caskFlowIconURL(token: String) -> URL {
        URL(string: "https://cdn.jsdelivr.net/gh/alielsokary/CaskFlow@icons/\(token).png")!
    }

    public static let caskFlowCategoriesURL = URL(string: "https://github.com/alielsokary/CaskFlow/releases/latest/download/categories.json")!
    public static let caskFlowAddedDatesURL = URL(string: "https://github.com/alielsokary/CaskFlow/releases/latest/download/added_dates.json")!
}
