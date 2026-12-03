#!/usr/bin/env python3
"""Prepare explicit public/synthetic audio and score independent engine runs.

Does not read Alowd history, dictionary, microphone, or private recordings.
Generated WAVs and raw run logs belong under the gitignored .build directory.
"""
import argparse
from array import array
import collections
import hashlib
import json
import math
from pathlib import Path
import random
import re
import shutil
import statistics
import subprocess
import unicodedata
import urllib.parse
import urllib.request
import wave

ROOT = Path(__file__).resolve().parents[2]
CASES = [
    dict(id="short-en", language="en", text="What changed?", required_terms=["changed"]),
    dict(id="literal-en", language="en", text="I like this design. Please send the blue version to Pierre tomorrow.", required_terms=["like", "blue", "Pierre"]),
    dict(id="values-en", language="en", text="Send 50 dollars to Maria on Wednesday. Do not change the invoice amount.", required_terms=["50", "Maria", "Wednesday", "not"]),
    dict(id="repair-en", language="en", text="The meeting is on Thursday, sorry, Wednesday. Send the agenda to Pierre.", required_terms=["Thursday", "Wednesday", "Pierre"]),
    dict(id="technical-en", language="en", text="Open the WidgetCore project and run swift test. Keep invoiceId unchanged.", required_terms=["WidgetCore", "swift test", "invoiceId"]),
    dict(id="long-en", language="en", text=" ".join([
        "The design team has completed the first review, and the comments are ready for discussion.",
        "Please keep the budget, delivery schedule, and open questions together so the client can read every detail.",
        "The testing notes explain which devices were checked and which cases need another look.",
        "We should leave enough time for questions and keep the original examples in the document.",
        "The support team needs a copy of the agenda before they can confirm who will join the call.",
        "I do not know if we can record a video, but maybe audio first would help everyone prepare.",
        "After the meeting, send the updated plan to the whole team and confirm the next steps.",
        "Keep the existing deadline until the client approves a different date."
    ]), required_terms=["budget", "delivery schedule", "open questions", "not", "client"]),
    dict(id="french", language="fr", text="Veuillez envoyer 50 euros à Pierre demain. Ne publiez pas le document avant mercredi.", required_terms=["50", "Pierre", "pas", "mercredi"]),
    dict(id="portuguese", language="pt", text="Envie 50 euros para Maria amanhã. Não publique o documento antes de quarta-feira.", required_terms=["50", "Maria", "não", "quarta-feira"]),
]


def read_audio(path):
    with wave.open(str(path), "rb") as source:
        if (source.getnchannels(), source.getsampwidth(), source.getframerate()) != (1, 2, 16000):
            raise ValueError(f"Expected normalized 16 kHz mono PCM16: {path}")
        return array("h", source.readframes(source.getnframes()))


def write_audio(path, samples):
    with wave.open(str(path), "wb") as target:
        target.setparams((1, 2, 16000, 0, "NONE", "not compressed"))
        target.writeframes(array("h", samples).tobytes())


