#!/bin/bash
################################################################################
# CoreX Pro v2 — Post-Install Service Manager
#
# Usage: sudo bash corex-manage.sh <command> [args]
#
# Commands:
#   status              Show health status of all installed services
#   list                List installed vs available services
#   add <service>       Install a service that was skipped during setup
#   remove <service>    Stop and remove a service (prompts about data;
#                       --yes, --delete-data)
#   enable <service>    Start a disabled service
#   disable <service>   Stop a service without removing data
#   update <service>    Pull latest image + restart a specific service
#   update --all        Update all installed services
#   replace <old> <new> Remove one service, install another
#
# Requires: /etc/corex/state.json (created by installer)
################################################################################

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Load shared libraries
source "${SCRIPT_DIR}/lib/common.sh"
source "${SCRIPT_DIR}/lib/state.sh"
# For smtp_conf_load, which is where the shared mail relay lives. Without it
# `add` and `repair` ran with the function undefined, so a service that takes
# its relay from /etc/corex/smtp.conf found none and reported outbound mail as
# unconfigured on a box that had a working relay. wizard.sh defines functions
# and does nothing at source time, so this costs nothing.
source "${SCRIPT_DIR}/lib/wizard.sh"
# For kuma_seed_http_monitors, which creates the HTTP reachability checks from
# each module's own SERVICE_MONITORS. Defines functions only, so sourcing it
# here costs nothing.
source "${SCRIPT_DIR}/lib/kuma.sh"
source "${SCRIPT_DIR}/lib/video.sh"
source "${SCRIPT_DIR}/lib/recovery.sh"
source "${SCRIPT_DIR}/lib/update-safety.sh"
source "${SCRIPT_DIR}/lib/selfheal.sh"
source "${SCRIPT_DIR}/lib/thermal.sh"

# ── v1 → v2 migration ────────────────────────────────────────────────────────
# Called automatically when state.json is missing but CoreX appears to be installed
_migrate_v1_if_needed() {
    [[ -f "$COREX_STATE_FILE" ]] && return 0  # already migrated

    # Check if this looks like a v1 install (Traefik running)
    if ! command -v docker &>/dev/null; then
        return 1
    fi
    if ! docker ps --format '{{.Names}}' 2>/dev/null | grep -q "^traefik$"; then
        return 1
    fi

    log_step "No state file found — detected v1 install. Migrating to v2..."

    # Attempt to detect domain from existing Traefik config
    local detected_domain=""
    local traefik_yml
    for traefik_yml in /mnt/corex-data/docker-configs/traefik/traefik.yml \
                       /opt/corex-pro/docker-configs/traefik/traefik.yml; do
        if [[ -f "$traefik_yml" ]]; then
            detected_domain=$(grep -oP 'email:\s*\K\S+' "$traefik_yml" 2>/dev/null \
                | tr -d '"'"'" | sed 's/admin@//' | head -1) || true
            break
        fi
    done

    # Attempt to detect email from credentials file
    local detected_email=""
    if [[ -f "/root/corex-credentials.txt" ]]; then
        detected_email=$(grep -i "email\|let.s encrypt" /root/corex-credentials.txt \
            | grep -oP '[\w.+-]+@[\w.-]+\.[a-z]+' | head -1) || true
    fi

    local detected_ip
    detected_ip=$(hostname -I 2>/dev/null | awk '{print $1}')

    # Initialise state file
    state_init
    state_set "mode"      "with-domain"
    state_set "domain"    "${detected_domain:-unknown}"
    state_set "server_ip" "${detected_ip:-unknown}"
    state_set "email"     "${detected_email:-}"

    # Map running containers → service names
    local running_containers
    running_containers=$(docker ps --format '{{.Names}}' 2>/dev/null)
    declare -A _C2S=(
        [traefik]=traefik        [adguard]=adguard       [portainer]=portainer
        [nextcloud]=nextcloud    [mariadb]=nextcloud      [nextcloud-db]=nextcloud
        [nextcloud-redis]=nextcloud
        [immich-server]=immich   [immich-postgres]=immich [immich-redis]=immich
        [immich-ml]=immich
        [vaultwarden]=vaultwarden
        [n8n]=n8n
        [keeper]=keeper
        [stalwart]=stalwart
        [timemachine]=timemachine
        [coolify]=coolify
        [crowdsec]=crowdsec
        [cloudflared]=cloudflared
        [ollama]=ai              [open-webui]=ai          [browserless]=ai
        [corex-sablier]=sablier
        [uptime-kuma]=monitoring [grafana]=monitoring     [prometheus]=monitoring
        [node-exporter]=monitoring [cadvisor]=monitoring
    )
    local container svc seen_svcs=""
    for container in $running_containers; do
        svc="${_C2S[$container]:-}"
        if [[ -n "$svc" ]] && [[ "$seen_svcs" != *"|${svc}|"* ]]; then
            state_service_installed "$svc" 2>/dev/null || true
            seen_svcs="${seen_svcs}|${svc}|"
        fi
    done

    log_success "v1→v2 migration complete."
    if [[ "${detected_domain:-unknown}" == "unknown" ]]; then
        log_warning "Could not auto-detect domain. Edit $COREX_STATE_FILE manually if needed."
    else
        log_info "Detected domain: ${detected_domain}"
    fi
    log_info "State written to: $COREX_STATE_FILE"
    echo ""
    return 0
}

# Load configuration from state.json
_load_config() {
    # Auto-migrate v1 installs before trying to read state
    if [[ ! -f "$COREX_STATE_FILE" ]]; then
        _migrate_v1_if_needed || log_error "CoreX does not appear to be installed. Run: sudo bash corex.sh install"
    fi
    # tr -d '"' strips stray quotes that v1-migration may have embedded
    # (traefik.yml stores email: "admin@domain" — grep captures the quotes)
    DOMAIN=$(state_get "domain" | tr -d '"')
    SERVER_IP=$(state_get "server_ip" | tr -d '"')
    EMAIL=$(state_get "email")
    TIMEZONE=$(state_get "timezone")
    SSH_PORT=$(state_get "ssh_port")
    # Tunnel token: 0600 dotfile first, legacy state.json only as a fallback
    # for boxes installed before the token was moved out of state.json.
    CLOUDFLARE_TUNNEL_TOKEN=""
    if [[ -s "${DOCKER_ROOT:-/mnt/corex-data/docker-configs}/cloudflared/.tunnel-token" ]]; then
        CLOUDFLARE_TUNNEL_TOKEN=$(cat "${DOCKER_ROOT:-/mnt/corex-data/docker-configs}/cloudflared/.tunnel-token")
    else
        CLOUDFLARE_TUNNEL_TOKEN=$(state_get "cloudflare_tunnel_token")
        [[ "$CLOUDFLARE_TUNNEL_TOKEN" == "null" ]] && CLOUDFLARE_TUNNEL_TOKEN=""
    fi

    # Resolve SSH_PORT: state.json may be missing it on v1 migrated installs.
    # Fall back to the actual running sshd configuration so repair operations
    # (Fail2ban, UFW) never write "null" as the port value.
    if [[ "$SSH_PORT" == "null" || -z "$SSH_PORT" ]]; then
        SSH_PORT=$(sshd -T 2>/dev/null | awk '/^port /{print $2; exit}')
        SSH_PORT="${SSH_PORT:-22}"
        # Persist the detected value so future calls don't need detection
        state_set "ssh_port" "$SSH_PORT" 2>/dev/null || true
    fi

    # Similarly default TIMEZONE when missing from older state files
    if [[ "$TIMEZONE" == "null" || -z "$TIMEZONE" ]]; then
        TIMEZONE=$(cat /etc/timezone 2>/dev/null || timedatectl show -p Timezone --value 2>/dev/null || echo "UTC")
        state_set "timezone" "$TIMEZONE" 2>/dev/null || true
    fi
    MOUNT_POOL="${MOUNT_POOL:-/mnt/corex-data}"
    DOCKER_ROOT="${DOCKER_ROOT:-${MOUNT_POOL}/docker-configs}"
    DATA_ROOT="${DATA_ROOT:-${MOUNT_POOL}/service-data}"
    BACKUP_ROOT="${BACKUP_ROOT:-${MOUNT_POOL}/backups}"
    CRED_FILE="/root/corex-credentials.txt"
    export DOMAIN SERVER_IP EMAIL TIMEZONE SSH_PORT CLOUDFLARE_TUNNEL_TOKEN
    export MOUNT_POOL DOCKER_ROOT DATA_ROOT BACKUP_ROOT CRED_FILE

    # Load passwords from the credential file via cred_get, which trims the
    # column padding the file uses for alignment and keeps internal spaces.
    # See the comment on cred_get in lib/common.sh: getting this wrong locks
    # services out of their own databases.
    if [[ -f "$CRED_FILE" ]]; then
        MYSQL_ROOT_PASS=$(cred_get "MySQL Root:")
        NEXTCLOUD_DB_PASS=$(cred_get "Nextcloud DB:")
        N8N_ENCRYPTION_KEY=$(cred_get "n8n Encryption:")
        TM_PASSWORD=$(cred_get "Time Machine:")
        VAULTWARDEN_ADMIN_TOKEN=$(cred_get "Vaultwarden:")
        GRAFANA_ADMIN_PASS=$(cred_get "Grafana Admin:")
        RESTIC_PASSWORD=$(cred_get "Restic Backup:")
        IMMICH_DB_PASS=$(cred_get "Immich DB:")
        WEBUI_SECRET_KEY=$(cred_get "AI WebUI Secret:")
        STALWART_ADMIN_PASS=$(cred_get "Stalwart Admin:")
        BROWSERLESS_TOKEN=$(cred_get "Browserless Token:")
        export MYSQL_ROOT_PASS NEXTCLOUD_DB_PASS N8N_ENCRYPTION_KEY TM_PASSWORD
        export VAULTWARDEN_ADMIN_TOKEN GRAFANA_ADMIN_PASS RESTIC_PASSWORD
        export IMMICH_DB_PASS WEBUI_SECRET_KEY STALWART_ADMIN_PASS BROWSERLESS_TOKEN
    fi
}

# Source a service module and run a function on it
_run_service_fn() {
    local svc="$1"
    local fn="$2"
    local module="${SCRIPT_DIR}/lib/services/${svc}.sh"

    if [[ ! -f "$module" ]]; then
        log_error "Unknown service: ${svc}. No module found at ${module}"
    fi
    # shellcheck disable=SC1090
    source "$module"

    local func="${svc}_${fn}"
    if declare -f "$func" &>/dev/null; then
        "$func"
    else
        log_warning "Function ${func} not implemented in ${svc}.sh"
    fi
}

# Get all available service names from lib/services/
_all_services() {
    local f svc
    for f in "${SCRIPT_DIR}/lib/services/"*.sh; do
        [[ -f "$f" ]] || continue
        svc=$(bash -c "source '$f' 2>/dev/null; echo \"\${SERVICE_NAME:-}\"")
        [[ -n "$svc" ]] && echo "$svc"
    done
}

# ── status ────────────────────────────────────────────────────────────────────

# ── cmd_status_plain ──────────────────────────────────────────────────────────
# Machine-readable service health: one "<service><TAB><STATUS>" line, no
# colour and no framing.
#
# Exists because the dashboard derived health from `docker ps` alone and so
# disagreed with `corex doctor`: it showed Stalwart HEALTHY while the module's
# own status function correctly reported UNHEALTHY (a banned proxy IP, or a
# bootstrap-mode server that cannot carry mail). Health lives in the service
# modules; anything displaying it should ask them rather than re-deriving it.
cmd_status_plain() {
    local installed svc module status_fn status
    installed=$(state_list_installed)
    [[ -n "$installed" ]] || return 0

    while IFS= read -r svc; do
        [[ -z "$svc" ]] && continue
        module="${SCRIPT_DIR}/lib/services/${svc}.sh"
        if [[ ! -f "$module" ]]; then
            printf '%s\tNO MODULE\n' "$svc"
            continue
        fi
        # shellcheck disable=SC1090
        source "$module"
        status_fn="${svc}_status"
        if ! state_service_is_enabled "$svc"; then
            # Not UNHEALTHY: it is off because someone turned it off.
            status="DISABLED"
        elif declare -f "$status_fn" &>/dev/null; then
            status=$("$status_fn" 2>/dev/null || echo UNKNOWN)
        else
            status="UNKNOWN"
        fi
        printf '%s\t%s\n' "$svc" "$status"
    done <<< "$installed"
}

cmd_status() {
    if [[ "${1:-}" == "--plain" ]]; then
        cmd_status_plain
        return 0
    fi
    echo ""
    echo -e "${CYAN}${BOLD}CoreX Pro — Service Health${NC}"
    echo "──────────────────────────────────────────────────────"
    printf "  %-20s %-12s %s\n" "SERVICE" "STATUS" "ACTION"
    echo "  ──────────────────────────────────────────────────"

    local installed
    installed=$(state_list_installed)

    if [[ -z "$installed" ]]; then
        echo "  No services installed."
        return 0
    fi

    local svc status
    while IFS= read -r svc; do
        [[ -z "$svc" ]] && continue
        local module="${SCRIPT_DIR}/lib/services/${svc}.sh"
        if [[ ! -f "$module" ]]; then
            printf "  %-20s %-12s %s\n" "$svc" "NO MODULE" "module missing"
            continue
        fi
        # shellcheck disable=SC1090
        source "$module"
        local status_fn="${svc}_status"
        if ! state_service_is_enabled "$svc"; then
            # Not UNHEALTHY: it is off because someone turned it off, and
            # calling that a fault is what made doctor start it again.
            status="DISABLED"
        elif declare -f "$status_fn" &>/dev/null; then
            status=$("$status_fn")
        else
            status="UNKNOWN"
        fi

        local color action
        case "$status" in
            HEALTHY)   color="${GREEN}"; action="" ;;
            SLEEPING)  color="${CYAN}";  action="wakes on HTTPS access" ;;
            UNHEALTHY) color="${RED}";   action="→ corex-manage repair ${svc}" ;;
            MISSING)   color="${YELLOW}"; action="→ corex-manage add ${svc}" ;;
            DISABLED)  color="${CYAN}";  action="→ corex-manage enable ${svc}" ;;
            *)         color="${NC}";    action="" ;;
        esac

        printf "  ${color}%-20s %-12s${NC} %s\n" "$svc" "$status" "$action"
    done <<< "$installed"

    echo ""
}

# ── list ──────────────────────────────────────────────────────────────────────

cmd_list() {
    echo ""
    echo -e "${CYAN}${BOLD}CoreX Pro — Available Services${NC}"
    echo "──────────────────────────────────────────────────────"

    local f svc label cat installed_flag
    for f in "${SCRIPT_DIR}/lib/services/"*.sh; do
        [[ -f "$f" ]] || continue
        eval "$(bash -c "source '$f' 2>/dev/null; \
            echo \"svc=\\\"\$SERVICE_NAME\\\"\"; \
            echo \"label=\\\"\$SERVICE_LABEL\\\"\"; \
            echo \"cat=\\\"\$SERVICE_CATEGORY\\\"\"")"

        if state_service_is_installed "$svc"; then
            installed_flag="${GREEN}[installed]${NC}"
        else
            installed_flag="${YELLOW}[available]${NC}"
        fi

        printf "  %-18s %-12s %b  %s\n" "$svc" "$cat" "$installed_flag" "$label"
    done
    echo ""
}

# ── add ───────────────────────────────────────────────────────────────────────

# Top-level directories under the two roots, one path per line.
_top_dirs() {
    { find "${DATA_ROOT:?}" "${DOCKER_ROOT:?}" -mindepth 1 -maxdepth 1 -type d 2>/dev/null || true; } | sort
}

# Undo a failed add. The compose file is only deleted when its directory is new
# in this run (a half-written file is not worth keeping, and an existing
# directory may hold another install's data); rmdir only ever removes an empty
# directory.
_add_rollback() {
    local svc="$1" fw_ran="$2" dirs_before="$3" d
    local compose="${DOCKER_ROOT}/${svc}/docker-compose.yml"
    if [[ -f "$compose" ]]; then
        docker compose -f "$compose" down >/dev/null 2>&1 \
            || log_warning "Could not stop the ${svc} containers. Check: docker compose -f ${compose} ps"
        grep -qxF "${DOCKER_ROOT}/${svc}" <<< "$dirs_before" || rm -f "$compose"
    fi
    if [[ "$fw_ran" == "true" && -n "${SERVICE_FIREWALL_SPECS[*]:-}" ]]; then
        ufw_revoke "${SERVICE_FIREWALL_SPECS[@]}"
    fi
    while IFS= read -r d; do
        [[ -n "$d" ]] && ! grep -qxF "$d" <<< "$dirs_before" && rmdir "$d" 2>/dev/null
    done < <(_top_dirs)
    if state_service_is_installed "$svc"; then
        state_service_removed "$svc"
    fi
    return 0
}

cmd_add() {
    local svc="${1:-}"
    [[ -z "$svc" ]] && { echo "Usage: corex-manage add <service>"; exit 1; }

    if state_service_is_installed "$svc"; then
        log_warning "${svc} is already installed. To reinstall: corex-manage repair ${svc}"
        return 0
    fi

    log_step "Adding service: ${svc}"
    # Top-level directories present before this run, so a failure removes only
    # what it created.
    local dirs_before fw_ran=false failed=""
    dirs_before=$(_top_dirs)
    _run_service_fn "$svc" "dirs" || failed="dirs"
    if [[ -z "$failed" ]]; then
        fw_ran=true
        _run_service_fn "$svc" "firewall" || failed="firewall"
    fi
    if [[ -z "$failed" ]]; then
        _run_service_fn "$svc" "deploy" || failed="deploy"
    fi
    if [[ -n "$failed" ]]; then
        _add_rollback "$svc" "$fw_ran" "$dirs_before"
        log_error "${svc}: ${failed} failed. Rolled back: containers stopped, firewall rules revoked, empty directories removed, state left as not installed."
    fi

    # Register whatever reachability checks the module declares, so a service
    # is watched from the moment it is installed.
    #
    # This did not happen before, and Authelia is the proof: the module
    # declared SERVICE_MONITORS, it was installed, and Uptime Kuma knew
    # nothing about it, because seeding only ever ran from the installer or
    # from an explicit `kuma-seed`. A service nobody is watching is a service
    # that fails quietly, which is the whole thing the monitoring is for.
    #
    # Seeding is by monitor name and adopts an existing one, so running it for
    # every installed service rather than just this one is safe and keeps a
    # module whose declaration changed in step with the database.
    if [[ -f "${DATA_ROOT}/uptime-kuma/kuma.db" ]] && declare -f kuma_seed_http_monitors >/dev/null 2>&1; then
        log_info "Registering reachability checks in Uptime Kuma..."
        kuma_seed_http_monitors || log_warning "Could not register the check. Run: corex manage kuma-seed"
    fi

    log_success "${svc} added successfully."
}

# ── remove ────────────────────────────────────────────────────────────────────

# Whether the last good backup is within 26 hours. Prints when it ran, and
# returns non-zero when it is older, missing, or unreadable.
_backup_recent() {
    local state="${COREX_MAINT_STATE:-/var/lib/corex/maintenance.json}" last
    last=$(python3 - "$state" << 'BKEOF' 2>/dev/null
import json, sys
try:
    row = json.load(open(sys.argv[1])).get("tasks", {}).get("backup", {})
    print(int(row.get("last", 0)) if row.get("state") == "ok" else 0)
except Exception:
    print(0)
BKEOF
)
    last="${last:-0}"
    if (( last == 0 )); then
        log_warning "No successful backup is recorded."
        return 1
    fi
    log_info "Last good backup: $(date -d "@${last}" '+%Y-%m-%d %H:%M' 2>/dev/null || echo "epoch ${last}")"
    (( $(date +%s) - last <= 26 * 3600 ))
}

cmd_remove() {
    local svc="" yes=false del_data=false a
    for a in "$@"; do
        case "$a" in
            --yes|-y)      yes=true ;;
            --delete-data) del_data=true ;;
            -*) echo "Unknown option: ${a}"; exit 1 ;;
            *)  [[ -z "$svc" ]] && svc="$a" ;;
        esac
    done
    [[ -z "$svc" ]] && { echo "Usage: corex-manage remove <service> [--yes] [--delete-data]"; exit 1; }

    if ! state_service_is_installed "$svc"; then
        log_warning "${svc} is not currently installed."
        return 0
    fi

    if [[ "$yes" != "true" && ! -t 0 ]]; then
        log_error "Refusing to remove ${svc} without a terminal. Pass --yes to confirm (add --delete-data to delete its data)."
    fi

    if [[ "$del_data" == "true" ]] && ! _backup_recent; then
        log_error "Refusing --delete-data: no good backup in the last 26 hours. Run: sudo corex manage maintenance run backup"
    fi

    if [[ "$yes" != "true" ]]; then
        echo ""
        echo -e "${YELLOW}Remove ${svc}?${NC}"
        echo "This will stop and remove the containers."
        local ans
        if [[ "$del_data" != "true" ]]; then
            read -r -p "Also DELETE all data for ${svc}? (y/N): " ans
            if [[ "$ans" == "y" || "$ans" == "Y" ]]; then
                _backup_recent || log_error "Refusing to delete data: no good backup in the last 26 hours. Run: sudo corex manage maintenance run backup"
                del_data=true
            fi
        fi
        read -r -p "Confirm removal of ${svc}? (y/N): " ans
        [[ "$ans" != "y" && "$ans" != "Y" ]] && { echo "Aborted."; return 0; }
    fi

    # Checked here, not in _run_service_fn, which only warns for its other
    # callers: a module with no destroy would otherwise report a removal that
    # stopped nothing.
    local module="${SCRIPT_DIR}/lib/services/${svc}.sh"
    [[ -f "$module" ]] || log_error "Unknown service: ${svc}. No module found at ${module}"
    # shellcheck disable=SC1090
    source "$module"
    declare -f "${svc}_destroy" &>/dev/null \
        || log_error "${svc}.sh has no ${svc}_destroy function, so nothing was removed."
    "${svc}_destroy" || log_error "${svc}_destroy failed, so ${svc} is still marked installed."

    # Close the ports the service opened. No <svc>_destroy ever did this, so
    # removing a service left its rules in place permanently: uninstalling
    # Stalwart left five mail ports open to the internet with nothing
    # listening behind them.
    if [[ -n "${SERVICE_FIREWALL_SPECS[*]:-}" ]]; then
        ufw_revoke "${SERVICE_FIREWALL_SPECS[@]}"
        log_success "Revoked ${#SERVICE_FIREWALL_SPECS[@]} firewall rule(s) for ${svc}."
    fi

    if [[ "$del_data" == "true" ]]; then
        log_warning "Deleting data directories for ${svc}..."
        # Exact path only: no glob, so removing 'nextcloud' cannot delete
        # 'nextcloud-db' or 'nextcloud-redis'.
        rm -rf "${DATA_ROOT:?}/${svc}" "${DOCKER_ROOT:?}/${svc}" \
            || log_error "Could not delete the data for ${svc}. The service is stopped; check ${DATA_ROOT}/${svc} and ${DOCKER_ROOT}/${svc}."
        log_success "Data deleted."
    fi

    state_service_removed "$svc"
    log_success "${svc} removed."
}

