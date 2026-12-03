# Alowd 0.4.0: optional Parakeet Ultra

Parakeet Ultra is available as an opt-in local speech engine. Whisper stays the default. The [earlier batch comparison](engine-comparison-2026-12-03.md) showed a large decoding advantage; the live comparison below shows a smaller, more useful improvement once cleanup overlaps recording.

## Behavior

- Settings → Speech engine selects Whisper or Parakeet Ultra. Parakeet requires Apple silicon and the Swift 6.2+ manifest; its model is an explicit, approximately 615 MB installation. TTS and diarization traits are disabled.
- Old settings keep Whisper. Translation or an explicitly selected language outside Parakeet's 25 European languages selects Whisper, with an explanation. A missing selected model prompts installation rather than silently choosing another recognizer.
- Inference uses `AsrModels.loadLocal`, never a download-capable model loader. The model directory comes from the SDK's canonical cache-folder metadata, which differs from its remote repository name.
- Each Parakeet snapshot uses a fresh decoder state behind a serial gate. It returns one provisional full-recording segment. The controller replaces earlier guesses and keeps decoding from sample zero until finalization; it cannot append duplicate prefixes using unstable timestamps.
- Closed provisional chunks can start cleanup while recording. Revised or shortened snapshots cancel stale cleanup, including when no closed chunks remain. Stop retains the existing two-second cleanup deadline and conservative fallback.
- Cancellation is checked before and after model execution. An individual Core ML call may finish before cancellation is observed; its result is discarded. The runner's session guard prevents a cancelled recording from pasting into a later one.
- Both live and file decoding use one shared factory and backend-aware pipeline cache. The duplicate live-only Whisper loader was removed. Settings explain automatic language handling and expose installation/readiness for the chosen engine.

## Live replay evidence

[Raw results, transcripts, audio hashes and binary/lockfile provenance](../Experiments/EngineComparison/results/live-replay.json).

Eight controlled clips, two stop delays, two engines: **32 live replays**, one run per case/delay/engine. Seven speech clips are synthetic, including a deterministic noise variant; the eighth is silence. They are the same frozen inputs used in the earlier comparison. Human French and Portuguese recordings were measured in that earlier batch study, not this live replay.

Both processes used automatic language handling, Casual mode, `qwen3.6:35b` cleanup, no personal dictionary or snippets, and warmed models. Engines ran sequentially on this Mac. Replay delivers samples in real time in 100 ms frames to the production `LiveTranscriptionController`; the production `IncrementalRewriter` consumes updates and finalizes the transcript.

Times are **stop to final cleaned text**, in seconds. Stop occurs at the end of the source audio file, or 0.7 seconds later. These measurements exclude microphone capture, the hotkey, destination checks, clipboard insertion and the receiving application's response.

| Clip | Whisper, 0 s | Parakeet, 0 s | Whisper, +0.7 s | Parakeet, +0.7 s |
|---|---:|---:|---:|---:|
| Long English, 38.93 s | 0.896 | 0.793 | 0.734 | 0.528 |
| Short English, 0.83 s | 0.039* | 0.192 | 0.005* | 0.034 |
| Numbers/name/negation | 0.860 | 0.367 | 0.083 | 0.110 |
| Spoken correction | 1.012 | 0.405 | 0.021 | 0.013 |
| French | 0.947 | 0.617 | 0.199 | 0.183 |
| Portuguese | 0.954 | 0.399 | 0.245 | 0.247 |
| Noisy English | 0.878 | 0.320 | 0.283 | 0.456 |
| Silence | 0.022 | 0.022 | 0.029 | 0.033 |

*Whisper returned no words for “What changed?”. Its short-phrase timing is not a successful transcription speed advantage. Parakeet returned the phrase at both stop delays.*

Parakeet's raw transcripts had zero normalized word errors on six speech clips; the Portuguese clip retained the earlier `Envi`/`Envie` error (one of 14 words). Whisper had zero normalized word errors on six speech clips, including Portuguese, and missed the two-word short phrase. Both live paths returned empty text for silence. Neither had a cleanup deadline fallback. Parakeet's Portuguese cleanup used the conservative model fallback at both stop delays, preserving the raw wording. Normalization follows the earlier scorer's Unicode/case/punctuation and limited number/currency equivalences.

Both engines also passed a real-model cancellation check on the long clip: start decoding, cancel after 20 ms, reject the cancelled result, then decode again and require an exact match to the pre-cancellation batch transcript.

All 264 automated tests in 42 suites pass. The suite covers provisional replacement, fresh audio after restart, cache invalidation when switching engines, stale cleanup cancellation during recording, fallback to file transcription, destination changes, cancellation before insertion, and result recovery when paste/history fails. These use controlled sources and inserters; they do not establish that a physical microphone and a target application's UI paste were manually exercised.

## Limits and next work

These are small local spot checks, not population accuracy or latency guarantees. Warm setup and a high-memory Mac favor both models. Background noise, accents, code-switching, unusual names and extended dictation need broader validation. Whole-recording Parakeet snapshots redo more work as recordings grow; the 39-second case passed, but very long sessions need profiling before replacing the strategy with overlapping windows and careful reconciliation.

Keep Whisper available for language coverage and translation. Next, evaluate vocabulary bias on names and identifiers, followed by speech activity detection on real quiet speech and background noise. Changing the default should follow broader real-user evidence.

## Reproduction

Prepare the frozen corpus using `Experiments/EngineComparison/corpus.py prepare`. Install both models explicitly and build `AlowdBench` in release mode. Use the existing benchmark environment variables, plus:

```sh
ALOWD_BENCH_E2E=1 ALOWD_BENCH_BACKEND=parakeet_ultra \
ALOWD_BENCH_LANGUAGE=auto ALOWD_BENCH_SYNTHETIC=1 \
ALOWD_BENCH_MODE=my_voice_casual ALOWD_BENCH_OLLAMA_MODEL=qwen3.6:35b \
ALOWD_BENCH_RUNS=1 ALOWD_BENCH_JSON=1 ALOWD_BENCH_CANCEL_CHECK=1 \
.build/release/AlowdBench .build/engine-corpus/long-en.wav \
.build/engine-corpus/short-en.wav .build/engine-corpus/values-en.wav \
.build/engine-corpus/repair-en.wav .build/engine-corpus/french.wav \
.build/engine-corpus/portuguese.wav .build/engine-corpus/noise-en.wav \
.build/engine-corpus/silence.wav
```

Repeat with `ALOWD_BENCH_BACKEND=whisper`. Without `ALOWD_BENCH_PAUSE`, both delays run. `ALOWD_BENCH_PROFILE` can point to a separate model profile; it changes only model lookup, not the user's saved settings. The benchmark reads local rewrite settings and requires Ollama cleanup to be enabled. It neither records the microphone nor pastes text or writes history.
