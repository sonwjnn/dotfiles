#!/usr/bin/env python3
"""Sync existing, tracked home files only; never discover or add new dotfiles."""
import argparse
from contextlib import contextmanager
import difflib
import json
import os
from pathlib import Path
import re
import subprocess
import sys


class SyncError(Exception):
    pass


def git(repo, *args):
    result = subprocess.run(
        ['git', '-C', str(repo), *args], stdout=subprocess.PIPE,
        stderr=subprocess.PIPE, check=False,
    )
    if result.returncode:
        # Do not echo remote URLs, credentials or arbitrary command output.
        raise SyncError('Git command failed: ' + ' '.join(args[:2]))
    return result.stdout


@contextmanager
def lock(repo):
    path = Path(os.fsdecode(git(repo, 'rev-parse', '--absolute-git-dir')).strip()) / 'dotfiles-sync.lock'
    try:
        path.mkdir()
    except FileExistsError:
        raise SyncError('Another sync may be running; inspect dotfiles-sync.lock before retrying.')
    try:
        yield
    finally:
        path.rmdir()


def ensure_clean(repo):
    # Untracked files also require human review, rather than silently staging them.
    if git(repo, 'status', '--porcelain', '--untracked-files=normal').strip():
        raise SyncError('Repository is not clean; commit/review existing work manually first.')
    for marker in ['MERGE_HEAD', 'CHERRY_PICK_HEAD', 'REVERT_HEAD', 'rebase-merge', 'rebase-apply']:
        path = Path(os.fsdecode(git(repo, 'rev-parse', '--git-path', marker)).strip())
        if not path.is_absolute():
            path = repo / path
        if path.exists():
            raise SyncError('An unfinished Git operation requires manual review.')


def normalized(name, data):
    if name == '.pi/agent/settings.json':
        settings = json.loads(data)
        settings.pop('deviceId', None)
        # Preserve the original formatting when removing the usual one-line field.
        lines = data.decode('utf-8').splitlines(keepends=True)
        filtered = ''.join(line for line in lines if not line.lstrip().startswith('"deviceId":'))
        try:
            if json.loads(filtered) == settings:
                return filtered.encode('utf-8')
        except ValueError:
            pass
        return (json.dumps(settings, indent=2, ensure_ascii=False) + '\n').encode('utf-8')
    return data


SECRET_PATTERNS = [
    r'-----BEGIN (?:RSA |EC |OPENSSH |DSA )?PRIVATE KEY-----',
    r'\b(?:gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,})',
    r'\bsk-(?:proj-)?[A-Za-z0-9_-]{24,}',
    r'\bAKIA[A-Z0-9]{16}\b',
    r'(?i)(?:api[_-]?key|password|secret|access[_-]?token|authorization)[\"\x27]?\s*[:=]\s*[\"\x27][^\"\x27\r\n]{8,}[\"\x27]',
]


def validate(name, old, new):
    # Binary updates require manual review; do not auto-publish opaque content.
    try:
        before, after = old.decode('utf-8'), new.decode('utf-8')
    except UnicodeError:
        raise SyncError('Binary change requires manual review: ' + name)
    if '\x00' in after:
        raise SyncError('Binary change requires manual review: ' + name)
    additions = '\n'.join(
        line[1:] for line in difflib.unified_diff(before.splitlines(), after.splitlines())
        if line.startswith('+') and not line.startswith('+++')
    )
    if any(re.search(pattern, additions) for pattern in SECRET_PATTERNS):
        raise SyncError('Possible credential in changed file (value hidden): ' + name)
    if name.endswith('.json'):
        json.loads(after)
    if name.endswith('.toml'):
        import tomllib
        tomllib.loads(after)
    if name.endswith('.sh'):
        result = subprocess.run(['bash', '-n'], input=new, capture_output=True)
        if result.returncode:
            raise SyncError('Shell syntax check failed: ' + name)


def plan(repo, home):
    changes = []
    for entry in git(repo, 'ls-files', '--stage', '-z').split(b'\0'):
        if not entry:
            continue
        metadata, raw_name = entry.split(b'\t', 1)
        mode, _, stage = metadata.split()
        if stage != b'0':
            raise SyncError('Unmerged index requires manual review.')
        name = os.fsdecode(raw_name)
        # Repo-only documentation/tooling is never sourced from home.
        if name == 'README.md' or name.startswith(('scripts/', 'tests/')):
            continue
        if mode not in (b'100644', b'100755'):
            continue
        source, target = home / name, repo / name
        if source.is_symlink() or not source.is_file() or target.is_symlink():
            continue
        if not source.resolve().is_relative_to(home) or not target.resolve().is_relative_to(repo):
            raise SyncError('Path escapes allowed root: ' + name)
        old = target.read_bytes()
        new = normalized(name, source.read_bytes())
        if old != new:
            validate(name, old, new)
            changes.append((name, new))
    return changes


def sync(repo, home, mode):
    if Path(os.fsdecode(git(repo, 'rev-parse', '--show-toplevel')).strip()).resolve() != repo:
        raise SyncError('--repo must be the checkout root.')
    with lock(repo):
        ensure_clean(repo)
        if mode == 'publish':
            if git(repo, 'branch', '--show-current').strip() != b'master':
                raise SyncError('Publishing is allowed only from master.')
            git(repo, 'fetch', 'origin')
            ahead, behind = map(int, git(repo, 'rev-list', '--left-right', '--count', 'HEAD...origin/master').split())
            if ahead:
                raise SyncError('Unpublished local commits require manual review (including failed prior pushes).')
            if behind:
                git(repo, 'merge', '--ff-only', 'origin/master')
        changes = plan(repo, home)
        if not changes:
            print('No changes to sync.')
            return 1 if mode == 'check' else 0
        print('Changes: ' + ', '.join(name for name, _ in changes))
        if mode == 'check':
            return 0
        # All files are validated before the first write; preserve repository modes.
        for name, data in changes:
            (repo / name).write_bytes(data)
        git(repo, 'diff', '--check')
        if mode == 'publish':
            git(repo, 'add', '--', *(name for name, _ in changes))
            git(repo, 'commit', '-m', 'chore(dotfiles): sync local configuration changes')
            git(repo, 'push', 'origin', 'HEAD:master')
            print('Published commit ' + git(repo, 'rev-parse', '--short', 'HEAD').decode().strip())
        else:
            print('Synced only; review the diff before committing.')
        return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_mutually_exclusive_group(required=True)
    modes.add_argument('--check', action='store_true', help='Read-only: exit 0 if changed, 1 if unchanged, 2 on error')
    modes.add_argument('--sync', action='store_true', help='Copy validated changes; do not commit')
    modes.add_argument('--publish', action='store_true', help='Fetch, fast-forward, sync, commit and push to origin/master')
    parser.add_argument('--repo', type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument('--home', type=Path, default=Path.home())
    args = parser.parse_args()
    try:
        mode = 'check' if args.check else 'publish' if args.publish else 'sync'
        return sync(args.repo.resolve(), args.home.resolve(), mode)
    except (SyncError, OSError, ValueError) as exc:
        # Parser exceptions can include input snippets; only SyncError messages are safe.
        message = str(exc) if isinstance(exc, SyncError) else type(exc).__name__ + ': validation or filesystem failure'
        print('STOP: ' + message, file=sys.stderr)
        return 2


if __name__ == '__main__':
    sys.exit(main())
