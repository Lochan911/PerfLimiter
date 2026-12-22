// HoldKeeper.swift: the only code that pauses a process or lets it go on.
//
// Rules, each with a test:
//   • Written down first. A process may be paused only after a checked record of it is on disk
//     and the watchdog has answered. If either fails, everything held is released and nothing
//     new is paused.
//   • Only its own pauses. A process found stopped before PerfLimiter paused it was stopped by
//     something else (a debugger, a person): it is left alone, and never resumed by us.
//   • Same life. Identity is checked right before every action. What remains is the gap between
//     that check and the signal, a few microseconds in which macOS would have to end the process
//     and give its number to a new one.
//   • Release is final. After `releaseAll` a late pause finds nothing admitted and does nothing.
import Foundation

public enum ProcessLook: Sendable, Equatable { case gone, running, stopped }

public protocol ProcessActuator: AnyObject {
    func look(_ id: ProcessIdentity) -> ProcessLook
    func pause(_ pid: Int32) -> Bool
    func resume(_ pid: Int32) -> Bool
    /// Background priority (efficiency cores). Returns false when it was not changed.
    func setBackground(_ pid: Int32, _ on: Bool) -> Bool
    func isBackground(_ pid: Int32) -> Bool
}

public struct HoldEntry: Hashable, Codable, Sendable {
    public var id: ProcessIdentity
    /// PerfLimiter gave it background priority (and has to take that back).
    public var background: Bool
    public init(id: ProcessIdentity, background: Bool = false) { self.id = id; self.background = background }
}

public protocol HoldLedger: AnyObject {
    /// True only when the record is safely on disk.
    func write(_ entries: [HoldEntry]) -> Bool
    /// nil = there is a record but it cannot be read.
    func read() -> [HoldEntry]?
}

public final class HoldKeeper {
    private let lock = NSLock()
    private let actuator: ProcessActuator
    private let ledger: HoldLedger
    /// The watchdog lives and answers.
    private let guarded: () -> Bool
    private var admitted: [ProcessIdentity: HoldEntry] = [:]
    private var held: Set<ProcessIdentity> = []
    private var foreign: Set<ProcessIdentity> = []
    private var suspended = false
    private var _failure: String?

    public init(actuator: ProcessActuator, ledger: HoldLedger, guarded: @escaping () -> Bool) {
        self.actuator = actuator; self.ledger = ledger; self.guarded = guarded
    }

    /// Why nothing is being paused, or nil.
    public var failure: String? { lock.lock(); defer { lock.unlock() }; return _failure }
    public var heldNow: Set<ProcessIdentity> { lock.lock(); defer { lock.unlock() }; return held }
    public var admittedNow: Set<ProcessIdentity> { lock.lock(); defer { lock.unlock() }; return Set(admitted.keys) }
    /// Found stopped by something else.
    public var foreignNow: Set<ProcessIdentity> { lock.lock(); defer { lock.unlock() }; return foreign }

    /// Sets which processes may be paused from now on; everyone else is let go at once.
    /// Returns the ones that may be paused: empty when the safety record could not be made.
    @discardableResult
    public func admit(_ wanted: Set<ProcessIdentity>, background: Set<ProcessIdentity> = []) -> Set<ProcessIdentity> {
        lock.lock(); defer { lock.unlock() }
        for (id, e) in admitted where !wanted.contains(id) { letGo(id, e); admitted[id] = nil }
        foreign.formIntersection(wanted)
        for id in Array(foreign) where actuator.look(id) != .stopped { foreign.remove(id) }       // whoever stopped it let it go on
        if wanted.isEmpty { _failure = nil; if admitted.isEmpty { clearRecord() }; return [] }
        guard guarded() else { return fail("The safety watchdog is not running, so no app is slowed down.") }
        var next = admitted
        for id in wanted where next[id] == nil && !foreign.contains(id) {
            switch actuator.look(id) {
            case .gone: continue
            case .stopped: foreign.insert(id)
            case .running: next[id] = HoldEntry(id: id)
            }
        }
        // Intent first: background priority is noted before it is given.
        var toBackground: [ProcessIdentity] = []
        for id in next.keys where background.contains(id) && !actuator.isBackground(id.pid) {
            // Also when it was given before: the watchdog takes it back when the helper was silent, for example around sleep.
            next[id]!.background = true; toBackground.append(id)
        }
        if next != recorded {
            guard ledger.write(next.values.sorted { $0.id.pid < $1.id.pid }) else { return fail("The safety record could not be written, so no app is slowed down.") }
            recorded = next
        }
        admitted = next; _failure = nil
        for id in toBackground where actuator.look(id) != .gone { _ = actuator.setBackground(id.pid, true) }
        for (id, e) in admitted where e.background && !background.contains(id) {
            if actuator.look(id) != .gone { _ = actuator.setBackground(id.pid, false) }
            admitted[id]!.background = false
        }
        return Set(admitted.keys)
    }
    private var recorded: [ProcessIdentity: HoldEntry] = [:]

