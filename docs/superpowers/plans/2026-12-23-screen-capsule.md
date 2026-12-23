# Screen Capsule Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** A content-hugging capsule on displays without a notch, and music plus AI side by side everywhere.

**Architecture:** `BrowViewModel.islandStyle` picks `.notch` or `.capsule` per screen. `AIAppModel.closedPillContent` resolves lanes instead of one winner. `V8ClosedPill` renders the notch layout, the new `CapsulePill` the other one; `ContentView` still paints the single background, now through `IslandShape`.

**Tech Stack:** Swift 5, SwiftUI, AppKit, Defaults, XCTest.

**Spec:** `docs/superpowers/specs/2026-12-23-screen-capsule-design.md`

## Global Constraints

- macOS 14+. Notch displays keep their current geometry.
- One background and one clip for the island, painted in `ContentView`.
- Tests run under their own bundle ID, never the installed app's.

## Review Focus

- Auto-compact in the middle of a turn must not turn the bars off: `testCompactingKeepsARunningSessionRunning`.
- Compacting a finished session must not raise its "done" card again: `testCompactingAFinishedSessionLeavesItIdle`.
- A multi-line or very long command must stay on one line: `testAttentionTextIsOneLine`.
- A display without a menu bar must still show the capsule: `testStripHeightWithoutMenuBar`.
- The pointer leaving a small capsule must not count as still inside the old 185 pt: `testClosedCapsuleHoverUsesItsRealWidth`.

---

### Task 1: Session state

**Files:** `SessionPhase.swift`, `AgentEvent.swift`, `ClaudeEventMapping.swift`, `SessionState.swift`, `AIAppModel.swift`, `AgentSession+Presentation.swift`, `IslandDesignPalette.swift`; tests `SessionStateTests`, `ClaudeEventMappingTests`, `SessionListDerivationTests`

**Produces:** `SessionPhase.idle`; `SessionStarted.keepsTurn: Bool?`

- [x] `SessionStart` maps to `.idle`; source `compact` sets `keepsTurn`, and the reducer then keeps a `.running` phase.
- [x] Idle sessions: "Idle" section, no completion card, lower priority after five minutes.

### Task 2: Lanes and request text

**Files:** `AIAppModel.swift`, `AgentSession+Presentation.swift`; tests `ClosedPillPrecedenceTests`

**Produces:** `ClosedPillContent { attention(sessionID:), lanes(music:, runningSessions:), mascot, empty }`; `AIAppModel.runningSessions: [AgentSession]`; `AgentSession.attentionText: String`

### Task 3: Style, sizes, shape

**Files:** `IslandShape.swift` (new), `matters.swift`, `BrowViewModel.swift`; tests `OpenIslandSizingTests`

**Produces:** `IslandStyle { notch, capsule }`; `IslandShape(style:topCornerRadius:bottomCornerRadius:openTop:)`; `CapsuleMetrics(stripHeight:)` with `gap`, `height`; `nonNotchStripHeight(mode:custom:menuBar:)`; `BrowViewModel.islandStyle`, `.islandSize`; `islandHoverSize(style:isOpen:nominal:laidOut:)`; `islandContains(_:screen:size:)`

### Task 4: Views

**Files:** `CapsulePill.swift` (new), `V8ClosedPill.swift`, `ContentView.swift`, `BrowHeader.swift`

- [x] Render every state in the spec table to an image, both styles, and look at them.

### Task 5: Prove it

- [x] All tests pass with empty and with seeded settings.
- [x] The capsule sits on the real DELL: width follows content, clicks at the top edge reach it, clicks beside it pass through, panel has four round corners.
- [ ] By hand, in the installed build: hover from the top edge, drag the brightness bar.
