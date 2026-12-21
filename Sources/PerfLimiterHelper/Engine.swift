// Engine.swift — owns the requested configuration and turns it into applied limits.
import Foundation
import Darwin
import PerfLimiterShared

struct PersistedState: Codable {
    var config = LimitConfig()
    // Legacy (helper 1.x) bookkeeping. Read once on upgrade, then cleared; the journal replaced it.
    var savedPowerMode: PowerMode.Values?
    var lpmApplied = false
    var gpuApplied = false
    /// True only when the previous helper stopped normally (system shutdown, restart command).
    var cleanStop: Bool? = nil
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
    private let gpu = GPUCapAdapter()
    private let fans = HelperAdapters.fans()
    private let tempSensor = TemperatureProbe()
    private var hotChecks = 0
    /// The one writer for every persistent system change this helper makes.
    private lazy var core = ControlCoordinator(
        adapters: [gpu, PowerModeAdapter(.ac), PowerModeAdapter(.battery)] + fans,
        store: FileJournalStore(path: PL.journalPath, mode: 0o600),
        log: { Log.write("core: \($0)") })
    private var token: SessionToken?
    /// Managing stops by itself after this moment unless a client checks in again.
    private var leaseUntil = Date.distantPast
    private var rejected: String?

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
            migrateLegacyLocked()
            // Old changes are reconciled before any new baseline can be taken. Limits come back
            // only after a normal stop, and only if "resume after restart" was switched on.
            let resume = st.config.enabled && !st.safeMode && st.cleanStop == true && st.config.resumeAfterRestart == true
            let wasEnabled = st.config.enabled
            st.cleanStop = false
            let report = core.start(adopt: resume)
            if resume, report.clean, let t = core.beginSession(automatic: true) {
                token = t
                st.config.session = t.generation
                leaseUntil = Date().addingTimeInterval(600)
                watchdogPID = Watchdog.spawn()
                applyLocked(reason: "resume after restart")
            } else {
                st.config.enabled = false
                st.config.session = nil
                if wasEnabled && !st.safeMode {
                    event(report.clean ? "Limits were not resumed after the restart — macOS manages performance. Turn them on again when you want them."
                                       : "\(report.pending.count) setting(s) from the previous session still need restoring; limits stay off.")
                }
                watchdogPID = Watchdog.spawn()
            }
            save()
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

    /// Stop of the helper process. With `persistDisabled` (uninstall) everything is restored and
    /// stays off. Otherwise (system shutdown, restart command): process throttles are always
    /// released; persistent settings are restored too unless "resume after restart" is on, in
    /// which case they stay journaled so the next start can verify and adopt or undo them.
    func shutdown(persistDisabled: Bool) {
        q.sync {
            cycler.stop()
            let resume = !persistDisabled && st.config.enabled && st.config.resumeAfterRestart == true && core.mode == .managing
            if !resume {
                let r = core.turnOff(reason: persistDisabled ? "uninstall" : "helper stopping", to: persistDisabled ? .disabled : .monitoring)
                token = nil
                st.config.enabled = false; st.config.session = nil
                if !r.clean { Log.write("shutdown: \(r.pending.count) restore(s) pending") }
            } else {
                try? gpu.release(to: .systemManaged)        // a GPU cap never outlives the helper
            }
            st.cleanStop = !persistDisabled
            Journal.recover(reason: "shutdown")
            event(persistDisabled ? "Helper stopped by uninstaller." : "Helper stopping; live limits released.")
            save()
        }
    }

    // MARK: API

    func status() -> HelperStatus { q.sync { statusLocked() } }

    /// The GPU cap the helper is holding, in W (nil = none).
    var heldGPUCapW: Double? { core.records.first { $0.key == Keys.gpu && $0.phase == .applied }?.applied?.number.map { $0 / 1000 } }

    /// A person (app or CLI) explicitly starts managing. Returns the session number, 0 if refused.
    func begin(minutes: Int) -> UInt64 {
        q.sync {
            st.safeMode = false
            guard let t = core.beginSession() else {
                event("Cannot start: the change journal is unreadable. Nothing will be written.")
                return 0
            }
            token = t
            leaseUntil = Date().addingTimeInterval(Double(min(max(minutes, 1), 720)) * 60)
            return t.generation
        }
    }

    func apply(_ c: LimitConfig) -> HelperStatus {
        q.sync {
            var c = c
            c.cpuLevel = LimitConfig.clampLevel(c.cpuLevel)
            c.gpuLevel = LimitConfig.clampLevel(c.gpuLevel)
            c.gpuReferenceWatts = min(max(c.gpuReferenceWatts, 5), 200)
            c.gpuFloorWatts = min(max(c.gpuFloorWatts, 0.5), 20)
            rejected = nil
            if c.enabled {
                // The fence: only the current session may switch anything on. A request that was
                // queued, delayed or retried from before Off carries an old number and is ignored.
                guard let t = token, core.isCurrent(t), c.session == t.generation else {
                    rejected = "Ignored a request from an ended session (limits were turned off after it was made)."
                    Log.write(rejected!)
                    return statusLocked()
                }
                st.config = c
                // An explicit new request is the person's latest word: fields they had taken back
                // may be managed again.
                if c.automatic != true { for k in Keys.all { core.resume(k) } }
                applyLocked(reason: "request")
            } else {
                let wasManaging = core.mode == .managing || core.mode == .restoring
                st.config = c
                st.config.session = nil
                if wasManaging { releaseLocked(reason: "requested") }
            }
            save()
            return statusLocked()
        }
    }

