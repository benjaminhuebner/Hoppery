//
//  MacIdentity.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 09.11.26.
//

import CryptoKit
import Foundation
import IOKit
import SystemConfiguration

/// Which Mac this is, for the lists in iCloud (`MacAppList`).
public enum MacIdentity {
    /// Stable on this Mac and different on every other one: derived from the Mac's hardware UUID, which Migration
    /// Assistant doesn't carry to a new Mac (a saved id in the preferences would, and the new Mac would overwrite the
    /// old one's list). Hashed, so the hardware UUID itself never leaves the Mac.
    public static let id: String = {
        if let uuid = platformUUID { return MacIdentity.id(forPlatformUUID: uuid) }
        // No hardware UUID (never seen): a random id kept in the preferences.
        let key = "Hoppery.macID"
        if let saved = UserDefaults.standard.string(forKey: key) { return saved }
        let made = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "").prefix(16)
        UserDefaults.standard.set(String(made), forKey: key)
        return String(made)
    }()

    /// 16 hex digits of a hash of the hardware UUID.
    static func id(forPlatformUUID uuid: String) -> String {
        let digest = SHA256.hash(data: Data("Hoppery.mac.\(uuid)".utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// This Mac's name from System Settings → General → Sharing, on one line and without path separators, so it can
    /// go into a file name. Read from the system configuration store, which answers at once (`Host.current()` can
    /// wait on the network).
    public static var name: String? {
        guard let name = SCDynamicStoreCopyComputerName(nil, nil) as String?,
              !name.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .split(whereSeparator: \.isNewline).joined(separator: " ")
    }

    private static var platformUUID: String? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        let value = IORegistryEntryCreateCFProperty(service, kIOPlatformUUIDKey as CFString, kCFAllocatorDefault, 0)
        return value?.takeRetainedValue() as? String
    }
}
