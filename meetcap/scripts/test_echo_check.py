# ABOUTME: Tests how echo-check.py scores transcripts and what it concludes.
# ABOUTME: Needs no audio: transcripts are written by the tests.
import importlib
import tempfile
import unittest
from pathlib import Path

check = importlib.import_module("echo-check")

CALL = check.words("Two days is fine. Do we need anything from the payments team?")
SCRIPT = check.words("The library closes early today.")


def score(*lines, script=()):
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "transcript.txt"
        path.write_text("".join(f"[10:00:00] {line}\n" for line in lines))
        return check.score(path, CALL, script)


def scored(leaked, voice=None, tapped=100):
    return {"leaked": leaked, "voice": voice, "tapped": tapped}


def result(leaked, voice=None, tapped=100, level=-35):
    return scored(leaked, voice, tapped) | {"level": level}


class Score(unittest.TestCase):
    def test_a_copy_of_the_call_is_all_leak(self):
        call = "Two days is fine. Do we need anything from the payments team?"
        self.assertEqual(score(f"Mic: {call}", f"Call: {call}"), scored(100))

    def test_the_users_words_are_not_leaks(self):
        found = score("Mic: The library closes early today.", script=SCRIPT)
        self.assertEqual(found, scored(0, voice=100, tapped=0))

    def test_an_empty_transcript(self):
        self.assertEqual(score(script=SCRIPT), scored(0, voice=0, tapped=0))


class Verdict(unittest.TestCase):
    def test_works(self):
        self.assertIn("keeps the call out", check.verdict({"off": result(95), "on": result(0)}))
        self.assertIn("--voice", check.verdict({"off": result(95), "on": result(0)}))
        text = check.verdict({"off": result(68, voice=71), "on": result(0, voice=94)})
        self.assertEqual(text, "Echo cancellation works on this setup.")

    def test_the_call_stays(self):
        text = check.verdict({"off": result(95), "on": result(40)})
        self.assertIn("does not work", text)
        self.assertIn("40%", text)

    def test_the_voice_is_lost(self):
        text = check.verdict({"off": result(95, voice=90), "on": result(0, voice=40)})
        self.assertIn("loses your voice", text)
        self.assertIn("issues", text)

    def test_a_voice_that_was_hard_to_hear_anyway(self):
        text = check.verdict({"off": result(95, voice=30), "on": result(0, voice=40)})
        self.assertIn("works on this setup", text)
        self.assertIn("only 40% of your words", text)

    def test_a_dead_mic_proves_nothing(self):
        silent = result(0, level=-180)
        self.assertIn("nothing from the mic", check.verdict({"off": silent, "on": silent}))
        unheard = result(0, voice=0)
        self.assertIn("nothing from the mic", check.verdict({"off": unheard, "on": unheard}))

    def test_headphones(self):
        self.assertIn("nothing to cancel", check.verdict({"off": result(0), "on": result(0)}))

    def test_a_call_that_was_not_tapped_proves_nothing(self):
        self.assertIn("says nothing", check.verdict({"off": result(95), "on": result(0, tapped=0)}))


if __name__ == "__main__":
    unittest.main()
