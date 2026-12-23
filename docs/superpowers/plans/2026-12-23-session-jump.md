# Session Jump Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Clicking a session in the notch focuses its exact iTerm2/Terminal tab or tmux pane.

**Architecture:** The hook reports raw identifiers (bundle id, tty, tmux socket and pane). The mapper
turns them into a validated `JumpTarget` on every event. At click time `TmuxLocator` resolves pane to
client tty and `TerminalJumpService` focuses that tty through AppleScript.

**Tech Stack:** Swift 5, SwiftUI, AppKit, `NSAppleScript`, tmux CLI, XCTest.

**Spec:** `docs/superpowers/specs/2026-12-23-session-jump-design.md`

## Global Constraints

- macOS 14+, Apple Silicon and Intel. No new packages.
- `Brow/components/AI`, `BrowAgentHook` and `BrowTests` are classic groups: register new files with a
  script in `tools/xcodeproj/`, never by hand.
- Hook-supplied values pass the shape checks in spec §4 before reaching `osascript` or `tmux`.
- Run tests with `xcodebuild test -scheme Brow -destination 'platform=macOS' -only-testing:BrowTests`.

## Review Focus

- A `Stop` as the first event of an unknown session must not create a session (Task 2).
- `SessionStart` with source `compact` or `resume` must keep the title from the first prompt (Task 2).
- Stale `TERM_SESSION_ID` inherited by a tmux server must not send the user to the wrong tab (Task 2).
- One pane linked into an attached and a detached tmux session must use the attached one (Task 3).
- A hostile tty or pane string must not reach AppleScript (Task 2).

### Task 1: Test runs do not boot the app

**Files:** Modify `Brow/BrowApp.swift`.

- [ ] Add `enum AppRuntime { static let isRunningTests: Bool }` (environment has
      `XCTestConfigurationFilePath`). Skip the bridge, the updater start and
      `applicationDidFinishLaunching` when it is true.
- [ ] Run the whole suite: passes, and no second notch appears. Commit.

### Task 2: Identify the terminal

**Files:** Modify `BrowAgentHook/HookRuntimeContext.swift`, `Core/JumpTarget.swift`,
`Core/ClaudeEventMapping.swift`, `Core/SessionState.swift`, `ClaudeCodeBridge.swift` (DTO),
`ClaudeCodeHookInstaller.swift`, `BrowApp.swift`. Test `BrowTests/JumpTargetTests.swift`.

**Interfaces — produces:**
- DTO and hook context gain `bundleID`, `tmuxSocket`, `tmuxPane` (all `String?`).
- `JumpTarget.bundleID(terminalProgram: String?, bundleID: String?) -> String` (`""` when unknown).
- `JumpTarget.init?(context: AgentBridgeEnvelope.HookRuntimeContextDTO, cwd: String?)`.
- `ManagedHookBinary.refreshIfInstalled()`.

- [ ] Tests: `iTerm.app` → `com.googlecode.iterm2`; `Apple_Terminal` → `com.apple.Terminal`; the
      explicit bundle id wins; `w1t1p0:<UUID>` → `<UUID>`; inside tmux the session id is dropped and
      `tmuxTarget == "%221"`; `"/dev/ttys001\" & (do shell script"` and pane `%1;x` are rejected.
- [ ] Tests: prompt, permission and stop events refresh the target; a stop for an unknown session
      creates nothing; the first prompt survives later prompts and a `compact` start.
- [ ] Hook: tty from the controlling terminal of the process or its nearest ancestor that has one.
- [ ] Implement, run, commit.

### Task 3: Resolve and focus

**Files:** Create `Services/TmuxLocator.swift`, `Core/ProcessTree.swift`; rewrite
`Services/TerminalJumpService.swift`. Test `BrowTests/TmuxLocatorTests.swift`.

**Interfaces — produces:**
- `TmuxLocator.locate(pane:) -> Location`, `Location = .attached(session, window, clientTTY, clientPID) | .detached | .missing`.
- `TmuxLocator.select(pane:window:)`, `TmuxLocator.attachCommand(pane:) -> String`.
- `TerminalJumpService.jump(to: AgentSession) async -> Bool`.

- [ ] Tests with a fake runner: attached, detached, missing, most recent client wins, linked pane
      prefers the attached session.
- [ ] Implement, run, commit.

### Task 4: UI

**Files:** Modify `AgentSession+Presentation.swift`, `SessionRowView.swift`, `IslandSurfaceView.swift`,
`AIAppModel.swift`, `ContentView.swift`; delete `ClaudeCodeStore.surfaceLocalNotice`.

**Interfaces — produces:** `AgentSession.rowTitle`, `AgentSession.rowSubtitle`, `AIAppModel.notice`,
`AIAppModel.showNotice(_:)`.

- [ ] Tests for `rowTitle` and `rowSubtitle`: with no prompt, one prompt, a later prompt, attention.
- [ ] Implement row, card header, notice, close on success. Run, render the views, commit.

### Task 5: Prove it end to end

- [ ] Drive the built hook binary inside a private tmux server and check the posted JSON.
- [ ] Drive `TerminalJumpService` against that private server: detached, attached, pane closed.
