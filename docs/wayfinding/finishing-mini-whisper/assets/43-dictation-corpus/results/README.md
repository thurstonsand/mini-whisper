# Results — the verdicts

One microphone (built-in), one voice, every run on the same recordings. Each subdirectory is one run with its own README (conditions, versions, per-entry detail); this file is the rollup. **The full engine × cleanup matrix lives in [e2e-combos/](e2e-combos/README.md)** — that is the single table comparing everything at once. The per-profile answer, from these numbers alone, is [profiles-recommendation.md](profiles-recommendation.md).

The [Nemotron 3.5 comparison](nemotron-3.5/) adds the full MLX 4-bit model, Core ML Lite, and a resident Whisper large-v3-turbo rerun. Parakeet remains the short-dictation choice; Lite loses short-speech accuracy and latency. With identical vocabulary lists, full Nemotron recovers 25/28 terms versus prompted Whisper's 22/28, but Whisper wins the holdout 10/10 versus 9/10 and uses roughly one-twelfth the weight storage. These are ASR-only results, not an updated cleanup matrix.

## Engines (stage 1: WER + latency)

| engine                                | WER       | median      | run                                                         |
| ------------------------------------- | --------- | ----------- | ----------------------------------------------------------- |
| **ElevenLabs Scribe v2** (hosted)     | **0.98%** | 638 ms      | [elevenlabs-scribe-v2](elevenlabs-scribe-v2/)               |
| **Cohere Transcribe 2.0, MLX 8-bit**  | **1.46%** | 92 ms§      | [cohere-transcribe-2](cohere-transcribe-2/)                 |
| **Cohere Transcribe 2.0 Nano, 8-bit** | 1.95%     | **34 ms**§  | [cohere-transcribe-2](cohere-transcribe-2/)                 |
| **Parakeet TDT v2 (shipping)**        | 1.95%     | 55 ms       | [built-in](built-in/)                                       |
| Fluid Speech Mini                     | 2.93%     | 36 ms†      | [fluid-speech-mini](fluid-speech-mini/)                     |
| Fluid Speech Pro (Core ML)            | 2.93%     | 38 ms‡      | [fluid-speech-pro](fluid-speech-pro/)                       |
| FluidAudio + Parakeet TDT v3          | 2.93%     | 55.4 ms     | [fluid-parakeet-v3](fluid-parakeet-v3/)                     |
| Cohere Transcribe (mlx-audio)         | 3.41%     | 97 ms       | [cohere-transcribe](cohere-transcribe/)                     |
| Cohere Transcribe, MLX 4-bit          | 3.41%     | 82 ms\*     | [cohere-transcribe-4bit](cohere-transcribe-4bit/)           |
| Groq whisper-large-v3-turbo (hosted)  | 3.41%     | 523 ms      | [groq-whisper-large-v3-turbo](groq-whisper-large-v3-turbo/) |
| whisper large-v3-turbo                | 3.90%     | 487 ms      | [whisper-large-v3-turbo](whisper-large-v3-turbo/)           |
| whisper medium.en                     | 3.90%     | 422 ms      | [whisper-medium-en](whisper-medium-en/)                     |
| Gemini 3.6 Flash as engine (hosted)   | 4.39%     | 2339 ms     | [gemini-transcribe](gemini-transcribe/)                     |
| Voz + Parakeet TDT v3                 | 5.85%     | **52.5 ms** | [voz](voz/)                                                 |

Hosted latencies are network round trips measured from this machine, not provider inference time — network-dependent, and re-measure before betting on them.

\* Superwhisper's configuration on a community 4-bit conversion, against a same-session v2 at 39 ms. Quantizing costs no accuracy here, and Cohere beats v2 on long-form (6.88% vs 8.11%), but it is twice as slow per dictation, six times slower on half a minute of audio, and peaks at 1.6 GiB.

† Measured against a same-session v2 rerun at 40 ms. Fluid Speech Mini is a 243 MB Parakeet v3 derivative. It loses stage 1 by two confusables, ties the holdout, matches the boost sidecar, keeps meta-speech v2 deletes, and shows no seam defects. It is 45% slower on audio past 15 s. Its wins are disk, load-time memory peak, and compile time, none of which justifies the swap.

