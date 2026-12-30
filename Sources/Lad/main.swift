import AppKit

// `--check` and `--check-music` try the two halves on the real Mac, see `Check`; without arguments this is the menu bar app.
if CommandLine.arguments.contains("--check") {
    Check.run()
} else if CommandLine.arguments.contains("--check-music") {
    Task { await Check.music() }
    RunLoop.main.run()
} else if CommandLine.arguments.contains("--check-gestures") {
    Task { await Check.gestures() }
    NSApplication.shared.run()
} else {
    LadApp.main()
}
