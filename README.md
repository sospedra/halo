# Halo

Halo is a native macOS app. It draws every Claude Code session on your Mac as one live graph.

Each session is a node. Its size, ring, state dot and name show what it does before you click. You answer permission prompts, chat with sessions, open files and replay the day from the same window.

## Status

Halo is in development. There is no release yet.

## Requirements

1. macOS 15 or later, on Apple silicon or Intel.
2. Claude Code.

## Release

A tag that starts with `v` starts the `release` workflow. The workflow runs the tests, the rule checks and Bench. On the CI runner, Bench enforces sizes, memory, disk and frame counts, and warns on timing and CPU budgets. `swift run -c release Bench` on a quiet Mac enforces every budget. Then `scripts/release --ci` builds a universal app, signs it with the Developer ID, notarizes it and writes the release files. Then the workflow publishes the GitHub release and checks the published files.

To cut a release:

1. Check that `main` is green.
2. Tag the commit with a version of three numbers, then push the tag: `git tag v0.2.0 && git push origin v0.2.0`.
3. Wait for the `release` workflow. It publishes `Halo.zip`, `Halo.dmg`, `checksums.txt`, `appcast.xml` and `install.sh`.
4. The workflow's last step runs `scripts/verify-published` on the published files. Run it on your Mac too: `scripts/verify-published v0.2.0`. The last line is `PUBLISHED_OK`.
5. On a clean Mac, run `curl -fsSL https://github.com/sospedra/halo/releases/latest/download/install.sh | sh`.

The workflow reads seven repository secrets: `DEVELOPER_ID_P12_BASE64`, `DEVELOPER_ID_P12_PASSWORD`, `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8_BASE64` and `SPARKLE_ED_PRIVATE_KEY`.

To make the same files on your Mac, run `scripts/release --local`. It reads the Developer ID from the login keychain and the other keys from `~/.config/halo-signing`, and writes to `.build/release`. Then `scripts/test-install` serves that folder on 127.0.0.1 and installs it into a temporary folder.

## License

MIT. See `LICENSE`.
