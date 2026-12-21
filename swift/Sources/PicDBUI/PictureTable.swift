// Picture list on NSTableView (assessment §9.3: SwiftUI Table was 2–3x
// slower). Columns as in the Python picture tree plus tags. Selection,
// context menu, Quick Look and keys are shared with the thumbnails
// (PictureList.swift).

import AppKit
import PicDBCore
import Quartz
import SwiftUI
import UniformTypeIdentifiers

public struct PictureTable: NSViewRepresentable {
    let pictures: [PictureRecord]
    @Binding var selection: Set<Int>
    var actions = PictureListActions()
    let handle: PictureListHandle
    /// Pictures in which this person is identified get a colored icon.
    var highlightedPersonID: Int?
    /// Flags of the database: stars in front of the rows.
    var flags: [TagFlag]

    init(pictures: [PictureRecord], selection: Binding<Set<Int>>,
         actions: PictureListActions = PictureListActions(),
         handle: PictureListHandle = PictureListHandle(),
         highlightedPersonID: Int? = nil, flags: [TagFlag] = []) {
        self.pictures = pictures
        _selection = selection
        self.actions = actions
        self.handle = handle
        self.highlightedPersonID = highlightedPersonID
        self.flags = flags
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(selection: $selection, handle: handle)
    }

    public func makeNSView(context: Context) -> NSScrollView {
        let table = PictureTableView()
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.style = .inset
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        for column in PictureListColumn.all {
            let tableColumn = NSTableColumn(identifier: .init(column.id))
            tableColumn.title = column.title
            tableColumn.width = column.width
            tableColumn.sortDescriptorPrototype = NSSortDescriptor(key: column.id, ascending: true)
            if PictureListColumn.iconIDs.contains(column.id) {
                Coordinator.fix(tableColumn, width: column.width)
                tableColumn.headerToolTip = column.id == PictureListColumn.flagsID
                    ? "Flagged tags" : "Identified persons"
                // The first click brings marked pictures to the top.
                tableColumn.sortDescriptorPrototype = NSSortDescriptor(key: column.id,
                                                                       ascending: false)
            }
            // Shown once the database has flags (`flagsChanged`).
            tableColumn.isHidden = column.id == PictureListColumn.flagsID
            table.addTableColumn(tableColumn)
        }
        // Before the delegate is set: restoring the order is not a change.
        table.sortDescriptors = handle.sortDescriptors
        let coordinator = context.coordinator
        table.dataSource = coordinator
        table.delegate = coordinator
        table.target = coordinator
        table.doubleAction = #selector(Coordinator.openClicked)
        table.menu = coordinator.makeMenu()
        table.quickLook.urls = { [weak coordinator] in coordinator?.quickLookURLs ?? [] }
        table.openSelection = { [weak coordinator] in coordinator?.openClicked() }
        table.deleteSelection = { [weak coordinator] in coordinator?.deleteSelection() }
        table.showMenu = { [weak coordinator] in coordinator?.showMenuForSelection() }
        table.jump = { [weak coordinator] in
            coordinator?.jump(toEnd: $0, extending: $1)
        }
        table.page = { [weak coordinator] in coordinator?.page(down: $0) }
        coordinator.table = table
        handle.view = table
        handle.coordinator = coordinator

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
        handle.view = coordinator.table
        handle.coordinator = coordinator
        if coordinator.highlightedPersonID != highlightedPersonID {
            coordinator.highlightedPersonID = highlightedPersonID
            coordinator.reloadView()
        }
        coordinator.update(pictures: pictures, selection: selection, flags: flags)
    }

