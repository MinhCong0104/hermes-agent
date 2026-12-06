#!/usr/bin/env python3
"""Print user/assistant text turns from a Claude Code .jsonl transcript.
Usage: claude_transcript.py FILE.jsonl [max_chars_per_turn]
"""
import json, sys

path = sys.argv[1]
cap = int(sys.argv[2]) if len(sys.argv) > 2 else 2500
for line in open(path):
    try:
        d = json.loads(line)
    except ValueError:
        continue
    if d.get("type") == "last-prompt":
        print(f"=== LAST PROMPT: {d.get('lastPrompt')}")
        continue
    m = d.get("message") or {}
    role, c = m.get("role"), m.get("content")
    if role not in ("user", "assistant"):
        continue
    blocks = [{"type": "text", "text": c}] if isinstance(c, str) else (c or [])
    for b in blocks:
        if isinstance(b, dict) and b.get("type") == "text":
            print(f"--- {role[0].upper()} ({len(b['text'])})\n{b['text'][:cap]}")
