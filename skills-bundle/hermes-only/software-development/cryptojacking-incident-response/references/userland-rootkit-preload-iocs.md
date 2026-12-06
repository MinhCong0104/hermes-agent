# Userland rootkit via `/etc/ld.so.preload` (host .122, infection #5, 2026-08-26)

## What was found

`/etc/ld.so.preload` contained one line: `/usr/lib/libproc.so`.

The `.so`:
- 19 984 bytes, stripped ELF, `dpkg -S` = no owning package → planted
- mtime **Aug 10** — predates infections #3/#4; it had been hiding things through two prior cleanups
- Hooks: `readdir`, `readdir64`, `lstat`, `fopen`, `fopen64`, `openat`, `access`, `readlink`,
  plus `unlink/unlinkat/rename` and a reference to `/etc/ld.so.preload` itself
  (re-writes the preload line if emptied)
- Contains a **tool blacklist** — process/file names matching these are hidden from hooked syscalls:
  `find locate file htop atop pgrep pidof pstree netstat lsof fuser head tail less more strings
  hexdump strace ltrace objdump readelf md5sum sha1sum sha256sum sha512sum rkhunter chkrootkit
  clamav clamscan lynis tripwire aide ossec maldet shred wipe install`

Effect: the miner is invisible to `ps`, `find`, `ls`, `lsof`, `netstat`. The on-host watchdog still
sees its CPU/RAM because it reads /proc directly, which is why alerts kept firing while sweeps came
back clean.

## Detection order that works

1. `cat /etc/ld.so.preload` — any non-empty line on a server = suspect. Empty/absent = fine.
2. For each path: `ls -l`, `dpkg -S <path>` (no owner = planted), `stat -c %y` (mtime near an
   incident minute or older than believed = bad).
3. `strings <so> | grep -iE 'rkhunter|chkrootkit|clamav|lynis|aide|ossec|maldet|readdir|xstat'`
   — scanner names + hook symbol list confirm it.
4. **After removing, RE-RUN the deleted-exe and /tmp sweeps.** Hidden miners/files appear only
   once the preload is gone.

## Removal

```bash
cp /etc/ld.so.preload /root/malware_ld.so.preload_YYYYMMDD.bak   # keep the IOC
echo "" > /etc/ld.so.preload                                     # neutralize (don't delete the file)
chattr -i <so> 2>/dev/null; rm -f <so>                           # if immutable
```
Then verify: sweep #1 (deleted-exe loop) + fresh `find /tmp /var/tmp /dev/shm -newermt ...`.
Watch 90s+ for the preload line to come back (the .so re-writes it while any dropper lives).

## Forensic consequence

With a preload rootkit active since Aug 10, treat ALL earlier "clean" results on this host as
unproven: files may have been hidden from `ls`-based sweeps, and `md5sum` of anything was computed
through the hooked `fopen`. Only post-removal results are trustworthy evidence.

## Companion finding: authorized_keys rewritten with the operator's OWN keys

At the intrusion minute (09:57:56) BOTH `/root/.ssh/authorized_keys` and
`/home/postgresql/.ssh/authorized_keys` were rewritten — yet their contents remained exactly the
operator's own keys (root: `doan@doanvh0812` + a second key commented `doanvh0812`; postgresql:
self-paired with its own private key stored on the box). Only **mtimes** expose the write.

Investigation sequence that avoided both a false accusation and a real miss:
1. Compare key MATERIAL, not comments: local `~/.ssh/gitlab_vdx` shared the comment `doanvh0812`
   but had different base64 (`8tp0vPD4…` vs server's `HgR12yKx…`). "It's on my machine" was wrong.
   `ssh-keygen -y -f <private> | awk '{print $2}'` vs the blob in authorized_keys settles it.
2. Prove live: `ssh -i <candidate> -o IdentitiesOnly=yes root@host 'echo OK'` → Permission denied =
   that local key is not the server entry.
3. Ask the user before deleting. The user identified user `postgresql` as their own earlier
   creation (uid=1000, sudo NOPASSWD, own authorized_keys) — accept and re-verify contents instead
   (`ssh-keygen -y -f /home/postgresql/.ssh/id_ed25519` == authorized_keys line = SELF-PAIRED).
4. Reduce root authorized_keys to only the verified operator key; keep the old file as backup
   (`/root/authorized_keys.bak-YYYYMMDD`); reconnect in a NEW ssh call to prove access survived.
5. Record what stays unexplained: identical mtimes with identical content still proves attacker
   WRITE access during the break-in — something rewrote files it did not need to change.
6. Flag (don't unilaterally lock) the residual exposure: an admin-created helper user with
   `sudo NOPASSWD:ALL` plus its PRIVATE key resident on the same host is a second root door for any
   session compromise. Proposed remediation needs user sign-off: move the private key off-host,
   scope or drop NOPASSWD.
