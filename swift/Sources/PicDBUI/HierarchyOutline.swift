// Tag and group outlines on NSOutlineView. A SwiftUI List inserting rows
// (unfolding, searching) makes AppKit log "reentrant operation in its
// NSTableView delegate" from its automatic row heights; this wrapper uses a
// fixed row height and applies all changes outside the view's callbacks.
// Rows are SwiftUI views hosted in the cells.

import AppKit
import SwiftUI

/// A context-menu entry of an outline row.
enum OutlineMenuItem {
    case action(String, enabled: Bool = true, @MainActor () -> Void)
    /// An entry with an image and a checkmark (e.g. the flag color).
    case choice(String, image: NSImage?, checked: Bool, enabled: Bool = true,
                @MainActor () -> Void)
    case submenu(String, [OutlineMenuItem])
    case separator
}

/// A foldable outline of `tree` (already searched or filtered). Folding is
/// kept in `folding`; see `OutlineFolding`. With `selection`, one entry can
/// be selected; `menu`, `onDelete` (⌫) and `onMove` (drag an entry onto
/// another; dragged id, new parent id) are optional.
struct HierarchyOutline<Entry: HierarchyEntry, Row: View>: NSViewRepresentable {
    let tree: [TreeNode<Entry>]
    @Binding var folding: OutlineFolding
    let reduced: Bool
    var selection: Binding<Int?>?
    var menu: ((Entry) -> [OutlineMenuItem])?
    var onDelete: (() -> Void)?
    var onMove: ((Int, Int) -> Void)?
    let row: (TreeNode<Entry>) -> Row

    init(tree: [TreeNode<Entry>], folding: Binding<OutlineFolding>, reduced: Bool,
         selection: Binding<Int?>? = nil,
         menu: ((Entry) -> [OutlineMenuItem])? = nil,
         onDelete: (() -> Void)? = nil,
         onMove: ((Int, Int) -> Void)? = nil,
         @ViewBuilder row: @escaping (TreeNode<Entry>) -> Row) {
        self.tree = tree
        _folding = folding
        self.reduced = reduced
        self.selection = selection
        self.menu = menu
        self.onDelete = onDelete
        self.onMove = onMove
        self.row = row
    }

    func makeCoordinator() -> OutlineCoordinator { OutlineCoordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let outline = OutlineKeyView()
        let column = NSTableColumn(identifier: OutlineCoordinator.column)
        column.resizingMask = .autoresizingMask
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.style = .plain
        outline.usesAlternatingRowBackgroundColors = true
        outline.usesAutomaticRowHeights = false
        outline.rowHeight = 24
        outline.indentationPerLevel = 14
        outline.autoresizesOutlineColumn = false
        outline.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        outline.allowsEmptySelection = true
        outline.dataSource = context.coordinator
        outline.delegate = context.coordinator
        outline.menu = context.coordinator.makeMenu()
        outline.registerForDraggedTypes([.string])
        outline.setDraggingSourceOperationMask(.move, forLocal: true)
        outline.deleteSelection = { [weak coordinator = context.coordinator] in
            coordinator?.onDelete?()
        }
        context.coordinator.outline = outline

        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        var nodes: [Int: TreeNode<Entry>] = [:]
        func shape(_ node: TreeNode<Entry>) -> OutlineShape {
            nodes[node.id] = node
            return OutlineShape(id: node.id, children: node.children?.map(shape) ?? [])
        }
        let shapes = tree.map(shape)
        let coordinator = context.coordinator
        let (folding, reduced, binding, row) = (folding, reduced, $folding, row)
        coordinator.content = { id in nodes[id].map { AnyView(row($0)) } ?? AnyView(EmptyView()) }
        coordinator.isOpen = { folding.isOpen($0, reduced: reduced) }
        coordinator.setOpen = { ids, open in binding.set(ids, open: open, reduced: reduced) }
        coordinator.selection = selection
        coordinator.menuItems = menu.map { menu in
            { id in nodes[id].map { menu($0.entry) } ?? [] }
        }
        coordinator.onDelete = onDelete
        coordinator.onMove = onMove
        coordinator.update(shapes, selected: selection?.wrappedValue)
    }
}

/// The structure of a tree, without the entries.
struct OutlineShape: Equatable {
    let id: Int
    let children: [OutlineShape]
}

