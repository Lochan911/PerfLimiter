// AppsViews.swift: the Apps rows in the menu, the Apps window and the editor for one app.
import SwiftUI
import AppKit
import PerfLimiterShared

/// What is in force for one app, in a few words. Color is never the only sign.
enum RuleLook {
    static func symbol(_ i: AppListItem, _ m: ManagedApp?, warned: Bool, silent: Bool = false) -> (name: String, color: Color, words: String)? {
        if warned { return ("exclamationmark.triangle.fill", .orange, "above its memory alert") }
        if m?.isFailing == true || silent && i.budget { return ("exclamationmark.circle", .orange, "CPU budget not working right now") }
        if m?.note != nil { return ("exclamationmark.circle", .orange, m?.rule == nil ? (m?.last == nil ? "budget not set" : "budget ended") : "CPU budget, last change not applied") }
        if i.budget { return (i.alert ? "gauge.with.dots.needle.33percent" : "gauge.with.dots.needle.33percent", Palette.limited, i.alert ? "CPU budget and memory alert" : "CPU budget") }
        if i.alert { return ("bell.fill", .secondary, "memory alert only") }
        if i.lock != nil { return ("lock.fill", Color.secondary.opacity(0.7), "protected, shown only") }
        return nil
    }
    static func spoken(_ i: AppListItem, _ m: ManagedApp?, warned: Bool, silent: Bool = false) -> String {
        var s: [String] = [i.name]
        if let c = i.cores { s.append("CPU \(Int((c * 100).rounded())) percent of one core") } else { s.append("CPU not measured yet") }
        if let f = i.footprint { s.append("memory " + AppText.megabytes(f) + (i.partial ? " or more" : "")) } else { s.append("memory unknown") }
        if let x = symbol(i, m, warned: warned, silent: silent) { s.append(x.words) }
        if i.pinned { s.append("pinned") }
        return s.joined(separator: ", ")
    }
}

struct AppIcon: View {
    let apps: AppsModel; let item: AppListItem; var size = 18.0
    var body: some View { Image(nsImage: apps.icon(item.path)).resizable().frame(width: size, height: size).accessibilityHidden(true) }
}

// MARK: - in the menu

struct AppsSection: View {
    @ObservedObject var apps: AppsModel
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text("Apps").font(.system(size: 12.5, weight: .semibold)).accessibilityAddTraits(.isHeader)
                if apps.budgetCount > 0 { Text(AppText.count(apps.budgetCount, "budget", "budgets")).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Palette.limited) }
                if apps.alertCount > 0 { Text(AppText.count(apps.alertCount, "alert", "alerts")).font(.system(size: 10.5)).foregroundStyle(.secondary) }
                Spacer()
                Button { apps.openWindow() } label: { HStack(spacing: 2) { Text("All Apps"); Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)) } }
                    .buttonStyle(.borderless).font(.system(size: 11.5)).accessibilityLabel("Show all apps")
            }
            ForEach(apps.warnings) { w in WarningRow(apps: apps, w: w) }
            if apps.menuOrder.isEmpty { Text("Measuring…").font(.system(size: 11)).foregroundStyle(.secondary).frame(height: 72, alignment: .top) }
            else {
                HStack(spacing: 0) { Spacer(); Text("CPU").frame(width: 48, alignment: .trailing); Text("Memory").frame(width: 82, alignment: .trailing); Color.clear.frame(width: 22, height: 1) }
                    .font(.system(size: 9.5)).foregroundStyle(.secondary).accessibilityHidden(true)
                ForEach(apps.menuOrder, id: \.self) { id in if let i = apps.item(id) { row(i) } }
            }
        }
        .onHover { apps.hovering = $0 }
    }
    private func row(_ i: AppListItem) -> some View {
        let warned = apps.warnings.contains { $0.id == i.id }, m = apps.managed[i.id], look = RuleLook.symbol(i, m, warned: warned, silent: apps.silent)
        return Button { apps.openWindow(i.id) } label: {
            HStack(spacing: 7) {
                AppIcon(apps: apps, item: i)
                Text(i.name).font(.system(size: 11.5)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Text(AppText.percent(i.cores)).frame(width: 44, alignment: .trailing)
                Text(i.footprint.map { (i.partial ? "≥ " : "") + AppText.megabytes($0) } ?? "–").frame(width: 82, alignment: .trailing)
                Image(systemName: look?.name ?? "chevron.right").font(.system(size: look == nil ? 8.5 : 10.5, weight: .semibold)).foregroundStyle(look?.color ?? Color.secondary.opacity(0.6)).frame(width: 15)
            }
            .font(.system(size: 11.5).monospacedDigit()).padding(.vertical, 2.5).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityElement(children: .ignore).accessibilityLabel(RuleLook.spoken(i, m, warned: warned, silent: apps.silent)).accessibilityHint("Opens CPU and memory settings for this app").accessibilityAddTraits(.isButton)
    }
}

private struct WarningRow: View {
    let apps: AppsModel; let w: MemoryWarning
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.system(size: 10.5))
            Text("\(w.name) is above \(AppText.megabytes(w.limit)).").font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 2)
            Button("View") { apps.openWindow(w.id) }.accessibilityLabel("View \(w.name)")
            Button("Snooze") { apps.snooze(w.id) }.help("No memory alert for this app for 30 minutes.")
        }
        .buttonStyle(.borderless).font(.system(size: 11)).padding(7).background(RoundedRectangle(cornerRadius: 7).fill(Color.orange.opacity(0.12)))
    }
}

