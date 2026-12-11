// Picture list as thumbnails on NSCollectionView. Same rows, order,
// selection, context menu, Quick Look and keys as the table
// (PictureList.swift); thumbnails come from Quick Look, so images, PSDs and
// videos all get one.

import AppKit
import PicDBCore
import Quartz
import QuickLookThumbnailing
import SwiftUI

public struct PictureGrid: NSViewRepresentable {
    let pictures: [PictureRecord]
    @Binding var selection: Set<Int>
    var actions = PictureListActions()
    let handle: PictureListHandle
    /// Edge length of the thumbnail square in points.
    var thumbnailSize: CGFloat = 128
    /// Flags of the database: stars on the thumbnails.
    var flags: [TagFlag]

    init(pictures: [PictureRecord], selection: Binding<Set<Int>>,
         actions: PictureListActions = PictureListActions(),
         handle: PictureListHandle = PictureListHandle(), thumbnailSize: CGFloat = 128,
         flags: [TagFlag] = []) {
        self.pictures = pictures
        _selection = selection
        self.actions = actions
        self.handle = handle
        self.thumbnailSize = thumbnailSize
        self.flags = flags
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(selection: $selection, handle: handle)
    }

    public func makeNSView(context: Context) -> NSScrollView {
        let layout = NSCollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 6
        layout.minimumLineSpacing = 6
        layout.sectionInset = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        layout.itemSize = PictureGridItem.itemSize(thumbnail: thumbnailSize)

        let grid = PictureGridView()
        grid.collectionViewLayout = layout
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
        grid.allowsEmptySelection = true
        grid.backgroundColors = [.textBackgroundColor]
        grid.register(PictureGridItem.self, forItemWithIdentifier: PictureGridItem.identifier)
        let coordinator = context.coordinator
        coordinator.thumbnailSize = thumbnailSize
        grid.dataSource = coordinator
        grid.delegate = coordinator
        grid.menu = coordinator.makeMenu()
        grid.quickLook.urls = { [weak coordinator] in coordinator?.quickLookURLs ?? [] }
        grid.openSelection = { [weak coordinator] in coordinator?.openClicked() }
        grid.deleteSelection = { [weak coordinator] in coordinator?.deleteSelection() }
        grid.showMenu = { [weak coordinator] in coordinator?.showMenuForSelection() }
        grid.jump = { [weak coordinator] in
            coordinator?.jump(toEnd: $0, extending: $1)
        }
        grid.page = { [weak coordinator] in coordinator?.page(down: $0) }
        grid.menuOpening = { [weak coordinator] in coordinator?.markMenuTarget() }
        coordinator.grid = grid
        handle.view = grid
        handle.coordinator = coordinator

        let scroll = NSScrollView()
        scroll.documentView = grid
        scroll.hasVerticalScroller = true
        return scroll
    }

