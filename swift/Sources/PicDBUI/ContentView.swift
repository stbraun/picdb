// Main window: the tabs (pictures, groups, tags, persons) above a status bar.

import Darwin
import PicDBCore
import SwiftUI

public struct ContentView: View {
    let app: AppModel
    let automation: [String]
    @State private var tab: Tab
    /// The pictures tab's state; the groups and tags tabs add entries to its filter.
    @State private var pictures: PicturesModel

    enum Tab: Hashable { case pictures, groups, tags, persons }

    /// - Parameter automation: development-only UI steps for window
    ///   snapshots (`--snapshot-steps`): "tab:groups", "tab:tags", "tab:persons", "load",
    ///   "select".
    public init(app: AppModel, automation: [String] = []) {
        self.app = app
        self.automation = automation
        _tab = State(initialValue: automation.contains("tab:groups") ? .groups
                     : automation.contains("tab:tags") ? .tags
                     : automation.contains("tab:persons") ? .persons : .pictures)
        _pictures = State(initialValue: PicturesModel(app: app))
    }

    public var body: some View {
        let pictureTab = PictureTabLink(model: pictures) { tab = .pictures }
        VStack(spacing: 0) {
            TabView(selection: $tab) {
                PicturesView(app: app, model: pictures, automation: automation,
                             isActive: tab == .pictures)
                    .tabItem { Label("Pictures", systemImage: "photo.on.rectangle") }
                    .tag(Tab.pictures)
                GroupsView(app: app, selectFirst: automation.contains("select"),
                           isActive: tab == .groups,
                           addToPictureFilter: { [pictures] in pictures.requireGroup($0.id) },
                           pictureTab: pictureTab)
                    .tabItem { Label("Groups", systemImage: "rectangle.stack") }
                    .tag(Tab.groups)
                TagsView(app: app, selectFirst: automation.contains("select"),
                         isActive: tab == .tags,
                         addToPictureFilter: { [pictures] in pictures.requireTag($0.id) },
                         pictureTab: pictureTab)
                    .tabItem { Label("Tags", systemImage: "tag") }
                    .tag(Tab.tags)
                PersonsView(app: app, pictures: pictures,
                            selectFirst: automation.contains("select"),
                            isActive: tab == .persons, pictureTab: pictureTab) { person in
                    tab = .pictures
                    pictures.requestedPerson = person
                }
                .tabItem { Label("Persons", systemImage: "person.2") }
                .tag(Tab.persons)
            }
            .padding(.top, 4)
            Divider()
            StatusBar(app: app)
        }
        .frame(minWidth: 1100, minHeight: 650)
        .focusedSceneValue(\.selectedTab, $tab)
        .alert("Error", isPresented: Binding(
            get: { app.errorMessage != nil },
            set: { if !$0 { app.errorMessage = nil } })) {
            Button("OK") { app.errorMessage = nil }
        } message: {
            Text(app.errorMessage ?? "")
        }
        .confirmationDialog(emptiedTitle, isPresented: Binding(
            get: { !pictures.emptiedGroups.isEmpty },
            set: { if !$0 { pictures.emptiedGroups = [] } })) {
            Button(pictures.emptiedGroups.count == 1 ? "Delete Group" : "Delete Groups",
                   role: .destructive) {
                // Closing the dialog clears the list: take it now.
                let doomed = pictures.emptiedGroups
                Task { await pictures.deleteEmptiedGroups(doomed) }
            }
            Button("Keep", role: .cancel) { pictures.emptiedGroups = [] }
        } message: {
            Text(emptiedMessage)
        }
    }

    /// The last pictures of these groups were removed or deleted.
    private var emptiedTitle: String {
        let groups = pictures.emptiedGroups
        return groups.count == 1 ? "Delete the group '\(app.groupPath(groups[0]))'?"
            : "Delete \(groups.count) groups?"
    }

    private var emptiedMessage: String {
        let groups = pictures.emptiedGroups
        guard groups.count > 1 else { return "It has no pictures anymore." }
        return "They have no pictures anymore:\n"
            + groups.map(app.groupPath).sorted().joined(separator: "\n")
    }
}

/// Python: StatusPanel. Cache statistics are gone with the caches.
struct StatusBar: View {
    let app: AppModel
    @State private var memory = MemoryUsage.current()

    var body: some View {
        HStack(spacing: 16) {
            Text("PicDB \(PicDBVersion.current)")
                .help(PicDBVersion.build.map { "Build \($0)" } ?? "Not packaged")
            Text("\(app.parameters.name) on \(app.parameters.host):\(String(app.parameters.port))")
                .help("Database user \(app.parameters.user)")
            Spacer()
            Text("\(app.counts.pictures) pictures · \(app.counts.groups) groups · \(app.counts.tags) tags")
                .monospacedDigit()
            Button("Refresh", systemImage: "arrow.clockwise") {
                Task { await app.reloadMasterData() }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help("Reload tags, groups and counts")
            Text("Memory \(memory)").monospacedDigit()
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .task {
            while !Task.isCancelled {
                memory = MemoryUsage.current()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}

enum MemoryUsage {
    /// Physical footprint of this process (what Activity Monitor shows).
    static func current() -> String {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return "?" }
        return format(bytes: UInt64(info.phys_footprint))
    }

    static func format(bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .memory)
    }
}
