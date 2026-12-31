import AppKit
import LadCore
import SwiftUI

/// What the edges and the corners of the trackpad do.
@MainActor
final class Gestures: ObservableObject {
    @Published var isOn = UserDefaults.standard.bool(forKey: "gestures") {
        didSet {
            if !isDemo { UserDefaults.standard.set(isOn, forKey: "gestures") }
            apply()
            if isOn, !isDemo, !Permission.toControl { askToControl() }
        }
    }
    @Published var actions: [Corner: CornerAction] = Saved.read("corners") ?? CornerAction.usual { didSet { Saved.write(actions, "corners"); apply() } }
    @Published var seeksOnTop = UserDefaults.standard.object(forKey: "seeksOnTop") as? Bool ?? true { didSet { UserDefaults.standard.set(seeksOnTop, forKey: "seeksOnTop"); apply() } }
    @Published var switchesApps = UserDefaults.standard.object(forKey: "switchesApps") as? Bool ?? true { didSet { UserDefaults.standard.set(switchesApps, forKey: "switchesApps"); apply() } }
    /// One finger or two.
    @Published var touches = UserDefaults.standard.integer(forKey: "touches") == 1 ? 1 : 2 {
        didSet {
            if !isDemo { UserDefaults.standard.set(touches, forKey: "touches") }
            zones = Self.zones(touches)
            apply()
        }
    }
    @Published var zones = Gestures.zones(UserDefaults.standard.integer(forKey: "touches") == 1 ? 1 : 2) {
        didSet {
            guard zones != oldValue else { return }
            Saved.write(zones, "zones\(touches)")
            TouchReader.shared.set(zones)
        }
    }
    @Published private(set) var canHoldBack = Permission.toControl

    private let mixer: Mixer, music: MusicPage, plate = FloatingPlate(), switcher = AppSwitcher(), guide = PermissionGuide()
    private let isDemo = CommandLine.arguments.contains("--demo")
    private var parts: [Part]?, light: Double?, way = 0.0, notch = 0
    private var song: (playing: Playing, seenAt: Date)?, asking: Task<Void, Never>?
    private var woken: (any NSObjectProtocol)?, awaiting: Task<Void, Never>?

    private static func zones(_ touches: Int) -> PadZones { Saved.read("zones\(touches)") ?? .usual(touches: touches) }

    init(mixer: Mixer, music: MusicPage) {
        (self.mixer, self.music) = (mixer, music)
    }

