import AppKit
import AudioToolbox
import CoreAudio
import LadCore

/// One row of the mixer.
struct Source: Identifiable, Equatable {
    let id: String, name: String, path: String
    var processes: [AudioObjectID]
    var isSounding: Bool
    var level: Level
    /// The device chosen for this app, by its lasting name.
    var route: String?
    /// The device that the app itself has chosen, when it is not the common one.
    var own: AudioObjectID?
    /// It also listens to a microphone: a call.
    var isTalking = false
}

/// A device that the whole Mac plays to. There is one, or several at once.
struct Part: Identifiable, Equatable {
    let device: Audio.Device
    /// `nil` when the device cannot change its volume.
    var volume: Double?
    var isMuted = false
    var id: String { device.uid }
}

/// Finds the apps that sound and keeps their faders.
@MainActor
final class Mixer: ObservableObject {
    @Published private(set) var sources: [Source] = []
    @Published private(set) var outputs: [Audio.Device] = []
    @Published private(set) var parts: [Part] = []
    @Published private(set) var ranking: Ranking = Saved.read("ranking") ?? .init()
    @Published var followsBest = UserDefaults.standard.bool(forKey: "followsBest") {
        didSet {
            UserDefaults.standard.set(followsBest, forKey: "followsBest")
            if followsBest { goToBest() }
        }
    }
    @Published private(set) var inputs: [Audio.Device] = []
    @Published private(set) var input = AudioObjectID(0)
    @Published private(set) var inputVolume: Double?
    @Published private(set) var isInputMuted = false
    /// The headset that wanted the microphone and did not get it.
    @Published private(set) var refused: Audio.Device?
    @Published var guardsMic = UserDefaults.standard.object(forKey: "guardsMic") as? Bool ?? true { didSet { UserDefaults.standard.set(guardsMic, forKey: "guardsMic") } }

    /// The equalizer has a curve for every device: headphones and speakers need different ones.
    @Published private(set) var curves: [String: Curve] = Saved.read("curves") ?? [:]
    @Published var isEqualizing = UserDefaults.standard.bool(forKey: "isEqualizing") {
        didSet {
            if CommandLine.arguments.contains("--demo") { return }
            UserDefaults.standard.set(isEqualizing, forKey: "isEqualizing")
            if isEqualizing, hearing != .yes { ask() } else { tune() }
        }
    }
    @Published private(set) var routes: [String: String] = Saved.read("routes") ?? [:]

    @Published private(set) var hearing = Permission.toHear
    @Published private(set) var problem: String?
    @Published private(set) var listeners: [Listener] = []
    var onListeners: () -> Void = {}

    private var levels: [String: Level] = Saved.read("levels") ?? [:]
    private var taps: [String: Tap] = [:]
    private var heard: [String: Date] = [:]
    private var watches: [Audio.Watch] = [], volumeWatches: [Audio.Watch] = [], inputWatches: [Audio.Watch] = [], rateWatches: [AudioObjectID: Audio.Watch] = [:]
    private var mic = MicGuard(), auto = AutoSwitch()
    /// What macOS plays to: a real device, or the one made here of several.
    private var output = AudioObjectID(0)
    /// How loud a microphone was before it was turned down to nothing.
    private var heardAt: [AudioObjectID: Double] = [:]
    private var joined: AudioObjectID?, joinedAt = Date.distantPast, joining: Task<Void, Never>?
    private var awaited: Task<Void, Never>?
    private var processWatches: [AudioObjectID: [Audio.Watch]] = [:]
    private var owners: [AudioObjectID: (key: String, name: String, path: String)?] = [:]
    private var again: Task<Void, Never>?
    private static let memory: TimeInterval = 30

    func start() {
        Audio.partLeftovers()
        watches = [
            .init(Audio.system, Audio.address(kAudioHardwarePropertyProcessObjectList)) { [weak self] in self?.look() },
            .init(Audio.system, Audio.address(kAudioHardwarePropertyDefaultOutputDevice)) { [weak self] in self?.outputChanged() },
            .init(Audio.system, Audio.address(kAudioHardwarePropertyDevices)) { [weak self] in self?.devicesChanged() },
            .init(Audio.system, Audio.address(kAudioHardwarePropertyDefaultInputDevice)) { [weak self] in self?.inputChanged() },
        ]
        inputs = Audio.devices(isInput: true)
        input = Audio.input
        mic.start(inputs.map(Self.mic), current: inputs.first { $0.id == input }?.uid)
        watchInput()
        outputChanged()
    }

    // MARK: The whole Mac

