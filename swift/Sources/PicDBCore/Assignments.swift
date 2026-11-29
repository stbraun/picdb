// Assignment tables (picture2tag, group2tag, picture2group) with the
// hierarchy rules from Hierarchy.swift. One implementation serves all three,
// where persistence.py repeats the logic per table.

import PostgresNIO

/// A hierarchical table: entries have a `parent` in the same table.
enum HierarchyTable: String, Sendable {
    case tags, groups
}

/// A join table assigning hierarchical members (tags or groups) to owners.
enum Assignment: Sendable {
    case pictureTags    // picture2tag: picture -> tag
    case groupTags      // group2tag: group -> tag
    case pictureGroups  // picture2group: picture -> group

    var table: String {
        switch self {
        case .pictureTags: "picture2tag"
        case .groupTags: "group2tag"
        case .pictureGroups: "picture2group"
        }
    }

    var ownerColumn: String {
        switch self {
        case .pictureTags, .pictureGroups: "picture"
        case .groupTags: "\"group\""
        }
    }

    var memberColumn: String {
        switch self {
        case .pictureTags, .groupTags: "tag"
        case .pictureGroups: "\"group\""
        }
    }

    var memberTable: HierarchyTable {
        switch self {
        case .pictureTags, .groupTags: .tags
        case .pictureGroups: .groups
        }
    }
}

extension Repository {
    // MARK: Building blocks (run on a given connection)

    func parentMap(_ table: HierarchyTable, on db: PostgresConnection) async throws
        -> Hierarchy.ParentMap {
        var parents: Hierarchy.ParentMap = [:]
        let rows = try await db.query(
            "SELECT id, parent FROM \(unescaped: table.rawValue) WHERE parent IS NOT NULL",
            logger: logger)
        for try await (id, parent) in rows.decode((Int, Int).self) { parents[id] = parent }
        return parents
    }

    func exists(_ table: Table, id: Int, on db: PostgresConnection) async throws -> Bool {
        try await db.query(
            "SELECT count(*) FROM \(unescaped: table.rawValue) WHERE id = \(id)",
            logger: logger).collect(Int.self).first == 1
    }

    func members(_ assignment: Assignment, owner: Int, on db: PostgresConnection) async throws
        -> Set<Int> {
        Set(try await db.query("""
            SELECT \(unescaped: assignment.memberColumn) FROM \(unescaped: assignment.table)
            WHERE \(unescaped: assignment.ownerColumn) = \(owner)
            """, logger: logger).collect(Int.self))
    }

    func insert(_ assignment: Assignment, _ pairs: [Hierarchy.ReparentPlan.Pair],
                on db: PostgresConnection) async throws {
        guard !pairs.isEmpty else { return }
        try await db.query("""
            INSERT INTO \(unescaped: assignment.table)
              (\(unescaped: assignment.ownerColumn), \(unescaped: assignment.memberColumn))
            SELECT * FROM unnest(\(pairs.map(\.owner))::int[], \(pairs.map(\.member))::int[])
            ON CONFLICT DO NOTHING
            """, logger: logger)
    }

    func delete(_ assignment: Assignment, _ pairs: [Hierarchy.ReparentPlan.Pair],
                on db: PostgresConnection) async throws {
        guard !pairs.isEmpty else { return }
        try await db.query("""
            DELETE FROM \(unescaped: assignment.table)
            WHERE (\(unescaped: assignment.ownerColumn), \(unescaped: assignment.memberColumn)) IN
              (SELECT * FROM unnest(\(pairs.map(\.owner))::int[], \(pairs.map(\.member))::int[]))
            """, logger: logger)
    }

    private func pairs(owner: Int, _ members: some Sequence<Int>) -> [Hierarchy.ReparentPlan.Pair] {
        members.sorted().map { .init(owner: owner, member: $0) }
    }

    // MARK: Operations

    /// Assign `member` and its ancestor chain to `owner`.
    func assign(_ assignment: Assignment, member: Int, to owner: Int) async throws {
        try await transaction { db in
            let parents = try await parentMap(assignment.memberTable, on: db)
            guard try await exists(Table(assignment.memberTable), id: member, on: db) else {
                throw PicDBError.unknownEntity("Unknown \(assignment.memberTable) entry \(member).")
            }
            let chain = Hierarchy.ancestorChain(member, in: parents)
            try await insert(assignment, pairs(owner: owner, chain), on: db)
        }
    }

