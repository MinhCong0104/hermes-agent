# Recreating a container safely (`docker rm` destroys the writable layer)

Use when about to `docker rm` + `docker run` an existing container — to add `--cpus` / `--memory`,
change `--restart`, set an env var, or "clean up" a container built ad hoc. **A restart is safe; a
recreate is not.** The two feel equally routine and are not.

## The trap, as it actually happened

A Metabase container (`metabase_new`) on the fata2 host was pegging 525 % CPU. `docker restart`
fixed it in one minute. To stop it recurring, the container was recreated with `--cpus=3
--memory=3500m -e JAVA_OPTS=-Xmx2500m --restart=unless-stopped`, using the **same image and the same
volume**. It refused to boot:

```
ERROR core.core :: Metabase Initialization FAILED
clojure.lang.ExceptionInfo: ERROR: Downgrade detected.
  You must run `java -jar metabase.jar migrate down` from version 63.
```

Cause: the running container had a **v0.63.1** `metabase.jar` that someone had copied into
`/app/metabase.jar` at runtime. It lived only in the container's writable layer. The image
(`metabase-backup:v1`) still shipped **v0.56.3**. `docker rm` deleted the layer, the new container
started from the image's older jar, and the app DB — already migrated to schema v63 — refused it.
Twelve minutes of downtime on a container that had been healthy 60 seconds earlier.

Note it survived a `restart` perfectly: restart reuses the writable layer, recreate discards it.

## Pre-flight — run before any `docker rm`

```bash
# 1. Has anything been written into the container since it was created?
docker diff <container> | grep -vE '^C /(tmp|var/log|proc|run|dev)' | head -40
#    C/A lines on /app, /usr/local, /opt, /etc = runtime-modified files that WILL be lost

# 2. Full current config, saved to disk — your only rollback reference
docker inspect <container> > /root/<container>_inspect_$(date +%Y%m%d_%H%M%S).json

# 3. Is the data on a volume (safe) or in the container (lost)?
docker inspect <container> --format '{{range .Mounts}}{{.Type}} {{.Source}} -> {{.Destination}}
{{end}}'

# 4. Command/entrypoint, ports, network, restart policy, env
docker inspect <container> --format 'img={{.Config.Image}} cmd={{json .Config.Cmd}}
entrypoint={{json .Config.Entrypoint}} ports={{json .HostConfig.PortBindings}}
net={{json .HostConfig.NetworkMode}} restart={{.HostConfig.RestartPolicy.Name}}'
docker inspect <container> --format '{{json .Config.Labels}}'   # compose project + config_files path
```

`docker diff` is the check that would have caught this in one call. Anything under an application
path is a runtime modification; either bake it into a new image first (`docker commit <container>
<repo>:<newtag>`) or re-apply it as a bind-mount in the new `docker run`.

**The compose file named in the labels is often gone.** Here `com.docker.compose.config_files`
pointed at `/root/docker/5t_crm/docker-compose.merk-obd.prod.yaml` — the whole directory no longer
existed, so recreation had to be hand-built from `docker inspect`. Check the path exists before
planning `docker compose up`.

## Recovering when the recreate has already broken it

1. **Stop the crash loop first.** With `--restart=unless-stopped` a failing container restarts
   forever, spamming logs and hiding the first error:
   `docker update --restart=no <c> && docker stop <c>`
2. **Read the real error**, not the tail: `docker logs <c> 2>&1 | grep -iEn 'error|fatal|exception|caused by' | tail -25`
3. **Establish which version the *data* expects.** For Metabase the app DB is an H2 file — grep it
   directly, no tooling needed:
   ```bash
   grep -aoE 'v0\.6[0-9]\.[0-9]+' /var/lib/docker/volumes/<vol>/_data/metabase.db.mv.db \
     | sort | uniq -c | sort -rn | head
   #  13567 v0.63.1     <- the schema was written by this build
   ```
4. **Confirm the image's own version** so you can prove the mismatch rather than guess:
   ```bash
   docker run --rm --entrypoint sh <image> -c 'unzip -p /app/metabase.jar version.properties'
   # tag=v0.56.3
   ```
   Compare `md5sum` of the jar in the image against a copy pulled from the old container
   (`docker cp <old-c>:/app/metabase.jar /tmp/probe.jar`) — identical hashes mean the old container
   you were about to reuse as a donor is *also* the wrong version.
