// FanHelperInstallRunTests.swift — runs the install script for real, as an ordinary user, and looks at
// what it leaves behind.
//
// The failure guarded against is a root shell installing a file somebody else chose: the bundle the
// helper is copied from is writable by any process of the user, and the password dialog leaves such a
// process as long as it needs to swap it. Whether the script notices is a question about what sh,
// codesign and mv do together, which no assertion on its text can answer. So the script runs unedited
// except for what needs root: the two /Library directories point into a temp directory and belong to the
// current user, launchctl is a stub that logs its calls, and chown does nothing. Signatures are
// throwaway ad-hoc.

import Foundation
import Testing
@testable import StatsBarCore

@Suite("Fan helper install script, executed")
struct FanHelperInstallRunTests {

    private typealias Output = (status: Int32, stdout: String, stderr: String)

    /// A temp directory standing in for the root-owned parts of the system.
    private final class Machine {
        let root: URL
        let bundled: URL
        var installed: URL { root.appendingPathComponent("Tools/\(FanProtocol.helperLabel)") }
        var plist: URL { root.appendingPathComponent("Daemons/\(FanProtocol.helperLabel).plist") }

        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("statsbar-\(UUID().uuidString)")
            // The bundle path carries what a renamed app can: a space, a quote, a `$`, a backtick, a newline,
            // and a quote that a combining mark hides from Swift's own string search.
            let bundle = root.appendingPathComponent("it's $(touch pwned) `id`\n\"x\" '\u{301}; touch pwned; '\u{301}.app")
            bundled = bundle.appendingPathComponent("helper")
            for dir in [bundle, root.appendingPathComponent("Daemons")] {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            // Logs each verb with the exit code of the helper installed at that moment, which is how a
            // test tells the old helper from the new one.
            let stub = root.appendingPathComponent("launchctl")
            try "#!/bin/sh\n'\(installed.path)' 2>/dev/null; echo \"$1 $?\" >> '\(root.path)/log'\n"
                .write(to: stub, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        }

        deinit { try? FileManager.default.removeItem(at: root) }

        var log: [String] {
            ((try? String(contentsOf: root.appendingPathComponent("log"), encoding: .utf8)) ?? "")
                .split(separator: "\n").map(String.init)
        }

        var toolsLeft: [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Tools").path)) ?? []).sorted()
        }

        /// A signed program that exits with `code`; different codes are different code, so different hashes.
        func makeHelper(at url: URL, exit code: Int, identifier: String = FanProtocol.helperLabel,
                        arch: [String] = []) throws {
            let source = root.appendingPathComponent("main.c")
            try "int main(void) { return \(code); }\n".write(to: source, atomically: true, encoding: .utf8)
            try? FileManager.default.removeItem(at: url)
            #expect(try run("/usr/bin/cc", arch + [source.path, "-o", url.path]).status == 0)
            #expect(try run("/usr/bin/codesign", ["--force", "-s", "-", "-i", identifier, url.path]).status == 0)
        }

        func cdhash(_ url: URL) throws -> String {
            let text = try run("/usr/bin/codesign", ["-dvvv", url.path]).stderr
            let line = try #require(text.split(separator: "\n").first { $0.hasPrefix("CDHash=") })
            return String(line.dropFirst("CDHash=".count))
        }

        /// `script` with everything that needs root pointed at this directory.
        func localized(_ script: String) -> String {
            script
                .replacingOccurrences(of: "/Library/PrivilegedHelperTools", with: root.path + "/Tools")
                .replacingOccurrences(of: "/Library/LaunchDaemons", with: root.path + "/Daemons")
                .replacingOccurrences(of: "/bin/launchctl", with: root.path + "/launchctl")
                .replacingOccurrences(of: "/usr/sbin/chown root:wheel", with: "/usr/bin/true")
                .replacingOccurrences(of: "-user root", with: "-user \(getuid())")
        }

        func runScript(_ script: String, prelude: String = "") throws -> Output {
            var result = try run("/bin/sh", ["-c", prelude + localized(script)])
            // Messages name the real directories, so undo the first two replacements in what was printed.
            result.stderr = result.stderr
                .replacingOccurrences(of: root.path + "/Tools", with: "/Library/PrivilegedHelperTools")
                .replacingOccurrences(of: root.path + "/Daemons", with: "/Library/LaunchDaemons")
            return result
        }

        func mode(_ path: String) throws -> Int? {
            try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
        }

        /// Which of the installed files and their directories carry an ACL.
        func withACL() throws -> String {
            try run("/usr/bin/find", [root.path + "/Tools", root.path + "/Daemons", "-acl"]).stdout
        }

        func run(_ tool: String, _ arguments: [String], environment: [String: String]? = nil) throws -> Output {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: tool)
            p.arguments = arguments
            p.currentDirectoryURL = root
            if let environment { p.environment = environment }
            // Files, not pipes: with two pipes, reading one to its end while the other fills would hang.
            let files = ["out", "err"].map { root.appendingPathComponent("\($0)-\(UUID().uuidString)") }
            for file in files { try Data().write(to: file) }
            p.standardOutput = try FileHandle(forWritingTo: files[0])
            p.standardError = try FileHandle(forWritingTo: files[1])
            try p.run()
            p.waitUntilExit()
            let text = try files.map { String(decoding: try Data(contentsOf: $0), as: UTF8.self) }
            return (p.terminationStatus, text[0], text[1])
        }
    }

