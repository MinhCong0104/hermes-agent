#!/usr/bin/env python3
"""Rewrite exactly ONE nginx `server {}` block, identified by a server_name
substring, leaving all other blocks untouched. Brace-balanced so it works even
when several server blocks share the same file.

Why: blind `sed s/18069/4000/` is dangerous when the old port repeats across
blocks. This isolates the target block by finding its `server {` opener before
the matching server_name line, then walking braces to its `}`.

Usage:
  python3 rewrite_server_block.py <conf_path> "<server_name_substr>" <new_block_file>
where <new_block_file> holds the full replacement `server { ... }` text.

Run on the remote host (heredoc the new block in), always after backing up the conf.
"""
import sys

def main():
    conf, needle, newblock_path = sys.argv[1], sys.argv[2], sys.argv[3]
    s = open(conf).read()
    new_block = open(newblock_path).read().rstrip() + "\n"
    lines = s.splitlines()

    name_idx = [i for i, l in enumerate(lines) if needle in l and "server_name" in l]
    if len(name_idx) != 1:
        sys.exit(f"expected exactly 1 server_name match for {needle!r}, got {name_idx}")
    ni = name_idx[0]

    # nearest 'server {' opener above the server_name line
    starts = [i for i in range(ni) if lines[i].strip().startswith("server {")]
    if not starts:
        sys.exit("no 'server {' opener found above server_name")
    bstart = max(starts)

    # walk braces to the matching close
    depth = 0
    bend = None
    for i in range(bstart, len(lines)):
        depth += lines[i].count("{") - lines[i].count("}")
        if depth == 0 and i > bstart:
            bend = i
            break
    if bend is None:
        sys.exit("unbalanced braces: no closing } for the block")

    old_block = "\n".join(lines[bstart:bend + 1])
    if old_block not in s:
        sys.exit("internal: reconstructed block not found verbatim")
    s2 = s.replace(old_block, new_block, 1)
    if s2 == s:
        sys.exit("no change produced (new block identical?)")
    open(conf, "w").write(s2)
    print(f"rewrote 1 block containing server_name ~ {needle!r}")

if __name__ == "__main__":
    main()
