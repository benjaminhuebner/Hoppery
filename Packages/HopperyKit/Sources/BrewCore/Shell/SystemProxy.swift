//
//  SystemProxy.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 27.11.26.
//

import CFNetwork
import Foundation
import Synchronization

/// The system proxy settings as the variables command line tools read.
///
/// `URLSession` uses the system proxy by itself, but curl, git, zerobrew and the Homebrew installer only read
/// `http_proxy`, `https_proxy`, `all_proxy` and `no_proxy`, which a GUI app doesn't have. `ShellEnvironment.base` adds
/// them to every command, so installs work behind a company proxy too.
///
/// - Variables already in the environment, in either case, are never replaced (and Homebrew's `brew.env` files are
///   read after the environment, so they win too).
/// - Only host and port: proxy passwords stay in the keychain, so an address here can be shown in the console.
/// - A PAC file is resolved once for Homebrew's hosts (`prepare()`); until then, or if it can't run, no PAC proxy is
///   added. WPAD isn't followed.
public enum SystemProxy {
    /// Hosts Homebrew downloads from: its API and the bottles. A PAC file is asked about these.
    static let homebrewHosts = [URL(string: "https://ghcr.io/")!, URL(string: "https://formulae.brew.sh/")!]

    /// Always kept off the proxy once one is set: this Mac itself.
    static let loopback = ["localhost", "127.0.0.1", "::1"]

    // MARK: - Building the variables

    /// The variables for a settings dictionary as `CFNetworkCopySystemProxySettings()` returns it (tests pass their own).
    /// - Parameter autoConfigured: what a PAC file said for Homebrew's hosts (`proxyEntries`), used when the settings
    ///   turn on automatic configuration and set no proxy by hand.
    public static func variables(from settings: [String: Any], autoConfigured: [String: String] = [:]) -> [String: String] {
        var result: [String: String] = [:]
        if flag(settings[kCFNetworkProxiesHTTPEnable as String]),
           let address = address(host: settings[kCFNetworkProxiesHTTPProxy as String],
                                 port: settings[kCFNetworkProxiesHTTPPort as String], scheme: "http") {
            result["http_proxy"] = address
        }
        // "Secure web proxy (HTTPS)" is the proxy for https addresses; curl speaks to it with HTTP CONNECT.
        if flag(settings[kCFNetworkProxiesHTTPSEnable as String]),
           let address = address(host: settings[kCFNetworkProxiesHTTPSProxy as String],
                                 port: settings[kCFNetworkProxiesHTTPSPort as String], scheme: "http") {
            result["https_proxy"] = address
        }
        // socks5h: the proxy resolves host names too, as it does for the rest of the Mac.
        if flag(settings[kCFNetworkProxiesSOCKSEnable as String]),
           let address = address(host: settings[kCFNetworkProxiesSOCKSProxy as String],
                                 port: settings[kCFNetworkProxiesSOCKSPort as String], scheme: "socks5h") {
            result["all_proxy"] = address
        }
        if result.isEmpty, flag(settings[kCFNetworkProxiesProxyAutoConfigEnable as String]) {
            result = autoConfigured.filter { $0.key != "no_proxy" }
        }
        guard !result.isEmpty else { return [:] }
        let exceptions = (settings[kCFNetworkProxiesExceptionsList as String] as? [Any] ?? []).compactMap { $0 as? String }
        result["no_proxy"] = noProxy(from: exceptions)
        return result
    }

    /// macOS's "Bypass proxy settings for these hosts & domains" as curl and zerobrew read `no_proxy`: `*.local` becomes
    /// `.local` (curl has no wildcards, a leading dot means "and everything below"), `169.254/16` and `192.168.*` become
    /// `169.254.0.0/16` and `192.168.0.0/16` (CIDR), a port is dropped (`no_proxy` has none), and this Mac itself
    /// (`localhost`, `127.0.0.1`, `::1`) is always added.
    public static func noProxy(from exceptions: [String]) -> String {
        var entries: [String] = []
        for raw in exceptions {
            guard let entry = noProxyEntry(raw), !entries.contains(entry) else { continue }
            entries.append(entry)
        }
        for host in loopback where !entries.contains(host) { entries.append(host) }
        return entries.joined(separator: ",")
    }

    /// `169.254/16` → `169.254.0.0/16`, `192.168.*` or `192.168.*.*` → `192.168.0.0/16`, `10.0.0.0/8` stays. Nil for
    /// anything that isn't an IPv4 address or network.
    static func ipv4Network(_ entry: String) -> String? {
        let parts = entry.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return nil }
        var octets = parts[0].split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard (1...4).contains(octets.count) else { return nil }
        // Trailing wildcards: the network is the octets before them.
        var wildcards = 0
        while let last = octets.last, last == "*" {
            octets.removeLast()
            wildcards += 1
        }
        guard !octets.isEmpty, octets.allSatisfy({ !$0.isEmpty && $0.count <= 3 && $0.allSatisfy(\.isNumber) && Int($0)! <= 255 })
        else { return nil }
        let mask: Int
        if parts.count == 2 {
            guard wildcards == 0, let value = Int(parts[1]), (0...32).contains(value) else { return nil }
            mask = value
        } else if wildcards > 0 {
            mask = octets.count * 8
        } else if octets.count == 4 {
            return octets.joined(separator: ".")
        } else {
            return nil  // "10.1": not something macOS documents; leave it out rather than guess.
        }
        while octets.count < 4 { octets.append("0") }
        return octets.joined(separator: ".") + "/\(mask)"
    }

    /// Adds `proxy` to `environment` where the environment has no value for that variable in either case.
    public static func fill(_ environment: inout [String: String], with proxy: [String: String]) {
        for (name, value) in proxy {
            guard environment[name] == nil, environment[name.uppercased()] == nil else { continue }
            environment[name] = value
        }
    }

    // MARK: - This Mac's settings

    private struct Cached {
        var read: ContinuousClock.Instant
        var variables: [String: String]
    }
    private static let cache = Mutex<Cached?>(nil)
    /// What the PAC file said, by its address.
    private static let autoConfiguration = Mutex<(url: String, variables: [String: String])?>(nil)
    /// Settings are read again after this long, in case the network changed.
    private static let refreshInterval: Duration = .seconds(30)

    // MARK: - Helpers

    private static func flag(_ value: Any?) -> Bool {
        (value as? NSNumber)?.boolValue ?? (value as? Bool) ?? false
    }
}
