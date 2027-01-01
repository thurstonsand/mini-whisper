# Context

- MiniWhisper: this project — a macOS menu bar dictation app that transcribes speech locally and delivers the text into the frontmost app.
- Dictation: one full pass through the vertical — activate, record, transcribe, deliver.
- Activate: start a dictation by pressing any configured binding.
- Transcribe: STT.
- Delivery: placing the transcript at the target, or on the clipboard when it cannot be placed safely.
- Target: where a dictation delivers, captured at the press that starts it — the frontmost app, its focused window and element, and the tmux pane or Ghostty terminal inside it. It stays the target after the user moves on.
- Submit: send Return after delivery.
- Detach: move a polishing dictation to the background, so the next one can start.
- Hold: hold the keybind to record, release to transcribe.
- Latch: double-tap the keybind to keep recording without holding; a single tap ends it.
- Cancel: Escape during a recording — nothing is delivered, but the transcript still lands in history.
- Sound theme: one family of the four cues — activate, complete, cancel, error — chosen whole.
- The gate: silence rejection that runs on this Mac before any engine, so empty recordings never produce hallucinated text.
- Engine: an implementation of the transcription protocol in `ASREngine`, chosen by the active profile — Parakeet TDT v2 or Cohere Transcribe 2 on this Mac, or hosted ElevenLabs Scribe v2, which only Custom can select. No factory profile sends audio off the Mac.
- The pill: the bottom-center HUD panel that owns all dictation-time state. Success is its disappearance.
- Degraded: a structural failure — a missing permission, a dead event tap, an engine without its model or key, a factory profile without its cleanup key, or an unreadable settings or history file. Shown in the menu bar and settings pane, never the pill.
- Needs-setup: a profile whose optional cleanup is not ready. Dictation delivers raw until it is.
- Onboarding: the app's only modal flow, run once.
- Channel: one of the three apps this project builds — dev, nightly, release — each with its own bundle identifier, permissions, and application support directory.
- Settings file: `settings.json` in the running channel's application support directory. Every setting is backed by that file.
- The settings window: the app's only non-modal window, and its one home for everything that is not a dictation.
- The dictionary: the user's custom vocabulary.
- Boost: recognition-time vocabulary biasing. Unavailable under Cohere Transcribe 2.
- Field context: the text around the insertion point of the focused field.
- Expanded context: screen text, or a raw screenshot, sent to the cleanup model.
- Cleanup pass, or polishing: the optional post-transcription LLM pass.
- Asset: one pinned model in the model library, downloaded, validated, and deleted on its own. Profiles share assets; nothing is deleted implicitly.
- Profile: a named dictation stack — engine, vocabulary strategy, cleanup model, reasoning effort, and prompt — exactly one active. Factory profiles are compiled in and user-overridable by delta; Custom is the fully open one. API keys belong to a service, not a profile.
- The allowlist: the software and libraries Thurston's workplace permits.

Behavior behind these terms is in `docs/designs/`: `04-profiles.md` for profiles, engines, keys, and readiness; `05-sticky-delivery.md` for targets, submit, and detach.
