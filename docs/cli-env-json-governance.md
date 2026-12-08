# CLI, environment, and JSON governance

## 1. New CLI flag workflow

1. Add flag to `show_usage` / argument parser in `cleaner.sh`.
2. Mirror in `cleaner.1` OPTIONS section.
3. Document in [cli-reference.md](cli-reference.md).
4. Add `run_test_case` for behavior and mutex rules.
5. Extend drift guards: `Man Page Option Consistency`, env mirror block if applicable.
6. Classify SemVer via [contract-semver-taxonomy.md](contract-semver-taxonomy.md).

## 2. Environment mirror naming and precedence

- Mirrors use `LINUX_CLEANER_*` prefix (see `docs/env-automation-contract.md`).
- Truthy values: `1`, `true`, `TRUE`, `yes`, `YES` (documented per variable).
- **CLI overrides value mirrors** (config, log, log max size, log format, risk, exclude, exclude from, target filters, only/exclude path, min reclaim, max reclaim, min free, min free path, free goal, min interval, min age, action timeout, max duration, trash keep days, trash max size, trash keep latest, trash free goal, lock wait) when both are set. On/off mirrors can only enable a behavior from the CLI; disable one by setting it to a non-truthy value or unsetting it.
- `LINUX_CLEANER_YES_DANGER` stays off in default examples. `LINUX_CLEANER_ALLOW_OUTSIDE_HOME` and `--allow-outside-home` are deprecated no-ops (one warning per run); targets outside `$HOME` are always allowed.
- `--only-target-exact` overrides `LINUX_CLEANER_ONLY_TARGET_EXACT` (with last-occurrence precedence) and clears inherited `LINUX_CLEANER_ONLY_TARGET`, matching literal target `NAME` without comma splitting or globbing; CLI `--only-target` correspondingly clears inherited `LINUX_CLEANER_ONLY_TARGET_EXACT`, while combining both environment mirrors or combining both CLI flags fails validation. No additional JSON fields.
- `--retry-failed` and truthy `LINUX_CLEANER_RETRY_FAILED` (`1`, `true`, `TRUE`, `yes`, `YES`) load exact `Failed target: <NAME>` records (or legacy `Failed targets:` comma entries) from `${XDG_STATE_HOME:-$HOME/.local/state}/linux-cleaner/last-report.txt` before config glob expansion and `validate_config_file`, selecting only those exact target `NAME`s for cleanup runs and `--list-targets` (and replaying `--retry-failed` in `Next:`). Refuses symlinked, missing, or unreadable report paths, reports with zero recorded failed targets, or any recorded failed target `NAME` absent from the active config with exit `1`, and cannot be combined with `--only-target`, `--only-target-exact`, or non-cleanup/non-inventory modes. No additional JSON fields.
- `--exclude-target-exact` overrides `LINUX_CLEANER_EXCLUDE_TARGET_EXACT` (with last-occurrence precedence) and clears inherited `LINUX_CLEANER_EXCLUDE_TARGET`, skipping literal target `NAME` without comma splitting or globbing; CLI `--exclude-target` correspondingly clears inherited `LINUX_CLEANER_EXCLUDE_TARGET_EXACT`, while combining both environment mirrors or combining both CLI flags fails validation. No additional JSON fields.
- `--only-path` overrides `LINUX_CLEANER_ONLY_PATH` with last-occurrence precedence. Unset or empty means no scope; the effective value must be an existing absolute literal path without line feeds. No additional JSON fields.
- `--exclude-path` overrides `LINUX_CLEANER_EXCLUDE_PATH` with last-occurrence precedence. Unset or empty means no exclusion; the effective value must be an existing absolute literal path without line feeds. No additional JSON fields.
- `--exclude-from` overrides `LINUX_CLEANER_EXCLUDE_FROM` with last-occurrence precedence. Unset or empty env means no exclusion file (empty CLI values are refused); on cleanup runs, non-regular, unreadable, or CR-containing files fail pre-lock while non-cleanup modes ignore inherited `LINUX_CLEANER_EXCLUDE_FROM`. No additional JSON fields.
- `--lock-wait` overrides `LINUX_CLEANER_LOCK_WAIT` with last-occurrence precedence; unset/empty environment means zero. Validate the effective decimal `0..2147483647` after overrides and normalize leading zeros before use. No mode mutex or JSON key; valid settings do not lock nonlocking modes. With `--init-env`, it writes `LINUX_CLEANER_LOCK_WAIT=SECONDS` into the scaffolded timer env file (inherited `LINUX_CLEANER_LOCK_WAIT` is ignored there).
- `--skip-if-locked` and truthy `LINUX_CLEANER_SKIP_IF_LOCKED` (`1`, `true`, `TRUE`, `yes`, `YES`) turn a busy mutation lock (immediately or after `--lock-wait` expires) into a skipped run that prints `Skipped: another linux-cleaner run holds the lock (<path>).` on stderr, prints nothing on stdout (including under `--json`), leaves `last-report.txt` untouched, and exits `0`. Dry-run previews, nonlocking modes, permanent cleanup without `flock` or quarantine policies, and `--init-env` ignore the environment variable; with `--init-env`, CLI `--skip-if-locked` writes `LINUX_CLEANER_SKIP_IF_LOCKED=1` into the scaffolded timer env file. No additional JSON fields.
- `--trash-max-size` overrides `LINUX_CLEANER_TRASH_MAX_SIZE` with last-occurrence precedence (1024-based size grammar; `apply_trash_retention` runs it after any `--trash-keep-days` pass). Enforces the same non-cleanup/non-`--only-path` mode exclusions as `--trash-keep-days`.
- `--trash-keep-latest` overrides `LINUX_CLEANER_TRASH_KEEP_LATEST` with last-occurrence precedence (ASCII integer count of at least 1, `^[0123456789]+$`, not zero; `apply_trash_retention` runs `keep-latest:N` after any `--trash-keep-days` and `--trash-max-size` passes). Enforces the same non-cleanup/non-`--only-path` mode exclusions as `--trash-max-size`.
- `--trash-free-goal` overrides `LINUX_CLEANER_TRASH_FREE_GOAL` with last-occurrence precedence (a size parsed like `--trash-max-size`; `0` disables; `apply_trash_retention` runs `free-goal:SIZE` last, after any `--trash-keep-days`, `--trash-max-size`, and `--trash-keep-latest` passes, and never counts or purges the session this run created; an unreadable free-space probe purges nothing and sets `Retention failed: true`). Enforces the `--trash-max-size` mode exclusions; with `--init-env` it writes `LINUX_CLEANER_TRASH_FREE_GOAL=SIZE`, and `--doctor` counts a valid non-zero value as a quarantine retention bound.
- `--log-max-size` overrides `LINUX_CLEANER_LOG_MAX_SIZE` with last-occurrence precedence (`0` disables rotation) and requires `--log` or `LINUX_CLEANER_LOG`.
- `--log-format` overrides `LINUX_CLEANER_LOG_FORMAT` with last-occurrence precedence (literal case-sensitive `text` or `json`; default `text`), requires `--log` or `LINUX_CLEANER_LOG`, and is refused on the CLI with `--init-env` (inherited `LINUX_CLEANER_LOG_FORMAT` is ignored by `--init-env`). Under `json`, each operation log call writes one `json_escape`-d NDJSON object (`timestamp`, `ts`, `mode`, `action`, `outcome`, `target`, `id`, `path`, `bytes`, plus `risk`, `reason`, `session`, and `signal` when applicable) through the same `$HOME` confinement and `--log-max-size` rotation path; default `text` lines stay byte-identical.
- `--no-sudo` and truthy `LINUX_CLEANER_NO_SUDO` (`1`, `true`, `TRUE`, `yes`, `YES`) suppress all `sudo` probes and prompts across cleanup, dry-run previews, and `--restore` (and replay `--no-sudo` in `Next:`). CLI `--no-sudo` enforces mode exclusions, while unrelated modes ignore inherited `LINUX_CLEANER_NO_SUDO`.
- JSON target `status` no longer emits `rejected`. Older clients that accept that value keep working; current runs use the other statuses (`found`, `skipped`, and the rest).
- `--check-health SECONDS` is CLI-only and requires `--report`; no environment mirror. Decimal `0..9223372036854775807` seconds, normalized leading zeros, last occurrence wins. It adds exit-status semantics without changing text output or the report JSON schema: `0` only for a recent successful saved result (skips succeed), otherwise `1` with one reason line on stderr. Age uses file mtime, independently of timers; symlinks, unreadable/missing reports, unknown results, failed targets, interruptions, provisional `Result: incomplete` reports (`"result":"incomplete"`, written before the mutating pass and again before inline retention), retention failures, and unavailable age information fail.
- `--env-file FILE` is CLI-only (no environment mirror) and non-repeatable (a second `--env-file` exits `1`). It is pre-scanned from `argv` before `LINUX_CLEANER_*` env mirrors are read, requires a readable regular file (relative paths resolve against the current working directory; exits `1` otherwise), and parses systemd-style `KEY=value` lines with `read_systemd_env_file` / `unquote_env_value` without shell sourcing. Only keys in `CLEANER_KNOWN_ENV_KEYS` are assigned (overriding any ambient value of the same key while CLI flags still override both); unknown `LINUX_CLEANER_*` keys emit one stderr warning each and are ignored, and comments or non-`LINUX_CLEANER_` lines are ignored. Refused with `--init-env`; applies to every other mode. No additional JSON fields.

