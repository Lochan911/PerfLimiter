// SupportView.swift — "Buy me a beer 🍺".
//
// Nothing here moves money. The supporter pays from their own wallet; PerfLimiter only shows a
// verified address and QR code and, where a standard exists, a link that opens their wallet with
// the address filled in. The app never says a payment succeeded: it cannot see the outcome.
//
// Safety rules:
//  • Addresses come only from donate/wallets.json and are checked by WalletVerifier
//    (known network, address checksum, QR fingerprint, QR read-back). A wallet that fails is shown
//    as unavailable with the reason; the others keep working.
//  • "Copied" appears only after the clipboard is read back and equals the address.
//  • Prices come from one fixed host (CoinGecko), are cached, and are always labelled as an
//    estimate with their age. Without a price the address and QR code still work.
//  • External links (card / PayPal, crypto purchase providers) must be https on an allowlisted host.
//  • No prompts: this screen opens only when the user asks for it.
import SwiftUI
import AppKit
import PerfLimiterShared
import DonationKit

// MARK: - Prices

@MainActor
final class PriceService: ObservableObject {
    struct Snapshot: Codable { var usd: [String: Decimal]; var fetched: Date }

    @Published private(set) var snapshot: Snapshot?
    @Published private(set) var note = ""
    private var busy = false
    private static let cacheKey = "PerfLimiter.priceCache.v1"
    private static let ids = ["bitcoin", "ethereum", "solana", "binancecoin", "tether", "usd-coin"]
    private static let endpoint = URL(string: "https://api.coingecko.com/api/v3/simple/price?ids="
        + ids.joined(separator: ",") + "&vs_currencies=usd")!

    init() {
        if let d = UserDefaults.standard.data(forKey: Self.cacheKey),
           let s = try? JSONDecoder().decode(Snapshot.self, from: d) { snapshot = s }
    }

    var age: TimeInterval? { snapshot.map { Date().timeIntervalSince($0.fetched) } }
    var isStale: Bool { (age ?? .infinity) > 3600 }

    func price(_ id: String) -> Decimal? { snapshot?.usd[id] }

    /// Fetches at most every 10 minutes, and only while the support screen is open.
    func refreshIfNeeded() {
        guard !busy, (age ?? .infinity) > 600 else { return }
        busy = true
        note = "Updating prices…"
        var req = URLRequest(url: Self.endpoint, timeoutInterval: 8)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: req) { data, resp, err in
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let parsed = data.flatMap { try? JSONDecoder().decode([String: [String: Decimal]].self, from: $0) }
            let failed = err != nil
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.finish(code: code, parsed: parsed, failed: failed) }
            }
        }.resume()
    }

    private func finish(code: Int, parsed: [String: [String: Decimal]]?, failed: Bool) {
        busy = false
        if failed { note = "Offline — prices could not be updated."; return }
        if code == 429 { note = "Price service is busy — try again in a minute."; return }
        guard code == 200, let parsed else { note = "Prices are unavailable right now."; return }
        var usd: [String: Decimal] = [:]
        for (id, v) in parsed {
            guard let p = v["usd"], p > 0, p < 10_000_000 else { continue }
            if id == "tether" || id == "usd-coin", p < 0.5 || p > 1.5 { continue }  // reject nonsense
            usd[id] = p
        }
        guard !usd.isEmpty else { note = "Prices are unavailable right now."; return }
        let s = Snapshot(usd: usd, fetched: Date())
        snapshot = s
        note = ""
        if let d = try? JSONEncoder().encode(s) { UserDefaults.standard.set(d, forKey: Self.cacheKey) }
    }
}

// MARK: - Model

struct OnrampProvider: Identifiable, Hashable {
    var id: String { name }
    var name: String
    var url: URL
    var role: String
    var note: String
}

