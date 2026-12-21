// Log file of the Swift app (Python: config_log.yaml with a rotating file
// handler on ~/.picdb/picdb.log and warnings on the console).
//
// - File: ~/.picdb/picdb_swift.log by default, rotated at 10 MB with three
//   backups (.1 to .3), like Python's RotatingFileHandler. While the Python
//   app is still in use it keeps picdb.log, so the apps never rotate each
//   other's file.
// - Console: warnings and errors to stderr.
// - Settings: log file and level (trace, debug, info, notice, warning,
//   error, critical) in the app's Settings window; see Settings.swift.
// - Line format as in Python:
//   time label LEVEL file function:line - message

import Foundation
import Logging

/// Log settings from the configuration file.
public struct LogSettings: Sendable, Equatable {
    public var file: String
    public var level: Logger.Level

    public static let defaultFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".picdb/picdb_swift.log").path

    public init(file: String = LogSettings.defaultFile, level: Logger.Level = .info) {
        self.file = file
        self.level = level
    }
}

/// An append-only log file with size-based rotation. Thread-safe.
public final class RotatingLogFile: @unchecked Sendable {
    public let path: String
    public let maxBytes: UInt64
    public let backupCount: Int
    private let lock = NSLock()
    private var handle: FileHandle?

    public init(path: String, maxBytes: UInt64 = 10_000_000, backupCount: Int = 3) {
        self.path = path
        self.maxBytes = maxBytes
        self.backupCount = backupCount
    }

    deinit { try? handle?.close() }

    public func write(_ line: String) {
        let data = Data((line + "\n").utf8)
        lock.lock()
        defer { lock.unlock() }
        do {
            let handle = try openHandle()
            if try handle.offset() + UInt64(data.count) > maxBytes, try handle.offset() > 0 {
                try rotate()
                try openHandle().write(contentsOf: data)
            } else {
                try handle.write(contentsOf: data)
            }
        } catch {
            // Logging must never take the app down; report once on stderr.
            FileHandle.standardError.write(Data("log file \(path): \(error)\n".utf8))
        }
    }

    private func openHandle() throws -> FileHandle {
        if let handle { return handle }
        let manager = FileManager.default
        // Only the user may read the log: it names files, persons and
        // databases. New folders are private, too; an existing folder is
        // left alone (it may have been chosen on purpose).
        try manager.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                    withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        if !manager.fileExists(atPath: path) {
            manager.createFile(atPath: path, contents: nil,
                               attributes: [.posixPermissions: 0o600])
        }
        // Files of earlier versions were readable by everyone.
        for file in [path] + (1...max(backupCount, 1)).map({ "\(path).\($0)" })
            where manager.fileExists(atPath: file) {
            try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file)
        }
        let opened = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
        try opened.seekToEnd()
        handle = opened
        return opened
    }

    /// picdb_swift.log -> .1 -> .2 -> .3 (the oldest is dropped).
    private func rotate() throws {
        try handle?.close()
        handle = nil
        let manager = FileManager.default
        if backupCount > 0 {
            try? manager.removeItem(atPath: "\(path).\(backupCount)")
            for index in stride(from: backupCount - 1, through: 1, by: -1)
                where manager.fileExists(atPath: "\(path).\(index)") {
                try manager.moveItem(atPath: "\(path).\(index)", toPath: "\(path).\(index + 1)")
            }
            try manager.moveItem(atPath: path, toPath: "\(path).1")
        } else {
            try manager.removeItem(atPath: path)
        }
    }
}

/// swift-log handler writing to the log file (from `fileLevel`) and to
/// stderr (warnings and up).
public struct PicDBLogHandler: LogHandler {
    public let label: String
    public let file: RotatingLogFile
    public var fileLevel: Logger.Level
    public var consoleLevel: Logger.Level = .warning
    public var metadata: Logger.Metadata = [:]

    public init(label: String, file: RotatingLogFile, fileLevel: Logger.Level) {
        self.label = label
        self.file = file
        self.fileLevel = fileLevel
    }

    /// The most verbose of both outputs; swift-log filters by it first.
    public var logLevel: Logger.Level {
        get { min(fileLevel, consoleLevel) }
        set { fileLevel = newValue }
    }

    public subscript(metadataKey key: String) -> Logger.Metadata.Value? {
        get { metadata[key] }
        set { metadata[key] = newValue }
    }

    public func log(event: LogEvent) {
        let line = Self.format(event, label: label, metadata: metadata)
        if event.level >= fileLevel { file.write(line) }
        if event.level >= consoleLevel {
            FileHandle.standardError.write(Data((line + "\n").utf8))
        }
    }

    /// Local time, like Python's asctime: 2026-11-29 10:12:19.406
    private static let timestamp = Date.ISO8601FormatStyle(
        dateSeparator: .dash, dateTimeSeparator: .space, timeZone: .current
    ).year().month().day().time(includingFractionalSeconds: true)

    static func format(_ event: LogEvent, label: String, metadata: Logger.Metadata,
                       date: Date = Date()) -> String {
        let fileName = (event.file as NSString).lastPathComponent
        var all = metadata
        all.merge(event.metadata ?? [:]) { _, new in new }
        let details = all.isEmpty ? ""
            : " " + all.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        let error = event.error.map { " error=\($0)" } ?? ""
        return "\(date.formatted(timestamp)) \(label) \(event.level.rawValue.uppercased()) "
            + "\(fileName) \(event.function):\(event.line) - \(event.message)\(details)\(error)"
    }
}

public enum PicDBLogging {
    /// Route all loggers (`Logger(label:)`) to the log file and stderr. Call
    /// once, before the first logger is created (swift-log allows a single
    /// bootstrap per process).
    public static func bootstrap(_ settings: LogSettings) {
        let file = RotatingLogFile(path: settings.file)
        LoggingSystem.bootstrap { label in
            PicDBLogHandler(label: label, file: file, fileLevel: settings.level)
        }
    }
}
