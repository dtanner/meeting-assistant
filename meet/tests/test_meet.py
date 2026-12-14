"""python3 -m unittest discover -s meet/tests"""
import contextlib
import io
import json
import os
import plistlib
import shutil
import subprocess
import tempfile
import time
import types
import unittest
from datetime import datetime, timedelta
from pathlib import Path

MEET = Path(__file__).resolve().parent.parent / "meet"


class MeetTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name) / "2026-12-11-2350-test"
        self.dir.mkdir()
        self.env = dict(os.environ, MEET_DIR=str(self.dir))
        self.addCleanup(self.tmp.cleanup)

    def meet(self, *args):
        out = subprocess.run([str(MEET), *args], env=self.env, capture_output=True, text=True)
        self.assertEqual(out.returncode, 0, out.stderr)
        return out.stdout.splitlines()

    def write(self, text, mode="w"):
        with open(self.dir / "transcript.txt", mode) as f:
            f.write(text)

    def test_sorts_and_names(self):
        self.write("[12:00:05] Speaker 1: b\n[12:00:01] Dan: a\n[12:00:09] Speaker 2: c: d\n[12:00:10] Dan: half")
        self.meet("name", "Speaker 1", "Priya Shah")
        self.assertEqual(self.meet("tail", "--all"), [
            "[12:00:01] Dan: a", "[12:00:05] Priya Shah (Speaker 1): b", "[12:00:09] Speaker 2: c: d"])

    def test_midnight(self):
        self.write("[23:59:50] Dan: a\n[00:00:03] Dan: c\n[23:59:58] Dan: b\n[00:00:09] Dan: d\n")
        self.assertEqual([l[-1] for l in self.meet("tail", "--all")], list("abcd"))

    def test_new_prints_each_line_once(self):
        self.write("[12:00:01] Dan: é\n[12:00:02] Dan: b\n")
        self.assertEqual(len(self.meet("tail", "--new")), 2)
        self.assertEqual(self.meet("tail", "--new"), ["(no lines)"])
        # A line that started earlier but was written later is still new.
        self.write("[12:00:00] Speaker 1: late\n", "a")
        self.assertEqual(self.meet("tail", "--new"), ["[12:00:00] Speaker 1: late"])

    def test_minutes(self):
        now = datetime.now()
        self.dir = self.dir.rename(self.dir.parent / f"{now - timedelta(minutes=10):%Y-%m-%d-%H%M}-x")
        self.env["MEET_DIR"] = str(self.dir)
        self.write(f"[{now - timedelta(minutes=8):%H:%M:%S}] Dan: old\n[{now - timedelta(minutes=1):%H:%M:%S}] Dan: new\n")
        self.assertEqual([l.split()[-1] for l in self.meet("tail", "--minutes", "3")], ["new"])

    def test_name_keeps_the_rest_and_rejects_other_labels(self):
        (self.dir / "speakers.json").write_text(json.dumps(
            {"participants": ["Al"], "speakers": {"Speaker 1": {"name": "Al", "source": "auto"}}}))
        self.meet("name", "Speaker 1", "Priya")
        saved = json.loads((self.dir / "speakers.json").read_text())
        self.assertEqual(saved, {"participants": ["Al"], "speakers": {"Speaker 1": {"name": "Priya", "source": "manual"}}})
        bad = subprocess.run([str(MEET), "name", "Dan", "X"], env=self.env, capture_output=True)
        self.assertNotEqual(bad.returncode, 0)

    def watch(self, seconds):
        p = subprocess.Popen([str(MEET), "watch"], env=self.env, stdout=subprocess.PIPE, text=True)
        time.sleep(seconds)
        ended = p.poll() is not None
        p.kill()
        return p.communicate()[0].splitlines(), ended

    def test_watch_survives_restarts_and_ends_at_stop(self):
        asks = self.dir / "asks.txt"
        asks.write_text('{"type":"ask","text":"one"}\n{"type":"ask","te')
        self.assertEqual(self.watch(1), (['{"type":"ask","text":"one"}'], False))
        with open(asks, "a") as f:
            f.write('xt":"two"}\n')
        self.assertEqual(self.watch(1), (['{"type":"ask","text":"two"}'], False))
        with open(asks, "a") as f:
            f.write('{"ts":"x","type":"stop"}\n')
        self.assertEqual(self.watch(1), (['{"ts":"x","type":"stop"}'], True))

    def test_watch_reports_a_dead_capture(self):
        sleeper = subprocess.Popen(["sleep", "60"])
        (self.dir / "meetcap.pid").write_text(str(sleeper.pid))
        p = subprocess.Popen([str(MEET), "watch"], env=self.env, stdout=subprocess.PIPE, text=True)
        time.sleep(0.6)
        sleeper.kill()
        sleeper.wait()
        time.sleep(0.8)
        p.kill()
        lines = p.communicate()[0].splitlines()
        self.assertEqual([json.loads(l)["type"] for l in lines], ["error"])

    def load(self, path=MEET):
        # `meet` has no .py suffix, so a plain import can't find it.
        module = types.ModuleType("meet")
        module.__file__ = str(path)
        exec(compile(MEET.read_text(), str(path), "exec"), module.__dict__)
        return module

    def test_finds_the_app(self):
        app = Path(self.tmp.name).resolve() / "Meeting Assistant.app"
        installed = self.load(app / "Contents/Resources/meet/meet")
        self.assertEqual(installed.MEETCAP, app / "Contents/MacOS/meetcap")
        self.assertEqual(installed.APP_SCRIPT, app / "Contents/Resources/meet/meetcap-app.sh")
        self.assertEqual(self.load().APP, MEET.parent.parent / "meetcap/dist/Meeting Assistant.app")

    def test_prompt_names_the_user(self):
        config = {"userName": "Ana", "codeDirs": []}
        command = self.load().claude_command(self.dir, "plan {user}", config, "m")
        prompt = command[command.index("--append-system-prompt") + 1]
        self.assertIn("You are Ana's assistant in a live meeting. Purpose: plan {user}\n", prompt)
        self.assertNotIn("{purpose}", prompt)

    def ending(self, writes_on_call):
        """The module with a fake capture script, and a fake claude that writes the summary on its n-th call."""
        module = self.load()
        bin = Path(self.tmp.name) / "bin"
        bin.mkdir()
        (bin / "claude").write_text(f"""#!/bin/sh
echo "$@" | tr '\\n' ' ' >> ../calls; echo >> ../calls
[ $(wc -l < ../calls) -ge {writes_on_call} ] && echo done > summary.md
exit 0
""")
        (bin / "capture").write_text("#!/bin/sh\nrm -f \"$2/meetcap.pid\"\n")
        for f in bin.iterdir():
            f.chmod(0o755)
        module.APP_SCRIPT = bin / "capture"
        module.claude_env = lambda folder: dict(os.environ, PATH=f"{bin}:{os.environ['PATH']}")
        (self.dir / "meetcap.pid").write_text(str(os.getpid()))
        self.write("[12:00:01] Dan: a\n")
        return module

    def finish(self, module):
        with contextlib.redirect_stdout(io.StringIO()) as out:
            module.finish(self.dir, {"userName": "Dan", "codeDirs": []}, {"purpose": "p", "model": "m"})
        calls = self.dir.parent / "calls"
        return out.getvalue(), calls.read_text().splitlines() if calls.exists() else []

    def test_finish_reopens_the_session_for_the_summary(self):
        module = self.ending(writes_on_call=1)
        out, calls = self.finish(module)
        self.assertIn("summary.md", out)
        self.assertEqual(len(calls), 1)
        self.assertIn("--continue --print --", calls[0])
        self.assertFalse(module.capture_running(self.dir))
        # A second run has nothing to do.
        self.assertEqual(len(self.finish(module)[1]), 1)

    def test_finish_falls_back_to_a_fresh_session(self):
        calls = self.finish(self.ending(writes_on_call=2))[1]
        self.assertEqual(["--continue" in c for c in calls], [True, False])

    def test_finish_without_speech_asks_claude_nothing(self):
        module = self.ending(writes_on_call=1)
        self.write("")
        out, calls = self.finish(module)
        self.assertEqual(calls, [])
        self.assertFalse(module.capture_running(self.dir))

    def test_quitting_claude_asks_first(self):
        module = self.load()
        for answer, ends in [("", True), ("y", True), ("n", False), ("No", False), (EOFError, True), (KeyboardInterrupt, False)]:
            def reply(_, answer=answer):
                if isinstance(answer, str):
                    return answer
                raise answer
            module.input = reply
            with contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(module.ask_to_end(), ends, answer)

    def test_purge(self):
        module = self.load()
        module.ROOT = Path(self.tmp.name)
        raw = {"transcript.txt", "asks.txt", "meetcap.log"}
        kept = {"meeting.json", "summary.md", "notes.md", "speakers.json"}

        def folder(name, days, files=raw | kept):
            d = module.ROOT / name
            d.mkdir()
            for f in files:
                (d / f).write_text("x")
                t = time.time() - days * 86400
                os.utime(d / f, (t, t))
            return d

        old = folder("2026-01-01-0900-old", 7.1)
        recent = folder("2026-01-02-0900-recent", 6.9)
        # Started long ago but written to since.
        active = folder("2026-01-03-0900-active", 30)
        (active / "transcript.txt").write_text("new")
        other = folder("trigger-test", 30)
        by_hand = folder("2026-01-04-slack-test", 30, raw)
        with contextlib.redirect_stdout(io.StringIO()) as out:
            module.purge(7)
            module.purge(7)
        self.assertEqual(out.getvalue().splitlines(), [f"purged the raw transcript of {old}"])
        self.assertEqual({f.name for f in old.iterdir()}, kept)
        for d in (recent, active, other):
            self.assertEqual({f.name for f in d.iterdir()}, raw | kept)
        self.assertEqual({f.name for f in by_hand.iterdir()}, raw)

    def test_version(self):
        out = self.meet("version")
        self.assertRegex(out[0], r"^meet \d+\.\d+\.\d+ \(checkout: ")
        self.assertEqual(self.meet("--version"), out)

        contents = Path(self.tmp.name) / "Meeting Assistant.app/Contents"
        installed = contents / "Resources/meet/meet"
        installed.parent.mkdir(parents=True)
        shutil.copy(MEET, installed)
        (contents / "Info.plist").write_bytes(plistlib.dumps({"CFBundleShortVersionString": "1.2.3"}))
        out = subprocess.run([str(installed), "version"], capture_output=True, text=True)
        self.assertEqual(out.stdout, "meet 1.2.3\n", out.stderr)


if __name__ == "__main__":
    unittest.main()
