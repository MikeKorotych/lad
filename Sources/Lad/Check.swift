import AppKit
import CoreAudio
import Foundation
import LadCore

/// Proves the tap on a real sound: starts `afplay` with a quiet tone and measures what the tap hears. Run it as
/// `open -W build/Lad.app --args --check <result file>`, because macOS gives the permission to the app and not to the terminal.
enum Check {
    static func run() {
        var lines: [String] = []
        func say(_ line: String) { lines.append(line) }
        defer {
            let text = lines.joined(separator: "\n") + "\n"
            if let path = CommandLine.arguments.last, path.hasPrefix("/") { try? text.write(toFile: path, atomically: true, encoding: .utf8) } else { print(text) }
        }
        say("permission: \(Permission.toHear)")
        if Permission.toHear == .unknown {
            Permission.askToHear { _ in }
            for _ in 0..<240 where Permission.toHear == .unknown { RunLoop.main.run(until: Date() + 0.25) }
            say("after the question: \(Permission.toHear)")
        }
        guard Permission.toHear == .yes else { return }
        let tone = FileManager.default.temporaryDirectory.appending(path: "lad-tone.wav")
        guard (try? wave().write(to: tone)) != nil else { return say("no tone") }
        let player = Process()
        player.executableURL = URL(filePath: "/usr/bin/afplay")
        player.arguments = [tone.path]
        guard (try? player.run()) != nil else { return say("no player") }
        defer { player.terminate() }
        var object: AudioObjectID?
        for _ in 0..<50 where object == nil {
            usleep(100_000)
            object = Audio.list(Audio.system, kAudioHardwarePropertyProcessObjectList).first { Audio.get($0, Audio.address(kAudioProcessPropertyPID), pid_t(0)) == player.processIdentifier && Audio.flag($0, kAudioProcessPropertyIsRunningOutput) }
        }
        guard let object else { return say("the player does not sound") }
        do {
            // Muted from the start: the check itself is not heard.
            var tap: Tap? = try Tap(processes: [object], outputs: [Audio.output], gain: 0)
            usleep(1_000_000)
            _ = tap?.takePeak()
            usleep(1_000_000)
            say("heard by the tap: \(tap!.takePeak()) (the tone is 0.02), rounds \(tap!.rounds)")
            // A second tap on this app hears what the first one sends to the speakers.
            for place in [1.0, 0.5, 0.0] {
                tap?.gain = Level(place: place).gain
                usleep(300_000)
                guard let own = own() else { say("own sound is not listed"); break }
                let ear = try Ear(own, output: Audio.output)
                usleep(700_000)
                _ = ear.tap.takePeak()
                usleep(500_000)
                say("fader \(place): expected \(0.02 * Level(place: place).gain), goes out \(ear.tap.takePeak())")
            }
            tap?.gain = 1
            // The tone is at 440 Hz, and this curve lifts it: what goes out has to agree with what the graph shows.
            let curve = Curve([0, 0, 0, 6, 9, 6, 0, 0, 0, 0]), rate = Audio.rate(Audio.output)
            tap?.curve = curve
            if let own = own() {
                let ear = try Ear(own, output: Audio.output)
                usleep(700_000)
                _ = ear.tap.takePeak()
                usleep(500_000)
                say("equalizer: expected \(0.02 * curve.headroom(rate: rate) * pow(10, curve.response(at: 440, rate: rate) / 20)), goes out \(ear.tap.takePeak())")
            }
            tap = nil
            for devices in [Audio.devices(isInput: false).filter { $0.id != Audio.output }.prefix(1), Audio.devices(isInput: false).prefix(3)] where !devices.isEmpty {
                let far = try Tap(processes: [object], outputs: devices.map(\.id), gain: 0.25)
                usleep(1_200_000)
                let there = own().map { Audio.list($0, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeOutput) } ?? []
                say("sent to \(devices.map(\.name)): rounds \(far.rounds), heard \(far.takePeak()), channels \(devices.map { Audio.widths($0.id) }), together \(far.widths), running \(devices.map { Audio.flag($0.id, kAudioDevicePropertyDeviceIsRunningSomewhere) }), devices of the process \(there.count)")
            }
            say("released")
        } catch { say("failed: \(error)") }
        MainActor.assumeIsolated { mixer(player.processIdentifier, say) }
    }

    private static func own() -> AudioObjectID? {
        Audio.list(Audio.system, kAudioHardwarePropertyProcessObjectList).first { Audio.get($0, Audio.address(kAudioProcessPropertyPID), pid_t(0)) == getpid() }
    }

