import LadCore
import SwiftUI

/// The trackpad as it lies on the table, with what its edges and corners do.
struct GestureSettings: View {
    @ObservedObject var gestures: Gestures

    var body: some View {
        Section(t("Тачпад", "Trackpad")) {
            Toggle(isOn: $gestures.isOn) {
                Text(t("Жести по краях і кутах", "Gestures at the edges and in the corners"))
                Text(t("Рух уздовж краю або подвійний дотик одним пальцем у куті", "A slide along an edge, or a double tap with one finger in a corner"))
            }
            LabeledContent {
                Segments(t("Рух уздовж краю", "Slide along an edge"), selection: $gestures.touches, of: [2, 1]) { $0 == 1 ? t("Одним", "One") : t("Двома пальцями", "Two fingers") }.controlSize(.small).fixedSize()
            } label: {
                Text(t("Рух уздовж краю", "Slide along an edge"))
                if gestures.touches == 1 { Text(t("Рух курсора, що починається в зоні, теж стане жестом", "Moving the pointer from inside a zone becomes a gesture too")) }
            }
            .disabled(!gestures.isOn)
            pad.opacity(gestures.isOn ? 1 : 0.5).disabled(!gestures.isOn)
            LabeledContent {
                if gestures.zones != .usual(touches: gestures.touches) { Button(t("Як було", "Reset")) { gestures.zones = .usual(touches: gestures.touches) } }
            } label: {
                Text(t("Зони жестів", "Gesture zones"))
                Text(t("Тягніть межу кожної окремо. Торкніться тачпада, щоб побачити пальці", "Drag the border of each one. Touch the trackpad to see your fingers"))
            }
            .disabled(!gestures.isOn)
            Toggle(isOn: $gestures.seeksOnTop) {
                Text(t("Перемотка вздовж верхнього краю", "Seek along the top edge"))
                Text(t("Для YouTube Music: вся ширина – дві хвилини", "For YouTube Music: the whole width is two minutes"))
            }
            .disabled(!gestures.isOn)
            Toggle(isOn: $gestures.switchesApps) {
                Text(t("Перемикання застосунків уздовж нижнього краю", "Switch apps along the bottom edge"))
                Text(t("Як Cmd+Tab: ведіть до потрібного й відпустіть", "Like Cmd+Tab: slide to the one you want and let go"))
            }
            .disabled(!gestures.isOn)
            if gestures.isOn, !gestures.canHoldBack {
                LabeledContent {
                    Button(t("Дозволити", "Allow")) { gestures.askToControl() }
                } label: {
                    Text(t("Потрібен дозвіл macOS", "A macOS permission is missing"))
                    Text(t("Без нього сторінка під курсором гортається разом із жестом, дотик у куті ще й клацає, а застосунки не перемикаються", "Without it the page under the pointer scrolls along, a tap in a corner also clicks, and apps do not switch"))
                }
            }
        }
        .onAppear { gestures.panelAppeared(); TouchReader.shared.show(true) }
        .onDisappear { TouchReader.shared.show(false) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in TouchReader.shared.show(false) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in gestures.panelAppeared(); TouchReader.shared.show(true) }
    }

