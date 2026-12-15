# =====================================================================
# Xóa học viên bị import trùng ở 4 lớp CĐMN K45 (CLASS-00481..00484)
# Model của Scheduled Action: Lớp học (pti.class)
#
# Logic: trong mỗi lớp, gom học viên theo (họ tên, ngày sinh). Nếu có từ 2
# partner trở lên thì giữ partner có ID nhỏ nhất (bản import đầu). Mỗi bản
# trùng sẽ bị xóa kèm đơn bán của nó, chỉ khi đạt đủ điều kiện an toàn:
#   - đơn bán chỉ gắn với đúng lớp này, ở trạng thái draft/sent/sale/cancel,
#     không có hóa đơn và không bị khóa
#   - partner không có hóa đơn, cơ hội CRM hay user, và không nằm ở lớp khác
# Partner trùng nào vi phạm một điều kiện thì bị BỎ QUA và ghi vào báo cáo.
#
# DRY_RUN = True: chỉ kiểm tra, không sửa gì. Bấm "Chạy thủ công" sẽ hiện
# popup báo cáo, giao dịch bị rollback.
# DRY_RUN = False: xóa thật. Tất cả trong 1 giao dịch, lỗi giữa chừng thì
# không có gì bị xóa. Báo cáo ghi vào Settings > Technical > Logging.
# Chạy lại lần 2 không xóa thêm gì vì không còn bản trùng.
# =====================================================================
DRY_RUN = True
CLASS_CODES = ['CLASS-00481', 'CLASS-00482', 'CLASS-00483', 'CLASS-00484']
ALLOWED_SO_STATES = ('draft', 'sent', 'sale', 'cancel')

Partner = env['res.partner'].with_context(active_test=False)
SO = env['sale.order'].with_context(active_test=False)
Move = env['account.move']
Lead = env['crm.lead'].with_context(active_test=False)
Klass = env['pti.class'].with_context(active_test=False)

classes = Klass.search([('code', 'in', CLASS_CODES)])
if len(classes) != len(CLASS_CODES):
    raise UserError("Không tìm đủ lớp: thấy %s / cần %s" % (classes.mapped('code'), CLASS_CODES))

report = []
skipped = []
to_delete_partners = Partner.browse()
to_delete_orders = SO.browse()

for cls in classes.sorted('code'):
    groups = {}
    for p in cls.partner_ids:
        key = (' '.join((p.name or '').lower().split()), p.dob)
        groups[key] = groups.get(key, Partner.browse()) | p

    n_unique = len(groups)
    n_dup = 0
    for key, ps in groups.items():
        if len(ps) < 2:
            continue
        ps = ps.sorted('id')
        keep = ps[0]
        for d in ps[1:]:
            orders = SO.search([('partner_id', '=', d.id)])
            reasons = []
            for o in orders:
                if o.state not in ALLOWED_SO_STATES:
                    reasons.append("%s trạng thái %s" % (o.name, o.state))
                if o.invoice_ids:
                    reasons.append("%s đã có hóa đơn" % o.name)
                if o.locked or o.is_locked:
                    reasons.append("%s đang bị khóa" % o.name)
                other_cls = o.order_line.mapped('class_id') - cls
                if other_cls:
                    reasons.append("%s có dòng thuộc lớp khác %s" % (o.name, other_cls.mapped('code')))
            if Move.search_count([('partner_id', '=', d.id)]):
                reasons.append("partner có hóa đơn/bút toán")
            if Lead.search_count([('partner_id', '=', d.id)]):
                reasons.append("partner có cơ hội CRM")
            if d.user_ids:
                reasons.append("partner gắn với user")
            if Klass.search_count([('partner_ids', 'in', d.id), ('id', '!=', cls.id)]):
                reasons.append("partner còn nằm ở lớp khác")
            if reasons:
                skipped.append("%s | %s (%s) id=%s, giữ id=%s: %s" % (
                    cls.code, d.name, d.dob, d.id, keep.id, '; '.join(reasons)))
                continue
            to_delete_partners |= d
            to_delete_orders |= orders
            n_dup += 1

    report.append("%s %s: %s partner trong lớp, %s học viên, %s bản trùng sẽ xóa" % (
        cls.code, cls.name, len(cls.partner_ids), n_unique, n_dup))

summary = "\n".join(report) + "\n\nTỔNG: xóa %s partner, %s đơn bán (%s)\nBỏ qua: %s" % (
    len(to_delete_partners), len(to_delete_orders),
    ', '.join(to_delete_orders.sorted('name').mapped('name')[:3]) + (' ...' if len(to_delete_orders) > 3 else ''),
    len(skipped))
if skipped:
    summary += "\n" + "\n".join(skipped[:50])

if DRY_RUN:
    log("[DRY RUN] Xóa trùng CĐMN K45\n" + summary)
    raise UserError("[DRY RUN - không sửa gì]\n\n" + summary)

# ---- Xóa thật ----
to_delete_orders.with_context(disable_cancel_warning=True).action_cancel()
to_delete_orders.unlink()
to_delete_partners.unlink()

after = ["%s: còn %s partner" % (c.code, len(c.partner_ids)) for c in classes.sorted('code')]
log("[ĐÃ XÓA] Xóa trùng CĐMN K45\n" + summary + "\n\nSau khi xóa:\n" + "\n".join(after))
