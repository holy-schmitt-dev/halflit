# Hardware spikes

Features that call private APIs or depend on real hardware are not verified until a spike passes on a real MacBook on current macOS. Each entry: feature, macOS build, result (pass, fail, untested), notes.

| Spike | Covers | Result |
|---|---|---|
| S1 | Night Shift status and on/off, True Tone probe, built-in display brightness read/set, keyboard backlight read/set | untested |
| S2 | Guard signals: fullscreen, camera and mic in use (no permission prompt), screen sharing, display-sleep assertions | untested |
| S3 | Wallpaper across Spaces and two displays | untested |
| S4 | macOS Auto appearance conflict (AppleInterfaceStyleSwitchesAutomatically) | untested |
| S5 | CoreLocation prompt from an accessory app; denied and off behavior | untested |
| S6 | Terminal, iTerm2, VS Code, Cursor and Xcode theme adapters on real installs | untested |
| S7 | Auto-brightness fighting a dim | untested |
| S8 | Notarized build running the XPC helper under hardened runtime | untested |
