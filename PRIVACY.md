# Halflit privacy

Last updated: December 21, 2026

Halflit runs only on your Mac. It does not collect, send or sell any data. It has no analytics, no crash reporting service, no ads, no third-party code and no account, and it makes no network requests.

This describes the code in this repository today and the signed, notarized release built from it (version 0.1.3, on GitHub Releases). This policy will be updated before any change to what Halflit reads, stores or sends.

## Files Halflit keeps

Halflit keeps two plain JSON files in ~/Library/Application Support/Halflit/ on your Mac:

- config.json, your settings: your rules, quick scenes, don't-interrupt settings, which Night Shift, True Tone and brightness features you turned off, and your location choices (a city you picked, coordinates you typed, and the last approximate location fix if you turned that on).
- state.json, what Halflit needs to carry on after a restart: whether the schedule is paused, changes you made by hand that it is keeping, what it last switched, when the last location fix arrived, and the settings it changed first. Those are the file path of each display's previous wallpaper, your previous Terminal profile, and your previous Xcode, VS Code and Cursor theme values. They are kept so Halflit can put them back. This build does not yet have a button that does this.

If one of these files cannot be read, or was written by a newer version of Halflit, it is renamed and kept next to the new one, never overwritten. You can read, edit or delete both files yourself.

Halflit also writes short entries to the macOS system log on your Mac, such as which setting it switched and any error message. An error message can include a file path, for example a wallpaper that was not found. The log entries do not include your location. The log stays on your Mac like any other app's log.

## Location

Halflit uses a location only to calculate sunrise and sunset on your Mac. It does not look up addresses or place names and does not send your location anywhere.

- If you choose "Use this Mac's location" and allow it, Halflit asks macOS for one approximate (reduced accuracy) location. It asks again at most once a week, when your time zone changes, and when you turn the setting on or allow access. The location is rounded to two decimal places (about 1 km) and saved in config.json. Turning the setting off, picking a city or typing coordinates deletes the saved fix.
- Otherwise Halflit uses a city you pick from a short list built into the app, coordinates you type, or a rough guess from your time zone, and says when it is guessing.

## Open at Login

Only if you turn it on, Halflit asks macOS to open it when you log in. You can turn it off in Halflit or in System Settings.

## Settings Halflit reads and changes

When a rule or scene uses a feature, Halflit reads and changes these settings on your Mac only:

- Light and dark mode: reads your current appearance and whether macOS Auto appearance is on, and asks System Events to switch. macOS asks you once for Automation permission. While macOS Auto is on, Halflit does not switch and says so. It asks "Let Halflit manage Appearance?". Only if you choose Allow does Halflit turn off the macOS Auto setting, and then it applies your schedule.
- Wallpaper: reads which picture each display shows, remembers it, and checks that the pictures you chose exist and are images.
- Terminal: only if Terminal is already running, asks it to switch its default profile and open tabs to the profile you chose. macOS asks you once for Automation permission.
- VS Code and Cursor: in your settings.json (in ~/Library/Application Support/Code/User/ and ~/Library/Application Support/Cursor/User/), Halflit sets window.autoDetectColorScheme to true and sets your preferred light or dark color theme. Before its first edit it keeps a one-time copy of the file next to it, named settings.json.halflit-backup. If settings.json is a link, the real file and its backup are used. Your other settings and comments are left as they are. A file Halflit cannot read is left untouched. If the editor's settings folder exists but has no settings.json yet, Halflit creates one.
- Xcode: if Xcode is installed, reads and changes its light or dark editor theme setting.
- Night Shift, True Tone, display brightness and keyboard backlight: reads and changes them through a helper that runs on your Mac. Each previous value is remembered in memory while Halflit runs, not saved to a file. Each of these four can be turned off in the Schedule window, and then Halflit makes no call for it.

Halflit changes another app's settings only when one of your rules or scenes names a theme for that app.

## Don't-interrupt guard

To hold a switch while you are presenting, sharing your screen or on a call, Halflit checks the following on your Mac when a switch is due, and again every minute while a switch is held:

- whether an app is fullscreen on the current space, using only each window's app, size and layer;
- which apps are keeping the display awake;
- the names of running processes, to spot known screen sharing helpers;
- whether a camera is in use, and whether a microphone is in use while a call app is running.

These are on/off checks. Halflit never reads window contents, window titles or what is on your screen, never opens or records from a camera or microphone, and does not store the results. Each check can be turned off. Halflit does not request a permission for any of them.

## Shortcuts you name in a scene

If a scene names a Shortcut (for example one that turns on a Focus), Halflit runs that Shortcut on your Mac with the macOS shortcuts command when the scene applies. It runs only Shortcuts you named in your own settings, never one named by a link, the command line or another app. Shortcuts may ask for your permission the first time a Shortcut runs, and the Shortcut does whatever you built it to do, which can include things outside Halflit.

## Automation

All of this happens on your Mac:

- The halflit command line asks the running app for its status, applies one of your scenes, pauses or resumes. It talks to the app through macOS notifications that stay within your login session. Nothing listens on the network. When Halflit is not running, the command line reads config.json and state.json to show your status and never changes them. halflit doctor prints your macOS version and whether each feature is available, so you can paste it into a bug report if you choose. It does not include your location, file paths or scene names.
- halflit:// links can show status, apply one of your scenes, pause and resume. Links cannot change settings, write files, run a Shortcut by name or turn features on or off. Links that are not allowed are ignored and noted in the system log. Halflit never opens a link in reply, so the answer to a status link is written only to the system log.
- Shortcuts actions (Apply Scene, Pause Schedule, Resume Schedule, Get Halflit Status) run inside Halflit when you or your Shortcut uses them.

None of this leaves your Mac.

## Contact

Questions: help@holyschmittstudios.dev
