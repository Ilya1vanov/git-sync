#!/bin/sh
# Test runner for git-sync. Usage: tests/run.sh [test_name ...]
set -u
# The runner's own shell (GS_TEST_RUNNER): bash in POSIX mode where present.
# The interrupt tests send a terminal-like INT to a job started under `set -m`;
# dash gives that job its own group only with a terminal, and then parallel
# tests race for it. git-sync itself still runs under /bin/sh (or GS_TEST_SH).
if [ -z "${GS_TEST_RUNNER:-}" ]; then
  if command -v bash >/dev/null; then GS_TEST_RUNNER="bash --posix"; else GS_TEST_RUNNER=sh; fi
  export GS_TEST_RUNNER
  exec $GS_TEST_RUNNER "$0" "$@"
fi
ROOT=$(cd -P "$(dirname "$0")/.." && pwd)
. "$ROOT/tests/helpers.sh" || exit 1

# --- tests ---
GS_COMMANDS="install uninstall list status start stop config sync notifications update help"
test_help() {
  out=$(gs help) && assert_contains "$out" "Usage: git-sync" && assert_contains "$out" "notifications" &&
  assert_contains "$out" "Run 'git-sync <command> --help' for its options."
}
test_help_top_level_one_line_per_command() {
  out=$(gs help) && assert_eq "$(gs)" "$out" && assert_eq "$(gs -h)" "$out" && assert_eq "$(gs --help)" "$out" &&
  assert_eq "$(printf '%s\n' "$out" | tail -n 1)" "Run 'git-sync <command> --help' for its options." &&
  for c in $GS_COMMANDS; do
    assert_eq "$(printf '%s\n' "$out" | grep -c "^  $c ")" 1 "line for $c" || return 1
  done &&
  assert_not_contains "$out" "__sync-one" && assert_not_contains "$out" "--job"
}
test_help_per_command_same_everywhere() {
  for c in $GS_COMMANDS; do
    a=$(gs "$c" -h 2>"$T/err"); rc=$?
    assert_eq "$rc" 0 "$c -h exit" && assert_eq "$(cat "$T/err")" "" "$c -h stderr" || return 1
    assert_contains "$a" "Usage: git-sync $c" &&
    assert_eq "$(gs "$c" --help)" "$a" "$c --help" &&
    assert_eq "$(gs help "$c")" "$a" "help $c" || return 1
    assert_not_contains "$a" "--job" || return 1
  done
}
test_help_wins_before_double_dash() {
  out=$(gs status --all foo -h) || return 1
  assert_contains "$out" "Usage: git-sync status" &&
  out=$(gs install a b -vx --help) && assert_contains "$out" "Usage: git-sync install" &&
  out=$(gs status -- -h 2>&1); rc=$?
  assert_not_contains "$out" "Usage:" && assert_eq "$rc" 1 &&
  assert_contains "$out" "-h"
}
test_help_unknown_command_is_usage_error() {
  gs help bogus >/dev/null 2>"$T/err"; rc=$?
  assert_eq "$rc" 2 && assert_contains "$(cat "$T/err")" "git-sync: unknown command: bogus" &&
  gs help __sync-one >/dev/null 2>"$T/err"; rc=$?
  assert_eq "$rc" 2 && gs help install status >/dev/null 2>&1; assert_eq $? 2
}
test_start_help_follows_glossary() {
  out=$(gs start --help) && assert_contains "$out" "Load the agent" &&
  assert_not_contains "$out" "Install" && assert_not_contains "$(grep -v 'maintenance start/register' "$ROOT/README.md")" "register"
}
test_help_and_usage_errors_create_no_home() {
  gs install -h >/dev/null && gs start --help >/dev/null && gs sync --help >/dev/null &&
  gs install a b >/dev/null 2>&1; assert_eq $? 2 &&
  gs start x >/dev/null 2>&1; assert_eq $? 2 &&
  gs sync --all x >/dev/null 2>&1; assert_eq $? 2 &&
  assert_no_file "$GIT_SYNC_HOME"
}
test_combined_short_flags() {
  make_repos && gs install "$WORK" >/dev/null &&
  assert_eq "$(gs status -vl --all)" "$(gs status -v -l --all)" &&
  gs status -vx --all >/dev/null 2>"$T/err"; rc=$?
  assert_eq "$rc" 2 && assert_eq "$(cat "$T/err")" "git-sync status: unknown option: -x
Run 'git-sync status --help' for usage."
}
test_status_short_forms() {
  make_repos && gs install "$WORK" >/dev/null &&
  assert_eq "$(gs status -a)" "$(gs status --all)" &&
  assert_eq "$(gs status -av)" "$(gs status --all --verbose)" &&
  assert_eq "$(gs status -avl)" "$(gs status --all --verbose --list-order)" &&
  assert_eq "$(gs status -a -v -l)" "$(gs status --all -v -l)" &&
  gs status -v >/dev/null 2>"$T/err"; rc=$?
  assert_eq "$rc" 2 && assert_eq "$(cat "$T/err")" "git-sync status: --verbose needs --all
Run 'git-sync status --help' for usage." &&
  gs status --verbose "$WORK" >/dev/null 2>&1; assert_eq $? 2
}
test_sync_short_all() {
  make_repos && gs install "$WORK" >/dev/null &&
  gs sync -a >/dev/null 2>&1 && gs sync -a "$WORK" >/dev/null 2>"$T/err"; rc=$?
  assert_eq "$rc" 2 && assert_contains "$(cat "$T/err")" "git-sync sync: " &&
  assert_contains "$(gs status --all)" "$WORK"
}
test_config_short_forms() {
  gs config -g sync.period 1h && assert_eq "$(gs config -g sync.period)" 1h &&
  gs config -gu sync.period && assert_eq "$(gs config -g sync.period)" 20m &&
  gs config --force foo.bar x >/dev/null 2>"$T/err"; rc=$?
  assert_eq "$rc" 2 && assert_eq "$(cat "$T/err")" "git-sync config: unknown option: --force
Run 'git-sync config --help' for usage." &&
  gs config -g foo.bar x >/dev/null 2>"$T/err"; rc=$?
  assert_eq "$rc" 2 && assert_contains "$(cat "$T/err")" "unknown key: foo.bar"
}
test_config_double_dash_value() {
  gs config -g sync.branches -- -x >/dev/null 2>"$T/err"; rc=$?
  assert_eq "$rc" 2 && assert_contains "$(cat "$T/err")" "invalid branch name: -x" &&
  assert_not_contains "$(cat "$T/err")" "unknown option" &&
  assert_not_contains "$(cat "$T/err")" "too many"
}
test_config_invalid_value_usage_format() {
  gs config -g sync.branches -- -x >/dev/null 2>"$T/err"; rc=$?
  assert_eq "$rc" 2 &&
  assert_eq "$(cat "$T/err")" "git-sync config: invalid branch name: -x
Run 'git-sync config --help' for usage."
}
test_hints_command_descriptions_match_help() {
  local c d
  for c in install uninstall list status start stop config sync notifications update help; do
    d=$(gs help | sed -n "s/^  $c  *//p")
    assert_contains "$(hints)" "$(printf '%s\t%s' "$c" "$d")" || return 1
  done
}
test_hints_short_flags_as_long() {
  assert_not_contains "$(hints status -av)" "--all" &&
  assert_not_contains "$(hints status -av)" "--verbose" &&
  assert_contains "$(hints status -av)" "--list-order" &&
  assert_not_contains "$(hints status -al)" "--list-order" &&
  assert_not_contains "$(hints config -g)" "--global" &&
  assert_contains "$(hints config -g)" "--unset" &&
  assert_not_contains "$(hints config -gu)" "--unset" &&
  assert_not_contains "$(hints config)" "--force" &&
  assert_eq "$(hints config -gu | grep -c '^sync.period')" 1
}
test_usage_errors_unified() {
  for c in "install a b" "uninstall a b" "list x" "notifications enable x" "update foo" "start foo" "stop foo" "status a b" "sync a b" "config a b c"; do
    set -- $c
    gs "$@" >/dev/null 2>"$T/err"; rc=$?
    assert_eq "$rc" 2 "$c exit" &&
    assert_eq "$(sed -n 2p "$T/err")" "Run 'git-sync $1 --help' for usage." "$c line 2" &&
    assert_contains "$(sed -n 1p "$T/err")" "git-sync $1: " &&
    assert_eq "$(wc -l <"$T/err" | tr -d ' ')" 2 "$c lines" || return 1
  done
}
test_readme_has_every_synopsis_line() {
  readme=$(cat "$ROOT/README.md")
  for c in $GS_COMMANDS; do
    gs "$c" --help | awk '/^Usage: /{sub(/^Usage: /,"");print;next} /^       /{sub(/^ +/,"");print;next} {exit}' >"$T/syn"
    [ -s "$T/syn" ] || fail "no synopsis for $c" || return 1
    while IFS= read -r line; do
      assert_contains "$readme" "$line" "synopsis of $c" || return 1
    done <"$T/syn"
  done &&
  assert_contains "$readme" "git-sync --version"
}
test_unknown_command_exit2() {
  gs bogus >/dev/null 2>"$T/err"; rc=$?
  assert_eq "$rc" 2 && assert_contains "$(cat "$T/err")" "git-sync: unknown command: bogus"
}
test_install_creates_home_private() {
  make_repos && gs install "$WORK" >/dev/null &&
  assert_eq "$(git config -f "$GIT_SYNC_HOME/config" --get-all sync.repo)" "$WORK" &&
  [ -d "$GIT_SYNC_HOME/status" ] && assert_eq "$(perms "$GIT_SYNC_HOME")" rwx------ &&
  ! git config -f "$GIT_SYNC_HOME/config" sync.period >/dev/null &&
  chmod 755 "$GIT_SYNC_HOME" && gs sync "$WORK" >/dev/null &&
  assert_eq "$(perms "$GIT_SYNC_HOME")" rwx------
}
# A home that cannot be made private (foreign owner, no POSIX modes) is warned
# about, once per run, but does not stop git-sync.
test_home_chmod_failure_warns_once() {
  mkdir -p "$T/failbin" && printf '#!/bin/sh\nexit 1\n' > "$T/failbin/chmod" && chmod +x "$T/failbin/chmod" &&
  make_repos && git clone -q "$T/remote.git" "$T/second" &&
  PATH="$T/failbin:$PATH" gs install "$WORK" >/dev/null 2>"$T/err" &&
  assert_contains "$(cat "$T/err")" "warning: cannot set permissions of $GIT_SYNC_HOME" &&
  PATH="$T/failbin:$PATH" gs install "$T/second" >/dev/null 2>&1 &&
  PATH="$T/failbin:$PATH" gs sync --all >/dev/null 2>"$T/err" &&
  assert_eq "$(grep -c "cannot set permissions" "$T/err")" 1
}
test_start_creates_home_private() {
  gs start >/dev/null && assert_file "$GIT_SYNC_AGENTS_DIR/com.git-sync.agent.plist" &&
  assert_eq "$(perms "$GIT_SYNC_HOME")" rwx------
}
test_sync_creates_home_private() {
  make_repos && gs sync "$WORK" >/dev/null 2>&1 &&
  [ -d "$GIT_SYNC_HOME/status" ] && assert_eq "$(perms "$GIT_SYNC_HOME")" rwx------
}
test_read_commands_on_fresh_home_create_nothing() {
  assert_eq "$(gs list)" "No repos." &&
  assert_contains "$(gs status --all)" "No repos." &&
  assert_eq "$(gs config sync.period)" 20m &&
  assert_contains "$(gs config)" "sync.period = 20m (default)" &&
  assert_contains "$(gs notifications)" "disabled" &&
  assert_no_file "$GIT_SYNC_HOME"
}
test_uninstall_stop_on_fresh_home_create_nothing() {
  make_repos &&
  { gs uninstall "$WORK" >/dev/null 2>&1; [ $? -ne 0 ]; } &&
  quiet gs stop && assert_no_file "$GIT_SYNC_HOME"
}
test_init_is_unknown_command() {
  gs init >/dev/null 2>"$T/err"; rc=$?
  assert_eq "$rc" 2 && assert_contains "$(cat "$T/err")" "unknown command: init" &&
  assert_no_file "$GIT_SYNC_HOME"
}
test_config_set_on_fresh_home() {
  gs config --global --unset sync.period && assert_no_file "$GIT_SYNC_HOME" &&
  gs config --global sync.period 30m && assert_eq "$(gs config sync.period)" 30m &&
  assert_eq "$(perms "$GIT_SYNC_HOME")" rwx------
}
test_notifications_write_failure_is_error() {
  gs config --global sync.period 30m && touch "$GIT_SYNC_HOME/config.lock" &&
  gs notifications enable >"$T/out" 2>"$T/err"; rc=$?
  assert_eq "$rc" 1 && assert_contains "$(cat "$T/err")" "cannot write notify.enabled" &&
  assert_eq "$(cat "$T/out")" ""
}
test_notifications_enable_on_fresh_home() {
  assert_contains "$(gs notifications enable)" "enabled" &&
  assert_eq "$(perms "$GIT_SYNC_HOME")" rwx------
}
test_install_sh_copies() {
  PREFIX="$T/bin2" $SH "$INSTALL_SH" >/dev/null && [ -x "$T/bin2/git-sync" ] &&
  assert_eq "$("$T/bin2/git-sync" --version)" "$(gs --version)" &&
  PREFIX="$T/bin2" $SH "$INSTALL_SH" >/dev/null
}
test_version_is_semver_and_creates_no_home() {
  assert_eq "$(gs --version | sed 's/[0-9][0-9]*/N/g')" "git-sync N.N.N" && assert_no_file "$GIT_SYNC_HOME" &&
  assert_contains "$(gs help)" "--version"
}
test_sync_logs_version() {
  make_repos && gs sync "$WORK" >/dev/null 2>&1 &&
  assert_contains "$(cat "$GIT_SYNC_HOME/git-sync.log")" "INFO $(gs --version)"
}
test_install_sh_dev_version_is_the_same_clean_or_dirty() {
  make_src && v=$(gs --version) &&
  out=$(PREFIX="$T/b in" XDG_DATA_HOME="$T/share" $SH "$T/src/install.sh") &&
  assert_contains "$out" "Set up $v in $T/b in/git-sync" &&
  assert_eq "$("$T/b in/git-sync" --version)" "$v" &&
  echo >> "$T/src/git-sync-completion.sh" &&
  out=$(PREFIX="$T/b in" XDG_DATA_HOME="$T/share" $SH "$T/src/install.sh") &&
  assert_contains "$out" "${v#git-sync } is up to date" &&
  assert_eq "$("$T/b in/git-sync" --version)" "$v"
}
test_install_sh_oneliner_version() {
  make_archive && v=$(gs --version) &&
  out=$(oneliner) && assert_contains "$out" "Set up $v" &&
  assert_eq "$("$T/b in/git-sync" --version)" "$v" &&
  cmp -s "$T/share/git-sync/git-sync-completion.sh" "$COMP"
}
test_install_sh_oneliner_ignores_cwd_clone() {
  make_archive && v=$(gs --version) &&
  printf '#!/bin/sh\necho local copy\n' > "$T/src/git-sync" &&
  out=$(cd "$T/src" && oneliner) &&
  assert_eq "$("$T/b in/git-sync" --version)" "$v" &&
  assert_not_contains "$(cat "$T/b in/git-sync")" "local copy"
}
test_install_sh_rerun_messages() {
  make_archive && a=${v:-$(gs --version)} && a=${a#git-sync } &&
  oneliner >/dev/null && rm "$T/share/git-sync/git-sync-completion.sh" &&
  assert_contains "$(oneliner)" "git-sync $a is up to date (reinstalled)" &&
  assert_file "$T/share/git-sync/git-sync-completion.sh" &&
  sed "s/^GS_VERSION=.*/GS_VERSION='9.9.9'/" "$T/src/git-sync" > "$T/src/g" && mv "$T/src/g" "$T/src/git-sync" &&
  git -C "$T/src" commit -qam next &&
  git -C "$T/src" archive --prefix=git-sync-main/ -o "$T/archive.tar.gz" HEAD &&
  assert_contains "$(oneliner)" "git-sync updated $a → 9.9.9" &&
  git -C "$T/src" archive --prefix=git-sync-old/ -o "$T/archive.tar.gz" HEAD~1 &&
  assert_contains "$(GIT_SYNC_REF=old oneliner)" "git-sync changed 9.9.9 → $a"
}
test_install_sh_path_hint() {
  make_archive &&
  out=$(PATH="/usr/bin:/bin" oneliner) &&
  assert_contains "$out" "$T/b in is not in your PATH" &&
  assert_contains "$out" "  export PATH=\"$T/b in:\$PATH\"" &&
  out=$(PATH="/usr/bin:$T/b in:/bin" oneliner) &&
  assert_not_contains "$out" "PATH"
}
# The hint names the profile the login shell reads (bash on Debian, zsh on macOS).
test_install_sh_path_hint_profile_per_shell() {
  make_archive &&
  assert_contains "$(SHELL=/bin/zsh PATH="/usr/bin:/bin" oneliner)" "Add this line to ~/.zprofile, then open a new login shell:" &&
  assert_contains "$(SHELL=/bin/bash PATH="/usr/bin:/bin" oneliner)" "Add this line to ~/.profile, then open a new login shell:" &&
  : > "$HOME/.bash_profile" &&
  assert_contains "$(SHELL=/usr/bin/bash PATH="/usr/bin:/bin" oneliner)" "Add this line to ~/.bash_profile, then open a new login shell:" &&
  assert_contains "$(SHELL=/usr/bin/fish PATH="/usr/bin:/bin" oneliner)" "Add this line to ~/.profile, then open a new login shell:"
}
test_install_sh_agent_not_loaded_not_started() {
  make_archive && out=$(oneliner) &&
  assert_not_contains "$out" "agent" &&
  assert_not_contains "$(cat "$T/launchctl.calls")" "bootstrap" &&
  assert_no_file "$GIT_SYNC_AGENTS_DIR/com.git-sync.agent.plist"
}
test_install_sh_reloads_loaded_agent() {
  # the macOS path reads the old copy from the plist with plutil
  command -v plutil >/dev/null || { echo "    (skipped: no plutil)" >&2; return 0; }
  make_archive && p="$GIT_SYNC_AGENTS_DIR/com.git-sync.agent.plist" &&
  oneliner >/dev/null && "$T/b in/git-sync" start >/dev/null &&
  out=$(oneliner) &&
  assert_contains "$out" "Reloading the agent onto $T/b in/git-sync" &&
  assert_contains "$out" "Started (every 20m)" && assert_not_contains "$out" "Note:" &&
  assert_eq "$(grep -c '^bootstrap' "$T/launchctl.calls")" 2 &&
  out=$(GIT_SYNC_ARCHIVE_URL="file://$T/archive.tar.gz" PREFIX="$T/new" $SH < "$INSTALL_SH") &&
  assert_eq "$(plist_arg "$p" 0)" "$T/new/git-sync" &&
  assert_contains "$out" "Note: the agent ran $T/b in/git-sync before; that copy still exists." &&
  assert_eq "$(grep -c '^bootstrap' "$T/launchctl.calls")" 3
}
test_install_sh_failed_download_keeps_setup() {
  make_archive && oneliner >/dev/null &&
  cp "$T/b in/git-sync" "$T/before" &&
  GIT_SYNC_ARCHIVE_URL="file://$T/missing.tar.gz" PREFIX="$T/b in" XDG_DATA_HOME="$T/share" \
    $SH < "$INSTALL_SH" >/dev/null 2>"$T/err"; rc=$?
  [ "$rc" -ne 0 ] && assert_contains "$(cat "$T/err")" "download failed" &&
  cmp -s "$T/b in/git-sync" "$T/before" &&
  assert_eq "$(ls "$T/b in")" "git-sync" &&
  assert_eq "$(ls "$T/share/git-sync")" "git-sync-completion.sh"
}

test_config_get_defaults() {
  assert_eq "$(gs config sync.period)" 20m &&
  assert_eq "$(gs config sync.mode)" fast-forward &&
  assert_eq "$(gs config sync.branches)" ""
}
test_config_set_global_and_validate() {
  gs config --global sync.period 30m && assert_eq "$(gs config sync.period)" 30m &&
  { gs config --global sync.period abc 2>"$T/err"; [ $? -ne 0 ]; } &&
  { gs config --global sync.period 30s 2>/dev/null; [ $? -ne 0 ]; } &&
  { gs config --global sync.mode foo 2>/dev/null; [ $? -ne 0 ]; } &&
  { gs config --global log.maxSize 3X 2>/dev/null; [ $? -ne 0 ]; } &&
  { gs config --global notify.events "blocked nope" 2>/dev/null; [ $? -ne 0 ]; } &&
  { gs config --global sync.branches "bad..name" 2>/dev/null; [ $? -ne 0 ]; } &&
  { gs config --global sync.ffCheckedOut yes 2>/dev/null; [ $? -ne 0 ]; } &&
  { gs config --global sync.period "$(printf '20m\nx')" 2>/dev/null; [ $? -ne 0 ]; } &&
  gs config --global notify.events "finished blocked" &&
  gs config --global log.maxSize 512K && gs config --global sync.period 90 &&
  assert_eq "$(gs config sync.period)" 90
}
test_config_fetch_timeout_default_and_valid_values() {
  assert_eq "$(gs config sync.fetchTimeout)" 5m &&
  assert_contains "$(gs config)" "sync.fetchTimeout = 5m (default)" &&
  for v in 30s 5m 1h 90 3600s 60m; do
    gs config --global sync.fetchTimeout "$v" && assert_eq "$(gs config sync.fetchTimeout)" "$v" || return 1
  done
}
test_config_fetch_timeout_rejects_invalid() {
  unset GIT_SYNC_FETCH_TIMEOUT_MIN
  for v in 29s 29 3601 61m 2h abc 0 5x 1.5m ""; do
    { gs config --global sync.fetchTimeout "$v" 2>"$T/err"; [ $? -ne 0 ]; } &&
    assert_contains "$(cat "$T/err")" "sync.fetchTimeout must" || { echo "    accepted [$v]"; return 1; }
  done &&
  assert_contains "$(gs config)" "sync.fetchTimeout = 5m (default)"
}
test_config_fetch_timeout_min_test_hook() {
  gs config --global sync.fetchTimeout 2s && assert_eq "$(gs config sync.fetchTimeout)" 2s &&
  { GIT_SYNC_FETCH_TIMEOUT_MIN=10 gs config --global sync.fetchTimeout 9 2>"$T/err"; [ $? -ne 0 ]; } &&
  GIT_SYNC_FETCH_TIMEOUT_MIN=10 gs config --global sync.fetchTimeout 10 &&
  { gs config --global sync.fetchTimeout 3601 2>/dev/null; [ $? -ne 0 ]; }
}
test_config_fetch_timeout_min_test_hook_ignored_unless_positive_integer() {
  for m in abc 0 -5 1.5 ""; do
    { GIT_SYNC_FETCH_TIMEOUT_MIN=$m gs config --global sync.fetchTimeout 29 2>"$T/err"; [ $? -ne 0 ]; } &&
    assert_eq "$(cat "$T/err")" "git-sync config: sync.fetchTimeout must be from 30s to 3600s
Run 'git-sync config --help' for usage." &&
    GIT_SYNC_FETCH_TIMEOUT_MIN=$m gs config --global sync.fetchTimeout 30 2>"$T/err" &&
    assert_eq "$(cat "$T/err")" "" || { echo "    (hook [$m])"; return 1; }
  done
}
test_config_fetch_timeout_repo_override() {
  make_repos && gs config --global sync.fetchTimeout 2m &&
  cd "$WORK" &&
  assert_contains "$(gs config)" "sync.fetchTimeout = 2m (global)" &&
  gs config sync.fetchTimeout 20m &&
  assert_eq "$(git config git-sync.fetchTimeout)" 20m &&
  assert_eq "$(gs config sync.fetchTimeout)" 20m &&
  assert_contains "$(gs config)" "sync.fetchTimeout = 20m (repo)" &&
  { gs config sync.fetchTimeout 2h 2>/dev/null; [ $? -ne 0 ]; } &&
  assert_eq "$(gs config --global sync.fetchTimeout)" 2m
}
# Hand-edited values are validated on read: an invalid one is skipped with a
# warning (next level applies) and never reaches shell arithmetic, where bash
# would run a $(...) inside an array subscript.
test_config_invalid_stored_value_ignored() {
  local evil
  make_repos && gs install "$WORK" >/dev/null &&
  evil='HOME[$(touch "$STUB_DIR/pwned")]'
  git -C "$WORK" config git-sync.fetchTimeout "${evil}m" &&
  git config -f "$GIT_SYNC_HOME/config" log.maxSize "${evil}M" &&
  git config -f "$GIT_SYNC_HOME/config" sync.period "${evil}m" &&
  git config -f "$GIT_SYNC_HOME/config" sync.jobs "${evil}" &&
  git config -f "$GIT_SYNC_HOME/config" sync.jitter "${evil}" &&
  gs config --global sync.fetchTimeout 2m &&
  gs sync "$WORK" >"$T/out" 2>"$T/err" &&
  gs sync --all >/dev/null 2>>"$T/err" &&
  gs start >/dev/null 2>>"$T/err" &&
  assert_no_file "$STUB_DIR/pwned" &&
  assert_contains "$(cat "$T/out")" "$WORK: ok" &&
  assert_contains "$(cat "$T/err")" "ignoring invalid value of git-sync.fetchTimeout" &&
  assert_contains "$(cat "$T/err")" "ignoring invalid value of log.maxSize" &&
  assert_contains "$(cat "$T/err")" "ignoring invalid value of sync.period" &&
  assert_contains "$(cat "$GIT_SYNC_HOME/git-sync.log")" "ignoring invalid value of sync.jobs" &&
  assert_contains "$(cat "$GIT_SYNC_AGENTS_DIR/com.git-sync.agent.plist")" "<integer>1200</integer>" &&
  assert_eq "$(cd "$WORK" && gs config sync.fetchTimeout 2>/dev/null)" 2m &&
  assert_eq "$(gs config sync.jobs 2>/dev/null)" 8
}
test_config_repo_override_and_unset() {
  make_repos && cd "$WORK" &&
  gs config sync.mode maintain-only &&
  assert_eq "$(git config git-sync.mode)" maintain-only &&
  assert_eq "$(gs config sync.mode)" maintain-only &&
  out=$(gs config) && assert_contains "$out" "sync.mode = maintain-only (repo)" &&
  gs config --unset sync.mode && assert_eq "$(gs config sync.mode)" fast-forward &&
  gs config --unset sync.mode
}
test_config_global_only_key_in_repo_is_usage_error() {
  make_repos && cd "$WORK" &&
  { gs config sync.period 30m 2>"$T/err"; assert_eq $? 2; } &&
  assert_contains "$(cat "$T/err")" "global-only"
}
test_config_outside_repo_without_global() {
  mkdir "$T/plain" && cd "$T/plain" &&
  { gs config sync.mode maintain-only 2>/dev/null; assert_eq $? 2; }
}
test_config_unknown_key() {
  { gs config --global foo.bar 1 2>/dev/null; assert_eq $? 2; } &&
  { gs config --global --force foo.bar 1 2>/dev/null; assert_eq $? 2; } &&
  assert_no_file "$GIT_SYNC_HOME/config"
}
test_config_sync_repo_forbidden() {
  { gs config --global sync.repo /x 2>"$T/err"; assert_eq $? 2; } &&
  assert_contains "$(cat "$T/err")" "install/uninstall"
}
test_config_list_shows_sources() {
  gs config --global sync.period 45m &&
  out=$(gs config) && assert_contains "$out" "sync.period = 45m (global)" &&
  assert_contains "$out" "sync.mode = fast-forward (default)" &&
  assert_not_contains "$out" "sync.repo"
}
test_config_disable_offline_check() {
  make_repos &&
  assert_eq "$(gs config sync.disableOfflineCheck)" false &&
  assert_contains "$(gs config)" "sync.disableOfflineCheck = false (default)" &&
  { gs config --global sync.disableOfflineCheck maybe 2>"$T/err"; [ $? -ne 0 ]; } &&
  assert_contains "$(cat "$T/err")" "sync.disableOfflineCheck must be true or false" &&
  gs config --global sync.disableOfflineCheck true &&
  assert_contains "$(gs config)" "sync.disableOfflineCheck = true (global)" &&
  gs config --global sync.disableOfflineCheck false &&
  assert_eq "$(gs config sync.disableOfflineCheck)" false &&
  { (cd "$WORK" && gs config sync.disableOfflineCheck true 2>"$T/err"); assert_eq $? 2; } &&
  assert_contains "$(cat "$T/err")" "global-only"
}

test_install_current_repo() {
  make_repos && cd "$WORK" &&
  out=$(gs install) && assert_contains "$out" "Installed: $WORK" &&
  assert_eq "$(git config -f "$GIT_SYNC_HOME/config" --get-all sync.repo)" "$WORK"
}
test_install_idempotent() {
  make_repos && gs install "$WORK" >/dev/null &&
  out=$(gs install "$WORK") && assert_contains "$out" "Already installed" &&
  assert_eq "$(git config -f "$GIT_SYNC_HOME/config" --get-all sync.repo | wc -l | tr -d ' ')" 1
}
test_install_subdir_resolves_root() {
  make_repos && mkdir -p "$WORK/a/b" &&
  gs install "$WORK/a/b" >/dev/null &&
  assert_eq "$(git config -f "$GIT_SYNC_HOME/config" --get-all sync.repo)" "$WORK"
}
test_install_linked_worktree_installs_main() {
  make_repos && git -C "$WORK" worktree add -q "$T/wt" -b feature &&
  gs install "$T/wt" >/dev/null 2>"$T/err" &&
  assert_contains "$(cat "$T/err")" "linked worktree; installed main worktree $WORK instead" &&
  assert_eq "$(git config -f "$GIT_SYNC_HOME/config" --get-all sync.repo)" "$WORK" &&
  assert_contains "$(cat "$GIT_SYNC_HOME/git-sync.log")" "is a linked worktree; installed $WORK" &&
  assert_contains "$(cat "$GIT_SYNC_HOME/git-sync.log")" "WARN"
}
test_install_not_a_repo() {
  mkdir "$T/plain" &&
  { gs install "$T/plain" 2>"$T/err"; assert_eq $? 1; } &&
  assert_contains "$(cat "$T/err")" "not a git repository"
}
test_install_sets_origin_head() {
  make_repos && git -C "$WORK" remote set-head origin -d &&
  gs install "$WORK" >/dev/null &&
  assert_eq "$(git -C "$WORK" symbolic-ref --short refs/remotes/origin/HEAD)" origin/main
}
test_install_path_with_spaces() {
  make_repos "my repo" &&
  gs install "$WORK" >/dev/null &&
  out=$(gs list) && assert_contains "$out" "$WORK  fast-forward  never" &&
  gs uninstall "$WORK" >/dev/null && assert_eq "$(gs list)" "No repos."
}
test_uninstall_cleans_up() {
  make_repos && gs install "$WORK" >/dev/null &&
  (cd "$WORK" && gs config sync.mode maintain-only) &&
  sf="$GIT_SYNC_HOME/status/$(printf %s "$WORK" | shasum -a 1 | cut -c1-16)" &&
  : > "$sf" &&
  out=$(gs uninstall "$WORK") && assert_contains "$out" "Uninstalled: $WORK" &&
  ! git -C "$WORK" config git-sync.mode >/dev/null && assert_no_file "$sf" &&
  assert_eq "$(gs list)" "No repos."
}
test_uninstall_not_listed() {
  make_repos &&
  { gs uninstall "$WORK" 2>/dev/null; assert_eq $? 1; }
}
test_uninstall_missing_path() {
  make_repos && gs install "$WORK" >/dev/null && rm -rf "$WORK" &&
  gs uninstall "$WORK" >/dev/null && assert_eq "$(gs list)" "No repos."
}
test_list_formats() {
  assert_eq "$(gs list)" "No repos." &&
  make_repos && gs install "$WORK" >/dev/null &&
  (cd "$WORK" && gs config sync.mode maintain-and-fetch) &&
  assert_eq "$(gs list)" "$WORK  maintain-and-fetch  never" &&
  rm -rf "$WORK" && assert_eq "$(gs list)" "$WORK  fast-forward  missing"
}

sf_of() { echo "$GIT_SYNC_HOME/status/$(printf %s "$1" | shasum -a 1 | cut -c1-16)"; }
sget() { git config -f "$(sf_of "$1")" "status.$2"; }

test_sync_outside_repo_usage() {
  mkdir "$T/p" && cd "$T/p" &&
  { gs sync 2>"$T/err"; assert_eq $? 2; } && assert_contains "$(cat "$T/err")" "--all"
}
test_sync_fetch_updates_remote_refs() {
  make_repos && gs install "$WORK" >/dev/null &&
  (cd "$WORK" && gs config sync.mode maintain-and-fetch) &&
  push_commit main m2 && cd "$WORK" && out=$(gs sync) &&
  assert_eq "$out" "$WORK: ok" &&
  assert_eq "$(git rev-parse origin/main)" "$(git -C "$T/remote.git" rev-parse main)" &&
  assert_eq "$(sget "$WORK" result)" ok && assert_eq "$(sget "$WORK" mode)" maintain-and-fetch &&
  [ -n "$(sget "$WORK" lastRun)" ] && [ -n "$(sget "$WORK" lastSuccess)" ]
}
test_sync_prunes_deleted_remote_branch() {
  make_repos && gs install "$WORK" >/dev/null &&
  (cd "$T/pusher" && git push -q origin main:tmp) && (cd "$WORK" && gs sync >/dev/null) &&
  git -C "$WORK" rev-parse -q --verify origin/tmp >/dev/null &&
  (cd "$T/pusher" && git push -q origin :tmp) && (cd "$WORK" && gs sync >/dev/null) &&
  ! git -C "$WORK" rev-parse -q --verify origin/tmp >/dev/null
}
test_sync_maintain_only_no_fetch() {
  make_repos && gs install "$WORK" >/dev/null &&
  (cd "$WORK" && gs config sync.mode maintain-only) && before=$(git -C "$WORK" rev-parse origin/main) &&
  push_commit main m2 && (cd "$WORK" && gs sync >/dev/null) &&
  assert_eq "$(git -C "$WORK" rev-parse origin/main)" "$before" && assert_eq "$(sget "$WORK" result)" ok
}
test_fetch_dead_remote_isolated() {
  make_repos && gs install "$WORK" >/dev/null &&
  (cd "$WORK" && gs config sync.mode maintain-and-fetch) &&
  git -C "$WORK" remote add dead "$T/nope.git" && push_commit main m2 &&
  { (cd "$WORK" && gs sync >"$T/out"); assert_eq $? 1; } &&
  assert_eq "$(git -C "$WORK" rev-parse origin/main)" "$(git -C "$T/remote.git" rev-parse main)" &&
  assert_eq "$(sget "$WORK" result)" blocked &&
  assert_contains "$(git config -f "$(sf_of "$WORK")" --get-all status.blocker)" "fetch-failed:dead " &&
  assert_contains "$(cat "$T/out")" "$WORK: blocked (fetch-failed:dead)"
}
test_sync_all_and_missing() {
  make_repos && gs install "$WORK" >/dev/null &&
  git clone -q "$T/remote.git" "$T/other" && gs install "$T/other" >/dev/null && rm -rf "$T/other" &&
  { gs sync --all >"$T/out" 2>&1; assert_eq $? 1; } &&
  assert_contains "$(cat "$T/out")" "$WORK: ok" && assert_contains "$(cat "$T/out")" "$T/other: missing" &&
  assert_eq "$(sget "$T/other" result)" missing && assert_contains "$(cat "$GIT_SYNC_HOME/git-sync.log")" "WARN"
}
test_sync_all_no_repos() {
  { gs sync --all >"$T/out" 2>&1; assert_eq $? 0; } &&
  { gs sync --all --job >>"$T/out" 2>&1; assert_eq $? 0; } &&
  assert_eq "$(cat "$T/out")" "" &&
  assert_eq "$(grep -c "run end: 0 ok, 0 blocked, 0 failed" "$GIT_SYNC_HOME/git-sync.log")" 2
}
test_sync_all_no_repos_starts_no_worker() {
  # A GNU-like xargs runs the command once, without arguments, on empty input.
  real_xargs=$(command -v xargs) && mkdir "$T/gnubin" && cat > "$T/gnubin/xargs" <<EOF &&
#!/bin/sh
buf=\$(mktemp) || exit 1
cat > "\$buf"
if [ -s "\$buf" ]; then exec '$real_xargs' "\$@" < "\$buf"; fi
rm -f "\$buf"
while [ \$# -gt 0 ]; do
  case \$1 in -0) shift ;; -n|-P) shift 2 ;; *) break ;; esac
