# Design

## Context

See [proposal.md](proposal.md) for motivation and scope.

This repository is the first language-ecosystem kit extracted from `sandbox-container/setup/toolchain-catalog/`. It follows the zero-build operator kit pattern established by `rocky9-systemd-toolchain` (no `Containerfile`; pinned upstream sources installed into a host config directory outside every sandbox workspace), extended with two capabilities required by language toolchains:

1. **Architecture-keyed recipes (`recipes/go.<arch>.json`)** so `x86_64` and future `aarch64` variants live cleanly in one generic `go-toolchain` repository without changing installer scripts.
2. **Optional Go dependency mirror profile generation (`--module-prefix` / `-ModulePrefix`)** aligned with `sandbox-container` (`sandbox-ref-38+`), where Go mirror profiles require explicit `module_prefixes`, support a separate `sumdb` origin (`https://sum.golang.org/`), and enforce strict non-group-writable ancestor permissions (`trusted()`) on native Linux/WSL2.

## Goals / Non-Goals

**Goals:**
- Keep installation 100% zero-build and engine-free (`build.sh` and `build.ps1` never invoke `podman` or access the network).
- Preserve the security boundary between offline toolchains (`--container-toolchain add`) and approved network upstreams (`--container-mirror add`): the kit never bundles wildcard Go prefixes and never mutates sandbox libraries directly.
- Match the exact validation grammar of `sandbox-container/network/mirror_policy.py` and `setup/mirrors.py` (`trusted()` directory permissions, `NAME`, `SEGMENT`, `hostname`, `module_prefixes`, `probe_path`, `sumdb`) so generated mirror profiles never fail silently at wrapper registration time.
- Establish a clean, well-tested template (scripts, layout, LF line endings, unit tests, and session smoke tests) that can be replicated for `jvm-toolchain`, `node-toolchain`, `python-toolchain`, and `rust-toolchain`.

**Non-Goals:**
- Modifying `sandbox-container` or its sibling wrappers (removing bundled catalogs is deferred to Phase 2 after `support-macos-podman-machine` merges).
- Shipping an unverified `aarch64` Go recipe digest (that will be added once verified on real ARM64 Linux / Apple Silicon).
- Bundling third-party Go linters, LSP servers, or custom container images in this initial extraction (can be added later on top of this standalone kit).

## Decisions

### D1. Zero-build architecture-keyed recipe layout (`recipes/go.<arch>.json`)
Store the reviewed Go toolchain recipe at `recipes/go.x86_64.json`, retaining exact content parity with `sandbox-container` (`sandbox-ref-38` `setup/toolchain-catalog/go.json`: Go `1.27.4`, digest-pinned `docker.io/library/golang@sha256:4fa7c968ba93f1635670522dbb01a2c78150443e1385746924566079f36570ea`, `/usr/local/go`, `registries: ["go"]`, `default: true`).

- *Why:* Keeping recipes under `recipes/go.<arch>.json` lets `build.sh` and `build.ps1` auto-detect host architecture (`uname -m` on Unix; `PROCESSOR_ARCHITECTURE` / `RuntimeInformation.OSArchitecture` on Windows, normalizing `amd64 -> x86_64` and `arm64 -> aarch64`) and support `--arch` / `-Arch` overrides cleanly. Adding `aarch64` later is a single reviewed JSON file with zero script changes.
- *Alternative considered:* Single `go.json` in the repo root (like `rocky9-systemd.json`). Rejected because language toolchains require explicit per-architecture pins (archive SHA-256s or verified platform images) for Apple Silicon / ARM64 support.

### D2. Operator-scoped Go mirror profile generation via `--module-prefix` / `-ModulePrefix`
Keep `mirrors/go.template.json` inside the kit as a readable reference, and generate an installable mirror profile `<mirror-name>-mirror-<revision>.json` (default `go-mirror-1.json`) only when the operator passes one or more `--module-prefix` / `-ModulePrefix` flags. Optional flags:
- `--probe-path` / `-ProbePath`: explicit Go index path (useful when the first `module_prefix` is an organization prefix like `github.com/google` rather than a full module path; otherwise `sandbox-container` defaults to `<escaped first prefix>/@v/list`).
- `--mirror-name` / `-MirrorName`: profile name (default `go`, matching `registries: ["go"]` in the toolchain recipe).
- `--mirror-default` / `-MirrorDefault`: set `"default": true` instead of the safe default `"default": false` (noting that when `go` is an eligible default toolchain declaring `"registries": ["go"]`, `sandbox-container` automatically selects an installed profile named `go` in `mirror`/`provider` sessions even when the profile has `"default": false`).

- *Why:* `sandbox-container/network/mirror_policy.py` deliberately forbids wildcard or empty `module_prefixes` for Go upstreams. Writing a placeholder file into `~/.config/go-toolchain/` would either fail validation or tempt operators into approving unsafe prefixes. Generating the profile only from explicit operator prefixes preserves least privilege while making setup one command.
- *Alternative considered:* Pre-populating a sample prefix like `golang.org/x/text` by default. Rejected because silently approving an external module prefix the operator did not ask for violates explicit egress approval.

### D3. Mirror validation parity and `0700` output directory for `trusted()`
On Linux/WSL2, `--container-mirror add <file>` calls `setup/common.py:trusted(path)`, which checks that the file and every ancestor directory are caller-owned or root-owned and not writable by group or others (`mode & 0o022 == 0`), and that the file is a regular file with `st_nlink == 1` and no symlinks through untrusted parents.

