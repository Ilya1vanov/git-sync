# Changelog

## Unreleased

## v0.3.2 (2026-12-03)
- tests fix;

## v0.3.1 (2026-12-03)

- `git-sync status --all` shows a `Checking hazards: N/M` progress line on stderr while it checks repos, only when stderr is a terminal; it is erased before the report.
- `git-sync status --all -l` prints each repo as soon as its hazard checks and those of the repos before it are done, instead of after all of them.

## v0.3.0 (2026-12-02)

- On Linux, `git-sync start` sets up the agent as a systemd user timer (`git-sync.timer` and `git-sync.service` in `${XDG_CONFIG_HOME:-~/.config}/systemd/user`) running every `sync.period`; `stop` removes it and `status` shows whether it is loaded. Without a systemd user session `start` fails with `systemd user session not available`; git-sync never enables lingering.
- Syncing works when `/bin/sh` is dash: fetch timeouts, interrupts and the terminal-stall check no longer depend on process groups (a fetch is reaped together with its descendants), and status/host file names use `sha1sum` when present, else `shasum -a 1` (same names).

## v0.2.1 (2026-12-02)

- `git-sync status -a` is fast again: it checks repos for hazards in parallel and starts fewer git processes per repo (v0.2.0 took seconds with a few dozen repos).

## v0.2.0 (2026-12-01)

- `git-sync status` reports hazards: conditions found now, without fetching, that would stop a selected branch from being fast-forwarded once upstream moves (`missing`, `no-upstream`, `ahead`, `checked-out`, `dirty`, `in-progress`, `repo:no-branch`). They are computed live and read-only, never stored or notified. `status -a` shows a `hazards:` line per repo and sorts repos with hazards (other than `checked-out` and `ahead`) after blocked, error and missing ones; `status -av` shows their details.
- `git-sync update` shows the release's archive URL instead of a temporary file path while it sets up the new version.
- The agent's stdout/stderr file is now `~/.git-sync/agent.log` instead of `launchd.log`; `start` removes a leftover `launchd.log`.
- Setup prints the completion and "Next:" hints only the first time; updating or re-running the setup line over an existing copy no longer repeats them.
- The offline check reads the kernel routing tables (`/proc/net/route`, `/proc/net/ipv6_route`) on Linux and counts as online on unknown platforms; the macOS check is unchanged. Only an IPv4 default with a zero mask that is up, or an IPv6 default that is not a reject route, counts (split-default VPN routes do not).
- On Linux, `stop` fails with `systemd user session not available` and keeps the units when the user manager is unreachable, instead of deleting them and reporting `Stopped`. Linux needs systemd >= 240 (`StandardOutput=append:`).
- Paths and values containing backslashes print verbatim under dash.
- bash completion of a repo path containing `:` works on bash 4 and later (e.g. Linux, Homebrew bash), which split the word at `:`; only bash 3.2 completed it before.
- Setup's `PATH` hint names the profile your login shell reads: `~/.zprofile` for zsh, `~/.bash_profile` (if it exists) or `~/.profile` otherwise, instead of always `~/.zprofile`.
- Setup (and so `update`) on Linux reloads an active `git-sync.timer` onto the new copy, leaves an inactive one alone, and notes a previous copy that still exists, as on macOS.
- On Linux, job-run notifications go through `notify-send`; a missing `notify-send` or desktop session bus only logs `notification failed`. On other platforms nothing is sent.
- Changing the global `sync.period` while the agent cannot be reloaded (e.g. no systemd user session) saves the value and warns instead of failing.

## v0.1.0 (2026-12-01)

- `--version` prints the semver release (`git-sync X.Y.Z`); commit and date stamping is gone.
- `git-sync update [-y]` updates to the latest release, after showing the changelog of every newer release.
- Setup with a release tag as `GIT_SYNC_REF` reports `updated`.
- Releases are cut with `sh release.sh <major|minor|patch>`.
- Job runs look up the latest release once a day (after the repos are done) and `status` shows `Update available: A.B.C`; `update.check=false` turns the lookup off.
- New `notify.events` value `update` (now in the default, `blocked update`): a job run whose update check finds a newer release notifies once per release.
