//
//  CatalogSession.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 13.07.26.
//

import Foundation

extension URLSession {
    /// The session for catalog data, images, homepages and the App Store and GitHub lookups. Like `.shared`, but it
    /// never stores or sends cookies (image and homepage hosts are chosen by third parties) and a download may take
    /// at most 10 minutes. Shared by the catalog and artwork services, so `AppStoreLookup`'s per-session backoff
    /// covers both.
    public static let brewCatalog: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForResource = 600
        return URLSession(configuration: configuration)
    }()
}
