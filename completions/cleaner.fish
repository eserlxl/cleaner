# SPDX-License-Identifier: GPL-3.0-or-later
# Fish tab completion for cleaner / cleaner.sh.

function __cleaner_sessions
  set -q HOME; and test -n "$HOME"; or return 0
  set -l quarantine_dir "$HOME/.cache/linux-cleaner/quarantine"
  test -L "$quarantine_dir"; and return 0
  test -d "$quarantine_dir"; or return 0
  for session in "$quarantine_dir/"*/ "$quarantine_dir/".*/
    set -l name (string match -rg -- '/([^/\n]+)/\z' "$session"); or continue
    if not test -L "$quarantine_dir/$name"; and not string match -q '.cleaner-stage.*' -- "$name"
      printf '%s\n' "$name"
    end
  end
end

# cleaner takes no positional arguments; options that take a file re-enable it.
complete -c cleaner -f
complete -c cleaner -o c -l config -r -F -d 'Path to a configuration file (default search order: XDG user config, then /etc/linux-cleaner/cleaner.conf, then cleaner.conf beside the script)'
complete -c cleaner -l env-file -r -F -d 'Load LINUX_CLEANER_* settings from a systemd-style KEY=value file without shell sourcing (CLI flags override; refused with --init-env)'
complete -c cleaner -o d -l dry-run -d 'Calculate and display potential space savings without deleting anything (default)'
complete -c cleaner -l clean -d 'Perform cleanup with a summary confirmation prompt'
complete -c cleaner -o i -l interactive -d 'Prompt for confirmation before cleaning each target'
complete -c cleaner -o f -l force -d 'Perform cleaning immediately without any confirmation prompts (except danger level)'
complete -c cleaner -l yes-danger -d 'Bypass manual confirmation prompt for danger risk targets'
complete -c cleaner -o t -l trash -d 'Quarantine ordinary targets. Predefined actions still delete permanently'
complete -c cleaner -o r -l risk -x -a 'safe medium danger' -d 'Max risk level to clean: safe, medium, danger (default: safe)'
complete -c cleaner -o e -l exclude -x -d 'Comma-separated glob patterns to exclude (Warning: Incorrect patterns can affect deletion semantics or exclude everything)'
complete -c cleaner -l exclude-from -r -F -d 'File of literal glob patterns to exclude, one per line (# comments and blank lines ignored; env: LINUX_CLEANER_EXCLUDE_FROM)'
complete -c cleaner -l list-sessions -d 'List quarantine sessions (read-only) and exit'
complete -c cleaner -l report -d 'Print the saved last cleanup report and exit'
complete -c cleaner -l check-health -x -d 'With --report: exit 0 only for a successful report at most SECONDS old (skips succeed); with --history: only if the newest healthy run is at most SECONDS old'
complete -c cleaner -l history -d 'With --report: print the saved run history (newest 100 runs, oldest first)'
complete -c cleaner -l list-targets -d 'List configured cleanup targets (read-only) and exit'
complete -c cleaner -l check-config -d 'Validate the configuration file (supports --json) and exit (no disk analysis)'
complete -c cleaner -l init-config -d 'Copy the active config to your user config path (never overwrites)'
complete -c cleaner -l overlay -d 'With --init-config: write a minimal include| overlay layered over the active config'
complete -c cleaner -l init-env -d 'Copy the shipped systemd timer env template to ~/.config/linux-cleaner/env (add --trash for 30d quarantine, --risk, --min-reclaim, --max-reclaim, --min-free, --free-goal, --min-interval, --min-age, --action-timeout, --max-duration, --no-sudo, --notify, --fail-fast, --quiet, --debug, --skip-actions, --lock-wait, --skip-if-locked, --trash-keep-days, --trash-max-size, --trash-keep-latest, --trash-free-goal to set those keys; never overwrites)'
complete -c cleaner -l doctor -d 'Check the runtime environment a cleanup depends on (read-only; supports --json) and exit'
complete -c cleaner -l strict -d 'With --doctor: exit 1 if any diagnostic warning is present'
complete -c cleaner -l restore -x -a 'latest (__cleaner_sessions)' -d 'Restore files from quarantine session (latest or timestamp); --dry-run previews'
complete -c cleaner -l hold-session -x -a 'latest (__cleaner_sessions)' -d 'Protect a quarantine session (latest or timestamp) from every purge, --trash-keep-days, --trash-max-size, --trash-keep-latest, and --trash-free-goal retention'
complete -c cleaner -l release-session -x -a 'latest (__cleaner_sessions)' -d 'Remove a session hold so normal purge and retention apply again'
complete -c cleaner -l only -x -d 'With --restore: restore only targets whose original path contains PATTERN; the rest stay quarantined. With --list-sessions: list only the sessions and targets it matches'
complete -c cleaner -l only-exact -x -d 'With --restore: match a literal original path from session inventory; excludes --only. With --list-sessions: list only the sessions holding that path'
complete -c cleaner -l backup-conflicts -d 'With --restore: move colliding non-symlink destinations to .pre-restore-<session> backups before restoring'
complete -c cleaner -l only-target -x -d 'With cleanup or --list-targets: select config targets whose NAME contains PATTERN'
complete -c cleaner -l only-target-exact -x -d 'With cleanup or --list-targets: select config targets whose NAME equals literal NAME'
complete -c cleaner -l retry-failed -d 'With cleanup or --list-targets: select only targets recorded as failed in the saved last cleanup report (env: LINUX_CLEANER_RETRY_FAILED)'
complete -c cleaner -l exclude-target -x -d 'With cleanup or --list-targets: skip config targets whose NAME contains PATTERN'
complete -c cleaner -l exclude-target-exact -x -d 'With cleanup or --list-targets: skip config targets whose NAME equals literal NAME'
complete -c cleaner -l only-path -r -F -d 'With cleanup or --list-targets: select ordinary targets at/below an existing absolute path; excludes action:* rows (env: LINUX_CLEANER_ONLY_PATH)'
complete -c cleaner -l exclude-path -r -F -d 'With cleanup or --list-targets: skip targets at, below, or containing an existing absolute path (env: LINUX_CLEANER_EXCLUDE_PATH)'
complete -c cleaner -l skip-actions -d 'With cleanup or --list-targets: exclude all action:* targets (env: LINUX_CLEANER_SKIP_ACTIONS)'
complete -c cleaner -l no-sudo -d 'With cleanup or --restore: never probe or invoke sudo; skip privileged paths/records cleanly (env: LINUX_CLEANER_NO_SUDO)'
complete -c cleaner -l lock-wait -x -d 'With mutating runs: wait up to 0..2147483647 seconds for the lock (default: 0; env: LINUX_CLEANER_LOCK_WAIT)'
complete -c cleaner -l skip-if-locked -d 'With mutating runs: when the lock stays busy (after any --lock-wait), print one stderr line and exit 0 without touching anything (env: LINUX_CLEANER_SKIP_IF_LOCKED)'
complete -c cleaner -l min-reclaim -x -d 'With cleanup: skip the run when the planned reclaim is below SIZE (e.g. 500M, 2G)'
complete -c cleaner -l max-reclaim -x -d 'With cleanup: skip the run when the planned reclaim exceeds SIZE (e.g. 5G, 20G; env: LINUX_CLEANER_MAX_RECLAIM)'
complete -c cleaner -l min-free -x -d 'With cleanup: skip the run when the selected filesystem (default: HOME) has at least SIZE free (e.g. 10G)'
complete -c cleaner -l min-free-path -r -F -d "Measure PATH's filesystem for --min-free and --free-goal; requires an absolute existing path and --min-free or --free-goal"
complete -c cleaner -l free-goal -x -d 'With cleanup: stop starting new targets once the selected filesystem (default: HOME) has at least SIZE free (e.g. 20G; 0 disables; env: LINUX_CLEANER_FREE_GOAL; --init-env writes it)'
complete -c cleaner -l min-interval -x -d 'With cleanup: skip the run when a successful cleanup completed within SECONDS seconds (0 disables; env: LINUX_CLEANER_MIN_INTERVAL)'
complete -c cleaner -l min-age -x -d "With cleanup: raise every ordinary target's age threshold to at least DAYS days; skips action:* rows (env: LINUX_CLEANER_MIN_AGE)"
complete -c cleaner -l action-timeout -x -d 'With cleanup: stop each action:* command after SECONDS seconds and count it failed (0: no limit; env: LINUX_CLEANER_ACTION_TIMEOUT)'
complete -c cleaner -l max-duration -x -d 'With cleanup: stop starting new targets once SECONDS seconds have elapsed (0: no limit; env: LINUX_CLEANER_MAX_DURATION)'
complete -c cleaner -l trash-keep-days -x -d 'With cleanup: purge quarantine sessions older than DAYS days after cleaning'
complete -c cleaner -l trash-max-size -x -d 'With cleanup: purge oldest quarantine sessions beyond SIZE total after cleaning (env: LINUX_CLEANER_TRASH_MAX_SIZE)'
complete -c cleaner -l trash-keep-latest -x -d 'With cleanup: purge quarantine sessions beyond the newest N after cleaning (env: LINUX_CLEANER_TRASH_KEEP_LATEST)'
complete -c cleaner -l trash-free-goal -x -d 'With cleanup: purge the oldest older quarantine sessions after cleaning until the quarantine filesystem has about SIZE free, never the session this run creates (0 disables; env: LINUX_CLEANER_TRASH_FREE_GOAL; --init-env writes it)'
complete -c cleaner -l purge-sessions -x -a 'latest all older-than: max-size: free-goal: keep-latest: (__cleaner_sessions)' -d 'Permanently delete quarantine session(s) to reclaim space (latest, all, older-than:DAYS, max-size:SIZE, free-goal:SIZE, keep-latest:N, or timestamp); --dry-run previews. Irreversible'
complete -c cleaner -l allow-outside-home -d 'Deprecated no-op; targets outside HOME are always allowed'
complete -c cleaner -l log -r -F -d 'Append an operation log (opt-in, off by default; kept under your HOME)'
complete -c cleaner -l log-max-size -x -d 'With --log: rotate the log to <log>.1 once it reaches SIZE bytes (0 disables; env: LINUX_CLEANER_LOG_MAX_SIZE)'
complete -c cleaner -l log-format -x -a 'text json' -d 'With --log: format of operation log entries: text (default) or json (NDJSON; env: LINUX_CLEANER_LOG_FORMAT)'
complete -c cleaner -o q -l quiet -d 'Suppress per-target status lines; keep errors, totals, and final summary'
complete -c cleaner -l debug -d 'Show per-target FOUND, CLEAN and PROTECTED lines (suppressed by default; overridden by --quiet)'
complete -c cleaner -l show-matches -d 'List eligible paths under each ordinary target in a dry run (text, or a matches array per --json target; --quiet hides the text list)'
complete -c cleaner -l exit-code -d 'Dry-run only: exit 2 if cleanup would run, 0 if it would skip (errors: 1)'
complete -c cleaner -l notify -d 'With cleanup: send a desktop notification summarizing the result (no-op on dry-run; env: LINUX_CLEANER_NOTIFY)'
complete -c cleaner -l fail-fast -d 'With cleanup: stop after the first failed target and skip inline retention (env: LINUX_CLEANER_FAIL_FAST)'
complete -c cleaner -l json -d 'Emit machine-readable JSON (--dry-run summary, cleanup-run result with --clean/--force (not --interactive), --restore --dry-run preview, --purge-sessions --dry-run preview or forced result (-f/--force on the command line), --list-targets inventory, --list-sessions inventory, --report summary, --doctor checklist, or --check-config summary)'
complete -c cleaner -o h -l help -d 'Display this help message and exit'
complete -c cleaner -o V -l version -d 'Print the tool version and exit'

complete -c cleaner.sh -w cleaner
