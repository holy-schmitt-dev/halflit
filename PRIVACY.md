# Halflit privacy

Last updated: December 15, 2026

Halflit runs only on your Mac. It does not collect, send or sell any data. It has no analytics, no crash reporting service, no account and makes no network requests.

Halflit keeps two plain JSON files in ~/Library/Application Support/Halflit/ on your Mac:

- config.json, your settings: your rules, quick scenes, don't-interrupt settings and location choices (a city you picked, coordinates you typed, and the last approximate location fix if you turned that on).
- state.json, what Halflit needs to carry on after a restart: whether the schedule is paused, changes you made by hand that it is keeping, what it last switched, the settings it changed first so it can put them back (the file path of each display's previous wallpaper, your previous Terminal profile, and your previous Xcode, VS Code and Cursor theme values), and when the last location fix arrived.

If one of these files cannot be read, or was written by a newer version of Halflit, it is renamed and kept next to the new one, never overwritten. Halflit also writes short entries to the macOS system log on your Mac, such as which setting it switched and any error message (which can include a file path, for example a wallpaper that was not found). The log entries do not include your location.

Location: Halflit uses a location only to calculate sunrise and sunset on your Mac. It does not look up addresses or place names and does not send your location anywhere.

- If you turn on "Use my approximate location" and allow it, Halflit asks macOS for one approximate (reduced accuracy) location. It asks again at most once a week, when your time zone changes, and when you turn the setting on or allow access. The location is rounded to two decimal places (about 1 km) and saved in config.json. Turning the setting off deletes the saved fix.
- Otherwise Halflit uses a city you pick from a list built into the app, coordinates you type, or a rough guess from your time zone, and says when it is guessing.

Open at Login: only if you turn it on, Halflit asks macOS to open it when you log in. You can turn it off in Halflit or in System Settings.

When you turn on a feature that changes your Mac or other apps, Halflit reads and changes these settings on your Mac only:

- Light and dark mode: reads your current appearance and whether macOS Auto appearance is on, and asks System Events to switch (macOS asks you once for Automation permission).
- Wallpaper: reads which picture each display shows, remembers it so it can be put back, and checks that the pictures you chose exist and are images.
- Terminal: if Terminal is already running, asks it to switch its default and open windows to the profile you chose (macOS asks you once for Automation permission).
- VS Code and Cursor: reads and edits the color theme lines in your settings.json, and keeps a one-time copy of the file next to it (settings.json.halflit-backup). Your other settings and comments are left as they are.
- Xcode: reads and changes its light or dark editor theme setting.
- Night Shift, True Tone, display brightness and keyboard backlight: reads and changes them through a helper that runs on your Mac, and remembers each previous value so it can be put back.

Don't-interrupt guard: to hold a switch while you are presenting, sharing your screen or on a call, Halflit checks the following on your Mac when a switch is due, and again every minute while a switch is held:

- whether an app is fullscreen on the current space, using only each window's app, size and layer;
- which apps are keeping the display awake;
- the names of running processes, to spot known screen sharing helpers;
- whether a camera is in use, and whether a microphone is in use while a call app is running.

These are on/off checks. Halflit never reads window contents, window titles or what is on your screen, never opens or records from a camera or microphone, and does not store the results. Each check can be turned off. None of them asks for a permission.

Shortcuts you name in a scene: if a scene names a Shortcut (for example one that turns on a Focus), Halflit runs that Shortcut on your Mac with the macOS shortcuts command when the scene applies. It runs only Shortcuts you named in your own settings, never one named by a link, the command line or another app. Shortcuts may ask for your permission the first time a Shortcut runs, and the Shortcut does whatever you built it to do.

Automation (all on your Mac):

- The halflit command line asks the running app for its status, applies one of your scenes, pauses or resumes. It talks to the app through macOS notifications that stay within your login session; nothing listens on the network. When Halflit is not running, it reads config.json and state.json to show your status and never changes them. halflit doctor prints your macOS version and whether each feature is available, for you to paste into a bug report if you choose; it does not include your location, file paths or scene names.
- halflit:// links can show status, apply one of your scenes, pause and resume. Links cannot change settings, write files, run a Shortcut by name or turn features on or off. Links that are not allowed are ignored and noted in the system log. Halflit never opens a link in reply, so the answer to a status link is written only to the system log.
- Shortcuts actions (Apply Scene, Pause Schedule, Resume Schedule, Get Halflit Status) run inside Halflit when you or your Shortcut uses them.

None of this leaves your Mac.

This policy will be updated before release to describe exactly what the shipped app does.

Questions: help@holyschmittstudios.dev