    /// The same tone through the real mixer: a tap comes with the fader, stays one, follows the output and goes at 100 %.
    @MainActor private static func mixer(_ pid: pid_t, _ say: (String) -> Void) {
        func wait(_ seconds: Double) { RunLoop.main.run(until: Date() + seconds) }
        let mixer = Mixer()
        mixer.start()
        func row() -> Source? { mixer.sources.first { $0.processes.contains { Audio.get($0, Audio.address(kAudioProcessPropertyPID), pid_t(0)) == pid } } }
        for _ in 0..<20 where row() == nil { wait(0.25) }
        guard let source = row() else { return say("mixer: the tone has no row, there are \(mixer.sources.map(\.path))") }
        let before = source.level
        defer { mixer.set(before, for: source) }
        func tell(_ what: String) { say("mixer, \(what): taps made \(mixer.made), rounds \(mixer.rounds(source.id).map(String.init) ?? "no tap"), \(mixer.problem ?? "no trouble")") }
        mixer.set(Level(place: 0.5), for: source); wait(1.5); tell("50 %")
        mixer.set(Level(place: 0.3), for: source); wait(1); tell("30 %")
        mixer.set(Level(place: 0.3, isMuted: true), for: source); wait(1); tell("muted")
        mixer.set(Level(place: 0.3), for: source); wait(1); tell("30 % again")
        let home = Audio.output
        if let other = mixer.outputs.first(where: { $0.id != home }) {
            mixer.choose(other); wait(2); tell("another output, is there \(Audio.output == other.id)")
            Audio.choose(home); wait(2); tell("back, is there \(Audio.output == home)")
        }
        if let other = mixer.outputs.first(where: { $0.id != home }) {
            mixer.send(source.id, to: other.uid); wait(1.5); tell("this app to \(other.name)")
            mixer.send(source.id, to: nil); wait(1); tell("this app back")
        }
        mixer.set(Level(), for: source); wait(0.5); tell("100 %")
        guard let other = mixer.outputs.first(where: { $0.id != home }) else { return }
        func running() -> [Bool] { mixer.parts.map { Audio.flag($0.device.id, kAudioDevicePropertyDeviceIsRunningSomewhere) } }
        func state() -> String { "parts \(mixer.parts.map { "\($0.device.name) \($0.volume.map(Format.percent) ?? "no volume")" }), running \(running()), macOS plays to \(Audio.text(Audio.output, kAudioObjectPropertyName) ?? "?")" }
        mixer.add(other); wait(3); say("together: channels for the apps \(Audio.widths(Audio.output)) (2 means that everyone gets the same), \(state()), row \(mixer.sources.first { $0.id == source.id }?.own.map { "own \($0)" } ?? "usual")"); tell("together, untouched")
        mixer.set(Level(place: 0.3), for: source); wait(1.5); tell("together, 30 %")
        mixer.set(Level(), for: source)
        mixer.drop(other); wait(2); say("alone again: \(state()), is home \(Audio.output == home)")
        mixer.add(other); wait(2); mixer.stop(); wait(1)
        say("after quitting: is home \(Audio.output == home), leftovers \(Audio.list(Audio.system, kAudioHardwarePropertyDevices).filter { Audio.text($0, kAudioDevicePropertyDeviceUID)?.hasPrefix(Tap.prefix + "together.") == true }.count)")
    }

    /// Reads the page of YouTube Music and changes nothing there. Only numbers are printed: `--check-music <result file>`.
    @MainActor static func music() async {
        let page = MusicPage(), start = Date()
        page.watch(true)
        // The first time macOS asks about Chrome, and somebody has to answer.
        while page.state == .looking || page.state == .problem(.silent), Date().timeIntervalSince(start) < 60 { try? await Task.sleep(for: .milliseconds(100)) }
        var lines = ["state after \(Int(Date().timeIntervalSince(start) * 1000)) ms: " + (page.playing.map { "ready, playing \($0.isPlaying), signed in \($0.isSignedIn), \(Clock.text($0.length)), picture \($0.art != nil)" } ?? "\(page.state)")]
        if page.playing != nil {
            page.loadLists()
            page.search("Hällas Star Rider")
            for _ in 0..<150 where page.lists == nil || page.found == nil || page.queue.tracks.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
            lines += ["queue \(page.queue.tracks.count), current \(page.queue.current), with titles \(page.queue.tracks.filter { !$0.title.isEmpty }.count), with pictures \(page.queue.tracks.filter { $0.art != nil }.count)", "playlists \(page.lists?.count ?? -1), can be mixed \(page.lists?.filter { $0.shuffle != nil }.count ?? -1), found \(page.found?.count ?? -1), \(page.trouble ?? page.queueTrouble ?? "no trouble")"]
        }
        let text = lines.joined(separator: "\n") + "\n"
        if let path = CommandLine.arguments.last, path.hasPrefix("/") { try? text.write(toFile: path, atomically: true, encoding: .utf8) } else { print(text) }
        exit(0)
    }

