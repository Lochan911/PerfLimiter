// PanelCheck.swift — developer self-test of the menu-bar panel's window.
//
// Started only with PERFLIMITER_PANELCHECK=1 in the read-only measuring mode (PERFLIMITER_MEASURE=1),
// so nothing reaches the helper. It reads one command per line, changes what the panel shows and
// prints the window against its content. scripts/lab/panel.py opens and closes the real panel.
import SwiftUI
import AppKit

@MainActor
enum PanelCheck {
    static let on = ProcessInfo.processInfo.environment["PERFLIMITER_PANELCHECK"] == "1" && AppModel.measureMode

    static func start(_ m: AppModel) {
        guard on else { return }
        Thread.detachNewThread {
            while let line = readLine() {
                let w = line.split(separator: " ").map(String.init)
                DispatchQueue.main.async { MainActor.assumeIsolated { run(w, m) } }
            }
            exit(0)
        }
    }

    private static func run(_ w: [String], _ m: AppModel) {
        let yes = w.count > 1 && w[1] == "1"
        switch w.first {
        case "card": m.helperOutdated = yes
        case "reminder": m.reminderText = yes ? "A reminder, as long as a real one, to see what the panel does with it." : nil
        case "details": m.showDetails = yes
        case "warning": m.overclockAsking = yes
        case "watch": watch(m)
        case "flash": print(String(format: "strip: longest %.0f ms, %d corrections in %.1f s", longest * 1000, PanelFit.Fitter.corrections - before, now() - began)); fflush(stdout)
        case "note": note(m, w.dropFirst().joined(separator: " "))
        default: exit(0)
        }
    }

    // How long a see-through strip was there at a stretch, looked at 120 times a second.
    private static var longest = 0.0, since: Double?, before = 0, began = 0.0, timer: Timer?
    private static func now() -> Double { ProcessInfo.processInfo.systemUptime }
    private static func watch(_ m: AppModel) {
        longest = 0; since = nil; before = PanelFit.Fitter.corrections; began = now(); timer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 120, repeats: true) { _ in MainActor.assumeIsolated {
            guard let p = NSApp.windows.first(where: { $0.className.contains("MenuBarExtraWindow") }), p.isVisible, p.frame.height - m.panelDrawn.height > 1 else { since = nil; return }
            if since == nil { since = now() }
            longest = max(longest, now() - since! + 1.0 / 120)
        } }
        RunLoop.main.add(t, forMode: .common); timer = t
    }

    /// "gap" is the see-through strip between the top of the window and the content in it.
    private static func note(_ m: AppModel, _ label: String) {
        guard let p = NSApp.windows.first(where: { $0.className.contains("MenuBarExtraWindow") }), let c = p.contentView else { return print("\(label): no panel") }
        let drawn = m.panelDrawn, screen = p.screen?.visibleFrame ?? .zero
        print(String(format: "%@: shown %d top %.0f of %.0f, window %.0f, content %.0f, drawn %.0f, gap %.0f, room %.0f, needs %.0f, card %d", label as NSString, p.isVisible ? 1 : 0,
                     p.frame.maxY, screen.maxY, p.frame.height, c.frame.height, drawn.height, p.frame.height - drawn.height, screen.height - 12, m.panelHeight + 42, m.helperOutdated || !m.helperInstalled ? 1 : 0))
        fflush(stdout)
    }
}