done
exec "\$@"
EOF
  chmod +x "$T/gnubin/xargs" || return 1
  out=$(PATH="$T/gnubin:$PATH" "$GS" sync --all --job 2>&1); rc=$?
  assert_eq $rc 0 && assert_eq "$out" "" &&
  assert_not_contains "$(cat "$GIT_SYNC_HOME/agent.log" 2>/dev/null)" "parameter not set"
}
test_sync_invalid_repo() {
  make_repos && gs install "$WORK" >/dev/null && rm -rf "$WORK/.git" &&
  { gs sync --all >/dev/null 2>&1; assert_eq $? 1; } &&
  assert_eq "$(sget "$WORK" result)" error &&
  assert_contains "$(git config -f "$(sf_of "$WORK")" --get-all status.blocker)" "repo:invalid"
}
test_sync_unlisted_repo_no_status() {
  make_repos && cd "$WORK" &&
  gs sync >/dev/null 2>"$T/err" && assert_contains "$(cat "$T/err")" "git-sync install" &&
  assert_no_file "$(sf_of "$WORK")"
}
test_status_file_rewritten_not_grown() {
  make_repos && gs install "$WORK" >/dev/null &&
  git -C "$WORK" remote add dead "$T/nope.git" &&
  quiet "$GS" sync --all && quiet "$GS" sync --all && quiet "$GS" sync --all &&
  assert_eq "$(git config -f "$(sf_of "$WORK")" --get-all status.blocker | wc -l | tr -d ' ')" 1 &&
  ! ls -a "$GIT_SYNC_HOME/status" | grep -q tmp
}
test_last_success_carried_over() {
  make_repos && gs install "$WORK" >/dev/null &&
  (cd "$WORK" && gs sync >/dev/null) && ok_at=$(sget "$WORK" lastSuccess) && [ -n "$ok_at" ] &&
  sleep 1 && git -C "$WORK" remote add dead "$T/nope.git" && (cd "$WORK" && gs sync >/dev/null);
  assert_eq "$(sget "$WORK" result)" blocked && assert_eq "$(sget "$WORK" lastSuccess)" "$ok_at"
}
test_lock_held_skips() {
  make_repos && gs install "$WORK" >/dev/null || return 1
  printf '#!/bin/sh\nsleep 30\n' > "$T/bin/git-sync-holder" && chmod +x "$T/bin/git-sync-holder" || return 1
  "$T/bin/git-sync-holder" & pid=$! ; mkdir "$GIT_SYNC_HOME/lock" && echo $pid > "$GIT_SYNC_HOME/lock/pid" &&
  out=$(gs sync --all) ; rc=$? ; kill $pid ; wait $pid 2>/dev/null ;
  assert_eq $rc 0 && assert_contains "$out" "another run in progress" && assert_no_file "$(sf_of "$WORK")"
}
test_offline_check_online_syncs() {
  make_repos && gs install "$WORK" >/dev/null && push_commit develop &&
  gs sync --all >/dev/null && assert_eq "$(cat "$T/route.calls")" "-n get -inet default" &&
  assert_eq "$(git -C "$WORK" rev-parse origin/develop)" "$(git -C "$T/remote.git" rev-parse develop)" &&
  assert_eq "$(sget "$WORK" result)" ok
}
test_offline_job_run_skipped() {
  gs notifications enable >/dev/null && gs config --global notify.events "blocked finished" &&
  make_repos && gs install "$WORK" >/dev/null && quiet "$GS" sync --all && rm -f "$T/notify.calls" &&
  cp "$(sf_of "$WORK")" "$T/status.before" && before=$(git -C "$WORK" rev-parse origin/develop) &&
  git -C "$WORK" remote add dead "$T/nope.git" && push_commit develop && touch "$T/offline" || return 1
  out=$(gs sync --all --job 2>&1); rc=$?
  assert_eq $rc 0 && assert_eq "$out" "" &&
  cmp -s "$(sf_of "$WORK")" "$T/status.before" &&
  assert_eq "$(git -C "$WORK" rev-parse origin/develop)" "$before" &&
  assert_eq "$(ncalls)" "" &&
  assert_contains "$(cat "$GIT_SYNC_HOME/git-sync.log")" "INFO offline, run skipped"
}
test_offline_manual_runs_skipped() {
  make_repos && gs install "$WORK" >/dev/null && touch "$T/offline" &&
  git clone -q "$T/remote.git" "$T/un listed" || return 1
  out=$(gs sync --all 2>&1); rc=$?
  assert_eq $rc 1 && assert_eq "$out" offline || return 1
  out=$(cd "$T" && gs sync "$WORK" 2>&1); rc=$?
  assert_eq $rc 1 && assert_eq "$out" offline || return 1
  out=$(cd "$WORK" && gs sync 2>&1); rc=$?
  assert_eq $rc 1 && assert_eq "$out" offline || return 1
  out=$(cd "$T/un listed" && gs sync 2>&1); rc=$?
  assert_eq $rc 1 && assert_eq "$out" offline &&
  assert_no_file "$(sf_of "$WORK")" && assert_no_file "$(sf_of "$T/un listed")" &&
  assert_eq "$(grep -c 'INFO offline, run skipped' "$GIT_SYNC_HOME/git-sync.log")" 4
}
streak_get() { git config -f "$GIT_SYNC_HOME/state" "offline.$1"; }
test_offline_streak_written_and_updated() {
  make_repos && gs install "$WORK" >/dev/null && touch "$T/offline" || return 1
  quiet "$GS" sync --all --job
  since=$(streak_get since) && last=$(streak_get lastSkip) &&
  case $since in 20*T*) ;; *) echo "bad since: $since"; return 1 ;; esac &&
  assert_eq "$last" "$since" && assert_no_file "$(sf_of "$WORK")" || return 1
  sleep 1 && quiet "$GS" sync --all
  assert_eq "$(streak_get since)" "$since" &&
  case $(streak_get lastSkip) in "$since"|'') echo "lastSkip not updated"; return 1 ;; esac
}
test_offline_zero_repos_keeps_streak() {
  touch "$T/offline" && mkdir -p "$GIT_SYNC_HOME" &&
  git config -f "$GIT_SYNC_HOME/state" offline.since 2000-01-01T00:00:00+0000 &&
  git config -f "$GIT_SYNC_HOME/state" offline.lastSkip 2000-01-02T00:00:00+0000 || return 1
  quiet "$GS" sync --all --job
  assert_eq "$(streak_get since)" 2000-01-01T00:00:00+0000 &&
  assert_eq "$(streak_get lastSkip)" 2000-01-02T00:00:00+0000
}
test_offline_streak_status_and_cleared() {
  make_repos && gs install "$WORK" >/dev/null || return 1
  assert_not_contains "$(gs status --all)" "Offline:" || return 1
  git config -f "$GIT_SYNC_HOME/state" offline.since 2000-01-01T00:00:00+0000 &&
  git config -f "$GIT_SYNC_HOME/state" offline.lastSkip 2000-01-02T00:00:00+0000 || return 1
  out=$(gs status --all)
  assert_eq "$(printf '%s\n' "$out" | sed -n 4p)" \
    "Offline:       skipped since 2000-01-01T00:00:00+0000 (last 2000-01-02T00:00:00+0000)" || return 1
  gs sync --all >/dev/null
  assert_eq "$(streak_get since)$(streak_get lastSkip)" "" && assert_eq "$(sget "$WORK" result)" ok &&
  assert_not_contains "$(gs status --all)" "Offline:"
}
test_offline_lock_held_reports_in_progress() {
  make_repos && gs install "$WORK" >/dev/null && touch "$T/offline" || return 1
  printf '#!/bin/sh\nsleep 30\n' > "$T/bin/git-sync-holder" && chmod +x "$T/bin/git-sync-holder" || return 1
  "$T/bin/git-sync-holder" & pid=$! ; mkdir "$GIT_SYNC_HOME/lock" && echo $pid > "$GIT_SYNC_HOME/lock/pid" &&
  git config -f "$GIT_SYNC_HOME/state" offline.since 2000-01-01T00:00:00+0000 &&
  cp "$GIT_SYNC_HOME/state" "$T/state.before" &&
  out=$(gs sync --all) ; rc=$? ; kill $pid ; wait $pid 2>/dev/null ;
  assert_eq $rc 0 && assert_eq "$out" "another run in progress" && assert_no_file "$T/route.calls" &&
  cmp -s "$GIT_SYNC_HOME/state" "$T/state.before"
}
# Linux offline check: fake /proc/net tables in $T/proc.
linux_net() { # linux_net ROUTE_BODY [IPV6_BODY]
  mkdir -p "$T/proc" || return 1
  { printf 'Iface\tDestination\tGateway\tFlags\tRefCnt\tUse\tMetric\tMask\tMTU\tWindow\tIRTT\n'; printf "$1"; } > "$T/proc/route" &&
  printf "${2-}" > "$T/proc/ipv6_route" &&
  export GIT_SYNC_OS=Linux GIT_SYNC_PROC_NET="$T/proc"
}
LX_V4DEF='eth0\t00000000\t0102A8C0\t0003\t0\t0\t100\t00000000\t0\t0\t0\n'
LX_V4LOCAL='eth0\t0002A8C0\t00000000\t0001\t0\t0\t100\t00FFFFFF\t0\t0\t0\n'
LX_V6DEF='00000000000000000000000000000000 00 00000000000000000000000000000000 00 fe800000000000000000000000000001 00000064 00000001 00000000 00000003 eth0\n'
LX_V6LO='00000000000000000000000000000001 80 00000000000000000000000000000000 00 00000000000000000000000000000000 00000000 00000001 00000000 80200001 lo\n'
LX_V6LODEF='00000000000000000000000000000000 00 00000000000000000000000000000000 00 00000000000000000000000000000000 ffffffff 00000001 00000000 00200200 lo\n'
test_offline_linux_ipv4_default_syncs() {
  make_repos && gs install "$WORK" >/dev/null && linux_net "$LX_V4DEF" "$LX_V6LO" && push_commit develop &&
  touch "$T/offline" && gs sync --all >/dev/null && assert_eq "$(sget "$WORK" result)" ok && assert_no_file "$T/route.calls"
}
test_offline_linux_ipv6_only_syncs() {
  make_repos && gs install "$WORK" >/dev/null && linux_net "$LX_V4LOCAL" "$LX_V6DEF" && push_commit develop &&
  touch "$T/offline" && gs sync --all >/dev/null && assert_eq "$(sget "$WORK" result)" ok
}
test_offline_linux_no_default_skips() {
  make_repos && gs install "$WORK" >/dev/null && linux_net "$LX_V4LOCAL" "$LX_V6LO$LX_V6LODEF" || return 1
  out=$(gs sync --all 2>&1); rc=$?
  assert_eq $rc 1 && assert_eq "$out" offline && assert_no_file "$(sf_of "$WORK")" &&
  assert_no_file "$T/route.calls" && assert_contains "$(streak_get since)" "T" &&
  assert_contains "$(cat "$GIT_SYNC_HOME/git-sync.log")" "INFO offline, run skipped"
}
test_offline_linux_split_default_is_not_default() {
  # a split-default VPN (0.0.0.0/1 and 128.0.0.0/1) has destination 00000000 but mask 80000000
  make_repos && gs install "$WORK" >/dev/null &&
  linux_net 'tun0\t00000000\t0102A8C0\t0003\t0\t0\t0\t80000000\t0\t0\t0\n' "$LX_V6LO" || return 1
  out=$(gs sync --all 2>&1); rc=$?
  assert_eq $rc 1 && assert_eq "$out" offline
}
test_offline_linux_down_default_is_not_default() {
  # RTF_UP (0x1) clear: the route exists but is not usable
  make_repos && gs install "$WORK" >/dev/null &&
  linux_net 'eth0\t00000000\t0102A8C0\t0002\t0\t0\t100\t00000000\t0\t0\t0\n' "$LX_V6LO" || return 1
  out=$(gs sync --all 2>&1); rc=$?
  assert_eq $rc 1 && assert_eq "$out" offline
}
test_offline_linux_ipv6_reject_default_is_not_default() {
  # RTF_REJECT (0x0200) on a non-lo interface
  make_repos && gs install "$WORK" >/dev/null &&
  linux_net "$LX_V4LOCAL" '00000000000000000000000000000000 00 00000000000000000000000000000000 00 00000000000000000000000000000000 ffffffff 00000001 00000000 00200201 eth0\n' || return 1
  out=$(gs sync --all 2>&1); rc=$?
  assert_eq $rc 1 && assert_eq "$out" offline
}
test_offline_linux_no_ipv6_table_skips() {
  # IPv6 disabled: no ipv6_route file; with no IPv4 default either, that is offline, silently.
  make_repos && gs install "$WORK" >/dev/null && linux_net "$LX_V4LOCAL" "" && rm "$T/proc/ipv6_route" || return 1
  out=$(gs sync --all 2>&1); rc=$?
  assert_eq $rc 1 && assert_eq "$out" offline &&
  assert_not_contains "$(cat "$GIT_SYNC_HOME/git-sync.log")" "WARN offline check failed"
}
test_offline_linux_unreadable_table_syncs() {
  make_repos && gs install "$WORK" >/dev/null && linux_net "$LX_V4LOCAL" "" && export GIT_SYNC_PROC_NET="$T/no such dir" || return 1
  out=$(gs sync --all 2>&1); rc=$?
  assert_eq $rc 0 && assert_not_contains "$out" offline && assert_eq "$(sget "$WORK" result)" ok &&
  assert_contains "$(cat "$GIT_SYNC_HOME/git-sync.log")" "WARN offline check failed"
}
test_offline_unknown_os_syncs() {
  make_repos && gs install "$WORK" >/dev/null && touch "$T/offline" && export GIT_SYNC_OS=FreeBSD || return 1
  out=$(gs sync --all 2>&1); rc=$?
  assert_eq $rc 0 && assert_not_contains "$out" offline && assert_eq "$(sget "$WORK" result)" ok &&
  assert_no_file "$T/route.calls"
}
test_offline_route_missing_not_offline() {
  make_repos && gs install "$WORK" >/dev/null && export GIT_SYNC_ROUTE="$T/no such/route" || return 1
  out=$(gs sync --all 2>&1); rc=$?
  assert_eq $rc 0 && assert_not_contains "$out" offline && assert_eq "$(sget "$WORK" result)" ok &&
  assert_contains "$(cat "$GIT_SYNC_HOME/git-sync.log")" "WARN offline check failed"
}
test_offline_route_path_with_spaces() {
  make_repos && gs install "$WORK" >/dev/null && mkdir "$T/my bin" &&
  cp "$T/bin/route" "$T/my bin/route" && export GIT_SYNC_ROUTE="$T/my bin/route" && touch "$T/offline" || return 1
  out=$(gs sync --all 2>&1); rc=$?
  assert_eq $rc 1 && assert_eq "$out" offline && assert_file "$T/route.calls"
}
test_offline_route_error_not_offline() {
  make_repos && gs install "$WORK" >/dev/null &&
  printf '#!/bin/sh\necho "route: bad" >&2\nexit 1\n' > "$T/bin/route" || return 1
  out=$(gs sync --all 2>&1); rc=$?
  assert_eq $rc 0 && assert_not_contains "$out" offline && assert_eq "$(sget "$WORK" result)" ok &&
  assert_contains "$(cat "$GIT_SYNC_HOME/git-sync.log")" "WARN offline check failed: $T/bin/route exited 1"
}
test_offline_ipv6_only_route_is_online() {
  make_repos && gs install "$WORK" >/dev/null &&
  cat > "$T/bin/route" <<'EOF' || return 1
#!/bin/sh
echo "$*" >> "$STUB_DIR/route.calls"
case "$*" in
  *-inet6*) printf '   route to: ::\ndestination: default\n  interface: en0\n' ;;
  *) echo "route: writing to routing socket: not in table" >&2 ;;
esac
exit 0
EOF
  out=$(gs sync --all 2>&1); rc=$?
  assert_eq $rc 0 && assert_not_contains "$out" offline && assert_eq "$(sget "$WORK" result)" ok &&
  assert_contains "$(cat "$T/route.calls")" "-n get -inet6 default"
}
test_offline_streak_cleared_when_online_but_nothing_synced() {
  mkdir "$T/gone" && git init -q "$T/gone" && gs install "$T/gone" >/dev/null && rm -rf "$T/gone" &&
  git config -f "$GIT_SYNC_HOME/state" offline.since 2000-01-01T00:00:00+0000 &&
  git config -f "$GIT_SYNC_HOME/state" offline.lastSkip 2000-01-02T00:00:00+0000 || return 1
  gs sync --all >/dev/null 2>&1
  assert_file "$T/route.calls" && assert_eq "$(sget "$T/gone" result)" missing &&
  assert_eq "$(streak_get since)$(streak_get lastSkip)" ""
}
test_offline_streak_kept_when_unchecked_and_nothing_synced() {
  gs config --global sync.disableOfflineCheck true &&
  mkdir "$T/gone" && git init -q "$T/gone" && gs install "$T/gone" >/dev/null && rm -rf "$T/gone" &&
  git config -f "$GIT_SYNC_HOME/state" offline.since 2000-01-01T00:00:00+0000 &&
  git config -f "$GIT_SYNC_HOME/state" offline.lastSkip 2000-01-02T00:00:00+0000 || return 1
  gs sync --all >/dev/null 2>&1
  assert_no_file "$T/route.calls" && assert_eq "$(sget "$T/gone" result)" missing &&
  assert_eq "$(streak_get since)" 2000-01-01T00:00:00+0000
}
test_offline_status_without_last_skip() {
  mkdir -p "$GIT_SYNC_HOME" && git config -f "$GIT_SYNC_HOME/state" offline.since 2000-01-01T00:00:00+0000 || return 1
  assert_contains "$(gs status --all)" \
    "Offline:       skipped since 2000-01-01T00:00:00+0000 (last 2000-01-01T00:00:00+0000)"
}
test_offline_streak_write_failure_warns() {
  make_repos && gs install "$WORK" >/dev/null && mkdir "$GIT_SYNC_HOME/state" && touch "$T/offline" || return 1
  out=$(gs sync --all 2>&1); rc=$?
  assert_eq $rc 1 && assert_contains "$out" offline &&
  assert_contains "$(cat "$GIT_SYNC_HOME/git-sync.log")" "WARN cannot record offline streak"
}
test_offline_all_maintain_only_not_checked() {
  make_repos &&
  git clone -q "$T/remote.git" "$T/sec ond:repo" && (cd "$T/sec ond:repo" && gs config sync.mode maintain-only) &&
  gs config --global sync.mode fast-forward && (cd "$WORK" && gs config sync.mode maintain-only) &&
  gs install "$WORK" >/dev/null && gs install "$T/sec ond:repo" >/dev/null && touch "$T/offline" || return 1
  gs sync --all --job >/dev/null; rc=$?
  assert_eq $rc 0 && assert_no_file "$T/route.calls" &&
  assert_eq "$(sget "$WORK" result)" ok && assert_eq "$(sget "$T/sec ond:repo" result)" ok
}
test_offline_manual_maintain_only_not_checked() {
  make_repos && (cd "$WORK" && gs config sync.mode maintain-only) &&
  gs install "$WORK" >/dev/null && touch "$T/offline" || return 1
  out=$(cd "$T" && gs sync "$WORK" 2>&1); rc=$?
  assert_eq $rc 0 && assert_no_file "$T/route.calls" && assert_not_contains "$out" offline &&
  assert_eq "$(sget "$WORK" result)" ok
}
test_offline_mixed_modes_skipped() {
  gs config --global sync.mode maintain-only && make_repos &&
  git clone -q "$T/remote.git" "$T/fetch er" && (cd "$T/fetch er" && gs config sync.mode maintain-and-fetch) &&
  gs install "$WORK" >/dev/null && gs install "$T/fetch er" >/dev/null && touch "$T/offline" || return 1
  out=$(gs sync --all 2>&1); rc=$?
  assert_eq $rc 1 && assert_eq "$out" offline && assert_file "$T/route.calls" &&
  assert_no_file "$(sf_of "$WORK")" && assert_no_file "$(sf_of "$T/fetch er")"
}
test_offline_missing_repo_skipped() {
  gs config --global sync.mode maintain-only && make_repos &&
  mkdir "$T/gone" && git init -q "$T/gone" &&
  gs install "$WORK" >/dev/null && gs install "$T/gone" >/dev/null && rm -rf "$T/gone" && touch "$T/offline" || return 1
  out=$(gs sync --all 2>&1); rc=$?
  assert_eq $rc 1 && assert_eq "$out" offline && assert_file "$T/route.calls" &&
  assert_no_file "$(sf_of "$WORK")"
}
test_offline_check_disabled() {
  make_repos && gs install "$WORK" >/dev/null &&
  git -C "$WORK" remote add dead "$T/nope.git" && touch "$T/offline" || return 1
  git -C "$WORK" config git-sync.disableOfflineCheck true &&
  out=$(cd "$WORK" && gs sync 2>&1); rc=$?
  assert_eq $rc 1 && assert_eq "$out" offline || return 1
  rm -f "$T/route.calls" && gs config --global sync.disableOfflineCheck true || return 1
  gs sync --all --job >/dev/null 2>&1
  assert_no_file "$T/route.calls" &&
  assert_eq "$(sget "$WORK" result)" blocked &&
  assert_contains "$(sget "$WORK" blocker)" "fetch-failed:dead"
}
test_lock_reused_pid_reclaimed() {
  make_repos && gs install "$WORK" >/dev/null || return 1
  sleep 30 & pid=$! ; mkdir "$GIT_SYNC_HOME/lock" && echo $pid > "$GIT_SYNC_HOME/lock/pid" &&
  gs sync --all >/dev/null ; rc=$? ; kill $pid ; wait $pid 2>/dev/null ;
  assert_eq $rc 0 && assert_file "$(sf_of "$WORK")" && [ ! -d "$GIT_SYNC_HOME/lock" ]
}
test_lock_stale_reclaimed() {
  make_repos && gs install "$WORK" >/dev/null &&
  mkdir "$GIT_SYNC_HOME/lock" && echo 999999 > "$GIT_SYNC_HOME/lock/pid" &&
  gs sync --all >/dev/null && assert_file "$(sf_of "$WORK")" && [ ! -d "$GIT_SYNC_HOME/lock" ]
}
test_log_rotation() {
  gs config --global log.maxSize 1K && make_repos && gs install "$WORK" >/dev/null &&
  head -c 2000 /dev/zero | tr '\0' x > "$GIT_SYNC_HOME/git-sync.log" &&
  gs sync --all >/dev/null && assert_file "$GIT_SYNC_HOME/git-sync.log.1" &&
  [ "$(wc -c < "$GIT_SYNC_HOME/git-sync.log")" -lt 1024 ] &&
  assert_contains "$(cat "$GIT_SYNC_HOME/git-sync.log")" "run start"
}
# ssh stub: records its args and GIT_OPTIONAL_LOCKS, then fails.
ssh_stub() {
  cat > "$T/bin/ssh" <<'EOF'
#!/bin/sh
echo "$* GIT_OPTIONAL_LOCKS=${GIT_OPTIONAL_LOCKS:-}" >> "$STUB_DIR/ssh.args"; exit 1
EOF
  chmod +x "$T/bin/ssh"
}
test_sync_env_injected() {
  make_repos && gs install "$WORK" >/dev/null && ssh_stub &&
  git -C "$WORK" remote add sshr "ssh://example.invalid/x.git" &&
  ( unset GIT_SSH_COMMAND GIT_SSH GIT_OPTIONAL_LOCKS; PATH="$T/bin:$PATH"; cd "$WORK" && gs sync >/dev/null 2>&1 );
  a=$(cat "$T/ssh.args" 2>/dev/null) &&
  assert_contains "$a" "BatchMode=yes" && assert_contains "$a" "ConnectTimeout=30" &&
  assert_contains "$a" "ServerAliveInterval=15" && assert_contains "$a" "GIT_OPTIONAL_LOCKS=0" &&
  assert_contains "$(blockers)" "fetch-failed:sshr"
}
test_sync_env_respects_core_sshcommand() {
  make_repos && gs install "$WORK" >/dev/null && ssh_stub &&
  git -C "$WORK" remote add sshr "ssh://example.invalid/x.git" &&
  git -C "$WORK" config core.sshCommand "\"$T/bin/ssh\" --marker" &&
  ( unset GIT_SSH_COMMAND GIT_SSH; cd "$WORK" && gs sync >/dev/null 2>&1 );
  a=$(cat "$T/ssh.args" 2>/dev/null) &&
  assert_contains "$a" "--marker" && assert_not_contains "$a" "BatchMode=yes"
}
# hang_stub [ignore-term]: fake ssh that never finishes. Its command line holds
# $T/bin/ssh, a unique marker for leak checks (`marked`). Once its traps are
# set it creates $T/hang.<pid> (see `fetches`). It is run once with --warm
# here, as macOS can take over a second to start a new script the first time,
# long enough for a 1s fetch timeout to TERM it before it ignores TERM.
hang_stub() {
  { echo '#!/bin/sh'
    echo '[ "${1-}" != --warm ] || exit 0'
    [ "${1:-}" = ignore-term ] && echo "trap '' TERM"
    echo ': > "$STUB_DIR/hang.$$"'
    echo 'while :; do sleep 1; done'; } > "$T/bin/ssh"
  chmod +x "$T/bin/ssh" && "$T/bin/ssh" --warm
}
# marked: PIDs of live processes carrying the stub marker or a sleeper of N seconds ($1).
# Tests use their own N ($TO, unique per test) as pgrep sees every process on the machine.
marked() { pgrep -f "$T/bin/ssh"; [ -z "${1:-}" ] || pgrep -fx "sleep $1"; }
# gs_ssh ARGS...: run git-sync with the fake ssh first on PATH and no inherited ssh command.
gs_ssh() { ( unset GIT_SSH_COMMAND GIT_SSH; PATH="$T/bin:$PATH"; gs "$@" ); }

