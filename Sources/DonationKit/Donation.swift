// Donation.swift — the verified wallet list behind "Buy me a beer".
//
// Single source of truth: Resources/donate/wallets.json. Nothing here invents, edits or shortens an
// address. A wallet is offered only when ALL checks pass:
//   1. its (asset, network) pair is in the explicit table below (networks are never guessed from
//      the address format);
//   2. the address passes that network's own checksum / format rules;
//   3. the QR picture's SHA-256 matches wallets.json;
//   4. Apple's QR detector reads the picture back as exactly that address.
// A wallet that fails is disabled with a reason; the others stay available.
import Foundation
import CryptoKit
import CoreImage
import ImageIO

public struct Wallet: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var asset: String
    public var network: String
    public var address: String
    public var qr: String
    public var sha256: String
    /// Set by the owner to pause one wallet (for example, an account not yet able to receive).
    public var disabled: String?

    public init(id: String, asset: String, network: String, address: String, qr: String, sha256: String, disabled: String? = nil) {
        self.id = id; self.asset = asset; self.network = network
        self.address = address; self.qr = qr; self.sha256 = sha256; self.disabled = disabled
    }
}

public struct WalletFile: Codable, Sendable {
    public var `default`: String
    public var wallets: [Wallet]
}

/// What PerfLimiter knows about one supported (asset, network) pair.
public struct NetworkInfo: Sendable {
    public enum Format: Sendable { case bitcoin, tron, solana, evm, stellar }
    public let asset: String
    public let network: String
    public let format: Format
    /// CoinGecko id used for the USD estimate.
    public let priceID: String
    /// Decimal places shown for an estimate (never more than the asset supports).
    public let decimals: Int
    /// True for coins designed to track the US dollar.
    public let stablecoin: Bool
    /// Plain-language note about fees on this network. Never a number: the wallet shows the real fee.
    public let feeNote: String
    /// EVM chain id for EIP-681 links, when the network has one wallets understand.
    public let evmChainID: Int?
    /// SPL token mint for Solana Pay links (USDC), when applicable.
    public let splMint: String?

    /// The explicit table. A wallets.json entry whose pair is not listed here is not offered.
    public static let table: [NetworkInfo] = [
        .init(asset: "BTC", network: "Bitcoin", format: .bitcoin, priceID: "bitcoin", decimals: 8, stablecoin: false,
              feeNote: "Bitcoin network fees can be a large share of a small tip. Your wallet shows the exact fee before you confirm.",
              evmChainID: nil, splMint: nil),
        .init(asset: "USDT", network: "TRON (TRC-20)", format: .tron, priceID: "tether", decimals: 2, stablecoin: true,
              feeNote: "Sending USDT on TRON uses TRX (energy) for the fee. Your wallet shows it before you confirm.",
              evmChainID: nil, splMint: nil),
        .init(asset: "USDC", network: "Solana (SPL)", format: .solana, priceID: "usd-coin", decimals: 2, stablecoin: true,
              feeNote: "Solana fees are usually a fraction of a cent, paid in SOL. One of the cheapest ways to send a small tip.",
              evmChainID: nil, splMint: "EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v"),
        .init(asset: "SOL", network: "Solana", format: .solana, priceID: "solana", decimals: 4, stablecoin: false,
              feeNote: "Solana fees are usually a fraction of a cent.",
              evmChainID: nil, splMint: nil),
        .init(asset: "ETH", network: "Ethereum Mainnet", format: .evm, priceID: "ethereum", decimals: 6, stablecoin: false,
              feeNote: "Ethereum mainnet fees can be more than a small tip. ETH on Base is usually far cheaper.",
              evmChainID: 1, splMint: nil),
        .init(asset: "ETH", network: "Base", format: .evm, priceID: "ethereum", decimals: 6, stablecoin: false,
              feeNote: "Base fees are usually a few cents or less. Make sure your wallet is set to Base, not Ethereum.",
              evmChainID: 8453, splMint: nil),
        .init(asset: "BNB", network: "BNB Smart Chain (BEP-20)", format: .evm, priceID: "binancecoin", decimals: 5, stablecoin: false,
              feeNote: "BNB Smart Chain fees are usually a few cents, paid in BNB.",
              evmChainID: 56, splMint: nil),
        .init(asset: "USDC", network: "Stellar", format: .stellar, priceID: "usd-coin", decimals: 2, stablecoin: true,
              feeNote: "Stellar fees are a tiny fraction of a cent, paid in XLM. No memo is needed for this address.",
              evmChainID: nil, splMint: nil),
        .init(asset: "USDC", network: "Arc", format: .evm, priceID: "usd-coin", decimals: 2, stablecoin: true,
              feeNote: "Arc is a newer network. Only send if your wallet supports Arc.",
              evmChainID: nil, splMint: nil),
    ]

