// Filter of the tags and groups tabs (Python: TagFilteredTreeView and
// GroupFilteredTreeView): identifier and description as SQL LIKE patterns,
// max. records, entries without pictures, and for groups the tags they must all have and a person
// shown in their pictures. Runs as a
// database query, like Python; the outline then shows the matches with
// their ancestors.

import Observation
import PicDBCore

/// Criteria of a tag or group filter.
public struct EntryQuery: Equatable, Sendable {
    public var identifier = "%"
    public var description = "%"
    /// Maximum number of matches; nil means all.
    public var limit: Int?
    /// Only entries no picture is assigned to.
    public var withoutPictures = false
    /// Groups only: tags a group must all have.
    public var tagIDs: Set<Int> = []
    /// Groups only: name (or part of it) of a person identified in the
    /// group's pictures; empty means any group.
    public var person = ""

    public init(identifier: String = "%", description: String = "%", limit: Int? = nil,
                withoutPictures: Bool = false, tagIDs: Set<Int> = [], person: String = "") {
        self.identifier = identifier
        self.description = description
        self.limit = limit
        self.withoutPictures = withoutPictures
        self.tagIDs = tagIDs
        self.person = person
    }

    /// Empty patterns mean "any", as in the picture filter.
    var normalized: EntryQuery {
        var query = self
        if query.identifier.isEmpty { query.identifier = "%" }
        if query.description.isEmpty { query.description = "%" }
        query.person = query.person.trimmed
        return query
    }

    /// Whether the query restricts anything at all.
    public var isActive: Bool { normalized != EntryQuery() }
}

@MainActor @Observable
public final class EntryFilter<Entry: HierarchyEntry> {
    /// The criteria being edited.
    public var query = EntryQuery()
    /// Ids of the entries matching the applied query; nil while no filter
    /// is applied.
    public private(set) var matches: Set<Int>?
    @ObservationIgnored private let find: (EntryQuery) async throws -> [Entry]

    public init(find: @escaping (EntryQuery) async throws -> [Entry]) {
        self.find = find
    }

    /// Run the query (or clear the filter if it restricts nothing).
    public func apply(app: AppModel) async {
        let query = query.normalized
        guard query.isActive else {
            matches = nil
            return
        }
        await app.perform {
            matches = Set(try await find(query).map(\.id))
        }
    }

    /// Default criteria, no filter.
    public func reset() {
        query = EntryQuery()
        matches = nil
    }

    /// `tree` reduced to the matches and their ancestors, or `tree` itself
    /// while no filter is applied.
    public func filtered(_ tree: [TreeNode<Entry>]) -> [TreeNode<Entry>] {
        guard let matches else { return tree }
        return TreeNode.filter(tree, keeping: matches)
    }
}