    /// Unassign `member` from `owner`, with its assigned descendants and the
    /// ancestors no remaining assignment requires.
    func unassign(_ assignment: Assignment, member: Int, from owner: Int) async throws {
        try await transaction { db in
            let assigned = try await members(assignment, owner: owner, on: db)
            let parents = try await parentMap(assignment.memberTable, on: db)
            let keys = Hierarchy.keysToRemove(unassigning: member, in: parents, assigned: assigned)
            try await delete(assignment, pairs(owner: owner, keys), on: db)
        }
    }

    /// Make `owner`'s assignments exactly `selected` plus their ancestors.
    /// Returns the resulting member ids.
    ///
    /// Python's save_picture/save_group diff the old and new lists and then
    /// apply the removal rule per removed tag. That also drops a selected
    /// parent when only its child is deselected. Syncing to the closure
    /// keeps everything that is still selected.
    @discardableResult
    func sync(_ assignment: Assignment, owner: Int, to selected: some Sequence<Int> & Sendable)
        async throws -> Set<Int> {
        try await transaction { db in
            let parents = try await parentMap(assignment.memberTable, on: db)
            let wanted = Hierarchy.closure(of: selected, in: parents)
            let current = try await members(assignment, owner: owner, on: db)
            try await delete(assignment, pairs(owner: owner, current.subtracting(wanted)), on: db)
            try await insert(assignment, pairs(owner: owner, wanted.subtracting(current)), on: db)
            return wanted
        }
    }

    /// For each owner: add `adding` (with ancestors), remove `removing` (with
    /// descendants), keep the rest. One transaction for all owners.
    func change(_ assignment: Assignment, owners: [Int], adding: Set<Int>, removing: Set<Int>)
        async throws {
        guard !owners.isEmpty, !(adding.isEmpty && removing.isEmpty) else { return }
        try await transaction { db in
            let parents = try await parentMap(assignment.memberTable, on: db)
            for owner in owners {
                let current = try await members(assignment, owner: owner, on: db)
                let wanted = Hierarchy.changed(current, adding: adding, removing: removing,
                                               in: parents)
                try await delete(assignment, pairs(owner: owner, current.subtracting(wanted)), on: db)
                try await insert(assignment, pairs(owner: owner, wanted.subtracting(current)), on: db)
            }
        }
    }

    /// Owners that have `member` assigned, with all their members.
    func ownersWithMembers(_ assignment: Assignment, member: Int, on db: PostgresConnection)
        async throws -> [Int: Set<Int>] {
        let owner = assignment.ownerColumn
        let column = assignment.memberColumn
        let table = assignment.table
        let rows = try await db.query("""
            SELECT \(unescaped: owner), \(unescaped: column) FROM \(unescaped: table)
            WHERE \(unescaped: owner) IN
              (SELECT \(unescaped: owner) FROM \(unescaped: table)
               WHERE \(unescaped: column) = \(member))
            """, logger: logger)
        var result: [Int: Set<Int>] = [:]
        for try await (ownerID, memberID) in rows.decode((Int, Int).self) {
            result[ownerID, default: []].insert(memberID)
        }
        return result
    }

    /// Keep `assignment` consistent when `key` moves below `newParent`.
    /// Must run in the transaction that changes the parent.
    func applyReparent(_ assignment: Assignment, moving key: Int, below newParent: Int?,
                       parents: Hierarchy.ParentMap, on db: PostgresConnection) async throws {
        let assigned = try await ownersWithMembers(assignment, member: key, on: db)
        let plan = try Hierarchy.reparentPlan(moving: key, below: newParent, in: parents,
                                              assigned: assigned)
        try await insert(assignment, plan.toAdd, on: db)
        try await delete(assignment, plan.toRemove, on: db)
    }
}

extension Repository.Table {
    init(_ table: HierarchyTable) {
        switch table {
        case .tags: self = .tags
        case .groups: self = .groups
        }
    }
}