## 3. JSON additive vs breaking changes

| Change | Bump |
|--------|------|
| Add new optional JSON key | MINOR |
| Rename or remove existing key | MAJOR |
| Change key semantics | MAJOR unless purely additive |

Session JSON adds integer `unrecorded_entry_count`, including zero. It observes
only immediate entries absent from literal recorded-root accounting, not metadata
integrity or recoverability. All session sizes and counts are checked before JSON
output; failed metadata reads or enumeration return nonzero with empty JSON.

Session JSON adds boolean `held` (MINOR, additive): `true` when the session holds a
`.hold` entry written by `--hold-session`, otherwise `false`. The marker is never
counted in `unrecorded_entry_count`.

Session JSON adds integer `problem_record_count` and boolean `healthy` (MINOR,
additive), and the `--list-sessions --json` object adds top-level integer
`corrupted_count`, the number of sessions whose `healthy` is `false`. The read-only
audit counts unreadable metadata, missing or record-less metadata beside payload,
records that fail the `--restore` record check or have an unknown type, source
paths that escape the session or traverse/are a symlink, `full`/`aged` records
whose payload is missing, and `aged-restored` checkpoints whose staging cannot be
retired (symlink, non-directory, or still holding files); an already-restored
`full` record whose original path is neither a symlink nor under a symlinked or
non-directory ancestor, an `aged-restored` checkpoint whose staging is absent or
empty inside the session, and an empty session count zero. Unlike
`unrecorded_entry_count`, it never fails the inventory: an unreadable session
counts as a problem. `--doctor --json` adds `quarantine.corrupted_count` (MINOR,
additive; `null` when the quarantine directory is symlinked or unreadable), and a
positive count adds a `quarantine:` entry to `warnings`, so `--doctor --strict`
exits `1`. `--purge-sessions SELECTOR --dry-run --json` emits the same per-session
`date`, `problem_record_count`, and `healthy` fields and top-level `corrupted_count`.