    public func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.selection = $selection
        coordinator.actions = actions
        handle.view = coordinator.grid
        handle.coordinator = coordinator
        if coordinator.thumbnailSize != thumbnailSize, let grid = coordinator.grid {
            coordinator.thumbnailSize = thumbnailSize
            (grid.collectionViewLayout as? NSCollectionViewFlowLayout)?.itemSize =
                PictureGridItem.itemSize(thumbnail: thumbnailSize)
            coordinator.reloadView()
            coordinator.select(selection)
        }
        coordinator.update(pictures: pictures, selection: selection, flags: flags)
    }

    @MainActor
    public final class Coordinator: PictureListCoordinator, NSCollectionViewDataSource,
        NSCollectionViewDelegate {
        weak var grid: PictureGridView?
        var thumbnailSize: CGFloat = 128

        override var listView: (any PictureListView)? { grid }
        override var selectedIndexes: IndexSet {
            IndexSet(grid?.selectionIndexPaths.map(\.item) ?? [])
        }
        override var clickedIndex: Int { grid?.clickedIndex ?? -1 }
        override func reloadView() { grid?.reloadData() }
        override func setSelectedIndexes(_ indexes: IndexSet) {
            guard let grid else { return }
            grid.selectionIndexPaths = Set(indexes.map { IndexPath(item: $0, section: 0) })
        }
        override func scrollTo(index: Int) {
            guard let grid, rows.indices.contains(index) else { return }
            grid.scrollToItems(at: [IndexPath(item: index, section: 0)],
                               scrollPosition: .nearestHorizontalEdge)
        }

        /// Outline the item a context menu opens on while it is outside the
        /// selection, as the table does.
        func markMenuTarget() {
            guard let grid else { return }
            let clicked = grid.clickedIndex
            guard clicked >= 0, !selectedIndexes.contains(clicked) else { return }
            (grid.item(at: IndexPath(item: clicked, section: 0)) as? PictureGridItem)?
                .isMenuTarget = true
        }

        override func menuClosed() {
            for case let item as PictureGridItem in grid?.visibleItems() ?? [] {
                item.isMenuTarget = false
            }
        }

        // MARK: Data source and delegate

        public func collectionView(_ collectionView: NSCollectionView,
                                   numberOfItemsInSection section: Int) -> Int { rows.count }

        public func collectionView(_ collectionView: NSCollectionView,
                                   itemForRepresentedObjectAt indexPath: IndexPath)
            -> NSCollectionViewItem {
            let item = collectionView.makeItem(withIdentifier: PictureGridItem.identifier,
                                               for: indexPath)
            if let item = item as? PictureGridItem, rows.indices.contains(indexPath.item) {
                item.show(rows[indexPath.item], size: thumbnailSize,
                          scale: collectionView.window?.backingScaleFactor ?? 2, flags: flags)
                item.isSelected = collectionView.selectionIndexPaths.contains(indexPath)
            }
            return item
        }

        public func collectionView(_ collectionView: NSCollectionView,
                                   didSelectItemsAt indexPaths: Set<IndexPath>) {
            viewSelectionChanged()
        }

        public func collectionView(_ collectionView: NSCollectionView,
                                   didDeselectItemsAt indexPaths: Set<IndexPath>) {
            viewSelectionChanged()
        }
    }
}

