import Testing
@testable import PicDBCore

/// Pure hierarchy rules. Tree used by most tests:
///
///     1 ── 2 ── 4
///     │    └─── 5
///     └─── 3
///     6 (separate root)
@Suite struct HierarchyTests {
    let parents: Hierarchy.ParentMap = [2: 1, 3: 1, 4: 2, 5: 2]

    /// 1 > 2 > 3, 1 > 4; 5 alone.
    @Test func emptiedEntries() {
        let parents: Hierarchy.ParentMap = [2: 1, 3: 2, 4: 1]
        // The last pictures of 3 went: 3, 2 and 1 are empty, but 4 never
        // had pictures and keeps 1.
        #expect(Hierarchy.emptied(before: [1: 2, 2: 2, 3: 2], after: [:], parents: parents)
                == [3, 2])
        // Everything below 1 lost its pictures: children first.
        #expect(Hierarchy.emptied(before: [1: 3, 2: 2, 3: 2, 4: 1], after: [:],
                                  parents: parents) == [3, 2, 4, 1])
        // 2 still has pictures of its own: only 3 goes.
        #expect(Hierarchy.emptied(before: [1: 3, 2: 3, 3: 2], after: [1: 1, 2: 1],
                                  parents: parents) == [3])
        // Entries that were empty before are no question.
        #expect(Hierarchy.emptied(before: [5: 0], after: [:], parents: parents).isEmpty)
        #expect(Hierarchy.emptied(before: [5: 1], after: [5: 1], parents: parents).isEmpty)
    }

    @Test func ancestors() {
        #expect(Hierarchy.hasAncestor(4, 1, in: parents))
        #expect(Hierarchy.hasAncestor(4, 2, in: parents))
        #expect(!Hierarchy.hasAncestor(4, 4, in: parents))  // strict
        #expect(!Hierarchy.hasAncestor(3, 2, in: parents))
        #expect(Hierarchy.ancestorChain(4, in: parents) == [4, 2, 1])
        #expect(Hierarchy.ancestorChain(nil, in: parents) == [])
        #expect(Hierarchy.closure(of: [4, 3], in: parents) == [1, 2, 3, 4])
    }

    @Test func cyclesTerminate() {
        let cyclic: Hierarchy.ParentMap = [1: 2, 2: 1]
        #expect(!Hierarchy.hasAncestor(1, 3, in: cyclic))
        #expect(Hierarchy.ancestorChain(1, in: cyclic) == [1, 2])
        #expect(Hierarchy.keysToRemove(unassigning: 1, in: cyclic, assigned: [1, 2]) == [1, 2])
    }

    @Test func removingRemovesDescendantsAndUnusedAncestors() {
        // test_remove_picture_from_group_removes_descendants_and_unused_ancestors
        let keys = Hierarchy.keysToRemove(unassigning: 2, in: parents, assigned: [1, 2, 4])
        #expect(keys == [1, 2, 4])
    }

    @Test func removingKeepsSharedAncestor() {
        // test_remove_tag_from_picture_keeps_shared_ancestor
        let keys = Hierarchy.keysToRemove(unassigning: 4, in: parents, assigned: [1, 2, 4, 5])
        #expect(keys == [4])
        let other = Hierarchy.keysToRemove(unassigning: 2, in: parents, assigned: [1, 2, 3])
        #expect(other == [2])
    }

    @Test func removingIgnoresUnassignedKeys() {
        #expect(Hierarchy.keysToRemove(unassigning: 6, in: parents, assigned: [1, 2]) == [])
    }

    @Test func reparentToNewBranch() {
        // test_move_tag_updates_picture_and_group_assignments, in miniature:
        // move 2 below 6. Owner 10 has 4 (only child branch), owner 11 has 2
        // and 3 (sibling branch keeps 1).
        let plan = try! Hierarchy.reparentPlan(
            moving: 2, below: 6, in: parents,
            assigned: [10: [1, 2, 4], 11: [1, 2, 3]])
        #expect(Set(plan.toAdd) == [.init(owner: 10, member: 6), .init(owner: 11, member: 6)])
        #expect(plan.toRemove == [.init(owner: 10, member: 1)])
        #expect(plan.affectedOwners == [10, 11])
        #expect(plan.affectedAncestors == [1, 6])
    }

    @Test func unlinkRemovesOldAncestors() {
        let plan = try! Hierarchy.reparentPlan(moving: 4, below: nil, in: parents,
                                               assigned: [10: [1, 2, 4]])
        #expect(plan.toAdd.isEmpty)
        #expect(plan.toRemove == [.init(owner: 10, member: 2), .init(owner: 10, member: 1)])
    }

    @Test func sameParentIsNoChange() {
        let plan = try! Hierarchy.reparentPlan(moving: 4, below: 2, in: parents,
                                               assigned: [10: [1, 2, 4]])
        #expect(plan.isEmpty)
        #expect(plan.affectedOwners.isEmpty)
    }

    @Test func movingBelowItselfOrDescendantIsRefused() {
        #expect(throws: PicDBError.self) {
            try Hierarchy.reparentPlan(moving: 1, below: 4, in: parents, assigned: [:])
        }
        #expect(throws: PicDBError.self) {
            try Hierarchy.reparentPlan(moving: 2, below: 2, in: parents, assigned: [:])
        }
    }

    @Test func sharedAncestorStaysOnMove() {
        // Move 4 below 3: 1 is shared by old and new chain, 2 still needed by 5.
        let plan = try! Hierarchy.reparentPlan(moving: 4, below: 3, in: parents,
                                               assigned: [10: [1, 2, 4, 5]])
        #expect(plan.toAdd == [.init(owner: 10, member: 3)])
        #expect(plan.toRemove.isEmpty)
    }

    @Test func subtreeAndChange() {
        #expect(Hierarchy.subtree(of: [2], in: parents) == [2, 4, 5])
        #expect(Hierarchy.subtree(of: [6, 3], in: parents) == [3, 6])
        // Removing 4 keeps the still-assigned parent 2 (and 1); adding 3
        // brings its ancestor 1.
        #expect(Hierarchy.changed([1, 2, 4], adding: [3], removing: [4], in: parents) == [1, 2, 3])
        // Removing 2 takes its subtree; 1 stays because it is assigned.
        #expect(Hierarchy.changed([1, 2, 4, 5], adding: [], removing: [2], in: parents) == [1])
        // Adding wins over removing an ancestor of the added entry.
        #expect(Hierarchy.changed([], adding: [4], removing: [1], in: parents) == [1, 2, 4])
    }
}