‡ Measured against a same-session v2 at 40 ms, through an unofficial fp16 Core ML conversion; FluidVoice publishes only a `.nemo`, which scores the same 2.93% under NeMo. Pro is Mini's short-dictation accuracy at 2.6× v2's disk: it wins long-form only as the `.nemo` (7.23% vs 8.11%), loses it through FluidAudio (9.17%), is 41% slower on audio past 15 s, and hits 3/18 bare dictionary terms to v2's 5. Its `.nemo` emits `<unk>` tokens, and its clean mode spells acronyms out.

§ Measured against a same-session v2 at 39.4 ms via Python `mlx-audio` (`#1281`). 2.0 8-bit (2.57 GB) is the first local engine on this corpus to beat v2 on Stage 1 (1.46% vs 1.95%). Nano 8-bit (568 MB, identical WER to Nano bf16 across every stage) ties v2 on Stage 1 (1.95%), beats it on short-dictation latency (33.5 ms vs 39.4 ms), long-form WER (7.05% vs 8.11%), seam drift (6 vs 15 changed words), and meta-speech retention. The native C++/Metal follow-up in [cohere-transcribe-2-gguf](cohere-transcribe-2-gguf/) (`transcribe.cpp` with official SwiftPM `.xcframework` bindings) matches MLX's accuracy and `33.4–33.5 ms` short latency at `335 MB` (`Q4_K_M`) / `528 MB` (`Q8_0`), cuts warm load to `90–98 ms`, and drops native process memory to `171–191 MiB` RSS (`214–234 MiB` `phys_footprint`) via Metal mmap; across 1–5.5 min recordings it scales linearly with zero chunk-induced accuracy drift (`1.9 s` for 5.5 min vs v2's `0.78 s`).

**Scribe v2 is the first engine to beat Parakeet on accuracy**, at half the error rate, and it wins every e2e cleanup column except s1-mini's. Cohere Transcribe 2.0 is the first _local_ engine to beat Parakeet on Stage 1, and Nano 8-bit is the first local engine to match v2's Stage 1 accuracy while beating its short-dictation speed, though native Swift support (`FluidAudio` or `mlx-audio-swift`) has not landed yet. Parakeet remains the shipping engine that is free, offline, Core ML native, and 105 MiB warm. Groq's whisper is the same weights as the local whisper at the same speed — hosting whisper buys nothing on an M4 Pro. Gemini-as-engine is the slowest by an order of magnitude and paraphrases what it hears. Voz is the fastest and the least accurate: the same Parakeet v3 weights FluidAudio runs at 2.93%, compressed onto Desert Ant's runtime, clip final words and lose another three points for a 3 ms gain.

Parakeet's one measured weakness is unchanged: it deletes meta-speech (quote/unquote, spelled letters) that every other engine hears. With Scribe's raw, the spelled-name entry converts.

## Cleanup models (stage 3 on Parakeet raw, exact match /27, e2e median)

| cleanup                                           | exact     | e2e latency | notes                                 |
| ------------------------------------------------- | --------- | ----------- | ------------------------------------- |
| **gemini-3.6-flash** (direct)                     | **19/27** | 1914 ms     | the crown; gateway costs +618 ms      |
| claude-haiku-4-5 (Anthropic direct)               | 17/27     | 696 ms      | dominates luna: same score, ¼ latency |
| claude-haiku-4-5 (Claude subscription, Agent SDK) | 17/27     | 1047 ms     | 685 ms on a warm session              |
| gpt-5.6-luna                                      | 17/27     | 2579 ms     | no remaining argument                 |
| gpt-oss-120b (Cerebras)                           | 15/27     | 420 ms      | rule failures, incl. one invariant    |
| s1-mini (local)                                   | 14/27¹    | **107 ms**  | fully offline; misses are structural  |

Those cleanup scores are the prompt as it stood before [prompt-tuning-haiku](prompt-tuning-haiku/), which tuned `CleanupPrompt.builtIn` against Parakeet raw + haiku and removed its worked examples. Two stage-3 expectations were amended there (`polish-01`, `polish-22`), so scores measured before it are not directly comparable to scores measured after.

