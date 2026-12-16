#!/usr/bin/env bash
# Offline smoke test for the Go sandbox toolchain inside a sandbox session.
#
# Run inside an offline sandbox session from a writable workspace directory, in a
# Hull release whose sessions provide /hull-cache and /hull-scratch:
#   bash tests/smoke-go.sh
set -Eeuo pipefail

fail() {
    printf 'go-toolchain smoke test: %s\n' "$*" >&2
    exit 1
}

work=''
cleanup() {
    local status=$?
    if [[ -n "$work" && -e "$work" ]]; then
        chmod -R u+w -- "$work" 2>/dev/null || true
        rm -rf -- "$work"
    fi
    if (( status == 0 )); then
        printf 'Go offline smoke test passed (go%s).\n' "${expected_version:-unknown}"
    fi
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

project_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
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

arch_raw=$(uname -m)
case "$arch_raw" in
    x86_64|amd64) arch='x86_64' ;;
    aarch64|arm64) arch='aarch64' ;;
    *) arch='x86_64' ;;
esac
recipe_file=$project_root/recipes/go.$arch.json
if [[ ! -f "$recipe_file" ]]; then
    recipe_file=$project_root/recipes/go.x86_64.json
fi
[[ -f "$recipe_file" ]] || fail "Could not find the kit recipe file under $project_root/recipes."

expected_version=$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1], encoding="utf-8"))["version"])' "$recipe_file") \
    || fail "Could not read the expected Go version from $recipe_file."

# shellcheck source=/dev/null
. "$env_file"

command -v go >/dev/null 2>&1 || fail "go command is not on PATH after sourcing $env_file."

actual_version=$(go version) || fail "go version failed."
case "$actual_version" in
    *"go$expected_version"*) ;;
    *) fail "Expected go$expected_version from $recipe_file, got: $actual_version" ;;
esac

[[ "${GOTOOLCHAIN:-}" == 'local' ]] || fail "Expected GOTOOLCHAIN=local, got: ${GOTOOLCHAIN:-<unset>}"
[[ "${GOTELEMETRY:-}" == 'off' ]] || fail "Expected GOTELEMETRY=off, got: ${GOTELEMETRY:-<unset>}"
[[ "${GOPATH:-}" == '/hull-cache/go' ]] || fail "Expected GOPATH=/hull-cache/go, got: ${GOPATH:-<unset>}"
[[ "${GOCACHE:-}" == '/hull-scratch/go-build' ]] || fail "Expected GOCACHE=/hull-scratch/go-build, got: ${GOCACHE:-<unset>}"
[[ "${GOTMPDIR:-}" == '/hull-scratch' ]] || fail "Expected GOTMPDIR=/hull-scratch, got: ${GOTMPDIR:-<unset>}"

# Create the temporary module in the writable workspace; GOTMPDIR comes from the recipe.
work=$(mktemp -d "$PWD/.go-smoke.XXXXXX") || fail "Could not create a temporary directory in $PWD."
mkdir -p -- "$work/mod"

cat > "$work/mod/go.mod" <<'EOF'
module example.com/gosmoke

go 1.27
EOF

cat > "$work/mod/main.go" <<'EOF'
package main

import "fmt"

func message() string {
	return "go-smoke-ok"
}

func main() {
	fmt.Println(message())
}
EOF

cat > "$work/mod/main_test.go" <<'EOF'
package main

import "testing"

func TestMessage(t *testing.T) {
	if got := message(); got != "go-smoke-ok" {
		t.Fatalf("unexpected message: %q", got)
	}
}
EOF

(cd -- "$work/mod" && go test ./...) || fail "go test failed offline (GOTMPDIR=$GOTMPDIR)."
(cd -- "$work/mod" && go build -o "$work/gosmoke" .) || fail "go build failed offline."
output=$("$work/gosmoke") || fail "Executing the compiled Go binary failed."
[[ "$output" == 'go-smoke-ok' ]] || fail "Unexpected binary output: $output"
# The second go run executes the binary that the first one stored in GOCACHE.
for run in 1 2; do
    output=$(cd -- "$work/mod" && go run .) || fail "go run $run failed offline (GOCACHE=$GOCACHE)."
    [[ "$output" == 'go-smoke-ok' ]] || fail "Unexpected go run $run output: $output"
done
