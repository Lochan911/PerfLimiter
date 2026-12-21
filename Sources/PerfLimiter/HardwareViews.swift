// HardwareViews.swift — the Hardware page: fan speed, and every device the Mac reports with the
// control PerfLimiter has for it. A device PerfLimiter does not recognise still gets a row, under
// a plain generic name, marked read-only when macOS offers no way to control it.
import SwiftUI
import AppKit
import IOKit
import IOKit.ps
import PerfLimiterShared

struct HardwareItem: Identifiable {
    enum Control { case limitsPage(String), fans, displayPage(String), batteryPage(String), readOnly(String) }
    var id: String
    var symbol: String
    var name: String
    var detail: String
    var control: Control
    /// False when PerfLimiter had to make up a generic name because the device is not one it knows.
    var recognised = true
}

enum HardwareInventory {
    static func scan(chip: ChipInfo, fans: [FanInfo]) -> [HardwareItem] {
        var out: [HardwareItem] = []
        let knownChip = chip.generation > 0
        out.append(HardwareItem(id: "cpu", symbol: "cpu",
                                name: knownChip ? "\(chip.name) processor" : "Processor (unrecognised chip \(chip.modelID))",
                                detail: "\(chip.performanceCores) performance + \(chip.efficiencyCores) efficiency cores",
                                control: .limitsPage("CPU limit: app pause budget, efficiency cores, Low Power Mode"), recognised: knownChip))

        // Every graphics device the system registers, not only the one PerfLimiter knows.
        var n = 0
        for g in accelerators() {
            n += 1
            let builtIn = g.cls.hasPrefix("AGX")
            let name = builtIn ? "\(chip.name) graphics" + (chip.gpuCores > 0 ? " (\(chip.gpuCores) cores)" : "")
                               : "Graphics device \(n)" + (g.model.isEmpty ? "" : " — \(g.model)")
            let control: HardwareItem.Control = g.hasPowerTarget && builtIn
                ? .limitsPage("GPU power cap (experimental)")
                : .readOnly(g.hasPowerTarget ? "It reports a power target, but PerfLimiter has only verified the built-in GPU. Read-only for now."
                                             : "macOS offers no power control for this device.")
            out.append(HardwareItem(id: "gpu-\(n)", symbol: "square.stack.3d.up.fill", name: name, detail: "Driver: \(g.cls)", control: control, recognised: builtIn))
        }
        if chip.hasNeuralEngine {
            out.append(HardwareItem(id: "ane", symbol: "brain", name: "Neural Engine", detail: "Activity is estimated from its power draw",
                                    control: .readOnly("macOS has no limit for the Neural Engine, so there is nothing PerfLimiter can set.")))
        }
        out.append(HardwareItem(id: "mem", symbol: "memorychip", name: "Memory", detail: String(format: "%.0f GB, shared by CPU and GPU", chip.memoryGB),
                                control: .readOnly("macOS manages memory. PerfLimiter shows use and pressure only.")))
        for f in fans {
            out.append(HardwareItem(id: "fan-\(f.index)", symbol: "fan", name: fans.count == 1 ? "Fan" : "Fan \(f.index + 1)",
                                    detail: String(format: "%.0f–%.0f RPM", f.minRPM, f.maxRPM), control: .fans))
        }
        if fans.isEmpty {
            out.append(HardwareItem(id: "fan-none", symbol: "fan", name: "Fans", detail: "None reported",
                                    control: .readOnly("This Mac reports no controllable fans.")))
        }
        var d = 0
        for s in NSScreen.screens {
            let id = (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            if CGDisplayIsBuiltin(id) != 0 {
                out.append(HardwareItem(id: "display-\(id)", symbol: "laptopcomputer", name: "Built-in display", detail: s.localizedName,
                                        control: .displayPage("Brightness ceiling (experimental)")))
            } else {
                d += 1
                let named = !s.localizedName.isEmpty
                out.append(HardwareItem(id: "display-\(id)", symbol: "display", name: named ? s.localizedName : "External display \(d)",
                                        detail: "External display",
                                        control: .readOnly("PerfLimiter does not change external displays yet; this needs a connected display to build and verify."),
                                        recognised: named))
            }
        }
        var p = 0
        for src in powerSources() {
            p += 1
            if src.type == "InternalBattery" {
                out.append(HardwareItem(id: "power-\(p)", symbol: "battery.75percent", name: "Battery", detail: src.name,
                                        control: .batteryPage("Read-only, with a charge reminder")))
            } else {
                out.append(HardwareItem(id: "power-\(p)", symbol: "powerplug", name: src.name.isEmpty ? "Power device \(p)" : src.name,
                                        detail: src.type.isEmpty ? "External power source" : src.type,
                                        control: .readOnly("External power devices are shown only; PerfLimiter does not control them."), recognised: !src.name.isEmpty))
            }
        }
        return out
    }

    private static func accelerators() -> [(cls: String, model: String, hasPowerTarget: Bool)] {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &it) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(it) }
        var out: [(String, String, Bool)] = []
        while case let s = IOIteratorNext(it), s != 0 {
            defer { IOObjectRelease(s) }
            var buf = [CChar](repeating: 0, count: 128)
            IOObjectGetClass(s, &buf)
            let cls = String(cString: buf)
            var model = ""
            if let m = IORegistryEntryCreateCFProperty(s, "model" as CFString, nil, 0)?.takeRetainedValue() {
                if let str = m as? String { model = str }
                else if let data = m as? Data { model = String(decoding: data.prefix { $0 != 0 }, as: UTF8.self) }
            }
            let target = IORegistryEntryCreateCFProperty(s, "MaxGPUAbsolutePower" as CFString, nil, 0)?.takeRetainedValue() != nil
            out.append((cls, model, target))
        }
        return out
    }

    private static func powerSources() -> [(name: String, type: String)] {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return [] }
        return list.compactMap { src in
            guard let d = IOPSGetPowerSourceDescription(blob, src)?.takeUnretainedValue() as? [String: Any] else { return nil }
            return (d[kIOPSNameKey] as? String ?? "", d[kIOPSTypeKey] as? String ?? "")
        }
    }
}

