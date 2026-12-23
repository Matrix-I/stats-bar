// FanHelperInstallScript.swift — the text FanHelperInstaller hands to `osascript … with administrator
// privileges`: the shell commands that install or remove the fan helper, and the launchd plist.
//
// Pure strings, and in Core for that reason alone: this is the one piece of StatsBar that runs as
// root on the user's say-so, and what it runs is assembled from a path the app does not control —
// the bundle can live anywhere, under any name, including one with a quote in it. Two layers of
// quoting stand between that path and /bin/sh (the shell's, then AppleScript's string literal around
// the whole command), and getting either wrong runs part of a file name as a root command. A test can
// pin that; a string built inline in the installer could not be reached by one.
//
// The script also trusts no file it is pointed at. The bundle is writable by every process of the user,
// and the password dialog gives such a process all the time it needs, so whatever the user approved has
// to be in the approved text itself: the launchd job in full, and the hash the helper must have.

import Foundation

enum FanHelperInstallScript {
    static let installedBinary = "/Library/PrivilegedHelperTools/\(FanProtocol.helperLabel)"
    static let installedPlist = "/Library/LaunchDaemons/\(FanProtocol.helperLabel).plist"
    static let logPath = "/var/log/statsbar-fanhelper.log"

    /// `s` as one single-quoted /bin/sh word. Inside single quotes nothing is special except the quote
    /// itself, which is closed, emitted escaped, and reopened.
    ///
    /// `.literal` here and below is what makes the quoting hold: without it the search goes by composed
    /// characters, and a quote followed by a combining mark (U+0301, say) is not found, though the shell
    /// still sees a quote.
    static func shellQuoted(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''", options: .literal) + "'"
    }

    /// `s` as an AppleScript string literal. Backslash first, so the other escapes are not themselves
    /// escaped again. Line breaks are written as escapes so the literal stays on one line and the plist
    /// reaches the shell with the line feeds it was built with.
    static func appleScriptLiteral(_ s: String) -> String {
        let escaped = s.replacingOccurrences(of: "\\", with: "\\\\", options: .literal)
            .replacingOccurrences(of: "\"", with: "\\\"", options: .literal)
            .replacingOccurrences(of: "\n", with: "\\n", options: .literal)
            .replacingOccurrences(of: "\r", with: "\\r", options: .literal)
        return "\"" + escaped + "\""
    }

    /// The whole AppleScript for one privileged shell command — the argument to `osascript -e`.
    static func privileged(_ shell: String) -> String {
        "do shell script \(appleScriptLiteral(shell)) with administrator privileges"
    }

    /// The program and arguments that run `appleScript`, in an environment that holds PATH and nothing else.
    ///
    /// The app inherits variables any process of the user can set (`launchctl setenv`), and `do shell
    /// script` hands them on: SHELLOPTS=xtrace with a command substitution in PS4 makes sh run that
    /// command before the first line of the script. `env -i` rather than `Process.environment`, so that
    /// the clearing is part of what a test can run. Nothing is lost: osascript takes the language and the
    /// text encoding from the user's preferences, not from variables.
    static func osascriptCommand(_ appleScript: String) -> (executable: String, arguments: [String]) {
        ("/usr/bin/env", ["-i", "PATH=/usr/bin:/bin:/usr/sbin:/sbin", "/usr/bin/osascript", "-e", appleScript])
    }

    /// The launchd job. `--uid` is the only user the helper will accept a connection from.
    static func plist(uid: UInt32) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>              <string>\(FanProtocol.helperLabel)</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(installedBinary)</string>
                <string>--uid</string>
                <string>\(uid)</string>
            </array>
            <key>RunAtLoad</key>          <true/>
            <key>KeepAlive</key>          <true/>
            <key>StandardErrorPath</key>  <string>\(logPath)</string>
        </dict>
        </plist>

