# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

git-sync: a macOS tool that keeps local git clones fresh via a launchd agent. It fetches remotes and fast-forwards selected branches only when safe. It never merges, rebases, resets, stashes or commits; anything needing judgment becomes a *blocker*. User-facing behavior (modes, config keys, blockers, status output) is specified in `README.md` — keep it in sync when behavior changes.

## Commands

```sh
sh tests/run.sh                    # all tests, in parallel (GS_TEST_JOBS=N overrides the job count, default min(CPUs, 8))
sh tests/run.sh test_a test_b      # selected tests (names are test_* functions in tests/run.sh)
GS_TEST_SH=/bin/dash sh tests/run.sh   # same suite with git-sync and install.sh under that shell (finds dash gaps)
sh install.sh                      # dev setup: this clone's git-sync to ${PREFIX:-~/.local/bin}, completion to ${XDG_DATA_HOME:-~/.local/share}/git-sync
./git-sync --version               # "git-sync X.Y.Z": GS_VERSION, the last release
```

`install.sh` has two modes. Dev mode (only when `$0` is a readable `install.sh` with `git-sync` beside it) copies the local files. One-liner mode (anything else, e.g. piped to `sh`) downloads the GitHub archive of `${GIT_SYNC_REF:-main}` (`GIT_SYNC_ARCHIVE_URL` overrides the URL, for tests) into a temp dir; nothing is stamped. Both stage the files beside their targets, read the new and the previous `--version`, then rename into place, print `Set up`/`updated`/`changed`/`up to date`, restart a loaded agent via the new copy's `start` (noting an old copy at the plist's previous path) and print a PATH hint only if the bin dir is missing from `PATH`. The whole script is one `main` function so a truncated download runs nothing.

No build or lint step. Some completion tests need `zsh` and/or `expect` and skip without them.

## Branches and releases

Branch from and land on `develop` (the default branch); `main` moves only by release. `sh release.sh <major|minor|patch>` cuts a release (clean `develop` in sync with origin, non-empty `## Unreleased` in `CHANGELOG.md`, the Check passes); `release.sh` is POSIX `sh` like `git-sync`, tested only against local bare repos. Add a `CHANGELOG.md` line under `## Unreleased` for user-visible changes. `GS_VERSION` in `git-sync` is changed only by `release.sh`. See `docs/agents/git.md` and `docs/adr/`.

## Constraints

- `git-sync` and `install.sh` are POSIX `sh` (`set -u`), with `local` as the only extension. No bashisms. Requires git >= 2.31; macOS tools only (`launchctl`, `osascript`, `shasum`, `route`, `curl`, `sysctl`; `install.sh` also `tar`, `plutil`).
- Words: _setup_/_update_/_removal_ are for git-sync itself; _install_/_uninstall_ only for adding/removing repos (see `GLOSSARY.md`).
- `git-sync-completion.sh` is sourced by both bash (incl. 3.2) and zsh; one shared hint generator (`__git_sync_hints`, prints `word<TAB>description`) feeds shell-specific front ends. Do not define `_git_sync` in bash: it clashes with git's own completion of `git sync`.
- Fetches must stay non-interactive and stall-proof (see `git_env_for`): `GIT_TERMINAL_PROMPT=0`, ssh BatchMode/timeouts, http low-speed limits, while respecting a repo's `core.sshCommand` or the caller's `GIT_SSH_COMMAND`.

## Architecture (single file: `git-sync`)

Sections are marked `# ---- name ----`; commands are `cmd_<name>` functions, dispatched by the `case` at the bottom of the file. There is no `init`: `GS_HOME` is created on demand by `init_home` (`status/` dir, mode 700; a failed `chmod` only warns), called by `install`/`start`/`sync` once their arguments are valid (so `--help` and usage errors create nothing) (not the `__sync-one` workers: the parent already did it) and on the write paths of `config`/`notifications`. Read-only and removing commands treat a missing home as empty and never create it (`log_msg` skips logging without a home). The config file holds only explicitly set values; defaults live solely in `cfg_default`.

