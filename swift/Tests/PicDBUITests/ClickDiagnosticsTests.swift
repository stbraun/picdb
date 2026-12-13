// The checks behind the warning for lost clicks: which view a click should
// focus, and whether it has the focus.

import AppKit
import Testing
@testable import PicDBUI

@Suite @MainActor struct ClickDiagnosticsTests {
    /// A window with a table in a scroll view on the left, an editable text
    /// field and a button on the right.
    private func window() -> (NSWindow, NSTableView, NSTextField, NSButton) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        let table = NSTableView(frame: scroll.bounds)
        table.addTableColumn(NSTableColumn(identifier: .init("c")))
        scroll.documentView = table
        let field = NSTextField(frame: NSRect(x: 220, y: 150, width: 160, height: 22))
        let button = NSButton(frame: NSRect(x: 220, y: 20, width: 160, height: 30))
        window.contentView?.addSubview(scroll)
        window.contentView?.addSubview(field)
        window.contentView?.addSubview(button)
        return (window, table, field, button)
    }

    @Test func findsTheViewThatTakesTheFocus() throws {
        let (window, table, field, _) = window()
        let root = try #require(window.contentView)
        #expect(ClickDiagnostics.focusTaker(in: root, at: NSPoint(x: 100, y: 100)) === table)
        #expect(ClickDiagnostics.focusTaker(in: root, at: NSPoint(x: 300, y: 160)) === field)
        #expect(ClickDiagnostics.focusTaker(in: root, at: NSPoint(x: 300, y: 35)) == nil)  // button
    }

    @Test func aFieldIsFocusedThroughItsFieldEditor() {
        let (window, table, field, _) = window()
        #expect(window.makeFirstResponder(field))
        #expect(window.firstResponder is NSTextView)
        #expect(ClickDiagnostics.isFocused(field, in: window))
        #expect(!ClickDiagnostics.isFocused(table, in: window))
        #expect(window.makeFirstResponder(table))
        #expect(ClickDiagnostics.isFocused(table, in: window))
        #expect(!ClickDiagnostics.isFocused(field, in: window))
    }
}
