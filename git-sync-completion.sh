# git-sync shell completion with descriptions ("hints") for bash and zsh.
# bash: add to ~/.bashrc:                 . /path/to/git-sync-completion.sh
# zsh:  add to ~/.zshrc after compinit:   . /path/to/git-sync-completion.sh

# ---- hints (shared by both shells) ----

# __git_sync_hint WORD DESC: prints one candidate line.
__git_sync_hint() { printf '%s\t%s\n' "$1" "$2"; }

# __git_sync_repos: one candidate per listed repo; silent if there is no config yet.
__git_sync_repos() {
  local r
  git config -f "${GIT_SYNC_HOME:-$HOME/.git-sync}/config" --get-all sync.repo 2>/dev/null |
    while IFS= read -r r; do __git_sync_hint "$r" "listed repo"; done
}

# __git_sync_roots: one candidate per watched root; silent if there is no config yet.
__git_sync_roots() {
  local r
  git config -f "${GIT_SYNC_HOME:-$HOME/.git-sync}/config" --get-all sync.root 2>/dev/null |
    while IFS= read -r r; do __git_sync_hint "$r" "watched root"; done
}

# __git_sync_scan_dir_flags WORD...: scans the words typed after "install" or
# "uninstall". Sets __gs_root and __gs_watch (1 if given) and __gs_dir (1 if a
# <dir>/<target> was typed). Typed short flags and clusters (-r, -w, -rw) count
# as their long forms.
__git_sync_scan_dir_flags() {
  local a dd=0
  __gs_root=0 __gs_watch=0 __gs_dir=0
  for a in "$@"; do
    if [ "$dd" -eq 1 ]; then __gs_dir=1; continue; fi
    case $a in
      --) dd=1 ;;
      --root) __gs_root=1 ;;
      --watch) __gs_watch=1 ;;
      --*) ;;
      -*) case $a in *r*) __gs_root=1 ;; esac; case $a in *w*) __gs_watch=1 ;; esac ;;
      *) __gs_dir=1 ;;
    esac
  done
}

# __git_sync_install_args WORD...: hints for the words after "install".
__git_sync_install_args() {
  local root_hint="Install every repo directly inside <dir> now"
  local watch_hint="Watch <dir>: its repos are installed at every sync --all"
  __git_sync_scan_dir_flags "$@"
  if [ "$__gs_root" -eq 0 ] && [ "$__gs_watch" -eq 0 ]; then
    [ "$__gs_dir" -eq 0 ] || return 0
    __git_sync_hint --root "$root_hint"
    __git_sync_hint --watch "$watch_hint"
    echo @dirs
    return 0
  fi
  if [ "$__gs_root" -eq 0 ]; then __git_sync_hint --root "$root_hint"; fi
  if [ "$__gs_watch" -eq 0 ]; then __git_sync_hint --watch "$watch_hint"; fi
  if [ "$__gs_dir" -eq 0 ]; then echo @dirs; fi
}

# __git_sync_uninstall_args WORD...: hints for the words after "uninstall". A
# repo only when no flag or directory is given; watched roots for -w without
# -r, else a directory.
__git_sync_uninstall_args() {
  __git_sync_scan_dir_flags "$@"
  if [ "$__gs_dir" -eq 1 ] && [ "$__gs_root" -eq 0 ] && [ "$__gs_watch" -eq 0 ]; then return 0; fi
  if [ "$__gs_root" -eq 0 ]; then __git_sync_hint --root "Uninstall every listed repo directly inside <dir>"; fi
  if [ "$__gs_watch" -eq 0 ]; then __git_sync_hint --watch "Stop watching <dir>, keeping its repos"; fi
  [ "$__gs_dir" -eq 0 ] || return 0
  if [ "$__gs_root" -eq 0 ] && [ "$__gs_watch" -eq 0 ]; then
    __git_sync_repos
  elif [ "$__gs_root" -eq 0 ]; then
    __git_sync_roots
  else
    echo @dirs
  fi
}

# __git_sync_keys: settable config keys (sync.repo, sync.root and sync.exclude
# are managed by install/uninstall).
__git_sync_keys() {
  __git_sync_hint sync.period "Agent run interval (global)"
  __git_sync_hint sync.mode "What a sync does"
  __git_sync_hint sync.branches "Branches to fast-forward"
  __git_sync_hint sync.ffCheckedOut "Fast-forward checked-out branches too"
  __git_sync_hint sync.fetchTimeout "Longest one fetch from one remote may run"
  __git_sync_hint sync.jobs "Repos synced in parallel (global)"
  __git_sync_hint sync.jitter "Random delay before each repo (global)"
  __git_sync_hint sync.disableOfflineCheck "Sync even without a default route (global)"
  __git_sync_hint log.maxSize "Log rotation size (global)"
  __git_sync_hint notify.enabled "Send notifications (global)"
  __git_sync_hint notify.events "Events that notify (global)"
  __git_sync_hint update.check "Look up the latest release daily in job runs (global)"
}