    /// Pauses a process that was admitted. False = left running.
    @discardableResult
    public func pause(_ id: ProcessIdentity) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !suspended, _failure == nil, let entry = admitted[id] else { return false }
        if held.contains(id) { return true }
        switch actuator.look(id) {
        case .gone: admitted[id] = nil; return false
        case .stopped:                                                  // somebody else stopped it since
            foreign.insert(id); if entry.background { _ = actuator.setBackground(id.pid, false) }
            admitted[id] = nil; return false
        case .running:
            guard actuator.pause(id.pid) else { return false }
            held.insert(id); return true
        }
    }

    /// Lets everything PerfLimiter paused run on; it may be paused again.
    public func resumeAll() { lock.lock(); defer { lock.unlock() }; held = held.filter { !goOn($0) } }
    public func resume(_ id: ProcessIdentity) { lock.lock(); defer { lock.unlock() }; if held.contains(id), goOn(id) { held.remove(id) } }

    /// Ends all management. Returns the processes that could not be brought back.
    @discardableResult
    public func releaseAll() -> [ProcessIdentity] {
        lock.lock(); defer { lock.unlock() }
        return releaseLocked()
    }
    /// Sleep: let everything run and pause nothing until `false`.
    public func suspend(_ on: Bool) { lock.lock(); defer { lock.unlock() }; suspended = on; if on { held = held.filter { !goOn($0) } } }

    // MARK: inside the lock

    private func fail(_ why: String) -> Set<ProcessIdentity> { releaseLocked(); _failure = why; return [] }

    @discardableResult
    private func releaseLocked() -> [ProcessIdentity] {
        let mine = held                                                 // only what PerfLimiter itself paused is brought back
        for (id, e) in admitted { letGo(id, e) }
        for id in held { goOn(id) }                                     // never expected; never left behind
        admitted = [:]; held = []; foreign = []
        let stuck = mine.filter { actuator.look($0) == .stopped && !confirmRunning($0) }
        if stuck.isEmpty { clearRecord() } else { _ = ledger.write(stuck.map { HoldEntry(id: $0) }); recorded = Dictionary(uniqueKeysWithValues: stuck.map { ($0, HoldEntry(id: $0)) }) }
        return Array(stuck)
    }
    private func confirmRunning(_ id: ProcessIdentity) -> Bool {
        for _ in 0..<3 { _ = actuator.resume(id.pid); if actuator.look(id) != .stopped { return true } }
        return false
    }
    private func letGo(_ id: ProcessIdentity, _ e: HoldEntry) {
        if held.remove(id) != nil { goOn(id) }
        if e.background, actuator.look(id) != .gone { _ = actuator.setBackground(id.pid, false) }
    }
    /// False when macOS refused the signal; the process then stays on the list and is tried again.
    @discardableResult private func goOn(_ id: ProcessIdentity) -> Bool { actuator.look(id) == .gone || actuator.resume(id.pid) }
    private func clearRecord() { if !recorded.isEmpty, ledger.write([]) { recorded = [:] } }

    /// After a crash: resumes what the record names and is still stopped. The record is cleared
    /// only when nothing on it is still stopped. Anything not on the record is not touched.
    /// (A process that something else stopped while PerfLimiter was managing it cannot be told
    /// apart here; it is resumed rather than left frozen.)
    @discardableResult
    public static func recover(actuator: ProcessActuator, ledger: HoldLedger, clear: Bool = true) -> (resumed: Int, stuck: Int, readable: Bool) {
        guard let entries = ledger.read() else { return (0, 0, false) }
        var resumed = 0, stuck: [HoldEntry] = []
        for e in entries {
            let l = actuator.look(e.id)
            if l == .gone { continue }
            if e.background { _ = actuator.setBackground(e.id.pid, false) }
            guard l == .stopped else { continue }
            var ok = false
            for _ in 0..<3 where !ok { _ = actuator.resume(e.id.pid); ok = actuator.look(e.id) != .stopped }
            if ok { resumed += 1 } else { stuck.append(e) }
        }
        if clear, !entries.isEmpty { _ = ledger.write(stuck) }
        return (resumed, stuck.count, true)
    }
}
