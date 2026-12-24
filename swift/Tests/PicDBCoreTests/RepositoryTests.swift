// Database tests against pictest, ported from test/test_persistence.py and
// test/test_picture_filters.py. Fixtures carry a per-test UT_ prefix and
// are removed after every test (like the Python teardown_method); see
// PicDBTestSupport. Never point these tests at another database.

import Foundation
import PostgresNIO
import Testing
@testable import PicDBCore
import PicDBTestSupport

/// One instance per test: `init` starts a connection pool, `deinit` stops it
/// and deletes this test's fixtures (by prefix, so parallel suites are safe).
@Suite(.serialized) final class RepositoryTests {
    let repo = Repository(parameters: TestDatabase.parameters)
    let db = TestDatabase()
    private let pool: Task<Void, Never>

    init() async {
        pool = await repo.startPool()
    }

    deinit {
        pool.cancel()
        db.clear()
    }

    // MARK: Fixtures

    private func name(_ kind: String) -> String { db.name(kind) }

    private func newTag(parent: Tag? = nil, description: String? = "") async throws -> Tag {
        try await repo.addTag(NewTag(identifier: name("T"), description: description,
                                     parentID: parent?.id))
    }

    private func newGroup(parent: PictureGroup? = nil) async throws -> PictureGroup {
        try await repo.addGroup(NewGroup(identifier: name("G"), description: "",
                                         parentID: parent?.id))
    }

    private func newPicture(description: String? = "") async throws -> PictureRecord {
        let identifier = name("P")
        return try await repo.addPicture(NewPicture(identifier: identifier,
                                                    path: "/path/" + identifier,
                                                    description: description))
    }

    private func tagIDs(ofPicture picture: PictureRecord) async throws -> Set<Int> {
        Set(try await repo.tags(forPicture: picture.id).map(\.id))
    }

    private func tagIDs(ofGroup group: PictureGroup) async throws -> Set<Int> {
        Set(try await repo.tags(forGroup: group.id).map(\.id))
    }

    private func groupIDs(ofPicture picture: PictureRecord) async throws -> Set<Int> {
        Set(try await repo.groups(forPicture: picture.id).map(\.id))
    }

    // MARK: Tags

    @Test func addAndRetrieveTagByName() async throws {
        let tag = try await newTag()
        let found = try #require(try await repo.tag(named: tag.identifier))
        #expect(found.id == tag.id)
        #expect(found.identifier == tag.identifier)
        #expect(found.parentID == nil)
    }

    @Test func updateAndRetrieveTagByID() async throws {
        var tag = try await newTag()
        tag.description = "new description"
        try await repo.updateTag(tag)
        #expect(try await repo.tag(id: tag.id)?.description == "new description")
    }

    @Test func tagsMatchingSegments() async throws {
        let tag = try await newTag(description: nil)
        let matches = try await repo.tags(matching: db.prefix + "T%")
        #expect(matches.contains(tag))  // NULL description matches '%'
    }

    @Test func tagsWithoutPictures() async throws {
        let parent = try await newTag()
        let used = try await newTag(parent: parent)
        let unused = try await newTag(parent: parent)
        let picture = try await newPicture()
        try await repo.addTag(used.id, toPicture: picture.id)

        let empty = try await repo.tags(matching: db.prefix + "%", withoutPictures: true)
        #expect(empty.map(\.id) == [unused.id])  // the parent has the picture, too
        #expect(try await repo.tags(matching: db.prefix + "%").count == 3)
    }

    @Test func pictureCountsIncludeSubtrees() async throws {
        let parent = try await newTag()
        let child = try await newTag(parent: parent)
        let unused = try await newTag()
        let group = try await newGroup()
        let first = try await newPicture()
        let second = try await newPicture()
        try await repo.addTag(child.id, toPicture: first.id)
        try await repo.addTag(parent.id, toPicture: second.id)
        try await repo.addPicture(first.id, toGroup: group.id)

        let tagCounts = try await repo.pictureCountsByTag()
        #expect(tagCounts[parent.id] == 2)
        #expect(tagCounts[child.id] == 1)
        #expect(tagCounts[unused.id] == nil)
        #expect(try await repo.pictureCountsByGroup()[group.id] == 1)
    }

