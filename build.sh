#!/usr/bin/env bash
# Install the kit's sandbox Go toolchain recipe, go-<version>.json, and
# optionally an operator-scoped Go dependency mirror profile outside the kit
# (README.md, Operators: Linux, WSL2, and macOS). Nothing is built: the recipe
# pins the official Go OCI image by digest, and --container-toolchain add pulls
# and extracts /usr/local/go on demand.
#
# Usage: ./build.sh [OPTIONS]
#
#   --arch ARCH               target Linux architecture: x86_64 or aarch64
#                             (default: host architecture; amd64/arm64 normalized)
#   --recipe-dir DIR          where to write the recipe and mirror profile
#                             (default: ${XDG_CONFIG_HOME:-$HOME/.config}/go-toolchain)
#   --module-prefix PREFIX    approved Go module prefix for a generated Go mirror
#                             profile (repeatable; e.g. github.com/google/uuid)
#   --probe-path PATH         optional Go proxy probe path for --container-mirror
#                             verify (useful with organization-level prefixes,
#                             e.g. github.com/google/uuid/@v/list)
#   --mirror-name NAME        generated mirror profile name (default: go)
#   --mirror-default          set "default": true on the generated mirror profile
#                             (default: false)
#   --no-register-hint        omit installed paths and registration commands
#   -h, --help                show this help text
#
# The script needs no network and no container engine. It never changes the
# sandbox toolchain or mirror libraries: it prints separate commands to register
# the toolchain and (optionally) the Go mirror profile.
set -Eeuo pipefail

NAME='go'
MIRROR_REVISION='1'
WRAPPERS='sandbox-container, claude-container, codex-container, opencode-container, pi-container or antigravity-container'

die() { printf 'build.sh: %s\n' "$*" >&2; exit 1; }

usage() {
    sed -n '2,/^[^#]/s/^# \{0,1\}//p' "${BASH_SOURCE[0]}"
}

kit=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
default_config_root=${XDG_CONFIG_HOME:-${HOME:+$HOME/.config}}
recipe_dir=${default_config_root:+$default_config_root/go-toolchain}
arch=''
mirror_name='go'
mirror_name_set=false
mirror_default=false
probe_path=''
probe_path_set=false
register_hint=true
module_prefixes=()

