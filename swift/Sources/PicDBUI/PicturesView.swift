// The pictures tab: filter pane | picture list | details and preview.
// Read-only in P1; editing and import follow in P2.

import PicDBCore
import SwiftUI

public struct PicturesView: View {
    @State private var model: PicturesModel
    let app: AppModel
    let automation: [String]

    public init(app: AppModel, automation: [String] = []) {
        self.app = app
        self.automation = automation
        _model = State(initialValue: PicturesModel(app: app))
    }

    public var body: some View {
        HSplitView {
            FilterPane(model: model, app: app)
                .frame(minWidth: 260, idealWidth: 300, maxWidth: 420)
            VStack(spacing: 0) {
                listHeader
                PictureTable(pictures: model.pictures, selection: $model.selection)
            }
            .frame(minWidth: 420)
            VSplitView {
                PictureDetails(model: model, app: app)
                    .frame(minHeight: 160, idealHeight: 300)
                PicturePreview(picture: model.selectedPicture)
                    .frame(minHeight: 200)
            }
            .frame(minWidth: 320, idealWidth: 520)
        }
        .toolbar { toolbar }
        .task(id: model.selection) { await model.selectionChanged() }
        .task { await runAutomation() }
    }

    /// Development-only steps for window snapshots.
    private func runAutomation() async {
        guard automation.contains("load") else { return }
        model.load()
        while model.isLoading { try? await Task.sleep(for: .milliseconds(50)) }
        // "select" picks the first row, "select:N" the N-th (0-based).
        let index = automation.compactMap { step -> Int? in
            step == "select" ? 0 : step.hasPrefix("select:") ? Int(step.dropFirst(7)) : nil
        }.first
        if let index, model.pictures.indices.contains(index) {
            model.selection = [model.pictures[index].id]
        }
    }

    private var listHeader: some View {
        HStack {
            Text(model.listing.title).font(.headline)
            if model.isLoading { ProgressView().controlSize(.small) }
            Spacer()
            Text(countText).foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private var countText: String {
        let count = model.pictures.count
        let selected = model.selection.count
        let base = "\(count) picture\(count == 1 ? "" : "s")"
        return selected > 1 ? "\(selected) of \(base) selected" : base
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            Button("Load Pictures", systemImage: "arrow.down.circle") { model.load() }
                .help("Load pictures matching the filter (⏎ in a filter field)")
            Menu("Find", systemImage: "magnifyingglass") {
                Button("Missing Files") { model.findMissing() }
                Button("Duplicates") { model.findDuplicates() }
                Button("Pictures Without Tags") { model.findUntagged() }
            }
            Button("Reset", systemImage: "arrow.counterclockwise") { model.reset() }
                .keyboardShortcut("r", modifiers: .command)
                .help("Reset filter and list (⌘R)")
        }
    }
}

/// Read-only details of the selection (Python: PictureReferenceEditor and
/// the assigned tags and groups).
struct PictureDetails: View {
    let model: PicturesModel
    let app: AppModel

    var body: some View {
        Group {
            if let picture = model.selectedPicture {
                Form {
                    LabeledContent("ID", value: String(picture.id))
                    LabeledContent("Identifier", value: picture.identifier)
                    LabeledContent("Path") {
                        Text(picture.path).textSelection(.enabled).lineLimit(3)
                    }
                    LabeledContent("Description", value: picture.description ?? "")
                    LabeledContent("Hash") {
                        Text(picture.hash ?? "—").font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                    LabeledContent("Tags") {
                        NameList(names: picture.tags.map(app.tagPath).sorted())
                    }
                    LabeledContent("Groups") {
                        NameList(names: model.selectedGroups.map(app.groupPath).sorted())
                    }
                }
                .formStyle(.grouped)
            } else if model.selection.count > 1 {
                ContentUnavailableView("\(model.selection.count) pictures selected",
                                       systemImage: "photo.stack")
            } else {
                ContentUnavailableView("No picture selected", systemImage: "info.circle")
            }
        }
    }
}

struct NameList: View {
    let names: [String]

    var body: some View {
        if names.isEmpty {
            Text("—").foregroundStyle(.secondary)
        } else {
            Text(names.joined(separator: "\n"))
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}