    public static func lookup(_ w: Wallet) -> NetworkInfo? {
        table.first { $0.asset == w.asset && $0.network == w.network }
    }
}

public enum WalletStatus: Equatable, Sendable {
    case verified
    case disabled(String)
    public var isVerified: Bool { self == .verified }
}

public enum WalletVerifier {
    public static func loadFile(_ root: URL) throws -> WalletFile {
        try JSONDecoder().decode(WalletFile.self, from: Data(contentsOf: root.appendingPathComponent("wallets.json")))
    }

    /// Runs every check on one wallet. `root` is the donate folder that holds wallets.json and qr/.
    public static func verify(_ w: Wallet, root: URL) -> WalletStatus {
        if let why = w.disabled, !why.isEmpty { return .disabled(why) }
        guard let info = NetworkInfo.lookup(w) else {
            return .disabled("\(w.asset) on \(w.network) is not a network PerfLimiter knows, so it is not offered.")
        }
        if let problem = AddressCheck.problem(w.address, format: info.format) {
            return .disabled("The address failed the \(w.network) format check (\(problem)).")
        }
        let file = root.appendingPathComponent(w.qr).standardizedFileURL
        guard file.path.hasPrefix(root.standardizedFileURL.path + "/"),
              let raw = try? Data(contentsOf: file) else {
            return .disabled("The QR picture is missing.")
        }
        guard sha256Hex(raw) == w.sha256.lowercased() else {
            return .disabled("The QR picture does not match its recorded fingerprint.")
        }
        guard decodeQR(raw) == [w.address] else {
            return .disabled("The QR picture does not read back as the listed address.")
        }
        return .verified
    }

    public static func sha256Hex(_ d: Data) -> String {
        SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined()
    }

    /// Reads a QR picture with Apple's detector, scaled to ≤ 460 px and padded with a white
    /// border so phone-camera JPEGs decode reliably.
    public static func decodeQR(_ raw: Data) -> Set<String> {
        guard let srcRef = CGImageSourceCreateWithData(raw as CFData, nil),
              let src = CGImageSourceCreateImageAtIndex(srcRef, 0, nil) else { return [] }
        let scale = min(1, 460 / Double(max(src.width, src.height)))
        let w = Int(Double(src.width) * scale), h = Int(Double(src.height) * scale), pad = 40
        guard let ctx = CGContext(data: nil, width: w + 2 * pad, height: h + 2 * pad, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return [] }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w + 2 * pad, height: h + 2 * pad))
        ctx.interpolationQuality = .high
        ctx.draw(src, in: CGRect(x: pad, y: pad, width: w, height: h))
        guard let img = ctx.makeImage(),
              let det = CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
                                   options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) else { return [] }
        return Set(det.features(in: CIImage(cgImage: img)).compactMap { ($0 as? CIQRCodeFeature)?.messageString })
    }
}

// MARK: - Payment links a wallet app can open (BIP-21, EIP-681, Solana Pay)

public enum WalletLink {
    /// A link that opens the supporter's own wallet with the address (and an estimated amount)
    /// filled in. The wallet still shows everything and asks the supporter to confirm.
    /// Returns nil where no widely supported standard exists for the network.
    public static func url(for w: Wallet, info: NetworkInfo, amount: Decimal?) -> URL? {
        func plain(_ d: Decimal, _ places: Int) -> String {
            var v = d, r = Decimal()
            NSDecimalRound(&r, &v, places, .plain)
            return NSDecimalNumber(decimal: r).stringValue
        }
        switch info.format {
        case .bitcoin:
            var s = "bitcoin:\(w.address)"
            if let a = amount { s += "?amount=\(plain(a, 8))" }
            return URL(string: s)
        case .solana:
            var q: [String] = []
            if let a = amount { q.append("amount=\(plain(a, info.splMint == nil ? 9 : 6))") }
            if let mint = info.splMint { q.append("spl-token=\(mint)") }
            q.append("label=PerfLimiter")
            return URL(string: "solana:\(w.address)?" + q.joined(separator: "&"))
        case .evm:
            guard let chain = info.evmChainID else { return nil }
            var s = "ethereum:\(w.address)@\(chain)"
            if let a = amount, !info.stablecoin {
                var wei = a * Decimal(sign: .plus, exponent: 18, significand: 1), r = Decimal()
                NSDecimalRound(&r, &wei, 0, .plain)
                s += "?value=\(NSDecimalNumber(decimal: r).stringValue)"
            }
            return URL(string: s)
        case .tron, .stellar:
            return nil
        }
    }
}

// MARK: - Address checks (checksums where the network has them)

