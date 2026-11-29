import Testing
@testable import PicDBCore
@testable import PicDBUI

/// Tree: 1 ── 2 ── 4, 1 ── 3; 6 separate.
@Suite struct AssignmentSelectionTests {
    let parents: Hierarchy.ParentMap = [2: 1, 3: 1, 4: 2]

    @Test func singleOwnerChecksAncestorsAndUnchecksSubtree() {
        var selection = AssignmentSelection(memberSets: [[1, 3]])
        #expect(selection.state(of: 3) == .on)
        #expect(selection.state(of: 4) == .off)

        selection.toggle(4, parents: parents)  // check 4: brings 2 (1 is there)
        #expect(selection.adding == [2, 4])
        #expect(selection.checked == [1, 2, 3, 4])

        selection.toggle(2, parents: parents)  // uncheck 2: takes 4, keeps 1
        #expect(selection.adding.isEmpty)
        #expect(selection.removing.isEmpty)
        #expect(!selection.hasChanges)

        selection.toggle(3, parents: parents)  // uncheck 3: parent 1 stays
        #expect(selection.removing == [3])
        #expect(selection.state(of: 1) == .on)
    }

    @Test func matchesRepositoryRule() {
        // What the outline shows is what Hierarchy.changed will store.
        var selection = AssignmentSelection(memberSets: [[1, 2, 4]])
        selection.toggle(4, parents: parents)
        selection.toggle(3, parents: parents)
        let stored = Hierarchy.changed([1, 2, 4], adding: selection.adding,
                                       removing: selection.removing, in: parents)
        #expect(stored == selection.checked)
        #expect(stored == [1, 2, 3])
    }

    @Test func severalOwnersShowMixedAndAssignToAll() {
        var selection = AssignmentSelection(memberSets: [[1, 3], [1], [6]])
        #expect(selection.state(of: 1) == .mixed)
        #expect(selection.state(of: 6) == .mixed)
        #expect(selection.state(of: 2) == .off)

        selection.toggle(3, parents: parents)   // mixed -> on for all, with 1
        #expect(selection.state(of: 3) == .on)
        #expect(selection.state(of: 1) == .on)
        #expect(selection.adding == [1, 3])

        selection.toggle(1, parents: parents)   // on -> off for all, with 3
        #expect(selection.state(of: 1) == .off)
        #expect(selection.state(of: 3) == .off)
        #expect(selection.removing == [1, 3])
        #expect(selection.adding.isEmpty)
    }

    @Test func emptySelectionIgnoresToggles() {
        var selection = AssignmentSelection.empty
        selection.toggle(1, parents: parents)
        #expect(!selection.hasChanges)
        #expect(selection.state(of: 1) == .off)
    }
}