/// The thumbnail grid: double-click opens, the context menu remembers the
/// clicked item, and Quick Look and the list keys work as in the table.
final class PictureGridView: NSCollectionView, PictureListView {
    var openSelection: () -> Void = {}
    var deleteSelection: () -> Void = {}
    var showMenu: () -> Void = {}
    /// Home/End: to the first (false) or last (true) picture; extending.
    var jump: (Bool, Bool) -> Void = { _, _ in }
    /// Page Down (true) or Up (false), moving the selection along.
    var page: (Bool) -> Void = { _ in }
    var menuOpening: () -> Void = {}
    let quickLook = QuickLookController()
    /// The item the last context menu was opened on, or -1 (NSTableView's
    /// clickedRow).
    private(set) var clickedIndex = -1

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        quickLook.owner = self
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        quickLook.owner = self
    }

    private func index(at event: NSEvent) -> Int {
        indexPathForItem(at: convert(event.locationInWindow, from: nil))?.item ?? -1
    }

    override func mouseDown(with event: NSEvent) {
        clickedIndex = -1
        super.mouseDown(with: event)
        if event.clickCount == 2, index(at: event) >= 0 { openSelection() }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        clickedIndex = index(at: event)
        window?.makeFirstResponder(self)
        menuOpening()
        return super.menu(for: event)
    }

    func itemFrame(at index: Int) -> NSRect? {
        guard (0..<numberOfItems(inSection: 0)).contains(index) else { return nil }
        return layoutAttributesForItem(at: IndexPath(item: index, section: 0))?.frame
    }

    func itemIndexes(in rect: NSRect) -> [Int] {
        (collectionViewLayout?.layoutAttributesForElements(in: rect) ?? [])
            .filter { $0.representedElementCategory == .item }
            .compactMap { $0.indexPath?.item }
    }

    override func keyDown(with event: NSEvent) {
        clickedIndex = -1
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

/// One thumbnail with the identifier below it, Finder style.
final class PictureGridItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("PictureGridItem")
    private static let padding: CGFloat = 6
    private static let labelHeight: CGFloat = 18

    static func itemSize(thumbnail: CGFloat) -> NSSize {
        NSSize(width: thumbnail + 2 * padding, height: thumbnail + 2 * padding + labelHeight + 4)
    }

    let cell = PictureGridCell()
    private var path: String?
    private var request: QLThumbnailGenerator.Request?

    override var isSelected: Bool {
        didSet { cell.isSelected = isSelected }
    }

    var isMenuTarget = false {
        didSet { cell.isMenuTarget = isMenuTarget }
    }

    override func loadView() {
        view = cell
        imageView = cell.thumbnail
        textField = cell.label
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        cancelRequest()
        path = nil
        isMenuTarget = false
        cell.thumbnail.image = nil
    }

    func show(_ picture: PictureRecord, size: CGFloat, scale: CGFloat, flags: [TagFlag] = []) {
        cell.label.stringValue = picture.identifier
        // Only the stars the picture has, in the order of the flags: a
        // compact badge on the image.
        let flagged = FlaggedTags(picture, flags: flags)
        // filter, not compactMap: with [FlagColor?] expected, compactMap
        // would keep the nils.
        cell.showStars(FlagStars.image(for: flagged.slots.filter { $0 != nil }, scale: 1.3))
        cell.toolTip = [picture.identifier, picture.path, picture.description ?? "",
                        flagged.names.isEmpty ? "" : "Flags: " + flagged.names]
            .filter { !$0.isEmpty }.joined(separator: "\n")
        guard path != picture.path || cell.thumbnail.image == nil else { return }
        cancelRequest()
        path = picture.path
        let pixels = Int(size * scale)
        if let image = Thumbnails.cached(path: picture.path, pixels: pixels) {
            cell.show(image)
            return
        }
        cell.show(symbol: "photo", size: size, dimmed: true)
        request = Thumbnails.load(path: picture.path, size: size, scale: scale) {
            [weak self] result in
            guard let self, path == picture.path else { return }
            request = nil
            switch result {
            case .image(let image): cell.show(image)
            case .remote: cell.show(symbol: "globe", size: size, dimmed: false)
            case .missing: cell.show(symbol: "exclamationmark.triangle", size: size, dimmed: false)
            case .failed: cell.show(symbol: "photo.badge.exclamationmark", size: size, dimmed: false)
            }
        }
    }

    private func cancelRequest() {
        if let request { QLThumbnailGenerator.shared.cancel(request) }
        request = nil
    }
}

/// View of a grid item: image area with a rounded selection background and
/// the label as a pill when selected.
final class PictureGridCell: NSView {
    let thumbnail = NSImageView()
    let label = NSTextField(labelWithString: "")
    private let backdrop = NSView()
    /// Stars of flagged tags on a rounded badge, top left on the image.
    private let starBadge = NSView()
    private let stars = NSImageView()
    private lazy var starsWidth = stars.widthAnchor.constraint(equalToConstant: 0)
    private lazy var starsHeight = stars.heightAnchor.constraint(equalToConstant: 0)

