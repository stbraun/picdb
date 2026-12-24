// Menu-bar commands with keyboard shortcuts. The active tab publishes what
// it can do as a focused scene value; commands of other tabs are disabled.

import SwiftUI

/// What the pictures tab offers to the menu bar.
struct PicturesCommandContext {
    let model: PicturesModel
    let focusFilter: () -> Void
    let importPictures: () -> Void
    let delete: () -> Void
    let quickLook: () -> Void
    let listMode: Binding<PictureListMode>
    let focusList: () -> Void
    /// nil unless one local image is selected.
    let findPerson: (() -> Void)?
    let findPersonByName: () -> Void
    let unifyNumbering: () -> Void
    let changePaths: () -> Void
}

/// What the tags, groups or persons tab offers to the menu bar.
struct HierarchyCommandContext {
    let noun: String
    /// nil where entries cannot be created (persons).
    let newTopLevel: (() -> Void)?
    /// nil without a selection.
    let newBelowSelection: (() -> Void)?
    /// Require the selected tag or group in the pictures filter; nil
    /// without a selection.
    let addSelectionToPictureFilter: (() -> Void)?
    let focusSearch: () -> Void
    /// Apply the tag or group filter (⌘L); nil where there is none (persons).
    var applyFilter: (() -> Void)?
    /// Clear filter, search and selection (⌘R).
    let reset: () -> Void
}

extension FocusedValues {
    @Entry var picturesCommands: PicturesCommandContext?
    @Entry var hierarchyCommands: HierarchyCommandContext?
    @Entry var selectedTab: Binding<ContentView.Tab>?
}

public struct PicDBCommands: Commands {
    @FocusedValue(\.picturesCommands) private var pictures
    @FocusedValue(\.hierarchyCommands) private var hierarchy
    @FocusedValue(\.selectedTab) private var tab
    @Environment(\.openWindow) private var openWindow

    public init() {}

    public var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About PicDB") { AboutPanel.show() }
        }

        // A single window: File > New creates tags and groups instead.
        CommandGroup(replacing: .newItem) {
            Button("New \(hierarchy?.noun.capitalized ?? "Entry")") { hierarchy?.newTopLevel?() }
                .keyboardShortcut("n")
                .disabled(hierarchy?.newTopLevel == nil)
            Button("New \(hierarchy?.noun.capitalized ?? "Entry") Below Selection") {
                hierarchy?.newBelowSelection?()
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(hierarchy?.newBelowSelection == nil)
        }

        CommandGroup(before: .toolbar) {
            tabButton("Pictures", .pictures, key: "1")
            tabButton("Groups", .groups, key: "2")
            tabButton("Tags", .tags, key: "3")
            tabButton("Persons", .persons, key: "4")
            Divider()
            Button("Edit Filter") {
                pictures?.focusFilter()
                hierarchy?.focusSearch()
            }
            .keyboardShortcut("f")
            .disabled(pictures == nil && hierarchy == nil)
            Button("Go to Picture List") { pictures?.focusList() }
                .keyboardShortcut("f", modifiers: [.command, .option])
                .disabled(pictures == nil)
            Divider()
            listModeButton(.table, key: "1")
            listModeButton(.thumbnails, key: "2")
            Divider()
        }

        CommandGroup(replacing: .help) {
            Button("PicDB Help") { showHelp(.gettingStarted) }
                .keyboardShortcut("?")
            Button("Keyboard Shortcuts") { showHelp(.shortcuts) }
        }

        CommandMenu("Pictures") {
            let model = pictures?.model
            let inactive = model == nil
            let noSelection = model?.selection.isEmpty ?? true
            // One item for all tabs, like Reset: in the Groups and Tags tabs
            // it applies their filter.
            Button(hierarchy?.applyFilter == nil ? "Load Pictures" : "Apply Filter") {
                model?.load()
                hierarchy?.applyFilter?()
            }
            .keyboardShortcut("l")
            .disabled(inactive && hierarchy?.applyFilter == nil)
            // One item for all tabs: two could not share the shortcut.
            Button(hierarchy == nil ? "Reset Filter and List" : "Reset Filter and Selection") {
                model?.reset()
                hierarchy?.reset()
            }
            .keyboardShortcut("r")
            .disabled(inactive && hierarchy == nil)
            // In the Groups or Tags tab: the selected entry becomes required.
            Button("Add Selected \(hierarchy?.noun.capitalized ?? "Entry") to Filter") { hierarchy?.addSelectionToPictureFilter?() }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(hierarchy?.addSelectionToPictureFilter == nil)
            Divider()
            Button("Find Missing Files") { model?.findMissing() }
                .keyboardShortcut("m", modifiers: [.command, .shift])
                .disabled(inactive)
            Button("Find Modified Files") { model?.findModified() }
                .keyboardShortcut("h", modifiers: [.command, .shift])
                .disabled(inactive)
            Button("Find Duplicates") { model?.findDuplicates() }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(inactive)
            Button("Find Pictures Without Tags") { model?.findUntagged() }
                .keyboardShortcut("u", modifiers: [.command, .shift])
                .disabled(inactive)
            Button("Find Person…") { pictures?.findPerson?() }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(pictures?.findPerson == nil)
            Button("Find Person by Name…") { pictures?.findPersonByName() }
                .keyboardShortcut("p", modifiers: [.command, .option])
                .disabled(inactive)
            Button("Import New Pictures…") { pictures?.importPictures() }
                .keyboardShortcut("i")
                .disabled(inactive)
            Divider()
            Button("Open") { if let model { PictureActions.open(model.selectedPictures) } }
                .keyboardShortcut("o")
                .disabled(noSelection)
            Button("Quick Look") { pictures?.quickLook() }
                .keyboardShortcut("y")
                .disabled(noSelection)
            Button("Reveal in Finder") {
                if let model { PictureActions.revealInFinder(model.selectedPictures) }
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(noSelection)
            Button("Copy Path") { if let model { PictureActions.copyPaths(model.selectedPictures) } }
                .keyboardShortcut("c", modifiers: [.command, .option])
                .disabled(noSelection)
            Button("Recalculate Hash") { Task { await model?.recalculateHashes() } }
                .disabled(noSelection)
            Button("Unify Numbering…") { pictures?.unifyNumbering() }
                .disabled(noSelection)
            Button("Change Paths…") { pictures?.changePaths() }
                .disabled(noSelection)
            Button("Undo Path Change") { Task { await model?.undoPathChange() } }
                .disabled(model?.lastPathChange == nil)
            // ⌫ in the list; a menu shortcut ⌘⌫ would steal it from text fields.
            Button("Delete…") { pictures?.delete() }
                .disabled(noSelection)
        }
    }

    private func showHelp(_ topic: HelpTopic) {
        HelpNavigator.shared.topic = topic
        openWindow(id: HelpView.windowID)
    }

    /// Checked when active, like Finder's "as Icons" / "as List".
    private func listModeButton(_ mode: PictureListMode, key: KeyEquivalent) -> some View {
        Toggle("Pictures as \(mode.title)", isOn: Binding(
            get: { pictures?.listMode.wrappedValue == mode },
            set: { if $0 { pictures?.listMode.wrappedValue = mode } }))
            .keyboardShortcut(key, modifiers: [.command, .option])
            .disabled(pictures == nil)
    }

    private func tabButton(_ title: String, _ value: ContentView.Tab,
                           key: KeyEquivalent) -> some View {
        Button(title) { tab?.wrappedValue = value }
            .keyboardShortcut(key)
            .disabled(tab == nil)
    }
}