# ── enable / disable ──────────────────────────────────────────────────────────

# Enable and disable both used to hard-fail without a compose file, so neither
# worked for a service that installs its own stack. Coolify is the case in
# point: it has no CoreX compose file, so it could not be switched off through
# CoreX at all, and its containers use restart=always, which brings a manually
# stopped container back when the daemon restarts.
#
# _service_containers finds a service's containers from the module's own status
# function where possible, and falls back to a name prefix.
_service_containers() {
    local svc="$1"
    local dir="${DOCKER_ROOT}/${svc}"
    if [[ -f "${dir}/docker-compose.yml" ]]; then
        docker compose -f "${dir}/docker-compose.yml" ps -aq 2>/dev/null
        return 0
    fi
    # No compose file: match on the container name prefix.
    docker ps -aq --filter "name=^${svc}" 2>/dev/null
}

cmd_enable() {
    local arg="${1:-}"
    [[ -z "$arg" ]] && { echo "Usage: corex-manage enable <service>[:<component>]"; exit 1; }

    if [[ "$arg" == *:* ]]; then
        local m_svc="${arg%%:*}" m_comp="${arg#*:}"
        local m_dir="${DOCKER_ROOT}/${m_svc}"
        [[ -f "${m_dir}/docker-compose.yml" ]] \
            || log_error "No compose file for ${m_svc}"
        state_component_enable "$m_svc" "$m_comp"
        docker compose -f "${m_dir}/docker-compose.yml" up -d "$m_comp"
        local ids
        ids=$(docker compose -f "${m_dir}/docker-compose.yml" ps -aq "$m_comp" 2>/dev/null)
        [[ -n "$ids" ]] && { echo "$ids" | xargs -r docker update --restart=unless-stopped >/dev/null 2>&1 || true; }
        log_success "${m_svc}:${m_comp} started."
        return 0
    fi

    local svc="$arg"
    local dir="${DOCKER_ROOT}/${svc}"

    if [[ -f "${dir}/docker-compose.yml" ]]; then
        # compose_up_enabled, not a bare `up -d`: a service with disabled
        # components must not have them started just because the service as a
        # whole is being enabled.
        compose_up_enabled "$svc" "${dir}/docker-compose.yml"

        # Then put the restart policy back, which `up -d` does not do.
        # `docker update --restart=no` changes the running container's
        # HostConfig without changing the config hash Compose compares
        # against, so Compose sees nothing to reconcile and starts the
        # container with disable's policy still in place. The service then
        # runs now and silently fails to come back after a reboot, which is
        # the worst version of this bug because nothing looks wrong until the
        # next power cut.
        local up_ids
        up_ids=$(docker compose -f "${dir}/docker-compose.yml" ps -q 2>/dev/null)
        [[ -n "$up_ids" ]] && { echo "$up_ids" \
            | xargs -r docker update --restart=unless-stopped >/dev/null 2>&1 || true; }
    else
        local ids
        ids=$(_service_containers "$svc")
        [[ -n "$ids" ]] || log_error "No compose file and no containers found for ${svc}"
        # restart=no is what disable set, so put the policy back before
        # starting, or the service will not survive the next reboot.
        echo "$ids" | xargs -r docker update --restart=unless-stopped >/dev/null 2>&1 || true
        # Not `|| true`. This is the command that does the thing the caller
        # asked for, and discarding its status meant a start that failed
        # outright still printed "started", which the dashboard showed as a
        # green job and the Telegram bot announced as done.
        local start_err
        if ! start_err=$(echo "$ids" | xargs -r docker start 2>&1 >/dev/null); then
            log_error "${svc} did not start: ${start_err:-docker start failed}"
        fi
        log_info "${svc} has no CoreX compose file; started its containers directly."
    fi
    state_service_enable "$svc"
    log_success "${svc} started."
}

cmd_disable() {
    local arg="${1:-}"
    if [[ "$arg" == portainer || "$arg" == portainer:portainer ]] && [[ "$(state_get cold_portainer 2>/dev/null)" == true ]]; then
        # A deliberate Stop must also remove wake-on-request labels, or the
        # next request would undo the operator's action.
        source "${SCRIPT_DIR}/lib/cold.sh"
        cold_manage disable portainer || return 1
    fi
    if [[ "$arg" == monitoring:grafana ]] && [[ "$(state_get cold_grafana 2>/dev/null)" == true ]]; then
        source "${SCRIPT_DIR}/lib/cold.sh"
        cold_manage disable grafana || return 1
    fi
    [[ -z "$arg" ]] && { echo "Usage: corex-manage disable <service>[:<component>]"; exit 1; }

    # svc:component turns off one container inside a module and leaves the
    # rest supervised. Disabling the whole of monitoring to stop Grafana also
    # made repair skip Uptime Kuma, so a working service lost its supervision
    # to turn off two it sat next to.
    if [[ "$arg" == *:* ]]; then
        local m_svc="${arg%%:*}" m_comp="${arg#*:}"
        local m_dir="${DOCKER_ROOT}/${m_svc}"
        [[ -f "${m_dir}/docker-compose.yml" ]] \
            || log_error "No compose file for ${m_svc}"
        docker compose -f "${m_dir}/docker-compose.yml" config --services 2>/dev/null \
            | grep -qx "$m_comp" \
            || log_error "${m_svc} has no component '${m_comp}'. Components: $(docker compose -f "${m_dir}/docker-compose.yml" config --services 2>/dev/null | tr '\n' ' ')"

        local ids
        ids=$(docker compose -f "${m_dir}/docker-compose.yml" ps -aq "$m_comp" 2>/dev/null)
        if [[ -n "$ids" ]]; then
            echo "$ids" | xargs -r docker update --restart=no >/dev/null 2>&1 || true
            local stop_err
            if ! stop_err=$(echo "$ids" | xargs -r docker stop 2>&1 >/dev/null); then
                log_error "${m_svc}:${m_comp} did not stop: ${stop_err:-docker stop failed}"
            fi
        fi
        state_component_disable "$m_svc" "$m_comp"
        log_success "${m_svc}:${m_comp} stopped and set not to restart."
        log_info "The rest of ${m_svc} stays supervised. Repair and update skip this component."
        return 0
    fi

    local svc="$arg"
    local dir="${DOCKER_ROOT}/${svc}"

    local ids
    ids=$(_service_containers "$svc")
    [[ -n "$ids" ]] || log_error "No compose file and no containers found for ${svc}"

    # Set restart=no before stopping. A container on restart=always comes back
    # when the daemon restarts even though it was stopped deliberately, which
    # is how Coolify would have restarted itself on the next reboot.
    echo "$ids" | xargs -r docker update --restart=no >/dev/null 2>&1 || true
    # The stop itself is the point of the command, so its failure is the
    # command's failure. "stopped and set not to restart" over a container
    # that is still running is worse than an error: the watchdog will not
    # report it either, because state.json now says the stop was deliberate.
    local stop_err
    if ! stop_err=$(echo "$ids" | xargs -r docker stop 2>&1 >/dev/null); then
        log_error "${svc} did not stop: ${stop_err:-docker stop failed}"
    fi

    state_service_disable "$svc"
    log_success "${svc} stopped and set not to restart (data preserved)."
    log_info "Bring it back with: corex manage enable ${svc}"
}

# ── update ────────────────────────────────────────────────────────────────────

cmd_update() {
    local target="${1:---all}"

    # Existing installations do not rerun the full installer after a git
    # update. Refresh these generated units here so the crash marker written
    # below has a deployed consumer and the guardian honours the update lock.
    selfheal_install_update_recovery
    thermal_install

    if [[ "$target" == "--all" ]]; then
        log_step "Updating all installed services..."
        local svc failed=""
        while IFS= read -r svc; do
            [[ -z "$svc" ]] && continue
            # No point pulling images for something deliberately switched off,
            # and `up -d` afterwards would start it.
            if ! state_service_is_enabled "$svc"; then
                log_info "${svc}: disabled, updating images without starting containers"
                _update_single_disabled "$svc" || failed+=" $svc"
                continue
            fi
            _update_single "$svc" || failed+=" $svc"
        done < <(state_list_installed)
        echo ""
        if [[ -n "$failed" ]]; then
            # Without this the run ended on whatever the last service printed,
            # so a failure partway through was easy to miss entirely.
            log_warning "Services that did not update:${failed}"
            log_warning "Re-run for one of them: corex manage update <service>"
            return 1
        fi
        log_success "All installed services processed."
    else
        if ! state_service_is_enabled "$target"; then
            log_info "${target}: disabled, updating images without starting containers"
            _update_single_disabled "$target"
            return $?
        fi
        _update_single "$target"
    fi
}

# Re-ask the registry about a service the moment its update finishes.
#
# Without this the cached answer stands for up to a day, so a service that was
# just updated keeps its "Update available" badge and keeps offering the
# button, which reads as the update having silently failed. It is the whole of
# the reported fault: the check itself was never wrong, it was answering an
# older question. Never fatal, and never noisy: an update that worked must not
# be reported as failed because a registry lookup afterwards did not.
_update_recheck() {
    local lib="/usr/local/lib/corex"
    [[ -f "${lib}/corex_updates.py" ]] || return 0
    python3 - "$lib" "$@" >/dev/null 2>&1 <<'PYEOF' || true
import sys
sys.path.insert(0, sys.argv[1])
import corex_updates as u
u.recheck(sys.argv[2:])
PYEOF
    return 0
}

# Everything one press can fix: CoreX itself, then every service.
#
# The two halves are separate commands for a reason. A version CoreX pins
# lives in the module, so a service can only reach it after the repository is
# updated; running the services first would pull the tags the old modules
# name and report success (gotcha #78).
cmd_update_everything() {
    local cli="${SCRIPT_DIR}/corex.sh"
    if [[ -f "$cli" ]]; then
        log_step "Updating CoreX itself, so any version it ships arrives in this run..."
        # --force because there is no terminal behind the dashboard or the
        # agent, and plain `update` exits 1 without one.
        bash "$cli" update --force \
            || log_warning "CoreX did not update, carrying on with the services as they are"
    else
        log_warning "corex.sh is not at ${cli}, so only the services are updated"
    fi

    # exec, not a call. The step above has just rewritten this very script,
    # and bash reads a script incrementally as it executes, so carrying on
    # here resumes at a byte offset inside different content (gotcha #48).
    # Replacing the process reads the new file from the start.
    log_step "Updating every installed service..."
    exec bash "${SCRIPT_DIR}/corex-manage.sh" update --all
}

# The images a service module declares, as literal text in the module file.
#
# Only literal refs are read. A module that builds its image name from a
# variable is skipped rather than guessed at, because a wrong answer here
# triggers an unnecessary recreate of a working service.
_module_images() {
    # Two statements, not one. A variable referenced in the same `local` that
    # declares it expands to whatever the ENCLOSING scope holds, not to the
    # value being assigned (gotcha #58). Written as one line this read the
    # caller's `svc`, which in the update loop happens to be the same service,
    # so it worked here and returned nothing from anywhere else.
    local svc="$1"
    local module="${SCRIPT_DIR}/lib/services/${svc}.sh"
    [[ -f "$module" ]] || return 0
    # `|| true` on both: grep exits 1 when it matches nothing, which is the
    # normal case for a module that names its image only one of the two ways.
    # Without it the function stops after the first grep under `set -e`, so
    # keeper returned nothing at all.
    grep -oE '^[[:space:]]*image:[[:space:]]*[A-Za-z0-9][^[:space:]$]*' "$module" \
        | sed -E 's/^[[:space:]]*image:[[:space:]]*//' || true
    # Also the default inside a ${VAR:-ref} override, which is how keeper
    # names its image. Without this that module is skipped for ever, which is
    # the same silent miss this whole check exists to stop. Only a value that
    # looks like a ref with a tag is taken; anything else is left alone.
    grep -oE '\$\{[A-Za-z_][A-Za-z0-9_]*:-[A-Za-z0-9][^}]*\}' "$module" \
        | sed -E 's/^\$\{[A-Za-z_][A-Za-z0-9_]*:-//; s/\}$//' \
        | grep -E '^[A-Za-z0-9][A-Za-z0-9._/-]*:[A-Za-z0-9][A-Za-z0-9._-]*$' || true
}

# A module with no compose file under DOCKER_ROOT (a host package, or a stack
# that installs itself elsewhere) may declare <svc>_update to say what an
# update means for it.
_update_without_compose() {
    local svc="$1"
    local module="${SCRIPT_DIR}/lib/services/${svc}.sh"
    if [[ -f "$module" ]]; then
        # shellcheck disable=SC1090
        source "$module"
        if declare -f "${svc}_update" &>/dev/null; then
            "${svc}_update" || return 1
            _update_recheck "$svc"
            return 0
        fi
    fi
    log_warning "No compose file for ${svc}, skipping"
    return 0
}

_update_single_disabled() {
    local svc="$1"
    local dir="${DOCKER_ROOT}/${svc}"
    if [[ ! -f "${dir}/docker-compose.yml" ]]; then
        _update_without_compose "$svc"
        return $?
    fi

    log_info "Updating ${svc} images (keeping service disabled)..."

    # Nothing here may touch a container. A repair would regenerate the
    # compose file and start every container in it, undoing the disable
    # (gotcha #44), so when the module pins a newer image than the compose
    # file names, pull the module's images directly. Enable starts the compose
    # file as it stands; the first update after that regenerates it and finds
    # the new image already on disk.
    local want have stale="" images=()
    have=$(docker compose -f "${dir}/docker-compose.yml" config --images 2>/dev/null || true)
    while IFS= read -r want; do
        [[ -n "$want" ]] || continue
        images+=("$want")
        grep -qxF -- "$want" <<< "$have" || stale="yes"
    done < <(_module_images "$svc")

    if [[ -n "$stale" ]]; then
        local img
        for img in "${images[@]}"; do
            if ! update_run_governed "${svc} image pull" docker pull --quiet "$img"; then
                log_warning "${svc}: pull of ${img} failed"
                return 1
            fi
        done
        log_success "${svc}: pulled the module's pinned image(s); the next update after enable applies them"
    else
        if ! update_run_governed "${svc} image pull" \
            env COMPOSE_PARALLEL_LIMIT=1 docker compose -f "${dir}/docker-compose.yml" pull; then
            log_warning "${svc}: image pull failed"
            return 1
        fi
        log_success "${svc}: updated image(s); service remains disabled"
    fi
    _update_recheck "$svc"
    return 0
}

_update_single() {
    local svc="$1"
    local dir="${DOCKER_ROOT}/${svc}"
    if [[ ! -f "${dir}/docker-compose.yml" ]]; then
        _update_without_compose "$svc"
        return $?
    fi

    log_info "Updating ${svc}..."

    # A pin shipped in a CoreX release lands in the module file, while
    # `docker compose pull` reads the compose file on disk, which deploy wrote
    # when the service was installed. So an update after `corex update` pulled
    # the tag that was already here and reported success, and the new version
    # never arrived. Regenerate first when the two disagree; that is gotcha
    # #22's rule applied to the one command people run to get fixes.
    local want have stale=""
    have=$(docker compose -f "${dir}/docker-compose.yml" config --images 2>/dev/null || true)
    while IFS= read -r want; do
        [[ -n "$want" ]] || continue
        grep -qxF -- "$want" <<< "$have" || stale="yes"
    done < <(_module_images "$svc")
    if [[ -n "$stale" ]]; then
        log_info "${svc}: the compose file is older than the module, regenerating it"
        # A repair can recreate containers, so record the intent before it
        # starts. If power disappears, the boot reconciler knows exactly one
        # enabled service needs finishing.
        if ! update_mark_begin "$svc"; then
            log_warning "${svc}: could not persist update recovery state; refusing to recreate containers"
            return 1
        fi
        if ! update_run_governed "${svc} compose regeneration" _run_service_fn "$svc" "repair"; then
            log_warning "${svc}: could not regenerate the compose file"
            return 1
        fi
    fi

    # Record what each image resolves to now, so the report afterwards can say
    # which ones actually moved. The previous shortcut here compared one
    # digest and returned early on a match, using
    # `config --images | head -1`: a single image out of a stack. monitoring
    # ships five and ai ships three, so one current image was enough to skip
    # the entire stack, and it was always the same one (node-exporter, which
    # rarely changes). It also compared a RepoDigest against a per-platform
    # entry from `docker manifest inspect`, which are different digests by
    # construction, so the match it was gating on could not be trusted either
    # way. Let docker decide what needs fetching; it already skips layers it
    # has.
    local images before=""
    images=$(docker compose -f "${dir}/docker-compose.yml" config --images 2>/dev/null)
    local img
    while IFS= read -r img; do
        [[ -n "$img" ]] || continue
        before+="${img} $(docker image inspect --format '{{.Id}}' "$img" 2>/dev/null || echo none)"$'\n'
    done <<< "$images"

    # A failed pull must not be reported as an update. This ran without
    # checking, then ran `up -d` and logged success regardless, so a rate
    # limit, an expired tag or a dropped connection all looked identical to a
    # successful update.
    # Compose otherwise pulls several layers in parallel. One at a time is
    # slower but removes the extraction burst that caused this incident.
    if ! update_run_governed "${svc} image pull" \
        env COMPOSE_PARALLEL_LIMIT=1 docker compose -f "${dir}/docker-compose.yml" pull; then
        log_warning "${svc}: pull failed, containers left on their current images"
        # No container is changed by a pull. A marker can only predate it when
        # compose regeneration ran above and may have recreated the service;
        # keep that marker for reconciliation in that case.
        [[ -f "${COREX_UPDATE_STATE_DIR}/${svc}" ]] \
            && log_warning "${svc}: recovery marker retained because compose was regenerated"
        return 1
    fi

    # From here on a crash can leave replacement containers in Created or
    # Exited. The marker is removed only after Compose confirms the enabled
    # service (minus deliberately disabled components) is back up.
    if ! update_mark_begin "$svc"; then
        log_warning "${svc}: could not persist update recovery state; refusing to recreate containers"
        return 1
    fi
    if ! update_run_governed "${svc} container recreate" \
        compose_up_enabled "$svc" "${dir}/docker-compose.yml"; then
        log_warning "${svc}: pull succeeded but the containers did not come up"
        log_warning "${svc}: recovery marker retained for boot-time reconciliation"
        return 1
    fi
    update_mark_done "$svc"

    # Say what changed. An image whose tag has stopped moving upstream is
    # otherwise invisible: uptime-kuma sat ten months behind because
    # louislam/uptime-kuma:latest was frozen on the 1.x line while 2.x shipped
    # under a different tag, and every update run reported success.
    local changed=0 line old_id new_id
    while IFS= read -r line; do
        [[ -n "$line" ]] || continue
        img="${line%% *}"; old_id="${line##* }"
        new_id=$(docker image inspect --format '{{.Id}}' "$img" 2>/dev/null || echo none)
        if [[ "$old_id" != "$new_id" ]]; then
            log_success "  ${img}: updated"
            changed=$((changed + 1))
        fi
    done <<< "$before"

    if (( changed > 0 )); then
        log_success "${svc} updated (${changed} image(s) changed)."
    else
        log_info "${svc}: already current, no image changed."
    fi
    _update_recheck "$svc"
    return 0
}

# ── auto-update ───────────────────────────────────────────────────────────────

# The update policy a module declares. Undeclared is manual.
_service_update_policy() {
    local p
    p="$(sed -n 's/^SERVICE_UPDATE_POLICY="\([a-z-]*\)".*/\1/p' \
         "${SCRIPT_DIR}/lib/services/${1}.sh" 2>/dev/null | head -1)"
    echo "${p:-manual}"
}

# The cached update state for a service ("update", "stale-tag", "current"...).
# Reads the cache only, so the nightly run never waits on a registry.
_autoupdate_state() {
    python3 - "$1" "${SCRIPT_DIR}/agent" <<'PYEOF' 2>/dev/null || true
import sys
sys.path.insert(0, "/usr/local/lib/corex")
sys.path.insert(1, sys.argv[2])
try:
    import corex_updates as u
    print((u._read_cache().get("services", {}).get(sys.argv[1]) or {}).get("state", ""))
except Exception:
    pass
PYEOF
}

# One events.log line. A failed write never fails the run.
_autoupdate_event() {
    python3 - "$@" <<'PYEOF' >/dev/null 2>&1 || true
import sys
sys.path.insert(0, "/usr/local/lib/corex")
import corex_ledger as cl
svc, result, detail = sys.argv[1:4]
cl.event("update", svc, result, actor="schedule", detail=detail[:400])
PYEOF
    return 0
}

# One docker inspect over every container of a service, in the given format.
_autoupdate_inspect() {
    local ids
    ids="$(docker compose -f "$1" ps -aq 2>/dev/null)"
    [[ -n "$ids" ]] || return 0
    # shellcheck disable=SC2086
    docker inspect -f "$2" $ids 2>/dev/null
}

# "container-id|image-ref|image-id" for every container of a service.
_autoupdate_images() { _autoupdate_inspect "$1" '{{.Id}}|{{.Config.Image}}|{{.Image}}'; }

# "container-id restart-count" for every container of a service.
_autoupdate_restarts() { _autoupdate_inspect "$1" '{{.Id}} {{.RestartCount}}'; }

# Succeeds while the service is healthy and no container restarted since the
# baseline. A container that exited 0 is a one-shot (a migration), not a
# failure. On failure it prints "<container id or empty>|<reason>".
_autoupdate_healthy() {
    local svc="$1" compose="$2" baseline="$3" cid count st ec was
    if [[ "$(_run_service_fn "$svc" status 2>/dev/null | tail -1)" != "HEALTHY" ]]; then
        echo "|the service does not report HEALTHY"; return 1
    fi
    while read -r cid count st ec; do
        [[ -n "$cid" ]] || continue
        if [[ "$st" == "restarting" || ( "$st" != "running" && "$ec" != "0" ) ]]; then
            echo "${cid}|a container is ${st} (exit ${ec})"; return 1
        fi
        was="$(awk -v c="$cid" '$1==c{print $2}' <<< "$baseline")"
        if [[ -n "$was" && "$count" != "$was" ]]; then
            echo "${cid}|a container restarted"; return 1
        fi
    done < <(_autoupdate_inspect "$compose" '{{.Id}} {{.RestartCount}} {{.State.Status}} {{.State.ExitCode}}')
    return 0
}

