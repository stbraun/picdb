// PicturesModel against pictest: the editor's save, mass assignment,
// delete, hash recalculation and import, as the views call them. Fixtures
// carry a per-test UT_ prefix and are removed after every test.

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
}
