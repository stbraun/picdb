// The tags and groups tabs (Python: TagManagement, GroupManagement): a
// searchable outline and an editor for the selected entry.
//
// - New entries are created at the top level or below the selection.
// - Drag an entry onto another to move it there; "Move to Top Level" in the
//   context menu moves it up. Moves ask for confirmation, as in Python,
//   because a drag can happen by accident.
// - Delete refuses entries with children.

import PicDBCore
import SwiftUI

/// Database operations of one hierarchy, so tags and groups share the views.
struct EntryOperations<Entry: HierarchyEntry> {
    /// "tag" or "group", for labels.
    let noun: String
    let create: (NewEntry) async throws -> Entry
    /// Save the entry with these values (identifier, description, parent).
    let update: (Entry, NewEntry) async throws -> Void
    let delete: (Entry) async throws -> Void

    struct NewEntry: Equatable {
        var identifier: String
        var description: String?
        var parentID: Int?
    }
}

/// Outline with search and editing on the left, editor on the right.
struct HierarchyBrowser<Entry: HierarchyEntry, Detail: View>: View {
    let title: String
    let tree: [TreeNode<Entry>]
    let app: AppModel
    let operations: EntryOperations<Entry>
    let filter: EntryFilter<Entry>
    /// Groups only: tags for the "required tags" filter.
    var tagTree: [TreeNode<Tag>]?
    var selectFirst = false
    /// Whether this tab is shown; only then it offers menu-bar commands.
    var isActive = true
    /// Require the entry in the pictures tab's filter (context menu, ⇧⌘L).
    var addToPictureFilter: ((Entry) -> Void)?
    /// Stars in front of an entry, by id (`FlagStars`).
    var flagSlots: ((Int) -> [FlagColor?])?
    /// More context-menu entries, after Add to Picture Filter.
    var extraMenu: ((Entry) -> [OutlineMenuItem])?
    /// Pictures per entry, shown at the end of each row.
    var pictureCounts: [Int: Int] = [:]
    @ViewBuilder let detail: (Entry) -> Detail

    @State private var selection: Int?
    @State private var query = ""
    @State private var folding = OutlineFolding()
    /// Set while a new entry is being created: its parent (nil = top level).
    @State private var creatingBelow: Int??
    @State private var pendingMove: PendingMove?
    @State private var pendingDelete: Entry?
    @FocusState private var searchFocused: Bool

    private var commands: HierarchyCommandContext {
        HierarchyCommandContext(
            noun: operations.noun,
            newTopLevel: { creatingBelow = .some(nil) },
            newBelowSelection: selection.map { id in { creatingBelow = .some(id) } },
            addSelectionToPictureFilter: addToPictureFilter.flatMap { add in
                selection.flatMap(entry).map { selected in { add(selected) } }
            },
            focusSearch: { searchFocused = true },
            applyFilter: { Task { await filter.apply(app: app) } },
            reset: reset)
    }

    /// All entries again, none selected. A new entry being created stays.
    private func reset() {
        filter.reset()
        query = ""
        selection = nil
    }

