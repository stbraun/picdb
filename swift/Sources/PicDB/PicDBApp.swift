// PicDB for macOS. Options as in picdb/app.py:
//   PicDB [--db NAME] [--user USER] [--host HOST] [--port PORT]
// Development: --snapshot FILE.png [--snapshot-delay SECONDS]
//              [--snapshot-steps tab:groups,load,select]

import AppKit
import Logging
import PicDBCore
import PicDBUI
import SwiftUI

@main
struct PicDBApp: App {
    @State private var app: AppModel?
    @State private var startupError: String?
    private let options = LaunchOptions(arguments: Array(CommandLine.arguments.dropFirst()))

    init() {
        // Started from Terminal or `swift run`, the process is not a regular
        // foreground app yet.
        NSApplication.shared.setActivationPolicy(.regular)
        Self.useAppIconWhenUnbundled()
        if options.snapshotPath != nil {
            // cacheDisplay draws no window background; light text would vanish.
            NSApplication.shared.appearance = NSAppearance(named: .aqua)
        }
        do {
            let configuration = try AppConfiguration.load()
            // Before any Logger is created (AppModel's repository has one).
            PicDBLogging.bootstrap(configuration.log)
            let parameters = options.databaseParameters(from: configuration)
            Logger(label: "picdb").info(
                "PicDB \(PicDBVersion.current) started: database \(parameters.name) on \(parameters.host):\(parameters.port)")
            _app = State(initialValue: AppModel(parameters: parameters))
        } catch {
            PicDBLogging.bootstrap(LogSettings())
            Logger(label: "picdb").error("Cannot read the configuration: \(error)")
            _startupError = State(initialValue: String(describing: error))
        }
    }

    var body: some Scene {
        WindowGroup("PicDB") {
            Group {
                if let app {
                    ContentView(app: app, automation: options.snapshotSteps)
                        .task { await app.start() }
                } else {
                    ContentUnavailableView("Cannot read the configuration",
                                           systemImage: "exclamationmark.triangle",
                                           description: Text(startupError ?? ""))
                        .frame(minWidth: 500, minHeight: 300)
                }
            }
            .task { await snapshotIfRequested() }
            .onAppear { NSApplication.shared.activate() }
        }
        .commands {
            CommandGroup(replacing: .newItem) {}  // a single window
        }
    }

    /// PicDB.app shows resrc/Icon.icns (the Python app's icon) through its
    /// Info.plist. `swift run` starts a bare executable without that bundle,
    /// so the Dock would show a generic icon; take it from the repository
    /// instead (unbundled runs only happen from a source checkout).
    private static func useAppIconWhenUnbundled() {
        guard Bundle.main.bundleURL.pathExtension != "app" else { return }
        let icon = URL(fileURLWithPath: #filePath)  // swift/Sources/PicDB/PicDBApp.swift
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("resrc/Icon.icns")
        if let image = NSImage(contentsOf: icon) {
            NSApplication.shared.applicationIconImage = image
        }
    }

    @MainActor
    private func snapshotIfRequested() async {
        guard let path = options.snapshotPath else { return }
        try? await Task.sleep(for: .seconds(options.snapshotDelay))
        let written = WindowSnapshot.write(to: path)
        print(written ? "snapshot written to \(path)" : "snapshot failed")
        app?.stop()
        NSApplication.shared.terminate(nil)
    }
}

