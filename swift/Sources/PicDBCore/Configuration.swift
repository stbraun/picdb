// Application configuration: database parameters and log settings. Stored
// in the macOS settings (Settings.swift); the YAML format of the Python app
// (picdb/config.py) is only read to import an existing file once.

import Foundation
import Logging
import Yams

/// Database connection parameters.
public struct DatabaseParameters: Sendable, Equatable {
    public var name: String
    public var user: String
    /// nil falls back to PGPASSWORD, then ~/.pgpass, or connects without
    /// one (peer or trust auth).
    public var password: String?
    public var host: String
    public var port: Int

    public init(name: String, user: String, password: String? = nil,
                host: String = "127.0.0.1", port: Int = 5432) {
        self.name = name
        self.user = user
        self.password = password
        self.host = host
        self.port = port
    }

    /// Password to use for the connection, in libpq's order: configured
    /// value (Keychain), else PGPASSWORD, else the password file
    /// (PGPASSFILE or ~/.pgpass, see `PasswordFile`).
    public func effectivePassword(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String? {
        if let password, !password.isEmpty { return password }
        if let fromEnv = environment["PGPASSWORD"], !fromEnv.isEmpty { return fromEnv }
        return PasswordFile.path(environment: environment)
            .flatMap { PasswordFile.password(for: self, inFileAt: $0) }
    }
}

public struct AppConfiguration: Sendable, Equatable {
    public var database: DatabaseParameters
    /// Log file and level; see LogFile.swift.
    public var log: LogSettings

    public init(database: DatabaseParameters, log: LogSettings = LogSettings()) {
        self.database = database
        self.log = log
    }

    /// YAML files of the Python era, imported once (config.CONFIG_PATH order).
    public static var legacyPaths: [URL] {
        [URL(fileURLWithPath: "picdb_app.yaml"),
         FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".picdb/picdb_app.yaml")]
    }

    public enum Error: Swift.Error, CustomStringConvertible {
        case missingKey(String)
        case invalidDocument(URL?)
        case invalidValue(String, String)

        public var description: String {
            switch self {
            case .missingKey(let key): "Missing configuration key: \(key)"
            case .invalidDocument(let url): "Invalid configuration file: \(url?.path ?? "<bundled>")"
            case .invalidValue(let key, let value): "Invalid value for \(key): \(value)"
            }
        }
    }

    /// Parse a picdb_app.yaml document (`db:` and optional `log:` sections).
    public static func parse(_ yaml: String, source: URL? = nil) throws -> AppConfiguration {
        guard let root = try Yams.load(yaml: yaml) as? [String: Any],
              let db = root["db"] as? [String: Any] else {
            throw Error.invalidDocument(source)
        }
        guard let name = db["name"] as? String else { throw Error.missingKey("db.name") }
        guard let user = db["user"] as? String else { throw Error.missingKey("db.user") }
        guard let port = db["port"] as? Int else { throw Error.missingKey("db.port") }
        // As in Python, empty password or host means "not configured".
        let password = (db["passwd"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let host = (db["host"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "127.0.0.1"

        var configuration = AppConfiguration(
            database: DatabaseParameters(name: name, user: user, password: password,
                                         host: host, port: port))
        if let log = root["log"] as? [String: Any] {
            if let file = log["file"] as? String, !file.isEmpty {
                configuration.log.file = (file as NSString).expandingTildeInPath
            }
            if let name = log["level"] as? String {
                guard let level = Logger.Level(rawValue: name.lowercased()) else {
                    throw Error.invalidValue("log.level", name)
                }
                configuration.log.level = level
            }
        }
        return configuration
    }
}
