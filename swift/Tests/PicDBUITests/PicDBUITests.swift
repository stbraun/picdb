import AppKit
import Foundation
import SwiftUI
import Testing
@testable import PicDBCore
@testable import PicDBUI

// Swift Testing exports its own `Tag` (test tags); these tests mean the model.
typealias Tag = PicDBCore.Tag

@Suite struct TreeTests {
    let tags = [
        Tag(id: 1, identifier: "nature"),
        Tag(id: 2, identifier: "landscape", parentID: 1),
        Tag(id: 3, identifier: "Animals", parentID: 1),
        Tag(id: 4, identifier: "photo10"),
        Tag(id: 5, identifier: "photo9"),
        Tag(id: 6, identifier: "orphan", parentID: 99),
    ]

    @Test func forestSortsSiblingsLikeFinder() {
        let forest = TreeNode.forest(tags)
        #expect(forest.map(\.entry.identifier) == ["nature", "orphan", "photo9", "photo10"])
        #expect(forest[0].children?.map(\.entry.identifier) == ["Animals", "landscape"])
        #expect(forest[1].children == nil)  // leaves have nil children for List(children:)
    }

    @Test func cyclesStillShowEveryEntry() {
        let cyclic = [Tag(id: 1, identifier: "a", parentID: 2), Tag(id: 2, identifier: "b", parentID: 1)]
        let forest = TreeNode.forest(cyclic)
        var ids: [Int] = []
        func walk(_ nodes: [TreeNode<Tag>]) { for n in nodes { ids.append(n.id); walk(n.children ?? []) } }
        walk(forest)
        #expect(Set(ids) == [1, 2])
        #expect(ids.count == 2)
    }

    @Test func searchKeepsAncestorsOfMatches() {
        let forest = TreeNode.forest(tags)
        let found = TreeNode.filter(forest, matching: "LAND")
        #expect(found.map(\.entry.identifier) == ["nature"])
        #expect(found[0].children?.map(\.entry.identifier) == ["landscape"])
        #expect(TreeNode.filter(forest, matching: "  ").count == forest.count)
        #expect(TreeNode.filter(forest, matching: "zzz").isEmpty)
    }

    @Test func branchesAndAncestorsForFolding() {
        let deep = tags + [Tag(id: 7, identifier: "alps", parentID: 2)]
        let forest = TreeNode.forest(deep)
        #expect(TreeNode.branchIDs(forest) == [1, 2])
        #expect(TreeNode.branchIDs(forest[0].children!.filter { $0.id == 3 }).isEmpty)
        #expect(TreeNode.ancestorIDs(of: 7, in: forest) == [1, 2])
        #expect(TreeNode.ancestorIDs(of: 1, in: forest) == [])
        #expect(TreeNode.ancestorIDs(of: 42, in: forest) == nil)
    }

    @Test func foldingStartsFoldedButReducedTreesStartUnfolded() {
        var folding = OutlineFolding()
        #expect(!folding.isOpen(1, reduced: false))
        #expect(folding.isOpen(1, reduced: true))
        #expect(!folding.anyOpen([1, 2], reduced: false))

        folding = folding.setting([1], open: true, reduced: false)
        #expect(folding.isOpen(1, reduced: false) && folding.anyOpen([1, 2], reduced: false))

        // Folding in a reduced tree leaves the full tree's state alone.
        folding = folding.setting([1, 2], open: false, reduced: true)
        #expect(!folding.anyOpen([1, 2], reduced: true))
        #expect(folding.isOpen(1, reduced: false))
        #expect(folding.setting([2], open: true, reduced: true).isOpen(2, reduced: true))
    }

    /// One click on a triangle reports the entry and the children
    /// NSOutlineView reopens with it; each change keeps the earlier ones.
    @MainActor @Test func foldingChangesOfOneClickAccumulate() async {
        final class Box { var value = OutlineFolding(folded: [1, 2]) }
        let box = Box()
        let binding = Binding(get: { box.value }, set: { box.value = $0 })
        binding.set([1], open: true, reduced: true)
        binding.set([2], open: true, reduced: true)
        for _ in 0..<10 where !box.value.folded.isEmpty { await Task.yield() }
        #expect(box.value.isOpen(1, reduced: true) && box.value.isOpen(2, reduced: true))
    }

