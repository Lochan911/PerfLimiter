// Resources/install-helper.sh, read as text. The script is never run here: it installs into /Library.
import Testing
import Foundation
import Darwin

@Suite struct InstallScript {
    /// The script's commands, without comments and indentation.
    private func commands() throws -> [String] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/install-helper.sh")
        return try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    /// launchd refuses a marked file, so every file copied out of the app loses the mark before it is loaded.
    @Test func everyInstalledFileLosesTheQuarantineMarkBeforeLaunchdLoadsIt() throws {
        let code = try commands()
        let load = try #require(code.firstIndex { $0.hasPrefix("launchctl bootstrap") })
        let copies = code.indices.filter { code[$0].hasPrefix("install ") && !code[$0].hasPrefix("install -d") }
        #expect(copies.count == 3)                                       // helper, launchd plist, plctl
        for i in copies {
            let installed = String(code[i].split(separator: " ").last!)
            #expect(code[i..<load].contains("unquarantine \(installed)"), "\(installed) keeps the mark")
        }
    }

    /// The script's own removal, run by itself on a scratch file.
    @Test func theRemovalTakesTheMarkOffAndAcceptsAFileWithoutOne() throws {
        let definition = try #require(try commands().first { $0.hasPrefix("unquarantine()") })
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("pl-mark-\(UUID().uuidString)")
        try Data("x".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let mark = "com.apple.quarantine", value = "0083;00000000;Safari;"
        #expect(setxattr(file.path, mark, value, value.utf8.count, 0, 0) == 0)
        #expect(getxattr(file.path, mark, nil, 0, 0, 0) > 0)
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/bash")
        shell.arguments = ["-euc", definition + "\nunquarantine \"$1\"\nunquarantine \"$1\"", "test", file.path]
        try shell.run()
        shell.waitUntilExit()
        #expect(shell.terminationStatus == 0)
        #expect(getxattr(file.path, mark, nil, 0, 0, 0) == -1)
    }
}
