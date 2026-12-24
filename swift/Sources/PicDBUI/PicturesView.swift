// The pictures tab: filter pane | picture list | editor and preview.

import AppKit
import PicDBCore
import SwiftUI

public struct PicturesView: View {
    @State private var model: PicturesModel
    @State private var confirmingDelete = false
    @State private var confirmingRejection = false
    @State private var showingImport = false
    @State private var numbering: NumberingRequest?
    @State private var pathChange: PathChangeRequest?
    @State private var showingPersonByName = false
    /// Person chosen at the start of that sheet.
    @State private var searchedPerson: Person?
    /// Picture of the Find Person sheet.
    @State private var personPicture: PictureRecord?
    @State private var listHandle = PictureListHandle()
    @AppStorage("pictureListMode") private var listMode = PictureListMode.table
    @AppStorage("thumbnailSize") private var thumbnailSize = 128.0
    @FocusState private var filterFocused: Bool
    let app: AppModel
    let automation: [String]
    /// Whether this tab is shown; only then it offers menu-bar commands.
    let isActive: Bool

    /// - Parameter model: shared with the Groups and Tags tabs, which add
    ///   entries to the filter; nil creates one.
    public init(app: AppModel, model: PicturesModel? = nil, automation: [String] = [],
                isActive: Bool = true) {
        self.app = app
        self.automation = automation
        self.isActive = isActive
        _model = State(initialValue: model ?? PicturesModel(app: app))
    }

    public var body: some View {
        HSplitView {
            FilterPane(model: model, app: app, pathFocused: $filterFocused)
                .frame(minWidth: 260, idealWidth: 300, maxWidth: 600)
            VStack(spacing: 0) {
                listHeader
                pictureList
                    .overlay {
                        if let activity = model.activity {
                            ActivityOverlay(activity: activity) { model.cancelSearch() }
                        }
                    }
            }
            .frame(minWidth: 420)
            VSplitView {
                PictureEditor(model: model, app: app)
                    .frame(minHeight: 460, idealHeight: 560)
                PicturePreview(picture: model.selectedPicture)
                    .frame(minHeight: 160)
            }
            .frame(minWidth: 380, idealWidth: 560)
        }
        .toolbar { toolbar }
        .background(ToolbarToolTips(tips: Self.toolbarTips))
        .focusedSceneValue(\.picturesCommands, isActive ? commands : nil)
        .task(id: model.selection) { await model.selectionChanged() }
        .onChange(of: model.filteredLoads) { focusList() }
        .onChange(of: model.listFocusRequested, initial: true) {
            guard model.listFocusRequested else { return }
            model.listFocusRequested = false
            focusList()
        }
        .task { await runAutomation() }
        .pictureDeletionDialogs(isPresented: $confirmingDelete, count: model.selection.count) {
            trash in
            let next = listHandle.coordinator?.neighbor(afterRemoving: model.selection)
            Task { await model.deleteSelected(moveFilesToTrash: trash, thenSelect: next) }
        }
        .confirmationDialog(rejectionTitle, isPresented: $confirmingRejection) {
            Button("Remove Name", role: .destructive) { Task { await model.rejectPerson() } }
        } message: {
            Text("PicDB remembers that the faces in the selected pictures are not this person.")
        }
        .alert(model.notice?.title ?? "", isPresented: Binding(
            get: { model.notice != nil },
            set: { if !$0 { model.notice = nil } })) {
            Button("OK") { model.notice = nil }
        } message: {
            Text(model.notice?.message ?? "")
        }
        .sheet(isPresented: $showingImport) {
            ImportSheet(model: model)
        }
        .sheet(item: $numbering) { request in
            NumberingSheet(plan: request.plan) { await model.applyNumbering(request.plan) }
        }
        .sheet(item: $pathChange) { request in
            PathChangeSheet(model: model, request: request)
        }
        .sheet(isPresented: $showingPersonByName) {
            PersonByNameSheet(app: app, initial: searchedPerson) { model.findPerson($0, scan: $1) }
        }
        .onChange(of: model.requestedPerson, initial: true) {
            guard let person = model.requestedPerson else { return }
            model.requestedPerson = nil
            findByName(person)
        }
        .sheet(item: $personPicture) { picture in
            PersonSheet(picture: picture, app: app) { model.findPerson($0) }
                .onDisappear { Task { await model.personsChanged(inPicture: picture.id) } }
        }
    }

