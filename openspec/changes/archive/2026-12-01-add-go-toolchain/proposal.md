# Proposal

## Why

Maintaining the Go toolchain recipe inside `sandbox-container` couples every Go release bump, architecture variant (`x86_64`, future `aarch64`), and operator guidance update to a full `sandbox-ref-N` release cycle, propagation across all five sibling wrappers, and re-running `--container-setup`. Making `go-toolchain` an independent project aligns Go with the existing standalone toolchain kits (`rocky9-systemd-toolchain`, `al2023-systemd-toolchain`, `ubuntu-24.04-systemd-toolchain`, `docgen-toolchain`) and lets the kit deliver both the pinned Go toolchain recipe and an operator-scoped Go dependency mirror profile (`proxy.golang.org` + `sum.golang.org`) together while preserving the security boundary between offline toolchains and approved network mirrors.

## What Changes

- Publish the pinned Go `1.27.4` relocatable toolchain recipe (`recipes/go.x86_64.json`, schema 2) extracting `/usr/local/go` from digest-pinned `docker.io/library/golang@sha256:4fa7c968ba93f1635670522dbb01a2c78150443e1385746924566079f36570ea`, setting `GOTOOLCHAIN=local`, `GOTELEMETRY=off`, `GOCACHE=/tmp/go-build`, `GOPATH=/tmp/go`, `default: true`, `registries: ["go"]`, offline check `["go", "version"]`, and operator/agent notes for `GOTMPDIR` and mirror usage.
- Publish a documented reference Go mirror profile template (`mirrors/go.template.json`) configured for `https://proxy.golang.org/` and separate `sumdb` origin `https://sum.golang.org/` without pre-approving wildcard module prefixes.
- Provide zero-build host installation scripts `build.sh` (native Linux, standalone WSL2, and macOS) and `build.ps1` (Windows PowerShell 5.1 and 7) that:
  - select the target Linux architecture (`--arch` / `-Arch`, auto-detected with `amd64 -> x86_64` and `arm64 -> aarch64`, failing cleanly when no reviewed recipe exists for the selected architecture);
  - atomically install `go-<version>.json` outside the kit (`${XDG_CONFIG_HOME:-$HOME/.config}/go-toolchain/` with mode `0700` on Unix for sandbox `trusted()` mirror checks, or `%LOCALAPPDATA%\go-toolchain\` on Windows, overridable via `--recipe-dir` / `-RecipeDir`);
  - optionally generate and atomically install a validated Go mirror profile (`<mirror-name>-mirror-<revision>.json`, default name `go`, `default: false` unless opted in) when the operator passes one or more `--module-prefix` / `-ModulePrefix` values (with optional `--probe-path` / `-ProbePath`);
  - print separate registration commands (`--container-toolchain add <recipe>` and, when generated, `--container-mirror add <profile>` plus `--container-mirror verify <name>`) from a wrapper-accepted registration directory without mutating sandbox libraries directly.
- Add an offline sandbox session smoke test (`tests/smoke-go.sh`), an optional mirror-mode session smoke test (`tests/smoke-go-mirror.sh`) covering approved module downloads with `GOSUMDB=sum.golang.org` and unapproved module denial, and automated host tests for `build.sh`, `build.ps1`, recipe/template validation, and `README.md`.
- Add operator documentation (`README.md`) covering native Linux, standalone WSL2, Windows Podman Machine, and macOS architecture status, plus `.gitignore` and `.gitattributes` enforcing LF line endings.

## Capabilities

### New Capabilities
- `go-toolchain`: Standalone Go toolchain recipe distribution, optional operator-scoped Go dependency mirror profile generation (`proxy.golang.org` + `sum.golang.org`), cross-platform host installation scripts (`build.sh`, `build.ps1`), operator documentation, and offline/mirror session smoke tests for the shared sandbox libraries.

### Modified Capabilities
<!-- None: greenfield repository with no pre-existing specs. -->

## Impact

- Scoped entirely to the new standalone `go-toolchain` repository; `sandbox-container` and sibling wrappers are not modified in this change (removal of bundled catalogs from `sandbox-container` is planned separately in Phase 2 after `support-macos-podman-machine` lands).
- Compatible with every wrapper sharing the host toolchain and mirror libraries (`sandbox-container`, `claude-container`, `codex-container`, `opencode-container`, `pi-container`, `antigravity-container`). The generated Go mirror profile with separate `sumdb` origin targets wrappers on `sandbox-ref-38` or later.
- Zero container image builds on the host during kit installation; `--container-toolchain add` pulls only the digest-pinned `golang` image on demand, and `--container-mirror add` remains an explicit operator approval step.
