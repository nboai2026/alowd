#!/usr/bin/env python3
"""Build isolated main/prompt/combined benches; run synthetic quality and E2E evals.

python3 Scripts/evaluate-self-corrections.py build
python3 Scripts/evaluate-self-corrections.py quality
python3 Scripts/evaluate-self-corrections.py audio
python3 Scripts/evaluate-self-corrections.py e2e
python3 Scripts/evaluate-self-corrections.py score

All generated fixtures, WAVs, binaries, raw outputs and scores stay gitignored.
No app packaging, profile writes, history reads, or changes to main are needed.
"""
import argparse
import collections
import io
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import statistics
import subprocess
import tarfile
import wave

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "docs/superpowers/eval"
BASE = "4e5e3abbac72a990e3732914d2bec23b04efa98f"
VARIANTS = ("main", "prompt", "combined")
MODES = ("my_voice_casual", "my_voice_pro", "prompt")

# These are invented dictations, with explicit semantic labels. Match phrases
# rather than one golden rewrite so punctuation/register changes can pass.
CASES = [
    dict(id="values", text="Maybe it should be Wednesday not Thursday, I think maybe three, no seven. It's actually Wednesday at seven.", required=["wednesday", "seven"], forbidden=["thursday", "three"], correction=True),
    dict(id="vacillation", text="Sometimes I repeat myself while deciding what to do, and I would say maybe, no, I don't think, no, maybe yes. Maybe we should agree.", required=["maybe we should agree"], forbidden=["i don't think", "maybe yes"], correction=True, hedge=["maybe we should agree"]),
    dict(id="recipient", text="Send it to Paul, sorry, to Pierre.", required=["pierre"], forbidden=["paul"], correction=True),
    dict(id="boundary", text="The meeting with the design team should be on Thursday at three. Actually, make that Wednesday at seven, and send the agenda to Pierre.", required=["wednesday", "seven", "pierre", "agenda"], forbidden=["thursday", "three"], correction=True),
    dict(id="uncertainty", text="I don't know if we can record a video, but maybe audio first. I don't know how difficult it is.", required=["video", "audio"], hedge=[["i don't know if", "i'm not sure if", "i am not sure if"], ["maybe", "could", "might"], ["i don't know how difficult it is", "unsure of the level of difficulty", "not sure how difficult"]]),
    dict(id="other-person", text="It's not Thursday, it's Wednesday. That's what I told the client when they asked about the meeting.", required=["not thursday", "wednesday", "client"]),
    dict(id="control", text="The design review is on Wednesday at seven. Please send the agenda to Pierre and include the budget, the delivery schedule, and the open questions. The client needs every detail before the meeting.", required=["wednesday", "seven", "pierre", "budget", "delivery schedule", "open questions", "client"]),
    dict(id="prompt-control", text='Use /tmp/WidgetCore and run swift test --disable-sandbox. Keep the identifier HTTPClient and the quoted string "Retry Later" exactly as written. Maybe we can review the output tomorrow if the build finishes.', required=["/tmp/widgetcore", "swift test --disable-sandbox", "httpclient", "retry later"], hedge=["maybe", "if the build finishes"], literals=["/tmp/WidgetCore", "swift test --disable-sandbox", "HTTPClient", '"Retry Later"']),
]

CASES += [{'id': 'vacillation-holdout',
  'text': "While deciding how to handle the release this week, I would say maybe, no, I don't "
          'think, no, maybe yes. Maybe we should postpone.',
  'required': ['maybe we should postpone'],
  'forbidden': ['maybe yes', 'agree'],
  'correction': True,
  'hedge': ['maybe we should postpone'],
  'once': ['maybe we should postpone']},
 {'id': 'unfinished-repair',
  'text': "I would say maybe, no, I don't think, no, maybe yes.",
  'required': ['maybe yes'],
  'forbidden': ["i don't think", 'agree'],
  'correction': True,
  'hedge': ['maybe yes'],
  'once': ['maybe yes']}]

