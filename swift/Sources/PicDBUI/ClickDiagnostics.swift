// Diagnosis of lost mouse clicks: in full screen, clicks sometimes stopped
// reaching the picture table and the Description field (buttons, checkboxes
// and split view dividers still worked; switching Spaces repaired it). A
// click on a view that takes the keyboard focus (table, thumbnails, text
// view or text field) must give it the focus; when it does not, the window
// state is logged as a warning, so the log file shows what went wrong.

import AppKit
import Logging

@MainActor
public enum ClickDiagnostics {
    private static var monitor: Any?
    /// The focus-taking view under the last mouse-down, with its window.
    private static var pending: (target: NSView, hit: NSView?, window: NSWindow)?
    private static let logger = Logger(label: "picdb.ui.clicks")

    /// Watch left clicks in all windows of the app. Call once at launch.
    public static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) {
            event in
            MainActor.assumeIsolated { observe(event) }
            return event
        }
    }

    private static func observe(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            pending = nil
            guard let window = event.window, !event.modifierFlags.contains(.control),
                  let root = window.contentView?.superview ?? window.contentView
            else { return }
            let point = event.locationInWindow
            let hit = root.hitTest(root.superview.map { $0.convert(point, from: nil) } ?? point)
            logger.debug("Click: hit \(chain(hit)), focus \(describe(window.firstResponder))")
            if hit is NSScroller { return }
            guard let target = focusTaker(in: root, at: point) else { return }
            pending = (target, hit, window)
        case .leftMouseUp:
            guard let (target, hit, window) = pending else { return }
            pending = nil
            // After AppKit has handled the click.
            Task { @MainActor in
                guard !isFocused(target, in: window) else { return }
                logger.warning("Click did not reach \(describe(target)): \(state(hit: hit, window: window))")
            }
        default:
            break
        }
    }

    /// The frontmost visible table, collection view, text view or text field
    /// at a point in window coordinates.
    static func focusTaker(in view: NSView, at point: NSPoint) -> NSView? {
        guard !view.isHidden, view.alphaValue > 0 else { return nil }
        for subview in view.subviews.reversed() {
            if let found = focusTaker(in: subview, at: point) { return found }
        }
        let takesFocus = view is NSTableView || view is NSCollectionView || view is NSTextView
            || (view as? NSTextField)?.isEditable == true
        guard takesFocus else { return nil }
        // visibleRect can reach beyond the bounds (text fields).
        let visible = view.convert(view.visibleRect.intersection(view.bounds), to: nil)
        return !visible.isEmpty && visible.contains(point) ? view : nil
    }

    /// Whether the view or a view inside it has the focus; for a text field,
    /// its field editor.
    static func isFocused(_ view: NSView, in window: NSWindow) -> Bool {
        guard let responder = window.firstResponder else { return false }
        if responder === view { return true }
        if let responderView = responder as? NSView, responderView.isDescendant(of: view) {
            return true
        }
        return (responder as? NSTextView)?.delegate as AnyObject? === view
    }

    private static func state(hit: NSView?, window: NSWindow) -> String {
        let app = NSApplication.shared
        let mouse = NSEvent.mouseLocation
        let under = NSWindow.windowNumber(at: mouse, belowWindowWithWindowNumber: 0)
        let visible = app.windows.filter(\.isVisible).map { w in
            "\(describe(w)) #\(w.windowNumber) level \(w.level.rawValue) \(NSStringFromRect(w.frame))"
                + (w.isKeyWindow ? " key" : "") + (w.isMainWindow ? " main" : "")
        }
        return [
            "hit \(chain(hit))",
            "focus \(describe(window.firstResponder))",
            "window \(describe(window)) #\(window.windowNumber) key \(window.isKeyWindow)"
                + " main \(window.isMainWindow)"
                + " fullScreen \(window.styleMask.contains(.fullScreen))"
                + " sheet \(describe(window.attachedSheet))",
            "app active \(app.isActive) key \(describe(app.keyWindow))"
                + " modal \(describe(app.modalWindow))",
            "window under mouse #\(under)",
            "visible windows [\(visible.joined(separator: "; "))]",
        ].joined(separator: ", ")
    }

    /// The class of a view and its ancestors, innermost first.
    private static func chain(_ view: NSView?) -> String {
        guard let view else { return "nothing" }
        let ancestors = sequence(first: view, next: \.superview).prefix(6)
        return ancestors.map { describe($0) }.joined(separator: " < ")
    }

    private static func describe(_ object: AnyObject?) -> String {
        object.map { String(describing: type(of: $0)) } ?? "none"
    }
}
