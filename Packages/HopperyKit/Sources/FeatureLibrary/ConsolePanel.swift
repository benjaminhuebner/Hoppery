//
//  ConsolePanel.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 07.11.26.
//

import AppKit
import BrewCore
import BrewDesign
import SwiftUI

/// Expert mode's console at the bottom of the main window: folded, a bar with the running or last command; unfolded,
/// every command Hoppery starts (`CommandJournal`) with its output and exit status, and a prompt for `brew` and `zb`
/// commands. The top edge resizes it.
public struct ConsolePanel: View {
    @Binding private var isExpanded: Bool
    @Binding private var height: Double

    @State private var journal = CommandJournal.shared
    @State private var dragStartHeight: Double?
    @State private var didCopy = false

    public static let defaultHeight: Double = 220
    private static let heightRange: ClosedRange<Double> = 120...560
    private static let barHeight: CGFloat = 28

    private static func clamped(_ height: Double) -> Double {
        min(max(height, heightRange.lowerBound), heightRange.upperBound)
    }

    /// How much of the window's bottom the console covers (pages keep that much free).
    public static func coveredHeight(isExpanded: Bool, height: Double) -> Double {
        isExpanded ? clamped(height) : Double(barHeight) + 1
    }

    /// - Parameters:
    ///   - isExpanded: unfolded, or folded to its bar.
    ///   - height: the unfolded panel's height including its bar.
    public init(isExpanded: Binding<Bool>, height: Binding<Double>) {
        _isExpanded = isExpanded
        _height = height
    }

