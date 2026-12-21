// WindowVisibility.swift — draw the menu-bar panel only while it is on screen.
//
// A closed menu-bar panel still exists, and SwiftUI kept laying out, animating and drawing it
// once a second: measured at 26 % of one CPU core with nothing visible. The content is now
// swapped for an empty box of the same size while the window is hidden or fully covered.
import SwiftUI
import AppKit

struct WindowVisibilityReader: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> Tracker { let v = Tracker(); v.onChange = onChange; return v }
    func updateNSView(_ v: Tracker, context: Context) { v.onChange = onChange }

    final class Tracker: NSView {
        var onChange: ((Bool) -> Void)?
        private var tokens: [NSObjectProtocol] = []
        private var last: Bool?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            tokens.forEach(NotificationCenter.default.removeObserver); tokens = []
            guard let w = window else { report(false); return }
            let names: [Notification.Name] = [NSWindow.didChangeOcclusionStateNotification, NSWindow.didBecomeKeyNotification,
                                              NSWindow.didBecomeMainNotification, NSWindow.willCloseNotification]
            for n in names {
                tokens.append(NotificationCenter.default.addObserver(forName: n, object: w, queue: .main) { [weak self] note in
                    let name = note.name
                    MainActor.assumeIsolated { self?.evaluate(name) }
                })
            }
            evaluate(nil)
        }

        private func evaluate(_ name: Notification.Name?) {
            guard let w = window, name != NSWindow.willCloseNotification else { report(false); return }
            // Becoming key means the user is looking at it, even if the occlusion state lags a moment.
            let key = name == NSWindow.didBecomeKeyNotification || name == NSWindow.didBecomeMainNotification
            report(w.isVisible && (key || w.occlusionState.contains(.visible)))
        }

        private func report(_ v: Bool) {
            guard v != last else { return }
            last = v
            let f = onChange
            DispatchQueue.main.async { f?(v) }
        }

        deinit { tokens.forEach(NotificationCenter.default.removeObserver) }
    }
}
