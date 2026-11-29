// Checkbox state of a tag or group outline in an editor, for one owner or
// many (mass assignment). Python: the Selector's right tree plus the
// common-tags logic of PictureMetadataEditor.

import PicDBCore

public enum CheckState: Sendable, Equatable {
    case on, mixed, off
}

/// Tracks which entries the user added or removed, relative to what the
/// owners had when the editor was loaded.
///
/// - Checking an entry checks its ancestors too (assignments imply them).
/// - Unchecking an entry unchecks its subtree; ancestors stay as they are.
/// - With several owners, an entry some of them have is `.mixed`; clicking
///   it assigns it to all.
///
/// The result matches `Hierarchy.changed` in the repository, so the
/// outline shows what saving will produce.
public struct AssignmentSelection: Equatable, Sendable {
    public let ownerCount: Int
    /// Number of owners that had each entry when loaded.
    public let counts: [Int: Int]
    public private(set) var adding: Set<Int> = []
    public private(set) var removing: Set<Int> = []

    public init(memberSets: [Set<Int>]) {
        ownerCount = memberSets.count
        var counts: [Int: Int] = [:]
        for members in memberSets {
            for member in members { counts[member, default: 0] += 1 }
        }
        self.counts = counts
    }

    public static let empty = AssignmentSelection(memberSets: [])

    public var hasChanges: Bool { !adding.isEmpty || !removing.isEmpty }

    public func state(of id: Int) -> CheckState {
        if adding.contains(id) { return .on }
        if removing.contains(id) { return .off }
        let count = counts[id] ?? 0
        if count == 0 { return .off }
        return count == ownerCount ? .on : .mixed
    }

    /// Entries that will be assigned to every owner after saving.
    public var checked: Set<Int> {
        Set(counts.keys.filter { state(of: $0) == .on }).union(adding)
    }

    public mutating func toggle(_ id: Int, parents: Hierarchy.ParentMap) {
        guard ownerCount > 0 else { return }
        if state(of: id) == .on {
            for key in Hierarchy.subtree(of: [id], in: parents) {
                adding.remove(key)
                if (counts[key] ?? 0) > 0 { removing.insert(key) }
            }
        } else {
            for key in Hierarchy.ancestorChain(id, in: parents) {
                removing.remove(key)
                if (counts[key] ?? 0) < ownerCount { adding.insert(key) }
            }
        }
    }
}