# Final-value anchors should occur only once, rather than survive in both the
# abandoned attempt and its restatement.
for item in CASES:
    if item.get("correction"):
        item["once"] = item["required"]

LONG_BODY = (
    "The design team has finished the first review and the comments are ready for the next discussion. "
    "Please keep the budget, delivery schedule, and open questions together so the client can read every detail. "
    "The testing notes explain which devices were checked and which cases still need another look. "
    "I don't know if we can record a video, but maybe audio first would help everyone prepare. "
    "The support team needs a copy of the agenda before they can confirm who will join the call. "
    "We should leave enough time for questions and keep the original examples in the document. "
)
LONG_END = "The meeting with the design team should be on Thursday at three. Actually, make that Wednesday at seven, and send the agenda to Pierre."


def call(args, **kwargs):
    return subprocess.run([str(x) for x in args], check=True, **kwargs)


def prepare():
    DATA.mkdir(parents=True, exist_ok=True)
    (DATA / "cases.json").write_text(json.dumps(CASES, indent=2) + "\n")


def build(variants):
    prepare()
    revision = subprocess.check_output(["git", "rev-parse", BASE], cwd=ROOT, text=True).strip()
    (DATA / "baseline-revision.txt").write_text(revision + "\n")
    source = DATA / "build-src"
    source.mkdir(exist_ok=True)
    archive = subprocess.check_output(["git", "archive", BASE, "Package.swift", "Package.resolved", "Sources", "Tests"], cwd=ROOT)
    for variant in variants:
        shutil.rmtree(source / "Sources", ignore_errors=True)
        with tarfile.open(fileobj=io.BytesIO(archive)) as tar:
            tar.extractall(source)  # Trusted archive from this repository, never an upload.
        # The identical measurement harness runs against actual baseline code.
        shutil.copytree(ROOT / "Sources/AlowdBench", source / "Sources/AlowdBench", dirs_exist_ok=True)
        core = source / "Sources/AlowdCore/PostProcessing"
        if variant != "main":
            shutil.copy2(ROOT / "Sources/AlowdCore/PostProcessing/OllamaPostProcessor.swift", core)
        if variant == "combined":
            shutil.copy2(ROOT / "Sources/AlowdCore/PostProcessing/IncrementalRewriter.swift", core)
        manifest = {str(path.relative_to(source)): hashlib.sha256(path.read_bytes()).hexdigest()
                    for path in sorted((source / "Sources").rglob("*.swift"))}
        (DATA / f"source-{variant}.json").write_text(json.dumps(manifest, indent=2))
        command = ["swift", "build", "--disable-sandbox", "--cache-path", ROOT / ".build/cache", "--config-path", ROOT / ".build/config", "--security-path", ROOT / ".build/security", "--manifest-cache", "local", "--package-path", source, "--scratch-path", ROOT / ".build", "--product", "AlowdBench"]
        with (DATA / f"build-{variant}.log").open("w") as log:
            call(command, cwd=ROOT, env=dict(os.environ, CLANG_MODULE_CACHE_PATH=str(ROOT / ".build/ModuleCache")), stdout=log, stderr=subprocess.STDOUT)
        location = subprocess.check_output([str(x) for x in command + ["--show-bin-path"]], cwd=ROOT, env=dict(os.environ, CLANG_MODULE_CACHE_PATH=str(ROOT / ".build/ModuleCache")), text=True).strip().splitlines()[-1]
        binary = Path(location) / "AlowdBench"
        saved = binary.with_name(f"AlowdBench-{variant}")
        shutil.copy2(binary, saved)
        (DATA / f"binary-{variant}.txt").write_text(str(saved))
        print(f"built {variant}: {saved}", flush=True)


