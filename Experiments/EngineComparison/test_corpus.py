import json
from pathlib import Path
import tempfile
import unittest
import corpus


class ScoringTests(unittest.TestCase):
    def test_edit_distance_counts_insertions_deletions_and_substitutions(self):
        self.assertEqual(corpus.edits(["one", "two"], ["one", "three"]), 1)
        self.assertEqual(corpus.edits([], ["invented"]), 1)
        self.assertEqual(corpus.edits(["lost"], []), 1)

    def test_formatting_normalization_is_shared_across_languages(self):
        for text in ["50", "fifty", "cinquante", "cinquenta"]:
            self.assertEqual(corpus.tokens(text), ["50"])

    def test_currency_formatting_does_not_hide_changed_values_or_currencies(self):
        self.assertEqual(corpus.tokens("$50"), corpus.tokens("50 dollars"))
        self.assertEqual(corpus.tokens("€50"), corpus.tokens("50 euros"))
        self.assertNotEqual(corpus.tokens("$50"), corpus.tokens("$500"))
        self.assertNotEqual(corpus.tokens("$50"), corpus.tokens("€50"))

    def fixture(self, root, reference=""):
        item = dict(id="silence", language="en", kind="silence", reference=reference, sha256="frozen", required_terms=[])
        manifest = root / "corpus.json"
        manifest.write_text(json.dumps([item]))
        row = dict(kind="decode", engine="test", language_policy="auto", case="silence", language="en",
                   source_kind="silence", reference=reference, audio_sha256="frozen", output="invented",
                   run=1, audio_seconds=2, decode_seconds=0.2, peak_rss_bytes=1024)
        return manifest, row

    def test_silence_hallucination_is_not_zero_word_error(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            manifest, row = self.fixture(root)
            log = root / "log"
            log.write_text("COMPARE " + json.dumps(row))
            result = corpus.score(manifest, [log])
            self.assertIsNone(result["cases"][0]["corpus_wer"])
            self.assertEqual(result["cases"][0]["silence_inserted_words"], 1)
            self.assertTrue(result["coverage"][0]["complete"])

    def test_changed_audio_hash_is_rejected(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            manifest, row = self.fixture(root)
            row["audio_sha256"] = "changed"
            log = root / "log"
            log.write_text("COMPARE " + json.dumps(row))
            with self.assertRaises(ValueError):
                corpus.score(manifest, [log])

    def test_duplicate_run_is_rejected(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            manifest, row = self.fixture(root)
            log = root / "log"
            log.write_text("COMPARE " + json.dumps(row))
            with self.assertRaises(ValueError):
                corpus.score(manifest, [log, log])


if __name__ == "__main__":
    unittest.main()
