"""Host unit tests for go-toolchain recipes, mirror template, and build.sh."""

import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
BUILD_SH = ROOT / 'build.sh'
X86_RECIPE = ROOT / 'recipes/go.x86_64.json'
ARM64_RECIPE = ROOT / 'recipes/go.aarch64.json'
MIRROR_TEMPLATE = ROOT / 'mirrors/go.template.json'


def path_is_trusted(path):
    """Return True when path and every existing ancestor satisfy sandbox trusted()."""
    uid = os.getuid()
    resolved = path.resolve(strict=False)
    for candidate in (path, *path.parents, resolved, *resolved.parents):
        if not os.path.lexists(candidate):
            continue
        info = os.stat(candidate)
        if info.st_uid not in (0, uid) or (info.st_mode & 0o022):
            return False
    return True


def trusted_temp_root():
    """Find a writable directory with trusted ancestors, or return None."""
    candidates = []
    for var in ('GO_TOOLCHAIN_TEST_TMPDIR', 'SANDBOX_TEST_TMPDIR'):
        value = os.environ.get(var, '').strip()
        if value:
            candidates.append(Path(value))
    home = Path.home()
    candidates.extend([home / '.cache', home, Path(tempfile.gettempdir())])
    for candidate in candidates:
        try:
            candidate.mkdir(mode=0o700, parents=True, exist_ok=True)
        except OSError:
            continue
        if candidate.is_dir() and os.access(candidate, os.W_OK | os.X_OK) and path_is_trusted(candidate):
            return candidate
    return None


class RecipeAndTemplateTests(unittest.TestCase):
    def test_x86_64_recipe_is_pinned_schema_2(self):
        recipe = json.loads(X86_RECIPE.read_text(encoding='utf-8'))
        self.assertEqual(recipe['schema'], 2)
        self.assertEqual(recipe['name'], 'go')
        self.assertEqual(recipe['version'], '1.27.4')
        self.assertIs(recipe['default'], True)
        self.assertEqual(recipe['path'], ['bin'])
        self.assertEqual(recipe['check'], ['go', 'version'])
        self.assertEqual(recipe['registries'], ['go'])
        self.assertEqual(recipe['sources'], [{
            'image': 'docker.io/library/golang@sha256:4fa7c968ba93f1635670522dbb01a2c78150443e1385746924566079f36570ea',
            'path': '/usr/local/go',
        }])
        self.assertEqual(recipe['env'], {
            'GOTOOLCHAIN': {'value': 'local'},
            'GOTELEMETRY': {'value': 'off'},
            'GOCACHE': {'value': '/tmp/go-build'},
            'GOPATH': {'value': '/tmp/go'},
        })
        self.assertTrue(any('GOTMPDIR' in note for note in recipe['notes']))
        self.assertTrue(any('--container-mirror' in note for note in recipe['notes']))

    def test_aarch64_recipe_is_pinned_schema_2(self):
        x86 = json.loads(X86_RECIPE.read_text(encoding='utf-8'))
        arm = json.loads(ARM64_RECIPE.read_text(encoding='utf-8'))
        self.assertEqual(arm['sources'], [{
            'image': 'docker.io/library/golang@sha256:8d18482ddade3123e2288535ea760ac7027541b54b3e655802327607306f5da9',
            'path': '/usr/local/go',
        }])
        for key in ('schema', 'name', 'version', 'path', 'env', 'registries', 'notes', 'check', 'default'):
            self.assertEqual(arm[key], x86[key], f'mismatch in {key}')

    def test_mirror_template_uses_public_proxy_and_sumdb_without_wildcards(self):
        template = json.loads(MIRROR_TEMPLATE.read_text(encoding='utf-8'))
        self.assertEqual(template['schema'], 1)
        self.assertEqual(template['name'], 'go')
        self.assertIs(template['default'], False)
        self.assertEqual(len(template['upstreams']), 1)
        upstream = template['upstreams'][0]
        self.assertEqual(upstream['id'], 'goproxy')
        self.assertEqual(upstream['ecosystem'], 'go')
        self.assertEqual(upstream['base_url'], 'https://proxy.golang.org/')
        self.assertEqual(upstream['sumdb'], {'base_url': 'https://sum.golang.org/'})
        prefixes = upstream['module_prefixes']
        self.assertTrue(prefixes)
        for prefix in prefixes:
            self.assertNotIn('*', prefix)
            self.assertTrue(prefix.startswith('example.com/'))

    def test_repo_text_files_use_lf_and_no_bom(self):
        patterns = ('.gitignore', '.gitattributes', 'build.sh', 'build.ps1', 'README.md',
                    'recipes/*.json', 'mirrors/*.json', 'tests/*.py', 'tests/*.sh', 'tests/*.ps1')
        checked = 0
        for pattern in patterns:
            for path in sorted(ROOT.glob(pattern)):
                if not path.is_file():
                    continue
                checked += 1
                raw = path.read_bytes()
                self.assertNotIn(b'\r', raw, f'CRLF found in {path.relative_to(ROOT)}')
                self.assertFalse(raw.startswith(b'\xef\xbb\xbf'), f'UTF-8 BOM found in {path.relative_to(ROOT)}')
        self.assertGreaterEqual(checked, 5)


