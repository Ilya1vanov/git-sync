---
name: verify-cli
description: Drive the real git-sync and its shell completion inside the test sandbox and report each command with its output.
disable-model-invocation: true
---

# verify-cli

Every drive runs inside the sandbox, so the real `~/.git-sync`, LaunchAgents, notifications and global git config stay untouched. Stub behavior: CLAUDE.md, Tests section.

1. List the user-visible behaviors the change touched (`git diff main...HEAD`, its spec or ticket): commands, flags, output lines, completion replies.
2. Write one drive script in the scratchpad that covers the list:

   ```sh
   ROOT="$(git rev-parse --show-toplevel)"
   . "$ROOT/tests/helpers.sh"
   sandbox; make_repos            # $WORK clone, pusher clone, bare remote
   run() { echo "\$ $*"; "$@"; echo "[exit $?]"; }
   run gs install "$WORK"
   ```

3. Run it with `sh <script>` from the repo root (`ROOT` comes from the cwd), in one call: shell state doesn't persist between tool calls.
4. Done when every behavior on the list shows in the output. Report each one with its commands and output.

## Flows

- help: `gs help`, `gs help <cmd>`, `gs <cmd> --help`.
- install/uninstall and status: `gs install "$WORK"`, `gs uninstall "$WORK"`, `gs status "$WORK"` (the cwd is the sandbox, not a repo).
- single-repo sync: `gs install "$WORK"`, `push_commit main`, `gs sync "$WORK"`; `$WORK` has `main` checked out, so it moves only after `gs config --global sync.ffCheckedOut true` (`config` outside a repo needs `--global`).
- offline skip: `touch "$STUB_DIR/offline"` (the `route` stub), then sync.
- start/stop: `gs start`, `gs stop`; read `$STUB_DIR/launchctl.calls`, the `$STUB_DIR/loaded` file and the plist under `$GIT_SYNC_AGENTS_DIR`.
- job notifications: `gs notifications enable`, `gs config --global notify.events finished` (or cause a new blocker under the default `blocked`), `gs sync --all --job`, read `$STUB_DIR/notify.calls` (created by the first notification).
- completion:
  - `bash_complete git-sync sta`, `zsh_complete git-sync sta`: command name first, the last word is completed; `zsh_complete` prints every candidate unfiltered (zsh filters at the prompt), so check prefix filtering with `tab_complete zsh`.
  - `hints_in bash config`, `hints_in zsh config`: words after the command, none for the command list; zsh prints a compinit notice on stderr.
  - real Tab presses: `tab_complete bash 'git-sync inst'` (or `zsh`); needs `expect`, report it missing.
