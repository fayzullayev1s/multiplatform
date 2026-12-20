<p align="center">
  <img src="assets/icon.png" width="112" alt="MultiPlatform">
</p>

<h1 align="center">MultiPlatform</h1>

<p align="center">
  Run many Android phones side by side on your Mac: Android 9 to 15 with Google Play, with root, or both, and LineageOS up to Android 17.<br>
  <sub>Called Multiemu in version 1.0.0 and MultiP-latform in 1.1.0.</sub><br>
  <a href="../../releases/latest"><b>Download the latest version</b></a>
</p>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-111?logo=apple">
  <img alt="Apple Silicon" src="https://img.shields.io/badge/Apple%20Silicon-M1%2B-1a7f5a">
  <img alt="Android 9–17" src="https://img.shields.io/badge/Android-9%20%E2%80%93%2017-2bd38c">
  <img alt="License GPL-3.0" src="https://img.shields.io/badge/license-GPL--3.0-555">
</p>

---

## What is MultiPlatform?

MultiPlatform is a multi-instance manager for Google's official Android emulator. One window lists all your
virtual phones; you create, start, clone and root them with a click, the way MEmu's Multiple Instance Manager works,
but on a Mac and with real Google system images.

- **Every version in one place**: Android 9, 10, 11, 12, 12L, 13, 14 and 15. A missing version downloads itself the first time you pick it.
- **Run several at once**: clone a phone and start the copies together, even of the same Android version. Clones are instant APFS copies and only use disk for what changes.
- **Three device types**:
  - **Play Store**: Google Play, Chrome and Files, like a normal phone.
  - **Play Store + Root**: the same, rooted with Magisk (`su` works), set up automatically. Tested on Android 12; the New dialog says, for each version, whether root is tested there.
  - **Root**: Google's userdebug build with `adb root` and a writable `/system`.
- **LineageOS**: Android 12 to 17 (19.1 to 24.0), downloaded and set up with one press. Versions 12 to 15 include Google Play; 16 and 17 do not.
- **Makers' systems** (experimental): One UI, HyperOS, MIUI, OriginOS, MagicOS, ColorOS, XOS and others. The versions in the list are unofficial ports by other people, each started in the emulator first, and are downloaded from SourceForge with one press. You can also choose a system image (GSI) of your own. These files are their makers' property: MultiPlatform does not host them, and not every one starts.
- **Per-device settings**: screen size, memory and CPU cores from drop-down lists.
- **Fast on Apple Silicon**: Google's emulator runs ARM64 images natively through Apple's Hypervisor.
- **AI control**: Claude, Codex, Antigravity or a local model can run the app through MCP, and the window shows every step. See [AI control](#ai-control).
- **Eight languages**: Uzbek, Russian, English, French, German, Chinese, Arabic and Spanish. Dark and light.
- **Updates itself**: a new release shows up in the app with an **Update now** button.

## Download

| Platform | File | Requirements |
|---|---|---|
| macOS | `MultiPlatform-<version>.dmg` | macOS 14 Sonoma or newer, Apple Silicon (M1 or newer), about 3 GB free per Android version and 13 GB free to start a new device |

Get it from the [latest release](../../releases/latest).

### Install

1. Open the `.dmg` and drag **MultiPlatform** to **Applications**.
2. Open MultiPlatform. The app is not notarised yet, so the first time macOS blocks it:
   open **System Settings → Privacy & Security**, scroll down and press **Open Anyway**.
3. On first launch MultiPlatform sets up Google's Android emulator (about 1.5 GB, once). If you already use
   Android Studio, it finds your existing SDK in `~/Library/Android/sdk` and skips this step.
4. Press **New device**, choose a system and a version, and press **Create**.

## AI control

MultiPlatform has an [MCP](https://modelcontextprotocol.io) server inside, so any AI app that speaks MCP can list, create, start,
stop, clone and change devices, install `.apk` files and look at a device's screen. The open window does the work, so you see who
is doing what. If the app is closed, the first call opens it. An AI can move a device to the Trash but cannot empty the Trash.

Open **Settings → AI control**, choose your AI and paste what was copied:

- **Claude Code** and **Codex**: a command for the terminal.
- **Other (JSON)**: for the settings file of Claude Desktop, Antigravity, LM Studio and other MCP hosts.

The server listens only on this Mac, for your user account, and sends nothing anywhere. What an AI app does with the answers, such as
screenshots, is up to that app.

## Updates

MultiPlatform checks this repository's latest release when it starts. When a newer version is out, an
**Update now** button appears at the bottom of the window: it downloads the new `.dmg`, verifies its SHA-256 checksum
against the one GitHub publishes, replaces the app and reopens it.

## Privacy

MultiPlatform has no account, no analytics and no tracking. It connects to the internet only to:
check this repository for updates and the list of systems, and download Google's emulator and Android images, LineageOS builds you choose
(from SourceForge), and a Java runtime if needed.
Your virtual phones live in `~/.android/avd` on your Mac.

## Build from source

```bash
git clone https://github.com/fayzullayev1s/multiplatform.git && cd multiplatform
./build.sh             # dist/app.noindex/MultiPlatform.app
./build.sh --install   # also installs to /Applications
./build.sh --dmg       # dist/MultiPlatform-<version>.dmg
```

Needs Xcode Command Line Tools (`xcode-select --install`). The app is SwiftUI (`App/Sources/MultiPlatform`), with no dependencies.

| File | What it does |
|---|---|
| `Views.swift` | The pages of the window |
| `Theme.swift`, `Motion.swift`, `Strings.swift` | Look, movement and the three languages |
| `Store.swift` | Create, start, stop, clone, delete, root |
| `Systems.swift`, [`systems.json`](systems.json), [`makers.json`](makers.json) | Other systems: puts them into the emulator image; the lists of LineageOS builds and makers' systems |
| `DockIcon.swift`, `App/DockIcon` | Each running device's own Dock icon |
| `OldName.swift` | Brings over what versions 1.0.0 and 1.1.0 stored under their old names |
| `Setup.swift` | First-run download of the Android SDK |
| `Updater.swift` | Update check and install from GitHub releases |
| `Model.swift` | Paths, Android versions, memory and CPU choices |

## Licence

MultiPlatform is free software under the **GNU General Public License v3.0** (see [LICENSE](LICENSE)), because it ships
[rootAVD](https://gitlab.com/newbit/rootAVD) and [Magisk](https://github.com/topjohnwu/Magisk) (both GPL-3.0).
Google's emulator and Android images are downloaded from Google under their own terms. Details in [THIRD_PARTY.md](THIRD_PARTY.md).

## Feedback

Found a bug or have an idea? [Open an issue](../../issues/new).

---

<sub>Android is a trademark of Google LLC. MultiPlatform is not affiliated with Google or MEmu.</sub>
