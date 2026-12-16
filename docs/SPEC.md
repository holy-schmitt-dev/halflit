# Halflit: technical design (v1)

This is the working design for Halflit v1. Tags: [F] checked against a source, [S] search snippet only, [H] judgment not yet verified, [U] needs a hardware spike.

## 1. Product

**One line:** a free, open-source, local-only Mac menu bar app that switches your Mac's look on a schedule you actually control: fixed times or offsets from sunrise and sunset, for light and dark mode, True Tone, Night Shift, wallpaper, dev app themes and evening dimming.

**Why it exists:** macOS Auto appearance only flips at sunrise and sunset. People want "twenty minutes before sunset" or a fixed time, plus other display settings, as building blocks for automations. It is a studio showcase: small, polished, genuinely useful, free. No revenue, no expenses planned.

**Goals**
1. Flexible schedule: fixed time or sunrise/sunset plus or minus an offset, per day of week, with separate weekday and weekend schedules.
2. One schedule drives many settings (appearance, True Tone, Night Shift with warmth, wallpaper pair, dev app themes, brightness and keyboard backlight, Focus link).
3. Does not interrupt: holds switching during fullscreen, calls and screen sharing; one-tap "pause until next switch".
4. Scriptable from outside: Shortcuts actions, a URL scheme and a CLI (Home Assistant and anything else).
5. Beautiful, in the studio's Liquid Glass direction.
6. Local only: no network, no accounts, no analytics.

**Non-goals for v1:** App Store release; Intel Macs; Windows or Linux; third-party monitor brightness (DDC); any network feature (webhooks, sync, update checks); automatic per-app appearance; iOS companion; a paid tier.

**Strongest case against , answered**
- True Tone and Night Shift have no public API. Answer: contain it (section 2). If Apple breaks it, the app still schedules dark mode, wallpaper and the rest, and says plainly which features are off.
- Existing apps already do part of this. Landscape [F/S, today]: NightOwl (closed source, 141k+ downloads claimed on its site, time and sun based, no offsets seen), happymode (Feb 2026 blog, dark mode only), Solace (paid, $4.99, per a vendor blog), Shifty (GPL, Night Shift only, last code push Sep 2022), nightlight CLI (Night Shift CLI, MIT, active Nov 2026), NightFade (gradual Night Shift warmth), Nyxnix/sundial (wallpaper by time of day), HourGlow (Tahoe wallpaper scheduler, GitHub), muuvmuuv/Gloaming ("Sundial for macOS"), toneoff (True Tone toggle, Oct 2026). Nobody I found combines offsets plus appearance plus True Tone plus Night Shift plus wallpaper plus dev themes plus guard plus automation hooks in one polished app. That combination, and the design, is the product.
- Apple may add this. No sign of it in macOS 27.x release notes I could find [S]; an Apple Community thread reports Auto appearance misbehaving after the macOS 27 update, which suggests demand rather than a fix [S]. Accept the risk: the build is small.

---

## 2. Private-API risk (decision 1)

### 2.1 What needs private API and what does not

| Feature | Mechanism | Public? |
|---|---|---|
| Light/dark mode | AppleScript to System Events ("set dark mode to ...") | Scriptable public interface. Asks the user once for Automation permission. |
| True Tone | CBTrueToneClient in CoreBrightness | **Private** |
| Night Shift on/off, warmth | CBBlueLightClient in CoreBrightness | **Private** |
| Built-in and Apple display brightness | DisplayServices framework | **Private** |
| Keyboard backlight | BrightnessSystemClient in CoreBrightness | **Private** |
| Wallpaper | NSWorkspace setDesktopImageURL | Public |
| Dev app themes | AppleScript, JSON settings files, defaults | Public |
| Focus link | Shortcuts command line tool | Public |
| Guard signals | CoreAudio, CoreMediaIO, CoreGraphics window list, IOKit power assertions | Public |

### 2.2 Evidence on how the open-source projects call it, and how it has aged

