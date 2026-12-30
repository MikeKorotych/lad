import AppKit
import LadCore
import SwiftUI

/// The small plate under the menu bar that answers a gesture. It goes away by itself and takes no clicks, unless it has a button.
@MainActor
final class FloatingPlate {
    enum Word: Equatable { case bar(String, Double), text(String, String), ask(String, String, button: String) }

    @MainActor
    fileprivate final class Face: ObservableObject {
        @Published var word = Word.text("", "")
        @Published var isShown = false
        var press: () -> Void = {}
    }

    private let face = Face()
    private var window: NSPanel?
    private var leaving: Task<Void, Never>?
    private static let size = CGSize(width: 480, height: 84)

    func show(_ word: Word, press: @escaping () -> Void = {}) {
        let window = window ?? make()
        self.window = window
        if !face.isShown {
            // On the screen where the pointer is: that is where the person looks.
            let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
            if let place = screen?.visibleFrame { window.setFrameOrigin(CGPoint(x: place.midX - Self.size.width / 2, y: place.maxY - Self.size.height)) }
            window.orderFrontRegardless()
        }
        let asks = if case .ask = word { true } else { false }
        window.ignoresMouseEvents = !asks
        face.press = { [weak self] in
            self?.hide()
            press()
        }
        face.word = word
        withAnimation(.snappy(duration: 0.2)) { face.isShown = true }
        leaving?.cancel()
        leaving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(asks ? 8 : 1.1))
            if !Task.isCancelled { self?.hide() }
        }
    }

    private func hide() {
        window?.ignoresMouseEvents = true
        withAnimation(.easeIn(duration: 0.2)) { face.isShown = false }
        leaving?.cancel()
        leaving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.3))
            if !Task.isCancelled { self?.window?.orderOut(nil) }
        }
    }

    private func make() -> NSPanel {
        let window = NSPanel(contentRect: CGRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.level = .statusBar
        window.backgroundColor = .clear
        (window.isOpaque, window.hasShadow, window.ignoresMouseEvents, window.hidesOnDeactivate) = (false, false, true, false)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.contentView = FirstClickView(rootView: FaceView(face: face))
        return window
    }
}

/// The app is never in front when such a window shows, and the first click has to press the button at once.
final class FirstClickView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct FaceView: View {
    @ObservedObject var face: FloatingPlate.Face

    var body: some View {
        HStack(spacing: 10) {
            switch face.word {
            case .bar(let symbol, let value):
                Image(systemName: symbol).frame(width: 22)
                Capsule().fill(.primary.opacity(0.18)).frame(width: 170, height: 6)
                    .overlay(alignment: .leading) { Capsule().fill(Color.primary).frame(width: 170 * min(1, max(0, value))) }.clipShape(.capsule)
                Text(Format.percent(value)).monospacedDigit().frame(width: 46, alignment: .trailing)
            case .text(let symbol, let text):
                Image(systemName: symbol)
                Text(text).monospacedDigit().lineLimit(1).frame(maxWidth: 280).fixedSize(horizontal: true, vertical: false)
            case .ask(let symbol, let text, let button):
                Image(systemName: symbol)
                Text(text).lineLimit(1).fixedSize()
                // Drawn by hand: macOS makes a prominent button grey in a window that is not in front.
                Button { face.press() } label: { Text(button).foregroundStyle(.white).padding(.horizontal, 12).frame(height: 26).background(Theme.action, in: .capsule).contentShape(.capsule) }
                    .buttonStyle(.plain).padding(.trailing, -9)
            }
        }
        .font(.system(size: 14, weight: .semibold))
        .padding(.horizontal, 16).frame(height: 40).glassEffect(.regular, in: .capsule)
        .opacity(face.isShown ? 1 : 0).offset(y: face.isShown ? 0 : -10).scaleEffect(face.isShown ? 1 : 0.96, anchor: .top)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).padding(.top, 10)
    }
}