    public var body: some View {
        VStack(spacing: 0) {
            Divider()
            bar
            if isExpanded {
                Divider()
                ConsoleTextView(entries: journal.entries)
                    .overlay {
                        if journal.entries.isEmpty {
                            Text("Commands appear here as Hoppery runs them. Type a brew or zb command below.",
                                 bundle: #bundle)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                    }
                Divider()
                ConsolePrompt()
            }
        }
        .frame(height: Self.coveredHeight(isExpanded: isExpanded, height: height))
        .background(.brewCanvas)
        .overlay(alignment: .top) {
            if isExpanded { resizeHandle }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(localized("Console"))
    }

    // MARK: Bar

    private var bar: some View {
        HStack(spacing: 8) {
            // The whole leading part folds and unfolds, like a disclosure row.
            Button {
                isExpanded.toggle()
            } label: {
                HStack(spacing: 8) {
                    DisclosureChevron(isExpanded: isExpanded)
                        .foregroundStyle(.secondary)
                    Text("Console", bundle: #bundle)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    if let command = journal.running.last {
                        ProgressView()
                            .controlSize(.mini)
                            .accessibilityHidden(true)
                        commandText(command)
                    } else if !isExpanded, let last = lastCommand {
                        if last.failed {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(.brewWarning)
                                .accessibilityLabel(localized("Failed"))
                        }
                        commandText(last.line)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(isExpanded ? localized("Hide the console (⇧⌘Y)") : localized("Show the commands Hoppery runs (⇧⌘Y)"))
            .accessibilityLabel(isExpanded ? localized("Hide Console") : localized("Show Console"))

            if isExpanded {
                Group {
                    Button(action: copyAll) {
                        Label(didCopy ? localized("Copied") : localized("Copy All"),
                              systemImage: didCopy ? "checkmark" : "doc.on.doc")
                    }
                    .help(localized("Copy everything in the console"))
                    Button {
                        journal.clear()
                    } label: {
                        Label(localized("Clear"), systemImage: "trash")
                    }
                    .help(localized("Clear the console"))
                }
                .disabled(journal.entries.isEmpty)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: Self.barHeight)
    }

    private func commandText(_ line: String) -> some View {
        Text(verbatim: Self.shortCommand(line))
            .font(Theme.Typography.console)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
    }

    private var lastCommand: (line: String, failed: Bool)? {
        let entries = journal.entries
        guard let index = entries.lastIndex(where: { $0.kind == .command }) else { return nil }
        let line = entries[index].text
        return (line, Self.didFail(Self.status(ofCommandAt: index, in: entries)))
    }

    /// "brew info --cask" for "/opt/homebrew/bin/brew info --cask", also when the journal quoted a path with spaces.
    private static func shortCommand(_ line: String) -> String {
        let executable: Substring
        let arguments: Substring
        if line.hasPrefix("'"), let close = line.dropFirst().firstIndex(of: "'") {
            executable = line[line.index(after: line.startIndex)..<close]
            arguments = line[line.index(after: close)...]
        } else if let space = line.firstIndex(of: " ") {
            executable = line[..<space]
            arguments = line[space...]
        } else {
            executable = line[...]
            arguments = ""
        }
        return (String(executable) as NSString).lastPathComponent + arguments
    }

    /// The status `CommandJournal` wrote for the command at `index`: the one that names it ("brew info: exit 1 ·
    /// 0.4 s") when other lines came in between, else the unnamed one right after it; nil while it still runs.
    private static func status(ofCommandAt index: Int, in entries: [ConsoleEntry]) -> String? {
        let next = entries.index(after: index)
        guard next < entries.endIndex else { return nil }
        let prefix = CommandJournal.shortName(entries[index].text) + ": "
        if let named = entries[next...].first(where: { $0.kind == .status && $0.text.hasPrefix(prefix) }) {
            return String(named.text.dropFirst(prefix.count))
        }
        guard entries[next].kind == .status else { return nil }
        // Another command's status names it; only an unnamed one belongs to the command right before it.
        let others = entries[max(entries.startIndex, index - 200)..<index]
            .filter { $0.kind == .command }
            .map { CommandJournal.shortName($0.text) + ": " }
        return others.contains { entries[next].text.hasPrefix($0) } ? nil : entries[next].text
    }

    /// A status says the command failed unless it exited with 0, was stopped, or was only played in safe mode.
    private static func didFail(_ status: String?) -> Bool {
        guard let status else { return false }
        let fine = ["exit 0 ", "cancelled", "simulated in safe mode"]
        return !(status == "exit 0" || fine.contains { status.hasPrefix($0) })
    }

    /// An 8 pt strip over the top divider, like a split view's.
    private var resizeHandle: some View {
        Color.clear
            .frame(height: 8)
            .contentShape(.rect)
            .offset(y: -4)
            .pointerStyle(.rowResize)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let start = dragStartHeight ?? height
                        dragStartHeight = start
                        height = Self.clamped(start - value.translation.height)
                    }
                    .onEnded { _ in dragStartHeight = nil }
            )
            .accessibilityHidden(true)
    }

    private func copyAll() {
        Clipboard.copy(journal.transcript)
        didCopy = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            didCopy = false
        }
    }
}

// MARK: - Prompt

/// A field for a `brew` or `zb` command (`HopperyModel.runConsoleCommand`); ↑ and ↓ page through the last 50,
/// which are kept between launches.
private struct ConsolePrompt: View {
    @EnvironmentModel private var model
    @State private var text = ""
    @State private var history: [String] = ConsolePrompt.loadHistory()
    /// The history entry shown while paging with ↑ / ↓; nil while typing a new line.
    @State private var historyIndex: Int?
    @FocusState private var isFocused: Bool

    private static let historyKey = "Hoppery.consoleHistory"
    private static let historyLimit = 50

    var body: some View {
        HStack(spacing: 6) {
            Text(verbatim: "$")
                .font(Theme.Typography.console)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(localized("brew or zb command, e.g. brew info firefox"), text: $text)
                .textFieldStyle(.plain)
                .font(Theme.Typography.console)
                .autocorrectionDisabled()
                .focused($isFocused)
                .onSubmit(run)
                .onKeyPress(.upArrow) {
                    recall(older: true)
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    recall(older: false)
                    return .handled
                }
                .accessibilityLabel(localized("Command"))
                .help(localized("Runs brew and zb commands. Return runs the command; ↑ and ↓ go through earlier ones."))
            if model.consoleCommand != nil {
                ProgressView()
                    .controlSize(.mini)
                    .accessibilityHidden(true)
                Button(localized("Stop")) { model.stopConsoleCommand() }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .keyboardShortcut(".", modifiers: .command)
                    .help(localized("Stop the command (⌘.)"))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 28)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private func run() {
        let line = text.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty, model.consoleCommand == nil else { return }
        model.runConsoleCommand(line)
        if history.last != line {
            history.append(line)
            if history.count > Self.historyLimit { history.removeFirst(history.count - Self.historyLimit) }
            UserDefaults.standard.set(history, forKey: Self.historyKey)
        }
        historyIndex = nil
        text = ""
    }

    private func recall(older: Bool) {
        guard !history.isEmpty else { return }
        let current = historyIndex ?? history.count
        let next = older ? max(current - 1, 0) : current + 1
        if next >= history.count {
            historyIndex = nil
            text = ""
        } else {
            historyIndex = next
            text = history[next]
        }
    }

    private static func loadHistory() -> [String] {
        UserDefaults.standard.stringArray(forKey: historyKey) ?? []
    }
}

// MARK: - Text view

/// A read-only `NSTextView`, so selection runs across lines and Find works. New entries are appended, and the view
/// follows the output while it's scrolled to the end.
private struct ConsoleTextView: NSViewRepresentable {
    let entries: [ConsoleEntry]

    final class Coordinator {
        var firstID: Int?
        var lastID = 0
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .noBorder
        guard let textView = scrollView.documentView as? NSTextView else { return scrollView }
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = true
        textView.backgroundColor = .textBackgroundColor
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.isAutomaticLinkDetectionEnabled = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.setAccessibilityLabel(String(localized: "Console output", bundle: #bundle))
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView, let storage = textView.textStorage else { return }
        let coordinator = context.coordinator
        let first = entries.first?.id
        let last = entries.last?.id ?? 0

        // Cleared, or old lines were dropped from the front: write the text again.
        if first != coordinator.firstID || last < coordinator.lastID {
            storage.setAttributedString(Self.render(entries[...], isFirst: true))
            coordinator.firstID = first
            coordinator.lastID = last
            textView.scrollToEndOfDocument(nil)
            return
        }
        guard last > coordinator.lastID else { return }
        let start = entries.firstIndex { $0.id > coordinator.lastID } ?? entries.endIndex
        let follows = Self.isAtEnd(scrollView)
        storage.append(Self.render(entries[start...], isFirst: storage.length == 0))
        coordinator.lastID = last
        if follows { textView.scrollToEndOfDocument(nil) }
    }

    private static func isAtEnd(_ scrollView: NSScrollView) -> Bool {
        guard let document = scrollView.documentView else { return true }
        return scrollView.contentView.bounds.maxY >= document.frame.height - 24
    }

    private static let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
    private static let commandFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold)

    private static func render(_ entries: ArraySlice<ConsoleEntry>, isFirst: Bool) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let commandParagraph = NSMutableParagraphStyle()
        commandParagraph.paragraphSpacingBefore = 8
        var isFirst = isFirst
        for entry in entries {
            let text = ANSI.strip(entry.text)
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor]
            let line: String
            switch entry.kind {
            case .command:
                line = "$ \(text)"
                attributes[.font] = commandFont
                if !isFirst { attributes[.paragraphStyle] = commandParagraph }
            case .output:
                line = text
            case .error, .note:
                line = text
                attributes[.foregroundColor] = NSColor.secondaryLabelColor
            case .status:
                line = "# \(text)"
                attributes[.foregroundColor] = NSColor.tertiaryLabelColor
            }
            result.append(NSAttributedString(string: line + "\n", attributes: attributes))
            isFirst = false
        }
        return result
    }
}

#Preview("Console") {
    let install = CommandJournal.begin(commandLine: "/opt/homebrew/bin/brew install --cask firefox")
    CommandJournal.output("==> Fetching downloads for: firefox")
    CommandJournal.output("✔︎ Cask firefox (160.0)  Verified 140.0MB/140.0MB")
    CommandJournal.output("==> Installing Cask firefox")
    install.end(exitCode: 0)
    _ = CommandJournal.begin(commandLine: "/opt/homebrew/bin/brew outdated --json=v2")
    CommandJournal.shared.drain()
    return VStack(spacing: 0) {
        Color.clear
        ConsolePanel(isExpanded: .constant(true), height: .constant(ConsolePanel.defaultHeight))
    }
    .frame(width: 900, height: 480)
    .environment(HopperyModel.preview(expertMode: true))
}