def run_bench(variant, kind, runs, paths=()):
    binary = (DATA / f"binary-{variant}.txt").read_text().strip()
    environment = dict(os.environ, ALOWD_BENCH_RUNS=str(runs), ALOWD_BENCH_VARIANT=variant)
    if kind == "quality":
        environment["ALOWD_BENCH_REWRITE_CASES"] = str(DATA / "cases.json")
    else:
        for path in paths:
            with wave.open(str(path)) as wav:
                if wav.getnframes() == 0:
                    raise RuntimeError(f"Cannot measure E2E latency with an empty WAV: {path}")
        environment.update(ALOWD_BENCH_E2E="1", ALOWD_BENCH_JSON="1", ALOWD_BENCH_SYNTHETIC="1", ALOWD_BENCH_OLLAMA_MODEL="qwen3.6:35b", ALOWD_BENCH_MODE="my_voice_casual", ALOWD_BENCH_PAUSE="0.7")
    with (DATA / f"{kind}-{variant}.log").open("w") as log:
        call([binary, *paths], cwd=ROOT, env=environment, stdout=log, stderr=subprocess.STDOUT)
    print(f"finished {kind} {variant}", flush=True)


def audio():
    prepare()
    # 41 s typical, plus 60-120 s cases near the user's long-dictation range.
    texts = {"short": CASES[3]["text"], "typical": LONG_BODY + LONG_END,
             "long-correction": LONG_BODY * 2 + LONG_END,
             "long-control": LONG_BODY * 2 + "The meeting is on Wednesday at seven, and the agenda goes to Pierre."}
    labels = {}
    for name, text in texts.items():
        path = DATA / f"{name}.wav"
        call(["say", "-r", "175", "-o", path, "--data-format=LEI16@16000", text])
        with wave.open(str(path)) as wav:
            duration = wav.getnframes() / wav.getframerate()
            if wav.getnframes() == 0:
                raise RuntimeError(f"say produced an empty WAV: {path}. Speech synthesis is unavailable in this runner; no latency measurement is valid.")
        if name.startswith("long-") and not 60 <= duration <= 120:
            raise RuntimeError(f"Expected a 60-120 s long fixture, got {duration:.2f} s: {path}")
        (DATA / f"{name}.txt").write_text(text + "\n")
        labels[path.name] = dict(text=text, required=["wednesday", "seven", "pierre"],
                                 forbidden=["thursday", "three"] if name != "long-control" else [],
                                 correction=name != "long-control", hedge=["i don't know if", "maybe"] if name != "short" else [])
    (DATA / "audio-labels.json").write_text(json.dumps(labels, indent=2))


def tokens(text):
    return re.findall(r"[\w']+", text.lower().replace("’", "'"))


def retention(reference, output):
    # Multiset recall counts repeated dictated words only as often as retained.
    source = collections.Counter(tokens(reference))
    kept = source & collections.Counter(tokens(output))
    return sum(kept.values()) / max(1, sum(source.values()))


def semantic_tokens(text):
    text = text.lower().replace("’", "'").replace("don't", "do not").replace("it's", "it is")
    number_words = dict(zero="0", one="1", two="2", three="3", four="4", five="5", six="6", seven="7", eight="8", nine="9", ten="10")
    return [number_words.get(word, word) for word in tokens(text)]


def occurrences(text, phrase):
    # Token boundaries matter: "no" must not match "know". Number formatting
    # and expanded contractions can change without changing the final value.
    haystack, needle = semantic_tokens(text), semantic_tokens(phrase)
    return sum(haystack[i:i + len(needle)] == needle for i in range(len(haystack) - len(needle) + 1))


def contains(text, phrase):
    return occurrences(text, phrase) > 0


