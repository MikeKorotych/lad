import Foundation

public enum Format {
    public static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded())) %" }
}

/// Ten bands of the equalizer, in decibels.
public struct Curve: Codable, Equatable, Sendable {
    public static let bands: [Double] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    public static let limit = 12.0
    /// How wide one band is: together ten of them cover the whole range without gaps.
    private static let quality = 1.2

    public var gains: [Double]

    public init(_ gains: [Double] = []) {
        self.gains = (0..<Self.bands.count).map { gains.indices.contains($0) ? min(Self.limit, max(-Self.limit, gains[$0])) : 0 }
    }

    public init(from decoder: any Decoder) throws {
        self.init(try decoder.container(keyedBy: CodingKeys.self).decode([Double].self, forKey: .gains))
    }

    public var isFlat: Bool { gains.allSatisfy { abs($0) < 0.05 } }

    /// Five numbers for each band: b0, b1, b2, a1, a2 (the cookbook of Robert Bristow-Johnson).
    public func filters(rate: Double) -> [Double] {
        zip(Self.bands, gains).flatMap { band, gain -> [Double] in
            // Near half of the rate a filter falls apart, and headsets in a call have only 16 or 24 kHz.
            guard abs(gain) >= 0.05, band < rate * 0.45 else { return [1, 0, 0, 0, 0] }
            let a: Double = pow(10, gain / 40), w: Double = 2 * Double.pi * band / rate, alpha: Double = sin(w) / (2 * Self.quality), whole: Double = 1 + alpha / a
            // One by one: the older compiler gives up on all five in one line.
            let first: Double = (1 + alpha * a) / whole, second: Double = -2 * cos(w) / whole
            let third: Double = (1 - alpha * a) / whole, fifth: Double = (1 - alpha / a) / whole
            return [first, second, third, second, fifth]
        }
    }

    /// What the curve really does at a frequency, in decibels.
    public func response(at frequency: Double, rate: Double = 48_000) -> Double {
        Self.response(filters(rate: rate), at: frequency, rate: rate)
    }

    private static func response(_ filters: [Double], at frequency: Double, rate: Double) -> Double {
        let w = 2 * Double.pi * frequency / rate
        func power(_ a: Double, _ b: Double, _ c: Double) -> Double {
            let real = a + b * cos(w) + c * cos(2 * w), other = b * sin(w) + c * sin(2 * w)
            return real * real + other * other
        }
        return stride(from: 0, to: filters.count, by: 5).reduce(0) { sum, at -> Double in
            let above: Double = power(filters[at], filters[at + 1], filters[at + 2]), below: Double = power(1, filters[at + 3], filters[at + 4])
            return sum + 10 * log10(above / below)
        }
    }

    /// Everything is made quieter by as much as the highest point is louder, otherwise loud music would crack.
    public func headroom(rate: Double) -> Double {
        let filters = filters(rate: rate)
        let reach: Double = min(1000, rate * 0.45 / 20)
        let top: Double = (0...160).map { step -> Double in Self.response(filters, at: 20 * pow(reach, Double(step) / 160), rate: rate) }.max() ?? 0
        return pow(10, -max(0, top) / 20)
    }
}

public enum Preset: String, CaseIterable, Identifiable, Sendable {
    case flat, bass, lessBass, voice, bright, rock, electronic, acoustic, evening

    public var id: Self { self }

    public var title: String {
        switch self {
        case .flat: t("Рівно", "Flat")
        case .bass: t("Більше басу", "More bass")
        case .lessBass: t("Менше басу", "Less bass")
        case .voice: t("Голос", "Voice")
        case .bright: t("Дзвінко", "Bright")
        case .rock: t("Рок", "Rock")
        case .electronic: t("Електроніка", "Electronic")
        case .acoustic: t("Акустика", "Acoustic")
        case .evening: t("Тихий вечір", "Quiet evening")
        }
    }

    public var curve: Curve {
        switch self {
        case .flat: Curve()
        case .bass: Curve([6, 5, 4, 2, 0, 0, 0, 0, 0, 0])
        case .lessBass: Curve([-8, -6, -4, -2, 0, 0, 0, 0, 0, 0])
        case .voice: Curve([-6, -4, -2, 0, 2, 4, 4, 2, 0, -2])
        case .bright: Curve([0, 0, 0, 0, 0, 1, 2, 4, 5, 5])
        case .rock: Curve([4, 3, 2, 0, -1, -1, 1, 3, 4, 4])
        case .electronic: Curve([5, 4, 1, 0, -2, 1, 0, 1, 4, 5])
        case .acoustic: Curve([3, 3, 2, 1, 1, 0, 2, 2, 3, 2])
        // Quietly played music loses its lows and highs first.
        case .evening: Curve([5, 4, 2, 0, 0, 0, 0, 1, 3, 4])
        }
    }

    public static func of(_ curve: Curve) -> Preset? { allCases.first { $0.curve == curve } }
}
