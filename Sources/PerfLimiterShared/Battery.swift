// Battery.swift — read-only battery facts. No subprocess, no serial numbers, nothing written.
// Sources: IOPowerSources (documented) for charge, source, condition, time estimate and adapter;
// the AppleSmartBattery registry entry for cycle count and capacity (labelled as such).
import Foundation
import IOKit
import IOKit.ps

public struct BatteryReading: Sendable {
    public var facts: BatteryFacts
    public var onAC = false
    public var isCharging = false
    public var fullyCharged = false
    /// Positive = charging, negative = discharging (W). nil when not reported.
    public var batteryWatts: Double?
    public var adapterWatts: Int?
    /// Minutes; nil = unknown or still calculating.
    public var minutesRemaining: Int?
    public var cycleReferenceFromBattery: Int?
    public var takenAt = Date()
    public var capacitySource = ""
    /// True only in developer test mode, when the level or power source was overridden.
    public var simulated = false
}

public enum BatteryReader {
    /// macOS's own verdict and capacity figure, as System Information reports them. This starts
    /// one short Apple tool, so call it rarely (at launch, then every few hours) — never per sample.
    /// Returns nil when the tool or its fields are missing; the caller then shows "check System Settings".
    public static func officialHealth() -> (condition: BatteryCondition, maxCapacityPercent: Double?)? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        p.arguments = ["SPPowerDataType", "-json"]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["SPPowerDataType"] as? [[String: Any]],
              let h = items.compactMap({ $0["sppower_battery_health_info"] as? [String: Any] }).first,
              let word = h["sppower_battery_health"] as? String else { return nil }
        // "Good" is shown by macOS as Normal; anything else it reports is a service condition.
        let cond: BatteryCondition = word == "Good" ? .normal : .serviceRecommended
        let cap = (h["sppower_battery_health_maximum_capacity"] as? String).flatMap { Double($0.replacingOccurrences(of: "%", with: "")) }
        return (cond, cap)
    }

    public static func modelIdentifier() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &buf, &size, nil, 0)
        return String(cString: buf)
    }

    public static func read() -> BatteryReading {
        var r = BatteryReading(facts: BatteryFacts(hasBattery: false, modelIdentifier: modelIdentifier()))
        // Internal battery only (a UPS is a different kind of power source and is ignored here).
        if let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] {
            for ps in list {
                guard let d = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
                      d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
                r.facts.hasBattery = true
                if let cur = d[kIOPSCurrentCapacityKey] as? Double, let mx = d[kIOPSMaxCapacityKey] as? Double, mx > 0 { r.facts.chargePercent = cur / mx * 100 }
                r.onAC = d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
                r.isCharging = d[kIOPSIsChargingKey] as? Bool ?? false
                r.fullyCharged = d[kIOPSIsChargedKey] as? Bool ?? false
                switch d[kIOPSBatteryHealthKey] as? String {
                case "Good": r.facts.condition = .normal
                case "Fair", "Poor", "Check Battery": r.facts.condition = .serviceRecommended
                default: r.facts.condition = .unknown
                }
                if let c = d[kIOPSBatteryHealthConditionKey] as? String, !c.isEmpty { r.facts.condition = .serviceRecommended }
                if r.onAC { if let m = d[kIOPSTimeToFullChargeKey] as? Int, m > 0, r.isCharging { r.minutesRemaining = m } }
                else if let m = d[kIOPSTimeToEmptyKey] as? Int, m > 0 { r.minutesRemaining = m }
            }
        }
        if let a = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any] { r.adapterWatts = a[kIOPSPowerAdapterWattsKey] as? Int }
        guard r.facts.hasBattery else { return r }

        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard s != 0 else { return r }
        defer { IOObjectRelease(s) }
        func prop(_ k: String) -> Any? { IORegistryEntryCreateCFProperty(s, k as CFString, nil, 0)?.takeRetainedValue() }
        r.facts.cycleCount = (prop("CycleCount") as? NSNumber)?.intValue
        r.cycleReferenceFromBattery = (prop("DesignCycleCount9C") as? NSNumber)?.intValue
        let data = prop("BatteryData") as? [String: Any]
        let design = ((data?["DesignCapacity"] ?? prop("DesignCapacity")) as? NSNumber)?.doubleValue
        let nominal = ((prop("NominalChargeCapacity") ?? data?["NominalChargeCapacity"]) as? NSNumber)?.doubleValue
        let rawMax = ((data?["AppleRawMaxCapacity"] ?? prop("AppleRawMaxCapacity")) as? NSNumber)?.doubleValue
        if let design, design > 0, let top = nominal ?? rawMax {
            r.facts.maxCapacityPercent = min(100, (top / design * 100).rounded())
            r.capacitySource = nominal != nil ? "battery controller: nominal ÷ design capacity" : "battery controller: raw ÷ design capacity (estimate)"
        }
        if let mV = (prop("Voltage") as? NSNumber)?.doubleValue, let mA = (prop("Amperage") as? NSNumber)?.int64Value {
            // Amperage is a signed 64-bit value: negative while discharging.
            r.batteryWatts = mV / 1000 * Double(mA) / 1000
        }
        return r
    }
}
