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

        // Hash with bounded parallelism; results come back in any order.
        var hashes: [String: Result<String, Error>] = [:]
        try await withThrowingTaskGroup(of: (String, Result<String, Error>).self) { group in
            var next = candidates.makeIterator()
            func submit() {
                guard let path = next.next() else { return }
                group.addTask(priority: .userInitiated) {
                    (path, Result { try MediaFiles.hash(contentsOf: path) })
                }
            }
            for _ in 0..<max(1, parallelism) { submit() }
            while let (path, hash) = try await group.next() {
                hashes[path] = hash
                await progress(hashes.count, candidates.count)
                submit()
            }
        }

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
                report.unreadable[path] = String(describing: error)
                logger.warning("Unreadable file not imported: \(path) (\(error))")
            case nil:
                break
            }
        }
        return report
    }
}
