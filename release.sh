#!/bin/sh
# Cuts a git-sync release, or verifies a release tag.
#
#   sh release.sh <major|minor|patch>   run from a clean, pushed `develop`
#   sh release.sh --verify vX.Y.Z       check a tag against GS_VERSION and CHANGELOG.md
#
# A release renames `## Unreleased` in CHANGELOG.md to `## vX.Y.Z (date)`, bumps
# GS_VERSION in git-sync, commits `release: git-sync vX.Y.Z`, tags it (annotated),
# fast-forwards `main` and pushes develop, main and the tag. It writes no prose:
# the changelog entry is written beforehand as normal work on develop. It leaves
# an empty `## Unreleased` heading above the new entry, so the next release
# refuses until a new entry is written.
# Every precondition is checked before anything is changed.
set -u

die() { echo "release.sh: $*" >&2; exit 1; }
usage() {
  echo "Usage: sh release.sh <major|minor|patch>" >&2
  echo "       sh release.sh --verify vX.Y.Z" >&2
  exit 2
}

# section FILE HEADING: prints the body of the changelog section whose heading
# line starts with HEAD, up to the next `## ` heading.
section() {
  awk -v pat="$2" '
    /^## / { if (on) exit; on = (index($0, pat) == 1); next }
    on { print }
  ' "$1"
}
# has_text: succeeds when stdin holds a non-blank line.
has_text() { grep -q '[^[:space:]]'; }

# version_in FILE: prints the GS_VERSION literal.
version_in() { sed -n "s/^GS_VERSION='\([0-9]*\.[0-9]*\.[0-9]*\)'\$/\1/p" "$1"; }

# verify TAG [REF]: REF (default: the tag itself, which must exist) holds a
# GS_VERSION equal to TAG and a non-empty changelog entry; prints the entry.
# Only the release flow passes REF=HEAD, to check the commit before tagging it.
verify() {
  local tag=$1 ref=${2:-} v entry
  case "$tag" in
    v[0-9]*.[0-9]*.[0-9]*) ;;
    *) die "not a release tag: $tag (expected vX.Y.Z)" ;;
  esac
  case "${tag#v}" in *[!0-9.]*) die "not a release tag: $tag (expected vX.Y.Z)" ;; esac
  if [ -z "$ref" ]; then
    git rev-parse -q --verify "refs/tags/$tag" >/dev/null || die "tag $tag does not exist"
    ref=$tag
  fi
  git show "$ref:git-sync" > "$VTMP/git-sync" 2>/dev/null || die "no git-sync at $ref"
  git show "$ref:CHANGELOG.md" > "$VTMP/CHANGELOG.md" 2>/dev/null || die "no CHANGELOG.md at $ref"
  v=$(version_in "$VTMP/git-sync")
  [ "$v" = "${tag#v}" ] || die "$tag does not match GS_VERSION in git-sync (${v:-none})"
  entry=$(section "$VTMP/CHANGELOG.md" "## $tag (")
  printf '%s\n' "$entry" | has_text || die "CHANGELOG.md has no non-empty entry for $tag"
  echo "## $tag"
  printf '%s\n' "$entry"
}

