// FanController.swift — the app's side of fan control: the connection to the root helper, and the mode
// the popover's Auto · Max · Manual control shows.
//
// The helper, not this class, is what keeps the fans safe. It hands them back to the SMC on its own
// when this connection closes, when pings stop, and when the Mac sleeps (see Helper/main.swift). This
// class only has to keep its picture of the mode honest: every failure — a command refused, the helper
// gone, a ping answered with "back under automatic control" — snaps the control to Auto, because Auto
// is what the fans are actually doing by then. The one exception is a fan the SMC refuses to take back:
// the helper answers `auto` with an error and keeps trying, and the reason stays under the control
// until a ping says that it worked. The app also asks once after wake and when the popover opens, since
// the refusal may have happened while it was not listening. FanPingAnswer decides what each answer means.
// When the user chooses again before a mode is in place, the last choice wins (FanModeRequest).
//
// One thing the helper cannot see is a user who set the fans low and forgot them, because this class
// keeps the pings going. So Manual ends here when macOS reports that the Mac is too hot (FanHeatLimit).
// This class exists for as long as the app runs, whichever menu bar items and popovers are open.
//
// Socket I/O happens on a serial background queue (HelperConnection below). Commands are a few bytes
// each way to a local process, but a blocked read on the main thread would freeze the menu bar, and a
// helper that has just been booted out by an update is exactly the case where a read would block.

import AppKit
import Foundation

@MainActor
final class FanController: ObservableObject {
    typealias Mode = FanMode

    enum HelperState: Equatable {
        case unknown
        case notInstalled
        case needsUpdate
        case unavailable(String)
        case ready
    }

    @Published private(set) var mode: Mode = .auto
    @Published private(set) var helper: HelperState = .unknown
    /// One line under the mode control; cleared by the next successful command. A line about the
    /// connection also goes when the popover closes on a helper that answers (popoverClosed).
    @Published private(set) var message: String?
    /// True while an install/uninstall password dialog is up, so the button can't be pressed twice.
    @Published private(set) var isInstalling = false
    /// The speed each fan's slider sits at in Manual. Kept across Auto/Max so returning to Manual puts
    /// the sliders back where the user left them — for this session only, as the spec requires.
    @Published private(set) var manualTargets: [Int: Double] = [:]

    private let connection = HelperConnection()
    private var pingTimer: Timer?
    /// The control shows Auto but the helper has not managed to return every fan yet.
    private var isAwaitingAuto = false
    /// The last choice of Max or Manual; `mode` changes only when all its commands are answered.
    private var request = FanModeRequest()
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var thermalObserver: NSObjectProtocol?