`--doctor --json` adds integer `quarantine.total_bytes` (MINOR, additive): the
whole quarantine base measured with `du -sb` excluding leftover `.cleaner-stage.*`
entries, the same total as the `linux_cleaner_quarantine_bytes` metric; `0` when the
base is absent, `null` when the session count is `null` or `du` fails (which also
adds a `quarantine size:` entry to `warnings`).

`--doctor --json` adds the nullable string `daily_timer_plan.trash_free_goal`
(MINOR, additive), emitted right after `keep_latest`: the timer env's
`LINUX_CLEANER_TRASH_FREE_GOAL` verbatim (an invalid value keeps its
`invalid trash-free-goal` problem), `null` when the key is absent or the env file
is missing or unreadable. The text plan line shows it as `trash-free-goal=<SIZE>`.

`--purge-sessions SELECTOR --force --json` emits a purge result object (MINOR,
additive: the combination was refused before). It requires `--json` and `-f/--force`
on the command line and no `--dry-run` anywhere on it; an inherited
`LINUX_CLEANER_FORCE` or `LINUX_CLEANER_JSON` alone, `--dry-run --force`, and a
mutating `--restore` stay refused, and inline retention never emits it. Keys:
`selector`, `purged` (objects with `timestamp` and integer `bytes`, the
`quarantine_size_bytes` measure taken just before deletion, the same as the preview's
`size_bytes`), `failed` and `held_skipped` (timestamp strings), and integers
`purged_count`, `failed_count`, `held_skipped_count`, and `reclaimed_bytes` (the sum
of `purged[].bytes`). Human lines go to stderr; exit statuses are unchanged. A refusal
before any session is deleted (an argument error, a held named session, a lock failure,
a mount refusal, or an incomplete inventory) exits 1 with empty stdout and deletes nothing.

Target JSON adds string `id` (MINOR, additive) to every object in the
`--list-targets --json` and `--dry-run --json` `targets` arrays, and the
`--report --json` object (also printed by a `--json` cleanup run) adds the
`failed_target_ids` array, one entry per `failed_targets` entry in the same order.
An id is the `NAME` with ASCII letters lowercased by explicit character mapping
(never `${x,,}` or `[A-Z]` ranges, so `tr_TR.UTF-8` cannot fold `I` to `ı`),
each run of other characters (non-ASCII included) replaced by `_`, leading and
trailing `_` trimmed, and `target` when nothing is left. Ids are unique per output:
later duplicates get `_2`, `_3`, ... in output order (config order for targets,
report order for failures). `name` and `failed_targets` are unchanged.

