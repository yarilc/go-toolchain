# Spec Delta

## MODIFIED Requirements

### Requirement: Publish a pinned Go toolchain recipe
The project SHALL publish schema 2 relocatable toolchain recipes named `go` under `recipes/go.<arch>.json`, providing both `recipes/go.x86_64.json` and `recipes/go.aarch64.json`. Each recipe SHALL extract `/usr/local/go` from a digest-pinned `docker.io/library/golang@sha256:` image, expose `bin`, set `GOTOOLCHAIN=local`, `GOTELEMETRY=off`, `GOCACHE=/tmp/go-build`, and `GOPATH=/tmp/go`, declare `registries: ["go"]`, `default: true`, offline check `["go", "version"]`, and agent notes for `GOTMPDIR` and mirror setup.

#### Scenario: Recipe pins Go 1.27.4 by OCI digest
- **WHEN** an operator or test inspects `recipes/go.x86_64.json`
- **THEN** it conforms to sandbox toolchain schema 2, references `docker.io/library/golang@sha256:4fa7c968ba93f1635670522dbb01a2c78150443e1385746924566079f36570ea` path `/usr/local/go`, declares `registries: ["go"]`, and passes the sandbox offline check `go version`

#### Scenario: Recipe pins Go 1.27.4 for aarch64 by OCI digest
- **WHEN** an operator or test inspects `recipes/go.aarch64.json`
- **THEN** it conforms to sandbox toolchain schema 2, references the verified `linux/arm64/v8` manifest `docker.io/library/golang@sha256:8d18482ddade3123e2288535ea760ac7027541b54b3e655802327607306f5da9` path `/usr/local/go`, declares `registries: ["go"]`, and keeps the same version, environment, notes, and offline check as `recipes/go.x86_64.json`

#### Scenario: Register with any shared wrapper
- **WHEN** an operator runs the printed `--container-toolchain add <recipe>` command with any sandbox wrapper on native Linux, standalone WSL2, Windows Podman Machine, or Apple Silicon macOS
- **THEN** `/toolchains/go` is installed into the shared toolchain library, verified offline against the wrapper's runtime image, and listed in `/toolchains/toolchains.md`

### Requirement: Install the recipe outside the kit
`build.sh` (Linux, standalone WSL2, macOS) and `build.ps1` (Windows PowerShell 5.1 and 7) SHALL install the architecture-matched recipe without calling Podman or building images. Each SHALL support `--arch`/`-Arch` (auto-detected, normalizing `amd64` and `arm64`), atomically write `go-<version>.json` to the operator's config directory or `--recipe-dir`/`-RecipeDir`, and enforce `0700` directory permissions on Unix.

#### Scenario: Default install on Linux or WSL2
- **WHEN** a non-root operator runs `./build.sh` on `x86_64` with `XDG_CONFIG_HOME` unset
- **THEN** `~/.config/go-toolchain` exists with mode `0700`, `~/.config/go-toolchain/go-1.27.4.json` matches `recipes/go.x86_64.json` byte for byte, and no temporary file remains

#### Scenario: Install on aarch64 or Apple Silicon macOS
- **WHEN** a non-root operator runs `./build.sh` on an `aarch64` Linux host or an Apple Silicon Mac (`arm64`), or passes `--arch aarch64` / `--arch arm64` (or `-Arch aarch64` / `-Arch arm64` in `build.ps1`)
- **THEN** `go-1.27.4.json` is written atomically matching `recipes/go.aarch64.json` byte for byte without calling Podman

#### Scenario: Default install on Windows
- **WHEN** an operator runs `.\build.ps1` on `x86_64` from Windows PowerShell 5.1 or PowerShell 7 with the kit on a local drive
- **THEN** `%LOCALAPPDATA%\go-toolchain\go-1.27.4.json` matches `recipes/go.x86_64.json` byte for byte without using the Podman machine

#### Scenario: Atomic reinstall of the same version
- **WHEN** `go-1.27.4.json` already exists and the operator reruns `build.sh` or `build.ps1`
- **THEN** the file is replaced atomically so readers never observe a partial file

#### Scenario: Unsupported architecture selected
- **WHEN** the detected or requested architecture has no reviewed recipe file (for example `--arch riscv64`)
- **THEN** the script exits nonzero before writing anything and states which architectures are available (`aarch64, x86_64`)

#### Scenario: Unsafe target directory or invocation refused
- **WHEN** `--recipe-dir`/`-RecipeDir` is inside the kit, `build.sh` runs as root or into an ancestor directory writable by group or others, or `build.ps1` uses a non-drive-letter path such as a UNC share
- **THEN** the script exits nonzero before writing anything with an actionable diagnostic

### Requirement: Document operator workflows across host platforms
`README.md` SHALL cover native Linux, standalone WSL2, Windows Podman Machine, and Apple Silicon macOS Podman Machine. It SHALL document prerequisites, `build.sh` and `build.ps1`, separate toolchain and mirror registration commands (never advising `add` from `~`), library management (`list`, `verify`, `remove`), workspace `GOTMPDIR` for `go test`/`go run`, Go mirror setup (`sandbox-ref-38+`), and smoke tests.

#### Scenario: Operator follows README on Linux, WSL2, or Windows
- **WHEN** an operator follows `README.md` for their host platform
- **THEN** they have verified prerequisites, exact `build.sh`/`build.ps1` usage, separate toolchain and mirror registration steps that pass wrapper location checks, and commands to run both smoke tests

#### Scenario: Operator checks macOS Apple Silicon status
- **WHEN** an operator reads the macOS section of `README.md`
- **THEN** it documents `recipes/go.aarch64.json` as reviewed and pinned, explains that `./build.sh` normalizes `arm64` to `aarch64` natively from the Mac terminal, and shows running the printed `sandbox-container --container-toolchain add` and optional `--container-mirror add`/`verify` commands directly from the Mac terminal against a shared checkout under `$HOME`
