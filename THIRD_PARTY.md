# Third-party notices

## Code dependencies

Halflit has no third-party code dependencies. `Package.swift` declares no packages. Halflit uses only the Swift standard library and Apple's frameworks that ship with macOS. No third-party code is included in this repository.

## No GPL code

No GPL-licensed code is included in Halflit. In particular, no code from Shifty (GPL-3.0) is copied or adapted. Halflit's declarations for the private macOS interfaces it calls are written from scratch from the method and function names, which are factual interface names. No class-dump output is included.

## Projects whose public write-ups informed Halflit

These MIT-licensed open-source projects publicly document how they use the same macOS interfaces. Their write-ups and published interface names informed which methods and functions Halflit's own code calls. No code from them is copied into Halflit. Thank you to their authors.

| Project | License | What it informed |
|---|---|---|
| nightlight | MIT | The Night Shift methods (status, on and off, warmth) and range-checking values read back |
| toneoff | MIT | The True Tone methods, and the pattern of loading at run time, checking each method exists, and reading the value back for up to a second |
| MonitorControl | MIT | Using the DisplayServices framework for built-in and Apple display brightness |
| MacBook-Keyboard-Backlight-Limiter | MIT | The keyboard backlight property and keyboard ID methods, and which calls are silently ignored on current hardware |
| Nocturnal (the dark mode toggle) | MIT | Switching dark mode through System Events instead of a private interface |

## Fonts

Halflit bundles these fonts and registers them for its own process at launch. They are never downloaded by the app. Each is licensed under the SIL Open Font License, Version 1.1; the full license texts are in `LICENSES/`.

| Font | Files | License | License text |
|---|---|---|---|
| Space Grotesk SemiBold, by the Space Grotesk Project Authors | `Sources/HalflitApp/Resources/Fonts/SpaceGrotesk-SemiBold.ttf` | SIL Open Font License 1.1 | `LICENSES/OFL-SpaceGrotesk.txt` |
| Geist Regular, Medium and SemiBold, by the Geist Project Authors | `Sources/HalflitApp/Resources/Fonts/Geist-Regular.ttf`, `Geist-Medium.ttf`, `Geist-SemiBold.ttf` | SIL Open Font License 1.1 | `LICENSES/OFL-Geist.txt` |

`Sources/HalflitApp/Resources/Fonts/` also holds the Fraunces and Atkinson Hyperlegible files staged earlier (`LICENSES/OFL-Fraunces.txt`, `LICENSES/OFL-AtkinsonHyperlegible.txt`). The current design does not use them, and the app does not register them.

## Data

The city list built into Halflit (`Sources/SchedulerCore/Cities.swift`) is a short hand-written table of city names, country codes, rounded coordinates and time zone names. It is not copied from a third-party dataset.

## Trademarks

Apple, macOS, Night Shift, True Tone, Shortcuts, Focus, Xcode and Terminal are trademarks of Apple Inc. VS Code, Cursor and iTerm2 are the names of their respective projects. Halflit uses these names only to describe what it works with. Halflit is not affiliated with or endorsed by any of them.
