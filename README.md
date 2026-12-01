# go-toolchain

A zero-build Go `1.27.4` dual-architecture (`x86_64` and `aarch64`) toolchain kit and optional operator-scoped Go dependency mirror profile for the sandbox toolchain and mirror libraries (`sandbox-container` and its sibling wrappers).

Both recipes extract `/usr/local/go` from digest-pinned official Go `1.27.4` OCI images (`docker.io/library/golang@sha256:4fa7c968ba93f1635670522dbb01a2c78150443e1385746924566079f36570ea` for `x86_64` and `docker.io/library/golang@sha256:8d18482ddade3123e2288535ea760ac7027541b54b3e655802327607306f5da9` for `aarch64`) without building any image on the host, and can optionally generate a Go dependency mirror profile for `https://proxy.golang.org/` with separate `sumdb` origin `https://sum.golang.org/` (`sandbox-ref-38` or later).

## Architecture status

| Target Linux architecture | Recipe | Status |
| --- | --- | --- |
| `x86_64` (`amd64`) | `recipes/go.x86_64.json` | Reviewed and pinned (`go1.27.4`) |
| `aarch64` (`arm64`) | `recipes/go.aarch64.json` | Reviewed and pinned (`go1.27.4`) |

`build.sh` and `build.ps1` auto-detect the host architecture (normalizing `amd64`/`x64` to `x86_64` and `arm64` to `aarch64`) and accept `--arch` / `-Arch`. Unsupported architectures (such as `riscv64`) exit nonzero before writing anything and list `aarch64, x86_64` as available.

## Operators

Every sandbox wrapper (`sandbox-container`, `claude-container`, `codex-container`, `opencode-container`, `pi-container`, or `antigravity-container`) shares one host toolchain library (`~/.local/share/sandbox-toolchains`) and one host mirror library (`~/.local/share/sandbox-mirrors`).

`build.sh` (Linux, standalone WSL2, macOS) and `build.ps1` (Windows PowerShell 5.1 and 7) install the kit's recipe outside every session-writable workspace and never mutate either sandbox library directly. **Toolchain registration and mirror registration are separate operator decisions:**

1. `--container-toolchain add <recipe>` installs the Go binaries offline (pulling only the digest-pinned `golang` image on demand).
2. `--container-mirror add <mirror-profile>` *(optional)* approves outbound read-only Go module downloads in `mirror` or `provider` sessions for the exact `module_prefixes` you specify.

**Keep this kit and its output directory outside every sandbox workspace, and do not run `add` from your home directory (`~`).** Both `--container-toolchain add` and `--container-mirror add` refuse files inside the directory they run from (or inside its parent when setup saved the worktree scope). Always run the registration commands as printed by `build.sh` or `build.ps1`.

### Linux and WSL2

Use this workflow on a native Linux host or inside a standalone WSL2 Linux distribution (for example Ubuntu in WSL2) that runs its own rootless Podman engine and Linux sandbox wrapper. If you run the sandbox from Windows PowerShell with Podman Desktop's WSL-backed Podman Machine instead, follow [Windows (Podman Machine)](#windows-podman-machine).

Prerequisites:
- rootless Podman running as your own non-root user:
  ```bash
  podman info --format '{{.Host.Security.Rootless}}'   # must print: true
  ```
- a configured sandbox wrapper (`--container-setup`); Go mirror profiles with separate `sumdb` require `sandbox-ref-38` or later;
- Python 3 (also required by the sandbox wrappers);
- on standalone WSL2, keep this checkout and the recipe directory on the native WSL2 Linux filesystem (`~/...`, `~/.config/...`) rather than under `/mnt/c` (`drvfs`);
- network access to Docker Hub during toolchain registration only (behind a TLS-intercepting proxy, enable host CA trust in `--container-setup`);
- for `--container-mirror add`, every ancestor directory of `--recipe-dir` must belong to your user or `root` and must not be writable by group or others (`chmod 700 ~/.config` if your distribution created `~/.config` with `0775`).

Install the Go recipe (offline use only):

```bash
git clone https://github.com/yarilc/go-toolchain.git ~/kits/go-toolchain
cd ~/kits/go-toolchain
./build.sh
```

Install the Go recipe **and** generate an operator-scoped Go mirror profile (`sandbox-ref-38+`):

```bash
cd ~/kits/go-toolchain
./build.sh --module-prefix github.com/google/uuid --module-prefix golang.org/x/text
```

