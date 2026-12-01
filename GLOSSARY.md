# git-sync

Keeps local git clones fresh by fetching and fast-forwarding only when safe; anything needing judgment is left to the user.

## Language

**Run**:
One invocation of `git-sync sync`, covering one repo or every registered repo.

**Sync list**:
The repos a run with `--all` covers. _Install_ is the verb for adding a repo to it.
_Avoid_: register

**Install**:
Adding a repo to the sync list (`git-sync install`).
_Avoid_: install for placing git-sync itself on a machine (that is setup)

**Setup**:
Placing git-sync on a machine, with the one-line installer or `sh install.sh` from a clone.
_Avoid_: install

**Agent**:
The per-user scheduled job that starts job runs: a launchd agent on macOS, a systemd user timer on Linux. Started with `git-sync start`, removed with `git-sync stop`.
_Avoid_: daemon, launchd agent (as the general term)

**Release**:
A `vX.Y.Z` tag on `main`; what users get by default.

**Update**:
Moving git-sync to a newer release, with `git-sync update` or by re-running setup. A loaded agent is reloaded onto the new copy.
_Avoid_: upgrade, channel

**Removal**:
Taking git-sync off a machine.
_Avoid_: uninstall

**Watched root**:
A folder whose depth-1 repos are added to the sync list automatically at each run with `--all`.

**Exclusion**:
A repo under a watched root that the user removed and that git-sync must not add back.

**Pending watch install**:
A repo under a watched root that is not in the sync list and not excluded; the next run with `--all` adds it to the sync list.
_Avoid_: watched repo

**Job run**:
A run started by the agent on its schedule. Only job runs notify.
_Avoid_: scheduled sync, background run

**Manual run**:
A run started by the user from a shell.

**Blocker**:
A condition in a repo that stops git-sync from bringing it up to date and needs the user's judgment.
_Avoid_: error, failure

**Hazard**:
A condition in a repo, found now and without fetching, that would stop git-sync from fast-forwarding a selected branch once upstream moves. Not a run result.
_Avoid_: predicted blocker, warning

**Fetch timeout**:
The longest one fetch from one remote may run before git-sync cuts it off. A cut-off fetch is a blocker for that remote, distinct from a fetch the remote rejected.
_Avoid_: watchdog (the mechanism, not the concept), hang

**Update check**:
The once-a-day lookup of the latest release in job runs.
_Avoid_: channel

**Offline check**:
The test, made before a run touches any repo, of whether the machine has a default network route.
_Avoid_: connectivity probe, reachability check

**Offline skip**:
A run that failed the offline check and synced no repo: every repo and its existing status are left untouched. A watch scan before the check may still install new repos into the sync list.
_Avoid_: skipped run, offline run

**Offline streak**:
The consecutive offline skips since the last run that actually synced.

**Unreachable host**:
A host that failed a connection-class fetch earlier in the same run. Nothing about it is remembered after the run.
_Avoid_: circuit breaker, backoff

**Host skip**:
A remote that was not fetched because its host is unreachable. It is a note on the repo, not a blocker, and is distinct from an offline skip, which covers a whole run.
_Avoid_: circuit breaker, backoff
