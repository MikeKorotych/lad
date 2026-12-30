import CoreGraphics
import LadCore

/// The app switcher of macOS itself, held open by the fingers instead of the Command key. Works only with the permission to control the Mac.
@MainActor
final class AppSwitcher {
    private var steps = AppSteps()
    private static let command: CGKeyCode = 55, tab: CGKeyCode = 48

    /// How many presses came of it.
    func move(_ step: Double) -> Int {
        let presses = steps.move(step)
        for press in presses {
            if press == .open { Self.post(Self.command, true, .maskCommand) }
            let flags: CGEventFlags = press == .back ? [.maskCommand, .maskShift] : .maskCommand
            Self.post(Self.tab, true, flags)
            Self.post(Self.tab, false, flags)
        }
        return presses.count
    }

    /// Lets the key go, and macOS opens the chosen app. The key must never stay pressed, so this is called whenever the gestures end.
    func release() {
        if steps.isOpen { Self.post(Self.command, false, []) }
        steps = AppSteps()
    }

    private static func post(_ key: CGKeyCode, _ isDown: Bool, _ flags: CGEventFlags) {
        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: isDown) else { return }
        event.flags = flags
        event.post(tap: .cghidEventTap)
    }
}
