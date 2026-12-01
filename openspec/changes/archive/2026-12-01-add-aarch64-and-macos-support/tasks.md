# Tasks

## 1. ARM64 Go 1.27.4 recipe and host tests

- [x] 1.1 Create `recipes/go.aarch64.json` (LF, UTF-8 without BOM) mirroring `recipes/go.x86_64.json` with the verified `linux/arm64/v8` OCI digest `docker.io/library/golang@sha256:8d18482ddade3123e2288535ea760ac7027541b54b3e655802327607306f5da9` and path `/usr/local/go`; update `tests/test_build_sh.py` and `tests/build_ps1_tests.ps1` to validate `recipes/go.aarch64.json`, `--arch aarch64` / `--arch arm64` selection (`-Arch aarch64` / `-Arch arm64`), and unsupported-architecture diagnostics listing `aarch64, x86_64`, and verify with `python3 -m unittest discover -s tests -v` (in Docgen/trusted temp dir).

## 2. macOS Model B and dual-architecture documentation

- [x] 2.1 Update `README.md` (intro, Architecture status table, and `macOS (Apple Silicon Podman Machine)` section) to document dual-architecture `x86_64` and `aarch64` Go `1.27.4` support and the native Mac terminal workflow (Model B, using `sandbox-ref-47+` managed command and `sandbox-ref-48+` SELinux toolchain support); update `ReadmeTests` in `tests/test_build_sh.py` and verify with `python3 -m unittest discover -s tests -v`, `git diff --check`, and `openspec validate add-aarch64-and-macos-support --strict`.

## Follow-up after closure

- On an Apple Silicon Mac (`libkrun` Podman Machine, SELinux `Enforcing`, `sandbox-ref-48+`): run `./build.sh` from a shared checkout (`~/kits/go-toolchain`), register `go-1.27.4.json` (and an operator Go mirror profile), and run `bash tests/smoke-go.sh` and `bash tests/smoke-go-mirror.sh` inside sandbox sessions.
- On Windows PowerShell 5.1 / 7: run `tests\build_ps1_tests.ps1`.

## Workflow follow-up

- When asked, sync the delta spec, archive `add-aarch64-and-macos-support`, commit on the branch, and merge into `main`.
