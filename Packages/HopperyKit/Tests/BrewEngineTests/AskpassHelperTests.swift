//
//  AskpassHelperTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 18.10.26.
//

import BrewCore
@testable import BrewEngine
import Foundation
import Testing

@Suite("Askpass helper")
struct AskpassHelperTests {
    /// The script is compiled, never run: running it would show the password dialog.
    @Test("The script compiles and shows a native password dialog that exits 1 on cancel and says when to retry")
    func scriptContract() async throws {
        let script = AskpassHelper.scriptSource(appBundlePath: "/Applications/Brew \"Store\" 'Beta'.app",
                                                iconCopyPath: "/Library/Application Support/Hoppery/askpass-icon.icns")
        #expect(script.hasPrefix("#!/usr/bin/osascript -l JavaScript\n"))
        #expect(script.contains("hiddenAnswer: true"))
        #expect(script.contains("URLForApplicationWithBundleIdentifier(\"com.benjaminhuebner.Hoppery\")"))
        #expect(script.contains("$.exit(1)"))
        #expect(!script.contains("$.getenv"))  // sudo strips the environment
        #expect(script.contains(AskpassHelper.jsString(AskpassHelper.retryMessage)))

        // osacompile reads JavaScript without the #! line.
        let directory = try TemporaryDirectory()
        let source = directory.url.appending(path: "askpass.js")
        let body = script.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).last ?? ""
        try Data(body.utf8).write(to: source)
        let compiled = directory.url.appending(path: "askpass.scpt")
        let result = try await ProcessRunner.run(ShellCommand(
            executable: "/usr/bin/osacompile", arguments: ["-l", "JavaScript", "-o", compiled.path, source.path]))
        #expect(result.succeeded, "osacompile failed: \(result.stderr)")
        #expect(FileManager.default.fileExists(atPath: compiled.path))
    }

    /// With Hoppery in the Downloads folder, reading the icon from the app bundle made macOS ask for access to the
    /// Downloads folder in the middle of an install.
    @Test("The dialog takes the icon from the copy beside the script before it looks at the app bundle")
    func iconCopyComesFirst() {
        let copy = "/Users/x/Library/Application Support/Hoppery/askpass-icon.icns"
        let script = AskpassHelper.scriptSource(appBundlePath: "/Users/x/Downloads/Hoppery/Hoppery.app", iconCopyPath: copy)
        #expect(script.contains("const icon = existing(\"\(copy)\") || iconPath(appBundlePath())"))
        // Without a copy the bundle is looked at.
        #expect(AskpassHelper.scriptSource(appBundlePath: nil).contains("const icon = existing(\"\") || iconPath(appBundlePath())"))
    }

    @Test("Paths are embedded as safe JavaScript string literals")
    func escaping() {
        let script = AskpassHelper.scriptSource(appBundlePath: "/Users/x/Apps/Brew \"Store\" 'Beta'.app")
        #expect(script.contains(#"["/Users/x/Apps/Brew \"Store\" 'Beta'.app","/Applications/Hoppery.app"]"#))
        #expect(AskpassHelper.jsString("a\"b\\c") == #""a\"b\\c""#)
    }
}
