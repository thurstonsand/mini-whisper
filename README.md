# MiniWhisper

MiniWhisper is a macOS menu bar dictation app. It records from your chosen microphone, transcribes speech locally, and pastes the result into the frontmost app.

Hold the dictation shortcut (right Option by default) while you speak, and release it to transcribe. Double-tap it to keep recording without holding; tap once to finish. The shortcut is chosen during setup and rebindable in Settings, where more than one binding can be recorded.

## Install

MiniWhisper requires an Apple silicon Mac running macOS 26 or later.

```sh
brew install thurstonsand/tap/mini-whisper
```

The speech model is downloaded on first run and is not included in the app bundle.

## Permissions

Onboarding asks for two macOS permissions:

- **Microphone** lets it record speech for local transcription.
- **Accessibility** covers the rest: watching for the activation shortcut while another app is active, sending Command-V to the frontmost app, and reading the text around the insertion point.

If automatic paste is unavailable, MiniWhisper leaves the transcript on the clipboard instead.

## Settings

Settings are stored at `~/Library/Application Support/MiniWhisper/settings.json`. The file controls the shortcuts, microphone, sound theme, and history retention.

In Profiles, **Advanced** reveals each connection inline, and stored overrides stay visible. API keys are stored once per service in **Models** and shared by every profile that uses that service. No factory profile sends audio off the Mac; Custom can select Parakeet TDT v2, Cohere Transcribe 2, or ElevenLabs Scribe v2. Under Custom on Scribe, Advanced reveals the speech connection, which accepts a full ElevenLabs-compatible speech-to-text URL and model ID; Save checks other speech endpoints with one second of generated silence, which the provider may charge for.

## Building from source

Building requires Xcode and [mise](https://mise.jdx.dev).

```sh
git clone https://github.com/thurstonsand/mini-whisper.git
cd mini-whisper
mise trust && mise bootstrap
mise run mw   # build and run
mise run test # run the test suite
```

## Attribution

MiniWhisper downloads and uses [NVIDIA Parakeet TDT 0.6B v2](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2) for speech recognition. NVIDIA licenses the model weights under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The model is downloaded at first run and is not redistributed in the MiniWhisper app bundle.

Transcription is integrated through [FluidAudio](https://github.com/FluidInference/FluidAudio), licensed under the [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0).

The Most accurate profile downloads and uses [Cohere Transcribe 2.0](https://huggingface.co/handy-computer/cohere-transcribe-2.0-gguf) (Q4_K_M GGUF), licensed under the [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0). It is downloaded only when that profile is chosen and is not redistributed in the app bundle. It runs through [transcribe.cpp](https://github.com/handy-computer/transcribe.cpp), licensed under the [MIT License](https://github.com/handy-computer/transcribe.cpp/blob/main/LICENSE).

The Offline profile downloads and uses ["S1-mini" by "Superwhisper"](https://huggingface.co/superwhisper/s1-mini-GGUF) for cleanup, licensed under the [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0) with an additional naming term. It is downloaded only when that profile is chosen and is not redistributed in the app bundle. It runs through [llama.cpp](https://github.com/ggml-org/llama.cpp), licensed under the [MIT License](https://github.com/ggml-org/llama.cpp/blob/master/LICENSE).

## License

MiniWhisper's source code is available under the [MIT License](LICENSE).
