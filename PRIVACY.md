# Halflit privacy

Last updated: December 15, 2026

Halflit runs only on your Mac. It does not collect, send or sell any data. It has no analytics, no crash reporting service, no account and makes no network requests.

Settings are stored in a local file on your Mac (~/Library/Application Support/Halflit/). If you allow location access, Halflit uses your approximate location once to compute sunrise and sunset on your Mac; the location is not sent anywhere.

When you turn on a feature that changes your Mac or other apps, Halflit reads and changes these settings on your Mac only:

- Light and dark mode: reads your current appearance and whether macOS Auto appearance is on, and asks System Events to switch (macOS asks you once for Automation permission).
- Wallpaper: reads which picture each display shows, remembers it so it can be put back, and checks that the pictures you chose exist and are images.
- Terminal: if Terminal is already running, asks it to switch its default and open windows to the profile you chose (macOS asks you once for Automation permission).
- VS Code and Cursor: reads and edits the color theme lines in your settings.json, and keeps a one-time copy of the file next to it (settings.json.halflit-backup). Your other settings and comments are left as they are.
- Xcode: reads and changes its light or dark editor theme setting.

None of this leaves your Mac.

This policy will be updated before release to describe exactly what the shipped app does.

Questions: help@holyschmittstudios.dev
