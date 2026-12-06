# g10-qms: translate new strings through Weblate

Rule (from `~/.claude/skills/weblate-translation/SKILL.md`): `.po`/`.pot` in the repo are owned by
Weblate. Don't edit them in a feature MR. Round trip: CI extracts the `.pot` (bot commit
`[skip ci] [i18n] Update POT templates` on `dev`), Weblate merges the new msgids, you download,
translate, upload, Weblate commits to branch `weblate-translations`, and a bot MR goes to `dev`.

## Setup facts
- `wlc` is installed (`~/.local/bin/wlc`). The key is in `~/.config/weblate`; the repo `.weblate`
  holds `url = https://translate.vdx.vn/api/` and `translation = may10-odoo-qms`.
- Component slug = module name with hyphens: `g10_stock` is `g10-stock`, `g10_veston_production`
  is `g10-veston-production`. List them with
  `wlc list-components | rg '^slug:'`.
- Language code is `vi` (the file is `vi_VN.po` for g10_stock and `vi.po` for others; the slug path
  is still `.../vi`).

## Steps
1. Wait until the POT bot commit for your feature MR is on `dev`; otherwise the new msgids are not
   in Weblate yet. Check the open terms:
   `wlc show may10-odoo-qms/<slug>/vi | rg '^(translated|total|fuzzy|translated_percent):'`.
2. `wlc download may10-odoo-qms/<slug>/vi --output /tmp/hermes-weblate/<slug>.po`, keep a copy
   (`<slug>.orig.po`).
3. List the work: `msgattrib --untranslated --no-obsolete F` **and** `msgattrib --fuzzy --no-obsolete F`.
   Weblate's fuzzy guesses were wrong every time here:
   - "Load Production Data" was guessed as "Mã lỗi" (from "Production Defect").
   - "Outgoing Request" was guessed as "Phiếu yêu cầu".
   - "Production Outgoing Transfers" was guessed as "Điều chuyển tồn sau sản xuất".

   Fix all of them, including fuzzy entries that belong to other people's strings. Say which ones
   in the report.
4. Reuse the file's own glossary before inventing wording. `rg -F -A1 -x 'msgid "Transfer"' F`
   gave "Lệnh chuyển hàng"; "Manufacturing Orders" is "Lệnh sản xuất", "Draft" is "Nháp", and
   materials are "NPL" / "Nguyên phụ liệu".
5. **Edit with exact string replacement, not `polib.save()`.** polib re-wraps every long msgid in
   the file, which turned an 11-term change into a ~190-line diff. Replace each
   `[#, fuzzy\n#| msgid ...\n]msgid "..."\nmsgstr "..."` block with `s.count(old) == 1` asserted.
   Removing a fuzzy means dropping both the `#, fuzzy` line and the `#| msgid` line.
   Then `diff <orig> <new>` must show only your msgstr lines.
6. Gate: `msgfmt --check --check-format -o /dev/null F`, and both msgattrib counts must be 0.
7. `wlc upload may10-odoo-qms/<slug>/vi --input F`. Then `wlc show` should read 100% and fuzzy 0;
   re-download and print the target msgstrs to confirm.
8. `wlc commit` + `wlc push` per component. **Push returns 0 but doesn't land.** `wlc repo`
   still shows `needs_push: True` and "ahead of 'origin/dev' by 234 commits", which is a
   server-side problem. Don't retry. Check the real outcome on GitLab instead:
   - `git fetch upstream`, then
     `git show upstream/weblate-translations:<module>/i18n/vi.po | rg 'msgstr "<your text>"'`;
   - `glab mr list -R may10/odoo-qms --source-branch weblate-translations`. A bot MR
     ("chore(l10n): update translations", e.g. !1728, `mergeable`) carries the text to `dev`.

   Report the bot MR number, and tell the user to merge it. Mention that the Weblate admin should
   look at the stuck push.
9. Remove `/tmp/hermes-weblate`.

## Report
Show one table per component (msgid → Vietnamese), plus the corrected fuzzy guesses. Give the
Weblate % before and after, the bot MR, and the push status from step 8.
