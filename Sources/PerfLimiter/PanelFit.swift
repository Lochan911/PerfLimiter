// PanelFit.swift — keep the menu-bar panel's window exactly as tall as what it shows.
//
// macOS sizes the window of a menu-bar panel from SwiftUI's layout, but on macOS 27 it often keeps an
// older, taller size when the content gets shorter: a card goes away, a section closes. The content
// then sits at the bottom of the window, with a see-through strip under the menu bar. This view lies
// behind the content, so it always has the content's size, and gives the window the same height. The
// top edge stays where macOS put it.
import SwiftUI
import AppKit
import PerfLimiterCore

struct PanelFit: NSViewRepresentable {
    /// Told how tall the panel may get on the screen it is really on. With two screens that need not be the one in use.
    var onRoom: (CGFloat) -> Void = { _ in }
    func makeNSView(context: Context) -> Fitter { let v = Fitter(); v.onRoom = onRoom; return v }
    func updateNSView(_ v: Fitter, context: Context) { v.onRoom = onRoom; v.schedule() }

    final class Fitter: NSView {
        private var tokens: [NSObjectProtocol] = []
        var onRoom: (CGFloat) -> Void = { _ in }
        private var waiting = false, recent: [TimeInterval] = []
        static private(set) var corrections = 0            // read by PanelCheck

        override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); schedule() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            tokens.forEach(NotificationCenter.default.removeObserver); tokens = []
            // Only the menu-bar panel. The same content is also shown in ordinary windows for measurements and pictures.
            guard let w = window, w.className.contains("MenuBarExtraWindow") else { return }
            for n in [NSWindow.didResizeNotification, NSWindow.didBecomeKeyNotification, NSWindow.didChangeOcclusionStateNotification, NSWindow.didChangeScreenNotification, NSWindow.didMoveNotification] {
                tokens.append(NotificationCenter.default.addObserver(forName: n, object: w, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.schedule() } })
            }
            // Another resolution, another arrangement, a monitor plugged in or out.
            tokens.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.schedule() } })
            schedule()
        }

        /// After the present layout pass: a window must not be resized in the middle of one.
        func schedule() {
            guard !tokens.isEmpty, !waiting else { return }
            waiting = true
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.waiting = false; self?.fit() } }
        }

        private func fit() {
            if let w = window, let r = PanelFrame.room(under: w.frame, on: w.screen?.visibleFrame) { onRoom(r) }
            guard let w = window, let f = PanelFrame.fitted(w.frame, to: bounds.height) else { return }
            // An animation needs one step per picture. If macOS ever insisted on another size, slow down instead of flickering, but never stop.
            let now = ProcessInfo.processInfo.systemUptime
            recent = recent.filter { now - $0 < 1 }
            guard recent.count < 150 else {
                waiting = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in MainActor.assumeIsolated { self?.waiting = false; self?.fit() } }
                return
            }
            recent.append(now); Self.corrections += 1
            w.setFrame(f, display: true)
        }

        deinit { tokens.forEach(NotificationCenter.default.removeObserver) }
    }
}
