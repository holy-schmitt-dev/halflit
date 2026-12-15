# Hardware spikes

Features that call private APIs or depend on real hardware are not verified until a spike passes on a real MacBook on current macOS. Each entry: feature, macOS build, result (pass, fail, untested), notes.

| Spike | Covers | Result |
|---|---|---|
| S1 | Night Shift status and on/off, True Tone probe, built-in display brightness read/set, keyboard backlight read/set | untested |
| S2 | Guard signals: fullscreen, camera and mic in use (no permission prompt), screen sharing, display-sleep assertions | untested |
| S3 | Wallpaper across Spaces and two displays. For WorkspaceWallpaperAdapter check: setDesktopImageURL changes only the current Space (and what other Spaces show); the display UUID stays the same across unplug, replug and restart; desktopImageURL reads back the file just set; the user's scaling options are kept; restore puts back the original on each display, including a dynamic or Aerial original | untested |
| S4 | macOS Auto appearance conflict (AppleInterfaceStyleSwitchesAutomatically). For SystemAppearanceAdapter check: the key is in the global domain and true while System Settings > Appearance is Auto; AppleInterfaceStyle is "Dark" in dark mode and absent in light mode, including while Auto is on; System Events "set dark mode" works on macOS 27 from an accessory app and returns the new value; the Automation prompt for System Events appears once and a denial surfaces as a failed result; whether writing the Auto key takes effect live | untested |
| S5 | CoreLocation prompt from an accessory app; denied and off behavior | untested |
| S6 | Terminal, iTerm2, VS Code, Cursor and Xcode theme adapters on real installs. Terminal: the script sets the default profile and every open tab, a missing profile name gives a readable error, the Automation prompt for Terminal appears once. iTerm2: a profile with separate light and dark colors follows the appearance Halflit sets (no iTerm2 write). VS Code and Cursor: a running editor follows window.autoDetectColorScheme and the preferred light and dark themes without a reload; the settings paths are right; a symlinked settings.json keeps its link. Xcode: XCFontAndColorCurrentTheme and XCFontAndColorCurrentDarkTheme are the right keys in com.apple.dt.Xcode and a running Xcode picks up a change without a relaunch (keep the adapter off until this passes) | untested |
| S7 | Auto-brightness fighting a dim | untested |
| S8 | Notarized build running the XPC helper under hardened runtime | untested |
