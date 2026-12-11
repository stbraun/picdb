// Filter pane of the pictures tab (Python: PictureFilteredTreeView with a
// tag and a group Selector). Each tag/group row cycles none → include →
// exclude with one click.

import PicDBCore
import SwiftUI

struct FilterPane: View {
    @Bindable var model: PicturesModel
    let app: AppModel
    var pathFocused: FocusState<Bool>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Form {
                TextField("Path", text: $model.pathPattern, prompt: Text("%"))
                    .focused(pathFocused)
                    .help("SQL LIKE pattern on the path, e.g. %/2024/%")
                TextField("Description", text: $model.descriptionPattern, prompt: Text("%"))
                    .help("SQL LIKE pattern on the description")
                TextField("Text", text: $model.textWords, prompt: Text("exit berlin"))
                    .help("Words that must all occur in the text recognized in the "
                          + "pictures, in any case")
                TextField("Content", text: $model.contentText, prompt: Text("beach at sunset"))
                    .help("Describe in English what the pictures show. "
                          + "The best matches come first.")
                if !model.contentText.trimmed.isEmpty {
                    Toggle("Analyze new pictures first", isOn: $model.scanContent)
                        .help("Without this, only pictures analyzed before are found, "
                              + "which is much faster")
                }
                LabeledContent("Show") {
                    HStack {
                        Toggle("Pictures", isOn: $model.includesPictures)
                        Toggle("Videos", isOn: $model.includesVideos)
                    }
                }
                .help("Videos are MP4, MPEG and QuickTime files; everything else counts "
                      + "as a picture")
                TextField("Max. records", value: $model.limit, format: .number)
                    .frame(maxWidth: 160)
            }
            .onSubmit { model.load() }

            HierarchyChooser(title: "Groups", tree: app.groupTree,
                             choices: model.groupChoices,
                             cycle: model.cycleChoice(forGroup:),
                             counts: app.groupPictureCounts)
            HierarchyChooser(title: "Tags", tree: app.tagTree,
                             choices: model.tagChoices,
                             cycle: model.cycleChoice(forTag:),
                             counts: app.tagPictureCounts)
        }
        .padding(10)
    }
}

/// An outline of tags or groups with an include/exclude control per row.
struct HierarchyChooser<Entry: HierarchyEntry>: View {
    let title: String
    let tree: [TreeNode<Entry>]
    let choices: [Int: FilterChoice]
    let cycle: (Int) -> Void
    /// Pictures per entry, shown at the end of each row.
    let counts: [Int: Int]
    @State private var query = ""
    @State private var folding = OutlineFolding()

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Text(summary).font(.caption).foregroundStyle(.secondary)
                FoldButton(tree: visibleTree, folding: $folding, reduced: isSearching)
            }
            TextField("Search \(title.lowercased())", text: $query)
                .textFieldStyle(.roundedBorder)
            HierarchyOutline(tree: visibleTree, folding: $folding, reduced: isSearching) { node in
                ChoiceRow(name: node.entry.identifier, choice: choices[node.id],
                          count: counts[node.id] ?? 0) {
                    cycle(node.id)
                }
                .help(node.entry.description ?? "")
            }
            .frame(minHeight: 120)
            .onChange(of: query) { $folding.resetReduced() }
            .onChange(of: choices) { old, new in
                // Show entries chosen elsewhere (Add to Picture Filter in the
                // Tags and Groups tabs) below folded parents.
                let added = Set(new.keys).subtracting(old.keys)
                let ancestors = added.flatMap { TreeNode.ancestorIDs(of: $0, in: tree) ?? [] }
                if !ancestors.isEmpty {
                    $folding.set(Set(ancestors), open: true, reduced: isSearching)
                }
            }
        }
    }

    private var visibleTree: [TreeNode<Entry>] { TreeNode.filter(tree, matching: query) }

    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    private var summary: String {
        let included = choices.values.filter { $0 == .include }.count
        let excluded = choices.values.filter { $0 == .exclude }.count
        return [included > 0 ? "\(included) required" : nil,
                excluded > 0 ? "\(excluded) excluded" : nil]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

struct ChoiceRow: View {
    let name: String
    let choice: FilterChoice?
    let count: Int
    let cycle: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: cycle) {
                Image(systemName: symbol)
                    .foregroundStyle(color)
                    .frame(width: 16)
            }
            .buttonStyle(.borderless)
            .help("Click to cycle: not used → required → excluded")
            .accessibilityLabel(accessibility)
            Text(name).strikethrough(choice == .exclude).lineLimit(1)
            Spacer(minLength: 8)
            PictureCountLabel(count: count)
        }
    }

    private var symbol: String {
        switch choice {
        case nil: "circle"
        case .include: "checkmark.circle.fill"
        case .exclude: "minus.circle.fill"
        }
    }

    private var color: Color {
        switch choice {
        case nil: .secondary
        case .include: .green
        case .exclude: .red
        }
    }

    private var accessibility: String {
        switch choice {
        case nil: "\(name): not used"
        case .include: "\(name): required"
        case .exclude: "\(name): excluded"
        }
    }
}
