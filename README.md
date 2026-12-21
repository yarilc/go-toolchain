# go-toolchain

A zero-build Go `1.27.5` dual-architecture (`x86_64` and `aarch64`) toolchain kit and optional operator-scoped Go dependency mirror profile for the sandbox toolchain and mirror libraries (`hull-core` and its sibling wrappers).

Both recipes extract `/usr/local/go` from digest-pinned official Go `1.27.5` OCI images (`docker.io/library/golang@sha256:3e9fdd830830e9c6005d172aefd8a14aa1fd193c9975c6cb244b7810173f6d1a` for `x86_64` and `docker.io/library/golang@sha256:18472be64fa41bf765d64a23f6e4098f52cc60f10bfb9e17fd217a08010a58ae` for `aarch64`) without building any image on the host, and can optionally generate a Go dependency mirror profile for `https://proxy.golang.org/` with separate `sumdb` origin `https://sum.golang.org/`.

## Architecture status

| Target Linux architecture | Recipe | Status |
| --- | --- | --- |
| `x86_64` (`amd64`) | `recipes/go.x86_64.json` | Reviewed and pinned (`go1.27.5`) |
| `aarch64` (`arm64`) | `recipes/go.aarch64.json` | Reviewed and pinned (`go1.27.5`) |

`build.sh` and `build.ps1` auto-detect the host architecture (normalizing `amd64`/`x64` to `x86_64` and `arm64` to `aarch64`) and accept `--arch` / `-Arch`. Unsupported architectures (such as `riscv64`) exit nonzero before writing anything and list `aarch64, x86_64` as available.

## Operators

Every sandbox wrapper (`hull-core`, `hull-amber`, `hull-cobalt`, `hull-jade`, `hull-opal`, `hull-quartz`, or `hull-slate`) shares one host toolchain library (`~/.local/share/hull-toolchains`) and one host mirror library (`~/.local/share/hull-mirrors`).

`build.sh` (Linux, standalone WSL2, macOS) and `build.ps1` (Windows PowerShell 5.1 and 7) install the kit's recipe outside every session-writable workspace and never mutate either sandbox library directly. **Toolchain registration and mirror registration are separate operator decisions:**

1. `--hull-toolchain add <recipe>` installs the Go binaries offline (pulling only the digest-pinned `golang` image on demand).
2. `--hull-mirror add <mirror-profile>` *(optional)* approves outbound read-only Go module downloads in `mirror` or `provider` sessions for the exact `module_prefixes` you specify.

**Keep this kit and its output directory outside every sandbox workspace, and do not run `add` from your home directory (`~`).** Both `--hull-toolchain add` and `--hull-mirror add` refuse files inside the directory they run from (or inside its parent when setup saved the worktree scope). Always run the registration commands as printed by `build.sh` or `build.ps1`.

### Releases

