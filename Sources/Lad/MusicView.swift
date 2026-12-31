import LadCore
import SwiftUI

struct MusicView: View {
    private enum Part: CaseIterable { case queue, lists
        var title: String { self == .queue ? t("Черга", "Queue") : t("Плейлисти", "Playlists") }
    }

    @ObservedObject var music: MusicPage
    @State private var part = Part.queue
    @State private var query = ""
    @FocusState private var isTyping: Bool

    var body: some View {
        switch music.state {
        case .looking: ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 120)
        case .problem(let problem): hint(problem)
        case .ready, .empty:
            VStack(alignment: .leading, spacing: 12) {
                if let playing = music.playing { Now(music: music, playing: playing) } else {
                    Text(t("Нічого не грає. Знайди трек або вибери плейлист.", "Nothing is playing. Find a track or choose a playlist.")).foregroundStyle(Theme.quiet)
                }
                search
                if query.isEmpty { Segments(t("Що показати", "What to show"), selection: $part, of: Part.allCases) { $0.title }.controlSize(.small) }
                list.frame(height: 268)
                if let trouble = music.trouble { Text(trouble).foregroundStyle(Theme.warning) }
            }
        }
    }

    private var search: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.quiet)
            TextField(t("Трек або виконавець", "Track or artist"), text: $query).textFieldStyle(.plain).focused($isTyping)
                .onSubmit { if let first = music.found?.first { play(first) } }
                .onExitCommand { query = "" }
            if music.isSearching { ProgressView().controlSize(.mini) } else if !query.isEmpty { Sign(name: t("Стерти", "Clear"), symbol: "xmark.circle.fill", size: 11) { query = "" } }
        }
        .padding(.horizontal, 10).frame(height: 30).background(Theme.track, in: .capsule)
        .onChange(of: query) { music.search(query) }
    }

    private func play(_ track: Track) {
        music.play(track)
        (query, part) = ("", .queue)
    }

    @ViewBuilder private var list: some View {
        if !query.isEmpty {
            if let found = music.found, found.isEmpty { note(t("Нічого не знайдено", "Nothing found")) } else {
                scroll { ForEach(music.found ?? []) { track in Line(title: track.title, note: track.artist, art: track.art) { play(track) } } }
            }
        } else if part == .queue {
            if music.queue.tracks.isEmpty { note(t("Черга порожня", "The queue is empty")) } else {
                ScrollViewReader { reader in
                    scroll {
                        ForEach(music.queue.tracks) { track in
                            let index = Int(track.id) ?? 0
                            Line(title: track.title, note: track.artist, art: track.art, number: index + 1, length: track.length, isCurrent: index == music.queue.current, isBusy: music.mixing == track, extra: .mix { music.mix(track) }) { music.jump(index) }.id(track.id)
                        }
                    }
                    .onAppear { reader.scrollTo("\(max(0, music.queue.current))", anchor: .top) }
                    .onChange(of: music.queue.current) { withAnimation { reader.scrollTo("\(max(0, music.queue.current))", anchor: .top) } }
                }
            }
        } else if let lists = music.lists {
            scroll { ForEach(lists) { one in Line(title: one.title, note: one.note, art: one.art, extra: one.shuffle == nil ? nil : .shuffle { music.play(one, isMixed: true); part = .queue }) { music.play(one); part = .queue } } }
        } else {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity).onAppear { music.loadLists() }
        }
    }

    private func note(_ text: String) -> some View { Text(text).foregroundStyle(Theme.quiet).frame(maxWidth: .infinity, maxHeight: .infinity) }

    private func scroll(@ViewBuilder _ content: () -> some View) -> some View {
        ScrollView { LazyVStack(spacing: 1, content: content) }.scrollIndicators(.automatic).padding(.horizontal, -8)
    }

    private func hint(_ problem: Chrome.Problem) -> some View {
        switch problem {
        case .closed: Hint(symbol: "music.note", title: t("Chrome закритий", "Chrome is closed"), text: t("Лад керує YouTube Music у твоєму Chrome, де вхід уже виконано.", "Lad controls YouTube Music in your Chrome, where you are already signed in."), button: t("Відкрити YouTube Music", "Open YouTube Music")) { music.open() }
        case .noTab: Hint(symbol: "music.note", title: t("YouTube Music не відкрито", "YouTube Music is not open"), text: t("Потрібна одна вкладка в Chrome. Вона може лишатися позаду інших.", "It takes one tab in Chrome, which can stay behind the others."), button: t("Відкрити", "Open")) { music.open() }
        case .notAllowed: Hint(symbol: "lock", title: t("Немає дозволу керувати Chrome", "No permission to control Chrome"), text: t("Увімкни Google Chrome для Лада в «Автоматизації».", "Turn on Google Chrome for Lad under Automation."), button: t("Відкрити налаштування", "Open Settings")) { Permission.openSettings("Privacy_Automation") }
        case .noScripts: Hint(symbol: "gearshape", title: t("Chrome не приймає команди", "Chrome takes no commands"), text: t("У меню Chrome вибери View → Developer → Allow JavaScript from Apple Events.", "In the menu of Chrome choose View → Developer → Allow JavaScript from Apple Events."))
        case .silent, .other: Hint(symbol: "hourglass", title: t("Chrome не відповідає", "Chrome does not answer"), text: t("Лад спробує ще раз за секунду.", "Lad will try again in a second."))
        }
    }
}