main() {
  local bump cur major minor patch new tag check branch
  [ $# -ge 1 ] || usage
  VTMP=$(mktemp -d "${TMPDIR:-/tmp}/git-sync-release.XXXXXX") || die "cannot create a temp dir"
  trap 'rm -rf "$VTMP"' EXIT
  trap 'exit 1' HUP INT TERM
  cd "$(dirname "$0")" || die "cannot enter $(dirname "$0")"

  if [ "$1" = --verify ]; then
    [ $# -eq 2 ] || usage
    verify "$2"
    return
  fi
  [ $# -eq 1 ] || usage
  bump=$1
  case "$bump" in major|minor|patch) ;; *) usage ;; esac

  git rev-parse --git-dir >/dev/null 2>&1 || die "not in a git repository"
  branch=$(git symbolic-ref -q --short HEAD) || branch=
  [ "$branch" = develop ] || die "must run on develop (on ${branch:-a detached HEAD})"
  [ -z "$(git status --porcelain)" ] || die "the working tree is not clean"
  git fetch -q origin || die "cannot fetch origin"
  git rev-parse -q --verify refs/remotes/origin/develop >/dev/null || die "origin has no develop branch"
  [ "$(git rev-parse HEAD)" = "$(git rev-parse refs/remotes/origin/develop)" ] ||
    die "develop is not in sync with origin/develop (push or pull first)"
  if git rev-parse -q --verify refs/heads/main >/dev/null; then
    git merge-base --is-ancestor main HEAD || die "main is not an ancestor of develop; it cannot be fast-forwarded"
  fi
  if git rev-parse -q --verify refs/remotes/origin/main >/dev/null; then
    git merge-base --is-ancestor refs/remotes/origin/main HEAD ||
      die "origin/main is not an ancestor of develop; it cannot be fast-forwarded"
  fi
  git worktree list --porcelain | awk '
    /^worktree / { w = substr($0, 10) } $1 == "branch" && $2 == "refs/heads/main" { print w; exit }' > "$VTMP/main-wt"
  [ ! -s "$VTMP/main-wt" ] ||
    die "main is checked out in $(cat "$VTMP/main-wt"); release.sh moves it with update-ref (check out another branch there first)"
  [ -f CHANGELOG.md ] || die "CHANGELOG.md is missing"
  grep -q '^## Unreleased$' CHANGELOG.md || die "CHANGELOG.md has no '## Unreleased' section"
  section CHANGELOG.md '## Unreleased' | has_text || die "the '## Unreleased' section of CHANGELOG.md is empty"

  cur=$(version_in git-sync)
  [ -n "$cur" ] || die "cannot read GS_VERSION from git-sync"
  IFS=. read -r major minor patch <<EOF2
$cur
EOF2
  case "$bump" in
    major) major=$((major + 1)); minor=0; patch=0 ;;
    minor) minor=$((minor + 1)); patch=0 ;;
    patch) patch=$((patch + 1)) ;;
  esac
  new=$major.$minor.$patch
  tag=v$new
  ! git rev-parse -q --verify "refs/tags/$tag" >/dev/null || die "tag $tag already exists"
  ! git ls-remote --exit-code --tags origin "refs/tags/$tag" >/dev/null 2>&1 || die "tag $tag already exists on origin"

  check=$(sed -n 's/^check: *//p' docs/agents/git.md 2>/dev/null | sed -n 1p)
  [ -n "$check" ] || die "no 'check:' command in docs/agents/git.md"
  echo "Running the Check: $check"
  sh -c "$check" || die "the Check failed (nothing changed)"
  [ -z "$(git status --porcelain)" ] || die "the Check left the working tree dirty (nothing committed)"

  # Every precondition holds: from here on, change things.
  awk -v t="$tag" -v d="$(date +%Y-%m-%d)" '
    /^## Unreleased$/ { print; print ""; print "## " t " (" d ")"; next }
    { print }
  ' CHANGELOG.md > "$VTMP/CHANGELOG.md" && cat "$VTMP/CHANGELOG.md" > CHANGELOG.md || die "cannot write CHANGELOG.md"
  sed "s/^GS_VERSION=.*/GS_VERSION='$new'/" git-sync > "$VTMP/git-sync" &&
    cat "$VTMP/git-sync" > git-sync || die "cannot write git-sync"
  git commit -qam "release: git-sync $tag" || die "cannot commit"
  verify "$tag" HEAD >/dev/null || die "verification of $tag failed (release commit left on develop, not tagged)"
  git tag -a "$tag" -m "git-sync $tag" || die "cannot tag $tag"
  git update-ref refs/heads/main HEAD || die "cannot fast-forward main"
  git push -q --atomic origin develop main "refs/tags/$tag" || die "push failed; the release commit, tag and main exist locally"
  echo "Released git-sync $tag"
}

main "$@"