Install the kit from its [GitHub Releases](https://github.com/yarilc/go-toolchain/releases), not from a clone: `main` can hold changes that no release has smoke-tested yet. Each release publishes the kit in two formats, `go-toolchain-vX.Y.Z.tar.gz` and `go-toolchain-vX.Y.Z.zip`, with `SHA256SUMS` and a build provenance attestation for each archive. The archive holds everything the operator steps below use; tests, planning files and CI configuration stay in the repository.

The steps below install version `1.1.0`, the version of this README. Before you run the archive's files, verify both:
- **Checksum:** detects a damaged or incomplete download.
- **Attestation:** `gh attestation verify` checks, with the [GitHub CLI](https://cli.github.com/), that the archive was built by this repository's release workflow. If you cannot install the GitHub CLI, the checksum alone still detects a damaged download, but it does not prove where the archive came from.

Each archive extracts into its own versioned directory, such as `go-toolchain-v1.1.0/`. Extract it under a kit directory such as `~/kits/` or `C:\Kits\`, never directly in your home directory: `build.sh` and `build.ps1` stop there and ask you to move the kit into a subdirectory.

### Linux and WSL2

Use this workflow on a native Linux host or inside a standalone WSL2 Linux distribution (for example Ubuntu in WSL2) that runs its own rootless Podman engine and Linux sandbox wrapper. If you run the sandbox from Windows PowerShell with Podman Desktop's WSL-backed Podman Machine instead, follow [Windows (Podman Machine)](#windows-podman-machine).

Prerequisites:
- rootless Podman running as your own non-root user:
  ```bash
  podman info --format '{{.Host.Security.Rootless}}'   # must print: true
  ```
- a configured sandbox wrapper (`--hull-setup`);
- **a Hull release at `v1.2.0` or later**, whose sessions set `HULL_CACHE_DIR=/hull-cache` and `HULL_SCRATCH_DIR=/hull-scratch`, where the recipe keeps its caches (inside a session, `echo "$HULL_CACHE_DIR $HULL_SCRATCH_DIR"` must print `/hull-cache /hull-scratch`);
- Python 3 (also required by the sandbox wrappers);
- on standalone WSL2, keep the kit and the recipe directory on the native WSL2 Linux filesystem (`~/...`, `~/.config/...`) rather than under `/mnt/c` (`drvfs`);
- network access to Docker Hub during toolchain registration only (behind a TLS-intercepting proxy, enable host CA trust in `--hull-setup`);
- for `--hull-mirror add`, every ancestor directory of `--recipe-dir` must belong to your user or `root` and must not be writable by group or others (`chmod 700 ~/.config` if your distribution created `~/.config` with `0775`).

#### Install from a release

Download the release into `~/kits`, verify it and extract it:

```bash
mkdir -p ~/kits && cd ~/kits
curl -fLO https://github.com/yarilc/go-toolchain/releases/download/v1.1.0/go-toolchain-v1.1.0.tar.gz
curl -fLO https://github.com/yarilc/go-toolchain/releases/download/v1.1.0/SHA256SUMS
grep ' go-toolchain-v1.1.0.tar.gz$' SHA256SUMS | sha256sum -c -
gh attestation verify go-toolchain-v1.1.0.tar.gz --repo yarilc/go-toolchain \
  --signer-workflow yarilc/go-toolchain/.github/workflows/release.yml
tar -xzf go-toolchain-v1.1.0.tar.gz
```

Install the Go recipe (offline use only):

```bash
cd ~/kits/go-toolchain-v1.1.0
./build.sh
```

Install the Go recipe **and** generate an operator-scoped Go mirror profile:

```bash
cd ~/kits/go-toolchain-v1.1.0
./build.sh --module-prefix github.com/google/uuid --module-prefix golang.org/x/text
```

Useful options for `build.sh`:
- `--arch x86_64|aarch64`: override architecture auto-detection.
- `--recipe-dir DIR`: write files to another private directory outside the kit (default: `${XDG_CONFIG_HOME:-$HOME/.config}/go-toolchain`, created with mode `0700`).
- `--module-prefix PREFIX`: repeatable approved Go module prefix (no wildcards; must use a lowercase DNS hostname). Without this flag, no mirror profile is written.
- `--probe-path PATH`: optional Go proxy path for `--hull-mirror verify`, needed when your first `--module-prefix` is an organization prefix rather than a full module (for example `--module-prefix github.com/google --probe-path github.com/google/uuid/@v/list`).
- `--mirror-name NAME`: profile name (default `go`, matching `"registries": ["go"]` in the Go toolchain recipe).
- `--mirror-default`: set `"default": true` on the generated mirror profile (default `false`; when named `go`, the default `go` toolchain selects it automatically in `mirror` and `provider` sessions).
- `--no-register-hint`: omit installed paths and registration commands from stdout.

With the kit in `~/kits/go-toolchain-v1.1.0`, `build.sh` prints separate registration commands:

```bash
cd /home/me/kits/go-toolchain-v1.1.0 && hull-core --hull-toolchain add /home/me/.config/go-toolchain/go-1.27.5.json

# Optional (only when --module-prefix was passed, for mirror or provider mode):
cd /home/me/kits/go-toolchain-v1.1.0 && hull-core --hull-mirror add /home/me/.config/go-toolchain/go-mirror-1.json
hull-core --hull-mirror verify go
```

Any wrapper works in place of `hull-core`.

Managing the installed toolchain and mirror profile:

```bash
hull-core --hull-toolchain list
hull-core --hull-toolchain verify go
hull-core --hull-toolchain remove go

hull-core --hull-mirror list
hull-core --hull-mirror verify go
hull-core --hull-mirror remove go
```

### Windows (Podman Machine)

Use this workflow from Windows PowerShell when the sandbox runs in Podman Desktop's WSL-backed Podman Machine. If you run rootless Podman and a Linux wrapper natively inside a standalone WSL2 distribution instead, follow [Linux and WSL2](#linux-and-wsl2).

Prerequisites:
- a running rootless Podman Machine with the WSL provider and a configured sandbox wrapper (`--hull-install` / `--hull-setup`);
- **a Hull release at `v1.2.0` or later**, whose sessions set `HULL_CACHE_DIR=/hull-cache` and `HULL_SCRATCH_DIR=/hull-scratch`, where the recipe keeps its caches (inside a session, `echo "$HULL_CACHE_DIR $HULL_SCRATCH_DIR"` must print `/hull-cache /hull-scratch`);
- Windows PowerShell 5.1 or PowerShell 7 allowing local scripts (for example `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`);
- the kit and the recipe directory on a local Windows drive letter (`C:\...`; UNC shares are rejected);
- network access to Docker Hub from the machine during registration (behind a TLS-intercepting proxy, run `podman machine stop`, `podman machine set --import-native-ca`, `podman machine start` once).

#### Install from a release

From PowerShell, download the release into `C:\Kits`, compare the archive with its `SHA256SUMS` line, verify its attestation and extract it:

```powershell
New-Item -ItemType Directory -Force -Path C:\Kits | Out-Null
Set-Location -LiteralPath C:\Kits
Invoke-WebRequest -UseBasicParsing -OutFile go-toolchain-v1.1.0.zip -Uri https://github.com/yarilc/go-toolchain/releases/download/v1.1.0/go-toolchain-v1.1.0.zip
Invoke-WebRequest -UseBasicParsing -OutFile SHA256SUMS -Uri https://github.com/yarilc/go-toolchain/releases/download/v1.1.0/SHA256SUMS
$hash = (Get-FileHash -Algorithm SHA256 -LiteralPath go-toolchain-v1.1.0.zip).Hash.ToLowerInvariant()
if (-not (Get-Content -LiteralPath SHA256SUMS | Where-Object { $_ -eq "$hash  go-toolchain-v1.1.0.zip" })) { throw 'go-toolchain-v1.1.0.zip does not match SHA256SUMS' }
gh attestation verify go-toolchain-v1.1.0.zip --repo yarilc/go-toolchain --signer-workflow yarilc/go-toolchain/.github/workflows/release.yml
Expand-Archive -LiteralPath go-toolchain-v1.1.0.zip -DestinationPath C:\Kits
```

If you downloaded the archive with a browser instead, Windows marks the extracted scripts as downloaded from the internet and `RemoteSigned` refuses to run them. After verifying the archive, unblock them once:

```powershell
Get-ChildItem -LiteralPath C:\Kits\go-toolchain-v1.1.0 -Recurse | Unblock-File
```

Install the Go recipe:

```powershell
Set-Location -LiteralPath C:\Kits\go-toolchain-v1.1.0
.\build.ps1
```

Or with an operator-scoped Go mirror profile:

```powershell
.\build.ps1 -ModulePrefix github.com/google/uuid,golang.org/x/text
```

`build.ps1` does not call `podman.exe` or the Podman Machine. It writes `go-1.27.5.json` (and optionally `go-mirror-1.json` in UTF-8 without BOM) under `%LOCALAPPDATA%\go-toolchain` (override with `-RecipeDir`, on a local drive outside the kit) and prints separate PowerShell registration commands:

```powershell
Set-Location -LiteralPath 'C:\Kits\go-toolchain-v1.1.0'
hull-core --hull-toolchain add 'C:\Users\me\AppData\Local\go-toolchain\go-1.27.5.json'

# Optional (only when -ModulePrefix was passed):
Set-Location -LiteralPath 'C:\Kits\go-toolchain-v1.1.0'
hull-core --hull-mirror add 'C:\Users\me\AppData\Local\go-toolchain\go-mirror-1.json'
hull-core --hull-mirror verify 'go'
```

On Windows the build sets the read-only attribute on each toolchain recipe it publishes, because the sandbox sees DrvFS files without it as group- and world-writable and refuses them; run the printed `--hull-toolchain add` command as is, without changing attributes or permissions. A rebuild replaces a read-only recipe and leaves the new one read-only; if the build fails, an existing recipe keeps its attribute.

Run the commands as printed with any sandbox wrapper (`hull-core`, `hull-amber`, `hull-jade`, etc.), never from your home folder (`C:\Users\me`).

If you recreate the Podman Machine, its toolchain and mirror libraries are removed: rerun `--hull-install` / `--hull-setup`, then register the recipe and (optionally) mirror profile again.

### macOS (Apple Silicon Podman Machine)

Both `x86_64` and `aarch64` are supported natively. On Apple Silicon Macs (`arm64`), `./build.sh` normalizes `arm64` to `aarch64` and installs `recipes/go.aarch64.json` without needing Podman on macOS.

Prerequisites:
- a running rootless `libkrun` Podman Machine configured with a sandbox wrapper (`--hull-setup`);
- **a Hull release at `v1.2.0` or later**, whose sessions set `HULL_CACHE_DIR=/hull-cache` and `HULL_SCRATCH_DIR=/hull-scratch`, where the recipe keeps its caches (inside a session, `echo "$HULL_CACHE_DIR $HULL_SCRATCH_DIR"` must print `/hull-cache /hull-scratch`);
- keep the kit and `--recipe-dir` under your shared Mac home directory (`~/kits/go-toolchain-v1.1.0`, `~/.config/go-toolchain`) outside every sandbox workspace (and outside its parent if worktree scope is enabled);
- for `--hull-mirror add`, every ancestor directory of `--recipe-dir` must belong to your user or `root` and must not be writable by group or others (`chmod 700 ~/.config` if needed);
- network access to Docker Hub from the Podman Machine during registration (behind a TLS-intercepting proxy, enable host CA trust in `--hull-setup`).

#### Install from a release

From your Mac terminal, download the release into `~/kits`, verify it and extract it (macOS uses `shasum -a 256` for the checksum):

```bash
mkdir -p ~/kits && cd ~/kits
curl -fLO https://github.com/yarilc/go-toolchain/releases/download/v1.1.0/go-toolchain-v1.1.0.tar.gz
curl -fLO https://github.com/yarilc/go-toolchain/releases/download/v1.1.0/SHA256SUMS
grep ' go-toolchain-v1.1.0.tar.gz$' SHA256SUMS | shasum -a 256 -c -
gh attestation verify go-toolchain-v1.1.0.tar.gz --repo yarilc/go-toolchain \
  --signer-workflow yarilc/go-toolchain/.github/workflows/release.yml
tar -xzf go-toolchain-v1.1.0.tar.gz
```

Install the Go recipe:

```bash
cd ~/kits/go-toolchain-v1.1.0
./build.sh
# Or with an operator-scoped Go mirror profile:
./build.sh --module-prefix github.com/google/uuid --module-prefix golang.org/x/text
```

Then run the printed `cd ... && hull-core --hull-toolchain add ...` (and optional `--hull-mirror add` / `verify`) commands directly from the Mac terminal (never from `~`). The macOS launcher enters the Podman Machine at the shared `/Users/<user>/...` path, pulls the pinned `linux/arm64/v8` Go image into the guest's toolchain library, and verifies `go version` offline.

If you recreate the Podman Machine, its toolchain and mirror libraries are removed: rerun `--hull-setup`, then register `go` and (optionally) your Go mirror profile again.

## Using Go inside a sandbox session

Once registered, `go` appears in `/toolchains/toolchains.md` and is added to `PATH` automatically in new sessions (`"default": true`). In an already-running session (or explicitly in any script), load it with:

```bash
. /toolchains/go/env.sh && go version
```

Environment variables configured by the recipe:
- `GOTOOLCHAIN=local` (prevents Go from attempting toolchain auto-downloads)
- `GOTELEMETRY=off`
- `GOPATH=/hull-cache/go` (the module cache, `/hull-cache/go/pkg/mod`, kept across sessions)
- `GOCACHE=/hull-scratch/go-build` (the build cache, private to the session)
- `GOTMPDIR=/hull-scratch`

**Where Go writes:** `/hull-cache` is the session's guest cache: private to the project and state directory, kept across sessions (on Windows and macOS, until the Podman Machine is recreated), and mounted `noexec`. Downloaded modules stay there, so a later session of the same project does not download them again. `/hull-scratch` is executable and removed when the session ends: `go test` and `go run` execute the binaries they build from `GOTMPDIR` and `GOCACHE`, so they work without any setup. Programs installed with `go install` land in `/hull-cache/go/bin` and cannot run from there, because the toolchain library does not support self-installed tools. From the host, `--hull-cache list` shows the cache, and `--hull-cache prune --project`, run from the project directory, removes it while no session of the project uses it.

**Dependency downloads in `mirror` or `provider` mode:**
- The recipe declares `"registries": ["go"]`. When you register an operator Go mirror profile named `go` (generated via `--module-prefix` / `-ModulePrefix` or adapted from [mirrors/go.template.json](mirrors/go.template.json)), new `mirror` and `provider` sessions automatically set `GOPROXY` to the local mirror and keep `GOSUMDB=sum.golang.org` intact.
- If you name your mirror profile something other than `go` (for example `--mirror-name go-public`), either pass `--mirror-default` or list it in your project's `.hull-mirrors.json`.
- For private LAN Go proxies (such as Athens or Artifactory), adapt [mirrors/go.template.json](mirrors/go.template.json) with your HTTPS `base_url`, optional LAN `addresses`, and approved `module_prefixes`.

## Verifying an installation

After registration, check the toolchain from the host with any wrapper:

```bash
hull-core --hull-toolchain verify go
```

Inside a new session, `. /toolchains/go/env.sh && go version` prints `go1.27.5`.

## Upgrading and rolling back

- **Upgrading:** install the new release next to the current one, as in your platform's section, for example into `~/kits/go-toolchain-vX.Y.Z/` or `C:\Kits\go-toolchain-vX.Y.Z\`. Run its `./build.sh` or `.\build.ps1` (with your `--module-prefix` flags if using a mirror) and the printed `--hull-toolchain add` (and optionally `--hull-mirror add`) commands. The new version replaces `go` atomically. Keep the previous directory until you no longer need to roll back, then delete it with its archive.
- **Rolling back:** in the previous version's directory, run `./build.sh` or `.\build.ps1` again with the same options, then its printed `--hull-toolchain add` command. This registers the previous recipe again.

## Maintainers: working from a clone

Kit maintainers work from a clone of `main`, which can hold unreleased changes:

```bash
git clone https://github.com/yarilc/go-toolchain.git ~/kits/go-toolchain
cd ~/kits/go-toolchain
```

Update the clone with `git pull`. Build and register from the clone as an operator does from a release. If the kit is cloned directly inside `~` (`~/go-toolchain`), `build.sh` automatically prints `cd ~/go-toolchain/tests && ...` so `add` passes the writable-mount check even with worktree scope enabled.

### Session smoke tests

Run inside a sandbox session started from the clone (or any writable project directory holding it):

```bash
# Offline session: verifies HULL_CACHE_DIR and HULL_SCRATCH_DIR, /toolchains/go/env.sh, go1.27.5, env vars, go test, go build and two go run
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

### Releasing

A release bumps `VERSION` and updates this README's release names and download paths to the new version in the same commit: the release packaging refuses a README that names another version.

Before a version is tagged, an operator runs the offline smoke tests
(`tests/smoke-go.sh`) in Hull sessions on x86_64 and on aarch64 and records both runs in
`release-smoke.json`, committing only that file on the tested commit. The
release workflow publishes nothing unless that record confirms the tagged
version on both architectures with no other change since the tested commit.
Mirror smoke tests are manual checks outside this gate. The shared release
files come from hull-core; see its `docs/propagation.md`, section "Toolchain
kits".
