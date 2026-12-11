// Pictures: persistence.py "picture related" plus pictureservices.py.

import Foundation
import PostgresNIO

/// Criteria of the picture filter pane (retrieve_filtered_pictures).
public struct PictureFilter: Sendable, Equatable {
    /// LIKE pattern on the path.
    public var path = "%"
    /// LIKE pattern on the description; a missing description counts as "".
    public var description = "%"
    /// Maximum number of pictures; nil means no limit.
    public var limit: Int? = 500
    /// Pictures must be assigned to all of these groups...
    public var groupIDs: [Int] = []
    /// ...and have all of these tags.
    public var tagIDs: [Int] = []
    /// Pictures assigned to one of these groups, or a subgroup, are excluded.
    public var excludedGroupIDs: [Int] = []
    /// Pictures with one of these tags, or a tag below it, are excluded.
    public var excludedTagIDs: [Int] = []
    /// Include pictures, i.e. files that are not videos.
    public var includesPictures = true
    /// Include videos (`MediaFiles.videoExtensions`).
    public var includesVideos = true
    /// Words that must all occur in the recognized text, any case
    /// (table picture_text); empty: no restriction.
    public var textWords = ""

    public init(path: String = "%", description: String = "%", limit: Int? = 500,
                groupIDs: [Int] = [], tagIDs: [Int] = [],
                excludedGroupIDs: [Int] = [], excludedTagIDs: [Int] = [],
                includesPictures: Bool = true, includesVideos: Bool = true,
                textWords: String = "") {
        self.path = path
        self.description = description
        self.limit = limit
        self.groupIDs = groupIDs
        self.tagIDs = tagIDs
        self.excludedGroupIDs = excludedGroupIDs
        self.excludedTagIDs = excludedTagIDs
        self.includesPictures = includesPictures
        self.includesVideos = includesVideos
        self.textWords = textWords
    }
}

extension Repository {
    private static let pictureColumns = "id, identifier, path, description, hash"

    // MARK: Reads

    public func picture(id: Int) async throws -> PictureRecord? {
        try await onePicture(where: "id", equals: id)
    }

    public func picture(path: String) async throws -> PictureRecord? {
        try await onePicture(where: "path", equals: path)
    }

    private func onePicture(where column: StaticString, equals value: some PostgresDynamicTypeEncodable)
        async throws -> PictureRecord? {
        let found = try await read { db in
            try await db.query("""
                SELECT \(unescaped: Self.pictureColumns) FROM pictures
                WHERE \(unescaped: column.description) = \(value)
                """, logger: logger).pictures()
        }
        return try await withTags(found).first
    }

    public func allPictures() async throws -> [PictureRecord] {
        let pictures = try await read { db in
            try await db.query("SELECT \(unescaped: Self.pictureColumns) FROM pictures",
                               logger: logger).pictures()
        }
        return try await withTags(pictures).sortedByPath()
    }

    /// Paths of all registered pictures, for import discovery. Path-only on
    /// purpose: no picture or tag hydration.
    public func allPicturePaths() async throws -> Set<String> {
        try await read { db in
            Set(try await db.query("SELECT path FROM pictures", logger: logger)
                .collect(String.self))
        }
    }

    /// Up to `limit` paths with one of the given extensions (without dot,
    /// case-insensitive), ordered by path.
    public func picturePaths(withExtensions extensions: [String], limit: Int) async throws
        -> [String] {
        let patterns = extensions.map { "%." + $0.lowercased() }
        return try await read { db in
            try await db.query("""
                SELECT path FROM pictures WHERE lower(path) LIKE ANY(\(patterns))
                ORDER BY path LIMIT \(limit)
                """, logger: logger).collect(String.self)
        }
    }

    /// Pictures matching the filter. The database picks the first `limit`
    /// rows in its collation's path order; the result is then sorted by path
    /// in code-point order, as in Python.
    public func pictures(matching filter: PictureFilter) async throws -> [PictureRecord] {
        let query = Self.query(Self.pictureColumns, matching: filter)
        let pictures = try await withTextTable(filter) {
            try await read { db in try await db.query(query, logger: logger).pictures() }
        }
        return try await withTags(pictures).sortedByPath()
    }

    /// Ids and paths of *all* pictures matching the filter, regardless of
    /// its limit.
    public func picturesToScan(matching filter: PictureFilter) async throws
        -> [(id: Int, path: String)] {
        var unlimited = filter
        unlimited.limit = nil
        let query = Self.query("id, path", matching: unlimited)
        return try await withTextTable(filter) {
            try await read { db in
                var result: [(id: Int, path: String)] = []
                let rows = try await db.query(query, logger: logger)
                for try await (id, path) in rows.decode((Int, String).self) {
                    result.append((id, path))
                }
                return result
            }
        }
    }