    func releaseAll(reason: String) -> HelperStatus {
        q.sync {
            st.config.enabled = false
            st.config.session = nil
            let r = releaseLocked(reason: reason)
            event(r.clean ? "Limits off (\(reason)) — macOS manages performance."
                          : "Limits off (\(reason)) — \(r.pending.count) setting(s) still need restoring.")
            save()
            return statusLocked()
        }
    }

    func retryRestore() -> HelperStatus {
        q.sync {
            let r = core.retryPending()
            if !r.items.isEmpty { event(r.clean ? "All settings restored." : "\(r.pending.count) setting(s) still need restoring.") }
            return statusLocked()
        }
    }
    func giveUp(_ key: FieldKey) -> HelperStatus { q.sync { core.giveUp(key); return statusLocked() } }

    func appConnected() { q.sync { appSessions += 1 } }
    /// The app is alive: keep the authorization fresh.
    func heartbeat() { q.async { [self] in if core.mode == .managing { leaseUntil = max(leaseUntil, Date().addingTimeInterval(90)) } } }

    /// An app session ended. Quitting the app always gives the Mac back ("Quit & restore"); so
    /// does a crash. Limits never outlive the app silently.
    func appDisconnected(clean: Bool) {
        q.sync {
            appSessions = max(appSessions - 1, 0)
            guard appSessions == 0, core.mode == .managing else { return }
            st.config.enabled = false; st.config.session = nil
            releaseLocked(reason: clean ? "app quit" : "app stopped unexpectedly")
            event(clean ? "PerfLimiter quit — everything restored." : "PerfLimiter stopped unexpectedly — limits removed (failsafe).")
            save()
        }
    }

    func willSleep() {
        q.sync { cycler.pauseForSleep(true) }
    }
    func didWake() {
        q.async { [self] in
            cycler.pauseForSleep(false)
            // Off stays off across sleep: only a live session re-checks its own writes.
            guard core.mode == .managing else { return }
            gpu.wokeRecently = true
            for f in fans { f.wokeRecently = true }
            reportOverrides(core.observe())
        }
    }

    // MARK: internals

    private func applyLocked(reason: String) {
        let c = st.config
        guard c.enabled, !st.safeMode, let t = token, core.isCurrent(t) else { releaseLocked(reason: "not enabled"); return }
        let cpu = c.effectiveCPU, gpuLevel = c.effectiveGPU

        // GPU — firmware power target.
        if gpuLevel >= 100 || !AGX.isCapSupported {
            core.releaseField(Keys.gpu)
        } else {
            let watts = max(c.gpuFloorWatts, c.gpuReferenceWatts * Double(gpuLevel) / 100)
            let out = core.apply(Keys.gpu, .number((watts * 1000).rounded()), token: t)
            Log.write("GPU cap \(gpuLevel)% → \(Int(watts * 1000)) mW: \(out) [\(reason)]")
        }

        // CPU — Low Power Mode, per power source, each with its own original value.
        for k in [Keys.lpmAC, Keys.lpmBattery] {
            if let th = c.lowPowerModeAtOrBelow, cpu <= th {
                let out = core.apply(k, .number(1), token: t)
                if case .applied = out {} else { Log.write("\(k): \(out)") }
            } else {
                core.releaseField(k)
            }
        }

        // CPU — duty cycling + efficiency-core confinement (approximate budget, self-expiring:
        // a watchdog process resumes everything if the helper dies).
        if cpu < 100 && c.dutyCycleEnabled {
            cycler.configure(level: cpu, confineToEfficiencyCores: cpu <= c.efficiencyCoresAtOrBelow, extraExcluded: c.excludedApps)
        } else {
            cycler.stop()
        }
        Log.write("Applied CPU \(cpu)% GPU \(gpuLevel)% [\(reason)]")

        // Fans last: the first time, macOS needs about 8 s to let go of them, and nothing
        // else should wait for that. One fixed speed for all fans (the unlock is system-wide).
        for f in fans {
            guard let rpm = c.fanRPM else { core.releaseField(f.descriptor.key); continue }
            let out = core.apply(f.descriptor.key, .number(Double(rpm)), token: t)
            if case .applied = out { continue }
            Log.write("\(f.descriptor.key): \(out)")
            if case .failed = out { break }           // the controller said no: do not wait again for the next fan
        }
    }

    @discardableResult
    private func releaseLocked(reason: String) -> RestoreReport {
        cycler.stop()                                   // temporary throttles go first, immediately
        let r = core.turnOff(reason: reason)
        token = nil
        Journal.recover(reason: "release")
        for i in r.items { Log.write("restore \(i.key): \(i.outcome)") }
        return r
    }