5. **Fetch the exact version and mount it over the image's copy.** Probe availability first; not
   every patch release is published:
   ```bash
   for v in v0.63.0 v0.63.1 v0.63.2 v0.63.3; do
     echo "$v -> $(curl -s -o /dev/null -w '%{http_code}' -m 12 -r 0-10 https://downloads.metabase.com/$v/metabase.jar)"
   done   # 206 = present, 404 = does not exist
   curl -sL -o /root/metabase-v0.63.1.jar https://downloads.metabase.com/v0.63.1/metabase.jar
   chmod 644 /root/metabase-v0.63.1.jar
   docker run -d --name metabase_new --restart=unless-stopped --cpus=3 --memory=3500m \
     -e JAVA_OPTS="-Xmx2500m" -p 3000:3000 \
     -v metabase_metabase-data:/metabase.db \
     -v /root/metabase-v0.63.1.jar:/app/metabase.jar:ro \
     <image>
   ```
   `docker.io/metabase/metabase:v0.63.x` may not exist on Docker Hub even when the jar does — the
   jar download is the reliable source.
6. **Say plainly that the recreate caused the outage.** The operator was told: cause, exact
   downtime window (10:59–11:11), that the volume data was untouched, and the residual risk. Do not
   fold a self-inflicted outage into a success summary.

A jar (or any file) restored by bind-mount is a **fragile dependency** — deleting the host file
kills the container at next start. Flag it and offer `docker commit` into a properly tagged image as
the durable fix.

## Triaging the CPU alert that started it — JVM edition

A watchdog line like `148% cpu … java -jar /app/metabase.jar` needs one more step before it means
anything, because `ps` `%CPU` is an average over the process's whole lifetime (29 days here) and
badly understates a current spike.

```bash
top -bn2 -d2 -p <pid> | grep -E "^ *<pid>"      # 2 samples: 518.8 / 570.5  <- the real number
docker stats --no-stream --format "{{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}"
top -H -bn1 -p <pid> | head -22                 # per-THREAD: names the culprit
```

Reading the per-thread output — this is the discriminator between a busy JVM and a broken one:

| Thread | %CPU | TIME+ | Verdict |
|---|---:|---:|---|
| `qtp7967…` ×2 | 100, 100 | **15 357 / 15 301 min** | request threads pinned; ≈256 h of CPU on a container up 4 weeks = **hung, not busy** |
| `G1 Conc` ×2 | 100, 94 | 6 421 min | GC thrash — heap starved |
| `MVStore` | 25 | 3 292 min | H2 file-backed app DB doing the work a real DB should |

Compare `TIME+` against the container's uptime (`docker ps` `Status`). A thread whose cumulative CPU
approaches a large fraction of wall-clock has been spinning, not serving. Restart releases it.

Supporting evidence worth collecting in the same pass:
- `docker logs --tail 60 --timestamps <c>` — here, public dashboards re-fetched every ~9 s, 20 cards
  × 8 DB calls each. A TV/kiosk tab with a 10 s auto-refresh is a standing load generator.
- `free -m` / swap in use — 3 GB swapped with no `-Xmx` set means the JVM took its default
  (~¼ of RAM) and G1 never stops. `-XX:+CrashOnOutOfMemoryError` in the launch args turns the next
  OOM into a dead container.
