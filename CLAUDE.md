# Halflit: rules for every job

Halflit is a free, open-source (MIT), local-only macOS menu bar app that schedules light/dark mode, True Tone, Night Shift, a wallpaper pair, dev app themes, dimming, a Focus link, a don't-interrupt guard, and Shortcuts, URL scheme and CLI hooks. Full design: docs/SPEC.md. Visual direction: docs/DESIGN.md. Read the sections your job touches; don't paste them.

## This repo is public
- Everything committed is published to a public GitHub repo. No secrets, tokens, internal studio names, internal URLs, personal names or personal email addresses in code, docs, tests, comments or commit messages.
- The only public contact is help@holyschmittstudios.dev. Copyright holder: Holy Schmitt Studios LLC.
- Never edit git config. Never add .gitlab-ci.yml or .github/workflows (no CI; tests run locally).
- Commit messages never carry Co-Authored-By or any other tool attribution trailer. The repo settings file under .claude turns attribution off; keep it.

## Local only, no network
- No URLSession, Network framework, sockets, analytics, crash reporters, update checkers or third-party SDKs. Opening a URL in the user's browser (NSWorkspace.open) is the only allowed exception, from an explicit user click.
- No geocoding over the network. Location is CoreLocation (one-shot, approximate), a bundled offline city list, or manual lat/long.
- Keep the network-free source test green once it exists (a test that scans Sources/ for forbidden network APIs).

## Commands
- Jobs may run exactly `swift build` and `swift test`, with no arguments. No xcodebuild, swift run, swift package, Xcode projects or scripts. Run `swift test` once near the end.
- Use the file editor tools for edits (no python3, perl, sed or heredoc edits).
- Tests must never change the real system: no switching appearance, wallpaper, Night Shift, True Tone, brightness, other apps' settings, defaults domains or files outside a temp directory. Every system adapter sits behind a protocol with a fake used in tests.

## Layout (SwiftPM only, no Xcode project yet)
- SchedulerCore: pure Swift. Solar math, rules, time zones, the desired-state function. No AppKit, no I/O, no clocks read directly (inject time).
- PlatformKit: public-API adapters (appearance, wallpaper, dev themes, guard signals, Shortcuts runner), each behind a protocol.
- PrivateBridge (+ XPC helper target): the only place any private API is touched. See below.
- HalflitApp: SwiftUI menu bar app (executable target), intents, URL handler.
- halflit: the CLI (executable target).
- Add a target only when a job needs it. App bundling, Info.plist, entitlements, signing and notarization are a later manual step, not a job.

## Private API containment (docs/SPEC.md section 2.4)
- Only PrivateBridge touches private frameworks: dlopen at runtime, NSClassFromString, call a selector only after responds(to:) is true, never link a private framework at build time.
- Every private feature has a capability probe (available, unavailable, untested), read-back verification after each set (poll up to 1 s, retry once, then mark degraded), range checks on every read, and a per-feature kill switch. Never report success without read-back.
- Write our own minimal declarations. Never copy GPL code (Shifty is GPL-3.0) or class-dump output.
- Anything not yet tested on real hardware is marked with a `// UNVERIFIED ON HARDWARE` comment and listed in docs/spikes.md.

## Quality
- Least-code ladder: reuse what exists, then the Swift standard library or Apple frameworks, then the minimum new code. No new dependency without a one-line reason in the MR (prefer none).
- Never delete, skip or weaken a test, timeout or check to get green. List any real test change under `Gate edits:` in the MR.
- Swift 6 language mode. Inject clocks, time zones and locations so tests are deterministic (fixed dates, DST edges, polar day and night).
- Accessibility: every control has a label, keyboard reachable, honors Reduce Motion, Reduce Transparency and Increase Contrast, text passes WCAG AA, tabular numbers for times.
- Copy is plain and describes only what the code does. Never use the word "AI".
- Every MR carries the evidence block: Tests run (with short head SHA), Review findings, QA, Privacy/terms, Gate edits, plus Legal/a11y for UI or public docs, and Security notes for the private-API helper or the URL scheme/CLI input handling.

## Lessons
