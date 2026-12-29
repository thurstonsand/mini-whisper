---
name: authoring-ui-tests
description: Doctrine for testing MiniWhisper's windows, in-process and on the real desktop. Use before writing or modifying any window or UI test, when reviewing one, when a suite has slowed, when a run beeps, or when a test is flaky.
---

# Testing windows

`docs/test-behaviors.md` lists what the tests hold and which tier holds it. Start there: add or change the behavior's line, then its test.

## Where a new claim goes

The cheapest tier that can see it break:

1. **Store** (`Bench` for one feature, `Desk` for a whole dictation): anything the app decides. Milliseconds, and it runs in parallel.
2. **Window** (`WindowTests`, through `SceneWindow`): what a view says, how keys and focus move through it, how it lays out. It draws the real view in an offscreen window inside the test host, so it takes neither the screen nor the keyboard. Tenths of a second.
3. **Real** (`RealWindowUITests`): only what macOS itself supplies — the menu bar tracking a menu, the pointer, held modifiers, context menus, the shared clipboard, and painted pixels. Five to seventeen seconds, and nobody can use the Mac meanwhile.

## Window tests

- Open a scene with `SceneWindow.settings(.scene)`, `.onboarding(.scene)`, and so on. Scenes come from `AgentDriveabilityScene`; add one there when no existing scene starts where the claim does.
- Claims go through `expect`, which polls until they hold. Its limit counts turns of the main actor, not seconds, because every test shares that actor; a wall-clock deadline fails whenever a neighbor is slow.
- `press`, `type`, and `command` send keys through the app's own key monitors and responder chain. Each waits for a frame, because SwiftUI moves focus and redraws a frame after the key that asked.
- Pressing a control goes through its accessibility action. Synthesized clicks do nothing to a SwiftUI button or gesture in an offscreen window, so ⌥-click, drag, and press-and-hold belong to the real tier.
- When a field appears in place of the focused one, an offscreen window sometimes leaves nothing focused, where the real desktop kept focus 100 times in 100. Claim that focus in the real tier.
- `expect(manifest:)` says everything a page holds in one string. Use it once per page or pane, and `expect([id: value])` for the rest.
- `WindowTests` is serialized: windows share one process's focus. Keep decisions out of it, or the whole suite pays.

## Real-window tests

Every operation crosses a process boundary: about 3 s for a launch and quit, 150 ms for an event, 70 ms for a property read.

- Poll, never wait. `waitForExistence` and the expectations built on predicates look again only once a second. Use `poll`.
- Batch keystrokes into one `typeText`; split only where a claim lands between keys.
- One Escape dismisses the whole status menu. A second one lands nowhere and beeps.
- Custom menu views outlive the closed menu in the accessibility tree, so “closed” means no longer hittable.
- `Quiescence` removes XCTest's idle wait after each event, and `launch` fails loudly if an Xcode update renames what it replaces.

## Verify before finishing

1. `mise run test`, and `mise run test:windows <Suite>` for the surface the change touched.
2. `mise run test:ui` when the change touches something in the real tier. Read the profiler report it ends with; `scripts/profile_uitest_bundle .build/uitest.xcresult --activities <TEST_ID>` drills into one test.
3. **Zero beeps.** The report pins each to its activity. A beep is an unhandled event, so it is a test defect or an app bug. One of them was Escape going unhandled on the storage popover.
4. Break the code on purpose and watch the new test fail.

## Dead ends

Tried, measured, closed. Re-litigate only with new evidence.

- **Parallel XCUITest**: Xcode serializes macOS UI tests onto the one screen; 524 s against 493 s serial.
- **CGEvent typing**, or opening the status menu with a CGEvent click: the runner has no Accessibility grant, so keys vanish, and the click posts before the item is listening.
- **Swift Testing in the UI target**: Xcode refuses it (swift-testing #516). The app-hosted window tests do use it.
- **Sharing one launch across XCUITest methods**: no way to reset between them.