    private var commands: PicturesCommandContext {
        PicturesCommandContext(
            model: model,
            focusFilter: { filterFocused = true },
            importPictures: { showingImport = true },
            delete: { if !model.selection.isEmpty { confirmingDelete = true } },
            quickLook: { listHandle.view?.showQuickLook() },
            listMode: $listMode,
            focusList: focusList,
            findPerson: canFindPerson ? { personPicture = model.selectedPicture } : nil,
            findPersonByName: { findByName(nil) },
            unifyNumbering: unifyNumbering,
            changePaths: { changePaths() })
    }

    /// Change Paths… of the selected pictures.
    private func changePaths(_ rule: PathRewriting.Rule = .init()) {
        let targets = model.selectedPictures
        guard model.canChangePaths(of: targets) else { return }
        pathChange = PathChangeRequest(targets: targets, rule: rule)
    }

    /// Unify Numbering… of the selected pictures: plan, then ask.
    private func unifyNumbering() {
        let targets = model.selectedPictures
        guard !targets.isEmpty else { return }
        Task {
            if let plan = await model.numberingPlan(for: targets) {
                numbering = NumberingRequest(plan: plan)
            }
        }
    }

    /// One local image is selected.
    private var canFindPerson: Bool {
        model.selectedPicture.map { FaceRecognition.canSearch($0.path) } ?? false
    }

    private func findByName(_ person: Person?) {
        searchedPerson = person
        showingPersonByName = true
    }

    /// Keyboard focus to the table or thumbnails. Waits for the current
    /// SwiftUI update, so the list already shows the latest pictures.
    private func focusList() {
        Task { @MainActor in listHandle.coordinator?.focus() }
    }

    /// Table or thumbnails; both share selection, menu and keys.
    @ViewBuilder
    private var pictureList: some View {
        switch listMode {
        case .table:
            PictureTable(pictures: model.pictures, selection: $model.selection,
                         actions: listActions, handle: listHandle,
                         highlightedPersonID: model.listedPerson?.id, flags: app.flags)
        case .thumbnails:
            PictureGrid(pictures: model.pictures, selection: $model.selection,
                        actions: listActions, handle: listHandle,
                        thumbnailSize: thumbnailSize, flags: app.flags)
        }
    }

    private var listActions: PictureListActions {
        PictureListActions(
            delete: { confirmingDelete = true },
            recalculateHash: { Task { await model.recalculateHashes() } },
            unifyNumbering: unifyNumbering,
            changePaths: { changePaths() },
            findPerson: { personPicture = $0 },
            personActions: model.listedPerson.map { person in
                [PictureListActions.PersonAction(
                    title: "Confirm as \(person.identifier)",
                    applies: { model.isSuggested($0) },
                    action: { Task { await model.confirmPerson() } }),
                 PictureListActions.PersonAction(
                    title: "Not \(person.identifier)",
                    applies: { !$0.isEmpty },
                    action: rejectPerson)]
            } ?? [])
    }

    /// Suggestions are rejected at once; names the user gave only after asking.
    private func rejectPerson() {
        if model.selectedConfirmed.isEmpty {
            Task { await model.rejectPerson() }
        } else {
            confirmingRejection = true
        }
    }

    private var rejectionTitle: String {
        let count = model.selectedConfirmed.count
        return "Remove the name \(model.listedPerson?.identifier ?? "") from "
            + "\(count) confirmed picture\(count == 1 ? "" : "s")?"
    }

