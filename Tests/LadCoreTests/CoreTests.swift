import Foundation
import JavaScriptCore
import Testing
@testable import LadCore

@Test func faderFollowsTheEar() {
    #expect(Level().gain == 1 && Level().isUntouched)
    #expect(Level(place: 0.5).gain == 0.25)
    #expect(Level(place: 1, isMuted: true).gain == 0 && !Level(place: 1, isMuted: true).isUntouched)
}

@Test func musicStepsBackAndReturns() {
    var duck = Ducking()
    let start = Date(timeIntervalSince1970: 0), rules = Ducking.Rules(), call = [Listener(name: "Zoom", isSounding: true)]
    duck.look(call, rules: rules, now: start)
    #expect(!duck.isActive && duck.isWaiting)
    duck.look(call, rules: rules, now: start + 0.5)
    #expect(duck.isActive && duck.reason == .call("Zoom"))
    // A pause of one second is not the end of the call.
    duck.look([], rules: rules, now: start + 10)
    duck.look(call, rules: rules, now: start + 11)
    duck.look([], rules: rules, now: start + 20)
    #expect(duck.isActive)
    duck.look([], rules: rules, now: start + 22.1)
    #expect(!duck.isActive && duck.reason == nil && !duck.isWaiting)
}

@Test func shortMicrophoneIsNoReason() {
    var duck = Ducking()
    let start = Date(timeIntervalSince1970: 0)
    duck.look([Listener(name: "A", isSounding: false)], rules: .init(), now: start)
    duck.look([], rules: .init(), now: start + 0.2)
    duck.look([Listener(name: "A", isSounding: false)], rules: .init(), now: start + 0.5)
    #expect(!duck.isActive)
}

@Test func broughtBackByHandStaysLoudUntilTheEnd() {
    var duck = Ducking()
    let start = Date(timeIntervalSince1970: 0), call = [Listener(name: "Zoom", isSounding: true)]
    duck.look(call, rules: .init(), now: start)
    duck.look(call, rules: .init(), now: start + 1)
    duck.wave()
    duck.look(call, rules: .init(), now: start + 5)
    #expect(!duck.isActive)
    duck.look([], rules: .init(), now: start + 6)
    duck.look([], rules: .init(), now: start + 9)
    duck.look(call, rules: .init(), now: start + 20)
    duck.look(call, rules: .init(), now: start + 21)
    #expect(duck.isActive)
}

@Test func rulesCanBeOff() {
    var duck = Ducking(), rules = Ducking.Rules()
    rules.onDictation = false
    for second in 0..<5 { duck.look([Listener(name: "Sayful", isSounding: false)], rules: rules, now: Date(timeIntervalSince1970: Double(second))) }
    #expect(duck.reason == nil)
}

@Test func ownerIsTheOutermostApp() {
    let helper = "/Applications/Google Chrome.app/Contents/Frameworks/F.framework/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper"
    #expect(Owner(path: helper)?.path == "/Applications/Google Chrome.app")
    #expect(Owner(path: "/System/Library/CoreServices/Siri.app/Contents/MacOS/Siri") == nil)
    #expect(Owner(path: "/System/Applications/Music.app/Contents/MacOS/Music") != nil)
}

@Test func toolsCopiesOfChromeAreNotPersonal() {
    #expect(Owner.isPersonal(["Google Chrome"]))
    #expect(!Owner.isPersonal(["Google Chrome", "--headless=new"]))
    #expect(!Owner.isPersonal(["Google Chrome", "--user-data-dir=/tmp/x"]))
}

@Test func timeReadsLikeAClock() {
    #expect(Clock.text(402) == "6:42" && Clock.text(3723) == "1:02:03" && Clock.text(.nan) == "0:00")
}

private func parse<Value: Decodable>(_ function: String, _ json: String) throws -> Value {
    let context = JSContext()!
    context.evaluateScript(PageScript.parsers)
    let text = context.evaluateScript("JSON.stringify(\(function)(\(json)))")?.toString() ?? ""
    return try JSONDecoder().decode(Value.self, from: Data(text.utf8))
}

