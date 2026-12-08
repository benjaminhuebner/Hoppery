//
//  URL+Loopback.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 27.11.26.
//

import Foundation

extension URL {
    /// True for `https://` URLs with a host.
    public var isSecureWebURL: Bool { scheme?.lowercased() == "https" && !(host() ?? "").isEmpty }

    /// True for `http://` and `https://` URLs with a host: safe to open in the browser. Other schemes (`file`,
    /// `smb`, app URL schemes) would launch handlers or mount shares.
    public var isWebURL: Bool { ["http", "https"].contains(scheme?.lowercased()) && !(host() ?? "").isEmpty }

    /// The host without a leading "www." ("github.com"), for labels; nil when the URL has none.
    public var hostWithoutWWW: String? {
        host().map { $0.lowercased().hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
    }

    /// The host names this Mac or the local network rather than a public server (`isLocalHostName`), read
    /// percent-decoded as the connection would use it.
    public var isLocalHost: Bool {
        URL.isLocalHostName(host(percentEncoded: false) ?? "")
    }

    /// `localhost` and `*.localhost`, `.local` (Bonjour) names, and every IP address literal: IPv6, and IPv4 in any
    /// spelling the resolver accepts (`127.1`, `2130706433`, `0x7f.1`), i.e. whenever the last label is a number.
    /// Public files and endpoints are served by name; connecting to one of these reaches the user's own Mac or
    /// network (and makes macOS ask for local network access). Case, brackets and a trailing dot don't count.
    private static func isLocalHostName(_ name: String) -> Bool {
        var host = name.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        while host.hasSuffix(".") { host.removeLast() }
        if host.isEmpty || host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") { return true }
        if host.contains(":") { return true }  // IPv6 literal
        let last = host.split(separator: ".", omittingEmptySubsequences: false).last ?? ""
        if !last.isEmpty, last.allSatisfy({ $0.isASCII && $0.isNumber }) { return true }
        return last.hasPrefix("0x") && last.dropFirst(2).allSatisfy { $0.isASCII && $0.isHexDigit }
    }
}