    struct PendingMove: Equatable {
        let entry: Entry
        let newParentID: Int?
    }

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 6) {
                FilterSection(filter: filter, app: app, tagTree: tagTree, isActive: isActive)
                HStack(spacing: 4) {
                    TextField("Search \(title.lowercased())", text: $query)
                        .textFieldStyle(.roundedBorder)
                        .focused($searchFocused)
                    FoldButton(tree: visibleTree, folding: $folding, reduced: isReduced)
                }
                HierarchyOutline(
                    tree: visibleTree, folding: $folding, reduced: isReduced,
                    selection: $selection, menu: menuItems(for:),
                    onDelete: { pendingDelete = selection.flatMap(entry) },
                    onMove: { dragged, target in
                        guard let dragged = entry(dragged) else { return }
                        pendingMove = PendingMove(entry: dragged, newParentID: target)
                    }
                ) { node in
                    row(node.entry)
                }
                .onChange(of: query) { $folding.resetReduced() }
                HStack {
                    Text(countText)
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Menu("New", systemImage: "plus") {
                        Button("New Top-Level \(operations.noun.capitalized) (⌘N)") {
                            creatingBelow = .some(nil)
                        }
                        Button("New \(operations.noun.capitalized) Below Selection (⇧⌘N)") {
                            creatingBelow = .some(selection)
                        }
                        .disabled(selection == nil)
                    }
                    .fixedSize()
                    Button("Delete…", systemImage: "trash") {
                        pendingDelete = selection.flatMap(entry)
                    }
                    .labelStyle(.iconOnly)
                    .disabled(selection == nil)
                    .help("Delete the selected \(operations.noun) (⌫ in the list)")
                }
            }
            .padding(10)
            .frame(minWidth: 240, idealWidth: 320, maxWidth: 640)

            Group {
                if let parent = creatingBelow {
                    EntryForm(entry: nil, parent: parent.flatMap(entry), app: app,
                              operations: operations,
                              saved: { created in
                                  creatingBelow = nil
                                  selection = created
                              },
                              cancelled: { creatingBelow = nil })
                } else if let selection, let entry = entry(selection) {
                    VStack(spacing: 0) {
                        EntryForm(entry: entry, parent: entry.parentID.flatMap(self.entry),
                                  app: app, operations: operations, saved: { _ in },
                                  cancelled: {})
                            .id(entry.id)  // fresh form state per entry
                        detail(entry)
                    }
                } else {
                    ContentUnavailableView("Nothing selected", systemImage: "sidebar.left")
                }
            }
            .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: tree.first?.id, initial: true) {
            if selectFirst, selection == nil { selection = tree.first?.id }
        }
        .onChange(of: selection) {
            guard let selection else { return }
            creatingBelow = nil
            // Reveal the selection, e.g. a new entry below a folded parent.
            $folding.set(Set(TreeNode.ancestorIDs(of: selection, in: tree) ?? []), open: true,
                         reduced: isReduced)
        }
        .focusedSceneValue(\.hierarchyCommands, isActive ? commands : nil)
        .onChange(of: tree) {
            // Edits change what matches; keep an applied filter current.
            if filter.matches != nil { Task { await filter.apply(app: app) } }
        }
        .confirmationDialog(moveTitle, isPresented: isPresent($pendingMove)) {
            Button("Move") { if let move = pendingMove { perform(move) } }
        } message: {
            Text("Pictures and groups assigned to it follow the new parent chain.")
        }
        .confirmationDialog(deleteTitle, isPresented: isPresent($pendingDelete)) {
            Button("Delete", role: .destructive) {
                if let doomed = pendingDelete { delete(doomed) }
            }
        } message: {
            Text("Its assignments are removed. A \(operations.noun) with children cannot "
                 + "be deleted.")
        }
    }

    /// The tree after the filter and the search.
    private var visibleTree: [TreeNode<Entry>] {
        TreeNode.filter(filter.filtered(tree), matching: query)
    }

    private var isReduced: Bool {
        filter.matches != nil || !query.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var countText: String {
        let total = "\(count(tree)) \(title.lowercased())"
        guard let matches = filter.matches else { return total }
        return "\(matches.count) of \(total) match the filter"
    }

    /// Identifier and description, like the Python tree's two columns.
    private func row(_ entry: Entry) -> some View {
        HStack {
            if let flagSlots { FlagStars(slots: flagSlots(entry.id)) }
            Text(entry.identifier)
                .lineLimit(1)
            Spacer(minLength: 12)
            Text(entry.description ?? "")
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            PictureCountLabel(count: pictureCounts[entry.id] ?? 0)
        }
        .help(entry.description ?? "")
    }

    /// Context menu of a row; dragging a row onto another moves it there.
    private func menuItems(for entry: Entry) -> [OutlineMenuItem] {
        let filterItems: [OutlineMenuItem] = addToPictureFilter.map { add in
            [.action("Add to Picture Filter") { add(entry) }, .separator]
        } ?? []
        let extraItems = extraMenu.map { $0(entry) + [.separator] } ?? []
        return filterItems + extraItems + [
            .action("New \(operations.noun.capitalized) Below") {
                selection = nil
                creatingBelow = .some(entry.id)
            },
            .action("Move to Top Level", enabled: entry.parentID != nil) {
                pendingMove = PendingMove(entry: entry, newParentID: nil)
            },
            .separator,
            .action("Delete…") { pendingDelete = entry },
        ]
    }

    private var moveTitle: String {
        guard let move = pendingMove else { return "" }
        let target = move.newParentID.flatMap(entry)?.identifier ?? "top level"
        return "Move '\(move.entry.identifier)' under '\(target)'?"
    }

    private var deleteTitle: String {
        "Delete \(operations.noun) '\(pendingDelete?.identifier ?? "")'?"
    }

    private func perform(_ move: PendingMove) {
        Task {
            await app.perform {
                try await operations.update(move.entry, .init(
                    identifier: move.entry.identifier, description: move.entry.description,
                    parentID: move.newParentID))
            }
            await app.reloadMasterData()
        }
    }

    private func delete(_ doomed: Entry) {
        Task {
            if await app.perform({ try await operations.delete(doomed) }) {
                if selection == doomed.id { selection = nil }
            }
            await app.reloadMasterData()
        }
    }

    private func isPresent<Value>(_ value: Binding<Value?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }

    private func count(_ nodes: [TreeNode<Entry>]) -> Int {
        nodes.reduce(0) { $0 + 1 + count($1.children ?? []) }
    }

    private func entry(_ id: Int) -> Entry? {
        func find(_ nodes: [TreeNode<Entry>]) -> Entry? {
            for node in nodes {
                if node.id == id { return node.entry }
                if let found = find(node.children ?? []) { return found }
            }
            return nil
        }
        return find(tree)
    }
}