cmd_auto_update() {
    local dry_run=false arg
    for arg in "$@"; do
        case "$arg" in
            --dry-run) dry_run=true ;;
            --help|-h) echo "Usage: corex manage auto-update [--dry-run]"; return 0 ;;
            *) echo "Unknown auto-update option: $arg" >&2; return 2 ;;
        esac
    done
    # shortcut: pins in the modules still move only with a CoreX update, so
    # this applies new images for the tags the compose file already names.
    local watch="${COREX_AUTOUPDATE_WATCH_S:-600}" poll="${COREX_AUTOUPDATE_POLL_S:-30}"
    local backup="${COREX_BACKUP_BIN:-/usr/local/bin/corex-backup.sh}"
    local bad=0 backup_state="" svc policy state compose

    log_step "Automatic updates"
    while IFS= read -r svc; do
        [[ -n "$svc" ]] || continue
        state_service_is_enabled "$svc" || continue
        policy="$(_service_update_policy "$svc")"
        [[ "$policy" == "auto" || "$policy" == "backup-first" ]] || continue
        state="$(_autoupdate_state "$svc")"
        # stale-tag means the tag stopped moving, so a pull would change nothing.
        [[ "$state" == "update" ]] || continue
        compose="${DOCKER_ROOT}/${svc}/docker-compose.yml"
        [[ -f "$compose" ]] || continue
        # Only a service that is healthy now: one asleep or already failing
        # would read as a broken update and be rolled back for nothing.
        if [[ "$(_run_service_fn "$svc" status 2>/dev/null | tail -1)" != "HEALTHY" ]]; then
            log_info "${svc}: not healthy before the update, left for a person"
            continue
        fi
        if [[ "$dry_run" == "true" ]]; then
            log_info "${svc}: would update (policy ${policy}, state ${state})"
            continue
        fi

        if [[ "$policy" == "backup-first" ]]; then
            # A whole backup run, because the backup script has no
            # per-service mode. Run once and reused for every service.
            if [[ -z "$backup_state" ]]; then
                backup_state=failed
                if [[ -x "$backup" ]] && (
                    export GOMAXPROCS=2 HOME=/var/lib/corex RESTIC_CACHE_DIR=/var/lib/corex/restic-cache
                    mkdir -p "$RESTIC_CACHE_DIR"
                    nice -n 19 ionice -c 3 "$backup" >/dev/null 2>&1
                ); then backup_state=ok; fi
            fi
            if [[ "$backup_state" != "ok" ]]; then
                log_warning "${svc}: backup failed, update skipped"
                _autoupdate_event "$svc" skipped "the backup before the update failed"
                continue
            fi
        fi

        local before; before="$(_autoupdate_images "$compose")"
        # The update may regenerate the compose file with new pins, so the
        # rollback needs the old one to put the old refs back.
        cp -p "$compose" "${compose}.pre-update"
        if ! _update_single "$svc"; then
            log_warning "${svc}: update did not complete, rolling back"
            if _autoupdate_rollback "$svc" "$compose" "$before"; then
                _autoupdate_event "$svc" failed "the update command failed; previous images restored"
            else
                _autoupdate_event "$svc" rollback-failed "the update command failed and the previous images could not all be restored"
            fi
            bad=1; continue
        fi

        local baseline reason="" waited=0 fail_cid=""
        baseline="$(_autoupdate_restarts "$compose")"
        # A crash or a restart fails at once. Not yet HEALTHY is allowed while
        # the service starts, and fails only if it is still so when the watch ends.
        while :; do
            if reason="$(_autoupdate_healthy "$svc" "$compose" "$baseline")"; then
                reason=""
            elif [[ -n "${reason%%|*}" ]]; then
                break
            fi
            (( waited >= watch )) && break
            sleep "$poll"; waited=$(( waited + poll ))
        done
        if [[ -z "$reason" ]]; then
            log_success "${svc}: updated and healthy after ${watch}s"
            _autoupdate_event "$svc" ok "healthy for ${watch}s after the update"
            rm -f "${compose}.pre-update"
            continue
        fi
        fail_cid="${reason%%|*}"; reason="${reason#*|}"
        log_warning "${svc}: ${reason}, rolling back"
        local logs=""
        [[ -n "$fail_cid" ]] && logs="$(docker logs --tail 20 "$fail_cid" 2>&1)"
        [[ -z "$logs" ]] || echo "$logs"
        if _autoupdate_rollback "$svc" "$compose" "$before"; then
            _autoupdate_event "$svc" rolled-back "${reason}. ${logs//$'\n'/ | }"
        else
            _autoupdate_event "$svc" rollback-failed "${reason}, and the previous images could not all be restored. ${logs//$'\n'/ | }"
        fi
        bad=1
    done < <(state_list_installed)
    return "$bad"
}

# Put back the previous compose file and each container's previous image under
# its tag, then recreate. Fails when any image or the recreate could not be restored.
_autoupdate_rollback() {
    local svc="$1" compose="$2" before="$3" cid ref id rc=0
    [[ -f "${compose}.pre-update" ]] && mv -f "${compose}.pre-update" "$compose"
    while IFS='|' read -r cid ref id; do
        [[ -n "$ref" && -n "$id" ]] || continue
        if ! docker tag "$id" "$ref" 2>/dev/null; then
            log_warning "${svc}: the previous image for ${ref} is gone, it cannot be restored"
            rc=1
        fi
    done <<< "$before"
    if ! compose_up_enabled "$svc" "$compose" --force-recreate >/dev/null 2>&1; then
        log_warning "${svc}: could not recreate the containers after the rollback"
        rc=1
    fi
    return "$rc"
}

# ── storage ───────────────────────────────────────────────────────────────────

cmd_storage() {
    echo ""
    echo -e "${CYAN}${BOLD}CoreX Storage Report${NC}"
    echo "─────────────────────────────────────────────────────────"
    echo ""

    # OS disk
    local os_total os_used os_pct
    os_total=$(df -BG / | awk 'NR==2{print $2}')
    os_used=$(df -BG / | awk 'NR==2{print $3}')
    os_pct=$(df / | awk 'NR==2{print $5}')
    echo -e "  ${BOLD}OS Disk (/):${NC} ${os_used} used / ${os_total} (${os_pct})"

    if [[ -d /var/lib/docker ]]; then
        local docker_size
        docker_size=$(du -sh /var/lib/docker 2>/dev/null | awk '{print $1}')
        echo "    /var/lib/docker: ${docker_size} (images + build cache + logs)"
    fi
    echo ""

    # External SSD
    if [[ -d "${MOUNT_POOL}" ]]; then
        local ssd_total ssd_used ssd_pct
        ssd_total=$(df -BG "${MOUNT_POOL}" | awk 'NR==2{print $2}')
        ssd_used=$(df -BG "${MOUNT_POOL}" | awk 'NR==2{print $3}')
        ssd_pct=$(df "${MOUNT_POOL}" | awk 'NR==2{print $5}')
        echo -e "  ${BOLD}External SSD (${MOUNT_POOL}):${NC} ${ssd_used} used / ${ssd_total} (${ssd_pct})"
        echo ""
        echo -e "  ${BOLD}Service Data:${NC}"
        if [[ -d "${DATA_ROOT}" ]]; then
            local dir name size
            while IFS= read -r dir; do
                name=$(basename "$dir")
                size=$(du -sh "$dir" 2>/dev/null | awk '{print $1}')
                printf "    %-30s %s\n" "$name" "$size"
            done < <(find "${DATA_ROOT}" -mindepth 1 -maxdepth 1 -type d | sort)
        fi
        echo ""
    fi

    # Docker system usage
    echo -e "  ${BOLD}Docker Usage:${NC}"
    docker system df 2>/dev/null || echo "  (docker not available)"
    echo ""
    echo -e "  Run ${CYAN}corex manage cleanup --dry-run${NC} to preview freeable space."
}

# ── disk ──────────────────────────────────────────────────────────────────────

# Everything about which physical disk holds what, and making a swap survivable.
# The library carries the reasoning; this is the dispatch and the help.
cmd_disk() {
    source "${SCRIPT_DIR}/lib/disks.sh"
    local sub="${1:-list}"
    shift || true
    case "$sub" in
        list)    disks_list ;;
        check)   disks_check ;;
        adopt)   check_root; disks_adopt "${1:-}" ;;
        relabel) check_root; disks_relabel ;;
        guard)   check_root; disks_guard_docker ;;
        fast|fast-status) disks_fast_status ;;
        shared-plan) disks_shared_plan ;;
        fast-tier)   disks_fast_tier ;;
        fast-commit) disks_fast_commit ;;
        *)
            echo "Usage: corex manage disk <list|check|adopt|relabel|guard|shared-plan|fast-tier>"
            echo ""
            echo "  list     every disk, what it holds, and what CoreX uses it for"
            echo "  check    whether a disk swap would come back on its own"
            echo "  adopt    erase a NEW disk and label it as a CoreX data disk"
            echo "  relabel  put the labels on the disks already in use, and"
            echo "           switch fstab from UUID to label so a swap works"
            echo "  guard    stop Docker starting when the data disk is absent"
            echo "  shared-plan  inspect the legacy Time Machine/data layout and"
            echo "               print the checks required before recreating it"
            echo ""
            echo "  fast         where the databases are reading from"
            echo "  fast-tier    move the databases onto the internal NVMe"
            echo "  fast-commit  delete the kept originals, once you are satisfied"
            return 1
            ;;
    esac
}

# ── cleanup ───────────────────────────────────────────────────────────────────

# Ask corex_metrics for what the cleanup policy will actually remove. It owns
# the age limits and this function applies them, so the numbers cannot drift
# the way the dashboard's number drifted from this command's behaviour.
# Prints six space separated integers, or nothing if it cannot be asked.
_cleanup_eligible() {
    local lib="/usr/local/lib/corex"
    [[ -f "${lib}/corex_metrics.py" ]] || return 1
    python3 - "$lib" <<'PYEOF' 2>/dev/null || return 1
import sys
sys.path.insert(0, sys.argv[1])
import corex_metrics as m
p = m.docker_purgeable()
print(p["images_b"], p["cache_b"], p["cache_held_b"], p["total_b"],
      "" if p["next_due_h"] is None else p["next_due_h"])
PYEOF
}

_human() { numfmt --to=iec-i --suffix=B --format="%.1f" "${1:-0}" 2>/dev/null || echo "${1:-0} B"; }

# "Total reclaimed space: 848.3MB" is the only honest answer to what a prune
# did. df deltas move with everything else happening on the box.
_reclaimed_from() {
    echo "$1" | grep -oE "Total(:| reclaimed space:)[[:space:]]*[0-9.]+[[:space:]]*[KMGT]?i?B" \
        | grep -oE "[0-9.]+[[:space:]]*[KMGT]?i?B" | tail -1
}

cmd_cleanup() {
    local dry_run=false docker_only=false arg
    for arg in "$@"; do
        case "$arg" in
            --dry-run) dry_run=true ;;
            --docker-only) docker_only=true ;;
            --help|-h)
                echo "Usage: corex manage cleanup [--dry-run] [--docker-only]"
                echo "  --dry-run      Preview without deleting anything"
                echo "  --docker-only Clean Docker images, build cache and unused networks only"
                return 0 ;;
            *) echo "Unknown cleanup option: $arg" >&2; return 2 ;;
        esac
    done

    echo ""
    if [[ "$dry_run" == "true" ]]; then
        echo -e "${CYAN}${BOLD}CoreX Cleanup, preview only${NC}"
    else
        echo -e "${CYAN}${BOLD}CoreX Cleanup${NC}"
    fi
    echo "─────────────────────────────────────────────────────────"
    echo ""
    echo "  Removes images no container references at all, and build cache older"
    echo "  than 3 days. Never volumes: that would destroy live data."
    echo ""

    # What the policy will take, before taking it. The distinction that
    # matters is between "nothing is unused" and "everything unused is too
    # new", because the second looks identical from the outside and is the
    # reason this command used to report success while freeing nothing.
    local img_b cache_b cache_held total_b due
    if read -r img_b cache_b cache_held total_b due < <(_cleanup_eligible); then
        echo -e "  ${BOLD}Eligible now:${NC} $(_human "$total_b")"
        echo "    images       $(_human "$img_b")"
        echo "    build cache  $(_human "$cache_b")"
        if [[ "${cache_held:-0}" -gt 0 ]]; then
            echo -e "  ${BOLD}Held back:${NC} $(_human "$cache_held") of build cache, newer than 3 days"
            [[ -n "$due" ]] && echo "    the oldest of it becomes eligible in ${due} hours"
        fi
    else
        echo "  (could not measure what is eligible; the cleanup below still reports what it removed)"
    fi
    echo ""

    if [[ "$docker_only" != "true" ]]; then
        echo -e "  ${BOLD}systemd journal:${NC} $(journalctl --disk-usage 2>/dev/null \
            | grep -oE '[0-9.]+[GMK]' | head -1 || echo 'n/a')"
        echo -e "  ${BOLD}apt cache:${NC} $(du -sh /var/cache/apt/archives 2>/dev/null \
            | cut -f1 || echo 'n/a')"
        echo ""
    fi

    if [[ "$dry_run" == "true" ]]; then
        echo "  Nothing was changed. Run without --dry-run to apply."
        return 0
    fi

    # Every step reports its own outcome and its own failure. Previously all
    # of these were `|| true` with stderr discarded, so a prune that rejected
    # a flag outright looked exactly like a prune that had nothing to do, and
    # the scheduled task recorded rc=0 either way.
    local failures=0 out rc freed

    echo -e "  ${BOLD}Removing images no container references...${NC}"
    # -a, not the default: without it only dangling images go, while every
    # figure the dashboard and `docker system df` report counts every unused
    # image, so the button promised bytes this command would not touch.
    #
    # And no `--filter until=`, which was measured doing the opposite of its
    # intent. With the containerd image store an unused 212-day-old image was
    # absent from `docker image ls --filter until=168h`, so the filtered prune
    # reclaimed 0B where the unfiltered one reclaimed 771MB. The safety it was
    # meant to add is already in -a: an image any container references,
    # stopped ones included, is never touched, so a disabled service keeps its
    # image and only a removed one loses it.
    out=$(docker image prune -a --force 2>&1); rc=$?
    freed=$(_reclaimed_from "$out")
    if [[ $rc -ne 0 ]]; then
        log_warning "    image prune failed: $(echo "$out" | tail -1)"
        failures=$((failures + 1))
    else
        # Docker's own "Total reclaimed space" under-reports on the containerd
        # image store: removing an image whose layers are shared with one that
        # stays is counted as 0B, and it printed exactly that while deleting an
        # image and taking 320MB off the total. It is shown because it is
        # Docker's answer, but the measured figure at the end is the one to
        # read.
        echo "    docker reports ${freed:-0B} removed"
    fi

    echo -e "  ${BOLD}Pruning build cache...${NC}"
    # --reserved-space, not --keep-storage. Docker 29 routes `builder prune`
    # to buildx, which renamed the flag; the old name still parses but prints
    # a deprecation warning, and the older `--dry-run` this command used to
    # pass in preview mode is not a buildx flag at all, so the preview
    # silently reported nothing for the largest category on the box.
    #
    # No `--filter until=`. Gotcha #50 removed that filter from the image
    # prune for taking nothing, and left it here, where it does the same:
    # measured on Docker 29.8.0, `--filter until=72h` removed 0B twice while
    # the unfiltered prune removed 8.477GB and gave the root filesystem 8GB
    # back. So the cache grew without bound and the button that offered to
    # clear it delivered none of it, which is the whole of gotcha #50 again.
    #
    # Taking all of it is the right policy anyway. Build cache is regenerable
    # by definition; the cost of removing it is one slower build, and this box
    # builds one image. An age limit only made sense while the filter worked.
    out=$(docker builder prune --reserved-space 0 --force 2>&1); rc=$?
    freed=$(_reclaimed_from "$out")
    if [[ $rc -ne 0 ]]; then
        log_warning "    build cache prune failed: $(echo "$out" | tail -1)"
        failures=$((failures + 1))
    else
        echo "    docker reports ${freed:-0B} removed"
    fi

    # Unused networks accumulate as services are added and removed. Volumes
    # are deliberately never pruned: that would destroy live service data.
    echo -e "  ${BOLD}Removing unused Docker networks...${NC}"
    out=$(docker network prune --force 2>&1) || { failures=$((failures + 1)); log_warning "    network prune failed"; }

    if [[ "$docker_only" != "true" ]]; then
        echo -e "  ${BOLD}Vacuuming systemd journal (keep 30d, cap 500M)...${NC}"
        journalctl --vacuum-time=30d &>/dev/null || { failures=$((failures + 1)); log_warning "    journal vacuum failed"; }
        journalctl --vacuum-size=500M &>/dev/null || { failures=$((failures + 1)); log_warning "    journal cap failed"; }

        echo -e "  ${BOLD}Clearing apt cache...${NC}"
        apt-get clean 2>/dev/null || { failures=$((failures + 1)); log_warning "    apt-get clean failed"; }

        echo -e "  ${BOLD}Removing rotated logs older than 30 days...${NC}"
        find /var/log -type f -name '*.gz' -mtime +30 -delete 2>/dev/null || true
        find /var/log -type f -regex '.*\.[0-9]+$' -mtime +30 -delete 2>/dev/null || true

        echo -e "  ${BOLD}Cleaning old CoreX temp files...${NC}"
        find /tmp -name "corex-*" -mtime +1 -delete 2>/dev/null || true
    fi

    # What is left over, measured the same way as before the run, so the two
    # numbers are comparable.
    # Measured the same way as before the run, so the two are comparable, and
    # so the headline number does not depend on Docker's own accounting.
    echo ""
    local after_total delta
    if read -r _ _ _ after_total _ < <(_cleanup_eligible); then
        delta=$(( ${total_b:-0} - ${after_total:-0} ))
        [[ $delta -lt 0 ]] && delta=0
        echo -e "  ${BOLD}Reclaimed:${NC} $(_human "$delta")"
        echo -e "  ${BOLD}Still eligible:${NC} $(_human "$after_total")"
    fi
    echo ""
    # Packages are never removed here: removing one is a dpkg transaction,
    # and a box that thermal trips part way through one is gotcha #18. So
    # this only says whether there is anything to remove, and printed a
    # warning on every run whether or not there was.
    local removable
    removable="$(apt-get -s autoremove 2>/dev/null | grep -c '^Remv ')" || true
    if [[ "${removable:-0}" -gt 0 ]]; then
        log_info "${removable} package(s) apt no longer needs, kept on purpose."
        echo "    Remove them by hand when the machine is cool: sudo apt-get autoremove --purge"
    fi

    if [[ $failures -gt 0 ]]; then
        log_warning "Cleanup finished with ${failures} failed step(s)."
        return 1
    fi
    log_success "Cleanup complete."
}

# ── repair (doctor) ───────────────────────────────────────────────────────────

cmd_repair() {
    local svc="${1:-}"
    if [[ -z "$svc" ]]; then
        # Repair all unhealthy installed services
        local repaired=0 failed=0
        local sv
        while IFS= read -r sv; do
            [[ -z "$sv" ]] && continue
            local module="${SCRIPT_DIR}/lib/services/${sv}.sh"
            [[ -f "$module" ]] || continue
            # shellcheck disable=SC1090
            source "$module"
            # A deliberately disabled service is not a fault to fix. Without
            # this check, disabling one stopped it and the next doctor run
            # started it straight back up.
            if ! state_service_is_enabled "$sv"; then
                log_info "${sv}: disabled, leaving it stopped"
                continue
            fi
            local status_fn="${sv}_status"
            declare -f "$status_fn" &>/dev/null || continue
            local status
            status=$("$status_fn")
            if [[ "$status" != "HEALTHY" ]]; then
                log_step "Repairing ${sv} (status: ${status})..."
                if _run_service_fn "$sv" "repair"; then
                    ((repaired++))
                else
                    ((failed++))
                    log_warning "${sv} repair failed, leaving it as it was"
                fi
            fi
        done < <(state_list_installed)
        if (( failed > 0 )); then
            log_warning "Repaired ${repaired}, could not repair ${failed}. Look above for why."
        elif (( repaired == 0 )); then
            log_success "All services are healthy."
        else
            log_success "Repaired ${repaired} service(s)."
        fi
    else
        log_step "Repairing ${svc}..."
        # The module's exit status decides what is printed. Announcing success
        # unconditionally is how a dashboard rebuild that failed its own tests
        # reported "dashboard repaired" while the previous image carried on
        # running: exactly the fault the module takes care to return 1 for.
        if _run_service_fn "$svc" "repair"; then
            log_success "${svc} repaired."
        else
            log_error "${svc} repair failed. It is still running whatever it was running before."
        fi
    fi
}

# ── replace ───────────────────────────────────────────────────────────────────

cmd_replace() {
    local old_svc="${1:-}" new_svc="${2:-}"
    [[ -z "$old_svc" || -z "$new_svc" ]] && {
        echo "Usage: corex-manage replace <old-service> <new-service>"
        exit 1
    }
    log_step "Replacing ${old_svc} with ${new_svc}..."
    cmd_remove "$old_svc"
    cmd_add "$new_svc"
}

# ── doctor (health check all) ─────────────────────────────────────────────────

cmd_doctor() {
    cmd_status
    cmd_health
    source "${SCRIPT_DIR}/lib/security.sh"
    security_check || true
    echo -e "${CYAN}Running auto-repair on unhealthy services...${NC}"
    cmd_repair
}

# ── health (hardware) ─────────────────────────────────────────────────────────
# Service health was already covered; this covers the HOST. A mini server dies
# of physical causes — heat, a failing SSD, an unclean shutdown that broke dpkg
# — and none of those show up in "is the container running?".

_health_read_temp() {
    local t=""
    if command -v sensors &>/dev/null; then
        t=$(sensors -u 2>/dev/null \
            | awk '/^(Tctl|Tdie|Package id 0):/{getline; print $2; exit}')
    fi
    if [[ -z "$t" ]]; then
        local best=0 v
        for z in /sys/class/thermal/thermal_zone*/temp; do
            [[ -r "$z" ]] || continue
            v=$(( $(cat "$z" 2>/dev/null || echo 0) / 1000 ))
            (( v > best )) && best=$v
        done
        (( best > 0 )) && t=$best
    fi
    [[ -z "$t" ]] && { echo ""; return 1; }
    printf '%.0f' "$t" 2>/dev/null || echo ""
}

