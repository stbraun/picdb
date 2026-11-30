// Folding state of the tag and group outlines (`HierarchyOutline`) and the
// Expand All / Collapse All button. The state is kept in sets of ids, so
// the views can unfold or fold whole trees, show search matches and the
// selection, and keep it when the tree is reloaded after an edit. Writes go
// through `Binding<OutlineFolding>.set(_:open:reduced:)` and
// `.resetReduced()`, which skip writes that change nothing and apply the
// others on the next main-loop turn, never inside the outline's callbacks.

import SwiftUI

/// Which entries of an outline are unfolded.
struct OutlineFolding: Equatable {
    /// Unfolded entries of the full tree, which starts folded.
    var unfolded: Set<Int> = []
    /// Folded entries of a reduced tree, which starts unfolded.
    var folded: Set<Int> = []

    func isOpen(_ id: Int, reduced: Bool) -> Bool {
        reduced ? !folded.contains(id) : unfolded.contains(id)
    }

    /// Whether any of `branches` is unfolded.
    func anyOpen(_ branches: Set<Int>, reduced: Bool) -> Bool {
        reduced ? !branches.isSubset(of: folded) : !branches.isDisjoint(with: unfolded)
    }

    /// The state after unfolding (`open`) or folding `ids`.
    func setting(_ ids: Set<Int>, open: Bool, reduced: Bool) -> OutlineFolding {
        var copy = self
        switch (reduced, open) {
        case (false, true): copy.unfolded.formUnion(ids)
        case (false, false): copy.unfolded.subtract(ids)
        case (true, true): copy.folded.subtract(ids)
        case (true, false): copy.folded.formUnion(ids)
        }
        return copy
    }
}

extension Binding where Value == OutlineFolding {
    /// Unfold or fold `ids` on the next main-loop turn, if that changes
    /// anything. The change is applied to the state of that turn, not
    /// computed now: one click can report several entries (unfolding an
    /// entry also reopens its unfolded children), and precomputed states
    /// would overwrite each other, so the clicked entry closed again.
    @MainActor func set(_ ids: Set<Int>, open: Bool, reduced: Bool) {
        let binding = self
        Task { @MainActor in
            let new = binding.wrappedValue.setting(ids, open: open, reduced: reduced)
            if new != binding.wrappedValue { binding.wrappedValue = new }
        }
    }

    /// Forget what was folded in a reduced tree, e.g. for a new search.
    @MainActor func resetReduced() {
        guard !wrappedValue.folded.isEmpty else { return }
        let binding = self
        Task { @MainActor in binding.wrappedValue.folded = [] }
    }
}

/// One button for an outline header: Collapse All while any entry of the
/// shown tree is unfolded, otherwise Expand All.
struct FoldButton<Entry: HierarchyEntry>: View {
    /// The tree as shown.
    let tree: [TreeNode<Entry>]
    @Binding var folding: OutlineFolding
    let reduced: Bool

    var body: some View {
        let branches = TreeNode.branchIDs(tree)
        let collapses = folding.anyOpen(branches, reduced: reduced)
        Button(collapses ? "Collapse All" : "Expand All",
               systemImage: collapses ? "rectangle.compress.vertical"
                                      : "rectangle.expand.vertical") {
            $folding.set(branches, open: !collapses, reduced: reduced)
        }
        .help(collapses ? "Fold all entries"
                        : "Unfold all entries (⌥-click a triangle to unfold one subtree)")
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .controlSize(.small)
        .disabled(branches.isEmpty)
    }
}
