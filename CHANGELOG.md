# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## Versioning

This project follows [Semantic Versioning (SemVer)](https://semver.org/). Bump policy:

- **Major** — a breaking change to the `cleaner.conf` format or the CLI contract.
- **Minor** — a new feature, a change to a safety guard, or a new predefined config action.
- **Patch** — a bug fix, documentation, or internal change with no behavior change.

## [Unreleased]

### Added

- `--doctor` (`daily timer plan` and `monitor.env`, text and `--json`) now reports `retry-failed has no failed targets` (failing `--doctor --strict`) when `LINUX_CLEANER_RETRY_FAILED` is truthy and `last-report.txt` is missing, symlinked, unreadable, or records no failed targets, catching a forgotten retry flag before scheduled runs exit `1`.
- `aur/aurgen.install.yaml` now defines `package.install_messages.pre_remove` reminding users to disable `linux-cleaner-clean.timer`, `linux-cleaner-retention.timer`, and `linux-cleaner-monitor.timer` (`systemctl --user disable --now ...`) before package removal and run `systemctl --user daemon-reload` afterward.
- `--purge-sessions` with `--log` (`LINUX_CLEANER_LOG`) now measures each session with `quarantine_size_bytes` before removal (only when logging is enabled) and passes `--bytes` to `log_operation_event`, so `--log-format json` `mode=purge` `outcome=success` entries report the purged session's integer byte size instead of `null` while `--log-format text` lines remain unchanged.
- `--doctor --json` adds additive booleans `budget_stopped` and `fail_fast_stopped` (`true`/`false`) to `last_cleanup`, parsed from `Budget stopped: true` and `Stopped early: --fail-fast ...` in `last-report.txt` the same way `--report --json` does.
- `--restore SESSION --dry-run --no-sudo` (and `LINUX_CLEANER_NO_SUDO=1`) now reports `requires root` (`"requires_root"` in `--json`) for non-already-restored `use_sudo=true` records instead of `would restore`, adding top-level `"no_sudo": true` and `counts.requires_root` to `--json` output only when `--no-sudo` is active while leaving previews without `--no-sudo` byte-identical.
- `--doctor` (`last cleanup`, text and `--json`) now shares `Result:` recognition with `--report --check-health` and `--min-interval` and reports `WARN` (`"status": "warn"` in `--json`, failing `--doctor --strict`) when `last-report.txt` has a missing or unrecognized `Result:` line (such as a 0-byte, truncated, or malformed `Result: cleaned=...` report) or a future modification time (regardless of timer state).
- `--env-file` now warns on stderr (`Warning: --env-file '<path>': ignoring invalid boolean value for '<KEY>'.`) for any assigned boolean `LINUX_CLEANER_*` key whose non-empty value is outside `0|false|FALSE|no|NO|1|true|TRUE|yes|YES`, matching `--doctor`'s env audit so typos such as `LINUX_CLEANER_TRASH=on` no longer silently fall back to off.
- Human `--restore SESSION --dry-run` previews now include `date=<mtime>` and `held` (when held) in the session header, matching `--restore --dry-run --json`, `--list-sessions`, and `--purge-sessions`.
- A cleanable `--dry-run` now replays `--notify`, `--lock-wait`, and `--skip-if-locked` (when set via CLI or environment, including an explicit `--lock-wait 0`) in its `Next:` command alongside the sibling execution modifiers, and syncs the `Next:` option lists in `cleaner.1` and `docs/cli-reference.md`.
- `--doctor` (`daily timer plan` and `monitor.env`, text and `--json`) now validates non-empty `LINUX_CLEANER_LOG` values using the same placeholder expansion, physical canonicalization, and `$HOME` confinement as `log_operation`, reporting `invalid log` (which fails `--doctor --strict`) on failure.
- Human `--purge-sessions SELECTOR --dry-run` previews and interactive purge confirmations now print `date=<mtime>` and the `corrupted` tag on each session header (priming `cleaner_lock_held_by_other` once), matching `--list-sessions`.
- `--init-env` now also accepts `--lock-wait SECONDS` and `--skip-if-locked` (validated with `is_valid_lock_wait` while ignoring inherited `LINUX_CLEANER_LOCK_WAIT` and `LINUX_CLEANER_SKIP_IF_LOCKED` mirrors) and stages `LINUX_CLEANER_LOCK_WAIT` and `LINUX_CLEANER_SKIP_IF_LOCKED=1` in `$HOME/.config/linux-cleaner/env` alongside the sibling timer flags.
- `--init-env` now also accepts `-q`/`--quiet` and `--debug` (ignoring inherited `LINUX_CLEANER_QUIET` and `LINUX_CLEANER_DEBUG` mirrors) and stages `LINUX_CLEANER_QUIET=1` and `LINUX_CLEANER_DEBUG=1` in `$HOME/.config/linux-cleaner/env` alongside the sibling boolean gates.
- `--purge-sessions SELECTOR --dry-run --json` session objects now include the `"date"` field (`stat -c '%y'` truncated to seconds), matching `--list-sessions --json`.
- `--init-env` now also accepts `--min-age DAYS`, `--action-timeout SECONDS`, and `--fail-fast` (validated identically to run time while ignoring inherited `LINUX_CLEANER_MIN_AGE`, `LINUX_CLEANER_ACTION_TIMEOUT`, and `LINUX_CLEANER_FAIL_FAST` mirrors) and stages `LINUX_CLEANER_MIN_AGE`, `LINUX_CLEANER_ACTION_TIMEOUT`, and `LINUX_CLEANER_FAIL_FAST=1` in `$HOME/.config/linux-cleaner/env` alongside the sibling unattended gates.
- `--restore SESSION --dry-run [--json]` now runs the session integrity audit (`quarantine_session_problem_count`), adding top-level `"problem_record_count"` and `"healthy"` to the JSON preview (matching `--list-sessions --json` and `--purge-sessions --dry-run --json`) and printing a text warning line before `Dry-run: nothing restored.` when problem records are detected.
- `--init-env` now also accepts `--min-reclaim SIZE`, `--max-reclaim SIZE`, and `--max-duration SECONDS` (validated identically to run time, including refusing `--min-reclaim` above `--max-reclaim`, while ignoring inherited `LINUX_CLEANER_MIN_RECLAIM`, `LINUX_CLEANER_MAX_RECLAIM`, and `LINUX_CLEANER_MAX_DURATION` mirrors) and stages `LINUX_CLEANER_MIN_RECLAIM`, `LINUX_CLEANER_MAX_RECLAIM`, and `LINUX_CLEANER_MAX_DURATION` in `$HOME/.config/linux-cleaner/env` alongside the sibling gates.
- `--restore SESSION --dry-run [--json]` now reports unrecorded quarantine payload entries via additive JSON `"unrecorded_entry_count"` and a text warning line before `Dry-run: nothing restored.` when the count is positive, matching `--list-sessions` and `--purge-sessions --dry-run` before a real `--restore` fails session retirement.
- `--hold-session` and `--release-session` with `--log` (`LINUX_CLEANER_LOG`) now record `mode=hold` / `mode=release session='<name>' outcome=success|failed` entries in both text and `--log-format json` NDJSON operation logs, matching `--restore` and `--purge-sessions`.
- `--doctor` now probes `timeout(1)` (text and JSON `tools.timeout`) and flags the clean timer env when a positive `LINUX_CLEANER_ACTION_TIMEOUT` lacks `timeout` (`action-timeout requires timeout`) or a positive `LINUX_CLEANER_LOCK_WAIT` lacks `flock` (`lock-wait requires flock`), both fatal at every timer run; `monitor.env` is exempt because its unit runs a dry run.
- `--purge-sessions SELECTOR --dry-run --json` now carries each session's `problem_record_count` and `healthy` and a top-level `corrupted_count`, matching `--list-sessions --json`.
- `--report --json` (and a mutating `--json` run) now include `fail_fast_stopped` (`true` when `--fail-fast` stopped the run early, else `null`), beside `budget_stopped`.
- Added `--env-file FILE`: load `LINUX_CLEANER_*` settings from a systemd-style `KEY=value` file (such as the timer's `~/.config/linux-cleaner/env`) without shell sourcing, so `cleaner --env-file ~/.config/linux-cleaner/env --dry-run` previews what the timer will do; file values override the ambient environment, CLI flags still win, unknown keys warn, and `--init-env` refuses it.
- Added `--log-format text|json` (`LINUX_CLEANER_LOG_FORMAT`): with `json`, each operation-log entry is one escaped NDJSON object carrying the target name, id slug, path and bytes; `text` stays the byte-identical default.
- Added `--max-duration SECONDS` (`LINUX_CLEANER_MAX_DURATION`): a cleanup run stops starting new targets once the budget has elapsed, counts the rest as skipped, records `Budget stopped: true` (`--report --json` `budget_stopped`), and still exits `0`; such a run never starts a `--min-interval` cooldown.
- Added `--min-interval SECONDS` (`LINUX_CLEANER_MIN_INTERVAL`, also scaffolded by `--init-env`): a cleanup run skips with exit `0` when the saved report records a successful completed cleanup less than `SECONDS` ago, checked under the lock before any disk analysis; failed, interrupted, incomplete or skip-gate reports never suppress a run, `0` disables it, and `--dry-run` reports `would_skip: "skipped_within_min_interval"`.
- Added the `linux_cleaner_quarantine_corrupted_sessions` gauge to `LINUX_CLEANER_METRICS_FILE`, counting the sessions the `--list-sessions` integrity audit flags.
- Added an env-file audit to `--doctor`: an unknown `LINUX_CLEANER_*` key (`unknown key <KEY>`) or a boolean key whose value is not `0|false|FALSE|no|NO|1|true|TRUE|yes|YES` (`invalid boolean <KEY>`, e.g. `LINUX_CLEANER_TRASH=on`, which runs treat as off) in the clean timer's env or `monitor.env` is a warning that fails `--strict`.
- Added `--skip-if-locked` (`LINUX_CLEANER_SKIP_IF_LOCKED`) for mutating runs that take `cleaner.lock` (cleanup, non-preview `--restore` and `--purge-sessions`, `--hold-session`, `--release-session`): when the lock is still busy—immediately, or after `--lock-wait` expires—the run prints `Skipped: another linux-cleaner run holds the lock (<path>).` on stderr and exits `0` instead of `1`, before any target, session, report, metrics, log, or notification effect. `last-report.txt` is left untouched (no provisional report), so a timer that collides with a long manual run no longer fires `OnFailure` while `--report --check-health` still ages out persistent contention. With `--init-env`, stages `LINUX_CLEANER_SKIP_IF_LOCKED=1` (ignoring inherited `LINUX_CLEANER_SKIP_IF_LOCKED`); nonlocking modes ignore it.
- Added `--retry-failed` (`LINUX_CLEANER_RETRY_FAILED`) for cleanup runs (`--dry-run`, `--clean`, `--force`, `--interactive`) and `--list-targets` (including `--json`) to select only the exact target `NAME`s recorded as failed in `${XDG_STATE_HOME:-$HOME/.local/state}/linux-cleaner/last-report.txt` (`Failed target: <NAME>`, falling back to `Failed targets:` on legacy reports) before config glob expansion, replaying `--retry-failed` in dry-run `Next:` hints and exiting `1` when the report is missing, symlinked, unreadable, has zero recorded failed targets, names a target absent from the active config, or is combined with `--only-target`, `--only-target-exact`, or non-cleanup/non-inventory modes.
- `--list-sessions` and `--doctor` now audit quarantine sessions for damage from a mid-run crash, a disk-full truncation, or lost payload, read-only and without `sudo`, using the record rules of `--restore`: unreadable metadata, a missing or record-less `quarantine.meta` while the session still holds payload, a record that fails validation or has an unknown type, a source path that escapes the session or traverses/is a symlink, a `full`/`aged` record whose payload is missing, and an `aged-restored` checkpoint whose staging cannot be retired (symlink, non-directory, or still holding files) each count as one problem. A payload-less `full` record whose original path exists again and is neither a symlink nor under a symlinked or non-directory ancestor (already restored), an `aged-restored` checkpoint whose staging is absent or empty inside the session, and an empty session do not count, and a session holding payload with no record yet is not counted while another `linux-cleaner` run holds `cleaner.lock`. A corrupted session's `--list-sessions` line ends with `corrupted` and prints a `Corrupted:` warning (also in purge confirmations); `--list-sessions --json` adds per-session `problem_record_count` and `healthy` and a top-level `corrupted_count`. `--doctor` prints `WARN: quarantine: <K> corrupted session(s) detected (<path>)`, which fails `--doctor --strict`, and `--doctor --json` adds `quarantine.corrupted_count` (`null` when the quarantine directory is symlinked or unreadable). The fields are additive; purge and retention policy are unchanged.
- `--init-env` also accepts `--skip-actions`, `--trash-keep-days DAYS`, `--trash-max-size SIZE`, and `--trash-keep-latest N` and writes `LINUX_CLEANER_SKIP_ACTIONS=1`, `LINUX_CLEANER_TRASH_KEEP_DAYS=DAYS`, `LINUX_CLEANER_TRASH_MAX_SIZE=SIZE`, and `LINUX_CLEANER_TRASH_KEEP_LATEST=N` into the scaffold the same way, so `cleaner --init-env --trash --skip-actions --trash-keep-days 14 --trash-max-size 5G --trash-keep-latest 7` produces a quarantine-only timer env with a custom retention budget in one atomic, never-overwriting write. With `--trash`, an explicit `--trash-keep-days` replaces the 30-day default line instead of adding a second one. Values are validated before anything is created, and inherited `LINUX_CLEANER_SKIP_ACTIONS` and `LINUX_CLEANER_TRASH_*` mirrors never change or fail the scaffold (an inherited `LINUX_CLEANER_TRASH_KEEP_DAYS`, `LINUX_CLEANER_TRASH_MAX_SIZE`, or `LINUX_CLEANER_TRASH_KEEP_LATEST` used to fail bare `--init-env`). The four flags' refusal messages now name `--init-env` as a valid partner.
- `--init-env` accepts `-r`/`--risk LEVEL`, `--min-free SIZE`, `--no-sudo`, and `--notify` (alone or with `--trash`) and writes `LINUX_CLEANER_RISK=LEVEL` (normalized to `safe`, `medium`, or `danger`), `LINUX_CLEANER_MIN_FREE=SIZE`, `LINUX_CLEANER_NO_SUDO=1`, and `LINUX_CLEANER_NOTIFY=1` into the scaffolded `$HOME/.config/linux-cleaner/env` in the same atomic, never-overwriting `0644` write, so `cleaner --init-env --trash --risk medium --min-free 10G --no-sudo --notify` produces a ready-to-enable timer env file. Each key's one active template line is replaced, else its first `# KEY=` example is uncommented, else the line is appended; two active lines for a requested key fail closed with exit `1`. Values are validated before anything is created, `--min-free-path` stays refused with `--init-env`, inherited `LINUX_CLEANER_RISK`, `LINUX_CLEANER_MIN_FREE`, `LINUX_CLEANER_MIN_FREE_PATH`, `LINUX_CLEANER_NO_SUDO`, and `LINUX_CLEANER_NOTIFY` mirrors never change or fail the scaffold (an inherited `LINUX_CLEANER_MIN_FREE` or `LINUX_CLEANER_MIN_FREE_PATH`, valid or not, used to fail bare `--init-env`), and a risk above `safe` without `--trash` warns on stderr that the timer's deletions stay permanent. The `--no-sudo`, `--min-free`, and `--notify` refusal messages now name `--init-env` as a valid partner.
- `--list-targets --json` and `--dry-run --json` add a per-target `"id"` slug (for example `"NPM Cache"` → `"npm_cache"`), and `--report --json` adds `"failed_target_ids"` parallel to `failed_targets`, so scripts can filter and join targets without matching display names. An id is the `NAME` with ASCII letters lowercased, every run of other characters (including non-ASCII ones) turned into `_`, and leading/trailing `_` trimmed, or `target` when nothing is left; letters are mapped explicitly, so a Turkish locale gives the same id. Duplicate ids within one output get `_2`, `_3`, ... in output order (config order for targets, report order for failures). The fields are additive; no existing field changes.

- `--json` (and `LINUX_CLEANER_JSON`) now works on a mutating cleanup run (`--clean` or `--force`): the run cleans as usual, then prints on stdout exactly the object `cleaner --report --json` returns for the report it saved (also after a report-saving skip gate such as `--min-reclaim`, `--max-reclaim`, `--min-free`, or nothing to clean, plus inline retention or an interruption), so wrappers and `ExecStartPost` hooks get one structured result per run without a second process. Exit codes are unchanged. Every other stdout line of such a run (progress, the result block, retention output, `Cleanup finished!`, `Undo:`, action output) goes to stderr, the saved report keeps the plan, a `danger` target without `--yes-danger` is skipped with a stderr note instead of prompting, and a run that saves no report (declined confirmation, refusal, a `--min-interval` or `--skip-if-locked` skip, or an unwritable state directory) prints nothing on stdout. `--interactive` still rejects `--json`, and `--restore`/`--purge-sessions` still accept it only as an explicit `--dry-run` preview. The `--json` refusal message now names the cleanup-run case. Runs without `--json` are unchanged.

- Added an optional eighth config field, `TRASH_POLICY`, whose only non-empty value `quarantine` always moves that row to a restorable quarantine session (same session, `quarantine.meta` record, free-space check, and `--restore` as `--trash`) even without `--trash`, while every other row follows `--trash`; one unattended run can now delete regenerable caches for good and keep hard-to-recreate rows restorable. No value deletes a row permanently when `--trash` was requested. Any other value, or `quarantine` on an `action:*` row, fails validation (including `--check-config`) with a line-numbered error; 5-7 field rows are unchanged, and an empty field 8 inherits `--trash`. A mixed run credits both `quarantined=` and `permanent=` bytes, the text plan marks such rows `(quarantined: TRASH_POLICY)`, and `--dry-run --json` and `--list-targets --json` add a per-target `"trash_policy":"quarantine"|"inherit"` field.

- Added `--max-reclaim SIZE` (`LINUX_CLEANER_MAX_RECLAIM`) cleanup ceiling skip gate so a cleanup skips when the planned reclaimable total exceeds `SIZE` (reporting `Above --max-reclaim SIZE: a cleanup run would skip.` and JSON `"would_skip": "skipped_above_max_reclaim"` in `--dry-run`, returning `0` under `--exit-code`, and saving `Result: skipped above --max-reclaim SIZE` with zero accounted bytes while still running inline retention), evaluated after `--min-reclaim`, rejecting `--min-reclaim` values that exceed `--max-reclaim`, replaying in `Next:` dry-run output, and validating `invalid max-reclaim` in `--doctor` scheduler env checks.
- Added held quarantine session count reporting to `--doctor` (`INFO: quarantine: <N> session(s), <M> held (<path>)` when `M > 0`) and additive JSON `quarantine.held_count` (`0` when none, integer `>0` when held sessions exist, `null` when symlinked or unreadable) so operators and CI readiness probes detect forgotten incident holds before pinned sessions silently consume retention budgets, without affecting `--doctor --strict`.
- Added `--trash-keep-latest N` (`LINUX_CLEANER_TRASH_KEEP_LATEST`) inline quarantine count retention so a cleanup keeps at most the newest `N` unheld sessions (including nothing-to-clean, `--min-reclaim`, `--max-reclaim`, and `--min-free` skips unless `--fail-fast` stopped cleanup early) via `keep-latest:N` after any `--trash-keep-days` and `--trash-max-size` passes, honoring `.hold` markers while counting held sessions toward `N`, replaying in `Next:` dry-run output, integrating with `--doctor` timer and `monitor.env` checks, and enforcing `--only-path` and non-cleanup mode exclusions. `0` and non-ASCII counts are rejected.
- `--doctor` now validates startup-fatal scheduler environment settings in `~/.config/linux-cleaner/monitor.env` via a shared `_collect_scheduler_env_problems` helper with `daily timer plan`, emitting `WARN` lines (and `--strict` failures), setting JSON `monitor_env.status` to `"warn"` or `"conflict"`, and exposing additive `monitor_env.problems` while preserving legacy `combines LINUX_CLEANER_ONLY_PATH` conflict handling.
- Exported additive Prometheus gauges `linux_cleaner_quarantine_sessions` and `linux_cleaner_quarantine_held_sessions` in `LINUX_CLEANER_METRICS_FILE` so unattended `node_exporter` alerts track session counts and forgotten `.hold` pins directly without external JSON wrappers, emitting `0` when quarantine is absent and omitting with a warning on symlinked, non-directory, or unreadable quarantine directories.
- Added `--no-sudo` (`LINUX_CLEANER_NO_SUDO`) to suppress all `sudo` probes, cached-credential escalation, and interactive `sudo -v` prompts across `--dry-run` (replayed in `Next:`), `--clean`/`--trash`, and `--restore`, cleanly skipping/keeping root-only targets and records while user-owned targets proceed and enforcing mode exclusions for CLI `--no-sudo`.
- Added `--strict` modifier for `--doctor` to exit `1` (and emit `"ready": false` and `"exit_code": 1` under `--json`) whenever any diagnostic warning is present while failing closed when given without `--doctor` and keeping default `--doctor` behavior unchanged.
- `--doctor` (`daily timer plan`) now validates the remaining startup-fatal scheduler settings in `~/.config/linux-cleaner/env` when `linux-cleaner-clean.timer` is enabled—reporting `invalid min-reclaim`, `invalid min-free`, `min-free-path without min-free`, `invalid min-free-path`, `invalid min-age`, `invalid action-timeout`, `invalid lock-wait` (sharing `is_valid_lock_wait` with `--lock-wait`), `log-max-size without log`, and `invalid log-max-size` in text and `--json` while preserving output for valid or unset files.
- Added `--log-max-size SIZE` (`LINUX_CLEANER_LOG_MAX_SIZE`) to bound opt-in operation logs (`--log` / `LINUX_CLEANER_LOG`) with single-generation `<log>.1` rotation before appending while preserving `$HOME` confinement, symlink refusal on both active and `.1` log paths, `0` to disable rotation, and standalone extracted test compatibility.
- Added `--trash-max-size SIZE` (`LINUX_CLEANER_TRASH_MAX_SIZE`) inline quarantine retention to cap total quarantine storage after cleanups (including nothing-to-clean, `--min-reclaim`, `--max-reclaim`, and `--min-free` skips unless `--fail-fast` stopped cleanup early) via `max-size:SIZE` purge ordering after any `--trash-keep-days` pass, honoring `.hold` markers while counting held sessions toward the budget, replaying in `Next:` dry-run output, integrating with `--doctor` timer and `monitor.env` checks, and enforcing `--only-path` and non-cleanup mode exclusions.

- Configuration files now support the `include|PATH` two-field directive to layer a thin user config over packaged defaults (such as `include|/etc/linux-cleaner/cleaner.conf`) while keeping custom `protect|PATH` rules and targets in `~/.config/linux-cleaner/cleaner.conf`; includes expand placeholders safely, preserve source `file:lineno:` diagnostics and shared `/**` prefix caching, and fail closed on missing, unreadable, non-regular, glob-bearing, relative, cyclic, or over-depth (`>8`) files.
- Added `--only-target-exact NAME` (`LINUX_CLEANER_ONLY_TARGET_EXACT`) and `--exclude-target-exact NAME` (`LINUX_CLEANER_EXCLUDE_TARGET_EXACT`) to match config target `NAME` fields literally without comma splitting or substring hits on neighboring targets (for instance `NPM Cache` without `PNPM Store`), honoring last-flag wins, CLI-over-env precedence, mode/pair mutexes, and `Next:` dry-run replay.
- Added `--exclude-from FILE` (`LINUX_CLEANER_EXCLUDE_FROM`) to load reusable literal exclusion glob patterns one per line (trimming horizontal whitespace, ignoring blank and `#`-comment lines, preserving literal commas, and normalizing trailing slashes) alongside `-e/--exclude` and per-target `exclude:` rules across `--dry-run`, `--clean`, `--trash`, and `Next:` dry-run replay while validating regular readable files pre-lock on cleanup runs.
- Added `--backup-conflicts` for `--restore` to atomically move colliding non-symlink destinations (including `full` targets and `aged` colliding files or blocking non-directory paths) aside to `<path>.pre-restore-<session>` (`.1`, `.2`, ... when needed) and roll back moved backups on restore failure while keeping symlink conflict refusals and dry-run/`--json` previews intact.
- Added `--skip-actions` (`LINUX_CLEANER_SKIP_ACTIONS`) to exclude all external `action:*` targets across `--list-targets` (human/JSON), `--dry-run` (including omitting skipped actions from `hidden_by_risk` and replaying in `Next:`), and `--clean`/`--trash` cleanup runs without invoking action commands or root probes while retaining ordinary targets and global `--trash-keep-days` retention.
- Added `--doctor --json` (and `LINUX_CLEANER_JSON=1 --doctor`) to emit a structured, read-only JSON readiness report covering config resolution/validation, GNU userland checks, optional helpers, `sudo -n`, `systemd --user` timers, daily timer `EnvironmentFile` and `monitor.env` diagnostics, last cleanup status, quarantine summary, and warnings while preserving `--doctor` exit codes and locklessness.
- Added user-level `action:flatpak_unused` (`flatpak uninstall --user --unused --assumeyes --noninteractive`) and the default `Flatpak Unused Runtimes` target (`$XDG_DATA_HOME/flatpak`) in `cleaner.conf` to prune unreferenced per-user Flatpak runtimes and extensions safely as the invoking user without `sudo`, crediting free-space delta while enforcing missing-binary skips, active `flatpak` process blocks, and `MIN_AGE_DAYS=0`.
- Added `--check-config --json` (and `LINUX_CLEANER_JSON=1 --check-config`) to emit a structured configuration validation and include-graph JSON summary (`valid`, `status`, `config_file`, `source`, `targets_count`, `protect_count`, `include_files`, `searched`, `error`, `error_file`, and `error_line`) across `ok`, `not_found`, `not_readable`, and `invalid` outcomes without leaking stderr or ANSI escapes and without creating a lock.
- Added `--restore SESSION --dry-run --json` (and `LINUX_CLEANER_JSON=1 --restore SESSION --dry-run`) to emit lockless JSON quarantine restore previews (`session`, `session_mtime`, `held`, `selector`, `selector_mode`, `records`, and `counts` for `would_restore`, `already_restored`, `missing`, `unknown_type`, `conflict`, and `invalid_record`) while keeping mutating `--restore` invocations (`--restore SESSION --json` and `--restore SESSION --dry-run --force --json`) rejected with exit `1`.
- Added `--purge-sessions SELECTOR --dry-run --json` (and `LINUX_CLEANER_JSON=1 --purge-sessions SELECTOR --dry-run`) across `all`, `older-than:DAYS`, `max-size:SIZE`, `keep-latest:N`, `latest`, and named timestamps to emit lockless JSON quarantine retention previews (`selector`, `sessions`, `held_skipped`, `purge_count`, `held_skipped_count`, `total_reclaimable_bytes`, `total_reclaimable_human`, and `corrupted_count`) failing closed on held named/`latest` or metadata/size read errors while keeping mutating purge `--json` invocations rejected with exit `1`.
- Added `--overlay` for `--init-config` (`cleaner --init-config --overlay`) to scaffold a minimal `include|<canonical-source>` user overlay at `${XDG_CONFIG_HOME:-$HOME/.config}/linux-cleaner/cleaner.conf` (mode `0644`, never overwriting, symlink-safe, and validating canonical paths pre-write) instead of duplicating every upstream target row.
- Added `--init-env` to copy the shipped systemd timer environment template (`linux-cleaner.env.example`) atomically to `$HOME/.config/linux-cleaner/env` (mode `0644`, ignoring `XDG_CONFIG_HOME` to match systemd's `EnvironmentFile=-%h/.config/linux-cleaner/env`, refusing symlinks and overwrites, requiring no `cleaner.conf`, and enforcing `--json`, `--overlay`, filter, and mode mutexes).
- Added `-t`/`--trash` support for `--init-env` (`cleaner --init-env --trash`) to enable `LINUX_CLEANER_TRASH=1` and `LINUX_CLEANER_TRASH_KEEP_DAYS=30` atomically in the created `$HOME/.config/linux-cleaner/env` while failing closed on conflicting templates and keeping bare `--init-env` invariant under ambient `LINUX_CLEANER_TRASH`.

### Changed

- `scripts/validate-runbook-examples.sh` now also validates `aur/aurgen.install.yaml` so mistyped CLI flags or `LINUX_CLEANER_*` env keys in the pacman install messages fail the check.
- `--init-env` now also refuses `-c`/`--config`, `-e`/`--exclude`, `--log`, and `--log-max-size` with exit `1` before creating any file (they were previously accepted and silently dropped without writing their `LINUX_CLEANER_*` keys into the scaffolded timer env file), while inherited `LINUX_CLEANER_CONFIG`, `LINUX_CLEANER_EXCLUDE`, `LINUX_CLEANER_LOG`, and `LINUX_CLEANER_LOG_MAX_SIZE` mirrors remain ignored by `--init-env`.
- `--init-env` refuses `--yes-danger` (it was silently dropped), and `--init-env --risk danger` notes that unattended timer runs still skip danger rows unless `LINUX_CLEANER_YES_DANGER=1` is added to the env file by hand.
- The config field-count error now reads `expected 5-8 fields, found N` (was `expected 5-7 fields`), since a target row may carry the optional `TRASH_POLICY` field.
- `make check-package` now also syntax-checks `install.sh`, `release-notes.sh`, and `scripts/validate-runbook-examples.sh` alongside `cleaner.sh` and `completions/cleaner.bash`, and installer tests now cover renamed-`BINNAME` uninstall, custom `SYSTEMDUSERUNITDIR`/`BINDIR`/`MANDIR` overrides, default `PREFIX=/usr/local` staging, and `make install`/`uninstall` `cleaner.conf.example` preservation (`U-195`).
- Replaced per-row `$(risk_to_int ...)` / `$(risk_lower ...)` and `$(expand_path_safe ...)` subshell forks with pure-bash ASCII in-process `_risk_to_int_to` and two-argument `expand_path_safe`, and cached `load_config_lines` across post-validation passes for the active `CONFIG_FILE`, eliminating redundant subprocess forks and duplicate config reads on large multi-target runs.
- `expand_config_globs` now pre-scans and caches shared `/**` directory traversals by prefix root so multiple recursive wildcard rows sharing one base directory (such as the five `/opt/**` rows in the default config) reuse a single `find` walk instead of repeating identical directory scans.
- `quarantine_unrecorded_entry_count` and `restore_quarantine` now index quarantine metadata references with associative arrays and in-process `trim_to`, replacing `O(N*M)` nested array scans while preserving unrecorded-entry counts and partial-restore metadata reconciliation.
- `format_bytes` now scales and rounds byte counts in pure bash integer arithmetic without spawning `awk` subshells, matching previous B/KB/MB/GB/TB rounding without 64-bit overflow and speeding up multi-target size formatting.
- Replaced `$(trim ...)` subshell forks with in-process `trim_to` across config validation, target listing, protected path collection, `--only-target`/`--exclude`/process-pattern trimming, quarantine inspection/restore loops, `--doctor` error formatting, and cleanup target loops, cutting subprocess forks on multi-hundred-target runs.

### Fixed
- Unprivileged whole-target permanent deletion (`delete_path_full`, including an idle `filter:cxx_build` tree) now makes user-owned read-only (`0555`) subdirectories writable without following symlinks before removing the target, so it is deleted completely instead of half-deleted with exit `1`. Aged and excluded file-by-file cleanup still leaves read-only subtrees untouched (a read-only cache such as a Go module cache is kept whole), and the `sudo` path never changes modes.
- `trash_expire_run` (`action:trash_expire`) now calls `_unlock_user_dirs` on each non-symlink expired Trash payload before `rm -rf`, so expired directories holding user-owned read-only (`0555`) subdirectories are removed cleanly along with their `.trashinfo` files without following symlinks.
- Factored read-only directory unlocking into a shared `_unlock_user_dirs` helper (no symlink following, user-owned directories only) used by `_purge_quarantine_session_dir`, `quarantine_move_full`, and `restore_quarantine`, so failed unprivileged cross-filesystem moves of trees holding `0555` directories cleanly remove redundant partial copies (leaving no unrecorded quarantine payload and allowing `--restore --backup-conflicts` rollback to proceed).
- `quarantine_move_full` now refuses an unprivileged whole-target cross-filesystem (or cross-mount) move before invoking `mv` when the source holds a non-empty directory the user cannot write (leaving the source untouched and failing the target with guidance to clean without `--trash` or with `sudo`, preventing GNU `mv` from deleting writable files before failing on the read-only directory); documented in `docs/QUARANTINE-OPS.md` and `cleaner.1`.
- `count_git_tracked` (`git_isolated`) now isolates `git` from global/system/env config and trace/stderr-redirect variables (`GIT_CONFIG_GLOBAL=/dev/null`, `GIT_CONFIG_NOSYSTEM=1`, `LC_ALL=C`, unsetting `GIT_CONFIG_COUNT`, `GIT_CONFIG_PARAMETERS`, `GIT_REDIRECT_STDERR`, `GIT_REDIRECT_STDOUT`, and all `GIT_TRACE*` variables), captures `git rev-parse` stdout and stderr separately without temporary files, accepts only an exact `true`/`false` stdout, classifies `fatal: not a git repository` across stderr lines while ignoring warning lines, and fails closed (skipping the target with `git-tracked check failed`) on any unexpected output, other `rev-parse` error, or same-filesystem ancestor `.git` / bare-repo `HEAD`+`objects` marker (stopping the ancestor walk at `stat -c %d` device boundaries unless `GIT_DISCOVERY_ACROSS_FILESYSTEM` is truthy, matching `git`'s own discovery)—preventing deletion of tracked files or bare repositories under `GIT_TRACE*` or malformed/unreadable `~/.gitconfig`, `/etc/gitconfig`, `.git/config`, worktree `gitdir:`, or bare repo config/HEAD files, while preventing stderr warnings or separate-mount targets under a dotfiles-repo `$HOME` from being falsely refused.
- `purge_quarantine_sessions` (used by `--purge-sessions` and inline `--trash-keep-*` / `--trash-max-size` retention) now restores `u+rwx` on user-owned directories inside a session without following symlinks before deleting payload entries first and `quarantine.meta` last, so sessions containing read-only (`0555`) directories purge cleanly and a failed purge keeps `quarantine.meta` intact instead of stranding an orphaned, corrupted session.
- `set_target_exclusions` now leaves file-level exclusions (`--exclude`/`--exclude-from`) off for `action:*` rows so `--dry-run` sizing and `--clean` credited bytes agree with what external and built-in actions actually remove; documented in `cleaner.1`, `docs/cli-reference.md`, and `examples/linux-cleaner.env.example` that `action:*` rows are not narrowed by `--exclude`/`--exclude-from` (use `--skip-actions` or `--exclude-target` to skip them).
- Bash completion (`completions/cleaner.bash`) now saves, disables, and restores `failglob` alongside `nullglob` and `dotglob` around the quarantine session glob, so completing `--restore`, `--purge-sessions`, `--hold-session`, or `--release-session` with `shopt -s failglob` and an existing empty `~/.cache/linux-cleaner/quarantine` directory still offers selectors and leaves the caller's `failglob`/`dotglob`/`nullglob` options unchanged.
- `Makefile` (`check-paths`) and `install.sh` (`check_paths`) now reject empty or non-absolute values for `PREFIX`, `BINDIR`, `SYSCONFDIR`, `MANDIR`, `DATADIR`, and `SYSTEMDUSERUNITDIR` before touching the filesystem on `install`, `uninstall`, and `install-man` (explicit empty values in `install.sh` no longer fall back via `:-`), preventing collapsed paths such as `BINDIR="" make uninstall` targeting `/cleaner`; documented in `docs/packaging-install-parity.md`.
- `release-notes.sh roll` now also rolls any `## Unreleased` rows in `docs/test-coverage-matrix.md` (overridable via `COVERAGE_MATRIX`) under `## <version> shipped feature inventory` (leaving `No unreleased rows yet.` under `## Unreleased` so `make pre-release`'s coverage-matrix guard passes right after step 3 of `RELEASING.md`), validating both files before modifying either and leaving `docs/test-coverage-matrix.md` untouched when `## Unreleased` has no rows or when only `CHANGELOG` is overridden.
- Synced documentation across `docs/configuration.md`, `docs/config-field-governance.md`, `docs/safety.md`, `docs/cli-reference.md`, `docs/reports-and-logs.md`, `docs/action-registry-governance.md`, `docs/QUARANTINE-OPS.md`, `RUNBOOK.md`, and `cleaner.1` with `cleaner.sh`: documented `filter:cxx_build` refusals (symlinked markers, `CMakeLists.txt`/`meson.build` source roots at the target or marker directory, `.git` within two levels) and file-by-file exclusion narrowing; aligned ordinary-target `sudo` rules (unsearchable ancestors/dirs, unowned sticky dirs, unwritable or foreign sticky parents, and unprivileged aged/excluded outside-`$HOME` dirs); documented `$HOME`-itself and existing-directory log path refusals; updated `RUNBOOK.md` and `cleaner.1` retention-timer guidance for field-8 `quarantine` rows, paired the cron `--report --json` example with `--check-health`, and noted `--skip-if-locked` beside `--lock-wait`; added missing `cleaner.1`, `docs/safety.md`, `docs/hermetic-test-guards.md`, and `MIN_AGE_DAYS` items to `docs/action-registry-governance.md`; and updated `docs/QUARANTINE-OPS.md` for `keep-latest:N` without a quarantine dir, non-directory quarantine bases, and symlinked/non-regular `quarantine.meta` refusals.
- `scripts/validate-runbook-examples.sh` now includes lowercase ASCII letters (using an explicit locale-safe character class) when extracting `LINUX_CLEANER_*` names so mistyped keys such as `LINUX_CLEANER_trash` or `LINUX_CLEANER_TRASHs` fail instead of being dropped or truncated to a valid key, and now extracts documented man-page env names only from `.B LINUX_CLEANER_` lines inside `cleaner.1`'s `.SH ENVIRONMENT` section rather than anywhere in the file.
- Unprivileged aged `--restore --backup-conflicts` intermediate-directory operational failures (`_backup_restore_conflict` returning exit code `1` on a failed `mv -T` or the `.1`-`.999` backup cap, or `_restore_mkdir_components` returning exit code `1`) now log `outcome=failed` under `--log` instead of `outcome=conflict`, matching `full`, aged-root, privileged aged-intermediate, and aged-leaf restore paths while still logging `outcome=conflict` on symlink/non-directory conflicts (`rc 2`).
- `--report` (`--json` and `--check-health`) now parses any `Interrupted:*` line in `last-report.txt` by trimming whitespace, taking the first word, and falling back to `"unknown"` when empty (matching `--doctor` and `--min-interval`), so `Interrupted:`, `Interrupted:SIGTERM`, and `Interrupted:  SIGTERM` no longer emit `"interrupted":null` or pass `--report --check-health`.
- `--doctor` (`last cleanup`, text and `--json`) now handles pre-1970 negative report modification times as stale (`WARN`, `last_cleanup.stale: true`) when `linux-cleaner-clean.timer` is enabled and reports `WARN` with `; cannot read report age` (failing `--doctor --strict`) when the `stat`/`date` age probe fails or returns a non-integer, instead of silently skipping the age and staleness checks.
- Cross-filesystem aged or exclude-filtered quarantine and restore partial-copy cleanup (`quarantine_privileged_aged_move`, unprivileged aged quarantine, and privileged/unprivileged aged restore) now allows `rm -f` to unlink a copied leaf symlink when the source itself is a symlink while keeping all ancestor symlink/non-directory checks, so a failed cross-filesystem symlink move (such as from a `0500` parent) no longer leaves an unrecorded symlink that corrupts the quarantine session or blocks `--restore --backup-conflicts` rollback.
- `risk_to_int` and other colored error/warning lines that interpolate CLI, config, or user-path text now print user text literally via `printf '%b%s%b\n'` (using `%b` only for colour codes) instead of `echo -e`, so backslashes such as `\c` in a config `RISK` field or CLI argument (for example `--risk 'bad\crisk'`) no longer truncate the diagnostic, drop the terminal colour reset and newline, or truncate `--check-config --json` `"error"`.
- `restore_quarantine` metadata writers now skip trimmed blank and `#`-comment lines (matching every `quarantine.meta` reader): selective `--restore --only` reconciliation no longer keeps indented comments or whitespace-only lines as retained targets when retiring the last real record, and the `aged` restore checkpoint rewrite preserves comment lines verbatim instead of rewriting a matching `# ...|<rel>|...` comment into an active `aged-restored` record.
- `quarantine_unrecorded_entry_count` and `quarantine_session_problem_count` now exclude only a regular-file `.hold` marker (`! ( -name .hold -type f )`), matching `restore_quarantine` and `set_session_hold`, so a directory or symlink `.hold` is counted as unrecorded in `--restore --dry-run --json` / `--list-sessions` and as a session problem when no active records exist instead of previewing clean and failing on real `--restore`.
- Session modification-time probes (`stat -c '%y' ... | cut -d'.' -f1`) in `--restore --dry-run`, `--list-sessions` (text and `--json`), and `--purge-sessions` (text and `--json`) now guard `stat` failures under `set -euo pipefail`, falling back cleanly to `date=?` (text) or `""` (JSON) instead of aborting silently.
- Every `quarantine.meta` reader (`quarantine_unrecorded_entry_count`, `quarantine_session_problem_count`, `print_session_contents`, `_emit_session_targets_json`, and `restore_quarantine`) now decides blank and `#`-comment lines on the trimmed whole line before splitting on `|`, so a non-blank record whose `TYPE` field is empty (such as `|0_Lost|/home/u/lost|false|1000|1000`) counts as an unknown-type problem record (`problem_record_count` incremented, `healthy: false`, `--doctor --strict` exit `1`, and `--restore` exit `1` keeping the session) instead of being skipped as blank.
- `log_operation` and `--doctor`'s `_collect_scheduler_env_problems` (`invalid log`) now require the resolved log path to lie strictly under the resolved `$HOME` and not be an existing directory, so `--log ~` (or `$HOME` itself) and existing directories under `$HOME` warn once and disable logging instead of failing with `EISDIR` on every event or rotating `${resolved_target}.1` beside `$HOME`.
- `release-notes.sh` (`extract` and `roll`) now checks readability after verifying the changelog exists and refuses changelogs containing merge-conflict marker lines (`^<<<<<<< `, `^=======$`, `^>>>>>>> `) with a clean `Error:` message and exit `1`, instead of leaking raw `awk`/`grep` `Permission denied` errors or exiting `2`.
- `--list-sessions` and `--purge-sessions SELECTOR --dry-run` (text and `--json`) with an unreadable `quarantine.meta` now check readability and silence `cat` in `quarantine_unrecorded_entry_count`, emitting only the single `Error: Failed to read quarantine metadata` line instead of leaking a raw `cat: ...: Permission denied` error.
- `canonicalize_physical` and `canonicalize_physical_privileged` now fail closed (matching kernel `ENOENT`) whenever a `..` component follows a nonexistent path component (such as `$HOME/absent/../link`, `$HOME/absent/../keep`, or `<blocked>/absent/../link`) instead of collapsing `..` lexically, closing the class of bypasses across symlink refusal, `--exclude-path`, and `--only-path` while genuinely missing tails continue to resolve; unprivileged target rows abort with `could not resolve target PATH`, blocked-ancestor targets defer resolution to `canonicalize_physical_privileged` and skip with `could not resolve target path as root`, `protect|` rows fail closed, and `--log` paths traversing a missing directory disable logging with `Warning: could not resolve log path; logging disabled.` without creating directories or writing a log.
- `--restore` (including `--dry-run` and `--dry-run --json`) with an unreadable regular `quarantine.meta` and `--report` (text and `--json`) with an unreadable `last-report.txt` now check readability before printing any stdout banner or opening the file, failing with a clean `Error:` message and exit `1` instead of leaking raw `bash`/`cat` `Permission denied` errors.
- Synced stale `--init-env` mutex bullets in `docs/cli-env-json-governance.md` (`--min-age`, `--action-timeout`, `--fail-fast`) and mutating `--json` notes in `docs/contract-baseline.md` and `RUNBOOK.md`, and extended `Mode Flag Exclusion Docs Parity` to validate `docs/cli-env-json-governance.md` against the refused-pair matrix.
- `--restore` (real and `--dry-run`) and session readers (`quarantine_unrecorded_entry_count`, `print_session_contents`, `_emit_session_targets_json`) now refuse symlinked or non-regular `quarantine.meta` files instead of following a symlink to an external regular file (exiting `1` and keeping the session on `--restore`, matching `--doctor` and `--list-sessions`).
- `canonicalize_physical_privileged` now resolves blocked-lookup paths component by component as root and refuses stepping past an existing non-directory or dangling symlink (mirroring `canonicalize_physical`) instead of collapsing `..` lexically with `realpath -m`, so a path such as `<blocked>/regfile/../keep` or a symlink loop skips with `could not resolve target path as root` rather than deleting a sibling.
- `quarantine_has_room` now calls `refuse_symlinked_quarantine` (exiting `1`) before running `mkdir -p` or `df` on `$HOME/.cache/linux-cleaner/quarantine`, preventing misleading free-space errors on symlinked bases and raw `mkdir:` stderr on regular-file bases.
- `quarantine_session_problem_count` now counts a symlinked or non-regular `quarantine.meta` (such as a directory or dangling symlink) as a session defect instead of treating it as absent and reporting the session healthy.
- `canonicalize_physical` now fails closed when a path steps through a component after an existing non-directory or dangling symlink (such as `$HOME/file/../keep` or `$HOME/dlink/../keep`), so cleanup aborts with `could not resolve target PATH` instead of resolving `..` lexically into a sibling while genuinely missing tails still resolve.
- A non-`action:trash_expire` `action:*` target blocked by an active process at execution time no longer adds its full directory size to `runtime_blocked_bytes` or prints `would be reclaimable otherwise`, matching plan-time `blocked_in_use_bytes` (`0` for actions that keep part of the directory).
- `--list-sessions` (text and `--json`), `--purge-sessions` retention selectors (`older-than:`, `max-size:`, `keep-latest:`), and inline `--trash-keep-*` retention now refuse an existing non-directory `~/.cache/linux-cleaner/quarantine` path with exit `1` instead of reporting zero sessions, matching `--doctor`, cleanup metrics, `--restore`, and `--purge-sessions all`.
- `--max-duration` now counts only remaining cleanable targets in `N targets not attempted` (on stdout and in `last-report.txt`), matching `Result: skipped=` instead of also counting trailing missing, clean, unsafe, blocked, or skipped rows.
- A process-blocked `action:trash_expire` target with expired entries now reports its reclaimable expired bytes in blocked in-use output (`; <size> would be reclaimable otherwise`, `Held by active processes:`, and `In use:`), matching ordinary blocked targets while keeping `0` when no entries are expired or the trash directory is invalid.
- `CHECK_PROCESSES` now fails closed (`process check failed`, skipping the target instead of treating it as idle) when a plain or `cmdline:` token contains non-ASCII bytes outside a UTF-8 `LC_CTYPE` locale (such as `LC_ALL=C`, `POSIX`, or an empty cron environment) or is not valid printable text in the active locale (such as invalid UTF-8 bytes or embedded tabs, which `procps-ng` rewrites to `?`), and runs the decodability check, comm prefix build, and `pgrep` query for non-ASCII tokens under an exported `LC_ALL` equal to the effective `LC_CTYPE` locale so an uninstalled sibling locale category (such as `LC_TIME`) no longer drops `pgrep` back to `C`; ASCII tokens are unchanged.
- An outside-`$HOME` target inside a sticky directory (such as `/tmp`) now requires `sudo` when running unprivileged and neither the parent directory nor the target is owned by the effective user, so `--dry-run --no-sudo --exit-code` skips it as requiring root instead of reporting it found and `--clean` escalates or skips cleanly instead of failing with `Operation not permitted`. A sticky outside-`$HOME` target directory the user does not own (a shared `1777` directory) requires sudo too, since the user may only remove their own entries there.
- `action:trash_expire` now requires `files/` (when present) to be a readable, searchable directory like `info/`, refuses trash/`info/`/`files/` directories not owned by the effective user (consistently across `--dry-run` and `--clean`), skips `.trashinfo` files not owned by the effective user, and never removes a `.trashinfo` file whose `files/` entry cannot be checked; `ACTION_TIMED_OUT` is also reset before each action so a failing `action:trash_expire` after an earlier action timeout reports `failed` instead of `timed out`.
- Selecting a zero-match wildcard or `filter:cxx_build` row with `--skip-actions`, `--min-age`, or an unrelated `--exclude-path` now exits `0` with nothing to clean (matching `--only-target`), while still exiting `1` when the selected row's literal prefix is itself excluded.
- An unwritable outside-`$HOME` directory target under a user-writable parent now requires `sudo` even when `MIN_AGE_DAYS` is `0` and no exclusions are active (so `--dry-run --no-sudo` skips it instead of reporting it found and `--clean` no longer fails with `Permission denied`), while active readable `filter:cxx_build` trees still report `clean` without `sudo`.
- Fixed data loss in the shipped `System Trash` target (`$HOME/.local/share/Trash`): plain `find -mtime +30` deleted files trashed today whenever their original mtime was over 30 days old and left their `.trashinfo` files orphaned, breaking file-manager Restore. Added the built-in user-level `action:trash_expire` action (requiring `MIN_AGE_DAYS > 0`, no `sudo` or external binary) that expires entries strictly by FreeDesktop `.trashinfo` `DeletionDate` (removing `files/<name>` without following symlinks and then `info/<name>.trashinfo`, removing orphaned expired `.trashinfo` files, leaving entries without a parseable `DeletionDate` or `.trashinfo` untouched, and refusing symlinked trash/`files`/`info` directories), and wired the shipped `System Trash` row to it.
- Selecting a configured wildcard or `filter:cxx_build` row with `--only-target`, `--only-target-exact`, `--exclude-target`, `--exclude-target-exact`, or `--retry-failed` when the pattern matches no directories now exits `0` with nothing to clean (or an empty `--list-targets` inventory) instead of failing with `No config target NAME matches`, while still failing when no configured row `NAME` matches.
- `--dry-run --no-sudo` (and `LINUX_CLEANER_NO_SUDO`) now reports targets requiring root as `skipped` (`requires root`) with `0` bytes—matching the real cleanup run—instead of `root`, keeping root-only bytes out of `total_reclaimable_bytes`, `--exit-code` `2`, `--min-reclaim`, and `Next:` hints.
- `filter:cxx_build` no longer takes a folder of project checkouts for build output: a build marker one level down that sits beside a `CMakeLists.txt` or `meson.build`, or any `.git` within two levels, now means source. With the shipped `/opt/**/build*` row, an idle `builds` folder of repositories could otherwise be deleted.
- A target that is git repository metadata (a `.git` directory or file, a path inside one, or a bare repository) is now skipped; `ls-files` counts none of it as tracked, so the git-tracked guard let it through. A `.git` entry or a path inside one is refused by name, so this also holds as root, without git, with a corrupt repository config, or when the `.git` or its parent is unreadable: it is refused before any sudo probe, so it no longer asks for a password or is reported as needing root.
- A wildcard whose literal prefix still names the filesystem root (`/./*/build`, `/tmp/../*/build`) is now refused like `/*/build` instead of walking `/`.
- Privileged (`sudo`) steps now re-verify their paths as root right before they run, so the invoking user or same-user malware swapping a directory for a symlink mid-run cannot redirect them: a cleanup target must still resolve to the path planned at analysis before a `sudo` delete or quarantine move; quarantine staging directories are created one by one and checked for symlinked components, files move with `mv -T` into new destinations and ownership returns with `chown -hR`; a restore source must stay inside its session with no symlinked component, `.` record path components are refused, and every restore `chown` re-checks its ancestors. See the new "Same-user races during a privileged run" section of the threat model for the residual window.
- The ancestor check used by restore and the new re-checks walks the whole chain in one `sudo` process instead of up to three per directory level.
- Privileged file-by-file quarantine and restore do each file's checks, directory creation and move in one root step (about two `sudo` calls per file for quarantine, three for restore), so a subdirectory swapped for a symlink after the file listing is refused too; restore destinations are re-checked before every privileged `mkdir`, conflict backup, cleanup and rollback, and leaves move with `mv -T`. A failed root probe now fails closed.
- A privileged quarantine move that fails mid-copy re-checks its session as root right before removing the partial copy, a missing root-resolved target is reported as missing instead of being dropped by `--exclude-path`, and dropping a root-resolved target keeps `--skip-actions` and `--min-age` "no target remains" errors exact.
- A configured target whose `..` hides a root-only parent (`/srv/priv/link/..`) is resolved as root instead of collapsing to that parent, a root-resolved target is held to `--exclude-path` and `--only-path` again, and the privileged restore hands created directories to their owner in one root pass that re-checks each one right before its `chown -h`.
- A root-only target behind a symlinked parent outside `$HOME` is resolved as root before cleaning instead of failing as "path changed since analysis", and a privileged delete target that vanished before cleanup is a no-op again.
- `CHECK_PROCESSES` matches a plain process name longer than the kernel's 15-byte limit on the bytes the kernel keeps: a multibyte name such as `İndirici_servisi` was counted in characters, stayed over the limit, was refused by `pgrep` and read as idle, so its target was cleaned while the process ran.
- A `full` restore record whose original path ends in `/` no longer deletes an existing file there: `file/` failed the conflict check with ENOTDIR, the move failed, and the partial-copy cleanup removed the file at the stripped path (also through sudo). Restore now uses one slash-stripped path throughout and moves with `mv -T`.
- A failed privileged aged restore with `--backup-conflicts` no longer hands a rolled-back original to the record owner: the deferred `chown -h` of recreated directories also reached a root-owned file that the rollback had put back at a path the restore had created.
- A `--restore --dry-run` preview now reports an `aged-restored` checkpoint whose staging still holds files (or is a symlink or a file) as `conflict`, matching the real restore that fails it, instead of `already restored`.
- The cleanup lock probe looks for a holder on the cleaner's fd 9 before stat-ing every open fd, so `--list-sessions`, `--doctor` and purge previews stay fast on a busy desktop while another run holds the lock.
- The GNU userland preflight (`--doctor`, and the refusal before deleting) now also checks `mv -T`, which the report, quarantine metadata and metrics writes rely on.
- A directory at the cleanup report path (`last-report.txt`) now fails the save with a warning; the temp report was moved into it, left behind on every run, and `--json` then failed with `No cleanup report yet.`
- The symlink refusal now looks past trailing `.` and `..` components: `link/.` (the link's target) and `link/..` (that target's parent) were cleaned while `link` itself was refused.
- The operation log is now created and written through its resolved path, so a resolvable `..` in `--log` is written and `--log-max-size`-rotated through that resolved file inside `$HOME` without creating directories outside `$HOME`, while a `--log` path whose `..` follows a missing directory fails resolution and disables logging with a warning.
- `--init-config` now refuses a symlinked `XDG_CONFIG_HOME` parent also when the variable ends in `/`; the trailing slash made the symlink check follow the link and write through it.
- `--doctor` warns (and fails `--strict`) when `~/.cache/linux-cleaner/quarantine` exists but is not a directory, instead of reporting zero sessions.
- `--report --json` treats `Result:` counters with leading zeros (a hand-edited report) as malformed (`null`) instead of emitting invalid JSON numbers, so `--check-health` fails on them.
- `--min-age` now skips `action:*` rows before the risk ceiling: a selected ordinary row above `--risk` no longer makes the run fail with "No eligible config target remains", and an action row is no longer counted in `hidden_by_risk`.
- `--quiet` now also hides the per-target `Cleaning <target> at <path>...` line of a cleanup run.
- An aged (file-by-file) quarantine move that fails mid-copy across filesystems no longer leaves a truncated copy in the session for a later restore to put over the intact file.
- `--restore --backup-conflicts` now removes a partial copy left by a restore move that failed mid-copy (only when the quarantined source still holds every copied entry) and rolls the `.pre-restore-<session>` backup back, so the original content returns and a retry restores cleanly.
- A privileged aged restore gives the directories it recreates the recorded owner instead of leaving them `root:root` with mode `0700`, which locked a service-owned cache out of its restored files; the ownership is handed over only after every file is in place, deepest first and without following links, so the owner cannot swap a directory for a symlink while root still writes through it.
- `--restore` now treats an aged record whose payload is a symlink or not a directory as missing (preview `missing`, real restore fails and keeps the record) instead of reporting it restorable and then marking it `aged-restored` while restoring nothing.
- The session integrity audit (`--list-sessions`, `--doctor`, the purge preview) now flags an `aged-restored` record whose staging entry `--restore` cannot retire (a symlink, a non-directory, or one still holding files).
- `--min-free-path` refuses a path containing a line feed, as `--doctor` already did for `LINUX_CLEANER_MIN_FREE_PATH`.
- `cleaner.sh`, `install.sh`, `release-notes.sh` and the test scripts now resolve their own directory with `CDPATH` cleared, so running one by a relative path with `CDPATH` exported no longer captures the directory twice (install failed; a checkout run missed the `cleaner.conf` beside the script).
- A config row with fields but an empty risk level (`|NPM Cache|/path|...`) now fails validation with its file and line; it was silently skipped like a comment.
- `--exclude` holding only separators or blanks (`","`, `" , "`) no longer switches targets to file-by-file mode, which left each target directory behind.
- An interactive run on a terminal now prompts for `sudo` (`sudo -v`) when a target needs root and no credentials are cached; the prompt gate looked at a stdin the analysis loop had redirected, so every such target was skipped without asking. A run without a terminal still never prompts.
- A `CHECK_PROCESSES` name that starts with `-` (a login shell shows as `-bash`) is matched as a process name instead of being parsed as a `pgrep` option.
- A user-level `action:*` row (`uv_cache_prune`, `pnpm_store_prune`, `hf_cache_prune`, `nix_store_gc`, `flatpak_unused`) whose path is unreadable no longer probes or prompts for `sudo`; it runs as the invoking user, as documented.
- `--dry-run --exit-code` and `--dry-run --show-matches` no longer refuse an inherited `LINUX_CLEANER_FORCE=1` (set by the shipped env template, and so by `--env-file ~/.config/linux-cleaner/env`): `--dry-run` overrides it, while a CLI `--force` is still refused.
- `--restore --backup-conflicts` now backs up a colliding file whose name ends in a line feed instead of the unrelated file whose name it collapsed to, which was then left unbacked-up and overwritten.

- Mutating cleanup runs now atomically write a provisional `Result: incomplete (started <timestamp>)` report to `${XDG_STATE_HOME:-$HOME/.local/state}/linux-cleaner/last-report.txt` right before the cleanup pass (after confirmation and under `cleaner.lock`, without touching Prometheus metrics) and overwrite it when the run finishes or handles `SIGINT`/`SIGTERM`, so a run killed by `SIGKILL`, the OOM killer, systemd's post-timeout `SIGKILL`, or a power cut no longer leaves the previous run's fresh success report hiding the crash from `--report --check-health` (`Unhealthy: cleanup did not finish (killed or still running).`), `--report --json` (`"result":"incomplete"`), or `--doctor` (`WARN: last cleanup: ... incomplete ...`, failing `--doctor --strict`).
- `--doctor` now also emits a `quarantine retention` warning (`WARN: quarantine retention: daily timer config quarantines rows (...) ...`, JSON `quarantine_retention.warn: true`, and exit `1` under `--strict`) when `linux-cleaner-clean.timer` is enabled without `LINUX_CLEANER_TRASH` and the timer's configuration file (`LINUX_CLEANER_CONFIG` resolved against `$HOME`, or the resolved `CONFIG_FILE`) carries any field-8 `quarantine` row while none of `LINUX_CLEANER_TRASH_KEEP_DAYS`, `LINUX_CLEANER_TRASH_MAX_SIZE`, `LINUX_CLEANER_TRASH_KEEP_LATEST`, or `linux-cleaner-retention.timer` bounds quarantine growth.
- `--restore` no longer treats a payload-less `full` record as already restored (dropping its record and session) when the destination is a symlink or is reached through a symlinked or non-directory ancestor; it reports `conflict` in `--dry-run` text and `--json` and keeps the record.
- `--doctor` and the manual-run `Daily timer:` note now read `KEY = value` and `KEY =value` lines in `~/.config/linux-cleaner/env` and `monitor.env` the way systemd's `EnvironmentFile=` does, instead of ignoring them and reporting defaults.
- Aged and exclusion-filtered target sizing now sums `du -sb -0` records in bash, so a file name containing a line feed followed by digits can no longer inflate the planned reclaim total or open `--min-reclaim`, and the sum no longer depends on gawk (mawk read the NUL separator as paragraph mode and counted only the first file).
- `--trash` file-by-file quarantine and aged `--restore` now keep a trailing line feed in a directory name when deriving its parent, so such directories can be quarantined and restored instead of failing the target on every run.
- Target names and paths now print literally (backslash escapes such as `\c` are no longer interpreted) in the danger and `--interactive` confirmation prompts, per-target status lines, cleaning/restoring announcements, and restore, purge, session-listing and quarantine messages; color codes are now stored as escape bytes.
- The quarantine/restore free-space guard (`move_has_room`) now compares mount points as well as device ids, so a move between bind mounts of one filesystem (which `rename(2)` refuses with `EXDEV`, making `mv` copy) is checked for free space.
- A cross-filesystem whole-target quarantine move that fails mid-copy now removes the partial copy from the session instead of leaving unrecorded payload behind; the source is never touched.
- `cleaner.1` now lists `TRUE` and `YES` for every boolean environment mirror and `flatpak` among the `--min-reclaim`-exempt prune actions, matching the code and `docs/cli-reference.md`.
- Quarantine session enumeration (`collect_quarantine_sessions`) now reads `find -mindepth 1 -maxdepth 1 -type d ... -print0` via `print0_with_status`, skips entries whose name contains a line feed or slash with a stderr warning, and sorts kept session directories in `LC_ALL=C` order across `resolve_quarantine_session_dir` (`latest`), `--list-sessions` (text and `--json`), and every `--purge-sessions` selector (`all`, `latest`, `older-than:DAYS`, `max-size:SIZE`, `keep-latest:N`), preventing a newline-named quarantine entry from splitting into a `$PWD`-relative target during purge, restore, hold, or listing.
- `--restore` now checks every ancestor directory above the recorded destination (`restore_ancestor_conflict`, probing with `sudo` for `use_sudo=true` records) and refuses restoration with `Conflict detected` (`outcome=conflict`, keeping the payload and `quarantine.meta` record and reporting `conflict` in `--dry-run` text and `--json`) when any ancestor is a symlink or not a directory, preventing parent symlinks planted after quarantine from redirecting restored files outside the recorded tree.
- `release-notes.sh` now rejects explicit empty date arguments (`roll <ver> ""`) and unexpected extra positional arguments across `roll`, `extract`, and `--help` with usage output and exit `1` instead of silently defaulting to today's date or ignoring trailing arguments, and enforces explicit ASCII `[0123456789]` digits under `LC_ALL=tr_TR.UTF-8` (`U-198`).
- `completions/cleaner.bash` (`_cleaner`) now locates the last unquoted, unescaped `:` and matches shell-dequoted prefixes against `compgen -f` replies (while expanding `~/` before `-d` directory checks), fixing doubled prefixes on backslash-escaped/quoted colon paths (`dir\ with\ space/x:y`, `"a":b`), preserving quoted/escaped colons (`"dir with space/x:y`, `a\:b`), and appending `/` with `nospace` on `~/...` colon directories (`U-197`).
- `completions/cleaner.bash` (`_cleaner`) now checks `COMP_LINE` whitespace boundaries before rejoining `:`-split `COMP_WORDS` tokens and scopes `local IFS=$' \t\n'`, so trailing-colon values followed by whitespace (`--only foo: --dr`, `--purge-sessions older-than: --dr`) and non-default caller `IFS` values complete options and selectors cleanly (`U-196`).
- `install.sh` now rejects extra positional arguments and explicit empty arguments (`""`) with usage output and exit `1` before modifying `DESTDIR`, and both `install.sh --help` and `make help` now document `BINNAME` and `PKGNAME` in `Vars:` (`U-194`).
- `install.sh` and `Makefile` now validate `BINNAME` and `PKGNAME` against explicit ASCII basename characters (`[0-9A-Za-z._-]`, rejecting empty, `.`, `..`, leading `-`, spaces, slashes, and non-ASCII letters such as `cleaner_ı`/`cleaner_İ`/`pkg_ı` under `LC_ALL=tr_TR.UTF-8`) on both `install` and `uninstall` before touching `DESTDIR` (`U-193`).
- `expand_config_globs` and `_expand_glob_parse_pattern` now require wildcard `PATH_EXPRESSION` values to resolve to an absolute path starting with `/`, emitting a warning and leaving relative wildcard patterns unexpanded instead of scanning relative to `$PWD` (`U-192`).
- `scripts/validate-runbook-examples.sh` now exports `LC_ALL=C` and spells `[ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_]+` explicitly so Turkish UTF-8 host locales (`tr_TR.UTF-8`) do not truncate `LINUX_CLEANER_*` names at uppercase `I` (`U-191`).
- `.github/workflows/release.yml` now uses the GitHub Actions tag glob `'v[0-9]*.[0-9]*.[0-9]*'` (instead of `'v[0-9]+.[0-9]+.[0-9]+'`, where `+` was matched literally) and enforces an early `Validate release tag format` step (`^v[0123456789]+\.[0123456789]+\.[0123456789]+$`) before running release steps (`U-190`).
- `--restore --backup-conflicts` (`_rollback_aged_backups`) now prunes empty intermediate directories beneath `dir_target` with `find -depth -type d -empty -delete` instead of aborting on `rmdir` `ENOENT`/`ENAMETOOLONG` when nested directory creation or long-path moves fail, ensuring backed-up intermediate `aged` collisions (`dir_backup`) roll back atomically while populated directories remain preserved (`U-189`).
- `--doctor` (`daily timer plan` and `monitor.env` via `_collect_scheduler_env_problems`) now detects all remaining startup-fatal scheduler environment errors before timer startup fails pre-lock: non-existent `LINUX_CLEANER_MIN_FREE_PATH`, non-absolute or non-existent `LINUX_CLEANER_ONLY_PATH` / `LINUX_CLEANER_EXCLUDE_PATH`, missing/unreadable/non-regular/CR-containing `LINUX_CLEANER_EXCLUDE_FROM` (resolving relative paths under `$HOME`), empty comma-separated entries in `LINUX_CLEANER_ONLY_TARGET` / `LINUX_CLEANER_EXCLUDE_TARGET`, and combined `ONLY_TARGET`+`ONLY_TARGET_EXACT` / `EXCLUDE_TARGET`+`EXCLUDE_TARGET_EXACT` settings (`U-188`).
- `--doctor` now validates `LINUX_CLEANER_TRASH_KEEP_DAYS` as ASCII digits before exempting `quarantine_retention` (and when reporting `invalid keep-days`, including under `tr_TR.UTF-8`), exposes additive `daily_timer_plan.max_size` in `--doctor --json` matching human `max-size=` output, and `docs/configuration.md` now notes both `--trash-keep-days` and `--trash-max-size` alongside `--only-path`.
- `--restore --backup-conflicts` now rolls back a backed-up non-directory `aged` root collision (`aged_root_backup`) and prunes empty subdirectories when the per-file restore loop fails before placing any file in the destination directory, while preserving partially restored payloads and backups when sibling files succeeded.
- `--log-max-size` now rejects missing trailing arguments and explicit empty strings (`--log-max-size ""`) with `Error: --log-max-size requires a size argument.` instead of aborting with a bash `set -u` `$2: unbound variable` error or silently clearing `LINUX_CLEANER_LOG_MAX_SIZE`.
- `--restore --backup-conflicts` now rolls back backed-up intermediate `aged` directory collisions (`dir_backup`) and cleans empty newly created subdirectories when nested directory creation, leaf backup, or file restoration fails before populating that directory.
- `log_operation` now suppresses bash input-redirection errors around `wc -c < "$target"` when `--log-max-size` inspects an unreadable append-only (`0200`) log file, avoiding leaked localized `Permission denied` diagnostics on stderr while continuing to append cleanly.
- Live `aged` quarantine restoration now rejects an existing non-directory destination at the target root or any intermediate parent path with `Conflict detected` and `outcome=conflict` (matching `--restore --dry-run`) instead of leaking `mkdir` errors and logging `outcome=failed`.
- `--restore` now authenticates through `ensure_sudo` before probing a missing privileged (`use_sudo=true`) `full`-target payload's original path, drops stale records without invoking `sudo` when the restored destination is already visible without root, and records `outcome=failed` (`sudo authentication failed`) instead of misreporting unverified protected paths as `missing`.
- Startup now rejects relative `HOME` values (`!= /*`) with an explicit error and exit `1` before expanding target rules or initializing XDG/timer user files, preventing home-directory boundaries from resolving relative to `PWD`.
- `--init-config` and `--init-config --overlay` now verify source configuration readability before creating `${XDG_CONFIG_HOME:-$HOME/.config}/linux-cleaner` or writing `cleaner.conf`, preventing broken `include|` overlays or leftover empty directories on unreadable sources.
- `--action-timeout` now compares elapsed microsecond durations without 64-bit integer multiplication overflow, so an `action:*` command that exits `124` or `137` immediately under a large decimal timeout (such as `10000000000000` or `99999999999999999999`) is reported as `failed` instead of `timed out`.
- Named `--purge-sessions <session>` and `--restore <session>` now refuse a symlinked session entry (matching `--hold-session` and `--release-session`), `--restore latest` prints `Error: Failed to enumerate quarantine sessions.` when `find` fails on an unreadable quarantine directory, and `LINUX_CLEANER_METRICS_FILE` warns and omits `linux_cleaner_quarantine_bytes` when `~/.cache/linux-cleaner/quarantine` is a symlink to a directory.
- Nonexistent outside-`$HOME` targets under searchable read-only parents (such as `/opt/...` or `0555` directories) are now reported as `missing` instead of requiring `sudo` in unprivileged `--dry-run` and `--clean` runs, while targets behind unsearchable (`! -x`) directories or ancestors still require `sudo`.
- Permanent file-by-file cleanup of aged or excluded directory targets now treats follow-up empty-directory pruning as best-effort (matching `--trash` mode), so an empty directory inside a read-only preserved subdirectory no longer fails the target or drops reclaimed byte accounting while file traversal or deletion failures still exit `1`.
- `--doctor` now trims quoted whitespace on `LINUX_CLEANER_ONLY_PATH` and `LINUX_CLEANER_TRASH_KEEP_DAYS` in `~/.config/linux-cleaner/monitor.env` before checking for a conflict, and warns when `monitor.env` is a non-regular path such as a directory, matching systemd's `EnvironmentFile=-` semantics.
- `--restore` no longer rewrites `quarantine.meta` when zero records were restored (such as when every selected record is refused as malformed or skipped on conflict), preserving the metadata file's permissions, inode, and contents unchanged.
- Directory-style `--exclude` and `exclude:` patterns ending in `/` (such as `sub/`, `a/b/`, and `sub///`) now strip trailing slashes before building `find` exclusions so subdirectories and their files are excluded, while preserving `/` and refusing to collapse `*/` into bare `*`.
- `strip_trailing_slashes` now uses `printf '%s\n'` instead of `echo`, preserving inputs such as `-n`, `-e`, `-E`, and `-ne` instead of consuming them as `echo` options and collapsing them to an empty path.
- `-i/--interactive` and `-f/--force` now mutually clear each other so the last flag wins (including `-i` overriding `LINUX_CLEANER_FORCE=1`), while `--clean` continues to preserve either flag.
- Outside-`$HOME` single files under unwritable (`0555`) parents and existing `0555` directories now require `sudo` (and skip as `requires root` when unavailable) even when `MIN_AGE_DAYS > 0` or exclusions are active, while user-writable `0755` directories under `0555` parents still clean file-by-file without `sudo`.
- Exit-trap Prometheus metrics export (`LINUX_CLEANER_METRICS_FILE`) now runs only after pre-lock validation, non-cleanup mode dispatch, and `cleaner.lock` acquisition succeed on the cleanup path, so lock contention, invalid `--only-path` / missing-config pre-lock failures, and failed `--purge-sessions --force` or `--restore` runs leave any existing metrics file untouched while post-lock cleanup failures still record `linux_cleaner_last_run_success 0`.
- Systemd `EnvironmentFile` parsing in `print_timer_note` and `--doctor` now shares `unquote_env_value` / `read_systemd_env_file` to trim surrounding whitespace and strip only one matching outer single- or double-quote pair, preserving embedded quotes in paths and values.
- `--doctor` now preserves trailing newlines in `XDG_STATE_HOME` when resolving `last-report.txt`, preventing saved cleanup summaries under newline-terminated `XDG_STATE_HOME` directories from being missed as `none recorded`.
- `parse_size_bytes` now strips leading zeros before checking 64-bit digit length and overflow bounds, so zero-padded valid sizes such as `0000000000000000001G`, `000000000000000000000`, and `max-size:0000000000000000001K` parse cleanly while real overflows like `99999999999T` still fail.
- Shared `/**` prefix walks in `expand_config_globs` now verify full `glob_components_match` (splitting on `/` without truncating on newlines) before checking unsafe transport characters in `_expand_glob_accept_match`, preventing spurious safety warnings on unrelated non-matching directories while still warning accurately on matching newline-containing paths.
- Active readable `filter:cxx_build` directories with `MIN_AGE_DAYS > 0` under unwritable (`0555`) parents now probe recent non-excluded activity before requiring `sudo`, preventing active build trees from reporting `[ROOT]`, inflating `total_reclaimable_bytes` and `--exit-code` in `--dry-run`, or failing as `requires root` in `--clean`, while preserving `requires root` for idle or unreadable trees and git-tracked precedence.
- `run_action`, `_send_desktop_notification`, `with_sudo`, and `ensure_sudo` now close `cleaner.lock` fd `9` (`9>&-`) when spawning external commands so helper processes outliving `--action-timeout`, `notify-send`, or `sudo` cannot hold the exclusive mutation lock open after `cleaner` exits and block subsequent mutating runs.
- `has_matching_files` now scans `-mindepth 1` non-excluded files and symlinks for `MIN_AGE_DAYS=0` directories whenever `--exclude`, `--exclude-from`, or per-row `exclude:` rules are active, preventing all-excluded directory targets from reporting `status="found"` / `--exit-code 2` or creating empty quarantine sessions under `--trash` while still cleaning eligible files (including zero-byte files).

## [1.9.1] - 2026-10-27

### Changed

- Configs with wildcard rows are faster to list and clean: each wildcard match and each listed target is now handled without starting extra shell processes. With the shipped config's `/opt/**` rows, `--list-targets --json` takes about half as long as in 1.9.0, and cleanup and dry runs expand those rows the same faster way. Output is unchanged.

## [1.9.0] - 2026-10-26

### Added

- Manual runs print `Daily timer: <state> risk=<risk> env=<path>` after the plan when `linux-cleaner-clean.timer` is installed, because they do not read the timer's `~/.config/linux-cleaner/env` and so may preview a different risk than the timer cleans. Runs whose stderr is the journal, such as the timer's own, and `--quiet` runs omit it.

### Fixed

- Package-cache actions (`paccache`, `pacman`, `apt`, `dnf`, `zypper`, `apk`) credited the whole planned cache size as reclaimed, even when the action kept most of it or removed nothing (`paccache -rk1` reporting no candidates still counted `6.01 GB`). They now credit the bytes that left the cache directory, measured again after the action, in the result, saved report, JSON and metrics. The plan marks their size as `(cache size; the action may keep part)`.

## [1.8.0] - 2026-10-25

### Added

- Cleanup metrics now include `linux_cleaner_last_run_duration_seconds`, the elapsed seconds from the parsed `Result:` line. Runs that exit before that line omit the sample instead of reporting `0`.
- Dry-run JSON (`--dry-run --json`) now includes `hidden_by_risk` (`{"medium":N,"danger":M,"names":[...]}`), reporting the counts and names of selected targets above the `--risk` ceiling without analysing them.
- Cleanup metrics now include `linux_cleaner_quarantine_bytes`, the current `du -sb` size of `~/.cache/linux-cleaner/quarantine` after inline retention, including previous sessions. An absent directory reports `0`; measurement failures warn and omit the sample without affecting the other gauges or cleanup status.
- `--purge-sessions SELECTOR --dry-run` previews selected session names and sizes under `Would purge`, reporting held sessions skipped by bulk selectors, without confirmation, deletion, locking, or log/report writes, even with inherited `LINUX_CLEANER_FORCE`. It uses the real purge's selector and hold rules, rejects JSON, and preserves later cleanup-flag precedence (`--dry-run --force` still purges).
- CLI-only `--report --check-health SECONDS` preserves text or JSON output and exits `0` only when the saved report is recent enough and successful (including skips). Missing, unreadable, symlinked, stale, future-dated, failed, interrupted, retention-failed, or unrecognized reports exit `1` with a one-line reason on stderr. Age uses the file mtime; no config or timer is required.
- `--min-free-path PATH` and `LINUX_CLEANER_MIN_FREE_PATH` select the filesystem measured by `--min-free` (default: `HOME`). Requires an absolute existing path and a CLI or environment min-free threshold; invalid input exits `1`. Failed probes warn and cleanup proceeds. The option refuses read-only and session modes, completes paths in bash/zsh/fish, and is carried with `--min-free` into dry-run `Next:` commands. JSON `would_skip` and `--exit-code` use the selected filesystem.
- CLI-only `--exit-code` makes text and JSON cleanup previews exit `2` when cleanup would run, or `0` when `--min-reclaim`, `--min-free`, or nothing to clean would skip it; errors remain `1`. Refuses cleanup and other modes, stays out of the `Next:` command, and does not journal the intentional `2` as a failure.
- `--fail-fast` and `LINUX_CLEANER_FAIL_FAST` stop cleanup after the first failed target's accounting, leave later targets untouched, and skip inline retention even if the last target failed. The printed and saved report names the target and remaining count; the run exits `1`. Safety skips and blocked targets do not stop the run. The flag refuses non-cleanup modes (including hold/release), inherited values are ignored there, and dry-run `Next:` commands carry the modifier. Notifications and metrics are unchanged; without the modifier, cleanup and retention continue after failures as before.
- `--hold-session SESSION` and `--release-session SESSION` (`latest` or a timestamp, validated like `--restore`) protect one quarantine session while a partial restore is being resolved, without disabling retention for the others. A hold writes a private `.hold` marker under the mutation lock and leaves the session mtime unchanged. Every bulk `--purge-sessions` selector and inline `--trash-keep-days` retention skip a held session with `Skipping held session <name>`, even with `--force`; purging a held session by name or as `latest` exits `1` instead of picking another session. `--list-sessions` ends a held session's line with `held` and adds JSON `held` (`true`/`false`); the marker is not an unrecorded entry. A complete restore removes the marker with the session. Both modes refuse every other mode, cleanup filter and modifier, `--dry-run`, `--clean`, `--interactive`, and `--json`, and complete session names in bash, zsh and fish.
- `--action-timeout SECONDS` and `LINUX_CLEANER_ACTION_TIMEOUT` bound each `action:*` command (paccache, pacman, apt-get, dnf, zypper, apk, uv, pnpm, hf, nix-store) with `timeout --kill-after=10`. A hung action prints `Error: Action '<action>' for '<name>' timed out after SECONDS seconds.`, counts as a failed target, and the run continues with the remaining targets, retention, and the result report instead of waiting for the clean unit's `TimeoutStartSec`. `0` or unset keeps actions unbounded; a positive limit in a cleanup run requires `timeout(1)`. The option refuses the read-only and restore/purge modes like `--min-age`.
- `--restore SESSION --dry-run` previews each selected record as `would restore`, `conflict`, `already restored`, `missing`, or `unknown type`, honours `--only` and `--only-exact`, and exits `0` without locking, sudo, file moves, logging, metadata changes or session mtime resets.
- A dry-run `Next:` hint repeats the options that shaped the preview: after an explicit config, a risk above `safe`, `--trash`, or a selection or age option (`--exclude`, `--only-target`, `--exclude-target`, `--only-path`, `--exclude-path`, `--min-age`, `--trash-keep-days`, `--action-timeout`, or their environment variables), it prints the full `cleaner --clean ...` command with each value quoted by `printf %q`, so applying it plans the previewed targets instead of a wider default plan. A bare preview still prints `cleaner --clean`.
- `--doctor` shows the enabled daily timer's plan from `~/.config/linux-cleaner/env`: risk ceiling, quarantine or permanent deletion, keep days, and env path. Without an env file it shows `risk=safe deletion=permanent keep-days=none (no env file)`; disabled timers print no plan line. An invalid env risk or keep-days value, an unreadable or schema-invalid `LINUX_CLEANER_CONFIG` from that file (a relative path checked under `HOME`), `LINUX_CLEANER_ONLY_PATH` together with keep-days, or an unreadable env file turns the line into a `WARN`. The retention warning and exit status are unchanged.
- `--doctor` shows the last cleanup's saved time and result, or `INFO: last cleanup: none recorded`; failed, interrupted or retention-failed runs (the last append `; retention failed`) and reports modified more than two days ago with the clean timer enabled produce `WARN` without changing the exit status. Symlinked reports and state directories are not followed.
- A `--trash` cleanup that quarantined something prints `Undo: cleaner --restore <session>` after its summary; `--quiet`, `--report`, and notifications are unchanged.
- Plan reports count and name selected targets above the `--risk` ceiling as not analysed, with a hint to preview medium or danger targets; JSON and metrics are unchanged.
- Failed cleanups emit one journal error-priority summary when stderr matches `JOURNAL_STREAM`, including interrupted and early non-zero cleanup exits, failed or early-exiting `--purge-sessions` runs, failed dry runs, and retention failures, so `journalctl --user -t linux-cleaner -p err` finds failed scheduled runs.
- Env-only `LINUX_CLEANER_PREVIEW_METRICS_FILE` atomically exports cleanup dry-run timestamp, planned reclaimable bytes, and would-skip gauges to a separate Prometheus textfile, including text and JSON previews.
- `[BLOCKED]` status lines include the matching process PID when available; JSON reasons remain unchanged.
- `--show-matches` lists eligible paths below each ordinary target in a text dry run, respecting age and exclusion filters; unfiltered targets show only their own path. File names holding control characters are shown shell-quoted on one line. The CLI-only flag rejects cleanup, JSON, and non-cleanup modes.

### Changed

- A cleanup narrowed with `--only-target` or `--exclude-target` no longer walks the directory trees of wildcard rows it filters out; on the shipped config `--list-targets --only-target NPM` drops from about 13 seconds to under one.
- Document the per-artifact default path, override, `$HOME`-confinement, runtime permission/symlink protection, and failure behavior contract in one table (`docs/reports-and-logs.md#artifact-locations`), with links from `docs/safety.md` and `docs/QUARANTINE-OPS.md`.
- Document which operations may use `sudo` in one privilege matrix (`docs/safety.md`), including the unattended difference: cleanup skips a root-requiring target, while `--restore` fails that record and exits 1.

### Fixed

- On a non-GNU userland, a cleanup that `--min-reclaim` or `--min-free` would skip now stops with the GNU refusal before inline quarantine retention runs; it previously purged old sessions and exited `0`.
- The git-tracked target guard ignores `GIT_DIR`, `GIT_WORK_TREE` and `GIT_INDEX_FILE` inherited from the environment (git sets them inside hooks and `git rebase --exec`), so a run started there no longer inspects another repository and cleans tracked files.
- A user-level prune action credits `0` bytes when a free-space probe fails, instead of counting the filesystem's whole free space as reclaimed in the summary, saved report, JSON and metrics.
- `--restore` and `--restore --dry-run` refuse structurally malformed `quarantine.meta` records before path probes or `sudo` when `rel_path` is empty, starts with `/`, or has a `..` component, `original_path` is not `/`-rooted or has a `..` component, `use_sudo` is neither `true` nor `false`, or a non-empty `uid`/`gid` is not all ASCII digits. Real restores report the failed rule on stderr, log `outcome=failed`, keep the payload and metadata line for recovery while restoring valid siblings, and exit `1`; previews print `invalid record  <original_path>` and exit `0`.
- `--log` works when HOME is a symlink: the inside-HOME check compared the resolved log path with the unresolved HOME and disabled logging.
- Config validation rejects a positive `MIN_AGE_DAYS` on an `action:*` row; the action ignored the age, so the plan showed an age-filtered estimate for a command that cleans the whole cache.
- Skip `filter:cxx_build` targets with `activity check failed` when an idle probe fails without finding recent activity, both during preview and immediately before cleanup, so unreadable build subdirectories cannot cause partial deletion.
- Cleanup always protects `$HOME/.cache/linux-cleaner`, including targets equal to, under, or containing it and wildcard matches, so broad cache targets cannot delete quarantine sessions, the operations log, or the live lock file. Text and JSON previews report these targets as protected even before the directory exists.
- The dry-run `Next:` command repeats `--min-reclaim`, so applying it still skips when the plan has fallen below the threshold.
- `make install` with a renamed `BINNAME` fails when one of its completion or service rewrite steps fails, instead of reporting success.
- Session listings, purge confirmations and purge previews print recorded original paths literally; a backslash sequence such as `\c` no longer cuts the path short.
- With a renamed `BINNAME`, both installers point the clean, retention and monitor services at the installed command; they still ran `cleaner`, so the timers failed or ran a different installation.
- Option names and long process names match in ASCII under every locale: under `tr_TR`, `--exclude --interactive` took `--interactive` as the pattern, and a long plain process name containing `i` was not cut to 15 characters, so its running process no longer blocked the target.
- Numeric options accept only ASCII digits: under a UTF-8 locale such as `tr_TR`, a value like `١` passed `--lock-wait`, `--min-age`, `--action-timeout`, `--trash-keep-days` and `--check-health` validation.
- An INT/TERM interruption during post-cleanup quarantine retention is saved in the cleanup report, so `--report --check-health` reports that cleanup was interrupted instead of returning healthy.
- Risk names match in any case under every locale: under `tr_TR`, `--risk MEDIUM`, `LINUX_CLEANER_RISK=MEDIUM` and `MEDIUM` config rows were rejected because bash lowercased `I` to a dotless `ı`.
- Quarantine enumeration reads `find`'s exit status from the stream instead of `wait` on a process substitution, which could lose an already-reaped child under heavy load and fail listing, purge, restore or aged quarantine with a false enumeration error.
- Skip wildcard matches whose paths contain control characters or backslashes, warning with shell-quoted paths before they can reach terminal output or cleanup; literal config paths are unchanged.
- Reject target paths combining `*` or `?` with `[` or `]` before analysis or deletion, preventing bracket classes from selecting a different directory; literal bracketed paths remain valid and tests pin their exact targets. A wildcard row whose `$HOME`, `$USER`, or `$XDG_*` expansion contains a bracket, which previously matched nothing silently, is now skipped with a warning.
- Compare a plain `CHECK_PROCESSES` name that contains `.` (such as `python3.13-debug`) on its first 15 characters, and ignore whitespace after `cmdline:`, so both forms match a running process instead of cleaning its cache.
- Exclude CMake and Meson source roots and symlink-only markers from `filter:cxx_build`, while retaining real build markers up to two levels deep, so broad build patterns cannot delete these source trees.
- Skip targets whose resolved path contains `|` (for example through a symlinked parent) before deletion or quarantine, with a reason in text and JSON. Such a path was written unescaped to `quarantine.meta`, and `--restore` moved the data to a truncated path while reporting success.
- Fail closed (`[SKIP]`, `git-tracked check failed`) when git refuses a repository (dubious ownership) during the git-tracked target guard, instead of treating the refusal as zero tracked files and cleaning the target. A path outside any repository is still treated as having no tracked files.
- Re-check a single-file age limit and a `filter:cxx_build` idle limit immediately before a whole-target delete or quarantine. A file or build tree rewritten after analysis is skipped and its planned size is not counted; an aged directory still filters with `find -mtime` at delete time.

## [1.7.1] - 2026-10-22

### Changed

- The AUR package now runs `make check-package` while building: a seconds-long smoke test (syntax, `--version`, `--help`, and the shipped config) that needs no git, network, or home directory. `make check` stays the full test suite.

### Fixed

- The test suite no longer fails when run from a release tarball unpacked inside another git repository (for example an AUR helper's build directory).

## [1.7.0] - 2026-10-21

### Added

- A target skipped because its application is running now shows how much space it would free otherwise: on its `[BLOCKED]` line, as `Held by active processes` under the savings total, and as an `In use: blocked=N would_reclaim=SIZE` line in the plan and final reports (also kept by `--report`). This space is not counted in the savings total, `--min-reclaim`, or `--json` sizes.

### Changed

- The Arch packaging files are now generated by [AURGen](https://github.com/eserlxl/aurgen) from `aur/aurgen.install.yaml`.

## [1.6.0] - 2026-10-19

### Changed

- Add `make lint`, which runs shellcheck over every tracked shell file listed once in the Makefile's `SHELLCHECK_FILES` (now also `scripts/validate-runbook-examples.sh`, `completions/cleaner.bash`, `linux-cleaner.install` and `PKGBUILD`); `make pre-release`, CI and the contributor docs all run it, and the suite fails when a tracked shell file is missing from the list.

- The weekly `linux-cleaner-retention.service` now runs with `--lock-wait 3600`, so a Sunday purge waits for a cleanup that still holds the run lock instead of exiting 1 and skipping that week's retention.

- `--doctor` warns when `~/.config/linux-cleaner/monitor.env` is unreadable (`WARN: monitor env: <path> (not readable)`) or sets both `LINUX_CLEANER_ONLY_PATH` and `LINUX_CLEANER_TRASH_KEEP_DAYS`, and still reads the clean timer's `~/.config/linux-cleaner/env` when `XDG_CONFIG_HOME` points elsewhere.

- `--doctor` schema-checks a readable configuration and prints `WARN: config: <path> (<source>, <error>)` with exit `1` when the schema is invalid, while still printing the rest of the checklist; a valid file still prints `OK: config: <path> (<source>)`.

- `--only-target` and `--exclude-target` refuse `--check-config` with the full list `(not --restore, --purge-sessions, --list-sessions, --check-config, --report, --init-config, or --doctor)`, and `--min-reclaim`, `--min-free`, `--min-free-path`, `--min-age`, `--trash-keep-days`, and `--notify` refuse it with `(not --restore, --purge-sessions, --list-sessions, --list-targets, --check-config, --report, --init-config, or --doctor)`, replacing the separate `(not --check-config)` message.

- Run the clean, retention and monitor systemd user units at `Nice=19` with
  idle IO scheduling, so a `Persistent=true` catch-up run at login or the
  six-hourly preview does not slow the desktop session.

- Align configuration guidance with the existing target classes and exceptions.

### Added

- `release-notes.sh roll X.Y.Z [YYYY-MM-DD]` performs the release changelog roll: it moves the `[Unreleased]` entries under a dated version heading and rewrites the compare/tag link footer, refusing an existing section, an empty `[Unreleased]` or a malformed version without touching the file.
- The shipped systemd services set `TimeoutStartSec=2h`: a hung oneshot run is stopped with `SIGTERM` and the unit fails (a cleanup stopped during its cleanup phase also saves an `Interrupted: SIGTERM` report) instead of keeping the unit activating and silently skipping later timer slots.
- `--doctor` prints a read-only environment checklist (`OK`/`WARN`/`INFO` lines for the resolved config path and origin, `check_gnu_userland`, `pgrep`, `flock`, `git`, non-interactive `sudo -n`, `notify-send`, `systemctl --user is-enabled` for the `clean`/`retention`/`monitor` timers, a `WARN` when the enabled clean timer's env file turns on `LINUX_CLEANER_TRASH` with no retention bound, and the quarantine session count, or a `WARN` when the quarantine cannot be enumerated) without requiring a configuration file, exiting `0` when cleanup can run or `1` when the configuration file is missing or unreadable or GNU userland is missing.
- A missing configuration file found by the default search now lists every searched location (XDG, `/etc`, checkout) and suggests `cleaner --doctor`; an explicit `-c`/`LINUX_CLEANER_CONFIG` path is reported as before.
- An unreadable configuration file is now refused with `Error: Configuration file '<path>' is not readable` and exit `1` before any analysis, instead of a raw shell `Permission denied` error.

- `action:nix_store_gc` runs `nix-store --gc` as a user-level prune action without `sudo` (sized from the filesystem free-space delta at run time and skipped when `nix-store` is absent), with a commented `Nix Store` (`/nix/store`) example row in `cleaner.conf`.

- `LINUX_CLEANER_METRICS_FILE` atomically writes a Prometheus `node_exporter`
  textfile (`linux_cleaner_last_run_timestamp_seconds`,
  `linux_cleaner_last_run_success`,
  `linux_cleaner_targets{result="cleaned|skipped|failed"}`, and
  `linux_cleaner_reclaimed_bytes{kind="quarantined|permanent"}`) at every
  cleanup exit from the saved report's result and accounted-bytes values while
  refusing relative paths, line feeds, and symlinks with a non-fatal warning.

- `--exclude-path PATH` and `LINUX_CLEANER_EXCLUDE_PATH` skip cleanup and
  `--list-targets` targets whose resolved physical path equals or lies below an
  existing absolute path (`action:*` rows included when their path matches;
  missing targets never excluded), exiting `1` when `PATH` does not exist or
  removes every remaining target.

- `--purge-sessions keep-latest:N` keeps the newest `N` quarantine sessions and
  purges older ones (oldest first), exiting `0` when at most `N` sessions exist or no
  quarantine directory exists and exiting `1` on an invalid count.

- Dry-run JSON includes top-level `would_skip` with the cleanup gate decision
  (`skipped_below_min_reclaim`, `skipped_at_or_above_min_free`, `nothing_to_clean`,
  or `null` when cleanup would proceed).

- Complete existing quarantine session names for `--restore` and `--purge-sessions`
  in Bash, Zsh and Fish, alongside the existing session selectors.

- `--min-free SIZE` and `LINUX_CLEANER_MIN_FREE` skip cleanup when the filesystem holding `HOME` already has at least `SIZE` free (e.g. `10G`), printing a skip note on `--dry-run` and recording `Result: skipped at or above --min-free SIZE` in `last-report.txt`. `0` disables the check, and an unreadable free-space value prints a warning and the run proceeds as without `--min-free`.

- Send a critical desktop notification (`Cleanup stopped with exit status <N> before finishing; see journalctl --user -t linux-cleaner.`) when an opted-in cleanup (`--notify` or `LINUX_CLEANER_NOTIFY=1`) exits non-zero before reaching its result report, while preserving the exit status and leaving dry-run, non-cleanup, and already-notified runs unchanged.

- Suggest `cleaner --init-config` with the destination user config path at the
  end of a preview (`--dry-run`) when the active configuration was discovered
  from a shared location (/etc or checkout) and no user config exists yet, while
  leaving explicit-config, existing-user-config, quiet, and JSON runs unchanged.

- Point a confirmed manual cleanup (`cleaner --clean` without `--force` or
  `--quiet`) at `systemctl --user enable --now linux-cleaner-clean.timer` when
  the user daily timer unit is installed but `disabled`, while leaving forced,
  quiet, failed, timer-enabled, and unit-absent runs silent.

- Ship native Fish tab completion (`completions/cleaner.fish`) for `cleaner` and `cleaner.sh`,
  installed under `$DATADIR/fish/vendor_completions.d/cleaner.fish` (mode `0644`) by both
  `Makefile` and `install.sh` and removed on uninstall.

- Ship native Zsh tab completion (`completions/_cleaner`) for `cleaner` and `cleaner.sh`,
  installed under `$DATADIR/zsh/site-functions/_cleaner` (mode `0644`) by both
  `Makefile` and `install.sh` and removed on uninstall.

- `--notify` and `LINUX_CLEANER_NOTIFY` send an opt-in desktop notification via
  `notify-send` summarizing the cleanup result after inline retention
  (`--urgency=critical` when a target failed, the run hit an operation failure, or it
  was interrupted), while acting as a no-op on dry-run and never failing or blocking a
  cleanup. Read-only and session modes ignore an inherited `LINUX_CLEANER_NOTIFY`.
  `libnotify` is an optional dependency.

- Ship Bash tab completion (`completions/cleaner.bash`) for `cleaner` and `cleaner.sh`,
  installed under `$DATADIR/bash-completion/completions/cleaner` (mode `0644`) by both
  `Makefile` and `install.sh` and removed on uninstall.

- `--min-age DAYS` and `LINUX_CLEANER_MIN_AGE` raise every ordinary target's age
  threshold to at least `DAYS` days for one cleanup or dry-run preview (with CLI
  `--min-age` overriding the environment) while skipping `action:*` rows.

- `--lock-wait SECONDS` and `LINUX_CLEANER_LOCK_WAIT` let scheduled mutations wait
  for the existing exclusive lock, preserving fail-fast defaults and read-only modes.

- Session inventory adds `unrecorded_entry_count` and human warnings for immediate
  entries absent from metadata accounting; failed reads stop inventory and purge.

- `--restore --only-exact PATH` selects records by their literal original path,
  preserving prefix siblings and their recovery metadata for later restoration.

- The installed monitor accepts an optional independent `monitor.env` profile for
  scoped JSON previews; explicit dry-run/JSON flags preserve preview-only behavior.

- `LINUX_CLEANER_ONLY_PATH` extends positive project selection to scheduled cleanup
  environment files; CLI scope overrides it, with the same safety and mode guards.
- `--only-path PATH` selects one existing project’s ordinary targets
  across cleanup and human/JSON inventory, composing with NAME filters while
  preserving sibling projects and excluding external actions and global retention.
  Placeholder expansion rejects line feeds without silently selecting a sibling path.
- Saved-report JSON exposes nullable `quarantined_bytes` and `permanent_bytes`
  integers, preserving existing accounted cleanup estimates without rounding,
  including early exits and already-credited interrupted work; retention volume
  is excluded and historical/malformed byte records remain `null` (MINOR-compatible capability).
- Configured-target inventories support the existing `--only-target` and
  `--exclude-target` NAME filters and environment mirrors, sharing cleanup matching
  and empty-selection errors without disk or process analysis (MINOR-compatible capability).
- Both installers ship the scheduled cleanup environment template under
  `$DATADIR/$PKGNAME/linux-cleaner.env.example` with mode `0644`; uninstall
  preserves user copies and unrelated files.
- Saved cleanup reports expose inline retention failures separately from target
  counts, including the additive nullable `retention_failed` JSON field
  (MINOR-compatible capability).

### Fixed

- Re-check each target's `CHECK_PROCESSES` immediately before deleting, quarantining, or running its action, so a process that starts after analysis is left alone (`[BLOCKED]`, counted as skipped rather than failed) instead of having its cache removed; a failed re-check skips the target, and targets with no process check are unchanged.

- Refuse a symlinked `~/.cache/linux-cleaner/quarantine` directory during trash cleanup, `--list-sessions`, `--restore`, and `--purge-sessions` (`Error: Refusing symlinked quarantine directory '<path>'.`) so sessions behind the link are not reported as missing and nothing is moved, and warn from `--doctor` (`WARN: quarantine: symlinked quarantine directory refused (<path>)`).

- Stop an aged `--trash` quarantine from moving more files once its `quarantine.meta` record cannot be written, so the rest of the target stays in place instead of landing as unrecorded payload that `--restore` cannot bring back.

- Stop fish completion from offering working-directory files for a bare `cleaner` argument, which the CLI refuses as an unknown option; `--config`, `--log`, `--only-path` and `--exclude-path` still complete files.

- Refuse a long option (`--...`) or `-d` as the argument of `--only-path`, `--lock-wait`, `--min-reclaim`, `--min-free`, `--min-age`, or `--trash-keep-days` (`Error: <flag> requires a value, got option '<token>'.`), so an unquoted empty variable before `--dry-run` cannot swallow `--dry-run` and turn a preview into a deletion. A missing `--only-path` value still reports the literal-absolute-path error, and negative integers such as `--lock-wait -1` and `--trash-keep-days -5` still reach their numeric checks.

- Refuse a cross-filesystem `--restore` when the full payload or aged staging directory exceeds destination free space, keeping the payload and recovery record in quarantine for a retry; same-filesystem moves and unreadable device or free-space probes behave as before.

- Scope the commented `Nix Store` example row's process check in `cleaner.conf` to active Nix commands (`nix,nix-build,nix-store`) instead of `nix-daemon` so uncommenting it on multi-user Nix installs is not permanently blocked, document that it runs as the user without root, list `nix-store` among runtime-sized actions in the CLI reference, and update `--exclude-path` help and shell completions to describe containing paths.

- Record `linux_cleaner_last_run_success 0` with a current timestamp (and zero target and byte counts) in `LINUX_CLEANER_METRICS_FILE` when a cleanup exits non-zero before saving its report (such as a preflight or quarantine-session creation failure), while preserving the exit status and leaving dry-run, read-only, and already-written runs unchanged.

- Refuse `--purge-sessions keep-latest:0` (and zero-padded zeros) with an error (`Error: Invalid count in '<target>'. Use keep-latest:<count> with a count of at least 1, e.g. keep-latest:5.`), preventing a zero count selector from purging every session like `all`.

- Make `--exclude-path` (and `LINUX_CLEANER_EXCLUDE_PATH`) also skip targets whose resolved physical or expanded literal path contains, equals, or lies below the excluded path, so a parent target cannot delete an excluded child directory and a target under a symlinked parent of the excluded literal path is still excluded.

- Refuse a long option (`--...`) or `-d` as the argument of `-c/--config`, `-r/--risk`, `-e/--exclude`, `--restore`, `--only`, `--only-exact`, `--only-target`, `--exclude-target`, or `--purge-sessions` (`Error: <flag> requires a value, got option '<token>'.`), so an unquoted empty variable before `--dry-run` cannot swallow `--dry-run` and turn a preview into a deletion, while still accepting other dash-leading values such as `-x*` or a target `NAME` of `-n`.

- Preserve a quarantine session's directory mtime when a partial (`--only` / `--only-exact`) or failed restore keeps the session, so `older-than` retention still retires the remaining targets on the session's original schedule.

- Keep Bash session-name completion working under failglob by discovering session directories via compgen instead of expanding a pathname glob, offering selectors and sessions without aborting.

- Keep the git-tracked target guard enabled for readable targets that require `sudo` (such as an outside-`HOME` target under an unwritable parent directory), skipping the git check only when the cleaner runs as root or the target is unreadable without `sudo`.

- Complete file paths as well as directories for `--only-path` across Bash, Zsh, and Fish tab completions, and stop Zsh offering stacked short options that the parser rejects.

- Treat an existing outside-`HOME` target under an unwritable parent directory as requiring `sudo` when the whole target is removed (no positive age threshold and no exclusion patterns), so unprivileged runs skip it with the requires-root warning instead of deleting its contents and failing on the directory itself.

- Fail closed (`[SKIP]`, `git-tracked check failed`) when a target lies inside a Git work tree whose tracked files cannot be listed by `git ls-files` (such as a corrupt `.git/index`), instead of treating the failure as zero tracked files and cleaning the target.

- Refuse combining `--restore`, `--purge-sessions`, and `--list-sessions` (`Error: --restore, --purge-sessions and --list-sessions cannot be combined.`) instead of silently dropping the second mode after running the first.

- `make uninstall` and `install.sh uninstall` remove the `cleaner.conf.example` a
  re-install shipped next to an existing system config, while still keeping
  `cleaner.conf`.

- Failed process inspection skips guarded targets before sizing or cleanup, including
  missing `pgrep`, invalid expressions and partial query failures; unguarded targets
  remain usable.

- Configuration initialization preserves destinations created by another writer
  during publication and reports refusal instead of overwriting them.

- Global exclusion lists preserve patterns after line feeds and appended per-target
  exclusions, while continuing to ignore empty global entries.

- Preserve literal NAME filters and configuration values equal to `echo` options
  when trimming whitespace.

- NAME filters split the complete CLI/environment value only at commas, preserving
  internal line feeds and rejecting empty fields even after line feeds.

- Configuration discovery/initialization and saved reports preserve exact absolute
  XDG directory names, including trailing line feeds, instead of selecting a sibling.

- Physical path resolution preserves component identity and fails closed on line
  feeds or resolver errors across cleanup, protection, safety checks, and logging.

- Saved-report JSON preserves exact failed target names, including punctuation,
  through completed, interrupted, and retention-updated reports.
- JSON session inventory and budgeted purge reject unavailable or invalid session
  sizes before publishing inventory or deleting sessions.
- Session inventory exits with an error instead of printing a successful empty or
  partial list when directory enumeration fails, in both human and JSON output.
- Update saved reports after inline retention, including nothing-to-clean and
  minimum-reclaim exits, so failed retention remains visible to monitoring.
- Interrupted aged restores remain retryable after their emptied staging
  directories are removed. Completion checkpoints and partial-restore metadata
  updates replace metadata atomically, preserving recovery records on failure.
- `AUR_PREP=1 make check-aur-ready` rejects quoted, unquoted, and multiline `SKIP`
  checksum entries without executing package code; only literal SHA-256 arrays are accepted.
- **Security:** restore creates missing destination directories with mode `0700`,
  including after sudo, so restoring an aged private directory cannot expose its
  files under a permissive umask. Existing directory permissions are preserved.

## [1.5.0] - 2026-10-17

### Added

- `--purge-sessions max-size:SIZE` keeps the newest quarantine sessions within a byte budget (`SIZE` with optional `K`, `M`, `G`, or `T` 1024-based unit) and purges older sessions once the newest-first `du -sb` total exceeds `SIZE` (exiting `0` when nothing exceeds the budget or no quarantine directory exists).
- `--report --json` prints the saved last cleanup report as a machine-readable JSON object (`saved`, `result`, `cleaned`, `skipped`, `failed`, `elapsed_seconds`, `failed_targets`, `quarantine_session`, `interrupted`).
- `--trash-keep-days DAYS` (and `LINUX_CLEANER_TRASH_KEEP_DAYS`) purges quarantine sessions older than `DAYS` days at the end of a non-dry-run cleanup.
- `--trash` now checks free space on `~/.cache/linux-cleaner/quarantine` before a cross-filesystem quarantine move and refuses the target when its planned size exceeds available space (`Error: Not enough free space to quarantine '<name>' (needs X, Y free); left in place.`), leaving it in place; same-filesystem moves are renames and need no check.
- A cleanup interrupted by `SIGINT` or `SIGTERM` prints and saves its partial result report (ending with `Interrupted: SIGINT|SIGTERM before all targets finished`) to `last-report.txt`, logs `mode=run outcome=interrupted` when `--log` is enabled, and exits `130` (`SIGINT`) or `143` (`SIGTERM`).
- Mutating runs (`--clean`/`--force`/`--interactive`, `--restore`, and `--purge-sessions`) acquire a non-blocking `flock` lock on `~/.cache/linux-cleaner/cleaner.lock` (refusing symlinks) and exit `1` when another mutating run is already in progress; dry-run and read-only modes never take the lock. The example retention unit is ordered `After=linux-cleaner-clean.service` so a catch-up start at boot waits instead of failing on the lock.
- A dry-run that found something to clean ends with a `Next:` line naming
  `cleaner --clean` (and `--trash` for quarantine), hidden under `--quiet`.
- `--init-config` copies the active config to the user config path (never overwriting) so it can be customized.
- The systemd units set `SyslogIdentifier=linux-cleaner`, so their journal
  output reads `linux-cleaner[pid]` instead of `env[pid]` and
  `journalctl --user -t linux-cleaner` shows all three. Reinstall the units
  (or the package) and run `systemctl --user daemon-reload` to apply it.
- Config paths (`PATH_EXPRESSION`, `protect|PATH`, and `--log` / `LINUX_CLEANER_LOG`) accept `$XDG_CACHE_HOME`, `$XDG_CONFIG_HOME`, `$XDG_DATA_HOME`, and `$XDG_STATE_HOME` whole-token placeholders (falling back to their XDG Base Directory specification defaults when unset or relative).
- `--min-reclaim SIZE` (and `LINUX_CLEANER_MIN_RECLAIM`) skips a cleanup whose planned reclaim is below SIZE.
- `--only-target` and `--exclude-target` (and their `LINUX_CLEANER_*` mirrors)
  accept a comma-separated list of name substrings.
- `--dry-run --json` targets carry `reason`, the same skip or block reason the
  plan report groups them by (empty when none).
- `--dry-run --json` targets carry `size_at_run_time`, `true` for user-level
  prune actions whose size is only known when they run.
- New `safe` target: the Bun install cache (`~/.bun/install/cache`), files
  older than 30 days. It has no running-process check, because long-lived bun
  servers (for example editor or agent plugins) would otherwise block it on
  every run.
- New `safe` user-level prune actions and default targets for `uv` (`UV Cache`,
  `action:uv_cache_prune` running `uv cache prune`), `pnpm` (`PNPM Store`,
  `action:pnpm_store_prune` running `pnpm store prune`), and Hugging Face Hub
  (`Hugging Face Cache`, `action:hf_cache_prune` running `hf cache prune --yes`).
  These actions run as the invoking user without `sudo`, skip cleanly when the
  tool is not installed, block while the tool is running, and credit the disk
  space actually freed rather than the pre-run directory `du`.

### Changed

- Antigravity Logs now follows the rotated-log rule (7 days, no process gate), so
  it is no longer blocked whenever Antigravity IDE is running.

### Fixed

- A target that contains `$HOME` (for example `$HOME/..` when `HOME` is not
  directly under `/home`) is now refused as `UNSAFE` instead of being deleted
  together with `HOME`.
- User-level prune actions now prune the configured target path instead of the
  tool's default cache location.
- The operation log now records `outcome=failed` for a failed delete or
  quarantine move and `outcome=success` for a successful one, instead of
  `outcome=attempted`.
- `--purge-sessions older-than:DAYS` now exits 0 when no quarantine directory
  exists, so the weekly retention timer no longer fails in delete mode or after
  a purge removed the last session.
- A running Claude Code CLI (process `claude`) no longer blocks cleanup of the
  Claude Desktop caches; those rows are guarded by `claude-desktop` only.
- Wildcard `PATH_EXPRESSION`s with a trailing slash or a doubled slash now expand
  like their normalized form instead of silently matching nothing.
- Relative `XDG_CONFIG_HOME` / `XDG_STATE_HOME` values are now ignored for the
  config search and the saved cleanup report, as the XDG spec requires, instead
  of resolving against the working directory.
- An aged or excluded quarantine now writes its `quarantine.meta` record as soon
  as the first file moves instead of after the whole directory loop, so a run
  interrupted mid-target stays restorable with `--restore`.
- A retried `--restore` after an interrupted restore now treats a record whose
  quarantined payload is already gone and whose original path is present again as
  already restored (whole-target records only), drops the stale record, and
  completes the session retirement instead of failing forever on a missing source.

## [1.4.2] - 2026-10-16

### Added

- The Arch package prints a short hint after the first install: preview with
  `cleaner --dry-run`, how to turn on the optional daily timer, and that cleanup
  deletes permanently unless `LINUX_CLEANER_TRASH=1` is set. Nothing is enabled,
  and upgrades print nothing.

### Fixed

- The result line of a cleanup report now counts targets skipped before cleanup
  started (for example ones that need root when sudo is unavailable), so its
  `skipped=` agrees with the plan's `skipped=` in the same report.
- Docs: switching from `make install` to the distro/AUR package now explains
  the leftover `/etc/linux-cleaner/cleaner.conf` that makes pacman stop with
  "exists in filesystem", how to clear a stale timer link, and that enabling
  the timer after a missed 03:00 slot runs a cleanup at once.

## [1.4.1] - 2026-10-16

### Fixed
- **Security:** a target path ending in two or more slashes (for example
  `$HOME/link//`) no longer slips past the symlink refusal. Such a target used
  to resolve through the link and clean the directory it points to; it is now
  refused as `[SYMLINK]` like `$HOME/link` and `$HOME/link/`.
- **Security:** every quarantine session directory is created with mode `0700`
  (and a quarantine base the tool creates is `0700` too), whatever the umask.
  Under `umask 022`, files quarantined from a private directory could
  previously become readable by other local users.
- **Security:** `--restore` no longer writes through a symlink planted at a
  record's original path or at a directory inside it. Such files are reported
  as a conflict (`outcome=conflict`), stay in quarantine, and the run exits `1`.
- In a wildcard pattern that also contains `**`, a plain `*` or `?` now matches
  exactly one path component, as documented. It used to span several
  directories (`$HOME/a/**/app/*/build` matched `.../app/one/extra/build`).
  Patterns without `**` select the same targets as before.
- Uninstall instructions (README, RUNBOOK, `cleaner.1`, packager handoff) now
  tell each user to disable the timers first and run `systemctl --user
  daemon-reload` after removal.

## [1.4.0] - 2026-10-16

### Added
- `protect|PATH` config directive protects any directory tree from cleanup:
  targets whose canonical path equals, lies under, or contains a protected path
  are skipped (`status="protected"`, `[PROTECTED]` under `--debug`, and
  `Protected (by config):` in the plan report). Invalid `protect` lines are
  rejected with a `<config>:<line>:` error.
- `make install` ships the systemd user units under `$(PREFIX)/lib/systemd/user`
  (mode 0644). Install does not enable them.
- `--report` prints the last non-dry-run cleanup report (plan plus result, without
  color codes) saved at
  `${XDG_STATE_HOME:-$HOME/.local/state}/linux-cleaner/last-report.txt`.
  `--quiet` hides the plan on screen; the saved copy still includes it.
  Dry-run, `--json`, and read-only modes do not write the file. A symlinked
  state path is refused without failing the cleanup. Exits 1 when no report
  has been saved.
- A plan report after the savings total (status counts, reclaimable bytes by
  risk, the largest targets, and skipped targets) and a result report
  after cleanup (cleaned, skipped, and failed counts, quarantined versus
  permanently reclaimed bytes, the quarantine session, and elapsed time).
  `--quiet` hides the plan report; `--json` includes neither.
- Per-target exclusions: CUSTOM_ACTION may be `exclude:NAME[,NAME...]`, using the
  `--exclude` pattern syntax for that row only, e.g. `exclude:notes` to keep a
  `notes/` directory inside a session-log tree.
- `--debug` (env `LINUX_CLEANER_DEBUG`) shows the per-target `[CLEAN]` lines (nothing
  to clean, size 0, path missing); they are hidden by default so wildcard rows that
  expand to many targets do not flood the output.
- A target inside a git work tree that holds any git-tracked file is skipped as a
  whole (`[SKIP] ... contains N git-tracked file(s)`), so a cleanup row can never
  remove committed project content.
- Add `action:apk_clean` custom action to clear the Alpine Linux package cache
  (`sudo apk cache clean`) when apk is available.
- With `--log`/`LINUX_CLEANER_LOG`, `--restore` writes one `mode=restore`
  operation-log line per target (`success`, `failed`, `conflict`, or
  `missing`) and `--purge-sessions` one `mode=purge` line per session, so
  irreversible purges leave an audit trail.
- `--list-sessions --json` — emit a machine-readable JSON inventory of
  quarantine sessions (`sessions` array of `timestamp`/`size_bytes`/
  `size_human`/`date`/`targets` with per-target `type`/`path`).
- Dry-run `--json` also emits `total_reclaimable_human` and per-target
  `size_human` alongside the existing byte fields.
- Dry-run `--json` also emits per-target `description` and `min_age_days`
  alongside the existing target summary fields.
- `--list-targets --json` also emits per-target `description` and
  `min_age_days` alongside the existing `name`/`risk`/`path` fields.
- `--list-targets --json` also emits per-target `check_processes` and
  `custom_action` when those optional config fields are present.
- `--exclude-target PATTERN` — with cleanup, skip config targets whose
  `NAME` contains `PATTERN` (substring match). Combined with
  `--only-target`, both filters apply. Exits 1 if nothing remains.
  `LINUX_CLEANER_EXCLUDE_TARGET` mirrors the flag for automation.
- `LINUX_CLEANER_CONFIG` — when set to a non-empty path, selects the
  configuration file (same as `--config`). Explicit `-c/--config` overrides.
- `--check-config` — validate the configuration file with the same
  structural checks as a cleanup run and exit without disk analysis.
- `action:zypper_clean` — predefined action running `sudo zypper clean -a`
  (skipped when zypper is absent), matching the apt/dnf package-cache pattern.
- Human `--list-targets` also prints each target's `DESCRIPTION` column.
- RUNBOOK documents `--check-config`, `LINUX_CLEANER_CONFIG`,
  `--exclude-target` / `LINUX_CLEANER_EXCLUDE_TARGET`, and `action:zypper_clean`.

### Changed
- `filter:cxx_build` targets with `MIN_AGE_DAYS > 0` now treat the age as an
  idle threshold for the directory as a whole: if anything under the build
  directory was modified within `MIN_AGE_DAYS` days, it is left untouched
  (`active within N days.` under `--debug`); otherwise the whole build
  directory is sized and removed at once (`(idle > N days)` in the plan
  report). Other aged rows keep per-file age deletion unchanged.
- Targets outside `$HOME` are always allowed. Protected system directories stay
  `UNSAFE` and symlink targets stay refused. The C++ Build Dirs and C++ CMake
  Build Dirs rows are risk `safe`, so the safe-tier daily timer cleans them.
  A target that needs root is skipped with a warning and an operation-log record
  when privileges are not available, instead of aborting the run. Skips still
  exit 0.
- The daily clean unit no longer forces `--trash` (opt in with `LINUX_CLEANER_TRASH=1`).
- `--debug` (and `LINUX_CLEANER_DEBUG`) shows per-target `FOUND` and `CLEAN`
  lines; a default dry-run hides them so the totals stay readable.
  `--quiet` still suppresses them.
- Codex Sessions, Codex Generated Images, Cursor Chats, Claude Desktop Logs and
  Hermes Logs now prune files older than 7 days (was 30) and no longer skip while
  their application runs; the age filter already spares the live session's files.
- The C++ build-directory rows now scan all of `/opt` instead of one fixed C++ subtree;
  `filter:cxx_build` still keeps only directories that hold a build-system marker.
- New rows prune per-project AI tool logs under `/opt` older than 7 days:
  `.gemini/model_debug_logs` and `.codex/logs`, and `.remember/logs` after one year.
  The rest of those tool directories (settings, rules, skills, plans, memory) is
  left alone.
- An outside-HOME target is listed as a normal `FOUND` line (description and
  age filter included) tagged `(outside HOME)`.
- Default-mode cleanup no longer asks a separate question for outside-HOME
  targets; the single "clean all the found items?" confirmation covers them.
- `/opt`, `/srv`, `/tmp`, `/run`, `/mnt`, and `/media` themselves are
  `UNSAFE` targets; their descendants are cleaned like any other target.

### Deprecated
- `--allow-outside-home` is an accepted no-op that prints one deprecation
  warning, since targets outside `$HOME` are always allowed. The
  `LINUX_CLEANER_ALLOW_OUTSIDE_HOME` mirror added in this release behaves the same way.

### Removed
- The Claude Projects row (`$HOME/.claude/projects`). Claude Code prunes its own
  transcripts per session (`cleanupPeriodDays`); a file-age filter would delete the
  old sidecar files of a session that is still open.

### Fixed
- Defer `aged` quarantine metadata records until at least one file moves and
  prune empty staging directories under the session target, so a failed aged or
  filtered move never leaves phantom metadata or empty directories that block
  `--restore latest`.
- Match a CHECK_PROCESSES name longer than 15 characters on its first 15, as the
  kernel stores it; previously such a guard never matched and the target was
  cleaned while the program ran.
- Keep restore metadata aligned when sudo authentication fails partway through a
  session: the unauthenticated record fails alone, instead of the run exiting
  with already-restored records still listed and failing every retry.
- Correct operator guidance for execution flags, config lookup, systemd
  environment overrides, config compatibility, and quarantine ownership/trust.
- Discover valid nested C/C++ build trees beneath rejected wildcard parents,
  while keeping accepted parent and child targets from overlapping.
- Report partial filesystem traversal failures during quarantine and restore,
  retain recovery metadata for retries, and refuse purge on incomplete enumeration.
- Skip unavailable package-manager actions before sudo authentication and sizing,
  so portable configs do not block ordinary cleanup or inflate JSON previews.
- Preserve wildcard path identity during discovery: warn and skip names that
  would be split, trimmed, or expanded into another target by config parsing.
- Validate raw config records before wildcard expansion, so unmatched patterns
  cannot hide malformed fields. `--check-config` counts definitions without
  traversing target directories (validation tightening; minor-release scope).
- Apply `filter:cxx_build` consistently to literal and wildcard paths, including
  tokens with surrounding whitespace, so source directories remain protected.
- Preserve excluded single-file targets during both permanent cleanup and
  quarantine, including runs with other eligible targets.
- Measure targets that contain an unreadable subdirectory as one readable
  total: dry-run no longer reports them as 0 B, `--json` stays valid, aged
  targets no longer abort the run, and `--list-sessions` and purge previews
  complete for sessions holding unreadable content.
- Pass `CHECK_PROCESSES` tokens to `pgrep` verbatim, so a pattern such as
  `app*` cannot be pathname-expanded against the working directory and miss
  a running process.
- Run the runbook example validator without ripgrep, and fail instead of
  passing when its search tool is missing.
- `--restore` of a root-owned quarantine record authenticates sudo (with the
  tool's explanation) before checking the restore destination, instead of
  letting the conflict probe raise a bare sudo prompt.
- A failing `mkdir` during `--restore`, or a failing `mkdir`/`chown` during
  trash-mode aged quarantine, is now reported for that target with exit 1
  instead of silently ending the run; restore metadata stays aligned with the
  quarantined files and later targets still run.
- `make check-aur-ready` now fails while `PKGBUILD` still pins
  `sha256sums=('SKIP')`; it previously passed on any PKGBUILD.

## [1.3.0] - 2026-07-15

### Added
- `LINUX_CLEANER_ONLY_TARGET` — when set to a non-empty pattern, enables
  `--only-target` (substring match on config target `NAME`). CLI flags override
  this variable.
- `--list-targets --json` — emit a machine-readable JSON inventory of configured
  targets (`config`, per-target `name`/`risk`/`path`).
- `LINUX_CLEANER_RISK` — when set to `safe`, `medium`, or `danger`, sets the
  default `--risk` ceiling. CLI flags override this variable.
- `LINUX_CLEANER_TRASH` — when set to `1`, `true`, or `yes`, enables `--trash`
  (quarantine mode). CLI flags override this variable.
- `NO_COLOR` — when set to any non-empty value, disables ANSI color codes in
  output (per no-color.org).
- `LINUX_CLEANER_EXCLUDE` — when set to a non-empty pattern list, enables
  `--exclude` (comma-separated globs). CLI flags override this variable.
- `LINUX_CLEANER_FORCE` — when set to `1`, `true`, or `yes`, enables `--force`
  (non-interactive clean). CLI flags override this variable.
- `LINUX_CLEANER_YES_DANGER` — when set to `1`, `true`, or `yes`, enables
  `--yes-danger` (bypass danger confirmation). CLI flags override this variable.
- Operator runbook `docs/QUARANTINE-OPS.md` for quarantine inventory, retention, restore, and purge.

## [1.2.0] - 2026-07-15

### Added
- `--only-target PATTERN` — with cleanup, process only config targets whose
  `NAME` contains `PATTERN` (substring match). Other targets are skipped for
  analysis and cleaning. Exits 1 if no target name matches. Cannot be combined
  with `--restore`, `--purge-sessions`, or `--list-sessions`.
- `--quiet` (`-q`) — suppress per-target status lines and the decorative header;
  errors, total savings, and the final summary still print. Useful for cron jobs
  that only need the reclaim total and exit code.
- `--json` — with `--dry-run`, emit a machine-readable JSON summary (`config`,
  `total_reclaimable_bytes`, per-target `name`/`path`/`risk`/`bytes`/`status`)
  instead of human-formatted output. Implies `--quiet`.
- `--list-targets` — list every target defined in the configuration file
  (`NAME`, risk, path) without analyzing disk usage or modifying anything.
  Read-only; requires a config file.
- `LINUX_CLEANER_QUIET` — when set to `1`, `true`, or `yes`, enables
  `--quiet` (suppress per-target status lines).
- `LINUX_CLEANER_JSON` — when set to `1`, `true`, or `yes`, enables `--json`
  (requires dry-run).

### Changed
- Release-notes extraction moved out of the release workflow's inline `awk` into a
  tracked, tested `release-notes.sh`. The workflow's fallback — which silently turned a
  missing changelog section into a release published with an empty body — is gone: a
  missing section now fails the release. Extraction also stops at the changelog's link
  footer, which the old extractor dragged into the newest release's notes.
- `bash test_cleaner.sh` now fails when a **tagged** HEAD still has entries under
  `[Unreleased]`. The release workflow publishes only the tagged version's section, so
  stranded entries were silently dropped — and a pushed tag is never deleted. The
  guard's assertion runs against fixtures on every test run, so it cannot rot while the
  repository sits untagged.

## [1.1.0] - 2026-07-13

### Added
- `--only PATTERN` — with `--restore`, recover a single target from a quarantine
  session instead of the whole session. Targets whose original path does not match
  stay quarantined, and the session's metadata is rewritten so a later full
  `--restore` of it still succeeds. Previously the only way to get one cache back
  was to restore everything and re-run the cleaner, which re-deleted the targets
  you meant to keep. Pairs with `--list-sessions`, which now prints each target's
  path. Exits 1 if the pattern matches nothing, or if used without `--restore`.
- `--purge-sessions older-than:DAYS` — age-based quarantine retention. Purges
  every session last modified more than `DAYS` days ago, exits 0 when none match
  (so it is safe as a cron retention policy), and rejects a malformed day count.
  Trash mode previously had no expiry at all: an unattended `--trash` run
  accumulated one session per run forever, so the tool held the very space it
  claims to reclaim. Pairing a `--trash` job with a periodic `older-than:` purge
  now keeps quarantine bounded.
- `--purge-sessions SESSION` to permanently delete quarantine sessions
  (`latest`, `all`, or a specific timestamp) and reclaim the disk space that
  trash mode holds. Irreversible; prompts for confirmation unless `-f/--force`
  is given, and only ever removes directories under the tool-owned quarantine
  base.
- `--list-sessions` now shows the targets each quarantine session holds — the
  type (`full` or `aged`) and original path of every quarantined item — so a
  session's contents can be inspected before it is restored or permanently
  purged. The metadata was already recorded; it was simply never surfaced.
- The `--purge-sessions` confirmation now names every target it is about to
  destroy, using the same read-only listing as `--list-sessions`, so the tool's
  one irreversible prompt is no longer less informative than its read-only query.

### Fixed
- The shipped default config no longer targets a Chromium per-site IndexedDB
  store under `$HOME/.config`. That tree is configuration and persistent state,
  not cache, so cleaning it at the `medium` risk level was data loss rather than
  reclamation — and it contradicted the README, which rates site-database storage
  `danger`. The default now targets caches and temp files only, and the suite
  fails if a `$HOME/.config` target is added back.
- Cleanup now exits non-zero when an operation fails, matching the documented
  exit-status contract. A failed delete, quarantine move, predefined action, or
  session purge previously printed an error to stderr and still exited 0, so an
  unattended run (cron, systemd) could not detect that the cleanup had not
  happened. Deliberate skips — a declined danger target, a process-blocked
  target, an unsafe path, or an action whose binary is absent — are not failures
  and still exit 0.
- A quarantine move that fails is no longer recorded in `quarantine.meta`. The
  record was written before the move was attempted, so a failed move left an
  entry pointing at a file that never reached quarantine — which made every
  later `--restore` of that session exit 1 on the missing source and refuse to
  clean the session up, even though nothing had been lost.

## [1.0.0] - 2026-07-12

### Added
- Configuration-driven cleanup of caches, temp files, and logs via a
  pipe-delimited `cleaner.conf` (risk level, name, path, description, min age,
  process check, custom action).
- Dry-run by default; `--clean`, `--force`, and `--interactive` execution modes.
- Risk levels (`safe`/`medium`/`danger`) with `-r/--risk` filtering and a danger
  confirmation guard (`--yes-danger`).
- Age filter (`MIN_AGE_DAYS`) and running-process checks (`CHECK_PROCESSES`).
- Trash quarantine (`-t/--trash`) with restore (`--restore`), read-only session
  listing (`--list-sessions`), and original-ownership preservation.
- Path-safety guards: system-directory block, `$HOME` boundary
  (`--allow-outside-home`), symlink refusal, and physical canonicalization.
- Predefined package-cache actions `action:paccache_keep1/2/3` and
  `action:pacman_clean`.
- `-V/--version` flag and an opt-in, `$HOME`-confined operation log
  (`--log` / `LINUX_CLEANER_LOG`) that records no file contents.
- Config field-count and value validation with line-numbered errors.
- Install tooling (`Makefile`, `install.sh` honoring PREFIX/DESTDIR), a
  `cleaner.1` man page, and a config search order (explicit `-c` > XDG > `/etc`
  > checkout).
- A CI workflow running ShellCheck and the full test suite.

[Unreleased]: https://github.com/eserlxl/cleaner/compare/v1.9.1...HEAD
[1.9.1]: https://github.com/eserlxl/cleaner/releases/tag/v1.9.1
[1.9.0]: https://github.com/eserlxl/cleaner/releases/tag/v1.9.0
[1.8.0]: https://github.com/eserlxl/cleaner/releases/tag/v1.8.0
[1.7.1]: https://github.com/eserlxl/cleaner/releases/tag/v1.7.1
[1.7.0]: https://github.com/eserlxl/cleaner/releases/tag/v1.7.0
[1.6.0]: https://github.com/eserlxl/cleaner/releases/tag/v1.6.0
[1.5.0]: https://github.com/eserlxl/cleaner/releases/tag/v1.5.0
[1.4.2]: https://github.com/eserlxl/cleaner/releases/tag/v1.4.2
[1.4.1]: https://github.com/eserlxl/cleaner/releases/tag/v1.4.1
[1.4.0]: https://github.com/eserlxl/cleaner/releases/tag/v1.4.0
[1.3.0]: https://github.com/eserlxl/cleaner/releases/tag/v1.3.0
[1.2.0]: https://github.com/eserlxl/cleaner/releases/tag/v1.2.0
[1.1.0]: https://github.com/eserlxl/cleaner/releases/tag/v1.1.0
[1.0.0]: https://github.com/eserlxl/cleaner/releases/tag/v1.0.0
