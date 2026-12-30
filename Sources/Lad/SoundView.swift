import AppKit
import CoreAudio
import LadCore
import SwiftUI

/// The mixer: where the sound goes, who listens, the music, and every app that sounds.
struct SoundView: View {
    @ObservedObject var store: Store
    @ObservedObject var mixer: Mixer
    @ObservedObject var music: MusicPage
    @ObservedObject var bluetooth: Bluetooth
    /// One list at a time, otherwise the panel would outgrow a small screen.
    @State private var opened = CommandLine.arguments.contains("--outputs") ? Opened.outputs : CommandLine.arguments.contains("--microphone") ? .microphones : nil

    private enum Opened { case outputs, microphones }

    private func isOpen(_ one: Opened) -> Binding<Bool> { .init(get: { opened == one }, set: { opened = $0 ? one : nil }) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            OutputCard(mixer: mixer, bluetooth: bluetooth, isOpen: isOpen(.outputs))
            MicrophoneCard(mixer: mixer, isOpen: isOpen(.microphones))
            if let playing = music.playing { MusicRow(music: music, mixer: mixer, playing: playing) { store.look = .music } }
            if mixer.sources.isEmpty {
                Text(t("Зараз жоден застосунок не звучить. Щойно хтось почне, він з’явиться тут.", "No app is sounding now. As soon as one starts, it appears here."))
                    .foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true).padding(.vertical, 4)
            }
            ForEach(mixer.sources) { source in Channel(mixer: mixer, source: source, note: note(source)) }
            if mixer.hearing != .yes, mixer.hearing == .no || mixer.sources.contains(where: { !$0.level.isUntouched || $0.route != nil }) { HearingHint(mixer: mixer) }
            if let problem = mixer.problem { Text(problem).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private func note(_ source: Source) -> String? {
        source.path.hasSuffix("/Google Chrome.app") && music.playing != nil ? t("усі вкладки, і музика теж", "all tabs, the music too") : nil
    }
}

struct HearingHint: View {
    @ObservedObject var mixer: Mixer

    var body: some View {
        Hint(symbol: "waveform", title: t("Потрібен дозвіл на звук", "The sound needs a permission"),
             text: t("Щоб змінювати звук окремого застосунку, Лад має пропускати його крізь себе. Нічого не записується й нікуди не надсилається.", "To change the sound of one app, Lad has to pass it through itself. Nothing is recorded or sent."),
             button: mixer.hearing == .no ? t("Відкрити налаштування", "Open Settings") : t("Дозволити", "Allow")) { mixer.ask() }
    }
}

/// The fader and its number.
struct FaderLine: View {
    let name: String
    var symbol = "speaker"
    let level: Level
    let change: (Level) -> Void

    var body: some View {
        HStack(spacing: 6) {
            Pill(title: name, symbol: symbol, level: level, change: change)
            Text(level.isMuted ? "–" : Format.percent(level.place)).foregroundStyle(Theme.quiet).lineLimit(1).fixedSize().frame(width: 42, alignment: .trailing)
        }
    }
}

private struct Channel: View {
    @ObservedObject var mixer: Mixer
    let source: Source
    let note: String?

    var body: some View {
        HStack(spacing: 10) {
            AppIcon(path: source.path).opacity(source.isSounding ? 1 : 0.55)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(source.name).fontWeight(.medium).foregroundStyle(source.isSounding ? AnyShapeStyle(.primary) : AnyShapeStyle(Theme.quiet))
                    if let note { Text(note).font(.caption).foregroundStyle(Theme.quiet) }
                    Spacer(minLength: 4)
                    RouteMenu(mixer: mixer, id: source.id, own: source.own)
                }
                .lineLimit(1)
                FaderLine(name: source.name, level: source.level) { mixer.set($0, for: source) }
            }
        }
        // Back to how the app sounds by itself.
        .contextMenu { Button(t("Повернути 100 %", "Back to 100%")) { mixer.set(Level(), for: source) } }
        .accessibilityElement(children: .contain).accessibilityLabel(source.name)
    }
}

/// Where the sound of one app goes.
private struct RouteMenu: View {
    @ObservedObject var mixer: Mixer
    let id: String
    var own: AudioObjectID?
    var note: String?