    var isMuted: Bool { !parts.isEmpty && parts.allSatisfy(\.isMuted) }

    private let isDemo = CommandLine.arguments.contains("--demo")

    func set(_ level: Level, for part: Part) {
        if isDemo { return parts = parts.map { $0.id == part.id ? Part(device: $0.device, volume: level.place, isMuted: level.isMuted) : $0 } }
        let id = part.device.id
        if level.isMuted != part.isMuted {
            Audio.setMuted(id, level.isMuted)
            return readVolume()
        }
        // The fader goes with the hand, and the device follows.
        let wakes = level.place > 0 && part.isMuted
        writer.set(id, level.place, wakes: wakes)
        if let index = parts.firstIndex(where: { $0.id == part.id }) { parts[index] = Part(device: part.device, volume: level.place, isMuted: part.isMuted && !wakes) }
    }

    private lazy var writer = VolumeWriter { [weak self] in self?.volumeChanged() }

    /// Our own change that is still on its way is no news.
    private func volumeChanged() { if !writer.isBusy { readVolume() } }

    /// The wheel over the icon moves all the devices that play now.
    func turn(by step: Double) {
        for part in parts { if let volume = part.volume { set(Level(place: min(1, max(0, volume + step))), for: part) } }
    }

    /// The slide on the trackpad: `by` is counted from where the devices stood at its beginning, so no rounding adds up.
    func slide(from start: [Part], by way: Double) {
        for old in start { if let volume = old.volume, let part = parts.first(where: { $0.id == old.id }) { set(Level(place: min(1, max(0, volume + way))), for: part) } }
    }

    func toggleMute() {
        let isOff = !isMuted
        for part in parts where part.isMuted != isOff { set(Level(place: part.volume ?? 1, isMuted: isOff), for: part) }
    }

    /// The next one in the list, and from the last one back to the first.
    func chooseNext() -> Audio.Device? {
        guard outputs.count > 1 else { return nil }
        let index = outputs.firstIndex { $0.id == parts.first?.device.id } ?? -1, next = outputs[(index + 1) % outputs.count]
        choose(next)
        return next
    }

    func choose(_ device: Audio.Device) {
        if isDemo { return parts = [Part(device: device, volume: 0.5)] }
        auto.choseByHand()
        Audio.choose(device.id)
    }

    private func readVolume() {
        let new = parts.map { Part(device: $0.device, volume: Audio.volume($0.device.id), isMuted: Audio.isMuted($0.device.id)) }
        if new != parts { parts = new }
    }

    private func readOutputs() {
        let there = Audio.devices(isInput: false)
        var new = ranking
        // On the first day the one in use is the best.
        if new.uids.isEmpty, let now = there.first(where: { $0.id == Audio.output }) { new.meet([now.uid]) }
        new.meet(there.map(\.uid))
        keep(new)
        outputs = new.sorted(there, by: \.uid)
    }

    private func keep(_ new: Ranking) {
        guard new != ranking else { return }
        ranking = new
        Saved.write(new, "ranking")
    }

    private func devicesChanged() {
        readOutputs()
        rateWatches = rateWatches.filter { id, _ in outputs.contains { $0.id == id } }
        if joined != nil {
            let left = parts.map(\.device).filter(outputs.contains)
            if left.count < parts.count { play(on: left) }
        }
        steer()
        inputChanged()
        look()
    }

    // MARK: The best device

    func move(_ uid: String, to other: String) {
        var new = ranking
        new.move(uid, to: other)
        keep(new)
        outputs = new.sorted(outputs, by: \.uid)
    }

    /// The person has put the rows into a new order.
    func ranked() { if followsBest { goToBest() } }

    private func goToBest() { if !isDemo, joined == nil, let best = outputs.first, best.id != output { Audio.choose(best.id) } }

    private func steer() {
        // Several devices together are a wish of the person too.
        if let best = auto.look(outputs.map(\.uid), current: parts.first?.id, isOn: followsBest && joined == nil), let device = device(best) { Audio.choose(device.id) }
    }

    // MARK: Several together

    func add(_ device: Audio.Device) {
        let now = parts.map(\.device)
        if !now.contains(device) { play(on: now + [device]) }
    }

    func drop(_ device: Audio.Device) { play(on: parts.map(\.device).filter { $0 != device }) }