/// Status line and pill of the menu. Limits off with app budgets on is not "everything restored".
struct AppsAwareHeader: View {
    @ObservedObject var apps: AppsModel
    let line: String, limiting: Bool, overclock: Bool, macLimited: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("PerfLimiter").font(.system(size: 14, weight: .semibold))
            Text(line == "Managed by macOS" ? apps.summary(macLimited: macLimited) ?? line : line + (apps.budgetCount > 0 ? " · " + AppText.count(apps.budgetCount, "app budget", "app budgets") : "")).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(2)
        }
        Spacer()
        if !limiting, !overclock, apps.budgetCount > 0 {
            HStack(spacing: 5) { Circle().fill(Palette.limited).frame(width: 7, height: 7); Text(AppText.count(apps.budgetCount, "app", "apps")).font(.system(size: 10.5, weight: .semibold)) }
                .padding(.horizontal, 8).padding(.vertical, 3).background(Capsule().fill(Palette.limited.opacity(0.15))).accessibilityElement(children: .ignore).accessibilityLabel(AppText.count(apps.budgetCount, "app has a CPU budget", "apps have a CPU budget"))
        } else { StatusPill(limiting: limiting, overclock: overclock) }
    }
}

// MARK: - the window

struct AppsWindow: View {
    @ObservedObject var apps: AppsModel
    @FocusState private var searching: Bool
    var body: some View {
        Group { if apps.windowVisible || apps.example { content } else { Color.clear } }
            .frame(minWidth: 400, minHeight: 420)
            .background(WindowVisibilityReader { v in if apps.windowVisible != v { apps.windowVisible = v } })
    }
    private var content: some View {
        GeometryReader { g in
            let wide = g.size.width >= 720
            HStack(spacing: 0) {
                if wide || apps.selectedItem == nil { list.frame(width: wide ? max(370, g.size.width * 0.47) : g.size.width) }
                if wide { Divider() }
                if wide || apps.selectedItem != nil {
                    Group { if let i = apps.selectedItem { AppInspector(apps: apps, item: i, back: !wide).id(i.id) } else { nothing } }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }
    private var nothing: some View {
        VStack(spacing: 8) {
            Image(systemName: "gauge.with.dots.needle.33percent").font(.system(size: 28)).foregroundStyle(.secondary)
            Text("Choose an app").font(.headline)
            Text("Give it a CPU budget, or get a warning when its memory use rises. Everything else keeps running as it is.").font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 280)
        }.padding()
    }

    private static let filters: [(AppFilter, String)] = [(.running, "Running"), (.managed, "Managed"), (.alerts, "Alerts"), (.saved, "Saved"), (.background, "Background")]
    private var list: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary).font(.system(size: 11)).accessibilityHidden(true)
                    TextField("Search by name or bundle identifier", text: $apps.search).textFieldStyle(.plain).focused($searching).onExitCommand { if apps.search.isEmpty { searching = false } else { apps.search = "" } }
                    if !apps.search.isEmpty { Button { apps.search = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.borderless).accessibilityLabel("Clear search") }
                }
                .padding(.horizontal, 8).padding(.vertical, 5).background(RoundedRectangle(cornerRadius: 7).fill(.quaternary.opacity(0.5)))
                Picker("Show", selection: $apps.filter) { ForEach(Self.filters, id: \.0) { Text($0.1).tag($0.0) } }.pickerStyle(.segmented).labelsHidden().accessibilityLabel("Which apps to show")
            }
            .padding(10)
            .background { Button("") { searching = true }.keyboardShortcut("f").opacity(0).accessibilityHidden(true) }
            columns
            Divider()
            if apps.windowOrder.isEmpty { empty } else {
                List(selection: Binding(get: { apps.selected }, set: { apps.select($0) })) {
                    ForEach(apps.windowOrder, id: \.self) { id in if let i = apps.item(id) { AppRowView(apps: apps, i: i, gpu: gpuShown).tag(id).listRowSeparator(.hidden) } }
                }
                .listStyle(.inset).onHover { apps.hovering = $0 }
            }
            Divider(); footer
        }
    }
    private var gpuShown: Bool { apps.items.contains { $0.gpu != nil } }
    private var columns: some View {
        HStack(spacing: 0) {
            head("Name", .name, nil, .leading); head("CPU", .cpu, 56, .trailing).help("100 % means one fully busy core.")
            head("Memory", .memory, 88, .trailing); if gpuShown { head("GPU ms/s", .gpu, 66, .trailing).help("Estimated GPU time, in milliseconds per second, from the graphics driver.") }
            Color.clear.frame(width: 24, height: 1)
        }.font(.system(size: 10.5, weight: .medium)).padding(.horizontal, 16).padding(.bottom, 5)
    }
    @ViewBuilder private func head(_ t: String, _ s: AppSort, _ w: CGFloat?, _ a: Alignment) -> some View {
        let b = Button { apps.sort = s } label: { HStack(spacing: 2) { Text(t); if apps.sort == s { Image(systemName: s == .name ? "chevron.up" : "chevron.down").font(.system(size: 7, weight: .bold)) } }.frame(maxWidth: w == nil ? .infinity : nil, alignment: a).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(apps.sort == s ? .primary : .secondary).accessibilityLabel("Sort by \(t)").accessibilityAddTraits(apps.sort == s ? .isSelected : [])
        if let w { b.frame(width: w, alignment: a) } else { b }
    }
    private var empty: some View {
        VStack(spacing: 6) {
            Spacer()
            if !apps.search.isEmpty { Text("No app matches “\(apps.search)”.") } else {
                switch apps.filter {
                case .managed: Text("No app has a CPU budget."); Text("Choose a running app to set one.").foregroundStyle(.secondary)
                case .alerts: Text("No memory alerts are on.")
                case .saved: Text(apps.saved.isEmpty ? "Nothing is saved yet." : "No app with a saved setting is running.")
                default: Text("Measuring…").foregroundStyle(.secondary)
                }
            }
            Spacer()
        }.font(.callout).frame(maxWidth: .infinity)
    }
    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if apps.filter == .saved, !apps.saved.isEmpty { SavedList(apps: apps) }
            Text(apps.budgetCount > 0 ? apps.summary(macLimited: apps.app.config.enabled) ?? "" : AppText.count(apps.windowOrder.count, "app", "apps")).foregroundStyle(.secondary)
            if apps.alertCount + apps.budgetCount > 0 {
                HStack(spacing: 8) {
                    if apps.budgetCount > 0 { Button("Release all app budgets") { apps.releaseAllBudgets() }.help("Ends every app budget now. Alerts and all other settings stay.") }
                    if apps.alertCount > 0 { Button("Turn off all alerts") { apps.turnOffAllAlerts() } }
                }
            }
        }.controlSize(.small).font(.system(size: 11)).padding(10).frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AppRowView: View {
    let apps: AppsModel; let i: AppListItem; let gpu: Bool
    var body: some View {
        let warned = apps.warnings.contains { $0.id == i.id }, m = apps.managed[i.id], look = RuleLook.symbol(i, m, warned: warned, silent: apps.silent)
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                AppIcon(apps: apps, item: i, size: 20)
                Text(i.name).lineLimit(1).truncationMode(.middle)
                if i.pinned { Image(systemName: "pin.fill").font(.system(size: 8)).foregroundStyle(.secondary) }
                Spacer(minLength: 4)
            }
            Text(AppText.percent(i.cores)).frame(width: 52, alignment: .trailing)
            Text(i.footprint.map { (i.partial ? "≥ " : "") + AppText.megabytes($0) } ?? "–").frame(width: 88, alignment: .trailing)
            if gpu { Text(i.gpu.map { String(format: "%.0f", $0) } ?? "–").frame(width: 66, alignment: .trailing).foregroundStyle(.secondary) }
            Image(systemName: look?.name ?? "circle").font(.system(size: 11)).foregroundStyle(look?.color ?? .clear).frame(width: 24, alignment: .trailing).help(look?.words ?? "")
        }
        .font(.system(size: 12).monospacedDigit()).padding(.vertical, 2)
        .accessibilityElement(children: .ignore).accessibilityLabel(RuleLook.spoken(i, m, warned: warned, silent: apps.silent) + (i.gpu.map { ", GPU \(Int($0)) milliseconds per second" } ?? ""))
        .contextMenu {
            if !i.bundleID.isEmpty { Button(i.pinned ? "Unpin" : "Pin to the top") { apps.togglePin(i) } }
            if i.budget { Button("Release this app") { apps.release(i.id) } }
        }
    }
}

