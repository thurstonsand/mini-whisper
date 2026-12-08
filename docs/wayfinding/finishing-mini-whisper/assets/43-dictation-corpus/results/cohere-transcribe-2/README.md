# Cohere Transcribe 2 & 2 Nano

The measured bakeoff for [Cohere Transcribe 2](https://huggingface.co/CohereLabs/cohere-transcribe-2.0) (2.15B) and [Cohere Transcribe 2 Nano](https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano) (450M), released under Apache 2.0 on 2026-12-07. Both are FastConformer encoder-decoder models with native verbatim/clean transcript modes, automatic language detection, and word-level timestamps.

Five MLX configurations ran serially against a same-session rerun of the shipping Parakeet v2 in [`parakeet-v2/`](parakeet-v2/), which reproduces [built-in](../built-in/)'s stage 1 word for word:

- `cohere-transcribe-2-nano`: upstream bf16 (`CohereLabs/cohere-transcribe-2.0-nano @ 5c711e6`), verbatim mode. The Nano accuracy reference.
- `cohere-transcribe-2-nano-8bit`: [`mlx-community/cohere-transcribe-2.0-nano-8bit @ a672c2f`](https://huggingface.co/mlx-community/cohere-transcribe-2.0-nano-8bit), 8-bit affine quantized (group size 64; timestamp heads in fp32), verbatim mode.
- `cohere-transcribe-2-nano-8bit-clean`: the same 8-bit Nano weights with `transcript_mode="clean"`.
- `cohere-transcribe-2-8bit`: [`mlx-community/cohere-transcribe-2.0-8bit @ 062c60e`](https://huggingface.co/mlx-community/cohere-transcribe-2.0-8bit), 2.15B flagship at 8-bit, verbatim mode.
- `cohere-transcribe-2-8bit-clean`: the same 8-bit 2B weights with `transcript_mode="clean"`.

Produced with:

```sh
./bakeoff.py run cohere-transcribe-2-nano cohere-transcribe-2-nano-8bit \
  cohere-transcribe-2-nano-8bit-clean cohere-transcribe-2-8bit \
  cohere-transcribe-2-8bit-clean --label cohere-transcribe-2
```

The full table and per-entry diffs are in [comparison.txt](comparison.txt).

**Verdict: first local family to clear MiniWhisper's bar — worth tracking for native Swift integration, blocked only on runtime availability.** `cohere-transcribe-2-8bit` is the first local engine on this corpus to beat Parakeet v2 on Stage 1 (1.46% vs 1.95%), at 2.3× the latency and 2.6 GB on disk. The real surprise is **Nano 8-bit**: 568 MB on disk, **faster than Parakeet v2 on short dictations** (33.5 ms vs 39.4 ms median; even its 39.2 ms max beats v2's median), tied on Stage 1 (1.95%) and holdout (2.46%), better on long-form (7.05% vs 8.11%), far less seam drift (6/1005 vs 15/1005 changed words), and preserves the meta-speech (`quote`/`unquote`, spelled letters) that Parakeet drops. It loses to v2 on warm resident memory (~668 MiB vs ~105 MiB), long-audio latency (209 ms vs 121 ms), and recognition-time vocabulary boosting (none). Neither `FluidAudio` nor `mlx-audio-swift` supports Cohere Transcribe 2 yet — Python `mlx-audio` (merged today in `#1281`) and `transcribe.cpp` GGUF are the day-0 runtimes.

## Conditions

- MacBook built-in microphone recordings, the same files as every other run. Measured 2026-12-07 on this Mac (Apple M4 Pro, 48 GB RAM, macOS 27.0.1, Xcode 27.2, Swift 6.4.2).
- Core ML baseline: `asr-replay` on pinned FluidAudio, loaded from `.build/bakeoff-models/parakeet-v2`. First process downloaded and compiled (23.79 s, 966.8 MiB peak RSS); subsequent warm processes peaked at 104.9–121.8 MiB (median 105.4 MiB).
- MLX runtime: `mlx-audio` 0.6.10 post-tag (`git+https://github.com/Blaizzy/mlx-audio.git@602f00a469c025b8f48d6d95565f593aa49e12b6`, which includes PR `#1281` Cohere Transcribe 2 support) with MLX 0.32.5 and `sentencepiece==0.2.2`, run via [`transcribe_cohere.py`](../../transcribe_cohere.py) with `language="en"`, `max_tokens=1024`, greedy decoding, and word timestamps off.
- `cohere-transcribe-2-nano-8bit` weights were already cached from a pre-run smoke check (3 s download for 568 MB), so its download cell reads "already installed".
- No Cohere engine has a recognition sidecar, so boosted rows are dashes. Every run was serial, one process per stage.

## Headline

| measure                                   | Parakeet v2                  | Nano (bf16)           | Nano 8-bit (verbatim)     | Nano 8-bit (clean)         | 2.0 8-bit (verbatim)  | 2.0 8-bit (clean)     |
| ----------------------------------------- | ---------------------------- | --------------------- | ------------------------- | -------------------------- | --------------------- | --------------------- |
| Stage 1 WER (205 words)                   | 1.95% (4S)                   | 1.95% (4S)            | 1.95% (4S)                | 1.95% (4S)                 | **1.46%** (3S)        | **1.46%** (3S)        |
| Stage 1 holdout WER (122 words)           | 2.46% (3S)                   | 2.46% (3S)            | 2.46% (3S)                | 2.46% (3S)                 | 2.46% (3S)            | 2.46% (3S)            |
| Longform WER (567 words)                  | 8.11%                        | **7.05%**             | **7.05%**                 | **7.05%**                  | **7.05%**             | 7.41%                 |
| Field cases WER (say seeded from v2)      | **0.38%**                    | 2.26%                 | 2.26%                     | 1.13%                      | 1.89%                 | 0.75%                 |
| Stage 3 raw vs verbatim `say` (295 words) | 12.88% (26D)                 | **3.73%** (3D)        | **3.73%** (3D)            | 4.75% (8D)                 | 4.07% (3D)            | 5.08% (8D)            |
| Stage 3 holdout raw vs `say` (159 words)  | 10.06%                       | **3.77%**             | **3.77%**                 | 7.55%                      | 5.03%                 | 9.43%                 |
| Stage 3 layout raw vs `say` (1094 words)  | 3.66%                        | 3.20%                 | 3.20%                     | 3.20%                      | **2.83%**             | **2.83%**             |
| Stage 2 bare `wants` · holdout            | 5/18 · 5/10                  | 5/18 · **6/10**       | 5/18 · **6/10**           | 5/18 · **6/10**            | **6/18** · **6/10**   | **6/18** · **6/10**   |
| Stage 2 traps bitten (bare)               | 0/8 · 0/6                    | 0/8 · 0/6             | 0/8 · 0/6                 | 0/8 · 0/6                  | 0/8 · 0/6             | 0/8 · 0/6             |
| Seam fixtures (changed / 1005)            | 0 dup · 0 drop · 15          | 0 · 0 · **6**         | 0 · 0 · **6**             | 0 · 0 · **6**              | 0 · 0 · 19            | 0 · 0 · 20            |
| Stage 1 latency med / p90 / max           | 39.4 / 41.0 / 58.3 ms        | 38.3 / 45.3 / 49.7    | **33.5 / 36.5 / 39.2 ms** | 33.7 / 36.6 / 39.5         | 92.3 / 99.6 / 148.3   | 93.1 / 96.0 / 101.9   |
| Stage 3 latency med / p90 / max           | 45.2 / 47.6 / 142.2 ms       | 43.5 / 52.8 / 142.1   | 38.5 / 46.1 / 121.0       | **37.5 / 46.1 / 110.1 ms** | 101.3 / 126.3 / 353.6 | 99.5 / 127.8 / 343.5  |
| Longform latency med / p90 / max          | **120.6 / 146.9 / 185.5 ms** | 254.7 / 358.2 / 398.9 | 209.3 / 301.8 / 331.1     | 206.7 / 304.4 / 331.1      | 571.2 / 832.1 / 876.4 | 574.8 / 838.1 / 885.5 |
| Real-time factor (stage 1 / longform)     | 84× / **299×**               | 86× / 141×            | **99×** / 172×            | **99×** / 172×             | 35× / 62×             | 36× / 62×             |
| Model on disk                             | **464 MB**                   | 916 MB                | 568 MB                    | 568 MB                     | 2,571 MB              | 2,571 MB              |
| First / warm load (median)                | 23.79 s / 0.286 s            | 0.33 s / 0.173 s      | **0.24 s / 0.152 s**      | **0.15 s / 0.160 s**       | 0.78 s / 0.349 s      | 0.33 s / 0.346 s      |
| Warm peak RSS (median / max)              | **105 / 122 MiB**\*          | 996 / 1,726 MiB       | 668 / 707 MiB             | 668 / 705 MiB              | 2,604 / 3,143 MiB     | 2,602 / 2,643 MiB     |

\* Parakeet v2's first process peaked at 967 MiB during initial Core ML compile; every subsequent warm process peaked at 105–122 MiB.

## Findings

- **8-bit quantization on Nano is essentially lossless.** Across all 158 recordings in the ten runs, `cohere-transcribe-2-nano` (bf16, 916 MB, ~1.0 GiB warm RSS) and `cohere-transcribe-2-nano-8bit` (568 MB, ~668 MiB warm RSS) differ on exactly 2 characters: `plain` vs `Plain` in `dict-08`, and one sentence-internal period in `hpolish-01`. Every WER, term, and seam count is identical, while 8-bit cuts disk by 38%, warm RSS by 33%, and short-dictation median latency from 38.3 ms to 33.5 ms.
- **Accuracy jumped sharply over Cohere 1.0.** `cohere-transcribe-03-2026` scored 3.41% on Stage 1 at 82–97 ms. Both Transcribe 2 Nano (1.95%) and 2.0 8-bit (1.46%) cut that roughly in half. On Stage 1, Nano fixes v2's `week → weak` error and trades it for `steady → study`, while keeping the same three hard homophones (`cash → cache`, `colonel → kernel`, `daemon → demon`). The 2B model fixes `steady` too, leaving only three homophones (`cache → cash`, `colonel → kernel`, `daemon → demon`).
- **Meta-speech survives intact, with zero defects.** Across all five runs there were 0 `<unk>` tokens, 0 control tokens, and 0 empty outputs. On `polish-11`, both Nano and 2.0 keep `She said, quote, It ships tonight, unquote, period.` (v2 deletes `quote`/`unquote`); on `polish-38`, both keep `My last name is Sandberg, S-A-N-D-B-E-R-G period.` (v2 mangles it to `San Dberg`). On bare Stage 2, both models get `Zigbee` and `llama.cpp` right without a dictionary (v2 misses both), and 2.0 also gets `SwiftUI` and formats `port 8317` as digits; both split `MiniWhisper` into `Mini Whisper`.
- **`transcript_mode="clean"` is a real filler stripper, not an LLM cleanup replacement.** Unlike `fluid-speech-pro-clean`, clean mode never emits `<unk>` or spells out acronyms. On `field-cases` (where verbatim faithfully transcribes `uh`/`um` that v2 dropped), clean mode strips those hesitations cleanly — dropping 2.0's field-case WER from 1.89% to 0.75% and Nano's from 2.26% to 1.13%. On Stage 3 it removes `um`/`uh` (`polish-01`, `polish-36`) while leaving minor punctuation seams on Nano (`So, I think we should, probably ship it today.`), and does not attempt restarts, spoken punctuation, or code identifiers (0/27 exact match on Nano clean, 1/27 on 2.0 clean vs `expect`). For MiniWhisper's cleanup-enabled profiles, verbatim remains the right input to the LLM; for raw/no-cleanup dictation, clean mode is directly useful.
- **Latency scales with output length, not just audio length.** On short dictations (Stage 1 and Stage 3), Nano 8-bit beats Parakeet v2 at every percentile (33.5 ms vs 39.4 ms median). Past ~15 seconds, Parakeet's TDT decoder pulls ahead (121 ms vs 209 ms on 17–56 s longform; 156 ms vs 379 ms on seam fixtures) because Cohere's autoregressive Transformer decoder steps per output token. Still, 209 ms for ~35 s of speech (172× real time) is 3× faster than Cohere 1.0 4-bit's 631 ms and comfortably interactive.

## Shipping posture

This run proves the weights, not a drop-in Swift runtime:

- `FluidAudio` and `mlx-audio-swift` do not support Cohere Transcribe 2 yet (as of 2026-12-07).
- `handy-computer/transcribe.cpp` already published GGUF conversions (`handy-computer/cohere-transcribe-2.0-nano-gguf`, Apache 2.0), which is a potential C++ integration path alongside waiting for `mlx-audio-swift` or `FluidAudio`.
- Before adopting Nano 8-bit (or Nano 6-bit at 469 MB), two checks remain: rescoring the shipped Stage 3 cleanup prompt (`tune.py`) on Nano's `stage3-raw.jsonl` contract files (already written here), and measuring native Swift/MLX or Core ML/GGUF warm RSS inside the menu-bar process (~668 MiB in Python MLX vs ~105 MiB for Core ML Parakeet v2).

## Files

| file                           | what it is                                                                   |
| ------------------------------ | ---------------------------------------------------------------------------- |
| `<engine>/*.jsonl`             | per-run transcripts, `asr-replay` or `transcribe_cohere.py`                  |
| `<engine>/runtime/*.json`      | per-process identity, load seconds, peak RSS, model bytes, download seconds  |
| `<engine>/seam-fixtures.jsonl` | fixture definitions `seam_fixtures.py build` writes (deterministic, seed 43) |
| `comparison.txt`               | `bakeoff.py compare` over all six engines                                    |