# __git_sync_values KEY: value candidates, or an @msg hint for free-form values.
__git_sync_values() {
  case $1 in
    sync.mode)
      __git_sync_hint maintain-only "Only housekeeping"
      __git_sync_hint maintain-and-fetch "Fetch all remotes, then housekeeping"
      __git_sync_hint fast-forward "Fetch, fast-forward selected branches, housekeeping" ;;
    sync.ffCheckedOut|sync.disableOfflineCheck|notify.enabled|update.check)
      __git_sync_hint true "Enable"
      __git_sync_hint false "Disable" ;;
    notify.events)
      __git_sync_hint blocked "A repo gained a new blocker"
      __git_sync_hint finished "Run summary counts"
      __git_sync_hint update "A newer release is available" ;;
    sync.period) __git_sync_hint @msg "number with optional s/m/h, at least 60s (e.g. 20m)" ;;
    sync.fetchTimeout) __git_sync_hint @msg "number with optional s/m/h, 30s to 1h (e.g. 5m)" ;;
    sync.branches) __git_sync_hint @msg "space-separated branch names" ;;
    sync.jobs) __git_sync_hint @msg "repos synced in parallel, 1-64" ;;
    sync.jitter) __git_sync_hint @msg "max random delay in seconds, 0-60" ;;
    log.maxSize) __git_sync_hint @msg "number with optional K/M/G (e.g. 3M)" ;;
  esac
}

# __git_sync_longs WORD: a typed option as long options, space separated:
# --all stays, -avl becomes --all --verbose --list-order. Unknown letters vanish.
__git_sync_longs() {
  local rest c
  case $1 in
    --*) echo "$1"; return 0 ;;
  esac
  rest=${1#-}
  while [ -n "$rest" ]; do
    c=${rest%"${rest#?}"}
    rest=${rest#?}
    case $c in
      a) printf '%s ' --all ;;
      v) printf '%s ' --verbose ;;
      l) printf '%s ' --list-order ;;
      g) printf '%s ' --global ;;
      u) printf '%s ' --unset ;;
    esac
  done
  echo
}

# __git_sync_hints WORD...: WORDs are the words after "git-sync", excluding the
# one being completed. Prints one hint per line, unfiltered:
#   <word><TAB><description>   candidate
#   @dirs                      complete directory paths
#   @msg<TAB><text>            free-form value; show <text>
__git_sync_hints() {
  local cmd a key= npos=0 has_unset=0 st_all st_path flags
  if [ $# -eq 0 ]; then
    __git_sync_hint install "Add a repo, or every repo in a folder, to the sync list"
    __git_sync_hint uninstall "Remove a repo, or every repo in a folder, from the sync list, or stop watching a folder"
    __git_sync_hint list "List synced repos, watched roots and exclusions"
    __git_sync_hint status "Show the sync status of one repo or of all repos"
    __git_sync_hint start "Load the agent"
    __git_sync_hint stop "Unload the agent"
    __git_sync_hint config "Show or change configuration"
    __git_sync_hint sync "Sync one repo or all listed repos"
    __git_sync_hint notifications "Show or toggle notifications"
    __git_sync_hint update "Update to the latest release, if newer"
    __git_sync_hint --version "Show the installed release"
    __git_sync_hint help "Show this help, or the help of a command"
    return 0
  fi
  cmd=$1; shift
  case $cmd in
    install)
      __git_sync_install_args "$@" ;;
    uninstall)
      __git_sync_uninstall_args "$@" ;;
    sync)
      if [ $# -eq 0 ]; then
        __git_sync_hint --all "Sync every listed repo"
        __git_sync_repos
      fi ;;
    status)
      # <path> and --all exclude each other; -l (--list-order) is for --all only.
      st_all=0; st_path=0; flags=
      for a in "$@"; do
        case $a in
          --) ;;
          -?*) flags="$flags $(__git_sync_longs "$a")" ;;
          *) st_path=1 ;;
        esac
      done
      case " $flags " in *" --all "*) st_all=1 ;; esac
      if [ "$st_all" -eq 0 ] && [ "$st_path" -eq 0 ]; then __git_sync_hint --all "Status of every listed repo"; fi
      if [ "$st_all" -eq 1 ]; then
        case " $flags " in *" --verbose "*) ;; *) __git_sync_hint --verbose "Full per-repo detail" ;; esac
        case " $flags " in *" --list-order "*) ;; *) __git_sync_hint --list-order "Keep sync-list order" ;; esac
      elif [ "$st_path" -eq 0 ]; then
        echo @dirs
      fi ;;
    config)
      flags=
      for a in "$@"; do
        case $a in
          --) ;;
          -?*) flags="$flags $(__git_sync_longs "$a")" ;;
          *) npos=$((npos + 1)); if [ "$npos" -eq 1 ]; then key=$a; fi ;;
        esac
      done
      case " $flags " in *" --unset "*) has_unset=1 ;; esac
      if [ "$npos" -eq 0 ]; then
        case " $flags " in *" --global "*) ;; *) __git_sync_hint --global "Global config, not this repo" ;; esac
        case " $flags " in *" --unset "*) ;; *) __git_sync_hint --unset "Revert key to the next level" ;; esac
        __git_sync_keys
      elif [ "$npos" -eq 1 ] && [ "$has_unset" -eq 0 ]; then
        __git_sync_values "$key"
      fi ;;
    update)
      case " $* " in *" --yes "*|*" -y "*) ;; *) __git_sync_hint --yes "Do not ask before updating" ;; esac ;;
    list)
      if [ $# -eq 0 ]; then __git_sync_hint --watched "Only the watched roots"; fi ;;
    notifications)
      if [ $# -eq 0 ]; then
        __git_sync_hint enable "Turn notifications on"
        __git_sync_hint disable "Turn notifications off"
      fi ;;
  esac
  return 0
}

