// Find Person by Name: choose a person who was identified before and list
// the pictures showing them.

import PicDBCore
import SwiftUI

/// Rules of the name search.
enum PersonSearch {
    static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    /// Persons with a name or alias containing `query`; all for an empty query.
    static func matches(_ persons: [Person], query: String) -> [Person] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return persons }
        return persons.filter { person in
            person.allNames.contains { $0.range(of: query, options: options) != nil }
        }
    }

    private static func isExact(_ person: Person, _ text: String) -> Bool {
        person.allNames.contains { $0.compare(text, options: options) == .orderedSame }
    }

    /// Names and aliases of all, sorted, for completion.
    static func names(_ persons: [Person]) -> [String] {
        persons.flatMap(\.allNames).sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
    }

    /// Persons a filter text stands for: those with exactly this name or
    /// alias, else all with a name containing it.
    static func named(_ text: String, in persons: [Person]) -> [Person] {
        let found = matches(persons, query: text)
        let exact = found.filter { isExact($0, text.trimmed) }
        return exact.isEmpty ? found : exact
    }

    /// The person to search for: the selected one if it is still listed,
    /// else the one with exactly this name or alias, else the only match.
    static func target(_ persons: [Person], query: String, selection: Int?) -> Person? {
        let matches = matches(persons, query: query)
        if let selected = matches.first(where: { $0.id == selection }) { return selected }
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }
        let exact = matches.filter { isExact($0, query) }
        return exact.first { $0.allNames.contains(query) }
            ?? (exact.count == 1 ? exact[0] : matches.count == 1 ? matches[0] : nil)
    }
}

struct PersonByNameSheet: View {
    let app: AppModel
    /// Chosen at the start.
    let initial: Person?
    /// Look for the person; the flag tells whether to scan pictures first.
    let find: (Person, _ scan: Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var persons: [Person]?
    @State private var counts: [Int: Int] = [:]
    @State private var errorMessage: String?
    @State private var query = ""
    @State private var selection: Int?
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
                    Text(person.aliases.joined(separator: ", "))
                        .foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    Text("\(counts[person.id] ?? 0) confirmed")
                        .foregroundStyle(.secondary).monospacedDigit()
                }
                .help(person.description ?? "")
            }
            .frame(height: 220)
            .overlay { placeholder }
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
        .onAppear {
            selection = initial?.id
            nameFocused = true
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
