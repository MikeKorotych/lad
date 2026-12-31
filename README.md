<img src="docs/icon.png" width="128" alt="Lad icon">

# Лад (Lad)

[![Tests](https://github.com/MikeKorotych/lad/actions/workflows/tests.yml/badge.svg)](https://github.com/MikeKorotych/lad/actions/workflows/tests.yml) [![Release](https://img.shields.io/github/v/release/MikeKorotych/lad)](https://github.com/MikeKorotych/lad/releases/latest)

[Українською](README.uk.md)

A macOS menu bar app for sound: a mixer for every app and device, YouTube Music, an equalizer, and gestures along the edges of the trackpad. The interface is in English and Ukrainian: it follows the language of the Mac, and the settings can change it.

<img src="docs/en/sound.png" width="384" alt="The Sound view on made-up data">

The devices and apps in the pictures are examples.

## Install

1. Download `Lad-….dmg` from the [latest release](https://github.com/MikeKorotych/lad/releases/latest).
2. Open it and drag Lad to Applications.
3. Start Lad. It has no window: look for the three faders in the menu bar.

Or with Homebrew:

```sh
brew tap mikekorotych/tap
brew trust --tap mikekorotych/tap
brew install --cask lad
```

Needs macOS 26 or later. The app is signed and checked by Apple (notarized). It looks for new versions by itself, and installs one when you press Update on the panel; the settings can turn this off or install without asking.

### Build it yourself

Needs Swift 6.2 or later.

```sh
git clone https://github.com/MikeKorotych/lad.git
cd lad
./build-app.sh --open
```

The script builds `build/Lad.app`, signs it with the first certificate it finds and puts it into `~/Applications`.

## Sound

- Every app that sounds has its own volume and, if you want, its own output.
- Sound can play on several devices at once: drag a device onto the output card. Or drag the devices into an order, and Lad plays on the highest one that is connected.
- Paired Bluetooth speakers and headphones connect from the panel.
- When a speaker that has just connected takes the microphone away, Lad gives it back to the one from before.
- During a call the music steps back and then returns. The settings say how far, and can do the same for dictation.
- Over the icon in the menu bar the wheel changes the volume, and the middle button stops and starts YouTube Music.

## Music

Lad controls YouTube Music in your own Google Chrome: the track, the queue, playlists, search, shuffle and a mix from any track. It needs a tab with YouTube Music; other browsers are not supported.

<img src="docs/en/music.png" width="384" alt="The Music view"> <img src="docs/en/equalizer.png" width="384" alt="The EQ view">

## Equalizer

Every device keeps its own curve: ten bands and nine presets. An app with a conversation in it plays without the equalizer.

## Trackpad

Off at first; Settings turn it on.

| Where | What it does |
|---|---|
| Left edge | volume |
| Right edge | brightness |
| Top edge | seeks in YouTube Music |
| Bottom edge | switches apps, like Cmd+Tab |
| Double tap in a corner | what you choose: play or pause, next track, microphone off, screen dark and more |

A slide takes two fingers, or one if you prefer. Each edge has a zone of its own size: drag its border in the settings.

<img src="docs/en/gestures.png" width="460" alt="The trackpad in the settings">

## Permissions

macOS asks for each one when it is needed.

| Permission | Why |
|---|---|
| System audio recording | to change the volume of one app, its sound has to pass through Lad |
| Automation: Google Chrome | to control YouTube Music |
| Bluetooth | to show and connect speakers and headphones |
| Accessibility, or System & App Protection Override since macOS 27.3 | only for gestures: to keep the page from scrolling along, and to switch apps |

For the last one Lad opens the right page and shows the steps next to it. On macOS 27.3 and later press “Override System Protections” there: “Choose Apps” is not enough for the gestures.

## Privacy

There is no server of ours. Sound is not recorded, stored or sent. Requests about music are made by the YouTube Music page itself, inside your Chrome, with your sign-in there; Lad does not keep that sign-in. From the trackpad Lad reads only where the fingers are, and stores nothing. The app itself goes to GitHub for new versions; GitHub counts the downloads of that file, so we know roughly how many copies are in use, but not whose.

## Limits of the approach

Finger positions, brightness and the state of the audio permission come from private parts of macOS, and YouTube Music has no public interface for this. An update of either can break something. The Intel build has not been tried on a real Intel Mac.

## Check

```sh
swift test
~/Applications/Lad.app/Contents/MacOS/Lad --panel --demo
```

`./release.sh` makes the disk image for a release: for both kinds of Mac, signed and notarized.

Code: [MIT](LICENSE). The GitHub mark comes from [Octicons](https://github.com/primer/octicons), also MIT. Updates are installed by [Sparkle](https://sparkle-project.org). Licences: [NOTICE](NOTICE). This project is not affiliated with Google, YouTube or Apple.
