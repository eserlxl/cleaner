# Threat model

## Overview

linux-cleaner is a safety-critical, configuration-driven cache cleaner.

## Assets

| Asset | Sensitivity |
|-------|-------------|
| User files under `$HOME` | High |
| Config file (`cleaner.conf`) | High |

## Trust Boundaries

| Boundary | Trust assumption |
|----------|------------------|
| Config file author | Operator controls config path |
| `/etc/linux-cleaner/cleaner.conf` | System admin |
| Quarantine tree and `quarantine.meta` | Trusted local state in a private `0700` tree owned by the user; restore structurally validates each record's field count, relative path, `/`-rooted original path, boolean `use_sudo`, and numeric `uid`/`gid` before probing paths or invoking `sudo`, but metadata is not authenticated or tamper-proof and restore consumes recorded paths, privilege use, and ownership (see the [privilege matrix](safety.md#privilege-matrix)) |

## Threat Actors

- Local misconfiguration
- Malicious local user (multi-user systems)
- The invoking user, or malware running as that user, racing their own privileged (`sudo`) run
- Supply-chain (packaged config)

## Same-user races during a privileged run

The invoking user owns `$HOME`, the quarantine tree and any user-owned parent of a
target, so between the cleaner's checks and a `sudo` step they (or malware running as
them) can rename those directories and plant symlinks. Before every privileged step the
cleaner re-verifies as root and refuses on any mismatch, keeping the data:

- cleanup: the target must still resolve to the canonical path planned at analysis,
  with no symlink at the path or any ancestor, before `sudo rm`, `sudo find -delete` or
  a quarantine move;