    /// Development-only steps for window snapshots.
    private func runAutomation() async {
        if automation.contains("thumbnails") { listMode = .thumbnails }
        if automation.contains("table") { listMode = .table }
        defer {
            if automation.contains("person-name") { findByName(nil) }
            if automation.contains("person") { personPicture = model.selectedPicture }
            if automation.contains("numbering") { unifyNumbering() }
            // "paths:find=replacement" opens Change Paths… with that text rule,
            // "paths-ext:jpg" with a new extension.
            for step in automation where step.hasPrefix("paths:") {
                let parts = step.dropFirst(6).split(separator: "=", maxSplits: 1)
                changePaths(.init(find: String(parts.first ?? ""),
                                  replacement: parts.count > 1 ? String(parts[1]) : ""))
            }
            for step in automation where step.hasPrefix("paths-ext:") {
                changePaths(.init(kind: .fileExtension, replacement: String(step.dropFirst(10))))
            }
        }
        guard automation.contains("load") else { return }
        model.load()
        while model.isLoading { try? await Task.sleep(for: .milliseconds(50)) }
        // "select" picks the first row, "select:N" the N-th (0-based),
        // "select:N-M" a range.
        for step in automation where step == "select" || step.hasPrefix("select:") {
            let spec = step == "select" ? "0" : String(step.dropFirst(7))
            let bounds = spec.split(separator: "-").compactMap { Int($0) }
            guard let first = bounds.first else { continue }
            let range = first...(bounds.last ?? first)
            model.selection = Set(range.filter(model.pictures.indices.contains)
                .map { model.pictures[$0].id })
        }
    }

    private var listHeader: some View {
        HStack {
            Text(model.listing.title).font(.headline)
            if let note = model.listingNote { Text(note).foregroundStyle(.secondary) }
            if model.isLoading { ProgressView().controlSize(.small) }
            Spacer()
            Text(countText).foregroundStyle(.secondary).monospacedDigit()
            PictureListModeControls(mode: $listMode, thumbnailSize: $thumbnailSize)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private var countText: String {
        let count = model.pictures.count
        let selected = model.selection.count
        let base = "\(count) picture\(count == 1 ? "" : "s")"
        return selected > 1 ? "\(selected) of \(base) selected" : base
    }

    /// Hover tips of the toolbar items, by label (`ToolbarToolTips`).
    static let toolbarTips = [
        "Load Pictures": "Load pictures matching the filter (⌘L, ⏎ in a filter field)",
        "Find": "Find missing, modified, duplicate or untagged pictures, or a person",
        "Import New Pictures…": "Register media files of a folder that are not in the database yet (⌘I)",
        "Delete…": "Delete the selected pictures (⌫ in the list)",
        "Reset": "Reset filter and list (⌘R)",
    ]

    private func tip(_ label: String) -> String { Self.toolbarTips[label] ?? "" }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            Button("Load Pictures", systemImage: "arrow.down.circle") { model.load() }
                .help(tip("Load Pictures"))
            Menu("Find", systemImage: "magnifyingglass") {
                Button("Missing Files (⇧⌘M)") { model.findMissing() }
                Button("Modified Files (⇧⌘H)") { model.findModified() }
                Button("Duplicates (⇧⌘D)") { model.findDuplicates() }
                Button("Pictures Without Tags (⇧⌘U)") { model.findUntagged() }
                Divider()
                Button("Person in Selected Picture… (⇧⌘P)") { personPicture = model.selectedPicture }
                    .disabled(!canFindPerson)
                Button("Person by Name… (⌥⌘P)") { findByName(nil) }
            }
            .help(tip("Find"))
            Button("Import New Pictures…", systemImage: "square.and.arrow.down.on.square") {
                showingImport = true
            }
            .help(tip("Import New Pictures…"))
            Button("Delete…", systemImage: "trash") { confirmingDelete = true }
                .disabled(model.selection.isEmpty)
                .help(tip("Delete…"))
            Button("Reset", systemImage: "arrow.counterclockwise") { model.reset() }
                .help(tip("Reset"))
        }
    }
}