    func start() {
        TouchReader.shared.onEvents = { [weak self] events in for event in events { self?.heed(event) } }
        woken = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.apply() }
        }
        apply()
        if CommandLine.arguments.contains(ChromeAccess.argument) { plate.show(.text("checkmark.circle.fill", t("Готово: Chrome підключено", "Done: Chrome is connected"))) }
        if CommandLine.arguments.contains(PermissionGuide.argument) {
            // Started again right after the permission was given.
            if canHoldBack { plate.show(.text("checkmark.circle.fill", t("Готово: жести працюють повністю", "Done: the gestures work in full"))) } else if isOn { guide.show() }
        } else if isOn, !canHoldBack, !UserDefaults.standard.bool(forKey: "askedToControl") {
            // Switched on without the permission, for example after a new installation: said once.
            UserDefaults.standard.set(true, forKey: "askedToControl")
            offerControl()
        }
    }

    /// `--demo --ask` and `--demo --guide`: how the toast and the steps are checked by screenshot. Nothing is asked for.
    func pretend() {
        if CommandLine.arguments.contains("--ask") { offerControl() }
        if CommandLine.arguments.contains("--guide") { guide.show() }
    }

    /// The button is right where the person finds out that something is missing.
    func offerControl() {
        plate.show(.ask("lock.fill", t("Для цього потрібен дозвіл macOS", "This needs a macOS permission"), button: t("Дозволити", "Allow"))) { [weak self] in self?.askToControl() }
    }

    func askToControl() {
        if isDemo { return guide.show() }
        Permission.askToControl()
        guide.show()
    }

    /// macOS does not tell when the permission is given.
    private func awaitPermission() {
        awaiting?.cancel()
        guard isOn, !isDemo, !canHoldBack else { return }
        awaiting = Task { [weak self] in
            var partial = 0
            while !Task.isCancelled, !Permission.toControl {
                partial = Permission.isPartial ? partial + 1 : 0
                // The person has just finished, but macOS tells the whole truth only to an app that starts anew.
                if partial == 3, let self, self.guide.isShown, !CommandLine.arguments.contains(PermissionGuide.argument) { return PermissionGuide.startAgain() }
                try? await Task.sleep(for: .seconds(1))
            }
            guard !Task.isCancelled, let self else { return }
            self.panelAppeared()
            self.guide.close()
            self.plate.show(.text("checkmark.circle.fill", t("Готово: жести працюють повністю", "Done: the gestures work in full")))
        }
    }

    /// The permission may have been given meanwhile, and another trackpad may have come.
    func panelAppeared() {
        let now = Permission.toControl
        if now != canHoldBack { canHoldBack = now }
        if isOn, !isDemo {
            TouchReader.shared.connect()
            TouchReader.shared.openGate()
        }
    }

    private func apply() {
        if isDemo { return }
        switcher.release()
        canHoldBack = Permission.toControl
        awaitPermission()
        guard isOn else { return TouchReader.shared.stop() }
        var edges: Set<PadEdge> = [.left, .right]
        if seeksOnTop { edges.insert(.top) }
        if switchesApps { edges.insert(.bottom) }
        TouchReader.shared.start(edges: edges, corners: Set(actions.filter { $0.value != .nothing }.keys), touches: touches, zones: zones)
    }

    /// Before the app quits.
    func stop() {
        TouchReader.shared.stop()
        switcher.release()
    }

    // MARK: The slides

    /// Four fifths of the trackpad are the whole way from silence to full.
    private static let reach = 1.25

    func heed(_ event: Trackpad.Event) {
        switch event {
        case .slide(let edge, let step): slide(edge, step)
        case .slideEnded(let edge):
            if edge == .top, let song, way != 0 {
                let time = target(song)
                music.seek(time)
            }
            if edge == .bottom { switcher.release() }
            asking?.cancel()
            (parts, light, song, asking, way, notch) = (nil, nil, nil, nil, 0, 0)
        case .tapped(let corner): act(actions[corner] ?? .nothing)
        }
    }

    private func slide(_ edge: PadEdge, _ step: Double) {
        way += step
        switch edge {
        case .left:
            let start = parts ?? mixer.parts
            parts = start
            let volumes = start.compactMap(\.volume)
            guard let least = volumes.min(), let most = volumes.max() else {
                return plate.show(.text("speaker.slash", t("Цей пристрій змінює гучність сам", "This device has its own volume")))
            }
            // Past the end nothing is saved up, so the way back works at once.
            way = min((1 - least) / Self.reach, max(-most / Self.reach, way))
            mixer.slide(from: start, by: way * Self.reach)
            let now = mixer.parts.compactMap(\.volume).max() ?? 0
            click(now)
            plate.show(.bar(now == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill", now))
        case .right:
            guard let start = light ?? Screen.brightness else { return plate.show(.text("sun.max", t("Яскравість цього екрана змінити не можна", "This screen has no brightness to change"))) }
            light = start
            way = min((1 - start) / Self.reach, max(-start / Self.reach, way))
            let now = start + way * Self.reach
            Screen.brightness = now
            click(now)
            plate.show(.bar("sun.max.fill", now))
        case .top:
            guard let song else {
                // The place in the song comes from Chrome, and that takes a moment.
                if asking == nil {
                    asking = Task { [weak self] in
                        guard let self else { return }
                        let playing = await self.music.ask()
                        if !Task.isCancelled, let playing, playing.length > 0 { self.song = (playing, Date()) }
                    }
                }
                return
            }
            plate.show(.text(way < 0 ? "backward.fill" : "forward.fill", "\(Clock.text(target(song))) / \(Clock.text(song.playing.length))"))
        case .bottom:
            guard Permission.toControl else { return offerControl() }
            if switcher.move(step) > 0 { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
        }
    }

    /// The whole width of the trackpad is two minutes.
    private func target(_ song: (playing: Playing, seenAt: Date)) -> Double {
        let now = song.playing.time + (song.playing.isPlaying ? Date().timeIntervalSince(song.seenAt) : 0)
        return min(max(0, song.playing.length - 1), max(0, now + way * 120))
    }

    /// A small push under the fingers at every tenth, as on a real knob.
    private func click(_ value: Double) {
        let new = Int((value * 10).rounded(.down))
        if new != notch { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
        notch = new
    }

    // MARK: The corners

    func act(_ action: CornerAction) {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        switch action {
        case .nothing: break
        case .playPause: play()
        case .nextTrack: skip("forward.end.fill", t("Наступний трек", "Next track"), key: 17) { self.music.next() }
        case .previousTrack: skip("backward.end.fill", t("Попередній трек", "Previous track"), key: 18) { self.music.back() }
        case .likeTrack:
            music.like()
            plate.show(.text("hand.thumbsup.fill", t("Подобається", "Liked")))
        case .muteSound:
            mixer.toggleMute()
            plate.show(mixer.isMuted ? .text("speaker.slash.fill", t("Звук вимкнено", "Muted")) : .bar("speaker.wave.2.fill", mixer.parts.compactMap(\.volume).max() ?? 1))
        case .muteMicrophone:
            mixer.toggleInput()
            plate.show(mixer.isInputOff ? .text("mic.slash.fill", t("Мікрофон вимкнено", "Microphone off")) : .text("mic.fill", t("Мікрофон увімкнено", "Microphone on")))
        case .screenOff: Screen.toggle()
        case .nextOutput: if let device = mixer.chooseNext() { plate.show(.text(device.symbol, device.name)) }
        }
    }

    private func play() {
        Task {
            guard await music.hasTab() else { return Permission.toControl ? Self.press(16) : offerControl() }
            let wasPlaying = await music.ask()?.isPlaying ?? false
            music.toggle()
            plate.show(.text(wasPlaying ? "pause.fill" : "play.fill", music.playing?.title ?? "YouTube Music"))
        }
    }

    private func skip(_ symbol: String, _ name: String, key: Int, _ music: @escaping () -> Void) {
        Task {
            if await self.music.hasTab() { music() } else if Permission.toControl { Self.press(key) } else { return offerControl() }
            plate.show(.text(symbol, name))
        }
    }

    /// Without YouTube Music the key of the keyboard is pressed, and macOS knows whose music it is.
    private static func press(_ key: Int) {
        for state in [0xA, 0xB] {
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(state << 8)), timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: key << 16 | state << 8, data2: -1)?
                .cgEvent?.post(tap: .cghidEventTap)
        }
    }
}
