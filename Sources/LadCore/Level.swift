import Foundation

/// The place of a fader, 0…1, and whether the source is muted.
public struct Level: Codable, Equatable, Sendable {
    public var place: Double
    public var isMuted: Bool

    public init(place: Double = 1, isMuted: Bool = false) { (self.place, self.isMuted) = (place, isMuted) }

    /// Untouched sound goes its usual way, past this app.
    public var isUntouched: Bool { !isMuted && place >= 0.995 }

    /// The ear hears ratios, so half of the fader has to be much less than half of the amplitude: here −12 dB.
    public var gain: Float {
        let place = min(1, max(0, place))
        return isMuted ? 0 : Float(place * place)
    }
}
