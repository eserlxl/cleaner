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

## [1.12.1] - 2027-01-01

### Fixed

- The shipped `C++ Build Dirs` and `C++ CMake Build Dirs` rows no longer stop the whole run with `overlapping cleanup rows` when one matches a directory inside the other's match (a `build` below `cmake-build-debug`): across `filter:cxx_build` rows of the same risk the outer build directory now owns the tree, and an active outer build keeps its idle inner ones. Regression in 1.12.0.
- The dry-run `Next:` command no longer deletes without asking when `LINUX_CLEANER_FORCE` is on in the previewed `--env-file`, as in the daily timer's profile, or in the environment: it then ends with `--interactive`, which asks before each target. Regression in 1.12.0.
- Absolute patterns in `--exclude`, `--exclude-from` and `exclude:` now also protect files when a parent directory in the pattern is a symlink (for example `/home` or `~/.cache` on another disk). Such files were deleted although excluded.
- `CHECK_PROCESSES` names longer than 15 bytes that contain spaces or other characters without a regex meaning (`Isolated Web Content`) are now compared on the part the kernel keeps, like plain names. The running program was taken as not running and its files were cleaned.
- A cleanup whose inline retention (`--trash-max-size`) purged its own new quarantine session no longer prints an `Undo:` command for it; a warning says that the files cannot be restored. Regression in 1.12.0.
- Age-filtered permanent cleanup no longer removes empty directories younger than the age limit; it removes old empty directories and those it emptied itself.

## [1.12.0] - 2026-12-09

### Added

