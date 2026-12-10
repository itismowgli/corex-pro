#!/bin/bash
# It's a Plan: project planning and issue tracking, an open source alternative
# to Linear. Upstream: https://github.com/croffasia/itsaplan (docs/self-hosting.md)
#
# One hostname. The api is served under /api on the web's own host, which
# upstream supports: the proxy strips the prefix, and the session cookie then
# stays on that one host with the __Host- prefix rather than being set on the
# parent domain, where every other CoreX subdomain would receive it.
SERVICE_NAME="itsaplan"
SERVICE_LABEL="It's a Plan — Projects & Issue Tracking (replaces Linear)"
SERVICE_CATEGORY="productivity"
SERVICE_REQUIRED=false
SERVICE_UPDATE_POLICY="backup-first"
SERVICE_NEEDS_DOMAIN=true
SERVICE_NEEDS_EMAIL=false
SERVICE_RAM_MB=1536
SERVICE_DISK_GB=5
SERVICE_FIREWALL_SPECS=()
SERVICE_DESCRIPTION="Plan projects and track issues on boards, cycles and roadmaps. AI agents can take issues too. The first account you register becomes the admin."
SERVICE_MONITORS="It's a Plan	https://plan.${DOMAIN:-}/login	[\"200-299\"]"

# Upstream defaults to :latest and ships migrations in most releases, so the
# version is pinned and bumped deliberately (gotchas #19 and #26). The image
# lines in the compose below carry the same tag; change them together.

itsaplan_dirs() {
    mkdir -p "${DOCKER_ROOT}/itsaplan" \
             "${DATA_ROOT}/itsaplan-db" \
             "${DATA_ROOT}/itsaplan-files" \
             "${DATA_ROOT}/itsaplan-predumps"
}
itsaplan_firewall() { :; }

_itsaplan_secrets() {
    local file="${DOCKER_ROOT}/itsaplan/.secrets.env"
    if [[ ! -s "$file" ]]; then
        # A new key against an existing database would make every stored
        # credential undecryptable and every session invalid.
        if [[ -n "$(ls -A "${DATA_ROOT}/itsaplan-db" 2>/dev/null)" ]]; then
            log_warning "Restore It's a Plan's .secrets.env from backup before starting its existing database."
            return 1
        fi
        # Hex for the two that end up inside a URL or a curl argument.
        (umask 077
         printf 'ITSAPLAN_DB_PASS=%s\nITSAPLAN_AUTH_SECRET=%s\nITSAPLAN_ENCRYPTION_KEY=%s\nITSAPLAN_S3_KEY=%s\nITSAPLAN_S3_SECRET=%s\n' \
            "$(openssl rand -hex 24)" "$(openssl rand -base64 32)" "$(openssl rand -base64 32)" \
            "itsaplan" "$(openssl rand -hex 24)" > "$file") || return 1
    fi
    local key
    for key in ITSAPLAN_DB_PASS ITSAPLAN_AUTH_SECRET ITSAPLAN_ENCRYPTION_KEY ITSAPLAN_S3_KEY ITSAPLAN_S3_SECRET; do
        grep -qE "^${key}=.+" "$file" || { log_warning "It's a Plan secret missing: $key"; return 1; }
    done
    chmod 600 "$file"
    set -a; . "$file"; set +a
}

