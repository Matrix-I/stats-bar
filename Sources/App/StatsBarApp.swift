// StatsBarApp.swift — app entry point for StatsBar, a menu bar battery health app
// (coconutBattery-style).
//
// Requires : macOS 13 Ventura or later + Xcode Command Line Tools
//            (xcode-select --install)
//
// Build/run     :  ./build_app.sh        (compiles the whole Sources/ tree into StatsBar.app)
// Package .dmg  :  ./build_dmg.sh
//
// Data is read directly from the IOKit registry "AppleSmartBattery" (see BatteryReader) — the
// same source coconutBattery uses. No root needed, no kernel extension. Live power rails + fan
// speeds come from the AppleSMC user client (see SMC); iPhone/Android come over USB via
// libimobiledevice / adb (see IOSDeviceReader / AndroidDeviceReader).
//
// The menu-bar items (a Control Center hub plus one per metric) are built manually with
// NSStatusItem + NSPopover rather than SwiftUI's MenuBarExtra. MenuBarExtra can't enforce "only one
// popover open at a time": closing one item's window from the outside leaves that MenuBarExtra
// believing it's still presented, so the next click just toggles it shut (the classic two-click
// bug). Owning the NSPopovers ourselves lets us close the others cleanly — each popover's `isShown`
// stays truthful, so every switch is a single click.

