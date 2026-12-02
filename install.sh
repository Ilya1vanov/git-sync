#!/bin/sh
# Sets up (or updates) git-sync in ${PREFIX:-$HOME/.local/bin} and its shell
# completion (bash, zsh) in ${XDG_DATA_HOME:-$HOME/.local/share}/git-sync.
#
# Dev mode, when run as a file named install.sh with git-sync beside it
# (`sh install.sh` in a clone): sets up those files.
# One-liner mode, otherwise (`curl ... | sh`, `sh < install.sh`): downloads the
# GitHub archive of ${GIT_SYNC_REF:-main} (a branch or a release tag);
# GIT_SYNC_ARCHIVE_URL replaces the archive URL (for tests), and
# GIT_SYNC_ARCHIVE_LABEL the URL shown in the "Downloading" line (`update` sets it
# to the release's archive URL, as it hands over a local copy).
#
# Everything is downloaded and staged before any file is replaced. A loaded
# agent is restarted onto the new copy; an unloaded one is not started.
# The whole script is one function, so a truncated download runs nothing.
set -u

main() {
  local mode src bin hints new old loaded=0 old_agent= self profile
  bin=${PREFIX:-$HOME/.local/bin}/git-sync
  hints=${XDG_DATA_HOME:-$HOME/.local/share}/git-sync/git-sync-completion.sh
  TMP=
  STAGED_BIN=$bin.tmp.$$ STAGED_HINTS=$hints.tmp.$$
  trap cleanup EXIT
  trap 'exit 1' HUP INT TERM

  case "$0" in
    install.sh|*/install.sh)
      if [ -r "$0" ] && [ -f "$(dirname "$0")/git-sync" ]; then mode=dev; else mode=oneliner; fi ;;
    *) mode=oneliner ;;
  esac
  if [ "$mode" = dev ]; then
    src=$(cd -P "$(dirname "$0")" && pwd) || die "cannot resolve $(dirname "$0")"
  else
    download "${GIT_SYNC_ARCHIVE_URL:-https://github.com/Ilya1vanov/git-sync/archive/${GIT_SYNC_REF:-main}.tar.gz}"
    src=$TMP/src
  fi
  [ -f "$src/git-sync" ] && [ -f "$src/git-sync-completion.sh" ] ||
    die "git-sync or git-sync-completion.sh missing in $src"

  mkdir -p "$(dirname "$bin")" "$(dirname "$hints")" || die "cannot create the setup directories"
  cp "$src/git-sync" "$bin.tmp.$$" || die "cannot write $bin"
  chmod 755 "$bin.tmp.$$" || die "cannot write $bin"
  cp "$src/git-sync-completion.sh" "$hints.tmp.$$" && chmod 644 "$hints.tmp.$$" || die "cannot write $hints"
  new=$("$bin.tmp.$$" --version) || die "cannot run the downloaded git-sync"
  new=${new#git-sync }

  # The previous setup: its version, and whether the agent runs (and from where).
  if [ -f "$bin" ]; then
    old=$("$bin" --version 2>/dev/null) || old=
    case "$old" in "git-sync "*) old=${old#git-sync } ;; *) old=unknown ;; esac
  else
    old=
  fi
  case "${GIT_SYNC_OS:-$(uname -s 2>/dev/null)}" in
    Linux)
      if "${GIT_SYNC_SYSTEMCTL:-systemctl}" --user is-active --quiet git-sync.timer >/dev/null 2>&1; then
        loaded=1
        old_agent=$(sed -n -E 's/^ExecStart="(([^"\\]|\\.)*)".*/\1/p' \
          "${GIT_SYNC_AGENTS_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user}/git-sync.service" 2>/dev/null |
          sed -e 's/\\\(.\)/\1/g' -e 's/%%/%/g' -e 's/\$\$/$/g') || old_agent=
      fi ;;
    *)
      if "${GIT_SYNC_LAUNCHCTL:-launchctl}" print "gui/$(id -u)/com.git-sync.agent" >/dev/null 2>&1; then
        loaded=1
        old_agent=$(plutil -extract ProgramArguments.0 raw \
          "${GIT_SYNC_AGENTS_DIR:-$HOME/Library/LaunchAgents}/com.git-sync.agent.plist" 2>/dev/null) || old_agent=
      fi ;;
  esac

  mv -f "$bin.tmp.$$" "$bin" && mv -f "$hints.tmp.$$" "$hints" || die "cannot replace $bin or $hints"
  if [ -z "$old" ]; then
    echo "Set up git-sync $new in $bin and $hints"
  elif [ "$old" = "$new" ]; then
    echo "git-sync ${new%% *} is up to date (reinstalled)"
  elif [ "$mode" = oneliner ] && is_release_ref "${GIT_SYNC_REF:-main}" && is_newer "$new" "$old"; then
    echo "git-sync updated $old → $new"
  else
    echo "git-sync changed $old → $new"
  fi

  if [ "$loaded" = 1 ]; then
    self=$(cd -P "$(dirname "$bin")" && pwd)/git-sync
    echo "Reloading the agent onto $self"
    "$bin" start || die "cannot reload the agent; run 'git-sync start'"
    if [ -n "$old_agent" ] && [ "$old_agent" != "$self" ] && [ -e "$old_agent" ]; then
      echo "Note: the agent ran $old_agent before; that copy still exists. Delete it if you no longer need it."
    fi
  fi
  case ":${PATH-}:" in
    *":$(dirname "$bin"):"*) ;;
    *)
      # the profile the login shell reads: zsh's, bash's own if it exists, else ~/.profile
      case ${SHELL-} in
        */zsh) profile=.zprofile ;;
        */bash) if [ -e "$HOME/.bash_profile" ]; then profile=.bash_profile; else profile=.profile; fi ;;
        *) profile=.profile ;;
      esac
      echo "$(dirname "$bin") is not in your PATH. Add this line to ~/$profile, then open a new login shell:"
      echo "  export PATH=\"$(dirname "$bin"):\$PATH\"" ;;
  esac
  [ -z "$old" ] || return 0
  echo "Optional completion: add this line to ~/.bashrc, or to ~/.zshrc after compinit:"
  echo "  [ -f \"$hints\" ] && . \"$hints\""
  echo "Next: run 'git-sync install' inside a repo, then 'git-sync start'."
}

