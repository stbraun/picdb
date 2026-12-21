// PicDB > Settings… (⌘,): database connection, log file, the tag for
// imported pictures and the question before files go to the Trash. Stored with AppSettings (defaults domain,
// password in the Keychain). The database fields are the default database;
// Save and Reconnect stores them and connects to it. Save stores the other
// settings without reconnecting: log, Trash question and the import tag,
// which belongs to the open database (its tags are the ones loaded).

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

    @State private var draft = Draft(AppSettings.initial, confirmFileDeletion: true,
                                     importTagID: nil)
    @State private var saved: Draft?
    @State private var test = TestState.idle
    @State private var errorMessage: String?

    public init(overrides: String?, activeLog: LogSettings?, app: AppModel?,
                apply: @escaping (AppConfiguration) -> Void) {
        self.overrides = overrides
        self.activeLog = activeLog
        self.app = app
        self.apply = apply
    }

    /// Editable form of AppConfiguration, the Trash question and the import
    /// tag of the open database (as stored; the tag may no longer exist).
    struct Draft: Equatable {
        var name, user, password, host: String
        var port: Int
        var logFile: String
        var logLevel: Logger.Level
        var confirmFileDeletion: Bool
        var importTagID: Int?

        init(_ configuration: AppConfiguration, confirmFileDeletion: Bool, importTagID: Int?) {
            self.confirmFileDeletion = confirmFileDeletion
            self.importTagID = importTagID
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

        /// Same settings apart from the database: log, Trash question and
        /// import tag.
        func sameGeneral(as other: Draft?) -> Bool {
            guard let other else { return false }
            return logFile == other.logFile && logLevel == other.logLevel
                && confirmFileDeletion == other.confirmFileDeletion
                && importTagID == other.importTagID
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
                Text("Default Database (PostgreSQL)")
            } footer: {
                Text("PicDB connects to it at start and with Save and Reconnect. The password "
                     + "is kept in the Keychain. Without one, PGPASSWORD or a matching line of "
                     + "~/.pgpass is used, as by psql.")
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
                    .help("Store the log settings, the Trash question and the import tag; "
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
            // After a reconnect: the import tag of the database now open.
            let stored = storedImportTagID
            draft.importTagID = stored
            saved?.importTagID = stored
        }
        .onChange(of: draft) {
            if case .running = test {} else { test = .idle }
        }
    }

    /// Tag for imported pictures, chosen from the open database's tags and
    /// stored for that database by Save. Locked while the database fields
    /// are edited: the tags of another database are not loaded.
    private func importSection(_ app: AppModel) -> some View {
        let tags = sortedTags(app)
        let open = app.parameters
        let locked = !draft.sameDatabase(as: saved)
        let selection = Binding<Int?>(
            get: { draft.importTagID.flatMap { app.tagsByID[$0] == nil ? nil : $0 } },
            set: { draft.importTagID = $0 })
        return Section {
            Picker("Tag for imported pictures", selection: selection) {
                Text("None").tag(Int?.none)
                ForEach(tags, id: \.id) { tag in
                    Text(tag.path).tag(Int?.some(tag.id))
                }
            }
            .disabled(locked)
        } header: {
            Text("Import: database \(open.name) on \(open.host):\(String(open.port)) (open)")
        } footer: {
            if locked {
                Text("The database settings above are changed. Save and Reconnect first, "
                     + "then choose the tag for \(draft.name.trimmed).")
                    .font(.caption).foregroundStyle(.orange)
            } else {
                Text("Import New Pictures… assigns this tag, with its parent tags, to every "
                     + "picture it adds. Each database has its own; this one is for the open "
                     + "database \(open.name).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func sortedTags(_ app: AppModel) -> [(id: Int, path: String)] {
        app.tags.map { (id: $0.id, path: app.tagPath($0)) }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    /// Import tag stored for the open database.
    private var storedImportTagID: Int? {
        app.flatMap { AppSettings.importTagID(for: $0.parameters) }
    }

    /// Store the edited import tag for the open database (logged if changed).
    private func storeImportTag() {
        guard let app else { return }
        let id = draft.importTagID
        AppSettings.setImportTagID(id, for: app.parameters,
                                   tagName: sortedTags(app).first { $0.id == id }?.path)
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
                               confirmFileDeletion: AppSettings.confirmsFileDeletion(),
                               importTagID: storedImportTagID)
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
            storeImportTag()  // for the database open until now
            draft = Draft(configuration, confirmFileDeletion: draft.confirmFileDeletion,
                          importTagID: draft.importTagID)
            saved = draft
            errorMessage = nil
            apply(configuration)
        } catch {
            errorMessage = "Settings not saved: \(error)"
        }
    }

    /// Store the settings that are not about the database (log, Trash
    /// question, import tag of the open database) without reconnecting, so a session on another database
    /// (command-line options) stays on it.
    private func saveGeneral() {
        let log = draft.configuration.log
        do {
            try AppSettings.saveLog(log)
            AppSettings.setConfirmsFileDeletion(draft.confirmFileDeletion)
            storeImportTag()
            draft.logFile = log.file
            saved?.logFile = log.file
            saved?.logLevel = log.level
            saved?.confirmFileDeletion = draft.confirmFileDeletion
            saved?.importTagID = draft.importTagID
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
                    // Reports the cause, which the pool hides.
                    try await Repository.checkConnection(parameters)
                    return try await Repository.withRepository(parameters) {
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