public enum AddressCheck {
    /// nil when the address is valid for the format; otherwise a short reason.
    public static func problem(_ a: String, format: NetworkInfo.Format) -> String? {
        switch format {
        case .bitcoin: return bitcoin(a)
        case .tron: return tron(a)
        case .solana: return solana(a)
        case .evm: return evm(a)
        case .stellar: return stellar(a)
        }
    }

    // Bitcoin: bech32 / bech32m (BIP-173/350) or legacy Base58Check P2PKH / P2SH.
    static func bitcoin(_ a: String) -> String? {
        if a.lowercased().hasPrefix("bc1") { return bech32(a, hrp: "bc") }
        guard let b = Base58.decode(a), b.count == 25 else { return "not Base58Check" }
        guard b[0] == 0x00 || b[0] == 0x05 else { return "wrong version byte" }
        return base58CheckOK(b) ? nil : "checksum mismatch"
    }

    static func bech32(_ addr: String, hrp: String) -> String? {
        guard addr == addr.lowercased() || addr == addr.uppercased() else { return "mixed case" }
        let a = addr.lowercased()
        let charset = Array("qpzry9x8gf2tvdw0s3jn54khce6mua7l")
        guard let sep = a.lastIndex(of: "1"), a[..<sep] == hrp else { return "wrong prefix" }
        var data: [UInt8] = []
        for c in a[a.index(after: sep)...] {
            guard let i = charset.firstIndex(of: c) else { return "invalid character" }
            data.append(UInt8(i))
        }
        guard data.count >= 7 else { return "too short" }
        func polymod(_ v: [UInt8]) -> UInt32 {
            let gen: [UInt32] = [0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3]
            var chk: UInt32 = 1
            for x in v {
                let b = chk >> 25
                chk = ((chk & 0x1ffffff) << 5) ^ UInt32(x)
                for i in 0..<5 where (b >> i) & 1 == 1 { chk ^= gen[i] }
            }
            return chk
        }
        let h = Array(hrp.utf8)
        let expanded = h.map { $0 >> 5 } + [0] + h.map { $0 & 31 }
        let version = data[0]
        let constant: UInt32 = version == 0 ? 1 : 0x2bc830a3
        guard polymod(expanded + data) == constant else { return "checksum mismatch" }
        // Witness program length: 20 or 32 bytes for v0.
        let bits = (data.count - 7) * 5
        if version == 0 && bits / 8 != 20 && bits / 8 != 32 { return "wrong program length" }
        return nil
    }

    // TRON: Base58Check, 25 bytes, version 0x41.
    static func tron(_ a: String) -> String? {
        guard a.hasPrefix("T"), let b = Base58.decode(a), b.count == 25 else { return "not a TRON Base58Check address" }
        guard b[0] == 0x41 else { return "wrong version byte" }
        return base58CheckOK(b) ? nil : "checksum mismatch"
    }

    static func base58CheckOK(_ b: [UInt8]) -> Bool {
        let payload = Array(b[0..<(b.count - 4)])
        let first = Array(SHA256.hash(data: Data(payload)))
        let second = Array(SHA256.hash(data: Data(first)))
        return Array(second[0..<4]) == Array(b[(b.count - 4)...])
    }

    // Solana: a Base58 public key of exactly 32 bytes (Solana has no address checksum).
    static func solana(_ a: String) -> String? {
        guard let b = Base58.decode(a), b.count == 32 else { return "not a 32-byte Base58 key" }
        return nil
    }

    // EVM (Ethereum, Base, BNB Smart Chain, Arc): 0x + 40 hex, EIP-55 checksum when mixed case.
    static func evm(_ a: String) -> String? {
        guard a.hasPrefix("0x"), a.count == 42 else { return "not 0x + 40 hex digits" }
        let hex = String(a.dropFirst(2))
        guard hex.allSatisfy({ $0.isHexDigit }) else { return "not hexadecimal" }
        if hex == hex.lowercased() || hex == hex.uppercased() { return nil }  // no checksum encoded
        return eip55(hex) == hex ? nil : "EIP-55 checksum mismatch"
    }

    public static func eip55(_ hex: String) -> String {
        let lower = hex.lowercased()
        let hash = Keccak.hash256(Array(lower.utf8))
        var out = ""
        for (i, c) in lower.enumerated() {
            let nibble = (hash[i / 2] >> (i % 2 == 0 ? 4 : 0)) & 0xf
            out.append(c.isLetter && nibble >= 8 ? Character(c.uppercased()) : c)
        }
        return out
    }

