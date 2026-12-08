// The persons tab: the identified persons on the left; name, description,
// aliases and the confirmed pictures of the selected one on the right.
// Persons are created by naming a face (Find Person…), not here.

import Observation
import PicDBCore
import SwiftUI

@MainActor @Observable
final class PersonsModel {
    private(set) var persons: [Person] = []
    /// Confirmed pictures by person id.
    private(set) var counts: [Int: Int] = [:]
    var query = ""
    var selection: Int?
    private let app: AppModel
    private let pictures: PicturesModel

    init(app: AppModel, pictures: PicturesModel) {
        self.app = app
        self.pictures = pictures
    }

    var matches: [Person] { PersonSearch.matches(persons, query: query) }
    var selected: Person? { persons.first { $0.id == selection } }

    func load() async {
        await app.perform {
            counts = try await app.repository.identifiedPictureCounts()
            persons = try await app.repository.allPersons()
        }
    }

    /// Returns the person as stored; nil if saving failed (shown as alert).
    func save(_ person: Person, as changed: Person) async -> Person? {
        var saved: Person?
        await app.perform { saved = try await pictures.updatePerson(person, to: changed) }
        if saved != nil { await load() }
        return saved
    }

    func delete(_ person: Person) async {
        if await app.perform({ try await pictures.deletePerson(person) }) {
            if selection == person.id { selection = nil }
        }
        await load()
    }
}

struct PersonsView: View {
    @State private var model: PersonsModel
    let app: AppModel
    let pictures: PicturesModel
    let selectFirst: Bool
    /// Whether this tab is shown; then it loads, and offers commands.
    let isActive: Bool
    /// Look for a person in the pictures tab.
    let find: (Person) -> Void
    /// The context menu of the pictures acts like the Pictures tab's.
    let pictureTab: PictureTabLink?
    @State private var folding = OutlineFolding()
    @State private var doomed: Person?
    @FocusState private var searchFocused: Bool

    init(app: AppModel, pictures: PicturesModel, selectFirst: Bool = false,
         isActive: Bool = true, pictureTab: PictureTabLink? = nil,
         find: @escaping (Person) -> Void) {
        self.app = app
        self.pictureTab = pictureTab
        self.pictures = pictures
        self.selectFirst = selectFirst
        self.isActive = isActive
        self.find = find
        _model = State(initialValue: PersonsModel(app: app, pictures: pictures))
    }

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 6) {
                TextField("Search persons", text: $model.query)
                    .textFieldStyle(.roundedBorder)
                    .focused($searchFocused)
                    .help("Part of a name or alias")
                HierarchyOutline(
                    tree: TreeNode.forest(model.matches), folding: $folding, reduced: false,
                    selection: $model.selection, menu: menuItems(for:),
                    onDelete: { doomed = model.selected }
                ) { node in
                    row(node.entry)
                }
                HStack {
                    Text(countText).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Delete…", systemImage: "trash") { doomed = model.selected }
                        .labelStyle(.iconOnly)
                        .disabled(model.selected == nil)
                        .help("Delete the selected person (⌫ in the list)")
                }
            }
            .padding(10)
            .frame(minWidth: 240, idealWidth: 320, maxWidth: 480)

            Group {
                if let person = model.selected {
                    VStack(spacing: 0) {
                        PersonForm(person: person) { await model.save(person, as: $0) }
                            .id(person.id)  // fresh form state per person
                        PersonPictures(person: person, app: app,
                                       total: model.counts[person.id] ?? 0,
                                       pictureTab: pictureTab,
                                       changed: { await model.load() }) { find(person) }
                    }
                } else if model.persons.isEmpty {
                    ContentUnavailableView(
                        "No persons yet", systemImage: "person.2",
                        description: Text("Name a face with Find Person… in the Pictures tab."))
                } else {
                    ContentUnavailableView("Nothing selected", systemImage: "sidebar.left")
                }
            }
            .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
        // Again whenever the tab is shown: faces may have been named meanwhile.
        .task(id: isActive && app.isStarted) {
            guard isActive, app.isStarted else { return }
            await model.load()
            if selectFirst, model.selection == nil { model.selection = model.matches.first?.id }
        }
        .focusedSceneValue(\.hierarchyCommands, isActive ? commands : nil)
        .confirmationDialog(
            "Delete \(doomed?.identifier ?? "")?",
            isPresented: Binding(get: { doomed != nil }, set: { if !$0 { doomed = nil } }),
            presenting: doomed
        ) { person in
            Button("Delete", role: .destructive) { Task { await model.delete(person) } }
        } message: { person in
            let count = model.counts[person.id] ?? 0
            Text("The name is removed from \(count) confirmed picture\(count == 1 ? "" : "s"). "
                 + "The pictures stay. This cannot be undone.")
        }
    }

    private var commands: HierarchyCommandContext {
        HierarchyCommandContext(noun: "person", newTopLevel: nil, newBelowSelection: nil,
                                addSelectionToPictureFilter: nil,
                                focusSearch: { searchFocused = true },
                                reset: {
                                    model.query = ""
                                    model.selection = nil
                                })
    }

    private var countText: String {
        let total = "\(model.persons.count) person\(model.persons.count == 1 ? "" : "s")"
        return model.query.trimmed.isEmpty ? total : "\(model.matches.count) of \(total)"
    }

    private func row(_ person: Person) -> some View {
        HStack {
            Text(person.identifier).lineLimit(1)
            Text(person.aliases.joined(separator: ", "))
                .foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 12)
            Text(String(model.counts[person.id] ?? 0))
                .foregroundStyle(.secondary).monospacedDigit()
        }
        .help(person.description ?? "")
    }

    private func menuItems(for person: Person) -> [OutlineMenuItem] {
        [.action("Find Pictures…") { find(person) }, .separator,
         .action("Delete…") { doomed = person }]
    }
}

