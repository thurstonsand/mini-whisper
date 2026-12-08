# Profiles

## Status

Accepted

## Decision Summary

A **profile** is a whole dictation stack (engine, vocabulary strategy, cleanup leg, credentials, and the models it needs on disk), and exactly one is active. v1 ships five: four compiled-in factory profiles and Custom. Choosing one is the first thing onboarding asks, on the welcome page, so its download can start on the first click. The tradeoff is breadth for v1: two of the five bring capabilities the app does not have today, a hosted engine and a local cleanup model. That is accepted because the user wants the whole lineup comparable from day one, and because each profile lands as its own phase on a shared core.

## Problem Statement / Background

Cleanup today is one slot: one endpoint, one key, one model, configured by hand in the Cleanup pane. Switching providers means re-entering credentials the app already knew, a listing that dies with the process makes a configured endpoint read as Custom after relaunch, and the corpus has shown that the right vocabulary strategy depends on the cleanup model: the recognition sidecar is a net loss when an LLM reads the DICTIONARY block, and the entire vocabulary story when nothing does. Those are properties of a stack, not of an endpoint.

[Ticket 47](../wayfinding/finishing-mini-whisper/tickets/47-cleanup-endpoint-profiles.md) and [ticket 39](../wayfinding/finishing-mini-whisper/tickets/39-recommended-cleanup-providers.md) were grilled together on 2026-08-21 and settled what a profile is. The [corpus](../wayfinding/finishing-mini-whisper/assets/43-dictation-corpus/results/profiles-recommendation.md) chose the stacks. The [mock-up](../../spikes/profiles-mockup/README.md) ([ticket 49](../wayfinding/finishing-mini-whisper/tickets/49-profiles-ui-mockup.md)) settled the surfaces. On 2026-10-21 the user widened v1 from two profiles to all five, moved the factory profile to Haiku 5.5, chose cards, and made downloads independent of the profile choice.

## Goals

- One active profile drives every dictation: which engine hears it, where the vocabulary goes, and what cleans it.
- Switching profiles is immediate and never produces a broken dictation.
- Credentials are entered once per provider and survive switching away and back.
- Every model on disk is visible with its size and can be deleted; downloads never block each other or the profile choice.
- The first-run choice starts the right download on the first click.

## Non-Goals

