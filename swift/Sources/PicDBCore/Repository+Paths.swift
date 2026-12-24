// Change Paths (`PathRewriting`): point picture records to moved or
// converted files. Only the records change; files stay where they are.

import Foundation
import PostgresNIO

extension Repository {
    /// What `rule` would do to these pictures.
    ///
    /// - Throws: `PicDBError.pattern` for an invalid rule.
    public func pathChangePlan(for pictures: [PictureRecord],
                               rule: PathRewriting.Rule) async throws -> PathRewriting.Plan {
        let paths = try PathRewriting.newPaths(for: pictures, rule: rule)
        let registered: [String: Int] = paths.isEmpty ? [:] : try await read { db in
            var owners: [String: Int] = [:]
            for try await (id, path) in try await db.query(
                "SELECT id, path FROM pictures WHERE path = ANY(\(paths))", logger: logger
            ).decode((Int, String).self) {
                owners[path] = id
            }
            return owners
        }
        return try PathRewriting.plan(for: pictures, rule: rule, registered: registered)
    }

    /// Store the new paths and identifiers in one transaction. An
    /// identifier changes only if it is still the old one; a hash is stored
    /// where the change has one (undo after recalculating hashes).
    ///
    /// - Throws: `.unknownEntity` if a picture was deleted or got another
    ///   path meanwhile, `.duplicate` if a new path is taken meanwhile;
    ///   then nothing changes.
    public func changePaths(_ changes: [PathRewriting.Change]) async throws {
        guard !changes.isEmpty else { return }
        try await transaction(duplicate: "path") { db in
            for change in changes {
                let rows = try await db.query("""
                    UPDATE pictures SET path = \(change.newPath),
                      identifier = CASE WHEN identifier = \(change.oldIdentifier)
                                   THEN \(change.newIdentifier) ELSE identifier END,
                      hash = COALESCE(\(change.hash), hash)
                    WHERE id = \(change.pictureID) AND path = \(change.oldPath)
                    RETURNING id
                    """, logger: logger).collect(Int.self)
                guard !rows.isEmpty else {
                    throw PicDBError.unknownEntity(
                        "Picture \(change.oldIdentifier) was deleted or got another path meanwhile")
                }
            }
        }
    }
}
