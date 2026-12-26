![Illustration of the EdgeSlide panel](docs/cover.png)

# EdgeSlide

[![CI](https://github.com/zaidmuzaffar/EdgeSlide/actions/workflows/ci.yml/badge.svg)](https://github.com/zaidmuzaffar/EdgeSlide/actions/workflows/ci.yml)
[![Latest release](https://img.shields.io/github/v/release/zaidmuzaffar/EdgeSlide)](https://github.com/zaidmuzaffar/EdgeSlide/releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

Hold **⌥ Option** and your MacBook's trackpad becomes a media remote. A colourful copy of the trackpad appears on screen and follows your finger. Slide the sides for brightness and volume, swipe the top to skip, or touch a button and lift.

**[Download the latest version](https://github.com/zaidmuzaffar/EdgeSlide/releases/latest)** · macOS 13 or later · Free and open source

## What it does

| Where | What happens |
|---|---|
| Left side | Slide for brightness |
| Right side | Slide for volume |
| Quick swipe along the top | Skip back or forward by 5 to 30 seconds |
| Top buttons | Previous, skip back, play/pause, skip forward, next |
| Bottom buttons | Keep the screen awake, screenshot of an area, screenshot of the full screen, mute |

Move your finger slowly to choose a button, then lift to press it. Lift in the empty middle to cancel. Your cursor stays where it was.

In **Settings** you can drag the buttons into any order, change what the sides and swipes do, set the skip length, and use Control, Command or fn instead of Option.

## Install

1. Download `EdgeSlide.dmg` from [Releases](https://github.com/zaidmuzaffar/EdgeSlide/releases/latest) and open it.
2. Drag **EdgeSlide** into **Applications**, then open it from there.
3. The app is not notarized by Apple, so macOS blocks it the first time. Click **Done**, go to **System Settings › Privacy & Security**, scroll down and click **Open Anyway**.

EdgeSlide lives in the menu bar. It has no Dock icon.

## Privacy

- No network code, no analytics, no account.
- It does not need the Accessibility permission and does not read what you type.
- **Screen Recording is optional.** Allow it for instant screenshots. Without it, the screenshot buttons open Apple's own screenshot toolbar.

## Known limits

- **Skipping depends on the app that is playing.** EdgeSlide asks macOS to skip, and the player decides whether to do it. Browsers may ignore it, including YouTube in Chrome. The seconds on the panel show what was asked for, not what the player did.
- Brightness only works on the built-in display.
- While the panel is open, a click near the trackpad's edges goes to EdgeSlide. If you often use ⌥-click, choose another key in Settings.
- It uses private Apple frameworks (MultitouchSupport, DisplayServices and MediaRemote), so a macOS update could break parts of it.
- Developed and tested on one MacBook Pro with an M2 Pro. The download also includes an Intel build, which has not been tested. [Reports are welcome](https://github.com/zaidmuzaffar/EdgeSlide/issues).

## Build it yourself

You need Xcode or its command line tools (`xcode-select --install`).

```bash
git clone https://github.com/zaidmuzaffar/EdgeSlide.git
cd EdgeSlide
bash test.sh       # checks the gesture rules
bash install.sh    # builds and installs to ~/Applications
bash make-dmg.sh   # makes EdgeSlide.dmg to share
```

| File | Job |
|---|---|
| `Engine.swift` | Gesture and layout logic, with no UI code |
| `Trackpad.swift` | Reads finger positions |
| `Actions.swift` | Volume, brightness, media, screenshots |
| `HUD.swift` | The on-screen panel |
| `Settings.swift` | Settings window and layout editor |
| `App.swift` | Connects everything |

## How it is tested and released

[GitHub Actions](https://github.com/zaidmuzaffar/EdgeSlide/actions) does this on a clean Mac:

- **Every push:** checks the gesture and layout rules, then builds the app for Apple Silicon and Intel.
- **Every version tag:** checks that the tag matches the app version, runs the tests, builds the DMG, verifies it, and publishes it with its SHA-256 checksum.

To release a new version, change the version in `bundle.sh`, commit, and push a tag such as `v2.6`.

## License

[MIT](LICENSE). Made by [Zaid Muzaffar](https://github.com/zaidmuzaffar).
