---
name: verify-cli
description: Drive the real git-sync and its shell completion inside the test sandbox and report each command with its output.
disable-model-invocation: true
---

# verify-cli

Every drive runs inside the sandbox, so the real `~/.git-sync`, LaunchAgents, notifications and global git config stay untouched. Stub behavior: CLAUDE.md, Tests section.

1. Write one drive script in the scratchpad. Set `ROOT="$(git rev-parse --show-toplevel)"`, source `"$ROOT/tests/helpers.sh"`, call `sandbox` (then `make_repos` for a remote and clones), run the steps, and print each command before its output (`echo "\$ gs status"; gs status`).
2. Run it once with `sh <script>`: shell state doesn't persist between tool calls.
3. Done when every user-visible behavior the change touched has been seen in the sandbox and the report shows the commands with their output.

Flows, one line each:

- help: `gs help`, `gs help sync`, `gs sync --help`.
- install/uninstall and status: `gs install "$WORK"`, `gs uninstall "$WORK"`, `gs status "$WORK"` (the cwd is not a repo).
- single-repo sync: `push_commit main`, then `gs sync "$WORK"` (works without `gs install`: prints a not-in-sync-list hint, and status stays "not installed"; `gs install "$WORK"` first to track it).
- offline skip: `touch "$STUB_DIR/offline"` (the `route` stub), then sync.
- start/stop: `gs start`, `gs stop`; read `$STUB_DIR/launchctl.calls`, the `$STUB_DIR/loaded` file and the plist under `$GIT_SYNC_AGENTS_DIR`.
- job notifications: `gs sync --all --job`; read `$STUB_DIR/notify.calls` (it exists only once a notification fired, so cause one, e.g. a blocker).
- completion: `bash_complete git-sync sta`, `zsh_complete git-sync sta` (command name first, last word is the one completed), `hints_in bash` and `hints_in bash config`, also `hints_in zsh ...` (words after the command, none lists the commands; zsh prints a harmless compinit notice on stderr), real Tab presses with `tab_complete bash|zsh 'git-sync inst'` (needs `expect`; if missing, say so).