    var isSelected = false { didSet { refresh() } }
    var isMenuTarget = false { didSet { refresh() } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        backdrop.wantsLayer = true
        backdrop.layer?.cornerRadius = 6
        thumbnail.imageScaling = .scaleProportionallyDown
        thumbnail.imageAlignment = .alignCenter
        label.alignment = .center
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.lineBreakMode = .byTruncatingMiddle
        label.wantsLayer = true
        label.layer?.cornerRadius = 4
        starBadge.wantsLayer = true
        starBadge.layer?.cornerRadius = 4
        starBadge.isHidden = true
        for view in [backdrop, thumbnail, label, starBadge] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        stars.translatesAutoresizingMaskIntoConstraints = false
        starBadge.addSubview(stars)
        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: topAnchor),
            backdrop.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: trailingAnchor),
            backdrop.bottomAnchor.constraint(equalTo: label.topAnchor, constant: -4),
            thumbnail.topAnchor.constraint(equalTo: backdrop.topAnchor, constant: 6),
            thumbnail.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor, constant: 6),
            thumbnail.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor, constant: -6),
            thumbnail.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor, constant: -6),
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor),
            label.bottomAnchor.constraint(equalTo: bottomAnchor),
            label.heightAnchor.constraint(equalToConstant: 18),
            starBadge.topAnchor.constraint(equalTo: thumbnail.topAnchor, constant: 2),
            starBadge.leadingAnchor.constraint(equalTo: thumbnail.leadingAnchor, constant: 2),
            stars.topAnchor.constraint(equalTo: starBadge.topAnchor, constant: 2),
            stars.bottomAnchor.constraint(equalTo: starBadge.bottomAnchor, constant: -2),
            stars.leadingAnchor.constraint(equalTo: starBadge.leadingAnchor, constant: 3),
            stars.trailingAnchor.constraint(equalTo: starBadge.trailingAnchor, constant: -3),
            starsWidth, starsHeight,
        ])
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The stars shown, nil without (for tests).
    var starsImage: NSImage? { starBadge.isHidden ? nil : stars.image }

    /// Star badge; nil hides it.
    func showStars(_ image: NSImage?) {
        stars.image = image
        // The badge fits the stars (NSImageView keeps an old intrinsic size).
        starsWidth.constant = image?.size.width ?? 0
        starsHeight.constant = image?.size.height ?? 0
        starBadge.isHidden = image == nil
    }

    func show(_ image: NSImage) {
        thumbnail.imageScaling = .scaleProportionallyUpOrDown
        thumbnail.contentTintColor = nil
        thumbnail.image = image
    }

    func show(symbol: String, size: CGFloat, dimmed: Bool) {
        let config = NSImage.SymbolConfiguration(pointSize: max(16, size / 3), weight: .light)
        thumbnail.imageScaling = .scaleNone
        thumbnail.contentTintColor = dimmed ? .quaternaryLabelColor : .secondaryLabelColor
        thumbnail.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refresh()
    }

    private func refresh() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            backdrop.layer?.backgroundColor = isSelected
                ? NSColor.unemphasizedSelectedContentBackgroundColor.cgColor : nil
            backdrop.layer?.borderWidth = isMenuTarget ? 2 : 0
            backdrop.layer?.borderColor = NSColor.controlAccentColor.cgColor
            label.layer?.backgroundColor = isSelected
                ? NSColor.selectedContentBackgroundColor.cgColor : nil
            // Readable over light and dark images.
            starBadge.layer?.backgroundColor =
                NSColor.windowBackgroundColor.withAlphaComponent(0.85).cgColor
        }
        label.textColor = isSelected ? .alternateSelectedControlTextColor : .labelColor
    }
}

/// Thumbnails from Quick Look, cached in memory by path and pixel size.
@MainActor
enum Thumbnails {
    enum Result {
        case image(NSImage), remote, missing, failed
    }

    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 3000
        return cache
    }()

    private static func key(_ path: String, _ pixels: Int) -> NSString {
        "\(pixels)|\(path)" as NSString
    }

    static func cached(path: String, pixels: Int) -> NSImage? {
        cache.object(forKey: key(path, pixels))
    }

    /// Starts loading; `completion` runs on the main actor unless the
    /// returned request is cancelled first. nil: answered at once.
    static func load(path: String, size: CGFloat, scale: CGFloat,
                     completion: @escaping @MainActor (Result) -> Void)
        -> QLThumbnailGenerator.Request? {
        guard let url = try? MediaFiles.localFileURL(for: path) else {
            completion(.remote)
            return nil
        }
        let request = QLThumbnailGenerator.Request(
            fileAt: url, size: CGSize(width: size, height: size), scale: scale,
            representationTypes: .all)
        let pixels = Int(size * scale)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) {
            representation, error in
            // For a missing file Quick Look still answers with a generic icon.
            let exists = FileManager.default.fileExists(atPath: url.path)
            let image = exists ? representation?.cgImage : nil
            let cancelled = (error as? NSError)?.code == NSUserCancelledError
            Task { @MainActor in
                guard !cancelled else { return }
                if let image {
                    let nsImage = NSImage(cgImage: image,
                                          size: NSSize(width: CGFloat(image.width) / scale,
                                                       height: CGFloat(image.height) / scale))
                    cache.setObject(nsImage, forKey: key(path, pixels))
                    completion(.image(nsImage))
                } else {
                    completion(exists ? .failed : .missing)
                }
            }
        }
        return request
    }
}