Report JSON (`--report --json` and `--json` cleanup runs) adds nullable booleans
`budget_stopped` and `fail_fast_stopped` (MINOR, additive): `budget_stopped` is
`true` when cleanup stopped early between targets after reaching `--max-duration`
(`Budget stopped: true`), and `fail_fast_stopped` is `true` when `--fail-fast`
stopped cleanup after a failed target (`Stopped early: --fail-fast ...`); each is
`null` when absent. `--doctor --json` adds additive booleans
`last_cleanup.budget_stopped` and `last_cleanup.fail_fast_stopped` (`true` when
the corresponding line is present in `last-report.txt`, otherwise `false`),
matching `last_cleanup.interrupted` and `last_cleanup.retention_failed`.

Report JSON (`--report --json` and `--json` cleanup runs) adds the nullable
boolean `free_goal_stopped` (MINOR, additive), emitted right after
`fail_fast_stopped`: `true` when `--free-goal` stopped cleanup between targets
(`Stopped early: --free-goal ...`), otherwise `null`. `--doctor --json` adds the
boolean `last_cleanup.free_goal_stopped` after `last_cleanup.fail_fast_stopped`
(`true` when that line is present in `last-report.txt`, otherwise `false`).

`--doctor --json` adds the `run_history` object (MINOR, additive), emitted right
after `last_cleanup`: `status` is `ok`, `none_recorded`, `unavailable` (the
`last_cleanup` warning already names the state path) or `warn` (a symlinked,
non-regular or unreadable `history.tsv`, or a state directory the cleanup cannot
make writable; also listed in `warnings` as `run history: DETAIL`); `runs` is the
`--report --history` summary count and `last_success` the newest healthy record's
time, both `null` unless `status` is `ok` (`last_success` also `null` when no
healthy record has a recorded time). No existing key changes.

Report JSON (`--report --json` and `--json` cleanup runs) adds the
`not_attempted_targets` array (MINOR, additive), emitted after
`failed_target_ids`: the target names from the saved report's
`Not attempted target: NAME` records that a `--max-duration` stop or a
`--free-goal` stop left unattempted, in report order; `[]` when absent,
historical reports included. A `--free-goal` stop leaves `budget_stopped` `null`.

Cleanup dry-run JSON adds the `would_skip` value `"free_goal_reached"` (MINOR,
additive): with `--free-goal` (or `LINUX_CLEANER_FREE_GOAL`) and every earlier gate
passed, the preview probes free space once and reports it when the goal is already
met, so a cleanup run would stop before its first target; `--exit-code` then exits
`0`. An unmet goal, an unreadable value, or no goal leaves `would_skip` unchanged.

`--list-sessions --json --only PATTERN` / `--only-exact PATH` filters the inventory
(MINOR, additive: the combination was refused before). The object keeps its keys;
`sessions` holds only sessions with a record whose original path matches by the
`--restore` rule, each `targets` array holds only matching records, and
`corrupted_count` counts listed sessions. No match emits an empty `sessions` array
and exits `0`. Unfiltered output is unchanged.

While inline retention is pending, report JSON uses `"result":"incomplete"` and
includes the optional string `target_result` with the completed target outcome
or skip reason. Target counts and accounted bytes remain available.

`--report --history` (MINOR, additive: a new CLI-only flag and a new JSON
document; `--report --json` is unchanged) prints the run history from
`history.tsv`. Its JSON is
`{"runs":[{"saved":"..."|null,"result":"...","cleaned":N|null,"skipped":N|null,"failed":N|null,"elapsed_seconds":N|null,"quarantined_bytes":N|null,"permanent_bytes":N|null}]}`,
oldest run first; `saved` is `null` (`-` in text) for a record without a
recorded time; `result` uses the report result kinds plus `interrupted` and
`retention_failed` (a failed inline retention purge; `interrupted` wins).
After `runs` it ends with
`"summary":{"runs":N,"unhealthy_runs":N,"quarantined_bytes":N|null,"permanent_bytes":N|null,"last_success":"..."|null}`
(MINOR, additive key): counts and byte sums over the valid records, `null` for
a byte sum that could pass 2^63-1, and the newest healthy run's `saved`.

## 4. Mutex flags

Documented mutual exclusions (enforced in code):