    /// Does what the fingers would ask for, looks what came of it, and puts everything back: `--check-gestures <result file>`.
    @MainActor static func gestures() async {
        let mixer = Mixer(), gestures = Gestures(mixer: mixer, music: MusicPage())
        mixer.start()
        var lines = ["may hold clicks and scrolls back: \(Permission.toControl)"]
        func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        func volume() -> Double { mixer.parts.first?.volume ?? -1 }
        func slide(_ edge: PadEdge, _ way: Double) async {
            for _ in 0..<20 { gestures.heed(.slide(edge, way / 20)); await wait(0.016) }
            gestures.heed(.slideEnded(edge))
            await wait(0.4)
        }
        let loud = volume(), light = Screen.brightness ?? -1
        await slide(.left, 0.1); lines.append("volume \(loud) → \(volume()), expected \(loud + 0.125)")
        await slide(.left, -0.1); lines.append("volume back → \(volume())")
        await slide(.right, -0.2); lines.append("brightness \(light) → \(Screen.brightness ?? -1), expected \(light - 0.25)")
        await slide(.right, 0.2); lines.append("brightness back → \(Screen.brightness ?? -1)")
        gestures.act(.screenOff); await wait(0.7); let dark = Screen.brightness ?? -1
        gestures.act(.screenOff); await wait(0.7); lines.append("dark \(dark), and again \(Screen.brightness ?? -1)")
        Screen.brightness = light
        // The pointer is pushed while two made-up fingers slide, and it has to stay; then it has to be free again.
        func place() -> CGPoint { CGEvent(source: nil)?.location ?? .zero }
        func push(_ x: Double) { CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: place().x + x, y: place().y), mouseButton: .left)?.post(tap: .cghidEventTap) }
        func finger(_ step: Int) -> [Finger] { [Finger(id: 1, x: 0.05, y: 0.3 + Double(step) * 0.005), Finger(id: 2, x: 0.2, y: 0.3 + Double(step) * 0.005)] }
        TouchReader.shared.onEvents = { for event in $0 { gestures.heed(event) } }
        TouchReader.shared.start(edges: [.left], corners: [], touches: 2, zones: .usual(touches: 2))
        let home = place(), before = volume()
        var far = 0.0, longest = 0.0
        for step in 0..<40 {
            TouchReader.shared.take(finger(step)); push(4); await wait(0.004)
            TouchReader.shared.take(finger(step)); far = max(far, hypot(place().x - home.x, place().y - home.y))
            let start = Date(); await wait(0.008); longest = max(longest, Date().timeIntervalSince(start) - 0.008)
        }
        let after = volume()
        TouchReader.shared.take([]); push(5); await wait(0.1)
        lines.append("pointer: went \(far) during the slide, \(place().x - home.x) after it; volume \(before) → \(after), longest pause \(Int(longest * 1000)) ms")
        TouchReader.shared.stop()
        await wait(0.3); if let part = mixer.parts.first { mixer.set(Level(place: before), for: part) }; await wait(0.3); lines.append("volume back → \(volume())")
        if Permission.toControl {
            // A short flick goes to the app from before, and the next one comes back.
            func front() -> Int? {
                (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).first { $0[kCGWindowLayer as String] as? Int == 0 }?[kCGWindowOwnerPID as String] as? Int
            }
            func flick(back: Int = 0) async {
                for _ in 0..<6 { gestures.heed(.slide(.bottom, 0.01)) }
                await wait(0.3)
                for _ in 0..<back { gestures.heed(.slide(.bottom, -0.01)) }
                await wait(0.1); gestures.heed(.slideEnded(.bottom)); await wait(1)
            }
            let first = front()
            await flick(back: 9); let same = front() == first
            await flick(); let other = front() != first
            await flick(); lines.append("apps: there and back in one slide stays \(same), a flick switches \(other), the next one returns \(front() == first), command still pressed \(CGEventSource.keyState(.combinedSessionState, key: 55))")
        }
        if mixer.listeners.isEmpty {
            let before = (mixer.isInputMuted, mixer.inputVolume)
            gestures.act(.muteMicrophone); await wait(0.3); let off = mixer.isInputOff
            gestures.act(.muteMicrophone); await wait(0.3); lines.append("microphone \(before) → off \(off) → \((mixer.isInputMuted, mixer.inputVolume))")
        }
        mixer.stop()
        let text = lines.joined(separator: "\n") + "\n"
        if let path = CommandLine.arguments.last, path.hasPrefix("/") { try? text.write(toFile: path, atomically: true, encoding: .utf8) } else { print(text) }
        exit(0)
    }

    private final class Ear {
        let tap: Tap
        init(_ object: AudioObjectID, output: AudioObjectID) throws { tap = try Tap(processes: [object], outputs: [output], gain: 0, isListening: true) }
    }

    /// 440 Hz at 2 % of the full scale, 90 seconds.
    private static func wave() -> Data {
        let rate = 48_000, count = rate * 90
        var data = Data()
        func add<Value>(_ value: Value) { withUnsafeBytes(of: value) { data.append(contentsOf: $0) } }
        data.append(Data("RIFF".utf8)); add(UInt32(36 + count * 2)); data.append(Data("WAVEfmt ".utf8))
        add(UInt32(16)); add(UInt16(1)); add(UInt16(1)); add(UInt32(rate)); add(UInt32(rate * 2)); add(UInt16(2)); add(UInt16(16))
        data.append(Data("data".utf8)); add(UInt32(count * 2))
        for index in 0..<count { add(Int16(sin(Double(index) * 2 * .pi * 440 / Double(rate)) * 0.02 * 32767)) }
        return data
    }
}