Useful options for `build.sh`:
- `--arch x86_64|aarch64`: override architecture auto-detection.
- `--recipe-dir DIR`: write files to another private directory outside the kit (default: `${XDG_CONFIG_HOME:-$HOME/.config}/go-toolchain`, created with mode `0700`).
- `--module-prefix PREFIX`: repeatable approved Go module prefix (no wildcards; must use a lowercase DNS hostname). Without this flag, no mirror profile is written.
- `--probe-path PATH`: optional Go proxy path for `--container-mirror verify`, needed when your first `--module-prefix` is an organization prefix rather than a full module (for example `--module-prefix github.com/google --probe-path github.com/google/uuid/@v/list`).
- `--mirror-name NAME`: profile name (default `go`, matching `"registries": ["go"]` in the Go toolchain recipe).
- `--mirror-default`: set `"default": true` on the generated mirror profile (default `false`; when named `go`, the default `go` toolchain selects it automatically in `mirror` and `provider` sessions).
- `--no-register-hint`: omit installed paths and registration commands from stdout.

With the clone in `~/kits/go-toolchain`, `build.sh` prints separate registration commands:

```bash
cd /home/me/kits/go-toolchain && sandbox-container --container-toolchain add /home/me/.config/go-toolchain/go-1.27.4.json

# Optional (only when --module-prefix was passed, for mirror or provider mode):
cd /home/me/kits/go-toolchain && sandbox-container --container-mirror add /home/me/.config/go-toolchain/go-mirror-1.json
sandbox-container --container-mirror verify go
```

Any wrapper works in place of `sandbox-container`. If the kit is cloned directly inside `~` (`~/go-toolchain`), `build.sh` automatically prints `cd ~/go-toolchain/tests && ...` so `add` passes the writable-mount check even with worktree scope enabled.

Managing the installed toolchain and mirror profile:

```bash
sandbox-container --container-toolchain list
sandbox-container --container-toolchain verify go
sandbox-container --container-toolchain remove go

sandbox-container --container-mirror list
sandbox-container --container-mirror verify go
sandbox-container --container-mirror remove go
```

### Windows (Podman Machine)

Use this workflow from Windows PowerShell when the sandbox runs in Podman Desktop's WSL-backed Podman Machine. If you run rootless Podman and a Linux wrapper natively inside a standalone WSL2 distribution instead, follow [Linux and WSL2](#linux-and-wsl2).

Prerequisites:
- a running rootless Podman Machine with the WSL provider and a configured sandbox wrapper (`--container-install` / `--container-setup`; `sandbox-ref-38+` for Go `sumdb` mirrors);
- Windows PowerShell 5.1 or PowerShell 7 allowing local scripts (for example `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`);
- this checkout and the recipe directory on a local Windows drive letter (`C:\...`; UNC shares are rejected);
- network access to Docker Hub from the machine during registration (behind a TLS-intercepting proxy, run `podman machine stop`, `podman machine set --import-native-ca`, `podman machine start` once).

From PowerShell in this checkout on a local drive:

```powershell
git clone https://github.com/yarilc/go-toolchain.git C:\Kits\go-toolchain
cd C:\Kits\go-toolchain
.\build.ps1
```

Or with an operator-scoped Go mirror profile:

```powershell
.\build.ps1 -ModulePrefix github.com/google/uuid,golang.org/x/text
```

`build.ps1` does not call `podman.exe` or the Podman Machine. It writes `go-1.27.4.json` (and optionally `go-mirror-1.json` in UTF-8 without BOM) under `%LOCALAPPDATA%\go-toolchain` (override with `-RecipeDir`, on a local drive outside the kit) and prints separate PowerShell registration commands:

```powershell
Set-Location -LiteralPath 'C:\Kits\go-toolchain'
sandbox-container --container-toolchain add 'C:\Users\me\AppData\Local\go-toolchain\go-1.27.4.json'

# Optional (only when -ModulePrefix was passed):
Set-Location -LiteralPath 'C:\Kits\go-toolchain'
sandbox-container --container-mirror add 'C:\Users\me\AppData\Local\go-toolchain\go-mirror-1.json'
sandbox-container --container-mirror verify 'go'
```

Run the commands as printed with any sandbox wrapper (`sandbox-container`, `claude-container`, `codex-container`, etc.), never from your home folder (`C:\Users\me`).

If you recreate the Podman Machine, its toolchain and mirror libraries are removed: rerun `--container-install` / `--container-setup`, then register the recipe and (optionally) mirror profile again.

### macOS (Apple Silicon Podman Machine)

Both `x86_64` and `aarch64` are supported natively. On Apple Silicon Macs (`arm64`), `./build.sh` normalizes `arm64` to `aarch64` and installs `recipes/go.aarch64.json` without needing Podman on macOS.

