---
name: linux-workstation-maintenance
description: Maintain the user's local Linux dev box (Fedora, btrfs, Docker, uv/npm/pnpm caches, GNOME Remote Desktop). Use for "còn dư bao nhiêu GB", "xoá gì để tăng disk", "thêm swap", "máy chậm/hết RAM", "RDP báo session already running", "tài khoản RDP", "export file .rdp".
---

# Linux workstation maintenance (disk + swap)

The user's box is Fedora with a btrfs `/` (and `/home` on the same volume), zram swap plus `/swapfile`, Docker at `/var/lib/docker`, Chrome and JetBrains apps as flatpaks, and heavy uv/npm/pnpm usage. The agent has **no sudo** (it asks for a password), so anything that needs root is handed to the user as commands for them to run.

## Workflow
1. **Snapshot**: run `free -h; swapon --show; zramctl; df -h -x tmpfs -x devtmpfs -x overlay; findmnt -no FSTYPE /`.
2. **Size the big consumers**. A plain `du -xh --max-depth=1 ~` over the whole home times out (300s+), so avoid it. Use one of these instead:
   - targeted: `for d in .cache/* .npm .local/share/* .var/app/*; do timeout 40 du -xsh "$d"; done | sort -rh`
   - full home: the per-dir loop with `timeout 60 du -xs` and `background=true` + `notify_on_complete`
   - Docker: `docker system df` and `docker system df -v` (no sudo needed); `podman system df`
   - project build dirs: `find PyCharmMiscProject -maxdepth 4 -type d \( -name node_modules -o -name .venv -o -name .next \) -prune`
3. **Report** with a table of consumers, then split cleanup into a safe group (pure caches) and a group that needs the user's decision. Do not delete anything until the user approves.
4. **Clean the safe group**, running `df -h /` after each step to measure what each step actually freed.
5. **Swap**: on btrfs, create the file with `sudo btrfs filesystem mkswapfile --size NG /swapfileN`, then `swapon` it and add the fstab line. Give these as user-run commands. Keep at least ~6–7G free on btrfs, because a full btrfs volume hits ENOSPC on metadata writes. When zram is already full, making zram bigger does not help, since it eats real RAM.

## Safe group (caches only)
- `uv cache clean`. If the uv lock is held by a long-running `uvx` process (for example the odoo-mcp MCP), it waits 300s and then errors. Use `--force` only with the user's OK, and warn that the running uvx tool has lost its install dir and may need a restart.
- `npm cache clean --force`
- `docker builder prune -af`
- `pnpm store prune`
- `rm -rf ~/.cache/{debuginfod_client,pip}`
- `gio trash --empty`
- `podman system prune -af --volumes`, only when podman is unused

## Needs a user decision
- `docker image prune -a` removes images with no container. Re-pull or rebuild cost.
- `docker volume prune` can lose DB data. Show the list first.
- `~/.cache/JetBrains` and `~/.local/share/JetBrains`: only with the IDE closed.
- `~/.cache/ms-playwright`
- Project `node_modules`/`.next`/`.venv` for repos the user rarely uses
- Telegram flatpak media: clean it inside the app (Settings > Storage)

## Pitfalls
- **Reported is not reclaimed.** uv and pnpm hardlink their caches into `.venv`/`node_modules`. Docker build cache shares layers with images that are still kept. In one session, uv "Removed 18.2GiB" but only ~3G was freed, and docker said 39G but freed ~5G. Always measure with `df` before and after, and explain the gap. To really free uv/pnpm space you must also delete the venvs or node_modules that hold the links.
- `npm cache clean` frees less than `du ~/.npm` suggests.
- Without sudo you cannot measure `/var/lib/docker` directly. Infer its size from `docker system df` plus the gap between `df` and the home-dir totals.

## GNOME Remote Desktop (RDP) on the box
Symptom: "vào RDP báo session already running, phải đóng session mới vào được". Cause: the client hit
the **Remote Login** service (system `gnome-remote-desktop.service`, port 3389), which always starts a
NEW session; the user already has a local (locked) Wayland session, so GNOME demands closing it.
The fix is to use **Desktop Sharing** (user unit `systemctl --user ... gnome-remote-desktop`), which
attaches to the running session. When 3389 is taken by Remote Login, Desktop Sharing auto-negotiates
to **3390** (`grdctl status` still prints `Port: 3389` — trust `ss -ltnp | grep 339`).
- Diagnose: `ss -ltnp | grep -E ':33[89][0-9]'`, `loginctl list-sessions`, `timeout 10 grdctl status`
  (wrap in `timeout`; `grdctl --system status` hangs on polkit without sudo).
- Credentials: `timeout 10 grdctl status --show-credentials` (RDP block). Send the password in a
  `||spoiler||` and suggest deleting the message.
- "Tài khoản đúng mà vẫn sai": prove it with a real login, not by re-reading config:
  `xfreerdp /v:127.0.0.1:3390 /u:viewer /p:"$P" /cert:ignore /auth-only` — success = no
  `ERRCONNECT_LOGON_FAILURE` and no new `transport_accept_nla ... authentication failure` line in
  `journalctl --user -u gnome-remote-desktop`; run once with a wrong password as control. Then the
  client is at fault: Windows prefixes `PCNAME\viewer` (use `.\viewer`) or autofills the 3389 creds.
- "Export file .rdp": write UTF-16-LE with BOM + CRLF, `full address:s:<ip>:3390`,
  `username:s:viewer`, `prompt for credentials:i:0`, `authentication level:i:0`; one file per path
  (LAN ip, Tailscale ip). Password cannot be embedded portably — tell the user to tick Remember me.
  Validate with `xfreerdp <file>.rdp /p:"$P" /cert:ignore /auth-only`.
- "Tài khoản đúng nhưng vẫn sai" follow-up that worked: run the `/auth-only` pair (right password vs
  one extra char) and quote both outcomes in a 2-row table, then hand over the `.rdp` files. Do not
  re-send the password: it is already in the chat, point at the earlier message.
- "Gửi qua chat đây": the user could not open the attachment. Paste the file body in a code block
  (UTF-8 is fine; Notepad → Save as type *All files* → name ends `.rdp`), say the second file differs
  only in `full address`, and still attach both files.
- An image the user sends that you cannot read: don't stall. `journalctl --user -u gnome-remote-desktop
  --since -30min` shows `transport_accept_nla … client authentication failure` at the user's
  timestamps → the client reached 3390 and only the credentials differ.

## Reply style for this user
Vietnamese, short. Use tables for sizes. End with a short numbered list of choices so the user can pick by number. State the real freed amount from `df`, not the tool's claim.
