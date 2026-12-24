// Change Paths…: point the selected picture records to moved or converted
// files (`PathRewriting`). The sheet previews every new path before the
// records change, and offers Undo afterwards.

import PicDBCore
import SwiftUI

/// The pictures of Change Paths…, for `.sheet(item:)`.
struct PathChangeRequest: Identifiable {
    let id = UUID()
    let targets: [PictureRecord]
    var rule = PathRewriting.Rule()
}

/// What Undo Path Change restores.
public struct PathChangeUndo: Equatable, Sendable {
    public let changes: [PathRewriting.Change]
    /// The hashes were recalculated: undo stores the old ones again.
    public let recalculatedHashes: Bool
}

struct PathChangeSheet: View {
    let model: PicturesModel
    let targets: [PictureRecord]
    /// After the change and after its undo (the sample lists reload).
    var changed: () async -> Void = {}

    @State private var rule: PathRewriting.Rule
    @State private var plan: PathRewriting.Plan?
    @State private var problem: String?
    @State private var includingMissing = false
    @State private var recalculatingHashes = false
    @State private var isWorking = false
    /// Number of pictures changed; then the sheet offers Undo.
    @State private var changedCount: Int?
    @Environment(\.dismiss) private var dismiss

    init(model: PicturesModel, request: PathChangeRequest,
         changed: @escaping () async -> Void = {}) {
        self.model = model
        targets = request.targets
        self.changed = changed
        _rule = State(initialValue: request.rule)
        _recalculatingHashes = State(initialValue: request.rule.kind == .fileExtension)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Change Paths").font(.title2.bold())
            Text("Points the \(count(targets.count, "selected picture")) to files that were "
                 + "moved or converted. Only the records change: no file is moved or renamed.")
                .fixedSize(horizontal: false, vertical: true)
            if let changedCount {
                done(changedCount)
            } else {
                ruleFields
                Text(problem ?? summary)
                    .foregroundStyle(problem == nil ? Color.primary : Color.red)
                    .fixedSize(horizontal: false, vertical: true)
                preview
                options
                buttons
            }
        }
        .padding(20)
        .frame(width: 760)
        .task(id: rule) { await updatePlan() }
        .onChange(of: rule.kind) { recalculatingHashes = rule.kind == .fileExtension }
    }

    // MARK: Rule

    private var ruleFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Change", selection: $rule.kind) {
                Text("Replace Text").tag(PathRewriting.Kind.text)
                Text("Regular Expression").tag(PathRewriting.Kind.regex)
                Text("Change Extension").tag(PathRewriting.Kind.fileExtension)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                if rule.kind == .fileExtension {
                    GridRow {
                        Text("From:").gridColumnAlignment(.trailing)
                        TextField("any extension", text: $rule.find)
                            .frame(width: 160)
                    }
                    GridRow {
                        Text("To:")
                        TextField("e.g. jpg", text: $rule.replacement)
                            .frame(width: 160)
                    }
                } else {
                    GridRow {
                        Text("Find:").gridColumnAlignment(.trailing)
                        TextField(rule.kind == .regex ? "e.g. /Photos/(\\d{4})/" : "e.g. /Volumes/Old/",
                                  text: $rule.find)
                    }
                    GridRow {
                        Text("Replace with:")
                        TextField(rule.kind == .regex ? "e.g. /Archive/$1/" : "e.g. /Volumes/New/",
                                  text: $rule.replacement)
                    }
                }
            }
            .font(.body.monospaced())
            HStack(spacing: 16) {
                if rule.kind != .fileExtension {
                    Toggle("Ignore case", isOn: $rule.ignoresCase)
                }
                Toggle("Also in identifiers that are not the file name", isOn: $rule.inIdentifiers)
            }
            Text(ruleHint)
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var ruleHint: String {
        switch rule.kind {
        case .text:
            "Every occurrence in the path is replaced."
        case .regex:
            "Every match in the path is replaced (ICU syntax). $1, $2 … in the replacement "
                + "insert the groups in parentheses; \\$ is a dollar sign."
        case .fileExtension:
            "Changes the extension of the file name, e.g. after converting TIFF to JPEG. "
                + "From is optional and ignores case."
        }
    }

    private func updatePlan() async {
        guard !rule.isEmpty else {
            (plan, problem) = (nil, nil)
            return
        }
        // Wait for the typing to pause.
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled else { return }
        do {
            let fresh = try await model.pathChangePlan(for: targets, rule: rule)
            guard !Task.isCancelled else { return }
            (plan, problem) = (fresh, nil)
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            (plan, problem) = (nil, String(describing: error))
        }
    }

    // MARK: Preview

    private var applicable: [PathRewriting.Change] {
        plan?.changes(includingMissing: includingMissing) ?? []
    }

    private var summary: String {
        guard let plan else {
            return rule.kind == .fileExtension ? "Enter the new extension."
                : "Enter the text to find."
        }
        var parts: [String] = []
        parts.append(plan.changes.isEmpty ? "No picture changes."
                     : "\(count(plan.changes.count, "picture")) \(plan.changes.count == 1 ? "gets" : "get") "
                       + "a new path or identifier.")
        if plan.missingFiles > 0 {
            parts.append("\(plan.missingFiles) of them \(plan.missingFiles == 1 ? "has" : "have") "
                         + "no file at the new path.")
        }
        if !plan.skipped.isEmpty { parts.append("\(plan.skipped.count) cannot be changed.") }
        if plan.unchanged > 0 {
            parts.append("\(plan.unchanged) \(plan.unchanged == 1 ? "stays" : "stay") as "
                         + "\(plan.unchanged == 1 ? "it is" : "they are").")
        }
        return parts.joined(separator: " ")
    }

    @ViewBuilder
    private var preview: some View {
        List {
            if let plan, !plan.changes.isEmpty {
                Section("Changed") {
                    ForEach(plan.changes, id: \.pictureID) { change in
                        changeRow(change)
                    }
                }
            }
            if let plan, !plan.skipped.isEmpty {
                Section("Not changed") {
                    ForEach(plan.skipped, id: \.picture.id) { skipped in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                pathText(skipped.newPath)
                                Spacer()
                                Text(skipped.reason).foregroundStyle(.secondary)
                            }
                            pathText(skipped.picture.path).font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        .help(skipped.picture.path)
                    }
                }
            }
        }
        .frame(minHeight: 220, idealHeight: 360)
    }

    private func changeRow(_ change: PathRewriting.Change) -> some View {
        let skippedMissing = change.fileMissing && !includingMissing
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if change.fileMissing {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                        .help("No file at the new path")
                }
                Self.difference(change.oldPath, change.newPath, new: true)
                    .lineLimit(1).truncationMode(.middle)
            }
            Self.difference(change.oldPath, change.newPath, new: false)
                .font(.caption.monospaced()).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle)
            if change.changesIdentifier {
                (Text("Identifier: ") + Text(change.oldIdentifier).strikethrough()
                    + Text(" → ") + Text(change.newIdentifier).bold())
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
        }
        .font(.body.monospaced())
        .opacity(skippedMissing ? 0.45 : 1)
        .help("\(change.oldPath)\n→ \(change.newPath)"
              + (change.fileMissing ? "\nNo file at the new path" : ""))
    }

    private func pathText(_ path: String) -> some View {
        Text(path).font(.body.monospaced()).lineLimit(1).truncationMode(.middle)
    }

    /// One of the paths with the part that differs marked: struck through
    /// in the old path, bold in the new one.
    static func difference(_ old: String, _ new: String, new isNew: Bool) -> Text {
        let (prefix, oldMiddle, newMiddle, suffix) = split(old, new)
        let middle = isNew ? Text(newMiddle).bold().foregroundStyle(.tint)
            : Text(oldMiddle).strikethrough()
        return Text(prefix) + middle + Text(suffix)
    }

    /// Common prefix, the differing middles, common suffix.
    static func split(_ old: String, _ new: String)
        -> (String, String, String, String) {
        let (a, b) = (Array(old), Array(new))
        var start = 0
        while start < a.count, start < b.count, a[start] == b[start] { start += 1 }
        var end = 0
        while end < a.count - start, end < b.count - start,
              a[a.count - 1 - end] == b[b.count - 1 - end] { end += 1 }
        return (String(a[..<start]), String(a[start..<(a.count - end)]),
                String(b[start..<(b.count - end)]), String(a[(a.count - end)...]))
    }

    // MARK: Options and buttons

    private var options: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let plan, plan.missingFiles > 0 {
                Toggle("Also change the \(count(plan.missingFiles, "picture")) without a file "
                       + "at the new path", isOn: $includingMissing)
            }
            Toggle("Recalculate hashes and sizes afterwards (converted files)",
                   isOn: $recalculatingHashes)
        }
    }

    private var buttons: some View {
        HStack {
            HelpButton(topic: .files)
            if isWorking { ProgressView().controlSize(.small) }
            Spacer()
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button(applicable.isEmpty ? "Change" : "Change \(count(applicable.count, "Picture"))") {
                apply()
            }
            .keyboardShortcut(.defaultAction)
            .disabled(applicable.isEmpty || problem != nil)
        }
        .disabled(isWorking)
    }

    private func done(_ changed: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Changed \(count(changed, "picture")).", systemImage: "checkmark.circle.fill")
                .font(.headline)
            Text("Undo gives them their old paths and identifiers back. Later, while PicDB "
                 + "is open, Pictures › Undo Path Change does the same. Every old and new "
                 + "path is also in the log file.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if isWorking { ProgressView().controlSize(.small) }
                Spacer()
                Button("Undo") {
                    isWorking = true
                    Task {
                        await model.undoPathChange()
                        await self.changed()
                        isWorking = false
                        dismiss()
                    }
                }
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .disabled(isWorking)
        }
    }

    private func apply() {
        let changes = applicable
        isWorking = true
        Task {
            let done = await model.applyPathChanges(changes,
                                                    recalculatingHashes: recalculatingHashes)
            await changed()
            isWorking = false
            if done { changedCount = changes.count } else { dismiss() }
        }
    }

    private func count(_ number: Int, _ noun: String) -> String {
        "\(number) \(noun)\(number == 1 ? "" : "s")"
    }
}
