// GPUClients.swift — the open GPU connections and the GPU time each has used, from the IORegistry. The
// arithmetic on them is ProcessGPUShares, in Sources/Core.
//
// Apple's driver hangs one user-client entry per connection under the accelerator, with the owner in
// "IOUserClientCreator" and the time of its command queues in "AppUsage". Neither key is documented.
// Other drivers publish no AppUsage, and then this returns nothing.

import Foundation
import IOKit

enum GPUClients {
    struct Reading: Sendable {
        var samples: [GPUClientSample]
        /// When the sweep was made, not when its result reaches the main thread.
        var atNanoseconds: UInt64
    }

    static func read() -> Reading {
        var samples: [GPUClientSample] = []
        let now = DispatchTime.now().uptimeNanoseconds
        forEach({ IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), $0) }) { gpu in
            forEach({ IORegistryEntryGetChildIterator(gpu, kIOServicePlane, $0) }) { client in
                if let sample = sample(client) { samples.append(sample) }
            }
        }
        return Reading(samples: samples, atNanoseconds: now)
    }

    private static func sample(_ entry: io_object_t) -> GPUClientSample? {
        // AppUsage first: an entry without it is not a connection, and most lookups end here.
        guard let usage = property(entry, "AppUsage") as? [[String: Any]],
              let creator = property(entry, "IOUserClientCreator") as? String,
              let owner = GPUClientSample.owner(from: creator) else { return nil }
        var id: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(entry, &id) == KERN_SUCCESS else { return nil }
        let nanoseconds = usage.reduce(UInt64(0)) { sum, queue in
            // The driver's figures, added without trusting them: overflow would trap.
            sum.addingReportingOverflow((queue["accumulatedGPUTime"] as? NSNumber)?.uint64Value ?? 0).partialValue
        }
        return GPUClientSample(client: id, pid: owner.pid, command: owner.command, gpuNanoseconds: nanoseconds)
    }

    private static func property(_ entry: io_object_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private static func forEach(_ open: (UnsafeMutablePointer<io_iterator_t>) -> kern_return_t,
                                _ body: (io_object_t) -> Void) {
        var iterator: io_iterator_t = 0
        guard open(&iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }
        while case let entry = IOIteratorNext(iterator), entry != IO_OBJECT_NULL {
            body(entry)
            IOObjectRelease(entry)
        }
    }
}
