import CoreGraphics
import Foundation

/// The brightness of the screen of the MacBook. There is no public way; these calls are what the keys of the keyboard use.
@MainActor
enum Screen {
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private static let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)

    /// `nil` with the lid closed or on a Mac without a screen of its own.
    private static var own: CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return nil }
        return ids.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    static var brightness: Double? {
        get {
            guard let own, let call = dlsym(library, "DisplayServicesGetBrightness") else { return nil }
            var value: Float = 0
            return unsafeBitCast(call, to: Get.self)(own, &value) == 0 ? Double(value) : nil
        }
        set {
            guard let newValue, let own, let call = dlsym(library, "DisplayServicesSetBrightness") else { return }
            _ = unsafeBitCast(call, to: Set.self)(own, Float(min(1, max(0, newValue))))
        }
    }

    /// Dark, and back to what it was. Remembered on the disk: the app may be started anew in between.
    static func toggle() {
        guard let now = brightness else { return }
        if now > 0.01 {
            UserDefaults.standard.set(now, forKey: "brightness")
            brightness = 0
        } else {
            let before = UserDefaults.standard.double(forKey: "brightness")
            brightness = before > 0.05 ? before : 0.5
        }
    }
}
