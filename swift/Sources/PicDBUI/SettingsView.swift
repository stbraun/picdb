// PicDB > Settings… (⌘,): database connection, log file, the tag for
// imported pictures and the question before files go to the Trash. Stored with AppSettings (defaults domain,
// password in the Keychain). Save stores the settings that are not about the
// database (log, Trash question) without reconnecting; Save and Reconnect is
// only for a changed database. The import tag applies at once.

import AppKit
import Logging
import PicDBCore
import SwiftUI

public struct SettingsView: View {
    /// Command-line options overriding the stored database, e.g. "--db npix".
    let overrides: String?
    /// Log settings the running app uses (they change only on restart).
    let activeLog: LogSettings?
    /// Called with the saved settings; the app reconnects with them.
    let apply: (AppConfiguration) -> Void
    /// The open database, whose tags the import tag is chosen from; nil if
    /// PicDB could not start.
    let app: AppModel?

    @State private var draft = Draft(AppSettings.initial, confirmFileDeletion: true)
    @State private var saved: Draft?
    @State private var test = TestState.idle
    @State private var errorMessage: String?
    /// Import tag of the open database, as stored (it may no longer exist).
    @State private var importTagID: Int?

    public init(overrides: String?, activeLog: LogSettings?, app: AppModel?,
                apply: @escaping (AppConfiguration) -> Void) {
        self.overrides = overrides
        self.activeLog = activeLog
        self.app = app
        self.apply = apply
    }

    /// Editable form of AppConfiguration and the Trash question.
    struct Draft: Equatable {
        var name, user, password, host: String
        var port: Int
        var logFile: String
        var logLevel: Logger.Level
        var confirmFileDeletion: Bool

        init(_ configuration: AppConfiguration, confirmFileDeletion: Bool) {
            self.confirmFileDeletion = confirmFileDeletion
            let database = configuration.database
            name = database.name
            user = database.user
            password = database.password ?? ""
            host = database.host
            port = database.port
            logFile = configuration.log.file
            logLevel = configuration.log.level
        }

        var configuration: AppConfiguration {
            AppConfiguration(
                database: DatabaseParameters(
                    name: name.trimmed, user: user.trimmed,
                    password: password.isEmpty ? nil : password,
                    host: host.trimmed.isEmpty ? "127.0.0.1" : host.trimmed, port: port),
                log: LogSettings(file: (logFile.trimmed as NSString).expandingTildeInPath,
                                 level: logLevel))
        }

        func sameDatabase(as other: Draft?) -> Bool {
            guard let other else { return false }
            return name == other.name && user == other.user && password == other.password
                && host == other.host && port == other.port
        }

        /// Same settings apart from the database: log and Trash question.
        func sameGeneral(as other: Draft?) -> Bool {
            guard let other else { return false }
            return logFile == other.logFile && logLevel == other.logLevel
                && confirmFileDeletion == other.confirmFileDeletion
        }

        var isValid: Bool {
            !name.trimmed.isEmpty && !user.trimmed.isEmpty && (1...65535).contains(port)
                && !logFile.trimmed.isEmpty
        }
    }

    enum TestState: Equatable {
        case idle, running, succeeded(String), failed(String)
    }

