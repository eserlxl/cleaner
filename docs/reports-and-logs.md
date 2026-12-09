# Reports and operation log

What `cleaner` reports after a run, where it saves the last report, and the optional operation log.

## Artifact locations

Cleanup and quarantine commands compare the lock, quarantine, and saved-report directories they use with the physical `$HOME`. A symlinked `$HOME` works normally. If a directory resolves outside that tree, for example through a relocated `~/.cache` or an external `XDG_STATE_HOME`, the command warns once on stderr and continues. `--doctor` lists the affected paths in a `WARN` line or the JSON `warnings` array. `--doctor --strict` exits `1` for this warning.

| Artifact | Default path | Supported override | HOME confinement | Runtime protection | Failure behavior |
|---|---|---|---|---|---|
| Operation log (`operations.log`) | `~/.cache/linux-cleaner/operations.log` (off by default) | `--log [FILE]` or `LINUX_CLEANER_LOG` (`~`, `$HOME`, `$USER`, `$XDG_*_HOME` expanded); optional single-generation rotation via `--log-max-size SIZE` or `LINUX_CLEANER_LOG_MAX_SIZE`; optional NDJSON format via `--log-format text\|json` or `LINUX_CLEANER_LOG_FORMAT` | Yes (private state; canonicalizes full target and `$HOME`, refuses `$HOME` itself, paths outside `$HOME`, and existing non-regular files; `.1` rotation refuses symlinks, non-regular files, and paths outside `$HOME`) | `canonicalize_physical` on target, `<log>.1`, and `$HOME`; `mkdir -p`, optional `mv -fT` on non-symlink `<log>`/`<log>.1` once `wc -c >= SIZE`, and `>>` append with inherited file mode (no `0700`/`0600` enforcement or mode repair; in-`$HOME` symlinks refuse rotation) | Warns on stderr and disables logging (or skips rotation / warns on write error); never aborts (`--doctor` flags such `LINUX_CLEANER_LOG` values as `invalid log`) |
| Quarantine payload, metadata (`quarantine.meta`), and hold state (`.hold`) | `~/.cache/linux-cleaner/quarantine/<timestamp>/` | None (`--trash` enables quarantine on cleanup) | Warns if the directory resolves outside `$HOME` | Refuses symlinked quarantine base and symlinked named sessions; base created under `umask 077`, session dir with `mkdir -m 700`; `.hold` created under `umask 077` with `set -C` (`0600`, `O_EXCL` refuses symlinks); metadata rewrites use `mktemp` (`0600`) in base + rename-only replacement (`mv --no-copy -fT`, or Python 3 `os.replace` on older GNU coreutils; never copy+unlink) (`>> quarantine.meta` appends with inherited mode inside `0700` session dir); privileged moves `chown -hR` to invoking `uid:gid` | Aborts (`exit 1`) on symlinked base or named session, session dir creation error, or hold/release failure; failed target move or metadata write (including cross-device `EXDEV`) fails that target/restore, preserves the existing map, and exits `1` |
| Mutation lock (`cleaner.lock`) | `~/.cache/linux-cleaner/cleaner.lock` | None for path (`--lock-wait` / `LINUX_CLEANER_LOCK_WAIT` sets wait timeout; `--skip-if-locked` / `LINUX_CLEANER_SKIP_IF_LOCKED` skips on contention) | Warns if the directory resolves outside `$HOME` | Refuses symlinked lock directory or file (`-L` check before and after creation); creates directory and opens file under `umask 077` (`0700`/`0600` when created), and preserves existing lock contents and permissions | Aborts (`exit 1`) on symlink, non-regular lock file, create/open error, or lock acquisition failure; with `--skip-if-locked` / `LINUX_CLEANER_SKIP_IF_LOCKED`, a lock still busy after any `--lock-wait` turns contention into a skipped run (`exit 0`, one stderr line, report and state untouched, so `--check-health` ages out) |
| Saved report (`last-report.txt`) | `${XDG_STATE_HOME:-$HOME/.local/state}/linux-cleaner/last-report.txt` | `XDG_STATE_HOME` (absolute path; relative/empty falls back to `$HOME/.local/state`) | Warns during cleanup if the effective directory resolves outside `$HOME` | Refuses symlinked `linux-cleaner` state dir or `last-report.txt`; creates state dir under `umask 077` and enforces `chmod 700`; writes via `mktemp` (`0600`) + `mv -fT` (a directory at the report path fails the save) | Write warns on stderr without changing cleanup exit status; `--report` / `--check-health` exits `1` on missing, symlinked, or unreadable report |
| Run history (`history.tsv`) | `${XDG_STATE_HOME:-$HOME/.local/state}/linux-cleaner/history.tsv` | `XDG_STATE_HOME` (same resolution as the saved report) | Same as the saved report | Refuses symlinked `linux-cleaner` state dir or `history.tsv` and a non-regular file there; same `umask 077`, `chmod 700`, `mktemp` (`0600`) + `mv -fT` rewrite; keeps the newest 100 records | Write warns on stderr without changing cleanup exit status; `--doctor` reports the append failure as a `run history` warning that fails `--strict`; `--report --history` exits `1` on missing, symlinked, non-regular or unreadable history |
| Cleanup metrics (`LINUX_CLEANER_METRICS_FILE`) | None (off by default) | `LINUX_CLEANER_METRICS_FILE` (literal absolute file path without line feeds) | Deliberately exempt for collector readability | Refuses relative, `/` or LF paths, symlink or directory target, and missing or symlinked parent directory (re-checked before publish); writes via `mktemp` in parent dir, `chmod 0644` (collector-readable), and `mv -fT` | Warns on stderr and skips export; never aborts or changes cleanup exit status |
| Preview metrics (`LINUX_CLEANER_PREVIEW_METRICS_FILE`) | None (off by default) | `LINUX_CLEANER_PREVIEW_METRICS_FILE` (literal absolute file path without line feeds, distinct from `LINUX_CLEANER_METRICS_FILE`) | Deliberately exempt for collector readability | Same `write_metrics_textfile` symlink/directory checks and `mktemp` + `chmod 0644` + `mv -fT` publish as cleanup metrics, plus refuses a path equal or aliased (`-ef`) to `LINUX_CLEANER_METRICS_FILE` | Warns on stderr and skips export; never aborts or changes dry-run exit status |

