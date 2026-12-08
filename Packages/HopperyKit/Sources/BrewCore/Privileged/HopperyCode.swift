//
//  HopperyCode.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 13.10.26.
//

import Foundation
import Security

/// Hoppery's code signature: the team that signed this process, the identifiers of the app's parts, and checks of
/// other processes against them. The helper trusts nothing but Hoppery's own signed code (same team).
public enum HopperyCode {
    public static let appIdentifier = "com.benjaminhuebner.Hoppery"
    /// HopperyAgent: the updater that runs while Hoppery is closed.
    public static let agentIdentifier = "com.benjaminhuebner.Hoppery.agent"
    /// HopperyHelper: the root daemon.
    public static let helperIdentifier = "com.benjaminhuebner.Hoppery.helper"
    /// hoppery-askpass: the program `sudo -A` runs.
    public static let askpassIdentifier = "com.benjaminhuebner.Hoppery.askpass"

    /// The team that signed this process; nil when it is ad-hoc signed (Debug builds), which can't use the helper.
    public static let teamIdentifier: String? = {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        return team(of: staticCode)
    }()

    /// Where the running app really is. Opened from a download in place, it runs from a random read-only copy (App
    /// Translocation) that can't be moved or trashed and is gone after it quits; this is the copy it came from.
    public static var appBundleURL: URL {
        originalURL(ofTranslocated: Bundle.main.bundleURL) ?? Bundle.main.bundleURL
    }

    /// The original of a translocated `url`; nil when it isn't translocated. Security exports these two calls without
    /// a header, so they are looked up at run time.
    static func originalURL(ofTranslocated url: URL) -> URL? {
        typealias IsTranslocated = @convention(c) (CFURL, UnsafeMutablePointer<Bool>, UnsafeMutableRawPointer?) -> DarwinBoolean
        typealias OriginalPath = @convention(c) (CFURL, UnsafeMutableRawPointer?) -> Unmanaged<CFURL>?
        guard let security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY),
              let isSymbol = dlsym(security, "SecTranslocateIsTranslocatedURL"),
              let originalSymbol = dlsym(security, "SecTranslocateCreateOriginalPathForURL") else { return nil }
        var translocated = false
        guard unsafeBitCast(isSymbol, to: IsTranslocated.self)(url as CFURL, &translocated, nil).boolValue, translocated,
              let original = unsafeBitCast(originalSymbol, to: OriginalPath.self)(url as CFURL, nil) else { return nil }
        return original.takeRetainedValue() as URL
    }

    /// The team that signed `code`; nil for Apple's own, ad-hoc signed and unsigned code.
    static func team(of code: SecStaticCode) -> String? {
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dictionary = info as? [String: Any] else { return nil }
        return dictionary[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// A code requirement: signed by Apple's CA chain for developers (Developer ID or Apple Development), by `team`,
    /// with one of `identifiers`.
    public static func requirement(team: String, identifiers: [String]) -> String {
        let alternatives = identifiers.map { "identifier \"\($0)\"" }.joined(separator: " or ")
        return "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\" and (\(alternatives))"
    }

    /// Whether the running process `pid` has a valid signature that satisfies `requirement`.
    public static func process(_ pid: pid_t, satisfies requirement: String) -> Bool {
        guard let code = guestCode(pid) else { return false }
        return satisfies(code, requirement)
    }

    /// Which of `identifiers` the process `pid` is, signed by `team`; nil otherwise, ad-hoc copies included. Looked up
    /// by pid since XPC's C API has no public peer audit token, so `HelperServer` pins the answer on the connection.
    public static func signingIdentifier(ofProcess pid: pid_t, team: String, among identifiers: [String]) -> String? {
        guard let code = guestCode(pid) else { return nil }
        // The running code is checked against each requirement in turn, so the identifier can't come from a
        // different signature than the one that was checked.
        return identifiers.first { satisfies(code, requirement(team: team, identifiers: [$0])) }
    }

    private static func satisfies(_ code: SecCode, _ requirement: String) -> Bool {
        var parsed: SecRequirement?
        guard SecRequirementCreateWithString(requirement as CFString, [], &parsed) == errSecSuccess, let parsed else {
            return false
        }
        return SecCodeCheckValidity(code, [], parsed) == errSecSuccess
    }

    private static func guestCode(_ pid: pid_t) -> SecCode? {
        var code: SecCode?
        let attributes = [kSecGuestAttributePid: NSNumber(value: pid)] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess else { return nil }
        return code
    }
}
