//
//  LocalizedReadmeTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 05.12.26.
//

@testable import BrewCatalog
import BrewCore
import Foundation
import Synchronization
import Testing

struct LocalizedReadmeTests {
    private typealias L = LocalizedReadme
    private let german = Locale.Language(identifier: "de")

    @Test func readsLanguageTagsTheWayRepositoriesWriteThem() {
        #expect(L.languageTag("de") == "de")
        #expect(L.languageTag("DE") == "de")
        #expect(L.languageTag("de_DE") == "de-DE")
        #expect(L.languageTag("de-de") == "de-DE")
        #expect(L.languageTag("zh-hans") == "zh-Hans")
        #expect(L.languageTag("cn") == "zh-Hans")
        #expect(L.languageTag("tw") == "zh-Hant")
        #expect(L.languageTag("kr") == "ko")
        #expect(L.languageTag("ptbr") == "pt-BR")
        #expect(L.languageTag("GERMAN") == "de")
        #expect(L.languageTag("enUS") == "en-US")
        #expect(L.languageTag("dev") == nil)
        #expect(L.languageTag("docker") == nil)
        #expect(L.languageTag("old") == nil)
    }

    @Test func findsTranslationsByFileName() {
        #expect(L.language(ofFileName: "README.de.md") == "de")
        #expect(L.language(ofFileName: "README_DE.md") == "de")
        #expect(L.language(ofFileName: "README-de-DE.md") == "de-DE")
        #expect(L.language(ofFileName: "readme.de_DE.markdown") == "de-DE")
        #expect(L.language(ofFileName: "README_GERMAN.md") == "de")
        #expect(L.language(ofFileName: "LIESMICH.md") == "de")
        #expect(L.language(ofFileName: "README.md") == nil)
        #expect(L.language(ofFileName: "README.dev.md") == nil)
        #expect(L.language(ofFileName: "README.docker.md") == nil)
        #expect(L.language(ofFileName: "README.de.rst") == nil)
    }

