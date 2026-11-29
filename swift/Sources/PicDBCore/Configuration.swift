// Application configuration, mirroring picdb/config.py and
// DBParameters.from_configuration in picdb/persistence.py.

import Foundation
import Logging
import Yams

/// Database connection parameters.
public struct DatabaseParameters: Sendable, Equatable {
    public var name: String
    public var user: String
    /// nil falls back to PGPASSWORD, or connects without one (trust auth).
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

    /// Password to use for the connection: configured value, else PGPASSWORD.
    public func effectivePassword(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String? {
        if let password, !password.isEmpty { return password }
        if let fromEnv = environment["PGPASSWORD"], !fromEnv.isEmpty { return fromEnv }
        return nil
    }
}

/// Subset of config_app.yaml used by the Swift port.
public struct AppConfiguration: Sendable, Equatable {
    public var database: DatabaseParameters
    public var cacheSizes: CacheSizes
    /// Optional `log:` section (`file`, `level`); see LogFile.swift.
    public var log = LogSettings()

    public struct CacheSizes: Sendable, Equatable {
        public var tags = 1000
        public var pictures = 50000
        public var groups = 1000
    }

    /// Same search order as config.CONFIG_PATH; the bundled default comes last.
    public static var searchPaths: [URL] {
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

    /// Load the first existing file from `searchPaths`, else the bundled default.
    public static func load(searchPaths: [URL] = searchPaths) throws -> AppConfiguration {
        for url in searchPaths where FileManager.default.fileExists(atPath: url.path) {
            return try parse(String(contentsOf: url, encoding: .utf8), source: url)
        }
        guard let url = bundledDefault else { throw Error.invalidDocument(nil) }
        return try parse(String(contentsOf: url, encoding: .utf8), source: nil)
    }

    /// The default shipped with the app: Contents/Resources of PicDB.app
    /// (copied there by build_app.sh), else SwiftPM's resource bundle for
    /// `swift run` and tests. The app must not rely on Bundle.module: that
    /// bundle would have to sit at the top level of PicDB.app, which code
    /// signing rejects, and the accessor crashes when it is missing.
    static var bundledDefault: URL? {
        Bundle.main.url(forResource: "config_app", withExtension: "yaml")
            ?? Bundle.module.url(forResource: "config_app", withExtension: "yaml")
    }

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

        var sizes = CacheSizes()
        if let cache = root["cache"] as? [String: Any] {
            sizes.tags = cache["tags"] as? Int ?? sizes.tags
            sizes.pictures = cache["pictures"] as? Int ?? sizes.pictures
            sizes.groups = cache["groups"] as? Int ?? sizes.groups
        }
        var configuration = AppConfiguration(
            database: DatabaseParameters(name: name, user: user, password: password,
                                         host: host, port: port),
            cacheSizes: sizes)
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
