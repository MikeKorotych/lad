import LadCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: Store

    var body: some View {
        Form {
            Section(t("Коли музика стає тихішою", "When the music steps back")) {
                Toggle(isOn: $store.rules.onCalls) {
                    Text(t("Під час дзвінка", "During a call"))
                    Text(t("Застосунок слухає мікрофон і сам звучить", "An app listens to the microphone and sounds itself"))
                }
                Toggle(isOn: $store.rules.onDictation) {
                    Text(t("Під час диктування", "During dictation"))
                    Text(t("Застосунок лише слухає мікрофон", "An app only listens to the microphone"))
                }
                LabeledContent(t("Лишається гучності", "What stays of the volume")) {
                    HStack {
                        Slider(value: $store.rules.rest, in: 0...0.6).frame(width: 160)
                        Text("\(Int((store.rules.rest * 100).rounded())) %").monospacedDigit().frame(width: 40, alignment: .trailing)
                    }
                }
                .disabled(!store.rules.onCalls && !store.rules.onDictation)
            }
            GestureSettings(gestures: store.gestures)
            Section(t("Пристрої", "Devices")) {
                BestToggle(mixer: store.mixer)
                GuardToggle(mixer: store.mixer)
            }
            Section(t("Загальне", "General")) {
                Toggle(t("Запускати разом із Mac", "Start with the Mac"), isOn: .init(get: { store.startsAtLogin }, set: { store.startsAtLogin = $0 }))
                Picker(t("Мова", "Language"), selection: $store.language) {
                    Text(t("Як у Mac", "As on the Mac")).tag(Language?.none)
                    ForEach(Language.allCases) { Text($0.name).tag(Language?.some($0)) }
                }
                UpdateSettings(updater: store.updater)
                LabeledContent(t("Код", "Code")) { Link("github.com/MikeKorotych/lad", destination: Project.url).foregroundStyle(Theme.accent) }
            }
        }
        .formStyle(.grouped).toggleStyle(.green(.switch)).tint(Theme.action).frame(width: 460).frame(minHeight: 560, idealHeight: 760)
    }
}