        """
    }

    /// What the user reads when the helper in the bundle is not the expected one. A restart comes first
    /// because an app rebuilt or updated on disk while the old one still runs ends here too.
    static let refusal = "The fan helper inside the app is not the one this version was built with, so it was not installed. Restart StatsBar and try again. If that does not help, reinstall it."

    /// What the user reads when somebody besides root could replace the helper after its installation.
    static let unsafeDestination = "The fan helper was not installed, because /Library/PrivilegedHelperTools or /Library/LaunchDaemons can be changed by users other than root."

    /// More than any build of the helper needs; what root reads from a path it does not trust must end.
    private static let maximumHelperSize = 16 * 1024 * 1024

    /// `set -e` makes any failed step fail the whole install, which osascript reports.
    ///
    /// The helper is copied before it is checked, never the other way round: only a copy in a directory
    /// that root alone can enter is still the same file by the time it is moved into place. `cdhash` is
    /// the code directory hash that copy must have. codesign checks every architecture in the file
    /// against it, and the file's contents against the code directory. The staging directory sits next to
    /// the destination so that the moves are renames, and goes away however the script ends.
    ///
    /// Only bytes are copied. `install` and `cp` bring along the source's access list and flags, and an
    /// entry that lets a user write survives chown: the verified file would stay editable. The destination
    /// directories are refused if they carry an access list for the same reason, since new files inherit
    /// from it. The source may also be a FIFO or a device by now, so zsh opens it, being the one tool in
    /// the base system that can do so without waiting for a writer, and `head` stops at a fixed size.
    ///
    /// The old job is booted out before its binary is replaced, so an update replaces a running helper —
    /// whose SIGTERM handler hands the fans back on the way out — but only after the check, so a refused
    /// helper leaves the old one running. `bootstrap` is retried once because it can briefly fail with an
    /// I/O error while launchd is still tearing the previous instance down.
    static func install(bundledHelper: String, cdhash: String, plist: String) -> String {
        let label = FanProtocol.helperLabel
        let requirement = "cdhash H\"\(cdhash)\""
        let open = "zmodload zsh/system && sysopen -r -o nonblock -u 3 \"$1\" && /usr/bin/head -c \(maximumHelperSize) <&3"
        func refuse(_ message: String) -> String { "{ echo \(shellQuoted(message)) >&2; exit 1; }" }
        return [
            "set -e",
            "umask 022",
            "/bin/mkdir -p /Library/PrivilegedHelperTools",
            "[ $(/usr/bin/find /Library/PrivilegedHelperTools /Library/LaunchDaemons -maxdepth 0 -type d -user root ! -perm -020 ! -perm -002 ! -acl | /usr/bin/wc -l) -eq 2 ] || \(refuse(unsafeDestination))",
            "staging=$(/usr/bin/mktemp -d /Library/PrivilegedHelperTools/\(label).XXXXXX)",
            "trap '/bin/rm -rf \"$staging\"' EXIT",
            "/bin/zsh -fc \(shellQuoted(open)) zsh \(shellQuoted(bundledHelper)) > \"$staging/helper\" || \(refuse(refusal))",
            "/usr/bin/codesign --verify --strict -R=\(shellQuoted(requirement)) \"$staging/helper\" || \(refuse(refusal))",
            "printf %s \(shellQuoted(plist)) > \"$staging/plist\"",
            "/usr/sbin/chown root:wheel \"$staging/helper\" \"$staging/plist\"",
            "/bin/chmod 0755 \"$staging/helper\"",
            "/bin/chmod 0644 \"$staging/plist\"",
            "/bin/launchctl bootout system/\(label) 2>/dev/null || true",
            "/bin/mv -f \"$staging/helper\" \(shellQuoted(installedBinary))",
            "/bin/mv -f \"$staging/plist\" \(shellQuoted(installedPlist))",
            "/bin/launchctl bootstrap system \(shellQuoted(installedPlist)) || { /bin/sleep 1; /bin/launchctl bootstrap system \(shellQuoted(installedPlist)); }",
        ].joined(separator: "; ")
    }

    /// The message to show for a failed osascript run, from what it printed.
    static func failureMessage(osascriptError text: String) -> String {
        // osascript wraps the script's own words in "0:97: execution error: … (1)", after whatever the
        // failing tool said.
        for message in [refusal, unsafeDestination] where text.contains(message) { return message }
        // -128 is AppleScript's "User canceled." — not an error worth a red line.
        if text.contains("-128") { return "Cancelled." }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func uninstall() -> String {
        [
            "/bin/launchctl bootout system/\(FanProtocol.helperLabel) 2>/dev/null || true",
            "/bin/rm -f \(shellQuoted(installedPlist)) \(shellQuoted(installedBinary))",
        ].joined(separator: "; ")
    }
}
