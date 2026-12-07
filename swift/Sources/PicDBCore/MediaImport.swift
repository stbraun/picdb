// Import of new media files (PictureManagement.find_new_pictures).
//
// As in Python: skip registered paths (path-only query), take the first
// `limit` candidates by path, hash each file, and add it with its file name
// as identifier. Duplicates (same path added meanwhile) and unreadable files
// are counted, not fatal. Unlike Python, hashing runs on several files at a
// time and reports progress, and the imported pictures can get a tag
// (Settings: Tag for imported pictures).

import Foundation
import Logging

public struct ImportReport: Sendable, Equatable {
    public var imported: [PictureRecord] = []
    public var duplicates: [String] = []
    /// Path and reason of files that could not be read.
    public var unreadable: [String: String] = [:]
    /// The tag the imported pictures got, if one was asked for and exists.
    public var tag: Tag?
    /// A tag was asked for, but it no longer exists; nothing was tagged.
    public var tagMissing = false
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
    ///   - tagID: tag assigned (with its ancestors) to the imported pictures;
    ///     an id that no longer exists is reported, not fatal.
    ///   - parallelism: files hashed at the same time.
    ///   - progress: called with (done, total) after each file.
    public func importNewMedia(
        in folder: String, recursive: Bool, limit: Int, tagID: Int? = nil,
        parallelism: Int = 4,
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
        try await tagImported(&report, with: tagID)
        return report
    }

    /// Assign the import tag and reload the imported pictures with their tags.
    private func tagImported(_ report: inout ImportReport, with tagID: Int?) async throws {
        guard let tagID, !report.imported.isEmpty else { return }
        guard let tag = try await tag(id: tagID) else {
            report.tagMissing = true
            logger.warning("Import tag \(tagID) does not exist; imported pictures not tagged")
            return
        }
        let ids = report.imported.map(\.id)
        try await changeTags(forPictures: ids, adding: [tag.id], removing: [])
        report.imported = try await pictures(ids: ids)
        report.tag = tag
    }
}

extension MediaFiles {
    /// SHA-256 of many files, `parallelism` at a time. Results are keyed by
    /// path; `progress` gets (done, total) after each file. When the task is
    /// cancelled, no further files are started and the result is partial.
    public static func hashes(
        of paths: [String], parallelism: Int = 4,
        progress: @escaping @Sendable (Int, Int) async -> Void = { _, _ in }
    ) async -> [String: Result<String, Error>] {
        var hashes: [String: Result<String, Error>] = [:]
        await withTaskGroup(of: (String, Result<String, Error>).self) { group in
            var next = paths.makeIterator()
            func submit() {
                guard !Task.isCancelled, let path = next.next() else { return }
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

/// A picture whose file no longer matches its stored hash.
public struct ModifiedPicture: Sendable, Equatable {
    public var id: Int
    public var path: String
    public var storedHash: String
    public var currentHash: String

    public init(id: Int, path: String, storedHash: String, currentHash: String) {
        self.id = id
        self.path = path
        self.storedHash = storedHash
        self.currentHash = currentHash
    }
}

public struct HashVerificationReport: Sendable, Equatable {
    /// Pictures whose file hash differs from the stored one, sorted by path.
    public var modified: [ModifiedPicture] = []
    /// Number of pictures whose file matches the stored hash.
    public var verified = 0
    /// Paths of pictures without a stored hash (not checked).
    public var unhashed: [String] = []
    /// Path and reason of files that could not be hashed (missing, remote,
    /// unreadable).
    public var unreadable: [String: String] = [:]
    public init() {}
}

extension Repository {
    /// Hash the files of all pictures whose path matches the LIKE pattern
    /// and compare them with the stored hashes, without changing anything.
    /// Pictures without a stored hash are listed as unhashed, files that
    /// cannot be read as unreadable. Hashing runs outside any transaction.
    ///
    /// - Parameters:
    ///   - parallelism: files hashed at the same time.
    ///   - progress: called with (done, total) after each file.
    /// - Throws: `CancellationError` when the task is cancelled.
    public func verifyPictureHashes(
        pathPattern: String = "%", parallelism: Int = 4,
        progress: @escaping @Sendable (Int, Int) async -> Void = { _, _ in }
    ) async throws -> HashVerificationReport {
        let rows = try await read { db in
            var rows: [(Int, String, String?)] = []
            let result = try await db.query(
                "SELECT id, path, hash FROM pictures WHERE path LIKE \(pathPattern) ORDER BY id",
                logger: logger)
            for try await row in result.decode((Int, String, String?).self) { rows.append(row) }
            return rows
        }
        var report = HashVerificationReport()
        var local: [String: [(id: Int, path: String, hash: String)]] = [:]  // file path -> pictures
        for (id, stored, hash) in rows {
            guard let hash, !hash.isEmpty else {
                report.unhashed.append(stored)
                continue
            }
            do {
                local[try MediaFiles.localFileURL(for: stored).path, default: []]
                    .append((id, stored, hash))
            } catch {
                report.unreadable[stored] = MediaFiles.reason(error)
            }
        }
        let hashes = await MediaFiles.hashes(of: local.keys.sorted(), parallelism: parallelism,
                                             progress: progress)
        try Task.checkCancellation()
        for (path, result) in hashes {
            switch result {
            case .success(let current):
                for picture in local[path, default: []] {
                    if picture.hash.lowercased() == current {
                        report.verified += 1
                    } else {
                        report.modified.append(ModifiedPicture(
                            id: picture.id, path: picture.path,
                            storedHash: picture.hash, currentHash: current))
                    }
                }
            case .failure(let error):
                report.unreadable[path] = MediaFiles.reason(error)
            }
        }
        report.modified.sort { codePointLess($0.path, $1.path) }
        report.unhashed.sort(by: codePointLess)
        logger.info("""
            Verified picture hashes: \(report.verified) unchanged, \(report.modified.count) modified, \
            \(report.unhashed.count) without hash, \(report.unreadable.count) unreadable
            """)
        for picture in report.modified {
            logger.warning("Modified picture \(picture.id): \(picture.path)")
        }
        return report
    }
}