cmd_health() {
    echo ""
    echo -e "${CYAN}${BOLD}Host Hardware Health${NC}"
    echo "─────────────────────────────────────────────────────────"
    echo ""

    # ── CPU temperature ──────────────────────────────────────────────────────
    local temp
    temp=$(_health_read_temp)
    if [[ -z "$temp" ]]; then
        log_warning "No temperature sensor readable — install lm-sensors and run sensors-detect"
    else
        local verdict="${GREEN}OK${NC}"
        if   (( temp >= 95 )); then verdict="${RED}CRITICAL — thermal trip imminent${NC}"
        elif (( temp >= 90 )); then verdict="${RED}TOO HOT — clean the heatsink${NC}"
        elif (( temp >= 80 )); then verdict="${YELLOW}HOT${NC}"
        fi
        echo -e "  ${BOLD}CPU temperature:${NC} ${temp}°C — ${verdict}"
        if (( temp >= 90 )); then
            echo "    A sustained 90°C+ means cooling cannot keep up. The CPU will"
            echo "    eventually THERMTRIP: an instant power cut with no warning,"
            echo "    which risks database and dpkg corruption."
        fi
    fi

    # ── Thermal guardian ─────────────────────────────────────────────────────
    if systemctl is-active --quiet corex-thermal.timer 2>/dev/null; then
        local shed_n=0
        [[ -r /var/lib/corex/thermal-shed.list ]] && \
            shed_n=$(grep -c . /var/lib/corex/thermal-shed.list 2>/dev/null) \
                || shed_n=0
        if (( shed_n > 0 )); then
            log_warning "Thermal guardian has shed ${shed_n} container(s) to stay cool"
            sed 's/^/      /' /var/lib/corex/thermal-shed.list 2>/dev/null | head -8
            echo "      They restart automatically once temperature drops."
        else
            echo -e "  ${BOLD}Thermal guardian:${NC} active, nothing shed"
        fi
    else
        log_warning "Thermal guardian NOT running — no protection against overheating"
    fi

    # ── Resource watchdog ────────────────────────────────────────────────────
    # Reported separately from the guardian: the guardian acts on heat, the
    # watchdog tells you about heat, RAM, disk and container faults. A silent
    # phone means one of two very different things and this says which.
    if [[ -r "${SCRIPT_DIR}/lib/watchdog.sh" ]]; then
        source "${SCRIPT_DIR}/lib/watchdog.sh"
        case "$(watchdog_status)" in
            ACTIVE)
                local wd_down
                wd_down=$(grep -c ' DOWN: ' /var/log/corex-watchdog.log 2>/dev/null) || wd_down=0
                echo -e "  ${BOLD}Resource watchdog:${NC} active, ${wd_down} finding(s) logged"
                ;;
            DISABLED)     log_warning "Resource watchdog disabled in /etc/corex/watchdog.conf" ;;
            UNREGISTERED) log_warning "Resource watchdog has no Kuma monitors. Run: corex manage watchdog setup" ;;
            *)            log_warning "Resource watchdog NOT running: you will not be told about RAM, disk or crash-loop faults" ;;
        esac
    fi

    # ── Previous shutdown ────────────────────────────────────────────────────
    echo -en "  ${BOLD}Last shutdown:${NC} "
    local markers
    markers=$(journalctl -b -1 --no-pager 2>/dev/null \
        | grep -cE "systemd-shutdown|Reached target Shutdown|Powering off") \
        || markers=0
    if [[ "$markers" == "0" ]]; then
        echo -e "${RED}UNCLEAN${NC} (power loss, thermal trip, or hang)"
        # The useful sample is the last one recorded BEFORE the current boot.
        # Simply tailing the log prints a reading from the running system, which
        # would be labelled as pre-crash evidence while actually describing now.
        local boot_ts pre_sample
        boot_ts=$(date -d "$(uptime -s)" +%Y-%m-%dT%H:%M:%S 2>/dev/null)
        if [[ -n "$boot_ts" ]]; then
            # grep -a is load-bearing, and it matters on the pipe just as it
            # does on the file: an unclean shutdown leaves a run of NUL bytes
            # in the log, awk passes them straight through, and grep then calls
            # the stream binary and stops there. Without it this printed a
            # sample from before an OLDER crash as the pre-crash evidence.
            pre_sample=$(awk -v b="$boot_ts" '$1 < b' \
                /mnt/corex-data/blackbox.log 2>/dev/null | grep -aE 'temp=' | tail -1)
        fi
        if [[ -n "${pre_sample:-}" ]]; then
            echo "      Last health sample before it died:"
            echo "        ${pre_sample}"
        else
            echo "      No pre-crash sample recorded — the blackbox was not"
            echo "      running during that boot. Samples begin from this boot on."
        fi
    else
        echo -e "${GREEN}clean${NC}"
    fi

    # ── dpkg integrity ───────────────────────────────────────────────────────
    local unconf
    unconf=$(awk '/^Status: install ok unpacked/{c++} END{print c+0}' \
        /var/lib/dpkg/status 2>/dev/null)
    if (( unconf > 0 )); then
        log_warning "dpkg: ${unconf} package(s) unpacked but NOT configured"
        echo "      An apt run was interrupted. Repair with: dpkg --configure -a"
    else
        echo -e "  ${BOLD}dpkg integrity:${NC} ${GREEN}clean${NC}"
    fi

    # ── Disk health ──────────────────────────────────────────────────────────
    if command -v smartctl &>/dev/null; then
        local d h
        while read -r d; do
            [[ -b "/dev/$d" ]] || continue
            h=$(smartctl -H "/dev/$d" 2>/dev/null \
                | grep -iE "overall-health|SMART Health Status" | awk -F: '{print $2}' | xargs)
            [[ -z "$h" ]] && h=$(smartctl -H -d sat "/dev/$d" 2>/dev/null \
                | grep -iE "overall-health" | awk -F: '{print $2}' | xargs)
            [[ -z "$h" ]] && h="not reported (USB bridge may not pass SMART through)"
            echo -e "  ${BOLD}/dev/${d}:${NC} ${h}"
        done < <(lsblk -dno NAME,TYPE 2>/dev/null | awk '$2=="disk"{print $1}')
    else
        log_warning "smartmontools not installed — no disk health visibility"
    fi

    # ── Memory pressure ──────────────────────────────────────────────────────
    local swap_used
    swap_used=$(free -m | awk '/^Swap:/{print $3}')
    if [[ -n "$swap_used" ]] && (( swap_used > 512 )); then
        log_warning "Swap in use: ${swap_used}MB — memory pressure may be throttling I/O"
    fi

    # ── Auto-updates status ──────────────────────────────────────────────────
    if systemctl is-enabled apt-daily.timer 2>/dev/null | grep -q "masked" || \
       systemctl is-enabled apt-daily-upgrade.timer 2>/dev/null | grep -q "masked"; then
        log_warning "Automatic updates DISABLED: apt-daily.timer is masked (/dev/null)"
        echo "      Fix with: sudo corex manage security apply"
    elif ! systemctl is-active --quiet apt-daily-upgrade.timer 2>/dev/null; then
        log_warning "Automatic updates: apt-daily-upgrade.timer is not active"
    fi
    echo ""
}

# ── security ──────────────────────────────────────────────────────────────────
# Audits host hardening (firewall, SSH, fail2ban, apt timers) or applies it.

cmd_security() {
    source "${SCRIPT_DIR}/lib/security.sh"
    local sub="${1:-check}"
    case "$sub" in
        check|audit)
            security_check
            ;;
        apply|harden)
            security_apply
            ;;
        *)
            echo "Usage: sudo corex manage security [check|apply]"
            return 1
            ;;
    esac
}

# ── mail-setup ────────────────────────────────────────────────────────────────
# Configures Nextcloud's outbound SMTP.
#
# Nextcloud silently cannot send password resets, share notifications or
# activity digests until this is set, and its own setup check only says the
# config is "not set or verified" without explaining the consequence.
#
# This deliberately configures a RELAY rather than direct delivery: most
# residential ISPs block port 25 in both directions and reverse DNS cannot be
# set on a residential IP, so direct delivery is refused or spam-filed by every
# major provider. Submission (587) is normally open, which is why relaying
# through an authenticated provider works where self-hosting does not.

cmd_mail_setup() {
    echo ""
    echo -e "${CYAN}${BOLD}Nextcloud Outbound Mail Setup${NC}"
    echo "─────────────────────────────────────────────────────────"
    echo ""

    container_running "nextcloud" || {
        log_warning "Nextcloud is not running — start it first."
        return 1
    }

    # Values may come from the environment (scriptable) or be prompted for.
    local host="${NC_SMTP_HOST:-}" port="${NC_SMTP_PORT:-587}"
    local user="${NC_SMTP_USER:-}" pass="${NC_SMTP_PASS:-}"
    local from="${NC_MAIL_FROM:-}" secure="${NC_SMTP_SECURE:-}"

    if [[ -z "$host" || -z "$user" || -z "$pass" ]]; then
        if [[ ! -t 0 ]]; then
            log_warning "Missing settings and no terminal to prompt on."
            echo "    Set NC_SMTP_HOST, NC_SMTP_USER and NC_SMTP_PASS, e.g.:"
            echo "      sudo NC_SMTP_HOST=smtp.gmail.com \\"
            echo "           NC_SMTP_USER=you@gmail.com \\"
            echo "           NC_SMTP_PASS='abcd efgh ijkl mnop' \\"
            echo "           bash corex-manage.sh mail-setup"
            return 1
        fi
        echo "  Common providers:"
        echo "    Gmail    smtp.gmail.com:587  (requires an App Password, not"
        echo "             your account password — myaccount.google.com/apppasswords)"
        echo "    Brevo    smtp-relay.brevo.com:587"
        echo "    Fastmail smtp.fastmail.com:587"
        echo ""
        [[ -z "$host" ]] && read -r -p "  SMTP host [smtp.gmail.com]: " host
        host="${host:-smtp.gmail.com}"
        [[ -z "$user" ]] && read -r -p "  SMTP username (full email): " user
        if [[ -z "$pass" ]]; then
            read -r -s -p "  SMTP password / app password: " pass
            echo ""
        fi
    fi
    from="${from:-$user}"

    # Derive the encryption mode from the port unless explicitly set. Getting
    # this wrong is the most common cause of "Email could not be sent": 587 is
    # submission with STARTTLS (tls) and 465 is implicit TLS (ssl). Using ssl
    # on 587 fails during the handshake, and the resulting Nextcloud error
    # names neither the port nor the mode.
    if [[ -z "$secure" ]]; then
        case "$port" in
            465) secure="ssl" ;;
            587|25) secure="tls" ;;
            *)   secure="tls" ;;
        esac
    fi

    [[ -n "$host" && -n "$user" && -n "$pass" ]] || {
        log_warning "Host, username and password are all required."
        return 1
    }

    # Split the From address; Nextcloud stores local part and domain apart.
    local from_local="${from%@*}" from_domain="${from#*@}"

    local _o=(docker exec -u www-data nextcloud php occ)
    log_step "Applying SMTP settings..."
    "${_o[@]}" config:system:set mail_smtpmode     --value smtp        >/dev/null
    "${_o[@]}" config:system:set mail_sendmailmode --value smtp        >/dev/null
    "${_o[@]}" config:system:set mail_smtphost     --value "$host"     >/dev/null
    "${_o[@]}" config:system:set mail_smtpport     --value "$port"     >/dev/null
    "${_o[@]}" config:system:set mail_smtpsecure   --value "$secure"   >/dev/null
    "${_o[@]}" config:system:set mail_smtpauth     --value 1 --type=integer >/dev/null
    "${_o[@]}" config:system:set mail_smtpname     --value "$user"     >/dev/null
    "${_o[@]}" config:system:set mail_smtppassword --value "$pass"     >/dev/null
    "${_o[@]}" config:system:set mail_from_address --value "$from_local"  >/dev/null
    "${_o[@]}" config:system:set mail_domain       --value "$from_domain" >/dev/null

    echo ""
    echo -e "  ${BOLD}Configured:${NC}"
    printf '    %-16s %s\n' "host"   "$host:$port ($secure)"
    printf '    %-16s %s\n' "username" "$user"
    printf '    %-16s %s\n' "from"   "${from_local}@${from_domain}"
    printf '    %-16s %s\n' "password" "(stored in Nextcloud config.php)"
    echo ""

    # Verify the port is actually reachable before blaming credentials — many
    # ISPs block 25, and some block 465, while 587 is usually permitted.
    log_step "Checking the SMTP port is reachable from this host..."
    if timeout 8 bash -c "cat < /dev/null > /dev/tcp/${host}/${port}" 2>/dev/null; then
        log_success "${host}:${port} is reachable"
    else
        log_warning "${host}:${port} is NOT reachable from this server."
        echo "    Outbound port ${port} appears blocked. Port 25 is blocked by most"
        echo "    residential ISPs; 587 usually works. Mail will fail until this does."
    fi

    echo ""
    log_success "Nextcloud mail configured."
    echo "    Send a test from: Settings → Administration → Basic settings → Send email"
    echo "    Or from the CLI:  docker exec -u www-data nextcloud php occ mail:test <you@example.com>"
}

# ── os-upgrade ────────────────────────────────────────────────────────────────
# A supervised OS package upgrade that REFUSES to start when conditions make an
# interrupted dpkg transaction likely. Kernel/libc/systemd are excluded from
# unattended runs (see lib/security.sh), so this is where they get applied —
# deliberately, with the preconditions actually checked.

cmd_os_upgrade() {
    local force=false
    [[ "${1:-}" == "--force" ]] && force=true

    echo ""
    echo -e "${CYAN}${BOLD}CoreX Supervised OS Upgrade${NC}"
    echo "─────────────────────────────────────────────────────────"
    echo ""

    local blocked=false

    # ── Gate 1: thermal headroom ─────────────────────────────────────────────
    local temp
    temp=$(_health_read_temp)
    if [[ -n "$temp" ]]; then
        echo -e "  CPU temperature: ${temp}°C"
        if (( temp >= 85 )); then
            log_warning "BLOCKED: ${temp}°C is too hot to start a dpkg transaction."
            echo "    An upgrade raises CPU load further. If the box thermal-trips"
            echo "    mid-transaction you can be left with an unbootable system."
            echo "    Cool it first (clean the heatsink, or reduce container load)."
            blocked=true
        fi
    else
        log_warning "No temperature sensor — cannot verify thermal headroom"
    fi

    # ── Gate 2: dpkg must be clean before adding more work ───────────────────
    local unconf
    unconf=$(awk '/^Status: install ok unpacked/{c++} END{print c+0}' \
        /var/lib/dpkg/status 2>/dev/null)
    if (( unconf > 0 )); then
        log_warning "dpkg has ${unconf} unconfigured package(s) — repairing first"
        dpkg --configure -a || log_warning "Repair incomplete"
        unconf=$(awk '/^Status: install ok unpacked/{c++} END{print c+0}' \
            /var/lib/dpkg/status 2>/dev/null)
        (( unconf > 0 )) && { log_warning "BLOCKED: dpkg still broken"; blocked=true; }
    fi

    # ── Gate 3: enough uptime to trust the box ───────────────────────────────
    local up_s
    up_s=$(cut -d. -f1 /proc/uptime 2>/dev/null || echo 0)
    if (( up_s < 900 )); then
        log_warning "Uptime is only $(( up_s / 60 ))m. On a box with a history of"
        echo "    crashing, 15+ minutes of stability is a reasonable bar before"
        echo "    starting a kernel or libc upgrade."
        blocked=true
    fi

    if [[ "$blocked" == "true" && "$force" != "true" ]]; then
        echo ""
        log_warning "Upgrade NOT started. Fix the above, or re-run with --force"
        echo "    if you have console access and accept the risk."
        return 1
    fi
    [[ "$blocked" == "true" ]] && log_warning "Proceeding anyway (--force given)"

    echo ""
    log_step "Updating package lists..."
    apt-get update -qq || log_warning "apt-get update reported problems"

    local pending
    pending=$(apt list --upgradable 2>/dev/null | grep -c upgradable) || pending=0
    echo "  Pending: ${pending} package(s)"
    echo ""
    # --with-new-pkgs because a kernel update is a new package: linux-generic
    # moves to depend on a new linux-image-<version>, and plain `upgrade` keeps
    # it back forever. This command is the only path that installs kernels
    # (gotcha #18), so without it no kernel update would ever arrive. It still
    # never removes a package.
    log_step "Upgrading (MinimalSteps so an interruption leaves less broken)..."
    DEBIAN_FRONTEND=noninteractive apt-get -y \
        -o Dpkg::Options::=--force-confdef \
        -o Dpkg::Options::=--force-confold \
        --with-new-pkgs \
        upgrade || log_warning "Upgrade reported problems — checking dpkg state"

    # Always reconcile afterwards, whether or not the upgrade claimed success.
    dpkg --configure -a 2>/dev/null || true

    echo ""
    if [[ -f /var/run/reboot-required ]]; then
        log_warning "Reboot required to activate the new kernel."
        echo "    Restart deliberately, when you can watch it come back up:"
        echo "    sudo corex manage power restart"
    else
        log_success "Upgrade complete, no reboot required."
    fi
}

# ── lan-setup ─────────────────────────────────────────────────────────────────
# Configures AdGuard DNS wildcard rewrite + SVCB/HTTPS record blocking so LAN
# clients bypass Cloudflare and connect directly to the server for faster file
# transfers / uploads.
#
# The full LAN fast-path requires solving 5 layers of browser bypass:
#   1. A-record rewrite (AdGuard wildcard DNS rewrite)
#   2. SVCB/HTTPS DNS records (contain embedded Cloudflare IPs — browsers
#      query these and connect directly, ignoring A-record rewrites)
#   3. HTTP/3 QUIC Alt-Svc caching (browsers cache QUIC connections to CF)
#   4. Browser built-in DNS clients (bypass system DNS resolver)
#   5. IPv6 bypass (browsers connect via IPv6 to Cloudflare, ignoring IPv4 rewrite)
#
# Also prints a /etc/hosts fallback block for users whose VPN apps (Tailscale,
# ClearVPN, etc.) intercept DNS at the kernel level and bypass AdGuard.