Detail: [built-in-r2](built-in-r2/) (four providers, per-tag tables, the seven entries all four fail), [gemini-direct](gemini-direct/) (what the gateway costs: identical score, 618 ms), [agent-sdk-haiku](agent-sdk-haiku/) (the same Haiku on the Claude subscription: identical score, 255 ms of per-call Claude Code startup, 4 ms if the session is reused, and 4.4 s if adaptive thinking is left on).

The superwhisper offline stack, Cohere+s1-mini, loses to Parakeet+s1-mini on both axes (9/27 @ 172 ms vs 12/27 @ 107 ms, scores as originally published).

¹ Published as 12/27; expectation amendments to `polish-01`/`polish-22` re-score the identical transcripts at 14/27 ([offline-crosses](offline-crosses/README.md)). That run also answered ticket 47's open hypothesis: sidecar+s1-mini has no synergy (stage-3 output identical to bare), and whisper-prompt+s1-mini loses the offline column — the sidecar's remaining case is stage-2 recall only.

## Vocabulary (stage 2: where a dictionary should be spent)

Four places, now that hosted engines are in the table — the sidecar before the transcript, the engine's own conditioning channel, the DICTIONARY block after the transcript, or nowhere:

| strategy                                | recall    | traps   | added latency |
| --------------------------------------- | --------- | ------- | ------------- |
| recognition sidecar (Parakeet boost)    | 16/18     | 5/8     | +98 ms        |
| whisper `prompt` (local `--prompt`)     | 12/18     | **0/8** | **+3 ms**     |
| whisper `prompt` (Groq)                 | 11/18     | **0/8** | +46 ms        |
| Scribe v2 `keyterms`                    | 17/18     | 2/8     | +99 ms        |
| Gemini transcription instructions       | **18/18** | 4/8     | −181 ms       |
| **DICTIONARY block, bare ASR + gemini** | **18/18** | **0/8** | +1954 ms      |
| DICTIONARY block, bare ASR + haiku      | 17/18     | 2/8     | +671 ms       |

Two runs, two findings. [dictionary-three-way](dictionary-three-way/): across four models and ten arms, every model bites strictly more traps on sidecar-boosted input and recovers zero terms for it; the [boost sweep](boost-sweep/) found no threshold above 80% recall under two traps. [asr-prompting](asr-prompting/): whisper's decoder prompt raises recall by five terms and **bites no traps at all** — the documented hallucination risk did not materialize once — because the prompt enters the same decoder that is already reading the sentence, where the sidecar only ever hears acoustics.

So the sidecar is not merely redundant, it is the only mechanism measured whose errors are both frequent and irreversible. And **Parakeet is the only engine with no conditioning channel of its own**, which makes "where does vocabulary go" a question the engine choice answers. Consequence routed to [ticket 47](../../../tickets/47-cleanup-endpoint-profiles.md).

## Superseded runs

[built-in](built-in/) stage-3 scores predate the spell-out prompt rule and the four re-recorded entries; [built-in-spellout](built-in-spellout/) has the rule but the old raw. [built-in-r2](built-in-r2/) supersedes both for stage 3. Stage 1/2 numbers in [built-in](built-in/) remain current.

## Not measured

No credentials, so these are named rather than ranked — each is a plausible way one of the answers below changes:

- **Deepgram Nova-3** — a `keyterm` channel of the same family as Scribe's `keyterms`, and the streaming-latency incumbent. AssemblyAI's own comparison (citing Hamming.ai over 4M production calls) puts it at 516 ms P50 / 9.87% WER on telephony, which is a different task than dictation; the reason to care is the keyterm channel plus a streaming path Parakeet does not have.
- **AssemblyAI Universal-3 Pro Streaming** — the same benchmark's winner at 307 ms P50 / 8.14% WER, with natural-language prompting and dynamic key terms. If a streaming profile ever exists, this is the first thing to measure.
- **OpenAI gpt-transcribe** — takes both a prompt and a keyword list, so it would land as a third point on the ASR-conditioning curve between whisper's imitation and Gemini's obedience.
- **Mistral Voxtral** (Apache 2.0, incl. a 4B realtime variant) — the only unmeasured candidate that could be a _local_ engine, which is the one axis where Scribe cannot compete.

Benchmarks quoted here are the providers' own or their competitors'; none of them is this corpus, and the only number worth acting on is one measured on your own audio.
