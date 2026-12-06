# Bộ skill — hướng dẫn cài đặt cho AI agent

Gói này gồm **95 skill** (không trùng). Mỗi skill là một thư mục có `SKILL.md`
(YAML frontmatter `name` + `description`, rồi hướng dẫn dạng Markdown), có thể kèm
`scripts/`, `references/`, `templates/`, `assets/`.

> Nếu bạn là AI agent đang đọc file này: làm theo mục "Quy trình cho agent" bên dưới,
> rồi báo lại cho người dùng danh sách skill đã cài và các chỗ `<REDACTED>` cần điền.

## Cấu trúc gói

| Thư mục | Số skill | Ý nghĩa |
|---|---|---|
| `shared/` | 19 | Dùng được cho mọi agent (Google Workspace `gws-*`, `archify`, `orca-*`, `recipe-*`, `find-skills`, `reverse-engineer-anything`, `orca-computer-use`...) |
| `hermes-only/` | 42 | Viết cho Hermes Agent, chia theo nhóm (`productivity/`, `software-development/`, `research/`...). Phần lớn vẫn đọc được với agent khác |
| `claude-only/` | 33 | Viết cho Claude Code (`odoo-development-skill`, `postgres-patterns`, `gsap-*`...) |
| `zalo-bot-only/` | 1 | `odoo-transfer-receipt-intake` cho bot chat Zalo |
| `CATALOG.md` | | Bảng tên + mô tả từng skill: đọc để chọn skill cần cài |

Mỗi tên skill chỉ xuất hiện **một lần** trong gói.

## Cài theo từng agent

Đặt **mỗi thư mục skill** (thư mục chứa `SKILL.md`) vào thư mục skill của agent.
Giữ nguyên `scripts/`, `references/`... đi kèm.

| Agent | Thư mục skill | Ghi chú |
|---|---|---|
| **Claude Code** | `~/.claude/skills/<tên>/SKILL.md` (toàn máy) hoặc `.claude/skills/<tên>/` (theo repo) | Phẳng, một cấp. Tự nạp khi khởi động phiên mới |
| **Hermes Agent** | `~/.hermes/skills/<nhóm>/<tên>/SKILL.md` | Cho phép lồng theo nhóm. Profile khác: `~/.hermes/profiles/<profile>/skills/`. Kiểm bằng `hermes skills list` |
| **Codex CLI** | `~/.codex/skills/<tên>/SKILL.md` | Phẳng |
| **OpenCode** | `~/.config/opencode/skills/<tên>/SKILL.md` | Phẳng |
| **Agent chung (chuẩn `.agents`)** | `~/.agents/skills/<tên>/SKILL.md` | Nhiều agent đọc chung thư mục này; có thể symlink từ thư mục của từng agent sang đây |
| **Agent không hỗ trợ skill** (Cursor, Windsurf, Copilot, ChatGPT...) | Không có loader | Chép nội dung `SKILL.md` cần dùng vào file rule/instruction của agent (`.cursor/rules/*.mdc`, `AGENTS.md`, custom instructions), hoặc dặn agent "đọc `<đường dẫn>/SKILL.md` trước khi làm việc X" |

### Lệnh mẫu (Linux/macOS)

```bash
unzip skills-bundle-*.zip && cd skills-bundle

# Claude Code: shared + claude-only + hermes-only, làm phẳng
mkdir -p ~/.claude/skills
find shared claude-only hermes-only -name SKILL.md -exec dirname {} \; \
  | while read d; do cp -rn "$d" ~/.claude/skills/; done

# Hermes: giữ nhóm cho hermes-only, shared + claude-only để ở gốc
mkdir -p ~/.hermes/skills
cp -rn hermes-only/. ~/.hermes/skills/
cp -rn shared/. claude-only/. ~/.hermes/skills/
cp -rn zalo-bot-only/. ~/.hermes/profiles/zalo-bot/skills/productivity/ 2>/dev/null || true

# Codex / OpenCode / .agents: như Claude Code, đổi thư mục đích
```

`cp -n` không ghi đè skill đã có cùng tên. Muốn cập nhật thì xoá thư mục skill cũ trước.

## Quy trình cho agent

1. Đọc `CATALOG.md`. Hỏi người dùng muốn cài **tất cả** hay chỉ nhóm/skill nào.
2. Xác định agent đích và thư mục skill (bảng trên). Thư mục chưa có thì tạo.
3. Với mỗi skill được chọn: kiểm tra đích chưa có thư mục cùng tên. Có rồi thì so nội dung,
   **hỏi trước khi ghi đè**.
4. Chép cả thư mục skill. Agent cần cấu trúc phẳng thì bỏ cấp nhóm (`productivity/`...).
5. Đặt quyền thực thi: `chmod +x <skill>/scripts/*.sh <skill>/scripts/*.py` (nếu có).
6. Tìm chỗ cần điền: `grep -rn "<REDACTED>" <thư mục skill>`. Liệt kê cho người dùng,
   **không tự bịa giá trị**. Khuyến nghị chuyển sang biến môi trường hoặc kho bí mật thay vì ghi vào file.
7. Kiểm tra mỗi `SKILL.md` có frontmatter hợp lệ (`---`, `name:`, `description:`, `---`) và
   `name` khớp tên thư mục.
8. Khởi động lại phiên/agent để nạp skill, rồi xác nhận skill hiện trong danh sách
   (Claude Code: hỏi "liệt kê skill"; Hermes: `hermes skills list`).

## Lưu ý quan trọng

- **Dữ liệu đặc thù:** nhiều skill trong `hermes-only/` (ví dụ `vni-erp`, `odoo-data-ops`,
  `odoo-docker-migration`, `cryptojacking-incident-response`) chứa tên miền, IP, tên DB,
  quy trình của **hạ tầng riêng** người dùng. Dùng cho hệ thống khác thì sửa lại phần đó.
- **Bí mật đã bị che:** mật khẩu thật thay bằng `<REDACTED>`. Không commit file đã điền mật khẩu lên git.
- **Tool riêng của agent:** skill Hermes có thể nhắc tool như `terminal`, `browser_exec`,
  `skill_manage`, `cronjob`. Agent khác dùng tool tương đương (shell, trình duyệt...) — logic
  và bước làm vẫn áp dụng được.
- **Phụ thuộc:** một số `scripts/` cần Python 3, `uv`, `docker`, `sshpass`, `rg`, `playwright`.
  Đọc phần đầu script trước khi chạy.
- **Không gồm:** plugin Claude Code từ marketplace (cài lại bằng `/plugin`), skill cài sẵn của
  Codex/OpenCode/Hermes không bị sửa đổi.
