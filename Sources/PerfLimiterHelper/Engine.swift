// Engine.swift — owns the requested configuration and turns it into applied limits.
import Foundation
import Darwin
import PerfLimiterShared

struct PersistedState: Codable {
    var config = LimitConfig()
    /// powermode values found before we first switched Low Power Mode on.
    var savedPowerMode: PowerMode.Values?
    var lpmApplied = false
    var gpuApplied = false
    var recentStarts: [Date] = []
    var safeMode = false
    var lastEvent = ""
}

final class Engine {
    static let shared = Engine()
    private let q = DispatchQueue(label: "engine")
    private var st = PersistedState()
    private let cycler = DutyCycler()
    private var watchdogPID: pid_t = 0
    private var appSessions = 0
    private var timer: DispatchSourceTimer?
    /// GPU cap the helper intends to hold, in mW (nil = none).
    private var intendedGPUmW: Int64?

    // MARK: lifecycle

    func start() {
        q.sync {
            try? FileManager.default.createDirectory(atPath: PL.stateDir, withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o755])
            load()
            // Anything a previous instance paused is resumed before we do anything else.
            Journal.recover(reason: "helper start")
            // Crash-loop guard: 4 starts within 2 minutes → safe mode (everything released).
            let now = Date()
            st.recentStarts = st.recentStarts.filter { now.timeIntervalSince($0) < 120 } + [now]
            if st.recentStarts.count >= 4 {
                st.safeMode = true
                st.config.enabled = false
                event("Helper restarted \(st.recentStarts.count) times in 2 minutes — all limits removed for safety.")
            }
            save()
            watchdogPID = Watchdog.spawn()
            applyLocked(reason: "boot/start")
        }
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now() + 5, repeating: 5)
        t.setEventHandler { [weak self] in self?.periodic() }
        t.resume()
        timer = t
        // After 90 s of stable running, forget recent starts.
        q.asyncAfter(deadline: .now() + 90) { [weak self] in
            guard let self else { return }
            self.st.recentStarts = []; self.save()
        }
    }

    /// Clean shutdown (SIGTERM, uninstall): release everything that is live, keep the config
    /// on disk so a reboot reapplies it.
    func shutdown(persistDisabled: Bool) {
        q.sync {
            releaseLocked()
            if persistDisabled { st.config.enabled = false }
            event(persistDisabled ? "Helper stopped by uninstaller." : "Helper stopping; live limits released.")
            save()
        }
    }

    // MARK: API

    func status() -> HelperStatus { q.sync { statusLocked() } }

    /// The GPU cap the helper is holding, in W (nil = none).
    var heldGPUCapW: Double? { q.sync { intendedGPUmW.map { Double($0) / 1000 } } }

    func apply(_ c: LimitConfig) -> HelperStatus {
        q.sync {
            var c = c
            c.cpuLevel = LimitConfig.clampLevel(c.cpuLevel)
            c.gpuLevel = LimitConfig.clampLevel(c.gpuLevel)
            c.gpuReferenceWatts = min(max(c.gpuReferenceWatts, 5), 200)
            c.gpuFloorWatts = min(max(c.gpuFloorWatts, 0.5), 20)
            st.config = c
            st.safeMode = false
            applyLocked(reason: "request")
            save()
            return statusLocked()
        }
    }

    func releaseAll(reason: String) -> HelperStatus {
        q.sync {
            st.config.enabled = false
            releaseLocked()
            event("Limits off (\(reason)) — macOS manages performance.")
            save()
            return statusLocked()
        }
    }

    func appConnected() { q.sync { appSessions += 1 } }

    /// An app session ended. `clean` = the app said goodbye first.
    func appDisconnected(clean: Bool) {
        q.sync {
            appSessions = max(appSessions - 1, 0)
            guard appSessions == 0, st.config.enabled else { return }
            if !clean && !st.config.keepOnAppCrash {
                st.config.enabled = false
                releaseLocked()
                event("PerfLimiter quit unexpectedly — limits removed (failsafe).")
                save()
            } else if clean && st.config.onAppQuit == .release {
                st.config.enabled = false
                releaseLocked()
                event("PerfLimiter quit — limits removed (your setting).")
                save()
            }
        }
    }

    func willSleep() {
        q.sync { cycler.pauseForSleep(true) }
    }
    func didWake() {
        q.async { [self] in
            cycler.pauseForSleep(false)
            applyLocked(reason: "wake")
        }
    }

    // MARK: internals

    private func applyLocked(reason: String) {
        let c = st.config
        guard c.enabled, !st.safeMode else { releaseLocked(); return }
        let cpu = c.effectiveCPU, gpu = c.effectiveGPU

        // GPU — real firmware power target.
        if gpu >= 100 {
            if st.gpuApplied || intendedGPUmW != nil { GPUCap.remove() }
            intendedGPUmW = nil; st.gpuApplied = false
        } else if AGX.isCapSupported {
            let watts = max(c.gpuFloorWatts, c.gpuReferenceWatts * Double(gpu) / 100)
            let mW = Int64((watts * 1000).rounded())
            let got = GPUCap.set(milliwatts: mW)
            intendedGPUmW = mW; st.gpuApplied = true
            Log.write("GPU cap \(gpu)% → \(mW) mW (driver now \(got.map(String.init) ?? "?")) [\(reason)]")
        }

        // CPU — Low Power Mode (real, coarse).
        if let th = c.lowPowerModeAtOrBelow, cpu <= th, PowerMode.isSupported {
            if !st.lpmApplied { st.savedPowerMode = PowerMode.read() }
            if !PowerMode.isLow || !st.lpmApplied { PowerMode.setLow() }
            st.lpmApplied = true
        } else {
            restorePowerModeLocked()
        }

        // CPU — duty cycling + efficiency-core confinement (approximate budget).
        if cpu < 100 && c.dutyCycleEnabled {
            cycler.configure(level: cpu, confineToEfficiencyCores: cpu <= c.efficiencyCoresAtOrBelow, extraExcluded: c.excludedApps)
        } else {
            cycler.stop()
        }
        Log.write("Applied CPU \(cpu)% GPU \(gpu)% [\(reason)]")
        save()
    }

    private func releaseLocked() {
        cycler.stop()
        if st.gpuApplied || intendedGPUmW != nil || (GPUCap.current ?? -1) >= 0 {
            // Only remove a cap that is ours or that we would otherwise leave behind.
            if st.gpuApplied || intendedGPUmW != nil { GPUCap.remove() }
        }
        intendedGPUmW = nil
        st.gpuApplied = false
        restorePowerModeLocked()
        Journal.recover(reason: "release")
    }

    private func restorePowerModeLocked() {
        guard st.lpmApplied else { return }
        let saved = st.savedPowerMode ?? PowerMode.Values(ac: 0, battery: 0)
        PowerMode.set(saved)
        st.lpmApplied = false
        st.savedPowerMode = nil
        Log.write("Low Power Mode restored to ac=\(saved.ac.map(String.init) ?? "-") battery=\(saved.battery.map(String.init) ?? "-")")
    }

    private func periodic() {
        // Keep the watchdog alive.
        if watchdogPID == 0 || kill(watchdogPID, 0) != 0 {
            var status: Int32 = 0
            if watchdogPID != 0 { waitpid(watchdogPID, &status, WNOHANG) }
            watchdogPID = Watchdog.spawn()
        }
        guard st.config.enabled, !st.safeMode else { return }
        // Re-assert by force if something (sleep, another tool) changed our levers.
        if let want = intendedGPUmW, GPUCap.current != want {
            Log.write("GPU cap drifted to \(GPUCap.current.map(String.init) ?? "nil") — re-applying \(want) mW")
            GPUCap.set(milliwatts: want)
        }
        if st.lpmApplied && !PowerMode.isLow {
            Log.write("Low Power Mode was switched off externally — re-applying")
            PowerMode.setLow()
        }
    }

    private func statusLocked() -> HelperStatus {
        var s = HelperStatus()
        s.config = st.config
        s.applied = st.config.enabled && !st.safeMode
        s.safeMode = st.safeMode
        s.lastEvent = st.lastEvent
        s.totalCores = ProcessInfo.processInfo.processorCount
        s.onlineCores = ProcessInfo.processInfo.activeProcessorCount
        // Report the cap we hold, not the driver's value: with no cap set the firmware's own
        // budget in MaxGPUAbsolutePower moves around and would look like a cap.
        if let mW = intendedGPUmW { s.gpuCapW = Double(mW) / 1000 }
        s.lowPowerMode = PowerMode.isLow
        let snap = cycler.snapshot()
        s.throttledProcesses = snap.names
        let c = st.config, cpu = c.effectiveCPU, gpu = c.effectiveGPU
        let on = s.applied

        let gpuDetail: String
        if !AGX.isCapSupported { gpuDetail = "This GPU driver has no power-target control." }
        else if let w = s.gpuCapW { gpuDetail = String(format: "Firmware holds GPU power at %.1f W (%d%% of %.0f W).", w, gpu, c.gpuReferenceWatts) }
        else { gpuDetail = "No GPU power cap — macOS decides." }
        s.mechanisms.append(.init(id: "gpu.cap", title: "GPU power cap", kind: .real, available: AGX.isCapSupported,
                                  active: on && st.gpuApplied, detail: gpuDetail))

        s.mechanisms.append(.init(id: "cpu.lpm", title: "Low Power Mode", kind: .real, available: PowerMode.isSupported,
                                  active: on && st.lpmApplied,
                                  detail: st.lpmApplied ? "On — macOS lowers CPU/GPU clocks system-wide."
                                  : c.lowPowerModeAtOrBelow.map { "Switches on at CPU ≤ \($0)%." } ?? "Not used."))

        let dutyDetail: String
        if snap.names.isEmpty { dutyDetail = on && cpu < 100 ? "Watching — no app is over budget." : "Idle." }
        else {
            dutyDetail = String(format: "Running %@ %.0f%% of the time.", snap.names.prefix(4).joined(separator: ", "), cycler.snapshot().fraction * 100)
        }
        s.mechanisms.append(.init(id: "cpu.duty", title: "App pause/resume budget", kind: .approximate,
                                  available: true, active: on && cpu < 100 && c.dutyCycleEnabled, detail: dutyDetail))
        s.mechanisms.append(.init(id: "cpu.ecore", title: "Efficiency-core confinement", kind: .real, available: true,
                                  active: on && snap.confined && !snap.names.isEmpty,
                                  detail: snap.confined ? "Throttled apps run on efficiency cores only." : "Used at CPU ≤ \(c.efficiencyCoresAtOrBelow)%."))
        s.mechanisms.append(.init(id: "cpu.clock", title: "CPU clock / power cap", kind: .readOnly, available: false, active: false,
                                  detail: "Not possible on Apple Silicon: core offlining and the CLPC power target are refused by macOS."))
        s.mechanisms.append(.init(id: "ane", title: "Neural Engine limit", kind: .readOnly, available: false, active: false,
                                  detail: "macOS offers no limit for the Neural Engine. Usage is shown read-only."))
        return s
    }

    private func event(_ s: String) { st.lastEvent = s; Log.write(s) }

    private func load() {
        guard let d = FileManager.default.contents(atPath: PL.statePath),
              let s = try? JSONDecoder().decode(PersistedState.self, from: d) else { return }
        st = s
    }
    private func save() {
        guard let d = try? JSONEncoder().encode(st) else { return }
        try? d.write(to: URL(fileURLWithPath: PL.statePath), options: .atomic)
        chmod(PL.statePath, 0o644)
    }
}
