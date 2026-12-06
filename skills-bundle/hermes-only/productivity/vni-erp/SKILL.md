---
name: vni-erp
description: Hỏi đáp và can thiệp dữ liệu trên erp.vni.edu.vn (Odoo 18 Enterprise, DB vni3) — CRM tuyển sinh, đơn hàng học phí, lớp học pti.class, kế toán, chấm công. Dùng khi user hỏi về số liệu/chức năng/logic của hệ thống VNI Education.
---

# VNI Education ERP (erp.vni.edu.vn)

## Kết nối

- URL `https://erp.vni.edu.vn`, DB `vni3`, Odoo **18.0 Enterprise**, user `admin` / `<REDACTED>` (uid=2, tên hiển thị "Trần Văn Luận").
- XML-RPC bắt buộc **https** (http trả 301 làm hỏng ServerProxy).
- Script tra cứu: `python3 ~/.hermes/skills/productivity/vni-erp/scripts/q.py` — có `count | read | group | fields | call`.
  Trong execute_code: `sys.path.insert(0,'/home/doan/.hermes/skills/productivity/vni-erp/scripts'); from q import x`
- Schema cache (208 module, 648 model, 17.6k field custom): `~/.hermes/vni_erp/schema.json` (2.7MB — **grep/đọc bằng code, đừng in ra**).
- Repo addons custom: `/home/doan/PyCharmMiscProject/odoo/vni_edu` (git doanvh0812). Grep ở đây khi cần hiểu logic compute/constraint.

## Quy tắc trả lời

1. Luôn tra số liệu thật qua XML-RPC, không suy đoán.
2. Trước khi tin một field: check `compute` + `store`. Field compute NOT-store không search/group được → phải tính bằng Python sau khi read.
3. Field custom hay chồng logic core (như bên fata: `summary_state`). Nghi ngờ số lạ → grep repo `vni_edu` trước khi kết luận.
4. Ghi/sửa dữ liệu prod: hỏi xác nhận, làm từng bước, verify sau mỗi bước.

## Bản đồ nghiệp vụ

Luồng chính: `crm.lead` (cơ hội tuyển sinh) → `sale.order` (đơn học phí) → `pti.class` (lớp) → `account.move` (hóa đơn thu/chi).

| Model | Ý nghĩa | Ghi chú |
|---|---|---|
| `res.partner` | Học viên / giáo viên / trường | `customer_type`: student, teacher, high_school, worker, other |
| `crm.lead` | Cơ hội tuyển sinh | `opportunity_type`: sale, resale |
| `sale.order` | Đơn ghi danh / học phí | `state` **có thêm** `confirmed` (Đã xác nhận) và `completed` (Hoàn thành) ngoài draft/sent/sale/cancel. `order_type`: regular, special |
| `sale.order.tuition.schedule` | Kế hoạch thu học phí từng đợt | `sale.order.number_of_payment`, `fist_tuition` (ngày thu đầu) |
| `pti.class` | Lớp học | `state`: draft, open, study, done, certified. `partner_ids`=học viên, `employee_id`=giảng viên, `product_id`=khóa học, `out_invoice_ids`/`in_invoice_ids` = HĐ thu/chi |
| `vni.class.move` | Hóa đơn gắn lớp | module vni_invoice |
| `account.move` | Hóa đơn / bút toán | chuẩn Odoo |
| `company.branch` | Chi nhánh: Hà Nội(1), HCM(2), Lạng Sơn(3), Hải Phòng(4), Bắc Ninh(5) | 1 company duy nhất — phân vùng bằng branch, **không** phải multi-company |
| `crm.team` | 1=Team Binh(sale), 7=Team sale(sale), 4=Ban Truyền thông(marketing), 8=Sếp Tổng(marketing) | `sale_team_type`: marketing/sale |
| `hr.attendance`, `hr.payslip` | Chấm công (máy face + Viindoo payroll) | |

Module custom quan trọng: `vni_master` (branch, product, tuition schedule, utm.channel, tracking), `vni_sale_management` (toàn bộ CRM chia số/luồng/khóa đơn), `vni_invoice`, `vni_accounting`, `pti_management` (lớp học), `vni_hr_payroll` + `vni_excellence` (KPI, đánh giá 360), `face_recognize_attendance`, `vni_delivery_ems`, `vni_edu_dashboard/website/news`. Bên thứ ba: Viindoo/TVTMA (HR payroll, máy chấm công), ks_dashboard_ninja.

## Cơ chế đặc thù cần biết