- `build.sh` creates `$recipe_dir` with `umask 077` (`mkdir -p` + `chmod 0700 "$recipe_dir"`), verifies via Python `os.stat` that `$recipe_dir` and every ancestor satisfy `uid in (0, getuid())` and `(mode & 0o022) == 0` (failing fast before writing when `--recipe-dir` is under a world- or group-writable directory like `/tmp` or a `0775` shared directory), and atomically writes files with `0600` (or `0644`, non-group-writable) via `mktemp` + `mv -f`.
- Both `build.sh` and `build.ps1` enforce the exact `mirror_policy.py` grammar for `mirror-name`, `module-prefix` (strict lowercase DNS hostname without trailing dot/IP/wildcard + valid path segments matching `[A-Za-z0-9._+~-]+`, no `.`/`..`, bounded to 64 unique entries and 512 chars each), and `probe-path` (non-empty, `<= 4096`, no leading `/`, ASCII control-free).
- On Windows, `build.ps1` uses local drive-letter validation (matching `rocky9-systemd-toolchain/build.ps1` and `setup/mirrors.py:windows_drive_input`), atomic `[IO.File]::Replace` / `Move`, and UTF-8 without BOM (`[Text.UTF8Encoding]::new($false)`), because Windows PowerShell 5.1's `Set-Content -Encoding UTF8` adds a BOM that breaks strict UTF-8 JSON parsers!

### D4. Dual registration commands and `register_dir` selection
Keep the exact `register_dir` heuristic proven in `rocky9-systemd-toolchain`: use `$kit` unless `$recipe_dir` lies inside `$(dirname "$kit")` (for instance, when the kit is cloned directly inside `~` or `C:\Users\<me>`), in which case use `$kit/tests`. Print separate commands:
1. Toolchain registration: `sandbox-container --container-toolchain add <recipe>`
2. Optional mirror registration (only when `--module-prefix` was supplied): `sandbox-container --container-mirror add <mirror-profile>` and `sandbox-container --container-mirror verify <mirror-name>`.
Without `--module-prefix`, print a concise hint showing how to rerun with `--module-prefix` to generate a Go mirror profile.

### D5. Two-tier session smoke tests and offline host unit tests
- `tests/smoke-go.sh`: runs inside an offline sandbox session (`--network=none`), loads `/toolchains/go/env.sh`, checks `go version` against `recipes/go.<arch>.json` (or `go` version prefix), verifies `GOTOOLCHAIN=local`, `GOTELEMETRY=off`, `GOCACHE=/tmp/go-build`, `GOPATH=/tmp/go`, creates a disposable module + `.gotmp` directory inside the current workspace (testing the `/tmp` `noexec` workaround), runs `go test ./...` and `go build` + executes the binary, and removes its temporary directory on `EXIT`.
- `tests/smoke-go-mirror.sh`: runs inside a `mirror` or `provider` session (opt-in, requires active Go mirror profile), verifies `GOPROXY` points to `http://127.0.0.1:` and `GOSUMDB` is not `off`, resolves an approved module (default `github.com/google/uuid`, overridable via arg 1) with `go get` and verifies checksum verification stays active, confirms an unapproved module (default `github.com/pkg/errors`, overridable via arg 2) fails, and cleans up on `EXIT`.
- `tests/test_build_sh.py` (Python stdlib `unittest`): tests `build.sh` end-to-end in isolated temporary directories (including `trusted()` ancestor failure, root check via `BUILD_SH_TEST_UID` or fake/behavior test, inside-kit refusal, home-parent `tests` fallback, atomic replace, `--arch`, `--module-prefix` validation/dedup/rejection, `--probe-path`, `--mirror-name`, `--mirror-default`, JSON compatibility with `sandbox-container` policy rules, LF line endings, and `README.md` checks).
- `tests/build_ps1_tests.ps1`: tests `build.ps1` on Windows PowerShell 5.1 / PowerShell 7 (and `pwsh` on Linux if available), mirroring the same cases plus Windows drive-letter, UNC rejection, UTF-8-no-BOM verification, and apostrophe/space path quoting.

## Risks / Trade-offs

- [User's `~/.config` directory already has group-writable mode `0775` on `umask 0002` distros] → Mitigation: `build.sh` checks every ancestor of `$recipe_dir` before writing and prints a clear actionable message (`chmod 700 ~/.config` or `--recipe-dir`) instead of letting `--container-mirror add` fail later with a generic error.
- [PowerShell 5.1 writes UTF-8 with BOM by default or escapes `/` weirdly in `ConvertTo-Json`] → Mitigation: `build.ps1` writes JSON explicitly via `[IO.File]::WriteAllText(..., [Text.UTF8Encoding]::new($false))` with LF line endings and verifies generated JSON parses cleanly with no BOM.
- [Operator passes an organization prefix like `github.com/google` as first `--module-prefix` without `--probe-path`] → Mitigation: `README.md` documents `--probe-path` explicitly for organization prefixes, and `--container-mirror verify` reports the exact probe failure without corrupting the installed profile.
- [macOS Apple Silicon host runs `./build.sh` before an `aarch64` Go recipe is pinned] → Mitigation: `build.sh` normalizes `arm64` to `aarch64`, fails fast before writing anything, lists available architectures (`x86_64`), and points to `README.md`.

## Migration Plan

1. Implement and validate `go-toolchain` as a standalone repository (`build.sh`, `build.ps1`, `recipes/go.x86_64.json`, `mirrors/go.template.json`, tests, `README.md`).
2. Test `build.sh` / `build.ps1` registration and `tests/smoke-go.sh` + `tests/smoke-go-mirror.sh` against real wrappers on `sandbox-ref-38` (native Linux/WSL2 and Windows Podman Machine).
3. Removal of `sandbox-container/setup/toolchain-catalog/go.json` occurs separately in Phase 2 after all standalone ecosystem repos exist and `support-macos-podman-machine` is merged. Rollback during Phase 1 is trivial because `sandbox-container` is untouched.