cmd_lan_setup() {
    echo ""
    echo -e "${CYAN}${BOLD}CoreX Pro — LAN Fast-Path Setup${NC}"
    echo "──────────────────────────────────────────────────────"
    echo ""
    echo "  Goal: *.${DOMAIN} resolves to ${SERVER_IP} (your server's LAN IP)"
    echo "  so uploads, photo syncs, and vault access stay on your local network"
    echo "  instead of travelling through Cloudflare at internet speeds."
    echo ""

    # ── Validate prerequisites ────────────────────────────────────────────────
    if [[ "${DOMAIN:-}" == "" || "${DOMAIN:-}" == "unknown" ]]; then
        log_error "No domain configured. Check: corex manage status"
    fi

    if ! command -v docker &>/dev/null; then
        log_error "Docker not found. CoreX does not appear to be installed."
    fi

    if ! docker ps --format '{{.Names}}' 2>/dev/null | grep -q "^adguard$"; then
        log_warning "AdGuard container is not running."
        echo "  Start it with: sudo bash corex-manage.sh add adguard"
        echo "  Then re-run:   sudo bash corex-manage.sh lan-setup"
        return 1
    fi

    # ── Detect AdGuard wizard state ───────────────────────────────────────────
    # Internal port switches from 3000 → 80 after the setup wizard completes.
    # HOST-side port is always 3000. We read the YAML only to detect wizard state.
    local AG_INTERNAL_PORT="3000"
    local YAML_FILE="${DATA_ROOT}/adguard-conf/AdGuardHome.yaml"
    if [[ -f "$YAML_FILE" ]]; then
        local PORT_FROM_YAML
        PORT_FROM_YAML=$(grep "address:" "$YAML_FILE" \
            | grep -oP ':\K[0-9]+' | tail -1)
        [[ -n "$PORT_FROM_YAML" ]] && AG_INTERNAL_PORT="$PORT_FROM_YAML"
    fi

    if [[ "$AG_INTERNAL_PORT" == "3000" ]]; then
        log_warning "AdGuard setup wizard has not been completed yet."
        echo "  1. Open http://${SERVER_IP}:3000 in your browser"
        echo "  2. Complete the wizard (set admin password, keep defaults otherwise)"
        echo "  3. Then re-run: sudo bash corex-manage.sh lan-setup"
        return 1
    fi

    # API is always reachable via the Docker host-mapped port 3000
    local AG_URL="http://localhost:3000"
    local AG_USER="" AG_PASS=""

    # ── Authenticate once — reuse credentials for list check AND add ──────────
    # Probe the list endpoint first. If AdGuard needs auth, prompt once and
    # reuse the credentials for every subsequent API call. This prevents the
    # old behaviour of blindly attempting to add a rewrite that already exists
    # (which created duplicate entries in AdGuard).
    local probe_code
    probe_code=$(curl -s -o /dev/null -w "%{http_code}" \
        "${AG_URL}/control/rewrite/list" 2>/dev/null || echo "000")

    if [[ "$probe_code" == "401" || "$probe_code" == "403" ]]; then
        echo ""
        log_info "AdGuard requires credentials (set during the wizard)."
        read -r -p "  Username: " AG_USER
        read -r -s -p "  Password: " AG_PASS
        echo ""
    fi

    # Wrapper so every API call gets the same auth header when needed
    _ag_curl() {
        if [[ -n "$AG_USER" ]]; then
            curl -s -u "${AG_USER}:${AG_PASS}" "$@"
        else
            curl -s "$@"
        fi
    }

    # ── Check / add DNS rewrite ───────────────────────────────────────────────
    local rewrite_list
    rewrite_list=$(_ag_curl "${AG_URL}/control/rewrite/list" 2>/dev/null || echo "[]")

    if echo "$rewrite_list" | grep -q "\"\\*\\.${DOMAIN}\""; then
        log_success "DNS rewrite *.${DOMAIN} → ${SERVER_IP} already configured."
    else
        log_info "Adding DNS rewrite *.${DOMAIN} → ${SERVER_IP}..."
        local add_code
        add_code=$(_ag_curl -o /dev/null -w "%{http_code}" \
            -X POST "${AG_URL}/control/rewrite/add" \
            -H "Content-Type: application/json" \
            -d "{\"domain\": \"*.${DOMAIN}\", \"answer\": \"${SERVER_IP}\"}" \
            2>/dev/null || echo "000")

        if [[ "$add_code" == "200" ]]; then
            log_success "DNS rewrite added."
        else
            log_warning "API call failed (HTTP ${add_code}). Add the rewrite manually:"
            echo "    AdGuard UI → Filters → DNS Rewrites → Add rewrite"
            echo "    Domain: *.${DOMAIN}"
            echo "    Answer: ${SERVER_IP}"
        fi
    fi

    # ── Block SVCB/HTTPS DNS records ──────────────────────────────────────────
    # Cloudflare publishes SVCB/HTTPS (Type 65) DNS records that contain embedded
    # IPv4/IPv6 address hints pointing to Cloudflare edge servers, plus ECH
    # (Encrypted Client Hello) configuration. Modern browsers (Chrome, Edge, Firefox)
    # query these records and connect DIRECTLY to the embedded Cloudflare IPs,
    # completely bypassing the A-record DNS rewrite above.
    #
    # The fix: block SVCB/HTTPS records for the domain via AdGuard user filtering
    # rules. This forces browsers to fall back to standard A-record resolution,
    # which hits the wildcard rewrite and returns the server's LAN IP.
    log_info "Checking SVCB/HTTPS DNS record blocking..."

    # Extract the base domain (strip any subdomain — rules apply to all of *.domain)
    local BASE_DOMAIN="${DOMAIN}"

    local current_rules
    current_rules=$(_ag_curl "${AG_URL}/control/filtering/status" 2>/dev/null || echo "{}")

    local svcb_rule="||${BASE_DOMAIN}^\$dnstype=SVCB"
    local https_rule="||${BASE_DOMAIN}^\$dnstype=HTTPS"

    if echo "$current_rules" | grep -q "dnstype=HTTPS" && \
       echo "$current_rules" | grep -q "dnstype=SVCB"; then
        log_success "SVCB/HTTPS DNS records already blocked for ${BASE_DOMAIN}."
    else
        log_info "Blocking SVCB/HTTPS DNS records for ${BASE_DOMAIN}..."

        # Get existing user rules, append our new rules
        local existing_rules
        existing_rules=$(echo "$current_rules" | \
            python3 -c "import sys,json; d=json.load(sys.stdin); print('\n'.join(d.get('user_rules',[])))" \
            2>/dev/null || echo "")

        # Keep the rules as they are now. set_rules replaces all of them, so
        # a failure halfway would otherwise lose the owner's custom filters.
        local rules_backup restore_json
        rules_backup="/var/lib/corex/adguard-rules-$(date +%Y%m%d-%H%M%S).txt"
        mkdir -p /var/lib/corex
        ( umask 077; printf '%s\n' "$existing_rules" > "$rules_backup" )
        log_info "Current AdGuard rules saved to ${rules_backup}"
        restore_json=$(python3 -c "
import sys, json
print(json.dumps({'rules': [l for l in open(sys.argv[1]).read().split('\n') if l.strip()]}))" \
            "$rules_backup" 2>/dev/null || echo "")

        # Build the new rules list (preserve existing + add ours if not already present)
        local new_rules="${existing_rules}"
        if ! echo "$existing_rules" | grep -qF "$svcb_rule"; then
            new_rules="${new_rules}"$'\n'"${svcb_rule}"
        fi
        if ! echo "$existing_rules" | grep -qF "$https_rule"; then
            new_rules="${new_rules}"$'\n'"${https_rule}"
        fi

        # Set rules via API (replaces all user rules)
        local rules_json
        rules_json=$(echo "$new_rules" | python3 -c "
import sys, json
lines = [l for l in sys.stdin.read().strip().split('\n') if l.strip()]
print(json.dumps({'rules': lines}))" 2>/dev/null)

        if [[ -n "$rules_json" ]]; then
            local set_code
            set_code=$(_ag_curl -o /dev/null -w "%{http_code}" \
                -X POST "${AG_URL}/control/filtering/set_rules" \
                -H "Content-Type: application/json" \
                -d "$rules_json" \
                2>/dev/null || echo "000")

            if [[ "$set_code" == "200" ]]; then
                log_success "SVCB/HTTPS DNS records blocked."
            else
                if [[ -n "$restore_json" ]]; then
                    local restore_code
                    restore_code=$(_ag_curl -o /dev/null -w "%{http_code}" \
                        -X POST "${AG_URL}/control/filtering/set_rules" \
                        -H "Content-Type: application/json" \
                        -d "$restore_json" 2>/dev/null || echo "000")
                    if [[ "$restore_code" == "200" ]]; then
                        log_warning "Rule update failed, the previous rules were put back (copy: ${rules_backup})."
                    else
                        log_warning "Rule update failed and the previous rules could not be restored automatically. They are in ${rules_backup}."
                    fi
                fi
                log_warning "Could not set filtering rules (HTTP ${set_code}). Add manually:"
                echo "    AdGuard UI → Filters → Custom filtering rules → Add:"
                echo "    ${svcb_rule}"
                echo "    ${https_rule}"
            fi
        else
            log_warning "python3 not available — add SVCB/HTTPS blocking manually:"
            echo "    AdGuard UI → Filters → Custom filtering rules → Add:"
            echo "    ${svcb_rule}"
            echo "    ${https_rule}"
        fi
    fi

    # ── Build /etc/hosts entries from installed services ──────────────────────
    # Maps service module names → subdomains (matches actual Traefik router rules)
    _lan_subdomains() {
        case "$1" in
            nextcloud)   echo "nextcloud" ;;
            immich)      echo "photos" ;;
            portainer)   echo "portainer" ;;
            vaultwarden) echo "vault" ;;
            n8n)         echo "n8n" ;;
            stalwart)    echo "mail" ;;
            coolify)     echo "coolify" ;;
            monitoring)  echo "status grafana" ;;
            ai)          echo "ai ollama" ;;
            adguard)     echo "adguard" ;;
            traefik)     echo "traefik" ;;
            *)           echo "" ;;  # timemachine, crowdsec, cloudflared — no web subdomain
        esac
    }

    local HOSTS_LINES=""
    local svc
    while IFS= read -r svc; do
        [[ -z "$svc" ]] && continue
        local subs
        subs=$(_lan_subdomains "$svc")
        for sub in $subs; do
            HOSTS_LINES+="${SERVER_IP} ${sub}.${DOMAIN}"$'\n'
        done
    done < <(state_list_installed)

    # ── Step 1: Router DNS ────────────────────────────────────────────────────
    # The secondary is presented as a choice rather than a warning, because
    # both answers cost something and only the operator can price them. Naming
    # one resolver and forbidding a fallback makes this box the only resolver
    # on the network, so the whole house loses DNS the moment it goes down.
    # The race a fallback reintroduces is real (gotcha #14), but it is a race
    # only on devices that ask DNS at all, which Step 3 removes.
    echo ""
    echo -e "${BOLD}── Step 1: Router DNS (covers every device automatically) ──────────────────${NC}"
    echo ""
    echo "  In your router's DHCP / DNS settings, set:"
    echo -e "    Primary DNS:   ${GREEN}${SERVER_IP}${NC}"
    echo ""
    echo "  Every device that joins the network then resolves *.${DOMAIN}"
    echo "  straight to this server, and gets AdGuard's filtering for free."
    echo ""
    echo -e "  ${BOLD}The secondary DNS is a real choice. Both answers cost something.${NC}"
    echo ""
    echo -e "  ${BOLD}Leave it blank${NC} and this server is the only resolver on the network."
    echo "  Nothing races it, so *.${DOMAIN} always resolves to the LAN address."
    echo "  The cost is that when this server is off, every device loses DNS and"
    echo "  the house has no working internet until you change the router back"
    echo "  by hand. Most home routers do not resolve anything themselves, so"
    echo "  there is no fallback waiting behind this setting."
    echo ""
    echo -e "  ${BOLD}Set a public resolver${NC} (1.1.1.1 or 8.8.8.8) and the internet keeps"
    echo "  working while this server is down. The cost is that some devices ask"
    echo "  both and take whichever answers first, so *.${DOMAIN} resolves to the"
    echo "  Cloudflare edge a good share of the time. Browsing still works. Large"
    echo "  uploads do not: the tunnel refuses a request body over 100MB, so"
    echo "  Immich and Nextcloud uploads fail, and they fail only sometimes,"
    echo "  which is harder to recognise than a clean failure."
    echo ""
    echo -e "  ${GREEN}Recommended:${NC} set the secondary, then take the race away from the"
    echo "  devices that matter using Step 3. A device with a hosts entry never"
    echo "  sends a DNS query for these names, so it cannot lose a race, and a"
    echo "  phone with its app pointed at the IP does not look the name up at all."
    echo ""

    # ── Step 2: Per-device DNS ────────────────────────────────────────────────
    echo -e "${BOLD}── Step 2: Per-Device DNS (if you cannot change router settings) ───────────${NC}"
    echo ""
    echo -e "  Set ${GREEN}${SERVER_IP}${NC} as the primary DNS server:"
    echo ""
    echo "  macOS:   System Settings → Network → Wi-Fi → Details → DNS → ${SERVER_IP}"
    echo "  Windows: Control Panel → Network → Adapter → IPv4 → DNS: ${SERVER_IP}"
    echo "  iPhone:  Settings → Wi-Fi → (network) → Configure DNS → Manual → ${SERVER_IP}"
    echo "  Android: Settings → Wi-Fi → (network) → IP Settings → Static → DNS: ${SERVER_IP}"
    echo ""
    echo -e "  ${YELLOW}Important:${NC} the same trade as Step 1 applies here. A secondary"
    echo "  resolver keeps this device online when the server is down, and it"
    echo "  also lets this device resolve *.${DOMAIN} to the Cloudflare edge."
    echo "  Add the hosts entry in Step 3 and the secondary stops mattering."
    echo ""

    # ── Step 3: Hosts file fallback ───────────────────────────────────────────
    # Required when VPN apps (Tailscale, ClearVPN, etc.) install a kernel-level
    # Network Extension that intercepts DNS before AdGuard or /etc/resolver/ rules
    # can act on it. The /etc/hosts file is checked BEFORE any DNS query is made,
    # so it cannot be intercepted by VPN software. Safe to add, easy to remove.
    if [[ -n "$HOSTS_LINES" ]]; then
        echo -e "${BOLD}── Step 3: Pin the fast path per device (what makes a secondary safe) ─────${NC}"
        echo ""
        echo "  The hosts file is read before any DNS query is sent, so a name"
        echo "  listed here cannot resolve to the Cloudflare edge no matter which"
        echo "  resolver answered, which VPN is running, or whether this server is"
        echo "  reachable at all. That is what lets you keep a secondary DNS in"
        echo "  Step 1 without giving up the LAN fast path."
        echo ""
        echo "  It also covers the case nothing else does: VPN apps like Tailscale"
        echo "  and ClearVPN install a network extension that intercepts DNS before"
        echo "  AdGuard ever sees it."
        echo ""
        echo "  It is safe to add: it only affects the listed hostnames, changes"
        echo "  nothing else on your system, and can be removed at any time."
        echo ""
        echo -e "  ${BOLD}macOS / Linux${NC} — paste in Terminal:"
        echo ""
        echo -e "${CYAN}sudo tee -a /etc/hosts << 'HOSTSEOF'"
        echo "# CoreX Pro LAN fast-path — ${DOMAIN} (added by lan-setup)"
        printf '%s' "$HOSTS_LINES"
        echo "# End CoreX Pro LAN fast-path"
        echo -e "HOSTSEOF${NC}"
        echo ""
        echo -e "  ${BOLD}Windows${NC} — paste in PowerShell (Run as Administrator):"
        echo ""
        echo -e "${CYAN}  Add-Content \$env:SystemRoot\\System32\\drivers\\etc\\hosts @'"
        echo "# CoreX Pro LAN fast-path — ${DOMAIN}"
        printf '%s' "$HOSTS_LINES"
        echo "  # End CoreX Pro LAN fast-path"
        echo -e "  '@${NC}"
        echo ""
        echo "  To remove later: open /etc/hosts and delete the lines between"
        echo "  '# CoreX Pro LAN fast-path' and '# End CoreX Pro LAN fast-path'."
        echo ""
    fi

    # Phones cannot edit a hosts file, and only Immich can be reached by
    # address: it publishes 2283 on the host, while Nextcloud is reachable
    # only through Traefik, which routes on the Host header and answers 404
    # to a request made to a bare IP. So the split DNS rule is the general
    # answer for a phone, and the IP is the specific one for Immich.
    echo -e "${BOLD}── Step 3b: Phones and tablets ────────────────────────────────────────────${NC}"
    echo ""
    echo "  A phone has no hosts file. Two things work instead."
    echo ""
    echo "  Point the app at the address rather than the name. Immich publishes"
    echo -e "  its own port, so set its server URL to ${GREEN}http://${SERVER_IP}:2283${NC}."
    echo "  It never looks the name up, so it cannot be sent through the tunnel,"
    echo "  and the 100MB upload limit stops applying. Nextcloud has no published"
    echo "  port and is reachable only by hostname, so it needs the rule below."
    echo ""
    if command -v tailscale &>/dev/null; then
        local ts_ip
        ts_ip=$(tailscale ip -4 2>/dev/null | head -1)
        # Not a ${var:-default}: an apostrophe inside that expansion opens a
        # quote in bash's parser even within double quotes, and the error is
        # then reported hundreds of lines away.
        [[ -n "$ts_ip" ]] || ts_ip="the tailscale address of this server"
        echo "  If you run Tailscale, give it a split DNS rule so that only this"
        echo "  domain goes to this server and everything else keeps using the"
        echo "  phone's normal resolver:"
        echo ""
        echo "    Tailscale admin console > DNS > Nameservers > Add nameserver > Custom"
        echo -e "      Nameserver:          ${GREEN}${ts_ip}${NC}"
        echo -e "      Restrict to domain:  ${GREEN}${DOMAIN}${NC}"
        echo ""
        echo "  That holds the fast path at home and over the tailnet away from"
        echo "  home, and it leaves the rest of the phone's DNS alone, so this"
        echo "  server going down costs the phone this domain and nothing else."
        echo ""
    fi


    # ── Step 4: Browser Configuration ─────────────────────────────────────────
    # Chrome and Chromium-based browsers have two features that bypass the DNS
    # rewrite and route traffic through Cloudflare anyway:
    #
    # 1. HTTP/3 QUIC Alt-Svc caching: Chrome caches QUIC connections to
    #    Cloudflare via the Alt-Svc HTTP header. Even after DNS changes,
    #    Chrome reuses the cached connection for up to 30 days.
    #
    # 2. Built-in DNS client: Chrome can bypass the system DNS resolver
    #    entirely, querying upstream DNS directly (often Cloudflare or Google).
    echo -e "${BOLD}── Step 4: Browser Configuration (Chrome/Edge — critical for full speed) ──${NC}"
    echo ""
    echo "  Chrome and Chromium-based browsers (Edge, Brave, Arc) cache QUIC"
    echo "  connections to Cloudflare and may bypass your system DNS entirely."
    echo "  These two settings force the browser to use the LAN path:"
    echo ""
    echo -e "  ${BOLD}macOS${NC} — paste in Terminal (then restart browser):"
    echo ""
    echo -e "  ${CYAN}# Disable QUIC/HTTP3 (prevents cached Cloudflare connections)"
    echo "  defaults write com.google.Chrome QuicAllowed -bool false"
    echo ""
    echo "  # Disable Chrome built-in DNS client (use system DNS instead)"
    echo -e "  defaults write com.google.Chrome BuiltInDnsClientEnabled -bool false${NC}"
    echo ""
    echo -e "  ${BOLD}Windows${NC} — paste in PowerShell (then restart browser):"
    echo ""
    echo -e "  ${CYAN}# Chrome policy registry keys"
    echo '  New-Item -Path "HKLM:\SOFTWARE\Policies\Google\Chrome" -Force | Out-Null'
    echo '  Set-ItemProperty -Path "HKLM:\SOFTWARE\Policies\Google\Chrome" -Name "QuicAllowed" -Value 0 -Type DWord'
    echo -e '  Set-ItemProperty -Path "HKLM:\SOFTWARE\Policies\Google\Chrome" -Name "BuiltInDnsClientEnabled" -Value 0 -Type DWord'"${NC}"
    echo ""
    echo -e "  ${BOLD}Linux${NC} — create policy file (then restart browser):"
    echo ""
    echo -e "  ${CYAN}sudo mkdir -p /etc/opt/chrome/policies/managed"
    echo "  echo '{\"QuicAllowed\": false, \"BuiltInDnsClientEnabled\": false}' \\"
    echo -e "    | sudo tee /etc/opt/chrome/policies/managed/corex-lan.json${NC}"
    echo ""
    echo -e "  ${BOLD}Edge${NC} — replace 'Google/Chrome' with 'Microsoft/Edge' in the paths above."
    echo -e "  ${BOLD}Firefox${NC} — not affected (does not use QUIC Alt-Svc caching by default)."
    echo ""
    echo "  To undo later: delete the policy keys/files and restart the browser."
    echo ""

    # ── Step 5: Disable IPv6 on LAN Devices ───────────────────────────────────
    # If the domain uses Cloudflare, AAAA records point to Cloudflare IPv6
    # addresses. Browsers prefer IPv6 over IPv4 when available, so even with
    # a perfect A-record rewrite, the browser connects via IPv6 to Cloudflare
    # instead of the LAN server. Disabling IPv6 on the LAN interface forces
    # all connections to use IPv4, which hits the DNS rewrite.
    echo -e "${BOLD}── Step 5: Disable IPv6 on LAN Devices (prevents Cloudflare IPv6 bypass) ──${NC}"
    echo ""
    echo "  If your domain uses Cloudflare, browsers may connect via IPv6 to"
    echo "  Cloudflare edge servers — completely bypassing the IPv4 DNS rewrite."
    echo "  This is the most common reason the fast-path doesn't work after"
    echo "  completing Steps 1-4."
    echo ""
    echo -e "  ${BOLD}macOS${NC} — paste in Terminal:"
    echo ""
    echo -e "  ${CYAN}# List network services to find your active interface"
    echo "  networksetup -listallhardwareports"
    echo ""
    echo "  # Disable IPv6 on your active interface (replace name as needed)"
    echo "  sudo networksetup -setv6off Wi-Fi"
    echo -e "  sudo networksetup -setv6off \"USB 10/100/1000 LAN\"  # if using USB Ethernet${NC}"
    echo ""
    echo -e "  ${BOLD}Windows${NC} — paste in PowerShell (as Administrator):"
    echo ""
    echo -e "  ${CYAN}# Disable IPv6 on all adapters"
    echo -e "  Get-NetAdapterBinding -ComponentId ms_tcpip6 | Disable-NetAdapterBinding -ComponentId ms_tcpip6${NC}"
    echo ""
    echo -e "  ${BOLD}Linux${NC} — add to /etc/sysctl.conf:"
    echo ""
    echo -e "  ${CYAN}net.ipv6.conf.all.disable_ipv6 = 1"
    echo -e "  net.ipv6.conf.default.disable_ipv6 = 1${NC}"
    echo ""
    echo "  To undo: macOS: networksetup -setv6automatic Wi-Fi"
    echo "           Windows: Enable-NetAdapterBinding -ComponentId ms_tcpip6"
    echo "           Linux: remove the sysctl lines and run: sysctl --system"
    echo ""

    # ── Step 6: Trust the LAN CA Certificate ──────────────────────────────────
    # Traefik generates a self-signed CA and wildcard cert for *.DOMAIN.
    # LAN clients need to trust this CA to avoid browser HTTPS warnings.
    local CA_CERT="${DOCKER_ROOT}/traefik/certs/ca.crt"
    if [[ -f "$CA_CERT" ]]; then
        echo -e "${BOLD}── Step 6: Trust the LAN CA Certificate (removes HTTPS warnings) ─────────${NC}"
        echo ""
        echo "  Traefik uses a self-signed wildcard certificate for LAN HTTPS."
        echo "  To avoid browser warnings, trust the CoreX Pro CA on your devices."
        echo ""
        echo "  The CA certificate is at:"
        echo -e "    ${CYAN}${CA_CERT}${NC}"
        echo ""
        echo -e "  ${BOLD}macOS${NC}:"
        echo "    1. Copy ca.crt to your Mac (scp, Nextcloud, USB, etc.)"
        echo "    2. Double-click to open in Keychain Access"
        echo "    3. Find 'CoreX Pro CA' in the login keychain"
        echo "    4. Double-click → Trust → 'Always Trust'"
        echo ""
        echo -e "  ${BOLD}Windows${NC}:"
        echo "    1. Copy ca.crt to your PC"
        echo "    2. Double-click → Install Certificate → Local Machine"
        echo "    3. Place in: Trusted Root Certification Authorities"
        echo ""
        echo -e "  ${BOLD}iPhone/iPad${NC}:"
        echo "    1. Email or AirDrop ca.crt to the device"
        echo "    2. Settings → General → VPN & Device Mgmt → Install profile"
        echo "    3. Settings → General → About → Certificate Trust Settings → Enable"
        echo ""
        echo -e "  ${BOLD}Android${NC}:"
        echo "    1. Copy ca.crt to the device"
        echo "    2. Settings → Security → Install from storage → CA Certificate"
        echo ""
    fi

    # ── Verify ────────────────────────────────────────────────────────────────
    echo -e "${BOLD}── Verify It's Working ─────────────────────────────────────────────────────${NC}"
    echo ""
    echo "  After completing all steps above, flush your DNS cache:"
    echo ""
    echo "  macOS:   sudo dscacheutil -flushcache && sudo killall -HUP mDNSResponder"
    echo "  Linux:   sudo systemd-resolve --flush-caches"
    echo "  Windows: ipconfig /flushdns"
    echo ""
    echo "  Restart your browser completely (quit + reopen, not just new tab)."
    echo ""
    echo "  Then verify the IP is local (not a Cloudflare IP):"
    echo -e "    ${CYAN}nslookup nextcloud.${DOMAIN}${NC}"
    echo ""
    echo -e "  Expected: ${GREEN}${SERVER_IP}${NC}   ← your server's LAN IP"
    echo "  If you see 172.67.x.x or 104.21.x.x → check Steps 4 and 5."
    echo ""
    echo "  To confirm the browser is using the LAN path, open DevTools (F12):"
    echo "    Network tab → reload page → click the main request"
    echo "    Look at Response Headers — there should be NO 'cf-ray' header."
    echo "    If you see 'cf-ray', the browser is still going through Cloudflare."
    echo ""
    log_success "LAN fast-path setup complete."
}

# ── network-tune ─────────────────────────────────────────────────────────────
# Diagnoses current network performance settings and applies high-performance
# kernel parameters. Shows before/after comparison. Safe to re-run.

