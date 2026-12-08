# Linux Cleaner Runbook

## Documentation layout

Scheduling examples live in this `RUNBOOK.md` plus `examples/systemd/` and `examples/linux-cleaner.env.example`. README links here instead of duplicating full crontab blocks.

## Table of contents

1. Unattended operations contract
2. Cron recipes
3. systemd user timers
4. Environment recipes
5. Appendix: example files

## Unattended operations contract

Scheduler-safe defaults: use `--force` for non-interactive purge; pair `--trash` cleans with `--purge-sessions older-than:DAYS` (or `max-size:SIZE` for a disk budget), or let the cleanup run enforce retention itself with `--trash-keep-days DAYS`, `--trash-max-size SIZE`, `--trash-keep-latest N`, and/or `--trash-free-goal SIZE`. Danger tier requires explicit `--yes-danger` / `LINUX_CLEANER_YES_DANGER=1` and must never be default-scheduled.

Config resolution: `-c` / `LINUX_CLEANER_CONFIG`, XDG user config, `/etc/linux-cleaner/cleaner.conf`, script-adjacent `cleaner.conf`.

Validate a config without disk analysis (CI / packager gate):

```sh
cleaner --check-config --config /path/to/cleaner.conf
```

Exit codes: skips exit 0; failed operations exit 1, as does a mutating run that cannot acquire the lock within its configured wait (zero by default); an interrupted cleanup exits 130 (SIGINT) or 143 (SIGTERM) after saving its partial report (see [Exit status](docs/cli-reference.md#exit-status)).

Scheduled mutations may opt in to bounded lock contention waiting with
`LINUX_CLEANER_LOCK_WAIT=30` in their existing environment profile, or
`--lock-wait 30` on a command. Unset/empty means `0`, preserving fail-fast behavior.
The retention unit reads no profile, so its command line already waits up to
`--lock-wait 3600` seconds for a cleanup that still holds the lock.
Use literal decimal seconds `0..2147483647` (leading zeros allowed); last CLI
value overrides inherited input. A positive wait requires `flock`. Timeout exits
`1` before target/session/report/log effects; lock-file opening may still occur.
Add `--skip-if-locked` (or `LINUX_CLEANER_SKIP_IF_LOCKED=1` in the environment
profile) to turn a lock that stays busy—immediately, or after `--lock-wait`
expires—into a clean exit `0` (`Skipped: another linux-cleaner run holds the lock (<path>).`
on stderr) instead of `1`, without touching targets, sessions, logs, notifications,
or `last-report.txt` (so `--report --check-health SECONDS` still ages out
persistent contention).
Dry-run, inventory, report, check-config and init-config never acquire or wait.

## Cron: daily cleanup

```cron
0 3 * * * LINUX_CLEANER_FORCE=1 cleaner --clean --force
```

The systemd units run at idle CPU and IO priority (`Nice=19`, `IOSchedulingClass=idle`) and are bounded by `TimeoutStartSec=2h`: a hung run gets `SIGTERM` and the unit fails (non-zero exit, shown by `systemctl --user status`) instead of blocking later timer slots. A cleanup stopped during its cleanup phase also saves an `Interrupted: SIGTERM` result report. For the same under cron, prefix the command with `timeout 2h nice -n 19 ionice -c 3`.

Permanent deletion of safe targets. Quarantine is opt-in and must be paired with the retention purge below, or carry its own retention:

```cron
0 3 * * * LINUX_CLEANER_FORCE=1 LINUX_CLEANER_TRASH=1 cleaner --clean --trash --force
0 3 * * * LINUX_CLEANER_FORCE=1 cleaner --clean --trash --force --trash-keep-days 30
0 3 * * * LINUX_CLEANER_FORCE=1 cleaner --clean --trash --force --trash-keep-latest 14
```

To clean only under disk pressure, schedule an hourly run with `--min-free SIZE` (or `LINUX_CLEANER_MIN_FREE`); free space is measured on the filesystem holding `HOME` by default, and runs at or above `SIZE` free skip with exit `0`:

```cron
0 * * * * LINUX_CLEANER_FORCE=1 cleaner --clean --force --min-free 10G
```

For build caches on another filesystem, add `--min-free-path /absolute/build-cache` (or `LINUX_CLEANER_MIN_FREE_PATH`). It accepts an absolute existing file or directory, requires `--min-free` or its environment mirror, and only selects the pressure probe; target selection stays unchanged. Relative or missing paths exit `1`; a failed free-space probe warns and cleanup proceeds. Both options refuse read-only and session modes (including `--hold-session`/`--release-session`) and are repeated in a dry-run `Next:` command when cleanup would run.

To keep repeated cron, `Persistent=true` timer, package-hook, or hourly `--min-free` invocations idempotent without suppressing retries after failures, add `--min-interval SECONDS` (or `LINUX_CLEANER_MIN_INTERVAL=86400`; `0` disables; keep `SECONDS` below the schedule period, since the report is stamped when a run finishes and a 24 h value on a daily timer skips every other day). When `last-report.txt` records a completed successful cleanup (`failed=0`, not interrupted, no retention failure) less than `SECONDS` old, cleanup skips with exit `0` while leaving targets, `last-report.txt`, and cleanup metrics untouched; failed, interrupted, incomplete, `--max-duration`-stopped (`Budget stopped: true`), or prior skip-gate reports do not suppress the next run.

## Cron: retention purge

```cron
0 4 * * 0 cleaner --purge-sessions older-than:30 --force
```

Recommended DAY values: 30 (default), 7 (aggressive small disks). Exits 0 when no sessions match. Purge is irreversible.

To cap the disk quarantine holds instead of its age, keep the newest sessions within a size budget:

```cron
0 4 * * 0 cleaner --purge-sessions max-size:5G --force
```

## Cron: monitoring dry-run

```cron
0 */6 * * * LINUX_CLEANER_JSON=1 cleaner --quiet --dry-run
```

## Cron: quarantine inventory (JSON)

```cron
0 */6 * * * cleaner --list-sessions --json
```

Use this to watch session growth under trash mode before retention runs. `LINUX_CLEANER_JSON=1` is also valid with mutating `--clean`/`--force` cleanup runs (printing the saved `--report --json` object on stdout and all other output on stderr; not `--interactive`), `--list-sessions`, `--list-targets`, `--report`, `--doctor`, `--check-config`, `--restore SESSION --dry-run`, or `--purge-sessions SELECTOR --dry-run` (not only cleanup dry-run).

Outside-HOME package-cache targets (e.g. `/var/cache/pacman/pkg`) are allowed. They are medium risk, so the safe-tier timer does not select them; pass `--risk medium`. They need root, and a target is skipped when privileges are not available. `LINUX_CLEANER_ALLOW_OUTSIDE_HOME` and `--allow-outside-home` are deprecated and have no effect.

## systemd user timers

`make install` places the units on the systemd user path (`$PREFIX/lib/systemd/user`) and does not enable them. A checkout that is not installed can instead copy units from `examples/systemd/` to `~/.config/systemd/user/`. Run `cleaner --init-env` (or `cleaner --init-env --trash` to enable `LINUX_CLEANER_TRASH=1` and `LINUX_CLEANER_TRASH_KEEP_DAYS=30` directly, plus `--risk LEVEL`, `--min-reclaim SIZE`, `--max-reclaim SIZE`, `--min-free SIZE`, `--free-goal SIZE`, `--min-interval SECONDS`, `--min-age DAYS`, `--action-timeout SECONDS`, `--max-duration SECONDS`, `--no-sudo`, `--notify`, `--fail-fast`, `-q`/`--quiet`, `--debug`, `--skip-actions`, `--lock-wait SECONDS`, `--skip-if-locked`, `--trash-keep-days DAYS`, `--trash-max-size SIZE`, `--trash-keep-latest N`, and `--trash-free-goal SIZE` to set `LINUX_CLEANER_RISK`, `LINUX_CLEANER_MIN_RECLAIM`, `LINUX_CLEANER_MAX_RECLAIM`, `LINUX_CLEANER_MIN_FREE`, `LINUX_CLEANER_FREE_GOAL`, `LINUX_CLEANER_MIN_INTERVAL`, `LINUX_CLEANER_MIN_AGE`, `LINUX_CLEANER_ACTION_TIMEOUT`, `LINUX_CLEANER_MAX_DURATION`, `LINUX_CLEANER_NO_SUDO=1`, `LINUX_CLEANER_NOTIFY=1`, `LINUX_CLEANER_FAIL_FAST=1`, `LINUX_CLEANER_QUIET=1`, `LINUX_CLEANER_DEBUG=1`, `LINUX_CLEANER_SKIP_ACTIONS=1`, `LINUX_CLEANER_LOCK_WAIT`, `LINUX_CLEANER_SKIP_IF_LOCKED=1`, `LINUX_CLEANER_TRASH_KEEP_DAYS` (replacing the 30-day default), `LINUX_CLEANER_TRASH_MAX_SIZE`, and `LINUX_CLEANER_TRASH_KEEP_LATEST`, `LINUX_CLEANER_TRASH_FREE_GOAL` in the same atomic write, or manually copy `/usr/local/share/linux-cleaner/linux-cleaner.env.example`, Arch/package `PREFIX=/usr`: `/usr/share/linux-cleaner/linux-cleaner.env.example`, or checkout: `examples/linux-cleaner.env.example` to `~/.config/linux-cleaner/env`) for the cleanup service's safe-tier defaults and overrides. By default, only `linux-cleaner-clean.service` loads this file. The monitor has an independent optional profile described below, and retention uses its own unit settings; cleanup settings do not affect either unless you explicitly share the monitor profile. Use literal absolute paths in the environment file: systemd does not expand `$HOME` there.

To select one existing project, set `LINUX_CLEANER_ONLY_PATH="/absolute/project path"`
in `~/.config/linux-cleaner/env`, optionally with a NAME filter such as
`LINUX_CLEANER_ONLY_TARGET="C++ Build"`. The path is literal (no `$HOME`, tilde,
or glob expansion), must be absolute and contain no line feeds, and excludes
all `action:*` targets. Leave `LINUX_CLEANER_TRASH_KEEP_DAYS`, `LINUX_CLEANER_TRASH_MAX_SIZE`, `LINUX_CLEANER_TRASH_KEEP_LATEST`, and `LINUX_CLEANER_TRASH_FREE_GOAL` unset when scoping;
use the separate retention timer for global quarantine retention. Unset or empty
`LINUX_CLEANER_ONLY_PATH` preserves unscoped cleanup; CLI `--only-path` overrides it.
Preview the same scope before enabling the timer:

```sh
LINUX_CLEANER_ONLY_PATH="/absolute/project path" cleaner --list-targets --json
```

Enable the daily cleanup timer. It deletes ordinary rows permanently unless `LINUX_CLEANER_TRASH=1` is set in `~/.config/linux-cleaner/env` or individual rows set field-8 `TRASH_POLICY` to `quarantine` (see [Configuration](docs/configuration.md#row-format)). Enable the retention timer whenever quarantine is used (`LINUX_CLEANER_TRASH=1` or field-8 `quarantine` rows) without inline retention (`LINUX_CLEANER_TRASH_KEEP_DAYS`, `LINUX_CLEANER_TRASH_MAX_SIZE`, `LINUX_CLEANER_TRASH_KEEP_LATEST`, or `LINUX_CLEANER_TRASH_FREE_GOAL`):

```sh
systemctl --user enable --now linux-cleaner-clean.timer
# When quarantine is used (LINUX_CLEANER_TRASH=1 or field-8 quarantine rows) without inline retention:
systemctl --user enable --now linux-cleaner-retention.timer
# Optional JSON monitoring dry-run (parity with cron below):
systemctl --user enable --now linux-cleaner-monitor.timer
```

The monitor optionally reads `~/.config/linux-cleaner/monitor.env`; missing or
empty leaves its default whole-configuration JSON preview unchanged. Create it
with literal values (systemd does not expand `$HOME`), for example:

```ini
LINUX_CLEANER_CONFIG=/absolute/path/to/cleaner.conf
LINUX_CLEANER_ONLY_PATH="/absolute/project path"
LINUX_CLEANER_ONLY_TARGET="C++ Build"
```

This file is independent of the cleanup `env` file. To share settings explicitly
when no separate monitor profile exists, run
`ln -s env ~/.config/linux-cleaner/monitor.env`. The monitor always runs
`cleaner --quiet --dry-run --json`: inherited `LINUX_CLEANER_FORCE=1` and
`LINUX_CLEANER_JSON=0` cannot enable cleanup or disable JSON. Trash, logging,
minimum-interval, minimum-reclaim, minimum-free, free-goal and retention settings remain preview-only; no retention runs.
Existing invalid settings still error, including path scope combined with
`LINUX_CLEANER_TRASH_KEEP_DAYS`, `LINUX_CLEANER_TRASH_MAX_SIZE`, `LINUX_CLEANER_TRASH_KEEP_LATEST`, or `LINUX_CLEANER_TRASH_FREE_GOAL`. The retention service never reads either profile.

User linger may be required for timers without an active session.

The timer has `Persistent=true`: enabling it after a missed 03:00 slot (for example a stamp left in `~/.local/share/systemd/timers/` by an earlier install) runs a cleanup immediately. Preview the exact timer profile before enabling with `cleaner --env-file ~/.config/linux-cleaner/env --dry-run` (or `cleaner --dry-run` when no env file exists). Cron jobs and CI pipelines can reuse the same declarative `KEY=value` profile safely without shell `source` via `cleaner --env-file /path/to/profile.env --clean --force` (CLI flags still override values from the file).

Before uninstalling or removing the package (`sudo make uninstall`, `pacman -R`), each user who enabled the timers runs `systemctl --user disable --now linux-cleaner-clean.timer linux-cleaner-retention.timer linux-cleaner-monitor.timer`, then `systemctl --user daemon-reload` after removal. Removal alone leaves enabled-unit links and loaded timer state.

Switching from `make install` to the distro/AUR package: `make uninstall` keeps `/etc/linux-cleaner/cleaner.conf`, which pacman then refuses as an unowned existing file ("exists in filesystem"). Back it up if edited, then move or remove it before installing the package. If the unit files are already gone, `disable --now` fails: stop the timers by hand, delete the stale `~/.config/systemd/user/timers.target.wants/linux-cleaner-*.timer` links, and run `systemctl --user daemon-reload`.

Journal review:

```sh
journalctl --user -u linux-cleaner-clean.service
journalctl --user -u linux-cleaner-retention.service
journalctl --user -u linux-cleaner-monitor.service
journalctl --user -t linux-cleaner
```

## Env recipe: safe-tier cleanup

```sh
export LINUX_CLEANER_FORCE=1
export LINUX_CLEANER_RISK=safe
# optional: LINUX_CLEANER_QUIET=1 LINUX_CLEANER_LOG=~/.cache/linux-cleaner/ops.log
# debug:    LINUX_CLEANER_DEBUG=1 (same as --debug)
cleaner --clean --force
```

Quarantine instead of delete, paired with the retention purge above (or `linux-cleaner-retention.timer`):

```sh
export LINUX_CLEANER_FORCE=1
export LINUX_CLEANER_TRASH=1
export LINUX_CLEANER_RISK=safe
cleaner --clean --trash --force
```

## Env recipe: clean under disk pressure

To keep caches until space runs short, let the cleanup timer run hourly and skip while the selected filesystem (default: `HOME`) still has enough free space. Add the threshold to `~/.config/linux-cleaner/env`:

```ini
LINUX_CLEANER_MIN_FREE=10G
# Optional cooldown so repeated hourly pressure checks skip for 24h after a successful cleanup:
# LINUX_CLEANER_MIN_INTERVAL=86400
```

For a separate build-cache filesystem, also set `LINUX_CLEANER_MIN_FREE_PATH=/absolute/build-cache` to an existing path on that filesystem. CLI `--min-free-path` overrides this value; unset or empty keeps `HOME` as the default.

Then override the timer schedule with `systemctl --user edit linux-cleaner-clean.timer` (the empty `OnCalendar=` clears the shipped 03:00 slot):

```ini
[Timer]
OnCalendar=
OnCalendar=hourly
```

Preview which way a run would go with `cleaner --dry-run --min-free 10G`.
Add `--min-free-path /absolute/build-cache` to preview another filesystem; JSON `would_skip` and `--exit-code` follow the same probe.
Revert to the daily schedule with `systemctl --user revert linux-cleaner-clean.timer`.

## Env recipe: JSON monitoring

`LINUX_CLEANER_JSON=1` enables `--json` for cleanup dry-run reclaim summaries, the result object of a mutating `--clean`/`--force` run (not `--interactive`), `--restore SESSION --dry-run` restore previews, `--purge-sessions SELECTOR --dry-run` retention previews, `--list-targets` inventories, `--list-sessions` quarantine inventories, the `--report` summary of the last cleanup, `--doctor` readiness checklists, or `--check-config` validation summaries. Examples:

```sh
LINUX_CLEANER_JSON=1 cleaner --dry-run
LINUX_CLEANER_JSON=1 cleaner --list-sessions
cleaner --list-sessions --json
cleaner --report --json
```

`cleaner --report --json` summarizes the last saved cleanup (`result`, `failed`, `failed_targets`, `interrupted`, `retention_failed`), and exits `0` for any readable report regardless of age or outcome. Pair it with `--check-health SECONDS` (see [docs/reports-and-logs.md](docs/reports-and-logs.md)) so a monitor keeps the same JSON stdout and exits `1` on a missing, unreadable, symlinked, stale, future-dated, failed, interrupted, incomplete, or retention-failed nightly run. Check `retention_failed` separately from target failures: it is `true` on inline retention failure, `false` when retention did not fail (including cancellation), and `null` for historical reports, runs without retention, or retention interrupted before its outcome is known:

```cron
30 3 * * * cleaner --report --json --check-health 86400
```

The same monitor can read `quarantined_bytes` and `permanent_bytes` for the last cleanup's exact accounted estimates, without rounded-unit parsing. They are `null` for historical or malformed byte records, zero for new nothing-to-clean/minimum-reclaim/maximum-reclaim/minimum-free skips, and exclude retention purges. Interrupted runs include only already-credited work. Ordinary targets credit planned sizes, system package actions credit planned minus post-action cache size (clamped at zero), and user prune actions credit nonnegative free-space deltas, so these counters do not guarantee physically freed blocks. Cancelling cleanup before work preserves the previous report.

## Env recipe: outside-HOME package caches

Outside-HOME targets are always allowed. Package-cache rows are medium risk and need root. `LINUX_CLEANER_ALLOW_OUTSIDE_HOME` is a deprecated no-op.

```sh
cleaner --clean --force --risk medium
```

Package-cache `action:*` tokens include `action:apt_clean`, `action:dnf_clean`, `action:zypper_clean`, and `action:apk_clean` (each skipped when the manager binary is absent).

## Env recipe: selective targets

`LINUX_CLEANER_ONLY_TARGET=NPM` narrows by NAME; `LINUX_CLEANER_EXCLUDE_TARGET=Chromium` skips matching NAMEs; `LINUX_CLEANER_EXCLUDE=.git,*.log` excludes path globs. `LINUX_CLEANER_CONFIG=/path/to.conf` selects the config without `-c`.

Inspect the same selection without disk or process analysis before scheduling cleanup:

```sh
LINUX_CLEANER_ONLY_TARGET=NPM,Yarn LINUX_CLEANER_EXCLUDE_TARGET=Yarn cleaner --list-targets --json
```

NAME filters also apply to human inventory. Inventory lists all risk levels; the
cleanup risk ceiling still controls which selected targets a cleanup processes.

## danger tier (explicit opt-in)

> WARNING: Never schedule `LINUX_CLEANER_YES_DANGER=1` by default. See CONTRIBUTING safety invariants.

## Appendix: example files

| Path | Purpose |
|------|---------|
| examples/systemd/linux-cleaner-clean.service | daily permanent cleanup (quarantine if LINUX_CLEANER_TRASH=1 or field-8 quarantine rows) |
| examples/systemd/linux-cleaner-clean.timer | clean timer |
| examples/systemd/linux-cleaner-retention.service | retention purge |
| examples/systemd/linux-cleaner-retention.timer | retention timer |
| examples/systemd/linux-cleaner-monitor.service | JSON monitoring dry-run |
| examples/systemd/linux-cleaner-monitor.timer | monitor timer (6-hourly) |
| examples/linux-cleaner.env.example | EnvironmentFile template |