/// Name, description and aliases of a person.
struct PersonForm: View {
    let person: Person
    /// Returns the person as stored, nil if saving failed.
    let save: (Person) async -> Person?
    @State private var name: String
    @State private var description: String
    @State private var aliases: String
    @State private var saving = false

    init(person: Person, save: @escaping (Person) async -> Person?) {
        self.person = person
        self.save = save
        _name = State(initialValue: person.identifier)
        _description = State(initialValue: person.description ?? "")
        _aliases = State(initialValue: person.aliases.joined(separator: "\n"))
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                LabeledContent("ID") { Text(String(person.id)).textSelection(.enabled) }
                TextField("Name", text: $name)
                DescriptionEditor(text: $description)
                LabeledContent("Aliases") {
                    TextEditor(text: $aliases)
                        .font(.body)
                        .frame(height: 60)
                        .accessibilityLabel("Aliases, one per line")
                }
                .help("Other names of this person, one per line")
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("One alias per line").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Revert") { show(person) }.disabled(!isDirty)
                Button("Save", action: store)
                    .keyboardShortcut("s", modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(!isDirty || saving || name.trimmed.isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 10)
        }
    }

    private var edited: Person {
        Person(id: person.id, identifier: name, description: description,
               aliases: aliases.components(separatedBy: .newlines))
    }

    private var isDirty: Bool { edited.normalized != person.normalized }

    private func show(_ person: Person) {
        name = person.identifier
        description = person.description ?? ""
        aliases = person.aliases.joined(separator: "\n")
    }

    private func store() {
        saving = true
        Task {
            defer { saving = false }
            await commitPendingEdits()  // read the values only after this
            // Show exactly what was stored; after an error keep the input.
            if let saved = await save(edited) { show(saved) }
        }
    }
}

/// The confirmed pictures of a person.
struct PersonPictures: View {
    let person: Person
    let app: AppModel
    let total: Int
    var pictureTab: PictureTabLink?
    /// Names or pictures changed: counts of the persons list.
    var changed: () async -> Void = {}
    let find: () -> Void
    @State private var pictures: [PictureRecord] = []
    @State private var selection: Set<Int> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("\(total) confirmed picture\(total == 1 ? "" : "s")").font(.headline)
                Spacer()
                Button("Find Pictures…", action: find)
                    .help("Look for more pictures of this person in the Pictures tab")
            }
            .padding(.horizontal, 10)
            PictureSample(pictures: pictures, total: total, selection: $selection,
                          highlightedPersonID: person.id, flags: app.flags, app: app,
                          pictureTab: pictureTab, person: person) {
                await load()
                await changed()
            }
        }
        .task(id: [AnyHashable(person), AnyHashable(total)]) { await load() }
    }

    private func load() async {
        await app.perform {
            pictures = try await app.repository.pictures(withPerson: person.id,
                                                         limit: detailPictureLimit)
        }
    }
}
