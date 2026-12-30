/// Turns the way along the bottom edge into presses of the app switcher.
///
/// A short flick to either side only opens it, and that is the app from before. After that every step of the way is one app.
public struct AppSteps: Sendable {
    public enum Press: Equatable, Sendable { case open, next, back }

    static let first = 0.05, each = 0.06
    public private(set) var isOpen = false
    private var way = 0.0

    public init() {}

    public mutating func move(_ step: Double) -> [Press] {
        way += step
        var presses: [Press] = []
        if !isOpen {
            guard abs(way) >= Self.first else { return [] }
            (isOpen, way) = (true, 0)
            return [.open]
        }
        // What is left over stays, so a finger that trembles between two apps does not jump there and back.
        while way >= Self.each { way -= Self.each; presses.append(.next) }
        while way <= -Self.each { way += Self.each; presses.append(.back) }
        return presses
    }
}
