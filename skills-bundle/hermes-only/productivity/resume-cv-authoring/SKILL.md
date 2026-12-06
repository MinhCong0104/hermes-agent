---
name: resume-cv-authoring
description: Rewrite, translate, or fact-check a CV/resume against the user's real work history (git repos, commits, modules), then render a print-ready A4 PDF from HTML. Use when the user sends a CV (PDF/DOCX) and asks to "check lại dự án", "sửa phần kinh nghiệm", "chuyển CV tiếng Việt", "font to lên", or adds/removes project lines.
---

# CV / resume authoring from real work history

## When
User sends a CV and asks to verify projects, rewrite experience, translate (EN↔VI), or tweak layout.
Expect many small follow-up edits in a row ("bỏ X", "thêm Y", "font to lên", "in ra A4 chữ bé").
Keep ONE editable source (HTML) and re-render after every edit.

## Workflow
1. **Extract the CV:** `pdftotext -layout <file.pdf> -` (Canva PDFs have a text layer).
2. **Inventory real work from git**, not from the old CV:
   - Loop every repo under `~/PyCharmMiscProject/**` (maxdepth 4): commit count, first/last date, remote
     for the user's author names (`--author=doanvh0812` etc.). Note: `--author=doan` also matches other
     people (e.g. `dhhai182479 <doanhuuhai03…>` in duoc-vuong) — check `%an <%ae>` before attributing.
   - Employer repos = remotes on the company GitLab/org (`gitlab.vdx.vn`, `vdx-vn`), plus client repos.
   - Per repo: touched-module counts (`git log --name-only`), deduped commit subjects, Odoo version from
     `__manifest__.py`.
   - **Who wrote the module?** `git log --all --format=%an -- <module>` before claiming a feature.
     The user's commits may only touch the edges (API, fixes) of a module someone else built (Pico
     `pico_manage_rebate` core = another dev). State the scope honestly and ask.
   - Modules can live only on feature branches: list `__manifest__.py` across all refs.
3. **Diff old CV vs evidence** and report a table: kept / corrected / added / removed (with reason).
   Remove claims with no code evidence, but ASK — the user may have done it elsewhere (Redis session
   store was "áp dụng module OCA", not in-repo code → user asked to put it back).
4. **Ask in the same reply** about: personal vs employer projects, naming clients (May 10, BVLand…),
   exact dates, scope of shared modules.

## Rendering (HTML → PDF)
- Source: `~/cv/<name>-vi.html`, plain CSS, Open Sans/Noto (Vietnamese glyphs).
- Render: `wkhtmltopdf -q --disable-smart-shrinking --enable-local-file-access -s A4 -T 12mm -B 12mm -L 14mm -R 14mm --encoding utf-8 in.html out.pdf`
- **`--disable-smart-shrinking` is mandatory.** Without it wkhtmltopdf scales the page ~0.8×: CSS 11.4pt
  printed as ~9pt and the user said "in ra giấy A4 thì chữ hơi bé".
- wkhtmltopdf has no flexbox: title + date on one line needs a `<table>` (right-aligned date cell).
- Use `page-break-inside: avoid` on each project block.
- Justify body text (`li, p { text-align: justify; }`); keep name / role / contact centered. Verify with
  `pdftotext -bbox` that most long lines reach the right margin (last line of each bullet stays ragged).
- Contact block: 2 centered lines (DOB • address • phone / email • GitHub); make GitHub an `<a href>` with
  `text-decoration:none` — wkhtmltopdf keeps it clickable; confirm with a byte grep of the PDF.
- Edits: patch the HTML with exact-match `str.replace` + `assert count==1`; remove whole project blocks
  with a regex over `<div class="block"><div class="proj">TITLE.*?</ul></div>` (assert 1 match), then
  grep the PDF text for the removed title to prove it's gone.
- Flatpak Chrome headless can't read `~/cv` (`ERR_FILE_NOT_FOUND`); wkhtmltopdf is the working path.
- **Measure the printed size, don't trust CSS:**
  `pdftotext -bbox out.pdf - | python3 -c "...most common word height.../1.362"` → body pt.
  Also check `pdfinfo` page count and where `\f` breaks fall after every edit.

## User preferences (this user)
- 2 pages A4 max, body ≈10.5pt printed; when content overflows, merge old-employer roles into one block
  rather than shrinking the font.
- Job titles in English: "ODOO DEVELOPER" (not "Lập trình viên Odoo"); role line under the name bold.
- Version range written as "Odoo (14 – 19)".
- Answer each edit with: PDF via `MEDIA:` + 1–3 lines of what changed; note the page count.
- Work-skill section should include AI-agent usage (Claude Code, Hermes Agent, MCP, skills, memory, tools)
  when relevant; project lines about AI were removed on request — don't re-add unasked.
- Removed on request, do not re-add: AI Drive, "Dự án khác" (VDXtract/VAS/Exedy), Digital Workplace,
  "AI trong Odoo & AI agent" project, OIDC SSO provider, Kubernetes, "tích hợp LLM và RAG vào Odoo".
- DevOps line wording accepted: Docker, Nginx, CI/CD; log rotation, lập lịch (cron), monitoring.
- Contact line: date of birth shown bare ("08/12/2001 • …"), no "Ngày sinh:" label.
- AI-agent skill line: keep MCP / skills / tool-subagent; the "memory lưu tri thức hạ tầng và quy ước dự án"
  clause was removed on request — don't re-add.
- Overview has a separate **Tích hợp API** line (REST, Webhook, sync with Viettel Post / VNPost / Flash
  Express / Misa); when adding a line like this, drop the duplicate phrase from neighbouring lines.
- User-supplied sentences get light copy-edit only (drop stray words like "API từ cho"), say what was fixed.
- JSON-2 API line must state the extensions beyond Odoo 19: whitelist-only exposed methods, and records
  addressable by the external system's ID (auto mapping + FK resolve).
- When the user says a project "thiếu nghiệp vụ", re-read module manifests (`summary`) on ALL branches and
  list business flows as grouped bullets (Mua hàng / Bán hàng / Công nợ / Sản xuất & QC), not module names.
- **Project bullets = one line per module/feature area**, labelled (`<b>Timesheet:</b> …`,
  `<b>Project Tracker:</b> …`). A run-on bullet of workflow details was called "hơi rời rạc. Chỉ cần nêu
  tính năng các module". Keep each line to the module's main capability; drop micro-details.
- **One skills section only**: "Tổng quan kỹ năng" absorbed the old "Kỹ năng kỹ thuật" list. Fold tools into
  the matching line (Odoo → Python/OWL/QWeb/JS; DevOps & hạ tầng → VMware/Redis/GitLab/GitHub Actions;
  CSDL & BI → PostgreSQL/MySQL) plus a "Ngôn ngữ & công cụ" line. Drop keywords no longer backed by any
  CV line (RAG, pgvector…) and say so.
- **"<hàm X> là ai contribute"**: creating commit via `git log -S "def X" -- <file>` (always pass the file
  path; `--all` over the whole Pico repo times out at 120 s), current ownership via
  `git blame -w --line-porcelain -L a,b HEAD -- <file> | rg '^author '`. If the CV claims it but the author
  is someone else, offer to remove that phrase.
- Metric removed on request: "sổ chi tiết tài khoản nhanh hơn 2–4 lần / ~770.000 bút toán". Keep only numbers
  the user is happy to defend.
- Dates: the user corrects facts directly in one line ("Redis là áp dụng module OCA", "Odoo 14 – 19");
  apply immediately, no re-confirmation.

Session detail (VDX project inventory, wording that was accepted): `references/vdx-cv-2026-11.md`.
