import LadCore
import SwiftUI

/// What plays now, each device with its own fader. Under it, all the others: a click moves the sound there, a drag changes their
/// order, and a device let go over the card plays together with the rest.
struct OutputCard: View {
    @ObservedObject var mixer: Mixer
    @ObservedObject var bluetooth: Bluetooth
    @StateObject private var order = DragOrder()
    @Binding var isOpen: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            card
            Unfold(isOpen ? true : nil, gap: 8) { _ in list }
        }
        .zIndex(1)
        .onChange(of: isOpen) { if !CommandLine.arguments.contains("--demo") { bluetooth.watch(isOpen) } }
        // The panel may be opened again with the list still unfolded.
        .onAppear { if isOpen, !CommandLine.arguments.contains("--demo") { bluetooth.watch(true) } }
        .onDisappear { if !CommandLine.arguments.contains("--demo") { bluetooth.watch(false) } }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 9) {
            if mixer.parts.isEmpty { opener { Text(t("Немає куди грати", "Nothing to play to")).fontWeight(.semibold) } }
            ForEach(Array(mixer.parts.enumerated()), id: \.element.id) { index, part in
                VStack(alignment: .leading, spacing: 5) {
                    if index == 0 { opener { name(part) } } else { HStack(spacing: 7) { name(part) } }
                    if let volume = part.volume {
                        FaderLine(name: part.device.name, level: Level(place: volume, isMuted: part.isMuted)) { mixer.set($0, for: part) }
                    } else {
                        Text(t("Гучність змінюється на самому пристрої. Повзунки застосунків працюють.", "The volume is changed on the device itself. The faders of the apps work."))
                            .foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        // The card keeps its size while something is dragged over it, otherwise the whole list would jump.
        .opacity(order.isOverCard ? 0.12 : 1)
        .padding(11).background(Theme.plate, in: .rect(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Theme.accent.opacity(order.isOverCard ? 1 : 0.45), style: StrokeStyle(lineWidth: 1.5, dash: order.isOverCard ? [] : [5, 4]))
                .opacity(isAwaiting ? 1 : 0)
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { order.card = $0 }
    }

    /// A device that does not play yet is being dragged.
    private var isAwaiting: Bool { order.taken.map { taken in !mixer.parts.contains { $0.id == taken } } ?? false }

    private func name(_ part: Part) -> some View {
        HStack(spacing: 7) {
            Image(systemName: part.device.symbol).foregroundStyle(Theme.quiet).frame(width: 20)
            Text(part.device.name).fontWeight(.semibold).lineLimit(1)
            if mixer.parts.count > 1 {
                Sign(name: t("Більше не грати на \(part.device.name)", "Stop playing to \(part.device.name)"), symbol: "xmark", size: 9) { withAnimation(.snappy) { mixer.drop(part.device) } }
                    .foregroundStyle(Theme.quiet)
            }
        }
    }

    private func opener<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 0) {
            content()
            Spacer(minLength: 6)
            Chevron(name: t("Інші пристрої", "Other devices"), isOpen: $isOpen)
        }
    }

    // MARK: All the devices

    private var list: some View {
        VStack(alignment: .leading, spacing: 1) {
            let ids = mixer.outputs.map(\.uid)
            ForEach(mixer.outputs) { device in
                let isPlaying = mixer.parts.contains { $0.device == device }
                DeviceRow(device: device, isChosen: isPlaying, isCalm: order.taken != nil, add: isPlaying ? nil : { withAnimation(.snappy) { mixer.add(device) } }) { mixer.choose(device) }
                    .modifier(Draggable(id: device.uid, ids: ids, order: order, canJoin: !isPlaying, move: mixer.move) { isJoined in
                        if isJoined { withAnimation(.snappy) { mixer.add(device) } } else { mixer.ranked() }
                    })
                    .accessibilityAction(named: t("Вище", "Move up")) { step(device.uid, -1, ids) }
                    .accessibilityAction(named: t("Нижче", "Move down")) { step(device.uid, 1, ids) }
            }
            BestToggle(mixer: mixer).toggleStyle(WideSwitch())
            BluetoothList(bluetooth: bluetooth)
        }
    }

    private func step(_ uid: String, _ by: Int, _ ids: [String]) {
        guard let at = ids.firstIndex(of: uid), ids.indices.contains(at + by) else { return }
        withAnimation(.snappy) { mixer.move(uid, to: ids[at + by]) }
        mixer.ranked()
    }
}

struct Chevron: View {
    let name: String
    @Binding var isOpen: Bool

    var body: some View {
        Sign(name: name, symbol: "chevron.down", size: 11) { withAnimation(Theme.unfolding) { isOpen.toggle() } }
            .rotationEffect(.degrees(isOpen ? 180 : 0)).foregroundStyle(Theme.quiet).accessibilityValue(isOpen ? t("розгорнуто", "open") : t("згорнуто", "closed"))
    }
}

struct DeviceRow: View {
    let device: Audio.Device, isChosen: Bool
    /// Something is dragged past it, and that is no hovering.
    var isCalm = false
    /// Play there too.
    var add: (() -> Void)?
    let choose: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: device.symbol).foregroundStyle(Theme.quiet).frame(width: 20)
            Text(device.name).lineLimit(1)
            Spacer(minLength: 4)
            if let add, isHovered, !isCalm {
                Sign(name: t("Грати й тут", "Play here too"), symbol: "plus", size: 10, act: add).frame(height: 18)
            }
            if isChosen { Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.accent) }
        }
        .frame(height: 20).padding(.horizontal, 8).padding(.vertical, 4)
        .background(isHovered && !isCalm ? Theme.plate : .clear, in: .rect(cornerRadius: 8, style: .continuous)).contentShape(.rect)
        .onHover { isHovered = $0 }
        .onTapGesture(perform: choose)
        .accessibilityElement(children: .ignore).accessibilityLabel(device.name).accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, choose)
        .accessibilityAction(named: t("Грати й тут", "Play here too")) { add?() }
    }
}