import SwiftUI
import AppKit
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    // Readers live here (not as @StateObject on the App) since the status items, not a SwiftUI
    // scene, own the UI now. They live for the whole app lifetime.
    private let batteryReader = BatteryReader()
    private let iosReader = IOSDeviceReader()
    private let androidReader = AndroidDeviceReader()
    private let networkReader = NetworkReader()
    private let cpuReader = CPUReader()
    private let gpuReader = GPUReader()
    private let memoryReader = MemoryReader()
    private let diskReader = DiskReader()
    private let bluetoothReader = BluetoothReader()
    // Event-driven rather than polled, and shown only inside the Control Center hub — so it has no
    // menu-bar item and isn't a StatMetric.
    private let displayReader = DisplayReader()
    // Not a reader: it drives the fans through the root helper, and is shown inside the battery
    // popover's Fans section rather than as a menu-bar item of its own.
    private let fanController = FanController()
    private let updater = Updater()
    private var announcedUpdateObserver: AnyCancellable?

    /// One clickable segment inside the unified menu-bar status item. Hosts a single glyph image
    /// centered inside its hit target, draws a subtle selection pill while its popover is open,
    /// and forwards Cmd-clicks to `super` so Cmd-dragging the status item in the menu bar still works.
    private final class StatusBarSegmentView: NSView {
        private let imageView = NSImageView()
        private let onClick: () -> Void

        var image: NSImage? {
            get { imageView.image }
            set { imageView.image = newValue }
        }

        var isHighlighted: Bool = false {
            didSet {
                if oldValue != isHighlighted { needsDisplay = true }
            }
        }

        init(image: NSImage? = nil, onClick: @escaping () -> Void) {
            self.onClick = onClick
            super.init(frame: .zero)
            autoresizingMask = [.height]
            imageView.image = image
            imageView.imageScaling = .scaleNone
            imageView.imageAlignment = .alignCenter
            imageView.translatesAutoresizingMaskIntoConstraints = false
            addSubview(imageView)
            NSLayoutConstraint.activate([
                imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
                imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            guard isHighlighted else { return }
            let pill = bounds.insetBy(dx: 1, dy: 2)
            let radius = min(pill.height / 2, 7)
            NSColor.labelColor.withAlphaComponent(0.18).setFill()
            NSBezierPath(roundedRect: pill, xRadius: radius, yRadius: radius).fill()
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            // Let NSStatusBarButton handle every click natively (including Cmd-drag). On macOS
            // 15+/26+/27, NSSceneStatusItem delivers synthetic clicks whose `locationInWindow` is
            // the centre of the status item rather than the cursor; routing clicks through the
            // button's action and reading `NSEvent.mouseLocation` recovers the real segment.
            nil
        }

        override func isAccessibilityElement() -> Bool { true }
        override func accessibilityRole() -> NSAccessibility.Role? { .button }
        override func accessibilityPerformPress() -> Bool {
            onClick()
            return true
        }
    }

    /// Identifies each segment in `layoutMenuBar`: either a toggleable metric or the rightmost main
    /// Control Center hub.
    private enum SegmentID: Hashable {
        case metric(StatMetric)
        case main
    }

    /// One toggleable metric's menu-bar item: its segment view inside the unified status item, its
    /// detail popover, the UserDefaults key that shows/hides it, and — for the items whose glyph
    /// carries a live number — a builder for that glyph. `glyph` returns a cheap cache key
    /// describing the current inputs plus a thunk that renders the NSImage; refreshLabels renders
    /// only when the key changed (the builders do real CG drawing + SF Symbol loads) and skips the
    /// probe entirely for a hidden item. `glyph` is nil for a static glyph (Bluetooth), which is set
    /// once at creation instead.
    private struct MetricItem {
        let segment: StatusBarSegmentView
        let popover: NSPopover
        let visibilityKey: String
        let glyph: (() -> (key: String, render: () -> NSImage)?)?
    }

    /// The toggleable metrics, keyed by StatMetric. Built in applicationDidFinishLaunching, then
    /// driven uniformly (toggle / presentDetail / refreshLabels) instead of one ivar + one @objc
    /// selector each. The Control Center is kept separate — it's never hidden and its glyph has no live reading.
    private var metricItems: [StatMetric: MetricItem] = [:]

    /// Last glyph cache key per metric, so refreshLabels rebuilds a status-item image only when its
    /// inputs actually change instead of every ~1 Hz tick. Main-thread only (refreshLabels runs on
    /// RunLoop.main). An entry exists iff the current segment.image was rendered from that key, so a
    /// hidden→shown item whose value never moved keeps its already-correct image without a rebuild.
    private var lastGlyphKey: [StatMetric: String] = [:]

    /// Single unified status item that hosts every visible metric segment to the LEFT of the main
    /// Control Center segment. macOS provides no API to constrain the relative positions of separate
    /// NSStatusItems, so separate items drift randomly to the left or right of main across toggles
    /// and relaunches; hosting them in one status item makes the invariant structural.
    private var statusItem: NSStatusItem!
    private var controlCenterSegment: StatusBarSegmentView!
    private let controlCenterPopover = NSPopover()
    /// Each popover's hosting controller. Held here because a popover lets go of it on close (see
    /// popoverDidClose), and it has to be the same one next time: it carries the view's @State and
    /// scroll position.
    private var popoverContent: [NSPopover: NSViewController] = [:]
    private var lastLayout: MenuBarLayout<SegmentID>?

    private var allPopovers: [NSPopover] {
        [controlCenterPopover] + StatMetric.allCases.compactMap { metricItems[$0]?.popover }
    }

    private var allSegments: [StatusBarSegmentView] {
        StatMetric.allCases.compactMap { metricItems[$0]?.segment } + [controlCenterSegment].compactMap { $0 }
    }

    /// Refreshes the live status-item glyphs ~1 Hz (cheap to rebuild; the readers update at that rate
    /// anyway). Also the hook for menu-bar toggle changes to take effect within a second. assumeIsolated
    /// is safe because PollingTimer fires on RunLoop.main, so the closure always runs on the main thread.
    private lazy var labelPoll = PollingTimer { [weak self] in
        MainActor.assumeIsolated { self?.refreshLabels() }
    }
    /// Cached preferences updated on NotificationCenter didChangeNotification, so 1 Hz refreshLabels
    /// ticks read from fast in-memory fields rather than querying UserDefaults on every tick.
    private var metricVisibility: [StatMetric: Bool] = [:]
    private var showMenuBarPercent: Bool = true
    private var showIPhoneMenuBar: Bool = false
    private var showAndroidMenuBar: Bool = false
    private var defaultsObserver: NSObjectProtocol?
    /// Re-entrancy guard for refreshLabels. Assigning NSStatusItem.isVisible makes AppKit persist the
    /// item's autosave position to UserDefaults, which posts UserDefaults.didChangeNotification; the
    /// observer below is registered with `queue: .main` and therefore runs *synchronously* when the post
    /// happens on the main thread, calling straight back into refreshLabels. Without this guard that
    /// recurses until the main thread's stack is exhausted — the crash signature is EXC_BAD_ACCESS
    /// "Thread stack size exceeded due to excessive recursion" repeating through
    /// -[NSSceneStatusItem _setVisible:temporary:] → refreshLabels(). Main-thread only, so a plain Bool
    /// is enough. Dropping a nested call loses nothing: the observer still refreshes the settings cache
    /// before this returns, and the 1 Hz labelPoll applies it on the next tick.
    private var isRefreshingLabels = false

    /// Fires on clicks outside the app so an open popover dismisses like a normal menu-bar popover.
    private var outsideClickMonitor: Any?

    /// `open StatsBar.app` (or a Finder double-click) on a copy that is already running is a "reopen",
    /// and SwiftUI's default answer to a reopen with no visible windows is to show a scene — and the
    /// only scene this App declares is the placeholder `Settings { EmptyView() }` below, so it put up a
    /// blank "StatsBar Settings" window. The UI is the status items, which are already on screen, so
    /// there is nothing to reopen; returning false declines the default handling entirely.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        false
    }

    /// The same blank window, but on a cold launch rather than a reopen. Launching through
    /// LaunchServices (`open`, Finder, Login Items) delivers an "open application" event, and AppKit
    /// answers that by asking the delegate whether to open an untitled document. Left unimplemented
    /// here, SwiftUI's own delegate answers instead and shows the first scene — the placeholder
    /// Settings — so every login put the window up. Exec'ing the binary directly sends no such event,
    /// which is why launching from a shell never showed it. Answering at all takes the decision away
    /// from SwiftUI; false says there is no document to open.
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        fanController.restoreAutoBeforeExit()
        networkReader.flushTotals()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu-bar-only app: no Dock icon, no app menu (the .app bundle also sets LSUIElement).
        NSApp.setActivationPolicy(.accessory)

        // A single NSStatusItem hosts every visible metric segment on the LEFT and the Control
        // Center ("main") hub on the RIGHT, so macOS can never scatter metrics across both sides
        // of main or wedge another app's icon in between.
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = "StatsBarUnified"
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(handleStatusBarClick)
            button.sendAction(on: [.leftMouseDown])
            // Individual segments draw their own selection pill when their popover is open, so
            // suppress the whole-bar button flash.
            (button.cell as? NSButtonCell)?.highlightsBy = []
            // Draws nothing; it is the button's height. The segments' constraints put the button
            // under Auto Layout, where a button with no title or image is laid out 0 pt high: the
            // segments still show, but every click misses it and no popover opens.
            button.image = NSImage(size: NSSize(width: 1, height: NSStatusBar.system.thickness))
        }

        // The Control Center hub is always visible on the right edge of the bar — it's the
        // always-present anchor for turning metrics back on. Its glyph carries no live number, so
        // refreshLabels leaves it alone; only the update dot changes it (see the sink below).
        configure(popover: controlCenterPopover,
                  root: ControlCenterView(battery: batteryReader, cpu: cpuReader, gpu: gpuReader,
                                          memory: memoryReader, disk: diskReader,
                                          network: networkReader, bluetooth: bluetoothReader,
                                          displays: displayReader,
                                          updater: updater,
                                          openDetail: { [weak self] metric in self?.presentDetail(metric) },
                                          checkForUpdates: { [weak self] in
                                              self?.closeAll()
                                              self?.updater.checkForUpdates()
                                          }))
        controlCenterSegment = StatusBarSegmentView(image: controlCenterMenuBarImage()) { [weak self] in
            guard let self else { return }
            self.toggle(self.controlCenterPopover, anchor: self.controlCenterSegment)
        }
        statusItem.button?.addSubview(controlCenterSegment)
        announcedUpdateObserver = updater.$announced.sink { [weak self] update in
            self?.controlCenterSegment.image = controlCenterMenuBarImage(updateAvailable: update != nil)
            self?.controlCenterSegment.setAccessibilityLabel(
                update == nil ? "Control Center" : "Control Center, update available")
        }

        // The toggleable metrics, laid out strictly to the left of Control Center (Bluetooth →
        // Network → Disk → Memory → GPU → CPU → Battery → Main). Each pairs its reader-typed detail
        // view with the glyph builder refreshLabels rebuilds each tick; the Bluetooth glyph is static,
        // so it's passed as a one-shot image with no live builder.
        let actions = PopoverActions(
            openHub: { [weak self] in
                guard let self else { return }
                self.present(self.controlCenterPopover, from: self.controlCenterSegment)
            },
            close: { [weak self] in self?.closeAll() })
        addMetric(.battery, key: "showBatteryItem",
                  root: BatteryDetailView(reader: batteryReader, iosReader: iosReader, androidReader: androidReader,
                                          fanController: fanController),
                  glyph: { [weak self] in self?.batteryGlyph() })
        addMetric(.cpu, key: "showCPUItem",
                  root: CPUDetailView(reader: cpuReader, actions: actions),
                  glyph: { [weak self] in self.map { s in
                      let pct = roundedInt(s.cpuReader.info.usagePercent)
                      return ("\(pct)", { symbolPercentMenuBarImage(symbol: "cpu", percent: pct) })
                  } })
        addMetric(.gpu, key: "showGPUItem",
                  root: GPUDetailView(reader: gpuReader, actions: actions),
                  glyph: { [weak self] in self.map { s in
                      let pct = roundedInt(s.gpuReader.info.usagePercent)
                      return ("\(pct)", { symbolPercentMenuBarImage(symbol: gpuMenuBarSymbol, percent: pct) })
                  } })
        addMetric(.memory, key: "showMemoryItem",
                  root: MemoryDetailView(reader: memoryReader, actions: actions),
                  glyph: { [weak self] in self.map { s in
                      let pct = roundedInt(s.memoryReader.info.usagePercent)
                      return ("\(pct)", { symbolPercentMenuBarImage(symbol: "memorychip", percent: pct) })
                  } })
        addMetric(.disk, key: "showDiskItem",
                  root: DiskDetailView(reader: diskReader, actions: actions),
                  glyph: { [weak self] in self.map { s in
                      let item = diskMenuBarItem(s.diskReader.info.capacity)
                      return (item.key, item.render)
                  } })
        addMetric(.network, key: "showNetworkItem",
                  root: NetworkDetailView(reader: networkReader, actions: actions),
                  glyph: { [weak self] in self.map { s in
                      let up = s.networkReader.info.uploadRate, down = s.networkReader.info.downloadRate
                      // The network glyph bakes its text colour (it can't be a template), so fold the
                      // appearance into the key — otherwise it wouldn't re-tint on a light/dark switch.
                      let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                      let key = "\(dark ? "d" : "l")|\(menuBarRate(up))|\(menuBarRate(down))"
                      return (key, { networkMenuBarImage(up: up, down: down) })
                  } })
        addMetric(.bluetooth, key: "showBluetoothItem",
                  root: BluetoothDetailView(reader: bluetoothReader),
                  staticImage: bluetoothMenuBarImage())
        // Static glyph, so refreshLabels never revisits it — label it once, here.
        metricItems[.bluetooth]?.segment.setAccessibilityLabel(accessibilityLabel(for: .bluetooth))

        updateSettingsCache()
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updateSettingsCache()
                self?.refreshLabels()
            }
        }

        refreshLabels()
        labelPoll.schedule(every: 1)

        // A global monitor sees clicks sent to OTHER apps, never our own popover's interior. On macOS 27
        // that includes clicks on our own status item, which another process hosts: dismissing on those
        // closes the popover just before the button's action, which then finds nothing shown and opens it
        // again. So those the action receives, plain left clicks on the item, are left to it.
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
            [weak self] event in
            // A global event has no window, so its locationInWindow is already in screen
            // coordinates, and unlike NSEvent.mouseLocation it is where the click happened.
            // An auto-hiding bar does not count as hidden: with it, a click at the very top edge reached
            // the action. Clicks a little below the edge were not measured.
            if event.type == .leftMouseDown,
               isLeftToButtonAction(
                   event.locationInWindow, itemWindow: self?.statusItem.button?.window?.frame,
                   commandOrControl: !event.modifierFlags.isDisjoint(with: [.command, .control]),
                   menuBarHidden: NSApp.currentSystemPresentationOptions.contains(.hideMenuBar)) { return }
            self?.closeAll()
        }
    }

    /// Hosts a SwiftUI detail view in a popover. `.applicationDefined` (not `.transient`) so the
    /// system never auto-dismisses it behind our back — we do all closing — which is what keeps the
    /// one-click switching deterministic. `.preferredContentSize` lets the SwiftUI content drive the
    /// popover's size the same way it drove the MenuBarExtra window.
    private func configure<Root: View>(popover: NSPopover, root: Root) {
        let host = NSHostingController(rootView: root)
        host.sizingOptions = [.preferredContentSize]
        popover.behavior = .applicationDefined
        popover.animates = false
        popover.delegate = self
        popover.contentViewController = host
        popoverContent[popover] = host
    }

    /// Builds one toggleable metric's popover + segment view and records it in `metricItems`.
    private func addMetric<Root: View>(_ metric: StatMetric, key: String, root: Root,
                                       staticImage: NSImage? = nil,
                                       glyph: (() -> (key: String, render: () -> NSImage)?)? = nil) {
        let popover = NSPopover()
        configure(popover: popover, root: root)
        let segment = StatusBarSegmentView(image: staticImage) { [weak self] in self?.toggleMetric(metric) }
        statusItem.button?.addSubview(segment)
        metricItems[metric] = MetricItem(segment: segment, popover: popover,
                                         visibilityKey: key, glyph: glyph)
    }

    private func toggleMetric(_ metric: StatMetric) {
        guard let m = metricItems[metric] else { return }
        toggle(m.popover, anchor: m.segment)
    }

    @objc private func handleStatusBarClick() {
        guard let button = statusItem.button, let window = button.window, let layout = lastLayout else { return }
        // Read the real cursor position in screen coordinates rather than the synthetic event
        // location NSSceneStatusItem fabricates at the centre of the status item.
        let cursor = NSEvent.mouseLocation
        let windowPoint = window.convertPoint(fromScreen: cursor)
        let localPoint = button.convert(windowPoint, from: nil)
        switch layout.segmentID(atX: localPoint.x, cursor: cursor, buttonDisplay: window.screen?.frame) {
        case .main:
            toggle(controlCenterPopover, anchor: controlCenterSegment)
        case .metric(let metric):
            toggleMetric(metric)
        }
    }

    /// Opens a metric's detail popover from the Control Center overview. Anchors to that metric's
    /// own menu-bar segment when it's visible, otherwise to the Control Center segment — so tapping
    /// a row works even for an item the user has hidden. Mirrors `toggle`'s single-popover +
    /// activate sequencing so the opened popover is focused and every other one is closed cleanly.
    private func presentDetail(_ metric: StatMetric) {
        guard let m = metricItems[metric] else { return }
        let anchor: StatusBarSegmentView = !m.segment.isHidden ? m.segment : controlCenterSegment
        present(m.popover, from: anchor)
    }

    private func toggle(_ popover: NSPopover, anchor: StatusBarSegmentView) {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        present(popover, from: anchor)
    }

    /// The one authoritative popover-presentation sequence, shared by `toggle` and `presentDetail`.
    /// The ordering is load-bearing: an accessory app isn't the active app, so a freshly shown
    /// popover opens *unfocused* — its controls wouldn't respond until you clicked into it. So it
    /// closes every other popover first (the single-popover rule keeps switching one-click), then
    /// activates the app FIRST — before show, using the cooperative-activation API on macOS 14+ where
    /// the ignoringOtherApps variant is deprecated and unreliable — then shows, then keys the popover
    /// window on the next run-loop turn, by which point activation has taken effect so makeKey() sticks.
    private func present(_ popover: NSPopover, from anchor: StatusBarSegmentView) {
        for other in allPopovers where other !== popover { other.performClose(nil) }
        for seg in allSegments { seg.isHighlighted = (seg === anchor) }
        if #available(macOS 14.0, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
        if popover.contentViewController == nil { popover.contentViewController = popoverContent[popover] }
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        // Drop the button's own highlight so only the clicked segment's pill shows. This does NOT
        // remove the faint capsule macOS 27 draws around the whole item: it appears with the button
        // reporting no highlight, for any popover anchored to a view in the item's window.
        statusItem.button?.highlight(false)
        DispatchQueue.main.async { [weak self] in
            self?.statusItem.button?.highlight(false)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func closeAll() {
        for p in allPopovers where p.isShown { p.performClose(nil) }
    }

    func popoverDidClose(_ notification: Notification) {
        // A hosting view left in a closed popover's window still evaluates its body on every reader
        // publish. Detaching also takes the view out of that window, which is what makes
        // WindowVisibilityReporter report closed. Not if the popover is already shown again.
        if let popover = notification.object as? NSPopover, !popover.isShown {
            popover.contentViewController = nil
        }
        if !allPopovers.contains(where: \.isShown) {
            for seg in allSegments { seg.isHighlighted = false }
        }
    }

    /// The reader behind a metric's menu-bar item, so refreshLabels can forward item visibility to it.
    /// Bluetooth's glyph is static (no live data on the menu bar), so it uses MetricReader's default
    /// no-op — its polling is already driven by its popover and the Control Center alone.
    private func metricReader(for metric: StatMetric) -> any MetricReader {
        switch metric {
        case .battery:   return batteryReader
        case .cpu:       return cpuReader
        case .gpu:       return gpuReader
        case .memory:    return memoryReader
        case .disk:      return diskReader
        case .network:   return networkReader
        case .bluetooth: return bluetoothReader
        }
    }

    private func refreshLabels() {
        // See isRefreshingLabels: setting isVisible below re-enters this method through the
        // UserDefaults observer, and unguarded that recursion overflows the stack.
        guard !isRefreshingLabels else { return }
        isRefreshingLabels = true
        defer { isRefreshingLabels = false }

        // The Android reader runs adb only while its result is wanted, so it has to hear about its
        // glyph. Wanted means the toggle is on with the battery item shown, also while an iPhone holds
        // the glyph slot, so that Android can take over. Before the loop: the reader drops outdated rows
        // here, and the loop must not draw them. Idempotent, like setItemVisible.
        androidReader.setGlyph(toggle: showAndroidMenuBar,
                               batteryItemShown: metricVisibility[.battery] ?? true)

        // Per-item visibility + live glyphs, driven off the Control Center's "show<Item>Item" toggles.
        // Read the visibility flag the same lenient way as the battery glyph flags (absent key ⇒
        // shown) so a fresh install shows every item; doing it here makes a toggle take effect within
        // ~1 s. The Control Center is never hidden.
        //
        // We intentionally do NOT close a hidden item's popover: the overview deliberately opens a
        // hidden metric's detail anchored to the hub button (see presentDetail), and closing it on the
        // next tick would defeat that. A hide never coincides with the item's own popover being open —
        // the single-popover rule closed it the moment the Control Center opened — so there's nothing
        // to close.
        for metric in StatMetric.allCases {
            guard let m = metricItems[metric] else { continue }
            let visible = metricVisibility[metric] ?? true
            m.segment.isHidden = !visible
            // Let the reader stop polling when its item is hidden (and its popover closed): with
            // nothing on screen there's no reason to keep reading. Idempotent — the reader no-ops when
            // the flag is unchanged — so calling it every ~1 Hz tick is cheap.
            metricReader(for: metric).setItemVisible(visible)
            // A hidden item draws nothing — skip its glyph work entirely (no wasted CG render for a
            // button nobody sees). A static-glyph item (glyph == nil, i.e. Bluetooth) had its image
            // and its VoiceOver label set once at creation. Otherwise probe the cheap key and
            // re-render + reassign only when the inputs changed, so an unchanged value doesn't
            // rebuild the image every second.
            guard visible else { continue }
            guard let probe = m.glyph, let (key, render) = probe() else { continue }
            guard lastGlyphKey[metric] != key else { continue }
            m.segment.image = render()
            // Every glyph key is a superset of the values its VoiceOver label reads, so refreshing
            // the label here keeps it in step with the image without rebuilding a string each tick.
            m.segment.setAccessibilityLabel(accessibilityLabel(for: metric))
            lastGlyphKey[metric] = key
        }

        relayoutStatusBar()
    }

    /// Recomputes segment frames inside the unified status item so every visible metric sits
    /// strictly to the left of Control Center ("main") in canonical left-to-right order:
    /// Bluetooth → Network → Disk → Memory → GPU → CPU → Battery → Main.
    private func relayoutStatusBar() {
        guard let button = statusItem.button else { return }
        let visibleMetrics: [(id: SegmentID, contentWidth: CGFloat)] = StatMetric.allCases
            .reversed()
            .compactMap { metric in
                guard let m = metricItems[metric], !m.segment.isHidden else { return nil }
                return (.metric(metric), m.segment.image?.size.width ?? 0)
            }
        let mainWidth = controlCenterSegment.image?.size.width ?? 0
        let layout = layoutMenuBar(metrics: visibleMetrics, main: (.main, mainWidth))
        guard layout != lastLayout else { return }
        lastLayout = layout

        let barHeight = button.bounds.height > 0 ? button.bounds.height : NSStatusBar.system.thickness
        for frame in layout.metricFrames {
            if case .metric(let metric) = frame.id, let seg = metricItems[metric]?.segment {
                seg.frame = NSRect(x: frame.x, y: 0, width: frame.width, height: barHeight)
            }
        }
        controlCenterSegment.frame = NSRect(x: layout.mainFrame.x, y: 0,
                                            width: layout.mainFrame.width, height: barHeight)
        statusItem.length = layout.totalWidth
    }

    /// The VoiceOver label for a live metric's status item, describing what its glyph is showing.
    /// Only called when that metric's glyph key changed, so it's rebuilt at the same rate the image is.
    private func accessibilityLabel(for metric: StatMetric) -> String {
        switch metric {
        case .battery:
            let info = batteryReader.info
            if !info.hasBattery {
                // Same inputs and order as batteryGlyph(), so the label describes the glyph on screen.
                if case .boltWithPhone(let kind, let r) = currentBatteryChoice() {
                    return "Plugged in, no battery, \(spokenPhone(kind, r))"
                }
                return "Plugged in, no battery"
            }
            let mac = "Battery \(roundedInt(info.chargePercent))%, \(macPowerState.spoken)"
            if case .macWithPhone(let kind, let r) = currentBatteryChoice() {
                return "\(mac), \(spokenPhone(kind, r))"
            }
            return mac
        case .cpu:
            return "CPU \(roundedInt(cpuReader.info.usagePercent))%"
        case .gpu:
            return "GPU \(roundedInt(gpuReader.info.usagePercent))%"
        case .memory:
            return "Memory \(roundedInt(memoryReader.info.usagePercent))%"
        case .disk:
            return diskMenuBarItem(diskReader.info.capacity).label
        case .network:
            let info = networkReader.info
            return "Network up \(menuBarRate(info.uploadRate)), down \(menuBarRate(info.downloadRate))"
        case .bluetooth:
            return "Bluetooth"
        }
    }

    private func updateSettingsCache() {
        let defaults = UserDefaults.standard
        for metric in StatMetric.allCases {
            if let key = metricItems[metric]?.visibilityKey {
                metricVisibility[metric] = defaults.object(forKey: key) as? Bool ?? true
            }
        }
        showMenuBarPercent = defaults.object(forKey: "showMenuBarPercent") as? Bool ?? true
        showIPhoneMenuBar = defaults.bool(forKey: "showIPhoneMenuBar")
        showAndroidMenuBar = defaults.bool(forKey: "showAndroidMenuBar")
    }

    /// The Core decision over live readings, shared by the glyph and its VoiceOver label so the two
    /// cannot disagree about whether a phone is on screen.
    private func currentBatteryChoice() -> BatteryGlyphChoice {
        let ios = iosReader.devices.first
        let android = androidReader.devices.first
        return BatteryGlyphChoice.choose(
            hasBattery: batteryReader.info.hasBattery,
            showIPhone: showIPhoneMenuBar,
            iPhone: ios?.chargePercent.map { PhoneReading(percent: roundedInt($0), charging: ios?.isPluggedIn ?? false) },
            showAndroid: showAndroidMenuBar,
            android: android?.levelPercent.map { PhoneReading(percent: $0, charging: android?.isPluggedIn ?? false) })
    }

    private var macPowerState: PowerState {
        let info = batteryReader.info
        return .of(isCharging: info.isCharging, externalConnected: info.externalConnected,
                   fullyCharged: info.fullyCharged)
    }

    private func spokenPhone(_ kind: PhoneKind, _ reading: PhoneReading) -> String {
        "\(kind == .iPhone ? "iPhone" : "Android") \(reading.percent)%"
            + (phoneState(kind).map { ", \($0.spoken)" } ?? "")
    }

    /// The state of the phone currentBatteryChoice picks: a glyph's bolt only says it is plugged in.
    private func phoneState(_ kind: PhoneKind) -> PowerState? {
        switch kind {
        case .iPhone:
            return iosReader.devices.first.map {
                .ofPhone(isCharging: $0.isCharging, externalConnected: $0.externalConnected,
                         fullyCharged: $0.fullyCharged)
            }
        case .android:
            return androidReader.devices.first.map {
                .ofPhone(isCharging: $0.isCharging, externalConnected: $0.externalConnected,
                         fullyCharged: $0.fullyCharged)
            }
        }
    }

    /// The battery status-item glyph, mirroring the old MenuBarLabel logic: a combined Mac+phone glyph
    /// when the iPhone/Android menu-bar toggle is on and a device is readable, otherwise the plain Mac
    /// battery. iPhone wins over Android when both are present, to keep the item from growing a third
    /// glyph. Returns a cache key over the visible inputs plus a render thunk, so refreshLabels
    /// rebuilds the image only when one of those inputs changes rather than every tick.
    private func batteryGlyph() -> (key: String, render: () -> NSImage) {
        let showPercent = showMenuBarPercent
        let info = batteryReader.info
        let macPct = roundedInt(info.chargePercent)
        let pct = showPercent ? 1 : 0

        // The order lives in Core (BatteryGlyphChoice) so a test can pin it: a desktop Mac (no battery)
        // gets a bolt, never "0%" or a battery outline, but a phone the user asked for still shows.
        let choice = currentBatteryChoice()
        func symbol(_ kind: PhoneKind) -> String { kind == .iPhone ? "iphone" : "candybarphone" }
        func tag(_ kind: PhoneKind) -> String { kind == .iPhone ? "ios" : "android" }

        switch choice {
        case .boltOnly:
            return ("nobattery", { desktopPowerMenuBarImage() })
        case .boltWithPhone(let kind, let r):
            // The power states are in the keys for the VoiceOver label, which changes with them.
            let state = phoneState(kind).map { "\($0)" } ?? ""
            let key = "bolt|\(tag(kind))|\(pct)|\(r.percent)|\(r.charging ? 1 : 0)|\(state)"
            return (key, {
                boltWithPhoneMenuBarImage(phonePct: r.percent, phoneCharging: r.charging,
                                          phoneSymbol: symbol(kind), showPercent: showPercent)
            })
        case .macWithPhone(let kind, let r):
            let state = phoneState(kind).map { "\($0)" } ?? ""
            let key = "\(tag(kind))|\(pct)|\(macPct)|\(info.isPluggedIn ? 1 : 0)|\(macPowerState)|\(r.percent)|\(r.charging ? 1 : 0)|\(state)"
            return (key, {
                dualMenuBarImage(macPct: macPct, macCharging: info.isPluggedIn,
                                 phonePct: r.percent, phoneCharging: r.charging,
                                 phoneSymbol: symbol(kind), showPercent: showPercent)
            })
        case .macOnly:
            break
        }
        let key = "mac|\(pct)|\(macPct)|\(info.isPluggedIn ? 1 : 0)|\(macPowerState)"
        return (key, {
            batteryMenuBarImage(level: info.chargePercent / 100,
                                charging: info.isPluggedIn,
                                percent: showPercent ? macPct : nil)
        })
    }
}

@main
struct StatsBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // No visible scene — the UI is the NSStatusItems built in AppDelegate. Settings gives the
        // App a valid (empty, never-shown) scene body.
        Settings { EmptyView() }
    }
}
