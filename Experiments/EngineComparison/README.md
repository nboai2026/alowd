# Shared-audio speech engine comparison

This optional Swift 6.2+ package compares Alowd's existing Whisper Turbo backend with FluidAudio 0.18.5 / Parakeet Ultra. The app's package, model selection, settings, and dependencies are unchanged. Run each engine in a separate process, sequentially, so they do not compete for model memory or inference resources.

## Prepare and run

Run from the repository root on an Apple Silicon Mac. Alowd's Whisper Turbo model must already be installed. The corpus uses installed macOS voices and the public JFK fixture from the root package's WhisperKit checkout. No microphone, dictation history, or personal dictionary is used.

```sh
swift build -c release --package-path Experiments/EngineComparison
python3 Experiments/EngineComparison/corpus.py prepare .build/engine-corpus
```

Find the executable under the path printed by `swift build -c release --package-path Experiments/EngineComparison --show-bin-path`. With the Swift Build engine used here, it is `Experiments/EngineComparison/.build/out/Products/Release/AlowdCompare`.

```sh
Experiments/EngineComparison/.build/out/Products/Release/AlowdCompare \
  --engine whisper --manifest .build/engine-corpus/corpus.json --runs 3 \
  > .build/engine-corpus/whisper-auto.jsonl

# Explicit first-use model download (~630 MB); subsequent runs omit the flag.
Experiments/EngineComparison/.build/out/Products/Release/AlowdCompare \
  --engine parakeet-ultra --manifest .build/engine-corpus/corpus.json --runs 3 \
  --download-model --model-cache .build/engine-models \
  > .build/engine-corpus/parakeet-ultra.jsonl

python3 Experiments/EngineComparison/corpus.py score \
  .build/engine-corpus/corpus.json \
  .build/engine-corpus/whisper-auto.jsonl .build/engine-corpus/parakeet-ultra.jsonl \
  --output .build/engine-corpus/results.json

python3 -m unittest discover -s Experiments/EngineComparison -p 'test_*.py'
```

`--language en` evaluates only English cases with Whisper explicitly pinned to English, closer to a fixed-language user setup. Without this flag both engines use automatic language handling. Keep these policies in separate result groups.

The manifest freezes each WAV's SHA-256 hash. Decoding rejects changed files, and the scorer rejects inconsistent references, labels, hashes, or duplicate runs. Coverage reports missing cases and inconsistent run sets. Preserve the corpus when rerunning; regenerating speech can produce different audio even with the same text.

### Public human spot checks

```sh
python3 Experiments/EngineComparison/corpus.py prepare-fleurs .build/engine-fleurs
```

Repeat the two engine commands with this manifest, and score their logs separately against it. This downloads the first three **validation** rows for French (`fr_fr`) and Brazilian Portuguese (`pt_br`) from [Google FLEURS](https://huggingface.co/datasets/google/fleurs), [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Attribution: Google FLEURS dataset; the dataset card links the original paper and authors. Audio is normalized to 16 kHz mono; source dataset IDs, row indices, references and resulting audio hashes are preserved in the manifest. No samples are selected by model performance. The test-row API exceeded its scan-size limit during this evaluation, so this uses validation rows and does not claim they are unseen by either model. Brazilian Portuguese results do not establish European Portuguese microphone accuracy.

## Measurement boundaries

- Warm **batch file-to-text**, including file conversion; no cleanup, streaming replay, keyboard/clipboard insertion, or history. Faster batch decoding does not establish faster streaming stop-to-paste.
- Initialization/download time is separate. A shared clip warms each engine before measured runs. Record OS, memory, processor count and process peak RSS; the latter includes setup and is not steady-state model memory.
- The 12 cases include one public human recording, synthetic EN/FR/PT speech, short and long input, a quiet variant, deterministic 10 dB noise, and silence. Most cases are synthetic and cannot establish real microphone or accent accuracy.
- WER normalization uses Unicode NFKC, case folding, punctuation splitting, the same limited equivalence for “fifty”, “cinquante”, “cinquenta” and “50”, and currency-symbol expansion (`$50` → `50 dollars`, `€50` → `50 euros`). Values and currencies remain distinct. Inspect missing critical terms and raw output too. On silence, WER is undefined; inserted-word count exposes hallucinations instead of assigning an artificial 0%.
- Repair cases are scored as verbatim ASR, retaining both superseded and corrected values. Final dictation cleanup is a separate evaluation.
- Run on the same power mode, idle hardware and corpus; use matched cases, not headline SDK benchmarks, to choose the next backend experiment.

## References

[FluidAudio source and licenses](https://github.com/FluidInference/FluidAudio/tree/v0.18.5), [ASR setup](https://github.com/FluidInference/FluidAudio/blob/v0.18.5/Documentation/ASR/GettingStarted.md), [Parakeet Ultra](https://github.com/FluidInference/FluidAudio/blob/v0.18.5/Documentation/ASR/ParakeetUltra.md), [offline model loading](https://github.com/FluidInference/FluidAudio/blob/v0.18.5/Documentation/ASR/ManualModelLoading.md).

The optional SDK disables its TTS/diarization traits. SwiftPM may still download SDK binary artifacts during dependency resolution; this does not add them to Alowd's production package. Model inference is local; only explicit model installation uses network downloads.
