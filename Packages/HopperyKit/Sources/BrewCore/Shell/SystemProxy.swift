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

    /// The variables for the proxies a PAC file returned (`kCFProxyTypeKey` dictionaries, in order of preference):
    /// the first HTTP or HTTPS proxy for `http_proxy` and `https_proxy`, the first SOCKS proxy for `all_proxy`.
    /// Nothing when the file says DIRECT first.
    public static func variables(fromProxyEntries entries: [[String: Any]]) -> [String: String] {
        var result: [String: String] = [:]
        for entry in entries {
            let type = entry[kCFProxyTypeKey as String] as? String
            if type == kCFProxyTypeNone as String { break }
            let host = entry[kCFProxyHostNameKey as String], port = entry[kCFProxyPortNumberKey as String]
            if type == kCFProxyTypeHTTP as String || type == kCFProxyTypeHTTPS as String {
                guard result["https_proxy"] == nil, let address = address(host: host, port: port, scheme: "http") else { continue }
                result["http_proxy"] = address
                result["https_proxy"] = address
            } else if type == kCFProxyTypeSOCKS as String {
                guard result["all_proxy"] == nil, let address = address(host: host, port: port, scheme: "socks5h") else { continue }
                result["all_proxy"] = address
            }
        }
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

    static func noProxyEntry(_ raw: String) -> String? {
        var entry = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !entry.isEmpty, entry != "<local>", !entry.contains(where: { $0 == "," || $0.isWhitespace }) else { return nil }
        if entry == "*" { return entry }
        // "host:8080" (one colon; IPv6 addresses have several).
        if entry.filter({ $0 == ":" }).count == 1, let colon = entry.lastIndex(of: ":"),
           entry[entry.index(after: colon)...].allSatisfy(\.isNumber) {
            entry = String(entry[..<colon])
        }
        if let cidr = ipv4Network(entry) { return cidr }
        // Something IPv4-like that isn't an address or a network ("10.1"): left out rather than guessed at.
        if entry.allSatisfy({ $0.isNumber || $0 == "." || $0 == "*" || $0 == "/" }) { return nil }
        if entry.hasPrefix("*") {
            entry.removeFirst()
            if !entry.hasPrefix(".") { entry = "." + entry }
        }
        guard entry.count > 1, !entry.contains("*") else { return nil }
        return entry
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

    /// The variables for this Mac's current settings (read at most every 30 seconds).
    public static func current() -> [String: String] {
        let now = ContinuousClock.now
        if let cached = cache.withLock({ $0 }), now - cached.read < refreshInterval { return cached.variables }
        let settings = systemSettings()
        let pacURL = autoConfigurationURL(in: settings)
        let known = autoConfiguration.withLock { stored in stored?.url == pacURL ? stored?.variables : nil }
        if let pacURL, known == nil {
            // Resolved in the background for the commands after this one.
            Task.detached(priority: .utility) { await resolveAutoConfiguration(at: pacURL) }
        }
        let fresh = Self.variables(from: settings, autoConfigured: known ?? [:])
        cache.withLock { $0 = Cached(read: now, variables: fresh) }
        return fresh
    }

    /// Resolves an automatic proxy configuration (PAC file) for Homebrew's hosts before the first command runs, and
    /// notes in the console which proxy Homebrew gets. Call at launch; quick when there's no proxy.
    public static func prepare() async {
        let settings = systemSettings()
        if let pacURL = autoConfigurationURL(in: settings) {
            await resolveAutoConfiguration(at: pacURL)
        }
        cache.withLock { $0 = nil }
        let now = current()
        let proxies = ["https_proxy", "http_proxy", "all_proxy"].compactMap { now[$0] }
        if let first = proxies.first {
            CommandJournal.note("Homebrew and zerobrew use the proxy from System Settings: \(first)")
        }
    }

    private static func systemSettings() -> [String: Any] {
        CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] ?? [:]
    }

    private static func autoConfigurationURL(in settings: [String: Any]) -> String? {
        guard flag(settings[kCFNetworkProxiesProxyAutoConfigEnable as String]),
              let url = settings[kCFNetworkProxiesProxyAutoConfigURLString as String] as? String,
              !url.isEmpty else { return nil }
        return url
    }

    /// Downloads the PAC file (directly, with a short time limit) and asks it about Homebrew's hosts. A file that can't
    /// be read or run leaves Homebrew without a proxy.
    private static func resolveAutoConfiguration(at address: String) async {
        guard let url = URL(string: address), ["http", "https", "file"].contains(url.scheme?.lowercased() ?? "") else { return }
        let script: String?
        if url.isFileURL {
            script = try? String(contentsOf: url, encoding: .utf8)
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.connectionProxyDictionary = [:]
            configuration.timeoutIntervalForRequest = 8
            let session = URLSession(configuration: configuration)
            defer { session.finishTasksAndInvalidate() }
            if let (data, response) = try? await session.data(from: url),
               (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true {
                script = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
            } else {
                script = nil
            }
        }
        var resolved: [String: String] = [:]
        if let script {
            for host in homebrewHosts {
                var error: Unmanaged<CFError>?
                let proxies = CFNetworkCopyProxiesForAutoConfigurationScript(script as CFString, host as CFURL, &error)?
                    .takeRetainedValue() as? [[String: Any]] ?? []
                error?.release()
                for (name, value) in Self.variables(fromProxyEntries: proxies) where resolved[name] == nil {
                    resolved[name] = value
                }
            }
        }
        autoConfiguration.withLock { $0 = (address, resolved) }
        cache.withLock { $0 = nil }
    }

    // MARK: - Helpers

    private static func flag(_ value: Any?) -> Bool {
        (value as? NSNumber)?.boolValue ?? (value as? Bool) ?? false
    }

    /// `scheme://host:port`, or nil for an empty host or a missing or zero port.
    static func address(host: Any?, port: Any?, scheme: String) -> String? {
        guard let host = (host as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !host.isEmpty,
              !host.contains(where: { $0.isWhitespace || $0 == "/" || $0 == "@" }) else { return nil }
        let number = (port as? NSNumber)?.intValue ?? (port as? Int) ?? (port as? String).flatMap { Int($0) } ?? 0
        guard (1...65_535).contains(number) else { return nil }
        let bracketed = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        return "\(scheme)://\(bracketed):\(number)"
    }
}
