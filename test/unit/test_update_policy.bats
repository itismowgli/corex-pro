#!/usr/bin/env bats
# Every service module declares how it is updated.

@test "every module declares a valid SERVICE_UPDATE_POLICY" {
    local root f p
    root="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
    for f in "${root}"/lib/services/*.sh; do
        p="$(sed -n 's/^SERVICE_UPDATE_POLICY="\([a-z-]*\)".*/\1/p' "$f" | head -1)"
        case "$p" in
            auto|backup-first|manual) ;;
            *) echo "${f##*/}: invalid or missing policy '${p}'"; false ;;
        esac
    done
}
