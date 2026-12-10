#!/bin/bash
# lib/services/ai.sh — CoreX Pro v2
# AI Stack — Ollama + Open WebUI + Browserless
#
# NOTES:
#   - Ollama: local LLM engine; downloads models on demand
#   - Open WebUI: ChatGPT-like interface connected to Ollama
#   - Browserless: headless Chrome API for AI agents to browse the web
#   - All on ai-net (sandboxed) + open-webui/ollama also on proxy-net
#   - WEBUI_SECRET_KEY is used as both WebUI and Browserless API token
#   - GPU support: uncomment deploy section in compose for NVIDIA GPU

# ── Metadata ──────────────────────────────────────────────────────────────────
SERVICE_NAME="ai"
SERVICE_LABEL="AI Stack — Ollama + Open WebUI + Browserless"
SERVICE_CATEGORY="ai"
SERVICE_REQUIRED=false
SERVICE_UPDATE_POLICY="manual"
SERVICE_NEEDS_DOMAIN=true
SERVICE_NEEDS_EMAIL=false
SERVICE_RAM_MB=4096
SERVICE_DISK_GB=20
# UFW rules this service opens, as full `ufw allow` specs. cmd_remove
# revokes them, because leaving a port open with nothing behind it is all
# of the exposure and none of the service.
SERVICE_FIREWALL_SPECS=("from ${LAN_SUBNET:-192.168.0.0/16} to any port 11434 proto tcp" "from ${LAN_SUBNET:-192.168.0.0/16} to any port 3003 proto tcp")
SERVICE_DESCRIPTION="Local AI chat with open-source models (Llama, Mistral, etc.). No API costs, complete privacy. Includes web browsing capability for AI agents."

# Uptime Kuma check, seeded by lib/kuma.sh so it is recreated on a fresh
# install rather than living only in Kuma's database. Tab separated:
# name, url, accepted status codes. The name is the key, so changing it
# creates a second monitor and orphans the first.
SERVICE_MONITORS="Open WebUI	https://ai.${DOMAIN:-}	[\"200-299\"]"

# ── Functions ─────────────────────────────────────────────────────────────────

ai_dirs() {
    mkdir -p "${DOCKER_ROOT}/ai"
    mkdir -p "${DATA_ROOT}/ollama" "${DATA_ROOT}/open-webui" "${DATA_ROOT}/browserless"
    chown -R 1000:1000 "${DATA_ROOT}/ollama" "${DATA_ROOT}/open-webui" "${DATA_ROOT}/browserless"
}

ai_firewall() {
    local lan_subnet="${SERVER_IP%.*}.0/24"
    # Ollama listens on loopback. The rule an earlier install added is removed,
    # because a rule with nothing listening behind it only reads as exposure.
    ufw delete allow from "$lan_subnet" to any port 11434 proto tcp 2>/dev/null || true
    ufw allow from "$lan_subnet" to any port 3003 proto tcp comment 'Open WebUI (LAN only)'  2>/dev/null || true
}

# The components meant to be running. Compose starts every service in the file
# unless it is told which, so a deploy or repair brought Open WebUI and
# Browserless back after they had been switched off on purpose.
_ai_enabled_services() {
    local c
    for c in ollama open-webui browserless; do
        if [[ "$c" != ollama ]] && declare -f state_component_is_enabled >/dev/null 2>&1; then
            state_component_is_enabled ai "$c" || continue
        fi
        echo "$c"
    done
}