/// Editor for the selection (Python: PictureMetadataEditor). One picture:
/// identifier, path, description, tags and groups. Several: tags and groups
/// for all of them; partly assigned entries show a dash.
struct PictureEditor: View {
    @Bindable var model: PicturesModel
    let app: AppModel

    var body: some View {
        if model.editedIDs.isEmpty {
            ContentUnavailableView("No picture selected", systemImage: "info.circle")
        } else {
            VStack(spacing: 0) {
                if let picture = model.selectedPicture, model.draft != nil {
                    fields(picture)
                } else {
                    Text("\(model.editedIDs.count) pictures: changes apply to all of them")
                        .font(.headline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                HSplitView {
                    AssignmentOutline(title: "Tags", tree: app.tagTree,
                                      state: model.tagSelection.state(of:),
                                      toggle: model.toggleTag, counts: app.tagPictureCounts)
                    AssignmentOutline(title: "Groups", tree: app.groupTree,
                                      state: model.groupSelection.state(of:),
                                      toggle: model.toggleGroup, counts: app.groupPictureCounts)
                }
                .padding(.horizontal, 10)
                actionBar
            }
        }
    }

    private func fields(_ picture: PictureRecord) -> some View {
        Form {
            // Identifier and ID share one row to save height.
            HStack(spacing: 12) {
                Text("Identifier").fixedSize()
                TextField("Identifier", text: draftBinding(\.identifier))
                    .labelsHidden()
                Divider().frame(height: 14)
                Text("ID").fixedSize()
                Text(String(picture.id))
                    .textSelection(.enabled)
                    .fixedSize()
            }
            TextField("Path", text: draftBinding(\.path))
            DescriptionEditor(text: draftBinding(\.description), lines: 2)
            if !model.persons.isEmpty {
                LabeledContent("Persons") {
                    Text(model.persons.map(\.identifier).joined(separator: ", "))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(personDetails)
                }
            }
            LabeledContent("Size") {
                Text(sizeText).textSelection(.enabled)
            }
            // Not LabeledContent: a narrow form moves its content below the
            // label; here the value shortens instead. Only with text, as
            // Persons, to save height.
            if let text = model.pictureText, !text.isEmpty {
                oneLineRow("Text") {
                    PictureTextField(model: model, text: text)
                }
            }
            oneLineRow("Hash") {
                OneLineField(name: "hash", value: picture.hash, monospaced: true)
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        // Natural height for the fields; the outlines get the rest.
        .fixedSize(horizontal: false, vertical: true)
    }

    private func oneLineRow(_ label: String, @ViewBuilder content: () -> some View)
        -> some View {
        HStack(spacing: 12) {
            Text(label).fixedSize()
            content().frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    /// File size and picture size, e.g. "2.4 MB · 4032 × 3024 pixels".
    private var sizeText: String {
        guard let properties = model.properties else { return "—" }
        return properties.displayText
    }

    /// One line per person: name, aliases and description.
    private var personDetails: String {
        model.persons.map { person in
            var text = person.allNames.joined(separator: ", ")
            if let description = person.description { text += " – \(description)" }
            return text
        }.joined(separator: "\n")
    }

    private func draftBinding(_ key: WritableKeyPath<PicturesModel.Draft, String>)
        -> Binding<String> {
        Binding(get: { model.draft?[keyPath: key] ?? "" },
                set: { model.draft?[keyPath: key] = $0 })
    }

    private var actionBar: some View {
        HStack {
            if model.isSaving { ProgressView().controlSize(.small) }
            Spacer()
            Button("Revert") { Task { await model.revert() } }
                .disabled(!model.isDirty || model.isSaving)
            Button("Save") {
                Task {
                    await commitPendingEdits()
                    await model.save()
                }
            }
                .keyboardShortcut("s", modifiers: .command)
                .buttonStyle(.borderedProminent)
                .disabled(!model.isDirty || model.isSaving)
        }
        .padding(10)
    }
}

/// A long value (a hash) on one line, shortened in the middle when it does
/// not fit; a click shows the whole value in a popover, selectable and with
/// a Copy button.
struct OneLineField: View {
    /// What it is, for help and accessibility, e.g. "hash".
    let name: String
    let value: String?
    var monospaced = false
    @State private var showingFull = false

    var body: some View {
        if let value, !value.isEmpty {
            Button { showingFull = true } label: {
                Text(value)
                    .font(monospaced ? .caption.monospaced() : .body)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Click to show the whole \(name)")
            .accessibilityLabel("\(name.capitalized) \(value)")
            .popover(isPresented: $showingFull, arrowEdge: .bottom) {
                HStack(alignment: .top) {
                    ScrollView {
                        Text(value)
                            .font(monospaced ? .body.monospaced() : .body)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(width: 360)
                    .frame(maxHeight: 320)
                    .fixedSize(horizontal: false, vertical: true)
                    Button("Copy", systemImage: "doc.on.doc") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(value, forType: .string)
                    }
                    .labelStyle(.iconOnly)
                    .help("Copy the \(name)")
                }
                .padding(12)
            }
        } else {
            Text("—").foregroundStyle(.secondary)
        }
    }
}

/// The text recognized in the edited picture on one line, shortened at the
/// end; a click opens it in a popover for correcting it (Save stores it at
/// once, Recognize Again replaces it with a fresh recognition).
struct PictureTextField: View {
    let model: PicturesModel
    /// The picture's text, not empty.
    let text: String
    @State private var editing = false

    var body: some View {
        Button { editing = true } label: {
            HStack(spacing: 4) {
                if model.pictureTextIsEdited {
                    Image(systemName: "pencil").help("Corrected by hand")
                }
                Text(text.replacingOccurrences(of: "\n", with: " · "))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help("Click to show and correct the text")
        .accessibilityLabel("Text \(text)")
        .popover(isPresented: $editing, arrowEdge: .bottom) {
            TextCorrectionEditor(
                original: text, isEdited: model.pictureTextIsEdited,
                save: { corrected in
                    editing = false
                    Task { await model.saveText(corrected) }
                },
                recognizeAgain: {
                    editing = false
                    Task { await model.recognizeTextAgain() }
                },
                cancel: { editing = false })
        }
    }
}

/// Content of the Text popover. Owns its draft, initialized from the text
/// when the popover opens: a draft set by the row in the same click was
/// not there yet when the popover's editor appeared (empty editor).
struct TextCorrectionEditor: View {
    let original: String
    let isEdited: Bool
    let save: (String) -> Void
    let recognizeAgain: () -> Void
    let cancel: () -> Void
    @State private var draft: String

    init(original: String, isEdited: Bool, save: @escaping (String) -> Void,
         recognizeAgain: @escaping () -> Void, cancel: @escaping () -> Void) {
        self.original = original
        self.isEdited = isEdited
        self.save = save
        self.recognizeAgain = recognizeAgain
        self.cancel = cancel
        _draft = State(initialValue: original)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(isEdited ? "Text in the picture (corrected)" : "Text in the picture (recognized)")
                .font(.headline)
            TextEditor(text: $draft)
                .font(.body)
                .frame(width: 420, height: 200)
                .accessibilityLabel("Text in the picture")
            HStack {
                Button("Recognize Again", action: recognizeAgain)
                    .help("Recognize the text again; replaces your corrections")
                Spacer()
                Button("Cancel", role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save(draft) }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(draft == original)
                    .help("Store the corrected text (⌘Return)")
            }
        }
        .padding(12)
    }
}

/// Tag or group outline with checkboxes for an editor.
struct AssignmentOutline<Entry: HierarchyEntry>: View {
    let title: String
    let tree: [TreeNode<Entry>]
    let state: (Int) -> CheckState
    let toggle: (Int) -> Void
    var onlyLabel = "Assigned only"
    /// Pictures per entry (`AppModel.tagPictureCounts`); nil shows no counts.
    let counts: [Int: Int]?
    @State private var query = ""
    @State private var onlyAssigned: Bool
    @State private var folding = OutlineFolding()

    init(title: String, tree: [TreeNode<Entry>], state: @escaping (Int) -> CheckState,
         toggle: @escaping (Int) -> Void, onlyLabel: String = "Assigned only",
         showOnlyAssigned: Bool = true, counts: [Int: Int]? = nil) {
        self.title = title
        self.tree = tree
        self.state = state
        self.toggle = toggle
        self.counts = counts
        self.onlyLabel = onlyLabel
        _onlyAssigned = State(initialValue: showOnlyAssigned)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Toggle(onlyLabel, isOn: $onlyAssigned)
                    .toggleStyle(.checkbox).controlSize(.small)
                    .help("Show only assigned entries (and their parents)")
                FoldButton(tree: visibleTree, folding: $folding, reduced: isReduced)
            }
            TextField("Search \(title.lowercased())", text: $query)
                .textFieldStyle(.roundedBorder)
            HierarchyOutline(tree: visibleTree, folding: $folding, reduced: isReduced) { node in
                CheckRow(name: node.entry.identifier, state: state(node.id),
                         count: counts.map { $0[node.id] ?? 0 }) {
                    toggle(node.id)
                }
                .help(node.entry.description ?? "")
            }
            .onChange(of: query) { $folding.resetReduced() }
            .onChange(of: onlyAssigned) { $folding.resetReduced() }
        }
        .frame(minWidth: 180)
        .padding(.vertical, 6)
    }

    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    /// A search or the "assigned only" view: unfolded to show what it found.
    private var isReduced: Bool { isSearching || onlyAssigned }

    private var visibleTree: [TreeNode<Entry>] {
        let searched = TreeNode.filter(tree, matching: query)
        // While searching, show every match so entries can be assigned.
        guard onlyAssigned, !isSearching else { return searched }
        // Only the assigned entries, not their whole subtrees: assignments
        // include the ancestors, so a root would bring in all its children.
        var assigned = Set<Int>()
        func collect(_ nodes: [TreeNode<Entry>]) {
            for node in nodes {
                if state(node.id) != .off { assigned.insert(node.id) }
                collect(node.children ?? [])
            }
        }
        collect(searched)
        return TreeNode.filter(searched, keeping: assigned)
    }
}

/// Number of pictures of a tag or group, at the end of its outline row.
struct PictureCountLabel: View {
    let count: Int

    var body: some View {
        Text("\(count)")
            .font(.caption).monospacedDigit()
            .foregroundStyle(count == 0 ? .tertiary : .secondary)
            .help("\(count) picture\(count == 1 ? "" : "s")")
    }
}

struct CheckRow: View {
    let name: String
    let state: CheckState
    /// Pictures of the entry; nil shows none.
    var count: Int? = nil
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: toggle) {
                Image(systemName: symbol)
                    .foregroundStyle(state == .off ? Color.secondary : Color.accentColor)
                    .frame(width: 16)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("\(name): \(accessibility)")
            Text(name).lineLimit(1)
            if let count {
                Spacer(minLength: 8)
                PictureCountLabel(count: count)
            }
        }
    }

    private var symbol: String {
        switch state {
        case .on: "checkmark.square.fill"
        case .mixed: "minus.square.fill"
        case .off: "square"
        }
    }

    private var accessibility: String {
        switch state {
        case .on: "assigned"
        case .mixed: "assigned to some"
        case .off: "not assigned"
        }
    }
}

/// Progress of a running search over the picture list, with Cancel.
struct ActivityOverlay: View {
    let activity: PicturesModel.Activity
    let cancel: () -> Void

    var body: some View {
        ZStack {
            Rectangle().fill(.background.opacity(0.6))
            VStack(alignment: .leading, spacing: 10) {
                if let total = activity.total {
                    ProgressView(value: Double(activity.done), total: Double(max(total, 1))) {
                        Text(activity.title)
                    } currentValueLabel: {
                        Text("\(activity.done) of \(total)").monospacedDigit()
                    }
                } else {
                    ProgressView {
                        Text(activity.title)
                    }
                    .progressViewStyle(.linear)
                }
                HStack {
                    Spacer()
                    Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                }
            }
            .padding(16)
            .frame(width: 320)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            .shadow(radius: 6)
        }
    }
}

/// Find new pictures (Python: folder dialog, "search subfolders?" and a
/// summary message), with progress.
struct ImportSheet: View {
    let model: PicturesModel
    @Environment(\.dismiss) private var dismiss
    @State private var folder: URL?
    @State private var recursive = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Import New Pictures").font(.title2.bold())
            HStack {
                Text(folder?.path ?? "No folder chosen")
                    .lineLimit(1).truncationMode(.head)
                    .foregroundStyle(folder == nil ? .secondary : .primary)
                Spacer()
                // Return chooses the folder first, then imports.
                Button("Choose Folder…", action: chooseFolder)
                    .keyboardShortcut(folder == nil ? .defaultAction : nil)
            }
            Toggle("Include subfolders", isOn: $recursive)
            Text("Imports up to \(model.limit) files not in the database yet (Max. records "
                 + "of the filter), the first ones by path. Files are hashed for duplicate "
                 + "detection.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Label(model.importTagPath.map { "New pictures get the tag \($0)." }
                      ?? "New pictures get no tag.",
                  systemImage: "tag")
                .font(.callout).foregroundStyle(.secondary)
                .help("Choose the tag in PicDB › Settings… (⌘,).")

            if let progress = model.importProgress {
                ProgressView(value: Double(progress.done),
                             total: Double(max(progress.total, 1))) {
                    Text(progress.total == 0 ? "Searching…"
                         : "Hashing \(progress.done) of \(progress.total)…")
                }
            } else if let report = model.importReport {
                ImportSummary(report: report, limit: model.limit)
            }

            HStack {
                HelpButton(topic: .importing)
                Spacer()
                // After an import Return closes the sheet.
                Button(isDone ? "Done" : "Cancel", action: close)
                    .keyboardShortcut(isDone ? .defaultAction : .cancelAction)
                    .disabled(model.importProgress != nil)
                Button("Import") {
                    guard let folder else { return }
                    Task { await model.importNewMedia(from: folder.path, recursive: recursive) }
                }
                .keyboardShortcut(folder == nil || isDone ? nil : .defaultAction)
                .disabled(folder == nil || model.importProgress != nil)
            }
        }
        .padding(20)
        .frame(width: 520)
        // Esc, also once Done has taken Return.
        .onExitCommand { if model.importProgress == nil { close() } }
    }

    private var isDone: Bool { model.importReport != nil }

    private func close() {
        model.dismissImportReport()
        dismiss()
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        if panel.runModal() == .OK {
            folder = panel.url
            model.dismissImportReport()  // ready for the next import
        }
    }
}

struct ImportSummary: View {
    let report: ImportReport
    let limit: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if report.nothingFound {
                Label("No new pictures found.", systemImage: "checkmark.circle")
            } else {
                Label("\(report.imported.count) new pictures imported.",
                      systemImage: "checkmark.circle.fill")
                if let tag = report.tag {
                    Label("Tagged \(tag.identifier).", systemImage: "tag")
                }
                if report.tagMissing {
                    Label("Not tagged: the import tag no longer exists.",
                          systemImage: "exclamationmark.triangle")
                }
                if !report.duplicates.isEmpty {
                    Label("\(report.duplicates.count) duplicates skipped.",
                          systemImage: "doc.on.doc")
                }
                if !report.unreadable.isEmpty {
                    Label("\(report.unreadable.count) unreadable files skipped.",
                          systemImage: "exclamationmark.triangle")
                        .help(report.unreadable.keys.sorted().joined(separator: "\n"))
                }
            }
            if report.limitReached {
                Label("Limit of \(limit) reached; more files may exist.",
                      systemImage: "ellipsis.circle")
            }
        }
    }
}