- User-created profiles beyond Custom. The lineup is compiled in.
- A tuned prompt per profile. Every prompt-bearing profile ships the one built-in prompt, tuned for Haiku 5.5 ([ticket 48](../wayfinding/finishing-mini-whisper/tickets/48-prompt-eval-automation.md) round 6). Per-profile prompts come later, evidence first.
- Consent rules for changing a factory definition in a later release (deferred to [ticket 15](../wayfinding/finishing-mini-whisper/tickets/15-second-engine.md)).
- Backwards compatibility. The new settings schema is the only one the code reads; an old `settings.json` is deleted by hand. The one exception is [Haiku's retirement](#exposed-shape), which existing users are asked about.

## Exposed Shape

**The lineup.** Factory definitions are compiled in and static:

| id         | name            | engine                                      | vocabulary                          | cleanup                                                                   | credentials             | models                  |
| ---------- | --------------- | ------------------------------------------- | ----------------------------------- | ------------------------------------------------------------------------- | ----------------------- | ----------------------- |
| `everyday` | Everyday        | Parakeet TDT v2                             | DICTIONARY block                    | `gemini-4-hydrogen` at Google's OpenAI-compatible endpoint, reasoning off | Google                  | gate, Parakeet          |
| `offline`  | Offline         | Parakeet TDT v2                             | recognition sidecar                 | s1-mini on this Mac                                                       | none                    | gate, Parakeet, s1-mini |
| `accurate` | Most accurate   | Cohere Transcribe 2                         | DICTIONARY block                    | `gemini-4-hydrogen` at Google's OpenAI-compatible endpoint, reasoning off | Google                  | gate, Cohere            |
| `cerebras` | Fastest cleanup | Parakeet TDT v2                             | DICTIONARY block                    | `qwen-3.8-27b` at `https://api.cerebras.ai/v1`, reasoning `low`           | Cerebras                | gate, Parakeet          |
| `custom`   | Custom          | user's choice (Parakeet, Cohere, or Scribe) | user's choice (hidden under Cohere) | any OpenAI-compatible endpoint, optional                                  | resolved from endpoints | gate + engine's model   |

No factory profile sends audio off the Mac.

`everyday` is the default selection. A factory profile's endpoint and model can each be overridden; overrides survive switching away, and each field's reset icon returns that field alone to the factory value. Each profile that cleans through an endpoint also has a reasoning effort, sent as `reasoning_effort` (Off reaches Anthropic as `thinking: {"type": "disabled"}`, the only control its compatibility layer reads); "Model decides" sends nothing. Anthropic's endpoint is offered only "Model decides" and Off. It is a write-through pop-up below the endpoint facts, stored per profile only while it differs from the profile's own: Cerebras' `low`, and Everyday's and Most accurate's Off, while each runs its factory model, "Model decides" everywhere else, including a model the user picked. Expanded context is per profile the same way: a write-through pop-up of Off, Text, and Screenshot under Reasoning, Text by default and stored only where the user chose otherwise. Without Screen Recording every profile reads nothing, so the row shows Off with Text, still marked the default, greyed beside Screenshot, and choosing stores nothing; the grant brings back Text, or the profile's own choice. An info button beside the label explains the modes. Text and Screenshot both need Screen Recording, though Text could read some windows without it, so the mode works everywhere or not at all: without the grant the menu keeps both greyed with a warning, nothing is read, and the row adds "Allow Screen Recording…", which asks macOS or opens System Settings at Screen Recording; the pane rereads the grant whenever the app returns to the front. The grant is read through ScreenCaptureKit, which sees it at once, so System Settings' "Quit & Reopen" is never needed, though choosing it is harmless; `CGPreflightScreenCaptureAccess` would report it only after a relaunch. Onboarding offers the same grant as an optional third row on its permissions page: once Microphone and Accessibility are granted the page waits on Continue instead of moving on, and the Screen Recording grant moves it on like the others.

**Haiku's retirement.** Everyday cleaned with `claude-haiku-5-5` on Anthropic until Hydrogen replaced it, and that profile's id was `haiku`. A file that still names `haiku` active is read as Everyday plus a pending `retirement` holding the endpoint, model, and reasoning the user ran Haiku with; its other `haiku` keys are dropped. When startup finds the user past onboarding, it opens the Profiles pane on an alert; a user still in onboarding answers it there, by the profile they finish with. Because keys are now app-wide, `profile.haiku.anthropic` migrates to `credential.anthropic` during Keychain migration and neither choice moves a Keychain item. "Switch to Gemini" / "Add a Google Key" keeps Everyday on Hydrogen (jumping to Models if no Google key is stored); "Keep Claude Haiku" writes that setup into Custom with cleanup on, the sidecar off, and Expanded context on Screenshot, asks for Screen Recording, and activates Custom. The alert says when keeping Haiku replaces a Custom the user had set up. The question persists in the file until it is answered.

**Scribe's retirement from Most accurate.** Most accurate heard through ElevenLabs Scribe v2 until local Cohere Transcribe 2 replaced it. When startup's one-time Keychain migration finds legacy `profile.accurate.elevenlabs` while `active == accurate`, it records a pending Scribe `retirement` (carrying any legacy `scribeOverride`) and opens the Profiles pane on "Most accurate now runs on this Mac". "Download Cohere Transcribe 2" (default) stays on Most accurate and starts the 1.4 GB download; "Keep ElevenLabs Scribe" moves Scribe (and its override) into Custom with Google/`gemini-4-hydrogen` cleanup, reasoning Off, vocabulary boosting (`keyterms`) on, and Most accurate's Expanded context carried over, then activates Custom. Users not active on Most accurate get no alert: their ElevenLabs key simply becomes the app-wide `credential.elevenlabs` key.

**Settings.** `settings.json` gains a `profiles` object and loses `cleanup` and `improveRecognition`:

```json
"profiles": {
  "active": "everyday",
  "overrides": { "cerebras": { "model": "llama-4-scout" } },
  "custom": { "cleanupEnabled": true, "endpoint": "https://gateway.internal/v1", "model": "gpt-oss-120b", "boostsVocabulary": false },
  "reasoning": { "cerebras": "high" },
  "screenContext": { "custom": "screenshot" }
},
"cleanupTimeout": 10,
"additionalInstructions": ""
```

Timeout and additional instructions stay global, as the grilling decided. Instructions are hidden for a profile whose cleanup has no prompt surface (Offline).

**Credentials.** One app-wide Keychain item per service, resolved from an endpoint's host, account `credential.<service>`: `credential.google`, `credential.cerebras`, `credential.anthropic`, `credential.elevenlabs`, and `credential.<host>` for any custom host. Every profile resolves its credentials from its endpoints, so Everyday, Most accurate, and a Custom pointed at Google all share one Google key. A one-time startup migration copies legacy `profile.<id>.<provider>` items into `credential.<service>` (active profile wins conflicts, then lineup order) and deletes the legacy items. Existence is read, never mirrored. Keys live and are edited in the Models pane (with verify-on-save and removal); Profiles key rows are read-only and jump to that service in Models.

**Readiness.** A profile has two legs, and each is ready or not on its own terms:

- The **engine leg** needs its models installed and, for a hosted engine, its key. Not ready means the app is Degraded ("Most accurate needs setup"), exactly as a missing model is today.
- The **cleanup leg** needs its key, a chosen model, and, for Offline, s1-mini installed. A factory profile missing its key is Degraded ("Add Your API Key…") and dictation is off until the key is stored. Otherwise not ready means the profile is needs-setup and dictation delivers raw, which is the existing pass-through.

So switching to an incomplete profile either delivers raw or says plainly what it is missing; it never quietly runs as a different profile.

**Models.** The pinned store is a library of four assets, each pinned, verified, downloaded, and deleted on its own:

| asset               | what                                                          | size   | used by                                    |
| ------------------- | ------------------------------------------------------------- | ------ | ------------------------------------------ |
| Speech gate         | Silero VAD, the silence rejection that runs before any engine | 1 MB   | every profile                              |
| Parakeet TDT v2     | the local engine and its CTC recognition helper               | 567 MB | Everyday, Offline, Fastest cleanup, Custom |
| Cohere Transcribe 2 | the most accurate local speech engine, Q4_K_M GGUF            | 1.4 GB | Most accurate (and Custom if chosen)       |
| s1-mini             | the local cleanup model, Q4_K_M GGUF                          | 484 MB | Offline                                    |

Asset directories keep today's folder names, so an existing install validates in place. Downloads are independent: switching to a profile while another profile's download runs leaves that download running, and the new profile asks for its own download the normal way. Nothing is deleted implicitly; the Models pane is the one place an asset goes away. Deleting an asset the active profile depends on asks first (`Delete…`), then the profile reads needs-setup; any other asset goes at once (`Delete`).

**The engine seam.** `ASREngineClient` dispatches on the active profile's engine. `LocalASREngine` runs Parakeet TDT v2 through FluidAudio; `LocalCohereEngine` runs Cohere Transcribe 2 (`handy-computer/cohere-transcribe-2.0-gguf`, Q4_K_M) in process through the pinned `transcribe.cpp` xcframework (`v0.6.0`, Metal backend, verbatim English); `HostedASREngine` runs ElevenLabs Scribe v2 (under Custom) by uploading the canonical WAV to `POST https://api.elevenlabs.io/v1/speech-to-text` (or Custom's speech override) with `model_id=scribe_v2`, `language_code=eng`, and `keyterms` when vocabulary boosting is on. Every engine runs the same local gate first (duration floor, then Silero). Audio leaves the Mac only when Custom selects Scribe.