test_fetch_timeout_hung_remote() {
  make_repos && gs install "$WORK" >/dev/null && hang_stub &&
  gs config --global sync.fetchTimeout 2s && gs config --global sync.branches develop &&
  git -C "$WORK" remote add up "$T/remote.git" &&
  push_commit develop d2 && git -C "$WORK" fetch -q origin &&
  old=$(git -C "$WORK" rev-parse develop) &&
  git -C "$WORK" remote set-url origin "ssh://example.invalid/x.git" || return 1
  start=$(date +%s)
  out=$(cd "$WORK" && gs_ssh sync 2>&1); rc=$?
  el=$(( $(date +%s) - start ))
  assert_eq $rc 1 && assert_eq "$out" "$WORK: blocked (fetch-timeout:origin)" &&
  [ "$el" -lt 8 ] || { echo "    took ${el}s"; return 1; }
  assert_eq "$(blockers)" "fetch-timeout:origin timed out after 2s" &&
  assert_eq "$(git -C "$WORK" rev-parse develop)" "$old" &&
  git -C "$WORK" rev-parse -q --verify refs/remotes/up/develop >/dev/null &&
  assert_eq "$(marked)" "" &&
  assert_contains "$(gs status --all -v)" "  blocker:       fetch-timeout:origin timed out after 2s" &&
  assert_not_contains "$(cat "$GIT_SYNC_HOME/git-sync.log")" "Terminated" || return 1
  git -C "$WORK" remote set-url origin "$T/remote.git" &&
  (cd "$WORK" && gs_ssh sync >/dev/null) && assert_eq "$(blockers)" "" &&
  assert_eq "$(git -C "$WORK" rev-parse develop)" "$(git -C "$T/remote.git" rev-parse develop)"
}
test_fetch_timeout_normal_fetch_unchanged() {
  make_repos && gs install "$WORK" >/dev/null &&
  gs config --global sync.fetchTimeout 47 && push_commit main m2 && git -C "$WORK" checkout -q develop &&
  out=$(cd "$WORK" && gs sync 2>&1) && assert_eq "$out" "$WORK: ok" &&
  assert_eq "$(git -C "$WORK" rev-parse main)" "$(git -C "$T/remote.git" rev-parse main)" &&
  assert_eq "$(marked 47)" ""
}
test_fetch_timeout_parallel_and_notify() {
  gs notifications enable >/dev/null && gs config --global sync.jobs 2 &&
  gs config --global sync.fetchTimeout 20 && gs config --global sync.branches develop &&
  make_repos && gs install "$WORK" >/dev/null && ssh_stub &&
  git clone -q "$T/remote.git" "$T/r2" && git -C "$T/r2" branch -q --track develop origin/develop &&
  gs install "$T/r2" >/dev/null &&
  git -C "$WORK" remote add sshr "ssh://example.invalid/x.git" &&
  quiet gs_ssh sync --all --job && assert_contains "$(ncalls)" "fetch-failed:sshr" &&
  rm -f "$T/notify.calls" && hang_stub && gs config --global sync.fetchTimeout 2 &&
  push_commit develop d2 || return 1
  out=$(gs_ssh sync --all 2>&1); rc=$?
  assert_eq $rc 1 && assert_contains "$out" "$WORK: blocked (fetch-timeout:sshr)" &&
  assert_contains "$out" "$T/r2: ok" && assert_not_contains "$out" "Terminated" &&
  assert_eq "$(git -C "$T/r2" rev-parse develop)" "$(git -C "$T/remote.git" rev-parse develop)" &&
  assert_eq "$(git -C "$WORK" rev-parse develop)" "$(git -C "$T/remote.git" rev-parse develop)" &&
  assert_eq "$(marked)" "" || return 1
  # a switch from fetch-failed to fetch-timeout is newly blocked
  ssh_stub && gs config --global sync.fetchTimeout 20 && quiet gs_ssh sync --all --job &&
  rm -f "$T/notify.calls" && hang_stub && gs config --global sync.fetchTimeout 2 &&
  quiet gs_ssh sync --all --job && assert_contains "$(ncalls)" "git-sync: work|fetch-timeout:sshr" &&
  assert_eq "$(marked)" ""
}
test_fetch_timeout_kill_escalation() {
  make_repos && gs install "$WORK" >/dev/null && hang_stub ignore-term &&
  gs config --global sync.fetchTimeout 1 &&
  git -C "$WORK" remote set-url origin "ssh://example.invalid/x.git" || return 1
  out=$(cd "$WORK" && gs_ssh sync 2>&1)
  assert_eq "$out" "$WORK: blocked (fetch-timeout:origin)" &&
  assert_eq "$(blockers)" "fetch-timeout:origin timed out after 1" &&
  assert_eq "$(marked)" ""
}
# ms: wall clock in milliseconds.
ms() { perl -MTime::HiRes=time -e 'printf "%d\n", time * 1000'; }
test_fetch_timeout_kill_grace_is_full() {
  # 8s: the fake ssh must be up (trap set) when the timeout fires, even under load
  make_repos && gs install "$WORK" >/dev/null && gs config --global sync.fetchTimeout 8 &&
  git -C "$WORK" remote set-url origin "ssh://example.invalid/x.git" || return 1
  # fake ssh that ignores TERM and records when it got it; KILL ends the fetch
  cat > "$T/bin/ssh" <<'EOF'
#!/bin/sh
ms() { perl -MTime::HiRes=time -e 'printf "%d\n", time * 1000'; }
trap 'ms > "$STUB_DIR/t.$$" && mv "$STUB_DIR/t.$$" "$STUB_DIR/term.ms"' TERM
while :; do sleep 1 & wait $!; done
EOF
  chmod +x "$T/bin/ssh" || return 1
  ( cd "$WORK" && quiet gs_ssh sync ) &&
  end=$(ms) && term=$(cat "$T/term.ms" 2>/dev/null) && [ -n "$term" ] ||
    { echo "    fake ssh never got TERM"; return 1; }
  # GS_FETCH_GRACE (5s) is a minimum: the KILL never comes sooner
  [ $((end - term)) -ge 5000 ] || { echo "    KILL $((end - term))ms after TERM"; return 1; }
  assert_eq "$(marked)" ""
}
test_fetch_stopped_on_terminal_input_fails_early() {
  command -v expect >/dev/null || { echo "    (skipped: no expect)" >&2; return 0; }
  make_repos && gs install "$WORK" >/dev/null && gs config --global sync.fetchTimeout $TO &&
  git -C "$WORK" remote set-url origin "ssh://example.invalid/x.git" || return 1
  # fake ssh prompting on the terminal, like ssh without BatchMode
  printf '#!/bin/sh\nprintf "Password: " >/dev/tty; read x </dev/tty; exit 1\n' > "$T/bin/ssh" &&
  chmod +x "$T/bin/ssh" &&
  printf 'set timeout 30\nspawn -noecho {*}$argv\nexpect eof\n' > "$T/tty.exp" || return 1
  start=$(date +%s)
  # a manual run from a terminal: the fetch's background group stops on the read
  ( unset GIT_SSH_COMMAND GIT_SSH; PATH="$T/bin:$PATH"; cd "$WORK" &&
    expect -f "$T/tty.exp" "$GS" sync ) > "$T/tty.out" 2>&1
  el=$(( $(date +%s) - start ))
  assert_contains "$(cat "$T/tty.out")" "$WORK: blocked (fetch-failed:origin)" &&
  assert_eq "$(blockers)" "fetch-failed:origin stopped waiting for terminal input" &&
  [ "$el" -lt 15 ] || { echo "    took ${el}s"; return 1; }
  assert_eq "$(marked $TO)" ""
}
# A manual `sync --all` from a terminal runs to the end. Under dash, a worker
# enabling job control took the terminal, and the next one stopped the user's
# whole job with SIGTTIN.
test_sync_all_on_terminal_not_stopped() {
  command -v expect >/dev/null || { echo "    (skipped: no expect)" >&2; return 0; }
  make_repos || return 1
  for r in "$WORK" "$T/w 2" "$T/w 3"; do
    [ -d "$r" ] || git clone -q "$T/remote.git" "$r" || return 1
    git -C "$r" remote set-url origin "ssh://example.invalid/x.git" && gs install "$r" >/dev/null || return 1
  done
  gs config --global sync.fetchTimeout $TO &&
  printf '#!/bin/sh\nsleep 2; exit 1\n' > "$T/bin/ssh" && chmod +x "$T/bin/ssh" || return 1
  # started by a job-control shell, as from a terminal: spawned directly, the run
  # would be an orphaned process group, which SIGTTIN cannot stop
  printf 'set timeout 40\nspawn -noecho {*}$argv\nexpect eof\n' > "$T/tty.exp" || return 1
  ( unset GIT_SSH_COMMAND GIT_SSH; PATH="$T/bin:$PATH"
    expect -f "$T/tty.exp" /bin/sh -c 'set -m; "$0" sync --all; echo "[exit $?]"' "$GS" ) > "$T/tty.out" 2>&1
  out=$(cat "$T/tty.out")
  assert_contains "$out" "[exit 1]" &&
  assert_contains "$out" "$WORK: blocked (fetch-failed:origin)" &&
  assert_contains "$out" "$T/w 2: blocked (fetch-failed:origin)" &&
  assert_contains "$out" "$T/w 3: blocked (fetch-failed:origin)"
}
# A run started in the background of a terminal (`git-sync sync &`) runs to the
# end: under dash, turning job control on there stopped git-sync itself.
test_sync_in_terminal_background_not_stopped() {
  command -v expect >/dev/null || { echo "    (skipped: no expect)" >&2; return 0; }
  make_repos && gs install "$WORK" >/dev/null && gs config --global sync.fetchTimeout $TO &&
  git -C "$WORK" remote set-url origin "ssh://example.invalid/x.git" &&
  printf '#!/bin/sh\nsleep 2; exit 1\n' > "$T/bin/ssh" && chmod +x "$T/bin/ssh" &&
  printf 'set timeout 40\nspawn -noecho {*}$argv\nexpect eof\n' > "$T/tty.exp" || return 1
  ( unset GIT_SSH_COMMAND GIT_SSH; PATH="$T/bin:$PATH"
    expect -f "$T/tty.exp" /bin/sh -c 'set -m; "$0" sync "$1" & wait $!; echo "[exit $?]"' "$GS" "$WORK" ) > "$T/tty.out" 2>&1
  out=$(cat "$T/tty.out")
  assert_contains "$out" "$WORK: blocked (fetch-failed:origin)" &&
  assert_contains "$out" "[exit 1]"
}
# ... and its workers still fail a fetch that prompts on the terminal at once.
test_sync_all_on_terminal_prompt_fails_early() {
  command -v expect >/dev/null || { echo "    (skipped: no expect)" >&2; return 0; }
  make_repos || return 1
  for r in "$WORK" "$T/w 2" "$T/w 3"; do
    [ -d "$r" ] || git clone -q "$T/remote.git" "$r" || return 1
    git -C "$r" remote set-url origin "ssh://example.invalid/x.git" && gs install "$r" >/dev/null || return 1
  done
  gs config --global sync.fetchTimeout $TO &&
  printf '#!/bin/sh\nprintf "Password: " >/dev/tty; read x </dev/tty; exit 1\n' > "$T/bin/ssh" &&
  chmod +x "$T/bin/ssh" &&
  printf 'set timeout 40\nspawn -noecho {*}$argv\nexpect eof\n' > "$T/tty.exp" || return 1
  start=$(date +%s)
  ( unset GIT_SSH_COMMAND GIT_SSH; PATH="$T/bin:$PATH"
    expect -f "$T/tty.exp" /bin/sh -c 'set -m; "$0" sync --all; echo "[exit $?]"' "$GS" ) > "$T/tty.out" 2>&1
  el=$(( $(date +%s) - start ))
  assert_contains "$(cat "$T/tty.out")" "[exit 1]" &&
  assert_eq "$(grep -c 'stopped waiting for terminal input' "$GIT_SYNC_HOME/git-sync.log")" 3 &&
  [ "$el" -lt 20 ] || { echo "    took ${el}s"; return 1; }
}
# poll TENTHS CONDITION: re-evaluates CONDITION every 0.1s; fails after TENTHS tries.
poll() {
  local n=0
  until eval "$2"; do n=$((n + 1)); [ "$n" -lt "$1" ] || return 1; sleep 0.1; done
}
# fetches N: true once N hanging fetches (fake ssh processes past their trap
# setup, so an ignore-term stub really ignores TERM) are in flight.
fetches() {
  local f n=0
  for f in "$T"/hang.*; do
    [ -e "$f" ] && kill -0 "${f##*.}" 2>/dev/null && n=$((n + 1))
  done
  [ "$n" -ge "$1" ]
}
# jitters: PIDs of live jitter sleeps (2 decimals) of the run started by
# interrupted_run. Workers start them without job control, so they stay in the
# run's process group, also when orphaned; a global match would catch the
# sleeps of any other git-sync run on the machine (e.g. the installed agent).
jitters() { pgrep -g "$RUN_PGID" -fx 'sleep [0-9]+\.[0-9][0-9]'; }
# leftovers: PIDs of live fake ssh, 53s sleepers, jitter sleeps or workers.
leftovers() {
  marked $TO; jitters; pgrep -f "__sync-one.*$GIT_SYNC_HOME/run"
}
# interrupted_run READY SIG ARGS...: starts `git-sync ARGS` in the background
# (own process group, like a terminal job; sync.fetchTimeout should be $TO),
# waits until the shell condition READY holds, then sends SIG: INT to the whole
# group (Ctrl-C), TERM to the run alone. Checks the run ends promptly and leaves
# no fetch, ssh, sleeper or worker behind, no lock, no temp dir, no job notice.
interrupted_run() {
  local ready=$1 sig=$2 pid rc; shift 2
  set -m; gs_ssh "$@" > "$T/int.out" 2>&1 & pid=$!; set +m
  RUN_PGID=$pid
  poll 100 "$ready" || { echo "    never ready: $ready"; kill -KILL -"$pid"; return 1; }
  if [ "$sig" = INT ]; then kill -INT -"$pid"; else kill -TERM "$(cat "$GIT_SYNC_HOME/lock/pid")"; fi
  poll 80 '! kill -0 "$pid" 2>/dev/null' || { echo "    run still alive after $sig"; kill -KILL -"$pid"; return 1; }
  wait "$pid" 2>/dev/null; rc=$?
  [ "$rc" -ne 0 ] || { echo "    interrupted run exited 0"; return 1; }
  poll 150 '[ -z "$(leftovers)" ]' || { echo "    leaked: $(leftovers | tr '\n' ' ')"; kill -KILL $(leftovers) 2>/dev/null; return 1; }
  # the run's cleanup may still be removing its dirs under load
  poll 150 '[ ! -d "$GIT_SYNC_HOME/lock" ] && [ -z "$(ls "$GIT_SYNC_HOME" | grep "^fetch\.")" ]' || true
  [ ! -d "$GIT_SYNC_HOME/lock" ] || { echo "    lock left behind"; return 1; }
  assert_eq "$(ls "$GIT_SYNC_HOME" | grep '^fetch\.')" "" &&
  assert_not_contains "$(cat "$T/int.out")" "Terminated" &&
  assert_not_contains "$(cat "$T/int.out")" "Interrupt"
}
test_interrupt_inline_run_stops_fetch() {
  make_repos && gs install "$WORK" >/dev/null && hang_stub &&
  gs config --global sync.fetchTimeout $TO &&
  git -C "$WORK" remote set-url origin "ssh://example.invalid/x.git" || return 1
  for sig in TERM INT; do
    interrupted_run 'fetches 1' "$sig" sync "$WORK" || { echo "    ($sig)"; return 1; }
  done
  # the lock is free: the next run proceeds
  ssh_stub && out=$(gs_ssh sync "$WORK" 2>&1)
  assert_eq "$out" "$WORK: blocked (fetch-failed:origin)"
}
test_interrupt_keeps_offline_streak() {
  make_repos && gs install "$WORK" >/dev/null && hang_stub &&
  gs config --global sync.fetchTimeout $TO &&
  git -C "$WORK" remote set-url origin "ssh://example.invalid/x.git" &&
  git config -f "$GIT_SYNC_HOME/state" offline.since 2000-01-01T00:00:00+0000 &&
  git config -f "$GIT_SYNC_HOME/state" offline.lastSkip 2000-01-02T00:00:00+0000 || return 1
  interrupted_run 'fetches 1' TERM sync "$WORK" &&
  assert_file "$T/route.calls" && assert_eq "$(streak_get since)" 2000-01-01T00:00:00+0000
}
test_interrupt_parallel_run_stops_fetches() {
  make_repos && gs install "$WORK" >/dev/null && hang_stub &&
  git clone -q "$T/remote.git" "$T/r2" && gs install "$T/r2" >/dev/null &&
  gs config --global sync.fetchTimeout $TO && gs config --global sync.jobs 2 &&
  git -C "$WORK" remote set-url origin "ssh://example.invalid/x.git" &&
  git -C "$T/r2" remote set-url origin "ssh://example.invalid/y.git" || return 1
  for sig in TERM INT; do
    interrupted_run 'fetches 2' "$sig" sync --all || { echo "    ($sig)"; return 1; }
  done
  ssh_stub && out=$(gs_ssh sync --all 2>&1)
  assert_contains "$out" "$WORK: blocked (fetch-failed:origin)" &&
  assert_contains "$out" "$T/r2: blocked (fetch-failed:origin)"
}
test_interrupt_kills_fetch_that_ignores_term() {
  make_repos && gs install "$WORK" >/dev/null && hang_stub ignore-term &&
  git clone -q "$T/remote.git" "$T/r2" && gs install "$T/r2" >/dev/null &&
  gs config --global sync.fetchTimeout $TO && gs config --global sync.jobs 2 &&
  git -C "$WORK" remote set-url origin "ssh://example.invalid/x.git" &&
  git -C "$T/r2" remote set-url origin "ssh://example.invalid/y.git" || return 1
  # No `--all INT`: during `git push`'s pre-push hook the run dies of SIGHUP
  # before its cleanup, and the case never passes there (passes standalone).
  for sig in TERM INT; do
    interrupted_run 'fetches 1' "$sig" sync "$WORK" || { echo "    (inline $sig)"; return 1; }
  done
  interrupted_run 'fetches 2' TERM sync --all || { echo "    (--all TERM)"; return 1; }
}
test_interrupt_during_timeout_grace_kills_fetch() {
  make_repos && gs install "$WORK" >/dev/null && hang_stub ignore-term &&
  gs config --global sync.fetchTimeout 1 &&
  git -C "$WORK" remote set-url origin "ssh://example.invalid/x.git" || return 1
  # the timer has fired; the fetch ignores TERM and awaits its KILL
  interrupted_run 'fetches 1 && ls "$GIT_SYNC_HOME"/fetch.*/timeout >/dev/null 2>&1' TERM sync "$WORK"
}
test_interrupt_during_jitter_is_prompt() {
  # two workers, so that the run is still sleeping even if one draws a tiny delay
  make_repos && gs install "$WORK" >/dev/null &&
  git clone -q "$T/remote.git" "$T/r2" && gs install "$T/r2" >/dev/null &&
  gs config --global sync.jobs 2 && gs config --global sync.jitter 50 &&
  gs config --global sync.mode maintain-only || return 1
  for sig in TERM INT; do
    interrupted_run '[ -n "$(jitters)" ]' "$sig" sync --all || { echo "    ($sig)"; return 1; }
  done
}
test_interrupt_kills_foreground_child_of_stuck_worker() {
  make_repos && gs install "$WORK" >/dev/null && hang_stub &&
  gs config --global sync.mode maintain-only || return 1
  # `git maintenance run` hangs (as the fake ssh); a worker defers TERM while
  # it runs, so the run has to kill it and its child
  real=$(command -v git) &&
  printf '#!/bin/sh\ncase " $* " in *" maintenance run "*) exec "%s" ;; esac\nexec "%s" "$@"\n' \
    "$T/bin/ssh" "$real" > "$T/bin/git" && chmod +x "$T/bin/git" || return 1
  for sig in TERM INT; do
    interrupted_run 'fetches 1' "$sig" sync --all || { echo "    ($sig)"; return 1; }
  done
}
test_interrupt_lets_stuck_git_remove_its_lock() {
  make_repos && gs install "$WORK" >/dev/null &&
  gs config --global sync.mode maintain-only || return 1
  # like git, the stuck `maintenance run` removes its lock file on TERM only
  lock="$WORK/.git/objects/maintenance.lock"
  real=$(command -v git) &&
  cat > "$T/bin/git" <<EOF &&
#!/bin/sh
case " \$* " in
  *" maintenance run "*)
    : > "$lock"
    trap 'rm -f "$lock"; exit 143' TERM
    while :; do sleep 1; done ;;
esac
exec "$real" "\$@"
EOF
  chmod +x "$T/bin/git" || return 1
  interrupted_run '[ -e "$lock" ]' TERM sync --all &&
  assert_no_file "$lock"
}
test_interrupt_removes_fetch_dir_of_killed_worker() {
  make_repos && gs install "$WORK" >/dev/null && hang_stub &&
  gs config --global sync.fetchTimeout $TO &&
  git -C "$WORK" remote set-url origin "ssh://example.invalid/x.git" || return 1
  # fetch.1 stands for the temp dir of a worker of this run that was SIGKILLed
  interrupted_run 'fetches 1 && mkdir -p "$GIT_SYNC_HOME/fetch.1"' TERM sync --all
}
test_fetch_timeout_maintenance_still_runs() {
  make_repos && gs install "$WORK" >/dev/null && hang_stub &&
  gs config --global sync.fetchTimeout 1 &&
  # a negative auto limit makes `maintenance run --auto` always write the commit-graph
  git -C "$WORK" config maintenance.commit-graph.auto -1 &&
  git -C "$WORK" remote set-url origin "ssh://example.invalid/x.git" &&
  assert_no_file "$WORK/.git/objects/info/commit-graphs/commit-graph-chain" || return 1
  out=$(cd "$WORK" && gs_ssh sync 2>&1)
  assert_eq "$out" "$WORK: blocked (fetch-timeout:origin)" &&
  assert_file "$WORK/.git/objects/info/commit-graphs/commit-graph-chain"
}

# down_stub [STDERR]: fake ssh that logs its args to ssh.calls, then fails with
# STDERR (default: connection refused) and exit 255. Hangs for host hang.invalid.
down_stub() {
  { echo '#!/bin/sh'
    echo 'echo "$*" >> "$STUB_DIR/ssh.calls"'
    echo 'case "$*" in *hang.invalid*) while :; do sleep 1; done ;; esac'
    printf "echo '%s' >&2; exit 255\n" "${1:-ssh: connect to host down.invalid port 22: Connection refused}"
  } > "$T/bin/ssh"
  chmod +x "$T/bin/ssh"
}
sshcalls() { cat "$T/ssh.calls" 2>/dev/null | grep -c .; }
# allof REPO FIELD: every value of a multi-valued status field.
allof() { git config -f "$(sf_of "$1")" --get-all "status.$2"; }
# run_state: directories left in the git-sync home besides status (lock, per-run state).
run_state() { find "$GIT_SYNC_HOME" -mindepth 1 -maxdepth 1 -type d ! -name status; }
# two_on_down_host: $WORK and "$T/r 2" installed with sync.branches develop; both have
# origin/develop ahead of develop, then origin moved to the fake host down.invalid.
two_on_down_host() {
  gs config --global sync.branches develop && make_repos &&
  git clone -q "$T/remote.git" "$T/r 2" && git -C "$T/r 2" branch -q --track develop origin/develop &&
  gs install "$WORK" >/dev/null && gs install "$T/r 2" >/dev/null && push_commit develop d2 &&
  git -C "$WORK" fetch -q origin && git -C "$T/r 2" fetch -q origin &&
  git -C "$WORK" remote set-url origin "ssh://down.invalid/x.git" &&
  git -C "$T/r 2" remote set-url origin "ssh://down.invalid/y.git"
}

