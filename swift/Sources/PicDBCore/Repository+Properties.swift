// File size and picture size of pictures (table picture_properties). A
// database without the table has none: reads return nil, measuring stores
// nothing and reports `tableMissing`.

import Foundation
import PostgresNIO

public struct MeasureReport: Sendable, Equatable {
    public var updated = 0
    /// Path and reason of files that could not be measured.
    public var skipped: [String: String] = [:]
    /// The database lacks picture_properties; nothing was measured.
    public var tableMissing = false
    public init() {}
}

extension Repository {
    /// File and picture size of a picture; nil if not measured yet or
    /// without the table.
    public func properties(ofPicture pictureID: Int) async throws -> PictureProperties? {
        do {
            return try await read { db in
                let rows = try await db.query("""
                    SELECT file_size, width, height FROM picture_properties
                    WHERE picture = \(pictureID)
                    """, logger: logger)
                for try await (size, width, height) in rows.decode((Int, Int?, Int?).self) {
                    return PictureProperties(fileSize: size, width: width, height: height)
                }
                return nil
            }
        } catch let error as PSQLError where error.sqlState == "42P01" {
            return nil
        }
    }

    /// Measure the files of pictures and store their sizes. Files that
    /// cannot be read are skipped and reported. Measuring runs outside any
    /// transaction; the sizes are stored in batches.
    ///
    /// - Parameters:
    ///   - ids: only these pictures (nil: all whose path matches).
    ///   - pathPattern: LIKE pattern on the path.
    ///   - onlyMissing: only pictures not measured yet.
    ///   - parallelism: files measured at the same time.
    ///   - progress: called with (done, total) after each file.
    @discardableResult
    public func measurePictures(
        ids: [Int]? = nil, pathPattern: String = "%", onlyMissing: Bool = false,
        parallelism: Int = 4,
        progress: @escaping @Sendable (Int, Int) async -> Void = { _, _ in }
    ) async throws -> MeasureReport {
        var report = MeasureReport()
        if let ids, ids.isEmpty { return report }
        guard try await read({ db in try await hasPictureProperties(on: db) }) else {
            report.tableMissing = true
            return report
        }
        let rows = try await read { db in
            var rows: [(Int, String)] = []
            let result = try await db.query("""
                SELECT p.id, p.path FROM pictures p
                WHERE p.path LIKE \(pathPattern)
                  AND (\(ids)::int[] IS NULL OR p.id = ANY(\(ids)::int[]))
                  AND NOT (\(onlyMissing) AND EXISTS (
                    SELECT 1 FROM picture_properties x WHERE x.picture = p.id))
                ORDER BY p.id
                """, logger: logger)
            for try await row in result.decode((Int, String).self) { rows.append(row) }
            return rows
        }
        var local: [String: [Int]] = [:]  // file path -> picture ids
        for (id, stored) in rows {
            do {
                local[try MediaFiles.localFileURL(for: stored).path, default: []].append(id)
            } catch {
                report.skipped[stored] = MediaFiles.reason(error)
            }
        }
        let measured = await MediaFiles.forEach(local.keys.sorted(), parallelism: parallelism,
                                                progress: progress) {
            try await MediaFiles.properties(of: $0)
        }
        var updates: [(id: Int, properties: PictureProperties)] = []
        for (path, result) in measured {
            switch result {
            case .success(let properties):
                updates += local[path, default: []].map { ($0, properties) }
            case .failure(let error):
                report.skipped[path] = MediaFiles.reason(error)
            }
        }
        for start in stride(from: 0, to: updates.count, by: 500) {
            let batch = updates[start..<min(start + 500, updates.count)]
            let ids = batch.map(\.id)
            let sizes = batch.map(\.properties.fileSize)
            // Arrays cannot carry NULL here: 0 stands for unknown.
            let widths = batch.map { $0.properties.width ?? 0 }
            let heights = batch.map { $0.properties.height ?? 0 }
            try await transaction { db in
                // Pictures deleted meanwhile are left out (no foreign key error).
                _ = try await db.query("""
                    INSERT INTO picture_properties (picture, file_size, width, height)
                    SELECT v.id, v.size, NULLIF(v.width, 0), NULLIF(v.height, 0)
                    FROM unnest(\(ids)::int[], \(sizes)::bigint[], \(widths)::int[],
                                \(heights)::int[]) AS v(id, size, width, height)
                    WHERE EXISTS (SELECT 1 FROM pictures p WHERE p.id = v.id)
                    ON CONFLICT (picture) DO UPDATE SET file_size = excluded.file_size,
                      width = excluded.width, height = excluded.height
                    """, logger: logger)
            }
            report.updated += batch.count
        }
        logger.info("Measured pictures: \(report.updated) updated, \(report.skipped.count) skipped")
        return report
    }

    /// Store file and picture sizes; a failure is logged, not fatal, as
    /// the sizes are only shown.
    public func measureQuietly(_ ids: [Int]) async {
        do {
            try await measurePictures(ids: ids)
        } catch {
            logger.warning("Sizes of pictures \(ids) not stored: \(error)")
        }
    }

    /// Whether the database has the table of picture sizes (later
    /// migration). Asked first, because a failed query would end a
    /// transaction.
    func hasPictureProperties(on db: PostgresConnection) async throws -> Bool {
        try await db.query("SELECT to_regclass('picture_properties') IS NOT NULL", logger: logger)
            .collect(Bool.self).first ?? false
    }
}