    /// Explain the missing table when the filter uses the recognized text.
    private func withTextTable<Result: Sendable>(
        _ filter: PictureFilter, _ body: () async throws -> Result
    ) async throws -> Result {
        do {
            return try await body()
        } catch let error as PSQLError where error.sqlState == "42P01" {
            guard !TextRecognition.patterns(forWords: filter.textWords).isEmpty else { throw error }
            throw PicDBError.textSearch(
                "This database lacks the table for the text in pictures. "
                + "Run scripts/migrate_picture_text.sql on it (see README).")
        }
    }

    private static func query(_ columns: String, matching filter: PictureFilter) -> PostgresQuery {
        // Exclusions cover whole subtrees; inclusions require every id (one
        // INTERSECT per id in the Python version).
        let videos = MediaFiles.videoExtensions.sorted().map { "%." + $0 }
        let words = TextRecognition.patterns(forWords: filter.textWords)
        // Without words picture_text is not needed (databases without it).
        let texts = words.isEmpty ? "(SELECT 0 AS picture, '' AS text)" : "picture_text"
        return """
        SELECT \(unescaped: columns) FROM pictures p
        WHERE p.path LIKE \(filter.path)
          AND COALESCE(p.description, '') LIKE \(filter.description)
          AND (CASE WHEN lower(p.path) LIKE ANY(\(videos)) THEN \(filter.includesVideos)
                    ELSE \(filter.includesPictures) END)
          AND NOT EXISTS (
            SELECT 1 FROM picture2group x WHERE x.picture = p.id AND x."group" IN (
              WITH RECURSIVE subtree(id) AS (
                SELECT unnest(\(filter.excludedGroupIDs)::int[])
                UNION SELECT g.id FROM groups g JOIN subtree s ON g.parent = s.id)
              SELECT id FROM subtree))
          AND NOT EXISTS (
            SELECT 1 FROM picture2tag x WHERE x.picture = p.id AND x.tag IN (
              WITH RECURSIVE subtree(id) AS (
                SELECT unnest(\(filter.excludedTagIDs)::int[])
                UNION SELECT t.id FROM tags t JOIN subtree s ON t.parent = s.id)
              SELECT id FROM subtree))
          AND NOT EXISTS (
            SELECT 1 FROM unnest(\(filter.groupIDs)::int[]) AS wanted(id)
            WHERE NOT EXISTS (SELECT 1 FROM picture2group x
                              WHERE x.picture = p.id AND x."group" = wanted.id))
          AND NOT EXISTS (
            SELECT 1 FROM unnest(\(filter.tagIDs)::int[]) AS wanted(id)
            WHERE NOT EXISTS (SELECT 1 FROM picture2tag x
                              WHERE x.picture = p.id AND x.tag = wanted.id))
          AND (cardinality(\(words)::text[]) = 0 OR EXISTS (
            SELECT 1 FROM \(unescaped: texts) t
            WHERE t.picture = p.id AND t.text ILIKE ALL(\(words)::text[])))
        ORDER BY p.path LIMIT \(filter.limit)
        """
    }

    /// Pictures without any tag, the first `limit` by path. Tags are not
    /// loaded since there are none.
    public func picturesWithoutTags(limit: Int? = nil) async throws -> [PictureRecord] {
        let pictures = try await read { db in
            try await db.query("""
                SELECT \(unescaped: Self.pictureColumns) FROM pictures p
                WHERE NOT EXISTS (SELECT 1 FROM picture2tag x WHERE x.picture = p.id)
                ORDER BY p.path LIMIT \(limit)
                """, logger: logger).pictures()
        }
        return try await withPersonNames(pictures).sortedByPath()
    }

    /// Pictures whose hash occurs more than once, ordered by hash, then path.
    public func duplicatePictures() async throws -> [PictureRecord] {
        let pictures = try await read { db in
            try await db.query("""
                SELECT \(unescaped: Self.pictureColumns) FROM pictures
                WHERE hash IN (SELECT hash FROM pictures WHERE hash IS NOT NULL
                               GROUP BY hash HAVING count(*) > 1)
                """, logger: logger).pictures()
        }
        return try await withTags(pictures).sorted { a, b in
            let (hashA, hashB) = (a.hash ?? "", b.hash ?? "")
            return hashA != hashB ? codePointLess(hashA, hashB) : codePointLess(a.path, b.path)
        }
    }

