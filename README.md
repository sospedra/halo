# Halo

Halo is a native macOS app. It draws every Claude Code session on your Mac as one live graph.

Each session is a node. Its size, ring, state dot and name show what it does before you click. You answer permission prompts, chat with sessions, open files and replay the day from the same window.

## Status

Halo is in development. There is no release yet.

## Requirements

1. macOS 15 or later, on Apple silicon or Intel.
2. Claude Code.

## Ports

Halo's hook server listens on `127.0.0.1:4256`. A dev run, `scripts/run-dev --dev`, listens on 4257 and keeps its own data folder, so it runs beside an installed Halo.

1. Settings, Advanced, Port sets another port. Halo keeps a port that `config.json` names.
2. A second user of the same Mac gets the next free port.
3. When the port changes, Halo moves its own hook entries in `~/.claude/settings.json` to the new port at its next launch. A session that runs keeps the old port until it restarts.
4. Each hook entry is a `curl` command that ends with success while Halo is closed. Claude Code reports no failed hook then.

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
