# Shared test helpers: sandbox, repo makers, the gs wrapper, assertions and
# completion drivers. Sourced by tests/run.sh; also usable from a fresh sh:
#   ROOT=/path/to/repo; . "$ROOT/tests/helpers.sh"; sandbox; make_repos; gs ...
# The caller must set ROOT (the repo root).
if [ -z "${ROOT:-}" ]; then
  echo "tests/helpers.sh: set ROOT to the repo root before sourcing" >&2
  return 1 2>/dev/null || exit 1
fi
GS="$ROOT/git-sync"
COMP="$ROOT/git-sync-completion.sh"
# GS_TEST_SH=<shell> runs git-sync and the installer under that shell: $GS then is a copy
# in a staging dir ($GS_TEST_STAGE, made once per run) whose #! line names the shell.
# $SH runs the other scripts (install.sh, release.sh); unset it is plain sh as before.
SH=${GS_TEST_SH:-sh}; INSTALL_SH="$ROOT/install.sh"
if [ -n "${GS_TEST_SH:-}" ]; then
  if [ -z "${GS_TEST_STAGE:-}" ]; then
    GS_TEST_STAGE=$(mktemp -d "${TMPDIR:-/tmp}/gs-stage.XXXXXX") || return 1 2>/dev/null || exit 1
    GS_TEST_STAGE=$(cd -P "$GS_TEST_STAGE" && pwd); export GS_TEST_STAGE
    { printf '#!%s\n' "$GS_TEST_SH"; sed 1d "$GS"; } > "$GS_TEST_STAGE/git-sync" &&
      chmod 755 "$GS_TEST_STAGE/git-sync" &&
      cp "$COMP" "$ROOT/install.sh" "$GS_TEST_STAGE/" || return 1 2>/dev/null || exit 1
  fi
  GS="$GS_TEST_STAGE/git-sync"; INSTALL_SH="$GS_TEST_STAGE/install.sh"
fi
fail() { echo "    $*" >&2; return 1; }
assert_eq() { [ "$1" = "$2" ] || fail "expected [$2] got [$1]${3:+ ($3)}"; }
assert_contains() { case "$1" in *"$2"*) ;; *) fail "expected to contain [$2] in: $1";; esac; }
assert_not_contains() { case "$1" in *"$2"*) fail "expected NOT to contain [$2] in: $1";; *) ;; esac; }
assert_file() { [ -f "$1" ] || fail "missing file $1"; }
# perms PATH: the permission string of PATH (rwx------), the same on BSD and GNU.
perms() { ls -ld "$1" | cut -c2-10; }
# iso_ago SECS: local time SECS seconds ago as git-sync stores it (BSD `date -r`, else GNU `date -d @`).
iso_ago() {
  local e=$(( $(date +%s) - $1 ))
  date -r "$e" +%Y-%m-%dT%H:%M:%S%z 2>/dev/null || date -d "@$e" +%Y-%m-%dT%H:%M:%S%z
}
# plist_get FILE KEY: the value after <key>KEY</key> (last dotted component; <true/> reads as true),
# for the agent plist's fixed layout.
plist_get() {
  awk -v k="${2##*.}" '$0 ~ "<key>" k "</key>" {f=1; next} f {if ($0 ~ /<true\/>/) {print "true"; exit} gsub(/<[^>]*>/, ""); gsub(/^ +/, ""); print; exit}' "$1"
}
# plist_arg FILE N: the Nth (from 0) ProgramArguments entry.
plist_arg() {
  awk -v n="$2" '/<key>ProgramArguments<\/key>/ {f=1; next} f && /<\/array>/ {exit} f && /<string>/ {if (i++ == n) {gsub(/<[^>]*>/, ""); gsub(/^ +/, ""); print; exit}}' "$1"
}
assert_no_file() { [ ! -e "$1" ] || fail "unexpected file $1"; }