**The cleanup seam.** `CleanupClient` dispatches on the cleanup leg: OpenAI-compatible as today, or local s1-mini. The local leg is a new package, `Packages/LocalCleanup`, running the GGUF in process through llama.cpp's pinned xcframework (`b11801`, checksummed binary target), greedy decoding, the model card's verbatim system prompt and control line. It has no prompt surface, so the DICTIONARY block, field context, and additional instructions do not apply; an empty result is treated as degenerate and delivers raw.

**The Profiles pane.** Replaces the Cleanup pane and the Model placeholder in the sidebar. One section for the active profile: a pop-up picker whose items carry each profile's status (orange for a problem, grey for a note; the closed control shows the active one's, and is the pane's only status mark); it is disabled while a recording runs, because the press reads the screen for the active profile and the recording's end picks the profile that cleans, the engine (a write-through pop-up under Custom), then the endpoint's address, key, and model as read-only values. Key rows show the app-wide masked prefix with `Add in Models…` or `Edit in Models…`, jumping to that service's row and opening its key sheet in Models. Address and model each have Edit; a factory field that differs from its definition also has a reset icon after Edit. Edit opens the address and model fields at once, with Cancel and Save, and Save is verify by construction: it proves the draft against the stored key first (or allows a keyless custom endpoint that responds 401/403 to save so its host appears in Models), and only an answer stores the address and model in settings. Proof is free where it can be. A typed ElevenLabs key is sent to Scribe with `model_id` and no audio, which Scribe refuses on the missing file only when the key and model would transcribe. An endpoint is proven by its `/models` list when the list names the model and the endpoint refuses to list without the key; Anthropic, Google, and Cerebras all qualify. Anything less, such as a gateway without a list, an unlisted alias, or a list anyone can read, falls back to a one-word completion, which spends tokens only when it succeeds. A failure stays in the editor with one red line under the field it blames (unreachable or timed out → the address; 401/403 → the address/key; a 404 naming a model → the model). The first Cancel stops a check and keeps the draft; the second, switching profile, or leaving the pane discards it. A reset is a Save of the factory value. Custom before its first Save reads None with one Set Up button and no cleanup toggle; that Save turns its cleanup on, and its key is optional. A key a dictation's cleanup was refused with reads "Invalid key" in the picker and shows a rejection caption on the key row in Profiles and Models until a cleanup or a Save succeeds. Custom's boost toggle shows under Parakeet and Scribe (hidden under Cohere, stored value preserved) and warns only when cleanup is also on. Then an "All profiles" section with only what applies: the time limit when the profile cleans, additional instructions when it cleans through an endpoint. Model listings persist in `model-listings.json` in the channel's application support directory, keyed by endpoint, loaded optimistically and refetched quietly when the pane opens.

