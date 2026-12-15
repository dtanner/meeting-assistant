"""python3 -m unittest discover -s meet/tests"""
import contextlib
import io
import json
import os
import plistlib
import shutil
import signal
import subprocess
import tempfile
import threading
import time
import types
import unittest
import unittest.mock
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

    def test_meetings_folder(self):
        module = self.load()
        reads = []
        module.load_config = lambda: reads.append(1) or {"meetingsDir": "~/Documents/Meetings"}
        with unittest.mock.patch.dict(os.environ, {"MEET_ROOT": ""}):
            self.assertEqual(module.root(), Path.home() / "Documents/Meetings")
            module.root()
        self.assertEqual(len(reads), 1)
        module = self.load()
        module.load_config = lambda: self.fail("MEET_ROOT wins over the config file")
        with unittest.mock.patch.dict(os.environ, {"MEET_ROOT": "/tmp/test-meetings"}):
            self.assertEqual(module.root(), Path("/tmp/test-meetings"))

    def test_finds_the_app(self):
        app = Path(self.tmp.name).resolve() / "Meeting Assistant.app"
        installed = self.load(app / "Contents/Resources/meet/meet")
        self.assertEqual(installed.MEETCAP, app / "Contents/MacOS/meetcap")
        self.assertEqual(installed.APP_SCRIPT, app / "Contents/Resources/meet/meetcap-app.sh")
        self.assertEqual(self.load().APP, MEET.parent.parent / "meetcap/dist/Meeting Assistant.app")

    def test_prompt_names_the_user(self):
        config = {"userName": "Ana", "codeDirs": []}
        command = self.load().claude_command(self.dir, config, {"purpose": "plan {user}", "model": "m"})
        prompt = command[command.index("--append-system-prompt") + 1]
        self.assertIn("You are Ana's assistant in a live meeting. Purpose: plan {user}\n", prompt)
        self.assertNotIn("{purpose}", prompt)
        self.assertNotIn("{code}", prompt)
        self.assertNotIn("--add-dir", command)

    def test_repo_here(self):
        module = self.load()
        self.addCleanup(os.chdir, os.getcwd())
        home = Path(self.tmp.name).resolve() / "home"
        repo = home / "code/app"
        (repo / "src").mkdir(parents=True)
        module.Path = type("FakePath", (type(Path()),), {"home": classmethod(lambda cls: cls(home))})
        os.chdir(repo / "src")
        self.assertIsNone(module.repo_here())
        subprocess.run(["git", "init", "-q", str(home)], check=True)  # dotfiles
        self.assertIsNone(module.repo_here())
        subprocess.run(["git", "init", "-q", str(repo)], check=True)
        self.assertEqual(module.repo_here(), str(repo))

    def test_claude_gets_the_code_folder(self):
        module = self.load()
        code = self.dir.parent / "code"
        repo = code / "app"
        repo.mkdir(parents=True)
        config = {"userName": "Ana", "codeDirs": [str(code)]}
        meeting = {"purpose": "p", "model": "m", "codeDir": str(repo)}
        command = module.claude_command(self.dir, config, meeting)
        at = command.index("--add-dir")
        self.assertEqual(command[at + 1:at + 4], [str(repo), str(code), "--"])
        self.assertIn(f"about the code in `{repo}`", command[command.index("--append-system-prompt") + 1])
        self.assertEqual(module.claude_env(self.dir)["CLAUDE_CODE_ADDITIONAL_DIRECTORIES_CLAUDE_MD"], "1")

    def test_chosen_folder(self):
        config = {"folders": [{"name": "Billing", "path": str(self.dir)}, {"name": "Gone", "path": "/no/such"}]}

        def chosen(folder):
            return self.load().chosen_folder(types.SimpleNamespace(folder=folder), config)

        self.assertEqual(chosen("billing"), (self.dir, "Billing"))
        self.assertEqual(chosen(str(self.dir)), (self.dir.resolve(), self.dir.name))
        self.assertEqual(chosen(None), (None, None))
        for name, says in [("Other", "Billing, Gone"), ("Gone", "/no/such")]:
            with self.assertRaisesRegex(SystemExit, says):
                chosen(name)

    def open_tab(self, terminal, folder="It's {folder}"):
        """What `meet open` runs: the terminal command's arguments, and the arguments its script gives `meet`."""
        base = Path(self.tmp.name).resolve()
        here = base / "it's here"
        here.mkdir()
        fake = here / "meet"
        fake.write_text(f'#!/bin/sh\nprintf "%s\\n" "$@" "$PWD" > "{base}/started"\n')
        bin = base / "bin"
        bin.mkdir()
        # Both fake terminals record their arguments and run the script, which is their last argument.
        for name in ("tab", "open"):
            (bin / name).write_text(f'#!/bin/sh\nprintf "%s\\n" {name} "$@" > "{base}/opened"\nfor s; do :; done\nexec "$s"\n')
            (bin / name).chmod(0o755)
        fake.chmod(0o755)
        module = self.load()
        module.HERE, module.MEETCAP, module.ROOT = here, fake, base / "none"
        module.load_config = lambda: {"folders": [{"name": "It's {folder}", "path": str(self.dir)}], "terminal": terminal}
        path = os.environ["PATH"]
        os.environ["PATH"] = f"{bin}:{path}"
        self.addCleanup(os.environ.__setitem__, "PATH", path)
        with contextlib.redirect_stderr(io.StringIO()) as err:
            module.cmd_open(types.SimpleNamespace(folder=folder))
        opened = (base / "opened").read_text().splitlines()
        self.assertFalse(Path(opened[-1]).exists(), "the script deletes itself")
        return opened[:-1], err.getvalue(), (base / "started").read_text().splitlines()

    def test_open_fills_in_the_terminal_command(self):
        opened, err, started = self.open_tab(["tab", "--dir", "{folder}", "--name={name}", "--", "{script}"])
        self.assertEqual(opened, ["tab", "--dir", str(self.dir), "--name=It's {folder}", "--"])
        self.assertEqual(err, "")
        self.assertEqual(started[:-1], ["start", "--folder", "It's {folder}"])

    def test_open_a_path(self):
        started = self.open_tab(["tab", "{script}"], folder=str(self.dir))[2]
        self.assertEqual(started[:-1], ["start", "--folder", str(self.dir.resolve())])

    def test_open_without_a_folder_starts_outside_any_repo(self):
        opened, _, started = self.open_tab(["tab", "{folder}", "{name}", "{script}"], folder=None)
        self.assertEqual(opened, ["tab", str(Path.home()), "Meeting"])
        self.assertEqual(started, ["start", str(Path.home())])

    def test_open_falls_back_to_terminal(self):
        opened, err, _ = self.open_tab(["no-such-terminal", "{script}"])
        self.assertEqual(opened, ["open", "-a", "Terminal"])
        self.assertIn("no-such-terminal", err)

    def test_folder_add_and_remove(self):
        module = self.load()
        base = Path(self.tmp.name).resolve()
        # Like `meetcap config --config <file>`: fails on broken JSON and on a setting it rejects.
        module.MEETCAP = base / "meetcap"
        module.MEETCAP.write_text("""#!/usr/bin/env python3
import json, sys
config = json.load(open(sys.argv[3]))
sys.exit("rejected") if config.get("hotkey") == "bad" else print(json.dumps({"retentionDays": 7}))
""")
        module.MEETCAP.chmod(0o755)
        real = base / "dotfiles.json"
        module.CONFIG = base / "new/config.json"

        def saved(action, name, path=None):
            with contextlib.redirect_stdout(io.StringIO()):
                module.cmd_folder(types.SimpleNamespace(action=action, name=name, path=path))

        saved("add", " It's  é ", str(self.dir))
        self.assertEqual(json.loads(module.CONFIG.read_text()), {"folders": [{"name": "It's é", "path": str(self.dir)}]})

        module.CONFIG = base / "link.json"
        module.CONFIG.symlink_to(real)
        before = {"later": {"x": [1]}, "hotkey": "f13", "folders": [{"name": "A  b", "path": "~/a", "note": 1}]}
        real.write_text(json.dumps(before))
        real.chmod(0o640)
        saved("add", "C", str(self.dir))
        saved("remove", "c")
        self.assertEqual(json.loads(real.read_text()), before)
        self.assertTrue(module.CONFIG.is_symlink())
        self.assertEqual(real.stat().st_mode & 0o777, 0o640)
        for action, name, path in [("add", "a b", "/no/such"), ("add", " ", str(self.dir)), ("add", "-x", str(self.dir)),
                                     ("remove", "Z", None)]:
            with self.assertRaises(SystemExit):
                saved(action, name, path)
        self.assertEqual(json.loads(real.read_text()), before)
        saved("remove", "A  b")
        self.assertEqual(json.loads(real.read_text())["folders"], [])

        for broken in ["{ not json", '{"hotkey": "bad"}']:
            real.write_text(broken)
            with self.assertRaises(SystemExit):
                saved("add", "C", str(self.dir))
            self.assertEqual(real.read_text(), broken)
        self.assertEqual([f.name for f in base.iterdir() if f.name.startswith(".")], [])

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

    def test_one_start_at_a_time(self):
        module = self.load()
        module.ROOT = Path(self.tmp.name) / "Meetings"
        module.MEETCAP = MEET
        lock = module.ROOT / ".starting"
        other = subprocess.Popen(["sleep", "60"])
        self.addCleanup(other.kill)
        module.ROOT.mkdir()
        lock.write_text(f"{other.pid}\n")
        for refused in (module.check_can_start, module.claim_start):
            with self.assertRaises(SystemExit) as error, contextlib.redirect_stderr(io.StringIO()):
                refused()
            self.assertIn("another meeting is starting", str(error.exception))
        module.release_start()  # not this start's lock
        self.assertEqual(lock.read_text(), f"{other.pid}\n")
        # A start that was killed leaves its lock behind.
        other.kill()
        other.wait()
        module.claim_start()
        self.assertEqual(lock.read_text(), f"{os.getpid()}\n")
        module.release_start()
        self.assertEqual(list(module.ROOT.iterdir()), [])

    def test_interrupted_start_waits_for_capture_cleanup(self):
        """Ctrl-C reaches the capture script as well, and it stops what it launched before it exits."""
        module = self.load()
        script = Path(self.tmp.name) / "capture"
        script.write_text("#!/bin/sh\ntrap 'sleep 0.5; touch \"$2/cleaned\"; exit 130' INT\nwhile :; do sleep 0.1; done\n")
        script.chmod(0o755)
        module.APP_SCRIPT = script

        def interrupt():
            time.sleep(0.5)
            subprocess.run(["pkill", "-INT", "-f", str(script)])
            os.kill(os.getpid(), signal.SIGINT)

        threading.Thread(target=interrupt).start()
        self.assertEqual(module.start_capture(self.dir, []), 130)
        self.assertTrue((self.dir / "cleaned").exists())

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
