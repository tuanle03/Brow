# Jump to the Exact Session — Design Spec

**Date:** 2026-12-23
**Status:** Approved

## 1. Goal

Clicking an AI session in the notch opens *that* session: the exact iTerm2 or Terminal tab, or the
exact tmux pane, not just the terminal app. Daily use is 1 session in a plain iTerm2 tab and 11 in
tmux panes, so tmux is the main case.

### Why it does not work today

| Piece | Today | Gap |
|---|---|---|
| `BrowAgentHook` | Sends `TERM_PROGRAM` | `iTerm.app` never equals the app name `iTerm2`; inside tmux the value is `tmux` |
| `BrowAgentHook` | `ttyname(STDERR)` | Claude Code pipes stderr, so the tty is always missing |
| `ClaudeEventMapping` | Builds the jump target on `SessionStart` only | Sessions Brow meets mid-flight never get one |
| `TerminalJumpService` | Activates an app | Cannot select a window, tab, or pane |
| Failure notice | Stored in `transientNotification` | No view renders it |
| `ManagedHookBinary` | Copies the hook only when the user clicks Install | An app update never updates the hook |

## 2. Behaviour

1. **tmux, attached:** select the pane's window and pane, then bring forward the terminal tab that
   shows it. With several clients attached, use the most recently active one.
2. **tmux, detached:** open a new iTerm2 tab (Terminal if iTerm2 is not installed) attached to the pane.
3. **iTerm2:** select the session by its id, else by tty.
4. **Terminal:** select the tab by tty.
5. **Any other app:** bring the app forward.
6. **Failure:** show the reason inside the panel for 6 seconds. Never fail silently.
7. **Success:** close the notch.
8. **Row title:** the session's first prompt; the project name moves to the subtitle. Sessions of the
   same project become distinguishable.
9. The approval, question and completion cards show the project name and an "Open terminal" button.

The jump target is refreshed on every hook event, so sessions already running are covered from their
next event on.

## 3. Non-goals

Resuming ended sessions (`claude --resume`), exact panes in Ghostty, WezTerm, Warp or VS Code,
Zellij and screen, remote (SSH) sessions.

## 4. Constraints

- The bridge is a loopback HTTP port that any local process can post to. Values from the hook reach
  `osascript` and `tmux`, so they are validated by shape before use: pane `%<digits>`, tty
  `/dev/tty…`, iTerm2 id a UUID, tmux socket a plain path owned by the current user. The tmux binary
  comes from a fixed list of install locations, never from the hook.
- The first jump makes macOS ask for permission to control iTerm2 or Terminal. A denial produces a
  notice that names the Settings pane.
- `BrowAgentHook` stays fail-open and dependency-free.

## 5. Approaches

| Approach | Trade-off |
|---|---|
| **Resolve at click time from pane id / tty (chosen)** | Always current after panes move or tabs reorder; costs a few short subprocess calls per click |
| Resolve in the hook and send a finished target | Goes stale as soon as a tmux session is attached elsewhere |
| Focus by window title | No permissions beyond Accessibility, but titles are not unique |
