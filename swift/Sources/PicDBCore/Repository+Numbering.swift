// Unify the numbering of picture file names (`FileNumbering`): rename the
// files and update path and identifier of their records together.

import Foundation
import PostgresNIO

extension Repository {
    /// What unifying the numbering of these pictures' file names would do.
    public func numberingPlan(for pictures: [PictureRecord]) async throws
        -> FileNumbering.Plan {
        let paths = FileNumbering.newPaths(for: pictures)
        let registered = paths.isEmpty ? [] : try await read { db in
            Set(try await db.query("SELECT path FROM pictures WHERE path = ANY(\(paths))",
                                   logger: logger).collect(String.self))
        }
        return FileNumbering.plan(for: pictures, registered: registered)
    }

    /// Rename the files and update path and identifier of their records in
    /// one transaction. Files are never overwritten. If a file cannot be
    /// renamed or the records cannot be saved, the files renamed so far get
    /// their old names back and nothing changes in the database.
    public func applyNumbering(_ renames: [FileNumbering.Rename]) async throws {
        guard !renames.isEmpty else { return }
        let moved = MovedFiles()
        do {
            try await transaction(duplicate: "path") { db in
                for rename in renames {
                    let rows = try await db.query("""
                        UPDATE pictures SET path = \(rename.newPath),
                          identifier = \(rename.identifier)
                        WHERE id = \(rename.pictureID) AND path = \(rename.oldPath)
                        RETURNING id
                        """, logger: logger).collect(Int.self)
                    guard !rows.isEmpty else {
                        throw PicDBError.unknownEntity(
                            "Picture \(rename.oldName) was deleted or moved meanwhile")
                    }
                }
                for rename in renames {
                    let from = try MediaFiles.localFileURL(for: rename.oldPath)
                    let to = try MediaFiles.localFileURL(for: rename.newPath)
                    // moveItem refuses to overwrite an existing file.
                    try FileManager.default.moveItem(at: from, to: to)
                    moved.append(from: from, to: to)
                }
            }
        } catch {
            let notRestored = moved.restore()
            guard notRestored.isEmpty else {
                throw PicDBError.invalidFile("""
                    \(MediaFiles.reason(error)). These files keep their new names, but \
                    their pictures still have the old ones: \
                    \(notRestored.map(\.lastPathComponent).joined(separator: ", "))
                    """)
            }
            throw error
        }
    }
}

/// Files renamed so far, to undo them after a failure.
private final class MovedFiles: @unchecked Sendable {
    private let lock = NSLock()
    private var moves: [(from: URL, to: URL)] = []

    func append(from: URL, to: URL) {
        lock.withLock { moves.append((from, to)) }
    }

    /// Give the files their old names back, last first. Returns the new
    /// names of those that could not be restored.
    func restore() -> [URL] {
        lock.withLock {
            var failed: [URL] = []
            for move in moves.reversed() {
                do { try FileManager.default.moveItem(at: move.to, to: move.from) } catch {
                    failed.append(move.to)
                }
            }
            moves = []
            return failed
        }
    }
}
