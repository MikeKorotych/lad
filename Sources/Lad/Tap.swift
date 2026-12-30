import Accelerate
import AudioToolbox
import CoreAudio
import Foundation
import LadCore
import Synchronization

/// Takes the sound of one app on its way to the output and plays it louder or quieter.
///
/// The tap lasts as long as this app, so if it quits or crashes, the sound goes its usual way again.
final class Tap {
    static let prefix = "com.mikekorotych.lad."

    struct Problem: Error { let step: String, status: OSStatus }

    let processes: [AudioObjectID]
    /// The first one keeps the time.
    let outputs: [AudioObjectID]
    private var tap = AudioObjectID(0), device = AudioObjectID(0), reader: AudioDeviceIOProcID?
    private let isListening: Bool
    private let sound = Sound()

    /// What the reading thread and the others share, without locks.
    private final class Sound: Sendable {
        let target = Atomic<UInt32>(Float(1).bitPattern)
        /// The loudest sample since the last question, before the fader.
        let peak = Atomic<UInt32>(0)
        let rounds = Atomic<Int>(0)
        /// The filters of the equalizer: the loudness first, then five numbers for each band. Nothing means no equalizer.
        nonisolated(unsafe) let shape = Atomic<UnsafeMutablePointer<Float>?>(nil)

        // Only the reading thread touches the rest.
        nonisolated(unsafe) var gain: Float = 1
        static let longest = 8192, bands = Curve.bands.count
        /// Two channels one after another.
        nonisolated(unsafe) let desk = UnsafeMutablePointer<Float>.allocate(capacity: longest * 2)
        /// What the filters remember: two numbers for each band of each channel.
        nonisolated(unsafe) let memory = UnsafeMutablePointer<Float>.allocate(capacity: bands * 4)

        /// What goes to each channel of the outputs, one after another: the left half, the right half, both, or nothing.
        static let widest = 256
        nonisolated(unsafe) let places = UnsafeMutablePointer<Int8>.allocate(capacity: widest)

        init() {
            memory.initialize(repeating: 0, count: Self.bands * 4)
            places.initialize(repeating: 3, count: Self.widest)
        }

        deinit {
            desk.deallocate()
            memory.deallocate()
            places.deallocate()
        }
    }

    /// A muted app needs nobody to read its sound: macOS drops it from the first sample on.
    let isSilent: Bool

    /// `isListening` leaves the app as loud as it is and plays nothing: only for checks.
    init(processes: [AudioObjectID], outputs: [AudioObjectID], gain: Float, isSilent: Bool = false, isListening: Bool = false) throws {
        self.isSilent = isSilent
        (self.processes, self.outputs, self.isListening) = (processes, outputs, isListening)
        sound.target.store(gain.bitPattern, ordering: .relaxed)
        // Starts where it has to be: the app has been heard at full volume a moment ago, and a slide down hides the seam.
        sound.gain = isListening ? 0 : 1
        do { try start() } catch { stop(); throw error }
    }

    deinit {
        stop()
        for shape in shapes { shape.deallocate() }
    }

    /// Kept for a while after they were replaced: the reading thread may still be busy with one.
    private var shapes: [UnsafeMutablePointer<Float>] = []

    var curve: Curve? {
        didSet {
            guard curve != oldValue else { return }
            guard let curve, !curve.isFlat else { return sound.shape.store(nil, ordering: .releasing) }
            let rate = Audio.rate(outputs[0]), numbers = [curve.headroom(rate: rate)] + curve.filters(rate: rate)
            let shape = UnsafeMutablePointer<Float>.allocate(capacity: numbers.count)
            for (index, number) in numbers.enumerated() { shape[index] = Float(number) }
            sound.shape.store(shape, ordering: .releasing)
            shapes.append(shape)
            // Sixty changes are at least half a second of dragging, and one portion of the sound takes a hundredth.
            if shapes.count > 60 { shapes.removeFirst().deallocate() }
        }
    }

    var gain: Float {
        get { Float(bitPattern: sound.target.load(ordering: .relaxed)) }
        set { sound.target.store(newValue.bitPattern, ordering: .relaxed) }
    }

    func takePeak() -> Float { Float(bitPattern: sound.peak.exchange(0, ordering: .relaxed)) }
    /// For `--check`: the channels of the device that plays, stream by stream.
    var widths: [Int] { Audio.widths(device) }
    var rounds: Int { sound.rounds.load(ordering: .relaxed) }

