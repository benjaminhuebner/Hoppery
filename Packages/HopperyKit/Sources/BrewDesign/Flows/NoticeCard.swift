//
//  NoticeCard.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 05.09.26.
//

import SwiftUI

/// A notice: something the user loses until they act, and the fix, with the action as a neutral pill or, without
/// one, a small "Hide" button. With `embedded` it is a plain row for a group that already has its box.
///
/// ```swift
/// NoticeCard(symbol: "exclamationmark.triangle.fill", title: "Some apps may not install or update",
///            message: "Homebrew’s folders need a repair. Hoppery can do it with your password.",
///            action: (title: "Repair…", run: repair))
/// ```
public struct NoticeCard: View {
    private let symbol: String
    private let title: String
    private let message: String
    private let failure: String?
    private let isWorking: Bool
    private let embedded: Bool
    private let action: (title: String, run: () -> Void)?
    private let dismiss: (() -> Void)?

    /// - Parameters:
    ///   - title: what the user loses ("Some apps can’t be installed yet").
    ///   - message: the fix, one or two short sentences.
    ///   - failure: why the last attempt failed, one line (the full text is its tooltip).
    ///   - isWorking: the fix runs: a small spinner, the action disabled.
    ///   - dismiss: without an action, a small "Hide" button that calls this.
    public init(symbol: String, title: String, message: String, failure: String? = nil, isWorking: Bool = false,
                embedded: Bool = false, action: (title: String, run: () -> Void)? = nil,
                dismiss: (() -> Void)? = nil) {
        self.symbol = symbol
        self.title = title
        self.message = message
        self.failure = failure
        self.isWorking = isWorking
        self.embedded = embedded
        self.action = action
        self.dismiss = dismiss
    }

    /// Notices stack this far apart, and this far under the page header.
    public static let spacing: CGFloat = 20

    public var body: some View {
        if embedded {
            content
                .padding(.horizontal, Theme.Spacing.l)
                .padding(.vertical, Theme.Spacing.m)
        } else {
            Card { content }
        }
    }

    private var content: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.m) {
            Image(systemName: symbol)
                .font(.system(size: 16))
                .foregroundStyle(.brewWarning)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(title)
                    .rowTitle()
                    .fixedSize(horizontal: false, vertical: true)
                Text(message)
                    .secondaryText()
                    .fixedSize(horizontal: false, vertical: true)
                if let failure {
                    Text(failure)
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(.brewDanger)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(failure)
                        .padding(.top, Theme.Spacing.xxs)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: Theme.Spacing.m)
            if isWorking {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Working…")
            }
            if let action {
                Button(action.title, action: action.run)
                    .pillButton(.neutral)
                    .disabled(isWorking)
            } else if let dismiss {
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.brewTextSecondary)
                        .frame(width: 22, height: 22)
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .help("Hide")
                .accessibilityLabel("Hide")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#Preview("Notice cards") {
    BrewPreviewPair {
        VStack(alignment: .leading, spacing: NoticeCard.spacing) {
            NoticeCard(symbol: "wrench.and.screwdriver.fill", title: "Some apps may not install or update",
                       message: "Homebrew’s folders need a repair. Hoppery can do it with your password.",
                       action: (title: "Repair…", run: {}))
            NoticeCard(symbol: "hammer.fill", title: "Xcode needs an update",
                       message: "Some apps can’t be installed until it’s updated in the App Store, or removed if you don’t use it.",
                       dismiss: {})
            NoticeCard(symbol: "hammer.fill", title: "Some apps can’t be installed yet",
                       message: "Apple’s developer tools are missing. Hoppery can install them with your password.",
                       failure: "Couldn’t install the developer tools. Try again later.", isWorking: true,
                       action: (title: "Install…", run: {}))
        }
        .frame(width: 640)
    }
    .frame(width: 1400, height: 360)
}
