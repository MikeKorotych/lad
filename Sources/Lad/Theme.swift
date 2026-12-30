import AppKit
import LadCore
import SwiftUI

private func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
    func color(_ hex: UInt32) -> NSColor { NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1) }
    return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? color(dark) : color(light) })
}

private func veil(_ light: CGFloat, _ dark: CGFloat) -> Color {
    Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 1, alpha: dark) : NSColor(white: 0, alpha: light) })
}

/// The greys of Puls and Zapas, and a violet of its own for what sounds.
enum Theme {
    static let accent = adaptive(0x5B50D6, 0xA79FFF)
    static let action = adaptive(0x5B50D6, 0x5B50D6)
    static let warning = adaptive(0x8A5600, 0xF5BA52)
    static let quiet = veil(0.70, 0.68)
    static let hair = veil(0.10, 0.10)
    static let plate = veil(0.06, 0.09)
    static let track = veil(0.10, 0.13)
    static let thumb = Color(nsColor: NSColor(name: nil) { NSColor(white: 1, alpha: $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? 0.24 : 0.95) })
    static let tick = veil(0.62, 0.85)
    /// The filled part of a thick fader, and what is drawn on it.
    static let fill = veil(0.30, 0.42)
    static let onKnob = Color(white: 0.25)

    /// How things on the panel unfold and fold back.
    static let unfolding = Animation.spring(duration: 0.42, bounce: 0)
}

/// The code is open, and a star helps others find it.
enum Project {
    static let url = URL(string: "https://github.com/MikeKorotych/lad")!
    static let releases = URL(string: "https://github.com/MikeKorotych/lad/releases/latest")!

    @MainActor static let mark: NSImage = {
        let image = Bundle.main.url(forResource: "github", withExtension: "svg", subdirectory: "icons").flatMap(NSImage.init(contentsOf:))
            ?? NSImage(systemSymbolName: "star", accessibilityDescription: nil)!
        image.isTemplate = true
        return image
    }()
}

/// A thick fader with a knob. The picture at its beginning is a button: a click there turns the sound off and on.
struct Pill: View {
    let title: String, symbol: String, level: Level
    let change: (Level) -> Void
    @State private var held: Double?
    @State private var isOnSign = false
    @FocusState private var isFocused: Bool
    private static let size: CGFloat = 24

    var body: some View {
        let shown = min(1, max(0, held ?? level.place)), isOff = level.isMuted
        GeometryReader { space in
            let way = max(1, space.size.width - Self.size), place = way * shown
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track)
                Capsule().fill(isOff ? Theme.track : Theme.fill).frame(width: place + Self.size)
                Circle().fill(.white).shadow(color: .black.opacity(0.28), radius: 2, y: 0.5).padding(1).frame(width: Self.size).offset(x: place)
                    .opacity(isOff ? 0.55 : 1)
                Image(systemName: isOff || shown == 0 ? symbol + ".slash.fill" : symbol + ".fill").font(.system(size: 10.5, weight: .semibold))
                    // Over the knob the picture has to be dark in both looks.
                    .foregroundStyle(isOff ? (place < 12 ? Theme.onKnob : Theme.warning) : place < 12 ? Theme.onKnob : .white)
                    .frame(width: Self.size, height: Self.size).allowsHitTesting(false)
            }
            .contentShape(.capsule)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { touch in
                    if held == nil, touch.startLocation.x < Self.size, abs(touch.translation.width) < 4 { return isOnSign = true }
                    isOnSign = false
                    let new = min(1, max(0, (touch.location.x - Self.size / 2) / way))
                    held = new
                    change(Level(place: new > 0.985 ? 1 : new))
                }
                .onEnded { _ in
                    if isOnSign { change(Level(place: level.place, isMuted: !isOff)) }
                    (held, isOnSign) = (nil, false)
                })
        }
        .frame(height: Self.size)
        .focusable(interactions: .activate).focused($isFocused).focusEffectDisabled()
        .onMoveCommand { if $0 == .left { step(-0.05) } else if $0 == .right { step(0.05) } }
        .help(isOff ? t("Натисніть на значок, щоб увімкнути звук", "Click the icon to unmute") : t("Натисніть на значок, щоб вимкнути звук", "Click the icon to mute"))
        .accessibilityElement().accessibilityLabel(title).accessibilityValue(isOff ? t("вимкнено", "muted") : Format.percent(shown))
        .accessibilityAdjustableAction { step($0 == .increment ? 0.05 : -0.05) }
        .accessibilityAction(named: isOff ? t("Увімкнути звук", "Unmute") : t("Вимкнути звук", "Mute")) { change(Level(place: level.place, isMuted: !isOff)) }
    }

    private func step(_ by: Double) { change(Level(place: min(1, max(0, level.place + by)))) }
}

