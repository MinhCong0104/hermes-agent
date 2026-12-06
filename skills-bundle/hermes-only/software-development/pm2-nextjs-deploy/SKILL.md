---
name: pm2-nextjs-deploy
description: Edit, rebuild, and restart a Next.js app running under PM2 on a remote server over SSH — fix build-time env (NEXT_PUBLIC_*, NEXTAUTH_URL), apply source edits safely over SSH, rebuild, and reload with PM2 so the new env actually takes effect. Covers the "redirects to localhost" env bug, server-vs-client component splits for interactive UI, and the heredoc pitfall when editing files remotely.
---

# PM2 + Next.js remote deploy/edit

Use when a Next.js app runs under PM2 on a production box (`pm2 list` shows it, e.g. `next start -p 3001`) and you must change source/config, fix an env-driven bug, or tweak UI, then get the change live. Almost always done over SSH — treat every edit as backup-first.

## Locate the app and how it's launched

**Check systemd BEFORE trusting the repo's PM2 scaffolding.** Apps get moved off PM2 onto a hardened
systemd unit while `ecosystem.config.js` and `deploy.sh` stay in the repo still calling
`pm2 startOrRestart` — following them restarts nothing, or starts a second process fighting for the
port. `vni_course` on this fleet is exactly that: repo says PM2, reality is
`/etc/systemd/system/vni_course.service`. Resolve it from the running process, not the files:

```bash
ss -tlnp | grep :3001                            # pid owning the port
systemctl status <unit>; systemctl cat <unit>    # if it's systemd, stop here
pm2 list                                         # only meaningful if that pid is PM2's
```

systemd equivalents: `systemctl restart <unit>` (no `--update-env` analogue needed — the unit re-reads
`Environment=`/`EnvironmentFile=` on every start), logs at the `StandardOutput=append:` path or
`journalctl -u <unit>`, run-as user from `User=`. Hardened units here carry `ProtectSystem=strict` +
`ReadWritePaths=/opt/<app>/.next`, so **a build run as root leaves `.next` root-owned and the service
can no longer write it** — `chown -R <User>:<Group> /opt/<app>` after every build.

```bash
pm2 list                                   # app name, id, status, restarts
ss -tlnp | grep :3001                       # which pid owns the port
pid=$(ss -tlnp | grep :3001 | grep -oP 'pid=\K[0-9]+' | head -1)
readlink -f /proc/$pid/cwd                   # app root, e.g. /opt/vni_course
cat /opt/vni_course/ecosystem.config.js      # PM2 config: script/args/cwd/env
```
The `ecosystem.config.js` tells you the start command (`next start -p 3001 -H 127.0.0.1`), cwd, and any inline `env`.

## Decommissioning: `systemctl stop` is not enough when PM2 was ever used here

`systemctl stop <unit> && systemctl disable <unit>` reported `inactive / disabled` — and the port was
STILL listening. The owner was a **PM2 God Daemon running as root** that the repo's own `deploy.sh`
(still calling `pm2 startOrRestart`) had revived days earlier. That PM2 process, not the hardened
systemd unit, was serving production the whole time. Re-check the port after stopping a unit, then
identify the survivor from `/proc` before killing anything:

```bash
ss -ltnp | grep ':3001 '                                   # still LISTENING?
pid=$(ss -ltnpH | grep ':3001 ' | grep -oP 'pid=\K[0-9]+' | head -1)
ps -o pid,ppid,user,lstart,cmd -p $pid --no-headers         # user=root + old lstart = not your unit
ls -l /proc/$pid/cwd /proc/$pid/exe                        # app root + which node binary
cat /proc/$pid/cgroup | tail -2                            # '/system.slice/<unit>.service' = systemd-owned
ss -tnp | grep "pid=$pid"                                  # outbound: only local DB = not malware
p=$(ps -o ppid= -p $pid | tr -d ' '); ps -o pid,user,lstart,cmd -p $p --no-headers   # 'PM2 ... God Daemon'
```
Tells that it's PM2 and not an intruder: parent is `PM2 vX: God Daemon (/root/.pm2)`, `cmdline` is the
cosmetic `next-server (vX.Y.Z)`, cwd is the real app root, connections go only to the local DB port.
Say that explicitly — a root-owned `next-server` on a box with compromise history reads as malware.

Shut it down through PM2 (**never `pkill -f` over SSH** — it matches your own ssh command):
```bash
export PM2_HOME=/root/.pm2
pm2 list                       # confirm which apps it owns before touching anything
pm2 delete <app>
pm2 save --force               # else the saved dump resurrects it on the next `pm2 resurrect`
pm2 kill                       # stop the daemon itself
systemctl is-enabled pm2-root  # want 'disabled'; if enabled it returns at boot
```
- `pgrep -af 'PM2|next-server'` matches **your own ssh bash wrapper** — read the pids, don't count lines.
- A *second* `next-server` is usually a different app: check `/proc/<pid>/cgroup`
  (`/system.slice/vni-web.service`) and `cwd` before assuming leftover. Leave it alone.
- Fix the cause or it comes back: replace the `pm2 startOrRestart … && pm2 save` tail of `deploy.sh`
  with `systemctl restart <unit>` + a `curl` readiness loop.
- Keep the decommission reversible — stop + disable only, leave code/DB/data dirs running, and state
  the one-line rollback (`systemctl start <unit>` + revert DNS).
