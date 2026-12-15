# Contributing

Thanks for your interest in Halflit. Issues and small, focused pull requests are welcome.

## Before you open a pull request

- Run `swift build` and `swift test` and make sure both pass. There is no CI, so tests run on your Mac.
- Tests must never change the real system: no switching appearance, wallpaper, Night Shift, True Tone or brightness, no changing other apps' settings or defaults, and no files outside a temporary folder. Every system call sits behind a protocol, and tests use a fake.
- Do not delete, skip or weaken a test to make it pass.

## Rules for the code

- **No network.** No URLSession, sockets, analytics, crash reporters, update checkers or third-party SDKs. A test scans `Sources/` for these and fails if it finds one.
- **No new dependencies** unless there is a strong reason. Any new dependency needs a note on its license and its privacy impact in the pull request, and an entry in [THIRD_PARTY.md](THIRD_PARTY.md).
- **Private macOS interfaces only in `Sources/PrivateBridge`.** Load at run time, check that each method exists before calling it, read back every change, and keep each feature's off switch working. Mark anything not tried on a real Mac with `// UNVERIFIED ON HARDWARE` and list it in [docs/spikes.md](docs/spikes.md).
- **No GPL code**, and no class-dump output. Write your own declarations.
- **Accessibility:** every control has a label and works from the keyboard. Honor Reduce Motion, Reduce Transparency and Increase Contrast. Text must meet WCAG AA contrast.
- **Plain copy:** describe only what the code does. No health claims.
- If a change reads, stores or sends new data, update [PRIVACY.md](PRIVACY.md) in the same pull request.

## Commits

Use a GitHub noreply address or another address you are happy to publish. This repository is public, so leave out secrets, tokens and personal details.

## Security

Please do not report security issues in public. See [SECURITY.md](SECURITY.md).

## License

By contributing, you agree that your contribution is licensed under the [MIT License](LICENSE).

Questions: help@holyschmittstudios.dev