cmd_network_tune() {
    echo ""
    echo -e "${CYAN}${BOLD}CoreX Pro — Network Performance Tuner${NC}"
    echo "──────────────────────────────────────────────────────"
    echo ""

    # ── Detect interfaces ────────────────────────────────────────────────────
    log_info "Detecting network interfaces..."
    local iface ifname link_speed operstate iface_mtu
    for iface in /sys/class/net/e*; do
        [[ -d "$iface" ]] || continue
        ifname=$(basename "$iface")
        link_speed=$(cat "${iface}/speed" 2>/dev/null || echo "unknown")
        operstate=$(cat "${iface}/operstate" 2>/dev/null || echo "unknown")
        iface_mtu=$(cat "${iface}/mtu" 2>/dev/null || echo "unknown")
        printf "  %-12s speed: %-8s  state: %-6s  MTU: %s\n" \
            "$ifname" "${link_speed}Mbps" "$operstate" "$iface_mtu"
    done
    for iface in /sys/class/net/w*; do
        [[ -d "$iface" ]] || continue
        ifname=$(basename "$iface")
        operstate=$(cat "${iface}/operstate" 2>/dev/null || echo "unknown")
        iface_mtu=$(cat "${iface}/mtu" 2>/dev/null || echo "unknown")
        printf "  %-12s speed: %-8s  state: %-6s  MTU: %s\n" \
            "$ifname" "wireless" "$operstate" "$iface_mtu"
    done
    echo ""

    # ── Current kernel network settings ──────────────────────────────────────
    log_info "Current kernel network parameters:"
    echo ""
    printf "  %-42s %s\n" "PARAMETER" "VALUE"
    echo "  ──────────────────────────────────────────────────"

    local params=(
        "net.ipv4.tcp_congestion_control"
        "net.core.default_qdisc"
        "net.core.rmem_max"
        "net.core.wmem_max"
        "net.core.rmem_default"
        "net.core.wmem_default"
        "net.ipv4.tcp_window_scaling"
        "net.ipv4.tcp_fastopen"
        "net.ipv4.tcp_mtu_probing"
        "net.ipv4.tcp_slow_start_after_idle"
        "net.core.somaxconn"
        "net.core.netdev_max_backlog"
        "vm.swappiness"
        "vm.dirty_ratio"
    )

    local param val
    for param in "${params[@]}"; do
        val=$(sysctl -n "$param" 2>/dev/null || echo "n/a")
        printf "  %-42s %s\n" "$param" "$val"
    done
    echo ""

    # ── Check if tuning is already applied ───────────────────────────────────
    local current_cc current_rmem
    current_cc=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo "unknown")
    current_rmem=$(sysctl -n net.core.rmem_max 2>/dev/null || echo "0")

    if [[ "$current_cc" == "bbr" && "$current_rmem" -ge 67108864 ]]; then
        log_success "Network is already tuned for high performance."
        echo ""
        _network_speed_tips
        return 0
    fi

    # ── Apply tuning ─────────────────────────────────────────────────────────
    log_info "Applying high-performance network parameters..."

    # Check if BBR module is available
    if ! modprobe tcp_bbr 2>/dev/null; then
        log_warning "BBR kernel module not available. Using current congestion control."
    fi

    # Apply from corex sysctl config if it exists
    if [[ -f /etc/sysctl.d/99-corex.conf ]]; then
        sysctl --system > /dev/null 2>&1
        log_success "Applied parameters from /etc/sysctl.d/99-corex.conf"
    else
        # Apply key parameters directly (for pre-v2.2 installs)
        sysctl -w net.core.rmem_max=67108864 > /dev/null 2>&1
        sysctl -w net.core.wmem_max=67108864 > /dev/null 2>&1
        sysctl -w net.core.rmem_default=262144 > /dev/null 2>&1
        sysctl -w net.core.wmem_default=262144 > /dev/null 2>&1
        sysctl -w "net.ipv4.tcp_rmem=4096 262144 67108864" > /dev/null 2>&1
        sysctl -w "net.ipv4.tcp_wmem=4096 262144 67108864" > /dev/null 2>&1
        sysctl -w net.ipv4.tcp_window_scaling=1 > /dev/null 2>&1
        sysctl -w net.ipv4.tcp_mtu_probing=1 > /dev/null 2>&1
        sysctl -w net.ipv4.tcp_slow_start_after_idle=0 > /dev/null 2>&1
        sysctl -w net.ipv4.tcp_fastopen=3 > /dev/null 2>&1
        sysctl -w net.core.somaxconn=4096 > /dev/null 2>&1
        sysctl -w net.core.netdev_max_backlog=16384 > /dev/null 2>&1

        if modprobe tcp_bbr 2>/dev/null; then
            sysctl -w net.core.default_qdisc=fq > /dev/null 2>&1
            sysctl -w net.ipv4.tcp_congestion_control=bbr > /dev/null 2>&1
        fi

        log_success "Applied runtime network tuning."
        log_warning "To persist across reboots, re-run the CoreX installer (sudo bash corex.sh install)"
    fi

    echo ""
    _network_speed_tips
}

_network_speed_tips() {
    echo -e "${BOLD}── Speed Tips ─────────────────────────────────────────────────────────────${NC}"
    echo ""
    echo "  1. Use ETHERNET instead of Wi-Fi for maximum speed"
    echo "     Wi-Fi theoretical max: ~100-300 MB/s (Wi-Fi 6)"
    echo "     Ethernet 1Gbps:        ~110 MB/s"
    echo "     Ethernet 2.5Gbps:      ~280 MB/s"
    echo ""
    echo "  2. Check your cable — use Cat 5e or better for gigabit"
    echo "     Cat 5 caps at 100Mbps. Cat 5e/6/6a supports 1-10 Gbps."
    echo ""
    echo "  3. Bypass your ISP router if it has a 100Mbps switch"
    echo "     Many ISP routers have 10/100 ports, not gigabit."
    echo "     Connect through a gigabit switch instead."
    echo ""
    echo "  4. Test raw network speed between two machines:"
    echo -e "     Server: ${CYAN}iperf3 -s${NC}"
    echo -e "     Client: ${CYAN}iperf3 -c ${SERVER_IP}${NC}"
    echo ""
    echo "  5. Install iperf3 if missing:"
    echo -e "     ${CYAN}sudo apt install -y iperf3${NC}"
    echo ""
    echo "  6. Verify SMB3 multichannel is active (from macOS):"
    echo -e "     ${CYAN}smbutil multichannel -a${NC}"
    echo ""
    echo "  7. LAN fast-path must be configured for full-speed service access:"
    echo -e "     ${CYAN}sudo bash corex-manage.sh lan-setup${NC}"
    echo ""
}

# ── network-check ─────────────────────────────────────────────────────────────
# Tests HTTPS reachability, SSL cert validity, and DNS resolution for every
# installed service. Read-only diagnostic — safe to run at any time.

# Make QuickTime recordings playable where people actually watch them.
#
# Reports by default and changes nothing. --apply is a separate word because
# this rewrites files in the operator's own library, and the reason to be
# careful is not the risk of loss (the original is kept until the output
# verifies) but that a scan is cheap and a surprise is not.
cmd_video_fix() {
    local apply=false root=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --apply) apply=true; shift ;;
            --scan)  apply=false; shift ;;
            -h|--help)
                cat << 'VFEOF'
Usage: corex manage video-fix [--apply] [path]

Finds videos stored in a QuickTime container and rewraps them as MP4.

Every video an iPhone records is a .mov whose container is QuickTime. The
H.264 and AAC inside play on everything, but browsers and the Nextcloud app
refuse the QuickTime wrapper itself, so the file looks broken while being
perfectly intact. Size has nothing to do with it, which is why this usually
gets reported as "the big one will not play".

Rewrapping copies the streams across untouched. Nothing is decoded, nothing
is re-encoded, no quality changes, and a three hour recording takes about
twenty seconds.

  corex manage video-fix                 report on every Nextcloud account
  corex manage video-fix --apply         rewrap them
  corex manage video-fix --apply /path   rewrap one folder

The original is kept until the new file is verified to hold the same
duration, and Nextcloud is told to rescan afterwards so the library matches
what is on disk.
VFEOF
                return 0 ;;
            *) root="$1"; shift ;;
        esac
    done

    if [[ -z "$root" ]]; then
        root="${DATA_ROOT}/nextcloud-html/data"
        [[ -d "$root" ]] || { log_error "No Nextcloud data directory. Give a path to scan."; return 1; }
    fi

    if [[ "$apply" == true ]]; then
        video_fix "$root"
    else
        video_scan "$root"
    fi
}

# What the wired link actually negotiated, against what the card can do.
#
# "Uploads are slow" is usually answered here and almost never looks like a
# network fault: nothing errors, every service responds, and the only evidence
# is a number nobody reads. A gigabit card sitting on a 100Mb link caps every
# transfer on the box at about 12MB/s, and it is invisible until measured.
#
# The distinction that matters is which end is limiting. The card advertises
# what it can do and so does the switch, so when the card offers 1000baseT and
# the link partner does not, the server is not the thing to change.
_network_check_link() {
    command -v ethtool >/dev/null 2>&1 || return 0
    local iface
    iface=$(ip -o route get 8.8.8.8 2>/dev/null | sed -n 's/.* dev \([^ ]*\).*/\1/p' | head -1)
    [[ -n "$iface" ]] || return 0

    local info speed
    info=$(ethtool "$iface" 2>/dev/null) || return 0
    speed=$(echo "$info" | sed -n 's/.*Speed: \([0-9]*\)Mb\/s.*/\1/p' | head -1)
    [[ -n "$speed" ]] || return 0

    local can_gig=no partner_gig=no
    echo "$info" | sed -n '/Supported link modes/,/Supported pause/p' | grep -q '1000baseT' && can_gig=yes
    echo "$info" | sed -n '/Link partner advertised link modes/,/Link partner advertised pause/p' \
        | grep -q '1000baseT' && partner_gig=yes

    echo ""
    echo -e "${BOLD}Wired link (${iface})${NC}"
    if (( speed >= 1000 )); then
        echo -e "  ${GREEN}✓${NC} ${speed}Mb/s, about $((speed / 8))MB/s at best"
        return 0
    fi

    echo -e "  ${YELLOW}!${NC} ${speed}Mb/s, which caps every transfer at about $((speed / 8))MB/s"
    if [[ "$can_gig" == yes && "$partner_gig" == no ]]; then
        echo "     This card offers gigabit and the other end does not, so the"
        echo "     limit is the switch or router port, or the cable. Try a"
        echo "     different port and a Cat5e or better cable; many ISP routers"
        echo "     have 100Mb LAN ports and need a gigabit switch beside them."
    elif [[ "$can_gig" == no ]]; then
        echo "     This card does not support gigabit, so this is its ceiling."
    else
        echo "     Both ends offer gigabit but negotiated lower, which is"
        echo "     almost always the cable. Replace it before anything else."
    fi
}

cmd_network_check() {
    local domain server_ip
    domain=$(state_get "domain" 2>/dev/null || echo "")
    server_ip=$(state_get "server_ip" 2>/dev/null || echo "")

    echo ""
    echo -e "${CYAN}${BOLD}CoreX Pro — Network Check${NC}"
    echo "──────────────────────────────────────────────────────"
    _network_check_link

    if [[ -z "$domain" || "$domain" == "null" ]]; then
        log_warning "No domain configured (local-only mode). Skipping URL checks."
        echo ""
        _check_docker_networks
        return 0
    fi

    echo -e "  Domain:    ${BOLD}${domain}${NC}"
    echo -e "  Server IP: ${BOLD}${server_ip:-unknown}${NC}"
    echo ""

    # Subdomain map matching lib/services/*.sh Traefik labels
    declare -A SUBDOMAINS=(
        ["traefik"]="traefik"
        ["adguard"]="adguard"
        ["portainer"]="portainer"
        ["nextcloud"]="nextcloud"
        ["immich"]="photos"
        ["vaultwarden"]="vault"
        ["n8n"]="n8n"
        ["calcom"]="cal"
        ["keeper"]="keeper"
        ["itsaplan"]="plan"
        ["stalwart"]="mail"
        ["ai"]="ai"
        ["uptime-kuma"]="status"
        ["monitoring"]="grafana"
        ["dashboard"]="dashboard"
        ["coolify"]="coolify"
    )

    # ── Service URL checks ─────────────────────────────────────────────────────
    log_step "Checking service endpoints..."
    echo ""
    printf "  %-20s %-38s %-8s %-8s %s\n" "SERVICE" "URL" "HTTP" "CERT" "DNS"
    echo "  ──────────────────────────────────────────────────────────────────────────────────"

    local ok_count=0 warn_count=0 err_count=0

    for svc_file in "${SCRIPT_DIR}/lib/services/"*.sh; do
        [[ -f "$svc_file" ]] || continue
        local svc_name
        svc_name=$(bash -c "source '${svc_file}' 2>/dev/null; echo \"\${SERVICE_NAME:-}\"" 2>/dev/null)
        [[ -z "$svc_name" ]] && continue
        state_service_is_installed "$svc_name" 2>/dev/null || continue
        [[ -z "${SUBDOMAINS[$svc_name]:-}" ]] && continue

        local sub="${SUBDOMAINS[$svc_name]}"
        local url="https://${sub}.${domain}"

        # HTTP status code
        local http_code
        http_code=$(curl -sk --connect-timeout 5 --max-time 10 \
            -o /dev/null -w "%{http_code}" "$url" 2>/dev/null || echo "ERR")

        local http_label http_color
        case "$http_code" in
            2*|3*) http_label="$http_code"; http_color="$GREEN" ;;
            000|ERR) http_label="DOWN"; http_color="$RED"; (( err_count++ )) ;;
            *) http_label="$http_code"; http_color="$YELLOW"; (( warn_count++ )) ;;
        esac
        [[ "$http_code" =~ ^[23] ]] && (( ok_count++ )) || true

        # SSL certificate expiry
        local cert_label cert_color
        local expiry_str
        expiry_str=$(echo | openssl s_client -connect "${sub}.${domain}:443" \
            -servername "${sub}.${domain}" 2>/dev/null \
            | openssl x509 -noout -enddate 2>/dev/null \
            | cut -d= -f2 || true)
        if [[ -z "$expiry_str" ]]; then
            cert_label="N/A"; cert_color="$YELLOW"
        else
            local expiry_epoch today_epoch days_left
            expiry_epoch=$(date -d "$expiry_str" +%s 2>/dev/null \
                || date -j -f "%b %d %T %Y %Z" "$expiry_str" +%s 2>/dev/null \
                || echo 0)
            today_epoch=$(date +%s)
            days_left=$(( (expiry_epoch - today_epoch) / 86400 ))
            if (( days_left < 0 )); then
                cert_label="EXPIRED"; cert_color="$RED"
            elif (( days_left < 14 )); then
                cert_label="${days_left}d!"; cert_color="$YELLOW"
            else
                cert_label="${days_left}d"; cert_color="$GREEN"
            fi
        fi

        # DNS resolution — LAN vs WAN
        local resolved_ip dns_label dns_color
        resolved_ip=$(getent hosts "${sub}.${domain}" 2>/dev/null | awk '{print $1; exit}' || true)
        if [[ -z "$resolved_ip" ]]; then
            dns_label="NXDOMAIN"; dns_color="$RED"
        elif [[ -n "${server_ip:-}" && "$resolved_ip" == "$server_ip" ]]; then
            dns_label="LAN ✓"; dns_color="$GREEN"
        else
            dns_label="WAN (${resolved_ip})"; dns_color="$YELLOW"
        fi

        printf "  %-20s %-38s " "$svc_name" "$url"
        printf "${http_color}%-8s${NC} " "$http_label"
        printf "${cert_color}%-8s${NC} " "$cert_label"
        printf "${dns_color}%s${NC}\n" "$dns_label"
    done

    echo "  ──────────────────────────────────────────────────────────────────────────────────"
    printf "  Results: ${GREEN}%d OK${NC}  ${YELLOW}%d WARN${NC}  ${RED}%d DOWN${NC}\n" \
        "$ok_count" "$warn_count" "$err_count"
    echo ""

    # ── Traefik API ────────────────────────────────────────────────────────────
    log_step "Checking Traefik API..."
    local traefik_version
    traefik_version=$(curl -sk --connect-timeout 3 http://127.0.0.1:8080/api/version 2>/dev/null \
        | grep -o '"Version":"[^"]*"' | cut -d'"' -f4 || true)
    if [[ -n "$traefik_version" ]]; then
        log_success "Traefik API reachable — version ${traefik_version}"
    else
        log_warning "Traefik API not reachable on 127.0.0.1:8080"
    fi
    echo ""

    _check_docker_networks
    echo ""
}

