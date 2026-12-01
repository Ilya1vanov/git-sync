# Changelog

## Unreleased

## v0.1.0 (2026-12-01)

- `--version` prints the semver release (`git-sync X.Y.Z`); commit and date stamping is gone.
- `git-sync update [-y]` updates to the latest release, after showing the changelog of every newer release.
- Setup with a release tag as `GIT_SYNC_REF` reports `updated`.
- Releases are cut with `sh release.sh <major|minor|patch>`.
- Job runs look up the latest release once a day (after the repos are done) and `status` shows `Update available: A.B.C`; `update.check=false` turns the lookup off.
- New `notify.events` value `update` (now in the default, `blocked update`): a job run whose update check finds a newer release notifies once per release.