    @MainActor
    public final class Coordinator: PictureListCoordinator, NSTableViewDataSource,
        NSTableViewDelegate {
        weak var table: PictureTableView?
        var highlightedPersonID: Int?

        override var listView: (any PictureListView)? { table }
        override var selectedIndexes: IndexSet { table?.selectedRowIndexes ?? [] }
        override var clickedIndex: Int { table?.clickedRow ?? -1 }
        override func reloadView() { table?.reloadData() }
        override func setSelectedIndexes(_ indexes: IndexSet) {
            table?.selectRowIndexes(indexes, byExtendingSelection: false)
        }
        override func scrollTo(index: Int) { table?.scrollRowToVisible(index) }

        // MARK: Data source and delegate

        public func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?,
                              row: Int) -> NSView? {
            guard let tableColumn,
                  let column = PictureListColumn.all.first(where: {
                      $0.id == tableColumn.identifier.rawValue
                  }) else { return nil }
            if column.id == PictureListColumn.personsID {
                return personsCell(in: tableView, picture: rows[row])
            }
            if column.id == PictureListColumn.flagsID {
                return flagsCell(in: tableView, picture: rows[row])
            }
            let cell = tableView.makeView(withIdentifier: tableColumn.identifier, owner: nil)
                as? NSTextField ?? {
                    let field = NSTextField(labelWithString: "")
                    field.identifier = tableColumn.identifier
                    field.lineBreakMode = column.id == "path" ? .byTruncatingHead : .byTruncatingTail
                    field.usesSingleLineMode = true
                    if column.id == PictureListColumn.tagCountID {
                        field.alignment = .right
                        field.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize,
                                                                weight: .regular)
                    }
                    return field
                }()
            let value = column.value(rows[row], flags)
            // Multi-line descriptions in one row; the tooltip keeps the lines.
            cell.stringValue = value.split(whereSeparator: \.isNewline).joined(separator: " ")
            cell.toolTip = value
            return cell
        }

        /// Stars of the flagged tags of a picture, else nothing.
        private func flagsCell(in tableView: NSTableView, picture: PictureRecord) -> NSView? {
            let flagged = FlaggedTags(picture, flags: flags)
            guard let image = FlagStars.image(for: flagged.slots) else { return nil }
            let identifier = NSUserInterfaceItemIdentifier(PictureListColumn.flagsID)
            let cell = tableView.makeView(withIdentifier: identifier, owner: nil)
                as? NSImageView ?? {
                    let view = NSImageView()
                    view.identifier = identifier
                    view.imageAlignment = .alignLeft
                    return view
                }()
            cell.image = image
            cell.toolTip = flagged.names
            cell.setAccessibilityLabel("Flagged tags: \(flagged.names)")
            return cell
        }

        /// One fixed-width column per slot count; hidden without flags.
        override func flagsChanged(_ flags: [TagFlag]) {
            guard let column = table?.tableColumn(withIdentifier: .init(PictureListColumn.flagsID))
            else { return }
            Self.fix(column, width: FlagStars.width(max(flags.count, 1)) + 4)
            column.isHidden = flags.isEmpty
        }

        static func fix(_ column: NSTableColumn, width: CGFloat) {
            column.minWidth = width
            column.maxWidth = width
            column.width = width
            column.resizingMask = []
        }

        /// Icon of a picture with identified persons, else nothing
        /// (`PersonMark`).
        private func personsCell(in tableView: NSTableView, picture: PictureRecord) -> NSView? {
            guard let mark = PersonMark(picture, highlighting: highlightedPersonID) else {
                return nil
            }
            let identifier = NSUserInterfaceItemIdentifier(PictureListColumn.personsID)
            let cell = tableView.makeView(withIdentifier: identifier, owner: nil)
                as? NSImageView ?? {
                    let view = NSImageView()
                    view.identifier = identifier
                    return view
                }()
            cell.image = NSImage(systemSymbolName: mark.symbolName, accessibilityDescription: nil)
            cell.symbolConfiguration = Self.symbolConfiguration(for: mark)
            cell.contentTintColor = Self.color(of: mark)
            cell.toolTip = mark.toolTip
            cell.setAccessibilityLabel("Identified persons: \(mark.toolTip)")
            return cell
        }

        static func color(of mark: PersonMark) -> NSColor {
            mark.isHighlighted ? .controlAccentColor : .secondaryLabelColor
        }

        /// One color, the person cut out of the circle; with unnamed faces
        /// an orange badge (palette: the badge first).
        static func symbolConfiguration(for mark: PersonMark) -> NSImage.SymbolConfiguration {
            let size = NSImage.SymbolConfiguration(pointSize: 11, weight: .regular)
            guard mark.unnamedFaces > 0 else { return size }
            return size.applying(.init(paletteColors: [.systemOrange, color(of: mark)]))
        }

        // AppKit forbids changing the table from inside its own callbacks
        // ("reentrant operation in its NSTableView delegate"), so the
        // re-sort waits for the next main-loop turn.
        public func tableView(_ tableView: NSTableView,
                              sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            handle.sortDescriptors = tableView.sortDescriptors
            Task { @MainActor [weak self] in self?.resort() }
        }

        public func tableViewSelectionDidChange(_ notification: Notification) {
            viewSelectionChanged()
        }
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

    /// Web links, and local files that are pictures or videos
    /// (`MediaFiles.isOpenableMedia`): a stored path to an app or a script
    /// is never launched.
    static func isOpenable(_ url: URL) -> Bool {
        url.isFileURL ? MediaFiles.isOpenableMedia(url) : ["http", "https"].contains(url.scheme)
    }

    /// Open the pictures in their default apps. Missing files are skipped;
    /// files that are not pictures or videos are refused with an alert.
    public static func open(_ pictures: [PictureRecord]) {
        let urls = urls(pictures)
        for url in urls where isOpenable(url) { NSWorkspace.shared.open(url) }
        refuse(urls.filter {
            !isOpenable($0) && (!$0.isFileURL || FileManager.default.fileExists(atPath: $0.path))
        })
    }

    /// Local files of these pictures that may be opened: existing pictures
    /// and videos (Open With, Quick Look).
    static func openableFiles(_ pictures: [PictureRecord]) -> [URL] {
        urls(pictures).filter { $0.isFileURL && MediaFiles.isOpenableMedia($0) }
    }

    private static func refuse(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let names = urls.prefix(5).map { $0.isFileURL ? $0.path : $0.absoluteString }
        let alert = NSAlert()
        alert.messageText = urls.count == 1 ? "This file was not opened"
                                            : "\(urls.count) files were not opened"
        alert.informativeText = "PicDB opens only pictures and videos, never apps or "
            + "scripts:\n" + names.joined(separator: "\n") + (urls.count > 5 ? "\n…" : "")
        alert.runModal()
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
        let files = openableFiles(pictures)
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

/// The picture list's table: forwards Quick Look panel control and the
/// list keys to the shared handling.
final class PictureTableView: NSTableView, PictureListView {
    /// ⌘↓ and ⌫/⌘⌫ (Finder's open and delete keys).
    var openSelection: () -> Void = {}
    var deleteSelection: () -> Void = {}
    var showMenu: () -> Void = {}
    /// Home/End: to the first (false) or last (true) picture; extending.
    var jump: (Bool, Bool) -> Void = { _, _ in }
    /// Page Down (true) or Up (false), moving the selection along.
    var page: (Bool) -> Void = { _ in }
    let quickLook = QuickLookController()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        quickLook.owner = self
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        quickLook.owner = self
    }

    func itemFrame(at index: Int) -> NSRect? {
        (0..<numberOfRows).contains(index) ? rect(ofRow: index) : nil
    }

    func itemIndexes(in rect: NSRect) -> [Int] {
        let range = rows(in: rect)
        return Array(range.location..<(range.location + range.length))
    }

    override func keyDown(with event: NSEvent) {
        if !handlePictureListKey(event, quickLook: quickLook, open: openSelection,
                                 delete: deleteSelection, jump: jump,
                                 page: page, menu: showMenu) {
            super.keyDown(with: event)
        }
    }

    // MARK: Quick Look panel control (NSResponder)
    // Declared nonisolated by the SDK; AppKit calls them on the main thread.

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { quickLook.begin(panel) }
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { quickLook.end(panel) }
    }
}