Cleanup and preview metrics, the operation log, and its `.1` backup must keep clear of the saved report, run history (`history.tsv`), mutation lock, and quarantine tree. The cleaner checks physical paths even before the reserved filenames exist. It also checks existing files for hard links to the report, run history, or lock. A collision warns on stderr and skips the affected output. If only the backup collides, the cleaner skips rotation and continues appending to the active log.

## Plan and result reports (`--report`)

When selected targets exceed the risk ceiling, the plan adds `Above --risk <level> (not analysed): medium=N danger=M; preview with --risk <level>` (the level that covers the hidden targets) immediately after `Reclaimable by risk`, followed by one `Hidden by risk: name, ...` line. Counts and names respect name/path filters; these targets are not sized and add no reclaimable bytes. Both lines are omitted when no selected targets are above the ceiling. Dry-run JSON carries the same counts and names in its `hidden_by_risk` object; metrics are unchanged.

Manual runs do not read `~/.config/linux-cleaner/env` unless given `--env-file`, so their risk can differ from the daily timer's. When `linux-cleaner-clean.timer` is installed, the plan is followed by `Daily timer: <state> risk=<risk> env=<path>`: the `systemctl --user is-enabled` state and the `LINUX_CLEANER_RISK` that file sets (last assignment wins, `safe` when unset). Without the file it prints `env=none`; an unreadable file prints `risk=unknown env=<path> (not readable)`. The line is omitted under `--quiet`, when the unit is absent or `systemctl` is missing, and when stderr is the journal (`JOURNAL_STREAM` matches its device and inode), which covers the timer's own runs. When the env file is readable and the run was not given `--env-file`, a second line `  (preview with: cleaner --env-file <path> --dry-run)` follows. It is not saved to `last-report.txt`.

Every human-readable cleanup run prints a **plan report** after the savings total (mode, risk ceiling, config path, status counts, reclaimable bytes by risk, top 10 largest targets, and skipped/blocked/protected target groups). `--quiet` hides the plan report on screen. A target blocked by an active process stays out of that total. When the target would otherwise be reclaimable, the `[BLOCKED]` line and the blocked-group name include the size, and the plan prints `Held by active processes: Y (not counted above)` plus `In use: blocked=N would_reclaim=Y` after the risk totals. A cleanup result adds the same `In use:` line after `Reclaimed:` when any target was blocked during planning or because its process started before that target was cleaned. `--report --json`, the desktop notification, and the Prometheus textfile ignore the line.

