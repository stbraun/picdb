// Import of new media files (PictureManagement.find_new_pictures).
//
// As in Python: skip registered paths (path-only query), take the first
// `limit` candidates by path, hash each file, and add it with its file name
// as identifier. Duplicates (same path added meanwhile) and unreadable files
// are counted, not fatal. Unlike Python, hashing runs on several files at a
// time and reports progress.

import Foundation
import Logging

public struct ImportReport: Sendable, Equatable {
    public var imported: [PictureRecord] = []
    public var duplicates: [String] = []
    /// Path and reason of files that could not be read.
    public var unreadable: [String: String] = [:]
    /// The limit cut the candidate list; more new files may exist.
    public var limitReached = false
    /// No new files were found at all.
    public var nothingFound: Bool {
        imported.isEmpty && duplicates.isEmpty && unreadable.isEmpty
    }

    public init() {}
}

extension Repository {
    /// Import media files below `folder` that are not registered yet.
    ///
    /// - Parameters:
    ///   - limit: maximum number of candidates (the filter's max. records).
    ///   - parallelism: files hashed at the same time.
    ///   - progress: called with (done, total) after each file.
    public func importNewMedia(
        in folder: String, recursive: Bool, limit: Int, parallelism: Int = 4,
        progress: @escaping @Sendable (Int, Int) async -> Void = { _, _ in }
    ) async throws -> ImportReport {
        let existing = try await allPicturePaths()
        let candidates = try await Task.detached(priority: .userInitiated) {
            try MediaFiles.newMedia(in: folder, recursive: recursive, existing: existing,
                                    limit: limit)
        }.value
        var report = ImportReport()
        report.limitReached = limit > 0 && candidates.count >= limit
        guard !candidates.isEmpty else { return report }

        let hashes = await MediaFiles.hashes(of: candidates, parallelism: parallelism,
                                             progress: progress)

        // Add in path order, so ids follow the order the user sees.
        for path in candidates {
            switch hashes[path] {
            case .success(let hash):
                let draft = NewPicture(identifier: (path as NSString).lastPathComponent,
                                       path: path, description: "", hash: hash)
                do {
                    report.imported.append(try await addPicture(draft))
                } catch PicDBError.duplicate {
                    report.duplicates.append(path)
                    logger.warning("Duplicate picture not imported: \(path)")
                }
            case .failure(let error):
                report.unreadable[path] = MediaFiles.reason(error)
                logger.warning("Unreadable file not imported: \(path) (\(error))")
            case nil:
                break
            }
        }
        return report
    }
}

extension MediaFiles {
    /// SHA-256 of many files, `parallelism` at a time. Results are keyed by
    /// path; `progress` gets (done, total) after each file.
    public static func hashes(
        of paths: [String], parallelism: Int = 4,
        progress: @escaping @Sendable (Int, Int) async -> Void = { _, _ in }
    ) async -> [String: Result<String, Error>] {
        var hashes: [String: Result<String, Error>] = [:]
        await withTaskGroup(of: (String, Result<String, Error>).self) { group in
            var next = paths.makeIterator()
            func submit() {
                guard let path = next.next() else { return }
                group.addTask(priority: .userInitiated) {
                    (path, Result { try MediaFiles.hash(contentsOf: path) })
                }
            }
            for _ in 0..<max(1, parallelism) { submit() }
            while let (path, hash) = await group.next() {
                hashes[path] = hash
                await progress(hashes.count, paths.count)
                submit()
            }
        }
        return hashes
    }
}

public struct RehashReport: Sendable, Equatable {
    public var updated = 0
    /// Path and reason of files that could not be hashed.
    public var skipped: [String: String] = [:]
    public init() {}
}

extension Repository {
    /// Hash the files of all pictures whose path matches the LIKE pattern
    /// and store the hashes (scripts/update_picture_hashes.py). Files that
    /// cannot be read are skipped and reported. Hashing runs outside any
    /// transaction; the hashes are stored in batches.
    public func rehashPictures(
        pathPattern: String = "%", parallelism: Int = 4,
        progress: @escaping @Sendable (Int, Int) async -> Void = { _, _ in }
    ) async throws -> RehashReport {
        let rows = try await read { db in
            var rows: [(Int, String)] = []
            let result = try await db.query(
                "SELECT id, path FROM pictures WHERE path LIKE \(pathPattern) ORDER BY id",
                logger: logger)
            for try await row in result.decode((Int, String).self) { rows.append(row) }
            return rows
        }
        var report = RehashReport()
        var local: [String: [Int]] = [:]  // file path -> picture ids
        for (id, stored) in rows {
            do {
                local[try MediaFiles.localFileURL(for: stored).path, default: []].append(id)
            } catch {
                report.skipped[stored] = MediaFiles.reason(error)
            }
        }
        let hashes = await MediaFiles.hashes(of: local.keys.sorted(), parallelism: parallelism,
                                             progress: progress)
        var updates: [(id: Int, hash: String)] = []
        for (path, result) in hashes {
            switch result {
            case .success(let hash): updates += local[path, default: []].map { ($0, hash) }
            case .failure(let error): report.skipped[path] = MediaFiles.reason(error)
            }
        }
        for start in stride(from: 0, to: updates.count, by: 500) {
            let batch = updates[start..<min(start + 500, updates.count)]
            let ids = batch.map(\.id)
            let values = batch.map(\.hash)
            try await transaction { db in
                _ = try await db.query("""
                    UPDATE pictures p SET hash = v.hash
                    FROM unnest(\(ids)::int[], \(values)::text[]) AS v(id, hash)
                    WHERE p.id = v.id
                    """, logger: logger)
            }
            report.updated += batch.count
        }
        logger.info("Rehashed pictures: \(report.updated) updated, \(report.skipped.count) skipped")
        return report
    }
}
