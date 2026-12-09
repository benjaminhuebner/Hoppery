//
//  SystemProxyTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 29.11.26.
//

import CFNetwork
import Foundation
import Testing
@testable import BrewCore

/// The system proxy as the variables Homebrew's curl, git and zerobrew read.
@Suite("System proxy")
struct SystemProxyTests {
    private func key(_ name: CFString) -> String { name as String }

    @Test("Manual HTTP, HTTPS and SOCKS proxies become http_proxy, https_proxy and all_proxy")
    func manualProxies() {
        let settings: [String: Any] = [
            key(kCFNetworkProxiesHTTPEnable): 1, key(kCFNetworkProxiesHTTPProxy): "proxy.corp.example",
            key(kCFNetworkProxiesHTTPPort): 8080,
            key(kCFNetworkProxiesHTTPSEnable): 1, key(kCFNetworkProxiesHTTPSProxy): "secure.corp.example",
            key(kCFNetworkProxiesHTTPSPort): 3128,
            key(kCFNetworkProxiesSOCKSEnable): 1, key(kCFNetworkProxiesSOCKSProxy): "socks.corp.example",
            key(kCFNetworkProxiesSOCKSPort): 1080,
            key(kCFNetworkProxiesExceptionsList): ["*.local", "169.254/16"],
            // A user name in the settings never reaches the address (the password is in the keychain, never read).
            "HTTPUser": "someone",
        ]
        let variables = SystemProxy.variables(from: settings)
        #expect(variables["http_proxy"] == "http://proxy.corp.example:8080")
        #expect(variables["https_proxy"] == "http://secure.corp.example:3128")
        #expect(variables["all_proxy"] == "socks5h://socks.corp.example:1080")
        #expect(variables["no_proxy"] == ".local,169.254.0.0/16,localhost,127.0.0.1,::1")
        #expect(!variables.values.contains { $0.contains("someone") || $0.contains("@") })
    }

    @Test("No proxy turned on means no variables, not even no_proxy")
    func nothingSet() {
        #expect(SystemProxy.variables(from: [key(kCFNetworkProxiesExceptionsList): ["*.local", "169.254/16"]]).isEmpty)
        #expect(SystemProxy.variables(from: [key(kCFNetworkProxiesHTTPEnable): 0, key(kCFNetworkProxiesHTTPProxy): "p",
                                             key(kCFNetworkProxiesHTTPPort): 80]).isEmpty)
    }

    @Test("Port 0, a missing port and an empty host are ignored; IPv6 hosts get brackets")
    func addresses() {
        #expect(SystemProxy.variables(from: [key(kCFNetworkProxiesHTTPEnable): 1, key(kCFNetworkProxiesHTTPProxy): "p.example",
                                             key(kCFNetworkProxiesHTTPPort): 0]).isEmpty)
        #expect(SystemProxy.variables(from: [key(kCFNetworkProxiesHTTPEnable): 1, key(kCFNetworkProxiesHTTPProxy): "p.example"]).isEmpty)
        #expect(SystemProxy.variables(from: [key(kCFNetworkProxiesHTTPEnable): 1, key(kCFNetworkProxiesHTTPProxy): "  ",
                                             key(kCFNetworkProxiesHTTPPort): 8080]).isEmpty)
        #expect(SystemProxy.address(host: "fd00::1", port: 3128, scheme: "http") == "http://[fd00::1]:3128")
        #expect(SystemProxy.address(host: "user:pass@p.example", port: 80, scheme: "http") == nil)
        #expect(SystemProxy.address(host: "p.example", port: 70_000, scheme: "http") == nil)
    }

    @Test("macOS's bypass list is translated for curl's no_proxy")
    func noProxyTranslation() {
        let list = SystemProxy.noProxy(from: ["*.local", "169.254/16", "192.168.*", "10.0.0.0/8", "Example.com:8080",
                                              "<local>", "fe80::1", "*.corp.example.com", "intranet", "10.1", "*",
                                              "", "bad entry", "172.16.*.*", ".already.example"])
        #expect(list == ".local,169.254.0.0/16,192.168.0.0/16,10.0.0.0/8,example.com,fe80::1,.corp.example.com,intranet,*,172.16.0.0/16,.already.example,localhost,127.0.0.1,::1")
    }

    @Test("Variables the user set are never replaced, in either case")
    func explicitVariablesWin() {
        let proxy = ["http_proxy": "http://system:8080", "https_proxy": "http://system:8080",
                     "all_proxy": "socks5h://system:1080", "no_proxy": "localhost"]
        var environment = ["HTTPS_PROXY": "http://mine:9999", "no_proxy": "mine.example"]
        SystemProxy.fill(&environment, with: proxy)
        #expect(environment["https_proxy"] == nil)
        #expect(environment["HTTPS_PROXY"] == "http://mine:9999")
        #expect(environment["no_proxy"] == "mine.example")
        #expect(environment["http_proxy"] == "http://system:8080")
        #expect(environment["all_proxy"] == "socks5h://system:1080")
    }

    @Test("A PAC file's answer is used only with automatic configuration on and no proxy set by hand")
    func autoConfiguration() {
        let entries: [[String: Any]] = [
            [key(kCFProxyTypeKey): key(kCFProxyTypeHTTPS), key(kCFProxyHostNameKey): "pac-proxy.example",
             key(kCFProxyPortNumberKey): 8443],
            [key(kCFProxyTypeKey): key(kCFProxyTypeNone)],
        ]
        let fromPAC = SystemProxy.variables(fromProxyEntries: entries)
        #expect(fromPAC == ["http_proxy": "http://pac-proxy.example:8443", "https_proxy": "http://pac-proxy.example:8443"])
        #expect(SystemProxy.variables(fromProxyEntries: [[key(kCFProxyTypeKey): key(kCFProxyTypeNone)]] + entries).isEmpty)

        let pacOn: [String: Any] = [key(kCFNetworkProxiesProxyAutoConfigEnable): 1,
                                    key(kCFNetworkProxiesProxyAutoConfigURLString): "http://wpad.example/proxy.pac",
                                    key(kCFNetworkProxiesExceptionsList): ["*.local"]]
        let variables = SystemProxy.variables(from: pacOn, autoConfigured: fromPAC)
        #expect(variables["https_proxy"] == "http://pac-proxy.example:8443")
        #expect(variables["no_proxy"] == ".local,localhost,127.0.0.1,::1")
        #expect(SystemProxy.variables(from: [:], autoConfigured: fromPAC).isEmpty)
    }

    @Test("Every command's environment gets the proxy only where nothing was set")
    func shellEnvironment() {
        let proxy = ["http_proxy": "http://proxy.example:8080", "https_proxy": "http://proxy.example:8080"]
        let environment = ShellEnvironment.base(extra: ["https_proxy": "http://extra:1"], proxy: proxy)
        #expect(environment["https_proxy"] == "http://extra:1")
        // The environment this runs in may set one already; then that one stays.
        let inherited = ProcessInfo.processInfo.environment
        let setByHand = inherited["http_proxy"] != nil || inherited["HTTP_PROXY"] != nil
        #expect(environment["http_proxy"] == (setByHand ? inherited["http_proxy"] : "http://proxy.example:8080"))
    }
}