/// Identifier and description of a tag or group (Python: TagEditor,
/// GroupEditor fields). `entry` nil creates a new one below `parent`.
struct EntryForm<Entry: HierarchyEntry>: View {
    let entry: Entry?
    let parent: Entry?
    let app: AppModel
    let operations: EntryOperations<Entry>
    let saved: (Int) -> Void
    let cancelled: () -> Void
    @State private var identifier: String
    @State private var description: String
    @State private var saving = false
    @FocusState private var identifierFocused: Bool

    /// The fields take the entry's values once, when the form is created
    /// for an entry (`.id(entry.id)` in the browser); Revert reloads them.
    init(entry: Entry?, parent: Entry?, app: AppModel, operations: EntryOperations<Entry>,
         saved: @escaping (Int) -> Void, cancelled: @escaping () -> Void) {
        self.entry = entry
        self.parent = parent
        self.app = app
        self.operations = operations
        self.saved = saved
        self.cancelled = cancelled
        _identifier = State(initialValue: entry?.identifier ?? "")
        _description = State(initialValue: entry?.description ?? "")
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                if let entry {
                    LabeledContent("ID") { Text(String(entry.id)).textSelection(.enabled) }
                } else {
                    Text("New \(operations.noun)").font(.headline)
                }
                LabeledContent("Parent", value: parent?.identifier ?? "— (top level)")
                TextField("Identifier", text: $identifier)
                    .focused($identifierFocused)
                DescriptionEditor(text: $description)
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)
            // Buttons outside the Form, in a bar of their own.
            HStack {
                Spacer()
                if entry == nil {
                    Button("Cancel", action: cancelled).keyboardShortcut(.cancelAction)
                } else {
                    Button("Revert", action: load).disabled(!isDirty)
                }
                Button(entry == nil ? "Create" : "Save", action: save)
                    .keyboardShortcut("s", modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(!isDirty || saving || identifier.trimmed.isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 10)
        }
        // A new entry starts in the identifier field, also when New Below
        // picks another parent while the form is open.
        .task(id: parent?.id) {
            if entry == nil { identifierFocused = true }
        }
    }

    private var isDirty: Bool {
        identifier != (entry?.identifier ?? "") || description != (entry?.description ?? "")
    }

