// Picture list on NSTableView (assessment §9.3: SwiftUI Table was 2–3x
// slower). Columns as in the Python picture tree plus tags.

import AppKit
import PicDBCore
import Quartz
import SwiftUI
import UniformTypeIdentifiers

/// Optional context-menu actions on the selection.
public struct PictureTableActions {
    public var delete: (@MainActor () -> Void)?
    public var recalculateHash: (@MainActor () -> Void)?

    public init(delete: (@MainActor () -> Void)? = nil,
                recalculateHash: (@MainActor () -> Void)? = nil) {
        self.delete = delete
        self.recalculateHash = recalculateHash
    }
}

/// Lets the owner reach the table, e.g. for Quick Look from the menu bar.
@MainActor final class PictureTableHandle {
    weak var table: PictureTableView?
    init() {}
}

public struct PictureTable: NSViewRepresentable {
    let pictures: [PictureRecord]
    @Binding var selection: Set<Int>
    var actions = PictureTableActions()
    var handle: PictureTableHandle?

    init(pictures: [PictureRecord], selection: Binding<Set<Int>>,
         actions: PictureTableActions = PictureTableActions(),
         handle: PictureTableHandle? = nil) {
        self.pictures = pictures
        _selection = selection
        self.actions = actions
        self.handle = handle
    }

    struct Column {
        let id: String
        let title: String
        let width: CGFloat
        let value: (PictureRecord) -> String
    }

    static let columns: [Column] = [
        Column(id: "identifier", title: "Identifier", width: 180) { $0.identifier },
        Column(id: "path", title: "Path", width: 420) { $0.path },
        Column(id: "description", title: "Description", width: 220) { $0.description ?? "" },
    ]

