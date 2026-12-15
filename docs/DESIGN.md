# Halflit design direction

Halflit uses the studio's Liquid Glass look: frosted glass over a live sky, pass-through color, calm motion. It must be beautiful, and it must stay legible.

## Principles
1. **Liquid Glass through system APIs only**: glassEffect, GlassEffectContainer and system materials. No hand-rolled blur, never hard-coded opacity, so the system Liquid Glass slider, Reduce Transparency and Increase Contrast just work. With Reduce Transparency or Increase Contrast on, glass falls back to a solid tint over an opaque base.
2. **Pass-through color from the sky.** The hero is the **Day Strip**: a 24-hour sky gradient computed from the real solar position at the chosen location (deep blue before dawn, a warm band at golden hour, pale day, dusk violet, night). Glass chips for each rule sit on the strip so its color flows through them. The popover, buttons and sliders are glass over the same sky color, so the app's mood follows the time of day.
3. **Show the schedule, don't make people read it.** Drag a chip along the strip; its label reads "Sunset - 20 min, 4:17 PM". Scrubbing the strip previews the scene in the app only; it never applies it to the system.
4. **One loud thing.** The popover's focus is the next switch: "Dark in 38 minutes (sunset - 20)". Everything else is quiet.
5. **Menu bar glyph:** SF Symbols sun.horizon and moon variants that morph with a blur crossfade; a subtle badge when paused or held.

## Tokens
- Materials (three tiers): Mist = ultraThinMaterial (popover chrome, sidebars), Pane = thinMaterial (lists, schedule rows), Ink = regularMaterial (status cards). Each gets a low-alpha tint on top and a 1 pt hairline edge stroke.
- Corner radii (continuous corners): window 22, pane 18, row 14, control 10, sheet 24.
- Type: SF Pro Rounded for headlines (heavy weights), SF Pro 13 for body, tabular numbers for every time.
- Sky palette keys: dawn, day, golden, dusk, night. Derive gradient stops from solar elevation, not from the clock.
- Motion: 0.82 s on timingCurve(0.22, 0.8, 0.2, 1) for state changes; the menu popover barely animates (it is opened often). Respond in under 400 ms. Animations are interruptible, never loop, and honor Reduce Motion (crossfade or nothing).
- Interaction: pulse once to confirm an applied switch; expand the same element instead of swapping views; rubber band at drag edges.
- Dark and light follow the Mac's appearance. No in-app theme toggle.

## Accessibility
- Text and accent colors pass WCAG AA in both appearances and at both ends of the Liquid Glass slider. Non-text strokes (chips, glyphs) reach 3:1.
- Every control has an accessibility label; no icon-only buttons without one. Full keyboard reach and visible focus.
- The Day Strip has an accessible summary ("Light at 7:02 AM, Dark at 4:17 PM") and chips are adjustable with the keyboard.

## Icon and screenshots
- One glass-style app icon with light and dark variants; test tinted and clear icon modes.
- README screenshots in both appearances.
