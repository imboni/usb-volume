# Contributing to Volo

Volo is the new name for USB Volume. The repository URL, bundle identifier `local.lee.USBVolume`, and existing preference keys stay stable so upgrades keep user settings. The app and executable are both named Volo.

Small, focused changes are welcome. For larger changes, describe the user-facing problem in an issue first.

## Source map

| Path | Purpose |
| --- | --- |
| `Sources/main.m` | Menu bar lifecycle, routing choices, keyboard ownership, and diagnostics |
| `Sources/Glass.m` | Adaptive glass surfaces, older macOS materials, and accessible contrast |
| `Sources/MixerControls.m`, `Sources/PickerButton.m`, `Sources/SettingsController.m` | Output and input controls, custom pickers, and preferences |
| `Sources/MediaKeys.m`, `Sources/StatusServer.m` | Volume keys and read-only status service |
| `Sources/AudioController.m` | Core Audio device discovery, process taps, per-app mixes, and output routing |
| `Sources/SystemVolume.m` | System volume and mute capability checks, reads, and writes |
| `Sources/InputController.m` | Default input selection, input gain and mute through hardware properties |
| `Sources/VolumeDSP.c` | Allocation-free gain, mute, ramping, and feedback |
| `Resources/Localization/` | Native UI translations |
| `BrowserExtension/` | Chrome / Edge companion |
| `docs/` | Static GitHub Pages website and translations |
| `Tests/` | Native state, DSP, UI, localization, and release checks |

## Local checks

Use macOS 14.2+, Apple Command Line Tools, Python 3, and Node.js 18+.

```sh
bash test.sh
bash test-ui.sh --all-locales
node --test BrowserExtension/tests/*.test.js
bash build.sh
python3 Tests/ReleaseResources.py --app build/Volo.app
```

The native UI suite requires an active graphical session and runs with simulated devices and app preferences. Inspect a view interactively or export a screenshot with these commands.

```sh
bash test-ui.sh --show --language ar --appearance dark
bash test-ui.sh --show --scenario settings --language zh-Hans --appearance light
bash test-ui.sh --language en --appearance light --skip-motion --scenario bluetooth --glass-preview /tmp/volo.png
```

On macOS 14.4 or later, `--glass-preview` captures the test panel and its sample wallpaper together. Only the test target links ScreenCaptureKit. Use `--screenshot` to inspect controls without desktop effects.

For website and extension browser tests, install Python Playwright (`python3 -m pip install playwright`) and Google Chrome. In one terminal, serve the repository.

```sh
python3 -m http.server 8765 --bind 127.0.0.1
```

Run both tests in another terminal.

```sh
python3 Tests/WebsiteUI.py --base http://127.0.0.1:8765/docs
python3 BrowserExtension/tests/popup_ui.py --base http://127.0.0.1:8765
```

## Audio checks

Use `build/Volo.app/Contents/MacOS/Volo` with `--list-devices`, `--list-inputs`, or `--status` for read-only diagnostics. The last command needs a running instance. Remove personal details before sharing output.

Automated device tests simulate Core Audio. The browser suite uses deterministic tabs. For changes to routing or controls, verify the relevant scenarios with hardware and live tabs when available. Report what you tested and which combinations remain unverified.

| Scenario | Check |
| --- | --- |
| Native speakers, wired headphones, Bluetooth, USB DAC | Opening the panel preserves volume and mute. The macOS volume keys still work. Switching outputs restores the appropriate app mix. |
| Fixed-volume USB speakers or a stereo display | Control starts after explicit activation. Test independent app levels, mute, reconnect, media keys, and separate system alert routing. |
| Bluetooth calls and duplex interfaces | Keep the supported master controls. Verify that no playback aggregate opens microphone channels and that the app mix returns on supported stereo playback. |
| Feedback | Check a master and an app slider on native and software outputs. Expect one short tone after each adjustment. Check silence with feedback disabled, muted output, zero gain or a muted app. Check that the system keeps its native volume keys. |
| Input controls | Check read-only, gain-only, mute-only, and fully adjustable devices. A disconnected or replaced input must reject stale controls. Input management must never start a capture stream. |
| Chrome / Edge | Enable two ordinary tabs, adjust them separately, then close one. The other should keep its level. |

Start quietly and pause playback before stopping software control. Record initial device selections and restore them after a manual test. Never attach private audio to a bug report.

## Translations

The app, extension, and website support the same 14 languages. Keep keys and format placeholders consistent with English.

| Surface | Files |
| --- | --- |
| Native | `Resources/Localization/<language>.json` |
| Extension | `BrowserExtension/_locales/<Chrome locale>/messages.json` |
| Website | `docs/locales/<language>.json` |

Keep `docs/index.html` in sync with `docs/locales/en.json` so the English guide and links still work without JavaScript. `Tests/WebsiteUI.py` checks visible text, image descriptions, accessibility labels, and fallback after a failed language switch.

Use concise labels and keep the name Volo in every language. Check long device and application names, multiline errors, keyboard focus, and Arabic layouts in both appearances. Sliders should increase from left to right in every language.

## Releases

1. Set the same release version in `Info.plist` and `BrowserExtension/manifest.json`. Increment the native build number. Add `releases/v<version>.md`, update the changelog, and check both READMEs, the extension guide and the website for stale links.
2. Run the checks above, then `bash package-release.sh` on Apple Silicon. The default output directory is `build/release-<version>/artifacts/`. From that directory, run `shasum -a 256 -c SHA256SUMS.txt` and inspect both archives.
3. Publish `Volo-<version>-arm64.zip`, `Volo-BrowserExtension-<version>.zip` and `SHA256SUMS.txt` under the matching tag. Verify the downloads against the checksums. Keep previous release assets intact.

Document the ad hoc signature and lack of Apple notarization. Check that upgrades from `USB 音量.app` preserve preferences. Use an isolated account to check login item approval, stale entries after an upgrade, and manual launch. Preserve existing permissions and restore the initial login item state after testing. Use screenshots of the production views and label sample sources.

Contributions are distributed under the project’s [MIT license](LICENSE).
