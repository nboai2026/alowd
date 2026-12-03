# Recorded comparison — 3 December 2026

These files contain public/synthetic references, model outputs, metrics, frozen audio manifests and setup observations. Audio files and model weights stay outside Git in `.build/`.

- `controlled.json` / `controlled-manifest.json`: 12 controlled cases, three runs per engine. Eleven synthetic/derived/silence cases and one public JFK human recording.
- `human.json` / `human-manifest.json`: first three FLEURS validation rows for French and Brazilian Portuguese, three runs per engine.
- `setup.json`: engine initialization observations and reproducibility metadata; the first Parakeet setup allowed model downloads and must not be compared directly with cached startup.

FLEURS references retain **CC BY 4.0**, rather than the repository's MIT license. Attribution: Google FLEURS dataset; [dataset card and authors](https://huggingface.co/datasets/google/fleurs), [original paper](https://arxiv.org/abs/2205.12446), [license](https://creativecommons.org/licenses/by/4.0/). Audio was converted to 16 kHz mono for evaluation; the references were preserved. The selected subset is recorded by config, split, row index and dataset ID in the manifest. Model outputs may differ from the references and are not authoritative transcriptions.

These are small spot checks, not general accuracy estimates or confidence intervals. Repeating a clip three times does not create three independent speech samples. See [the comparison report](../../../docs/engine-comparison-2026-12-03.md) for boundaries and conclusions.