@MainActor
final class DonationModel: ObservableObject {
    enum Page { case home, crypto, noCrypto }
    static let presets = [3, 5, 10, 25]
    private static let linkHosts: [String: Set<String>] = [
        "stripe": ["buy.stripe.com", "donate.stripe.com"],
        "paypal": ["www.paypal.com", "paypal.me", "www.paypal.me"],
    ]
    static let onrampHosts: Set<String> = [
        "www.coinbase.com", "coinbase.com", "www.moonpay.com", "buy.moonpay.com", "transak.com", "global.transak.com",
        "ramp.network", "app.ramp.network", "www.kraken.com", "kraken.com", "cash.app", "strike.me", "robinhood.com",
        "phantom.com", "phantom.app",
    ]

    @Published var page: Page = .home
    @Published var amountUSD: Int? = 5
    @Published var customText = ""
    @Published var wallets: [Wallet] = []
    @Published var status: [String: WalletStatus] = [:]
    @Published var asset = ""
    @Published var selected = ""
    @Published var image: NSImage?
    @Published var copied = false
    @Published var message = ""
    @Published var links: [String: URL] = [:]
    @Published var providers: [OnrampProvider] = []
    @Published var onrampNote = ""
    @Published var loadError = ""
    let prices = PriceService()

    private let root = Bundle.main.resourceURL?.appendingPathComponent("donate")

    var current: Wallet? { wallets.first { $0.id == selected } }
    var info: NetworkInfo? { current.flatMap(NetworkInfo.lookup) }
    var assets: [String] { wallets.map(\.asset).reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
    func networks(for asset: String) -> [Wallet] { wallets.filter { $0.asset == asset } }
    func isVerified(_ id: String) -> Bool { status[id]?.isVerified ?? false }

    func load() {
        guard wallets.isEmpty else { return }
        guard let root, let f = try? WalletVerifier.loadFile(root) else {
            loadError = "The wallet list is missing from this copy of PerfLimiter, so crypto tips are unavailable."
            return
        }
        wallets = f.wallets
        for w in f.wallets { status[w.id] = WalletVerifier.verify(w, root: root) }
        links = Self.loadLinks(root)
        loadOnramp(root)
        select(isVerified(f.default) ? f.default : (f.wallets.first { isVerified($0.id) }?.id ?? f.default))
    }

    func choose(asset a: String) {
        let options = networks(for: a)
        select((options.first { isVerified($0.id) } ?? options.first)?.id ?? selected)
    }

    func select(_ id: String) {
        selected = id
        copied = false
        message = ""
        image = nil
        guard let w = current else { return }
        asset = w.asset
        guard isVerified(id), let root, let raw = try? Data(contentsOf: root.appendingPathComponent(w.qr)) else { return }
        image = NSImage(data: raw)
    }

    /// The custom amount, if it is a whole number of dollars from 1 to 1,000.
    var effectiveUSD: Int? {
        if let a = amountUSD { return a }
        guard let v = Int(customText.trimmingCharacters(in: .whitespaces)), (1...1000).contains(v) else { return nil }
        return v
    }

    /// Estimated amount of the selected asset for the chosen dollar amount, or nil without a price.
    var estimate: Decimal? {
        guard let usd = effectiveUSD, let info, let p = prices.price(info.priceID), p > 0 else { return nil }
        var v = Decimal(usd) / p, r = Decimal()
        NSDecimalRound(&r, &v, info.decimals, .plain)
        return r
    }

    var walletLink: URL? {
        guard let w = current, let info, isVerified(w.id) else { return nil }
        return WalletLink.url(for: w, info: info, amount: estimate)
    }

    func copyAddress() {
        guard let w = current, isVerified(w.id) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(w.address, forType: .string)
        copied = pb.string(forType: .string) == w.address
        message = copied ? "" : "Copy failed — select the address and copy it by hand."
    }

    func openWallet() {
        guard let url = walletLink else { return }
        if NSWorkspace.shared.urlForApplication(toOpen: url) == nil {
            message = "No wallet app on this Mac opens \(url.scheme ?? "") links. Scan the QR code with your phone's wallet instead."
            return
        }
        NSWorkspace.shared.open(url)
    }

    func open(_ kind: String, amount: Int? = nil) {
        guard var url = links[kind] else { return }
        if kind == "stripe", let amount, var c = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            var q = (c.queryItems ?? []).filter { $0.name != "prefilled_amount" }
            q.append(URLQueryItem(name: "prefilled_amount", value: String(amount * 100)))
            c.queryItems = q
            if let u = c.url { url = u }
        }
        NSWorkspace.shared.open(url)
    }