| Project | What it does | Evidence on survival |
|---|---|---|
| **Shifty** (thompsonate, GPL-3.0, 1.3k stars) [F: github API and source] | Partial headers for CBBlueLightClient (setStrength:commit:, setEnabled:, setMode:, setSchedule:, getStrength:, getBlueLightStatus:, setStatusNotificationBlock:, +supportsBlueLightReduction), CBTrueToneClient (supported, available, enabled, setEnabled:), BrightnessSystemClient (reads the "BlueLightSunSchedule" property for sunrise and sunset). Links CoreBrightness through a .tbd stub. | Last code push Sep 2022, last release v1.2 Oct 2021, so no recent runtime proof. Issue "macOS 26 Support" was opened and closed by the same user within a minute with no comment (no signal). Open issue "Your Mac does not support Night Shift" on Ventura 13.6.7 shows the failure mode: supportsBlueLightReduction can return a false negative. GPL means we must not copy its code. |
| **nightlight** (smudge, Rust, MIT, 316 stars) [F] | Same CBBlueLightClient selectors through Objective-C messaging (msg_send), linked from /System/Library/PrivateFrameworks. Reads status, sets enabled, mode, schedule, strength. | Same selectors as Shifty's 2017 header, in a tool released v1.2.0 on Nov 22 2026 and v1.2.1 on Nov 29 2026. Its README says macOS Sierra or newer. CI runs on macos-latest, which proves it builds, not that it runs on 27. Best evidence that the Night Shift selectors outlived a decade of macOS versions; still not proof for 27.3. |
| **toneoff** (timu, MIT, created Oct 9 2026) [F] | True Tone toggle written for the macOS 27 external-display tint problem. Uses dlopen on CoreBrightness, NSClassFromString("CBTrueToneClient"), checks responds(to:) for each selector before calling, creates a fresh client per call, and polls a read-back for up to a second because the daemon applies the change asynchronously. | The closest thing to a fresh data point: a True Tone controller written one month after macOS 27 shipped, same CBTrueToneClient API Shifty used in 2018. Its pattern (probe, responds(to:), fresh client, read-back) is the one to copy. |
| **MacBook-Keyboard-Backlight-Limiter** (dmartoon) [F: source] | dlopen of CoreBrightness, then Swift protocol shims over BrightnessSystemClient and KeyboardBrightnessClient (Objective-C protocol cast of the runtime object). Writes the "KeyboardBacklightBrightness" property with a keyboard ID. | Its comments say KeyboardBrightnessClient setBrightness: and the HID path report success but are silently dropped on current hardware; only the BrightnessSystemClient property write works. So the working path is a moving target; always read back. |
| **MonitorControl** (MIT, 35k stars, last push Oct 14 2026) [F: API, S: wiki] | Apple displays, including built-in, go through the private DisplayServices framework; third-party monitors go through DDC. | Healthy, current, widely used. Good sign for DisplayServices brightness. |
| **Nocturnal** (HarshilShah, MIT, 144 stars, last push Nov 2018) [F: source] | No private API. Dark mode through "tell application System Events ... set dark mode". Also draws a screen-snapshot overlay and fades it out so the switch looks smooth. | A search result dated Jun 2026 says the same AppleScript works from Mojave through Tahoe [S]. This is why dark mode stays on the public path. The snapshot overlay needs Screen Recording permission to capture other apps' windows, so we skip it. |
| **NightOwl** (closed source) [S] | Time-based and sun-based dark mode switch, hotkeys, per-app light/dark. | No source to inspect. Not used as a reference. |

Note: Nocturnal is also the name of two unrelated repos (HarshilShah, MIT, dark mode toggle; joshjon, dimness and Night Shift). The task's "Nocturnal" is taken to be Harshil Shah's.

### 2.3 Honest read
- Night Shift (CBBlueLightClient): same selectors across 2017 to Nov 2026 in maintained code. Low to medium risk.
- True Tone (CBTrueToneClient): same selectors 2018 to Oct 2026. Low to medium risk. macOS 27 also applies True Tone to some external displays [S, mjtsai blog quoting a user]: the setting is global, so our toggle affects them too. Say so in the UI.
- Brightness (DisplayServices): widely used by MonitorControl. Medium risk. Auto-brightness can fight a dim; spike it.
- Keyboard backlight: the working call has changed before. Medium to high risk. Ship it as "experimental" with read-back verification.
- None of this is verified on macOS 27.3. A day-0 spike on a maintainer's MacBook decides go or no-go per feature.

### 2.4 Containment design
1. **PrivateBridge module, one place.** Nothing else imports a private symbol. Loads frameworks with dlopen at runtime, resolves classes with NSClassFromString, calls through selectors only after responds(to:) is true, and never links a private framework at build time. We write our own minimal declarations from observed selectors; we do not copy GPL code or paste class-dump dumps.
2. **XPC helper.** The bridge runs as a bundled XPC service. A wrong signature on a private call can crash the process; the helper crashing must not take down the scheduler. The app restarts the helper and marks the feature "degraded" after repeated crashes.
3. **Capability probe at launch and after each OS update:** for each feature, "available, unavailable, or untested", with the macOS build number. Shown in Settings and printed by the CLI as halflit doctor, for bug reports.
4. **Read-back verification.** After every private set, read the state back (poll up to one second, per toneoff). If it did not stick, log it, retry once, then mark the feature degraded. Never report success without verification.
5. **ABI sanity checks.** Reject out-of-range values from private reads (hour 0 to 23, strength 0 to 1), as nightlight added in Nov 2026. This protects against struct layout drift.
6. **Per-feature kill switch** in Settings, and a remote-free "known bad macOS builds" list shipped inside the app per release (no network lookup).
7. **Everything else keeps working** when a private feature is off. The scheduler core never depends on the bridge.
8. **Restore on quit or uninstall** (user setting): put Night Shift mode and strength, True Tone, brightness and wallpaper back to what they were when the app first took control.
9. **Beta window.** Run the bridge spike against each new macOS beta from June (macOS 28 in 2027) before the release ships.

---

## 3. Distribution (decision 2)

**Recommendation:** Developer ID signed, notarized DMG on GitHub Releases, plus a Homebrew cask. Not the Mac App Store.

