// PicturesModel against pictest: the editor's save, mass assignment,
// delete, hash recalculation and import, as the views call them. Fixtures
// carry a per-test UT_ prefix and are removed after every test.

import AppKit
import Foundation
import Testing
@testable import PicDBCore
@testable import PicDBUI
import PicDBTestSupport

@Suite(.serialized) @MainActor final class PicturesModelDatabaseTests {
    let app = AppModel(parameters: TestDatabase.parameters)
    let db = TestDatabase()
    let model: PicturesModel
    var repo: Repository { app.repository }
    private let folder: URL

    init() async throws {
        model = PicturesModel(app: app)
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("picdb-ui-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        await app.start()
    }

    deinit {
        MainActor.assumeIsolated { app.stop() }
        try? FileManager.default.removeItem(at: folder)
        db.clear()
    }

    private func name(_ kind: String) -> String { db.name(kind) }

    private func picture(file contents: String? = nil) async throws -> PictureRecord {
        let identifier = name("P")
        var path = "/path/" + identifier
        if let contents {
            path = folder.appendingPathComponent(identifier + ".jpg").path
            try Data(contents.utf8).write(to: URL(fileURLWithPath: path))
        }
        return try await repo.addPicture(NewPicture(identifier: identifier, path: path))
    }

    /// Load this test's pictures into the list, select some, load the editor.
    private func select(_ pictures: [PictureRecord]) async {
        await app.reloadMasterData()
        // Only this test's pictures, wherever their files are.
        model.pathPattern = "%" + db.prefix + "%"
        model.limit = 1000
        model.load()
        while model.isLoading { try? await Task.sleep(for: .milliseconds(20)) }
        model.selection = Set(pictures.map(\.id))
        await model.selectionChanged()
    }

    @Test func saveSinglePictureFieldsAndTags() async throws {
        let parent = try await repo.addTag(NewTag(identifier: name("T")))
        let child = try await repo.addTag(NewTag(identifier: name("T"), parentID: parent.id))
        let group = try await repo.addGroup(NewGroup(identifier: name("G")))
        let target = try await picture()
        await select([target])

        model.draft?.description = "edited"
        model.toggleTag(child.id)
        model.toggleGroup(group.id)
        #expect(model.isDirty)
        await model.save()

        let saved = try #require(try await repo.picture(id: target.id))
        #expect(saved.description == "edited")
        #expect(Set(saved.tags.map(\.id)) == [parent.id, child.id])
        #expect(try await repo.groups(forPicture: target.id).map(\.id) == [group.id])
        #expect(!model.isDirty)                       // editor reloaded
        #expect(model.pictures.first { $0.id == target.id }?.description == "edited")
        #expect(app.errorMessage == nil)
    }

    @Test func massAssignmentAddsAndRemovesForAll() async throws {
        let shared = try await repo.addTag(NewTag(identifier: name("T")))
        let some = try await repo.addTag(NewTag(identifier: name("T")))
        let first = try await picture()
        let second = try await picture()
        try await repo.addTag(shared.id, toPicture: first.id)
        try await repo.addTag(shared.id, toPicture: second.id)
        try await repo.addTag(some.id, toPicture: first.id)
        await select([first, second])

        #expect(model.draft == nil)                   // fields only for one picture
        #expect(model.tagSelection.state(of: shared.id) == .on)
        #expect(model.tagSelection.state(of: some.id) == .mixed)
        model.toggleTag(some.id)                      // mixed -> all
        model.toggleTag(shared.id)                    // on -> none
        await model.save()

        for picture in [first, second] {
            #expect(try await repo.tags(forPicture: picture.id).map(\.id) == [some.id])
        }
    }

    @Test func duplicatePathIsReportedAndNothingElseChanges() async throws {
        let first = try await picture()
        let second = try await picture()
        let tag = try await repo.addTag(NewTag(identifier: name("T")))
        await select([second])

        model.draft?.path = first.path
        model.toggleTag(tag.id)
        await model.save()

        #expect(app.errorMessage?.contains("already exists") == true)
        #expect(try await repo.picture(id: second.id)?.path == second.path)
        #expect(try await repo.tags(forPicture: second.id).isEmpty)
        #expect(model.isDirty)                        // edits kept for correction
    }

    @Test func deleteAndRecalculateHash() async throws {
        let keep = try await picture(file: "picture contents")
        let doomed = try await picture()
        await select([keep])
        await model.recalculateHashes()
        #expect(model.pictures.first { $0.id == keep.id }?.hash
                == "48551902ce9f7df17880c3ed98a8e6ab3f91675aa0c8c079ba62c68fd5a219a7")

        await select([doomed])
        await model.deleteSelected(moveFilesToTrash: false)
        #expect(try await repo.picture(id: doomed.id) == nil)
        #expect(!model.pictures.contains { $0.id == doomed.id })
        #expect(model.selection.isEmpty)
    }

