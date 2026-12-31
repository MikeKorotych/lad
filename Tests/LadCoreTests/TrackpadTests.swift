import Foundation
import Testing
@testable import LadCore

private struct Hand {
    var pad = Trackpad(), now = 0.0, events: [Trackpad.Event] = []
    init(edges: Set<PadEdge> = [.left, .right, .top, .bottom]) { (pad.edges, pad.corners) = (edges, Set(Corner.allCases)) }

    mutating func touch(_ fingers: [(Double, Double)]) {
        events += pad.look(fingers.enumerated().map { Finger(id: $0.offset, x: $0.element.0, y: $0.element.1) }, now: now)
        now += 0.01
    }
    mutating func two(from: (Double, Double), by way: (Double, Double), gap: Double = 0.15) {
        for step in 0...20 {
            let share = Double(step) / 20, x = from.0 + way.0 * share, y = from.1 + way.1 * share
            touch([(x, y), (x + gap, y)])
        }
    }
    mutating func tap(_ x: Double, _ y: Double, frames: Int = 6) {
        for _ in 0..<frames { touch([(x, y)]) }
        touch([])
    }
    var way: Double { events.reduce(0) { if case .slide(_, let step) = $1 { $0 + step } else { $0 } } }
}

@Test func slideAlongTheEdges() {
    var left = Hand()
    left.two(from: (0.05, 0.2), by: (0.01, 0.5))
    #expect(left.pad.takesScroll && left.way > 0.4 && left.way < 0.5)
    #expect(left.events.allSatisfy { if case .slide(.left, _) = $0 { true } else { false } })
    left.touch([(0.06, 0.7)])
    #expect(left.events.last == .slideEnded(.left))
    // The page would go on scrolling by itself: that is taken too, until the next touch.
    left.touch([])
    #expect(left.pad.takesScroll)
    left.touch([(0.5, 0.5)])
    #expect(!left.pad.takesScroll)

    var right = Hand()
    right.two(from: (0.80, 0.8), by: (0, -0.4))
    #expect(right.way < -0.3 && right.events.first.map { if case .slide(.right, _) = $0 { true } else { false } } == true)

    var top = Hand()
    top.two(from: (0.4, 0.9), by: (0.3, 0))
    #expect(top.way > 0.2 && top.events.first.map { if case .slide(.top, _) = $0 { true } else { false } } == true)
}

@Test func bottomEdgeSwitchesApps() {
    var hand = Hand()
    hand.two(from: (0.4, 0.08), by: (0.3, 0.02))
    #expect(hand.way > 0.2 && hand.pad.takesScroll && hand.events.allSatisfy { if case .slide(.bottom, _) = $0 { true } else { false } })
    hand.touch([])
    #expect(hand.events.last == .slideEnded(.bottom))
    // The thumb rests below while another finger works above, and scrolling up that starts low.
    var thumb = Hand()
    for step in 0..<20 { thumb.touch([(0.4, 0.05), (0.4 + Double(step) * 0.02, 0.5)]) }
    #expect(thumb.events.isEmpty && !thumb.pad.takesScroll)
    var up = Hand()
    up.two(from: (0.4, 0.08), by: (0, 0.5))
    #expect(up.events.isEmpty && !up.pad.takesScroll)

    var flick = AppSteps()
    #expect(flick.move(-0.03) == [] && !flick.isOpen && flick.move(-0.03) == [.open])
    var steps = AppSteps()
    #expect(steps.move(0.06) == [.open] && steps.move(0.13) == [.next, .next] && steps.move(-0.05) == [] && steps.move(-0.03) == [.back])
}

@Test func usualGesturesStayUsual() {
    // Scrolling in the middle, scrolling that only drifts to the edge, a swipe back that starts at the edge.
    for (from, way) in [((0.4, 0.2), (0.0, 0.6)), ((0.3, 0.2), (-0.28, 0.3)), ((0.04, 0.4), (0.5, 0.0))] {
        var hand = Hand()
        hand.two(from: from, by: way)
        #expect(hand.events.isEmpty && !hand.pad.takesScroll, "\(from) \(way)")
    }
    // Two fingers far from each other at both edges, and three fingers.
    var wide = Hand()
    wide.two(from: (0.05, 0.2), by: (0, 0.5), gap: 0.85)
    #expect(wide.events.isEmpty)
    var three = Hand()
    for step in 0..<20 { three.touch([(0.05, 0.2 + Double(step) * 0.02), (0.15, 0.2 + Double(step) * 0.02), (0.25, 0.2 + Double(step) * 0.02)]) }
    #expect(three.events.isEmpty && !three.pad.takesScroll)
    // An edge that is switched off.
    var off = Hand(edges: [])
    off.two(from: (0.05, 0.2), by: (0, 0.5))
    #expect(off.events.isEmpty && !off.pad.takesScroll)
}