_itsaplan_write_compose() {
    local dir="${DOCKER_ROOT}/itsaplan"
    local host="plan.${DOMAIN}"
    local db_url="postgres://itsaplan:${ITSAPLAN_DB_PASS}@itsaplan-db:5432/itsaplan"
    (umask 077; cat > "${dir}/docker-compose.yml" << DCEOF
name: itsaplan

x-logging: &logging
  driver: json-file
  options:
    max-size: "10m"
    max-file: "3"

services:
  itsaplan-db:
    image: postgres:17-alpine
    container_name: itsaplan-db
    restart: unless-stopped
    environment:
      POSTGRES_USER: itsaplan
      POSTGRES_PASSWORD: "${ITSAPLAN_DB_PASS}"
      POSTGRES_DB: itsaplan
    volumes:
      - ${DATA_ROOT}/itsaplan-db:/var/lib/postgresql/data
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U itsaplan -d itsaplan"]
      interval: 10s
      timeout: 5s
      retries: 10
    networks: [backend-net]
    security_opt: ["no-new-privileges:true"]
    logging: *logging
    deploy:
      resources:
        limits: { memory: 512m, cpus: "1.0" }

  # S3 store for attachments. Runs as root because upstream does: its data
  # directory is written as root. Reached only by the api and worker.
  itsaplan-files:
    image: rustfs/rustfs:1.0.0
    container_name: itsaplan-files
    restart: unless-stopped
    user: "0:0"
    environment:
      RUSTFS_ACCESS_KEY: "${ITSAPLAN_S3_KEY}"
      RUSTFS_SECRET_KEY: "${ITSAPLAN_S3_SECRET}"
    volumes:
      - ${DATA_ROOT}/itsaplan-files:/data
    healthcheck:
      test: ["CMD", "curl", "-fsS", "-o", "/dev/null", "http://127.0.0.1:9000/health"]
      interval: 15s
      timeout: 5s
      retries: 5
      start_period: 20s
    networks: [backend-net]
    security_opt: ["no-new-privileges:true"]
    logging: *logging
    deploy:
      resources:
        limits: { memory: 512m, cpus: "1.0" }

  # One-shot: creates the bucket. A PUT on an existing bucket succeeds.
  itsaplan-files-init:
    image: rustfs/rustfs:1.0.0
    container_name: itsaplan-files-init
    restart: "no"
    depends_on:
      itsaplan-files: { condition: service_healthy }
    entrypoint: ["curl", "-fsS", "-X", "PUT", "--aws-sigv4", "aws:amz:us-east-1:s3",
                 "--user", "${ITSAPLAN_S3_KEY}:${ITSAPLAN_S3_SECRET}",
                 "http://itsaplan-files:9000/attachments"]
    networks: [backend-net]
    logging: *logging

  # One-shot: dumps the database, then applies migrations. The app containers
  # start only after it succeeds, so none runs against an old schema.
  itsaplan-migrate:
    image: ghcr.io/croffasia/itsaplan-api:1.13.0
    container_name: itsaplan-migrate
    restart: "no"
    command: ["bun", "run", "packages/db/src/migrate.ts"]
    depends_on:
      itsaplan-db: { condition: service_healthy }
    environment:
      DATABASE_URL: "${db_url}"
    volumes:
      - ${DATA_ROOT}/itsaplan-predumps:/backups
    networks: [backend-net]
    logging: *logging

  itsaplan-api:
    image: ghcr.io/croffasia/itsaplan-api:1.13.0
    container_name: itsaplan-api
    restart: unless-stopped
    command: ["bun", "run", "apps/api/src/index.ts"]
    depends_on:
      itsaplan-migrate: { condition: service_completed_successfully }
      itsaplan-files-init: { condition: service_completed_successfully }
    environment:
      NODE_ENV: production
      API_PORT: "3000"
      DATABASE_URL: "${db_url}"
      BETTER_AUTH_SECRET: "${ITSAPLAN_AUTH_SECRET}"
      APP_ENCRYPTION_KEY: "${ITSAPLAN_ENCRYPTION_KEY}"
      API_URL: "https://${host}/api"
      APP_URL: "https://${host}"
      # Through the tunnel Traefik sees cloudflared as the client, so every
      # visitor would share one sign-in rate limit (gotcha #39).
      CLIENT_IP_HEADER: cf-connecting-ip
      S3_ENDPOINT: http://itsaplan-files:9000
      S3_BUCKET: attachments
      S3_ACCESS_KEY_ID: "${ITSAPLAN_S3_KEY}"
      S3_SECRET_ACCESS_KEY: "${ITSAPLAN_S3_SECRET}"
      S3_REGION: us-east-1
      TZ: "${TIMEZONE:-UTC}"
    healthcheck:
      test: ["CMD", "wget", "-q", "-O", "/dev/null", "http://127.0.0.1:3000/"]
      interval: 15s
      timeout: 5s
      retries: 5
      start_period: 30s
    networks: [proxy-net, backend-net]
    security_opt: ["no-new-privileges:true"]
    logging: *logging
    deploy:
      resources:
        limits: { memory: 768m, cpus: "1.0" }
    labels:
      - "traefik.enable=true"
      - "traefik.docker.network=proxy-net"
      - "traefik.http.routers.itsaplan-api.rule=Host(\`plan.${DOMAIN}\`) && PathPrefix(\`/api\`)"
      - "traefik.http.routers.itsaplan-api.entrypoints=websecure"
      - "traefik.http.routers.itsaplan-api.tls.certresolver=myresolver"
      - "traefik.http.routers.itsaplan-api.middlewares=itsaplan-strip"
      - "traefik.http.routers.itsaplan-api.service=itsaplan-api"
      - "traefik.http.middlewares.itsaplan-strip.stripprefix.prefixes=/api"
      # OAuth discovery for MCP clients lives at the host root, unstripped.
      - "traefik.http.routers.itsaplan-wellknown.rule=Host(\`plan.${DOMAIN}\`) && (PathPrefix(\`/.well-known/oauth-authorization-server\`) || PathPrefix(\`/.well-known/oauth-protected-resource\`) || PathPrefix(\`/.well-known/openid-configuration\`))"
      - "traefik.http.routers.itsaplan-wellknown.entrypoints=websecure"
      - "traefik.http.routers.itsaplan-wellknown.tls.certresolver=myresolver"
      - "traefik.http.routers.itsaplan-wellknown.service=itsaplan-api"
      - "traefik.http.services.itsaplan-api.loadbalancer.server.port=3000"

  # Webhooks, notifications, imports and agent schedules. No public port.
  itsaplan-worker:
    image: ghcr.io/croffasia/itsaplan-worker:1.13.0
    container_name: itsaplan-worker
    restart: unless-stopped
    depends_on:
      itsaplan-migrate: { condition: service_completed_successfully }
    environment:
      NODE_ENV: production
      DATABASE_URL: "${db_url}"
      APP_ENCRYPTION_KEY: "${ITSAPLAN_ENCRYPTION_KEY}"
      # On by default upstream: a daily usage report to the project's server.
      TELEMETRY_DISABLED: "1"
      DO_NOT_TRACK: "1"
      S3_ENDPOINT: http://itsaplan-files:9000
      S3_BUCKET: attachments
      S3_ACCESS_KEY_ID: "${ITSAPLAN_S3_KEY}"
      S3_SECRET_ACCESS_KEY: "${ITSAPLAN_S3_SECRET}"
      S3_REGION: us-east-1
      TZ: "${TIMEZONE:-UTC}"
    # backend-net for the database; proxy-net for outbound webhooks and mail.
    networks: [proxy-net, backend-net]
    security_opt: ["no-new-privileges:true"]
    logging: *logging
    deploy:
      resources:
        limits: { memory: 512m, cpus: "1.0" }

  # Telegram bot for account links. Idle until a bot token is set in the
  # admin settings. Exactly one replica: Telegram hands updates to one caller.
  itsaplan-bot:
    image: ghcr.io/croffasia/itsaplan-bot:1.13.0
    container_name: itsaplan-bot
    restart: unless-stopped
    depends_on:
      itsaplan-migrate: { condition: service_completed_successfully }
    environment:
      NODE_ENV: production
      DATABASE_URL: "${db_url}"
      APP_ENCRYPTION_KEY: "${ITSAPLAN_ENCRYPTION_KEY}"
    networks: [proxy-net, backend-net]
    security_opt: ["no-new-privileges:true"]
    logging: *logging
    deploy:
      resources:
        limits: { memory: 256m, cpus: "0.5" }

  itsaplan-web:
    image: ghcr.io/croffasia/itsaplan-web:1.13.0
    container_name: itsaplan-web
    restart: unless-stopped
    depends_on: [itsaplan-api]
    environment:
      NODE_ENV: production
      PORT: "3001"
      HOSTNAME: 0.0.0.0
      API_URL: "https://${host}/api"
      # Where web itself reaches the api, for avatars and attachments.
      SERVICE_URL_API: http://itsaplan-api:3000
    healthcheck:
      test: ["CMD", "wget", "-q", "-O", "/dev/null", "http://127.0.0.1:3001/login"]
      interval: 15s
      timeout: 5s
      retries: 5
      start_period: 20s
    networks: [proxy-net]
    security_opt: ["no-new-privileges:true"]
    logging: *logging
    deploy:
      resources:
        limits: { memory: 512m, cpus: "1.0" }
    labels:
      - "traefik.enable=true"
      - "traefik.http.routers.itsaplan.rule=Host(\`plan.${DOMAIN}\`)"
      - "traefik.http.routers.itsaplan.entrypoints=websecure"
      - "traefik.http.routers.itsaplan.tls.certresolver=myresolver"
      - "traefik.http.services.itsaplan.loadbalancer.server.port=3001"

networks:
  proxy-net: { external: true }
  backend-net: { external: true }
DCEOF
    ) || return 1
}

