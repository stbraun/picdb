// Saving from a button while a text field is still being edited.

import AppKit

/// End text editing in the key window, so the field hands its text to its
/// binding, and let SwiftUI process that update before values are read.
/// A save button can be clicked while the cursor is still in a field; this
/// makes sure the field's latest text is what gets saved.
@MainActor
func commitPendingEdits() async {
    if let window = NSApplication.shared.keyWindow, window.firstResponder is NSText {
        window.makeFirstResponder(nil)
    }
    await Task.yield()
}