    public var body: some View {
        Form {
            if let overrides {
                Section {
                    Label("This session was started with \(overrides). Save and Reconnect "
                          + "connects to the database below instead.", systemImage: "terminal")
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                TextField("Database", text: $draft.name)
                TextField("User", text: $draft.user)
                SecureField("Password", text: $draft.password, prompt: Text("optional"))
                TextField("Host", text: $draft.host, prompt: Text("127.0.0.1"))
                TextField("Port", value: $draft.port, format: .number.grouping(.never))
                HStack {
                    Button("Test Connection", action: testConnection)
                        .disabled(!draft.isValid || test == .running)
                    testResult
                }
            } header: {
                Text("PostgreSQL Database")
            } footer: {
                Text("The password is kept in the Keychain. Without one, PGPASSWORD or the "
                     + "server's trust authentication is used.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    TextField("Log file", text: $draft.logFile)
                    Button("Choose…", action: chooseLogFile)
                }
                Picker("Level", selection: $draft.logLevel) {
                    ForEach(Logger.Level.allCases, id: \.self) { level in
                        Text(level.rawValue.capitalized).tag(level)
                    }
                }
            } header: {
                Text("Logging")
            } footer: {
                if let activeLog, activeLog != draft.configuration.log {
                    Text("Log changes take effect after restarting PicDB.")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            if let app {
                importSection(app)
            }
            Section {
                Toggle("Ask before moving files to the Trash",
                       isOn: $draft.confirmFileDeletion)
            } header: {
                Text("Deleting")
            } footer: {
                Text("Deleting pictures with their files asks once more before the files "
                     + "go to the Trash.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let errorMessage {
                Text(errorMessage).foregroundStyle(.red)
            }
            HStack {
                HelpButton(topic: .settings)
                Spacer()
                Button("Revert") { if let saved { draft = saved } }
                    .disabled(draft == saved)
                Button("Save", action: saveGeneral)
                    .keyboardShortcut(databaseChanged ? nil : .defaultAction)
                    .disabled(draft.sameGeneral(as: saved) || draft.logFile.trimmed.isEmpty)
                    .help("Store the log settings and the Trash question; "
                          + "the open database stays connected")
                Button("Save and Reconnect", action: save)
                    .keyboardShortcut(databaseChanged ? .defaultAction : nil)
                    .disabled(!draft.isValid || !databaseChanged)
                    .help("Store all settings and connect to this database")
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear(perform: load)
        .task(id: app.map(ObjectIdentifier.init)) {
            importTagID = app.flatMap { AppSettings.importTagID(for: $0.parameters) }
        }
        .onChange(of: draft) {
            if case .running = test {} else { test = .idle }
        }
    }

    /// Tag for imported pictures, chosen from the open database's tags and
    /// stored for that database at once.
    private func importSection(_ app: AppModel) -> some View {
        let tags = app.tags.map { (id: $0.id, path: app.tagPath($0)) }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        let selection = Binding<Int?>(
            get: { importTagID.flatMap { app.tagsByID[$0] == nil ? nil : $0 } },
            set: { id in
                importTagID = id
                AppSettings.setImportTagID(id, for: app.parameters,
                                           tagName: tags.first { $0.id == id }?.path)
            })
        return Section {
            Picker("Tag for imported pictures", selection: selection) {
                Text("None").tag(Int?.none)
                ForEach(tags, id: \.id) { tag in
                    Text(tag.path).tag(Int?.some(tag.id))
                }
            }
        } header: {
            Text("Import")
        } footer: {
            Text("Import New Pictures… assigns this tag, with its parent tags, to every "
                 + "picture it adds. Each database has its own; this one applies to "
                 + "\(app.parameters.name) at once.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    /// The database settings differ from the stored ones, or the session
    /// runs on command-line options: only then Save and Reconnect.
    private var databaseChanged: Bool {
        !draft.sameDatabase(as: saved) || overrides != nil
    }

    @ViewBuilder private var testResult: some View {
        switch test {
        case .idle: EmptyView()
        case .running: ProgressView().controlSize(.small)
        case .succeeded(let message):
            Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed(let message):
            Label(message, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                .lineLimit(2).help(message)
        }
    }

    private func load() {
        do {
            let stored = Draft(try AppSettings.load(),
                               confirmFileDeletion: AppSettings.confirmsFileDeletion())
            draft = stored
            saved = stored
            errorMessage = nil
        } catch {
            errorMessage = String(describing: error)
        }
    }

    private func save() {
        let configuration = draft.configuration
        do {
            try AppSettings.save(configuration)
            AppSettings.setConfirmsFileDeletion(draft.confirmFileDeletion)
            draft = Draft(configuration, confirmFileDeletion: draft.confirmFileDeletion)
            saved = draft
            errorMessage = nil
            apply(configuration)
        } catch {
            errorMessage = "Settings not saved: \(error)"
        }
    }

    /// Store the settings that are not about the database (log, Trash
    /// question) without reconnecting, so a session on another database
    /// (command-line options) stays on it.
    private func saveGeneral() {
        let log = draft.configuration.log
        do {
            try AppSettings.saveLog(log)
            AppSettings.setConfirmsFileDeletion(draft.confirmFileDeletion)
            draft.logFile = log.file
            saved?.logFile = log.file
            saved?.logLevel = log.level
            saved?.confirmFileDeletion = draft.confirmFileDeletion
            errorMessage = nil
        } catch {
            errorMessage = "Settings not saved: \(error)"
        }
    }

    private func testConnection() {
        let parameters = draft.configuration.database
        test = .running
        Task {
            let result = await Self.check(parameters)
            test = result
        }
    }

    /// Connect and count the pictures; gives up after 10 seconds.
    static func check(_ parameters: DatabaseParameters) async -> TestState {
        do {
            let count = try await withThrowingTaskGroup(of: Int?.self) { group in
                group.addTask {
                    try await Repository.withRepository(parameters) {
                        try await $0.numberOfPictures()
                    }
                }
                group.addTask {
                    try await Task.sleep(for: .seconds(10))
                    return nil
                }
                let first = try await group.next() ?? nil
                group.cancelAll()
                return first
            }
            guard let count else { return .failed("No answer within 10 seconds") }
            return .succeeded("Connected, \(count) pictures")
        } catch {
            return .failed(String(describing: error))
        }
    }

    private func chooseLogFile() {
        let panel = NSSavePanel()
        let current = URL(fileURLWithPath: (draft.logFile as NSString).expandingTildeInPath)
        panel.directoryURL = current.deletingLastPathComponent()
        panel.nameFieldStringValue = current.lastPathComponent
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url { draft.logFile = url.path }
    }
}