    init() {
        // The helper restores Auto before the Mac sleeps; this just makes the control agree on wake
        // instead of waiting for the next ping to discover it.
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.request.drop()
                self?.fell(back: nil)
            }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                // A change while asleep may never be announced.
                self?.readThermalState()
                // Not ready means fan control was never used since launch, so nothing is outstanding here.
                guard let self, self.helper == .ready else { return }
                self.checkAuto()
            }
        }
        thermalObserver = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.readThermalState() }
        }
        // macOS announces changes only to a process that has read the state once.
        readThermalState()
    }

    /// Re-derives the helper state. Called when the popover opens; cheap enough to do every time.
    func refresh() {
        guard FanHelperInstaller.bundledHelper != nil else {
            helper = .unavailable("This build does not include the fan helper.")
            return
        }
        guard FanHelperInstaller.isInstalled else { helper = .notInstalled; return }
        guard FanHelperInstaller.installedMatchesBundle else { helper = .needsUpdate; return }
        send([.version]) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(.version(FanProtocol.version)):
                self.helper = .ready
                self.checkAuto()
            case .success(.version): self.helper = .needsUpdate
            case .success: self.helper = .unavailable("The fan helper gave an unexpected reply.")
            case let .failure(reason): self.helper = .unavailable(reason.description)
            }
        }
    }

    /// The popover closed. A line that only says the helper could not be reached has been seen by now,
    /// so it goes if the helper answers. Asked here because nothing else does after a lost connection:
    /// the pings stop with it, and the question at the next open would come too late to tell whether
    /// the line had been seen.
    ///
    /// Not while a mode is under way: its failure would set a line after the popover is gone, and the
    /// answer to this question would follow and remove it unseen. Nothing is lost by not asking, since
    /// every way such a mode can end replaces the old line.
    func popoverClosed() {
        guard request.underWay == nil, HelperError.isAboutConnection(message) else { return }
        send([.version]) { [weak self] answer in
            guard let self else { return }
            self.message = FanProtocol.messageAfterClose(self.message, answer: answer)
        }
    }

    func setMode(_ newMode: Mode, fans: [FanInfo], fanCount: Int?) {
        guard newMode != request.latest(shown: mode) else { return }
        switch newMode {
        case .auto:
            fell(back: nil)
            returnToAuto()
        case .max:
            carryOut(request.choose(.max, commands: [.max]))
        case .manual:
            guard mayUseManual() else { return }
            // Each fan starts at its last chosen speed, or where it is spinning right now — so the
            // switch to Manual is silent rather than a lurch to some default.
            let readings = Dictionary(uniqueKeysWithValues: fans.map { ($0.index, $0.actual) })
            guard let targets = FanManual.targets(chosen: manualTargets, readings: readings,
                                                  fanCount: fanCount) else {
                message = FanProtocol.replacingReason(of: message, with: FanManual.unreadableReason)
                return
            }
            manualTargets = targets
            carryOut(request.chooseManual(manualTargets))
        }
    }

    /// The slider moved. Sent only on release (the view decides when), so a drag is sent once.
    func setTarget(fan: Int, rpm: Double) {
        manualTargets[fan] = rpm
        // The slider stays on screen while a Max chosen after Manual is under way.
        guard request.latest(shown: mode) == .manual, mayUseManual() else { return }
        carryOut(request.chooseManual(manualTargets))
    }

    func installHelper() {
        runInstaller(FanHelperInstaller.install)
    }

    func uninstallHelper() {
        request.drop()
        fell(back: nil)
        runInstaller(FanHelperInstaller.uninstall)
    }

    /// Called from applicationWillTerminate. Not load-bearing — quitting closes the socket and the
    /// helper restores Auto on its own — but it makes a normal quit hand the fans back before the
    /// process is gone rather than as a consequence of it.
    func restoreAutoBeforeExit() {
        guard mode != .auto else { return }
        connection.sendSync(.auto)
    }

    // MARK: -

    private func runInstaller(_ action: @escaping (@escaping (String?) -> Void) -> Void) {
        isInstalling = true
        connection.disconnect()
        action { [weak self] error in
            guard let self else { return }
            self.isInstalling = false
            self.message = error
            self.refresh()
        }
    }

    private func carryOut(_ step: FanModeRequest.Step) {
        switch step {
        case .wait:
            break
        case let .send(commands):
            send(commands) { [weak self] answer in
                guard let self else { return }
                self.carryOut(self.request.answered(answer))
            }
        case let .failed(reason):
            fell(back: reason)
            // A failed command already made the helper restore Auto; this just tells it so if the
            // failure was on our side of the socket.
            returnToAuto()
        case let .applied(newMode, note):
            guard passesHeatLimit(.applied(newMode)) else { return }
            mode = newMode
            message = note
            isAwaitingAuto = false
            startPinging()
        }
    }

    private func readThermalState() {
        _ = passesHeatLimit(.stateRead)
    }

    private func mayUseManual() -> Bool { passesHeatLimit(.wanted(.manual)) }

    /// Carries out what the heat limit asks for; false when the caller must not go on.
    private func passesHeatLimit(_ event: FanHeatLimit.Event) -> Bool {
        let tooHot = FanHeatLimit.isTooHot(ProcessInfo.processInfo.thermalState)
        let underWay = request.underWay.map { [$0] } ?? []
        switch FanHeatLimit.decide(event, shown: mode, underWay: underWay, tooHot: tooHot) {
        case .goOn:
            return true
        case .refuse:
            message = FanProtocol.replacingReason(of: message, with: FanHeatLimit.reason)
        case .returnToAuto:
            fell(back: FanHeatLimit.reason)
            returnToAuto()
        case .returnToMax:
            carryOut(request.choose(.max, commands: [.max], note: FanHeatLimit.reason))
        case .leaveToMax:
            break
        }
        return false
    }

    /// The control goes to Auto, with an optional reason shown under it.
    private func fell(back reason: String?) {
        mode = .auto
        message = reason
        isAwaitingAuto = false
        pingTimer?.invalidate()
        pingTimer = nil
    }

    private func returnToAuto() {
        request.drop()
        send([.auto]) { [weak self] result in
            // The user may have picked another mode while this was under way.
            guard let self, self.mode == .auto else { return }
            switch result {
            case .success(.ok): self.fell(back: FanProtocol.withoutReturnNote(self.message))
            case let .success(.error(reason)): self.awaitAuto(FanProtocol.adding(note: reason, to: self.message))
            case let .success(other): self.message = "Unexpected reply: \(other.line)"
            // A lost connection makes the helper restore Auto by itself. Whatever failed before this
            // says more than that does, so it keeps the line.
            case let .failure(reason): self.message = self.message ?? reason.description
            }
        }
    }

    /// A fan has not gone back yet. The pings go on, so that the message leaves when the fan does.
    private func awaitAuto(_ text: String) {
        fell(back: text)
        isAwaitingAuto = true
        startPinging()
    }

    /// Asks whether a control that shows Auto is right. Max, Manual and a known refusal have the timer.
    private func checkAuto() {
        guard mode == .auto, !isAwaitingAuto else { return }
        ping()
    }

    private func startPinging() {
        guard pingTimer == nil else { return }
        pingTimer = Timer.scheduledTimer(withTimeInterval: FanControlTiming.pingInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                // Not only on the notification: this timer is what would keep a forgotten Manual alive.
                self?.readThermalState()
                self?.ping()
            }
        }
    }

    private func ping() {
        send([.ping]) { [weak self] answer in
            guard let self else { return }
            switch FanPingAnswer.decide(answer, control: self.control, message: self.message) {
            case .nothing: break
            case let .fellBack(reason): self.fell(back: reason)
            case let .stillReturning(text): self.awaitAuto(text)
            case .sendAuto: self.returnToAuto()
            }
        }
    }

    private var control: FanPingAnswer.Control {
        // Also under Max or Manual: what is under way sets every fan, so the ping's news is out of date.
        if request.underWay != nil { return .applying }
        if mode != .auto { return .overriding }
        return isAwaitingAuto ? .awaitingAuto : .auto
    }

    private func send(_ commands: [FanCommand], completion: @escaping (Result<FanReply, HelperError>) -> Void) {
        connection.send(commands) { result in
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(result) } }
        }
    }
}