# Fresh sandbox; called at the start of every test (inside its subshell).
sandbox() {
  T=$(mktemp -d "${TMPDIR:-/tmp}/gs-test.XXXXXX")
  T=$(cd -P "$T" && pwd)
  export HOME="$T/home"; mkdir -p "$HOME"
  export GIT_SYNC_HOME="$HOME/.git-sync"
  export GIT_SYNC_AGENTS_DIR="$HOME/Library/LaunchAgents"
  export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
  git config --global user.name test; git config --global user.email t@t
  git config --global init.defaultBranch main
  git config --global advice.detachedHead false
  # launchctl stub: records calls; `print` succeeds only if $T/loaded exists
  mkdir -p "$T/bin"
  cat > "$T/bin/launchctl" <<'EOF'
#!/bin/sh
echo "$*" >> "$STUB_DIR/launchctl.calls"
case "$1" in
  bootstrap) touch "$STUB_DIR/loaded" ;;
  bootout) [ -e "$STUB_DIR/loaded" ] || exit 3; rm -f "$STUB_DIR/loaded" ;;
  print) [ -e "$STUB_DIR/loaded" ] || exit 113 ;;
esac
exit 0
EOF
  # systemctl stub: records calls; tracks enabled/active like the launchctl stub tracks loaded;
  # `show-environment` fails (no user manager) iff $STUB_DIR/nosystemd exists
  cat > "$T/bin/systemctl" <<'EOF'
#!/bin/sh
echo "$*" >> "$STUB_DIR/systemctl.calls"
[ "$1" = --user ] && shift
cmd=$1
case "$cmd" in
  show-environment) [ -e "$STUB_DIR/nosystemd" ] && exit 1 ;;
  enable) touch "$STUB_DIR/enabled" ;;
  restart) touch "$STUB_DIR/active" ;;
  disable) rm -f "$STUB_DIR/enabled"; case " $* " in *" --now "*) rm -f "$STUB_DIR/active" ;; esac ;;
  is-active) [ -e "$STUB_DIR/active" ] || exit 3 ;;
esac
exit 0
EOF
  cat > "$T/bin/notify" <<'EOF'
#!/bin/sh
printf '%s|%s\n' "$1" "$2" >> "$STUB_DIR/notify.calls"
EOF
  # route stub: records calls; like macOS route, exits 0 either way and prints the
  # route (online) unless $STUB_DIR/offline exists, then only "not in table" on stderr
  cat > "$T/bin/route" <<'EOF'
#!/bin/sh
echo "$*" >> "$STUB_DIR/route.calls"
if [ -e "$STUB_DIR/offline" ]; then
  echo "route: writing to routing socket: not in table" >&2
else
  printf '   route to: default\ndestination: default\n    gateway: 192.0.2.1\n  interface: en0\n'
fi
exit 0
EOF
  chmod +x "$T/bin/launchctl" "$T/bin/systemctl" "$T/bin/notify" "$T/bin/route"
  TO=$(( $$ % 3000 + 100 ))  # a fetch timeout of its own: sleeper told apart by length, see marked
  export STUB_DIR="$T" GIT_SYNC_LAUNCHCTL="$T/bin/launchctl" GIT_SYNC_SYSTEMCTL="$T/bin/systemctl" GIT_SYNC_NOTIFY_CMD="$T/bin/notify"
  export GIT_SYNC_ROUTE="$T/bin/route"
  export GIT_SYNC_OS=Darwin
  # network-free by default: the Update check finds no release (tests of it set their own URL)
  export GIT_SYNC_RELEASES_URL="$T/no-releases.git"
  # lowers the 30s minimum of sync.fetchTimeout so tests can use short timeouts
  export GIT_SYNC_FETCH_TIMEOUT_MIN=1
  cd "$T" || exit 1
}

# Creates $T/remote.git (bare), $T/work (clone under test), $T/pusher (second clone).
# Optional $1 = dir name for the work clone (may contain spaces).
make_repos() {
  local work="${1:-work}"
  git init -q --bare "$T/remote.git"
  git clone -q "$T/remote.git" "$T/pusher" 2>/dev/null
  ( cd "$T/pusher" && git commit -q --allow-empty -m init && git push -q origin main \
    && git checkout -q -b develop && git push -q -u origin develop && git checkout -q main ) || exit 1
  git -C "$T/remote.git" symbolic-ref HEAD refs/heads/main
  git clone -q "$T/remote.git" "$T/$work" || exit 1
  git -C "$T/$work" branch -q --track develop origin/develop
  WORK="$T/$work"
}

# push_commit <branch> [msg]: new commit on remote branch via pusher.
push_commit() {
  ( cd "$T/pusher" && git checkout -q "$1" && git commit -q --allow-empty -m "${2:-c}" && git push -q origin "$1" ) || exit 1
}

