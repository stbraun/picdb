// Name field of the Find Person sheet and the group filter: a combo box that completes the names
// of persons in the database while typing and lists them.

import AppKit
import SwiftUI

struct PersonNameField: NSViewRepresentable {
    @Binding var name: String
    /// Known names, sorted.
    let names: [String]
    var placeholder = ""
    /// The field takes the keyboard focus whenever this changes.
    var focusID: Int?
    /// Return, or a name chosen from the list. Without it, Return goes to
    /// the default button.
    var onSubmit: (() -> Void)?
    @Environment(\.isEnabled) private var isEnabled

    /// The known name that `text` starts, regardless of case. A complete
    /// name stays: "Ann" is not turned into "Anna" if both are known.
    nonisolated static func completion(of text: String, in names: [String]) -> String? {
        guard !text.isEmpty else { return nil }
        if let exact = names.first(where: {
            $0.compare(text, options: .caseInsensitive) == .orderedSame
        }) { return exact }
        return names.first { name in
            guard let range = name.range(of: text, options: [.anchored, .caseInsensitive])
            else { return false }
            // The combo box selects the rest of the name by length.
            return name[range].utf16.count == text.utf16.count
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(name: $name) }

    func makeNSView(context: Context) -> NSComboBox {
        let box = NSComboBox()
        box.usesDataSource = true
        box.completes = true
        box.numberOfVisibleItems = 10
        box.placeholderString = placeholder
        box.setAccessibilityLabel(placeholder)
        box.dataSource = context.coordinator
        box.delegate = context.coordinator
        if onSubmit != nil {
            box.target = context.coordinator
            box.action = #selector(Coordinator.submit(_:))
        }
        box.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return box
    }

    func updateNSView(_ box: NSComboBox, context: Context) {
        let coordinator = context.coordinator
        coordinator.name = $name
        coordinator.onSubmit = onSubmit
        if coordinator.names != names {
            coordinator.names = names
            box.reloadData()
        }
        // While an edit is on its way to the model, its text is outdated.
        if !coordinator.isReporting, box.stringValue != name { box.stringValue = name }
        box.isEnabled = isEnabled
        if isEnabled, let focusID, coordinator.focusedID != focusID {
            coordinator.focusedID = focusID
            Task { @MainActor in box.window?.makeFirstResponder(box) }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSComboBoxDataSource, NSComboBoxDelegate {
        var name: Binding<String>
        var names: [String] = []
        var focusedID: Int?
        var onSubmit: (() -> Void)?
        private(set) var isReporting = false

        init(name: Binding<String>) { self.name = name }

        func numberOfItems(in comboBox: NSComboBox) -> Int { names.count }

        func comboBox(_ comboBox: NSComboBox, objectValueForItemAt index: Int) -> Any? {
            names.indices.contains(index) ? names[index] : nil
        }

        func comboBox(_ comboBox: NSComboBox, completedString string: String) -> String? {
            PersonNameField.completion(of: string, in: names)
        }

        func comboBox(_ comboBox: NSComboBox, indexOfItemWithStringValue string: String) -> Int {
            names.firstIndex { $0.compare(string, options: .caseInsensitive) == .orderedSame }
                ?? NSNotFound
        }

        /// After the pending `report`, with the final text in the model.
        @objc func submit(_ box: NSComboBox) {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if name.wrappedValue != box.stringValue { name.wrappedValue = box.stringValue }
                onSubmit?()
            }
        }

        // Both are sent before the combo box has its final text (completed
        // or chosen), so it is read on the next main-loop turn.
        func controlTextDidChange(_ notification: Notification) { report(notification) }
        func comboBoxSelectionDidChange(_ notification: Notification) { report(notification) }

        private func report(_ notification: Notification) {
            guard let box = notification.object as? NSComboBox else { return }
            isReporting = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                isReporting = false
                let text = box.stringValue
                if name.wrappedValue != text { name.wrappedValue = text }
            }
        }
    }
}