    @Test func duplicateRootTagIsRefused() async throws {
        let tag = try await newTag()
        await #expect(throws: PicDBError.duplicate(tag.identifier)) {
            try await self.repo.addTag(NewTag(identifier: tag.identifier))
        }
    }

    @Test func renameRootTagToExistingRootIsRefused() async throws {
        let first = try await newTag()
        var second = try await newTag()
        second.identifier = first.identifier
        await #expect(throws: PicDBError.duplicate(first.identifier)) {
            try await self.repo.updateTag(second)
        }
    }

    @Test func sameTagIdentifierBelowDifferentParentsIsAllowed() async throws {
        let parent1 = try await newTag()
        let parent2 = try await newTag()
        let child = try await newTag(parent: parent1)
        let twin = try await repo.addTag(NewTag(identifier: child.identifier, parentID: parent2.id))
        #expect(twin != child)
    }

    @Test func deleteTagWithChildrenIsRefused() async throws {
        let parent = try await newTag()
        _ = try await newTag(parent: parent)
        await #expect(throws: PicDBError.self) { try await self.repo.deleteTag(parent) }
        #expect(try await repo.tag(id: parent.id) != nil)
    }

    @Test func deleteTagRemovesAssignments() async throws {
        let tag = try await newTag()
        let picture = try await newPicture()
        let group = try await newGroup()
        try await repo.addTag(tag.id, toPicture: picture.id)
        try await repo.addTag(tag.id, toGroup: group.id)
        try await repo.deleteTag(tag)
        #expect(try await repo.tag(id: tag.id) == nil)
        #expect(try await tagIDs(ofPicture: picture).isEmpty)
        #expect(try await tagIDs(ofGroup: group).isEmpty)
    }

    @Test func moveTagUpdatesPictureAndGroupAssignments() async throws {
        let oldParent = try await newTag()
        let newParent = try await newTag()
        var child = try await newTag(parent: oldParent)
        let grandchild = try await newTag(parent: child)
        let sibling = try await newTag(parent: oldParent)
        let onlyChild = try await newPicture()
        let withSibling = try await newPicture()
        let group = try await newGroup()
        try await repo.addTag(grandchild.id, toPicture: onlyChild.id)
        try await repo.addTag(child.id, toPicture: withSibling.id)
        try await repo.addTag(sibling.id, toPicture: withSibling.id)
        try await repo.addTag(child.id, toGroup: group.id)

        child.parentID = newParent.id
        try await repo.updateTag(child)

        #expect(try await tagIDs(ofPicture: onlyChild) == [grandchild.id, child.id, newParent.id])
        // oldParent is still required by the sibling branch.
        #expect(try await tagIDs(ofPicture: withSibling)
                == [child.id, sibling.id, oldParent.id, newParent.id])
        #expect(try await tagIDs(ofGroup: group) == [child.id, newParent.id])
        // Fresh reads (Python checked its caches here).
        let reloaded = try #require(try await repo.picture(id: onlyChild.id))
        #expect(Set(reloaded.tags.map(\.id)) == [grandchild.id, child.id, newParent.id])
    }

    @Test func unlinkTagRemovesOldAncestors() async throws {
        let parent = try await newTag()
        var child = try await newTag(parent: parent)
        let picture = try await newPicture()
        try await repo.addTag(child.id, toPicture: picture.id)

        child.parentID = nil
        try await repo.updateTag(child)

        #expect(try await tagIDs(ofPicture: picture) == [child.id])
    }

    @Test func moveTagBelowOwnDescendantIsRefused() async throws {
        var parent = try await newTag()
        let child = try await newTag(parent: parent)
        let picture = try await newPicture()
        try await repo.addTag(child.id, toPicture: picture.id)

        parent.parentID = child.id
        await #expect(throws: PicDBError.self) { try await self.repo.updateTag(parent) }

        #expect(try await repo.tag(id: parent.id)?.parentID == nil)
        #expect(try await tagIDs(ofPicture: picture) == [child.id, parent.id])
    }

    // MARK: Tags on pictures

    @Test func addTagToPictureAddsAncestorChain() async throws {
        var picture = try await newPicture()
        let root = try await newTag()
        let parent = try await newTag(parent: root)
        let child = try await newTag(parent: parent)

        picture.tags = [child]
        try await repo.savePicture(picture)
        let saved = try await repo.savePicture(picture)  // saving twice is harmless

        #expect(try await tagIDs(ofPicture: picture) == [root.id, parent.id, child.id])
        #expect(Set(saved.tags.map(\.id)) == [root.id, parent.id, child.id])
    }

    @Test func removeTagFromPictureKeepsSharedAncestor() async throws {
        let picture = try await newPicture()
        let root = try await newTag()
        let first = try await newTag(parent: root)
        let second = try await newTag(parent: root)
        try await repo.addTag(first.id, toPicture: picture.id)
        try await repo.addTag(second.id, toPicture: picture.id)

        try await repo.removeTag(first.id, fromPicture: picture.id)

        #expect(try await tagIDs(ofPicture: picture) == [root.id, second.id])
    }

    @Test func addAndRemoveTagAreVisibleImmediately() async throws {
        // test_add/remove_tag_to_picture_invalidates_picture_cache
        let picture = try await newPicture()
        let tag = try await newTag()
        try await repo.addTag(tag.id, toPicture: picture.id)
        #expect(try await repo.picture(id: picture.id)?.tags == [tag])
        try await repo.removeTag(tag.id, fromPicture: picture.id)
        #expect(try await repo.picture(id: picture.id)?.tags == [])
    }

    @Test func pictureCountsForTagAndGroupIncludeImpliedAncestors() async throws {
        let rootTag = try await newTag()
        let childTag = try await newTag(parent: rootTag)
        let rootGroup = try await newGroup()
        let childGroup = try await newGroup(parent: rootGroup)
        for _ in 0..<2 {
            let picture = try await newPicture()
            try await repo.addTag(childTag.id, toPicture: picture.id)
            try await repo.addPicture(picture.id, toGroup: childGroup.id)
        }
        #expect(try await repo.numberOfPictures(withTag: rootTag.id) == 2)
        #expect(try await repo.numberOfPictures(inGroup: rootGroup.id) == 2)
        #expect(try await repo.numberOfPictures(withTag: Int(Int32.max)) == 0)
    }

    @Test func saveSwitchesBetweenSameNamedSiblingTags() async throws {
        let parent1 = try await newTag()
        let parent2 = try await newTag()
        let shared = name("T")
        let child1 = try await repo.addTag(NewTag(identifier: shared, parentID: parent1.id))
        let child2 = try await repo.addTag(NewTag(identifier: shared, parentID: parent2.id))
        var picture = try await newPicture()

        picture.tags = [child1]
        try await repo.savePicture(picture)
        picture.tags = [child2]
        try await repo.savePicture(picture)

        #expect(try await tagIDs(ofPicture: picture) == [parent2.id, child2.id])
    }

    @Test func saveKeepsSelectedParentWhenChildIsDeselected() async throws {
        // Python's save_picture drops both tags here (diff, then the removal
        // rule takes the "unused" parent too). Selected tags must stay.
        let parent = try await newTag()
        let child = try await newTag(parent: parent)
        var picture = try await newPicture()
        picture.tags = [child]
        try await repo.savePicture(picture)

        picture.tags = [parent]
        try await repo.savePicture(picture)

        #expect(try await tagIDs(ofPicture: picture) == [parent.id])
    }

    // MARK: Pictures

    @Test func addAndRetrievePicture() async throws {
        let picture = try await newPicture()
        let found = try #require(try await repo.picture(path: picture.path))
        #expect(found.id == picture.id)
        #expect(found.path == picture.path)
    }

    @Test func updateAndRetrievePictureByID() async throws {
        var picture = try await newPicture()
        picture.description = "new text"
        picture.hash = "abc"
        try await repo.updatePicture(picture)
        let found = try #require(try await repo.picture(id: picture.id))
        #expect(found.description == "new text")
        #expect(found.hash == "abc")
    }

    @Test func duplicatePathIsRefused() async throws {
        let picture = try await newPicture()
        await #expect(throws: PicDBError.duplicate(picture.path)) {
            try await self.repo.addPicture(NewPicture(identifier: self.name("P"),
                                                      path: picture.path))
        }
    }

    @Test func lookupsReturnNilForUnknownEntities() async throws {
        let unknown = Int(Int32.max)
        #expect(try await repo.picture(id: unknown) == nil)
        #expect(try await repo.picture(path: "/no/such/UT_path") == nil)
        #expect(try await repo.group(id: unknown) == nil)
        #expect(try await repo.tag(id: unknown) == nil)
        #expect(try await repo.tag(named: "UT_no_such_tag") == nil)
    }

    @Test func assigningUnknownTagIsRefused() async throws {
        let picture = try await newPicture()
        await #expect(throws: PicDBError.self) {
            try await self.repo.addTag(Int(Int32.max), toPicture: picture.id)
        }
    }

    @Test func deletePictureRemovesAssignments() async throws {
        let parent = try await newGroup()
        let child = try await newGroup(parent: parent)
        let tag = try await newTag()
        let picture = try await newPicture()
        try await repo.addPicture(picture.id, toGroup: child.id)
        try await repo.addTag(tag.id, toPicture: picture.id)

        try await repo.deletePicture(picture)

        #expect(try await repo.picture(id: picture.id) == nil)
        for group in [parent, child] {
            #expect(try await repo.pictures(inGroup: group.id).isEmpty)
        }
        #expect(try await repo.pictures(withTag: tag.id).isEmpty)
    }

    @Test func picturesWithoutTags() async throws {
        let tagged = try await newPicture()
        let untagged = try await newPicture()
        let tag = try await newTag()
        try await repo.addTag(tag.id, toPicture: tagged.id)

        let ids = try await repo.picturesWithoutTags().map(\.id)

        #expect(!ids.contains(tagged.id))
        #expect(ids.contains(untagged.id))
    }

    @Test func duplicatePicturesShareAHash() async throws {
        var first = try await newPicture()
        var second = try await newPicture()
        let single = try await newPicture()
        first.hash = db.prefix + "hash"
        second.hash = db.prefix + "hash"
        try await repo.updatePicture(first)
        try await repo.updatePicture(second)

        let duplicates = try await repo.duplicatePictures().map(\.id)

        #expect(duplicates.contains(first.id) && duplicates.contains(second.id))
        #expect(!duplicates.contains(single.id))
    }

    // MARK: Filtered pictures

    @Test func filterIncludesNullDescription() async throws {
        let picture = try await newPicture(description: nil)
        let found = try await repo.pictures(matching: PictureFilter(path: picture.path, limit: nil))
        #expect(found.map(\.id) == [picture.id])
    }

    @Test func filterSelectsPicturesAndVideos() async throws {
        func add(_ file: String) async throws -> Int {
            try await repo.addPicture(NewPicture(identifier: name("P"),
                                                 path: "/path/\(db.prefix)k/\(file)")).id
        }
        let photo = try await add("a.jpg")
        let raw = try await add("b.psd")
        let movie = try await add("c.MOV")
        let clip = try await add("d.mp4")
        let mpeg = try await add("e.mpg")
        func found(pictures: Bool, videos: Bool) async throws -> [Int] {
            try await repo.pictures(matching: PictureFilter(
                path: "/path/\(db.prefix)k/%", limit: nil,
                includesPictures: pictures, includesVideos: videos)).map(\.id)
        }
        #expect(try await found(pictures: true, videos: true)
                == [photo, raw, movie, clip, mpeg])
        #expect(try await found(pictures: true, videos: false) == [photo, raw])
        #expect(try await found(pictures: false, videos: true) == [movie, clip, mpeg])
        #expect(try await found(pictures: false, videos: false).isEmpty)
    }

    @Test func filterAppliesPathDescriptionLimitAndOrder() async throws {
        let a = try await repo.addPicture(NewPicture(identifier: name("Pa"), path: "/path/\(db.prefix)f/a.jpg",
                                                     description: "beach"))
        let b = try await repo.addPicture(NewPicture(identifier: name("Pb"), path: "/path/\(db.prefix)f/b.jpg",
                                                     description: "beach"))
        _ = try await repo.addPicture(NewPicture(identifier: name("Pc"), path: "/path/\(db.prefix)f/c.jpg",
                                                 description: "mountain"))
        let filter = PictureFilter(path: "/path/\(db.prefix)f/%", description: "%beach%", limit: 10)
        #expect(try await repo.pictures(matching: filter).map(\.id) == [a.id, b.id])
        var limited = filter
        limited.limit = 1
        #expect(try await repo.pictures(matching: limited).map(\.id) == [a.id])
    }

    @Test func filterRequiresAllIncludedGroupsAndTags() async throws {
        let group1 = try await newGroup()
        let group2 = try await newGroup()
        let tag = try await newTag()
        let both = try await newPicture()
        let onlyOne = try await newPicture()
        for picture in [both, onlyOne] {
            try await repo.addPicture(picture.id, toGroup: group1.id)
            try await repo.addTag(tag.id, toPicture: picture.id)
        }
        try await repo.addPicture(both.id, toGroup: group2.id)

        let filter = PictureFilter(path: "/path/\(db.prefix)P%", limit: nil,
                                   groupIDs: [group1.id, group2.id], tagIDs: [tag.id])
        #expect(try await repo.pictures(matching: filter).map(\.id) == [both.id])
    }

    @Test func filterExcludesWholeSubtrees() async throws {
        let rootGroup = try await newGroup()
        let subGroup = try await newGroup(parent: rootGroup)
        let rootTag = try await newTag()
        let subTag = try await newTag(parent: rootTag)
        let inSubGroup = try await newPicture()
        let withSubTag = try await newPicture()
        let plain = try await newPicture()
        // Assign directly to subgroup/subtag rows only, so the exclusion must
        // follow the hierarchy downwards to find them.
        try await repo.insert(.pictureGroups, [.init(owner: inSubGroup.id, member: subGroup.id)],
                              onClient: repo)
        try await repo.insert(.pictureTags, [.init(owner: withSubTag.id, member: subTag.id)],
                              onClient: repo)

        let filter = PictureFilter(path: "/path/\(db.prefix)P%", limit: nil,
                                   excludedGroupIDs: [rootGroup.id], excludedTagIDs: [rootTag.id])
        #expect(try await repo.pictures(matching: filter).map(\.id) == [plain.id])
    }

    // MARK: Groups

    @Test func addAndRetrieveGroup() async throws {
        let group = try await newGroup()
        let found = try await repo.groups(named: group.identifier)
        #expect(found.map(\.id) == [group.id])
        #expect(found.first?.parentID == nil)
    }

    @Test func updateGroup() async throws {
        var group = try await newGroup()
        group.description = "new text"
        try await repo.updateGroup(group)
        #expect(try await repo.group(id: group.id)?.description == "new text")
    }

    @Test func duplicateRootGroupIsRefused() async throws {
        let group = try await newGroup()
        await #expect(throws: PicDBError.duplicate(group.identifier)) {
            try await self.repo.addGroup(NewGroup(identifier: group.identifier))
        }
    }

    @Test func renameRootGroupToExistingRootIsRefused() async throws {
        let first = try await newGroup()
        var second = try await newGroup()
        second.identifier = first.identifier
        await #expect(throws: PicDBError.duplicate(first.identifier)) {
            try await self.repo.updateGroup(second)
        }
    }

    @Test func addPictureToGroupAddsAncestorChain() async throws {
        let picture = try await newPicture()
        let root = try await newGroup()
        let parent = try await newGroup(parent: root)
        let child = try await newGroup(parent: parent)

        try await repo.addPicture(picture.id, toGroup: child.id)

        #expect(try await groupIDs(ofPicture: picture) == [root.id, parent.id, child.id])
        #expect(try await repo.pictures(inGroup: root.id).map(\.id) == [picture.id])
    }

    @Test func removePictureFromGroupRemovesDescendantsAndUnusedAncestors() async throws {
        let picture = try await newPicture()
        let root = try await newGroup()
        let parent = try await newGroup(parent: root)
        let child = try await newGroup(parent: parent)
        try await repo.addPicture(picture.id, toGroup: child.id)

        try await repo.removePicture(picture.id, fromGroup: parent.id)

        #expect(try await groupIDs(ofPicture: picture).isEmpty)
    }

    @Test func removePictureFromGroupKeepsSharedAncestor() async throws {
        let picture = try await newPicture()
        let root = try await newGroup()
        let first = try await newGroup(parent: root)
        let second = try await newGroup(parent: root)
        try await repo.addPicture(picture.id, toGroup: first.id)
        try await repo.addPicture(picture.id, toGroup: second.id)

        try await repo.removePicture(picture.id, fromGroup: first.id)

        #expect(try await groupIDs(ofPicture: picture) == [root.id, second.id])
    }

    @Test func moveGroupUpdatesPictureAssignments() async throws {
        let oldParent = try await newGroup()
        let newParent = try await newGroup()
        var child = try await newGroup(parent: oldParent)
        let picture = try await newPicture()
        try await repo.addPicture(picture.id, toGroup: child.id)

        child.parentID = newParent.id
        try await repo.updateGroup(child)

        #expect(try await groupIDs(ofPicture: picture) == [child.id, newParent.id])
        #expect(try await repo.pictures(inGroup: oldParent.id).isEmpty)
        #expect(try await repo.pictures(inGroup: newParent.id).map(\.id) == [picture.id])
    }

    @Test func moveGroupBelowOwnDescendantIsRefused() async throws {
        var parent = try await newGroup()
        let child = try await newGroup(parent: parent)
        parent.parentID = child.id
        await #expect(throws: PicDBError.self) { try await self.repo.updateGroup(parent) }
        #expect(try await repo.group(id: parent.id)?.parentID == nil)
    }

    @Test func addTagToGroupAddsAncestorChain() async throws {
        let group = try await newGroup()
        let root = try await newTag()
        let child = try await newTag(parent: root)
        try await repo.addTag(child.id, toGroup: group.id)
        #expect(try await tagIDs(ofGroup: group) == [root.id, child.id])
        try await repo.removeTag(child.id, fromGroup: group.id)
        #expect(try await tagIDs(ofGroup: group).isEmpty)
    }

    @Test func setGroupTagsPreservesAncestorChain() async throws {
        // test_group_save_preserves_tag_ancestor_chain
        let group = try await newGroup()
        let root = try await newTag()
        let child = try await newTag(parent: root)
        try await repo.setTags([child.id], forGroup: group.id)
        let tags = try await repo.setTags([child.id], forGroup: group.id)
        #expect(Set(tags.map(\.id)) == [root.id, child.id])
    }

    @Test func setPictureGroupsUsesClosure() async throws {
        let picture = try await newPicture()
        let root = try await newGroup()
        let child = try await newGroup(parent: root)
        let other = try await newGroup()
        try await repo.setGroups([child.id, other.id], forPicture: picture.id)
        #expect(try await groupIDs(ofPicture: picture) == [root.id, child.id, other.id])
        try await repo.setGroups([root.id], forPicture: picture.id)
        #expect(try await groupIDs(ofPicture: picture) == [root.id])
    }

    @Test func groupsByTagAndFilter() async throws {
        let group1 = try await newGroup()
        let group2 = try await newGroup()
        let tag = try await newTag()
        try await repo.addTag(tag.id, toGroup: group1.id)

        let withTag = try await repo.groups(withTag: tag.id).map(\.id)
        #expect(withTag.contains(group1.id) && !withTag.contains(group2.id))
        let filtered = try await repo.groups(matching: db.prefix + "G%", allTags: [tag.id])
        #expect(filtered.map(\.id) == [group1.id])
    }

    @Test func groupsWithoutPictures() async throws {
        let parent = try await newGroup()
        let used = try await newGroup(parent: parent)
        let unused = try await newGroup(parent: parent)
        let picture = try await newPicture()
        try await repo.addPicture(picture.id, toGroup: used.id)

        let empty = try await repo.groups(matching: db.prefix + "%", withoutPictures: true)
        #expect(empty.map(\.id) == [unused.id])
        #expect(try await repo.groups(matching: db.prefix + "%").count == 3)
    }

    @Test func deleteGroupWithChildrenKeepsAssignments() async throws {
        let parent = try await newGroup()
        _ = try await newGroup(parent: parent)
        let picture = try await newPicture()
        let tag = try await newTag()
        try await repo.addPicture(picture.id, toGroup: parent.id)
        try await repo.addTag(tag.id, toGroup: parent.id)

        await #expect(throws: PicDBError.self) { try await self.repo.deleteGroup(parent) }

        #expect(try await groupIDs(ofPicture: picture).contains(parent.id))
        #expect(try await tagIDs(ofGroup: parent).contains(tag.id))
    }

    @Test func deleteGroupRemovesAssignments() async throws {
        let group = try await newGroup()
        let picture = try await newPicture()
        try await repo.addPicture(picture.id, toGroup: group.id)
        try await repo.deleteGroup(group)
        #expect(try await repo.group(id: group.id) == nil)
        #expect(try await groupIDs(ofPicture: picture).isEmpty)
    }

    // MARK: Mass assignment, hashes, import

    @Test func changeTagsForSeveralPictures() async throws {
        let root = try await newTag()
        let child = try await newTag(parent: root)
        let other = try await newTag()
        let first = try await newPicture()
        let second = try await newPicture()
        try await repo.addTag(child.id, toPicture: first.id)
        try await repo.addTag(other.id, toPicture: second.id)

        try await repo.changeTags(forPictures: [first.id, second.id],
                                  adding: [child.id], removing: [other.id])
        #expect(try await tagIDs(ofPicture: first) == [root.id, child.id])
        #expect(try await tagIDs(ofPicture: second) == [root.id, child.id])

        // Removing the child keeps the assigned parent.
        try await repo.changeTags(forPictures: [first.id], adding: [], removing: [child.id])
        #expect(try await tagIDs(ofPicture: first) == [root.id])
    }

    @Test func changeGroupsForPicturesAndTagsForGroup() async throws {
        let root = try await newGroup()
        let child = try await newGroup(parent: root)
        let picture = try await newPicture()
        try await repo.changeGroups(forPictures: [picture.id], adding: [child.id], removing: [])
        #expect(try await groupIDs(ofPicture: picture) == [root.id, child.id])
        try await repo.changeGroups(forPictures: [picture.id], adding: [], removing: [root.id])
        #expect(try await groupIDs(ofPicture: picture).isEmpty)

        let tag = try await newTag()
        try await repo.changeTags(forGroup: root.id, adding: [tag.id], removing: [])
        #expect(try await tagIDs(ofGroup: root) == [tag.id])
    }

    @Test func batchReadsByPictureIDs() async throws {
        let group = try await newGroup()
        let tag = try await newTag()
        let first = try await newPicture()
        let second = try await newPicture()
        try await repo.addPicture(first.id, toGroup: group.id)
        try await repo.addTag(tag.id, toPicture: second.id)

        let pictures = try await repo.pictures(ids: [second.id, first.id, Int(Int32.max)])
        #expect(pictures.map(\.id) == [first, second].sorted { $0.path < $1.path }.map(\.id))
        #expect(pictures.first { $0.id == second.id }?.tags == [tag])
        #expect(try await repo.groupIDs(forPictures: [first.id, second.id]) == [first.id: [group.id]])
        #expect(try await repo.pictures(ids: []).isEmpty)
    }

    @Test func tagSearchHonoursLimit() async throws {
        for _ in 0..<3 { _ = try await newTag() }
        #expect(try await repo.tags(matching: db.prefix + "%").count == 3)
        #expect(try await repo.tags(matching: db.prefix + "%", limit: 2).count == 2)
    }

    @Test func rehashPicturesUpdatesReadableFilesOnly() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent(db.prefix + "a.jpg")
        try Data("picture contents".utf8).write(to: file)
        let plain = try await repo.addPicture(NewPicture(identifier: name("P"), path: file.path,
                                                         hash: "stale"))
        // A file:// reference to the same file is resolved like the
        // missing-files check does, and hashed as well.
        let asURL = try await repo.addPicture(NewPicture(identifier: name("P"),
                                                         path: file.absoluteString + "?x"))
        let missing = try await repo.addPicture(NewPicture(
            identifier: name("P"), path: folder.appendingPathComponent("gone.jpg").path))

        let report = try await repo.rehashPictures(pathPattern: "%" + folder.lastPathComponent + "%")

        let expected = "48551902ce9f7df17880c3ed98a8e6ab3f91675aa0c8c079ba62c68fd5a219a7"
        #expect(try await repo.picture(id: plain.id)?.hash == expected)
        #expect(try await repo.picture(id: asURL.id)?.hash == expected)
        #expect(report.updated == 2)
        #expect(Array(report.skipped.keys) == [missing.path])
    }

    @Test func verifyPictureHashesListsModifiedFilesOnly() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        func write(_ name: String, _ contents: String) throws -> URL {
            let url = folder.appendingPathComponent(db.prefix + name)
            try Data(contents.utf8).write(to: url)
            return url
        }
        let expected = "48551902ce9f7df17880c3ed98a8e6ab3f91675aa0c8c079ba62c68fd5a219a7"
        let same = try write("same.jpg", "picture contents")
        let changed = try write("changed.jpg", "picture contents")
        let unchanged = try await repo.addPicture(NewPicture(identifier: name("P"), path: same.path,
                                                             hash: expected.uppercased()))
        // A file:// reference is resolved like the other file checks.
        _ = try await repo.addPicture(NewPicture(identifier: name("P"),
                                                 path: same.absoluteString + "?x", hash: expected))
        let modified = try await repo.addPicture(NewPicture(identifier: name("P"),
                                                            path: changed.path, hash: expected))
        let unhashed = try await repo.addPicture(NewPicture(identifier: name("P"),
                                                            path: try write("new.jpg", "x").path))
        let missing = try await repo.addPicture(NewPicture(
            identifier: name("P"), path: folder.appendingPathComponent("gone.jpg").path,
            hash: expected))
        try Data("edited contents".utf8).write(to: changed)

        let progress = ProgressLog()
        let report = try await repo.verifyPictureHashes(
            pathPattern: "%" + folder.lastPathComponent + "%") { await progress.record($0, $1) }

        #expect(report.modified.map(\.id) == [modified.id])
        #expect(report.modified.first?.storedHash == expected)
        #expect(report.modified.first?.currentHash == (try MediaFiles.hash(contentsOf: changed.path)))
        #expect(report.verified == 2)
        #expect(report.unhashed == [unhashed.path])
        #expect(Array(report.unreadable.keys) == [missing.path])
        let last = await progress.last
        #expect(last?.0 == 3 && last?.1 == 3)  // same, changed, gone; asURL shares a file
        // Nothing is written.
        #expect(try await repo.picture(id: modified.id)?.hash == expected)
        #expect(try await repo.picture(id: unchanged.id)?.hash == expected.uppercased())
    }

    @Test func recalculateHashOfLocalFile() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent(db.prefix + "hash.jpg")
        try Data("picture contents".utf8).write(to: file)
        let picture = try await repo.addPicture(NewPicture(identifier: name("P"), path: file.path))

        let updated = try await repo.recalculateHash(of: picture)

        let expected = "48551902ce9f7df17880c3ed98a8e6ab3f91675aa0c8c079ba62c68fd5a219a7"
        #expect(updated.hash == expected)
        #expect(try await repo.picture(id: picture.id)?.hash == expected)
        await #expect(throws: PicDBError.self) {
            try await self.repo.recalculateHash(of: PictureRecord(id: picture.id, identifier: "x",
                                                                  path: folder.path + "/gone.jpg"))
        }
    }

    @Test func measurePicturesStoresFileAndPictureSize() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = folder.appendingPathComponent(db.prefix + "image.jpg")
        try TestImages.writeJPEG(to: image, width: 40, height: 30)
        let text = folder.appendingPathComponent(db.prefix + "text.jpg")
        try Data("no picture".utf8).write(to: text)
        let first = try await repo.addPicture(NewPicture(identifier: name("P"), path: image.path))
        let second = try await repo.addPicture(NewPicture(identifier: name("P"), path: text.path))
        let gone = try await repo.addPicture(NewPicture(identifier: name("P"),
                                                        path: folder.path + "/gone.jpg"))
        #expect(try await repo.properties(ofPicture: first.id) == nil)
        let ids = [first.id, second.id, gone.id]

        let report = try await repo.measurePictures(ids: ids)

        #expect(report.updated == 2)
        #expect(Array(report.skipped.keys) == [gone.path])
        let size = try FileManager.default.attributesOfItem(atPath: image.path)[.size] as? Int
        #expect(try await repo.properties(ofPicture: first.id)
                == PictureProperties(fileSize: size ?? -1, width: 40, height: 30))
        #expect(try await repo.properties(ofPicture: second.id)
                == PictureProperties(fileSize: 10, width: nil, height: nil))

        // Changed file: measured again, unless only missing ones are asked for.
        try TestImages.writeJPEG(to: image, width: 20, height: 10)
        let missing = try await repo.measurePictures(ids: ids, onlyMissing: true)
        #expect(missing.updated == 0 && missing.skipped.count == 1)
        #expect(try await repo.properties(ofPicture: first.id)?.width == 40)
        try await repo.measurePictures(ids: ids)
        #expect(try await repo.properties(ofPicture: first.id)?.width == 20)
    }

    @Test func recalculateHashAndImportStorePictureSize() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = folder.appendingPathComponent(db.prefix + "image.jpg")
        try TestImages.writeJPEG(to: image, width: 40, height: 30)

        let report = try await repo.importNewMedia(in: folder.path, recursive: false, limit: 10)

        let picture = try #require(report.imported.first)
        #expect(try await repo.properties(ofPicture: picture.id)?.width == 40)
        try TestImages.writeJPEG(to: image, width: 20, height: 10)
        try await repo.recalculateHash(of: picture)
        #expect(try await repo.properties(ofPicture: picture.id)?.width == 20)
    }

    @Test func recognizeTextStoresItAndFiltersByWords() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let sign = folder.appendingPathComponent(db.prefix + "sign.png")
        try TestImages.writeText(["EXIT BERLIN", "Platform 7"], to: sign)
        let plain = folder.appendingPathComponent(db.prefix + "plain.jpg")
        try TestImages.writeJPEG(to: plain, width: 400, height: 300)
        let withText = try await repo.addPicture(NewPicture(identifier: name("P"), path: sign.path))
        let without = try await repo.addPicture(NewPicture(identifier: name("P"), path: plain.path))
        let gone = try await repo.addPicture(NewPicture(identifier: name("P"),
                                                        path: folder.path + "/" + db.prefix + "gone.jpg"))
        let video = try await repo.addPicture(NewPicture(identifier: name("P"),
                                                         path: folder.path + "/" + db.prefix + "clip.mov"))
        let ids = [withText.id, without.id, gone.id, video.id]
        #expect(try await repo.text(ofPicture: withText.id) == nil)

        let report = try await repo.recognizeText(ids: ids)

        #expect(report.scanned == 2)
        #expect(Array(report.skipped.keys) == [gone.path])  // videos are left out
        #expect(try await repo.text(ofPicture: withText.id)?.contains("BERLIN") == true)
        #expect(try await repo.text(ofPicture: without.id) == "")
        #expect(try await repo.text(ofPicture: video.id) == nil)
        // Unchanged files are not analyzed again.
        #expect(try await repo.recognizeText(ids: ids).scanned == 0)

        func found(_ words: String) async throws -> [Int] {
            try await repo.pictures(matching: PictureFilter(path: "%" + db.prefix + "%",
                                                            textWords: words)).map(\.id)
        }
        #expect(try await found("berlin exit") == [withText.id])
        #expect(try await found("berlin hamburg").isEmpty)
        #expect(try await found("").count == 4)
    }

    @Test func correctedTextIsKeptUntilTheFileChanges() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(db.prefix + "sign.png")
        try TestImages.writeText(["EXIT BERLIN"], to: url)
        let sign = try await repo.addPicture(NewPicture(identifier: name("P"), path: url.path))
        try await repo.recognizeText(ids: [sign.id])
        #expect(try await repo.storedText(ofPicture: sign.id)?.isEdited == false)

        try await repo.setText("  Exit Berlin Mitte\n", ofPicture: sign.id)
        #expect(try await repo.storedText(ofPicture: sign.id)
                == PictureText(text: "Exit Berlin Mitte", isEdited: true))

        // A later run keeps the correction...
        #expect(try await repo.recognizeText(ids: [sign.id]).scanned == 0)
        #expect(try await repo.text(ofPicture: sign.id) == "Exit Berlin Mitte")
        // ...unless forced (Recognize Again) or the file changed.
        try await repo.recognizeText(ids: [sign.id], force: true)
        #expect(try await repo.storedText(ofPicture: sign.id)?.isEdited == false)
        try await repo.setText("corrected", ofPicture: sign.id)
        try await Task.sleep(for: .milliseconds(20))  // a newer modification date
        try TestImages.writeText(["PLATFORM 7"], to: url)
        #expect(try await repo.recognizeText(ids: [sign.id]).scanned == 1)
        #expect(try await repo.text(ofPicture: sign.id)?.contains("PLATFORM") == true)

        let gone = try await repo.addPicture(NewPicture(identifier: name("P"),
                                                        path: folder.path + "/gone.jpg"))
        await #expect(throws: PicDBError.self) { try await repo.setText("x", ofPicture: gone.id) }
    }

    @Test func importNewMediaSkipsRegisteredAndUnreadableFiles() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        func write(_ name: String) throws -> String {
            let url = folder.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try Data(name.utf8).write(to: url)
            return url.path
        }
        let registered = try write(db.prefix + "registered.jpg")
        let first = try write(db.prefix + "a.jpg")
        let second = try write("sub/" + db.prefix + "b.png")
        let locked = try write(db.prefix + "c.heic")
        _ = try write(db.prefix + "notes.txt")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644],
                                                       ofItemAtPath: locked) }
        _ = try await repo.addPicture(NewPicture(identifier: db.prefix + "registered.jpg", path: registered))

        let progress = ProgressLog()
        let report = try await repo.importNewMedia(in: folder.path, recursive: true, limit: 10) {
            await progress.record($0, $1)
        }

        #expect(Set(report.imported.map(\.path)) == [first, second])
        #expect(report.imported.map(\.identifier).sorted() == [db.prefix + "a.jpg", db.prefix + "b.png"])
        #expect(report.imported.allSatisfy { $0.hash?.count == 64 })
        #expect(Array(report.unreadable.keys) == [locked])
        #expect(!report.limitReached)
        let last = await progress.last
        #expect(last?.0 == 3 && last?.1 == 3)
        #expect(try await repo.picture(path: first) != nil)

        let flat = try await repo.importNewMedia(in: folder.path, recursive: false, limit: 1)
        #expect(flat.imported.isEmpty)       // UT_a is registered now
        #expect(flat.limitReached)           // the locked file filled the limit
    }

    @Test func importNewMediaAssignsTheImportTagWithAncestors() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let parent = try await newTag()
        let child = try await newTag(parent: parent)
        for name in ["a.jpg", "b.jpg"] {
            try Data(name.utf8).write(to: folder.appendingPathComponent(db.prefix + name))
        }

        let report = try await repo.importNewMedia(in: folder.path, recursive: false,
                                                   limit: 10, tagID: child.id)

        #expect(report.tag == child)
        #expect(!report.tagMissing)
        #expect(report.imported.count == 2)
        for picture in report.imported {
            #expect(Set(picture.tags.map(\.id)) == [parent.id, child.id])
            #expect(Set(try await repo.tags(forPicture: picture.id).map(\.id))
                    == [parent.id, child.id])
        }
    }

    @Test func importNewMediaReportsAMissingImportTag() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let doomed = try await newTag()
        try await repo.deleteTag(doomed)
        try Data("x".utf8).write(to: folder.appendingPathComponent(db.prefix + "x.jpg"))

        let report = try await repo.importNewMedia(in: folder.path, recursive: false,
                                                   limit: 10, tagID: doomed.id)

        #expect(report.imported.count == 1)
        #expect(report.tagMissing)
        #expect(report.tag == nil)
        #expect(report.imported[0].tags.isEmpty)
    }

    // MARK: Unify numbering

    /// Files `prefix + img-N.jpg` registered with the file name as identifier.
    private func numberedPictures(_ numbers: [Int], in folder: URL) async throws
        -> [PictureRecord] {
        var pictures: [PictureRecord] = []
        for number in numbers {
            let file = folder.appendingPathComponent(db.prefix + "img-\(number).jpg")
            try Data("\(number)".utf8).write(to: file)
            pictures.append(try await repo.addPicture(
                NewPicture(identifier: file.lastPathComponent, path: file.path)))
        }
        return pictures
    }

    @Test func applyNumberingRenamesFilesAndRecords() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        var pictures = try await numberedPictures([1, 10, 100], in: folder)
        pictures[1].identifier = name("custom")
        try await repo.updatePicture(pictures[1])

        let plan = try await repo.numberingPlan(for: pictures)
        #expect(plan.renames.count == 2)
        #expect(plan.unchanged == 1)
        try await repo.applyNumbering(plan.renames)

        let first = try #require(try await repo.picture(id: pictures[0].id))
        #expect(first.path == folder.appendingPathComponent(db.prefix + "img-001.jpg").path)
        #expect(first.identifier == db.prefix + "img-001.jpg")
        let second = try #require(try await repo.picture(id: pictures[1].id))
        #expect(second.path.hasSuffix("img-010.jpg"))
        #expect(second.identifier == pictures[1].identifier)
        #expect(FileManager.default.fileExists(atPath: second.path))
        #expect(!FileManager.default.fileExists(atPath: pictures[1].path))
        #expect(try String(contentsOfFile: second.path, encoding: .utf8) == "10")
    }

    @Test func numberingPlanSkipsPathsOfOtherPictures() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let pictures = try await numberedPictures([1, 10], in: folder)
        // A record without a file holds the new name of img-1.
        _ = try await repo.addPicture(NewPicture(
            identifier: name("P"), path: folder.appendingPathComponent(db.prefix + "img-01.jpg").path))

        let plan = try await repo.numberingPlan(for: pictures)

        #expect(plan.renames.isEmpty)
        #expect(plan.skipped.map(\.reason) == [db.prefix + "img-01.jpg belongs to another picture"])
    }

    @Test func applyNumberingUndoesEverythingWhenAFileCannotBeRenamed() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let pictures = try await numberedPictures([1, 2, 10], in: folder)
        let plan = try await repo.numberingPlan(for: pictures)
        #expect(plan.renames.count == 2)
        // Meanwhile another program takes the new name of img-2.
        try Data("other".utf8).write(to: folder.appendingPathComponent(db.prefix + "img-02.jpg"))

        await #expect(throws: (any Error).self) { try await repo.applyNumbering(plan.renames) }

        for picture in pictures {
            #expect(try await repo.picture(id: picture.id)?.path == picture.path)
            #expect(FileManager.default.fileExists(atPath: picture.path))
        }
        #expect(!FileManager.default.fileExists(
            atPath: folder.appendingPathComponent(db.prefix + "img-01.jpg").path))
        #expect(try String(contentsOf: folder.appendingPathComponent(db.prefix + "img-02.jpg"),
                           encoding: .utf8) == "other")
    }

    // MARK: Change Paths

    @Test func changePathsMovesRecordsAndTheirUndoRestoresThem() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let pictures = try await numberedPictures([1, 2], in: folder)
        var custom = pictures[1]
        custom.identifier = name("custom")
        custom.hash = "old-hash"
        try await repo.updatePicture(custom)
        let moved = folder.appendingPathComponent("moved")
        try FileManager.default.createDirectory(at: moved, withIntermediateDirectories: true)
        for picture in pictures {
            try FileManager.default.moveItem(
                atPath: picture.path,
                toPath: moved.appendingPathComponent((picture.path as NSString).lastPathComponent).path)
        }
        let rule = PathRewriting.Rule(find: folder.path + "/", replacement: moved.path + "/")

        let plan = try await repo.pathChangePlan(
            for: [pictures[0], try #require(try await repo.picture(id: custom.id))], rule: rule)
        #expect(plan.changes.count == 2)
        #expect(plan.missingFiles == 0)
        try await repo.changePaths(plan.changes.map {
            PathRewriting.Change(pictureID: $0.pictureID, oldPath: $0.oldPath, newPath: $0.newPath,
                                 oldIdentifier: $0.oldIdentifier, newIdentifier: $0.newIdentifier,
                                 hash: $0.pictureID == custom.id ? "new-hash" : nil,
                                 oldHash: $0.oldHash)
        })

        let first = try #require(try await repo.picture(id: pictures[0].id))
        #expect(first.path == moved.appendingPathComponent(db.prefix + "img-1.jpg").path)
        #expect(first.identifier == db.prefix + "img-1.jpg")
        let second = try #require(try await repo.picture(id: custom.id))
        #expect(second.identifier == custom.identifier)
        #expect(second.hash == "new-hash")

        try await repo.changePaths(plan.changes.map { $0.reversed(restoringHash: true) })
        #expect(try await repo.picture(id: pictures[0].id)?.path == pictures[0].path)
        let restored = try #require(try await repo.picture(id: custom.id))
        #expect((restored.path, restored.identifier, restored.hash)
                == (custom.path, custom.identifier, "old-hash"))
    }

    @Test func changePathsChangesNothingIfAPictureMovedMeanwhile() async throws {
        let first = try await newPicture()
        let second = try await newPicture()
        let rule = PathRewriting.Rule(find: "/path/", replacement: "/other/")
        let plan = try await repo.pathChangePlan(for: [first, second], rule: rule)
        #expect(plan.changes.count == 2)
        #expect(plan.missingFiles == 2)
        var meanwhile = second
        meanwhile.path = "/elsewhere/" + second.identifier
        try await repo.updatePicture(meanwhile)

        await #expect(throws: PicDBError.self) { try await self.repo.changePaths(plan.changes) }

        #expect(try await repo.picture(id: first.id)?.path == first.path)
    }

    @Test func changePathsKeepsAnIdentifierEditedMeanwhile() async throws {
        let picture = try await repo.addPicture(NewPicture(
            identifier: db.prefix + "a.tif", path: "/path/\(db.prefix)a.tif"))
        let plan = try await repo.pathChangePlan(
            for: [picture], rule: .init(kind: .fileExtension, replacement: "jpg"))
        var edited = picture
        edited.identifier = name("edited")
        try await repo.updatePicture(edited)

        try await repo.changePaths(plan.changes)

        let result = try #require(try await repo.picture(id: picture.id))
        #expect(result.path == "/path/\(db.prefix)a.jpg")
        #expect(result.identifier == edited.identifier)
    }

    @Test func pathChangePlanSkipsPathsOfOtherPictures() async throws {
        let picture = try await newPicture()
        _ = try await repo.addPicture(NewPicture(
            identifier: name("taken"), path: "/other/" + picture.identifier + ".jpg"))
        let moved = try await repo.addPicture(NewPicture(
            identifier: name("Q"), path: "/path/" + picture.identifier + ".jpg"))

        let plan = try await repo.pathChangePlan(
            for: [moved], rule: .init(find: "/path/", replacement: "/other/"))

        #expect(plan.changes.isEmpty)
        #expect(plan.skipped.map(\.reason) == ["the new path belongs to another picture"])
    }

    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("picdb-repo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: Transactions

    @Test func transactionRollsBackOnError() async throws {
        let parent = try await newGroup()
        _ = try await newGroup(parent: parent)
        let picture = try await newPicture()
        try await repo.addPicture(picture.id, toGroup: parent.id)

        // The second statement violates groups_parent, so the first must be
        // rolled back as well.
        await #expect(throws: (any Error).self) {
            try await self.repo.transaction { db in
                _ = try await db.query("DELETE FROM picture2group WHERE \"group\" = \(parent.id)",
                                       logger: self.repo.logger)
                _ = try await db.query("DELETE FROM groups WHERE id = \(parent.id)",
                                       logger: self.repo.logger)
            }
        }

        #expect(try await groupIDs(ofPicture: picture).contains(parent.id))
    }
}

extension Repository {
    /// Test helper: raw assignment rows without the ancestor chain.
    func insert(_ assignment: Assignment, _ pairs: [Hierarchy.ReparentPlan.Pair],
                onClient _: Repository) async throws {
        try await transaction { db in try await insert(assignment, pairs, on: db) }
    }
}

actor ProgressLog {
    private(set) var last: (Int, Int)?
    func record(_ done: Int, _ total: Int) { last = (done, total) }
}
