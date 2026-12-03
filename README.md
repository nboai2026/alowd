# Alowd

**Talk instead of typing, on any Mac app — without a single byte leaving your machine.**

Press a hotkey, speak, and your words appear wherever your cursor is. Alowd transcribes on-device with [WhisperKit](https://github.com/argmaxinc/WhisperKit), learns the words you actually use, and costs nothing. No account, no subscription, no audio uploaded anywhere.

<!-- TODO before publishing: a ~15s demo GIF here. It is the single highest-converting
     element of this README — record dictating into Slack or a code editor, showing the
     overlay with live text, then the pasted result. -->

![Platform](https://img.shields.io/badge/macOS-14%2B-black)
![Swift](https://img.shields.io/badge/Swift-6-orange)
![License](https://img.shields.io/badge/license-MIT-blue)
![Offline](https://img.shields.io/badge/network-none-brightgreen)

## Why

Dictation on macOS makes you pick between three bad options: Apple's built-in dictation has no custom vocabulary and no formatting; the good cloud apps stream your microphone to someone else's servers for $15/month; the good local apps cost money and stop short of learning your vocabulary.

Alowd is free, open source, and fully offline — and it still does the thing that makes paid dictation worth paying for: **it learns the words it keeps getting wrong**.

## Features

- **Dictate anywhere** — a global hotkey inserts text into whichever app has focus. Toggle mode or hold-to-talk.
- **Streaming transcription and cleanup** — work starts while you speak. Remaining incremental cleanup has a two-second budget after transcription finishes, with conservative cleanup for unfinished chunks.
- **Live overlay** — a floating pill shows input levels and a live partial transcript while you speak, so you always know it is listening.
- **Learns your vocabulary** — after inserting, Alowd checks whether you corrected a word, and offers to remember it. Names, jargon, file paths, product names. Every suggestion is reviewed by you before it is kept.
- **Personal dictionary** — add words and phrases by hand, define misspelling → correction rules, import/export CSV.
- **History and recovery** — searchable dictations grouped by day, with word count and streak stats. If the destination changes, Alowd keeps your result instead of pasting into another field. Copy Last Result also works when saving History fails; storage errors stay visible.
- **Writing modes** — raw, casual, professional, or agent-prompt (which preserves paths, commands, and identifiers verbatim).
- **Per-app writing styles** — choose a default style for each app in Settings → Writing profiles. The style is chosen when recording starts, without reading screen content.
- **Consistent personal rules** — explicit dictionary corrections apply with Ollama on or off, including Raw mode. Other modes expand snippets verbatim, protecting their formatting and code from cleanup.
- **Any language** — Whisper is multilingual. English, French, Spanish, Portuguese and German are in the picker (auto-detect too); dictate in your language and get it back, or have it translate to English as you speak. Auto-detect can misjudge short or noisy clips — pick the language explicitly if you always speak the same one.
- **Model picker** — Large v3 Turbo by default (most accurate), down to `base` for older Macs.
- **Optional local rewrite** — if you run [Ollama](https://ollama.com), Alowd can clean up transcripts with a local LLM. Localhost only; falls back instantly if it is slow or unavailable.

## Optional Parakeet Ultra

On Apple silicon with Swift 6.2+, Settings → Speech engine offers **Parakeet Ultra** alongside Whisper. Select it and explicitly install its approximately 615 MB model. Downloads happen only during installation; transcription loads local weights. Whisper remains the default for existing and new profiles.

Parakeet handles 25 European languages automatically. Translation and an explicitly selected unsupported language use Whisper, with an explanation in Settings and the menu. Install the selected Whisper model if you use these options. Older toolchains build the Whisper-only app using `Package.swift`; `Package@swift-6.2.swift` pins FluidAudio 0.18.5 and excludes TTS and diarization.

Live Parakeet results are provisional snapshots of the full recording. Closed sentences can be rewritten speculatively, but a final decode replaces the snapshot rather than appending it. This prevents duplicate prefixes and preserves corrections. Benchmark findings and limits are in [the batch comparison](docs/engine-comparison-2026-12-03.md) and [the live integration report](docs/parakeet-live-integration-2026-12-03.md).

## Install

Requires macOS 14+ (Apple Silicon strongly recommended) and Xcode 16+ to build.

```bash
git clone https://github.com/nboai2026/alowd.git
cd alowd
Scripts/package-app.sh
```

Drag `dist/Alowd.app` to `/Applications` and launch it. Alowd lives in your menu bar; the default hotkey is `Control` + `Option` + `Space`.

On first launch, pick **Install Selected Speech Model** from the menu. It downloads Large v3 Turbo (about 1.6 GB) from `huggingface.co`, once. After downloading, Alowd prepares the model before enabling recording. Wait for **Speech model ready** in the menu bar; the first preparation after installing or rebuilding can take a few minutes while macOS compiles the model for the Neural Engine. Later preparations are generally much faster.

### Recommended setup

What the fast, cleaned-up experience needs beyond the install above:

1. **Grant permissions** when asked: Microphone, and Accessibility (so Alowd can paste).
2. **Transcription model:** Large v3 Turbo, which "Install Recommended" already gives you. On an older or 8 GB Mac, pick Small or Base in Settings → Speech engine instead.
3. **Cleanup (optional, recommended):** install [Ollama](https://ollama.com) and pull a model that fits your Mac's memory. Then, in Settings → Ollama rewrite, turn on **Rewrite with local Ollama** and put the model's name in **Model**:

   | Your Mac's memory | Model | Notes |
   |---|---|---|
   | 48 GB or more | `qwen3.6:35b` | Best cleanup: keeps your wording and removes fillers and false starts. Uses ~23 GB. |
   | 16–32 GB | `qwen3:4b-instruct-2507-q4_K_M` | Faster, edits a little more aggressively. Uses ~3 GB. |

   ```bash
   ollama pull qwen3:4b-instruct-2507-q4_K_M
   ```

   Not `qwen3:4b`: that one is a thinking model that never gets to the answer. Without Ollama, Alowd still removes "um"/"uh" with simple rules.
4. **Mode:** "Casual" for everyday writing, "Prompt" when dictating to an AI agent. Per-app styles can switch to Professional in Mail or Prompt in your editor automatically.

### Recovering a result

Escape cancels recording or processing. If you change the focused app or readable text field before cleanup finishes, Alowd keeps the result and shows **Copy Result** and **Open History**. Error messages remain until dismissed. “Paste sent” means Alowd sent the paste shortcut; apps with unreadable fields cannot confirm that it appeared. If History cannot be saved, copy the result before quitting Alowd.

Laptops dictate noticeably slower on battery with Low Power Mode on, which throttles the GPU and Neural Engine.

<details>
<summary>Running from source, and notes on unsigned builds</summary>

```bash
swift build && swift run AlowdApp
swift test
```

Because the bundle is ad-hoc signed rather than notarized, macOS may block the first double-click: right-click the app and choose **Open**, then confirm. macOS ties Microphone and Accessibility permissions to an app's signature, and every rebuild produces a new ad-hoc signature — so after rebuilding, dictation transcribes but silently stops pasting. Toggling the checkbox is not enough: **remove Alowd from System Settings → Privacy & Security → Accessibility with the “–” button, then add the rebuilt `.app` again**, because the stale entry still looks enabled. Using the packaged `.app` (rather than `swift run`) keeps grants stable between rebuilds of the same binary.
</details>

## Permissions, and what Alowd deliberately does not ask for

| Permission | Why |
|---|---|
| **Microphone** | To record while you dictate. |
| **Accessibility** | To paste into the focused app, and to check whether you corrected a word. |

Alowd does **not** request Input Monitoring. The global hotkey uses Carbon's `RegisterEventHotKey`, which registers one specific key combination with the system rather than tapping the keyboard stream — **there is no keylogging capability anywhere in this codebase**, by construction rather than by promise.

## Privacy

The honest version, including the parts that are not perfect:

- **No network.** Transcription, rewriting, and learning all happen on your Mac. The only egress is the model download you trigger yourself, plus Ollama on `127.0.0.1` if you enable it. There is no telemetry, no analytics, no account.
- **Developer benchmarks are separate.** The optional [speech-engine comparison](Experiments/EngineComparison/README.md) has explicit SDK, model, and public-dataset downloads. It never reads your dictation history or personal dictionary and does not change the app's dependencies or default engine.
- **Your data is plain files** in `~/Alowd/` — transcript history, dictionary, snippets. Readable by you, and by anything else with access to your home directory. Nothing is encrypted; treat it like your Documents folder.
- **Text passes through the clipboard.** Insertion writes to the pasteboard and synthesizes Cmd+V, restoring your previous clipboard (including images and files) afterward. Transcripts are marked with the [nspasteboard.org](http://nspasteboard.org) transient/concealed types so well-behaved clipboard managers skip recording them.
- **Vocabulary learning reads the field it pasted into**, once, shortly after inserting — and refuses to look if you have switched apps, if the field is a password field, if macOS secure input is active, or if the field no longer contains the text Alowd inserted. Only corrections *inside* the dictated text are ever considered; anything you type before or after it is ignored. Settings → Privacy turns the feature off entirely.
- **Raw audio is discarded** after transcription unless you turn retention on.

Found a security problem? Please open an issue, or see [SECURITY.md](SECURITY.md).

## How it compares

| | Alowd | Wispr Flow | superwhisper | Apple Dictation |
|---|---|---|---|---|
| Runs on-device | ✅ | ❌ cloud only | ✅ | ✅ |
| Price | Free, MIT | $15/mo | Paid tiers | Free |
| Custom dictionary | ✅ | ✅ | ✅ | ❌ |
| Learns from your corrections | ✅ | ✅ | ❌ | ❌ |
| History + stats | ✅ | ✅ | ✅ | ❌ |
| Live transcript overlay | ✅ | ✅ | ✅ | ✅ |
| Open source | ✅ | ❌ | ❌ | ❌ |

Wispr Flow is a genuinely good product and the inspiration for this one; it is a hosted service with a team behind it, and this is a free local alternative with different tradeoffs. Comparisons above reflect publicly documented features as of July 2026.

## Contributing

Issues and pull requests are welcome — see [CONTRIBUTING.md](CONTRIBUTING.md). The codebase is small and layered: `Sources/AlowdCore` holds all logic behind protocol seams with fakes in tests, and `Sources/AlowdApp` is SwiftUI plus the composition root. `swift test` runs the regression suite and should stay green. `docs/stt-benchmark.md` explains `AlowdBench`, which measures how long you wait after stopping.

## Credits

Parakeet Ultra uses [FluidAudio](https://github.com/FluidInference/FluidAudio) (Apache 2.0).

Built on [WhisperKit](https://github.com/argmaxinc/WhisperKit) by [Argmax](https://www.takeargmax.com) (MIT), which does the hard part.

## License

MIT — see [LICENSE](LICENSE).