Before the mutating cleanup pass begins, a provisional report with `Result: incomplete (started <timestamp>)` is written to `last-report.txt` so a `SIGKILL`ed or power-lost run does not leave an earlier success behind; it is overwritten with the final or interrupted outcome once cleanup finishes or receives `SIGINT`/`SIGTERM`. After a non-dry-run cleanup, a **result report** prints `cleaned`, `skipped`, and `failed` counts, elapsed seconds, bytes quarantined versus permanently reclaimed, and the quarantine session path. If the cleanup loop is stopped by `SIGINT` or `SIGTERM`, the result report appends `Interrupted: SIGINT|SIGTERM before all targets finished`, is printed and saved to `last-report.txt` with the partial counts, and the cleaner exits `130` (`SIGINT`) or `143` (`SIGTERM`). Both reports are saved (without display ANSI colors, and including the plan even under `--quiet`) to `${XDG_STATE_HOME:-$HOME/.local/state}/linux-cleaner/last-report.txt` (directory mode `0700`, refusing symlinks), including when nothing needed cleaning. Run `cleaner --report` to view the saved report (or `cleaner --report --json` for a machine-readable JSON summary). Dry-run (text or `--json`) and read-only modes do not write `last-report.txt`. A mutating `--clean`/`--force` run with `--json` writes it like any cleanup and then prints that same `--report --json` object on stdout as its only stdout output; its human result, retention, and progress lines go to stderr (see [CLI reference](cli-reference.md)).

With `--fail-fast` or truthy `LINUX_CLEANER_FAIL_FAST`, the first failed target finishes its accounting and operation log entry, then stops cleanup before the next target and skips inline retention, including when the last target failed. The printed and saved result adds `Stopped early: --fail-fast after <name>; <N> targets not attempted`, where N counts remaining cleanable targets in the cleanup loop, separately from the existing result counters. `--report --json` (and a mutating `--json` cleanup run) exposes this as the additive nullable boolean `fail_fast_stopped` (`true` when present, `null` when absent), and `--doctor --json` exposes `last_cleanup.fail_fast_stopped` (`true`/`false`). The run exits `1`; safety skips and blocked targets do not trigger a stop. The notification body and metrics format are unchanged. Without the modifier, cleanup and retention continue after failures as before.

With `--max-duration SECONDS` or `LINUX_CLEANER_MAX_DURATION=SECONDS` (positive ASCII integer; `0` or empty disables), cleanup checks elapsed wall-clock time (`SECONDS` since startup) between targets in the mutating cleanup loop without interrupting a running target or action. Once elapsed time reaches `SECONDS`, it stops starting new targets, counts each remaining cleanable target in `skipped`, prints one status line naming the budget, appends `Stopped early: --max-duration <N>s reached; <M> targets not attempted` and `Budget stopped: true` to the printed and saved result report, still runs inline retention, and exits `0` unless an earlier target or retention failed. `--report --json` exposes this as the additive nullable boolean `budget_stopped` (`true` when present, `null` when absent), and `--doctor --json` exposes `last_cleanup.budget_stopped` (`true`/`false`). The saved report also carries one `Not attempted target: NAME` record per unattempted target (after any `Failed target:` records, names verbatim), exposed as the additive `not_attempted_targets` array in `--report --json` (`[]` when absent). The next cleanup run with an active budget reads these records before its provisional report replaces the saved one, attempts the named selected targets first and the rest after (each group in config order), and prints `Resuming N targets the last --max-duration stop left unattempted.`, so a daily budget does not starve the same tail targets; only the order changes. Without an active budget, or after a missing, symlinked or unreadable report or one without `Budget stopped: true`, cleanup keeps config order. Because no operation failed or was interrupted, `--report --check-health` and `linux_cleaner_last_run_success` treat a clean budget-stopped run as successful.

With `--free-goal SIZE` or `LINUX_CLEANER_FREE_GOAL=SIZE` (`0` or empty disables), cleanup measures free space with `df -B1 --output=avail` on the selected filesystem (default: `HOME`, or `--min-free-path`) before each target in the mutating cleanup loop, after the `--max-duration` check. Once that filesystem has at least `SIZE` free, it stops starting new targets, counts each remaining cleanable target in `skipped`, prints `[SKIP] Stopping cleanup: --free-goal SIZE reached (FREE free); N targets not attempted.`, appends `Stopped early: --free-goal SIZE reached; N targets not attempted` and one `Not attempted target: NAME` record per unattempted target (the `not_attempted_targets` array in `--report --json`), still runs inline retention, and exits `0` unless an earlier target or retention failed. `--report --json` and `--json` cleanup runs report the stop as `"free_goal_stopped": true` (otherwise `null`), and `--doctor --json` as `last_cleanup.free_goal_stopped` `true` (otherwise `false`). It never interrupts a running target or action and never changes which targets are eligible. The report never carries `Budget stopped: true` for a goal stop, so the next `--max-duration` run keeps config order instead of resuming those targets, and `--report --check-health` treats a clean goal-stopped run as successful. When `df` fails or prints no integer, the run warns once and ignores the goal for the rest of the run. Quarantined bytes stay on the same filesystem (the quarantine lives under `~/.cache/linux-cleaner/quarantine`), so under `--trash` the goal is normally reached only through bytes reclaimed for good (the `permanent=` part of `Accounted bytes`, such as `action:*` rows, which bypass quarantine); quarantine retention (`--trash-keep-days`, `--trash-max-size`, `--trash-keep-latest`, `--trash-free-goal`) runs after the loop and does not count toward the goal; `--trash-free-goal` is the retention option that purges older quarantine sessions toward a free-space goal of its own.

