// Tags: persistence.py "tag related" plus tagservices.py.

import PostgresNIO

extension Repository {
    private static let tagColumns = "id, identifier, description, parent"

    // MARK: Reads

    public func allTags() async throws -> [Tag] {
        try await read { db in
            try await db.query("SELECT \(unescaped: Self.tagColumns) FROM tags ORDER BY id",
                               logger: logger).tags()
        }
    }

    public func tag(id: Int) async throws -> Tag? {
        try await read { db in
            try await db.query("SELECT \(unescaped: Self.tagColumns) FROM tags WHERE id = \(id)",
                               logger: logger).tags().first
        }
    }

    /// First tag with exactly this identifier. Identifiers are only unique
    /// among siblings; prefer ids when passing tags around.
    public func tag(named identifier: String) async throws -> Tag? {
        try await read { db in
            try await db.query("""
                SELECT \(unescaped: Self.tagColumns) FROM tags
                WHERE identifier = \(identifier) ORDER BY id LIMIT 1
                """, logger: logger).tags().first
        }
    }

    /// Tags whose identifier and description match the LIKE patterns, at
    /// most `limit` (nil: all), ordered by id. `withoutPictures` keeps only
    /// tags no picture has; as assignments include the ancestors, no tag
    /// below them has one either.
    public func tags(matching identifier: String, description: String = "%",
                     withoutPictures: Bool = false, limit: Int? = nil) async throws -> [Tag] {
        try await read { db in
            try await db.query("""
                SELECT \(unescaped: Self.tagColumns) FROM tags t
                WHERE t.identifier LIKE \(identifier)
                  AND COALESCE(t.description, '') LIKE \(description)
                  AND (NOT \(withoutPictures)
                       OR NOT EXISTS (SELECT 1 FROM picture2tag pt WHERE pt.tag = t.id))
                ORDER BY t.id LIMIT \(limit)
                """, logger: logger).tags()
        }
    }

    // MARK: Writes

    public func addTag(_ draft: NewTag) async throws -> Tag {
        try await transaction(duplicate: draft.identifier) { db in
            let id = try await db.query("""
                INSERT INTO tags (identifier, description, parent)
                VALUES (\(draft.identifier), \(draft.description), \(draft.parentID))
                RETURNING id
                """, logger: logger).collect(Int.self)[0]
            return Tag(id: id, identifier: draft.identifier, description: draft.description,
                       parentID: draft.parentID)
        }
    }

    /// Save identifier, description and parent. A changed parent moves the
    /// tag's picture and group assignments to the new ancestor chain.
    ///
    /// - Throws: `.hierarchy` when moving below itself or a descendant,
    ///   `.duplicate` when a sibling has the same identifier.
    public func updateTag(_ tag: Tag) async throws {
        try await transaction(duplicate: tag.identifier) { db in
            let parents = try await parentMap(.tags, on: db)
            for assignment in [Assignment.pictureTags, .groupTags] {
                try await applyReparent(assignment, moving: tag.id, below: tag.parentID,
                                        parents: parents, on: db)
            }
            try await db.query("""
                UPDATE tags SET identifier = \(tag.identifier), description = \(tag.description),
                  parent = \(tag.parentID)
                WHERE id = \(tag.id)
                """, logger: logger)
        }
    }

    /// Delete the tag and its picture and group assignments.
    ///
    /// - Throws: `.hasChildren` if other tags are below it. (Python lets the
    ///   database refuse that with a foreign key error.)
    public func deleteTag(_ tag: Tag) async throws {
        try await transaction { db in
            let children = try await db.query(
                "SELECT count(*) FROM tags WHERE parent = \(tag.id)",
                logger: logger).collect(Int.self)[0]
            guard children == 0 else {
                throw PicDBError.hasChildren(
                    "Tag \"\(tag.identifier)\" has child tags. Delete or unlink them first.")
            }
            // picture2tag and group2tag rows go with it (ON DELETE CASCADE).
            try await db.query("DELETE FROM tags WHERE id = \(tag.id)", logger: logger)
        }
    }
}
