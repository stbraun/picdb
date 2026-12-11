// The multi-line description of pictures, tags, groups and persons.

import AppKit
import SwiftUI

/// A labeled text editor for a description: Return starts a new line, ⌘S
/// saves through the form's Save button. Longer text scrolls.
struct DescriptionEditor: View {
    @Binding var text: String
    var title = "Description"
    /// Visible lines; more text scrolls.
    var lines = 4

    var body: some View {
        // Label above, the editor over the whole row: forms align
        // LabeledContent to the trailing edge, which suits no running text.
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
            TextEditor(text: $text)
                .font(.body)
                .multilineTextAlignment(.leading)
                .frame(height: Self.height(lines: lines))
                .accessibilityLabel(title)
        }
    }

    /// Height of the editor for the given number of lines of body text,
    /// with the text view's insets.
    static func height(lines: Int) -> CGFloat {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let lineHeight = NSLayoutManager().defaultLineHeight(for: font)
        return (CGFloat(max(lines, 1)) * lineHeight + 8).rounded(.up)
    }
}
