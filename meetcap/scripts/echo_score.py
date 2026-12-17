# ABOUTME: Scores an echo-test transcript: Dan: lines against the script, all other lines against the conversation.
# ABOUTME: echo-check.py uses its parts for the mic lines of a check.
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


def split(path, speaker):
    """The transcript's lines as (line, words), those of `speaker` and all others."""
    own, call = [], []
    with open(path) as f:
        for line in f:
            m = re.match(r"\[[\d:]+\] ([^:]+): (.*)", line)
            if m:
                (own if m[1] == speaker else call).append((line.rstrip(), words(m[2])))
    return own, call


def leaks(own, conversation, script):
    """Pairs of neighboring words in the speaker's lines that only the conversation has."""
    pairs = set(zip(conversation, conversation[1:])) - set(zip(script, script[1:]))
    return [f"{a} {b}" for _, ws in own for a, b in zip(ws, ws[1:]) if (a, b) in pairs]


def main():
    transcript, script_path, conversation_path = sys.argv[1:4]
    dan, call = split(transcript, "Dan")
    script = words(" ".join(source(script_path)))
    conversation = words(" ".join(source(conversation_path)))
    dan_words = [w for _, ws in dan for w in ws]
    call_words = [w for _, ws in call for w in ws]
    leaked = leaks(dan, conversation, script)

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


if __name__ == "__main__":
    main()
