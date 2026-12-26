<p align="center"><img src="docs/assets/app-icon.png" width="88" alt="Volo"></p>

<h1 align="center">Volo</h1>

<p align="center">Switch speakers, adjust your microphone, and mix apps from the Mac menu bar.</p>

<p align="center">
  <a href="https://github.com/imboni/usb-volume/releases/download/v0.5.0/Volo-0.5.0-arm64.zip">Download Volo 0.5.0 for Mac</a> ·
  <a href="https://imboni.github.io/usb-volume/">Website</a> ·
  <a href="README.zh-CN.md">简体中文</a> ·
  <a href="https://github.com/imboni/usb-volume/issues">Issues</a>
</p>

<p align="center">
  <img alt="macOS 14.2 or later" src="https://img.shields.io/badge/macOS-14.2%2B-172935">
  <img alt="Apple Silicon" src="https://img.shields.io/badge/Apple-Silicon-376761">
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-376761"></a>
  <a href="https://github.com/imboni/usb-volume/actions/workflows/build.yml"><img alt="Build and test" src="https://github.com/imboni/usb-volume/actions/workflows/build.yml/badge.svg"></a>
</p>

Turn down music without missing a call. Switch from speakers to headphones, then choose a different microphone for the meeting. Volo follows your Mac’s default output and remembers app levels. An optional Chrome / Edge extension lets you adjust individual tabs.

<p align="center">
  <img src="docs/assets/mixer-light-en.png" width="350" alt="Volo menu bar panel in light appearance">
  &nbsp;&nbsp;
  <img src="docs/assets/mixer-dark-en.png" width="350" alt="Volo menu bar panel in dark appearance">
</p>
<p align="center"><sub>Volo in light and dark mode on macOS, with sample audio sources and backgrounds.</sub></p>

## Install Volo

