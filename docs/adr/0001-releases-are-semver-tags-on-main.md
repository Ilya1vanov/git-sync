# Releases are semver tags on `main`, discovered with `git ls-remote`

A release is an annotated `vX.Y.Z` tag on `main`. `main` moves only by release (`sh release.sh`); day-to-day work lands on `develop`. Anything that needs the latest release lists tags with `git ls-remote --tags`.

## Why not the GitHub API

Reading releases from the API needs JSON parsing in POSIX `sh`, is rate limited for unauthenticated callers, and needs `curl`. `git ls-remote` needs only git, which git-sync already requires, and works against any remote.

## Why tags, not Release objects

`release.sh` runs the Check before it creates the tag, so every tag has passed the Check before it was pushed. A GitHub Release page is cosmetic: it can be missing, edited or created by hand, so it never decides what the latest release is.