    private func play(on devices: [Audio.Device]) {
        if isDemo { return parts = devices.map { one in parts.first { $0.device == one } ?? Part(device: one, volume: 0.5) } }
        auto.choseByHand()
        guard devices.count > 1 else {
            // The joined device goes away as soon as the sound has left it.
            joining?.cancel()
            joinedAt = .distantPast
            if let one = devices.first { Audio.choose(one.id) } else { separate() }
            return
        }
        guard let new = Audio.join(devices) else {
            problem = t("Не вдалося об’єднати пристрої", "Could not join the devices")
            return
        }
        let old = joined
        (joined, joinedAt) = (new, Date())
        parts = devices.map { Part(device: $0) }
        readVolume()
        joining?.cancel()
        joining = Task { [weak self] in
            // A device that has just been made is not taken at once.
            for _ in 0..<30 where Audio.output != new && !Task.isCancelled {
                Audio.choose(new)
                try? await Task.sleep(for: .milliseconds(50))
            }
            if let old { Audio.part(old) }
            guard !Task.isCancelled else { return }
            self?.joinedAt = .distantPast
            self?.outputChanged()
        }
    }

    private func separate() {
        joining?.cancel()
        if let joined { Audio.part(joined) }
        joined = nil
    }

    /// Before quitting: the sound goes back to a real device.
    func stop() {
        taps = [:]
        guard joined != nil else { return }
        if let first = parts.first { Audio.choose(first.device.id) }
        separate()
    }

