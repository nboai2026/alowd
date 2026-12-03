#!/usr/bin/env python3
"""Round-2 held-out rewrite comparison; never reads dictation history.

Run `build`, `quality`, then `score`. Fixtures and all output are gitignored.
The cases are authored after freezing the prompt; build records its hash.
No audio/CoreML, packaging, checkout, model change or context change is needed.
"""
import argparse
import collections
import fcntl
import hashlib
import io
import json
import os
from pathlib import Path
import re
import shutil
import statistics
import subprocess
import tarfile

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / 'docs/superpowers/eval'
CASES = DATA / 'heldout-cases.json'
MODES = ('my_voice_casual', 'my_voice_pro', 'prompt')
VARIANTS = ('main', 'branch')
ENV = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(ROOT / '.build/ModuleCache'))


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def call(args, **kwargs):
    return subprocess.run([str(x) for x in args], check=True, cwd=ROOT, env=ENV, **kwargs)


def build():
    revision = subprocess.check_output(['git', 'rev-parse', 'main'], cwd=ROOT, text=True).strip()
    manifest = dict(baseline_revision=revision, cases_sha256=digest(CASES), sources={})
    source = DATA / 'round2-build-src'
    source.mkdir(exist_ok=True)
    archive = subprocess.check_output(['git', 'archive', revision, 'Package.swift', 'Package.resolved', 'Sources', 'Tests'], cwd=ROOT)
    for variant in VARIANTS:
        shutil.rmtree(source / 'Sources', ignore_errors=True)
        with tarfile.open(fileobj=io.BytesIO(archive)) as tar:
            tar.extractall(source)  # Trusted archive from this local repository.
        shutil.copytree(ROOT / 'Sources/AlowdBench', source / 'Sources/AlowdBench', dirs_exist_ok=True)
        if variant == 'branch':
            shutil.copytree(ROOT / 'Sources/AlowdCore', source / 'Sources/AlowdCore', dirs_exist_ok=True)
        manifest['sources'][variant] = {str(p.relative_to(source)): digest(p)
                                       for p in sorted((source / 'Sources').rglob('*.swift'))}
        command = ['swift', 'build', '--disable-sandbox', '--cache-path', ROOT / '.build/cache',
                   '--config-path', ROOT / '.build/config', '--security-path', ROOT / '.build/security',
                   '--manifest-cache', 'local', '--package-path', source,
                   '--scratch-path', ROOT / '.build', '--product', 'AlowdBench']
        with (DATA / f'round2-build-{variant}.log').open('w') as log:
            call(command, stdout=log, stderr=subprocess.STDOUT)
        location = subprocess.check_output([str(x) for x in command + ['--show-bin-path']], cwd=ROOT, env=ENV, text=True).strip().splitlines()[-1]
        saved = DATA / f'round2-bench-{variant}'
        shutil.copy2(Path(location) / 'AlowdBench', saved)
        manifest[f'binary_{variant}_sha256'] = digest(saved)
        print(f'Built {variant}', flush=True)
    shutil.copy2(CASES, DATA / 'round2-cases-at-build.json')
    (DATA / 'round2-manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')


def quality():
    manifest = json.loads((DATA / 'round2-manifest.json').read_text())
    if digest(CASES) != manifest['cases_sha256']:
        raise RuntimeError('Held-out cases changed since build')
    for variant in VARIANTS:
        binary = DATA / f'round2-bench-{variant}'
        if digest(binary) != manifest[f'binary_{variant}_sha256']:
            raise RuntimeError(f'{variant} binary changed since build')
        env = dict(ENV, ALOWD_BENCH_RUNS='10', ALOWD_BENCH_VARIANT=variant,
                   ALOWD_BENCH_REWRITE_CASES=str(CASES))
        with (DATA / f'round2-quality-{variant}.log').open('w') as log:
            subprocess.run([str(binary)], check=True, cwd=ROOT, env=env, stdout=log, stderr=subprocess.STDOUT)
        print(f'Finished {variant}', flush=True)


def tokens(text):
    return re.findall(r"\w+", text.lower().replace('’', "'"))


def normalized(text):
    text = text.lower().replace('’', "'")
    text = re.sub(r"\ba\.?m\.?\b", "morning", text)
    for source, target in {"cannot": 'can not', "can't": 'can not', "don't": 'do not', "it's": 'it is', "aren't": 'are not', "unsure": 'not sure'}.items():
        text = text.replace(source, target)
    numbers = dict(zip('zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty'.split(), map(str, range(21))))
    numbers.update({'sixty': '60', 'douze': '12', 'vingt': '20', 'neuf': '9', 'onze': '11', 'huit': '8', 'quatre': '4'})
    equivalents = {'cards': 'card', 'watercolors': 'watercolours', 'non': 'pas'}
    return [equivalents.get(numbers.get(word, word), numbers.get(word, word)) for word in tokens(text)]


def contains(text, phrase):
    haystack, needle = normalized(text), normalized(phrase)
    return any(haystack[i:i + len(needle)] == needle for i in range(len(haystack) - len(needle) + 1))


def anchors_kept(output, anchors):
    return all(any(contains(output, x) for x in (anchor if isinstance(anchor, list) else [anchor])) for anchor in anchors)