    public func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    public func makeNSView(context: Context) -> NSScrollView {
        let table = PictureTableView()
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.style = .inset
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        for column in Self.columns {
            let tableColumn = NSTableColumn(identifier: .init(column.id))
            tableColumn.title = column.title
            tableColumn.width = column.width
            tableColumn.sortDescriptorPrototype = NSSortDescriptor(key: column.id, ascending: true)
            table.addTableColumn(tableColumn)
        }
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.openClicked)
        table.menu = context.coordinator.makeMenu()
        table.quickLookURLs = { [weak coordinator = context.coordinator] in
            coordinator?.quickLookURLs ?? []
        }
        table.openSelection = { [weak coordinator = context.coordinator] in
            coordinator?.openClicked()
        }
        table.deleteSelection = { [weak coordinator = context.coordinator] in
            coordinator?.deleteSelection()
        }
        context.coordinator.table = table
        handle?.table = table

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        return scroll
    }

    public func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.selection = $selection
        coordinator.actions = actions
        coordinator.update(pictures: pictures, selection: selection)
    }

    @MainActor
    public final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate,
        NSMenuDelegate {
        var selection: Binding<Set<Int>>
        var actions = PictureTableActions()
        weak var table: PictureTableView?
        private var source: [PictureRecord] = []
        private var rows: [PictureRecord] = []
        private var applyingSelection = false

        init(selection: Binding<Set<Int>>) { self.selection = selection }

        func update(pictures: [PictureRecord], selection ids: Set<Int>) {
            guard let table else { return }
            // Reload when content changed (value equality covers edits).
            if pictures != source {
                source = pictures
                rows = sorted(pictures, by: table.sortDescriptors)
                table.reloadData()
            }
            let current = Set(table.selectedRowIndexes.compactMap { index in
                rows.indices.contains(index) ? rows[index].id : nil
            })
            if current != ids { select(ids) }
        }

        private func select(_ ids: Set<Int>) {
            guard let table else { return }
            let indexes = IndexSet(rows.indices.filter { ids.contains(rows[$0].id) })
            applyingSelection = true
            table.selectRowIndexes(indexes, byExtendingSelection: false)
            applyingSelection = false
            if let first = indexes.first { table.scrollRowToVisible(first) }
        }

        private func sorted(_ pictures: [PictureRecord],
                            by descriptors: [NSSortDescriptor]) -> [PictureRecord] {
            guard let descriptor = descriptors.first, let key = descriptor.key,
                  let column = PictureTable.columns.first(where: { $0.id == key })
            else { return pictures }  // repository order: path, code-point order
            let sorted = pictures.sorted {
                column.value($0).localizedStandardCompare(column.value($1)) == .orderedAscending
            }
            return descriptor.ascending ? sorted : sorted.reversed()
        }

        // MARK: Data source and delegate

        public func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?,
                              row: Int) -> NSView? {
            guard let tableColumn,
                  let column = PictureTable.columns.first(where: {
                      $0.id == tableColumn.identifier.rawValue
                  }) else { return nil }
            let cell = tableView.makeView(withIdentifier: tableColumn.identifier, owner: nil)
                as? NSTextField ?? {
                    let field = NSTextField(labelWithString: "")
                    field.identifier = tableColumn.identifier
                    field.lineBreakMode = column.id == "path" ? .byTruncatingHead : .byTruncatingTail
                    return field
                }()
            let value = column.value(rows[row])
            cell.stringValue = value
            cell.toolTip = value
            return cell
        }

        // AppKit forbids changing the table from inside its own callbacks
        // ("reentrant operation in its NSTableView delegate"). Both handlers
        // therefore act on the next main-loop turn: the re-sort reloads the
        // table, and the selection write lets SwiftUI update this view.

        public func tableView(_ tableView: NSTableView,
                              sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            Task { @MainActor [weak self, weak tableView] in
                guard let self, let tableView else { return }
                let ids = selection.wrappedValue
                rows = sorted(source, by: tableView.sortDescriptors)
                tableView.reloadData()
                select(ids)
            }
        }

        public func tableViewSelectionDidChange(_ notification: Notification) {
            guard !applyingSelection, let table else { return }
            let ids = Set(table.selectedRowIndexes.compactMap { index in
                rows.indices.contains(index) ? rows[index].id : nil
            })
            table.quickLookSelectionChanged()
            Task { @MainActor [weak self] in
                guard let self, ids != selection.wrappedValue else { return }
                selection.wrappedValue = ids
            }
        }

        // MARK: Context menu and double click

        func makeMenu() -> NSMenu {
            let menu = NSMenu()
            menu.delegate = self
            return menu
        }

        /// Built when the menu opens, so it reflects the current actions.
        public func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            menu.addItem(withTitle: "Open", action: #selector(openClicked), keyEquivalent: "")
            menu.addItem(openWithItem())
            menu.addItem(withTitle: "Quick Look", action: #selector(quickLookClicked),
                         keyEquivalent: "")
            menu.addItem(withTitle: "Reveal in Finder", action: #selector(revealClicked),
                         keyEquivalent: "")
            menu.addItem(withTitle: "Copy Path", action: #selector(copyPathClicked),
                         keyEquivalent: "")
            if actions.recalculateHash != nil || actions.delete != nil {
                menu.addItem(.separator())
            }
            if actions.recalculateHash != nil {
                menu.addItem(withTitle: "Recalculate Hash", action: #selector(hashClicked),
                             keyEquivalent: "")
            }
            if actions.delete != nil {
                menu.addItem(withTitle: "Delete…", action: #selector(deleteClicked),
                             keyEquivalent: "")
            }
            for item in menu.items where item.submenu == nil { item.target = self }
        }

        /// "Open With" submenu: default app first, then the other registered
        /// apps by name, then "Other…". Disabled without existing local files.
        private func openWithItem() -> NSMenuItem {
            let item = NSMenuItem(title: "Open With", action: nil, keyEquivalent: "")
            let files = PictureActions.existingFiles(actionPictures)
            guard !files.isEmpty else {
                item.isEnabled = false
                return item
            }
            let submenu = NSMenu()
            let (apps, defaultApp) = PictureActions.applications(toOpen: files)
            let names = Dictionary(grouping: apps, by: PictureActions.appName)
            for app in apps {
                var title = PictureActions.appName(app)
                // Several copies or versions of one app: tell them apart.
                if names[title, default: []].count > 1,
                   let version = Bundle(url: app)?
                       .object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                    title += " (\(version))"
                }
                if app == defaultApp { title += " (default)" }
                let entry = NSMenuItem(title: title, action: #selector(openWithClicked(_:)),
                                       keyEquivalent: "")
                entry.target = self
                entry.representedObject = app
                let icon = NSWorkspace.shared.icon(forFile: app.path)
                icon.size = NSSize(width: 16, height: 16)
                entry.image = icon
                submenu.addItem(entry)
                if app == defaultApp, apps.count > 1 { submenu.addItem(.separator()) }
            }
            if !apps.isEmpty { submenu.addItem(.separator()) }
            let other = NSMenuItem(title: "Other…", action: #selector(openWithOtherClicked),
                                   keyEquivalent: "")
            other.target = self
            submenu.addItem(other)
            item.submenu = submenu
            return item
        }

        @objc func openWithClicked(_ sender: NSMenuItem) {
            guard let app = sender.representedObject as? URL else { return }
            PictureActions.open(actionPictures, with: app)
        }

        @objc func openWithOtherClicked() {
            let pictures = actionPictures
            let panel = NSOpenPanel()
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
            panel.allowedContentTypes = [.application]
            panel.allowsMultipleSelection = false
            panel.prompt = "Open"
            panel.message = "Choose an application to open the selected pictures."
            if panel.runModal() == .OK, let app = panel.url {
                PictureActions.open(pictures, with: app)
            }
        }

        /// Context-menu actions apply to the selection; a right-click outside
        /// it selects the clicked row first, as in Finder.
        private func selectClickedRow() {
            guard let table else { return }
            let clicked = table.clickedRow
            if clicked >= 0, !table.selectedRowIndexes.contains(clicked) {
                table.selectRowIndexes([clicked], byExtendingSelection: false)
                if rows.indices.contains(clicked) { selection.wrappedValue = [rows[clicked].id] }
            }
        }

        @objc func quickLookClicked() {
            selectClickedRow()
            table?.showQuickLook()
        }

        /// Local files of the selection that exist, in row order.
        var quickLookURLs: [URL] {
            guard let table else { return [] }
            let pictures = table.selectedRowIndexes.compactMap {
                rows.indices.contains($0) ? rows[$0] : nil
            }
            return PictureActions.existingFiles(pictures)
        }

        @objc func hashClicked() {
            selectClickedRow()
            let action = actions.recalculateHash
            Task { @MainActor in action?() }
        }

        /// ⌫ in the list.
        func deleteSelection() {
            guard let table, !table.selectedRowIndexes.isEmpty, let action = actions.delete
            else { return NSSound.beep() }
            Task { @MainActor in action() }
        }

        @objc func deleteClicked() {
            selectClickedRow()
            let action = actions.delete
            Task { @MainActor in action?() }
        }

        /// The clicked row if it is outside the selection, else the selection.
        private var actionPictures: [PictureRecord] {
            guard let table else { return [] }
            let clicked = table.clickedRow
            if clicked >= 0, !table.selectedRowIndexes.contains(clicked) {
                return rows.indices.contains(clicked) ? [rows[clicked]] : []
            }
            return table.selectedRowIndexes.compactMap { rows.indices.contains($0) ? rows[$0] : nil }
        }

        @objc func openClicked() { PictureActions.open(actionPictures) }
        @objc func revealClicked() { PictureActions.revealInFinder(actionPictures) }
        @objc func copyPathClicked() { PictureActions.copyPaths(actionPictures) }
    }
}

