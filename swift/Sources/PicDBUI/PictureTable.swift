// Picture list on NSTableView (assessment §9.3: SwiftUI Table was 2–3x
// slower). Columns as in the Python picture tree plus tags.

import AppKit
import PicDBCore
import SwiftUI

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

public struct PictureTable: NSViewRepresentable {
    let pictures: [PictureRecord]
    @Binding var selection: Set<Int>
    var actions = PictureTableActions()

    public init(pictures: [PictureRecord], selection: Binding<Set<Int>>,
                actions: PictureTableActions = PictureTableActions()) {
        self.pictures = pictures
        _selection = selection
        self.actions = actions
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
        Column(id: "tags", title: "Tags", width: 240) {
            $0.tags.map(\.identifier).sorted().joined(separator: ", ")
        },
    ]

    public func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    public func makeNSView(context: Context) -> NSScrollView {
        let table = NSTableView()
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
        context.coordinator.table = table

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
        weak var table: NSTableView?
        private var source: [PictureRecord] = []
        private var rows: [PictureRecord] = []
        private var applyingSelection = false

        init(selection: Binding<Set<Int>>) { self.selection = selection }

        func update(pictures: [PictureRecord], selection ids: Set<Int>) {
            guard let table else { return }
            // Reload when content changed (ids, or edited fields).
            if pictures != source || !zip(pictures, source).allSatisfy(Self.sameContent) {
                source = pictures
                rows = sorted(pictures, by: table.sortDescriptors)
                table.reloadData()
            }
            let current = Set(table.selectedRowIndexes.compactMap { index in
                rows.indices.contains(index) ? rows[index].id : nil
            })
            if current != ids { select(ids) }
        }

        private static func sameContent(_ a: PictureRecord, _ b: PictureRecord) -> Bool {
            a.identifier == b.identifier && a.path == b.path && a.description == b.description
                && a.tags.map(\.id) == b.tags.map(\.id)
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
            for item in menu.items { item.target = self }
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

        @objc func hashClicked() {
            selectClickedRow()
            let action = actions.recalculateHash
            Task { @MainActor in action?() }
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