private struct SavedList: View {
    @ObservedObject var apps: AppsModel
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Saved settings do nothing by themselves.").foregroundStyle(.secondary)
            ForEach(apps.saved.values.sorted { $0.name < $1.name }, id: \.bundleID) { s in
                HStack { VStack(alignment: .leading, spacing: 1) { Text(s.name).fontWeight(.medium); Text(words(s)).foregroundStyle(.secondary) }; Spacer()
                    Toggle("Use at launch", isOn: Binding(get: { s.automatic }, set: { apps.setAutomatic(s.bundleID, $0) })).toggleStyle(.checkbox).disabled(s.requirement == nil)
                        .help(s.requirement == nil ? "Only for apps signed by an identified developer, so the right app can be recognised." : "Applies this setting each time \(s.name) is started while PerfLimiter is running. Never after a crash or restart of PerfLimiter.")
                    Button("Remove") { apps.removeSaved(s.bundleID) }.accessibilityLabel("Remove the saved setting of \(s.name)") }
            }
        }
    }
    private func words(_ s: SavedApp) -> String {
        [s.budget.map { AppText.budget($0.cores(logicalCPUs: apps.logicalCPUs), $0.unit, apps.logicalCPUs) }, s.alert.map { "alert above " + AppText.megabytes($0.threshold.bytes(installed: apps.installed)) }, s.seconds.map { "for " + AppText.time($0) }].compactMap { $0 }.joined(separator: " · ")
    }
}

