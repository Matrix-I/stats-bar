// IOReport.swift — loads the private IOReport framework for the three readers that need it, CPUFrequency,
// GPUPowerMeter and FrameMeter. Live I/O (dlopen, dlsym), so it stays in Reader rather than Core.
//
// Nothing here is declared in a header: the signatures are reverse-engineered, stable across recent
// macOS releases, and free to disappear in the next one. So every step can fail and says so — `init?`
// is nil when the library or one of the symbols the readers share is missing, and a reader asks for
// the symbols only it needs through `symbol(_:as:)`, so that one of those going away costs that
// reader's figure and leaves the others' alone.

import Foundation

struct IOReportLibrary {
    typealias CopyChannelsInGroup = @convention(c) (CFString?, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFMutableDictionary>?
    typealias CreateSubscription = @convention(c) (UnsafeRawPointer?, CFMutableDictionary, UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>?, UInt64, CFTypeRef?) -> Unmanaged<AnyObject>?
    typealias CreateSamples = @convention(c) (AnyObject?, CFMutableDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    typealias CreateSamplesDelta = @convention(c) (CFDictionary, CFDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    typealias GetChannelName = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
    typealias IterateFn = @convention(c) (CFDictionary, @convention(block) (CFDictionary) -> Int32) -> Void

    let copyChannels: CopyChannelsInGroup
    let createSubscription: CreateSubscription
    let createSamples: CreateSamples
    let createDelta: CreateSamplesDelta
    let channelName: GetChannelName
    let iterate: IterateFn
    private let handle: UnsafeMutableRawPointer

    init?() {
        guard let h = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW),
              let copyChannels = Self.lookup(h, "IOReportCopyChannelsInGroup", CopyChannelsInGroup.self),
              let createSubscription = Self.lookup(h, "IOReportCreateSubscription", CreateSubscription.self),
              let createSamples = Self.lookup(h, "IOReportCreateSamples", CreateSamples.self),
              let createDelta = Self.lookup(h, "IOReportCreateSamplesDelta", CreateSamplesDelta.self),
              let channelName = Self.lookup(h, "IOReportChannelGetChannelName", GetChannelName.self),
              let iterate = Self.lookup(h, "IOReportIterate", IterateFn.self)
        else { return nil }
        handle = h
        self.copyChannels = copyChannels
        self.createSubscription = createSubscription
        self.createSamples = createSamples
        self.createDelta = createDelta
        self.channelName = channelName
        self.iterate = iterate
    }

    /// A symbol beyond the common ones, or nil when this macOS no longer has it.
    func symbol<T>(_ name: String, as type: T.Type) -> T? { Self.lookup(handle, name, type) }

    private static func lookup<T>(_ handle: UnsafeMutableRawPointer, _ name: String, _ type: T.Type) -> T? {
        guard let p = dlsym(handle, name) else { return nil }
        return unsafeBitCast(p, to: T.self)
    }
}
