# Proposal

## Why

`go-toolchain` currently pins only `recipes/go.x86_64.json`, so running `./build.sh` on an Apple Silicon Mac (`arm64` -> `aarch64`) or on a native Linux `aarch64` host exits with an unsupported-architecture error. With `sandbox-container` `sandbox-ref-47` (native macOS managed command) and `sandbox-ref-48` (enforcing SELinux toolchain library labeling), operators on Apple Silicon Macs can now run `./build.sh` and register Go toolchains and mirrors natively from their Mac terminal once a reviewed `aarch64` recipe is published.

## What Changes

- Publish `recipes/go.aarch64.json` pinning Go `1.27.4` from the verified `linux/arm64/v8` manifest child (`docker.io/library/golang@sha256:8d18482ddade3123e2288535ea760ac7027541b54b3e655802327607306f5da9`) of the same official `golang:1.27.4` OCI index already used by `recipes/go.x86_64.json`, with identical environment, `registries`, notes, and offline check.
- Update `README.md` to document dual-architecture (`x86_64` and `aarch64`) support and the native macOS Apple Silicon operator workflow (Model B: running `./build.sh` and the printed `sandbox-container --container-toolchain add` / `--container-mirror add` commands directly from the Mac terminal, with `sandbox-ref-48+` SELinux note).
- Extend `tests/test_build_sh.py` and `tests/build_ps1_tests.ps1` to validate `recipes/go.aarch64.json`, `--arch aarch64` / `--arch arm64` selection, updated unsupported-architecture reporting (`aarch64, x86_64`), and updated `README.md` coverage.

## Capabilities

### New Capabilities

### Modified Capabilities
- `go-toolchain`: Add a reviewed `recipes/go.aarch64.json` recipe variant for Linux `aarch64` / Apple Silicon macOS, update architecture selection and unsupported-architecture scenarios, and document the native macOS Apple Silicon operator workflow.

## Impact

- New recipe file: `recipes/go.aarch64.json` (zero changes required to `build.sh`, `build.ps1`, `mirrors/go.template.json`, or `tests/smoke-go*.sh`, which already support `aarch64`/`arm64` auto-discovery).
- Updated documentation: `README.md`.
- Updated host tests: `tests/test_build_sh.py` and `tests/build_ps1_tests.ps1`.
- No breaking changes for `x86_64` Linux, WSL2, or Windows operators (`recipes/go.x86_64.json` stays unchanged).
