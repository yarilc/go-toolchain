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
- **WHEN** an operator runs the printed `--hull-toolchain add <recipe>` command with any sandbox wrapper on native Linux, standalone WSL2, Windows Podman Machine, or Apple Silicon macOS
- **THEN** `/toolchains/go` is installed into the shared toolchain library, verified offline against the wrapper's runtime image, and listed in `/toolchains/toolchains.md`

### Requirement: Generate an operator-scoped Go mirror profile on request
The project SHALL ship a template (`mirrors/go.template.json`) without wildcard module prefixes. When one or more `--module-prefix`/`-ModulePrefix` values are passed (with optional `--probe-path`/`-ProbePath`, `--mirror-name`/`-MirrorName` defaulting to `go`, and `--mirror-default`/`-MirrorDefault`), `build.sh` and `build.ps1` SHALL validate them under sandbox mirror policy rules and atomically write `<mirror-name>-mirror-<revision>.json` for `proxy.golang.org` and `sum.golang.org`.

#### Scenario: Generate a valid Go mirror profile with module prefixes
- **WHEN** an operator runs `./build.sh --module-prefix github.com/google/uuid --module-prefix golang.org/x/text` (or the PowerShell equivalent)
- **THEN** `go-mirror-1.json` is written atomically beside `go-1.27.4.json` with `schema: 1`, `name: "go"`, `default: false`, upstream `id: "goproxy"`, `ecosystem: "go"`, `base_url: "https://proxy.golang.org/"`, `sumdb: {"base_url": "https://sum.golang.org/"}`, and deduplicated `module_prefixes`

#### Scenario: Organization prefix with explicit probe path
- **WHEN** an operator passes `--module-prefix github.com/google --probe-path github.com/google/uuid/@v/list`
- **THEN** the generated mirror profile includes `"probe_path": "github.com/google/uuid/@v/list"` so `--hull-mirror verify` probes a real module index

#### Scenario: No module prefixes supplied
- **WHEN** an operator runs `build.sh` or `build.ps1` without `--module-prefix`/`-ModulePrefix`
- **THEN** only the toolchain recipe is written, no mirror profile file is created, and the output explains how to generate a Go mirror profile with `--module-prefix`

#### Scenario: Invalid module prefix, mirror name, or probe path
- **WHEN** an operator passes a wildcard prefix (`*`), whitespace, control characters, path traversal (`..`), an uppercase or invalid hostname, an invalid mirror name, or a leading-slash probe path
- **THEN** the script exits nonzero before writing any file and reports the invalid input

### Requirement: Print separate registration commands accepted by the wrappers
Unless `--no-register-hint`/`-NoRegisterHint` is given, each script SHALL print the recipe path and a shell-quoted `hull-core --hull-toolchain add <recipe>` command from the kit directory (or `tests/` when the kit's parent contains the output directory). When a mirror profile was generated, it SHALL also print separate optional `--hull-mirror add <profile>` and `verify <name>` commands. Neither script SHALL mutate sandbox libraries.

#### Scenario: Printed commands on Linux or WSL2
- **WHEN** `./build.sh --module-prefix github.com/google/uuid` succeeds with the kit at `~/kits/go-toolchain`
- **THEN** it prints `cd <kit> && hull-core --hull-toolchain add <recipe>` and separately prints `cd <kit> && hull-core --hull-mirror add <mirror-profile>` and `hull-core --hull-mirror verify go`, with all paths absolute and shell-quoted

#### Scenario: Kit cloned directly in the home directory
- **WHEN** the kit's parent directory contains the output directory (for example `~/go-toolchain` or `C:\Users\me\go-toolchain` with the default recipe directory)
- **THEN** every printed registration command enters the kit's `tests` directory so both `--hull-toolchain add` and `--hull-mirror add` pass the wrappers' writable-mount check even with worktree scope enabled

#### Scenario: Printed commands on Windows
- **WHEN** `.\build.ps1 -ModulePrefix github.com/google/uuid` succeeds
- **THEN** it prints PowerShell commands using `Set-Location -LiteralPath '...'` and single-quoted Windows paths (with apostrophes doubled) for `--hull-toolchain add` and separately for optional `--hull-mirror add` and `--hull-mirror verify`

#### Scenario: Registration hint suppressed or script failed
- **WHEN** `--no-register-hint`/`-NoRegisterHint` is passed or either script exits nonzero
- **THEN** no registration command is printed

### Requirement: Document operator workflows across host platforms
`README.md` SHALL cover native Linux, standalone WSL2, Windows Podman Machine, and Apple Silicon macOS Podman Machine. It SHALL document prerequisites, `build.sh` and `build.ps1`, separate toolchain and mirror registration commands (never advising `add` from `~`), library management (`list`, `verify`, `remove`), workspace `GOTMPDIR` for `go test`/`go run`, Go mirror setup (`hull-ref-1+`), and smoke tests.

#### Scenario: Operator follows README on Linux, WSL2, or Windows
- **WHEN** an operator follows `README.md` for their host platform
- **THEN** they have verified prerequisites, exact `build.sh`/`build.ps1` usage, separate toolchain and mirror registration steps that pass wrapper location checks, and commands to run both smoke tests

#### Scenario: Operator checks macOS Apple Silicon status
- **WHEN** an operator reads the macOS section of `README.md`
- **THEN** it documents `recipes/go.aarch64.json` as reviewed and pinned, explains that `./build.sh` normalizes `arm64` to `aarch64` natively from the Mac terminal, and shows running the printed `hull-core --hull-toolchain add` and optional `--hull-mirror add`/`verify` commands directly from the Mac terminal against a shared checkout under `$HOME`
