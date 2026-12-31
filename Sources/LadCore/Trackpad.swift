import Foundation

/// One finger on the trackpad. The left bottom corner is 0, 0 and the right top one is 1, 1.
public struct Finger: Equatable, Sendable {
    public var id: Int, x: Double, y: Double
    public init(id: Int, x: Double, y: Double) { (self.id, self.x, self.y) = (id, x, y) }
}

public enum PadEdge: String, Codable, CaseIterable, Sendable {
    case left, right, top, bottom
    public var isSide: Bool { self == .left || self == .right }
}

public enum Corner: String, Codable, CaseIterable, Sendable, Identifiable {
    case topLeft, topRight, bottomLeft, bottomRight
    public var id: Self { self }
}

public enum CornerAction: String, Codable, CaseIterable, Sendable, Identifiable {
    case nothing, playPause, nextTrack, previousTrack, likeTrack, muteSound, muteMicrophone, screenOff, nextOutput

    public var id: Self { self }

    public var title: String {
        switch self {
        case .nothing: t("Нічого", "Nothing")
        case .playPause: t("Грати або пауза", "Play or pause")
        case .nextTrack: t("Наступний трек", "Next track")
        case .previousTrack: t("Попередній трек", "Previous track")
        case .likeTrack: t("Подобається", "Like the track")
        case .muteSound: t("Вимкнути звук", "Mute the sound")
        case .muteMicrophone: t("Вимкнути мікрофон", "Mute the microphone")
        case .screenOff: t("Погасити екран", "Screen dark")
        case .nextOutput: t("Наступний вивід", "Next output")
        }
    }

    /// The microphone is not here: a tap by accident would switch it off for hours, and nobody would notice before the next call.
    public static let usual: [Corner: CornerAction] = [.topLeft: .playPause, .topRight: .screenOff, .bottomLeft: .nothing, .bottomRight: .nextTrack]
}

/// How far each edge reaches into the trackpad: the left and the right one as shares of its width, the top and the bottom one of its height.
public struct PadZones: Codable, Equatable, Sendable {
    private var left: Double, right: Double, top: Double, bottom: Double
    public init(side: Double, level: Double) { (left, right, top, bottom) = (side, side, level, level) }

    /// One finger is also what moves the pointer, so its zones are narrow.
    public static func usual(touches: Int) -> PadZones { touches == 1 ? .init(side: 0.06, level: 0.08) : .init(side: 0.10, level: 0.19) }

    /// A zone never disappears and never takes the middle.
    public subscript(edge: PadEdge) -> Double {
        get {
            switch edge { case .left: left; case .right: right; case .top: top; case .bottom: bottom }
        }
        set {
            let new = edge.isSide ? min(0.30, max(0.04, newValue)) : min(0.35, max(0.06, newValue))
            switch edge { case .left: left = new; case .right: right = new; case .top: top = new; case .bottom: bottom = new }
        }
    }

    private enum Key: String, CodingKey { case left, right, top, bottom, side, level }

    public init(from decoder: any Decoder) throws {
        let saved = try decoder.container(keyedBy: Key.self)
        func read(_ key: Key, before: Key) throws -> Double { try saved.decodeIfPresent(Double.self, forKey: key) ?? saved.decode(Double.self, forKey: before) }
        // Opposite edges used to share one size, and the top grew along with the bottom: it goes back to the usual.
        try (left, right, bottom) = (read(.left, before: .side), read(.right, before: .side), read(.bottom, before: .level))
        top = try saved.decodeIfPresent(Double.self, forKey: .top) ?? min(bottom, Self.usual(touches: 2).top)
    }

    public func encode(to encoder: any Encoder) throws {
        var saved = encoder.container(keyedBy: Key.self)
        for (key, value) in [(Key.left, left), (.right, right), (.top, top), (.bottom, bottom)] { try saved.encode(value, forKey: key) }
    }
}

/// Tells the slides along the edges and the double taps in the corners from everything else that fingers do.
///
/// A slide is two fingers that both come down at the edge, or one if the person prefers that. What begins in the middle never becomes one.
public struct Trackpad: Sendable {
    public enum Event: Equatable, Sendable {
        /// How far the fingers have gone since the last time, as a share of the trackpad: up and right are positive.
        case slide(PadEdge, Double)
        case slideEnded(PadEdge)
        case tapped(Corner)
    }

    /// Next to the keyboard the palms touch the corners by themselves, so right after a key a tap there means nothing.
    public static func isMeant(_ event: Event, sinceKey: TimeInterval) -> Bool {
        if case .tapped = event { sinceKey > 1 } else { true }
    }

    private enum Pair: Equatable { case none, watching, sliding(PadEdge), other }

    /// Of two fingers the outer one has to be in the zone, and the inner one not further from it than this.
    static let beside = 0.22
    static let corner = (width: 0.16, height: 0.22)
    /// The trackpad is wider than it is high.
    static let shape = 1.6
    static let quickly = 0.25, again = 0.45

    public var edges: Set<PadEdge> = [], corners: Set<Corner> = []
    /// How many fingers make a slide, and where.
    public var touches = 2, zones = PadZones.usual(touches: 2)

    private var landed: [Int: (finger: Finger, at: TimeInterval)] = [:]
    private var pair = Pair.none
    private var isDirty = false
    private var before = (x: 0.0, y: 0.0)
    private var tapping: Corner?
    private var tapped: (corner: Corner, at: TimeInterval)?
    private var cornerTapAt = -Double.infinity

