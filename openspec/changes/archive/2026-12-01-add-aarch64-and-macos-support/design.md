# Design

## Context

See `proposal.md` for motivation. `go-toolchain` already implements architecture auto-discovery in both `build.sh` and `build.ps1` (normalizing `amd64`/`x64` to `x86_64` and `arm64` to `aarch64`, scanning `recipes/go.*.json`) and `tests/smoke-go.sh` already selects `recipes/go.$arch.json` from `uname -m`.

Upstream inspection on 2026-12-01 confirmed that the OCI digest already pinned in `recipes/go.x86_64.json` (`docker.io/library/golang@sha256:4fa7c968ba93f1635670522dbb01a2c78150443e1385746924566079f36570ea`) is a multi-platform OCI image index (`application/vnd.oci.image.index.v1+json`) containing:
- `linux/amd64`: `sha256:fb7cceb528b47141eccd9b60bf3cbd27d5ef5f8cf5b7d338bec866da495b50dc`
- `linux/arm64/v8`: `sha256:8d18482ddade3123e2288535ea760ac7027541b54b3e655802327607306f5da9` (image config verified: `os=linux`, `architecture=arm64`, `variant=v8`, `GOLANG_VERSION=1.27.4`)

## Goals / Non-Goals

**Goals:**
- Publish `recipes/go.aarch64.json` pinned explicitly to the verified `linux/arm64/v8` manifest digest so `aarch64` Linux hosts and Apple Silicon Macs install Go `1.27.4` natively with zero script changes.
- Document the native macOS terminal workflow (Model B, using the managed `~/.local/bin/<wrapper>` command from `sandbox-ref-47+` and SELinux toolchain library support from `sandbox-ref-48+`).
- Keep `recipes/go.x86_64.json`, `build.sh`, `build.ps1`, and `mirrors/go.template.json` unchanged.

**Non-Goals:**
- Changing the Go version (`1.27.4`) or modifying the `x86_64` recipe digest.
- Adding a `podman machine ssh` bridge to `build.sh` (unnecessary for zero-build recipe kits because the macOS wrapper entry already forwards `--container-toolchain add` and `--container-mirror add` into the Podman Machine over the shared `$HOME` mount).

## Decisions

1. **Pin the platform-specific `linux/arm64/v8` child digest in `recipes/go.aarch64.json`.**
   - Using `docker.io/library/golang@sha256:8d18482ddade3123e2288535ea760ac7027541b54b3e655802327607306f5da9` matches the platform-specific manifest pinning pattern established by `node-toolchain` and `sandbox-container` (Rocky Linux 9 ARM64 manifest `sha256:6e04b867...`) and guarantees that `recipes/go.aarch64.json` cannot silently resolve to an `amd64` manifest.
   - *Alternative considered:* Reusing the multi-arch index digest `sha256:4fa7c968...` in both files. Rejected because an explicit platform digest makes `x86_64` vs `aarch64` recipe files unambiguously distinct and verifiable by tests.
2. **Document macOS Model B directly in `README.md`.**
   - On Apple Silicon Macs with `sandbox-ref-47+` and `sandbox-ref-48+`, cloning `~/kits/go-toolchain` on the Mac makes both the kit and `~/.config/go-toolchain` visible inside the `libkrun` Podman Machine at the same `/Users/<user>/...` path. Operators run `./build.sh` and the printed `sandbox-container --container-toolchain add` / `--container-mirror add` commands directly from the Mac terminal, keeping ancestor directories non-group/world-writable (`chmod 700 ~/.config` if needed).

## Risks / Trade-offs

- [Apple Silicon `libkrun` real hardware validation cannot run inside this x86_64 WSL2 working session] → The `linux/arm64/v8` OCI config (`GOLANG_VERSION=1.27.4`, `os=linux`, `arch=arm64`) was verified directly against Docker Hub, and host unit suites verify exact recipe bytes, `--arch aarch64`/`arm64`, and registration paths; real Apple Silicon `sandbox-container --container-toolchain add` + `bash tests/smoke-go.sh` + `bash tests/smoke-go-mirror.sh` follow in Step 1 hardware validation.
