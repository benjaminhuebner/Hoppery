//
//  AskpassHelper.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 16.10.26.
//

import BrewCore
import Foundation
import Synchronization

/// The `SUDO_ASKPASS` program `sudo -A` runs when a step needs administrator rights (`forSudo()`):
/// - With the helper: `hoppery-askpass` from the app bundle, falling back to this script's dialog.
/// - Otherwise this JXA script, a native password dialog printing to stdout; exit 1 on cancel makes sudo give up.
/// - In HopperyAgent without the helper: `/usr/bin/false`, so nothing asks while Hoppery is closed.
public enum AskpassHelper {
    static let appBundleIdentifier = "com.benjaminhuebner.Hoppery"
    static let dialogTitle = "Hoppery"
    static let dialogMessage = String(localized: "Hoppery needs your Mac password to continue.", bundle: #bundle)
    /// Shown when sudo asks again because the password was wrong.
    static let retryMessage = String(localized: "That password wasn’t accepted. Enter your Mac password again.",
                                     bundle: #bundle)
    static let cancelButton = String(localized: "Cancel", bundle: #bundle)
    static let okButton = String(localized: "OK", bundle: #bundle)

    /// Environment variables `hoppery-askpass` sets when it runs this script: the `sudo` process the markers are
    /// named after (the script's own parent is then `hoppery-askpass`), and the first dialog's text.
    public static let sudoPIDVariable = "HOPPERY_SUDO_PID"
    public static let messageVariable = AdminRunner.askpassMessageVariable

    /// The askpass program for Homebrew's `sudo` right now (see the type's description).
    public static func forSudo() -> URL? {
        if PrivilegedAccess.runsScriptsWithHelper, let bundled = bundledProgram,
           PrivilegedAccess.answersSudoWithHelper || PrivilegedAccess.isInteractive {
            return bundled
        }
        if !PrivilegedAccess.isInteractive { return URL(fileURLWithPath: "/usr/bin/false") }
        return try? install()
    }

    /// `Hoppery.app/Contents/MacOS/hoppery-askpass`, found from the app or HopperyAgent (both run from the
    /// app bundle).
    static var bundledProgram: URL? {
        Bundle.main.url(forAuxiliaryExecutable: "hoppery-askpass")
    }

    /// `~/Library/Application Support/Hoppery/askpass`
    public static var url: URL {
        ShellEnvironment.applicationSupportDirectory.appending(path: "askpass", directoryHint: .notDirectory)
    }

    private static let verifiedPath = Mutex<String?>(nil)

    /// Writes the script if it is missing or outdated and makes it executable (0700). Cheap when up to date.
    @discardableResult
    public static func install() throws -> URL {
        let target = url
        if let verified = verifiedPath.withLock({ $0 }), verified == target.path,
           FileManager.default.isExecutableFile(atPath: target.path) {
            return target
        }

        installIcon()
        let source = scriptSource(appBundlePath: currentAppBundlePath, iconCopyPath: iconURL.path)
        let data = Data(source.utf8)
        let fm = FileManager.default
        if (try? Data(contentsOf: target)) != data {
            try data.write(to: target, options: .atomic)
        }
        let permissions = (try? fm.attributesOfItem(atPath: target.path))?[.posixPermissions] as? NSNumber
        if permissions?.int16Value != 0o700 {
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: target.path)
        }
        verifiedPath.withLock { $0 = target.path }
        return target
    }

    /// `~/Library/Application Support/Hoppery/askpass-icon.icns`: Hoppery's icon for the dialog, beside the script.
    static var iconURL: URL {
        url.deletingLastPathComponent().appending(path: "askpass-icon.icns", directoryHint: .notDirectory)
    }

    /// Copies Hoppery's icon beside the script (again when it changed), so the dialog never reads the app bundle:
    /// with Hoppery in the Downloads folder, macOS would otherwise ask for access to Downloads mid-install. Without a
    /// copy the script falls back to the bundle.
    static func installIcon() {
        guard let bundlePath = currentAppBundlePath, let bundle = Bundle(path: bundlePath) else { return }
        let names = [bundle.object(forInfoDictionaryKey: "CFBundleIconFile") as? String, "AppIcon"].compactMap { $0 }
        let fm = FileManager.default
        for name in names {
            let base = name.hasSuffix(".icns") ? String(name.dropLast(5)) : name
            guard let source = bundle.url(forResource: base, withExtension: "icns"),
                  let data = try? Data(contentsOf: source) else { continue }
            if (try? Data(contentsOf: iconURL)) != data {
                try? fm.createDirectory(at: iconURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: iconURL, options: .atomic)
            }
            return
        }
    }

    /// The running app's bundle, used as the first fallback when Launch Services can't find Hoppery.
    static var currentAppBundlePath: String? {
        let path = HopperyCode.appBundleURL.path
        return path.hasSuffix(".app") ? path : nil
    }

    /// The helper script. sudo strips the environment, so it finds the icon itself (the `installIcon` copy, else the
    /// app bundle). sudo reruns it silently after a wrong password; a marker file per sudo PID (ignored after 2 minutes
    /// in case of PID reuse) lets it say so.
    static func scriptSource(appBundlePath: String?, iconCopyPath: String? = nil) -> String {
        let candidates = [appBundlePath, "/Applications/Hoppery.app"].compactMap { $0 }
        return """
        #!/usr/bin/osascript -l JavaScript
        // Hoppery askpass helper (generated; rewritten by Hoppery when it changes).
        // sudo -A runs this program and reads the password from its stdout. Exit status 1 = cancelled.
        ObjC.import('Foundation')
        ObjC.import('AppKit')
        ObjC.import('stdlib')
        ObjC.import('unistd')

        function existing(path) {
          return path && $.NSFileManager.defaultManager.fileExistsAtPath(path) ? path : null
        }

        function appBundlePath() {
          try {
            const url = $.NSWorkspace.sharedWorkspace.URLForApplicationWithBundleIdentifier(\(jsString(appBundleIdentifier)))
            if (url && !url.isNil()) {
              const found = existing(url.path.js)
              if (found) return found
            }
          } catch (e) {}
          const candidates = \(jsArray(candidates)).concat([$.NSHomeDirectory().js + '/Applications/Hoppery.app'])
          for (const candidate of candidates) {
            const found = existing(candidate)
            if (found) return found
          }
          return null
        }

        function iconPath(app) {
          if (!app) return null
          const names = []
          try {
            const bundle = $.NSBundle.bundleWithPath(app)
            const iconFile = bundle.objectForInfoDictionaryKey('CFBundleIconFile')
            if (iconFile && !iconFile.isNil()) names.push(iconFile.js)
          } catch (e) {}
          names.push('AppIcon')
          for (let name of names) {
            if (!name.endsWith('.icns')) name += '.icns'
            const found = existing(app + '/Contents/Resources/' + name)
            if (found) return found
          }
          return null
        }

        function run(argv) {
          const app = Application.currentApplication()
          app.includeStandardAdditions = true
          // The copy Hoppery keeps beside this script; the app bundle is only looked at without one.
          const icon = existing(\(jsString(iconCopyPath ?? ""))) || iconPath(appBundlePath())
          const fm = $.NSFileManager.defaultManager
          // One marker per sudo process (our parent, or the one hoppery-askpass names): it exists if this sudo
          // already got a password from us.
          const env = $.NSProcessInfo.processInfo.environment
          const named = env.objectForKey(\(jsString(sudoPIDVariable)))
          const sudoPID = named && !named.isNil() ? named.js : String($.getppid())
          const marker = $.NSTemporaryDirectory().js + 'Hoppery-askpass-' + sudoPID
          const custom = env.objectForKey(\(jsString(messageVariable)))
          let retry = false
          try {
            const attrs = fm.attributesOfItemAtPathError(marker, null)
            if (attrs && !attrs.isNil()) retry = -attrs.fileModificationDate.timeIntervalSinceNow < 120
          } catch (e) {}
          try { app.activate() } catch (e) {}
          try {
            const first = custom && !custom.isNil() ? custom.js : \(jsString(dialogMessage))
            const answer = app.displayDialog(retry ? \(jsString(retryMessage)) : first, {
              withTitle: \(jsString(dialogTitle)),
              defaultAnswer: '',
              hiddenAnswer: true,
              buttons: [\(jsString(cancelButton)), \(jsString(okButton))],
              defaultButton: \(jsString(okButton)),
              cancelButton: \(jsString(cancelButton)),
              withIcon: icon ? Path(icon) : 'caution'
            })
            // Touched after OK, so sudo's next call (same PID, after a wrong password) shows the retry message.
            try { $('').writeToFileAtomicallyEncodingError(marker, true, $.NSUTF8StringEncoding, null) } catch (e) {}
            return answer.textReturned
          } catch (e) {
            try { fm.removeItemAtPathError(marker, null) } catch (e2) {}
            $.exit(1)
          }
        }

        """
    }

    /// A JavaScript string literal (JSON string syntax is valid JavaScript).
    static func jsString(_ value: String) -> String {
        jsArray([value]).dropFirst().dropLast().description
    }

    static func jsArray(_ values: [String]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        guard let data = try? encoder.encode(values), let json = String(data: data, encoding: .utf8) else { return "[]" }
        return json
    }
}
