# Configuration

The `cleaner.conf` format: which targets ship by default, the row fields, predefined actions, wildcard paths, `protect` lines, and validation.

## Shipped targets

See [`cleaner.conf`](../cleaner.conf) for the authoritative list of targets, age thresholds, and exclusions, or run `cleaner --list-targets` to inspect the active inventory. The shipped configuration covers:

- **Developer & language caches (`safe`, `medium` for Cargo)**: npm, Yarn, Bun (files older than 30 days), pnpm (`pnpm store prune`), pip, uv (`uv cache prune`), Hugging Face hub (`hf cache prune --yes`), Aurman, Go build cache, clangd, TypeScript, Prettier, VSCode C++ extension cache, and Cargo registry cache.
- **GPU & desktop caches (`safe`, `medium` for Trash)**: NVIDIA compute cache, Mesa shader cache, legacy and modern desktop thumbnails, and desktop Trash (entries deleted >30 days ago via `action:trash_expire`).
- **Web browser caches (`medium`)**: Chromium, Firefox, and Google Chrome caches under `$HOME/.cache`.
- **AI assistant & editor caches, logs, and transcripts (`safe` for caches/logs, `medium` for transcripts/media/VM image)**: Gemini Temp, Cursor, Antigravity, Claude Desktop, Codex CLI/Desktop, Grok CLI, and Hermes caches/logs/sessions, plus per-project AI debug/log directories under `/opt` (`.gemini/model_debug_logs`, `.codex/logs`, `.remember/logs`). Durable configuration, rules, memory stores, SQLite state databases, and `$HOME/.claude/projects` are deliberately excluded.
- **Idle C/C++ build directories (`safe`)**: `/opt/**/build*` and `/opt/**/cmake-build*` verified by `filter:cxx_build` and idle for more than 14 days.
- **System package-manager caches (`medium`)**: `/var/cache/pacman/pkg` (`action:paccache_keep1`), plus optional commented rows for `pacman_clean`, `apt_clean`, `dnf_clean`, `zypper_clean`, and `apk_clean`. Because an action whose package manager is not installed is skipped cleanly without failing the run, the same `cleaner.conf` is portable across distributions.
- **User-level runtime & store prunes (`safe`)**: Flatpak unused runtimes and extensions (`$XDG_DATA_HOME/flatpak`, `action:flatpak_unused`), plus an optional commented `Nix Store` (`/nix/store`, `action:nix_store_gc`) row. Both run as the invoking user without `sudo` and skip cleanly when the binary is absent.

## Row format

The main config and all included files must be free of NUL bytes. The cleaner reports the file and line of the first NUL before analyzing targets.

Each active target row in `cleaner.conf` has **5 to 8 pipe-delimited fields** (`RISK_LEVEL`, `NAME`, `PATH_EXPRESSION`, `DESCRIPTION`, and `MIN_AGE_DAYS` are required; `CHECK_PROCESSES`, `CUSTOM_ACTION`, and `TRASH_POLICY` are optional):

```text
RISK_LEVEL|NAME|PATH_EXPRESSION|DESCRIPTION|MIN_AGE_DAYS|CHECK_PROCESSES|CUSTOM_ACTION|TRASH_POLICY
```

