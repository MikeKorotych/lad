import LadCore
import SwiftUI

/// The microphone of the Mac, who listens to it, and the headset that did not get it.
struct MicrophoneCard: View {
    @ObservedObject var mixer: Mixer
    @Binding var isOpen: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: mixer.isInputMuted ? "mic.slash.fill" : mixer.listeners.isEmpty ? "mic" : "mic.fill")
                    .foregroundStyle(mixer.isInputMuted ? Theme.warning : mixer.listeners.isEmpty ? Theme.quiet : Theme.accent).frame(width: 20)
                Text(mixer.inputs.first { $0.id == mixer.input }?.name ?? t("Мікрофона немає", "No microphone")).fontWeight(.medium).lineLimit(1).layoutPriority(1)
                Spacer(minLength: 4)
                Text(listeners).font(.callout).foregroundStyle(mixer.listeners.isEmpty ? Theme.quiet : Theme.accent).lineLimit(1)
                Chevron(name: t("Мікрофони", "Microphones"), isOpen: $isOpen)
            }
            .padding(.horizontal, 11)
            Unfold(mixer.refused, gap: 6) { refused in
                VStack(alignment: .leading, spacing: 7) {
                    Text(t("\(refused.name) хотів забрати мікрофон. Лишив попередній: так вас чути краще.", "\(refused.name) wanted the microphone. The old one stays: you are heard better this way."))
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        Button(t("Добре", "Good")) { mixer.dismissRefused() }.buttonStyle(CardButton())
                        Button(t("Усе одно ввімкнути його", "Use it anyway")) { mixer.chooseInput(refused) }.buttonStyle(CardButton())
                    }
                    .font(.callout)
                }
                .padding(11).frame(maxWidth: .infinity, alignment: .leading).background(Theme.plate, in: .rect(cornerRadius: 11, style: .continuous))
            }
            Unfold(isOpen ? true : nil, gap: 6) { _ in
                VStack(alignment: .leading, spacing: 1) {
                    if let volume = mixer.inputVolume {
                        FaderLine(name: t("Чутливість мікрофона", "Microphone gain"), symbol: "mic", level: Level(place: volume, isMuted: mixer.isInputMuted)) { mixer.setInput($0) }
                            .padding(.horizontal, 11).padding(.bottom, 5)
                    }
                    ForEach(mixer.inputs) { device in DeviceRow(device: device, isChosen: device.id == mixer.input) { mixer.chooseInput(device) } }
                    GuardToggle(mixer: mixer).toggleStyle(WideSwitch())
                }
            }
        }
    }

    private var listeners: String {
        mixer.listeners.isEmpty ? t("ніхто не слухає", "nobody listens") : t("слухає ", "heard by ") + mixer.listeners.map(\.name).joined(separator: ", ")
    }
}

struct GuardToggle: View {
    @ObservedObject var mixer: Mixer

    var body: some View {
        Toggle(isOn: $mixer.guardsMic) {
            Text(t("Не віддавати мікрофон Bluetooth-пристроям", "Keep the microphone from Bluetooth devices"))
            Text(t("Коли підключається колонка чи гарнітура", "When a speaker or a headset connects")).foregroundStyle(Theme.quiet)
        }
    }
}