Saved reports append one `Failed target: NAME` record per failed target, preserving each configured NAME, including commas, quotes, backslashes, and control bytes. JSON uses these exact records for `failed_targets`; the on-screen comma-separated summary is unchanged. Historical reports without exact records retain legacy comma-summary parsing. Pass [`--retry-failed`](cli-reference.md) (or `LINUX_CLEANER_RETRY_FAILED=1`) on a follow-up `--dry-run`, `--clean`/`--force`, or `--list-targets` run to select only those recorded failed target `NAME`s from `last-report.txt`.

Before purging sessions for `--trash-keep-days`, `--trash-max-size`, `--trash-keep-latest`, or `--trash-free-goal`, the cleaner saves `Result: incomplete (retention pending)` with the target counts or skip reason on a `Target result:` line. This includes nothing-to-clean, minimum-reclaim, maximum-reclaim and minimum-free exits. While retention is pending, `--report --json` shows `"result":"incomplete"` and includes the cleanup outcome in `target_result`. A `SIGKILL` during purge leaves this report in place. A handled `SIGINT` or `SIGTERM` saves the target outcome with the interruption.

After the requested retention finishes, the cleaner saves the final result with `Retention failed: true|false` and exports any configured cleanup metrics. In JSON, `retention_failed` is `true` if a purge failed and `false` if retention succeeded or the user declined the purge. It is `null` whenever no retention outcome was recorded, including in historical reports. The `cleaned`, `skipped`, `failed`, and `failed_targets` fields describe cleanup targets only.

New reports retain an `Accounted bytes: quarantined=N permanent=N` record. The additive JSON integers `quarantined_bytes` and `permanent_bytes` preserve these values without human-readable rounding; historical or malformed records yield `null`. Nothing-to-clean, minimum-reclaim, maximum-reclaim and minimum-free skips explicitly record zero. These are the existing cleanup estimates credited after successful work: ordinary targets use planned sizes, system package actions use the planned cache size minus a re-measure after the action (clamped at zero, since `paccache -rk1` keeps the newest packages), and user-level prune actions use the free-space delta clamped at zero. They do not guarantee physically freed blocks. Interrupted runs include only already-credited work, excluding any unfinished target; retention purge volume is excluded. A cancelled cleanup before work begins preserves the previous report.

## Run history

`last-report.txt` holds only the latest run, so each cleanup run that saves a final report
(including skip gates, `--fail-fast` stops and signal-interrupted runs) also appends one
record to `history.tsv` in the same state directory, at most once per run. A record is one
TAB-separated line of counters only, never a target name or path:
`SAVED RESULT cleaned skipped failed elapsed quarantined_bytes permanent_bytes`. `SAVED` is
the saved report's timestamp, or `-` when the run's time could not be recorded; `RESULT` uses the `--report --json` result kinds
(`completed`, `nothing_to_clean`, `skipped_below_min_reclaim`, `incomplete`, ...), or
`interrupted` when the run was stopped by a signal, or `retention_failed` when its inline
retention purge failed (`interrupted` wins when a signal stopped retention); a counter the
run did not record is `-`. The file keeps the newest 100 records, rewritten through `mktemp` and `mv -fT`. Runs
that save no final report (a declined confirmation, a dry run, a `--min-interval` or
`--skip-if-locked` skip, a killed run) add no record.