- **`RISK_LEVEL`**: `safe`, `medium`, or `danger`.
- **`NAME`**: Non-empty human-readable target name (e.g. `NPM Cache`).
- **`PATH_EXPRESSION`**: Non-empty path to clean. Supports `$HOME`, leading `~`, `$USER`, `$XDG_CACHE_HOME` (default `$HOME/.cache`), `$XDG_CONFIG_HOME` (default `$HOME/.config`), `$XDG_DATA_HOME` (default `$HOME/.local/share`), and `$XDG_STATE_HOME` (default `$HOME/.local/state`) whole-token expansion (unset or relative XDG values fall back to the spec default), plus `*`, `?`, and `**` directory wildcards. Paths containing `*` or `?` cannot contain `[` or `]`; brackets remain literal in paths without wildcards.
- **`DESCRIPTION`**: Brief explanation of what the target cleans.
- **`MIN_AGE_DAYS`**: Numeric minimum age in days (`find -mtime +N`), or `0`/empty to clean the target regardless of age. When paired with `filter:cxx_build`, `MIN_AGE_DAYS > 0` is an idle threshold for the directory as a whole. `action:trash_expire` requires `MIN_AGE_DAYS > 0` (applied to each `.trashinfo` `DeletionDate`, not file mtime); every other `action:*` row must use `0` because the action runs its own command over the whole cache and cannot honor a file age, so validation rejects a positive value.
- **`CHECK_PROCESSES`**: (Optional) Comma-separated regular expressions matching a whole process name or, with `cmdline:<pattern>`, the full command line. The kernel stores only the first 15 bytes of a process name, so a longer plain name (one without the regex characters `\ [ ] ( ) { } * + ? | ^ $`; a `.` counts as plain) is compared on its longest whole-character prefix within 15 bytes (with `.*` appended when a multibyte character straddles byte 15). A pattern containing an ASCII control byte such as a literal tab matches raw process bytes, with one space between command-line arguments. Other patterns containing non-ASCII bytes require printable text in a UTF-8 `LC_CTYPE` locale. An invalid pattern or an inconclusive process check skips the target with `process check failed`. Whitespace after `cmdline:` is ignored, so `cmdline: /path` and `cmdline:/path` match the same pattern. Use `cmdline:<install-path>` (e.g. `cmdline:/usr/share/cursor`) for Electron or Node apps that do not run under their own binary name. For `cmdline:` tokens the cleaner excludes its own process ancestry, descendants, and exited PIDs so its own invocation never self-blocks.
- **`CUSTOM_ACTION`**: (Optional) Holds at most **one** token — a predefined action, a build filter, or a per-row exclusion list (they cannot be combined):
  - `action:paccache_keep1`, `action:paccache_keep2`, and `action:paccache_keep3` keep the newest one, two, or three versions of each package in the row's resolved cache directory (`sudo paccache -rkN --cachedir PATH`).
  - `action:pacman_clean` (`sudo pacman -Sc --noconfirm`)
  - `action:apt_clean` (`sudo apt-get clean`)
  - `action:dnf_clean` (`sudo dnf clean all`)
  - `action:zypper_clean` (`sudo zypper clean -a`)
  - `action:apk_clean` (`sudo apk cache clean`)
  - `action:uv_cache_prune` (`uv cache prune`), `action:pnpm_store_prune` (`pnpm store prune`), `action:hf_cache_prune` (`hf cache prune --yes`), `action:nix_store_gc` (`nix-store --gc`), `action:flatpak_unused` (`flatpak uninstall --user --unused --assumeyes --noninteractive`), `action:trash_expire` (built-in FreeDesktop Trash expiry by `.trashinfo` `DeletionDate`, requires `MIN_AGE_DAYS > 0`)
  - `filter:cxx_build`: Keeps a literal path or wildcard match only if it is a directory containing a regular-file or directory C/C++ build-system marker (`CMakeCache.txt`, `CMakeFiles`, `build.ninja`, `meson-info`, `compile_commands.json`, or `.qmake.stash`) directly or one level below. Without a direct marker, every immediate entry must be a non-symlink directory with its own direct marker. Refuses symlinked markers, source roots (`CMakeLists.txt` or `meson.build` at the target directory or in the marker's directory), and any `.git` entry within two levels. When global exclusions apply (`-e/--exclude`, `LINUX_CLEANER_EXCLUDE`, or `--exclude-from`), they narrow the idle check (so excluded recent files do not mark the tree active) and switch sizing, deletion, and quarantine to file-by-file cleanup, preserving excluded entries and the target directory.
  - `exclude:NAME[,NAME...]`: Adds comma-separated `find` glob/path exclusions for this row only (merging with `-e/--exclude` / `LINUX_CLEANER_EXCLUDE` and `--exclude-from` / `LINUX_CLEANER_EXCLUDE_FROM`). Files are processed individually even when `MIN_AGE_DAYS` is `0`. Sizing and cleanup skip excluded entries. Permanent cleanup also skips them when pruning empty directories. File-by-file quarantine keeps all source directories in place.
- **`TRASH_POLICY`**: (Optional) Empty (the default, `inherit`) or `quarantine`. A `quarantine` row is always moved to a restorable quarantine session, exactly as `--trash` would move it (same session, `quarantine.meta` record, free-space check, and `--restore`), even when the run has no `--trash`; every other row follows `--trash`. Only this safe direction exists: no value deletes a row permanently when `--trash` was requested, so under `--trash` every ordinary row is quarantined. Any other value, or `quarantine` on an `action:*` row (actions bypass quarantine), fails validation with a line-numbered error, including in `--check-config`. A session is created only when a row is actually moved to quarantine. JSON output (`--dry-run --json` and `--list-targets --json`) reports each target's `trash_policy` as `"quarantine"` or `"inherit"`, and the text plan marks a `quarantine` row with `(quarantined: TRASH_POLICY)` when the run has no `--trash`.

For example, one unattended timer run without `--trash` can delete regenerable caches for good while keeping hard-to-recreate rows restorable:

```text
safe|NPM Cache|$HOME/.npm/_cacache|Regenerable npm cache|0||
medium|Codex Sessions|$HOME/.codex/sessions|Session transcripts|30|||quarantine
```

Dry runs and cleanup compare the physical paths of eligible rows before applying reclaim thresholds. Rows for the same path with matching risk, effective age, process checks, custom action or exclusions, privilege requirements and quarantine handling count once. The first row owns the operation, and later copies appear as skipped with zero bytes. If the settings differ, or one eligible target path contains another, the run exits with status 1 before cleanup. Use a target selector to choose one of the overlapping rows.

> [!WARNING]
> Predefined `action:*` commands bypass quarantine (`--trash`) and run directly, resulting in irreversible deletion. System package-cache actions run via `sudo`; user-level actions (`action:uv_cache_prune`, `action:pnpm_store_prune`, `action:hf_cache_prune`, `action:nix_store_gc`, `action:flatpak_unused`, `action:trash_expire`) run as the invoking user without `sudo` (the external prune actions measure freed space on disk at run time; `action:trash_expire` pre-measures expired entries with `du`). See [docs/action-registry-governance.md](action-registry-governance.md).

## Action cross-walk

| `action:*` | `cleaner.sh` command | `cleaner.conf` target | `cleaner.1` |
|------------|---------------------|------------------------|-------------|
| `action:paccache_keep1` | `sudo paccache -rk1 --cachedir PATH` | `Pacman Cache (Keep 1)` | CONFIGURATION |
| `action:paccache_keep2` | `sudo paccache -rk2 --cachedir PATH` | (supported) | CONFIGURATION |
| `action:paccache_keep3` | `sudo paccache -rk3 --cachedir PATH` | header comment example | CONFIGURATION |
| `action:pacman_clean` | `sudo pacman -Sc --noconfirm` | `Pacman Cache (Purge All)` (commented) | CONFIGURATION |
| `action:apt_clean` | `sudo apt-get clean` | `APT Cache Clean` (commented) | CONFIGURATION |
| `action:dnf_clean` | `sudo dnf clean all` | `DNF Cache Clean` (commented) | CONFIGURATION |
| `action:zypper_clean` | `sudo zypper clean -a` | `Zypper Cache Clean` (commented) | CONFIGURATION |
| `action:apk_clean` | `sudo apk cache clean` | `APK Cache Clean` (commented) | CONFIGURATION |
| `action:uv_cache_prune` | `uv cache prune --cache-dir PATH` | `UV Cache` | CONFIGURATION |
| `action:pnpm_store_prune` | `pnpm store prune --store-dir PATH` | `PNPM Store` | CONFIGURATION |
| `action:hf_cache_prune` | `hf cache prune --yes --cache-dir PATH` | `Hugging Face Cache` | CONFIGURATION |
| `action:nix_store_gc` | `nix-store --gc` | `Nix Store` (commented) | CONFIGURATION |
| `action:flatpak_unused` | `flatpak uninstall --user --unused --assumeyes --noninteractive` | `Flatpak Unused Runtimes` | CONFIGURATION |
| `action:trash_expire` | built-in FreeDesktop Trash expiry (`info/*.trashinfo` `DeletionDate`) | `System Trash` | CONFIGURATION |

User-level actions (`action:uv_cache_prune`, `action:pnpm_store_prune`, `action:hf_cache_prune`, `action:nix_store_gc`, `action:flatpak_unused`, `action:trash_expire`) run as the invoking user without `sudo` (`uv --cache-dir`, `pnpm --store-dir`, and `hf --cache-dir` against the target's configured PATH; `nix-store --gc` against the Nix store; `flatpak uninstall --user --unused --assumeyes --noninteractive` against the user Flatpak installation; `action:trash_expire` built-in with no external binary against `PATH/info/*.trashinfo` and `PATH/files/<name>`). The external prune actions measure freed space on disk from the filesystem free-space change rather than directory `du`; `action:trash_expire` requires `MIN_AGE_DAYS > 0`, refuses symlinked, unreadable/unsearchable, or non-user-owned trash/`files`/`info` directories (and skips `.trashinfo` files not owned by the effective user), never removes a `.trashinfo` file whose `files/` entry cannot be checked or removed, and measures expired entries with `du`.

## Wildcard paths

Placeholders expand once. For example, if `HOME` is `/home/dev?`, the rule `$HOME/projects/*/build` searches only under `/home/dev?/projects`. Dollar tokens, stars, and question marks supplied by a placeholder are literal path characters.

A `PATH_EXPRESSION` containing `*` or `?` expands into **one independent target per matching directory**, each checked individually by the safety pipeline; a match nested inside an already accepted match is not emitted again:

- **Fixed depth by default**: Matches must sit at the exact depth after the literal prefix (e.g. `$HOME/src/*/build*` matches `~/src/app/build` but not `~/src/a/b/build`).
- **`**` spans nesting levels**: A `**` component matches one or more directory levels, searched at least **10 levels** (`GLOB_RECURSION_MAX_DEPTH=10`) below the literal prefix, or as deep as the pattern itself when it has more components.
- **Directories only**: Wildcard expansion matches directories (`-type d`), never individual files.
- A missing literal prefix or a pattern with no matches contributes zero targets. If traversal or sorting fails, cleaner warns once per affected config row, names its scan prefix, and continues with every complete match it received. Each match passes the usual safety checks. The plan and saved report identify the affected rows.
- **Safe path identity**: After placeholder expansion, cleaner warns and skips a wildcard row if its path is relative or its literal directory prefix resolves to `/` (such as `/*/build` or `/./*/build`). The row contributes no targets, even if a path with its literal spelling exists. Matches containing control characters (including newlines), backslashes (`\`), `|`, or leading/trailing whitespace are skipped with a warning. A discovered name that introduces an expandable placeholder token is also skipped. A pattern with no matches is not an error.

> [!WARNING]
> One wildcard line can expand to many targets. Always preview with `cleaner --dry-run` and `cleaner --list-targets` before cleaning.

Inspect the same NAME selection used by a selective cleanup without sizing caches or
checking running processes. Inventory includes all risk levels; filters use
case-sensitive literal substrings, trim comma-separated entries, and apply exclusions
after inclusions. An unmatched inclusion or exclusions leaving no targets exits `1`.

```sh
cleaner --list-targets --only-target 'NPM,Yarn' --exclude-target Yarn
cleaner --list-targets --only-target 'NPM,Yarn' --exclude-target Yarn --json
```

For shared-NAME wildcard rows, select one existing project without editing the
configuration or excluding every sibling:

```sh
cleaner --list-targets --only-path /opt/my-project --only-target 'C++ Build'
cleaner --dry-run --only-path /opt/my-project --only-target 'C++ Build' --json
cleaner --clean --trash --only-path /opt/my-project --only-target 'C++ Build'
```

`LINUX_CLEANER_ONLY_PATH=/opt/my-project` applies the same scope through the
scheduled cleanup environment file. Unset or empty means no scope. CLI
`--only-path` overrides the environment, including malformed inherited input;
its last occurrence wins. Supply one existing absolute
literal file or directory path, without line feeds. After NAME filtering, only
resolved ordinary targets equal to or below its physical path are selected on
whole components: ancestors, prefix siblings, and aliases resolving outside the
scope are excluded. Ordinary rows, `filter:cxx_build`, and `exclude:*` remain
eligible; every `action:*` row is excluded because its effects are not confined to
that path. Unresolved candidates and physical paths containing line feeds are
ineligible. Placeholder expansion preserves path bytes and rejects line feeds;
unsafe wildcard/filter rows are skipped with a warning, unsafe protection paths
abort, and an unsafe log path disables logging. Unscoped ordinary-target analysis
also aborts before cleanup if expansion fails. Unused environment values containing
line feeds do not invalidate an otherwise safe path. Inventory preserves configured paths and all risk levels; cleanup
still applies its risk, age, process, protection, and symlink guards. Existing
NAME-selection errors take precedence over no eligible PATH matches. Global
`--trash-keep-days`, `--trash-max-size`, `--trash-keep-latest`, and `--trash-free-goal` retention options, including their
environment mirrors, cannot be combined with a path scope.

## Protecting directories

To keep the cleaner out of a directory tree entirely, add a two-field `protect|PATH` line to `cleaner.conf`:

```text
protect|$HOME/Projects
protect|/opt/important
```

Any target whose canonical path equals `PATH`, lies inside `PATH`, or contains `PATH` (matched on whole path components, so `protect|/opt/a` does not match `/opt/ab`) is skipped as a whole. For example, `protect|/opt/work/app/build` prevents the `/opt/**/build*` row from cleaning that build directory while leaving sibling projects eligible.

- `PATH` supports `$HOME`, `$USER`, leading `~`, `$XDG_CACHE_HOME`, `$XDG_CONFIG_HOME`, `$XDG_DATA_HOME`, and `$XDG_STATE_HOME` (relative XDG values fall back to the spec default), must be absolute after expansion, cannot contain wildcards (`*`, `?`, `[`), and does not need to exist yet. Symlinks are resolved physically.
- Physical resolution rejects line feeds and failed existing-component resolution; a protection path that cannot be safely resolved aborts cleanup instead of weakening protection. Genuinely missing path tails remain supported.
- `protect` lines are not listed by `--list-targets` or counted as targets by `--check-config`.
- Skipped targets appear under `Protected (by config):` in the plan report, as `[PROTECTED]` under `--debug`, and with `"status": "protected"` in `--dry-run --json`.

## Layering with `include|PATH`

To add your own `protect|PATH` rules or extra targets without copying the packaged defaults (so package updates to `/etc/linux-cleaner/cleaner.conf` stay active), add a two-field `include|PATH` line:

```text
include|/etc/linux-cleaner/cleaner.conf
protect|$HOME/Projects/pinned
safe|Custom App Cache|$HOME/.cache/my-app|Custom cache|7||
```

- `PATH` supports the same safe placeholders (`$HOME`, `$USER`, `~`, `$XDG_*_HOME`), must be absolute after expansion, cannot contain wildcards (`*`, `?`, `[`), and must resolve to an existing readable regular file (no cycles, max include depth `8`).
- Missing, unreadable, non-regular, relative, glob-bearing, cyclic, or over-depth includes fail closed during config loading and `--check-config`. Errors inside an included file report `<included-file>:<lineno>:`.
- Included files merge `protect|PATH` rules and target rows in place across `--check-config`, `--list-targets`, `--doctor`, `--dry-run`, and cleanup (`**` wildcard prefix caching also spans root and included rows). `--init-config` copies the single active file, while `cleaner --init-config --overlay` generates a thin `include|<canonical-path>` overlay file automatically.

## Validation (`--check-config`)

Validate a configuration file without scanning disk usage:

```sh
cleaner --check-config --config cleaner.conf
# -> OK: 46 targets in cleaner.conf
```

Malformed lines fail with a line-numbered error (`Error: <config-file>:<lineno>: ...` or `<config-file>:<lineno>: Error: ...`).

## Example `cleaner.conf`

```text
protect|$HOME/Projects
safe|NPM Cache|$HOME/.npm/_cacache|NPM dependency cache files|0|node,npm|
safe|C++ Build Dirs|/opt/**/build*|Per-project build output|14||filter:cxx_build
medium|App Sessions|$HOME/.local/share/example-app/sessions|Old session logs, keep notes|7||exclude:notes
medium|Chromium Cache|$HOME/.cache/chromium|Chromium browser cache files|3|chromium|
medium|Pacman Cache (Keep 1)|/var/cache/pacman/pkg|Retains latest version of package cache using paccache|0||action:paccache_keep1
danger|Chromium IndexedDB|$HOME/.config/chromium/Default/IndexedDB|Site-specific database storage|30|chromium|
```
