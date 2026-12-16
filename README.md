<p align="center">
  <img src="docs/images/halflit-icon.png" width="160" alt="Halflit app icon: a yellow rounded square with a circle split into a navy half and a white half">
</p>

<h1 align="center">Halflit</h1>

Your Mac's look, on your schedule.

Halflit is a free, open-source menu bar app for macOS. It switches light and dark mode, True Tone, Night Shift, a light and dark wallpaper pair, developer app themes and display brightness at fixed times or at offsets from sunrise and sunset, such as "20 minutes before sunset". It runs entirely on your Mac, with no account, no analytics and no network.

> **Status: early development.** Version 0.1.0 is available as a signed download (see [Download](#download)). There is no Homebrew cask yet. You can also build the code from source and run the tests. Several features below have not yet been tested on real hardware.

## Download

**[Download Halflit for macOS](https://github.com/holy-schmitt-dev/halflit/releases/latest)**: get `Halflit-0.1.0.dmg` from the latest release. Halflit needs macOS 26 or later on a Mac with Apple Silicon.

The download is signed with a Developer ID but not yet notarized, so the first time you open it, follow these steps:

1. Drag Halflit to Applications.
2. Open it once. macOS will say it can't verify the developer, so click Done.
3. Open System Settings, then Privacy & Security, scroll down, and click Open Anyway next to the Halflit message, then confirm.

You only need to do this once. (Right-click Open no longer skips this step on current macOS.)

The DMG also includes these steps in "How to open Halflit.txt". Halflit lives in the menu bar, not the Dock.

## Screenshots

<p align="center">
  <img src="docs/images/popover-light.png" width="320" alt="Halflit menu bar popover in light mode: a large 11h countdown until light mode at 7:00 AM, the day's sun curve with draggable switch handles, Light, Schedule and Dark choices, and Pause till next switch, Open schedule and Quit buttons">
  &nbsp;
  <img src="docs/images/popover-dark.png" width="320" alt="Halflit menu bar popover in dark mode: a large 11h countdown until light mode at 7:00 AM, the day's sun curve with draggable switch handles, Light, Schedule and Dark choices, and Pause till next switch, Open schedule and Quit buttons">
</p>

![Halflit Schedule window in light mode: the 11h countdown to the next switch, the day strip with the sun curve and switch handles, the list of Light and Dark rules, and the editor for the Light rule set to 7:00 AM every day](docs/images/schedule-light.png)

![Halflit Schedule window in dark mode: the 11h countdown to the next switch, the day strip with the sun curve and switch handles, the list of Light and Dark rules, and the editor for the Light rule set to 7:00 AM every day](docs/images/schedule-dark.png)

![Halflit Settings in light mode: the Only on this Mac heading, the city search and location controls under Where the sun is, and the Night Shift, True Tone, display brightness and keyboard backlight rows under Displays](docs/images/settings-light.png)

![Halflit Settings in dark mode: the Only on this Mac heading, the city search and location controls under Where the sun is, and the Night Shift, True Tone, display brightness and keyboard backlight rows under Displays](docs/images/settings-dark.png)

## What it does

- **A schedule you choose.** Each rule fires at a fixed time, or at sunrise, sunset, civil dawn or civil dusk plus or minus a number of minutes. A rule can run on any set of weekdays, so weekdays and weekends can follow different schedules.
- **One schedule, many settings.** A rule changes only the settings it names. Each setting follows the most recent rule that set it, so dark mode at sunset minus 20 and Night Shift at 10 PM can live side by side.
- **Works out what is due instead of replaying missed rules.** Halflit computes the desired state from your rules, your location and the time. After sleep, a restart, a time zone change or a rule edit it moves straight to that state, and it changes only the settings that differ.
- **Stays out of the way.** The don't-interrupt guard can hold a switch while an app is fullscreen, while you present, share your screen or are on a call. The switch applies when that ends, or after two hours by default.
- **Pause and hand changes.** Pause until the next switch, until midnight or for a set time. If you switch light or dark mode yourself, Halflit leaves it until the next switch (you can turn this off).
- **Scriptable.** A `halflit` command line, `halflit://` links and Shortcuts actions can show status, apply one of your scenes, pause and resume.
- **Local only.** Location is used only to calculate sunrise and sunset, on your Mac. Halflit sends nothing anywhere.

## Feature status

"Unverified on hardware" means the code is written and covered by tests that use fakes, but it has not yet passed its check on a real Mac. Those checks are listed in [docs/spikes.md](docs/spikes.md).

| Feature | How it works | Status |
|---|---|---|
| Schedule (fixed times, sun offsets, weekdays, time zones, daylight saving, polar day and night) | Pure Swift, offline solar math | Built and unit tested |
| Menu bar popover, Schedule window, day strip | SwiftUI | Built. In the Schedule window rules can be added, edited (scene, time or sun event, offset, weekdays), turned on and off, deleted and moved along the day strip. The popover has Light, Dark and Schedule (follow the schedule) and a pause menu. Looks sets what Light and Dark switch: Night Shift warmth, brightness, True Tone, wallpaper, and Terminal, VS Code and Cursor themes. Other scenes are still edited in `config.json` |
| Location | Approximate location from macOS (optional), a built-in city list, typed coordinates, or a guess from your time zone | Built. The permission prompt from a menu bar app is unverified on hardware (S5) |
| Light and dark mode | Asks System Events to switch (public, scriptable) | Built, unverified on hardware (S4) |
| Wallpaper pair | `NSWorkspace` desktop picture per display (public) | Built, unverified on hardware (S3). Changes the current Space only. Dynamic and Aerial wallpapers cannot be set this way |
| Terminal theme | Asks Terminal to switch profile, only if Terminal is already running (public) | Built, unverified on hardware (S6) |
| iTerm2 | Not changed by Halflit. Turn on separate light and dark colors in your iTerm2 profile and it follows the appearance Halflit sets | Guide only |
| VS Code and Cursor themes | Edits `settings.json` once so the editor follows the system appearance with your chosen light and dark themes | Built, unverified on hardware (S6) |
| Xcode theme | Writes Xcode's light or dark editor theme setting | **Experimental.** The setting names are not confirmed (S6). Avoid naming an Xcode theme in a rule until that check passes |
| Focus link | Runs a Shortcut you name (for example one with a Set Focus action) with `/usr/bin/shortcuts` | Built, unverified on hardware (S9) |
| Don't-interrupt guard | Fullscreen windows, display-sleep assertions, known screen sharing processes, camera and microphone "in use" flags (public) | Built, unverified on hardware (S2) |
| Night Shift on, off and warmth | Private macOS interface, through the helper | **Experimental, unverified on hardware (S1).** Needs the bundled helper |
| True Tone | Private macOS interface, through the helper | **Experimental, unverified on hardware (S1).** Needs the bundled helper |
| Display brightness | Private macOS interface, through the helper | **Experimental, unverified on hardware (S1, S7).** Gradual ramps are not in this build |
| Keyboard backlight | Private macOS interface, through the helper | **Experimental, unverified on hardware (S1, S7)** |
| Command line | `halflit`, talking to the app over local macOS notifications | Built, unverified on hardware (S9) |
| `halflit://` links and Shortcuts actions | URL handler and App Intents | Built. They need the bundled app (S9) |
| Open at Login | `SMAppService` | Built |
| Put settings back when you quit | Previous values are remembered | Not in this build |

## Requirements

- macOS 26 or later
- A Mac with Apple Silicon
- To build: a Swift 6 toolchain (the one in current Xcode)

## Build from source

```sh
swift build
swift test
```

`swift build` compiles the libraries, the menu bar app, the private-feature helper and the `halflit` command line (in `.build/debug/`). The tests use fakes for every system call, so running them never changes your appearance, wallpaper, displays or other apps' settings.

Packaging the app (`Halflit.app` with its Info.plist, the `halflit://` URL type, the helper at `Contents/XPCServices/HalflitHelper.xpc`, entitlements and signing) is a later manual step and is not described here yet. Until the helper is bundled, Night Shift, True Tone, brightness and keyboard backlight report that the helper could not be reached, and links and Shortcuts actions are not registered with macOS.

### Build the app from source

```sh
scripts/package-app.sh
```

This builds the three executables in release and writes `dist/Halflit.app` with the helper at `Contents/XPCServices/HalflitHelper.xpc`, the `halflit` command line at `Contents/MacOS/halflit` and the `halflit://` URL type. You can pass another output folder inside the repo as the only argument. The app is ad-hoc signed, so it is meant for the Mac that built it. It is not notarized. The script checks the bundle and its signature but does not open the app.

## Private macOS interfaces

Night Shift, True Tone, display brightness and the keyboard backlight have no public macOS API. Halflit uses Apple's private interfaces for them, the same ones several open-source Mac utilities use (see [THIRD_PARTY.md](THIRD_PARTY.md)). They can change or stop working in any macOS update. This is why they are kept apart from everything else:

- **One module.** Only `Sources/PrivateBridge` touches a private framework. Frameworks are loaded at run time and never linked. Every method is checked to exist before it is called.
- **A separate helper process.** Those calls run in an XPC helper, so a crash there cannot take down the app or its schedule. The helper accepts connections only from Halflit itself.
- **Checked before use.** Each feature reports one of available, not yet tested on this macOS build, unavailable or stopped. No macOS build has passed the hardware check yet, so today the best a feature can report is "not yet tested on this macOS version".
- **Read back after every change.** After each change the helper reads the value back for up to one second and tries once more. If the value did not stick, the feature is marked as stopped and Halflit does not report success. Values read back are range checked.
- **An off switch per feature.** In the Schedule window, under Settings, each of the four that your Mac has gets its own switch. Turned off, Halflit makes no call for it at all. The setting is saved in `config.json` as `disabledPrivateFeatures`.
- **Everything else keeps working.** The schedule, light and dark mode, wallpaper, app themes and the guard do not depend on the helper.

`halflit doctor` prints your macOS version and the state of each of these features, for bug reports. It does not include your location, file paths or scene names.

Halflit is not affiliated with or endorsed by Apple. Night Shift, True Tone, macOS, Shortcuts and Focus are Apple's names, used here only to describe what Halflit works with.

## Automation

All three routes run the same small, fixed set of commands: show status, apply one of your scenes, pause and resume. None of them can change your settings, write files, run a Shortcut by name or turn features on or off.

### Command line

```text
Usage: halflit <command> [--json]

Commands:
  status            The scene now, whether Halflit is paused or holding, and the next switch.
  next              The next scheduled switch.
  apply <scene>     Apply one of your scenes now. It stays until the next switch.
  pause [length]    Pause switching: next (until the next switch, the default), tomorrow,
                    30m or 2h (1 minute to 24 hours).
  resume            End a pause.
  doctor            The macOS version and each feature's check, for bug reports.
  help              This text.

status, next and doctor work from your saved settings when Halflit is not running.
Exit codes: 0 done, 1 Halflit refused the request, 2 the command was not understood,
3 Halflit is not running.
```

Examples:

```sh
halflit status --json
halflit apply Dark
halflit pause 30m
halflit resume
```

Scene names are the quick scenes listed in Halflit (Light and Dark by default). A name that does not match one of yours is refused. The command line talks to the running app through macOS distributed notifications within your login session. Nothing listens on the network. The app answers at most 30 requests every 10 seconds.

### Links

| Link | Does |
|---|---|
| `halflit://status` | Writes the status to the system log |
| `halflit://next` | Writes the next switch to the system log |
| `halflit://doctor` | Writes the feature checks to the system log |
| `halflit://apply?scene=Dark` | Applies one of your scenes |
| `halflit://pause` | Pauses until the next switch |
| `halflit://pause?for=30m` | Pauses for 30 minutes (`for` takes 1m to 24h, for example `45m` or `2h`) |
| `halflit://pause?until=next` | Pauses until the next switch (`until` also takes `tomorrow`) |
| `halflit://resume` | Ends a pause |

Any web page or app can try to open a link, so links are limited: at most 10 a minute, no unknown or repeated parameters, and no callback links (Halflit never opens a URL in reply, so read-only links answer only in the system log). Refused links do nothing and are noted in the system log.

### Shortcuts actions

Apply Scene, Pause Schedule (minutes, or empty for until the next switch), Resume Schedule and Get Halflit Status. Shortcuts lists them once the app is bundled.

## Permissions

Halflit asks macOS for these only when you use the feature that needs them:

- **Location** (optional): to calculate sunrise and sunset. You can pick a city or type coordinates instead.
- **Automation for System Events**: to switch light and dark mode.
- **Automation for Terminal**: to switch Terminal's profile.
- **Shortcuts** may ask the first time a Shortcut you named runs.

Halflit does not request Camera, Microphone, Screen Recording, Accessibility or Full Disk Access. The guard reads only whether a camera or microphone is in use, never what it captures. Confirming on real hardware that macOS shows no prompt for these checks is part of spike S2.

## Privacy

Halflit makes no network requests and has no analytics, crash reporting or account. Your settings live in two JSON files in `~/Library/Application Support/Halflit/`. Location is rounded to about 1 km and never leaves your Mac. When you turn on app themes, Halflit edits those apps' settings on your Mac (VS Code and Cursor `settings.json`, with a one-time backup, and Xcode's theme setting). The full details are in [PRIVACY.md](PRIVACY.md).

## Support

Halflit is free and maintained on a best-effort basis. macOS updates can break the private-interface features. When that happens, the rest of Halflit keeps working and the Schedule window says which feature stopped. When you report a problem, please include the output of `halflit doctor`.

- Contributing: [CONTRIBUTING.md](CONTRIBUTING.md)
- Security issues: please report privately, see [SECURITY.md](SECURITY.md)
- Third-party notes and credits: [THIRD_PARTY.md](THIRD_PARTY.md)
- Design notes: [docs/SPEC.md](docs/SPEC.md) and [docs/DESIGN.md](docs/DESIGN.md)

## License

MIT. See [LICENSE](LICENSE). Copyright (c) 2026 Holy Schmitt Studios LLC.

Provided as is, with no warranty. Halflit uses undocumented Apple interfaces that can stop working after a macOS update.

## Contact

help@holyschmittstudios.dev

Made by Holy Schmitt Studios LLC.
