// Trees for SwiftUI outlines, built from the flat tag and group lists.

import PicDBCore

/// A tag or group: an entry of a hierarchy.
public protocol HierarchyEntry: Identifiable, Hashable, Sendable where ID == Int {
    var identifier: String { get }
    var description: String? { get }
    var parentID: Int? { get }
}

extension Tag: HierarchyEntry {}
extension PictureGroup: HierarchyEntry {}
/// Persons are a flat list in the same outline view.
extension Person: HierarchyEntry {
    public var parentID: Int? { nil }
}

/// A node of an outline. `children` is nil for leaves, as `List(children:)`
/// and `OutlineGroup` expect.
public struct TreeNode<Entry: HierarchyEntry>: Identifiable, Hashable, Sendable {
    public let entry: Entry
    public var children: [TreeNode]?

    public var id: Int { entry.id }

    public init(entry: Entry, children: [TreeNode]? = nil) {
        self.entry = entry
        self.children = children
    }

    /// Roots with their subtrees, siblings sorted by identifier (Finder-like:
    /// case-insensitive, numbers by value). Entries whose parent is missing
    /// from `entries` become roots, so nothing gets lost.
    public static func forest(_ entries: [Entry]) -> [TreeNode] {
        let ids = Set(entries.map(\.id))
        var childrenByParent: [Int: [Entry]] = [:]
        var roots: [Entry] = []
        for entry in entries {
            if let parent = entry.parentID, ids.contains(parent), parent != entry.id {
                childrenByParent[parent, default: []].append(entry)
            } else {
                roots.append(entry)
            }
        }
        var visited = Set<Int>()
        func build(_ entry: Entry) -> TreeNode {
            visited.insert(entry.id)
            let children = sorted(childrenByParent[entry.id] ?? [])
                .filter { !visited.contains($0.id) }  // cycle guard
                .map(build)
            return TreeNode(entry: entry, children: children.isEmpty ? nil : children)
        }
        var forest = sorted(roots).map(build)
        // Entries only reachable through a cycle have no root; show them anyway.
        for entry in sorted(entries) where !visited.contains(entry.id) {
            forest.append(build(entry))
        }
        return forest
    }

    static func sorted(_ entries: [Entry]) -> [Entry] {
        entries.sorted {
            let order = $0.identifier.localizedStandardCompare($1.identifier)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    /// The forest reduced to nodes matching `query` (case-insensitive
    /// substring of the identifier) and their ancestors. Empty query keeps all.
    public static func filter(_ forest: [TreeNode], matching query: String) -> [TreeNode] {
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return forest }
        return filter(forest) { $0.identifier.localizedCaseInsensitiveContains(needle) }
    }

    /// The forest reduced to the entries in `ids` and their ancestors.
    /// Unlike `filter(_:where:)`, children of a kept entry stay only if they
    /// are in `ids` themselves (or lead to one).
    public static func filter(_ forest: [TreeNode], keeping ids: Set<Int>) -> [TreeNode] {
        func prune(_ node: TreeNode) -> TreeNode? {
            let children = (node.children ?? []).compactMap(prune)
            guard ids.contains(node.id) || !children.isEmpty else { return nil }
            return TreeNode(entry: node.entry, children: children.isEmpty ? nil : children)
        }
        return forest.compactMap(prune)
    }

    /// Ids of all nodes in the forest that have children (can be unfolded).
    public static func branchIDs(_ forest: [TreeNode]) -> Set<Int> {
        var ids = Set<Int>()
        func walk(_ nodes: [TreeNode]) {
            for node in nodes {
                guard let children = node.children else { continue }
                ids.insert(node.id)
                walk(children)
            }
        }
        walk(forest)
        return ids
    }

    /// Ids of the ancestors of `id` in the forest, root first; nil if the
    /// forest does not contain `id`.
    public static func ancestorIDs(of id: Int, in forest: [TreeNode]) -> [Int]? {
        for node in forest {
            if node.id == id { return [] }
            if let path = ancestorIDs(of: id, in: node.children ?? []) {
                return [node.id] + path
            }
        }
        return nil
    }

    /// The forest reduced to entries satisfying `include`, their subtrees
    /// and their ancestors.
    public static func filter(_ forest: [TreeNode], where include: (Entry) -> Bool)
        -> [TreeNode] {
        func prune(_ node: TreeNode) -> TreeNode? {
            if include(node.entry) { return node }
            let children = (node.children ?? []).compactMap(prune)
            return children.isEmpty ? nil : TreeNode(entry: node.entry, children: children)
        }
        return forest.compactMap(prune)
    }
}

/// "root / parent / entry" path of an entry, for labels and tooltips.
public func hierarchyPath<Entry: HierarchyEntry>(of entry: Entry, in entries: [Int: Entry])
    -> String {
    var names = [entry.identifier]
    var seen: Set<Int> = [entry.id]
    var current = entry.parentID
    while let id = current, let parent = entries[id], seen.insert(id).inserted {
        names.append(parent.identifier)
        current = parent.parentID
    }
    return names.reversed().joined(separator: " / ")
}
