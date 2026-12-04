// Flags: up to five tags with a color each (table tag_flags). Pictures and
// groups with a flagged tag show a star in its color. A database without
// the table has no flags.

import Foundation
import PostgresNIO

extension PicDBError {
    static let flagTableMissing = PicDBError.flags(
        "This database lacks the table for flags. Run scripts/migrate_tag_flags.sql on it "
        + "(see README).")
    static let tooManyFlags = PicDBError.flags(
        "At most \(TagFlag.limit) tags can be flagged. Remove a flag first.")
}

extension Repository {
    /// Flags of this database in the order of their stars; empty without
    /// the table.
    public func tagFlags() async throws -> [TagFlag] {
        do {
            return try await read { db in
                var flags: [TagFlag] = []
                let rows = try await db.query(
                    "SELECT tag, color FROM tag_flags ORDER BY position, tag", logger: logger)
                for try await (tag, color) in rows.decode((Int, String).self) {
                    flags.append(TagFlag(tagID: tag, color: FlagColor(rawValue: color) ?? .gray))
                }
                return flags
            }
        } catch let error as PSQLError where error.sqlState == "42P01" {
            return []
        }
    }

    /// Flag a tag in this color, or remove its flag (nil). A new flag comes
    /// last; a changed color keeps the place.
    ///
    /// - Throws: `PicDBError.flags` for a sixth flag or without the table,
    ///   `unknownEntity` if the tag is gone (from `transaction`).
    public func setFlag(_ color: FlagColor?, forTag tagID: Int) async throws {
        do {
            try await transaction { db in
                // Two sessions must not both add a fifth flag.
                _ = try await db.query("LOCK TABLE tag_flags IN SHARE ROW EXCLUSIVE MODE",
                                       logger: logger)
                guard let color else {
                    _ = try await db.query("DELETE FROM tag_flags WHERE tag = \(tagID)",
                                           logger: logger)
                    return
                }
                let updated = try await db.query("""
                    UPDATE tag_flags SET color = \(color.rawValue) WHERE tag = \(tagID)
                    RETURNING tag
                    """, logger: logger).collect(Int.self)
                guard updated.isEmpty else { return }
                let count = try await db.query("SELECT count(*) FROM tag_flags", logger: logger)
                    .collect(Int.self)[0]
                guard count < TagFlag.limit else { throw PicDBError.tooManyFlags }
                _ = try await db.query("""
                    INSERT INTO tag_flags (tag, color, position)
                    SELECT \(tagID), \(color.rawValue), COALESCE(max(position), 0) + 1
                    FROM tag_flags
                    """, logger: logger)
            }
        } catch let error as PSQLError where error.sqlState == "42P01" {
            throw PicDBError.flagTableMissing
        }
    }

    /// Flagged tags of each group, by group id; groups without any are
    /// absent. Empty without the table.
    public func flaggedTagsOfGroups() async throws -> [Int: Set<Int>] {
        do {
            return try await read { db in
                var result: [Int: Set<Int>] = [:]
                let rows = try await db.query("""
                    SELECT x."group", x.tag FROM group2tag x JOIN tag_flags f ON f.tag = x.tag
                    """, logger: logger)
                for try await (group, tag) in rows.decode((Int, Int).self) {
                    result[group, default: []].insert(tag)
                }
                return result
            }
        } catch let error as PSQLError where error.sqlState == "42P01" {
            return [:]
        }
    }
}
