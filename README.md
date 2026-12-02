# git-sync

git-sync keeps local clones fresh in the background on macOS and Linux. A
per-user scheduled agent (a launchd agent on macOS, a systemd user timer on
Linux) periodically fetches the remotes of the repos you install and fast-forwards
selected local branches, but only when that is safe. It never merges, rebases,
resets, stashes or commits. Anything that would need judgment is recorded as a
*blocker* and left alone.

It is a single POSIX `sh` file with no dependencies beyond the platform tools
below.

Requirements:

- macOS: git >= 2.31. The rest ships with the system.
- Linux: git >= 2.31, a systemd user session, systemd >= 240 (for `start` and
  `stop`; the agent log uses `StandardOutput=append:`), procps (`ps`),
  coreutils, and optionally `notify-send` for notifications. Setup also needs
  `curl` and `tar`.

Not supported: busybox/Alpine, WSL1, BSDs and other Unixes, and cron-based
scheduling. On these, `start` and `stop` fail with `unsupported OS`.

## Setup

```sh
curl -fsSL https://raw.githubusercontent.com/Ilya1vanov/git-sync/main/install.sh | sh
```

This sets up `git-sync` in `${PREFIX:-$HOME/.local/bin}` and its completion in
`${XDG_DATA_HOME:-$HOME/.local/share}/git-sync`. It needs no `sudo`
(`PREFIX=<dir>` before `sh` picks another directory) and never edits your
shell rc files. If the directory is not on your `PATH`, it prints the line to
add to your login shell's profile (`~/.zprofile` for zsh, `~/.bash_profile` or
`~/.profile` for bash). Then add repos and start the agent:

```sh
cd /path/to/repo
git-sync install       # install the repo (repeat per repo)
git-sync install -r ~/projects   # or: install every repo directly inside a folder
git-sync install -rw ~/projects   # ...and future clones there too (see Watched roots)
git-sync start         # write the agent (launchd agent or systemd user timer) and load it
```

`git-sync start` is idempotent and also reloads the agent. Changing the
global `sync.period` reloads it automatically; if the reload fails, the new
value is still saved and a warning says the agent was not reloaded.

`git-sync --version` prints the release you run, for example `git-sync 0.4.0`.
Every `sync` logs it at INFO when it starts.

## Update

`git-sync update` moves git-sync to the latest release. It lists the release
tags with `git ls-remote` (the same non-interactive, stall-proof git settings
as fetches, bounded by `sync.fetchTimeout`) and picks the highest `vX.Y.Z`:

- Already on it: `git-sync X.Y.Z is up to date.`
- Newer: it prints `git-sync A.B.C is available (you have X.Y.Z).`, the
  changelog entries of every newer release (newest first), and asks
  `Update now? [y/N]`. `-y` / `--yes` skips the question. Without a terminal
  and without `-y` it prints what is available and
  `Run 'git-sync update --yes' to update.`, changes nothing and exits 0.
- Updating replaces the copy that ran (same folder) with that release's
  setup (it prints `Downloading <the release's archive URL>`), and reloads a
  loaded agent onto it.
