// ExtraBrightness.swift — lets the whole screen use the extra brightness macOS keeps for HDR video.
//
// A 2-point window shows HDR content, so macOS itself raises the backlight. A scaled colour table
// then makes ordinary windows use that headroom, never more of it than macOS reports. macOS stays in
// charge of the panel: when it takes headroom away (heat, power), the boost shrinks with it.
// Nothing is stored in the system. macOS drops the table when PerfLimiter ends, also after a crash.
import AppKit
import Metal
import QuartzCore
import SwiftUI
import PerfLimiterShared

@MainActor
final class ExtraBrightness: ObservableObject {
    @Published private(set) var on = false
    @Published private(set) var factor = 1.0
    @Published var asking = false
    @Published private(set) var note: String?
    /// The checkbox in the warning: set the normal brightness to maximum first. On unless switched off.
    static let maxFirstKey = "extraBrightness.maxFirst"
    static var maxFirst: Bool { UserDefaults.standard.object(forKey: maxFirstKey) as? Bool ?? true }
    /// The brightness from before, kept on disk so that it also comes back after a crash.
    private static let originalKey = "extraBrightness.originalPercent"
    /// Checked every 2 seconds while the boost is on.
    var stopReason: () -> String? = { nil }
    var log: (String) -> Void = { _ in }

    private var window: NSWindow?, layer: CAMetalLayer?, queue: MTLCommandQueue?
    private var base: (r: [CGGammaValue], g: [CGGammaValue], b: [CGGammaValue])?
    private var timer: Timer?, observers: [(NotificationCenter, NSObjectProtocol)] = []

    private static func displayID(_ s: NSScreen) -> CGDirectDisplayID? {
        (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
    private static var screen: NSScreen? { NSScreen.screens.first { displayID($0).map { CGDisplayIsBuiltin($0) != 0 } ?? false } }
    /// Which displays are connected, and at which size.
    private static var displays: [String] { NSScreen.screens.map { "\(displayID($0) ?? 0) \($0.frame)" }.sorted() }
    /// The screen it works on and what macOS reports for it now.
    static var displayText: String? {
        screen.map { BoostRule.headroomText(display: $0.localizedName, potential: $0.maximumPotentialExtendedDynamicRangeColorComponentValue, now: $0.maximumExtendedDynamicRangeColorComponentValue) }
    }
    /// Only XDR screens report more than twice the normal brightness as possible.
    static var supported: Bool { (screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1) > 2 }

    func switched(_ want: Bool) {
        note = nil
        if want { asking = true } else { asking = false; stop() }
    }

    func start() {
        asking = false
        guard !on, !HelperClient.readOnly else { return }
        if let why = stopReason() { note = "Not turned on: \(why)."; return }
        guard let s = Self.screen, let id = Self.displayID(s), Self.supported, let table = Self.readTable(id), openWindow(on: s) else {
            note = "This screen did not accept extra brightness."; closeWindow(); return
        }
        base = table; on = true; note = nil
        let raised = Self.maxFirst && raiseBrightness()
        if Self.maxFirst && !raised { note = "On, but the normal brightness could not be set to maximum." }
        log("Extra brightness turned on" + (raised ? ", with the normal brightness at maximum." : "."))
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        let ws = NSWorkspace.shared.notificationCenter, nc = NotificationCenter.default
        func watch(_ c: NotificationCenter, _ n: Notification.Name, _ why: String) {
            observers.append((c, c.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.stop(why) } }))
        }
        watch(ws, NSWorkspace.willSleepNotification, "the Mac went to sleep")
        watch(ws, NSWorkspace.screensDidSleepNotification, "the screen went to sleep")
        // macOS sends this also when it raises the backlight for the boost itself, so only a real change of displays ends it.
        let before = Self.displays
        observers.append((nc, nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if Self.displays == before { self?.tick() } else { self?.stop("the displays changed") } }
        }))
        for delay in [0.6, 1.2, 1.8] { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.tick() } }
    }

    func stop(_ why: String? = nil) {
        guard on else { return }
        on = false; factor = 1; base = nil
        timer?.invalidate(); timer = nil
        observers.forEach { $0.0.removeObserver($0.1) }; observers = []
        CGDisplayRestoreColorSyncSettings()
        closeWindow()
        restoreBrightness()
        note = why.map { "Switched off: \($0)." }
        log("Extra brightness turned off" + (why.map { ": \($0)." } ?? "."))
    }

    /// Launch: a run that crashed may have left the brightness at maximum. Also tried again whenever
    /// the screen wakes, because a sleeping screen does not take a new brightness.
    func recover() {
        guard !HelperClient.readOnly else { return }
        restoreBrightness()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self, !self.on { self.restoreBrightness() } }
        }
    }
    private func raiseBrightness() -> Bool {
        guard let d = DisplayBrightness.builtin, DisplayBrightness.canChange(d), let now = DisplayBrightness.percent(d) else { return false }
        if now >= 99 { return true }
        // A value still waiting to be put back is the real original; it is not replaced.
        if UserDefaults.standard.object(forKey: Self.originalKey) == nil { UserDefaults.standard.set(now, forKey: Self.originalKey) }
        guard DisplayBrightness.set(d, percent: 100) else { UserDefaults.standard.removeObject(forKey: Self.originalKey); return false }
        return true
    }
    private func restoreBrightness() {
        guard let original = UserDefaults.standard.object(forKey: Self.originalKey) as? Double,
              let d = DisplayBrightness.builtin, DisplayBrightness.canChange(d), let now = DisplayBrightness.percent(d) else { return }
        if BoostRule.restoresBrightness(original: original, now: now), !DisplayBrightness.set(d, percent: original) { return }
        UserDefaults.standard.removeObject(forKey: Self.originalKey)
    }

    private func tick() {
        guard on, let base, let s = Self.screen, let id = Self.displayID(s) else { if on { stop("the built-in screen is not available") }; return }
        if let why = stopReason() { stop(why); return }
        draw()
        let f = BoostRule.factor(headroom: s.maximumExtendedDynamicRangeColorComponentValue)
        // Written again only when something changed: the headroom, or another app replaced the table.
        if abs(f - factor) < 0.01, let now = Self.readTable(id)?.g.last, abs(Double(now) - Double(base.g.last ?? 1) * f) < 0.02 { return }
        func scaled(_ t: [CGGammaValue]) -> [CGGammaValue] { t.map { $0 * CGGammaValue(f) } }
        guard CGSetDisplayTransferByTable(id, UInt32(base.r.count), scaled(base.r), scaled(base.g), scaled(base.b)) == .success else { stop("macOS refused the colour table"); return }
        factor = f
    }

    static func readTable(_ id: CGDirectDisplayID) -> (r: [CGGammaValue], g: [CGGammaValue], b: [CGGammaValue])? {
        let size = 256
        var r = [CGGammaValue](repeating: 0, count: size), g = r, b = r, n: UInt32 = 0
        guard CGGetDisplayTransferByTable(id, UInt32(size), &r, &g, &b, &n) == .success, n > 1 else { return nil }
        return (Array(r.prefix(Int(n))), Array(g.prefix(Int(n))), Array(b.prefix(Int(n))))
    }
    /// The top of the table in use now: 1.0 is normal. For the self-test.
    static var tableTop: Double? { screen.flatMap(displayID).flatMap(readTable)?.g.last.map(Double.init) }

    private func openWindow(on s: NSScreen) -> Bool {
        guard let dev = MTLCreateSystemDefaultDevice(), let q = dev.makeCommandQueue() else { return false }
        let l = CAMetalLayer()
        l.device = dev; l.pixelFormat = .rgba16Float; l.wantsExtendedDynamicRangeContent = true
        l.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3); l.drawableSize = CGSize(width: 4, height: 4)
        let w = NSWindow(contentRect: NSRect(x: s.frame.minX, y: s.frame.minY, width: 2, height: 2), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.level = .screenSaver; w.ignoresMouseEvents = true; w.isOpaque = false; w.backgroundColor = .clear
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let v = NSView(); v.wantsLayer = true; v.layer = l; w.contentView = v
        window = w; layer = l; queue = q
        w.orderFrontRegardless(); draw()
        return true
    }
    private func closeWindow() { window?.orderOut(nil); window = nil; layer = nil; queue = nil }
    private func draw() {
        guard let d = layer?.nextDrawable(), let cb = queue?.makeCommandBuffer() else { return }
        let p = MTLRenderPassDescriptor(), c = p.colorAttachments[0]!
        c.texture = d.texture; c.loadAction = .clear; c.storeAction = .store
        c.clearColor = MTLClearColor(red: 4, green: 4, blue: 4, alpha: 1)
        cb.makeRenderCommandEncoder(descriptor: p)?.endEncoding(); cb.present(d); cb.commit()
    }
}