ai_deploy() {
    ai_dirs
    local dir="${DOCKER_ROOT}/ai"

    # Generate a separate Browserless token if not already set.
    # Sharing WEBUI_SECRET_KEY with Browserless means compromise of one
    # grants access to both. A separate token limits the blast radius.
    # Persisted so it stays stable across re-runs: repair calls deploy, and a
    # regenerated token would break any client already configured against it.
    local token_file="${dir}/.browserless-token"
    if [[ -z "${BROWSERLESS_TOKEN:-}" ]] && [[ -s "$token_file" ]]; then
        BROWSERLESS_TOKEN=$(cat "$token_file")
    fi
    if [[ -z "${BROWSERLESS_TOKEN:-}" ]]; then
        BROWSERLESS_TOKEN=$(openssl rand -base64 32 | tr -d '/+=' | head -c 32)
    fi
    printf '%s' "$BROWSERLESS_TOKEN" > "$token_file"
    chmod 600 "$token_file"
    export BROWSERLESS_TOKEN

    cat > "${dir}/docker-compose.yml" << DCEOF
services:
  ollama:
    image: ollama/ollama:latest
    container_name: ollama
    restart: unless-stopped
    # Loopback only. Ollama has no login and a published port bypasses UFW, so
    # an open binding answers the whole LAN. Open WebUI and other containers
    # reach it by name over the Docker network.
    ports: ["127.0.0.1:11434:11434"]
    environment:
      # Release model RAM after idle time; the next request reloads it.
      OLLAMA_KEEP_ALIVE: "2m"
      OLLAMA_MAX_LOADED_MODELS: "1"
      OLLAMA_NUM_PARALLEL: "1"
      # Ollama's default window is 2048 tokens. An agent platform wraps even a
      # one-line task in about 4000 tokens of context, so the model was fed a
      # truncated prompt, lost its instructions and generated at full CPU until
      # the run timed out. 8192 fits those prompts and costs about a gigabyte.
      OLLAMA_CONTEXT_LENGTH: "8192"
      OLLAMA_MAX_QUEUE: "32"
    volumes:
      - ${DATA_ROOT}/ollama:/root/.ollama
    networks: [ai-net, proxy-net]
    security_opt: ["no-new-privileges:true"]
    deploy:
      resources:
        limits:
          memory: 8g
          cpus: "4.0"
        reservations:
          memory: 1g
    # Uncomment for NVIDIA GPU support:
    # deploy:
    #   resources:
    #     reservations:
    #       devices:
    #         - driver: nvidia
    #           count: all
    #           capabilities: [gpu]

  open-webui:
    # :main is Open WebUI's development branch, not a release. Pinned to the
    # current release instead, so an update is a decision rather than whatever
    # landed on main that day.
    #
    # Existing installs are running a main build that may be AHEAD of this
    # tag, and Open WebUI migrates its chat database forward on start. Check
    # the release notes before applying this to a box that has chat history:
    # a downgrade can meet a schema it does not understand.
    image: ghcr.io/open-webui/open-webui:v0.11.3
    container_name: open-webui
    restart: unless-stopped
    ports: ["3003:8080"]
    volumes:
      - ${DATA_ROOT}/open-webui:/app/backend/data
    environment:
      OLLAMA_BASE_URL: "http://ollama:11434"
      WEBUI_SECRET_KEY: "${WEBUI_SECRET_KEY}"
    depends_on: [ollama]
    networks: [ai-net, proxy-net]
    deploy:
      resources:
        limits:
          memory: 512m
          cpus: "1.0"
        reservations:
          memory: 128m
    labels:
      - "traefik.enable=true"
      - "traefik.http.routers.ai.rule=Host(\`ai.${DOMAIN}\`)"
      - "traefik.http.routers.ai.entrypoints=websecure"
      - "traefik.http.routers.ai.tls.certresolver=myresolver"
      - "traefik.http.services.ai.loadbalancer.server.port=8080"

  browserless:
    # browserless/chrome on Docker Hub was last built in February 2024 and is
    # abandoned; upstream moved to ghcr.io/browserless/chromium for v2. Because
    # the old image was tracked as :latest, a tag that had stopped moving, the
    # install quietly ran a two-and-a-half-year-old browser engine while every
    # update reported success. Pinned, so the next major move is a decision.
    image: ghcr.io/browserless/chromium:v2.38.1
    container_name: browserless
    restart: unless-stopped
    # Loopback, not the LAN. Open WebUI reaches this over ai-net by container
    # name, so a published port is only needed for local debugging, and what
    # it exposed was a scriptable browser behind a single token.
    ports: ["127.0.0.1:3005:3000"]
    environment:
      TOKEN: "${BROWSERLESS_TOKEN}"
      # v2 renamed the concurrency limit. MAX_CONCURRENT_SESSIONS is v1 and is
      # ignored, which would have left the default in force.
      CONCURRENT: "2"
      TIMEOUT: "60000"
    networks: [ai-net]
    security_opt: ["no-new-privileges:true"]
    deploy:
      resources:
        limits:
          memory: 512m
          cpus: "1.0"
        reservations:
          memory: 128m

networks:
  ai-net: { external: true }
  proxy-net: { external: true }
DCEOF

    # ai-net is created here as well as by the installer: a box that once
    # removed the AI stack no longer has it, and compose then refuses to start
    # with "declared as external, but could not be found".
    docker network create ai-net 2>/dev/null || true

    # A stack that did not start is a failed deploy. Marking it installed and
    # printing success hid exactly this on a box without ai-net.
    docker compose -f "${dir}/docker-compose.yml" up -d $(_ai_enabled_services) \
        || { log_warning "AI stack did not start; not marking it installed. Check: docker ps"; return 1; }

    # Pull a lightweight model in background, once. Every repair used to start
    # a two gigabyte download, including on a box that already had its model.
    if ! docker exec ollama ollama list 2>/dev/null | tail -n +2 | grep -q .; then
        log_info "Pulling llama3.2:3b model in background (this may take a few minutes)..."
        sleep 5
        (docker exec ollama ollama pull llama3.2:3b 2>/dev/null || true) &
    fi

    state_service_installed "ai"
    log_success "AI Stack deployed (Ollama:11434, WebUI:3003, Browserless:3005)"
}

