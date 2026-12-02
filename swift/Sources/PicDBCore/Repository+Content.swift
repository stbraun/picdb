// Embeddings of pictures and the filter by content (ContentSearch).

import Foundation
import NIOCore
import PostgresNIO

/// Result of the filter by content.
public struct ContentMatches: Sendable {
    /// Matching pictures, the most similar first.
    public var pictures: [PictureRecord] = []
    /// Images passing the other criteria that were not analyzed yet.
    public var notAnalyzed = 0
}

extension Repository {
    /// Explain the missing table (database not migrated yet).
    private func withContentTable<Result: Sendable>(
        _ body: () async throws -> Result
    ) async throws -> Result {
        do {
            return try await body()
        } catch let error as PSQLError where error.sqlState == "42P01" {
            throw PicDBError.contentSearch(
                "This database lacks the table for the content filter. "
                + "Run scripts/migrate_picture_content.sql on it (see README).")
        }
    }

    /// Analyze what pictures show. Pictures whose file was analyzed before
    /// and has not changed are skipped.
    ///
    /// - Throws: `CancellationError` when the task is cancelled.
    public func scanContent(
        of pictures: [(id: Int, path: String)], parallelism: Int = 4,
        engine: ContentSearch.Engine,
        progress: @escaping @Sendable (Int, Int) async -> Void = { _, _ in }
    ) async throws -> ScanReport {
        let ids = pictures.map(\.id)
        let stamps = try await withContentTable {
            try await read { db in
                var stamps: [Int: String] = [:]
                let rows = try await db.query("""
                    SELECT picture, stamp FROM picture_content
                    WHERE model = \(ContentSearch.modelID) AND picture = ANY(\(ids))
                    """, logger: logger)
                for try await (id, stamp) in rows.decode((Int, String).self) { stamps[id] = stamp }
                return stamps
            }
        }
        let report = try await scan(
            pictures, known: stamps, parallelism: parallelism, analyze: engine.image,
            save: { embedding, id, stamp in
                try await saveContent(embedding, ofPicture: id, stamp: stamp)
            },
            progress: progress)
        logger.info("Content scan: \(report.scanned) pictures scanned, \(report.skipped.count) skipped")
        for (path, reason) in report.skipped {
            logger.warning("Content not analyzed: \(path) (\(reason))")
        }
        return report
    }

    private func saveContent(_ embedding: [Float], ofPicture id: Int, stamp: String) async throws {
        try await withContentTable {
            try await transaction { db in
                _ = try await db.query("""
                    INSERT INTO picture_content (picture, model, stamp, embedding)
                    VALUES (\(id), \(ContentSearch.modelID), \(stamp), \(Embedding.encode(embedding)))
                    ON CONFLICT (picture) DO UPDATE SET model = EXCLUDED.model,
                      stamp = EXCLUDED.stamp, embedding = EXCLUDED.embedding
                    """, logger: logger)
            }
        }
    }

    /// Pictures passing the filter whose content fits a text embedding, the
    /// most similar first, at most `filter.limit`.
    public func pictures(matching filter: PictureFilter, content text: [Float],
                         threshold: Float = ContentSearch.matchThreshold)
        async throws -> ContentMatches {
        let candidates = try await picturesToScan(matching: filter)
        let ids = candidates.map(\.id)
        let (found, analyzed) = try await withContentTable {
            try await read { db in
                var found: [(id: Int, similarity: Float)] = []
                var analyzed = Set<Int>()
                let rows = try await db.query("""
                    SELECT picture, embedding FROM picture_content
                    WHERE model = \(ContentSearch.modelID) AND picture = ANY(\(ids))
                    """, logger: logger)
                for try await (id, data) in rows.decode((Int, ByteBuffer).self) {
                    analyzed.insert(id)
                    let similarity = FaceRecognition.similarity(text, Embedding.decode(data))
                    if similarity >= threshold { found.append((id, similarity)) }
                }
                return (found, analyzed)
            }
        }
        try Task.checkCancellation()
        let best = found
            .sorted { $0.similarity != $1.similarity ? $0.similarity > $1.similarity : $0.id < $1.id }
            .prefix(filter.limit ?? Int.max).map(\.id)
        let byID = Dictionary(uniqueKeysWithValues: try await pictures(ids: best).map { ($0.id, $0) })
        return ContentMatches(
            pictures: best.compactMap { byID[$0] },
            notAnalyzed: candidates.count {
                !analyzed.contains($0.id) && FaceRecognition.canSearch($0.path)
            })
    }
}
