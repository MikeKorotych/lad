import Foundation

/// macOS decides once per process whether it may control Chrome. If the Mac is busy when Lad starts, for example right after a restart,
/// it may fail to read the signature, refuse, and keep to that until Lad quits, whatever the switch in System Settings says.
/// So while the panel says that there is no permission, a second copy asks for a moment, and if it is let in, Lad starts anew.
@MainActor
final class ChromeAccess {
    nonisolated static let probe = "--probe-chrome", argument = "--chrome-given"
    /// `--chrome-refused`: how the way back is checked. The copy and the new start come without it.
    nonisolated static let isRefusedForCheck = CommandLine.arguments.contains("--chrome-refused")

    private var isAsking = false, askedAt = Date.distantPast

    func look() {
        // Once is enough: a refusal after that is a real one.
        guard !isAsking, Date().timeIntervalSince(askedAt) > 4, !CommandLine.arguments.contains(Self.argument) else { return }
        isAsking = true
        Task {
            let isAllowed = await Self.askAnew()
            (isAsking, askedAt) = (false, Date())
            if isAllowed { PermissionGuide.startAgain(Self.argument) }
        }
    }

    /// Opened by macOS and not started from here: otherwise the copy would count as a part of this process.
    private nonisolated static func askAnew() async -> Bool {
        let file = FileManager.default.temporaryDirectory.appending(path: "lad-chrome-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        let open = Process()
        open.executableURL = URL(filePath: "/usr/bin/open")
        open.arguments = ["-n", "-g", "-W", Bundle.main.bundlePath, "--args", probe, file.path]
        await withCheckedContinuation { done in
            open.terminationHandler = { _ in done.resume() }
            do { try open.run() } catch {
                open.terminationHandler = nil
                done.resume()
            }
        }
        return (try? String(contentsOf: file, encoding: .utf8)) == "yes"
    }

    /// The second copy: one question to Chrome, one word into the file, no window and no icon.
    nonisolated static func answer(_ path: String) -> Never {
        let isAllowed = (try? Chrome.greet()) != nil
        try? (isAllowed ? "yes" : "no").write(toFile: path, atomically: true, encoding: .utf8)
        exit(0)
    }
}
