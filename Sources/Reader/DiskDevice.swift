// DiskDevice.swift — the startup disk in the IOKit registry: its driver's byte counters and, on an NVMe
// drive, its health log. No root needed for either.
//
// The disk is found by walking up from the volume mounted at "/", not by taking the first driver in the
// registry: a mounted .dmg has a block-storage driver of its own, with counters that look just as real.
// On an APFS Mac the walk goes snapshot → volume → container → physical partition → driver → device.
// Where a volume spans two drives (a Fusion Drive) it follows the first parent, so it describes one.

import Foundation
import IOKit

/// Immutable after init, and IOKit calls on a registry entry are thread-safe, so the health log can be
/// read on a background queue while the main thread reads the counters.
final class DiskDevice: @unchecked Sendable {
    private let driver: io_registry_entry_t
    /// The entry that offers the NVMe SMART interface; IO_OBJECT_NULL when the drive has none.
    private let smartService: io_registry_entry_t
    /// The two names in the DETAILS rows. Read once: neither can change while the system runs from the disk.
    let fileSystem: String?
    let connection: String?

    /// The disk holding "/", or nil when the walk finds no driver.
    init?() {
        var fs = statfs()
        guard statfs("/", &fs) == 0 else { return nil }
        let device = withUnsafeBytes(of: &fs.f_mntfromname) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        let prefix = "/dev/"
        guard device.hasPrefix(prefix) else { return nil }
        let media = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOBSDNameMatching(kIOMainPortDefault, 0, String(device.dropFirst(prefix.count))))
        guard media != IO_OBJECT_NULL else { return nil }

        guard let driver = Self.ancestor(of: media, where: { IOObjectConformsTo($0, "IOBlockStorageDriver") != 0 })
        else { return nil }
        self.driver = driver
        IOObjectRetain(driver)   // `ancestor` consumes the entry it starts from
        smartService = Self.ancestor(of: driver, where: {
            IORegistryEntryCreateCFProperty($0, "NVMe SMART Capable" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? Bool == true
        }) ?? IO_OBJECT_NULL

        let type = withUnsafeBytes(of: &fs.f_fstypename) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        fileSystem = type.isEmpty ? nil : type.uppercased()
        // On an entry above the driver, and which one differs between drives, so the search goes upwards.
        let protocolCharacteristics = IORegistryEntrySearchCFProperty(
            driver, kIOServicePlane, "Protocol Characteristics" as CFString, kCFAllocatorDefault,
            IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)) as? [String: Any]
        connection = protocolCharacteristics?["Physical Interconnect"] as? String
    }

    deinit {
        IOObjectRelease(driver)
        if smartService != IO_OBJECT_NULL { IOObjectRelease(smartService) }
    }

    /// The nearest entry at or above `start` that matches. Releases `start` and everything it passes;
    /// the caller owns what it returns.
    private static func ancestor(of start: io_registry_entry_t,
                                 where matches: (io_registry_entry_t) -> Bool) -> io_registry_entry_t? {
        var entry = start
        while !matches(entry) {
            var parent: io_registry_entry_t = IO_OBJECT_NULL
            let result = IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent)
            IOObjectRelease(entry)
            guard result == KERN_SUCCESS else { return nil }
            entry = parent
        }
        return entry
    }

    /// About 6 µs, so it runs on the main thread.
    func counters() -> DiskCounters? {
        guard let statistics = IORegistryEntryCreateCFProperty(driver, "Statistics" as CFString,
                                                               kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? [String: Any] else { return nil }
        return DiskCounters(statistics: statistics)
    }

    // MARK: Health log

    // From IOKit's NVMeSMARTLibExternal.h and IOCFPlugIn.h, which declare them as C macros that Swift
    // does not import.
    private static let smartUserClientType = CFUUIDCreateFromString(
        nil, "AA0FA6F9-C2D6-457F-B10B-59A13253292F" as CFString)
    private static let smartInterface = CFUUIDCreateFromString(
        nil, "CCD1DB19-FD9A-4DAF-BF95-12454B230AB6" as CFString)
    private static let plugInInterface = CFUUIDCreateFromString(
        nil, "C244E858-109C-11D4-91D4-0050E4C6426F" as CFString)

    /// Where the functions we call sit in IONVMeSMARTInterface: a reserved pointer, the three COM
    /// functions, two UInt16 versions padded to a pointer, then SMARTReadData. Read by offset because
    /// the header is outside the IOKit module, and adding a bridging header for one call would change
    /// how the whole app is built.
    private static let releaseOffset = 24
    private static let smartReadDataOffset = 40
    private typealias ReleaseFunction = @convention(c) (UnsafeMutableRawPointer) -> UInt32
    private typealias SMARTReadDataFunction =
        @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer) -> IOReturn

    /// About a millisecond, and it waits on the drive: call it off the main thread.
    func healthLog() -> NVMeHealthLog? {
        guard smartService != IO_OBJECT_NULL else { return nil }
        var plugIn: UnsafeMutablePointer<UnsafeMutablePointer<IOCFPlugInInterface>?>?
        var score: Int32 = 0
        guard IOCreatePlugInInterfaceForService(smartService, Self.smartUserClientType, Self.plugInInterface,
                                                &plugIn, &score) == KERN_SUCCESS,
              let plugIn, let functions = plugIn.pointee else { return nil }
        defer { IODestroyPlugInInterface(plugIn) }

        var interface: UnsafeMutableRawPointer?
        guard functions.pointee.QueryInterface(plugIn, CFUUIDGetUUIDBytes(Self.smartInterface), &interface) == S_OK,
              let interface else { return nil }
        // A COM object is a pointer to a pointer to its function table.
        let table = interface.load(as: UnsafeRawPointer.self)
        let release = table.load(fromByteOffset: Self.releaseOffset, as: ReleaseFunction.self)
        defer { _ = release(interface) }
        let readData = table.load(fromByteOffset: Self.smartReadDataOffset, as: SMARTReadDataFunction.self)

        var page = [UInt8](repeating: 0, count: NVMeHealthLog.byteCount)
        let result = page.withUnsafeMutableBytes { readData(interface, $0.baseAddress!) }
        return result == kIOReturnSuccess ? NVMeHealthLog(page) : nil
    }
}