@Test func doubleTapInCorners() {
    for (corner, x, y) in [(Corner.topLeft, 0.05, 0.95), (.topRight, 0.95, 0.95), (.bottomLeft, 0.05, 0.05), (.bottomRight, 0.95, 0.05)] {
        var hand = Hand()
        hand.tap(x, y)
        #expect(hand.events.isEmpty && hand.pad.takesClick(now: hand.now))
        hand.now += 0.1
        hand.tap(x, y)
        #expect(hand.events == [.tapped(corner)])
        // The third tap is the first of the next two.
        hand.tap(x, y)
        #expect(hand.events.count == 1)
    }
    var slow = Hand()
    slow.tap(0.05, 0.95); slow.now += 0.6; slow.tap(0.05, 0.95)
    #expect(slow.events.isEmpty)
    var long = Hand()
    long.tap(0.05, 0.95, frames: 40); long.tap(0.05, 0.95, frames: 40)
    #expect(long.events.isEmpty && !long.pad.takesClick(now: long.now))
    var middle = Hand()
    middle.tap(0.5, 0.5); middle.tap(0.5, 0.5)
    #expect(middle.events.isEmpty && !middle.pad.takesClick(now: middle.now))
    // A press is a click also in a corner: the finger is still there.
    var press = Hand()
    for _ in 0..<5 { press.touch([(0.05, 0.95)]) }
    #expect(!press.pad.takesClick(now: press.now))
    // Moving the pointer out of a corner is no tap.
    var move = Hand()
    for _ in 0..<2 { for step in 0..<10 { move.touch([(0.05 + Double(step) * 0.02, 0.95)]) }; move.touch([]) }
    #expect(move.events.isEmpty)
}

@Test func oneFingerIfThePersonPrefers() {
    func hand(_ from: (Double, Double), _ way: (Double, Double), isPressed: Bool = false) -> Hand {
        var hand = Hand()
        (hand.pad.touches, hand.pad.zones) = (1, .usual(touches: 1))
        for step in 0...20 {
            let share = Double(step) / 20
            hand.events += hand.pad.look([Finger(id: 1, x: from.0 + way.0 * share, y: from.1 + way.1 * share)], isPressed: isPressed, now: hand.now)
            hand.now += 0.01
        }
        return hand
    }
    var left = hand((0.03, 0.2), (0.05, 0.5))
    #expect(left.way > 0.4 && left.pad.holdsPointer && !left.pad.takesScroll)
    left.touch([])
    #expect(left.events.last == .slideEnded(.left) && !left.pad.holdsPointer)
    #expect(hand((0.4, 0.04), (0.3, 0)).way > 0.2)
    // The pointer moves as always from the middle, away from an edge, and while something is dragged.
    for other in [hand((0.12, 0.2), (0, 0.5)), hand((0.03, 0.5), (0.5, 0.02)), hand((0.03, 0.2), (0, 0.5), isPressed: true)] { #expect(other.events.isEmpty && !other.pad.holdsPointer) }
    // Scrolling with two fingers at the edge stays scrolling.
    var two = Hand()
    (two.pad.touches, two.pad.zones) = (1, .usual(touches: 1))
    two.touch([(0.03, 0.2)])
    two.two(from: (0.03, 0.2), by: (0, 0.5))
    #expect(two.events.isEmpty && !two.pad.takesScroll && !two.pad.holdsPointer)
}

@Test func zonesAreAsWideAsChosen() {
    for (side, isSlide) in [(0.10, false), (0.25, true)] {
        var hand = Hand()
        hand.pad.zones[.left] = side
        hand.two(from: (0.18, 0.3), by: (0, 0.4))
        #expect(hand.events.isEmpty != isSlide && hand.pad.holdsPointer == isSlide)
    }
}

@Test func everyEdgeHasItsOwnZone() throws {
    for edge in PadEdge.allCases {
        var zones = PadZones.usual(touches: 2)
        zones[edge] = 0.28
        for other in PadEdge.allCases { #expect(zones[other] == (other == edge ? 0.28 : PadZones.usual(touches: 2)[other])) }
        #expect(try JSONDecoder().decode(PadZones.self, from: JSONEncoder().encode(zones)) == zones)
        // What begins at this depth is a slide only at the edge that was made wide.
        for tried in PadEdge.allCases {
            var hand = Hand()
            hand.pad.zones = zones
            switch tried {
            case .left: hand.two(from: (0.22, 0.4), by: (0, 0.3))
            case .right: hand.two(from: (0.63, 0.4), by: (0, 0.3))
            case .top: hand.two(from: (0.4, 0.75), by: (0.3, 0))
            case .bottom: hand.two(from: (0.4, 0.25), by: (0.3, 0))
            }
            #expect(hand.events.isEmpty == (tried != edge), "\(edge) \(tried)")
        }
    }
    var zones = PadZones.usual(touches: 2)
    (zones[.left], zones[.top]) = (0, 1)
    #expect(zones[.left] == 0.04 && zones[.top] == 0.35)
}

@Test func zonesSavedBeforeAreKept() throws {
    let old = try JSONDecoder().decode(PadZones.self, from: Data(#"{"side":0.15,"level":0.27}"#.utf8))
    #expect(old[.left] == 0.15 && old[.right] == 0.15 && old[.bottom] == 0.27 && old[.top] == 0.19)
}

@Test func nothingSwitchesTheMicrophoneOffByAccident() {
    #expect(!CornerAction.usual.values.contains(.muteMicrophone))
    #expect(!Trackpad.isMeant(.tapped(.bottomLeft), sinceKey: 0.3) && Trackpad.isMeant(.tapped(.bottomLeft), sinceKey: 5))
    #expect(Trackpad.isMeant(.slide(.left, 0.1), sinceKey: 0.3))
}