- quarantine: the physical quarantine base and newly created `0700` session
  directory are pinned by file descriptor (`O_DIRECTORY|O_NOFOLLOW`) so their
  `(st_dev, st_ino)` cannot be reused and are re-verified across unprivileged and
  `sudo` staging, move, chown, and metadata compaction steps; metadata staging and
  atomic replacement operate through the pinned base and session descriptors when
  Python 3 is available. The session directory and every staging directory must be real
  directories with no symlinked ancestor; new staging directories are created one by
  one without `mkdir -p`, files move via kernel no-replace rename (`renameat2` with
  `RENAME_NOREPLACE`) into destinations that must not exist, empty-staging cleanup
  after a pre-publish privileged aged move refusal re-verifies real-directory
  ancestors inside the same `sudo` step immediately before `find`, and a
  non-directory entry must have a single hard link before a privileged move and
  again before ownership changes. With Python 3, the mover opens the source,
  destination, and staging parents by walking components from `/` with `O_NOFOLLOW`,
  pins the newly created `0700` staging directory by file descriptor (verifying
  ownership, mode, and device before copying via `/proc/self/fd`, leaving a swapped
  entry untouched if verification fails), publishes via `renameat2(RENAME_NOREPLACE)`
  on the pinned descriptors while blocking `SIGINT`/`SIGTERM`, empties staging only
  through the pinned descriptor (removing the staging name only when its `(st_dev,
  st_ino)` still matches), and after publication verifies the source's `(st_dev,
  st_ino)` via `fstatat` on the pinned source parent before removing the source
  through its file descriptor rather than by path.
- restore: the physical quarantine base is pinned and the selected session entry
  is opened once with `O_DIRECTORY|O_NOFOLLOW` (without following leaf symlinks),
  retaining its pinned `(st_dev, st_ino)` across unprivileged and `sudo` source
  confinement checks, metadata rewrites, and session retirement; retirement stashes
  only regular `quarantine.meta`, `.hold`, and `.aged-manifest.*` entries observed at
  the emptiness check via the pinned session descriptor and removes the session via
  `unlinkat(AT_REMOVEDIR)` / `rmdir` (never `rm -rf`) only while its base entry still
  matches the pinned identity, restoring stashed files if a new entry, symlink, or
  non-regular file prevents removal. The quarantined source must stay inside its session with
  no symlinked component (per file for aged records), `.` and `..` record components
  are refused, and ownership changes require a safe destination ancestor chain and a
  single hard link for each non-directory entry.

Residual risk: Bash has no `openat`/`O_NOFOLLOW`, and the link-count check and
`chown` are separate operations. A move made with the invoking user's own rights
(`use_sudo=false`, `EUID != 0`) crosses no privilege boundary — any process able to
swap the session or plant a symlink in it could equally delete the payload and
`quarantine.meta` directly — so unprivileged same-filesystem moves (on filesystems
allow-listed by destination magic number via `stat -f -c %t`) skip descriptor walking
and rename via GNU `mv --no-copy -vnT`, saving ~15 ms per file; privileged (`sudo`)
and direct-root (`EUID == 0`) moves always walk `O_NOFOLLOW` parent descriptors (and
verify pinned quarantine base/session identities when applicable) in the Python 3 mover
when available. Session-descriptor pinning and the no-Python retirement fallback rely
on `/proc/self/fd`, which is probed once when pinning the quarantine base and enforced
fail-closed for mutating quarantine creation and `--restore`; read-only previews
(`--restore --dry-run`) and non-pinned session commands (`--list-sessions`,
`--purge-sessions`, `--hold-session`, `--release-session`) do not require
`/proc/self/fd`, and unmounting or hiding `/proc/self/fd` mid-run is not defended.
Neither the unprivileged fast path nor the no-Python shell fallback can detect a
seccomp profile that blocks `renameat2` (where GNU `mv -n` silently falls back to racy
`lstat` + `renameat`).
Without Python 3, the shell fallback refuses cross-filesystem moves as `EUID 0` unless
source, staging, and destination ancestors up to `/` are root-owned and not group- or
other-writable. A rename or a new hard link can occur between
the final check and the command it guards. Malware running as the user can
also replace `sudo` itself (through `PATH` or a shell alias); that is outside what the
cleaner can defend.

## Controls Index

| # | Scenario | Primary control | Verification |
|---|----------|-----------------|--------------|
| 1 | Malformed config lines | Parser rejection | Malformed Too Few Fields |
| 2 | Path traversal in PATH_EXPRESSION | `check_path_safety` | Canonicalization Dotdot Escape |
| 3 | CUSTOM_ACTION injection | Enumerated `action:*` whitelist | Predefined Action |
| 4 | Compromised `/etc/linux-cleaner/cleaner.conf` | File permissions + operator review | Operator mitigations (below) |
| 5 | Env-token abuse | Whole-token expansion | Whole-Token HOME/USER Expansion |
| 6 | Path escape via quarantine SESSION name | `validate_quarantine_session_name` | Restore Invalid Session / Purge Invalid Session |
| 7 | Over-broad wildcard in PATH_EXPRESSION | Fixed-depth `find` below a literal root (a `**` component at most 10 levels, `GLOB_RECURSION_MAX_DEPTH`) + per-match `check_path_safety` | Wildcard Path Expansion / Wildcard Root Refusal / Wildcard Line Number Fidelity / Wildcard Recursion Ceiling |
| 8 | Build target contains source files | With Git available, `count_git_tracked` skips targets containing tracked files even with `--force`, unless the cleaner runs as root or the target is unreadable without sudo. | Git-Tracked Target Guard |
| 9 | Target overlaps user-protected directory | `protect\|PATH` config directive skips any target whose canonical path equals, lies under, or contains a protected path | Protect Check Config Valid / Protect Clean Force / Protect Dry Run JSON |

## Config Tampering and Injection

| # | Scenario | Likelihood | Impact |
|---|----------|------------|--------|
| 1 | Malformed lines | Medium | Low — run aborts |
| 2 | Path traversal in PATH_EXPRESSION | Low | High |
| 3 | Arbitrary command injection via CUSTOM_ACTION | Low | Critical — only enumerated action:* |
| 4 | Compromised /etc/linux-cleaner/cleaner.conf | Low | High |
| 5 | Env-token abuse ($HOMEDATA vs $HOME) | Low | Medium |
| 6 | Over-broad wildcard in PATH_EXPRESSION | Medium | High — one line becomes many targets |

### Controls mapping (config)

| Scenario | Control | Test |
|----------|---------|------|
| Malformed lines | Parser rejection | Malformed Too Few Fields |
| Path traversal in PATH_EXPRESSION | Physical canonicalization resolves `..` and symlinked parents to the actual destination; eligible paths outside HOME are allowed. Direct-target symlinks, HOME and its ancestors, protected system directories, and configured protected paths remain guarded. | Canonicalization Dotdot Escape |
| Unknown action | Enumerated whitelist | Predefined Action |
| Compromised /etc/linux-cleaner/cleaner.conf | Root-owned config + dry-run before clean | Operator mitigations (below) |
| Env-token abuse | Whole-token expansion | Whole-Token HOME/USER Expansion |
| Over-broad wildcard | Expansion is amplification, not escape: a wildcard cannot reach a depth the pattern does not describe (a `**` component spans at most 10 levels, `GLOB_RECURSION_MAX_DEPTH`), cannot start at the filesystem root, and never runs through the shell or `eval`. Every match is then checked individually, so the root/system block and symlink guard still apply. A match outside HOME is allowed. `--dry-run` and `--list-targets` enumerate every match before deletion; an anchored pattern is preferred when a sibling directory could match by accident. | Wildcard Path Expansion / Wildcard Root Refusal / Wildcard Line Number Fidelity / Wildcard Recursion Ceiling |

### Operator mitigations (/etc config)

- File permissions on `/etc/linux-cleaner/cleaner.conf` (root-owned, not world-writable).
- Run `cleaner --dry-run` and `cleaner --list-targets` before `--clean`.
- Never enable irreversible action:pacman_clean without explicit intent.

## Path Safety and Filesystem Races

| Scenario | Posture | Test |
|----------|---------|------|
| Dotdot escape | FOUND at the canonical outside path | Canonicalization Dotdot Escape |
| Symlink parent outside HOME | FOUND at the canonical outside path | Symlinked Parent Escape |
| Symlink target | Refused (SYMLINK) | Dry Run Mode (Default) |
| Protected system directory | UNSAFE (`check_path_safety` returns 1) | Protected System Dir UNSAFE / Top-Level System Directories |
| User-defined protected path (`protect\|PATH`) | Skipped (`protected`, `[PROTECTED]` under `--debug`) when canonical target equals, lies under, or contains a protected path | Protect Check Config Valid / Protect Clean Force / Protect Dry Run JSON |
| Root required, privileges unavailable | Skipped (`requires root`); the rest of the run continues and the exit status stays 0 during cleanup, whereas `--restore` marks a `use_sudo=true` record as failed, retains its quarantined payload and `quarantine.meta` entry, reconciles any restored sibling records, and exits 1 | Root Skip Without Privileges / Restore Sudo Auth Failure |
| Process inspection unavailable or failed | `CHECK_PROCESSES` requires `pgrep` (`procps`/`procps-ng`); query errors, including missing binary, invalid regex and partial results with an error, skip that target before sizing, sudo, actions or deletion. Ungated targets continue; skips retain the normal exit policy | Process Query |
| TOCTOU on live paths | residual | manual VM review |

Targets outside HOME are allowed. `check_path_safety` still returns 1 for protected system directories, HOME, and any ancestor of HOME, and 3 for a symlink target. Return 2 (outside HOME) is cleaned like an in-HOME target. User-defined `protect|PATH` config directives protect arbitrary directory trees: each `PATH` is expanded and physically canonicalized, and any target whose canonical path equals a protected path, lies under one, or contains one (whole path components only) is skipped before sizing or deletion.

A target that needs root and cannot obtain it is skipped with a warning and an operation-log record (`outcome=skipped reason=requires-root`). An unattended run (no TTY on stdin) never prompts. A failed or cancelled prompt is remembered, and every later root-requiring target of that run is skipped without asking again. A dry-run never prompts. The per-operation rules are in the [privilege matrix](safety.md#privilege-matrix).

### GNU userland

GNU guard refuses every real cleanup (--clean, --force, --interactive, or LINUX_CLEANER_FORCE=1, quarantine included) on a non-GNU userland while --dry-run stays a best-effort preview (misconfiguration protection).

## Quarantine Integrity and Collisions

| Scenario | Control |
|----------|---------|
| Metadata tampering | Structural refusal of records with surplus `\|`-separated fields (more than six fields on completed records or more than seven on pending rows unless an exact eighth `manual` field), an empty, `/`-leading, `.` or `..` `rel_path`, a relative or `..` `original_path`, a `use_sudo` other than `true`/`false`, or a non-numeric `uid`/`gid` (kept in quarantine and logged as `failed`, or previewed as `invalid record`); residual risk: metadata is not authenticated or tamper-proof and restore trusts structurally valid paths and ownership in a private `0700` tree owned by the user — protect the quarantine tree from untrusted edits |
| Multi-user disclosure of quarantined files | Each session directory is created atomically with mode `0700` (`mkdir -m 700`), and missing `~/.cache/linux-cleaner/quarantine` parents are created `0700` when created by the tool |
| Restore conflicts | Restore with Conflict test (collision detection) |
| Action vs trash confusion | irreversible action:* WARNING |
| Path escape via SESSION name | `validate_quarantine_session_name` rejects `/`, `.`, `..` (Restore/Purge Invalid Session) |
| Overlapping mutating runs (timer plus manual run, purge during cleanup) | Mutating cleanup, non-preview restore or purge, `--hold-session`, and `--release-session` take an exclusive `flock` on `~/.cache/linux-cleaner/cleaner.lock` (symlinks refused), held through inline retention; payload transfers run under an unprivileged supervisor that retains the lock descriptor until the transfer child exits (while closing it in `mv`, `python3`, and `sudo`), so killing the main cleaner mid-transfer still blocks concurrent `--purge-sessions --force` until the active transfer finishes. Default `--lock-wait 0` fails fast; positive CLI/environment waits require flock and bound acquisition before target/session/report/log effects. At zero, runs that can modify quarantine require Python 3 to acquire the same kernel lock if flock is unavailable. Valid wait settings do not lock dry-run previews, read-only modes, or init modes (Concurrent Run Lock / Lock Wait / Killed Cleaner Keeps Lock Until Transfer Exits) |
| Run killed with SIGKILL or power-lost mid-cleanup | Before the mutating cleanup pass starts (under `cleaner.lock` and after confirmation), the cleaner atomically writes a provisional `Result: incomplete (started <timestamp>)` report to `last-report.txt` without touching metrics; the final or `SIGINT`/`SIGTERM`-interrupted report overwrites it, while a crash leaves `result:"incomplete"` so `--report --check-health` exits `1` (`cleanup did not finish (killed or still running)`) and `--doctor` warns (Provisional Incomplete Report On SIGKILL) |
| Run killed during an aged quarantine | Cleanup writes and fsyncs per-leaf relative paths and pre-move identities to a `.aged-manifest.<rel>` sidecar in the pinned session (authenticated by SHA-256 digest in `quarantine.meta`) before creating staging and moving the first file. Restore processes non-manual `pending-aged` rows file by file using one `.pending-claim.*` directory and `|manual` claim row per target (moving each leaf at its relative path, re-verifying it, and publishing with expected source `(st_dev, st_ino)`), retiring claim, staging, rows, and sidecar together once empty while keeping any claimed or ambiguous leaf (missing/mismatching sidecar, existing original path, mismatched or unrecorded identity, or unsafe intermediate path) and its rows for manual inspection with exit `1` (Trash Aged Interrupted Keeps Metadata / Restore Recovers Pending Aged Leaves File By File) |
| Restore killed after moving some targets back | A retried restore drops a whole-target record whose payload is gone and whose original path is back, then retires the session (Restore Retry After Interrupted Restore) |
| Aged restore killed before or after empty staging cleanup | Atomic internal `aged-restored` checkpoints distinguish completed moves from missing aged payload; retries remove only empty staging directories and preserve other payload. Final metadata reconciliation also replaces atomically (Aged Restore Interrupted / Aged Restore Metadata Failure / Aged Restore Marked Payload Kept). Covers process interruption, not power-loss durability |
| Cross-filesystem quarantine larger than free space on the filesystem holding `~/.cache/linux-cleaner/quarantine` | The target is refused and left in place before any copy starts (Trash Cross Filesystem Space Guard) |

### Quarantine operator guidance

- Audit with `--list-sessions` before destructive purge.
- Pair `--trash` with a scheduled `cleaner --purge-sessions older-than:DAYS` (or `max-size:SIZE`), or with `--trash-keep-days DAYS` on the cleanup run itself, for bounded disk use.
- Irreversible action:* bypasses quarantine — distinct from trash mode.

See also: [QUARANTINE-OPS.md](QUARANTINE-OPS.md) (session inventory, retention sizing) and
[manual-smoke-checklist.md](manual-smoke-checklist.md) (TOCTOU manual VM review).

## Executive summary

Primary threats: misconfiguration, config tampering, path escape, irreversible actions vs quarantine.

## Residual risk summary

| Risk | Status |
|------|--------|
| Live /etc config tampering | residual |
| TOCTOU | residual |
| Quarantine metadata tampering | residual; structural validation refuses malformed fields, but metadata is not authenticated or tamper-proof — restore only trusted sessions in a private `0700` tree owned by the user |

## Periodic refresh policy

Review on new action:*, config format changes, or annually.

## Appendix: Gap Review 2026-07-15

Cross-walk of CONTRIBUTING invariants, threat scenarios, and make check inventory: no code changes required.