struct HardwareTab: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Form {
            fanSection
            Section {
                ForEach(model.hardware) { item in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: item.symbol).frame(width: 22).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(item.name).font(.callout.weight(.medium))
                                if !item.recognised { Badge(text: "UNRECOGNISED", color: .orange) }
                            }
                            Text(item.detail).font(.caption).foregroundStyle(.secondary)
                            controlLine(item)
                        }
                        Spacer()
                        controlButton(item)
                    }
                }
                Button("Look again") { model.refreshHardware() }.controlSize(.small)
            } header: { Text("Everything this Mac reports") } footer: {
                Text("A device PerfLimiter does not recognise is listed under a generic name. It gets a control only where macOS actually accepts one; otherwise it is shown read-only instead of a slider that does nothing.")
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private var fanSection: some View {
        let fans = model.fans
        Section {
            if fans.isEmpty {
                Text("This Mac reports no controllable fans.").foregroundStyle(.secondary)
            } else {
                ForEach(model.fansInDisplayOrder, id: \.index) { f in
                    LabeledContent(model.fanName(f.index)) {
                        Text(f.isManual ? "fixed at \(Int(f.targetRPM).formatted()) RPM · now \(Int(f.actualRPM).formatted()) RPM"
                                        : f.actualRPM < 1 ? "managed by macOS · off" : "managed by macOS · \(Int(f.actualRPM).formatted()) RPM")
                            .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Text(model.fanStateLine).font(.caption).foregroundStyle(model.fanStateNeedsAttention ? Color.orange : Color.secondary)
                    Spacer()
                    Button("Fan settings…") { model.settingsTab = "limits" }.controlSize(.small)
                }
            }
        } header: { Text("Fans") }
    }

    @ViewBuilder private func controlLine(_ item: HardwareItem) -> some View {
        switch item.control {
        case .limitsPage(let t), .displayPage(let t), .batteryPage(let t): Text("Control: \(t)").font(.caption)
        case .fans: Text("Control: Auto or a fixed speed (experimental)").font(.caption)
        case .readOnly(let why): Text("Read-only — \(why)").font(.caption).foregroundStyle(.secondary)
        }
    }
    @ViewBuilder private func controlButton(_ item: HardwareItem) -> some View {
        switch item.control {
        case .limitsPage: Button("Limits") { model.settingsTab = "limits" }.controlSize(.small)
        case .displayPage: Button("General") { model.settingsTab = "general" }.controlSize(.small)
        case .batteryPage: Button("Battery") { model.settingsTab = "battery" }.controlSize(.small)
        case .fans: Button("Limits") { model.settingsTab = "limits" }.controlSize(.small)
        case .readOnly: EmptyView()
        }
    }
}
