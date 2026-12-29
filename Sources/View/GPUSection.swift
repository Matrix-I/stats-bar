// GPUSection.swift — the GPU menu-bar item's popover, laid out like Stats' GPU popup: the usage ring with
// the Neural Engine, memory and frames per second beside it, a usage and a memory history, and the
// processes using the GPU.
//
// What only StatsBar reads is in the usage ring's tooltip: model, core count, the render and tiler shares
// (they answer a question the headline cannot, GPUStatistics' header has the measurement), power,
// allocated memory, temperature and any further GPU. It is not visible because the popover shows only what
// Stats shows, as the CPU one does, and it is not dropped because nothing else in the app gives it.
//
// A figure the machine does not publish is not shown as zero. The three rows beside the ring are always
// there, as in Stats, and read "n/a"; elsewhere the figure is left out. The one exception is the Neural
// Engine on Apple silicon, which reads 0 % without a figure, as on an M6, which has no energy channel for
// it: the user's choice, to match Stats, and the row's tooltip tells it apart from a measured zero.
// GPUActivity says why the figure is only an estimate where there is one.

import SwiftUI
import AppKit

/// Colour of the usage ring.
enum GPUPalette {
    static let device = Color.blue
}

/// The usage ring with its tooltip. A type of its own because `figures` names the Dashboard's leading
/// view before that view is built.
private struct GPURing: View {
    let percent: Double?
    let help: String

    var body: some View {
        UsageRing(label: "GPU usage", percent: percent,
                  segments: percent.map { [($0 / 100, GPUPalette.device)] } ?? [])
            .contentShape(Rectangle())
            .help(help)
            // Again for VoiceOver, as for the figures beside it: the ring's element need not
            // inherit `.help`.
            .accessibilityHint(help)
    }
}

struct GPUDetailView: View {
    @ObservedObject var reader: GPUReader
    let actions: PopoverActions

    private var info: GPUInfo { reader.info }

    var body: some View {
        MetricPopover(title: "GPU", activityMonitorTab: nil, actions: actions,
                      onVisibilityChange: { reader.setPanelOpen($0) }) {
            if let gpu = info.primary {
                dashboard(gpu)
                if gpu.stats.deviceUtilization != nil {
                    PopoverCaption("Usage history")
                    HistoryChart(label: "GPU usage history", history: info.history, color: popoverChartColor)
                }
                if gpu.stats.inUseMemory != nil {
                    PopoverCaption("Memory usage history")
                    // Against its own peak: this is system RAM, so there is no pool size to measure it by.
                    HistoryChart(label: "GPU memory history", history: info.memoryHistory, color: popoverChartColor,
                                 maximum: info.memoryHistory.peak, height: 45,
                                 format: { fmtBytes(UInt64(max(0, roundedInt($0)))) })
                }
                topProcesses
            } else {
                // Said rather than drawn as zeroes. Every Mac has an accelerator, so an empty list
                // means the read failed, and a ring at 0 % would report an idle GPU instead.
                Text("No GPU reported by the IOKit registry.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
            }
        }
    }

    // MARK: Dashboard

    private func dashboard(_ gpu: GPUDevice) -> some View {
        let stats = gpu.stats
        let missing = "n/a"
        // Without a figure Stats prints 0 % on Apple silicon. An Intel Mac has no Neural Engine.
        #if arch(arm64)
        let aneMissing = (value: "0%", note: " Shown as 0%, as in Stats.")
        #else
        let aneMissing = (value: missing, note: "")
        #endif
        let ane = info.neuralEnginePercent
        let fps = info.hasFrameCounter ? info.framesPerSecond : nil
        let figures: [Dashboard<GPURing>.Figure] = [
            .init(symbol: "cpu", value: ane.map { "\(roundedInt($0))%" } ?? aneMissing.value, caption: "ANE utilization",
                  help: ane == nil
                      ? "No Neural Engine figure is available." + aneMissing.note
                      : "Estimated from the Neural Engine's power draw. macOS publishes no usage figure."),
            .init(symbol: "memorychip", value: stats.inUseMemory.map { fmtBytes($0) } ?? missing,
                  caption: "Memory usage"),
            .init(symbol: "waveform.path.ecg", value: fps.map { "\(roundedInt($0))" } ?? missing, caption: "FPS",
                  help: "New frames shown per second, all displays together."),
        ]
        // Not info.usagePercent, which reads a missing figure as 0 for the glyph and the hub.
        let usage = stats.deviceUtilization
        return Dashboard(figures: figures) {
            GPURing(percent: usage, help: ringHelpLines(gpu).joined(separator: "\n"))
        }
    }

    // MARK: Ring tooltip

    private func ringHelpLines(_ gpu: GPUDevice) -> [String] {
        var lines = ["Model: \(gpu.name)"]
        if let cores = gpu.coreCount {
            lines.append("Cores: \(cores)")
        }
        if let v = gpu.stats.rendererUtilization {
            lines.append("Render utilization: \(roundedInt(v))%")
        }
        if let v = gpu.stats.tilerUtilization {
            lines.append("Tiler utilization: \(roundedInt(v))%")
        }
        if let w = info.powerWatts {
            // Two decimals for the low single digits — a lightly loaded GPU sits there, and
            // whole watts would round most of that band to the same number. It is NOT to save the
            // idle reading: an Apple GPU power-gates to a measured 0.0004 W, so "0.00 W" is the
            // honest rendering of an idle GPU rather than a rounding casualty.
            lines.append("Power: \(String(format: "%.2f W", w))")
        }
        if let alloc = gpu.stats.allocatedMemory {
            // "Allocated" and not "Total" or "VRAM": on Apple Silicon this is system RAM the
            // driver has taken, not a dedicated pool, so naming it as a capacity would invent
            // a ceiling the hardware does not have.
            lines.append("Memory allocated: \(fmtBytes(alloc))")
        }
        if let temp = gpu.temperatureC {
            lines.append("Temperature: \(String(format: "%.1f°C", temp))")
        }
        // A second accelerator is real on the dual-GPU Intel Macs. The ring describes the first
        // one; the rest get a line each rather than being dropped, because "which GPU is this
        // reading from" is otherwise unanswerable from the panel.
        for other in info.devices.dropFirst() {
            let usage = other.stats.deviceUtilization.map { "\(roundedInt($0))%" } ?? "—"
            lines.append("\(other.name): \(usage)")
        }
        return lines
    }

    // MARK: Top processes

    /// Absent, title included, once a measurement has come back empty: that is a driver which keeps no
    /// per-process time, not a quiet moment, since idle processes are listed too.
    @ViewBuilder
    private var topProcesses: some View {
        if info.topProcesses?.isEmpty != true {
            PopoverCaption("Top processes")
            if let processes = info.topProcesses {
                StatProcessTableHeader(columns: [.text("Usage")])
                ForEach(processes) { p in
                    StatProcessRow(pid: p.pid, icon: p.icon, name: p.name, figures: [.init(text: String(format: "%.1f%%", p.percent))])
                }
            } else {
                ProcessTablePlaceholder(text: "Measuring…")
            }
        }
    }
}