    private static func safeURL(_ s: String, hosts: Set<String>) -> URL? {
        let s = s.trimmingCharacters(in: .whitespaces)
        guard s.count < 400, let c = URLComponents(string: s), c.scheme == "https", let host = c.host,
              hosts.contains(host), c.user == nil, c.password == nil, c.port == nil else { return nil }
        return c.url
    }

    /// The owner's own card / PayPal pages (optional, not in the public repo).
    private static func loadLinks(_ root: URL) -> [String: URL] {
        guard let d = try? Data(contentsOf: root.appendingPathComponent("payment-links.json")),
              let raw = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [:] }
        var out: [String: URL] = [:]
        for (kind, hosts) in linkHosts {
            if let u = safeURL(raw[kind] as? String ?? "", hosts: hosts) { out[kind] = u }
        }
        return out
    }

    /// Where to buy crypto for the first time (donate/onramp.json). Unsafe entries are dropped.
    private func loadOnramp(_ root: URL) {
        guard let d = try? Data(contentsOf: root.appendingPathComponent("onramp.json")),
              let raw = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return }
        onrampNote = raw["note"] as? String ?? ""
        providers = (raw["providers"] as? [[String: Any]] ?? []).compactMap { p in
            guard let name = p["name"] as? String, let url = Self.safeURL(p["url"] as? String ?? "", hosts: Self.onrampHosts)
            else { return nil }
            return OnrampProvider(name: name, url: url, role: p["role"] as? String ?? "", note: p["note"] as? String ?? "")
        }
    }
}

// MARK: - Views

struct SupportView: View {
    @ObservedObject var donation: DonationModel
    @ObservedObject private var prices: PriceService

    init(donation: DonationModel) {
        self.donation = donation
        self._prices = ObservedObject(wrappedValue: donation.prices)
    }

