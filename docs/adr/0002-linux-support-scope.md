# Linux support: GNU/procps + systemd only

git-sync runs on macOS and on Linux with GNU coreutils, procps and a systemd user session (systemd >= 240, for the `StandardOutput=append:` agent log). Platform differences are confined to three services: the agent (launchd or a systemd user timer), the notifier (`osascript` or `notify-send`) and the offline check (`route` or `/proc/net`). Everything else is one POSIX `sh` code path that must run under dash and under bash as `sh`.

## Not supported

busybox/Alpine, WSL1, BSDs and other Unixes. `start` and `stop` fail with `unsupported OS`; the offline check counts as online there, so syncing itself still works where the tools exist.

## Why no busybox/Alpine

Its `ps`, `xargs` and other tools differ from the GNU/procps and BSD ones the process-tree reaping and the worker pool rely on. Supporting it would mean a second set of fallbacks to write and test, for a platform that rarely hosts a desktop with personal clones.

## Why no cron

A cron entry has no per-user lifecycle git-sync can query (`status` shows whether the agent is loaded), no run-on-start, and only minute granularity (`sync.period` allows seconds). systemd user timers give all of these, as launchd does on macOS, so both platforms keep the same agent semantics.

## Why OS branches only for the three services

Each of the three has no portable equivalent. Anywhere else, a branch means two behaviors to keep in step, so shared code uses only tools both platforms have. This also keeps the suite honest: tests force the platform with `GIT_SYNC_OS` and stub `systemctl` and `/proc/net`, so the Linux paths run on macOS, and `GS_TEST_SH=/bin/dash` covers the shell.

## Why notifications are best-effort

`notify-send` needs a desktop session bus, which a systemd user service often lacks (a server, a session over ssh, lingering without a login). A missing `notify-send` or bus only logs `notification failed`; a run never fails over it.

## Why no lingering

Enabling lingering changes the machine's login behavior, so git-sync leaves it to the user (`loginctl enable-linger`) and documents it.
