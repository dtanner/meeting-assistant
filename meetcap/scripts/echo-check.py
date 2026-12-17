#!/usr/bin/env python3
# ABOUTME: Compares the echo cancellers on this Mac's mic and speakers by playing a fake call and counting what leaks.
# ABOUTME: Prints device names and numbers only, so the result can be pasted into an issue or a PR.
import argparse
import json
import re
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from echo_score import leaks, matched, source, split, words

ROOT = Path(__file__).resolve().parent.parent
SAMPLES = ROOT / "samples"
APP = ROOT / "scripts/meetcap-app.sh"
MODES = {"off": "no cancellation", "apple": "Apple", "webrtc": "WebRTC"}
# Without --voice the call stops after this many turns, about half of it.
SHORT_TURNS = 5
SPEAKER = "Mic"
# dBFS; a live mic in a silent room is far above it.
DEAD_MIC = -90


def output_device():
    out = subprocess.run(["system_profiler", "-json", "SPAudioDataType"], capture_output=True, text=True, check=True).stdout
    devices = [d for group in json.loads(out)["SPAudioDataType"] for d in group.get("_items", [])]
    return next((d["_name"] for d in devices if d.get("coreaudio_default_audio_output_device") == "spaudio_yes"), "unknown")


def level(log):
    """Median of the mic's levels in a part of meetcap.log."""
    found = [float(x) for x in re.findall(rf"\[{SPEAKER} meter rms (-?[\d.]+) dBFS", log)]
    return statistics.median(found) if found else None


def play(seconds, prompts):
    """Plays the call for `seconds`, or all of it, and shows each prompt at its time."""
    wav = SAMPLES / "conversation.wav"
    player = subprocess.Popen(["afplay", *(["-t", str(seconds)] if seconds else []), str(wav)])
    begin = time.monotonic()
    try:
        for at, line in prompts:
            time.sleep(max(0, at - (time.monotonic() - begin)))
            print(f"    say: {line}", flush=True)
        if player.wait():
            sys.exit("echo-check: could not play the call")
    finally:
        player.kill()


def start(folder, mode):
    """Starts the capture. On Ctrl-C the script stops the app it launched, so wait for it instead of killing it."""
    child = subprocess.Popen(
        [APP, "start", folder, "--call-apps", "afplay", "--keep-bleed", "--no-triggers", "--no-names", "--no-diarize",
         "--meter", "--speaker", SPEAKER, "--echo-cancel", mode], stdout=subprocess.DEVNULL)
    interrupted = False
    while True:
        try:
            status = child.wait()
            break
        except KeyboardInterrupt:
            interrupted = True
    if interrupted:
        raise KeyboardInterrupt
    if status:
        sys.exit("echo-check: the capture did not start")