    /// One-time upgrade from helper 1.x, which kept flags instead of a journal. Its changes are
    /// undone only where the current value still shows them.
    private func migrateLegacyLocked() {
        guard st.lpmApplied || st.gpuApplied else { return }
        if st.gpuApplied { GPUCap.remove() }
        if st.lpmApplied, let saved = st.savedPowerMode {
            let cur = PowerMode.read()
            PowerMode.set(.init(ac: cur.ac == 1 ? saved.ac : nil, battery: cur.battery == 1 ? saved.battery : nil))
        }
        st.lpmApplied = false; st.gpuApplied = false; st.savedPowerMode = nil
        st.config.enabled = false
        Log.write("Migrated helper 1.x state: its leftover limits were released.")
    }

    /// A fixed fan speed must never keep the Mac hot: above the guard temperature (two checks
    /// in a row) the fans go back to macOS and the fixed speed is switched off.
    private func fanGuard() {
        guard st.config.fanRPM != nil, !fans.isEmpty else { hotChecks = 0; return }
        let hottest = tempSensor.maxCelsius()
        hotChecks = hottest >= Fans.guardCelsius ? hotChecks + 1 : 0
        guard hotChecks >= 2 else { return }
        hotChecks = 0
        st.config.fanRPM = nil
        for f in fans { core.releaseField(f.descriptor.key) }
        event("The chip reached \(Int(hottest)) °C — fans handed back to macOS and the fixed speed switched off.")
        save()
    }

    private func reportOverrides(_ events: [CoreEvent]) {
        guard let last = events.last else { return }
        event(last.text)
        save()
    }

    private func periodic() {
        // Keep the watchdog alive.
        if watchdogPID == 0 || kill(watchdogPID, 0) != 0 {
            var status: Int32 = 0
            if watchdogPID != 0 { waitpid(watchdogPID, &status, WNOHANG) }
            watchdogPID = Watchdog.spawn()
        }
        switch core.mode {
        case .managing:
            // Time-limited authorization, independent of the UI.
            if Date() > leaseUntil {
                st.config.enabled = false; st.config.session = nil
                releaseLocked(reason: "authorization expired")
                event("No PerfLimiter client checked in — limits removed and settings restored.")
                save()
                return
            }
            // A manual change wins at once; only the firmware's own drift is re-asserted.
            reportOverrides(core.observe())
            fanGuard()
        case .recoveryPending:
            let r = core.retryPending()
            if r.clean, !r.items.isEmpty { event("All settings restored."); save() }
        default: break
        }
    }

    private func statusLocked() -> HelperStatus {
        var s = HelperStatus()
        s.config = st.config
        s.applied = st.config.enabled && !st.safeMode && core.mode == .managing
        s.safeMode = st.safeMode
        s.lastEvent = st.lastEvent
        s.totalCores = ProcessInfo.processInfo.processorCount
        s.onlineCores = ProcessInfo.processInfo.activeProcessorCount
        // Report the cap we hold, not the driver's value: with no cap set the firmware's own
        // budget in MaxGPUAbsolutePower moves around and would look like a cap.
        let recs = core.records
        func owned(_ k: FieldKey) -> Bool { recs.contains { $0.key == k && $0.phase == .applied } }
        let gpuApplied = owned(Keys.gpu), lpmApplied = owned(Keys.lpmAC) || owned(Keys.lpmBattery)
        s.gpuCapW = recs.first { $0.key == Keys.gpu && $0.phase == .applied }?.applied?.number.map { $0 / 1000 }
        s.fields = core.status()
        s.coreMode = core.mode.rawValue
        s.session = token?.generation
        s.events = Array(core.events.suffix(20))
        s.rejected = rejected
        s.leaseSeconds = core.mode == .managing ? max(0, leaseUntil.timeIntervalSinceNow) : nil
        let pm = PowerMode.readCached(); s.lowPowerMode = pm.ac == 1 || pm.battery == 1
        let snap = cycler.snapshot()
        s.throttledProcesses = snap.names
        let c = st.config, cpu = c.effectiveCPU, gpu = c.effectiveGPU
        let on = s.applied

        let gpuDetail: String
        if !AGX.isCapSupported { gpuDetail = "This GPU driver has no power-target control." }
        else if let w = s.gpuCapW { gpuDetail = String(format: "Firmware holds GPU power at %.1f W (%d%% of %.0f W).", w, gpu, c.gpuReferenceWatts) }
        else { gpuDetail = "No GPU power cap — macOS decides." }
        s.mechanisms.append(.init(id: "gpu.cap", title: "GPU power cap", kind: .real, available: AGX.isCapSupported,
                                  active: on && gpuApplied, detail: gpuDetail))

        s.mechanisms.append(.init(id: "cpu.lpm", title: "Low Power Mode", kind: .real, available: PowerMode.isSupported,
                                  active: on && lpmApplied,
                                  detail: lpmApplied ? "On — macOS lowers CPU/GPU clocks system-wide."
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