- `--check-health` vs `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--list-targets`, `--check-config`, `--init-config`, `--init-env`, `--doctor`, `--exclude-from`, `--skip-actions`, `--no-sudo`, `--only-target`, `--only-target-exact`, `--retry-failed`, `--exclude-target`, `--exclude-target-exact`, `--only-path`, `--exclude-path`, `--min-reclaim`, `--max-reclaim`, `--min-free`, `--min-free-path`, `--free-goal`, `--min-interval`, `--min-age`, `--action-timeout`, `--max-duration`, `--trash-keep-days`, `--trash-max-size`, `--trash-keep-latest`, `--trash-free-goal`, `--notify`, `--fail-fast`, `--show-matches`, `--exit-code` (requires `--report`, inheriting all its exclusions; works with text and `--json` reports).
- CLI-only `--history` requires `--report` (inheriting all its exclusions); works with text and `--json`, and with `--check-health` (exit status judged on the newest healthy history record, output unchanged).
- CLI-only `--exit-code` vs `--clean`, `--force`, `--interactive` (even with a later `--dry-run`), `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--list-targets`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--init-env`, `--doctor`. No environment mirror. Text/JSON cleanup previews return `2` exactly when `would_skip` is `null`, otherwise `0`; errors remain `1`.
- CLI-only `--show-matches` vs `--clean`, `--force`, `--interactive` (even with a later `--dry-run`), `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--list-targets`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--init-env`, `--doctor`. No environment mirror.
- `--only-target` vs `--only-target-exact`, `--retry-failed`, `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--init-env`, `--doctor`
- `--only-target-exact` vs `--only-target`, `--retry-failed`, `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--init-env`, `--doctor`
- `--retry-failed` vs `--only-target`, `--only-target-exact`, `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--init-env`, `--doctor`
- `--exclude-target` vs `--exclude-target-exact`, `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--init-env`, `--doctor`
- `--exclude-target-exact` vs `--exclude-target`, `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--init-env`, `--doctor`
- `--only-path` vs `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--init-env`, `--doctor`, `--trash-keep-days`, `--trash-max-size`, `--trash-keep-latest`, `--trash-free-goal` (including their environment mirrors)
- `--exclude-path` vs `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--init-env`, `--doctor`
- `--exclude-from` vs `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--list-targets`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--init-env`, `--doctor`
- `--skip-actions` vs `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--doctor` (with `--init-env`, it writes `LINUX_CLEANER_SKIP_ACTIONS=1` into the scaffolded timer env file)
- `--min-reclaim` vs `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--list-targets`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--doctor` (with `--init-env`, it writes `LINUX_CLEANER_MIN_RECLAIM=SIZE` into the scaffolded timer env file)
- `--max-reclaim` vs `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--list-targets`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--doctor` (with `--init-env`, it writes `LINUX_CLEANER_MAX_RECLAIM=SIZE` into the scaffolded timer env file)
- `--min-free-path` vs `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--list-targets`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--init-env`, `--doctor`
- `--free-goal` vs `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--list-targets`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--doctor` (with `--init-env`, it writes `LINUX_CLEANER_FREE_GOAL=SIZE` into the scaffolded timer env file)
- `--min-free` vs `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--list-targets`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--doctor` (with `--init-env`, it writes `LINUX_CLEANER_MIN_FREE=SIZE` into the scaffolded timer env file)
- `--min-interval` vs `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--list-targets`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--doctor` (with `--init-env`, it writes `LINUX_CLEANER_MIN_INTERVAL=SECONDS` into the scaffolded timer env file)
- `--min-age` vs `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--list-targets`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--doctor` (with `--init-env`, it writes `LINUX_CLEANER_MIN_AGE=DAYS` into the scaffolded timer env file)
- `--trash-keep-days`, `--trash-max-size`, and `--trash-keep-latest` vs `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--list-targets`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--doctor`, `--only-path` (with `--init-env`, they write `LINUX_CLEANER_TRASH_KEEP_DAYS=DAYS`, replacing the `--trash` 30-day default, `LINUX_CLEANER_TRASH_MAX_SIZE=SIZE`, and `LINUX_CLEANER_TRASH_KEEP_LATEST=N` into the scaffolded timer env file)
- `--trash-free-goal` vs `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--list-targets`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--doctor`, `--only-path` (including `LINUX_CLEANER_TRASH_FREE_GOAL`; with `--init-env`, it writes `LINUX_CLEANER_TRASH_FREE_GOAL=SIZE` into the scaffolded timer env file)
- `--notify` vs `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--list-targets`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--doctor` (with `--init-env`, it writes `LINUX_CLEANER_NOTIFY=1` into the scaffolded timer env file)
- `--json` is valid with `--dry-run` (cleanup summary), a mutating cleanup run with `--clean` or `--force` (the run's own `--report --json` object on stdout, all other output on stderr; rejected with `--interactive`), `--restore SESSION --dry-run` (active explicit `--dry-run` restore preview; rejected on mutating `--restore` or `--restore ... --dry-run --force`), `--purge-sessions SELECTOR --dry-run` (active explicit `--dry-run` purge preview; rejected on `--purge-sessions ... --dry-run --force`), `--purge-sessions SELECTOR --force --json` (forced purge result object; only with `--json` and `-f/--force` given on the command line and no `--dry-run`, an inherited `LINUX_CLEANER_FORCE` or `LINUX_CLEANER_JSON` alone is refused), `--list-targets`, `--list-sessions`, `--report` (saved report summary), `--doctor` (environment readiness checklist), or `--check-config` (configuration validation summary; not `--init-config`, `--overlay`, or `--init-env`)
- `--only` and CLI-only `--only-exact` require `--restore` or `--list-sessions`, cannot be mixed in either order, and use last-occurrence precedence when the same selector repeats. Exact matching uses the literal inventory path without expansion or normalization; no environment mirror or JSON fields are added.
- `--backup-conflicts` is CLI-only (no environment mirror) and requires `--restore`.
- `--strict` is CLI-only (no environment mirror) and applies only to `--doctor`.
- `--log-max-size` requires `--log` or `LINUX_CLEANER_LOG`.
- `--log-format` requires `--log` or `LINUX_CLEANER_LOG` and is refused on the CLI with `--init-env`.
- `--no-sudo` vs `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--list-targets`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--doctor` (valid with cleanup, dry-run, or `--restore`; with `--init-env`, it writes `LINUX_CLEANER_NO_SUDO=1` into the scaffolded timer env file).
- `--list-targets` vs `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--init-env`, `--doctor`, `--exclude-from`, `--no-sudo`, `--min-reclaim`, `--max-reclaim`, `--min-free`, `--min-free-path`, `--free-goal`, `--min-interval`, `--min-age`, `--action-timeout`, `--max-duration`, `--trash-keep-days`, `--trash-max-size`, `--trash-keep-latest`, `--trash-free-goal`, `--notify`, `--fail-fast`, `--show-matches`, `--exit-code`
- `--check-config` vs `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--list-targets`, `--report`, `--check-health`, `--init-config`, `--init-env`, `--doctor`, `--exclude-from`, `--skip-actions`, `--no-sudo`, `--only-target`, `--only-target-exact`, `--retry-failed`, `--exclude-target`, `--exclude-target-exact`, `--only-path`, `--exclude-path`, `--min-reclaim`, `--max-reclaim`, `--min-free`, `--min-free-path`, `--free-goal`, `--min-interval`, `--min-age`, `--action-timeout`, `--max-duration`, `--trash-keep-days`, `--trash-max-size`, `--trash-keep-latest`, `--trash-free-goal`, `--notify`, `--fail-fast`, `--show-matches`, `--exit-code`
- `--report` vs `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--list-targets`, `--check-config`, `--init-config`, `--init-env`, `--doctor`, `--exclude-from`, `--skip-actions`, `--no-sudo`, `--only-target`, `--only-target-exact`, `--retry-failed`, `--exclude-target`, `--exclude-target-exact`, `--only-path`, `--exclude-path`, `--min-reclaim`, `--max-reclaim`, `--min-free`, `--min-free-path`, `--free-goal`, `--min-interval`, `--min-age`, `--action-timeout`, `--max-duration`, `--trash-keep-days`, `--trash-max-size`, `--trash-keep-latest`, `--trash-free-goal`, `--notify`, `--fail-fast`, `--show-matches`, `--exit-code`
- `--init-config` vs `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--list-targets`, `--check-config`, `--report`, `--check-health`, `--init-env`, `--doctor`, `--exclude-from`, `--skip-actions`, `--no-sudo`, `--only-target`, `--only-target-exact`, `--retry-failed`, `--exclude-target`, `--exclude-target-exact`, `--only-path`, `--exclude-path`, `--min-reclaim`, `--max-reclaim`, `--min-free`, `--min-free-path`, `--free-goal`, `--min-interval`, `--min-age`, `--action-timeout`, `--max-duration`, `--trash-keep-days`, `--trash-max-size`, `--trash-keep-latest`, `--trash-free-goal`, `--notify`, `--fail-fast`, `--show-matches`, `--exit-code`, `--json`
- `--overlay` requires `--init-config` (therefore cannot combine with `--init-env`, `--json`, or any non-`--init-config` mode/filter)
- `--env-file` vs `--init-env` (CLI-only, non-repeatable; applies to every other mode)
- `--init-env` vs `--yes-danger`, `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--list-targets`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--overlay`, `--doctor`, `--env-file`, `--config`, `--exclude`, `--exclude-from`, `--only-target`, `--only-target-exact`, `--retry-failed`, `--exclude-target`, `--exclude-target-exact`, `--only-path`, `--exclude-path`, `--min-free-path`, `--log`, `--log-max-size`, `--log-format`, `--show-matches`, `--exit-code`, `--json` (compatible with `-t`/`--trash`, `-r`/`--risk`, `--min-reclaim`, `--max-reclaim`, `--min-free`, `--free-goal`, `--min-interval`, `--min-age`, `--action-timeout`, `--max-duration`, `--no-sudo`, `--notify`, `--fail-fast`, `-q`/`--quiet`, `--debug`, `--skip-actions`, `--lock-wait`, `--skip-if-locked`, `--trash-keep-days`, `--trash-max-size`, `--trash-keep-latest`, and `--trash-free-goal`, which set `LINUX_CLEANER_TRASH=1` plus `LINUX_CLEANER_TRASH_KEEP_DAYS=30` (or the `--trash-keep-days` value), `LINUX_CLEANER_RISK`, `LINUX_CLEANER_MIN_RECLAIM`, `LINUX_CLEANER_MAX_RECLAIM`, `LINUX_CLEANER_MIN_FREE`, `LINUX_CLEANER_FREE_GOAL`, `LINUX_CLEANER_MIN_INTERVAL`, `LINUX_CLEANER_MIN_AGE`, `LINUX_CLEANER_ACTION_TIMEOUT`, `LINUX_CLEANER_MAX_DURATION`, `LINUX_CLEANER_NO_SUDO=1`, `LINUX_CLEANER_NOTIFY=1`, `LINUX_CLEANER_FAIL_FAST=1`, `LINUX_CLEANER_QUIET=1`, `LINUX_CLEANER_DEBUG=1`, `LINUX_CLEANER_SKIP_ACTIONS=1`, `LINUX_CLEANER_LOCK_WAIT`, `LINUX_CLEANER_SKIP_IF_LOCKED=1`, `LINUX_CLEANER_TRASH_KEEP_DAYS`, `LINUX_CLEANER_TRASH_MAX_SIZE`, `LINUX_CLEANER_TRASH_KEEP_LATEST`, and `LINUX_CLEANER_TRASH_FREE_GOAL` in the scaffold; inherited `LINUX_CLEANER_*` mirrors never change what it writes)
- `--doctor` vs `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--list-targets`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--init-env`, `--exclude-from`, `--skip-actions`, `--no-sudo`, `--only-target`, `--only-target-exact`, `--retry-failed`, `--exclude-target`, `--exclude-target-exact`, `--only-path`, `--exclude-path`, `--min-reclaim`, `--max-reclaim`, `--min-free`, `--min-free-path`, `--free-goal`, `--min-interval`, `--min-age`, `--action-timeout`, `--max-duration`, `--trash-keep-days`, `--trash-max-size`, `--trash-keep-latest`, `--trash-free-goal`, `--notify`, `--fail-fast`, `--show-matches`, `--exit-code`
- `--action-timeout` and `--fail-fast` vs `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--list-targets`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--doctor` (with `--init-env`, they write `LINUX_CLEANER_ACTION_TIMEOUT=SECONDS` and `LINUX_CLEANER_FAIL_FAST=1` into the scaffolded timer env file)
- `--max-duration` vs `--restore`, `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--list-targets`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--doctor` (with `--init-env`, it writes `LINUX_CLEANER_MAX_DURATION=SECONDS` into the scaffolded timer env file)
- `--restore` vs `--purge-sessions`, `--list-sessions`, `--hold-session`, `--release-session`, `--list-targets`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--init-env`, `--doctor`, `--exclude-from`, `--skip-actions`, `--only-target`, `--only-target-exact`, `--retry-failed`, `--exclude-target`, `--exclude-target-exact`, `--only-path`, `--exclude-path`, `--min-reclaim`, `--max-reclaim`, `--min-free`, `--min-free-path`, `--free-goal`, `--min-interval`, `--min-age`, `--action-timeout`, `--max-duration`, `--trash-keep-days`, `--trash-max-size`, `--trash-keep-latest`, `--trash-free-goal`, `--notify`, `--fail-fast`, `--show-matches`, `--exit-code` (valid with `--no-sudo`, `--only`/`--only-exact`, `--backup-conflicts`, and active explicit `--dry-run [--json]`)
- `--purge-sessions` vs `--restore`, `--list-sessions`, `--hold-session`, `--release-session`, `--list-targets`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--init-env`, `--doctor`, `--exclude-from`, `--skip-actions`, `--no-sudo`, `--only-target`, `--only-target-exact`, `--retry-failed`, `--exclude-target`, `--exclude-target-exact`, `--only-path`, `--exclude-path`, `--min-reclaim`, `--max-reclaim`, `--min-free`, `--min-free-path`, `--free-goal`, `--min-interval`, `--min-age`, `--action-timeout`, `--max-duration`, `--trash-keep-days`, `--trash-max-size`, `--trash-keep-latest`, `--trash-free-goal`, `--notify`, `--fail-fast`, `--show-matches`, `--exit-code` (valid with active explicit `--dry-run [--json]`)
- `--list-sessions` vs `--restore`, `--purge-sessions`, `--hold-session`, `--release-session`, `--list-targets`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--init-env`, `--doctor`, `--exclude-from`, `--skip-actions`, `--no-sudo`, `--only-target`, `--only-target-exact`, `--retry-failed`, `--exclude-target`, `--exclude-target-exact`, `--only-path`, `--exclude-path`, `--min-reclaim`, `--max-reclaim`, `--min-free`, `--min-free-path`, `--free-goal`, `--min-interval`, `--min-age`, `--action-timeout`, `--max-duration`, `--trash-keep-days`, `--trash-max-size`, `--trash-keep-latest`, `--trash-free-goal`, `--notify`, `--fail-fast`, `--show-matches`, `--exit-code`
- `--hold-session` vs `--release-session`, `--restore`, `--purge-sessions`, `--list-sessions`, `--list-targets`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--init-env`, `--doctor`, `--exclude-from`, `--skip-actions`, `--no-sudo`, `--only-target`, `--only-target-exact`, `--retry-failed`, `--exclude-target`, `--exclude-target-exact`, `--only-path`, `--exclude-path`, `--min-reclaim`, `--max-reclaim`, `--min-free`, `--min-free-path`, `--free-goal`, `--min-interval`, `--min-age`, `--action-timeout`, `--max-duration`, `--trash-keep-days`, `--trash-max-size`, `--trash-keep-latest`, `--trash-free-goal`, `--notify`, `--fail-fast`, `--show-matches`, `--exit-code`, `--dry-run`, `--clean`, `--interactive`, `--json`
- `--release-session` vs `--hold-session`, `--restore`, `--purge-sessions`, `--list-sessions`, `--list-targets`, `--check-config`, `--report`, `--check-health`, `--init-config`, `--init-env`, `--doctor`, `--exclude-from`, `--skip-actions`, `--no-sudo`, `--only-target`, `--only-target-exact`, `--retry-failed`, `--exclude-target`, `--exclude-target-exact`, `--only-path`, `--exclude-path`, `--min-reclaim`, `--max-reclaim`, `--min-free`, `--min-free-path`, `--free-goal`, `--min-interval`, `--min-age`, `--action-timeout`, `--max-duration`, `--trash-keep-days`, `--trash-max-size`, `--trash-keep-latest`, `--trash-free-goal`, `--notify`, `--fail-fast`, `--show-matches`, `--exit-code`, `--dry-run`, `--clean`, `--interactive`, `--json`