@Test func readsTheSearch() throws {
    let tracks: [Track] = try parse("tracks", #"{"a":[{"musicResponsiveListItemRenderer":{"thumbnail":{"x":{"thumbnails":[{"url":"s","width":30},{"url":"m","width":60}]}},"flexColumns":[{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Star Rider"}]}}},{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Hällas"},{"text":" • "},{"text":"Excerpts"}]}}}],"playlistItemData":{"videoId":"GeC"}}},{"musicResponsiveListItemRenderer":{"flexColumns":[]}}]}"#)
    #expect(tracks == [Track(id: "GeC", title: "Star Rider", artist: "Hällas • Excerpts", art: "m")])
}

@Test func readsThePlaylists() throws {
    let lists: [Playlist] = try parse("playlists", #"{"items":[{"musicTwoRowItemRenderer":{"title":{"runs":[{"text":"New playlist"}]}}},{"musicTwoRowItemRenderer":{"title":{"runs":[{"text":"Focus"}]},"subtitle":{"runs":[{"text":"42 tracks"}]},"thumbnailOverlay":{"o":{"watchPlaylistEndpoint":{"playlistId":"PL1"}}},"menu":{"items":[{"menuNavigationItemRenderer":{"icon":{"iconType":"MUSIC_SHUFFLE"},"navigationEndpoint":{"watchPlaylistEndpoint":{"playlistId":"PL1","params":"mix"}}}}]}}}]}"#)
    #expect(lists == [Playlist(id: "PL1", title: "Focus", note: "42 tracks", shuffle: "mix")])
}

@Test func scriptIsValid() {
    let context = JSContext()!
    context.evaluateScript("new Function(\(String(decoding: try! JSONEncoder().encode(PageScript.text), as: UTF8.self)))")
    #expect(context.exception == nil, "\(String(describing: context.exception))")
}

/// Passes a real tone through the filters the way the tap does it, and measures what comes out.
@Test func equalizerDoesWhatItShows() {
    let rate = 48_000.0
    for curve in Preset.allCases.map(\.curve) + [Curve(Array(repeating: 12, count: 10)), Curve([12, -12, 12, -12, 12, -12, 12, -12, 12, -12])] {
        let filters = curve.filters(rate: rate), headroom = curve.headroom(rate: rate)
        for frequency in [40.0, 125, 700, 3000, 12_000] {
            var memory = [Double](repeating: 0, count: 20), power = 0.0, highest = 0.0
            for at in 0..<24_000 {
                var x = sin(2 * .pi * frequency * Double(at) / rate)
                for band in 0..<10 {
                    let n = band * 5, y = filters[n] * x + memory[band * 2]
                    memory[band * 2] = filters[n + 1] * x - filters[n + 3] * y + memory[band * 2 + 1]
                    memory[band * 2 + 1] = filters[n + 2] * x - filters[n + 4] * y
                    x = y
                }
                if at >= 14_400 { power += x * x; highest = max(highest, abs(x)) }
            }
            #expect(abs(10 * log10(power / 4_800) - curve.response(at: frequency)) < 0.1)
            #expect(highest * headroom < 1.02)
        }
    }
    #expect(Curve().isFlat && Curve().headroom(rate: rate) == 1 && Curve([40]).gains[0] == Curve.limit && Preset.of(Preset.rock.curve) == .rock)
    // A headset in a call has a low rate, and the high bands must not blow up there.
    #expect(Curve(Array(repeating: 12, count: 10)).filters(rate: 16_000).allSatisfy { $0.isFinite })
}

@Test func microphoneStaysWhereItWas() {
    let own = MicGuard.Mic(uid: "own", isBluetooth: false, isBuiltIn: true), usb = MicGuard.Mic(uid: "usb", isBluetooth: false, isBuiltIn: false), speaker = MicGuard.Mic(uid: "speaker", isBluetooth: true, isBuiltIn: false)
    let start = Date()
    var mic = MicGuard()
    mic.start([own, usb], current: "usb")
    // The speaker comes, and macOS gives it the microphone.
    #expect(mic.look([own, usb, speaker], current: "usb", isOn: true, now: start) == nil)
    #expect(mic.look([own, usb, speaker], current: "speaker", isOn: true, now: start + 1) == "usb")
    #expect(mic.look([own, usb, speaker], current: "usb", isOn: true, now: start + 1.1) == nil)
    // Chosen by hand, here or much later in the settings of the Mac: it stays.
    #expect(mic.look([own, usb, speaker], current: "speaker", isOn: true, byPerson: true, now: start + 2) == nil)
    #expect(mic.look([own, usb, speaker], current: "usb", isOn: true, now: start + 3) == nil)
    #expect(mic.look([own, usb, speaker], current: "speaker", isOn: true, now: start + 60) == nil)
    var off = MicGuard()
    off.start([own], current: "own")
    #expect(off.look([own, speaker], current: "speaker", isOn: false, now: start) == nil)
}

@Test func soundGoesToTheBestDevice() {
    var ranking = Ranking(["headphones", "speaker", "mac"])
    ranking.meet(["mac", "display"])
    #expect(ranking.uids == ["headphones", "speaker", "mac", "display"])
    #expect(ranking.sorted(["display", "mac", "speaker"]) { $0 } == ["speaker", "mac", "display"])
    ranking.move("mac", to: "headphones")
    #expect(ranking.uids == ["mac", "headphones", "speaker", "display"])
    ranking.move("mac", to: "speaker")
    #expect(ranking.uids == ["headphones", "speaker", "mac", "display"])

    let start = Date()
    var auto = AutoSwitch()
    #expect(auto.look(["mac", "display"], current: "display", isOn: true, now: start) == nil)
    #expect(auto.look(["headphones", "mac", "display"], current: "display", isOn: true, now: start + 1) == "headphones")
    // macOS moves the sound to the display that has just come: once more to the best one.
    #expect(auto.look(["headphones", "mac", "display"], current: "display", isOn: true, now: start + 3) == "headphones")
    auto.choseByHand()
    #expect(auto.look(["headphones", "mac", "display"], current: "mac", isOn: true, now: start + 4) == nil)
    #expect(auto.look(["mac", "display"], current: "display", isOn: true, now: start + 100) == "mac")
    #expect(auto.look(["mac", "display"], current: "display", isOn: true, now: start + 200) == nil)
    #expect(auto.look(["mac"], current: "display", isOn: false, now: start + 300) == nil)
}

@Test func mixStartsFromTheSameTrack() {
    let context = JSContext()!
    context.evaluateScript(PageScript.parsers)
    context.evaluateScript("""
    const list = [{ id: 'live', title: 'Star Rider (Live)', artist: 'Hällas • 6:50' }, { id: 'other', title: 'Star Rider', artist: 'Somebody • 3:00' }, { id: 'right', title: 'Star Rider', artist: 'Hällas • Excerpts • 6:42' }];
    const id = (t, a) => (same(list, t, a) || {}).id || '';
    """)
    #expect(context.evaluateScript("id('Star rider ', 'Hällas • Album • 2017')").toString() == "right")
    #expect(context.evaluateScript("id('Star Rider', '')").toString() == "other")
    #expect(context.evaluateScript("id('Carry On', 'Hällas')").toString() == "")
}
