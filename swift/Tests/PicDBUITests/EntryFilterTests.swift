import Testing
@testable import PicDBCore
@testable import PicDBUI

@Suite @MainActor struct EntryFilterTests {
    /// 1 ── 2 ── 4, 1 ── 3; 5 separate.
    let tags = [Tag(id: 1, identifier: "a"), Tag(id: 2, identifier: "b", parentID: 1),
                Tag(id: 3, identifier: "c", parentID: 1), Tag(id: 4, identifier: "d", parentID: 2),
                Tag(id: 5, identifier: "e")]

    @Test func queryIsActiveOnlyWhenItRestricts() {
        #expect(!EntryQuery().isActive)
        #expect(!EntryQuery(identifier: "", description: "").isActive)  // empty means any
        #expect(EntryQuery(identifier: "x%").isActive)
        #expect(EntryQuery(limit: 10).isActive)
        #expect(EntryQuery(withoutPictures: true).isActive)
        #expect(EntryQuery(tagIDs: [1]).isActive)
        #expect(EntryQuery(person: "Anna").isActive)
        #expect(!EntryQuery(person: " ").isActive)
    }

    @Test func strictTreeFilterKeepsMatchesAndAncestorsOnly() {
        let forest = TreeNode.forest(tags)
        let kept = TreeNode.filter(forest, keeping: [2, 5])
        #expect(kept.map(\.id) == [1, 5])
        #expect(kept[0].children?.map(\.id) == [2])   // 3 dropped
        #expect(kept[0].children?[0].children == nil) // 4 dropped
        #expect(TreeNode.filter(forest, keeping: []).isEmpty)
    }

    @Test func applyRunsTheQueryAndResetClearsIt() async {
        let app = AppModel(parameters: DatabaseParameters(name: "pictest", user: "sb"))
        var received: [EntryQuery] = []
        let filter = EntryFilter<Tag> { query in
            received.append(query)
            return [Tag(id: 4, identifier: "d", parentID: 2)]
        }
        let forest = TreeNode.forest(tags)

        await filter.apply(app: app)                 // nothing restricted: no query
        #expect(received.isEmpty)
        #expect(filter.filtered(forest) == forest)

        filter.query.identifier = "d%"
        filter.query.description = ""
        await filter.apply(app: app)
        #expect(received == [EntryQuery(identifier: "d%", description: "%")])
        #expect(filter.matches == [4])
        #expect(filter.filtered(forest).map(\.id) == [1])

        filter.reset()
        #expect(filter.matches == nil)
        #expect(filter.query == EntryQuery())
    }
}