    /// The picture lists of the Tags, Groups and Persons tabs act on their
    /// own pictures through the model; its list follows.
    @Test func deleteAndRecalculateHashOfOtherPictures() async throws {
        let listed = try await picture(file: "picture contents")
        let other = try await picture()
        await select([listed])
        await model.recalculateHashes(of: [listed])
        #expect(model.pictures.first { $0.id == listed.id }?.hash
                == "48551902ce9f7df17880c3ed98a8e6ab3f91675aa0c8c079ba62c68fd5a219a7")

        #expect(await model.delete([listed, other], moveFilesToTrash: false)
                == [listed.id, other.id])
        #expect(try await repo.picture(id: other.id) == nil)
        #expect(model.pictures.isEmpty && model.selection.isEmpty)
    }

    /// Groups that lose their last picture are offered for deletion; a
    /// subgroup that never had pictures keeps its parent.
    @Test func emptiedGroupsAreOffered() async throws {
        let parent = try await repo.addGroup(NewGroup(identifier: name("Parent")))
        let child = try await repo.addGroup(NewGroup(identifier: name("Child"),
                                                     parentID: parent.id))
        let other = try await repo.addGroup(NewGroup(identifier: name("Other")))
        let first = try await picture(), second = try await picture()
        try await repo.addPicture(first.id, toGroup: child.id)
        try await repo.addPicture(second.id, toGroup: other.id)
        func offered() -> [Int] {
            // Other tests run at the same time: only this test's groups.
            model.emptiedGroups.filter { $0.identifier.hasPrefix(db.prefix) }.map(\.id)
        }

        await select([first])
        model.toggleGroup(child.id)
        await model.save()
        #expect(offered() == [child.id])  // the parent stays assigned
        func deleteOffered() async {
            await model.deleteEmptiedGroups(model.emptiedGroups.filter {
                $0.identifier.hasPrefix(db.prefix) })
        }
        await deleteOffered()
        #expect(model.emptiedGroups.isEmpty && app.groupsByID[child.id] == nil)
        model.toggleGroup(parent.id)
        await model.save()
        #expect(offered() == [parent.id])
        await deleteOffered()
        #expect(app.groupsByID[parent.id] == nil)

        let empty = try await repo.addGroup(NewGroup(identifier: name("Empty"),
                                                     parentID: other.id))
        await app.reloadMasterData()
        await select([second])
        await model.deleteSelected(moveFilesToTrash: false)
        #expect(offered().isEmpty)  // Empty is staying, so Other must too
        _ = empty
    }

    @Test func changePathsOfConvertedFilesAndUndo() async throws {
        let target = try await picture(file: "tiff")
        var stored = target
        stored.hash = "old-hash"
        try await repo.updatePicture(stored)
        // Converted outside PicDB: a.jpg replaces a.tif.
        let converted = (target.path as NSString).deletingPathExtension + ".tif"
        try FileManager.default.moveItem(atPath: target.path, toPath: converted)
        stored.path = converted
        stored.identifier = (converted as NSString).lastPathComponent
        try await repo.updatePicture(stored)
        try FileManager.default.moveItem(atPath: converted, toPath: target.path)
        try Data("jpeg".utf8).write(to: URL(fileURLWithPath: target.path))
        await select([stored])
        let picked = try #require(model.selectedPicture)

        let plan = try await model.pathChangePlan(
            for: [picked], rule: .init(kind: .fileExtension, find: "tif", replacement: "jpg"))
        #expect(plan.changes.map(\.fileMissing) == [false])
        #expect(await model.applyPathChanges(plan.changes, recalculatingHashes: true))

        let changed = try #require(try await repo.picture(id: target.id))
        #expect(changed.path == target.path)
        #expect(changed.identifier == (target.path as NSString).lastPathComponent)
        #expect(changed.hash == (try MediaFiles.hash(contentsOf: target.path)))
        #expect(model.selectedPicture?.path == target.path)
        #expect(model.lastPathChange != nil)

        #expect(await model.undoPathChange())
        let undone = try #require(try await repo.picture(id: target.id))
        #expect((undone.path, undone.identifier, undone.hash)
                == (converted, stored.identifier, "old-hash"))
        #expect(model.selectedPicture?.path == converted)
        #expect(model.lastPathChange == nil)
    }

    @Test func hashOfMissingFileIsReported() async throws {
        let missing = try await picture()
        await select([missing])
        await model.recalculateHashes()
        #expect(app.errorMessage?.contains(missing.identifier) == true)
    }

    @Test func findMissingListsGoneFiles() async throws {
        let gone = try await picture()
        let present = try await picture(file: "here")
        model.findMissing()
        #expect(model.activity != nil)
        while model.isLoading { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(model.activity == nil)
        #expect(model.listing == .missing)
        #expect(model.pictures.contains { $0.id == gone.id })
        #expect(!model.pictures.contains { $0.id == present.id })
        #expect(model.notice == nil)
    }

    @Test func findModifiedListsChangedFiles() async throws {
        var changed = try await picture(file: "before")
        changed = try await repo.recalculateHash(of: changed)
        let kept = try await repo.recalculateHash(of: try await picture(file: "kept"))
        try Data("after".utf8).write(to: URL(fileURLWithPath: changed.path))
        model.findModified()
        #expect(model.activity != nil)
        while model.isLoading { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(model.listing == .modified)
        #expect(model.pictures.contains { $0.id == changed.id })
        #expect(!model.pictures.contains { $0.id == kept.id })
    }

    @Test func showPicturesFromOtherTabsReplacesOrAppends() async throws {
        let listed = try await picture()
        let first = try await picture()
        let second = try await picture()
        model.show([listed], appending: false)
        while model.isLoading { try? await Task.sleep(for: .milliseconds(20)) }

        model.show([first], appending: true)
        while model.isLoading { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(model.listing == .collected)
        #expect(model.pictures.map(\.id) == [listed.id, first.id])
        #expect(model.selection == [first.id])
        #expect(model.listFocusRequested)

        // Already listed pictures are not doubled.
        model.show([first, second], appending: true)
        while model.isLoading { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(model.pictures.map(\.id) == [listed.id, first.id, second.id])
        #expect(model.selection == [first.id, second.id])

        model.show([second], appending: false)
        while model.isLoading { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(model.pictures.map(\.id) == [second.id])
        #expect(model.selection == [second.id])
    }

    @Test func editorRecognizesTextAndFilterFindsIt() async throws {
        let url = folder.appendingPathComponent(name("P") + ".png")
        try TestImages.writeText(["OPENING HOURS"], to: url)
        let sign = try await repo.addPicture(NewPicture(identifier: name("P"), path: url.path))
        _ = try await picture()  // no file, no text: not found
        await select([sign])
        #expect(model.pictureText?.contains("HOURS") == true)
        #expect(!model.isRecognizingText)

        model.textWords = "hours opening"
        model.load()
        while model.isLoading { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(model.pictures.map(\.id) == [sign.id])

        await select([sign])
        await model.saveText("Opening hours 9–18")
        #expect(model.pictureText == "Opening hours 9–18")
        #expect(model.pictureTextIsEdited)
        await model.recognizeTextAgain()
        #expect(model.pictureText?.contains("HOURS") == true)
        #expect(!model.pictureTextIsEdited)
        #expect(!model.isRecognizingText)

        model.reset()
        #expect(model.textWords.isEmpty)
        #expect(model.pictureText == nil)
    }

    @Test func emptySearchResultShowsNotice() async throws {
        model.limit = 0
        model.findUntagged()
        while model.isLoading { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(model.pictures.isEmpty)
        #expect(model.notice?.title == "No Pictures Without Tags")

        model.load()  // a plain load never shows a notice
        #expect(model.notice == nil)
    }

    @Test func cancelledSearchKeepsTheList() async throws {
        model.findMissing()
        model.cancelSearch()
        #expect(!model.isLoading)
        #expect(model.activity == nil)
        try? await Task.sleep(for: .milliseconds(200))
        #expect(model.listing == .empty)
        #expect(model.notice == nil)
    }

    @Test func importListsNewPictures() async throws {
        let files = [db.prefix + "x.jpg", db.prefix + "y.png"]
        for file in files {
            try Data(file.utf8).write(to: folder.appendingPathComponent(file))
        }
        await model.importNewMedia(from: folder.path, recursive: false)

        let report = try #require(model.importReport)
        #expect(report.imported.map(\.identifier) == files)
        #expect(model.listing == .imported)
        #expect(model.pictures.map(\.identifier) == files)
        #expect(model.importProgress == nil)
    }

    // MARK: Persons

    /// Only this test's files have faces: "anna" and "similar".
    private static let detector: Repository.FaceDetector = { url in
        switch try? String(contentsOf: url, encoding: .utf8) {
        case "anna": [DetectedFace(box: CGRect(x: 0, y: 0, width: 1, height: 1), embedding: [1, 0, 0])]
        case "similar": [DetectedFace(box: CGRect(x: 0, y: 0, width: 1, height: 1), embedding: [0.8, 0.6, 0])]
        default: []
        }
    }

    @Test func findAndConfirmPerson() async throws {
        let anna = try await picture(file: "anna")
        let similar = try await picture(file: "similar")
        let nobody = try await picture(file: "nobody")
        _ = try await repo.scanFaces(of: [(anna.id, anna.path)], detector: Self.detector)
        let face = try #require(try await repo.faces(forPicture: anna.id).first)
        let person = try await repo.identifyFace(face.id, as: name("Person"))

        model.findPerson(person, pathPattern: "%" + db.prefix + "%", detector: Self.detector)
        while model.isLoading { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(model.listedPerson == person)
        #expect(model.pictures.map(\.id) == [anna.id, similar.id])
        #expect(model.isSuggested([similar]) && !model.isSuggested([anna, nobody]))
        #expect(model.listingNote?.hasPrefix("1 confirmed, 1 suggested") == true)

        model.reset()
        // By name without scanning: what is known already; no detector runs.
        let late = try await picture(file: "similar")
        model.findPerson(person, scan: false) { _ in
            Issue.record("scanned")
            return []
        }
        while model.isLoading { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(model.pictures.map(\.id) == [anna.id, similar.id])
        #expect(!model.pictures.contains { $0.id == late.id })

        model.selection = [similar.id]
        await model.selectionChanged()
        #expect(model.persons.isEmpty)
        #expect(model.pictures.map(\.personNames) == [[person.identifier], []])
        model.draft?.description = "unsaved"
        await model.confirmPerson()
        #expect(model.persons == [person])
        #expect(model.pictures.allSatisfy { $0.personNames == [person.identifier] })
        #expect(try await repo.picturesWithoutTags().first { $0.id == anna.id }?
            .personNames == [person.identifier])
        let descriptor = NSSortDescriptor(key: PictureListColumn.personsID, ascending: false)
        #expect(PictureListColumn.sorted([nobody, anna], by: [descriptor])
            .map(\.id) == [nobody.id, anna.id])  // equal values keep their order
        #expect(PictureListColumn.sorted([nobody] + model.pictures, by: [descriptor])
            .last?.id == nobody.id)
        #expect(model.draft?.description == "unsaved")
        model.selection = [anna.id, similar.id]
        await model.selectionChanged()
        #expect(model.persons.isEmpty)  // several pictures
        model.selection = [anna.id]
        await model.selectionChanged()
        #expect(model.persons == [person])
        model.selection = []
        await model.selectionChanged()
        #expect(model.persons.isEmpty)
        #expect(try await repo.identifiedPictureCounts()[person.id] == 2)
        #expect(!model.isSuggested([similar]))
        #expect(try await repo.faces(forPicture: similar.id).first?.personID == person.id)
    }

    @Test func rejectPerson() async throws {
        let anna = try await picture(file: "anna")
        let similar = try await picture(file: "similar")
        let pattern = "%" + db.prefix + "%"
        _ = try await repo.scanFaces(of: [(anna.id, anna.path), (similar.id, similar.path)],
                                     detector: Self.detector)
        let face = try #require(try await repo.faces(forPicture: anna.id).first)
        let person = try await repo.identifyFace(face.id, as: name("Person"))
        func find() async {
            model.findPerson(person, pathPattern: pattern, detector: Self.detector)
            while model.isLoading { try? await Task.sleep(for: .milliseconds(20)) }
        }
        await find()
        model.selection = [similar.id]
        #expect(model.selectedConfirmed.isEmpty)
        await model.rejectPerson()
        #expect(model.pictures.map(\.id) == [anna.id] && model.selection.isEmpty)
        await find()
        #expect(model.pictures.map(\.id) == [anna.id])

        model.selection = [anna.id]
        #expect(model.selectedConfirmed.map(\.id) == [anna.id])
        await model.rejectPerson()
        #expect(model.pictures.isEmpty)
        #expect(try await repo.persons(inPicture: anna.id).isEmpty)
    }

    /// Not … in the Persons tab: the name goes, also from the listed rows.
    @Test func rejectPersonInConfirmedPictures() async throws {
        let anna = try await picture(file: "anna")
        _ = try await repo.scanFaces(of: [(anna.id, anna.path)], detector: Self.detector)
        let face = try #require(try await repo.faces(forPicture: anna.id).first)
        let person = try await repo.identifyFace(face.id, as: name("Person"))
        await select([anna])  // listed, not as the person's pictures
        #expect(model.pictures.first?.personNames == [person.identifier])

        await model.rejectPerson(person, confirmedIn: [anna.id])
        #expect(try await repo.persons(inPicture: anna.id).isEmpty)
        #expect(model.pictures.map(\.id) == [anna.id])
        #expect(model.pictures.first?.personNames == [])
    }

    @Test func renameAndDeletePerson() async throws {
        let anna = try await picture(file: "anna")
        _ = try await repo.scanFaces(of: [(anna.id, anna.path)], detector: Self.detector)
        let face = try #require(try await repo.faces(forPicture: anna.id).first)
        let person = try await repo.identifyFace(face.id, as: name("Person"))
        model.findPerson(person, scan: false)
        while model.isLoading { try? await Task.sleep(for: .milliseconds(20)) }
        model.selection = [anna.id]
        await model.selectionChanged()
        model.draft?.description = "unsaved"

        let newName = name("Renamed")
        try await model.updatePerson(person, to: Person(id: person.id, identifier: newName))
        #expect(model.listedPerson?.identifier == newName)
        #expect(model.pictures.map(\.personNames) == [[newName]])
        #expect(model.persons.map(\.identifier) == [newName])
        #expect(model.draft?.description == "unsaved")

        // Deleting another person leaves the list alone.
        let second = try await picture(file: "nobody")
        try await repo.saveFaces([DetectedFace(box: .zero, embedding: [0, 1])],
                                 ofPicture: second.id, stamp: "x")
        let secondFace = try #require(try await repo.faces(forPicture: second.id).first)
        let other = try await repo.identifyFace(secondFace.id, as: name("Other"))
        try await model.deletePerson(other)
        #expect(model.pictures.map(\.id) == [anna.id])

        try await model.deletePerson(try #require(model.listedPerson))
        #expect(model.pictures.isEmpty && model.selection.isEmpty && model.listing == .empty)
        #expect(try await repo.persons(inPicture: anna.id).isEmpty)
    }

    @Test func filterByContent() async throws {
        let near = try await picture(file: "near")
        let exact = try await picture(file: "exact")
        _ = try await picture(file: "other")
        model.contentEngine = ContentSearch.Engine(text: { _ in [1, 0] }, image: { url in
            switch try String(contentsOf: url, encoding: .utf8) {
            case "exact": [1, 0]
            case "near": [0.6, 0.8]
            default: [0, 1]
            }
        })
        func load() async {
            model.load()
            while model.isLoading { try? await Task.sleep(for: .milliseconds(20)) }
        }
        model.pathPattern = "%" + db.prefix + "%"
        model.contentText = " a dog "
        model.scanContent = false
        await load()
        #expect(model.pictures.isEmpty && model.notice != nil)
        #expect(model.listingNote == "best matches first, 3 not analyzed yet")

        model.scanContent = true
        await load()
        #expect(model.pictures.map(\.id) == [exact.id, near.id])
        #expect(model.listing == .filtered && model.listingNote == "best matches first")
        #expect(model.notice == nil)

        // Without text as before, and nothing is left of the note.
        model.contentText = "  "
        await load()
        #expect(model.pictures.count == 3 && model.listingNote == nil)
        model.contentText = "x"
        model.reset()
        #expect(model.contentText.isEmpty && model.listingNote == nil)

        // Models missing: an error, the list stays.
        model.contentText = "a dog"
        model.contentEngine.prepare = { throw PicDBError.contentSearch("no models") }
        await load()
        #expect(app.errorMessage == "no models")
        app.errorMessage = nil
    }

    @Test func personsTab() async throws {
        let anna = try await picture(file: "anna")
        let similar = try await picture(file: "similar")
        _ = try await repo.scanFaces(of: [(anna.id, anna.path), (similar.id, similar.path)],
                                     detector: Self.detector)
        let face = try #require(try await repo.faces(forPicture: anna.id).first)
        let person = try await repo.identifyFace(face.id, as: name("Person"))
        let alias = name("Alias")
        let tab = PersonsModel(app: app, pictures: model)
        await tab.load()
        tab.selection = person.id
        #expect(tab.counts[person.id] == 1)  // the similar face is not confirmed

        let saved = await tab.save(person, as: Person(
            id: person.id, identifier: person.identifier, description: "text", aliases: [alias]))
        #expect(saved?.aliases == [alias] && tab.selected == saved)
        tab.query = alias.lowercased()
        #expect(tab.matches.map(\.id) == [person.id])

        // Errors keep the person and are shown.
        #expect(await tab.save(person, as: Person(id: person.id, identifier: " ")) == nil)
        #expect(app.errorMessage != nil && tab.selected == saved)
        app.errorMessage = nil

        // Not while a search runs.
        model.findPerson(person, scan: false)
        #expect(await tab.save(person, as: person) == nil && app.errorMessage != nil)
        app.errorMessage = nil
        await tab.delete(person)
        #expect(tab.selected == saved)
        app.errorMessage = nil
        while model.isLoading { try? await Task.sleep(for: .milliseconds(20)) }

        await tab.delete(person)
        #expect(tab.selection == nil && !tab.persons.contains { $0.id == person.id })
        #expect(try await repo.persons(inPicture: anna.id).isEmpty)
    }

    @Test func personSheetSuggestsKnownPersons() async throws {
        // The sheet decodes the picture, so a real image file is needed.
        func image(_ shade: CGFloat) async throws -> PictureRecord {
            let identifier = name("P")
            let url = folder.appendingPathComponent(identifier + ".png")
            let context = try #require(CGContext(
                data: nil, width: 20, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(CGColor(gray: shade, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
            let bitmap = NSBitmapImageRep(cgImage: try #require(context.makeImage()))
            try #require(bitmap.representation(using: .png, properties: [:])).write(to: url)
            return try await repo.addPicture(NewPicture(identifier: identifier, path: url.path))
        }
        let embedding: [Float] = [0, 0, 1]
        let detector: Repository.FaceDetector = { _ in
            [DetectedFace(box: CGRect(x: 0, y: 0, width: 1, height: 1), embedding: embedding)]
        }
        let person = name("Person")
        let first = PersonIdentification(picture: try await image(0), repository: repo,
                                         detector: detector)
        await first.load()
        #expect(first.errorMessage == nil && first.marked != nil && first.name.isEmpty)
        #expect(!first.canSave)
        first.name = person
        #expect(await first.save()?.identifier == person)

        let second = PersonIdentification(picture: try await image(1), repository: repo,
                                          detector: detector)
        await second.load()
        #expect(second.name == person && second.suggestion?.person.identifier == person)
        second.name = person.uppercased()
        #expect(await second.save()?.identifier == person)  // same person, any case
        // An alias is the same person, too.
        let known = try #require(second.enteredPerson)
        let alias = name("Alias")
        try await repo.updatePerson(Person(id: known.id, identifier: person, aliases: [alias]))
        await second.load()
        second.name = alias.uppercased()
        #expect(!second.isNewPerson && second.enteredPerson?.id == known.id)
        #expect(second.aliasHint == "\(alias.uppercased()) is \(person).")
        #expect(await second.save()?.id == known.id)
        await second.removeName()
        #expect(second.marked?.personID == nil)

        // A rejected person is not suggested any more.
        let marked = try #require(second.marked)
        second.mark(marked.id)
        let suggested = try #require(second.suggestion?.person)
        try await repo.rejectPerson(suggested.id, faceIDs: [marked.id], identifiedIn: [])
        await second.load()
        #expect(second.errorMessage == nil && second.marked?.id == marked.id)
        #expect(second.suggestion == nil && second.name.isEmpty)
    }
}
