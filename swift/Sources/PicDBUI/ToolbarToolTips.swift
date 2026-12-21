import AppKit
import SwiftUI

/// Hover tips for the window's toolbar items, by item label. SwiftUI's
/// `.help` on a toolbar button does not reach the `NSToolbarItem`, so
/// hovering a toolbar icon showed nothing; AppKit shows `toolTip`.
/// Keep `.help` as well: it is the accessibility hint.
struct ToolbarToolTips: NSViewRepresentable {
    let tips: [String: String]

    func makeNSView(context: Context) -> TipView { TipView() }

    func updateNSView(_ view: TipView, context: Context) {
        view.tips = tips
        view.applyLater()
    }

    final class TipView: NSView {
        var tips: [String: String] = [:]
        private var observer: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            guard let toolbar = window?.toolbar else { return }
            // SwiftUI adds the items after the view appears and again when
            // the toolbar content changes.
            observer = NotificationCenter.default.addObserver(
                forName: NSToolbar.willAddItemNotification, object: toolbar, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.applyLater() }
            }
            applyLater()
        }

        /// After the current update: new items get their label first.
        func applyLater() {
            Task { @MainActor [weak self] in self?.apply() }
        }

        private func apply() {
            for item in window?.toolbar?.items ?? [] {
                if let tip = tips[item.label], item.toolTip != tip { item.toolTip = tip }
            }
        }

        isolated deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }
    }
}