def validate_cases(cases):
    assert len(cases) >= 30 and len({c['id'] for c in cases}) == len(cases)
    assert sum(c['correction'] and c.get('language', 'en') == 'en' for c in cases) >= 10
    assert sum(c['correction'] and c.get('language') == 'fr' for c in cases) >= 8
    assert sum(not c['correction'] for c in cases) >= 12
    for case in cases:
        assert anchors_kept(case['text'], case['required'] + case['protected'] + case['hedges']), case['id']
        assert all(contains(case['text'], word) for word in case['forbidden']), case['id']
    # A negated final value must not accidentally match its positive opposite.
    assert not contains('cannot publish', 'can publish')
    assert contains('19 crates', 'nineteen crates')
    assert contains('10 a.m. in Studio B', 'morning')
    assert not contains('notebook', 'not')
    assert contains("They aren't there", 'not')
    assert contains("Ce n'est pas le cas", 'non')
    assert contains('a separate inventory card', 'cards')


def score():
    cases = json.loads(CASES.read_text())
    validate_cases(cases)
    manifest = json.loads((DATA / 'round2-manifest.json').read_text())
    assert digest(DATA / 'round2-cases-at-build.json') == manifest['cases_sha256']
    for variant in VARIANTS:
        assert digest(DATA / f'round2-bench-{variant}') == manifest[f'binary_{variant}_sha256']
    for path, expected in manifest['sources']['branch'].items():
        assert digest(ROOT / path) == expected, f'Candidate source changed: {path}'
    built_cases = json.loads((DATA / 'round2-cases-at-build.json').read_text())
    # Scoring annotations may accept equivalent wording, but no input can
    # change after the frozen binaries/cases are built and measured.
    inputs = lambda values: [(c['id'], c['text'], c.get('language', 'en')) for c in values]
    assert inputs(cases) == inputs(built_cases), 'Evaluation inputs changed after build'
    labels = {c['id']: c for c in cases}
    rows = []
    for variant in VARIANTS:
        for line in (DATA / f'round2-quality-{variant}.log').read_text().splitlines():
            if not line.startswith('EVAL '):
                continue
            row = json.loads(line[5:])
            label = labels[row['case']]
            assert row['variant'] == variant and row['raw'] == label['text']
            assert row['language'] == label.get('language', 'en')
            output = row['output']
            row['over_deleted'] = not anchors_kept(output, label['protected'])
            row['preserved'] = (anchors_kept(output, label['required'] + label['hedges'])
                                and not row['over_deleted']) if not label['correction'] else None
            row['resolved'] = (anchors_kept(output, label['required'] + label['hedges'])
                               and not any(contains(output, p) for p in label['forbidden'])
                               and not row['over_deleted']) if label['correction'] else None
            source = collections.Counter(tokens(row['raw']))
            row['word_retention'] = sum((source & collections.Counter(tokens(output))).values()) / sum(source.values())
            rows.append(row)
    groups = collections.defaultdict(list)
    for row in rows:
        groups[row['variant'], row['case'], row['mode']].append(row)
    for variant in VARIANTS:
        for case in cases:
            for mode in MODES:
                group = groups[variant, case['id'], mode]
                assert len(group) == 10 and {r['run'] for r in group} == set(range(1, 11)), (variant, case['id'], mode)
                assert not any(r['request_failures'] for r in group), 'Request failures invalidate quality results'
    summary = []
    for variant in VARIANTS:
        for mode in MODES:
            group = [r for r in rows if r['variant'] == variant and r['mode'] == mode]
            corrections = [r for r in group if r['resolved'] is not None]
            controls = [r for r in group if r['preserved'] is not None]
            entry = dict(variant=variant, mode=mode, resolved=sum(r['resolved'] for r in corrections),
                         correction_n=len(corrections), preserved=sum(r['preserved'] for r in controls),
                         control_n=len(controls), over_deleted=sum(r['over_deleted'] for r in group), n=len(group),
                         fallback_chunks=sum(r['fallback_chunks'] for r in group),
                         control_word_retention=statistics.mean(r['word_retention'] for r in controls),
                         rewrite_median_seconds=statistics.median(r['rewrite_seconds'] for r in group))
            summary.append(entry)
            print(json.dumps(entry), flush=True)
    retention_comparison = []
    for case in cases:
        if case['correction']:
            continue
        for mode in MODES:
            means = {v: statistics.mean(r['word_retention'] for r in groups[v, case['id'], mode]) for v in VARIANTS}
            retention_comparison.append(dict(case=case['id'], mode=mode, **means,
                                              delta=means['branch'] - means['main']))
    (DATA / 'round2-control-retention.json').write_text(json.dumps(retention_comparison, indent=2) + '\n')
    (DATA / 'round2-scoring-manifest.json').write_text(json.dumps(dict(
        scoring_cases_sha256=digest(CASES), scorer_sha256=digest(Path(__file__)),
        build_manifest_sha256=digest(DATA / 'round2-manifest.json')), indent=2) + '\n')
    (DATA / 'round2-scored.json').write_text(json.dumps(rows, ensure_ascii=False, indent=2) + '\n')
    (DATA / 'round2-summary.json').write_text(json.dumps(summary, indent=2) + '\n')
    print('Rewrite-only timing; E2E latency is unmeasured in this sandbox.')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('build', 'quality', 'score'))
    args = parser.parse_args()
    DATA.mkdir(parents=True, exist_ok=True)
    with (DATA / 'round2-evaluation.lock').open('w') as lock:
        # One local-model evaluation at a time; do not queue a competing run.
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        validate_cases(json.loads(CASES.read_text()))
        globals()[args.action]()
