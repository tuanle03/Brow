# Dock Scene Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** An optional scene behind the macOS Dock: two dinosaurs, a race car and a road that opens over magnified icons.

**Architecture:** `DockTracker` reads the Dock through Accessibility. `DockSceneController` owns a click-through window one level below the Dock and decides between hidden, still and moving. `DockSceneView` draws; where things are and what the dinosaurs do is plain value code without a window, so it can be tested.

**Tech Stack:** Swift 5, AppKit, Core Animation, Core Graphics, Defaults, XCTest. No new dependency.

**Spec:** `docs/superpowers/specs/2027-01-01-dock-scene-design.md`

**Starting point:** the trial in `build/trial/src` (not in git). Port its numbers and drawings unchanged unless this plan says otherwise; its look and movement are approved. Rewrite its dense lines to read like the rest of Brow.

## Global Constraints

- macOS 14+. The Dock is only read, never changed.
- Off by default. No window, timer, display link or event monitor exists while it is off.
- No names, logos or pictures of AO Racing, Porsche, Rexy or Roxy, and no number on the car. No code from Dock Studio.
- Moving: at most 15 % of one core. Hidden or still: no more than Brow uses today.
- The trial's `Shape`, `Spring`, `Brush`, `Walk` and `noise` get the names below: in Brow, `Shape` and `Spring` would hide SwiftUI's.
- Project files are registered with a script in `tools/xcodeproj`, never by editing `project.pbxproj`.
- **Running tests:** `xcodebuild build-for-testing`, give the built test host the bundle ID `tuanle03.BrowTestHost`, sign it again ad hoc with its entitlements, put the ID in a copy of the `.xctestrun`, `test-without-building`, then `defaults delete tuanle03.BrowTestHost`. Never under `tuanle03.Brow`, and never launch a development build outside the tests.

## Review Focus

- The Dock restarts, or Accessibility is taken away, while the scene shows: the window goes, and comes back when the Dock can be read again. `testUnreadableDockHidesTheScene`, `testSceneReturnsAfterTheDockRestarts`
- Accessibility is granted after the switch was turned on: the scene starts without a restart of Brow. `testStartsWhenPermissionArrives`
- A Dock with three icons: nothing crashes and the dinosaurs do not stand in each other. `testNarrowDockKeepsThemApart`
- The switch is turned off in the middle of a scene: the window and everything that wakes Brow go at once. `testSwitchingOffLeavesNothingRunning`
- An app opens while an always visible Dock shows the still picture: the road grows with the Dock. `testStillPictureFollowsTheDock`

---

### Task 1: Ground and mode

**Files:** Create `Brow/Managers/DockScene/DockGround.swift`, `Brow/Managers/DockScene/DockSceneMode.swift`, `tools/xcodeproj/add_dock_scene_files.rb`; test `BrowTests/DockGroundTests.swift`

**Produces:**
- `struct DockState: Equatable { var bar: CGRect; var items: [CGRect] }`, Cocoa coordinates
- `struct DockGround { init(from: Double, to: Double, dock: DockState, rest: Double); func height(at: Double) -> Double; func slope(at: Double) -> Double; var peak: Double; static func iconTop(_ item: CGRect, in bar: CGRect) -> Double }`
- `enum DockSceneMode { case hidden, still, moving; static func decide(dock: DockState?, isOnScreen: Bool, pointerOnDock: Bool, scenePlaying: Bool, reduceMotion: Bool, lowPower: Bool) -> DockSceneMode }`

- [ ] Write the failing tests. Icons as measured: slots 64 wide at rest, up to 131 magnified, in a bar 80 high.
  - `testFlatWhenNothingIsMagnified`: `peak == 0`
  - `testGroundClearsEveryIcon`: pointer over each of 12 icons in turn; over the middle 70 % of every icon `rest + height(at: x) >= iconTop`
  - `testEndsStayDown`: `height` is 0 at both ends, also with the first icon magnified
  - `testModes`: no Dock or off screen gives `.hidden`; pointer on the Dock gives `.moving`; pointer away gives `.still`, but `.moving` while a scene plays; Reduce Motion or Low Power gives `.still` in every visible case
- [ ] Register the files, run, see them fail. Port `Ground.swift`, write `decide`, run, see them pass.
- [ ] Commit `feat(dock): ground that rises over magnified icons`

### Task 2: How they move

**Files:** Create `DinoWalk.swift` (`DinoSpring`, `DinoWalk`), `Dino.swift` (`DinoPose`, `DinoWorld`, `Dino`), `DinoPair.swift` in `Brow/Managers/DockScene/`; test `BrowTests/DinoTests.swift`

**Produces:**
- `struct DinoWalk { init(from: Double, distance: Double, direction: Double, rear: Int, pace: Pace); func body(at: Double) -> Double; func foot(_ index: Int, at: Double) -> (x: Double, lift: Double, angle: Double); var target: Double; var end: Double }`, `Pace { stroll, trot, run }`
- `struct DinoPose` as in the trial, plus `static let standing`
- `DinoWorld { height, slope, range, car, pointer, label, mate, watchMate, pointerMoves }`
- `final class DinoPair { left, right: Dino; effects: [Effect]; playing: Scene?; func wake(at:home:reach:firstScene:world:); func update(at:elapsed:outer:world:) -> [DinoPose]; func click(at ground: Double, time: Double); func play(_:at:) }`, `Scene { nuzzle, contest, tag, hops }`