**The Models pane.** A patch bay: the gate as one strip across the top (every profile runs it), every profile as a card on the left with Speech and Cleanup ports, and what they plug into on the right, under "On this Mac" (Parakeet TDT v2, Cohere Transcribe 2, S1-mini) and "Off this Mac" (one row per service — Google, Cerebras, plus ElevenLabs when Custom runs Scribe or a key is stored, and any custom host), joined by wires. Pointing at a card lights its wires and leaves them lit, without making it active. Each local model carries its one state: size and Delete, progress, Failed and Retry, or Download. Each off-Mac service row carries its app-wide key controls: masked prefix with Replace…, Add Key…, rejection caption, and a key editor sheet with verify-on-save and Remove.

**Onboarding.** The welcome page carries every profile as cards, three over two; the arrow keys move the choice and Tab still lands only on the button. Its button names every model it downloads (`Download & Continue` when assets are missing, `Continue` when already installed), and pressing it records consent and starts the durable download of every model the profile needs. A profile with keys adds one API Keys step at the head of the rail, one field per required service. Continue proves every key before storing any into its app-wide service account. A failure names the provider ("Invalid Google key."). Skip for Now is possible but not advised: the app reads Degraded and the hotkey refuses until the key is added in Settings → Models. The other escape is "Skip cleanup" (which sets Custom to the chosen profile's engine, keeping Cohere from Most accurate so the running download isn't wasted). The Speech Model step shows the engine's progress as today (with the 3–4-minute specialization note Parakeet-only, since Cohere GGUF has no Core ML compile), with a row under it for each model no engine owns (s1-mini), and is not finished until all of them are on disk.

