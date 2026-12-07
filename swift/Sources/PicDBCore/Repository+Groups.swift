// Groups: persistence.py "group related" plus groupservices.py.

import PostgresNIO

extension Repository {
    private static let groupColumns = "id, identifier, description, parent"

    // MARK: Reads

    public func allGroups() async throws -> [PictureGroup] {
        try await read { db in
            try await db.query("SELECT \(unescaped: Self.groupColumns) FROM groups ORDER BY id",
                               logger: logger).groups()
        }
    }

    public func group(id: Int) async throws -> PictureGroup? {
        try await read { db in
            try await db.query(
                "SELECT \(unescaped: Self.groupColumns) FROM groups WHERE id = \(id)",
                logger: logger).groups().first
        }
    }

    /// Groups with exactly this identifier (one per parent at most).
    public func groups(named identifier: String) async throws -> [PictureGroup] {
        try await read { db in
            try await db.query("""
                SELECT \(unescaped: Self.groupColumns) FROM groups
                WHERE identifier = \(identifier) ORDER BY id
                """, logger: logger).groups()
        }
    }

    /// Groups matching the LIKE patterns that have *all* `tagIDs` assigned.
    /// With `personIDs`, only groups with a picture in which one of these
    /// persons was identified (directly or in a subgroup). `withoutPictures`
    /// keeps only groups without pictures (then their subgroups have none
    /// either, as assignments include the ancestors).
    /// A nil limit means no limit. (Python's version has no ORDER BY, so a
    /// limited result was arbitrary; this one orders by id.)
    public func groups(matching identifier: String, description: String = "%",
                       allTags tagIDs: [Int] = [], anyPerson personIDs: [Int]? = nil,
                       withoutPictures: Bool = false, limit: Int? = nil)
        async throws -> [PictureGroup] {
        // A query of its own, so that the others do not need the person tables.
        var groupIDs: [Int] = []
        if let personIDs { groupIDs = try await self.groupIDs(withPersons: personIDs) }
        let anyGroup = personIDs == nil
        return try await read { db in
            try await db.query("""
                SELECT \(unescaped: Self.groupColumns) FROM groups g
                WHERE g.identifier LIKE \(identifier)
                  AND COALESCE(g.description, '') LIKE \(description)
                  AND NOT EXISTS (
                    SELECT 1 FROM unnest(\(tagIDs)::int[]) AS wanted(tag)
                    WHERE NOT EXISTS (SELECT 1 FROM group2tag gt
                                      WHERE gt."group" = g.id AND gt.tag = wanted.tag))
                  AND (\(anyGroup) OR g.id = ANY(\(groupIDs)))
                  AND (NOT \(withoutPictures)
                       OR NOT EXISTS (SELECT 1 FROM picture2group pg WHERE pg."group" = g.id))
                ORDER BY g.id LIMIT \(limit)
                """, logger: logger).groups()
        }
    }

    /// Groups that have the tag assigned directly or as an implied ancestor.
    public func groups(withTag tagID: Int) async throws -> [PictureGroup] {
        try await read { db in
            try await db.query("""
                SELECT \(unescaped: Self.groupColumns) FROM groups
                WHERE id IN (SELECT "group" FROM group2tag WHERE tag = \(tagID)) ORDER BY id
                """, logger: logger).groups()
        }
    }

    public func groups(forPicture pictureID: Int) async throws -> [PictureGroup] {
        try await read { db in
            try await db.query("""
                SELECT \(unescaped: Self.groupColumns) FROM groups
                WHERE id IN (SELECT "group" FROM picture2group WHERE picture = \(pictureID))
                ORDER BY id
                """, logger: logger).groups()
        }
    }

    public func tags(forGroup groupID: Int) async throws -> [Tag] {
        try await read { db in
            try await db.query("""
                SELECT id, identifier, description, parent FROM tags
                WHERE id IN (SELECT tag FROM group2tag WHERE "group" = \(groupID)) ORDER BY id
                """, logger: logger).tags()
        }
    }

