#!/bin/bash
# Reassign ownership of every object in the `public` schema of each migrated DB
# to its Odoo app role. Run AFTER every `pg_restore -O --no-owner`, including
# the final cutover restore, before starting the new container.
#
# Why: `-O --no-owner` keeps the dump's original owner (often `postgres` or a
# superuser). The app connects as a NOSUPERUSER role with no grant — and Odoo
# silently starts up while the real errors land in `odoo.conf` logfile, not
# `docker logs`. See SKILL.md pitfall "`-O --no-owner` leaves every object
# owned by `postgres`".
#
# Usage on the target server:
#   bash fix-db-owner.sh
#
# Add/remove rows in the DB→role map below. If your DB name and role name
# differ, set them per case.
set -e
for db in enmed greenlifepharma rovajsc; do
  case $db in
    enmed)            owner=enmed ;;
    greenlifepharma)  owner=greenlifepharma ;;
    rovajsc)          owner=taisan15 ;;
    *)                echo "edit me: unknown db $db"; exit 1 ;;
  esac
  echo "== $db -> $owner"
  sudo -u postgres psql -p 5433 -d "$db" -tA \
    -c "SELECT tablename FROM pg_tables WHERE schemaname='public'" \
  | while read -r t; do
      [ -z "$t" ] && continue
      sudo -u postgres psql -p 5433 -d "$db" -q \
        -c "ALTER TABLE public.\"$t\" OWNER TO $owner" >/dev/null 2>&1
    done
  sudo -u postgres psql -p 5433 -d "$db" -tA \
    -c "SELECT sequence_name FROM information_schema.sequences WHERE sequence_schema='public'" \
  | while read -r s; do
      [ -z "$s" ] && continue
      sudo -u postgres psql -p 5433 -d "$db" -q \
        -c "ALTER SEQUENCE public.\"$s\" OWNER TO $owner" >/dev/null 2>&1
    done
  sudo -u postgres psql -p 5433 -d "$db" -tA \
    -c "SELECT table_name FROM information_schema.views WHERE table_schema='public'" \
  | while read -r v; do
      [ -z "$v" ] && continue
      sudo -u postgres psql -p 5433 -d "$db" -q \
        -c "ALTER VIEW public.\"$v\" OWNER TO $owner" >/dev/null 2>&1
    done
  sudo -u postgres psql -p 5433 -d "$db" -q \
    -c "ALTER SCHEMA public OWNER TO $owner" >/dev/null
  echo "done $db"
done
# Sanity check (raise the alarm if any table is still owned by postgres):
for db in enmed greenlifepharma rovajsc; do
  bad=$(sudo -u postgres psql -p 5433 -d "$db" -tA \
    -c "SELECT count(*) FROM pg_tables WHERE schemaname='public' AND tableowner='postgres'")
  echo "$db: tables still owned by postgres = $bad"
done