    @Test func looksOnlyWhereTranslationsAreKept() {
        let tree: [(path: String, size: Int?)] = [
            ("README.md", 10000), ("README.de.md", 9800), ("README.dev.md", 4000), ("docs/README_DE.md", 9000),
            ("Resources/README-de.md", 9000), ("i18n/de/README.md", 9500), ("docs/de/README.md", 3000),
            ("docs/installation_de/README.de.md", 2000), ("translations/README.fr.md", 9000),
            ("docs/i18n/README-de.md", 9000), ("src/README.de.md", 9000),
        ]
        let paths = L.candidates(in: tree, mainPath: "README.md").map(\.path).sorted()
        #expect(paths == ["README.de.md", "docs/README_DE.md", "docs/i18n/README-de.md", "i18n/de/README.md",
                          "translations/README.fr.md"])
    }

    @Test func followsLanguageSwitcherLinks() {
        let readme = """
        <p align="center"><a href="README.md">English</a> | <a href="./docs/README-DE.md#readme">Deutsch</a> | \
        <a href="README.zh-CN.md">简体中文</a></p>

        [🇩🇪 Deutsch](Markdown/LocalizedDocuments/de/Readme.md) · \
        [![Deutsch](https://img.shields.io/badge/lang-de-red.svg)](README_GERMAN.md)

        Read this in [German][de].

        [de]: README.de.md
        [Changelog](CHANGELOG.md) [abs](https://github.com/Owner/Repo/blob/main/i18n/README.de-AT.md) \
        [other](https://github.com/other/repo/blob/main/README.de.md)
        """
        let links = L.linkedCandidates(in: readme, mainPath: "README.md", owner: "owner", name: "repo")
        let languages = Dictionary(links.map { ($0.path, $0.language) }, uniquingKeysWith: { first, _ in first })
        #expect(languages == [
            "docs/README-DE.md": "de", "README.zh-CN.md": "zh-Hans", "Markdown/LocalizedDocuments/de/Readme.md": "de",
            "README_GERMAN.md": "de", "README.de.md": "de", "i18n/README.de-AT.md": "de-AT",
        ])
        #expect(L.language(ofLabel: "🇩🇪") == "de")
        #expect(L.language(ofLabel: ":de: Deutsch") == "de")
        #expect(L.language(ofLabel: "<img alt=\"German\" src=\"x\">") == "de")
        #expect(L.language(ofLabel: "Docs") == nil)
    }

    @Test func choosesAWholeTranslationInTheRightScript() {
        let tree: [(path: String, size: Int?)] = [("README.md", 10000), ("README.de.md", 9800), ("docs/README_DE.md", 9000)]
        let sizes = Dictionary(uniqueKeysWithValues: tree.map { ($0.path, $0.size!) })
        let found = L.candidates(in: tree, mainPath: "README.md")
        #expect(L.choose(found, target: german, region: Locale.Region("DE"), mainSize: 10000, sizes: sizes)?.path
            == "README.de.md")
        // A partial translation is no description.
        #expect(L.choose(found, target: german, region: nil, mainSize: 25000, sizes: sizes) == nil)
        let chinese = [
            L.Candidate(path: "README.zh-TW.md", language: "zh-TW", isLinked: true),
            L.Candidate(path: "README.zh-CN.md", language: "zh-CN", isLinked: true),
        ]
        #expect(L.choose(chinese, target: Locale.Language(identifier: "zh-Hans"), region: nil, mainSize: nil,
                         sizes: nil)?.path == "README.zh-CN.md")
    }

    @Test func dropsWhatATranslationSaysAboutItself() {
        let readme = """
        <p align="center"><a href="README.md">English</a> | <a href="README.de.md">Deutsch</a></p>

        > **Hinweis:** Diese Übersetzung wurde maschinell erstellt und kann veraltet sein.

        <!-- CO-OP TRANSLATOR DISCLAIMER START -->
        **Haftungsausschluss**: Dieses Dokument wurde übersetzt.
        <!-- CO-OP TRANSLATOR DISCLAIMER END -->

        # Rectangle

        > Fenster schnell anordnen.

        Rectangle verschiebt Fenster.
        """
        let stripped = L.strippingTranslationNotes(readme)
        #expect(!stripped.contains("maschinell"))
        #expect(!stripped.contains("Haftungsausschluss"))
        #expect(!stripped.contains("English"))
        #expect(stripped.contains("> Fenster schnell anordnen."))
        #expect(stripped.contains("Rectangle verschiebt Fenster."))
        #expect(L.strippingTranslationNotes(readme.replacingOccurrences(of: "\n", with: "\r\n")) == stripped,
                "Windows line endings")
    }

    @Test func readsFrenchTranslationsAndTheirNotes() {
        #expect(L.language(ofFileName: "LISEZMOI.md") == "fr")
        #expect(L.language(ofFileName: "README.fr-FR.md") == "fr-FR")
        #expect(L.language(ofFileName: "README_FRENCH.md") == "fr")
        #expect(L.language(ofLabel: "🇫🇷 Français") == "fr")
        let readme = """
        [English](README.md) | [Français](README.fr.md) | [Deutsch](README.de.md)

        > **Remarque :** cette traduction a été générée automatiquement et peut ne pas être à jour.

        [🌍 Aidez à traduire](https://example.com/translate)

        Rectangle déplace et redimensionne les fenêtres.
        """
        let stripped = L.strippingTranslationNotes(readme)
        #expect(!stripped.contains("Français"))
        #expect(!stripped.contains("automatiquement"))
        #expect(!stripped.contains("traduire"))
        #expect(stripped.contains("Rectangle déplace et redimensionne les fenêtres."))
        let text = "Rectangle est une app pour organiser les fenêtres. Vous pouvez les déplacer et les "
            + "redimensionner avec des raccourcis clavier ou en les faisant glisser vers les bords de l’écran."
        #expect(L.isLanguage(text, Locale.Language(identifier: "fr")))
        #expect(!L.isLanguage(text, german))
    }

    @Test func dropsALanguageListWithOneLanguagePerLine() {
        // As Mac Mouse Fix writes it, with the flag's invisible tag characters after the summary tag.
        let readme = """
        <details>
        <summary>\u{E0067}\u{E007F}🇬🇧 English</summary>

          **🇬🇧 English**\\
          [🇩🇪 Deutsch](Markdown/LocalizedDocuments/de/Readme.md)\\
          [🇳🇴 Norsk bokmål](Markdown/LocalizedDocuments/nb/Readme.md)\\
          [🌎 Help translate!](https://example.com/translate)
        </details>

        Mac Mouse Fix makes your mouse better than a trackpad.
        """
        let stripped = L.strippingTranslationNotes(readme)
        #expect(!stripped.contains("English"))
        #expect(!stripped.contains("Deutsch"))
        #expect(!stripped.contains("translate"))
        #expect(stripped.contains("Mac Mouse Fix makes your mouse better"))
    }

    @Test func recognizesTheLanguageOfTheProse() {
        let text = "Rectangle ist ein Programm zum Verwalten von Fenstern. Du kannst Fenster mit Tastenkürzeln "
            + "verschieben und ihre Größe ändern oder sie an die Ränder des Bildschirms ziehen."
        #expect(L.isLanguage(text, german))
        // A list of language names at the top doesn't outweigh the sentences below it.
        let list = ["English", "Deutsch", "Español", "Italiano", "Norsk bokmål", "Português (Brasil)", "Türkçe"]
            .map { "[\($0)](README.md)" }.joined(separator: "\n")
        #expect(L.isLanguage(list + "\n\n" + text + "\n" + text, german))
        #expect(!L.isLanguage("Rectangle is a window manager. It moves and resizes windows with keyboard shortcuts "
            + "or when you drag them to the edges of the screen.", german))
    }

    // MARK: Fetching

    private static let english = String(repeating: """
    Clipper is a clipboard manager for the Mac. It remembers everything you copy, text, images and files, \
    and lets you paste any of it again from a small window that opens with a keyboard shortcut.

    """, count: 6)
    private static let deutsch = String(repeating: """
    Clipper ist ein Verlauf für die Zwischenablage auf dem Mac. Die App merkt sich alles, was du kopierst, \
    Text, Bilder und Dateien, und setzt es aus einem kleinen Fenster wieder ein, das ein Kurzbefehl öffnet.

    """, count: 6)
    private let repository = GitHubRepository(owner: "acme", name: "clipper")
    private let base = URL(string: "https://raw.githubusercontent.com/acme/clipper/HEAD/README.md")!

    private func find(main: String, target: String, routes: @escaping @Sendable (URL) -> StubURLProtocol.Response?)
        async -> (LocalizedReadme.Outcome, [String]) {
        let requests = Mutex<[String]>([])
        let session = StubURLProtocol.session { request in
            guard let url = request.url else { return nil }
            requests.withLock { $0.append(url.host() == "api.github.com" ? "api" : url.lastPathComponent) }
            return routes(url) ?? .notFound
        }
        let outcome = await LocalizedReadme.find(
            for: repository, main: (main, base), target: Locale.Language(identifier: target), region: nil,
            github: GitHubClient(session: session), session: session)
        return (outcome, requests.withLock { $0 })
    }

    @Test func takesALinkedTranslationWithoutAnAPIRequest() async {
        let main = "[Deutsch](README.de.md)\n\n" + Self.english
        let (outcome, requests) = await find(main: main, target: "de") { url in
            url.lastPathComponent == "README.de.md" ? StubURLProtocol.Response(body: Data(Self.deutsch.utf8)) : nil
        }
        guard case .found(let text, let base) = outcome else { Issue.record("no translation: \(outcome)"); return }
        #expect(text.contains("Zwischenablage"))
        #expect(base.lastPathComponent == "README.de.md")
        #expect(requests == ["README.de.md"])
    }

    @Test func findsAnUnlinkedTranslationInTheFileList() async {
        let tree = """
        {"tree": [{"path": "README.md", "type": "blob", "size": \(Self.english.utf8.count)},
                  {"path": "docs/README_DE.md", "type": "blob", "size": \(Self.deutsch.utf8.count)},
                  {"path": "README.dev.md", "type": "blob", "size": 9000}]}
        """
        let (outcome, requests) = await find(main: Self.english, target: "de") { url in
            if url.host() == "api.github.com" { return .json(tree) }
            return url.lastPathComponent == "README_DE.md" ? StubURLProtocol.Response(body: Data(Self.deutsch.utf8)) : nil
        }
        guard case .found(_, let base) = outcome else { Issue.record("no translation: \(outcome)"); return }
        #expect(base.path().hasSuffix("/docs/README_DE.md"))
        #expect(requests == ["api", "README_DE.md"])
    }

    @Test func keepsTheMainReadmeWhenItIsInTheShownLanguage() async {
        let (outcome, requests) = await find(main: "[Deutsch](README.de.md)\n\n" + Self.english, target: "en") { _ in nil }
        #expect(outcome == .none)
        #expect(requests.isEmpty)
    }

    @Test func refusesAStubOrAMislabelledFile() async {
        let stub = "[Deutsch](README.de.md)\n\n" + Self.english
        let (short, _) = await find(main: stub, target: "de") { url in
            url.lastPathComponent == "README.de.md" ? StubURLProtocol.Response(body: Data("# Clipper\n\nBald.".utf8)) : nil
        }
        let (english, _) = await find(main: stub, target: "de") { url in
            url.lastPathComponent == "README.de.md" ? StubURLProtocol.Response(body: Data(Self.english.utf8)) : nil
        }
        // Both fall back to the file list, which isn't there either.
        #expect(short == .none)
        #expect(english == .none)
    }

    @Test func triesAgainLaterWhenGitHubIsUnreachable() async {
        let (outcome, _) = await find(main: Self.english, target: "de") { url in
            url.host() == "api.github.com" ? StubURLProtocol.Response(status: 503) : nil
        }
        #expect(outcome == .unavailable)
    }
}
