// State of the pictures tab: filter criteria, the listed pictures and the
// current selection. Mirrors PictureManagement / PictureFilteredTreeView.

import Foundation
import Observation
import PicDBCore

/// Include/exclude state of a tag or group in the filter pane.
public enum FilterChoice: Sendable, Equatable {
    case include, exclude

    /// Next state when the row's control is clicked: none → include →
    /// exclude → none.
    public static func next(after choice: FilterChoice?) -> FilterChoice? {
        switch choice {
        case nil: .include
        case .include: .exclude
        case .exclude: nil
        }
    }
}

@MainActor @Observable
public final class PicturesModel {
    /// What the list currently shows.
    public enum Listing: Equatable, Sendable {
        case empty, filtered, missing, modified, duplicates, untagged, imported
        /// Taken over from the Tags, Groups or Persons tab.
        case collected
        case person(Person)

        public var title: String {
            switch self {
            case .empty: "No pictures loaded"
            case .filtered: "Filtered pictures"
            case .missing: "Missing files"
            case .modified: "Modified files (hash differs)"
            case .duplicates: "Duplicates (same hash)"
            case .untagged: "Pictures without tags"
            case .imported: "Imported pictures"
            case .collected: "Pictures from other tabs"
            case .person(let person): "Pictures of \(person.identifier)"
            }
        }
    }

    /// A running search, shown as a progress bar. `total` nil: indeterminate.
    public struct Activity: Equatable, Sendable {
        public var title: String
        public var done = 0
        public var total: Int?
    }

    /// Result message of a search that found nothing (shown as a dialog).
    public struct Notice: Equatable, Sendable {
        public var title: String
        public var message: String
    }

    public static let defaultLimit = 500

    // Filter criteria (defaults as in the Python filter pane).
    public var pathPattern = "%"
    public var descriptionPattern = "%"
    public var limit = PicturesModel.defaultLimit
    /// Description of what the pictures show; empty: not used.
    public var contentText = ""
    /// Words that must occur in the text recognized in the pictures.
    public var textWords = ""
    /// Analyze new and changed pictures before filtering by content.
    public var scanContent = true
    /// Load pictures and videos; both by default.
    public var includesPictures = true
    public var includesVideos = true
    @ObservationIgnored var contentEngine = ContentSearch.Engine.mobileCLIP
    public var tagChoices: [Int: FilterChoice] = [:]
    public var groupChoices: [Int: FilterChoice] = [:]

    public private(set) var pictures: [PictureRecord] = []
    public private(set) var listing: Listing = .empty
    public private(set) var isLoading = false
    /// Suggested pictures of the listed person: picture id to face id.
    private var suggestedFaces: [Int: Int] = [:]
    /// Files the last search for a person could not read.
    private var unreadableFiles = 0
    /// Set while a list filtered by content shows.
    private var contentNote: String?
    /// Counts finished Load Pictures runs, so the view can move the focus
    /// to the list afterwards.
    public private(set) var filteredLoads = 0
    /// Set by `show(_:appending:)`; the Pictures view moves the focus to
    /// the list and clears it (it may appear only after the tab switch).
    public var listFocusRequested = false
    public private(set) var activity: Activity?
    public var notice: Notice?
    /// The Persons tab asks for the Find Person by Name sheet.
    public var requestedPerson: Person?
    public var selection: Set<Int> = []

    // Editor for the selection (Python: PictureMetadataEditor). One picture:
    // fields and assignments; several: assignments only (mass assignment).

    /// Editable fields of a single picture.
    public struct Draft: Equatable, Sendable {
        public var identifier: String
        public var path: String
        public var description: String
    }

    public var draft: Draft?
    public private(set) var baseline: Draft?
    public var tagSelection = AssignmentSelection.empty
    public var groupSelection = AssignmentSelection.empty
    /// Pictures the editor was loaded for (sorted ids).
    public private(set) var editedIDs: [Int] = []
    public private(set) var isSaving = false
    /// Persons identified in the edited picture; empty for several pictures.
    public private(set) var persons: [Person] = []
    /// File and picture size of the edited picture; nil for several
    /// pictures, or if not measured yet.
    public private(set) var properties: PictureProperties?
    /// Text recognized in the edited picture ("" none); nil for several
    /// pictures, videos, or databases without the table.
    public private(set) var pictureText: String?
    /// The edited picture's text was corrected by the user.
    public private(set) var pictureTextIsEdited = false
    /// The edited picture's text is being recognized.
    public private(set) var isRecognizingText = false