/// The socket, touched only on its own serial queue. Kept open between commands: the helper treats
/// the connection closing as "the app is gone" and restores Auto, so a connection per command would
/// hand the fans back after every one.
private final class HelperConnection: @unchecked Sendable {
    private let queue = DispatchQueue(label: "FanController.connection")
    private var fd: Int32 = -1

    /// One block on the queue, so that nothing gets between the commands (see FanBatch).
    func send(_ commands: [FanCommand], completion: @escaping (Result<FanReply, HelperError>) -> Void) {
        queue.async { completion(FanBatch.send(commands, exchange: self.exchange)) }
    }

    func sendSync(_ command: FanCommand) {
        queue.sync { _ = self.exchange(command) }
    }

    func disconnect() {
        queue.async { self.closeSocket() }
    }

    private func exchange(_ command: FanCommand) -> Result<FanReply, HelperError> {
        let wasOpen = fd >= 0
        let result = exchangeOnce(command)
        guard case let .failure(error) = result,
              error.allowsRetry(of: command, socketWasOpen: wasOpen) else { return result }
        return exchangeOnce(command)
    }

    private func exchangeOnce(_ command: FanCommand) -> Result<FanReply, HelperError> {
        if fd < 0, let error = connect() { return .failure(error) }
        let bytes = Array((command.line + "\n").utf8)
        let written = bytes.withUnsafeBufferPointer { Darwin.write(fd, $0.baseAddress, $0.count) }
        guard written == bytes.count else {
            let isClosed = written < 0 && errno == EPIPE
            closeSocket()
            return .failure(HelperError(description: HelperError.lostConnection,
                                        isConnectionClosed: isClosed))
        }
        // Byte at a time is fine for replies a dozen bytes long, and it means nothing past the newline
        // is ever read into a buffer this side would then have to carry to the next exchange.
        var line = [UInt8]()
        var byte: UInt8 = 0
        while true {
            let n = Darwin.read(fd, &byte, 1)
            guard n == 1 else {
                // Not the timeout: a helper that hangs would only be waited for twice.
                let isClosed = n == 0 || errno == ECONNRESET
                closeSocket()
                return .failure(HelperError(description: HelperError.noAnswer,
                                            isConnectionClosed: isClosed))
            }
            if byte == UInt8(ascii: "\n") { break }
            line.append(byte)
            guard line.count < 4096 else {
                closeSocket()
                return .failure(HelperError(description: "The fan helper sent an overlong reply."))
            }
        }
        guard let reply = FanReply(line: String(decoding: line, as: UTF8.self)) else {
            return .failure(HelperError(description: "The fan helper sent an unreadable reply."))
        }
        return .success(reply)
    }

    private func connect() -> HelperError? {
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { return HelperError(description: HelperError.noSocket) }
        // Two seconds each way: the helper's retries pause for at most 0.9 s per command, however many
        // fans there are (0.45 s for the targets, as much again to undo them), so anything slower is a
        // helper that is not going to answer.
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var noSigPipe: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { dst in
            for (i, byte) in FanProtocol.socketPath.utf8.enumerated() where i < dst.count - 1 { dst[i] = byte }
        }
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard rc == 0 else {
            Darwin.close(s)
            return HelperError(description: HelperError.notRunning)
        }
        fd = s
        return nil
    }

    private func closeSocket() {
        if fd >= 0 { Darwin.close(fd) }
        fd = -1
    }
}