# Internal: check the Docker networks CoreX owns.
#
# A missing network is a fault only when something needs it. ai-net is created
# at install and goes away with the AI stack, so a box that removed AI, or
# never installed it, has no ai-net and is entirely correct. Reporting that as
# a warning is the self-inflicted noise of gotchas #15 and #62: an operator who
# can do nothing about a warning stops reading warnings, and the one that
# matters is then indistinguishable from the six that do not.
#
# Need is read from the compose files on disk rather than from a table kept
# here, for the reason in gotcha #58: anything that has to agree with what
# Docker loads should be built from what Docker loads, not from a second list
# that drifts. This whole function exists in its current form because exactly
# such a list dropped backend-net.
_check_docker_networks() {
    log_step "Checking Docker networks..."
    local net
    for net in "${COREX_NETWORKS[@]}"; do
        if docker network inspect "$net" &>/dev/null; then
            local containers
            containers=$(docker network inspect "$net" \
                --format '{{range $k,$v := .Containers}}{{$v.Name}} {{end}}' 2>/dev/null \
                | tr ' ' '\n' | grep -c '[^[:space:]]') || containers=0
            log_success "${net}: ${containers} container(s) connected"
            continue
        fi

        # Which installed services name this network. A disabled service still
        # counts: its compose file is still there and enabling it will need the
        # network, so the absence is worth flagging before that happens.
        local wanted="" f svc
        for f in "${DOCKER_ROOT}"/*/docker-compose.yml; do
            [[ -f "$f" ]] || continue
            grep -Fq "$net" "$f" || continue
            svc=$(basename "$(dirname "$f")")
            wanted+="${wanted:+, }${svc}"
        done

        if [[ -n "$wanted" ]]; then
            log_warning "${net}: missing, and these services expect it: ${wanted}"
            echo "    They will fail to start. Create it: docker network create ${net}"
        else
            log_info "${net}: not present, and no installed service asks for it"
        fi
    done
}

# ── help ──────────────────────────────────────────────────────────────────────

# ── cmd_route ─────────────────────────────────────────────────────────────────
# Manage Traefik routes for containers CoreX did not deploy.
#
#   corex manage route list
#   corex manage route add crm.example.com http://twenty-server:3000
#   corex manage route remove crm.example.com
#
# Needed because of how the tunnel should be configured. With one wildcard
# Public Hostname pointing at Traefik, Traefik decides every hostname, so a
# name it does not route returns a Traefik 404 rather than reaching its
# container. Anything deployed outside CoreX, a Coolify app for instance,
# therefore needs a route here or it stops being reachable.
#
# Routes live in Traefik's file-provider directory, not in the application's
# compose file, because whatever deployed the application owns that file and
# rewrites it on upgrade. _traefik_write_configs never touches this directory
# beyond its own 00-tls.yml, so these survive a repair.
#
# The backend must be reachable from the Traefik container. A Coolify app on
# its own Docker network needs to be attached to proxy-net, or addressed by
# the server's IP and a published port.
cmd_route() {
    local action="${1:-list}"
    local route_dir="${DOCKER_ROOT}/traefik/dynamic"

    case "$action" in
        list)
            echo ""
            echo -e "${CYAN}${BOLD}Traefik routes for containers CoreX did not deploy${NC}"
            echo "──────────────────────────────────────────────────────"
            local f found=0
            for f in "${route_dir}"/route-*.yml; do
                [[ -f "$f" ]] || continue
                local host backend
                host=$(grep -m1 -oE 'Host\(`[^`]+`\)' "$f" | sed 's/Host(`//;s/`)//')
                backend=$(grep -m1 -oE 'url: "[^"]+"' "$f" | sed 's/url: "//;s/"$//')
                printf "  %-32s -> %s\n" "$host" "$backend"
                found=1
            done
            (( found == 0 )) && echo "  None. Services CoreX deploys route themselves by Docker label."
            echo ""
            ;;
        add)
            local host="${2:-}" backend="${3:-}"
            [[ -n "$host" && -n "$backend" ]] \
                || log_error "Usage: corex manage route add <hostname> <backend-url>"
            # A bad hostname produces a router Traefik silently ignores, and a
            # backend without a scheme is rejected at load with the rest of the
            # file, taking every other route in it down. Check both here.
            [[ "$host" =~ ^[a-zA-Z0-9._-]+$ ]] \
                || log_error "Not a hostname: ${host}"
            [[ "$backend" =~ ^https?://[a-zA-Z0-9._-]+(:[0-9]+)?(/.*)?$ ]] \
                || log_error "Backend must be http://host:port or https://host:port, got: ${backend}"

            [[ -d "$route_dir" ]] || log_error "Traefik is not deployed (${route_dir} missing)"

            local name file
            name=$(printf '%s' "$host" | tr -c 'a-zA-Z0-9-' '-')
            file="${route_dir}/route-${name}.yml"

            local transport=""
            # An https backend with a self-signed or mismatched certificate
            # fails verification, which is the Portainer case (its certificate
            # is issued for 0.0.0.0).
            [[ "$backend" == https://* ]] && transport="
        serversTransport: insecure-backend"

            cat > "$file" << RTEOF
# Written by: corex manage route add ${host} ${backend}
# Remove with: corex manage route remove ${host}
http:
  routers:
    ${name}:
      rule: "Host(\`${host}\`)"
      entryPoints:
        - websecure
      service: ${name}
      tls:
        certResolver: myresolver
  services:
    ${name}:
      loadBalancer:${transport}
        servers:
          - url: "${backend}"
RTEOF
            log_success "Route added: https://${host} -> ${backend}"
            log_info "Traefik watches this directory, so it applies within seconds."
            log_info "Verify: curl -skI https://${SERVER_IP} -H 'Host: ${host}' | head -1"
            ;;
        remove)
            local host="${2:-}"
            [[ -n "$host" ]] || log_error "Usage: corex manage route remove <hostname>"
            local name file
            name=$(printf '%s' "$host" | tr -c 'a-zA-Z0-9-' '-')
            file="${route_dir}/route-${name}.yml"
            if [[ -f "$file" ]]; then
                rm -f "$file"
                log_success "Route removed: ${host}"
            else
                log_warning "No route file for ${host}"
            fi
            ;;
        *)
            log_error "Usage: corex manage route [list|add <host> <backend>|remove <host>]"
            ;;
    esac
}

# ── corex manage watchdog ─────────────────────────────────────────────────────
# The watchdog answers "what is degrading this box", which is the half of
# monitoring the HTTP checks cannot cover. See lib/watchdog.sh for why it
# pushes to Kuma rather than running a Prometheus stack.
# ── corex manage restart <service> ────────────────────────────────────────────
# Distinct from repair: this restarts containers and changes nothing else,
# where repair regenerates the compose file and recreates them. Restarting is
# what you want when a service has wedged; repairing is what you want when its
# configuration is stale.
#
# It restarts only what is already running, which is the invariant that keeps
# it safe. `docker restart` starts a stopped container, so operating on the
# full container list resurrected four deliberately disabled monitoring
# components on the first run of this command. Anything switched off stays off;
# starting things is what `enable` is for.
cmd_restart() {
    local svc="${1:-}"
    [[ -n "$svc" ]] || log_error "Usage: corex manage restart <service>"
    [[ -f "${SCRIPT_DIR}/lib/services/${svc}.sh" ]] \
        || log_error "Unknown service: ${svc}"

    if ! state_service_is_enabled "$svc"; then
        log_warning "${svc} is disabled. Start it with: corex manage enable ${svc}"
        return 0
    fi

    local names
    names=$(docker ps --filter "label=com.docker.compose.project=${svc}" \
        --format '{{.Names}}' 2>/dev/null)
    # A service predating the compose-project label, or one deployed by name.
    [[ -z "$names" ]] && names=$(docker ps --filter "name=^${svc}" \
        --format '{{.Names}}' 2>/dev/null)

    if [[ -z "$names" ]]; then
        log_warning "Nothing running for ${svc}. Start it with: corex manage enable ${svc}"
        return 0
    fi

    local n=0 skipped=0 name
    while read -r name; do
        [[ -n "$name" ]] || continue
        # Belt and braces alongside the running-only filter above: a disabled
        # component must never be touched, even if something started it.
        if declare -f state_component_is_enabled >/dev/null 2>&1; then
            if ! state_component_is_enabled "$svc" "$name"; then
                log_info "${name}: component disabled, leaving it alone"
                skipped=$((skipped+1))
                continue
            fi
        fi
        docker restart "$name" >/dev/null 2>&1 && n=$((n+1))
    done <<< "$names"

    log_success "Restarted ${n} container(s) for ${svc}${skipped:+, skipped ${skipped} disabled}"
}

cmd_watchdog() {
    source "${SCRIPT_DIR}/lib/watchdog.sh"
    local sub="${1:-show}"
    local NL_LITERAL=$'\n'

    case "$sub" in
        setup)
            check_root
            watchdog_install
            echo ""
            echo "  Verify with: corex manage watchdog test"
            ;;

        run)
            check_root
            [[ -x /usr/local/bin/corex-watchdog.sh ]] \
                || log_error "Watchdog not installed. Run: corex manage watchdog setup"
            log_info "Running one watchdog cycle..."
            /usr/local/bin/corex-watchdog.sh
            log_success "Cycle complete"
            echo ""
            tail -12 /var/log/corex-watchdog.log 2>/dev/null | sed 's/^/  /'
            ;;

        test)
            check_root
            # Forces one real DOWN beat so the whole chain gets exercised:
            # threshold, push, Kuma retry logic, notifier, phone. Testing the
            # notifier alone from the Kuma UI proves only the last hop.
            local conf=/etc/corex/watchdog.conf
            [[ -r "$conf" ]] || log_error "No ${conf}. Run: corex manage watchdog setup"
            # shellcheck source=/dev/null
            source "$conf"
            local token="${WATCHDOG_TOKEN_SHED:-}"
            [[ -n "$token" ]] || log_error "No push token registered. Run: corex manage watchdog setup"

            log_warning "Sending two deliberate DOWN beats to 'Thermal Shedding'."
            echo "  Two, not one: the monitor allows a single retry, so one bad beat only"
            echo "  reaches PENDING and never notifies. The second is what alerts."
            echo "  The next scheduled cycle sends the recovery."
            local url="${WATCHDOG_KUMA_URL:-http://127.0.0.1:3001}/api/push/${token}"
            local i ok=true
            for i in 1 2; do
                curl -fsS -G -o /dev/null --max-time 10 \
                    --data-urlencode "status=down" \
                    --data-urlencode "msg=Deliberate test from: corex manage watchdog test.${NL_LITERAL}Nothing is wrong, the next cycle clears it." \
                    "$url" || ok=false
                [[ "$i" == "1" ]] && sleep 3
            done
            if [[ "$ok" == "true" ]]; then
                log_success "Both beats accepted by Kuma"
                echo "  Check Telegram. If nothing arrives, the monitors are fine and the"
                echo "  fault is in the notification itself: test that from the Kuma UI."
            else
                log_error "Kuma rejected the push. Is uptime-kuma running?"
            fi
            ;;

        show|status)
            local st; st=$(watchdog_status)
            echo ""
            echo -e "${BOLD}Resource watchdog${NC}"
            case "$st" in
                ACTIVE)       echo -e "  State: ${GREEN}active${NC}, pushing every 60s" ;;
                DISABLED)     echo -e "  State: ${YELLOW}disabled${NC} in /etc/corex/watchdog.conf" ;;
                UNREGISTERED) echo -e "  State: ${YELLOW}no Kuma monitors${NC}, run: corex manage watchdog setup" ;;
                *)            echo -e "  State: ${RED}not running${NC}, run: corex manage watchdog setup" ;;
            esac

            if [[ -r /etc/corex/watchdog.conf ]]; then
                echo ""
                echo "  Thresholds:"
                grep -E '^WATCHDOG_(TEMP_C|LOAD_RATIO|MEM_AVAIL_PCT|SWAP_USED_PCT|OS_FREE_PCT|SSD_FREE_PCT)=' \
                    /etc/corex/watchdog.conf 2>/dev/null | sed 's/^/    /'
                echo ""
                echo "  Registered checks:"
                # Counted from WATCHDOG_CHECKS, never typed. A literal here
                # read "7 of 6" the first time a check was added, which is a
                # number that makes a correct install look broken.
                local have
                have=$(grep -c '^WATCHDOG_TOKEN_' /etc/corex/watchdog.conf 2>/dev/null)
                echo "    ${have} of ${#WATCHDOG_CHECKS[@]}"
            fi

            if [[ -r /var/log/corex-watchdog.log ]]; then
                echo ""
                echo "  Recent findings (DOWN beats only):"
                grep ' DOWN: ' /var/log/corex-watchdog.log 2>/dev/null \
                    | tail -8 | sed 's/^/    /'
                grep -q ' DOWN: ' /var/log/corex-watchdog.log 2>/dev/null \
                    || echo "    none recorded"
            fi
            echo ""
            ;;

        *)
            log_error "Usage: corex manage watchdog [show|setup|run|test]"
            ;;
    esac
}

# ── corex manage agent ────────────────────────────────────────────────────────
# The action agent is what makes the dashboard buttons and the Telegram bot
# work without either of them holding root. See lib/agent.sh for the privilege
# layout.
cmd_agent() {
    source "${SCRIPT_DIR}/lib/agent.sh"
    local sub="${1:-show}"

    case "$sub" in
        setup)
            check_root
            agent_install
            echo ""
            echo "  Verify with: corex manage agent test"
            ;;

        test)
            check_root
            [[ -x /usr/local/bin/corex-agentctl ]] \
                || log_error "Agent not installed. Run: corex manage agent setup"
            log_info "Calling the agent over its socket..."
            if corex-agentctl status >/dev/null 2>&1; then
                log_success "Agent answered on ${AGENT_SOCKET}"
            else
                log_error "Agent did not answer. Check: journalctl -u corex-agent -n 30"
            fi
            # Prove the dashboard's own path too, since that is the one that
            # was broken: same socket, but reached from inside the container
            # as nobody, through the group.
            if container_running corex-dashboard; then
                if docker exec corex-dashboard sh -c \
                    '[ -S /run/corex/agent.sock ] && [ -r /etc/corex/agent.token ]' 2>/dev/null; then
                    log_success "Dashboard container can see the socket and the token"
                else
                    log_warning "Dashboard cannot reach the socket. Recreate it: corex manage repair dashboard"
                fi
            fi
            ;;

        show|status)
            echo ""
            echo -e "${BOLD}Action agent${NC}"
            case "$(agent_status)" in
                ACTIVE)   echo -e "  Agent:  ${GREEN}running${NC} on ${AGENT_SOCKET}" ;;
                NOSOCKET) echo -e "  Agent:  ${YELLOW}running but no socket${NC} at ${AGENT_SOCKET}" ;;
                *)        echo -e "  Agent:  ${RED}not running${NC}, run: corex manage agent setup" ;;
            esac
            case "$(agent_telegram_status)" in
                ACTIVE)       echo -e "  Telegram bot: ${GREEN}running${NC}" ;;
                INACTIVE)     echo -e "  Telegram bot: ${RED}configured but not running${NC}" ;;
                *)            echo -e "  Telegram bot: ${YELLOW}not configured${NC} (needs a Telegram notification in Uptime Kuma)" ;;
            esac

            if [[ -S "$AGENT_SOCKET" ]]; then
                echo ""
                echo "  Socket: $(stat -c '%a %U:%G' "$AGENT_SOCKET" 2>/dev/null)"
            fi
            echo ""
            echo "  Actions reachable from the dashboard and Telegram:"
            echo "    start stop restart repair update cleanup cleanup-preview"
            echo "    status list health storage logs"
            echo "    watchdog network-check route-list doctor"
            echo "    users-get users-put auth-reset  (the dashboard's login)"
            echo "    metrics  (temp, disks, series, monitors, SMART, as data)"
            echo ""
            echo "    maintenance  (run one scheduled task now: backup, cleanup,"
            echo "                  timemachine, os-upgrade)"
            echo ""
            echo "  Dashboard only, after confirming a password, code or passkey:"
            echo "    reboot shutdown"
            echo "  The Telegram bot cannot reach those two on purpose: everything"
            echo "  it can do is reversible, and a poweroff is not."
            echo "  Deliberately not reachable: remove, replace, add, migrate, nuke."
            echo ""
            if [[ -r /var/log/corex-agent.log ]]; then
                echo "  Recent jobs:"
                grep ' job ' /var/log/corex-agent.log 2>/dev/null | tail -6 | sed 's/^/    /'
                grep -q ' job ' /var/log/corex-agent.log 2>/dev/null || echo "    none yet"
                echo ""
            fi
            ;;

        *)
            log_error "Usage: corex manage agent [show|setup|test]"
            ;;
    esac
}

# ── lan-only ──────────────────────────────────────────────────────────────────
#
# Restrict a hostname to the local network, or lift the restriction. Stronger
# than a login for a panel you only use from home: nothing on the internet can
# reach it, so nothing on the internet can scan it, probe it or decide it looks
# like a phishing page.
cmd_lan_only() {
    source "${SCRIPT_DIR}/lib/services/authelia.sh"
    local conf=/etc/corex/authelia.conf
    local sub="${1:-show}"
    shift || true

    [[ -f "$conf" ]] || log_error "Not configured. Install the shared login first: corex manage add authelia"
    local AUTHELIA_LAN_ONLY=""
    # shellcheck source=/dev/null
    . "$conf"

    _lan_apply() {
        local list="$1" r svc
        # The middleware has to exist before a router names it, or Traefik
        # puts that router into an error state and the hostname answers 404.
        _authelia_write_lan_middleware || log_error "Could not write the allowlist middleware"
        local tmp; tmp="$(mktemp)"
        grep -v '^AUTHELIA_LAN_ONLY=' "$conf" > "$tmp"
        echo "AUTHELIA_LAN_ONLY=\"${list}\"" >> "$tmp"
        cat "$tmp" > "$conf"; rm -f "$tmp"
        chmod 644 "$conf"
        # Every router that is or was on the list, so removing one takes its
        # label off as well as adding one puts it on.
        for r in $(printf '%s\n%s\n' "$list" "$AUTHELIA_LAN_ONLY" | tr ' ' '\n' | sort -u); do
            [[ -n "$r" ]] || continue
            svc="$r"; [[ "$r" == "grafana" ]] && svc="monitoring"
            state_service_is_installed "$svc" 2>/dev/null || continue
            state_service_is_enabled "$svc" 2>/dev/null || { log_info "  ${r}: ${svc} is disabled, it will pick this up when enabled"; continue; }
            if _run_service_fn "$svc" "deploy" >/dev/null 2>&1; then
                log_success "  ${r}: updated"
            else
                log_warning "  ${r}: could not regenerate, run: corex manage repair ${svc}"
            fi
        done
        # Kuma probes the public hostname, which a LAN-only router answers
        # with 403, so its accepted codes change with this list.
        if [[ -f "${DATA_ROOT}/uptime-kuma/kuma.db" ]]; then
            kuma_seed_http_monitors || log_warning "Could not update the Uptime Kuma checks. Run: corex manage kuma-seed"
        fi
    }

    case "$sub" in
        show|"")
            echo ""
            echo -e "${BOLD}LAN-only hostnames${NC}"
            echo ""
            if [[ -z "${AUTHELIA_LAN_ONLY// /}" ]]; then
                echo "  None. Every routed hostname is reachable from the internet."
            else
                local r
                for r in $AUTHELIA_LAN_ONLY; do
                    echo -e "  ${r}.${DOMAIN}: ${GREEN}local network only${NC}"
                done
            fi
            echo ""
            echo "  Add one with:    corex manage lan-only add portainer"
            echo "  Remove one with: corex manage lan-only remove portainer"
            echo ""
            echo "  n8n cannot go on this list: its webhook endpoints are the"
            echo "  reason it is published at all."
            echo ""
            ;;
        add)
            [[ -n "${1:-}" ]] || log_error "Usage: corex manage lan-only add <router> [router...]"
            local want="$AUTHELIA_LAN_ONLY" r
            for r in "$@"; do
                [[ "$r" == "n8n" ]] && log_error "n8n is published so other systems can call its webhooks. Restricting it breaks them."
                [[ " $want " == *" $r "* ]] || want="${want:+${want} }${r}"
            done
            log_info "Restricting to the local network: ${want}"
            _lan_apply "$want"
            ;;
        remove|rm)
            [[ -n "${1:-}" ]] || log_error "Usage: corex manage lan-only remove <router> [router...]"
            local keep="" r drop=false cur
            for cur in $AUTHELIA_LAN_ONLY; do
                drop=false
                for r in "$@"; do [[ "$cur" == "$r" ]] && drop=true; done
                $drop || keep="${keep:+${keep} }${cur}"
            done
            log_info "Publishing again: $*"
            _lan_apply "$keep"
            ;;
        *)
            log_error "Usage: corex manage lan-only [show|add <router>|remove <router>]"
            ;;
    esac
}

# ── maintenance ───────────────────────────────────────────────────────────────
cmd_maintenance() {
    source "${SCRIPT_DIR}/lib/maintenance.sh"
    local sub="${1:-show}"
    shift || true

    case "$sub" in
        show|"")  maintenance_show ;;
        setup)    maintenance_install; maintenance_show ;;
        run)
            [[ -x /usr/local/bin/corex-maintenance.sh ]] \
                || log_error "Not installed. Run: corex manage maintenance setup"
            if [[ -n "${1:-}" ]]; then
                case "$1" in
                    backup|autoupdate|cleanup|timemachine|os-upgrade) ;;
                    *) log_error "Unknown task: $1 (backup, autoupdate, cleanup, timemachine, os-upgrade)" ;;
                esac
                log_info "Running ${1} now, whether or not it is due"
                /usr/local/bin/corex-maintenance.sh "$1"
            else
                log_info "Running whatever is due"
                /usr/local/bin/corex-maintenance.sh
            fi
            maintenance_show
            ;;
        *)
            log_error "Usage: corex manage maintenance [show|setup|run [task]]"
            ;;
    esac
}

# ── power ─────────────────────────────────────────────────────────────────────
#
# Reads and arms wake-on-LAN. Switching the machine off lives in the dashboard
# behind a step-up confirmation, not here: the shell already has systemctl.
cmd_power() {
    source "${SCRIPT_DIR}/lib/power.sh"
    local sub="${1:-show}"
    shift || true

    case "$sub" in
        show|"")
            power_show
            ;;
        wol)
            case "${1:-show}" in
                on|enable)  power_wol_enable ;;
                off|disable) power_wol_disable ;;
                show|"")    power_show ;;
                *) log_error "Usage: corex manage power wol [on|off]" ;;
            esac
            ;;
        cpu)
            # A clock ceiling, which on a chassis that cannot sustain boost
            # costs a peak it never held. Measured 10C on this class of
            # hardware; see lib/power.sh for the numbers.
            case "${1:-show}" in
                show|"") power_show ;;
                off|reset|uncap) power_cpu_reset ;;
                *) power_cpu_set "$1" "${2:-balance_power}" ;;
            esac
            ;;
        restart)
            check_root
            power_restart
            ;;
        restart-mode)
            if [[ -z "${1:-}" ]]; then
                power_restart_mode
            else
                check_root
                power_restart_mode_set "$1"
            fi
            ;;
        *)
            log_error "Usage: corex manage power [show|wol on|wol off|cpu <MHz>|cpu off|restart|restart-mode reboot|power-cycle]"
            ;;
    esac
}

# Reboot when the system disk stops answering. See lib/io_guard.sh.
cmd_io_guard() {
    source "${SCRIPT_DIR}/lib/io_guard.sh"
    local sub="${1:-status}"
    shift || true
    case "$sub" in
        status|"") io_guard_status ;;
        setup|install) check_root; io_guard_install ;;
        enable|on)  check_root; io_guard_set enabled true ;;
        disable|off) check_root; io_guard_set enabled false ;;
        set)        check_root; io_guard_set "${1:-}" "${*:2}" ;;
        *) log_error "Usage: corex manage io-guard [status|setup|enable|disable|set <enabled|action|stall|grace|devices> <value>]" ;;
    esac
}

# An alert from outside the machine when it stops. See lib/heartbeat.sh.
cmd_heartbeat() {
    source "${SCRIPT_DIR}/lib/heartbeat.sh"
    local sub="${1:-status}"
    shift || true
    case "$sub" in
        status|"") heartbeat_status || true ;;
        setup)     check_root; heartbeat_setup "${1:-}" ;;
        test)      check_root; heartbeat_test ;;
        disable|off|remove) check_root; heartbeat_disable ;;
        *) log_error "Usage: corex manage heartbeat [status|setup <https url>|test|disable]" ;;
    esac
}

# Keep trying when the firmware cannot see the system disk. See lib/rescue_boot.sh.
cmd_rescue_boot() {
    source "${SCRIPT_DIR}/lib/rescue_boot.sh"
    local sub="${1:-status}"
    shift || true
    case "$sub" in
        status|"") rescue_boot_status || true ;;
        setup)     check_root; rescue_boot_setup "${1:-}" ;;
        test)      check_root; rescue_boot_test ;;
        remove)    check_root; rescue_boot_remove ;;
        *) log_error "Usage: corex manage rescue-boot [status|setup [disk]|test|remove]" ;;
    esac
}

cmd_dashboard_user() {
    local sub="${1:-list}"
    shift || true

    # ── The way in from SSH ──────────────────────────────────────────────────
    # This command exists before the web login does, and deliberately does not
    # depend on it: it edits /etc/corex/dashboard-users.json directly, with no
    # container, no agent and no network in the path. A control panel whose own
    # login breaks is a lockout, and the dashboard is the thing you open when
    # the box is already in trouble.
    #
    # `disable-auth` is the rest of that promise: it puts Traefik basic auth
    # back, so there is always a documented way to reach the page again.
    local ctl=""
    local candidate
    for candidate in /usr/local/bin/corex-usersctl \
                     "${SCRIPT_DIR}/agent/corex-usersctl.py"; do
        [[ -f "$candidate" ]] && { ctl="$candidate"; break; }
    done
    [[ -n "$ctl" ]] || log_error "corex-usersctl is missing. Reinstall it with: corex manage agent setup"
    command -v python3 &>/dev/null || log_error "python3 is required for dashboard accounts"

    case "$sub" in
        list|add|passwd|name|email|totp-reset|remove|show)
            python3 "$ctl" "$sub" "$@" || return 1
            # Adding the first account is the moment the login becomes
            # possible, so say what turns it on rather than leaving the
            # operator to find it.
            if [[ "$sub" == "add" ]] \
               && [[ "$(state_get 'dashboard_app_auth')" != "true" ]]; then
                echo ""
                log_info "The dashboard is still behind Traefik basic auth."
                echo "    Sign in once at https://dashboard.${DOMAIN:-your-domain} to check the"
                echo "    account works, then hand the door over to it:"
                echo "      sudo corex manage dashboard-user enable-auth"
            fi
            ;;

        enable-auth)
            # Refuse on an empty store. Removing basic auth with no account to
            # replace it publishes the page to anyone who can reach it.
            local listing count
            listing=$(python3 "$ctl" list 2>/dev/null)
            # The header only appears when there is at least one account, and
            # every account line starts lower case, which the header and the
            # trailing note do not.
            if ! grep -q '^USERNAME' <<< "$listing"; then
                log_error "There are no dashboard accounts yet. Create one first: corex manage dashboard-user add admin"
            fi
            count=$(grep -cE '^[a-z0-9]' <<< "$listing")
            state_set "dashboard_app_auth" "true"
            log_info "Removing Traefik basic auth and recreating the dashboard..."
            cmd_repair dashboard
            echo ""
            log_success "The dashboard now uses its own login (${count} account(s))."
            echo "    If it goes wrong: sudo corex manage dashboard-user disable-auth"
            ;;

        disable-auth)
            state_set "dashboard_app_auth" "false"
            log_info "Restoring Traefik basic auth and recreating the dashboard..."
            cmd_repair dashboard
            echo ""
            log_success "Traefik basic auth is back in front of the dashboard."
            echo "    Username: admin"
            echo "    Password: $(cat "${DOCKER_ROOT}/dashboard/.dashboard-password" 2>/dev/null || echo '(see the credentials file)')"
            echo ""
            echo "    The accounts are untouched in /etc/corex/dashboard-users.json."
            echo "    Turn the application login back on with:"
            echo "      sudo corex manage dashboard-user enable-auth"
            ;;

        *)
            cat << DUEOF

Usage: sudo bash corex-manage.sh dashboard-user <subcommand> [args]

  list                          Show every dashboard account
  show <user>                   One account in detail
  add <user> [--email A] [--name N]
                                Create an account (asks for the password)
  passwd <user>                 Change an account's password
  name <user> "<display name>"  Change how the account is shown
  email <user> <address>        Set where a reset code is sent
  totp-reset <user>             Turn two-factor off for an account
  remove <user>                 Delete an account (never the last one)

  enable-auth                   Hand the door to the application login and
                                take Traefik basic auth away
  disable-auth                  Put Traefik basic auth back. This is the way
                                in if the application login ever goes wrong

Recovery mail goes through the shared relay at /etc/corex/smtp.conf, which
`corex manage mail-setup` configures. Without it, a forgotten password is
reset here instead.

DUEOF
            ;;
    esac
}

# ── credentials ───────────────────────────────────────────────────────────────
#
# Everything else CoreX protects lives in the Restic repository. The
# credentials file cannot, and the reason is circular rather than an
# oversight: opening that repository needs the Restic password, and the only
# copy of the Restic password is the file itself. A backup that can only be
# read by someone who already has the thing it contains protects nothing.
#
# So the credentials leave the box by a second path: one encrypted bundle the
# operator keeps somewhere else. GnuPG symmetric rather than `openssl enc`
# because the parameters travel inside the file. A bundle is opened years
# later, on a machine that does not have CoreX on it, by someone who does not
# remember which cipher and which KDF iteration count were used, and
# `gpg -d` needs none of that told to it.
#
# The bundle also carries the runbook, because a recovery procedure stored on
# the machine being recovered is not a recovery procedure.
_CRED_EXPORT_FILES=(
    /root/corex-credentials.txt
    /root/CoreX_Dashboard_Credentials.md
    /etc/corex/state.json
    /etc/corex/dashboard-users.json
    /etc/corex/smtp.conf
    /etc/corex/agent.token
    /etc/corex/agent.conf
    /etc/corex/telegram.conf
    /etc/corex/authelia.conf
    /etc/fstab
)

# The per-service secrets are discovered, not listed. A hardcoded list is how
# a service added later ends up with its secret in no bundle at all, which is
# the same failure this whole command exists to fix.
_cred_export_secrets() {
    local root="${DOCKER_ROOT:-/mnt/corex-data/docker-configs}"
    [[ -d "$root" ]] || return 0
    find "$root" -maxdepth 2 -type f \
        \( -name '.secrets' -o -name '.secrets.env' -o -name '.*token*' \
           -o -name '.*secret*' -o -name '.*password*' \) 2>/dev/null | sort
}

_cred_runbook() {
    cat << 'RBEOF'
CoreX Pro recovery runbook
==========================

What you need, and neither is on the server
-------------------------------------------
1. This bundle.
2. Its passphrase.

Read the bundle on any machine with GnuPG:

    gpg -d corex-credentials-BUNDLE.gpg > bundle.tar
    tar xf bundle.tar

GnuPG is not everywhere, which is worth knowing before you need it rather
than after. macOS does not ship it: `brew install gnupg`. If all you have is
a container runtime, that is enough:

    docker run --rm -i -v "$PWD:/w" -w /w alpine \
      sh -c 'apk add --no-cache gnupg >/dev/null && gpg -d corex-credentials-BUNDLE.gpg' \
      | tar xf -

Nothing here needs CoreX, restic, or the server.

Order of recovery
-----------------
The order matters. Restoring data before the configuration that describes it
gives you services started against empty directories.

1. Install Ubuntu 24.04 on the OS disk. Attach the data disk but do not
   format it. If the data disk survived, skip to step 4.

2. Put the credentials file back FIRST, before running the installer:

       install -m 600 root/corex-credentials.txt /root/corex-credentials.txt

   The installer loads passwords from that file when it is present and
   generates new ones when it is not. New passwords do not open the existing
   databases, and they do not open the Restic repository either.

3. Install CoreX:

       curl -fsSL https://raw.githubusercontent.com/itismowgli/corex-pro/main/corex.sh | sudo bash

4. Restore fstab before the data, so the mounts and the NVMe database bind
   mounts exist:

       cp etc/fstab /etc/fstab
       systemctl daemon-reload && mount -a

5. Restore from the repository. The password is the "Restic Backup" line in
   the credentials file:

       export RESTIC_REPOSITORY=/mnt/corex-data/backups/restic-repo
       export RESTIC_PASSWORD='<the Restic Backup line>'
       restic snapshots
       restic restore latest --target /

   Measured on the reference machine: 42 GiB, 186,821 files, 2 minutes to
   restore and 1 minute to verify.

6. Put /etc/corex back if the restore did not cover it. It carries state.json,
   the dashboard accounts, the agent token, the SMTP relay and the thermal,
   power and maintenance settings. Data without it is data nothing knows what
   to do with.

7. Load the database dumps in preference to the restored files. The dumps are
   consistent by construction; the files were copied while the engines were
   writing. They are in service-data/.db-dumps:

       gunzip -c immich-db.sql.gz    | docker exec -i immich-db    psql -U postgres
       gunzip -c nextcloud-db.sql.gz | docker exec -i nextcloud-db mysql -uroot -p<pass>
       gunzip -c calcom-db.sql.gz    | docker exec -i calcom-db    psql -U calcom

   The SQLite dumps (vaultwarden.db, uptime-kuma.db) are whole database files.
   Stop the service, put the file in place of its live database, remove any
   -wal and -shm beside it, then start the service.

8. Bring services up and check them:

       corex manage repair traefik
       corex manage status
       corex doctor

What the backup does not contain
--------------------------------
- The Prometheus time series, excluded on purpose. Monitoring history is not
  worth 13 GB of a disaster recovery window.
- Docker images. They are pulled again on first start.
- This bundle. Keep it somewhere the server is not.

Traps that will cost you an hour each
-------------------------------------
- Nextcloud can come back in maintenance mode and answer 503 to everything,
  including Traefik. Every occ config command fails while it is set, and a
  configuration run during it looks exactly like success. Check
  `occ config:system:get maintenance` and clear it only after any pending
  schema upgrade has finished.
- A router naming a middleware that does not exist answers 404 rather than
  falling back. If four unrelated services 404 at once, look at whether
  Authelia is running, not at the four.
- Traefik needs CLOUDFLARE_DNS_API_TOKEN to issue certificates here, because
  TLS-ALPN-01 cannot work behind a residential connection. It is in
  docker-configs/traefik/.cf-dns-token in this bundle.
- Restore onto a cold machine, not a hot one. This class of hardware trips at
  TjMax with no log entry, and a restore is a sustained compressing read.

Rotate the bundle whenever a password changes
---------------------------------------------
    sudo corex manage credentials export

RBEOF
}

cmd_credentials() {
    local sub="${1:-}"; shift || true

    case "$sub" in
        export)
            check_root
            command -v gpg >/dev/null 2>&1 \
                || log_error "gpg is not installed. Run: apt-get install -y gnupg"

            local out="${1:-}"
            [[ -z "$out" ]] && out="/root/corex-credentials-$(date +%Y%m%d).tar.gpg"

            # Writing the bundle onto the disk it is meant to survive is the
            # one placement that guarantees it is useless. The repository
            # directory is refused outright rather than warned about.
            local backup_root="/mnt/corex-data/backups"
            [[ -r /etc/corex/backup.conf ]] && . /etc/corex/backup.conf
            case "$(readlink -m "$out")" in
                "$(readlink -m "${BACKUP_ROOT:-$backup_root}")"/*)
                    log_error "Refusing to write the bundle inside the backup repository. The repository cannot be opened without what is in this bundle." ;;
            esac

            local staged missing=() present=() f
            staged="$(mktemp -d)"
            chmod 700 "$staged"
            # A bundle assembled in /tmp with the wrong umask is a credential
            # leak in its own right.
            trap 'rm -rf "${staged:-}"' RETURN

            mkdir -p "${staged}/bundle"
            for f in "${_CRED_EXPORT_FILES[@]}"; do
                if [[ -r "$f" ]]; then
                    install -D -m 600 "$f" "${staged}/bundle/${f#/}"
                    present+=("$f")
                else
                    missing+=("$f")
                fi
            done
            while read -r f; do
                [[ -z "$f" ]] && continue
                install -D -m 600 "$f" "${staged}/bundle/${f#/}"
                present+=("$f")
            done < <(_cred_export_secrets)

            _cred_runbook > "${staged}/bundle/RECOVERY.md"
            chmod 600 "${staged}/bundle/RECOVERY.md"

            {
                echo "CoreX Pro credential bundle"
                echo "created: $(date -Is)"
                echo "host:    $(hostname)"
                echo "version: ${_COREX_VERSION:-unknown}"
                echo ""
                echo "contents:"
                printf '  %s\n' "${present[@]}"
                if (( ${#missing[@]} )); then
                    echo ""
                    echo "absent on this host (not necessarily a problem):"
                    printf '  %s\n' "${missing[@]}"
                fi
            } > "${staged}/bundle/MANIFEST.txt"
            chmod 600 "${staged}/bundle/MANIFEST.txt"

            log_info "Staged ${#present[@]} files, plus the runbook and a manifest."
            echo ""
            echo "  The passphrase is not stored anywhere and cannot be recovered."
            echo "  Choose one you keep with the bundle, in a password manager that"
            echo "  is not the Vaultwarden on this machine."
            echo ""

            local pass=""
            if [[ -n "${COREX_EXPORT_PASSPHRASE:-}" ]]; then
                pass="$COREX_EXPORT_PASSPHRASE"
            elif [[ -t 0 ]]; then
                local pass2=""
                read -rsp "  Passphrase: " pass; echo
                read -rsp "  Again:      " pass2; echo
                [[ "$pass" == "$pass2" ]] || log_error "The two passphrases differ. Nothing was written."
                [[ ${#pass} -ge 12 ]] || log_error "Use at least 12 characters. This is the only thing standing in front of every password on the box."
            else
                log_error "No terminal and no COREX_EXPORT_PASSPHRASE set. Nothing was written."
            fi

            # --batch with the passphrase on a file descriptor, so it is never
            # an argument and never reaches the process table.
            umask 077
            if tar -C "${staged}" -cf - bundle \
                 | gpg --batch --yes --symmetric --cipher-algo AES256 \
                       --s2k-mode 3 --s2k-count 65011712 \
                       --passphrase-fd 3 --output "$out" 3<<< "$pass"
            then
                chmod 600 "$out"
                echo ""
                log_success "Wrote ${out} ($(du -h "$out" | cut -f1))"
                echo ""
                echo "  Move it off this machine. A copy that only exists here is not a copy."
                echo ""
                echo "  Check it before you trust it:"
                echo "    sudo corex manage credentials verify ${out}"
                echo ""
                echo "  Open it anywhere, with no CoreX present:"
                echo "    gpg -d ${out##*/} | tar xf -"
            else
                rm -f "$out"
                log_error "Encryption failed. Nothing was written."
            fi
            ;;

        verify)
            check_root
            local file="${1:-}"
            [[ -n "$file" ]] || log_error "Usage: corex manage credentials verify <bundle.tar.gpg>"
            [[ -r "$file" ]] || log_error "Cannot read ${file}"

            local work
            work="$(mktemp -d)"; chmod 700 "$work"
            trap 'rm -rf "${work:-}"' RETURN

            local pass=""
            if [[ -n "${COREX_EXPORT_PASSPHRASE:-}" ]]; then
                pass="$COREX_EXPORT_PASSPHRASE"
            elif [[ -t 0 ]]; then
                read -rsp "  Passphrase: " pass; echo
            else
                log_error "No terminal and no COREX_EXPORT_PASSPHRASE set."
            fi

            # tar's own complaint is suppressed: on a wrong passphrase gpg
            # emits nothing usable and tar reports "this does not look like a
            # tar archive", which sends the reader after a corrupt file when
            # the passphrase is what was wrong.
            gpg --batch --quiet --decrypt --passphrase-fd 3 "$file" 3<<< "$pass" 2>/dev/null \
                | tar -C "$work" -xf - 2>/dev/null \
                || log_error "Could not decrypt or unpack. Wrong passphrase, or a damaged file."

            echo ""
            log_success "Decrypted and unpacked."
            echo ""
            echo "  Manifest:"
            sed 's/^/    /' "${work}/bundle/MANIFEST.txt" 2>/dev/null | head -40
            echo ""

            # The check that matters. A bundle that unpacks proves only that
            # gpg and tar agree with each other. Whether the Restic password
            # inside it opens the repository is the question a recovery
            # actually asks, and it is answerable now rather than during a
            # disaster.
            local cred="${work}/bundle/root/corex-credentials.txt"
            if [[ -r "$cred" ]]; then
                local rp
                rp="$(cred_get "Restic Backup:" "$cred")"
                if [[ -z "$rp" ]]; then
                    log_warning "No Restic password in the bundled credentials file, so it cannot open the repository."
                else
                    local repo="${BACKUP_ROOT:-/mnt/corex-data/backups}/restic-repo"
                    [[ -r /etc/corex/backup.conf ]] && . /etc/corex/backup.conf \
                        && repo="${BACKUP_ROOT}/restic-repo"
                    if [[ -d "$repo" ]]; then
                        if RESTIC_REPOSITORY="$repo" RESTIC_PASSWORD="$rp" \
                           HOME=/var/lib/corex restic snapshots --latest 1 >/dev/null 2>&1
                        then
                            log_success "The Restic password in this bundle opens the repository."
                        else
                            log_error "The Restic password in this bundle does NOT open the repository. This bundle cannot recover the box."
                        fi
                    else
                        log_warning "No repository at ${repo} on this host, so the password could not be checked against it."
                    fi
                fi
            else
                log_error "The bundle has no credentials file in it, which is the one thing it exists to carry."
            fi
            ;;

        *)
            cat << CREOF

  Credentials that cannot live in the backup

    The Restic repository holds everything else. It cannot hold the
    credentials file, because opening the repository needs the Restic
    password and the only copy of that password is in the file. So the
    credentials leave by a second path: one encrypted bundle you keep
    somewhere the server is not.

    The bundle carries the credentials file, the dashboard guide,
    /etc/corex, /etc/fstab, every per-service secret found beside its
    compose file, and the recovery runbook.

  Usage

    corex manage credentials export [path]
        Write an encrypted bundle. Defaults to
        /root/corex-credentials-YYYYMMDD.tar.gpg

    corex manage credentials verify <path>
        Decrypt it, list what is in it, and check that the Restic password
        inside actually opens the repository.

  Notes

    Rotate it whenever a password changes.
    COREX_EXPORT_PASSPHRASE works for both, for automation.
    Opening it needs nothing but gpg:  gpg -d bundle.tar.gpg | tar xf -