    public var isDirty: Bool {
        draft != baseline || tagSelection.hasChanges || groupSelection.hasChanges
    }

    // Import (Python: find new pictures)
    public private(set) var importProgress: (done: Int, total: Int)?
    public private(set) var importReport: ImportReport?

    private let app: AppModel
    @ObservationIgnored private var loading: Task<Void, Never>?

    public init(app: AppModel) { self.app = app }

    /// The selected pictures in list order.
    public var selectedPictures: [PictureRecord] {
        pictures.filter { selection.contains($0.id) }
    }

    public var selectedPicture: PictureRecord? {
        guard selection.count == 1, let id = selection.first else { return nil }
        return pictures.first { $0.id == id }
    }

    /// The criteria as a repository filter.
    public var filter: PictureFilter {
        func ids(_ choices: [Int: FilterChoice], _ choice: FilterChoice) -> [Int] {
            choices.filter { $0.value == choice }.map(\.key).sorted()
        }
        return PictureFilter(
            path: pathPattern.isEmpty ? "%" : pathPattern,
            description: descriptionPattern.isEmpty ? "%" : descriptionPattern,
            limit: max(limit, 0),
            groupIDs: ids(groupChoices, .include), tagIDs: ids(tagChoices, .include),
            excludedGroupIDs: ids(groupChoices, .exclude),
            excludedTagIDs: ids(tagChoices, .exclude),
            includesPictures: includesPictures, includesVideos: includesVideos,
            textWords: textWords)
    }

    // MARK: Actions (buttons of the Python control frame)

    /// "load pictures": apply the filter.
    public func load() {
        let filter = filter
        let text = contentText.trimmed
        guard text.isEmpty else { return loadByContent(text, filter) }
        run(.filtered) { repo, _ in try await repo.pictures(matching: filter) }
    }

    /// Pictures passing the other criteria whose content fits the text, the
    /// best first. Only the pictures passing them are analyzed.
    private func loadByContent(_ text: String, _ filter: PictureFilter) {
        let engine = contentEngine
        let scan = scanContent
        let empty = Notice(
            title: "No Pictures Found",
            message: "No analyzed picture fits “\(text)”. Descriptions work best in English.")
        search(.filtered, activity: "Loading pictures…", whenEmpty: empty) { repo, report in
            try engine.prepare()
            let embedding = try await engine.text(text)
            var unreadable = 0
            if scan {
                unreadable = try await repo.scanContent(
                    of: repo.picturesToScan(matching: filter), engine: engine
                ) { done, total in
                    await report(Activity(title: "Analyzing pictures…", done: done, total: total))
                }.skipped.count
            }
            try Task.checkCancellation()
            await report(Activity(title: "Comparing pictures…"))
            let matches = try await repo.pictures(matching: filter, content: embedding)
            var note = "best matches first"
            if unreadable > 0 { note += ", \(unreadable) files not readable" }
            if !scan, matches.notAnalyzed > 0 { note += ", \(matches.notAnalyzed) not analyzed yet" }
            return Found(pictures: matches.pictures, contentNote: note)
        }
    }

