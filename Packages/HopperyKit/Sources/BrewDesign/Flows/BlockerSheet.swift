//
//  BlockerSheet.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 18.10.26.
//

import AppKit
import BrewCore
import SwiftUI

/// Asks the user to resolve what keeps a package manager from running (`HopperyModel.blockerRequest`): today only
/// Xcode's unaccepted license agreement, which makes Homebrew refuse every command. Agree accepts it with the
/// password prompt, and what was started then runs by itself.
struct BlockerSheet: View {
    let request: BlockerRequest

    @EnvironmentModel private var model
    @State private var failure: String?

    init(request: BlockerRequest) {
        self.request = request
    }

    var body: some View {
        let isWorking = model.isResolvingBlocker

        VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
            HStack(alignment: .top, spacing: Theme.Spacing.l) {
                XcodeIcon()
                VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                    Text("Accept the Xcode License Agreement?", bundle: #bundle)
                        .panelTitle()
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Homebrew can’t install or update apps until Xcode’s license is accepted. You’ll be asked for your password.",
                         bundle: #bundle)
                        .font(Theme.Typography.body)
                        .foregroundStyle(.brewTextSecondary)
                        .lineSpacing(Theme.Typography.bodyLineSpacing)
                        .fixedSize(horizontal: false, vertical: true)
                    if let agreement = XcodeLicense.agreementURL {
                        Button(localized("Read the Agreement")) { NSWorkspace.shared.open(agreement) }
                            .buttonStyle(.brewText)
                            .help(localized("Opens Apple’s agreement for Xcode"))
                    }
                }
            }

            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill")
                    .font(Theme.Typography.body)
                    .foregroundStyle(.brewDanger)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }

            HStack(spacing: Theme.Spacing.s) {
                if isWorking {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(localized("Accepting the agreement…"))
                }
                Spacer()
                Button(localized("Cancel"), role: .cancel) { model.dismissBlockerRequest() }
                    .pillButton(.neutral, size: .large)
                    .keyboardShortcut(.cancelAction)
                    .disabled(isWorking)
                Button(localized("Agree")) {
                    Task {
                        failure = nil
                        failure = await model.resolveBlocker()
                    }
                }
                .pillButton(.primary, size: .large)
                .keyboardShortcut(.defaultAction)
                .disabled(isWorking)
            }
        }
        .padding(Theme.Spacing.xl)
        .frame(width: 480)
        .background(Color.brewSurfaceRaised)
        .tint(.brewGold)
    }
}

/// A notice for the pages that can't show a blocked manager's apps, asking the question again after a cancel.
public struct BlockerNotice: View {
    let request: BlockerRequest

    @EnvironmentModel private var model

    public init(request: BlockerRequest) {
        self.request = request
    }

    public var body: some View {
        NoticeCard(
            symbol: "exclamationmark.triangle.fill",
            title: String(localized: "Accept Xcode’s license to continue", bundle: #bundle),
            message: String(localized: "Until then, apps can’t be installed, updated or listed.", bundle: #bundle),
            action: (title: String(localized: "Review…", bundle: #bundle),
                     run: { model.requestBlockerResolution(request.manager) })
        )
    }
}

/// Asks whether to trust a third-party tap that Homebrew won't use yet (`HopperyModel.trustRequest`). Trust runs
/// `brew trust` (no password: it writes the user's own trust list), and what was started runs again by itself.
struct TapTrustSheet: View {
    let request: TapTrustRequest

    @EnvironmentModel private var model
    @State private var failure: String?

    init(request: TapTrustRequest) {
        self.request = request
    }

    var body: some View {
        let isWorking = model.isTrustingTap

        VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
            HStack(alignment: .top, spacing: Theme.Spacing.l) {
                icon
                VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                    Text("Trust “\(request.tap)”?", bundle: #bundle,
                         comment: "Title of a sheet. The variable is a developer’s source such as “acme/apps”.")
                        .panelTitle()
                        .fixedSize(horizontal: false, vertical: true)
                    explanation
                        .font(Theme.Typography.body)
                        .foregroundStyle(.brewTextSecondary)
                        .lineSpacing(Theme.Typography.bodyLineSpacing)
                        .fixedSize(horizontal: false, vertical: true)
                    if let page = model.tapCatalog.tap(named: request.tap)?.webURL {
                        Button(localized("Show the Source")) { NSWorkspace.shared.open(page) }
                            .buttonStyle(.brewText)
                            .help(page.absoluteString)
                    }
                }
            }

            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill")
                    .font(Theme.Typography.body)
                    .foregroundStyle(.brewDanger)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }

            HStack(spacing: Theme.Spacing.s) {
                if isWorking {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(localized("Trusting \(request.tap)…"))
                }
                Spacer()
                Button(localized("Cancel"), role: .cancel) { model.dismissTrustRequest() }
                    .pillButton(.neutral, size: .large)
                    .keyboardShortcut(.cancelAction)
                    .disabled(isWorking)
                Button(localized("Trust")) {
                    Task {
                        failure = nil
                        failure = await model.trustRequestedTap()
                    }
                }
                // Not the default button: trusting a source nobody reviewed is never one press of Return.
                .pillButton(.primary, size: .large)
                .disabled(isWorking)
            }
        }
        .padding(Theme.Spacing.xl)
        .frame(width: 480)
        .background(Color.brewSurfaceRaised)
        .tint(.brewGold)
    }