@MainActor
final class OutlineCoordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate,
    NSMenuDelegate {
    static let column = NSUserInterfaceItemIdentifier("entry")
    static let cell = NSUserInterfaceItemIdentifier("entryCell")

    /// Outline item; reference identity is what NSOutlineView tracks.
    final class Item {
        let id: Int
        var children: [Item] = []
        weak var parent: Item?
        init(id: Int) { self.id = id }
    }

    weak var outline: OutlineKeyView?
    var content: (Int) -> AnyView = { _ in AnyView(EmptyView()) }
    var isOpen: (Int) -> Bool = { _ in false }
    var setOpen: (Set<Int>, Bool) -> Void = { _, _ in }
    var selection: Binding<Int?>?
    var menuItems: ((Int) -> [OutlineMenuItem])?
    var onDelete: (() -> Void)?
    var onMove: ((Int, Int) -> Void)?

    private var shapes: [OutlineShape]?
    private var roots: [Item] = []
    private var items: [Int: Item] = [:]
    /// Set while this class changes the outline, so the delegate callbacks
    /// it causes are not taken for user actions.
    private var applying = false

    // MARK: Updates from SwiftUI

    func update(_ shapes: [OutlineShape], selected: Int?) {
        guard let outline else { return }
        applying = true
        defer { applying = false }
        if shapes != self.shapes {
            self.shapes = shapes
            rebuild(shapes)
            outline.reloadData()
        } else {
            refreshVisibleCells()
        }
        applyFolding(roots)
        applySelection(selected)
    }

    private func rebuild(_ shapes: [OutlineShape]) {
        var old = items
        items = [:]
        func make(_ shape: OutlineShape, parent: Item?) -> Item {
            let item = old.removeValue(forKey: shape.id) ?? Item(id: shape.id)
            item.parent = parent
            items[shape.id] = item
            item.children = shape.children.map { make($0, parent: item) }
            return item
        }
        roots = shapes.map { make($0, parent: nil) }
    }

    /// Content changes (check marks, names) without a structural change.
    private func refreshVisibleCells() {
        guard let outline else { return }
        let rows = outline.rows(in: outline.visibleRect)
        for row in rows.location..<(rows.location + rows.length) {
            guard let item = outline.item(atRow: row) as? Item,
                  let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: false)
                    as? HostingCell else { continue }
            cell.show(content(item.id))
        }
    }

    private func applyFolding(_ level: [Item]) {
        guard let outline else { return }
        for item in level where !item.children.isEmpty {
            if isOpen(item.id) {
                if !outline.isItemExpanded(item) { outline.expandItem(item) }
                applyFolding(item.children)
            } else if outline.isItemExpanded(item) {
                // With the children: NSOutlineView would reopen them with
                // the entry, although they are folded here.
                outline.collapseItem(item, collapseChildren: true)
            }
        }
    }

    private func applySelection(_ id: Int?) {
        guard let outline, selection != nil else { return }
        let row = id.flatMap { items[$0] }.map { outline.row(forItem: $0) } ?? -1
        guard outline.selectedRow != row else { return }
        if row >= 0 {
            outline.selectRowIndexes([row], byExtendingSelection: false)
            outline.scrollRowToVisible(row)
        } else {
            outline.deselectAll(nil)
        }
    }

    // MARK: Data source

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? Item)?.children.count ?? roots.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        (item as? Item)?.children[index] ?? roots[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        !((item as? Item)?.children.isEmpty ?? true)
    }

    // MARK: Cells

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?,
                     item: Any) -> NSView? {
        guard let item = item as? Item else { return nil }
        let cell = outlineView.makeView(withIdentifier: Self.cell, owner: nil) as? HostingCell
            ?? HostingCell(identifier: Self.cell)
        // Selectable rows are clicked to select them; the others hold
        // controls (checkboxes, include/exclude) that need the clicks.
        cell.takesClicks = selection == nil
        cell.show(content(item.id))
        return cell
    }

    // MARK: Folding by the user (click, ⌥-click, ← →)

    func outlineViewItemDidExpand(_ notification: Notification) {
        folded(notification, open: true)
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        folded(notification, open: false)
        // Keep the selection visible: select the folded entry instead.
        guard !applying, let item = notification.userInfo?["NSObject"] as? Item,
              let selection, let selected = selection.wrappedValue,
              isDescendant(items[selected], of: item) else { return }
        Task { @MainActor in selection.wrappedValue = item.id }
    }

    private func folded(_ notification: Notification, open: Bool) {
        guard !applying, let item = notification.userInfo?["NSObject"] as? Item else { return }
        // ⌥ folds the whole subtree, as NSOutlineView itself does.
        let ids = NSEvent.modifierFlags.contains(.option) ? subtreeBranches(item) : [item.id]
        setOpen(ids, open)
    }

    private func subtreeBranches(_ item: Item) -> Set<Int> {
        guard !item.children.isEmpty else { return [] }
        return item.children.reduce(into: [item.id]) { $0.formUnion(subtreeBranches($1)) }
    }

    private func isDescendant(_ item: Item?, of ancestor: Item) -> Bool {
        var current = item?.parent
        while let parent = current {
            if parent === ancestor { return true }
            current = parent.parent
        }
        return false
    }

    // MARK: Selection

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        selection != nil
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !applying, let outline, let selection else { return }
        let id = (outline.item(atRow: outline.selectedRow) as? Item)?.id
        // Written on the next turn: changing SwiftUI state here would
        // update the outline inside its own callback.
        Task { @MainActor in
            if selection.wrappedValue != id { selection.wrappedValue = id }
        }
    }

    // MARK: Drag and drop (move an entry under another)

    func outlineView(_ outlineView: NSOutlineView,
                     pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard onMove != nil, let item = item as? Item else { return nil }
        return String(item.id) as NSString
    }

    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo,
                     proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        guard onMove != nil, let target = item as? Item,
              index == NSOutlineViewDropOnItemIndex,
              let dragged = draggedID(info), let source = items[dragged],
              source !== target, source.parent !== target,
              !isDescendant(target, of: source) else { return [] }
        return .move
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo,
                     item: Any?, childIndex index: Int) -> Bool {
        guard let onMove, let target = item as? Item, let dragged = draggedID(info)
        else { return false }
        Task { @MainActor in onMove(dragged, target.id) }
        return true
    }

    private func draggedID(_ info: NSDraggingInfo) -> Int? {
        info.draggingPasteboard.string(forType: .string).flatMap(Int.init)
    }

    // MARK: Context menu

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        return menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let outline, let menuItems,
              let item = outline.item(atRow: outline.clickedRow) as? Item else { return }
        add(menuItems(item.id), to: menu)
    }

    private func add(_ entries: [OutlineMenuItem], to menu: NSMenu) {
        menu.autoenablesItems = false
        for entry in entries {
            switch entry {
            case .separator:
                menu.addItem(.separator())
            case .action(let title, let enabled, let action):
                menu.addItem(item(title, enabled: enabled, action))
            case .choice(let title, let image, let checked, let enabled, let action):
                let menuItem = item(title, enabled: enabled, action)
                menuItem.image = image
                menuItem.state = checked ? .on : .off
                menu.addItem(menuItem)
            case .submenu(let title, let children):
                let menuItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                let submenu = NSMenu(title: title)
                add(children, to: submenu)
                menuItem.submenu = submenu
                menu.addItem(menuItem)
            }
        }
    }

    private func item(_ title: String, enabled: Bool, _ action: @escaping @MainActor () -> Void)
        -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: #selector(menuClicked(_:)),
                                  keyEquivalent: "")
        menuItem.target = self
        menuItem.isEnabled = enabled
        menuItem.representedObject = MenuAction(action)
        return menuItem
    }

    @objc private func menuClicked(_ sender: NSMenuItem) {
        (sender.representedObject as? MenuAction)?.action()
    }

    private final class MenuAction {
        let action: @MainActor () -> Void
        init(_ action: @escaping @MainActor () -> Void) { self.action = action }
    }
}