/// What plays: the picture, the names, the time and the buttons.
private struct Now: View {
    @ObservedObject var music: MusicPage
    let playing: Playing

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Art(address: playing.art, size: 72)
                VStack(alignment: .leading, spacing: 2) {
                    Text(playing.title).font(.system(size: 15, weight: .semibold)).lineLimit(1).help(playing.title)
                    Text(playing.artist).foregroundStyle(Theme.quiet).lineLimit(1)
                    HStack(spacing: 0) {
                        Transport(music: music, isPlaying: playing.isPlaying, size: 14).padding(.leading, -7)
                        Spacer(minLength: 0)
                        Sign(name: Extra.mixName, symbol: Extra.mixSymbol, size: 14, isOn: music.mixing?.title == playing.title) { music.mix(Track(id: "", title: playing.title, artist: playing.artist)) }
                        Sign(name: t("Перемішати чергу", "Shuffle the queue"), symbol: "shuffle", size: 14) { music.shuffle() }
                        Sign(name: playing.isLiked ? t("Прибрати вподобання", "Remove the like") : t("Подобається", "Like"), symbol: playing.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup", size: 14, isOn: playing.isLiked) { music.like() }
                    }
                    .padding(.top, 3)
                }
            }
            TimelineView(.periodic(from: .now, by: playing.isPlaying ? 0.5 : 60)) { _ in
                let time = min(playing.length, playing.time + (playing.isPlaying ? max(0, Date().timeIntervalSince(music.seenAt)) : 0))
                HStack(spacing: 8) {
                    Text(Clock.text(time)).frame(minWidth: 32, alignment: .leading)
                    Fader(title: t("Місце в треку", "Place in the track"), value: playing.length > 0 ? time / playing.length : 0, spoken: Clock.text(time), isLazy: true) { music.seek($0 * playing.length) }
                    Text(Clock.text(playing.length)).frame(minWidth: 32, alignment: .trailing)
                }
                .font(.caption).foregroundStyle(Theme.quiet)
            }
        }
    }
}

/// The second thing that a row can do.
private struct Extra {
    static let mixName = t("Мікс із цього треку", "Start a mix from this track"), mixSymbol = "dot.radiowaves.left.and.right"
    let name: String, symbol: String, act: () -> Void
    static func mix(_ act: @escaping () -> Void) -> Extra { .init(name: mixName, symbol: mixSymbol, act: act) }
    static func shuffle(_ act: @escaping () -> Void) -> Extra { .init(name: t("Грати впереміш", "Play shuffled"), symbol: "shuffle", act: act) }
}

private struct Line: View {
    let title: String, note: String, art: String?
    /// Chrome loads the pictures of the queue only when somebody looks at it there. Until then the row has its number.
    var number: Int?
    var length: String?
    var isCurrent = false
    var isBusy = false
    var extra: Extra?
    let act: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: act) {
            HStack(spacing: 10) {
                Group {
                    if art == nil, let number { Text("\(number)").font(.caption).foregroundStyle(Theme.quiet).frame(width: 32, height: 32).background(Theme.plate, in: .rect(cornerRadius: 5, style: .continuous)) } else { Art(address: art, size: 32) }
                }
                .overlay {
                    if isHovered || isCurrent {
                        ZStack {
                            Color.black.opacity(0.5)
                            Image(systemName: isHovered ? "play.fill" : "speaker.wave.2.fill").font(.system(size: 11)).foregroundStyle(.white)
                        }
                        .clipShape(.rect(cornerRadius: 5, style: .continuous))
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).fontWeight(isCurrent ? .semibold : .regular).foregroundStyle(isCurrent ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.primary))
                    if !note.isEmpty { Text(note).font(.caption).foregroundStyle(Theme.quiet) }
                }
                .lineLimit(1)
                Spacer(minLength: 6)
                if let length { Text(length).font(.caption).foregroundStyle(Theme.quiet).opacity(extra != nil && (isHovered || isBusy) ? 0 : 1) }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(isHovered ? Theme.plate : .clear, in: .rect(cornerRadius: 8, style: .continuous)).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            // Where the row has a length, the button takes its place under the pointer.
            if isBusy { ProgressView().controlSize(.mini).padding(.trailing, 12) } else if let extra {
                Sign(name: extra.name, symbol: extra.symbol, size: 12, act: extra.act).padding(.trailing, 6).opacity(isHovered ? 1 : length == nil ? 0.55 : 0)
            }
        }
        .onHover { isHovered = $0 }
        .contextMenu { if let extra { Button(extra.name, systemImage: extra.symbol, action: extra.act) } }
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}
