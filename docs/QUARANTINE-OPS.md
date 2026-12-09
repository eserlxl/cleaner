# Quarantine operations

## On-disk layout

Sessions under `~/.cache/linux-cleaner/quarantine/<timestamp>/` with `quarantine.meta` recording original paths and ownership. Each session directory is created with mode `0700` (and any missing parent directories under `~/.cache/linux-cleaner/quarantine` are created `0700` when created by the tool). Both a symlink and an existing non-directory at `~/.cache/linux-cleaner/quarantine` are refused: trash cleanup, `--list-sessions` (text and `--json`), `--restore` (real and `--dry-run`), `--purge-sessions` (every selector, including `older-than:`, `max-size:`, `keep-latest:`, and `free-goal:`, plus inline `--trash-keep-days`, `--trash-max-size`, `--trash-keep-latest`, and `--trash-free-goal` retention), `--hold-session`, and `--release-session` exit `1` and move nothing, and `--doctor` prints a warning (failing `--strict`, leaving JSON `session_count`, `held_count`, `corrupted_count`, and `total_bytes` as `null`).

Per-artifact default paths, overrides, `$HOME` confinement, runtime permissions, and failure behavior are summarized in [Artifact locations](reports-and-logs.md#artifact-locations).

Restore trusts this metadata for source and destination paths, privilege use, and ownership within a private `0700` quarantine tree owned by the user. `--restore` (real, `--dry-run`, and `--dry-run --json`) refuses a symlinked or non-regular `quarantine.meta` with exit `1` without following or reading it and keeps the session untouched; `--list-sessions` and `--purge-sessions --dry-run` likewise refuse to follow or read symlinked or non-regular `quarantine.meta` (showing `(no metadata)` / empty `targets`, counting immediate entries as unrecorded, and flagging the session as `corrupted`), while `--doctor --strict` exits `1`. Before probing paths or invoking `sudo`, `--restore` (and `--restore ... --dry-run`) structurally validates each selected record and refuses it when it carries surplus `|`-separated fields (more than five `|` separators on non-pending records, including a trailing `|` creating an empty seventh field, or more than six on `pending-full`/`pending-aged` rows unless a seventh `|` introduces an exact `manual` eighth field); `RELATIVE_PATH` is empty, starts with `/`, has `quarantine.meta`, `.hold`, or `.aged-manifest.*` as its first component, or contains a `.` or `..` path component (`.`, `./...`, `.../.`, `..././...`, `..`, `../...`, `.../..`, or `.../../...`); `ORIGINAL_PATH` does not start with `/` or contains a `..` path component; `USE_SUDO` is neither `true` nor `false`; or a non-empty `UID` or `GID` is not all ASCII digits (a real restore logs `outcome=failed`, keeps the payload and `quarantine.meta` entry, and exits `1`; a preview prints `invalid record`). Keep the quarantine tree private and restore only sessions you trust; metadata is not authenticated or tamper-proof. Which operations may use `sudo`, and what an unattended restore does without it, is in the [privilege matrix](safety.md#privilege-matrix).

An aged record whose files have finished moving back is atomically changed to
`aged-restored` before empty staging directories are removed, retaining the same
six fields. A retry uses this internal checkpoint to remove only empty directories;
remaining files, FIFOs, symlinks, or other payload keep the record for recovery.
Human and JSON inventories still show this layout as `aged`. Older cleaner versions
do not understand the checkpoint; finish recovery with the version that created it.
Metadata rewrites use private scratch files beside the session, outside its payload
directory, and publish with a rename-only replacement (`os.replace` via `renameat` on
the pinned base and session descriptors when Python 3 is available, or `mv --no-copy -fT`
without Python 3) so cross-device `EXDEV` never falls back
to copying over `quarantine.meta` (failing closed while removing the scratch file and
keeping the existing map intact). Both quarantine and `--restore` pin the physical
quarantine base and open the session entry once with `O_DIRECTORY|O_NOFOLLOW` (never
following a leaf symlink during restore selection), keeping the base and session
`(st_dev, st_ino)` verified across privilege changes. Full-restore session retirement
never removes recursively (`rm -rf`): it stashes only `quarantine.meta`, `.hold`, and regular `.aged-manifest.*` sidecars
through the pinned session descriptor, re-verifies the session's `(st_dev, st_ino)`
in the pinned quarantine base, and removes the session via `unlinkat(AT_REMOVEDIR)`
(`rmdir` in the no-Python fallback), restoring `quarantine.meta` (and `.hold` / sidecars) and
leaving the base entry intact if a late file prevents removal or the session identity
changed. Process interruption preserves a complete old or new
metadata file; this is not a power-loss durability guarantee. An interrupted rewrite can
leave a `.restore-meta.*` scratch file in the quarantine base; it is not session payload,
and the [session integrity audit](#session-integrity-audit) does not count it. Likewise, a
cross-filesystem quarantine move interrupted by `SIGKILL` or power loss can leave a private
(`0700`) `.cleaner-stage.*` staging directory beside the sessions in `~/.cache/linux-cleaner/quarantine/`
(never inside a session or `0_Aged` subtree). Inventory (`--list-sessions`), `--restore`,
`--purge-sessions`, `du` / `linux_cleaner_quarantine_bytes`, and `--doctor` never treat a
leftover `.cleaner-stage.*` directory as a session or payload: purge skips it, named
`--restore` / `--purge-sessions` refuses it, and `cleaner` reports it once on stderr (and in
`--doctor`) so you can inspect it and remove it by hand after verifying that no `cleaner`
run is active (for example, `chmod -R u+rwx -- "$dir" && rm -rf --one-file-system -- "$dir"`
if it holds copied read-only subdirectories).

## Session inventory workflow

`cleaner --list-sessions` lists timestamp, size, and per-target paths (tests: `List Sessions`, `List Sessions Empty`, `List Sessions Shows Contents`), and flags sessions that `--restore` cannot fully recover (see [Session integrity audit](#session-integrity-audit)).

`latest`, `keep-latest:N`, `max-size:SIZE`, and `free-goal:SIZE` (which walks the same order from the oldest end) use the session directory's filesystem creation time, including across a repeated daylight-saving hour. Filesystems without a creation time use the directory's modification time in whole seconds. When times tie, the later name in C collation wins, so a higher padded collision suffix is newer.

## Disk growth primer

A `--trash` run (or a permanent-deletion run whose configuration carries any field-8 `TRASH_POLICY=quarantine` row) creates a session when it starts quarantining an ordinary target; a session whose every move failed stays behind without payload. An action-only or nothing-to-clean run creates none, so `--restore latest` can select an older session; check `--list-sessions` first. Bound growth: `estimated_disk = sessions × average_session_size`. Pair daily trash or per-target `quarantine` configs with `older-than`, `max-size`, `keep-latest`, or `free-goal` retention (see [RUNBOOK.md](../RUNBOOK.md)); `--doctor` warns (`WARN: quarantine retention: ...`, JSON `quarantine_retention.warn: true`, and exit `1` under `--strict`) whenever `linux-cleaner-clean.timer` is enabled and either `~/.config/linux-cleaner/env` enables `LINUX_CLEANER_TRASH` or the timer's config quarantines rows (`config quarantines rows`) without valid `LINUX_CLEANER_TRASH_KEEP_DAYS`, `LINUX_CLEANER_TRASH_MAX_SIZE`, `LINUX_CLEANER_TRASH_KEEP_LATEST`, `LINUX_CLEANER_TRASH_FREE_GOAL`, or an enabled `linux-cleaner-retention.timer`.

## Test contract cross-reference

| Behavior | Test case |
|----------|-----------|
| List sessions | List Sessions |
| Empty state | List Sessions Empty |
| Content listing | List Sessions Shows Contents |
| Filtered inventory | List Sessions Filtered By Restore Selector |
| Corrupted session audit | Quarantine Session Integrity Audit |

## Retention (older-than)

Session age uses the quarantine session directory mtime (`find -mtime +DAYS`), not per-file ages inside the session. A partial or failed restore that keeps the session preserves its original directory mtime, so the remaining quarantined targets still expire on schedule.

### Holding a session during an incident

Because a kept session keeps its original age, the daily `--trash-keep-days` / `--trash-max-size` / `--trash-keep-latest` / `--trash-free-goal` retention can delete the remaining recovery data while you are still resolving restore conflicts. Protect that one session instead of disabling retention:

```
cleaner --hold-session 2026-01-02_03-04-05     # or: cleaner --hold-session latest
cleaner --list-sessions                        # the held session's line ends with "held"
cleaner --doctor                               # reports session count and held count (e.g. "INFO: quarantine: 1 session(s), 1 held (...)")
cleaner --release-session 2026-01-02_03-04-05  # normal expiry resumes on the original mtime
```

A hold writes a private `.hold` marker into the session under the mutation lock and leaves the session mtime unchanged. Every bulk purge selector (`all`, `older-than:DAYS`, `max-size:SIZE`, `free-goal:SIZE`, `keep-latest:N`) and inline `--trash-keep-days` / `--trash-max-size` / `--trash-keep-latest` / `--trash-free-goal` retention skip a held session with a `Skipping held session <name>` note, even with `--force`; a held session still counts toward the `max-size` / `--trash-max-size` budget and the `keep-latest` count (including `--trash-keep-latest`), so a hold only ever makes a purge delete less. Purging a held session by name or as `latest` exits 1 instead of picking another session. A complete `--restore` removes the marker together with the session; a partial restore keeps both (tests: `Session Hold`).

In `--doctor` (human and `--json`), quarantine session diagnostics enumerate sessions under the quarantine base and report both total and held session counts (`INFO: quarantine: <N> session(s), <M> held (<path>)` when held sessions exist, keeping `INFO: quarantine: <N> session(s) (<path>)` when zero, and additive JSON `quarantine.held_count`). A hold is a deliberate act, so held sessions emit informational output rather than warnings and do not affect `--doctor --strict`. The total disk use of the quarantine follows as `INFO: quarantine size: <human> (<bytes> bytes)` and JSON `quarantine.total_bytes`, the same `du -sb` total (leftover `.cleaner-stage.*` excluded) as the `linux_cleaner_quarantine_bytes` metric, so you can check that retention keeps the quarantine bounded without `--list-sessions`; a failed measurement prints `WARN: quarantine size: could not be measured (<path>)` (failing `--strict`, JSON `null`). Corrupted sessions are not deliberate: they add `WARN: quarantine: <K> corrupted session(s) detected (<path>)` and JSON `quarantine.corrupted_count` (see [Session integrity audit](#session-integrity-audit)).

### Exit-code automation matrix

| Scenario | Exit |
|----------|------|
| No match (`Purge Older-Than No Match`) | 0 |
| Successful selective purge | 0 |
| A selected session is a mount point, contains one, or its mount check fails. The session is kept, including its metadata. | 1 |
| A size-based purge cannot verify a session's size within the mount boundary. It leaves all sessions in place. | 1 |
| Invalid day count | 1 |
| `older-than:DAYS`, `max-size:SIZE`, `free-goal:SIZE`, or `keep-latest:N` without a quarantine directory (`Retention Purge Without Quarantine Dir`, `Purge Sessions Free Goal Missing Base`) | 0 |
| `free-goal:SIZE` when free space already meets SIZE (`Purge Sessions Free Goal Already Met`) | 0 |
| `free-goal:SIZE` when `df` cannot read the quarantine filesystem; nothing is purged (`Purge Sessions Free Goal Unreadable Df`) | 1 |
| Quarantine base exists as a symlink or non-directory (any selector, including retention) | 1 |
| `latest` or a timestamp without a quarantine directory (`Purge Missing Base`) | 1 |

Message on no match includes: `No quarantine sessions older than`

### Retention sizing examples

1. Daily trash + weekly `older-than:30` (see RUNBOOK cron blocks).
2. Aggressive `older-than:7` on small disks.
3. Monitoring-only: JSON dry-run cron without deletion.

### Invalid selector

`older-than:abc` is a hard error (`Purge Older-Than Invalid Days`). Check cron logs for `Invalid day count`.

## Restore workflows

Full restore: `--list-sessions` → `--restore latest|TIMESTAMP`. Restore does not use `--force` for overwrite; conflicts skip unless `--backup-conflicts` is given to atomically rename colliding non-symlink destinations aside to `<path>.pre-restore-<session>` (suffixing `.1`, `.2`, ... without overwriting, and rolling back if the restore move fails; symlink conflicts are still refused).

Quarantine, restore, pre-restore backup, and rollback payload moves publish with a kernel no-replace rename (`renameat2` with `RENAME_NOREPLACE`); moves fail closed wherever no-replace rename is unavailable (on filesystems or kernels returning `EINVAL`, `ENOSYS`, or `EOPNOTSUPP`, or without Python 3 when GNU `mv --no-copy` is missing or the destination filesystem magic from `stat -f -c %t` is not in the `RENAME_NOREPLACE` allowlist of `ext2/ext3/ext4` (`ef53`), `btrfs` (`9123683e`), `xfs` (`58465342`), `tmpfs` (`1021994`), `f2fs` (`f2f52010`), `bcachefs` (`ca451a4e`), or `overlayfs` (`794c7630`); unprivileged same-filesystem moves rename directly via GNU `mv --no-copy` on that allowlist and invoke the Python 3 mover on `EXDEV`, missing `--no-copy`, or unlisted filesystems, while privileged moves keep the Python 3 mover when available (it starts once per file in addition to the per-file `sudo` call, so a privileged aged quarantine of many files is markedly slower than an unprivileged one); note that neither the unprivileged same-filesystem `mv --no-copy` path nor the no-Python shell fallback can detect a seccomp profile blocking `renameat2`, and as `EUID 0` without Python 3 cross-filesystem moves are permitted only when source, staging, and destination ancestors up to `/` are root-owned and not group- or other-writable), checking mover prerequisites (Python 3 or GNU `mv --no-copy`) before staging a quarantine mapping and dropping any unused pre-publish mapping rather than leaving a `pending-*|manual` row. On a cross-filesystem move (`EXDEV`), the Python 3 mover opens the source, destination, and staging parents by walking components from `/` with `O_NOFOLLOW`, pins the newly created private (`0700`) `.cleaner-stage.*` staging directory (placed in `~/.cache/linux-cleaner/quarantine/` beside the session for quarantine moves, or in the destination's parent directory for restore, backup, and rollback moves) by file descriptor after verifying ownership, mode, and device, copies via GNU `cp -axT --sparse=auto` using `/proc/self/fd`, publishes atomically without replacement via `renameat2(RENAME_NOREPLACE)` on the pinned descriptors (blocking `SIGINT`/`SIGTERM` across publication), removes the staging directory only when its name still matches the pinned `(st_dev, st_ino)` (emptying failed staging strictly through the pinned descriptor), and verifies the source's `(st_dev, st_ino)` via `fstatat` on the pinned source parent before removing the source through its file descriptor (`Cross-Filesystem Move Preserves Late Rival Destination`). If a destination appears during a quarantine, restore, backup, or rollback move (including after `EXDEV`), the new entry survives intact, the staging directory is removed, the move exits non-zero without removing the source, and the quarantine or pending mapping is retained; a restore record logs a conflict, and a backup whose rollback path is occupied stays at its sibling path. When a failed completed `full` or `aged` restore leaves both copies (for example, after publication succeeds on a cross-filesystem move and source removal fails), restore removes the destination copy only when every entry at and beneath it (or the restored regular file or symlink leaf for an `aged` record) is proved to match the quarantined source in entry type, symlink target, and exact bytes; otherwise it keeps both copies, any `.pre-restore-<session>` backup, and the recovery mapping for manual inspection (`Failed Move Preserves Recreated Source Name`). If `SIGKILL` or power loss leaves a `.cleaner-stage.*` directory behind in the quarantine root (or beside a restore destination), inspect it after confirming no `cleaner` run is active and remove it manually with `rm -rf --one-file-system -- <path>` (running `chmod -R u+rwx -- <path>` first if it contains copied read-only directories).

Preview first with `cleaner --restore latest --dry-run`, optionally adding `--only`, `--only-exact`, `--backup-conflicts`, or `--no-sudo`. Each selected record prints `would restore`, `would backup and restore` (with `--backup-conflicts` on non-symlink collisions), `requires root` (with `--no-sudo` on non-already-restored `use_sudo=true` records), `conflict`,
`already restored`, `missing`, `unknown type`, or `invalid record` (the last two are
records the real restore skips as failed), followed by two spaces and its original path.
An aged record reports `conflict` if any destination file or symlinked parent
conflicts (an `aged-restored` checkpoint does too when its staging cannot be retired); other files in that record may still be recoverable in a real restore.
The preview prints a warning line before `Dry-run: nothing restored.` when the
session holds unrecorded payload entries (which prevent a real `--restore` from
retiring the session) or when the session integrity audit finds problem records
(missing payload, malformed records, unknown types, or unretirable staging), and
`--dry-run --json` includes `"unrecorded_entry_count"`, `"problem_record_count"`,
and `"healthy"` at the top level (plus `"backup_conflicts": true` and `counts.would_backup_and_restore` when `--backup-conflicts` is active, and `"no_sudo": true` and `counts.requires_root` with record status `"requires_root"` when `--no-sudo` is active; omitted otherwise).
The preview ends with `Dry-run: nothing restored.` and exits `0` even when records
conflict, payload is missing, problem records exist, or unrecorded entries remain. An unmatched selector still exits `1`.
It does not invoke sudo, move files, write logs or metadata, reset session mtime,
or create/acquire a lock. Probes use the current user's access and do not guarantee
permissions or free space for a later restore (`Restore Preview` tests).

A `--trash` cleanup that quarantined something ends with `Undo: cleaner --restore <session>`, naming its own session (`Trash Prints Undo Command`). The line is suppressed by `--quiet` and omitted from `--report` and notifications.

Before a cross-filesystem restore, the destination must have enough free space
for the full payload or, for an aged record, the entire staging directory before
any files move. Otherwise restore prints `Error: Not enough free space to restore
'<original_path>' (needs X, Y free); kept in quarantine.`, exits `1`, and keeps that
record and its payload for a retry; other records can still restore. Same-filesystem
moves need no copy space. An unreadable device or free-space figure falls back to
trying the move (`Restore Full Cross Filesystem Space Guard`,
`Restore Aged Cross Filesystem Space Guard`, and their `Fits` cases).

Before an unprivileged whole-target cross-filesystem (or cross-mount) quarantine move,
`cleaner` also checks whether the source holds a non-empty directory the current user
cannot write (without following symlinks) and refuses the target—leaving it in place
and exiting `1`—rather than letting `mv` unlink writable files from the source before
failing on the read-only directory. Clean such targets without `--trash` or with `sudo`;
same-filesystem renames and empty read-only directories are unaffected.

A named `SESSION` (anything other than `latest`) must be an immediate child of the quarantine base: path separators and `.`/`..` are rejected (`Restore Invalid Session`). The same rule applies to named `--purge-sessions` arguments (`Purge Invalid Session`).

Selective substring restore: `--restore latest --only PATTERN` (`Restore Only One Target`, `Full Restore After Selective Restore`).

To recover `/cache` without also recovering `/cache-copy`, copy the exact original
path from the text `--list-sessions` inventory. For valid UTF-8 paths you can
also use JSON `sessions[].targets[].path`.

```sh
cleaner --restore latest --only-exact "/absolute/path/cache"
```

`--only-exact` compares its nonempty argument byte-for-byte with the recorded
path shown by inventory, including any trailing whitespace in the filename.
It selects every record with that exact path. It does not trim, expand, normalize, require an absolute
or existing path, or interpret wildcards, descendants or comma lists. Unselected
payload and metadata stay available for a later full restore; no match exits `1`
without changing payload or metadata. Both selectors require `--restore` or
`--list-sessions`, cannot be mixed in either order, and use the last value when
the same option repeats. There is no environment mirror for `--only-exact`.

To find which session holds a path, filter the inventory with the restore selector
itself (read-only; test: `List Sessions Filtered By Restore Selector`):

```sh
cleaner --list-sessions --only cache        # or --only-exact "/absolute/path/cache", or add --json
```

Only sessions with a record whose original path matches (by the same rule
`--restore` uses) are listed, with only their matching target lines, each followed
by a `Restore: cleaner --restore TIMESTAMP --only cache` line that restores exactly
those targets. When nothing matches it prints `No quarantine session holds a
target matching '--only cache'.` and exits `0`.

### Conflict and partial failure

A full record skips when the destination exists (`Restore with Conflict`). An aged record merges into an existing directory, skipping conflicting files. If the original path (full or aged) or any existing intermediate directory component up to the destination file's parent (aged) is a symlink, restore treats it as a conflict without following the link (`Restore Aged Subdir Symlink Conflict`, `Restore Aged Original Path Symlink Conflict`, `Restore Full Original Path Symlink Conflict`). Partial failures preserve session (`Restore with Partial Failure`). Re-run `--list-sessions` before retry. A retry after an interrupted restore finishes the job: a whole-target record whose payload is gone while its original path is back is treated as already restored and dropped (`Restore Retry After Interrupted Restore`); a payload missing with the original also absent still fails (`Restore Missing Source Still Fails`).

Cleanup appends and syncs one `pending-full` or `pending-aged` mapping before moving a target into staging. For `pending-aged`, cleanup first writes and fsyncs each eligible leaf's relative path and pre-move identity to a private `.aged-manifest.<rel>` sidecar file in the pinned session root before creating the staging directory and staging the `pending-aged` row (which carries `<root_id>/<sha256>/manifest` so the SHA-256 digest authenticates the sidecar while keeping `quarantine.meta` rows bounded in length). Before promoting a `pending-aged` row to `aged` (and before privileged `chown`), cleanup verifies the staging root identity and compares the staged relative names and leaf identities against the leaves actually moved; on mismatch, cleanup refuses `chown` and promotion, fails the target with the `pending-aged|...|manual` row and its sidecar retained, and prevents restore from writing a renamed or unverified leaf (`Aged Cleanup Verifies Staged Leaves Before Promotion`). Verified targets become ordinary `full` or `aged` rows when cleanup publishes the session metadata at the end of the run, removing the `.aged-manifest.<rel>` sidecar only after the updated metadata is published.

Restore checks the staged object's identity and its unique staging name. For `pending-full` rows (and legacy `pending-aged` rows that lack a per-leaf manifest), restore also requires the recorded original path to be absent. For non-manual `pending-aged` rows with a `<root_id>/<sha256>/manifest` sidecar reference, restore, preview, and the session integrity audit verify `.aged-manifest.<rel>` against the recorded SHA-256 digest (a missing, non-regular, or mismatching sidecar makes the row ambiguous and never falls back to a whole-directory restore) and evaluate staged entries leaf by leaf even while the original directory still exists as a real directory: at the start of leaf-by-leaf recovery, restore creates one temporary `.pending-claim.<hex>` directory inside the pinned session and records one `|manual` claim row referencing the original path, privilege/ownership, and sidecar manifest (`<claim_root_id>/<sha256>/manifest:<rel>|manual`), with no per-leaf `quarantine.meta` reads or rewrites. Each verified staged leaf whose original leaf path is absent is moved into `.pending-claim.<hex>` at its relative path, re-verified against its exact recorded identity, and published with expected source `(st_dev, st_ino)`. Once no leaves remain in either `.pending-claim.<hex>` or staging, restore retires the empty claim and staging directories, drops both rows in a single atomic `quarantine.meta` rewrite, and removes `.aged-manifest.<rel>` together with its row; if any leaf remains in `.pending-claim.<hex>` (for example after `SIGKILL` before publish or a failed rollback), both rows, the claim directory, staging, and `.aged-manifest.<rel>` remain intact so every claimed leaf stays mapped at its relative path, and the original `pending-aged` row is never retired while a claim row or claim directory for it remains. Any ambiguous leaf (existing original leaf path, mismatched or unrecorded identity, special file, or symlinked/non-directory intermediate path) stays in staging alongside the retained `pending-aged` row and sidecar with a manual-inspection error and exit `1`, including with `--backup-conflicts` (`Restore Recovers Pending Aged Leaves File By File`). Before publishing a `pending-full` or legacy `pending-aged` payload at its original path, restore records a temporary `.pending-claim.*` `|manual` row in `quarantine.meta`, claims the staged entry under that temporary name without replacement, and re-verifies the claimed object's identity against the pending record (checking expected source `(st_dev, st_ino)` before publish); on mismatch or failed publication, restore stops without publishing to the original path, rolls the claimed entry back without replacement when the original staged name is vacant (otherwise keeping it alongside its recorded `|manual` claim row), retains the pending mapping, and exits `1` (`Pending Restore Verifies Claimed Payload Before Publish`). `pending-*|manual` rows are never partially restored. The staging tree must be accessible and free of mount points. The destination mount must permit writes even for privileged moves. An unprivileged restore also needs write and search access to the staging parent and the nearest existing destination directory.

A staging collision (two or more active records of any type claiming the same staging root, including ancestor/descendant staging paths), an interrupted cross-filesystem copy whose identity has changed, or a pending row without identity information requires manual inspection. Preview reports `conflict` for each colliding row, and restore keeps the rows and all copies and exits `1`, including with `--backup-conflicts`, `--only`, or `--only-exact`. Metadata containing a NUL byte also requires manual inspection.

If restore reports `Unrecorded quarantine payload`, the session contains data not accounted for by its metadata. Inspect the preserved session directly and recover that data manually before purging it; inventory (`--list-sessions`), purge previews, and restore previews (`--restore SESSION --dry-run [--json]`) report `unrecorded_entry_count` (a positive count also produces a human warning).

Inventory counts immediate session entries, excluding `quarantine.meta`, regular `.hold` markers, and regular `.aged-manifest.*` sidecars,
that are not equal to a trimmed recorded relative path or its literal first path
component. Hidden files, empty directories, FIFOs and symlinks count without
following links. Missing metadata accounts for no entries; `aged-restored` records
still account for their staging root. Referenced-root descendants and aliases are
not inspected or normalized. A zero count is not proof of metadata integrity,
recoverability or safe purge. A positive count does not prevent a confirmed or
forced purge. Failed metadata reads or entry enumeration fail inventory and stop
purge before confirmation/deletion, including inline retention. Purge must finish the size and inventory checks for every selected unheld session first. A failed mount or directory recheck stops the remaining deletions. For a session with pending rows, an inconclusive path lookup also stops purge. A confirmed or forced purge can still delete a fully inventoried unhealthy session.

### Session integrity audit

A crash mid-run, a disk-full truncation, or lost payload can leave a session that
`--restore` cannot fully recover. `--list-sessions` and `--doctor` audit every
session read-only, without `sudo`, with the record rules `--restore` applies, so a
broken backup shows up before you rely on it or let retention purge the sessions
around it (tests: `Quarantine Session Integrity Audit`). Each of these counts as
one problem:

- `quarantine.meta` is a symlink, is not a regular file (for example a directory), or exists as a regular file that cannot be read (`--restore` real and `--dry-run` refuse symlinked or non-regular metadata with exit `1` and keep the session; `--list-sessions` and `--purge-sessions --dry-run` refuse to follow or read symlinked/non-regular metadata, leaving targets empty and counting payload as unrecorded while marking the session `corrupted`, and exit `1` on unreadable regular metadata);
- `quarantine.meta` is missing or holds no active record while the session still
  holds payload (any entry other than `quarantine.meta`, regular `.hold`, and regular `.aged-manifest.*` sidecars);
- a record fails the structural record check (field count / surplus `|` separators, relative path, original path,
  `use_sudo`, uid/gid) or has an unknown type;
- a pending mapping requires manual inspection (for a non-manual `pending-aged` row with a sidecar manifest, when `.aged-manifest.<rel>` is missing or fails SHA-256 verification, an active `.pending-claim.*` row exists for the target, or any staged leaf has an existing original path, mismatched or unrecorded identity, unsafe intermediate path, or unreadable/inconclusive state), or two or more active records share a staging root (including ancestor/descendant staging paths);
- a record's source path escapes the session, traverses a symlink or non-directory,
  or is itself a symlink;
- a `full` or `aged` record whose payload is missing from the session;
- an `aged-restored` checkpoint whose staging entry cannot be retired (a symlink,
  a non-directory, or a directory still holding files).

These do not count: a payload-less `full` record whose original path exists again
and is neither a symlink nor under a symlinked or non-directory ancestor (the
"already restored" state a retried `--restore` drops), an `aged-restored`
checkpoint whose staging is absent or empty inside the session, and a session
holding nothing at all (an aged target with nothing old leaves one; it has
nothing to recover). The original path is probed without `sudo`, so a restored
root-owned path the user cannot see still counts.

```
cleaner --list-sessions                   # a corrupted session's line ends with "corrupted" and prints "Corrupted: <N> problem record(s) ..."
cleaner --list-sessions --json            # per session "problem_record_count" and "healthy"; top-level "corrupted_count"
cleaner --restore SESSION --dry-run --json # session-level "problem_record_count" and "healthy" (text preview warns when positive)
cleaner --doctor --strict                 # "WARN: quarantine: <K> corrupted session(s) detected (<path>)" and exit 1
```

`--doctor --json` reports the count as `quarantine.corrupted_count` (`0` when none,
`null` when the quarantine directory is symlinked or unreadable). The warning is
the only `--doctor` change: a clean audit adds no line. Purge and retention
policy are unchanged; a corrupted session is still purged by the same selectors,
and its purge confirmation shows the same `Corrupted:` line.

### Restore exit / flag matrix

| Flag combination | Exit | Test |
|------------------|------|------|
| `--restore SESSION --only-target PATTERN` | 1 | Only Target With Restore Rejected |
| `--only PATTERN` without `--restore` or `--list-sessions` | 1 | Only Without Restore Rejected |
| `--restore SESSION --dry-run` | 0 | Dry Run With Restore Preview |
| `--restore SESSION --dry-run --json` | 0 | Restore Dry Run JSON Preview |
| `--purge-sessions SESSION --dry-run` | 0 | Dry Run With Purge Preview |
| `--purge-sessions SELECTOR --dry-run --json` | 0 | Purge Sessions Dry Run JSON Preview |
| `--restore SESSION --json` | 1 | JSON With Restore Rejected |
| `--restore SESSION --dry-run --force --json` | 1 | Restore Dry Run JSON Preview |
| `--purge-sessions SESSION --dry-run --force --json` | 1 | Purge Sessions Dry Run JSON Preview |
| `--purge-sessions SELECTOR --force --json` | 0 (1 after a failed purge; 1 with empty stdout for a refusal before any deletion, such as a mount refusal or incomplete inventory) | Forced Purge Sessions JSON Result |
| `--restore SESSION` with default `--lock-wait 0` while another cleanup, restore or purge holds `~/.cache/linux-cleaner/cleaner.lock` | 1 | Concurrent Run Lock Restore |

Mutating restore and purge share the cleanup lock. `--lock-wait SECONDS` or
`LINUX_CLEANER_LOCK_WAIT` may opt in to bounded waiting (`0..2147483647` literal
decimal seconds, leading zeros allowed; last CLI overrides; unset/empty env is
zero). At zero, quarantine mutations use Python 3 to acquire the same kernel lock
when `flock` is unavailable. A positive wait requires
`flock` and exits `1` on acquisition failure before session/report/log effects.
Restore/purge previews and read-only inventory never lock or wait. Lock-file opening can precede timeout.

Restore and purge support an active explicit `--dry-run` preview (both `--restore` and `--purge-sessions` previews also support `--json` alongside an active explicit `--dry-run`, a real purge accepts it only with `-f/--force` and `--json` on the command line and no `--dry-run`, and other mutating runs and `--dry-run --force` overrides reject `--json`); `--hold-session` and `--release-session` still reject it. Use `--list-sessions` for read-only inventory. A later `--clean`, `--interactive`, or `--force` overrides an earlier `--dry-run`, including for restore and purge (`Force Overrides Earlier Dry Run for Purge`).

## Purge reference

> **WARNING:** Supported predefined `action:*` handlers (for example, `action:apt_clean`) bypass quarantine and delete in place. There is no generic `action:custom`; unknown actions are rejected. Review `cleaner.conf` before any automated `--force` run.

Selectors: `latest`, `all`, timestamp, `older-than:DAYS`, `max-size:SIZE` (keep the newest sessions within SIZE; `Purge Sessions Max Size Keeps Newest`), `free-goal:SIZE` (purge only as many of the oldest unheld sessions as needed to leave SIZE free on the quarantine filesystem, measured once with `df`; apparent session sizes estimate the freed space, a goal already met selects nothing, every unheld session is selected with a note when even that is not enough, held sessions are skipped and never counted, and an unreadable `df` exits `1` with nothing purged; `Purge Sessions Free Goal Preview`), `keep-latest:N` (keep the newest `N` sessions, N >= 1 (use all to purge everything); `Purge Sessions Keep Latest Keeps Newest`). A named timestamp must be an immediate child directory name — no `/`, `.`, or `..` (`Purge Invalid Session`).

To keep sessions until the disk actually gets tight, add `--trash-free-goal SIZE` (or `LINUX_CLEANER_TRASH_FREE_GOAL`) to the `--trash` cleanup run: after cleaning, and after any other inline retention, it applies `free-goal:SIZE` to the older sessions only. The session that run created never counts toward the goal and is never purged, a goal already met purges nothing, and an unreadable `df` purges nothing and records `Retention failed: true` (`Trash Free Goal Purges Oldest`, `Trash Free Goal Keeps New Session`, `Trash Free Goal Unreadable Df`).

Before scheduling retention, run, for example, `cleaner --purge-sessions max-size:5G --dry-run` or `cleaner --purge-sessions keep-latest:5 --dry-run`. The text preview lists exactly the selected unheld sessions with names and sizes under `Would purge`, plus notes for held sessions it skipped. Add `--json` alongside an active explicit `--dry-run` (`cleaner --purge-sessions max-size:5G --dry-run --json`) to emit machine-readable JSON instead of plain text (`Purge Sessions Dry Run JSON Preview`). Both preview forms exit `0` without confirmation, deletion, locking, or log/report writes, even with inherited `LINUX_CLEANER_FORCE`. Held sessions still count toward size/count limits; a held named or `latest` session remains an error rather than selecting another session, and mutating purges (`--dry-run --force`, or omitting `--dry-run` without the command-line `--force`) continue rejecting `--json` (`Purge Preview`, `JSON Env With Purge Rejected`). For a retention script that needs the outcome, `cleaner --purge-sessions older-than:30 --force --json` prints one JSON result on stdout naming each purged session with its `bytes`, the `failed` and `held_skipped` timestamps, their counts and `reclaimed_bytes`, while the `Purged` lines go to stderr; a failed purge still prints its result and exits `1` (`Forced Purge Sessions JSON Result`).

Interactive: run without `--force` to see `This cannot be undone`; declining prints `No sessions were purged` (`Purge Preview Names Targets`, `Purge Declined Keeps Sessions`).

Automated checklist: cron retention uses `--force` + `older-than:DAYS`, `max-size:SIZE`, `free-goal:SIZE`, or `keep-latest:N` only (or `--trash-keep-days` / `--trash-max-size` / `--trash-keep-latest` / `--trash-free-goal` on the cleanup run); never schedule `purge-sessions all --force`.

Troubleshooting: missing timestamp exits 1 (`Purge Missing Session`); distinguish from retention no-match success. A held session is skipped by every selector and refused by name or `latest`; release it with `--release-session` first (`Session Hold`).

## Incident decision / triage

```
file missing after cron? → list-sessions --only PATH → run its Restore: line
quarantine disk full? → purge-sessions free-goal:SIZE --dry-run then --force (oldest sessions until SIZE is free), older-than retention, purge-sessions max-size:SIZE budget, keep-latest:N count, or selective purge latest
cross-filesystem target refused? → free space on the filesystem holding `~/.cache/linux-cleaner/quarantine`, or clean it without --trash (or with sudo when it holds a non-empty read-only directory)
wrong target cleaned? → selective restore --only
retention too aggressive? → increase DAYS; restore from remaining sessions if any
still resolving a partial restore? → hold-session SESSION; release-session SESSION when done
doctor reports corrupted session(s)? → list-sessions; hold the session if its remaining payload matters, recover it by hand
```

## Test contract appendix

Purge Older-Than Retention, Purge Older-Than No Match, Purge Older-Than Invalid Days, Restore Only One Target, Full Restore After Selective Restore, Restore with Conflict, Restore with Partial Failure, Failed Quarantine Move Keeps Pending Mapping, Trash Action Warning, Purge Missing Session, Only Target With Restore Rejected, Only Without Restore Rejected, Only Target With List Targets, Only Target With List Sessions Rejected, Only Target With Purge Rejected, Restore Retry After Interrupted Restore, Restore Missing Source Still Fails, Trash Aged Interrupted Keeps Metadata, Restore Recovers Pending Aged Leaves File By File, Concurrent Run Lock Restore, Concurrent Run Lock Purge, Purge Sessions Max Size Keeps Newest, Trash Keep Days Purges Old Sessions, Trash Cross Filesystem Space Guard, Quarantine Session Integrity Audit.

## Maintainer sign-off

- [ ] Examples use supported flags only
- [ ] older-than cron no-match exit 0 documented
- [ ] action:* irreversibility WARNING present
- [ ] `make check` before merge
