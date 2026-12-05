//
//  AppListTransfer.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 07.11.26.
//

import AppKit
import BrewCore
import BrewDesign
import Observation
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// A list of apps saved by Export My Apps… (`AppList`): plain text with the `.hoppery` extension.
    public static let hopperyAppList = UTType(exportedAs: AppList.typeIdentifier, conformingTo: .plainText)
}

/// Saves this Mac's list of apps and opens one saved on another Mac or kept in iCloud; the main window shows the
/// opened list in `AppListImportSheet`. The app keeps one in the environment.
///
/// Homebrew's words for this ("Brewfile", `brew bundle`) appear only in expert mode.
@MainActor
@Observable
public final class AppListTransfer {
    /// A list that was opened, while the main window shows it.
    public struct OpenedList: Identifiable {
        public let id = UUID()
        public let list: AppList
        /// The file's name without its extension, or the Mac's name for a list from iCloud.
        public let name: String
        /// Set for another Mac's list in iCloud.
        public let cloudMac: MacAppList?

        public init(list: AppList, name: String, cloudMac: MacAppList? = nil) {
            self.list = list; self.name = name; self.cloudMac = cloudMac
        }

        public init(cloudMac: MacAppList) {
            self.init(list: cloudMac.appList, name: cloudMac.name, cloudMac: cloudMac)
        }
    }

    /// nil once its sheet closed.
    public var opened: OpenedList?

    public init() {}

    // MARK: Export

    /// Asks where to save this Mac's list of apps, starting in iCloud Drive when it's there, and writes it.
    public func exportApps(model: HopperyModel) async {
        guard !model.exportedAppList().entries.isEmpty else {
            model.showBanner(String(localized: "There are no apps to save yet.", bundle: #bundle), kind: .info)
            return
        }
        let origin = MacIdentity.name
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.hopperyAppList]
        panel.nameFieldStringValue = origin.map { String(localized: "My Apps from \($0)", bundle: #bundle) }
            ?? String(localized: "My Apps", bundle: #bundle)
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.message = model.preferences.expertMode
            ? String(localized: "Open this list with Hoppery on your new Mac. Homebrew reads it too: brew bundle --file <list>.",
                     bundle: #bundle)
            : String(localized: "Save it somewhere you can reach from your new Mac, such as iCloud Drive, or send it with AirDrop. Then open it there with Hoppery.",
                     bundle: #bundle)
        if let iCloudDrive = Self.iCloudDrive { panel.directoryURL = iCloudDrive }
        guard await Self.run(panel) == .OK, let url = panel.url else { return }

        let text = model.appListFile(origin: origin)
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            let name = url.deletingPathExtension().lastPathComponent
            model.showBanner(String(localized: "Saved “\(name)” for your other Mac", bundle: #bundle), kind: .done)
        } catch {
            let reason = error.localizedDescription
            model.showBanner(String(localized: "Couldn’t save the list. \(reason)", bundle: #bundle), kind: .problem)
        }
    }

    // MARK: Import

    /// Asks for a saved list and opens it. In expert mode any file can be chosen, so a Brewfile without an extension
    /// can be opened too.
    public func chooseList(model: HopperyModel) async {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = model.preferences.expertMode ? [.hopperyAppList, .plainText, .data] : [.hopperyAppList, .plainText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = String(localized: "Choose the list of apps you saved on your other Mac.", bundle: #bundle)
        panel.prompt = String(localized: "Open", bundle: #bundle)
        guard await Self.run(panel) == .OK, let url = panel.url else { return }
        open(url, model: model)
    }

    /// Reads a list and shows it; a file that isn't one (too large, not text, no apps) says so in the banner.
    public func open(_ url: URL, model: HopperyModel) {
        let name = url.deletingPathExtension().lastPathComponent
        guard let text = Self.read(url) else {
            model.showBanner(String(localized: "“\(url.lastPathComponent)” isn’t an app list", bundle: #bundle),
                             kind: .problem)
            return
        }
        let list = AppList(parsing: text)
        guard !list.entries.isEmpty else {
            model.showBanner(String(localized: "“\(name)” has no apps Hoppery can install", bundle: #bundle),
                             kind: .info)
            return
        }
        opened = OpenedList(list: list, name: name)
    }

    /// Hoppery's own type or plain text. Checked by name too: a Brewfile has no extension, and a copy of the app
    /// LaunchServices hasn't seen has no registered type.
    static func isCandidate(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        if url.pathExtension.lowercased() == AppList.fileExtension { return true }
        if url.lastPathComponent.lowercased().hasSuffix("brewfile") { return true }
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .hopperyAppList) || type.conforms(to: .plainText)
    }

    // MARK: Helpers

    private static func read(_ url: URL) -> String? {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= AppList.maximumFileSize, let data = try? Data(contentsOf: url),
              data.count <= AppList.maximumFileSize else { return nil }
        if let text = String(data: data, encoding: .utf8) { return text }
        // TextEdit can save as UTF-16 (with a byte order mark).
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16)
        }
        return nil
    }

    /// As a sheet on the front window when it has none, else as a modal panel.
    private static func run(_ panel: NSSavePanel) async -> NSApplication.ModalResponse {
        if let window = NSApp.keyWindow ?? NSApp.mainWindow, window.attachedSheet == nil {
            return await panel.beginSheetModal(for: window)
        }
        return panel.runModal()
    }

    private static var iCloudDrive: URL? {
        let url = URL.homeDirectory.appending(path: "Library/Mobile Documents/com~apple~CloudDocs", directoryHint: .isDirectory)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return nil
        }
        return url
    }
}

extension View {
    /// Opens a list of apps dropped on the page (`AppListTransfer`).
    func acceptsAppListDrop() -> some View {
        modifier(AppListDrop())
    }
}

private struct AppListDrop: ViewModifier {
    @EnvironmentModel private var model
    @Environment(AppListTransfer.self) private var transfer: AppListTransfer?

    func body(content: Content) -> some View {
        content.dropDestination(for: URL.self) { urls, _ in
            guard let transfer, transfer.opened == nil,
                  let url = urls.first(where: AppListTransfer.isCandidate) else { return false }
            transfer.open(url, model: model)
            return true
        }
    }
}
