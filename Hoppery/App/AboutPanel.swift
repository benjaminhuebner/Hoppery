//
//  AboutPanel.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.12.26.
//

import AppKit
import BrewCore

/// The standard About window, with links to the website, support, the source code and the support address.
enum AboutPanel {
    static func show() {
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
        NSApp.activate()
    }

    private static var credits: NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineSpacing = 3
        let plain: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: paragraph,
        ]
        let text = NSMutableAttributedString()
        func append(_ string: String, link: URL? = nil) {
            var attributes = plain
            if let link { attributes[.link] = link }
            text.append(NSAttributedString(string: string, attributes: attributes))
        }
        append(String(localized: "Website"), link: ProductLinks.website)
        append("  ·  ")
        append(String(localized: "Support"), link: ProductLinks.support)
        append("  ·  ")
        append("GitHub", link: ProductLinks.sourceCode)
        append("\n")
        append(ProductLinks.email, link: ProductLinks.email(version: AppVersion.display))
        return text
    }
}