    /// Pictures with the tag assigned (directly or as an implied ancestor).
    public func pictures(withTag tagID: Int) async throws -> [PictureRecord] {
        let pictures = try await read { db in
            try await db.query("""
                SELECT \(unescaped: Self.pictureColumns) FROM pictures
                WHERE id IN (SELECT picture FROM picture2tag WHERE tag = \(tagID))
                """, logger: logger).pictures()
        }
        return try await withTags(pictures).sortedByPath()
    }

    /// Pictures with these ids (with tags), sorted by path. Unknown ids are
    /// skipped.
    public func pictures(ids: [Int]) async throws -> [PictureRecord] {
        guard !ids.isEmpty else { return [] }
        let pictures = try await read { db in
            try await db.query("""
                SELECT \(unescaped: Self.pictureColumns) FROM pictures WHERE id = ANY(\(ids))
                """, logger: logger).pictures()
        }
        return try await withTags(pictures).sortedByPath()
    }

    /// Group ids of many pictures in one query; pictures without groups are
    /// absent from the result.
    public func groupIDs(forPictures pictureIDs: [Int]) async throws -> [Int: Set<Int>] {
        guard !pictureIDs.isEmpty else { return [:] }
        return try await read { db in
            let rows = try await db.query("""
                SELECT picture, "group" FROM picture2group WHERE picture = ANY(\(pictureIDs))
                """, logger: logger)
            var result: [Int: Set<Int>] = [:]
            for try await (picture, group) in rows.decode((Int, Int).self) {
                result[picture, default: []].insert(group)
            }
            return result
        }
    }

    /// Number of pictures with the tag (directly or as implied ancestor).
    public func numberOfPictures(withTag tagID: Int) async throws -> Int {
        try await read { db in
            try await db.query("SELECT count(*) FROM picture2tag WHERE tag = \(tagID)",
                               logger: logger).collect(Int.self).first ?? 0
        }
    }

    /// Number of pictures in the group (directly or via a subgroup).
    public func numberOfPictures(inGroup groupID: Int) async throws -> Int {
        try await read { db in
            try await db.query(
                "SELECT count(*) FROM picture2group WHERE \"group\" = \(groupID)",
                logger: logger).collect(Int.self).first ?? 0
        }
    }

    public func tags(forPicture pictureID: Int) async throws -> [Tag] {
        try await read { db in
            try await db.query("""
                SELECT id, identifier, description, parent FROM tags
                WHERE id IN (SELECT tag FROM picture2tag WHERE picture = \(pictureID)) ORDER BY id
                """, logger: logger).tags()
        }
    }

    /// Fill in tags and person names of many pictures, with one query each
    /// (no N+1).
    func withTags(_ pictures: [PictureRecord]) async throws -> [PictureRecord] {
        guard !pictures.isEmpty else { return pictures }
        let ids = pictures.map(\.id)
        let tagsByPicture = try await read { db in
            let rows = try await db.query("""
                SELECT x.picture, t.id, t.identifier, t.description, t.parent
                FROM picture2tag x JOIN tags t ON t.id = x.tag
                WHERE x.picture = ANY(\(ids)) ORDER BY t.id
                """, logger: logger)
            var result: [Int: [Tag]] = [:]
            for try await (pictureID, id, identifier, description, parent)
                in rows.decode((Int, Int, String, String?, Int?).self) {
                result[pictureID, default: []].append(
                    Tag(id: id, identifier: identifier, description: description, parentID: parent))
            }
            return result
        }
        return try await withPersonNames(pictures.map { picture in
            var picture = picture
            picture.tags = tagsByPicture[picture.id] ?? []
            return picture
        })
    }

    /// Number of pictures per tag; tags without pictures are absent. As
    /// assignments include the ancestors, a tag counts the pictures of its
    /// subtree. One aggregate over picture2tag (about 50 ms for 1.2 million
    /// rows), so it is loaded once and reloaded after changes, not per row.
    public func pictureCountsByTag() async throws -> [Int: Int] {
        try await pictureCounts(.pictureTags)
    }

    /// Number of pictures per group; see `pictureCountsByTag()`.
    public func pictureCountsByGroup() async throws -> [Int: Int] {
        try await pictureCounts(.pictureGroups)
    }

