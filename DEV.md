# Development

Use these tasks instead of running the build tools directly; `mise tasks` lists the rest.

```sh
mise run build          # Build MiniWhisper Dev
mise run mw             # Build and run MiniWhisper Dev
mise run test:packages  # Fast package-only tests (prefer this for quick feedback)
mise run test           # Run app unit tests (headless)
mise run test:windows   # Drive every window offscreen; name a suite to run one (test:windows Onboarding)
mise run test:ui        # The few tests only a real desktop can hold — takes over the screen
mise run lint           # Run the pre-commit formatting, linting, build, and package-test gate
mise run format         # Format Swift code and Markdown
```

Run the `test:windows` suite for whichever surface you changed while you work, and all of them before you push: CI does not run them, and shared code breaks windows you were not looking at. Run `test:ui` as an end-to-end pass when concluding a unit of work. [docs/test-behaviors.md](docs/test-behaviors.md) lists what the tests hold and where.

Before driving a real dictation or running `benchmark:live`, read [docs/live-dictation.md](docs/live-dictation.md); it covers Macs without a usable microphone. Before changing an app icon, read [docs/app-icons.md](docs/app-icons.md).

## Architecture

The app target, `MiniWhisper/`, is a thin shell; business logic lives in `Packages/`. Features (`@Reducer`) orchestrate, clients (`@DependencyClient`) wrap system boundaries, pure decision logic gets plain unit tests in its package.

Debug, Nightly, and Release build three separate apps that install side by side and share no permissions or state. `mise run build` makes Dev, a push to `main` makes Nightly, and a `v*` tag makes Release.
