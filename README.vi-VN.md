<p align="center">
  <img src="assets/banner.png" alt="Hermes Agent" width="100%">
</p>

# Hermes Agent ☤
<p align="center">
  <a href="https://hermes-agent.nousresearch.com/">Hermes Agent</a> | <a href="https://hermes-agent.nousresearch.com/">Hermes Desktop</a>
</p>
<p align="center">
  <a href="https://hermes-agent.nousresearch.com/docs/"><img src="https://img.shields.io/badge/Docs-hermes--agent.nousresearch.com-FFD700?style=for-the-badge" alt="Tài liệu"></a>
  <a href="https://discord.gg/NousResearch"><img src="https://img.shields.io/badge/Discord-5865F2?style=for-the-badge&logo=discord&logoColor=white" alt="Discord"></a>
  <a href="https://github.com/NousResearch/hermes-agent/blob/main/LICENSE"><img src="https://img.shields.io/badge/License-MIT-green?style=for-the-badge" alt="Giấy phép: MIT"></a>
  <a href="https://nousresearch.com"><img src="https://img.shields.io/badge/Built%20by-Nous%20Research-blueviolet?style=for-the-badge" alt="Phát triển bởi Nous Research"></a>
  <a href="README.md"><img src="https://img.shields.io/badge/Lang-English-blue?style=for-the-badge" alt="English"></a>
  <a href="README.zh-CN.md"><img src="https://img.shields.io/badge/Lang-中文-red?style=for-the-badge" alt="中文"></a>
  <a href="README.ur-pk.md"><img src="https://img.shields.io/badge/Lang-اردو-green?style=for-the-badge" alt="اردو"></a>
  <a href="README.es.md"><img src="https://img.shields.io/badge/Lang-Español-orange?style=for-the-badge" alt="Español"></a>
</p>

