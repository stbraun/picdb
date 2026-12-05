// The multi-line description of pictures, tags, groups and persons.

import SwiftUI

/// A labeled text editor for a description: Return starts a new line, ⌘S
/// saves through the form's Save button. Longer text scrolls.
struct DescriptionEditor: View {
    @Binding var text: String
    var title = "Description"

    var body: some View {
        // Label above, the editor over the whole row: forms align
        // LabeledContent to the trailing edge, which suits no running text.
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
            TextEditor(text: $text)
                .font(.body)
                .multilineTextAlignment(.leading)
                .frame(height: 72)
                .accessibilityLabel(title)
        }
    }
}