    @Test func pathOfEntry() {
        let byID = Dictionary(uniqueKeysWithValues: tags.map { ($0.id, $0) })
        #expect(hierarchyPath(of: tags[1], in: byID) == "nature / landscape")
        #expect(hierarchyPath(of: tags[5], in: byID) == "orphan")
    }
}

@Suite @MainActor struct PicturesModelTests {
    let model = PicturesModel(app: AppModel(parameters: DatabaseParameters(name: "pictest",
                                                                           user: "sb")))

    @Test func choicesCycleNoneIncludeExclude() {
        #expect(FilterChoice.next(after: nil) == .include)
        #expect(FilterChoice.next(after: .include) == .exclude)
        #expect(FilterChoice.next(after: .exclude) == nil)
    }

    @Test func criteriaBecomeRepositoryFilter() {
        model.pathPattern = "%/2024/%"
        model.descriptionPattern = ""
        model.limit = 50
        model.cycleChoice(forTag: 7)                               // include
        model.cycleChoice(forTag: 8); model.cycleChoice(forTag: 8) // exclude
        model.cycleChoice(forGroup: 3)
        #expect(model.filter == PictureFilter(path: "%/2024/%", description: "%", limit: 50,
                                              groupIDs: [3], tagIDs: [7],
                                              excludedGroupIDs: [], excludedTagIDs: [8]))
    }

    @Test func requiringATagIncludesIt() {
        model.cycleChoice(forTag: 2); model.cycleChoice(forTag: 2) // exclude
        model.requireTag(2)
        model.requireTag(6)
        #expect(model.filter.tagIDs == [2, 6])
        #expect(model.filter.excludedTagIDs.isEmpty)
    }

    @Test func requiringAGroupIncludesIt() {
        model.cycleChoice(forGroup: 4); model.cycleChoice(forGroup: 4) // exclude
        model.requireGroup(4)
        model.requireGroup(9)
        #expect(model.filter.groupIDs == [4, 9])
        #expect(model.filter.excludedGroupIDs.isEmpty)
    }

    @Test func resetRestoresDefaults() {
        model.pathPattern = "x"
        model.limit = 3
        model.includesPictures = false
        model.includesVideos = false
        model.cycleChoice(forGroup: 1)
        model.selection = [5]
        model.reset()
        #expect(model.filter == PictureFilter())
        #expect(model.selection.isEmpty)
        #expect(model.listing == .empty)
    }
}

@Suite struct LaunchOptionsTests {
    @Test func overridesConfiguration() throws {
        let options = LaunchOptions(arguments: ["--db", "npix", "--port", "5433",
                                                "-NSDocumentRevisionsDebugMode", "YES",
                                                "--snapshot-steps", "load,select:3"])
        let configured = try AppConfiguration.parse("db: {user: sb, name: pictest, port: 5432}")
        let parameters = options.databaseParameters(from: configured)
        #expect(parameters.name == "npix")
        #expect(parameters.port == 5433)
        #expect(parameters.user == "sb")
        #expect(options.snapshotSteps == ["load", "select:3"])
        #expect(options.databaseOverrides == "--db npix --port 5433")
        #expect(LaunchOptions(arguments: ["--snapshot", "x.png"]).databaseOverrides == nil)
    }
}

@Suite struct PreviewKindTests {
    @Test func kindsByExtension() {
        #expect(PreviewKind.of(path: "/a/b.HEIC") == .image)
        #expect(PreviewKind.of(path: "/a/b.psd") == .image)
        #expect(PreviewKind.of(path: "/a/b.MOV") == .video)
        #expect(PreviewKind.of(path: "/a/b.mp4") == .video)
        #expect(PreviewKind.of(path: "/a/b.mpg") == .unsupported)
        #expect(PreviewKind.of(path: "/a/README") == .image)  // ImageIO decides
    }

    @Test func memoryIsFormatted() {
        #expect(MemoryUsage.format(bytes: 48 * 1024 * 1024) == "48 MB")
    }
}

