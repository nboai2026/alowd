# Alowd 0.3.0 upgrade notes

Implements the first release of upgrades from the [3 December audit](app-audit-2026-12-03.md). The original audit remains a snapshot of the previous version.

## Results and accuracy

- Conservative rule cleanup preserves literal “like” and “you know”; path-word conversion runs only in Prompt mode.
- Raw applies the same explicit dictionary corrections with Ollama on or off. Other modes protect snippet payloads during cleanup and restore their original text and formatting afterward. Snippet matching respects word boundaries and avoids cascading substitutions.
- Rewrite validation rejects empty output and changes to detected numeric values, currencies, proper names, paths, URLs, email addresses, identifiers, flags, quoted strings, and negation. Explicit correction cues permit removal of superseded values. These checks reduce risk; they do not establish complete semantic equivalence or identify every proper noun.
- Unknown transcription confidence is represented as missing rather than 100%.

## Speed and lifecycle

- Incremental cleanup has a shared two-second budget for work remaining after the transcript finishes. Completed prefetched chunks are reused; unfinished chunks use conservative cleanup. This does not cap speech decoding, disk I/O, or actual target-app paste time.
- The deadline releases the caller even when a processor ignores cancellation. Cancelled sessions cancel queued rewrites and cannot reset a newer session's state.
- Speech-model preparation starts before recording. The app distinguishes preparation from readiness and blocks recording until preparation succeeds. This moves cold model preparation out of the first recording; it does not eliminate compilation cost.
- The E2E benchmark no longer loads an unused second speech model. Its output now records model-fallback and deadline-fallback chunk counts and explicitly excludes actual pasting.

## Insertion and recovery

- Recording captures the destination process and, when Accessibility exposes it, the focused element identity. A changed destination prevents automatic pasting; the app does not activate an old app or retry blindly.
- Unreadable fields can only be checked at the process level. Posting Cmd+V is still not proof that the destination accepted text, so success copy says “Paste sent.”
- The latest completed result survives in memory if both insertion and history persistence fail. Storage failures are visible, with Copy Result and Open History actions. Copy it before quitting if storage is unavailable.
- Escape remains active throughout recording and processing. Error messages stay visible until dismissed.

## UI/UX

- Settings → Writing profiles chooses Raw, Casual, Professional, or Prompt per app. Open an app and refresh the list to configure it. Profiles are frozen when recording begins; no surrounding text or browser history is read.
- The recording overlay identifies the active style. Processing distinguishes Finishing speech, Cleaning up, and Sending paste.
- Setup guidance shows microphone, Accessibility, model installation, and first preparation steps.
- The icon-only cancel action has an explicit accessibility label. Full rendered UI, VoiceOver and cross-app paste verification remain manual checks.

## GitHub and packaging

- Local CI configuration uses the supported macOS 26 image and explicitly selects Xcode 26.6, consistent with the [runner image inventory](https://github.com/actions/runner-images/blob/main/images/macos/macos-26-arm64-Readme.md). Cache keys include architecture and Xcode version. CI also packages the release app, lints its plist and verifies signing.
- Packaging produces version 0.3.0 and embeds the source revision, including a dirty marker for uncommitted source.
- This is still an ad-hoc signed local build. Developer ID signing, notarization and automatic updates are separate release tasks. Rebuilding may require renewing Accessibility permission as described in the README.
- GitHub checks must pass for the release PR before merging. Local packaging does not install the app into Applications; installing and launching it is a separate step.

## Validation

The synthetic fixture is [rewrite-safety.json](fixtures/rewrite-safety.json); it contains invented examples and no private transcripts.

- **257 tests in 41 suites passed**, including new destructive-rewrite, snippet integrity, destination-change, double-failure recovery, app-profile, deadline, uncooperative-processor, and cancellation coverage.
- **240 local-model evaluations** completed using `qwen3.6:35b`: eight synthetic cases × three writing modes × ten runs. All defined content checks passed. Recorded request failures and model-guard fallback chunks were both zero. Median rewrite time was 1.09 seconds; maximum was 1.93 seconds. The rewrite-only harness does not separately label deadline fallbacks. These are narrow content checks, not general accuracy or semantic-equivalence scores. See [results](fixtures/rewrite-safety-results-2026-12-03.json).
- **Standard release build and packaging passed**, without the no-debug-info workaround used during the original audit. `plutil -lint`, `codesign --verify --deep --strict`, and the ZIP integrity check passed. The bundle reports version `0.3.0`, revision `397148a-dirty`, and architecture arm64. It is delivered in `dist/Alowd-0.3.0.zip` and `dist/Alowd.app`.
- The **final E2E benchmark** replayed the public 11-second JFK fixture three times with English, casual mode, Whisper Turbo, and `qwen3.6:35b`. Stop-to-final text took **0.83, 0.71, and 1.05 seconds**; both model and deadline fallback counts were zero. This excludes a **0.7-second pre-stop pause**, actual pasting, and history persistence. The benchmark differs from the old harness by eliminating an unused model instance, so these runs do not establish a controlled percentage speedup.
- **Recognition variability remains:** two of the three streaming runs added one “you” relative to batch output (4.5% WER against that batch transcript); the third matched it. Speech recognition and streaming confirmation policy were not changed in this release. This is a reason to evaluate overlap/agreement-based streaming on a larger real-audio corpus, rather than claiming accuracy improvements from one public clip.
- `git diff --check`, shell syntax, fixture JSON, and package metadata checks passed. No new app was launched or installed into Applications. Full rendered UI, real-app paste acceptance, microphone switching and VoiceOver still need hands-on smoke testing; the earlier UI automation connection was unavailable.

## Remaining experiments

FluidAudio/Parakeet, a WhisperKit 1.x migration, true speech VAD, decoder vocabulary prompting, SQLite history, browser-domain routing, bounded field context, selected-text voice editing, and a unified main window remain separate changes. They need direct evaluation and compatibility checks; the default speech backend and local-only processing policy have not changed.