test_host_skip_sequential_two_repos() {
  two_on_down_host && down_stub && gs config --global sync.jobs 1 || return 1
  old=$(git -C "$WORK" rev-parse develop)
  out=$(gs_ssh sync --all 2>&1); rc=$?
  assert_eq $rc 1 &&
  assert_eq "$(allof "$WORK" blocker; allof "$T/r 2" blocker)" \
    "fetch-failed:origin ssh: connect to host down.invalid port 22: Connection refused" &&
  assert_eq "$(allof "$WORK" note; allof "$T/r 2" note)" "origin: skipped (host down.invalid unreachable)" &&
  assert_eq "$({ sget "$WORK" result; sget "$T/r 2" result; } | sort | paste -sd' ' -)" "blocked ok" &&
  assert_eq "$(sshcalls)" 1 &&
  assert_eq "$(git -C "$WORK" rev-parse develop)" "$old" &&
  assert_eq "$(git -C "$T/r 2" rev-parse develop)" "$old" &&
  assert_eq "$(run_state)" ""
}
test_host_skip_second_remote_same_repo() {
  gs config --global sync.branches develop && make_repos &&
  gs install "$WORK" >/dev/null && git -C "$WORK" remote add up "$T/remote.git" &&
  git -C "$WORK" fetch -q up && git -C "$WORK" branch -q -u up/develop develop &&
  git -C "$WORK" remote set-url origin "ssh://down.invalid/x.git" &&
  git -C "$WORK" remote add second "git@down.invalid:org/z.git" &&
  push_commit develop d2 && down_stub || return 1
  out=$(cd "$WORK" && gs_ssh sync 2>&1); rc=$?
  assert_eq $rc 1 && assert_eq "$out" "$WORK: blocked (fetch-failed:origin)
down.invalid: unreachable, 1 remote skipped" &&
  assert_eq "$(notes)" "second: skipped (host down.invalid unreachable)" &&
  assert_eq "$(sshcalls)" 1 &&
  assert_eq "$(git -C "$WORK" rev-parse develop)" "$(git -C "$T/remote.git" rev-parse develop)" &&
  assert_eq "$(run_state)" ""
}
test_host_skip_not_on_auth_error() {
  two_on_down_host && down_stub 'git@down.invalid: Permission denied (publickey).' &&
  gs config --global sync.jobs 1 || return 1
  quiet gs_ssh sync --all
  assert_eq "$(allof "$WORK" blocker; allof "$T/r 2" blocker)" \
    "fetch-failed:origin git@down.invalid: Permission denied (publickey).
fetch-failed:origin git@down.invalid: Permission denied (publickey)." &&
  assert_eq "$(allof "$WORK" note; allof "$T/r 2" note)" "" &&
  assert_eq "$(sshcalls)" 2
}
test_host_skip_not_on_fetch_timeout() {
  two_on_down_host && hang_stub && gs config --global sync.jobs 1 &&
  gs config --global sync.fetchTimeout 1 || return 1
  quiet gs_ssh sync --all
  assert_eq "$(allof "$WORK" blocker; allof "$T/r 2" blocker)" \
    "fetch-timeout:origin timed out after 1
fetch-timeout:origin timed out after 1" &&
  assert_eq "$(allof "$WORK" note; allof "$T/r 2" note)" "" &&
  assert_eq "$(marked)" ""
}
test_host_skip_state_of_killed_run_removed() {
  make_repos && gs install "$WORK" >/dev/null && down_stub &&
  git -C "$WORK" remote set-url origin "ssh://down.invalid/x.git" &&
  git -C "$WORK" remote add second "ssh://hang.invalid/y.git" || return 1
  # killed while fetching `second`, after origin marked its host unreachable
  set -m; gs_ssh sync "$WORK" >/dev/null 2>&1 & pid=$!; set +m
  poll 100 '[ "$(sshcalls)" = 2 ]' || { kill -KILL -"$pid" $(marked); return 1; }
  kill -KILL -"$pid"; kill -KILL $(marked); wait "$pid" 2>/dev/null
  [ -n "$(run_state | grep -v '/lock$')" ] || { echo "    no host state left by the killed run"; return 1; }
  git -C "$WORK" remote remove second && rm -f "$T/ssh.calls" || return 1
  out=$(cd "$WORK" && gs_ssh sync 2>&1)
  assert_eq "$out" "$WORK: blocked (fetch-failed:origin)" &&
  assert_eq "$(sshcalls)" 1 && assert_eq "$(notes)" "" &&
  # (the killed run's fetch temp dir is a separate, older leftover)
  assert_eq "$(run_state | grep -v '/fetch\.[0-9]*$')" ""
}
test_host_identity_ignores_case() {
  two_on_down_host && down_stub && gs config --global sync.jobs 1 &&
  git -C "$T/r 2" remote set-url origin "ssh://git@DOWN.Invalid/y.git" || return 1
  quiet gs_ssh sync --all
  assert_eq "$({ allof "$WORK" blocker; allof "$T/r 2" blocker; } | sed "s/ .*//")" "fetch-failed:origin" &&
  assert_eq "$(allof "$WORK" note; allof "$T/r 2" note)" "origin: skipped (host down.invalid unreachable)" &&
  assert_eq "$(sshcalls)" 1
}
test_host_identity_explicit_port_separates() {
  two_on_down_host && down_stub && gs config --global sync.jobs 1 &&
  git -C "$T/r 2" remote set-url origin "ssh://down.invalid:22/y.git" || return 1
  quiet gs_ssh sync --all
  assert_eq "$({ allof "$WORK" blocker; allof "$T/r 2" blocker; } | sed "s/ .*//")" \
    "fetch-failed:origin
fetch-failed:origin" &&
  assert_eq "$(allof "$WORK" note; allof "$T/r 2" note)" "" &&
  assert_eq "$(sshcalls)" 2
}
test_host_identity_https() {
  two_on_down_host && gs config --global sync.jobs 1 &&
  git -C "$WORK" remote set-url origin "https://127.0.0.1:1/x.git" &&
  git -C "$T/r 2" remote set-url origin "https://user@127.0.0.1:1/y.git" || return 1
  old=$(git -C "$WORK" rev-parse develop)
  quiet gs sync --all
  assert_eq "$({ allof "$WORK" blocker; allof "$T/r 2" blocker; } | sed "s/ .*//")" "fetch-failed:origin" &&
  assert_eq "$(allof "$WORK" note; allof "$T/r 2" note)" "origin: skipped (host 127.0.0.1:1 unreachable)" &&
  assert_eq "$(git -C "$WORK" rev-parse develop)" "$old" &&
  assert_eq "$(git -C "$T/r 2" rev-parse develop)" "$old"
}
test_host_identity_insteadof_rewritten() {
  two_on_down_host && down_stub && gs config --global sync.jobs 1 &&
  git -C "$T/r 2" config url."ssh://down.invalid/".insteadOf "gh:" &&
  git -C "$T/r 2" remote set-url origin "gh:y.git" || return 1
  quiet gs_ssh sync --all
  assert_eq "$({ allof "$WORK" blocker; allof "$T/r 2" blocker; } | sed "s/ .*//")" "fetch-failed:origin" &&
  assert_eq "$(allof "$WORK" note; allof "$T/r 2" note)" "origin: skipped (host down.invalid unreachable)" &&
  assert_eq "$(sshcalls)" 1
}
test_host_identity_ipv6() {
  two_on_down_host && gs config --global sync.jobs 1 &&
  git -C "$WORK" remote set-url origin "https://[::1]:1/x.git" &&
  git -C "$T/r 2" remote set-url origin "http://[::1]:1/y.git" || return 1
  quiet gs sync --all
  assert_eq "$({ allof "$WORK" blocker; allof "$T/r 2" blocker; } | sed "s/ .*//")" "fetch-failed:origin" &&
  assert_eq "$(allof "$WORK" note; allof "$T/r 2" note)" "origin: skipped (host [::1]:1 unreachable)"
}
test_host_identity_bracketed_scp_port() {
  two_on_down_host && down_stub && gs config --global sync.jobs 1 &&
  git -C "$WORK" remote set-url origin "ssh://down.invalid:22/x.git" &&
  git -C "$T/r 2" remote set-url origin "[down.invalid:22]:y.git" || return 1
  quiet gs_ssh sync --all
  assert_eq "$({ allof "$WORK" blocker; allof "$T/r 2" blocker; } | sed "s/ .*//")" "fetch-failed:origin" &&
  assert_eq "$(allof "$WORK" note; allof "$T/r 2" note)" "origin: skipped (host down.invalid:22 unreachable)" &&
  assert_eq "$(sshcalls)" 1
}
test_host_identity_scp_ipv6() {
  two_on_down_host && down_stub && gs config --global sync.jobs 1 &&
  git -C "$WORK" remote set-url origin "[::1]:x.git" &&
  git -C "$T/r 2" remote set-url origin "git@[::1]:y.git" || return 1
  quiet gs_ssh sync --all
  assert_eq "$({ allof "$WORK" blocker; allof "$T/r 2" blocker; } | sed "s/ .*//")" "fetch-failed:origin" &&
  assert_eq "$(allof "$WORK" note; allof "$T/r 2" note)" "origin: skipped (host [::1] unreachable)"
}
test_host_skip_ignores_server_remote_lines() {
  two_on_down_host && down_stub 'remote: upstream mirror: Connection refused' &&
  gs config --global sync.jobs 1 || return 1
  quiet gs_ssh sync --all
  assert_eq "$({ allof "$WORK" blocker; allof "$T/r 2" blocker; } | sed "s/ .*//")" \
    "fetch-failed:origin
fetch-failed:origin" &&
  assert_eq "$(allof "$WORK" note; allof "$T/r 2" note)" "" &&
  assert_eq "$(sshcalls)" 2
}
test_host_skip_with_core_sshcommand() {
  two_on_down_host && down_stub && gs config --global sync.jobs 1 &&
  git -C "$WORK" config core.sshCommand "\"$T/bin/ssh\"" &&
  git -C "$T/r 2" config core.sshCommand "\"$T/bin/ssh\"" || return 1
  ( unset GIT_SSH_COMMAND GIT_SSH; quiet gs sync --all )
  assert_eq "$({ allof "$WORK" blocker; allof "$T/r 2" blocker; } | sed "s/ .*//")" "fetch-failed:origin" &&
  assert_eq "$(allof "$WORK" note; allof "$T/r 2" note)" "origin: skipped (host down.invalid unreachable)" &&
  assert_eq "$(sshcalls)" 1
}
test_host_skip_git_protocol() {
  two_on_down_host && gs config --global sync.jobs 1 &&
  git -C "$WORK" remote set-url origin "git://127.0.0.1:1/x" &&
  git -C "$T/r 2" remote set-url origin "git://127.0.0.1:1/y" || return 1
  quiet gs sync --all
  assert_eq "$({ allof "$WORK" blocker; allof "$T/r 2" blocker; } | sed "s/ .*//")" "fetch-failed:origin" &&
  assert_eq "$(allof "$WORK" note; allof "$T/r 2" note)" "origin: skipped (host 127.0.0.1:1 unreachable)"
}
test_host_identity_none_for_local_and_helper() {
  two_on_down_host && gs config --global sync.jobs 1 &&
  git -C "$WORK" remote set-url origin "$T/gone:x.git" &&
  git -C "$WORK" remote add second "file://$T/gone:x.git" &&
  git -C "$T/r 2" remote set-url origin "nohelper::down.invalid:x.git" &&
  git -C "$T/r 2" remote add second "nohelper::down.invalid:x.git" || return 1
  quiet gs sync --all
  assert_eq "$({ allof "$WORK" blocker; allof "$T/r 2" blocker; } | sed "s/ .*//")" \
    "fetch-failed:origin
fetch-failed:second
fetch-failed:origin
fetch-failed:second" &&
  assert_eq "$(allof "$WORK" note; allof "$T/r 2" note)" ""
}
# race_stub [AUTH_PATH]: like down_stub, but each call waits (up to 5 s) until both
# repos' fetches are connecting, then fails; a fetch of AUTH_PATH fails 1 s later with
# an auth error instead.
race_stub() {
  { echo '#!/bin/sh'
    echo 'echo "$*" >> "$STUB_DIR/ssh.calls"'
    echo 'i=0; while [ "$(grep -c . "$STUB_DIR/ssh.calls")" -lt 2 ] && [ $i -lt 50 ]; do sleep 0.1; i=$((i+1)); done'
    [ -z "${1:-}" ] || printf 'case "$*" in *%s*) sleep 1; echo "git@down.invalid: Permission denied (publickey)." >&2; exit 255 ;; esac\n' "$1"
    echo "echo 'ssh: connect to host down.invalid port 22: Connection refused' >&2; exit 255"
  } > "$T/bin/ssh"
  chmod +x "$T/bin/ssh"
}
test_host_skip_parallel_race_one_blocker() {
  two_on_down_host && race_stub && gs config --global sync.jobs 2 || return 1
  out=$(gs_ssh sync --all 2>&1); rc=$?
  assert_eq $rc 1 &&
  assert_eq "$(sshcalls)" 2 &&
  assert_eq "$(allof "$WORK" blocker; allof "$T/r 2" blocker)" \
    "fetch-failed:origin ssh: connect to host down.invalid port 22: Connection refused" &&
  assert_eq "$(allof "$WORK" note; allof "$T/r 2" note)" "origin: skipped (host down.invalid unreachable)" &&
  assert_eq "$({ sget "$WORK" result; sget "$T/r 2" result; } | sort | paste -sd' ' -)" "blocked ok" &&
  assert_eq "$(run_state)" ""
}
test_host_skip_parallel_auth_failure_still_blocks() {
  two_on_down_host && race_stub y.git && gs config --global sync.jobs 2 || return 1
  quiet gs_ssh sync --all
  assert_eq "$(sshcalls)" 2 &&
  assert_eq "$(allof "$WORK" blocker)" \
    "fetch-failed:origin ssh: connect to host down.invalid port 22: Connection refused" &&
  assert_eq "$(allof "$T/r 2" blocker)" \
    "fetch-failed:origin git@down.invalid: Permission denied (publickey)." &&
  assert_eq "$(allof "$WORK" note; allof "$T/r 2" note)" ""
}
test_host_report_manual_run() {
  two_on_down_host && down_stub && gs config --global sync.jobs 1 || return 1
  out=$(gs_ssh sync --all 2>&1)
  assert_eq "$(printf '%s\n' "$out" | tail -1)" "down.invalid: unreachable, 1 remote skipped" &&
  assert_eq "$(printf '%s\n' "$out" | grep -c unreachable)" 1 &&
  assert_eq "$(grep -c 'WARN down.invalid: unreachable, 1 remote skipped$' "$GIT_SYNC_HOME/git-sync.log")" 1
}
test_host_report_plural_and_job_quiet() {
  two_on_down_host && down_stub && gs config --global sync.jobs 1 &&
  git -C "$WORK" remote add second "git@down.invalid:org/z.git" || return 1
  out=$(gs_ssh sync --all 2>&1)
  assert_eq "$(printf '%s\n' "$out" | tail -1)" "down.invalid: unreachable, 2 remotes skipped" &&
  out=$(gs_ssh sync --all --job 2>&1)
  assert_eq "$out" ""
}
test_host_report_finished_notification() {
  two_on_down_host && down_stub && gs config --global sync.jobs 1 &&
  gs notifications enable >/dev/null && gs config --global notify.events finished || return 1
  quiet gs_ssh sync --all --job
  assert_eq "$(ncalls)" "git-sync|2 repos: 1 ok, 1 blocked, 0 failed; down.invalid unreachable (1 skipped)" &&
  gs config --global notify.events blocked && rm -f "$T/notify.calls" &&
  rm -rf "$GIT_SYNC_HOME/status" || return 1
  quiet gs_ssh sync --all --job
  assert_contains "$(ncalls)" "fetch-failed:origin" &&
  assert_eq "$(ncalls | grep -c unreachable)" 0
}
test_host_report_none_without_skips() {
  make_repos && gs install "$WORK" >/dev/null && down_stub &&
  git -C "$WORK" remote set-url origin "ssh://down.invalid/x.git" &&
  gs notifications enable >/dev/null && gs config --global notify.events finished || return 1
  out=$(gs_ssh sync --all 2>&1)
  assert_eq "$out" "$WORK: blocked (fetch-failed:origin)" &&
  quiet gs_ssh sync --all --job &&
  assert_eq "$(ncalls)" "git-sync|1 repos: 0 ok, 1 blocked, 0 failed" &&
  assert_eq "$(grep -c unreachable "$GIT_SYNC_HOME/git-sync.log")" 0
}
test_host_skip_outage_not_renotified() {
  two_on_down_host && down_stub && gs config --global sync.jobs 1 &&
  gs notifications enable >/dev/null || return 1
  quiet gs_ssh sync --all --job
  assert_eq "$(ncalls)" "git-sync: work|fetch-failed:origin" || return 1
  # run 2: "r 2" hits the host first and takes the blocker, work is host-skipped
  git config -f "$GIT_SYNC_HOME/config" --unset-all sync.repo &&
  git config -f "$GIT_SYNC_HOME/config" --add sync.repo "$T/r 2" &&
  git config -f "$GIT_SYNC_HOME/config" --add sync.repo "$WORK" && rm -f "$T/notify.calls" || return 1
  quiet gs_ssh sync --all --job
  assert_eq "$(allof "$T/r 2" blocker | awk '{print $1}')" "fetch-failed:origin" &&
  assert_eq "$(allof "$WORK" note)" "origin: skipped (host down.invalid unreachable)" &&
  assert_eq "$(ncalls)" ""
}
test_host_skip_new_fetch_failed_still_notifies() {
  two_on_down_host && down_stub && gs config --global sync.jobs 1 &&
  gs notifications enable >/dev/null || return 1
  quiet gs_ssh sync --all --job && rm -f "$T/notify.calls"
  git -C "$T/r 2" remote add dead "$T/nope.git" || return 1
  quiet gs_ssh sync --all --job
  assert_eq "$(ncalls)" "git-sync: r 2|fetch-failed:dead"
}

ffsetup() { make_repos "$@" && gs install "$WORK" >/dev/null; }
blockers() { git config -f "$(sf_of "$WORK")" --get-all status.blocker; }
notes() { git config -f "$(sf_of "$WORK")" --get-all status.note; }

test_ff_default_branch_not_checked_out() {
  ffsetup && git -C "$WORK" checkout -q develop && push_commit main m2 &&
  (cd "$WORK" && gs sync >/dev/null) &&
  assert_eq "$(git -C "$WORK" rev-parse main)" "$(git -C "$T/remote.git" rev-parse main)" &&
  assert_contains "$(cat "$GIT_SYNC_HOME/git-sync.log")" " main: "
}
test_ff_fallback_first_existing() {
  ffsetup && git -C "$WORK" checkout -q -b scratch && git -C "$WORK" remote set-head origin -d &&
  git -C "$T/remote.git" symbolic-ref HEAD refs/heads/nonexistent &&
  before_main=$(git -C "$WORK" rev-parse main) && push_commit develop d2 && push_commit main m2 &&
  quiet sh -c 'cd "$1" && "$2" sync' _ "$WORK" "$GS" &&
  assert_eq "$(git -C "$WORK" rev-parse develop)" "$(git -C "$T/remote.git" rev-parse develop)" &&
  assert_eq "$(git -C "$WORK" rev-parse main)" "$before_main"
}
test_ff_configured_branches() {
  ffsetup && git -C "$WORK" checkout -q -b scratch && (cd "$WORK" && gs config sync.branches "develop main") &&
  push_commit develop d2 && push_commit main m2 && (cd "$WORK" && gs sync >/dev/null) &&
  assert_eq "$(git -C "$WORK" rev-parse develop)" "$(git -C "$T/remote.git" rev-parse develop)" &&
  assert_eq "$(git -C "$WORK" rev-parse main)" "$(git -C "$T/remote.git" rev-parse main)"
}
test_ff_skips_missing_and_no_upstream() {
  ffsetup && git -C "$WORK" checkout -q -b scratch && git -C "$WORK" branch -q local-only &&
  (cd "$WORK" && gs config sync.branches "local-only ghost main") && push_commit main m2 &&
  (cd "$WORK" && gs sync >/dev/null) && assert_eq "$(sget "$WORK" result)" ok && assert_eq "$(blockers)" ""
}
test_ff_diverged_blocked() {
  ffsetup && git -C "$WORK" checkout -q develop && (cd "$WORK" && gs config sync.branches main) &&
  git -C "$WORK" checkout -q main && git -C "$WORK" commit -q --allow-empty -m local &&
  git -C "$WORK" checkout -q develop && push_commit main m2 &&
  { (cd "$WORK" && gs sync >/dev/null); assert_eq $? 1; } &&
  assert_contains "$(blockers)" "main:diverged ahead 1, behind 1"
}
test_ff_ahead_only_is_note() {
  ffsetup && git -C "$WORK" checkout -q develop && git -C "$WORK" commit -q --allow-empty -m local &&
  git -C "$WORK" checkout -q main && (cd "$WORK" && gs config sync.branches develop) &&
  (cd "$WORK" && gs sync >/dev/null) && assert_eq "$(sget "$WORK" result)" ok &&
  assert_eq "$(notes)" "develop: ahead 1 (not pushed)" && assert_eq "$(blockers)" ""
}
test_ff_checked_out_skipped_by_default() {
  ffsetup && push_commit main m2 && before=$(git -C "$WORK" rev-parse main) &&
  (cd "$WORK" && gs sync >/dev/null) && assert_eq "$(git -C "$WORK" rev-parse main)" "$before" &&
  assert_eq "$(sget "$WORK" result)" ok && assert_eq "$(notes)" "main: skipped (checked out)"
}
test_ff_checked_out_clean_when_enabled() {
  ffsetup && (cd "$WORK" && gs config sync.ffCheckedOut true) && push_commit main m2 &&
  echo u > "$WORK/untracked.txt" &&
  (cd "$WORK" && gs sync >/dev/null) &&
  assert_eq "$(git -C "$WORK" rev-parse HEAD)" "$(git -C "$T/remote.git" rev-parse main)"
}
test_ff_checked_out_dirty_blocked() {
  ffsetup && (cd "$WORK" && gs config sync.ffCheckedOut true) &&
  (cd "$T/pusher" && git checkout -q main && echo a > f && git add f && git commit -qm f && git push -q origin main) &&
  (cd "$WORK" && git pull -q) && echo b > "$WORK/f" && push_commit main m3 &&
  { (cd "$WORK" && gs sync >/dev/null); assert_eq $? 1; } &&
  assert_contains "$(blockers)" "main:dirty 1 tracked files changed in $WORK"
}
test_ff_checked_out_in_progress_blocked() {
  ffsetup && (cd "$WORK" && gs config sync.ffCheckedOut true) && push_commit main m2 &&
  git -C "$WORK" rev-parse HEAD > "$WORK/.git/MERGE_HEAD" &&
  { (cd "$WORK" && gs sync >/dev/null); assert_eq $? 1; } &&
  assert_contains "$(blockers)" "main:in-progress MERGE_HEAD"
}
test_ff_untracked_would_be_overwritten() {
  ffsetup && (cd "$WORK" && gs config sync.ffCheckedOut true) &&
  (cd "$T/pusher" && git checkout -q main && echo r > clash && git add clash && git commit -qm clash && git push -q origin main) &&
  echo local > "$WORK/clash" &&
  { (cd "$WORK" && gs sync >/dev/null); assert_eq $? 1; } &&
  assert_contains "$(blockers)" "main:ff-failed" && assert_eq "$(cat "$WORK/clash")" local
}
test_ff_linked_worktree_checked_out() {
  ffsetup && (cd "$WORK" && gs config sync.branches develop && gs config sync.ffCheckedOut true) &&
  git -C "$WORK" worktree add -q "$T/wt dev" develop && push_commit develop d2 &&
  (cd "$WORK" && gs sync >/dev/null) &&
  assert_eq "$(git -C "$T/wt dev" rev-parse HEAD)" "$(git -C "$T/remote.git" rev-parse develop)" &&
  assert_eq "$(git -C "$T/wt dev" status --porcelain)" ""
}
test_ff_linked_worktree_dirty() {
  ffsetup && (cd "$WORK" && gs config sync.branches develop && gs config sync.ffCheckedOut true) &&
  git -C "$WORK" worktree add -q "$T/wt" develop &&
  (cd "$T/pusher" && git checkout -q develop && echo x > tracked && git add tracked && git commit -qm t && git push -q origin develop) &&
  git -C "$T/wt" pull -q && echo y > "$T/wt/tracked" && push_commit develop d3 &&
  { (cd "$WORK" && gs sync >/dev/null); assert_eq $? 1; } &&
  assert_contains "$(blockers)" "develop:dirty 1 tracked files changed in $T/wt"
}
test_ff_mid_rebase_blocked() {
  # develop == origin/develop (no local commits), stopped mid interactive rebase via `break`.
  ffsetup && (cd "$WORK" && gs config sync.branches develop) &&
  git -C "$WORK" checkout -q develop &&
  quiet sh -c 'cd "$1" && GIT_SEQUENCE_EDITOR="printf \"break\\n\" >" git rebase -i HEAD' _ "$WORK" &&
  git -C "$WORK" status | grep -q "rebase in progress" &&
  before=$(git -C "$WORK" rev-parse refs/heads/develop) && push_commit develop d2 &&
  quiet "$GS" sync --all &&
  assert_eq "$(git -C "$WORK" rev-parse refs/heads/develop)" "$before" &&
  assert_contains "$(blockers)" "develop:ff-failed"
}
test_ff_bisect_blocked() {
  ffsetup && (cd "$WORK" && gs config sync.branches develop) &&
  git -C "$WORK" checkout -q develop && quiet git -C "$WORK" bisect start &&
  git -C "$WORK" checkout -q --detach && [ -f "$WORK/.git/BISECT_START" ] &&
  assert_eq "$(cat "$WORK/.git/BISECT_START")" develop &&
  before=$(git -C "$WORK" rev-parse refs/heads/develop) && push_commit develop d2 &&
  { (cd "$WORK" && gs sync >/dev/null); assert_eq $? 1; } &&
  assert_eq "$(git -C "$WORK" rev-parse refs/heads/develop)" "$before" &&
  assert_contains "$(blockers)" "develop:ff-failed branch is being rebased/bisected"
}
test_ff_skips_branch_of_failed_remote() {
  ffsetup && git -C "$WORK" checkout -q -b scratch &&
  git -C "$WORK" remote add dead "$T/dead.git" && git init -q --bare "$T/dead.git" &&
  (cd "$T/pusher" && git push -q "$T/dead.git" develop:develop) && git -C "$WORK" fetch -q dead &&
  git -C "$WORK" branch -q --track dd dead/develop && rm -rf "$T/dead.git" &&
  (cd "$WORK" && gs config sync.branches "dd main") && push_commit main m2 &&
  { (cd "$WORK" && gs sync >/dev/null); assert_eq $? 1; } &&
  assert_eq "$(git -C "$WORK" rev-parse main)" "$(git -C "$T/remote.git" rev-parse main)" &&
  assert_contains "$(blockers)" "fetch-failed:dead" && assert_not_contains "$(blockers)" "dd:"
}
test_ff_path_with_spaces() {
  ffsetup "space dir" && git -C "$WORK" checkout -q develop && push_commit main m2 &&
  (cd "$WORK" && gs sync >/dev/null) &&
  assert_eq "$(git -C "$WORK" rev-parse main)" "$(git -C "$T/remote.git" rev-parse main)"
}
test_ff_mode_fetch_only_does_not_ff() {
  ffsetup && git -C "$WORK" checkout -q develop && (cd "$WORK" && gs config sync.mode maintain-and-fetch) &&
  before=$(git -C "$WORK" rev-parse main) && push_commit main m2 && (cd "$WORK" && gs sync >/dev/null) &&
  assert_eq "$(git -C "$WORK" rev-parse main)" "$before"
}
test_sync_all_stdin_not_consumed() {
  make_repos && gs install "$WORK" >/dev/null &&
  git clone -q "$T/remote.git" "$T/work2" && gs install "$T/work2" >/dev/null &&
  gs sync --all >/dev/null &&
  assert_file "$(sf_of "$WORK")" && assert_file "$(sf_of "$T/work2")"
}