/// The switch in the panel, with its warning.
struct ExtraBrightnessRow: View {
    @ObservedObject var boost: ExtraBrightness
    @AppStorage(ExtraBrightness.maxFirstKey) private var maxFirst = true

    private var line: String {
        if let n = boost.note { return n }
        guard boost.on else { return "Brighter than macOS normally allows." }
        return boost.factor > 1.01 ? String(format: "On · screen signal raised to %.0f %%", boost.factor * 100) : "On · waiting for macOS to allow more"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: Binding(get: { boost.on || boost.asking }, set: { boost.switched($0) })) {
                    HStack(spacing: 8) {
                        Image(systemName: "sun.max.fill").foregroundStyle(boost.on ? Color.yellow : .orange).frame(width: 16)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Extra brightness").font(.system(size: 12.5, weight: .semibold))
                            Text(line).font(.system(size: 10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .toggleStyle(.switch).tint(.orange)
                if boost.asking { warning.transition(.opacity) }
        }
    }
    private var warning: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label("Read this before you turn it on", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .bold)).foregroundStyle(.red)
            WarningLine("sun.max.fill", "The whole screen uses the brightness macOS keeps for HDR video. In a dark room that is uncomfortable for your eyes.")
            WarningLine("thermometer.high", "The screen gets warmer and uses clearly more power. Apple does not plan for this all day long: use it for sunlight, not as a habit.")
            if let d = ExtraBrightness.displayText { WarningLine("display", d) }
            WarningLine("photo", "HDR videos and very bright pictures lose detail in the highlights. Do not judge colours while it is on.")
            WarningLine("arrow.uturn.backward", "It ends by itself when the Mac gets too hot, sleeps, changes displays, has 20 % battery or less, or when PerfLimiter dims the display. Quitting PerfLimiter ends it too. A brightness you set by hand stays.")
            Toggle("Set the normal brightness to maximum first", isOn: $maxFirst).toggleStyle(.checkbox).font(.system(size: 11.5))
                .help("For the brightest picture. Your earlier brightness comes back when Extra brightness ends, unless you changed it in between.")
            HStack {
                Button("Cancel") { boost.asking = false }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Turn it on") { boost.start() }.buttonStyle(.borderedProminent).tint(.red)
            }
            .controlSize(.small).padding(.top, 2)
        }
        .padding(.top, 2)
    }
}

struct WarningLine: View {
    let symbol: String, text: String
    init(_ symbol: String, _ text: String) { self.symbol = symbol; self.text = text }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: symbol).font(.system(size: 10.5)).foregroundStyle(.orange).frame(width: 16)
            Text(text).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
        }
    }
}