/// Actions on pictures outside the app (Python: webbrowser.open, open -R).
@MainActor
public enum PictureActions {
    static func urls(_ pictures: [PictureRecord]) -> [URL] {
        pictures.compactMap { picture in
            if let url = URL(string: picture.path), let scheme = url.scheme,
               ["http", "https", "ftp"].contains(scheme) {
                return url
            }
            return try? MediaFiles.localFileURL(for: picture.path)
        }
    }

    public static func open(_ pictures: [PictureRecord]) {
        for url in urls(pictures) { NSWorkspace.shared.open(url) }
    }

    /// Local files of these pictures that exist.
    static func existingFiles(_ pictures: [PictureRecord]) -> [URL] {
        urls(pictures).filter { $0.isFileURL && FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Applications registered for all these files (by content type), the
    /// default app of the first file first, the others by name.
    static func applications(toOpen files: [URL]) -> (apps: [URL], defaultApp: URL?) {
        let workspace = NSWorkspace.shared
        let types = Set(files.map { UTType(filenameExtension: $0.pathExtension) ?? .data })
        var common: Set<URL>?
        for type in types {
            let apps = Set(workspace.urlsForApplications(toOpen: type).map(\.standardizedFileURL))
            common = common.map { $0.intersection(apps) } ?? apps
        }
        let defaultApp = files.first.flatMap { workspace.urlForApplication(toOpen: $0) }
            .map(\.standardizedFileURL)
            .flatMap { common?.contains($0) == true ? $0 : nil }
        let others = (common ?? []).subtracting(defaultApp.map { [$0] } ?? [])
            .sorted {
                let order = appName($0).localizedStandardCompare(appName($1))
                return order == .orderedSame ? $0.path < $1.path : order == .orderedAscending
            }
        return ((defaultApp.map { [$0] } ?? []) + others, defaultApp)
    }

    static func appName(_ app: URL) -> String {
        FileManager.default.displayName(atPath: app.path)
            .replacingOccurrences(of: ".app", with: "", options: [.anchored, .backwards])
    }

    /// Open the pictures' existing files in `app`; failures show an alert.
    public static func open(_ pictures: [PictureRecord], with app: URL) {
        let files = existingFiles(pictures)
        guard !files.isEmpty else { return }
        NSWorkspace.shared.open(files, withApplicationAt: app,
                                configuration: NSWorkspace.OpenConfiguration()) { _, error in
            guard let error else { return }
            Task { @MainActor in NSApp.presentError(error) }
        }
    }

    public static func revealInFinder(_ pictures: [PictureRecord]) {
        let files = urls(pictures).filter(\.isFileURL)
        if !files.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(files) }
    }

    public static func copyPaths(_ pictures: [PictureRecord]) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(pictures.map(\.path).joined(separator: "\n"), forType: .string)
    }
}