test_start_writes_plist_and_bootstraps() {
  out=$(gs start) && assert_contains "$out" "Started (every 20m)" &&
  p="$GIT_SYNC_AGENTS_DIR/com.git-sync.agent.plist" && assert_file "$p" &&
  grep -q '^<plist version' "$p" &&
  assert_eq "$(plist_get "$p" StartInterval)" 1200 &&
  assert_eq "$(plist_get "$p" RunAtLoad)" true &&
  assert_eq "$(plist_arg "$p" 0)" "$GS" &&
  assert_eq "$(plist_arg "$p" 3)" "--job" &&
  assert_eq "$(plist_get "$p" EnvironmentVariables.GIT_SYNC_HOME)" "$GIT_SYNC_HOME" &&
  assert_contains "$(cat "$T/launchctl.calls")" "bootstrap gui/$(id -u) $p"
}
test_start_logs_to_agent_log_and_removes_launchd_log() {
  mkdir -p "$GIT_SYNC_HOME" && echo old > "$GIT_SYNC_HOME/launchd.log" &&
  echo stale > "$GIT_SYNC_HOME/agent.log" &&
  gs start >/dev/null &&
  p="$GIT_SYNC_AGENTS_DIR/com.git-sync.agent.plist" &&
  assert_eq "$(plist_get "$p" StandardOutPath)" "$GIT_SYNC_HOME/agent.log" &&
  assert_eq "$(plist_get "$p" StandardErrorPath)" "$GIT_SYNC_HOME/agent.log" &&
  assert_file "$GIT_SYNC_HOME/agent.log" && [ ! -s "$GIT_SYNC_HOME/agent.log" ] &&
  [ ! -e "$GIT_SYNC_HOME/launchd.log" ]
}
test_start_idempotent_and_stop() {
  gs start >/dev/null && gs start >/dev/null &&
  assert_eq "$(grep -c '^bootstrap' "$T/launchctl.calls")" 2 &&
  gs stop >/dev/null && assert_no_file "$GIT_SYNC_AGENTS_DIR/com.git-sync.agent.plist" &&
  gs stop >/dev/null
}
test_period_change_reloads_agent() {
  gs start >/dev/null && gs config --global sync.period 1h &&
  assert_eq "$(plist_get "$GIT_SYNC_AGENTS_DIR/com.git-sync.agent.plist" StartInterval)" 3600
}
test_period_change_without_agent_does_not_start() {
  gs config --global sync.period 1h &&
  assert_no_file "$GIT_SYNC_AGENTS_DIR/com.git-sync.agent.plist"
}
test_linux_start_writes_units_and_enables_timer() {
  export GIT_SYNC_OS=Linux
  mkdir -p "$T/p q" && ln -s "$GS" "$T/p q/git-sync" &&
  out=$(PATH="$T/a b:$PATH" "$T/p q/git-sync" start) && assert_contains "$out" "Started (every 20m)" &&
  s="$GIT_SYNC_AGENTS_DIR/git-sync.service" && t="$GIT_SYNC_AGENTS_DIR/git-sync.timer" &&
  assert_file "$s" && assert_file "$t" &&
  assert_contains "$(cat "$s")" "Type=oneshot" &&
  assert_contains "$(cat "$s")" "ExecStart=\"$(cd -P "$T/p q" && pwd)/git-sync\" sync --all --job" &&
  assert_contains "$(cat "$s")" "Environment=\"PATH=$T/a b:" &&
  assert_contains "$(cat "$s")" "Environment=\"GIT_SYNC_HOME=$GIT_SYNC_HOME\"" &&
  assert_contains "$(cat "$s")" "StandardOutput=append:$GIT_SYNC_HOME/agent.log" &&
  assert_contains "$(cat "$s")" "StandardError=append:$GIT_SYNC_HOME/agent.log" &&
  assert_contains "$(cat "$t")" "OnUnitActiveSec=1200s" &&
  assert_contains "$(cat "$t")" "OnActiveSec=0" &&
  assert_contains "$(cat "$t")" "AccuracySec=1s" &&
  assert_contains "$(cat "$t")" "WantedBy=timers.target" &&
  assert_contains "$(cat "$T/systemctl.calls")" "--user daemon-reload" &&
  assert_contains "$(cat "$T/systemctl.calls")" "--user enable git-sync.timer" &&
  assert_contains "$(cat "$T/systemctl.calls")" "--user restart git-sync.timer" &&
  [ ! -e "$T/launchctl.calls" ] && [ ! -s "$GIT_SYNC_HOME/agent.log" ]
}
test_linux_unit_dollar_doubled_only_in_execstart() {
  export GIT_SYNC_OS=Linux
  mkdir -p "$T/d\$ir" && ln -s "$GS" "$T/d\$ir/git-sync" && export GIT_SYNC_HOME="$T/h\$ome" &&
  PATH="$T/a\$b:$PATH" "$T/d\$ir/git-sync" start >/dev/null &&
  s="$GIT_SYNC_AGENTS_DIR/git-sync.service" &&
  assert_contains "$(cat "$s")" "ExecStart=\"$(cd -P "$T" && pwd)/d\$\$ir/git-sync\" sync" &&
  assert_contains "$(cat "$s")" "Environment=\"PATH=$T/a\$b:" &&
  assert_contains "$(cat "$s")" "Environment=\"GIT_SYNC_HOME=$T/h\$ome\"" &&
  assert_contains "$(cat "$s")" "StandardOutput=append:$T/h\$ome/agent.log"
}
test_linux_stop_removes_units_and_status_follows() {
  export GIT_SYNC_OS=Linux
  assert_contains "$(gs status --all)" "Agent:         not loaded" &&
  gs start >/dev/null && assert_contains "$(gs status --all)" "Agent:         loaded" &&
  gs stop >/dev/null &&
  assert_no_file "$GIT_SYNC_AGENTS_DIR/git-sync.service" &&
  assert_no_file "$GIT_SYNC_AGENTS_DIR/git-sync.timer" &&
  assert_contains "$(cat "$T/systemctl.calls")" "--user disable --now git-sync.timer" &&
  assert_contains "$(gs status --all)" "Agent:         not loaded"
}
test_linux_period_change_reloads_agent() {
  export GIT_SYNC_OS=Linux
  gs start >/dev/null && gs config --global sync.period 2h &&
  assert_contains "$(cat "$GIT_SYNC_AGENTS_DIR/git-sync.timer")" "OnUnitActiveSec=7200s" &&
  assert_eq "$(grep -c 'restart git-sync.timer' "$T/systemctl.calls")" 2
}
test_linux_period_change_without_agent_does_not_start() {
  export GIT_SYNC_OS=Linux
  gs config --global sync.period 2h &&
  assert_no_file "$GIT_SYNC_AGENTS_DIR/git-sync.timer" &&
  assert_not_contains "$(cat "$T/systemctl.calls" 2>/dev/null)" "restart"
}
test_linux_period_change_reload_failure_warns() {
  export GIT_SYNC_OS=Linux
  gs start >/dev/null && touch "$T/nosystemd" &&
  err=$(gs config --global sync.period 2h 2>&1 >/dev/null); rc=$?
  assert_eq $rc 0 && assert_contains "$err" "saved; agent not reloaded" &&
  assert_eq "$(gs config --global sync.period)" 2h
}
test_period_change_reload_failure_warns() {
  gs start >/dev/null && printf '#!/bin/sh\nexit 1\n' > "$T/failing-launchctl" &&
  chmod +x "$T/failing-launchctl" && export GIT_SYNC_LAUNCHCTL="$T/failing-launchctl" &&
  err=$(gs config --global sync.period 2h 2>&1 >/dev/null); rc=$?
  assert_eq $rc 0 && assert_contains "$err" "saved; agent not reloaded" &&
  assert_eq "$(gs config --global sync.period)" 2h
}
test_linux_start_without_user_manager_dies() {
  export GIT_SYNC_OS=Linux
  touch "$T/nosystemd" && make_repos && gs install "$WORK" >/dev/null &&
  if err=$(gs start 2>&1); then fail "start succeeded without a user manager"; return 1; fi
  assert_contains "$err" "systemd user session not available" &&
  assert_no_file "$GIT_SYNC_AGENTS_DIR/git-sync.timer" &&
  gs sync "$WORK" >/dev/null
}
test_linux_stop_without_user_manager_dies_and_keeps_units() {
  export GIT_SYNC_OS=Linux
  gs start >/dev/null && touch "$T/nosystemd" &&
  if err=$(gs stop 2>&1); then fail "stop succeeded without a user manager"; return 1; fi
  assert_contains "$err" "systemd user session not available" &&
  assert_not_contains "$err" Stopped &&
  assert_file "$GIT_SYNC_AGENTS_DIR/git-sync.timer" &&
  assert_file "$GIT_SYNC_AGENTS_DIR/git-sync.service"
}
test_linux_reload_failure_warns_with_last_stderr_line_only() {
  export GIT_SYNC_OS=Linux
  gs start >/dev/null || return 1
  printf '#!/bin/sh\ncase "$*" in *restart*) echo "noise line" >&2; echo "last line" >&2; exit 1;; esac\nexit 0\n' > "$T/noisy-systemctl" &&
  chmod +x "$T/noisy-systemctl" && export GIT_SYNC_SYSTEMCTL="$T/noisy-systemctl" &&
  err=$(gs config --global sync.period 2h 2>&1 >/dev/null)
  assert_contains "$err" "saved; agent not reloaded" && assert_not_contains "$err" "noise line"
}
test_unknown_os_start_and_stop_die() {
  export GIT_SYNC_OS=FreeBSD
  if err=$(gs start 2>&1); then fail "start succeeded"; return 1; fi
  assert_contains "$err" "unsupported OS" &&
  if err=$(gs stop 2>&1); then fail "stop succeeded"; return 1; fi
  assert_contains "$err" "unsupported OS"
}
test_status_output() {
  make_repos && gs install "$WORK" >/dev/null &&
  out=$(gs status --all --verbose) && assert_contains "$out" "Agent:         not loaded" &&
  assert_contains "$out" "Period:        20m" && assert_contains "$out" "Notifications: disabled" &&
  assert_contains "$out" "  result:        never" &&
  push_commit main && git -C "$WORK" remote add dead "$T/nope.git" && (cd "$WORK" && gs sync >/dev/null);
  gs start >/dev/null && out=$(gs status --all --verbose) && assert_contains "$out" "Agent:         loaded" &&
  assert_contains "$out" "$WORK" && assert_contains "$out" "  mode:          fast-forward" &&
  assert_contains "$out" "  result:        blocked" && assert_contains "$out" "  blocker:       fetch-failed:dead" &&
  assert_contains "$out" "  note:          main: skipped (checked out)" && assert_contains "$out" "  last run:"
}
test_status_all_hazard_result_appears_only_when_done() {
  make_repos && gs install "$WORK" >/dev/null || return 1
  real=$(command -v git) && mkdir "$T/hz" "$T/gitbin" &&
  { echo '#!/bin/sh'
    echo "[ -e \"$T/hz/1\" ] && echo visible >> \"$T/early\""
    echo "exec \"$real\" \"\$@\""; } > "$T/gitbin/git" && chmod +x "$T/gitbin/git" &&
  PATH="$T/gitbin:$PATH" gs __hazards "$T/hz" 1 "$WORK" &&
  assert_no_file "$T/early" && assert_file "$T/hz/1" && assert_eq "$(ls "$T/hz")" 1
}
# `status --all` shows "Checking hazards: N/M" on stderr only on a terminal,
# erased before the report; never on a pipe or a redirected stderr.
test_status_all_progress_line_only_on_terminal() {
  make_repos && gs install "$WORK" >/dev/null || return 1
  gs status --all > "$T/out" 2> "$T/err" || return 1
  assert_eq "$(cat "$T/err")" "" || return 1
  command -v expect >/dev/null || { echo "    (skipped terminal part: no expect)" >&2; return 0; }
  real=$(command -v git) && mkdir "$T/gitbin" &&
  { echo '#!/bin/sh'; echo 'case " $* " in *" rev-parse "*) sleep 1;; esac'
    echo "exec \"$real\" \"\$@\""; } > "$T/gitbin/git" && chmod +x "$T/gitbin/git" &&
  printf 'set timeout 60\nspawn -noecho {*}$argv\nexpect eof\n' > "$T/tty.exp" || return 1
  ( PATH="$T/gitbin:$PATH"; expect -f "$T/tty.exp" "$GS" status --all ) > "$T/tty.out" 2>&1
  out=$(cat "$T/tty.out")
  assert_contains "$out" "Checking hazards: 0/1" &&
  assert_contains "$out" "Checking hazards: 1/1" &&
  # erased (CR + clear-to-end) after the last redraw, before the repo line
  assert_contains "$(tr -d '\r' < "$T/tty.out" | sed 's/.*\[K//' | grep -c "$WORK")" 1
}
test_status_compact() {
  make_repos && gs install "$WORK" >/dev/null &&
  git clone -q "$T/remote.git" "$T/other" && gs install "$T/other" >/dev/null &&
  git clone -q "$T/remote.git" "$T/gone" && gs install "$T/gone" >/dev/null && rm -rf "$T/gone" &&
  push_commit main && git -C "$WORK" remote add dead "$T/nope.git" && quiet "$GS" sync --all &&
  # the notes above came from the sync; with ffCheckedOut on, checked-out branches are no hazard
  git config --global git-sync.ffCheckedOut true &&
  git clone -q "$T/remote.git" "$T/fresh" && gs install "$T/fresh" >/dev/null &&
  out=$(gs status --all) &&
  assert_contains "$out" "Notifications: disabled" &&
  assert_not_contains "$out" "  mode:" && assert_not_contains "$out" "last success" &&
  # result, time-ago, path in aligned columns; blockers win over notes on line 2
  assert_contains "$out" "blocked  < 1m ago       $WORK" &&
  assert_contains "$out" "
                        blocked by: fetch-failed:dead" &&
  assert_contains "$out" "ok       < 1m ago       $T/other" &&
  assert_contains "$out" "
                        note: main: skipped (checked out)" &&
  assert_contains "$out" "missing  < 1m ago       $T/gone" &&
  assert_contains "$out" "pending  never          $T/fresh" &&
  # header (3) + work (2) + other (2) + gone (1) + fresh (1)
  assert_eq "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" 9
}
test_status_time_ago() {
  make_repos && gs install "$WORK" >/dev/null && quiet "$GS" sync --all &&
  sf=$(sf_of "$WORK") &&
  for spec in "30|< 1m ago" "60|1 minute ago" "300|5 minutes ago" "3600|1 hour ago" \
              "82800|23 hours ago" "86400|1 day ago" "3456000|40 days ago"; do
    git config -f "$sf" status.lastRun "$(iso_ago "${spec%%|*}")" &&
    assert_contains "$(gs status --all)" "ok       $(printf '%-14s' "${spec#*|}") $WORK" || return 1
  done
}
test_sync_path_argument() {
  make_repos && gs install "$WORK" >/dev/null &&
  git clone -q "$T/remote.git" "$T/other" && gs install "$T/other" >/dev/null &&
  mkdir -p "$WORK/sub" && cd "$T" &&
  out=$(gs sync "$WORK/sub") && assert_eq "$out" "$WORK: ok" &&
  assert_file "$(sf_of "$WORK")" && assert_no_file "$(sf_of "$T/other")"
}
test_sync_path_unlisted_and_errors() {
  make_repos && cd "$T" &&
  gs sync "$WORK" >/dev/null 2>"$T/err" && assert_contains "$(cat "$T/err")" "git-sync install" &&
  assert_no_file "$(sf_of "$WORK")" &&
  mkdir "$T/plain" &&
  { gs sync "$T/plain" 2>"$T/err"; assert_eq $? 1; } &&
  assert_contains "$(cat "$T/err")" "not a git repository: $T/plain" &&
  { gs sync --all "$WORK" 2>/dev/null; assert_eq $? 2; } &&
  { gs sync "$WORK" "$WORK" 2>/dev/null; assert_eq $? 2; }
}
test_status_attention_first_default() {
  make_repos &&
  git clone -q "$T/remote.git" "$T/a" && gs install "$T/a" >/dev/null &&
  git clone -q "$T/remote.git" "$T/b" && gs install "$T/b" >/dev/null &&
  git clone -q "$T/remote.git" "$T/gone" && gs install "$T/gone" >/dev/null &&
  git clone -q "$T/remote.git" "$T/c" && gs install "$T/c" >/dev/null &&
  git -C "$T/c" remote add dead "$T/nope.git" && quiet "$GS" sync --all && rm -rf "$T/gone" &&
  # default: blocked, then error, then missing, then the rest in list order
  order=$(gs status --all | sed -En 's/^[a-z]+ +(< 1m ago|never) +(\/.*)$/\2/p' | tr '\n' ' ') &&
  assert_eq "$order" "$T/c $T/gone $T/a $T/b " &&
  # --list-order keeps the sync list order
  order=$(gs status --all --list-order | sed -En 's/^[a-z]+ +(< 1m ago|never) +(\/.*)$/\2/p' | tr '\n' ' ') &&
  assert_eq "$order" "$T/a $T/b $T/gone $T/c " &&
  out=$(gs status --all --verbose) && assert_eq "$(printf '%s\n' "$out" | sed -n '4p')" "$T/c" &&
  out=$(gs status --all -l -v) && assert_eq "$(printf '%s\n' "$out" | sed -n '4p')" "$T/a" &&
  { gs status --all --blocked-first 2>/dev/null; assert_eq $? 2; }
}
test_status_all_list_order_streams() {
  make_repos && gs install "$WORK" >/dev/null &&
  git clone -q "$T/remote.git" "$T/b" && gs install "$T/b" >/dev/null &&
  git clone -q "$T/remote.git" "$T/c" && gs install "$T/c" >/dev/null &&
  real=$(command -v git) && mkdir "$T/gitbin" &&
  { echo '#!/bin/sh'
    echo "case \" \$* \" in *\" $T/b \"*) n=0; while [ ! -e \"$T/go\" ] && [ \$n -lt 600 ]; do sleep 0.1; n=\$((n + 1)); done ;; esac"
    echo "exec \"$real\" \"\$@\""; } > "$T/gitbin/git" && chmod +x "$T/gitbin/git" &&
  gs status --all -l > "$T/plain" &&
  for v in "" -v; do
    rm -f "$T/go" "$T/out"
    PATH="$T/gitbin:$PATH" "$GS" status --all -l $v > "$T/out" &
    pid=$! n=0
    # the repo before the held one shows up while the held one is still checked
    while ! grep -q "$WORK" "$T/out" 2>/dev/null && [ $n -lt 300 ]; do sleep 0.1; n=$((n + 1)); done
    grep -q "$WORK" "$T/out" || { touch "$T/go"; kill "$pid" 2>/dev/null; return 1; }
    assert_not_contains "$(cat "$T/out")" "$T/b" || { touch "$T/go"; return 1; }
    touch "$T/go"; wait "$pid" || return 1
    # same bytes as a run that does not wait
    if [ -z "$v" ]; then assert_eq "$(cat "$T/out")" "$(cat "$T/plain")" || return 1; fi
  done
}
# A worker whose checks fail still publishes its result file, so `-l` and the
# progress line never wait on it.
test_status_all_hazards_worker_publishes_on_failure() {
  mkdir "$T/hz" && gs __hazards "$T/hz" 1 "$T/no such repo"
  assert_file "$T/hz/1" && assert_no_file "$T/hz/1.tmp"
}
# -l with -v prints the same bytes whether or not a repo's checks are slow.
test_status_all_list_order_verbose_same_bytes() {
  make_repos && gs install "$WORK" >/dev/null &&
  git clone -q "$T/remote.git" "$T/b" && gs install "$T/b" >/dev/null &&
  gs status --all -avl > "$T/plain" 2>"$T/err" || return 1
  real=$(command -v git) && mkdir "$T/gitbin" &&
  { echo '#!/bin/sh'
    echo "case \" \$* \" in *\" $T/b \"*) sleep 1 ;; esac"
    echo "exec \"$real\" \"\$@\""; } > "$T/gitbin/git" && chmod +x "$T/gitbin/git" &&
  PATH="$T/gitbin:$PATH" "$GS" status --all -avl > "$T/slow" 2>>"$T/err" || return 1
  assert_eq "$(cat "$T/slow")" "$(cat "$T/plain")" &&
  assert_contains "$(cat "$T/slow")" "  mode:" && assert_eq "$(cat "$T/err")" ""
}
# -l copes with paths holding spaces, colons and tabs, in both detail levels.
test_status_all_list_order_tricky_paths() {
  make_repos && d="$T/sp ace:colon	tab" && git clone -q "$T/remote.git" "$d" || return 1
  gs install "$WORK" >/dev/null && gs install "$d" >/dev/null || return 1
  for f in -al -avl; do
    gs status --all $f > "$T/o" 2>"$T/e" || return 1
    assert_contains "$(cat "$T/o")" "$d" && assert_contains "$(cat "$T/o")" "$WORK" &&
    assert_eq "$(cat "$T/e")" "" || return 1
  done
}
# On a terminal: no progress line with -l or for a single repo; an interrupt
# during `status --all` erases the line and removes the temp dir.
test_status_all_progress_interrupt_and_quiet_modes() {
  command -v expect >/dev/null || { echo "    (skipped: no expect)" >&2; return 0; }
  make_repos && gs install "$WORK" >/dev/null || return 1
  real=$(command -v git) && mkdir "$T/gitbin" "$T/tmp" &&
  { echo '#!/bin/sh'; echo 'case " $* " in *" rev-parse "*) sleep 1;; esac'
    echo "exec \"$real\" \"\$@\""; } > "$T/gitbin/git" && chmod +x "$T/gitbin/git" &&
  printf 'set timeout 60\nspawn -noecho {*}$argv\nexpect eof\n' > "$T/tty.exp" || return 1
  for a in "status --all -l" "status $WORK"; do
    ( PATH="$T/gitbin:$PATH"; expect -f "$T/tty.exp" "$GS" $a ) > "$T/tty.out" 2>&1
    assert_not_contains "$(cat "$T/tty.out")" "Checking hazards" || return 1
  done
  printf 'set timeout 60\nspawn -noecho {*}$argv\nexpect "Checking hazards"\nsleep 0.3\nsend "\\003"\nexpect eof\n' > "$T/int.exp"
  ( PATH="$T/gitbin:$PATH" TMPDIR="$T/tmp"; export TMPDIR; expect -f "$T/int.exp" "$GS" status --all ) > "$T/tty.out" 2>&1
  assert_contains "$(cat "$T/tty.out")" "Checking hazards: 0/1" &&
  assert_contains "$(tr -d '\n' < "$T/tty.out" | sed 's/.*Checking hazards: 0\/1//')" "$(printf '\r\033[K')" &&
  assert_eq "$(ls "$T/tmp")" ""
}
test_status_compact_tilde_and_bad_flag() {
  git init -q "$HOME/proj" && gs install "$HOME/proj" >/dev/null &&
  assert_contains "$(gs status --all)" "pending  never          ~/proj" &&
  { gs status --all --bogus 2>/dev/null; assert_eq $? 2; }
}
# --- local status ---
test_status_local_installed_ok() {
  make_repos "sp ace: x" && gs install "$WORK" >/dev/null && quiet "$GS" sync --all &&
  cd "$WORK" && out=$(gs status) &&
  assert_eq "$(printf '%s\n' "$out" | sed -n 1p)" "$WORK" &&
  assert_contains "$out" "  mode:          fast-forward" && assert_contains "$out" "  result:        ok" &&
  assert_contains "$out" "  last run:      20" && assert_contains "$out" "  last success:  20" &&
  assert_not_contains "$out" "Agent:" && assert_not_contains "$out" "Period:" &&
  assert_not_contains "$out" "watched root:" &&
  { gs status -v >/dev/null 2>&1; assert_eq $? 2; }
}
test_status_local_pending_and_path_arg() {
  make_repos && gs install "$WORK" >/dev/null && mkdir "$WORK/sub" && cd "$T" &&
  out=$(gs status "$WORK/sub") &&
  assert_contains "$out" "$WORK
  mode:          fast-forward
  result:        never
  last run:      never
  last success:  never" &&
  mkdir "$T/plain" &&
  { gs status "$T/plain" 2>"$T/err"; assert_eq $? 1; } &&
  assert_contains "$(cat "$T/err")" "not a git repository: $T/plain"
}
test_status_local_blocked_details() {
  make_repos && gs install "$WORK" >/dev/null && push_commit main &&
  git -C "$WORK" remote add dead "$T/nope.git" && quiet "$GS" sync --all &&
  cd "$WORK" && out=$(gs status) &&
  assert_contains "$out" "  result:        blocked" &&
  assert_contains "$out" "  blocker:       fetch-failed:dead" &&
  assert_contains "$out" "  note:          main: skipped (checked out)"
}
test_status_local_linked_worktree() {
  make_repos && gs install "$WORK" >/dev/null && git -C "$WORK" worktree add -q "$T/wt" -b wtb &&
  cd "$T/wt" && out=$(gs status) && assert_eq "$(printf '%s\n' "$out" | sed -n 1p)" "$WORK" &&
  assert_contains "$out" "  result:        never"
}
test_status_local_watched_root() {
  make_repos && mkdir "$T/p" && gs install -rw "$T/p" >/dev/null &&
  git clone -q "$T/remote.git" "$T/p/x" && quiet "$GS" sync --all &&
  cd "$T/p/x" && out=$(gs status) &&
  assert_eq "$(printf '%s\n' "$out" | sed -n 1p)" "$T/p/x" &&
  assert_contains "$out" "  watched root:  $T/p" && assert_contains "$out" "  note:          new"
}
test_status_local_not_installed() {
  make_repos && cd "$WORK" && out=$(gs status) &&
  assert_eq "$out" "$(printf '%s\nnot installed (run '"'git-sync install'"')' "$WORK")"
}
test_status_local_pending_watch_install() {
  make_repos && touch "$T/loaded" && mkdir "$T/p" && gs install -rw "$T/p" >/dev/null &&
  git clone -q "$T/remote.git" "$T/p/x" && cd "$T/p/x" && out=$(gs status) &&
  assert_eq "$out" "$(printf '%s\nwatched (%s), not installed yet: the next '"'sync --all'"' installs it' "$T/p/x" "$T/p")"
}
test_status_local_excluded() {
  make_repos && mkdir "$T/p" && gs install -rw "$T/p" >/dev/null &&
  git clone -q "$T/remote.git" "$T/p/x" && gs install "$T/p/x" >/dev/null &&
  gs uninstall "$T/p/x" >/dev/null && cd "$T/p/x" && out=$(gs status) &&
  assert_eq "$out" "$(printf '%s\nexcluded from watched root %s (run '"'git-sync install'"' to add it back)' "$T/p/x" "$T/p")" &&
  gs uninstall -w "$T/p" >/dev/null && out=$(gs status) &&
  assert_eq "$out" "$(printf '%s\nnot installed (run '"'git-sync install'"')' "$T/p/x")"
}
test_status_local_outside_repo_and_flags() {
  mkdir "$T/plain" && cd "$T/plain" &&
  { gs status 2>"$T/err"; assert_eq $? 2; } &&
  assert_contains "$(cat "$T/err")" "not in a git repository; use 'git-sync status --all'" &&
  make_repos && cd "$WORK" &&
  { gs status --all "$WORK" 2>/dev/null; assert_eq $? 2; } &&
  { gs status -l 2>/dev/null; assert_eq $? 2; } &&
  { gs status "$WORK" "$WORK" 2>/dev/null; assert_eq $? 2; } &&
  { gs status -v 2>/dev/null; assert_eq $? 2; } && { gs status --verbose 2>/dev/null; assert_eq $? 2; }
}
test_status_local_exit_zero_and_home_not_created() {
  make_repos && rm -rf "$GIT_SYNC_HOME" && cd "$WORK" &&
  out=$(gs status) && assert_contains "$out" "not installed" &&
  assert_no_file "$GIT_SYNC_HOME" && gs status --all >/dev/null && assert_no_file "$GIT_SYNC_HOME"
}
# --- hazards (local report) ---
# hz_setup [name]: installed fast-forward repo; cwd inside it. sync.ffCheckedOut is
# true so a checked-out branch alone is no hazard; worktree tests set it as needed.
hz_setup() { make_repos "$@" && gs install "$WORK" >/dev/null && cd "$WORK" && git config git-sync.ffCheckedOut true; }
test_hazards_clean_has_no_section() {
  hz_setup "sp ace: x" && out=$(gs status) && assert_not_contains "$out" "hazards"
}
test_hazards_missing_from_config_and_origin_head() {
  hz_setup && git config git-sync.branches "main nope" && out=$(gs status) &&
  assert_contains "$out" "hazards:
    nope:missing: no local branch" &&
  git config --unset git-sync.branches && git checkout -q develop && git branch -q -D main &&
  out=$(gs status) && assert_contains "$out" "    main:missing: no local branch" &&
  assert_not_contains "$out" "main:no-upstream" && assert_not_contains "$out" "main:ahead"
}
test_hazards_no_upstream_unset_and_gone() {
  hz_setup "w: 1" && git config git-sync.branches "develop" && git branch -q --unset-upstream develop &&
  out=$(gs status) && assert_contains "$out" "    develop:no-upstream: no upstream" &&
  git branch -q -u origin/develop develop && assert_not_contains "$(gs status)" "hazards" &&
  git -C "$T/remote.git" branch -q -D develop && git fetch -q -p &&
  out=$(gs status) && assert_contains "$out" "    develop:no-upstream: upstream origin/develop gone" &&
  git branch -q -u origin/main develop && out=$(gs status) && assert_not_contains "$out" "no-upstream"
}
test_hazards_ahead_and_diverged() {
  hz_setup && git config git-sync.branches "develop" &&
  git checkout -q develop && git commit -q --allow-empty -m l1 && git commit -q --allow-empty -m l2 &&
  out=$(gs status) && assert_contains "$out" "    develop:ahead: ahead 2" &&
  push_commit develop && git fetch -q && out=$(gs status) &&
  assert_contains "$out" "    develop:ahead: ahead 2" &&
  git reset -q --hard origin/develop && assert_not_contains "$(gs status)" "hazards"
}
test_hazards_repo_no_branch() {
  hz_setup && git remote set-head origin -d >/dev/null && git checkout -q -b other &&
  git branch -q -D main develop && out=$(gs status) &&
  assert_contains "$out" "    repo:no-branch: no branch selected to fast-forward"
}
test_hazards_other_modes_none() {
  hz_setup && git checkout -q develop && git branch -q -D main &&
  assert_contains "$(gs status)" "main:missing" &&
  git config git-sync.mode maintain-only && assert_not_contains "$(gs status)" "hazards" &&
  git config git-sync.mode maintain-and-fetch && assert_not_contains "$(gs status)" "hazards"
}
test_hazards_missing_repo_none() {
  make_repos && gs install "$WORK" >/dev/null && git -C "$WORK" config git-sync.branches nope &&
  mv "$WORK" "$T/moved" && cd "$T" && out=$(gs status --all -v) &&
  assert_contains "$out" "result:        missing" && assert_not_contains "$out" "hazards"
}
test_hazards_not_listed_none() {
  make_repos && git -C "$WORK" config git-sync.branches nope && cd "$WORK" &&
  assert_not_contains "$(gs status)" "hazards"
}
test_hazards_pending_path_arg_and_read_only() {
  make_repos "w: 1" && gs install "$WORK" >/dev/null && mkdir "$WORK/sub" && git -C "$WORK" config git-sync.ffCheckedOut true &&
  git -C "$WORK" remote set-head origin -d >/dev/null && git -C "$WORK" checkout -q develop &&
  git -C "$WORK" branch -q -D main && git -C "$WORK" config git-sync.branches "nope" &&
  mv "$T/remote.git" "$T/remote.moved" && cd "$T" &&
  out=$(gs status "$WORK/sub") && rc=$? && assert_eq "$rc" 0 &&
  assert_contains "$out" "  result:        never" &&
  assert_contains "$out" "    nope:missing: no local branch" &&
  git -C "$WORK" config --unset git-sync.branches &&
  gs status "$WORK" >/dev/null && assert_eq "$(find "$GIT_SYNC_HOME/status" -type f | wc -l | tr -d ' ')" 0 &&
  assert_eq "$(git -C "$WORK" symbolic-ref -q refs/remotes/origin/HEAD || echo unset)" unset &&
  assert_not_contains "$(gs status "$WORK")" "hazards"
}
test_hazards_next_to_blocker_and_note_before_warnings() {
  hz_setup && git remote add dead "$T/nope.git" && git config git-sync.branches "main develop" &&
  git checkout -q develop && git commit -q --allow-empty -m l1 && push_commit main && quiet "$GS" sync --all &&
  out=$(gs status) && assert_contains "$out" "  blocker:       fetch-failed:dead" &&
  assert_contains "$out" "  note:          develop: ahead 1 (not pushed)" &&
  assert_contains "$out" "    develop:ahead: ahead 1" &&
  git push -q origin develop && out=$(gs status) && assert_not_contains "$out" "develop:ahead" &&
  assert_contains "$out" "  blocker:       fetch-failed:dead" &&
  git config git-sync.branches nope && out=$(gs status) &&
  assert_eq "$(printf '%s\n' "$out" | tail -n 2)" "    nope:missing: no local branch
agent not loaded"
}
# hza_clone NAME: another clone of the remote in $T/NAME (develop tracked).
hza_clone() {
  git clone -q "$T/remote.git" "$T/$1" && git -C "$T/$1" branch -q --track develop origin/develop && git -C "$T/$1" config git-sync.ffCheckedOut true
}
# hza_ahead NAME: select develop and give it a local commit (hazard develop:ahead).
hza_ahead() {
  git -C "$T/$1" config git-sync.branches develop && git -C "$T/$1" checkout -q develop &&
  git -C "$T/$1" commit -q --allow-empty -m l1
}
test_hazards_all_compact_line_and_clean_repo() {
  make_repos && git config --global git-sync.ffCheckedOut true && hza_clone b && gs install "$WORK" >/dev/null && gs install "$T/b" >/dev/null && hza_ahead b &&
  out=$(gs status -a) &&
  assert_contains "$out" "                        hazards: develop:ahead" &&
  assert_eq "$(printf '%s\n' "$out" | grep -c 'hazards:')" 1 &&
  assert_eq "$(printf '%s\n' "$out" | grep -A1 "$WORK" | grep -c hazards)" 0
}
# Linux has no sysctl hw.ncpu: the parallel hazard checks must not depend on it.
test_hazards_all_without_sysctl_hw_ncpu() {
  make_repos && git config --global git-sync.ffCheckedOut true && hza_clone b && gs install "$WORK" >/dev/null && gs install "$T/b" >/dev/null && hza_ahead b &&
  mkdir "$T/nosysctl" && printf '#!/bin/sh\nexit 1\n' >"$T/nosysctl/sysctl" && chmod +x "$T/nosysctl/sysctl" &&
  out=$(PATH="$T/nosysctl:$PATH" gs status -a 2>&1) &&
  assert_contains "$out" "                        hazards: develop:ahead" &&
  assert_not_contains "$out" "xargs"
}
test_hazards_all_compact_keys_after_blocker() {
  make_repos && git config --global git-sync.ffCheckedOut true && gs install "$WORK" >/dev/null && git -C "$WORK" remote add dead "$T/nope.git" &&
  git -C "$WORK" config git-sync.branches "develop nope" && git -C "$WORK" checkout -q develop &&
  git -C "$WORK" commit -q --allow-empty -m l1 && quiet "$GS" sync --all &&
  out=$(gs status -a) &&
  assert_contains "$out" "                        blocked by: fetch-failed:dead
                        hazards: develop:ahead, nope:missing"
}
test_hazards_all_note_and_hazards_both() {
  make_repos && git config --global git-sync.ffCheckedOut true && gs install "$WORK" >/dev/null && git -C "$WORK" config git-sync.branches "main develop" &&
  git -C "$WORK" checkout -q develop && git -C "$WORK" commit -q --allow-empty -m l1 && push_commit main &&
  quiet "$GS" sync --all && out=$(gs status -a) &&
  assert_contains "$out" "                        note: develop: ahead 1 (not pushed)
                        hazards: develop:ahead"
}
test_hazards_all_verbose_details() {
  make_repos && git config --global git-sync.ffCheckedOut true && hza_clone b && gs install "$WORK" >/dev/null && gs install "$T/b" >/dev/null && hza_ahead b &&
  git -C "$T/b" config git-sync.branches "develop nope" &&
  out=$(gs status -av) && assert_contains "$out" "  hazards:
    develop:ahead: ahead 1
    nope:missing: no local branch" &&
  assert_eq "$(printf '%s\n' "$out" | grep -c 'hazards:')" 1
}
test_hazards_all_sort_order_and_list_order() {
  make_repos a && git config --global git-sync.ffCheckedOut true && hza_clone b && hza_clone c && hza_clone d && hza_clone e &&
  git -C "$T/d" remote add dead "$T/nope.git" &&
  gs install "$T/a" >/dev/null && gs install "$T/b" >/dev/null && gs install "$T/d" >/dev/null && quiet "$GS" sync --all &&
  gs install "$T/c" >/dev/null && gs install "$T/e" >/dev/null && hza_ahead b && hza_ahead c &&
  git -C "$T/b" config git-sync.branches "develop nope" && git -C "$T/c" config git-sync.branches "develop nope" &&
  out=$(gs status -a | grep -E '^(blocked|ok|pending)' | sed 's|.*/||' | tr '\n' ' ') &&
  assert_eq "$out" "d b c a e " &&
  out=$(gs status -al | grep -E '^(blocked|ok|pending)' | sed 's|.*/||' | tr '\n' ' ') &&
  assert_eq "$out" "a b d c e "
}
test_hazards_all_sort_ignores_checked_out_and_ahead() {
  make_repos a && git clone -q "$T/remote.git" "$T/b" && git clone -q "$T/remote.git" "$T/c" && git clone -q "$T/remote.git" "$T/d" &&
  git -C "$T/b" branch -q --unset-upstream && git -C "$T/c" config git-sync.ffCheckedOut true &&
  git -C "$T/c" commit -q --allow-empty -m l1 &&
  gs install "$T/b" >/dev/null && gs install "$T/c" >/dev/null && gs install "$T/d" >/dev/null && gs install "$T/a" >/dev/null &&
  out=$(gs status -a) &&
  assert_contains "$out" "hazards: main:checked-out" && assert_contains "$out" "hazards: main:ahead" && assert_contains "$out" "main:no-upstream" &&
  out=$(printf '%s\n' "$out" | grep -E '^(blocked|ok|pending)' | sed 's|.*/||' | tr '\n' ' ') &&
  assert_eq "$out" "b c d a "
}
# Each git process costs milliseconds to start and a repo's hazards take a dozen,
# so status --all checks repos in parallel. A git shim on PATH makes each
# `worktree list` wait (up to 10s) for a second one to start: they meet only if
# two repos are checked at once.
test_hazards_all_checked_in_parallel() {
  make_repos a && git config --global git-sync.ffCheckedOut true && hza_clone b &&
  gs install "$T/a" >/dev/null && gs install "$T/b" >/dev/null && mkdir "$T/shim" "$T/wl" &&
  cat > "$T/shim/git" <<EOF &&
#!/bin/sh
case " \$* " in
  *" worktree list "*)
    : > "$T/wl/\$\$"; i=0
    while [ \$i -lt 100 ] && [ \$(ls "$T/wl" | wc -l) -lt 2 ]; do sleep 0.1; i=\$((i + 1)); done
    [ \$i -lt 100 ] && : > "$T/met"
    sleep 0.2; rm -f "$T/wl/\$\$" ;;
esac
exec $(command -v git) "\$@"
EOF
  chmod +x "$T/shim/git" && PATH="$T/shim:$PATH" gs status -a >/dev/null && assert_file "$T/met"
}
test_hazards_help_mentions() {
  assert_contains "$("$GS" status --help)" "hazards"
}
# --- hazards: worktree kinds ---
test_hazards_checked_out_vs_ffcheckedout() {
  hz_setup "w: 1" && git config git-sync.ffCheckedOut false && out=$(gs status) && assert_contains "$out" "    main:checked-out: checked out in $WORK" &&
  echo y > f.txt && git add f.txt && git commit -q -m t &&
  echo z >> f.txt && out=$(gs status) && assert_not_contains "$out" "main:dirty" &&
  git config git-sync.ffCheckedOut true && out=$(gs status) &&
  assert_contains "$out" "    main:dirty: 1 tracked files changed in $WORK" && assert_not_contains "$out" "checked-out"
}
test_hazards_clean_worktree_ffcheckedout_true_none() {
  hz_setup && assert_not_contains "$(gs status)" "hazards:" &&
  echo u > untracked.txt && assert_not_contains "$(gs status)" "hazards:"
}
test_hazards_in_progress_merge_and_ffcheckedout_false() {
  hz_setup && git checkout -q -b side &&
  echo a > m.txt && git add m.txt && git commit -q -m a && git checkout -q main &&
  echo b > m.txt && git add m.txt && git commit -q -m b && { git merge side >/dev/null 2>&1; true; } &&
  out=$(gs status) && assert_contains "$out" "    main:in-progress: MERGE_HEAD in $WORK" &&
  git config git-sync.ffCheckedOut false && out=$(gs status) &&
  assert_contains "$out" "main:checked-out" && assert_not_contains "$out" "in-progress" && assert_not_contains "$out" "main:dirty"
}
test_hazards_linked_worktree_and_rebase_and_several() {
  hz_setup && git config git-sync.branches "develop" && git config git-sync.ffCheckedOut false &&
  git worktree add -q "$T/lw: 2" develop && out=$(gs status) &&
  assert_contains "$out" "    develop:checked-out: checked out in $(cd "$T/lw: 2" && pwd -P)" &&
  git worktree remove --force "$T/lw: 2" && git worktree add -q --detach "$T/lw: 3" develop &&
  mkdir -p "$(git -C "$T/lw: 3" rev-parse --git-path rebase-merge)" &&
  echo refs/heads/develop > "$(git -C "$T/lw: 3" rev-parse --git-path rebase-merge/head-name)" &&
  out=$(gs status) && assert_contains "$out" "    develop:in-progress: branch is being rebased/bisected"
}
test_hazards_checked_out_and_ahead_together() {
  hz_setup && git config git-sync.ffCheckedOut false && git commit -q --allow-empty -m l1 && out=$(gs status) &&
  assert_contains "$out" "    main:checked-out: checked out in $WORK" && assert_contains "$out" "    main:ahead: ahead 1"
}
test_hazards_status_does_not_touch_index() {
  hz_setup && echo y > f.txt && git add f.txt && git commit -q -m t && touch -t 202001010000 f.txt &&
  before=$(shasum .git/index) && gs status >/dev/null && gs status -a >/dev/null && gs status -av >/dev/null &&
  assert_eq "$(shasum .git/index)" "$before"
}
test_hazards_all_worktree_path_with_tab() {
  hz_setup && git config git-sync.branches develop && git config git-sync.ffCheckedOut false &&
  tw="$T/lw$(printf '\t')x" && git worktree add -q "$tw" develop && tw=$(cd "$tw" && pwd -P) &&
  out=$(gs status -av) && assert_contains "$out" "    develop:checked-out: checked out in $tw" &&
  assert_eq "$(printf '%s\n' "$out" | grep -c "^$WORK\$")" 1 &&
  out=$(gs status -a) && assert_contains "$out" "hazards: develop:checked-out" && assert_contains "$out" "$WORK"
}
test_hazards_none_for_excluded_and_pending_watch() {
  make_repos && R="$T/ro ot" && mkdir "$R" && gs install -rw "$R" >/dev/null &&
  git clone -q "$T/remote.git" "$R/pend" && git clone -q "$T/remote.git" "$R/exc" &&
  for r in pend exc; do git -C "$R/$r" config git-sync.branches nope; done &&
  gs install "$R/exc" >/dev/null && gs uninstall "$R/exc" >/dev/null &&
  assert_not_contains "$(gs status "$R/pend")" "hazards" && assert_not_contains "$(gs status "$R/exc")" "hazards"
}
test_hazards_read_only_keeps_status_file() {
  hz_setup && git config git-sync.branches "develop nope" && quiet "$GS" sync --all && sf=$(sf_of "$WORK") &&
  c=$(cat "$sf") && touch -r "$sf" "$T/mref" && sleep 1 &&
  gs status >/dev/null && gs status -a >/dev/null && gs status -av >/dev/null &&
  assert_eq "$(cat "$sf")" "$c" && { [ ! "$sf" -nt "$T/mref" ] || fail "status file rewritten"; }
}
test_hazards_no_ahead_without_upstream() {
  hz_setup "w: 1" && git config git-sync.branches develop && git checkout -q develop &&
  git commit -q --allow-empty -m l1 && git branch -q --unset-upstream develop && out=$(gs status) &&
  assert_contains "$out" "develop:no-upstream" && assert_not_contains "$out" "develop:ahead"
}
test_backslashes_in_paths_and_values_print_verbatim() {
  # dash's echo expands \n, \t, \c: output of arbitrary data must not go through it
  make_repos 'w\nx\ty' && out=$(gs install "$WORK") &&
  assert_eq "$out" "Installed: $WORK" &&
  out=$(gs status "$WORK" | head -n 1) && assert_eq "$out" "$WORK" &&
  out=$(gs uninstall "$WORK") && assert_eq "$out" "Uninstalled: $WORK"
}
test_status_local_states_full_paths_with_spaces_and_colons() {
  make_repos && touch "$T/loaded" && R="$T/ro ot: a" && mkdir "$R" && gs install -rw "$R" >/dev/null &&
  git clone -q "$T/remote.git" "$R/pend: 1" && git clone -q "$T/remote.git" "$R/exc: 2" &&
  gs install "$R/exc: 2" >/dev/null && gs uninstall "$R/exc: 2" >/dev/null &&
  out=$(gs status "$R/pend: 1") &&
  assert_eq "$out" "$(printf '%s\nwatched (%s), not installed yet: the next '"'sync --all'"' installs it' "$R/pend: 1" "$R")" &&
  out=$(gs status "$R/exc: 2") &&
  assert_eq "$out" "$(printf '%s\nexcluded from watched root %s (run '"'git-sync install'"' to add it back)' "$R/exc: 2" "$R")" &&
  git clone -q "$T/remote.git" "$T/lo ne: 3" &&
  assert_eq "$(gs status "$T/lo ne: 3")" "$(printf '%s\nnot installed (run '"'git-sync install'"')' "$T/lo ne: 3")" &&
  gs install "$R/exc: 2" >/dev/null && quiet "$GS" sync --all &&
  out=$(gs status "$R/exc: 2") && assert_contains "$out" "  watched root:  $R"
}
test_status_local_excluded_beats_pending_watch_install() {
  make_repos && mkdir "$T/p" && gs install -rw "$T/p" >/dev/null &&
  git clone -q "$T/remote.git" "$T/p/x" &&
  assert_contains "$(gs status "$T/p/x")" "watched ($T/p), not installed yet" &&
  gs install "$T/p/x" >/dev/null && gs uninstall "$T/p/x" >/dev/null &&
  out=$(gs status "$T/p/x") && assert_contains "$out" "excluded from watched root" &&
  assert_not_contains "$out" "not installed yet"
}
test_status_local_listed_beats_excluded() {
  make_repos && mkdir "$T/p" && gs install -rw "$T/p" >/dev/null &&
  git clone -q "$T/remote.git" "$T/p/x" && gs install "$T/p/x" >/dev/null &&
  out=$(gs status "$T/p/x") && assert_contains "$out" "  result:        never" &&
  assert_not_contains "$out" "excluded"
}
test_status_local_warnings() {
  make_repos && mkdir "$T/p" && gs install "$WORK" >/dev/null &&
  gs install -rw "$T/p" >/dev/null && git clone -q "$T/remote.git" "$T/p/x" &&
  git clone -q "$T/remote.git" "$T/n" || return 1
  # agent not loaded: listed and pending watch install
  assert_contains "$(gs status "$WORK")" "agent not loaded" &&
  assert_contains "$(gs status "$T/p/x")" "agent not loaded" &&
  assert_not_contains "$(gs status "$T/n")" "agent not loaded" || return 1
  # excluded: no warnings
  gs install "$T/p/x" >/dev/null && gs uninstall "$T/p/x" >/dev/null &&
  assert_contains "$(gs status "$T/p/x")" "excluded" &&
  assert_not_contains "$(gs status "$T/p/x")" "agent not loaded" || return 1
  # agent loaded, no streak: no warning
  touch "$T/loaded" &&
  assert_not_contains "$(gs status "$WORK")" "agent not loaded" &&
  assert_not_contains "$(gs status "$WORK")" "offline:" || return 1
  # streak without lastSkip, then with
  git config -f "$GIT_SYNC_HOME/state" offline.since 2000-01-01T00:00:00+0000 || return 1
  assert_contains "$(gs status "$WORK")" "offline: skipped since 2000-01-01T00:00:00+0000 (last 2000-01-01T00:00:00+0000)" &&
  assert_not_contains "$(gs status "$T/p/x")" "offline:" &&
  assert_not_contains "$(gs status "$T/n")" "offline:" || return 1
  git config -f "$GIT_SYNC_HOME/state" offline.lastSkip 2000-01-02T00:00:00+0000 || return 1
  assert_contains "$(gs status "$WORK")" "offline: skipped since 2000-01-01T00:00:00+0000 (last 2000-01-02T00:00:00+0000)" || return 1
  # pending watch install shows both
  rm "$T/loaded" && git clone -q "$T/remote.git" "$T/p/y" && out=$(gs status "$T/p/y") &&
  assert_contains "$out" "not installed yet" && assert_contains "$out" "agent not loaded" &&
  assert_contains "$out" "offline: skipped since" &&
  assert_contains "$(gs status --all)" "Agent:         not loaded" &&
  assert_not_contains "$(gs status --all)" "offline: skipped"
}
test_status_no_repos() {
  out=$(gs status --all) && assert_contains "$out" "No repos."
}