## Design Decisions

### 1. All five profiles in v1

Supersedes the grilling's two-profile v1. Each profile is its own phase on a shared core, so the breadth costs sequencing, not coupling.

### 2. Engine and cleanup legs fail differently

A missing cleanup leg has a safe fallback, raw, which is the guarantee the cleanup design already makes. A missing engine leg has none: there is nothing to deliver. Pretending otherwise by silently falling back to a different engine would make the active profile a lie.

Amended: a factory profile without its cleanup key is Degraded too. Its key step in onboarding can be skipped, and a skipped key that silently delivered raw would make the profile just as much a lie as a silent engine fallback. Custom keeps the raw fallback, because its cleanup is optional by definition.

### 3. ~~A credential belongs to a profile, not to a provider~~ (Superseded 2026-12-08: app-wide credentials per service)

Originally, credentials were stored per profile slot (`profile.<id>.<provider>`). Once Everyday and Most accurate both cleaned through Google and Custom gained Scribe, entering the same Google or ElevenLabs key twice became friction with no benefit. Credentials now belong to the _service_ resolved from an endpoint's host (`credential.<service>`), edited in Models and shared by every profile pointing at that host. Legacy per-profile items migrate once at startup (active profile wins conflicts, then lineup order).

### 4. The gate is an asset of its own

Silence rejection is a fixed point for every engine, including a hosted one, so the gate cannot ride inside the Parakeet download. Splitting it lets Most accurate install 1 MB instead of 568 MB.

### 5. llama.cpp for s1-mini

The vendor ships GGUF, the spike measured 222 ms median at Q4 against 391 ms for MLX bf16, and the user chose easiest-and-most-performant over allowlist purity (ticket 45). It is a new dependency on the installed artifact; Whispering's local GGUF inference is the precedent the map already names.

### 6. transcribe.cpp and Cohere Transcribe 2.0 weights for Most accurate

`handy-computer/transcribe.cpp` (MIT, pinned `TranscribeCpp.xcframework` v0.6.0) and `handy-computer/cohere-transcribe-2.0-gguf` Q4_K_M (Apache 2.0, 1.40 GB) replace ElevenLabs Scribe v2 in Most accurate so no factory profile sends audio off the Mac. On the 43-clip dictation corpus, Cohere Q4_K_M lands one word off Scribe on Stage 1 (1.46% vs 0.98%) at 94 ms median vs Scribe's 638 ms. Both `transcribe.cpp` and the Cohere Transcribe 2.0 weights are new dependencies that must be flagged for the workplace software allowlist.

### 7. Cards in both places

The welcome page lays the lineup out as cards; the pane's picker carries the same names, symbols, and statuses.

## Edge Cases & Failure Modes

- **Switching while a download runs:** the download continues; the new profile shows its own state.
- **Deleting the active profile's asset:** confirm; the profile becomes needs-setup or Degraded by leg.
- **Hosted engine unreachable or 4xx:** the transcription fails as an engine failure does today, with the error sound and the pill notice; nothing falls back to Parakeet.
- **Hosted key rejected (401):** the profile reads needs-setup for that slot after the failure.
- **s1-mini returns empty or degenerate text:** raw delivers, recorded as a cleanup failure.
- **A factory override pointing at a dead endpoint:** the cleanup failure path; the field's reset icon is one click, and is proven before it is stored.
- **An old settings file:** its retired keys are ignored and the defaults apply, as for any unknown key; nothing migrates.

