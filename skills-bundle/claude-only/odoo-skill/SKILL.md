---
name: odoo-skill
description: Use when developing or debugging Odoo PDF reports. Covers BOTH engines — (1) QWeb/wkhtmltopdf: logo/image centering, header layout, fonts, "renders fine local but wrong on server/Docker"; and (2) py3o ODT/ODS (LibreOffice engine): editing content.xml with lxml, the repack+headless-render verify loop, py3o token/for-loop directives, soft-page-break splitting ${} tokens, table cell/border/colspan surgery, decoupling shared-grid columns, plus ODS page-style/margin/header & broken-named-range traps. Hard-won from a 15-commit logo saga and a multi-session cutting-ticket ODT rework.
version: 1.1.0
source: local-git-analysis + session experience
---

# Two report engines — know which one you have

Odoo prints via TWO unrelated engines. Check `ir.actions.report.report_type` FIRST:
- **`qweb-pdf`** → HTML/CSS rendered by **wkhtmltopdf**. See the section below.
- **`py3o`** → an `.odt`/`.ods` template rendered by **LibreOffice headless** (`report_py3o` module). See "Odoo py3o ODT/ODS Report Templates". `report.paperformat` is IGNORED here (it's wkhtmltopdf CLI args) — page size/margins come from the file's Page Style.

# Odoo QWeb PDF Report Development (wkhtmltopdf)

Distilled from a long debugging saga (yolo_lab, Odoo 18). The meta-lesson: **PDF report bugs are almost always the wkhtmltopdf engine, not your CSS.** Reproduce the *exact* engine + flags before changing anything, or you will burn 10 commits guessing.

## THE GOLDEN RULES (read first)

1. **Verify with Odoo's REAL wkhtmltopdf flags, never ad-hoc ones.** `--disable-smart-shrinking` in particular HIDES vertical-centering bugs. Get the exact args:
   ```python
   # in `odoo-bin shell`:
   env['ir.actions.report']._build_wkhtmltopdf_args(env.ref('module.paperformat_x'), False)
   ```
   Typical real args for a dpi=90 paperformat: `--page-size A4 --dpi 90 --zoom 1.067 --margin-* ... --orientation Portrait` with **smart-shrinking ON**. Render your test HTML with *these*.

2. **"Looks fine local, wrong on server/Docker" = wkhtmltopdf version mismatch.** Odoo requires `wkhtmltopdf 0.12.6 (with patched qt)`; distro packages (e.g. Fedora's `0.12.6-7`) are plain Qt and render `vertical-align`/tables/images differently. **Fix local to match prod**, don't tune to the wrong engine:
   ```bash
   # patched-qt build, install to ~/.local/bin (PATH ahead of /usr/bin), no sudo:
   curl -sSL -o /tmp/wk.rpm https://github.com/wkhtmltopdf/packaging/releases/download/0.12.6.1-3/wkhtmltox-0.12.6.1-3.fedora37.x86_64.rpm
   cd /tmp && rpm2cpio wk.rpm | cpio -idmv
   install -m755 usr/local/bin/wkhtmltopdf  ~/.local/bin/
   install -m755 usr/local/bin/wkhtmltoimage ~/.local/bin/
   wkhtmltopdf --version   # must say "with patched qt"
   ```
   The CLI binary statically embeds patched Qt (no extra libs). Restart Odoo after (it caches the binary path/version at startup).

3. **Don't trust your eyes — measure.** PDF MD5 changing ≠ template reloaded (Odoo stamps a fresh timestamp each render). Rasterize and compare pixels:
   ```bash
   pdftoppm -r150 file.pdf out          # -> out-1.png; scan rows for logo vs text center
   pdftoppm -r100 a.pdf a; pdftoppm -r100 b.pdf b; md5sum a-1.png b-1.png  # same hash = NOT reloaded
   ```

## THE HEADLESS VERIFICATION LOOP (fastest debug; beats user reprint round-trips)

Drive Odoo's real pipeline against the running DB, no UI:
```bash
cd <odoo-src> && echo "PYCODE" | <venv>/bin/python odoo-bin shell -c ./config/db.conf -d <db> --no-http --dev=xml
```
- Concurrent with a running instance (Postgres MVCC). `--no-http` avoids port clash. `--dev=xml` reads QWeb templates from the `.xml` file so you test edits WITHOUT `-u`.
- Render real PDF: `pdf,_ = env['ir.actions.report']._render_qweb_pdf('module.report_name', recs.ids); open('/tmp/x.pdf','wb').write(pdf)`.
- **Caveat:** `<img src="/web/image/..">` won't fetch under `--no-http`. To test layout, dump the body Odoo feeds wkhtmltopdf and render it yourself with the real flags + a `file://` image:
  ```python
  html,_ = rep._render_qweb_html('module.report_name', recs.ids)
  body = rep._prepare_html(html)[0][0]            # exact body sent to wkhtmltopdf
  open('/tmp/body.html','w').write(body)
  ```
  Then `sed` the `/web/image/<id>` src to `file://.../logo.png` and run `wkhtmltopdf <REAL_FLAGS> --enable-local-file-access /tmp/body.html out.pdf`.
- Inspect an attachment's image: `base64.b64decode(env.ref('m.attach').datas)` → write → `magick identify -format '%wx%h %@'` (catches lopsided canvas / wrong logo in DB).
- A standalone test harness MUST `<link>` Bootstrap 5 (`cdn.jsdelivr.net/npm/bootstrap@5.3.3`) — Odoo reports load it and its reboot (`img,svg{vertical-align:middle}`, table resets) changes rendering. A bare harness lies.

## RELOAD SEMANTICS (what needs `-u` vs just reprint)

- **View/QWeb/CSS change** → reloads on reprint when server runs `--dev=xml`. No `-u`.
- **`ir.attachment` data (logo file), paperformat, any data-file record** → **needs `-u module`**. `--dev=xml` does NOT reload these. A restart alone also doesn't re-apply data files.
- If "I upgraded and it's still old": suspect wrong DB, a Studio/inherited view overriding `arch`, or `noupdate="1"`. Verify live arch in Settings → Technical → Reports → … → Document Template.

## IMAGE / LOGO VERTICAL CENTERING (the saga — do this, skip the 10 commits)

Under real Odoo flags (smart-shrinking ON), **wkhtmltopdf will NOT reliably vertically-center an inline `<img>` in a tall table cell.** These all FAIL: `vertical-align:middle` on cell+img (Bootstrap's `img{vertical-align:middle}` pins it to a top line-box), the `line-height`=cell-height trick (works only with `--disable-smart-shrinking`, i.e. not in prod), inline `padding` hacks (font/dpi-fragile), and **`background-image` on the cell (wkhtmltopdf draws a 1px border box around any bg-image element — even on a `<div>`)**.

**DURABLE FIX: top-align both cells, size the logo so its height ≈ the text-block height.** Tops and bottoms line up → reads as centered, and it's deterministic (independent of shrink/dpi):
```css
.hdr { width:100%; border-collapse:collapse !important; border:0 !important; table-layout:fixed;
       border-bottom:2px solid #4ab3c8; padding-bottom:12px; margin:0 0 16px; }
.hdr * { border:0 !important; }
.hdr td { border:0 !important; padding:0; background-color:transparent !important; vertical-align:top; }
.hdr-logo { width:250px; text-align:center; }
.hdr-logo img { width:210px; height:auto; vertical-align:top; }   /* ~190px tall ≈ 7-line block */
.hdr-info { vertical-align:top; padding-left:16px; }
```
```xml
<table class="hdr"><tr>
  <td class="hdr-logo"><img t-att-src="'/web/image/%s' % logo_id"/></td>
  <td class="hdr-info">…company block…</td>
</tr></table>
```
- Use a real `<table>` (not `display:table` divs) but know it only suppresses default cell borders, doesn't fix centering.
- Keep logo asset on a **white opaque canvas**, never transparent margins (the white-box edge shows as a faint frame). Re-center a lopsided logo: `magick orig -fuzz 5% -trim +repage -background white -gravity center -extent WxH -alpha remove -alpha off logo.png`.
- Load via `<img src="/web/image/<id>">` (reliable). A base64 data-URI `<img>` also works; a data-URI *background* works in a bare test but is killed by `background: transparent !important` resets (the `background` shorthand wipes `background-image`; use `background-color`) AND draws the border box — avoid.

## QWeb PRINT CONVENTIONS (project-typical, Odoo 18)

- **`background-color`, never the `background` shorthand**, on cell resets — the shorthand wipes any `background-image` and `!important` beats inline styles.
- **No literal `<` inside `<style>`** (incl. CSS comments) — `<style>` content is parsed as XML; `<` and `&` break it, `>` is fine.
- **Bootstrap traps in wkhtmltopdf:** `.row`/`.col-*` don't wrap (siblings squeeze horizontally → use plain stacked `<div>` or CSS table cells); never use `.table` class (its descendant selectors add cell borders that bloom on low-dpi) — use custom classes + scoped `table * { border:0 !important }`.
- **Layout:** `t-call="web.basic_layout"` + inline header (NOT `web.external_layout`, which reserves a wkhtmltopdf header zone → big top gap; fix is the paperformat, applied only after `-u`).
- **Fonts:** exotic fonts (e.g. "Be Vietnam Pro") aren't in Docker images → unpredictable fallback (different glyph metrics shift layout). Diagnose actual font with `pdffonts file.pdf`; align environments with `apt-get install fonts-noto` + restart (wkhtmltopdf reads font cache once at startup).
- **v18 API:** `doc.tax_totals` (not `tax_totals_json`+`json.loads`); `t-call="account.document_tax_totals"` needs BOTH `tax_totals` AND `currency` set or it crashes; dates via `t-options="{'widget':'date','format':'dd/MM/yyyy'}"`.

## DEBUG CHECKLIST FOR "PRINT LOOKS WRONG"

1. `wkhtmltopdf --version` local vs server — both must be `with patched qt`. If not, fix #2 above.
2. Reproduce with Odoo's **exact** `_build_wkhtmltopdf_args` (esp. smart-shrinking, dpi, zoom). Most "I can't reproduce" is a flag mismatch.
3. Dump `_prepare_html` body → confirm the expected markup/data-URI/CSS actually survived into what wkhtmltopdf receives.
4. `pdftoppm` + pixel-measure the offset; `magick identify '%@'` the image canvas. Don't eyeball.
5. Confirm reload path (`-u` for assets/paperformat/attachment; `--dev=xml` for views).

---

# Odoo py3o ODT/ODS Report Templates (LibreOffice engine)

`report_type = py3o`. Pipeline: `template.odt|.ods` → py3o fills `${...}` tokens (Genshi) → **LibreOffice headless `--convert-to pdf`** → PDF. Completely different from wkhtmltopdf. Distilled from a multi-session cutting-ticket (`g10_hybrid_production`) ODT rework + several ODS print fixes.

## GOLDEN RULES

1. **The `.odt`/`.ods` is read from the FILESYSTEM at render time → NO `-u` needed for template edits.** But: changes to the report-DATA Python method (`get_..._data()`) need a **server restart** (Python loads at startup), and changes to the `ir.actions.report` record (`action_report.xml`, e.g. `print_report_name`) need **`-u <module>`**. A template-only `.odt` edit is live immediately.
2. **`report.paperformat` is ignored.** Page size, margins, orientation come from the file's **Page Style** (LibreOffice), not `paperformat_id`. Setting `margin=0` on the action does nothing.
3. **Edit `content.xml` with lxml, never blind string-replace; then ALWAYS verify with the headless render loop** before handing off. ODT/ODS are zip+XML — namespace-aware editing only.

## THE EDIT → REPACK → RENDER LOOP (use every time)

```bash
# 1. unzip
mkdir /tmp/x && cd /tmp/x && unzip -oq /path/report.odt
# 2. edit content.xml with lxml (namespaces from root.nsmap). xmllint --noout to validate.
# 3. REPACK — never `zip -r out.odt .` (pulls in temp files like content_fmt.xml -> soffice
#    "source file could not be loaded"). Instead update ONE member in a copy of the original:
cp /path/report.odt /tmp/new.odt
cd /tmp/x && zip /tmp/new.odt content.xml      # in-place, keeps mimetype stored-first
# 4. render headless. -env:UserInstallation IS REQUIRED if any soffice instance is running
#    (else lock -> exit 2 "could not be loaded").
soffice --headless -env:UserInstallation=file:///tmp/lo_profN --convert-to pdf --outdir /tmp/r /tmp/new.odt
# 5. rasterize + read the PNG (crop region with PIL). Render the ORIGINAL the same way to compare.
pdftoppm -png -r 150 -f 1 -l 1 /tmp/r/new.pdf /tmp/r/out
# 6. apply + sanity: cp new.odt over repo file; assert zipfile.namelist()[0]=='mimetype',
#    testzip() is None, lxml parses content.xml. Keep a /tmp backup of the original.
```

**PLACEHOLDER vs REAL render — critical:** a headless render shows `${...}` tokens LITERALLY. That's fine for static layout (cell positions, borders, dividers) but placeholders are usually LONGER than real data → they do NOT reveal data-length-dependent issues (wrapping, overflow, column width). For those, render the REAL py3o output with data via odoo shell:
```python
act = env.ref('<module>.<report_action>')
content, ext = act._render(act.report_name, [<rec_id>])   # ext 'pdf', content[:5]==b'%PDF-'
open('/tmp/real.pdf','wb').write(content)
```
This loads the CURRENT Python code (so it also confirms a not-yet-restarted server is the cause of a "works in shell, fails in browser" mismatch).

## py3o TOKEN & DIRECTIVE GOTCHAS

- **`${expr}` tokens must live in a SINGLE text run.** If any element splits the token — most commonly a `<text:soft-page-break/>` that LibreOffice auto-inserts at a pagination point, or the `$` landing in a different `<text:span>` than `{...}` — py3o can't see `${...}` and renders it LITERALLY (e.g. broken `$ ... {ql['x'] }`). Fix: merge into one clean span, remove the soft-page-break. When editing an ODT, audit token-bearing `<text:p>` for stray `soft-page-break`/extra spans. (A soft-page-break sitting BETWEEN two complete tokens is harmless — leave it.)
- **A `\n` in a py3o string value does NOT create a line break** (collapses to a space; text flows and wraps by width). To render a list one-item-per-line, use a py3o **for-loop in the template**, not newline-joined text. The loop is two hyperlink markers around the repeated content:
  ```xml
  <text:p><text:a xlink:href="py3o://for=%22x%20in%20line0.get('items')%22">for="x in line0.get('items')"</text:a></text:p>
  <text:p>${x}</text:p>
  <text:p><text:a xlink:href="py3o:///for">/for</text:a></text:p>
  ```
  py3o CONSUMES the `for`/`/for` marker paragraphs in the real render; each item yields one `${x}` paragraph. (Model returns a `list`; add it as a new key in the report dict.) Encode the href: spaces→`%20`, quotes→`%22`, keep literal apostrophes.
- **Directive nesting** (typical contract): `for="obj in objects"` → `with="data=obj.get_..._data()"` → `for="line in data.get('data')"` → `with="line0=line[0]"`, `if="len(line)>1"` then `with="line1=line[1]"` (odd last pair safe). Keys are read as `${line0['key']}`.
- **`print_report_name`** is a Python expression for the DOWNLOAD filename (lives in the action record, needs `-u`). `report_name` is the unique technical id the controller searches by — keep it unique, NEVER put an expression there (two reports sharing a `report_name` string → `ensure_one()` crash). Append fields with `or` fallback: `'... - %s' % (o.production_id.name, o.fabric_id.name or ', '.join(o.fabric_ids.mapped('name')))`.

## ODT TABLE SURGERY (cells, borders, spans)

ODT tables: each `<table:table-row>` has cell elements where **element count == column-slot count** (a `colspan=2` cell is ONE `<table:table-cell number-columns-spanned="2">` followed by ONE `<table:covered-table-cell>` filling the covered slot). So "first N cell-elements = left columns" is reliable for splitting a shared row.

- **Borders are encoded per-cell BY POSITION** (`fo:border-top/bottom/left/right` in the cell's `style:table-cell-properties` automatic-style). When you MOVE/REORDER cells, the box border moves with them and breaks. Patch by cloning the automatic-style with the corrected border and reassigning `@table:style-name` (only on real cells, skip covered). E.g. top row needs `border-top`, the physical last row needs `border-bottom`; after compacting rows, set border-bottom on the new last row and clear it on the one that left.
- **To move a field's value closer to its label**, give the value cell a smaller starting column: change `[label colspan2 (A+B)] [covered] [value (C)]` → `[label (A)] [value colspan2 (B+C)] [covered]`. To shrink the whole label column, reduce that column's `column-width` and ADD the delta to the next column (keep their SUM constant so other rows' value columns don't shift) — bounded by the widest label that must still fit on one line.
- **Wrapping fix:** a unit/word wrapping off the end of a cell (e.g. "lá"/"đôi") is a too-narrow column in a nested table. Widen that column, shrink its sibling, keep the table total constant.

### Decoupling a column in a shared-grid table (independent row heights)
Problem: in a single table where left+right columns share each physical row, tall left content (big/multi-line cells) stretches the shared rows, leaving gaps in the short-content column. To pack one column tightly **independent of the other's row heights**: replace that column's cells across ALL rows with ONE spanning cell at row 0 (`number-columns-spanned` = its width, `number-rows-spanned` = total rows) that carries the box borders (left=divider, right/top/bottom), holding a **nested borderless table** with the content packed; rows 1..N get covered-cells for those slots. MOVE the original `<text:p>` into the nested cells (preserves fonts + py3o tokens). Generic over multiple identical tables (e.g. two tickets/page). Reordering rows WITHIN a shared grid (rotating cell-groups + border patch) is the lighter alternative when you only need a different order, not independent heights.

## ODS-SPECIFIC TRAPS (spreadsheet templates saved from Excel)

- **`UndefinedError: "A"/"FieldType"/... not defined`** at `<Expression 'A'>` → **broken named-ranges** inherited from an XLSX→ODS Save-As, NOT a template-syntax bug. `grep 'table:named-expression' content.xml` for `expression="#[.REF]!"`. Fix in LibreOffice Calc: **Sheet → Named Ranges and Expressions → Manage (Ctrl+F3)** → delete the broken ones → save.
- **Content "pushed to the bottom"/blank pages** → trailing EMPTY rows (LibreOffice keeps rows to 50-70 after content) make total height exceed the page. `grep number-rows-repeated content.xml`; delete the empty rows in Calc. (Also: a styled empty cell next to content can block text overflow → looks clipped/stray chars.) When user says "form structure missing when data empty", it's layout, not empty data.
- **White margins despite `paperformat margin=0`** → fix the **Page Style** in Calc: Format → Page Style → Page tab margins 0; Sheet tab untick H/V centering; set Print Range to the data area. paperformat is ignored for py3o.
- **"Sheet1" header + "Page X" footer baked into the PDF** → LibreOffice Default Page Style header/footer. Turn off in Format → Page Style → Header/Footer tabs (untick "on"), or edit `styles.xml` (remove `style:header/footer` in the master-page) for batch, or switch `py3o_filetype` `pdf`→`xls` to sidestep PDF page furniture entirely.

## py3o DEBUG CHECKLIST

1. Confirm `report_type=py3o` (LibreOffice engine; paperformat irrelevant).
2. Edit `content.xml` (lxml) → `xmllint --noout` → repack ONE member into a copy → headless render with isolated `-env:UserInstallation`.
3. For data-dependent layout (wrap/overflow), render REAL py3o (`act._render`) with a representative record — placeholders mislead.
4. Token renders literally? → split by `soft-page-break`/multi-span; merge to one run. Need multi-line? → for-loop, not `\n`.
5. Moved cells / wrong borders? → clone the cell automatic-style with corrected `fo:border-*`, reassign `@table:style-name`.
6. Browser print errors but shell render works? → server not restarted for the Python data-method change. Action/filename change not applied? → `-u <module>`.
7. ODS "undefined"/"pushed down"/"Sheet1 header"/"white margins" → see ODS-SPECIFIC TRAPS, not template syntax.