    public func pictures(inGroup groupID: Int) async throws -> [PictureRecord] {
        let pictures = try await read { db in
            try await db.query("""
                SELECT id, identifier, path, description, hash FROM pictures
                WHERE id IN (SELECT picture FROM picture2group WHERE "group" = \(groupID))
                """, logger: logger).pictures()
        }
        return try await withTags(pictures).sortedByPath()
    }

    // MARK: Writes

    public func addGroup(_ draft: NewGroup) async throws -> PictureGroup {
        try await transaction(duplicate: draft.identifier) { db in
            let id = try await db.query("""
                INSERT INTO groups (identifier, description, parent)
                VALUES (\(draft.identifier), \(draft.description), \(draft.parentID))
                RETURNING id
                """, logger: logger).collect(Int.self)[0]
            return PictureGroup(id: id, identifier: draft.identifier,
                                description: draft.description, parentID: draft.parentID)
        }
    }

    /// Save identifier, description and parent. A changed parent moves the
    /// group's picture assignments to the new ancestor chain.
    ///
    /// - Throws: `.hierarchy` when moving below itself or a descendant,
    ///   `.duplicate` when a sibling has the same identifier.
    public func updateGroup(_ group: PictureGroup) async throws {
        try await transaction(duplicate: group.identifier) { db in
            let parents = try await parentMap(.groups, on: db)
            try await applyReparent(.pictureGroups, moving: group.id, below: group.parentID,
                                    parents: parents, on: db)
            try await db.query("""
                UPDATE groups SET identifier = \(group.identifier),
                  description = \(group.description), parent = \(group.parentID)
                WHERE id = \(group.id)
                """, logger: logger)
        }
    }

    /// Delete the group with its picture and tag assignments.
    ///
    /// - Throws: `.hasChildren` if other groups are below it.
    public func deleteGroup(_ group: PictureGroup) async throws {
        try await transaction { db in
            let children = try await db.query(
                "SELECT count(*) FROM groups WHERE parent = \(group.id)",
                logger: logger).collect(Int.self)[0]
            guard children == 0 else {
                throw PicDBError.hasChildren(
                    "Group \"\(group.identifier)\" has child groups. Delete or unlink them first.")
            }
            try await db.query("DELETE FROM groups WHERE id = \(group.id)", logger: logger)
        }
    }

    /// Assign a picture to a group and the group's ancestors.
    public func addPicture(_ pictureID: Int, toGroup groupID: Int) async throws {
        try await assign(.pictureGroups, member: groupID, to: pictureID)
    }

    /// Remove a picture from a group, its subgroups, and ancestors that no
    /// other assignment of the picture requires.
    public func removePicture(_ pictureID: Int, fromGroup groupID: Int) async throws {
        try await unassign(.pictureGroups, member: groupID, from: pictureID)
    }

    /// Assign a tag and its ancestors to a group.
    public func addTag(_ tagID: Int, toGroup groupID: Int) async throws {
        try await assign(.groupTags, member: tagID, to: groupID)
    }

    public func removeTag(_ tagID: Int, fromGroup groupID: Int) async throws {
        try await unassign(.groupTags, member: tagID, from: groupID)
    }

    /// Add tags (with ancestors) to the group and remove tags (with subtags).
    public func changeTags(forGroup groupID: Int, adding: Set<Int>, removing: Set<Int>)
        async throws {
        try await change(.groupTags, owners: [groupID], adding: adding, removing: removing)
    }

    /// Set the group's tags to exactly `tagIDs` plus their ancestors
    /// (save_group's tag handling). Returns the resulting tags.
    @discardableResult
    public func setTags(_ tagIDs: [Int], forGroup groupID: Int) async throws -> [Tag] {
        try await sync(.groupTags, owner: groupID, to: tagIDs)
        return try await tags(forGroup: groupID)
    }

    /// Set the picture's groups to exactly `groupIDs` plus their ancestors
    /// (the picture editor's group handling). Returns the resulting groups.
    @discardableResult
    public func setGroups(_ groupIDs: [Int], forPicture pictureID: Int) async throws
        -> [PictureGroup] {
        try await sync(.pictureGroups, owner: pictureID, to: groupIDs)
        return try await groups(forPicture: pictureID)
    }
}
