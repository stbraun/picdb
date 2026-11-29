// Picture-list benchmark for the spike (assessment §4.2).
//
// Shows pictures from the configured database (pictest by default) in a
// SwiftUI Table with the columns of the Python picture list.
//
//   PicDBListBench [--db NAME] [--limit N] [--auto] [--appkit]
//
// --appkit uses an NSTableView (wrapped for SwiftUI) instead of Table.
// --auto loads, scrolls through all rows programmatically, prints timings
// to stdout and quits. Seed data: swift/Scripts/seed_bench_pictest.sql.

import AppKit
import PicDBCore
import SwiftUI

struct BenchOptions {
    var database: String?
    var limit = 500
    var auto = false
    var appKit = false

    init(_ args: [String]) {
        var iterator = args.makeIterator()
        while let arg = iterator.next() {
            switch arg {
            case "--db": database = iterator.next()
            case "--limit": limit = iterator.next().flatMap(Int.init) ?? limit
            case "--auto": auto = true
            case "--appkit": appKit = true
            default: break
            }
        }
    }
}

struct PictureRow: Identifiable {
    let id: Int
    let identifier: String
    let path: String
    let description: String
    let tags: String

    init(_ picture: PictureRecord) {
        id = picture.id
        identifier = picture.identifier
        path = picture.path
        description = picture.description ?? ""
        tags = picture.tags.map(\.identifier).sorted().joined(separator: ", ")
    }
}

@MainActor @Observable
final class BenchModel {
    let options = BenchOptions(Array(CommandLine.arguments.dropFirst()))
    var rows: [PictureRow] = []
    var selection = Set<PictureRow.ID>()
    var limit: Int
    var status = "Loading ..."
    var scrollTarget: PictureRow.ID?

    init() { limit = options.limit }

    func load() async {
        status = "Loading \(limit) ..."
        do {
            var params = try AppConfiguration.load().database
            if let name = options.database { params.name = name }
            let limit = self.limit
            let start = ContinuousClock.now
            let pictures = try await Repository.withRepository(params) { repo in
                try await repo.pictures(matching: PictureFilter(limit: limit))
            }
            let queried = ContinuousClock.now
            rows = pictures.map(PictureRow.init)
            let assigned = ContinuousClock.now
            // Next main-loop turn: SwiftUI has laid out and drawn the table.
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(1))
            let shown = ContinuousClock.now
            status = String(format: "%d rows from %@ · query %.0f ms · display %.0f ms",
                            rows.count, params.name, ms(queried - start), ms(shown - assigned))
            print(status)
        } catch {
            status = "Error: \(error)"
            print(status)
        }
    }

    /// Scroll to every 25th row at 60 Hz and report how evenly the main
    /// thread kept up. Long gaps between steps are visible hitches.
    func autoScroll() async {
        guard !rows.isEmpty else { return }
        let stride = 25
        var intervals: [Double] = []
        var last = ContinuousClock.now
        let start = last
        for index in Swift.stride(from: 0, to: rows.count, by: stride) {
            scrollTarget = rows[index].id
            try? await Task.sleep(for: .milliseconds(16))
            let now = ContinuousClock.now
            intervals.append(ms(now - last))
            last = now
        }
        scrollTarget = rows.last?.id
        intervals.sort()
        let p50 = intervals[intervals.count / 2]
        let p95 = intervals[min(intervals.count - 1, intervals.count * 95 / 100)]
        let worst = intervals.last ?? 0
        let hitches = intervals.filter { $0 > 50 }.count
        let result = String(format: "auto-scroll %d steps in %.1f s · step p50 %.0f ms · p95 %.0f ms · max %.0f ms · %d steps > 50 ms",
                            intervals.count, ms(ContinuousClock.now - start) / 1000,
                            p50, p95, worst, hitches)
        status = result
        print(result)
    }

    private func ms(_ duration: Duration) -> Double {
        let (seconds, attoseconds) = duration.components
        return Double(seconds) * 1000 + Double(attoseconds) / 1e15
    }
}