    // Stellar account (G…): base32 of version 6<<3, 32-byte key, CRC16-XModem (little-endian).
    static func stellar(_ a: String) -> String? {
        guard a.count == 56, a.hasPrefix("G") else { return "not a 56-character G… address" }
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var bits = 0, value: UInt32 = 0
        var bytes: [UInt8] = []
        for c in a {
            guard let i = alphabet.firstIndex(of: c) else { return "invalid character" }
            value = (value << 5) | UInt32(i); bits += 5
            if bits >= 8 { bits -= 8; bytes.append(UInt8((value >> UInt32(bits)) & 0xff)) }
        }
        guard bytes.count == 35, bytes[0] == 6 << 3 else { return "wrong version byte" }
        var crc: UInt16 = 0
        for b in bytes[0..<33] {
            crc ^= UInt16(b) << 8
            for _ in 0..<8 { crc = crc & 0x8000 != 0 ? (crc << 1) ^ 0x1021 : crc << 1 }
        }
        let stored = UInt16(bytes[33]) | UInt16(bytes[34]) << 8
        return crc == stored ? nil : "checksum mismatch"
    }
}

enum Base58 {
    static let alphabet = Array("123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz")
    static func decode(_ s: String) -> [UInt8]? {
        var bytes: [UInt8] = []  // little-endian big number
        for c in s {
            guard let digit = alphabet.firstIndex(of: c) else { return nil }
            var carry = digit
            for i in 0..<bytes.count {
                carry += Int(bytes[i]) * 58
                bytes[i] = UInt8(carry & 0xff)
                carry >>= 8
            }
            while carry > 0 { bytes.append(UInt8(carry & 0xff)); carry >>= 8 }
        }
        let zeros = s.prefix { $0 == "1" }.count
        return Array(repeating: 0, count: zeros) + bytes.reversed()
    }
}

/// Keccak-256 (the original Keccak padding used by Ethereum, not SHA3-256).
public enum Keccak {
    static let rc: [UInt64] = [
        0x0000000000000001, 0x0000000000008082, 0x800000000000808A, 0x8000000080008000,
        0x000000000000808B, 0x0000000080000001, 0x8000000080008081, 0x8000000000008009,
        0x000000000000008A, 0x0000000000000088, 0x0000000080008009, 0x000000008000000A,
        0x000000008000808B, 0x800000000000008B, 0x8000000000008089, 0x8000000000008003,
        0x8000000000008002, 0x8000000000000080, 0x000000000000800A, 0x800000008000000A,
        0x8000000080008081, 0x8000000000008080, 0x0000000080000001, 0x8000000080008008,
    ]
    static let rotc = [1, 3, 6, 10, 15, 21, 28, 36, 45, 55, 2, 14, 27, 41, 56, 8, 25, 43, 62, 18, 39, 61, 20, 44]
    static let piln = [10, 7, 11, 17, 18, 3, 5, 16, 8, 21, 24, 4, 15, 23, 19, 13, 12, 2, 20, 14, 22, 9, 6, 1]

    static func rotl(_ x: UInt64, _ n: Int) -> UInt64 { (x << UInt64(n)) | (x >> UInt64(64 - n)) }

    static func permute(_ st: inout [UInt64]) {
        var bc = [UInt64](repeating: 0, count: 5)
        for round in 0..<24 {
            for i in 0..<5 { bc[i] = st[i] ^ st[i + 5] ^ st[i + 10] ^ st[i + 15] ^ st[i + 20] }
            for i in 0..<5 {
                let t = bc[(i + 4) % 5] ^ rotl(bc[(i + 1) % 5], 1)
                for j in stride(from: 0, to: 25, by: 5) { st[j + i] ^= t }
            }
            var t = st[1]
            for i in 0..<24 {
                let j = piln[i]
                let tmp = st[j]
                st[j] = rotl(t, rotc[i])
                t = tmp
            }
            for j in stride(from: 0, to: 25, by: 5) {
                for i in 0..<5 { bc[i] = st[j + i] }
                for i in 0..<5 { st[j + i] ^= (~bc[(i + 1) % 5]) & bc[(i + 2) % 5] }
            }
            st[0] ^= rc[round]
        }
    }

    public static func hash256(_ data: [UInt8]) -> [UInt8] {
        let rate = 136
        var st = [UInt64](repeating: 0, count: 25)
        var msg = data
        msg.append(0x01)
        while msg.count % rate != 0 { msg.append(0) }
        msg[msg.count - 1] |= 0x80
        for block in stride(from: 0, to: msg.count, by: rate) {
            for i in 0..<(rate / 8) {
                var lane: UInt64 = 0
                for b in 0..<8 { lane |= UInt64(msg[block + i * 8 + b]) << UInt64(8 * b) }
                st[i] ^= lane
            }
            permute(&st)
        }
        var out: [UInt8] = []
        for i in 0..<4 { for b in 0..<8 { out.append(UInt8((st[i] >> UInt64(8 * b)) & 0xff)) } }
        return out
    }
}
