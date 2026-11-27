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

    /// `localhost`, `::1`, or an IPv4 literal in 127.0.0.0/8. Case and the brackets of an IPv6 literal don't count.
    private static func isLoopbackHostName(_ name: String) -> Bool {
        let host = name.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "localhost" || host == "::1" { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4, parts.first == "127" else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.count <= 3 && part.allSatisfy(\.isASCII) && part.allSatisfy(\.isNumber) && (Int(part) ?? 256) <= 255
        }
    }

    /// Plain http to this Mac, e.g. the local development API at http://127.0.0.1:8787.
    private var isLoopbackHTTP: Bool {
        guard scheme?.lowercased() == "http", let host = host() else { return false }
        return URL.isLoopbackHostName(host)
    }

    /// https with a host, or http to this Mac. Traffic to loopback can't be intercepted on the network,
    /// so local development servers (the Hoppery API) are accepted without TLS.
    public var isSecureOrLoopback: Bool {
        isSecureWebURL || isLoopbackHTTP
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
