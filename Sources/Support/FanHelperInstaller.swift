// FanHelperInstaller.swift — puts the root fan helper in place, and takes it away again, with one
// administrator prompt each.
//
// Why osascript rather than SMAppService or SMJobBless: both require the app to be signed by a
// Developer ID, and StatsBar is signed with the self-signed "StatsBar Local" identity (see CLAUDE.md
// on why that identity must not change). `do shell script … with administrator privileges` asks for
// the password in the system's own dialog and needs nothing from the signature. The commands it runs
// are built in Core (FanHelperInstallScript), where the quoting is tested.
//
// What the helper is checked against. The bundle on disk belongs to the user, so nothing read from it
// at install time can vouch for the helper in it, and an ad-hoc build has no certificate to ask for
// either. What another process cannot edit is this process: build_app.sh signs the helper first and
// links its code directory hash into the app's own __TEXT segment, which the kernel checks against the
// app's signature as it pages it in. That pins one exact helper, the same way for a "StatsBar Local"
// release and an ad-hoc build, where a certificate would also have accepted every older signed helper.
//
// What this does not cover: an app that was itself replaced or tampered with before it started, code
// injected into it, or a fake password dialog. Such a process asks for the password on its own terms.

import Foundation
import MachO
import Security

enum FanHelperInstaller {
    /// The helper build_app.sh embeds next to the app's other resources; nil in a build without it.
    static var bundledHelper: URL? {
        Bundle.main.url(forResource: FanProtocol.helperLabel, withExtension: nil)
    }

    static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: FanHelperInstallScript.installedBinary)
    }

    /// The code directory hash of the helper this app was built with, in hex; nil when the app was not
    /// linked by build_app.sh.
    private static let expectedCDHash: String? = {
        let header = #dsohandle.assumingMemoryBound(to: mach_header_64.self)
        var size: UInt = 0
        guard let bytes = getsectiondata(header, "__TEXT", "__fanhelper", &size), size > 0 else { return nil }
        return String(decoding: UnsafeBufferPointer(start: bytes, count: Int(size)), as: UTF8.self)
    }()

    /// True when the installed helper is the same code as the one this app was built with. Compared by code
    /// directory hash rather than by a version number, because the helper's behaviour can change
    /// without its protocol changing — and after a Sparkle update the old helper is still the one
    /// running as root.
    ///
    /// Not by bytes either: the signature embeds its signing time, so two signings of identical code
    /// differ, and a byte comparison asked for an update after every rebuild. The cdhash covers the
    /// code and nothing else. The installed copy is 0755, so reading it needs no privilege.
    static var installedMatchesBundle: Bool {
        guard let expected = expectedCDHash,
              let installed = cdhash(URL(fileURLWithPath: FanHelperInstallScript.installedBinary)) else { return false }
        return installed.map { String(format: "%02x", $0) }.joined() == expected
    }

    private static func cdhash(_ url: URL) -> Data? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, [], &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return nil }
        return dict[kSecCodeInfoUnique as String] as? Data
    }

    /// Installs (or replaces) the helper. Calls back on the main queue with nil on success, or a
    /// message to show — including when the user cancels the password dialog.
    static func install(completion: @escaping (String?) -> Void) {
        guard let bundled = bundledHelper, let expected = expectedCDHash else {
            return completion("This build does not include the fan helper.")
        }
        runPrivileged(FanHelperInstallScript.install(bundledHelper: bundled.path, cdhash: expected,
                                                     plist: FanHelperInstallScript.plist(uid: getuid())),
                      completion: completion)
    }

    static func uninstall(completion: @escaping (String?) -> Void) {
        runPrivileged(FanHelperInstallScript.uninstall(), completion: completion)
    }

    /// osascript in a subprocess, off the main thread: the password dialog can sit open for as long as
    /// the user likes, and the popover must stay responsive meanwhile.
    private static func runPrivileged(_ shell: String, completion: @escaping (String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            let command = FanHelperInstallScript.osascriptCommand(FanHelperInstallScript.privileged(shell))
            p.executableURL = URL(fileURLWithPath: command.executable)
            p.arguments = command.arguments
            let err = Pipe()
            p.standardError = err
            p.standardOutput = FileHandle.nullDevice
            var message: String?
            do {
                try p.run()
                p.waitUntilExit()
                if p.terminationStatus != 0 {
                    let text = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                    // The message shown is for the user; codesign's own reason is only here.
                    NSLog("%@", "StatsBar: fan helper script failed: \(text)")
                    message = FanHelperInstallScript.failureMessage(osascriptError: text)
                }
            } catch {
                message = error.localizedDescription
            }
            DispatchQueue.main.async { completion(message) }
        }
    }
}
