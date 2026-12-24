# Brow as a work hub: roadmap and first release

**Date:** 2026-12-24
**Status:** The user delegated the roadmap and its implementation. Everything below is my call unless a source is named.

## 1. Who it is for

Someone who runs several Claude Code sessions at once, mostly in tmux, on a notch MacBook with external displays, while working in other apps. They want to know three things without switching windows: does something need me, is it still working, and what came out of it. When something needs them they want to deal with it on the spot.

## 2. What the market shows

| Finding | Consequence for Brow |
|---|---|
| macOS 27.3 has Live Activities on the Mac, and new MacBook Pros have a system Dynamic Island | Music and volume become commodities. The interactive agent surface is what stays valuable |
| The common complaint about agent islands is a wrong "done" or "waiting" ([vibe-notch #36](https://github.com/farouqaldori/vibe-notch/issues/36), [Open Island #579](https://github.com/Octane0411/open-vibe-island/issues/579), [#584](https://github.com/Octane0411/open-vibe-island/issues/584)) | Correct state comes before new features |
| The market leader keeps adding ways to be quiet ([Vibe Island changelog](https://vibeisland.app/changelog/)) | Finishing is a glance, only a request opens the panel |
| CPU use is the reputation risk of the category ([Open Island #618](https://github.com/Octane0411/open-vibe-island/issues/618), [Atoll #641](https://github.com/Ebullioscopic/Atoll/issues/641)) | No per-frame SwiftUI work in the closed island |
| Extension SDKs found almost no users; one shell command per event works | A small command line tool, not a plugin system |
| macOS has no public way to read other apps' notifications | Not attempted |

## 3. What is wrong today

| # | Problem | Evidence |
|---|---|---|
| 1 | With two requests waiting in one session, the card shows the newest and the buttons answer the oldest. The user can approve a command they never saw | Code: `ApprovalCardView.resolveInStore`, `answerQuestion`, `decideHead` |
| 2 | The card is replaced when a newer request arrives, possibly under the pointer | Code: `max(by: updatedAt)` |
| 3 | A request answered in the terminal stays in the notch until a 55 s timer | Live probe: Claude Code leaves the hook running after an answer in the terminal, and sends SIGTERM only on Esc |
| 4 | The card shows a 64-character summary: no full command, no diff, no plan | Code |
| 5 | "Always allow Bash" stores a rule for every command in every project | Code; `~/.brow/rules.json` |
| 6 | "Done" is announced while subagents still work; an API error or Esc leaves the session "running" | Live probe of `background_tasks`; no `StopFailure` or `Interrupt` hook |
| 7 | The done card says "Claude finished responding." and its reply field throws the text away | Code |
| 8 | A denied request turns the session "done", though Claude carries on | Code |
| 9 | The sound for a request is never played, though Settings promises it | `AISoundEffects.play(.approvalArrived)` has no caller |
| 10 | ⌘↩, ⇧⌘↩ and ⌘⎋ are taken from every app all the time, not only while a request waits | Code |
| 11 | Every finished turn opens the panel for 5 s on every display | Code |
| 12 | About 22 % CPU at rest | `top` and `sample`; a scrolling `Text` costs CPU on every frame, the same motion as a Core Animation layer measures 0.0 % |
| 13 | Any web page can post fake events to the local port | Code: no `Origin` or `Host` check |

## 4. Roadmap

**This release**

- **A. Trust.** Problems 1 to 10, 12 and 13.
- **B. Quiet.** Problem 11, and no pop-up for a session the user is already looking at.
- **C. Depth.** What each session is doing now, task progress, subagents, background commands, how long the turn took. Reply from the notch.
- **D. Hub.** `brow` command line tool: any script, build or cron job can put its progress in the island.

**Second step (approved by the user on 2026-12-24)**

- **E. Limits.** The 5-hour and weekly limits of each account, see section 5.

**Next, in this order**

1. Next meeting with a Join button, from the calendar access Brow already has.
2. Going through waiting requests with one shortcut and no mouse.
3. Apple's Live Activities on macOS 27.3 and later.

**Not planned:** reading other apps' notifications, a plugin runtime, an agent orchestrator, chat.

## 5. Behaviour

### Requests

- Every request has its own identity, from the hook connection to the button. What is shown is what gets answered, also by shortcut.
- Requests wait in line, oldest first. A new one never replaces the one on screen; the header says "1 of 3". Buttons ignore clicks for the first 0.4 s after the card changes.
- A request leaves the notch when it is answered in the notch, when the hook goes away (Esc, Claude quits), when the tool call is reported as finished, when its shell command is seen running, when the same agent starts its next tool, or when the turn it belongs to ends. Requests from background subagents outlive the main turn. The 55 s timer remains only for hooks that were not updated yet, because those do not report finished tools.
- The card shows the whole command with its description, a coloured diff for edits, the content of new files, or the plan as formatted text. It scrolls inside the card, so the buttons stay in place.
- The buttons are Deny, Allow once, and the scoped permissions Claude Code itself suggests. The blanket rule is no longer offered. Rules saved earlier keep working and can be removed in Settings, which marks the ones that allow anything.
- Denying can carry a sentence for Claude. It is sent as the user's words, because Claude ignored a bare sentence in a live test. For a plan the buttons read Keep planning and Approve plan.
- The shortcuts are registered only while a request card is on screen, and answer that card. A request that waits quietly cannot be approved unseen.
- Approving a plan returns the plan as `updatedInput`. Without it Claude Code goes on waiting in the terminal (live test).

### Session state

| Event | State |
|---|---|
| Tool starts | Running, shows what it does |
| Turn ends, subagents still running | Running, "Waiting for 2 agents" |
| Turn ends, a background command still running | Done, "1 command still running" (it may be a dev server that never ends) |
| API error or limit | Done with a red mark and the reason |
| Esc | Idle, nothing announced |
| Denied | Running |

### Attention

- A request opens the panel only on the display with the pointer, or on the main one if that display has no island. Other displays show it in the closed island.
- Finished turns show in the closed island for 6 s: a check mark and the project. Opening it shows the answer. Settings offers "Open the panel" and "Don't show" as well.
- Nothing opens for a session whose terminal tab or pane is in front. This is checked for tmux, iTerm2 and Terminal, and never asks for a permission by itself.
- When the panel closes, the app in front gets the keyboard back. Before, a click on the island kept it until the user clicked somewhere else.
- Sounds: one for a request, one for a finished turn, both behind the existing switch.

### Reply

The done card has a reply field when the session runs in tmux or iTerm2. The text goes to that pane only if Claude is the program in the foreground there; otherwise the panel says why not. Without a known terminal there is no field.

### `brow`

    brow run -- npm test                      # shows time and result
    brow show deploy "Deploying" --progress 40 --detail "api"
    brow done deploy "Deployed" --url https://example.com
    brow fail deploy "Build failed"
    brow clear deploy

Activities can only display. They cannot approve anything, links must be `http` or `https`, and at most 20 are kept. A running one that has not been heard from for 30 minutes is dropped.

### Usage limits

Off until the user turns it on in Settings, because it changes their status line command.

- Claude Code tells the limits to the `statusLine` command and to nothing else (documentation, and live with 2.1.354). Brow wraps that command: it hands a copy of the input to `BrowAgentHook --limits` in the background and then runs the user's command with the same input. Output and exit code stay the same, also when Brow is missing or hangs. Turning it off, or uninstalling the hooks, restores the command.
- Someone without a status line gets one that prints nothing. Claude Code then no longer shows its "? for shortcuts" hint.
- An account is a configuration folder (`CLAUDE_CONFIG_DIR`). Accounts can share one `settings.json`.
- Sessions report whenever their status line is drawn, with the numbers of their last answer. Within a window a lower number counts only if that session has had a new answer since its last report.
- The session list ends with one line per account. A window that ended shows "has reset" until the next report.
- At 80% and at 95% the closed island says so once per window, without a sound and without opening the panel.
- Only the percentages, reset times, session id, waiting time and configuration folder are sent to Brow, on this Mac.
- Not covered: the spend limit of a Claude apps gateway, and projects that set a status line of their own.

## 6. Constraints

- `ClaudeCodeStore` keeps the connection to the waiting hook; `SessionState` stays a pure reducer.
- New hook entries are written to `~/.claude/settings.json` only when the user presses Update. Until then everything that worked keeps working.
- The hook stays fail-open, and tool output is never sent to Brow.
- No new dependency. Builds with Xcode 16.

## 7. Approaches considered

| Question | Chosen | Instead of |
|---|---|---|
| Noticing an answer given in the terminal | Closed connection plus a matching `PostToolUse` | A shorter timer, which hides requests that are still open; reading the transcript, whose format is not stable |
| Closing the request/mirror gap | One identity through both | Moving the queue into the reducer: larger change, same result |
| Live state | Hooks | Polling `claude agents --json`, which starts a process per account |
| Replying | Typing into the pane | A blocking `Stop` hook, which would hold every turn open |
| Reading the limits | A copy of the status line's input | Asking Anthropic's API with Claude Code's own token, which is not Brow's to use |
| Integrations | Command line tool over the existing port | URL scheme (any web page can open one), XPC, plugins |

## 8. Plan

Each step starts with a failing test and ends with the suite green under the isolated test host.

1. Identity and queue: `PendingAsk` in `AgentSession`, reducer, store, bridge, cards, shortcuts.
2. Leaving on its own: disconnect, matching tool result, end of turn. Remove the timer.
3. Event decoding and mapping for the new hooks; tasks, subagents, background work, errors.
4. Installer: new entries, `async`, long timeout, "Update" state.
5. Request preview and diff; scoped suggestions; deny with a sentence.
6. Attention: pointer display, quiet finish, session in front, sounds.
7. Reply.
8. Marquee as a layer; measure CPU.
9. Bridge hardening, `/activity`, `brow`.
10. Settings copy, README, review, full verification.