- `--doctor` now checks the timer env's `LINUX_CLEANER_METRICS_FILE` and `monitor.env`'s `LINUX_CLEANER_PREVIEW_METRICS_FILE` against the metrics writer's path rules without writing anything (absolute, no line feed or trailing slash, not a symlink or directory, an existing writable non-symlinked parent, clear of reserved cleaner state) and adds `invalid metrics-file`, `invalid preview-metrics-file`, or `preview-metrics-file equals metrics-file` (both keys in `monitor.env` naming one file) to the daily timer plan or monitor env problems, so a scheduled run that would skip its metrics export with only a journal warning now shows a `WARN` that fails `--strict`; a timer env with a nonexistent metrics directory, which `--doctor --strict` used to pass, now fails it.
- `--doctor` now prints a `run history` line right after `last cleanup` (`N run(s), last success SAVED|none`, counted like `--report --history`, or `none recorded`) and `--doctor --json` adds a `run_history` object (`status` `ok`/`none_recorded`/`unavailable`/`warn`, nullable `runs` and `last_success`) after `last_cleanup`; a symlinked, non-regular or unreadable `history.tsv`, or a state directory the cleanup cannot make writable, now prints a `WARN` that fails `--strict` instead of the cleanup only warning on stderr, while a state path the `last cleanup` line already reported reads `unavailable` without a second warning.
- `--doctor` now shows the timer env's `LINUX_CLEANER_TRASH_FREE_GOAL` on the daily timer plan line (`trash-free-goal=SIZE` after `keep-latest=`) and as `daily_timer_plan.trash_free_goal` in `--json` (`null` when unset), so a timer bounded only by free space no longer reads `keep-days=none` with no visible bound.
- `cleaner --init-env --trash-free-goal SIZE` now writes `LINUX_CLEANER_TRASH_FREE_GOAL=SIZE` into the new timer env file (validated before anything is created), and `--doctor` counts a valid non-zero `LINUX_CLEANER_TRASH_FREE_GOAL` in the timer env as a quarantine retention bound, so a daily timer bounded only by free space no longer draws the unbounded-quarantine warning; the warning now names the key, and an invalid value or one combined with `LINUX_CLEANER_ONLY_PATH` is reported as a daily timer plan (or monitor env) problem.
- `cleaner --init-env --free-goal SIZE` now writes `LINUX_CLEANER_FREE_GOAL=SIZE` into the new timer env file (uncommenting the template example, validated before anything is created), so the daily timer's free-space goal no longer has to be hand-edited; `--min-free-path` stays refused with `--init-env`.
- `--trash-free-goal SIZE` (env `LINUX_CLEANER_TRASH_FREE_GOAL`; `0` disables) purges the oldest older quarantine sessions after cleaning until the quarantine filesystem has an estimated `SIZE` free, so a `--trash` timer can keep sessions until the disk actually gets tight; it runs after the other retention options, never counts or purges the session the run just created, skips held sessions, purges nothing when the goal is met, fails retention (`Retention failed: true`) with nothing purged on an unreadable `df`, shows in the dry-run retention preview and the `Next:` line, and is refused with `--only-path`, `--init-env` and non-cleanup modes.
- `--report --history --check-health SECONDS` exits `0` when the newest healthy run in `history.tsv` is at most `SECONDS` old, even if later runs failed, and `1` with one `Unhealthy:` line otherwise; the printed history is unchanged. Plain `--report --check-health` still judges only the last report.
- Cleanup metrics (`LINUX_CLEANER_METRICS_FILE`) now include `linux_cleaner_last_success_timestamp_seconds`, the time of the newest healthy `history.tsv` record, so a textfile-collector alert can fire on "no successful cleanup for two days" while runs keep failing; it is omitted when the newest healthy record has no recorded time (an older timed record is not used), when no healthy record exists, or when the history is missing, unreadable or symlinked.
- `--report --history` now ends with a `Summary: runs=N unhealthy=M quarantined_bytes=X permanent_bytes=Y last_success=<saved|->` line, and its JSON gains `"summary":{"runs":N,"unhealthy_runs":M,"quarantined_bytes":X|null,"permanent_bytes":Y|null,"last_success":"..."|null}`, so the kept runs' reclaimed bytes, how many went wrong (interrupted, incomplete, retention_failed, unknown or failed>0) and the newest healthy run no longer have to be added up by hand; malformed records stay excluded, `-` byte counters are left out of the sums, and a sum that could pass 2^63-1 prints `-` / `null` instead of wrapping.
- `--purge-sessions free-goal:SIZE` purges only as many of the oldest unheld quarantine sessions as needed to leave `SIZE` free on the quarantine filesystem (free space read once with `df`, apparent session sizes estimating the freed space), so an emergency purge no longer needs a guessed `older-than:` or `max-size:` value; a goal already met selects nothing, held sessions are skipped and never counted, a shortfall selects every unheld session with a note, an unreadable `df` exits 1 with nothing purged, and `--dry-run`, `--json` previews, confirmation and `--force` work as for `max-size:`.
- `--free-goal SIZE` (env `LINUX_CLEANER_FREE_GOAL`) stops a cleanup between targets once the selected filesystem (default `HOME`, or `--min-free-path`) has at least `SIZE` free, so a timer run reclaims just enough instead of dropping every warm cache: the remaining targets count as skipped and are saved as `Not attempted target:` records with `Stopped early: --free-goal SIZE reached; N targets not attempted` (never `Budget stopped: true`, so the `--max-duration` resume order is unchanged); it never interrupts a target, warns once and is ignored when `df` cannot be read, and `--min-free-path` now accepts `--free-goal` in place of `--min-free`.
- `--list-sessions --only PATTERN` (or `--only-exact PATH`, text or `--json`) lists only the quarantine sessions and target lines whose recorded original path matches by the same rule `--restore` uses, with a `Restore: cleaner --restore TIMESTAMP --only PATTERN` hint after each session, so finding which session holds a file takes one read-only command; no match prints `No quarantine session holds a target matching ...` and exits 0, and a selector without `--restore` or `--list-sessions` is still refused.
- A `--max-duration` budget stop now saves one `Not attempted target: NAME` record per unattempted target (`not_attempted_targets` in `--report --json`), and the next cleanup run with an active budget attempts those targets first (printing `Resuming N targets the last --max-duration stop left unattempted.`), so a daily budget no longer starves the same tail targets; runs without a budget, or after a report without `Budget stopped: true`, keep config order.
- A text cleanup dry run with `--trash-keep-days`, `--trash-max-size` or `--trash-keep-latest` now prints a `Retention preview (a cleanup run would purge after cleaning):` section listing, read-only and without the lock, the sessions each inline retention selector would purge now (held sessions marked as skipped, as `--purge-sessions SELECTOR --dry-run` does), so the one permanent step of a quarantine run is no longer hidden from its preview; `--quiet`, `--json` and `--min-interval`-skipped previews print no such section, and the exit status is unchanged.
- `LINUX_CLEANER_PREVIEW_METRICS_FILE` also writes `linux_cleaner_preview_target_reclaimable_bytes{id="...",risk="..."}`, one sample per selected target name (wildcard matches summed into one series) labelled with the JSON preview's `id`; the samples sum to `linux_cleaner_preview_reclaimable_bytes`.
- `--doctor` prints the quarantine's total size on a new `INFO: quarantine size: <human> (<bytes> bytes)` line after the session count (a `WARN` that fails `--strict` when `du` cannot measure it), and `--doctor --json` adds `quarantine.total_bytes`, the same staging-excluded total as the `linux_cleaner_quarantine_bytes` metric (`null` when the session count is `null`).
- Env-only `LINUX_CLEANER_PREVIEW_NOTIFY=1` makes a cleanup dry run (text or JSON, such as the monitor timer's) send one desktop notification, `Cleanup would reclaim <size>` with a `Preview: cleaner --dry-run; apply: cleaner --clean` line, when a cleanup would run; skips (`--min-reclaim` and the other thresholds) send nothing, exit status and stdout are unchanged, and `--notify`/`LINUX_CLEANER_NOTIFY` stay no-ops on dry runs.
- `--purge-sessions SELECTOR --force --json` now prints one JSON result on stdout naming each purged session with its `bytes`, the `failed` and `held_skipped` timestamps, their counts and `reclaimed_bytes`, with every human line on stderr; it requires `--json` and `-f/--force` on the command line and no `--dry-run`, so an inherited `LINUX_CLEANER_FORCE` or `LINUX_CLEANER_JSON` alone and `--dry-run --force` stay refused, inline retention never emits it, and a failed purge still prints its result and exits 1.
- Every cleanup run that saves a final report now appends one counters-only record (timestamp, result kind, cleaned/skipped/failed counts, elapsed seconds, quarantined and permanent bytes; never a target name or path) to `${XDG_STATE_HOME:-$HOME/.local/state}/linux-cleaner/history.tsv`, keeping the newest 100 runs, and the new `--report --history` flag prints them oldest first, or as `{"runs":[...]}` with `--json`, so a daily timer's reclaim over weeks and a run that failed, was interrupted or skipped for days stay visible.
- `--report --json` and `--json` cleanup results add a nullable `free_goal_stopped` boolean after `fail_fast_stopped` (`true` after a `--free-goal` stop, otherwise `null`), and `--doctor --json` adds `last_cleanup.free_goal_stopped` (`true`/`false`), so automation can tell a goal stop from a full run.
- A cleanup dry run with `--free-goal` (or `LINUX_CLEANER_FREE_GOAL`, such as the monitor timer's) whose goal is already met now reports JSON `would_skip` `"free_goal_reached"` and prints `Free space FREE is at or above --free-goal SIZE: a cleanup run would stop before its first target.`, so `--exit-code` exits `0`, the preview gauge records `linux_cleaner_preview_would_skip 1` and `LINUX_CLEANER_PREVIEW_NOTIFY` sends no "cleanup would reclaim" notification for a run that would clean nothing; an unmet goal, an unreadable value or an earlier gate leaves the preview unchanged.

### Changed

- File-by-file quarantine (an age filter or exclusions) no longer prunes empty source directories, so an empty sibling that held no payload survives and a restore puts files back into the same tree. Permanent cleanup still prunes emptied directories.
- `--dry-run --json` now escapes strings in the preview process, avoiding eight subshells per target.
- Recursive wildcard rows that share a directory prefix now sort and cache only paths whose final name matches a selected row. This reduces memory use on trees with many unrelated directories, including the default `/opt` scan.
- Unprivileged same-filesystem quarantine, restore, pre-restore backup, and rollback payload moves now rename directly with GNU `mv --no-copy` on filesystems allow-listed for `RENAME_NOREPLACE` instead of starting Python 3 for every file, avoiding per-file interpreter startup overhead on large aged cleanups. Cross-filesystem (`EXDEV`), privileged, and unlisted-filesystem moves still use the Python 3 mover.
- `--show-matches` now works with `--dry-run --json`: each target the text listing would expand carries a `matches` array of the same eligible paths (JSON-escaped, invalid UTF-8 as U+FFFD), other targets carry no `matches` key, so a monitor can audit a timer's deletion set without parsing text; mutating `--clean`/`--force` runs still refuse `--show-matches`.

### Fixed

- An unprivileged restore of an interrupted file-by-file (`pending-aged`) row whose original root exists but is read-only (for example `0555`) no longer aborts the whole target up front: each leaf is checked against its nearest existing parent, as `--list-sessions` and `--restore --dry-run` already reported, while a missing root and privileged rows keep the up-front check.
- A stray regular file named exactly `.aged-manifest.` in a quarantine session is now counted as unrecorded payload (the session reports unhealthy and retirement is refused) and survives restore with and without Python 3, instead of being treated as a sidecar and deleted by the no-Python retirement fallback.
- Bash completion of file-taking options (`-c`/`--config`, `--env-file`, `--exclude-from`, `--only-path`, `--exclude-path`, `--min-free-path`, `--log`) now completes paths holding an unquoted `=` or `@` (`cleaner -c a=b<TAB>`, `cleaner -c user@h<TAB>`), which bash splits into separate words like `:`, instead of offering nothing; quoted and backslash-escaped forms complete as before.
- `--purge-sessions free-goal:SIZE` and inline `--trash-free-goal` retention now treat a `df` free-space reading of 19 or more digits as a met goal and purge nothing, instead of letting shell arithmetic wrap it negative and purge sessions on a disk far above the goal.
- When the GNU userland preflight cannot create its probe directory (read-only `/tmp`, missing or unwritable `TMPDIR`), cleanup still refuses with exit 1 but now says it cannot create a temporary directory and to set `TMPDIR` to a writable directory, instead of asking for GNU coreutils; `--doctor` warns `check_gnu_userland: cannot create a temporary directory for the probe` in text and JSON.
- A mutating `--retry-failed` run that finds no failed target in the saved report still exits 1, and now rewrites `LINUX_CLEANER_METRICS_FILE` with `linux_cleaner_last_run_success 0`, a current timestamp and zero counts instead of leaving the previous run's success in place; a `--min-interval` cooldown skip still leaves the file untouched.
- `docs/cli-reference.md` now names the `free_goal_stopped` boolean in the `--report --json`, `--doctor` `last_cleanup` and `--json` key lists and says a `--free-goal` stop also fills `not_attempted_targets`; a test now pins both documented key lists to the emitted keys, in order.
- The docs and man page now name the run history (`history.tsv`) among the reserved state paths that metrics files and the operation log must avoid, and list `--trash-free-goal` with the inline retention that `--skip-actions` keeps and that runs after a `--free-goal` loop without counting toward it.
- The zsh and fish completion descriptions now match the `--help` text for every option: `--trash` warns that predefined actions still delete permanently (it claimed every file went to quarantine), fish `--check-health` describes the `--history` mode, and `--json` names the forced `--purge-sessions` result; a test now pins each description and each option's value arity against `--help`, also on hosts without zsh or fish.
- A cleanup whose inline retention purge (`--trash-keep-days`, `--trash-max-size`, `--trash-keep-latest`) failed now records `retention_failed` in `history.tsv` and `--report --history` instead of a healthy result kind such as `nothing_to_clean` or `completed`; a signal-interrupted run stays `interrupted`.
- A `full` or `aged` quarantine restore (privileged or not) that fails after creating missing destination parent directories now removes the empty directories it created—including components `_restore_mkdir_components` created before a conflict or `mkdir` failure—instead of leaving them behind as `0700` (root-owned under `sudo`) directories that a later successful retry found pre-existing and never chowned. Pre-existing ancestors and created directories that still hold data (a kept partial copy or a rolled-back backup) are left untouched, the failed attempt still runs no `chown`, and a successful retry recreates the parents and chowns them deepest-first after the payload.
- Permanent aged (`MIN_AGE_DAYS > 0`) and excluded (`--exclude`/`exclude:*`) targets (unprivileged or privileged) that vanish with clean ancestors before the post-confirmation recheck or between the cleanup loop's directory check and its inner identity recheck now skip cleanly with `[SKIP] <name>: skipped: target no longer exists.`, `skipped` incremented, `0` permanent bytes, and no `outcome=failed` or `outcome=success` operation-log entry (instead of failing privileged outer rechecks, mislabeling unprivileged outer rechecks as changed paths, or refusing inner filtered-directory rechecks with `failed=1`), while symlinked targets/ancestors, replaced inodes, and quarantine (`--trash`/`TRASH_POLICY=quarantine`) behavior remain unchanged.
- Privileged (`use_sudo=true`) quarantine restores of `full`, `aged`, `pending-full`, and legacy `pending-aged` records with missing destination parent directories now transfer ownership of every newly created `0700` parent directory deepest-first via `chown_created_dirs_deepest_first` after the restored payload is published and chowned—instead of leaving newly created parent directories `0700 root:root` and locking non-root owners out with `EACCES`—while leaving pre-existing ancestors untouched, skipping parent `chown` on failed restores, and keeping all ancestor-symlink swap guards intact.
- Permanent whole-target and single-file aged/excluded deletions that vanish with clean ancestors after the post-confirmation recheck—including unprivileged directories vanishing between `prepare_tree_removal`'s directory check and its identity check—now skip cleanly with `[SKIP] <name>: skipped: target no longer exists.`, `skipped` incremented, `0` permanent bytes, and no `outcome=success` operation-log entry (instead of misreporting `cleaned=1` with planned bytes logged or failing permission unlock), while symlinked targets/ancestors and replaced inodes still fail with exit `1`.
- Root-skipped `action:*` targets now log `mode=action` with their `action:*` identifier and `outcome=skipped reason=requires-root` in both text and NDJSON (`--log-format json`) operation logs, including under `--trash`, instead of `mode=delete` or `mode=quarantine`, while ordinary root-skipped targets continue logging `mode=delete` or `mode=quarantine` unchanged.
- Mutating `--clean`/`--force` runs with `--json` now emit the saved `cleaner --report --json` object on stdout when quarantine metadata compaction fails (including signal-time compaction failures on `SIGINT`/`SIGTERM`) while keeping provisional `started` and `retention pending` writes silent on stdout if the run exits before saving a final report, and inline retention after a compaction failure now writes `Result: incomplete (quarantine metadata; retention pending)` with a single `Target result:` line instead of prepending a duplicate `Target result:` line.
- Permanent aged and excluded directory cleanup now counts matched files in the cleanup loop's `find` and skips the target with `[SKIP] <name>: no queued files still match.`—preserving pre-existing empty subdirectories, crediting `0` permanent bytes, incrementing `skipped`, and emitting no `outcome=success` operation-log entry—whenever zero eligible files still match (for example when all matching files vanish or become newer after analysis), while still pruning empty directories and crediting bytes when one or more eligible files are deleted and still failing on `find` errors.
- `--fail-fast` now counts only remaining cleanable targets (excluding missing, already-clean, blocked, protected, and unsafe rows) in the `Stopped early: --fail-fast after <name>; <N> targets not attempted` report line, matching `--max-duration`.
- File-by-file (`aged` or excluded) quarantine now skips targets with `[SKIP] <name>: no queued files still match.`, credits `0` quarantined/deleted bytes, and emits no `outcome=success` operation-log entry whenever zero eligible files still match in the cleanup loop's `find` (for example when all matching files vanish or become newer after analysis), while still failing on `find` errors, hard-link refusals, or unretired pending staging.
- Prometheus cleanup metrics (`LINUX_CLEANER_METRICS_FILE`) now parse `Target result: cleaned=... skipped=... failed=... elapsed=...s` lines on quarantine-metadata compaction-incomplete runs (reporting the actual target counts and `linux_cleaner_last_run_duration_seconds` while keeping `linux_cleaner_last_run_success 0` and still omitting duration on early-abort incomplete reports without a `Target result:` line), and skip directories under `~/.cache/linux-cleaner/quarantine` whose basename contains a line feed so `linux_cleaner_quarantine_sessions`, `linux_cleaner_quarantine_held_sessions`, and `linux_cleaner_quarantine_corrupted_sessions` match `--list-sessions` and `--doctor`.
- Mount-point checks across cleanup, trash expiry, and pending quarantine restore (`check_tree_mounts`, `_mountinfo_paths_clean_local`, `_prune_pending_leaf_dirs`, and `_restore_pending_aged_publish_privileged`) now decode `/proc/self/mountinfo` field-5 escapes (`\040`, `\011`, `\012`, `\134`) literally instead of via `printf '%b'`, preventing octal digits `0`-`7` immediately following an escape (such as `/mnt/backup 1` or `/mnt/backup 0`) from being misdecoded or NUL-truncated, and the three pure-bash restore mountinfo parsers now locate the ` - ` separator from field index 7 onward and require at least two trailing fields to match the `awk` parsers.
- Without Python 3, pinned quarantine session retirement now reads unrecorded entries NUL-delimited (preserving newline-only filenames and exiting `2`), classifies late regular `.hold`, `.aged-manifest.?*`, and `quarantine.meta` arrivals blocking `rmdir` as unrecorded/blocked entries (exit `2`, restoring stashed metadata and leaving `exit 3` for empty-directory OS errors), and reports vanished or replaced session entries before `rmdir` as identity changes (exit `4`, restoring stashed files only while the pinned session descriptor still has a non-zero link count); pinned `stage_quarantine_mapping` (without Python 3) and `read_quarantine_metadata` now append, `sync -f` (closing descriptors 6/8/9 and re-verifying session identity), and `cat` through `/proc/self/fd/$_QUARANTINE_SESSION_FD/quarantine.meta` instead of unpinned pathnames.
- Restore session retirement without Python now stashes only the regular `quarantine.meta`, `.hold` and `.aged-manifest.*` entries seen at its emptiness check, refuses (keeping the session) when one of them is a symlink or non-regular file or appears later, and restores stashed files on failure; the Python retirement no longer reports a completed retirement as failed when a signal arrives after it; the fallback's signal path no longer aborts on an unbound variable; and direct-root (`EUID 0`) moves always use the Python mover's `O_NOFOLLOW` parent walk when Python 3 is available, pinned session or not.
- File-by-file (`aged`) quarantine now distinguishes pre-write metadata refusals from post-write sync failures in `stage-meta` / `stage_quarantine_mapping`—removing the newly created empty staging directory and `.aged-manifest.<rel>` sidecar when nothing was appended to `quarantine.meta`, while preserving them alongside the appended row on post-write sync failures—and retires empty aged staging directories while dropping `pending-aged` mappings (and unlinking their sidecars at compaction) whenever zero files moved without a mover invocation (such as pre-move hard-link refusals, root/ancestor refusals, or post-staging age refreshes, which now skip cleanly; post-move pin mismatches in the privileged shell fallback now exit `14` instead of `10` so move verification failures remain under `|manual` inspection).
- Mount boundary and privileged pending-restore writability checks now accept valid 9-field empty-source `/proc/self/mountinfo` entries (common in containers, Flatpak, bubblewrap, and user namespaces) by locating the ` - ` separator at field index `>= 7` and requiring at least two fields after it, while continuing to fail closed on empty, truncated, separator-less, or non-absolute mountinfo lines.
- Receiving `SIGINT` or `SIGTERM` mid-cleanup now masks further `INT`/`TERM` signals and compacts all settled earlier quarantine row transitions before unpinning the session—preserving `|manual` on previously failed targets (blocking auto-restore of tampered staging), promoting completed moves (including cross-filesystem moves and retiring promoted `.aged-manifest.*` sidecars), and removing dropped rows—while keeping any interrupted in-flight target unmarked `pending-*` for verified auto-recovery and reporting `Result: incomplete (quarantine metadata)` if signal-time compaction fails.
- Pending quarantine restore (`pending-full` and legacy `pending-aged`) now defers creating missing destination parent directories until post-claim verification succeeds, checking free space against the nearest existing destination ancestor before creating directories and pruning any newly created empty parent directories if parent creation, publication, or post-publish validation fails. Previously, missing destination parent directories were created eagerly before disk-space, pending-state, and claimed-identity checks and were left behind as empty `0700` directories on failure or refusal.
- Interrupted file-by-file (`pending-aged`) quarantine rows now durably write and fsync each eligible leaf's relative path and pre-move identity to a private `.aged-manifest.<rel>` sidecar in the pinned session (authenticated by `<root_id>/<sha256>/manifest` in field 7 of `quarantine.meta`, keeping row lengths bounded) before creating staging and starting aged moves, and `pending_restore_state`, session audit (`--list-sessions`/`--doctor`), restore preview, purge, and `--restore` treat regular `.aged-manifest.*` sidecars as metadata (retiring them only together with their row) and process non-manual `pending-aged` rows leaf by leaf even while the original directory still exists: `--restore` allocates at most one temporary `.pending-claim.<hex>` directory and `|manual` claim row per target (referencing the original path, ownership, and sidecar digest, with zero per-leaf `quarantine.meta` reads/rewrites and batched privileged checks), moving each verified staged leaf whose original leaf path is absent into the claim directory at its relative path, re-verifying it, and publishing with expected source `(st_dev, st_ino)`, retiring claim, staging, both rows (in one metadata write), and sidecar once empty; a missing or mismatching sidecar, an unresolved claim directory/row, or any ambiguous leaf (existing original path, mismatched or unrecorded identity, special file type, or unsafe intermediate path) keeps remaining entries and rows for manual inspection with exit `1` (including with `--backup-conflicts`), and `pending-aged|...|manual` rows remain untouched.
- File-by-file (`aged`) quarantine now records each moved leaf's relative name and identity (verifying pre- and post-move consistency across same-filesystem renames and cross-filesystem `EXDEV` copies) and verifies the staging root identity and every staged non-directory leaf before privileged `chown` and again before promoting `pending-aged` to `aged` (normalizing only `S_ISUID`/`S_ISGID` bits after privileged `chown`). On any rename, swap, missing leaf, or extra leaf in staging, cleanup refuses `chown` and promotion, fails the target with the `pending-aged|...|manual` row retained, and prevents `--restore` from writing a renamed or unverified leaf.
- Pending quarantine restore now claims each staged `pending-full` or `pending-aged` leaf under a durably recorded temporary `.pending-claim.*` name in the pinned session (`quarantine.meta` `|manual` row), re-verifies the claimed object's identity (and aged leaf fingerprint) against the pending record, and checks the expected source `(st_dev, st_ino)` before publishing it to the recorded original path. If the staged leaf is swapped for another file after the pre-move check, publication stops, the claimed entry is rolled back without replacement when the staged name is vacant (otherwise kept intact alongside its recorded `|manual` claim row), both files survive, the pending mapping is retained, and `--restore` exits `1`.
- Quarantine and restore now pin the physical quarantine base directory and open the session entry once with `O_DIRECTORY|O_NOFOLLOW` (without following leaf symlinks during `--restore` selection), verifying the pinned `(st_dev, st_ino)` across staging, `sudo` and direct-root moves, chown, and metadata compaction steps (unprivileged same-filesystem moves keep the plain no-replace `mv` rename, which crosses no privilege boundary; see docs/threat-model.md). Staging (`stage_quarantine_mapping`) and metadata replacement (`_rename_only_replace` with Python 3) operate on the pinned base and session descriptors, and full-restore session retirement removes only `quarantine.meta` and `.hold` via the pinned session descriptor before retiring the session via `unlinkat(AT_REMOVEDIR)` / `rmdir` (never `rm -rf`), restoring `quarantine.meta` (and `.hold`) and leaving the base entry intact whenever a late file prevents removal or the session identity changed.
- Payload transfers (quarantine, restore, pre-restore backup, rollback, and privileged aged moves) now run under an unprivileged supervisor process that retains the `cleaner.lock` descriptor until the transfer child exits while closing fd 9 in `mv`, `python3`, `sudo`, desktop helpers, and actions (and closing the `--json` result pipe in both). Killing the main cleaner mid-transfer keeps `cleaner.lock` held until the active transfer finishes, blocking concurrent `--purge-sessions --force` from deleting a staged copy and recovery mapping before a surviving mover unlinks the source.
- Cross-filesystem (`EXDEV`) quarantine, restore, pre-restore backup, and rollback payload moves now `fsync` copied regular files, staged directories, and nested staging ancestors through pinned `O_NOFOLLOW` descriptors before no-replace publication (or flush the staging filesystem with `sync -f` in the no-Python shell fallback), then sync the destination parent directory before unlinking the source. A pre-publish sync failure removes staging and leaves the source intact; a post-publish sync failure retains both copies and the pending recovery mapping.
- Quarantine, restore, pre-restore backup, and rollback payload moves now publish with a kernel no-replace rename (`renameat2` with `RENAME_NOREPLACE`) and fail closed wherever safe no-replace publication is unavailable (checking Python 3 or GNU `mv --no-copy` prerequisites before staging a quarantine mapping so legacy hosts leave no pending row, dropping unused pre-publish quarantine mappings after re-verifying real-directory ancestors inside the privileged cleanup step rather than leaving `pending-*|manual` rows, and restricting GNU `mv --no-copy` same-filesystem moves and the no-Python shell fallback by filesystem magic number via `stat -f -c %t` to `ext2/ext3/ext4`, `btrfs`, `xfs`, `tmpfs`, `f2fs`, `bcachefs`, and `overlayfs` — noting that a seccomp profile blocking `renameat2` cannot be detected on either `mv --no-copy` path without Python 3, and allowing `EUID 0` cross-filesystem fallback only when source, staging, and destination ancestors up to `/` are root-owned and not group- or other-writable). On cross-filesystem moves (`EXDEV`), the Python 3 mover walks source, destination, and staging parents from `/` with `O_NOFOLLOW`, pins an exclusively created private (`0700`) `.cleaner-stage.*` directory (in `~/.cache/linux-cleaner/quarantine/` beside sessions for quarantine moves, or in the destination's parent for restore/backup/rollback moves) by file descriptor for `cp -axT --sparse=auto`, no-replace publication (blocking/deferring `SIGINT`/`SIGTERM` across publish), and fd-relative staging cleanup (checking `(st_dev, st_ino)` before removing the staging name), then verifies and removes the source through its pinned parent descriptor so a rival destination created after `EXDEV` survives intact while the source and recovery mapping are retained. Leftover `.cleaner-stage.*` directories in the quarantine root are excluded from session inventory, `du`/metrics, restore, and purge and are reported once to inspect and remove by hand. Completed `full` restore now checks mount boundaries on the quarantined source before moving, and failed `aged` restores verify exact byte or symlink-target equality before removing a published destination copy.
- Restore, restore preview, and the session integrity audit now reject duplicate or overlapping staging root claims across all active quarantine metadata records, regardless of record type. Previously, only roots shared with a `pending-*` row were flagged, and completed restore reconciliation matched by staging path instead of per record, so restoring one colliding completed row could move the sole payload and silently retire both mappings.
- On a failed completed `full` restore that leaves both the quarantine source and destination, `cleaner` now verifies that the destination and every entry beneath it match the source in entry type, symlink target, and exact regular-file bytes (failing closed on missing, differing, special, unreadable, mount-bearing, or symlinked paths) before removing the partial destination copy. Otherwise it retains both trees, any pre-restore backup, and the recovery mapping so a recreated filename in quarantine can no longer delete the only copy of its previous contents.
- Restore, restore preview, and the session integrity audit now reject quarantine records with surplus `|`-separated fields before probing destinations (more than five separators on completed records, including a trailing separator creating an empty seventh field, or more than six on `pending-full`/`pending-aged` rows unless a seventh separator introduces an exact `manual` eighth field). A legacy original path containing `|` can no longer supply valid-looking privilege or ownership fields to restore to a truncated path.
- Quarantine metadata rewrites (selective restore reconciliation, aged restore checkpoints, and cleanup compaction) now publish with a rename-only replacement (`mv --no-copy -fT`, falling back to Python 3 `os.replace` on GNU coreutils older than 9.2) instead of allowing cross-filesystem copy fallback. On `EXDEV`, the command exits with failure, removes its temporary file, and leaves the existing `quarantine.meta` and unselected sibling payloads intact.
- Quarantine syncs each target's recovery mapping before moving files. After an interruption, restore checks the staged payload's identity and confirms the original path is absent. A staging collision or damaged mapping requires manual inspection. Selective restore preserves later mappings across slow reads. Purge stops on an incomplete session inventory or a failed mount recheck.
- With `--lock-wait 0`, selecting only permanent cleanup targets works without `flock` or Python when retention is off, while Python 3 still takes the lock before `--only-path` narrowing whenever quarantine rows are configured. A signal after the final target finishes metadata compaction, reports that it arrived after all targets finished, and records the run as failed. Writable `TMOUT` is applied only to interactive confirmation prompts, and slow internal reads fail closed under a readonly `TMOUT`.
- `--list-sessions`, `--doctor`, and purge and restore previews no longer report a session awaiting its first metadata record as corrupted when `/proc/locks` omits the active cleaner's lock.
- The three `paccache` keep actions now prune the configured cache directory. Previously, they could delete packages from pacman's default cache while reporting bytes from the configured directory.
- Cleanup reports stay incomplete until inline quarantine retention finishes. A run killed during purge keeps its target counts or skip reason, fails `--report --check-health`, and publishes no success metrics.
- The tracked-file guard now ignores inherited `GIT_CEILING_DIRECTORIES`. A ceiling at the checkout root can no longer expose tracked files to cleanup. A broken nested repository also stays protected when Git discovers an enclosing checkout.
- `CHECK_PROCESSES` now matches literal tabs and other ASCII control bytes against Linux process names and command lines in `/proc`. A live match blocks cleanup, and an incomplete check preserves the guarded target.
- Cleanup now refuses the physical paths of protected system directories, including `/usr/bin` and `/usr/lib` when `/bin` and `/lib` point there.
- `--doctor` now checks the daily service's config for unbounded quarantine independently of a manual `--config`. Timer diagnostics also recognize systemd's `enabled-runtime` state for both cleanup and retention.
- `--doctor` now warns when the saved report or its state directory is a symlink, the report path holds a non-regular file, or a non-directory or inaccessible parent blocks report lookup. These warnings make `--doctor --strict` exit `1`.
- Bash, zsh and fish completions now skip quarantine session names containing a line feed.
- JSON inventories, previews, and reports now assign IDs in linear time when many target names share a slug.
- When `timeout` is available, `notify-send` and `systemctl --user is-enabled` now receive `SIGKILL` if they are still running one second after the five-second `SIGTERM` deadline. Cleanup keeps its original exit status.
- `--check-config --json` and `--doctor` now report `explicit` for paths supplied by `--config` or `LINUX_CLEANER_CONFIG`, even when the path matches a default config location.
- The prerequisite lists now identify `awk` and `sed` as runtime tools and document the additional tools for `make lint` and `make check`, including Git and Python 3 for the full suite.
- An installed `cleaner --init-env` now uses the timer template under the configured `DATADIR` and `PKGNAME`, including after a staged package is deployed.
- `--report --check-health` now rejects malformed `--min-reclaim`, `--max-reclaim`, and `--min-free` skip results, including missing or overflowing sizes and trailing text. `--doctor` flags these results as unrecognized.
- Quarantine now stores targets under their row index alone when adding the display name would exceed the filesystem's filename limit. Long names can be quarantined, listed and restored.
- Wildcard scans that fail partway now warn once per affected config row and identify it in the plan, JSON output, and saved cleanup report. Cleanup still checks and processes the matches it found. An empty plan after a failed scan reports `discovery_incomplete` and exits successfully.
- JSON output and JSON operation logs now preserve valid UTF-8 text and display each invalid byte in filenames and config values as the Unicode replacement character (U+FFFD).
- Size limits accept exact byte counts through `9223372036854775807` and reject larger values in every supported unit. Cross-filesystem moves and user-action free-space accounting preserve single-byte differences above `2^53` bytes.
- Cleanup and quarantine commands now warn once on stderr when a lock, quarantine, or report directory they use resolves outside the physical home directory. Cleanup and timer runs can still use a relocated cache or report directory. `--doctor` reports the location warning and `--doctor --strict` exits `1`.
- `--trash` cleanup now names each selected action that bypasses quarantine and its target on stderr before asking for confirmation, even with `--quiet`.
- `make install`, `make install-man`, and `make uninstall` validate literal command and package names before changing files, including under parallel Make. Quotes, spaces, and dollar signs in install directories are preserved.
- `--env-file`, manual timer previews and `--doctor` now read multiline values and backslash escapes in timer profiles. A setting written inside a quoted note can no longer raise the cleanup risk. `--init-env` replaces a requested multiline assignment in full.
- Mutating runs preserve existing lock-file contents and refuse a non-regular lock before cleanup. A FIFO at the operation log disables logging without delaying cleanup, and log rotation preserves special files at the backup path.
- Mutating runs now report the lock path and `flock` status and exit `1` on a lock acquisition error, even with `--skip-if-locked`.
- `--action-timeout` now stops stalled desktop Trash expiry. Cleanup records the failed target, and `--fail-fast` skips the remaining targets and inline retention.
- Cleanup and preview metrics, operation logs, and rotated logs now refuse paths that overlap the saved report, mutation lock, or quarantine tree. A misconfigured output can no longer replace the latest report or break lock contention.
- `--report --check-health`, `--doctor`, and `--min-interval` now use the saved result and age of a single report even when another cleanup replaces `last-report.txt` during the read.
- `--init-env` checks the effective value of every requested setting before publishing the timer profile. A template assignment such as `LINUX_CLEANER_TRASH = 0` now makes `--init-env --trash` fail before it can install a profile that deletes files permanently.
- The dry-run `Next:` command now reloads the supplied `--env-file` and keeps explicit confirmation and target-selection overrides. A profile that disables inherited force still requires confirmation on replay.
- Quarantine `latest`, `keep-latest`, and `max-size` use the session directory's creation time, with its modification time as a fallback. A daylight-saving clock rollback no longer makes retention purge a newer session first.
- With `DESTDIR` set, `make` and `install.sh` reject install directories containing a `..` component before writing or removing files.
- Desktop Trash expiry rechecks each entry's `.trashinfo` identity and deletion date before removal. A freshly re-trashed file keeps its payload and metadata when the desktop reuses its name during cleanup.
- Target discovery treats placeholder values as literal paths. A home directory name containing `$USER`, `*`, or `?` can no longer redirect cleanup to a sibling directory.
- Relative wildcards such as `build*` and wildcards whose literal directory prefix resolves to `/` now produce no cleanup targets, even when a file or directory with the exact spelling exists.
- A NUL byte in the main config or an included file now stops validation, inventory, preview, and cleanup before a truncated row can lose its quarantine policy.
- After confirmation, cleanup rechecks each ordinary target's identity, physical path and Git status. It skips a replacement or newly tracked content before deleting files, changing directory permissions or moving anything to quarantine.
- Quarantine inventory and restore preserve trailing whitespace in recorded paths. A filename ending in a space can be selected and restored without touching its unspaced sibling.
- Restore rejects records that use the session index (`quarantine.meta`), the hold marker (`.hold`), or a path beneath either as payload. Inventory counts each such record as a problem.
- File-by-file quarantine rechecks each file or symlink against the effective age limit before moving it, including under `sudo`. Refreshed files and replacement directories stay in place while other eligible files move.
- Cleanup now counts and runs equivalent rows for the same physical path once. Conflicting rows and nested targets stop the run before deletion, so duplicate bytes cannot open a reclaim gate and a permanent row cannot consume a target selected for quarantine.
- Cleanup now skips targets with an incomplete size scan. A readable sibling can no longer make a target with unreadable contents appear to fit under `--max-reclaim`.
- When the dry-run `sudo -n` probe fails, a sudo-required target with an incomplete size scan now appears as `[ROOT]` with size unavailable and contributes 0 B.
- Quarantine and restore preserve the owner and group of files with external hard links. Privileged whole-target moves refuse a tree containing a multiply linked file. Privileged file-by-file moves leave each such file in place and report failure.
- Recursive cleanup skips targets containing a mounted filesystem, including a same-device bind mount. This protects files and directory permissions during deletion, quarantine and Desktop Trash expiry. Purge reports the affected session and keeps its payload and metadata.
- Restore now preserves a destination created during a restore, backup, or rollback move. The record logs a conflict and keeps the quarantined payload for retry.
- Timer previews, `--env-file` and `--doctor` now preserve whitespace inside quoted environment values, matching systemd. Padded quoted risk, numeric and boolean values are no longer silently accepted after trimming.
- `filter:cxx_build` now preserves unrelated files alongside build kits. A child marker qualifies the parent for cleanup only when every immediate entry is a kit directory with its own marker.
- `--init-config` and `--init-env` now create each temporary file exclusively, preserving existing files, symlinks, and their targets beside the destination.
- When rolling the repository changelog, `release-notes.sh roll` now refuses a missing coverage matrix. If the matrix rename fails, it restores the changelog so the same version can be retried.
- `man cleaner` now shows the release date of the installed version (2026-11-30 for 1.11.0) instead of 2026-10-19, which every release since 1.6.0 carried because the release bump rewrote only the version in the `.TH` header; the release steps now bump the date with the version and the test suite fails when the two disagree.

## [1.11.0] - 2026-11-30

### Changed

- When run as root, or where `git` is not installed, a target that is itself a git repository (a `.git` directory with `HEAD`, a `gitdir:` file, a `.git` symlink, or a bare repository) is now skipped as `git-tracked check failed` instead of deleted, since its tracked files cannot be checked. Build directories inside a repository hold no `.git` of their own and are cleaned as before.
- The test suite is split into `tests/lib/harness.sh` and per-area files under `tests/cases/`; run it as before with `make check` or `bash test_cleaner.sh`. `make lint` now checks each test file on its own, so it no longer needs more than 18 GB of memory.

## [1.10.0] - 2026-11-29

### Added

- Config files now support the `include|PATH` directive to layer a user config over packaged defaults (such as `include|/etc/linux-cleaner/cleaner.conf`) while keeping custom `protect|PATH` rules and targets in `~/.config/linux-cleaner/cleaner.conf`. Includes expand placeholders, preserve `file:lineno:` error diagnostics, and fail closed on missing, unreadable, non-regular, glob-bearing, relative, cyclic, or over-depth (`>8`) files.
- Added `--overlay` for `--init-config` (`cleaner --init-config --overlay`) to create a minimal `include|<canonical-source>` user config at `${XDG_CONFIG_HOME:-$HOME/.config}/linux-cleaner/cleaner.conf` (mode `0644`, never overwriting, symlink-safe, and validated before writing) instead of duplicating every default target row.
- Added an optional eighth config field, `TRASH_POLICY`, whose only non-empty value `quarantine` always moves that row to a restorable quarantine session even without `--trash`, while empty or 5–7 field rows follow `--trash`. Any other value, or `quarantine` on an `action:*` row, fails validation (including `--check-config`) with a line-numbered error; mixed runs credit both `quarantined=` and `permanent=` bytes, text plans mark those rows `(quarantined: TRASH_POLICY)`, and `--dry-run --json` and `--list-targets --json` add per-target `"trash_policy"` (`"quarantine"` or `"inherit"`).
- Added user-level `action:flatpak_unused` (`flatpak uninstall --user --unused --assumeyes --noninteractive`) and a default `Flatpak Unused Runtimes` target (`$XDG_DATA_HOME/flatpak`) in `cleaner.conf`. It runs as the invoking user without `sudo`, credits the free-space delta, skips when `flatpak` is missing, blocks while `flatpak` is running, and requires `MIN_AGE_DAYS=0`.
- Added `--env-file FILE` to load `LINUX_CLEANER_*` settings from a systemd-style `KEY=value` file (such as `~/.config/linux-cleaner/env`) without shell sourcing. File values override ambient environment variables, CLI flags override the file, unknown keys warn, non-empty boolean values outside `0|false|FALSE|no|NO|1|true|TRUE|yes|YES` warn on stderr (`Warning: --env-file '<path>': ignoring invalid boolean value for '<KEY>'.`) instead of silently falling back to off, and `--init-env` refuses `--env-file`.
- Added `--init-env` to copy the shipped systemd timer template (`linux-cleaner.env.example`) atomically to `$HOME/.config/linux-cleaner/env` (mode `0644`, ignoring `XDG_CONFIG_HOME` to match systemd's `EnvironmentFile=-%h/.config/linux-cleaner/env`, refusing symlinks and overwrites, and needing no `cleaner.conf`). It accepts `-t`/`--trash` (enabling 30-day quarantine), `-r`/`--risk LEVEL` (normalized to `safe`, `medium`, or `danger`, warning above `safe` without `--trash` and noting for `danger` that `LINUX_CLEANER_YES_DANGER=1` must still be added by hand), `--min-reclaim`, `--max-reclaim` (refusing `--min-reclaim` above `--max-reclaim`), `--min-free`, `--min-interval`, `--min-age`, `--action-timeout`, `--max-duration`, `--no-sudo`, `--notify`, `--fail-fast`, `-q`/`--quiet`, `--debug`, `--skip-actions`, `--lock-wait`, `--skip-if-locked`, `--trash-keep-days` (replacing the 30-day default when combined with `--trash`), `--trash-max-size`, and `--trash-keep-latest`. Values are validated before writing, inherited `LINUX_CLEANER_*` environment variables never alter or fail the scaffold, and unsupported or conflicting flags (`--env-file`, `--yes-danger`, `--min-free-path`, `-c`/`--config`, `-e`/`--exclude`, `--log`, `--log-max-size`, `--json`, `--overlay`, filter flags, and other modes) are refused with exit `1`.
- `--json` (and `LINUX_CLEANER_JSON`) now works on mutating cleanup runs (`--clean` or `--force`), printing on stdout the same JSON object as `cleaner --report --json` for the saved report (including report-saving skip gates such as `--min-reclaim`, `--max-reclaim`, `--min-free`, nothing-to-clean, inline retention, or interruption) while routing all other human output to stderr. Exit codes are unchanged, `danger` targets without `--yes-danger` are skipped with a stderr note instead of prompting, runs that save no report print nothing on stdout, and `--interactive` and mutating `--restore`/`--purge-sessions` still reject `--json`.
- Added `--max-reclaim SIZE` (`LINUX_CLEANER_MAX_RECLAIM`) to skip cleanup when the planned reclaimable total exceeds `SIZE`. Previews print `Above --max-reclaim SIZE: a cleanup run would skip.`, emit `"would_skip": "skipped_above_max_reclaim"` in `--dry-run --json`, exit `0` under `--exit-code`, and replay `--max-reclaim` in `Next:`; cleanup runs save `Result: skipped above --max-reclaim SIZE` with zero accounted bytes while still running inline retention, and reject `--min-reclaim` values above `--max-reclaim`.
- Added `--max-duration SECONDS` (`LINUX_CLEANER_MAX_DURATION`) to stop starting new targets once the time budget elapses, count remaining cleanable targets as skipped (matching `N targets not attempted` and `Result: skipped=`), record `Budget stopped: true` (`budget_stopped` in `--report --json`), and exit `0` without starting a `--min-interval` cooldown.
- Added `--min-interval SECONDS` (`LINUX_CLEANER_MIN_INTERVAL`) to skip cleanup with exit `0` when `last-report.txt` records a successful completed cleanup less than `SECONDS` ago, checked under `cleaner.lock` before disk analysis. Failed, interrupted, incomplete, or skip-gate reports never suppress a run, `0` disables it, and `--dry-run --json` reports `"would_skip": "skipped_within_min_interval"`.
- Added `--skip-if-locked` (`LINUX_CLEANER_SKIP_IF_LOCKED`) for mutating locking runs (cleanup, non-preview `--restore` and `--purge-sessions`, `--hold-session`, and `--release-session`): if `cleaner.lock` is busy immediately or after `--lock-wait` expires, the run prints `Skipped: another linux-cleaner run holds the lock (<path>).` on stderr and exits `0` instead of `1`, leaving `last-report.txt`, metrics, logs, and notifications untouched; non-locking modes ignore it.
- Added `--retry-failed` (`LINUX_CLEANER_RETRY_FAILED`) for cleanup runs and `--list-targets` (including `--json`) to select only the exact target `NAME`s recorded as failed in `${XDG_STATE_HOME:-$HOME/.local/state}/linux-cleaner/last-report.txt` (`Failed target: <NAME>`, falling back to `Failed targets:` on legacy reports), replayed in dry-run `Next:` hints. Exits `1` when the report is missing, symlinked, unreadable, has no failed targets, names a target absent from the active config, or is combined with `--only-target`, `--only-target-exact`, or non-cleanup/non-inventory modes.
- Added `--no-sudo` (`LINUX_CLEANER_NO_SUDO`) to suppress all `sudo` probes, cached-credential escalation, and interactive `sudo -v` prompts across `--dry-run` (replayed in `Next:`), `--clean`/`--trash`, and `--restore`, skipping root-only targets and keeping root-only restore records while user-owned targets proceed. In `--dry-run --no-sudo`, root-requiring targets report `skipped` (`requires root`) with `0` bytes (staying out of `total_reclaimable_bytes`, `--exit-code` `2`, `--min-reclaim`, and `Next:`); in `--restore SESSION --dry-run --no-sudo`, unrestored privileged records report `requires root` (`"requires_root"`, plus top-level `"no_sudo": true` and `counts.requires_root` in `--json`).
- Added `--only-target-exact NAME` (`LINUX_CLEANER_ONLY_TARGET_EXACT`) and `--exclude-target-exact NAME` (`LINUX_CLEANER_EXCLUDE_TARGET_EXACT`) to match config target `NAME`s literally without comma splitting or substring hits (for example `NPM Cache` without `PNPM Store`), honoring last-flag-wins, CLI-over-env precedence, mode/pair exclusions, and dry-run `Next:` replay.
- Added `--exclude-from FILE` (`LINUX_CLEANER_EXCLUDE_FROM`) to load reusable literal exclusion glob patterns one per line (trimming horizontal whitespace, ignoring blank and `#`-comment lines, preserving commas, and normalizing trailing slashes) alongside `-e`/`--exclude` and per-target `exclude:` rules across `--dry-run`, `--clean`, `--trash`, and dry-run `Next:` replay, validating regular readable files pre-lock on cleanup runs.
- Added `--skip-actions` (`LINUX_CLEANER_SKIP_ACTIONS`) to exclude all `action:*` targets across `--list-targets`, `--dry-run` (omitting skipped actions from `hidden_by_risk` and replaying in `Next:`), and `--clean`/`--trash` without invoking action commands or root probes while keeping ordinary targets and inline quarantine retention active.
- Cleanable `--dry-run` `Next:` commands now also replay `--notify`, `--lock-wait` (including an explicit `--lock-wait 0`), and `--skip-if-locked` when set via CLI or environment.
- Added `--trash-max-size SIZE` (`LINUX_CLEANER_TRASH_MAX_SIZE`) and `--trash-keep-latest N` (`LINUX_CLEANER_TRASH_KEEP_LATEST`) inline quarantine retention controls, running after any `--trash-keep-days` pass (in `max-size:SIZE` then `keep-latest:N` order) on cleanups and skip-gate runs (`--min-reclaim`, `--max-reclaim`, `--min-free`, nothing-to-clean) unless `--fail-fast` stopped cleanup early. Both honor `.hold` markers while counting held sessions toward the budget/count, reject invalid values (`0` and non-ASCII counts for `--trash-keep-latest`), replay in dry-run `Next:`, and refuse `--only-path` and non-cleanup modes (except `--init-env`).
- Added `--backup-conflicts` for `--restore` to atomically move colliding non-symlink destinations (including `full` targets and `aged` colliding files or blocking non-directory paths, even with filenames ending in a newline) aside to `<path>.pre-restore-<session>` (`.1`, `.2`, ... when needed) while keeping symlink conflict refusals and dry-run/`--json` previews intact. On failure, it cleans partial copies when the quarantine source still holds every copied entry (including user-owned `0555` directories and leaf symlinks), rolls back moved root, intermediate-directory, and file backups without re-`chown`ing rolled-back root-owned files, prunes empty newly created directories, and logs `outcome=failed` on operational failures while keeping `outcome=conflict` for symlink/non-directory conflicts.
- Added `--log-format text|json` (`LINUX_CLEANER_LOG_FORMAT`) to write operation logs as one escaped NDJSON object per entry (carrying target name, id slug, path, and bytes; `text` remains the default) and `--log-max-size SIZE` (`LINUX_CLEANER_LOG_MAX_SIZE`, `0` disables) for single-generation `<log>.1` rotation before appending while preserving `$HOME` confinement and symlink refusal on both paths (rejecting missing or empty size arguments and quietly skipping size checks on unreadable `0200` append-only logs).
- Operation logging (`--log` / `LINUX_CLEANER_LOG`) now also records `mode=hold` and `mode=release` entries (`session='<name>' outcome=success|failed`) for `--hold-session` and `--release-session` in both text and JSON formats, and records the purged session's integer byte size (instead of `null`) in `--log-format json` `mode=purge` `outcome=success` entries.
- Added `--check-config --json` (`LINUX_CLEANER_JSON=1 --check-config`) to emit a lockless JSON validation and include-graph summary (`valid`, `status`, `config_file`, `source`, `targets_count`, `protect_count`, `include_files`, `searched`, `error`, `error_file`, `error_line`) across `ok`, `not_found`, `not_readable`, and `invalid` outcomes without stderr or ANSI escapes.
- Added `--doctor --json` (`LINUX_CLEANER_JSON=1 --doctor`) to emit a lockless JSON readiness report covering config validation, GNU userland checks, optional helpers (including `tools.timeout`), `sudo -n`, `systemd --user` timers, daily timer `EnvironmentFile` (including `daily_timer_plan.max_size`) and `monitor.env` diagnostics (`monitor_env.status` `"warn"`/`"conflict"`, `monitor_env.problems`), last cleanup status (including `budget_stopped` and `fail_fast_stopped`), quarantine summary (`quarantine.held_count`, `quarantine.corrupted_count`), `quarantine_retention.warn`, and warnings, preserving `--doctor` exit codes.
- Added `--restore SESSION --dry-run --json` (`LINUX_CLEANER_JSON=1 --restore SESSION --dry-run`) to emit lockless JSON restore previews (`session`, `session_mtime`, `held`, `selector`, `selector_mode`, `records`, `counts` for `would_restore`, `already_restored`, `missing`, `unknown_type`, `conflict`, and `invalid_record`, plus `problem_record_count`, `healthy`, and `unrecorded_entry_count`); mutating `--restore` still rejects `--json`. Human `--restore SESSION --dry-run` now also prints `date=<mtime>` and `held` in the session header and warns before `Dry-run: nothing restored.` when problem records or unrecorded payload entries are detected.
- Added `--purge-sessions SELECTOR --dry-run --json` (`LINUX_CLEANER_JSON=1 --purge-sessions SELECTOR --dry-run`) across `all`, `older-than:DAYS`, `max-size:SIZE`, `keep-latest:N`, `latest`, and named timestamps to emit lockless JSON retention previews (`selector`, `sessions` with `date`, `problem_record_count`, and `healthy`, `held_skipped`, `purge_count`, `held_skipped_count`, `total_reclaimable_bytes`, `total_reclaimable_human`, and `corrupted_count`), failing closed on held named/`latest` or metadata/size read errors while mutating purges still reject `--json`. Human purge previews and interactive confirmations now also display `date=<mtime>` and `corrupted` on each session header.
- Added additive per-target `"id"` slugs (locale-independent ASCII lowercasing, e.g. `"NPM Cache"` → `"npm_cache"`, with `_2`, `_3`, ... suffixes for duplicates) to `--list-targets --json` and `--dry-run --json`, parallel `"failed_target_ids"` to `--report --json`, and `"fail_fast_stopped"` (`true` or `null`, beside `"budget_stopped"`) to `--report --json` and mutating `--json` runs.
- `--list-sessions` and `--doctor` now run a read-only, lockless, non-`sudo` quarantine integrity audit detecting crash, truncation, and payload defects (unreadable, missing, or record-less `quarantine.meta` with payload present, invalid or unknown-type records, paths escaping or traversing symlinks, missing `full`/`aged` payloads, and unretirable `aged-restored` staging; ignoring valid already-restored `full` records, empty/absent `aged-restored` staging, empty sessions, and payload-only sessions while another run holds `cleaner.lock`). Corrupted sessions show `corrupted` and a `Corrupted:` warning in `--list-sessions` and purge confirmations, `problem_record_count`, `healthy`, and top-level `corrupted_count` in `--list-sessions --json`, and `WARN: quarantine: <K> corrupted session(s) detected (<path>)` (failing `--doctor --strict`) with `quarantine.corrupted_count` in `--doctor`. `--doctor` also reports held sessions (`INFO: quarantine: <N> session(s), <M> held (<path>)` and `quarantine.held_count`, without failing `--strict`).
- Exported additive Prometheus gauges `linux_cleaner_quarantine_sessions`, `linux_cleaner_quarantine_held_sessions`, and `linux_cleaner_quarantine_corrupted_sessions` in `LINUX_CLEANER_METRICS_FILE` (emitting `0` when quarantine is absent and omitting with a warning if the quarantine directory is symlinked, non-directory, or unreadable).
- Added `--strict` for `--doctor` to exit `1` (emitting `"ready": false` and `"exit_code": 1` under `--json`) whenever any diagnostic warning is present; refused without `--doctor` while default `--doctor` behavior is unchanged.
- Expanded `--doctor` checks across `~/.config/linux-cleaner/env` (when `linux-cleaner-clean.timer` is enabled), `~/.config/linux-cleaner/monitor.env`, and `last-report.txt` (all emitting `WARN` and failing `--strict`): catches unknown `LINUX_CLEANER_*` keys (`unknown key <KEY>`), invalid booleans (`invalid boolean <KEY>`), invalid settings (`min-reclaim`, `max-reclaim`, `min-free`, `min-free-path`, `min-age`, `action-timeout`, `lock-wait`, `log`, `log-max-size`, `trash-keep-days` ASCII digits, `trash-max-size`, `trash-keep-latest`, `only-path`, `exclude-path`, `exclude-from`, empty comma entries or combined exact/substring target filters), `retry-failed has no failed targets`, missing `timeout(1)` or `flock` for positive `LINUX_CLEANER_ACTION_TIMEOUT` / `LINUX_CLEANER_LOCK_WAIT` (clean timer only; `monitor.env` exempt), field-8 `quarantine` rows without a retention budget or retention timer (`quarantine retention`), and missing/unrecognized `Result:` lines or future modification times on `last-report.txt` (`"status": "warn"` in `--json`).
- `aur/aurgen.install.yaml` now includes a pre-remove message reminding users to disable `linux-cleaner-clean.timer`, `linux-cleaner-retention.timer`, and `linux-cleaner-monitor.timer` (`systemctl --user disable --now ...`) before package removal and run `systemctl --user daemon-reload` afterward.

### Changed

- A path where `..` follows a directory that does not exist (for example `$HOME/absent/../keep`) is now refused everywhere it is resolved — config targets, `--only-path`/`--exclude-path` and `--log` — as the kernel refuses it, instead of being collapsed by text. A `--log` path like that disables logging with a warning.
- The config field-count validation error now reads `expected 5-8 fields, found N` (was `expected 5-7 fields`) to reflect the optional eighth `TRASH_POLICY` field.
- Large multi-target runs and recursive wildcard configs are faster: shared `/**` wildcard rows (such as the five `/opt/**` rows in the default config) reuse a single directory scan per base prefix, config loading is cached across passes, and risk parsing, safe path expansion, whitespace trimming, and byte-size formatting (`B`/`KB`/`MB`/`GB`/`TB`) run in pure shell without spawning subshells or `awk`. Quarantine inspection and partial-restore reconciliation also use indexed lookups instead of quadratic metadata scans. Output is unchanged.
- `make check-package` now also syntax-checks `install.sh`, `release-notes.sh`, and `scripts/validate-runbook-examples.sh` alongside `cleaner.sh` and `completions/cleaner.bash`.

### Fixed

- Fixed data loss in the shipped `System Trash` target (`$HOME/.local/share/Trash`): previously `find -mtime +30` deleted files trashed today whenever their original mtime was over 30 days old and left `.trashinfo` files orphaned, breaking file-manager Restore. Replaced it with a built-in user-level `action:trash_expire` action (requiring `MIN_AGE_DAYS > 0`, no `sudo` or external binary) that expires entries strictly by FreeDesktop `.trashinfo` `DeletionDate`, unlocks user-owned read-only (`0555`) subdirectories inside expired non-symlink payloads before removal, deletes `files/<name>` (without following symlinks) before `info/<name>.trashinfo`, cleans orphaned expired `.trashinfo` files, leaves entries without a parseable `DeletionDate` or `.trashinfo` untouched, refuses symlinked or non-user-owned trash/`files`/`info` directories and unreadable `files/` consistently across `--dry-run` and `--clean`, skips non-user-owned `.trashinfo` files, and never deletes a `.trashinfo` file whose `files/` entry cannot be checked.
- `filter:cxx_build` no longer mistakes a directory of project checkouts for build output: a build marker one level down sitting beside `CMakeLists.txt` or `meson.build`, or any `.git` entry within two levels, is now treated as source so the shipped `/opt/**/build*` row cannot delete an idle `builds` folder of repositories.
- Hardened the git-tracked guard to isolate `git` from user/system/environment config and trace/redirect variables (`GIT_CONFIG_GLOBAL=/dev/null`, `GIT_CONFIG_NOSYSTEM=1`, `LC_ALL=C`, unsetting `GIT_CONFIG_COUNT`, `GIT_CONFIG_PARAMETERS`, `GIT_REDIRECT_STDERR`, `GIT_REDIRECT_STDOUT`, and `GIT_TRACE*`), accept only exact `true`/`false` output, ignore stderr warnings when checking for `fatal: not a git repository`, and fail closed (skipping the target with `git-tracked check failed`) on unexpected output, errors, or same-filesystem ancestor `.git` / bare-repository (`HEAD` + `objects`) markers (stopping at filesystem boundaries unless `GIT_DISCOVERY_ACROSS_FILESYSTEM` is truthy). Prevents deleting tracked files or bare repositories when `GIT_TRACE*` is set or git config/metadata is malformed or unreadable, without falsely refusing targets under stderr warnings or separate mounts below a dotfiles-repo `$HOME`. An ancestor `.git` counts only when git would treat it as a repository (a directory holding `HEAD`, a `gitdir:` file, or a symlink), so an empty `.git` directory another program creates under `/tmp` no longer refuses targets there.
- Targets that are git repository metadata (a `.git` directory or file, a path inside one, or a bare repository) are now skipped; previously `git ls-files` counted zero tracked files and let them through. `.git` entries and paths inside them are refused by name before any `sudo` probe, so this holds as root, without `git`, with a corrupt config, or when `.git` or its parent is unreadable.
- A `full` restore record whose original path ends in `/` no longer deletes an existing file at that path: previously the conflict check failed and partial-copy cleanup removed the file at the slash-stripped path (including through `sudo`). `--restore` now uses one slash-stripped path throughout and moves with `mv -T`.
- `--restore` now checks every ancestor directory above the recorded destination (using `sudo` for privileged records) and refuses with `Conflict detected` (`outcome=conflict`, `conflict` in `--dry-run` text and `--json`, keeping payload and record) when any ancestor is a symlink or non-directory, preventing post-quarantine parent symlinks from redirecting restored files outside the recorded tree. A payload-less `full` record is also no longer treated as already restored when the destination is a symlink or lies under a symlinked or non-directory ancestor.
- `--restore` now treats an `aged` record whose payload is a symlink or non-directory as `missing` (failing and keeping the record on real restore) instead of reporting it restorable and marking it `aged-restored` while restoring nothing.
- A privileged `aged` restore now assigns the recorded owner to recreated directories (deepest first, without following symlinks, after all files are in place) instead of leaving them `root:root` mode `0700`, which locked services out of restored caches.
- Unprivileged whole-target cross-filesystem (or cross-mount) quarantine moves now fail before invoking `mv` when the source holds a non-empty directory the user cannot write, leaving the source untouched instead of letting `mv` delete writable files before failing. Failed mid-copy cross-filesystem quarantine moves (both whole-target and file-by-file `aged`) also remove partial copies from the session (unlocking user-owned `0555` directories without following symlinks and unlinking copied leaf symlinks when the source is a symlink) so truncated files are never left for a later restore.
- Privileged (`sudo`) cleanup, quarantine, and restore operations now re-verify paths as root immediately before acting so a symlink swapped in mid-run cannot redirect them: cleanup targets must still resolve to their planned path (including root-only targets behind symlinked outside-`$HOME` parents or `..` hiding a root-only parent, while honoring `--exclude-path` and `--only-path`, reporting missing root-resolved targets as missing, keeping exact "no target remains" errors under `--skip-actions`/`--min-age`, and treating vanished privileged targets as a no-op); quarantine staging directories are created and verified one by one, moves use `mv -T`, failed mid-copy moves re-check the session before cleanup, and ownership returns via `chown -hR` / single-pass re-checked `chown -h`; privileged file-by-file quarantine and restore verify ancestors per file before every directory creation, conflict backup, move, cleanup, and rollback (failing closed on root probe errors and refusing `.` components in restore records), walking ancestor chains in one `sudo` call.
- Path canonicalization (both unprivileged and privileged) now fails closed whenever `..` follows a nonexistent component, an existing non-directory, or a dangling symlink (such as `$HOME/absent/../keep`, `$HOME/file/../keep`, or a symlink loop) instead of collapsing `..` lexically into a sibling, closing symlink-refusal, `--exclude-path`, and `--only-path` bypasses while genuinely missing tails still resolve. Unprivileged targets abort with `could not resolve target PATH`, blocked-ancestor targets skip with `could not resolve target path as root`, `protect|` rows fail closed, and affected `--log` paths disable logging with a warning without creating directories.
- The symlink refusal now checks past trailing `.` and `..` components (`link/.` and `link/..`), which previously bypassed the symlink check and were cleaned.
- Wildcard patterns whose literal prefix resolves to `/` (such as `/./*/build` or `/tmp/../*/build`) are now refused like `/*/build` instead of walking `/`, and relative wildcard config paths now warn and stay unexpanded instead of scanning relative to the current working directory.
- `CHECK_PROCESSES` now truncates plain process names longer than the kernel's 15-byte limit by bytes instead of characters (so multibyte names like `İndirici_servisi` are no longer treated as idle while running), matches names starting with `-` (such as `-bash`) as process names instead of `pgrep` options, and fails closed (`process check failed`, skipping the target) on non-ASCII tokens outside a UTF-8 `LC_CTYPE` locale or invalid/non-printable text (such as invalid UTF-8 or embedded tabs), exporting `LC_ALL` from `LC_CTYPE` for non-ASCII checks so an uninstalled sibling locale category no longer falls back to `C`.
- Mutating cleanup runs now atomically write a provisional `Result: incomplete (started <timestamp>)` report to `${XDG_STATE_HOME:-$HOME/.local/state}/linux-cleaner/last-report.txt` right before the cleanup pass (after confirmation, under `cleaner.lock`, without touching Prometheus metrics) and overwrite it on completion or `SIGINT`/`SIGTERM`, so crashes from `SIGKILL`, OOM, systemd timeout, or power loss no longer leave an older success report hiding the failure from `--report --check-health` (`Unhealthy: cleanup did not finish (killed or still running).`), `--report --json` (`"result":"incomplete"`), or `--doctor` (`WARN: last cleanup: ... incomplete ...`, failing `--doctor --strict`).
- Startup now rejects relative `HOME` values (not starting with `/`) with exit `1` before expanding targets or creating user files; the GNU userland preflight (`--doctor` and pre-deletion check) now also verifies `mv -T`; config rows with fields but an empty risk level (`|NPM Cache|/path|...`) now fail validation instead of being silently skipped; and `--min-free-path` now refuses paths containing a newline.
- Operation logs (`--log` / `LINUX_CLEANER_LOG`) are now created, written, and `--log-max-size`-rotated through their resolved path strictly inside the resolved `$HOME` and refuse `$HOME` itself or an existing directory, warning once and disabling logging instead of failing with `EISDIR` or creating/rotating files outside `$HOME`.
- `--init-config` now refuses a symlinked `XDG_CONFIG_HOME` parent even when it ends in `/`, and both `--init-config` and `--init-config --overlay` verify source config readability before creating `${XDG_CONFIG_HOME:-$HOME/.config}/linux-cleaner` or writing `cleaner.conf`.
- Symlinked or non-directory `~/.cache/linux-cleaner/quarantine` paths and symlinked session directories are now refused consistently across `--list-sessions`, `--purge-sessions` (all selectors and named sessions), inline `--trash-keep-*` retention, quarantine free-space checks, `--restore`, `--doctor` (warning and failing `--strict`), and `LINUX_CLEANER_METRICS_FILE` (warning and omitting `linux_cleaner_quarantine_bytes` on symlinked quarantine); `--restore latest` prints `Error: Failed to enumerate quarantine sessions.` when the quarantine directory is unreadable.
- Quarantine session enumeration now skips entries whose names contain a newline or `/` with a stderr warning and sorts kept sessions in `LC_ALL=C` order across `latest`, `--list-sessions`, and all `--purge-sessions` selectors, preventing newline-named entries from splitting into working-directory-relative targets.
- The quarantine and restore free-space guard now compares mount points in addition to device IDs, so moves across bind mounts of the same filesystem (which copy instead of renaming) are checked for free space.
- `--restore` (real and `--dry-run`), session inspection, and the session integrity audit now refuse symlinked or non-regular `quarantine.meta` files (exiting `1` and keeping the session on `--restore`, and counting them as defects in audits) instead of following symlinks or treating them as absent.
- All `quarantine.meta` readers and `--restore` metadata writers now decide blank and `#`-comment lines on the trimmed whole line before splitting on `|`: malformed lines with an empty `TYPE` field (`|0_Lost|...`) are now flagged as unknown-type defects instead of skipped, selective `--restore --only` no longer retains blank or indented-comment lines as targets, and `aged` checkpoint rewrites preserve matching `#` comments verbatim.
- Only a regular-file `.hold` marker is excluded from unrecorded-entry and session-problem counts, so a directory or symlink named `.hold` is flagged in `--restore --dry-run`, `--list-sessions`, and audits instead of previewing clean and failing on real `--restore`.
- `--restore --dry-run` now reports an `aged-restored` checkpoint whose staging is a symlink, non-directory, or still holds files as `conflict` (matching real `--restore`) instead of `already restored`, and live `aged` restoration now rejects existing non-directory destinations or parents with `Conflict detected` and `outcome=conflict` instead of leaking `mkdir` errors and logging `outcome=failed`.
- Unreadable `quarantine.meta` (in `--list-sessions`, `--purge-sessions --dry-run`, and `--restore` including previews) and unreadable `last-report.txt` (in `--report` text and `--json`) are now checked before printing banners or opening the file, failing cleanly with an `Error:` message and exit `1` instead of leaking raw `Permission denied` errors.
- `--restore` no longer rewrites `quarantine.meta` when zero records were restored, preserving its contents, permissions, and inode.
- Unprivileged whole-target permanent deletion (including idle `filter:cxx_build` trees) now makes user-owned read-only (`0555`) subdirectories writable without following symlinks before removal instead of half-deleting with exit `1` (aged and excluded file-by-file cleanup still leaves read-only subtrees untouched, and `sudo` never changes modes), and permanent file-by-file cleanup now treats follow-up empty-directory pruning as best-effort (matching `--trash`) so preserved read-only subdirectories do not fail the target or drop byte accounting.
- `--purge-sessions` and inline `--trash-keep-*` / `--trash-max-size` retention now restore `u+rwx` on user-owned directories inside a session without following symlinks and delete payload entries before `quarantine.meta`, so sessions with `0555` directories purge cleanly and failed purges keep `quarantine.meta` intact.
- Outside-`$HOME` targets now require `sudo` when running unprivileged for targets inside unowned sticky directories (such as `/tmp`) or unowned sticky target directories, unwritable outside-`$HOME` directories even with `MIN_AGE_DAYS=0` and no exclusions, and single files under unwritable (`0555`) parents or `0555` directories even with `MIN_AGE_DAYS > 0` or exclusions (user-writable `0755` directories under `0555` parents still clean file-by-file without `sudo`). Nonexistent outside-`$HOME` targets under searchable read-only parents now report `missing`, and active readable `filter:cxx_build` trees with `MIN_AGE_DAYS > 0` under `0555` parents probe recent non-excluded activity before requiring `sudo` so they report `clean` instead of `[ROOT]`.
- Interactive runs on a terminal now prompt for `sudo` (`sudo -v`) when a target needs root and no credentials are cached (previously a redirected stdin skipped prompting); non-terminal runs still never prompt, and user-level `action:*` rows (`uv_cache_prune`, `pnpm_store_prune`, `hf_cache_prune`, `nix_store_gc`, `flatpak_unused`) with unreadable paths no longer probe or prompt for `sudo`.
- `--restore` now authenticates via `sudo` before probing a missing privileged `full`-target payload's original path, drops stale records without `sudo` when the destination is already visible unprivileged, and records `outcome=failed` (`sudo authentication failed`) instead of misreporting protected paths as `missing`.
- File-level exclusions (`--exclude`/`--exclude-from`) no longer narrow `action:*` sizing, so `--dry-run` sizes and `--clean` credited bytes match what actions actually remove; separator-only or blank `--exclude` values (`","`, `" , "`) no longer trigger file-by-file mode; directory-style `--exclude` and `exclude:` patterns ending in `/` (`sub/`, `a/b/`, `sub///`) strip trailing slashes while preserving `/` and refusing to collapse `*/` into `*`; and `MIN_AGE_DAYS=0` directories with active exclusions verify matching non-excluded files or symlinks before reporting `found` or `--exit-code` `2`, preventing empty quarantine sessions under `--trash`.
- Selecting a configured wildcard or `filter:cxx_build` row that matches no directories with `--only-target`, `--only-target-exact`, `--exclude-target`, `--exclude-target-exact`, `--retry-failed`, `--skip-actions`, `--min-age`, or an unrelated `--exclude-path` now exits `0` with nothing to clean (or an empty `--list-targets` inventory) instead of failing with `No config target NAME matches`, while missing configured names and excluded literal prefixes still exit `1`. `--min-age` also skips `action:*` rows before the `--risk` ceiling so ordinary rows above `--risk` no longer trigger `No eligible config target remains` and skipped actions stay out of `hidden_by_risk`.
- Shared `/**` wildcard walks now verify full path matching before checking unsafe transport characters, avoiding spurious warnings on unrelated non-matching directories with newlines in their names.
- Process-blocked non-`action:trash_expire` `action:*` targets no longer add their full directory size to blocked in-use totals or print `would be reclaimable otherwise`, while process-blocked `action:trash_expire` targets with expired entries now report their reclaimable expired bytes in blocked in-use output.
- Aged and exclusion-filtered target sizing now sums `du -sb -0` records in shell rather than `awk`, fixing `mawk` undercounting and preventing filenames containing a newline followed by digits from inflating planned reclaim totals or opening `--min-reclaim`.
- `--action-timeout` now compares elapsed durations without 64-bit integer overflow so commands exiting `124` or `137` immediately under very large timeouts report `failed` instead of `timed out`, and resets timeout state before each action so a failing `action:trash_expire` after an earlier timeout reports `failed`.
- Size parsing now strips leading zeros before checking 64-bit overflow bounds, accepting valid zero-padded sizes (such as `0000000000000000001G` or `000000000000000000000`) while still rejecting real overflows.
- `--dry-run --exit-code` and `--dry-run --show-matches` now allow an inherited `LINUX_CLEANER_FORCE=1` (such as from `--env-file ~/.config/linux-cleaner/env`) while still refusing CLI `--force`; `-i`/`--interactive` and `-f`/`--force` mutually clear each other so the last flag wins (including `-i` overriding `LINUX_CLEANER_FORCE=1`); and `--quiet` now also hides per-target `Cleaning <target> at <path>...` lines.
- Colored diagnostics, confirmation prompts, per-target status lines, and cleanup/restore/purge/session/quarantine messages now print CLI arguments, config values, target names, and paths literally instead of interpreting backslash escapes such as `\c` (which could truncate output, drop color resets, or truncate `--check-config --json` `"error"`).
- File-by-file `--trash` quarantine and `aged` `--restore` now preserve trailing newlines in directory names instead of failing on every run, and trailing-slash stripping no longer collapses path components like `-n`, `-e`, `-E`, or `-ne` to empty strings.
- `cleaner.sh` and `install.sh` now clear `CDPATH` when resolving their own directory so running them by a relative path with `CDPATH` exported no longer fails installation or misses an adjacent `cleaner.conf`.
- If `last-report.txt` is an existing directory, saving the report now fails with a warning instead of moving the temporary report into it on every run; `--report` (`--json` and `--check-health`) now trims and parses any `Interrupted:*` line (falling back to `"unknown"` when empty) and treats leading-zero `Result:` counters as malformed (`null`) so `--check-health` fails on them.
- `--doctor` (`last cleanup`, text and `--json`) now marks pre-1970 negative report modification times as stale (`WARN`, `last_cleanup.stale: true`) when `linux-cleaner-clean.timer` is enabled, warns with `; cannot read report age` (failing `--doctor --strict`) when the age probe fails, and preserves trailing newlines in `XDG_STATE_HOME` when locating `last-report.txt`. Session modification-time probes in `--restore --dry-run`, `--list-sessions`, and `--purge-sessions` fall back cleanly to `date=?` (text) or `""` (JSON) if `stat` fails.
- Systemd `EnvironmentFile` parsing in `--doctor` and the manual-run `Daily timer:` note now accepts `KEY = value` and `KEY =value` spacing, trims surrounding whitespace, strips only one matching outer single- or double-quote pair (preserving embedded quotes and checking `LINUX_CLEANER_ONLY_PATH` / `LINUX_CLEANER_TRASH_KEEP_DAYS` conflicts after unquoting), and warns when `monitor.env` is a non-regular file such as a directory.
- Prometheus metrics export (`LINUX_CLEANER_METRICS_FILE`) now runs only after pre-lock validation, non-cleanup mode dispatch, and `cleaner.lock` acquisition succeed on the cleanup path, leaving any existing metrics file untouched on lock contention, pre-lock failures, or failed `--restore`/`--purge-sessions` runs while still writing `linux_cleaner_last_run_success 0` on post-lock cleanup failures.
- External commands spawned for `action:*` targets, desktop notifications, and `sudo` now close `cleaner.lock` fd `9` so helper processes outliving `--action-timeout`, `notify-send`, or `sudo` cannot hold the lock open after exit; lock-holder detection also checks fd `9` first so `--list-sessions`, `--doctor`, and purge previews stay fast on busy systems while another run holds the lock.
- Bash completion (`completions/cleaner.bash`) now saves, disables, and restores `failglob` alongside `nullglob` and `dotglob` around quarantine session completion (preventing failures with `shopt -s failglob` and an empty quarantine directory), respects `COMP_LINE` whitespace boundaries and scopes `IFS` (fixing completions after trailing-colon values and under non-default `IFS`), and handles quoted/escaped colon paths and `~/` colon directories without doubling prefixes.
- `Makefile` and `install.sh` now reject empty or non-absolute `PREFIX`, `BINDIR`, `SYSCONFDIR`, `MANDIR`, `DATADIR`, and `SYSTEMDUSERUNITDIR` values and validate `BINNAME` and `PKGNAME` as plain ASCII basenames (`[0-9A-Za-z._-]`, including under `LC_ALL=tr_TR.UTF-8`) before modifying `DESTDIR`; `install.sh` also rejects extra or empty positional arguments with exit `1`, and both `install.sh --help` and `make help` now document `BINNAME` and `PKGNAME`.
- Updated `cleaner.1`, `RUNBOOK.md`, and `docs/` to match current behavior (including `TRUE`/`YES` boolean env values, `flatpak` in `--min-reclaim`-exempt actions, `filter:cxx_build` refusals, `sudo` privilege rules, `$HOME`/directory log path refusals, field-8 `quarantine` retention-timer guidance, `--skip-if-locked`, and quarantine base/metadata refusals).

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

[Unreleased]: https://github.com/eserlxl/cleaner/compare/v1.12.1...HEAD
[1.12.1]: https://github.com/eserlxl/cleaner/releases/tag/v1.12.1
[1.12.0]: https://github.com/eserlxl/cleaner/releases/tag/v1.12.0
[1.11.0]: https://github.com/eserlxl/cleaner/releases/tag/v1.11.0
[1.10.0]: https://github.com/eserlxl/cleaner/releases/tag/v1.10.0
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
