import CoreGraphics
import Foundation
import LadCore
import Synchronization

/// Reads the fingers from the trackpad. There is no public way to see them outside of one's own windows; this is the library that
/// macOS itself uses, and only positions come from it. Nothing is stored.
///
/// The fingers come on a thread of the library and the clicks on one of ours, so what they share is behind a lock.
final class TouchReader: Sendable {
    static let shared = TouchReader()

    private struct Shared {
        var pad = Trackpad()
        var waiting: [Trackpad.Event] = []
        var isOn = false
        var hidesClick = false
        /// Where the pointer was when the first finger came down, and whether it is kept there.
        var anchor = CGPoint.zero, isHeld = false
        var hasFingers = false, seenAt = 0.0
        /// The settings draw the fingers.
        var isShown = false, shown: [Finger]?
    }

    private let shared = Mutex(Shared())
    private typealias Frame = @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32

    @MainActor private var list: CFArray?
    @MainActor private var gate: CFMachPort?
    @MainActor var onEvents: ([Trackpad.Event]) -> Void = { _ in }
    @MainActor var onFingers: ([Finger]) -> Void = { _ in }

    private static let library = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW)
    private static func call<Function>(_ name: String, _ type: Function.Type) -> Function? { dlsym(library, name).map { unsafeBitCast($0, to: type) } }

    @MainActor func start(edges: Set<PadEdge>, corners: Set<Corner>, touches: Int, zones: PadZones) {
        shared.withLock {
            $0.pad = Trackpad()
            ($0.pad.edges, $0.pad.corners, $0.isOn) = (edges, corners, true)
            ($0.pad.touches, $0.pad.zones) = (touches, zones)
        }
        connect()
        openGate()
    }

    /// While the zones are dragged in the settings: the trackpad stays connected.
    @MainActor func set(_ zones: PadZones) { shared.withLock { $0.pad.zones = zones } }

    @MainActor func show(_ isShown: Bool) { shared.withLock { $0.isShown = isShown } }

    @MainActor func stop() {
        shared.withLock { $0.isOn = false }
        disconnect()
        if let gate { CGEvent.tapEnable(tap: gate, enable: false) }
    }

    /// After sleep, and when a trackpad comes or goes, the old connections are dead.
    @MainActor func connect() {
        disconnect()
        guard let all = Self.call("MTDeviceCreateList", (@convention(c) () -> Unmanaged<CFArray>?).self)?()?.takeRetainedValue() else { return }
        list = all
        for index in 0..<CFArrayGetCount(all) {
            guard let device = CFArrayGetValueAtIndex(all, index).map({ UnsafeMutableRawPointer(mutating: $0) }), Self.isTrackpad(device) else { continue }
            Self.call("MTRegisterContactFrameCallback", (@convention(c) (UnsafeMutableRawPointer, Frame) -> Void).self)?(device, Self.frame)
            _ = Self.call("MTDeviceStart", (@convention(c) (UnsafeMutableRawPointer, Int32) -> Int32).self)?(device, 0)
        }
    }

    @MainActor private func disconnect() {
        letGo()
        guard let list else { return }
        for index in 0..<CFArrayGetCount(list) {
            guard let device = CFArrayGetValueAtIndex(list, index).map({ UnsafeMutableRawPointer(mutating: $0) }), Self.isTrackpad(device) else { continue }
            Self.call("MTUnregisterContactFrameCallback", (@convention(c) (UnsafeMutableRawPointer, Frame) -> Void).self)?(device, Self.frame)
            _ = Self.call("MTDeviceStop", (@convention(c) (UnsafeMutableRawPointer) -> Int32).self)?(device)
        }
        self.list = nil
    }

    /// The Touch Bar and the Magic Mouse are in the same list: the one is very low, the other is higher than wide.
    private static func isTrackpad(_ device: UnsafeMutableRawPointer) -> Bool {
        var width: Int32 = 0, height: Int32 = 0
        _ = call("MTDeviceGetSensorSurfaceDimensions", (@convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32).self)?(device, &width, &height)
        return height > 3000 && width > height
    }

    /// One finger takes 96 bytes: at 16 its number, at 20 what it does (4 and 5 are touching), at 32 and 36 its place.
    private static let frame: Frame = { _, data, count, _, _ in
        var fingers: [Finger] = []
        if let data {
            for index in 0..<Int(count) {
                let one = data + index * 96, state = one.load(fromByteOffset: 20, as: Int32.self)
                guard state == 4 || state == 5 else { continue }
                fingers.append(Finger(id: Int(one.load(fromByteOffset: 16, as: Int32.self)), x: Double(one.load(fromByteOffset: 32, as: Float.self)), y: Double(one.load(fromByteOffset: 36, as: Float.self))))
            }
        }
        TouchReader.shared.take(fingers)
        return 0
    }

    func take(_ fingers: [Finger]) {
        let isPressed = !fingers.isEmpty && CGEventSource.buttonState(.combinedSessionState, button: .left)
        let (isFirst, isShown) = shared.withLock { shared in
            guard shared.isOn else { return (false, false) }
            let now = ProcessInfo.processInfo.systemUptime
            if !shared.hasFingers, !fingers.isEmpty { shared.anchor = CGEvent(source: nil)?.location ?? .zero }
            (shared.hasFingers, shared.seenAt) = (!fingers.isEmpty, now)
            let new = shared.pad.look(fingers, isPressed: isPressed, now: now).filter {
                Trackpad.isMeant($0, sinceKey: CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown))
            }
            hold(&shared)
            let wasEmpty = shared.waiting.isEmpty
            for event in new {
                // While the main thread is busy the steps become one.
                if case .slide(let edge, let step) = event, case .slide(edge, let before) = shared.waiting.last { shared.waiting[shared.waiting.count - 1] = .slide(edge, before + step) } else { shared.waiting.append(event) }
            }
            defer { if shared.isShown { shared.shown = fingers } }
            return (wasEmpty && !new.isEmpty, shared.isShown && shared.shown == nil)
        }
        if isShown { DispatchQueue.main.async { MainActor.assumeIsolated { if let fingers = self.shared.withLock({ let now = $0.shown; $0.shown = nil; return now }) { self.onFingers(fingers) } } } }
        if isFirst { DispatchQueue.main.async { MainActor.assumeIsolated { self.onEvents(self.shared.withLock { let all = $0.waiting; $0.waiting = []; return all }) } } }
    }

    // MARK: The pointer

    /// macOS may take the finger at the very edge for a resting one and move the pointer with the other. So during a slide the pointer is
    /// cut off from the trackpad, and what it has already gone is taken back. This needs no permission.
    private func hold(_ shared: inout Shared) {
        let holds = shared.pad.holdsPointer
        if holds != shared.isHeld {
            shared.isHeld = holds
            CGAssociateMouseAndMouseCursorPosition(holds ? 0 : 1)
            if holds { watch() }
        }
        guard holds, let place = CGEvent(source: nil)?.location, hypot(place.x - shared.anchor.x, place.y - shared.anchor.y) > 0.5 else { return }
        CGWarpMouseCursorPosition(shared.anchor)
    }

    /// A trackpad that is switched off in the middle of a slide never tells that the fingers are gone, and the pointer would stay stuck.
    private func watch() {
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
            let (isHeld, isLost) = self.shared.withLock { ($0.isHeld, ProcessInfo.processInfo.systemUptime - $0.seenAt > 3) }
            guard isHeld else { return }
            if isLost { self.take([]) } else { self.watch() }
        }
    }

    private func letGo() {
        shared.withLock { shared in
            guard shared.isHeld else { return }
            shared.isHeld = false
            CGAssociateMouseAndMouseCursorPosition(1)
        }
    }

    // MARK: What the windows must not get

    /// Works only with the permission; without it the gestures work too, but the page under the pointer scrolls along.
    @MainActor func openGate() {
        if let gate { return CGEvent.tapEnable(tap: gate, enable: true) }
        guard Permission.toControl else { return }
        let kinds: [CGEventType] = [.scrollWheel, .leftMouseDown, .leftMouseUp]
        let mask = kinds.reduce(CGEventMask(0)) { $0 | 1 << CGEventMask($1.rawValue) }
        guard let gate = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, kind, event, _ in
            TouchReader.shared.passes(kind, event) ? Unmanaged.passUnretained(event) : nil
        }, userInfo: nil) else { return }
        self.gate = gate
        let port = UncheckedPort(port: gate)
        // A thread of its own: whatever the panel is busy with, the pointer never waits for it.
        let thread = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, port.port, 0), .commonModes)
            CFRunLoopRun()
        }
        thread.name = "Trackpad gate"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    private struct UncheckedPort: @unchecked Sendable { let port: CFMachPort }

    private func passes(_ kind: CGEventType, _ event: CGEvent) -> Bool {
        if kind == .tapDisabledByTimeout {
            DispatchQueue.main.async { MainActor.assumeIsolated { if self.shared.withLock({ $0.isOn }) { self.openGate() } } }
            return true
        }
        return shared.withLock { shared in
            guard shared.isOn else { return true }
            switch kind {
            // The wheel of a mouse has steps and no phases; it is never held back.
            case .scrollWheel: return !(shared.pad.takesScroll && event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0)
            case .leftMouseDown:
                shared.hidesClick = shared.pad.takesClick(now: ProcessInfo.processInfo.systemUptime)
                return !shared.hidesClick
            case .leftMouseUp:
                defer { shared.hidesClick = false }
                return !shared.hidesClick
            default: return true
            }
        }
    }
}
