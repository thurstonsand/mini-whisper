# Development

## Running the app

```sh
mise trust && mise bootstrap
```

### Day to day

```sh
mise run build          # Build the app
mise run test           # Run app unit tests (headless)
mise run test:windows   # Drive every window offscreen; name a suite to run one (test:windows Onboarding)
mise run test:ui        # The few tests only a real desktop can hold — takes over the screen
mise run test:packages  # Fast package-only tests (prefer this for quick feedback)
mise run lint           # Run the pre-commit formatting, linting, build, and package-test gate
mise run format         # Format code with SwiftFormat
mise run mw             # Build and run MiniWhisper
mise run mw:fresh                 # Reset the dev channel, then build and run
FRESH_MODEL=1 mise run mw:fresh   # Also delete the speech model to exercise its full setup path
mise run reset [dev|nightly|release]  # Reset one channel's TCC grants and setup state
mise run logs                     # run in background; streams and tees to .build/miniwhisper.log
mise run benchmark      # Run deterministic interaction performance budgets
mise run benchmark:live # Build, launch, measure three real capture cycles, and enforce UX budgets
./scripts/capture_menu_screenshot [output.png]  # Screenshot menu dropdown (app must be running)
```

## Channels

Three build configurations produce three separate apps, so all three can be installed at once and none of them can borrow another's permissions or state.

| configuration | app                     | bundle identifier                      | built by              |
| ------------- | ----------------------- | -------------------------------------- | --------------------- |
| Debug         | MiniWhisper Dev.app     | `com.thurstonsand.MiniWhisper.dev`     | `mise run build`      |
| Nightly       | MiniWhisper Nightly.app | `com.thurstonsand.MiniWhisper.nightly` | CI, on push to `main` |
| Release       | MiniWhisper.app         | `com.thurstonsand.MiniWhisper`         | CI, on a `v*` tag     |

Each configuration selects an Icon Composer file in `MiniWhisper/` through `ASSETCATALOG_COMPILER_APPICON_NAME`: `AppIconDev` (amber), `AppIconNightly` (violet), or `AppIcon` (teal). The three icons share identical Polly and prompt layers; only the background fill differs. Keep those layers identical when updating the artwork.

`benchmark:live` requires microphone permission and a downloaded engine model. Quit MiniWhisper before running it. Logs at `.build/{miniwhisper-performance.log,miniwhisper-performance-app.log}`.

On a Mac without a usable microphone, such as one with its lid closed, real dictations can be driven through the BlackHole 2ch loopback when it is installed (`brew install --cask blackhole-2ch`, then restart `coreaudiod`): pick BlackHole 2ch as the microphone in Settings and speak with `say -a BlackHole "…"`.

## Architecture

- `MiniWhisper/` — SwiftUI app target (thin shell, NSStatusItem menu, TCA features and clients)
- `Packages/AudioCapture` — AVAudioEngine mic capture, input-device selection and observation, canonical whole-utterance accumulation, level metering
- `Packages/ASREngine` — the gate, the local engines (Parakeet via FluidAudio, Cohere Transcribe 2 via pinned `transcribe.cpp` xcframework) and hosted engine (Scribe), vocabulary boost and corrections
- `Packages/ModelLibrary` — pinned model assets: per-asset resumable download, validation, provenance, and deletion
- `Packages/LocalCleanup` — S1-mini in process through the pinned llama.cpp xcframework
- `Packages/SpeechDictionary` — the `dictionary.json` entry model and codec
- `Packages/FieldContext` — focused-field capture payload, fallback taxonomy, the transcript join rules, and Expanded context's screen-text model and budget
- `Packages/TranscriptCleanup` — the OpenAI-compatible client
- `Packages/HotkeyListener` — event pipeline routing action-bound bindings and the chord recorder
- `Packages/History` — history log model, retention policy, and the audio vault
- `Packages/Metrics` — the per-dictation `metrics.jsonl` record, its text-shape measures, and the export with or without transcripts
- `Packages/AppSettings` — the `settings.json` model and store, the profile lineup, aggregating settings from the feature packages

Design principle: the app target is a thin shell; business logic lives in packages. Features (`@Reducer`) orchestrate, clients (`@DependencyClient`) wrap system boundaries, pure decision logic gets plain unit tests in its package.

## Accessibility contract

[docs/test-behaviors.md](docs/test-behaviors.md) lists what the tests hold and where. `mise run test:windows` puts the app's real views in offscreen windows inside the test host and drives them by key and accessibility action; it needs neither the screen nor focus, so run the suite for whichever surface you changed while you work, and all of them before you push: CI does not run them, and shared code breaks windows you were not looking at. `mise run test:ui` holds only what macOS itself supplies (the menu bar, the pointer, the clipboard, painted focus) and commandeers the screen, so run it as an end-to-end pass when concluding a unit of work. Neither is part of `mise run test` or the lint gate. Both select deterministic production surfaces with `MINIWHISPER_AGENT_SCENE`; the supported scene catalogue and state mutations live in `AgentDriveabilityScene.swift` and `AgentDriveabilitySceneDriver.swift`. This is an internal test seam, not a demo mode, and Release builds fail fast if the variable is set.