    private func load() {
        identifier = entry?.identifier ?? ""
        description = entry?.description ?? ""
    }

    private func save() {
        saving = true
        Task {
            defer { saving = false }
            await commitPendingEdits()  // read the values only after this
            let values = EntryOperations<Entry>.NewEntry(
                identifier: identifier.trimmed, description: description,
                parentID: entry?.parentID ?? parent?.id)
            var createdID: Int?
            let succeeded = await app.perform {
                if let entry {
                    try await operations.update(entry, values)
                } else {
                    createdID = try await operations.create(values).id
                }
            }
            await app.reloadMasterData()
            if succeeded {
                // Show exactly what was stored (e.g. trimmed identifier).
                identifier = values.identifier
                description = values.description ?? ""
                saved(createdID ?? entry?.id ?? 0)
            }
        }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

public struct TagsView: View {
    let app: AppModel
    let selectFirst: Bool
    let isActive: Bool
    /// Require a tag in the pictures tab's filter (context menu, ⇧⌘L).
    let addToPictureFilter: ((Tag) -> Void)?
    /// The context menu of the pictures acts like the Pictures tab's.
    let pictureTab: PictureTabLink?
    @State private var filter: EntryFilter<Tag>

    init(app: AppModel, selectFirst: Bool = false, isActive: Bool = true,
         addToPictureFilter: ((Tag) -> Void)? = nil, pictureTab: PictureTabLink? = nil) {
        self.app = app
        self.selectFirst = selectFirst
        self.isActive = isActive
        self.addToPictureFilter = addToPictureFilter
        self.pictureTab = pictureTab
        let repository = app.repository
        _filter = State(initialValue: EntryFilter { query in
            try await repository.tags(matching: query.identifier, description: query.description,
                                      withoutPictures: query.withoutPictures, limit: query.limit)
        })
    }

    public var body: some View {
        // Read here, not in the rows: SwiftUI then redraws them for new flags.
        let flags = app.flags
        HierarchyBrowser(title: "Tags", tree: app.tagTree, app: app,
                         operations: operations, filter: filter,
                         selectFirst: selectFirst, isActive: isActive,
                         addToPictureFilter: addToPictureFilter,
                         flagSlots: { id in
                             // One slot: a tag's own flag.
                             flags.isEmpty ? [] : [flags.first { $0.tagID == id }?.color]
                         },
                         extraMenu: flagMenu(for:),
                         pictureCounts: app.tagPictureCounts) { tag in
            TagDetail(tag: tag, app: app, pictureTab: pictureTab)
        }
    }

    /// Flag submenu: a color (checked: the current one) or Remove Flag.
    private func flagMenu(for tag: Tag) -> [OutlineMenuItem] {
        let current = app.flag(ofTag: tag.id)?.color
        let canAdd = current != nil || app.flags.count < TagFlag.limit
        let colors: [OutlineMenuItem] = FlagColor.allCases.map { color in
            .choice(color.name, image: color.starImage, checked: color == current,
                    enabled: canAdd) {
                Task { await app.setFlag(color, forTag: tag.id) }
            }
        }
        return [.submenu("Flag", colors + [
            .separator,
            .action("Remove Flag", enabled: current != nil) {
                Task { await app.setFlag(nil, forTag: tag.id) }
            },
        ])]
    }

    var operations: EntryOperations<Tag> {
        let repository = app.repository
        return EntryOperations(
            noun: "tag",
            create: { values in
                try await repository.addTag(NewTag(identifier: values.identifier,
                                                   description: values.description,
                                                   parentID: values.parentID))
            },
            update: { tag, values in
                var tag = tag
                tag.identifier = values.identifier
                tag.description = values.description
                tag.parentID = values.parentID
                try await repository.updateTag(tag)
            },
            delete: { try await repository.deleteTag($0) })
    }
}

public struct GroupsView: View {
    let app: AppModel
    let selectFirst: Bool
    let isActive: Bool
    /// Require a group in the pictures tab's filter (context menu, ⇧⌘L).
    let addToPictureFilter: ((PictureGroup) -> Void)?
    /// The context menu of the pictures acts like the Pictures tab's.
    let pictureTab: PictureTabLink?
    @State private var filter: EntryFilter<PictureGroup>

    init(app: AppModel, selectFirst: Bool = false, isActive: Bool = true,
         addToPictureFilter: ((PictureGroup) -> Void)? = nil, pictureTab: PictureTabLink? = nil) {
        self.app = app
        self.selectFirst = selectFirst
        self.isActive = isActive
        self.addToPictureFilter = addToPictureFilter
        self.pictureTab = pictureTab
        let repository = app.repository
        _filter = State(initialValue: EntryFilter { query in
            var personIDs: [Int]?
            if !query.person.isEmpty {
                personIDs = PersonSearch.named(query.person,
                                               in: try await repository.allPersons()).map(\.id)
            }
            return try await repository.groups(
                matching: query.identifier, description: query.description,
                allTags: query.tagIDs.sorted(), anyPerson: personIDs,
                withoutPictures: query.withoutPictures, limit: query.limit)
        })
    }

    public var body: some View {
        // Read here, not in the rows: SwiftUI then redraws them for new flags.
        let (flags, flaggedTags) = (app.flags, app.groupFlagTags)
        HierarchyBrowser(title: "Groups", tree: app.groupTree, app: app,
                         operations: operations, filter: filter, tagTree: app.tagTree,
                         selectFirst: selectFirst, isActive: isActive,
                         addToPictureFilter: addToPictureFilter,
                         flagSlots: { TagFlag.slots(flags, for: flaggedTags[$0] ?? []) },
                         pictureCounts: app.groupPictureCounts) { group in
            GroupDetail(group: group, app: app, pictureTab: pictureTab)
        }
    }

    var operations: EntryOperations<PictureGroup> {
        let repository = app.repository
        return EntryOperations(
            noun: "group",
            create: { values in
                try await repository.addGroup(NewGroup(identifier: values.identifier,
                                                       description: values.description,
                                                       parentID: values.parentID))
            },
            update: { group, values in
                var group = group
                group.identifier = values.identifier
                group.description = values.description
                group.parentID = values.parentID
                try await repository.updateGroup(group)
            },
            delete: { try await repository.deleteGroup($0) })
    }
}

/// Number of example pictures shown in a detail view.
let detailPictureLimit = 200

struct TagDetail: View {
    let tag: Tag
    let app: AppModel
    var pictureTab: PictureTabLink?
    @State private var pictureCount: Int?
    @State private var groups: [PictureGroup] = []
    @State private var pictures: [PictureRecord] = []
    @State private var selection: Set<Int> = []

    var body: some View {
        VSplitView {
            Form {
                LabeledContent("Path", value: app.tagPath(tag))
                FlagPicker(tag: tag, app: app)
                LabeledContent("Pictures", value: pictureCount.map(String.init) ?? "…")
                LabeledContent("Groups") {
                    NameList(names: groups.map(app.groupPath).sorted())
                }
            }
            .formStyle(.grouped)
            .frame(minHeight: 120)
            PictureSample(pictures: pictures, total: pictureCount, selection: $selection,
                          flags: app.flags, app: app, pictureTab: pictureTab,
                          changed: load)
        }
        .task(id: tag) {
            pictureCount = nil
            await load()
        }
    }

    private func load() async {
        await app.perform {
            async let count = app.repository.numberOfPictures(withTag: tag.id)
            async let withTag = app.repository.groups(withTag: tag.id)
            async let sample = app.repository.pictures(
                matching: PictureFilter(limit: detailPictureLimit, tagIDs: [tag.id]))
            (pictureCount, groups, pictures) = try await (count, withTag, sample)
        }
    }
}

struct GroupDetail: View {
    let group: PictureGroup
    let app: AppModel
    var pictureTab: PictureTabLink?
    @State private var pictureCount: Int?
    @State private var tagSelection = AssignmentSelection.empty
    @State private var pictures: [PictureRecord] = []
    @State private var selection: Set<Int> = []

    var body: some View {
        VSplitView {
            HSplitView {
                Form {
                    LabeledContent("Path", value: app.groupPath(group))
                    LabeledContent("Pictures", value: pictureCount.map(String.init) ?? "…")
                }
                .formStyle(.grouped)
                .frame(minWidth: 200)
                // Python's GroupEditor saves tag changes at once; so does this.
                AssignmentOutline(title: "Tags", tree: app.tagTree,
                                  state: tagSelection.state(of:), toggle: toggleTag,
                                  counts: app.tagPictureCounts)
                    .padding(.horizontal, 10)
            }
            .frame(minHeight: 180)
            PictureSample(pictures: pictures, total: pictureCount, selection: $selection,
                          flags: app.flags, app: app, pictureTab: pictureTab,
                          changed: load)
        }
        .task(id: group) {
            pictureCount = nil
            await load()
        }
    }

    private func load() async {
        await app.perform {
            async let count = app.repository.numberOfPictures(inGroup: group.id)
            async let groupTags = app.repository.tags(forGroup: group.id)
            async let sample = app.repository.pictures(
                matching: PictureFilter(limit: detailPictureLimit, groupIDs: [group.id]))
            let (loadedCount, tags, loadedPictures) = try await (count, groupTags, sample)
            pictureCount = loadedCount
            tagSelection = AssignmentSelection(memberSets: [Set(tags.map(\.id))])
            pictures = loadedPictures
        }
    }

    private func toggleTag(_ id: Int) {
        var changed = tagSelection
        changed.toggle(id, parents: app.tagParents)
        tagSelection = changed
        Task {
            await app.perform {
                try await app.repository.changeTags(forGroup: group.id, adding: changed.adding,
                                                    removing: changed.removing)
            }
            await load()
            await app.reloadFlags()  // the group's stars
        }
    }
}

/// The Pictures tab, for the picture lists of the Tags, Groups and Persons
/// tabs: their context menu acts through its model, as the Pictures tab's
/// own list does, and Find Person… shows the person's pictures there.
@MainActor struct PictureTabLink {
    let model: PicturesModel
    /// Switch to the Pictures tab.
    let show: () -> Void
}

/// The first pictures of a tag, group or person, with a note when there
/// are more, as a table or as thumbnails. The Tags, Groups and Persons tabs
/// share the choice, independent of the Pictures tab. With `pictureTab`
/// the context menu has the Pictures tab's items.
struct PictureSample: View {
    let pictures: [PictureRecord]
    let total: Int?
    @Binding var selection: Set<Int>
    /// Pictures in which this person is identified get a colored icon.
    var highlightedPersonID: Int?
    /// Flags of the database: stars in front of the rows.
    var flags: [TagFlag] = []
    var app: AppModel?
    var pictureTab: PictureTabLink?
    /// The person whose confirmed pictures are listed: offers Not ….
    var person: Person?
    /// Pictures were deleted, rehashed or renamed: load them again.
    var changed: () async -> Void = {}
    @AppStorage("samplePictureListMode") private var listMode = PictureListMode.table
    @AppStorage("sampleThumbnailSize") private var thumbnailSize = 96.0
    @State private var handle = PictureListHandle()
    @State private var confirmingDelete = false
    @State private var confirmingRejection = false
    /// Picture of the Find Person sheet.
    @State private var personPicture: PictureRecord?
    /// Plan of Unify Numbering… while asking.
    @State private var numbering: NumberingRequest?
    /// Pictures of Change Paths…
    @State private var pathChange: PathChangeRequest?
    /// Pictures for Show in Picture List while asking Replace or Append.
    @State private var picturesToShow: [PictureRecord] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(note).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if pictureTab != nil {
                    Button("Show in Picture List", systemImage: "arrow.up.forward.square") {
                        showInPictureList()
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .disabled(selection.isEmpty)
                    .help("Show the selected pictures in the Pictures tab for editing")
                }
                PictureListModeControls(mode: $listMode, thumbnailSize: $thumbnailSize)
                    .controlSize(.small)
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
            switch listMode {
            case .table:
                PictureTable(pictures: pictures, selection: $selection, actions: actions,
                             handle: handle, highlightedPersonID: highlightedPersonID,
                             flags: flags)
            case .thumbnails:
                PictureGrid(pictures: pictures, selection: $selection, actions: actions,
                            handle: handle, thumbnailSize: thumbnailSize, flags: flags)
            }
        }
        .frame(minHeight: 160)
        .sheet(item: $numbering) { request in
            if let model = pictureTab?.model {
                NumberingSheet(plan: request.plan) {
                    let done = await model.applyNumbering(request.plan)
                    await changed()
                    return done
                }
            }
        }
        .sheet(item: $pathChange) { request in
            if let model = pictureTab?.model {
                PathChangeSheet(model: model, request: request) { await changed() }
            }
        }
        .pictureDeletionDialogs(isPresented: $confirmingDelete, count: selected.count) { trash in
            guard let model = pictureTab?.model else { return }
            let doomed = selected
            let next = handle.coordinator?.neighbor(afterRemoving: Set(doomed.map(\.id)))
            Task {
                selection.subtract(await model.delete(doomed, moveFilesToTrash: trash))
                await changed()
                // Keyboard navigation goes on from the neighbor.
                if selection.isEmpty, let next { selection = [next] }
            }
        }
        .confirmationDialog("The picture list already shows pictures",
                            isPresented: Binding(get: { !picturesToShow.isEmpty },
                                                 set: { if !$0 { picturesToShow = [] } })) {
            Button("Replace") { finishShowing(appending: false) }
            Button("Append") { finishShowing(appending: true) }
            Button("Cancel", role: .cancel) { picturesToShow = [] }
        } message: {
            Text("Replace the pictures in the Pictures tab with the \(picturesToShow.count) "
                 + "selected, or append them to the list?")
        }
        .confirmationDialog(rejectionTitle, isPresented: $confirmingRejection) {
            Button("Remove Name", role: .destructive) {
                guard let person, let model = pictureTab?.model else { return }
                let ids = selected.map(\.id)
                Task {
                    await model.rejectPerson(person, confirmedIn: ids)
                    selection.subtract(ids)
                    await changed()
                }
            }
        } message: {
            Text("PicDB remembers that the faces in the selected pictures are not this person.")
        }
        .sheet(item: $personPicture) { picture in
            if let app, let pictureTab {
                PersonSheet(picture: picture, app: app) { found in
                    pictureTab.show()
                    pictureTab.model.findPerson(found)
                }
                .onDisappear {
                    Task {
                        await pictureTab.model.personsChanged(inPicture: picture.id)
                        await changed()
                    }
                }
            }
        }
    }

    /// The Pictures tab's items; without `pictureTab` only those opening
    /// and showing files.
    private var actions: PictureListActions {
        guard let model = pictureTab?.model, app != nil else { return PictureListActions() }
        return PictureListActions(
            delete: { if !selection.isEmpty { confirmingDelete = true } },
            recalculateHash: {
                let targets = selected
                Task {
                    await model.recalculateHashes(of: targets)
                    await changed()
                }
            },
            unifyNumbering: {
                let targets = selected
                Task {
                    if let plan = await model.numberingPlan(for: targets) {
                        numbering = NumberingRequest(plan: plan)
                    }
                }
            },
            changePaths: {
                let targets = selected
                if model.canChangePaths(of: targets) {
                    pathChange = PathChangeRequest(targets: targets)
                }
            },
            findPerson: { personPicture = $0 },
            personActions: person.map { person in
                [PictureListActions.PersonAction(
                    title: "Not \(person.identifier)", applies: { !$0.isEmpty },
                    action: { confirmingRejection = true })]
            } ?? [],
            showInPictureList: showInPictureList)
    }

    private var selected: [PictureRecord] { pictures.filter { selection.contains($0.id) } }

    /// The selection to the Pictures tab; asks Replace or Append when its
    /// list is not empty.
    private func showInPictureList() {
        guard let model = pictureTab?.model, !selected.isEmpty else { return }
        if model.pictures.isEmpty {
            show(selected, appending: false)
        } else {
            picturesToShow = selected
        }
    }

    private func finishShowing(appending: Bool) {
        let shown = picturesToShow
        picturesToShow = []
        show(shown, appending: appending)
    }

    private func show(_ shown: [PictureRecord], appending: Bool) {
        guard let pictureTab, !shown.isEmpty else { return }
        pictureTab.model.show(shown, appending: appending)
        pictureTab.show()
    }

    private var rejectionTitle: String {
        let count = selected.count
        return "Remove the name \(person?.identifier ?? "") from "
            + "\(count) confirmed picture\(count == 1 ? "" : "s")?"
    }

    private var note: String {
        if let total, total > pictures.count {
            return "First \(pictures.count) of \(total) pictures by path"
        }
        return "\(pictures.count) picture\(pictures.count == 1 ? "" : "s")"
    }
}

struct NameList: View {
    let names: [String]