@Suite @MainActor struct OpenWithTests {
    private func file(_ name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("picdb-openwith-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try Data("img".utf8).write(to: url)
        return url
    }

    @Test func onlyExistingLocalFilesCount() throws {
        let existing = try file("a.jpg")
        let pictures = [
            PictureRecord(id: 1, identifier: "a", path: existing.path),
            PictureRecord(id: 2, identifier: "b", path: "/nonexistent/b.jpg"),
            PictureRecord(id: 3, identifier: "c", path: "https://example.com/c.jpg"),
        ]
        #expect(PictureActions.openableFiles(pictures).map(\.path) == [existing.path])
    }

    @Test func appsScriptsAndLinksToThemAreNotOpenable() throws {
        let script = try file("run.command")
        let folder = script.deletingLastPathComponent()
        let app = folder.appendingPathComponent("Tool.app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"),
                                                withIntermediateDirectories: true)
        let fakeImage = folder.appendingPathComponent("folder.jpg")
        try FileManager.default.createDirectory(at: fakeImage, withIntermediateDirectories: true)
        let linkToScript = folder.appendingPathComponent("photo.jpg")
        try FileManager.default.createSymbolicLink(at: linkToScript, withDestinationURL: script)
        let linkToPicture = folder.appendingPathComponent("other.png")
        let picture = try file("real.jpg")
        try FileManager.default.createSymbolicLink(at: linkToPicture, withDestinationURL: picture)

        for refused in [script, app, fakeImage, linkToScript] {
            #expect(!PictureActions.isOpenable(refused), "\(refused.lastPathComponent)")
        }
        #expect(PictureActions.isOpenable(picture))
        #expect(PictureActions.isOpenable(linkToPicture))
        #expect(PictureActions.isOpenable(URL(string: "https://example.com/a.jpg")!))
        #expect(!PictureActions.isOpenable(URL(string: "ftp://example.com/a.jpg")!))
        #expect(!PictureActions.isOpenable(URL(string: "x-man-page://ls")!))
    }

    @Test func defaultApplicationComesFirst() throws {
        let jpg = try file("a.jpg")
        let (apps, defaultApp) = PictureActions.applications(toOpen: [jpg])
        // Every Mac opens JPEGs with something (Preview at least).
        let first = try #require(defaultApp)
        #expect(apps.first == first)
        #expect(Set(apps).count == apps.count)
        let others = apps.dropFirst().map(PictureActions.appName)
        #expect(others == others.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
    }

    @Test func severalTypesShareOnlyCommonApplications() throws {
        let jpg = try file("a.jpg"), mov = try file("b.mov")
        let both = Set(PictureActions.applications(toOpen: [jpg, mov]).apps)
        #expect(both.isSubset(of: PictureActions.applications(toOpen: [jpg]).apps))
        #expect(both.isSubset(of: PictureActions.applications(toOpen: [mov]).apps))
    }
}

@Suite struct PersonSearchTests {
    private let persons = [Person(id: 1, identifier: "Ann"), Person(id: 2, identifier: "Anna"),
                           Person(id: 3, identifier: "Jürgen"), Person(id: 4, identifier: "anna")]

    @Test func matchesPartOfTheName() {
        #expect(PersonSearch.matches(persons, query: " ").count == 4)
        #expect(PersonSearch.matches(persons, query: "NN").map(\.id) == [1, 2, 4])
        #expect(PersonSearch.matches(persons, query: "jurgen").map(\.id) == [3])
        #expect(PersonSearch.matches(persons, query: "Bob").isEmpty)
    }

    @Test func filterTextStandsForExactNameOrAllContainingIt() {
        func named(_ text: String) -> [Int] { PersonSearch.named(text, in: persons).map(\.id) }
        #expect(named(" ann ") == [1])       // exact: not Anna
        #expect(named("ANNA") == [2, 4])
        #expect(named("nn") == [1, 2, 4])
        #expect(named("Bob").isEmpty)
    }