/// A switch at the right edge, as in the settings.
struct WideSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) { configuration.label }.font(.callout).accessibilityHidden(true)
            Spacer(minLength: 6)
            Toggle(isOn: configuration.$isOn) { configuration.label }.labelsHidden().toggleStyle(.green(.switch)).controlSize(.mini)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
    }
}

struct BestToggle: View {
    @ObservedObject var mixer: Mixer

    var body: some View {
        Toggle(isOn: $mixer.followsBest) {
            Text(t("Грати на найвищому з підключених", "Play to the highest one connected"))
            Text(t("Тягніть рядки вище, нижче чи на картку", "Drag rows to sort them, or onto the card to join")).foregroundStyle(Theme.quiet)
        }
    }
}

private struct BluetoothList: View {
    @ObservedObject var bluetooth: Bluetooth

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack {
                Text("Bluetooth").font(.callout).fontWeight(.semibold).foregroundStyle(Theme.quiet)
                Spacer(minLength: 0)
                if bluetooth.access != .yes {
                    Button(bluetooth.access == .no ? t("Відкрити налаштування", "Open Settings") : t("Показати пристрої", "Show devices")) { bluetooth.ask() }.controlSize(.small)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 3)
            if bluetooth.access == .yes, bluetooth.devices.isEmpty {
                Text(t("Колонок і навушників ще не додано в налаштуваннях Mac.", "No speakers or headphones are paired with this Mac.")).foregroundStyle(Theme.quiet).padding(.horizontal, 8)
            }
            ForEach(bluetooth.devices) { device in BluetoothRow(bluetooth: bluetooth, device: device) }
            if let trouble = bluetooth.trouble { Text(trouble).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 8) }
        }
    }
}

private struct BluetoothRow: View {
    @ObservedObject var bluetooth: Bluetooth
    let device: Bluetooth.Device
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "headphones").foregroundStyle(device.isConnected ? Theme.accent : Theme.quiet).frame(width: 20)
            Text(device.name).lineLimit(1).foregroundStyle(device.isConnected ? AnyShapeStyle(.primary) : AnyShapeStyle(Theme.quiet))
            Spacer(minLength: 4)
            if bluetooth.busy.contains(device.id) { ProgressView().controlSize(.mini) } else {
                Button(device.isConnected ? t("Від’єднати", "Disconnect") : t("Під’єднати", "Connect")) { bluetooth.toggle(device) }
                    .buttonStyle(.plain).font(.callout).foregroundStyle(Theme.accent).opacity(isHovered || !device.isConnected ? 1 : 0)
            }
        }
        .frame(height: 20).padding(.horizontal, 8).padding(.vertical, 4)
        .background(isHovered ? Theme.plate : .clear, in: .rect(cornerRadius: 8, style: .continuous)).contentShape(.rect)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .contain).accessibilityLabel(device.name)
    }
}