def score(variants, quality_only=False):
    labels = {x["id"]: x for x in CASES}
    audio_path = DATA / "audio-labels.json"
    if audio_path.exists():
        labels.update(json.loads(audio_path.read_text()))
    records = []
    for kind in ("quality", "e2e"):
        for variant in variants:
            path = DATA / f"{kind}-{variant}.log"
            if not path.exists():
                continue
            for line in path.read_text().splitlines():
                if not line.startswith("EVAL "):
                    continue
                row = json.loads(line[5:])
                label = labels[row["case"]]
                out = row["output"]
                row["correction_resolved"] = (all(contains(out, p) for p in label.get("required", [])) and not any(contains(out, p) for p in label.get("forbidden", [])) and all(occurrences(out, p) == 1 for p in label.get("once", []))) if label.get("correction") else None
                row["hedge_kept"] = all(any(contains(out, alternative) for alternative in (p if isinstance(p, list) else [p])) for p in label["hedge"]) if label.get("hedge") else None
                row["retention"] = retention(row["raw"], out)
                row["meaning_kept"] = all(contains(out, p) for p in label.get("required", []))
                row["literals_kept"] = all(p in out for p in label["literals"]) if label.get("literals") else None
                records.append(row)
    grouped = collections.defaultdict(list)
    for row in records:
        grouped[row["kind"], row["variant"], row["case"], row["mode"]].append(row)
    summary = []
    for (kind, variant, case, mode), rows in sorted(grouped.items()):
        entry = dict(kind=kind, variant=variant, case=case, mode=mode, n=len(rows))
        for key in ("correction_resolved", "hedge_kept", "meaning_kept", "literals_kept"):
            values = [r[key] for r in rows if r[key] is not None]
            entry[key] = sum(values) / len(values) if values else None
        entry["retention"] = statistics.mean(r["retention"] for r in rows)
        metric = "stop_seconds" if kind == "e2e" else "rewrite_seconds"
        entry["median_seconds"] = statistics.median(r[metric] for r in rows)
        entry["complete"] = len({r["run"] for r in rows}) >= 10
        summary.append(entry)
    baselines = {(entry["case"], entry["mode"]): entry for entry in summary if entry["variant"] == "main" and entry["kind"] == "rewrite"}
    for entry in summary:
        baseline = baselines.get((entry["case"], entry["mode"]))
        if entry["kind"] == "rewrite" and baseline and not labels[entry["case"]].get("correction"):
            entry["retention_delta"] = entry["retention"] - baseline["retention"]
            entry["retention_no_regression"] = entry["retention_delta"] >= -1e-9
    # A gain on one control must not conceal lost content on another.
    (DATA / "scored.json").write_text(json.dumps(records, indent=2))
    (DATA / "summary.json").write_text(json.dumps(summary, indent=2))
    for entry in summary:
        print(json.dumps(entry))
    for variant in variants:
        for case in CASES:
            for mode in MODES:
                rows = grouped["rewrite", variant, case["id"], mode]
                if len({r["run"] for r in rows}) < 10:
                    raise RuntimeError(f"Incomplete quality evaluation: {variant}/{case['id']}/{mode}; need at least 10 distinct runs")
    e2e = [row for row in records if row["kind"] == "e2e"]
    if not e2e:
        message = "E2E latency is UNMEASURED; quality rewrite times do not certify the stop-to-text ceiling."
        if not quality_only:
            raise RuntimeError(message + " Use --quality-only to inspect quality without declaring latency acceptance.")
        print(message)
    else:
        for variant in variants:
            for case in json.loads(audio_path.read_text()):
                rows = grouped["e2e", variant, case, "my_voice_casual"]
                if len({r["run"] for r in rows}) < 10:
                    raise RuntimeError(f"Incomplete E2E evaluation: {variant}/{case}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["build", "quality", "audio", "e2e", "score"])
    parser.add_argument("--variants", nargs="+", choices=VARIANTS, default=VARIANTS)
    parser.add_argument("--runs", type=int, default=10)
    parser.add_argument("--quality-only", action="store_true", help="score available quality data without certifying E2E latency")
    args = parser.parse_args()
    if args.runs < 10:
        parser.error("at least 10 runs per variant per case are required")
    prepare()
    if args.action == "build": build(args.variants)
    elif args.action == "audio": audio()
    elif args.action == "score": score(args.variants, args.quality_only)
    else:
        paths = [DATA / name for name in json.loads((DATA / "audio-labels.json").read_text())] if args.action == "e2e" else []
        if args.action == "e2e" and not paths:
            parser.error("generate WAVs with the audio action first")
        for variant in args.variants:
            run_bench(variant, args.action, args.runs, paths)
