# Speech engine comparison — 3 December 2026

## Decision

**The batch study identified Parakeet Ultra as an opt-in fast backend candidate. The follow-up [live integration report](parakeet-live-integration-2026-12-03.md) documents Alowd 0.4.0’s optional backend and replay results; Whisper remains the default.** The local batch decoding advantage is large, including on public human recordings. These results do not establish equivalent gains in stop-to-paste time or broad accuracy superiority.

Alowd 0.3.0 was published through [PR #2](https://github.com/nboai2026/alowd/pull/2), merged at `6929e975b19593bba712bc201825a87a5e90a01b`. [Its PR checks](https://github.com/nboai2026/alowd/actions/runs/47055426303) and [main's post-merge checks](https://github.com/nboai2026/alowd/actions/runs/47056300875) passed. The initial comparison lived in a separate package and did not change the production speech engine or dependency graph. The later 0.4.0 integration adds the optional dependency through a Swift 6.2 manifest.

## Setup

- Existing Alowd `WhisperKitTranscriptionEngine`, WhisperKit 0.18.0, full-precision Whisper large-v3 Turbo.
- FluidAudio 0.18.5, Parakeet Ultra, with TTS and diarization traits disabled. FluidAudio's SDK source is Apache 2.0 licensed; model files are downloaded separately and are not redistributed here.
- Both engines use automatic language handling and their default compute configuration. Each engine runs alone in its own process, sequentially, with an identical warm-up clip per corpus. No Ollama rewrite, dictionary, microphone, clipboard, or history is involved.
- This Mac reports macOS 26.6.2, 64 GiB physical memory and 18 logical processors. Tests ran on AC power. Source revision, SDK versions, executable hash, lockfile hash and setup measurements are in [setup.json](../Experiments/EngineComparison/results/setup.json).
- **12 controlled cases × 3 runs × 2 engines = 72 decodes.** One public JFK recording; eight generated EN/FR/PT cases; quiet and deterministic 10 dB noise variants; silence. Generated voices: Samantha/en_US, Thomas/fr_FR, Joana/pt_PT.
- **6 public human cases × 3 runs × 2 engines = 36 decodes.** First three FLEURS validation rows each for French and Brazilian Portuguese, selected before seeing either engine's outputs. The test-row endpoint exceeded its scan-size limit. These are validation spot checks, not an assertion that either model has never seen the data.

## Speed

Warm **batch file-to-text**, including file reading/conversion. Medians below are over matched clips/runs, not a real-time replay or an app insertion measurement.

| Input | Whisper Turbo | Parakeet Ultra | Batch speed ratio |
|---|---:|---:|---:|
| Public JFK, 11 s | 0.806 s | 0.046 s | 17.4× |
| Synthetic English, ~4 s | 0.704 s | 0.040 s | 17.8× |
| Synthetic long English, 38.9 s | 2.174 s | 0.132 s | 16.4× |
| Quiet English | 0.705 s | 0.039 s | 18.2× |
| Noisy English, 10 dB | 0.704 s | 0.039 s | 18.1× |
| Human French, 3 clips | 1.127 s | 0.069 s | 16.3× |
| Human Brazilian Portuguese, 3 clips | 0.869 s | 0.052 s | 16.8× |

The first Whisper setup took 94.56 seconds. The first Parakeet setup took 195.47 seconds **including model downloads**. Later cached setups for the human corpus took 0.74 seconds and 0.18 seconds respectively. The first-use numbers cannot be compared as pure model-loading performance.

Process peak RSS in the cached human runs was approximately 290 MB for Whisper and 150 MB for Parakeet. Initial controlled runs peaked higher (1.55 GB and 699 MB). These are process high-water marks including setup, not complete model/device memory or steady-state app RAM. Energy and battery drain were not measured.

## Accuracy and failure cases

| Set | Whisper normalized WER | Parakeet normalized WER |
|---|---:|---:|
| Public JFK | 0% | 0% |
| Public human French, 3 clips | 6.60% | 6.60% |
| Public human Brazilian Portuguese, 3 clips | 11.86% | 8.47% |
| Synthetic French | 0% | 0% |
| Synthetic European Portuguese | 0% | 7.14% |
| Synthetic technical identifiers | 36.36% | 36.36% |

The public-human values are corpus-level edit counts divided by reference word counts, with each clip repeated three times. **Six distinct clips are too few for a general accuracy ranking.** Brazilian Portuguese does not establish accuracy on European Portuguese microphones or accents. FLEURS references may also differ from everything spoken in a recording; inspect raw outputs before diagnosing individual errors.

Concrete controlled observations:

- The 0.83-second “What changed?” request was blank in all three Whisper runs and correct in all three Parakeet runs.
- On two seconds of digital silence, Whisper produced five inserted words across three runs; Parakeet produced none. WER is undefined for a zero-word reference, so these are reported as insertions rather than an artificial 0%.
- Both models retained the tested amounts, recipients and negation in the controlled value/repair cases.
- Both failed exact technical spelling. Whisper rendered `invoiceId` as “invoice ID”; Parakeet rendered it as “invoice side.” Both split `WidgetCore`. Changing ASR alone does not solve identifier accuracy.
- Parakeet wrote “Envi” instead of “Envie” in the synthetic European Portuguese case, despite better aggregate WER on these particular Brazilian Portuguese human clips. Do not infer language-wide behavior from either tiny subset.

Normalization is identical for both engines: Unicode NFKC, case folding, punctuation splitting, limited equivalence for fifty/cinquante/cinquenta/50, and currency expansion such as `$50` → `50 dollars`. Different values and currencies remain distinct. Raw output and critical-term checks are retained alongside WER.

## Next production experiment

1. Add Parakeet as an explicitly selected backend for its supported languages, keeping Whisper available. Account for the SDK's Swift 6.2 integration features without silently breaking the app's existing toolchain support.
2. Integrate it with the current single-capture session lifecycle, cancellation and recovery. Validate segment/word timing and final-window overlap; do not reuse Whisper's segment-confirmation assumptions without testing them.
3. Replay this corpus through **live** dictation and incremental cleanup, recording actual stop-to-final timing, deadline/model fallbacks and any dropped or duplicated words. Batch ratios alone cannot predict this result.
4. Evaluate dictionary/vocabulary biasing for names and identifiers, plus speech VAD for silence/noise. Protect quiet speech and meaningful negation with regression controls.
5. Expand to consented real microphone recordings before changing defaults. Include European Portuguese, code-switching, Bluetooth and noisy rooms; review final text as well as ASR WER.

## Reproduce and inspect

[Benchmark source and commands](../Experiments/EngineComparison/README.md), [controlled results](../Experiments/EngineComparison/results/controlled.json), [human results](../Experiments/EngineComparison/results/human.json), and [frozen manifests and attribution](../Experiments/EngineComparison/results/README.md). All coverage checks report complete, with three runs per case and no duplicate run records. The optimized Swift benchmark built successfully, and six Python scoring tests pass.

FLEURS data attribution: [Google FLEURS dataset](https://huggingface.co/datasets/google/fleurs), [original paper and authors](https://arxiv.org/abs/2205.12446), [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Audio was normalized to 16 kHz mono; references were preserved. Audio and model weights remain in ignored local caches.
