import AppKit
import LadCore

/// YouTube Music in the person's own Chrome: what plays there and what can be done with it.
@MainActor
final class MusicPage: ObservableObject {
    enum State: Equatable { case looking, ready(Playing), empty, problem(Chrome.Problem) }

    @Published private(set) var state = State.looking
    @Published private(set) var queue = Queue()
    @Published private(set) var lists: [Playlist]?
    @Published private(set) var found: [Track]?
    @Published private(set) var isSearching = false
    @Published private(set) var trouble: String?
    /// The track whose mix is being looked for.
    @Published private(set) var mixing: Track?
    /// The fader of the music, on top of the volume of the page itself.
    @Published var level: Level = Saved.read("music") ?? Level() {
        didSet {
            guard level != oldValue else { return }
            Saved.write(level, "music")
            act("fader(\(level.gain))")
        }
    }
    /// When the state came, to move the time on between two looks.
    private(set) var seenAt = Date()

    /// For `--check-music`: why there is no queue.
    private(set) var queueTrouble: String?

    private let line = DispatchQueue(label: "com.mikekorotych.lad.chrome", qos: .userInitiated)
    nonisolated(unsafe) private var known: (pid: pid_t, tab: Chrome.Tab)?
    private let access = ChromeAccess()
    private var asking: Task<Void, Never>?
    private var searching: Task<Void, Never>?
    private var isWatched = false
    private var duck = 1.0

    static let address = "https://music.youtube.com/"
    var playing: Playing? { if case .ready(let playing) = state { playing } else { nil } }

    // MARK: Looking

    func start() { if level.gain != 1 { Task { _ = try? await call("fader(\(level.gain))") } } }

    /// Like the taps, the fader of the music lasts as long as the app.
    func stop() {
        guard level.gain != 1 || duck != 1 else { return }
        line.sync {
            guard let known = try? locate() else { return }
            _ = try? Chrome.run("window.__lad && (window.__lad.fader(1), window.__lad.duck(1))", in: known.tab, of: known.pid)
        }
    }