    @Test func aliasesCountAsNames() {
        let persons = [Person(id: 1, identifier: "Karl", aliases: ["Opa", "Charly"]),
                       Person(id: 2, identifier: "Opal")]
        func target(_ query: String) -> Int? {
            PersonSearch.target(persons, query: query, selection: nil)?.id
        }
        #expect(PersonSearch.matches(persons, query: "opa").map(\.id) == [1, 2])
        #expect(PersonSearch.named("opa", in: persons).map(\.id) == [1])  // exact alias
        #expect(target("opa") == 1 && target("charl") == 1 && target("opal") == 2)
        #expect(PersonSearch.names(persons) == ["Charly", "Karl", "Opa", "Opal"])
    }

    @Test func targetIsSelectedExactOrOnlyMatch() {
        func target(_ query: String, _ selection: Int? = nil) -> Int? {
            PersonSearch.target(persons, query: query, selection: selection)?.id
        }
        #expect(target("") == nil && target("", 3) == 3)
        #expect(target("ann") == 1)            // exact, though Anna matches, too
        #expect(target("jür") == 3)            // only match
        #expect(target("anna") == 4 && target("Anna") == 2)
        #expect(target("ANNA") == nil)         // ambiguous
        #expect(target("ann", 2) == 2)
        #expect(target("jür", 2) == 3)         // selection filtered out
        #expect(target("Bob") == nil)
    }
}

@Suite struct PersonNameFieldTests {
    private static let names = ["Ann", "Anna", "Jürgen", "Zoë"]

    @Test func completesKnownNames() {
        func complete(_ text: String) -> String? {
            PersonNameField.completion(of: text, in: Self.names)
        }
        #expect(complete("") == nil)
        #expect(complete("an") == "Ann")
        #expect(complete("ANN") == "Ann")    // complete name, not Anna
        #expect(complete("anna") == "Anna")
        #expect(complete("JÜ") == "Jürgen")
        #expect(complete("Ju") == nil)       // another letter
        #expect(complete("nna") == nil)      // only the start
    }

    /// Typing in the real field completes the name and reports it.
    @Test @MainActor func typingCompletes() async throws {
        final class Box { var name = ""; var submitted: [String] = [] }
        let box = Box()
        let binding = Binding(get: { box.name }, set: { box.name = $0 })
        let hosting = NSHostingView(rootView: PersonNameField(
            name: binding, names: Self.names, focusID: nil,
            onSubmit: { box.submitted.append(box.name) }).frame(width: 200))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 220, height: 60),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> NSComboBox? {
            view as? NSComboBox ?? view.subviews.lazy.compactMap(find).first
        }
        let combo = try #require(find(hosting))
        window.makeFirstResponder(combo)
        let editor = try #require(combo.currentEditor() as? NSTextView)
        func type(_ text: String) async {
            editor.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
            try? await Task.sleep(for: .milliseconds(100))
        }
        await type("z")
        #expect(combo.stringValue == "Zoë" && box.name == "Zoë")
        #expect(editor.selectedRange() == NSRange(location: 1, length: 2))
        editor.insertNewline(nil)  // Return
        try? await Task.sleep(for: .milliseconds(100))
        #expect(box.submitted == ["Zoë"])
        window.makeFirstResponder(combo)
        editor.setSelectedRange(NSRange(location: 1, length: 2))
        await type("a")  // replaces the completion: a new name
        #expect(combo.stringValue.lowercased() == "za" && box.name == combo.stringValue)
        window.close()
    }
}

@Suite struct PersonMarkTests {
    private func picture(persons: [Int: String], unnamed: Int = 0) -> PictureRecord {
        var picture = PictureRecord(id: 1, identifier: "p", path: "/p.jpg")
        picture.personIDs = persons.keys.sorted()
        picture.personNames = persons.values.sorted()
        picture.unnamedFaces = unnamed
        return picture
    }

    @Test func iconOnlyForIdentifiedPersons() {
        #expect(PersonMark(picture(persons: [:], unnamed: 2), highlighting: nil) == nil)
        let mark = PersonMark(picture(persons: [1: "Anna", 2: "Bob"]), highlighting: nil)
        #expect(mark?.symbolName == "person.crop.circle.fill")
        #expect(mark?.isHighlighted == false)
        #expect(mark?.toolTip == "Anna, Bob")
    }