## Alternatives

### A shared key per provider

- **Status:** Adopted (2026-12-08, superseding decision 3)
- **Decision:** originally rejected to keep per-profile state transitions local; adopted once Everyday and Most accurate shared Google and Custom gained Scribe, with Models owning the service key rows and wires showing every profile affected by a change or removal.

### Falling back to Parakeet when a hosted engine cannot run

- **Status:** Rejected
- **Decision:** the active profile would stop meaning what it says, and a user who chose Most accurate would dictate through a different engine without knowing.

### MLX or Core ML for s1-mini

- **Status:** Rejected for v1
- **Decision:** MLX needs a 4-bit conversion the vendor does not publish; Core ML needs a conversion we would own. Both are reachable later behind the same seam.

## Implementation Plan

Each phase ships a working app and builds on the one before it.

- [x] Phase 1: Profiles over today's capabilities
  - Goal: Haiku, Cerebras, and Custom are real; the Profiles pane replaces Cleanup and Model.
  - Work: the profile model and factory lineup in `TranscriptCleanup`/`AppSettings`; the new settings schema; credential slots in `KeychainClient`; the pipeline planning cleanup from the active profile and taking `boostsVocabulary` from it; the Profiles pane with cards, details, overrides and Reset, global rows, and the model-listing cache; the sidecar toggle moved off the Dictionary pane; agent scenes for the pane.
  - Validation: package and reducer tests; `mise run test:ui:settings`; a live dictation smoke through the Custom profile against the proxy on `claude-haiku-5-5`.

- [x] Phase 2: The model library
  - Goal: models are assets with their own lifecycle, and profiles answer readiness by leg.
  - Work: split `PinnedModelStore` into the gate and Parakeet assets with independent download, validation, and deletion; concurrent independent downloads; per-profile readiness feeding `Degradation`; the Downloaded models section with Delete and `not in use`.
  - Validation: package tests for per-asset validation and deletion; an existing dev install still validating with no re-download; reducer tests for switching mid-download.

- [x] Phase 3: Most accurate
  - Goal: dictation through ElevenLabs Scribe v2 and Gemini, with the gate local.
  - Work: the hosted engine behind the engine seam with `keyterms`; two credential slots; the gate-only asset set; the audio-leaves-this-Mac copy.
  - Validation: package tests against a stub endpoint; a live smoke with the `.env` keys on a corpus recording.

- [x] Phase 4: Offline
  - Goal: dictation cleaned by s1-mini on this Mac with the sidecar on.
  - Work: `Packages/LocalCleanup` over the pinned llama.cpp xcframework; the s1-mini asset; the local cleanup leg; attribution ("S1-mini" by "Superwhisper") in third-party licenses.
  - Validation: an opt-in real-asset package test; a live dictation smoke with latency logged.

- [x] Phase 5: Onboarding
  - Goal: first run chooses a profile on the welcome page and starts its download on the first click.
  - Work: welcome cards, the download button and footnote, key steps per provider, the per-profile Speech Model step, agent scenes.
  - Validation: `mise run test:ui:onboarding`; a fresh-channel run with `mise run mw:fresh`.

- [ ] Phase 6: Evidence and closure
  - Goal: the vertical proven and the docs honest.
  - Work: `CONTEXT.md` and `DEV.md`; close tickets 47, 39, 45, and 49 and update the map; the full UI suite.
  - Validation: `mise run lint`, `mise run test:ui`, screenshots of every pane state.

## Open Questions

- Whether Gemini and Cerebras need their own prompt passes, measured after round 6 ships.
- Whether `keyterms` and the DICTIONARY block together over-bias Scribe; the corpus never crossed them.