- **CLI**: every `cmd_*` starts with `args_expand <cmd> "$@"; eval "set -- $GS_ARGS"`: it splits combined short flags, answers `-h`/`--help` anywhere before `--` with `help_cmd <cmd>` (exit 0), and leaves flags, then `--`, then positionals. Usage errors go only through `usage_die <cmd> <problem>` (two stderr lines, exit 2). Each command's `Usage:` lines in `help_cmd` must appear in the README usage block (tested). `--job` is hidden from help.
- **Config**: three layers, resolved by `cfg_get KEY [REPO]`: per-repo git config (`git-sync.mode|branches|ffCheckedOut`, mapped by `cfg_repo_name`), then global `~/.git-sync/config` (git-config format, read with `git config -f`), then `cfg_default`. Adding a key means updating `cfg_known`, `cfg_default`, `validate_value`, possibly `cfg_repo_name`, the key list in `cmd_config`, the completion file's key/value lists, and the README table. Stored values of keys that reach arithmetic, `sleep` or `xargs` are re-validated on read by `cfg_valid` (invalid: warn, next layer); a new numeric key must be added to its list, since bash (macOS `/bin/sh`) runs `$(...)` inside array subscripts in `$((...))`. `sync.repo` (the repo list), `sync.root` (watched roots) and `sync.exclude` (exclusions) are changed only by `install`/`uninstall` (and `sync.repo` also by `watch_scan`); `config` reads them but refuses to set them. Unknown keys are always a usage error (no `--force`); `config <key> -- <value>` passes a value starting with `-`.
- **Sync pipeline**: `cmd_sync` logs `git-sync <version_string>` at INFO, then takes the lock (`lock_acquire`; a concurrent run exits 0); for `--all` it then runs `watch_scan` (installs new repos under watched roots, records `status.watchInstalled` for the 24h `new` note) and only then reads the repo list. Next it runs the offline check (`has_default_route`, skipped by `sync.disableOfflineCheck` or when no repo fetches per `needs_offline_check`): an offline run syncs nothing and records the streak (`streak_record`) in `~/.git-sync/state`, after aggregation, a run that passed the check or had a repo end ok or blocked clears it (`streak_clear`; interrupted runs never do); the check tries `-inet` then `-inet6` default; macOS `route` exits 0 even without a route, so the route is read from its stdout, and a failing `route` counts as online. It then either runs `sync_one_report` inline (single repo) or, for `--all`, re-execs itself through `xargs -P sync.jobs` as the hidden `__sync-one` command (`cmd___sync_one`: jitter, then sync); xargs runs in the background and the parent `wait`s, so signals are handled at once. INT/TERM go through `on_signal` (deferred by `sig_defer`/`sig_resume` while a background job starts): the parent's `run_interrupted` reaps its fetch and TERMs xargs and the workers (which ignore INT), waits for them (`GS_ABORT_GRACE` + 2s, longer than a worker's own fetch reap), reaps stragglers with their whole descendant tree (`tree_reap`: TERM so git removes its lock files, KILL after `GS_ABORT_GRACE`; a worker in a foreground command defers its trap) and removes leftover `fetch.*` dirs; a worker's `worker_interrupted` stops its jitter sleep and fetch (`fetch_abort`: TERM, then KILL after `GS_ABORT_GRACE`). Each worker appends one `result\tnew-blocker-keys\trepo` line to a shared `run.$$` file in a single write; the parent aggregates those lines for exit code and notifications. `--job` / `GS_JOB=1` marks agent-started runs: they print no per-repo lines and are the only runs that notify.
- **Per repo** (`sync_repo`): `sync_reset` clears the `SYNC_*` globals, then `sync_fetch` → `sync_ff` → `sync_maintenance` per mode. `sync_fetch` runs each remote through `fetch_bounded`: the fetch in its own process group plus a sleeper (own group) that, after `sync.fetchTimeout`, marks the timeout and reaps the group (`group_reap`: TERM, KILL after `GS_FETCH_GRACE`; `wait_gone` counts polls, so a grace is never shorter than stated); a fired timer yields `fetch-timeout:<remote>`, else a failure is `fetch-failed:<remote>`. With a controlling terminal (manual runs) the sleeper instead ticks once a second and checks the group with one `ps`: a stopped member (SIGTTIN/SIGTTOU from a terminal prompt) is reaped at once and yields `fetch-failed:<remote>` `stopped waiting for terminal input`. Problems go through `add_blocker`/`add_note`. `status_write` stores the result in `~/.git-sync/status/<sha1(path) first 16 hex>` (git-config format). The previous run's blocker keys (`prev_blocker_keys`, read before `status_write`; a previous host-skip note for `<remote>` counts as `fetch-failed:<remote>`) feed `new_blocker_keys` for the "newly blocked" notification.
- **Unreachable hosts** (per-run shared state): before each remote's fetch, `sync_fetch` gets its host (`remote_host`: URL via `git ls-remote --get-url`, so `insteadOf` applies; `ssh://`, `git://`, `http(s)://` and scp-style, IPv6 in brackets, scp `[host:port]` unbracketed, lowercased, port only if explicit; local paths, `file://`, `<transport>::` and anything else have no host and are never grouped). If the host's marker dir exists (`host_unreachable`), the remote is not fetched: `host_skip` adds the note `<remote>: skipped (host <H> unreachable)` and appends `<repo>\t<remote>` to the marker's `skips`, and the remote joins `SYNC_FAILED_REMOTES` (no blocker). A `fetch-failed` whose stderr (the fetch runs with `LC_ALL=C`; server `remote:` lines ignored) matches `is_connection_error` creates the marker (`host_mark_unreachable`: atomic `mkdir`, writes `name`; rc 1 if it already existed). Race rule under `sync.jobs` > 1: only the worker whose `mkdir` creates the marker keeps `fetch-failed:<remote>`; a connection-class failure that finds the marker already created becomes a `host_skip` instead (non-connection failures always stay blockers), so there is one blocker per unreachable host. Markers are `~/.git-sync/host.<sha1(host) first 16 hex>/{name,skips}`; the lock-owning run removes them (`host_state_clear`) at run start (leftovers of a killed run), at run end and in `run_interrupted`. Just before the run-end clear, `cmd_sync` reads `host_report` (`<host>\t<skips>` per marker with a non-empty `skips`) and reports each host once: WARN log line, stdout line in manual runs, and `NOTIFY_HOSTS` appended to the `finished` summary by `notify_run_end`.
- **Update** (`cmd_update`, section `# ---- update ----`): `release_lookup <tmp> <limit>` lists `vX.Y.Z` tags with `git ls-remote` through `fetch_bounded` (URL mode), so the lookup is stall-proof and bounded by `sync.fetchTimeout`; it reports the real reason (timeout, `stopped` on a terminal prompt, git's error or exit status) in `REL_ERR`. `releases_newer CUR` is the one semver compare/sort, shared by `cmd_update`, `update_check` and `update_available`; `update_line` is the one `Update available: …` line for `status`. `cmd_update` refuses in a clone (`is_clone`: `install.sh` and `git-sync-completion.sh` beside the script, plus `.git`), prints the changelogs of newer releases, then downloads `install.sh` and the archive of the tag and runs `install.sh` from stdin with `GIT_SYNC_REF=v<latest>` and `GIT_SYNC_ARCHIVE_URL`. INT/TERM go through `update_interrupted` (`fetch_abort`, temp dir removed). Test hooks: `GIT_SYNC_RELEASES_URL` (the repo listed) and `GIT_SYNC_DOWNLOAD_URL` (`/<tag>/<file>` base for `CHANGELOG.md`, `install.sh`, `archive.tar.gz`). **Update check** (`update_check`): runs only in job runs, after `notify_run_end`, at most once per 24h (state keys `update.checkedAt`, `update.latest` in `~/.git-sync/state`); skipped on an offline skip and with `update.check=false`; a failed lookup is only logged and retried after 24h. `update_notify` sends one notification per new version (`update.notified`) when the `update` event is wanted.
- **Hazards**: `status` computes them live and read-only (`hazards_repo`, one `hazard_<kind>` function per kind, selected branches via `ff_branch_list REPO ro`); nothing is stored, locked, fetched or notified. Every git process costs ~7ms just to start, so `status --all` runs `hazards_repo` per repo in parallel (`xargs -P hw.ncpu` re-execing the hidden `__hazards DIR N REPO`, one file per list position in a temp dir), and per-worktree probes batch their `--git-path` lookups into one `rev-parse` (`wt_git_paths`).
- **Agent**: `agent_write_plist` writes `~/Library/LaunchAgents/com.git-sync.agent.plist`, which runs `git-sync sync --all --job` every `sync.period`, with the caller's `PATH` and `GIT_SYNC_HOME` captured at `start` time. Changing `sync.period` reloads the agent if installed.

## Tests (`tests/run.sh`, `tests/helpers.sh`)

Tests run in parallel (`xargs -P`, one `run.sh --one <test>` each), so a test must not rely on machine-wide process state or on tight timeouts: use generous limits (a fast-failing stub under a short `sync.fetchTimeout` flakes under load) and match processes by sandbox path or process group, never by a bare `sleep N`. Each `test_*` function runs in a subshell after `sandbox`, which creates a temp `HOME`, sets `GIT_SYNC_HOME`, `GIT_SYNC_AGENTS_DIR`, `GIT_CONFIG_GLOBAL`, and stubs `launchctl` (`GIT_SYNC_LAUNCHCTL`), the notifier (`GIT_SYNC_NOTIFY_CMD`) and `route` (`GIT_SYNC_ROUTE`; exits 0 like macOS `route`, printing no route iff `$STUB_DIR/offline` exists), and sets `GIT_SYNC_FETCH_TIMEOUT_MIN=1` (lowers the 30s minimum of `sync.fetchTimeout`); stub calls are logged to `$STUB_DIR/*.calls`. Helpers live in `tests/helpers.sh`, which the runner sources and which also works from a fresh `sh` (set `ROOT` to the repo root first, else sourcing fails; then `sandbox`, `make_repos`, `gs ...` drive the real CLI against stubs). They are `make_repos [dir]` (bare `remote.git`, clone `$WORK`, second clone `pusher`), `push_commit <branch>`, `gs` (runs the script and sets `sync.jitter=0` once the config file exists, unless set), `assert_eq`/`assert_contains`/…, `hints_in`/`tab_complete` for completion, `make_src`/`make_archive` (a fresh repo of the distributed files in `$T/src`, and its `git archive` tarball) and `oneliner` (`install.sh` on stdin from that tarball) for the installer. `GS_TEST_SH=<shell>` makes `$GS` a staged copy of `git-sync` whose `#!` line names that shell, and runs `install.sh`/`release.sh` through `$SH` (use `$GS`, `$SH`, `$INSTALL_SH` in tests, never `$ROOT/git-sync` or a bare `sh` for them); with it each test is capped at `GS_TEST_CAP` seconds (default 300, `0` = no cap) so a hang fails instead of blocking. Test code stays portable (no `stat -f`, `plutil`, or `sysctl`-only constructs: use `perms`, `plist_get`/`plist_arg`, `-nt`). New tests are discovered automatically by the `test_*()` name pattern. Use repo paths with spaces/colons where relevant (existing tests do). For runtime checks of the real CLI and completion, run `/verify-cli`.

## Agent skills

### Issue tracker

Issues live in GitHub Issues on Ilya1vanov/git-sync, via the `gh` CLI. See `docs/agents/issue-tracker.md`.

### Triage labels

Default five labels: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: root `GLOSSARY.md` + `docs/adr/`. See `docs/agents/domain.md`.

Glossary and ADR edits are changes too: write them in your worktree under `.claude/worktrees/`, creating one before the first write if the session (e.g. `/grill-with-docs`) started without it.

## Public repo hygiene

This repo is public, and so is everything that leaves the machine: file contents, commit messages, branch names, GitHub issues and comments. Write each of them as if the whole internet reads it.

Keep out of all of them:

- Credentials: passwords, Wi-Fi PSKs, API keys, tokens, private keys.
- Network details of the owner's setup: IP addresses, MAC addresses, hostnames, domain names, SSIDs, router model or settings.
- Personal data: real names, emails, usernames, home paths (`/Users/<name>`), location (coordinates, address, city).
- Device identifiers: serial numbers, PARTUUIDs, machine IDs.

Use placeholders instead (`<name>`, `example.com`, `192.0.2.1`).

In a fresh clone, run `/iivanou-git-standards:setup` before your first commit, or `git config core.hooksPath .githooks` without the plugin. The hook scans staged changes for secrets with gitleaks. It catches key-shaped secrets only; the other categories above, and commit messages, branch names and issues, are up to you.

When the hook blocks a commit, stop and ask the owner. Bypass it (`--no-verify`, `gitleaks:allow`, `.gitleaksignore`) only with the owner's approval.

When you find a leak already committed or pushed, stop and report it to the owner. The owner decides the cleanup; leave history as it is.

<git-standards>
<!-- generated by iivanou-git-standards v0.3.1, do not edit [sum 2648891131] -->
Work only in a worktree, made with Claude's built-in worktree tool and named after the branch (`/` replaced by `-`).
Read docs/agents/git.md before any commit, merge, push or release.
</git-standards>