**Agent AI tự cải thiện do [Nous Research](https://nousresearch.com) phát triển.** Đây là agent duy nhất có vòng học tích hợp sẵn — nó tạo kỹ năng (skill) từ trải nghiệm, tự hoàn thiện kỹ năng khi đang dùng, tự nhắc mình ghi nhớ kiến thức, tìm lại các cuộc hội thoại cũ, và xây dần mô hình ngày càng sâu về bạn qua từng phiên. Chạy trên VPS 5 đô, cụm GPU, hoặc hạ tầng serverless gần như không tốn phí khi nhàn. Không bị gắn vào laptop — nói chuyện với nó qua Telegram trong lúc nó làm việc trên máy ảo đám mây.

Dùng model nào cũng được — [Nous Portal](https://portal.nousresearch.com), OpenRouter, OpenAI, endpoint riêng, và [nhiều nhà cung cấp khác](https://hermes-agent.nousresearch.com/docs/integrations/providers). Đổi bằng `hermes model` — không sửa code, không bị khóa nhà cung cấp.

<table>
<tr><td><b>Giao diện terminal thật</b></td><td>TUI đầy đủ: soạn thảo nhiều dòng, tự hoàn thiện lệnh slash, lịch sử hội thoại, ngắt-rồi-chuyển hướng, và luồng kết quả công cụ theo thời gian thực.</td></tr>
<tr><td><b>Sống đúng nơi bạn đang ở</b></td><td>Telegram, Discord, Slack, WhatsApp, Signal và CLI — tất cả từ một tiến trình gateway. Chép lời từ tin nhắn thoại, hội thoại liền mạch giữa các nền tảng.</td></tr>
<tr><td><b>Vòng học khép kín</b></td><td>Bộ nhớ do agent tự tuyển chọn, kèm nhắc định kỳ. Tự tạo kỹ năng sau các tác vụ phức tạp. Kỹ năng tự hoàn thiện khi đang dùng. Tìm phiên bằng FTS5 kèm tóm tắt LLM để nhớ xuyên phiên. Mô hình hóa người dùng theo phép biện chứng <a href="https://github.com/plastic-labs/honcho">Honcho</a>. Tương thích chuẩn mở <a href="https://agentskills.io">agentskills.io</a>.</td></tr>
<tr><td><b>Tự động hóa theo lịch</b></td><td>Bộ lập lịch cron tích hợp, gửi kết quả tới bất kỳ nền tảng nào. Báo cáo hàng ngày, sao lưu ban đêm, kiểm toán hàng tuần — viết bằng ngôn ngữ tự nhiên, chạy không cần trông.</td></tr>
<tr><td><b>Ủy thác và chạy song song</b></td><td>Tạo subagent biệt lập cho các luồng việc song song. Viết script Python gọi công cụ qua RPC, gom pipeline nhiều bước thành lượt không tốn ngữ cảnh.</td></tr>
<tr><td><b>Chạy mọi nơi, không chỉ laptop</b></td><td>Bảy backend terminal — local, Docker, SSH, Singularity, Modal, Daytona và Vercel Sandbox. Daytona và Modal cho persistence serverless — môi trường của agent ngủ khi nhàn và thức khi có việc, gần như không tốn phí giữa các phiên. Chạy trên VPS 5 đô hoặc cụm GPU.</td></tr>
<tr><td><b>Sẵn sàng cho nghiên cứu</b></td><td>Sinh trajectory hàng loạt, nén trajectory để huấn luyện thế hệ model gọi công cụ tiếp theo.</td></tr>
</table>

---

## Cài nhanh

### Linux, macOS, WSL2, Termux

```bash
curl -fsSL https://hermes-agent.nousresearch.com/install.sh | bash
```

### Windows (native, PowerShell)

> **Lưu ý:** Windows native chạy Hermes không cần WSL — CLI, gateway, TUI và các công cụ đều chạy native. Nếu thích WSL2, lệnh một dòng Linux/macOS ở trên cũng dùng được. Gặp lỗi? Hãy [mở issue](https://github.com/NousResearch/hermes-agent/issues).

Chạy lệnh này trong PowerShell:

```powershell
iex (irm https://hermes-agent.nousresearch.com/install.ps1)
```

Trình cài lo hết: uv, Python 3.11, Node.js, ripgrep, ffmpeg, **và một Git Bash portable** (MinGit, giải nén vào `%LOCALAPPDATA%\hermes\git` — không cần quyền admin, hoàn toàn tách khỏi Git hệ thống nếu có). Hermes dùng Git Bash đi kèm này để chạy lệnh shell.

Nếu máy đã có Git, trình cài phát hiện và dùng Git đó. Không thì chỉ cần tải MinGit khoảng 45MB — không đụng hay làm rối Git hệ thống.

> **Android / Termux:** Cách cài thủ công đã kiểm thử nằm trong [hướng dẫn Termux](https://hermes-agent.nousresearch.com/docs/getting-started/termux). Trên Termux, Hermes cài extra `.[termux]` đã được chọn lọc vì extra `.[all]` đầy đủ hiện kéo theo các phụ thuộc giọng nói không tương thích Android.
>
> **Windows:** Windows native được hỗ trợ đầy đủ — lệnh PowerShell một dòng ở trên cài hết. Nếu thích WSL2, lệnh Linux cũng chạy được. Bản cài Windows native nằm tại `%LOCALAPPDATA%\hermes`; WSL2 cài vào `~/.hermes` như trên Linux.

Sau khi cài:

```bash
source ~/.bashrc    # nạp lại shell (hoặc: source ~/.zshrc)
hermes              # bắt đầu chat!
```

### Xử lý sự cố

#### Windows Defender hoặc antivirus gắn cờ `uv.exe` là malware

Nếu antivirus (Bitdefender, Windows Defender, v.v.) cách ly `uv.exe` trong thư mục `bin` của Hermes (`%LOCALAPPDATA%\hermes\bin\uv.exe`), đây là **báo sai (false positive)**. File đó là `uv` của Astral — trình quản lý gói Python viết bằng Rust mà Hermes đóng gói để quản lý môi trường Python. Các engine antivirus dựa trên ML thường gắn cờ nhị phân Rust chưa ký số khi chúng tải và cài gói.

**Để xác minh bản copy của bạn là chính chủ:**

```powershell
# Cài GitHub CLI nếu chưa có
winget install --id GitHub.cli

# Đăng nhập GitHub
gh auth login

# Chạy xác minh
$uv = "$env:LOCALAPPDATA\hermes\bin\uv.exe"
$ver = (& $uv --version).Split(' ')[1]
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$zip = "$env:TEMP\uv.zip"
Invoke-WebRequest "https://github.com/astral-sh/uv/releases/download/$ver/uv-x86_64-pc-windows-msvc.zip" -OutFile $zip -UseBasicParsing
gh attestation verify $zip --repo astral-sh/uv
Expand-Archive $zip "$env:TEMP\uv_x" -Force
(Get-FileHash "$env:TEMP\uv_x\uv.exe").Hash -eq (Get-FileHash $uv).Hash
```

Nếu attestation báo "Verification succeeded" và dòng cuối in `True` thì bản copy hợp lệ.

**Để đưa Hermes vào danh sách trắng:**
- **Windows Defender:** Mở PowerShell với quyền Admin → `Add-MpPreference -ExclusionPath "$env:LOCALAPPDATA\hermes\bin"`
- **Bitdefender:** Thêm ngoại lệ trong bảng điều khiển Bitdefender (Protection > Antivirus > Settings > Manage Exceptions)
- Đưa **thư mục** vào danh sách trắng, không đưa hash file — Hermes cập nhật `uv` và hash đổi theo từng phiên bản

Thêm ngữ cảnh: các báo cáo phía Astral: [astral-sh/uv#13553](https://github.com/astral-sh/uv/issues/13553), [astral-sh/uv#15011](https://github.com/astral-sh/uv/issues/15011), [astral-sh/uv#10079](https://github.com/astral-sh/uv/issues/10079).

---

## Bắt đầu

```bash
hermes              # CLI tương tác — bắt đầu hội thoại
hermes model        # Chọn nhà cung cấp LLM và model
hermes tools        # Cấu hình công cụ nào được bật
hermes config set   # Gán từng giá trị cấu hình
hermes config get   # In từng giá trị cấu hình
hermes gateway      # Khởi động messaging gateway (Telegram, Discord, v.v.)
hermes setup        # Chạy wizard thiết lập đầy đủ (cấu hình tất cả một lần)
hermes claw migrate # Chuyển từ OpenClaw (nếu đang dùng OpenClaw)
hermes update       # Cập nhật lên bản mới nhất
hermes doctor       # Chẩn đoán sự cố
```

📖 **[Tài liệu đầy đủ →](https://hermes-agent.nousresearch.com/docs/)**

---

## Bỏ thu thập API key — Nous Portal

Hermes chạy với nhà cung cấp nào bạn muốn — điều đó không đổi. Nhưng nếu không muốn gom năm API key riêng cho model, tìm web, sinh ảnh, TTS và trình duyệt đám mây, **[Nous Portal](https://portal.nousresearch.com)** gói hết trong một gói đăng ký:

- **Hơn 300 model** — chọn bất kỳ model nào bằng `/model <name>`
- **Tool Gateway** — tìm web (Firecrawl), sinh ảnh (FAL), text-to-speech (OpenAI), trình duyệt đám mây (Browser Use), tất cả đi qua gói đăng ký. Không cần tài khoản phụ.

Một lệnh từ bản cài mới:

```bash
hermes setup --portal
```

Lệnh này đăng nhập qua OAuth, đặt Nous làm nhà cung cấp, và bật Tool Gateway. Xem những gì đã được nối bất cứ lúc nào bằng `hermes portal info`. Chi tiết đầy đủ trên [trang tài liệu Tool Gateway](https://hermes-agent.nousresearch.com/docs/user-guide/features/tool-gateway).

Vẫn có thể mang key riêng cho từng công cụ khi muốn — gateway theo từng backend, không phải tất cả hoặc không gì.

---

## CLI và nhắn tin — tham chiếu nhanh

Hermes có hai cửa vào: mở giao diện terminal bằng `hermes`, hoặc chạy gateway rồi nói chuyện từ Telegram, Discord, Slack, WhatsApp, Signal hoặc Email. Khi đã vào hội thoại, nhiều lệnh slash dùng chung trên cả hai giao diện.

| Thao tác                         | CLI                                           | Nền tảng nhắn tin                                                                |
| -------------------------------- | --------------------------------------------- | -------------------------------------------------------------------------------- |
| Bắt đầu chat                     | `hermes`                                      | Chạy `hermes gateway setup` + `hermes gateway start`, rồi gửi tin cho bot        |
| Bắt đầu hội thoại mới            | `/new` hoặc `/reset`                          | `/new` hoặc `/reset`                                                             |
| Đổi model                        | `/model [provider:model]`                     | `/model [provider:model]`                                                        |
| Đặt tính cách                    | `/personality [name]`                         | `/personality [name]`                                                            |
| Thử lại hoặc hoàn tác lượt cuối  | `/retry`, `/undo`                             | `/retry`, `/undo`                                                                |
| Nén ngữ cảnh / xem mức dùng      | `/compress`, `/usage`, `/insights [--days N]` | `/compress`, `/usage`, `/insights [days]`                                        |
| Duyệt kỹ năng                    | `/skills` hoặc `/<skill-name>`                | `/<skill-name>`                                                                  |
| Ngắt việc đang chạy              | `Ctrl+C` hoặc gửi tin mới                     | `/stop` hoặc gửi tin mới                                                         |
| Trạng thái theo nền tảng         | `/platforms`                                  | `/status`, `/sethome`                                                            |

Danh sách lệnh đầy đủ: [hướng dẫn CLI](https://hermes-agent.nousresearch.com/docs/user-guide/cli) và [hướng dẫn Messaging Gateway](https://hermes-agent.nousresearch.com/docs/user-guide/messaging).

---

## Tài liệu

Toàn bộ tài liệu nằm tại **[hermes-agent.nousresearch.com/docs](https://hermes-agent.nousresearch.com/docs/)**:

| Mục                                                                                                 | Nội dung                                                   |
| --------------------------------------------------------------------------------------------------- | ---------------------------------------------------------- |
| [Quickstart](https://hermes-agent.nousresearch.com/docs/getting-started/quickstart)                 | Cài → thiết lập → hội thoại đầu tiên trong 2 phút          |
| [CLI Usage](https://hermes-agent.nousresearch.com/docs/user-guide/cli)                              | Lệnh, phím tắt, tính cách, phiên                           |
| [Configuration](https://hermes-agent.nousresearch.com/docs/user-guide/configuration)                | File cấu hình, nhà cung cấp, model, mọi tùy chọn           |
| [Messaging Gateway](https://hermes-agent.nousresearch.com/docs/user-guide/messaging)                | Telegram, Discord, Slack, WhatsApp, Signal, Home Assistant |
| [Security](https://hermes-agent.nousresearch.com/docs/user-guide/security)                          | Duyệt lệnh, ghép DM, cô lập container                      |
| [Tools & Toolsets](https://hermes-agent.nousresearch.com/docs/user-guide/features/tools)            | Hơn 40 công cụ, hệ thống toolset, backend terminal         |
| [Skills System](https://hermes-agent.nousresearch.com/docs/user-guide/features/skills)              | Bộ nhớ thủ tục, Skills Hub, tạo kỹ năng                    |
| [Memory](https://hermes-agent.nousresearch.com/docs/user-guide/features/memory)                     | Bộ nhớ bền, hồ sơ người dùng, thực hành tốt                |
| [MCP Integration](https://hermes-agent.nousresearch.com/docs/user-guide/features/mcp)               | Kết nối MCP server bất kỳ để mở rộng khả năng              |
| [Cron Scheduling](https://hermes-agent.nousresearch.com/docs/user-guide/features/cron)              | Tác vụ theo lịch, gửi tới nền tảng                         |
| [Context Files](https://hermes-agent.nousresearch.com/docs/user-guide/features/context-files)       | Ngữ cảnh dự án định hình mọi hội thoại                     |
| [Architecture](https://hermes-agent.nousresearch.com/docs/developer-guide/architecture)             | Cấu trúc dự án, vòng agent, các lớp then chốt              |
| [Contributing](https://hermes-agent.nousresearch.com/docs/developer-guide/contributing)             | Môi trường phát triển, quy trình PR, phong cách code       |
| [CLI Reference](https://hermes-agent.nousresearch.com/docs/reference/cli-commands)                  | Toàn bộ lệnh và cờ                                         |
| [Environment Variables](https://hermes-agent.nousresearch.com/docs/reference/environment-variables) | Tham chiếu đầy đủ biến môi trường                          |

---

## Chuyển từ OpenClaw

Nếu đang dùng OpenClaw, Hermes có thể tự nhập cài đặt, bộ nhớ, kỹ năng và API key.

**Khi thiết lập lần đầu:** Wizard (`hermes setup`) tự phát hiện `~/.openclaw` và đề nghị chuyển trước khi cấu hình bắt đầu.

**Bất cứ lúc nào sau khi cài:**

```bash
hermes claw migrate              # Chuyển tương tác (preset đầy đủ)
hermes claw migrate --dry-run    # Xem trước sẽ chuyển gì
hermes claw migrate --preset user-data   # Chuyển không kèm bí mật
hermes claw migrate --overwrite  # Ghi đè khi xung đột
```

Những gì được nhập:

- **SOUL.md** — tệp nhân cách (persona)
- **Memories** — các mục MEMORY.md và USER.md
- **Skills** — kỹ năng do người dùng tạo → `~/.hermes/skills/openclaw-imports/`
- **Command allowlist** — mẫu duyệt lệnh
- **Messaging settings** — cấu hình nền tảng, người dùng được phép, thư mục làm việc
- **API keys** — bí mật trong allowlist (Telegram, OpenRouter, OpenAI, Anthropic, ElevenLabs)
- **TTS assets** — file âm thanh trong workspace
- **Workspace instructions** — AGENTS.md (kèm `--workspace-target`)

Xem `hermes claw migrate --help` cho mọi tùy chọn, hoặc dùng skill `openclaw-migration` để agent hướng dẫn chuyển từng bước, có xem trước dry-run.

---

## Đóng góp

Chúng tôi hoan nghênh đóng góp! Xem [Hướng dẫn đóng góp](https://hermes-agent.nousresearch.com/docs/developer-guide/contributing) về môi trường phát triển, phong cách code và quy trình PR.

Bắt đầu nhanh cho người đóng góp — dùng trình cài chuẩn, rồi làm việc từ bản checkout git đầy đủ mà nó tạo tại `$HERMES_HOME/hermes-agent` (thường là `~/.hermes/hermes-agent`). Bố cục này khớp với `hermes update`, venv được quản lý, phụ thuộc lazy, gateway và công cụ tài liệu.

```bash
curl -fsSL https://hermes-agent.nousresearch.com/install.sh | bash
cd "${HERMES_HOME:-$HOME/.hermes}/hermes-agent"
uv pip install -e ".[all,dev]"
scripts/run_tests.sh
```

Clone thủ công dự phòng (cho clone tạm / CI khi cố ý không dùng bố cục cài được quản lý):

Tạo venv **bên ngoài** cây nguồn đã clone — venv nằm trong thư mục agent đang thao tác có thể bị lệnh đường dẫn tương đối xóa khi agent chạy trên chính checkout của mình, phá runtime đang chạy giữa phiên.

```bash
curl -LsSf https://astral.sh/uv/install.sh | sh
uv venv ~/.hermes/venvs/hermes-dev --python 3.11
source ~/.hermes/venvs/hermes-dev/bin/activate
uv pip install -e ".[all,dev]"
scripts/run_tests.sh
```

---

## Cộng đồng

- 💬 [Discord](https://discord.gg/NousResearch)
- 📚 [Skills Hub](https://agentskills.io)
- 🐛 [Issues](https://github.com/NousResearch/hermes-agent/issues)
- 🔌 [computer-use-linux](https://github.com/avifenesh/computer-use-linux) — MCP server điều khiển desktop Linux cho Hermes và các MCP host khác, với cây truy cập AT-SPI, nhập liệu Wayland/X11, ảnh chụp màn hình, và nhắm cửa sổ compositor.
- 🔌 [HermesClaw](https://github.com/AaronWong1999/hermesclaw) — Cầu WeChat cộng đồng: chạy Hermes Agent và OpenClaw trên cùng một tài khoản WeChat.

---

## Giấy phép

MIT — xem [LICENSE](LICENSE).

Phát triển bởi [Nous Research](https://nousresearch.com).
