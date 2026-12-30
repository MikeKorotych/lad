import LadCore
import SwiftUI

/// Ten bands, a few ready curves, and a curve of its own for every device.
struct EqualizerView: View {
    @ObservedObject var mixer: Mixer
    /// The device whose curve is shown, when it is not the one that plays.
    @State private var chosen: String?

    private var device: Audio.Device? { mixer.device(chosen) ?? mixer.parts.first?.device }
    private var curve: Curve { device.flatMap { mixer.curves[$0.uid] } ?? Curve() }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: device?.symbol ?? "hifispeaker").foregroundStyle(Theme.quiet).frame(width: 20)
                Menu(device?.name ?? t("Немає пристрою", "No device")) {
                    ForEach(mixer.outputs) { one in Toggle(one.name, isOn: .init(get: { one == device }, set: { _ in chosen = one.uid })) }
                }
                .menuStyle(.button).buttonStyle(.plain).fontWeight(.semibold).fixedSize().help(t("Для кожного пристрою своя крива", "Every device has a curve of its own"))
                Spacer(minLength: 4)
                Toggle(t("Еквалайзер", "Equalizer"), isOn: $mixer.isEqualizing).labelsHidden().toggleStyle(.green(.switch)).controlSize(.small)
            }
            Flow(gap: 6, line: 6) {
                ForEach(Preset.allCases) { preset in
                    Button(preset.title) { set(preset.curve) }.buttonStyle(CardButton(isMain: mixer.isEqualizing && Preset.of(curve) == preset)).font(.callout)
                }
            }
            CurveGraph(curve: curve, isOn: mixer.isEqualizing, change: set)
            HStack(alignment: .firstTextBaseline) {
                Text(note).font(.callout).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            if mixer.isEqualizing, mixer.hearing != .yes { HearingHint(mixer: mixer) }
        }
    }

    private var note: String {
        let quieter = -20 * log10(curve.headroom(rate: 48_000)), calls = t("Застосунок, у якому йде розмова, грає без еквалайзера.", "An app with a call in it plays without the equalizer.")
        return quieter < 0.5 ? calls : t("Щоб не хрипіло, усе тихіше на \(Int(quieter.rounded())) дБ. ", "Everything is \(Int(quieter.rounded())) dB quieter, so it does not crack. ") + calls
    }

    /// Whoever moves the curve wants to hear it.
    private func set(_ curve: Curve) {
        guard let device else { return }
        mixer.setCurve(curve, for: device.uid)
        if !mixer.isEqualizing { mixer.isEqualizing = true }
    }
}

private struct CurveGraph: View {
    let curve: Curve, isOn: Bool
    let change: (Curve) -> Void
    @State private var held: Int?
    private static let names = ["31", "62", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]
    private static let span = Curve.limit + 2

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { space in
                let size = space.size
                Canvas { context, _ in draw(&context, size) }
                    .contentShape(.rect)
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { touch in
                            let band = held ?? nearest(touch.startLocation.x, size)
                            held = band
                            var gain = (0.5 - touch.location.y / size.height) * 2 * Self.span
                            if abs(gain) < 0.6 { gain = 0 }
                            set(band, gain)
                        }
                        .onEnded { _ in held = nil })
                    .overlay { ForEach(Curve.bands.indices, id: \.self) { band in point(band, size) } }
            }
            .frame(height: 170)
            HStack(spacing: 0) {
                ForEach(Curve.bands.indices, id: \.self) { band in
                    Text(held == band ? String(format: "%+.0f", curve.gains[band]) : Self.names[band])
                        .foregroundStyle(held == band ? Theme.accent : Theme.quiet).frame(maxWidth: .infinity)
                }
            }
            .font(.caption)
        }
        .padding(.vertical, 8).background(Theme.plate, in: .rect(cornerRadius: 14, style: .continuous)).opacity(isOn ? 1 : 0.6)
    }

    private func x(_ band: Double, _ size: CGSize) -> CGFloat { size.width * (band + 0.5) / CGFloat(Curve.bands.count) }
    private func y(_ gain: Double, _ size: CGSize) -> CGFloat { size.height * (0.5 - gain / (2 * Self.span)) }
    private func nearest(_ place: CGFloat, _ size: CGSize) -> Int { min(Curve.bands.count - 1, max(0, Int(place / size.width * CGFloat(Curve.bands.count)))) }

    private func set(_ band: Int, _ gain: Double) {
        var gains = curve.gains
        gains[band] = gain
        change(Curve(gains))
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize) {
        for gain in [-12.0, -6, 0, 6, 12] {
            let line = Path { $0.move(to: CGPoint(x: 0, y: y(gain, size))); $0.addLine(to: CGPoint(x: size.width, y: y(gain, size))) }
            context.stroke(line, with: .color(gain == 0 ? Theme.track : Theme.hair.opacity(0.6)), lineWidth: 1)
        }
        // What the filters really do, not a line through the points.
        let filters = Path { path in
            for step in 0...180 {
                let band = Double(step) / 180 * Double(Curve.bands.count) - 0.5, gain = curve.response(at: min(23_500, 31.25 * pow(2, band)))
                let place = CGPoint(x: x(band, size), y: min(size.height - 1, max(1, y(gain, size))))
                if step == 0 { path.move(to: place) } else { path.addLine(to: place) }
            }
        }
        var area = filters
        area.addLine(to: CGPoint(x: size.width, y: y(0, size)))
        area.addLine(to: CGPoint(x: 0, y: y(0, size)))
        context.fill(area, with: .color(Theme.accent.opacity(0.18)))
        context.stroke(filters, with: .color(isOn ? Theme.accent : Theme.quiet), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
    }

    private func point(_ band: Int, _ size: CGSize) -> some View {
        Circle().fill(.white).shadow(color: .black.opacity(0.35), radius: 2, y: 0.5).frame(width: held == band ? 15 : 12)
            .position(x: x(Double(band), size), y: y(curve.gains[band], size)).allowsHitTesting(false)
            .accessibilityElement().accessibilityLabel(t("\(Self.names[band]) герц", "\(Self.names[band]) hertz")).accessibilityValue(t("\(Int(curve.gains[band])) децибел", "\(Int(curve.gains[band])) decibels"))
            .accessibilityAdjustableAction { set(band, curve.gains[band] + ($0 == .increment ? 1 : -1)) }
    }
}
