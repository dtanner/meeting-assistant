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
    def test_names_the_better_canceller(self):
        text = check.verdict({"off": result(95), "apple": result(94), "webrtc": result(0)})
        self.assertIn("WebRTC's canceller does better", text)
        self.assertIn('"echoCancellation": "webrtc"', text)

    def test_a_canceller_that_eats_the_voice_does_not_win(self):
        text = check.verdict({"off": result(95), "apple": result(8, voice=95), "webrtc": result(0, voice=40)})
        self.assertIn("Apple's canceller does better", text)

    def test_says_when_the_better_one_loses_the_voice(self):
        text = check.verdict({"off": result(95, voice=30), "apple": result(90, voice=30), "webrtc": result(0, voice=40)})
        self.assertIn("WebRTC's canceller does better", text)
        self.assertIn("only 40% of your words", text)

    def test_equal(self):
        self.assertIn("equally well", check.verdict({"off": result(95), "apple": result(0), "webrtc": result(1)}))

    def test_both_fail(self):
        self.assertIn("Neither", check.verdict({"off": result(95), "apple": result(90), "webrtc": result(40)}))

    def test_one_that_keeps_the_call_out_is_enough(self):
        text = check.verdict({"off": result(95), "apple": result(12, voice=95), "webrtc": result(0, voice=80)})
        self.assertIn("WebRTC's canceller does better", text)

    def test_a_dead_mic_proves_nothing(self):
        silent = result(0, level=-180)
        self.assertIn("nothing from the mic", check.verdict({"off": silent, "apple": result(60), "webrtc": silent}))
        unheard = result(0, voice=0)
        self.assertIn("nothing from the mic", check.verdict({"off": unheard, "apple": result(60, voice=90), "webrtc": unheard}))

    def test_a_canceller_that_silences_the_mic_does_not_win(self):
        text = check.verdict({"off": result(95), "apple": result(0, level=-180), "webrtc": result(6)})
        self.assertIn("completely silent with Apple", text)

    def test_a_measured_voice_decides_about_a_silent_mic(self):
        text = check.verdict({"off": result(95, voice=30), "apple": result(0, voice=0, level=-180), "webrtc": result(0, voice=95)})
        self.assertIn("WebRTC's canceller does better", text)

    def test_never_recommends_one_that_loses_the_voice(self):
        text = check.verdict({"off": result(95, voice=30), "apple": result(5, voice=0), "webrtc": result(12, voice=95)})
        self.assertIn("Neither canceller works well", text)

    def test_headphones(self):
        self.assertIn("nothing to cancel", check.verdict({"off": result(0), "apple": result(0), "webrtc": result(0)}))

    def test_a_call_that_was_not_tapped_proves_nothing(self):
        self.assertIn("says nothing", check.verdict({"off": result(95), "apple": result(0, tapped=0), "webrtc": result(0)}))


if __name__ == "__main__":
    unittest.main()
