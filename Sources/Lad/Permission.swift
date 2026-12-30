import AppKit
import Foundation

/// Whether macOS lets this app hear the others. Without it a tap brings only silence, and the app that it was made for would fall silent too,
/// so no tap is made before the answer is known. There is no public way to ask; these two calls are what the system itself uses.
enum Permission {
    enum Answer { case yes, no, unknown }

    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int
    private typealias Request = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void
    private static let library = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)
    private static let service = "kTCCServiceAudioCapture" as CFString

    static var toHear: Answer {
        guard let call = dlsym(library, "TCCAccessPreflight") else { return .unknown }
        switch unsafeBitCast(call, to: Preflight.self)(service, nil) {
        case 0: return .yes
        case 1: return .no
        default: return .unknown
        }
    }

    static func askToHear(_ done: @escaping @MainActor (Bool) -> Void) {
        guard let call = dlsym(library, "TCCAccessRequest") else { return }
        unsafeBitCast(call, to: Request.self)(service, nil) { isAllowed in Task { @MainActor in done(isAllowed) } }
    }

    /// Only with it can an app keep a scroll or a click from the window under the pointer, and press keys.
    static var toControl: Bool { AXIsProcessTrusted() && CGPreflightPostEventAccess() }

    /// Since macOS 27.3 the person can allow only chosen apps, and that is not enough here. It also looks like this right after the full
    /// permission, until the app is started again.
    static var isPartial: Bool { AXIsProcessTrusted() && !CGPreflightPostEventAccess() }

    /// The list with switches became a list where every app is added by hand.
    static let isAddedByHand = ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: 27, minorVersion: 3, patchVersion: 0))

    /// Puts the app among those that macOS offers there, and opens the right page.
    @MainActor static func askToControl() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        if isAddedByHand {
            // Shows nothing by itself; the app then stands under "+" as recently requested.
            _ = CGRequestPostEventAccess()
        } else if !UserDefaults.standard.bool(forKey: "askedBySystem") {
            // The question of macOS has its own button for the settings.
            return UserDefaults.standard.set(true, forKey: "askedBySystem")
        }
        openSettings("Privacy_Accessibility")
    }

    @MainActor static func openSettings(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
}