- Run from a clone (`install.sh` and `git-sync-completion.sh` beside
  `git-sync`, in a git working tree) it refuses: use `git pull` and
  `sh install.sh` there. A failed lookup prints
  `git-sync: could not look up the latest release (<reason>). Nothing was changed.`
  (the reason is, for example, a timeout, a prompt that stopped the lookup, or
  git's error); a failed download prints
  `git-sync: could not download git-sync A.B.C (...). Nothing was changed.`
  Both exit 1.

A branch setup (see below) is moved to the latest release once it is newer.

### Update check

A job run looks up the latest release the same way `update` does, at most once
per 24 h and after its repos are done, so it never delays syncing. It is
skipped on an offline skip and never changes the run's exit code; a failed
lookup is silent (logged only) and retried at the first job run after 24 h.
The result (check time, latest version) is kept in `~/.git-sync/state`.
Manual runs never look up. `git-sync status` shows
`Update available: A.B.C (run 'git-sync update')` from that cached result only
(no network) when it is newer than the running version.

**Privacy:** this is the one network call git-sync makes besides fetching your
remotes: a `git ls-remote --tags` of the git-sync GitHub repository, which
sends nothing about you or your repos. `git-sync config --global update.check
false` stops all automatic lookups; `update` is then the only time git-sync
contacts GitHub on its own.

Re-running the setup line also updates. It prints `git-sync updated <old> → <new>`, or
`git-sync <version> is up to date (reinstalled)` when nothing changed (the
files are still rewritten, which repairs a deleted completion file). A loaded
agent is reloaded onto the new copy; an agent that is not loaded stays off.
If the agent ran a copy at another path (a different `PREFIX`), the installer
says that copy still exists; it does not delete it. A failed download changes
nothing and exits non-zero. `GIT_SYNC_REF=vX.Y.Z` sets up that
release and prints `git-sync updated <old> → <new>` when it is newer than what
was set up before. The completion and `Next:` hints are printed only on a
first setup, not when an existing copy is updated or reinstalled.

To try a branch before it reaches `main`:

```sh
curl -fsSL https://raw.githubusercontent.com/Ilya1vanov/git-sync/main/install.sh | GIT_SYNC_REF=<branch> sh
```

Without a release tag as `GIT_SYNC_REF` (the default `main`, or a branch) the
installer prints `git-sync changed <old> → <new>`, since it cannot tell a newer
commit from an older one; a release tag older than the setup also prints
`changed`.

## Shell completion

Setup copies `git-sync-completion.sh` to
`${XDG_DATA_HOME:-$HOME/.local/share}/git-sync/` and prints one line to add
to your shell's rc file. Enabling it is up to you; rc files are never edited.

```sh
# ~/.bashrc, or ~/.zshrc after compinit
[ -f ~/.local/share/git-sync/git-sync-completion.sh ] && . ~/.local/share/git-sync/git-sync-completion.sh
```

Completes commands, flags, config keys and values, installed repos for
`uninstall` and `sync`, and watched roots for `uninstall -w`, with a short description for each. zsh shows the
descriptions in its menu and a hint for free-form values such as
`sync.period`. bash shows them when you press Tab twice with several
matches. In bash, contexts with no candidates fall back to filename
completion. If bash Tab is bound to `menu-complete`, cycling inserts the
description text into the line; bash 3.2 cannot tell listing from cycling. zsh shows the free-form value hints only when a messages format
is set, e.g. `zstyle ':completion:*:messages' format '%d'` (most zsh
frameworks set one).

## Modes

Set per repo (`git-sync config sync.mode <mode>`) or globally with `--global`.

| Mode | Behavior |
|---|---|
| `maintain-only` | Only housekeeping (see Maintenance). |
| `maintain-and-fetch` | `git fetch --prune` for every remote, then housekeeping. |
| `fast-forward` (default) | Fetch, fast-forward the selected branches, then housekeeping. |

Branches to fast-forward: `sync.branches` if set, else the branch
`origin/HEAD` points to, else the first of `develop main master` that exists
locally. A branch needs an upstream to be updated. A branch that is only
ahead of its upstream (local commits, nothing new upstream) is left alone and
reported as a note (`develop: ahead 1 (not pushed)`). A branch that is both
ahead and behind has diverged and is a blocker, checked out or not. A
checked-out branch that could fast-forward is skipped (reported as a note)
unless `sync.ffCheckedOut` is `true`. Then it is fast-forwarded in place,
provided its worktree is clean and not mid-merge/rebase/etc.; otherwise it is
a blocker.

Caution: with `sync.ffCheckedOut=true` the in-place fast-forward is a real
`git merge --ff-only`, so the repo's `post-merge` hook runs unattended under
the agent (no terminal, the agent's environment).

## Configuration

Resolution order: per-repo value, then global value, then default. Inspect with
`git-sync config` (inside a repo shows the effective config with sources).

| Key | Per-repo | Default | Valid values |
|---|---|---|---|
| `sync.period` | no | `20m` | number with optional `s`/`m`/`h`, at least 60 s |
| `sync.mode` | yes | `fast-forward` | `maintain-only`, `maintain-and-fetch`, `fast-forward` |
| `sync.branches` | yes | unset | space-separated branch names |
| `sync.ffCheckedOut` | yes | `false` | `true`, `false` |
| `sync.fetchTimeout` | yes | `5m` | number with optional `s`/`m`/`h`, 30 s to 1 h; longest one fetch from one remote may run |
| `sync.jobs` | no | `8` | repos synced in parallel by `sync --all`, 1–64 |
| `sync.jitter` | no | `5s` | random 0–N s delay before each repo in `sync --all`, 0–60 |
| `sync.disableOfflineCheck` | no | `false` | `true`, `false` (`true`: never skip a run as offline) |
| `log.maxSize` | no | `3M` | number with optional `K`/`M`/`G`, bytes if no unit |
| `notify.enabled` | no | `false` | `true`, `false` |
| `notify.events` | no | `blocked update` | non-empty subset of `finished blocked update` |
| `update.check` | no | `true` | `true`, `false` (`false`: job runs never look up the latest release) |
| `sync.root` | no | unset | read-only: watched roots (managed by `install -w`/`uninstall -w`) |
| `sync.exclude` | no | unset | read-only: excluded repos (managed by `uninstall`/`install`) |

```sh
git-sync config sync.mode maintain-and-fetch      # this repo only
git-sync config sync.branches "develop main"      # this repo only
git-sync config --global sync.period 1h           # global, reloads agent
git-sync config --unset sync.mode                 # revert to the next level
```

`sync.repo` (the repo list), `sync.root` and `sync.exclude` are managed only
by `install`/`uninstall`; `git-sync config` prints them but refuses to set them.
`install -r <dir>` (`--root`) installs each immediate subdirectory of `<dir>` that is a
git working tree (depth 1, hidden folders skipped); linked worktrees resolve to
their main worktree, so they are counted as already installed. Excluded repos
(see Watched roots) are skipped and counted in the summary
(`1 installed, 0 already installed, 0 failed, 1 excluded`).
Unknown keys are rejected. A value starting with `-` follows `--`
(`config <key> -- <value>`). Values of `sync.period`,
`sync.fetchTimeout`, `sync.jobs`, `sync.jitter` and `log.maxSize` are also
checked when read, as config files can be edited by hand: an invalid one is
ignored with a warning (`ignoring invalid value of <name>: <value>`, also
logged at WARN) and the next level applies.

## Watched roots

```sh
git-sync install -w ~/projects             # watch the folder; its repos come at the next sync --all
git-sync install -rw ~/projects            # install the repos there now, and watch the folder
git-sync uninstall -w ~/projects           # stop watching; installed repos stay
git-sync uninstall -r ~/projects           # uninstall the repos directly inside it
git-sync uninstall -rw ~/projects          # both, without creating exclusions
```

Every `sync --all` run (job or manual) scans each watched root with the same
depth-1 rules as `install -r` and installs any repo not yet in the sync list,
logging `installed <path> (watched root <dir>)` at INFO. A new clone is synced
in the same run that installs it. The scan runs after taking the lock and
before the offline check, so an offline skip still installs new repos and the
next online run syncs them. `sync` and `sync <path>` never scan.

- `install -w <dir>` only watches: it prints `Watching: <dir>` and a hint that
  the repos are installed at the next `git-sync sync --all`.
- Watching a folder with no repos yet is fine. Watching it again with `-r`
  installs any new repos there right away and says it is already watched; the root is not
  added twice. Roots are stored as canonical absolute paths.
- For 24 hours after a watch installs a repo, `status` shows a `new` note on it,
  also when the repo is blocked (`blocked by: ...; note: new`). Repos you
  install yourself are never marked `new`.
- `uninstall <repo>` on a repo that a watched root reaches (directly inside it,
  or through a symlinked folder or a linked worktree inside it) records an
  *exclusion*, so the scan does not add it back, even after you delete and
  re-clone it. `install <repo>` removes the exclusion. An excluded main
  worktree also keeps its linked worktrees under a watched root out.
- `uninstall -w <dir>` keeps the folder's repos installed and removes the
  exclusions directly inside it (`not a watched root: <dir>`, exit 1, if it is
  not watched). `uninstall -r <dir>` uninstalls every listed repo directly
  inside `<dir>` like `uninstall <repo>` (so a still-watched folder excludes
  them), prints a line per repo and a summary, and exits 1 if none is listed;
  `<dir>` may be gone. `uninstall -rw <dir>` unwatches first, so no exclusions
  are created, and finding no repos is not an error.
- A missing or unreadable root is logged as a warning (and printed on stderr in
  manual runs) and does not change the exit code or notifications. A folder
  with a `.git` that is not a usable repository (corrupt, or refused by
  `safe.directory`) is skipped with a warning in the log on every run.
- Repos are never removed from the sync list on their own: a deleted clone
  stays listed as `missing`.

**Trust.** A watched repo is synced with its own local git config:
`core.sshCommand`, credential helpers, and anything else its config reaches.
Watching a folder is consent to that for every repo that later appears in it.
Only watch folders where you clone repos you trust.

## Commands

```
git-sync install [<path>]
git-sync install -r|-w|-rw <dir>
git-sync uninstall [<path>]
git-sync uninstall -r|-w|-rw <dir>
git-sync list [-w]
git-sync status [<path>]
git-sync status --all [--verbose] [--list-order]
git-sync start
git-sync stop
git-sync config [--global] [--unset] [<key> [<value>]]
git-sync sync [<path> | --all]
git-sync notifications [enable|disable]
git-sync update [-y]
git-sync help [<command>]
git-sync --version
```

`git-sync <command> --help` (or `-h`, or `git-sync help <command>`) shows one
command's options. Every option has a short form (`-a`, `-v`, `-l`, `-g`, `-u`), short flags
combine (`status -avl`) and `--` ends option parsing. Usage errors print `git-sync <command>: <problem>` on stderr
and exit 2.

- `git-sync sync` syncs the current repo, `sync <path>` the repo containing
  `<path>`, `sync --all` every listed repo.
  It prints one line per repo and exits 1 if any repo is not `ok`. Manual runs
  never send notifications.
- `sync --all` (and the scheduled job) syncs up to `sync.jobs` repos at once;
  each waits a random 0–`sync.jitter` seconds first to spread network load.
  Lines are printed in finishing order. Syncing a single repo never waits.
- A linked worktree is installed as its main worktree (with a warning).
- Only one sync runs at a time (lock in `~/.git-sync/lock`); a concurrent run
  logs that and exits 0.
- Offline check: after taking the lock and before touching any repo, every run
  checks for an IPv4 or IPv6 default network route, reading only the local
  routing table (no network or DNS calls): on macOS `route -n get -inet default`,
  then `-inet6`; on Linux the kernel tables `/proc/net/route` (IPv4) and
  `/proc/net/ipv6_route` (IPv6), ignoring routes on `lo` (no `ip` needed); on
  any other platform the check counts as online. Without one, the run
  is an offline skip: no repo is fetched or changed, no existing status file is
  rewritten, and `offline, run skipped` is logged at INFO. (A `sync --all`
  watch scan still runs first: it may install new repos and record their
  install time in a new status file.) A job run then exits
  0 and sends no notification (neither `blocked` nor `finished`); a manual run
  prints `offline` and exits 1. Having a default route does not mean the
  remotes are reachable (captive portals, networks without internet), so such
  runs still produce `fetch-failed` blockers. If your remotes are reachable
  without a default route (LAN or file remotes), set
  `sync.disableOfflineCheck=true`: no run makes the check. If the check itself
  fails (macOS `route` missing or exiting non-zero, an unreadable Linux
  routing table), it logs a WARN and the run proceeds as if online.
- Runs that only maintain need no network: when every target repo's effective
  `sync.mode` is `maintain-only`, the offline check is not made and the run
  syncs normally, even offline. A run with any fetching repo, or with a missing
  or invalid repo, still makes the check, and an offline skip covers the whole run.

## Results and blockers

Result per repo: `ok`, `blocked` (at least one blocker), `error`, `missing`
(path no longer exists). Precedence: `missing` > `error` > `blocked` > `ok`.

| Blocker | Meaning |
|---|---|
| `<branch>:dirty` | Checked-out branch's worktree has modified tracked files (`ffCheckedOut=true`). |
| `<branch>:in-progress` | Merge, rebase, cherry-pick, revert or bisect in that worktree (`ffCheckedOut=true`). |
| `<branch>:diverged` | Local branch is both ahead of and behind its upstream, so it cannot fast-forward. (Ahead only is a note, not a blocker.) |
| `<branch>:ff-failed` | Git refused the fast-forward (for example mid-rebase, an untracked file in the way, `index.lock`). |
| `fetch-failed:<remote>` | `git fetch` failed for that remote. Branches tracking it are skipped. On a connection error, later remotes on the same host get a [host skip](#host-skips) note instead. In a manual run from a terminal, a fetch that prompts on the terminal (ssh without `BatchMode`, a credential helper) is stopped within about a second, with the detail `stopped waiting for terminal input`. |
| `fetch-timeout:<remote>` | A fetch from that remote ran longer than `sync.fetchTimeout` and was stopped. Branches tracking it are skipped. |
| `maintenance:failed` | `git maintenance run` failed. |
| `repo:invalid` | The path exists but is not a git repository (result `error`). |

Checked-out branches that could fast-forward with `ffCheckedOut=false`, and
branches that are only ahead of their upstream, and remotes not fetched
because their host is unreachable ([host skips](#host-skips)), are reported as
notes (`main: skipped (checked out)`, `develop: ahead 1 (not pushed)`,
`origin: skipped (host github.com unreachable)`), not blockers. Blockers clear
on their own the next time the condition is gone.

Fetches run non-interactively (`GIT_TERMINAL_PROMPT=0`, ssh `BatchMode=yes`),
so credential prompts fail the fetch instead of hanging. Stalled transfers
also fail instead of hanging: ssh gets `ConnectTimeout=30` and
`ServerAliveInterval=15`/`ServerAliveCountMax=3`, and http fetches abort below
1000 B/s for 60s. A repo's own `core.sshCommand` or a caller-set
`GIT_SSH_COMMAND` is respected (and then these ssh options are not added).

### Hazards

A blocker is something a sync run hit. A *hazard* is a condition `git-sync
status` finds right now, without fetching, that would stop a selected branch
from fast-forwarding once upstream moves. Hazards are worked out live on every
`status` (read-only and offline: no fetch, no lock, no status file written,
`origin/HEAD` untouched), are never stored, never notified and never
deduplicated against the last run's blockers and notes. They are reported only
for listed repos in `fast-forward` mode whose path is a git repo (`pending`
ones too). Branches are selected as in a sync run, except that an unset
`origin/HEAD` is not fetched: `develop main master` is tried right away. So
while `origin/HEAD` is unset, status judges that fallback, and a hazard such as
`repo:no-branch` may disappear after the first sync sets `origin/HEAD`.

`checked-out` and `ahead` are shown everywhere but do not count for the
`status --all` sort: a repo whose only hazards are those sorts with the clean
repos.

| Hazard | Meaning |
|---|---|
| `<branch>:missing` | A selected branch (from `sync.branches`, or the default from `origin/HEAD`) has no local branch. Detail `no local branch`; no other hazard is reported for it. |
| `<branch>:checked-out` | A selected branch is checked out in some worktree while `sync.ffCheckedOut=false`: `checked out in <worktree>`. The branch is skipped on every run. |
| `<branch>:dirty` | Checked out with `sync.ffCheckedOut=true` and modified tracked files in that worktree (untracked files are ignored): `<n> tracked files changed in <worktree>`. |
| `<branch>:in-progress` | Checked out with `sync.ffCheckedOut=true` and that worktree is mid merge/rebase/cherry-pick/revert/bisect (`<marker> in <worktree>`); or, checked out or not, the branch is being rebased/bisected in any worktree (`branch is being rebased/bisected`). For a checked-out branch with `sync.ffCheckedOut=false` only `checked-out` is reported (a branch being rebased/bisected is still reported as `in-progress`). |
| `<branch>:no-upstream` | No upstream configured (`no upstream`), or the configured upstream ref is gone (`upstream <remote>/<branch> gone`). The branch is never updated. |
| `<branch>:ahead` | Local commits not on the upstream, diverged or not (`ahead <n>`). Skipped when there is no upstream. |
| `repo:no-branch` | `fast-forward` mode and no branch can be selected: `no branch selected to fast-forward`. |

### Host skips

When a fetch fails with a connection error, its host is treated as
unreachable for the rest of the run. That remote keeps its
`fetch-failed:<remote>` blocker. Every later remote on the same host, in any
repo of the run, is not fetched: it gets the note
`<remote>: skipped (host <host> unreachable)` and no blocker, so a repo whose
only problem is host skips is `ok`. As with a failed fetch, branches tracking a
skipped remote are not fast-forwarded and its `origin/HEAD` is not auto-set.
Nothing is remembered between runs: the next run tries the host again.

A connection error is git's stderr (C locale) matching one of: could not
resolve host(name), connection refused, connection timed out, operation timed
out, network is unreachable, no route to host, failed to connect. Lines the
server sent (`remote: ...`) are not checked, since that host was reached. Other
failures, such as `Permission denied (publickey)`, and fetch timeouts leave the
host alone.

The host comes from the remote's URL as git expands it (as
`git ls-remote --get-url` shows it), so `url.<base>.insteadOf` rewrites apply.
It is read from `ssh://`, `git://`, `http://` and `https://` URLs and from
scp-style `[user@]host:path`, including IPv6 addresses in brackets (`[::1]`);
scp-style `[host:22]:path` is the same host as `ssh://host:22/path`.
The host is compared lowercased, and the port is part of it only when the URL
states one: `github.com` and `GitHub.com` are one host, `host` and `host:2222`
are two. ssh aliases are not resolved, so each alias is its own host. Local
paths, `file://` URLs, `<transport>::` helper URLs and anything else have no
host: they are never grouped and are fetched as usual.

At the end of the run, each unreachable host with at least one host skip is
reported once: a manual run prints, after the per-repo lines,

```
github.com: unreachable, 1 remote skipped
gitlab.corp: unreachable, 3 remotes skipped
```

the log gets the same text as a WARN line, and a job run's `finished`
notification appends `; <host> unreachable (N skipped)` per host. A host whose
only failure is the one blocker (no skips) is not reported.

## Maintenance

After each sync, in every mode, git-sync runs
`git maintenance run --auto` with the commit-graph, loose-objects,
incremental-repack and pack-refs tasks enabled (gc disabled). Tasks run only
when Git's own thresholds say so. Git's maintenance scheduler
(`git maintenance start/register`) is not used.

## Status and logs

```sh
git-sync status            # the repo containing the current directory: its path,
                           #   then mode, result, last run/success, every blocker
                           #   with its detail, every note, a "watched root:"
                           #   line if it is in the sync list, and the
                           #   hazards (see "Hazards")
git-sync status <path>     # the same for the repo containing <path>
git-sync status --all      # agent state, period, notifications, then per repo:
                           #   <result> <last run, time ago> <path>, plus
                           #   blocker keys (or notes) on a second line, and
                           #   a "hazards: <key>, <key>" line if there are any
                           # (on a terminal, stderr shows "Checking hazards: N/M"
                           #   while the repos are checked; not with -l,
                           #   which streams the repos instead)
git-sync status --all -v   # full per-repo detail: mode, last run/success,
                           #   every blocker with its detail, every note, and
                           #   the hazards with their details
git-sync status --all -l   # keep sync-list order (default: blocked, error,
                           #   missing, then repos with hazards other than
                           #   only checked-out/ahead, then the rest;
                           #   combines with -v; each repo prints as soon as
                           #   its checks and those of the repos before it
                           #   are done)
git-sync list              # one line per repo: path, mode, last result, then
                           #   "Watched roots:" and "Excluded:" sections if any
git-sync list -w           # only the watched roots, one path per line
```

Compact example:

```
blocked  5 minutes ago  ~/projects/api
                        blocked by: develop:dirty, fetch-failed:upstream
missing  2 days ago     ~/projects/old
ok       < 1m ago       ~/projects/app
                        note: origin: skipped (host github.com unreachable)
                        hazards: develop:ahead
ok       5 minutes ago  ~/projects/web
                        note: main: skipped (checked out)
pending  never          ~/projects/new
                        note: new
```

`hazards:` lists the live [hazards](#hazards) of the repo (also `pending`
ones), after the blocker or note line.

`pending` means the repo is listed but has not been synced yet. `new`
marks a repo a watched root installed less than 24 hours ago.

The local report (`status` / `status <path>`) shows one of four states, first
match wins, and always exits 0. The repo path (main worktree, full) comes first.

| State | Meaning | Output after the path |
|---|---|---|
| in the sync list | `pending`, `ok`, `blocked` or `error` | the per-repo detail block |
| excluded | removed from a watched root, or still excluded after the root was removed | `excluded from watched root <root> (run 'git-sync install' to add it back)`; without a watched parent: `excluded (run 'git-sync install' to add it back)` |
| pending watch install | parent directory is a watched root; not listed, not excluded | `watched (<root>), not installed yet: the next 'sync --all' installs it` |
| not installed | none of the above | `not installed (run 'git-sync install')` |

For repos in the sync list, a `hazards:` section follows the notes (and the
`watched root:` line) when there are any, one `<key>: <detail>` per line, before
the warnings below; it is left out for a clean repo. See [Hazards](#hazards).

For the first and third states (in the sync list, pending watch install) the
report ends with warnings when the shown status may be stale: `agent not
loaded` if the agent is not loaded, and `offline: skipped since <first
skip> (last <latest skip>)` during an offline streak (same values as the
`Offline:` line of `status --all`) and `Update available: <version> (run
'git-sync update')` when the cached update check found a newer release. Excluded and not-installed repos show
neither.

Pending watch install is decided by the parent-directory check only, a cheap
approximation of the watch scan. A missing git-sync home reads as `not
installed` and is not created.

During an offline streak (consecutive offline skips), the `status --all` header
shows one more line after `Notifications:`:

```
Offline:       skipped since <first skip> (last <latest skip>)
```

The line disappears after the next completed (not interrupted) run that finds
a default route, or, when no check is made, in which a repo ends `ok` or
`blocked`.

When the cached update check found a release newer than the running version,
`status --all` shows `Update available: A.B.C (run 'git-sync update')` after
the `Notifications:` (and `Offline:`) line, with no network access. It is gone
after updating.

Files under `~/.git-sync` (override with `GIT_SYNC_HOME`). There is no setup
step: the folder is created on first use by a command that writes there
(`install`, `start`, `sync`, or setting a value with `config` or
`notifications`), and each of them sets it to mode 700, tightening an older
install (if that fails, e.g. on a filesystem without Unix permissions, it
warns and carries on). Commands that only read or remove (`list`, `status`,
`config`, `uninstall`, `stop`) never create or tighten it. The config file holds only values you
set; everything else uses the defaults.

| Path | Content |
|---|---|
| `config` | Global config (git-config format) |
| `status/<id>` | Last result per repo (rewritten each run) |
| `state` | Offline streak (`offline.since`, `offline.lastSkip`; git-config format), cleared when a run finds a default route or syncs a repo |
| `git-sync.log`, `git-sync.log.1` | Rotating log; rotates when over `log.maxSize` |
| `agent.log` | Agent stdout/stderr, truncated on each `start` |

The agent is, per platform:

- macOS: the launchd agent `~/Library/LaunchAgents/com.git-sync.agent.plist`.
- Linux: the systemd user timer `git-sync.timer` and its oneshot
  `git-sync.service` in `${XDG_CONFIG_HOME:-~/.config}/systemd/user`. The timer
  fires at `start`, then every `sync.period`; `git-sync status` shows
  `Agent:         not loaded` when it is not active. `start` and `stop` need a
  systemd user session and otherwise fail with `systemd user session not
  available` (`stop` then keeps the units; other commands keep working). git-sync never enables lingering; for runs while you are logged out,
  run `loginctl enable-linger` yourself.

Either way the agent runs this copy of git-sync with `sync --all --job`, with the
`PATH` and `GIT_SYNC_HOME` you had at `start`. Other platforms: `start` and `stop`
fail with `unsupported OS`.

## Notifications

Off by default. Only runs started by the agent notify.

```sh
git-sync notifications enable
git-sync config --global notify.events "blocked finished"
git-sync notifications            # show current state
```

Events: `finished` (counts of ok/blocked/failed), `update` (the daily update
check found a release newer than the running one; sent once per release, as its
own notification `git-sync A.B.C is available. Run 'git-sync update'.`), `blocked` (a repo gained a
blocker it did not have in its previous run). For this, a host skip of
`<remote>` in the previous run counts as `fetch-failed:<remote>`: during an
outage spanning several runs, whichever repo hits the unreachable host first
takes the blocker, and that move alone does not notify again. A run sends at most one
notification, at its end, combining both: e.g. title
`git-sync: 2 repos newly blocked`, message
`api: develop:dirty; web: fetch-failed:origin — 40 repos: 38 ok, 2 blocked, 0 failed`.
With `finished`, each unreachable host that caused [host skips](#host-skips) is
appended to the counts: `40 repos: 38 ok, 2 blocked, 0 failed; github.com unreachable (5 skipped)`.
A legacy `start` in `notify.events` is ignored.

On macOS, delivery uses `osascript`, so notifications appear as coming from
"Script Editor". You may need to allow notifications for Script Editor in System
Settings > Notifications. Delivery from the agent is not guaranteed;
failures are logged and ignored.

On Linux, delivery uses `notify-send` (optional) and needs a desktop session bus.
It is best-effort: without `notify-send` or a session bus, the run only logs
`notification failed` and is otherwise unaffected.

## Removal

```sh
git-sync stop                  # unload the agent, remove its files
rm "${PREFIX:-$HOME/.local/bin}/git-sync"
rm -r "${XDG_DATA_HOME:-$HOME/.local/share}/git-sync"
rm -r ~/.git-sync
```

Optionally run `git-sync uninstall` in each repo first to drop its per-repo
`git-sync.*` settings. Remove the completion line from your rc file if you
added it.

## Development

```sh
git clone https://github.com/Ilya1vanov/git-sync.git
cd git-sync
sh install.sh          # sets up this clone's files, uncommitted changes included
```

`sh install.sh` from a clone sets up the local files instead of downloading
them. `--version` prints the same release from a clone, a dev setup and the
setup line. The setup line always downloads, even when run inside a clone.

## Releases

A release is a `vX.Y.Z` tag on `main`; day-to-day work lands on `develop`. The
maintainer writes the entry under `## Unreleased` in `CHANGELOG.md`, then runs
`sh release.sh <major|minor|patch>` from a clean `develop` in sync with origin.
It runs the tests, dates the changelog entry, bumps the version, commits,
tags, fast-forwards `main` and pushes. It leaves an empty `## Unreleased`
heading above the new `## vX.Y.Z (date)` entry, so the next release refuses
until a new entry is written there. It also refuses if `main` is checked out in
any worktree. `sh release.sh --verify vX.Y.Z` checks an existing tag against
the version and its changelog entry.

## Tests

```sh
sh tests/run.sh                 # all tests
sh tests/run.sh test_name ...   # selected tests
```

Tests run in temporary sandboxes with stubbed `launchctl`, `systemctl`, `route` and notifier, so they
never touch your real `~/.git-sync` or agent files. Completion tests need zsh for the zsh cases and skip them without it.

## Security

See [SECURITY.md](SECURITY.md) for the trust model and how to report a
vulnerability.

## License

[MIT](LICENSE)
