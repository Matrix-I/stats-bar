// FanHelperInstallScriptTests.swift — the quoting between a bundle path and a root shell.
//
// The failure guarded against is a file name executing as a command: the app can be renamed or moved
// anywhere, and the install script runs as root. Each test below feeds a path that would break out of
// a naively quoted script and checks it comes back as inert text. The decoding helpers are the
// inverse of what /bin/sh and AppleScript do with the result, so the round trip is the real claim.

import Foundation
import Testing
@testable import StatsBarCore

@Suite("Fan helper install script")
struct FanHelperInstallScriptTests {

    /// What /bin/sh makes of a word built only from single-quoted runs and \' escapes — the only shape
    /// shellQuoted emits.
    ///
    /// By scalar, like the shell: to Swift a quote followed by a combining mark is one Character that is
    /// not a quote, and a decoder that shared that view would agree with an encoder that missed it.
    private func shellUnquote(_ text: String) -> String? {
        let word = text.unicodeScalars
        var out = String.UnicodeScalarView()
        var i = word.startIndex
        while i < word.endIndex {
            if word[i] == "'" {
                guard let close = word[word.index(after: i)...].firstIndex(of: "'") else { return nil }
                out += word[word.index(after: i)..<close]
                i = word.index(after: close)
            } else if word[i] == "\\", word.index(after: i) < word.endIndex {
                out.append(word[word.index(after: i)])
                i = word.index(i, offsetBy: 2)
            } else {
                return nil   // an unquoted character: the shell would interpret it
            }
        }
        return String(out)
    }

    private func appleScriptUnquote(_ literal: String) -> String? {
        let scalars = literal.unicodeScalars
        guard scalars.count >= 2, scalars.first == "\"", scalars.last == "\"" else { return nil }
        var out = String.UnicodeScalarView()
        var escaped = false
        for c in scalars.dropFirst().dropLast() {
            if escaped { out.append(c == "n" ? "\n" : c == "r" ? "\r" : c); escaped = false }
            else if c == "\\" { escaped = true }
            else if c == "\"" { return nil }   // an unescaped quote would end the literal early
            else { out.append(c) }
        }
        return escaped ? nil : String(out)
    }

    static let hostilePaths = [
        "/Applications/StatsBar.app/Contents/Resources/local.statsbar.fanhelper",
        "/Users/me/Apps/Stats Bar (copy).app/x",
        "/tmp/it's here/x",
        "/tmp/'; rm -rf ~; '/x",
        "/tmp/$(touch pwned)/`id`/x",
        "/tmp/a\"b\\c/x",
        "/tmp/line\nbreak\r\n\\n/x",
    ] + combiningPaths

    /// Every character the two layers escape, followed by a mark that Swift folds into it. These also run
    /// through a real shell below, so what they would execute is harmless.
    static let combiningPaths = ["\u{301}", "\u{338}", "\u{20DD}", "\u{FE0F}"].flatMap { mark in
        ["'", "\"", "\\", "\n", "\r"].map { "/tmp/\($0)\(mark); echo $(echo ran) `echo ran`; \($0)\(mark)/x" }
    }

    @Test("shell quoting round-trips any path", arguments: hostilePaths)
    func shellRoundTrip(path: String) {
        #expect(shellUnquote(FanHelperInstallScript.shellQuoted(path)).map { Array($0.utf8) } == Array(path.utf8))
    }

    /// The decoders above are a model; this asks the two real parsers, as the current user.
    @Test("osascript and sh hand back the path byte for byte", arguments: combiningPaths)
    func realParsers(path: String) throws {
        let shell = "printf %s \(FanHelperInstallScript.shellQuoted(path)) | /usr/bin/od -An -v -tx1"
        let p = Process()
        let command = FanHelperInstallScript.osascriptCommand("do shell script \(FanHelperInstallScript.appleScriptLiteral(shell))")
        p.executableURL = URL(fileURLWithPath: command.executable)
        p.arguments = command.arguments
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        try p.run()
        let hex = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        #expect(hex.split(whereSeparator: \.isWhitespace).compactMap { UInt8($0, radix: 16) } == Array(path.utf8))
    }

    @Test("AppleScript quoting round-trips any command", arguments: hostilePaths)
    func appleScriptRoundTrip(path: String) {
        let command = FanHelperInstallScript.install(bundledHelper: path, cdhash: "00", plist: path)
        let literal = FanHelperInstallScript.appleScriptLiteral(command)
        #expect(appleScriptUnquote(literal).map { Array($0.utf8) } == Array(command.utf8))
        #expect(!literal.utf8.contains(UInt8(ascii: "\n")) && !literal.utf8.contains(UInt8(ascii: "\r")))
    }

    @Test("the install script names the bundled helper as one quoted word")
    func installQuotesSource() {
        let path = "/tmp/'; rm -rf ~; '/x"
        let script = FanHelperInstallScript.install(bundledHelper: path, cdhash: "00", plist: "")
        #expect(script.contains(FanHelperInstallScript.shellQuoted(path)))
        #expect(script.hasPrefix("set -e; "))
    }

    @Test("the plist runs the installed binary for the given user only")
    func plistArguments() {
        let plist = FanHelperInstallScript.plist(uid: 501)
        #expect(plist.contains("<string>\(FanHelperInstallScript.installedBinary)</string>"))
        #expect(plist.contains("<string>--uid</string>"))
        #expect(plist.contains("<string>501</string>"))
    }

    @Test("a failed install is reported in words the user can act on")
    func failureMessages() {
        let refusal = FanHelperInstallScript.refusal
        #expect(FanHelperInstallScript.failureMessage(osascriptError: "0:97: execution error: \(refusal) (1)\n") == refusal)
        #expect(FanHelperInstallScript.failureMessage(
            osascriptError: "0:97: execution error: /x/helper: code failed to satisfy (-128)\r\(refusal) (1)\n") == refusal)
        #expect(FanHelperInstallScript.failureMessage(osascriptError: "0:97: execution error: User canceled. (-128)\n") == "Cancelled.")
        #expect(FanHelperInstallScript.failureMessage(osascriptError: "0:97: execution error: disk full (1)\n")
                == "0:97: execution error: disk full (1)")
    }
}