    /// Pictures of the Tags, Groups or Persons tab, selected for editing.
    /// Appending keeps the listed pictures in place and adds the others at
    /// the end; either way the list becomes "Pictures from other tabs".
    public func show(_ shown: [PictureRecord], appending: Bool) {
        let ids = shown.map(\.id)
        guard !ids.isEmpty else { return }
        let listed = appending ? pictures : []
        search(.collected, activity: "Loading pictures…") { repo, _ in
            // Fresh rows: the other tab's may be older than the database.
            let fresh = try await repo.pictures(ids: ids)
            let byID = Dictionary(fresh.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let listedIDs = Set(listed.map(\.id))
            let result = listed.map { byID[$0.id] ?? $0 }
                + fresh.filter { !listedIDs.contains($0.id) }
            return Found(pictures: result, selection: Set(byID.keys))
        }
    }

    /// "find missing pictures": all pictures whose files are gone.
    public func findMissing() {
        run(.missing, activity: "Loading pictures…",
            whenEmpty: Notice(title: "No Missing Files",
                              message: "The files of all pictures were found.")) { repo, report in
            let all = try await repo.allPictures()
            return try await MediaFiles.missing(all) { done, total in
                await report(Activity(title: "Checking files…", done: done, total: total))
            }
        }
    }

    /// Pictures whose files no longer match their stored hashes; their
    /// file and picture sizes are updated. Pictures without a hash and
    /// missing files are not listed.
    public func findModified() {
        run(.modified, activity: "Loading pictures…",
            whenEmpty: Notice(title: "No Modified Files",
                              message: "The files of all hashed pictures match their hashes.")) { repo, report in
            let result = try await repo.verifyPictureHashes { done, total in
                await report(Activity(title: "Checking hashes…", done: done, total: total))
            }
            let ids = result.modified.map(\.id)
            // The hash stays until the user accepts the change (Recalculate
            // Hash); sizes and text follow the file at once.
            await repo.measureQuietly(ids)
            Task.detached(priority: .utility) { await repo.recognizeTextQuietly(ids) }
            return try await repo.pictures(ids: ids)
        }
    }

    /// "find duplicate pictures": pictures sharing a hash.
    public func findDuplicates() {
        run(.duplicates, activity: "Searching for duplicates…",
            whenEmpty: Notice(title: "No Duplicates",
                              message: "No two pictures have the same hash.")) { repo, _ in
            try await repo.duplicatePictures()
        }
    }

    /// "find pictures without tags", capped by the limit.
    public func findUntagged() {
        let limit = max(limit, 0)
        run(.untagged, activity: "Searching for pictures without tags…",
            whenEmpty: Notice(title: "No Pictures Without Tags",
                              message: "Every picture has at least one tag.")) { repo, _ in
            try await repo.picturesWithoutTags(limit: limit)
        }
    }

    /// Pictures of a person: all pictures are searched for faces (only new
    /// and changed files, after the first time), identified pictures come
    /// first, then similar faces. Nothing is identified automatically.
    ///
    /// - Parameter scan: false compares only faces found before.
    public func findPerson(_ person: Person, scan: Bool = true, pathPattern: String = "%",
                           detector: Repository.FaceDetector? = nil) {
        let empty = Notice(
            title: "No Pictures Found",
            message: "There is no picture of \(person.identifier). "
                + "Name a face of this person with Find Person… first.")
        search(.person(person), activity: "Loading pictures…", whenEmpty: empty) { repo, report in
            var unreadable = 0
            if scan {
                if detector == nil { try FaceRecognition.requireModel() }
                unreadable = try await repo.scanFaces(
                    of: repo.picturesToScan(pathPattern: pathPattern),
                    detector: detector ?? FaceRecognition.detectFaces(at:)
                ) { done, total in
                    await report(Activity(title: "Searching for faces…", done: done, total: total))
                }.skipped.count
            }
            try Task.checkCancellation()
            await report(Activity(title: "Comparing faces…"))
            let matches = try await repo.matches(forPerson: person.id)
            let byID = Dictionary(uniqueKeysWithValues: try await repo
                .pictures(ids: matches.map(\.pictureID)).map { ($0.id, $0) })
            var found = Found(pictures: matches.compactMap { byID[$0.pictureID] })
            for match in matches where match.similarity != nil {
                found.suggestedFaces[match.pictureID] = match.faceID
            }
            found.unreadableFiles = unreadable
            return found
        }
    }

    /// Groups whose last pictures were just removed (editor) or deleted;
    /// ContentView asks whether to delete them. Subgroups come first.
    public var emptiedGroups: [PictureGroup] = []

    /// The person whose pictures are listed.
    public var listedPerson: Person? {
        if case .person(let person) = listing { person } else { nil }
    }

    /// Whether some of these pictures are only suggested for the person.
    public func isSuggested(_ pictures: [PictureRecord]) -> Bool {
        listedPerson != nil && pictures.contains { suggestedFaces[$0.id] != nil }
    }

    /// Shown next to the list title while a person is listed or the list is
    /// filtered by content.
    public var listingNote: String? {
        guard listedPerson != nil else { return listing == .filtered ? contentNote : nil }
        let suggested = pictures.count { suggestedFaces[$0.id] != nil }
        var note = "\(pictures.count - suggested) confirmed, \(suggested) suggested"
        if unreadableFiles > 0 { note += ", \(unreadableFiles) files not readable" }
        return note
    }

    /// Identify the listed person in the selected suggestions.
    public func confirmPerson() async {
        guard let person = listedPerson else { return }
        let faces = suggestedFaces.filter { selection.contains($0.key) }
        guard !faces.isEmpty else { return }
        await app.perform {
            try await app.repository.confirmFaces(Array(faces.values), as: person.id)
            for id in faces.keys { suggestedFaces[id] = nil }
        }
        await refresh(Array(faces.keys))
        await loadPersons()
    }

    /// Selected pictures in which the user identified the listed person.
    public var selectedConfirmed: [PictureRecord] {
        guard listedPerson != nil else { return [] }
        return selectedPictures.filter { suggestedFaces[$0.id] == nil }
    }

    /// The selected pictures do not show the listed person: remember that,
    /// remove the name where it was given, and take them off the list.
    public func rejectPerson() async {
        guard let person = listedPerson else { return }
        let rejected = Set(selectedPictures.map(\.id))
        guard !rejected.isEmpty else { return }
        let faces = suggestedFaces.filter { rejected.contains($0.key) }
        let confirmed = rejected.subtracting(faces.keys)
        await app.perform {
            try await app.repository.rejectPerson(person.id, faceIDs: Array(faces.values),
                                                  identifiedIn: Array(confirmed))
            for id in rejected { suggestedFaces[id] = nil }
            pictures.removeAll { rejected.contains($0.id) }
            selection.subtract(rejected)
        }
    }

    /// The user named `person` in these pictures by mistake (Persons tab):
    /// remove the name and remember that the faces are not this person.
    public func rejectPerson(_ person: Person, confirmedIn ids: [Int]) async {
        guard !ids.isEmpty else { return }
        let rejected = Set(ids)
        await app.perform {
            try await app.repository.rejectPerson(person.id, faceIDs: [], identifiedIn: ids)
            if listedPerson?.id == person.id {
                pictures.removeAll { rejected.contains($0.id) }
                selection.subtract(rejected)
            } else {
                await refresh(ids)  // their person names changed
            }
        }
    }

    /// Save name, description and aliases of a person, also where the name
    /// is shown. Returns the person as stored.
    @discardableResult
    public func updatePerson(_ person: Person, to changed: Person) async throws -> Person {
        try refuseWhileSearching()
        let saved = try await app.repository.updatePerson(changed)
        if listedPerson?.id == person.id { listing = .person(saved) }
        await namesChanged(person.identifier)
        app.logger.info("Changed person \(person.id)")
        return saved
    }

    /// A running search would list the person as it was.
    private func refuseWhileSearching() throws {
        guard isLoading else { return }
        throw PicDBError.faceRecognition(
            "A search is running in the Pictures tab. Wait for it or cancel it first.")
    }

    /// Delete a person. If their pictures are listed, the list is emptied:
    /// there is nothing left to confirm or reject.
    public func deletePerson(_ person: Person) async throws {
        try refuseWhileSearching()
        try await app.repository.deletePerson(person.id)
        if listedPerson?.id == person.id {
            pictures = []
            suggestedFaces = [:]
            selection = []
            resetEditor()
            listing = .empty
        }
        await namesChanged(person.identifier)
        app.logger.info("Deleted person \(person.id)")
    }

    /// Update the listed pictures showing a name, and the editor.
    private func namesChanged(_ name: String) async {
        await refresh(pictures.filter { $0.personNames.contains(name) }.map(\.id))
        await loadPersons()
    }

    /// Stop the running search; the list keeps its previous contents.
    public func cancelSearch() {
        loading?.cancel()
        loading = nil
        isLoading = false
        activity = nil
    }

    /// "reset selection": default criteria and an empty list (⌘R).
    public func reset() {
        loading?.cancel()
        pathPattern = "%"
        descriptionPattern = "%"
        limit = Self.defaultLimit
        contentText = ""
        textWords = ""
        contentNote = nil
        includesPictures = true
        includesVideos = true
        tagChoices = [:]
        groupChoices = [:]
        pictures = []
        selection = []
        resetEditor()
        listing = .empty
        isLoading = false
        activity = nil
    }

    public func cycleChoice(forTag id: Int) {
        tagChoices[id] = FilterChoice.next(after: tagChoices[id])
    }

    public func cycleChoice(forGroup id: Int) {
        groupChoices[id] = FilterChoice.next(after: groupChoices[id])
    }

    /// Require a tag in the filter (Tags tab: Add to Picture Filter).
    /// An excluded tag becomes required.
    public func requireTag(_ id: Int) {
        tagChoices[id] = .include
    }

    /// Require a group in the filter (Groups tab: Add to Picture Filter).
    /// An excluded group becomes required.
    public func requireGroup(_ id: Int) {
        groupChoices[id] = .include
    }

    /// Load the editor for the selection; call when `selection` changes.
    /// Unsaved edits of the previous selection are dropped, as in Python.
    public func selectionChanged() async {
        let ids = selection.sorted()
        let pictures = pictures.filter { selection.contains($0.id) }
        guard !ids.isEmpty else {
            resetEditor()
            return
        }
        await app.perform {
            let groupsByPicture = try await app.repository.groupIDs(forPictures: ids)
            try Task.checkCancellation()
            loadEditor(pictures, groupsByPicture: groupsByPicture)
        }
        await loadPersons()
        await loadProperties()
        await loadText()
    }

    /// Persons of a picture may have changed (Find Person sheet closed):
    /// update its row and the editor, keeping unsaved edits.
    public func personsChanged(inPicture id: Int) async {
        await refresh([id])
        await loadPersons()
    }

    /// Load the names for the editor again, keeping unsaved edits.
    public func loadPersons() async {
        guard editedIDs.count == 1, let id = editedIDs.first else {
            persons = []
            return
        }
        await app.perform {
            let found = try await app.repository.persons(inPicture: id)
            // Another picture may have been selected meanwhile.
            if editedIDs == [id] { persons = found }
        }
    }

    /// Load the file and picture size for the editor.
    func loadProperties() async {
        guard editedIDs.count == 1, let id = editedIDs.first else {
            properties = nil
            return
        }
        await app.perform {
            let found = try await app.repository.properties(ofPicture: id)
            if editedIDs == [id] { properties = found }
        }
    }

    /// The edited picture's text; a local image without stored text is
    /// recognized first and the text stored. Cancelled with the selection.
    func loadText() async {
        guard editedIDs.count == 1, let id = editedIDs.first else {
            showText(nil)
            return
        }
        let repository = app.repository
        await app.perform {
            var found = try await repository.storedText(ofPicture: id)
            if found == nil, let picture = selectedPicture, picture.id == id,
               TextRecognition.canRecognize(picture.path) {
                isRecognizingText = true
                defer { isRecognizingText = false }
                // Unreadable files are not stored: the text stays unknown.
                try await repository.recognizeText(ids: [id])
                found = try await repository.storedText(ofPicture: id)
            }
            if editedIDs == [id] { showText(found) }
        }
    }

    private func showText(_ text: PictureText?) {
        pictureText = text?.text
        pictureTextIsEdited = text?.isEdited ?? false
    }

    /// Store the corrected text of the edited picture.
    public func saveText(_ text: String) async {
        guard editedIDs.count == 1, let id = editedIDs.first else { return }
        await app.perform {
            try await app.repository.setText(text, ofPicture: id)
            let stored = try await app.repository.storedText(ofPicture: id)
            if editedIDs == [id] { showText(stored) }
        }
    }

    /// Recognize the edited picture's text again, replacing a correction.
    public func recognizeTextAgain() async {
        guard editedIDs.count == 1, let id = editedIDs.first else { return }
        isRecognizingText = true
        defer { isRecognizingText = false }
        await app.perform {
            let report = try await app.repository.recognizeText(ids: [id], force: true)
            if let reason = report.skipped.values.first {
                throw PicDBError.invalidFile("The text could not be recognized: \(reason)")
            }
            let stored = try await app.repository.storedText(ofPicture: id)
            if editedIDs == [id] { showText(stored) }
        }
    }

    /// Recognize the text of pictures in the background (after import and
    /// Modified Files); the list does not wait for it.
    private func recognizeTextLater(_ ids: [Int]) {
        guard !ids.isEmpty else { return }
        let repository = app.repository
        Task.detached(priority: .utility) { await repository.recognizeTextQuietly(ids) }
    }

    private func loadEditor(_ pictures: [PictureRecord], groupsByPicture: [Int: Set<Int>]) {
        let ids = pictures.map(\.id).sorted()
        if ids != editedIDs { persons = []; properties = nil }
        editedIDs = ids
        if pictures.count == 1, let picture = pictures.first {
            baseline = Draft(identifier: picture.identifier, path: picture.path,
                             description: picture.description ?? "")
        } else {
            baseline = nil
        }
        draft = baseline
        tagSelection = AssignmentSelection(memberSets: pictures.map { Set($0.tags.map(\.id)) })
        groupSelection = AssignmentSelection(
            memberSets: pictures.map { groupsByPicture[$0.id] ?? [] })
    }

    private func resetEditor() {
        editedIDs = []
        persons = []
        properties = nil
        showText(nil)
        draft = nil
        baseline = nil
        tagSelection = .empty
        groupSelection = .empty
    }

    public func toggleTag(_ id: Int) { tagSelection.toggle(id, parents: app.tagParents) }
    public func toggleGroup(_ id: Int) { groupSelection.toggle(id, parents: app.groupParents) }

    /// Discard unsaved edits.
    public func revert() async { await selectionChanged() }

    /// Save fields (one picture) and tag/group changes (all edited pictures).
    public func save() async {
        let ids = editedIDs
        guard !ids.isEmpty, isDirty, !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        let repository = app.repository
        let countsBefore = app.groupPictureCounts
        let succeeded = await app.perform {
            if let draft, draft != baseline, ids.count == 1,
               var picture = pictures.first(where: { $0.id == ids[0] }) {
                picture.identifier = draft.identifier
                picture.path = draft.path
                picture.description = draft.description
                try await repository.updatePicture(picture)
            }
            try await repository.changeTags(forPictures: ids, adding: tagSelection.adding,
                                            removing: tagSelection.removing)
            try await repository.changeGroups(forPictures: ids, adding: groupSelection.adding,
                                              removing: groupSelection.removing)
        }
        await refresh(ids)
        await app.reloadPictureCounts()
        noteEmptiedGroups(countsBefore)
        if succeeded { await selectionChanged() }
    }

    /// Reload these pictures from the database and update their rows.
    func refresh(_ ids: [Int]) async {
        await app.perform {
            let fresh = try await app.repository.pictures(ids: ids)
            let byID = Dictionary(uniqueKeysWithValues: fresh.map { ($0.id, $0) })
            pictures = pictures.map { byID[$0.id] ?? $0 }
        }
    }

    /// Delete the selected pictures (Python: delete dialog). Files go to the
    /// Trash only if asked. Afterwards `next` is selected if nothing
    /// selected is left (see `PictureListCoordinator.neighbor`).
    public func deleteSelected(moveFilesToTrash: Bool, thenSelect next: Int? = nil) async {
        await delete(pictures.filter { selection.contains($0.id) },
                     moveFilesToTrash: moveFilesToTrash)
        if selection.isEmpty, let next, pictures.contains(where: { $0.id == next }) {
            selection = [next]
        }
    }

    /// Delete these pictures, also from this list (the picture lists of the
    /// other tabs delete through here). Returns the ids deleted.
    @discardableResult
    public func delete(_ doomed: [PictureRecord], moveFilesToTrash: Bool) async -> Set<Int> {
        let countsBefore = app.groupPictureCounts
        var deleted = Set<Int>()
        await app.perform {
            for picture in doomed {
                try await app.repository.deletePicture(picture, moveFileToTrash: moveFilesToTrash)
                deleted.insert(picture.id)
            }
        }
        pictures.removeAll { deleted.contains($0.id) }
        selection.subtract(deleted)
        app.logger.info("Deleted \(deleted.count) pictures (files to Trash: \(moveFilesToTrash))")
        await app.reloadCounts()
        noteEmptiedGroups(countsBefore)
        return deleted
    }

    /// Ask whether to delete the groups that lost their last pictures
    /// (`emptiedGroups`) compared to `countsBefore`.
    private func noteEmptiedGroups(_ countsBefore: [Int: Int]) {
        emptiedGroups = Hierarchy.emptied(before: countsBefore, after: app.groupPictureCounts,
                                          parents: app.groupParents)
            .compactMap { app.groupsByID[$0] }
    }

    /// Delete groups the user agreed to delete after their last pictures
    /// went (`emptiedGroups`, subgroups first).
    public func deleteEmptiedGroups(_ doomed: [PictureGroup]) async {
        emptiedGroups = []
        guard !doomed.isEmpty else { return }
        await app.perform {
            for group in doomed { try await app.repository.deleteGroup(group) }
        }
        app.logger.info("Deleted groups without pictures: \(doomed.map(\.id))")
        await app.reloadMasterData()
    }

    /// Recalculate the hashes of the selected pictures.
    public func recalculateHashes() async {
        await recalculateHashes(of: pictures.filter { selection.contains($0.id) })
    }

    /// Recalculate the hashes of these pictures. Failures (missing or
    /// remote files) are collected into one message.
    public func recalculateHashes(of targets: [PictureRecord]) async {
        var failures: [String] = []
        for picture in targets {
            do {
                _ = try await app.repository.recalculateHash(of: picture)
            } catch {
                failures.append("\(picture.identifier): \(error)")
            }
        }
        await refresh(targets.map(\.id))
        await loadProperties()
        if !failures.isEmpty {
            app.errorMessage = "Hash not recalculated for:\n" + failures.joined(separator: "\n")
        }
    }

    /// What unifying the numbering of these pictures' file names would do;
    /// nil after an error. Refused while the editor holds unsaved changes
    /// of one of them, as renaming reloads it.
    public func numberingPlan(for targets: [PictureRecord]) async -> FileNumbering.Plan? {
        if isDirty, targets.contains(where: { editedIDs.contains($0.id) }) {
            app.errorMessage = "Save or revert the changes in the editor first."
            return nil
        }
        var plan: FileNumbering.Plan?
        await app.perform { plan = try await app.repository.numberingPlan(for: targets) }
        return plan
    }

    /// Rename the files of the plan; updates the list and the editor.
    /// Returns whether it succeeded.
    @discardableResult
    public func applyNumbering(_ plan: FileNumbering.Plan) async -> Bool {
        let ids = plan.renames.map(\.pictureID)
        let done = await app.perform {
            try await app.repository.applyNumbering(plan.renames)
            app.logger.info("Unified the numbering: renamed \(ids.count) files")
        }
        await refresh(ids)
        if editedIDs.contains(where: ids.contains) { await selectionChanged() }
        return done
    }

    /// Whether Change Paths… may start for these pictures; refused while
    /// the editor holds unsaved changes of one of them, as it reloads them.
    public func canChangePaths(of targets: [PictureRecord]) -> Bool {
        guard !targets.isEmpty else { return false }
        if isDirty, targets.contains(where: { editedIDs.contains($0.id) }) {
            app.errorMessage = "Save or revert the changes in the editor first."
            return false
        }
        return true
    }

    /// What `rule` would do to these pictures, for the preview.
    ///
    /// - Throws: `PicDBError.pattern` for an invalid rule (shown in the
    ///   sheet, not as an error).
    public func pathChangePlan(for targets: [PictureRecord],
                               rule: PathRewriting.Rule) async throws -> PathRewriting.Plan {
        try await app.repository.pathChangePlan(for: targets, rule: rule)
    }

    /// The last Change Paths… of this session, until it is undone.
    public private(set) var lastPathChange: PathChangeUndo?

    /// Store the new paths and identifiers; with `recalculatingHashes`,
    /// the files are read again afterwards (converted files). Updates the
    /// list and the editor; returns whether the records changed.
    @discardableResult
    public func applyPathChanges(_ changes: [PathRewriting.Change],
                                 recalculatingHashes: Bool) async -> Bool {
        guard !changes.isEmpty else { return false }
        let done = await app.perform {
            try await app.repository.changePaths(changes)
        }
        guard done else { return false }
        logPathChanges(changes, title: "Changed paths of \(changes.count) pictures")
        lastPathChange = PathChangeUndo(changes: changes, recalculatedHashes: recalculatingHashes)
        await pathsChanged(changes.map(\.pictureID))
        if recalculatingHashes {
            var fresh: [PictureRecord] = []
            await app.perform { fresh = try await app.repository.pictures(ids: changes.map(\.pictureID)) }
            await recalculateHashes(of: fresh)
        }
        return true
    }

    /// Give the pictures of the last Change Paths… their old paths and
    /// identifiers back (and their old hashes, if they were recalculated).
    /// Nothing changes if one of them was changed or deleted meanwhile.
    @discardableResult
    public func undoPathChange() async -> Bool {
        guard let last = lastPathChange else { return false }
        let reversed = last.changes.map { $0.reversed(restoringHash: last.recalculatedHashes) }
        let done = await app.perform { try await app.repository.changePaths(reversed) }
        guard done else { return false }
        logPathChanges(reversed, title: "Undid the path change of \(reversed.count) pictures")
        lastPathChange = nil
        await pathsChanged(reversed.map(\.pictureID))
        return true
    }

    private func pathsChanged(_ ids: [Int]) async {
        await refresh(ids)
        if editedIDs.contains(where: ids.contains) { await selectionChanged() }
    }

    /// Every old and new path in the log, to find them again later.
    private func logPathChanges(_ changes: [PathRewriting.Change], title: String) {
        app.logger.info("\(title)")
        for change in changes {
            let identifier = change.changesIdentifier
                ? ", identifier \(change.oldIdentifier) → \(change.newIdentifier)" : ""
            app.logger.info("Picture \(change.pictureID): \(change.oldPath) → \(change.newPath)\(identifier)")
        }
    }

    /// Path of the tag newly imported pictures get (Settings), if it exists.
    public var importTagPath: String? {
        AppSettings.importTagID(for: app.parameters).flatMap { app.tagsByID[$0] }
            .map(app.tagPath)
    }

    /// Import new media below `folder` and list what was imported; they get
    /// the import tag of Settings.
    public func importNewMedia(from folder: String, recursive: Bool) async {
        guard importProgress == nil else { return }
        importReport = nil
        importProgress = (0, 0)
        defer { importProgress = nil }
        let limit = max(limit, 0)
        let tagID = AppSettings.importTagID(for: app.parameters)
        await app.perform {
            let report = try await app.repository.importNewMedia(
                in: folder, recursive: recursive, limit: limit, tagID: tagID
            ) { [weak self] done, total in
                await MainActor.run { self?.importProgress = (done, total) }
            }
            importReport = report
            app.logger.info("""
                Imported \(report.imported.count) pictures from \(folder) \
                (\(report.duplicates.count) duplicates, \(report.unreadable.count) unreadable skipped)\
                \(report.tag.map { ", tagged \($0.identifier) (id \($0.id))" } ?? "")
                """)
            for (path, reason) in report.unreadable {
                app.logger.warning("Unreadable file not imported: \(path) (\(reason))")
            }
            recognizeTextLater(report.imported.map(\.id))
            if !report.imported.isEmpty {
                pictures = report.imported.sortedByPath()
                listing = .imported
                selection = []
            }
        }
        await app.reloadCounts()
    }

    public func dismissImportReport() { importReport = nil }

    typealias Report = @Sendable (Activity) async -> Void

    /// Fetch pictures into the list. With `activity`, a progress bar shows
    /// while it runs (`fetch` may refine it through its report closure), and
    /// `whenEmpty` is shown when nothing was found.
    private func run(_ listing: Listing, activity title: String? = nil,
                     whenEmpty: Notice? = nil,
                     _ fetch: @escaping @Sendable (Repository, @escaping Report) async throws
                        -> [PictureRecord]) {
        search(listing, activity: title, whenEmpty: whenEmpty) { repository, report in
            Found(pictures: try await fetch(repository, report))
        }
    }

    /// What a search found.
    struct Found: Sendable {
        var pictures: [PictureRecord]
        var suggestedFaces: [Int: Int] = [:]
        var unreadableFiles = 0
        var contentNote: String?
        /// Replaces the selection; nil keeps what is still listed.
        var selection: Set<Int>?
    }

    private func search(_ listing: Listing, activity title: String? = nil,
                        whenEmpty: Notice? = nil,
                        _ fetch: @escaping @Sendable (Repository, @escaping Report) async throws
                            -> Found) {
        loading?.cancel()
        isLoading = true
        notice = nil
        activity = title.map { Activity(title: $0) }
        let repository = app.repository
        loading = Task {
            let report: Report = { [weak self] update in
                await MainActor.run {
                    guard let self, !Task.isCancelled, self.activity != nil else { return }
                    self.activity = update
                }
            }
            await app.perform {
                let found = try await fetch(repository, report)
                try Task.checkCancellation()
                let result = found.pictures
                pictures = result
                suggestedFaces = found.suggestedFaces
                unreadableFiles = found.unreadableFiles
                contentNote = found.contentNote
                self.listing = listing
                selection = found.selection ?? selection.intersection(result.map(\.id))
                if result.isEmpty { notice = whenEmpty }
                if listing == .filtered { filteredLoads += 1 }
                if found.selection != nil { listFocusRequested = true }
            }
            if !Task.isCancelled {
                isLoading = false
                activity = nil
            }
        }
    }
}
