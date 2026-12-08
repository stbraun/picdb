// Pure hierarchy rules, ported from Persistence._has_ancestor,
// _hierarchy_keys_to_remove, _ancestor_chain and _reparent_assignments
// in picdb/persistence.py. They work on a parent map read from the database
// and never touch it themselves, so they are tested without a database.
//
// The rule behind all of them: assigning an entry (tag or group) implies its
// whole ancestor chain. Removing one removes its assigned descendants and any
// ancestors no other assignment still needs.

public enum Hierarchy {
    /// Child id -> parent id. Roots are absent from the map.
    public typealias ParentMap = [Int: Int]

    /// Whether `key` has `ancestor` as a strict ancestor. Cycle-safe.
    public static func hasAncestor(_ key: Int, _ ancestor: Int, in parents: ParentMap) -> Bool {
        var seen: Set<Int> = [key]
        var current = key
        while let parent = parents[current] {
            if parent == ancestor { return true }
            guard seen.insert(parent).inserted else { return false }
            current = parent
        }
        return false
    }

    /// `key` followed by its ancestors, nearest first. Empty for nil. Cycle-safe.
    public static func ancestorChain(_ key: Int?, in parents: ParentMap) -> [Int] {
        var chain: [Int] = []
        var current = key
        while let key = current, !chain.contains(key) {
            chain.append(key)
            current = parents[key]
        }
        return chain
    }

    /// `keys` together with all their ancestors.
    public static func closure<S: Sequence>(of keys: S, in parents: ParentMap) -> Set<Int>
        where S.Element == Int {
        var result = Set<Int>()
        for key in keys { result.formUnion(ancestorChain(key, in: parents)) }
        return result
    }

    /// `keys` together with all their descendants.
    public static func subtree<S: Sequence>(of keys: S, in parents: ParentMap) -> Set<Int>
        where S.Element == Int {
        var children: [Int: [Int]] = [:]
        for (child, parent) in parents { children[parent, default: []].append(child) }
        var result = Set<Int>()
        var stack = Array(keys)
        while let current = stack.popLast() {
            guard result.insert(current).inserted else { continue }
            stack.append(contentsOf: children[current] ?? [])
        }
        return result
    }

    /// Entries that had pictures (`before`) and have none now (`after`;
    /// counts include the pictures of descendants, as assignments include
    /// ancestors), and can be deleted: their children are all such entries,
    /// too. Children come before their parents, the order to delete them in.
    public static func emptied(before: [Int: Int], after: [Int: Int],
                               parents: ParentMap) -> [Int] {
        var children: [Int: [Int]] = [:]
        for (child, parent) in parents { children[parent, default: []].append(child) }
        let candidates = Set(before.filter { $0.value > 0 && (after[$0.key] ?? 0) == 0 }.keys)
        var deletable: [Int: Bool] = [:]
        func check(_ key: Int) -> Bool {
            if let known = deletable[key] { return known }
            deletable[key] = false  // cycle guard
            let result = candidates.contains(key) && (children[key] ?? []).allSatisfy(check)
            deletable[key] = result
            return result
        }
        var order: [Int] = []
        func visit(_ key: Int) {
            guard check(key), !order.contains(key) else { return }
            for child in (children[key] ?? []).sorted() { visit(child) }
            order.append(key)
        }
        for key in candidates.sorted() { visit(key) }
        return order
    }

    /// An owner's assignments after adding entries (with their ancestors) and
    /// removing entries (with their descendants). Everything else stays,
    /// including ancestors that are still assigned. This is mass assignment
    /// in the picture editor (change_groups_for_picture in Python).
    public static func changed(_ current: Set<Int>, adding: Set<Int>, removing: Set<Int>,
                               in parents: ParentMap) -> Set<Int> {
        let kept = current.subtracting(subtree(of: removing, in: parents))
        return closure(of: kept.union(adding), in: parents)
    }

    /// Assignments to delete when `key` is unassigned from an owner that
    /// currently has `assigned`: the assigned part of `key`'s subtree, plus
    /// ancestors of `key` that no remaining assignment still requires.
    public static func keysToRemove(unassigning key: Int, in parents: ParentMap,
                                    assigned: Set<Int>) -> Set<Int> {
        var removed = subtree(of: [key], in: parents)
        let remaining = assigned.subtracting(removed)
        var current = key
        var seen: Set<Int> = [key]
        while let parent = parents[current] {
            if remaining.contains(where: { hasAncestor($0, parent, in: parents) }) { break }
            removed.insert(parent)
            guard seen.insert(parent).inserted else { break }
            current = parent
        }
        return removed.intersection(assigned)
    }

    /// Changes to an assignment table when entry `key` moves below `newParent`.
    public struct ReparentPlan: Equatable, Sendable {
        public struct Pair: Hashable, Sendable {
            public let owner: Int
            public let member: Int
        }
        public var toAdd: [Pair] = []
        public var toRemove: [Pair] = []
        /// Owners that had `key` assigned.
        public var affectedOwners: Set<Int> = []
        /// Old and new ancestors of `key`, whose member lists changed.
        public var affectedAncestors: Set<Int> = []

        public var isEmpty: Bool { toAdd.isEmpty && toRemove.isEmpty }
    }

    /// Assignments imply the complete ancestor chain, so every owner of `key`
    /// gains the new ancestors, and loses old ones unless another of its
    /// assignments still requires them (same rule as `keysToRemove`).
    ///
    /// - Parameter assigned: member sets of every owner that has `key` assigned.
    /// - Throws: `PicDBError.hierarchy` if `newParent` is `key` or below it.
    public static func reparentPlan(moving key: Int, below newParent: Int?, in parents: ParentMap,
                                    assigned: [Int: Set<Int>]) throws -> ReparentPlan {
        let oldParent = parents[key]
        if oldParent == newParent { return ReparentPlan() }
        if let newParent, newParent == key || hasAncestor(newParent, key, in: parents) {
            throw PicDBError.hierarchy(
                "Cannot move an entry below itself or one of its descendants.")
        }
        let oldAncestors = ancestorChain(oldParent, in: parents)
        var moved = parents
        moved[key] = newParent
        let newAncestors = ancestorChain(newParent, in: moved)

        var plan = ReparentPlan(affectedOwners: Set(assigned.keys),
                                affectedAncestors: Set(oldAncestors).union(newAncestors))
        // Sorted for deterministic plans (and SQL) independent of hashing.
        for owner in assigned.keys.sorted() {
            var members = assigned[owner]!
            for ancestor in newAncestors where !members.contains(ancestor) {
                plan.toAdd.append(.init(owner: owner, member: ancestor))
                members.insert(ancestor)
            }
            for ancestor in oldAncestors {
                if newAncestors.contains(ancestor) { break }  // shared: still required
                guard members.contains(ancestor) else { continue }
                if members.contains(where: { $0 != ancestor && hasAncestor($0, ancestor, in: moved) }) {
                    break  // still required, and so are its ancestors
                }
                plan.toRemove.append(.init(owner: owner, member: ancestor))
                members.remove(ancestor)
            }
        }
        return plan
    }
}
