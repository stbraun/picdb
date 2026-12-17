import Foundation
import Logging
import Testing
@testable import PicDBCore

/// Passwords in memory instead of the Keychain.
final class MemoryPasswords: PasswordStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]

    func password(for database: DatabaseParameters) -> String? {
        lock.withLock { values[Self.account(database)] }
    }

    func setPassword(_ password: String?, for database: DatabaseParameters) throws {
        lock.withLock {
            values[Self.account(database)] = password.flatMap { $0.isEmpty ? nil : $0 }
        }
    }
}

/// One fixed defaults suite (cfprefsd keeps an empty file per suite name),
/// so the tests run one after the other and clear it each time.
@Suite(.serialized) final class SettingsTests {
    let suite = "io.github.stbraun.picdb.tests"
    let defaults: UserDefaults
    let passwords = MemoryPasswords()
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("picdb-settings-\(UUID().uuidString)")

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private func load(_ legacy: [URL] = []) throws -> AppConfiguration {
        try AppSettings.load(defaults: defaults, passwords: passwords, legacyFiles: legacy)
    }

    @Test func nothingStoredGivesInitialSettings() throws {
        #expect(try load([folder.appendingPathComponent("absent.yaml")]) == AppSettings.initial)
        #expect(!AppSettings.exist(defaults: defaults))
    }

    @Test func saveAndLoadRoundTrip() throws {
        let configuration = AppConfiguration(
            database: DatabaseParameters(name: "npix", user: "u", password: "secret",
                                         host: "db.local", port: 5433),
            log: LogSettings(file: "/tmp/picdb.log", level: .debug))
        try AppSettings.save(configuration, defaults: defaults, passwords: passwords)
        #expect(AppSettings.exist(defaults: defaults))
        #expect(try load() == configuration)

        // An empty password removes the stored one.
        var withoutPassword = configuration
        withoutPassword.database.password = ""
        try AppSettings.save(withoutPassword, defaults: defaults, passwords: passwords)
        #expect(try load().database.password == nil)
    }

    @Test func savingTheLogKeepsTheDatabase() throws {
        let stored = AppConfiguration(
            database: DatabaseParameters(name: "npix", user: "u", password: "secret",
                                         host: "db.local", port: 5433),
            log: LogSettings(file: "/tmp/picdb.log", level: .info))
        try AppSettings.save(stored, defaults: defaults, passwords: passwords)
        let log = LogSettings(file: "/tmp/other.log", level: .debug)
        try AppSettings.saveLog(log, defaults: defaults, passwords: passwords, legacyFiles: [])
        #expect(try load() == AppConfiguration(database: stored.database, log: log))
    }

    @Test func savingTheLogFirstStoresTheSettingsInUse() throws {
        let log = LogSettings(file: "/tmp/other.log", level: .debug)
        try AppSettings.saveLog(log, defaults: defaults, passwords: passwords, legacyFiles: [])
        #expect(AppSettings.exist(defaults: defaults))
        #expect(try load() == AppConfiguration(database: AppSettings.initial.database, log: log))
    }

    @Test func changesNameOldAndNewValuesButNoPassword() {
        let old = AppConfiguration(
            database: DatabaseParameters(name: "npix", user: "u", password: "secret",
                                         host: "127.0.0.1", port: 5432),
            log: LogSettings(file: "/tmp/picdb.log", level: .info))
        var new = old
        new.database.name = "mypics"
        new.database.password = "other"
        new.log.level = .debug
        let changes = AppSettings.changes(from: old, to: new)
        #expect(changes == ["database npix → mypics", "password changed", "log level info → debug"])
        #expect(AppSettings.changes(from: old, to: old).isEmpty)

        new.database.password = ""
        #expect(AppSettings.changes(from: old, to: new).contains("password removed"))
        let first = AppSettings.changes(from: nil, to: old)
        #expect(first.contains("database npix") && first.contains("password set"))
        #expect(!(first + changes).joined().contains("secret"))
        #expect(!changes.joined().contains("other"))
    }

    @Test func fileDeletionIsConfirmedUnlessTurnedOff() {
        #expect(AppSettings.confirmsFileDeletion(defaults: defaults))
        AppSettings.setConfirmsFileDeletion(false, defaults: defaults)
        #expect(!AppSettings.confirmsFileDeletion(defaults: defaults))
        AppSettings.setConfirmsFileDeletion(true, defaults: defaults)
        #expect(AppSettings.confirmsFileDeletion(defaults: defaults))
    }

    @Test func importTagIsKeptPerDatabase() {
        let npix = DatabaseParameters(name: "npix", user: "u")
        let pictest = DatabaseParameters(name: "pictest", user: "u")
        #expect(AppSettings.importTagID(for: npix, defaults: defaults) == nil)
        AppSettings.setImportTagID(42, for: npix, defaults: defaults)
        #expect(AppSettings.importTagID(for: npix, defaults: defaults) == 42)
        #expect(AppSettings.importTagID(for: pictest, defaults: defaults) == nil)
        AppSettings.setImportTagID(nil, for: npix, defaults: defaults)
        #expect(AppSettings.importTagID(for: npix, defaults: defaults) == nil)
    }

    @Test func legacyFileIsImportedOnce() throws {
        let file = folder.appendingPathComponent("picdb_app.yaml")
        try """
            db: {user: sb, name: mypics, port: 5432, passwd: pw}
            log: {level: warning}
            """.write(to: file, atomically: true, encoding: .utf8)
        let imported = try load([file])
        #expect(imported.database.name == "mypics")
        #expect(imported.database.password == "pw")
        #expect(imported.log.level == .warning)

        // Stored now: later edits of the file do not matter any more.
        try "db: {user: x, name: other, port: 1}".write(to: file, atomically: true,
                                                         encoding: .utf8)
        #expect(try load([file]) == imported)
    }

    @Test func passwordsAreKeptPerDatabase() throws {
        let a = DatabaseParameters(name: "a", user: "u")
        let b = DatabaseParameters(name: "b", user: "u")
        try passwords.setPassword("pa", for: a)
        #expect(passwords.password(for: a) == "pa")
        #expect(passwords.password(for: b) == nil)
    }
}
