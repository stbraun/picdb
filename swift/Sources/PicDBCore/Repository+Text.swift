// Text recognized in pictures (table picture_text, TextRecognition). A
// database without the table has none: reads return nil, recognizing
// stores nothing and reports `tableMissing`, the filter field Text throws.

import Foundation
import PostgresNIO

/// Stored text of a picture.
public struct PictureText: Sendable, Equatable {
    /// "" if the picture has no text.
    public var text: String
    /// Corrected by the user (not overwritten until the file changes).
    public var isEdited: Bool
    public init(text: String, isEdited: Bool) {
        self.text = text
        self.isEdited = isEdited
    }
}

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
        try await storedText(ofPicture: pictureID)?.text
    }

    /// Recognized or corrected text of a picture; nil if not analyzed yet
    /// or without the table.
    public func storedText(ofPicture pictureID: Int) async throws -> PictureText? {
        do {
            return try await read { db in
                let rows = try await db.query("""
                    SELECT text, recognizer FROM picture_text WHERE picture = \(pictureID)
                    """, logger: logger)
                for try await (text, recognizer) in rows.decode((String, String).self) {
                    return PictureText(text: text, isEdited: recognizer == TextRecognition.editedID)
                }
                return nil
            }
        } catch let error as PSQLError where error.sqlState == "42P01" {
            return nil
        }
    }

    /// Store text corrected by the user. Later recognition runs keep it
    /// until the file changes (then the text is recognized again).
    ///
    /// - Throws: `.unknownEntity` for a deleted picture, `.invalidFile` for
    ///   remote or missing files, `.textSearch` without the table.
    public func setText(_ text: String, ofPicture pictureID: Int) async throws {
        guard let picture = try await picture(id: pictureID) else {
            throw PicDBError.unknownEntity("Picture \(pictureID) does not exist.")
        }
        let url = try MediaFiles.localFileURL(for: picture.path)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw PicDBError.invalidFile("File not found: \(url.path)")
        }
        guard try await read({ db in try await hasPictureText(on: db) }) else {
            throw PicDBError.textSearch(
                "This database lacks the table for the text in pictures. "
                + "Run scripts/migrate_picture_text.sql on it (see README).")
        }
        let stamp = try FaceRecognition.stamp(of: url)
        try await saveText(text.trimmingCharacters(in: .whitespacesAndNewlines),
                           ofPicture: pictureID, stamp: stamp,
                           recognizer: TextRecognition.editedID)
        logger.info("Text of picture \(pictureID) corrected")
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
    ///   - force: analyze even up-to-date pictures, replacing corrections.
    ///   - progress: called with (done, total) now and then.
    /// - Throws: `CancellationError` when the task is cancelled.
    @discardableResult
    public func recognizeText(
        ids: [Int]? = nil, pathPattern: String = "%", parallelism: Int = 4, force: Bool = false,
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
            guard !force else { return (pictures, stamps) }
            // Corrected text counts as current while the file is unchanged.
            let current = [TextRecognition.recognizerID, TextRecognition.editedID]
            let known = try await db.query("""
                SELECT t.picture, t.stamp FROM picture_text t JOIN pictures p ON p.id = t.picture
                WHERE t.recognizer = ANY(\(current))
                  AND p.path LIKE \(pathPattern)
                  AND (\(ids)::int[] IS NULL OR p.id = ANY(\(ids)::int[]))
                """, logger: logger)
            for try await (id, stamp) in known.decode((Int, String).self) { stamps[id] = stamp }
            return (pictures, stamps)
        }
        let scanned = try await scan(
            pictures, known: stamps, parallelism: parallelism,
            analyze: TextRecognition.recognize(at:),
            save: { text, id, stamp in
                try await saveText(text, ofPicture: id, stamp: stamp,
                                   recognizer: TextRecognition.recognizerID)
            },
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

    private func saveText(_ text: String, ofPicture id: Int, stamp: String,
                          recognizer: String) async throws {
        try await transaction { db in
            // A picture deleted meanwhile is left out (no foreign key error).
            _ = try await db.query("""
                INSERT INTO picture_text (picture, recognizer, stamp, text)
                SELECT \(id), \(recognizer), \(stamp), \(text)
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