**Apple Silicon · macOS 14.2 or later** &nbsp; [Mac app](https://github.com/imboni/usb-volume/releases/download/v0.5.0/Volo-0.5.0-arm64.zip) · [Chrome / Edge extension](https://github.com/imboni/usb-volume/releases/download/v0.5.0/Volo-BrowserExtension-0.5.0.zip) · [SHA-256 checksums](https://github.com/imboni/usb-volume/releases/download/v0.5.0/SHA256SUMS.txt) · [Release notes](https://github.com/imboni/usb-volume/releases/tag/v0.5.0)

1. Download the Mac app. If you already use Volo or USB Volume, pause playback and quit the running copy before replacing it.
2. Unzip the archive and move `Volo.app` to **Applications**. Replace the old copy. If you upgraded from USB Volume, move `USB 音量.app` to the Trash. Volo keeps the same app identifier and preference keys.
3. Open Volo and click its waveform icon in the menu bar. Start with a low volume. macOS may ask for permissions again after an upgrade.

The app has an ad hoc signature and has not been notarized by Apple. If macOS blocks the first launch, verify the download and use **System Settings → Privacy & Security → Open Anyway** only if you trust the source.

<details>
<summary>Verify the download</summary>

Run this command before unzipping. Compare the first 64 characters of the result with the entry for the same file in [SHA256SUMS.txt](https://github.com/imboni/usb-volume/releases/download/v0.5.0/SHA256SUMS.txt). If they differ, discard the archive. For the optional extension, substitute `Volo-BrowserExtension-0.5.0.zip`.

```sh
cd ~/Downloads
shasum -a 256 Volo-0.5.0-arm64.zip
```

</details>

<details>
<summary>Build from source</summary>

Install Apple Command Line Tools with `xcode-select --install` if needed. Run the following commands, then move `build/Volo.app` to **Applications**.

```sh
git clone https://github.com/imboni/usb-volume.git
cd usb-volume
bash build.sh
```

</details>

## Use the panel

| To… | In Volo |
| --- | --- |
| Change speakers or headphones | Choose **Output**, click the device name, then pick an output. The main slider and speaker button control its level and mute. |
| Adjust a microphone | Choose **Input** and select the default input. Gain and mute are available independently when the hardware exposes writable controls. |
| Turn down one app | Start playback on the selected output. Drag the app’s slider or click its speaker button. Moving the slider also unmutes that app. |
| Browse a long app list | Scroll normally. Hold **Option** while scrolling over an app slider to change its level. |
| Reset a mix | Reset restores app levels to 100% and clears app mutes. The master level stays unchanged. |
| Open more settings | Use the upper-right buttons for macOS Sound and Volo preferences. Right-click the menu bar icon to pause or resume control. |

App levels apply on top of master volume. At **100%** an app plays without additional attenuation. A new process may start at the master level until Volo detects it and restores its mix. Browser helpers are grouped with the parent app when macOS provides enough information.

The 300-point panel uses Liquid Glass on macOS 26 and later, with a frosted background on earlier systems. It supports light and dark appearances, keyboard navigation, Reduce Motion, and 14 languages including right-to-left Arabic.

### Volume feedback

Volo can play a short tone when you finish adjusting the master slider or an app slider. It stays silent if the master output or the app you adjusted is muted or at zero. Turn off **Volo Settings → Play feedback when adjusting volume** to disable the tone.

### Launch at login

After installing Volo in Applications, enable **Volo Settings → Launch at login** if you want it to start automatically. If macOS requests approval, use the System Settings button to review the login item. You can still open Volo manually while approval is pending.

If registration fails after an upgrade, check **System Settings → General → Login Items**. If an entry points to a previous copy, remove only that entry. If you want automatic startup and the current version is missing, use **+** to add `/Applications/Volo.app`. Leave the current entry and existing permissions in place. Approve any new request in macOS yourself.

### Which controls are available?

| Device capabilities | Output controls |
| --- | --- |
| Stereo playback only, with writable system volume and mute | Direct system control plus per-app mixing. Examples include built-in speakers, wired headphones, AirPods, and compatible USB DACs. |
| Stereo playback only, without both system controls | Choose the device to enable software volume and per-app mixing. This can work with fixed-volume USB speakers and HDMI or DisplayPort displays. The macOS slider may stay disabled. |
| Mono, surround, input and output on the same device, AirPlay, or a rate outside 8–192 kHz | Master volume and mute only, if both system controls are writable. Stereo app controls return when a headset leaves call mode and supports playback-only stereo again. |

Device support depends on the controls and channel layout reported to Core Audio. Virtual and aggregate outputs are excluded. Volo keeps separate app mixes for built-in speakers, Bluetooth, and software-controlled outputs. Additional native wired headphones and external devices have their own saved mixes.

For fixed-volume USB speakers, enable automatic detection in preferences to get a prompt when connecting. If you dismissed it, click **Enable** next to the speaker or choose it from the output list.

### Volume keys

macOS handles the volume keys on system-controlled outputs. For software volume, select the device as your Mac’s output and open **Volo preferences → Keyboard volume keys → Authorize…**. Hold **Shift + Option** for finer adjustments. Panel sliders work without keyboard access.

If the keys do nothing, check the selected output and try **Fn** if your keyboard sends function keys. After an upgrade, check the entry for `/Applications/Volo.app` in **System Settings → Privacy & Security → Accessibility**. If only the old entry is authorized, replace it with Volo.

### Browser tabs

<p align="center"><img src="docs/assets/browser-light-en.png" width="320" alt="Browser companion with separate sliders for three sample tabs"></p>

1. Unzip the [extension download](https://github.com/imboni/usb-volume/releases/download/v0.5.0/Volo-BrowserExtension-0.5.0.zip), or open the bundled extension folder from Volo’s globe button. Copy the entire **BrowserExtension** folder to a permanent location.
2. In Chrome or Edge **116+**, open `chrome://extensions` or `edge://extensions`. Enable **Developer mode**, choose **Load unpacked**, and select that folder.
3. Open a regular web page. Click the extension and enable control for that tab. Repeat for other tabs.

Tab sliders live in the extension popup. Tab, browser-app, and master levels combine. Restarting the browser ends tab control. Safari, browser-internal pages, and some protected media are unsupported. See the [extension guide](BrowserExtension/README.md).

## Audio and privacy

- Volo reads device properties to adjust input gain and hardware mute. It never opens a microphone stream. A conferencing app may use its own selected microphone and mute control.
- Native master controls work without playback capture. Software volume and individual app mixes, including restored settings, require system audio recording access. The extension captures only tabs you enable. Audio stays in memory on your Mac. Volo has no accounts or telemetry.
- **Pause playback before stopping control or quitting.** Removing attenuation can make audio louder. Creating a route can briefly interrupt sound, and other audio processors may conflict. If an app’s silent route fails, Volo attempts to mute the master and displays an error. Resolve the issue before unmuting. App mute cannot guarantee privacy.

## Diagnostics and development

These read-only commands list devices and report the running app’s state.

```sh
/Applications/Volo.app/Contents/MacOS/Volo --list-devices
/Applications/Volo.app/Contents/MacOS/Volo --list-inputs
/Applications/Volo.app/Contents/MacOS/Volo --status
```

For software-controlled outputs, compare `--status` before and after pressing volume down. `mediaKeys.recognizedMediaEvents` counts received volume keys and `ui.mediaKeyActionCount` counts handled actions.

Volo uses Objective-C, AppKit, Core Audio, and C with no third-party runtime dependencies.

```sh
bash test.sh
bash test-ui.sh --all-locales
node --test BrowserExtension/tests/*.test.js
python3 Tests/ReleaseResources.py --app build/Volo.app
bash package-release.sh
```

Native UI tests use simulated audio in a logged-in macOS graphical session. See [CONTRIBUTING.md](CONTRIBUTING.md) for browser tests, hardware checks, translations, and release steps. [Report an issue](https://github.com/imboni/usb-volume/issues) with your macOS version, device model, and reproduction steps. Remove personal details from diagnostics first.

[MIT license](LICENSE) · Copyright © 2026 Boni.
