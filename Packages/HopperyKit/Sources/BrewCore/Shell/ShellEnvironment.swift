//
//  ShellEnvironment.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.07.26.
//

import Foundation

/// Environment for child processes. GUI apps don't inherit the login shell's PATH, so this builds a predictable one
/// that includes every place Homebrew and zerobrew live, plus the system proxy (`SystemProxy`).
public enum ShellEnvironment {
    public static var homeDirectory: URL { FileManager.default.homeDirectoryForCurrentUser }

    /// `path` with `~` or a leading `~/` replaced by `home`; any other path unchanged.
    public static func expandingTilde(_ path: String, home: String = homeDirectory.path) -> String {
        if path == "~" { return home }
        return path.hasPrefix("~/") ? home + path.dropFirst() : path
    }

    /// Search path used for all child processes.
    public static var searchPath: [String] {
        let home = homeDirectory.path
        return [
            "/opt/homebrew/bin", "/opt/homebrew/sbin",
            "\(home)/.local/bin", "\(home)/.zerobrew/bin", "/opt/zerobrew/bin",
            "/usr/local/bin", "/usr/local/sbin",
            "/usr/bin", "/bin", "/usr/sbin", "/sbin",
        ]
    }

    /// Minimal, deterministic environment.
    public static func base(extra: [String: String] = [:]) -> [String: String] {
        base(extra: extra, proxy: SystemProxy.current())
    }

    /// - Parameter proxy: the proxy variables (`SystemProxy`), filled in where the environment sets none.
    static func base(extra: [String: String], proxy: [String: String]) -> [String: String] {
        let info = ProcessInfo.processInfo.environment
        var env: [String: String] = [
            "PATH": searchPath.joined(separator: ":"),
            "HOME": homeDirectory.path,
            "LANG": "en_US.UTF-8",
            "LC_ALL": "en_US.UTF-8",
            "TERM": "xterm-256color",
            "COLUMNS": "200",
        ]
        for key in ["USER", "LOGNAME", "SHELL", "TMPDIR", "SSH_AUTH_SOCK",
                    "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "NO_PROXY",
                    "http_proxy", "https_proxy", "all_proxy", "no_proxy"] {
            if let value = info[key] { env[key] = value }
        }
        if env["USER"] == nil { env["USER"] = NSUserName() }
        if env["SHELL"] == nil { env["SHELL"] = "/bin/zsh" }
        // The system proxy, unless the environment already sets one.
        SystemProxy.fill(&env, with: proxy)
        env.merge(extra) { _, new in new }
        return env
    }

    /// Application Support folder for Hoppery (created on demand).
    public static var applicationSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appending(path: "Hoppery", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Caches folder for Hoppery (created on demand).
    public static var cachesDirectory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = base.appending(path: "com.benjaminhuebner.Hoppery", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static var isAppleSilicon: Bool {
        var sysinfo = utsname()
        uname(&sysinfo)
        let machine = withUnsafePointer(to: &sysinfo.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
        return machine.hasPrefix("arm64")
    }
}