// MARK: - one app

struct AppInspector: View {
    @ObservedObject var apps: AppsModel
    let item: AppListItem
    var back = false
    @FocusState private var focus: Field?
    enum Field { case cpu, memory }

    private var m: ManagedApp? { apps.managed[item.id] }
    private var n: Int { apps.logicalCPUs }
    private var checked: Result<AppDraft.Checked, AppDraft.Problem> { apps.draft.check(logicalCPUs: n, installed: apps.installed) }
    private var problem: AppDraft.Problem? { if case .failure(let p) = checked { return p }; return nil }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header; status; AppCharts(apps: apps, item: item); cpu; Divider(); memory; Divider(); gpu; Divider(); duration; processes
                }.padding(16)
            }
            Divider(); bar
        }
        .onExitCommand { if apps.isDirty { apps.cancelEdit() } else if back { apps.select(nil) } }
    }

    private var header: some View {
        HStack(spacing: 10) {
            if back { Button { apps.select(nil) } label: { Label("Apps", systemImage: "chevron.left") }.buttonStyle(.borderless) }
            AppIcon(apps: apps, item: item, size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).font(.system(size: 16, weight: .semibold)).lineLimit(1).accessibilityAddTraits(.isHeader)
                Text(item.partial ? "\(item.measured) of \(item.members) processes measured" : AppText.count(item.members, "process", "processes")).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            if !item.bundleID.isEmpty { Button { apps.togglePin(item) } label: { Image(systemName: item.pinned ? "pin.fill" : "pin") }.buttonStyle(.borderless).accessibilityLabel(item.pinned ? "Unpin" : "Pin to the top of the list") }
        }
    }

    /// What was asked for, what the helper says, and what was measured: three different things.
    private var status: some View {
        let s = m?.status, mean = apps.history[item.id]?.mean(last: 10)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(headline).font(.system(size: 13, weight: .medium))
                if m?.sending == true { ProgressView().controlSize(.mini) }
                Spacer()
                if m?.note != nil, m?.last != nil { Button("Try again") { apps.retry(item.id) }.controlSize(.small).disabled(!apps.helperCanBudget || item.lock != nil) }
                if m?.rule != nil { Button("Release this app") { apps.release(item.id) }.controlSize(.small).help("Ends the CPU budget now. The memory alert stays.") }
            }
            if let note = m?.note, m?.rule != nil { Label("The last change was not applied. " + note, systemImage: "exclamationmark.circle").font(.system(size: 12)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            if let c = s?.useCores ?? mean?.cores {
                let sec = s?.useCores != nil ? s!.useSeconds : mean!.seconds
                Text("Using \(AppText.cores(c)) over the last \(max(1, Int(sec.rounded()))) seconds").font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
            } else { Text("Measuring…").font(.system(size: 12)).foregroundStyle(.secondary) }
            if apps.warnings.contains(where: { $0.id == item.id }) {
                HStack { Label("Above your memory alert", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange); Button("Snooze 30 min") { apps.snooze(item.id) }.controlSize(.small); Button("Dismiss") { apps.dismissWarning(item.id) }.controlSize(.small) }.font(.system(size: 12))
            }
            if let a = m?.alert { Text("Memory alert at \(AppText.megabytes(a.threshold.bytes(installed: apps.installed)))").font(.system(size: 12)).foregroundStyle(.secondary) }
            if let e = s?.secondsLeft { Text("Ends in \(AppText.time(e))").font(.system(size: 12)).foregroundStyle(.secondary) }
            if apps.budgetCount > 0 || m?.alert != nil { Text(apps.app.config.enabled ? "Mac limits are on." : "Mac limits are off.").font(.system(size: 12)).foregroundStyle(.secondary) }
            if let why = item.lock { Label(why, systemImage: "lock.fill").font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }
    private var headline: String {
        if let note = m?.note, m?.rule == nil { return note }
        guard let r = m?.rule else { return m?.sending == true ? "Releasing…" : "No CPU budget" }
        let want = r.budget.cores(logicalCPUs: n), name = AppText.budgetName(want, r.budget.unit, n)
        if apps.silent { return "\(name). The helper is not answering." }
        guard let s = m?.status, m?.sending == false else { return "Applying \(name.prefix(1).lowercased() + name.dropFirst())…" }
        switch s.state {
        case .waiting: return s.useCores == nil ? "\(name) set. Measuring…" : "\(name). Below it right now."
        case .holding: return name + (s.useSeconds >= 5 && (s.useCores ?? 0) > want + max(0.1, want * 0.1) ? ". Budget not reached yet." : "")
        case .limitedByMac: return "\(name). Also limited by Mac budget" + (s.effectiveCores.map { ": \(AppText.cores($0)) now." } ?? ".")
        case .outOfReach: return "\(name). Budget not reached: protected parts alone use more."
        case .failed: return s.note
        default: return s.note
        }
    }

    // MARK: CPU

    private var cpu: some View {
        let locked = item.lock != nil || !apps.helperCanBudget
        return VStack(alignment: .leading, spacing: 8) {
            switchRow("CPU time", "BUDGET", $apps.draft.cpuOn).disabled(locked && !apps.draft.cpuOn)
            if item.lock == nil, let why = apps.helperNote { helperRow(why) }
            if apps.draft.cpuOn { cpuFields; cpuSlider; cpuPresets; cpuNotes }
        }
    }
    // Small, typed pieces: an older compiler gives up on one large view.
    private func helperRow(_ why: String) -> some View {
        HStack {
            Label(why, systemImage: "lock.shield").font(.system(size: 11.5)); Spacer()
            Button(apps.app.helperInstalled ? "Update Helper…" : "Install Helper…") { apps.app.installHelper() }.controlSize(.small).disabled(apps.app.installing)
        }
    }
    private var cpuUnit: Binding<CPUUnit> { Binding(get: { apps.draft.cpuUnit }, set: { apps.draft.setCPUUnit($0, logicalCPUs: n) }) }
    private var cpuFields: some View {
        HStack(spacing: 8) {
            TextField("CPU budget", text: $apps.draft.cpuText).textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 74).monospacedDigit().focused($focus, equals: .cpu).onSubmit(applyIfPossible)
            Stepper("CPU budget", value: cores, in: 0.1...Double(n), step: 0.1).labelsHidden()
            Picker("Unit", selection: cpuUnit) { Text("Core equivalents").tag(CPUUnit.cores); Text("CPU %").tag(CPUUnit.percent); Text("% of this Mac").tag(CPUUnit.share) }.labelsHidden().fixedSize()
            Spacer(minLength: 0)
        }
    }
    /// The slider is finer at the small end: its place is the square root of the share.
    private var slide: Binding<Double> {
        let span: Double = Double(n) - 0.1
        return Binding(get: { () -> Double in let part: Double = (cores.wrappedValue - 0.1) / span; return part.squareRoot() },
                       set: { (x: Double) in let c: Double = 0.1 + x * x * span; cores.wrappedValue = (c * 10).rounded() / 10 })
    }
    private var cpuSlider: some View {
        Slider(value: slide, in: 0...1).controlSize(.small).tint(Palette.limited)
            .accessibilityLabel("CPU budget").accessibilityValue(AppText.allUnits(cores.wrappedValue, n))
    }
    private var cpuPresets: some View {
        let list: [Double] = [0.5, 1, 2].filter { (c: Double) -> Bool in c <= Double(n) }
        return HStack(spacing: 6) { ForEach(list, id: \.self) { (c: Double) in Button(AppText.budget(c, .cores, n)) { cores.wrappedValue = c } } }.controlSize(.small)
    }
    @ViewBuilder private var cpuNotes: some View {
        if let p = problem?.cpu { note(p, .orange) } else { note(AppText.allUnits(cores.wrappedValue, n)) }
        note("100% CPU means one fully busy core. macOS still chooses where the work runs. This is an approximate upper limit, not a reserved core.")
        if !UserDefaults.standard.bool(forKey: "apps.warned") || cores.wrappedValue < 0.5 { note("Tight budgets may cause stutter, long loads, dropped frames or audio interruptions.", .orange) }
    }
    private var cores: Binding<Double> {
        Binding(get: { if case .success(let b) = apps.draft.budget(logicalCPUs: n) { return b.cores(logicalCPUs: n) }; return 0.1 }, set: { apps.draft.setCores(min(max($0, 0.1), Double(n)), logicalCPUs: n) })
    }

    // MARK: memory

    private var memory: some View {
        VStack(alignment: .leading, spacing: 8) {
            switchRow("Memory", "ALERT ONLY", $apps.draft.memoryOn)
            Text(memoryNow).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
            if apps.draft.memoryOn { memoryFields; memoryHold; memoryNotes }
            note("This warns you. macOS still manages memory.")
        }
    }
    private var memoryNow: String {
        var s = "Now "
        if let bytes = item.footprint { s += (item.partial ? "at least " : "") + AppText.megabytes(bytes) } else { s += "not known" }
        if let peak = apps.history[item.id]?.peakBytes { s += " · peak in the last minute " + AppText.megabytes(UInt64(peak)) }
        return s
    }
    private var memoryUnit: Binding<MemoryUnit> { Binding(get: { apps.draft.memoryUnit }, set: { apps.draft.setMemoryUnit($0, installed: apps.installed) }) }
    private var memoryFields: some View {
        HStack(spacing: 8) {
            Text("Alert above")
            TextField("Memory alert", text: $apps.draft.memoryText).textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 84).monospacedDigit().focused($focus, equals: .memory).onSubmit(applyIfPossible)
            Picker("Unit", selection: memoryUnit) { Text("MB").tag(MemoryUnit.megabytes); Text("% of installed RAM").tag(MemoryUnit.percent) }.labelsHidden().fixedSize()
            Spacer(minLength: 0)
        }.font(.system(size: 12))
    }
    private var memoryHold: some View {
        let list: [Double] = [5, 10, 30, 60]
        return Picker("after", selection: $apps.draft.hold) { ForEach(list, id: \.self) { (t: Double) in Text("\(Int(t)) seconds above it").tag(t) } }.fixedSize().font(.system(size: 12))
    }
    @ViewBuilder private var memoryNotes: some View {
        if let p = problem?.memory { note(p, .orange) } else if let words = memoryWords { note(words) }
        if apps.app.notificationStatus == "denied" || apps.app.notificationStatus == "off" { note("Notifications are off for PerfLimiter in System Settings. The alert still shows in the menu bar and here.") }
    }
    private var memoryWords: String? {
        guard case .success(let t) = apps.draft.threshold(installed: apps.installed) else { return nil }
        let share: String = AppText.number(t.percent(installed: apps.installed), digits: 1), size: String = AppText.megabytes(t.bytes(installed: apps.installed))
        return "\(size) = \(share)% of the \(AppText.megabytes(apps.installed)) installed."
    }

    // MARK: GPU, time, parts

    private var gpu: some View {
        VStack(alignment: .leading, spacing: 4) {
            title("GPU activity", "ESTIMATE")
            if let g = item.gpu { Text("About \(Int(g.rounded())) ms of GPU time per second").font(.system(size: 12).monospacedDigit()); note("Read from the graphics driver. It was within about 25% of Metal’s own timing in tests, and lower when several apps filled the GPU together. It does not include the drawing macOS does to show this app’s windows.") }
            else { Text("This Mac doesn’t report reliable GPU use for this app.").font(.system(size: 12)).foregroundStyle(.secondary) }
            note("GPU power limits apply to the whole Mac.")
        }
    }
    private var duration: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Keep it for", selection: $apps.draft.seconds) { Text("Until \(item.name) quits").tag(Double?.none); Text("15 minutes").tag(Double?(900)); Text("1 hour").tag(Double?(3600)) }.fixedSize().font(.system(size: 12))
            HStack(spacing: 8) {
                if let s = apps.isSaved(item) {
                    Button("Use saved setting") { apps.loadSaved(item) }.help("Fills in the saved numbers. Nothing changes until you press Apply.")
                    Button("Replace saved") { apps.save(item) }.disabled(!canSave)
                    if s.automatic { note("Used at every launch") }
                } else { Button("Save for later") { apps.save(item) }.disabled(!canSave || item.bundleID.isEmpty) }
            }.controlSize(.small)
        }
    }
    private var canSave: Bool { if case .success(let c) = checked { return c.budget != nil || c.alert != nil }; return false }
    private var processes: some View {
        DisclosureGroup(isExpanded: $apps.showProcesses) {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(apps.parts, id: \.id) { p in
                    HStack(spacing: 6) { Text(p.name).lineLimit(1).truncationMode(.middle); if !p.controllable { Badge(text: "PROTECTED", color: .gray) }; Spacer(); Text(AppText.percent(p.cores)).frame(width: 50, alignment: .trailing); Text(p.bytes.map(AppText.megabytes) ?? "–").frame(width: 80, alignment: .trailing) }.accessibilityElement(children: .combine)
                }
                if item.unresolved > 0 { note(AppText.count(item.unresolved, "process belongs", "processes belong") + " to one of several running copies and could not be assigned. It is not counted or slowed down.") }
                note("Only programs inside this app’s own bundle count. PerfLimiter cannot see tabs, documents or content.")
            }.font(.system(size: 11).monospacedDigit()).padding(.top, 5)
        } label: { Text(members).font(.system(size: 12)) }
    }
    private var members: String { apps.parts.isEmpty ? "Processes" : AppText.members(apps.parts.dropFirst().map(\.name)) }

    // MARK: Apply

    private var bar: some View {
        VStack(alignment: .leading, spacing: 6) {
            if apps.isDirty, problem == nil { note(scope) }
            HStack {
                if m?.before != nil, !apps.isDirty { Button("Undo") { apps.undo(item.id) } }
                Spacer()
                if apps.isDirty { Button("Cancel") { apps.cancelEdit() } }
                Button("Apply to \(item.name)", action: applyIfPossible).keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).tint(Palette.accent).disabled(!canApply)
            }
        }.padding(12)
    }
    private var canApply: Bool { apps.isDirty && problem == nil && (!apps.draft.cpuOn || item.lock == nil && apps.helperCanBudget) }
    private func applyIfPossible() { if canApply { apps.apply() } }
    /// Exactly what Apply will do, before it is done.
    private var scope: String {
        guard case .success(let c) = checked else { return "" }
        var s: [String] = []
        if let b = c.budget {
            let no = apps.parts.filter { !$0.controllable }.count
            s.append("CPU: at most about \(AppText.budget(b.cores(logicalCPUs: n), b.unit, n)) for \(members.prefix(1).lowercased() + members.dropFirst()) together" + (no > 0 ? "; \(no) protected and never paused" : "") + ".")
        } else if m?.rule != nil { s.append("CPU: the budget ends.") }
        if let a = c.alert { s.append("Memory: a warning above \(AppText.megabytes(a.threshold.bytes(installed: apps.installed))).") } else if m?.alert != nil { s.append("Memory: the alert is turned off.") }
        return s.isEmpty ? "Nothing would change." : s.joined(separator: " ")
    }

    private func switchRow(_ t: String, _ badge: String, _ on: Binding<Bool>) -> some View {
        HStack { title(t, badge).accessibilityHidden(true); Spacer(); Toggle(badge == "BUDGET" ? "CPU budget" : "Memory alert", isOn: on).labelsHidden().toggleStyle(.switch).controlSize(.small).tint(Palette.limited) }
    }
    private func title(_ t: String, _ badge: String) -> some View { HStack(spacing: 6) { Text(t).font(.system(size: 13, weight: .semibold)); Badge(text: badge, color: .gray) } }
    private func note(_ t: String, _ c: Color = .secondary) -> some View { Text(t).font(.system(size: 11)).foregroundStyle(c).fixedSize(horizontal: false, vertical: true) }
}

