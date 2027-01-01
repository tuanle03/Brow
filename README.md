<h1 align="center">
  <img src="Brow/Assets.xcassets/AppIcon.appiconset/brow-icon-256.png" width="128" alt="Brow icon">
  <br>
  Brow
</h1>

Brow is a personal macOS notch-overlay app built on top of
[**boring.notch**](https://github.com/TheBoredTeam/boring.notch) by The
Boring Team. The fork starts from feature parity with upstream and
grows from there.

> Brow is licensed under the **GNU General Public License v3.0** — the
> same license as upstream. Every commit in this repository inherits
> GPL v3.

## Status

Early. The upstream import has just landed; bundle identifiers,
signing, app icon, menu/Settings copy and CI have been rebranded.
The first downloadable build ships unsigned by an Apple Developer ID,
so the install flow requires one extra step (below).

## Screenshots

Music and AI sessions share the closed notch:

![Closed notch with the current song on the left and two running AI sessions on the right](docs/screenshots/closed-notch.jpg)

Displays without a notch get a small capsule, which also shows brightness
and volume:

![Capsule with a song and two running sessions, and capsule with the brightness of an external display](docs/screenshots/external-display.jpg)

Every Claude Code session at a glance. Click one to open its terminal tab
or tmux pane:

![A failed npm test and a deploy with a progress bar, above two running sessions with their current step and a session that hit its usage limit](docs/screenshots/ai-sessions.jpg)

See how much of your Claude limits is left before you run into them:

![Two limits of three accounts with the time each resets, and the closed island saying that 82% of the 5-hour limit is used](docs/screenshots/ai-limits.jpg)

Answer permission requests without leaving what you are doing:

![Request to run a command, one of three, with Deny, a note, Allow once and a rule for this project](docs/screenshots/ai-approval.jpg)

See what an edit changes before you allow it:

![Request to edit total.ts with the removed and added lines](docs/screenshots/ai-edit.jpg)

Read the result and reply from the island:

![Finished turn with its duration, Claude's answer and a reply field](docs/screenshots/ai-done.jpg)

While closed, it says who is waiting, what is done and how far Claude is:

![Closed notch and capsule with a waiting request, a finished turn and a running session at step 1 of 3](docs/screenshots/ai-closed.jpg)

Music controls:

![Open notch with album art, progress bar and playback buttons](docs/screenshots/music-live-activity.jpg)

## Highlights beyond upstream

- **Claude Code integration** — Brow listens for the Claude Code
  hooks on `127.0.0.1:21064` and shows every session in the notch:
  - **Requests** show the whole command, a diff or the plan. Allow once,
    pick one of Claude Code's own scoped rules, or deny and say what to do
    instead. Questions are answered in the notch too. Requests from several
    agents queue up, and one you answer in the terminal goes away.
  - **Progress**: what each session is doing, its task list, its running
    agents and background commands. A session counts as done only when its
    agents are, and an API error is not shown as a success.
  - **Quiet by default**: only a request opens the panel, on the display you
    are using. A finished turn is a short note in the closed notch. Neither
    appears for a session whose terminal tab you are looking at.
  - **Reply** to a finished turn from the notch, in tmux and iTerm2.
  - **Limits**: how much of the 5-hour and weekly limit each of your Claude
    accounts has used, and when it resets, with a short note at 80% and 95%.
    Turn it on in **Settings → AI Sessions**.
  - Shortcuts for Allow / Allow-always / Deny live in
    **Settings → Shortcuts**. They act on the request on screen and are
    only taken while there is one.
- **Anything else that takes a while** — the `brow` command shows the
  progress of builds, deployments and scripts next to your sessions, see
  [below](#show-other-work-in-the-notch).
- **Per-screen display selection** — pick any subset of connected
  displays to render the notch on, with a "Select all / none" menu.
  The selection is keyed by display UUID and persists across
  disconnects so plugging the screen back in restores the previous
  choice.
- **A scene behind the Dock** — two dinosaurs and a race car on a road
  around your Dock. The road opens over magnified icons, and the Dock
  itself is not changed. Turn it on in **Settings → Appearance → Dock**.
  It needs Accessibility access and the Dock at the bottom of the screen.
- **Custom Lottie animations** — drop in `.json` files (uploaded from
  disk *or* pasted as a URL) and use them as either the music
  visualizer or the AI mascot. Per-visualizer Speed + Scale sliders
  go down to 1% so even 1080×1080 viewport animations fit cleanly.

## Install

1. Download the latest `Brow-x.y.z.dmg` from
   [Releases](https://github.com/tuanle03/Brow/releases).
2. Open the DMG and drag **Brow.app** into `/Applications`.
3. Brow is **ad-hoc signed** (no paid Apple Developer ID yet), so
   macOS Gatekeeper will refuse to launch it on first run. Strip the
   download-quarantine flag with one command:

   ```bash
   xattr -dr com.apple.quarantine /Applications/Brow.app
   ```

4. Launch Brow from Applications. You'll be prompted for the
   permissions Brow needs (calendar, accessibility, camera, etc.) —
   grant whichever features you want to use.

> Alternative: instead of step 3, you can right-click Brow.app in
> Finder → **Open** → **Open** in the prompt. That also bypasses
> Gatekeeper but only works for some users on recent macOS versions;
> the `xattr` command is the reliable fallback.

## Show other work in the notch

Installing the Claude Code hooks (**Settings → AI Sessions**) also puts the `brow`
command into `~/Library/Application Support/Brow/bin`. Add that folder to
your `PATH`, then:

```bash
brow run -- npm test                       # time, result and exit code of a command
brow show deploy "Deploying" --progress 40 --url https://ci.example.com/42
brow done deploy --detail "v2 is live"     # or: brow fail deploy
```

Programs can post the same as JSON:

```bash
curl http://127.0.0.1:21064/activity \
  -d '{"id": "deploy", "title": "Deploying", "progress": 0.4, "state": "running"}'
```

`state` is `running`, `done`, `failed` or `cleared`; `detail`, `icon` (an SF
Symbol) and `url` (http or https) are optional. Activities are display only.
They disappear 10 minutes after they end, or after 30 minutes without news.

## Requirements

- macOS **14 Sonoma** or later
- Apple Silicon or Intel Mac
- Xcode **16** or later (only needed to build from source)

## Build from source

```bash
git clone git@github.com:tuanle03/Brow.git
cd Brow
open Brow.xcodeproj
```

In Xcode, select the **Brow** scheme and Run (`⌘R`). The first build
resolves Swift Package dependencies, which can take a moment.

Signing is configured for development team `3AGYM77Y39`; if you build
the fork yourself, set your own team in the project's *Signing &
Capabilities* tab.

## Project layout

```
Brow/                  application target (Swift / SwiftUI)
BrowXPCHelper/         XPC helper for accessibility + brightness APIs
mediaremote-adapter/   bundled MediaRemoteAdapter for macOS 15.4+
Configuration/         signing, DMG, Sparkle config
.github/workflows/     CI (Build for macOS on push / PR)
```

## Attribution

Upstream copyright (c) The Boring Team contributors. See
[`NOTICE.md`](./NOTICE.md) for the GPL v3 modification notice and
[`UPSTREAM_README.md`](./UPSTREAM_README.md) for the original upstream
README, preserved verbatim.

Third-party library credits live in
[`THIRD_PARTY_LICENSES`](./THIRD_PARTY_LICENSES).