    var body: some View {
        let uid = mixer.routes[id] ?? mixer.sources.first { $0.id == id }?.route, chosen = mixer.device(uid)
        Menu {
            if let note { Text(note) }
            Toggle(t("Як увесь Mac", "Same as the Mac"), isOn: .init(get: { uid == nil }, set: { _ in mixer.send(id, to: nil) }))
            Divider()
            ForEach(mixer.outputs) { device in
                Toggle(isOn: .init(get: { device.uid == uid }, set: { _ in mixer.send(id, to: device.uid) })) { Label(device.name, systemImage: device.symbol) }
            }
        } label: {
            HStack(spacing: 4) {
                // The device may be away now; then the app sounds with the others, and its choice waits.
                if let chosen { Text(chosen.name).font(.caption) } else if uid != nil { Text(t("пристрою немає", "device is away")).font(.caption) }
                Image(systemName: chosen?.symbol ?? "hifispeaker").font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(uid == nil ? Theme.quiet : Theme.accent).frame(minWidth: 22, minHeight: 18, alignment: .trailing).contentShape(.rect)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help(t("Куди грає цей застосунок", "Where this app plays"))
        .accessibilityLabel(t("Вивід", "Output")).accessibilityValue(chosen?.name ?? t("як увесь Mac", "same as the Mac"))
    }
}

/// The music is a source like the others, but it can also be stopped and turned over.
private struct MusicRow: View {
    @ObservedObject var music: MusicPage
    @ObservedObject var mixer: Mixer
    let playing: Playing
    let open: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Button(action: open) { Art(address: playing.art, size: 44) }.buttonStyle(.plain).help(t("Черга, плейлисти й пошук", "Queue, playlists and search"))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 0) {
                    Text("\(Text(playing.title).fontWeight(.medium))  \(Text(playing.artist).foregroundStyle(Theme.quiet))").lineLimit(1).help("\(playing.title) – \(playing.artist)")
                    Spacer(minLength: 6)
                    Transport(music: music, isPlaying: playing.isPlaying, size: 11)
                    RouteMenu(mixer: mixer, id: "com.google.Chrome", note: t("Увесь Chrome разом із музикою", "The whole Chrome with the music"))
                }
                FaderLine(name: "YouTube Music", symbol: "speaker", level: music.level) { music.level = $0 }
            }
        }
    }
}

struct Transport: View {
    let music: MusicPage
    let isPlaying: Bool
    var size: CGFloat = 13

    var body: some View {
        HStack(spacing: size * 0.25) {
            Sign(name: t("Попередній трек", "Previous track"), symbol: "backward.fill", size: size) { music.back() }
            Sign(name: isPlaying ? t("Пауза", "Pause") : t("Грати", "Play"), symbol: isPlaying ? "pause.fill" : "play.fill", size: size * 1.35) { music.toggle() }
            Sign(name: t("Наступний трек", "Next track"), symbol: "forward.fill", size: size) { music.next() }
        }
    }
}

private struct AppIcon: View {
    let path: String

    var body: some View {
        Group {
            if path.contains("/CoreSimulator/") { phone } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: URL(filePath: path).resolvingSymlinksInPath().path)).resizable().frame(width: 30, height: 30)
            }
        }
        .frame(width: 44).accessibilityHidden(true)
    }

    /// The Finder does not know the icons of the apps made for a phone. They lie in the app as plain pictures without margins.
    @ViewBuilder private var phone: some View {
        let icons = Bundle(path: path)?.infoDictionary?["CFBundleIcons"] as? [String: Any], main = icons?["CFBundlePrimaryIcon"] as? [String: Any]
        let name = (main?["CFBundleIconFiles"] as? [String])?.last ?? "AppIcon60x60"
        if let image = ["@3x", "@2x", ""].lazy.compactMap({ NSImage(contentsOfFile: "\(path)/\(name)\($0).png") }).first {
            Image(nsImage: image).resizable().frame(width: 25, height: 25).clipShape(.rect(cornerRadius: 6, style: .continuous))
        } else {
            Image(systemName: "iphone").font(.system(size: 22)).foregroundStyle(Theme.quiet)
        }
    }
}
