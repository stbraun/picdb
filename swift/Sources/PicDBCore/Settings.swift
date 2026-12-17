// Settings in the macOS defaults domain of PicDB.app, the password in the
// Keychain. The app edits them in its Settings window; picdb-tool and the
// development tools read the same domain. A YAML file of the Python era
// (~/.picdb/picdb_app.yaml) is imported once, when no settings exist yet.
// Every change is logged (info), the password only as changed.

import Foundation
import Logging
import Security

public enum AppSettings {
    /// PicDB.app's bundle identifier, also used by `swift run` and the tools.
    public static let domain = "io.github.stbraun.picdb"

    /// Defaults of `domain`. Inside PicDB.app that is `.standard`; other
    /// processes (`swift run`, picdb-tool) open it as a suite.
    public static var defaults: UserDefaults {
        Bundle.main.bundleIdentifier == domain
            ? .standard : UserDefaults(suiteName: domain) ?? .standard
    }

    static let logger = Logger(label: "picdb.settings")

    /// Used when nothing is stored and there is no file to import.
    public static var initial: AppConfiguration {
        AppConfiguration(database: DatabaseParameters(name: "pictest", user: NSUserName()))
    }

    enum Key {
        static let name = "database.name"
        static let user = "database.user"
        static let host = "database.host"
        static let port = "database.port"
        static let logFile = "log.file"
        static let logLevel = "log.level"
    }

    /// Defaults key of `confirmsFileDeletion`, for `@AppStorage`.
    public static let confirmFileDeletionKey = "confirm.fileDeletion"

    /// Whether PicDB asks once more before it moves files to the Trash.
    /// On unless turned off in Settings; takes effect at once, without
    /// Save and Reconnect.
    public static func confirmsFileDeletion(defaults: UserDefaults = defaults) -> Bool {
        defaults.object(forKey: confirmFileDeletionKey) as? Bool ?? true
    }

    public static func setConfirmsFileDeletion(_ value: Bool,
                                               defaults: UserDefaults = defaults) {
        let old = confirmsFileDeletion(defaults: defaults)
        defaults.set(value, forKey: confirmFileDeletionKey)
        if old != value {
            logger.info("Settings changed: ask before moving files to the Trash \(old) → \(value)")
        }
    }

    /// Defaults key of the import tag of `database`: tag ids belong to one
    /// database, so each database has its own.
    static func importTagKey(_ database: DatabaseParameters) -> String {
        "import.tag.\(database.account)"
    }

    /// Id of the tag that newly imported pictures of `database` get, if any.
    /// Takes effect at once, without Save and Reconnect.
    public static func importTagID(for database: DatabaseParameters,
                                   defaults: UserDefaults = defaults) -> Int? {
        defaults.object(forKey: importTagKey(database)) as? Int
    }

    /// nil removes the import tag of `database`. `tagName` (e.g. its path)
    /// goes into the log.
    public static func setImportTagID(_ tagID: Int?, for database: DatabaseParameters,
                                      tagName: String? = nil,
                                      defaults: UserDefaults = defaults) {
        let old = importTagID(for: database, defaults: defaults)
        if old != tagID {
            let new = tagID.map { id in tagName.map { "\(id) (\($0))" } ?? String(id) } ?? "none"
            logger.info("""
                Settings changed: import tag of \(database.account) \
                \(old.map(String.init) ?? "none") → \(new)
                """)
        }
        if let tagID {
            defaults.set(tagID, forKey: importTagKey(database))
        } else {
            defaults.removeObject(forKey: importTagKey(database))
        }
    }

    /// Stored settings; on first use, the first existing legacy YAML file
    /// (imported and stored), else `initial`.
    public static func load(defaults: UserDefaults = defaults,
                            passwords: PasswordStore = KeychainPasswords(),
                            legacyFiles: [URL] = AppConfiguration.legacyPaths) throws
        -> AppConfiguration {
        if let stored = read(defaults: defaults, passwords: passwords) { return stored }
        for url in legacyFiles where FileManager.default.fileExists(atPath: url.path) {
            let imported = try AppConfiguration.parse(String(contentsOf: url, encoding: .utf8),
                                                      source: url)
            logger.info("Settings imported from \(url.path)")
            try save(imported, defaults: defaults, passwords: passwords)
            return imported
        }
        return initial
    }

    /// Whether settings were stored (or imported) before.
    public static func exist(defaults: UserDefaults = defaults) -> Bool {
        defaults.string(forKey: Key.name) != nil
    }

    static func read(defaults: UserDefaults, passwords: PasswordStore) -> AppConfiguration? {
        guard let name = defaults.string(forKey: Key.name) else { return nil }
        var database = DatabaseParameters(
            name: name,
            user: defaults.string(forKey: Key.user) ?? NSUserName(),
            host: defaults.string(forKey: Key.host).flatMap { $0.isEmpty ? nil : $0 }
                ?? "127.0.0.1",
            port: defaults.object(forKey: Key.port) as? Int ?? 5432)
        database.password = passwords.password(for: database)
        var log = LogSettings()
        if let file = defaults.string(forKey: Key.logFile), !file.isEmpty {
            log.file = (file as NSString).expandingTildeInPath
        }
        if let level = defaults.string(forKey: Key.logLevel).flatMap({ Logger.Level(rawValue: $0) }) {
            log.level = level
        }
        return AppConfiguration(database: database, log: log)
    }

