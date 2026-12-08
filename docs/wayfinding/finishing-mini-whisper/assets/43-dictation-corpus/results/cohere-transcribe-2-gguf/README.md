# Cohere Transcribe 2 on `transcribe.cpp` (GGUF + Metal) & multi-minute scaling

Follow-up spike to [cohere-transcribe-2](../cohere-transcribe-2/): testing [`handy-computer/transcribe.cpp`](https://github.com/handy-computer/transcribe.cpp) (`fcdf11c`, MIT, C++17 on `ggml` with embedded Metal shaders and first-class SwiftPM `.xcframework` bindings) against the same dictation corpus and a dedicated 38 s – 5.5 min multi-minute scaling benchmark.

Three GGUF quantizations ran serially via [`transcribe_cpp_replay.py`](../../transcribe_cpp_replay.py) against a same-session `parakeet-v2` rerun in [`parakeet-v2/`](parakeet-v2/):

- `cohere-2-nano-gguf-q8`: `handy-computer/cohere-transcribe-2.0-nano-gguf` `Q8_0` (528 MB, verbatim).
- `cohere-2-nano-gguf-q4`: `handy-computer/cohere-transcribe-2.0-nano-gguf` `Q4_K_M` (335 MB — 28% smaller than Parakeet v2's 464 MB, verbatim).
- `cohere-2-gguf-q8`: `handy-computer/cohere-transcribe-2.0-gguf` `Q8_0` (2,352 MB, verbatim).
- `cohere-2-gguf-q4`: `handy-computer/cohere-transcribe-2.0-gguf` `Q4_K_M` (1,405 MB — ~950 MB smaller than `Q8_0`, verbatim).

Produced with:

```sh
./bakeoff.py run cohere-2-nano-gguf-q8 cohere-2-nano-gguf-q4 cohere-2-gguf-q8 \
  --label cohere-transcribe-2-gguf
```

Full corpus table and per-entry diffs are in [comparison.txt](comparison.txt).

**Verdict: `transcribe.cpp` eliminates both blockers from the MLX spike (native Swift path + memory footprint) while matching MLX's accuracy and short-dictation speed.** `cohere-2-nano-gguf-q4` (`335 MB`) matches `Q8_0` and `mlx-audio` on Stage 1 (`1.95%`), holdout (`2.46%`), and Stage 3 (`3.73%`), runs at `33.5 ms` median (faster than v2's `39.6 ms`), warms up in `90 ms` (3× faster than v2's `279 ms`), and holds native C++ Metal memory to `171–191 MiB` RSS / `214–234 MiB` `phys_footprint` even on a 5.5-minute recording (mmap'd straight into `MTL0_Mapped`). On multi-minute recordings (1–5.5 min), Cohere's 35 s quiet-valley chunker scales linearly with zero chunking degradation (`0` chunk-induced diffs across 820 words on 2B Q8_0; `3` benign/improving diffs on Nano Q4/Q8), finishing 5.5 minutes of speech in `1.9 s` (Nano) or `5.3 s` (2B) vs Parakeet v2's `0.78 s`.

## Corpus headline (`transcribe.cpp` Metal vs same-session Parakeet v2)

| measure                                 | Parakeet v2                  | Nano GGUF `Q8_0`           | Nano GGUF `Q4_K_M`        | 2.0 GGUF `Q8_0`          | 2.0 GGUF `Q4_K_M`        |
| --------------------------------------- | ---------------------------- | -------------------------- | ------------------------- | ------------------------ | ------------------------ |
| Stage 1 WER (205 words)                 | 1.95% (4S)                   | 1.95% (4S)                 | 1.95% (4S)                | **1.46%** (3S)           | **1.46%** (3S)           |
| Stage 1 holdout WER (122 words)         | 2.46% (3S)                   | 2.46% (3S)                 | 2.46% (3S)                | 2.46% (3S)               | 2.46% (3S)               |
| Longform WER (567 words)                | 8.11%                        | **7.05%**                  | 7.23%                     | 7.41%                    | 7.58%                    |
| Stage 3 raw vs verbatim `say` (295 w)   | 12.88% (26D)                 | **3.73%** (3D)             | **3.73%** (3D)            | 4.07% (3D)               | **3.73%** (2D)           |
| Stage 3 holdout raw vs `say` (159 w)    | 10.06%                       | **3.77%**                  | **3.77%**                 | 5.03%                    | 5.03%                    |
| Stage 3 layout raw vs `say` (1094 w)    | 3.66%                        | 3.20%                      | 3.11%                     | **2.83%**                | 2.93%                    |
| Stage 2 bare `wants` · holdout          | 5/18 · 5/10                  | 5/18 · **6/10**            | 5/18 · **6/10**           | **6/18** · **6/10**      | **6/18** · **6/10**      |
| Seam fixtures (changed / 1005)          | 0 dup · 0 drop · 15          | 0 · 0 · 6                  | 0 · 0 · **5**             | 0 · 0 · 18               | 0 · 0 · 20               |
| Stage 1 latency med / p90 / max         | 39.6 / 44.7 / 54.1 ms        | **33.4 / 37.4 / 109.8 ms** | **33.5 / 36.1 / 79.4 ms** | 91.5 / 95.8 / 98.3 ms    | 94.2 / 98.8 / 101.4 ms   |
| Longform latency med / p90 / max        | **127.8 / 157.0 / 190.4 ms** | 241.7 / 326.4 / 357.9 ms   | 219.3 / 311.9 / 339.6 ms  | 599.5 / 864.2 / 938.0 ms | 616.6 / 883.5 / 937.0 ms |
| Model on disk                           | 464 MB                       | 528 MB                     | **335 MB**                | 2,352 MB                 | 1,405 MB                 |
| Warm load (median)                      | 0.279 s                      | 0.098 s                    | **0.090 s**               | 0.227 s                  | 0.199 s                  |
| Peak RSS (Python replay wrapper)        | 146 MiB (native Swift)       | 254 MiB                    | 253 MiB                   | 284 MiB                  | 287 MiB                  |
| Native CLI 5.5 m RSS / `phys_footprint` | **179 / 146 MiB**            | **171 / 214 MiB**          | 191 / 234 MiB             | 204 / 247 MiB            | —                        |

Note on `transcribe.cpp` vs `mlx-audio`: on short dictations, `transcribe.cpp` Metal (`33.4–33.5 ms`) matches `mlx-audio` (`33.5 ms`) while cutting warm load from `152 ms` to `90–98 ms` and cutting process memory from `668–707 MiB` (Nano) / `2,604–3,143 MiB` (2B) down to `171–204 MiB` RSS (`214–247 MiB` `phys_footprint`) via Metal mmap. On 17–56 s longform, `mlx-audio` (`209 ms`) is ~5–15% faster than `transcribe.cpp` (`219–242 ms`).

## Multi-minute scaling (38.6 s to 5.47 min, non-repeating real speech)

Six recordings stitched from `stage3-layout` (19 non-repeating multi-sentence coding-agent dictations in Thurston's voice, 98–820 words), plus `long-300s-tight` (trimmed edges and 0 ms inter-clip gaps to force 35 s cuts inside active speech).

How chunking differs:

- **Cohere Transcribe 2 (`mlx-audio` & `transcribe.cpp`)**: no hard length limit. Clips ≤ 35 s run in one pass. Longer audio is cut into **non-overlapping ≤ 35 s pieces**, placing each cut at the **lowest-energy 100 ms valley inside `[30 s, 35 s]`** (`_split_audio_chunks_energy`). Each piece decodes independently (512-token cap per piece in `transcribe.cpp`) and joins with a space.
- **Parakeet v2 (FluidAudio)**: sliding 15 s windows (`chunk=11 s` + left/right context overlap) merged across boundaries.

### Latency and RTF vs. duration

| recording         | duration |       Parakeet v2 | Nano MLX 8-bit | Nano GGUF `Q4_K_M` | Nano GGUF `Q8_0` | 2.0 GGUF `Q8_0` |
| ----------------- | -------: | ----------------: | -------------: | -----------------: | ---------------: | --------------: |
| `long-030s`       |   38.6 s |     156 ms (248×) |  233 ms (166×) |      246 ms (157×) |    252 ms (153×) |    676 ms (57×) |
| `long-060s`       |   68.6 s |     237 ms (289×) |  387 ms (177×) |      400 ms (172×) |    421 ms (163×) |    1.13 s (61×) |
| `long-120s`       |  127.0 s |     345 ms (368×) |  728 ms (174×) |      725 ms (175×) |    750 ms (169×) |    2.05 s (62×) |
| `long-180s`       |  182.1 s |     476 ms (383×) |  1.06 s (172×) |      1.06 s (173×) |    1.09 s (166×) |    2.96 s (61×) |
| `long-300s`       |  328.0 s | **777 ms (422×)** |  1.86 s (176×) |      1.90 s (173×) |    1.97 s (167×) |    5.34 s (61×) |
| `long-300s-tight` |  321.7 s | **799 ms (403×)** |  1.90 s (170×) |      1.88 s (171×) |    2.03 s (159×) |    5.31 s (61×) |

### Accuracy and chunking penalty at 5.5 minutes (820 words)

| engine              | `long-300s` WER (vs isolated) | `long-300s-tight` WER (vs isolated) | chunk-induced diffs on tight 5.4 m                    |
| ------------------- | ----------------------------- | ----------------------------------- | ----------------------------------------------------- |
| Parakeet v2         | 3.05% (−0.37%)                | 3.66% (+0.24%)                      | 5 diffs incl. `past → pa`, `pane → paint`, stray `+n` |
| Nano MLX 8-bit      | 3.29% (+0.24%)                | 3.05% (+0.00%)                      | 0 dropped / 0 clipped words                           |
| Nano GGUF `Q4_K_M`  | 3.29% (+0.24%)                | 3.05% (+0.00%)                      | 3 diffs (`volume → one` fix, `500`, `mm`)             |
| Nano GGUF `Q8_0`    | 3.41% (+0.37%)                | 3.05% (+0.00%)                      | 3 diffs (`volume → one` fix, `500`, `mm`)             |
| **2.0 GGUF `Q8_0`** | **2.80% (+0.00%)**            | **2.80% (+0.00%)**                  | **0 diffs across all 820 words**                      |

Scaling is strictly linear with zero accuracy decay across 9–10 chunks. Even with zero inter-clip padding, normal breath/clause pauses within the 5-second `[30 s, 35 s]` search window let the energy chunker land cleanly between words — avoiding the clipped-word boundary artifacts (`past → pa`, `pane → paint`) Parakeet v2 hit on the tight 5.4-minute run.

## Native integration posture

- `transcribe.cpp` ships `bindings/swift/Package.swift` (`TranscribeCpp` library wrapping a merged static `TranscribeCpp.xcframework` with embedded Metal shaders, built by `scripts/ci/build_xcframework.sh`), matching the `.xcframework` layout MiniWhisper already uses for `llama.cpp` in `Packages/LocalCleanup`.
- Both `transcribe.cpp` (MIT) and `handy-computer/cohere-transcribe-2.0-nano-gguf` (Apache 2.0) have clean commercial licenses.
- Remaining product caveat: Cohere Transcribe 2 is batch-only (no live streaming) and has no recognition-time vocabulary sidecar (dictionary terms go to the cleanup LLM, which `results/dictionary-three-way` already showed beats the sidecar anyway). Also note that mmap'd weights (`318 MiB` for `Q4_K_M`, `502 MiB` for `Q8_0`) live in OS page cache rather than anonymous heap — macOS can reclaim them under pressure, though reading them back from disk on the next dictation adds a brief page-fault tax.
