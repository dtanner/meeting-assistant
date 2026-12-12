"""Scores an echo-test transcript: Dan: lines against the script, all other lines against the conversation."""
import re
import sys
from difflib import SequenceMatcher


def words(text):
    return re.findall(r"[a-z0-9']+", text.lower())


def source(path):
    with open(path) as f:
        return [line.rstrip("\n").split("|")[-1] for line in f if line.strip() and not line.startswith("#")]


def matched(expected, heard):
    blocks = SequenceMatcher(None, expected, heard, autojunk=False).get_matching_blocks()
    return sum(b.size for b in blocks)


transcript, script_path, conversation_path = sys.argv[1:4]
dan, call = [], []
with open(transcript) as f:
    for line in f:
        m = re.match(r"\[[\d:]+\] ([^:]+): (.*)", line)
        if m:
            (dan if m[1] == "Dan" else call).append((line.rstrip(), words(m[2])))

script = words(" ".join(source(script_path)))
conversation = words(" ".join(source(conversation_path)))
dan_words = [w for _, ws in dan for w in ws]
call_words = [w for _, ws in call for w in ws]
pairs = set(zip(conversation, conversation[1:])) - set(zip(script, script[1:]))
leaked = [f"{a} {b}" for _, ws in dan for a, b in zip(ws, ws[1:]) if (a, b) in pairs]

hit = matched(script, dan_words)
extra = len(dan_words) - hit
call_hit = matched(conversation, call_words)
print("\nDan lines:")
print("\n".join("  " + line for line, _ in dan) or "  (none)")
print("\nCall lines:")
print("\n".join("  " + line for line, _ in call) or "  (none)")
print(f"\nDan's script words heard:    {hit}/{len(script)}")
print(f"Extra words in Dan lines:    {extra}")
print(f"Call phrases in Dan lines:   {len(leaked)} {leaked[:8] if leaked else ''}")
print(f"Conversation words heard:    {call_hit}/{len(conversation)}")
ok = hit >= 0.85 * len(script) and extra <= 0.15 * len(script) and not leaked and call_hit >= 0.85 * len(conversation)
print("PASS" if ok else "FAIL")
