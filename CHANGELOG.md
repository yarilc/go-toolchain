# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.1.0] - 2026-12-21

### Changed

- Refreshed the pinned `docker.io/library/golang:1.27.5` source image digests from `sha256:6db9523eb7ed...` (`x86_64`) and `sha256:415670ab4a30...` (`aarch64`) to the 2026-12-19 build `sha256:3e9fdd830830e9c6005d172aefd8a14aa1fd193c9975c6cb244b7810173f6d1a` (`x86_64`) and `sha256:18472be64fa41bf765d64a23f6e4098f52cc60f10bfb9e17fd217a08010a58ae` (`aarch64`); Go remains `1.27.5` with identical `/usr/local/go` layers.
- The recipes need Hull `v1.2.0` or later, whose sessions provide the guest cache `/hull-cache` and the per-session scratch `/hull-scratch` (hull-core `hull-ref-18` and later). The module cache moves to `GOPATH=/hull-cache/go`, kept across sessions of the same project, and the build cache and temporary build directory to `GOCACHE=/hull-scratch/go-build` and `GOTMPDIR=/hull-scratch`. Nothing is cached in the session's 128 MiB `/tmp` any more, and `go test` and repeated `go run` work without a workspace `GOTMPDIR`. The smoke tests stop with a pointer to the README prerequisites in a session that lacks the two directories.
- The README installs, upgrades and rolls back the kit from its verified GitHub Release, extracted under `~/kits/` or `C:\Kits\`, instead of a clone of `main`. Cloning, smoke tests and host unit tests moved to the section "Maintainers: working from a clone".
- When the kit has no `tests/` directory to register from, `build.sh` and `build.ps1` now tell the operator to move the kit into a subdirectory such as `~/kits/` or `C:\Kits\`, instead of cloning it again.
- The release packaging (hull-core `kit-ref-4`) refuses a README whose release archive names or download paths name another version than `VERSION`, or that names no archive of `VERSION`.

### Pinned components

- Go `1.27.5` (`docker.io/library/golang`, 2026-12-19 digest-pinned per architecture)

## [1.0.0] - 2026-12-11

### Added

First stable release. Pinned components:

- Go 1.27.5 (`docker.io/library/golang`, digest-pinned per architecture)

### Fixed

- On Windows, `build.ps1` publishes each toolchain recipe with the read-only attribute, so `--hull-toolchain add` accepts it under default DrvFS permissions; a rebuild replaces a read-only recipe.

### Release process

- Published as a GitHub Release with reproducible source archives, `SHA256SUMS` and build provenance attestations, gated by kit CI and the operator smoke record `release-smoke.json` (x86_64 and aarch64).
