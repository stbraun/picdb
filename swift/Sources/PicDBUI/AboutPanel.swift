// PicDB > About PicDB: the standard About panel with version, build,
// copyright and credits. Set explicitly, so unpackaged runs (`make run`)
// show the same as PicDB.app, whose Info.plist only has the basics.

import AppKit
import PicDBCore

@MainActor
public enum AboutPanel {
    static let repository = URL(string: "https://github.com/stbraun/picdb")!

    public static func show() {
        NSApplication.shared.orderFrontStandardAboutPanel(options: options)
        NSApplication.shared.activate()
    }

    static var options: [NSApplication.AboutPanelOptionKey: Any] {
        var options: [NSApplication.AboutPanelOptionKey: Any] = [
            .applicationName: "PicDB",
            // "Version 2.3.0 (5)" as in other apps; the panel adds the
            // parentheses around .version unless it is empty.
            .applicationVersion: PicDBVersion.build == nil
                ? "Development version (not packaged)" : "Version \(PicDBVersion.current)",
            .version: PicDBVersion.build ?? "",
            .credits: credits,
            NSApplication.AboutPanelOptionKey(rawValue: "Copyright"): PicDBVersion.copyright,
        ]
        if let icon = NSApplication.shared.applicationIconImage {
            options[.applicationIcon] = icon
        }
        return options
    }

    /// Centered small text with the repository as a link.
    static var credits: NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.paragraphSpacing = 6
        let base: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph,
        ]
        let text = NSMutableAttributedString()
        func add(_ string: String, _ extra: [NSAttributedString.Key: Any] = [:]) {
            text.append(NSAttributedString(string: string,
                                           attributes: base.merging(extra) { $1 }))
        }
        add("Catalog your pictures and videos in a PostgreSQL database with "
            + "hierarchical tags and groups.\n")
        add("Built with Swift, SwiftUI and PostgresNIO.\n")
        add("MIT License · ")
        add(repository.absoluteString, [.link: repository])
        return text
    }
}
