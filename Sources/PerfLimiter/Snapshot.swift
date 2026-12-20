// Snapshot.swift — renders the popover and settings tabs to PNG for documentation.
import SwiftUI
import AppKit

@MainActor
enum Snapshot {
    static func run(into dir: String) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: .darkAqua)
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let model = Shared.model
        let wait = Double(ProcessInfo.processInfo.environment["PERFLIMITER_SNAPSHOT_WAIT"] ?? "") ?? 20

        // Let telemetry fill the graphs before rendering.
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            MainActor.assumeIsolated {
                render(PopoverView().environmentObject(model), name: "popover", in: dir)
                renderTabs(["monitor"], model: model, dir: dir)
            }
        }
        app.run()
    }

    private static func renderTabs(_ tabs: [String], model: AppModel, dir: String) {
        guard let tab = tabs.first else { NSApp.terminate(nil); return }
        model.settingsTab = tab
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            MainActor.assumeIsolated {
                render(SettingsView().environmentObject(model), name: "settings-\(tab)", in: dir)
                renderTabs(Array(tabs.dropFirst()), model: model, dir: dir)
            }
        }
    }

    private static func render<V: View>(_ view: V, name: String, in dir: String) {
        let framed = view
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: framed)
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        window.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
        host.display()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
            print("wrote \(name).png \(Int(size.width))x\(Int(size.height))")
        }
        window.orderOut(nil)
    }
}
