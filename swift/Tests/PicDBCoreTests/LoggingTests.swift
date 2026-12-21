import Foundation
import Logging
import Testing
@testable import PicDBCore

@Suite final class LoggingTests {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("picdb-log-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    private func contents(_ path: String) -> String {
        (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
    }

    @Test func logSectionIsOptional() throws {
        let plain = try AppConfiguration.parse("db: {user: sb, name: pictest, port: 5432}")
        #expect(plain.log == LogSettings())
        #expect(plain.log.file.hasSuffix("/.picdb/picdb_swift.log"))
        let configured = try AppConfiguration.parse("""
            db: {user: sb, name: pictest, port: 5432}
            log: {file: ~/logs/picdb.log, level: DEBUG}
            """)
        #expect(configured.log.level == .debug)
        #expect(configured.log.file == NSHomeDirectory() + "/logs/picdb.log")
        #expect(throws: AppConfiguration.Error.self) {
            try AppConfiguration.parse("""
                db: {user: sb, name: pictest, port: 5432}
                log: {level: chatty}
                """)
        }
    }

    @Test func fileRotatesLikePythonsRotatingFileHandler() {
        let path = folder.appendingPathComponent("sub/test.log").path  // folder is created
        let file = RotatingLogFile(path: path, maxBytes: 100, backupCount: 2)
        for index in 0..<12 { file.write("line \(index) " + String(repeating: "x", count: 20)) }
        let manager = FileManager.default
        #expect(manager.fileExists(atPath: path))
        #expect(manager.fileExists(atPath: path + ".1"))
        #expect(manager.fileExists(atPath: path + ".2"))
        #expect(!manager.fileExists(atPath: path + ".3"))       // only two backups
        #expect(contents(path).contains("line 11"))             // newest in the live file
        #expect(!contents(path + ".2").contains("line 0 "))     // oldest dropped
        for suffix in ["", ".1", ".2"] {
            #expect(contents(path + suffix).utf8.count <= 100)
        }
    }

    @Test func onlyTheUserMayReadTheLog() throws {
        let manager = FileManager.default
        func permissions(_ path: String) throws -> Int {
            try #require(manager.attributesOfItem(atPath: path)[.posixPermissions] as? Int)
        }
        let path = folder.appendingPathComponent("private/new.log").path
        RotatingLogFile(path: path).write("line")
        #expect(try permissions(path) == 0o600)
        #expect(try permissions((path as NSString).deletingLastPathComponent) == 0o700)

        // Files of earlier versions are tightened when the log opens.
        let old = folder.appendingPathComponent("old.log").path
        for file in [old, old + ".1"] {
            manager.createFile(atPath: file, contents: Data("x\n".utf8),
                               attributes: [.posixPermissions: 0o644])
        }
        RotatingLogFile(path: old).write("line")
        #expect(try permissions(old) == 0o600)
        #expect(try permissions(old + ".1") == 0o600)
    }

    @Test func handlerWritesFromItsLevelInPythonFormat() {
        let path = folder.appendingPathComponent("handler.log").path
        let file = RotatingLogFile(path: path)
        var logger = Logger(label: "picdb.db") { label in
            PicDBLogHandler(label: label, file: file, fileLevel: .info)
        }
        logger[metadataKey: "db"] = "pictest"
        logger.debug("not written")
        logger.info("saved tag", metadata: ["id": "7"])
        let text = contents(path)
        #expect(!text.contains("not written"))
        let line = text.split(separator: "\n").first.map(String.init) ?? ""
        // time label LEVEL file function:line - message metadata
        #expect(line.range(of: #"^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3}"#,
                           options: .regularExpression) != nil)
        #expect(line.contains(" picdb.db INFO LoggingTests.swift "))
        #expect(line.contains(" - saved tag db=pictest id=7"))
    }
}
