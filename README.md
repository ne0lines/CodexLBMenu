<div align="center">
  <img src="docs/images/cover.svg" width="100%" alt="Codex LB Menu — Your usable quota, at a glance.">
  <p><strong>A native macOS menu bar app for running Codex LB across multiple accounts.</strong></p>
  <p><a href="#read-the-menu-bar">Menu bar</a> &nbsp; · &nbsp; <a href="#settings">Settings</a> &nbsp; · &nbsp; <a href="#getting-started">Getting started</a> &nbsp; · &nbsp; <a href="#switch-engines">Switch engines</a></p>
  <p><code>macOS 13+</code> &nbsp; <code>Apple Silicon</code> &nbsp; <code>Swift + AppKit</code> &nbsp; <code>codex-lb 1.24.0</code></p>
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

**No separate codex-lb installation is required.** The app includes the proxy and account sign-in.

Install Xcode Command Line Tools and [uv](https://docs.astral.sh/uv/getting-started/installation/). On an Apple Silicon Mac, run

```bash
git clone https://github.com/ne0lines/CodexLBMenu.git
cd CodexLBMenu
./build-dmg.sh --app
./test.sh
```

### First launch

Already running codex-lb? Follow [Switch engines](#switch-engines) before launching the app.

1. Copy **CodexLBMenu.app** from `build/` into Applications and open it. Look for the menu bar item. No window opens automatically.
2. Choose **Settings → Accounts → Add Account…** and follow the macOS sign-in prompt. Repeat for additional accounts.
3. To protect quota, select a **Main account**, choose the reserve and safety margin, then click **Save**. No account is protected by default.
4. Point your Codex client at `http://127.0.0.1:2455/backend-api/codex`. The app leaves your client configuration unchanged.

On first launch the engine creates a database and encryption key in a new or empty `~/.codex-lb/` directory. Back them up together. Existing profiles are checked and reused in place. If the directory contains data but the database or key is missing or invalid, startup stops. Check permissions and restore the matching pair from a trusted backup. Do not delete the directory or generate a replacement key.

### Sign-in options

The app requests a private macOS authentication session for new accounts. For **Sign In Again…**, it can reuse an existing browser login. Check the email before approving. The engine rejects a different account during reauthentication.

If the system session cannot start, the app opens your default browser. Use **⋯** next to the sign-in button to choose a browser or device code directly. During sign-in, the menu lets you reopen the page, submit a failed localhost redirect manually or stop waiting. For device sign-in the code is copied automatically. Close any unfinished browser page if you cancel. The pending authorization expires on the server.

### Optional preview for existing profiles

```bash
open -n build/CodexLBMenu.app --args --preview
```

**DEV** runs a temporary engine on port 12455. It reads existing account details, quota windows and the latest successful request's account ID in read-only mode. Sign-in is disabled in preview. Quit preview before running the tests again.

The build bundles CPython and pinned dependencies, applies the engine patches and signs the app locally. Run `./build-dmg.sh` without `--app` to also create a disk image. Local signing does not include Apple notarization.

## Switch engines

> [!WARNING]
> The app owns the local proxy. Quitting the app stops it. If your current Codex conversation uses port 2455, switching engines can interrupt it. Keep a separate Terminal open for recovery.

1. Back up the profile, including a consistent SQLite snapshot and its encryption key. Keep your previous service configuration.
2. Quit DEV. Verify locally that the bundled engine can decrypt the existing account records.

   ```bash
   engine=build/CodexLBMenu.app/Contents/Resources/Engine
   "$engine/bin/python3.13" -IB "$engine/menu_engine.py" --check-profile
   ```

3. Wait for active requests to finish. Stop the previous service and disable its automatic restart. Only one engine should own the profile.
4. Copy **CodexLBMenu.app** from `build/` into Applications and open it. Unlock local management if prompted. In **Settings → Accounts**, choose a main account and save the limits. An existing saved main account is reused automatically.
5. Check `curl -fsS http://127.0.0.1:2455/health`, confirm the accounts and send a real request through Codex. Enable **Launch at login** if this is your everyday proxy.

The client endpoint remains `http://127.0.0.1:2455/backend-api/codex`. To switch back, quit the app, confirm that port 2455 is free, then restart your previous service. Keep the current database to preserve refreshed tokens.

<details>
<summary><strong>Storage, privacy and troubleshooting</strong></summary>

| Location | Purpose |
| --- | --- |
| `~/.codex-lb/store.db` and `encryption.key` | Existing accounts and encrypted credentials |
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