Why not the App Store: App Store review forbids non-public APIs (guideline 2.5.1) [H], the sandbox would also block driving other apps' settings and the Terminal and System Events scripting this app relies on [H], and a private-API app that is rejected or pulled helps nobody. Notarization does not reject private-API use; it scans for malware, which is why Shifty, MonitorControl and Moji can be notarized [H].

Precedent in the studio [F: Moji repo]: Moji v1.1.0 shipped as a Developer ID signed and notarized DMG on GitHub Releases, built by a local script (scripts/create-dmg.sh) that reads the team ID and signing name from environment variables, no CI. Bundle ID com.holyschmittstudios.Moji, deployment target 26.2, hardened runtime on, sandbox on. Its README still says "Homebrew (coming soon)". Halflit matches this except the sandbox is off (needs to script other apps and edit their settings files).

**Homebrew** [F: docs.brew.sh Acceptable Casks]: casks must pass Gatekeeper checks, so notarization is required. The current doc has a notability section; I did not extract the exact star and fork thresholds (older versions required roughly 75 stars or 30 forks or 30 watchers for self-submitted apps [H]). Plan: ship a cask in our own tap (holy-schmitt-dev/homebrew-tap, shared with Moji's long-promised cask) on day one, and submit to homebrew-cask only once notability is met. Cask installs the CLI with a binary stanza pointing inside the app bundle.

**Updates:** no Sparkle in v1. Sparkle fetches an appcast over the network, which breaks the "no network, ever" promise. Updates come from brew upgrade or a new DMG. Menu item "Releases page" opens the browser (the browser, not the app, does the network). Revisit only if People want an opt-in updater, which would then need a privacy policy line.

**Signing needs from the studio:** the existing Developer ID Application certificate and a notarization credential on the machine that cuts releases (as Moji does). I did not check that these are current. No new spend is assumed.

**Release flow (manual, like Moji):** build, sign, notarize, staple, create DMG, upload to a GitHub release with a SHA-256, update the tap cask. A scripted release (scripts/release.sh) reads credentials from the environment only. GitHub Actions for the public repo would be free, but v1 plans none; tests run locally with swift test.

---

## 4. App shape and platform (decision 3 and 4)

### 4.1 Menu bar versus window
- **Primary surface: menu bar.** The app is a utility you set once and forget. LSUIElement = true (accessory, no Dock icon), the same as Moji.
- **Popover (MenuBarExtra, window style):** current scene, a sentence like "Dark in 38 minutes (sunset minus 20)", the pause toggle, quick scene buttons, and Open Schedule.
- **Schedule window (on demand):** the day strip editor, scenes, devices and themes, automation, general, privacy. Opened from the popover. While open the app switches to regular activation policy so it shows a Dock icon and normal window behavior, then returns to accessory when closed.
- Why not window-only: a scheduler that lives in a Dock window gets closed and forgotten. Why not menu-bar-only: the schedule editor and the sky strip are the showcase and need room.

### 4.2 Minimum macOS
- **Recommend macOS 26.0 (Tahoe) and Apple Silicon only**, as Moji does (Moji targets 26.2). Reasons: the glass APIs (glassEffect and friends) start at 26 ; macOS 27 Golden Gate (Sep 14 2026, now 27.3) is Apple Silicon only, and Tahoe is the last release for the four supported Intel Macs [S], so Apple Silicon only costs almost nothing in audience; one deployment target means one UI path and a smaller private-API test matrix.
- Supporting macOS 14 or 15 would mean a material fallback for every glass surface and two more OS versions of private-API testing, for an audience who by definition is on an older Mac and probably less interested in a showcase. Decision: macOS 26 or later, Apple Silicon only.
- SMAppService, MenuBarExtra and App Intents are all available well below 26, so they do not constrain it.

### 4.3 Stack
- Swift 6 (strict concurrency where it is cheap, Swift 5 mode per target where a framework forces it), SwiftUI for all UI, AppKit for NSStatusItem edge cases, activation policy and the open panel.
- **Structure:** a Swift package with these targets, plus a thin Xcode app project holding only the app target, assets, entitlements and Info.plist. Reason: a bot-edited pbxproj conflicts constantly, a package does not, and swift test runs anywhere.
  - SchedulerCore: pure Swift. Solar math, rules, time zones, the desired-state function. No AppKit. Heavily unit tested.
  - PlatformKit: appearance, wallpaper, dev themes, guard signals, Shortcuts runner.
  - PrivateBridge and the XPC helper target.
  - HalflitApp: UI, intents, URL handler.
  - halflit (CLI target).
- Persistence: one versioned JSON file in ~/Library/Application Support/Halflit/ (config), another for runtime state (the "taken over" snapshot, pause state). Human-readable and diff-friendly so users can sync it themselves.
- Logging: os.Logger only. A Settings button exports a plain-text diagnostics file the user can attach to an issue; nothing is sent.

### 4.4 Login item
- ServiceManagement SMAppService.mainApp.register() (same as Moji's launch at login [F]). Handle .requiresApproval by showing "Allow in System Settings > General > Login Items" and calling SMAppService.openSystemSettingsLoginItems(). Off by default until first-run onboarding step offers it. Unregister cleanly on uninstall.
- Homebrew services are not used for the GUI app (toneoff documents the double-start problem when both are enabled [F]).

---

## 5. Scheduling engine and solar calculation (decision 6)

### 5.1 Model
- **Scene:** a bundle of optional settings. A property left unset means "do not touch". Properties: appearance (light, dark), trueTone (on, off), nightShift (off, on with warmth 0 to 1), wallpaper (file or pair per display), devThemes (per app theme names), displayBrightness (percent), keyboardBacklight (percent), focusShortcut (name of a Shortcut to run), rampSeconds for brightness and warmth.
- **Rule:** trigger plus days plus scene delta.
  - Trigger: fixed local time, or solar event (sunrise, sunset, civil dawn, civil dusk) with an offset in minutes, positive or negative.
  - Days: any set of weekdays, with "Weekdays" and "Weekends" shortcuts. The UI offers one "Same every day" schedule or separate weekday and weekend schedules.
- **Desired-state function (the key decision):** the state at any instant is computed, not remembered. For each property independently, find the most recent rule at or before now (looking back up to 48 hours) that sets that property, and that is the desired value. Because it is a pure function of (config, location, now), launching, waking from sleep, changing time zone, or editing a rule all converge on the right state with no special catch-up code, and each property can have its own rhythm (for example dim at 9:30 PM, dark mode at sunset minus 20, Night Shift at sunset plus 30).
- **Engine:** compute the next instant any property's desired value changes, arm one wall-clock timer, apply the diff, repeat. Recompute on wake, NSSystemClockDidChange, NSSystemTimeZoneDidChange, location change, config change, day rollover and guard changes.
- **Apply = diff.** Only call a platform adapter when desired differs from current, so there are no pointless flickers or Terminal AppleScript hits.
- **Edge cases handled in SchedulerCore tests:** DST gap and overlap (Chicago Mar 14 2027), polar day and night (no sunrise or sunset: use the rule's fallback fixed time, else skip and show a notice), offsets that cross midnight or reorder events, two rules at the same instant (later in list wins, UI warns), sunset before sunrise on odd data, travel across time zones, and a laptop that sleeps through a switch.

### 5.2 Fighting macOS's own automation
- If System Settings > Appearance is on Auto, macOS flips at sunrise and sunset and will fight us. Detect AppleInterfaceStyleSwitchesAutomatically in the global defaults and, on first run and when found, offer a one-click "turn off macOS Auto" with the explanation. Whether writing that default takes effect live is a spike item [U].
- Night Shift: our app owns the schedule. When Halflit starts managing it, set mode to 0 (no macOS schedule), remember the previous mode, schedule and strength, then drive enabled and strength ourselves. Restore on quit if the user chooses. Observe the status notification block to notice external changes.
- **Manual override:** if the user changes appearance by hand (detected through the appearance notification and a mismatch with what we last applied), treat it as "hold until next switch" for that property, same as the pause button. Setting to turn this off.

### 5.3 Solar math (offline)
- Own implementation of the NOAA Solar Calculator equations (Meeus-based), about 120 lines, with 0.833 degrees of refraction and solar radius for sunrise and sunset, and minus 6 degrees for civil twilight. Typical error is about a minute below roughly 72 degrees latitude [H]. No dependency, no network.
- Tests: a fixture table of published times (NOAA or timeanddate, noted in the test file) for about 12 places (Chicago, Reykjavik, Tromso for polar, Singapore, Sydney, Auckland, Honolulu, Kathmandu for a 45-minute zone offset) on four dates each (both solstices, both equinoxes), tolerance 2 minutes. Property tests for monotonic ordering and 24-hour consistency.
- Apple's own sunset in Auto can differ by a minute or two from ours. Fine; offsets are about intent, and the strip shows our computed time.
- Optional cross-check: Shifty reads macOS's own cached "BlueLightSunSchedule" through BrightnessSystemClient [F]. Not used for scheduling; could be a diagnostics line in doctor.

### 5.4 Location and no-permission handling
Fallback ladder, each step explained in the UI, never a silent guess:
1. **CoreLocation, when granted.** One-shot requestLocation with reduced accuracy (kilometers is plenty), cached. Re-request on time zone change, on a weekly timer, and on user "Update". Info.plist key NSLocationWhenInUseUsageDescription ("Used on this Mac only to calculate sunrise and sunset. Your location is never sent anywhere.").
2. **Manual city.** Type-ahead search over a bundled offline list: GeoNames cities15000 (about 25k places, trimmed to name, country, region, latitude, longitude, time zone, population, around 1.5 MB). GeoNames data is CC BY 4.0, so the About window credits it [H: license recalled, verify at build]. No MapKit or CLGeocoder (both use the network).
3. **Manual latitude and longitude** entry, with the time zone picker.
4. **Time zone based rough default**, labeled "approximate, set your city for accurate solar times" and shown with a banner on every solar rule. Fixed-time rules never need location.
- If location access is denied or Location Services is off, steps 2 to 4 are offered immediately, with a button that opens the Location Services pane.
- Accessory apps sometimes fail to show the permission prompt unless the app temporarily activates [H]; handled by asking from the Schedule window during onboarding. Spike S5.
- The stored location is rounded to two decimals (about 1 km) and lives only in the local config.

---

## 6. How each feature works (decision 5)

### 6.1 Appearance, True Tone, Night Shift
- **Dark mode:** NSAppleScript running tell application "System Events" to tell appearance preferences to set dark mode to true or false. Permission: Automation, System Events (a one-time prompt; needs NSAppleEventsUsageDescription and the com.apple.security.automation.apple-events entitlement under hardened runtime). Works from Mojave through Tahoe per a Jun 2026 source [S]. Not verified on 27.3 by me [U].
- **True Tone:** CBTrueToneClient supported, available, enabled, setEnabled: through PrivateBridge; fresh client per call; read-back poll. Not present on Macs without a True Tone display (Mac mini, many externals): UI hides the control when supported returns false.
- **Night Shift:** CBBlueLightClient as in 2.2. Warmth slider maps to setStrength:commit: 0.0 to 1.0, shown as percent. Rules can set "Night Shift on at warmth X" and "off". Permissions: none beyond the app being unsandboxed.
- No Accessibility, Screen Recording or Full Disk Access needed for these three.

### 6.2 Wallpaper pair
- NSWorkspace setDesktopImageURL(_:for:options:) per NSScreen, public API, no permission. The user picks a light and a dark image per display (displays identified by a persistent display UUID, so unplugging does not scramble pairs). The pair follows a scene's appearance, or a rule can set wallpaper independently.
- Limits [U]: the call applies to the screen's current Space only; wallpapers are per Space in recent macOS, and macOS dynamic and Aerial wallpapers are not settable through this API. v1 handles the current Space and documents the rest. An alternative for later: generate a native dynamic HEIC with appearance metadata so macOS swaps the pair itself with its own crossfade.
- Missing file handling: if an image is moved or deleted, keep the current wallpaper and flag it in the UI.

### 6.3 Dev app themes (Terminal, iTerm2, VS Code and Cursor, Xcode)
Each adapter is separate, off by default, individually switchable, and does nothing if the app is not installed or running as noted.
- **Terminal.app:** AppleScript: set default settings and each window's current settings to a named settings set. Only if Terminal is already running (check NSRunningApplication first, because telling an app to do something launches it). Permission: Automation for Terminal.
- **iTerm2:** iTerm2 supports separate colors for light and dark mode inside a profile (iTerm2 docs, Dec 2026 snapshot [F/S]). Preferred route: the user turns that on once and macOS appearance changes do the rest, so our app only needs to change system appearance. Optional route for users who keep separate profiles: send iTerm2's SetProfile escape sequence to each session's tty (session ttys listed through AppleScript) [U]. v1 ships the guide plus the escape-sequence route if the spike works.
- **VS Code and Cursor:** the cleanest mechanism is to write three keys once into the user's settings.json: window.autoDetectColorScheme = true, workbench.preferredLightColorTheme, workbench.preferredDarkColorTheme [H, documented VS Code settings]. After that the editor follows macOS with no per-switch write. Our write must be a minimal JSONC-aware edit that preserves comments and formatting, atomic, with a one-time backup, and refusing to touch a file it cannot parse. Paths: ~/Library/Application Support/Code/User/settings.json and Cursor/User/settings.json; a user-editable list adds others (Insiders, VSCodium). Alternative direct mode writes workbench.colorTheme at each switch. Permission: none.
- **Xcode:** Xcode keeps separate light and dark theme preferences and can follow system appearance (open radar discussions exist about it) [S]. The likely keys are XCFontAndColorCurrentTheme and XCFontAndColorCurrentDarkTheme in com.apple.dt.Xcode [U, from memory, not confirmed]. v1 ships a "check and set" adapter only if the spike confirms the keys and that running Xcode picks the change up without a relaunch; otherwise the UI explains how to turn on Xcode's own "follow system" behavior.

### 6.4 Display brightness and keyboard backlight dimming
- **Display:** DisplayServicesGetBrightness and DisplayServicesSetBrightness through dlopen and dlsym of the DisplayServices framework, the route MonitorControl uses for built-in and Apple displays [S: DeepWiki-style summary]. Per-display (by display ID) target as a percent. Third-party external monitors need DDC, which is out of scope for v1 (users can pair with MonitorControl).
- **Dim behavior:** a scene property "brightness: X percent, ramp N minutes". The ramp is small steps (at least 1 percent per step) with the desired-state function, so waking mid-ramp lands on the right level. The morning scene restores a configured level, or the level saved when the app took control. **Safety floor:** never below 10 percent unless the user explicitly unlocks lower; never leave the screen black after a crash (the restore-on-quit and the helper's watchdog both reset to the saved level).
- Interaction with macOS auto-brightness is a spike item [U].
- **Keyboard backlight:** BrightnessSystemClient setProperty withKey "KeyboardBacklightBrightness" with the built-in keyboard ID (copyKeyboardBacklightIDs on KeyboardBrightnessClient), per the dmartoon project [F]. Built-in keyboards only. Always read back; the other documented paths are silently dropped [F]. Labeled experimental.

### 6.5 Focus link through Shortcuts
- There is no public API for an app to turn a Focus on or off. The sanctioned route is a Shortcut containing the "Set Focus" action.
- Mechanism: a rule's scene names a Shortcut. We run /usr/bin/shortcuts run "Name" as a child process (no URL flash of the Shortcuts app). Permission: none from us; Shortcuts asks the user the first time the Shortcut runs. Settings has a "Test" button and a short guide to build the 30-second Shortcut.
- Optional later: read Focus state with INFocusStatusCenter (needs an authorization prompt) to let "any Focus is on" count as a guard signal. Not in v1.

### 6.6 Don't-interrupt guard
Hold applying switches while any enabled signal is true. When the signal clears, apply the desired state at that moment (so a held evening switch lands as soon as the call ends; if the next rule has already fired, only the latest wins). Each signal is a toggle, all permissionless unless stated.

| Signal | Mechanism | Notes |
|---|---|---|
| Fullscreen app | CGWindowListCopyWindowInfo: an on-screen, layer-0 window whose bounds equal a display's bounds and whose owner is not Finder, Dock or Window Server; cross-checked with NSApplication currentSystemPresentationOptions. Owner names and bounds are available without Screen Recording (window titles are not). | Heuristic. Games that capture a display also show up as CGDisplayIsCaptured. Spike S2 compares both methods. |
| Camera in use | CoreMediaIO kCMIODevicePropertyDeviceIsRunningSomewhere on camera devices | Reads a flag only, no frame access, no Camera permission [H]. |
| Microphone in use | CoreAudio kAudioDevicePropertyDeviceIsRunningSomewhere on input devices | False positives (dictation, voice memo). Therefore "call" means camera on, or mic on while a known conferencing app is running (Zoom, Teams, FaceTime, Meet in a browser cannot be seen, so the user can add apps). |
| Screen sharing | Best effort: known sharing helper processes (Apple screensharingd, Zoom's CptHost, user-added apps) plus display power assertions (IOPMCopyAssertionsByProcess shows apps holding PreventUserIdleDisplaySleep during presentations and meetings). | Be honest in the UI: there is no public "is my screen being shared" API. The user-editable app list is the escape hatch. |
| Focus is on (later) | INFocusStatusCenter | Needs an authorization prompt; v1.1. |

- A held switch shows "Held: video call" in the popover, and a menu bar glyph badge. No system notifications in v1, so no Notifications permission.
- Maximum hold: configurable (or no limit), default 2 hours, then the switch applies anyway. Signals are checked again every 60 s while a switch is held. An "apply anyway" button.
- **Pause until next switch:** one tap in the popover, from the menu, the CLI, a URL and an App Intent. Stores the next fire instant; the scheduler applies nothing until then. Per property or all. Auto-clears. Also reachable as "pause for N minutes" and "resume".

### 6.7 Automation hooks (Shortcuts App Intents, URL scheme, CLI)
- **App Intents (Shortcuts):** Set Appearance (light, dark), Apply Scene, Pause Schedule (until next switch or N minutes), Resume Schedule, Set Night Shift (on or off, warmth), Set True Tone, Get Current State (appearance, scene, next switch time, paused, held reason), Get Next Switch (date). AppShortcutsProvider with phrases. Scenes exposed as an AppEntity with an EntityQuery. Runs in the app process; the system launches the app if needed.
- **URL scheme** (halflit://): set?appearance=dark&nightshift=0.4&truetone=off, scene/night, pause?until=next, resume, status with x-callback-url style x-success. **Security:** any webpage can try to open a custom URL. So URL actions are limited to the low-harm set (appearance, scene apply, pause, resume, Night Shift, True Tone), brightness and wallpaper over URL are off unless enabled in Settings > Automation, with rate limiting and an "Allow external control" master toggle.
- **CLI** (halflit, bundled in the app, symlinked by the cask's binary stanza): status [--json], next, set dark|light, scene apply NAME, pause [--until-next | --minutes N], resume, nightshift 0.4, truetone on|off, brightness 40, watch (JSON lines on each change), doctor (capability report with macOS build). Transport: a Unix domain socket in the app's support folder, mode 0600, peer-uid check with getpeereid; no TCP, nothing listens on the network. Exit codes documented; --json everywhere for scripts.
- **Home Assistant and friends (no network feature in the app):**
  1. Control: Home Assistant runs halflit over SSH (command_line or shell_command integration), or a Mac-side Shortcut is triggered from the HA companion app.
  2. Read: the same SSH route returns halflit status --json for a command_line sensor.
  3. Push out (v1.1): hook scripts in ~/Library/Application Support/Halflit/hooks/ (on-switch, on-pause) run with environment variables (appearance, scene, next switch); a user script can curl a Home Assistant webhook. The app stays network-free; the user's script is the user's responsibility. I have not verified the HA side [H].

---

## 7. Privacy and terms

**Position:** local only. No network code, no accounts, no analytics, no crash reporter, no third-party SDKs, no ads.

**Data inventory**
| Data | Where | Leaves the Mac? |
|---|---|---|
| Schedule, scenes, settings | Local JSON in Application Support | No |
| Approximate location (two decimals) or chosen city | Local JSON | No |
| Snapshot of previous system state (Night Shift, True Tone, brightness, wallpaper) for restore | Local JSON | No |
| Logs | os_log on the Mac; optional diagnostics text file the user exports and chooses to share | Only if the user attaches it to an issue |

**Technical enforcement:** a repo test that fails if URLSession, NWConnection, CFNetwork or socket client code appears outside the local-socket file; a code review rule (and CONTRIBUTING line) that new dependencies need a privacy note; an explicit list of every macOS permission the app can ask for, each with a one-line reason in the README: Location (solar times), Automation for System Events (dark mode), Automation for Terminal (theme), and nothing else. Camera and microphone are never accessed; the guard reads whether a device is running, not data (spike S2 confirms no TCC prompt) [U].

**Studio checks that apply** (each new feature or third-party service gets this)
1. **Privacy policy:** PRIVACY.md in the repo, mirrored on a public page if the studio has one, saying exactly the above. Because nothing is collected, it is short, but it must exist before release and must be updated before any future feature touches the network (updater, webhooks). Per the Nov 25 rule: any such feature triggers a policy review first.
2. **Terms:** the MIT license plus a plain-language disclaimer in the README and About window: provided as is; uses undocumented Apple interfaces that can stop working after a macOS update; no warranty; not affiliated with or endorsed by Apple. Apple's marks (Night Shift, True Tone, Liquid Glass, macOS, Shortcuts, Focus) are used only to describe compatibility and are never in the product name or icon.
3. **No health claims.** Do not claim that warm colors or dark mode improve sleep or eyes. Describe what the app does, not what it does for you.
4. **Third-party notices:** GeoNames CC BY 4.0 attribution in About; any Swift packages (prefer none) listed with their licenses in a THIRD_PARTY file.
5. **Accessibility** (legal and quality check): full VoiceOver labels, keyboard operation, Reduce Transparency, Increase Contrast and Reduce Motion honored, no color-only state, text contrast verified on glass at every position of the macOS 27 transparency slider.
6. **Public contact:** help@holyschmittstudios.dev only (README, SECURITY.md, PRIVACY.md, cask metadata, About window). No personal address ever appears. Repo hygiene: git commits and release metadata must use a GitHub noreply or studio address, not a personal address; check author config in the repo setup (it is easy to leak through commit metadata). No secrets in the repo; signing and notarization credentials come from the environment on the release machine.
7. **Support promise:** best effort, stated, because private APIs will break and the repo is public.

---

## 8. License (decision 7)

**Recommend MIT.** It matches Moji [F: LICENSE is MIT, "Holy Schmitt Dev"], is the simplest for contributors and for people who copy a snippet, and keeps the studio consistent. Apache-2.0 would add an explicit patent grant and a NOTICE file, which matters more for company-backed projects with patentable ideas; a small Mac utility has little of either, and the extra text is friction for a showcase. Copyright line to match Moji's style (Holy Schmitt Dev or Holy Schmitt Studios LLC: Q11).

**Clean-room rule:** Shifty is GPL-3.0, so no code is copied from it; we write our own declarations from the selector names, which are factual interfaces. nightlight, toneoff, MonitorControl, Nocturnal and the dmartoon project are MIT, but we still write our own code and credit them as references in the README.

**Repo location:** GitHub holy-schmitt-dev/<name> (public), alongside Moji, matching Moji's layout: LICENSE, README with screenshots (light and dark), .github, scripts/, a context.md describing architecture as Moji has [F]. Plus SECURITY.md, PRIVACY.md, CONTRIBUTING.md and issue templates.

---

## 9. Design direction (decision 8)

Visual reference: see docs/DESIGN.md (the studio's Liquid Glass direction).

**Principles for Halflit**
1. **Liquid Glass through system APIs only** (glassEffect, GlassEffectContainer, system materials), not hand-rolled blur. macOS 27 added a system-wide Liquid Glass slider (clear to opaque) [F: 9to5Mac, Sep 22 2026]; using system materials means the app obeys it for free. Never hard-code opacity. Test at both ends of the slider and with Reduce Transparency and Increase Contrast.
2. **Pass-through color:** the color comes from what is behind the glass. The hero is the **Day Strip**, a 24-hour sky gradient drawn from the actual solar position at the chosen location (deep blue before dawn, warm band at the golden hour, pale day, dusk violet), with glass chips for each rule sitting on it so the strip's colors flow through them. The popover, buttons and sliders are glass over the same sky color, so the app visibly changes mood with the time of day, which is also the product.
3. **Show the schedule, do not make people read it:** drag a chip along the strip; its label reads "Sunset minus 20 min, 4:17 PM". Scrub the strip to preview the scene (in-app preview only, not applied to the system).
4. **Studio UI principles**: pulse to confirm an applied switch; expand the same element instead of swapping; crossfade icon changes with blur (sun to moon morph in the menu bar); rubber band at drag edges; stage the focus (one loud thing: the next switch); frequency of use means the menu popover barely animates; respond in under 400 ms; interruptible animations; honor Reduce Motion; tabular numbers for times; continuous corners. Command-menu style shortcuts hints in menus.
5. **Menu bar glyph:** SF Symbols sun.horizon and moon variants that morph; subtle badge for paused or held.
6. **Icon:** one glass-style app icon with a light and a dark variant, and the new tinted and clear icon modes tested.
7. **Screenshots in the README** in both modes, as Moji does.

---

## 11. Milestones for a later build (light)

Milestones are built as small, separately reviewed changes. Hardware checks (spikes) need a real MacBook on current macOS.

| M | Content | Tier | Notes |
|---|---|---|---|
| M0 | **Spikes on a maintainer's MacBook** (S1 to S8 below), written to docs/spikes.md | heavy | The go or no-go per private feature. Needs a real MacBook, a few minutes. |
| M1 | SchedulerCore: solar, rules, desired-state function, DST and polar tests, fixtures | heavy | Pure Swift; runs on any Mac. |
| M2 | App shell: menu bar, popover, login item, config persistence, location ladder, appearance adapter | standard | First visible build. |
| M3 | PrivateBridge, XPC helper, True Tone and Night Shift with probes, read-back, doctor | heavy | Depends on M0. |
| M4 | Guard, pause, manual override, macOS Auto detection | standard | |
| M5 | Wallpaper, brightness and keyboard dimming, scenes UI | standard | |
| M6 | Dev themes adapters | standard | Each adapter its own small job. |
| M7 | App Intents, URL scheme, CLI, Focus link via Shortcuts, hooks | standard | |
| M8 | Day Strip design pass, icon, accessibility audit, README screenshots, PRIVACY and SECURITY and THIRD_PARTY | standard | |
| M9 | Release: sign, notarize, DMG, GitHub release, cask in tap | standard, maintainer sign-off | Credentials on the release machine only; publishing a release is a maintainer decision. |

**Spikes (M0)**
- S1: nightlight status and on/off, a True Tone probe script, DisplayServices brightness read and set, keyboard backlight read and set, all on macOS 27.3 on the MacBook.
- S2: guard signals: fullscreen via window list versus presentation options; camera and mic running flags, confirming no permission prompt; screen-share and assertion behavior in a Zoom or Meet test.
- S3: wallpaper API across Spaces and two displays.
- S4: macOS Auto conflict: whether writing AppleInterfaceStyleSwitchesAutomatically takes effect live, and whether System Settings reflects it.
- S5: CoreLocation prompt from an accessory app, and denied or Location Services off behavior.
- S6: Terminal, iTerm2, VS Code, Cursor and Xcode adapters on real installs.
- S7: auto-brightness fighting a dim.
- S8: Notarized build running the XPC helper under hardened runtime, with the entitlements list.

---

## 12. Test plan (short)
- SchedulerCore: fixtures, property tests, DST, polar, many time zones; runs under swift test on any Mac.
- Adapters behind protocols with fakes so the engine is tested without touching the system.
- A manual hardware checklist per release on the latest macOS and the previous major, one built-in-display MacBook and one external display.
- A "network-free" test (section 7) and a notarization smoke test at release.

---

## 13. Risks

| # | Risk | Likelihood and impact | Mitigation |
|---|---|---|---|
| R1 | A macOS update changes or removes CoreBrightness selectors | Medium over a year, high for True Tone and Night Shift features only | Section 2.4; scheduler, dark mode, wallpaper still work; doctor output; fast patch release; beta testing from June |
| R2 | A wrong private-call signature crashes the app | Low, high | XPC helper isolation, responds(to:) checks, read-back |
| R3 | macOS Auto appearance or Night Shift schedule fights ours | High if unhandled | Detect and offer to turn off; switch Night Shift to mode 0; manual override handling |
| R4 | Guard false positives or negatives (screen share, mic) | Medium | Honest labels, per-signal toggles, user app list, apply-anyway |
| R5 | Wallpaper API does not cover all Spaces or Aerial wallpapers | Medium, low | Document; dynamic HEIC route later |
| R6 | Accessory app cannot show the Location prompt | Medium, low | Ask from the window; manual city ladder |
| R7 | Brightness dimming leaves screen too dark or stuck low | Low, high annoyance | 10 percent floor, restore on quit, watchdog reset |
| R8 | Name conflict or trademark demand | Low with Halflit, higher with Gloaming | Checks in section 10; official USPTO search before launch |
| R9 | Glass legibility at the clear end of the macOS 27 slider, or with Reduce Transparency | Medium | System materials, contrast tests at both extremes |
| R10 | Support load on a public repo (every macOS update brings issues) | Medium | State best-effort in README, issue templates with doctor output, SECURITY.md |
| R11 | Notarization or signing credential not ready when releasing | Unknown | Check early; the build does not depend on it until M9 |
| R12 | A public webpage opens halflit:// URLs | Medium, low | URL scope limits, external control toggle, rate limit |
| R13 | Apple ships native flexible scheduling | Low to medium | Small build; the design and combination remain |
| R14 | Scope creep from "and more display settings" | Medium | v1 scope is exactly the v1 list; extras go to a v1.1 list |
| R15 | Health-claim or trademark misuse in copy | Low | Section 7 copy rules |

---