Prerequisites:
- a running rootless `libkrun` Podman Machine configured with a sandbox wrapper (`--container-setup`; `sandbox-ref-47+` for the managed `~/.local/bin/<wrapper>` command on macOS, `sandbox-ref-48+` for SELinux `Enforcing` toolchain library support);
- keep this checkout and `--recipe-dir` under your shared Mac home directory (`~/kits/go-toolchain`, `~/.config/go-toolchain`) outside every sandbox workspace (and outside its parent if worktree scope is enabled);
- for `--container-mirror add`, every ancestor directory of `--recipe-dir` must belong to your user or `root` and must not be writable by group or others (`chmod 700 ~/.config` if needed);
- network access to Docker Hub from the Podman Machine during registration (behind a TLS-intercepting proxy, enable host CA trust in `--container-setup`).

From your Mac terminal:

```bash
git clone https://github.com/yarilc/go-toolchain.git ~/kits/go-toolchain
cd ~/kits/go-toolchain
./build.sh
# Or with an operator-scoped Go mirror profile:
./build.sh --module-prefix github.com/google/uuid --module-prefix golang.org/x/text
```

Then run the printed `cd ... && sandbox-container --container-toolchain add ...` (and optional `--container-mirror add` / `verify`) commands directly from the Mac terminal (never from `~`). The macOS launcher enters the Podman Machine at the shared `/Users/<user>/...` path, pulls the pinned `linux/arm64/v8` Go image into the guest's toolchain library, and verifies `go version` offline.

If you recreate the Podman Machine, its toolchain and mirror libraries are removed: rerun `--container-setup`, then register `go` and (optionally) your Go mirror profile again.

## Using Go inside a sandbox session

Once registered, `go` appears in `/toolchains/toolchains.md` and is added to `PATH` automatically in new sessions (`"default": true`). In an already-running session (or explicitly in any script), load it with:

```bash
. /toolchains/go/env.sh && go version
```

Environment variables configured by the recipe:
- `GOTOOLCHAIN=local` (prevents Go from attempting toolchain auto-downloads)
- `GOTELEMETRY=off`
- `GOCACHE=/tmp/go-build`
- `GOPATH=/tmp/go`

**`GOTMPDIR` for `go test` and `go run`:** `/tmp` is mounted `noexec` inside sandbox sessions, while `go test` and `go run` execute compiled binaries from `GOTMPDIR`. Create a temporary directory inside your workspace and point `GOTMPDIR` at it:

```bash
mkdir -p .gotmp && GOTMPDIR="$PWD/.gotmp" go test ./...
```

**Dependency downloads in `mirror` or `provider` mode (`sandbox-ref-38+`):**
- The recipe declares `"registries": ["go"]`. When you register an operator Go mirror profile named `go` (generated via `--module-prefix` / `-ModulePrefix` or adapted from [mirrors/go.template.json](mirrors/go.template.json)), new `mirror` and `provider` sessions automatically set `GOPROXY` to the local mirror and keep `GOSUMDB=sum.golang.org` intact.
- If you name your mirror profile something other than `go` (for example `--mirror-name go-public`), either pass `--mirror-default` or list it in your project's `.sandbox-mirrors.json`.
- For private LAN Go proxies (such as Athens or Artifactory), adapt [mirrors/go.template.json](mirrors/go.template.json) with your HTTPS `base_url`, optional LAN `addresses`, and approved `module_prefixes`.

## Verification and smoke tests

### Session smoke tests

Run inside a sandbox session started from this checkout (or any writable project directory):

```bash
# Offline session: verifies /toolchains/go/env.sh, go1.27.4, env vars, GOTMPDIR, go test and go build
bash tests/smoke-go.sh

# Mirror or provider session (with a Go mirror profile approving github.com/google/uuid):
bash tests/smoke-go-mirror.sh
# Or with custom approved and denied modules:
bash tests/smoke-go-mirror.sh golang.org/x/text github.com/pkg/errors
```

### Host unit tests

On native Linux or standalone WSL2:

```bash
python3 -m unittest discover -s tests -v
```

If `/tmp` is world-writable and `$HOME/.cache` is unavailable or group-writable, set `GO_TOOLCHAIN_TEST_TMPDIR` to a private `0700` directory before running `unittest`.

On Windows PowerShell 5.1 or PowerShell 7:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests\build_ps1_tests.ps1
# Or with PowerShell 7:
pwsh -NoProfile -File tests\build_ps1_tests.ps1
```

## Upgrading and rolling back

- **Upgrading:** update this repository (`git pull`), rerun `./build.sh` or `.\build.ps1` (with your `--module-prefix` flags if using a mirror), and run the printed `--container-toolchain add` (and optionally `--container-mirror add`) commands. The new version replaces `go` atomically.
- **Rolling back:** register the previous `go-<old-version>.json` file again with `--container-toolchain add`.
