// SupportView.swift — "Buy me a beer", the same design as DENBOX-AI's donate.py.
//
// Nothing here moves money. Crypto is a QR code and an address the supporter copies into their
// own wallet. Card / Apple Pay / PayPal open the owner's own hosted Stripe or PayPal page, and only
// when Resources/donate/payment-links.json exists with an allowed https host.
// Safety rules (as in DENBOX):
//  • Addresses come only from donate/wallets.json; QR pictures are the owner's originals.
//  • A code is shown only if the picture's SHA-256 matches AND Apple's QR detector decodes it to
//    exactly the listed address.
//  • "Copied" appears only after the clipboard is read back and equals the address.
//  • The app never says a payment succeeded: it cannot see the outcome.
import SwiftUI
import AppKit
import CryptoKit
import CoreImage

struct Wallet: Codable, Identifiable, Hashable {
    var id: String
    var asset: String
    var network: String
    var address: String
    var qr: String
    var sha256: String
}

private struct WalletFile: Codable { var `default`: String; var wallets: [Wallet] }

@MainActor
final class DonationModel: ObservableObject {
    static let presets = [3, 5, 10, 25, 50]
    private static let hosts: [String: Set<String>] = [
        "stripe": ["buy.stripe.com", "donate.stripe.com"],
        "paypal": ["www.paypal.com", "paypal.me", "www.paypal.me"],
    ]

    @Published var wallets: [Wallet] = []
    @Published var selected = ""
    @Published var image: NSImage?
    @Published var error = ""
    @Published var copied = false
    @Published var links: [String: URL] = [:]

    private let root = Bundle.main.resourceURL?.appendingPathComponent("donate")

    var current: Wallet? { wallets.first { $0.id == selected } }

    func load() {
        guard wallets.isEmpty else { return }
        guard let root, let d = try? Data(contentsOf: root.appendingPathComponent("wallets.json")),
              let f = try? JSONDecoder().decode(WalletFile.self, from: d) else {
            error = "The wallet list is missing from this copy of PerfLimiter."
            return
        }
        wallets = f.wallets
        links = Self.loadLinks(root)
        select(f.default)
    }

    func select(_ id: String) {
        selected = id
        copied = false
        image = nil
        error = ""
        guard let w = current, let root else { return }
        guard let raw = try? Data(contentsOf: root.appendingPathComponent(w.qr)) else {
            error = "The QR picture is missing, so it is not shown."; return
        }
        let hash = SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined()
        guard hash == w.sha256 else {
            error = "The QR picture does not match its recorded fingerprint, so it is not shown."; return
        }
        guard Self.decode(raw) == [w.address] else {
            error = "The QR picture does not read back as the listed address, so it is not shown."; return
        }
        image = NSImage(data: raw)
    }

    func copyAddress() {
        guard let w = current, image != nil else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(w.address, forType: .string)
        copied = pb.string(forType: .string) == w.address
        if !copied { error = "Copy failed — select the address and copy it by hand." }
    }

    func open(_ kind: String, amount: Int? = nil) {
        guard var url = links[kind] else { return }
        if kind == "stripe", let amount, Self.presets.contains(amount),
           var c = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            var q = (c.queryItems ?? []).filter { $0.name != "prefilled_amount" }
            q.append(URLQueryItem(name: "prefilled_amount", value: String(amount * 100)))
            c.queryItems = q
            if let u = c.url { url = u }
        }
        NSWorkspace.shared.open(url)
    }

    /// Reads a QR picture with Apple's detector: scaled to ≤ 460 px and padded with a white border,
    /// as DENBOX does, so phone-camera JPEGs decode reliably.
    static func decode(_ raw: Data) -> Set<String> {
        guard let src = NSImage(data: raw)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return [] }
        let scale = min(1, 460 / Double(max(src.width, src.height)))
        let w = Int(Double(src.width) * scale), h = Int(Double(src.height) * scale), pad = 40
        guard let ctx = CGContext(data: nil, width: w + 2 * pad, height: h + 2 * pad, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return [] }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w + 2 * pad, height: h + 2 * pad))
        ctx.interpolationQuality = .high
        ctx.draw(src, in: CGRect(x: pad, y: pad, width: w, height: h))
        guard let img = ctx.makeImage(),
              let det = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) else { return [] }
        return Set(det.features(in: CIImage(cgImage: img)).compactMap { ($0 as? CIQRCodeFeature)?.messageString })
    }

    /// The owner's own payment links. Missing or unsafe links count as "not set up".
    private static func loadLinks(_ root: URL) -> [String: URL] {
        guard let d = try? Data(contentsOf: root.appendingPathComponent("payment-links.json")),
              let raw = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [:] }
        var out: [String: URL] = [:]
        for (kind, allowed) in hosts {
            let s = (raw[kind] as? String ?? "").trimmingCharacters(in: .whitespaces)
            guard s.count < 400, let c = URLComponents(string: s), c.scheme == "https", let host = c.host,
                  allowed.contains(host), c.user == nil, c.password == nil, c.port == nil, let u = c.url else { continue }
            out[kind] = u
        }
        return out
    }
}

struct SupportView: View {
    @ObservedObject var donation: DonationModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Text("🍺").font(.system(size: 30))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Buy me a beer").font(.title3.weight(.semibold))
                        Text("PerfLimiter is free and works fully without paying. If it helps you, a tip is welcome.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }

                if !donation.links.isEmpty { cardAndPayPal }

                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("Pay with", selection: Binding(get: { donation.selected }, set: { donation.select($0) })) {
                            ForEach(donation.wallets) { w in Text("\(w.asset) · \(w.network)").tag(w.id) }
                        }
                        .pickerStyle(.menu)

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
                            .frame(width: 170, height: 170)
                            .animation(.easeInOut(duration: 0.25), value: donation.selected)

                            VStack(alignment: .leading, spacing: 8) {
                                if let w = donation.current, donation.image != nil {
                                    HStack(spacing: 6) {
                                        Image(systemName: "checkmark.seal.fill").foregroundStyle(Palette.free)
                                        Text("Verified: the code reads back as this address").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Text(w.address).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                    HStack {
                                        Button { donation.copyAddress() } label: {
                                            Label(donation.copied ? "Copied" : "Copy address", systemImage: donation.copied ? "checkmark" : "doc.on.doc")
                                                .contentTransition(.symbolEffect(.replace))
                                        }
                                        .controlSize(.small)
                                    }
                                    .animation(.easeInOut(duration: 0.2), value: donation.copied)
                                    Text("Send only \(w.asset) on \(w.network) to this address. Other coins or networks can be lost.")
                                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                }
                                if !donation.error.isEmpty {
                                    Label(donation.error, systemImage: "exclamationmark.triangle.fill")
                                        .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }

                Text("You pay from your own wallet. PerfLimiter can't see whether a payment went through and never asks again.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
        }
        .onAppear { donation.load() }
    }

    private var cardAndPayPal: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                if donation.links["stripe"] != nil {
                    Text("Card or Apple Pay").font(.system(size: 12, weight: .semibold))
                    HStack {
                        ForEach(DonationModel.presets, id: \.self) { a in
                            Button("$\(a)") { donation.open("stripe", amount: a) }.controlSize(.small)
                        }
                    }
                }
                if donation.links["paypal"] != nil {
                    Button { donation.open("paypal") } label: { Label("PayPal", systemImage: "p.circle") }.controlSize(.small)
                }
                Text("Opens a secure payment page in your browser. PerfLimiter never sees card details.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