    func watch(_ isOpen: Bool) {
        isWatched = isOpen
        asking?.cancel()
        asking = Task { [weak self] in
            while !Task.isCancelled, let self {
                await self.look()
                // With the panel closed nobody sees the title, and Chrome is left in peace.
                guard self.isWatched else { return }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func look() async {
        do {
            let playing = try JSONDecoder().decode(Playing?.self, from: Data(try await call("state()").utf8))
            seenAt = Date()
            set(playing.map { $0.title.isEmpty ? .empty : .ready($0) } ?? .empty)
        } catch let problem as Chrome.Problem {
            set(.problem(problem))
            if isWatched, problem == .notAllowed { access.look() }
        } catch { set(.empty) }
        guard isWatched, case .ready = state else { return }
        do {
            let new = try JSONDecoder().decode(Queue.self, from: Data(try await call("queue()").utf8))
            if new != queue { queue = new }
        } catch { queueTrouble = "\(error)" }
    }

    private func set(_ new: State) { if state != new { state = new } }

    // MARK: Doing

    /// `false` when there is no tab, so somebody else may be playing.
    func hasTab() async -> Bool { (try? await onLine { try self.locate() }) != nil }

    /// What plays at this moment, also with the panel closed.
    func ask() async -> Playing? {
        await look()
        return playing
    }

    func toggle() { act("toggle()") }
    func next() { act("next()") }
    func back() { act("back()") }
    func like() { act("like()") }
    /// Mixes up what comes next. The page has no way back from it.
    func shuffle() { act("shuffle()") }
    func seek(_ time: Double) { act("seek(\(time))") }
    func jump(_ index: Int) { act("jump(\(index))", starts: true) }
    func play(_ track: Track) { act("playTrack(\(Self.quoted(track.id)))", starts: true) }
    /// Starts anew from this track with others like it, as «Start mix» of the page does. The queue gives way to it.
    func mix(_ track: Track) {
        guard mixing == nil else { return }
        (mixing, trouble) = (track, nil)
        Task {
            defer { mixing = nil }
            do {
                let id: String = try await answer { "find('\($0)', \(Self.quoted(track.title)), \(Self.quoted(track.artist)))" }
                act("playTrack(\(Self.quoted(id)))", starts: true)
            } catch { trouble = t("Не вдалося скласти мікс із «\(track.title)»", "No mix could be made from “\(track.title)”") }
        }
    }
    func play(_ list: Playlist, isMixed: Bool = false) {
        let mix = isMixed ? list.shuffle.map { ", " + Self.quoted($0) } ?? "" : ""
        act("playList(\(Self.quoted(list.id))\(mix))", starts: true)
    }

    /// What stays of the music during a call; has to be repeated while the call lasts.
    func duck(to share: Double) {
        if share == 1, duck == 1 { return }
        duck = share
        // Without a tab there is nothing to lower, and no reason to bother the person with it.
        Task { _ = try? await call("duck(\(share))") }
    }

    private func act(_ what: String, starts: Bool = false) {
        // A tab that has played before needs no help, only a few seconds for a new list.
        let patience = playing?.isLoaded == true ? 25 : 6
        Task {
            do {
                _ = try await call(what)
                if starts { try await wake(after: patience) }
            } catch let problem as Chrome.Problem { set(.problem(problem)) } catch {}
            await look()
        }
    }

    /// Chrome loads no sound in a tab that has not played yet and is not visible. Then the tab is shown for a moment, and the one that was there comes back.
    private func wake(after patience: Int) async throws {
        for _ in 0..<patience {
            try await Task.sleep(for: .milliseconds(400))
            if try await isLoaded() { return }
        }
        guard let known else { return }
        let before = try await onLine { try Chrome.activeTab(ofWindow: known.tab.window, in: known.pid) }
        guard before != known.tab.tab else { return }
        try await onLine { try Chrome.show(known.tab.tab, ofWindow: known.tab.window, in: known.pid) }
        for turn in 0..<30 {
            try? await Task.sleep(for: .milliseconds(200))
            if (try? await isLoaded()) == true { break }
            if turn % 5 == 4 { _ = try? await call("play()") }
        }
        try? await Task.sleep(for: .milliseconds(300))
        // Only if the person has not gone to yet another tab meanwhile.
        try await onLine {
            if try Chrome.activeTab(ofWindow: known.tab.window, in: known.pid) == known.tab.tab { try Chrome.show(before, ofWindow: known.tab.window, in: known.pid) }
        }
    }

    private func isLoaded() async throws -> Bool {
        let now = try JSONDecoder().decode(Playing?.self, from: Data(try await call("state()").utf8))
        return now.map { $0.isLoaded && $0.isPlaying } ?? false
    }

    func open() {
        let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Chrome.bundle)
        guard let app else { return }
        Task {
            // An open tab comes to the front, a missing one is made.
            if let known = try? await onLine({ try self.locate() }) {
                try? await onLine { try Chrome.show(known.tab.tab, ofWindow: known.tab.window, in: known.pid) }
                NSRunningApplication(processIdentifier: known.pid)?.activate()
            } else {
                _ = try? await NSWorkspace.shared.open([URL(string: Self.address)!], withApplicationAt: app, configuration: .init())
            }
        }
    }

    // MARK: Asking

    func loadLists() {
        guard lists == nil else { return }
        Task {
            do { lists = try await answer { "lists('\($0)')" } } catch { trouble = t("Плейлисти не завантажилися", "The playlists did not load") }
        }
    }

    func search(_ text: String) {
        searching?.cancel()
        trouble = nil
        let text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else {
            (found, isSearching) = (nil, false)
            return
        }
        searching = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            isSearching = true
            let result: Result<[Track], any Error>
            do { result = .success(try await answer { "search('\($0)', \(Self.quoted(text)))" }) } catch { result = .failure(error) }
            guard !Task.isCancelled else { return }
            isSearching = false
            switch result {
            case .success(let tracks): found = tracks
            case .failure: trouble = t("Пошук не відповів", "The search did not answer")
            }
        }
    }

    private struct Answer<Value: Decodable>: Decodable { let ok: Value?, problem: String? }

    private func answer<Value: Decodable>(_ question: (String) -> String) async throws -> Value {
        let id = UUID().uuidString
        _ = try await call(question(id))
        for _ in 0..<50 {
            try await Task.sleep(for: .milliseconds(200))
            let text = try await call("take('\(id)')")
            if text.isEmpty { continue }
            if let value = try JSONDecoder().decode(Answer<Value>.self, from: Data(text.utf8)).ok { return value }
            break
        }
        throw Chrome.Problem.silent
    }

    /// Text becomes part of a script, so it goes there only as JSON.
    private static func quoted(_ text: String) -> String { String(decoding: (try? JSONEncoder().encode(text)) ?? Data("\"\"".utf8), as: UTF8.self) }

    private func call(_ what: String) async throws -> String {
        let gain = level.gain
        return try await onLine { [self] in
            func ask() throws -> String {
                let known = try locate()
                let script = "window.__lad && window.__lad.version === '\(PageScript.version)' ? window.__lad.\(what) : '__new'"
                let answer = try Chrome.run(script, in: known.tab, of: known.pid)
                guard answer == "__new" else { return answer }
                _ = try Chrome.run(PageScript.text, in: known.tab, of: known.pid)
                // The page was loaded anew and has forgotten the fader.
                if gain != 1 { _ = try Chrome.run("window.__lad.fader(\(gain))", in: known.tab, of: known.pid) }
                return try Chrome.run(script, in: known.tab, of: known.pid)
            }
            return try ask()
        }
    }

    /// Tabs are moved and closed all the time, so the place is looked up every time. It is one short message per window.
    nonisolated private func locate() throws -> (pid: pid_t, tab: Chrome.Tab) {
        let pid = try Chrome.process(), place = (pid: pid, tab: try Chrome.find("://music.youtube.com/", in: pid))
        known = place
        return place
    }

    private func onLine<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { done in line.async { done.resume(with: Result(catching: work)) } }
    }
}

extension MusicPage {
    /// Made-up music for pictures and for looking at the panel without Chrome.
    func pretend() {
        state = .ready(Playing(title: "Star Rider", artist: "Hällas", isPlaying: true, time: 84, length: 402, isLiked: true))
        queue = Queue(tracks: [("Star Rider", "Hällas", "6:42"), ("Carry On", "Hällas", "4:55"), ("Repentance", "Hällas", "3:19"), ("The Astral Seer", "Hällas", "5:26"), ("Tear of a Traitor", "Hällas", "5:11"), ("Shadow of the Templar", "Hällas", "7:58")]
            .enumerated().map { Track(id: "\($0.offset)", title: $0.element.0, artist: $0.element.1, length: $0.element.2) }, current: 0)
        lists = [Playlist(id: "LM", title: "Liked Music", note: "Auto playlist"), Playlist(id: "a", title: "Focus", note: "42 tracks", shuffle: "x"), Playlist(id: "b", title: "Night drive", note: "31 tracks", shuffle: "x")]
        seenAt = Date()
    }
}