def run(mode, folder, seconds, prompts):
    """Records the fake call with one canceller. Returns the transcript and the log before and during the call."""
    log = folder / "meetcap.log"
    try:
        start(folder, mode)
        time.sleep(4)
        before = log.read_text()
        play(seconds, prompts)
        during = log.read_text()[len(before):]
        time.sleep(3)
    finally:
        subprocess.run([APP, "stop", folder], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return folder / "transcript.txt", before, during, log.read_text()


def score(transcript, conversation, script):
    own, call = split(transcript, SPEAKER)
    heard = [w for _, ws in own for w in ws]
    pairs = max(1, len(conversation) - 1)
    return {
        "leaked": min(100, round(100 * len(leaks(own, conversation, script)) / pairs)),
        "voice": round(100 * matched(script, heard) / len(script)) if script else None,
        "tapped": round(100 * matched(conversation, [w for _, ws in call for w in ws]) / len(conversation)),
    }


def verdict(results):
    """What the numbers say, from {mode: score}."""
    if min(r["tapped"] for r in results.values()) < 80:
        return ("Otto did not hear the call itself, so this check says nothing about echo. Allow Otto in System Settings > "
                "Privacy & Security > Screen & System Audio Recording, and try again.")
    off = results["off"]
    if off["level"] is None or off["level"] < DEAD_MIC or (off["leaked"] <= 2 and off["voice"] is not None and off["voice"] < 20):
        return ("Otto heard nothing from the mic, so this check says nothing about echo. Check the input device in System "
                "Settings > Sound, and `micChannel` in the config file if the mic is on another input of an audio interface.")
    if off["leaked"] <= 2:
        return "The mic does not pick up the call here, so there is nothing to cancel. Turn the speakers up if that is a surprise."
    cancellers = {mode: r for mode, r in results.items() if mode != "off"}
    # One that lets nothing at all through may keep the user out too; only their words can tell.
    silent = [mode for mode, r in cancellers.items() if (r["level"] is None or r["level"] < DEAD_MIC) and r["voice"] is None]
    if silent:
        names = " and ".join(MODES[mode] for mode in silent)
        return f"The mic was completely silent with {names}, so your own voice may be lost too. Run this with --voice to find out."
    if min(r["leaked"] for r in cancellers.values()) > 10:
        return "Neither canceller keeps the call out of the mic lines on this setup."
    # Losing the user's words is as bad as keeping the call's.
    cost = {mode: r["leaked"] + (100 - r["voice"] if r["voice"] is not None else 0) for mode, r in cancellers.items()}
    # Worth using: keeps the call out, loses few words that were there without it, and is not far behind the other one.
    least = max(1, (off["voice"] or 0) - 20)
    usable = [mode for mode, r in cancellers.items() if r["leaked"] <= 10 and (r["voice"] is None or r["voice"] >= least)
              and cost[mode] <= min(cost.values()) + 20]
    if not usable:
        return "Neither canceller works well on this setup: each one leaves the call in the mic lines or loses too many of your words."
    best = min(usable, key=cost.get)
    if max(cost.values()) - min(cost.values()) <= 5 and max(r["leaked"] for r in cancellers.values()) <= 10:
        text = "Both cancellers do about equally well on this setup."
    else:
        text = f"{MODES[best]}'s canceller does better on this setup."
        if best == "webrtc":
            text += ' To use it, put "echoCancellation": "webrtc" in ~/.config/otto/config.json.'
    voice = cancellers[best]["voice"]
    if voice is None:
        text += " This did not test your own voice over the call; --voice does."
    elif voice < 80:
        text += f" It kept only {voice}% of your words while the call was talking; quieter speakers or a closer mic help."
    return text


def main():
    parser = argparse.ArgumentParser(description="Compare the echo cancellers on this Mac's current mic and speakers.")
    parser.add_argument("--voice", action="store_true", help="also prompt you to read five lines over each call")
    args = parser.parse_args()
    if subprocess.run(["pgrep", "-f", "MacOS/meetcap listen"], stdout=subprocess.DEVNULL).returncode == 0:
        sys.exit("echo-check: Otto is recording; end that meeting first")
    if not (SAMPLES / "conversation.truth").exists() or not (SAMPLES / "conversation.wav").exists():
        subprocess.run([ROOT / "scripts/render-conversation.py"], check=True)

    turns = source(SAMPLES / "conversation.txt")
    seconds, prompts = None, []
    if args.voice:
        rows = [line.split("|") for line in (SAMPLES / "echo-script.txt").read_text().splitlines() if line and line[0] != "#"]
        prompts = [(float(at), text) for at, text in rows]
    else:
        turns = turns[:SHORT_TURNS]
        seconds = float((SAMPLES / "conversation.truth").read_text().splitlines()[SHORT_TURNS - 1].split()[1])
    conversation = words(" ".join(turns))
    script = words(" ".join(text for _, text in prompts))

    print(f"Plays a fake call through {output_device()} {len(MODES)} times, at the current volume.")
    print("Read each line aloud when it appears." if args.voice else "Please keep quiet until it is done.", flush=True)
    folder = Path(tempfile.mkdtemp(prefix="otto-echo-check-"))
    results, levels, delay, mic = {}, {}, None, "unknown"
    for mode, name in MODES.items():
        print(f"  {name}...", flush=True)
        (folder / mode).mkdir()
        transcript, before, during, log = run(mode, folder / mode, seconds, prompts)
        levels[mode] = level(before), level(during)
        results[mode] = score(transcript, conversation, script) | {"level": levels[mode][1]}
        if found := re.search(r"\[mic: (.+?), \d+ Hz", log):
            mic = found[1]
        if found := re.search(r"the call reached the mic after (-?\d+) ms", log):
            delay = found[1]

    print(f"\nMic: {mic}\nSpeakers: {output_device()}")
    print(f"Echo delay: {delay or 'unknown'} ms\n")
    db = lambda x: "-" if x is None else f"{x:.0f} dB"
    print(f"{'':18}{'call in mic lines':>18}{'mic during call':>17}{'before call':>13}" + ("  your words" if args.voice else ""))
    for mode, name in MODES.items():
        r, (quiet, call) = results[mode], levels[mode]
        print(f"{name:18}{r['leaked']:>17}%{db(call):>17}{db(quiet):>13}" + (f"{r['voice']:>11}%" if args.voice else ""))
    print(f"\n{verdict(results)}")
    quiet, call = levels["off"]
    if quiet is not None and call is not None and call - quiet < 12 and results["off"]["leaked"] > 2:
        print("The room is noisy compared with the call, so try again when it is quieter.")
    print(f"Transcripts and logs: {folder}")


if __name__ == "__main__":
    main()
