// Database tests against pictest, ported from test/test_persistence.py and
// test/test_picture_filters.py. Fixtures use UT_ identifiers; after every
// test, test/cleardb.sql removes them (like the Python teardown_method).
// Never point these tests at another database.

import Foundation
import PostgresNIO
import Testing
@testable import PicDBCore

enum TestDatabase {
    static let parameters = DatabaseParameters(name: "pictest", user: "sb")

    static let repositoryRoot = URL(fileURLWithPath: #filePath)  // swift/Tests/PicDBCoreTests/
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    /// Run test/cleardb.sql with psql, synchronously.
    static func clear() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["psql", "-q", "-U", parameters.user, "-d", parameters.name,
                             "-p", String(parameters.port), "-f",
                             repositoryRoot.appendingPathComponent("test/cleardb.sql").path]
        process.standardOutput = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
    }
}

/// One instance per test: `init` starts a connection pool, `deinit` stops it
/// and clears the fixtures. Serialized, so cleanups never hit other tests.
@Suite(.serialized) final class RepositoryTests {
    let repo = Repository(parameters: TestDatabase.parameters)
    private let pool: Task<Void, Never>

    init() async {
        pool = await repo.startPool()
    }

    deinit {
        pool.cancel()
        TestDatabase.clear()
    }

    // MARK: Fixtures

    private func name(_ prefix: String) -> String {
        prefix + UUID().uuidString.prefix(13)
    }

    private func newTag(parent: Tag? = nil, description: String? = "") async throws -> Tag {
        try await repo.addTag(NewTag(identifier: name("UT_T_"), description: description,
                                     parentID: parent?.id))
    }

    private func newGroup(parent: PictureGroup? = nil) async throws -> PictureGroup {
        try await repo.addGroup(NewGroup(identifier: name("UT_G_"), description: "",
                                         parentID: parent?.id))
    }

    private func newPicture(description: String? = "") async throws -> PictureRecord {
        let identifier = name("UT_P_")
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
        let matches = try await repo.tags(matching: "UT\\_T\\_%")
        #expect(matches.contains(tag))  // NULL description matches '%'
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
        let shared = name("UT_T_")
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
            try await self.repo.addPicture(NewPicture(identifier: self.name("UT_P_"),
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
        first.hash = "UT_hash"
        second.hash = "UT_hash"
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

    @Test func filterAppliesPathDescriptionLimitAndOrder() async throws {
        let a = try await repo.addPicture(NewPicture(identifier: "UT_P_a", path: "/path/UT_f/a.jpg",
                                                     description: "beach"))
        let b = try await repo.addPicture(NewPicture(identifier: "UT_P_b", path: "/path/UT_f/b.jpg",
                                                     description: "beach"))
        _ = try await repo.addPicture(NewPicture(identifier: "UT_P_c", path: "/path/UT_f/c.jpg",
                                                 description: "mountain"))
        let filter = PictureFilter(path: "/path/UT\\_f/%", description: "%beach%", limit: 10)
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

        let filter = PictureFilter(path: "/path/UT\\_P\\_%", limit: nil,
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

        let filter = PictureFilter(path: "/path/UT\\_P\\_%", limit: nil,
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
        let filtered = try await repo.groups(matching: "UT\\_G\\_%", allTags: [tag.id])
        #expect(filtered.map(\.id) == [group1.id])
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
