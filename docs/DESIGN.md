# Halflit design direction: "the edge is the control"

The day is one flat field: yellow when light, ink when dark. You drag the edge between them to set when the Mac switches. Flat color, hard edges, one huge countdown. No glass, no sidebar, no system switches, no grouped panes.

This replaces the earlier Liquid Glass direction. The approved design sources are in `docs/design/`: `HANDOFF.md` is the brief, and each `.dc.html` file is the exact source for one screen. `docs/SPEC.md` still governs behavior.

The popover and every section of the window follow this file. The older `Theme` tokens are left over from the earlier direction; the edge design draws with the tokens in `EdgeTheme.swift`.

## Principles
1. **The edge is the control.** The day field shows the day from midnight to midnight. The sun fill runs from the Light rule to the Dark rule, and dragging either edge moves that rule, snapping to 5 minutes. Left and right arrow keys move a focused edge 5 minutes. Moving a solar rule changes its offset and keeps its anchor.
2. **One huge countdown.** The popover's focus is the time until the next switch, in Space Grotesk SemiBold at 76 pt, with a quiet kicker above it and one line of detail below.
3. **Flat color and hard edges.** Surfaces are flat token colors. No materials, blur, translucency or glass. Because nothing is translucent, Reduce Transparency has nothing to change.
4. **Custom controls, not system ones.** Phase buttons, disc toggles, bar sliders and word pickers replace segmented controls, switches and menus where the design draws them.
5. **Follows the Mac's appearance.** The popover and windows use the light or dark tokens for the current appearance. There is no in-app theme toggle.

## Tokens
| Token | Light | Dark |
|---|---|---|
| Background | `#F5F6FA` | `#0D1019` |
| Text | `#11141B` | `#F1F3FA` |
| Secondary text | `#4C5364` | `#A3ABC0` |
| Divider | `#D5D9E4` | `#2A3042` |