    @Test func listedPersonIsHighlighted() {
        let both = picture(persons: [1: "Anna", 2: "Bob"])
        #expect(PersonMark(both, highlighting: 2)?.isHighlighted == true)
        #expect(PersonMark(both, highlighting: 3)?.isHighlighted == false)
    }

    @Test func unnamedFacesGetAQuestionMark() {
        let mark = PersonMark(picture(persons: [1: "Anna"], unnamed: 2), highlighting: 1)
        #expect(mark?.symbolName == "person.crop.circle.fill.badge.questionmark")
        #expect(mark?.toolTip == "Anna\n2 more faces not named")
        #expect(PersonMark(picture(persons: [1: "Anna"], unnamed: 1), highlighting: nil)?
            .toolTip == "Anna\n1 more face not named")
        #expect(NSImage(systemSymbolName: "person.crop.circle.fill.badge.questionmark",
                        accessibilityDescription: nil) != nil)
    }
}

@MainActor @Suite struct PictureListNeighborTests {
    private let rows = (1...5).map {
        PictureRecord(id: $0 * 10, identifier: "P\($0)", path: "/p/\($0).jpg")
    }

    private func neighbor(_ ids: Set<Int>) -> Int? {
        PictureListCoordinator.neighbor(afterRemoving: ids, in: rows)
    }

    @Test func selectsTheNextPicture() {
        #expect(neighbor([20]) == 30)
        #expect(neighbor([20, 30]) == 40)
        #expect(neighbor([20, 40]) == 30)
    }

    @Test func selectsThePreviousPictureAtTheEnd() {
        #expect(neighbor([50]) == 40)
        #expect(neighbor([40, 50]) == 30)
    }

    @Test func nothingLeftOrNothingListed() {
        #expect(neighbor(Set(rows.map(\.id))) == nil)
        #expect(neighbor([99]) == nil)
        #expect(neighbor([]) == nil)
    }
}

@Suite struct HelpTests {
    @Test func everyParagraphIsValidMarkdown() throws {
        for topic in HelpTopic.allCases {
            for paragraph in topic.sections.flatMap(\.paragraphs) {
                _ = try AttributedString(
                    markdown: paragraph,
                    options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
            }
            #expect(!topic.sections.isEmpty || topic == .shortcuts, "\(topic) is empty")
        }
    }

    @Test func searchFindsTopicsByContent() {
        #expect(HelpTopic.allCases.filter { $0.matches("") }.count == HelpTopic.allCases.count)
        #expect(HelpTopic.importing.matches("HEIC"))
        #expect(HelpTopic.shortcuts.matches("quick look"))
        #expect(HelpTopic.settings.matches("keychain"))
        #expect(!HelpTopic.allCases.contains { $0.matches("no such words here") })
    }

    @Test func shortcutTableListsTheMenuShortcuts() {
        let keys = HelpContent.shortcuts.flatMap(\.entries).map(\.keys).joined(separator: " ")
        for shortcut in ["⌘1", "⌘4", "⌘F", "⌥⌘F", "⌥⌘1", "⌥⌘2", "⌘L", "⌘R", "⇧⌘M", "⇧⌘H", "⇧⌘D", "⇧⌘U", "⇧⌘P", "⌥⌘P", "⌘I", "⌘O", "⌘Y",
                         "⇧⌘R", "⌥⌘C", "⌘N", "⇧⌘N", "⇧⌘L", "⌘,", "⌘?"] {
            #expect(keys.contains(shortcut), "\(shortcut) missing from the shortcut table")
        }
    }
}

/// Page Down/Up and Home/End on an offscreen picture table; ⌃Return.
@MainActor @Suite struct PictureListKeysTests {
    final class Box { var ids: Set<Int> = [] }

    let box = Box()
    let table = PictureTableView(frame: .zero)
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
    let coordinator: PictureTable.Coordinator

