//
//  UninstallOwnershipTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 28.09.26.
//

import Foundation
import Testing
@testable import BrewCore

@Suite("Uninstall ownership")
struct UninstallOwnershipTests {
    /// As `LeftoverScanner` asks: the vendor's other names count for listing what an app left behind.
    let tonearm = UninstallOwnership(bundleIdentifier: "com.example.tonearm", appName: "Tonearm",
                                     listsUnverifiedVendor: true)

    @Test func names() {
        #expect(tonearm.ownsName("TonearmDriver.driver"))
        #expect(tonearm.ownsName("com.example.shared"))
        #expect(!tonearm.ownsName("com.examplecorp.app"))
        #expect(!tonearm.ownsName("Example Labs"))
        #expect(!tonearm.ownsName("A1B2C3D4E5.group.shared"))
    }

    /// An id names its vendor, except Apple's ids and shared code hosts; a malformed id names nothing.
    @Test(arguments: [
        ("com.example.tonearm", ["com.example.tonearm", "com.example"]),
        ("com.apple.Safari", ["com.apple.safari"]),
        ("com.github.tool", ["com.github.tool"]),
        ("io.github.someone.tool", ["io.github.someone.tool", "io.github.someone"]),
        ("com.example.app; rm -rf ~", []),
        ("com..app", []),
    ])
    func identifierTokens(_ bundleIdentifier: String, _ tokens: [String]) {
        let ownership = UninstallOwnership(bundleIdentifier: bundleIdentifier, appName: "Foo", listsUnverifiedVendor: true)
        #expect(ownership.identifierTokens == tokens)
    }

    /// The app name counts only as whole words: "Note" doesn't name Evernote's or OneNote's folders, "Line" not
    /// Outline's or Linear's.
    @Test func theAppNameMustBeAWholeWord() {
        let note = UninstallOwnership(bundleIdentifier: "com.notemaker.note", appName: "Note")
        #expect(!note.ownsName("Evernote"))
        #expect(!note.ownsName("OneNote"))
        #expect(!note.ownsName("Notebook"))
        #expect(note.ownsName("Note"))
        #expect(note.ownsName("Note Backups"))
        #expect(note.ownsName("NoteHelper.log"))

        let line = UninstallOwnership(bundleIdentifier: "com.linemaker.line", appName: "Line.app")
        #expect(!line.ownsName("Outline"))
        #expect(!line.ownsName("Linear"))
        #expect(!line.ownsPattern("*outline*"))
        #expect(line.ownsName("LINE"))
        #expect(line.ownsName("Line2"))

        let code = UninstallOwnership(bundleIdentifier: "com.microsoft.VSCode", appName: "Visual Studio Code")
        #expect(code.ownsName("Visual Studio Code"))
        #expect(code.ownsName("visual-studio-code"))
        #expect(code.ownsName("VisualStudioCodeHelper"))
        #expect(!code.ownsName("MyVisual Studio Code"))
        #expect(UninstallOwnership.containsWords("HTMLParser", token: "html"))
        #expect(!UninstallOwnership.containsWords("HTMLParser", token: "parser"))
    }

    /// Without `listsUnverifiedVendor`, an app called `com.google.helperx` names only its own id and its children,
    /// none of Google's other files.
    @Test func vendorNamesOnlyForListing() {
        let unverified = UninstallOwnership(bundleIdentifier: "com.google.helperx", appName: "Helper X")
        #expect(unverified.identifierTokens == ["com.google.helperx"])
        #expect(unverified.ownsName("com.google.helperx.daemon.plist"))
        #expect(!unverified.ownsName("com.google.Chrome"))
        #expect(!unverified.ownsPattern("com.google.Keystone*"))

        let listing = UninstallOwnership(bundleIdentifier: "com.google.helperx", appName: "Helper X",
                                         listsUnverifiedVendor: true)
        #expect(listing.ownsName("com.google.Chrome"))
        #expect(listing.ownsPattern("com.google.Keystone*"))
    }
}