/// A bar that is taken anywhere and dragged. The steppers of VoiceOver and the arrows move it too.
struct Fader: View {
    let title: String
    let value: Double
    var color = Theme.accent
    var spoken: String?
    /// Told while dragging; with `isLazy` only when the finger is up.
    var isLazy = false
    let change: (Double) -> Void
    @State private var held: Double?
    @State private var isHovered = false
    @FocusState private var isFocused: Bool

    var body: some View {
        let shown = min(1, max(0, held ?? value)), thick: CGFloat = isHovered || held != nil ? 8 : 6
        GeometryReader { space in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track)
                Capsule().fill(color).frame(width: max(shown > 0 ? thick : 0, space.size.width * shown))
            }
            .frame(height: thick).frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { touch in
                    let new = min(1, max(0, touch.location.x / max(1, space.size.width)))
                    held = new
                    if !isLazy { change(new) }
                }
                .onEnded { _ in
                    if isLazy, let held { change(held) }
                    held = nil
                })
        }
        .frame(height: 18)
        .animation(.easeOut(duration: 0.12), value: thick)
        .onHover { isHovered = $0 }
        .focusable(interactions: .activate).focused($isFocused).focusEffectDisabled()
        .onMoveCommand { if $0 == .left { change(max(0, value - 0.05)) } else if $0 == .right { change(min(1, value + 0.05)) } }
        .accessibilityElement().accessibilityLabel(title).accessibilityValue(spoken ?? "\(Int((shown * 100).rounded())) %")
        .accessibilityAdjustableAction { change(min(1, max(0, value + ($0 == .increment ? 0.05 : -0.05)))) }
    }
}

/// A small button with only a picture; the name is for the pointer and VoiceOver.
struct Sign: View {
    let name: String, symbol: String
    var size: CGFloat = 13
    var isOn = false
    let act: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: act) {
            Image(systemName: symbol).font(.system(size: size, weight: .medium)).contentTransition(.symbolEffect(.replace))
                .foregroundStyle(isOn ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.primary))
                .frame(width: size + 13, height: size + 13)
                .background(isHovered ? Theme.plate : .clear, in: .circle).contentShape(.circle)
        }
        .buttonStyle(.plain).onHover { isHovered = $0 }.help(name).accessibilityLabel(name)
    }
}

/// A picture of a record or a list, a note until it comes.
struct Art: View {
    let address: String?
    var size: CGFloat = 32

    var body: some View {
        AsyncImage(url: address.flatMap(URL.init), transaction: .init(animation: .easeOut(duration: 0.2))) { phase in
            if let image = phase.image { image.resizable().scaledToFill() } else {
                ZStack {
                    Theme.plate
                    Image(systemName: "music.note").font(.system(size: size * 0.4)).foregroundStyle(Theme.quiet)
                }
            }
        }
        .frame(width: size, height: size).clipShape(.rect(cornerRadius: size * 0.16, style: .continuous)).accessibilityHidden(true)
    }
}
