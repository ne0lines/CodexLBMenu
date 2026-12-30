# Storage, privacy and troubleshooting

Back up the database and encryption key together. If either is missing or invalid, startup stops to protect your accounts. See the [migration guide](migration.md) for profile checks and recovery.

| Location | Purpose |
| --- | --- |
| `~/.codex-lb/store.db` and `encryption.key` | Accounts and encrypted credentials |
| `~/.codex-lb/main-account.json` | Selected account digest, reserve and margin |
| `~/Library/Application Support/CodexLBMenu/Sounds` | Local copies of selected audio files |
| macOS Keychain | Saved local management password |

The Swift app starts a private Python child process on loopback. Account management uses a per-launch secret alongside the normal local login. The web dashboard is disabled. Codex requests still go to the upstream service.

- **Port occupied** — Check `lsof -nP -iTCP:2455 -sTCP:LISTEN` before restarting anything.
- **No sound** — A reset must be observed moving from below 100% to 100% between refreshes. Missing samples and resets consumed before the next refresh can go unnoticed.
- **Sharing a bug report** — Remove emails, IDs, logs, keys and tokens. Never attach a profile or database.

## Credits

A GitHub fork of [sm1ee/codex-lb-statusbar](https://github.com/sm1ee/codex-lb-statusbar/tree/d647e19ee4a276d162167aa0725ad9859f638f9a) with an embedded [Soju06/codex-lb](https://github.com/Soju06/codex-lb) engine. The original status bar repository has no explicit license at the fork point. The engine's MIT license applies to that component. No blanket license is asserted for the combined project.
