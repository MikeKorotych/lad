import Foundation

/// A speaker or a headset that has just been connected takes the microphone too, and then the others on a call hear badly.
///
/// The microphone goes back only when macOS has moved it by itself, right after the device came. What the person chooses stays.
public struct MicGuard: Sendable {
    public struct Mic: Equatable, Sendable {
        public var uid: String, isBluetooth: Bool, isBuiltIn: Bool
        public init(uid: String, isBluetooth: Bool, isBuiltIn: Bool) { (self.uid, self.isBluetooth, self.isBuiltIn) = (uid, isBluetooth, isBuiltIn) }
    }

    /// macOS changes the microphone within this time after the device came.
    public static let window: TimeInterval = 8

    private var cameAt: [String: Date] = [:]
    /// The one that was in use before.
    public private(set) var last: String?

    public init() {}

    /// What is there at the start is no news.
    public mutating func start(_ mics: [Mic], current: String?) {
        cameAt = Dictionary(mics.map { ($0.uid, .distantPast) }, uniquingKeysWith: { a, _ in a })
        last = current
    }

    /// Call it for every change; the answer is the microphone to go back to.
    public mutating func look(_ mics: [Mic], current: String?, isOn: Bool, byPerson: Bool = false, now: Date = Date()) -> String? {
        let there = Set(mics.map(\.uid))
        cameAt = cameAt.filter { there.contains($0.key) }
        for mic in mics where cameAt[mic.uid] == nil { cameAt[mic.uid] = now }
        guard let current, current != last else { return nil }
        let before = last
        last = current
        guard isOn, !byPerson, let mic = mics.first(where: { $0.uid == current }), mic.isBluetooth, now.timeIntervalSince(cameAt[current] ?? .distantPast) <= Self.window else { return nil }
        let back = mics.first { $0.uid == before } ?? mics.first(where: \.isBuiltIn)
        guard let back, back.uid != current else { return nil }
        last = back.uid
        return back.uid
    }
}