ai_destroy() {
    local dir="${DOCKER_ROOT}/ai"
    [[ -f "${dir}/docker-compose.yml" ]] && \
        docker compose -f "${dir}/docker-compose.yml" down
    state_service_removed "ai"
}

ai_status() {
    # Judge only the components meant to be running. Open WebUI and Browserless
    # can be switched off on their own (`disable ai:open-webui`), and requiring
    # them reported the module UNHEALTHY forever for a choice, the same fault
    # monitoring_status already guards against.
    local c
    for c in ollama open-webui; do
        if [[ "$c" != ollama ]] && declare -f state_component_is_enabled >/dev/null 2>&1; then
            state_component_is_enabled ai "$c" || continue
        fi
        container_running "$c" || { container_exists "ollama" && echo "UNHEALTHY" || echo "MISSING"; return 0; }
    done
    echo "HEALTHY"
}

ai_repair() {
    # Regenerate the compose file first. Without this, repair recreated the
    # container from a compose file that could be months old, so CoreX fixes
    # to env vars, resource limits, security_opt, published ports or Traefik
    # labels never reached an existing install. ai_deploy is idempotent
    # by design (see CLAUDE.md "Idempotency pattern"), so calling it here is
    # safe and is what makes `corex doctor` able to deliver fixes at all.
    ai_deploy
    local dir="${DOCKER_ROOT}/ai"
    [[ -f "${dir}/docker-compose.yml" ]] && \
        docker compose -f "${dir}/docker-compose.yml" up -d --force-recreate $(_ai_enabled_services)
}

ai_credentials() {
    echo "Open WebUI (AI Chat): https://ai.${DOMAIN} (create admin on first visit)"
    echo "  Ollama API: http://127.0.0.1:11434 (on the server only; containers use http://ollama:11434)"
    echo "  Browserless: http://${SERVER_IP}:3005"
    echo "  WebUI Secret: ${WEBUI_SECRET_KEY}"
    echo "  Browserless Token: ${BROWSERLESS_TOKEN:-set separately}"
}