    private func pictureCounts(_ assignment: Assignment) async throws -> [Int: Int] {
        try await read { db in
            let rows = try await db.query("""
                SELECT \(unescaped: assignment.memberColumn), count(*)::int
                FROM \(unescaped: assignment.table) GROUP BY 1
                """, logger: logger)
            var counts: [Int: Int] = [:]
            for try await (id, count) in rows.decode((Int, Int).self) { counts[id] = count }
            return counts
        }
    }

    // MARK: Writes

    public func addPicture(_ draft: NewPicture) async throws -> PictureRecord {
        try await transaction(duplicate: draft.path) { db in
            let id = try await db.query("""
                INSERT INTO pictures (identifier, path, description, hash)
                VALUES (\(draft.identifier), \(draft.path), \(draft.description), \(draft.hash))
                RETURNING id
                """, logger: logger).collect(Int.self)[0]
            return PictureRecord(id: id, identifier: draft.identifier, path: draft.path,
                                 description: draft.description, hash: draft.hash)
        }
    }

    /// Save identifier, path, description and hash; tags are left alone.
    public func updatePicture(_ picture: PictureRecord) async throws {
        try await transaction(duplicate: picture.path) { db in
            _ = try await db.query("""
                UPDATE pictures SET identifier = \(picture.identifier), path = \(picture.path),
                  description = \(picture.description), hash = \(picture.hash)
                WHERE id = \(picture.id)
                """, logger: logger)
        }
    }

    /// Save the picture's fields and set its tags to exactly `picture.tags`
    /// plus their ancestors (save_picture). Returns the saved picture.
    @discardableResult
    public func savePicture(_ picture: PictureRecord) async throws -> PictureRecord {
        try await updatePicture(picture)
        try await sync(.pictureTags, owner: picture.id, to: picture.tags.map(\.id))
        var saved = picture
        saved.tags = try await tags(forPicture: picture.id)
        return saved
    }

    /// Mass assignment: add tags (with ancestors) to all pictures and remove
    /// tags (with their subtags) from all, keeping each picture's other tags.
    public func changeTags(forPictures pictureIDs: [Int], adding: Set<Int>,
                           removing: Set<Int>) async throws {
        try await change(.pictureTags, owners: pictureIDs, adding: adding, removing: removing)
    }

    /// Mass assignment of groups; see `changeTags(forPictures:adding:removing:)`.
    public func changeGroups(forPictures pictureIDs: [Int], adding: Set<Int>,
                             removing: Set<Int>) async throws {
        try await change(.pictureGroups, owners: pictureIDs, adding: adding, removing: removing)
    }

    /// Hash the picture's file again and save it (Recalculate hash), with
    /// its file and picture size and its text.
    ///
    /// - Throws: `.invalidFile` for remote references or missing files.
    @discardableResult
    public func recalculateHash(of picture: PictureRecord) async throws -> PictureRecord {
        let url = try MediaFiles.localFileURL(for: picture.path)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw PicDBError.invalidFile("File not found: \(url.path)")
        }
        var updated = picture
        updated.hash = try await Task.detached(priority: .userInitiated) {
            try MediaFiles.hash(contentsOf: url.path)
        }.value
        try await updatePicture(updated)
        await measureQuietly([picture.id])
        await recognizeTextQuietly([picture.id])
        return updated
    }

    /// Assign a tag and its ancestors to a picture.
    public func addTag(_ tagID: Int, toPicture pictureID: Int) async throws {
        try await assign(.pictureTags, member: tagID, to: pictureID)
    }

    /// Remove a tag, its assigned descendants, and ancestors no other tag of
    /// the picture requires.
    public func removeTag(_ tagID: Int, fromPicture pictureID: Int) async throws {
        try await unassign(.pictureTags, member: tagID, from: pictureID)
    }

    /// Delete the picture record with its tag and group assignments. With
    /// `moveFileToTrash`, the file follows once the record is gone. (Python
    /// removes the file outright; the Trash keeps it recoverable.)
    ///
    /// - Throws: `.invalidFile` for remote references when the file shall go.
    public func deletePicture(_ picture: PictureRecord, moveFileToTrash: Bool = false)
        async throws {
        let fileURL = moveFileToTrash ? try MediaFiles.localFileURL(for: picture.path) : nil
        try await transaction { db in
            _ = try await db.query("DELETE FROM pictures WHERE id = \(picture.id)", logger: logger)
        }
        if let fileURL, FileManager.default.fileExists(atPath: fileURL.path) {
            try FileManager.default.trashItem(at: fileURL, resultingItemURL: nil)
        }
    }
}
