import AudioToolbox
import CoreAudio
import Foundation

/// The few questions this app asks Core Audio.
enum Audio {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ element: AudioObjectPropertyElement = 0) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    static func get<Value>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ start: Value) -> Value? {
        var address = address, value = start, size = UInt32(MemoryLayout<Value>.size)
        return withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) } == noErr ? value : nil
    }

    static func set<Value>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ value: Value) -> Bool {
        var address = address, value = value
        return withUnsafePointer(to: &value) { AudioObjectSetPropertyData(object, &address, 0, nil, UInt32(MemoryLayout<Value>.size), $0) } == noErr
    }

    static func list(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var address = address(selector, scope), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    static func text(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector), value: Unmanaged<CFString>?, size = UInt32(MemoryLayout<CFString?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    static func flag(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> Bool { get(object, address(selector), UInt32(0)) == 1 }

    // MARK: The output

    struct Device: Identifiable, Equatable {
        let id: AudioObjectID, uid: String, name: String, transport: UInt32

        var isBluetooth: Bool { transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE }
        var isBuiltIn: Bool { transport == kAudioDeviceTransportTypeBuiltIn }

        var symbol: String {
            switch transport {
            case kAudioDeviceTransportTypeBuiltIn: "laptopcomputer"
            case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: "headphones"
            case kAudioDeviceTransportTypeDisplayPort, kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeThunderbolt: "display"
            case kAudioDeviceTransportTypeAirPlay: "airplayaudio"
            case kAudioDeviceTransportTypeContinuityCaptureWired, kAudioDeviceTransportTypeContinuityCaptureWireless: "iphone"
            default: "hifispeaker"
            }
        }
    }

    private static func current(_ isInput: Bool) -> AudioObjectPropertyAddress { address(isInput ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice) }
    static func side(_ isInput: Bool) -> AudioObjectPropertyScope { isInput ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput }

    static var output: AudioObjectID { Audio.get(system, current(false), AudioObjectID(0)) ?? 0 }
    static var input: AudioObjectID { Audio.get(system, current(true), AudioObjectID(0)) ?? 0 }

    static func devices(isInput: Bool) -> [Device] {
        list(system, kAudioHardwarePropertyDevices).compactMap { id in
            guard !list(id, kAudioDevicePropertyStreams, side(isInput)).isEmpty,
                  let uid = text(id, kAudioDevicePropertyDeviceUID), !uid.hasPrefix(Tap.prefix), let name = text(id, kAudioObjectPropertyName),
                  get(id, address(kAudioDevicePropertyDeviceCanBeDefaultDevice, side(isInput)), UInt32(1)) != 0 else { return nil }
            return Device(id: id, uid: uid, name: name.replacing(#/\s+/#, with: " "), transport: get(id, address(kAudioDevicePropertyTransportType), UInt32(0)) ?? 0)
        }
    }

    /// How many channels each stream of the output has.
    static func widths(_ device: AudioObjectID) -> [Int] {
        var address = address(kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeOutput), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        let room = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { room.deallocate() }
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, room) == noErr else { return [] }
        return UnsafeMutableAudioBufferListPointer(room.assumingMemoryBound(to: AudioBufferList.self)).map { Int($0.mNumberChannels) }
    }

    // MARK: Several outputs together

    private static let together = Tap.prefix + "together."

    /// One device for macOS that repeats the sound on all of these. The first one keeps the time.
    static func join(_ devices: [Device]) -> AudioObjectID? {
        guard let first = devices.first else { return nil }
        let whole: [String: Any] = [
            kAudioAggregateDeviceNameKey: devices.map(\.name).joined(separator: " + "), kAudioAggregateDeviceUIDKey: together + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: first.uid, kAudioAggregateDeviceIsStackedKey: true,
            kAudioAggregateDeviceSubDeviceListKey: devices.map { [kAudioSubDeviceUIDKey: $0.uid, kAudioSubDeviceDriftCompensationKey: $0 != first] as [String: Any] },
        ]
        var id = AudioObjectID(0)
        return AudioHardwareCreateAggregateDevice(whole as CFDictionary, &id) == noErr ? id : nil
    }

    static func part(_ id: AudioObjectID) { AudioHardwareDestroyAggregateDevice(id) }

    /// What a copy of the app that has crashed left behind.
    static func partLeftovers() {
        for id in list(system, kAudioHardwarePropertyDevices) where text(id, kAudioDevicePropertyDeviceUID)?.hasPrefix(together) == true { part(id) }
    }

    static func rate(_ device: AudioObjectID) -> Double { get(device, address(kAudioDevicePropertyNominalSampleRate), Float64(0)) ?? 48_000 }

    static func choose(_ device: AudioObjectID, isInput: Bool = false) { _ = set(system, current(isInput), device) }

    /// The same volume that the keys of the keyboard change. `nil` when the device has none, like many monitors.
    static func volumeAddress(_ isInput: Bool) -> AudioObjectPropertyAddress { address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, side(isInput)) }
    static func muteAddress(_ isInput: Bool) -> AudioObjectPropertyAddress { address(kAudioDevicePropertyMute, side(isInput)) }

    static func volume(_ device: AudioObjectID, isInput: Bool = false) -> Double? { get(device, volumeAddress(isInput), Float32(0)).map(Double.init) }
    static func setVolume(_ device: AudioObjectID, _ value: Double, isInput: Bool = false) { _ = set(device, volumeAddress(isInput), Float32(min(1, max(0, value)))) }
    static func isMuted(_ device: AudioObjectID, isInput: Bool = false) -> Bool { get(device, muteAddress(isInput), UInt32(0)) == 1 }
    static func setMuted(_ device: AudioObjectID, _ value: Bool, isInput: Bool = false) { _ = set(device, muteAddress(isInput), UInt32(value ? 1 : 0)) }

    // MARK: Changes

    /// Calls back on the main queue until it is let go.
    final class Watch {
        private let object: AudioObjectID
        private var address: AudioObjectPropertyAddress
        private let block: AudioObjectPropertyListenerBlock

        init(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ act: @escaping @MainActor () -> Void) {
            (self.object, self.address) = (object, address)
            block = { _, _ in MainActor.assumeIsolated { act() } }
            AudioObjectAddPropertyListenerBlock(object, &self.address, .main, block)
        }

        deinit { AudioObjectRemovePropertyListenerBlock(object, &address, .main, block) }
    }
}