    private func start() throws {
        func check(_ status: OSStatus, _ step: String) throws { if status != noErr { throw Problem(step: step, status: status) } }
        let description = CATapDescription(stereoMixdownOfProcesses: processes)
        description.name = "Lad"
        description.isPrivate = true
        description.muteBehavior = isListening ? .unmuted : isSilent ? .muted : .mutedWhenTapped
        try check(AudioHardwareCreateProcessTap(description, &tap), "tap")
        if isSilent { return }
        let uids = outputs.compactMap { Audio.text($0, kAudioDevicePropertyDeviceUID) }
        guard let uid = uids.first, uids.count == outputs.count else { throw Problem(step: "output", status: -1) }
        place()
        let whole: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Lad", kAudioAggregateDeviceUIDKey: Self.prefix + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: uid, kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceIsStackedKey: false,
            // Waits for the first sound, so a quiet app does not keep the speakers awake.
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: uids.map { [kAudioSubDeviceUIDKey: $0, kAudioSubDeviceDriftCompensationKey: $0 != uid] as [String: Any] },
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
        ]
        try check(AudioHardwareCreateAggregateDevice(whole as CFDictionary, &device), "device")
        let sound = sound
        try check(AudioDeviceCreateIOProcIDWithBlock(&reader, device, nil) { _, input, _, output, _ in Self.play(input, output, sound) }, "reader")
        try check(AudioDeviceStart(device, reader), "start")
    }

    /// Every device gets the stereo on its first two channels; one speaker gets both halves.
    private func place() {
        var channel = 0
        for output in outputs {
            let width = max(1, Audio.widths(output).reduce(0, +))
            for at in 0..<width where channel + at < Sound.widest { sound.places[channel + at] = width == 1 ? 2 : at < 2 ? Int8(at) : 3 }
            channel += width
        }
    }

    private func stop() {
        if let reader {
            AudioDeviceStop(device, reader)
            AudioDeviceDestroyIOProcID(device, reader)
        }
        if device != 0 { AudioHardwareDestroyAggregateDevice(device) }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap) }
        (reader, device, tap) = (nil, 0, 0)
    }

    /// On the thread of the sound: no memory is asked for and nothing is waited for.
    private static func play(_ input: UnsafePointer<AudioBufferList>, _ output: UnsafeMutablePointer<AudioBufferList>, _ sound: Sound) {
        let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)), outputs = UnsafeMutableAudioBufferListPointer(output)
        for buffer in outputs { if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) } }
        sound.rounds.add(1, ordering: .relaxed)
        // The microphones of the output device come first, the tap is the last one.
        guard let source = inputs.last, let from = source.mData?.assumingMemoryBound(to: Float.self), source.mNumberChannels > 0 else { return }
        let channels = Int(source.mNumberChannels), frames = Int(source.mDataByteSize) / MemoryLayout<Float>.size / channels
        guard frames > 0 else { return }
        var peak: Float = 0
        vDSP_maxmgv(from, 1, &peak, vDSP_Length(frames * channels))
        if peak > Float(bitPattern: sound.peak.load(ordering: .relaxed)) { sound.peak.store(peak.bitPattern, ordering: .relaxed) }
        let count = min(frames, Sound.longest), desk = sound.desk, shape = sound.shape.load(ordering: .acquiring)
        for side in 0..<2 {
            let to = desk + side * Sound.longest, start = from + min(side, channels - 1)
            for frame in 0..<count { to[frame] = start[frame * channels] }
            if let shape { filter(to, count, shape + 1, sound.memory + side * Sound.bands * 2) }
        }
        // A jump of the gain would click, so it goes to its new value over this portion of the sound.
        let target = Float(bitPattern: sound.target.load(ordering: .relaxed)) * (shape?[0] ?? 1), step = (target - sound.gain) / Float(count)
        for side in 0..<2 {
            let to = desk + side * Sound.longest
            var gain = sound.gain
            for frame in 0..<count { to[frame] *= gain; gain += step }
        }
        sound.gain = target
        var channel = 0
        for buffer in outputs {
            let width = Int(buffer.mNumberChannels)
            guard let to = buffer.mData?.assumingMemoryBound(to: Float.self), width > 0 else { continue }
            let room = min(count, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size / width)
            for at in 0..<width where channel + at < Sound.widest {
                let place = sound.places[channel + at]
                if place < 2 {
                    let side = desk + Int(place) * Sound.longest
                    for frame in 0..<room { to[frame * width + at] = side[frame] }
                } else if place == 2 {
                    for frame in 0..<room { to[frame * width + at] = (desk[frame] + desk[Sound.longest + frame]) * 0.5 }
                }
            }
            channel += width
        }
    }

    private static func filter(_ data: UnsafeMutablePointer<Float>, _ count: Int, _ numbers: UnsafeMutablePointer<Float>, _ memory: UnsafeMutablePointer<Float>) {
        for band in 0..<Sound.bands {
            let n = numbers + band * 5, b0 = n[0], b1 = n[1], b2 = n[2], a1 = n[3], a2 = n[4]
            var first = memory[band * 2], second = memory[band * 2 + 1]
            if b0 == 1, b1 == 0, b2 == 0 { (first, second) = (0, 0) } else {
                for frame in 0..<count {
                    let x = data[frame], y = b0 * x + first
                    first = b1 * x - a1 * y + second
                    second = b2 * x - a2 * y
                    data[frame] = y
                }
            }
            // Numbers next to zero are very slow to count with.
            memory[band * 2] = abs(first) < 1e-15 ? 0 : first
            memory[band * 2 + 1] = abs(second) < 1e-15 ? 0 : second
        }
    }
}