See `Mode Flag Exclusion Docs Parity` in `tests/cases/06-release-wildcards-and-guards.sh` and the per-flag rejection cases in `tests/cases/*.sh`.

## 5. Required drift tests to extend

When adding CLI/env/JSON surface:

- `Man Page Option Consistency`, `Man Page Env Var Parity`, `Value-taking Options Doc Parity`, `Mode Flag Exclusion Docs Parity`, and `Dry-Run Next Options And Cleanup Metrics Doc Parity`
- Environment mirror block (`LINUX_CLEANER_*` tests)
- `Bash Completion Drift and Functional Check` and `Zsh and Fish Completion Functional Check` (add the flag to `completions/cleaner.bash`, `completions/_cleaner`, and `completions/cleaner.fish`)
- JSON output cases (`JSON Dry Run` / `JSON Dry Run Output`, `List Targets JSON` / `List Targets JSON Output`, `List Sessions JSON`, `List Sessions JSON Empty`, `Report JSON After Cleanup`, `Report JSON After Interrupted Cleanup`, `Report JSON Without Report`, `JSON Mutating Cleanup Run`, `Restore Dry Run JSON Preview`, `Purge Sessions Dry Run JSON Preview`, `Forced Purge Sessions JSON Result`, `Cleanup Runs Append A Bounded Counters-Only History Shown By --report --history`, `List Sessions Filtered By Restore Selector`, `Check Config JSON Output`, `Doctor JSON Output`)
- `List Targets JSON` asserts the shipped inventory keys (`description`, `min_age_days`, `check_processes`, `custom_action`, `id`)
- `Target Id Slugs In JSON` pins the `id` slug rule (duplicate suffixes, Turkish-locale case folding) for `--list-targets --json` and `--dry-run --json`; `Report JSON After Interrupted Cleanup` and `Report JSON Exact Failed Names` pin `failed_target_ids`
