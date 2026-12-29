// ProcessDisk.swift — one sweep of per-process disk counters, from proc_pid_rusage.
//
// macOS answers only for the user's own processes: 516 of 848 on the machine this was written on. The
// rest are other users' daemons, root's above all, and only root may ask about them. So the table can
// miss the process behind a busy disk (Spotlight's indexer, a Time Machine backup), and the popover
// says whose processes it lists.
//
// The samples are ProcessNetworkSample and go through ProcessNetworkRates: a counter pair per pid turned
// into a ranked rate is the same problem whatever the bytes went through, down to pid reuse. "In" is
// read from the disk, "out" is written to it.

import Foundation

enum ProcessDisk {
    /// Every process we may ask about, idle ones included: ProcessNetworkRates needs a process's counters
    /// from before it became busy. About 1 ms for 850 pids. nil when the sweep failed: the pids could not be
    /// listed, or no process answered, which the app's own always does. An empty list would pass for a disk
    /// nobody is using.
    static func read() -> [ProcessNetworkSample]? {
        // The call reports how many pids there are; the slack covers those started before the second one.
        let expected = proc_listallpids(nil, 0)
        guard expected > 0 else { return nil }
        var pids = [pid_t](repeating: 0, count: Int(expected) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        guard count > 0 else { return nil }

        let samples: [ProcessNetworkSample] = pids.prefix(Int(count)).compactMap { pid in
            guard pid > 0, let usage = usage(of: pid) else { return nil }
            return ProcessNetworkSample(pid: Int(pid), command: name(of: pid),
                                        bytesIn: usage.ri_diskio_bytesread,
                                        bytesOut: usage.ri_diskio_byteswritten)
        }
        return samples.isEmpty ? nil : samples
    }

    private static func usage(of pid: pid_t) -> rusage_info_v2? {
        var info = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
            }
        }
        return result == 0 ? info : nil
    }

    private static func name(of pid: pid_t) -> String {
        var buffer = [UInt8](repeating: 0, count: 2 * Int(MAXCOMLEN) + 1)
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : "pid \(pid)"
    }
}
