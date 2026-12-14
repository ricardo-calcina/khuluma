"""Private spelling training with invented readings. No speech models needed."""
import importlib.util
import json
from pathlib import Path
import sys
import unittest

sys.dont_write_bytecode = True
PATH = Path(__file__).resolve().parents[1] / "tools/prompt-lab/train-spellings.py"
SPEC = importlib.util.spec_from_file_location("spelling_fit", PATH)
TRAINER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(TRAINER)


def pair(start):
    spoken = f"{start} Trello today and send the draft to Trela on Friday"
    written = spoken.replace("Trela", "Trello")
    return dict(primary=spoken, teacher=written, others=[written, written + " please"])


class Training(unittest.TestCase):
    def setUp(self):
        self.vocab = dict(words=[dict(write="Trello")], brands=[])
        self.pairs = [pair("Try"), pair("Open")]

    def test_recurring_spelling_same_context_no_text_in_output(self):
        model = TRAINER.fit(self.vocab, self.pairs)
        self.assertEqual(model, dict(version=1, rules=[
            dict(length=5, source=TRAINER.digest("trela"), term=TRAINER.digest("trello"))
        ]))
        self.assertNotIn("trel", json.dumps(model).lower())

    def test_duplicates_do_not_count_as_another_recording(self):
        self.assertFalse(TRAINER.fit(self.vocab, [self.pairs[0]] * 4)["rules"])

    def test_distinct_usage_or_no_witness_vetoes_an_alias(self):
        for key in ("teacher", "others"):
            x = pair("Open")
            x[key] = x["primary"] if key == "teacher" else [x["primary"]] * 3
            self.assertFalse(TRAINER.fit(self.vocab, [pair("Try"), x])["rules"])
        extra = dict(primary="Trela is right", teacher="Trela is right", others=["", ""])
        self.assertFalse(TRAINER.fit(self.vocab, self.pairs + [extra])["rules"])

    def test_only_existing_approved_words(self):
        self.assertFalse(TRAINER.fit(dict(words=[], brands=[]), self.pairs)["rules"])
        self.vocab["brands"].append(dict(write="Trela"))
        self.assertFalse(TRAINER.fit(self.vocab, self.pairs)["rules"])

    def test_approval_elsewhere_in_the_recording_is_not_a_vote(self):
        for reading in self.pairs:
            reading["others"] = ["Try Trello today", "Send this to Trello", "Open Trello"]
        self.assertFalse(TRAINER.fit(self.vocab, self.pairs)["rules"])


if __name__ == "__main__":
    unittest.main()