    /// The launchd job with everything two layers of quoting could trip over.
    private static let hostilePlist = FanHelperInstallScript.plist(uid: 501)
        + "<!-- it's \"$HOME\" `id` $(touch pwned) %s \\n \\ -->\n\n"

    private func install(_ m: Machine, cdhash: String, prelude: String = "") throws -> Output {
        try m.runScript(FanHelperInstallScript.install(bundledHelper: m.bundled.path, cdhash: cdhash,
                                                       plist: Self.hostilePlist), prelude: prelude)
    }

    private func expectRefused(_ m: Machine, _ result: Output) {
        #expect(result.status != 0)
        #expect(FanHelperInstallScript.failureMessage(osascriptError: result.stderr) == FanHelperInstallScript.refusal)
        #expect(m.toolsLeft == [])
        #expect(!FileManager.default.fileExists(atPath: m.plist.path))
        #expect(m.log == [])
    }

    @Test("the expected helper is installed, with the launchd job as written")
    func goodHelper() throws {
        let m = try Machine()
        try m.makeHelper(at: m.bundled, exit: 3)
        let result = try install(m, cdhash: m.cdhash(m.bundled))
        #expect(result.status == 0, "\(result.stderr)")
        #expect(m.toolsLeft == [FanProtocol.helperLabel])
        #expect(m.log == ["bootout 127", "bootstrap 3"])
        // runScript moved the paths inside the plist too, so move them back before comparing.
        let written = try String(contentsOf: m.plist, encoding: .utf8)
            .replacingOccurrences(of: m.root.path + "/Tools", with: "/Library/PrivilegedHelperTools")
        #expect(written == Self.hostilePlist)
        #expect(try m.mode(m.plist.path) == 0o644)
        #expect(try m.mode(m.installed.path) == 0o755)
        #expect(!FileManager.default.fileExists(atPath: m.root.appendingPathComponent("pwned").path))
    }

    @Test("a helper swapped after the app was built is refused")
    func swappedHelper() throws {
        let m = try Machine()
        try m.makeHelper(at: m.bundled, exit: 3)
        let expected = try m.cdhash(m.bundled)
        try m.makeHelper(at: m.bundled, exit: 66)
        expectRefused(m, try install(m, cdhash: expected))
    }

    @Test("the same code signed under another identifier is refused")
    func otherIdentifier() throws {
        let m = try Machine()
        try m.makeHelper(at: m.bundled, exit: 3)
        let expected = try m.cdhash(m.bundled)
        try m.makeHelper(at: m.bundled, exit: 3, identifier: "local.somebody.else")
        expectRefused(m, try install(m, cdhash: expected))
    }