ncalls() { cat "$T/notify.calls" 2>/dev/null; }

test_notifications_command() {
  assert_eq "$(gs notifications)" disabled &&
  gs notifications enable >/dev/null && assert_eq "$(gs notifications)" "enabled (blocked update)" &&
  gs config --global notify.events "finished blocked" && assert_eq "$(gs notifications)" "enabled (finished blocked)" &&
  { gs config --global notify.events "start finished" 2>/dev/null; [ $? -ne 0 ]; } &&
  gs notifications disable >/dev/null && assert_eq "$(gs notifications)" disabled &&
  { gs notifications maybe 2>/dev/null; assert_eq $? 2; }
}
test_notify_only_in_job_and_enabled() {
  make_repos && gs install "$WORK" >/dev/null && git -C "$WORK" remote add dead "$T/nope.git" &&
  quiet "$GS" sync --all --job && assert_eq "$(ncalls)" "" &&
  gs notifications enable >/dev/null && quiet "$GS" sync --all && assert_eq "$(ncalls)" "" &&
  git -C "$WORK" remote add dead2 "$T/nope2.git" &&
  quiet "$GS" sync --all --job && assert_contains "$(ncalls)" "git-sync: work|fetch-failed:dead2"
}
test_notify_linux_send() {
  gs notifications enable >/dev/null && make_repos && gs install "$WORK" >/dev/null &&
  git -C "$WORK" remote add dead "$T/nope.git" && mkdir "$T/nsbin" &&
  printf '#!/bin/sh\nprintf "%%s|%%s\\n" "$1" "$2" >> "%s/ns.calls"\n' "$T" > "$T/nsbin/notify-send" &&
  chmod +x "$T/nsbin/notify-send" &&
  ( unset GIT_SYNC_NOTIFY_CMD; export GIT_SYNC_OS=Linux; PATH="$T/nsbin:$PATH"; quiet "$GS" sync --all --job ) &&
  assert_eq "$(cat "$T/ns.calls")" "git-sync: work|fetch-failed:dead" &&
  assert_eq "$(ncalls)" ""
}
test_notify_unknown_os_uses_no_notifier() {
  gs notifications enable >/dev/null && make_repos && gs install "$WORK" >/dev/null &&
  git -C "$WORK" remote add dead "$T/nope.git" && mkdir "$T/nsbin" &&
  printf '#!/bin/sh\necho called >> "%s/ns.calls"\n' "$T" > "$T/nsbin/osascript" &&
  cp "$T/nsbin/osascript" "$T/nsbin/notify-send" && chmod +x "$T/nsbin/osascript" "$T/nsbin/notify-send" &&
  ( unset GIT_SYNC_NOTIFY_CMD; export GIT_SYNC_OS=FreeBSD; PATH="$T/nsbin:$PATH"; quiet "$GS" sync --all --job ) &&
  assert_no_file "$T/ns.calls"
}
test_notify_linux_missing_send() {
  ! command -v notify-send >/dev/null 2>&1 || return 0 # a real notify-send would answer
  gs notifications enable >/dev/null && make_repos && gs install "$WORK" >/dev/null &&
  git -C "$WORK" remote add dead "$T/nope.git" &&
  ( unset GIT_SYNC_NOTIFY_CMD; export GIT_SYNC_OS=Linux; quiet "$GS" sync --all --job; echo $? > "$T/rc" ) &&
  assert_eq "$(cat "$T/rc")" "$(quiet "$GS" sync --all --job; echo $?)" &&
  assert_contains "$(cat "$GIT_SYNC_HOME/git-sync.log" 2>/dev/null)" "notification failed"
}
test_notify_blocked_dedupe() {
  gs notifications enable >/dev/null && make_repos && gs install "$WORK" >/dev/null &&
  git -C "$WORK" remote add dead "$T/nope.git" &&
  quiet "$GS" sync --all --job && quiet "$GS" sync --all --job &&
  assert_eq "$(ncalls | wc -l | tr -d ' ')" 1 &&
  git -C "$WORK" remote add dead2 "$T/nope2.git" && quiet "$GS" sync --all --job &&
  assert_eq "$(ncalls | tail -1)" "git-sync: work|fetch-failed:dead2"
}
test_notify_finished_summary() {
  gs notifications enable >/dev/null && gs config --global notify.events finished &&
  make_repos && gs install "$WORK" >/dev/null && gs sync --all --job >/dev/null 2>&1 &&
  assert_eq "$(ncalls)" "git-sync|1 repos: 1 ok, 0 blocked, 0 failed"
}
test_notify_one_per_run_combined() {
  gs notifications enable >/dev/null && gs config --global notify.events "blocked finished" &&
  make_repos && gs install "$WORK" >/dev/null && git -C "$WORK" remote add dead "$T/nope.git" &&
  git clone -q "$T/remote.git" "$T/other" && gs install "$T/other" >/dev/null &&
  git -C "$T/other" remote add dead "$T/nope.git" &&
  quiet "$GS" sync --all --job &&
  assert_eq "$(ncalls)" "git-sync: 2 repos newly blocked|other: fetch-failed:dead; work: fetch-failed:dead — 2 repos: 0 ok, 2 blocked, 0 failed" &&
  # next run: nothing new, only the summary
  quiet "$GS" sync --all --job &&
  assert_eq "$(ncalls | wc -l | tr -d ' ')" 2 &&
  assert_eq "$(ncalls | tail -1)" "git-sync|2 repos: 0 ok, 2 blocked, 0 failed"
}
test_notify_legacy_start_ignored() {
  gs notifications enable >/dev/null &&
  git config -f "$GIT_SYNC_HOME/config" notify.events "start blocked" &&
  make_repos && gs install "$WORK" >/dev/null && git -C "$WORK" remote add dead "$T/nope.git" &&
  quiet "$GS" sync --all --job &&
  assert_eq "$(ncalls)" "git-sync: work|fetch-failed:dead"
}
test_job_mode_quiet_stdout() {
  make_repos && gs install "$WORK" >/dev/null &&
  out=$(gs sync --all --job 2>/dev/null) && assert_eq "$out" ""
}
test_install_recursive_depth1() {
  make_repos && mkdir -p "$T/projects/plain" "$T/projects/deep/inner" &&
  git clone -q "$T/remote.git" "$T/projects/a" && git clone -q "$T/remote.git" "$T/projects/b c" &&
  git clone -q "$T/remote.git" "$T/projects/deep/inner/x" &&
  gs install "$T/projects/a" >/dev/null &&
  out=$(gs install -r "$T/projects") &&
  assert_contains "$out" "Already installed: $T/projects/a" &&
  assert_contains "$out" "Installed: $T/projects/b c" &&
  assert_contains "$out" "1 installed, 1 already installed, 0 failed" &&
  assert_eq "$(gs list | wc -l | tr -d ' ')" 2 &&
  assert_not_contains "$(gs list)" "inner"
}
test_install_recursive_dash_dir_name() {
  make_repos && mkdir -p "$T/w" && cd "$T/w" && mkdir -- "-d" &&
  git clone -q -- "$T/remote.git" "-d/my repo" &&
  out=$(gs install -r -- -d) &&
  assert_contains "$out" "1 installed, 0 already installed, 0 failed" &&
  assert_contains "$(gs list)" "$T/w/-d/my repo" &&
  out=$(gs uninstall -r -- -d) &&
  assert_not_contains "$(gs list)" "my repo"
}
test_install_recursive_skips_linked_worktree_dup() {
  make_repos && mkdir "$T/projects" &&
  git clone -q "$T/remote.git" "$T/projects/a" &&
  git -C "$T/projects/a" worktree add -q "$T/projects/a-wt" -b feature &&
  out=$(gs install -r "$T/projects" 2>/dev/null) &&
  assert_contains "$out" "1 installed, 1 already installed, 0 failed" &&
  assert_eq "$(git config -f "$GIT_SYNC_HOME/config" --get-all sync.repo)" "$T/projects/a"
}
test_install_recursive_no_repos_and_bad_dir() {
  mkdir "$T/empty" &&
  { gs install -r "$T/empty" 2>"$T/err"; assert_eq $? 1; } &&
  assert_contains "$(cat "$T/err")" "no git repositories found in $T/empty" &&
  { gs install -r "$T/nope" 2>"$T/err"; assert_eq $? 1; } &&
  assert_contains "$(cat "$T/err")" "not a directory: $T/nope" &&
  { gs install -r 2>/dev/null; assert_eq $? 2; }
}
roots() { git config -f "$GIT_SYNC_HOME/config" --get-all sync.root; }
excludes() { git config -f "$GIT_SYNC_HOME/config" --get-all sync.exclude; }
test_watch_install_adds_root() {
  make_repos && mkdir "$T/pro: jects" &&
  git clone -q "$T/remote.git" "$T/pro: jects/a" &&
  out=$(gs install -rw "$T/pro: jects") &&
  assert_contains "$out" "Installed: $T/pro: jects/a" &&
  assert_contains "$out" "Watching: $T/pro: jects" &&
  assert_eq "$(roots)" "$T/pro: jects" &&
  assert_eq "$(gs config sync.root)" "$T/pro: jects"
}
test_install_flag_forms() {
  make_repos && mkdir "$T/p" "$T/q" "$T/r" "$T/s" &&
  git clone -q "$T/remote.git" "$T/p/a" && git clone -q "$T/remote.git" "$T/q/a" &&
  git clone -q "$T/remote.git" "$T/r/a" && git clone -q "$T/remote.git" "$T/s/a" &&
  out=$(gs install --root "$T/p") && assert_contains "$out" "Installed: $T/p/a" &&
  assert_eq "$(roots)" "" &&
  out=$(gs install -w "$T/q") &&
  assert_contains "$out" "Watching: $T/q" &&
  assert_contains "$out" "Its repos are installed at the next 'git-sync sync --all'." &&
  assert_not_contains "$out" "Installed:" &&
  assert_not_contains "$(gs list)" "$T/q/a" &&
  out=$(gs install --watch "$T/q") && assert_contains "$out" "Already watched: $T/q" &&
  assert_contains "$out" "next 'git-sync sync --all'" &&
  gs sync --all >/dev/null 2>&1; assert_contains "$(gs list)" "$T/q/a" &&
  out=$(gs install -wr "$T/r") && assert_contains "$out" "Installed: $T/r/a" &&
  assert_contains "$out" "Watching: $T/r" && assert_not_contains "$out" "next 'git-sync sync" &&
  out=$(gs install "$T/s" -r -w) && assert_contains "$out" "Installed: $T/s/a" &&
  assert_contains "$out" "Watching: $T/s" &&
  assert_eq "$(roots)" "$(printf '%s\n%s\n%s' "$T/q" "$T/r" "$T/s")"
}
test_install_flags_need_dir() {
  { gs install -w 2>"$T/err"; assert_eq $? 2; } &&
  assert_contains "$(cat "$T/err")" "git-sync install: <dir> is required with --root/--watch" &&
  { gs install -rw 2>/dev/null; assert_eq $? 2; } &&
  { gs install --watch 2>/dev/null; assert_eq $? 2; } &&
  assert_eq "$(roots)" ""
}
test_list_watched_flag() {
  mkdir "$T/p: q" && gs install -w "$T/p: q" >/dev/null &&
  assert_eq "$(gs list --watched)" "$T/p: q" &&
  assert_eq "$(gs list -w)" "$T/p: q" &&
  { gs list --watch 2>"$T/err"; assert_eq $? 2; } &&
  assert_contains "$(cat "$T/err")" "git-sync list: unknown option: --watch"
}
test_watch_empty_folder_and_already_watched() {
  mkdir "$T/empty" && ln -s "$T/empty" "$T/link" &&
  out=$(gs install -rw "$T/empty") &&
  assert_contains "$out" "Watching: $T/empty" &&
  make_repos && git clone -q "$T/remote.git" "$T/empty/new" &&
  out=$(cd "$T" && gs install -rw link/) &&
  assert_contains "$out" "Installed: $T/empty/new" &&
  assert_contains "$out" "Already watched: $T/empty" && assert_not_contains "$out" "Watching:" &&
  assert_eq "$(roots)" "$T/empty" &&
  { gs install -rw "$T/nope" 2>/dev/null; assert_eq $? 1; } &&
  { gs install -r "$T/empty" --bogus 2>/dev/null; assert_eq $? 2; } &&
  assert_eq "$(roots)" "$T/empty"
}
test_config_root_exclude_read_only() {
  mkdir "$T/p" && gs install -rw "$T/p" >/dev/null &&
  assert_eq "$(gs config sync.root)" "$T/p" &&
  { gs config sync.exclude >/dev/null; assert_eq $? 1; } &&
  { gs config --global sync.root /x 2>"$T/err"; assert_eq $? 2; } &&
  assert_contains "$(cat "$T/err")" "sync.root is managed by 'git-sync install/uninstall'" &&
  { gs config --global --unset sync.exclude 2>"$T/err"; assert_eq $? 2; } &&
  assert_contains "$(cat "$T/err")" "sync.exclude is managed by 'git-sync install/uninstall'" &&
  assert_not_contains "$(gs config)" "sync.root" && assert_eq "$(roots)" "$T/p"
}
test_watch_scan_installs_and_syncs_new_clone() {
  make_repos && mkdir "$T/a: b" && gs install -rw "$T/a: b" >/dev/null &&
  git clone -q "$T/remote.git" "$T/a: b/new c" && push_commit main m2 &&
  out=$(gs sync --all) &&
  assert_contains "$out" "$T/a: b/new c: ok" &&
  assert_contains "$(gs list)" "$T/a: b/new c  fast-forward  ok" &&
  assert_eq "$(git -C "$T/a: b/new c" rev-parse refs/remotes/origin/main)" "$(git -C "$T/remote.git" rev-parse main)" &&
  assert_contains "$(cat "$GIT_SYNC_HOME/git-sync.log")" "INFO installed $T/a: b/new c (watched root $T/a: b)" &&
  gs sync --all >/dev/null &&
  assert_eq "$(git config -f "$GIT_SYNC_HOME/config" --get-all sync.repo)" "$T/a: b/new c"
}
test_watch_sync_path_does_not_scan() {
  make_repos && gs install "$WORK" >/dev/null && mkdir "$T/p" &&
  gs install -rw "$T/p" >/dev/null && git clone -q "$T/remote.git" "$T/p/x" &&
  (cd "$WORK" && gs sync >/dev/null) && gs sync "$WORK" >/dev/null &&
  assert_eq "$(git config -f "$GIT_SYNC_HOME/config" --get-all sync.repo)" "$WORK"
}
test_watch_offline_skip_still_installs() {
  make_repos && mkdir "$T/p" && gs install -rw "$T/p" >/dev/null &&
  git clone -q "$T/remote.git" "$T/p/x" && touch "$T/offline" &&
  { gs sync --all >/dev/null 2>&1; assert_eq $? 1; } &&
  assert_eq "$(git config -f "$GIT_SYNC_HOME/config" --get-all sync.repo)" "$T/p/x" &&
  assert_contains "$(gs list)" "$T/p/x  fast-forward  never" &&
  rm "$T/offline" && gs sync --all >/dev/null && assert_eq "$(sget "$T/p/x" result)" ok
}
test_watch_uninstall_excludes_until_install() {
  make_repos && mkdir "$T/p: q" && git clone -q "$T/remote.git" "$T/p: q/x y" &&
  gs install -rw "$T/p: q" >/dev/null &&
  out=$(gs uninstall "$T/p: q/x y") && assert_contains "$out" "Uninstalled: $T/p: q/x y" &&
  assert_eq "$(excludes)" "$T/p: q/x y" &&
  rm -rf "$T/p: q/x y" && git clone -q "$T/remote.git" "$T/p: q/x y" &&
  gs sync --all >/dev/null && assert_eq "$(gs list | sed -n 1p)" "No repos." &&
  out=$(gs install -r "$T/p: q") &&
  assert_contains "$out" "0 installed, 0 already installed, 0 failed, 1 excluded" &&
  assert_eq "$(git config -f "$GIT_SYNC_HOME/config" --get-all sync.repo)" "" &&
  gs install "$T/p: q/x y" >/dev/null && assert_eq "$(excludes)" "" &&
  gs uninstall "$T/p: q/x y" >/dev/null && gs install "$T/p: q/x y" >/dev/null &&
  gs uninstall "$T/p: q/x y" >/dev/null && assert_eq "$(excludes)" "$T/p: q/x y" &&
  git config -f "$GIT_SYNC_HOME/config" --add sync.repo "$T/p: q/x y" &&
  out=$(gs install "$T/p: q/x y") && assert_contains "$out" "Already installed" && assert_eq "$(excludes)" ""
}
test_watch_unwatch_keeps_repos_and_exclusions() {
  make_repos && mkdir "$T/p: q" && ln -s "$T/p: q" "$T/l" &&
  git clone -q "$T/remote.git" "$T/p: q/a" && git clone -q "$T/remote.git" "$T/p: q/b" &&
  gs install -rw "$T/p: q" >/dev/null && gs uninstall "$T/p: q/b" >/dev/null &&
  assert_eq "$(excludes)" "$T/p: q/b" &&
  out=$(gs uninstall --watch "$T/l") && assert_eq "$out" "Unwatched: $T/p: q" &&
  assert_eq "$(roots)" "" && assert_eq "$(excludes)" "" &&
  git clone -q "$T/remote.git" "$T/p: q/c" && gs sync --all >/dev/null &&
  assert_eq "$(git config -f "$GIT_SYNC_HOME/config" --get-all sync.repo)" "$T/p: q/a" &&
  { gs uninstall -w "$T/p: q" 2>"$T/err"; assert_eq $? 1; } &&
  assert_contains "$(cat "$T/err")" "not a watched root: $T/p: q" &&
  gs install -rw "$T/p: q" >/dev/null && rm -rf "$T/p: q" &&
  gs uninstall -w "$T/p: q/" >/dev/null && assert_eq "$(roots)" ""
}
test_uninstall_root_unwatched_folder() {
  make_repos && mkdir "$T/p: q" && git clone -q "$T/remote.git" "$T/p: q/a" &&
  git clone -q "$T/remote.git" "$T/p: q/b" && gs install -r "$T/p: q" >/dev/null &&
  gs install "$WORK" >/dev/null &&
  out=$(gs uninstall -r "$T/p: q") &&
  assert_contains "$out" "Uninstalled: $T/p: q/a" && assert_contains "$out" "Uninstalled: $T/p: q/b" &&
  assert_contains "$out" "2 uninstalled, 0 failed" &&
  assert_eq "$(git config -f "$GIT_SYNC_HOME/config" --get-all sync.repo)" "$WORK" &&
  assert_eq "$(excludes)" "" &&
  { gs uninstall --root "$T/p: q" >/dev/null 2>"$T/err"; assert_eq $? 1; } &&
  assert_contains "$(cat "$T/err")" "no listed repositories in"
}
test_uninstall_root_watched_folder_excludes() {
  make_repos && mkdir "$T/p" && git clone -q "$T/remote.git" "$T/p/a" &&
  gs install -rw "$T/p" >/dev/null && gs uninstall -r "$T/p" >/dev/null &&
  assert_eq "$(excludes)" "$T/p/a" && assert_eq "$(roots)" "$T/p" &&
  gs sync --all >/dev/null && assert_eq "$(gs list | head -1)" "No repos."
}
test_uninstall_root_deleted_folder() {
  make_repos && mkdir "$T/p" && git clone -q "$T/remote.git" "$T/p/a" &&
  gs install -r "$T/p" >/dev/null && rm -rf "$T/p" &&
  gs uninstall -r "$T/p/" >/dev/null && assert_eq "$(gs list)" "No repos."
}
test_uninstall_rw_removes_all() {
  make_repos && mkdir "$T/p" && git clone -q "$T/remote.git" "$T/p/a" &&
  git clone -q "$T/remote.git" "$T/p/b" && gs install -rw "$T/p" >/dev/null &&
  gs uninstall "$T/p/b" >/dev/null &&
  out=$(gs uninstall -wr "$T/p") && assert_contains "$out" "Unwatched: $T/p" &&
  assert_contains "$out" "Uninstalled: $T/p/a" &&
  assert_eq "$(gs list)" "No repos." &&
  gs install -w "$T/p" >/dev/null && gs uninstall -rw "$T/p" >/dev/null &&
  assert_eq "$(gs list)" "No repos." && assert_eq "$(excludes)" ""
}
test_uninstall_flags_need_dir() {
  { gs uninstall -r 2>/dev/null; assert_eq $? 2; } &&
  { gs uninstall -w 2>/dev/null; assert_eq $? 2; } &&
  { gs uninstall -rw 2>/dev/null; assert_eq $? 2; }
}
test_watch_missing_root_warns() {
  make_repos && gs install "$WORK" >/dev/null && mkdir "$T/p q" &&
  gs install -rw "$T/p q" >/dev/null && rmdir "$T/p q" &&
  gs sync --all >/dev/null 2>"$T/err" &&
  assert_eq "$(cat "$T/err")" "git-sync: warning: watched root missing or unreadable: $T/p q" &&
  gs sync --all --job >/dev/null 2>"$T/err" && assert_eq "$(cat "$T/err")" "" &&
  assert_eq "$(grep -c "WARN watched root missing or unreadable: $T/p q" "$GIT_SYNC_HOME/git-sync.log")" 2 &&
  gs notifications enable >/dev/null && gs config --global notify.events "blocked finished" &&
  gs sync --all --job && assert_eq "$(cat "$T/notify.calls")" "git-sync|1 repos: 1 ok, 0 blocked, 0 failed"
}
test_watch_bad_child_skipped() {
  make_repos && mkdir -p "$T/p/bad" && echo "gitdir: $T/nope" > "$T/p/bad/.git" &&
  gs install -rw "$T/p" >/dev/null 2>&1; git clone -q "$T/remote.git" "$T/p/good" &&
  gs sync --all >/dev/null 2>"$T/err" && gs sync --all >/dev/null 2>&1 &&
  assert_eq "$(cat "$T/err")" "" &&
  assert_eq "$(git config -f "$GIT_SYNC_HOME/config" --get-all sync.repo)" "$T/p/good" &&
  assert_eq "$(grep -c "WARN skipped $T/p/bad: not a usable repository (watched root $T/p)" "$GIT_SYNC_HOME/git-sync.log")" 2
}
test_watch_list_sections() {
  make_repos && mkdir "$T/p" "$T/q r" && git clone -q "$T/remote.git" "$T/p/a" &&
  gs install -rw "$T/p" >/dev/null && gs install -rw "$T/q r" >/dev/null &&
  assert_eq "$(gs list)" "$(printf '%s\n\n%s\n%s\n%s' "$T/p/a  fast-forward  never" "Watched roots:" "  $T/p" "  $T/q r")" &&
  gs uninstall "$T/p/a" >/dev/null &&
  assert_eq "$(gs list)" "$(printf '%s\n\n%s\n%s\n%s\n\n%s\n%s' "No repos." "Watched roots:" "  $T/p" "  $T/q r" "Excluded:" "  $T/p/a")" &&
  gs uninstall -w "$T/p" >/dev/null && gs uninstall -w "$T/q r" >/dev/null &&
  assert_eq "$(gs list)" "No repos."
}
test_list_watch_only_roots() {
  make_repos && gs install "$WORK" >/dev/null &&
  out=$(gs list -w) && assert_eq "$out" "" &&
  mkdir "$T/p: q" "$T/r" && gs install -rw "$T/p: q" >/dev/null && gs install -rw "$T/r" >/dev/null &&
  assert_eq "$(gs list -w)" "$(printf '%s\n%s' "$T/p: q" "$T/r")" &&
  { gs list --bogus 2>"$T/err"; assert_eq $? 2; } &&
  assert_contains "$(cat "$T/err")" "git-sync list: unknown option: --bogus"
}
test_watch_new_note_24h() {
  make_repos && gs install "$WORK" >/dev/null && mkdir "$T/p" &&
  gs install -rw "$T/p" >/dev/null && git clone -q "$T/remote.git" "$T/p/x" &&
  touch "$T/offline" && quiet "$GS" sync --all && rm "$T/offline" &&
  assert_contains "$(gs status --all)" "$(printf 'pending  never          %s\n%24snote: new' "$T/p/x" '')" &&
  gs sync --all >/dev/null && gs sync --all >/dev/null &&
  [ -n "$(sget "$T/p/x" watchInstalled)" ] &&
  assert_contains "$(gs status --all)" "$(printf 'ok       < 1m ago       %s\n%24snote: new' "$T/p/x" '')" &&
  assert_contains "$(gs status --all -v)" "$(printf '%s\n  mode:          fast-forward\n  result:        ok' "$T/p/x")" &&
  assert_contains "$(gs status --all -v)" "  note:          new" &&
  assert_eq "$(gs status --all | grep -c 'note: new')" 1 &&
  git config -f "$(sf_of "$T/p/x")" status.watchInstalled "$(iso_ago 82800)" &&
  assert_contains "$(gs status --all)" "note: new" &&
  git config -f "$(sf_of "$T/p/x")" status.watchInstalled "$(iso_ago 90000)" &&
  assert_not_contains "$(gs status --all)" "note: new" && assert_not_contains "$(gs status --all -v)" "new"
}
test_watch_new_note_when_blocked() {
  make_repos && mkdir "$T/p" && gs install -rw "$T/p" >/dev/null &&
  git clone -q "$T/remote.git" "$T/p/x" && git -C "$T/p/x" remote add dead "$T/nope.git" &&
  quiet "$GS" sync --all &&
  assert_contains "$(gs status --all)" "$(printf '%24sblocked by: fetch-failed:dead; note: new' '')"
}
test_watch_install_time_not_taken_from_other_fields() {
  make_repos && mkdir "$T/p" && gs install -rw "$T/p" >/dev/null &&
  git clone -q "$T/remote.git" "$T/p/x" && gs sync --all >/dev/null &&
  wi=$(sget "$T/p/x" watchInstalled) &&
  git config -f "$(sf_of "$T/p/x")" --add status.note "x: path/watchInstalled = garbage" &&
  gs sync --all >/dev/null &&
  assert_eq "$(sget "$T/p/x" watchInstalled)" "$wi"
}
test_uninstall_duplicate_listing() {
  make_repos && mkdir "$T/p" && git clone -q "$T/remote.git" "$T/p/x" &&
  gs install -rw "$T/p" >/dev/null &&
  git config -f "$GIT_SYNC_HOME/config" --add sync.repo "$T/p/x" &&
  out=$(gs uninstall "$T/p/x") && assert_contains "$out" "Uninstalled: $T/p/x" &&
  assert_eq "$(git config -f "$GIT_SYNC_HOME/config" --get-all sync.repo)" "" &&
  assert_eq "$(excludes)" "$T/p/x"
}
test_watch_uninstall_outside_root_no_exclusion() {
  make_repos && mkdir -p "$T/p/deep" && gs install -rw "$T/p" >/dev/null &&
  git clone -q "$T/remote.git" "$T/p/deep/x" && gs install "$T/p/deep/x" >/dev/null &&
  gs install "$WORK" >/dev/null && gs uninstall "$WORK" >/dev/null && gs uninstall "$T/p/deep/x" >/dev/null &&
  assert_eq "$(excludes)" ""
}
test_watch_linked_worktrees() {
  make_repos && mkdir "$T/p" "$T/q" &&
  git -C "$WORK" worktree add -q "$T/p/work-wt" -b f1 &&
  git clone -q "$T/remote.git" "$T/q/m" && git -C "$T/q/m" worktree add -q "$T/q/m-wt" -b f2 &&
  gs install -rw "$T/p" >/dev/null 2>&1 && gs install -rw "$T/q" >/dev/null 2>&1 &&
  assert_eq "$(git config -f "$GIT_SYNC_HOME/config" --get-all sync.repo | sort)" "$(printf '%s\n%s' "$T/q/m" "$WORK" | sort)" &&
  gs uninstall "$WORK" >/dev/null && gs uninstall "$T/q/m" >/dev/null &&
  assert_eq "$(excludes | sort)" "$(printf '%s\n%s' "$T/q/m" "$WORK" | sort)" &&
  gs sync --all >/dev/null &&
  assert_eq "$(git config -f "$GIT_SYNC_HOME/config" --get-all sync.repo)" ""
}
test_watch_symlinked_child_excluded() {
  make_repos && mkdir "$T/p q" && ln -s "$WORK" "$T/p q/link" &&
  gs install -rw "$T/p q" >/dev/null &&
  assert_eq "$(git config -f "$GIT_SYNC_HOME/config" --get-all sync.repo)" "$WORK" &&
  out=$(gs uninstall "$WORK") && assert_contains "$out" "Excluded from watched root $T/p q" &&
  assert_eq "$(excludes)" "$WORK" &&
  gs sync --all >/dev/null && assert_eq "$(git config -f "$GIT_SYNC_HOME/config" --get-all sync.repo)" ""
}
test_config_jobs_jitter() {
  assert_eq "$(gs config sync.jobs)" 8 && assert_eq "$(gs config sync.jitter)" 5s &&
  gs config --global sync.jobs 1 && gs config --global sync.jobs 64 &&
  gs config --global sync.jitter 0 && gs config --global sync.jitter 60s && gs config --global sync.jitter 7 &&
  { gs config --global sync.jobs 0 2>/dev/null; [ $? -ne 0 ]; } &&
  { gs config --global sync.jobs 65 2>/dev/null; [ $? -ne 0 ]; } &&
  { gs config --global sync.jobs x 2>/dev/null; [ $? -ne 0 ]; } &&
  { gs config --global sync.jitter 61 2>/dev/null; [ $? -ne 0 ]; } &&
  { gs config --global sync.jitter 5m 2>/dev/null; [ $? -ne 0 ]; } &&
  make_repos && cd "$WORK" &&
  { gs config sync.jobs 4 2>/dev/null; assert_eq $? 2; }
}
# make_many N: N clones of remote.git installed as $T/r1..$T/rN
make_many() {
  local i=1
  while [ "$i" -le "$1" ]; do
    git clone -q "$T/remote.git" "$T/r$i" && git -C "$T/r$i" branch -q --track develop origin/develop &&
      gs install "$T/r$i" >/dev/null || return 1
    i=$((i + 1))
  done
}
test_sync_parallel_all_repos() {
  gs config --global sync.jobs 4 && gs config --global sync.branches develop &&
  make_repos && make_many 6 &&
  git -C "$T/r3" remote add dead "$T/nope.git" && push_commit develop d2 &&
  { gs sync --all >"$T/out" 2>&1; assert_eq $? 1; } &&
  assert_eq "$(grep -c ': ok$' "$T/out")" 5 &&
  assert_contains "$(cat "$T/out")" "$T/r3: blocked (fetch-failed:dead)" &&
  assert_contains "$(cat "$GIT_SYNC_HOME/git-sync.log")" "run end: 5 ok, 1 blocked, 0 failed" &&
  for i in 1 2 4 5 6; do
    assert_eq "$(git -C "$T/r$i" rev-parse develop)" "$(git -C "$T/remote.git" rev-parse develop)" || return 1
    assert_eq "$(sget "$T/r$i" result)" ok || return 1
  done &&
  ! ls "$GIT_SYNC_HOME" | grep -q '^run\.' && [ ! -d "$GIT_SYNC_HOME/lock" ]
}
test_sync_parallel_jobs1_and_missing() {
  gs config --global sync.jobs 1 && make_repos && make_many 3 &&
  rm -rf "$T/r2" &&
  { gs sync --all >"$T/out" 2>&1; assert_eq $? 1; } &&
  assert_eq "$(cat "$T/out" | wc -l | tr -d ' ')" 3 &&
  assert_contains "$(cat "$T/out")" "$T/r2: missing" &&
  assert_contains "$(cat "$GIT_SYNC_HOME/git-sync.log")" "run end: 2 ok, 0 blocked, 1 failed"
}
test_sync_jitter_applies_to_all_only() {
  gs config --global sync.jitter 1 && make_repos && gs install "$WORK" >/dev/null || return 1
  # a sleep stub records its arguments: a jitter sleep is the only one with a decimal point
  printf '#!/bin/sh\necho "$1" >> "$STUB_DIR/sleep.calls"\nexec /bin/sleep "$@"\n' > "$T/bin/sleep" &&
  chmod +x "$T/bin/sleep" && touch "$T/sleep.calls" || return 1
  (cd "$WORK" && PATH="$T/bin:$PATH" gs sync >/dev/null) &&
  assert_eq "$(grep -c '\.' "$T/sleep.calls")" 0 &&
  PATH="$T/bin:$PATH" gs sync --all >/dev/null &&
  [ "$(grep -c '\.' "$T/sleep.calls")" -ge 1 ] || fail "jitter sleeps: $(cat "$T/sleep.calls")"
}
test_status_tricky_values() {
  make_repos "sp ace" && gs install "$WORK" >/dev/null && quiet "$GS" sync --all &&
  sf=$(sf_of "$WORK") &&
  git config -f "$sf" status.result blocked &&
  git config -f "$sf" --add status.blocker 'main:ff-failed fatal: "x" = y; #z \ end' &&
  git config -f "$sf" --add status.blocker 'fetch-failed:origin  two  spaces' &&
  out=$(gs status --all -v) &&
  assert_contains "$out" '  blocker:       main:ff-failed fatal: "x" = y; #z \ end' &&
  assert_contains "$out" '  blocker:       fetch-failed:origin  two  spaces' &&
  out=$(gs status --all) &&
  assert_contains "$out" "blocked  < 1m ago       $WORK" &&
  assert_contains "$out" "blocked by: main:ff-failed, fetch-failed:origin" &&
  git config -f "$sf" status.lastRun garbage &&
  assert_contains "$(gs status --all)" "blocked  unknown        $WORK"
}
test_stale_runfile_removed() {
  make_repos && gs install "$WORK" >/dev/null &&
  printf 'ok\t-\t/ghost\n' > "$GIT_SYNC_HOME/run.99999" &&
  gs sync --all >/dev/null &&
  assert_contains "$(cat "$GIT_SYNC_HOME/git-sync.log")" "run end: 1 ok, 0 blocked, 0 failed" &&
  assert_no_file "$GIT_SYNC_HOME/run.99999"
}
test_hints_commands() {
  out=$(hints) &&
  assert_eq "$(echo "$out" | cut -f1 | tr '\n' ' ')" "install uninstall list status start stop config sync notifications update --version help " &&
  assert_contains "$out" "$(printf 'sync\tSync one repo or all listed repos')" &&
  assert_not_contains "$out" "__sync-one"
}
test_hints_install() {
  local r w
  r=$(printf -- '--root\tInstall every repo directly inside <dir> now')
  w=$(printf -- '--watch\tWatch <dir>: its repos are installed at every sync --all')
  assert_eq "$(hints install)" "$(printf '%s\n%s\n@dirs' "$r" "$w")" &&
  assert_eq "$(hints install -r)" "$(printf '%s\n@dirs' "$w")" &&
  assert_eq "$(hints install --root)" "$(printf '%s\n@dirs' "$w")" &&
  assert_eq "$(hints install -w)" "$(printf '%s\n@dirs' "$r")" &&
  assert_eq "$(hints install some/dir)" "" &&
  assert_eq "$(hints install -r some/dir)" "$w" &&
  assert_eq "$(hints install -w some/dir)" "$r" &&
  assert_eq "$(hints install some/dir -r)" "$w" &&
  assert_eq "$(hints install -r --watch)" "@dirs" &&
  assert_eq "$(hints install -rw)" "@dirs" &&
  assert_eq "$(hints install -wr)" "@dirs" &&
  assert_eq "$(hints install -rw some/dir)" "" &&
  assert_eq "$(hints install -r some/dir --watch)" ""
}
test_hints_uninstall_watch() {
  local r w
  r=$(printf -- '--root\tUninstall every listed repo directly inside <dir>')
  w=$(printf -- '--watch\tStop watching <dir>, keeping its repos')
  assert_eq "$(hints uninstall -r 2>&1)" "$(printf '%s\n@dirs' "$w")" &&
  mkdir "$T/p: q" && gs install -rw "$T/p: q" >/dev/null &&
  assert_eq "$(hints uninstall -w)" "$(printf '%s\n%s\twatched root' "$r" "$T/p: q")" &&
  assert_eq "$(hints uninstall --watch)" "$(printf '%s\n%s\twatched root' "$r" "$T/p: q")" &&
  assert_eq "$(hints uninstall -r --watch)" "@dirs" &&
  assert_eq "$(hints uninstall -rw)" "@dirs" &&
  assert_eq "$(hints uninstall -rw "$T/p: q")" "" &&
  assert_eq "$(hints uninstall -r "$T/p: q")" "$w" &&
  assert_eq "$(hints uninstall -w "$T/p: q")" "$r" &&
  assert_eq "$(hints uninstall -r --watch "$T/p: q")" ""
}
test_hints_repos() {
  assert_eq "$(hints uninstall 2>&1 | cut -f1 | tr '\n' ' ')" "--root --watch " &&
  assert_eq "$(hints sync 2>&1 | cut -f1)" "--all" &&
  make_repos "sp ace" && gs install "$WORK" >/dev/null &&
  assert_contains "$(hints uninstall)" "$(printf '%s\tlisted repo' "$WORK")" &&
  out=$(hints sync) &&
  assert_contains "$out" "$(printf -- '--all\tSync every listed repo')" &&
  assert_contains "$out" "$(printf '%s\tlisted repo' "$WORK")" &&
  assert_eq "$(hints sync --all)" "" &&
  assert_eq "$(hints uninstall "$WORK")" ""
}
test_hints_status_flags() {
  assert_eq "$(hints status | cut -f1 | tr '\n' ' ')" "--all @dirs " &&
  assert_eq "$(hints status -v | cut -f1 | tr '\n' ' ')" "--all @dirs " &&
  assert_eq "$(hints status "$T" | cut -f1 | tr '\n' ' ')" "" &&
  assert_eq "$(hints status --all | cut -f1 | tr '\n' ' ')" "--verbose --list-order " &&
  assert_eq "$(hints status --all -v | cut -f1)" "--list-order" &&
  assert_eq "$(hints status --all --list-order | cut -f1)" "--verbose" &&
  assert_eq "$(hints status --all --verbose -l)" ""
}
test_hints_config() {
  out=$(hints config) &&
  assert_contains "$out" "$(printf -- '--global\t')" &&
  assert_contains "$out" "$(printf 'sync.mode\t')" &&
  assert_not_contains "$out" "sync.repo" &&
  assert_not_contains "$(hints config --global | cut -f1)" "--global" &&
  assert_eq "$(hints config --global sync.mode | cut -f1 | tr '\n' ' ')" "maintain-only maintain-and-fetch fast-forward " &&
  assert_eq "$(hints config notify.enabled | cut -f1 | tr '\n' ' ')" "true false " &&
  assert_eq "$(hints config sync.ffCheckedOut | cut -f1 | tr '\n' ' ')" "true false " &&
  assert_contains "$out" "$(printf 'sync.disableOfflineCheck\t')" &&
  assert_eq "$(hints config --global sync.disableOfflineCheck | cut -f1 | tr '\n' ' ')" "true false " &&
  assert_eq "$(hints config notify.events | cut -f1 | tr '\n' ' ')" "blocked finished update " &&
  assert_eq "$(hints config sync.period)" "$(printf '@msg\tnumber with optional s/m/h, at least 60s (e.g. 20m)')" &&
  assert_contains "$out" "$(printf 'sync.fetchTimeout\t')" &&
  assert_eq "$(hints config --global sync.fetchTimeout)" "$(printf '@msg\tnumber with optional s/m/h, 30s to 1h (e.g. 5m)')" &&
  assert_eq "$(hints config --unset sync.mode)" "" &&
  assert_eq "$(hints config sync.mode fast-forward)" "" &&
  assert_eq "$(hints config bogus.key)" ""
}
test_hints_keys_match_cli() {
  want=$(sed -n 's/^ *\(sync\.period|.*\)) return 0 ;;$/\1/p' "$GS" | tr '|' '\n' | grep -vxF -e sync.repo -e sync.root -e sync.exclude | sort) &&
  got=$(hints config | cut -f1 | grep -v '^-' | sort) &&
  [ -n "$want" ] && assert_eq "$got" "$want"
}
test_hints_notifications() {
  assert_eq "$(hints notifications | cut -f1 | tr '\n' ' ')" "enable disable " &&
  assert_eq "$(hints notifications enable)" "" &&
  assert_eq "$(hints list)" "$(printf -- '--watched\tOnly the watched roots')" &&
  assert_eq "$(hints list --watched)" "" &&
  assert_eq "$(hints list -w)" ""
}
test_hints_zsh_parity() {
  command -v zsh >/dev/null || { echo "    (skipped: no zsh)" >&2; return 0; }
  make_repos "sp ace" && gs install "$WORK" >/dev/null &&
  for args in "" "install" "install -r" "sync" "uninstall" "uninstall -r" "uninstall -w" "status -v" "status --all" "config" "config --global sync.mode" "config sync.period" "config --global sync.disableOfflineCheck" "notifications"; do
    assert_eq "$(hints_in zsh $args)" "$(hints_in bash $args)" "args: $args" || return 1
  done
}
test_bash_completion_registers() {
  out=$(bash --norc --noprofile -c '. "$1" && complete -p git-sync' _ "$COMP" 2>&1) &&
  assert_contains "$out" "-o default" && assert_contains "$out" "-F __git_sync_bash"
}
test_bash_complete_words() {
  out=$(bash_complete git-sync st) &&
  assert_eq "$(echo "$out" | wc -l | tr -d ' ')" 3 &&
  assert_contains "$out" "status  -- Show the sync status of one repo or of all repos" &&
  assert_contains "$out" "start   -- Load the agent" &&
  assert_eq "$(bash_complete git-sync sy)" "sync" &&
  assert_eq "$(bash_complete git-sync config sync.mode fa)" "fast-forward" &&
  assert_eq "$(bash_complete git-sync status --all -v --l)" "--list-order" &&
  assert_eq "$(bash_complete git-sync zz)" ""
}
test_bash_complete_install_dirs() {
  assert_eq "$(bash_complete git-sync install "")" "" &&
  assert_eq "$(bash_complete git-sync install --r)" "--root" &&
  assert_eq "$(bash_complete git-sync install -r "")" ""
}
test_bash_complete_paths() {
  make_repos "a:b c" && gs install "$WORK" >/dev/null &&
  assert_eq "$(bash_complete git-sync uninstall "$T/a")" "$T/a:b\\ c" &&
  assert_eq "$(bash_complete git-sync uninstall "$T/a:b\\ ")" "b\\ c" &&
  out=$(bash_complete git-sync sync "") &&
  assert_contains "$out" "--all" && assert_contains "$out" "$T/a:b\\ c" && assert_contains "$out" "-- listed repo"
}
test_bash_complete_prefix_words() {
  make_repos && git clone -q "$T/remote.git" "$T/app" &&
  git clone -q "$T/remote.git" "$T/app2" &&
  gs install "$T/app" >/dev/null && gs install "$T/app2" >/dev/null &&
  out=$(bash_complete git-sync uninstall "$T/ap") &&
  assert_eq "$(echo "$out" | wc -l | tr -d ' ')" 2 &&
  assert_contains "$out" "$T/app   -- listed repo" &&
  assert_contains "$out" "$T/app2  -- listed repo"
}
test_zsh_completion_registers() {
  command -v zsh >/dev/null || { echo "    (skipped: no zsh)" >&2; return 0; }
  out=$(zsh -f -c 'autoload -Uz compinit && compinit -u -D && . "$1" && print -r -- "$_comps[git-sync]"' _ "$COMP" 2>"$T/err") &&
  assert_eq "$out" "_git_sync_zsh" && assert_eq "$(cat "$T/err")" "" &&
  { zsh -f -c '. "$1"' _ "$COMP" 2>"$T/err"; true; } &&
  assert_eq "$(cat "$T/err")" "git-sync: completion needs compinit; source it after compinit"
}
test_zsh_complete_frontend() {
  command -v zsh >/dev/null || { echo "    (skipped: no zsh)" >&2; return 0; }
  make_repos "a:b c" && gs install "$WORK" >/dev/null &&
  assert_contains "$(zsh_complete git-sync st)" "describe status:Show the sync status of one repo or of all repos" &&
  assert_eq "$(zsh_complete git-sync uninstall "")" "$(printf '%s\n%s\n%s' "describe --root:Uninstall every listed repo directly inside <dir>" "describe --watch:Stop watching <dir>, keeping its repos" "describe $T/a\\:b c:listed repo")" &&
  out=$(zsh_complete git-sync install "") &&
  assert_contains "$out" "describe --root:Install every repo directly inside <dir> now" &&
  assert_contains "$out" "files -/" &&
  assert_eq "$(zsh_complete git-sync install -r "")" "$(printf '%s\n%s' "describe --watch:Watch <dir>: its repos are installed at every sync --all" "files -/")" &&
  assert_eq "$(zsh_complete git-sync config sync.period "")" "message number with optional s/m/h, at least 60s (e.g. 20m)" &&
  assert_contains "$(zsh_complete git-sync config "")" "sync.fetchTimeout:" &&
  assert_eq "$(zsh_complete git-sync config sync.fetchTimeout "")" "message number with optional s/m/h, 30s to 1h (e.g. 5m)" &&
  assert_eq "$(zsh_complete git-sync list "")" "describe --watched:Only the watched roots"
}
test_zsh_tab_inserts() {
  command -v zsh >/dev/null && command -v expect >/dev/null || { echo "    (skipped: no zsh or expect)" >&2; return 0; }
  make_repos "a:b c" && gs install "$WORK" >/dev/null &&
  assert_eq "$(tab_complete zsh "git-sync unin")" "uninstall" &&
  assert_eq "$(tab_complete zsh "git-sync config sync.mode fa" | tr '\n' ' ')" "config sync.mode fast-forward " &&
  assert_eq "$(tab_complete zsh "git-sync uninstall $T/a" | tail -1)" "$T/a:b c"
}
test_bash_tab_inserts() {
  command -v expect >/dev/null || { echo "    (skipped: no expect)" >&2; return 0; }
  make_repos "a:b c" && gs install "$WORK" >/dev/null &&
  assert_eq "$(tab_complete bash "git-sync unin")" "uninstall" &&
  assert_eq "$(tab_complete bash "git-sync uninstall $T/a" | tail -1)" "$T/a:b c" &&
  assert_eq "$(tab_complete bash "git-sync uninstall $T/a:" | tail -1)" "$T/a:b c"
}
test_bash_no_git_subcommand_clash() {
  ! bash --norc --noprofile -c '. "$1" && declare -F _git_sync' _ "$COMP" >/dev/null
}
test_install_sh_completion() {
  f="$T/share/git-sync/git-sync-completion.sh" &&
  out=$(PREFIX="$T/bin2" XDG_DATA_HOME="$T/share" $SH "$INSTALL_SH") &&
  [ -x "$T/bin2/git-sync" ] && cmp -s "$f" "$COMP" &&
  assert_contains "$out" "Set up git-sync " && assert_contains "$out" " and $f" &&
  assert_contains "$out" "[ -f \"$f\" ] && . \"$f\"" &&
  assert_contains "$out" "Next: run 'git-sync install' inside a repo, then 'git-sync start'." &&
  PREFIX="$T/bin2" XDG_DATA_HOME="$T/share" $SH "$INSTALL_SH" >/dev/null &&
  assert_eq "$(ls "$T/share/git-sync")" "git-sync-completion.sh" &&
  out=$(PREFIX="$T/bin3" $SH "$INSTALL_SH") &&
  cmp -s "$HOME/.local/share/git-sync/git-sync-completion.sh" "$COMP"
}

