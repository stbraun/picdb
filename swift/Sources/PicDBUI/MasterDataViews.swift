// The tags and groups tabs (Python: TagManagement, GroupManagement):
// a searchable outline and the details of the selected entry. Read-only in
// P1; adding, editing and moving follow in P2.

import PicDBCore
import SwiftUI

/// Outline with search on the left, details of the selection on the right.
struct HierarchyBrowser<Entry: HierarchyEntry, Detail: View>: View {
    let title: String
    let tree: [TreeNode<Entry>]
    var selectFirst = false
    @ViewBuilder let detail: (Entry) -> Detail
    @State private var selection: Int?
    @State private var query = ""

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 6) {
                TextField("Search \(title.lowercased())", text: $query)
                    .textFieldStyle(.roundedBorder)
                List(TreeNode.filter(tree, matching: query), children: \.children,
                     selection: $selection) { node in
                    Text(node.entry.identifier)
                }
                .listStyle(.bordered(alternatesRowBackgrounds: true))
                Text("\(count(tree)) \(title.lowercased())")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(10)
            .frame(minWidth: 240, idealWidth: 320, maxWidth: 480)

            Group {
                if let selection, let entry = find(selection, in: tree) {
                    detail(entry)
                } else {
                    ContentUnavailableView("Nothing selected", systemImage: "sidebar.left")
                }
            }
            .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: tree.first?.id, initial: true) {
            if selectFirst, selection == nil { selection = tree.first?.id }
        }
    }

    private func count(_ nodes: [TreeNode<Entry>]) -> Int {
        nodes.reduce(0) { $0 + 1 + count($1.children ?? []) }
    }

    private func find(_ id: Int, in nodes: [TreeNode<Entry>]) -> Entry? {
        for node in nodes {
            if node.id == id { return node.entry }
            if let found = find(id, in: node.children ?? []) { return found }
        }
        return nil
    }
}

public struct TagsView: View {
    let app: AppModel
    let selectFirst: Bool

    public init(app: AppModel, selectFirst: Bool = false) {
        self.app = app
        self.selectFirst = selectFirst
    }

    public var body: some View {
        HierarchyBrowser(title: "Tags", tree: app.tagTree, selectFirst: selectFirst) { tag in
            TagDetail(tag: tag, app: app)
        }
    }
}

public struct GroupsView: View {
    let app: AppModel
    let selectFirst: Bool

    public init(app: AppModel, selectFirst: Bool = false) {
        self.app = app
        self.selectFirst = selectFirst
    }

    public var body: some View {
        HierarchyBrowser(title: "Groups", tree: app.groupTree, selectFirst: selectFirst) { group in
            GroupDetail(group: group, app: app)
        }
    }
}

/// Number of example pictures shown in a detail view.
let detailPictureLimit = 200

struct TagDetail: View {
    let tag: Tag
    let app: AppModel
    @State private var pictureCount: Int?
    @State private var groups: [PictureGroup] = []
    @State private var pictures: [PictureRecord] = []
    @State private var selection: Set<Int> = []

    var body: some View {
        VSplitView {
            Form {
                LabeledContent("ID", value: String(tag.id))
                LabeledContent("Identifier", value: tag.identifier)
                LabeledContent("Path", value: app.tagPath(tag))
                LabeledContent("Description", value: tag.description ?? "")
                LabeledContent("Pictures", value: pictureCount.map(String.init) ?? "…")
                LabeledContent("Groups") {
                    NameList(names: groups.map(app.groupPath).sorted())
                }
            }
            .formStyle(.grouped)
            .frame(minHeight: 200)
            PictureSample(pictures: pictures, total: pictureCount, selection: $selection)
        }
        .task(id: tag.id) {
            pictureCount = nil
            await app.perform {
                async let count = app.repository.numberOfPictures(withTag: tag.id)
                async let withTag = app.repository.groups(withTag: tag.id)
                async let sample = app.repository.pictures(
                    matching: PictureFilter(limit: detailPictureLimit, tagIDs: [tag.id]))
                (pictureCount, groups, pictures) = try await (count, withTag, sample)
            }
        }
    }
}

struct GroupDetail: View {
    let group: PictureGroup
    let app: AppModel
    @State private var pictureCount: Int?
    @State private var tags: [Tag] = []
    @State private var pictures: [PictureRecord] = []
    @State private var selection: Set<Int> = []

    var body: some View {
        VSplitView {
            Form {
                LabeledContent("ID", value: String(group.id))
                LabeledContent("Identifier", value: group.identifier)
                LabeledContent("Path", value: app.groupPath(group))
                LabeledContent("Description", value: group.description ?? "")
                LabeledContent("Pictures", value: pictureCount.map(String.init) ?? "…")
                LabeledContent("Tags") {
                    NameList(names: tags.map(app.tagPath).sorted())
                }
            }
            .formStyle(.grouped)
            .frame(minHeight: 200)
            PictureSample(pictures: pictures, total: pictureCount, selection: $selection)
        }
        .task(id: group.id) {
            pictureCount = nil
            await app.perform {
                async let count = app.repository.numberOfPictures(inGroup: group.id)
                async let groupTags = app.repository.tags(forGroup: group.id)
                async let sample = app.repository.pictures(
                    matching: PictureFilter(limit: detailPictureLimit, groupIDs: [group.id]))
                (pictureCount, tags, pictures) = try await (count, groupTags, sample)
            }
        }
    }
}

/// The first pictures of a tag or group, with a note when there are more.
struct PictureSample: View {
    let pictures: [PictureRecord]
    let total: Int?
    @Binding var selection: Set<Int>

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let total, total > pictures.count {
                Text("First \(pictures.count) of \(total) pictures by path")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 10).padding(.vertical, 4)
            }
            PictureTable(pictures: pictures, selection: $selection)
        }
        .frame(minHeight: 160)
    }
}