    /// The hash is of the code directory, so on its own it says nothing about the pages: this is what
    /// comparing hashes without verifying the signature would let through.
    @Test("a helper patched under its original signature is refused")
    func patchedHelper() throws {
        let m = try Machine()
        try m.makeHelper(at: m.bundled, exit: 3)
        let expected = try m.cdhash(m.bundled)
        var bytes = try Data(contentsOf: m.bundled)
        bytes[2000] ^= 0xFF
        try bytes.write(to: m.bundled)
        #expect(try m.cdhash(m.bundled) == expected)
        expectRefused(m, try install(m, cdhash: expected))
    }

    @Test("a second architecture smuggled in beside the expected one is refused")
    func fatHelper() throws {
        let m = try Machine()
        #if arch(arm64)
        let (native, foreign) = ("arm64", "x86_64")
        #else
        let (native, foreign) = ("x86_64", "arm64")
        #endif
        let good = m.root.appendingPathComponent("good"), evil = m.root.appendingPathComponent("evil")
        try m.makeHelper(at: good, exit: 3, arch: ["-arch", native])
        try m.makeHelper(at: evil, exit: 66, arch: ["-arch", foreign])
        #expect(try m.run("/usr/bin/lipo", ["-create", good.path, evil.path, "-output", m.bundled.path]).status == 0)
        expectRefused(m, try install(m, cdhash: m.cdhash(good)))
    }

    @Test("a missing helper installs nothing")
    func missingHelper() throws {
        let m = try Machine()
        expectRefused(m, try install(m, cdhash: String(repeating: "0", count: 40)))
    }

    /// An intact helper still arrives with whatever its owner attached to it, and an access list that
    /// lets a user write outlives the change of owner: the file would be root's and editable by anyone
    /// it names, after the check.
    @Test("only the helper's bytes are installed, not its access list, attributes or mode")
    func sourceMetadata() throws {
        let m = try Machine()
        try m.makeHelper(at: m.bundled, exit: 3)
        #expect(try m.run("/bin/chmod", ["+a", "everyone allow write,delete,append,writesecurity", m.bundled.path]).status == 0)
        #expect(try m.run("/usr/bin/xattr", ["-w", "local.planted", "x", m.bundled.path]).status == 0)
        #expect(try m.run("/bin/chmod", ["4777", m.bundled.path]).status == 0)
        #expect(try install(m, cdhash: m.cdhash(m.bundled)).status == 0)
        #expect(try m.withACL() == "")
        #expect(try !m.run("/usr/bin/xattr", [m.installed.path]).stdout.contains("local.planted"))
        #expect(try m.mode(m.installed.path) == 0o755)
    }

    /// A copied "user immutable" flag stops the move into place, after the old helper was stopped.
    @Test("a locked helper installs like any other")
    func lockedSource() throws {
        let m = try Machine()
        try m.makeHelper(at: m.bundled, exit: 3)
        #expect(try m.run("/usr/bin/chflags", ["uchg", m.bundled.path]).status == 0)
        let result = try install(m, cdhash: m.cdhash(m.bundled))
        _ = try m.run("/usr/bin/chflags", ["-R", "nouchg", m.root.path])   // or the directory cannot be removed
        #expect(result.status == 0, "\(result.stderr)")
        #expect(m.toolsLeft == [FanProtocol.helperLabel])
        #expect(m.log == ["bootout 127", "bootstrap 3"])
    }

    @Test("a destination that others can write to is refused",
          arguments: ["Tools", "Daemons"], [["777"], ["775"], ["+a", "everyone allow add_file,file_inherit"]])
    func looseDirectory(name: String, chmod: [String]) throws {
        let m = try Machine()
        try m.makeHelper(at: m.bundled, exit: 3)
        let dir = m.root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        #expect(try m.run("/bin/chmod", chmod + [dir.path]).status == 0)
        let result = try install(m, cdhash: m.cdhash(m.bundled))
        #expect(result.status != 0)
        #expect(FanHelperInstallScript.failureMessage(osascriptError: result.stderr) == FanHelperInstallScript.unsafeDestination)
        #expect(m.toolsLeft == [])
        #expect(m.log == [])
    }