itsaplan_deploy() {
    [[ -n "${DOMAIN:-}" ]] || { log_warning "It's a Plan needs a configured domain."; return 1; }
    itsaplan_dirs || return 1
    _itsaplan_secrets || return 1
    _itsaplan_write_compose || return 1
    local compose="${DOCKER_ROOT}/itsaplan/docker-compose.yml"
    docker compose -f "$compose" config --quiet || return 1
    docker compose -f "$compose" up -d || return 1
    state_service_installed itsaplan
    log_success "It's a Plan deployed: https://plan.${DOMAIN}"
    log_info "Register at once: the first account becomes the admin. Then close registration under Authentication."
}

itsaplan_destroy() {
    docker compose -f "${DOCKER_ROOT}/itsaplan/docker-compose.yml" down || return 1
    state_service_removed itsaplan
}

itsaplan_status() {
    if container_running itsaplan-api && container_running itsaplan-web && container_running itsaplan-db; then
        echo HEALTHY
    elif container_exists itsaplan-web; then
        echo UNHEALTHY
    else
        echo MISSING
    fi
}

itsaplan_repair() { itsaplan_deploy; }

itsaplan_credentials() {
    echo "It's a Plan: https://plan.${DOMAIN}"
    echo "  Admin: the first account registered. Close registration afterwards."
    echo "  Secrets: ${DOCKER_ROOT}/itsaplan/.secrets.env (0600, back this up)"
    echo "  The encryption key cannot be regenerated: losing it loses stored credentials."
}
