// Analyzing the files of many pictures (faces, content).

import Foundation
import PostgresNIO

public struct ScanReport: Sendable, Equatable {
    /// Number of pictures analyzed now (not up to date before).
    public var scanned = 0
    /// Path and reason of files that could not be analyzed.
    public var skipped: [String: String] = [:]
    public init() {}
}

private enum ScanOutcome: Sendable { case current, scanned, failed(String) }

extension Repository {
    /// Analyze local images in parallel and save each result at once, so an
    /// interrupted scan continues where it stopped. Files whose stamp is the
    /// `known` one are up to date; videos and web addresses are left out.
    ///
    /// - Throws: `CancellationError` when the task is cancelled, and errors
    ///   of `save` (the database). Errors of single files are reported.
    func scan<Value: Sendable>(
        _ pictures: [(id: Int, path: String)], known stamps: [Int: String], parallelism: Int,
        analyze: @escaping @Sendable (URL) async throws -> Value,
        save: @escaping @Sendable (Value, Int, String) async throws -> Void,
        progress: @escaping @Sendable (Int, Int) async -> Void
    ) async throws -> ScanReport {
        let targets = pictures.filter { FaceRecognition.canSearch($0.path) }
        var report = ScanReport()
        let step = max(1, targets.count / 200)
        var done = 0
        try await withThrowingTaskGroup(of: (String, ScanOutcome).self) { group in
            var remaining = targets.makeIterator()
            func add(_ target: (id: Int, path: String)) {
                group.addTask {
                    (target.path, try await scanFile(target.id, target.path, known: stamps[target.id],
                                                     analyze: analyze, save: save))
                }
            }
            for _ in 0..<max(1, parallelism) {
                guard let next = remaining.next() else { break }
                add(next)
            }
            while let (path, outcome) = try await group.next() {
                switch outcome {
                case .current: break
                case .scanned: report.scanned += 1
                case .failed(let reason): report.skipped[path] = reason
                }
                done += 1
                if done % step == 0 { await progress(done, targets.count) }
                if let next = remaining.next() { add(next) }
            }
        }
        return report
    }

    private func scanFile<Value: Sendable>(
        _ id: Int, _ path: String, known: String?,
        analyze: @Sendable (URL) async throws -> Value,
        save: @Sendable (Value, Int, String) async throws -> Void
    ) async throws -> ScanOutcome {
        try Task.checkCancellation()
        let value: Value
        let stamp: String
        do {
            let url = try MediaFiles.localFileURL(for: path)
            stamp = try FaceRecognition.stamp(of: url)
            if known == stamp { return .current }
            value = try await analyze(url)
        } catch {
            try Task.checkCancellation()
            if let error = error as? ImageLoading.Error { return .failed(error.description) }
            return .failed(MediaFiles.reason(error))
        }
        try Task.checkCancellation()
        do {
            try await save(value, id, stamp)
        } catch PicDBError.unknownEntity {
            return .failed("deleted meanwhile")
        }
        return .scanned
    }
}
