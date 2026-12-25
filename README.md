<div align="center">

<img src="docs/images/hero.png" alt="Lamha open at the top of a Mac screen, showing the music player and today's events" width="100%">

<h1>Lamha: a notch app for Mac</h1>

**A free, native macOS app that turns the MacBook notch into a Dynamic Island-style space for music, synced lyrics, a camera mirror with a ring light, clipboard history, files, a Pomodoro timer and system stats.**

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-1d1d1f?logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-SwiftUI%20%2B%20AppKit-F05138?logo=swift&logoColor=white)
![No dependencies](https://img.shields.io/badge/dependencies-none-2ea44f)
![English and Arabic](https://img.shields.io/badge/language-English%20%7C%20العربية-FF9F6B)
[![MIT license](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

[Features](#features) · [Install](#install) · [Set up](#set-up) · [Gestures](#gestures) · [Privacy](#privacy) · [Troubleshooting](#troubleshooting) · [FAQ](#faq)

</div>

---

*Lamha* (لمحة) is Arabic for "a glimpse". It lives in the notch of your MacBook Pro or MacBook Air. While closed, it shows what is playing and gets out of the way. Click it and it opens into six tabs. Turn it off and everything goes back to Apple's own behaviour.

## Features

### Music player and calendar in the notch

<img src="docs/images/home.png" alt="Home tab with player controls, upcoming events and mode buttons" width="100%">

- Controls **Spotify** and **Apple Music**, and also picks up sound from browsers and other apps.
- Shows your next two calendar events and the battery level.
- One-click buttons for Do Not Disturb, Personal Focus, and an airplane mode that turns Wi-Fi and Bluetooth off together.

### Camera mirror and photo queue

<img src="docs/images/mirror.png" alt="Mirror tab with the live camera, a shutter button and a queue of photos" width="100%">

Check how you look, then take as many photos in a row as you like. They wait in a queue inside the notch, in memory only, until you decide:

- Click a photo to open it large in the middle of the screen, and use the arrow keys to compare.
- Save one, or all of them, straight to the Desktop. Delete the rest.
- Flip the picture, switch cameras (including an iPhone), and check that your microphone picks you up.

### Ring light around the screen

<img src="docs/images/light.png" alt="A golden light around the edge of the screen, with the mirror and a large photo open" width="100%">

A soft light around the edge of your display, for photos and video calls. Pick from 12 colours, such as white, gold and blue, then set the tone, strength and thickness. White runs from cool to warm. Clicks pass through it, and it stays on until you turn it off.

### Clipboard history

<img src="docs/images/clips.png" alt="Clipboard tab listing an image, a link, some text and a file" width="100%">

The last four things you copied: text, links, images or files. Copy any of them again with its formatting intact. Items that password managers mark as concealed are skipped.

### File shelf with AirDrop

<img src="docs/images/shelf.png" alt="File shelf tab holding four files, with AirDrop and Empty buttons" width="100%">

Drag files up to the notch and it opens to catch them. Drag them out later, or send them all with AirDrop. The shelf only keeps references, so your originals never move.

### Pomodoro study timer

<img src="docs/images/study.png" alt="Study tab with a focus countdown, round one of four" width="100%">

Four focus rounds with breaks in between, as 25 / 5 or 50 / 10 minutes, and a longer break at the end. It adds up today's sessions, and the countdown stays visible in the closed notch.

### Mac system stats

<img src="docs/images/mac.png" alt="Mac stats tab with processor, memory, storage, battery, network and thermals" width="100%">

Processor, memory, storage, battery health, network speed and thermals. Readings are only taken while the notch is open.

### At a glance, without opening

<table>
<tr>
<td width="50%"><img src="docs/images/live.png" alt="Closed notch with song progress and sound waves"><br><b>Now playing</b>: cover art, progress and waves</td>
<td width="50%"><img src="docs/images/lyrics.png" alt="Lyric line below the closed notch"><br><b>Synced lyrics</b>: the current line, below the notch</td>
</tr>
<tr>
<td><img src="docs/images/volume.png" alt="Volume indicator in the notch"><br><b>Volume</b>: in place of Apple's overlay</td>
<td><img src="docs/images/brightness.png" alt="Brightness indicator in the notch"><br><b>Brightness</b>: the same, for the display</td>
</tr>
<tr>
<td><img src="docs/images/power.png" alt="Charging alert in the notch"><br><b>Battery</b>: charging, unplugged and low</td>
<td><img src="docs/images/device.png" alt="Headphones alert with battery levels"><br><b>Headphones</b>: name and battery on connecting</td>
</tr>
<tr>
<td><img src="docs/images/mode.png" alt="Personal Focus alert in the notch"><br><b>Modes</b>: Focus and airplane mode changes</td>
<td><img src="docs/images/studylive.png" alt="Study countdown in the closed notch"><br><b>Study countdown</b>: next to your music</td>
</tr>
</table>

### One control panel

<table>
<tr>
<td width="50%"><img src="docs/images/control.png" alt="Control panel home with the main power button"></td>
<td width="50%"><img src="docs/images/settings.png" alt="Control panel music settings"></td>
</tr>
</table>

Every feature has its own switch, and one big button turns the whole app on or off. Off means off: no notch window, no key listener, and the clipboard history is cleared.

### English and Arabic

<img src="docs/images/arabic.png" alt="The study tab in Arabic, with text running right to left" width="100%">

Switch language at the bottom of the control panel sidebar. It applies at once, and Arabic text and settings run right to left.

## Install

Lamha is built from source with one script.

**You need**

- macOS 14 Sonoma or later. It is designed for Macs with a notch; on others it draws a notch-sized shape at the top of the main screen.
- Xcode or Apple's Command Line Tools. If you have neither, run:

```bash
xcode-select --install
```

**1. Get the code**

```bash
git clone https://github.com/YousefShabib/lamha.git
```

**2. Go into the folder**

```bash
cd lamha
```

**3. Build and install**

```bash
./build.sh
```

The script builds the app, signs it, installs it as `/Applications/Lamha.app` and opens it. To build into `dist/` without installing, use `./build.sh --no-install`.

### Update

```bash
git pull && ./build.sh
```

### Uninstall

1. In the control panel, turn off **Open at login**, then click **Quit Lamha**.
2. Move `Lamha.app` from Applications to the Trash.
3. To remove its settings as well:

```bash
defaults delete local.lamha.notch
```

## Set up

The control panel opens when you launch Lamha. You can reach it later from the **menu bar icon → Control Panel…**, or by opening the app again.

1. **Check that it is on.** The button on the Home page should be lit and say *Lamha is on*.
2. **Pick your language** at the bottom of the sidebar.
3. **Allow what you want to use** on the Permissions page. Each one is optional, and only its own feature depends on it:

| Permission | What it is for |
| --- | --- |
| **Accessibility** | Lets the volume and brightness keys drive the notch |
| **Camera** | Shows the mirror and takes photos |
| **Microphone** | Shows the level in the mirror's microphone check |
| **Desktop folder** | Saves the photos you choose. macOS asks the first time |
| **Calendar** | Shows your upcoming events |
| **Automation** | Reads and controls Spotify and Apple Music. macOS asks the first time |
| **Full Disk Access** | Shows the exact name of the active Focus |

4. **Replace Apple's volume and brightness overlay.** Turn on **Sound & Alerts → Replace Apple's overlay**, then allow Accessibility when asked. This is off by default.
5. **Add the Focus shortcuts.** macOS only lets Shortcuts switch a Focus, so the first press of the moon or person button offers to add a small shortcut. Add it, then press the button again.

## Gestures

| Do this | To |
| --- | --- |
| Click the notch, or swipe down on it with two fingers | Open it |
| Move the pointer away, or swipe up | Close it |
| Swipe left or right on the closed notch | Change track |
| Drag a file to the notch | Open the shelf |
| Click the cover art | Open the player |
| Click outside, or swipe up, in the Mirror tab | Close the mirror. It stays open while the pointer is away |
| <kbd>←</kbd> <kbd>→</kbd> <kbd>↩</kbd> <kbd>⌫</kbd> <kbd>esc</kbd> on a large photo | Previous, next, save, delete, close |
| <kbd>⌥</kbd> <kbd>⇧</kbd> + volume or brightness key | Adjust in finer steps, with Apple's overlay replaced |

Prefer hovering? Turn on **Notch & Tabs → Open on hover**.

## Privacy

There is no account and no analytics.

- **Clipboard** history lives in memory only and is never written to disk.
- **Camera** runs only while the Mirror tab is open. Unsaved photos live in memory and are gone when you quit Lamha.
- **Microphone** check reads the level only. Nothing is recorded.
- **Lyrics**, while turned on, send the song's title and artist to [lrclib.net](https://lrclib.net). This only happens for Spotify and Apple Music, never for browsers.
- **Cover art** for Spotify is downloaded from the address Spotify provides.
- **Settings, shelf file paths and study totals** are stored on your Mac.

## Troubleshooting

<details>
<summary><b>Apple's volume overlay still appears</b></summary>

Check that **Replace Apple's overlay** is on and that Lamha is allowed under System Settings → Privacy & Security → Accessibility. If it is already listed, switch it off and on again.
</details>

<details>
<summary><b>macOS asks for permissions again after a rebuild</b></summary>

macOS ties permissions to the app's signature. The build script uses your first code signing certificate if you have one, which keeps them. Without one it signs ad hoc, and each build looks like a new app.
</details>

<details>
<summary><b>Spotify or Apple Music does not show up</b></summary>

Allow Lamha to control the player under System Settings → Privacy & Security → Automation.
</details>

<details>
<summary><b>Browser sound stopped working after a macOS update</b></summary>

It relies on a private Apple interface that an update can change. Spotify and Apple Music use their public scripting interfaces and are not affected.
</details>

<details>
<summary><b>Lyrics are missing or out of step</b></summary>

Not every song has synced lyrics on lrclib.net. If they are early or late, adjust **Music → Lyrics timing**.
</details>

## FAQ

**Is Lamha free?**
Yes. It is free and open source under the [MIT license](LICENSE).

**Does it work on a Mac without a notch?**
Yes. It draws a notch-sized shape at the top of the main screen.

**Can it replace the macOS volume and brightness overlay?**
Yes. Turn on **Sound & Alerts → Replace Apple's overlay** and allow Accessibility.

**Does it work with Spotify, Apple Music and YouTube?**
Spotify and Apple Music are supported directly. Sound from browsers, such as a YouTube tab, shows up through what macOS lists as now playing.

**Is there a ready-made download?**
Not yet. For now, [install it with the build script](#install).

**هل بيدعم العربي؟**
نعم. لمحة تطبيق نوتش للماك بالعربي والإنجليزي، وبتغيّر اللغة من لوحة التحكم.

## Under the hood

Swift, SwiftUI and AppKit, with no third-party packages.

| File in `Sources/Lamha` | Role |
| --- | --- |
| `main.swift` | App life cycle, menu bar item, main switch, demo states |
| `NotchWindow.swift` | The notch panel, pointer tracking and swipes |
| `Views.swift`, `Extras.swift` | Closed and open notch, indicators, tabs, file shelf |
| `Control.swift` | The control panel |
| `MediaService.swift`, `SystemMedia.swift`, `Lyrics.swift` | Players, sound from other apps, synced lyrics |
| `SystemServices.swift`, `Modes.swift` | Volume, brightness, battery, calendar, Focus |
| `Mirror.swift`, `EdgeLight.swift` | Camera, photo queue, large photo, screen light |
| `Clipboard.swift`, `Study.swift`, `Dashboard.swift` | The clipboard, study and Mac stats tabs |
| `Language.swift` | English and Arabic |

To look at one state without real data, quit Lamha and start a demo. Other names include `mirror`, `light`, `study`, `shelf`, `mac`, `lyrics`, `volume` and `control:music`.

```bash
LAMHA_DEMO=expanded /Applications/Lamha.app/Contents/MacOS/Lamha
```

## License

[MIT](LICENSE) © 2026 Yousef Shabib

---

<div align="center">
<sub>The screenshots show the real app with sample music, events, files and a drawn camera picture (the Mac stats are real readings), placed on a drawn background.</sub>
</div>
