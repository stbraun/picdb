// Text recognized in pictures (table picture_text, TextRecognition). A
// database without the table has none: reads return nil, recognizing
// stores nothing and reports `tableMissing`, the filter field Text throws.

import Foundation
import PostgresNIO

public struct TextReport: Sendable, Equatable {
    /// Pictures analyzed now (not up to date before).
    public var scanned = 0
    /// Path and reason of files that could not be analyzed.
    public var skipped: [String: String] = [:]
    /// The database lacks picture_text; nothing was recognized.
    public var tableMissing = false
    public init() {}
}

extension Repository {
    /// Recognized text of a picture; "" if it has none, nil if not
    /// analyzed yet or without the table.
    public func text(ofPicture pictureID: Int) async throws -> String? {
        do {
            return try await read { db in
                try await db.query("SELECT text FROM picture_text WHERE picture = \(pictureID)",
                                   logger: logger).collect(String.self).first
            }
        } catch let error as PSQLError where error.sqlState == "42P01" {
            return nil
        }
    }

    /// Recognize the text of local images and store it, each picture at
    /// once, so an interrupted run continues where it stopped. Pictures
    /// whose file and recognizer are unchanged since the last run are
    /// skipped; videos and web addresses are left out.
    ///
    /// - Parameters:
    ///   - ids: only these pictures (nil: all whose path matches).
    ///   - pathPattern: LIKE pattern on the path.
    ///   - parallelism: files analyzed at the same time.
    ///   - progress: called with (done, total) now and then.
    /// - Throws: `CancellationError` when the task is cancelled.
    @discardableResult
    public func recognizeText(
        ids: [Int]? = nil, pathPattern: String = "%", parallelism: Int = 4,
        progress: @escaping @Sendable (Int, Int) async -> Void = { _, _ in }
    ) async throws -> TextReport {
        var report = TextReport()
        if let ids, ids.isEmpty { return report }
        guard try await read({ db in try await hasPictureText(on: db) }) else {
            report.tableMissing = true
            return report
        }
        let (pictures, stamps) = try await read { db in
            var pictures: [(id: Int, path: String)] = []
            let rows = try await db.query("""
                SELECT p.id, p.path FROM pictures p
                WHERE p.path LIKE \(pathPattern)
                  AND (\(ids)::int[] IS NULL OR p.id = ANY(\(ids)::int[]))
                ORDER BY p.id
                """, logger: logger)
            for try await (id, path) in rows.decode((Int, String).self) {
                pictures.append((id, path))
            }
            var stamps: [Int: String] = [:]
            let known = try await db.query("""
                SELECT t.picture, t.stamp FROM picture_text t JOIN pictures p ON p.id = t.picture
                WHERE t.recognizer = \(TextRecognition.recognizerID)
                  AND p.path LIKE \(pathPattern)
                  AND (\(ids)::int[] IS NULL OR p.id = ANY(\(ids)::int[]))
                """, logger: logger)
            for try await (id, stamp) in known.decode((Int, String).self) { stamps[id] = stamp }
            return (pictures, stamps)
        }
        let scanned = try await scan(
            pictures, known: stamps, parallelism: parallelism,
            analyze: TextRecognition.recognize(at:),
            save: { text, id, stamp in try await saveText(text, ofPicture: id, stamp: stamp) },
            progress: progress)
        report.scanned = scanned.scanned
        report.skipped = scanned.skipped
        logger.info("Text recognition: \(report.scanned) pictures analyzed, \(report.skipped.count) skipped")
        return report
    }

    /// Recognize the text of pictures; a failure is logged, not fatal.
    public func recognizeTextQuietly(_ ids: [Int]) async {
        do {
            let report = try await recognizeText(ids: ids)
            for (path, reason) in report.skipped {
                logger.warning("Text not recognized: \(path) (\(reason))")
            }
        } catch {
            logger.warning("Text of pictures \(ids) not stored: \(error)")
        }
    }

    private func saveText(_ text: String, ofPicture id: Int, stamp: String) async throws {
        try await transaction { db in
            // A picture deleted meanwhile is left out (no foreign key error).
            _ = try await db.query("""
                INSERT INTO picture_text (picture, recognizer, stamp, text)
                SELECT \(id), \(TextRecognition.recognizerID), \(stamp), \(text)
                WHERE EXISTS (SELECT 1 FROM pictures WHERE id = \(id))
                ON CONFLICT (picture) DO UPDATE SET recognizer = excluded.recognizer,
                  stamp = excluded.stamp, text = excluded.text
                """, logger: logger)
        }
    }

    /// Whether the database has the table of recognized text (later
    /// migration). Asked first, because a failed query would end a
    /// transaction.
    func hasPictureText(on db: PostgresConnection) async throws -> Bool {
        try await db.query("SELECT to_regclass('picture_text') IS NOT NULL", logger: logger)
            .collect(Bool.self).first ?? false
    }
}
