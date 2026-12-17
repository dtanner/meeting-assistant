#!/usr/bin/env python3
# ABOUTME: Renders samples/conversation.txt (voice|pause|text per line) into samples/conversation.wav, 16 kHz mono.
# ABOUTME: Also writes samples/conversation.truth (start end voice per turn), for checking diarization.
import subprocess
import tempfile
import wave
from pathlib import Path

RATE = 16_000
SAMPLES = Path(__file__).resolve().parent.parent / "samples"


def main():
    audio, truth = b"", []
    with tempfile.TemporaryDirectory() as tmp:
        for line in (SAMPLES / "conversation.txt").read_text().splitlines():
            if not line or line.startswith("#"):
                continue
            voice, pause, text = line.split("|")
            turn = f"{tmp}/turn.wav"
            subprocess.run(["say", "-v", voice, f"--data-format=LEI16@{RATE}", "-o", turn, text], check=True)
            with wave.open(turn) as f:
                spoken = f.readframes(f.getnframes())
            start = len(audio) / 2 / RATE
            truth.append(f"{start:.2f} {start + len(spoken) / 2 / RATE:.2f} {voice}\n")
            audio += spoken + bytes(2 * int(float(pause) * RATE))
    with wave.open(str(SAMPLES / "conversation.wav"), "wb") as f:
        f.setnchannels(1)
        f.setsampwidth(2)
        f.setframerate(RATE)
        f.writeframes(audio)
    (SAMPLES / "conversation.truth").write_text("".join(truth))
    print(f"conversation.wav: {len(audio) / 2 / RATE:.1f} s")


if __name__ == "__main__":
    main()