- **Chia số tự động (auto-fill lead)**: `crm.team.autofill_user_strategy`, `so_luong_co_hoi_dau_ngay`, `return_in_days` (quay vòng số), `tilesuygiamcohoi`, `uutienchiasohangcho`. Lịch sử: `crm.lead.opportunity.assignment(.line)`, hàng chờ `...line.delayed`.
- **Khóa đơn 1 người truy cập**: `sale.order.lock` + `is_locked`. Sửa đơn qua RPC có thể vướng khóa.
- **Luồng (flow)**: `crm.lead.flow`, `res.partner.flow` — trạng thái đi của cơ hội/liên hệ, có bảng history riêng.
- **Tracking hành vi user**: `ir.model.tracking` + field `vni_tracking_view_marker` trên nhiều model (đánh dấu mở form, nội bộ — bỏ qua khi báo cáo).
- **Record rule "Hạn chế dữ liệu phòng tuyển sinh"** áp trên sale.order, pti.class, account.move. Admin uid=2 bypass, nhưng nếu query hộ user khác phải tính đến.
- 2 cron rác tên `a` và `abc` trên Sales Order Line (1 tháng/lần) — nghi debug sót, cảnh báo user nếu có bất thường dữ liệu SOL.

## Quy mô dữ liệu (khảo sát 2026-08)

partner 6.8k · lead 1.6k · SO 5.5k · SOL 5.5k · account.move 3.6k · pti.class 319 · tuition.schedule 2.1k · employee 16 · users 17. Dữ liệu bắt đầu từ 12/2025.

## Hạ tầng (host .122 = "vni22", 101.99.3.122)

> **2026-11-30: `.122` bị đóng** (22/80/443/5433/18069 đều closed). **Đã restore `vni3` lên lx01 `.104`** từ backup
> 17/11 (Drive zip; cuối dữ liệu: SO tạo 14/11, 28 user, 6.789 SO, filestore 3035/3035). `ssh -p 10422 lx01@103.154.244.98`
> (key, nhóm docker): `~/vni-erp` gồm `src/` = `origin/main` (addons_path thêm `/mnt/vni_edu/hrm`), `vni-erp-odoo`
> (đang chạy, 4 worker) + `vni-erp-db` (postgres:16), volume `vni-erp_filestore`, secrets `.env`. Log:
> `docker exec vni-erp-odoo grep … /var/log/odoo/server.log`. **Cron + mail server đang TẮT** (49 cron) — bật lại
> khi user chốt bỏ `.122`. Đường vào: `.104` `~/webserversetup/nginx/conf.d/erp.conf` → gateway `.98`
> `sites-available/erp_vni.conf` (:80). DNS `erp.vni.edu.vn` vẫn trỏ `101.99.3.122` → chờ user đổi A sang
> `103.154.244.98` rồi certbot trên `.98`. Trước đó XML-RPC test qua gateway: `-H "Host: erp.vni.edu.vn" http://103.154.244.98`.
> Cách dựng/restore: `odoo-docker-migration` → `references/new-instance-on-existing-host.md` §4e–4f. Mục dưới là cấu hình cũ.

- SSH `ssh -i ~/.ssh/id_ed25519 -o IdentitiesOnly=yes root@101.99.3.122`. erp chạy trong container `vni-dev-18`: nginx `vni_edu.conf` trỏ về `localhost:18069` và `/websocket` về `:18072`. PG nằm trên host, cổng 5433 (`sudo -u postgres psql -p 5433 -d vni3`).
- Config `/opt/odoo18/vni_dev/vni_edu/config/dev/` gồm `workers=2` và `limit_time_cpu=600`. Log ở `/opt/odoo18/vni_dev/vni_edu/logs/server.log`, file nặng hơn 4GB: chỉ đọc bằng `tail -c`, không grep cả file.
- Odoo khởi động với `-u vni_edu_website`, nên mỗi lần restart là upgrade module, gây CPU cao lúc khởi động.
- **Web quay tròn, mọi URL timeout** thì kiểm tra `parent_id` tự trỏ chính mình trên `hr_employee`. Trưởng phòng có `parent_id` tự tính ra chính mình, làm search panel của `pti.class` lặp vô hạn và chiếm hết 2 worker. Xem `dockerized-service-health-triage` → `references/odoo-hang-worker-saturation.md`.

## Pitfalls

- Đừng `search_read` không `fields` trên model nhiều field custom (sale.order 167 field) — trả về khổng lồ.
- `read_group` trên field compute NOT-store sẽ lỗi; check `fields` trước.
- Dump `ir.model.fields` toàn DB ~17k dòng — luôn lọc theo `model` hoặc `modules`.
- `hr.attendance.attendance_type` relation `_unknown` (model bị gỡ) — đọc field này có thể lỗi.

## Verify nhanh

```bash
python3 ~/.hermes/skills/productivity/vni-erp/scripts/q.py count sale.order '[["state","=","sale"]]'
python3 ~/.hermes/skills/productivity/vni-erp/scripts/q.py fields pti.class invoice
```