test_helpers_usable_outside_runner() {
  local orig="$T/orig-home" otmp="$T/orig-tmp" out
  mkdir -p "$orig" "$otmp" &&
  out=$(HOME="$orig" TMPDIR="$otmp" ROOT="$ROOT" sh -c '
    set -u
    . "$ROOT/tests/helpers.sh" || exit 1
    sandbox && make_repos || exit 1
    for v in "$GIT_SYNC_LAUNCHCTL" "$GIT_SYNC_NOTIFY_CMD" "$GIT_SYNC_ROUTE"; do
      case $v in "$T"/*) ;; *) echo "stub outside the sandbox: $v"; exit 1;; esac
    done
    gs start >/dev/null && grep -q "^bootstrap " "$STUB_DIR/launchctl.calls" &&
    gs install "$WORK" >/dev/null && echo "WORK=$WORK" && gs status "$WORK"') || { fail "driving the CLI failed: $out"; return 1; }
  local work; work=$(printf '%s\n' "$out" | sed -n 's/^WORK=//p')
  [ -n "$work" ] || { fail "no WORK printed: $out"; return 1; }
  assert_contains "$(printf '%s\n' "$out" | sed 1d)" "$work" &&
  assert_eq "$(ls -A "$orig")" "" "caller HOME untouched"
}
test_helpers_require_root() {
  local out
  out=$(env -u ROOT sh -c '. "$1"' _ "$ROOT/tests/helpers.sh" 2>&1) && { fail "sourcing without ROOT succeeded"; return 1; }
  assert_contains "$out" "ROOT"
}

# --- update ---
# make_updates VERSION...: a bare $T/releases.git with a v<VERSION> tag per argument,
# a file:// tree $T/dl/v<VERSION>/{CHANGELOG.md,install.sh,archive.tar.gz} per release
# (the changelog lists every release up to it), and the running copy "$T/b in/git-sync"
# at 0.1.0, outside any clone.
make_updates() {
  local v all= d
  git init -q --bare "$T/releases.git" && git init -q "$T/relwork" &&
  git -C "$T/relwork" commit -q --allow-empty -m init || return 1
  for v in "$@"; do
    d=$T/dl/v$v
    mkdir -p "$d" "$T/stage/git-sync-$v" &&
    sed "s/^GS_VERSION=.*/GS_VERSION='$v'/" "$GS" > "$T/stage/git-sync-$v/git-sync" &&
    cp "$COMP" "$T/stage/git-sync-$v/" &&
    tar -czf "$d/archive.tar.gz" -C "$T/stage" "git-sync-$v" &&
    cp "$INSTALL_SH" "$d/install.sh" &&
    all="## v$v (2026-01-01)

- Change $v.

$all" &&
    printf '# Changelog\n\n%s' "$all" > "$d/CHANGELOG.md" &&
    git -C "$T/relwork" tag -a "v$v" -m "v$v" || return 1
  done
  { [ $# -eq 0 ] || git -C "$T/relwork" push -q "$T/releases.git" --tags; } &&
  mkdir -p "$T/b in" && sed "s/^GS_VERSION=.*/GS_VERSION='0.1.0'/" "$GS" > "$T/b in/git-sync" &&
  chmod 755 "$T/b in/git-sync"
}
# upd ARG...: the running copy's command, pointed at the local releases and downloads.
upd() {
  GIT_SYNC_RELEASES_URL="$T/releases.git" GIT_SYNC_DOWNLOAD_URL="file://$T/dl" XDG_DATA_HOME="$T/share" \
    "$T/b in/git-sync" "$@"
}
test_update_up_to_date() {
  make_updates 0.1.0 &&
  assert_eq "$(upd update </dev/null)" "git-sync 0.1.0 is up to date."
}
test_update_ignores_non_release_tags_and_picks_highest_semver() {
  make_updates 0.2.0 0.10.0 0.9.0 &&
  git -C "$T/relwork" tag nightly && git -C "$T/relwork" tag v1.0.0-rc1 &&
  git -C "$T/relwork" push -q "$T/releases.git" --tags &&
  assert_contains "$(upd update </dev/null)" "git-sync 0.10.0 is available (you have 0.1.0)."
}
test_update_without_terminal_lists_changes_only() {
  make_updates 0.1.0 0.2.0 0.3.0 && out=$(upd update </dev/null) && rc=$? &&
  assert_eq "$rc" 0 &&
  assert_contains "$out" "git-sync 0.3.0 is available (you have 0.1.0)." &&
  assert_contains "$out" "Change 0.3.0." && assert_contains "$out" "Change 0.2.0." &&
  assert_not_contains "$out" "Change 0.1.0." &&
  case $out in *"Change 0.3.0."*"Change 0.2.0."*) ;; *) fail "newest first expected in: $out" ;; esac &&
  assert_contains "$out" "Run 'git-sync update --yes' to update." &&
  assert_not_contains "$out" "Update now?" &&
  assert_eq "$(upd --version)" "git-sync 0.1.0"
}
test_update_yes_installs_latest_over_the_running_copy() {
  make_updates 0.1.0 0.2.0 0.3.0 && out=$(upd update -y </dev/null) &&
  assert_contains "$out" "git-sync updated 0.1.0 → 0.3.0" &&
  assert_eq "$(upd --version)" "git-sync 0.3.0" &&
  assert_file "$T/share/git-sync/git-sync-completion.sh" &&
  assert_eq "$(ls "$T/b in")" "git-sync" &&
  assert_eq "$(upd update --yes </dev/null)" "git-sync 0.3.0 is up to date."
}
test_update_output_has_no_first_setup_text_or_temp_path() {
  make_updates 0.1.0 0.2.0 && out=$(upd update -y </dev/null) &&
  assert_contains "$out" "git-sync updated 0.1.0 → 0.2.0" &&
  assert_contains "$out" "Downloading file://" && assert_contains "$out" "/dl/v0.2.0/archive.tar.gz" &&
  assert_not_contains "$out" "git-sync-update" &&
  assert_not_contains "$out" "Optional completion" &&
  assert_not_contains "$out" "Next:"
}
test_install_sh_first_setup_only_shows_completion_and_next_hints() {
  make_archive && first=$(oneliner) && again=$(oneliner) &&
  assert_contains "$first" "Optional completion" && assert_contains "$first" "Next: run 'git-sync install'" &&
  assert_not_contains "$again" "Optional completion" && assert_not_contains "$again" "Next:"
}
test_update_reloads_a_loaded_agent() {
  make_updates 0.1.0 0.2.0 && upd start >/dev/null &&
  upd update -y </dev/null >/dev/null &&
  assert_eq "$(grep -c '^bootstrap' "$T/launchctl.calls")" 2 &&
  assert_eq "$(plist_arg "$GIT_SYNC_AGENTS_DIR/com.git-sync.agent.plist" 0)" "$T/b in/git-sync"
}
test_install_sh_linux_reloads_active_agent() {
  export GIT_SYNC_OS=Linux
  make_archive && oneliner >/dev/null && "$T/b in/git-sync" start >/dev/null &&
  out=$(oneliner) &&
  assert_contains "$out" "Reloading the agent onto $T/b in/git-sync" &&
  assert_not_contains "$out" "Note:" &&
  assert_eq "$(grep -c 'restart git-sync.timer' "$T/systemctl.calls")" 2 &&
  out=$(GIT_SYNC_ARCHIVE_URL="file://$T/archive.tar.gz" PREFIX="$T/new" XDG_DATA_HOME="$T/share" $SH < "$INSTALL_SH") &&
  assert_contains "$out" "Note: the agent ran $T/b in/git-sync before; that copy still exists." &&
  assert_contains "$(cat "$GIT_SYNC_AGENTS_DIR/git-sync.service")" "ExecStart=\"$T/new/git-sync\" sync" &&
  assert_eq "$(grep -c 'restart git-sync.timer' "$T/systemctl.calls")" 3
}
test_install_sh_linux_inactive_agent_not_started() {
  export GIT_SYNC_OS=Linux
  make_archive && out=$(oneliner) &&
  assert_not_contains "$out" "agent" &&
  assert_not_contains "$(cat "$T/systemctl.calls" 2>/dev/null)" "restart" &&
  assert_no_file "$GIT_SYNC_AGENTS_DIR/git-sync.timer"
}
test_update_linux_reloads_a_loaded_agent() {
  export GIT_SYNC_OS=Linux
  make_updates 0.1.0 0.2.0 && upd start >/dev/null &&
  upd update -y </dev/null >/dev/null &&
  assert_eq "$(grep -c 'restart git-sync.timer' "$T/systemctl.calls")" 2
}
# The branch install carries this clone's GS_VERSION, so the release must be newer
# than any real one, or update is a no-op that passes only while they are equal.
test_update_moves_a_branch_install_to_the_release() {
  make_updates 0.1.0 9.9.9 && make_archive && GIT_SYNC_REF=feature oneliner >/dev/null &&
  assert_eq "$("$T/b in/git-sync" --version)" "$(gs --version)" &&
  upd update -y </dev/null >/dev/null &&
  assert_eq "$(upd --version)" "git-sync 9.9.9"
}
test_install_sh_release_ref_reports_updated() {
  make_archive && oneliner >/dev/null &&
  sed "s/^GS_VERSION=.*/GS_VERSION='9.9.9'/" "$T/src/git-sync" > "$T/src/g" && mv "$T/src/g" "$T/src/git-sync" &&
  git -C "$T/src" commit -qam next &&
  git -C "$T/src" archive --prefix=git-sync-v9.9.9/ -o "$T/archive.tar.gz" HEAD &&
  assert_contains "$(GIT_SYNC_REF=v9.9.9 oneliner)" \
    "git-sync updated $(sed -n "s/^GS_VERSION='\(.*\)'$/\1/p" "$ROOT/git-sync") → 9.9.9"
}
# setup_version VERSION REF: runs the one-liner for a source whose GS_VERSION is VERSION.
setup_version() {
  sed "s/^GS_VERSION=.*/GS_VERSION='$1'/" "$GS" > "$T/g" && rm -rf "$T/src" && make_src &&
  cp "$T/g" "$T/src/git-sync" && git -C "$T/src" commit -qam "v$1" &&
  git -C "$T/src" archive --prefix=git-sync-x/ -o "$T/archive.tar.gz" HEAD &&
  GIT_SYNC_REF=$2 oneliner
}
test_install_sh_reports_updated_only_for_a_newer_release_tag() {
  setup_version 1.2.0 main >/dev/null &&
  assert_contains "$(setup_version 1.10.0 v1.10.0)" "git-sync updated 1.2.0 → 1.10.0" &&
  assert_contains "$(setup_version 1.2.0 v1.2.0)" "git-sync changed 1.10.0 → 1.2.0" &&
  assert_contains "$(setup_version 2.0.0 v2-experiment)" "git-sync changed 1.2.0 → 2.0.0" &&
  assert_contains "$(setup_version 2.1.0 main)" "git-sync updated 2.0.0 → 2.1.0" &&
  assert_contains "$(setup_version 2.1.0 v2.1.0)" "git-sync 2.1.0 is up to date (reinstalled)"
}
test_update_failed_lookup_changes_nothing() {
  make_updates 0.1.0 0.2.0 &&
  GIT_SYNC_RELEASES_URL="$T/missing.git" GIT_SYNC_DOWNLOAD_URL="file://$T/dl" "$T/b in/git-sync" update -y </dev/null >/dev/null 2>"$T/err"; rc=$?
  assert_eq "$rc" 1 &&
  assert_contains "$(cat "$T/err")" "git-sync: could not look up the latest release (" &&
  assert_contains "$(cat "$T/err")" "Nothing was changed." &&
  assert_eq "$(upd --version)" "git-sync 0.1.0"
}
test_update_no_releases_is_a_failed_lookup() {
  make_updates && upd update </dev/null >/dev/null 2>"$T/err"; rc=$?
  assert_eq "$rc" 1 && assert_contains "$(cat "$T/err")" "could not look up the latest release (no releases found)"
}
test_update_failed_download_changes_nothing() {
  make_updates 0.1.0 0.2.0 && rm "$T/dl/v0.2.0/archive.tar.gz" &&
  upd update -y </dev/null >/dev/null 2>"$T/err"; rc=$?
  assert_eq "$rc" 1 &&
  assert_contains "$(cat "$T/err")" "git-sync: could not download git-sync 0.2.0 (" &&
  assert_contains "$(cat "$T/err")" "Nothing was changed." &&
  assert_not_contains "$(cat "$T/err")" "look up" &&
  assert_eq "$(upd --version)" "git-sync 0.1.0" &&
  rm "$T/dl/v0.2.0/CHANGELOG.md" &&
  upd update </dev/null >/dev/null 2>"$T/err"; rc=$?
  assert_eq "$rc" 1 && assert_contains "$(cat "$T/err")" "could not download git-sync 0.2.0 (" &&
  assert_contains "$(cat "$T/err")" "Nothing was changed."
}
# fake_git_lookup_fails: a `git` first on PATH that fails `ls-remote` silently.
fake_git_lookup_fails() {
  mkdir -p "$T/fakegit" &&
  printf '#!/bin/sh\ncase "$*" in *ls-remote*) exit 3 ;; esac\nexec "%s" "$@"\n' "$(command -v git)" > "$T/fakegit/git" &&
  chmod +x "$T/fakegit/git"
}
test_update_silent_lookup_failure_reports_exit_status() {
  make_updates 0.1.0 0.2.0 && fake_git_lookup_fails &&
  PATH="$T/fakegit:$PATH" upd update </dev/null >/dev/null 2>"$T/err"; rc=$?
  assert_eq "$rc" 1 &&
  assert_contains "$(cat "$T/err")" "could not look up the latest release (git exited with status 3)" &&
  assert_not_contains "$(cat "$T/err")" "no releases found"
}
test_update_lookup_stopped_on_terminal_input() {
  command -v expect >/dev/null || { echo "    (skipped: no expect)" >&2; return 0; }
  make_updates 0.1.0 0.2.0 && gs config --global sync.fetchTimeout $TO &&
  printf '#!/bin/sh\nprintf "Password: " >/dev/tty; read x </dev/tty; exit 1\n' > "$T/bin/ssh" &&
  chmod +x "$T/bin/ssh" &&
  printf 'set timeout 30\nspawn -noecho {*}$argv\nexpect eof\n' > "$T/tty.exp" || return 1
  ( unset GIT_SSH_COMMAND GIT_SSH; PATH="$T/bin:$PATH"
    GIT_SYNC_RELEASES_URL=ssh://example.invalid/x.git expect -f "$T/tty.exp" "$T/b in/git-sync" update ) > "$T/tty.out" 2>&1
  assert_contains "$(cat "$T/tty.out")" "could not look up the latest release (stopped waiting for terminal input)" &&
  assert_not_contains "$(cat "$T/tty.out")" "no releases found" &&
  assert_eq "$(marked $TO)" ""
}
test_update_interrupt_reaps_lookup_and_cleans_up() {
  make_updates 0.1.0 0.2.0 && hang_stub && mkdir "$T/tmp" &&
  gs config --global sync.fetchTimeout $TO || return 1
  for sig in TERM INT; do
    rm -f "$T"/hang.*
    # TERM goes to the update process alone (the oldest match, not its sleeper subshell)
    set -m
    ( unset GIT_SSH_COMMAND GIT_SSH; PATH="$T/bin:$PATH"; TMPDIR="$T/tmp"
      GIT_SYNC_RELEASES_URL=ssh://example.invalid/x.git "$T/b in/git-sync" update >"$T/int.out" 2>&1 ) &
    pid=$!
    set +m
    poll 100 'fetches 1' || { echo "    never ready ($sig)"; kill -KILL -"$pid"; return 1; }
    if [ "$sig" = INT ]; then kill -INT -"$pid"; else kill -TERM $(pgrep -o -f "$T/b in/git-sync update"); fi
    poll 80 '! kill -0 "$pid" 2>/dev/null' || { echo "    still alive after $sig"; kill -KILL -"$pid"; return 1; }
    wait "$pid" 2>/dev/null
    poll 30 '[ -z "$(marked $TO)" ]' || { echo "    leaked: $(marked $TO | tr '\n' ' ')"; kill -KILL $(marked $TO); return 1; }
    assert_eq "$(ls "$T/tmp")" "" "temp dir after $sig" || return 1
  done
}
test_update_ignores_an_unrelated_install_sh_beside_an_installed_copy() {
  make_updates 0.1.0 0.2.0 && cp "$INSTALL_SH" "$T/b in/install.sh" &&
  upd update -y </dev/null >/dev/null 2>&1 && assert_eq "$(upd --version)" "git-sync 0.2.0"
}
test_update_refuses_in_a_clone() {
  make_updates 0.1.0 0.2.0 &&
  # a copy of $GS (whatever its shebang) beside the files that mark a clone
  mkdir "$T/clone" && cp "$GS" "$COMP" "$INSTALL_SH" "$T/clone/" && mkdir "$T/clone/.git" &&
  GIT_SYNC_RELEASES_URL="$T/releases.git" GIT_SYNC_DOWNLOAD_URL="file://$T/dl" "$T/clone/git-sync" update -y </dev/null >/dev/null 2>"$T/err"; rc=$?
  assert_eq "$rc" 1 &&
  assert_contains "$(cat "$T/err")" "git pull" && assert_contains "$(cat "$T/err")" "sh install.sh"
}
test_update_usage_and_help() {
  assert_contains "$(gs update -h)" "Update to the latest release, if newer." &&
  assert_contains "$(gs update --help)" "--yes" &&
  gs update foo >/dev/null 2>"$T/err"; rc=$?
  assert_eq "$rc" 2 && assert_contains "$(cat "$T/err")" "git-sync update: too many arguments"
}
test_update_completion_offers_yes() {
  assert_contains "$(hints update)" "--yes" &&
  assert_not_contains "$(hints update -y)" "--yes" &&
  assert_not_contains "$(hints update --yes)" "--yes"
}
# update_asks ANSWER: runs `update` on a terminal and types ANSWER at the prompt.
update_asks() {
  cat > "$T/ask.exp" <<'EOF'
set timeout 20
lassign $argv answer cmd
spawn -noecho sh -c $cmd
expect "Update now? \[y/N\]"
send "$answer\r"
expect eof
EOF
  expect -f "$T/ask.exp" "$1" "GIT_SYNC_RELEASES_URL='$T/releases.git' GIT_SYNC_DOWNLOAD_URL='file://$T/dl' XDG_DATA_HOME='$T/share' '$T/b in/git-sync' update"
}
test_update_asks_and_installs_on_yes() {
  command -v expect >/dev/null || { echo "    (skipped: no expect)" >&2; return 0; }
  make_updates 0.1.0 0.2.0 && out=$(update_asks y) &&
  assert_contains "$out" "git-sync 0.2.0 is available (you have 0.1.0)." &&
  assert_eq "$(upd --version)" "git-sync 0.2.0"
}
test_update_declined_changes_nothing() {
  command -v expect >/dev/null || { echo "    (skipped: no expect)" >&2; return 0; }
  make_updates 0.1.0 0.2.0 && out=$(update_asks n) &&
  assert_contains "$out" "Update cancelled. Nothing was changed." &&
  assert_eq "$(upd --version)" "git-sync 0.1.0" &&
  out=$(update_asks "") && assert_contains "$out" "Update cancelled." &&
  assert_eq "$(upd --version)" "git-sync 0.1.0"
}

# --- update check ---
# ucheck_setup VERSION...: releases as for update, one installed repo, jitter 0.
ucheck_setup() {
  make_updates "$@" && make_repos && gs install "$WORK" >/dev/null &&
  git config -f "$GIT_SYNC_HOME/config" sync.jitter 0
}
# ustate KEY: a value of the update check in the state file.
ustate() { git config -f "$GIT_SYNC_HOME/state" "update.$1"; }
# add_release VERSION: another release tag in the local release repo.
add_release() {
  git -C "$T/relwork" tag -a "v$1" -m "v$1" && git -C "$T/relwork" push -q "$T/releases.git" --tags
}
# age_check: makes the last update check older than 24h.
age_check() {
  git config -f "$GIT_SYNC_HOME/state" update.checkedAt $(( $(date +%s) - 86400 - 60 ))
}
test_update_check_runs_in_job_runs_once_per_24h() {
  ucheck_setup 0.2.0 && upd sync --all --job >/dev/null &&
  assert_eq "$(ustate latest)" 0.2.0 &&
  add_release 0.3.0 && upd sync --all --job >/dev/null &&
  assert_eq "$(ustate latest)" 0.2.0 &&
  age_check && upd sync --all --job >/dev/null &&
  assert_eq "$(ustate latest)" 0.3.0
}
test_update_check_skipped_in_manual_runs() {
  ucheck_setup 0.2.0 && upd sync --all >/dev/null && upd sync "$WORK" >/dev/null &&
  assert_eq "$(ustate latest)" ""
}
test_update_check_skipped_on_offline_skip() {
  ucheck_setup 0.2.0 && : > "$STUB_DIR/offline" &&
  upd sync --all --job >/dev/null && assert_eq "$(ustate latest)" ""
}
test_update_check_failure_is_silent_and_retried_after_24h() {
  ucheck_setup 0.2.0 && upd sync --all --job >/dev/null && age_check &&
  out=$(GIT_SYNC_RELEASES_URL="$T/missing.git" "$T/b in/git-sync" sync --all --job 2>&1); rc=$?
  assert_eq "$rc" 0 && assert_eq "$out" "" &&
  assert_eq "$(ustate latest)" 0.2.0 &&
  [ "$(ustate checkedAt)" -gt $(( $(date +%s) - 600 )) ] &&
  add_release 0.3.0 && upd sync --all --job >/dev/null &&
  assert_eq "$(ustate latest)" 0.2.0 &&
  age_check && upd sync --all --job >/dev/null && assert_eq "$(ustate latest)" 0.3.0
}
test_update_check_false_stops_lookups() {
  ucheck_setup 0.2.0 && assert_eq "$(gs config update.check)" true &&
  gs config --global update.check false >/dev/null &&
  upd sync --all --job >/dev/null && assert_eq "$(ustate latest)" ""
}
test_update_check_is_global_only() {
  ucheck_setup 0.2.0 && (cd "$WORK" && gs config update.check false) >/dev/null 2>"$T/err"; rc=$?
  assert_eq "$rc" 2 && assert_contains "$(cat "$T/err")" "update.check is global-only" &&
  gs config --global update.check maybe >/dev/null 2>&1; assert_eq $? 2
}
test_update_check_completion_offers_key() {
  assert_contains "$(hints config)" "update.check" &&
  assert_contains "$(hints config update.check)" "false"
}
# unotify_setup VERSION...: update check setup with notifications on for `update`.
unotify_setup() {
  ucheck_setup "$@" && gs notifications enable >/dev/null &&
  gs config --global notify.events "blocked update"
}
test_update_notify_default_events_and_validation() {
  assert_eq "$(gs config notify.events)" "blocked update" &&
  gs config --global notify.events "update finished" &&
  { gs config --global notify.events "update nope" 2>/dev/null; [ $? -ne 0 ]; }
}
test_update_notify_once_per_release() {
  unotify_setup 0.2.0 && upd sync --all --job >/dev/null &&
  assert_eq "$(ncalls)" "git-sync|git-sync 0.2.0 is available. Run 'git-sync update'." &&
  assert_eq "$(ustate notified)" 0.2.0 &&
  age_check && upd sync --all --job >/dev/null &&
  assert_eq "$(ncalls | wc -l | tr -d ' ')" 1 &&
  add_release 0.3.0 && age_check && upd sync --all --job >/dev/null &&
  assert_eq "$(ncalls | wc -l | tr -d ' ')" 2 &&
  assert_contains "$(ncalls | tail -n 1)" "git-sync 0.3.0 is available" &&
  assert_eq "$(ustate notified)" 0.3.0
}
test_update_notify_not_when_disabled_or_not_wanted() {
  ucheck_setup 0.2.0 && gs config --global notify.events "blocked update" &&
  upd sync --all --job >/dev/null && assert_eq "$(ncalls)" "" &&
  gs notifications enable >/dev/null && gs config --global notify.events "blocked finished" &&
  age_check && upd sync --all --job >/dev/null &&
  assert_not_contains "$(ncalls)" "is available"
}
test_update_notify_not_in_manual_runs() {
  unotify_setup 0.2.0 && upd sync --all >/dev/null &&
  assert_eq "$(ncalls)" "" && assert_eq "$(ustate notified)" ""
}
test_status_shows_update_available_from_cache_only() {
  ucheck_setup 0.2.0 && assert_not_contains "$(upd status --all)" "Update available" &&
  upd sync --all --job >/dev/null &&
  out=$(GIT_SYNC_RELEASES_URL="$T/missing.git" upd status --all) &&
  assert_contains "$out" "Update available: 0.2.0 (run 'git-sync update')" &&
  assert_contains "$(cd "$WORK" && upd status)" "Update available: 0.2.0 (run 'git-sync update')" &&
  upd update -y </dev/null >/dev/null &&
  assert_not_contains "$(upd status --all)" "Update available"
}

# --- release.sh ---
# make_release: a bare $T/rel-origin.git and a clone $T/rel on develop (main at the
# same commit, both pushed) holding a stub git-sync at GS_VERSION 0.3.1, a changelog
# with entries under Unreleased and release.sh itself. The Check fails while
# $T/check-fails exists.
make_release() {
  git init -q --bare "$T/rel-origin.git" &&
  git init -q -b develop "$T/rel" &&
  mkdir -p "$T/rel/docs/agents" &&
  printf "#!/bin/sh\nGS_VERSION='0.3.1'\n" > "$T/rel/git-sync" &&
  printf '# Changelog\n\n## Unreleased\n\n- Added a thing.\n\n## v0.3.1 (2026-01-02)\n\n- Older entry.\n' > "$T/rel/CHANGELOG.md" &&
  printf -- '---\ncheck: test ! -e "%s/check-fails"\n---\n' "$T" > "$T/rel/docs/agents/git.md" &&
  cp "$ROOT/release.sh" "$T/rel/release.sh" &&
  git -C "$T/rel" add -A && git -C "$T/rel" commit -qm init &&
  git -C "$T/rel" remote add origin "$T/rel-origin.git" &&
  git -C "$T/rel" push -q origin develop && git -C "$T/rel" push -q origin develop:main &&
  git -C "$T/rel" branch main && git -C "$T/rel" fetch -q origin
}
rel() { (cd "$T/rel" && $SH release.sh "$@"); }
# refs_state: everything a refused release must leave alone.
refs_state() {
  { git -C "$T/rel" for-each-ref; git -C "$T/rel-origin.git" for-each-ref; git -C "$T/rel" status --porcelain
    cat "$T/rel/git-sync" "$T/rel/CHANGELOG.md"; } 2>&1
}
# rel_refuses MSG ARGS...: release.sh exits 1 with MSG on stderr and changes nothing.
rel_refuses() {
  local msg=$1 before rc; shift
  before=$(refs_state)
  rel "$@" >/dev/null 2>"$T/err"; rc=$?
  assert_eq "$rc" 1 "exit status for: $msg" &&
  assert_contains "$(cat "$T/err")" "$msg" &&
  assert_eq "$(refs_state)" "$before" "state after: $msg"
}
test_release_bad_argument() {
  make_release || return 1
  local before; before=$(refs_state)
  rel >/dev/null 2>&1; assert_eq $? 2 &&
  rel huge >/dev/null 2>"$T/err"; assert_eq $? 2 &&
  assert_contains "$(cat "$T/err")" "Usage:" &&
  rel patch minor >/dev/null 2>&1; assert_eq $? 2 &&
  assert_eq "$(refs_state)" "$before"
}
test_release_refuses_wrong_branch() {
  make_release && git -C "$T/rel" checkout -q -b topic &&
  rel_refuses "must run on develop" patch
}
test_release_refuses_dirty_tree() {
  make_release && echo x >> "$T/rel/git-sync" &&
  rel_refuses "not clean" patch
}
test_release_refuses_ahead_of_origin() {
  make_release && git -C "$T/rel" commit -q --allow-empty -m ahead &&
  rel_refuses "not in sync with origin/develop" patch
}
test_release_refuses_behind_origin() {
  make_release && git -C "$T/rel" commit -q --allow-empty -m ahead &&
  git -C "$T/rel" push -q origin develop && git -C "$T/rel" reset -q --hard HEAD~1 &&
  rel_refuses "not in sync with origin/develop" patch
}
test_release_refuses_missing_unreleased() {
  make_release && printf '# Changelog\n\n## v0.3.1 (2026-01-02)\n\n- Older entry.\n' > "$T/rel/CHANGELOG.md" &&
  git -C "$T/rel" commit -qam nochangelog && git -C "$T/rel" push -q origin develop &&
  rel_refuses "no '## Unreleased' section" patch
}
test_release_refuses_empty_unreleased() {
  make_release && printf '# Changelog\n\n## Unreleased\n\n\n## v0.3.1 (2026-01-02)\n\n- Older entry.\n' > "$T/rel/CHANGELOG.md" &&
  git -C "$T/rel" commit -qam empty && git -C "$T/rel" push -q origin develop &&
  rel_refuses "section of CHANGELOG.md is empty" patch
}
test_release_refuses_failing_check() {
  make_release && touch "$T/check-fails" &&
  rel_refuses "the Check failed" patch
}
test_release_cuts_release() {
  make_release || return 1
  out=$(rel minor 2>&1) || { echo "$out"; return 1; }
  assert_contains "$out" "Released git-sync v0.4.0" &&
  assert_eq "$(git -C "$T/rel" log -1 --format=%s)" "release: git-sync v0.4.0" &&
  assert_eq "$(sed -n "s/^GS_VERSION=//p" "$T/rel/git-sync")" "'0.4.0'" &&
  assert_eq "$(git -C "$T/rel" cat-file -t v0.4.0)" tag &&
  assert_eq "$(git -C "$T/rel" rev-parse v0.4.0^{commit})" "$(git -C "$T/rel" rev-parse develop)" &&
  assert_eq "$(git -C "$T/rel" rev-parse main)" "$(git -C "$T/rel" rev-parse develop)" &&
  for r in develop main; do
    assert_eq "$(git -C "$T/rel-origin.git" rev-parse $r)" "$(git -C "$T/rel" rev-parse develop)" || return 1
  done &&
  assert_eq "$(git -C "$T/rel-origin.git" cat-file -t v0.4.0)" tag &&
  assert_eq "$(git -C "$T/rel" status --porcelain)" "" &&
  assert_contains "$(grep -n '' "$T/rel/CHANGELOG.md")" "3:## Unreleased" &&
  assert_contains "$(sed -n 5p "$T/rel/CHANGELOG.md")" "## v0.4.0 ($(date +%Y-%m-%d))" &&
  assert_contains "$(sed -n 7p "$T/rel/CHANGELOG.md")" "- Added a thing." &&
  rel_refuses "the '## Unreleased' section of CHANGELOG.md is empty" patch
}
test_release_bumps_major_and_patch() {
  make_release && rel patch >/dev/null 2>&1 && assert_eq "$(git -C "$T/rel" tag)" v0.3.2 &&
  printf '# Changelog\n\n## Unreleased\n\n- more\n\n## v0.3.2 (2026-01-03)\n\n- x\n' > "$T/rel/CHANGELOG.md" &&
  git -C "$T/rel" commit -qam more && git -C "$T/rel" push -q origin develop &&
  rel major >/dev/null 2>&1 && assert_eq "$(git -C "$T/rel" tag | sort | tr '\n' ' ')" "v0.3.2 v1.0.0 "
}
test_release_verify() {
  make_release && rel minor >/dev/null 2>&1 || return 1
  out=$(rel --verify v0.4.0) && assert_contains "$out" "- Added a thing." &&
  { rel --verify 0.4.0 >/dev/null 2>"$T/err"; assert_eq $? 1; } &&
  assert_contains "$(cat "$T/err")" "not a release tag" &&
  # version mismatch: a tag on a commit whose GS_VERSION differs
  git -C "$T/rel" tag -a v0.9.0 -m x &&
  { rel --verify v0.9.0 >/dev/null 2>"$T/err"; assert_eq $? 1; } &&
  assert_contains "$(cat "$T/err")" "does not match GS_VERSION" &&
  # matching version, but no changelog entry
  sed "s/^GS_VERSION=.*/GS_VERSION='0.9.1'/" "$T/rel/git-sync" > "$T/g" && cp "$T/g" "$T/rel/git-sync" &&
  git -C "$T/rel" commit -qam v091 && git -C "$T/rel" tag -a v0.9.1 -m x &&
  { rel --verify v0.9.1 >/dev/null 2>"$T/err"; assert_eq $? 1; } &&
  assert_contains "$(cat "$T/err")" "no non-empty entry for v0.9.1" &&
  # an empty entry
  printf '## v0.9.2 (2026-02-02)\n\n## v0.3.1 (2026-01-02)\n' >> "$T/rel/CHANGELOG.md" &&
  sed "s/^GS_VERSION=.*/GS_VERSION='0.9.2'/" "$T/rel/git-sync" > "$T/g" && cp "$T/g" "$T/rel/git-sync" &&
  git -C "$T/rel" commit -qam v092 && git -C "$T/rel" tag -a v0.9.2 -m x &&
  { rel --verify v0.9.2 >/dev/null 2>&1; assert_eq $? 1; } &&
  { rel --verify >/dev/null 2>&1; assert_eq $? 2; }
}
test_release_verify_requires_the_tag_to_exist() {
  make_release || return 1
  # HEAD holds a matching version and entry, but no tag exists yet
  rel --verify v0.3.1 >/dev/null 2>"$T/err"; assert_eq $? 1 &&
  assert_contains "$(cat "$T/err")" "tag v0.3.1 does not exist"
}
test_release_refuses_main_checked_out_in_a_worktree() {
  make_release && git -C "$T/rel" worktree add -q "$T/wt" main &&
  rel_refuses "main is checked out in $T/wt" patch
}
# --- runner ---
if [ $# -gt 0 ]; then TESTS="$*"; else
  TESTS=$(grep -E '^test_[a-z0-9_]+\(\)' "$0" | sed 's/().*//')
fi
# One test, output printed in one piece so parallel runs do not interleave.
run_one() {
  if out=$( ( sandbox; "$1" ) 2>&1 ); then r=PASS; else r=FAIL; fi
  printf '%s%s %s\n' "${out:+$out
}" "$r" "$1"; [ "$r" = PASS ]
}
# kill_tree SIG PID: signal PID and all its descendants (no process groups: dash ignores
# `set -m` without a terminal, so groups cannot be relied on).
kill_tree() {
  local sig=$1 all=$2 level=$2 next p
  while [ -n "$level" ]; do
    next=
    for p in $level; do next="$next $(pgrep -P "$p")"; done
    level=$(echo $next)
    all="$all $level"
  done
  kill "-$sig" $all 2>/dev/null
}
# capped_one TEST: run_one in a child with a watchdog (GS_TEST_CAP seconds), so a hung test is killed
# and reported as FAIL instead of blocking the run.
capped_one() {
  local o pid wd rc
  o=$(mktemp "${TMPDIR:-/tmp}/gs-one.XXXXXX") || return 1
  # set -m only so the test starts with SIGINT enabled (a plain background job ignores it);
  # the kill does not rely on it.
  set -m
  GS_TEST_INNER=1 $GS_TEST_RUNNER "$0" --one "$1" >"$o" 2>&1 &
  pid=$!
  set +m
  ( sleep "$GS_TEST_CAP"; : > "$o.timeout"; kill_tree TERM "$pid"; sleep 2; kill_tree KILL "$pid" ) >/dev/null 2>&1 &
  wd=$!
  wait "$pid" 2>/dev/null; rc=$?
  kill_tree TERM "$wd"; wait "$wd" 2>/dev/null
  if [ -e "$o.timeout" ]; then
    sed -e '/^\(PASS\|FAIL\) /d' "$o"
    echo "FAIL $1 (timed out after ${GS_TEST_CAP}s)"; rc=1
  else
    cat "$o"
  fi
  rm -f "$o" "$o.timeout"
  return "$rc"
}
if [ "${1:-}" = --one ]; then
  # GS_TEST_CAP: per-test time limit in seconds (default 300 under GS_TEST_SH, else none; 0 = none)
  : "${GS_TEST_CAP:=$([ -n "${GS_TEST_SH:-}" ] && echo 300 || echo 0)}"
  if [ "$GS_TEST_CAP" -gt 0 ] && [ -z "${GS_TEST_INNER:-}" ]; then capped_one "$2"; else run_one "$2"; fi
  exit
fi
# GS_TEST_SH: the staging dir made while sourcing the helpers is ours to remove.
[ -z "${GS_TEST_SH:-}" ] || trap 'rm -rf "$GS_TEST_STAGE"' EXIT
# Tests run in parallel (GS_TEST_JOBS, default: the CPU count, at most 8: more
# jobs make the process-heavy tests slower than they gain); each has its own sandbox.
JOBS=${GS_TEST_JOBS:-$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4)}
[ -n "${GS_TEST_JOBS:-}" ] || [ "$JOBS" -le 8 ] || JOBS=8
# Results are printed as each test finishes; awk counts them and sets the exit code.
printf '%s\n' $TESTS | xargs -P "$JOBS" -n1 $GS_TEST_RUNNER "$0" --one 2>&1 |
  awk '{ print; fflush() } /^PASS /{ p++ } /^FAIL /{ f++ }
    END { print "passed: " p+0 " failed: " f+0; exit f > 0 }'
