// plwallets — checks the "Buy me a beer" wallets. Used by CI and before every release.
//
//   swift run plwallets [path/to/Resources/donate]
//
// Fails (exit 1) if any wallet does not verify, if an approved address changed, or if the
// checkers stop rejecting known-bad input.
import Foundation
import DonationKit

/// The approved destinations. A change to wallets.json must also change this list, on purpose.
let approved: [String: String] = [
    "btc": "bc1qm3g4r4atgx02znkguka3gwc96vvgrsr8dfafpd",
    "usdt-tron": "TYPhbQ2Ns41AehbecbHhT8XWMMF5ocXFbp",
    "usdc-solana": "FRYG9ezST2YBkYfP815kVTag58WrXEGnzvoWCpQKxJWo",
    "eth-mainnet": "0x6363E26381820f72a0Af321f75CdbfC8Ea1777E1",
    "sol": "FRYG9ezST2YBkYfP815kVTag58WrXEGnzvoWCpQKxJWo",
    "bnb": "0x6363E26381820f72a0Af321f75CdbfC8Ea1777E1",
    "eth-base": "0x6363E26381820f72a0Af321f75CdbfC8Ea1777E1",
    "usdc-stellar": "GB4ANTTJ4NN7G6KWGGO3TTCCLYOH45J6PMS2DUDN2TDLSBOO66PU7JEI",
    "usdc-arc": "0x6363E26381820f72a0Af321f75CdbfC8Ea1777E1",
]

var failures = 0
func check(_ ok: Bool, _ what: String) {
    print(ok ? "  ok    \(what)" : "  FAIL  \(what)")
    if !ok { failures += 1 }
}

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources/donate")

print("Self-tests")
let empty = Keccak.hash256([]).map { String(format: "%02x", $0) }.joined()
check(empty == "c5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470", "Keccak-256 test vector")
check(AddressCheck.eip55("5aaeb6053f3e94c9b9a09f33669435e7ef1beaed") == "5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed",
      "EIP-55 reference vector")
check(AddressCheck.problem("0x6363E26381820f72a0Af321f75CdbfC8Ea1777e1", format: .evm) != nil, "rejects EVM address with one wrong case")
check(AddressCheck.problem("bc1qm3g4r4atgx02znkguka3gwc96vvgrsr8dfafpe", format: .bitcoin) != nil, "rejects Bitcoin address with one wrong character")
check(AddressCheck.problem("TYPhbQ2Ns41AehbecbHhT8XWMMF5ocXFbq", format: .tron) != nil, "rejects TRON address with one wrong character")
check(AddressCheck.problem("GB4ANTTJ4NN7G6KWGGO3TTCCLYOH45J6PMS2DUDN2TDLSBOO66PU7JEJ", format: .stellar) != nil, "rejects Stellar address with one wrong character")
// Solana has no address checksum: only the length (32-byte key) can be checked.
check(AddressCheck.problem("FRYG9ezST2YBkYfP815kVTag58WrXEGnzvoWC", format: .solana) != nil, "rejects Solana address that is too short")
check(AddressCheck.problem("FRYG9ezST2YBkYfP815kVTag58WrXEGnzvoWCpQKxJW0", format: .solana) != nil, "rejects Solana address with a non-Base58 character")
check(NetworkInfo.lookup(Wallet(id: "x", asset: "USDC", network: "Polygon", address: "", qr: "", sha256: "")) == nil,
      "unknown network is not offered")

print("Wallets in \(root.path)")
let file: WalletFile
do { file = try WalletVerifier.loadFile(root) } catch {
    print("  FAIL  cannot read wallets.json: \(error)"); exit(1)
}
check(Set(file.wallets.map(\.id)) == Set(approved.keys), "wallet ids match the approved list")
check(file.wallets.contains { $0.id == file.default }, "default wallet exists")
for w in file.wallets {
    check(approved[w.id] == w.address, "\(w.id): address is the approved one")
    var unpaused = w; unpaused.disabled = nil
    let status = WalletVerifier.verify(unpaused, root: root)
    if case .disabled(let why) = status { check(false, "\(w.id): \(why)") }
    else { check(true, "\(w.id): \(w.asset) on \(w.network) — format, fingerprint and QR read-back") }
    if let why = w.disabled { print("  PAUSE \(w.id): paused by the owner — \(why)") }
}

// A tampered picture must be rejected.
if let w = file.wallets.first,
   let raw = try? Data(contentsOf: root.appendingPathComponent(w.qr)) {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("plwallets-\(getpid())")
    try? FileManager.default.createDirectory(at: tmp.appendingPathComponent("qr"), withIntermediateDirectories: true)
    var bad = raw; bad[bad.count / 2] ^= 0xff
    try? bad.write(to: tmp.appendingPathComponent(w.qr))
    check(!WalletVerifier.verify(w, root: tmp).isVerified, "tampered QR picture is rejected")
    try? FileManager.default.removeItem(at: tmp)
}

print(failures == 0 ? "All wallet checks passed." : "\(failures) check(s) failed.")
exit(failures == 0 ? 0 : 1)