    var body: some View {
        if names.isEmpty {
            Text("—").foregroundStyle(.secondary)
        } else {
            Text(names.joined(separator: "\n"))
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}

/// The filter fields above the outline (collapsed by default).
struct FilterSection<Entry: HierarchyEntry>: View {
    @Bindable var filter: EntryFilter<Entry>
    let app: AppModel
    /// Groups only, with the person filter.
    let tagTree: [TreeNode<Tag>]?
    let isActive: Bool
    @State private var expanded = false
    @State private var personNames: [String] = []

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 6) {
                Form {
                    TextField("Identifier", text: $filter.query.identifier, prompt: Text("%"))
                        .help("SQL LIKE pattern, e.g. 2024%")
                    TextField("Description", text: $filter.query.description, prompt: Text("%"))
                        .help("SQL LIKE pattern on the description")
                    TextField("Max. records", text: limitText, prompt: Text("all"))
                        .frame(maxWidth: 180)
                    Toggle("Without pictures", isOn: $filter.query.withoutPictures)
                        .help("Only entries no picture is assigned to; entries above them "
                              + "are shown for orientation")
                    if tagTree != nil {
                        LabeledContent("Person") {
                            PersonNameField(name: $filter.query.person, names: personNames,
                                            placeholder: "any", onSubmit: apply)
                        }
                        .help("Groups with pictures of this person: a name, an alias or part of it")
                    }
                }
                .onSubmit(apply)
                if let tagTree {
                    AssignmentOutline(title: "Required tags", tree: tagTree,
                                      state: { filter.query.tagIDs.contains($0) ? .on : .off },
                                      toggle: toggleTag, onlyLabel: "Selected only",
                                      showOnlyAssigned: false, counts: app.tagPictureCounts)
                        .frame(height: 170)
                }
                HStack {
                    Spacer()
                    Button("Reset") { filter.reset() }
                        .disabled(!filter.query.isActive && filter.matches == nil)
                    Button("Apply", action: apply)
                }
            }
            .padding(.top, 4)
        } label: {
            HStack {
                Text("Filter")
                if filter.matches != nil {
                    Text("active").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        // Again when the tab is shown: persons may have been named meanwhile.
        .task(id: [expanded, isActive]) { await loadPersonNames() }
    }

    /// Names for the Person field. Without the person tables there are none;
    /// applying the filter then explains why.
    private func loadPersonNames() async {
        guard expanded, isActive, tagTree != nil else { return }
        personNames = PersonSearch.names((try? await app.repository.allPersons()) ?? [])
    }

    private var limitText: Binding<String> {
        Binding(get: { filter.query.limit.map(String.init) ?? "" },
                set: { filter.query.limit = Int($0.trimmingCharacters(in: .whitespaces)) })
    }

    private func toggleTag(_ id: Int) {
        if filter.query.tagIDs.contains(id) {
            filter.query.tagIDs.remove(id)
        } else {
            filter.query.tagIDs.insert(id)
        }
    }

    private func apply() {
        Task { await filter.apply(app: app) }
    }
}