- Metabase's own log says `WARNING: Using Metabase with an H2 application database is not
  recommended for production deployments.` — a 480 MB H2 file is the `MVStore` CPU above. Migrating
  to Postgres is the durable fix; propose it, don't do it mid-incident.

**Restart first, recreate later — and only with the pre-flight above.** Restart bought the whole
recovery here (525 % → 2.7 %, load 6.66 → 1.68) at zero risk. The recreate that followed, done for
prevention rather than for the incident, is what caused the outage.

## Hardening after recovery — remove the fragility, don't just survive it

Once the incident is closed, the container is still held together by a bind-mounted jar and an H2
file. Both were fixed in one pass. **Sequence the image build first (no downtime), do the DB
migration second, then recreate ONCE carrying both changes** — otherwise you pay two outages.

### 1. Bake the runtime-modified file into a real image

Ends the "delete this host file and the container dies" dependency. A `Dockerfile` beats
`docker commit` — it is reproducible and the provenance is readable:

```dockerfile
FROM metabase-backup:v1
COPY metabase-v0.63.1.jar /app/metabase.jar
RUN chmod 644 /app/metabase.jar
```
```bash
docker build -f metabase.Dockerfile -t metabase:v0.63.1 .
docker run --rm --entrypoint sh metabase:v0.63.1 -c 'unzip -p /app/metabase.jar version.properties'
# tag=v0.63.1   <- verify INSIDE the image before recreating anything
```

**A `docker build` keeps running on the server after your SSH client times out.** Re-issuing the
same build then fails with `ERROR: failed to solve: image "...:tag": already exists` — that is
success, not failure. Check `docker images` before assuming the build died and retrying.

### 2. Migrate the H2 app DB to Postgres (`load-from-h2`)

The durable fix for the `MVStore` CPU thread and the `H2 ... not recommended for production` warning.
Read-only against H2, writes into an **empty** Postgres DB, so H2 stays intact as the rollback.

```bash
# a) dedicated role + DB — do NOT reuse the role the BI tool uses for its DATA SOURCES
su - postgres -c "psql -c \"CREATE ROLE metabase_app LOGIN PASSWORD '$PW'\" \
                       -c 'CREATE DATABASE metabase_app OWNER metabase_app'"
# b) pg_hba needs its own line for the new role (docker bridge range), then reload — no restart
#    host  all  metabase_app  172.0.0.0/10  scram-sha-256
su - postgres -c "psql -tAc 'select pg_reload_conf()'"

# c) stop the app so H2 isn't written mid-read, and snapshot the H2 file
docker update --restart=no <c> && docker stop <c>
cp -a /var/lib/docker/volumes/<vol>/_data/metabase.db.mv.db /root/metabase_h2_before_migrate_$(date +%F).mv.db

# d) one-shot migration container — same image, MB_DB_* env, entrypoint overridden
docker run --rm -v <vol>:/metabase.db \
  -e MB_DB_TYPE=postgres -e MB_DB_DBNAME=metabase_app -e MB_DB_PORT=5432 \
  -e MB_DB_USER=metabase_app -e MB_DB_PASS="$PW" -e MB_DB_HOST=172.17.0.1 \
  --entrypoint sh metabase:v0.63.1 \
  -c "java --add-opens java.base/java.nio=ALL-UNNAMED -jar /app/metabase.jar load-from-h2 /metabase.db/metabase.db"
# ends with: Setting Postgres sequence ids to proper values... [OK]
```

Pass the H2 path **without** the `.mv.db` suffix. `MB_DB_HOST=172.17.0.1` (docker bridge gateway),
never `localhost` — same rule as the Odoo `db_host` pitfall in the main skill.

**Verify by counting rows, not by reading the log's `[OK]`:**
```sql
select 'dashboard',count(*) from report_dashboard union all
select 'card',count(*) from report_card union all select 'user',count(*) from core_user union all
select 'database',count(*) from metabase_database union all
select 'dashcard',count(*) from report_dashboardcard;
```
Then recreate the container with the new image + `MB_DB_*` env and **no volume mount for the app
DB**, and assert the H2 warning is gone: `docker logs <c> 2>&1 | grep -ci 'H2 application database'`
must be `0`. Also check the app DB actually holds connections
(`select count(*) from pg_stat_activity where datname='metabase_app'`) — a silent fallback to H2
otherwise looks identical from the outside.

Leave the rollback path in place and tell the user where it is: the H2 copy, the old volume
(unremoved), the `pg_hba.conf` backup, and the credential file (`chmod 600`).

### Result shape worth reporting

| | before | after |
|---|---|---|
| jar | bind-mount from `/root/…` | baked into `metabase:v0.63.1` |
| app DB | H2 file, 483 MB | Postgres `metabase_app`, 52 MB |
| host mounts | 2 | **0** — recreatable from `docker run` alone |
| CPU | 525 % | 9 % |

The point of the table is the mounts row: the container is finally reproducible, which is the thing
that failed at the top of this document.
