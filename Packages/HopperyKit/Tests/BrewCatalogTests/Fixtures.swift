//
//  Fixtures.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 15.07.26.
//

@testable import BrewCatalog
import BrewCore
import Foundation

/// Trimmed real entries from https://formulae.brew.sh/api/cask.json. `thorium-fixture` is the real
/// `alex313031-thorium` entry with `disabled` set to false so its renamed app target can be checked.
enum Fixtures {
    static let casksJSON = #"""
    [
      {"token":"firefox","full_token":"firefox","old_tokens":[],"tap":"homebrew/cask","name":["Mozilla Firefox"],
       "desc":"Web browser","homepage":"https://www.mozilla.org/firefox/",
       "url":"https://download-installer.cdn.mozilla.net/pub/firefox/releases/160.0/mac/en-US/Firefox%20160.0.dmg",
       "url_specs":{},"version":"160.0","installed":null,"outdated":false,
       "sha256":"b270ccc60eb899bd0277bd078d7bd8690f5c4fc3e44b4fa9ee78ed2a3e89f0ca",
       "artifacts":[
         {"uninstall":[{"quit":"org.mozilla.firefox"}]},
         {"app":["Firefox.app"],"target":"/Applications/Firefox.app"},
         {"command_wrapper":["firefox",{"executable":"$APPDIR/Firefox.app/Contents/MacOS/firefox"}],"target":"$HOMEBREW_PREFIX/bin/firefox"},
         {"zap":[{"trash":["/Library/Logs/DiagnosticReports/firefox_*",
                           "~/Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments/org.mozilla.firefox.sfl*",
                           "~/Library/Application Support/Firefox",
                           "~/Library/Caches/org.mozilla.crashreporter",
                           "~/Library/Caches/org.mozilla.firefox",
                           "~/Library/Preferences/org.mozilla.crashreporter.plist",
                           "~/Library/Preferences/org.mozilla.firefox.plist",
                           "~/Library/Saved Application State/org.mozilla.firefox.savedState",
                           "~/Library/WebKit/org.mozilla.firefox"],
                  "rmdir":["~/Library/Application Support/Mozilla","~/Library/Caches/Mozilla"]}]}],
       "caveats":null,"depends_on":{"macos":{}},"conflicts_with":{"cask":["firefox@beta","firefox@esr"]},
       "auto_updates":true,"deprecated":false,"disabled":false,"languages":["af","ar"],"variations":{}},
      {"token":"rectangle","old_tokens":[],"tap":"homebrew/cask","name":["Rectangle"],
       "desc":"Move and resize windows using keyboard shortcuts or snap areas.","homepage":"https://rectangleapp.com/",
       "url":"https://github.com/rxhanson/Rectangle/releases/download/v0.92/Rectangle0.92.dmg","version":"0.92",
       "artifacts":[
         {"uninstall":[{"quit":"com.knollsoft.Rectangle","login_item":"Rectangle"}]},
         {"app":["Rectangle.app"],"target":"/Applications/Rectangle.app"},
         {"zap":[{"trash":["~/Library/Application Scripts/com.knollsoft.RectangleLauncher",
                           "~/Library/Application Support/Rectangle",
                           "~/Library/Caches/com.knollsoft.Rectangle",
                           "~/Library/Containers/com.knollsoft.RectangleLauncher",
                           "~/Library/HTTPStorages/com.knollsoft.Rectangle",
                           "~/Library/Preferences/com.knollsoft.Rectangle.plist",
                           "~/Library/WebKit/com.knollsoft.Rectangle"]}]}],
       "caveats":null,"depends_on":{"macos":{">=":["14"]}},"conflicts_with":null,
       "auto_updates":true,"deprecated":false,"disabled":false},
      {"token":"thorium-fixture","old_tokens":["thorium-old"],"tap":"homebrew/cask","name":["Thorium"],
       "desc":"Chromium-based web browser","homepage":"https://thorium.rocks/",
       "url":"https://github.com/Alex313031/Thorium-MacOS/releases/download/M138.0.7204.303/Thorium_MacOS_ARM64.dmg",
       "version":"M138.0.7204.303",
       "artifacts":[
         {"app":["Thorium.app",{"target":"Thorium Browser.app"}],"target":"/Applications/Thorium Browser.app"},
         {"zap":[{"trash":["~/Library/Preferences/org.chromium.Thorium.plist",
                           "~/Library/Saved Application State/org.chromium.Thorium.savedState"]}]}],
       "caveats":null,"depends_on":{"macos":{"==":["13","11","12"]}},"conflicts_with":null,
       "auto_updates":null,"deprecated":true,"disabled":false},
      {"token":"codex","old_tokens":[],"tap":"homebrew/cask","name":["Codex"],
       "desc":"OpenAI's coding agent that runs in your terminal","homepage":"https://github.com/openai/codex",
       "url":"https://github.com/openai/codex/releases/download/rust-v0.169.0/codex-package-aarch64-apple-darwin.tar.gz",
       "version":"0.169.0",
       "artifacts":[
         {"binary":["bin/codex"],"target":"$HOMEBREW_PREFIX/bin/codex"},
         {"generate_completions_from_executable":["bin/codex","completion",{"base_name":null,"shells":["bash","zsh"]}]},
         {"zap":[{"rmdir":"~/.codex"}]}],
       "caveats":"Run `codex login` first.","depends_on":{},"conflicts_with":null,
       "auto_updates":null,"deprecated":false,"disabled":false},
      {"token":"zoom","old_tokens":[],"tap":"homebrew/cask","name":["Zoom"],"desc":"Video communication and virtual meeting platform",
       "homepage":"https://www.zoom.us/","url":"https://cdn.zoom.us/prod/6.6.0/arm64/zoomusInstallerFull.pkg","version":"6.6.0",
       "artifacts":[
         {"uninstall":[{"launchctl":["us.zoom.updater"],"signal":["KILL","us.zoom.xos"],"pkgutil":"us.zoom.pkg.videomeeting",
                        "delete":["/Applications/zoom.us.app"]}]},
         {"pkg":["zoomusInstallerFull.pkg"]},
         {"postflight_steps":[{"steps":[{"name":"/Applications/zoom.us.app","attempts":3,"type":"terminate_process"}]}]},
         {"zap":[{"delete":"/Library/Logs/zoomusinstall.log",
                  "trash":["~/Library/Caches/us.zoom.xos","~/Library/Preferences/us.zoom.xos.plist","~/.zoomus"]}]}],
       "caveats":null,"depends_on":{"macos":{">=":["12"]}},"conflicts_with":null,
       "auto_updates":true,"deprecated":false,"disabled":false},
      {"token":"font-fira-code","old_tokens":[],"tap":"homebrew/cask","name":["Fira Code"],"desc":null,
       "homepage":"https://github.com/tonsky/FiraCode","url":"https://github.com/tonsky/FiraCode/releases/download/6.2/Fira_Code_v6.2.zip",
       "version":"6.2","artifacts":[{"font":["ttf/FiraCode-Bold.ttf"]}],"caveats":null,"depends_on":{},
       "conflicts_with":null,"auto_updates":null,"deprecated":false,"disabled":false},
      {"token":"alex313031-thorium","old_tokens":[],"tap":"homebrew/cask","name":["Thorium"],"desc":"Chromium-based web browser",
       "homepage":"https://thorium.rocks/","version":"M138","artifacts":[{"app":["Thorium.app"]}],
       "caveats":null,"depends_on":{"macos":{}},"conflicts_with":null,"auto_updates":null,"deprecated":false,"disabled":true},
      {"name":["Broken entry without a token"]}
    ]
    """#

    static let formulaeJSON = #"""
    [
      {"name":"jq","full_name":"jq","tap":"homebrew/core","oldnames":[],"aliases":[],
       "desc":"Lightweight and flexible command-line JSON processor","license":"MIT","homepage":"https://jqlang.github.io/jq/",
       "versions":{"stable":"1.8.2","head":"HEAD","bottle":true},
       "urls":{"stable":{"url":"https://github.com/jqlang/jq/releases/download/jq-1.8.2/jq-1.8.2.tar.gz","checksum":"71b8"}},
       "dependencies":["oniguruma"],"requirements":[],"conflicts_with":[],"caveats":null,
       "deprecated":false,"disabled":false},
      {"name":"python@3.14","tap":"homebrew/core","oldnames":["python@3.14-old"],"aliases":["python3"],
       "desc":"Interpreted, interactive, object-oriented programming language","license":"Python-2.0",
       "homepage":"https://www.python.org/","versions":{"stable":"3.14.1"},"dependencies":["mpdecimal","openssl@3"],
       "requirements":[{"name":"macos","cask":null,"download":null,"version":null,"contexts":["build"]},
                       {"name":"macos","version":"13","contexts":[]}],
       "caveats":"Python is installed as python3.","deprecated":false,"disabled":false},
      {"name":"gone","tap":"homebrew/core","desc":"Disabled formula","versions":{"stable":"1.0"},"dependencies":[],
       "deprecated":true,"disabled":true}
    ]
    """#

    static func analyticsJSON(kind: String = "cask", rows: [(String, String)]) -> Data {
        let items = rows.enumerated().map { index, row in
            #"{"number":\#(index + 1),"\#(kind)":"\#(row.0)","count":"\#(row.1)","percent":"1.00"}"#
        }
        return Data(#"{"category":"x","total_items":\#(rows.count),"items":[\#(items.joined(separator: ","))]}"#.utf8)
    }

    // MARK: Builders for merge tests

    static func cask(_ token: String, name: String? = nil, desc: String? = "Test app",
                     kinds: [String] = ["app", "zap"], disabled: Bool = false, deprecated: Bool = false,
                     quit: [String] = [], version: String = "1.0", skipsChecksum: Bool = false) -> HomebrewPackage {
        HomebrewPackage(token: token, kind: .cask, names: [name ?? token.capitalized], desc: desc,
                        homepage: URL(string: "https://example.com/\(token)"), version: version,
                        isDeprecated: deprecated, isDisabled: disabled,
                        appArtifacts: kinds.contains("app") ? ["\(name ?? token.capitalized).app"] : [],
                        bundleIdentifiers: quit, hasZap: kinds.contains("zap"), artifactKinds: kinds,
                        skipsChecksum: skipsChecksum, zapPaths: ["~/Library/Caches/\(token)"], quitBundleIdentifiers: quit)
    }

    static func formula(_ token: String) -> HomebrewPackage {
        HomebrewPackage(token: token, kind: .formula, names: [token], desc: "Command line tool", version: "1.0",
                        license: "MIT")
    }

    /// zerobrew turned on (a new install starts with it off): the merge with both package managers at work.
    static let zerobrewOn: PackageSource = {
        var source = PackageSource.zerobrew
        source.isEnabled = true
        return source
    }()

    /// The default order, with zerobrew on.
    static let bothOn: [PackageSource] = [zerobrewOn, .homebrew]

    static func input(sources: [PackageSource] = Fixtures.bothOn,
                      capabilities: [SourceKind: Set<PackageKind>] = [.homebrew: [.cask, .formula], .zerobrew: [.formula, .cask]],
                      cli: Bool = true) -> CatalogBuildInput {
        CatalogBuildInput(sources: sources, managerCapabilities: capabilities,
                          includeCommandLineTools: cli, apiBaseURL: URL(string: "https://api.example.com")!)
    }
}