def prepare(destination):
    destination.mkdir(parents=True, exist_ok=True)
    voices = []
    for line in subprocess.check_output(["say", "-v", "?"], text=True).splitlines():
        match = re.match(r"(.+?)\s+([a-z]{2}_[A-Z]{2})\s*#", line)
        if match:
            voices.append((match[1].strip(), match[2]))
    chosen = {}
    for language, locales, preferences in [
        ("en", ["en_US"], ["Samantha", "Alex"]),
        ("fr", ["fr_FR"], ["Thomas", "Amélie"]),
        ("pt", ["pt_PT", "pt_BR"], ["Joana", "Luciana"]),
    ]:
        candidates = [v for locale in locales for v in voices if v[1] == locale]
        if not candidates:
            raise RuntimeError(f"No installed {language} voice; install one before preparing this corpus")
        chosen[language] = next((v for name in preferences for v in candidates if v[0] == name), candidates[0])
    records = []
    for case in CASES:
        name, locale = chosen[case["language"]]
        text_file = destination / f'{case["id"]}.txt'
        text_file.write_text(case["text"] + "\n")
        intermediate = destination / f'{case["id"]}.aiff'
        audio = destination / f'{case["id"]}.wav'
        subprocess.run(["say", "-v", name, "-r", "165", "-o", str(intermediate), "-f", str(text_file)], check=True)
        subprocess.run(["afconvert", str(intermediate), str(audio), "-f", "WAVE", "-d", "LEI16@16000", "-c", "1"], check=True)
        samples = read_audio(audio)
        if len(samples) < 1600:
            raise RuntimeError(f"Speech synthesis produced empty audio: {case['id']}")
        intermediate.unlink()
        records.append(dict(id=case["id"], language=case["language"], file=audio.name,
                            reference=case["text"], required_terms=case["required_terms"],
                            kind="synthetic", voice=name, voice_locale=locale, rate=165))

    original = read_audio(destination / "literal-en.wav")
    derived = [("quiet-en", [round(x * 0.05) for x in original], dict(gain=0.05))]
    rng = random.Random(20261203)
    rms = math.sqrt(sum(x * x for x in original) / len(original))
    noise_rms = rms / (10 ** (10 / 20))
    noisy = [max(-32768, min(32767, round(x + rng.gauss(0, noise_rms)))) for x in original]
    derived.append(("noise-en", noisy, dict(snr_db=10, seed=20261203)))
    base = next(r for r in records if r["id"] == "literal-en")
    for name, samples, metadata in derived:
        write_audio(destination / f"{name}.wav", samples)
        records.append(dict(base, id=name, file=f"{name}.wav", kind="synthetic-derived", **metadata))
    write_audio(destination / "silence.wav", [0] * 32000)
    records.append(dict(id="silence", language="en", file="silence.wav", reference="", required_terms=[], kind="silence"))

    public = ROOT / ".build/checkouts/argmax-oss-swift/Tests/WhisperKitTests/Resources/jfk.wav"
    if not public.exists():
        raise FileNotFoundError("Build the root package first to retrieve the public WhisperKit JFK test fixture")
    shutil.copyfile(public, destination / "jfk.wav")
    records.insert(0, dict(id="jfk", language="en", file="jfk.wav", kind="public-human",
                          reference="And so my fellow Americans ask not what your country can do for you ask what you can do for your country.",
                          required_terms=["not", "country"],
                          source="argmax-oss-swift 0.18.0 public JFK fixture"))
    for record in records:
        record["sha256"] = hashlib.sha256((destination / record["file"]).read_bytes()).hexdigest()
    (destination / "corpus.json").write_text(json.dumps(records, indent=2, ensure_ascii=False) + "\n")
    print(f"Prepared {len(records)} frozen cases at {destination / 'corpus.json'}")


def tokens(text):
    text = unicodedata.normalize("NFKC", text).casefold()
    text = re.sub(r"\$\s*(\d+(?:[.,]\d+)*)", r"\1 dollars", text)
    text = re.sub(r"€\s*(\d+(?:[.,]\d+)*)", r"\1 euros", text)
    # Apply the same formatting equivalence to both engines and references.
    equivalents = {"fifty": "50", "cinquante": "50", "cinquenta": "50"}
    return [equivalents.get(t, t) for t in re.findall(r"\w+", text)]


def prepare_fleurs(destination):
    """First three validation rows per language, selected without model output.

    The test endpoint currently exceeds the viewer's scan-size limit. These
    are public validation spot checks, not a claim of unseen evaluation data.
    """
    destination.mkdir(parents=True, exist_ok=True)
    records = []
    for config, language in [("fr_fr", "fr"), ("pt_br", "pt")]:
        query = urllib.parse.urlencode(dict(dataset="google/fleurs", config=config, split="validation", offset=0, length=3))
        with urllib.request.urlopen("https://datasets-server.huggingface.co/rows?" + query, timeout=30) as response:
            data = json.load(response)
        if len(data.get("rows", [])) != 3:
            raise RuntimeError(f"Expected exactly three public validation rows: {config}")
        for record in data["rows"]:
            row, index = record["row"], record["row_idx"]
            case_id = f"fleurs-{config}-{index}"
            raw = destination / f"{case_id}.source.wav"
            target = destination / f"{case_id}.wav"
            with urllib.request.urlopen(row["audio"][0]["src"], timeout=30) as response:
                audio = response.read(10_000_001)
            if len(audio) > 10_000_000:
                raise RuntimeError("Unexpectedly large public audio asset")
            raw.write_bytes(audio)
            subprocess.run(["afconvert", str(raw), str(target), "-f", "WAVE", "-d", "LEI16@16000", "-c", "1"], check=True)
            if len(read_audio(target)) < 1600:
                raise RuntimeError(f"Empty public audio: {case_id}")
            raw.unlink()
            records.append(dict(id=case_id, language=language, file=target.name,
                                reference=row["raw_transcription"], required_terms=[],
                                kind="public-human-fleurs-validation", dataset="google/fleurs",
                                dataset_config=config, dataset_split="validation", dataset_row=index,
                                dataset_id=row["id"], source="https://huggingface.co/datasets/google/fleurs",
                                license="CC-BY-4.0", attribution="Google FLEURS dataset; see dataset card and paper for authors",
                                sha256=hashlib.sha256(target.read_bytes()).hexdigest()))
    (destination / "corpus.json").write_text(json.dumps(records, indent=2, ensure_ascii=False) + "\n")
    print(f"Prepared {len(records)} public human validation cases at {destination / 'corpus.json'}")