    /// A device that has just been connected needs a moment before the sound can go there.
    func chooseWhenReady(address: String) {
        awaited?.cancel()
        awaited = Task { [weak self] in
            for _ in 0..<60 {
                if Task.isCancelled { return }
                if let device = self?.outputs.first(where: { $0.uid.uppercased().hasPrefix(address) }) { self?.choose(device); return }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    // MARK: The microphone

    private static func mic(_ device: Audio.Device) -> MicGuard.Mic { .init(uid: device.uid, isBluetooth: device.isBluetooth, isBuiltIn: device.isBuiltIn) }

    func chooseInput(_ device: Audio.Device) {
        refused = nil
        // Told first, so the change that comes back is known to be the wish of the person.
        _ = mic.look(inputs.map(Self.mic), current: device.uid, isOn: false, byPerson: true)
        Audio.choose(device.id, isInput: true)
    }

    private func inputChanged() {
        inputs = Audio.devices(isInput: true)
        let now = Audio.input, current = inputs.first { $0.id == now }
        if let back = mic.look(inputs.map(Self.mic), current: current?.uid, isOn: guardsMic), let device = inputs.first(where: { $0.uid == back }) {
            refused = current
            Audio.choose(device.id, isInput: true)
            input = device.id
        } else {
            input = now
            if let gone = refused, !inputs.contains(where: { $0.uid == gone.uid }) || gone.id == now { refused = nil }
        }
        watchInput()
    }

    func dismissRefused() { refused = nil }

    /// Not every microphone has a switch of its own; such a one is turned down to nothing.
    func toggleInput() {
        let isOff = isInputMuted || inputVolume == 0
        Audio.setMuted(input, !isOff, isInput: true)
        readInput()
        if isOff {
            if inputVolume == 0 { Audio.setVolume(input, heardAt[input] ?? 0.7, isInput: true) }
        } else if !isInputMuted {
            heardAt[input] = inputVolume
            Audio.setVolume(input, 0, isInput: true)
        }
        readInput()
    }

    var isInputOff: Bool { isInputMuted || inputVolume == 0 }

    private func watchInput() {
        readInput()
        inputWatches = [Audio.volumeAddress(true), Audio.muteAddress(true)].map { .init(input, $0) { [weak self] in self?.readInput() } }
    }

    private func readInput() { (inputVolume, isInputMuted) = (Audio.volume(input, isInput: true), Audio.isMuted(input, isInput: true)) }

    func setInput(_ level: Level) {
        if level.isMuted != isInputMuted { Audio.setMuted(input, level.isMuted, isInput: true) } else { Audio.setVolume(input, level.place, isInput: true) }
        readInput()
    }

    // MARK: Where and how

    func device(_ uid: String?) -> Audio.Device? { uid.flatMap { uid in outputs.first { $0.uid == uid } } }

    /// `nil` follows the whole Mac.
    func send(_ id: String, to uid: String?) {
        routes[id] = uid
        Saved.write(routes, "routes")
        if uid != nil, hearing != .yes { ask() }
        look()
    }

    func setCurve(_ curve: Curve, for uid: String) {
        curves[uid] = curve.isFlat ? nil : curve
        Saved.write(curves, "curves")
        tune()
    }

    private func outputChanged() {
        readOutputs()
        output = Audio.output
        if joined != nil, joined != output {
            // Still on its way there.
            if Date().timeIntervalSince(joinedAt) < 3 { return }
            separate()
        }
        if joined == nil { parts = outputs.filter { $0.id == output }.map { Part(device: $0) } }
        readVolume()
        volumeWatches = parts.flatMap { part in
            [Audio.volumeAddress(false), Audio.muteAddress(false)].map { address in .init(part.device.id, address) { [weak self] in self?.volumeChanged() } }
        }
        steer()
        look()
    }

    private func renew() {
        taps = [:]
        look()
    }

    // MARK: The apps

    func set(_ level: Level, for source: Source) {
        levels[source.id] = level.isUntouched ? nil : level
        Saved.write(levels, "levels")
        if let index = sources.firstIndex(where: { $0.id == source.id }) { sources[index].level = level }
        if !level.isUntouched, hearing != .yes { return ask() }
        tune()
    }

    func reset() {
        (levels, routes) = ([:], [:])
        Saved.write(levels, "levels")
        Saved.write(routes, "routes")
        look()
    }

    func ask() {
        hearing = Permission.toHear
        switch hearing {
        case .yes: tune()
        case .no: Permission.openSettings("Privacy_AudioCapture")
        case .unknown:
            Permission.askToHear { [weak self] _ in
                self?.hearing = Permission.toHear
                self?.tune()
            }
        }
    }

    /// The permission may have been given in System Settings meanwhile.
    func panelAppeared() {
        hearing = Permission.toHear
        look()
    }

    /// `--demo`: made-up devices and apps for the pictures.
    func pretend() {
        func device(_ id: AudioObjectID, _ name: String, _ kind: UInt32) -> Audio.Device { .init(id: id, uid: name, name: name, transport: kind) }
        let mac = device(1, "MacBook Pro Speakers", kAudioDeviceTransportTypeBuiltIn), speaker = device(2, "Marshall Emberton", kAudioDeviceTransportTypeBluetooth)
        outputs = [device(3, "AirPods Pro", kAudioDeviceTransportTypeBluetooth), speaker, mac, device(4, "Studio Display", kAudioDeviceTransportTypeDisplayPort)]
        ranking = Ranking(outputs.map(\.uid))
        parts = CommandLine.arguments.contains("--one") ? [Part(device: mac, volume: 0.55)] : [Part(device: mac, volume: 0.55), Part(device: speaker, volume: 0.35)]
        inputs = [device(5, "MacBook Pro Microphone", kAudioDeviceTransportTypeBuiltIn), device(6, "Marshall Emberton", kAudioDeviceTransportTypeBluetooth)]
        (input, inputVolume, refused) = (5, 0.7, inputs[1])
        (hearing, isEqualizing) = (.yes, true)
        curves = [mac.uid: Preset.electronic.curve]
        listeners = [Listener(name: "Zoom", isSounding: true)]
        sources = [("Safari", "/Applications/Safari.app", 1.0, false, true), ("Telegram", "/Applications/Telegram.app", 0.4, false, true), ("Discord", "/Applications/Discord.app", 0.7, true, false)]
            .map { Source(id: $0.0, name: $0.0, path: $0.1, processes: [], isSounding: $0.4, level: Level(place: $0.2, isMuted: $0.3), route: $0.0 == "Telegram" ? "AirPods Pro" : nil) }
    }

    /// For `--check`: how many times the sound was taken since the tap was made.
    func rounds(_ id: String) -> Int? { taps[id]?.rounds }
    private(set) var made = 0

    func look() {
        let ids = Audio.list(Audio.system, kAudioHardwarePropertyProcessObjectList), alive = Set(ids), now = Date()
        for gone in Set(processWatches.keys).subtracting(alive) { (processWatches[gone], owners[gone]) = (nil, nil) }
        var found: [String: Source] = [:], ears: [String: Listener] = [:]
        for id in ids {
            guard let owner = owner(of: id) else { continue }
            if processWatches[id] == nil {
                processWatches[id] = [kAudioProcessPropertyIsRunningOutput, kAudioProcessPropertyIsRunningInput, kAudioProcessPropertyDevices].map { selector in
                    .init(id, Audio.address(selector)) { [weak self] in self?.look() }
                }
            }
            let isSounding = Audio.flag(id, kAudioProcessPropertyIsRunningOutput)
            if isSounding { heard[owner.key] = now }
            var source = found[owner.key] ?? Source(id: owner.key, name: owner.name, path: owner.path, processes: [], isSounding: false, level: levels[owner.key] ?? Level(), route: routes[owner.key])
            source.processes.append(id)
            source.isSounding = source.isSounding || isSounding
            if isSounding {
                let devices = Audio.list(id, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeOutput)
                if !devices.contains(output), !parts.contains(where: { devices.contains($0.device.id) }), let own = devices.first(where: { one in outputs.contains { $0.id == one } }) { source.own = own }
            }
            found[owner.key] = source
            if Audio.flag(id, kAudioProcessPropertyIsRunningInput) { ears[owner.key] = Listener(name: owner.name, isSounding: false) }
        }
        for key in ears.keys where found[key]?.isSounding == true {
            ears[key]?.isSounding = true
            found[key]?.isTalking = true
        }
        // A row stays for a while after the sound has stopped, and as long as its fader is moved: otherwise there is no way back.
        let shown = found.values.filter { $0.isSounding || !$0.level.isUntouched || $0.route != nil || now.timeIntervalSince(heard[$0.id] ?? .distantPast) < Self.memory }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if shown != sources { sources = shown }
        let new = ears.values.sorted { $0.name < $1.name }
        if new != listeners {
            listeners = new
            onListeners()
        }
        tune()
        again?.cancel()
        if shown.contains(where: { source in !source.isSounding && (source.level.isUntouched || (taps[source.id]?.rounds ?? 0) > 0) }) {
            again = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.memory + 1))
                if !Task.isCancelled { self?.look() }
            }
        }
    }