// MARK: - the last 60 seconds

private struct TraceShape: Shape {
    let lines: [[(t: Double, v: Double)]]; let end: Double, top: Double
    func path(in r: CGRect) -> Path {
        var p = Path()
        for l in lines { for (k, q) in l.enumerated() { let pt = CGPoint(x: r.maxX - (end - q.t) / AppHistory.span * r.width, y: r.maxY - min(q.v / top, 1) * r.height); if k == 0 { p.move(to: pt); if l.count == 1 { p.addLine(to: CGPoint(x: pt.x + 1, y: pt.y)) } } else { p.addLine(to: pt) } } }
        return p
    }
}
private struct Rule: Shape { let at: CGFloat; let vertical: Bool; func path(in r: CGRect) -> Path { Path { p in if vertical { p.move(to: CGPoint(x: r.width * at, y: 0)); p.addLine(to: CGPoint(x: r.width * at, y: r.maxY)) } else { p.move(to: CGPoint(x: 0, y: r.maxY - r.height * at)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - r.height * at)) } } } }

struct AppCharts: View {
    @ObservedObject var apps: AppsModel; let item: AppListItem
    var body: some View {
        let h = apps.history[item.id] ?? AppHistory(), m = apps.managed[item.id]
        let target = m?.rule?.budget.cores(logicalCPUs: apps.logicalCPUs), limit = m?.alert.map { Double($0.threshold.bytes(installed: apps.installed)) }
        VStack(spacing: 6) {
            chart("CPU", h.lines(\.cores), Palette.cpu, target, h.points.compactMap(\.cores).max(), 0.5, { String(format: $0 < 10 ? "%.1f cores" : "%.0f cores", $0) }, target.map { AppText.budget($0, .cores, apps.logicalCPUs) })
            chart("Memory", h.lines(\.bytes), Palette.ane, limit, h.points.compactMap(\.bytes).max(), 1e8, { AppText.megabytes(UInt64($0)) }, limit.map { "alert " + AppText.megabytes(UInt64($0)) })
            HStack { Text("60 s ago"); Spacer(); Text("now") }.font(.system(size: 9.5)).foregroundStyle(.secondary).accessibilityHidden(true)
        }
    }
    private func chart(_ name: String, _ lines: [[(t: Double, v: Double)]], _ color: Color, _ target: Double?, _ peak: Double?, _ least: Double, _ words: @escaping (Double) -> String, _ label: String?) -> some View {
        let top = max(peak ?? 0, target ?? 0, least) * 1.15, last = lines.last?.last?.v
        let change = apps.ruleChangedAt[item.id].map { 1 - (apps.now - $0) / AppHistory.span }
        return VStack(alignment: .leading, spacing: 2) {
            HStack { Text(name).fontWeight(.medium); Spacer(); if let label { HStack(spacing: 4) { Rule(at: 0.5, vertical: false).stroke(Palette.limited, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])).frame(width: 16, height: 6); Text(label) } }; Text("top \(words(top))").foregroundStyle(.secondary) }.font(.system(size: 10).monospacedDigit())
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 5).fill(.quaternary.opacity(0.35))
                if let c = change, c > 0, c < 1 { Rule(at: c, vertical: true).stroke(Color.secondary.opacity(0.5), lineWidth: 1); GeometryReader { g in if c > 0.16, name == "CPU" { Text("before").font(.system(size: 9)).foregroundStyle(.secondary).position(x: g.size.width * c - 20, y: g.size.height - 8) } } }
                if let target { Rule(at: target / top, vertical: false).stroke(Palette.limited, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])) }
                TraceShape(lines: lines, end: apps.now, top: top).stroke(color, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                if lines.isEmpty { Text("Measuring…").font(.system(size: 10)).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
            }.frame(height: 58).clipShape(RoundedRectangle(cornerRadius: 5))
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("\(name) in the last minute").accessibilityValue((last.map { "now " + words($0) } ?? "measuring") + (label.map { ", line at \($0)" } ?? ""))
    }
}
