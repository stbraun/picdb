// Test fixtures in pictest that can run in parallel.
//
// Each test gets a unique prefix (UT_<8 hex>_) for every identifier it
// creates and deletes only rows with that prefix afterwards. Suites in
// different test targets run at the same time, so the global
// test/cleardb.sql (all UT_ rows) must only run after the whole test run
// (make test does that).

import Foundation
import PicDBCore

public struct TestDatabase: Sendable {
    public static let parameters = DatabaseParameters(name: "pictest", user: "sb")

    /// Identifier prefix of this test's fixtures, e.g. "UT_1a2b3c4d_".
    public let prefix: String

    public init() {
        prefix = "UT_" + UUID().uuidString.prefix(8).lowercased() + "_"
    }

    /// A unique identifier with this test's prefix.
    public func name(_ kind: String) -> String {
        prefix + kind + "_" + UUID().uuidString.prefix(8).lowercased()
    }

    /// Delete this test's pictures, tags and groups (assignments cascade).
    /// Synchronous, for use in `deinit`. Refuses anything but pictest.
    public func clear() {
        precondition(Self.parameters.name == "pictest")
        let sql = """
            DELETE FROM pictures WHERE starts_with(identifier, :'prefix');
            DELETE FROM tags WHERE starts_with(identifier, :'prefix');
            DELETE FROM groups WHERE starts_with(identifier, :'prefix');
            DELETE FROM persons WHERE starts_with(identifier, :'prefix');
            """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["psql", "-q", "-U", Self.parameters.user, "-d", Self.parameters.name,
                             "-p", String(Self.parameters.port), "-v", "prefix=\(prefix)"]
        let input = Pipe()
        process.standardInput = input
        process.standardOutput = FileHandle.nullDevice
        do {
            try process.run()
            input.fileHandleForWriting.write(Data(sql.utf8))
            try input.fileHandleForWriting.close()
            process.waitUntilExit()
        } catch {
            print("TestDatabase.clear failed: \(error)")
        }
    }
}