`cleaner --doctor` prints `INFO: run history: <N> run(s), last success <Saved|none>` from `${XDG_STATE_HOME:-$HOME/.local/state}/linux-cleaner/history.tsv`, counting the records `--report --history` accepts (its `Summary` `runs`; `last success -` when the newest healthy record has no recorded time), or `INFO: run history: none recorded` when the file is absent. It prints `WARN: run history: history is symlinked`, `history is not a regular file`, `history not readable`, or `state directory not writable` (an existing state directory the cleanup's `chmod 700` cannot make writable) when a cleanup could not append its record; these warnings fail `--strict`. When the last cleanup line already warned about a symlinked, non-directory or unsearchable state path, it prints `INFO: run history: unavailable (state path reported above)` and adds no second warning. In JSON, `run_history` exposes `status`, `runs`, and `last_success` (`status` is `ok`, `none_recorded`, `unavailable`, or `warn`; `runs` and `last_success` are `null` unless `status` is `ok`, and `last_success` is also `null` when no healthy record has a recorded time). See the [CLI reference](cli-reference.md).

`cleaner --report --history` prints one line per run, oldest first; add `--json` for
`{"runs":[...]}` with `null` for unrecorded counters and `"saved":null` for a record whose
`SAVED` is `-`. After the records it prints
`Summary: runs=N unhealthy=M quarantined_bytes=X permanent_bytes=Y last_success=SAVED`
(JSON: `"summary":{"runs":N,"unhealthy_runs":M,"quarantined_bytes":X,"permanent_bytes":Y,"last_success":"SAVED"}`):
`runs` counts the valid records (`0` when every line is malformed); `unhealthy` counts those
whose result is not healthy by the `--report --check-health` rules (`interrupted`,
`incomplete`, `retention_failed`, `unknown`, or `completed` without `failed=0`); the byte sums
skip `-` counters and become `-` / `null` if a counter has more than 18 digits or the sum would
pass 2^63-1; `last_success` is the `SAVED` value of the newest healthy record (`-` / `null` when
there is none or it has no timestamp). A missing, symlinked or non-regular `history.tsv`
(a directory, for example) or a symlinked state directory prints `No cleanup history yet.`
on stderr and exits `1`; an unreadable file prints
`Error: Cannot read cleanup history '<path>'.` and exits `1`, and a read that fails midway
prints `Error: Cannot read cleanup history.` and exits `1`. With `--check-health` these
failures exit `1` with that message instead of an `Unhealthy:` line. Malformed lines are
skipped with one warning.
`--history` requires `--report`. With `--check-health SECONDS` it prints the same listing,
then exits `0` only when the newest healthy record is at most `SECONDS` old, so one failed
or lock-busy run does not page a dead-man's-switch monitor while an earlier run within the
window succeeded. Otherwise it exits `1` with one `Unhealthy:` line on stderr: no healthy
record (`cleanup history has no healthy run`), a newest healthy record without a timestamp
(`newest healthy run has no recorded time`), one whose timestamp `date` cannot convert
(`cannot read the newest healthy run time`), one dated in the future, or one older than
`SECONDS` (`no healthy cleanup run within SECONDS seconds`). Plain `--report --check-health`
still judges only the last report.

## Monitoring probe (`--report --check-health SECONDS`)

Run `cleaner --report --check-health 86400` to require a successful cleanup report
modified within the last day. Add `--json` for the usual JSON summary. Both forms
keep their normal stdout unchanged and exit `0` only when the report's file mtime
is at most the requested number of seconds old and its recorded result succeeded.
Skipped targets, nothing-to-clean, minimum-reclaim, maximum-reclaim and minimum-free skips succeed. An empty plan with a wildcard discovery warning also counts as a skip (`discovery_incomplete`).
The probe does not require a config file or an enabled timer.

A missing, unreadable, symlinked, stale, future-dated, failed (`failed>0`), interrupted,
provisional incomplete (`Result: incomplete`, written before the mutating cleanup pass or inline retention,
which fails with `Unhealthy: cleanup did not finish (killed or still running).`), or
retention-failed (`Retention failed: true`) report exits `1` with a one-line reason
on stderr. Unrecognized results and unavailable age information also fail.
Readable stale or unsuccessful reports still print normally. Symlinked state
directories are refused as well as symlinked report files. `SECONDS` is a decimal
integer from `0` to `9223372036854775807`; leading zeros are accepted. The option
requires `--report` and has no environment mirror. Without it, `--report` continues
to exit `0` for readable saved outcomes regardless of age or success.

The probe observes the last saved cleanup, including manual runs. A failure before
a report is saved—a run skipped on lock contention with `--skip-if-locked` /
`LINUX_CLEANER_SKIP_IF_LOCKED`, or a run skipped within the `--min-interval` /
`LINUX_CLEANER_MIN_INTERVAL` cooldown window, both of which exit `0` without writing
a provisional or final report—leaves the previous report in place, so `--check-health`
keeps aging the previous report naturally and still fails once contention or silence
persists past `SECONDS`; this is not proof of which job produced it. The `Saved:` text
and the doctor's timer-specific two-day warning do not determine probe health.

## Journal error priority under systemd

A failed cleanup emits one `<3>linux-cleaner:` summary on stderr, naming the failed target count and targets. Interrupted cleanups name the signal; early non-zero cleanup exits name the exit status. A failed `--purge-sessions` run (the retention unit), including a lock timeout or an invalid selector, names its selector and exit status. A failed dry run (the monitor unit) says the run stopped before cleaning. A failed inline retention (`--trash-keep-days`, `--trash-max-size`, `--trash-keep-latest`, or `--trash-free-goal`) purge after a skipped cleanup says so, and after a finished cleanup the summary ends with `retention_failed=true`. This is independent of `--notify` and leaves exit statuses unchanged. The line is emitted only when `JOURNAL_STREAM` exactly matches stderr's device and inode; an unset or mismatched value, a failed or unavailable `stat`, or a successful run emits no priority line. Terminal and redirected output normally receive no such line.

With systemd's default `SyslogLevelPrefix=yes`, the prefix gives the line error priority, making failed scheduled cleanups visible with `journalctl --user -t linux-cleaner -p err`.

## Desktop notification (`--notify`)

With [`--notify`](cli-reference.md) or `LINUX_CLEANER_NOTIFY=1`, a cleanup run sends one desktop notification through `notify-send` (package `libnotify`) once the result is saved. Its body is the result's first line plus the `Reclaimed:`, `Interrupted:` and `Retention failed: true` lines when present. It is marked critical when a target failed, the run hit an operation failure, inline retention failed, or it was interrupted. A cleanup that exits with an error before reporting sends one critical "Cleanup stopped with exit status N before finishing" notice instead. Dry-runs and read-only modes send nothing; without `notify-send` the run continues and prints one warning.

### Cleanup-due notice from scheduled previews (`LINUX_CLEANER_PREVIEW_NOTIFY`)

To keep deletion manual and still get a desktop prompt, set the env-only `LINUX_CLEANER_PREVIEW_NOTIFY=1` for the monitor timer. A cleanup dry run (text or JSON) whose cleanup would run (JSON `would_skip` null) then sends one normal-urgency notification, `Cleanup would reclaim <size>` with a `Preview: cleaner --dry-run; apply: cleaner --clean` line. Threshold, `--min-interval`, met `--free-goal`, and nothing-to-clean skips send nothing, so `LINUX_CLEANER_MIN_RECLAIM` sets when it fires. Exit status and stdout stay the same; without `notify-send` it prints one warning. `--notify` and `LINUX_CLEANER_NOTIFY` remain dry-run no-ops, so an exported `LINUX_CLEANER_NOTIFY` never notifies on manual previews.

```sh
# ~/.config/linux-cleaner/monitor.env (read by linux-cleaner-monitor.service)
LINUX_CLEANER_PREVIEW_NOTIFY=1
LINUX_CLEANER_MIN_RECLAIM=2G
```

## Prometheus textfile metrics (`LINUX_CLEANER_METRICS_FILE`)

When `LINUX_CLEANER_METRICS_FILE` is set to a literal absolute file path without line feeds, every non-dry-run cleanup atomically writes a Prometheus `node_exporter` textfile alongside `last-report.txt`:

```sh
# Point node_exporter at the directory with:
#   node_exporter --collector.textfile.directory=/var/lib/node_exporter/textfile_collector
LINUX_CLEANER_METRICS_FILE=/var/lib/node_exporter/textfile_collector/linux_cleaner.prom cleaner --clean --force
```

A provisional report leaves the metrics from the previous run in place. If the cleaner receives `SIGKILL` during retention, it never exports metrics for that run.

The file emits `# HELP` and `# TYPE` lines for ten gauge families. The run counts and reclaimed bytes come from the same `Result:` (or `Target result:` on metadata-compaction-incomplete runs) and `Accounted bytes:` values saved in `last-report.txt` (`0` on nothing-to-clean, `--min-reclaim`, `--max-reclaim`, and `--min-free` skips):

- `linux_cleaner_last_run_timestamp_seconds`: Unix timestamp of the cleanup exit.
- `linux_cleaner_last_run_success`: `1` on a clean run, or `0` when any target or inline retention failed (`OPERATION_FAILED`), the cleanup was interrupted by a signal, or the cleanup exited non-zero after acquiring the mutation lock and before saving its report (with zero target and byte counts). Failures before acquiring the mutation lock on the cleanup path (for example invalid options, a missing or invalid configuration file, invalid `--only-path` / `--exclude-path`, lock contention, or non-cleanup modes such as `--restore` and `--purge-sessions`) exit without touching the file, so the previous values stay; alert on the age of `linux_cleaner_last_run_timestamp_seconds` as well.
- `linux_cleaner_targets{result="cleaned|skipped|failed"}`: target counts from the result report.
- `linux_cleaner_reclaimed_bytes{kind="quarantined|permanent"}`: accounted bytes quarantined and permanently reclaimed.
- `linux_cleaner_last_run_duration_seconds`: elapsed seconds from the parsed `Result:` or `Target result:` `cleaned=N skipped=N failed=N elapsed=Ns` line, the same value as `--report --json` `elapsed_seconds`. Omitted when that line was not parsed, including an early exit before a result line, instead of reporting `0`.
- `linux_cleaner_last_success_timestamp_seconds`: Unix timestamp of the newest healthy record in `history.tsv` (the same record as `--report --history`'s `last_success`), which already includes this run, so a failed or interrupted run keeps the previous success time. Alert on its age to catch "no successful cleanup for two days" while runs keep failing. Omitted when the newest healthy record has no recorded time (`SAVED` is `-`; an older timed record is not used), when no healthy record exists, or when the history is missing, unreadable, or symlinked.
- `linux_cleaner_quarantine_bytes`: current `du -sb` size of `~/.cache/linux-cleaner/quarantine` after inline retention, including sessions from previous runs. Reports `0` when the directory is absent. If measurement fails, warns on stderr and omits the sample while still exporting the other gauges.
- `linux_cleaner_quarantine_sessions`: current number of immediate session directories under `~/.cache/linux-cleaner/quarantine` after inline retention, including sessions from previous runs. Reports `0` when the directory is absent; warns on stderr and omits the session-count samples on symlinked, non-directory, or unreadable bases.
- `linux_cleaner_quarantine_held_sessions`: subset of quarantine sessions currently protected by a `.hold` marker (`--hold-session`). Reports `0` when absent; warns on stderr and omits on symlinked, non-directory, or unreadable bases.
- `linux_cleaner_quarantine_corrupted_sessions`: number of quarantine sessions with one or more recoverability defects (matching `--list-sessions --json` `corrupted_count`, such as missing or malformed metadata, lost payload, or record-less payload directories) after inline retention. Reports `0` when absent; warns on stderr and omits on symlinked, non-directory, or unreadable bases.

A relative path, a path containing a line feed, a symlinked target or parent directory, or a write error prints a warning on stderr without failing the cleanup. `cleaner --doctor` checks the timer env's `LINUX_CLEANER_METRICS_FILE` and `monitor.env`'s `LINUX_CLEANER_PREVIEW_METRICS_FILE` against these rules without writing anything, and flags a path the run would refuse (`invalid metrics-file`, `invalid preview-metrics-file`, or `preview-metrics-file equals metrics-file`) so a skipped export shows before dashboards go stale. Unset or empty `LINUX_CLEANER_METRICS_FILE`, dry-runs, and read-only modes do not write this cleanup metrics file.

## Preview textfile metrics (`LINUX_CLEANER_PREVIEW_METRICS_FILE`)

Set this env-only variable (no CLI flag) to export a cleanup dry run's plan, in text or JSON mode, to a separate Prometheus textfile. For example, add it to a systemd monitor service's environment to feed the textfile collector from scheduled previews:

```sh
LINUX_CLEANER_PREVIEW_METRICS_FILE=/var/lib/node_exporter/textfile_collector/linux_cleaner_preview.prom cleaner --quiet --dry-run --json
```

The file contains HELP/TYPE lines and four gauges:

- `linux_cleaner_preview_timestamp_seconds`: Unix timestamp of the preview.
- `linux_cleaner_preview_reclaimable_bytes`: the planned total, matching JSON `total_reclaimable_bytes`, even when a threshold would skip cleanup.
- `linux_cleaner_preview_would_skip`: `1` when `--min-interval`, `--min-reclaim`, `--max-reclaim`, `--min-free`, nothing to clean, or a met `--free-goal` would skip cleanup; `0` otherwise, matching whether JSON `would_skip` is non-null.
- `linux_cleaner_preview_target_reclaimable_bytes{id="<id>",risk="<risk>"}`: the planned bytes of one selected target name, one sample per name in config order. A wildcard row that matches several paths is one series holding their sum. `id` is the JSON `targets[]` `id` of the name's first row and `risk` is that row's risk word. The samples sum to `linux_cleaner_preview_reclaimable_bytes`; a missing, clean or skipped target reports `0`, and targets hidden by `--risk` get no sample.

The path must be literal and absolute without line feeds, with an existing writable directory. The same path checks and atomic replacement as cleanup metrics apply; symlinked targets or parent directories are refused. Invalid paths and write errors warn on stderr without failing the dry run. A path equal to `LINUX_CLEANER_METRICS_FILE` warns and skips preview export, preserving cleanup metrics. Unset/empty writes nothing. Mutating cleanup, restore, purge, hold-session, release-session, list, report, check-config, init-config, init-env, and doctor modes ignore the variable. Dry runs still leave cleanup reports and cleanup metrics untouched.

## Operation log (`--log` / `LINUX_CLEANER_LOG`)

Operation logging is **opt-in and off by default**:

```sh
cleaner --clean --log                                      # logs to ~/.cache/linux-cleaner/operations.log
cleaner --clean --log ~/.cache/linux-cleaner/ops.jsonl --log-format json
LINUX_CLEANER_LOG=$HOME/.cache/linux-cleaner/ops.log cleaner --clean
```

- The log path supports `$HOME`, `~`, `$USER`, `$XDG_CACHE_HOME`, `$XDG_CONFIG_HOME`, `$XDG_DATA_HOME`, and `$XDG_STATE_HOME` placeholders (relative XDG values fall back to the spec default) and **must resolve strictly inside `$HOME`**. If the destination exists, it must be a regular file. An invalid destination, including a directory or FIFO, disables logging. `--doctor` reports `invalid log` for these `LINUX_CLEANER_LOG` values in scheduler env files.
- Single-generation size rotation (`--log-max-size SIZE` / `LINUX_CLEANER_LOG_MAX_SIZE`): when set to a positive byte limit, `log_operation` atomically moves the active regular non-symlink log file to `<log>.1` before appending once its byte size reaches `SIZE` (`0` disables rotation). Symlinked active or `.1` paths, non-regular files at `<log>.1`, and `.1` paths outside `$HOME` warn on stderr and skip rotation rather than replacing symlinks or clobbering unrelated files.
- Structured NDJSON format (`--log-format text|json` / `LINUX_CLEANER_LOG_FORMAT`): default `text` preserves the existing human-readable lines byte-for-byte. With `json`, each event is written as one compact, `json_escape`-d JSON object per line through the same `$HOME` confinement and `--log-max-size` rotation path. Every NDJSON line carries `timestamp` and `ts` (ISO-8601 local time), `mode` (`delete`, `quarantine`, `action`, `restore`, `purge`, `hold`, `release`, or `run`), `action` (the `action:*` identifier on `mode="action"`, otherwise `mode`), `outcome` (`success`, `failed`, `skipped`, `interrupted`, `conflict`, `missing`, or `null`), `target` (`NAME` or `null`), `id` (target slug via `target_name_slug_to`, or `null`), `path` (path or `null`), and `bytes` (accounted integer bytes on successful cleanup/action/purge, `null` otherwise), plus `risk`, `reason`, `session`, and `signal` when applicable.
- Records one line per real or root-skipped cleanup target (`mode=delete|quarantine|action`, including `outcome=skipped reason=requires-root`), per interrupted cleanup run (`mode=run outcome=interrupted signal=SIGINT|SIGTERM`), per restored target (`mode=restore`, outcome `success`/`failed`/`conflict`/`missing`), per purged session (`mode=purge`, outcome `success`/`failed`), or per held/released session (`mode=hold|release`, outcome `success`/`failed`), and never logs file contents or secrets:

```text
2026-01-01T12:00:00 mode=delete risk=safe target='NPM Cache' path='/home/you/.npm/_cacache' outcome=success
2026-01-08T09:00:00 mode=hold session='2026-01-01_12-00-00' outcome=success
2026-01-08T09:05:00 mode=release session='2026-01-01_12-00-00' outcome=success
2026-01-08T09:10:00 mode=purge session='2026-01-01_12-00-00' outcome=success
```

```json
{"timestamp":"2026-01-01T12:00:00","ts":"2026-01-01T12:00:00","mode":"delete","action":"delete","outcome":"success","risk":"safe","target":"NPM Cache","id":"npm_cache","path":"/home/you/.npm/_cacache","bytes":1048576}
{"timestamp":"2026-01-08T09:00:00","ts":"2026-01-08T09:00:00","mode":"hold","action":"hold","outcome":"success","target":null,"id":null,"path":null,"bytes":null,"session":"2026-01-01_12-00-00"}
{"timestamp":"2026-01-08T09:10:00","ts":"2026-01-08T09:10:00","mode":"purge","action":"purge","outcome":"success","target":null,"id":null,"path":null,"bytes":null,"session":"2026-01-01_12-00-00"}
```