    /// Makes the taps agree with the faders.
    private func tune() {
        guard hearing == .yes, output != 0 else {
            taps = [:]
            return
        }
        // Also for an app that is silent now: made only when the sound has begun, a tap would let its beginning through.
        var wanted: [(source: Source, outputs: [AudioObjectID], curve: Curve?)] = []
        for source in sources {
            let usual = source.own.map { [$0] } ?? parts.map(\.device.id), target = device(source.route).map { [$0.id] } ?? usual
            if target.isEmpty { continue }
            // A call stays as it is: an equalizer for music does no good to voices.
            let curve = isEqualizing && !source.isTalking ? outputs.first { $0.id == target[0] }.flatMap { curves[$0.uid] } : nil
            if !source.level.isUntouched || target != usual || curve != nil { wanted.append((source, target, curve)) }
        }
        for id in Set(taps.keys).subtracting(wanted.map(\.source.id)) { taps[id] = nil }
        var trouble: String?
        for (source, outputs, curve) in wanted {
            let isSilent = source.level.gain == 0
            if let tap = taps[source.id], tap.processes == source.processes, tap.outputs == outputs, tap.isSilent == isSilent {
                tap.gain = source.level.gain
                tap.curve = curve
                // After the first sound the reader goes on through the silence. A new one waits again and lets the speakers sleep.
                let isDone = !source.isSounding && !isSilent && tap.rounds > 0 && Date().timeIntervalSince(heard[source.id] ?? .distantPast) >= Self.memory
                if !isDone { continue }
            }
            taps[source.id] = nil
            made += 1
            do {
                let tap = try Tap(processes: source.processes, outputs: outputs, gain: source.level.gain, isSilent: isSilent)
                tap.curve = curve
                taps[source.id] = tap
                // Another rate means another shape of the sound, so the taps are made anew.
                for output in outputs where rateWatches[output] == nil { rateWatches[output] = .init(output, Audio.address(kAudioDevicePropertyNominalSampleRate)) { [weak self] in self?.renew() } }
            } catch {
                trouble = t("Не вдалося взяти звук: \(source.name)", "Could not take the sound of \(source.name)") + ((error as? Tap.Problem).map { " (\($0.step) \($0.status))" } ?? "")
            }
        }
        if problem != trouble { problem = trouble }
    }

    private func owner(of id: AudioObjectID) -> (key: String, name: String, path: String)? {
        if let known = owners[id] { return known }
        guard let pid = Audio.get(id, Audio.address(kAudioProcessPropertyPID), pid_t(0)), pid > 0 else { return nil }
        var result: (key: String, name: String, path: String)?
        if pid != getpid(), let owner = Owner(pid: pid) {
            let shown = FileManager.default.displayName(atPath: owner.path)
            result = (Bundle(path: owner.path)?.bundleIdentifier ?? owner.path, shown.hasSuffix(".app") ? String(shown.dropLast(4)) : shown, owner.path)
        }
        owners[id] = .some(result)
        return result
    }
}

/// Small things that outlive the app.
enum Saved {
    static func read<Value: Decodable>(_ key: String) -> Value? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    /// What is moved for a picture must not stay in the real settings.
    static func write<Value: Encodable>(_ value: Value, _ key: String) { if !CommandLine.arguments.contains("--demo") { UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key) } }
}
