#!/usr/bin/env bash
# Odoo (from a repo already rsynced to ./src) + its own PostgreSQL on a host that runs other docker stacks.
# Reverse proxy = an existing nginx container on external network "proxy" -> proxy_pass http://<APP>-odoo:8069.
# Usage: APP=vni-erp DB=vni3 ODOO_VER=18 bash setup.sh   (run from ~/<APP>; idempotent; starts only the DB)
set -euo pipefail
: "${APP:?}" "${DB:?}" "${ODOO_VER:=18}"
[ -f .env ] || { umask 077; printf 'PG_PASSWORD=%s\nADMIN_PASSWD=%s\n' "$(openssl rand -hex 16)" "$(openssl rand -hex 16)" > .env; }
. ./.env
mkdir -p conf logs
sed -E \
  -e "s#^addons_path.*#addons_path = /usr/lib/python3/dist-packages/odoo/addons,/mnt/src,/mnt/src/ET-${ODOO_VER}#" \
  -e "s#^admin_passwd.*#admin_passwd = ${ADMIN_PASSWD}#" \
  -e "s#^;?db_host.*#db_host = db#" -e "s#^;?db_port.*#db_port = 5432#" \
  -e "s#^;?db_user.*#db_user = odoo#" -e "s#^;?db_password.*#db_password = ${PG_PASSWORD}#" \
  -e "s#^db_maxconn.*#db_maxconn = 32#" -e "s#^dbfilter.*#dbfilter = ^${DB}\$#" \
  -e "s#^list_db.*#list_db = False#" -e "s#^workers.*#workers = 4#" \
  src/config/dev/odoo.conf > conf/odoo.conf
cat > Dockerfile <<EOF
FROM odoo:${ODOO_VER}
USER root
COPY src/config/dev/requirements.txt /tmp/req.txt
RUN pip3 install --no-cache-dir --break-system-packages -r /tmp/req.txt
USER odoo
EOF
cat > compose.yaml <<EOF
name: ${APP}
services:
  db:
    image: postgres:16
    container_name: ${APP}-db
    restart: unless-stopped
    environment: {POSTGRES_USER: odoo, POSTGRES_PASSWORD: \${PG_PASSWORD}, POSTGRES_DB: postgres}
    command: postgres -c max_connections=100 -c shared_buffers=512MB
    volumes: [pgdata:/var/lib/postgresql/data]
    networks: [internal]
    healthcheck: {test: ["CMD", "pg_isready", "-U", "odoo"], interval: 10s, retries: 10}
  odoo:
    build: .
    image: ${APP}-odoo:${ODOO_VER}
    container_name: ${APP}-odoo
    restart: unless-stopped
    depends_on: {db: {condition: service_healthy}}
    command: ["odoo", "-c", "/etc/odoo/odoo.conf"]
    volumes:
      - ./src:/mnt/src:ro
      - ./conf/odoo.conf:/etc/odoo/odoo.conf:ro
      - filestore:/var/lib/odoo
      - ./logs:/var/log/odoo
    networks: [internal, proxy]
volumes: {pgdata: {}, filestore: {}}
networks: {internal: {}, proxy: {external: true}}
EOF
# container user odoo = uid 100: a 600 conf owned by the login user is unreadable -> fix without sudo
docker run --rm -v "$PWD/conf:/c" -v "$PWD/logs:/l" alpine sh -c 'chown 100:101 /c/odoo.conf /l && chmod 640 /c/odoo.conf'
docker compose build -q odoo
docker compose up -d db
docker compose run --rm --no-deps odoo sh -c 'head -1 /etc/odoo/odoo.conf >/dev/null && echo CONF_OK; touch /var/log/odoo/.w && echo LOG_OK'
echo SETUP_OK   # next: restore dump into db, copy filestore to volume filestore:/var/lib/odoo/filestore/$DB, up odoo, add nginx conf
