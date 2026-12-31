import AppKit
import LadCore
import SwiftUI

/// Stands beside the window of System Settings and says what to press there. No app can press it instead of the person.
@MainActor
final class PermissionGuide {
    nonisolated static let argument = "--permission-given"

    private var window: NSPanel?
    private var following: Task<Void, Never>?
    var isShown: Bool { window != nil }

    func show() {
        close()
        let view = FirstClickView(rootView: GuideView { [weak self] in self?.close() })
        let window = NSPanel(contentRect: CGRect(origin: .zero, size: view.fittingSize), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.level = .floating
        window.backgroundColor = .clear
        (window.isOpaque, window.hasShadow, window.hidesOnDeactivate, window.becomesKeyOnlyIfNeeded) = (false, false, false, true)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.contentView = view
        self.window = window
        following = Task { [weak self] in
            var wasThere = false, missing = 0.0
            while !Task.isCancelled, let self {
                let settings = Self.settings()
                self.place(beside: settings)
                missing = settings == nil ? missing + 0.3 : 0
                if settings != nil { wasThere = true }
                // System Settings was closed again, so the person does not want it now.
                if wasThere, missing > 1.5 { return self.close() }
                try? await Task.sleep(for: .seconds(0.3))
            }
        }
    }

    func close() {
        following?.cancel()
        window?.orderOut(nil)
        (window, following) = (nil, nil)
    }

    private func place(beside settings: CGRect?) {
        guard let window else { return }
        let size = window.frame.size
        let screen = settings.flatMap { frame in NSScreen.screens.first { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) } } ?? NSScreen.main
        guard let room = screen?.visibleFrame else { return }
        var place = CGPoint(x: room.maxX - size.width - 16, y: room.maxY - size.height - 16)
        if let settings {
            if settings.maxX + 12 + size.width <= room.maxX { place.x = settings.maxX + 12 } else if settings.minX - 12 - size.width >= room.minX { place.x = settings.minX - 12 - size.width }
            place.y = min(room.maxY, max(room.minY + size.height, settings.maxY)) - size.height
        }
        if window.frame.origin != place { window.setFrameOrigin(place) }
        if !window.isVisible { window.orderFrontRegardless() }
    }

    /// Places of windows are open to every app, without any permission. They are counted from the top of the first screen.
    private static func settings() -> CGRect? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first, let top = NSScreen.screens.first?.frame.maxY,
              let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        let frames = all.filter { $0[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier && $0[kCGWindowLayer as String] as? Int == 0 }
            .compactMap { ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }
        // The sheets are windows too, and smaller.
        return frames.max { $0.width * $0.height < $1.width * $1.height }.map { CGRect(x: $0.minX, y: top - $0.maxY, width: $0.width, height: $0.height) }
    }

    /// Quits, and a shell that outlives the app opens it again. Right after the end macOS may refuse once.
    static func startAgain(_ argument: String = argument) {
        let shell = Process()
        shell.executableURL = URL(filePath: "/bin/sh")
        shell.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.1; done; for _ in 1 2 3 4 5 6 7 8 9 10; do sleep 0.5; open \"$2\" --args \"$3\" && break; done", "sh", String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath, argument]
        guard (try? shell.run()) != nil else { return }
        NSApp.terminate(nil)
    }
}

private struct GuideView: View {
    let close: () -> Void

    /// The buttons are named as System Settings names them, whatever language Lad speaks.
    private static func button(_ ukrainian: String, _ english: String) -> String { 
        let name = Language.ofSystem == .ukrainian ? ukrainian : english
        return t("«\(name)»", "“\(name)”")
    }

    private var steps: [String] {
        let name = Language.ofSystem == .ukrainian ? "Лад" : "Lad"
        guard Permission.isAddedByHand else { return [t("Увімкніть перемикач біля «\(name)» у списку", "Turn on the switch next to “\(name)” in the list"), t("Підтвердьте паролем або Touch ID", "Confirm with the password or Touch ID")] }
        let full = Self.button("Обхід системних захистів", "Override System Protections"), few = Self.button("Оберіть програми", "Choose Apps")
        let add = Permission.isPartial
            ? t("Виділіть «\(name)» у списку й натисніть «−», а тоді «+» і знову «\(name)»", "Select “\(name)” in the list and press “−”, then “+” and “\(name)” again")
            : t("Унизу списку натисніть «+» і виберіть «\(name)»", "Press “+” below the list and choose “\(name)”")
        return [
            add,
            t("Натисніть \(full). Синя кнопка \(few) не підійде", "Press \(full). The blue button \(few) is not enough"),
            t("Погодьтеся з кожним пунктом, натисніть червону кнопку й підтвердьте Touch ID або паролем", "Agree to every item, press the red button and confirm with Touch ID or the password"),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 32, height: 32).accessibilityHidden(true)
                Text(Permission.isPartial ? t("Лад отримав лише частину дозволу", "Lad got only a part of the permission") : t("Дозвіл для жестів Лада", "The permission for Lad's gestures")).font(.headline)
                Spacer(minLength: 0)
                Button(t("Закрити", "Close"), systemImage: "xmark", action: close).labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(Theme.quiet)
            }
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(index + 1)").font(.callout.bold()).foregroundStyle(.white).frame(width: 20, height: 20).background(Theme.action, in: .circle)
                    Text(step).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            Text(t("Лад лише притримує гортання й дотики під час жесту та натискає Cmd+Tab. Він не читає, що ви пишете.", "Lad only holds back scrolls and taps during a gesture and presses Cmd+Tab. It does not read what you type."))
                .font(.caption).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16).frame(width: 310, alignment: .leading)
        .background(.regularMaterial, in: .rect(cornerRadius: 18, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.hair) }
    }
}
