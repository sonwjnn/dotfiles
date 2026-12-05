# Dotfiles

Personal configuration files for macOS and Linux.

## Contents

- Shell and Git settings in the repository root
- Desktop, terminal, and application settings in `.config/`
- Shared agent skills in `.agents/skills/`
- Tool-specific settings for Claude, Codex, Orca, and Pi

Symlink the files you need into their expected locations in your home directory. Keep the directory structure intact so shared skill links continue to work.

## Sync changes from home

Keep Git in this checkout, not in your home directory. Requires Python 3.11+ and Git.

```sh
# Read-only: exit 0 = changes, 1 = unchanged, 2 = blocked/error
python3 -B scripts/sync_dotfiles.py --check

# Copy changes for manual review (does not commit)
python3 -B scripts/sync_dotfiles.py --sync

# Fetch/fast-forward master, sync, validate, commit and push origin/master
python3 -B scripts/sync_dotfiles.py --publish

# Run isolated tests (including a push to a temporary local bare remote)
python3 -B -m unittest discover -s tests -v
```

Only existing Git-tracked regular files are copied from the matching paths under
home. Missing files (including Linux-only settings), symlinks, file modes and
repo-only README/scripts/tests are preserved. New home files are never added;
add new paths manually after review. Pi's `deviceId` is omitted.

The script stops on a dirty checkout, unfinished Git operation, concurrent sync,
unpublished/diverged commits, invalid JSON/TOML/shell syntax, binary changes,
common credential patterns in added lines, or any failed Git command. Credential
checks are heuristic, not a guarantee: do not store secrets in tracked dotfiles.
It never stashes, force-pushes, rewrites history or auto-resolves conflicts.
A failed push leaves the commit local for manual review/retry. A failed sync can
leave copied files for inspection; it does not discard them automatically.

### Orca bot automation

Bot `culi` checks daily at **09:00 Asia/Ho_Chi_Minh** on this Mac. A local
precheck runs the script with `--check`; no changes means Orca skips the bot run.
On changes, the bot runs the tests and then `--publish`, reporting results in its
Orca chat. Automation ID: `beff90b9-e74e-4d3f-bb0d-9c7873892f6a`.
Its saved prompt is also kept in `scripts/dotfiles-automation-prompt.md`.

```sh
orca automations show beff90b9-e74e-4d3f-bb0d-9c7873892f6a --json
orca automations runs --id beff90b9-e74e-4d3f-bb0d-9c7873892f6a --json
orca automations edit beff90b9-e74e-4d3f-bb0d-9c7873892f6a --disabled --json
```

The automation needs Orca's local scheduler running and authenticated Git push access. A stopped/asleep machine cannot run at the scheduled moment;
Orca's missed-run policy governs catch-up. Precheck errors also skip the run, so
inspect automation history for `skipped_precheck` failures when troubleshooting.
Manual **Run now** bypasses Orca's precheck, but the script's safety checks still
apply. The automation is local Orca state, not a GitHub Actions workflow.
