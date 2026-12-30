import CoreAudio
import Foundation
import Synchronization

/// Sets the volume of the devices away from the main thread. The sound system sometimes takes a few frames for one change, and a fader
/// that waits for it stutters. While one change is on its way only the newest of the next ones is kept.
final class VolumeWriter: Sendable {
    private struct Wish { var volume: Double, wakes: Bool }
    private struct Shared { var wishes: [AudioObjectID: Wish] = [:], isBusy = false }

    private let shared = Mutex(Shared())
    private let line = DispatchQueue(label: "com.mikekorotych.lad.volume", qos: .userInteractive)
    /// Everything asked for is done.
    private let onRest: @MainActor @Sendable () -> Void

    init(onRest: @escaping @MainActor @Sendable () -> Void) { self.onRest = onRest }

    var isBusy: Bool { shared.withLock { $0.isBusy } }

    /// `wakes`: a silent device that is turned up is heard again.
    func set(_ device: AudioObjectID, _ volume: Double, wakes: Bool) {
        let starts = shared.withLock { shared in
            shared.wishes[device] = Wish(volume: volume, wakes: wakes || shared.wishes[device]?.wakes == true)
            defer { shared.isBusy = true }
            return !shared.isBusy
        }
        if starts { line.async { self.work() } }
    }

    private func work() {
        while true {
            let wishes = shared.withLock { shared in
                defer { shared.wishes = [:] }
                if shared.wishes.isEmpty { shared.isBusy = false }
                return shared.wishes
            }
            if wishes.isEmpty { break }
            for (device, wish) in wishes {
                Audio.setVolume(device, wish.volume)
                if wish.wakes { Audio.setMuted(device, false) }
            }
        }
        DispatchQueue.main.async { MainActor.assumeIsolated { self.onRest() } }
    }
}