    private var explanation: Text {
        if let appName = request.appName {
            Text("\(appName) comes from \(request.tap), a developer’s source nobody reviewed. Its apps could do anything on your Mac. Trust it only if you know who publishes it.",
                 bundle: #bundle, comment: "The first variable is an app’s name, the second a source such as “acme/apps”.")
        } else {
            Text("This app comes from \(request.tap), a developer’s source nobody reviewed. Its apps could do anything on your Mac. Trust it only if you know who publishes it.",
                 bundle: #bundle, comment: "The variable is a source such as “acme/apps”.")
        }
    }

    // The app being installed; Homebrew's icon when the question isn't about one app.
    @ViewBuilder
    private var icon: some View {
        if let id = request.appID, let app = model.app(id) {
            AppIconView(app: app, size: 56)
                .accessibilityHidden(true)
        } else {
            SourceIcon(kind: .homebrew, size: 56)
                .accessibilityHidden(true)
        }
    }
}

extension View {
    /// Shows `BlockerSheet` while the model asks about a blocked manager, and `TapTrustSheet` while it asks about a
    /// tap nobody trusted yet (the manager's question first).
    /// - Parameter isActive: false for a window that is covered by a sheet with its own prompt (the main window
    ///   under the onboarding), so the question appears once and on top.
    public func blockerPrompt(isActive: Bool = true) -> some View {
        modifier(BlockerPrompt(isActive: isActive))
    }
}

private struct BlockerPrompt: ViewModifier {
    let isActive: Bool

    @EnvironmentModel private var model

    // One sheet for both questions, so they never ask on top of each other.
    private enum Question: Hashable, Identifiable {
        case manager(BlockerRequest)
        case tap(TapTrustRequest)

        var id: String {
            switch self {
            case .manager(let request): "manager|\(request.id)"
            case .tap(let request): "tap|\(request.id)"
            }
        }
    }

    func body(content: Content) -> some View {
        content.sheet(item: Binding(
            get: { () -> Question? in
                guard isActive else { return nil }
                if let request = model.blockerRequest { return .manager(request) }
                return model.trustRequest.map(Question.tap)
            },
            // Only a dismissal by the user arrives here (Escape); the model closes its own question itself.
            set: { question in
                guard question == nil, isActive else { return }
                if model.blockerRequest != nil {
                    model.dismissBlockerRequest()
                } else {
                    model.dismissTrustRequest()
                }
            }
        )) { question in
            switch question {
            case .manager(let request):
                BlockerSheet(request: request)
                    .environment(model)
                    .interactiveDismissDisabled(model.isResolvingBlocker)
            case .tap(let request):
                TapTrustSheet(request: request)
                    .environment(model)
                    .interactiveDismissDisabled(model.isTrustingTap)
            }
        }
    }
}

/// Xcode's icon; a hammer when Xcode can't be found.
private struct XcodeIcon: View {
    var body: some View {
        Group {
            if let url = XcodeLicense.xcodeURL {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .interpolation(.high)
            } else {
                Image(systemName: "hammer.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(.brewTextSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.brewFill, in: .rect(cornerRadius: Theme.Radius.image, style: .continuous))
            }
        }
        .frame(width: 56, height: 56)
        .accessibilityHidden(true)
    }
}

private enum XcodeLicense {
    static var xcodeURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.dt.Xcode")
    }

    /// The agreement that ships inside Xcode (the text `xcodebuild -license` shows).
    static var agreementURL: URL? {
        guard let xcodeURL else { return nil }
        let resources = xcodeURL.appending(path: "Contents/Resources")
        return ["License.rtf", "en.lproj/License.rtf", "English.lproj/License.rtf"]
            .map { resources.appending(path: $0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }
}

#Preview("Xcode license") {
    BlockerSheet(request: BlockerRequest(manager: .homebrew, blocker: .xcodeLicense))
        .environment(HopperyModel.preview())
}

#Preview("Tap nobody reviewed") {
    TapTrustSheet(request: TapTrustRequest(tap: "openai/tools", appName: "OpenAI"))
        .environment(HopperyModel.preview())
}

#Preview("Notice") {
    BlockerNotice(request: BlockerRequest(manager: .homebrew, blocker: .xcodeLicense))
        .environment(HopperyModel.preview())
        .padding()
        .frame(width: 760)
}