    init() {
        let box = box
        coordinator = PictureTable.Coordinator(
            selection: Binding(get: { box.ids }, set: { box.ids = $0 }),
            handle: PictureListHandle())
        table.addTableColumn(NSTableColumn(identifier: .init("identifier")))
        table.rowHeight = 20
        table.dataSource = coordinator
        table.delegate = coordinator
        coordinator.table = table
        scroll.documentView = table
        let pictures = (1...100).map {
            PictureRecord(id: $0, identifier: "P\($0)", path: String(format: "/p/%03d.jpg", $0))
        }
        coordinator.update(pictures: pictures, selection: [])
        scroll.layoutSubtreeIfNeeded()
    }

    private var selected: [Int] { Array(table.selectedRowIndexes) }

    private func isVisible(_ row: Int) -> Bool {
        table.visibleRect.intersects(table.rect(ofRow: row))
    }

    @Test func pageDownMovesTheSelectionAlong() {
        coordinator.select([3])  // row 2
        coordinator.page(down: true)
        let row = try! #require(selected.first)
        #expect(selected.count == 1)
        #expect(row > 2)
        #expect(isVisible(row))
        #expect(!isVisible(2))
    }

    @Test func pagingStopsAtTheEnds() {
        for _ in 0..<30 { coordinator.page(down: true) }
        #expect(selected == [99])
        #expect(isVisible(99))
        for _ in 0..<30 { coordinator.page(down: false) }
        #expect(selected == [0])
        #expect(isVisible(0))
    }

    @Test func pageDownWithoutSelectionStartsAtTheTop() {
        coordinator.page(down: true)
        let row = try! #require(selected.first)
        #expect(isVisible(row))
        #expect(row > 0)
    }

    @Test func homeAndEndJumpAndExtend() {
        coordinator.select([51])  // row 50
        coordinator.jump(toEnd: true, extending: true)
        #expect(selected == Array(50...99))
        coordinator.jump(toEnd: false, extending: false)
        #expect(selected == [0])
        #expect(isVisible(0))
    }

    private func key(_ characters: String, modifiers: NSEvent.ModifierFlags,
                     keyCode: UInt16) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                         timestamp: 0, windowNumber: 0, context: nil,
                         characters: characters, charactersIgnoringModifiers: characters,
                         isARepeat: false, keyCode: keyCode)!
    }

    private func handle(_ event: NSEvent) -> (handled: Bool, menu: Bool) {
        var menu = false
        let handled = handlePictureListKey(
            event, quickLook: QuickLookController(), open: {}, delete: {},
            jump: { _, _ in }, page: { _ in }, menu: { menu = true })
        return (handled, menu)
    }

    @Test func controlReturnOpensTheContextMenu() {
        #expect(handle(key("\r", modifiers: .control, keyCode: 36)) == (true, true))
        #expect(handle(key("\u{3}", modifiers: .control, keyCode: 76)) == (true, true))  // Enter
        // Plain Return is left to the list.
        #expect(handle(key("\r", modifiers: [], keyCode: 36)) == (false, false))
    }
}

@MainActor @Suite struct AboutPanelTests {
    private let root = URL(fileURLWithPath: #filePath)  // swift/Tests/PicDBUITests/…
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    @Test func copyrightMatchesInfoPlistAndLicense() throws {
        let plist = try #require(NSDictionary(
            contentsOf: root.appendingPathComponent("Packaging/Info.plist")))
        #expect(plist["NSHumanReadableCopyright"] as? String == PicDBVersion.copyright)
        let license = try String(contentsOf: root.deletingLastPathComponent()
            .appendingPathComponent("LICENSE.txt"), encoding: .utf8)
        let lastYear = try #require(license.split(separator: "\n").first?
            .split(whereSeparator: { !$0.isNumber }).last)
        #expect(PicDBVersion.copyright.contains("–\(lastYear) "))
        #expect(license.contains("Stefan Braun") && PicDBVersion.copyright.hasSuffix("Stefan Braun"))
    }

    @Test func panelShowsVersionCopyrightAndRepository() {
        let options = AboutPanel.options
        #expect(options[.applicationName] as? String == "PicDB")
        #expect(options[.init(rawValue: "Copyright")] as? String == PicDBVersion.copyright)
        let credits = AboutPanel.credits
        #expect(credits.string.contains("MIT License"))
        let link = credits.attribute(.link, at: credits.length - 1, effectiveRange: nil)
        #expect(link as? URL == AboutPanel.repository)
    }
}