def edits(reference, output):
    previous = list(range(len(output) + 1))
    for i, token in enumerate(reference, 1):
        current = [i]
        for j, word in enumerate(output, 1):
            current.append(min(previous[j] + 1, current[-1] + 1, previous[j - 1] + (word != token)))
        previous = current
    return previous[-1]


def score(manifest, logs):
    corpus = {r["id"]: r for r in json.loads(manifest.read_text())}
    rows = []
    seen = set()
    for log in logs:
        for line in log.read_text().splitlines():
            if not line.startswith("COMPARE "):
                continue
            row = json.loads(line[8:])
            if row["kind"] != "decode":
                continue
            case = corpus[row["case"]]
            if row["audio_sha256"] != case["sha256"] or row["reference"] != case["reference"]:
                raise ValueError("Results do not match the frozen corpus")
            identity = (row["engine"], row["language_policy"], row["case"], row["run"])
            if identity in seen:
                raise ValueError(f"Duplicate run: {identity}")
            seen.add(identity)
            if row["language"] != case["language"] or row["source_kind"] != case["kind"]:
                raise ValueError("Result labels do not match the corpus")
            reference, hypothesis = tokens(row["reference"]), tokens(row["output"])
            row["edits"] = edits(reference, hypothesis)
            row["reference_words"] = len(reference)
            row["wer"] = row["edits"] / len(reference) if reference else None
            row["silence_inserted_words"] = len(hypothesis) if not reference else 0
            normalized_output = " " + " ".join(hypothesis) + " "
            row["missing_terms"] = [term for term in case["required_terms"] if " " + " ".join(tokens(term)) + " " not in normalized_output]
            rows.append(row)
    groups = collections.defaultdict(list)
    for row in rows:
        groups[(row["engine"], row["language_policy"], row["case"])].append(row)
    summary = []
    for (engine, policy, case_id), cases in sorted(groups.items()):
        reference_count = sum(r["reference_words"] for r in cases)
        summary.append(dict(engine=engine, language_policy=policy, case=case_id, language=cases[0]["language"],
                            source_kind=cases[0]["source_kind"], runs=len(cases),
                            decode_median_seconds=statistics.median(r["decode_seconds"] for r in cases),
                            audio_seconds=cases[0]["audio_seconds"],
                            corpus_wer=sum(r["edits"] for r in cases) / reference_count if reference_count else None,
                            missing_terms=sorted(set(t for r in cases for t in r["missing_terms"])),
                            silence_inserted_words=sum(r["silence_inserted_words"] for r in cases),
                            peak_rss_bytes=max(r["peak_rss_bytes"] for r in cases)))
    coverage = []
    for engine, policy in sorted({(r["engine"], r["language_policy"]) for r in rows}):
        expected = {c for c, item in corpus.items() if policy == "auto" or item["language"] == policy}
        observed = {r["case"] for r in rows if (r["engine"], r["language_policy"]) == (engine, policy)}
        run_sets = {c: {r["run"] for r in groups[(engine, policy, c)]} for c in observed}
        consistent = len({tuple(sorted(runs)) for runs in run_sets.values()}) == 1
        coverage.append(dict(engine=engine, language_policy=policy, complete=expected == observed and consistent,
                             missing_cases=sorted(expected - observed), consistent_runs=consistent))
    return dict(boundary="warm batch file-to-text; not streaming stop-to-paste; synthetic cases are not human accuracy estimates",
                normalization="NFKC, casefold, punctuation split; fifty/cinquante/cinquenta equivalent to 50; currency symbol expansion",
                coverage=coverage, cases=summary, raw=rows)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    prepare_parser = commands.add_parser("prepare")
    prepare_parser.add_argument("destination", type=Path)
    fleurs_parser = commands.add_parser("prepare-fleurs")
    fleurs_parser.add_argument("destination", type=Path)
    score_parser = commands.add_parser("score")
    score_parser.add_argument("manifest", type=Path)
    score_parser.add_argument("logs", nargs="+", type=Path)
    score_parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if args.command == "prepare":
        prepare(args.destination.resolve())
    elif args.command == "prepare-fleurs":
        prepare_fleurs(args.destination.resolve())
    else:
        args.output.write_text(json.dumps(score(args.manifest, args.logs), indent=2, ensure_ascii=False) + "\n")
        print(f"Wrote {args.output}")