# is_release_ref REF: REF is a release tag vN.N.N, or main (which moves only by release).
is_release_ref() {
  [ "$1" = main ] || printf '%s\n' "$1" | grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+$'
}

# is_newer A B: A and B are versions N.N.N and A is the newer one.
is_newer() {
  awk -v a="$1" -v b="$2" 'BEGIN {
    if (a !~ /^[0-9]+\.[0-9]+\.[0-9]+$/ || b !~ /^[0-9]+\.[0-9]+\.[0-9]+$/) exit 1
    split(a, x, "."); split(b, y, ".")
    for (i = 1; i <= 3; i++) { if (x[i] + 0 > y[i] + 0) exit 0; if (x[i] + 0 < y[i] + 0) exit 1 }
    exit 1 }'
}

die() { echo "install.sh: $*" >&2; exit 1; }

# Removes staged files that were not moved into place, and the download dir.
cleanup() {
  rm -f "$STAGED_BIN" "$STAGED_HINTS"
  [ -z "$TMP" ] || rm -rf "$TMP"
}

# download URL: fetches and extracts the archive into $TMP/src. Fails before
# anything is changed.
download() {
  TMP=$(mktemp -d "${TMPDIR:-/tmp}/git-sync-setup.XXXXXX") || die "cannot create a temp dir"
  echo "Downloading ${GIT_SYNC_ARCHIVE_LABEL:-$1}"
  curl -fsSL "$1" -o "$TMP/archive.tar.gz" || die "download failed: $1 (nothing changed)"
  mkdir "$TMP/src" && tar -xzf "$TMP/archive.tar.gz" -C "$TMP/src" --strip-components 1 ||
    die "cannot extract $1 (nothing changed)"
}

main "$@"
