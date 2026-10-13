//
//  TouchIDSudo.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 13.10.26.
//

import Foundation
import LocalAuthentication

/// Touch ID for `sudo`: an `auth sufficient pam_tid.so` line in `/etc/pam.d/sudo_local`, which macOS updates leave
/// alone. Hoppery marks its line and only ever removes that one.
public enum TouchIDSudo {
    static let path = "/etc/pam.d/sudo_local"
    static let marker = "# added by Hoppery"
    static let line = "auth       sufficient     pam_tid.so \(marker)"

    /// The Mac has Touch ID (built in or a Magic Keyboard with Touch ID) with a fingerprint set up.
    public static var isAvailable: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    /// `sudo` accepts Touch ID: an active `pam_tid.so` line, Hoppery's or the user's own.
    public static var isEnabled: Bool { isEnabled(in: (try? String(contentsOfFile: path, encoding: .utf8)) ?? "") }

    /// Hoppery's own line is in the file.
    public static var isEnabledByHoppery: Bool {
        ((try? String(contentsOfFile: path, encoding: .utf8)) ?? "").contains(marker)
    }

    static func isEnabled(in contents: String) -> Bool {
        contents.split(whereSeparator: \.isNewline).contains { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            return !line.hasPrefix("#") && line.hasPrefix("auth") && line.contains("pam_tid.so")
        }
    }

    /// Adds Hoppery's line unless `sudo` already accepts Touch ID. Run as root (`AdminRunner`). The file is
    /// written next to the original and moved over it, so `sudo` never reads half a file.
    public static var enableScript: String {
        let file = ShellCommand.quote(path)
        let temporary = ShellCommand.quote(path + ".hoppery")
        return """
        if ! /usr/bin/grep -Eq '^[[:space:]]*auth[[:space:]].*pam_tid\\.so' \(file) 2>/dev/null; then \
        { if [ -f \(file) ]; then /bin/cat \(file); fi; echo \(ShellCommand.quote(line)); } > \(temporary) && \
        /usr/sbin/chown root:wheel \(temporary) && /bin/chmod 444 \(temporary) && /bin/mv -f \(temporary) \(file); fi
        """
    }

    /// Removes the line Hoppery added; leaves everything else. Run as root (`AdminRunner`).
    public static var disableScript: String {
        let file = ShellCommand.quote(path)
        return "if /usr/bin/grep -q \(ShellCommand.quote(marker)) \(file) 2>/dev/null; then "
            + "/usr/bin/sed -i '' \(ShellCommand.quote("/\(marker)$/d")) \(file); fi"
    }
}
