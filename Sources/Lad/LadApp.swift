import LadCore
import SwiftUI

struct LadApp: App {
    @StateObject private var store = Store()

    var body: some Scene {
        MenuBarExtra {
            PanelView(store: store).id(store.language)
        } label: {
            MenuBarLabel(store: store, mixer: store.mixer, updater: store.updater)
        }
        .menuBarExtraStyle(.window)

        Settings { SettingsView(store: store).id(store.language).onAppear { NSApp.activate() } }

        // The same panel in a window, for looking at it: `--panel [--demo] [--music] [--light]`.
        Window(t("Лад", "Lad"), id: "panel") {
            PanelView(store: store).id(store.language).preferredColorScheme(CommandLine.arguments.contains("--light") ? .light : nil)
        }
        .windowResizability(.contentSize).restorationBehavior(.disabled).defaultLaunchBehavior(.suppressed)
    }
}

private struct MenuBarLabel: View {
    @ObservedObject var store: Store
    @ObservedObject var mixer: Mixer
    @ObservedObject var updater: Updater
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        // Three faders, an arrow when there is a new version; crossed out when the Mac is silent, a microphone while the music steps back.
        Image(systemName: mixer.isMuted ? "speaker.slash.fill" : store.ducking.isActive ? "mic.fill" : updater.isOffered ? "arrow.down.circle" : "slider.vertical.3")
            .accessibilityLabel(mixer.isMuted ? t("Лад: звук вимкнено", "Lad: muted") : t("Лад", "Lad"))
            .onAppear {
                store.notifier.openPanel = {
                    updater.offer()
                    openWindow(id: "panel")
                }
                if CommandLine.arguments.contains("--panel") { openWindow(id: "panel") }
            }
    }
}