    var body: some View {
        ScrollView {
            Group {
                switch donation.page {
                case .home: home
                case .crypto: crypto
                case .noCrypto: noCrypto
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .transition(.opacity)
        }
        .animation(.easeInOut(duration: 0.2), value: donation.page)
        .onAppear { donation.load() }
    }

    // Page 1 — choose an amount and a way to pay.
    private var home: some View {
        VStack(spacing: 14) {
            Text("🍺").font(.system(size: 40))
            Text("Buy me a beer").font(.title2.weight(.semibold))
            Text("Enjoying PerfLimiter? Your support helps maintain this free application and develop future improvements.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 420)

            HStack(spacing: 8) {
                ForEach(DonationModel.presets, id: \.self) { a in
                    amountChip("$\(a)", selected: donation.amountUSD == a) { donation.amountUSD = a }
                }
                amountChip("Custom", selected: donation.amountUSD == nil) { donation.amountUSD = nil }
            }
            if donation.amountUSD == nil {
                HStack(spacing: 4) {
                    Text("$")
                    TextField("Amount", text: $donation.customText).frame(width: 80).textFieldStyle(.roundedBorder)
                    Text("USD").foregroundStyle(.secondary)
                }
                .font(.callout)
            }

            VStack(spacing: 8) {
                Button { donation.page = .crypto; donation.prices.refreshIfNeeded() } label: {
                    Label("Send cryptocurrency", systemImage: "bitcoinsign.circle").frame(width: 230)
                }
                .controlSize(.large).buttonStyle(.borderedProminent).tint(Palette.accent)
                .disabled(!donation.loadError.isEmpty)
                Button { donation.page = .noCrypto } label: { Text("I don't have crypto").frame(width: 230) }
                    .controlSize(.large)
                Button("Maybe later") { NSApp.keyWindow?.performClose(nil) }
                    .buttonStyle(.link).font(.callout).padding(.top, 2)
            }

            if !donation.loadError.isEmpty { warning(donation.loadError) }
            if !donation.links.isEmpty { cardAndPayPal }

            Text("PerfLimiter is free and open source, with every feature included. Tips are optional and never unlock anything.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }

    // Page 2 — pick a coin and network, then scan or copy.
    private var crypto: some View {
        VStack(alignment: .leading, spacing: 12) {
            header("Send cryptocurrency")

            Picker("Coin", selection: Binding(get: { donation.asset }, set: { donation.choose(asset: $0) })) {
                ForEach(donation.assets, id: \.self) { Text($0).tag($0) }
            }
            .pickerStyle(.segmented)

            let options = donation.networks(for: donation.asset)
            if options.count > 1 {
                Picker("Network", selection: Binding(get: { donation.selected }, set: { donation.select($0) })) {
                    ForEach(options) { w in Text(w.network).tag(w.id) }
                }
                .pickerStyle(.segmented)
            }

            Card {
                HStack(alignment: .top, spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white)
                        if let img = donation.image {
                            Image(nsImage: img).resizable().interpolation(.high).scaledToFit().padding(6)
                                .transition(.opacity.combined(with: .scale(scale: 0.96)))
                        } else {
                            Image(systemName: "qrcode").font(.system(size: 40)).foregroundStyle(.gray.opacity(0.4))
                        }
                    }
                    .frame(width: 150, height: 150)
                    .animation(.easeInOut(duration: 0.25), value: donation.selected)

                    VStack(alignment: .leading, spacing: 7) {
                        if let w = donation.current {
                            if case .disabled(let why)? = donation.status[w.id] {
                                warning("\(w.asset) on \(w.network) is unavailable: \(why)")
                            } else {
                                Text("\(w.asset) on \(w.network)").font(.headline)
                                estimateLine(w)
                                Text(w.address).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                HStack(spacing: 8) {
                                    Button { donation.copyAddress() } label: {
                                        Label(donation.copied ? "Copied" : "Copy address", systemImage: donation.copied ? "checkmark" : "doc.on.doc")
                                            .contentTransition(.symbolEffect(.replace))
                                    }
                                    if donation.walletLink != nil {
                                        Button { donation.openWallet() } label: { Label("Open in wallet", systemImage: "wallet.pass") }
                                    }
                                }
                                .controlSize(.small)
                                .animation(.easeInOut(duration: 0.2), value: donation.copied)
                                HStack(spacing: 5) {
                                    Image(systemName: "checkmark.seal.fill").foregroundStyle(Palette.free)
                                    Text("Verified: checksum, fingerprint and QR read-back").font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                        if !donation.message.isEmpty { warning(donation.message) }
                    }
                }
            }

            if let w = donation.current, let info = donation.info, donation.isVerified(w.id) {
                VStack(alignment: .leading, spacing: 5) {
                    Label("Send only \(w.asset) on \(w.network) to this address. Other coins or networks can be lost for good.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(info.feeNote).foregroundStyle(.secondary)
                    Text("1. Open your wallet and choose Send.  2. Scan the code or paste the address.  3. Check the coin, network, amount and fee, then confirm yourself.")
                        .foregroundStyle(.secondary)
                    Text("Lowest fees: USDC on Solana, or ETH on Base.").foregroundStyle(.secondary)
                }
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // Page 3 — beginners: how to get crypto, honestly.
    private var noCrypto: some View {
        VStack(alignment: .leading, spacing: 12) {
            header("New to crypto?")
            Text("PerfLimiter can't take cards directly. You can still tip by buying a little crypto in an app you trust and sending it from there:")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                step(1, "Buy crypto with a well-known provider (it will ask you to verify your identity).")
                step(2, "Receive it into your own account or wallet with that provider.")
                step(3, "Choose Send.")
                step(4, "Scan the PerfLimiter QR code from “Send cryptocurrency”, or paste the address.")
                step(5, "Check the recipient address, coin, network and fee.")
                step(6, "Confirm the transfer yourself. PerfLimiter never sees or moves your money.")
            }
            if !donation.providers.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(donation.providers) { p in
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(p.name).font(.system(size: 13, weight: .semibold))
                                        if !p.role.isEmpty { Badge(text: p.role.uppercased(), color: p.role == "recommended" ? Palette.free : .gray) }
                                    }
                                    if !p.note.isEmpty {
                                        Text(p.note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                Spacer()
                                Button("Open") { NSWorkspace.shared.open(p.url) }.controlSize(.small)
                            }
                        }
                    }
                }
            }
            if !donation.onrampNote.isEmpty {
                Text(donation.onrampNote).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Text("Card purchases have minimums and fees, so a very small tip by card can cost more in fees than the tip itself. If so, no worries — starring the project on GitHub or telling a friend helps too.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Go to Send cryptocurrency") { donation.page = .crypto; donation.prices.refreshIfNeeded() }
                Link("Star on GitHub", destination: URL(string: "https://github.com/OpenIteration/PerfLimiter")!)
            }
            .controlSize(.small)
        }
    }

    @ViewBuilder private func estimateLine(_ w: Wallet) -> some View {
        if let usd = donation.effectiveUSD {
            if let e = donation.estimate, let info = donation.info {
                let age = prices.age.map { Self.ago($0) } ?? ""
                VStack(alignment: .leading, spacing: 1) {
                    Text("≈ \(NSDecimalNumber(decimal: e).stringValue) \(w.asset) for $\(usd)")
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    Text(info.stablecoin ? "Estimate: \(w.asset) is designed to track $1 (price \(age))."
                                         : "Estimate from CoinGecko, \(age)\(prices.isStale ? " — may be out of date" : ""). Your wallet shows the exact amount.")
                        .font(.caption2).foregroundStyle(prices.isStale ? .orange : .secondary)
                }
            } else {
                Text(prices.note.isEmpty ? "No price yet — send any amount you like." : "\(prices.note) Send any amount you like.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private static func ago(_ s: TimeInterval) -> String {
        if s < 90 { return "just now" }
        if s < 5400 { return "\(Int(s / 60)) min ago" }
        if s < 172_800 { return "\(Int(s / 3600)) h ago" }
        return "\(Int(s / 86400)) days ago"
    }

    private func header(_ title: String) -> some View {
        HStack {
            Button { donation.page = .home } label: { Label("Back", systemImage: "chevron.left") }
                .buttonStyle(.borderless)
            Spacer()
            Text(title).font(.headline)
            Spacer()
            Text(donation.effectiveUSD.map { "$\($0)" } ?? "").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 60, alignment: .trailing)
        }
    }

    private func amountChip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .semibold))
                .frame(minWidth: 52).padding(.vertical, 6).padding(.horizontal, 6)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? Palette.accent.opacity(0.85) : Color.secondary.opacity(0.15)))
                .foregroundStyle(selected ? .white : .primary)
        }
        .buttonStyle(.plain)
        .animation(.easeInOut(duration: 0.15), value: selected)
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("\(n)").font(.caption.weight(.bold)).frame(width: 18, height: 18)
                .background(Circle().fill(Palette.accent.opacity(0.2)))
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
    }

    private var cardAndPayPal: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                if donation.links["stripe"] != nil {
                    Button { donation.open("stripe", amount: donation.effectiveUSD) } label: {
                        Label("Card or Apple Pay", systemImage: "creditcard")
                    }
                }
                if donation.links["paypal"] != nil {
                    Button { donation.open("paypal") } label: { Label("PayPal", systemImage: "p.circle") }
                }
                Text("Opens a secure payment page in your browser. PerfLimiter never sees card details.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
