# Security

## Reporting a vulnerability

Please report security issues privately by email to **help@holyschmittstudios.dev**, with "Halflit security" in the subject. Do not open a public issue or pull request for a vulnerability.

It helps to include:

- what an attacker can do, and from where (a web page, another app, another user account);
- steps or a small proof of concept to reproduce it;
- your macOS version and the commit you tested, plus `halflit doctor` output if it is relevant.

Halflit is a free project maintained on a best-effort basis. We will reply as soon as we can, work on a fix, and credit you in the fix's notes if you would like that.

## Supported versions

Reports are taken against the latest release and the latest code on the `main` branch.

## In scope

These are the places where input from outside Halflit reaches it:

- **The private-feature helper** (`Sources/HalflitHelper`, `Sources/PrivateBridge`). The XPC service that makes the Night Shift, True Tone, brightness and keyboard backlight calls. It should accept connections only from the Halflit app it is bundled in, and should accept only valid, in-range values. Ways for another process to connect to it, crash it on purpose, or make it call something other than those four features are in scope.
- **The `halflit://` URL scheme** (`Sources/HalflitApp/URLHandler.swift`, `Sources/HalflitHooks/HookCommand.swift`). Any web page or app can try to open a link. Links should only show status, apply one of the user's own scenes, pause or resume, and should be rate limited. A link that does more than that, gets around the rate limit, or makes Halflit open a URL is in scope.
- **The `halflit` command line and its channel to the app** (`Sources/halflit`, `Sources/HalflitApp/IPC.swift`, `Sources/HalflitHooks`). Requests travel as macOS distributed notifications within the login session. Any process in that session can post one, so the app checks each request the same way as a link. A request that runs something outside the fixed command set, or input that makes the command line or app misbehave, is in scope.
- **Files Halflit writes in other apps' settings** (`Sources/PlatformKit/DevThemes`). For example, getting Halflit to write outside the VS Code or Cursor `settings.json` it targets, or to lose content from it.
- **Running a Shortcut** (`Sources/PlatformKit/ShortcutsRunner.swift`). Getting Halflit to run a Shortcut the user did not name in their own settings, or to pass anything other than a name to `/usr/bin/shortcuts`.
- Any network access at all. Halflit is meant to make none.

## By design, not a vulnerability

- **Halflit uses private macOS interfaces on purpose** for Night Shift, True Tone, display brightness and the keyboard backlight. They are contained in the helper, checked before use, read back after every change, and can each be turned off. The fact that it uses them is not a vulnerability. A way to abuse them through Halflit is.
- Halflit is not sandboxed, because it needs to script System Events and Terminal and edit other apps' settings files.
- Any process running as you can post a request to the app or open a `halflit://` link. These can only do what the command set allows: show status, apply a scene you configured, pause and resume.
- The answers to `halflit://status`, `next` and `doctor` links go only to the system log.
- Official releases on GitHub are signed with a Developer ID and notarized by Apple. Builds you make yourself have neither, and are as trustworthy as the toolchain and the code you built from.

## Out of scope

- Problems that need an attacker who already has administrator access or can run arbitrary code as you, unless Halflit lets them do something they otherwise could not.
- Bugs in macOS or its private interfaces themselves. Please report those to Apple.
- Features that stop working after a macOS update. Please open a regular issue with `halflit doctor` output.