- [ ] Write the failing tests, stepping time by 1/60 s:
  - `testPlantedFootStaysPut`: every pace, distances 7 to 170; a foot with no lift moves less than 0.001
  - `testWalkEndsWhereItShould`: `abs(body(at: end) - (start + distance)) < 0.001` for distances from 8
  - `testLegsNeverStretch`: two minutes with ground rising 42 units under a wandering pointer; hip to ankle at most 0.971 of the leg
  - `testFourScenesTakeTurnsAndEnd`: 40 visits of 5 to 20 s with car, pointer and clicks; every scene is played and none lasts longer than 15 s
  - `testNarrowDockKeepsThemApart`: `reach` from 40 to 120; no crash, no scene, and left stays left of right
  - `testClickMakesTheNearestOneJump`, `testClickDuringASceneDoesNothing`
  - `testTheyStandStillWhileThePointerMoves`, `testTheyStepAsideFromALabel`: after 0.45 s under the label they leave it
- [ ] Run, see them fail. Port `Dino.swift` and `Pair.swift`. New: with `reach` below 150 units no scene starts and each keeps to its own half; the meeting point of a scene is never further than `reach - 50` from the middle. Run, see them pass.
- [ ] Commit `feat(dock): two dinosaurs that walk, react and play together`

### Task 3: Drawing

**Files:** Create `DockSceneArt.swift` (`SceneBrush`, `ScenePath`, car, trees, hills, road, effects), `DinoArt.swift`, `DockSceneView.swift` in `Brow/Managers/DockScene/`; test `BrowTests/DockSceneViewTests.swift`

**Consumes:** everything from Tasks 1 and 2

**Produces:** `final class DockSceneView: NSView { static let headroom: CGFloat; func update(_ dock: DockState, pointer: CGFloat?, time: Double, sinceShown: Double); func drawStill(_ dock: DockState); func click(at x: CGFloat); var isPlaying: Bool; private(set) var frameBuilds: Int }`

- [ ] Write the failing tests:
  - `testStillPictureShowsBothDinosaurs`: render to a bitmap; green pixels left of the middle, pink right of it, above the road
  - `testRoadIsOnlyRebuiltWhenTheDockChanges`: 60 updates with the same `DockState` leave `frameBuilds` at 1; a wider Dock makes it 2
  - `testStillPictureFollowsTheDock`: `drawStill` with a wider bar makes the road layer wider
- [ ] Run, see them fail. Port the art and the view. Different from the trial: no number on the car; the dinosaurs are redrawn in turns, one per frame, while their position still changes every frame; road, gums and teeth are rebuilt only when `DockState` changes.
- [ ] Run, see them pass. Render the four scenes, the car passing and a magnified icon at the left end, the middle and the right end to images, and look at each.
- [ ] Commit `feat(dock): draw the scene`

### Task 4: Window, permission and setting

**Files:** Create `DockTracker.swift`, `DockSceneController.swift` in `Brow/Managers/DockScene/`; modify `Brow/models/Constants.swift`, `Brow/BrowApp.swift` (beside `DeviceBatteryCenter.shared.start()` and in `applicationWillTerminate`), `Brow/components/Settings/SettingsView.swift` (`Appearance`, after "General"); test `BrowTests/DockSceneControllerTests.swift`

**Produces:**
- `protocol DockReading { func read(items: Bool) -> DockState? }`, implemented by `DockTracker`
- key `showDockScene`, default `false`
- `@MainActor final class DockSceneController: ObservableObject { static let shared; init(reader: DockReading, isTrusted: @escaping () -> Bool); func start(); func stop(); @Published private(set) var problem: Problem?; private(set) var mode: DockSceneMode; var isIdle: Bool }`, `Problem { needsAccessibility, dockOnTheSide }`. `isIdle` is true when there is no window, timer, display link or monitor.

- [ ] Write the failing tests with a fake reader: `testUnreadableDockHidesTheScene`, `testSceneReturnsAfterTheDockRestarts`, `testStartsWhenPermissionArrives` (on `.accessibilityAuthorizationChanged`), `testSwitchingOffLeavesNothingRunning` (`isIdle`), `testDockOnTheSideIsReported`, `testWindowLetsClicksThrough` (`ignoresMouseEvents`, level one below `.dockWindow`)
- [ ] Run, see them fail. Port `DockTracker.swift` and the window code of `main.swift` and make them pass.
  - Window: `.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary`; `sharingType` follows `hideFromScreenRecording` as in `BrowSkyLightWindow`; not an accessibility element.
  - Waking: a global mouse monitor for the bottom 6 points of a screen and a check every 0.5 s. In `.still` the check redraws only if the Dock changed.
  - Icons are read only while the pointer is on the Dock.
- [ ] Settings section "Dock": toggle "Show a scene behind the Dock"; footer "Two dinosaurs and a race car on a road that opens over the icons. Your Dock itself is not changed." Without the permission: "Brow needs Accessibility access to see where the Dock is." and the button "Open Accessibility Settings" as in the HUD tab. Dock on the side: "The scene needs the Dock at the bottom of the screen."
- [ ] Commit `feat(dock): show the scene behind the Dock when it is switched on`

### Task 5: Prove it

- [ ] All tests pass with empty settings.
- [ ] Measure a whole frame with the steps of the trial's `bench.sh`; the trial needed 2.6 ms.
- [ ] Put the finished sources in the trial app and let the user try it on the real Dock. Read the CPU time from its log: at most 15 % of one core while moving, under 1 % hidden.
- [ ] In the trial app: the second display, a full-screen app, Mission Control, Stage Manager.
- [ ] Add a line under "Highlights beyond upstream" in `README.md`.
- [ ] Needs the user: the installed release reads the Dock with the Accessibility permission of Brow. Each new version loses that permission until Brow is removed and added again in System Settings.
