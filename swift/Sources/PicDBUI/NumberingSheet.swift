// Unify Numbering…: shows the renames of `FileNumbering` before the files
// are renamed.

import PicDBCore
import SwiftUI

/// The plan of Unify Numbering, for `.sheet(item:)`.
struct NumberingRequest: Identifiable {
    let id = UUID()
    let plan: FileNumbering.Plan
}

struct NumberingSheet: View {
    let plan: FileNumbering.Plan
    /// Renames the files; returns whether it succeeded.
    let apply: () async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var isRenaming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Unify Numbering").font(.title2.bold())
            Text(summary)
                .fixedSize(horizontal: false, vertical: true)
            if !plan.renames.isEmpty || !plan.skipped.isEmpty {
                List {
                    if !plan.renames.isEmpty {
                        Section("Renamed") {
                            ForEach(plan.renames, id: \.pictureID) { rename in
                                renameRow(rename)
                            }
                        }
                    }
                    if !plan.skipped.isEmpty {
                        Section("Not renamed") {
                            ForEach(plan.skipped, id: \.picture.id) { skipped in
                                HStack {
                                    Text(fileName(skipped.picture.path))
                                    Spacer()
                                    Text(skipped.reason).foregroundStyle(.secondary)
                                }
                                .help(skipped.picture.path)
                            }
                        }
                    }
                }
                .frame(minHeight: 160, idealHeight: 320)
            }
            Text("Only the last number in a name changes. Path and identifier of the "
                 + "pictures follow; an identifier other than the file name stays.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                HelpButton(topic: .files)
                if isRenaming { ProgressView().controlSize(.small) }
                Spacer()
                if plan.renames.isEmpty {
                    Button("OK") { dismiss() }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Cancel") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Button("Rename \(plan.renames.count) File\(plan.renames.count == 1 ? "" : "s")") {
                        isRenaming = true
                        Task {
                            _ = await apply()
                            isRenaming = false
                            dismiss()
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .disabled(isRenaming)
        }
        .padding(20)
        .frame(width: 620)
    }

    private var summary: String {
        let renames = plan.renames.count
        var parts: [String] = []
        parts.append(renames == 0 ? "No file needs a new name."
                     : "\(renames) file\(renames == 1 ? " gets" : "s get") leading zeros, "
                       + "so the names sort in number order.")
        if plan.unchanged > 0 {
            parts.append("\(plan.unchanged) already \(plan.unchanged == 1 ? "has" : "have") "
                         + "the right number of digits or no number.")
        }
        if !plan.skipped.isEmpty {
            parts.append("\(plan.skipped.count) cannot be renamed.")
        }
        return parts.joined(separator: " ")
    }

    private func renameRow(_ rename: FileNumbering.Rename) -> some View {
        HStack {
            Text(rename.oldName)
            Image(systemName: "arrow.right").foregroundStyle(.secondary)
            Text(rename.newName)
            Spacer()
        }
        .help(rename.oldPath)
    }

    private func fileName(_ path: String) -> String {
        (path as NSString).lastPathComponent
    }
}