/// The outline with Finder's delete keys (⌫, ⌘⌫, ⌦).
final class OutlineKeyView: NSOutlineView {
    var deleteSelection: () -> Void = {}

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        switch (event.specialKey, modifiers) {
        case (.delete?, []), (.delete?, .command), (.deleteForward?, []):
            if selectedRow >= 0 { deleteSelection() } else { super.keyDown(with: event) }
        default:
            super.keyDown(with: event)
        }
    }
}

/// A cell showing a SwiftUI row.
final class HostingCell: NSTableCellView {
    private let host = RowHostingView(rootView: AnyView(EmptyView()))

    /// Whether clicks go to the row's controls (checkboxes) instead of
    /// selecting the row.
    var takesClicks: Bool {
        get { host.takesClicks }
        set { host.takesClicks = newValue }
    }

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        host.sizingOptions = []
        host.translatesAutoresizingMaskIntoConstraints = false
        addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            host.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            // The full row height: without intrinsic size (sizingOptions
            // []) a centered host would be 0 high and miss every click.
            host.topAnchor.constraint(equalTo: topAnchor),
            host.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(_ view: AnyView) {
        host.rootView = AnyView(view.frame(maxWidth: .infinity, alignment: .leading))
    }
}

/// NSTableView passes mouse clicks on to a cell's views only if they accept
/// them here; by default only NSControls do, so SwiftUI buttons in a row
/// would never be clicked.
final class RowHostingView: NSHostingView<AnyView> {
    var takesClicks = false

    override func validateProposedFirstResponder(_ responder: NSResponder,
                                                 for event: NSEvent?) -> Bool {
        takesClicks || super.validateProposedFirstResponder(responder, for: event)
    }
}
