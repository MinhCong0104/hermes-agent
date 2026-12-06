# Building account.move import files for Pico Retail (accounting-new.coreventure.vn)

Company 2 = Công ty cổ phần Pico Retail. DB `odoo18-accounting9`. Login `A1-user`/`123456`.

## Column mapping (verified dryrun 13/13 HD VCB T10/2026)

### Headers that Odoo auto-maps (recommended — fewer manual mapping steps):

| Column header | Technical field path | Notes |
|---|---|---|
| Đối tác | `partner_id` | Use `code` (e.g. `O1048967`) — NOT the full `display_name` (`O1048967 - NGÂN HÀNG...`). `display_name` is `code - short_name - name` and `name_search(operator='=')` won't match the concatenated form. |
| Mẫu hóa đơn | `account_einvoice_template_id` | Usually `1` |
| Ngày lập hóa đơn | `invoice_date` | `dd/mm/yyyy`, set `date_format=%d/%m/%Y` in import options |
| Ngày | `date` | Same as invoice_date for most bills |
| Số hóa đơn | `einvoice_number` | From e-invoice list column "Số hóa đơn" |
| Ký hiệu hóa đơn (VNPay) | `account_einvoice_serial_id` | From "Ký hiệu hóa đơn" |
| Ký hiệu hóa đơn (MISA) | `invoice_code` | Same as VNPay for most |
| Diễn giải | `pico_description` | |
| Tham chiếu | `ref` | |
| Chi tiết hóa đơn/Nhãn | `invoice_line_ids/name` | Line description |
| Chi tiết hóa đơn/Số lượng | `invoice_line_ids/quantity` | |
| Chi tiết hóa đơn/Đơn giá | `invoice_line_ids/price_unit` | **Tax-included total** for tax-included taxes (id 36/37/38). Untaxed amount for non-included taxes. |
| Chi tiết hóa đơn/Thuế/ID cơ sở dữ liệu | `invoice_line_ids/tax_ids/.id` | **Use DB ID, not name.** See tax table below. |
| Chi tiết hóa đơn/Tài khoản | `invoice_line_ids/account_id` | Full `code + name`: `6427120009 Chi phí dịch vụ ngân hàng` |
| Chi tiết hóa đơn/Phân bổ phân tích | `invoice_line_ids/analytic_distribution` | JSON string: `{"77": 100.0}` for Head Office (HO) |

### Why use DB ID for taxes (not name)

`KCT` (purchase, Pico Retail) has **14 rows** across companies + sale/purchase, all sharing `name='KCT'`.
Import by name → `Found multiple matches` warning, and Odoo picks the first (might be wrong company/type).
Using `Chi tiết hóa đơn/Thuế/ID cơ sở dữ liệu` with the exact id avoids all ambiguity.

### Purchase tax reference (company 2 Pico Retail):

| ID | Name | Rate | Price include | Use for |
|---|---|---|---|---|
| 3 | 10% | 10% | No (chưa gồm thuế) | Standard purchase VAT 10% |
| 4 | 8% | 8% | No | |
| 5 | 5% | 5% | No | |
| 6 | 0% | 0% | No | |
| 7 | KCT | 0% | No | Không chịu thuế (loan interest etc.) |
| 36 | Thuế GTGT được khấu trừ 10% (giá đã bao gồm thuế) | 10% | **Yes** | Bank fees (price_unit = tổng tiền thanh toán) |
| 37 | ...8% (giá đã bao gồm thuế) | 8% | Yes | |
| 38 | ...5% (giá đã bao gồm thuế) | 5% | Yes | |

### Common account codes:

| Code | Name | Used for |
|---|---|---|
| 6427120009 | Chi phí dịch vụ ngân hàng | Bank service fees |
| 6351100000 | Chi phí lãi vay ngân hàng | Loan interest |
| 6417090001 | Phí dịch vụ bán hàng Lazada | Lazada marketplace fees |

### Analytic accounts:

| ID | Name | Company |
|---|---|---|
| 77 | Head Office (HO) | Pico Retail |
| 116 | (check) | Pico Retail (Lazada) |

## E-invoice to Odoo field mapping (VCB bank invoices)

| E-invoice field | Odoo column | Transform |
|---|---|---|
| Thuế suất GTGT = 10 | Tax ID 36 | price_unit = Tổng tiền thanh toán (tax-included) |
| Thuế suất GTGT = -1 | Tax ID 7 (KCT) | price_unit = Tổng tiền thanh toán (= untaxed, no VAT) |
| Tên hàng hóa = "Phí dịch vụ ngân hàng" | Account 6427120009 | |
| Tên hàng hóa = "Thu lãi tiền vay" | Account 6351100000 | |
| Tên hàng hóa = "Phí xử lý giao dịch..." | Account 6427120009 | Keep original description |

## Dry-run on prod (A1-user uid=88)

A1-user **cannot `unlink` `base_import.import`** (group restriction). Reuse an existing row:
```python
imps = kw('base_import.import', 'search_read', [[['res_model','=','account.move'],['create_uid','=',88]]],
          {'fields': ['id'], 'limit': 1, 'order': 'id desc'})
imp = imps[0]['id']
kw('base_import.import', 'write', [[imp], {'file': csv_content, 'file_name': 't.csv', 'file_type': 'text/csv'}])
# ... execute_import with dryrun=True ...
kw('base_import.import', 'write', [[imp], {'file': False}])  # clear afterwards
```

## Building the xlsx with openpyxl

openpyxl is at `~/.local/lib/python3.11/site-packages` (not in Hermes venv).
Add `sys.path.append(...)` in `execute_code`. Copy styles from the user's template file.
Deliver two files: one matching the template's 15 columns, one with auto-map-ready headers.