# ---- shell frontends ----
if [ -n "${ZSH_VERSION-}" ]; then
  _git_sync_zsh() {
    # extendedglob: _describe needs it to split "word:desc" (compsys sets it).
    emulate -L zsh -o extendedglob
    local line msg= dirs=0 ret=1
    local -a cands
    for line in "${(@f)$(__git_sync_hints "${(@)words[2,CURRENT-1]}")}"; do
      case $line in
        @dirs) dirs=1 ;;
        @msg*) msg=${line#*$'\t'} ;;
        ?*) cands+=("${${line%%$'\t'*}//:/\\:}:${line#*$'\t'}") ;;
      esac
    done
    (( ${#cands} )) && _describe -t hints 'git-sync' cands && ret=0
    (( dirs )) && _files -/ && ret=0
    [[ -n $msg ]] && _message "$msg" && ret=0
    return ret
  }
  if (( $+functions[compdef] )); then
    compdef _git_sync_zsh git-sync
  else
    echo "git-sync: completion needs compinit; source it after compinit" >&2
  fi
elif [ -n "${BASH_VERSION-}" ]; then
  # Several matches are listed as "word  -- description"; a single match is
  # inserted bare. Empty COMPREPLY falls back to filenames (-o default).
  # Not named _git_sync: git's own completion calls _git_<sub> for "git sync".
  # bash >= 4 splits COMP_WORDS at ":" (COMP_WORDBREAKS; 3.2 does not): rejoin
  # pieces with no whitespace between them in COMP_LINE. Sets cw (words up to
  # the cursor, current last).
  __git_sync_bash_words() {
    local rest=${COMP_LINE:0:COMP_POINT} i w glued
    cw=()
    for (( i = 0; i <= COMP_CWORD; i++ )); do
      w=${COMP_WORDS[i]} glued=1
      if [[ $rest == [[:space:]]* ]]; then glued=0; rest=${rest#"${rest%%[![:space:]]*}"}; fi
      rest=${rest#"$w"}
      if (( i > 0 && glued )) && [[ $w == :* || ${cw[${#cw[@]}-1]} == *: ]]; then
        cw[${#cw[@]}-1]+=$w
      else
        cw+=("$w")
      fi
    done
  }
  __git_sync_bash() {
    local -a cw
    __git_sync_bash_words
    local cur=${cw[${#cw[@]}-1]} line word max=0 dirs=0 i pre=
    local -a words=() descs=()
    # Readline replaces only the text after the last ":" (COMP_WORDBREAKS),
    # so replies must drop the part of cur up to it.
    if [[ $cur == *:* && $COMP_WORDBREAKS == *:* ]]; then pre=${cur%"${cur##*:}"}; fi
    while IFS= read -r line; do
      case $line in
        @dirs) dirs=1 ;;
        @msg*) ;;
        *)
          printf -v word '%q' "${line%%$'\t'*}"
          [[ $word == "$cur"* ]] || continue
          word=${word#"$pre"}
          words+=("$word"); descs+=("${line#*$'\t'}")
          if (( ${#word} > max )); then max=${#word}; fi ;;
      esac
    done < <(__git_sync_hints "${cw[@]:1:${#cw[@]}-2}")
    COMPREPLY=()
    if (( dirs )) && [[ $cur != -* ]]; then return 0; fi
    if (( ${#words[@]} == 1 )); then COMPREPLY=("${words[0]}"); return 0; fi
    for i in "${!words[@]}"; do
      COMPREPLY+=("$(printf '%-*s  -- %s' "$max" "${words[i]}" "${descs[i]}")")
    done
  }
  complete -o default -F __git_sync_bash git-sync
fi
