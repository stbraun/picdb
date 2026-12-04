// Flags (tag_flags) in pictest. Flags count for the whole database, so all
// tests that set flags live in this serialized suite.

import Foundation
import Testing
@testable import PicDBCore
import PicDBTestSupport

@Suite struct FlagRuleTests {
    @Test func slotsFollowTheOrderOfTheFlags() {
        let flags = [TagFlag(tagID: 7, color: .red), TagFlag(tagID: 3, color: .blue),
                     TagFlag(tagID: 5, color: .red)]
        #expect(TagFlag.slots(flags, for: [3, 5, 9]) == [nil, .blue, .red])
        #expect(TagFlag.slots(flags, for: []) == [nil, nil, nil])
        #expect(TagFlag.slots([], for: [3]).isEmpty)
    }
}

@Suite(.serialized) final class FlagRepositoryTests {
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

    private func newTag(parent: Tag? = nil) async throws -> Tag {
        try await repo.addTag(NewTag(identifier: db.name("T"), description: "",
                                     parentID: parent?.id))
    }

    /// Flags of this test's tags, in order.
    private func ownFlags(_ tags: [Tag]) async throws -> [TagFlag] {
        let ids = Set(tags.map(\.id))
        return try await repo.tagFlags().filter { ids.contains($0.tagID) }
    }

    @Test func setChangeAndRemoveFlags() async throws {
        let (a, b) = (try await newTag(), try await newTag())
        try await repo.setFlag(.red, forTag: a.id)
        try await repo.setFlag(.blue, forTag: b.id)
        #expect(try await ownFlags([a, b]) == [TagFlag(tagID: a.id, color: .red),
                                               TagFlag(tagID: b.id, color: .blue)])
        // A new color keeps the place.
        try await repo.setFlag(.green, forTag: a.id)
        #expect(try await ownFlags([a, b]).map(\.color) == [.green, .blue])
        try await repo.setFlag(nil, forTag: a.id)
        try await repo.setFlag(nil, forTag: a.id)  // nothing to remove: fine
        #expect(try await ownFlags([a, b]) == [TagFlag(tagID: b.id, color: .blue)])
        // A deleted tag loses its flag.
        try await repo.deleteTag(b)
        #expect(try await ownFlags([a, b]).isEmpty)
    }

    @Test func atMostFiveFlags() async throws {
        let others = try await repo.tagFlags().count
        try #require(others < TagFlag.limit, "pictest has \(others) flags of its own")
        var tags: [Tag] = []
        for _ in others..<TagFlag.limit {
            let tag = try await newTag()
            try await repo.setFlag(.yellow, forTag: tag.id)
            tags.append(tag)
        }
        let sixth = try await newTag()
        await #expect(throws: PicDBError.tooManyFlags) {
            try await repo.setFlag(.red, forTag: sixth.id)
        }
        // Changing the color of a flagged tag still works when all are used.
        try await repo.setFlag(.purple, forTag: tags[0].id)
        #expect(try await ownFlags(tags).first?.color == .purple)
        try await repo.setFlag(nil, forTag: tags[0].id)
        try await repo.setFlag(.red, forTag: sixth.id)
        #expect(try await ownFlags(tags + [sixth]).last == TagFlag(tagID: sixth.id, color: .red))
    }

    @Test func unknownTagIsRefused() async throws {
        let tag = try await newTag()
        try await repo.deleteTag(tag)
        await #expect(throws: PicDBError.self) {
            try await repo.setFlag(.red, forTag: tag.id)
        }
    }

    @Test func groupsAndPicturesCarryFlagsOfAncestorTags() async throws {
        let parent = try await newTag()
        let child = try await newTag(parent: parent)
        try await repo.setFlag(.orange, forTag: parent.id)
        let group = try await repo.addGroup(NewGroup(identifier: db.name("G"), description: ""))
        let other = try await repo.addGroup(NewGroup(identifier: db.name("G"), description: ""))
        _ = try await repo.setTags([child.id], forGroup: group.id)
        let flagged = try await repo.flaggedTagsOfGroups()
        #expect(flagged[group.id] == [parent.id])
        #expect(flagged[other.id] == nil)

        let identifier = db.name("P")
        let picture = try await repo.addPicture(NewPicture(identifier: identifier,
                                                           path: "/path/" + identifier))
        try await repo.addTag(child.id, toPicture: picture.id)
        let loaded = try #require(try await repo.pictures(ids: [picture.id]).first)
        let flags = try await ownFlags([parent, child])
        #expect(TagFlag.slots(flags, for: Set(loaded.tags.map(\.id))) == [.orange])
    }
}
