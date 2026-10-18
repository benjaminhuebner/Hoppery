//
//  AskpassHelperTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 18.10.26.
//

@testable import BrewEngine
import Testing

@Suite("Askpass helper")
struct AskpassHelperTests {
    @Test("Script shows a native password dialog and exits 1 on cancel")
    func scriptContents() {
        let script = AskpassHelper.scriptSource(appBundlePath: "/Applications/Hoppery.app")
        #expect(script.hasPrefix("#!/usr/bin/osascript -l JavaScript\n"))
        #expect(script.contains("hiddenAnswer: true"))
        #expect(script.contains("withTitle: \"Hoppery\""))
        #expect(script.contains("\"Hoppery needs your Mac password to continue.\""))
        #expect(script.contains("URLForApplicationWithBundleIdentifier(\"com.benjaminhuebner.Hoppery\")"))
        #expect(script.contains("$.exit(1)"))
        #expect(!script.contains("$.getenv"))  // sudo strips the environment
    }

    @Test("A wrong password shows a retry message instead of the same dialog")
    func retryMessage() {
        let script = AskpassHelper.scriptSource(appBundlePath: nil)
        #expect(script.contains("ObjC.import('unistd')"))
        #expect(script.contains("$.getppid()"))
        #expect(script.contains(AskpassHelper.jsString(AskpassHelper.retryMessage)))
        #expect(script.contains("timeIntervalSinceNow < 120"))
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
        #expect(AskpassHelper.iconURL.deletingLastPathComponent() == AskpassHelper.url.deletingLastPathComponent())
    }

    @Test("Paths are embedded as safe JavaScript string literals")
    func escaping() {
        let script = AskpassHelper.scriptSource(appBundlePath: "/Users/x/Apps/Brew \"Store\" 'Beta'.app")
        #expect(script.contains(#"["/Users/x/Apps/Brew \"Store\" 'Beta'.app","/Applications/Hoppery.app"]"#))
        #expect(AskpassHelper.jsString("a\"b\\c") == #""a\"b\\c""#)
    }
}
