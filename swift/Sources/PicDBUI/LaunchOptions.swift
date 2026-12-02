// Command-line options of the app, as in picdb/app.py (--db, --user,
// --host, --port; the password comes from the settings or PGPASSWORD,
// never from the command line). Plus a debug snapshot for development.

import AppKit
import Foundation
import PicDBCore

public struct LaunchOptions: Equatable, Sendable {
    public var database: String?
    public var user: String?
    public var host: String?
    public var port: Int?
    /// Write a PNG of the main window to this path, then quit.
    public var snapshotPath: String?
    /// Seconds to wait before taking the snapshot.
    public var snapshotDelay: Double = 3
    /// Snapshot after these UI steps, e.g. "load,select".
    public var snapshotSteps: [String] = []

    public init(arguments: [String]) {
        var iterator = arguments.makeIterator()
        while let argument = iterator.next() {
            switch argument {
            case "--db": database = iterator.next()
            case "--user": user = iterator.next()
            case "--host": host = iterator.next()
            case "--port": port = iterator.next().flatMap(Int.init)
            case "--snapshot": snapshotPath = iterator.next()
            case "--snapshot-delay": snapshotDelay = iterator.next().flatMap(Double.init) ?? 3
            case "--snapshot-steps":
                snapshotSteps = (iterator.next() ?? "").split(separator: ",").map(String.init)
            default: break  // e.g. -NSDocumentRevisionsDebugMode from Xcode
            }
        }
    }

    /// The database options given, e.g. "--db npix --port 5433"; nil if none.
    public var databaseOverrides: String? {
        let given = [("--db", database), ("--user", user), ("--host", host),
                     ("--port", port.map(String.init))]
            .compactMap { option, value in value.map { "\(option) \($0)" } }
        return given.isEmpty ? nil : given.joined(separator: " ")
    }

    /// Configured parameters with command-line overrides applied.
    public func databaseParameters(from configuration: AppConfiguration) -> DatabaseParameters {
        var parameters = configuration.database
        if let database { parameters.name = database }
        if let user { parameters.user = user }
        if let host { parameters.host = host }
        if let port { parameters.port = port }
        return parameters
    }
}

/// Saves the key window's content, including AppKit views, as PNG. Works
/// in-process, so it needs no screen-recording permission.
@MainActor
public enum WindowSnapshot {
    public static func write(to path: String) -> Bool {
        guard let window = NSApplication.shared.windows.first(where: \.isVisible),
              // An open sheet is what the steps asked for.
              let view = (window.attachedSheet ?? window).contentView,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            return false
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        if let sheet = window.attachedSheet { window.endSheet(sheet) }  // blocks quitting
        guard let data = bitmap.representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: URL(fileURLWithPath: path))) != nil
    }
}
