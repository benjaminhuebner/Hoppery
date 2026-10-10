//
//  HopperyAPI.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 10.10.26.
//

import Foundation

/// Endpoints of the Hoppery API, and the CaskFlow addresses the catalog reads besides it.
public enum HopperyAPI {
    /// Default base URL. A build can point the app elsewhere (e.g. the local development API) with the Info.plist
    /// key `HopperyAPIBaseURL`, set from the `HOPPERY_API_BASE_URL` build setting.
    public static let defaultBaseURL: URL = {
        if let value = Bundle.main.object(forInfoDictionaryKey: "HopperyAPIBaseURL") as? String,
           !value.isEmpty, !value.contains("$("), let url = URL(string: value), url.isSecureOrLoopback {
            return url
        }
        return productionBaseURL
    }()

    public static let productionBaseURL = URL(string: "https://hoppery-api.benjaminhuebner.com")!

    public static func catalogURL(base: URL) -> URL { base.appending(path: "v1/catalog.json") }

    /// CaskFlow (MIT, https://github.com/alielsokary/CaskFlow): vendor icons extracted from casks.
    public static func caskFlowIconURL(token: String) -> URL {
        URL(string: "https://cdn.jsdelivr.net/gh/alielsokary/CaskFlow@icons/\(token).png")!
    }

    public static let caskFlowCategoriesURL = URL(string: "https://github.com/alielsokary/CaskFlow/releases/latest/download/categories.json")!
    public static let caskFlowAddedDatesURL = URL(string: "https://github.com/alielsokary/CaskFlow/releases/latest/download/added_dates.json")!
}
