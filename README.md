<div align="center">
  <img src="docs/images/cover.svg" width="100%" alt="Codex LB Menu — Your usable quota, at a glance.">
  <p><strong>A native macOS menu bar app for running Codex LB across multiple accounts.</strong></p>
  <p><a href="#read-the-menu-bar">Menu bar</a> &nbsp; · &nbsp; <a href="#settings">Settings</a> &nbsp; · &nbsp; <a href="#getting-started">Getting started</a> &nbsp; · &nbsp; <a href="#releases">Releases</a></p>
  <p><code>macOS 13+</code> &nbsp; <code>Apple Silicon</code> &nbsp; <code>Swift + AppKit</code></p>
</div>

## Read the menu bar

<table>
<tr>
<td width="46%" align="center" valign="middle">
<img src="docs/images/panel.png" width="390" alt="Account panel with Orbit active, Atlas and Studio sleeping, and separate five-hour and weekly meters">
</td>
<td width="54%" valign="middle">
<p align="center"><img src="docs/images/meters.png" width="290" alt="Weekly 234%, five-hour 46%, next reset in 12 minutes"></p>

**W · 234%**<br>
Atlas has 62% left this week, Orbit has 94% and Studio has 78%. Each account contributes up to 100 percentage points.

**5h · 46%**<br>
Only Orbit has usable five-hour quota. The main account's reserve and safety margin have already been deducted.

**12m**<br>
Studio resets next. The countdown appears when exactly one eligible account has usable five-hour quota and the next reset is known.

**Active · Sleeping**<br>
Active marks the last successful foreground request. Warmups and failed attempts leave that marker alone. Sleeping accounts remain available for routing.

</td>
</tr>
</table>

The menu refreshes every 30 seconds. Open it with **⌥⌘L** to see individual limits and reset times. The activity marker reflects recorded traffic, so it can stay on the last account while idle.

## Settings

<table>
<tr>
<td width="50%" valign="top">

### Accounts

Click **Add Account…** or **Sign In Again…** to start sign-in immediately. The account list shows progress and confirms success.

<img src="docs/images/accounts.png" alt="Accounts settings with a fictional main account and reserve controls">

</td>
<td width="50%" valign="top">

### General

Choose a combined meter or individual accounts. Adjust brightness, enable the keyboard shortcut and launch at login.

<img src="docs/images/general.png" alt="General settings for the menu bar, chart, shortcut and appearance">

</td>
</tr>
<tr>
<td valign="top">

### Sounds

Pick your own audio files. Weekly wins when both windows reset together. A simultaneous reset across accounts plays just the multiple-account sound.

<img src="docs/images/sounds.png" alt="Three custom audio file pickers for quota resets">

</td>
<td valign="top">

### Colors

Set where amber and green begin. Anything below amber turns red. Choose **Usage Only** or **Full Color** to see all three colors.

<img src="docs/images/colors.png" alt="Color thresholds set to 30 and 70 percent">

</td>
</tr>
</table>

<sub>All screenshots use fictional accounts, example.org addresses and simulated usage. The settings windows show both light and dark appearances.</sub>

### Why a full bar can say 284%

With three full accounts, a 10% reserve and a 6-point safety margin on Orbit, the usable five-hour total is **100 + 84 + 100 = 284%**. The meter is full at 284% and half full at 142%. Weekly capacity stays at 300%.

The deduction stops at zero on Orbit. It never uses another account's quota. The engine blocks new requests on the protected account at the threshold. In-flight requests and clients outside the proxy may still consume quota.

## Getting started

**One app handles sign-in, quota tracking and the local proxy.**

Install Xcode Command Line Tools and [uv](https://docs.astral.sh/uv/getting-started/installation/). On an Apple Silicon Mac, run

```bash
git clone https://github.com/ne0lines/CodexLBMenu.git
cd CodexLBMenu
./build-dmg.sh --app
./test.sh
```

To create a disk image, run `./build-dmg.sh` without `--app`. The app is signed locally and is not notarized by Apple.

### First launch

1. Copy **CodexLBMenu.app** from `build/` into Applications and open it. Look for the menu bar item. No window opens automatically.
2. Choose **Settings → Accounts → Add Account…** and follow the macOS sign-in prompt. Repeat for additional accounts.
3. To protect quota, select a **Main account**, choose the reserve and safety margin, then click **Save**. No account is protected by default.
4. Point your Codex client at `http://127.0.0.1:2455/backend-api/codex`. The app leaves your client configuration unchanged.

The app creates its encrypted profile automatically. Keep the app running while you use the proxy. Quitting it disconnects clients using port 2455.

### Sign-in options

The app requests a private macOS authentication session for new accounts. For **Sign In Again…**, it can reuse an existing browser login. Check the email before approving. The engine rejects a different account during reauthentication.

If the system session cannot start, the app opens your default browser. Use **⋯** next to the sign-in button to choose a browser or device code directly. During sign-in, the menu lets you reopen the page, submit a failed localhost redirect manually or stop waiting. For device sign-in the code is copied automatically. Close any unfinished browser page if you cancel. The pending authorization expires on the server.

<details>
<summary><strong>Storage, privacy and troubleshooting</strong></summary>

Back up the database and encryption key together. If either is missing or invalid, startup stops to protect your accounts. See the [migration guide](docs/migration.md) for profile checks and recovery.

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

</details>

## Credits

A GitHub fork of [sm1ee/codex-lb-statusbar](https://github.com/sm1ee/codex-lb-statusbar/tree/d647e19ee4a276d162167aa0725ad9859f638f9a) with an embedded [Soju06/codex-lb](https://github.com/Soju06/codex-lb) engine. The original status bar repository has no explicit license at the fork point. The engine's MIT license applies to that component. No blanket license is asserted for the combined project.

Independent community project. Unaffiliated with OpenAI.

## Releases

Every push to `main` publishes a [GitHub source release](https://github.com/ne0lines/CodexLBMenu/releases) for that exact commit. Bump `VERSION` for a new app version. If that version already has a tag on a different commit, the workflow appends `+build.<run-id>` to the release tag. The app version stays unchanged. Existing tags never move.
