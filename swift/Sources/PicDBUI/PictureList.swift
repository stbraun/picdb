// Shared behaviour of the two picture list views, the table
// (PictureTable.swift) and the thumbnails (PictureGrid.swift): selection
// synchronised with the model, sort order, context menu, Quick Look and keys.
// Both views offer the same functions; only the presentation differs.

import AppKit
import PicDBCore
import Quartz
import SwiftUI

/// How the picture list is shown.
public enum PictureListMode: String, CaseIterable, Sendable {
    case table, thumbnails

    var title: String {
        switch self {
        case .table: "Table"
        case .thumbnails: "Thumbnails"
        }
    }

    var symbol: String {
        switch self {
        case .table: "list.bullet"
        case .thumbnails: "square.grid.2x2"
        }
    }
}

/// Table/thumbnails switch, with the thumbnail size slider while thumbnails
/// show. Above the picture list and the tag and group pictures.
struct PictureListModeControls: View {
    @Binding var mode: PictureListMode
    @Binding var thumbnailSize: Double

    var body: some View {
        HStack {
            if mode == .thumbnails {
                Slider(value: $thumbnailSize, in: 64...256) {
                    Text("Thumbnail size")
                } minimumValueLabel: {
                    Image(systemName: "photo").imageScale(.small)
                } maximumValueLabel: {
                    Image(systemName: "photo").imageScale(.large)
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 120)
                .help("Thumbnail size")
            }
            Picker("View", selection: $mode) {
                ForEach(PictureListMode.allCases, id: \.self) { mode in
                    Image(systemName: mode.symbol)
                        .help("Show as \(mode.title.lowercased())")
                        .tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
    }
}

/// Optional context-menu actions on the selection.
public struct PictureListActions {
    public var delete: (@MainActor () -> Void)?
    public var recalculateHash: (@MainActor () -> Void)?
    /// Unify Numbering… of the selected files.
    public var unifyNumbering: (@MainActor () -> Void)?
    /// Change Paths… of the selected pictures.
    public var changePaths: (@MainActor () -> Void)?
    /// Find Person… for one picture.
    public var findPerson: (@MainActor (PictureRecord) -> Void)?
    /// Confirm or reject the listed person.
    public var personActions: [PersonAction] = []
    /// Show in Picture List (Tags, Groups and Persons tabs).
    public var showInPictureList: (@MainActor () -> Void)?

    public struct PersonAction {
        var title: String
        var applies: @MainActor ([PictureRecord]) -> Bool
        var action: @MainActor () -> Void
    }

    public init(delete: (@MainActor () -> Void)? = nil,
                recalculateHash: (@MainActor () -> Void)? = nil,
                unifyNumbering: (@MainActor () -> Void)? = nil,
                changePaths: (@MainActor () -> Void)? = nil,
                findPerson: (@MainActor (PictureRecord) -> Void)? = nil,
                personActions: [PersonAction] = [],
                showInPictureList: (@MainActor () -> Void)? = nil) {
        self.delete = delete
        self.recalculateHash = recalculateHash
        self.unifyNumbering = unifyNumbering
        self.changePaths = changePaths
        self.findPerson = findPerson
        self.personActions = personActions
        self.showInPictureList = showInPictureList
    }
}

/// Lets the owner reach the current list view (Quick Look from the menu
/// bar) and keeps the sort order when switching between table and
/// thumbnails.
@MainActor final class PictureListHandle {
    weak var view: (any PictureListView)?
    weak var coordinator: PictureListCoordinator?
    /// The table's column sort; the thumbnails use the same order.
    var sortDescriptors: [NSSortDescriptor] = []
    init() {}
}

/// An AppKit view showing the picture list.
@MainActor protocol PictureListView: NSView {
    var quickLook: QuickLookController { get }
    /// Frame of a row or thumbnail in view coordinates.
    func itemFrame(at index: Int) -> NSRect?
    /// Rows or thumbnails intersecting `rect`.
    func itemIndexes(in rect: NSRect) -> [Int]
}

extension PictureListView {
    func showQuickLook() { quickLook.show() }

    /// Scroll by the visible height, keeping a small overlap. Returns the
    /// distance scrolled (negative upwards), 0 at the start or end.
    func scrollPage(down: Bool) -> CGFloat {
        guard let scroll = enclosingScrollView else { return 0 }
        let clip = scroll.contentView
        let bounds = clip.bounds
        let step = max(bounds.height - scroll.verticalPageScroll, bounds.height / 2)
        // Both list views are flipped: y grows downwards. The clip view
        // knows the limits, including content insets (the table header).
        var target = bounds
        target.origin.y += down ? step : -step
        let origin = clip.constrainBoundsRect(target).origin
        guard origin.y != bounds.origin.y else { return 0 }
        clip.scroll(to: origin)
        scroll.reflectScrolledClipView(clip)
        let start = bounds.origin.y
        return clip.bounds.origin.y - start
    }
}

/// The person icon of a table row: shown for pictures with identified
/// persons, in the accent color when one of them is the listed person, with
/// an orange question-mark badge when other faces are not named yet.
struct PersonMark: Equatable {
    /// The listed person is identified in the picture.
    let isHighlighted: Bool
    /// Faces nobody named yet.
    let unnamedFaces: Int
    let names: [String]

    /// nil: no identified person, no icon.
    init?(_ picture: PictureRecord, highlighting personID: Int?) {
        guard !picture.personNames.isEmpty else { return nil }
        isHighlighted = personID.map(picture.personIDs.contains) ?? false
        unnamedFaces = picture.unnamedFaces
        names = picture.personNames
    }

    var symbolName: String {
        unnamedFaces > 0 ? "person.crop.circle.fill.badge.questionmark"
            : "person.crop.circle.fill"
    }

    var toolTip: String {
        var text = names.joined(separator: ", ")
        if unnamedFaces > 0 {
            text += unnamedFaces == 1 ? "\n1 more face not named"
                : "\n\(unnamedFaces) more faces not named"
        }
        return text
    }
}

/// Columns of the table; the first sort descriptor's key names one.
struct PictureListColumn: Sendable {
    let id: String
    let title: String
    let width: CGFloat
    /// The value to sort by; the flags of the database for the stars.
    let value: @Sendable (PictureRecord, [TagFlag]) -> String

    /// Shows stars for flagged tags (`TagFlag.slots`); hidden without flags.
    static let flagsID = "flags"
    /// Shows an icon, with the names as its tooltip.
    static let personsID = "persons"
    /// Number of tags, right-aligned.
    static let tagCountID = "tagCount"

    static let all: [PictureListColumn] = [
        PictureListColumn(id: flagsID, title: "", width: FlagStars.width(1)) { picture, flags in
            // "1" per set slot: descending brings the first flag to the top.
            TagFlag.slots(flags, for: Set(picture.tags.map(\.id)))
                .map { $0 == nil ? "0" : "1" }.joined()
        },
        PictureListColumn(id: personsID, title: "", width: 20) { picture, _ in
            picture.personNames.joined(separator: ", ")
        },
        PictureListColumn(id: "identifier", title: "Identifier", width: 180) { picture, _ in
            picture.identifier
        },
        // All assigned tags, implied ancestors included; numbers sort
        // numerically (localizedStandardCompare).
        PictureListColumn(id: tagCountID, title: "Tags", width: 40) { picture, _ in
            String(picture.tags.count)
        },
        PictureListColumn(id: "path", title: "Path", width: 420) { picture, _ in picture.path },
        PictureListColumn(id: "description", title: "Description", width: 220) { picture, _ in
            picture.description ?? ""
        },
    ]

    /// Columns with an icon instead of text: fixed width, flagged or
    /// identified pictures first on the first click.
    static let iconIDs: Set<String> = [flagsID, personsID]

    static func sorted(_ pictures: [PictureRecord], by descriptors: [NSSortDescriptor],
                       flags: [TagFlag] = []) -> [PictureRecord] {
        guard let descriptor = descriptors.first, let key = descriptor.key,
              let column = all.first(where: { $0.id == key })
        else { return pictures }  // repository order: path, code-point order
        // Pictures with equal values keep their order in both directions.
        let wanted: ComparisonResult = descriptor.ascending ? .orderedAscending : .orderedDescending
        return pictures.sorted {
            column.value($0, flags).localizedStandardCompare(column.value($1, flags)) == wanted
        }
    }
}

/// Coordinator logic common to table and thumbnails. Subclasses connect it
/// to their view through the hooks at the top.
@MainActor
public class PictureListCoordinator: NSObject, NSMenuDelegate {
    var selection: Binding<Set<Int>>
    var actions = PictureListActions()
    let handle: PictureListHandle
    private var source: [PictureRecord] = []
    /// Flags of the database: stars, and the order of the stars column.
    private(set) var flags: [TagFlag] = []
    private(set) var rows: [PictureRecord] = []
    private var applyingSelection = false

    init(selection: Binding<Set<Int>>, handle: PictureListHandle) {
        self.selection = selection
        self.handle = handle
    }

    // MARK: Hooks for the view

    var listView: (any PictureListView)? { nil }
    /// Row indexes selected in the view.
    var selectedIndexes: IndexSet { [] }
    /// The row a context menu was opened on, or -1.
    var clickedIndex: Int { -1 }
    func reloadView() {}
    /// Select rows without reporting it back as a user change.
    func setSelectedIndexes(_ indexes: IndexSet) {}
    func scrollTo(index: Int) {}
    /// The context menu closed.
    func menuClosed() {}
    /// The flags of the database changed (before the reload).
    func flagsChanged(_ flags: [TagFlag]) {}

    // MARK: Content and selection

    func update(pictures: [PictureRecord], selection ids: Set<Int>, flags: [TagFlag] = []) {
        // Reload when content changed (value equality covers edits).
        if pictures != source || flags != self.flags {
            if flags != self.flags { flagsChanged(flags) }
            source = pictures
            self.flags = flags
            rows = PictureListColumn.sorted(pictures, by: handle.sortDescriptors, flags: flags)
            reloadView()
        }
        if selectedIDs != ids { select(ids) }
    }

    /// Re-sort after the sort order changed, keeping the selection.
    func resort() {
        let ids = selection.wrappedValue
        rows = PictureListColumn.sorted(source, by: handle.sortDescriptors, flags: flags)
        reloadView()
        select(ids)
    }

    /// The picture to select once `ids` have left the list, in the order
    /// shown: the first remaining one after the first of them, else the
    /// last one before it. nil when none of them is listed or nothing
    /// remains.
    func neighbor(afterRemoving ids: Set<Int>) -> Int? {
        Self.neighbor(afterRemoving: ids, in: rows)
    }

    static func neighbor(afterRemoving ids: Set<Int>, in rows: [PictureRecord]) -> Int? {
        guard let first = rows.firstIndex(where: { ids.contains($0.id) }) else { return nil }
        return (rows[first...].first { !ids.contains($0.id) } ?? rows[..<first].last)?.id
    }

    private var selectedIDs: Set<Int> {
        Set(selectedIndexes.compactMap { rows.indices.contains($0) ? rows[$0].id : nil })
    }

    func select(_ ids: Set<Int>) {
        let indexes = IndexSet(rows.indices.filter { ids.contains(rows[$0].id) })
        applyingSelection = true
        setSelectedIndexes(indexes)
        applyingSelection = false
        if let first = indexes.first { scrollTo(index: first) }
    }

    /// The user changed the selection in the view. AppKit forbids changing
    /// the view from inside its own callbacks, so the model learns about it
    /// on the next main-loop turn.
    func viewSelectionChanged() {
        guard !applyingSelection else { return }
        let ids = selectedIDs
        listView?.quickLook.selectionChanged()
        Task { @MainActor [weak self] in
            guard let self, ids != selection.wrappedValue else { return }
            selection.wrappedValue = ids
        }
    }

    /// Local files of the selection that exist, in row order.
    var quickLookURLs: [URL] {
        PictureActions.openableFiles(selectedIndexes.compactMap {
            rows.indices.contains($0) ? rows[$0] : nil
        })
    }

    /// The clicked row if it is outside the selection, else the selection.
    var actionPictures: [PictureRecord] {
        let clicked = clickedIndex
        let selected = selectedIndexes
        if clicked >= 0, !selected.contains(clicked) {
            return rows.indices.contains(clicked) ? [rows[clicked]] : []
        }
        return selected.compactMap { rows.indices.contains($0) ? rows[$0] : nil }
    }

    /// Go to Picture List (⌥⌘F), and after Load Pictures: keyboard focus
    /// to the list; without a selection the first picture (top left in the
    /// thumbnails) is selected, else the selection is scrolled into view.
    func focus() {
        guard let view = listView else { return }
        view.window?.makeFirstResponder(view)
        if let first = selectedIndexes.first {
            scrollTo(index: first)
        } else if !rows.isEmpty {
            jump(toEnd: false, extending: false)
        }
    }

    /// Home/End (⌥↑/⌥↓): select the first or last picture and scroll to
    /// it; with ⇧, extend the selection to there.
    func jump(toEnd: Bool, extending: Bool) {
        guard !rows.isEmpty else { return NSSound.beep() }
        let target = toEnd ? rows.count - 1 : 0
        var indexes: IndexSet = [target]
        let current = selectedIndexes
        if extending, let anchor = toEnd ? current.first : current.last {
            indexes = IndexSet(integersIn: min(anchor, target)...max(anchor, target))
        }
        applyingSelection = true
        setSelectedIndexes(indexes)
        applyingSelection = false
        scrollTo(index: target)
        viewSelectionChanged()
    }

    /// Page Down/Up, ⌃F/⌃B: scroll one page and move the selection along,
    /// so it stays at the same place on screen (Finder's list view). Without
    /// a visible selection the first visible picture is the starting point;
    /// at the start or end of the list the first or last picture is selected.
    func page(down: Bool) {
        guard let view = listView, !rows.isEmpty else { return NSSound.beep() }
        func center(_ frame: NSRect) -> NSPoint { NSPoint(x: frame.midX, y: frame.midY) }
        let before = view.visibleRect
        let current = selectedIndexes
        let lead = down ? current.last : current.first
        let reference: NSPoint
        if let lead, let frame = view.itemFrame(at: lead), before.intersects(frame) {
            reference = center(frame)
        } else if let first = view.itemIndexes(in: before).min(),
                  let frame = view.itemFrame(at: first) {
            reference = center(frame)
        } else {
            reference = NSPoint(x: before.midX, y: before.midY)
        }
        let distance = view.scrollPage(down: down)
        var target: Int
        if distance == 0 {
            target = down ? rows.count - 1 : 0
            if current == [target] { return NSSound.beep() }
        } else {
            // The picture now under the reference point, or the nearest one.
            let point = NSPoint(x: reference.x, y: reference.y + distance)
            let candidates = view.itemIndexes(in: view.visibleRect)
            target = candidates.min { a, b in
                distanceSquared(view.itemFrame(at: a), point)
                    < distanceSquared(view.itemFrame(at: b), point)
            } ?? (down ? rows.count - 1 : 0)
        }
        // Scrolled only a little at the end: never leave the selection
        // where it was.
        if current == [target] { target = down ? rows.count - 1 : 0 }
        applyingSelection = true
        setSelectedIndexes([target])
        applyingSelection = false
        scrollTo(index: target)
        viewSelectionChanged()
    }

    private func distanceSquared(_ frame: NSRect?, _ point: NSPoint) -> CGFloat {
        guard let frame else { return .greatestFiniteMagnitude }
        let dx = frame.midX - point.x, dy = frame.midY - point.y
        return dx * dx + dy * dy
    }

    /// Context-menu actions apply to the selection; a right-click outside
    /// it selects the clicked row first, as in Finder.
    func selectClickedRow() {
        let clicked = clickedIndex
        guard clicked >= 0, !selectedIndexes.contains(clicked),
              rows.indices.contains(clicked) else { return }
        applyingSelection = true
        setSelectedIndexes([clicked])
        applyingSelection = false
        selection.wrappedValue = [rows[clicked].id]
    }

    // MARK: Context menu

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
        if actions.showInPictureList != nil {
            menu.addItem(.separator())
            menu.addItem(withTitle: "Show in Picture List", action: #selector(showInListClicked),
                         keyEquivalent: "")
        }
        let targets = actionPictures
        let canFind = actions.findPerson != nil && targets.count == 1
            && FaceRecognition.canSearch(targets[0].path)
        let personActions = actions.personActions.filter { $0.applies(targets) }
        if canFind || !personActions.isEmpty { menu.addItem(.separator()) }
        if canFind {
            menu.addItem(withTitle: "Find Person…", action: #selector(findPersonClicked),
                         keyEquivalent: "")
        }
        for action in personActions {
            menu.addItem(withTitle: action.title, action: #selector(personActionClicked(_:)),
                         keyEquivalent: "").representedObject = action
        }
        if actions.recalculateHash != nil || actions.unifyNumbering != nil
            || actions.changePaths != nil || actions.delete != nil {
            menu.addItem(.separator())
        }
        if actions.recalculateHash != nil {
            menu.addItem(withTitle: "Recalculate Hash", action: #selector(hashClicked),
                         keyEquivalent: "")
        }
        if actions.unifyNumbering != nil {
            menu.addItem(withTitle: "Unify Numbering…", action: #selector(numberingClicked),
                         keyEquivalent: "")
        }
        if actions.changePaths != nil {
            menu.addItem(withTitle: "Change Paths…", action: #selector(changePathsClicked),
                         keyEquivalent: "")
        }
        if actions.delete != nil {
            menu.addItem(withTitle: "Delete…", action: #selector(deleteClicked),
                         keyEquivalent: "")
        }
        for item in menu.items where item.submenu == nil { item.target = self }
    }

    public func menuDidClose(_ menu: NSMenu) { menuClosed() }

    /// "Open With" submenu: default app first, then the other registered
    /// apps by name, then "Other…". Disabled without existing local files.
    private func openWithItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Open With", action: nil, keyEquivalent: "")
        let files = PictureActions.openableFiles(actionPictures)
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

    @objc func quickLookClicked() {
        selectClickedRow()
        listView?.showQuickLook()
    }

    @objc func hashClicked() {
        selectClickedRow()
        let action = actions.recalculateHash
        Task { @MainActor in action?() }
    }

    @objc func numberingClicked() {
        selectClickedRow()
        let action = actions.unifyNumbering
        Task { @MainActor in action?() }
    }

    @objc func changePathsClicked() {
        selectClickedRow()
        let action = actions.changePaths
        Task { @MainActor in action?() }
    }

    @objc func showInListClicked() {
        selectClickedRow()
        let action = actions.showInPictureList
        Task { @MainActor in action?() }
    }

    @objc func findPersonClicked() {
        guard let picture = actionPictures.first, let action = actions.findPerson else { return }
        selectClickedRow()
        Task { @MainActor in action(picture) }
    }

    @objc func personActionClicked(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? PictureListActions.PersonAction
        else { return }
        selectClickedRow()
        Task { @MainActor in action.action() }
    }

    /// ⌃Return in the list: the context menu at the first selected picture,
    /// for the selection.
    func showMenuForSelection() {
        guard let view = listView, let menu = view.menu, let first = selectedIndexes.first
        else { return NSSound.beep() }
        scrollTo(index: first)
        guard let frame = view.itemFrame(at: first) else { return NSSound.beep() }
        // Near the start of a table row; in the middle of a thumbnail.
        let point = NSPoint(x: frame.minX + min(frame.width / 2, 40), y: frame.midY)
        menu.popUp(positioning: nil, at: point, in: view)
    }

    /// ⌫ in the list.
    func deleteSelection() {
        guard !selectedIndexes.isEmpty, let action = actions.delete
        else { return NSSound.beep() }
        Task { @MainActor in action() }
    }

    @objc func deleteClicked() {
        selectClickedRow()
        let action = actions.delete
        Task { @MainActor in action?() }
    }

    @objc func openClicked() { PictureActions.open(actionPictures) }
    @objc func revealClicked() { PictureActions.revealInFinder(actionPictures) }
    @objc func copyPathClicked() { PictureActions.copyPaths(actionPictures) }
}

/// Keys of the picture list, as in Finder: Space toggles Quick Look, ⌘↓
/// opens, ⌫/⌘⌫/⌦ delete; Home/End and ⌥↑/⌥↓ jump to the first or last
/// picture (with ⇧ extending the selection); Page Down/Up and ⌃F/⌃B
/// scroll one page and move the selection along; ⌃Return opens the context
/// menu at the selection. Returns whether the key was handled.
@MainActor
func handlePictureListKey(_ event: NSEvent, quickLook: QuickLookController,
                          open: () -> Void, delete: () -> Void,
                          jump: (_ toEnd: Bool, _ extending: Bool) -> Void,
                          page: (_ down: Bool) -> Void, menu: () -> Void) -> Bool {
    let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
    switch (event.specialKey, modifiers) {
    case (.pageDown?, []):
        page(true)
    case (nil, .control) where event.charactersIgnoringModifiers == "f":
        page(true)
    case (.pageUp?, []):
        page(false)
    case (nil, .control) where event.charactersIgnoringModifiers == "b":
        page(false)
    case (.home?, []), (.home?, .shift), (.upArrow?, .option), (.upArrow?, [.option, .shift]):
        jump(false, modifiers.contains(.shift))
    case (.end?, []), (.end?, .shift), (.downArrow?, .option), (.downArrow?, [.option, .shift]):
        jump(true, modifiers.contains(.shift))
    case (nil, []) where event.charactersIgnoringModifiers == " ":
        quickLook.toggle()
    case (.downArrow?, .command):
        open()
    case (.delete?, []), (.delete?, .command), (.deleteForward?, []):
        delete()
    case (.carriageReturn?, .control), (.enter?, .control):
        menu()
    default:
        return false
    }
    return true
}

/// Controls the Quick Look panel for a list view's selected files (context
/// menu, Space; arrow keys move on while it is open). The view forwards the
/// panel-control responder methods to it.
@MainActor
final class QuickLookController: NSObject, @preconcurrency QLPreviewPanelDataSource,
    @preconcurrency QLPreviewPanelDelegate {
    weak var owner: NSView?
    /// Files to preview, asked when the panel opens or the selection changes.
    var urls: () -> [URL] = { [] }
    private var previewURLs: [URL] = []

    private var panelIsOurs: Bool {
        QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible
            && QLPreviewPanel.shared().dataSource === self
    }

    func show() {
        guard !urls().isEmpty else {
            NSSound.beep()  // nothing local to show (missing or remote files)
            return
        }
        owner?.window?.makeFirstResponder(owner)
        QLPreviewPanel.shared().makeKeyAndOrderFront(nil)
    }

    func toggle() {
        if panelIsOurs { QLPreviewPanel.shared().orderOut(nil) } else { show() }
    }

    func selectionChanged() {
        guard panelIsOurs else { return }
        previewURLs = urls()
        QLPreviewPanel.shared().reloadData()
    }

    func begin(_ panel: QLPreviewPanel) {
        previewURLs = urls()
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
    }

    func end(_ panel: QLPreviewPanel) {
        panel.dataSource = nil
        panel.delegate = nil
        previewURLs = []
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { previewURLs.count }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        previewURLs[index] as NSURL
    }

    /// Arrow keys in the panel move the list selection, as in Finder.
    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard event.type == .keyDown, let key = event.specialKey,
              [.upArrow, .downArrow, .leftArrow, .rightArrow, .home, .end].contains(key),
              let owner else { return false }
        owner.keyDown(with: event)
        return true
    }
}
