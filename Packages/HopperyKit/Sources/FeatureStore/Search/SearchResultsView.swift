//
//  SearchResultsView.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 01.08.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// Search results for the window's search field, debounced and run off the main actor on a `SearchIndex`. With no
/// match at all, the page is only the system's no-results view with one way on; an empty scope offers "Search All".
public struct SearchResultsView: View {
    private let query: String
    private let clearSearch: (() -> Void)?

    @EnvironmentModel private var model
    @Environment(\.dismissSearch) private var dismissSearch
    @State private var scope: SearchScope = .all
    @State private var outcome: SearchOutcome?

    private static let resultLimit = 200
    private static let debounce: Duration = .milliseconds(150)

    /// - Parameters:
    ///   - query: the search field's text.
    ///   - clearSearch: empties the search field (Clear Search on the no-results page). Without it the page asks the
    ///     search field to end its search (`dismissSearch`), which works only while the field is in use.
    public init(query: String, clearSearch: (() -> Void)? = nil) {
        self.query = query
        self.clearSearch = clearSearch
    }

    public var body: some View {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let showsCommandLine = model.preferences.showCommandLineTools
        let request = SearchRequest(query: trimmed, scope: showsCommandLine ? scope : .all, stamp: CatalogStamp(model))
        // The heading names the query the shown results belong to, so title, count and list always agree while a
        // newer query is still being looked up (the field shows what's being typed).
        let shownQuery = outcome?.request.query ?? trimmed
        let state = state(trimmed: trimmed, current: request)
        let search = String(localized: "Search", bundle: #bundle, comment: "The search page’s title.")

        CatalogGate(title: search) {
            if case .nothingFound(let outcome) = state {
                SearchEmptyState(query: outcome.request.query, suggestion: outcome.suggestion,
                                 clear: clearSearch ?? { dismissSearch() })
                    .storePageChrome(search)
            } else {
                SearchPageLayout(
                    title: trimmed.isEmpty ? search : String(localized: "Results for “\(shownQuery)”", bundle: #bundle),
                    summary: outcome?.summary,
                    showsScope: showsCommandLine,
                    scope: $scope
                ) {
                    switch state {
                    case .idle:
                        EmptyStateView(String(localized: "Search Hoppery", bundle: #bundle),
                                       systemImage: "magnifyingglass",
                                       message: String(localized: "Find Mac apps by name, developer or what they do.",
                                                       bundle: #bundle))
                    case .loading(let text):
                        LoadingStateView(text, layout: .list(rows: 6))
                    case .nothingInScope:
                        let scopeName = scope.title
                        EmptyStateView(String(localized: "No Results", bundle: #bundle), systemImage: "magnifyingglass",
                                       message: String(localized: "Nothing in \(scopeName) matches.", bundle: #bundle,
                                                       comment: "The variable is “Casks” or “Formulae”.")) {
                            Button(localized("Search All")) { scope = .all }
                                .pillButton(.neutral)
                        }
                        // Centered in what's left of the window under the header.
                        .containerRelativeFrame(.vertical, alignment: .center) { length, _ in
                            max(length - 260, 240)
                        }
                    case .results(let outcome):
                        if !outcome.categories.isEmpty {
                            CategoryMatchChips(matches: outcome.categories)
                                .padding(.bottom, Theme.Spacing.itemGap)
                        }
                        if !outcome.apps.isEmpty {
                            SearchResultRows(apps: outcome.apps, namesFormulae: outcome.request.scope == .all)
                        }
                    case .nothingFound:
                        EmptyView()
                    }
                }
            }
        }
        .task(id: request) { await perform(request) }
    }

    /// What the page shows for the shown outcome and the current request.
    private func state(trimmed: String, current: SearchRequest) -> PageState {
        guard !trimmed.isEmpty else { return .idle }
        // Only before the first outcome, while the index is built.
        guard let outcome else { return .loading(String(localized: "Searching…", bundle: #bundle)) }
        guard outcome.apps.isEmpty && outcome.categories.isEmpty else { return .results(outcome) }
        // "No Results" would be premature while the catalog changed since the lookup (a new one is running), or
        // expert mode was just turned on and the formula index is still downloading.
        let includesFormulae = current.stamp.showsCommandLine && current.scope.includes(.formula)
        let formulaeJustShown = current.stamp.showsCommandLine && !outcome.request.stamp.showsCommandLine
        if includesFormulae && (model.isLoadingFormulae || formulaeJustShown) {
            return .loading(String(localized: "Loading formulae…", bundle: #bundle))
        }
        if outcome.request.stamp != current.stamp {
            return .loading(String(localized: "Searching…", bundle: #bundle))
        }
        return outcome.request.scope == .all ? .nothingFound(outcome) : .nothingInScope
    }

    private enum PageState {
        case idle
        case loading(String)
        case results(SearchOutcome)
        /// Nothing in the chosen scope (Casks or Formulae); everything might have something.
        case nothingInScope
        /// Nothing anywhere.
        case nothingFound(SearchOutcome)
    }

    private func perform(_ request: SearchRequest) async {
        guard !request.query.isEmpty else {
            outcome = nil
            return
        }
        // The first search runs at once; later ones wait until typing pauses.
        if outcome != nil {
            try? await Task.sleep(for: Self.debounce)
            guard !Task.isCancelled else { return }
        }
        let index = await SearchIndexCache.index(for: model)
        guard !Task.isCancelled else { return }
        let lookup = await index.lookup(request.query, scope: request.scope, limit: Self.resultLimit)
        guard !Task.isCancelled else { return }
        outcome = SearchOutcome(
            request: request, apps: lookup.apps, categories: lookup.categories, suggestion: lookup.suggestion,
            isTruncated: lookup.apps.count >= Self.resultLimit
        )
    }
}

/// The page around the results: the header ('Results for "x"' and the count), the scope control in the control row
/// under it in expert mode, then the content as direct children of the page's lazy stack.
private struct SearchPageLayout<Content: View>: View {
    let title: String
    let summary: String?
    let showsScope: Bool
    @Binding var scope: SearchScope
    @ViewBuilder let content: Content

    var body: some View {
        let search = String(localized: "Search", bundle: #bundle, comment: "The search page’s title.")
        if showsScope {
            StorePage(windowTitle: search, header: {
                PageHeader(title: title, subtitle: summary)
            }, controls: {
                ControlRow {
                    ChipTabs(String(localized: "Search in", bundle: #bundle), selection: $scope,
                             options: SearchScope.allCases) { $0.title }
                }
            }, content: {
                content
            })
        } else {
            StorePage(windowTitle: search, header: {
                PageHeader(title: title, subtitle: summary)
            }, content: {
                content
            })
        }
    }
}

// MARK: - Model

struct SearchRequest: Hashable {
    let query: String
    let scope: SearchScope
    let stamp: CatalogStamp
}

struct SearchOutcome: Equatable {
    let request: SearchRequest
    let apps: [CatalogApp]
    let categories: [CategoryMatch]
    let suggestion: CatalogApp?
    let isTruncated: Bool

    var summary: String? {
        guard !apps.isEmpty else { return nil }
        if isTruncated {
            return String(localized: "Top \(apps.count) results", bundle: #bundle, locale: Formatters.locale,
                          comment: "The count is the most results a search shows (200).")
        }
        return String(localized: "\(apps.count) results", bundle: #bundle, locale: Formatters.locale)
    }
}

/// A category of one side of the store, as offered by search.
nonisolated struct CategoryMatch: Identifiable, Hashable, Sendable {
    let category: AppCategory
    let kind: PackageKind

    var id: String { "\(kind.rawValue)/\(category.rawValue)" }

    /// Every non-empty category of each kind (the formulae's are empty outside expert mode, like the store).
    @MainActor
    static func all(in model: HopperyModel) -> [CategoryMatch] {
        PackageKind.allCases.flatMap { kind in
            model.categories(of: kind)
                .filter { model.appCount(in: $0, kind: kind) > 0 }
                .map { CategoryMatch(category: $0, kind: kind) }
        }
    }
}

// MARK: - Views

/// Matching categories as chips after a "Categories" label that marks them as links rather than a second filter row.
/// The formulae's categories say so: "Developer Tools (Formulae)".
private struct CategoryMatchChips: View {
    let matches: [CategoryMatch]

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text("Categories", bundle: #bundle)
                .secondaryText()
                .padding(.top, 4)
            ChipFlow {
                ForEach(matches) { match in
                    Chip(
                        match.kind == .formula
                            ? String(localized: "\(match.category.title) (Formulae)", bundle: #bundle,
                                     comment: "A category of command line packages, in expert mode.")
                            : match.category.title,
                        systemImage: match.category.symbolName,
                        route: .category(match.category, kind: match.kind),
                        controlSize: .regular
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SearchResultRows: View {
    let apps: [CatalogApp]
    /// In a list of both sides, what is used in Terminal says what it is before what it does.
    let namesFormulae: Bool

    var body: some View {
        // The rows are direct children of the page's lazy stack: this view is one, and so is `AppRows`.
        AppRows(apps, inPageStack: true, detail: { app in namesFormulae && app.isCommandLine ? commandLineLine(app) : nil })
    }

    /// "Formula · Command line JSON processor"; a cask without an app says "Command line".
    private func commandLineLine(_ app: CatalogApp) -> String {
        let what = app.kind == .formula
            ? String(localized: "Formula", bundle: #bundle, comment: "What a search result is, before what it does.")
            : String(localized: "Command line", bundle: #bundle,
                     comment: "What a search result is (a tool used in Terminal), before what it does.")
        guard let line = app.displaySubtitle, !line.isEmpty else { return what }
        return "\(what) · \(line)"
    }
}

/// Nothing matches anywhere: the system's no-results view, centered in the window, with one way on. A close match
/// ("Show “Firefox”"), else expert mode with its command line tools, else Clear Search.
private struct SearchEmptyState: View {
    let query: String
    let suggestion: CatalogApp?
    let clear: () -> Void

    @EnvironmentModel private var model

    var body: some View {
        let showsCommandLine = model.preferences.showCommandLineTools
        EmptyStateView(String(localized: "No Results for “\(query)”", bundle: #bundle), systemImage: "magnifyingglass",
                       message: message(showsCommandLine: showsCommandLine)) {
            if let suggestion {
                NavigationLink(value: suggestion.id) {
                    Text("Show “\(suggestion.name)”", bundle: #bundle)
                }
                .pillButton(.neutral)
            } else if !showsCommandLine {
                Button(localized("Turn On Expert Mode")) { model.setExpertMode(true) }
                    .pillButton(.neutral)
            } else {
                Button(localized("Clear Search"), action: clear)
                    .pillButton(.neutral)
            }
        }
    }

    private func message(showsCommandLine: Bool) -> String {
        if let suggestion {
            return String(localized: "Did you mean \(suggestion.name)?", bundle: #bundle)
        }
        if !showsCommandLine {
            return String(
                localized: "Check the spelling or try a shorter name. Command line tools are part of expert mode.",
                bundle: #bundle
            )
        }
        return String(localized: "Check the spelling or try a shorter name.", bundle: #bundle)
    }
}

#Preview("Search results") {
    NavigationStack {
        SearchResultsView(query: "term")
    }
    .frame(width: 1000, height: 640)
    .environment(HopperyModel.preview())
}

#Preview("Search in expert mode: scopes and categories") {
    NavigationStack {
        SearchResultsView(query: "dev")
    }
    .frame(width: 1000, height: 760)
    .environment(HopperyModel.preview(expertMode: true))
}

#Preview("No results") {
    NavigationStack {
        SearchResultsView(query: "firefoz")
    }
    .frame(width: 900, height: 520)
    .environment(HopperyModel.preview())
}

#Preview("Search results, dark") {
    NavigationStack {
        SearchResultsView(query: "o")
    }
    .frame(width: 1100, height: 760)
    .environment(HopperyModel.preview())
    .preferredColorScheme(.dark)
}
