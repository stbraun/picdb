// Find Person by Name: choose a person who was identified before and list
// the pictures showing them. Persons are renamed and deleted here, too.

import PicDBCore
import SwiftUI

/// Rules of the name search.
enum PersonSearch {
    static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    /// Persons whose name contains `query`; all for an empty query.
    static func matches(_ persons: [Person], query: String) -> [Person] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return persons }
        return persons.filter { $0.identifier.range(of: query, options: options) != nil }
    }

    /// Persons a filter text stands for: those with exactly this name, else
    /// all whose name contains it.
    static func named(_ text: String, in persons: [Person]) -> [Person] {
        let found = matches(persons, query: text)
        let exact = found.filter {
            $0.identifier.compare(text.trimmed, options: options) == .orderedSame
        }
        return exact.isEmpty ? found : exact
    }

    /// The person to search for: the selected one if it is still listed,
    /// else the one with exactly this name, else the only match.
    static func target(_ persons: [Person], query: String, selection: Int?) -> Person? {
        let matches = matches(persons, query: query)
        if let selected = matches.first(where: { $0.id == selection }) { return selected }
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }
        let exact = matches.filter { $0.identifier.compare(query, options: options) == .orderedSame }
        return exact.first { $0.identifier == query }
            ?? (exact.count == 1 ? exact[0] : matches.count == 1 ? matches[0] : nil)
    }
}

struct PersonByNameSheet: View {
    let app: AppModel
    let model: PicturesModel
    /// Look for the person; the flag tells whether to scan pictures first.
    let find: (Person, _ scan: Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var persons: [Person]?
    @State private var counts: [Int: Int] = [:]
    @State private var errorMessage: String?
    @State private var query = ""
    @State private var selection: Int?
    @State private var renamed: Person?
    @State private var newName = ""
    @State private var doomed: Person?
    /// A rename or delete failed.
    @State private var failure: String?
    @AppStorage("scanBeforeNameSearch") private var scan = true
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Find Person by Name").font(.title2.bold())
            TextField("Name", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($nameFocused)
            List(matches, selection: $selection) { person in
                HStack {
                    Text(person.identifier)
                    Spacer()
                    Text("\(counts[person.id] ?? 0) confirmed")
                        .foregroundStyle(.secondary).monospacedDigit()
                }
                .help(person.description ?? "")
            }
            .frame(height: 220)
            .overlay { placeholder }
            .contextMenu(forSelectionType: Int.self) { ids in
                let person = persons?.first { ids.contains($0.id) }
                Button("Rename…") { startRenaming(person) }
                    .disabled(person == nil || model.isLoading)
                Button("Delete…") { doomed = person }
                    .disabled(person == nil || model.isLoading)
            }
            HStack {
                Button("Rename…") { startRenaming(selected) }
                Button("Delete…") { doomed = selected }
            }
            .disabled(selected == nil || model.isLoading)
            .help("Change the selected person")
            if let failure {
                Text(failure).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Toggle("Search new and changed pictures first", isOn: $scan)
            Text("Without this, only pictures already searched for faces are listed, "
                 + "which is much faster.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                HelpButton(topic: .persons)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Find Pictures") {
                    guard let target else { return }
                    dismiss()
                    find(target, scan)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(target == nil)
            }
        }
        .padding(20)
        .frame(width: 420)
        .task { await load() }
        .onAppear { nameFocused = true }
        .alert("Rename Person", isPresented: shown($renamed), presenting: renamed) { person in
            TextField("Name", text: $newName)
            Button("Rename") {
                let name = newName
                change { try await model.renamePerson(person, to: name) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { person in
            Text("New name for \(person.identifier). It applies to all pictures.")
        }
        .confirmationDialog("Delete \(doomed?.identifier ?? "")?", isPresented: shown($doomed),
                            presenting: doomed) { person in
            Button("Delete", role: .destructive) {
                change { try await model.deletePerson(person) }
            }
        } message: { person in
            Text("The name is removed from \(pictureCount(person)). "
                 + "The pictures stay. This cannot be undone.")
        }
    }

    /// The selected person, if the search still shows it.
    private var selected: Person? { matches.first { $0.id == selection } }

    private func pictureCount(_ person: Person) -> String {
        let count = counts[person.id] ?? 0
        return "\(count) confirmed picture\(count == 1 ? "" : "s")"
    }

    private func shown(_ person: Binding<Person?>) -> Binding<Bool> {
        Binding(get: { person.wrappedValue != nil },
                set: { if !$0 { person.wrappedValue = nil } })
    }

    private func startRenaming(_ person: Person?) {
        newName = person?.identifier ?? ""
        renamed = person
    }

    private func change(_ body: @escaping @MainActor () async throws -> Void) {
        failure = nil
        Task {
            do { try await body() } catch { failure = String(describing: error) }
            await load()
        }
    }

    private var matches: [Person] { PersonSearch.matches(persons ?? [], query: query) }

    private var target: Person? {
        PersonSearch.target(persons ?? [], query: query, selection: selection)
    }

    @ViewBuilder
    private var placeholder: some View {
        if let errorMessage {
            Text(errorMessage).foregroundStyle(.red).padding()
        } else if let persons {
            if persons.isEmpty {
                Text("No persons yet. Name a face with Find Person… first.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
            } else if matches.isEmpty {
                Text("No person with this name.").foregroundStyle(.secondary)
            }
        } else {
            ProgressView()
        }
    }

    private func load() async {
        do {
            counts = try await app.repository.identifiedPictureCounts()
            persons = try await app.repository.allPersons()
        } catch is CancellationError {
        } catch {
            errorMessage = String(describing: error)
        }
    }
}
