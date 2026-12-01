# Changelog

## Unreleased

- `--version` prints the semver release (`git-sync X.Y.Z`); commit and date stamping is gone.
- `git-sync update [-y]` installs the latest release, after showing the changelog of every newer release.
- Setup with a release tag as `GIT_SYNC_REF` reports `updated`.
- Releases are cut with `sh release.sh <major|minor|patch>`.