    public init() {}

    /// The page under the pointer must not scroll along. This holds until the next touch, because scrolling goes on by itself for a while.
    public private(set) var takesScroll = false

    /// The pointer has to stand still. With one finger only from the moment when it is clear that this is a slide.
    public var holdsPointer: Bool {
        switch pair {
        case .sliding: true
        case .watching: touches == 2
        case .none, .other: false
        }
    }

    /// macOS makes a click of a tap. In a corner that has a meaning of its own it must not reach the window under the pointer.
    /// A real press comes while the finger is still down, so it stays a click.
    public func takesClick(now: TimeInterval) -> Bool { landed.isEmpty && now - cornerTapAt < 0.4 }

    public mutating func look(_ fingers: [Finger], isPressed: Bool = false, now: TimeInterval) -> [Event] {
        var events: [Event] = []
        let there = Set(fingers.map(\.id)), gone = landed.keys.filter { !there.contains($0) }
        if landed.isEmpty, !fingers.isEmpty { (isDirty, takesScroll, pair, tapping) = (false, false, .none, nil) }

        // A tap: one finger alone, quickly, in one place.
        if let corner = tapping, let id = gone.first, let start = landed[id] {
            tapping = nil
            if fingers.isEmpty, now - start.at <= Self.quickly {
                cornerTapAt = now
                if let tapped, tapped.corner == corner, now - tapped.at <= Self.again {
                    events.append(.tapped(corner))
                    self.tapped = nil
                } else { tapped = (corner, now) }
            }
        }
        for id in gone { landed[id] = nil }
        for finger in fingers where landed[finger.id] == nil { landed[finger.id] = (finger, now) }

        if fingers.count == 1, !isDirty, let finger = fingers.first, let start = landed[finger.id] {
            if start.at == now { tapping = corner(of: finger) }
            if Self.way(start.finger, finger) > 0.035 { tapping = nil }
            if tapping == nil, corner(of: start.finger) == nil { tapped = nil }
        }
        if fingers.count > 1 { (tapping, tapped) = (nil, nil) }
        // Something is dragged, or the corner was really pressed.
        if isPressed, !fingers.isEmpty {
            tapping = nil
            if case .sliding = pair {} else { (pair, isDirty, takesScroll) = (.other, true, false) }
        }

        guard fingers.count == touches else {
            if case .sliding(let edge) = pair { events.append(.slideEnded(edge)) }
            // A third finger, or one that comes back, does not start anything new.
            if pair != .none || fingers.count > touches { (pair, isDirty) = (.other, true) }
            if fingers.count > touches { takesScroll = false }
            return events
        }
        let middle = Self.middle(fingers)
        let starts = fingers.compactMap { landed[$0.id]?.finger }
        let start = Self.middle(starts)
        switch pair {
        case .none:
            let isNear = side(of: starts) != nil || level(of: starts) != nil
            pair = isNear && !isDirty ? .watching : .other
            takesScroll = pair == .watching && touches == 2
        case .watching:
            let across = (middle.x - start.x) * Self.shape, up = middle.y - start.y
            if abs(up) > 0.03, abs(up) > abs(across) * 1.5, let side = side(of: starts) {
                pair = .sliding(side)
                before = middle
            } else if abs(across) > 0.03, abs(across) > abs(up) * 1.5, let level = level(of: starts) {
                pair = .sliding(level)
                before = middle
            } else if max(abs(across), abs(up)) > 0.08 { (pair, takesScroll) = (.other, false) }
        case .sliding(let edge):
            let step = edge == .top || edge == .bottom ? middle.x - before.x : middle.y - before.y
            before = middle
            if step != 0 { events.append(.slide(edge, step)) }
        case .other: break
        }
        return events
    }

    private func side(of starts: [Finger]) -> PadEdge? {
        let xs = starts.map(\.x), least = xs.min() ?? 0.5, most = xs.max() ?? 0.5
        if edges.contains(.left), least < zones[.left], most < zones[.left] + Self.beside { return .left }
        if edges.contains(.right), most > 1 - zones[.right], least > 1 - zones[.right] - Self.beside { return .right }
        return nil
    }

    private func level(of starts: [Finger]) -> PadEdge? {
        if edges.contains(.top), starts.allSatisfy({ $0.y > 1 - zones[.top] }) { return .top }
        if edges.contains(.bottom), starts.allSatisfy({ $0.y < zones[.bottom] }) { return .bottom }
        return nil
    }

    private func corner(of finger: Finger) -> Corner? {
        let isLeft = finger.x < Self.corner.width, isRight = finger.x > 1 - Self.corner.width
        let isLow = finger.y < Self.corner.height, isHigh = finger.y > 1 - Self.corner.height
        guard isLeft || isRight, isLow || isHigh else { return nil }
        let corner: Corner = isHigh ? (isLeft ? .topLeft : .topRight) : (isLeft ? .bottomLeft : .bottomRight)
        return corners.contains(corner) ? corner : nil
    }

    private static func middle(_ fingers: [Finger]) -> (x: Double, y: Double) {
        let count = Double(max(1, fingers.count))
        return (fingers.reduce(0) { $0 + $1.x } / count, fingers.reduce(0) { $0 + $1.y } / count)
    }

    private static func way(_ a: Finger, _ b: Finger) -> Double { hypot((a.x - b.x) * shape, a.y - b.y) }
}
