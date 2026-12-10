#!/usr/bin/env bats
# remove and add fail honestly; Kuma accepts 403 for a LAN-only router.

setup() {
    REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
    T="$(mktemp -d)"
    export DATA_ROOT="$T/data" DOCKER_ROOT="$T/compose" SCRIPT_DIR="$T/repo"
    mkdir -p "$DATA_ROOT" "$DOCKER_ROOT" "$SCRIPT_DIR/lib/services"
    export COREX_MAINT_STATE="$T/maintenance.json"
    # The functions under test, lifted out of corex-manage.sh.
    for fn in _top_dirs _add_rollback cmd_add _backup_recent cmd_remove; do
        awk -v fn="$fn" '$0 ~ "^"fn"\\(\\) \\{" {f=1} f {print} f && /^}/ {exit}' \
            "$REPO_ROOT/corex-manage.sh" >> "$T/fns.sh"
    done
    cat > "$T/harness.sh" <<'H'
log_info() { :; }; log_success() { :; }; log_step() { :; }
log_warning() { echo "WARN $*"; }
log_error() { echo "ERR $*"; exit 1; }
ufw_revoke() { echo "REVOKED $*" >> "$T/calls"; }
docker() { echo "DOCKER $*" >> "$T/calls"; return 0; }
_run_service_fn() {
    local module="$SCRIPT_DIR/lib/services/$1.sh"
    source "$module"
    declare -f "$1_$2" >/dev/null || return 0
    "$1_$2"
}
state_service_is_installed() { [[ -f "$T/installed" ]]; }
state_service_removed() { rm -f "$T/installed"; }
state_service_installed() { touch "$T/installed"; }
kuma_seed_http_monitors() { :; }
H
    cat >> "$T/harness.sh" < "$T/fns.sh"
    export T
}

teardown() { rm -rf "$T"; }

_module() {  # name, extra body
    cat > "$SCRIPT_DIR/lib/services/$1.sh" <<M
SERVICE_NAME=$1
SERVICE_FIREWALL_SPECS=("9999/tcp")
$2
M
}

_run() { bash -c "source '$T/harness.sh'; $*"; }

@test "remove without a terminal and without --yes refuses" {
    touch "$T/installed"; _module foo 'foo_destroy() { :; }'
    run _run "cmd_remove foo < /dev/null"
    [ "$status" -ne 0 ]
    [[ "$output" == *"without a terminal"* ]]
    [ -f "$T/installed" ]
}

@test "--delete-data refuses with a missing backup" {
    touch "$T/installed"; _module foo 'foo_destroy() { echo DESTROYED; }'
    run _run "cmd_remove foo --yes --delete-data < /dev/null"
    [ "$status" -ne 0 ]
    [[ "$output" == *"26 hours"* ]]
    [[ "$output" != *DESTROYED* ]]
}

@test "--delete-data refuses with an old backup" {
    touch "$T/installed"; _module foo 'foo_destroy() { echo DESTROYED; }'
    echo '{"tasks":{"backup":{"last":1000,"state":"ok"}}}' > "$COREX_MAINT_STATE"
    run _run "cmd_remove foo --delete-data --yes < /dev/null"
    [ "$status" -ne 0 ]
    [[ "$output" != *DESTROYED* ]]
}

@test "--delete-data with a recent backup deletes exactly the service paths" {
    touch "$T/installed"; _module foo 'foo_destroy() { :; }'
    mkdir -p "$DATA_ROOT/foo" "$DATA_ROOT/foo-db" "$DOCKER_ROOT/foo"
    echo "{\"tasks\":{\"backup\":{\"last\":$(date +%s),\"state\":\"ok\"}}}" > "$COREX_MAINT_STATE"
    run _run "cmd_remove foo --yes --delete-data < /dev/null"
    [ "$status" -eq 0 ]
    [ ! -d "$DATA_ROOT/foo" ]
    [ -d "$DATA_ROOT/foo-db" ]
    [ ! -f "$T/installed" ]
}

@test "a module without destroy is a failure" {
    touch "$T/installed"; _module foo ''
    run _run "cmd_remove foo --yes < /dev/null"
    [ "$status" -ne 0 ]
    [[ "$output" == *"no foo_destroy"* ]]
    [ -f "$T/installed" ]
}

@test "add rolls back when deploy fails" {
    _module foo 'foo_dirs() { mkdir -p "$DATA_ROOT/foo" "$DOCKER_ROOT/foo"; }
foo_deploy() { touch "$DOCKER_ROOT/foo/docker-compose.yml"; state_service_installed; return 1; }'
    run _run "cmd_add foo"
    [ "$status" -ne 0 ]
    [[ "$output" == *"Rolled back"* ]]
    grep -q "DOCKER compose -f $DOCKER_ROOT/foo/docker-compose.yml down" "$T/calls"
    grep -q "REVOKED 9999/tcp" "$T/calls"
    [ ! -d "$DATA_ROOT/foo" ]
    [ ! -d "$DOCKER_ROOT/foo" ]
    [ ! -f "$T/installed" ]
}

@test "add rollback keeps a directory that already existed" {
    mkdir -p "$DATA_ROOT/foo"; echo keep > "$DATA_ROOT/foo/x"
    _module foo 'foo_deploy() { return 1; }'
    run _run "cmd_add foo"
    [ "$status" -ne 0 ]
    [ -f "$DATA_ROOT/foo/x" ]
}

@test "kuma accepts 403 for a LAN-only router and only for it" {
    run bash -c "source '$REPO_ROOT/lib/kuma.sh'
        printf 'Portainer\thttps://portainer.x.test\t[\"200-299\",\"302\"]\nOther\thttps://o.x.test\t[\"200-299\"]\n' \
        | KUMA_LAN_ONLY='portainer' _kuma_gated_codes"
    [ "$status" -eq 0 ]
    [[ "$output" == *'portainer.x.test'$'\t''["200-299","302","403"]'* ]]
    [[ "$output" == *'o.x.test'$'\t''["200-299"]'* ]]
}

@test "kuma accepts 401 for a router behind Authelia" {
    run bash -c "source '$REPO_ROOT/lib/kuma.sh'
        printf 'Grafana\thttps://grafana.x.test\t[\"200-299\",\"302\"]\nOther\thttps://o.x.test\t[\"200-299\"]\n' \
        | KUMA_PROTECT='grafana n8n' _kuma_gated_codes"
    [ "$status" -eq 0 ]
    [[ "$output" == *'grafana.x.test'$'\t''["200-299","302","401"]'* ]]
    [[ "$output" == *'o.x.test'$'\t''["200-299"]'* ]]
}