- Sun `#FFC83A`. Night `#151A30` (`#1C2342` for the day field on a dark window, and for the popover's extra states). Sun curve `#7E89B8` over night, `#11141B` over sun.
- Day field labels `#E9ECF8`. Handles white with a 3 pt `#11141B` outline. The now dot is white with a 3 pt `#11141B` ring. Focus rings `#4C7DFF`, 3 pt.
- Type: Space Grotesk SemiBold for the countdown, titles, rule names and large times, with tight tracking (about -0.05 em at display sizes; -0.055 em on the popover countdown). Geist for everything else: 400 body, 500 kickers and labels, 600 buttons. Tabular numbers for every time.
- Sizes: popover countdown 76, window countdown 88, window titles 64, section titles 24, rule names 20, window body 15, popover body 14.
- Both fonts are bundled in the app and registered for the app's process at launch; nothing is fetched. Their licenses are in `LICENSES/` and listed in `THIRD_PARTY.md`.
- Radii: popover 26, editor card 24, wallpaper 20, buttons fully round. Hit targets at least 44 pt.
- Motion: color changes take 0.5 s on cubic-bezier(0.22, 0.8, 0.2, 1). With Reduce Motion on, changes happen at once.

## Custom controls
- **Day field:** x is the time of day, 0 to 24 h. The sun fill runs from the Light rule to the Dark rule, with the solar elevation curve over it, drawn from the `SchedulerCore` solar math, and a white dot at now.
- **Edge handle:** a 10 by 36 pt white bar with a 3 pt ink outline, in a 44 pt wide hit area. Drag to move a rule, snapping to 5 minutes; arrow keys move it 5 minutes.
- **Phase buttons:** Light is a full sun disc, Schedule a half-lit disc, Dark a night disc. The selected one gets an outer ring and a heavier label.
- **Disc toggle:** a filled sun disc is on, an outline is off. Exposed to accessibility as a toggle.
- **Bar slider:** 20 rising bars in 5% steps, adjustable by keyboard and VoiceOver. A drag is saved once, on release. "Not set" lights no bars and leaves the Mac's own value alone.
- **Word picker:** plain words; the selected one is heavier with a 3 pt underline.

## Popover
360 pt wide, radius 26, laid out as in `docs/design/Main.dc.html`: kicker, countdown and detail; the day field; the Light / Schedule / Dark phase buttons; a footer split in two, "Pause till next switch" (or "Resume") and "Open schedule". The footer buttons and Quit have a leading SF Symbol in the label weight, hidden from VoiceOver: `pause.circle`, `play.circle` for Resume, `calendar` and `power`. "Pause until next switch" does not fit beside its icon in half of the 360 pt width, so the shorter "Pause till next switch" is used. The Light / Schedule / Dark buttons already have their discs above the labels, so they get no extra symbols.

Three extra states, as in `docs/design/States.dc.html`:
- **First run:** "Welcome to Halflit", "Split your day", the day field in night with two dashed sun lines where the edges will be, and "Light at sunrise, dark at sunset" plus "Make my own".
- **Held:** "Held: call", "Still light", the day field with a striped band from the due edge to now, "Go dark anyway" (or "Go light anyway") and "Pause till next switch".
- **After dark:** the main layout in the dark appearance, with "Light in" and the time until light.

Behaviors the design does not draw stay reachable and use the same controls: the other pause lengths, quick scenes other than Light and Dark, notices, action outcomes, errors, location permission states, and Quit.

## Schedule window navigation
The Schedule window uses the standard macOS preference toolbar (`NSToolbar` with `.preference` style, icon and label). Four selectable tabs sit centered under the window title, an SF Symbol with its name under it: Schedule (`calendar`), Looks (`circle.lefthalf.filled`), Hold (`hand.raised`) and Settings (`gearshape`). The selected tab gets the standard toolbar highlight, and the window title shows the section name. The title bar is no longer hidden, so the tabs never share space with the window buttons. The tabs are borderless: each item sets `isBordered = false`, so it is a plain icon over its label, and only the selected tab is highlighted. Offscreen renders (`cacheDisplay`) draw the macOS glass platters as boxes around each tab, but a real screen capture shows them borderless. Cmd-1 to Cmd-4 switch sections, and each tab is labeled for VoiceOver by its section name. The window keeps its 720 pt minimum width; the toolbar fits there and the section layouts stack as before.

Type notes: the bundled fonts fall back to the system font at the same point size when a face is not registered, so negative display tracking stays proportional. Offscreen test renders must register the fonts from `Sources/HalflitApp/Resources/Fonts`; otherwise the fallback used the text style size and big headings ran together. The Settings city field is a normal rounded search field at body size. The rule editor card follows the window appearance.

## Looks, Hold and Settings
Laid out as in `docs/design/Looks.dc.html`, `Hold.dc.html` and `Settings.dc.html`. Columns stack in a narrow window.

- **Looks:** a sun half and a night half, the same whatever the Mac shows now, so on the sun half focus rings are ink. They edit the quick scenes named Light and Dark. A rule that switches to a look follows its edits. A small cross takes a setting out of a look. Only display features this Mac has, and apps it has, get a control. The mountains are a placeholder until a wallpaper is chosen. Theme names are typed, because Halflit does not read the other apps' lists.
- **Hold:** the striped example is one image to VoiceOver. A maximum hold that was edited by hand is added to the choices.
- **Settings:** the last location chosen wins, so picking a city or typing coordinates stops using the Mac's location. A display feature this Mac does not have shows why and has no switch.

## Menu bar glyphs
As in `docs/design/Marks.dc.html`: an outlined circle with the right half filled for light, the left half filled for dark, two pause bars for paused, and a small dot for held. Drawn as a template image so the menu bar tints it. The app icon is a later step.

## Icons
- **App icon:** the light app icon from `docs/design/Marks.dc.html`: a yellow (`#FFC83A`) rounded square with a navy (`#151A30`) circle whose right half is white. The source SVGs are `Packaging/AppIcon/icon-light.svg` (shipped) and `icon-dark.svg` (the dark variant), each placed on the macOS icon grid (an 824 pt square centered on 1024 pt). `Packaging/AppIcon/Halflit.icns` is built from the light SVG rendered at 1024 px with a transparent background (Chrome headless with a transparent default background; Quick Look flattens transparency to white) and scaled down to all ten sizes (tests check every size holds the whole artwork and that the corners and padding are fully transparent), copied to `Contents/Resources/Halflit.icns`, and named by `CFBundleIconFile`. On Macs with Xcode command line tools, `scripts/package-app.sh` also compiles `Packaging/AppIcon/Halflit.icon` (Icon Composer: a yellow background in light, navy in dark, with the matching circle mark) with `actool` into `Contents/Resources/Assets.car`, which has light, dark and tinted appearances, and sets `CFBundleIconName` to `Halflit`; the `.icns` stays as the fallback.
- **Dock:** Halflit stays an accessory app with no Dock icon. While the Schedule window is open it becomes a regular app, so the Dock icon shows, and it goes back to accessory when the window closes (`DockPresence`).
- **Action buttons:** action buttons in the popover and the four window tabs have a leading SF Symbol in the label's semibold weight, hidden from VoiceOver so only the words are read (`ActionLabel`). Inline text links such as "Open Appearance Settings" stay plain.

## Accessibility
- Text meets WCAG AA (4.5:1) in both appearances; controls and their outlines reach 3:1.
- Every control has an accessibility label, is reachable by keyboard and shows a visible focus ring.
- Focus rings show only after keyboard input (Tab or arrow keys). A click or tap never draws one: FocusInput watches key and mouse presses, and EdgeFocusRing draws only when the latest input was a key. The system focus effect is off in the popover and the Schedule window.
- Each day field edge is adjustable with the arrow keys and by VoiceOver, and the day field has a spoken summary.
- Reduce Motion makes changes happen at once. Increase Contrast strengthens secondary text and dividers.

## Screenshots
- README screenshots in both appearances.
