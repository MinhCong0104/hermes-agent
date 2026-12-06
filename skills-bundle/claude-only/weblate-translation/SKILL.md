---
name: weblate-translation
description: Use when translating untranslated or fuzzy terms for an Odoo module, when asked to translate a component, fill missing msgstr, or sync .po files — this project routes all translation through Weblate, never direct .po edits in the repo.
---

# Weblate Translation

## Overview

`.po` / `.pot` files in this repo are **owned by Weblate**. Editing them directly gets
overwritten on the next Weblate sync — silently, with no conflict.

The round trip: GitLab CI extracts `.pot` → Weblate merges new terms into each `.po`
→ you download, translate, upload → Weblate commits and pushes to GitLab → MR.

## The Iron Law

```
NEVER edit .po or .pot files directly in the repo
```

Translation changes go through Weblate (`wlc download` → translate → `wlc upload`)
and land via the GitLab MR. A direct edit is lost work, not a shortcut.

## Quick Reference

| Step | Command |
|---|---|
| Find component slug | `wlc list-components \| grep -i <name>` |
| Check what needs work | `wlc show <project>/<slug>/vi` |
| Download | `wlc download <project>/<slug>/vi --output /tmp/weblate/vi.po` |
| Count untranslated | `msgattrib --untranslated --no-obsolete FILE \| grep -c '^msgid "'` |
| Count fuzzy | `msgattrib --fuzzy --no-obsolete FILE \| grep -c '^msgid "'` |
| Validate | `msgfmt --check --check-format -o /dev/null FILE` |
| Upload | `wlc upload <project>/<slug>/vi --input FILE` |
| Commit + push | `wlc commit <project>/<slug>` then `wlc push <project>/<slug>` |
| Verify push landed | `wlc repo <project>/<slug> \| grep needs_push` |

## Traps

These cost real time. The upstream guide documents none of them.

### 1. Component slug ≠ module name

Weblate slugifies with hyphens. Module `g10_stock` → slug `g10-stock`.
Wrong slug gives a misleading `Error: Object not found on the server`.

```bash
wlc list-components | grep -i g10_stock   # find the real name/filemask
wlc list-translations | grep -A2 g10_stock # or read file_url, slug is in the path
```

### 2. Weblate's fuzzy guesses are usually wrong — check every one

Weblate pre-fills near-matches and flags them `#, fuzzy`. They count as
"not untranslated" so `msgattrib --untranslated` misses them entirely.
Real examples from one component, all three wrong:

| msgid | Weblate guessed | Correct |
|---|---|---|
| `Mã hàng` | Khách hàng | Mã hàng |
| `Original Quantity` | SL ban đầu (m) | SL gốc |
| `Take By Sample Quantity` | Số lượng mẫu | Lấy theo số lượng lấy mẫu |

Always run **both** `--untranslated` and `--fuzzy`. To accept a fuzzy translation,
delete the `#, fuzzy` and `#| msgid ...` lines — leaving them keeps it flagged.

### 3. Vietnamese msgid translates to itself

Odoo labels written directly in Vietnamese in the source (`string='Mã hàng'`)
appear as English-position msgids. `msgstr` is the same string, not a translation.

### 4. Match the glossary already in the file

Before inventing wording, grep the file for how sibling terms are already
translated — `Style`/`Style Code`/`Styles` → "Mã hàng", `Total Rolls`/`Total
Packages` → "Tổng số kiện". Consistency beats a better standalone phrasing.

### 5. `wlc push` returns exit 0 even when it fails

Push is fire-and-forget. Always verify:

```bash
wlc repo <project>/<slug> | grep -E "needs_push|merge_failure|^status"
```

`needs_push: True` after a push means it did not reach GitLab. Check `status` —
`ahead of 'origin/dev' by N commits` with N large means Weblate has been unable
to push for a while (branch protection, expired credential). That is a server-side
problem: the translation is safe on Weblate, but report it rather than retrying.

## Setup

`wlc` reads `~/.config/weblate` (global, holds the key) plus a repo-level
`.weblate` (holds `url` + `translation` project). The key goes under `[keys]`
with the API URL as the option name — `key =` inside `[weblate]` is rejected:

```ini
[weblate]
url = https://translate.vdx.vn/api/

[keys]
https://translate.vdx.vn/api/ = <API_KEY>
```

`url` must end in `/api/`; a bare server URL returns HTML and `wlc` fails with
`Error: Server returned invalid JSON`.

## Translating

Fill every empty `msgstr` and fix every fuzzy. Keep intact:

- `msgid` values — must match byte-for-byte
- Placeholders — `%s`, `%d`, `%(name)s`, `\n`, XML tags in views

Edit with an exact-match script that asserts each replacement hits exactly once,
so a silent miss fails loudly instead of skipping a term:

```python
for old, new in pairs:
    n = s.count(old)
    if n != 1:
        raise SystemExit('MISMATCH (%d): %r' % (n, old))
    s = s.replace(old, new)
```

`msgfmt --check-format` is the gate that catches a dropped or renamed
placeholder — always run it before upload.

## Common Mistakes

| Mistake | Consequence |
|---|---|
| Editing `.po` in the repo | Overwritten on next Weblate sync |
| Only checking `--untranslated` | Wrong fuzzy translations ship |
| Keeping `#, fuzzy` after fixing | Term still counts as unfinished |
| Trusting `wlc push` exit code | Believing it reached GitLab when it did not |
| Inventing wording per term | Same concept translated 3 ways in one file |
