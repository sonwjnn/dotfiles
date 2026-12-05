import importlib.util
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / 'scripts' / 'sync_dotfiles.py'
spec = importlib.util.spec_from_file_location('sync_dotfiles', SCRIPT)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class SyncTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        root = Path(self.tmp.name)
        self.repo, self.home, self.remote = root / 'repo', root / 'home', root / 'remote.git'
        self.repo.mkdir()
        self.home.mkdir()
        self.env = {**os.environ, 'GIT_AUTHOR_NAME': 'Test', 'GIT_AUTHOR_EMAIL': 'test@example.invalid',
                    'GIT_COMMITTER_NAME': 'Test', 'GIT_COMMITTER_EMAIL': 'test@example.invalid',
                    'GIT_CONFIG_GLOBAL': os.devnull, 'GIT_CONFIG_NOSYSTEM': '1'}
        self.run_git('init', '-b', 'master')
        self.write(self.repo, '.config/app.conf', 'original\n')
        self.write(self.home, '.config/app.conf', 'original\n')
        self.write(self.repo, 'README.md', 'repo only\n')
        self.run_git('add', '.')
        self.run_git('commit', '-m', 'initial')
        subprocess.run(['git', 'init', '--bare', str(self.remote)], env=self.env, capture_output=True, check=True)
        self.run_git('remote', 'add', 'origin', str(self.remote))
        self.run_git('push', '-u', 'origin', 'master')

    def run_git(self, *args):
        return subprocess.run(['git', '-C', str(self.repo), *args], env=self.env,
                              capture_output=True, check=True).stdout.decode().strip()

    def write(self, root, name, data):
        p = root / name
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(data)
        return p

    def run_script(self, mode):
        return subprocess.run(['python3', '-B', str(SCRIPT), mode, '--repo', str(self.repo),
                               '--home', str(self.home)], env=self.env, capture_output=True, text=True)

    def test_unchanged_skips_and_missing_files_are_preserved(self):
        (self.home / '.config/app.conf').unlink()
        self.assertEqual(self.run_script('--check').returncode, 1)
        self.assertEqual(self.run_script('--sync').returncode, 0)
        self.assertEqual(self.run_git('status', '--porcelain'), '')
        self.assertTrue((self.repo / 'README.md').exists())

    def test_check_is_read_only_and_sync_ignores_new_files(self):
        self.write(self.home, '.config/app.conf', 'updated\n')
        self.write(self.home, '.config/new.conf', 'never publish\n')
        self.assertEqual(self.run_script('--check').returncode, 0)
        self.assertEqual((self.repo / '.config/app.conf').read_text(), 'original\n')
        self.assertEqual(self.run_script('--sync').returncode, 0)
        self.assertEqual((self.repo / '.config/app.conf').read_text(), 'updated\n')
        self.assertFalse((self.repo / '.config/new.conf').exists())
        self.assertEqual(self.run_git('diff', '--cached'), '')

    def test_dirty_repository_stops_without_overwrite(self):
        self.write(self.repo, '.config/app.conf', 'user edit\n')
        self.write(self.home, '.config/app.conf', 'home edit\n')
        self.assertEqual(self.run_script('--publish').returncode, 2)
        self.assertEqual((self.repo / '.config/app.conf').read_text(), 'user edit\n')

    def test_symlinks_are_never_replaced_or_followed(self):
        (self.home / '.config/app.conf').unlink()
        (self.home / '.config/app.conf').symlink_to('/etc/hosts')
        (self.repo / '.config/shared').symlink_to('app.conf')
        self.run_git('add', '.config/shared')
        self.run_git('commit', '-m', 'link')
        self.write(self.home, '.config/shared', 'not a symlink\n')
        self.assertEqual(self.run_script('--sync').returncode, 0)
        self.assertTrue((self.repo / '.config/shared').is_symlink())
        self.assertEqual(self.run_git('status', '--porcelain'), '')

    def test_pi_device_id_is_not_published(self):
        self.write(self.repo, '.pi/agent/settings.json', '{\n  "theme": "dark"\n}\n')
        self.run_git('add', '.pi/agent/settings.json')
        self.run_git('commit', '-m', 'settings')
        self.write(self.home, '.pi/agent/settings.json', '{\n  "deviceId": "private-machine-id",\n  "theme": "dark"\n}\n')
        self.assertEqual(self.run_script('--check').returncode, 1)
        self.write(self.home, '.pi/agent/settings.json', json.dumps({'deviceId': 'private-machine-id', 'theme': 'light'}))
        self.assertEqual(self.run_script('--sync').returncode, 0)
        data = json.loads((self.repo / '.pi/agent/settings.json').read_text())
        self.assertEqual(data, {'theme': 'light'})

    def test_secret_blocks_all_writes_without_printing_value(self):
        self.write(self.repo, '.config/other.conf', 'old\n')
        self.run_git('add', '.config/other.conf')
        self.run_git('commit', '-m', 'other')
        self.write(self.home, '.config/app.conf', 'updated\n')
        secret = 'synthetic-sensitive-value'
        self.write(self.home, '.config/other.conf', 'api_key = "' + secret + '"\n')
        result = self.run_script('--sync')
        self.assertEqual(result.returncode, 2)
        self.assertNotIn(secret, result.stdout + result.stderr)
        self.assertEqual(self.run_git('status', '--porcelain'), '')

    def test_invalid_json_and_binary_require_review(self):
        for name, old, new in [('settings.json', b'{}', b'{bad'), ('data.bin', b'old', b'\x00new')]:
            with self.subTest(name=name):
                with self.assertRaises((module.SyncError, ValueError)):
                    module.validate(name, old, new)

    def test_publish_pushes_exact_changes_then_is_noop(self):
        self.write(self.home, '.config/app.conf', 'published\n')
        result = self.run_script('--publish')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('Published commit', result.stdout)
        self.assertEqual(self.run_git('rev-parse', 'HEAD'), self.run_git('rev-parse', 'origin/master'))
        self.assertEqual(self.run_git('status', '--porcelain'), '')
        head = self.run_git('rev-parse', 'HEAD')
        self.assertEqual(self.run_script('--publish').returncode, 0)
        self.assertEqual(self.run_git('rev-parse', 'HEAD'), head)

    def test_unpublished_commit_stops(self):
        self.write(self.repo, 'README.md', 'unpublished work\n')
        self.run_git('add', 'README.md')
        self.run_git('commit', '-m', 'local work')
        self.assertEqual(self.run_script('--publish').returncode, 2)
        self.assertNotEqual(self.run_git('rev-parse', 'HEAD'), self.run_git('rev-parse', 'origin/master'))

    def test_publish_fast_forwards_remote_before_sync(self):
        clone = Path(self.tmp.name) / 'other'
        subprocess.run(['git', 'clone', '--branch', 'master', str(self.remote), str(clone)],
                       env=self.env, capture_output=True, check=True)
        self.write(clone, 'README.md', 'remote documentation\n')
        for args in [('add', 'README.md'), ('commit', '-m', 'remote update'), ('push', 'origin', 'master')]:
            subprocess.run(['git', '-C', str(clone), *args], env=self.env, capture_output=True, check=True)
        self.write(self.home, '.config/app.conf', 'after fast-forward\n')
        result = self.run_script('--publish')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.repo / 'README.md').read_text(), 'remote documentation\n')
        self.assertEqual(self.run_git('rev-parse', 'HEAD'), self.run_git('rev-parse', 'origin/master'))

    def test_rejected_push_leaves_commit_for_manual_review(self):
        hook = self.remote / 'hooks/pre-receive'
        hook.write_text('#!/bin/sh\nexit 1\n')
        hook.chmod(0o755)
        old = self.run_git('rev-parse', 'origin/master')
        self.write(self.home, '.config/app.conf', 'cannot push yet\n')
        result = self.run_script('--publish')
        self.assertEqual(result.returncode, 2)
        self.assertNotEqual(self.run_git('rev-parse', 'HEAD'), old)
        self.assertEqual(self.run_git('rev-parse', 'origin/master'), old)
        self.assertEqual(self.run_git('status', '--porcelain'), '')
        self.assertEqual(self.run_script('--publish').returncode, 2)

    def test_lock_blocks_concurrent_runs(self):
        (self.repo / '.git/dotfiles-sync.lock').mkdir()
        self.assertEqual(self.run_script('--check').returncode, 2)


if __name__ == '__main__':
    unittest.main()