- `node_modules` can be a *newer* minor than `package.json` claims (`^15.1.12` → 15.5.25 installed).
  Read `node_modules/next/package.json` for the real version before reporting patch status.

## The "domain redirects to localhost:PORT" bug (build-time env)

Classic report: "domain X redirects to `http://localhost:3001`." nginx is usually innocent (prove it: `curl -sI -H "Host: <domain>" http://127.0.0.1:PORT/` returns `200`, no `Location:`). The redirect is baked into the client bundle from a **missing or hardcoded base URL** read at BUILD time. Next.js inlines `NEXT_PUBLIC_*` at `next build`; `NEXTAUTH_URL` drives NextAuth callback/redirects. If the app was built without them, client code falls back to `localhost`.

Fix — create `.env.production` in the app root, then rebuild AND restart with env refresh:
```bash
cat <<EOF > /opt/vni_course/.env.production
NEXT_PUBLIC_SITE_URL=https://vniedu.vn
NEXT_PUBLIC_API_URL=https://vniedu.vn/api
NEXTAUTH_URL=https://vniedu.vn
EOF
cd /opt/vni_course
rm -rf .next            # nuke stale build so new env is inlined
npm run build
pm2 restart <app> --update-env   # --update-env is MANDATORY (see below)
```

- **`pm2 restart <app>` alone keeps the OLD env** cached from the last start. PM2 literally prints `Use --update-env to update environment variables`. Always pass `--update-env` after changing any `.env`/ecosystem env, or the process runs with stale values and you'll think the fix didn't work.
- `NEXT_PUBLIC_*` are compile-time — they only change after `next build`, not just a restart. `rm -rf .next` before build guarantees no cached chunk keeps the old value.
- If it STILL redirects in the browser after this, suspect client-side HSTS/301 cache: retest in an incognito tab. Server is fixed; the browser remembers the old redirect.

## Editing source over SSH — the heredoc `<` trap

When patching a `.tsx`/`.jsx`/`.ts` file remotely with a Python heredoc, **JSX `<` and shell redirection collide**: `bash` inside `ssh '...python3 - <<PYEOF...'` interprets a bare `<section` in the script body as an input redirect and errors `section: No such file or directory`, or mangles the script. Two safe routes:

1. **Write the Python patch script locally, `scp` it up, run it** (most reliable):
   ```bash
   # write /tmp/patch.py locally with the string replace logic, then:
   sshpass -e scp $SSHOPT -P 22 /tmp/patch.py root@$HOST:/tmp/patch.py
   sshpass -e ssh $SSHOPT -p 22 root@$HOST 'python3 /tmp/patch.py'
   ```
2. If you must inline, keep any literal `<`/`>` OUT of the heredoc body — match on class-name substrings or use non-JSX anchors. Avoid embedding raw JSX tags in the heredoc.

Always back up first inside the patch script: `open(p+'.bak-<tag>','w').write(s)` before writing changes. Verify with `grep -n` after.

## Server vs client components (interactive UI)

Next.js App Router pages default to **Server Components** (no `"use client"`, no `useState/useRef/useEffect`, no event handlers). If the user asks for interactivity — scroll-position dots, carousels, onClick — you cannot add hooks to the page file without converting the whole page to client (bad). Instead:

- Extract the interactive piece into its OWN file with `"use client"` at the top (e.g. `components/QuickAccess.tsx`), take data as props, and render it from the server page: `<QuickAccess items={QUICK} />`.
- The server page stays a server component; only the small island is client. This is the clean, minimal change.
- Check the import alias before using `@/`: `grep -A3 '"paths"' tsconfig.json`. `"@/*": ["./*"]` means `@/components/X` resolves from the app root; some setups map `@/*` to `./src/*`. Put the file where the alias points.

## Responsive CSS pitfalls seen here (Tailwind)

- Horizontal snap-scroll "N per page": `auto-cols-[50%]` LEAKS because the gap eats into width (2 cols + gap > 100% → misaligned snap). Subtract half the gap: `auto-cols-[calc(50%-0.375rem)]` for `gap-3` (0.75rem) so `2*(50%-0.375rem) + 0.75rem = 100%` and pages snap flush. General rule: per-item basis = `calc((100% - (n-1)*gap)/n)`.
- Mobile grid `grid-flow-col grid-rows-2 auto-cols-[...] overflow-x-auto snap-x snap-mandatory` = 2 rows scrolling horizontally in pages; `lg:grid-flow-row lg:grid-rows-1 lg:grid-cols-8 lg:overflow-visible` restores a flat desktop row. Toggle mobile↔desktop layout purely with `lg:` variants.
- CSS-only snap scroll can't report the current page. For a dots/pagination indicator you need a client component that reads `scrollLeft / clientWidth` on a passive `scroll` listener and `scrollTo({left: page*clientWidth, behavior:'smooth'})` on dot click. Hide dots on desktop with `lg:hidden` when the full set is visible.

## Verify

```bash
pm2 restart <app> --update-env
sleep 2
curl -sI http://127.0.0.1:PORT/ | head -5        # 200 OK, no stray Location:
pm2 list | grep <app>                              # status online, restart count sane
```
Tell the user to retest the browser in an incognito tab to dodge cache. Note: a rebuild causes brief downtime; run it when safe.