# When a command creates the config, sync.jitter is set to 0 (unless that
# command set it) so parallel test runs don't sleep.
gs() {
  local had=0
  [ -f "$GIT_SYNC_HOME/config" ] && had=1
  "$GS" "$@" || return
  if [ "$had" = 0 ] && [ -f "$GIT_SYNC_HOME/config" ] &&
     ! git config -f "$GIT_SYNC_HOME/config" sync.jitter >/dev/null; then
    git config -f "$GIT_SYNC_HOME/config" sync.jitter 0
  fi
}
# make_src: commits git-sync's distributed files into a fresh repo $T/src.
make_src() {
  mkdir -p "$T/src" &&
  cp "$GS" "$COMP" "$INSTALL_SH" "$T/src/" &&
  git -C "$T/src" init -q && git -C "$T/src" add -A && git -C "$T/src" commit -qm src
}
# make_archive: make_src, then $T/archive.tar.gz from git archive, laid out like a GitHub archive (top dir git-sync-main/).
make_archive() {
  make_src && git -C "$T/src" archive --prefix=git-sync-main/ -o "$T/archive.tar.gz" HEAD
}
# oneliner: runs install.sh in one-liner mode ($0 is the shell) from $T/archive.tar.gz
# into "$T/b in" and $T/share.
oneliner() {
  GIT_SYNC_ARCHIVE_URL="file://$T/archive.tar.gz" PREFIX="$T/b in" XDG_DATA_HOME="$T/share" \
    $SH < "$INSTALL_SH"
}
# quiet CMD...: run, discard output, always succeed (for steps whose exit code is not under test).
quiet() { "$@" >/dev/null 2>&1; return 0; }
# hints_in SHELL WORD...: prints __git_sync_hints output for WORDs, run in SHELL (bash|zsh).
hints_in() {
  local sh=$1; shift
  [ "$sh" = zsh ] && sh="zsh -f"
  $sh -c '. "$1" 2>/dev/null; shift; __git_sync_hints "$@"' _ "$COMP" "$@"
}
hints() { hints_in bash "$@"; }
# bash_complete WORD...: runs __git_sync_bash with COMP_WORDS=WORDs (last one is being
# completed); prints COMPREPLY one per line. Prefers /bin/bash (3.2 on macOS).
bash_complete() {
  local b=bash
  [ -x /bin/bash ] && b=/bin/bash
  "$b" --norc --noprofile -c '
    . "$1"; shift
    COMP_WORDS=("$@"); COMP_CWORD=$(($# - 1)); COMPREPLY=()
    __git_sync_bash
    if [ ${#COMPREPLY[@]} -gt 0 ]; then printf "%s\n" "${COMPREPLY[@]}"; fi' _ "$COMP" "$@"
}
# zsh_complete WORD...: runs _git_sync_zsh with words=WORDs (last one is being
# completed) and stubbed _describe/_files/_message that print what they receive.
zsh_complete() {
  zsh -f -c '
    . "$1" 2>/dev/null; shift
    _describe() { local c; for c in "${(@P)4}"; do print -r -- "describe $c"; done; }
    _files() { print -r -- "files $*"; }
    _message() { print -r -- "message $*"; }
    words=("$@"); CURRENT=$#
    _git_sync_zsh' _ "$COMP" "$@"
}
# tab_complete SHELL LINE: types LINE<TAB><Enter> in an interactive SHELL (bash|zsh)
# with the completion loaded and git-sync stubbed to print its args one per line.
# Real readline/zle, so it sees what is actually inserted. Needs expect.
tab_complete() {
  local start init
  case $1 in
    bash) start="/bin/bash --norc --noprofile -i"; init=". '$COMP'" ;;
    zsh) start="zsh -f -i"; init="autoload -Uz compinit; compinit -u -D; . '$COMP'" ;;
  esac
  cat > "$T/tab.exp" <<'EOF'
set timeout 5
log_user 0
lassign $argv start init out line
spawn -noecho {*}$start
send "PS1='P''ROMPT>'\r"
expect "PROMPT>"
send "$init; git-sync() { printf '%s\\n' \"\$@\" > '$out'; }\r"
expect "PROMPT>"
send "$line\t"
sleep 1
send "\r"
expect "PROMPT>"
send "exit\r"
expect eof
EOF
  rm -f "$T/tab.out"
  expect -f "$T/tab.exp" "$start" "$init" "$T/tab.out" "$2" && cat "$T/tab.out"
}