CREOF
            ;;
    esac
}

cmd_help() {
    echo ""
    echo -e "${BOLD}CoreX Pro v2 — Service Manager${NC}"
    cat << HELPEOF

Usage: sudo bash corex-manage.sh <command> [args]

Commands:
  status              Show health of all installed services
  list                List all available and installed services
  add <service>       Install a service that was skipped during setup
  remove <service>    Stop and remove a service (prompts about data)
  enable <service>    Start a stopped service
  disable <service>   Stop a service (data preserved)
  update <service>    Pull latest image + restart
  update --all        Update all installed services
  repair [service]    Force-recreate unhealthy service(s) (no data loss)
  restart <service>   Restart its containers, changing nothing else
  replace <old> <new> Remove one service, install another
  doctor              Full health check + auto-repair
  health              Host hardware health (temp, SMART, dpkg, last shutdown)
  security [check|apply]
                      Audit host security or apply hardening
  os-upgrade          Supervised OS package upgrade (refuses if too hot/unstable)
  mail-setup          Configure Nextcloud outbound SMTP (relay; e.g. Gmail app password)
  storage             Show disk usage breakdown (OS disk, SSD, per-service)
  cold [status|enable|disable] [portainer]  Opt-in wake-on-access
  auto-update [--dry-run]
                      Apply new images to services whose module allows it, watch
                      each for ten minutes and roll back on failure
  cleanup [--dry-run] [--docker-only]
                      Remove unused images and old build cache; optionally skip host cleanup
  lan-setup           Configure LAN fast-path for direct local network access
  network-tune        Diagnose and optimize network for high-speed file transfers
  network-check       Test HTTPS reachability, SSL expiry, and DNS for all services
  video-fix           Rewrap QuickTime video as MP4 so browsers and apps can play it
  self-heal           Install the hardware watchdog and the service healer
  agent [sub]         Action agent behind the dashboard buttons and Telegram bot
                        agent          show state and what it will run
                        agent setup    install the agent and the Telegram bot
                        agent test     prove the socket works, including from
                                       inside the dashboard container
  lan-only [sub]      Restrict a hostname to the local network, or lift it
                        lan-only                 show what is restricted
                        lan-only add <router>    stop publishing it
                        lan-only remove <router> publish it again
  maintenance [sub]   Scheduled backup, cleanup and checks, and what each one did
                        maintenance          show the schedule and the last outcome
                        maintenance setup    install the hourly timer
                        maintenance run [t]  run one task now, or whatever is due
  power [sub]         Wake-on-LAN, the CPU clock ceiling, and how this
                      machine gets switched back on
                        power           show what is set and what is not
                        power wol on    arm the NIC, now and at every boot
                        power wol off   stop it waking on a magic packet
                        power cpu 3000  cap the clock at 3000 MHz, now and at
                                        every boot. Worth 10C on hardware that
                                        cannot sustain its own boost clock
                        power cpu off   remove the ceiling
                        power restart   restart the machine the way that is set
                        power restart-mode power-cycle
                                        restart by switching off and letting
                                        the clock alarm switch it on, for a
                                        board that stays dark after a reboot
                        power restart-mode reboot
                                        back to an ordinary reboot
  io-guard [sub]      Reboot when the system disk stops answering
                        io-guard            state of each watched disk
                        io-guard setup      install or update the guard
                        io-guard enable     or disable
                        io-guard set action reboot|power-cycle|alert
                        io-guard set stall  30-3600 seconds stuck before acting
                        io-guard set grace  120-7200 seconds after boot to wait
  heartbeat [sub]     Tell a service outside the house that this machine is
                      working, so something notices when it stops
                        heartbeat             whether it is set up and beating
                        heartbeat setup URL   send a beat a minute to URL
                        heartbeat test        send one now
                        heartbeat disable     stop and forget the URL
  rescue-boot [sub]   A second boot entry on the data disk, so a boot that
                      cannot see the system disk retries instead of stopping
                        rescue-boot          whether it exists and is proven
                        rescue-boot setup    create or refresh it
                        rescue-boot test     route the next boot through it
                        rescue-boot remove   delete the boot entry
  kuma-seed           Create the Uptime Kuma HTTP checks each installed module
                      declares, adopting any monitor of the same name
  watchdog [sub]      Resource alerting: temp, load, RAM, disk, container health
                        watchdog          show state, thresholds, recent findings
                        watchdog setup    install it and register Kuma monitors
                        watchdog run      run one cycle now and print the result
                        watchdog test     send a real alert to prove the chain works
  disable <svc>[:<component>]  Stop a service, or one container inside it
  enable  <svc>[:<component>]  Start it again, restoring its restart policy
  dashboard-user      Accounts for the dashboard's own login, and the way back
                      in if it ever breaks:
                        dashboard-user list
                        dashboard-user add <user> --email you@example.com
                        dashboard-user passwd <user>
                        dashboard-user totp-reset <user>
                        dashboard-user enable-auth    use the app login
                        dashboard-user disable-auth   restore Traefik basic auth
  credentials [sub]   The one thing the backup cannot hold, because opening
                      the repository needs the password that is in it
                        credentials export [path]  write an encrypted bundle
                        credentials verify <path>  check it opens the repository
  route               Traefik routes for containers CoreX did not deploy:
                        route list
                        route add <hostname> <backend-url>
                        route remove <hostname>

Examples:
  sudo bash corex-manage.sh status
  sudo bash corex-manage.sh add stalwart
  sudo bash corex-manage.sh update --all
  sudo bash corex-manage.sh remove n8n
  sudo bash corex-manage.sh lan-setup
  sudo bash corex-manage.sh network-tune
  sudo bash corex-manage.sh network-check
  sudo bash corex-manage.sh route add crm.example.com http://twenty-server:3000
  sudo bash corex-manage.sh health
  sudo bash corex-manage.sh security check
  sudo bash corex-manage.sh os-upgrade
  sudo bash corex-manage.sh mail-setup
  sudo bash corex-manage.sh dashboard-user add admin --email you@example.com

HELPEOF
}

# ── Main ──────────────────────────────────────────────────────────────────────

main() {
    local cmd="${1:-help}"
    shift || true

    # Read-only commands do not need root, only Docker socket access. The
    # dashboard container runs as nobody on purpose, so requiring root here is
    # why it fell back to deriving health from `docker ps` (disagreeing with
    # `corex doctor`) and why its Storage tab had never worked: main.go
    # discarded the error, so "Run as root" was never shown. Every command
    # that changes anything still goes through check_root below.
    if [[ "$cmd" == "status" && "${1:-}" == "--plain" ]]; then
        _load_config
        cmd_status_plain
        return 0
    fi
    if [[ "$cmd" == "storage" && $EUID -ne 0 ]]; then
        _load_config
        cmd_storage
        return 0
    fi

    check_root
    _load_config

    case "$cmd" in
        status)       cmd_status "${1:-}" ;;
        list)         cmd_list ;;
        add)          cmd_add "$@" ;;
        remove)       cmd_remove "$@" ;;
        enable)       cmd_enable "$@" ;;
        disable)      cmd_disable "$@" ;;
        update)       update_session_run "Service update" cmd_update "$@" ;;
        repair)       cmd_repair "$@" ;;
        replace)      cmd_replace "$@" ;;
        doctor)       cmd_doctor ;;
        health)       cmd_health ;;
        security)     cmd_security "$@" ;;
        os-upgrade)   cmd_os_upgrade "$@" ;;
        mail-setup)   cmd_mail_setup ;;
        storage)      cmd_storage ;;
        disk)         cmd_disk "$@" ;;
        cold)         source "${SCRIPT_DIR}/lib/cold.sh"; cold_manage "$@" ;;
        cleanup)      cmd_cleanup "$@" ;;
        update-everything) update_locked_exec_run "Update everything" cmd_update_everything ;;
        auto-update)  if [[ " $* " == *" --dry-run "* ]]; then cmd_auto_update "$@"; else update_session_run "Automatic update" cmd_auto_update "$@"; fi ;;
        lan-setup)    cmd_lan_setup ;;
        network-tune)  cmd_network_tune ;;
        network-check) cmd_network_check ;;
        video-fix)    cmd_video_fix "$@" ;;
        self-heal)    recovery_install; selfheal_install_update_recovery ;;
        restart)      cmd_restart "$@" ;;
        watchdog)     cmd_watchdog "$@" ;;
        kuma-seed)    kuma_seed_http_monitors ;;
        agent)        cmd_agent "$@" ;;
        power)        cmd_power "$@" ;;
        io-guard)     cmd_io_guard "$@" ;;
        heartbeat)    cmd_heartbeat "$@" ;;
        rescue-boot)  cmd_rescue_boot "$@" ;;
        maintenance)  cmd_maintenance "$@" ;;
        lan-only)     cmd_lan_only "$@" ;;
        dashboard-user) cmd_dashboard_user "$@" ;;
        route)        cmd_route "$@" ;;
        credentials)  cmd_credentials "$@" ;;
        help|--help|-h) cmd_help ;;
        *) echo "Unknown command: ${cmd}"; cmd_help; exit 1 ;;
    esac
}

main "$@"
