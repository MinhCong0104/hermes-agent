# "Tải file Excel mẫu" for a CSV/XLSX import wizard

Asked as "thêm tính năng down template excel mẫu". Built in ~1 pass, verified end to end.

## API
- `GET /imports/template.xlsx`, same permission as importing (`imports.manage`). Declare the route
  BEFORE `@Get(':id')` or Nest parses `template.xlsx` as an id (ParseUUIDPipe 400).
- Generate with the xlsx lib already in the repo (exceljs) — no static binary in git, no new dep:
  `@Header('Content-Type', '...spreadsheetml.sheet')`,
  `@Header('Content-Disposition', 'attachment; filename="<app>-mau-import.xlsx"')`,
  `return new StreamableFile(Buffer.from(await wb.xlsx.writeBuffer()))`.
- Workbook shape:
  - Sheet 1 = data (the importer reads only the first sheet). Headers chosen so the importer's
    `guessMapping` regexes match every column (Họ tên, Số điện thoại, Số điện thoại 2, Zalo ID,
    Ghi chú) → zero manual mapping on upload. Export headers from one const and reuse in tests.
  - Phone columns `style: { numFmt: '@' }` (Text) so Excel keeps the leading 0. Bold, frozen header.
  - 2 obviously fake sample rows covering the tricky cases (landline with +84, two numbers in one
    cell), note column says "xoá trước khi import".
  - Sheet 2 "Hướng dẫn": rules in Vietnamese (accepted phone formats, multi-number separators,
    row/size limits, what happens to duplicates, delete sample rows).

## Web
- Plain `<a href="/api/v1/imports/template.xlsx" download>` styled as an outline button next to
  "Chọn file". Same-origin cookie auth works; no fetch/blob code.

## Tests
- Unit: `importTemplate()` → real `parseUpload()` → headers equal the const, `guessMapping` maps all
  columns, leading 0 preserved, every sample row passes `mapRow`. Mutate one expectation once to
  prove the test can fail, then revert.
- Live: download through nginx (200, filename, `PK` magic) and upload the untouched file back:
  `suggestedMapping` covers all columns.
- e2e: `page.waitForEvent('download')` around the link click; check `suggestedFilename()` and the
  first two bytes are `PK`.

## Report to user
Mention the one open risk: sample rows get imported if the user forgets to delete them; offer to
auto-skip rows identical to the samples instead of doing it unasked.
