import LadCore
import SwiftUI

struct PanelView: View {
    static let width: CGFloat = 384
    @ObservedObject var store: Store
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Segments(t("Вигляд", "View"), selection: $store.look, of: Look.allCases) { $0.title }
                    Spacer(minLength: 0)
                    Button { openURL(Project.url) } label: {
                        Image(systemName: "gearshape").hidden().overlay { Image(nsImage: Project.mark).resizable().scaledToFit() }
                    }
                    .buttonStyle(.glass).buttonBorderShape(.circle).help(t("Код на GitHub. Сподобалося – поставте зірочку", "Code on GitHub. If you like the app, leave a star"))
                    .accessibilityElement(children: .ignore).accessibilityLabel(t("Лад на GitHub", "Lad on GitHub")).accessibilityAddTraits(.isButton)
                    .accessibilityAction { openURL(Project.url) }
                    Menu(t("Меню", "Menu"), systemImage: "gearshape") { menu }
                        .labelStyle(.iconOnly).menuStyle(.button).buttonStyle(.glass).buttonBorderShape(.circle).menuIndicator(.hidden).fixedSize()
                        .accessibilityRepresentation { Menu(t("Меню", "Menu")) { menu } }
                }
                .focusEffectDisabled()
                // The card brings a space of its own, and it has to fold together with it.
                UpdateCard(updater: store.updater)
            }
            DuckingCard(store: store)
            switch store.look {
            case .sound: SoundView(store: store, mixer: store.mixer, music: store.music, bluetooth: store.bluetooth)
            case .equalizer: EqualizerView(mixer: store.mixer)
            case .music: MusicView(music: store.music)
            }
        }
        .font(.system(size: 13)).monospacedDigit()
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(width: Self.width)
        .onAppear {
            guard !store.isDemo else { return }
            store.mixer.panelAppeared()
            store.music.watch(true)
            store.updater.lookIfDue(after: 60)
            store.gestures.panelAppeared()
        }
        .onDisappear { if !store.isDemo { store.music.watch(false) } }
    }

    @ViewBuilder private var menu: some View {
        Button(t("Налаштування…", "Settings…")) { openSettings() }.keyboardShortcut(",")
        Button(t("Усі застосунки на 100 %", "All apps to 100%")) { store.mixer.reset() }
        Button(t("Показати YouTube Music", "Show YouTube Music")) { store.music.open() }
        Divider()
        Button(t("Вийти", "Quit")) { NSApp.terminate(nil) }
    }
}

/// Says why the music is quiet, and gives it back.
private struct DuckingCard: View {
    @ObservedObject var store: Store

    var body: some View {
        if store.ducking.isActive, let reason = store.ducking.reason {
            HStack(spacing: 9) {
                Image(systemName: symbol(reason)).foregroundStyle(Theme.accent)
                Text(text(reason)).lineLimit(2)
                Spacer(minLength: 0)
                Button(t("Повернути", "Bring back")) { store.wave() }.controlSize(.small)
            }
            .padding(10).background(Theme.plate, in: .rect(cornerRadius: 10, style: .continuous))
        }
    }

    private func symbol(_ reason: Ducking.Reason) -> String { if case .call = reason { "phone.fill" } else { "mic.fill" } }

    private func text(_ reason: Ducking.Reason) -> String {
        switch reason {
        case .call(let name): t("Музика тихіша: розмова в \(name)", "The music is quieter: a call in \(name)")
        case .dictation(let name): t("Музика тихіша: \(name) слухає мікрофон", "The music is quieter: \(name) is listening")
        }
    }
}

/// A sentence about what is missing, and the button that helps.
struct Hint: View {
    let symbol: String, title: String, text: String
    var button: String?
    var act: () -> Void = {}

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(Theme.quiet).frame(width: 24)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).fontWeight(.semibold)
                Text(text).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
                if let button { Button(button, action: act).controlSize(.small).padding(.top, 3) }
            }
            Spacer(minLength: 0)
        }
        .padding(11).background(Theme.plate, in: .rect(cornerRadius: 11, style: .continuous))
    }
}