    /// Drawn in the shape of the real one, with the zones as they are and the fingers where they touch.
    private var pad: some View {
        GeometryReader { place in
            let size = place.size, zones = gestures.zones
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.plate)
                zone(.leading, CGSize(width: size.width * zones[.left], height: size.height))
                zone(.trailing, CGSize(width: size.width * zones[.right], height: size.height))
                if gestures.seeksOnTop { zone(.top, CGSize(width: size.width, height: size.height * zones[.top])) }
                if gestures.switchesApps { zone(.bottom, CGSize(width: size.width, height: size.height * zones[.bottom])) }
                Fingers(size: size)
                HStack {
                    edge(t("Гучність", "Volume"), "speaker.wave.2.fill")
                    Spacer()
                    edge(t("Яскравість", "Brightness"), "sun.max.fill")
                }
                .padding(12).allowsHitTesting(false)
                VStack {
                    if gestures.seeksOnTop { level(t("Перемотка", "Seek"), "forward.fill") }
                    Spacer()
                    if gestures.switchesApps { level(t("Застосунки", "Apps"), "square.on.square") }
                }
                .padding(.vertical, 60).allowsHitTesting(false)
                Group {
                    border(.left, size); border(.right, size)
                    if gestures.seeksOnTop { border(.top, size) }
                    if gestures.switchesApps { border(.bottom, size) }
                }
                VStack {
                    HStack { corner(.topLeft); Spacer(); corner(.topRight) }
                    Spacer()
                    HStack { corner(.bottomLeft); Spacer(); corner(.bottomRight) }
                }
                .padding(10)
            }
            .clipShape(.rect(cornerRadius: 16, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.hair) }
            .coordinateSpace(.named("pad"))
        }
        .aspectRatio(1.6, contentMode: .fit)
    }

    private func zone(_ side: Alignment, _ size: CGSize) -> some View {
        Theme.accent.opacity(0.13).frame(width: size.width, height: size.height).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: side).allowsHitTesting(false)
    }

    /// The border of a zone, to be dragged. Every edge has its own.
    private func border(_ edge: PadEdge, _ size: CGSize) -> some View {
        let isSide = edge.isSide, isFar = edge == .right || edge == .bottom
        let share = gestures.zones[edge], place = isFar ? 1 - share : share
        return Capsule().fill(Theme.accent).frame(width: isSide ? 4 : 36, height: isSide ? 36 : 4)
            .frame(width: isSide ? 16 : 60, height: isSide ? 60 : 16).contentShape(.rect)
            .pointerStyle(isSide ? .columnResize : .rowResize)
            // Beside the names of the edges and not on top of them.
            .position(x: isSide ? size.width * place : size.width * 0.36, y: isSide ? size.height * 0.73 : size.height * place)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("pad")).onChanged { drag in
                let at = isSide ? drag.location.x / size.width : drag.location.y / size.height
                gestures.zones[edge] = isFar ? 1 - at : at
            })
            .accessibilityElement().accessibilityLabel(nameOfZone(edge))
            .accessibilityValue(Format.percent(share))
            .accessibilityAdjustableAction { gestures.zones[edge] = share + ($0 == .increment ? 0.01 : -0.01) }
    }

    private func nameOfZone(_ edge: PadEdge) -> String {
        switch edge {
        case .left: t("Ширина лівої зони", "Width of the left zone")
        case .right: t("Ширина правої зони", "Width of the right zone")
        case .top: t("Висота верхньої зони", "Height of the top zone")
        case .bottom: t("Висота нижньої зони", "Height of the bottom zone")
        }
    }

    private func edge(_ name: String, _ symbol: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: "chevron.up").imageScale(.small)
            Image(systemName: symbol).foregroundStyle(Theme.accent)
            Text(name).font(.caption)
            Image(systemName: "chevron.down").imageScale(.small)
        }
        .foregroundStyle(Theme.quiet).accessibilityElement(children: .combine)
    }

    private func level(_ name: String, _ symbol: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "chevron.left").imageScale(.small)
            Image(systemName: symbol).foregroundStyle(Theme.accent)
            Image(systemName: "chevron.right").imageScale(.small)
        }
        .foregroundStyle(Theme.quiet).accessibilityElement(children: .ignore).accessibilityLabel(name)
    }

    private func corner(_ corner: Corner) -> some View {
        Picker(name(corner), selection: .init(get: { gestures.actions[corner] ?? .nothing }, set: { gestures.actions[corner] = $0 })) {
            ForEach(CornerAction.allCases) { Text($0.title).tag($0) }
        }
        .labelsHidden().fixedSize()
    }

    private func name(_ corner: Corner) -> String {
        switch corner {
        case .topLeft: t("Лівий верхній кут", "Top left corner")
        case .topRight: t("Правий верхній кут", "Top right corner")
        case .bottomLeft: t("Лівий нижній кут", "Bottom left corner")
        case .bottomRight: t("Правий нижній кут", "Bottom right corner")
        }
    }
}

/// The fingers on the trackpad, live. A view of its own, so that only the dots are drawn anew.
private struct Fingers: View {
    let size: CGSize
    @State private var fingers: [Finger] = []

    var body: some View {
        ZStack {
            ForEach(fingers, id: \.id) { finger in
                Circle().fill(Theme.accent.opacity(0.55)).frame(width: 26, height: 26).position(x: finger.x * size.width, y: (1 - finger.y) * size.height)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
        .onAppear { TouchReader.shared.onFingers = { fingers = $0 } }
    }
}