class BuildShTests(unittest.TestCase):
    def setUp(self):
        self.trusted_root = trusted_temp_root()
        if self.trusted_root is not None:
            self.tmp = tempfile.TemporaryDirectory(prefix='go-tc-test-', dir=str(self.trusted_root))
            self.addCleanup(self.tmp.cleanup)
            self.work = Path(self.tmp.name)
            os.chmod(self.work, 0o700)
        else:
            self.work = None

    def require_trusted_work(self):
        if self.work is None:
            self.skipTest('No private trusted temp root found; set GO_TOOLCHAIN_TEST_TMPDIR to a 0700 directory')
        return self.work

    def run_build(self, *args, script=BUILD_SH, env=None, cwd=None):
        run_env = dict(os.environ) if env is None else dict(env)
        return subprocess.run(
            ['bash', str(script), *args],
            cwd=str(cwd or script.parent),
            env=run_env,
            capture_output=True,
            text=True,
            timeout=30,
        )

    def base_env(self, home):
        return {
            'PATH': os.environ.get('PATH', '/usr/bin:/bin'),
            'HOME': str(home),
        }

    def test_help_exits_zero(self):
        result = self.run_build('--help')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('--module-prefix', result.stdout)
        self.assertIn('--arch', result.stdout)

    def test_default_install_creates_0700_dir_and_exact_recipe_copy(self):
        work = self.require_trusted_work()
        home = work / 'home'
        home.mkdir(mode=0o700)
        result = self.run_build('--arch', 'x86_64', env=self.base_env(home))
        self.assertEqual(result.returncode, 0, result.stderr)

        out_dir = home / '.config/go-toolchain'
        recipe_file = out_dir / 'go-1.27.4.json'
        self.assertTrue(out_dir.is_dir())
        self.assertEqual(stat.S_IMODE(out_dir.stat().st_mode), 0o700)
        self.assertEqual(recipe_file.read_bytes(), X86_RECIPE.read_bytes())
        self.assertEqual([p.name for p in out_dir.iterdir()], ['go-1.27.4.json'])
        self.assertIn('sandbox-container --container-toolchain add', result.stdout)
        self.assertNotIn('--container-mirror add', result.stdout)
        self.assertIn('--module-prefix', result.stdout)

    def test_xdg_config_home_and_custom_recipe_dir_with_special_chars(self):
        work = self.require_trusted_work()
        home = work / 'home'
        xdg = work / 'xdg'
        home.mkdir(mode=0o700)
        xdg.mkdir(mode=0o700)
        env = self.base_env(home)
        env['XDG_CONFIG_HOME'] = str(xdg)
        result = self.run_build('--arch', 'amd64', env=env)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue((xdg / 'go-toolchain/go-1.27.4.json').is_file())

        spaced = work / "operator's recipes dir"
        result = self.run_build('--arch', 'x86_64', '--recipe-dir', str(spaced), env=env)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue((spaced / 'go-1.27.4.json').is_file())
        self.assertIn("operator'\"'\"'s recipes dir/go-1.27.4.json", result.stdout)

    def test_atomic_reinstall_replaces_existing_recipe(self):
        work = self.require_trusted_work()
        out_dir = work / 'out'
        out_dir.mkdir(mode=0o700)
        recipe_file = out_dir / 'go-1.27.4.json'
        recipe_file.write_text('{"stale": true}\n', encoding='utf-8')
        result = self.run_build('--arch', 'x86_64', '--recipe-dir', str(out_dir), env=self.base_env(work))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(recipe_file.read_bytes(), X86_RECIPE.read_bytes())
        self.assertEqual([p.name for p in out_dir.iterdir()], ['go-1.27.4.json'])

    def test_aarch64_and_arm64_install_exact_aarch64_recipe(self):
        work = self.require_trusted_work()
        for arch_arg in ('aarch64', 'arm64'):
            with self.subTest(arch=arch_arg):
                out_dir = work / f'out-{arch_arg}'
                result = self.run_build('--arch', arch_arg, '--recipe-dir', str(out_dir), env=self.base_env(work))
                self.assertEqual(result.returncode, 0, result.stderr)
                recipe_file = out_dir / 'go-1.27.4.json'
                self.assertEqual(recipe_file.read_bytes(), ARM64_RECIPE.read_bytes())
                self.assertIn('(aarch64;', result.stdout)

    def test_unsupported_architecture_fails_without_writing(self):
        work = self.require_trusted_work()
        out_dir = work / 'arch-out'
        for bad_arch in ('riscv64', 'ppc64le'):
            with self.subTest(arch=bad_arch):
                result = self.run_build('--arch', bad_arch, '--recipe-dir', str(out_dir), env=self.base_env(work))
                self.assertNotEqual(result.returncode, 0)
                self.assertIn('aarch64', result.stderr)
                self.assertIn('x86_64', result.stderr)
                self.assertFalse(out_dir.exists())

    def test_refuses_root_user(self):
        work = self.require_trusted_work()
        fake_bin = work / 'fake-bin'
        fake_bin.mkdir(mode=0o700)
        fake_id = fake_bin / 'id'
        fake_id.write_text('#!/bin/sh\necho 0\n', encoding='utf-8')
        os.chmod(fake_id, 0o755)
        out_dir = work / 'root-out'
        env = self.base_env(work)
        env['PATH'] = f"{fake_bin}:{env['PATH']}"
        result = self.run_build('--arch', 'x86_64', '--recipe-dir', str(out_dir), env=env)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('root', result.stderr.lower())
        self.assertFalse(out_dir.exists())

    def test_refuses_recipe_dir_inside_kit(self):
        for target in (ROOT, ROOT / 'nested-recipes'):
            with self.subTest(target=target):
                result = self.run_build('--arch', 'x86_64', '--recipe-dir', str(target))
                self.assertNotEqual(result.returncode, 0)
                self.assertIn('inside the kit', result.stderr)

    def test_refuses_untrusted_ancestor_and_symlink_recipe_dir(self):
        # /tmp is world-writable (1777) on standard Linux hosts.
        result = self.run_build('--arch', 'x86_64', '--recipe-dir', '/tmp/go-toolchain-untrusted-test')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('unsafe directory permissions', result.stderr)

        work = self.require_trusted_work()
        group_writable = work / 'gw-parent'
        group_writable.mkdir(mode=0o700)
        os.chmod(group_writable, 0o775)
        target = group_writable / 'out'
        result = self.run_build('--arch', 'x86_64', '--recipe-dir', str(target), env=self.base_env(work))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('chmod 700', result.stderr)
        self.assertFalse(target.exists())

        real_dir = work / 'real-out'
        real_dir.mkdir(mode=0o700)
        link_dir = work / 'link-out'
        link_dir.symlink_to(real_dir)
        result = self.run_build('--arch', 'x86_64', '--recipe-dir', str(link_dir), env=self.base_env(work))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('symlink', result.stderr)

    def test_kit_cloned_in_home_uses_tests_as_register_dir(self):
        work = self.require_trusted_work()
        home = work / 'home'
        home.mkdir(mode=0o700)
        kit_copy = home / 'go-toolchain'
        (kit_copy / 'recipes').mkdir(parents=True)
        (kit_copy / 'tests').mkdir(parents=True)
        shutil.copy2(BUILD_SH, kit_copy / 'build.sh')
        shutil.copy2(X86_RECIPE, kit_copy / 'recipes/go.x86_64.json')
        result = self.run_build(
            '--arch', 'x86_64',
            '--module-prefix', 'github.com/google/uuid',
            script=kit_copy / 'build.sh',
            env=self.base_env(home),
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        expected_cd = f'cd {kit_copy / "tests"} && '
        self.assertIn(expected_cd + 'sandbox-container --container-toolchain add', result.stdout)
        self.assertIn(expected_cd + 'sandbox-container --container-mirror add', result.stdout)

    def test_generate_mirror_profile_dedup_and_probe_path(self):
        work = self.require_trusted_work()
        out_dir = work / 'mirror-out'
        result = self.run_build(
            '--arch', 'x86_64',
            '--recipe-dir', str(out_dir),
            '--module-prefix', 'github.com/google/uuid',
            '--module-prefix', 'golang.org/x/text',
            '--module-prefix', 'github.com/google/uuid',
            '--probe-path', 'golang.org/x/text/@v/list',
            env=self.base_env(work),
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        mirror_file = out_dir / 'go-mirror-1.json'
        self.assertTrue(mirror_file.is_file())
        data = json.loads(mirror_file.read_text(encoding='utf-8'))
        self.assertEqual(data, {
            'schema': 1,
            'name': 'go',
            'revision': '1',
            'default': False,
            'upstreams': [{
                'id': 'goproxy',
                'ecosystem': 'go',
                'base_url': 'https://proxy.golang.org/',
                'sumdb': {'base_url': 'https://sum.golang.org/'},
                'module_prefixes': ['github.com/google/uuid', 'golang.org/x/text'],
                'probe_path': 'golang.org/x/text/@v/list',
            }],
        })
        self.assertIn('sandbox-container --container-toolchain add', result.stdout)
        self.assertIn('sandbox-container --container-mirror add', result.stdout)
        self.assertIn('sandbox-container --container-mirror verify go', result.stdout)

    def test_custom_mirror_name_default_and_no_register_hint(self):
        work = self.require_trusted_work()
        out_dir = work / 'custom-mirror'
        result = self.run_build(
            '--arch', 'x86_64',
            '--recipe-dir', str(out_dir),
            '--module-prefix', 'github.com/google/uuid',
            '--mirror-name', 'go-public',
            '--mirror-default',
            '--no-register-hint',
            env=self.base_env(work),
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        mirror_file = out_dir / 'go-public-mirror-1.json'
        data = json.loads(mirror_file.read_text(encoding='utf-8'))
        self.assertEqual(data['name'], 'go-public')
        self.assertIs(data['default'], True)
        self.assertNotIn('--container-toolchain add', result.stdout)
        self.assertNotIn('--container-mirror add', result.stdout)

    def test_mirror_options_without_prefix_fail(self):
        work = self.require_trusted_work()
        out_dir = work / 'no-prefix'
        for extra in (['--probe-path', 'golang.org/x/text/@v/list'],
                      ['--mirror-name', 'go-public'],
                      ['--mirror-default']):
            with self.subTest(extra=extra):
                result = self.run_build('--arch', 'x86_64', '--recipe-dir', str(out_dir), *extra,
                                        env=self.base_env(work))
                self.assertNotEqual(result.returncode, 0)
                self.assertIn('--module-prefix', result.stderr)
                self.assertFalse(out_dir.exists())

    def test_rejects_invalid_mirror_inputs_without_writing(self):
        work = self.require_trusted_work()
        out_dir = work / 'invalid-mirror'
        bad_cases = (
            ['--module-prefix', '*'],
            ['--module-prefix', 'github.com/*'],
            ['--module-prefix', 'GitHub.com/google/uuid'],
            ['--module-prefix', '127.0.0.1/mod'],
            ['--module-prefix', 'github.com./google/uuid'],
            ['--module-prefix', 'github.com/../etc'],
            ['--module-prefix', 'github.com/google/'],
            ['--module-prefix', 'github.com/google uuid'],
            ['--module-prefix', ''],
            ['--module-prefix', 'github.com/google/uuid', '--mirror-name', 'BadName'],
            ['--module-prefix', 'github.com/google/uuid', '--probe-path', '/golang.org/x/text/@v/list'],
            ['--module-prefix', 'github.com/google/uuid', '--probe-path', ''],
            ['--module-prefix', 'github.com/google/uuid', '--probe-path', 'golang.org/../secret'],
        )
        for extra in bad_cases:
            with self.subTest(extra=extra):
                result = self.run_build('--arch', 'x86_64', '--recipe-dir', str(out_dir), *extra,
                                        env=self.base_env(work))
                self.assertNotEqual(result.returncode, 0, result.stdout)
                self.assertFalse(out_dir.exists())


class SmokeScriptTests(unittest.TestCase):
    def setUp(self):
        root = trusted_temp_root()
        self.tmp = tempfile.TemporaryDirectory(prefix='go-tc-smoke-', dir=str(root) if root is not None else None)
        self.addCleanup(self.tmp.cleanup)
        self.work = Path(self.tmp.name)

    def make_fake_toolchain(self, *, go_script):
        tc_dir = self.work / 'toolchains' / 'go'
        bin_dir = tc_dir / 'bin'
        bin_dir.mkdir(parents=True)
        fake_go = bin_dir / 'go'
        fake_go.write_text(go_script, encoding='utf-8')
        os.chmod(fake_go, 0o755)
        env_sh = tc_dir / 'env.sh'
        env_sh.write_text(
            "export GOTOOLCHAIN='local'\n"
            "export GOTELEMETRY='off'\n"
            "export GOCACHE='/tmp/go-build'\n"
            "export GOPATH='/tmp/go'\n"
            f"export PATH='{bin_dir}':\"$PATH\"\n",
            encoding='utf-8',
        )
        return self.work / 'toolchains'

    def test_smoke_go_missing_toolchain_fails_with_readme_hint_and_no_leftovers(self):
        workspace = self.work / 'ws'
        workspace.mkdir()
        env = {'PATH': os.environ.get('PATH', '/usr/bin:/bin'), 'SANDBOX_TOOLCHAINS_MOUNT': str(self.work / 'missing')}
        result = subprocess.run(['bash', str(ROOT / 'tests/smoke-go.sh')], cwd=str(workspace),
                                env=env, capture_output=True, text=True, timeout=30)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('README.md', result.stderr)
        self.assertEqual(list(workspace.iterdir()), [])

    def test_smoke_go_passes_with_fake_toolchain_and_cleans_up(self):
        toolchains = self.make_fake_toolchain(go_script=(
            '#!/bin/sh\n'
            'case "$1" in\n'
            '  version) echo "go version go1.27.4 linux/amd64" ;;\n'
            '  test) [ -n "$GOTMPDIR" ] && [ -d "$GOTMPDIR" ] && exit 0 ;;\n'
            '  build) printf "#!/bin/sh\\necho go-smoke-ok\\n" > "$3" && chmod +x "$3" ;;\n'
            '  *) exit 1 ;;\n'
            'esac\n'
        ))
        workspace = self.work / 'ws'
        workspace.mkdir()
        env = {'PATH': os.environ.get('PATH', '/usr/bin:/bin'), 'SANDBOX_TOOLCHAINS_MOUNT': str(toolchains)}
        result = subprocess.run(['bash', str(ROOT / 'tests/smoke-go.sh')], cwd=str(workspace),
                                env=env, capture_output=True, text=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('Go offline smoke test passed (go1.27.4).', result.stdout)
        self.assertEqual(list(workspace.iterdir()), [])

    def test_smoke_go_mirror_checks_preconditions_and_negative_control(self):
        toolchains = self.make_fake_toolchain(go_script=(
            '#!/bin/sh\n'
            'case "$1" in\n'
            '  mod) exit 0 ;;\n'
            '  get)\n'
            '    if [ "$2" = "github.com/google/uuid" ]; then exit 0; fi\n'
            '    echo "403 Forbidden" >&2; exit 1 ;;\n'
            '  *) exit 1 ;;\n'
            'esac\n'
        ))
        workspace = self.work / 'ws'
        workspace.mkdir()
        base = {'PATH': os.environ.get('PATH', '/usr/bin:/bin'), 'SANDBOX_TOOLCHAINS_MOUNT': str(toolchains)}

        # Missing GOPROXY rejected
        no_proxy = subprocess.run(['bash', str(ROOT / 'tests/smoke-go-mirror.sh')], cwd=str(workspace),
                                  env=base, capture_output=True, text=True, timeout=30)
        self.assertNotEqual(no_proxy.returncode, 0)
        self.assertIn('GOPROXY', no_proxy.stderr)

        # GOSUMDB=off rejected
        sumdb_off = subprocess.run(
            ['bash', str(ROOT / 'tests/smoke-go-mirror.sh')], cwd=str(workspace),
            env={**base, 'GOPROXY': 'http://127.0.0.1:18081/mirror/go/goproxy/', 'GOSUMDB': 'off'},
            capture_output=True, text=True, timeout=30,
        )
        self.assertNotEqual(sumdb_off.returncode, 0)
        self.assertIn('GOSUMDB', sumdb_off.stderr)

        # Approved succeeds, denied fails -> smoke passes and cleans up
        ok = subprocess.run(
            ['bash', str(ROOT / 'tests/smoke-go-mirror.sh')], cwd=str(workspace),
            env={**base, 'GOPROXY': 'http://127.0.0.1:18081/mirror/go/goproxy/', 'GOSUMDB': 'sum.golang.org'},
            capture_output=True, text=True, timeout=30,
        )
        self.assertEqual(ok.returncode, 0, ok.stderr)
        self.assertIn('Go mirror smoke test passed', ok.stdout)
        self.assertEqual(list(workspace.iterdir()), [])


class ReadmeTests(unittest.TestCase):
    def test_readme_covers_platforms_registration_mirror_and_smoke_tests(self):
        text = (ROOT / 'README.md').read_text(encoding='utf-8')
        for expected in (
            'Linux and WSL2',
            'Windows (Podman Machine)',
            'macOS (Apple Silicon Podman Machine)',
            'recipes/go.x86_64.json',
            'recipes/go.aarch64.json',
            '8d18482ddade3123e2288535ea760ac7027541b54b3e655802327607306f5da9',
            'aarch64',
            './build.sh',
            '.\\build.ps1',
            '--module-prefix',
            '-ModulePrefix',
            '--probe-path',
            '--container-toolchain add',
            '--container-toolchain list',
            '--container-toolchain verify go',
            '--container-toolchain remove go',
            '--container-mirror add',
            '--container-mirror verify go',
            'GOTMPDIR',
            'sandbox-ref-38',
            'tests/smoke-go.sh',
            'tests/smoke-go-mirror.sh',
            'tests\\build_ps1_tests.ps1',
        ):
            with self.subTest(expected=expected):
                self.assertIn(expected, text)
        self.assertNotIn('cd ~ &&', text)
        self.assertNotIn('cd "$HOME" &&', text)


if __name__ == '__main__':
    unittest.main()
