import Foundation

/// The order of the devices, the best one first. It also remembers those that are away now.
public struct Ranking: Codable, Equatable, Sendable {
    public private(set) var uids: [String]

    public init(_ uids: [String] = []) { self.uids = uids }

    /// A device that nobody has placed yet goes to the end, so it takes nothing away from the others.
    public mutating func meet(_ new: [String]) { for uid in new where !uids.contains(uid) { uids.append(uid) } }

    /// The first one goes to the place of the second.
    public mutating func move(_ uid: String, to other: String) {
        guard uid != other, let from = uids.firstIndex(of: uid), let place = uids.firstIndex(of: other) else { return }
        uids.remove(at: from)
        uids.insert(uid, at: place)
    }

    public func sorted<Item>(_ items: [Item], by uid: (Item) -> String) -> [Item] {
        items.enumerated().sorted { a, b in
            let first = uids.firstIndex(of: uid(a.element)) ?? .max, second = uids.firstIndex(of: uid(b.element)) ?? .max
            return first == second ? a.offset < b.offset : first < second
        }
        .map(\.element)
    }
}

/// The sound goes to the best device that is there. What the person chooses holds until a device comes or goes.
public struct AutoSwitch: Sendable {
    /// macOS moves the sound to a new device by itself within this time, and then it is moved once more.
    public static let window: TimeInterval = 8

    private var known: Set<String>?
    private var changedAt = Date.distantPast
    private var isByHand = false

    public init() {}

    public mutating func choseByHand() { isByHand = true }

    /// `best` has the devices that are there, in their order. The answer is the one to go to.
    public mutating func look(_ best: [String], current: String?, isOn: Bool, now: Date = Date()) -> String? {
        let there = Set(best)
        if known != there {
            // What is there at the start is no news.
            if known != nil { (changedAt, isByHand) = (now, false) }
            known = there
        }
        guard isOn, !isByHand, now.timeIntervalSince(changedAt) <= Self.window, let first = best.first, first != current else { return nil }
        return first
    }
}
