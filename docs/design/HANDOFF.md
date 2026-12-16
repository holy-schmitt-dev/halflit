# Halflit UI handoff: "the edge is the control"

The day is one flat field: yellow when light, ink when dark. You drag the edge between them to set when the Mac switches. Flat color, hard edges, one huge countdown. No glass, no sidebar, no system switches, no grouped panes.

This replaces the Liquid Glass direction in `docs/DESIGN.md`. Update that file first, so later jobs don't follow the old look. `docs/SPEC.md` still governs behavior, and every rule in `CLAUDE.md` still applies.

## Source files

Each `.dc.html` file here is the exact source for one screen. Read it for layout, copy, sizes and colors (inline styles), and for the interaction logic (the script at the bottom). They need an external runtime, so they don't render when opened directly. Build the UI in SwiftUI; don't embed the HTML.

| File | Screen | Current code it replaces |
|---|---|---|
| `Main.dc.html` | Menu bar popover, 360 pt wide | `SchedulePopover`, `PopoverControls` |
| `States.dc.html` | Popover: first run, held, after dark | same |
| `Schedule.dc.html` | Schedule: day field, rules, editor | `ScheduleSection`, `DayStrip`, `RuleChip`, `RuleEditor` |
| `Looks.dc.html` | Looks: the light and dark halves | `ScenesSection`, `DevThemesSection` |
| `Hold.dc.html` | Don't interrupt, maximum hold, changes by hand | `AutomationSection` |
| `Settings.dc.html` | Location, display features, login, privacy | `GeneralSection`, `PrivacySection`, `FeaturesSection`, location |
| `Marks.dc.html` | App icon and menu bar glyphs | menu bar symbol |

## Tokens

| Token | Light | Dark |
|---|---|---|
| Background | `#F5F6FA` | `#0D1019` |
| Text | `#11141B` | `#F1F3FA` |
| Secondary text | `#4C5364` | `#A3ABC0` |
| Divider | `#D5D9E4` | `#2A3042` |

- Sun `#FFC83A`. Night `#151A30` (`#1C2342` for the day field on a dark window). Sun curve `#7E89B8` over night, `#11141B` over sun.
- Type: Space Grotesk SemiBold for the countdown, titles, rule names and large times, with tight tracking (about -0.05 em at display sizes). Geist for everything else. Tabular numbers for every time.
- Sizes: popover countdown 76, window countdown 88, window titles 64, section titles 24, rule names 20, window body 15, popover body 14.
- Both fonts must be bundled in the app, never fetched. Confirm their licenses and add them to `THIRD_PARTY.md`.
- Radii: popover 26, editor card 24, wallpaper 20, buttons fully round. Hit targets at least 44 pt.

## Custom controls

- **Day field:** x is the time of day, 0 to 24 h. The sun fill runs from the Light rule to the Dark rule, with the solar elevation curve over it and a white dot at now. The HTML approximates the curve with a cosine; use the real `SchedulerCore` solar math.
- **Edge handle:** drag to move a rule, snapping to 5 minutes. Left and right arrow keys move it 5 minutes. Moving a solar rule changes its offset and keeps its anchor.
- **Phase buttons:** Light is a full sun disc, Schedule a half-lit disc, Dark a night disc. The selected one gets an outer ring and a heavier label.
- **Disc toggle:** filled is on, outline is off. Expose it to accessibility as a toggle.
- **Bar slider:** 20 rising bars in 5% steps, adjustable by keyboard and VoiceOver.
- **Word picker:** plain words; the selected one is heavier with a 3 pt underline.

The popover follows the current appearance. With Reduce Motion on, changes happen at once.

## Not drawn, but must not be lost

Keep these existing behaviors and style them with the controls above:
- Choosing what a rule switches, and deleting a rule (with confirmation)
- The other pause lengths (30 minutes, 1 hour, until midnight, until resumed)
- Quick scenes other than Light and Dark
- Notices, action outcomes, errors, and location permission states
- Quit
- Dev themes for iTerm2, Cursor and Xcode (only Terminal and VS Code are drawn)
- A wallpaper pair per display
- All current accessibility labels, and Increase Contrast support

Use the real macOS window buttons; the three gray dots are placeholders. Times, city, rules and theme names are sample data. "Light" and "Dark" looks map to the existing scenes.

## Build order

1. Update `docs/DESIGN.md`; add tokens, fonts and the custom controls.
2. Popover and its states, plus menu bar glyphs.
3. Schedule window and rule editor.
4. Looks, Hold and Settings.
5. App icon.

Ship each step separately. Done means `swift build` and `swift test` pass, no test is weakened, text meets WCAG AA in both appearances, and each screen is compared against its source file here.