struct BenchView: View {
    @State private var model = BenchModel()

    var body: some View {
        VStack(spacing: 0) {
            if model.options.appKit {
                AppKitTable(rows: model.rows, scrollTarget: model.scrollTarget)
            } else {
                swiftUITable
            }
            HStack {
                Text(model.status).font(.callout).foregroundStyle(.secondary)
                Spacer()
                TextField("Limit", value: $model.limit, format: .number)
                    .frame(width: 80)
                Button("Reload") { Task { await model.load() } }
                Button("Auto-scroll") { Task { await model.autoScroll() } }
            }
            .padding(8)
        }
        .frame(minWidth: 900, minHeight: 600)
        .task {
            await model.load()
            if model.options.auto {
                await model.autoScroll()
                NSApplication.shared.terminate(nil)
            }
        }
    }
}

extension BenchView {
    var swiftUITable: some View {
        ScrollViewReader { proxy in
            Table(model.rows, selection: $model.selection) {
                TableColumn("Identifier", value: \.identifier).width(min: 120, ideal: 180)
                TableColumn("Path", value: \.path).width(min: 200, ideal: 420)
                TableColumn("Description", value: \.description).width(min: 120, ideal: 200)
                TableColumn("Tags", value: \.tags)
            }
            .onChange(of: model.scrollTarget) { _, target in
                if let target { proxy.scrollTo(target, anchor: .top) }
            }
        }
    }
}

/// NSTableView fallback with the same columns, view-based cells.
struct AppKitTable: NSViewRepresentable {
    let rows: [PictureRow]
    let scrollTarget: PictureRow.ID?

    private static let columns: [(id: String, title: String, width: CGFloat,
                                  value: (PictureRow) -> String)] = [
        ("identifier", "Identifier", 180, { $0.identifier }),
        ("path", "Path", 420, { $0.path }),
        ("description", "Description", 200, { $0.description }),
        ("tags", "Tags", 200, { $0.tags }),
    ]

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let table = NSTableView()
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.style = .inset
        for column in Self.columns {
            let tableColumn = NSTableColumn(identifier: .init(column.id))
            tableColumn.title = column.title
            tableColumn.width = column.width
            table.addTableColumn(tableColumn)
        }
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        context.coordinator.table = table
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        if coordinator.rows.count != rows.count || coordinator.rows.first?.id != rows.first?.id {
            coordinator.rows = rows
            coordinator.table?.reloadData()
        }
        if let target = scrollTarget, target != coordinator.lastTarget,
           let index = coordinator.index(of: target), let table = coordinator.table {
            coordinator.lastTarget = target
            // Put the target row at the top, like scrollTo(anchor: .top).
            let rect = table.rect(ofRow: index)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: rect.minY))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var rows: [PictureRow] = [] { didSet { indexByID = nil } }
        var lastTarget: PictureRow.ID?
        weak var table: NSTableView?
        private var indexByID: [PictureRow.ID: Int]?

        func index(of id: PictureRow.ID) -> Int? {
            if indexByID == nil {
                indexByID = Dictionary(uniqueKeysWithValues: rows.enumerated().map { ($1.id, $0) })
            }
            return indexByID?[id]
        }

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?,
                       row: Int) -> NSView? {
            guard let tableColumn,
                  let column = AppKitTable.columns.first(where: { $0.id == tableColumn.identifier.rawValue })
            else { return nil }
            let cell = tableView.makeView(withIdentifier: tableColumn.identifier, owner: nil)
                as? NSTextField ?? {
                    let field = NSTextField(labelWithString: "")
                    field.identifier = tableColumn.identifier
                    field.lineBreakMode = .byTruncatingMiddle
                    return field
                }()
            cell.stringValue = column.value(rows[row])
            return cell
        }
    }
}

@main
struct PicDBListBenchApp: App {
    init() {
        // Plain SPM executables start as background processes.
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate()
    }

    var body: some Scene {
        WindowGroup("PicDB list benchmark") { BenchView() }
    }
}