@MainActor @Suite struct FlagStarsTests {
    @Test func widthAndImage() {
        #expect(FlagStars.width(0) == 0)
        #expect(FlagStars.width(1) == FlagStars.slotWidth)
        #expect(FlagStars.width(5) == 5 * FlagStars.slotWidth + 4 * FlagStars.spacing)
        #expect(FlagStars.image(for: [nil, nil]) == nil)
        let image = FlagStars.image(for: [nil, .red, .blue])
        #expect(image?.size.width == FlagStars.width(3))
        #expect(FlagStars.image(for: [nil, .red, .blue]) === image)  // cached
        for color in FlagColor.allCases { #expect(color.starImage != nil) }
        #expect(FlagStars.image(for: [.red], scale: 2)?.size.width == 2 * FlagStars.slotWidth)
    }

    @Test func flaggedTagsOfAPicture() {
        let picture = PictureRecord(id: 1, identifier: "p", path: "/p",
                                    tags: [Tag(id: 20, identifier: "beach"),
                                           Tag(id: 10, identifier: "best"),
                                           Tag(id: 30, identifier: "other")])
        let flags = [TagFlag(tagID: 10, color: .red), TagFlag(tagID: 40, color: .green),
                     TagFlag(tagID: 20, color: .blue)]
        let flagged = FlaggedTags(picture, flags: flags)
        #expect(flagged.slots == [.red, nil, .blue])
        #expect(flagged.names == "best, beach")  // in the order of the flags
        #expect(FlaggedTags(picture, flags: []).names.isEmpty)
    }

    @Test func thumbnailBadgeShowsOnlyTheStarsOfThePicture() {
        let item = PictureGridItem()
        item.loadView()
        let flags = [TagFlag(tagID: 1, color: .red), TagFlag(tagID: 2, color: .blue),
                     TagFlag(tagID: 3, color: .green)]
        func show(_ tags: [Int]) -> NSImage? {
            item.show(PictureRecord(id: 1, identifier: "p", path: "/UT/none.jpg",
                                    tags: tags.map { Tag(id: $0, identifier: "t\($0)") }),
                      size: 64, scale: 1, flags: flags)
            return item.cell.starsImage
        }
        #expect(show([3])?.size == FlagStars.image(for: [.green], scale: 1.3)?.size)
        #expect(show([1, 3])?.size == FlagStars.image(for: [.red, .green], scale: 1.3)?.size)
        #expect(show([]) == nil)
    }

    @Test func flaggedPicturesSortFirst() {
        func picture(_ id: Int, tags: [Int]) -> PictureRecord {
            PictureRecord(id: id, identifier: "p\(id)", path: "/p\(id)",
                          tags: tags.map { Tag(id: $0, identifier: "t\($0)") })
        }
        let flags = [TagFlag(tagID: 10, color: .red), TagFlag(tagID: 20, color: .blue)]
        let pictures = [picture(1, tags: []), picture(2, tags: [20]), picture(3, tags: [10]),
                        picture(4, tags: [10, 20])]
        let descriptor = NSSortDescriptor(key: PictureListColumn.flagsID, ascending: false)
        #expect(PictureListColumn.sorted(pictures, by: [descriptor], flags: flags).map(\.id)
            == [4, 3, 2, 1])
        // Without flags, the order stays.
        #expect(PictureListColumn.sorted(pictures, by: [descriptor]).map(\.id) == [1, 2, 3, 4])
    }

    @Test func tagCountSortsNumerically() {
        func picture(_ id: Int, tagCount: Int) -> PictureRecord {
            PictureRecord(id: id, identifier: "p\(id)", path: "/p\(id)",
                          tags: (0..<tagCount).map { Tag(id: $0, identifier: "t\($0)") })
        }
        let pictures = [picture(1, tagCount: 10), picture(2, tagCount: 2), picture(3, tagCount: 0)]
        let descriptor = NSSortDescriptor(key: PictureListColumn.tagCountID, ascending: true)
        #expect(PictureListColumn.sorted(pictures, by: [descriptor]).map(\.id) == [3, 2, 1])
    }
}