    /// Store `configuration`; an empty or nil password removes the stored one.
    public static func save(_ configuration: AppConfiguration,
                            defaults: UserDefaults = defaults,
                            passwords: PasswordStore = KeychainPasswords()) throws {
        let old = read(defaults: defaults, passwords: passwords)
        let database = configuration.database
        defaults.set(database.name, forKey: Key.name)
        defaults.set(database.user, forKey: Key.user)
        defaults.set(database.host, forKey: Key.host)
        defaults.set(database.port, forKey: Key.port)
        defaults.set(configuration.log.file, forKey: Key.logFile)
        defaults.set(configuration.log.level.rawValue, forKey: Key.logLevel)
        try passwords.setPassword(database.password, for: database)
        logChanges(from: old, to: configuration)
    }

    /// Store only the log settings; the stored database settings and the
    /// password stay as they are. With nothing stored yet, the settings in
    /// use (`load`) are stored with the new log settings.
    public static func saveLog(_ log: LogSettings,
                               defaults: UserDefaults = defaults,
                               passwords: PasswordStore = KeychainPasswords(),
                               legacyFiles: [URL] = AppConfiguration.legacyPaths) throws {
        guard exist(defaults: defaults) else {
            var configuration = try load(defaults: defaults, passwords: passwords,
                                         legacyFiles: legacyFiles)
            configuration.log = log
            try save(configuration, defaults: defaults, passwords: passwords)
            return
        }
        let old = read(defaults: defaults, passwords: passwords)
        defaults.set(log.file, forKey: Key.logFile)
        defaults.set(log.level.rawValue, forKey: Key.logLevel)
        if let old {
            logChanges(from: old, to: AppConfiguration(database: old.database, log: log))
        }
    }

    private static func logChanges(from old: AppConfiguration?, to new: AppConfiguration) {
        let changes = changes(from: old, to: new)
        guard !changes.isEmpty else { return }
        logger.info("Settings \(old == nil ? "stored" : "changed"): \(changes.joined(separator: "; "))")
    }

    /// What differs between stored settings and new ones, e.g.
    /// "database npix → mypics"; with nothing stored before, every value.
    /// The password appears only as set, changed or removed.
    static func changes(from old: AppConfiguration?, to new: AppConfiguration) -> [String] {
        func value<T: Equatable>(_ name: String, _ path: KeyPath<AppConfiguration, T>,
                                 _ text: (T) -> String) -> String? {
            guard let old else { return "\(name) \(text(new[keyPath: path]))" }
            let before = old[keyPath: path], after = new[keyPath: path]
            return before == after ? nil : "\(name) \(text(before)) → \(text(after))"
        }
        let passwordBefore = old?.database.password.flatMap { $0.isEmpty ? nil : $0 }
        let passwordAfter = new.database.password.flatMap { $0.isEmpty ? nil : $0 }
        let password: String? = switch (passwordBefore, passwordAfter) {
        case (nil, nil): nil
        case (nil, _): "password set"
        case (_, nil): "password removed"
        case let (before, after): before == after ? nil : "password changed"
        }
        return [
            value("database", \.database.name) { $0 },
            value("user", \.database.user) { $0 },
            value("host", \.database.host) { $0 },
            value("port", \.database.port) { String($0) },
            password,
            value("log file", \.log.file) { $0 },
            value("log level", \.log.level) { $0.rawValue },
        ].compactMap { $0 }
    }
}

/// Where database passwords are kept, per user, host, port and database.
public protocol PasswordStore: Sendable {
    func password(for database: DatabaseParameters) -> String?
    /// nil or "" removes the password.
    func setPassword(_ password: String?, for database: DatabaseParameters) throws
}

extension PasswordStore {
    static func account(_ database: DatabaseParameters) -> String { database.account }
}

extension DatabaseParameters {
    /// "user@host:port/name": keys settings that belong to one database.
    var account: String { "\(user)@\(host):\(port)/\(name)" }
}

/// Generic passwords in the login keychain, service `AppSettings.domain`.
public struct KeychainPasswords: PasswordStore {
    public struct Failure: Error, CustomStringConvertible {
        public let status: OSStatus
        public var description: String {
            "Keychain error \(status): "
                + ((SecCopyErrorMessageString(status, nil) as String?) ?? "unknown")
        }
    }

    public init() {}

    private func query(_ database: DatabaseParameters) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: AppSettings.domain,
         kSecAttrAccount as String: Self.account(database)]
    }

    public func password(for database: DatabaseParameters) -> String? {
        var query = query(database)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func setPassword(_ password: String?, for database: DatabaseParameters) throws {
        let query = query(database)
        guard let password, !password.isEmpty else {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw Failure(status: status)
            }
            return
        }
        let data = Data(password.utf8)
        var status = SecItemUpdate(query as CFDictionary,
                                   [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrLabel as String] = "PicDB database \(Self.account(database))"
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }
}
