<div align="center">
  <img src="docs/images/cover.svg" width="100%" alt="Codex LB Menu — Your usable quota, at a glance.">
  <p><strong>See how much Codex quota you have left across all your accounts, right in the macOS menu bar.</strong></p>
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

### Resets

The app checks [codex-resets.com](https://codex-resets.com/api/resets) every five minutes. Scheduled resets appear above Usage with a countdown before W in the combined meter. Choose **Reset announcement** to hear new announcements after the first check. Audio files stay on your Mac.

Settings → Resets supports separate full-screen video switches for Weekly reset, Multiple accounts and Reset announcement. All default to off. Simultaneous account resets use the Multiple accounts sound, switch and delay. Set each delay in tenths of a second from sound start. Each video loops at its own length until the sound ends. It fades in over 0.5 seconds and out over 2.5 seconds, shortening both proportionally for clips under three seconds after the delay. Preview tests the combination even when disabled.

Use **Foreground video → Choose File…** to add a second, muted layer for all three events. It starts with the main video and stays centered at its original pixel size over the full-screen background. Choose a transparent MOV to see both layers. MP4 and VP9 WebM are also supported. WebM conversion requires Homebrew FFmpeg and temporary space for a ProRes copy. Remove clears only the imported copy. Preview uses the selected sound and both videos.

The video is local. Place a QuickTime movie at `~/Library/Application Support/CodexLBMenu/ResetVideo.mov` before opening Settings. Use HEVC with alpha for a transparent overlay. The app mutes the movie.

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

The deduction stops at zero on Orbit. It never uses another account's quota. The app blocks new requests on the protected account at the threshold. In-flight requests and clients outside the proxy may still consume quota.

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

The app requests a private macOS authentication session for new accounts. For **Sign In Again…**, it can reuse an existing browser login. Check the email before approving. The app rejects a different account during reauthentication.

If the system session cannot start, the app opens your default browser. Use **⋯** next to the sign-in button to choose a browser or device code directly. During sign-in, the menu lets you reopen the page, submit a failed localhost redirect manually or stop waiting. For device sign-in the code is copied automatically. Close any unfinished browser page if you cancel. The pending authorization expires on the server.

## Releases

Every push to `main` publishes a [GitHub source release](https://github.com/ne0lines/CodexLBMenu/releases) for that exact commit. Bump `VERSION` for a new app version. If that version already has a tag on a different commit, the workflow appends `+build.<run-id>` to the release tag. The app version stays unchanged. Existing tags never move.

[Storage and troubleshooting](docs/technical-notes.md) · [Credits and licensing](docs/technical-notes.md#credits)

Independent community project. Unaffiliated with OpenAI.
