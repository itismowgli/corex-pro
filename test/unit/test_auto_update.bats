#!/usr/bin/env bats
# The nightly update waits for a slow start, rolls back a crash, and leaves
# alone a service that was not healthy before it began.

setup() {
    REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
    T="$(mktemp -d)"
    export DOCKER_ROOT="$T/compose" SCRIPT_DIR="$T/repo" T
    mkdir -p "$DOCKER_ROOT/foo" "$SCRIPT_DIR/lib/services"
    echo "image: img:1" > "$DOCKER_ROOT/foo/docker-compose.yml"
    echo 'SERVICE_UPDATE_POLICY="auto"' > "$SCRIPT_DIR/lib/services/foo.sh"
    for fn in _service_update_policy _autoupdate_inspect _autoupdate_images _autoupdate_restarts _autoupdate_healthy cmd_auto_update _autoupdate_rollback; do
        awk -v fn="$fn" '$0 ~ "^"fn"\\(\\) \\{" {f=1; print; if ($0 ~ /}$/) exit; next} f {print} f && /^}/ {exit}' \
            "$REPO_ROOT/corex-manage.sh" >> "$T/fns.sh"
    done
    cat > "$T/harness.sh" <<'H'
log_info() { echo "INFO $*"; }; log_success() { echo "OK $*"; }; log_step() { :; }
log_warning() { echo "WARN $*"; }
state_list_installed() { echo foo; }
state_service_is_enabled() { return 0; }
_autoupdate_state() { echo update; }
_autoupdate_event() { echo "EVENT $*" >> "$T/calls"; }
_update_single() { echo "UPDATED $1" >> "$T/calls"; echo "image: img:2" > "$DOCKER_ROOT/foo/docker-compose.yml"; }
compose_up_enabled() { echo "RECREATED $1" >> "$T/calls"; }
sleep() { :; }
# One status per call, from $T/status; the last line repeats.
_run_service_fn() {
    local n; n=$(cat "$T/n" 2>/dev/null || echo 0); echo $((n + 1)) > "$T/n"
    sed -n "$((n + 1))p" "$T/status" | grep . || tail -1 "$T/status"
}
docker() {
    case "$*" in
        "compose -f "*" ps -aq") echo c1 ;;
        *"{{.Id}}|"*) echo "c1|img:1|sha-old" ;;
        *State.Status*) echo "c1 $(cat "$T/restarts") running 0" ;;
        *RestartCount*) echo "c1 $(cat "$T/restarts")"; [[ -f "$T/bump" ]] && echo 1 > "$T/restarts" ;;
        "tag "*) [[ -f "$T/notag" ]] && return 1; echo "DOCKER $*" >> "$T/calls" ;;
    esac
}
H
    cat "$T/fns.sh" >> "$T/harness.sh"
    echo 0 > "$T/restarts"
    export COREX_AUTOUPDATE_WATCH_S=90 COREX_AUTOUPDATE_POLL_S=30
}

teardown() { rm -rf "$T"; }

_run() { bash -c "source '$T/harness.sh'; cmd_auto_update"; }

@test "a slow start is waited for, not rolled back" {
    printf 'HEALTHY\nUNHEALTHY\nUNHEALTHY\nHEALTHY\n' > "$T/status"
    run _run
    [ "$status" -eq 0 ]
    grep -q "EVENT foo ok" "$T/calls"
    ! grep -q "RECREATED" "$T/calls"
}

@test "still unhealthy when the watch ends is rolled back to the old image" {
    printf 'HEALTHY\nUNHEALTHY\n' > "$T/status"
    run _run
    [ "$status" -eq 1 ]
    grep -q "DOCKER tag sha-old img:1" "$T/calls"
    grep -q "RECREATED foo" "$T/calls"
    grep -q "EVENT foo rolled-back" "$T/calls"
}

@test "a restart during the watch rolls back at once" {
    printf 'HEALTHY\n' > "$T/status"
    # The baseline reads 0; every check after it reads 1.
    touch "$T/bump"
    run _run
    [ "$status" -eq 1 ]
    grep -q "EVENT foo rolled-back a container restarted" "$T/calls"
}

@test "a service not healthy before the update is left alone" {
    printf 'SLEEPING\n' > "$T/status"
    run _run
    [ "$status" -eq 0 ]
    [ ! -f "$T/calls" ] || ! grep -q "UPDATED" "$T/calls"
}

@test "a rollback puts back the compose file the update regenerated" {
    printf 'HEALTHY\nUNHEALTHY\n' > "$T/status"
    run _run
    [ "$status" -eq 1 ]
    grep -qx "image: img:1" "$DOCKER_ROOT/foo/docker-compose.yml"
    [ ! -e "$DOCKER_ROOT/foo/docker-compose.yml.pre-update" ]
}

@test "a rollback whose old image is gone says so" {
    printf 'HEALTHY\nUNHEALTHY\n' > "$T/status"
    touch "$T/notag"
    run _run
    [ "$status" -eq 1 ]
    grep -q "EVENT foo rollback-failed" "$T/calls"
    ! grep -q "EVENT foo rolled-back" "$T/calls"
}

@test "a success leaves no copy of the old compose file" {
    printf 'HEALTHY\n' > "$T/status"
    run _run
    [ "$status" -eq 0 ]
    [ ! -e "$DOCKER_ROOT/foo/docker-compose.yml.pre-update" ]
}

@test "a policy with a trailing comment still reads" {
    echo 'SERVICE_UPDATE_POLICY="backup-first"   # snapshot first' > "$SCRIPT_DIR/lib/services/foo.sh"
    run bash -c "source '$T/harness.sh'; _service_update_policy foo"
    [ "$output" = "backup-first" ]
}
