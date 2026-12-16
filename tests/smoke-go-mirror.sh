#!/usr/bin/env bash
# Mirror-mode smoke test for Go module downloads and checksum verification
# inside a sandbox session configured with mirror or provider networking.
#
# Usage (inside a sandbox session):
#   bash tests/smoke-go-mirror.sh [approved-module] [denied-module]
#
# Defaults:
#   approved-module: github.com/google/uuid
#   denied-module:   github.com/pkg/errors
set -Eeuo pipefail

fail() {
    printf 'go-toolchain mirror smoke test: %s\n' "$*" >&2
    exit 1
}

approved=${1:-github.com/google/uuid}
denied=${2:-github.com/pkg/errors}
work=''

cleanup() {
    local status=$?
    if [[ -n "$work" && -e "$work" ]]; then
        chmod -R u+w -- "$work" 2>/dev/null || true
        rm -rf -- "$work"
    fi
    if (( status == 0 )); then
        printf 'Go mirror smoke test passed (approved=%s, denied=%s, GOSUMDB=%s).\n' \
            "$approved" "$denied" "${GOSUMDB:-<unset>}"
    fi
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# The recipe keeps the module cache in /hull-cache and the build cache and GOTMPDIR in
# /hull-scratch, which Hull sessions provide from the release that added them.
if [[ "${HULL_CACHE_DIR:-}" != /hull-cache || "${HULL_SCRATCH_DIR:-}" != /hull-scratch ]]; then
    fail 'requires a Hull release whose sessions set HULL_CACHE_DIR=/hull-cache and HULL_SCRATCH_DIR=/hull-scratch; see the README prerequisites'
fi

toolchains_root=${HULL_TOOLCHAINS_MOUNT:-/toolchains}
env_file=$toolchains_root/go/env.sh

if [[ ! -r "$env_file" ]]; then
    fail "Go toolchain is unavailable ($env_file not found). Register go-<version>.json with --hull-toolchain add on the host (see README.md)."
fi

# shellcheck source=/dev/null
. "$env_file"

command -v go >/dev/null 2>&1 || fail "go command is not on PATH after sourcing $env_file."

case "${GOPROXY:-}" in
    http://127.0.0.1:*) ;;
    *) fail "GOPROXY is not pointing at the local sandbox mirror (got: ${GOPROXY:-<unset>}). Start a mirror or provider session with an active Go mirror profile (see README.md)." ;;
esac

if [[ -z "${GOSUMDB:-}" || "${GOSUMDB}" == 'off' ]]; then
    fail "GOSUMDB must remain enabled for checksum verification (got: ${GOSUMDB:-<unset>})."
fi

work=$(mktemp -d "$PWD/.go-mirror-smoke.XXXXXX") || fail "Could not create a temporary directory in $PWD."
# Fresh caches, so that modules already in the persistent /hull-cache module cache
# cannot satisfy the requests without the mirror.
mkdir -p -- "$work/gotmp" "$work/gopath" "$work/gomodcache" "$work/gocache" "$work/mod"
export GOTMPDIR="$work/gotmp"
export GOPATH="$work/gopath"
export GOMODCACHE="$work/gomodcache"
export GOCACHE="$work/gocache"

(cd -- "$work/mod" && go mod init example.com/gomirrorsmoke >/dev/null 2>&1) \
    || fail "go mod init failed."

if ! (cd -- "$work/mod" && go get "$approved"); then
    fail "go get $approved failed through $GOPROXY with GOSUMDB=$GOSUMDB."
fi

if (cd -- "$work/mod" && go get "$denied" >/dev/null 2>&1); then
    fail "Negative control failed: unapproved module $denied unexpectedly succeeded."
fi
