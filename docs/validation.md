# Validation record

## Kit pin refresh (2026-12-21)

Maintenance update on branch `refresh-kit-pins` (edit commit `7393ca5`),
applying the admitted `golang:1.27.5` digest refresh from the family-wide
"Kit update check (2026-12-21)" in `hull-core` `docs/validation.md` and naming
Hull `v1.2.0` as the minimum Hull prerequisite in `README.md` and `CHANGELOG.md`
(per `toolchain-kit-storage`).

### Environment

- Hull session on Linux `aarch64` (Debian 12 runtime image), Python 3.11.2,
  OpenSpec 2.3.0.
- PowerShell checks ran offline in `localhost/powershell:1.0.0` (PowerShell
  7.6.11 LTS, PSScriptAnalyzer 1.25.0).
- ShellCheck 0.12.0 ran offline via `hull-core/tools/shellcheck.sh`
  (`docker.io/koalaman/shellcheck@sha256:f619045892a01fc24fca1f0e496db18fc4f8db6f71bd691d3042ad33bfac6514`,
  `linux/amd64` under emulation).

### Admission

Check time: `2026-12-21T16:19Z` (36-hour threshold: `2026-12-20T04:19Z`).

| Input | Previous pin | Releases after the pin (publication time, source) | Excluded (condition, source read) | Decision | Pending (candidate at) |
| --- | --- | --- | --- | --- | --- |
| `docker.io/library/golang:1.27.5` (`recipes/go.{x86_64,aarch64}.json`) | `x86_64` index `sha256:6db9523eb7ed` (amd64 `6fe2543c0b54`), `aarch64` `sha256:415670ab4a30` | 2026-12-19 rebuild: multi-arch index `3e9fdd830830` (pushed 12-19T16:23Z, Docker Hub; amd64 `187ee4553ae5` created 12-19T04:15Z, arm64 `18472be64fa4` created 12-19T04:17Z). Go on `go.dev` remains `1.27.5` | none; Docker Hub layer inspection verified layer 4 (`/usr/local/go` `COPY /target/ /`) is byte-identical on both `amd64` (`690722e8f1df`) and `arm64` (`aaea1a0a974c`) | admit `x86_64` `sha256:3e9fdd830830e9c6005d172aefd8a14aa1fd193c9975c6cb244b7810173f6d1a` and `aarch64` `sha256:18472be64fa41bf765d64a23f6e4098f52cc60f10bfb9e17fd217a08010a58ae` | none |

### Main spec lines updated in place

`openspec/specs/go-toolchain/spec.md`:

- Line 14: `x86_64` `golang` digest `sha256:6db9523eb7ed…` -> `sha256:3e9fdd830830e9c6005d172aefd8a14aa1fd193c9975c6cb244b7810173f6d1a`.
- Line 18: `aarch64` `golang` digest `sha256:415670ab4a30…` -> `sha256:18472be64fa41bf765d64a23f6e4098f52cc60f10bfb9e17fd217a08010a58ae`.

### Verification

Unit tests ran in a `Gemini Hydrogen` subagent from a prepared script with its
own scratch directory and log; the report was verified directly against the
log.

| Check | Result |
| --- | --- |
| `python3 -B -m unittest discover -v -s tests -p 'test_*.py'` | Pass: 29 tests, OK |
| `hull-core/setup/toolchains.py validate_recipe` on `recipes/go.{x86_64,aarch64}.json` | Pass |
| `hull-core/tools/shellcheck.sh` (ShellCheck 0.12.0, warning level) | Pass: 0 findings |
| PSScriptAnalyzer 1.25.0 (warning/error) on `build.ps1` and `tests/build_ps1_tests.ps1` | Pass: 0 findings |
| `tests/build_ps1_tests.ps1` (PowerShell 7.6.11 on Linux) | Pass: 13 passed, 0 failed |
| `openspec validate --all` | Pass: 1 passed, 0 failed (only pre-existing >500-char requirement warnings unchanged from `main`) |
| Reproducible packaging dry-run (`package_kit.py` twice + `sha256sum -c` + `cmp SHA256SUMS`), `--check-version`, `--check-tag` | Pass |
| `legacy-names.py`, CRLF check, `git diff --cached --check`, `privacy.py identity`, `privacy.py staged` | Pass |

### Unavailable in this session

- **Windows PowerShell 5.1 and host `--hull-toolchain add` / offline & mirror smokes:**
  no Windows host or host wrapper CLI in the session.

### Follow-up

- Merged locally into `main`, awaiting push by the user and confirmation of
  hosted CI `verify` on the pushed commit.
- Candidate `v1.1.0` packaging and operator smokes on `x86_64` and `aarch64`
  (covering `move-kit-caches-to-hull-cache` under Hull `v1.2.0`) when the user
  starts the next kit release.

## Release v1.1.0 candidate (2026-12-21)

Release candidate preparation on branch `prepare-v1.1.0` (edit commit
`d78cb85`). The previous pin refresh on `main` (`e53e9a44ab27`) passed hosted
GitHub Actions `ci.yml` (`verify`, run `50848507991`, attempt 1).

### Changes

- Bumped `VERSION` from `1.0.0` to `1.1.0`, promoted `## [Unreleased]` in
  `CHANGELOG.md` to `## [1.1.0] - 2026-12-21` with pinned components, and
  updated `README.md` and `tests/build_ps1_tests.ps1` to `1.1.0`.
- Left `release-smoke.json` unchanged pending operator smoke runs on `x86_64`
  and `aarch64` against the merged candidate commit.

### Verification

Unit tests and metadata/packaging checks ran in a `Gemini Hydrogen` subagent
from a prepared script with its own scratch directory and log; every result
was verified directly against the log.

| Check | Result |
| --- | --- |
| `package_kit.py --check-version`, `--check-tag v1.1.0`, `--extract-notes 1.1.0`, `--report-smoke` | Pass (`go-toolchain 1.1.0`, `v1.1.0`; `--report-smoke` notes `release-smoke.json` does not yet record `1.1.0`) |
| Reproducible packaging dry-run (`v1.1.0` x2 + `sha256sum -c` + `cmp SHA256SUMS`, 9 files) | Pass |
| Host unit tests (`test_build_sh.py` 26, `test_reference_copy.py` 2, `test_release.py` 1) | Pass: 29 tests, OK |
| PSScriptAnalyzer 1.25.0 (0 findings) and `tests/build_ps1_tests.ps1` (PowerShell 7.6.11 on Linux) | Pass: 13 passed, 0 failed |
| `openspec validate --all`, `legacy-names.py`, CRLF check, `git diff --check`, `privacy.py` | Pass |

### Follow-up

- Merged locally into `main`, awaiting push and hosted CI `verify` on the
  candidate commit.
- Operator smoke runs on `x86_64` and `aarch64` (`tests/smoke-go.sh` under
  Hull `v1.2.0`), then record only `release-smoke.json`, push, verify CI, and
  tag `v1.1.0`.
