# Display Brightness Fallback Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Brightness keys work on every external display, and Settings show how.

**Architecture:** `ExternalDisplay` holds the per-display state machine (method, fallback, verdict). `DisplayControlRouter` turns a level into hardware writes or dimming. `DisplayControlCenter` owns timing, the DDC queue, gamma and overlay.

**Tech Stack:** Swift 5, AppKit, SwiftUI, Defaults, XCTest.

**Spec:** `docs/superpowers/specs/2026-12-23-display-brightness-design.md`

## Global Constraints

- macOS 14+. DDC only on `ddcQueue`, state only on the main actor.
- Check delay 0.3 s, two ignored checks, three failed writes, probe every 300 s, floor 0.2.
- Tests run under their own bundle ID, never the installed app's.

## Review Focus

- A monitor stuck at 50 asked for 53 must not count as confirmed: `testAStepTooSmallToTellIsInconclusive`.
- A monitor that rounds to steps of 10 must count as confirmed: `testRoundedValueCounts`.
- Pressing up on an unresponsive monitor must not exceed full: `testFallingBackAfterBrightnessUpStaysAtFull`.
- Volume must survive a brightness fallback: `testVolumeStillUsesDDCWhenOnlyBrightnessIsIgnored`.
- Forced DDC must never fall back: `testForcedDDCNeverFallsBack`.

---

### Task 1: Defects

**Files:** `DisplayKeyBindings.swift`, `MediaKeyInterceptor.swift`, `BrowViewCoordinator.swift`, `XPCHelperClient.swift`

- [x] The guard's observer compares raw names and disables only the changed name. Proof: all tests pass with empty settings; before, three crash.
- [x] `accessibilityAuthorizationChanged` with `granted == false` stops the tap and display control.
- [x] `com.apple.accessibility.api` triggers a recheck at 0, 0.3 and 1 s.
- [x] A disabled tap is re-enabled only while `AXIsProcessTrusted()`.

### Task 2: State machine

**Files:** `ExternalDisplay.swift`, `Constants.swift`, `DisplayControlRouterTests.swift`

**Produces:** `BrightnessMethod { auto, ddc, software }`, `DDCVerdict.judge(requested:before:after:)`, `ExternalDisplay.usesHardwareBrightness`, `.level`, `.fallback`, `recordWriteResult(_:) -> Bool`, `recordCheck(_:) -> CheckOutcome`

### Task 3: Router

**Files:** `DisplayControlRouter.swift`, `DisplayControlRouterTests.swift`

**Produces:** `setBrightness(_:on:showHUD:)`, `enterSoftware(_:showHUD:)`, `leaveSoftware(_:)`; environment `applyDimming(factor:to:)` replaces `applyGamma`

### Task 4: Gamma result, overlay, timing

**Files:** `GammaDimmer.swift`, `DimmingOverlay.swift` (new), `DisplayRegistry.swift` (`isVirtual`), `DisplayControlCenter.swift`

### Task 5: Settings

**Files:** `SettingsView.swift`

### Task 6: Prove it on the real monitor

- [x] Real channel: change by one step, judge, restore.
- [x] Overlay and gamma on the real display, then restored.