while (($#)); do
    case "$1" in
        --arch) (($# >= 2)) || die '--arch needs an architecture (x86_64 or aarch64)'; arch=$2; shift 2 ;;
        --recipe-dir) (($# >= 2)) || die '--recipe-dir needs a directory'; recipe_dir=$2; shift 2 ;;
        --module-prefix) (($# >= 2)) || die '--module-prefix needs a Go module prefix'; module_prefixes+=("$2"); shift 2 ;;
        --probe-path) (($# >= 2)) || die '--probe-path needs a Go proxy path'; probe_path=$2; probe_path_set=true; shift 2 ;;
        --mirror-name) (($# >= 2)) || die '--mirror-name needs a profile name'; mirror_name=$2; mirror_name_set=true; shift 2 ;;
        --mirror-default) mirror_default=true; shift ;;
        --no-register-hint) register_hint=false; shift ;;
        -h|--help) usage; exit 0 ;;
        *) die "unknown argument: $1 (see ./build.sh --help)" ;;
    esac
done

[[ -n "$recipe_dir" ]] || die 'cannot determine default recipe directory (HOME and XDG_CONFIG_HOME are unset); pass --recipe-dir DIR'

# The installed files belong to the user who registers toolchains and mirrors:
# the sandbox runs as that user, and root writes to its own configuration directory.
if [[ "$(id -u)" == 0 ]]; then
    die 'run build.sh as your own user, the one that registers sandbox toolchains: root writes files to its own configuration directory'
fi

if ((${#module_prefixes[@]} == 0)); then
    if [[ "$probe_path_set" == true || "$mirror_name_set" == true || "$mirror_default" == true ]]; then
        die '--probe-path, --mirror-name, and --mirror-default require at least one --module-prefix'
    fi
fi

command -v python3 >/dev/null || die 'python3 is not installed; the sandbox wrappers need it on this host too'

python3 -I - \
    "$kit" \
    "$recipe_dir" \
    "$arch" \
    "$NAME" \
    "$MIRROR_REVISION" \
    "$mirror_name" \
    "$mirror_default" \
    "$probe_path_set" \
    "$probe_path" \
    "$register_hint" \
    "$WRAPPERS" \
    -- \
    ${module_prefixes[@]+"${module_prefixes[@]}"} <<'PY'
import ipaddress
import json
import os
from pathlib import Path
import re
import shlex
import stat
import sys
import tempfile

(
    kit_arg,
    recipe_dir_arg,
    arch_arg,
    name,
    mirror_revision,
    mirror_name,
    mirror_default_arg,
    probe_path_set_arg,
    probe_path,
    register_hint_arg,
    wrappers,
    sep,
    *prefixes_raw,
) = sys.argv[1:]
assert sep == '--'

mirror_default = mirror_default_arg == 'true'
probe_path_set = probe_path_set_arg == 'true'
register_hint = register_hint_arg == 'true'

ARCH_MAP = {'x86_64': 'x86_64', 'amd64': 'x86_64', 'aarch64': 'aarch64', 'arm64': 'aarch64'}
NAME_RE = re.compile(r'[a-z0-9][a-z0-9._-]{0,63}')
VERSION_RE = re.compile(r'[A-Za-z0-9][A-Za-z0-9._+-]{0,63}')
HOST_LABEL_RE = re.compile(r'[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?')
SEGMENT_RE = re.compile(r'[A-Za-z0-9._+~-]+')
GO_SEGMENT_RE = re.compile(r'[A-Za-z0-9._+~!@-]+')
MAX_PREFIXES = 64
MAX_PROFILE_BYTES = 65536


def die(message):
    print(f'build.sh: {message}', file=sys.stderr)
    sys.exit(1)


def is_same_or_inside(path, root):
    return path == root or root in path.parents


def validate_hostname(host):
    if not host or not host.isascii() or host != host.lower() or host.endswith('.'):
        return False
    if len(host) > 253 or '.' not in host:
        return False
    if not all(HOST_LABEL_RE.fullmatch(label) for label in host.split('.')):
        return False
    try:
        ipaddress.ip_address(host)
    except ValueError:
        return True
    return False


def validate_module_prefixes(values):
    if not 1 <= len(values) <= MAX_PREFIXES:
        die(f'--module-prefix accepts between 1 and {MAX_PREFIXES} entries')
    cleaned = []
    for prefix in values:
        if (not prefix or len(prefix) > 512 or not prefix.isascii()
                or any(ord(c) <= 0x20 or ord(c) == 0x7f for c in prefix)):
            die(f'invalid --module-prefix {prefix!r}: use an ASCII module prefix without whitespace or control characters')
        host, *parts = prefix.split('/')
        if not validate_hostname(host):
            die(f'invalid --module-prefix {prefix!r}: host {host!r} must be a lowercase DNS hostname without wildcards or IPs')
        if any(part in ('', '.', '..') or not SEGMENT_RE.fullmatch(part) for part in parts):
            die(f'invalid --module-prefix {prefix!r}: invalid path segment')
        if prefix not in cleaned:
            cleaned.append(prefix)
    return cleaned


def validate_probe_path(value, is_set):
    if not is_set:
        return None
    if (not value or len(value) > 4096 or not value.isascii() or value.startswith('/')
            or any(ord(c) <= 0x20 or ord(c) == 0x7f for c in value)):
        die(f'invalid --probe-path {value!r}: must be a non-empty relative ASCII path without leading slash or spaces')
    parts = value.split('/')
    if any(part in ('', '.', '..') or not GO_SEGMENT_RE.fullmatch(part) for part in parts):
        die(f'invalid --probe-path {value!r}: contains an invalid Go proxy path segment')
    return value


def check_trusted_dir(target):
    """Mirror sandbox-container/setup/common.py:trusted() before creating or writing files."""
    uid = os.getuid()
    resolved = target.resolve(strict=False)
    for candidate in (target, *target.parents, resolved, *resolved.parents):
        if os.path.lexists(candidate):
            linfo = os.lstat(candidate)
            if stat.S_ISLNK(linfo.st_mode):
                if linfo.st_uid not in (0, uid):
                    die(f'unsafe symlink in recipe directory path: {candidate}')
                if not candidate.exists():
                    die(f'broken symlink in recipe directory path: {candidate}')
            info = os.stat(candidate)
            if candidate == target or candidate == resolved:
                if stat.S_ISLNK(linfo.st_mode):
                    die(f'recipe directory {target} must not be a symlink; choose a real private directory')
                if not stat.S_ISDIR(info.st_mode):
                    die(f'recipe directory {target} exists and is not a directory')
                if info.st_uid != uid:
                    die(f'recipe directory {target} is not owned by your user; choose another --recipe-dir')
            elif info.st_uid not in (0, uid):
                die(f'unsafe ancestor directory {candidate}: not owned by your user or root; choose another --recipe-dir')
            if info.st_mode & 0o022:
                die(f'unsafe directory permissions on {candidate} ({oct(stat.S_IMODE(info.st_mode))}): '
                    'sandbox --container-mirror requires ancestors not writable by group or others '
                    f'(fix with chmod 700 {shlex.quote(str(candidate))} or pass --recipe-dir)')


def write_atomic(directory, filename, data):
    fd, tmp_path = tempfile.mkstemp(prefix=f'.{filename}.', dir=str(directory))
    try:
        with os.fdopen(fd, 'wb') as handle:
            handle.write(data)
        os.chmod(tmp_path, 0o644)
        os.replace(tmp_path, str(directory / filename))
    except BaseException:
        try:
            os.unlink(tmp_path)
        except OSError:
            pass
        raise


kit = Path(kit_arg).resolve(strict=True)
if not recipe_dir_arg.startswith('/'):
    recipe_dir_abs = Path(os.path.abspath(recipe_dir_arg))
else:
    recipe_dir_abs = Path(os.path.normpath(recipe_dir_arg))
recipe_dir_resolved = recipe_dir_abs.resolve(strict=False)

if is_same_or_inside(recipe_dir_abs, kit) or is_same_or_inside(recipe_dir_resolved, kit):
    die(f'the recipe directory {recipe_dir_abs} is inside the kit; the sandbox refuses recipes inside '
        "a session's writable mounts, so choose a directory outside it (--recipe-dir)")

recipes_dir = kit / 'recipes'
available_arches = sorted(
    path.name[len(f'{name}.'):-len('.json')]
    for path in recipes_dir.glob(f'{name}.*.json')
    if path.is_file()
)
if not available_arches:
    die(f'no reviewed recipes found under {recipes_dir}')

raw_arch = arch_arg or os.uname().machine
selected_arch = ARCH_MAP.get(raw_arch.lower())
if selected_arch is None:
    die(f'unsupported architecture {raw_arch!r}; use one of: {", ".join(available_arches)}')

source_recipe = recipes_dir / f'{name}.{selected_arch}.json'
if not source_recipe.is_file():
    die(f'no reviewed Go recipe for architecture {selected_arch}; available: {", ".join(available_arches)} (see README.md)')

try:
    recipe_bytes = source_recipe.read_bytes()
    recipe_obj = json.loads(recipe_bytes.decode('utf-8'))
except (OSError, UnicodeDecodeError, ValueError) as error:
    die(f'cannot read {source_recipe}: {error}')

if not isinstance(recipe_obj, dict) or recipe_obj.get('name') != name:
    die(f'{source_recipe} does not name the toolchain {name}')
version = recipe_obj.get('version')
if not isinstance(version, str) or not VERSION_RE.fullmatch(version):
    die(f'{source_recipe} has no usable version: {version!r}')

# Validate all mirror options before touching the filesystem.
mirror_bytes = None
mirror_filename = None
if prefixes_raw:
    if not NAME_RE.fullmatch(mirror_name):
        die(f'invalid --mirror-name {mirror_name!r}: must match [a-z0-9][a-z0-9._-]{{0,63}}')
    prefixes = validate_module_prefixes(prefixes_raw)
    checked_probe = validate_probe_path(probe_path, probe_path_set)
    upstream = {
        'id': 'goproxy',
        'ecosystem': 'go',
        'base_url': 'https://proxy.golang.org/',
        'sumdb': {'base_url': 'https://sum.golang.org/'},
        'module_prefixes': prefixes,
    }
    if checked_probe is not None:
        upstream['probe_path'] = checked_probe
    mirror_profile = {
        'schema': 1,
        'name': mirror_name,
        'revision': mirror_revision,
        'default': mirror_default,
        'upstreams': [upstream],
    }
    mirror_bytes = (json.dumps(mirror_profile, indent=2) + '\n').encode('utf-8')
    if len(mirror_bytes) > MAX_PROFILE_BYTES:
        die('generated mirror profile exceeds the 64 KiB sandbox limit')
    mirror_filename = f'{mirror_name}-mirror-{mirror_revision}.json'

# Validate trusted ancestors and determine registration directory before writing.
check_trusted_dir(recipe_dir_abs)

register_dir = kit
kit_parent = kit.parent
if kit_parent == Path('/') or is_same_or_inside(recipe_dir_abs, kit_parent) or is_same_or_inside(recipe_dir_resolved, kit_parent):
    register_dir = kit / 'tests'
    if not register_dir.is_dir():
        die(f'the kit has no tests directory ({register_dir}); clone the kit again')

# Create missing directories privately (0700) so --container-mirror add trusted() succeeds.
old_umask = os.umask(0o077)
try:
    recipe_dir_abs.mkdir(mode=0o700, parents=True, exist_ok=True)
    os.chmod(recipe_dir_abs, 0o700)
finally:
    os.umask(old_umask)

recipe_filename = f'{name}-{version}.json'
write_atomic(recipe_dir_abs, recipe_filename, recipe_bytes)
recipe_path = recipe_dir_abs / recipe_filename

mirror_path = None
if mirror_bytes is not None:
    write_atomic(recipe_dir_abs, mirror_filename, mirror_bytes)
    mirror_path = recipe_dir_abs / mirror_filename

print(f'\nInstalled the {name} {version} recipe ({selected_arch}; nothing to build: it pins the image by digest).')
if mirror_path is not None:
    print(f'Generated the {mirror_name} Go mirror profile ({len(prefixes)} approved module prefix'
          f'{"es" if len(prefixes) != 1 else ""}).')

if register_hint:
    print(f'Recipe: {recipe_path}')
    if mirror_path is not None:
        print(f'Mirror profile: {mirror_path}')
    print(f'\nRegister the toolchain with any sandbox wrapper ({wrappers}), for example:\n')
    print(f'  cd {shlex.quote(str(register_dir))} && sandbox-container --container-toolchain add {shlex.quote(str(recipe_path))}')
    if mirror_path is not None:
        print('\nOptionally register and verify the Go mirror profile (for mirror or provider mode, sandbox-ref-38+):\n')
        print(f'  cd {shlex.quote(str(register_dir))} && sandbox-container --container-mirror add {shlex.quote(str(mirror_path))}')
        print(f'  sandbox-container --container-mirror verify {shlex.quote(mirror_name)}')
    else:
        print('\nNo Go mirror profile was generated (Go requires explicit operator-approved module_prefixes).')
        print('To generate one for mirror or provider mode, rerun with --module-prefix, for example:\n')
        print('  ./build.sh --module-prefix github.com/google/uuid')
    print('\nRun registration commands as printed, not from ~: the wrappers refuse files inside the directory they run from.')
PY
