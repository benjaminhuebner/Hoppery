//
//  UpdateRow.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 10.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// One available update: icon, name, the version change with facts such as "Major update" and, in expert mode, the
/// command; under them two lines of release notes; at the trailing edge the Update pill.
struct UpdateRow: View {
    let update: PendingUpdate
    let app: CatalogApp
    let showsSource: Bool
    let showsSeparator: Bool

    @EnvironmentModel private var model
    @Environment(\.openURL) private var openURL
    @State private var fetched: FetchedNotes
    @State private var isTruncated = false
    @State private var showsNotes = false

    init(update: PendingUpdate, app: CatalogApp, showsSource: Bool, showsSeparator: Bool) {
        self.update = update
        self.app = app
        self.showsSource = showsSource
        self.showsSeparator = showsSeparator
        // A row scrolled back into view starts with the notes it already found, so the list doesn't shift.
        _fetched = State(initialValue: FetchedNotesMemo.shared[Self.notesKey(update)] ?? .idle)
    }

    /// Notes belong to one version of one app.
    private static func notesKey(_ update: PendingUpdate) -> String {
        "\(update.id)|\(update.availableVersion ?? "")"
    }

    var body: some View {
        let notes = fetched.notes
        let failure = lastFailure

        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: UpdateRowMetrics.iconSpacing) {
                NavigationLink(value: app.id) {
                    AppIconView(app: app, size: UpdateRowMetrics.iconSize)
                }
                // Not system buttons, here and below: see `RowLinkStyle`.
                .rowLinkStyle()
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 6) {
                    NavigationLink(value: app.id) {
                        titleBlock
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                    }
                    .rowLinkStyle()
                    .accessibilityElement(children: .combine)
                    .accessibilityHint(localized("Shows details"))
                    if let failure {
                        FailureLine(message: failureLine(.update, failure), lineLimit: 2)
                    }
                    notesArea(notes)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // The context menu turns "Manual" on and off.
                VStack(alignment: .trailing, spacing: 4) {
                    GetButton(app: app)
                    if isManual {
                        Text("Manual", bundle: #bundle)
                            .secondaryText()
                            .help(localized("Left out of automatic updates"))
                    }
                }
                .padding(.top, 4)
            }
            .padding(.vertical, UpdateRowMetrics.rowPadding)

            if showsSeparator {
                Divider()
                    .padding(.leading, UpdateRowMetrics.separatorInset)
            }
        }
        .task(id: update.id) { await loadNotes() }
        .contextMenu {
            AppContextMenu(app: app)
            if !(app.autoUpdates && !model.preferences.includeSelfUpdatingApps) {
                Divider()
                Toggle(localized("Update Automatically"), isOn: Binding(
                    get: { !isManual },
                    set: { on in withBrewAnimation(Theme.Motion.snappy) { model.preferences.setAutoUpdate(on, for: app.id) } }
                ))
            }
        }
    }

    /// Left out of automatic updates (while they're on).
    private var isManual: Bool {
        model.preferences.autoUpdateApps && model.preferences.autoUpdateExclusions.contains(app.id)
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(app.name)
                .rowTitle()
                .lineLimit(1)
            // Separate texts keep each fact's own tooltip.
            HStack(spacing: 0) {
                VersionChangeText(
                    installed: update.installedVersion ?? model.installedPackage(for: app.id)?.installedVersion,
                    available: update.availableVersion
                )
                if showsSource {
                    fact(model.sourceName(of: update.sourceID))
                }
                if update.isSelfUpdating {
                    fact(String(localized: "Updates itself", bundle: #bundle))
                        .help(localized("\(app.name) can also update itself. It’s listed here because “Include apps that update themselves” is on in Settings → Updates."))
                }
                // Held for a password: Homebrew updates while the helper can't answer `sudo`.
                if update.needsAdministrator && (update.requiresApproval || !model.helperAnswersSudo) {
                    fact(String(localized: "Asks for your password", bundle: #bundle))
                        .help(localized("\(app.name) asks for your password to update, so automatic updates skip it."))
                } else if update.requiresApproval {
                    fact(String(localized: "Major update", bundle: #bundle))
                        .help(localized("Automatic updates skip major updates. Click Update to install this one."))
                }
            }
            if model.preferences.expertMode, let command = model.commandPreview(.upgrade, for: app.id) {
                Text(verbatim: "$ \(command)")
                    .font(Theme.Typography.console)
                    .foregroundStyle(.brewTextSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
        }
    }

    /// A fact on the version line, after " · ".
    private func fact(_ text: String) -> some View {
        Text(verbatim: " · \(text)")
            .secondaryText()
            .lineLimit(1)
    }

    @ViewBuilder
    private func notesArea(_ notes: ReleaseNotes.Cleaned?) -> some View {
        if let notes, let link = ReleaseNotes.onlyLink(notes.full) {
            Button(localized("Release Notes")) { openURL(link) }
                .buttonStyle(.brewText)
                .help(link.absoluteString)
        } else if let notes {
            HStack(alignment: .lastTextBaseline, spacing: Theme.Spacing.m) {
                TruncationAwareText(text: notes.excerpt, lineLimit: 2, isTruncated: $isTruncated)
                if isTruncated {
                    Button(localized("More")) { showsNotes = true }
                        .buttonStyle(.brewText)
                        .accessibilityLabel(localized("Show all release notes"))
                        .popover(isPresented: $showsNotes, arrowEdge: .bottom) {
                            ReleaseNotesPopover(app: app, version: update.availableVersion, text: notes.full)
                        }
                }
            }
            .frame(maxWidth: Theme.textWidth, alignment: .leading)
            .transition(.opacity)
        }
    }

    /// Package managers rarely ship release notes; the app's GitHub release often has them, when its tag is the
    /// update's version.
    private func loadNotes() async {
        guard !fetched.isDone else { return }
        let start = ContinuousClock.now
        let enrichment = await model.enrichment(for: app.id)
        guard !Task.isCancelled else { return }
        let raw = enrichment.latestReleaseMatches(update.availableVersion) ? enrichment.latestReleaseNotes : nil
        let result = FetchedNotes.done(ReleaseNotes.cleaned(raw))
        FetchedNotesMemo.shared[Self.notesKey(update)] = result
        // Only notes that took a moment (the network) fade in; notes from disk are there with the row.
        withArrival(since: start) { fetched = result }
    }

    /// The error of the latest update attempt, if it failed and nothing newer ran.
    private var lastFailure: String? {
        guard model.activeOperation(for: app.id) == nil,
              let last = model.operations.last(where: { $0.appID == app.id }), last.kind == .update else { return nil }
        return last.failureMessage
    }
}
