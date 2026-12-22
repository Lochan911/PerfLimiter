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
    let q = DispatchQueue(label: "engine")
    var st = PersistedState()
    /// The one scheduler for the Mac-wide CPU limit and the app budgets.
    let limiter = ProcessLimiter()
    /// App budgets: whose they are and when they end. In memory only (Engine+Apps.swift).
    var book = AppRuleBook()
    var appJobs: [UUID: ProcessLimiter.App] = [:], appExcluded: [String] = []
    var appTimer: DispatchSourceTimer?
    let gate = AppGate()
    private var appSessions = 0
    private var timer: DispatchSourceTimer?
    private let gpu = GPUCapAdapter()
    private let fans = HelperAdapters.fans()
    private let tempSensor = TemperatureProbe()
    /// All fans as one decision, with the temperature rules (PerfLimiterCore/FanGroup.swift).
    private lazy var fanGroup = FanGroup(coordinator: core, adapters: fans, driver: Fans.driver, safety: Fans.safety,
                                         sensors: { [tempSensor] in FanSensors(celsius: tempSensor.maxCelsius(), pressure: Engine.thermalPressure()) })
    /// A speed was held before sleep; it returns only after a client checks in again.
    private var fanReapplyAfterWake = false
    /// The speeds last confirmed on the fans (nil = macOS manages them); only for the event text.
    private var fanSpeedsHeld: [Int]? = nil
    /// Off, Quit, sleep or shutdown waiting for the queue: a fan wait in progress gives up at once.
    private let urgentLock = NSLock()
    private var urgentWaiting = 0

    static func thermalPressure() -> ThermalPressure {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .serious
        }
    }

    /// Runs `body` on the engine queue and tells a fan wait that is in the way to stop.
    func urgent<T>(_ body: () -> T) -> T {
        urgentLock.lock(); urgentWaiting += 1; urgentLock.unlock()
        defer { urgentLock.lock(); urgentWaiting -= 1; urgentLock.unlock() }
        return q.sync(execute: body)
    }
    /// The one writer for every persistent system change this helper makes.
    private lazy var core = ControlCoordinator(
        adapters: [gpu, PowerModeAdapter(.ac), PowerModeAdapter(.battery), GPUMemoryAdapter()] + fans,
        store: FileJournalStore(path: PL.journalPath, mode: 0o600),
        log: { Log.write("core: \($0)") })
    private var token: SessionToken?
    /// Managing stops by itself after this moment unless a client checks in again.
    private var leaseUntil = Date.distantPast
    private var rejected: String?

    // MARK: lifecycle

    func start() {
        Fans.driver.shouldAbort = { [weak self] in
            guard let self else { return false }
            self.urgentLock.lock(); defer { self.urgentLock.unlock() }
            return self.urgentWaiting > 0
        }
        q.sync {
            try? FileManager.default.createDirectory(atPath: PL.stateDir, withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o755])
            load()
            // Anything a previous instance paused is resumed before we do anything else.
            HoldFile.recover(reason: "helper start")
            // Crash-loop guard: 4 starts within 2 minutes → safe mode (everything released).
            let now = Date()
            st.recentStarts = st.recentStarts.filter { now.timeIntervalSince($0) < 120 } + [now]
            if st.recentStarts.count >= 4 {
                st.safeMode = true
                st.config.enabled = false
                st.config.clearHeldRequests()
                event("Helper restarted \(st.recentStarts.count) times in 2 minutes — all limits removed for safety.")
            }
            migrateLegacyLocked()
            // A fixed fan speed never starts by itself: not after a restart, not after a crash.
            // It comes back only when a person chooses it again.
            st.config.clearHeldRequests()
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
                applyLocked(reason: "resume after restart")
            } else {
                st.config.enabled = false
                st.config.session = nil
                st.config.clearHeldRequests()             // a fixed fan speed never starts by itself
                if wasEnabled && !st.safeMode {
                    event(report.clean ? "Limits were not resumed after the restart — macOS manages performance. Turn them on again when you want them."
                                       : "\(report.pending.count) setting(s) from the previous session still need restoring; limits stay off.")
                }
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
        urgent {
            endAppsLocked(); limiter.releaseEverything()
            if fanGroup.ownsAny { Fans.driver.requestAutomaticAll() }   // fans start going back at once
            let resume = !persistDisabled && st.config.enabled && st.config.resumeAfterRestart == true && core.mode == .managing
            if !resume {
                let r = core.turnOff(reason: persistDisabled ? "uninstall" : "helper stopping", to: persistDisabled ? .disabled : .monitoring)
                token = nil
                st.config.enabled = false; st.config.session = nil
                st.config.clearHeldRequests()
                if !r.clean { Log.write("shutdown: \(r.pending.count) restore(s) pending") }
            } else {
                try? gpu.release(to: .systemManaged)        // a GPU cap never outlives the helper
                fanGroup.releaseAll()                       // neither does a fixed fan speed
                st.config.clearHeldRequests()
            }
            st.cleanStop = !persistDisabled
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

    /// `valid` is asked on the queue: a request whose sender has left meanwhile changes nothing.
    func apply(_ c: LimitConfig, valid: @escaping () -> Bool = { true }) -> HelperStatus {
        // Switching off (everything, or just the fans) must not wait behind a fan that is still being set.
        let work: () -> HelperStatus = { [self] in
            guard !c.wantsManaging || valid() else { return statusLocked() }      // switching off always counts
            var c = c
            c.cpuLevel = LimitConfig.clampLevel(c.cpuLevel)
            c.gpuLevel = LimitConfig.clampLevel(c.gpuLevel)
            c.gpuReferenceWatts = min(max(c.gpuReferenceWatts, 5), 200)
            c.gpuFloorWatts = min(max(c.gpuFloorWatts, 0.5), 20)
            rejected = nil
            // The fans are their own control: a fixed speed is held with or without the CPU and
            // GPU limits. Either one needs a live session.
            if c.wantsManaging {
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
        return !c.wantsFixedFans ? urgent(work) : q.sync(execute: work)
    }

    func releaseAll(reason: String) -> HelperStatus {
        urgent {
            // Everything means everything: the app budgets go first, and their session ends.
            endAppsLocked(); limiter.releaseEverything()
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

    func appConnected() { q.async { [self] in appSessions += 1 } }
    /// The app is alive: keep the authorization fresh.
    func heartbeat() {
        q.async { [self] in
            guard core.mode == .managing else { fanReapplyAfterWake = false; return }
            leaseUntil = max(leaseUntil, Date().addingTimeInterval(90))
            // A client is alive after the wake: only now may a fixed fan speed come back.
            if fanReapplyAfterWake {
                fanReapplyAfterWake = false
                if let t = token, core.isCurrent(t), st.config.wantsFixedFans { applyFansLocked(t, after: "after waking"); save() }
            }
        }
    }

    /// An app session ended. Quitting the app always gives the Mac back ("Quit & restore"); so
    /// does a crash. Limits never outlive the app silently.
    func appDisconnected(clean: Bool) {
        urgent {
            appSessions = max(appSessions - 1, 0)
            guard appSessions == 0, core.mode == .managing else { return }
            st.config.enabled = false; st.config.session = nil
            releaseLocked(reason: clean ? "app quit" : "app stopped unexpectedly")
            event(clean ? "PerfLimiter quit — everything restored." : "PerfLimiter stopped unexpectedly — limits removed (failsafe).")
            save()
        }
    }

    func willSleep() {
        urgent {
            limiter.pauseForSleep(true)
            fanGroup.prepareForSleep()                      // instant: the fans sleep with macOS in charge
        }
    }
    func didWake() {
        q.async { [self] in
            limiter.pauseForSleep(false)
            book.holdUntilNextHeartbeat(now: Self.uptime())
            // Off stays off across sleep: only a live session re-checks its own writes.
            // Fans first, whatever the mode: the hand-back from before sleep is confirmed. A fixed
            // speed does not come back here. It waits for a client to check in (heartbeat) and
            // for the temperature rules, so nothing is forced on a Mac that just woke up.
            let held = fanGroup.afterWake()
            guard core.mode == .managing else { fanReapplyAfterWake = false; return }
            // No client could check in while the Mac slept. Give the app half a minute to do
            // so before the authorization counts as expired.
            leaseUntil = max(leaseUntil, Date().addingTimeInterval(30))
            fanReapplyAfterWake = held && st.config.wantsFixedFans
            if fanReapplyAfterWake { event("Fans are with macOS after sleep; the fixed speed returns once PerfLimiter has checked in.") }
            gpu.wokeRecently = true
            reportOverrides(core.observe())
        }
    }

    // MARK: internals

    private func applyLocked(reason: String) {
        let c = st.config
        guard c.wantsManaging, !st.safeMode, let t = token, core.isCurrent(t) else { releaseLocked(reason: "not enabled"); return }
        // With the limits switched off (fans only) the CPU and GPU are left to macOS: every
        // limit below is released, exactly as at 100 %.
        // Overclock wins over the limits: the two contradict each other.
        let limits = c.enabled && !c.wantsOverclock
        let cpu = limits ? c.effectiveCPU : 100, gpuLevel = limits ? c.effectiveGPU : 100

        // GPU — firmware power target.
        if gpuLevel >= 100 || !AGX.isCapSupported {
            core.releaseField(Keys.gpu)
        } else {
            let watts = max(c.gpuFloorWatts, c.gpuReferenceWatts * Double(gpuLevel) / 100)
            let out = core.apply(Keys.gpu, .number((watts * 1000).rounded()), token: t)
            Log.write("GPU cap \(gpuLevel)% → \(Int(watts * 1000)) mW: \(out) [\(reason)]")
        }

        // CPU — energy mode, per power source, each with its own original value: High Power for
        // Overclock, Low Power for a low CPU level.
        for k in [Keys.lpmAC, Keys.lpmBattery] {
            if c.wantsOverclock {
                applyFastestMode(k, t)
            } else if let th = c.lowPowerModeAtOrBelow, cpu <= th {
                let out = core.apply(k, .number(1), token: t)
                if case .applied = out {} else { Log.write("\(k): \(out)") }
            } else {
                core.releaseField(k)
            }
        }

        // GPU memory — its own control, with or without the limits.
        if let want = c.gpuMemoryMB, let range = GPUMemory.range {
            Log.write("GPU memory limit: \(core.apply(Keys.gpuMemory, .number(Double(range.clamp(want))), token: t))")
        } else {
            core.releaseField(Keys.gpuMemory)
        }

        // CPU — duty cycling + efficiency-core confinement (approximate budget, self-expiring:
        // a watchdog process resumes everything if the helper dies).
        if cpu < 100 && c.dutyCycleEnabled {
            limiter.configure(level: cpu, confineToEfficiencyCores: cpu <= c.efficiencyCoresAtOrBelow, extraExcluded: c.excludedApps)
        } else {
            limiter.stop()                              // ends the Mac-wide limit; app budgets stay
        }
        Log.write(c.wantsOverclock ? "Overclock: energy modes set [\(reason)]"
                  : c.enabled ? "Applied CPU \(cpu)% GPU \(gpuLevel)% [\(reason)]" : "Limits off, fans only [\(reason)]")

        // Fans last: the first time, macOS needs about 8 s to let go of them, and nothing
        // else should wait for that.
        applyFansLocked(t, after: nil)
    }

    /// High Power Mode where macOS offers it for this power source. Where it does not, or does not
    /// take it, at least Low Power Mode is off.
    private func applyFastestMode(_ k: FieldKey, _ t: SessionToken) {
        guard PowerMode.isSupported else { return }
        if PowerModes.highPowerSupported {
            switch core.apply(k, .number(2), token: t) {
            case .applied, .skipped, .stale: return
            case .refused(let why), .failed(let why): Log.write("\(k): High Power Mode not taken (\(why)); using Automatic")
            }
        }
        Log.write("\(k): Low Power Mode off: \(core.apply(k, .number(0), token: t))")
    }

    /// A fixed speed on every fan (one for all, or one each), or none. Anything short of success switches the fan
    /// request off and says why, so it is never retried blindly and never looks applied.
    private func applyFansLocked(_ t: SessionToken, after: String?) {
        fanReapplyAfterWake = false
        switch fanGroup.apply(speeds: st.config.fanSpeeds(count: fans.count), token: t) {
        case .applied(let speeds):
            let text = Set(speeds).count == 1 ? "\(speeds[0])" : speeds.map(String.init).joined(separator: " / ")
            if let after { event("Fixed fan speed \(text) RPM set again \(after).") }
            else if speeds != fanSpeedsHeld { event("Fans held at \(text) RPM.") }
            fanSpeedsHeld = speeds
        case .released(let pending):
            if fanSpeedsHeld != nil, pending == 0 { event("Fans handed back to macOS.") }
            fanSpeedsHeld = nil
            if pending > 0 { event("The fans were asked to go back to macOS; \(pending) hand-back(s) not confirmed yet. PerfLimiter keeps trying.") }
        case .refused(let why):
            st.config.clearFanRequest(); fanSpeedsHeld = nil
            event("Fixed fan speed not started: \(why)")
            endIfNothingLeftLocked()
        case .failed(let why, let pending):
            st.config.clearFanRequest(); fanSpeedsHeld = nil
            event("Fixed fan speed failed: \(why)" + (pending > 0 ? " \(pending) hand-back(s) not confirmed yet; PerfLimiter keeps trying." : ""))
            endIfNothingLeftLocked()
        }
    }

    /// The fans were the only thing held and they are gone (refused, failed or handed back for
    /// safety): nothing is left to manage, so the session ends instead of idling.
    private func endIfNothingLeftLocked() {
        guard !st.config.wantsManaging, core.mode == .managing else { return }
        st.config.session = nil
        releaseLocked(reason: "nothing left to hold")
    }

    @discardableResult
    private func releaseLocked(reason: String) -> RestoreReport {
        limiter.stop()                                  // temporary throttles go first, immediately; app budgets are their own control
        if fanGroup.ownsAny { Fans.driver.requestAutomaticAll() }   // fans start going back now; confirmed last
        fanReapplyAfterWake = false
        // Giving everything back ends a fixed fan speed for good: it comes back only when a
        // person chooses it again, never from a stored setting.
        st.config.clearHeldRequests(); fanSpeedsHeld = nil
        let r = core.turnOff(reason: reason)
        token = nil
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

    /// While a fixed fan speed is held: hand back on a hot chip, on macOS thermal pressure, or
    /// when the temperature can no longer be read (FanGroup.guardTick).
    private func fanGuard() {
        guard let why = fanGroup.guardTick() else { return }
        st.config.clearFanRequest(); fanSpeedsHeld = nil
        fanReapplyAfterWake = false
        event(why)
        endIfNothingLeftLocked()
        save()
    }

    private func reportOverrides(_ events: [CoreEvent]) {
        guard let last = events.last else { return }
        event(last.text)
        save()
    }

    private func periodic() {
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
            // The one point where Overclock gives up by itself: macOS says the Mac is critically hot.
            if st.config.wantsOverclock, Self.thermalPressure() == .critical {
                releaseLocked(reason: "critical thermal pressure")
                event("Overclock switched off: macOS reports critical thermal pressure. Everything is back with macOS.")
                save()
                return
            }
            // A hand-back that could not be confirmed is tried again while the other controls stay on.
            let r = core.retryPending()
            if r.clean, !r.items.isEmpty { event("A pending hand-back was completed."); save() }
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
        let gpuApplied = owned(Keys.gpu), lpmApplied = !st.config.wantsOverclock && (owned(Keys.lpmAC) || owned(Keys.lpmBattery))
        s.gpuCapW = recs.first { $0.key == Keys.gpu && $0.phase == .applied }?.applied?.number.map { $0 / 1000 }
        s.fields = core.status()
        s.coreMode = core.mode.rawValue
        s.session = token?.generation
        s.events = Array(core.events.suffix(20))
        s.rejected = rejected
        s.leaseSeconds = core.mode == .managing ? max(0, leaseUntil.timeIntervalSinceNow) : nil
        s.perFanSpeeds = true
        s.fansAlone = true
        s.overclockAvailable = true
        s.gpuMemoryRange = GPUMemory.range
        s.gpuMemoryLimitMB = GPUMemory.limitMB
        s.gpuMemoryOfferMB = s.gpuMemoryRange.flatMap { $0.recommendedMB > $0.defaultMB ? $0.recommendedMB : nil }
        s.highPowerSupported = PowerModes.highPowerSupported
        let pm = PowerMode.readCached(); s.lowPowerMode = pm.ac == 1 || pm.battery == 1
        s.highPowerMode = pm.ac == 2 || pm.battery == 2
        s.appBudgets = 1
        s.appBudgetCount = book.live.count
        let snap = limiter.snapshot()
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
            dutyDetail = String(format: "Running %@ %.0f%% of the time.", snap.names.prefix(4).joined(separator: ", "), snap.fraction * 100)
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

    func event(_ s: String) { st.lastEvent = s; Log.write(s) }

    private func load() {
        guard let d = FileManager.default.contents(atPath: PL.statePath),
              let s = try? JSONDecoder().decode(PersistedState.self, from: d) else { return }
        st = s
    }
    func save() {
        guard let d = try? JSONEncoder().encode(st) else { return }
        try? d.write(to: URL(fileURLWithPath: PL.statePath), options: .atomic)
        chmod(PL.statePath, 0o644)
    }
}
