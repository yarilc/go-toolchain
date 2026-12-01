# Tasks

## 1. Repository hygiene, recipe, and mirror template

- [x] 1.1 Create `.gitignore` (ignoring `.agents`, `.claude`, `__pycache__/`, `*.pyc`) and `.gitattributes` (enforcing LF line endings on `*.sh`, `*.json`, `*.py`, `*.ps1`, `*.md`) and verify with `git status` and LF checks that tracked files use LF.
- [x] 1.2 Create `recipes/go.x86_64.json` (Go `1.27.4`, schema 2, digest-pinned `docker.io/library/golang@sha256:4fa7c968ba93f1635670522dbb01a2c78150443e1385746924566079f36570ea` `/usr/local/go`, `GOTOOLCHAIN=local`, `GOTELEMETRY=off`, `GOCACHE=/tmp/go-build`, `GOPATH=/tmp/go`, `registries: ["go"]`, `default: true`, check `["go", "version"]`, notes) and `mirrors/go.template.json` (reference Go mirror profile for `https://proxy.golang.org/` + `sumdb` `https://sum.golang.org/` without wildcard prefixes), and verify both parse as valid JSON matching `sandbox-container`'s `validate_recipe` and `mirror_policy` schemas.

## 2. Unix host installer (`build.sh`) and host unit tests

- [x] 2.1 Implement executable `build.sh` (LF, `0755`) supporting `--arch`, `--recipe-dir`, repeatable `--module-prefix`, `--probe-path`, `--mirror-name`, `--mirror-default`, `--no-register-hint`, and `--help`, enforcing non-root execution, inside-kit refusal, `0700` output directory creation and `trusted()` ancestor permission checks, atomic file writes, strict Go mirror policy validation, `register_dir` selection (`$kit` vs `$kit/tests`), and separate toolchain + optional mirror registration commands; verify syntax with `bash -n build.sh`.
- [x] 2.2 Create `tests/test_build_sh.py` (Python standard library `unittest`) covering `build.sh` defaults, custom `--recipe-dir`, `0700` and untrusted-ancestor refusal, inside-kit refusal, home-parent `tests/` registration directory fallback, `--arch` normalization and unsupported `aarch64` refusal, atomic reinstall, `--module-prefix` generation/deduplication/validation failures, `--probe-path`, `--mirror-name`, `--mirror-default`, `--no-register-hint`, recipe/template validation, and LF line endings, and verify `python3 -m unittest discover -s tests -v` passes completely.

## 3. Windows host installer (`build.ps1`) and PowerShell tests

- [x] 3.1 Implement `build.ps1` (PowerShell 5.1 and 7 compatible, LF, UTF-8 without BOM output for JSON) with parity to `build.sh` (`-Arch`, `-RecipeDir`, `-ModulePrefix`, `-ProbePath`, `-MirrorName`, `-MirrorDefault`, `-NoRegisterHint`), validating local drive letters, refusing UNC/non-drive paths and inside-kit paths, atomically writing `go-<version>.json` and optional `<mirror-name>-mirror-<revision>.json`, and printing properly single-quoted PowerShell registration commands (`Set-Location -LiteralPath '...'` and separate `--container-toolchain add` / optional `--container-mirror add` + `verify`); verify parse/lint with `sandbox-container/tools/powershell.sh` (or `pwsh` parser when available).
- [x] 3.2 Create `tests/build_ps1_tests.ps1` covering `build.ps1` defaults, `-RecipeDir`, UNC/non-drive and inside-kit refusals, `-Arch` normalization and unsupported `aarch64` refusal, atomic replace, `-ModulePrefix` generation/deduplication/validation failures, `-ProbePath`, `-MirrorName`, `-MirrorDefault`, `-NoRegisterHint`, UTF-8-no-BOM output, and apostrophe/space quoting, and verify the suite runs cleanly where PowerShell is available (and record any host-only Windows PS 5.1/7 verification needed after apply).

## 4. Session smoke tests and operator documentation

- [x] 4.1 Create executable `tests/smoke-go.sh` (LF) verifying `/toolchains/go/env.sh`, pinned `go1.27.4` version, `GOTOOLCHAIN=local`, `GOTELEMETRY=off`, `GOCACHE=/tmp/go-build`, `GOPATH=/tmp/go`, offline `go test ./...`, and `go build` + binary execution using a workspace `GOTMPDIR` with guaranteed cleanup on exit, plus `tests/smoke-go-mirror.sh` (LF) verifying `GOPROXY` and non-`off` `GOSUMDB`, approved `go get` download, and unapproved module denial with cleanup on exit; verify both with `bash -n` and add missing-toolchain/diagnostic unit checks in `tests/test_build_sh.py`.
- [x] 4.2 Write `README.md` covering native Linux, standalone WSL2, Windows Podman Machine, and current macOS/ARM64 status, prerequisites, `build.sh`/`build.ps1` install and separate registration commands (explicitly warning against running `add` from `~`), library management (`list`, `verify`, `remove`), `GOTMPDIR` guidance, Go mirror setup with `--module-prefix` / `--probe-path` (`sandbox-ref-38+`), and both smoke tests; add README contract assertions to `tests/test_build_sh.py` and verify they pass.

## 5. Cross-cutting verification

- [x] 5.1 Run full static and unit checks across the repository (`bash -n build.sh tests/smoke-go.sh tests/smoke-go-mirror.sh`, `python3 -m unittest discover -s tests -v`, `git diff --check`, `openspec validate add-go-toolchain --strict`), cross-validate `recipes/go.x86_64.json` and a `build.sh`-generated Go mirror profile directly against `sandbox-container/setup/toolchains.py` and `sandbox-container/network/mirror_policy.py`, and confirm every check passes with zero errors or warnings.

## Workflow follow-up

- Run `openspec-archive-change` in `go-toolchain`, sync `openspec/specs/go-toolchain/spec.md`, and commit on `main`.
- On real Linux/WSL2 and Windows Podman Machine hosts (with `sandbox-ref-38` installed), run `./build.sh` / `.\build.ps1` with `--module-prefix github.com/google/uuid`, execute the printed `--container-toolchain add`, `--container-mirror add`, and `--container-mirror verify go` commands, and run `bash tests/smoke-go.sh` and `bash tests/smoke-go-mirror.sh` inside a sandbox session, plus `tests/build_ps1_tests.ps1` on Windows PowerShell 5.1 and 7.
