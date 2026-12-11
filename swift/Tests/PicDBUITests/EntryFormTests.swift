// The tag/group editor form, hosted in a real window: text is entered
// through AppKit's text input (as typing does) and Save is clicked, then
// the database is checked. Regression test for descriptions not being
// saved.

import AppKit
import SwiftUI
import Testing
@testable import PicDBCore
@testable import PicDBUI
import PicDBTestSupport

@Suite(.serialized) @MainActor final class EntryFormTests {
    let app = AppModel(parameters: TestDatabase.parameters)
    let db = TestDatabase()

    init() async { await app.start() }

    deinit {
        MainActor.assumeIsolated { app.stop() }
        db.clear()
    }

    /// Host `view` in a window and let SwiftUI lay it out.
    private func host<V: View>(_ view: V) async -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 420),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false  // ARC owns it; close() must not free it
        window.contentView = NSHostingView(rootView: view)
        window.orderFrontRegardless()
        await settle()
        return window
    }

    /// Give the main run loop time to process SwiftUI updates and events.
    private func settle(_ seconds: Double = 0.3) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    private func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        (view as? T).map { [$0] } ?? [] + view.subviews.flatMap { views(type, in: $0) }
    }

    /// Editable text fields of the window, with their placeholders, for
    /// diagnostics.
    private func editableFields(_ window: NSWindow) -> [NSTextField] {
        views(NSTextField.self, in: window.contentView!).filter(\.isEditable)
    }

    /// Replace the text of the n-th editable text field like typing does.
    private func type(_ text: String, intoField index: Int, of window: NSWindow) async throws {
        let fields = editableFields(window)
        let field = try #require(fields.indices.contains(index) ? fields[index] : nil,
                                 "editable text fields: \(fields.count)")
        window.makeFirstResponder(field)
        await settle(0.1)
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
        await settle()
    }

    /// Editable multi-line editors (descriptions, aliases), in window order;
    /// not the field editor of a text field being edited.
    private func textViews(_ window: NSWindow) -> [NSTextView] {
        views(NSTextView.self, in: window.contentView!).filter { $0.isEditable && !$0.isFieldEditor }
    }

    /// Replace the text of the n-th multi-line editor like typing does.
    private func type(_ text: String, intoEditor index: Int, of window: NSWindow) async throws {
        let editors = textViews(window)
        let editor = try #require(editors.indices.contains(index) ? editors[index] : nil,
                                  "text views: \(editors.count)")
        window.makeFirstResponder(editor)
        await settle(0.1)
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
        await settle()
    }

    /// Send ⌘S (the Save button's keyboard shortcut); true if handled.
    private func sendSaveShortcut(to window: NSWindow) -> Bool {
        guard let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: "s", charactersIgnoringModifiers: "s",
            isARepeat: false, keyCode: 1) else { return false }
        return window.performKeyEquivalent(with: event)
    }

    /// Press ⌘S and expect it to be handled (Save enabled).
    private func pressSave(in window: NSWindow) async throws {
        #expect(sendSaveShortcut(to: window), "⌘S not handled (Save disabled?)")
        await settle()
    }

    private func waitFor(_ condition: () async throws -> Bool) async throws {
        for _ in 0..<50 where !(try await condition()) { await settle(0.1) }
    }

    /// The Text popover's editor starts with the text (it was empty once)
    /// and ⌘Return saves what was typed.
    @Test func textCorrectionEditorShowsAndSavesText() async throws {
        var saved: String?
        let window = await host(TextCorrectionEditor(
            original: "EXIT\nBERLIN", isEdited: false,
            save: { saved = $0 }, recognizeAgain: {}, cancel: {}))
        defer { window.close() }
        #expect(textViews(window).first?.string == "EXIT\nBERLIN")

        try await type("Exit Berlin", intoEditor: 0, of: window)
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
            isARepeat: false, keyCode: 36))
        #expect(window.performKeyEquivalent(with: event), "⌘Return not handled")
        await settle()
        #expect(saved == "Exit Berlin")
    }

    @Test func tagDescriptionIsSaved() async throws {
        let tag = try await app.repository.addTag(NewTag(identifier: db.name("T"),
                                                         description: "old"))
        await app.reloadMasterData()
        let form = EntryForm(entry: tag, parent: nil, app: app,
                             operations: TagsView(app: app).operations,
                             saved: { _ in }, cancelled: {})
        let window = await host(form)
        defer { window.close() }

        try await type("new\ndescription", intoEditor: 0, of: window)
        try await pressSave(in: window)
        try await waitFor { try await self.app.repository.tag(id: tag.id)?.description != "old" }

        #expect(try await app.repository.tag(id: tag.id)?.description == "new\ndescription")
    }

    @Test func groupIdentifierAndDescriptionAreSaved() async throws {
        let group = try await app.repository.addGroup(NewGroup(identifier: db.name("G"),
                                                               description: "old"))
        await app.reloadMasterData()
        let form = EntryForm(entry: group, parent: nil, app: app,
                             operations: GroupsView(app: app).operations,
                             saved: { _ in }, cancelled: {})
        let window = await host(form)
        defer { window.close() }

        let renamed = db.name("G")
        try await type(renamed, intoField: 0, of: window)
        try await type("new description", intoEditor: 0, of: window)
        try await pressSave(in: window)
        try await waitFor { try await self.app.repository.group(id: group.id)?.identifier == renamed }

        let saved = try await app.repository.group(id: group.id)
        #expect(saved?.identifier == renamed)
        #expect(saved?.description == "new description")
    }

    /// The persons tab's form: typing, ⌘S, and the stored values shown.
    @Test func personFormSaves() async throws {
        final class Box { var saved: Person?; var fail = true }
        let box = Box()
        let person = Person(id: 1, identifier: "Anna", aliases: ["Anni"])
        let window = await host(PersonForm(person: person) { edited in
            box.saved = edited.normalized
            return box.fail ? nil : edited.normalized
        })
        defer { window.close() }
        try await type("text", intoEditor: 0, of: window)
        try await pressSave(in: window)
        try await waitFor { box.saved != nil }
        #expect(box.saved == Person(id: 1, identifier: "Anna", description: "text",
                                    aliases: ["Anni"]))
        await settle(0.3)
        #expect(textViews(window)[0].string == "text")  // kept after an error
        box.fail = false
        box.saved = nil
        try await pressSave(in: window)
        try await waitFor { box.saved != nil }
        #expect(box.saved?.description == "text")
    }

    /// The whole tags tab path: outline selection, form, details below it,
    /// master-data reload after saving. Only this test's tags are shown.
    @Test func tagDescriptionIsSavedInBrowser() async throws {
        let tag = try await app.repository.addTag(NewTag(identifier: db.name("T"),
                                                         description: "old"))
        await app.reloadMasterData()
        let window = await host(OwnTagsBrowser(app: app, prefix: db.prefix))
        defer { window.close() }

        let fields = editableFields(window)
        print("browser fields:", fields.map { "\($0.placeholderString ?? "-")=\($0.stringValue)" })
        // Search field and identifier; the description is a text view.
        try #require(fields.count == 2)
        #expect(textViews(window).first?.string == "old")
        try await type("new description", intoEditor: 0, of: window)
        try await pressSave(in: window)
        try await waitFor { try await self.app.repository.tag(id: tag.id)?.description != "old" }

        #expect(try await app.repository.tag(id: tag.id)?.description == "new description")
        #expect(app.tagsByID[tag.id]?.description == "new description")
        #expect(try await app.repository.tag(id: tag.id)?.identifier == tag.identifier)
        // The form must keep showing the saved text (reported: it was lost
        // and Save stayed enabled).
        await settle(0.5)
        #expect(textViews(window).first?.string == "new description")
        // Save must be disabled again: the form compares against the
        // reloaded entry. A disabled button does not take ⌘S. (With id-only
        // model equality the form kept the old entry and Save stayed blue.)
        #expect(!sendSaveShortcut(to: window), "Save still enabled after saving")
    }
}

/// TagsView restricted to one test's tags, with the first one selected.
private struct OwnTagsBrowser: View {
    let app: AppModel
    let prefix: String

    var body: some View {
        HierarchyBrowser(
            title: "Tags",
            tree: TreeNode.filter(app.tagTree) { $0.identifier.hasPrefix(prefix) },
            app: app, operations: TagsView(app: app).operations,
            filter: EntryFilter { _ in [] }, selectFirst: true
        ) { tag in
            TagDetail(tag: tag, app: app)
        }
    }
}