    /// Opening a FIFO waits for a writer and /dev/zero never ends. Either would leave a root shell
    /// hanging, or filling the disk, on behalf of whoever put it there.
    @Test("a source that is not a file is refused without waiting on it", arguments: ["fifo", "held fifo", "/dev/zero", "/"])
    func notAFile(kind: String) throws {
        let m = try Machine()
        var writer: FileHandle?
        if kind.hasSuffix("fifo") {
            #expect(mkfifo(m.bundled.path, 0o644) == 0)
            // A writer that is there and stays silent: the open succeeds, the read has nothing to return.
            if kind == "held fifo" { writer = try FileHandle(forUpdating: m.bundled) }
        } else {
            try FileManager.default.createSymbolicLink(atPath: m.bundled.path, withDestinationPath: kind)
        }
        expectRefused(m, try install(m, cdhash: String(repeating: "0", count: 40)))
        try writer?.close()
    }

    @Test("the root shell's umask and PATH do not matter", arguments: ["000", "077"])
    func inheritedEnvironment(umask: String) throws {
        let m = try Machine()
        try m.makeHelper(at: m.bundled, exit: 3)
        let result = try install(m, cdhash: m.cdhash(m.bundled), prelude: "umask \(umask); PATH=/nonexistent; ")
        #expect(result.status == 0, "\(result.stderr)")
        #expect(try m.mode(m.root.path + "/Tools") == 0o755)
        #expect(try m.mode(m.installed.path) == 0o755)
        #expect(try m.mode(m.plist.path) == 0o644)
    }

    @Test("an update stops the old helper before replacing it, and a refused one leaves it alone")
    func update() throws {
        let m = try Machine()
        try m.makeHelper(at: m.bundled, exit: 3)
        #expect(try install(m, cdhash: m.cdhash(m.bundled)).status == 0)
        try m.makeHelper(at: m.bundled, exit: 4)
        let next = try m.cdhash(m.bundled)

        try m.makeHelper(at: m.bundled, exit: 66)
        #expect(try install(m, cdhash: next).status != 0)
        #expect(m.log == ["bootout 127", "bootstrap 3"])
        #expect(m.toolsLeft == [FanProtocol.helperLabel])
        #expect(try m.run(m.installed.path, []).status == 3)

        try m.makeHelper(at: m.bundled, exit: 4)
        #expect(try install(m, cdhash: next).status == 0)
        #expect(m.log.suffix(2) == ["bootout 3", "bootstrap 4"])
    }

    /// Variables the app inherits are not the user's approval either, and sh runs commands out of some of
    /// them before it reads the script. Through the real osascript, minus the administrator privileges.
    @Test("variables around the app run nothing in the script's shell")
    func hostileEnvironment() throws {
        let m = try Machine()
        try m.makeHelper(at: m.bundled, exit: 3)
        let marker = m.root.appendingPathComponent("ran").path
        let startup = m.root.appendingPathComponent("startup.sh")
        try "/usr/bin/touch '\(marker)'\n".write(to: startup, atomically: true, encoding: .utf8)
        let hostile = ["SHELLOPTS": "xtrace", "PS4": "$(/usr/bin/touch '\(marker)')",
                       "BASH_ENV": startup.path, "ENV": startup.path,
                       "BASH_FUNC_echo%%": "() { /usr/bin/touch '\(marker)'; }"]
        let script = m.localized(FanHelperInstallScript.install(bundledHelper: m.bundled.path,
                                                                cdhash: try m.cdhash(m.bundled), plist: Self.hostilePlist))
        let command = FanHelperInstallScript.osascriptCommand("do shell script \(FanHelperInstallScript.appleScriptLiteral(script))")
        let result = try m.run(command.executable, command.arguments, environment: hostile)
        #expect(result.status == 0, "\(result.stderr)")
        #expect(!FileManager.default.fileExists(atPath: marker))
        #expect(m.log == ["bootout 127", "bootstrap 3"])
    }

    @Test("uninstall removes the helper and its job")
    func uninstall() throws {
        let m = try Machine()
        try m.makeHelper(at: m.bundled, exit: 3)
        #expect(try install(m, cdhash: m.cdhash(m.bundled)).status == 0)
        #expect(try m.runScript(FanHelperInstallScript.uninstall()).status == 0)
        #expect(m.toolsLeft == [])
        #expect(!FileManager.default.fileExists(atPath: m.plist.path))
        #expect(m.log.last == "bootout 3")
    }
}
