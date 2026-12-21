// PerfLimiter — menu-bar app that limits CPU and GPU performance on Apple Silicon.
import SwiftUI
import AppKit
import Combine
import PerfLimiterShared

@MainActor
enum Shared {
    static let model = AppModel()
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillTerminate(_ notification: Notification) {
        // Tell the helper this is a normal quit, not a crash.
        MainActor.assumeIsolated { Shared.model.extraBrightness.stop(); Shared.model.restoreUserControls(reason: "quit"); Shared.model.flushHistory(); Shared.model.helper.sayGoodbye() }
    }
}

struct PerfLimiterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    // Deliberately not observed here: the app's scenes must not be rebuilt every time a reading changes.
    private let model = Shared.model

    var body: some Scene {
        MenuBarExtra {
            PopoverView().environmentObject(model)
        } label: {
            MenuBarLabel(bar: model.menuBar, requests: model.openSettingsRequests)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView().environmentObject(model)
        }
    }
}

struct MenuBarLabel: View {
    @ObservedObject var bar: MenuBarState
    let requests: PassthroughSubject<Void, Never>
    @Environment(\.openSettings) private var openSettings
    var body: some View {
        let c = bar.content
        Group {
            if let text = c.text {
                HStack(spacing: 3) {
                    Image(systemName: c.symbol)
                    Text(text).font(.system(size: 11, weight: c.bold ? .semibold : .medium).monospacedDigit())
                }
            } else {
                Image(systemName: c.symbol)
            }
        }
        .onReceive(requests) { NSApp.activate(ignoringOtherApps: true); openSettings() }
    }
}

// PERFLIMITER_SNAPSHOT_DIR=<dir> renders the real views with live data to PNG files
// (used for the README screenshots) and exits. Nothing is sent to the helper.
if let dir = ProcessInfo.processInfo.environment["PERFLIMITER_SNAPSHOT_DIR"] {
    MainActor.assumeIsolated { Snapshot.run(into: dir) }
} else {
    PerfLimiterApp.main()
}