/// The picture list's table: controls the Quick Look panel for the selected
/// files (context menu, space bar; arrow keys move on while it is open).
final class PictureTableView: NSTableView, @preconcurrency QLPreviewPanelDataSource,
    @preconcurrency QLPreviewPanelDelegate {
    /// ⌘↓ and ⌫/⌘⌫ (Finder's open and delete keys).
    var openSelection: () -> Void = {}
    var deleteSelection: () -> Void = {}
    /// Files to preview, asked when the panel opens or the selection changes.
    var quickLookURLs: () -> [URL] = { [] }
    private var previewURLs: [URL] = []

    private var panelIsOurs: Bool {
        QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible
            && QLPreviewPanel.shared().dataSource === self
    }

    func showQuickLook() {
        guard !quickLookURLs().isEmpty else {
            NSSound.beep()  // nothing local to show (missing or remote files)
            return
        }
        window?.makeFirstResponder(self)
        QLPreviewPanel.shared().makeKeyAndOrderFront(nil)
    }

    func toggleQuickLook() {
        if panelIsOurs { QLPreviewPanel.shared().orderOut(nil) } else { showQuickLook() }
    }

    func quickLookSelectionChanged() {
        guard panelIsOurs else { return }
        previewURLs = quickLookURLs()
        QLPreviewPanel.shared().reloadData()
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        switch (event.specialKey, modifiers) {
        case (nil, []) where event.charactersIgnoringModifiers == " ":
            toggleQuickLook()
        case (.downArrow?, .command):
            openSelection()
        case (.delete?, []), (.delete?, .command), (.deleteForward?, []):
            deleteSelection()
        default:
            super.keyDown(with: event)
        }
    }

    // MARK: Quick Look panel control (NSResponder)
    // Declared nonisolated by the SDK; AppKit calls them on the main thread.

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            previewURLs = quickLookURLs()
            panel.dataSource = self
            panel.delegate = self
            panel.reloadData()
        }
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            panel.dataSource = nil
            panel.delegate = nil
            previewURLs = []
        }
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { previewURLs.count }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        previewURLs[index] as NSURL
    }

    /// Up/down arrows in the panel move the table selection, as in Finder.
    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard event.type == .keyDown,
              let key = event.specialKey, key == .upArrow || key == .downArrow
        else { return false }
        keyDown(with: event)
        return true
    }
}
