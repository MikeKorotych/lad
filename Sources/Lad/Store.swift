import AppKit
import LadCore
import ServiceManagement
import SwiftUI

enum Look: String, CaseIterable { case sound, music, equalizer
    var title: String {
        switch self {
        case .sound: t("Звук", "Sound")
        case .music: t("Музика", "Music")
        case .equalizer: "EQ"
        }
    }
}

@MainActor
final class Store: ObservableObject {
    let mixer = Mixer(), music = MusicPage(), bluetooth = Bluetooth()
    let notifier = Notifier()
    let updater: Updater
    let gestures: Gestures
    let isDemo = CommandLine.arguments.contains("--demo")
    @Published var look: Look { didSet { UserDefaults.standard.set(look.rawValue, forKey: "look") } }
    @Published private(set) var ducking = Ducking()
    @Published var rules: Ducking.Rules = Saved.read("rules") ?? .init() {
        didSet {
            Saved.write(rules, "rules")
            listen()
        }
    }
    @Published var language: Language? { didSet { Language.choice = language } }
    private var waiting: Task<Void, Never>?
    private var monitors: [Any] = []

    init() {
        language = Language.choice
        updater = Updater(notifier: notifier)
        gestures = Gestures(mixer: mixer, music: music)
        let arguments = CommandLine.arguments
        look = (arguments.contains("--music") ? .music : arguments.contains("--eq") ? .equalizer : isDemo ? .sound : nil) ?? UserDefaults.standard.string(forKey: "look").flatMap(Look.init) ?? .sound
        if isDemo {
            music.pretend()
            mixer.pretend()
            bluetooth.pretend()
            Task { gestures.pretend() }
            return
        }
        mixer.onListeners = { [weak self] in self?.listen() }
        bluetooth.onConnected = { [weak self] in self?.mixer.chooseWhenReady(address: $0) }
        mixer.start()
        music.start()
        gestures.start()
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.music.stop()
                self?.gestures.stop()
                self?.mixer.stop()
            }
        }
        // Over the icon in the menu bar: the wheel changes the volume, the middle button stops and starts the music.
        // macOS draws the icon in a process of its own, so the events come from there and only their place tells whose they are.
        let events: NSEvent.EventTypeMask = [.scrollWheel, .otherMouseUp]
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] event in MainActor.assumeIsolated { _ = self?.heed(event) } },
            NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in MainActor.assumeIsolated { self?.heed(event) == true } ? nil : event },
        ].compactMap { $0 }
    }

    private func heed(_ event: NSEvent) -> Bool {
        let place = NSEvent.mouseLocation
        guard NSApp.windows.contains(where: { $0.className.contains("StatusBar") && $0.frame.contains(place) }) else { return false }
        if event.type == .otherMouseUp { if event.buttonNumber == 2 { music.toggle() } } else { turn(event) }
        return true
    }

    private func turn(_ event: NSEvent) {
        // The wheel that turns by itself after the fingers have left is not a wish.
        guard event.momentumPhase.isEmpty else { return }
        let way = event.isDirectionInvertedFromDevice ? -event.scrollingDeltaY : event.scrollingDeltaY
        // Some mice also send events without any movement.
        guard way != 0 else { return }
        mixer.turn(by: event.hasPreciseScrollingDeltas ? way * 0.002 : way.sign == .minus ? -0.02 : 0.02)
    }

    // MARK: The music steps back

    private func listen() {
        waiting?.cancel()
        waiting = Task { [weak self] in
            while !Task.isCancelled, let self {
                var next = self.ducking
                next.look(self.mixer.listeners, rules: self.rules)
                let wasActive = self.ducking.isActive
                if next != self.ducking { self.ducking = next }
                if next.isActive { self.music.duck(to: self.rules.rest) } else if wasActive { self.music.duck(to: 1) }
                guard next.isActive || next.isWaiting else { return }
                try? await Task.sleep(for: .seconds(next.isWaiting ? 0.2 : 5))
            }
        }
    }

    func wave() {
        ducking.wave()
        music.duck(to: 1)
    }

    var startsAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            if newValue { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
        }
    }
}
