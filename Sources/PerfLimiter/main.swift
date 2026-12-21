// PerfLimiter — menu-bar app that limits CPU and GPU performance on Apple Silicon.
import SwiftUI
import AppKit
import PerfLimiterShared

@MainActor
enum Shared {
    static let model = AppModel()
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillTerminate(_ notification: Notification) {
        // Tell the helper this is a normal quit, not a crash.
        MainActor.assumeIsolated { Shared.model.restoreUserControls(reason: "quit"); Shared.model.flushHistory(); Shared.model.helper.sayGoodbye() }
    }
}

struct PerfLimiterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = Shared.model

    var body: some Scene {
        MenuBarExtra {
            PopoverView().environmentObject(model)
        } label: {
            MenuBarLabel().environmentObject(model)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView().environmentObject(model)
        }
    }
}

struct MenuBarLabel: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let c = model.config
        if c.enabled && model.helperReachable {
            let text = c.linked ? "\(c.cpuLevel)%" : "\(c.cpuLevel)·\(c.gpuLevel)"
            HStack(spacing: 3) {
                Image(systemName: "gauge.with.dots.needle.33percent")
                Text(text).font(.system(size: 11, weight: .semibold).monospacedDigit())
            }
        } else if model.menuBarStyle != "icon" {
            let s = model.sample
            let text = model.menuBarStyle == "cpu" ? String(format: "%.0f%%", s.cpuUsage * 100)
                : String(format: "%.0f·%.0f", s.cpuUsage * 100, s.gpuUsage * 100)
            HStack(spacing: 3) {
                Image(systemName: "gauge.with.dots.needle.67percent")
                Text(text).font(.system(size: 11, weight: .medium).monospacedDigit())
            }
        } else {
            Image(systemName: "gauge.with.dots.needle.67percent")
        }
    }
}

// PERFLIMITER_SNAPSHOT_DIR=<dir> renders the real views with live data to PNG files
// (used for the README screenshots) and exits. Nothing is sent to the helper.
if let dir = ProcessInfo.processInfo.environment["PERFLIMITER_SNAPSHOT_DIR"] {
    MainActor.assumeIsolated { Snapshot.run(into: dir) }
} else {
    PerfLimiterApp.main()
}
