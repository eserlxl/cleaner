#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later

# Linux Cache and Temp File Cleaner
# A script to safely clean unnecessary files and folders.

set -euo pipefail

# Elapsed time for the result report. $SECONDS is seconds since this shell started.
CLEANER_START_SECONDS=$SECONDS

# Keep the caller's TMOUT for interactive prompts, and unset it for internal
# reads when writable; a readonly TMOUT must never abort startup.
CALLER_TMOUT=${TMOUT:-}
if (unset TMOUT) 2>/dev/null; then unset TMOUT; fi

# Determine script directory to find the default configuration file
SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Config resolution: an explicit -c/--config wins; otherwise the default is
# resolved by search order (XDG user > /etc > dev checkout) after arg parsing.
CONFIG_FILE=""

# Single source of truth for the tool version (semantic version).
readonly VERSION="1.12.0"

# Colors for terminal output
if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
  GREEN=$'\033[0;32m'
  RED=$'\033[0;31m'
  YELLOW=$'\033[1;33m'
  BLUE=$'\033[0;34m'
  BOLD=$'\033[1m'
  NC=$'\033[0m' # No Color
else
  GREEN=''
  RED=''
  YELLOW=''
  BLUE=''
  BOLD=''
  NC=''
fi

# Print helper usage information
show_usage() {
  cat << EOF
Usage: $(basename "$0") [OPTIONS]

Safely clean cache and temporary files defined in a configuration file.

Options:
  -c, --config FILE          Path to a configuration file (default search order: XDG user config, then /etc/linux-cleaner/cleaner.conf, then cleaner.conf beside the script).
  --env-file FILE            Load LINUX_CLEANER_* settings from a systemd-style KEY=value file without shell sourcing (CLI flags override; refused with --init-env).
  -d, --dry-run              Calculate and display potential space savings without deleting anything (default).
  --clean                    Perform cleanup with a summary confirmation prompt.
  -i, --interactive          Prompt for confirmation before cleaning each target.
  -f, --force                Perform cleaning immediately without any confirmation prompts (except danger level).
  --yes-danger               Bypass manual confirmation prompt for danger risk targets.
  -t, --trash                Quarantine ordinary targets. Predefined actions still delete permanently.
  -r, --risk LEVEL           Max risk level to clean: safe, medium, danger (default: safe).
  -e, --exclude PATTERNS     Comma-separated glob patterns to exclude (Warning: Incorrect patterns can affect deletion semantics or exclude everything).
  --exclude-from FILE        File of literal glob patterns to exclude, one per line (# comments and blank lines ignored; env: LINUX_CLEANER_EXCLUDE_FROM).
  --list-sessions            List quarantine sessions (read-only) and exit.
  --report                   Print the saved last cleanup report and exit.
  --check-health SECONDS     With --report: exit 0 only for a successful report at most SECONDS old (skips succeed);
                             with --history: only if the newest healthy run is at most SECONDS old.
  --history                  With --report: print the saved run history (newest 100 runs, oldest first).
  --list-targets             List configured cleanup targets (read-only) and exit.
  --check-config             Validate the configuration file (supports --json) and exit (no disk analysis).
  --init-config              Copy the active config to your user config path (never overwrites).
  --overlay                  With --init-config: write a minimal include| overlay layered over the active config.
  --init-env                 Copy the shipped systemd timer env template to ~/.config/linux-cleaner/env (add --trash for 30d quarantine, --risk, --min-reclaim, --max-reclaim, --min-free, --free-goal, --min-interval, --min-age, --action-timeout, --max-duration, --no-sudo, --notify, --fail-fast, --quiet, --debug, --skip-actions, --lock-wait, --skip-if-locked, --trash-keep-days, --trash-max-size, --trash-keep-latest, --trash-free-goal to set those keys; never overwrites).
  --doctor                   Check the runtime environment a cleanup depends on (read-only; supports --json) and exit.
  --strict                   With --doctor: exit 1 if any diagnostic warning is present.
  --restore SESSION          Restore files from quarantine session (latest or timestamp); --dry-run previews.
  --hold-session SESSION     Protect a quarantine session (latest or timestamp) from every purge, --trash-keep-days, --trash-max-size, --trash-keep-latest, and --trash-free-goal retention.
  --release-session SESSION  Remove a session hold so normal purge and retention apply again.
  --only PATTERN             With --restore: restore only targets whose original path contains PATTERN; the rest stay quarantined. With --list-sessions: list only the sessions and targets it matches.
  --only-exact PATH          With --restore: match a literal original path from session inventory; excludes --only. With --list-sessions: list only the sessions holding that path.
  --backup-conflicts         With --restore: move colliding non-symlink destinations to .pre-restore-<session> backups before restoring.
  --only-target PATTERN      With cleanup or --list-targets: select config targets whose NAME contains PATTERN.
  --only-target-exact NAME   With cleanup or --list-targets: select config targets whose NAME equals literal NAME.
  --retry-failed             With cleanup or --list-targets: select only targets recorded as failed in the saved last cleanup report (env: LINUX_CLEANER_RETRY_FAILED).
  --exclude-target PATTERN   With cleanup or --list-targets: skip config targets whose NAME contains PATTERN.
  --exclude-target-exact NAME With cleanup or --list-targets: skip config targets whose NAME equals literal NAME.
  --only-path PATH           With cleanup or --list-targets: select ordinary targets at/below an existing absolute path; excludes action:* rows (env: LINUX_CLEANER_ONLY_PATH).
  --exclude-path PATH        With cleanup or --list-targets: skip targets at, below, or containing an existing absolute path (env: LINUX_CLEANER_EXCLUDE_PATH).
  --skip-actions             With cleanup or --list-targets: exclude all action:* targets (env: LINUX_CLEANER_SKIP_ACTIONS).
  --no-sudo                  With cleanup or --restore: never probe or invoke sudo; skip privileged paths/records cleanly (env: LINUX_CLEANER_NO_SUDO).
  --lock-wait SECONDS        With mutating runs: wait up to 0..2147483647 seconds for the lock (default: 0; env: LINUX_CLEANER_LOCK_WAIT).
  --skip-if-locked           With mutating runs: when the lock stays busy (after any --lock-wait), print one stderr line and exit 0 without touching anything (env: LINUX_CLEANER_SKIP_IF_LOCKED).
  --min-reclaim SIZE         With cleanup: skip the run when the planned reclaim is below SIZE (e.g. 500M, 2G).
  --max-reclaim SIZE         With cleanup: skip the run when the planned reclaim exceeds SIZE (e.g. 5G, 20G; env: LINUX_CLEANER_MAX_RECLAIM).
  --min-free SIZE            With cleanup: skip the run when the selected filesystem (default: HOME) has at least SIZE free (e.g. 10G).
  --min-free-path PATH       Measure PATH's filesystem for --min-free and --free-goal; requires an absolute existing path and --min-free or --free-goal.
  --free-goal SIZE           With cleanup: stop starting new targets once the selected filesystem (default: HOME) has at least SIZE free (e.g. 20G; 0 disables; env: LINUX_CLEANER_FREE_GOAL; --init-env writes it).
  --min-interval SECONDS     With cleanup: skip the run when a successful cleanup completed within SECONDS seconds (0 disables; env: LINUX_CLEANER_MIN_INTERVAL).
  --min-age DAYS             With cleanup: raise every ordinary target's age threshold to at least DAYS days; skips action:* rows (env: LINUX_CLEANER_MIN_AGE).
  --action-timeout SECONDS   With cleanup: stop each action:* command after SECONDS seconds and count it failed (0: no limit; env: LINUX_CLEANER_ACTION_TIMEOUT).
  --max-duration SECONDS     With cleanup: stop starting new targets once SECONDS seconds have elapsed (0: no limit; env: LINUX_CLEANER_MAX_DURATION).
  --trash-keep-days DAYS     With cleanup: purge quarantine sessions older than DAYS days after cleaning.
  --trash-max-size SIZE      With cleanup: purge oldest quarantine sessions beyond SIZE total after cleaning (env: LINUX_CLEANER_TRASH_MAX_SIZE).
  --trash-keep-latest N      With cleanup: purge quarantine sessions beyond the newest N after cleaning (env: LINUX_CLEANER_TRASH_KEEP_LATEST).
  --trash-free-goal SIZE     With cleanup: purge the oldest older quarantine sessions after cleaning until the quarantine filesystem has about SIZE free, never the session this run creates (0 disables; env: LINUX_CLEANER_TRASH_FREE_GOAL; --init-env writes it).
  --purge-sessions SESSION   Permanently delete quarantine session(s) to reclaim space (latest, all, older-than:DAYS, max-size:SIZE, free-goal:SIZE, keep-latest:N, or timestamp); --dry-run previews. Irreversible.
  --allow-outside-home       Deprecated no-op; targets outside HOME are always allowed.
  --log [FILE]               Append an operation log (opt-in, off by default; kept under your HOME).
  --log-max-size SIZE        With --log: rotate the log to <log>.1 once it reaches SIZE bytes (0 disables; env: LINUX_CLEANER_LOG_MAX_SIZE).
  --log-format FORMAT        With --log: format of operation log entries: text (default) or json (NDJSON; env: LINUX_CLEANER_LOG_FORMAT).
  -q, --quiet                Suppress per-target status lines; keep errors, totals, and final summary.
  --debug                    Show per-target FOUND, CLEAN and PROTECTED lines (suppressed by default; overridden by --quiet).
  --show-matches             List eligible paths under each ordinary target in a dry run (text, or a matches array per --json target; --quiet hides the text list).
  --exit-code                Dry-run only: exit 2 if cleanup would run, 0 if it would skip (errors: 1).
  --notify                   With cleanup: send a desktop notification summarizing the result (no-op on dry-run; env: LINUX_CLEANER_NOTIFY).
  --fail-fast                With cleanup: stop after the first failed target and skip inline retention (env: LINUX_CLEANER_FAIL_FAST).
  --json                     Emit machine-readable JSON (--dry-run summary, cleanup-run result with --clean/--force (not --interactive), --restore --dry-run preview, --purge-sessions --dry-run preview or forced result (-f/--force on the command line), --list-targets inventory, --list-sessions inventory, --report summary, --doctor checklist, or --check-config summary).
  -h, --help                 Display this help message and exit.
  -V, --version              Print the tool version and exit.
EOF
}

# Default flags
DRY_RUN=true
DRY_RUN_EXPLICIT=false
# Set by any -d/--dry-run on the command line, even one a later -f/--force overrides:
# a --json real purge must not start from a command line that also asked for a preview.
DRY_RUN_CLI_SEEN=false
CLEAN_EXPLICIT=false
INTERACTIVE=false
# Whether the run started on a terminal: sudo may prompt only then (ensure_sudo).
STDIN_WAS_TTY=false
[[ -t 0 ]] && STDIN_WAS_TTY=true
FORCE=false
# Set only by -f/--force: a preview gate must not refuse an inherited LINUX_CLEANER_FORCE.
FORCE_CLI=false
YES_DANGER=false
QUIET=false
QUIET_CLI=false
DEBUG=false
DEBUG_CLI=false
SHOW_MATCHES=false
EXIT_CODE=false
NOTIFY=false
# Only the flag is refused outside cleanup; an inherited mirror is ignored there.
NOTIFY_CLI=false
NOTIFY_SENT=false
# Env-only (LINUX_CLEANER_PREVIEW_NOTIFY): a cleanup dry run notifies when a cleanup is due.
PREVIEW_NOTIFY=false
FAIL_FAST=false
FAIL_FAST_CLI=false
SKIP_ACTIONS=false
SKIP_ACTIONS_CLI=false
NO_SUDO=false
NO_SUDO_CLI=false
JSON_OUTPUT=false
# Set only by --json: an inherited LINUX_CLEANER_JSON never turns a real purge into a JSON run.
JSON_CLI=false
# --json on a mutating cleanup run: fd holding the original stdout, set once stdout moves to stderr.
JSON_RESULT_FD=""
JSON_RESULT_EMITTED=false
# Set when this run saved last-report.txt, so the --json result never shows an older run.
LAST_REPORT_WRITTEN=false
# Timestamp of the final report this run saved; the run history record reuses it.
LAST_REPORT_SAVED_AT=""
# The run history gets at most one record per run, however many exits save a report.
HISTORY_APPENDED=false
TRASH_MODE=false
TRASH_CLI=false
MAX_RISK="safe"
# Set by the flag itself, so --init-env writes only what its own flags asked for.
RISK_CLI=false
YES_DANGER_CLI=false
EXCLUDE_PATTERNS=""
EXCLUDE_CLI=false
EXCLUDE_FROM=""
EXCLUDE_FROM_CLI=false
EXCLUDE_FROM_PATTERNS=()
TARGET_EXCLUDE_ACTIVE=false
RESTORE_TARGET=""
RESTORE_ONLY=""
RESTORE_ONLY_MODE="--only"
BACKUP_CONFLICTS=false
HOLD_TARGET=""
RELEASE_TARGET=""
ONLY_TARGET=""
ONLY_TARGET_EXACT=""
RETRY_FAILED=false
RETRY_FAILED_CLI=false
declare -A RETRY_FAILED_SET=()
declare -A RETRY_FAILED_MATCHED=()
RETRY_FAILED_LIST=()
declare -A BUDGET_RESUME_SET=()
EXCLUDE_TARGET=""
EXCLUDE_TARGET_EXACT=""
ONLY_TARGET_CLI=false
ONLY_TARGET_EXACT_CLI=false
EXCLUDE_TARGET_CLI=false
EXCLUDE_TARGET_EXACT_CLI=false
ONLY_PATH=""
ONLY_PATH_CANONICAL=""
EXCLUDE_PATH=""
EXCLUDE_PATH_CANONICAL=""
MIN_RECLAIM=""
MIN_RECLAIM_BYTES=0
MIN_RECLAIM_CLI=false
MAX_RECLAIM=""
MAX_RECLAIM_BYTES=0
MAX_RECLAIM_CLI=false
MIN_FREE=""
MIN_FREE_BYTES=0
MIN_FREE_PATH=""
MIN_FREE_CLI=false
MIN_FREE_PATH_CLI=false
FREE_GOAL=""
FREE_GOAL_BYTES=0
FREE_GOAL_CLI=false
MIN_INTERVAL=""
MIN_INTERVAL_CLI=false
MIN_AGE_OVERRIDE=""
MIN_AGE_CLI=false
ACTION_TIMEOUT=""
ACTION_TIMEOUT_CLI=false
MAX_DURATION=""
MAX_DURATION_CLI=false
TRASH_KEEP_DAYS=""
TRASH_MAX_SIZE=""
TRASH_KEEP_LATEST=""
TRASH_FREE_GOAL=""
TRASH_FREE_GOAL_BYTES=0
TRASH_KEEP_DAYS_CLI=false
TRASH_MAX_SIZE_CLI=false
TRASH_KEEP_LATEST_CLI=false
TRASH_FREE_GOAL_CLI=false
# Inline --trash-free-goal retention sets this to the session name this run created,
# so the free-goal selector neither counts nor purges it.
PURGE_KEEP_SESSION=""
LOCK_WAIT="0"
LOCK_WAIT_CLI=false
SKIP_IF_LOCKED=false
SKIP_IF_LOCKED_CLI=false
CLEANER_LOCK_HELD=false
PURGE_TARGET=""
LIST_SESSIONS=false
LIST_TARGETS=false
CHECK_CONFIG=false
INIT_CONFIG=false
INIT_OVERLAY=false
INIT_ENV=false
DOCTOR=false
DOCTOR_STRICT=false
CONFIG_DISCOVERED=false
CONFIG_EXPLICIT=false
CONFIG_CLI=false
ENV_FILE=""
ENV_FILE_CLI=false
REPORT=false
HISTORY=false
CHECK_HEALTH=""
PLAN_REPORT_TEXT=""
RESULT_REPORT_TEXT=""
RESULT_FAILED_TARGETS=()
# Names of the targets a --max-duration budget stop or a --free-goal stop left
# unattempted (deduplicated).
RESULT_NOT_ATTEMPTED_TARGETS=()

# Set by any operation that was attempted and failed (a delete, a quarantine move,
# a predefined action, a purge). The tool exits non-zero when it is set, per the
# contract in cleaner.1 ("non-zero on ... a failed operation") -- an unattended run
# must be able to detect a failure it only printed to stderr. Deliberate skips (a
# declined danger target, a blocked process, an unsafe path, a target whose root
# privileges are not available, an action whose binary
# is absent) are not failures and leave this false.
OPERATION_FAILED=false
RETENTION_FAILED=false
CLEANUP_METRICS_WRITTEN=false
CLEANUP_METRICS_ARMED=false
CLEANUP_EXIT_OK=false
unset _PAYLOAD_MOVE_PY_ONELINE _QUARANTINE_SESSION_PY _SUDO_HAS_PYTHON3 _SUDO_MV_LACKS_NO_COPY QUARANTINE_STAGE_WARNED
_QU_META_TMP=""
_MV_LACKS_NO_COPY=""
_SUDO_HAS_PYTHON3=""
QUARANTINE_STAGE_WARNED=false
_QUARANTINE_BASE_FD=""
_QUARANTINE_BASE_ID=""
_QUARANTINE_BASE_PHYS=""
_QUARANTINE_SESSION_FD=""
_QUARANTINE_SESSION_ID=""
_QUARANTINE_SESSION_NAME=""
_QUARANTINE_SESSION_PATH=""
_QUARANTINE_PROC_FD_OK=false

# Operation log (opt-in, OFF by default). Enable via --log or by setting the
# LINUX_CLEANER_LOG environment variable. The log lives under $HOME (see the
# writer). When disabled, no log file is created or written.
LOG_ENABLED=false
LOG_CLI=false
LOG_FILE=""
LOG_MAX_SIZE=""
LOG_MAX_SIZE_CLI=false
LOG_MAX_SIZE_BYTES=0
LOG_FORMAT=""
LOG_FORMAT_CLI=false

# Single source of truth for every LINUX_CLEANER_* key read by cleaner.sh
# (used by --doctor when auditing systemd EnvironmentFiles).
readonly -a CLEANER_KNOWN_ENV_KEYS=(
  LINUX_CLEANER_CONFIG
  LINUX_CLEANER_LOG
  LINUX_CLEANER_LOG_MAX_SIZE
  LINUX_CLEANER_LOG_FORMAT
  LINUX_CLEANER_QUIET
  LINUX_CLEANER_DEBUG
  LINUX_CLEANER_NOTIFY
  LINUX_CLEANER_FAIL_FAST
  LINUX_CLEANER_SKIP_ACTIONS
  LINUX_CLEANER_NO_SUDO
  LINUX_CLEANER_LOCK_WAIT
  LINUX_CLEANER_SKIP_IF_LOCKED
  LINUX_CLEANER_JSON
  LINUX_CLEANER_ONLY_TARGET
  LINUX_CLEANER_ONLY_TARGET_EXACT
  LINUX_CLEANER_RETRY_FAILED
  LINUX_CLEANER_EXCLUDE_TARGET
  LINUX_CLEANER_EXCLUDE_TARGET_EXACT
  LINUX_CLEANER_ONLY_PATH
  LINUX_CLEANER_EXCLUDE_PATH
  LINUX_CLEANER_MIN_RECLAIM
  LINUX_CLEANER_MAX_RECLAIM
  LINUX_CLEANER_MIN_FREE
  LINUX_CLEANER_MIN_FREE_PATH
  LINUX_CLEANER_FREE_GOAL
  LINUX_CLEANER_MIN_INTERVAL
  LINUX_CLEANER_MIN_AGE
  LINUX_CLEANER_ACTION_TIMEOUT
  LINUX_CLEANER_MAX_DURATION
  LINUX_CLEANER_TRASH_KEEP_DAYS
  LINUX_CLEANER_TRASH_MAX_SIZE
  LINUX_CLEANER_TRASH_KEEP_LATEST
  LINUX_CLEANER_TRASH_FREE_GOAL
  LINUX_CLEANER_RISK
  LINUX_CLEANER_TRASH
  LINUX_CLEANER_EXCLUDE
  LINUX_CLEANER_EXCLUDE_FROM
  LINUX_CLEANER_FORCE
  LINUX_CLEANER_YES_DANGER
  LINUX_CLEANER_METRICS_FILE
  LINUX_CLEANER_PREVIEW_METRICS_FILE
  LINUX_CLEANER_PREVIEW_NOTIFY
  LINUX_CLEANER_ALLOW_OUTSIDE_HOME
)

# Boolean subset of CLEANER_KNOWN_ENV_KEYS (valid values: empty or
# 0|false|FALSE|no|NO|1|true|TRUE|yes|YES).
readonly -a CLEANER_BOOLEAN_ENV_KEYS=(
  LINUX_CLEANER_QUIET
  LINUX_CLEANER_DEBUG
  LINUX_CLEANER_NOTIFY
  LINUX_CLEANER_FAIL_FAST
  LINUX_CLEANER_SKIP_ACTIONS
  LINUX_CLEANER_NO_SUDO
  LINUX_CLEANER_SKIP_IF_LOCKED
  LINUX_CLEANER_JSON
  LINUX_CLEANER_RETRY_FAILED
  LINUX_CLEANER_TRASH
  LINUX_CLEANER_FORCE
  LINUX_CLEANER_YES_DANGER
  LINUX_CLEANER_PREVIEW_NOTIFY
  LINUX_CLEANER_ALLOW_OUTSIDE_HOME
)

# Trim leading/trailing whitespace from arg 2 into the variable named by arg 1.
trim_to() {
  local trimmed="$2"
  if [[ "$trimmed" == [[:space:]]* ]]; then
    trimmed="${trimmed#"${trimmed%%[![:space:]]*}"}"
  fi
  if [[ "$trimmed" == *[[:space:]] ]]; then
    trimmed="${trimmed%"${trimmed##*[![:space:]]}"}"
  fi
  printf -v "$1" '%s' "$trimmed"
}

# Read an interactive confirmation reply, honoring a positive caller TMOUT.
# Any timeout (> 128) clears the reply so partial input counts as "no".
read_confirmation_reply() {
  local -n _rcr_reply="$1"
  local _rcr_rc=0
  _rcr_reply=""
  # Bash read -t keeps microseconds only: a positive value below 1us would poll (-t 0).
  if [[ "$CALLER_TMOUT" =~ ^\+?([0123456789]*[123456789][0123456789]*([.][0123456789]*)?|0*[.][0123456789]{0,5}[123456789][0123456789]*)$ ]]; then
    read -r -t "$CALLER_TMOUT" _rcr_reply || _rcr_rc=$?
  else
    read -r _rcr_reply || _rcr_rc=$?
  fi
  if (( _rcr_rc > 128 )); then
    _rcr_reply=""
  fi
}

# Decode one logical EnvironmentFile value. Physical lines include their endings
# so a quoted newline (even at EOF) survives. Leave the line number at its end.
unquote_env_value() {
  local -n _uv_out=$1 _uv_lines=$3 _uv_lineno=$4
  local _uv_text=$2 _uv_state=leading _uv_literal _uv_char
  _uv_out=""
  while true; do
    while [[ -n "$_uv_text" ]]; do
      if [[ "$_uv_state" == leading ]]; then
        _uv_text=${_uv_text#"${_uv_text%%[![:blank:]]*}"}
        case "${_uv_text:0:1}" in
          "'"|'"')
            _uv_state=${_uv_text:0:1}
            _uv_text=${_uv_text:1}
            continue
            ;;
          *) _uv_state=unquoted ;;
        esac
      fi
      # Consume the literal text up to a closing quote, escape, or line ending.
      case "$_uv_state" in
        "'") _uv_literal=${_uv_text%%\'*} ;;
        '"') _uv_literal=${_uv_text%%[\"\\]*} ;;
        unquoted) _uv_literal=${_uv_text%%[\\$'\r\n']*} ;;
      esac
      _uv_text=${_uv_text:${#_uv_literal}}
      if [[ "$_uv_state" == unquoted && "$_uv_text" != \\* ]]; then
        _uv_out+=${_uv_literal%"${_uv_literal##*[![:blank:]]}"}
        return 0
      fi
      _uv_out+="$_uv_literal"
      case "$_uv_text" in
        '') break ;; # Still quoted across the physical line ending.
        \\*)
          _uv_char=${_uv_text:1:1}
          _uv_text=${_uv_text:2}
          case "$_uv_char" in
            ''|$'\n') ;;
            '"'|\\|'$'|'`') _uv_out+="$_uv_char" ;;
            *)
              if [[ "$_uv_state" == '"' ]]; then
                _uv_out+="\\$_uv_char"
              elif [[ "$_uv_char" != $'\r' ]]; then
                _uv_out+="$_uv_char"
              fi
              ;;
          esac
          ;;
        *) # Closing quote. Another quoted segment may follow.
          _uv_state=leading
          _uv_text=${_uv_text:1}
          ;;
      esac
    done
    (( _uv_lineno < ${#_uv_lines[@]} )) || return 0
    _uv_text=${_uv_lines[_uv_lineno]}
    ((++_uv_lineno))
  done
}

# Read requested LINUX_CLEANER_* entries from a systemd EnvironmentFile (last wins).
# When an optional third array name is given, record every unrecognized
# LINUX_CLEANER_* key (deduplicated, preserving first-seen order).
# The optional fourth map records a requested key's starting line, or 0 if repeated.
# An absent key stays unset, so even empty assignments can override ambient env.
# For template edits the fifth array collects start:end ranges of multiline values.
read_systemd_env_file() {
  local LC_ALL=C _rs_file="$1" _rs_line _rs_key _rs_val _rs_start _rs_lineno=0
  local _rs_assignment='^[[:blank:]]*([^[:blank:]#;][^=]*)='
  local _rs_text _rs_rc=0 _rs_track_unknown=false _rs_track_assigned=false
  local -a _rs_lines=()
  local -n _rs_out="$2"
  local -A _rs_seen_unknown=()
  if [[ $# -ge 3 && -n "$3" ]]; then
    local -n _rs_unknown="$3"
    _rs_track_unknown=true
  fi
  if [[ $# -ge 4 && -n "$4" ]]; then
    local -n _rs_assigned="$4"
    _rs_track_assigned=true
  fi
  if [[ -n "${5:-}" ]]; then
    local -n _rs_ranges=$5
  fi
  # Read the same bytes we validate. Bash line reads silently drop NULs, and
  # a bare CR could hide another assignment on a single line of the template.
  _rs_text=$(cat -- "$_rs_file" | {
    _rs_rc=0
    IFS= read -r -d '' _rs_line || _rs_rc=$?
    (( _rs_rc == 1 )) || exit 1
    printf '%s.' "$_rs_line"
  }) || return 1
  _rs_text=${_rs_text%.}
  if [[ "${_rs_text//$'\r\n'/}" == *$'\r'* ]]; then return 1; fi
  mapfile _rs_lines < <(printf '%s' "$_rs_text") || return 1
  while (( _rs_lineno < ${#_rs_lines[@]} )); do
    _rs_line=${_rs_lines[_rs_lineno]}
    ((++_rs_lineno))
    [[ "$_rs_line" =~ $_rs_assignment ]] || continue
    _rs_key=${BASH_REMATCH[1]}
    _rs_key=${_rs_key%"${_rs_key##*[![:blank:]]}"}
    _rs_start=$_rs_lineno
    # Even an unrelated key owns all of its continuation lines.
    unquote_env_value _rs_val "${_rs_line:${#BASH_REMATCH[0]}}" _rs_lines _rs_lineno
    if [[ -n "${5:-}" && $_rs_start -lt $_rs_lineno ]]; then
      _rs_ranges+=("$_rs_start:$_rs_lineno")
    fi
    [[ "$_rs_key" =~ ^LINUX_CLEANER_[ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_]*$ ]] || continue
    if [[ -n "${_rs_out[$_rs_key]+set}" ]]; then
      _rs_out["$_rs_key"]="$_rs_val"
      if [[ "$_rs_track_assigned" == true ]]; then
        if [[ -n "${_rs_assigned[$_rs_key]+set}" ]]; then
          _rs_assigned["$_rs_key"]=0
        else
          _rs_assigned["$_rs_key"]=$_rs_start
        fi
      fi
    elif [[ "$_rs_track_unknown" == true && -z "${_rs_seen_unknown[$_rs_key]+set}" ]]; then
      _rs_seen_unknown["$_rs_key"]=1
      _rs_unknown+=("$_rs_key")
    fi
  done
}

# A missing value must not swallow the next flag: "-e $EMPTY --dry-run" would
# otherwise turn the requested preview into a cleanup. Other single-dash values
# stay valid (target NAMEs such as "-n" or "-e" are supported); only -d is refused.
require_non_option_value() {
  local flag="$1" val="$2"
  if [[ "$val" =~ ^--[[:alpha:]] || "$val" == -d ]]; then
    printf '%b%s%b\n' "$RED" "Error: $flag requires a value, got option '$val'." "$NC" >&2
    exit 1
  fi
}

# Load recognized LINUX_CLEANER_* variables from a systemd-style KEY=value file
# without shell sourcing. Overrides ambient values of assigned keys; warns once
# on stderr per unrecognized LINUX_CLEANER_* key or invalid assigned boolean
# value; ignores assignments to other variables.
load_cli_env_file() {
  local _ef_path="$1" _ef_key="" _ef_unk=""
  if [[ "$_ef_path" == *$'\n'* ]]; then
    echo -e "${RED}Error: --env-file path cannot contain line feeds.${NC}" >&2
    exit 1
  fi
  if [[ -d "$_ef_path" ]]; then
    printf '%b%s%b\n' "$RED" "Error: --env-file path '$_ef_path' is a directory, expected a regular file." "$NC" >&2
    exit 1
  fi
  if [[ ! -e "$_ef_path" ]]; then
    printf '%b%s%b\n' "$RED" "Error: --env-file file '$_ef_path' does not exist." "$NC" >&2
    exit 1
  fi
  if [[ ! -f "$_ef_path" ]]; then
    printf '%b%s%b\n' "$RED" "Error: --env-file path '$_ef_path' must be a regular file." "$NC" >&2
    exit 1
  fi
  if [[ ! -r "$_ef_path" ]]; then
    printf '%b%s%b\n' "$RED" "Error: --env-file file '$_ef_path' is not readable." "$NC" >&2
    exit 1
  fi
  local -A _ef_vars=() _ef_assigned=()
  local -a _ef_unknown=()
  for _ef_key in "${CLEANER_KNOWN_ENV_KEYS[@]}"; do
    _ef_vars["$_ef_key"]=""
  done
  if ! read_systemd_env_file "$_ef_path" _ef_vars _ef_unknown _ef_assigned; then
    printf '%b%s%b\n' "$RED" "Error: Failed to read --env-file '$_ef_path'." "$NC" >&2
    exit 1
  fi
  for _ef_key in "${CLEANER_KNOWN_ENV_KEYS[@]}"; do
    if [[ -n "${_ef_assigned[$_ef_key]+set}" ]]; then
      declare -gx -- "${_ef_key}=${_ef_vars[$_ef_key]}"
    fi
  done
  for _ef_key in "${CLEANER_BOOLEAN_ENV_KEYS[@]}"; do
    if [[ -n "${_ef_assigned[$_ef_key]+set}" ]]; then
      case "${_ef_vars[$_ef_key]}" in
        ""|0|false|FALSE|no|NO|1|true|TRUE|yes|YES) ;;
        *)
          echo "Warning: --env-file '$_ef_path': ignoring invalid boolean value for '$_ef_key'." >&2
          ;;
      esac
    fi
  done
  for _ef_unk in "${_ef_unknown[@]}"; do
    echo "Warning: --env-file '$_ef_path': ignoring unknown key '$_ef_unk'." >&2
  done
}

# Pre-scan argv for --env-file before reading LINUX_CLEANER_* env mirrors so the
# file overrides ambient env while explicit CLI flags still win over both.
# Keep the other explicit arguments for replay with --clean and the loaded profile.
_pre_args=("$@")
_pre_i=0
_pre_argc=${#_pre_args[@]}
_pre_init_env=false
_pre_info=false
while (( _pre_i < _pre_argc )); do
  _pre_tok="${_pre_args[_pre_i]}"
  case "$_pre_tok" in
    # --help and --version print and exit at once; they must never open an env file.
    -h|--help|-V|--version)
      _pre_info=true
      break
      ;;
    --env-file)
      if [[ "$ENV_FILE_CLI" == true ]]; then
        echo -e "${RED}Error: --env-file cannot be specified more than once.${NC}" >&2
        exit 1
      fi
      if (( _pre_i + 1 >= _pre_argc )) || [[ -z "${_pre_args[_pre_i + 1]}" ]]; then
        echo -e "${RED}Error: --env-file requires a file path argument.${NC}" >&2
        exit 1
      fi
      require_non_option_value "$_pre_tok" "${_pre_args[_pre_i + 1]}"
      ENV_FILE="${_pre_args[_pre_i + 1]}"
      ENV_FILE_CLI=true
      unset '_pre_args[_pre_i]' '_pre_args[_pre_i + 1]'
      _pre_i=$((_pre_i + 2))
      ;;
    -d|--dry-run|--clean|--show-matches|--exit-code)
      unset '_pre_args[_pre_i]'
      _pre_i=$((_pre_i + 1))
      ;;
    --init-env)
      _pre_init_env=true
      _pre_i=$((_pre_i + 1))
      ;;
    -c|--config|-r|--risk|-e|--exclude|--exclude-from|--restore|--hold-session|--release-session|--only|--only-exact|--only-target|--only-target-exact|--exclude-target|--exclude-target-exact|--only-path|--exclude-path|--lock-wait|--min-reclaim|--max-reclaim|--min-free|--min-free-path|--free-goal|--min-interval|--min-age|--action-timeout|--max-duration|--trash-keep-days|--trash-max-size|--trash-keep-latest|--trash-free-goal|--purge-sessions|--log-max-size|--log-format|--check-health)
      _pre_i=$((_pre_i + 2))
      ;;
    --log)
      if (( _pre_i + 1 < _pre_argc )) && [[ -n "${_pre_args[_pre_i + 1]}" && "${_pre_args[_pre_i + 1]}" != -* ]]; then
        _pre_i=$((_pre_i + 2))
      else
        _pre_i=$((_pre_i + 1))
      fi
      ;;
    *)
      _pre_i=$((_pre_i + 1))
      ;;
  esac
done
if [[ "$ENV_FILE_CLI" == true && "$_pre_info" != true ]]; then
  if [[ "$_pre_init_env" == true ]]; then
    echo -e "${RED}Error: --env-file cannot be combined with --init-env.${NC}" >&2
    exit 1
  fi
  load_cli_env_file "$ENV_FILE"
  env_file_apply_args=("${_pre_args[@]}")
fi
unset _pre_args _pre_i _pre_argc _pre_init_env _pre_info _pre_tok

# Env mirrors for automation (same truthy set as common shell tools).
LOCK_WAIT="${LINUX_CLEANER_LOCK_WAIT:-0}"
LOG_FORMAT="${LINUX_CLEANER_LOG_FORMAT:-}"
if [[ -n "${LINUX_CLEANER_LOG:-}" ]]; then
  LOG_ENABLED=true
  LOG_FILE="$LINUX_CLEANER_LOG"
fi
LOG_MAX_SIZE="${LINUX_CLEANER_LOG_MAX_SIZE:-}"
if [[ -n "${LINUX_CLEANER_CONFIG:-}" ]]; then
  CONFIG_FILE="$LINUX_CLEANER_CONFIG"
fi
case "${LINUX_CLEANER_QUIET:-}" in
  1|true|TRUE|yes|YES) QUIET=true ;;
esac
case "${LINUX_CLEANER_DEBUG:-}" in
  1|true|TRUE|yes|YES) DEBUG=true ;;
esac
case "${LINUX_CLEANER_NOTIFY:-}" in
  1|true|TRUE|yes|YES) NOTIFY=true ;;
esac
case "${LINUX_CLEANER_PREVIEW_NOTIFY:-}" in
  1|true|TRUE|yes|YES) PREVIEW_NOTIFY=true ;;
esac
case "${LINUX_CLEANER_FAIL_FAST:-}" in
  1|true|TRUE|yes|YES) FAIL_FAST=true ;;
esac
case "${LINUX_CLEANER_SKIP_ACTIONS:-}" in
  1|true|TRUE|yes|YES) SKIP_ACTIONS=true ;;
esac
case "${LINUX_CLEANER_NO_SUDO:-}" in
  1|true|TRUE|yes|YES) NO_SUDO=true ;;
esac
case "${LINUX_CLEANER_SKIP_IF_LOCKED:-}" in
  1|true|TRUE|yes|YES) SKIP_IF_LOCKED=true ;;
esac
case "${LINUX_CLEANER_JSON:-}" in
  1|true|TRUE|yes|YES) JSON_OUTPUT=true ;;
esac
if [[ -n "${LINUX_CLEANER_ONLY_TARGET:-}" ]]; then
  ONLY_TARGET="$LINUX_CLEANER_ONLY_TARGET"
fi
if [[ -n "${LINUX_CLEANER_ONLY_TARGET_EXACT:-}" ]]; then
  ONLY_TARGET_EXACT="$LINUX_CLEANER_ONLY_TARGET_EXACT"
fi
case "${LINUX_CLEANER_RETRY_FAILED:-}" in
  1|true|TRUE|yes|YES) RETRY_FAILED=true ;;
esac
if [[ -n "${LINUX_CLEANER_EXCLUDE_TARGET:-}" ]]; then
  EXCLUDE_TARGET="$LINUX_CLEANER_EXCLUDE_TARGET"
fi
if [[ -n "${LINUX_CLEANER_EXCLUDE_TARGET_EXACT:-}" ]]; then
  EXCLUDE_TARGET_EXACT="$LINUX_CLEANER_EXCLUDE_TARGET_EXACT"
fi
if [[ -n "${LINUX_CLEANER_ONLY_PATH:-}" ]]; then
  ONLY_PATH="$LINUX_CLEANER_ONLY_PATH"
fi
if [[ -n "${LINUX_CLEANER_EXCLUDE_PATH:-}" ]]; then
  EXCLUDE_PATH="$LINUX_CLEANER_EXCLUDE_PATH"
fi
if [[ -n "${LINUX_CLEANER_MIN_RECLAIM:-}" ]]; then
  MIN_RECLAIM="$LINUX_CLEANER_MIN_RECLAIM"
fi
if [[ -n "${LINUX_CLEANER_MAX_RECLAIM:-}" ]]; then
  MAX_RECLAIM="$LINUX_CLEANER_MAX_RECLAIM"
fi
if [[ -n "${LINUX_CLEANER_MIN_FREE:-}" ]]; then
  MIN_FREE="$LINUX_CLEANER_MIN_FREE"
fi
if [[ -n "${LINUX_CLEANER_MIN_FREE_PATH:-}" ]]; then
  MIN_FREE_PATH="$LINUX_CLEANER_MIN_FREE_PATH"
fi
if [[ -n "${LINUX_CLEANER_FREE_GOAL:-}" ]]; then
  FREE_GOAL="$LINUX_CLEANER_FREE_GOAL"
fi
if [[ -n "${LINUX_CLEANER_MIN_INTERVAL:-}" ]]; then
  MIN_INTERVAL="$LINUX_CLEANER_MIN_INTERVAL"
fi
if [[ -n "${LINUX_CLEANER_MIN_AGE:-}" ]]; then
  MIN_AGE_OVERRIDE="$LINUX_CLEANER_MIN_AGE"
fi
if [[ -n "${LINUX_CLEANER_ACTION_TIMEOUT:-}" ]]; then
  ACTION_TIMEOUT="$LINUX_CLEANER_ACTION_TIMEOUT"
fi
if [[ -n "${LINUX_CLEANER_MAX_DURATION:-}" ]]; then
  MAX_DURATION="$LINUX_CLEANER_MAX_DURATION"
fi
if [[ -n "${LINUX_CLEANER_TRASH_KEEP_DAYS:-}" ]]; then
  TRASH_KEEP_DAYS="$LINUX_CLEANER_TRASH_KEEP_DAYS"
fi
if [[ -n "${LINUX_CLEANER_TRASH_MAX_SIZE:-}" ]]; then
  TRASH_MAX_SIZE="$LINUX_CLEANER_TRASH_MAX_SIZE"
fi
if [[ -n "${LINUX_CLEANER_TRASH_KEEP_LATEST:-}" ]]; then
  TRASH_KEEP_LATEST="$LINUX_CLEANER_TRASH_KEEP_LATEST"
fi
if [[ -n "${LINUX_CLEANER_TRASH_FREE_GOAL:-}" ]]; then
  TRASH_FREE_GOAL="$LINUX_CLEANER_TRASH_FREE_GOAL"
fi
if [[ -n "${LINUX_CLEANER_RISK:-}" ]]; then
  MAX_RISK="$LINUX_CLEANER_RISK"
fi
case "${LINUX_CLEANER_TRASH:-}" in
  1|true|TRUE|yes|YES) TRASH_MODE=true ;;
esac
if [[ -n "${LINUX_CLEANER_EXCLUDE:-}" ]]; then
  EXCLUDE_PATTERNS="$LINUX_CLEANER_EXCLUDE"
fi
if [[ -n "${LINUX_CLEANER_EXCLUDE_FROM:-}" ]]; then
  EXCLUDE_FROM="$LINUX_CLEANER_EXCLUDE_FROM"
fi
case "${LINUX_CLEANER_FORCE:-}" in
  1|true|TRUE|yes|YES) FORCE=true; DRY_RUN=false ;;
esac
case "${LINUX_CLEANER_YES_DANGER:-}" in
  1|true|TRUE|yes|YES) YES_DANGER=true ;;
esac
# Deprecated no-op. Warn at most once per run (the CLI flag uses the same guard).
ALLOW_OUTSIDE_HOME_DEPRECATION_WARNED=false
case "${LINUX_CLEANER_ALLOW_OUTSIDE_HOME:-}" in
  1|true|TRUE|yes|YES)
    ALLOW_OUTSIDE_HOME_DEPRECATION_WARNED=true
    echo "Warning: LINUX_CLEANER_ALLOW_OUTSIDE_HOME is deprecated and has no effect; targets outside HOME are always allowed." >&2
    ;;
esac

journal_error_line() {
  [[ -n "${JOURNAL_STREAM:-}" && "${JOURNAL_ERROR_WRITTEN:-false}" != true ]] || return 0
  local stderr_stream msg="$*"
  # Duplicate stderr before suppressing stat errors so the stream check stays valid.
  stderr_stream=$(stat -L -c '%d:%i' /dev/fd/3 3>&2 2>/dev/null) || return 0
  [[ "$JOURNAL_STREAM" == "$stderr_stream" ]] || return 0
  msg=${msg//$'\n'/ }
  msg=${msg//$'\r'/ }
  printf '<3>linux-cleaner: %s\n' "$msg" >&2 || return 0
  JOURNAL_ERROR_WRITTEN=true
}

# With timeout(1), send TERM after five seconds and KILL after one more second.
run_desktop_helper() {
  if command -v timeout >/dev/null 2>&1; then
    timeout --kill-after=1 5 "$@" 7<&- 6<&-
  else
    "$@" 7<&- 6<&-
  fi
}

# Keep notify-send's children from inheriting cleaner.lock, the JSON output fd,
# or pinned quarantine directory descriptors.
_send_desktop_notification() {
  run_desktop_helper notify-send "$@" >/dev/null 2>&1 9>&- 8>&- 7<&- 6<&- || true
}

# --json on a mutating cleanup run: print the saved report's --report --json object on
# the kept stdout as the run ends, whatever exit it takes. Once, and only when this run
# saved a report: an aborted or refused run prints nothing rather than an older run.
emit_cleanup_run_json() {
  [[ -n "${JSON_RESULT_FD:-}" && "${LAST_REPORT_WRITTEN:-false}" == true && "${JSON_RESULT_EMITTED:-false}" != true ]] || return 0
  JSON_RESULT_EMITTED=true
  declare -F show_last_report >/dev/null 2>&1 || return 0
  # A subshell: show_last_report exits on a missing report, which must not end this trap.
  ( show_last_report ) >&"$JSON_RESULT_FD" || true
}

_cleanup_qu_meta_tmp() {
  if [[ -n "${_QU_META_TMP:-}" ]]; then
    if [[ "${_QUARANTINE_PROC_FD_OK:-false}" == true && -n "${_QUARANTINE_BASE_FD:-}" \
          && ( "$_QU_META_TMP" == "/proc/self/fd/$_QUARANTINE_BASE_FD/"* \
               || ( -n "${_QUARANTINE_BASE_PHYS:-}" && "$_QU_META_TMP" == "$_QUARANTINE_BASE_PHYS/"* ) ) \
          && "${_QU_META_TMP##*/}" != */* ]]; then
      rm -f -- "/proc/self/fd/$_QUARANTINE_BASE_FD/${_QU_META_TMP##*/}" 2>/dev/null || true
    elif [[ "$_QU_META_TMP" != /proc/self/fd/* ]]; then
      rm -f -- "$_QU_META_TMP" 2>/dev/null || true
    fi
    _QU_META_TMP=""
  fi
}

notify_failed_exit() {
  local status=$?
  _cleanup_qu_meta_tmp
  if declare -F _unpin_quarantine_session >/dev/null 2>&1; then
    _unpin_quarantine_session
  fi
  emit_cleanup_run_json
  local unexpected_zero=false
  if [[ "$status" -eq 0 && "${CLEANUP_METRICS_ARMED:-false}" == true && "${CLEANUP_EXIT_OK:-false}" != true ]]; then
    unexpected_zero=true
  fi
  [[ "$status" -ne 0 || "$unexpected_zero" == true ]] || return 0
  [[ "$status" -eq 2 && "${preview_exit_status:-0}" -eq 2 ]] && return "$status"
  # The retention unit runs purge mode; its early exits (lock timeout, bad selector) count too.
  if [[ -n "${PURGE_TARGET:-}" ]]; then
    journal_error_line "Quarantine purge ${PURGE_TARGET} failed with exit status ${status}."
    return "$status"
  fi
  if [[ -n "${RESTORE_TARGET:-}" || -n "${HOLD_TARGET:-}" || -n "${RELEASE_TARGET:-}" || "${LIST_SESSIONS:-false}" == true || "${LIST_TARGETS:-false}" == true || "${CHECK_CONFIG:-false}" == true || "${REPORT:-false}" == true || "${INIT_CONFIG:-false}" == true || "${INIT_ENV:-false}" == true || "${DOCTOR:-false}" == true ]]; then
    return "$status"
  fi
  # Scheduled previews (the monitor unit) and argument errors stop before any cleanup.
  if [[ "${DRY_RUN:-true}" != false ]]; then
    journal_error_line "Run stopped with exit status ${status} before cleaning."
    return "$status"
  fi
  if [[ "${CLEANUP_METRICS_ARMED:-false}" == true && "${CLEANUP_METRICS_WRITTEN:-false}" != true ]] && declare -F write_cleanup_metrics >/dev/null 2>&1; then
    OPERATION_FAILED=true
    write_cleanup_metrics || true
  fi
  local stop_detail="with exit status ${status}"
  [[ "$unexpected_zero" != true ]] || stop_detail="by signal"
  journal_error_line "Cleanup stopped ${stop_detail} before finishing."
  if [[ "${NOTIFY:-false}" != true || "${NOTIFY_SENT:-false}" == true ]]; then
    return "$status"
  fi
  if command -v notify-send >/dev/null 2>&1; then
    local msg="Cleanup stopped ${stop_detail} before finishing; see journalctl --user -t linux-cleaner."
    _send_desktop_notification --app-name=linux-cleaner --urgency=critical "linux-cleaner" "$msg"
  fi
  exit "$status"
}
trap notify_failed_exit EXIT

# Parse command line options
while [[ $# -gt 0 ]]; do
  case "$1" in
    -c|--config)
      if [[ -z "${2:-}" ]]; then
        echo -e "${RED}Error: --config requires a file path argument.${NC}" >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      CONFIG_FILE="$2"
      CONFIG_CLI=true
      shift 2
      ;;
    --env-file)
      if [[ -z "${2:-}" ]]; then
        echo -e "${RED}Error: --env-file requires a file path argument.${NC}" >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      shift 2
      ;;
    -d|--dry-run)
      DRY_RUN=true
      DRY_RUN_EXPLICIT=true
      DRY_RUN_CLI_SEEN=true
      shift
      ;;
    --clean)
      CLEAN_EXPLICIT=true
      DRY_RUN=false
      DRY_RUN_EXPLICIT=false
      shift
      ;;
    -i|--interactive)
      INTERACTIVE=true
      FORCE=false
      FORCE_CLI=false
      DRY_RUN=false
      DRY_RUN_EXPLICIT=false
      shift
      ;;
    -f|--force)
      FORCE=true
      FORCE_CLI=true
      INTERACTIVE=false
      DRY_RUN=false
      DRY_RUN_EXPLICIT=false
      shift
      ;;
    -q|--quiet)
      QUIET=true
      QUIET_CLI=true
      shift
      ;;
    --debug)
      DEBUG=true
      DEBUG_CLI=true
      shift
      ;;
    --show-matches)
      SHOW_MATCHES=true
      DEBUG=true
      shift
      ;;
    --exit-code)
      EXIT_CODE=true
      shift
      ;;
    --notify)
      NOTIFY=true
      NOTIFY_CLI=true
      shift
      ;;
    --fail-fast)
      FAIL_FAST=true
      FAIL_FAST_CLI=true
      shift
      ;;
    --skip-actions)
      SKIP_ACTIONS=true
      SKIP_ACTIONS_CLI=true
      shift
      ;;
    --no-sudo)
      NO_SUDO=true
      NO_SUDO_CLI=true
      shift
      ;;
    --json)
      JSON_OUTPUT=true
      JSON_CLI=true
      shift
      ;;
    --yes-danger)
      YES_DANGER=true
      YES_DANGER_CLI=true
      shift
      ;;
    -t|--trash)
      TRASH_MODE=true
      TRASH_CLI=true
      shift
      ;;
    -r|--risk)
      if [[ -z "${2:-}" ]]; then
        echo -e "${RED}Error: --risk requires a level argument (safe, medium, danger).${NC}" >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      MAX_RISK="$2"
      RISK_CLI=true
      shift 2
      ;;
    -e|--exclude)
      if [[ -z "${2:-}" ]]; then
        echo -e "${RED}Error: --exclude requires a pattern argument.${NC}" >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      EXCLUDE_PATTERNS="$2"
      EXCLUDE_CLI=true
      shift 2
      ;;
    --exclude-from)
      if [[ -z "${2:-}" ]]; then
        echo -e "${RED}Error: --exclude-from requires a file path argument.${NC}" >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      EXCLUDE_FROM="$2"
      EXCLUDE_FROM_CLI=true
      shift 2
      ;;
    --restore)
      if [[ -z "${2:-}" ]]; then
        echo -e "${RED}Error: --restore requires a session argument (latest or timestamp).${NC}" >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      RESTORE_TARGET="$2"
      shift 2
      ;;
    --hold-session|--release-session)
      if [[ -z "${2:-}" ]]; then
        echo -e "${RED}Error: $1 requires a session argument (latest or timestamp).${NC}" >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      if [[ "$1" == --hold-session ]]; then
        HOLD_TARGET="$2"
      else
        RELEASE_TARGET="$2"
      fi
      shift 2
      ;;
    --only|--only-exact)
      if [[ -z "${2:-}" ]]; then
        if [[ "$1" == --only ]]; then
          echo -e "${RED}Error: --only requires a pattern argument.${NC}" >&2
        else
          echo -e "${RED}Error: --only-exact requires a path argument.${NC}" >&2
        fi
        exit 1
      fi
      require_non_option_value "$1" "$2"
      if [[ -n "$RESTORE_ONLY" && "$RESTORE_ONLY_MODE" != "$1" ]]; then
        echo "Error: --only and --only-exact cannot be combined." >&2
        exit 1
      fi
      RESTORE_ONLY_MODE="$1"
      RESTORE_ONLY="$2"
      shift 2
      ;;
    --backup-conflicts)
      BACKUP_CONFLICTS=true
      shift
      ;;
    --only-target)
      if [[ -z "${2:-}" ]]; then
        echo -e "${RED}Error: --only-target requires a pattern argument.${NC}" >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      if [[ "$ONLY_TARGET_EXACT_CLI" == true ]]; then
        echo -e "${RED}Error: --only-target and --only-target-exact cannot be combined.${NC}" >&2
        exit 1
      fi
      if [[ "$RETRY_FAILED_CLI" == true ]]; then
        echo -e "${RED}Error: --retry-failed cannot be combined with --only-target or --only-target-exact.${NC}" >&2
        exit 1
      fi
      ONLY_TARGET_CLI=true
      ONLY_TARGET="$2"
      ONLY_TARGET_EXACT=""
      shift 2
      ;;
    --only-target-exact)
      if [[ -z "${2:-}" ]]; then
        echo -e "${RED}Error: --only-target-exact requires a target name argument.${NC}" >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      if [[ "$ONLY_TARGET_CLI" == true ]]; then
        echo -e "${RED}Error: --only-target and --only-target-exact cannot be combined.${NC}" >&2
        exit 1
      fi
      if [[ "$RETRY_FAILED_CLI" == true ]]; then
        echo -e "${RED}Error: --retry-failed cannot be combined with --only-target or --only-target-exact.${NC}" >&2
        exit 1
      fi
      ONLY_TARGET_EXACT_CLI=true
      ONLY_TARGET_EXACT="$2"
      ONLY_TARGET=""
      shift 2
      ;;
    --retry-failed)
      if [[ "$ONLY_TARGET_CLI" == true || "$ONLY_TARGET_EXACT_CLI" == true ]]; then
        echo -e "${RED}Error: --retry-failed cannot be combined with --only-target or --only-target-exact.${NC}" >&2
        exit 1
      fi
      RETRY_FAILED=true
      RETRY_FAILED_CLI=true
      shift
      ;;
    --exclude-target)
      if [[ -z "${2:-}" ]]; then
        echo -e "${RED}Error: --exclude-target requires a pattern argument.${NC}" >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      if [[ "$EXCLUDE_TARGET_EXACT_CLI" == true ]]; then
        echo -e "${RED}Error: --exclude-target and --exclude-target-exact cannot be combined.${NC}" >&2
        exit 1
      fi
      EXCLUDE_TARGET_CLI=true
      EXCLUDE_TARGET="$2"
      EXCLUDE_TARGET_EXACT=""
      shift 2
      ;;
    --exclude-target-exact)
      if [[ -z "${2:-}" ]]; then
        echo -e "${RED}Error: --exclude-target-exact requires a target name argument.${NC}" >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      if [[ "$EXCLUDE_TARGET_CLI" == true ]]; then
        echo -e "${RED}Error: --exclude-target and --exclude-target-exact cannot be combined.${NC}" >&2
        exit 1
      fi
      EXCLUDE_TARGET_EXACT_CLI=true
      EXCLUDE_TARGET_EXACT="$2"
      EXCLUDE_TARGET=""
      shift 2
      ;;
    --only-path)
      if [[ -z "${2:-}" ]]; then
        echo "Error: --only-path requires a literal absolute path without line feeds." >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      if [[ "$2" != /* || "$2" == *$'\n'* ]]; then
        echo "Error: --only-path requires a literal absolute path without line feeds." >&2
        exit 1
      fi
      ONLY_PATH="$2"
      shift 2
      ;;
    --exclude-path)
      if [[ -z "${2:-}" ]]; then
        echo "Error: --exclude-path requires a literal absolute path without line feeds." >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      if [[ "$2" != /* || "$2" == *$'\n'* ]]; then
        echo "Error: --exclude-path requires a literal absolute path without line feeds." >&2
        exit 1
      fi
      EXCLUDE_PATH="$2"
      shift 2
      ;;
    --lock-wait)
      if [[ -z "${2:-}" ]]; then
        echo "Error: --lock-wait requires a seconds argument." >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      LOCK_WAIT="$2"
      LOCK_WAIT_CLI=true
      shift 2
      ;;
    --skip-if-locked)
      SKIP_IF_LOCKED=true
      SKIP_IF_LOCKED_CLI=true
      shift
      ;;
    --min-reclaim)
      if [[ -z "${2:-}" ]]; then
        echo -e "${RED}Error: --min-reclaim requires a size argument.${NC}" >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      MIN_RECLAIM="$2"
      MIN_RECLAIM_CLI=true
      shift 2
      ;;
    --max-reclaim)
      if [[ -z "${2:-}" ]]; then
        echo -e "${RED}Error: --max-reclaim requires a size argument.${NC}" >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      MAX_RECLAIM="$2"
      MAX_RECLAIM_CLI=true
      shift 2
      ;;
    --min-free)
      if [[ -z "${2:-}" ]]; then
        echo -e "${RED}Error: --min-free requires a size argument.${NC}" >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      MIN_FREE="$2"
      MIN_FREE_CLI=true
      shift 2
      ;;
    --min-free-path)
      if [[ -z "${2:-}" ]]; then
        echo -e "${RED}Error: --min-free-path requires a path argument.${NC}" >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      MIN_FREE_PATH="$2"
      MIN_FREE_PATH_CLI=true
      shift 2
      ;;
    --free-goal)
      if [[ -z "${2:-}" ]]; then
        echo -e "${RED}Error: --free-goal requires a size argument.${NC}" >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      FREE_GOAL="$2"
      FREE_GOAL_CLI=true
      shift 2
      ;;
    --min-interval)
      if [[ -z "${2:-}" ]]; then
        echo -e "${RED}Error: --min-interval requires a seconds argument.${NC}" >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      MIN_INTERVAL="$2"
      MIN_INTERVAL_CLI=true
      shift 2
      ;;
    --min-age)
      if [[ -z "${2:-}" ]]; then
        echo -e "${RED}Error: --min-age requires a day count argument.${NC}" >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      MIN_AGE_OVERRIDE="$2"
      MIN_AGE_CLI=true
      shift 2
      ;;
    --action-timeout)
      if [[ -z "${2:-}" ]]; then
        echo -e "${RED}Error: --action-timeout requires a seconds argument.${NC}" >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      ACTION_TIMEOUT="$2"
      ACTION_TIMEOUT_CLI=true
      shift 2
      ;;
    --max-duration)
      if [[ -z "${2:-}" ]]; then
        echo -e "${RED}Error: --max-duration requires a seconds argument.${NC}" >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      MAX_DURATION="$2"
      MAX_DURATION_CLI=true
      shift 2
      ;;
    --trash-keep-days)
      if [[ -z "${2:-}" ]]; then
        echo -e "${RED}Error: --trash-keep-days requires a day count argument.${NC}" >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      TRASH_KEEP_DAYS="$2"
      TRASH_KEEP_DAYS_CLI=true
      shift 2
      ;;
    --trash-max-size)
      if [[ -z "${2:-}" ]]; then
        echo -e "${RED}Error: --trash-max-size requires a size argument.${NC}" >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      TRASH_MAX_SIZE="$2"
      TRASH_MAX_SIZE_CLI=true
      shift 2
      ;;
    --trash-keep-latest)
      if [[ -z "${2:-}" ]]; then
        echo -e "${RED}Error: --trash-keep-latest requires a count argument.${NC}" >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      TRASH_KEEP_LATEST="$2"
      TRASH_KEEP_LATEST_CLI=true
      shift 2
      ;;
    --trash-free-goal)
      if [[ -z "${2:-}" ]]; then
        echo -e "${RED}Error: --trash-free-goal requires a size argument.${NC}" >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      TRASH_FREE_GOAL="$2"
      TRASH_FREE_GOAL_CLI=true
      shift 2
      ;;
    --purge-sessions)
      if [[ -z "${2:-}" ]]; then
        echo -e "${RED}Error: --purge-sessions requires a session argument (latest, all, older-than:DAYS, max-size:SIZE, free-goal:SIZE, keep-latest:N, or timestamp).${NC}" >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      PURGE_TARGET="$2"
      shift 2
      ;;
    --allow-outside-home)
      if [[ "$ALLOW_OUTSIDE_HOME_DEPRECATION_WARNED" != true ]]; then
        ALLOW_OUTSIDE_HOME_DEPRECATION_WARNED=true
        echo "Warning: --allow-outside-home is deprecated and has no effect; targets outside HOME are always allowed." >&2
      fi
      shift
      ;;
    --log)
      LOG_ENABLED=true
      LOG_CLI=true
      # Optional explicit path: consume the next token only if it is not a flag.
      if [[ -n "${2:-}" && "$2" != -* ]]; then
        LOG_FILE="$2"
        shift 2
      else
        shift
      fi
      ;;
    --log-max-size)
      if [[ -z "${2:-}" ]]; then
        echo -e "${RED}Error: --log-max-size requires a size argument.${NC}" >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      LOG_MAX_SIZE="$2"
      LOG_MAX_SIZE_CLI=true
      shift 2
      ;;
    --log-format)
      if [[ -z "${2:-}" ]]; then
        echo -e "${RED}Error: --log-format requires a format argument (text or json).${NC}" >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      LOG_FORMAT="$2"
      LOG_FORMAT_CLI=true
      shift 2
      ;;
    -V|--version)
      echo "$(basename "$0") $VERSION"
      exit 0
      ;;
    --list-sessions)
      LIST_SESSIONS=true
      shift
      ;;
    --report)
      REPORT=true
      shift
      ;;
    --history)
      HISTORY=true
      shift
      ;;
    --check-health)
      if [[ -z "${2:-}" ]]; then
        echo "Error: --check-health requires a seconds argument." >&2
        exit 1
      fi
      require_non_option_value "$1" "$2"
      CHECK_HEALTH="$2"
      shift 2
      ;;
    --list-targets)
      LIST_TARGETS=true
      shift
      ;;
    --check-config)
      CHECK_CONFIG=true
      shift
      ;;
    --init-config)
      INIT_CONFIG=true
      shift
      ;;
    --overlay)
      INIT_OVERLAY=true
      shift
      ;;
    --init-env)
      INIT_ENV=true
      shift
      ;;
    --doctor)
      DOCTOR=true
      shift
      ;;
    --strict)
      DOCTOR_STRICT=true
      shift
      ;;
    -h|--help)
      show_usage
      exit 0
      ;;
    *)
      printf '%b%s%b\n' "$RED" "Error: Unknown option '$1'" "$NC" >&2
      show_usage
      exit 1
      ;;
  esac
done

# --init-env scaffolds only what its own flags ask for: an inherited LINUX_CLEANER_RISK,
# _MIN_RECLAIM, _MAX_RECLAIM, _MIN_FREE, _MIN_FREE_PATH, _FREE_GOAL, _MIN_INTERVAL, _MIN_AGE,
# _ACTION_TIMEOUT, _MAX_DURATION, _NO_SUDO, _NOTIFY, _FAIL_FAST, _QUIET, _DEBUG,
# _SKIP_ACTIONS, _LOCK_WAIT, _SKIP_IF_LOCKED, or _TRASH_* mirror neither changes the
# written file nor fails the scaffold (other cleanup-only mirrors keep the documented
# mode mutex).
# (An inherited LINUX_CLEANER_RISK, _NO_SUDO, _NOTIFY, _FAIL_FAST, _QUIET, _DEBUG,
# _SKIP_ACTIONS, or _SKIP_IF_LOCKED needs no reset: init_timer_env reads them only
# under their *_CLI flags.)
if [[ "$INIT_ENV" == true ]]; then
  [[ "$LOCK_WAIT_CLI" == true ]] || LOCK_WAIT="0"
  [[ "$MIN_RECLAIM_CLI" == true ]] || MIN_RECLAIM=""
  [[ "$MAX_RECLAIM_CLI" == true ]] || MAX_RECLAIM=""
  [[ "$MIN_FREE_CLI" == true ]] || MIN_FREE=""
  [[ "$MIN_FREE_PATH_CLI" == true ]] || MIN_FREE_PATH=""
  [[ "$FREE_GOAL_CLI" == true ]] || FREE_GOAL=""
  [[ "$MIN_INTERVAL_CLI" == true ]] || MIN_INTERVAL=""
  [[ "$MIN_AGE_CLI" == true ]] || MIN_AGE_OVERRIDE=""
  [[ "$ACTION_TIMEOUT_CLI" == true ]] || ACTION_TIMEOUT=""
  [[ "$MAX_DURATION_CLI" == true ]] || MAX_DURATION=""
  [[ "$TRASH_KEEP_DAYS_CLI" == true ]] || TRASH_KEEP_DAYS=""
  [[ "$TRASH_MAX_SIZE_CLI" == true ]] || TRASH_MAX_SIZE=""
  [[ "$TRASH_KEEP_LATEST_CLI" == true ]] || TRASH_KEEP_LATEST=""
  [[ "$TRASH_FREE_GOAL_CLI" == true ]] || TRASH_FREE_GOAL=""
fi

if [[ "$HISTORY" == true ]]; then
  if [[ "$REPORT" != true ]]; then
    echo "Error: --history requires --report." >&2
    exit 1
  fi
fi

if [[ -n "$CHECK_HEALTH" ]]; then
  if [[ "$REPORT" != true ]]; then
    echo "Error: --check-health requires --report." >&2
    exit 1
  fi
  if [[ ! "$CHECK_HEALTH" =~ ^[[:digit:]]+$ ]]; then
    echo "Error: --check-health expects an integer from 0 to 9223372036854775807 seconds." >&2
    exit 1
  fi
  CHECK_HEALTH=${CHECK_HEALTH#"${CHECK_HEALTH%%[!0]*}"}
  CHECK_HEALTH=${CHECK_HEALTH:-0}
  # Compare decimal text before arithmetic to refuse overflow.
  # shellcheck disable=SC2071
  if [[ ${#CHECK_HEALTH} -gt 19 || ( ${#CHECK_HEALTH} -eq 19 && "$CHECK_HEALTH" > 9223372036854775807 ) ]]; then
    echo "Error: --check-health expects an integer from 0 to 9223372036854775807 seconds." >&2
    exit 1
  fi
fi

if [[ -n "$ONLY_PATH" && ( "$ONLY_PATH" != /* || "$ONLY_PATH" == *$'\n'* ) ]]; then
  echo "Error: --only-path requires a literal absolute path without line feeds." >&2
  exit 1
fi

if [[ -n "$EXCLUDE_PATH" && ( "$EXCLUDE_PATH" != /* || "$EXCLUDE_PATH" == *$'\n'* ) ]]; then
  echo "Error: --exclude-path requires a literal absolute path without line feeds." >&2
  exit 1
fi

is_valid_lock_wait() {
  local val="$1"
  [[ "$val" =~ ^[0123456789]+$ ]] || return 1
  val=${val#"${val%%[!0]*}"}
  val=${val:-0}
  # Decimal text fits in signed 64-bit once length <= 10.
  [[ ${#val} -le 10 ]] && (( 10#$val <= 2147483647 ))
}

is_valid_min_interval() {
  local val="$1"
  [[ "$val" =~ ^[0123456789]+$ ]] || return 1
  val=${val#"${val%%[!0]*}"}
  val=${val:-0}
  # Compare decimal text before arithmetic to refuse 64-bit overflow.
  # shellcheck disable=SC2071
  if [[ ${#val} -gt 19 || ( ${#val} -eq 19 && "$val" > 9223372036854775807 ) ]]; then
    return 1
  fi
  return 0
}

# Validate only the effective value, so CLI can replace malformed inherited input.
if ! is_valid_lock_wait "$LOCK_WAIT"; then
  echo "Error: --lock-wait must be an integer from 0 to 2147483647 seconds." >&2
  exit 1
fi
LOCK_WAIT=${LOCK_WAIT#"${LOCK_WAIT%%[!0]*}"}
LOCK_WAIT=${LOCK_WAIT:-0}

# HOME is the tool's entire safety boundary: every target path is expanded,
# canonicalized, and bounded against it. Refuse to run without it -- a bare $HOME
# deref under set -u would otherwise abort mid-parse, or (via expand_path_safe's
# swallowed command substitution) silently collapse a target to the current
# directory. USER is only a convenience placeholder; normalize it once so an
# unset USER (cron, systemd, containers, 'su' without -) cannot trigger the same
# collapse.
if [[ -z "${HOME:-}" ]]; then
  echo -e "${RED}Error: HOME is not set; refusing to run without a home-directory boundary.${NC}" >&2
  exit 1
elif [[ "$HOME" != /* ]]; then
  echo -e "${RED}Error: HOME must be an absolute path; refusing to run without a valid home-directory boundary.${NC}" >&2
  exit 1
fi
USER="${USER:-$(id -un 2>/dev/null || true)}"

# Map ASCII risk level (safe, medium, danger, dangerous) to 1..3 in-process
# (tr_TR.UTF-8 safe: explicit ASCII brackets avoid dotted/dotless-I collation).
# Pass an empty destination variable name to validate without assigning.
# Defined before the --init-env exit, which validates --risk with it.
_risk_to_int_to() {
  case "$2" in
    [sS][aA][fF][eE]) [[ -z "$1" ]] || printf -v "$1" '%s' 1 ;;
    [mM][eE][dD][iI][uU][mM]) [[ -z "$1" ]] || printf -v "$1" '%s' 2 ;;
    [dD][aA][nN][gG][eE][rR]|[dD][aA][nN][gG][eE][rR][oO][uU][sS]) [[ -z "$1" ]] || printf -v "$1" '%s' 3 ;;
    *) return 1 ;;
  esac
}

# Compare unsigned decimal integers with no leading zeroes, before shell arithmetic.
decimal_exceeds() {
  local LC_ALL=C
  # shellcheck disable=SC2071
  [[ ${#1} -gt ${#2} || ( ${#1} -eq ${#2} && "$1" > "$2" ) ]]
}

# Parse a human-friendly SIZE token (integer with optional 1024-based K/M/G/T unit)
# into a byte count on stdout. Returns 1 on bad syntax, 2 on 64-bit overflow.
parse_size_bytes() {
  local raw="$1" num unit mult
  if [[ ! "$raw" =~ ^([[:digit:]]+)([KMGTkmgt]?)$ ]]; then
    return 1
  fi
  num="${BASH_REMATCH[1]}"
  unit="${BASH_REMATCH[2]}"
  case "$unit" in
    "") mult=1 ;;
    k|K) mult=1024 ;;
    m|M) mult=$((1024 * 1024)) ;;
    g|G) mult=$((1024 * 1024 * 1024)) ;;
    t|T) mult=$((1024 * 1024 * 1024 * 1024)) ;;
  esac
  num="${num#"${num%%[!0]*}"}"
  [[ -z "$num" ]] && num=0
  # Refuse values whose byte count would overflow 64-bit shell arithmetic.
  if decimal_exceeds "$num" "$((9223372036854775807 / mult))"; then
    return 2
  fi
  printf '%s\n' "$((num * mult))"
}

if [[ -n "$MIN_RECLAIM" ]]; then
  min_reclaim_rc=0
  MIN_RECLAIM_BYTES=$(parse_size_bytes "$MIN_RECLAIM") || min_reclaim_rc=$?
  if [[ "$min_reclaim_rc" -eq 1 ]]; then
    printf '%b%s%b\n' "$RED" "Error: --min-reclaim expects a size such as 500M or 2G, got '${MIN_RECLAIM}'." "$NC" >&2
    exit 1
  elif [[ "$min_reclaim_rc" -ne 0 ]]; then
    printf '%b%s%b\n' "$RED" "Error: --min-reclaim size '${MIN_RECLAIM}' is too large." "$NC" >&2
    exit 1
  fi
fi

if [[ -n "$MAX_RECLAIM" ]]; then
  max_reclaim_rc=0
  MAX_RECLAIM_BYTES=$(parse_size_bytes "$MAX_RECLAIM") || max_reclaim_rc=$?
  if [[ "$max_reclaim_rc" -eq 1 ]]; then
    printf '%b%s%b\n' "$RED" "Error: --max-reclaim expects a size such as 500M or 2G, got '${MAX_RECLAIM}'." "$NC" >&2
    exit 1
  elif [[ "$max_reclaim_rc" -ne 0 ]]; then
    printf '%b%s%b\n' "$RED" "Error: --max-reclaim size '${MAX_RECLAIM}' is too large." "$NC" >&2
    exit 1
  fi
fi

if [[ -n "$MIN_RECLAIM" && -n "$MAX_RECLAIM" && "$MIN_RECLAIM_BYTES" -gt "$MAX_RECLAIM_BYTES" ]]; then
  printf '%b%s%b\n' "$RED" "Error: --min-reclaim (${MIN_RECLAIM}) cannot exceed --max-reclaim (${MAX_RECLAIM})." "$NC" >&2
  exit 1
fi

if [[ -n "$MIN_FREE" ]]; then
  min_free_rc=0
  MIN_FREE_BYTES=$(parse_size_bytes "$MIN_FREE") || min_free_rc=$?
  if [[ "$min_free_rc" -eq 1 ]]; then
    printf '%b%s%b\n' "$RED" "Error: --min-free expects a size such as 500M or 2G, got '${MIN_FREE}'." "$NC" >&2
    exit 1
  elif [[ "$min_free_rc" -ne 0 ]]; then
    printf '%b%s%b\n' "$RED" "Error: --min-free size '${MIN_FREE}' is too large." "$NC" >&2
    exit 1
  fi
fi

if [[ -n "$FREE_GOAL" ]]; then
  free_goal_rc=0
  FREE_GOAL_BYTES=$(parse_size_bytes "$FREE_GOAL") || free_goal_rc=$?
  if [[ "$free_goal_rc" -eq 1 ]]; then
    printf '%b%s%b\n' "$RED" "Error: --free-goal expects a size such as 500M or 2G, got '${FREE_GOAL}'." "$NC" >&2
    exit 1
  elif [[ "$free_goal_rc" -ne 0 ]]; then
    printf '%b%s%b\n' "$RED" "Error: --free-goal size '${FREE_GOAL}' is too large." "$NC" >&2
    exit 1
  fi
fi

if [[ -n "$MIN_FREE_PATH" ]]; then
  if [[ -z "$MIN_FREE" && -z "$FREE_GOAL" ]]; then
    echo -e "${RED}Error: --min-free-path requires --min-free or --free-goal.${NC}" >&2
    exit 1
  fi
  if [[ "$MIN_FREE_PATH" != /* || "$MIN_FREE_PATH" == *$'\n'* || ! -e "$MIN_FREE_PATH" ]]; then
    printf '%b%s%b\n' "$RED" "Error: --min-free-path requires an absolute existing path without line feeds, got '${MIN_FREE_PATH}'." "$NC" >&2
    exit 1
  fi
fi

if [[ -n "$MIN_INTERVAL" ]]; then
  if ! is_valid_min_interval "$MIN_INTERVAL"; then
    printf '%b%s%b\n' "$RED" "Error: --min-interval expects an integer from 0 to 9223372036854775807 seconds, got '${MIN_INTERVAL}'." "$NC" >&2
    exit 1
  fi
  MIN_INTERVAL=${MIN_INTERVAL#"${MIN_INTERVAL%%[!0]*}"}
  MIN_INTERVAL=${MIN_INTERVAL:-0}
fi

if [[ -n "$MIN_AGE_OVERRIDE" ]]; then
  if [[ ! "$MIN_AGE_OVERRIDE" =~ ^[[:digit:]]+$ ]]; then
    printf '%b%s%b\n' "$RED" "Error: --min-age expects a non-negative integer day count, got '${MIN_AGE_OVERRIDE}'." "$NC" >&2
    exit 1
  fi
  MIN_AGE_OVERRIDE=${MIN_AGE_OVERRIDE#"${MIN_AGE_OVERRIDE%%[!0]*}"}
  MIN_AGE_OVERRIDE=${MIN_AGE_OVERRIDE:-0}
fi

if [[ -n "$ACTION_TIMEOUT" ]]; then
  if [[ ! "$ACTION_TIMEOUT" =~ ^[[:digit:]]+$ ]]; then
    printf '%b%s%b\n' "$RED" "Error: --action-timeout expects a non-negative integer second count, got '${ACTION_TIMEOUT}'." "$NC" >&2
    exit 1
  fi
  ACTION_TIMEOUT=${ACTION_TIMEOUT#"${ACTION_TIMEOUT%%[!0]*}"}
  ACTION_TIMEOUT=${ACTION_TIMEOUT:-0}
fi

if [[ -n "$MAX_DURATION" ]]; then
  if [[ ! "$MAX_DURATION" =~ ^[0123456789]+$ ]]; then
    printf '%b%s%b\n' "$RED" "Error: --max-duration expects a non-negative integer second count, got '${MAX_DURATION}'." "$NC" >&2
    exit 1
  fi
  MAX_DURATION=${MAX_DURATION#"${MAX_DURATION%%[!0]*}"}
  MAX_DURATION=${MAX_DURATION:-0}
fi

if [[ -n "$TRASH_KEEP_DAYS" ]]; then
  if [[ ! "$TRASH_KEEP_DAYS" =~ ^[[:digit:]]+$ ]]; then
    printf '%b%s%b\n' "$RED" "Error: --trash-keep-days expects a non-negative integer day count, got '${TRASH_KEEP_DAYS}'." "$NC" >&2
    exit 1
  fi
fi

if [[ -n "$TRASH_MAX_SIZE" ]]; then
  trash_max_size_rc=0
  parse_size_bytes "$TRASH_MAX_SIZE" >/dev/null || trash_max_size_rc=$?
  if [[ "$trash_max_size_rc" -eq 1 ]]; then
    printf '%b%s%b\n' "$RED" "Error: --trash-max-size expects a size such as 500M or 10G, got '${TRASH_MAX_SIZE}'." "$NC" >&2
    exit 1
  elif [[ "$trash_max_size_rc" -ne 0 ]]; then
    printf '%b%s%b\n' "$RED" "Error: --trash-max-size '${TRASH_MAX_SIZE}' is too large." "$NC" >&2
    exit 1
  fi
fi

if [[ -n "$TRASH_KEEP_LATEST" ]]; then
  if [[ ! "$TRASH_KEEP_LATEST" =~ ^[0123456789]+$ || -z "${TRASH_KEEP_LATEST#"${TRASH_KEEP_LATEST%%[!0]*}"}" ]]; then
    printf '%b%s%b\n' "$RED" "Error: --trash-keep-latest expects an integer count of at least 1, got '${TRASH_KEEP_LATEST}'." "$NC" >&2
    exit 1
  fi
fi

if [[ -n "$TRASH_FREE_GOAL" ]]; then
  trash_free_goal_rc=0
  TRASH_FREE_GOAL_BYTES=$(parse_size_bytes "$TRASH_FREE_GOAL") || trash_free_goal_rc=$?
  if [[ "$trash_free_goal_rc" -eq 1 ]]; then
    printf '%b%s%b\n' "$RED" "Error: --trash-free-goal expects a size such as 500M or 20G, got '${TRASH_FREE_GOAL}'." "$NC" >&2
    exit 1
  elif [[ "$trash_free_goal_rc" -ne 0 ]]; then
    printf '%b%s%b\n' "$RED" "Error: --trash-free-goal size '${TRASH_FREE_GOAL}' is too large." "$NC" >&2
    exit 1
  fi
fi

if [[ -n "$LOG_MAX_SIZE" && "$INIT_ENV" != true ]]; then
  if [[ "$LOG_ENABLED" != true ]]; then
    echo -e "${RED}Error: --log-max-size requires --log or LINUX_CLEANER_LOG.${NC}" >&2
    exit 1
  fi
  log_max_size_rc=0
  LOG_MAX_SIZE_BYTES=$(parse_size_bytes "$LOG_MAX_SIZE") || log_max_size_rc=$?
  if [[ "$log_max_size_rc" -eq 1 ]]; then
    printf '%b%s%b\n' "$RED" "Error: --log-max-size expects a size such as 1M or 10M (0 disables rotation), got '${LOG_MAX_SIZE}'." "$NC" >&2
    exit 1
  elif [[ "$log_max_size_rc" -ne 0 ]]; then
    printf '%b%s%b\n' "$RED" "Error: --log-max-size '${LOG_MAX_SIZE}' is too large." "$NC" >&2
    exit 1
  fi
fi

if [[ -n "$LOG_FORMAT" && "$INIT_ENV" != true ]]; then
  if [[ "$LOG_ENABLED" != true ]]; then
    echo -e "${RED}Error: --log-format requires --log or LINUX_CLEANER_LOG.${NC}" >&2
    exit 1
  fi
  case "$LOG_FORMAT" in
    text|json) ;;
    *)
      printf '%b%s%b\n' "$RED" "Error: --log-format expects 'text' or 'json', got '${LOG_FORMAT}'." "$NC" >&2
      exit 1
      ;;
  esac
fi

# A hold only flips one session's marker: refuse every other mode, filter, preview,
# or JSON request so nobody believes it also cleaned, restored, or narrowed something.
if [[ -n "$HOLD_TARGET" || -n "$RELEASE_TARGET" ]]; then
  hold_flag=--hold-session hold_other=--release-session
  [[ -n "$HOLD_TARGET" ]] || { hold_flag=--release-session; hold_other=--hold-session; }
  if [[ ( -n "$HOLD_TARGET" && -n "$RELEASE_TARGET" ) || -n "$RESTORE_TARGET" || -n "$PURGE_TARGET" || "$LIST_SESSIONS" == true || "$LIST_TARGETS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$INIT_ENV" == true || "$DOCTOR" == true \
        || "$EXCLUDE_FROM_CLI" == true || "$SKIP_ACTIONS_CLI" == true || "$NO_SUDO_CLI" == true || "$RETRY_FAILED" == true || -n "$ONLY_TARGET" || -n "$ONLY_TARGET_EXACT" || -n "$EXCLUDE_TARGET" || -n "$EXCLUDE_TARGET_EXACT" || -n "$ONLY_PATH" || -n "$EXCLUDE_PATH" || -n "$MIN_RECLAIM" || -n "$MAX_RECLAIM" || -n "$MIN_FREE" || -n "$MIN_FREE_PATH" || -n "$FREE_GOAL" || -n "$MIN_INTERVAL" || -n "$MIN_AGE_OVERRIDE" || -n "$ACTION_TIMEOUT" || -n "$MAX_DURATION" || -n "$TRASH_KEEP_DAYS" || -n "$TRASH_MAX_SIZE" || -n "$TRASH_KEEP_LATEST" || -n "$TRASH_FREE_GOAL" \
        || "$NOTIFY_CLI" == true || "$FAIL_FAST_CLI" == true || "$SHOW_MATCHES" == true || "$EXIT_CODE" == true || "$DRY_RUN_EXPLICIT" == true || "$CLEAN_EXPLICIT" == true || "$INTERACTIVE" == true || "$JSON_OUTPUT" == true ]]; then
    echo -e "${RED}Error: ${hold_flag} cannot be combined with ${hold_other}, --restore, --purge-sessions, --list-sessions, --list-targets, --check-config, --report, --check-health, --init-config, --init-env, --doctor, --exclude-from, --skip-actions, --no-sudo, --only-target, --only-target-exact, --retry-failed, --exclude-target, --exclude-target-exact, --only-path, --exclude-path, --min-reclaim, --max-reclaim, --min-free, --min-free-path, --free-goal, --min-interval, --min-age, --action-timeout, --max-duration, --trash-keep-days, --trash-max-size, --trash-keep-latest, --trash-free-goal, --notify, --fail-fast, --show-matches, --exit-code, --dry-run, --clean, --interactive, or --json.${NC}" >&2
    exit 1
  fi
fi

# Exit status signaling is only meaningful for a cleanup preview.
if [[ "$EXIT_CODE" == true && ( "$DRY_RUN" != true || "$CLEAN_EXPLICIT" == true || "$FORCE_CLI" == true || "$INTERACTIVE" == true || -n "$RESTORE_TARGET" || -n "$PURGE_TARGET" || "$LIST_SESSIONS" == true || "$LIST_TARGETS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$INIT_ENV" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --exit-code cannot be combined with --clean, --force, --interactive, --restore, --purge-sessions, --list-sessions, --hold-session, --release-session, --list-targets, --check-config, --report, --check-health, --init-config, --init-env, or --doctor.${NC}" >&2
  exit 1
fi

# Match listings are only meaningful for a cleanup preview (text or JSON dry run).
if [[ "$SHOW_MATCHES" == true && ( "$DRY_RUN" != true || "$CLEAN_EXPLICIT" == true || "$FORCE_CLI" == true || "$INTERACTIVE" == true || -n "$RESTORE_TARGET" || -n "$PURGE_TARGET" || "$LIST_SESSIONS" == true || "$LIST_TARGETS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$INIT_ENV" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --show-matches cannot be combined with --clean, --force, --interactive, --restore, --purge-sessions, --list-sessions, --list-targets, --check-config, --report, --check-health, --init-config, --init-env, or --doctor.${NC}" >&2
  exit 1
fi

# Restore selectors only mean anything as filters on --restore or --list-sessions;
# ignoring one would let a user believe a cleanup or purge was narrowed when it was not.
if [[ -n "$RESTORE_ONLY" && -z "$RESTORE_TARGET" && "$LIST_SESSIONS" != true ]]; then
  echo -e "${RED}Error: ${RESTORE_ONLY_MODE} requires --restore or --list-sessions (it filters which quarantined targets are restored or listed).${NC}" >&2
  exit 1
fi
if [[ "$BACKUP_CONFLICTS" == true && -z "$RESTORE_TARGET" ]]; then
  echo -e "${RED}Error: --backup-conflicts requires --restore (it backs up colliding restore destinations).${NC}" >&2
  exit 1
fi

if [[ "$INIT_OVERLAY" == true && "$INIT_CONFIG" != true ]]; then
  echo -e "${RED}Error: --overlay requires --init-config.${NC}" >&2
  exit 1
fi

if [[ "$DOCTOR_STRICT" == true && "$DOCTOR" != true ]]; then
  echo -e "${RED}Error: --strict applies only to --doctor.${NC}" >&2
  exit 1
fi

if [[ -n "$ONLY_TARGET" && -n "$ONLY_TARGET_EXACT" ]]; then
  echo -e "${RED}Error: --only-target and --only-target-exact cannot be combined.${NC}" >&2
  exit 1
fi

if [[ "$RETRY_FAILED" == true && ( -n "$ONLY_TARGET" || -n "$ONLY_TARGET_EXACT" ) ]]; then
  echo -e "${RED}Error: --retry-failed cannot be combined with --only-target or --only-target-exact.${NC}" >&2
  exit 1
fi

if [[ -n "$EXCLUDE_TARGET" && -n "$EXCLUDE_TARGET_EXACT" ]]; then
  echo -e "${RED}Error: --exclude-target and --exclude-target-exact cannot be combined.${NC}" >&2
  exit 1
fi

if [[ -n "$ONLY_TARGET" && ( -n "${RESTORE_TARGET:-}" || -n "${PURGE_TARGET:-}" || "$LIST_SESSIONS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$INIT_ENV" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --only-target applies only to cleanup runs or --list-targets (not --restore, --purge-sessions, --list-sessions, --check-config, --report, --check-health, --init-config, --init-env, or --doctor).${NC}" >&2
  exit 1
fi

if [[ -n "$ONLY_TARGET_EXACT" && ( -n "${RESTORE_TARGET:-}" || -n "${PURGE_TARGET:-}" || "$LIST_SESSIONS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$INIT_ENV" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --only-target-exact applies only to cleanup runs or --list-targets (not --restore, --purge-sessions, --list-sessions, --check-config, --report, --check-health, --init-config, --init-env, or --doctor).${NC}" >&2
  exit 1
fi

if [[ "$RETRY_FAILED" == true && ( -n "${RESTORE_TARGET:-}" || -n "${PURGE_TARGET:-}" || "$LIST_SESSIONS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$INIT_ENV" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --retry-failed applies only to cleanup runs or --list-targets (not --restore, --purge-sessions, --list-sessions, --check-config, --report, --check-health, --init-config, --init-env, or --doctor).${NC}" >&2
  exit 1
fi

if [[ -n "$EXCLUDE_TARGET" && ( -n "${RESTORE_TARGET:-}" || -n "${PURGE_TARGET:-}" || "$LIST_SESSIONS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$INIT_ENV" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --exclude-target applies only to cleanup runs or --list-targets (not --restore, --purge-sessions, --list-sessions, --check-config, --report, --check-health, --init-config, --init-env, or --doctor).${NC}" >&2
  exit 1
fi

if [[ -n "$EXCLUDE_TARGET_EXACT" && ( -n "${RESTORE_TARGET:-}" || -n "${PURGE_TARGET:-}" || "$LIST_SESSIONS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$INIT_ENV" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --exclude-target-exact applies only to cleanup runs or --list-targets (not --restore, --purge-sessions, --list-sessions, --check-config, --report, --check-health, --init-config, --init-env, or --doctor).${NC}" >&2
  exit 1
fi

if [[ -n "$ONLY_PATH" && ( -n "$RESTORE_TARGET" || -n "$PURGE_TARGET" || "$LIST_SESSIONS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$INIT_ENV" == true || "$DOCTOR" == true || -n "$TRASH_KEEP_DAYS" || -n "$TRASH_MAX_SIZE" || -n "$TRASH_KEEP_LATEST" || -n "$TRASH_FREE_GOAL" ) ]]; then
  echo "Error: --only-path applies only to cleanup runs or --list-targets and cannot be combined with --trash-keep-days, --trash-max-size, --trash-keep-latest, or --trash-free-goal." >&2
  exit 1
fi

if [[ -n "$EXCLUDE_PATH" && ( -n "$RESTORE_TARGET" || -n "$PURGE_TARGET" || "$LIST_SESSIONS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$INIT_ENV" == true || "$DOCTOR" == true ) ]]; then
  echo "Error: --exclude-path applies only to cleanup runs or --list-targets (not --restore, --purge-sessions, --list-sessions, --check-config, --report, --check-health, --init-config, --init-env, or --doctor)." >&2
  exit 1
fi

if [[ "$EXCLUDE_FROM_CLI" == true && ( -n "${RESTORE_TARGET:-}" || -n "${PURGE_TARGET:-}" || "$LIST_SESSIONS" == true || "$LIST_TARGETS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$INIT_ENV" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --exclude-from applies only to cleanup runs (not --restore, --purge-sessions, --list-sessions, --list-targets, --check-config, --report, --check-health, --init-config, --init-env, or --doctor).${NC}" >&2
  exit 1
fi

if [[ "$SKIP_ACTIONS_CLI" == true && ( -n "${RESTORE_TARGET:-}" || -n "${PURGE_TARGET:-}" || "$LIST_SESSIONS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --skip-actions applies only to cleanup runs, --list-targets, or --init-env (not --restore, --purge-sessions, --list-sessions, --check-config, --report, --check-health, --init-config, or --doctor).${NC}" >&2
  exit 1
fi
if [[ "$NO_SUDO_CLI" == true && ( -n "${PURGE_TARGET:-}" || "$LIST_SESSIONS" == true || "$LIST_TARGETS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --no-sudo applies only to cleanup runs, --restore, or --init-env (not --purge-sessions, --list-sessions, --hold-session, --release-session, --list-targets, --check-config, --report, --check-health, --init-config, or --doctor).${NC}" >&2
  exit 1
fi

if [[ -n "$MIN_RECLAIM" && ( -n "${RESTORE_TARGET:-}" || -n "${PURGE_TARGET:-}" || "$LIST_SESSIONS" == true || "$LIST_TARGETS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --min-reclaim applies only to cleanup runs or --init-env (not --restore, --purge-sessions, --list-sessions, --list-targets, --check-config, --report, --check-health, --init-config, or --doctor).${NC}" >&2
  exit 1
fi

if [[ -n "$MAX_RECLAIM" && ( -n "${RESTORE_TARGET:-}" || -n "${PURGE_TARGET:-}" || "$LIST_SESSIONS" == true || "$LIST_TARGETS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --max-reclaim applies only to cleanup runs or --init-env (not --restore, --purge-sessions, --list-sessions, --list-targets, --check-config, --report, --check-health, --init-config, or --doctor).${NC}" >&2
  exit 1
fi

# --init-env writes LINUX_CLEANER_MIN_FREE but never a path, so --min-free-path stays refused there.
if [[ -n "$MIN_FREE_PATH" && ( -n "${RESTORE_TARGET:-}" || -n "${PURGE_TARGET:-}" || "$LIST_SESSIONS" == true || "$LIST_TARGETS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$INIT_ENV" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --min-free-path applies only to cleanup runs (not --restore, --purge-sessions, --list-sessions, --list-targets, --check-config, --report, --check-health, --init-config, --init-env, or --doctor).${NC}" >&2
  exit 1
fi
# --init-env writes LINUX_CLEANER_FREE_GOAL (a plain size token), so --free-goal is allowed there.
if [[ -n "$FREE_GOAL" && ( -n "${RESTORE_TARGET:-}" || -n "${PURGE_TARGET:-}" || "$LIST_SESSIONS" == true || "$LIST_TARGETS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --free-goal applies only to cleanup runs or --init-env (not --restore, --purge-sessions, --list-sessions, --list-targets, --check-config, --report, --check-health, --init-config, or --doctor).${NC}" >&2
  exit 1
fi
if [[ -n "$MIN_FREE" && ( -n "${RESTORE_TARGET:-}" || -n "${PURGE_TARGET:-}" || "$LIST_SESSIONS" == true || "$LIST_TARGETS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --min-free applies only to cleanup runs or --init-env (not --restore, --purge-sessions, --list-sessions, --list-targets, --check-config, --report, --check-health, --init-config, or --doctor).${NC}" >&2
  exit 1
fi

if [[ -n "$MIN_INTERVAL" && ( -n "${RESTORE_TARGET:-}" || -n "${PURGE_TARGET:-}" || "$LIST_SESSIONS" == true || "$LIST_TARGETS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --min-interval applies only to cleanup runs or --init-env (not --restore, --purge-sessions, --list-sessions, --list-targets, --check-config, --report, --check-health, --init-config, or --doctor).${NC}" >&2
  exit 1
fi

if [[ -n "$MIN_AGE_OVERRIDE" && ( -n "${RESTORE_TARGET:-}" || -n "${PURGE_TARGET:-}" || "$LIST_SESSIONS" == true || "$LIST_TARGETS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --min-age applies only to cleanup runs or --init-env (not --restore, --purge-sessions, --list-sessions, --list-targets, --check-config, --report, --check-health, --init-config, or --doctor).${NC}" >&2
  exit 1
fi

if [[ -n "$ACTION_TIMEOUT" && ( -n "${RESTORE_TARGET:-}" || -n "${PURGE_TARGET:-}" || "$LIST_SESSIONS" == true || "$LIST_TARGETS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --action-timeout applies only to cleanup runs or --init-env (not --restore, --purge-sessions, --list-sessions, --list-targets, --check-config, --report, --check-health, --init-config, or --doctor).${NC}" >&2
  exit 1
fi

if [[ -n "$MAX_DURATION" && ( -n "${RESTORE_TARGET:-}" || -n "${PURGE_TARGET:-}" || "$LIST_SESSIONS" == true || "$LIST_TARGETS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --max-duration applies only to cleanup runs or --init-env (not --restore, --purge-sessions, --list-sessions, --list-targets, --check-config, --report, --check-health, --init-config, or --doctor).${NC}" >&2
  exit 1
fi

if [[ -n "$TRASH_KEEP_DAYS" && ( -n "${RESTORE_TARGET:-}" || -n "${PURGE_TARGET:-}" || "$LIST_SESSIONS" == true || "$LIST_TARGETS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --trash-keep-days applies only to cleanup runs or --init-env (not --restore, --purge-sessions, --list-sessions, --list-targets, --check-config, --report, --check-health, --init-config, or --doctor).${NC}" >&2
  exit 1
fi

if [[ -n "$TRASH_MAX_SIZE" && ( -n "${RESTORE_TARGET:-}" || -n "${PURGE_TARGET:-}" || "$LIST_SESSIONS" == true || "$LIST_TARGETS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --trash-max-size applies only to cleanup runs or --init-env (not --restore, --purge-sessions, --list-sessions, --list-targets, --check-config, --report, --check-health, --init-config, or --doctor).${NC}" >&2
  exit 1
fi

if [[ -n "$TRASH_KEEP_LATEST" && ( -n "${RESTORE_TARGET:-}" || -n "${PURGE_TARGET:-}" || "$LIST_SESSIONS" == true || "$LIST_TARGETS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --trash-keep-latest applies only to cleanup runs or --init-env (not --restore, --purge-sessions, --list-sessions, --list-targets, --check-config, --report, --check-health, --init-config, or --doctor).${NC}" >&2
  exit 1
fi

# --init-env writes LINUX_CLEANER_TRASH_FREE_GOAL (a plain size token), so --trash-free-goal is allowed there.
if [[ -n "$TRASH_FREE_GOAL" && ( -n "${RESTORE_TARGET:-}" || -n "${PURGE_TARGET:-}" || "$LIST_SESSIONS" == true || "$LIST_TARGETS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --trash-free-goal applies only to cleanup runs or --init-env (not --restore, --purge-sessions, --list-sessions, --list-targets, --check-config, --report, --check-health, --init-config, or --doctor).${NC}" >&2
  exit 1
fi

if [[ "$NOTIFY_CLI" == true && ( -n "${RESTORE_TARGET:-}" || -n "${PURGE_TARGET:-}" || "$LIST_SESSIONS" == true || "$LIST_TARGETS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --notify applies only to cleanup runs or --init-env (not --restore, --purge-sessions, --list-sessions, --list-targets, --check-config, --report, --check-health, --init-config, or --doctor).${NC}" >&2
  exit 1
fi

if [[ "$FAIL_FAST_CLI" == true && ( -n "${RESTORE_TARGET:-}" || -n "${PURGE_TARGET:-}" || "$LIST_SESSIONS" == true || "$LIST_TARGETS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --fail-fast applies only to cleanup runs or --init-env (not --restore, --purge-sessions, --list-sessions, --list-targets, --check-config, --report, --check-health, --init-config, or --doctor).${NC}" >&2
  exit 1
fi

if [[ "$LIST_TARGETS" == true && ( -n "${RESTORE_TARGET:-}" || -n "${PURGE_TARGET:-}" || "$LIST_SESSIONS" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$INIT_ENV" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --list-targets cannot be combined with --restore, --purge-sessions, --list-sessions, --report, --check-health, --init-config, --init-env, or --doctor.${NC}" >&2
  exit 1
fi

if [[ "$CHECK_CONFIG" == true && ( -n "${RESTORE_TARGET:-}" || -n "${PURGE_TARGET:-}" || "$LIST_SESSIONS" == true || "$LIST_TARGETS" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$INIT_ENV" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --check-config cannot be combined with --restore, --purge-sessions, --list-sessions, --list-targets, --report, --check-health, --init-config, --init-env, or --doctor.${NC}" >&2
  exit 1
fi

if [[ "$REPORT" == true && ( -n "${RESTORE_TARGET:-}" || -n "${PURGE_TARGET:-}" || "$LIST_SESSIONS" == true || "$LIST_TARGETS" == true || "$CHECK_CONFIG" == true || "$INIT_CONFIG" == true || "$INIT_ENV" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --report cannot be combined with --restore, --purge-sessions, --list-sessions, --list-targets, --check-config, --init-config, --init-env, or --doctor.${NC}" >&2
  exit 1
fi

if [[ "$INIT_CONFIG" == true && ( -n "${RESTORE_TARGET:-}" || -n "${PURGE_TARGET:-}" || "$LIST_SESSIONS" == true || "$LIST_TARGETS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_ENV" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --init-config cannot be combined with --restore, --purge-sessions, --list-sessions, --list-targets, --check-config, --report, --check-health, --init-env, or --doctor.${NC}" >&2
  exit 1
fi

if [[ "$INIT_ENV" == true && ( -n "${RESTORE_TARGET:-}" || -n "${PURGE_TARGET:-}" || "$LIST_SESSIONS" == true || "$LIST_TARGETS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$DOCTOR" == true ) ]]; then
  echo -e "${RED}Error: --init-env cannot be combined with --restore, --purge-sessions, --list-sessions, --list-targets, --check-config, --report, --check-health, --init-config, or --doctor.${NC}" >&2
  exit 1
fi

# The timer reads LINUX_CLEANER_YES_DANGER from its env file; --init-env never writes it,
# so a --yes-danger here would be silently dropped.
if [[ "$INIT_ENV" == true && "$YES_DANGER_CLI" == true ]]; then
  echo -e "${RED}Error: --yes-danger cannot be combined with --init-env; unattended danger cleanup needs LINUX_CLEANER_YES_DANGER=1 set by hand in the env file.${NC}" >&2
  exit 1
fi

# --init-env scaffolds only its supported timer keys; options it does not write to the
# env file would otherwise be silently dropped.
if [[ "$INIT_ENV" == true && ( "$CONFIG_CLI" == true || "$EXCLUDE_CLI" == true || "$LOG_CLI" == true || "$LOG_MAX_SIZE_CLI" == true || "$LOG_FORMAT_CLI" == true ) ]]; then
  echo -e "${RED}Error: -c/--config, -e/--exclude, --log, --log-max-size, and --log-format cannot be combined with --init-env; set their LINUX_CLEANER_* keys by hand in the env file.${NC}" >&2
  exit 1
fi

if [[ "$DOCTOR" == true && ( -n "${RESTORE_TARGET:-}" || -n "${PURGE_TARGET:-}" || "$LIST_SESSIONS" == true || "$LIST_TARGETS" == true || "$CHECK_CONFIG" == true || "$REPORT" == true || "$INIT_CONFIG" == true || "$INIT_ENV" == true ) ]]; then
  echo -e "${RED}Error: --doctor cannot be combined with --restore, --purge-sessions, --list-sessions, --list-targets, --check-config, --report, --check-health, --init-config, or --init-env.${NC}" >&2
  exit 1
fi

session_mode_count=0
[[ -n "${RESTORE_TARGET:-}" ]] && session_mode_count=$((session_mode_count + 1))
[[ -n "${PURGE_TARGET:-}" ]] && session_mode_count=$((session_mode_count + 1))
[[ "$LIST_SESSIONS" == true ]] && session_mode_count=$((session_mode_count + 1))
if [[ "$session_mode_count" -gt 1 ]]; then
  echo -e "${RED}Error: --restore, --purge-sessions and --list-sessions cannot be combined.${NC}" >&2
  exit 1
fi

# A real purge reports through --json only when both --json and -f/--force came from
# the command line (it never prompts, and an inherited LINUX_CLEANER_FORCE or
# LINUX_CLEANER_JSON alone stays refused) and no --dry-run was given anywhere on it.
PURGE_JSON_RESULT=false
if [[ "$JSON_OUTPUT" == true && -n "$PURGE_TARGET" && "$DRY_RUN_EXPLICIT" != true \
      && "$FORCE_CLI" == true && "$JSON_CLI" == true && "$DRY_RUN_CLI_SEEN" != true ]]; then
  PURGE_JSON_RESULT=true
fi
if [[ "$JSON_OUTPUT" == true && ( \
      ( -n "$RESTORE_TARGET" && "$DRY_RUN_EXPLICIT" != true ) || \
      ( -n "$PURGE_TARGET" && "$DRY_RUN_EXPLICIT" != true && "$PURGE_JSON_RESULT" != true ) || "$INIT_CONFIG" == true || "$INIT_ENV" == true || \
      ( "$DRY_RUN" != true && "$INTERACTIVE" == true && "$LIST_TARGETS" != true && "$LIST_SESSIONS" != true && "$REPORT" != true && "$DOCTOR" != true && "$CHECK_CONFIG" != true ) \
    ) ]]; then
  echo -e "${RED}Error: --json is valid only with a cleanup run (--dry-run preview, or --clean/--force without --interactive), a --restore or --purge-sessions --dry-run preview, a --purge-sessions run with --json and -f/--force on the command line (no --dry-run), --list-targets, --list-sessions, --report, --doctor, or --check-config.${NC}" >&2
  exit 1
fi

if [[ "$JSON_OUTPUT" == true ]]; then
  QUIET=true
  # A mutating cleanup run keeps stdout for its one result object: every other stdout
  # write of the run (progress, result block, retention, helper output) goes to stderr.
  if [[ "$PURGE_JSON_RESULT" == true || ( "$DRY_RUN" != true && "$LIST_TARGETS" != true && "$LIST_SESSIONS" != true && "$REPORT" != true && "$DOCTOR" != true && "$CHECK_CONFIG" != true ) ]]; then
    # A fixed fd (8) so every helper spawn can close it beside fd 9: a long-lived
    # helper must not hold the caller's result pipe open after this run ends.
    exec 8>&1 1>&2
    JSON_RESULT_FD=8
  fi
fi

# Print the effective XDG base directory for variable NAME (arg 1), using its
# environment value only when it is an absolute path (starts with /), or
# DEFAULT (arg 2) when unset, empty, or relative (per XDG Base Directory spec).
_xdg_dir() {
  local name="$1" default="$2"
  local val="${!name:-}"
  if [[ "$val" == /* ]]; then
    printf '%s' "$val"
  else
    printf '%s' "$default"
  fi
}

# Set the output variable to the first regular config in search order. Keep
# the candidates and the paths actually searched for discovery diagnostics.
set_default_config_candidates() {
  local xdg_config_parent candidate
  xdg_config_parent=$(_xdg_dir XDG_CONFIG_HOME "$HOME/.config" && printf '.') || return 1
  xdg_config_parent=${xdg_config_parent%.}
  CONFIG_CANDIDATES=(
    "$xdg_config_parent/linux-cleaner/cleaner.conf"
    "/etc/linux-cleaner/cleaner.conf"
    "$SCRIPT_DIR/cleaner.conf")
  CHECK_CONFIG_SEARCHED=()
  for candidate in "${CONFIG_CANDIDATES[@]}"; do
    CHECK_CONFIG_SEARCHED+=("$candidate")
    [[ -f "$candidate" ]] && break
  done
  # With no match, the last candidate gives an actionable not-found path.
  printf -v "$1" '%s' "$candidate"
}

# Consume tokens from the expression only. A replacement is literal path data.
# For the wildcard name check, mark a whole token's dollar with an LF instead
# of inserting its value. Input paths cannot contain LF.
expand_path_safe() {
  local _eps_rest="$1" _eps_expanded="" _eps_text _eps_name _eps_value _eps_default
  [[ "$_eps_rest" != *$'\n'* ]] || return 1
  case "$_eps_rest" in \~|\~/*) _eps_rest="\$HOME${_eps_rest:1}" ;; esac
  while [[ "$_eps_rest" == *'$'* ]]; do
    _eps_text=${_eps_rest%%'$'*}
    _eps_rest=${_eps_rest#*'$'}
    # Spell out ASCII identifiers so token boundaries do not depend on locale.
    _eps_name=${_eps_rest%%[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_]*}
    _eps_rest=${_eps_rest#"$_eps_name"}
    case "$_eps_name" in
      HOME|USER) _eps_value="${!_eps_name:-}" ;;
      XDG_CACHE_HOME|XDG_CONFIG_HOME|XDG_DATA_HOME|XDG_STATE_HOME)
        case "$_eps_name" in
          XDG_CACHE_HOME) _eps_default="${HOME:-}/.cache" ;;
          XDG_CONFIG_HOME) _eps_default="${HOME:-}/.config" ;;
          XDG_DATA_HOME) _eps_default="${HOME:-}/.local/share" ;;
          XDG_STATE_HOME) _eps_default="${HOME:-}/.local/state" ;;
        esac
        _eps_value=$(_xdg_dir "$_eps_name" "$_eps_default" && printf '.') || return 1
        _eps_value=${_eps_value%.}
        ;;
      *) _eps_expanded+="${_eps_text}\$$_eps_name"; continue ;;
    esac
    if [[ "${3:-}" == mark-tokens ]]; then
      [[ "$_eps_value" == "\$$_eps_name" ]] || _eps_value=$'\n'$_eps_name
    else
      [[ "$_eps_value" != *$'\n'* ]] || return 1
    fi
    _eps_expanded+="$_eps_text$_eps_value"
  done
  _eps_expanded+="$_eps_rest"
  if [[ "$#" -gt 1 ]]; then
    printf -v "$2" '%s' "$_eps_expanded"
  else
    printf '%s' "$_eps_expanded"
  fi
}

# Verify parent/destination paths have no symlinks and do not overwrite existing files.
_check_user_file_dest() {
  local parent="$1" dest_dir="$2" dest="$3" label="$4" init_kind="$5"
  if [[ -L "$parent" ]]; then
    printf '%b%s%b\n' "$RED" "Error: Refusing to initialize ${init_kind}; parent directory '$parent' is a symlink." "$NC" >&2
    return 1
  fi
  if [[ -L "$dest_dir" ]]; then
    printf '%b%s%b\n' "$RED" "Error: Refusing to initialize ${init_kind}; directory '$dest_dir' is a symlink." "$NC" >&2
    return 1
  fi
  if [[ -e "$dest" || -L "$dest" ]]; then
    printf '%b%s%b\n' "$RED" "Error: ${label} already exists at '$dest'; refusing to overwrite." "$NC" >&2
    return 1
  fi
}

# Create DEST_DIR safely with 0700 umask and re-verify it is a real directory.
_prepare_user_file_dir() {
  local parent="$1" dest_dir="$2" init_kind="$3"
  if ! (umask 077; mkdir -p -- "$dest_dir"); then
    printf '%b%s%b\n' "$RED" "Error: Failed to create user config directory '$dest_dir'." "$NC" >&2
    return 1
  fi
  if [[ -L "$parent" || -L "$dest_dir" || ! -d "$dest_dir" ]]; then
    printf '%b%s%b\n' "$RED" "Error: Refusing to initialize ${init_kind}; '$dest_dir' is not a real directory." "$NC" >&2
    return 1
  fi
}

# Publish a staged temporary file TMP to DEST atomically with mode 0644 and no-overwrite semantics.
_publish_staged_user_file() {
  local tmp="$1" dest="$2" label="$3"
  if ! chmod 0644 "$tmp"; then
    rm -f -- "$tmp" || true
    printf '%b%s%b\n' "$RED" "Error: Failed to set permissions on '$tmp'." "$NC" >&2
    return 1
  fi
  if [[ -e "$dest" || -L "$dest" ]]; then
    rm -f -- "$tmp" || true
    printf '%b%s%b\n' "$RED" "Error: ${label} already exists at '$dest'; refusing to overwrite." "$NC" >&2
    return 1
  fi
  if ! mv -n -T -- "$tmp" "$dest"; then
    rm -f -- "$tmp" || true
    printf '%b%s%b\n' "$RED" "Error: Failed to move '$tmp' to '$dest'." "$NC" >&2
    return 1
  fi
  if [[ -e "$tmp" || -L "$tmp" ]]; then
    rm -f -- "$tmp" || true
    printf '%b%s%b\n' "$RED" "Error: ${label} already exists at '$dest'; refusing to overwrite." "$NC" >&2
    return 1
  fi
}

# Copy the active configuration file (or write a thin include| overlay) to the user config path without overwriting.
init_user_config() {
  local xdg_parent dest_dir dest src="" candidate tmp inc_src="" inc_trimmed="" inc_exp=""
  xdg_parent=$(_xdg_dir XDG_CONFIG_HOME "$HOME/.config" && printf '.') || return 1
  xdg_parent=${xdg_parent%.}
  # A trailing slash would make the symlink checks on this parent follow the link.
  while [[ "$xdg_parent" == ?*/ ]]; do xdg_parent=${xdg_parent%/}; done
  dest_dir="$xdg_parent/linux-cleaner"
  dest="$dest_dir/cleaner.conf"

  _check_user_file_dest "$xdg_parent" "$dest_dir" "$dest" "User config" "config" || return 1

  if [[ -n "$CONFIG_FILE" ]]; then
    if [[ -f "$CONFIG_FILE" && "$CONFIG_FILE" != "$dest" ]]; then
      src="$CONFIG_FILE"
    fi
  else
    for candidate in "/etc/linux-cleaner/cleaner.conf" "$SCRIPT_DIR/cleaner.conf"; do
      if [[ -f "$candidate" && "$candidate" != "$dest" ]]; then
        src="$candidate"
        break
      fi
    done
  fi

  if [[ -z "$src" ]]; then
    echo -e "${RED}Error: No source configuration file found to copy.${NC}" >&2
    return 1
  fi
  if [[ ! -r "$src" ]]; then
    printf '%b%s%b\n' "$RED" "Error: Configuration file '$src' is not readable." "$NC" >&2
    return 1
  fi

  if [[ "$INIT_OVERLAY" == true ]]; then
    inc_src=$(realpath -e -- "$src" 2>/dev/null && printf '.') || {
      printf '%b%s%b\n' "$RED" "Error: Could not resolve source configuration file '$src'." "$NC" >&2
      return 1
    }
    inc_src=${inc_src%.}
    inc_src=${inc_src%$'\n'}
    trim_to inc_trimmed "$inc_src"
    if [[ -z "$inc_src" || "$inc_src" != /* || "$inc_src" != "$inc_trimmed" || "$inc_src" == *'|'* || "$inc_src" == *$'\n'* || "$inc_src" == *$'\r'* || "$inc_src" == *[*?\[]* ]] \
       || ! expand_path_safe "$inc_src" inc_exp || [[ "$inc_exp" != "$inc_src" ]]; then
      printf '%b%s%b\n' "$RED" "Error: Source configuration path '$src' cannot be represented safely in an include directive." "$NC" >&2
      return 1
    fi
  fi

  _prepare_user_file_dir "$xdg_parent" "$dest_dir" "config" || return 1

  tmp=$(umask 077 && mktemp -- "$dest.tmp.XXXXXX") || return 1
  if [[ "$INIT_OVERLAY" == true ]]; then
    if ! printf '%s\n' \
      "# User overlay configuration for linux-cleaner" \
      "# Inherits upstream targets from the included config; add protect| or custom rows below." \
      "# Validate edits with: cleaner --check-config" \
      "include|${inc_src}" \
      "" \
      "# Example: protect a directory from cleanup rules" \
      "# protect|\$HOME/Projects" \
      "" \
      "# Example: add a custom cleanup target" \
      "# safe|My App Cache|\$HOME/.cache/my-app|Application cache files|7||" \
      >> "$tmp"; then
      rm -f -- "$tmp" || true
      printf '%b%s%b\n' "$RED" "Error: Failed to write overlay config to '$tmp'." "$NC" >&2
      return 1
    fi
  else
    if ! cp -- "$src" "$tmp"; then
      rm -f -- "$tmp" || true
      printf '%b%s%b\n' "$RED" "Error: Failed to copy '$src' to '$tmp'." "$NC" >&2
      return 1
    fi
  fi

  _publish_staged_user_file "$tmp" "$dest" "User config" || return 1

  if [[ "$INIT_OVERLAY" == true ]]; then
    echo "Created $dest layering over $inc_src; edit it, then check with: cleaner --check-config && cleaner --dry-run"
  else
    echo "Created $dest from $src; edit it, then preview with: cleaner --dry-run"
  fi
  return 0
}

if [[ "$INIT_CONFIG" == true ]]; then
  init_user_config
  exit $?
fi

# Copy the shipped systemd timer environment template to ~/.config/linux-cleaner/env without overwriting.
init_timer_env() {
  local dest_parent dest_dir dest src="" candidate tmp
  # KEY=value settings requested by --risk, --min-reclaim, --max-reclaim, --min-free,
  # --free-goal, --min-interval, --min-age, --action-timeout, --max-duration, --no-sudo, --notify,
  # --fail-fast, -q/--quiet, --debug, --skip-actions, --lock-wait, --skip-if-locked,
  # --trash-keep-days, --trash-max-size, and --trash-keep-latest, validated before
  # anything is created; values are plain tokens (no blanks or quotes) by construction.
  local -a set_keys=() set_vals=()
  local risk_int=0 risk_name=""
  if [[ "$RISK_CLI" == true ]]; then
    if ! _risk_to_int_to risk_int "$MAX_RISK"; then
      printf '%b%s%b\n' "$RED" "Error: Unknown risk level '${MAX_RISK}'. Valid levels are: safe, medium, danger." "$NC" >&2
      return 1
    fi
    case "$risk_int" in
      1) risk_name=safe ;;
      2) risk_name=medium ;;
      *) risk_name=danger ;;
    esac
    set_keys+=(LINUX_CLEANER_RISK)
    set_vals+=("$risk_name")
  fi
  if [[ "$MIN_RECLAIM_CLI" == true ]]; then
    if [[ "$MIN_RECLAIM" == *[!0123456789KMGTkmgt]* ]] || ! parse_size_bytes "$MIN_RECLAIM" >/dev/null; then
      printf '%b%s%b\n' "$RED" "Error: --min-reclaim expects a size such as 500M or 2G, got '${MIN_RECLAIM}'." "$NC" >&2
      return 1
    fi
    set_keys+=(LINUX_CLEANER_MIN_RECLAIM)
    set_vals+=("$MIN_RECLAIM")
  fi
  if [[ "$MAX_RECLAIM_CLI" == true ]]; then
    if [[ "$MAX_RECLAIM" == *[!0123456789KMGTkmgt]* ]] || ! parse_size_bytes "$MAX_RECLAIM" >/dev/null; then
      printf '%b%s%b\n' "$RED" "Error: --max-reclaim expects a size such as 500M or 2G, got '${MAX_RECLAIM}'." "$NC" >&2
      return 1
    fi
    set_keys+=(LINUX_CLEANER_MAX_RECLAIM)
    set_vals+=("$MAX_RECLAIM")
  fi
  if [[ "$MIN_FREE_CLI" == true ]]; then
    if [[ "$MIN_FREE" == *[!0123456789KMGTkmgt]* ]] || ! parse_size_bytes "$MIN_FREE" >/dev/null; then
      printf '%b%s%b\n' "$RED" "Error: --min-free expects a size such as 500M or 2G, got '${MIN_FREE}'." "$NC" >&2
      return 1
    fi
    set_keys+=(LINUX_CLEANER_MIN_FREE)
    set_vals+=("$MIN_FREE")
  fi
  if [[ "$FREE_GOAL_CLI" == true ]]; then
    if [[ "$FREE_GOAL" == *[!0123456789KMGTkmgt]* ]] || ! parse_size_bytes "$FREE_GOAL" >/dev/null; then
      printf '%b%s%b\n' "$RED" "Error: --free-goal expects a size such as 500M or 2G, got '${FREE_GOAL}'." "$NC" >&2
      return 1
    fi
    set_keys+=(LINUX_CLEANER_FREE_GOAL)
    set_vals+=("$FREE_GOAL")
  fi
  if [[ "$MIN_INTERVAL_CLI" == true ]]; then
    if ! is_valid_min_interval "$MIN_INTERVAL"; then
      printf '%b%s%b\n' "$RED" "Error: --min-interval expects an integer from 0 to 9223372036854775807 seconds, got '${MIN_INTERVAL}'." "$NC" >&2
      return 1
    fi
    set_keys+=(LINUX_CLEANER_MIN_INTERVAL)
    set_vals+=("$MIN_INTERVAL")
  fi
  if [[ "$MIN_AGE_CLI" == true ]]; then
    if [[ -z "$MIN_AGE_OVERRIDE" || "$MIN_AGE_OVERRIDE" == *[!0123456789]* ]]; then
      printf '%b%s%b\n' "$RED" "Error: --min-age expects a non-negative integer day count, got '${MIN_AGE_OVERRIDE}'." "$NC" >&2
      return 1
    fi
    set_keys+=(LINUX_CLEANER_MIN_AGE)
    set_vals+=("$MIN_AGE_OVERRIDE")
  fi
  if [[ "$ACTION_TIMEOUT_CLI" == true ]]; then
    if [[ -z "$ACTION_TIMEOUT" || "$ACTION_TIMEOUT" == *[!0123456789]* ]]; then
      printf '%b%s%b\n' "$RED" "Error: --action-timeout expects a non-negative integer second count, got '${ACTION_TIMEOUT}'." "$NC" >&2
      return 1
    fi
    set_keys+=(LINUX_CLEANER_ACTION_TIMEOUT)
    set_vals+=("$ACTION_TIMEOUT")
  fi
  if [[ "$MAX_DURATION_CLI" == true ]]; then
    if [[ -z "$MAX_DURATION" || "$MAX_DURATION" == *[!0123456789]* ]]; then
      printf '%b%s%b\n' "$RED" "Error: --max-duration expects a non-negative integer second count, got '${MAX_DURATION}'." "$NC" >&2
      return 1
    fi
    set_keys+=(LINUX_CLEANER_MAX_DURATION)
    set_vals+=("$MAX_DURATION")
  fi
  if [[ "$NO_SUDO_CLI" == true ]]; then
    set_keys+=(LINUX_CLEANER_NO_SUDO)
    set_vals+=(1)
  fi
  if [[ "$NOTIFY_CLI" == true ]]; then
    set_keys+=(LINUX_CLEANER_NOTIFY)
    set_vals+=(1)
  fi
  if [[ "$FAIL_FAST_CLI" == true ]]; then
    set_keys+=(LINUX_CLEANER_FAIL_FAST)
    set_vals+=(1)
  fi
  if [[ "$QUIET_CLI" == true ]]; then
    set_keys+=(LINUX_CLEANER_QUIET)
    set_vals+=(1)
  fi
  if [[ "$DEBUG_CLI" == true ]]; then
    set_keys+=(LINUX_CLEANER_DEBUG)
    set_vals+=(1)
  fi
  if [[ "$SKIP_ACTIONS_CLI" == true ]]; then
    set_keys+=(LINUX_CLEANER_SKIP_ACTIONS)
    set_vals+=(1)
  fi
  if [[ "$LOCK_WAIT_CLI" == true ]]; then
    if ! is_valid_lock_wait "$LOCK_WAIT"; then
      echo -e "${RED}Error: --lock-wait must be an integer from 0 to 2147483647 seconds.${NC}" >&2
      return 1
    fi
    set_keys+=(LINUX_CLEANER_LOCK_WAIT)
    set_vals+=("$LOCK_WAIT")
  fi
  if [[ "$SKIP_IF_LOCKED_CLI" == true ]]; then
    set_keys+=(LINUX_CLEANER_SKIP_IF_LOCKED)
    set_vals+=(1)
  fi
  # The global option checks already refused malformed retention values; these re-checks
  # pin the ASCII plain-token form the awk writer below splits on.
  if [[ "$TRASH_KEEP_DAYS_CLI" == true ]]; then
    if [[ -z "$TRASH_KEEP_DAYS" || "$TRASH_KEEP_DAYS" == *[!0123456789]* ]]; then
      printf '%b%s%b\n' "$RED" "Error: --trash-keep-days expects a non-negative integer day count, got '${TRASH_KEEP_DAYS}'." "$NC" >&2
      return 1
    fi
    set_keys+=(LINUX_CLEANER_TRASH_KEEP_DAYS)
    set_vals+=("$TRASH_KEEP_DAYS")
  fi
  if [[ "$TRASH_MAX_SIZE_CLI" == true ]]; then
    if [[ "$TRASH_MAX_SIZE" == *[!0123456789KMGTkmgt]* ]] || ! parse_size_bytes "$TRASH_MAX_SIZE" >/dev/null; then
      printf '%b%s%b\n' "$RED" "Error: --trash-max-size expects a size such as 500M or 10G, got '${TRASH_MAX_SIZE}'." "$NC" >&2
      return 1
    fi
    set_keys+=(LINUX_CLEANER_TRASH_MAX_SIZE)
    set_vals+=("$TRASH_MAX_SIZE")
  fi
  if [[ "$TRASH_KEEP_LATEST_CLI" == true ]]; then
    if [[ -z "$TRASH_KEEP_LATEST" || "$TRASH_KEEP_LATEST" == *[!0123456789]* || -z "${TRASH_KEEP_LATEST//0/}" ]]; then
      printf '%b%s%b\n' "$RED" "Error: --trash-keep-latest expects an integer count of at least 1, got '${TRASH_KEEP_LATEST}'." "$NC" >&2
      return 1
    fi
    set_keys+=(LINUX_CLEANER_TRASH_KEEP_LATEST)
    set_vals+=("$TRASH_KEEP_LATEST")
  fi
  if [[ "$TRASH_FREE_GOAL_CLI" == true ]]; then
    if [[ "$TRASH_FREE_GOAL" == *[!0123456789KMGTkmgt]* ]] || ! parse_size_bytes "$TRASH_FREE_GOAL" >/dev/null; then
      printf '%b%s%b\n' "$RED" "Error: --trash-free-goal expects a size such as 500M or 20G, got '${TRASH_FREE_GOAL}'." "$NC" >&2
      return 1
    fi
    set_keys+=(LINUX_CLEANER_TRASH_FREE_GOAL)
    set_vals+=("$TRASH_FREE_GOAL")
  fi

  dest_parent="${HOME%/}/.config"
  dest_dir="$dest_parent/linux-cleaner"
  dest="$dest_dir/env"

  _check_user_file_dest "$dest_parent" "$dest_dir" "$dest" "Timer env file" "timer env" || return 1

  local -a template_paths=(
    # @installed_env_template@
    "$SCRIPT_DIR/examples/linux-cleaner.env.example"
    "$SCRIPT_DIR/../share/linux-cleaner/linux-cleaner.env.example"
    "/usr/local/share/linux-cleaner/linux-cleaner.env.example"
    "/usr/share/linux-cleaner/linux-cleaner.env.example"
  )
  for candidate in "${template_paths[@]}"; do
    if [[ -f "$candidate" && ! -L "$candidate" && -r "$candidate" ]]; then
      src="$candidate"
      break
    fi
  done

  if [[ -z "$src" ]]; then
    echo -e "${RED}Error: No timer environment template (linux-cleaner.env.example) found to copy.${NC}" >&2
    return 1
  fi

  local src_real
  if src_real=$(realpath -e -- "$src" 2>/dev/null && printf '.'); then
    src="${src_real%.}"
    src="${src%$'\n'}"
  fi

  _prepare_user_file_dir "$dest_parent" "$dest_dir" "timer env" || return 1

  tmp=$(umask 077 && mktemp -- "$dest.tmp.XXXXXX") || return 1
  if ! cp -- "$src" "$tmp"; then
    rm -f -- "$tmp" || true
    printf '%b%s%b\n' "$RED" "Error: Failed to copy '$src' to '$tmp'." "$NC" >&2
    return 1
  fi

  local -a settings=()
  local set_summary="" i setting key
  if [[ "$TRASH_CLI" == true ]]; then
    settings+=(LINUX_CLEANER_TRASH=1 "LINUX_CLEANER_TRASH_KEEP_DAYS=${TRASH_KEEP_DAYS:-30}")
  fi
  for i in "${!set_keys[@]}"; do
    key="${set_keys[i]}"
    setting="$key=${set_vals[i]}"
    set_summary+="${set_summary:+, }$setting"
    if [[ "$TRASH_CLI" != true || "$key" != LINUX_CLEANER_TRASH_KEEP_DAYS ]]; then
      settings+=("$setting")
    fi
  done

  if [[ "${#settings[@]}" -gt 0 ]]; then
    local -A values=() assigned_lines=()
    local -a active_lines=() multiline_ranges=()
    local tmp_set keep_days_pattern='^0*30$' newlines
    # An explicit day count can replace an existing valid count.
    [[ "$TRASH_KEEP_DAYS_CLI" == true ]] && keep_days_pattern='^[0123456789]+$'
    for setting in "${settings[@]}"; do
      values["${setting%%=*}"]=""
    done
    if ! read_systemd_env_file "$tmp" values "" assigned_lines multiline_ranges; then
      rm -f -- "$tmp" || true
      printf '%b%s%b\n' "$RED" "Error: Failed to read staged timer environment file '$tmp'." "$NC" >&2
      return 1
    fi
    for setting in "${settings[@]}"; do
      key="${setting%%=*}"
      active_lines+=("${assigned_lines[$key]:-0}")
      [[ -n "${assigned_lines[$key]+set}" ]] || continue
      if [[ "${assigned_lines[$key]}" == 0 ]] \
         || [[ "$key" == LINUX_CLEANER_TRASH && ! "${values[$key]}" =~ ^(1|true|TRUE|yes|YES)$ ]] \
         || [[ "$TRASH_CLI" == true && "$key" == LINUX_CLEANER_TRASH_KEEP_DAYS && ! "${values[$key]}" =~ $keep_days_pattern ]]; then
        rm -f -- "$tmp" || true
        printf '%b%s%b\n' "$RED" "Error: Timer environment template '$src' has conflicting $key settings." "$NC" >&2
        return 1
      fi
    done

    tmp_set=$(umask 077 && mktemp -- "$dest.tmp-set.XXXXXX") || {
      rm -f -- "$tmp" || true
      return 1
    }
    # Replace whole assignments. A continuation also stays part of its value
    # when it happens to look like a commented example of an absent key.
    if ! newlines=$(wc -l < "$tmp") || ! LC_ALL=C awk -v newlines="$newlines" \
      -v settings="${settings[*]}" -v lines="${active_lines[*]}" -v ranges="${multiline_ranges[*]}" '
      BEGIN {
        n = split(settings, entry, " ")
        split(lines, active, " ")
        m = split(ranges, span, " ")
        for (i = 1; i <= m; i++) {
          split(span[i], bounds, ":")
          last[bounds[1]] = bounds[2]
        }
        for (i = 1; i <= n; i++) {
          key = substr(entry[i], 1, index(entry[i], "=") - 1)
          example[i] = "^[[:blank:]]*#[[:blank:]]*" key "[[:blank:]]*="
        }
      }
      NR <= through && replaced { next }
      # At EOF a newline inside an open quote would change the value.
      NR > newlines { ORS = "" }
      NR <= through { print; next }
      {
        through = last[NR] + 0
        replaced = 0
        for (i = 1; i <= n; i++) {
          if (NR == active[i] || (!active[i] && !done[i] && $0 ~ example[i])) {
            print entry[i]
            replaced = done[i] = 1
            next
          }
        }
        print
      }
      END {
        for (i = 1; i <= n; i++) {
          if (!done[i]) {
            if (ORS == "") { ORS = "\n"; print "" }
            print entry[i]
          }
        }
      }
    ' "$tmp" >> "$tmp_set" || ! mv -f -- "$tmp_set" "$tmp"; then
      rm -f -- "$tmp" "$tmp_set" || true
      printf '%b%s%b\n' "$RED" "Error: Failed to apply timer settings in '$tmp'." "$NC" >&2
      return 1
    fi

    assigned_lines=()
    if ! read_systemd_env_file "$tmp" values "" assigned_lines; then
      rm -f -- "$tmp" || true
      printf '%b%s%b\n' "$RED" "Error: Failed to read staged timer environment file '$tmp'." "$NC" >&2
      return 1
    fi
    for setting in "${settings[@]}"; do
      key="${setting%%=*}"
      if [[ "${assigned_lines[$key]:-0}" == 0 || "${values[$key]}" != "${setting#*=}" ]]; then
        rm -f -- "$tmp" || true
        printf '%b%s%b\n' "$RED" "Error: Staged timer environment file failed verification for $setting." "$NC" >&2
        return 1
      fi
    done
  fi

  _publish_staged_user_file "$tmp" "$dest" "Timer env file" || return 1

  if [[ "$risk_int" -gt 1 && "$TRASH_CLI" != true ]]; then
    echo "Warning: LINUX_CLEANER_RISK=${risk_name} makes the timer's unattended deletion of targets above safe irreversible; set LINUX_CLEANER_TRASH=1 (or scaffold with --trash) to quarantine them instead." >&2
  fi
  if [[ "$risk_int" -eq 3 ]]; then
    echo "Note: unattended timer runs still skip danger rows (their confirmation reads no answer) unless LINUX_CLEANER_YES_DANGER=1 is added to the env file by hand." >&2
  fi
  # With --trash-keep-days the retention line is reported in set_summary, not as the default.
  local trash_summary="LINUX_CLEANER_TRASH=1, LINUX_CLEANER_TRASH_KEEP_DAYS=30"
  [[ "$TRASH_KEEP_DAYS_CLI" == true ]] && trash_summary="LINUX_CLEANER_TRASH=1"
  if [[ "$TRASH_CLI" == true && -n "$set_summary" ]]; then
    echo "Created $dest from $src with quarantine enabled (${trash_summary}) and ${set_summary}; check with: cleaner --doctor"
  elif [[ "$TRASH_CLI" == true ]]; then
    echo "Created $dest from $src with quarantine enabled (${trash_summary}); check with: cleaner --doctor"
  elif [[ -n "$set_summary" ]]; then
    echo "Created $dest from $src with ${set_summary}; check with: cleaner --doctor"
  else
    echo "Created $dest from $src; edit it (for example set LINUX_CLEANER_TRASH=1 and LINUX_CLEANER_TRASH_KEEP_DAYS=30), then check with: cleaner --doctor"
  fi
  return 0
}

if [[ "$INIT_ENV" == true ]]; then
  init_timer_env
  exit $?
fi

CHECK_CONFIG_PRE_STATUS=""
CHECK_CONFIG_PRE_ERROR=""
CHECK_CONFIG_SEARCHED=()
CONFIG_CANDIDATES=()
# Check if config file exists (only if not restoring, purging, or listing sessions)
if [[ -z "${RESTORE_TARGET:-}" && -z "${PURGE_TARGET:-}" && -z "$HOLD_TARGET" && -z "$RELEASE_TARGET" && "$LIST_SESSIONS" != true && "$REPORT" != true && "$DOCTOR" != true && "$INIT_ENV" != true ]]; then
  # Search only when neither the CLI nor the environment selected a config.
  [[ -n "$CONFIG_FILE" ]] && CONFIG_EXPLICIT=true
  if [[ -z "$CONFIG_FILE" ]]; then
    set_default_config_candidates CONFIG_FILE || exit 1
    if [[ "$CONFIG_FILE" != "${CONFIG_CANDIDATES[0]}" ]]; then
      CONFIG_DISCOVERED=true
    fi
  fi
  if [[ ! -f "$CONFIG_FILE" ]]; then
    if [[ "$CHECK_CONFIG" == true && "$JSON_OUTPUT" == true ]]; then
      CHECK_CONFIG_PRE_STATUS="not_found"
      CHECK_CONFIG_PRE_ERROR="Configuration file not found at '$CONFIG_FILE'"
    else
      printf '%b%s%b\n' "$RED" "Error: Configuration file not found at '$CONFIG_FILE'" "$NC" >&2
      if [[ ${#CONFIG_CANDIDATES[@]} -gt 0 ]]; then
        printf '  searched: %s\n' "${CONFIG_CANDIDATES[@]}" >&2
        echo "Run 'cleaner --doctor' to check the environment." >&2
      fi
      exit 1
    fi
  elif [[ ! -r "$CONFIG_FILE" ]]; then
    if [[ "$CHECK_CONFIG" == true && "$JSON_OUTPUT" == true ]]; then
      CHECK_CONFIG_PRE_STATUS="not_readable"
      CHECK_CONFIG_PRE_ERROR="Configuration file '$CONFIG_FILE' is not readable"
    else
      printf '%b%s%b\n' "$RED" "Error: Configuration file '$CONFIG_FILE' is not readable" "$NC" >&2
      exit 1
    fi
  fi
fi

name_matches_any() {
  local name="$1" p
  shift
  for p in "$@"; do
    if [[ "$name" == *"$p"* ]]; then
      return 0
    fi
  done
  return 1
}

# Split a comma-separated --only-target / --exclude-target value into trimmed
# substrings. Returns 1 when any entry is empty (an empty entry would match every NAME).
_split_name_patterns_status() {
  local _snps_val="$1" _snps_pat _snps_rest="$1"
  local -n _snps_out="$2"
  _snps_out=()
  [[ -z "$_snps_val" ]] && return 0
  while :; do
    trim_to _snps_pat "${_snps_rest%%,*}"
    [[ -n "$_snps_pat" ]] || return 1
    _snps_out+=("$_snps_pat")
    [[ "$_snps_rest" == *,* ]] || break
    _snps_rest="${_snps_rest#*,}"
  done
  return 0
}

split_name_patterns() {
  local flag="$1" value="$2"
  if ! _split_name_patterns_status "$value" "$3"; then
    printf '%b%s%b\n' "$RED" "Error: ${flag} contains an empty pattern in '${value}'." "$NC" >&2
    exit 1
  fi
}

ONLY_TARGET_PATTERNS=()
EXCLUDE_TARGET_PATTERNS=()
split_name_patterns --only-target "$ONLY_TARGET" ONLY_TARGET_PATTERNS
split_name_patterns --exclude-target "$EXCLUDE_TARGET" EXCLUDE_TARGET_PATTERNS
only_target_matched=false
name_filter_kept=false
path_filter_matched=false
path_filter_matched_count=0
exclude_path_kept=false
exclude_path_kept_count=0
age_filter_matched=false
age_filter_matched_count=0
action_filter_kept=false
action_filter_kept_count=0
SELECTED_TARGET_PATH=""

target_name_included() {
  local name="$1"
  if [[ "$RETRY_FAILED" == true ]]; then
    [[ -n "${RETRY_FAILED_SET[$name]+set}" ]] || return 1
  elif [[ -n "$ONLY_TARGET" ]]; then
    name_matches_any "$name" "${ONLY_TARGET_PATTERNS[@]}" || return 1
  elif [[ -n "$ONLY_TARGET_EXACT" ]]; then
    [[ "$name" == "$ONLY_TARGET_EXACT" ]] || return 1
  fi
  return 0
}

target_name_excluded() {
  local name="$1"
  if [[ -n "$EXCLUDE_TARGET" ]] && name_matches_any "$name" "${EXCLUDE_TARGET_PATTERNS[@]}"; then
    return 0
  fi
  if [[ -n "$EXCLUDE_TARGET_EXACT" && "$name" == "$EXCLUDE_TARGET_EXACT" ]]; then
    return 0
  fi
  return 1
}

select_target_name() {
  local name="$1"
  if [[ "$RETRY_FAILED" == true ]]; then
    target_name_included "$name" || return 1
    RETRY_FAILED_MATCHED["$name"]=1
    only_target_matched=true
  elif [[ -n "$ONLY_TARGET" || -n "$ONLY_TARGET_EXACT" ]]; then
    target_name_included "$name" || return 1
    only_target_matched=true
  fi
  if target_name_excluded "$name"; then
    return 1
  fi
  name_filter_kept=true
}

# Record selection-filter matches for expandable rows that emitted no targets.
# Rows with matches are judged strictly by those matches.
record_configured_target_names() {
  local rec_idx row_key line pipes fields risk name raw_path custom_clean_cmd expanded stripped excl_lit
  local prefix depth max_depth has_globstar leaf norm_raw_path find_pattern tail_part token_pattern
  if [[ "${_CFG_REC_LOADED:-false}" != true || "${_CFG_REC_LOADED_CONFIG:-}" != "$CONFIG_FILE" ]]; then
    load_config_lines || return 1
  fi
  for rec_idx in "${!CFG_REC_LINES[@]}"; do
    row_key="${CFG_REC_FILES[$rec_idx]}:${CFG_REC_LINENOS[$rec_idx]}"
    [[ -n "${_CFG_EMITTED_ROWS[$row_key]+set}" ]] && continue
    line="${CFG_REC_LINES[$rec_idx]}"
    pipes="${line//[^|]/}"
    fields=$(( ${#pipes} + 1 ))
    [[ "$fields" -lt 5 || "$fields" -gt 8 ]] && continue
    IFS='|' read -r risk name raw_path _ _ _ custom_clean_cmd _ <<< "$line"
    trim_to risk "$risk"
    [[ -z "$risk" || "$risk" =~ ^# || "$risk" == "protect" ]] && continue
    trim_to name "$name"
    [[ -z "$name" ]] && continue
    trim_to raw_path "${raw_path:-}"
    trim_to custom_clean_cmd "${custom_clean_cmd:-}"
    [[ "$raw_path" == *[*?]* || "$custom_clean_cmd" == "filter:cxx_build" ]] || continue
    select_target_name "$name" || continue
    # --only-path requires an existing target under ONLY_PATH, so out-of-scope
    # zero-match rows must never satisfy exclude/action/age filters.
    [[ -n "$ONLY_PATH" ]] && continue
    if [[ -n "$EXCLUDE_PATH" ]]; then
      strip_trailing_slashes_to excl_lit "$EXCLUDE_PATH"
      if [[ "$raw_path" == *[*?]* ]]; then
        _expand_glob_parse_pattern "$raw_path" || continue
        [[ "$norm_raw_path" == /* && "$norm_raw_path" != *'['* && "$norm_raw_path" != *']'* ]] || continue
        [[ -n "$prefix" ]] || continue
        if [[ "$excl_lit" == / || "$prefix" == "$excl_lit" || "$prefix" == "$excl_lit"/* ]]; then
          continue
        fi
        if resolve_existing_path "$prefix" \
           && [[ "$EXCLUDE_PATH_CANONICAL" == / || "$RESOLVED_PATH" == "$EXCLUDE_PATH_CANONICAL" || "$RESOLVED_PATH" == "$EXCLUDE_PATH_CANONICAL"/* ]]; then
          continue
        fi
      else
        expand_path_safe "$raw_path" expanded || continue
        strip_trailing_slashes_to stripped "$expanded"
        if [[ "$excl_lit" == / || "$stripped" == "$excl_lit" || "$stripped" == "$excl_lit"/* || "$excl_lit" == "$stripped"/* ]]; then
          continue
        fi
        if resolve_existing_path "$expanded" && path_matches_exclude_canonical "$RESOLVED_PATH"; then
          continue
        fi
      fi
      exclude_path_kept=true
      exclude_path_kept_count=$((exclude_path_kept_count + 1))
    fi
    select_target_action "$custom_clean_cmd" || continue
    if [[ -n "$MIN_AGE_OVERRIDE" ]]; then
      [[ "$custom_clean_cmd" == action:* ]] && continue
      age_filter_matched=true
      age_filter_matched_count=$((age_filter_matched_count + 1))
    fi
  done
}

resolve_existing_path() {
  local resolved
  # Preserve trailing line feeds until they can be rejected, not silently stripped.
  resolved=$(realpath -e -- "$1" 2>/dev/null && printf '.') || return 1
  resolved=${resolved%.}
  resolved=${resolved%$'\n'}
  [[ "$resolved" == /* && "$resolved" != *$'\n'* ]] || return 1
  RESOLVED_PATH="$resolved"
}

# Give back one row's contribution to a selection flag and its counter.
_undo_selection_count() {
  local -n _usc_flag="$1" _usc_count="$2"
  if (( _usc_count <= 1 )); then
    _usc_count=0
    _usc_flag=false
  else
    _usc_count=$((_usc_count - 1))
  fi
}

path_matches_only_canonical() {
  local target="$1"
  [[ "$ONLY_PATH_CANONICAL" == / || "$target" == "$ONLY_PATH_CANONICAL" || "$target" == "$ONLY_PATH_CANONICAL"/* ]]
}

path_matches_exclude_canonical() {
  local target="$1"
  [[ "$EXCLUDE_PATH_CANONICAL" == / || "$target" == "$EXCLUDE_PATH_CANONICAL" || "$target" == "$EXCLUDE_PATH_CANONICAL"/* || "$EXCLUDE_PATH_CANONICAL" == "$target"/* ]]
}

select_target_path() {
  local expanded="${3:-}" stripped excl_lit
  if [[ -n "$ONLY_PATH" ]]; then
    [[ "$2" == action:* ]] && return 1
    [[ -n "$expanded" ]] || expand_path_safe "$1" expanded || return 1
    resolve_existing_path "$expanded" || return 1
    SELECTED_TARGET_PATH="$RESOLVED_PATH"
    if path_matches_only_canonical "$SELECTED_TARGET_PATH"; then
      path_filter_matched=true
      path_filter_matched_count=$((path_filter_matched_count + 1))
    else
      return 1
    fi
  fi
  if [[ -n "$EXCLUDE_PATH" ]]; then
    if [[ -n "$expanded" ]] || expand_path_safe "$1" expanded; then
      stripped=$(strip_trailing_slashes "$expanded")
      excl_lit=$(strip_trailing_slashes "$EXCLUDE_PATH")
      if [[ "$excl_lit" == / || "$stripped" == "$excl_lit" || "$stripped" == "$excl_lit"/* || "$excl_lit" == "$stripped"/* ]]; then
        return 1
      fi
      if resolve_existing_path "$expanded"; then
        if path_matches_exclude_canonical "$RESOLVED_PATH"; then
          return 1
        fi
      fi
    fi
    exclude_path_kept=true
    exclude_path_kept_count=$((exclude_path_kept_count + 1))
  fi
  return 0
}

select_target_action() {
  if [[ "$SKIP_ACTIONS" == true ]]; then
    [[ "$1" == action:* ]] && return 1
    action_filter_kept=true
    action_filter_kept_count=$((action_filter_kept_count + 1))
  fi
  return 0
}

check_target_selection() {
  if [[ "$RETRY_FAILED" == true ]]; then
    local rf_name
    for rf_name in "${RETRY_FAILED_LIST[@]}"; do
      if [[ -z "${RETRY_FAILED_MATCHED[$rf_name]+set}" ]]; then
        printf '%b%s%b\n' "$RED" "Error: No config target NAME matches '--retry-failed' entry '${rf_name}'." "$NC" >&2
        return 1
      fi
    done
  fi
  if [[ -n "$ONLY_TARGET" && "$only_target_matched" != true ]]; then
    printf '%b%s%b\n' "$RED" "Error: No config target NAME matches '--only-target ${ONLY_TARGET}'." "$NC" >&2
    return 1
  fi
  if [[ -n "$ONLY_TARGET_EXACT" && "$only_target_matched" != true ]]; then
    printf '%b%s%b\n' "$RED" "Error: No config target NAME matches '--only-target-exact ${ONLY_TARGET_EXACT}'." "$NC" >&2
    return 1
  fi
  if [[ -n "$EXCLUDE_TARGET" && "$name_filter_kept" != true ]]; then
    printf '%b%s%b\n' "$RED" "Error: --exclude-target ${EXCLUDE_TARGET} left no config targets to process." "$NC" >&2
    return 1
  fi
  if [[ -n "$EXCLUDE_TARGET_EXACT" && "$name_filter_kept" != true ]]; then
    printf '%b%s%b\n' "$RED" "Error: --exclude-target-exact ${EXCLUDE_TARGET_EXACT} left no config targets to process." "$NC" >&2
    return 1
  fi
  if [[ -n "$ONLY_PATH" && "$path_filter_matched" != true ]]; then
    echo "Error: No eligible config target resolves at or below '--only-path ${ONLY_PATH}'." >&2
    return 1
  fi
  if [[ -n "$EXCLUDE_PATH" && "$exclude_path_kept" != true ]]; then
    echo "Error: --exclude-path ${EXCLUDE_PATH} left no config targets to process." >&2
    return 1
  fi
  if [[ "$SKIP_ACTIONS" == true && "$action_filter_kept" != true ]]; then
    echo "Error: --skip-actions left no config targets to process." >&2
    return 1
  fi
  if [[ -n "$MIN_AGE_OVERRIDE" && "$age_filter_matched" != true ]]; then
    echo "Error: No eligible config target remains for '--min-age ${MIN_AGE_OVERRIDE}' (action:* rows are skipped)." >&2
    return 1
  fi
  return 0
}

# User-facing status lines (per-target progress, headers). Suppressed by --quiet;
# errors and final summaries still print via echo/stderr.
status_echo() {
  if [[ "$QUIET" == true ]]; then
    return 0
  fi
  printf '%s\n' "$*"
}

debug_echo() {
  if [[ "$DEBUG" != true ]]; then
    return 0
  fi
  status_echo "$@"
}

json_escape() {
  local LC_ALL=C s="$1" code octal control escaped
  if [[ "$s" == *[\\\"[:cntrl:]]* ]]; then
    s=${s//\\/\\\\}
    s=${s//\"/\\\"}
    s=${s//$'\b'/\\b}
    s=${s//$'\f'/\\f}
    s=${s//$'\n'/\\n}
    s=${s//$'\r'/\\r}
    s=${s//$'\t'/\\t}

    if [[ "$s" == *[[:cntrl:]]* ]]; then
      # Bash strings cannot contain NUL; encode every other representable C0 byte.
      for ((code = 1; code < 32; code++)); do
        case "$code" in 8|9|10|12|13) continue ;; esac
        printf -v octal '%03o' "$code"
        printf -v control '%b' "\\$octal"
        printf -v escaped '\\u%04x' "$code"
        s=${s//"$control"/"$escaped"}
      done
    fi
  fi
  if [[ "$s" == *[![:ascii:]]* ]]; then
    # Match runs of UTF-8 scalar values bytewise. The second-byte bounds
    # exclude overlong encodings, surrogates and values above U+10FFFF.
    local ascii=$'[\x01-\x7f]' cont=$'[\x80-\xbf]'
    local utf8_2=$'[\xc2-\xdf]'$cont
    local utf8_3=$'(\xe0[\xa0-\xbf]|[\xe1-\xec\xee-\xef][\x80-\xbf]|\xed[\x80-\x9f])'$cont
    local utf8_4=$'(\xf0[\x90-\xbf]|[\xf1-\xf3][\x80-\xbf]|\xf4[\x80-\x8f])'$cont$cont
    local prefix="^($ascii|$utf8_2|$utf8_3|$utf8_4)+" display=""
    while [[ -n "$s" ]]; do
      if [[ "$s" =~ $prefix ]]; then
        display+=${BASH_REMATCH[0]}
        s=${s:${#BASH_REMATCH[0]}}
      else
        display+='\ufffd'
        s=${s:1}
      fi
    done
    s=$display
  fi
  if [[ "$#" -gt 1 ]]; then
    printf -v "$2" '%s' "$s"
  else
    printf '%s' "$s"
  fi
}

# Store in variable $1 the machine id slug of target NAME $2: ASCII letters
# lowercased, each run of other bytes (including non-ASCII characters) collapsed
# to "_", leading/trailing "_" trimmed, and "target" when nothing is left. Case
# folding maps letters explicitly, never through ${x,,} or [A-Z] ranges, so a
# Turkish locale cannot fold "I" to dotless "ı".
target_name_slug_to() {
  local __src="$2" __out="" __c __head __i __pending=false
  local __upper=ABCDEFGHIJKLMNOPQRSTUVWXYZ __lower=abcdefghijklmnopqrstuvwxyz
  for ((__i = 0; __i < ${#__src}; __i++)); do
    __c=${__src:__i:1}
    case "$__c" in
      [abcdefghijklmnopqrstuvwxyz0123456789]) ;;
      [ABCDEFGHIJKLMNOPQRSTUVWXYZ])
        __head=${__upper%%"$__c"*}
        __c=${__lower:${#__head}:1}
        ;;
      *)
        __pending=true
        continue
        ;;
    esac
    if [[ "$__pending" == true && -n "$__out" ]]; then
      __out+="_"
    fi
    __pending=false
    __out+="$__c"
  done
  printf -v "$1" '%s' "${__out:-target}"
}

# Fill array $1 with one unique id per element of the remaining arguments
# (target names, in output order): the slug of each name, with later duplicates
# suffixed _2, _3, ... until unused within this list.
target_ids_to() {
  local -n _tid_out="$1"
  local __name __base __id __n
  shift
  local -A __used=() __next_suffix=()
  local -a __ids=()
  for __name in "$@"; do
    target_name_slug_to __base "$__name"
    __id="$__base"
    __n=${__next_suffix[$__base]:-2}
    while [[ -n "${__used[$__id]+set}" ]]; do
      __id="${__base}_${__n}"
      __n=$((__n + 1))
    done
    __next_suffix[$__base]=$__n
    __used[$__id]=1
    __ids+=("$__id")
  done
  _tid_out=("${__ids[@]}")
}

emit_incomplete_discovery_json() {
  (( ${#incomplete_discovery[@]} )) || return 0
  local i escaped_issue
  printf ',"incomplete_discovery":['
  for i in "${!incomplete_discovery[@]}"; do
    [[ "$i" == 0 ]] || printf ','
    json_escape "${incomplete_discovery[$i]}" escaped_issue
    printf '"%s"' "$escaped_issue"
  done
  printf ']'
}

emit_dry_run_json() {
  local i first=true config total_human
  local name path risk size_human status desc min_age reason
  local -a dr_ids=()
  target_ids_to dr_ids "${json_names[@]}"
  json_escape "$CONFIG_FILE" config
  json_escape "$(format_bytes "$total_reclaimable_bytes")" total_human
  printf '{'
  printf '"config":"%s",' "$config"
  printf '"total_reclaimable_bytes":%s,' "$total_reclaimable_bytes"
  printf '"total_reclaimable_human":"%s",' "$total_human"
  printf '"would_skip":%s,' "$preview_would_skip"
  printf '"hidden_by_risk":{"medium":%s,"danger":%s,"names":[' "$hidden_medium" "$hidden_danger"
  for i in "${!hidden_risk_name_list[@]}"; do
    [[ "$i" -gt 0 ]] && printf ','
    json_escape "${hidden_risk_name_list[$i]}" name
    printf '"%s"' "$name"
  done
  printf ']},'
  printf '"targets":['
  for i in "${!json_names[@]}"; do
    if [[ "$first" == true ]]; then
      first=false
    else
      printf ','
    fi
    size_human=$(format_bytes "${json_bytes[$i]}")
    [[ "${json_runtime_sized[$i]:-false}" == true ]] && size_human="size at run time"
    json_escape "${json_names[$i]}" name
    json_escape "${json_paths[$i]}" path
    json_escape "${json_risks[$i]}" risk
    json_escape "$size_human" size_human
    json_escape "${json_statuses[$i]}" status
    json_escape "${json_descs[$i]}" desc
    json_escape "${json_ages[$i]}" min_age
    json_escape "${json_reasons[$i]:-}" reason
    printf '{"name":"%s","id":"%s","path":"%s","risk":"%s","bytes":%s,"size_human":"%s","status":"%s","description":"%s","min_age_days":"%s","size_at_run_time":%s,"reason":"%s","trash_policy":"%s"' \
      "$name" "${dr_ids[$i]}" "$path" "$risk" "${json_bytes[$i]}" "$size_human" "$status" "$desc" \
      "$min_age" "${json_runtime_sized[$i]:-false}" "$reason" "${json_trash_policies[$i]:-inherit}"
    # --show-matches: the eligible paths of each target the text listing expands.
    [[ -z "${json_matches[$i]:-}" ]] || printf ',"matches":%s' "${json_matches[$i]}"
    printf '}'
  done
  printf ']'
  emit_incomplete_discovery_json
  printf '}\n'
}

emit_list_targets_json() {
  local -a lt_names=() lt_risks=() lt_paths=() lt_descs=() lt_min_ages=() lt_procs=() lt_actions=() lt_policies=()
  local config_src_file config_lineno config_line config_match
  local risk name raw_path desc min_age check_procs custom_clean_cmd trash_policy
  local i first=true

  if [[ "${_CFG_VALIDATED:-false}" == true && "${_CFG_VALIDATED_CONFIG:-}" == "$CONFIG_FILE" && "${_CFG_HAS_EXPANDABLE:-false}" != true ]]; then
    for i in "${!CFG_TGT_NAMES[@]}"; do
      name="${CFG_TGT_NAMES[$i]}"
      select_target_name "$name" || continue
      raw_path="${CFG_TGT_PATHS[$i]}"
      custom_clean_cmd="${CFG_TGT_ACTIONS[$i]}"
      select_target_path "$raw_path" "$custom_clean_cmd" || continue
      select_target_action "$custom_clean_cmd" || continue
      lt_names+=("$name")
      lt_risks+=("${CFG_TGT_RISKS[$i]}")
      lt_paths+=("$raw_path")
      lt_descs+=("${CFG_TGT_DESCS[$i]}")
      lt_min_ages+=("${CFG_TGT_MIN_AGES[$i]}")
      lt_procs+=("${CFG_TGT_PROCS[$i]}")
      lt_actions+=("$custom_clean_cmd")
      # validate_config_file allows only '' or 'quarantine'; empty inherits --trash.
      lt_policies+=("${CFG_TGT_POLICIES[$i]:-inherit}")
    done
  else
    _CFG_EMITTED_ROWS=()
    EXPAND_CONFIG_READ_ERROR=false
    while read_expanded_config_row; do
      _CFG_EMITTED_ROWS["${config_src_file}:${config_lineno}"]=1
      # validate_config_file already rejected malformed records before this runs.
      IFS='|' read -r risk name raw_path desc min_age check_procs custom_clean_cmd trash_policy <<< "$config_line"
      trim_to risk "$risk"
      [[ -z "$risk" || "$risk" =~ ^# ]] && continue
      trim_to name "$name"
      select_target_name "$name" || continue
      trim_to raw_path "$raw_path"
      trim_to desc "$desc"
      trim_to min_age "$min_age"
      trim_to check_procs "${check_procs:-}"
      trim_to custom_clean_cmd "${custom_clean_cmd:-}"
      trim_to trash_policy "${trash_policy:-}"
      select_target_path "$raw_path" "$custom_clean_cmd" "$config_match" || continue
      select_target_action "$custom_clean_cmd" || continue
      lt_names+=("$name")
      lt_risks+=("$risk")
      lt_paths+=("${config_match:-$raw_path}")
      lt_descs+=("$desc")
      lt_min_ages+=("$min_age")
      lt_procs+=("$check_procs")
      lt_actions+=("$custom_clean_cmd")
      lt_policies+=("${trash_policy:-inherit}")
    done < <(expand_config_globs)
    [[ "$EXPAND_CONFIG_READ_ERROR" != true ]] || return 1
    record_configured_target_names || return 1
  fi

  check_target_selection || return 1
  local -a lt_ids=()
  target_ids_to lt_ids "${lt_names[@]}"
  printf '{'
  printf '"config":"%s",' "$(json_escape "$CONFIG_FILE")"
  printf '"targets":['
  for i in "${!lt_names[@]}"; do
    if [[ "$first" == true ]]; then
      first=false
    else
      printf ','
    fi
    json_escape "${lt_names[$i]}" name
    json_escape "${lt_risks[$i]}" risk
    json_escape "${lt_paths[$i]}" raw_path
    json_escape "${lt_descs[$i]}" desc
    json_escape "${lt_min_ages[$i]}" min_age
    json_escape "${lt_procs[$i]}" check_procs
    json_escape "${lt_actions[$i]}" custom_clean_cmd
    printf '{"name":"%s","id":"%s","risk":"%s","path":"%s","description":"%s","min_age_days":"%s","check_processes":"%s","custom_action":"%s","trash_policy":"%s"}' \
      "$name" "${lt_ids[$i]}" "$risk" "$raw_path" "$desc" "$min_age" "$check_procs" "$custom_clean_cmd" "${lt_policies[$i]}"
  done
  printf ']'
  emit_incomplete_discovery_json
  printf '}\n'
}

# How many directory levels below the literal prefix a "**" pattern component may
# span. Bounded on purpose: a mistyped recursive pattern must not walk an
# arbitrarily deep tree. Documented in docs/configuration.md and cleaner.1.
GLOB_RECURSION_MAX_DEPTH=10

has_direct_cxx_build_marker() {
  local dir="$1" marker
  for marker in CMakeCache.txt CMakeFiles build.ninja meson-info compile_commands.json .qmake.stash; do
    [[ ! -L "$dir/$marker" && ( -f "$dir/$marker" || -d "$dir/$marker" ) ]] && return 0
  done
  return 1
}

# True when a directory looks like a C or C++ build tree. Checked by contents, not
# by name: a directory called "builder" or "buildMatchFn" holds source, and one
# called "build" may hold documentation. Refuse source roots even for in-source
# builds, then require a real file or directory build-system marker.
is_cxx_build_dir() {
  local dir="$1" git_entry kit saw_kit=false
  [[ ! -L "$dir" && -d "$dir" ]] || return 1
  [[ ! -e "$dir/CMakeLists.txt" && ! -e "$dir/meson.build" ]] || return 1
  # A build tree never holds a repository: a .git within two levels means this is a
  # directory of projects (a "builds" folder of checkouts), not build output.
  git_entry=$(find "$dir" -mindepth 1 -maxdepth 2 -name .git -print -quit 2>/dev/null) || return 1
  [[ -z "$git_entry" ]] || return 1
  has_direct_cxx_build_marker "$dir" && return 0

  # Without a direct marker, every entry must be a marked kit (e.g. Desktop-Debug).
  # Read names byte-for-byte and let pipefail reject an incomplete listing.
  find "$dir" -mindepth 1 -maxdepth 1 -print0 2>/dev/null | {
    local read_rc=0
    while read_rc=0; IFS= LC_ALL=C read -r -d '' kit || read_rc=$?; (( read_rc == 0 )); do
      [[ ! -L "$kit" && -d "$kit" ]] || return 1
      [[ ! -e "$kit/CMakeLists.txt" && ! -e "$kit/meson.build" ]] || return 1
      has_direct_cxx_build_marker "$kit" || return 1
      saw_kit=true
    done
    (( read_rc <= 128 )) && [[ "$saw_kit" == true ]]
  }
}

# True when a candidate path relative to the literal prefix ($1) matches a
# pattern tail ($2) component by component. A "**" component spans one or more
# whole directory components; any other pattern component matches exactly one
# component via [[ "$comp" == $pat ]] (pattern matching, not pathname expansion).
_glob_parts_match() {
  local ci="$1" pi="$2" cn="${#cand_parts[@]}" pn="${#pat_parts[@]}"
  local pat rem limit
  while [[ "$pi" -lt "$pn" ]]; do
    pat="${pat_parts[$pi]}"
    if [[ "$pat" == "**" ]]; then
      limit=$cn
      if [[ "$check_tokens" == true ]]; then
        # A recursive wildcard cannot supply a marked placeholder dollar.
        for (( limit=ci; limit<cn; limit++ )); do
          [[ "${cand_parts[limit]}" != *$'\n'* ]] || break
        done
      fi
      while [[ $((pi + 1)) -lt "$pn" && "${pat_parts[$((pi + 1))]}" == "**" ]]; do
        pi=$((pi + 1))
        ci=$((ci + 1))
      done
      # "**" must consume at least one component.
      ci=$((ci + 1))
      [[ "$ci" -gt "$limit" ]] && return 1
      pi=$((pi + 1))
      if [[ "$pi" -eq "$pn" ]]; then
        [[ "$limit" -eq "$cn" ]]
        return
      fi
      rem=$((pn - pi))
      while (( ci <= cn - rem && ci <= limit )); do
        _glob_parts_match "$ci" "$pi" && return 0
        ci=$((ci + 1))
      done
      return 1
    fi
    [[ "$ci" -ge "$cn" ]] && return 1
    # Intentionally unquoted on the right side of == inside [[ ]] for pattern matching.
    # shellcheck disable=SC2053
    [[ "${cand_parts[$ci]}" == $pat ]] || return 1
    ci=$((ci + 1))
    pi=$((pi + 1))
  done
  [[ "$ci" -eq "$cn" ]]
}

glob_components_match() {
  local rel_cand="$1" rel_pat="$2" check_tokens="${3:-false}" _gcm_rest
  local -a cand_parts=() pat_parts=()
  # Split on '/' without read -a so paths containing newlines are not truncated.
  _gcm_rest="$rel_cand"
  while [[ "$_gcm_rest" == */* ]]; do
    cand_parts+=("${_gcm_rest%%/*}")
    _gcm_rest="${_gcm_rest#*/}"
  done
  [[ -n "$_gcm_rest" ]] && cand_parts+=("$_gcm_rest")
  _gcm_rest="$rel_pat"
  while [[ "$_gcm_rest" == */* ]]; do
    pat_parts+=("${_gcm_rest%%/*}")
    _gcm_rest="${_gcm_rest#*/}"
  done
  [[ -n "$_gcm_rest" ]] && pat_parts+=("$_gcm_rest")
  _glob_parts_match 0 0
}

# Parse the original wildcards before expanding the literal spans between them.
# The find pattern includes the prefix. The two component patterns start below
# it. The stricter pattern checks dollars introduced by a discovered name.
_expand_glob_parse_pattern() {
  local rest="$1" chunk literal quoted marked stars op slashes first=true
  local marked_dollar=$'[$\n]' any_unmarked=$'[!\n]'
  case "$rest" in \~/*) rest="\$HOME${rest:1}" ;; esac
  norm_raw_path="" find_pattern="" tail_part="" token_pattern=""
  prefix="" has_globstar=false
  while :; do
    chunk=${rest%%[*?]*}
    rest=${rest#"$chunk"}
    # A tilde at the start of a fragment has no special meaning.
    expand_path_safe "/$chunk" literal || return 1
    literal=${literal:1}
    while [[ "$literal" == *//* ]]; do literal=${literal//\/\//\/}; done
    [[ -n "$rest" ]] || literal=${literal%/}
    quoted=${literal//\\/\\\\}
    quoted=${quoted//\*/\\*}
    quoted=${quoted//\?/\\?}
    quoted=${quoted//\(/\\(}
    norm_raw_path+="$literal"
    find_pattern+="$quoted"
    if [[ "$first" == true && "$literal" == */* ]]; then
      prefix=${literal%/*}
      quoted=${quoted##*/}
    fi
    tail_part+="$quoted"
    if [[ "$quoted" == *'$'* ]]; then
      expand_path_safe "/$quoted" marked mark-tokens || return 1
      quoted=${marked:1}
      quoted=${quoted//$'\n'/"$marked_dollar"}
    fi
    token_pattern+="$quoted"
    [[ -n "$rest" ]] || break
    if [[ "$rest" == '?'* ]]; then
      op='?'
      norm_raw_path+='?'
      token_pattern+="$any_unmarked"
      rest=${rest:1}
    else
      stars=${rest%%[!*]*}
      rest=${rest#"$stars"}
      norm_raw_path+="$stars"
      if [[ "$stars" == '**' && ( "$chunk" == */ || "$first" == true && -z "$chunk" )
            && ( -z "$rest" || "$rest" == /* ) ]]; then
        op='**'
        has_globstar=true
        token_pattern+='**'
      else
        op='*'
        token_pattern+="*($any_unmarked)"
      fi
    fi
    first=false
    find_pattern+="$op"
    tail_part+="$op"
  done
  leaf=${find_pattern##*/}
  slashes=${tail_part//[^\/]/}
  depth=$(( ${#slashes} + 1 ))
  max_depth="$depth"
  if [[ "$has_globstar" == true && "$max_depth" -lt "$GLOB_RECURSION_MAX_DEPTH" ]]; then
    max_depth="$GLOB_RECURSION_MAX_DEPTH"
  fi
  # A literal prefix such as "/." or "/tmp/.." still names the filesystem root.
  if [[ -n "$prefix" && "$(canonicalize_physical "$prefix" 2>/dev/null)" == / ]]; then
    prefix=""
  fi
}

_glob_match_tokens_safe() {
  local marked
  [[ "$1" == *'$'* ]] || return 0
  expand_path_safe "/$1" marked mark-tokens || return 1
  [[ "$marked" == "/$1" ]] || glob_components_match "${marked:1}" "$token_pattern" true
}

# True when an ancestor of $1 is a build directory that a filter:cxx_build row of the same
# risk matches and the path selectors keep. That row removes the ancestor whole or, while it is active, leaves all of
# it alone, so a second row must not claim a part of it. Reads expand_config_globs' locals.
_below_cxx_row_match() {
  local anc="${1%/*}" rel slashes i
  while [[ -n "$anc" ]]; do
    for (( i = 0; i < ${#cxx_rows[@]}; i += 6 )); do
      [[ "${cxx_rows[i]}" == "$risk" && "$anc" == "${cxx_rows[i + 1]}"/* ]] || continue
      # shellcheck disable=SC2053
      [[ "${anc##*/}" == ${cxx_rows[i + 2]} ]] || continue
      rel="${anc#"${cxx_rows[i + 1]}"/}"
      slashes="${rel//[^\/]/}"
      (( ${#slashes} + 1 >= cxx_rows[i + 3] && ${#slashes} + 1 <= cxx_rows[i + 4] )) || continue
      glob_components_match "$rel" "${cxx_rows[i + 5]}" || continue
      is_cxx_build_dir "$anc" || continue
      # Every caller runs this in a subshell, so the selector's counters stay untouched.
      select_target_path "$anc" "" "$anc" && return 0
    done
    anc="${anc%/*}"
  done
  return 1
}

# Filter and emit one candidate directory for the current config row in expand_config_globs.
_expand_glob_accept_match() {
  local cand="$1" from_cache="$2" c_trimmed c_rel c_slashes c_depth c_anc
  [[ -z "$cand" ]] && return 0
  c_rel="${cand#"$prefix"/}"
  if [[ "$from_cache" == true ]]; then
    # When reusing a shared prefix walk, filter leaf and depth before safety warnings.
    # shellcheck disable=SC2053
    [[ "${cand##*/}" == $leaf ]] || return 0
    c_slashes="${c_rel//[^\/]/}"
    c_depth=$(( ${#c_slashes} + 1 ))
    (( c_depth >= depth && c_depth <= max_depth )) || return 0
  fi
  glob_components_match "$c_rel" "$tail_part" || return 0
  trim_to c_trimmed "$cand"
  if [[ "$cand" == *'|'* || "$cand" == *[[:cntrl:]]* || "$cand" == *\\* || "$cand" != "$c_trimmed" ]] \
     || ! _glob_match_tokens_safe "$c_rel"; then
    printf 'Warning: %s:%s: skipping wildcard match that cannot be represented safely: %q\n' \
      "$src_file" "$lineno" "$cand" >&2
    return 0
  fi
  if [[ "${#prune_args[@]}" -eq 0 ]]; then
    c_anc="${cand%/*}"
    while [[ "$c_anc" == "$prefix"/* ]]; do
      [[ -n "${accepted_matches[$c_anc]:-}" ]] && return 0
      c_anc="${c_anc%/*}"
    done
  fi
  if [[ "$target_filter" == "filter:cxx_build" ]]; then
    is_cxx_build_dir "$cand" || return 0
    _below_cxx_row_match "$cand" && return 0
  fi
  [[ "${#prune_args[@]}" -eq 0 ]] && accepted_matches["$cand"]=1
  printf '%s\0%s\0%s\0%s\0' "$src_file" "$lineno" "$line" "$cand"
}

CONFIG_INCLUDE_MAX_DEPTH=8
CFG_REC_FILES=()
CFG_REC_LINENOS=()
CFG_REC_LINES=()
declare -A _CFG_EMITTED_ROWS=()
incomplete_discovery=()
_CFG_INCLUDE_STACK=()
_CFG_WALKED_FILES=()
_CFG_WALKED_CANON=()
_CFG_SUPPRESS_STDERR=false
_CFG_LAST_ERROR=""
_CFG_LAST_ERROR_FILE=""
_CFG_LAST_ERROR_LINE=""
_CFG_LAST_TARGET_COUNT=0
_CFG_LAST_PROTECT_COUNT=0
_CFG_REC_LOADED=false
_CFG_REC_LOADED_CONFIG=""
_CFG_VALIDATED=false
_CFG_VALIDATED_CONFIG=""
_CFG_HAS_EXPANDABLE=false
CFG_TGT_RISKS=()
CFG_TGT_NAMES=()
CFG_TGT_PATHS=()
CFG_TGT_DESCS=()
CFG_TGT_MIN_AGES=()
CFG_TGT_PROCS=()
CFG_TGT_ACTIONS=()
CFG_TGT_POLICIES=()
CFG_SELECTED_QUARANTINE=false

_cfg_report_error() {
  local err_file="$1" err_line="$2" use_red="$3" err_msg="$4"
  _CFG_LAST_ERROR_FILE="$err_file"
  _CFG_LAST_ERROR_LINE="$err_line"
  _CFG_LAST_ERROR="${err_msg//$'\n'/ }"
  if [[ "$_CFG_SUPPRESS_STDERR" != true ]]; then
    if [[ "$use_red" == true ]]; then
      printf '%b%s%b\n' "$RED" "$err_msg" "$NC" >&2
    else
      printf '%s\n' "$err_msg" >&2
    fi
  fi
}

# Resolve an existing config file physically while preserving valid internal or
# trailing newlines in discovered XDG_CONFIG_HOME paths; emit with trailing '.' so
# callers can strip only the capture sentinel.
_config_file_identity() {
  local resolved
  resolved=$(realpath -e -- "$1" 2>/dev/null && printf '.') || return 1
  resolved="${resolved%.}"
  resolved="${resolved%$'\n'}"
  [[ -n "$resolved" ]] || return 1
  printf '%s.' "$resolved"
}

_collect_config_lines_walk() {
  local src_file="$1" depth="$2"
  local canon_cur line lineno=0 pipes field_count risk inc_raw inc_exp inc_canon stack_item
  local seen_canon walked_seen=false config_text read_rc=0
  local -a walk_lines=()
  if (( depth > CONFIG_INCLUDE_MAX_DEPTH )); then
    _cfg_report_error "$src_file" "" true "Error: ${src_file}: include depth exceeds limit (${CONFIG_INCLUDE_MAX_DEPTH})"
    return 1
  fi
  if [[ ! -f "$src_file" || ! -r "$src_file" ]]; then
    _cfg_report_error "$src_file" "" true "Error: Configuration file '${src_file}' is not readable"
    return 1
  fi
  if ! canon_cur=$(_config_file_identity "$src_file"); then
    _cfg_report_error "$src_file" "" true "Error: Could not resolve configuration file '${src_file}'"
    return 1
  fi
  canon_cur="${canon_cur%.}"
  for stack_item in "${_CFG_INCLUDE_STACK[@]}"; do
    if [[ "$stack_item" == "$canon_cur" ]]; then
      _cfg_report_error "$src_file" "" true "Error: circular include detected for '${src_file}'"
      return 1
    fi
  done
  for seen_canon in "${_CFG_WALKED_CANON[@]}"; do
    if [[ "$seen_canon" == "$canon_cur" ]]; then
      walked_seen=true
      break
    fi
  done
  if [[ "$walked_seen" != true ]]; then
    _CFG_WALKED_CANON+=("$canon_cur")
    _CFG_WALKED_FILES+=("$src_file")
  fi
  # Read once so mapfile parses the same bytes we checked. With an empty
  # delimiter, read succeeds only at a NUL. Pipefail also catches cat errors.
  config_text=$(cat -- "$src_file" 2>/dev/null | {
    local _c_rc=0
    IFS= LC_ALL=C read -r -d '' line || _c_rc=$?
    if (( _c_rc == 0 )); then
      printf '%s\n' "$line" | wc -l
      exit 65
    elif (( _c_rc != 1 )); then
      exit 1
    fi
    printf '%s.' "$line"
  }) || read_rc=$?
  if (( read_rc == 65 )); then
    lineno="$config_text"
    _cfg_report_error "$src_file" "$lineno" true "Error: ${src_file}:${lineno}: NUL byte in configuration file"
    return 1
  elif (( read_rc != 0 )); then
    _cfg_report_error "$src_file" "" true "Error: Could not read configuration file '${src_file}'"
    return 1
  fi
  mapfile -t walk_lines < <(printf '%s' "${config_text%.}")
  _CFG_INCLUDE_STACK+=("$canon_cur")
  for line in "${walk_lines[@]}"; do
    lineno=$((lineno + 1))
    pipes="${line//[^|]/}"
    field_count=$(( ${#pipes} + 1 ))
    IFS='|' read -r risk inc_raw _ <<< "$line"
    trim_to risk "$risk"
    if [[ "$risk" == "include" ]]; then
      if [[ "$field_count" -ne 2 ]]; then
        _cfg_report_error "$src_file" "$lineno" true "Error: ${src_file}:${lineno}: include line requires 2 fields (include|PATH), found ${field_count}"
        unset '_CFG_INCLUDE_STACK[${#_CFG_INCLUDE_STACK[@]}-1]'
        return 1
      fi
      trim_to inc_raw "$inc_raw"
      if [[ -z "$inc_raw" ]]; then
        _cfg_report_error "$src_file" "$lineno" true "Error: ${src_file}:${lineno}: include PATH is empty"
        unset '_CFG_INCLUDE_STACK[${#_CFG_INCLUDE_STACK[@]}-1]'
        return 1
      fi
      if [[ "$inc_raw" == *$'\r'* ]] || ! expand_path_safe "$inc_raw" inc_exp || [[ "$inc_exp" == *$'\r'* ]]; then
        _cfg_report_error "$src_file" "$lineno" false "Error: ${src_file}:${lineno}: include PATH has unsafe path expansion"
        unset '_CFG_INCLUDE_STACK[${#_CFG_INCLUDE_STACK[@]}-1]'
        return 1
      fi
      if [[ "$inc_exp" != /* ]]; then
        _cfg_report_error "$src_file" "$lineno" true "Error: ${src_file}:${lineno}: include PATH '${inc_exp}' must be absolute"
        unset '_CFG_INCLUDE_STACK[${#_CFG_INCLUDE_STACK[@]}-1]'
        return 1
      fi
      if [[ "$inc_exp" == *[*?\[]* ]]; then
        _cfg_report_error "$src_file" "$lineno" true "Error: ${src_file}:${lineno}: include PATH '${inc_exp}' cannot contain glob characters"
        unset '_CFG_INCLUDE_STACK[${#_CFG_INCLUDE_STACK[@]}-1]'
        return 1
      fi
      if [[ -d "$inc_exp" || ! -e "$inc_exp" || ! -f "$inc_exp" ]]; then
        _cfg_report_error "$src_file" "$lineno" true "Error: ${src_file}:${lineno}: included configuration file '${inc_exp}' does not exist or is not a regular file"
        unset '_CFG_INCLUDE_STACK[${#_CFG_INCLUDE_STACK[@]}-1]'
        return 1
      fi
      if [[ ! -r "$inc_exp" ]]; then
        _cfg_report_error "$src_file" "$lineno" true "Error: ${src_file}:${lineno}: included configuration file '${inc_exp}' is not readable"
        unset '_CFG_INCLUDE_STACK[${#_CFG_INCLUDE_STACK[@]}-1]'
        return 1
      fi
      if ! inc_canon=$(_config_file_identity "$inc_exp"); then
        _cfg_report_error "$src_file" "$lineno" true "Error: ${src_file}:${lineno}: could not resolve included configuration file '${inc_exp}'"
        unset '_CFG_INCLUDE_STACK[${#_CFG_INCLUDE_STACK[@]}-1]'
        return 1
      fi
      inc_canon="${inc_canon%.}"
      for stack_item in "${_CFG_INCLUDE_STACK[@]}"; do
        if [[ "$stack_item" == "$inc_canon" ]]; then
          _cfg_report_error "$src_file" "$lineno" true "Error: ${src_file}:${lineno}: circular include '${inc_exp}'"
          unset '_CFG_INCLUDE_STACK[${#_CFG_INCLUDE_STACK[@]}-1]'
          return 1
        fi
      done
      if (( depth + 1 > CONFIG_INCLUDE_MAX_DEPTH )); then
        _cfg_report_error "$src_file" "$lineno" true "Error: ${src_file}:${lineno}: include depth exceeds limit (${CONFIG_INCLUDE_MAX_DEPTH})"
        unset '_CFG_INCLUDE_STACK[${#_CFG_INCLUDE_STACK[@]}-1]'
        return 1
      fi
      _collect_config_lines_walk "$inc_exp" $((depth + 1)) || {
        unset '_CFG_INCLUDE_STACK[${#_CFG_INCLUDE_STACK[@]}-1]'
        return 1
      }
      continue
    fi
    CFG_REC_FILES+=("$src_file")
    CFG_REC_LINENOS+=("$lineno")
    CFG_REC_LINES+=("$line")
  done
  unset '_CFG_INCLUDE_STACK[${#_CFG_INCLUDE_STACK[@]}-1]'
}

load_config_lines() {
  _CFG_REC_LOADED=false
  _CFG_REC_LOADED_CONFIG=""
  _CFG_VALIDATED=false
  _CFG_VALIDATED_CONFIG=""
  _CFG_HAS_EXPANDABLE=false
  CFG_TGT_RISKS=()
  CFG_TGT_NAMES=()
  CFG_TGT_PATHS=()
  CFG_TGT_DESCS=()
  CFG_TGT_MIN_AGES=()
  CFG_TGT_PROCS=()
  CFG_TGT_ACTIONS=()
  CFG_TGT_POLICIES=()
  CFG_REC_FILES=()
  CFG_REC_LINENOS=()
  CFG_REC_LINES=()
  _CFG_INCLUDE_STACK=()
  _CFG_WALKED_FILES=()
  _CFG_WALKED_CANON=()
  _CFG_LAST_ERROR=""
  _CFG_LAST_ERROR_FILE=""
  _CFG_LAST_ERROR_LINE=""
  _collect_config_lines_walk "$CONFIG_FILE" 0 || return 1
  _CFG_REC_LOADED=true
  _CFG_REC_LOADED_CONFIG="$CONFIG_FILE"
}

# Use the same basename match as each shared row, including '?' in the current locale.
_filter_glob_leaves() {
  local path basename pattern read_rc=0
  while read_rc=0; IFS= LC_ALL=C read -r -d '' path || read_rc=$?; (( read_rc == 0 )); do
    basename=${path##*/}
    for pattern in "$@"; do
      # shellcheck disable=SC2053
      if [[ "$basename" == $pattern ]]; then
        printf '%s\0' "$path" || return 1
        break
      fi
    done
  done
  (( read_rc <= 128 )) || return "$read_rc"
}

# sort -z terminates even a partial final input record. Append a slash before
# sorting so a fragment from find cannot become a candidate. A child path
# printed by find never ends in '/'.
_sorted_glob_paths() {
  local rc=0
  {
    if [[ "$cache" == true ]]; then
      find "$@" -print0 | _filter_glob_leaves "${prefix_leaves[@]}"
    else
      find "$@" -print0
    fi || rc=$?
    printf '/\0'
    return "$rc"
  } | sort -z
}

_expand_glob_walk() {
  local cache="$1" match detail lookup_error read_rc=0
  shift
  # A failed prefix lookup can also mean EACCES (including through a symlink).
  # Only a genuinely missing path or non-directory ancestor is an empty scan.
  if [[ ! -e "$1" && ! -L "$1" ]] && ! lookup_error=$(LC_ALL=C stat -- "$1" 2>&1 >/dev/null); then
    case "$lookup_error" in
      *': No such file or directory'|*': Not a directory') scan_error=""; return 0 ;;
    esac
  fi
  scan_error="scan did not finish"
  while read_rc=0; IFS= LC_ALL=C read -r -d '' match || read_rc=$?; (( read_rc == 0 )); do
    case "$match" in
      timeout=*) read_rc=${match#timeout=}; break ;;
      status=*) scan_error=${match#status=}; break ;;
      */) continue ;;
    esac
    if [[ "$cache" == true ]]; then
      globstar_dirs+=("$match")
    else
      _expand_glob_accept_match "$match" false
    fi
  done < <(
    # fd 3 carries only paths. Pipefail covers both find and sort, while their
    # first diagnostic identifies an unreadable subtree without flooding stderr.
    exec 3>&1
    if detail=$(_sorted_glob_paths "$@" 2>&1 >&3 | sed -n '1p'); then
      detail=""
    else
      walk_rc=$?
      if (( walk_rc > 128 )); then
        printf '/\0timeout=%s\0' "$walk_rc"
        exit "$walk_rc"
      fi
      detail=${detail:-"find or sort exited with status $walk_rc"}
    fi
    # Discard any fragment from sort as well. The status record is distinct
    # from every candidate because the scan prefix is absolute.
    printf '/\0status=%s\0' "$detail"
  )
  if (( read_rc > 128 )); then
    scan_error="read timed out (TMOUT)"
    return 1
  fi
}

EXPAND_CONFIG_READ_ERROR=false

# An empty source field carries a discovery warning (empty lineno) or end of
# stream (lineno=eof), never a cleanup target. A read timeout (> 128) or
# truncated stream fails closed via EXPAND_CONFIG_READ_ERROR.
read_expanded_config_row() {
  local read_rc=0
  while true; do
    read_rc=0
    IFS= read -r -d '' config_src_file || read_rc=$?
    if (( read_rc != 0 )); then
      EXPAND_CONFIG_READ_ERROR=true
      if (( read_rc > 128 )); then
        echo "Error: Timed out reading expanded configuration (TMOUT)." >&2
      else
        echo "Error: Configuration expansion ended unexpectedly." >&2
      fi
      return 1
    fi
    if ! { IFS= read -r -d '' config_lineno && IFS= read -r -d '' config_line && IFS= read -r -d '' config_match; }; then
      EXPAND_CONFIG_READ_ERROR=true
      echo "Error: Configuration expansion ended unexpectedly." >&2
      return 1
    fi
    if [[ -z "$config_src_file" ]]; then
      if [[ "$config_lineno" == eof ]]; then
        return 1
      fi
      incomplete_discovery+=("$config_line")
      printf 'Warning: wildcard discovery incomplete: %s\n' "$config_line" >&2
      continue
    fi
    return 0
  done
}

# Stream the configuration file with wildcard PATH_EXPRESSION lines expanded into
# one record per matching directory. Expansion runs through find, never a shell glob
# and never eval. Each match goes through the same safety checks as a literal
# target. The NUL-delimited fields are source file, line number, original record,
# and literal matched path (empty for unexpanded rows).
expand_config_globs() {
  local line src_file="" lineno=0 risk name raw_path f1 f2 f3 frest pipes fields expanded_glob_path norm_raw_path
  local prefix depth max_depth leaf target_filter has_globstar find_pattern tail_part token_pattern
  local p_min p_max cache_start cache_len cache_end cache_idx rec_idx
  local scan_error issue
  local -a prune_args prefix_leaves globstar_dirs=()
  local -A accepted_matches globstar_prefix_counts=() globstar_prefix_min=() globstar_prefix_max=() globstar_cache_start=() globstar_cache_len=()
  local -A globstar_prefix_leaves=() globstar_scan_errors=() warned_rows=()
  local -a cxx_rows=()

  if [[ "${_CFG_REC_LOADED:-false}" != true || "${_CFG_REC_LOADED_CONFIG:-}" != "$CONFIG_FILE" ]]; then
    load_config_lines || return 1
  fi

  # Pre-scan shared "**" prefixes so rows sharing one literal root reuse one find traversal,
  # and the filter:cxx_build patterns that _below_cxx_row_match compares across rows.
  for line in "${CFG_REC_LINES[@]}"; do
    pipes="${line//[^|]/}"
    fields=$(( ${#pipes} + 1 ))
    IFS='|' read -r f1 f2 f3 frest <<< "$line"
    trim_to risk "$f1"
    [[ "$risk" == "protect" || -z "$risk" || "$risk" =~ ^# || "$fields" -lt 5 || "$fields" -gt 8 ]] && continue
    trim_to raw_path "$f3"
    target_filter=""
    IFS='|' read -r _ _ _ target_filter _ <<< "$frest"
    trim_to target_filter "$target_filter"
    [[ "$raw_path" == *'**'* || ( "$raw_path" == *[*?]* && "$target_filter" == "filter:cxx_build" ) ]] || continue
    trim_to name "$f2"
    if ! target_name_included "$name" || target_name_excluded "$name"; then
      continue
    fi
    _expand_glob_parse_pattern "$raw_path" || continue
    [[ "$norm_raw_path" == *'['* || "$norm_raw_path" == *']'* ]] && continue
    [[ "$norm_raw_path" == /* && -n "$prefix" ]] || continue
    # find does not enter a symlinked start directory, so such a row owns nothing.
    [[ "$target_filter" == "filter:cxx_build" && ! -L "$prefix" ]] \
      && cxx_rows+=("$risk" "$prefix" "$leaf" "$depth" "$max_depth" "$tail_part")
    [[ "$has_globstar" == true ]] || continue
    globstar_prefix_counts["$prefix"]=$(( ${globstar_prefix_counts[$prefix]:-0} + 1 ))
    # A leaf is one component, so '/' delimits even patterns with spaces or backslashes.
    if [[ "/${globstar_prefix_leaves[$prefix]-}" != *"/$leaf/"* ]]; then
      globstar_prefix_leaves["$prefix"]+="$leaf/"
    fi
    if [[ -z "${globstar_prefix_min[$prefix]+set}" || "$depth" -lt "${globstar_prefix_min[$prefix]}" ]]; then
      globstar_prefix_min["$prefix"]="$depth"
    fi
    if [[ -z "${globstar_prefix_max[$prefix]+set}" || "$max_depth" -gt "${globstar_prefix_max[$prefix]}" ]]; then
      globstar_prefix_max["$prefix"]="$max_depth"
    fi
  done

  for rec_idx in "${!CFG_REC_LINES[@]}"; do
    src_file="${CFG_REC_FILES[$rec_idx]}"
    lineno="${CFG_REC_LINENOS[$rec_idx]}"
    line="${CFG_REC_LINES[$rec_idx]}"
    pipes="${line//[^|]/}"
    fields=$(( ${#pipes} + 1 ))
    IFS='|' read -r f1 f2 f3 frest <<< "$line"
    trim_to risk "$f1"
    [[ "$risk" == "protect" ]] && continue
    trim_to raw_path "$f3"
    # Leave malformed lines intact for the field-count validator.
    if [[ -z "$risk" || "$risk" =~ ^# || "$fields" -lt 5 || "$fields" -gt 8 ]]; then
      printf '%s\0%s\0%s\0\0' "$src_file" "$lineno" "$line"
      continue
    fi

    target_filter=""
    if [[ "$fields" -ge 7 ]]; then
      # frest holds fields 4 onward; CUSTOM_ACTION is field 7 even when field 8 follows.
      IFS='|' read -r _ _ _ target_filter _ <<< "$frest"
      trim_to target_filter "$target_filter"
    fi
    if [[ "$raw_path" != *[*?]* ]]; then
      if [[ "$target_filter" == "filter:cxx_build" ]]; then
        if ! expand_path_safe "$raw_path" expanded_glob_path; then
          printf 'Warning: %s:%s: skipping target with unsafe path expansion\n' "$src_file" "$lineno" >&2
          continue
        fi
        is_cxx_build_dir "$expanded_glob_path" || continue
      fi
      printf '%s\0%s\0%s\0\0' "$src_file" "$lineno" "$line"
      continue
    fi

    trim_to name "$f2"
    if ! target_name_included "$name" || target_name_excluded "$name"; then
      printf '%s\0%s\0%s\0\0' "$src_file" "$lineno" "$line"
      continue
    fi

    if ! _expand_glob_parse_pattern "$raw_path"; then
      printf 'Warning: %s:%s: skipping wildcard with unsafe path expansion\n' "$src_file" "$lineno" >&2
      continue
    fi
    if [[ "$norm_raw_path" == *'['* || "$norm_raw_path" == *']'* ]]; then
      printf 'Warning: %s:%s: skipping wildcard with bracket characters in expanded path\n' "$src_file" "$lineno" >&2
      continue
    fi

    # A refused pattern can be an existing literal filename. Never emit it as a target.
    if [[ "$norm_raw_path" != /* ]]; then
      printf "%bWarning: %s:%s: skipping '%s' (wildcard PATH must be absolute)%b\n" "$YELLOW" "$src_file" "$lineno" "$norm_raw_path" "$NC" >&2
      continue
    fi

    if [[ -z "$prefix" ]]; then
      printf "%bWarning: %s:%s: skipping '%s' (wildcard must follow a literal directory below the filesystem root)%b\n" "$YELLOW" "$src_file" "$lineno" "$norm_raw_path" "$NC" >&2
      continue
    fi

    # Stop at unfiltered matches. When "**" widens the search depth or a filter is
    # active, find must walk through rejected parents so a candidate rejected by
    # the component matcher or the filter cannot prune a valid deeper match;
    # descendants of accepted matches are suppressed in bash below.
    prune_args=(-prune)
    [[ "$target_filter" == "filter:cxx_build" || "$has_globstar" == true ]] && prune_args=()
    accepted_matches=()
    if [[ "$has_globstar" == true && "${globstar_prefix_counts[$prefix]:-0}" -gt 1 ]]; then
      if [[ -z "${globstar_cache_start[$prefix]+set}" ]]; then
        p_min="${globstar_prefix_min[$prefix]}"
        p_max="${globstar_prefix_max[$prefix]}"
        IFS=/ LC_ALL=C read -r -a prefix_leaves <<< "${globstar_prefix_leaves[$prefix]}"
        cache_start="${#globstar_dirs[@]}"
        _expand_glob_walk true "$prefix" -mindepth "$p_min" -maxdepth "$p_max" -type d
        globstar_cache_start["$prefix"]="$cache_start"
        globstar_cache_len["$prefix"]=$(( ${#globstar_dirs[@]} - cache_start ))
        globstar_scan_errors["$prefix"]="$scan_error"
      fi
      cache_start="${globstar_cache_start[$prefix]}"
      cache_len="${globstar_cache_len[$prefix]}"
      cache_end=$(( cache_start + cache_len ))
      for (( cache_idx = cache_start; cache_idx < cache_end; cache_idx++ )); do
        _expand_glob_accept_match "${globstar_dirs[$cache_idx]}" true
      done
      scan_error="${globstar_scan_errors[$prefix]}"
    else
      _expand_glob_walk false "$prefix" -mindepth "$depth" -maxdepth "$max_depth" \
        -type d -name "$leaf" -path "$find_pattern" "${prune_args[@]}"
    fi
    if [[ -n "$scan_error" && -z "${warned_rows[$src_file:$lineno]+set}" ]]; then
      warned_rows["$src_file:$lineno"]=1
      issue="$src_file:$lineno ($name) under $prefix: $scan_error"
      [[ "$issue" != *[![:print:]]* ]] || printf -v issue '%q' "$issue"
      printf '\0\0%s\0\0' "$issue"
    fi
  done
  printf '\0eof\0\0\0'
}

# Resolve a user-supplied log path (--log / LINUX_CLEANER_LOG) with the same
# placeholder rules as config targets, so ~ and $HOME in documented examples work.
if [[ -n "$LOG_FILE" ]]; then
  if ! LOG_FILE=$(expand_path_safe "$LOG_FILE"); then
    echo "Warning: disabling log with unsafe path expansion." >&2
    LOG_ENABLED=false
    LOG_FILE=""
  fi
fi

# Strip trailing slashes safely (except when path is just "/")
strip_trailing_slashes() {
  local p="$1"
  if [[ "$p" =~ ^/+$ ]]; then
    printf '%s\n' "/"
    return 0
  fi
  while [[ "$p" == */ ]]; do
    p="${p%/}"
  done
  printf '%s\n' "$p"
}

# strip_trailing_slashes into the variable named by $1, in-process: a command
# substitution would also drop a trailing line feed from a file name.
strip_trailing_slashes_to() {
  local _sts_p="$2"
  if [[ "$_sts_p" =~ ^/+$ ]]; then
    _sts_p="/"
  else
    while [[ "$_sts_p" == */ ]]; do
      _sts_p="${_sts_p%/}"
    done
  fi
  printf -v "$1" '%s' "$_sts_p"
}

# Canonicalize paths physically (resolves nonexistent paths physically by resolving the closest existing parent directory)
canonicalize_physical() {
  local target="$1"
  if [[ "$target" != /* ]]; then
    target="$PWD/$target"
  fi
  
  [[ "$target" != *$'\n'* ]] || return 1

  # Split the path by '/' using IFS
  local IFS='/'
  local parts
  read -r -a parts <<< "$target"
  
  local resolved="/"
  local cannot_descend=false
  local comp
  for comp in "${parts[@]}"; do
    if [[ -z "$comp" ]]; then
      continue
    fi
    if [[ "$cannot_descend" == true ]]; then
      return 1
    fi
    if [[ "$comp" == "." ]]; then
      continue
    fi
    if [[ "$comp" == ".." ]]; then
      # The kernel refuses '..' after a nonexistent component (ENOENT) as well as
      # after a non-directory or dangling symlink (ENOTDIR/ENOENT).
      [[ -e "$resolved" || -L "$resolved" ]] || return 1
      resolved=$(realpath -- "$resolved" 2>/dev/null && printf '.') || return 1
      resolved=${resolved%.}
      resolved=${resolved%$'\n'}
      [[ "$resolved" == /* && "$resolved" != *$'\n'* ]] || return 1
      [[ -d "$resolved" ]] || return 1
      resolved=$(dirname -- "$resolved") || return 1
    else
      local next
      if [[ "$resolved" == "/" ]]; then
        next="/$comp"
      else
        next="$resolved/$comp"
      fi
      if [[ -e "$next" || -L "$next" ]]; then
        resolved=$(realpath -- "$next" 2>/dev/null && printf '.') || return 1
        resolved=${resolved%.}
        resolved=${resolved%$'\n'}
        [[ "$resolved" == /* && "$resolved" != *$'\n'* ]] || return 1
        # Stepping past a non-directory or dangling symlink fails in the kernel (ENOTDIR/ENOENT).
        [[ -d "$resolved" ]] || cannot_descend=true
      else
        resolved="$next"
      fi
    fi
  done
  printf '%s' "$resolved"
}

# Build find arguments using the same patterns for global and per-target exclusions.
EXCLUDE_FIND_ARGS=()
load_exclude_from_file() {
  EXCLUDE_FROM_PATTERNS=()
  local raw_path="${EXCLUDE_FROM:-}" line excl_trimmed line_no=0
  [[ -n "$raw_path" ]] || return 0
  if [[ "$raw_path" == *$'\n'* ]]; then
    echo -e "${RED}Error: --exclude-from path cannot contain line feeds.${NC}" >&2
    return 1
  fi
  if [[ -d "$raw_path" ]]; then
    printf '%b%s%b\n' "$RED" "Error: --exclude-from path '$raw_path' is a directory, expected a regular file." "$NC" >&2
    return 1
  fi
  if [[ ! -e "$raw_path" ]]; then
    printf '%b%s%b\n' "$RED" "Error: --exclude-from file '$raw_path' does not exist." "$NC" >&2
    return 1
  fi
  if [[ ! -f "$raw_path" ]]; then
    printf '%b%s%b\n' "$RED" "Error: --exclude-from path '$raw_path' must be a regular file." "$NC" >&2
    return 1
  fi
  if [[ ! -r "$raw_path" ]]; then
    printf '%b%s%b\n' "$RED" "Error: --exclude-from file '$raw_path' is not readable." "$NC" >&2
    return 1
  fi
  while IFS= read -r line || [[ -n "$line" ]]; do
    line_no=$((line_no + 1))
    if [[ "$line" == *$'\r'* ]]; then
      printf '%b%s%b\n' "$RED" "Error: --exclude-from file '$raw_path' line $line_no contains a carriage return (CR)." "$NC" >&2
      return 1
    fi
    trim_to excl_trimmed "$line"
    if [[ -z "$excl_trimmed" || "$excl_trimmed" == \#* ]]; then
      continue
    fi
    EXCLUDE_FROM_PATTERNS+=("$excl_trimmed")
  done < "$raw_path"
  return 0
}

declare -A _PHYSICAL_EXCLUDE_DIRS=()

# Store in the variable named by $1 the absolute exclusion pattern $2 with its leading
# literal directories resolved: targets are searched by their physical path. The last
# component stays as written, because find sees a symlink there under its own name.
_physical_exclude_pattern_to() {
  local _pe_dir="${2%%[*?[\\]*}" _pe_physical
  _pe_dir="${_pe_dir%/*}"
  [[ -n "$_pe_dir" ]] || return 1
  if [[ -z "${_PHYSICAL_EXCLUDE_DIRS[$_pe_dir]+set}" ]]; then
    _pe_physical=$(canonicalize_physical "$_pe_dir" && printf '.') || _pe_physical="$_pe_dir."
    _PHYSICAL_EXCLUDE_DIRS["$_pe_dir"]="${_pe_physical%.}"
  fi
  _pe_physical="${_PHYSICAL_EXCLUDE_DIRS[$_pe_dir]}"
  [[ "$_pe_physical" != "$_pe_dir" ]] || return 1
  _pe_physical="${_pe_physical%/}"
  _pe_physical="${_pe_physical//\\/\\\\}"
  _pe_physical="${_pe_physical//\*/\\*}"
  _pe_physical="${_pe_physical//\?/\\?}"
  _pe_physical="${_pe_physical//\[/\\[}"
  printf -v "$1" '%s' "$_pe_physical${2#"$_pe_dir"}"
}

build_exclude_find_args() {
  local patterns="${1-${EXCLUDE_PATTERNS:-}}"
  EXCLUDE_FIND_ARGS=()
  TARGET_EXCLUDE_ACTIVE=false
  if [[ -z "$patterns" && ${#EXCLUDE_FROM_PATTERNS[@]} -eq 0 ]]; then
    return 0
  fi

  local -a pats=()
  if [[ -n "$patterns" ]]; then
    local rest="$patterns"
    while [[ "$rest" == *,* ]]; do
      pats+=("${rest%%,*}")
      rest="${rest#*,}"
    done
    pats+=("$rest")
  fi
  if [[ ${#EXCLUDE_FROM_PATTERNS[@]} -gt 0 ]]; then
    pats+=("${EXCLUDE_FROM_PATTERNS[@]}")
  fi

  if [[ ${#pats[@]} -eq 0 ]]; then
    return 0
  fi
  
  local -a clauses=()
  local pat physical_pat
  for pat in "${pats[@]}"; do
    trim_to pat "$pat"
    if [[ -z "$pat" ]]; then
      continue
    fi
    # Normalize directory-style trailing slashes (e.g. sub/, a/b/, sub///)
    # while keeping root "/" intact and refusing to widen "*/" into bare "*".
    if [[ "$pat" == */ && ! "$pat" =~ ^/+$ ]]; then
      local stripped_pat="$pat"
      while [[ "$stripped_pat" == */ ]]; do
        stripped_pat="${stripped_pat%/}"
      done
      if [[ -n "$stripped_pat" && "$stripped_pat" != "*" && "$stripped_pat" != "**" ]]; then
        pat="$stripped_pat"
      fi
    fi
    if [[ ${#clauses[@]} -gt 0 ]]; then
      clauses+=("-o")
    fi
    
    # Check if the pattern contains a slash
    if [[ "$pat" == *"/"* ]]; then
      clauses+=("-path" "$pat" "-o" "-path" "*/$pat" "-o" "-path" "$pat/*" "-o" "-path" "*/$pat/*")
      if [[ "$pat" == /* ]] && _physical_exclude_pattern_to physical_pat "$pat"; then
        clauses+=("-o" "-path" "$physical_pat" "-o" "-path" "$physical_pat/*")
      fi
    else
      clauses+=("-name" "$pat" "-o" "-path" "*/$pat/*")
    fi
  done
  
  # Only real patterns switch targets to file-by-file mode: "," or "  " excludes nothing.
  if [[ ${#clauses[@]} -gt 0 ]]; then
    TARGET_EXCLUDE_ACTIVE=true
    EXCLUDE_FIND_ARGS+=("!" "(" "${clauses[@]}" ")")
  fi
}

# Rebuild from the global list each time so row exclusions never leak.
# External and built-in actions cannot apply file-level exclusions, so leave
# them off on action:* rows to keep preview sizing and credited bytes aligned.
set_target_exclusions() {
  if [[ "${1:-}" == action:* ]]; then
    TARGET_EXCLUDE_PATTERNS=""
    EXCLUDE_FIND_ARGS=()
    TARGET_EXCLUDE_ACTIVE=false
    return 0
  fi
  TARGET_EXCLUDE_PATTERNS="${EXCLUDE_PATTERNS:-}"
  if [[ "${1:-}" == exclude:* ]]; then
    TARGET_EXCLUDE_PATTERNS+="${TARGET_EXCLUDE_PATTERNS:+,}${1#exclude:}"
  fi
  build_exclude_find_args "$TARGET_EXCLUDE_PATTERNS"
}

# Compare the inode when present, or the parent directory and name for a new file.
same_file_destination() {
  local path="$1" other="$2"
  [[ "$path" == "$other" || "$path" -ef "$other" ||
     ( "${path##*/}" == "${other##*/}" && "${path%/*}/" -ef "${other%/*}/" ) ]]
}

# The caller supplies the physical output path. Reserve the state names even
# before they exist, including directories a log would create on its way there.
check_output_state_path() {
  local output="$1" kind="$2" state_dir cache_dir reserved
  if ! state_dir=$(_xdg_dir XDG_STATE_HOME "$HOME/.local/state" && printf '/linux-cleaner') ||
     ! state_dir=$(realpath -m -- "$state_dir" 2>/dev/null && printf '.') ||
     ! cache_dir=$(realpath -m -- "$HOME/.cache/linux-cleaner" 2>/dev/null && printf '.'); then
    printf "Warning: cannot resolve cleaner state paths for %s at '%s'.\n" "$kind" "$output" >&2
    return 1
  fi
  state_dir=${state_dir%$'\n.'}
  cache_dir=${cache_dir%$'\n.'}
  for reserved in "${state_dir%/}/last-report.txt" "${state_dir%/}/history.tsv" "${cache_dir%/}/cleaner.lock" "${cache_dir%/}/quarantine"; do
    if same_file_destination "$output" "$reserved" ||
       [[ "$output" == "$reserved"/* || "$reserved" == "$output"/* ]]; then
      printf "Warning: refusing %s at '%s' because it overlaps cleaner state at '%s'.\n" "$kind" "$output" "$reserved" >&2
      return 1
    fi
  done
  return 0
}

# Append one human-readable operation-log line (opt-in). The log is confined to
# $HOME: an out-of-$HOME LINUX_CLEANER_LOG/--log path is refused and logging is
# disabled. Records only path/metadata the tool already prints -- never file
# contents, environment values, or credentials. Non-fatal: a failed write warns
# but never aborts a cleanup under set -euo pipefail.
log_operation() {
  [[ "$LOG_ENABLED" == true ]] || return 0
  local message="$1"
  local target="${LOG_FILE:-}"
  [[ -z "$target" ]] && target="$HOME/.cache/linux-cleaner/operations.log"
  local resolved_target resolved_home
  # Canonicalize the FULL target (not just its parent) so a symlinked leaf that
  # resolves outside $HOME is refused, not silently followed by the append.
  # HOME is canonicalized too: a symlinked HOME must not disable a log inside it.
  if ! resolved_target=$(canonicalize_physical "$target") \
     || ! resolved_home=$(canonicalize_physical "$HOME"); then
    echo "Warning: could not resolve log path; logging disabled." >&2
    LOG_ENABLED=false
    return 0
  fi
  if [[ "$resolved_target" == "$resolved_home" || "$resolved_target" != "${resolved_home%/}"/* ]]; then
    printf '  [%bLOG%b] %s\n' "${YELLOW:-}" "${NC:-}" "Refusing to write log outside \$HOME ('$target'); logging disabled." >&2
    LOG_ENABLED=false
    return 0
  fi
  if [[ -e "$resolved_target" && ! -f "$resolved_target" ]]; then
    local log_type="non-regular file"
    [[ -d "$resolved_target" ]] && log_type="directory"
    printf '  [%bLOG%b] %s\n' "${YELLOW:-}" "${NC:-}" "Refusing to write log to $log_type '$target'; logging disabled." >&2
    LOG_ENABLED=false
    return 0
  fi
  if ! check_output_state_path "$resolved_target" "operation log"; then
    LOG_ENABLED=false
    return 0
  fi
  # Guard against standalone extracted unit tests (set -u without LOG_MAX_SIZE_BYTES).
  local max_bytes="${LOG_MAX_SIZE_BYTES:-0}"
  if [[ "$max_bytes" =~ ^[[:digit:]]+$ ]] && (( max_bytes > 0 )); then
    # Rotate the file the append writes to: the literal path may not exist when it
    # climbs through ".." components (see the append below).
    local log_bytes=0 rotated="${resolved_target}.1" resolved_rotated=""
    if [[ -L "$target" || -L "$resolved_target" ]]; then
      printf '  [%bLOG%b] %s\n' "${YELLOW:-}" "${NC:-}" "Warning: refusing to rotate symlinked log '$target'." >&2
    elif [[ -f "$resolved_target" ]]; then
      log_bytes=$({ wc -c < "$resolved_target"; } 2>/dev/null || printf 0)
      log_bytes=${log_bytes//[[:space:]]/}
      if [[ "$log_bytes" =~ ^[[:digit:]]+$ ]] && (( log_bytes > 0 && log_bytes >= max_bytes )); then
        if [[ -L "$rotated" || ( -e "$rotated" && ! -f "$rotated" ) ]]; then
          printf '  [%bLOG%b] %s\n' "${YELLOW:-}" "${NC:-}" "Warning: refusing to rotate log to unsafe backup path '$rotated'." >&2
        elif ! resolved_rotated=$(canonicalize_physical "$rotated") || \
             [[ "$resolved_rotated" == "$resolved_home" || "$resolved_rotated" != "${resolved_home%/}"/* ]]; then
          printf '  [%bLOG%b] %s\n' "${YELLOW:-}" "${NC:-}" "Warning: refusing to rotate log outside \$HOME ('$rotated')." >&2
        elif check_output_state_path "$resolved_rotated" "log rotation"; then
          if ! mv -fT -- "$resolved_target" "$rotated" 2>/dev/null; then
            printf '  [%bLOG%b] %s\n' "${YELLOW:-}" "${NC:-}" "Warning: could not rotate log '$target' to '$rotated'." >&2
          fi
        fi
      fi
    fi
  fi
  # Create and append through the resolved path: the literal one may climb out of
  # HOME through ".." components that only canonicalization removed.
  if ! { mkdir -p -- "${resolved_target%/*}" && printf '%s\n' "$message" >> "$resolved_target"; } 2>/dev/null; then
    printf '  [%bLOG%b] %s\n' "${YELLOW:-}" "${NC:-}" "Warning: could not write to log '$target'." >&2
  fi
}

# Format one structured operation-log entry as byte-identical text (default) or
# one json_escape-d NDJSON object per line (--log-format json), then append via
# log_operation so $HOME confinement and --log-max-size rotation apply identically.
log_operation_event() {
  [[ "${LOG_ENABLED:-false}" == true ]] || return 0
  local ev_mode="" ev_outcome="" ev_risk="" ev_target="" ev_path="" ev_bytes=""
  local ev_action="" ev_reason="" ev_session="" ev_signal=""
  local has_target=false has_path=false
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --mode) ev_mode="$2"; shift 2 ;;
      --outcome) ev_outcome="$2"; shift 2 ;;
      --risk) ev_risk="$2"; shift 2 ;;
      --target) ev_target="$2"; has_target=true; shift 2 ;;
      --path) ev_path="$2"; has_path=true; shift 2 ;;
      --bytes) ev_bytes="$2"; shift 2 ;;
      --action) ev_action="$2"; shift 2 ;;
      --reason) ev_reason="$2"; shift 2 ;;
      --session) ev_session="$2"; shift 2 ;;
      --signal) ev_signal="$2"; shift 2 ;;
      *) shift ;;
    esac
  done

  local ev_ts
  ev_ts=$(date '+%Y-%m-%dT%H:%M:%S')

  if [[ "${LOG_FORMAT:-text}" != "json" ]]; then
    local text_line="${ev_ts} mode=${ev_mode}"
    case "$ev_mode" in
      purge|hold|release)
        text_line+=" session='${ev_session}' outcome=${ev_outcome}"
        ;;
      restore)
        text_line+=" session='${ev_session}' path='${ev_path}' outcome=${ev_outcome}"
        ;;
      run)
        text_line+=" outcome=${ev_outcome} signal=${ev_signal}"
        ;;
      action)
        text_line+=" risk=${ev_risk} target='${ev_target}' path='${ev_path}' action=${ev_action} outcome=${ev_outcome}"
        [[ -n "$ev_reason" ]] && text_line+=" reason=${ev_reason}"
        ;;
      *)
        text_line+=" risk=${ev_risk} target='${ev_target}' path='${ev_path}' outcome=${ev_outcome}"
        [[ -n "$ev_reason" ]] && text_line+=" reason=${ev_reason}"
        ;;
    esac
    log_operation "$text_line"
    return 0
  fi

  local esc_ts="" esc_mode="" esc_action="" esc_outcome="" esc_risk=""
  local esc_target="" esc_path="" esc_reason="" esc_session="" esc_signal=""
  local ev_id="" norm_bytes="" json_action_val="$ev_mode" json_line=""
  [[ -n "$ev_action" ]] && json_action_val="$ev_action"
  json_escape "$ev_ts" esc_ts
  json_escape "$ev_mode" esc_mode
  json_escape "$json_action_val" esc_action
  json_line="{\"timestamp\":\"${esc_ts}\",\"ts\":\"${esc_ts}\",\"mode\":\"${esc_mode}\",\"action\":\"${esc_action}\""
  if [[ -n "$ev_outcome" ]]; then
    json_escape "$ev_outcome" esc_outcome
    json_line+=",\"outcome\":\"${esc_outcome}\""
  else
    json_line+=",\"outcome\":null"
  fi
  if [[ -n "$ev_risk" ]]; then
    json_escape "$ev_risk" esc_risk
    json_line+=",\"risk\":\"${esc_risk}\""
  fi
  if [[ "$has_target" == true ]]; then
    target_name_slug_to ev_id "$ev_target"
    json_escape "$ev_target" esc_target
    json_line+=",\"target\":\"${esc_target}\",\"id\":\"${ev_id}\""
  else
    json_line+=",\"target\":null,\"id\":null"
  fi
  if [[ "$has_path" == true ]]; then
    json_escape "$ev_path" esc_path
    json_line+=",\"path\":\"${esc_path}\""
  else
    json_line+=",\"path\":null"
  fi
  if [[ -n "$ev_bytes" && "$ev_bytes" =~ ^[0123456789]+$ ]]; then
    norm_bytes="${ev_bytes#"${ev_bytes%%[!0]*}"}"
    norm_bytes="${norm_bytes:-0}"
    json_line+=",\"bytes\":${norm_bytes}"
  else
    json_line+=",\"bytes\":null"
  fi
  if [[ -n "$ev_reason" ]]; then
    json_escape "$ev_reason" esc_reason
    json_line+=",\"reason\":\"${esc_reason}\""
  fi
  if [[ -n "$ev_session" ]]; then
    json_escape "$ev_session" esc_session
    json_line+=",\"session\":\"${esc_session}\""
  fi
  if [[ -n "$ev_signal" ]]; then
    json_escape "$ev_signal" esc_signal
    json_line+=",\"signal\":\"${esc_signal}\""
  fi
  json_line+="}"
  log_operation "$json_line"
}

# Print configured cleanup targets (strictly read-only): NAME, risk, path, and
# description for every active config line. No disk analysis or mutation.
list_config_targets() {
  local config_src_file config_lineno config_line config_match
  local risk name raw_path desc min_age check_procs custom_clean_cmd
  local i

  if [[ "$JSON_OUTPUT" == true ]]; then
    emit_list_targets_json
    return $?
  fi

  echo -e "${BOLD}${BLUE}=== Configured Targets ===${NC}"
  printf 'Config file: %b%s%b\n' "$YELLOW" "$CONFIG_FILE" "$NC"
  echo

  if [[ "${_CFG_VALIDATED:-false}" == true && "${_CFG_VALIDATED_CONFIG:-}" == "$CONFIG_FILE" && "${_CFG_HAS_EXPANDABLE:-false}" != true ]]; then
    for i in "${!CFG_TGT_NAMES[@]}"; do
      name="${CFG_TGT_NAMES[$i]}"
      select_target_name "$name" || continue
      raw_path="${CFG_TGT_PATHS[$i]}"
      custom_clean_cmd="${CFG_TGT_ACTIONS[$i]}"
      select_target_path "$raw_path" "$custom_clean_cmd" || continue
      select_target_action "$custom_clean_cmd" || continue
      printf '%s\t%s\t%s\t%s\n' "$name" "${CFG_TGT_RISKS[$i]}" "$raw_path" "${CFG_TGT_DESCS[$i]}"
    done
  else
    _CFG_EMITTED_ROWS=()
    EXPAND_CONFIG_READ_ERROR=false
    while read_expanded_config_row; do
      _CFG_EMITTED_ROWS["${config_src_file}:${config_lineno}"]=1
      # validate_config_file already rejected malformed records before this runs.
      # The trailing _ keeps an optional TRASH_POLICY (field 8) out of CUSTOM_ACTION.
      IFS='|' read -r risk name raw_path desc min_age check_procs custom_clean_cmd _ <<< "$config_line"
      trim_to risk "$risk"
      [[ -z "$risk" || "$risk" =~ ^# ]] && continue
      trim_to name "$name"
      select_target_name "$name" || continue
      trim_to raw_path "$raw_path"
      trim_to custom_clean_cmd "${custom_clean_cmd:-}"
      select_target_path "$raw_path" "$custom_clean_cmd" "$config_match" || continue
      select_target_action "$custom_clean_cmd" || continue
      trim_to desc "$desc"
      printf '%s\t%s\t%s\t%s\n' "$name" "$risk" "${config_match:-$raw_path}" "$desc"
    done < <(expand_config_globs)
    [[ "$EXPAND_CONFIG_READ_ERROR" != true ]] || return 1
    record_configured_target_names || return 1
  fi
  check_target_selection
}

# Validate every active config line with the same structural checks as the
# cleanup parser (field count, required fields, CHECK_PROCESSES, MIN_AGE_DAYS,
# known actions, known risks) without path expansion or disk analysis.
# Run a command, then print an empty NUL record and its exit status. Callers
# read that status from the stream: `wait "$!"` on a process substitution can
# miss an already-reaped child under load and report a false failure.
print0_with_status() {
  local rc=0
  "$@" || rc=$?
  printf '\0%s\0' "$rc"
}

validate_config_file() {
  local config_line config_src config_lineno=0 config_pipes field_count
  local risk name raw_path desc min_age check_procs custom_clean_cmd trash_policy
  local target_count=0 protect_count=0 exclusion_patterns rec_idx
  local risk_err="" risk_err_plain="" risk_int

  _CFG_LAST_TARGET_COUNT=0
  _CFG_LAST_PROTECT_COUNT=0
  CFG_SELECTED_QUARANTINE=false
  load_config_lines || return 1
  for rec_idx in "${!CFG_REC_LINES[@]}"; do
    config_src="${CFG_REC_FILES[$rec_idx]}"
    config_lineno="${CFG_REC_LINENOS[$rec_idx]}"
    config_line="${CFG_REC_LINES[$rec_idx]}"
    config_pipes="${config_line//[^|]/}"
    field_count=$(( ${#config_pipes} + 1 ))
    IFS='|' read -r risk name raw_path desc min_age check_procs custom_clean_cmd trash_policy <<< "$config_line" || return 1
    trim_to risk "$risk"
    # Only a blank line or a comment is skipped: a row with fields but no risk level
    # is a mistake, not a comment, and must fail validation instead of vanishing.
    [[ ( -z "$risk" && "$field_count" -eq 1 ) || "$risk" =~ ^# ]] && continue
    if [[ "$risk" == "protect" ]]; then
      if [[ "$field_count" -ne 2 ]]; then
        _cfg_report_error "$config_src" "$config_lineno" true "Error: ${config_src}:${config_lineno}: protect line requires 2 fields (protect|PATH), found ${field_count}"
        return 1
      fi
      trim_to name "$name"
      if [[ -z "$name" ]]; then
        _cfg_report_error "$config_src" "$config_lineno" true "Error: ${config_src}:${config_lineno}: protect PATH is empty"
        return 1
      fi
      if ! expand_path_safe "$name" name; then
        _cfg_report_error "$config_src" "$config_lineno" false "Error: ${config_src}:${config_lineno}: protect PATH has unsafe path expansion"
        return 1
      fi
      if [[ "$name" != /* ]]; then
        _cfg_report_error "$config_src" "$config_lineno" true "Error: ${config_src}:${config_lineno}: protect PATH '${name}' must be absolute"
        return 1
      fi
      if [[ "$name" == *[*?\[]* ]]; then
        _cfg_report_error "$config_src" "$config_lineno" true "Error: ${config_src}:${config_lineno}: protect PATH '${name}' cannot contain glob characters"
        return 1
      fi
      protect_count=$((protect_count + 1))
      continue
    fi
    if [[ "$field_count" -lt 5 || "$field_count" -gt 8 ]]; then
      _cfg_report_error "$config_src" "$config_lineno" true "Error: ${config_src}:${config_lineno}: expected 5-8 fields, found ${field_count}"
      return 1
    fi
    trim_to name "$name"
    trim_to raw_path "$raw_path"
    trim_to desc "$desc"
    trim_to min_age "$min_age"
    if [[ -n "${check_procs:-}" ]]; then trim_to check_procs "$check_procs"; else check_procs=""; fi
    if [[ -n "${custom_clean_cmd:-}" ]]; then trim_to custom_clean_cmd "$custom_clean_cmd"; else custom_clean_cmd=""; fi
    if [[ -n "${trash_policy:-}" ]]; then trim_to trash_policy "$trash_policy"; else trash_policy=""; fi
    if [[ -z "$name" ]]; then
      _cfg_report_error "$config_src" "$config_lineno" true "Error: ${config_src}:${config_lineno}: NAME (field 2) is empty"
      return 1
    fi
    if [[ -z "$raw_path" ]]; then
      _cfg_report_error "$config_src" "$config_lineno" true "Error: ${config_src}:${config_lineno}: PATH (field 3) is empty"
      return 1
    fi
    if [[ ( "$raw_path" == *'*'* || "$raw_path" == *'?'* ) &&
          ( "$raw_path" == *'['* || "$raw_path" == *']'* ) ]]; then
      _cfg_report_error "$config_src" "$config_lineno" true "Error: ${config_src}:${config_lineno}: PATH cannot contain '[' or ']' in a wildcard path"
      return 1
    fi
    if [[ -n "$check_procs" && "$check_procs" =~ (^|,)[[:space:]]*(,|$) ]]; then
      _cfg_report_error "$config_src" "$config_lineno" true "Error: ${config_src}:${config_lineno}: malformed CHECK_PROCESSES '${check_procs}' (empty or stray comma-separated token)"
      return 1
    fi
    # A cmdline: token with nothing after the prefix would match every process.
    if [[ "$check_procs" =~ (^|,)[[:space:]]*cmdline:[[:space:]]*(,|$) ]]; then
      _cfg_report_error "$config_src" "$config_lineno" true "Error: ${config_src}:${config_lineno}: malformed CHECK_PROCESSES '${check_procs}' (empty pattern after 'cmdline:')"
      return 1
    fi
    if [[ -n "$custom_clean_cmd" ]]; then
      case "$custom_clean_cmd" in
        exclude:*)
          exclusion_patterns="${custom_clean_cmd#exclude:}"
          if [[ -z "$exclusion_patterns" || "$exclusion_patterns" =~ (^|,)[[:space:]]*(,|$) \
                || "$exclusion_patterns" == *'|'* || "$exclusion_patterns" == *$'\n'* \
                || "$exclusion_patterns" == *$'\r'* ]]; then
            _cfg_report_error "$config_src" "$config_lineno" true "Error: ${config_src}:${config_lineno}: malformed CUSTOM_ACTION '${custom_clean_cmd}' (unsafe or empty exclusion pattern)"
            return 1
          fi
          ;;
        action:paccache_keep1|action:paccache_keep2|action:paccache_keep3|action:pacman_clean|action:apt_clean|action:dnf_clean|action:zypper_clean|action:apk_clean|action:uv_cache_prune|action:pnpm_store_prune|action:hf_cache_prune|action:nix_store_gc|action:flatpak_unused|action:trash_expire|filter:cxx_build)
          ;;
        *)
          _cfg_report_error "$config_src" "$config_lineno" true "${config_src}:${config_lineno}: Error: Unknown action '${custom_clean_cmd}' in target '${name}'."
          return 1
          ;;
      esac
    fi
    # TRASH_POLICY (field 8) only ever adds quarantine: no value can delete a row
    # permanently when --trash was requested, so 'quarantine' is the only token.
    if [[ -n "$trash_policy" ]]; then
      if [[ "$trash_policy" != quarantine ]]; then
        _cfg_report_error "$config_src" "$config_lineno" true "Error: ${config_src}:${config_lineno}: invalid TRASH_POLICY '${trash_policy}' (field 8 accepts only 'quarantine' or empty)"
        return 1
      fi
      if [[ "$custom_clean_cmd" == action:* ]]; then
        _cfg_report_error "$config_src" "$config_lineno" true "Error: ${config_src}:${config_lineno}: TRASH_POLICY 'quarantine' cannot be used with ${custom_clean_cmd} (actions bypass quarantine)"
        return 1
      fi
    fi
    if ! _risk_to_int_to risk_int "$risk"; then
      risk_err=$(risk_to_int "$risk" "${config_src}:${config_lineno}: " 2>&1 >/dev/null) || true
      risk_err_plain=$(printf '%s' "$risk_err" | sed $'s/\033\\[[0-9;]*m//g')
      _CFG_LAST_ERROR_FILE="$config_src"
      _CFG_LAST_ERROR_LINE="$config_lineno"
      _CFG_LAST_ERROR="${risk_err_plain//$'\n'/ }"
      [[ "$_CFG_SUPPRESS_STDERR" == true ]] || printf '%s\n' "$risk_err" >&2
      return 1
    fi
    if [[ -n "$min_age" && ! "$min_age" =~ ^[[:digit:]]+$ ]]; then
      _cfg_report_error "$config_src" "$config_lineno" true "Error: ${config_src}:${config_lineno}: invalid MIN_AGE_DAYS '${min_age}'"
      return 1
    elif [[ "$custom_clean_cmd" == "action:trash_expire" ]]; then
      if ! has_positive_age "${min_age:-0}"; then
        _cfg_report_error "$config_src" "$config_lineno" true "Error: ${config_src}:${config_lineno}: MIN_AGE_DAYS must be > 0 for ${custom_clean_cmd}"
        return 1
      fi
    elif [[ "$custom_clean_cmd" == action:* ]] && has_positive_age "${min_age:-0}"; then
      # The action runs its own command over the whole cache; an age would only narrow the plan's estimate.
      _cfg_report_error "$config_src" "$config_lineno" true "Error: ${config_src}:${config_lineno}: MIN_AGE_DAYS must be 0 for ${custom_clean_cmd} (the action ignores file age)"
      return 1
    fi
    if [[ "$raw_path" == *[*?]* || "$custom_clean_cmd" == "filter:cxx_build" ]]; then
      _CFG_HAS_EXPANDABLE=true
    elif [[ "$_CFG_HAS_EXPANDABLE" != true ]]; then
      CFG_TGT_RISKS+=("$risk")
      CFG_TGT_NAMES+=("$name")
      CFG_TGT_PATHS+=("$raw_path")
      CFG_TGT_DESCS+=("$desc")
      CFG_TGT_MIN_AGES+=("$min_age")
      CFG_TGT_PROCS+=("$check_procs")
      CFG_TGT_ACTIONS+=("$custom_clean_cmd")
    fi
    CFG_TGT_POLICIES+=("$trash_policy")
    # Retry names come from the report under the lock. Explicit name filters
    # already apply to these physical rows, including wildcard targets.
    if [[ "$custom_clean_cmd" != action:* && ( "$TRASH_MODE" == true || "$trash_policy" == quarantine ) ]] \
       && (( risk_int <= MAX_RISK_INT )) && { [[ "$RETRY_FAILED" == true ]] || target_name_included "$name"; } \
       && ! target_name_excluded "$name"; then
      CFG_SELECTED_QUARANTINE=true
    fi
    target_count=$((target_count + 1))
  done

  if [[ "$_CFG_HAS_EXPANDABLE" != true ]]; then
    _CFG_VALIDATED=true
    _CFG_VALIDATED_CONFIG="$CONFIG_FILE"
  else
    CFG_TGT_RISKS=()
    CFG_TGT_NAMES=()
    CFG_TGT_PATHS=()
    CFG_TGT_DESCS=()
    CFG_TGT_MIN_AGES=()
    CFG_TGT_PROCS=()
    CFG_TGT_ACTIONS=()
  fi
  _CFG_LAST_TARGET_COUNT="$target_count"
  _CFG_LAST_PROTECT_COUNT="$protect_count"
  printf 'OK: %s targets in %s\n' "$target_count" "$CONFIG_FILE"
}

# Re-check CFG_SELECTED_QUARANTINE against --only-path using the same target
# expansion and canonical path matching that cleanup uses.
cfg_selected_quarantine_for_only_path() {
  local src lineno line match risk name raw_path custom_clean_cmd trash_policy risk_int expanded
  local read_rc found=false proc_pid=""
  while true; do
    [[ -n "$proc_pid" ]] || proc_pid=$!
    read_rc=0
    IFS= read -r -d '' src || read_rc=$?
    if (( read_rc != 0 )); then
      found=true
      break
    fi
    if ! { IFS= read -r -d '' lineno && IFS= read -r -d '' line && IFS= read -r -d '' match; }; then
      found=true
      break
    fi
    if [[ -z "$src" ]]; then
      if [[ "$lineno" == eof ]]; then
        break
      fi
      # Incomplete wildcard discovery fails closed: treat quarantine as selected.
      found=true
      break
    fi
    if ! IFS='|' read -r risk name raw_path _ _ _ custom_clean_cmd trash_policy <<< "$line"; then
      found=true
      break
    fi
    trim_to risk "$risk"
    [[ -z "$risk" || "$risk" =~ ^# ]] && continue
    trim_to name "$name"
    trim_to raw_path "$raw_path"
    trim_to custom_clean_cmd "${custom_clean_cmd:-}"
    trim_to trash_policy "${trash_policy:-}"
    [[ "$custom_clean_cmd" != action:* && ( "$TRASH_MODE" == true || "$trash_policy" == quarantine ) ]] || continue
    _risk_to_int_to risk_int "$risk" || continue
    (( risk_int <= MAX_RISK_INT )) || continue
    if [[ "$RETRY_FAILED" != true ]] && ! target_name_included "$name"; then continue; fi
    target_name_excluded "$name" && continue
    expanded="$match"
    if [[ -z "$expanded" ]]; then
      expand_path_safe "$raw_path" expanded || continue
    fi
    resolve_existing_path "$expanded" || continue
    if path_matches_only_canonical "$RESOLVED_PATH"; then
      found=true
      break
    fi
  done < <(RETRY_FAILED=false; expand_config_globs 2>/dev/null)
  proc_pid=${proc_pid:-$!}
  if [[ "$found" == true ]]; then
    wait "$proc_pid" 2>/dev/null || true
    return 0
  fi
  wait "$proc_pid" || return 0
  return 1
}

# Named SESSION arguments for --restore / --purge-sessions must be an immediate
# child of the quarantine base. Reject path separators, newlines, and `.`/`..`
# so neither mode can escape ~/.cache/linux-cleaner/quarantine/ via a crafted SESSION.
validate_quarantine_session_name() {
  local target="$1"
  if [[ "$target" == */* || "$target" == *$'\n'* || "$target" == "." || "$target" == ".." || "$target" == .cleaner-stage.* ]]; then
    printf '%b%s%b\n' "$RED" "Error: Invalid session name '$target'." "$NC" >&2
    exit 1
  fi
}

# Emit NUL-delimited session paths. Inventory, all and older-than use C name order.
sorted_quarantine_session_paths() {
  local -a scan=("$1" -mindepth 1 -maxdepth 1 -type d ! -name '.cleaner-stage.*')
  shift
  if [[ "${1:-}" != --newest-first ]]; then
    find "${scan[@]}" "$@" -print0 | sort -z
    return
  fi
  shift

  # stat reports a zero birth time on filesystems without one. Fall back to
  # the directory mtime in whole seconds, as preserved by hold and restore.
  # The second sort key breaks ties by name, including padded collision suffixes.
  local record created modified read_rc
  find "${scan[@]}" "$@" -exec stat --printf '%.9W\t%Y\t%n\0' -- {} + | {
    read_rc=0
    while read_rc=0; IFS= read -r -d '' record || read_rc=$?; (( read_rc == 0 )); do
      created=${record%%$'\t'*}
      record=${record#*$'\t'}
      modified=${record%%$'\t'*}
      if [[ "$created" == 0 || "$created" == 0.000000000 ]]; then
        created=$modified
      fi
      [[ "$created" =~ ^-?[0-9]+([.][0-9]+)?$ ]] || return 1
      printf '%s\t%s\0' "$created" "${record#*$'\t'}"
    done
    (( read_rc <= 128 ))
  } | sort -z -t $'\t' -k1,1nr -k2r | cut -z -f2-
}

# Collect only safe immediate children. The pipeline status covers enumeration,
# timestamp reads and sorting, so a partial result cannot authorize a purge.
collect_quarantine_sessions() {
  local -n _cqs_out="$1"
  local quarantine_base="$2"
  shift 2
  _cqs_out=()
  local prefix="${quarantine_base%/}/"
  local entry="" stream_rc="" read_rc=0 name
  while read_rc=0; IFS= read -r -d '' entry || read_rc=$?; (( read_rc == 0 )); do
    if [[ -z "$entry" ]]; then
      IFS= read -r -d '' stream_rc || { read_rc=$?; stream_rc=""; }
      break
    fi
    if [[ "$entry" != "$prefix"* ]]; then
      echo "Warning: Skipping quarantine entry outside quarantine base." >&2
      continue
    fi
    name="${entry#"$prefix"}"
    [[ "$name" == .cleaner-stage.* ]] && continue
    if [[ -z "$name" || "$name" == "." || "$name" == ".." || "$name" == */* || "$name" == *$'\n'* ]]; then
      echo "Warning: Skipping quarantine entry with a line feed in its name." >&2
      continue
    fi
    _cqs_out+=("$entry")
  done < <(LC_ALL=C print0_with_status sorted_quarantine_session_paths "$quarantine_base" "$@" 2>/dev/null)
  if (( read_rc > 128 )) || [[ "$stream_rc" != 0 ]]; then
    _cqs_out=()
    return 1
  fi
}

# Resolve a named quarantine SESSION into OUTVAR after name and existence checks.
resolve_named_quarantine_session_dir() {
  local target="$1" outvar="$2"
  local quarantine_base="$HOME/.cache/linux-cleaner/quarantine"
  local resolved_dir="$quarantine_base/$target"
  validate_quarantine_session_name "$target"
  if [[ -L "$resolved_dir" || ! -d "$resolved_dir" ]]; then
    printf '%b%s%b\n' "$RED" "Error: Quarantine session directory '$resolved_dir' does not exist." "$NC" >&2
    exit 1
  fi
  printf -v "$outvar" '%s' "$resolved_dir"
}

# Resolve a quarantine SESSION (latest or named) into OUTVAR, checking the base directory first.
resolve_quarantine_session_dir() {
  local target="$1" outvar="$2"
  local quarantine_base="$HOME/.cache/linux-cleaner/quarantine"
  local -a sessions=()
  if [[ ! -d "$quarantine_base" ]]; then
    printf '%b%s%b\n' "$RED" "Error: No quarantine directory exists at '$quarantine_base'." "$NC" >&2
    exit 1
  fi
  if [[ "$target" == "latest" ]]; then
    if ! collect_quarantine_sessions sessions "$quarantine_base" --newest-first; then
      echo "Error: Failed to enumerate quarantine sessions." >&2
      exit 1
    fi
    if [[ ${#sessions[@]} -eq 0 ]]; then
      printf '%b%s%b\n' "$RED" "Error: No quarantined sessions found in '$quarantine_base'." "$NC" >&2
      exit 1
    fi
    printf -v "$outvar" '%s' "${sessions[0]}"
  else
    resolve_named_quarantine_session_dir "$target" "$outvar"
  fi
}

# Any entry named .hold holds the session, whatever its type: purge fails closed.
session_is_held() {
  [[ -e "$1/.hold" || -L "$1/.hold" ]]
}

# Check the exact bytes passed to mapfile without bash read, so TMOUT cannot
# truncate a slow read. Pipefail also catches a read error after a valid prefix.
read_quarantine_metadata() {
  local -n _qr_rows="$2"
  local _qr_nuls _qr_pinned=false _qr_src="$1"
  if [[ -n "${_QUARANTINE_SESSION_ID:-}" && "$1" == "${_QUARANTINE_SESSION_PATH:-}/quarantine.meta" ]]; then
    _qr_pinned=true
    if ! _quarantine_session_identity_ok \
       || { [[ "${_QUARANTINE_PROC_FD_OK:-false}" == true && -n "${_QUARANTINE_SESSION_FD:-}" ]] \
            && { [[ -L "/proc/self/fd/$_QUARANTINE_SESSION_FD/quarantine.meta" \
                    || ! -f "/proc/self/fd/$_QUARANTINE_SESSION_FD/quarantine.meta" \
                    || ! "/proc/self/fd/$_QUARANTINE_SESSION_FD/quarantine.meta" -ef "$1" ]]; }; }; then
      _qr_rows=()
      echo "Error: Failed to read quarantine metadata '$1'. The session needs manual inspection." >&2
      return 1
    fi
    if [[ "${_QUARANTINE_PROC_FD_OK:-false}" == true && -n "${_QUARANTINE_SESSION_FD:-}" ]]; then
      _qr_src="/proc/self/fd/$_QUARANTINE_SESSION_FD/quarantine.meta"
    fi
  fi
  if [[ -f "$_qr_src" && ! -L "$_qr_src" ]] && mapfile -t _qr_rows < <(
    exec 3>&1 9>&- 8>&- 6<&-
    [[ "$_qr_pinned" == true && "${_QUARANTINE_PROC_FD_OK:-false}" == true && -n "${_QUARANTINE_SESSION_FD:-}" ]] || exec 7<&-
    _qr_nuls=$({ cat -- "$_qr_src" | tee -- /dev/fd/3 7<&- | LC_ALL=C tr -dc '\000' 7<&- | wc -c 7<&-; } 2>/dev/null) || exit 1
    [[ "$_qr_nuls" =~ ^[[:space:]]*0[[:space:]]*$ ]]
  ) && wait "$!"; then
    if [[ "$_qr_pinned" == true ]] && ! _quarantine_session_identity_ok; then
      _qr_rows=()
      echo "Error: Failed to read quarantine metadata '$1'. The session needs manual inspection." >&2
      return 1
    fi
    return 0
  fi
  _qr_rows=()
  echo "Error: Failed to read quarantine metadata '$1'. The session needs manual inspection." >&2
  return 1
}

# Count immediate entries not referenced by active metadata; no integrity claim.
quarantine_unrecorded_entry_count() {
  local session="$1" meta="$1/quarantine.meta" entry meta_line trimmed_line="" rel top_rel count=0
  local -a records=()
  local -A ref_seen=()
  if [[ ! -L "$meta" && -f "$meta" ]]; then
    read_quarantine_metadata "$meta" records || return 1
  fi
  for meta_line in "${records[@]}"; do
    # Decide blank/comment on the whole line so an empty TYPE record still counts as recorded.
    trim_to trimmed_line "$meta_line"
    [[ -z "$trimmed_line" || "$trimmed_line" == \#* ]] && continue
    IFS='|' read -r _ rel _ <<< "$meta_line" || return 1
    trim_to rel "${rel:-}"
    top_rel="${rel%%/*}"
    [[ -n "$top_rel" ]] && ref_seen["$top_rel"]=1
  done
  local stream_rc="" read_rc=0
  while read_rc=0; IFS= read -r -d '' entry || read_rc=$?; (( read_rc == 0 )); do
    if [[ -z "$entry" ]]; then
      IFS= read -r -d '' stream_rc || { read_rc=$?; stream_rc=""; }
      break
    fi
    [[ -n "${ref_seen[$entry]+set}" ]] || count=$((count + 1))
  done < <(print0_with_status find "$session" -mindepth 1 -maxdepth 1 ! -name quarantine.meta ! \( -name .hold -type f \) ! \( -name '.aged-manifest.?*' -type f \) -printf '%f\0' 2>/dev/null)
  if (( read_rc > 128 )) || [[ "$stream_rc" != 0 ]]; then
    echo "Error: Failed to enumerate quarantine entries in '$session'." >&2
    return 1
  fi
  printf '%s\n' "$count"
}

# Cached result ("true" or "false") of probing whether another process holds
# cleaner.lock, computed at most once per run when primed before subshells.
CLEANER_LOCK_BUSY_CACHE=""

# True when another process currently holds cleaner.lock. Read-only: reads
# /proc instead of taking even a shared lock, so the probe never makes a
# concurrent fail-fast run lose the lock; never creates the lock file, refuses
# symlinks, and reports false when this process holds the lock itself.
# /proc/locks can name the exited flock(1) child that placed the lock, and
# btrfs/overlayfs can show a different device there than stat. Confirm the
# holder by matching the file with -ef and checking for a FLOCK in its fdinfo.
# The lock lives under $HOME, so a holder is this user and readable.
cleaner_lock_held_by_other() {
  if [[ -n "${CLEANER_LOCK_BUSY_CACHE:-}" ]]; then
    [[ "$CLEANER_LOCK_BUSY_CACHE" == true ]]
    return
  fi
  CLEANER_LOCK_BUSY_CACHE=false
  local probe_dir="$HOME/.cache/linux-cleaner" probe_file fd_glob lock_fd lock_pid lock_line
  probe_file="$probe_dir/cleaner.lock"
  [[ -z "${lock_file:-}" && ! -L "$probe_dir" && -f "$probe_file" && ! -L "$probe_file" ]] || return 1
  # Always try the cleaner's fd 9, even when a PID namespace hides the lock.
  # Gate the full -ef pass because statting every fd can wait on a stalled mount.
  for fd_glob in 9 '*'; do
    if [[ "$fd_glob" == '*' ]]; then
      local lock_inode lock_kind lock_dev attempt gate=false
      [[ -r /proc/locks ]] || return 1
      lock_inode=$(stat -c '%i' -- "$probe_file" 2>/dev/null) || return 1
      [[ "$lock_inode" =~ ^[0-9]+$ ]] || return 1
      # Reopen on a miss. Concurrent lock changes can skip entries between reads.
      for ((attempt = 0; attempt < 3; attempt++)); do
        while read -r _ lock_kind _ _ _ lock_dev _; do
          if [[ "$lock_kind" == FLOCK && "${lock_dev##*:}" == "$lock_inode" ]]; then
            gate=true
            break 2
          fi
        done 2>/dev/null < /proc/locks
      done
      [[ "$gate" == true ]] || return 1
    fi
    # shellcheck disable=SC2231  # $fd_glob is meant to expand as a glob
    for lock_fd in /proc/[0123456789]*/fd/$fd_glob; do
      [[ "$lock_fd" -ef "$probe_file" ]] || continue
      lock_pid=${lock_fd#/proc/}
      lock_pid=${lock_pid%%/*}
      [[ "$lock_pid" != "$$" && "$lock_pid" != "${BASHPID:-}" ]] || continue
      while IFS= read -r lock_line; do
        if [[ "$lock_line" == lock:*FLOCK* ]]; then
          CLEANER_LOCK_BUSY_CACHE=true
          return 0
        fi
      done 2>/dev/null < "/proc/$lock_pid/fdinfo/${lock_fd##*/}"
    done
  done
  return 1
}

# Chown directories a privileged restore created, deepest first and without
# following links, only after every file below them is in place: handing a
# directory to the record's owner earlier would let that user swap a child for a
# symlink while root is still writing through it. Ancestors stay root-owned until
# their children are done, so no path component can be replaced mid-pass.
chown_created_dirs_deepest_first() {
  local _cd_sudo="$1" _cd_owner="$2" _cd_dir _cd_slashes _cd_level _cd_max=0 _cd_i _cd_script=""
  local RESTORE_ANCESTOR_CONFLICT=""
  shift 2
  local -a _cd_dirs=("$@") _cd_depths=() _cd_sorted=()
  [[ ${#_cd_dirs[@]} -gt 0 ]] || return 0
  for _cd_dir in "${_cd_dirs[@]}"; do
    _cd_slashes="${_cd_dir//[!\/]/}"
    _cd_depths+=("${#_cd_slashes}")
    (( ${#_cd_slashes} > _cd_max )) && _cd_max=${#_cd_slashes}
  done
  for (( _cd_level = _cd_max; _cd_level >= 0; _cd_level-- )); do
    for _cd_i in "${!_cd_dirs[@]}"; do
      if (( _cd_depths[_cd_i] == _cd_level )); then
        _cd_sorted+=("${_cd_dirs[_cd_i]}")
      fi
    done
  done
  if [[ "$_cd_sudo" == true ]]; then
    # One root pass over every created dir so each ancestor/type check stays
    # right next to chown -h and costs a single sudo invocation for the batch.
    # shellcheck disable=SC2016
    {
      _cd_script='owner=$1; shift; for d in "$@"; do '
      _cd_script+='while [[ "$d" == ?*/ ]]; do d=${d%/}; done; '
      _cd_script+='[[ -n "$d" && -d "$d" && ! -L "$d" ]] || continue; '
      _cd_script+='cur=$d; bad=0; '
      _cd_script+='while [[ "$cur" == /?* ]]; do cur=${cur%/*}; [[ -n "$cur" ]] || break; '
      _cd_script+='if [[ -L "$cur" ]] || [[ -e "$cur" && ! -d "$cur" ]]; then bad=1; break; fi; done; '
      _cd_script+='if (( bad )); then continue; fi; '
      _cd_script+='[[ -d "$d" && ! -L "$d" ]] || continue; '
      _cd_script+='chown -h "$owner" -- "$d" 2>/dev/null || true; '
      _cd_script+='done'
    }
    with_sudo true bash -c "$_cd_script" _ "$_cd_owner" "${_cd_sorted[@]}" 2>/dev/null || true
    return 0
  fi
  for _cd_dir in "${_cd_sorted[@]}"; do
    # A rollback may have put the original back at a created path; backups are
    # only ever taken of non-directories, so a non-directory here is not ours.
    # Re-check ancestors too so a user-owned parent swapped for a symlink
    # mid-restore cannot redirect chown -h outside the destination.
    if ! restore_ancestor_conflict false "$_cd_dir" \
       && path_is_real_dir false "$_cd_dir"; then
      with_sudo false chown -h "$_cd_owner" -- "$_cd_dir" 2>/dev/null || true
    fi
  done
}

# An aged record's payload is the run's own staging directory: a symlink or a
# non-directory there holds nothing --restore can walk, so it counts as missing.
aged_payload_unusable() {
  [[ "$1" == aged ]] && { [[ -L "$2" ]] || [[ -e "$2" && ! -d "$2" ]]; }
}

# True when an aged-restored checkpoint's leftover staging entry is one --restore
# cannot retire: a symlink, a non-directory, or a directory still holding files.
# An unreadable staging tree (a privileged session) is not judged here.
aged_staging_unretirable() {
  local payload
  [[ -L "$1" ]] || [[ -e "$1" && ! -d "$1" ]] && return 0
  [[ -d "$1" ]] && payload=$(find "$1" ! -type d -print -quit 2>/dev/null) && [[ -n "$payload" ]]
}

metadata_has_pending() {
  local -n _mp_rows="$1"
  local row
  for row in "${_mp_rows[@]}"; do
    [[ "$row" =~ ^[[:space:]]*pending-(full|aged)[[:space:]]*\| ]] && return 0
  done
  return 1
}

# Used when a size check failed before the ordinary inventory.
# Return 2 when the metadata cannot be inspected, 1 when no pending row exists.
session_has_pending() {
  local meta="$1/quarantine.meta"
  local -a records=()
  path_lookup_status false "$meta" || return "$?"
  [[ ! -L "$meta" && -f "$meta" ]] || return 1
  read_quarantine_metadata "$meta" records || return 2
  metadata_has_pending records
}

# Every active mapping owns a whole staging root. When two or more active
# records claim the same staging root (including an ancestor/descendant path),
# none of them may move payload or retire mappings.
index_pending_collisions() {
  local -n _pc_rows="$1"
  local line trimmed_line="" rel root
  local -A seen=()
  for line in "${_pc_rows[@]}"; do
    trim_to trimmed_line "$line"
    [[ -z "$trimmed_line" || "$trimmed_line" == \#* ]] && continue
    IFS='|' read -r _ rel _ <<< "$line" || return 1
    trim_to rel "${rel:-}"
    root=${rel%%/*}
    [[ -n "$root" ]] || continue
    [[ -z "${seen[$root]+set}" ]] || pending_collisions["$root"]=1
    seen["$root"]=1
  done
}

# Index active .pending-claim.* rows so a pending-aged row (or its sidecar) is
# never retired while a claim row or claim directory for it remains.
index_pending_claims() {
  local -n _pcl_rows="$1"
  local line trimmed_line="" type rel orig identity _sc="" _orig_rel=""
  for line in "${_pcl_rows[@]}"; do
    trim_to trimmed_line "$line"
    [[ -z "$trimmed_line" || "$trimmed_line" == \#* ]] && continue
    IFS='|' read -r type rel orig _ _ _ identity <<< "$line" || return 1
    trim_to type "${type:-}"
    trim_to rel "${rel:-}"
    if [[ "$type" == pending-aged && "$rel" == .pending-claim.* ]]; then
      [[ -n "$orig" ]] && pending_aged_claimed_orig["$orig"]=1
      if _pending_aged_sidecar_name "$rel" "${identity:-}" _sc _orig_rel \
         && [[ -n "$_orig_rel" && "$_orig_rel" != "$rel" ]]; then
        pending_aged_claimed_rel["$_orig_rel"]=1
      fi
    fi
  done
}

# A successful walk must cover every directory, including bind mounts checked
# separately via mountinfo. Never follow leaf links to test readability.
pending_tree_readable() {
  local hit
  hit=$(with_sudo "$1" find -P "$2" -xdev ! -type l \( ! -readable -o \( -type d ! -executable \) \) -printf x -quit) && [[ -z "$hit" ]]
}

# An aged move creates new directories. Fingerprint the selected leaves by
# relative name and original file identity, independent of traversal order.
aged_leaf_identity() {
  local access="$1" root="$2" digest stat_leaves
  shift 2
  # Batch lstat, using relative names so the same leaves match after rename.
  # shellcheck disable=SC2016
  stat_leaves='root=$1; shift; cd -- "$root" || exit 1; LC_ALL=C stat --printf="%d:%i:%.9W:%f:%s:%.9Y:%n\0" -- "${@/#"$root"/.}"'
  digest=$(with_sudo "$access" find -P "$root" -xdev -mindepth 1 "$@" -exec bash -c "$stat_leaves" _ "$root" {} + \
    | LC_ALL=C sort -z | sha256sum) || return 1
  digest=${digest%% *}
  [[ "$digest" =~ ^[0123456789abcdef]{64}$ ]] && printf '%s' "$digest"
}

# True when REL is a valid single-component staging root name for an aged
# manifest sidecar (.aged-manifest.<rel>).
_pending_aged_valid_rel() {
  local rel="$1"
  [[ -n "$rel" && "$rel" != */* && "$rel" != "." && "$rel" != ".." \
     && "$rel" != "quarantine.meta" && "$rel" != ".hold" && "$rel" != .aged-manifest.* ]]
}

# Derive the session-root sidecar filename (.aged-manifest.<orig_rel>) from a
# pending-aged row's REL and IDENTITY (with or without a trailing |manual).
# Sets OUT_SIDECAR (and optional OUT_ORIG_REL) and returns 0 when the row uses
# a sidecar manifest; returns 1 for legacy 2-part or identity-less rows.
_pending_aged_sidecar_name() {
  local rel="$1" identity="$2"
  local -n _pas_sidecar="$3"
  local base_id="${identity%|manual}" root="" rest="" digest="" marker="" orig_rel=""
  _pas_sidecar=""
  [[ -n "$base_id" && "$base_id" == */* ]] || return 1
  root="${base_id%%/*}"
  rest="${base_id#*/}"
  [[ "$root" =~ ^[0-9]+:[0-9]+:-?[0-9]+([.][0-9]+)?$ \
     && "$root" != *:0 && "$root" != *:0.000000000 ]] || return 1
  [[ "$rest" == */* ]] || return 1
  digest="${rest%%/*}"
  marker="${rest#*/}"
  [[ "$digest" =~ ^[0123456789abcdef]{64}$ && "$marker" != */* ]] || return 1
  if [[ "$marker" == "manifest" ]]; then
    orig_rel="$rel"
  elif [[ "$marker" == manifest:?* ]]; then
    orig_rel="${marker#manifest:}"
  else
    return 1
  fi
  _pending_aged_valid_rel "$orig_rel" || return 1
  _pas_sidecar=".aged-manifest.${orig_rel}"
  if [[ -n "${4:-}" ]]; then
    local -n _pas_orig_rel="$4"
    _pas_orig_rel="$orig_rel"
  fi
  return 0
}

# Remove an aged manifest sidecar (.aged-manifest.<rel>) through the pinned
# session descriptor, refusing symlinks or non-regular entries.
_unlink_aged_manifest() {
  local session_dir="$1" mname="$2"
  [[ "$mname" == .aged-manifest.?* && "$mname" != */* ]] || return 1
  if _quarantine_path_in_pinned_session "$session_dir" \
     && [[ -n "${_QUARANTINE_BASE_FD:-}" && -n "${_QUARANTINE_SESSION_FD:-}" \
           && "${_QUARANTINE_PROC_FD_OK:-false}" == true ]]; then
    if command -v python3 >/dev/null 2>&1; then
      python3 -IBS -c "$_QUARANTINE_SESSION_PY" unlink-manifest \
        "$_QUARANTINE_BASE_ID" "$_QUARANTINE_SESSION_ID" "$_QUARANTINE_SESSION_NAME" "$mname" \
        9>&- 8>&-
      return
    fi
    _quarantine_session_identity_ok || return 1
    local pinned_m="/proc/self/fd/$_QUARANTINE_SESSION_FD/$mname"
    if [[ ! -e "$pinned_m" && ! -L "$pinned_m" ]]; then
      return 0
    fi
    [[ ! -L "$pinned_m" && -f "$pinned_m" ]] || return 1
    rm -f -- "$pinned_m" 6<&- 9>&- 8>&- || return 1
    sync -- "/proc/self/fd/$_QUARANTINE_SESSION_FD" 6<&- 9>&- 8>&- || return 1
    return 0
  fi
  return 1
}

# Single walk of ROOT matching find predicates: write and fsync the sorted
# NUL-delimited stat stream ("%d:%i:%.9W:%f:%s:%.9Y:%n\0") to the sidecar file
# .aged-manifest.<Q_REL> through the pinned session descriptor, setting
# AGED_MANIFEST_DIGEST to its SHA-256 hex digest. Fails (and leaves no sidecar)
# when no leaves match or any write/sync step fails.
_write_aged_manifest() {
  local access="$1" root="$2" q_rel="$3" stat_leaves="" mname="" digest="" rc=0
  shift 3
  AGED_MANIFEST_DIGEST=""
  _pending_aged_valid_rel "$q_rel" || return 1
  mname=".aged-manifest.${q_rel}"
  quarantine_dir_safe false "$QUARANTINE_DIR" || return 1
  [[ -n "${_QUARANTINE_BASE_FD:-}" && -n "${_QUARANTINE_SESSION_FD:-}" \
     && "${_QUARANTINE_PROC_FD_OK:-false}" == true ]] || return 1
  _quarantine_path_in_pinned_session "$QUARANTINE_DIR" || return 1
  # shellcheck disable=SC2016
  stat_leaves='root=$1; shift; cd -- "$root" || exit 1; LC_ALL=C stat --printf="%d:%i:%.9W:%f:%s:%.9Y:%n\0" -- "${@/#"$root"/.}"'
  if command -v python3 >/dev/null 2>&1; then
    digest=$(
      with_sudo "$access" find -P "$root" -xdev -mindepth 1 "$@" -exec bash -c "$stat_leaves" _ "$root" {} + \
        | LC_ALL=C sort -z 9>&- 8>&- 7<&- 6<&- \
        | python3 -IBS -c "$_QUARANTINE_SESSION_PY" write-manifest \
            "$_QUARANTINE_BASE_ID" "$_QUARANTINE_SESSION_ID" "$_QUARANTINE_SESSION_NAME" "$mname" \
            9>&- 8>&-
    ) || rc=$?
    if [[ "$rc" -ne 0 || ! "$digest" =~ ^[0123456789abcdef]{64}$ ]]; then
      _unlink_aged_manifest "$QUARANTINE_DIR" "$mname" 2>/dev/null || true
      return 1
    fi
    AGED_MANIFEST_DIGEST="$digest"
    return 0
  fi
  local pinned_m="/proc/self/fd/$_QUARANTINE_SESSION_FD/$mname"
  if [[ -e "$pinned_m" || -L "$pinned_m" ]]; then
    return 1
  fi
  (
    umask 077
    set -C
    exec 3>"$pinned_m"
    exec 9>&- 8>&- 7<&- 6<&-
    with_sudo "$access" find -P "$root" -xdev -mindepth 1 "$@" -exec bash -c "$stat_leaves" _ "$root" {} + \
      | LC_ALL=C sort -z >&3
  ) || rc=$?
  if [[ "$rc" -ne 0 ]] || ! _quarantine_session_identity_ok \
     || [[ -L "$pinned_m" || ! -f "$pinned_m" || ! -s "$pinned_m" ]]; then
    _unlink_aged_manifest "$QUARANTINE_DIR" "$mname" 2>/dev/null || true
    return 1
  fi
  if ! digest=$(LC_ALL=C sha256sum -- "$pinned_m" 6<&- 9>&- 8>&- 2>/dev/null) \
     || ! sync -- "$pinned_m" 6<&- 9>&- 8>&- \
     || ! sync -- "/proc/self/fd/$_QUARANTINE_SESSION_FD" 6<&- 9>&- 8>&-; then
    _unlink_aged_manifest "$QUARANTINE_DIR" "$mname" 2>/dev/null || true
    return 1
  fi
  digest=${digest%% *}
  if [[ ! "$digest" =~ ^[0123456789abcdef]{64}$ ]]; then
    _unlink_aged_manifest "$QUARANTINE_DIR" "$mname" 2>/dev/null || true
    return 1
  fi
  AGED_MANIFEST_DIGEST="$digest"
  return 0
}

# Parse a non-manual pending-aged identity into:
#   mode: "legacy" (<root_id>/<64-hex-digest>) or "manifest" (<root_id>/<64-hex-digest>/manifest)
#   root_id, digest, marker
_pending_aged_parse_identity() {
  local identity="$1"
  local -n _pap_mode="$2" _pap_root="$3" _pap_digest="$4" _pap_marker="$5"
  local rest=""
  _pap_mode=""; _pap_root=""; _pap_digest=""; _pap_marker=""
  [[ -n "$identity" && "$identity" != *'|manual' && "$identity" == */* ]] || return 1
  _pap_root="${identity%%/*}"
  rest="${identity#*/}"
  [[ "$_pap_root" =~ ^[0-9]+:[0-9]+:-?[0-9]+([.][0-9]+)?$ \
     && "$_pap_root" != *:0 && "$_pap_root" != *:0.000000000 ]] || return 1
  if [[ "$rest" != */* ]]; then
    [[ "$rest" =~ ^[0123456789abcdef]{64}$ ]] || return 1
    _pap_mode="legacy"
    _pap_digest="$rest"
    return 0
  fi
  _pap_digest="${rest%%/*}"
  _pap_marker="${rest#*/}"
  [[ "$_pap_marker" == "manifest" && "$_pap_digest" =~ ^[0123456789abcdef]{64}$ ]] || return 1
  _pap_mode="manifest"
  return 0
}

_pending_aged_has_manifest() {
  local mode="" root="" digest="" marker=""
  _pending_aged_parse_identity "$1" mode root digest marker && [[ "$mode" == manifest ]]
}

# Stream the raw NUL-delimited sidecar manifest bytes to stdout after verifying
# that the sidecar is a non-symlink regular file whose SHA-256 matches DIGEST.
# Exit codes: 0 verified, 3 unreadable (permission denied), 1 missing/mismatch/invalid.
_pending_aged_stream_manifest() {
  local session="$1" mname="$2" digest="$3" pinned=false sidecar="" actual=""
  [[ "$mname" == .aged-manifest.?* && "$mname" != */* \
     && "$digest" =~ ^[0123456789abcdef]{64}$ ]] || return 1
  if _quarantine_path_in_pinned_session "$session" \
     && [[ -n "${_QUARANTINE_BASE_FD:-}" && -n "${_QUARANTINE_SESSION_FD:-}" \
           && "${_QUARANTINE_PROC_FD_OK:-false}" == true ]]; then
    pinned=true
  fi
  if command -v python3 >/dev/null 2>&1; then
    if [[ "$pinned" == true ]]; then
      python3 -IBS -c "$_QUARANTINE_SESSION_PY" read-manifest \
        "$_QUARANTINE_BASE_ID" "$_QUARANTINE_SESSION_ID" "$_QUARANTINE_SESSION_NAME" "$mname" "$digest" \
        9>&- 8>&-
      return
    fi
    python3 -IBS -c "$_QUARANTINE_SESSION_PY" read-manifest-path \
      "$session/$mname" "$digest" 9>&- 8>&- 7<&- 6<&-
    return
  fi
  if [[ "$pinned" == true ]]; then
    _quarantine_session_identity_ok || return 1
    sidecar="/proc/self/fd/$_QUARANTINE_SESSION_FD/$mname"
  else
    sidecar="$session/$mname"
  fi
  if [[ -L "$sidecar" || ! -f "$sidecar" ]]; then
    return 1
  fi
  if [[ ! -r "$sidecar" ]]; then
    return 3
  fi
  if [[ ! -s "$sidecar" ]]; then
    return 1
  fi
  exec 3>&1
  if [[ "$pinned" == true ]]; then
    actual=$({ cat -- "$sidecar" 6<&- 9>&- 8>&- | tee -- /dev/fd/3 6<&- 7<&- 9>&- 8>&- | sha256sum 6<&- 7<&- 9>&- 8>&-; } 2>/dev/null) || { exec 3>&-; return 1; }
  else
    actual=$({ cat -- "$sidecar" 6<&- 7<&- 9>&- 8>&- | tee -- /dev/fd/3 6<&- 7<&- 9>&- 8>&- | sha256sum 6<&- 7<&- 9>&- 8>&-; } 2>/dev/null) || { exec 3>&-; return 1; }
  fi
  exec 3>&-
  actual=${actual%% *}
  [[ "$actual" == "$digest" ]]
}

# Verify a pending-aged sidecar manifest (.aged-manifest.<REL>) in SESSION
# against DIGEST and decode its sorted NUL-delimited
# "%d:%i:%.9W:%f:%s:%.9Y:./<rel>\0" records into the caller's associative array
# (rel_path -> "%d:%i:%.9W:%f:%s:%.9Y").
# Return codes: 0 ok, 2 unreadable sidecar (incomplete inventory), 1 missing/invalid/mismatch.
_pending_aged_decode_manifest() {
  local session="$1" rel="$2" digest="$3"
  local -n _pad_leaves="$4"
  local mname="" rec="" read_rc=0 stream_rc="" extra="" parse_ok=true
  local rest="" l_dev="" l_ino="" l_btime="" l_mode="" l_size="" l_mtime="" l_stat="" l_rel="" l_ftype=0
  local stat_re='^[0-9]+:[0-9]+:-?[0-9]+([.][0-9]+)?:[0-9a-fA-F]+:[0-9]+:-?[0-9]+([.][0-9]+)?$'
  _pad_leaves=()
  _pending_aged_valid_rel "$rel" || return 1
  [[ "$digest" =~ ^[0123456789abcdef]{64}$ ]] || return 1
  mname=".aged-manifest.${rel}"

  while read_rc=0; IFS= read -r -d '' rec || read_rc=$?; (( read_rc == 0 )); do
    if [[ -z "$rec" ]]; then
      IFS= read -r -d '' stream_rc || { read_rc=$?; stream_rc=""; }
      if IFS= read -r -d '' extra; then
        parse_ok=false
      fi
      break
    fi
    rest="$rec"
    [[ "$rest" == *:* ]] || { parse_ok=false; continue; }
    l_dev=${rest%%:*}; rest=${rest#*:}
    [[ "$rest" == *:* ]] || { parse_ok=false; continue; }
    l_ino=${rest%%:*}; rest=${rest#*:}
    [[ "$rest" == *:* ]] || { parse_ok=false; continue; }
    l_btime=${rest%%:*}; rest=${rest#*:}
    [[ "$rest" == *:* ]] || { parse_ok=false; continue; }
    l_mode=${rest%%:*}; rest=${rest#*:}
    [[ "$rest" == *:* ]] || { parse_ok=false; continue; }
    l_size=${rest%%:*}; rest=${rest#*:}
    [[ "$rest" == *:* ]] || { parse_ok=false; continue; }
    l_mtime=${rest%%:*}; rest=${rest#*:}
    l_stat="${l_dev}:${l_ino}:${l_btime}:${l_mode}:${l_size}:${l_mtime}"
    if [[ ! "$l_stat" =~ $stat_re ]] || [[ "$l_btime" == 0 || "$l_btime" == 0.000000000 ]]; then
      parse_ok=false; continue
    fi
    l_ftype=$(( 16#$l_mode & 0xf000 ))
    if (( l_ftype != 0x8000 && l_ftype != 0xa000 )); then
      parse_ok=false; continue
    fi
    if [[ "$rest" != ./?* ]]; then
      parse_ok=false; continue
    fi
    l_rel=${rest#./}
    if [[ -z "$l_rel" || "$l_rel" == /* || "$l_rel" == */ || "$l_rel" == *//* \
          || "$l_rel" == "." || "$l_rel" == ./* || "$l_rel" == */. || "$l_rel" == */./* \
          || "$l_rel" == ".." || "$l_rel" == ../* || "$l_rel" == */.. || "$l_rel" == */../* ]]; then
      parse_ok=false; continue
    fi
    if [[ -n "${_pad_leaves[$l_rel]+set}" ]]; then
      parse_ok=false; continue
    fi
    _pad_leaves["$l_rel"]="$l_stat"
  done < <(print0_with_status _pending_aged_stream_manifest "$session" "$mname" "$digest")
  if [[ "$parse_ok" == true && "$stream_rc" == 3 ]]; then
    _pad_leaves=()
    return 2
  fi
  if [[ "$parse_ok" != true ]] || (( read_rc > 128 )) || [[ "$stream_rc" != 0 ]] || (( ${#_pad_leaves[@]} == 0 )); then
    _pad_leaves=()
    return 1
  fi
  return 0
}

# Validate a pre-move and post-move leaf stat tuple ("%d:%i:%.9W:%f:%s:%.9Y")
# for an aged cleanup leaf. Same-inode renames must match every field; EXDEV
# copies must preserve regular-file/symlink type, permission bits, size, and
# mtime seconds.
_aged_moved_leaf_consistent() {
  local pre="$1" post="$2"
  local re='^[0-9]+:[0-9]+:-?[0-9]+([.][0-9]+)?:[0-9a-fA-F]+:[0-9]+:-?[0-9]+([.][0-9]+)?$'
  [[ "$pre" =~ $re && "$post" =~ $re ]] || return 1
  local p_rest="$pre" d_rest="$post"
  local p_dev p_ino p_mode p_size p_mtime
  local d_dev d_ino d_mode d_size d_mtime
  p_dev=${p_rest%%:*}; p_rest=${p_rest#*:}
  p_ino=${p_rest%%:*}; p_rest=${p_rest#*:}
  p_rest=${p_rest#*:}
  p_mode=${p_rest%%:*}; p_rest=${p_rest#*:}
  p_size=${p_rest%%:*}; p_mtime=${p_rest#*:}
  d_dev=${d_rest%%:*}; d_rest=${d_rest#*:}
  d_ino=${d_rest%%:*}; d_rest=${d_rest#*:}
  d_rest=${d_rest#*:}
  d_mode=${d_rest%%:*}; d_rest=${d_rest#*:}
  d_size=${d_rest%%:*}; d_mtime=${d_rest#*:}
  local p_ftype=$(( 16#$p_mode & 0xf000 ))
  local d_ftype=$(( 16#$d_mode & 0xf000 ))
  (( p_ftype == 0x8000 || p_ftype == 0xa000 )) && (( p_ftype == d_ftype )) || return 1
  if [[ "$p_dev" == "$d_dev" && "$p_ino" == "$d_ino" ]]; then
    [[ "$pre" == "$post" ]]
    return
  fi
  [[ "$p_size" == "$d_size" && "${p_mtime%.*}" == "${d_mtime%.*}" ]] \
    && (( (16#$p_mode & 0x1ff) == (16#$d_mode & 0x1ff) ))
}

# Verify that the aged staging root Q_TARGET still matches EXPECTED_ROOT_ID,
# remains safe and mount-free, and holds the exact relative names and leaf
# identities of the leaves actually moved (with optional post_chown mode
# normalization for setuid/setgid bits cleared by privileged chown).
# Return codes: 0 verified, 10 staging dir/ancestor/pin unsafe, 1 mismatch/error.
_verify_aged_staged_leaves() {
  local access="$1" q_target="" expected_root_id="$3"
  local -n _vas_moved="$4"
  local mode_scope="${5:-exact}"
  local cur_root_id="" expected_digest="" actual_digest=""
  local entry="" rest="" l_dev="" l_ino="" l_btime="" l_mode="" l_size="" l_mtime="" mode_norm=""
  local stat_leaves_norm="" check_pin=false script="" rc=0
  local -a expected_rows=()

  strip_trailing_slashes_to q_target "$2"
  (( ${#_vas_moved[@]} > 0 )) || return 1
  [[ -n "$q_target" && -n "$expected_root_id" ]] || return 1

  if [[ "$mode_scope" == post_chown ]]; then
    for entry in "${_vas_moved[@]}"; do
      rest="$entry"
      l_dev=${rest%%:*}; rest=${rest#*:}
      l_ino=${rest%%:*}; rest=${rest#*:}
      l_btime=${rest%%:*}; rest=${rest#*:}
      l_mode=${rest%%:*}; rest=${rest#*:}
      l_size=${rest%%:*}; rest=${rest#*:}
      l_mtime=${rest%%:*}; rest=${rest#*:}
      [[ "$l_mode" =~ ^[0-9a-fA-F]+$ ]] || return 1
      printf -v mode_norm '%x' "$(( 16#$l_mode & ~0xc00 ))"
      expected_rows+=("${l_dev}:${l_ino}:${l_btime}:${mode_norm}:${l_size}:${l_mtime}:${rest}")
    done
    expected_digest=$(
      exec 9>&- 8>&- 7<&- 6<&-
      printf '%s\0' "${expected_rows[@]}" | LC_ALL=C sort -z | sha256sum
    ) || return 1
  else
    expected_digest=$(
      exec 9>&- 8>&- 7<&- 6<&-
      printf '%s\0' "${_vas_moved[@]}" | LC_ALL=C sort -z | sha256sum
    ) || return 1
  fi
  expected_digest=${expected_digest%% *}
  [[ "$expected_digest" =~ ^[0123456789abcdef]{64}$ ]] || return 1

  if [[ "$access" == true ]]; then
    [[ "$mode_scope" == exact ]] || return 1
    if _quarantine_path_in_pinned_session "$q_target"; then
      check_pin=true
    fi
    # Single root step: verify staging dir/ancestors/pin, root_id, and exact leaf fingerprint.
    # shellcheck disable=SC2016
    {
      script='set -o pipefail; dir=$1; exp_root=$2; exp_leaf=$3; '
      script+='[[ -d "$dir" && ! -L "$dir" ]] || exit 10; '
      script+='cur=$dir; while [[ "$cur" == /?* ]]; do cur=${cur%/*}; [[ -n "$cur" ]] || break; '
      script+='if [[ -L "$cur" ]] || [[ -e "$cur" && ! -d "$cur" ]]; then exit 10; fi; done; '
      if [[ "$check_pin" == true ]]; then
        script+='q_base=$4; q_base_id=$5; q_sess=$6; q_sess_id=$7; '
        script+='[[ -d "$q_base" && ! -L "$q_base" && -d "$q_sess" && ! -L "$q_sess" ]] || exit 10; '
        script+='[[ "$(LC_ALL=C stat -c "%d:%i" -- "$q_base" 2>/dev/null)" == "$q_base_id" ]] || exit 10; '
        script+='[[ "$(LC_ALL=C stat -c "%d:%i" -- "$q_sess" 2>/dev/null)" == "$q_sess_id" ]] || exit 10; '
      fi
      script+='cur_root=$(LC_ALL=C stat -c "%d:%i:%.9W" -- "$dir" 2>/dev/null) || exit 1; '
      script+='[[ "$cur_root" == "$exp_root" ]] || exit 1; '
      script+='stat_leaves='\''root=$1; shift; cd -- "$root" || exit 1; LC_ALL=C stat --printf="%d:%i:%.9W:%f:%s:%.9Y:%n\0" -- "${@/#"$root"/.}"'\''; '
      script+='actual=$(find -P "$dir" -xdev -mindepth 1 ! -type d -exec bash -c "$stat_leaves" _ "$dir" {} + | LC_ALL=C sort -z | sha256sum) || exit 1; '
      script+='actual=${actual%% *}; [[ "$actual" =~ ^[0123456789abcdef]{64}$ && "$actual" == "$exp_leaf" ]]'
    }
    if [[ "$check_pin" == true ]]; then
      with_sudo true bash -c "$script" _ "$q_target" "$expected_root_id" "$expected_digest" \
        "$_QUARANTINE_BASE_PHYS" "$_QUARANTINE_BASE_ID" "$_QUARANTINE_SESSION_PATH" "$_QUARANTINE_SESSION_ID" || rc=$?
    else
      with_sudo true bash -c "$script" _ "$q_target" "$expected_root_id" "$expected_digest" || rc=$?
    fi
    return "$rc"
  fi

  quarantine_dir_safe false "$q_target" || return 10
  check_tree_mounts false "$q_target" >&2 || return 1
  cur_root_id=$(pending_file_identity false "$q_target") || return 1
  [[ "$cur_root_id" == "$expected_root_id" ]] || return 1

  if [[ "$mode_scope" == post_chown ]]; then
    # shellcheck disable=SC2016
    stat_leaves_norm='set -eu; root=$1; shift; cd -- "$root" || exit 1; exec 3< <(LC_ALL=C stat --printf="%d:%i:%.9W:%f:%s:%.9Y:%n\0" -- "${@/#"$root"/.}"); pid=$!; rc=0; while rc=0; IFS= read -r -d "" rec <&3 || rc=$?; (( rc == 0 )); do rest=$rec; d=${rest%%:*}; rest=${rest#*:}; i=${rest%%:*}; rest=${rest#*:}; w=${rest%%:*}; rest=${rest#*:}; f=${rest%%:*}; rest=${rest#*:}; s=${rest%%:*}; rest=${rest#*:}; y=${rest%%:*}; n=${rest#*:}; [[ "$f" =~ ^[0-9a-fA-F]+$ ]] || exit 1; printf "%s:%s:%s:%x:%s:%s:%s\0" "$d" "$i" "$w" "$(( 16#$f & ~0xc00 ))" "$s" "$y" "$n"; done; exec 3<&-; (( rc <= 128 )) || exit 1; wait "$pid"'
    actual_digest=$(
      exec 9>&- 8>&- 7<&- 6<&-
      with_sudo false find -P "$q_target" -xdev -mindepth 1 ! -type d -exec bash -c "$stat_leaves_norm" _ "$q_target" {} + \
        | LC_ALL=C sort -z | sha256sum
    ) || return 1
    actual_digest=${actual_digest%% *}
    [[ "$actual_digest" =~ ^[0123456789abcdef]{64}$ && "$actual_digest" == "$expected_digest" ]]
    return
  fi

  actual_digest=$(exec 9>&- 8>&- 7<&- 6<&-; aged_leaf_identity false "$q_target" ! -type d) || return 1
  [[ "$actual_digest" == "$expected_digest" ]]
}

pending_file_identity() {
  with_sudo "$1" env LC_ALL=C stat -c '%d:%i:%.9W' -- "$2"
}

# 0 writable, 1 read-only / not writable, 2 inconclusive.
_pending_dir_writable() {
  local access="$1" privileged="$2" dir="$3" options=""
  if [[ "$privileged" == false ]]; then
    [[ -w "$dir" && -x "$dir" ]] && return 0
    return 1
  fi
  # Both the mount and its superblock must allow writes, even for root.
  # An open directory identifies the visible mount even on stacked bind mounts.
  # shellcheck disable=SC2016
  options=$(with_sudo "$access" sh -c 'exec awk "$2" /proc/self/fdinfo/0 /proc/self/mountinfo < "${1%/}/."' _ "$dir" \
    'FNR == NR {if ($1 == "mnt_id:") id=$2; next} {sep=0; for (i=7; i<=NF; i++) if ($i == "-") {sep=i; break} if (sep < 7 || NF < sep + 2 || $5 !~ /^\//) exit 1; if (id != "" && $1 == id) {split($6,m,","); split($NF,s,","); print m[1],s[1]}}') || return 2
  case "$options" in
    "rw rw") return 0 ;;
    "ro rw"|"rw ro"|"ro ro") return 1 ;;
    *) return 2 ;;
  esac
}

# Cached wrapper around _pending_dir_writable using caller's associative array.
_pending_dir_writable_cached() {
  local access="$1" privileged="$2" dir="$3" rc=0
  local -n _pdwc_cache="$4"
  if [[ -n "${_pdwc_cache[$dir]+set}" ]]; then
    return "${_pdwc_cache[$dir]}"
  fi
  _pending_dir_writable "$access" "$privileged" "$dir" || rc=$?
  _pdwc_cache["$dir"]="$rc"
  return "$rc"
}

# Inspect destination leaf path CLEAN_ORIG/FILE_REL for a pending-aged row.
# Sets PENDING_LEAF_NEAREST_DIR on rc 0. Optional ORIG_NEAREST_DIR (precomputed
# when orig_rc == 1) and DIR_OK_CACHE avoid redundant per-leaf probes.
# Return codes: 0 destination absent and nearest existing parent writable,
#               1 known conflict (dest exists, symlink/non-dir intermediate, unwritable parent),
#               2 inconclusive lookup or mount check.
_pending_aged_leaf_dest_state() {
  local access="$1" privileged="$2" clean_orig="$3" orig_rc="$4" file_rel="$5" cache_name="$6"
  local orig_nearest="${7:-}" dir_ok_name="${8:-}"
  local parent="" p_rc=0 w_rc=0 cur="" rel_dir="" part="" comp_rc=0 leaf_rc=0
  local -A _pald_dummy_ok=()
  local -n _pald_ok="${dir_ok_name:-_pald_dummy_ok}"
  PENDING_LEAF_NEAREST_DIR=""
  if [[ "$orig_rc" -eq 1 ]]; then
    if [[ -n "$orig_nearest" ]]; then
      _pending_dir_writable_cached "$access" "$privileged" "$orig_nearest" "$cache_name" || w_rc=$?
      [[ "$w_rc" -eq 0 ]] || return "$w_rc"
      PENDING_LEAF_NEAREST_DIR="$orig_nearest"
      return 0
    fi
    parent="${clean_orig%/*}"
    while [[ -n "$parent" ]]; do
      p_rc=0
      path_lookup_status "$access" "$parent" || p_rc=$?
      if [[ "$p_rc" -eq 0 ]]; then
        break
      elif [[ "$p_rc" -eq 2 ]]; then
        return 2
      fi
      parent="${parent%/*}"
    done
    _pending_dir_writable_cached "$access" "$privileged" "${parent:-/}" "$cache_name" || w_rc=$?
    [[ "$w_rc" -eq 0 ]] || return "$w_rc"
    PENDING_LEAF_NEAREST_DIR="${parent:-/}"
    return 0
  fi

  if [[ "$access" == false ]]; then
    cur="$clean_orig"
    if [[ "$file_rel" == */* ]]; then
      rel_dir="${file_rel%/*}"
      while [[ -n "$rel_dir" ]]; do
        if [[ "$rel_dir" == */* ]]; then
          part="${rel_dir%%/*}"
          rel_dir="${rel_dir#*/}"
        else
          part="$rel_dir"
          rel_dir=""
        fi
        [[ -n "$part" && "$part" != "." && "$part" != ".." ]] || return 1
        if [[ "$EUID" -ne 0 && ! -x "$cur" ]]; then
          return 2
        fi
        cur="$cur/$part"
        if [[ -n "${_pald_ok[$cur]+set}" ]]; then
          continue
        fi
        if [[ -L "$cur" ]]; then
          return 1
        elif [[ -d "$cur" ]]; then
          _pald_ok["$cur"]=1
          continue
        elif [[ -e "$cur" ]]; then
          return 1
        else
          parent="${cur%/*}"
          _pending_dir_writable_cached false "$privileged" "${parent:-/}" "$cache_name" || w_rc=$?
          [[ "$w_rc" -eq 0 ]] || return "$w_rc"
          PENDING_LEAF_NEAREST_DIR="${parent:-/}"
          return 0
        fi
      done
    fi
    if [[ "$EUID" -ne 0 && ! -x "$cur" ]]; then
      return 2
    fi
    if [[ -e "$clean_orig/$file_rel" || -L "$clean_orig/$file_rel" ]]; then
      return 1
    fi
    _pending_dir_writable_cached false "$privileged" "$cur" "$cache_name" || w_rc=$?
    [[ "$w_rc" -eq 0 ]] || return "$w_rc"
    PENDING_LEAF_NEAREST_DIR="$cur"
    return 0
  fi

  cur="$clean_orig"
  if [[ "$file_rel" == */* ]]; then
    rel_dir="${file_rel%/*}"
    while [[ -n "$rel_dir" ]]; do
      if [[ "$rel_dir" == */* ]]; then
        part="${rel_dir%%/*}"
        rel_dir="${rel_dir#*/}"
      else
        part="$rel_dir"
        rel_dir=""
      fi
      [[ -n "$part" && "$part" != "." && "$part" != ".." ]] || return 1
      cur="$cur/$part"
      if [[ -n "${_pald_ok[$cur]+set}" ]]; then
        continue
      fi
      comp_rc=0
      path_lookup_status "$access" "$cur" || comp_rc=$?
      if [[ "$comp_rc" -eq 2 ]]; then
        return 2
      elif [[ "$comp_rc" -eq 1 ]]; then
        parent="${cur%/*}"
        _pending_dir_writable_cached "$access" "$privileged" "${parent:-/}" "$cache_name" || w_rc=$?
        [[ "$w_rc" -eq 0 ]] || return "$w_rc"
        PENDING_LEAF_NEAREST_DIR="${parent:-/}"
        return 0
      fi
      path_is_real_dir "$access" "$cur" || return 1
      _pald_ok["$cur"]=1
    done
  fi

  leaf_rc=0
  path_lookup_status "$access" "$clean_orig/$file_rel" || leaf_rc=$?
  if [[ "$leaf_rc" -eq 2 ]]; then
    return 2
  elif [[ "$leaf_rc" -eq 0 ]]; then
    return 1
  fi
  _pending_dir_writable_cached "$access" "$privileged" "$cur" "$cache_name" || w_rc=$?
  [[ "$w_rc" -eq 0 ]] || return "$w_rc"
  PENDING_LEAF_NEAREST_DIR="$cur"
  return 0
}

# 0 restorable, 1 known conflict/missing payload, 2 incomplete inventory.
# Non-manual pending-aged rows with a per-leaf manifest are evaluated leaf by leaf.
pending_restore_state() {
  local access="$1" session="$2" type="$3" rel="$4" orig="$5" privileged="$6"
  local identity="$7" src="$session/$rel" src_rc=0 orig_rc=0 kinds actual leaves parent w_rc=0
  local pa_mode="" pa_root="" pa_digest="" pa_marker=""
  local -A dir_write_cache=() dir_ok_cache=()
  [[ "$rel" != */* && "$orig" != / && "$orig" != */ && "$orig" != *//* && "$orig" != */./* && "$orig" != */. \
     && "$orig" != "$session" && "$orig" != "$session/"* ]] || return 2
  check_tree_mounts "$access" "$session" >/dev/null || return 2
  path_lookup_status "$access" "$orig" || orig_rc=$?
  path_lookup_status "$access" "$src" || src_rc=$?
  [[ "$orig_rc" != 2 && "$src_rc" != 2 ]] || return 2
  if restore_source_conflict "$access" "$session" "$src" false || restore_ancestor_conflict "$access" "$orig"; then
    return 1
  fi
  [[ "$src_rc" == 0 ]] || return 1
  pending_tree_readable "$access" "$src" || return 2

  if [[ "$type" == pending-aged ]] && _pending_aged_parse_identity "$identity" pa_mode pa_root pa_digest pa_marker \
     && [[ "$pa_mode" == manifest ]]; then
    path_is_real_dir "$access" "$src" || return 1
    local orig_nearest="" p_rc=0 dec_rc=0
    if [[ "$orig_rc" -eq 0 ]]; then
      path_is_real_dir "$access" "$orig" || return 1
      check_tree_mounts "$access" "$orig" contents >/dev/null || return 2
    else
      check_tree_mounts "$access" "$orig" >/dev/null || return 2
      parent="${orig%/*}"
      while [[ -n "$parent" ]]; do
        p_rc=0
        path_lookup_status "$access" "$parent" || p_rc=$?
        if [[ "$p_rc" -eq 0 ]]; then
          break
        elif [[ "$p_rc" -eq 2 ]]; then
          return 2
        fi
        parent="${parent%/*}"
      done
      orig_nearest="${parent:-/}"
      _pending_dir_writable_cached "$access" "$privileged" "$orig_nearest" dir_write_cache || w_rc=$?
      [[ "$w_rc" -eq 0 ]] || return "$w_rc"
    fi
    _pending_dir_writable_cached "$access" "$privileged" "$session" dir_write_cache || w_rc=$?
    [[ "$w_rc" -eq 0 ]] || return "$w_rc"
    actual=$(pending_file_identity "$access" "$src") || return 2
    [[ "$actual" =~ ^[0-9]+:[0-9]+:-?[0-9]+([.][0-9]+)?$ ]] || return 2
    [[ "$pa_root" == "$actual" && "$actual" != *:0 && "$actual" != *:0.000000000 ]] || return 1
    local -A recorded_leaves=()
    _pending_aged_decode_manifest "$session" "$rel" "$pa_digest" recorded_leaves || dec_rc=$?
    if [[ "$dec_rc" -eq 2 ]]; then
      return 2
    elif [[ "$dec_rc" -ne 0 ]]; then
      return 1
    fi

    local rec="" file_rel="" entry_links="" entry_id="" l_dev="" l_ino="" l_btime="" l_mode="" l_size="" l_mtime="" l_ftype=0
    local rest="" dest_rc=0 has_ambiguous=false has_incomplete=false stream_rc="" read_rc=0
    local unwritable_src="" PENDING_LEAF_NEAREST_DIR="" stat_leaves=""
    if [[ "$privileged" == false ]]; then
      unwritable_src=$(exec 9>&- 8>&- 7<&- 6<&-; find -P "$src" -xdev -type d \( ! -writable -o ! -executable \) -printf x -quit 2>/dev/null) || return 2
      [[ -z "$unwritable_src" ]] || has_ambiguous=true
    fi
    # Batch lstat over all staged leaves (one find -exec stat {} + for the target).
    # shellcheck disable=SC2016
    stat_leaves='root=$1; shift; cd -- "$root" || exit 1; LC_ALL=C stat --printf="%d:%i:%.9W:%f:%s:%.9Y:%h:%n\0" -- "${@/#"$root"/.}"'
    while read_rc=0; IFS= read -r -d '' rec || read_rc=$?; (( read_rc == 0 )); do
      if [[ -z "$rec" ]]; then
        IFS= read -r -d '' stream_rc || { read_rc=$?; stream_rc=""; }
        break
      fi
      rest="$rec"
      [[ "$rest" == *:* ]] || { has_incomplete=true; continue; }
      l_dev=${rest%%:*}; rest=${rest#*:}
      [[ "$rest" == *:* ]] || { has_incomplete=true; continue; }
      l_ino=${rest%%:*}; rest=${rest#*:}
      [[ "$rest" == *:* ]] || { has_incomplete=true; continue; }
      l_btime=${rest%%:*}; rest=${rest#*:}
      [[ "$rest" == *:* ]] || { has_incomplete=true; continue; }
      l_mode=${rest%%:*}; rest=${rest#*:}
      [[ "$rest" == *:* ]] || { has_incomplete=true; continue; }
      l_size=${rest%%:*}; rest=${rest#*:}
      [[ "$rest" == *:* ]] || { has_incomplete=true; continue; }
      l_mtime=${rest%%:*}; rest=${rest#*:}
      [[ "$rest" == *:* ]] || { has_incomplete=true; continue; }
      entry_links=${rest%%:*}; rest=${rest#*:}
      if [[ "$rest" != ./?* ]]; then
        has_ambiguous=true
        continue
      fi
      file_rel="${rest#./}"
      if [[ -z "$file_rel" || "$file_rel" == /* || "$file_rel" == */ || "$file_rel" == *//* \
            || "$file_rel" == "." || "$file_rel" == ./* || "$file_rel" == */. || "$file_rel" == */./* \
            || "$file_rel" == ".." || "$file_rel" == ../* || "$file_rel" == */.. || "$file_rel" == */../* ]]; then
        has_ambiguous=true
        continue
      fi
      entry_id="${l_dev}:${l_ino}:${l_btime}:${l_mode}:${l_size}:${l_mtime}"
      if [[ ! "$l_mode" =~ ^[0-9a-fA-F]+$ ]]; then
        has_incomplete=true
        continue
      fi
      l_ftype=$(( 16#$l_mode & 0xf000 ))
      if (( l_ftype != 0x8000 && l_ftype != 0xa000 )); then
        has_ambiguous=true
        continue
      fi
      if [[ -z "${recorded_leaves[$file_rel]+set}" || "${recorded_leaves[$file_rel]}" != "$entry_id" ]]; then
        has_ambiguous=true
        continue
      fi
      if [[ "$privileged" == true && "$entry_links" != 1 ]]; then
        has_ambiguous=true
        continue
      fi
      dest_rc=0
      _pending_aged_leaf_dest_state "$access" "$privileged" "$orig" "$orig_rc" "$file_rel" dir_write_cache "$orig_nearest" dir_ok_cache || dest_rc=$?
      if [[ "$dest_rc" -eq 2 ]]; then
        has_incomplete=true
      elif [[ "$dest_rc" -ne 0 ]]; then
        has_ambiguous=true
      fi
    done < <(print0_with_status with_sudo "$access" find -P "$src" -xdev -mindepth 1 ! -type d -exec bash -c "$stat_leaves" _ "$src" {} +)
    if (( read_rc > 128 )) || [[ "$stream_rc" != 0 ]]; then
      return 2
    fi
    if [[ "$has_incomplete" == true ]]; then
      return 2
    fi
    if [[ "$has_ambiguous" == true ]]; then
      return 1
    fi
    return 0
  fi

  [[ "$orig_rc" == 1 ]] || return 1
  check_tree_mounts "$access" "$orig" >/dev/null || return 2
  parent=${orig%/*}
  while [[ -n "$parent" ]]; do
    path_lookup_status "$access" "$parent" && break
    [[ $? == 1 ]] || return 2
    parent=${parent%/*}
  done
  _pending_dir_writable_cached "$access" "$privileged" "${parent:-/}" dir_write_cache || w_rc=$?
  [[ "$w_rc" -eq 0 ]] || return "$w_rc"
  _pending_dir_writable_cached "$access" "$privileged" "$session" dir_write_cache || w_rc=$?
  [[ "$w_rc" -eq 0 ]] || return "$w_rc"
  # A legacy row without identity, or a move known to have failed, cannot
  # authenticate a staging entry just because the original later disappeared.
  [[ -n "$identity" && "$identity" != *'|manual' ]] || return 1
  actual=$(pending_file_identity "$access" "$src") || return 2
  [[ "$actual" =~ ^[0-9]+:[0-9]+:-?[0-9]+([.][0-9]+)?$ ]] || return 2
  [[ "${identity%%/*}" == "$actual" && "$actual" != *:0 && "$actual" != *:0.000000000 ]] || return 1
  if [[ "$type" == pending-aged ]]; then
    path_is_real_dir "$access" "$src" || return 1
    kinds=$(with_sudo "$access" find -P "$src" -xdev \( ! -type d -o -empty \) -printf '%y\n' | LC_ALL=C sort -u) || return 2
    case "$kinds" in f|l|$'f\nl') ;; *) return 1 ;; esac
    leaves=$(aged_leaf_identity "$access" "$src" ! -type d) || return 2
    [[ "$identity" == "$actual/$leaves" ]] || return 1
  else
    [[ "$identity" == "$actual" ]] || return 1
  fi
  [[ "$privileged" != true ]] || check_payload_hard_links "$access" "$src" >/dev/null 2>&1
}

# Count the recoverability defects of one quarantine session, read-only and
# without sudo, using the same record rules as --restore: symlinked,
# non-regular, or unreadable metadata,
# missing or record-less metadata while the session still holds payload (unless
# another process holds cleaner.lock and may still be writing its first record),
# records validate_restore_record rejects or of unknown type, duplicate staging
# root claims across active records, source paths that
# escape the session or traverse/are a symlink, unretirable aged-restored
# staging, and full/aged records whose payload is gone. A payload-less full
# record whose non-symlink original path exists again under real directory
# ancestors is the "already restored" state --restore drops, and an
# aged-restored checkpoint whose staging is absent or empty inside the session
# has no payload, so neither counts. A session holding nothing at all (an aged
# target with nothing old) has nothing to recover and counts zero. Always prints
# a count. Purge additionally requires a complete inventory of pending sessions.
quarantine_session_problem_count() {
  local session="$1" meta="$1/quarantine.meta" meta_line trimmed_line="" payload=""
  local -a records=()
  local canon_session="" allow_leaf=false root pending_rc incomplete=false valid
  local -A pending_collisions=() pending_aged_claimed_rel=() pending_aged_claimed_orig=()
  local type rel_path original_path use_sudo uid gid identity src clean_orig count=0 active=0
  local RESTORE_RECORD_ERROR="" RESTORE_ANCESTOR_CONFLICT="" RESTORE_SRC_CONFLICT=""
  if ! canon_session=$(canonicalize_physical "$session" 2>/dev/null); then
    printf '1\n'
    if [[ "${2:-}" == purge ]]; then
      echo "Error: Cannot verify quarantine session '$session'." >&2
      return 1
    fi
    return 0
  fi
  if [[ -L "$meta" || ( -e "$meta" && ! -f "$meta" ) ]]; then
    printf '1\n'
    return 0
  fi
  if [[ -f "$meta" ]]; then
    if ! read_quarantine_metadata "$meta" records 2>/dev/null || ! index_pending_collisions records || ! index_pending_claims records; then
      printf '1\n'
      if [[ "${2:-}" == purge ]]; then
        echo "Error: Failed to read quarantine metadata '$meta'." >&2
        return 1
      fi
      return 0
    fi
  fi
  if [[ "${2:-}" == purge ]] && metadata_has_pending records; then
    if ! check_tree_mounts false "$canon_session" >&2 || ! pending_tree_readable false "$canon_session"; then
      incomplete=true
    fi
  fi
  for meta_line in "${records[@]}"; do
    trim_to trimmed_line "$meta_line"
    [[ -z "$trimmed_line" || "$trimmed_line" == \#* ]] && continue
    active=$((active + 1))
    if ! IFS='|' read -r type rel_path original_path use_sudo uid gid identity <<< "$meta_line"; then
      count=$((count + 1))
      incomplete=true
      continue
    fi
    trim_to type "$type"
    trim_to rel_path "$rel_path"
    trim_to use_sudo "$use_sudo"
    trim_to uid "${uid:-}"
    trim_to gid "${gid:-}"
    valid=true
    validate_restore_record "$rel_path" "$original_path" "$use_sudo" "$uid" "$gid" "$type" "$meta_line" || valid=false
    root=${rel_path%%/*}
    if [[ "$type" == pending-full || "$type" == pending-aged ]]; then
      pending_rc=0
      if [[ "$valid" == true ]] || validate_restore_record "$rel_path" "$original_path" false "" "" "$type" "$meta_line"; then
        pending_restore_state false "$canon_session" "$type" "$rel_path" "$original_path" "$use_sudo" "$identity" || pending_rc=$?
      else
        pending_rc=2 # The mapping cannot name two safe paths to inventory.
      fi
      [[ "$pending_rc" != 2 ]] || incomplete=true
      if [[ "$valid" != true || "$pending_rc" != 0 || ( -n "$root" && -n "${pending_collisions[$root]+set}" ) ]] \
         || { [[ "$type" == pending-aged && "$rel_path" != .pending-claim.* ]] \
              && [[ -n "${pending_aged_claimed_rel[$rel_path]+set}" || -n "${pending_aged_claimed_orig[$original_path]+set}" ]]; }; then
        count=$((count + 1))
      fi
      continue
    fi
    if [[ "$valid" != true || ( -n "$root" && -n "${pending_collisions[$root]+set}" ) ]]; then
      count=$((count + 1))
      continue
    fi
    case "$type" in
      aged) allow_leaf=true ;;
      full|aged-restored) allow_leaf=false ;;
      *)
        count=$((count + 1))
        continue
        ;;
    esac
    src="$canon_session/$rel_path"
    while [[ "$src" == */ || "$src" == */. ]]; do
      src="${src%/}"
      src="${src%/.}"
    done
    if restore_source_conflict false "$canon_session" "$src" "$allow_leaf"; then
      count=$((count + 1))
      continue
    fi
    if [[ "$type" == aged-restored ]]; then
      # A leftover staging entry that --restore cannot retire keeps the session
      # unrestorable.
      aged_staging_unretirable "$src" && count=$((count + 1))
      continue
    fi
    # A dangling symlink is missing payload, as --restore treats it; an aged
    # payload is the run's own staging directory, which --restore cannot walk
    # through a symlink.
    if [[ "$type" == aged ]]; then
      [[ -d "$src" && ! -L "$src" ]] && continue
    elif [[ -e "$src" ]]; then
      continue
    fi
    if [[ "$type" == full ]]; then
      strip_trailing_slashes_to clean_orig "$original_path"
      if path_present false "$clean_orig" && [[ ! -L "$clean_orig" ]] && ! restore_ancestor_conflict false "$clean_orig"; then
        continue
      fi
    fi
    count=$((count + 1))
  done
  if (( active == 0 )) && ! cleaner_lock_held_by_other; then
    if ! payload=$(find "$session" -mindepth 1 -maxdepth 1 ! -name quarantine.meta ! \( -name .hold -type f \) ! \( -name '.aged-manifest.?*' -type f \) -print -quit 2>/dev/null) \
       || [[ -n "$payload" ]]; then
      count=$((count + 1))
    fi
  fi
  printf '%s\n' "$count"
  if [[ "${2:-}" == purge && "$incomplete" == true ]]; then
    echo "Error: Quarantine inventory is incomplete in '$session'. Manual inspection required." >&2
    return 1
  fi
}

# The restore selector on one recorded original path (quarantine.meta field 3):
# --only matches a substring, --only-exact the whole path; with no selector every
# path matches. --restore and the --list-sessions filter both use it, so a
# listed target is exactly what the printed restore hint restores.
restore_selector_matches() {
  [[ -n "${RESTORE_ONLY:-}" ]] || return 0
  if [[ "$RESTORE_ONLY_MODE" == --only-exact ]]; then
    [[ "$1" == "$RESTORE_ONLY" ]]
  else
    [[ "$1" == *"$RESTORE_ONLY"* ]]
  fi
}

# Return 0 when SESSION's quarantine.meta holds a record the restore selector
# matches, 1 when none does (or the session has no metadata), 2 when the
# metadata cannot be read. Strictly read-only.
session_holds_selected_target() {
  local meta="$1/quarantine.meta" meta_line trimmed_line="" morig
  [[ ! -L "$meta" && -f "$meta" ]] || return 1
  local -a records=()
  read_quarantine_metadata "$meta" records || return 2
  for meta_line in "${records[@]}"; do
    trim_to trimmed_line "$meta_line"
    [[ -z "$trimmed_line" || "$trimmed_line" == \#* ]] && continue
    IFS='|' read -r _ _ morig _ <<< "$meta_line" || return 2
    if restore_selector_matches "$morig"; then
      return 0
    fi
  done
  return 1
}

# Keep only the sessions (array named by arg 1) that hold a target the restore
# selector matches. An unreadable quarantine.meta fails the listing instead of
# hiding a session that may hold the path.
filter_selected_sessions() {
  local -n _fs_sessions="$1"
  local -a _fs_kept=()
  local _fs_session _fs_rc
  for _fs_session in "${_fs_sessions[@]}"; do
    _fs_rc=0
    session_holds_selected_target "$_fs_session" || _fs_rc=$?
    case "$_fs_rc" in
      0) _fs_kept+=("$_fs_session") ;;
      1) ;;
      *) return 1 ;;
    esac
  done
  _fs_sessions=("${_fs_kept[@]}")
}

# Print what one quarantine session holds -- the type (full/aged) and original
# path of every record in its quarantine.meta. Strictly read-only. Shared by the
# --list-sessions query and the irreversible purge confirmation, so the safety
# prompt can never be less informative than the read-only one. An optional
# second argument passes an already computed quarantine_session_problem_count;
# a third argument "selected" prints only records the restore selector matches.
print_session_contents() {
  local session="$1" problems="${2:-}" filter="${3:-}"
  local meta="$session/quarantine.meta"
  local meta_line trimmed_line="" mtype morig unrecorded
  unrecorded=$(quarantine_unrecorded_entry_count "$session") || return 1
  if (( unrecorded > 0 )); then
    printf '      Unrecorded entries: %s — inspect this session manually before restore or purge.\n' "$unrecorded"
  fi
  if [[ -z "$problems" ]]; then
    cleaner_lock_held_by_other || true
    problems=$(quarantine_session_problem_count "$session")
  fi
  if (( problems > 0 )); then
    printf '      %sCorrupted: %s problem record(s) — missing metadata or payload, or malformed records; this session cannot be fully restored.%s\n' "$YELLOW" "$problems" "$NC"
  fi

  if [[ -L "$meta" || ! -f "$meta" ]]; then
    echo -e "      ${YELLOW}(no metadata)${NC}"
    return 0
  fi
  local -a records=()
  read_quarantine_metadata "$meta" records || return 1
  for meta_line in "${records[@]}"; do
    trim_to trimmed_line "$meta_line"
    [[ -z "$trimmed_line" || "$trimmed_line" == \#* ]] && continue
    IFS='|' read -r mtype _ morig _ <<< "$meta_line" || return 1
    if [[ "$filter" == selected ]] && ! restore_selector_matches "$morig"; then
      continue
    fi
    trim_to mtype "$mtype"
    [[ "$mtype" == aged-restored ]] && mtype=aged
    # printf, not echo -e: a recorded path may hold backslashes such as \c.
    printf '      %s  %s\n' "$mtype" "$morig"
  done
}

# Escape fnmatch glob characters so du --exclude matches a literal prefix.
_du_escape_glob() {
  local s="$1"
  s=${s//\\/\\\\}
  s=${s//\*/\\*}
  s=${s//\?/\\?}
  s=${s//\[/\\[}
  printf '%s' "$s"
}

# Exact session sizes are required for JSON inventory and purge budgets.
# Optional arg 2 = exclude-staging skips immediate .cleaner-stage.* entries
# in the quarantine root so leftover staging never inflates quarantine_bytes.
quarantine_size_bytes() {
  local output size
  local -a du_args=(-sb)
  if [[ "${2:-}" == exclude-staging ]]; then
    du_args+=("--exclude=$(_du_escape_glob "${1%/}")/.cleaner-stage.*")
  fi
  if output=$(du "${du_args[@]}" -- "$1" 2>/dev/null); then
    size=${output%%[[:space:]]*}
    if [[ "$size" =~ ^(0|[123456789][[:digit:]]*)$ ]]; then
      printf '%s\n' "$size"
      return 0
    fi
  fi
  echo "Error: Failed to measure quarantine session '$1'." >&2
  return 1
}

# Optional arg 2 = selected emits only records the restore selector matches.
_emit_session_targets_json() {
  local meta="$1" filter="${2:-}" meta_line trimmed_line="" mtype morig jmtype jmorig tgt_first=true
  [[ ! -L "$meta" && -f "$meta" ]] || return 0
  local -a records=()
  read_quarantine_metadata "$meta" records || return 1
  for meta_line in "${records[@]}"; do
    trim_to trimmed_line "$meta_line"
    [[ -z "$trimmed_line" || "$trimmed_line" == \#* ]] && continue
    IFS='|' read -r mtype _ morig _ <<< "$meta_line" || return 1
    if [[ "$filter" == selected ]] && ! restore_selector_matches "$morig"; then
      continue
    fi
    trim_to mtype "$mtype"
    [[ "$mtype" == aged-restored ]] && mtype=aged
    json_escape "$mtype" jmtype
    json_escape "$morig" jmorig
    if [[ "$tgt_first" == true ]]; then
      tgt_first=false
    else
      printf ','
    fi
    printf '{"type":"%s","path":"%s"}' "$jmtype" "$jmorig"
  done
}

_emit_purge_preview_json() {
  local selector="$1" target_cnt="$2"
  shift 2
  local -a sessions=() held_list=() sess_sizes=() sess_unrec=() sess_problems=() sess_targets=()
  local i=0 s ts sb sh mdate ur pr healthy="" corrupted_count=0 total_bytes=0 total_human="" first=true esc=""
  while (( i < target_cnt )); do
    sessions+=("$1")
    shift
    i=$((i + 1))
  done
  held_list=("$@")

  if [[ ${#sessions[@]} -gt 0 ]]; then
    cleaner_lock_held_by_other || true
  fi
  for s in "${sessions[@]}"; do
    pr=$(quarantine_session_problem_count "$s" purge) || return 1
    sb=$(quarantine_size_bytes "$s") || return 1
    sess_sizes+=("$sb")
    total_bytes=$((total_bytes + sb))
    ur=$(quarantine_unrecorded_entry_count "$s") || return 1
    sess_unrec+=("$ur")
    sess_problems+=("$pr")
    sess_targets+=("$(_emit_session_targets_json "$s/quarantine.meta")") || return 1
    (( pr == 0 )) || corrupted_count=$((corrupted_count + 1))
  done
  total_human=$(format_bytes "$total_bytes")

  printf '{"selector":"%s","sessions":[' "$(json_escape "$selector")"
  for i in "${!sessions[@]}"; do
    s="${sessions[$i]}"
    ts=$(basename "$s")
    sb="${sess_sizes[$i]}"
    sh=$(format_bytes "$sb")
    mdate=$({ stat -c '%y' "$s" 2>/dev/null || true; } | cut -d'.' -f1)
    healthy=true
    (( sess_problems[i] == 0 )) || healthy=false
    [[ "$i" -eq 0 ]] || printf ','
    printf '{"timestamp":"%s","size_bytes":%s,"size_human":"%s","date":"%s","unrecorded_entry_count":%s,"problem_record_count":%s,"healthy":%s,"targets":[' \
      "$(json_escape "$ts")" "$sb" "$(json_escape "$sh")" "$(json_escape "${mdate:-}")" "${sess_unrec[$i]}" "${sess_problems[$i]}" "$healthy"
    printf '%s]}' "${sess_targets[i]}"
  done
  printf '],"held_skipped":['
  first=true
  for s in "${held_list[@]}"; do
    [[ "$first" == true ]] || printf ','
    first=false
    json_escape "$s" esc
    printf '"%s"' "$esc"
  done
  printf '],"purge_count":%d,"held_skipped_count":%d,"total_reclaimable_bytes":%s,"total_reclaimable_human":"%s","corrupted_count":%d}\n' \
    "${#sessions[@]}" "${#held_list[@]}" "$total_bytes" "$(json_escape "$total_human")" "$corrupted_count"
}

# --purge-sessions SELECTOR --force --json: print the one result object of a real purge
# on the kept stdout (JSON_RESULT_FD). Reads the caller's purge_result_ts and
# purge_result_bytes (purged timestamps and their pre-purge sizes, same order),
# purge_result_failed and held_skipped arrays (purge_quarantine_sessions locals).
_emit_purge_result_json() {
  local selector="$1" out esc item i total=0 first=true
  json_escape "$selector" esc
  out="{\"selector\":\"${esc}\",\"purged\":["
  for i in "${!purge_result_ts[@]}"; do
    [[ "$i" -eq 0 ]] || out+=","
    json_escape "${purge_result_ts[i]}" esc
    out+="{\"timestamp\":\"${esc}\",\"bytes\":${purge_result_bytes[i]}}"
    total=$((total + purge_result_bytes[i]))
  done
  out+="],\"failed\":["
  for item in "${purge_result_failed[@]}"; do
    [[ "$first" == true ]] || out+=","
    first=false
    json_escape "$item" esc
    out+="\"${esc}\""
  done
  out+="],\"held_skipped\":["
  first=true
  for item in "${held_skipped[@]}"; do
    [[ "$first" == true ]] || out+=","
    first=false
    json_escape "$item" esc
    out+="\"${esc}\""
  done
  out+="],\"purged_count\":${#purge_result_ts[@]},\"failed_count\":${#purge_result_failed[@]}"
  out+=",\"held_skipped_count\":${#held_skipped[@]},\"reclaimed_bytes\":${total}}"
  printf '%s\n' "$out" >&"$JSON_RESULT_FD"
}

# List quarantine sessions (strictly read-only): print each session's
# timestamp (directory name), size, and modification date, plus the targets it
# holds. Never moves, deletes, or modifies any session or its metadata.
# With --json, emit a machine-readable inventory instead of human banners.
emit_list_sessions_json() {
  local quarantine_base="$HOME/.cache/linux-cleaner/quarantine"
  local -a sessions=() session_sizes=() session_unrecorded=() session_problems=() session_targets=()
  local session idx ts size_bytes size_human mdate unrecorded held problems healthy
  local sess_first=true corrupted_count=0 target_filter=""

  if [[ -d "$quarantine_base" ]]; then
    if ! collect_quarantine_sessions sessions "$quarantine_base"; then
      echo "Error: Failed to enumerate quarantine sessions." >&2
      return 1
    fi
  fi
  if [[ -n "${RESTORE_ONLY:-}" ]]; then
    target_filter=selected
    filter_selected_sessions sessions || return 1
  fi

  if [[ ${#sessions[@]} -gt 0 ]]; then
    cleaner_lock_held_by_other || true
  fi
  for session in "${sessions[@]}"; do
    if ! size_bytes=$(quarantine_size_bytes "$session"); then
      if session_has_pending "$session"; then
        echo "Error: Pending quarantine inventory is incomplete in '$session'. Manual inspection required." >&2
      fi
      return 1
    fi
    session_sizes+=("$size_bytes")
    unrecorded=$(quarantine_unrecorded_entry_count "$session") || return 1
    session_unrecorded+=("$unrecorded")
    problems=$(quarantine_session_problem_count "$session")
    session_problems+=("$problems")
    session_targets+=("$(_emit_session_targets_json "$session/quarantine.meta" "$target_filter")") || return 1
    (( problems == 0 )) || corrupted_count=$((corrupted_count + 1))
  done

  printf '{'
  printf '"sessions":['
  for idx in "${!sessions[@]}"; do
    session=${sessions[idx]}
    size_bytes=${session_sizes[idx]}
    if [[ "$sess_first" == true ]]; then
      sess_first=false
    else
      printf ','
    fi
    ts=$(basename "$session")
    size_human=$(format_bytes "$size_bytes")
    mdate=$({ stat -c '%y' "$session" 2>/dev/null || true; } | cut -d'.' -f1)
    held=false
    session_is_held "$session" && held=true
    healthy=true
    (( session_problems[idx] == 0 )) || healthy=false
    printf '{"timestamp":"%s","size_bytes":%s,"size_human":"%s","date":"%s","unrecorded_entry_count":%s,"held":%s,"problem_record_count":%s,"healthy":%s,"targets":[' \
      "$(json_escape "$ts")" "$size_bytes" "$(json_escape "$size_human")" "$(json_escape "${mdate:-}")" "${session_unrecorded[idx]}" "$held" "${session_problems[idx]}" "$healthy"
    printf '%s]}' "${session_targets[idx]}"
  done
  printf '],"corrupted_count":%d}\n' "$corrupted_count"
}

# --relative-base prints an absolute path only outside the resolved HOME.
# -m also checks where a directory will be created on the first run.
private_state_location_warning() {
  local dir resolved detail details=""
  for dir in "$@"; do
    if ! resolved=$(realpath -m --relative-base="$HOME" -- "$dir" 2>/dev/null && printf '.'); then
      printf -v detail 'cannot resolve %q relative to HOME' "$dir"
    elif [[ "$resolved" == /* ]]; then
      printf -v detail '%q resolves outside HOME to %q' "$dir" "${resolved%$'\n.'}"
    else
      continue
    fi
    details+="${details:+, }$detail"
  done
  [[ -z "$details" ]] || printf 'private state: %s' "$details"
}

PRIVATE_STATE_LOCATION_WARNED=false
warn_private_state_location() {
  # A final symlink gets the operation's existing refusal.
  [[ "$PRIVATE_STATE_LOCATION_WARNED" == false && ! -L "$1" ]] || return 0
  local warning
  warning=$(private_state_location_warning "$1")
  if [[ -n "$warning" ]]; then
    printf 'Warning: %s\n' "$warning" >&2
    PRIVATE_STATE_LOCATION_WARNED=true
  fi
}

# Describe any leftover .cleaner-stage.* staging directories sitting directly in
# the quarantine root (beside sessions) so operators can inspect and remove them
# by hand. Never treats them as sessions or deletes them automatically.
leftover_quarantine_stage_warning() {
  local quarantine_base="$1"
  [[ ! -L "$quarantine_base" && -d "$quarantine_base" ]] || return 0
  local -a leftover=()
  local entry="" stream_rc="" read_rc=0
  while read_rc=0; IFS= read -r -d '' entry || read_rc=$?; (( read_rc == 0 )); do
    if [[ -z "$entry" ]]; then
      IFS= read -r -d '' stream_rc || { read_rc=$?; stream_rc=""; }
      break
    fi
    leftover+=("$entry")
  done < <(LC_ALL=C print0_with_status find "$quarantine_base" -mindepth 1 -maxdepth 1 -name '.cleaner-stage.*' -print0 2>/dev/null)
  if (( read_rc <= 128 )) && [[ "$stream_rc" == 0 && ${#leftover[@]} -gt 0 ]]; then
    if (( ${#leftover[@]} == 1 )); then
      printf "leftover staging directory '%s' in quarantine root; inspect and remove it by hand when no cleaner run is active" "${leftover[0]}"
    else
      printf "%d leftover staging directories in quarantine root '%s' (including '%s'); inspect and remove them by hand when no cleaner run is active" \
        "${#leftover[@]}" "$quarantine_base" "${leftover[0]}"
    fi
  fi
}

warn_leftover_quarantine_stages() {
  [[ "${QUARANTINE_STAGE_WARNED:-false}" == false && ! -L "$1" && -d "$1" ]] || return 0
  local warning
  warning=$(leftover_quarantine_stage_warning "$1")
  if [[ -n "$warning" ]]; then
    printf 'Warning: %s\n' "$warning" >&2
    QUARANTINE_STAGE_WARNED=true
  fi
}

# find does not descend a symlinked start point, so a link at the quarantine
# base hides every session written through it, and an existing non-directory
# blocks quarantine. Refuse before any move or any "no sessions" report. A
# missing base is neither and stays a normal empty result.
refuse_symlinked_quarantine() {
  local quarantine_base="$1"
  warn_private_state_location "$quarantine_base"
  if [[ -L "$quarantine_base" ]]; then
    printf '%b%s%b\n' "$RED" "Error: Refusing symlinked quarantine directory '$quarantine_base'." "$NC" >&2
    return 1
  fi
  if [[ -e "$quarantine_base" && ! -d "$quarantine_base" ]]; then
    printf '%b%s%b\n' "$RED" "Error: Quarantine path '$quarantine_base' exists and is not a directory." "$NC" >&2
    return 1
  fi
  warn_leftover_quarantine_stages "$quarantine_base"
}

list_quarantine_sessions() {
  refuse_symlinked_quarantine "$HOME/.cache/linux-cleaner/quarantine" || return 1
  if [[ "$JSON_OUTPUT" == true ]]; then
    emit_list_sessions_json
    return "$?"
  fi

  local quarantine_base="$HOME/.cache/linux-cleaner/quarantine"
  local -a sessions=()
  if [[ -d "$quarantine_base" ]]; then
    if ! collect_quarantine_sessions sessions "$quarantine_base"; then
      echo "Error: Failed to enumerate quarantine sessions." >&2
      return 1
    fi
  fi
  # Empty/missing quarantine is not an error for an informational query.
  if [[ ${#sessions[@]} -eq 0 ]]; then
    echo "${YELLOW}No quarantine sessions found.${NC}"
    return 0
  fi
  local target_filter=""
  if [[ -n "${RESTORE_ONLY:-}" ]]; then
    target_filter=selected
    filter_selected_sessions sessions || return 1
    if [[ ${#sessions[@]} -eq 0 ]]; then
      printf '%s\n' "${YELLOW}No quarantine session holds a target matching '${RESTORE_ONLY_MODE} ${RESTORE_ONLY}'.${NC}"
      return 0
    fi
  fi
  echo "${BOLD}${BLUE}=== Quarantine Sessions ===${NC}"
  local session ts size mdate held problems corrupted
  cleaner_lock_held_by_other || true
  for session in "${sessions[@]}"; do
    ts=$(basename "$session")
    size=$({ du -sh "$session" 2>/dev/null || true; } | awk '{print $1}')
    mdate=$({ stat -c '%y' "$session" 2>/dev/null || true; } | cut -d'.' -f1)
    held=""
    session_is_held "$session" && held="  held"
    problems=$(quarantine_session_problem_count "$session")
    corrupted=""
    (( problems == 0 )) || corrupted="  corrupted"
    echo "  ${ts}  size=${size:-?}  date=${mdate:-?}${held}${corrupted}"
    print_session_contents "$session" "$problems" "$target_filter" || return 1
    if [[ -n "$target_filter" ]]; then
      printf '      Restore: cleaner --restore %q %s %q\n' "$ts" "$RESTORE_ONLY_MODE" "$RESTORE_ONLY"
    fi
  done
}

# Check the physical target against mountinfo before a recursive operation.
# Device numbers alone miss bind mounts. A contents-only operation may start at
# a mount point, but removing or moving the root must refuse that mount as well.
# Print the refusal reason for the caller's diagnostic or JSON preview.
check_tree_mounts() {
  local use_sudo="$1" target="$2" scope="${3:-tree}" physical="" mount point
  local -a mounts=()
  # Field 5 uses octal escapes, so one line always represents one mount point.
  # shellcheck disable=SC2016
  if ! physical=$(with_sudo "$use_sudo" realpath -m -- "$target" && printf '.') \
     || [[ "$physical" != /?*$'\n.' ]] \
     || ! mapfile -t mounts < <(with_sudo "$use_sudo" awk '{sep=0; for (i=7; i<=NF; i++) if ($i == "-") {sep=i; break} if (sep < 7 || NF < sep + 2 || $5 !~ /^\//) exit 1; print $5}' /proc/self/mountinfo && printf 'end\n') \
     || (( ${#mounts[@]} < 2 )) || [[ "${mounts[-1]}" != end ]]; then
    printf "cannot verify mount points for '%s'\n" "$target"
    return 1
  fi
  physical=${physical%$'\n.'}
  unset 'mounts[-1]'
  for mount in "${mounts[@]}"; do
    # Decode the four show_mountinfo escapes literally (\134 last so \134040 -> \040).
    point=${mount//\\040/ }
    point=${point//\\011/$'\t'}
    point=${point//\\012/$'\n'}
    point=${point//\\134/\\}
    if [[ "$point" == "$physical" && "$scope" == contents ]] && path_is_real_dir "$use_sudo" "$target"; then
      continue
    fi
    if [[ "$point" == "$physical" || "$point" == "$physical"/* ]]; then
      printf "mount point '%s' at or below '%s'\n" "$mount" "$target"
      return 1
    fi
  done
  return 0
}

check_cleanup_mounts() {
  local use_sudo="$1" target="$2" action="$3" age="$4" scope=tree
  [[ "$action" != action:* || "$action" == action:trash_expire ]] || return 0
  if has_positive_age "$age" || [[ "$TARGET_EXCLUDE_ACTIVE" == true ]]; then
    scope=contents
  fi
  check_tree_mounts "$use_sudo" "$target" "$scope"
}

# Check before unlocking anything, including during failed-copy cleanup.
# Unprivileged rm needs user-owned directories to be readable and writable.
prepare_tree_removal() {
  local use_sudo="$1" dir="$2" planned_identity="${3:-}" path_rc=0
  check_tree_mounts "$use_sudo" "$dir" >&2 || return 1
  [[ "$use_sudo" != true && ! -L "$dir" && -d "$dir" ]] || return 0
  if [[ -n "$planned_identity" ]]; then
    cleanup_target_path_unchanged false "$dir" "$planned_identity" || path_rc=$?
    if [[ "$path_rc" -eq 2 ]]; then
      return 0
    fi
    if [[ "$path_rc" -ne 0 ]]; then
      printf "  %sError: Refusing to change permissions under '%s': path changed since analysis.%s\n" "$RED" "$dir" "$NC" >&2
      return 1
    fi
  fi
  find -P "$dir" -xdev -type d -user "$(id -u)" ! -perm -u+rwx \
    -exec chmod u+rwx -- {} \; 2>/dev/null || [[ "${4:-}" != purge ]]
}

# Make user-owned directories inside a session writable without following symlinks
# (quarantining preserves e.g. 0555 modes), then delete payload entries before
# quarantine.meta so a failed purge keeps its metadata instead of corrupting the session.
_purge_quarantine_session_dir() {
  local session_dir="$1"
  # Status 2 stops the entire purge on a failed mount or enumeration recheck.
  [[ ! -L "$session_dir" && -d "$session_dir" ]] || return 2

  prepare_tree_removal false "$session_dir" "" purge || return 2

  local entry="" stream_rc="" read_rc=0 payload_failed=false
  local -a payload_entries=() manifest_entries=()
  while read_rc=0; IFS= read -r -d '' entry || read_rc=$?; (( read_rc == 0 )); do
    if [[ -z "$entry" ]]; then
      IFS= read -r -d '' stream_rc || { read_rc=$?; stream_rc=""; }
      break
    fi
    payload_entries+=("$entry")
  done < <(print0_with_status find -P "$session_dir" -mindepth 1 -maxdepth 1 ! -name quarantine.meta ! \( -name '.aged-manifest.?*' -type f \) -print0 2>/dev/null)
  [[ "$read_rc" -le 128 && "$stream_rc" == 0 ]] || return 2

  for entry in "${payload_entries[@]}"; do
    if ! rm -rf --one-file-system -- "$entry"; then
      payload_failed=true
    fi
  done
  [[ "$payload_failed" == true ]] && return 1

  if [[ -e "$session_dir/quarantine.meta" || -L "$session_dir/quarantine.meta" ]]; then
    rm -rf --one-file-system -- "$session_dir/quarantine.meta" || return 1
  fi
  stream_rc=""
  read_rc=0
  while read_rc=0; IFS= read -r -d '' entry || read_rc=$?; (( read_rc == 0 )); do
    if [[ -z "$entry" ]]; then
      IFS= read -r -d '' stream_rc || { read_rc=$?; stream_rc=""; }
      break
    fi
    manifest_entries+=("$entry")
  done < <(print0_with_status find -P "$session_dir" -mindepth 1 -maxdepth 1 -name '.aged-manifest.?*' -type f -print0 2>/dev/null)
  [[ "$read_rc" -le 128 && "$stream_rc" == 0 ]] || return 2
  for entry in "${manifest_entries[@]}"; do
    rm -f -- "$entry" || return 1
  done
  rmdir -- "$session_dir"
}

# Purge (permanently delete) quarantine sessions to reclaim the disk space that
# trash mode holds. Irreversible: purged sessions can no longer be restored. Only
# ever removes directories under the tool-owned quarantine base -- never a path
# outside it. Honors -f/--force to skip the confirmation prompt.
purge_quarantine_sessions() {
  local target="$1"
  local quarantine_base="$HOME/.cache/linux-cleaner/quarantine"
  [[ "$DRY_RUN_EXPLICIT" == true ]] || require_quarantine_lock
  # Return, not exit: inline retention must still record its failure.
  refuse_symlinked_quarantine "$quarantine_base" || return 1

  local days=""
  local max_size_spec="" max_size_bytes=0 max_size_rc=0
  local free_goal_spec="" free_goal_bytes=0 free_goal_rc=0
  local keep_count=""

  local json_preview=false
  [[ "$DRY_RUN_EXPLICIT" == true && "$JSON_OUTPUT" == true ]] && json_preview=true
  # A standalone forced --json purge (never inline retention, which has no PURGE_TARGET)
  # prints one result object on the kept stdout at every return once the selection is
  # resolved; argument errors, a held named session, lock failures and the refusals
  # before any deletion (a mount refusal, an incomplete inventory from du,
  # quarantine_size_bytes, quarantine_session_problem_count or print_session_contents)
  # print none: they exit 1 with empty stdout and delete nothing.
  local json_result=false
  [[ "${PURGE_JSON_RESULT:-false}" == true && -n "$PURGE_TARGET" && "$target" == "$PURGE_TARGET" \
     && "$DRY_RUN_EXPLICIT" != true && "$JSON_OUTPUT" == true && -n "${JSON_RESULT_FD:-}" ]] && json_result=true
  local -a purge_result_ts=() purge_result_bytes=() purge_result_failed=() held_skipped=()

  if [[ "$target" == older-than:* ]]; then
    # Age-based retention: what makes trash mode viable unattended. Without it a
    # cron '--trash --force' accumulates one session per run forever, so the tool
    # would hold the very space it claims to reclaim.
    days="${target#older-than:}"
    if [[ ! "$days" =~ ^[[:digit:]]+$ ]]; then
      echo "${RED}Error: Invalid day count in '$target'. Use older-than:<days>, e.g. older-than:30.${NC}" >&2
      exit 1
    fi
    if [[ ! -d "$quarantine_base" ]]; then
      if [[ "$json_preview" == true ]]; then
        _emit_purge_preview_json "$target" 0
      else
        echo "${YELLOW}No quarantine sessions older than ${days} day(s).${NC}"
      fi
      [[ "$json_result" != true ]] || _emit_purge_result_json "$target" || return 1
      return 0
    fi
  elif [[ "$target" == max-size:* ]]; then
    max_size_spec="${target#max-size:}"
    max_size_bytes=$(parse_size_bytes "$max_size_spec") || max_size_rc=$?
    if [[ "$max_size_rc" -eq 1 ]]; then
      echo "${RED}Error: Invalid size in '$target'. Use max-size:<size>, e.g. max-size:5G.${NC}" >&2
      exit 1
    elif [[ "$max_size_rc" -ne 0 ]]; then
      echo "${RED}Error: max-size '${max_size_spec}' in '$target' is too large.${NC}" >&2
      exit 1
    fi
    if [[ ! -d "$quarantine_base" ]]; then
      if [[ "$json_preview" == true ]]; then
        _emit_purge_preview_json "$target" 0
      else
        echo "${YELLOW}No quarantine sessions beyond the max-size:${max_size_spec} budget.${NC}"
      fi
      [[ "$json_result" != true ]] || _emit_purge_result_json "$target" || return 1
      return 0
    fi
  elif [[ "$target" == free-goal:* ]]; then
    free_goal_spec="${target#free-goal:}"
    free_goal_bytes=$(parse_size_bytes "$free_goal_spec") || free_goal_rc=$?
    if [[ "$free_goal_rc" -eq 1 ]]; then
      echo "${RED}Error: Invalid size in '$target'. Use free-goal:<size>, e.g. free-goal:20G.${NC}" >&2
      exit 1
    elif [[ "$free_goal_rc" -ne 0 ]]; then
      echo "${RED}Error: free-goal '${free_goal_spec}' in '$target' is too large.${NC}" >&2
      exit 1
    fi
    if [[ ! -d "$quarantine_base" ]]; then
      if [[ "$json_preview" == true ]]; then
        _emit_purge_preview_json "$target" 0
      else
        echo "${YELLOW}No quarantine sessions needed for free-goal:${free_goal_spec}.${NC}"
      fi
      [[ "$json_result" != true ]] || _emit_purge_result_json "$target" || return 1
      return 0
    fi
  elif [[ "$target" == keep-latest:* ]]; then
    keep_count="${target#keep-latest:}"
    local keep_n_norm="${keep_count#"${keep_count%%[!0]*}"}"
    if [[ ! "$keep_count" =~ ^[[:digit:]]+$ || -z "$keep_n_norm" ]]; then
      echo "${RED}Error: Invalid count in '$target'. Use keep-latest:<count> with a count of at least 1, e.g. keep-latest:5.${NC}" >&2
      exit 1
    fi
    if [[ ! -d "$quarantine_base" ]]; then
      if [[ "$json_preview" == true ]]; then
        _emit_purge_preview_json "$target" 0
      else
        echo "${YELLOW}No quarantine sessions beyond the newest ${keep_count}.${NC}"
      fi
      [[ "$json_result" != true ]] || _emit_purge_result_json "$target" || return 1
      return 0
    fi
  fi

  if [[ ! -d "$quarantine_base" ]]; then
    echo "${RED}Error: No quarantine directory exists at '$quarantine_base'.${NC}" >&2
    exit 1
  fi

  # Resolve the set of session directories to purge.
  local -a targets=()
  if [[ "$target" == "all" ]]; then
    if ! collect_quarantine_sessions targets "$quarantine_base"; then
      echo "Error: Failed to enumerate quarantine sessions." >&2
      return 1
    fi
    if [[ ${#targets[@]} -eq 0 ]]; then
      if [[ "$json_preview" == true ]]; then
        _emit_purge_preview_json "$target" 0
      else
        echo "${YELLOW}No quarantine sessions found.${NC}"
      fi
      [[ "$json_result" != true ]] || _emit_purge_result_json "$target" || return 1
      return 0
    fi
  elif [[ "$target" == "latest" ]]; then
    local -a all_sessions=()
    if ! collect_quarantine_sessions all_sessions "$quarantine_base" --newest-first; then
      echo "Error: Failed to enumerate quarantine sessions." >&2
      return 1
    fi
    if [[ ${#all_sessions[@]} -eq 0 ]]; then
      echo "${RED}Error: No quarantined sessions found in '$quarantine_base'.${NC}" >&2
      exit 1
    fi
    targets+=("${all_sessions[0]}")
  elif [[ "$target" == older-than:* ]]; then
    if ! collect_quarantine_sessions targets "$quarantine_base" -mtime +"$days"; then
      echo "Error: Failed to enumerate quarantine sessions." >&2
      return 1
    fi
    # Nothing old enough is a success for a cron wrapper, not an error.
    if [[ ${#targets[@]} -eq 0 ]]; then
      if [[ "$json_preview" == true ]]; then
        _emit_purge_preview_json "$target" 0
      else
        echo "${YELLOW}No quarantine sessions older than ${days} day(s).${NC}"
      fi
      [[ "$json_result" != true ]] || _emit_purge_result_json "$target" || return 1
      return 0
    fi
  elif [[ "$target" == max-size:* ]]; then
    local s sess_bytes running_bytes=0
    local -a all_sessions=() over_budget=()
    if ! collect_quarantine_sessions all_sessions "$quarantine_base" --newest-first; then
      echo "Error: Failed to enumerate quarantine sessions." >&2
      return 1
    fi
    for s in "${all_sessions[@]}"; do
      # Mounted data must not push other sessions over the purge budget.
      check_tree_mounts false "$s" >&2 || return 1
      sess_bytes=$(quarantine_size_bytes "$s") || return 1
      running_bytes=$((running_bytes + sess_bytes))
      if (( running_bytes > max_size_bytes )); then
        over_budget+=("$s")
      fi
    done
    if [[ ${#over_budget[@]} -eq 0 ]]; then
      if [[ "$json_preview" == true ]]; then
        _emit_purge_preview_json "$target" 0
      else
        echo "${YELLOW}No quarantine sessions beyond the max-size:${max_size_spec} budget.${NC}"
      fi
      [[ "$json_result" != true ]] || _emit_purge_result_json "$target" || return 1
      return 0
    fi
    local idx
    for (( idx=${#over_budget[@]}-1; idx>=0; idx-- )); do
      targets+=("${over_budget[idx]}")
    done
  elif [[ "$target" == free-goal:* ]]; then
    # Measure once; an unreadable probe is an error, never 0 free, so a failed df
    # can never authorize purging every session.
    local fg_avail fg_needed s sess_bytes idx fg_kept=false
    local -a all_sessions=()
    fg_avail=$(get_fs_avail_bytes "$quarantine_base" false)
    if [[ -z "$fg_avail" ]]; then
      echo "${RED}Error: Cannot read free space for '$quarantine_base'; no sessions were purged.${NC}" >&2
      # Return, not exit: inline --trash-free-goal retention must record its failure
      # (a standalone --purge-sessions still exits 1 through set -e).
      return 1
    fi
    # More than 18 digits cannot be compared in shell arithmetic (it would wrap
    # negative and purge sessions); any such reading is far above every goal.
    if (( ${#fg_avail} > 18 )) || (( fg_avail >= free_goal_bytes )); then
      if [[ "$json_preview" == true ]]; then
        _emit_purge_preview_json "$target" 0
      else
        local fg_avail_text="${fg_avail} B"
        (( ${#fg_avail} > 18 )) || fg_avail_text=$(format_bytes "$fg_avail")
        echo "${YELLOW}No quarantine sessions needed: ${fg_avail_text} free already meets free-goal:${free_goal_spec}.${NC}"
      fi
      [[ "$json_result" != true ]] || _emit_purge_result_json "$target" || return 1
      return 0
    fi
    if ! collect_quarantine_sessions all_sessions "$quarantine_base" --newest-first; then
      echo "Error: Failed to enumerate quarantine sessions." >&2
      return 1
    fi
    # Oldest first; held sessions are selected so the hold filter reports them in
    # held_skipped, but their sizes never count toward the goal. Apparent session
    # sizes estimate the space a purge frees. Inline --trash-free-goal retention names
    # the session this run created in PURGE_KEEP_SESSION: it neither counts nor goes.
    fg_needed=$((free_goal_bytes - fg_avail))
    for (( idx=${#all_sessions[@]}-1; idx>=0 && fg_needed>0; idx-- )); do
      s="${all_sessions[idx]}"
      if [[ -n "${PURGE_KEEP_SESSION:-}" && "${s##*/}" == "$PURGE_KEEP_SESSION" ]]; then
        fg_kept=true
        continue
      fi
      check_tree_mounts false "$s" >&2 || return 1
      targets+=("$s")
      session_is_held "$s" && continue
      sess_bytes=$(quarantine_size_bytes "$s") || return 1
      fg_needed=$((fg_needed - sess_bytes))
    done
    if (( fg_needed > 0 )); then
      local fg_note
      fg_note="Note: purging every unheld session leaves an estimated $(format_bytes "$((free_goal_bytes - fg_needed))") free, below free-goal:${free_goal_spec}."
      [[ "$fg_kept" != true ]] || fg_note="Note: purging every unheld session except this run's leaves an estimated $(format_bytes "$((free_goal_bytes - fg_needed))") free, below free-goal:${free_goal_spec}."
      if [[ "$json_preview" == true ]]; then
        echo "${YELLOW}${fg_note}${NC}" >&2
      else
        echo "${YELLOW}${fg_note}${NC}"
      fi
    fi
    if [[ ${#targets[@]} -eq 0 ]]; then
      if [[ "$json_preview" == true ]]; then
        _emit_purge_preview_json "$target" 0
      else
        echo "${YELLOW}No quarantine sessions found.${NC}"
      fi
      [[ "$json_result" != true ]] || _emit_purge_result_json "$target" || return 1
      return 0
    fi
  elif [[ "$target" == keep-latest:* ]]; then
    local -a all_sessions=() over_count=()
    if ! collect_quarantine_sessions all_sessions "$quarantine_base" --newest-first; then
      echo "Error: Failed to enumerate quarantine sessions." >&2
      return 1
    fi
    # Compare as decimal text first: a huge count must keep everything, never
    # overflow into a negative index that would purge the newest sessions.
    local idx keep_n=${keep_count#"${keep_count%%[!0]*}"}
    keep_n=${keep_n:-0}
    if [[ ${#keep_n} -le 9 ]]; then
      for (( idx=keep_n; idx<${#all_sessions[@]}; idx++ )); do
        over_count+=("${all_sessions[idx]}")
      done
    fi
    if [[ ${#over_count[@]} -eq 0 ]]; then
      if [[ "$json_preview" == true ]]; then
        _emit_purge_preview_json "$target" 0
      else
        echo "${YELLOW}No quarantine sessions beyond the newest ${keep_count}.${NC}"
      fi
      [[ "$json_result" != true ]] || _emit_purge_result_json "$target" || return 1
      return 0
    fi
    for (( idx=${#over_count[@]}-1; idx>=0; idx-- )); do
      targets+=("${over_count[idx]}")
    done
  else
    # A named session must be an immediate child of the base.
    local dir=""
    resolve_named_quarantine_session_dir "$target" dir
    targets+=("$dir")
  fi

  if [[ "$DRY_RUN_EXPLICIT" == true && "$json_preview" != true ]]; then
    echo "${BOLD}${BLUE}=== Would purge Quarantine Sessions ===${NC}"
  fi

  # A hold only ever shrinks the purge set, even under --force: bulk selectors and
  # inline retention skip held sessions (they still count toward max-size and
  # keep-latest), and a held latest or named session is refused, never replaced.
  local d mount_reason purge_status=0
  local -a unheld=()
  for d in "${targets[@]}"; do
    if ! session_is_held "$d"; then
      if mount_reason=$(check_tree_mounts false "$d"); then
        unheld+=("$d")
      else
        printf 'Error: Refusing to purge: %s.\n' "$mount_reason" >&2
        if [[ "$DRY_RUN_EXPLICIT" != true ]]; then
          OPERATION_FAILED=true
          log_operation_event --mode purge --session "${d##*/}" --outcome failed
        fi
        echo "Error: Quarantine inventory is incomplete in '$d'. Manual inspection required." >&2
        return 1
      fi
      continue
    fi
    case "$target" in
      all|older-than:*|max-size:*|free-goal:*|keep-latest:*)
        held_skipped+=("$(basename "$d")")
        if [[ "$json_preview" != true ]]; then
          echo "${YELLOW}Skipping held session $(basename "$d") (release it with --release-session $(basename "$d")).${NC}"
        fi
        ;;
      *)
        echo "${RED}Error: Quarantine session '$(basename "$d")' is held; run --release-session $(basename "$d") before purging it.${NC}" >&2
        exit 1
        ;;
    esac
  done
  if [[ ${#unheld[@]} -eq 0 ]]; then
    if [[ "$json_preview" == true ]]; then
      _emit_purge_preview_json "$target" 0 "${held_skipped[@]}" || return 1
    elif [[ "$purge_status" == 0 ]]; then
      echo "${YELLOW}No quarantine sessions to purge; every selected session is held.${NC}"
    fi
    [[ "$json_result" != true ]] || _emit_purge_result_json "$target" || return 1
    return "$purge_status"
  fi
  targets=("${unheld[@]}")

  if [[ "$json_preview" == true ]]; then
    _emit_purge_preview_json "$target" "${#targets[@]}" "${targets[@]}" "${held_skipped[@]}" || return 1
    return "$purge_status"
  fi

  # Show what will be freed -- and exactly which targets are about to be destroyed
  # -- before touching anything. This is the last thing a user sees before the
  # data is gone, so it names every item, not just the session size.
  if [[ "$DRY_RUN_EXPLICIT" != true ]]; then
    echo "${BOLD}${BLUE}=== Purge Quarantine Sessions ===${NC}"
  fi
  local ts size mdate problems corrupted
  local -A purge_bytes=()
  cleaner_lock_held_by_other || true
  for d in "${targets[@]}"; do
    ts=$(basename "$d")
    if ! size=$(du -sh -- "$d" | awk '{print $1}'); then
      echo "Error: Quarantine inventory is incomplete in '$d'. Manual inspection required." >&2
      return 1
    fi
    if [[ ( "$LOG_ENABLED" == true || "$json_result" == true ) && "$DRY_RUN_EXPLICIT" != true ]]; then
      purge_bytes["$d"]=$(quarantine_size_bytes "$d") || return 1
    fi
    mdate=$({ stat -c '%y' "$d" 2>/dev/null || true; } | cut -d'.' -f1)
    problems=$(quarantine_session_problem_count "$d" purge) || return 1
    corrupted=""
    (( problems == 0 )) || corrupted="  corrupted"
    echo "  ${ts}  size=${size:-?}  date=${mdate:-?}${corrupted}"
    print_session_contents "$d" "$problems" || return 1
  done

  [[ "$DRY_RUN_EXPLICIT" != true ]] || return "$purge_status"

  # Confirm unless forced -- purge is irreversible.
  if [[ "$FORCE" != true ]]; then
    echo -n "${RED}Permanently delete the above quarantine session(s)? This cannot be undone. [y/N]: ${NC}"
    local reply
    read_confirmation_reply reply
    if [[ ! "$reply" =~ ^[yY](es)?$ ]]; then
      echo "${YELLOW}Aborted. No sessions were purged.${NC}"
      return "$purge_status"
    fi
  fi

  local purged=0 purge_rc
  for d in "${targets[@]}"; do
    if _purge_quarantine_session_dir "$d"; then
      echo "${GREEN}Purged $(basename "$d")${NC}"
      purged=$((purged + 1))
      purge_result_ts+=("$(basename "$d")")
      purge_result_bytes+=("${purge_bytes[$d]:-0}")
      log_operation_event --mode purge --session "$(basename "$d")" --bytes "${purge_bytes[$d]:-}" --outcome success
    else
      purge_rc=$?
      echo "${RED}Error: Failed to purge '$d'.${NC}" >&2
      OPERATION_FAILED=true
      purge_status=1
      purge_result_failed+=("$(basename "$d")")
      log_operation_event --mode purge --session "$(basename "$d")" --outcome failed
      if [[ "$purge_rc" == 2 ]]; then
        [[ "$json_result" != true ]] || _emit_purge_result_json "$target" || true
        return 1
      fi
    fi
  done

  # Remove the base directory if it is now empty (mirrors restore cleanup).
  rmdir "$quarantine_base" 2>/dev/null || true

  echo "${BOLD}Purged ${purged} session(s).${NC}"
  [[ "$json_result" != true ]] || _emit_purge_result_json "$target" || return 1
  return "$purge_status"
}

# --trash-keep-days, --trash-max-size, --trash-keep-latest, and --trash-free-goal:
# retire old, over-budget, or surplus quarantine sessions at the end of every cleanup
# run, including one that had nothing to clean, so a skipped day still purges. Age runs
# first so expired sessions leave before budget sizing counts remaining sessions, then
# count retention keeps at most the newest N, and the free-space goal last purges the
# oldest remaining older sessions (never this run's). A failed purge sets OPERATION_FAILED.
apply_trash_retention() {
  if [[ -n "$TRASH_KEEP_DAYS" || -n "$TRASH_MAX_SIZE" || -n "$TRASH_KEEP_LATEST" ]] || (( TRASH_FREE_GOAL_BYTES > 0 )); then
    local failed=false provisional_report
    # Keep the target counts or skip reason if purge is killed before it returns.
    if [[ "$RESULT_REPORT_TEXT" == $'Result: incomplete (quarantine metadata)\n'* ]]; then
      provisional_report=$'Result: incomplete (quarantine metadata; retention pending)\n'"${RESULT_REPORT_TEXT#*$'\n'}"
    else
      provisional_report=$'Result: incomplete (retention pending)\nTarget result: '"${RESULT_REPORT_TEXT#Result: }"
    fi
    write_last_report_file "$provisional_report" provisional
    if [[ -n "$TRASH_KEEP_DAYS" ]]; then
      if ! purge_quarantine_sessions "older-than:$TRASH_KEEP_DAYS"; then
        failed=true
        OPERATION_FAILED=true
        RETENTION_FAILED=true
      fi
    fi
    if [[ -n "$TRASH_MAX_SIZE" ]]; then
      if ! purge_quarantine_sessions "max-size:$TRASH_MAX_SIZE"; then
        failed=true
        OPERATION_FAILED=true
        RETENTION_FAILED=true
      fi
    fi
    if [[ -n "$TRASH_KEEP_LATEST" ]]; then
      if ! purge_quarantine_sessions "keep-latest:$TRASH_KEEP_LATEST"; then
        failed=true
        OPERATION_FAILED=true
        RETENTION_FAILED=true
      fi
    fi
    if (( TRASH_FREE_GOAL_BYTES > 0 )); then
      PURGE_KEEP_SESSION=""
      # Skip paths reach here before the cleanup loop ever sets QUARANTINE_DIR.
      [[ -z "${QUARANTINE_DIR:-}" ]] || PURGE_KEEP_SESSION="${QUARANTINE_DIR##*/}"
      if ! purge_quarantine_sessions "free-goal:$TRASH_FREE_GOAL"; then
        failed=true
        OPERATION_FAILED=true
        RETENTION_FAILED=true
      fi
      PURGE_KEEP_SESSION=""
    fi
    RESULT_REPORT_TEXT+=$'\n'"Retention failed: $failed"
    printf 'Retention failed: %s\n' "$failed"
  fi
}

# Failed attempts can have pending rows, so name the session only after a verified move,
# and only while it exists: retention counts this run's session too and may have purged it.
print_undo_hint() {
  [[ "$quarantine_moved" == true ]] || return 0
  if [[ -d "$QUARANTINE_DIR" ]]; then
    status_echo "Undo: cleaner --restore ${QUARANTINE_DIR##*/}"
  else
    echo "Warning: quarantine retention already purged this run's own session ${QUARANTINE_DIR##*/}; its files cannot be restored." >&2
  fi
}

# Run CMD directly, or through sudo when USE_SUDO (arg 1) is true. Every
# privileged operation goes through here so it is written once, not twice.
# Close cleaner.lock (9), JSON output (8), and pinned quarantine fds (6, 7).
with_sudo() {
  local use_sudo="$1"
  shift
  if [[ "$use_sudo" = true ]]; then
    sudo "$@" 9>&- 8>&- 7<&- 6<&-
  else
    "$@" 9>&- 8>&- 7<&- 6<&-
  fi
}

# True when PATH exists, including a dangling symlink.
path_present() {
  with_sudo "$1" test -e "$2" || with_sudo "$1" test -L "$2"
}

# True when PATH is a directory and not a symlink to one.
path_is_real_dir() {
  with_sudo "$1" test -d "$2" && ! with_sudo "$1" test -L "$2"
}

# True when the closest existing ancestor directory of PATH lacks search (+x)
# permission, blocking unprivileged stat/lstat lookup of PATH.
path_lookup_blocked() {
  local cur="$1" parent
  while [[ "$cur" != "/" && -n "$cur" ]]; do
    parent=$(dirname -- "$cur") || return 1
    [[ "$parent" != "$cur" ]] || break
    cur="$parent"
    if [[ -e "$cur" || -L "$cur" ]]; then
      [[ -d "$cur" && ! -x "$cur" ]]
      return
    fi
  done
  return 1
}

# True when unlinking PATH from its parent requires root: either the parent is
# not writable, or it is sticky and neither parent nor PATH is owned by EUID.
_parent_blocks_unlink() {
  local path="$1" parent p_uid t_uid
  parent=$(dirname -- "$path" 2>/dev/null || echo /)
  if [[ ! -w "$parent" ]]; then
    return 0
  fi
  if [[ "$EUID" -ne 0 && -k "$parent" ]]; then
    if p_uid=$(stat -c '%u' -- "$parent" 2>/dev/null) \
       && t_uid=$(stat -c '%u' -- "$path" 2>/dev/null) \
       && [[ "$p_uid" =~ ^[0123456789]+$ && "$t_uid" =~ ^[0123456789]+$ ]]; then
      [[ "$p_uid" -ne "$EUID" && "$t_uid" -ne "$EUID" ]]
      return
    fi
    [[ ! -O "$parent" && ! -O "$path" ]]
    return
  fi
  return 1
}

# True when PATH is a sticky directory the user does not own: the user may only
# remove their own entries there (-w alone reads true on a 1777 directory), so
# cleaning it needs root. The owner of a sticky directory may remove anything in it.
_sticky_dir_target_needs_root() {
  local path="$1" d_uid
  [[ "$EUID" -ne 0 && -d "$path" && -k "$path" ]] || return 1
  if d_uid=$(stat -c '%u' -- "$path" 2>/dev/null) && [[ "$d_uid" =~ ^[0123456789]+$ ]]; then
    [[ "$d_uid" -ne "$EUID" ]]
    return
  fi
  [[ ! -O "$path" ]]
}

# True when any existing ancestor of PATH (above PATH itself up to /) is a
# symlink or not a directory. Recorded original paths are canonical physical
# paths, so a symlinked or non-directory ancestor indicates the hierarchy above
# the destination was replaced after quarantine. Sets RESTORE_ANCESTOR_CONFLICT
# to the offending ancestor path.
restore_ancestor_conflict() {
  local use_sudo="$1" cur
  RESTORE_ANCESTOR_CONFLICT=""
  strip_trailing_slashes_to cur "$2"
  if [[ "$use_sudo" == true ]]; then
    # One root process walks the whole chain: privileged restores and quarantine
    # moves re-check it before every file, and a sudo call per level is slow.
    # shellcheck disable=SC2016
    if ! RESTORE_ANCESTOR_CONFLICT=$(with_sudo true bash -c '
      cur=$1
      while [[ "$cur" == /?* ]]; do
        cur=${cur%/*}
        [[ -n "$cur" ]] || break
        if [[ -L "$cur" ]] || [[ -e "$cur" && ! -d "$cur" ]]; then
          printf "%s" "$cur"
          break
        fi
      done' _ "$cur"); then
      # A probe that could not run proves nothing: fail closed, naming the path.
      RESTORE_ANCESTOR_CONFLICT="$cur"
      return 0
    fi
    [[ -n "$RESTORE_ANCESTOR_CONFLICT" ]]
    return
  fi
  while [[ "$cur" == /?* ]]; do
    cur=${cur%/*}
    [[ -n "$cur" ]] || break
    if [[ -L "$cur" ]] || [[ -e "$cur" && ! -d "$cur" ]]; then
      RESTORE_ANCESTOR_CONFLICT="$cur"
      return 0
    fi
  done
  return 1
}

# True when a quarantined source path escapes SESSION_DIR, traverses a symlink
# or non-directory ancestor, or (unless ALLOW_LEAF_LINK is true) is itself a
# symlink. Sets RESTORE_SRC_CONFLICT to the offending path.
restore_source_conflict() {
  local use_sudo="$1" session_dir="$2" src="$3" allow_leaf_link="${4:-false}"
  local clean_dir="" clean_src=""
  RESTORE_SRC_CONFLICT=""
  strip_trailing_slashes_to clean_dir "$session_dir"
  clean_src="$src"
  while [[ "$clean_src" == */ || "$clean_src" == */. ]]; do
    clean_src="${clean_src%/}"
    clean_src="${clean_src%/.}"
  done
  if [[ -z "$clean_dir" || "$clean_dir" == "/" || "$clean_src" != "$clean_dir/"?* ]] \
     || [[ "$clean_src" == */. || "$clean_src" == */./* || "$clean_src" == */.. || "$clean_src" == */../* ]]; then
    RESTORE_SRC_CONFLICT="$src"
    return 0
  fi
  if restore_ancestor_conflict "$use_sudo" "$clean_src"; then
    RESTORE_SRC_CONFLICT="$RESTORE_ANCESTOR_CONFLICT"
    return 0
  fi
  if _quarantine_path_in_pinned_session "$clean_dir"; then
    if [[ "$use_sudo" == true ]]; then
      if ! quarantine_dir_safe true "$clean_dir"; then
        RESTORE_SRC_CONFLICT="$clean_dir"
        return 0
      fi
    elif ! _quarantine_session_identity_ok; then
      RESTORE_SRC_CONFLICT="$clean_dir"
      return 0
    fi
  fi
  if [[ "$allow_leaf_link" != true ]] && with_sudo "$use_sudo" test -L "$clean_src"; then
    RESTORE_SRC_CONFLICT="$clean_src"
    return 0
  fi
  return 1
}

# True when PATH has no symlinked or non-directory ancestor and is not itself a
# symlink (unless ALLOW_LEAF_LINK is true), verified as root when USE_SUDO is true.
_restore_cleanup_path_safe() {
  local use_sudo="$1" clean_path="" allow_leaf_link="${3:-false}" RESTORE_ANCESTOR_CONFLICT=""
  strip_trailing_slashes_to clean_path "$2"
  [[ -n "$clean_path" ]] || return 1
  ! restore_ancestor_conflict "$use_sudo" "$clean_path" \
    && { [[ "$allow_leaf_link" == true ]] || ! with_sudo "$use_sudo" test -L "$clean_path"; }
}

# Verify every ancestor of DIR and create missing components one by one with
# umask 077 and mkdir -- (no mkdir -p), refusing any symlink or non-directory
# component. Returns 0 on success (setting RESTORE_MKDIR_CREATED=true iff DIR
# itself was newly created and populating RESTORE_MKDIR_CREATED_DIRS with every
# newly created component in creation order), 2 on symlink/non-directory
# conflict (setting RESTORE_ANCESTOR_CONFLICT), or 1 on other mkdir failure.
# On failure, components it already created are pruned while empty and
# RESTORE_MKDIR_CREATED_DIRS is cleared.
_restore_mkdir_components() {
  local use_sudo="$1" target=""
  RESTORE_ANCESTOR_CONFLICT=""
  RESTORE_MKDIR_CREATED=false
  RESTORE_MKDIR_CREATED_DIRS=()
  strip_trailing_slashes_to target "$2"
  if [[ -z "$target" || "$target" != /* ]]; then
    RESTORE_ANCESTOR_CONFLICT="$2"
    return 2
  fi
  [[ "$target" == "/" ]] && return 0
  if [[ "$use_sudo" == true ]]; then
    # One root process checks all ancestors and creates missing components
    # without following symlinks (single line so MOCK_SUDO_LOG stays 1 line/call).
    local tag="" val="" stream_rc="" read_rc=0 created_last=false
    # shellcheck disable=SC2016
    while read_rc=0; IFS= read -r -d '' tag || read_rc=$?; (( read_rc == 0 )); do
      if [[ -z "$tag" ]]; then
        IFS= read -r -d '' stream_rc || { read_rc=$?; stream_rc=""; }
        break
      fi
      IFS= read -r -d '' val || { read_rc=$?; break; }
      case "$tag" in
        C) RESTORE_MKDIR_CREATED_DIRS+=("$val") ;;
        L) created_last=true ;;
        X) RESTORE_ANCESTOR_CONFLICT="$val" ;;
      esac
    done < <(
      exec 9>&- 8>&- 7<&- 6<&-
      print0_with_status with_sudo true bash -c 'umask 077; target=$1; rest=${target#/}; cur=""; created=0; while [[ -n "$rest" ]]; do if [[ "$rest" == */* ]]; then comp=${rest%%/*}; rest=${rest#*/}; else comp=$rest; rest=""; fi; [[ -n "$comp" && "$comp" != "." ]] || continue; if [[ "$comp" == ".." ]]; then printf "X\0%s\0" "$target"; exit 2; fi; cur="$cur/$comp"; if [[ -L "$cur" ]]; then printf "X\0%s\0" "$cur"; exit 2; elif [[ -d "$cur" ]]; then created=0; elif [[ -e "$cur" ]]; then printf "X\0%s\0" "$cur"; exit 2; else if ! mkdir -- "$cur"; then if [[ -L "$cur" ]] || [[ -e "$cur" && ! -d "$cur" ]]; then printf "X\0%s\0" "$cur"; exit 2; fi; exit 1; fi; printf "C\0%s\0" "$cur"; created=1; fi; done; if [[ "$created" -eq 1 ]]; then printf "L\0%s\0" "1"; fi; exit 0' _ "$target"
    )
    if [[ "$read_rc" -le 128 && "$stream_rc" =~ ^[[:digit:]]+$ ]]; then
      if [[ "$stream_rc" -eq 0 ]]; then
        [[ "$created_last" == true ]] && RESTORE_MKDIR_CREATED=true
        return 0
      elif [[ "$stream_rc" -eq 2 ]]; then
        [[ ${#RESTORE_MKDIR_CREATED_DIRS[@]} -gt 0 ]] && _prune_pending_leaf_dirs true RESTORE_MKDIR_CREATED_DIRS
        RESTORE_MKDIR_CREATED_DIRS=()
        [[ -n "$RESTORE_ANCESTOR_CONFLICT" ]] || RESTORE_ANCESTOR_CONFLICT="$target"
        return 2
      fi
    fi
    [[ ${#RESTORE_MKDIR_CREATED_DIRS[@]} -gt 0 ]] && _prune_pending_leaf_dirs true RESTORE_MKDIR_CREATED_DIRS
    RESTORE_MKDIR_CREATED_DIRS=()
    return 1
  fi

  local rest="${target#/}" cur="" comp="" created=0
  while [[ -n "$rest" ]]; do
    if [[ "$rest" == */* ]]; then
      comp="${rest%%/*}"
      rest="${rest#*/}"
    else
      comp="$rest"
      rest=""
    fi
    [[ -n "$comp" && "$comp" != "." ]] || continue
    if [[ "$comp" == ".." ]]; then
      RESTORE_ANCESTOR_CONFLICT="$target"
      _prune_pending_leaf_dirs false RESTORE_MKDIR_CREATED_DIRS
      RESTORE_MKDIR_CREATED_DIRS=()
      return 2
    fi
    cur="$cur/$comp"
    if [[ -L "$cur" ]]; then
      RESTORE_ANCESTOR_CONFLICT="$cur"
      _prune_pending_leaf_dirs false RESTORE_MKDIR_CREATED_DIRS
      RESTORE_MKDIR_CREATED_DIRS=()
      return 2
    elif [[ -d "$cur" ]]; then
      created=0
    elif [[ -e "$cur" ]]; then
      RESTORE_ANCESTOR_CONFLICT="$cur"
      _prune_pending_leaf_dirs false RESTORE_MKDIR_CREATED_DIRS
      RESTORE_MKDIR_CREATED_DIRS=()
      return 2
    else
      if ! (umask 077; mkdir -- "$cur"); then
        if [[ -L "$cur" ]] || [[ -e "$cur" && ! -d "$cur" ]]; then
          RESTORE_ANCESTOR_CONFLICT="$cur"
          _prune_pending_leaf_dirs false RESTORE_MKDIR_CREATED_DIRS
          RESTORE_MKDIR_CREATED_DIRS=()
          return 2
        fi
        _prune_pending_leaf_dirs false RESTORE_MKDIR_CREATED_DIRS
        RESTORE_MKDIR_CREATED_DIRS=()
        return 1
      fi
      RESTORE_MKDIR_CREATED_DIRS+=("$cur")
      created=1
    fi
  done
  [[ "$created" -eq 1 ]] && RESTORE_MKDIR_CREATED=true
  return 0
}

# One root call per aged file: verify source confinement, destination root and
# ancestors, walk/create intermediate directories component-by-component without
# mkdir -p, and inspect the destination leaf. Appends newly created directories
# to AGED_PREP_CREATED, sets RESTORE_PREP_CONFLICT on refusal, and returns:
#   0  ready for mv -T
#   10 source escapes session or traverses a symlink/non-directory
#   11 destination root or ancestor is a symlink or not a directory
#   12 intermediate destination component is a symlink
#   13 intermediate destination component exists and is not a directory
#   14 destination leaf is a symlink
#   15 destination leaf exists (not a symlink)
#   16 mkdir failed
#   17 source link count is not verifiably one
_aged_restore_prepare_privileged() {
  local restore_dir="$1" src_path="$2" file="$3" clean_aged_orig="$4" file_rel="$5" dest_file="$6"
  local prep_tag="" prep_val="" prep_rc="" read_rc=0 pin_check=""
  RESTORE_PREP_CONFLICT=""
  AGED_PREP_CREATED=()
  if _quarantine_path_in_pinned_session "$restore_dir"; then
    pin_check="[[ -d \"\$clean_dir\" && ! -L \"\$clean_dir\" && \"\$(LC_ALL=C stat -c '%d:%i' -- \"\$clean_dir\" 2>/dev/null)\" == '${_QUARANTINE_SESSION_ID}' ]] || { printf 'E\\0%s\\0' \"\$clean_dir\"; exit 10; }; q_root=\${clean_dir%/*}; [[ -d \"\$q_root\" && ! -L \"\$q_root\" && \"\$(LC_ALL=C stat -c '%d:%i' -- \"\$q_root\" 2>/dev/null)\" == '${_QUARANTINE_BASE_ID}' ]] || { printf 'E\\0%s\\0' \"\$q_root\"; exit 10; }; "
  fi
  # shellcheck disable=SC2016
  while read_rc=0; IFS= read -r -d '' prep_tag || read_rc=$?; (( read_rc == 0 )); do
    if [[ -z "$prep_tag" ]]; then
      IFS= read -r -d '' prep_rc || { read_rc=$?; prep_rc=""; }
      break
    fi
    IFS= read -r -d '' prep_val || { read_rc=$?; break; }
    case "$prep_tag" in
      C) AGED_PREP_CREATED+=("$prep_val") ;;
      E) RESTORE_PREP_CONFLICT="$prep_val" ;;
    esac
  done < <(print0_with_status with_sudo true bash -c 'clean_dir=$1; clean_src_root=$2; file=$3; aged_root=$4; file_rel=$5; dest_file=$6; clean_src=$file; while [[ "$clean_src" == */ || "$clean_src" == */. ]]; do clean_src=${clean_src%/}; clean_src=${clean_src%/.}; done; if [[ -z "$clean_dir" || "$clean_dir" == "/" || "$clean_src" != "$clean_dir/"?* || "$clean_src" != "$clean_src_root/"?* ]] || [[ "$clean_src" == */. || "$clean_src" == */./* || "$clean_src" == */.. || "$clean_src" == */../* ]]; then printf "E\0%s\0" "$file"; exit 10; fi; cur=$clean_src; while [[ "$cur" == /?* ]]; do cur=${cur%/*}; [[ -n "$cur" ]] || break; if [[ -L "$cur" ]] || [[ -e "$cur" && ! -d "$cur" ]]; then printf "E\0%s\0" "$cur"; exit 10; fi; done; '"${pin_check}"'links=$(stat -c %h -- "$file") && [[ "$links" == 1 ]] || exit 17; cur=$aged_root; if [[ -L "$cur" ]] || [[ ! -d "$cur" ]]; then printf "E\0%s\0" "$cur"; exit 11; fi; while [[ "$cur" == /?* ]]; do cur=${cur%/*}; [[ -n "$cur" ]] || break; if [[ -L "$cur" ]] || [[ -e "$cur" && ! -d "$cur" ]]; then printf "E\0%s\0" "$cur"; exit 11; fi; done; umask 077; if [[ "$file_rel" == */* ]]; then rel_dir=${file_rel%/*}; cur=$aged_root; while [[ -n "$rel_dir" ]]; do if [[ "$rel_dir" == */* ]]; then part=${rel_dir%%/*}; rel_dir=${rel_dir#*/}; else part=$rel_dir; rel_dir=""; fi; [[ -n "$part" && "$part" != "." ]] || continue; if [[ "$part" == ".." ]]; then printf "E\0%s\0" "$cur/$part"; exit 11; fi; cur="$cur/$part"; if [[ -L "$cur" ]]; then printf "E\0%s\0" "$cur"; exit 12; elif [[ -d "$cur" ]]; then continue; elif [[ -e "$cur" ]]; then printf "E\0%s\0" "$cur"; exit 13; else if ! mkdir -- "$cur"; then if [[ -L "$cur" ]]; then printf "E\0%s\0" "$cur"; exit 12; elif [[ -e "$cur" && ! -d "$cur" ]]; then printf "E\0%s\0" "$cur"; exit 13; fi; printf "E\0%s\0" "$cur"; exit 16; fi; printf "C\0%s\0" "$cur"; fi; done; fi; if [[ -L "$dest_file" ]]; then printf "E\0%s\0" "$dest_file"; exit 14; elif [[ -e "$dest_file" ]]; then printf "E\0%s\0" "$dest_file"; exit 15; fi; exit 0' _ "$restore_dir" "$src_path" "$file" "$clean_aged_orig" "$file_rel" "$dest_file")
  [[ "$read_rc" -le 128 && "$prep_rc" =~ ^[[:digit:]]+$ ]] || return 1
  return "$prep_rc"
}

# True when DEST (arg 2) and every entry beneath it match SRC (arg 3) in entry
# type, symlink target, and exact regular-file bytes, so DEST is a provably
# redundant partial copy. Fails closed on missing entries, differing bytes or
# types, special files, unreadable entries, mount points, or symlinked paths.
partial_copy_still_in_source() {
  local use_sudo="$1" dest="$2" src="$3" allow_leaf_link="${4:-false}" script=""
  while [[ "$dest" == */ || "$dest" == */. ]]; do
    dest=${dest%/}
    dest=${dest%/.}
  done
  while [[ "$src" == */ || "$src" == */. ]]; do
    src=${src%/}
    src=${src%/.}
  done
  [[ -n "$dest" && "$dest" == /* && "$dest" != "/" \
     && "$dest" != */.. && "$dest" != */../* \
     && -n "$src" && "$src" == /* && "$src" != "/" \
     && "$src" != */.. && "$src" != */../* \
     && "$dest" != "$src" ]] || return 1
  _restore_cleanup_path_safe "$use_sudo" "$dest" "$allow_leaf_link" || return 1
  _restore_cleanup_path_safe "$use_sudo" "$src" "$allow_leaf_link" || return 1
  if [[ "$allow_leaf_link" != true ]] || ! with_sudo "$use_sudo" test -L "$dest"; then
    check_tree_mounts "$use_sudo" "$dest" >/dev/null 2>&1 || return 1
    check_tree_mounts "$use_sudo" "$src" >/dev/null 2>&1 || return 1
  fi
  # shellcheck disable=SC2016
  {
    script='dest=$1; src=$2; allow_link=$3; printf -v nl "\n"; '
    script+='for p in "$dest" "$src"; do '
    script+='cur=$p; while [[ "$cur" == /?* ]]; do cur=${cur%/*}; [[ -n "$cur" ]] || break; '
    script+='if [[ -L "$cur" ]] || [[ -e "$cur" && ! -d "$cur" ]]; then exit 1; fi; done; done; '
    script+='if [[ "$allow_link" == true && -L "$dest" ]]; then '
    script+='[[ -L "$src" ]] || exit 1; '
    script+='dp=${dest%/*}; sp=${src%/*}; [[ -n "$dp" ]] || dp=/; [[ -n "$sp" ]] || sp=/; '
    script+='dp_real=$(realpath -e -- "$dp" 2>/dev/null && printf ".") || exit 1; dp_real=${dp_real%.}; dp_real=${dp_real%"$nl"}; '
    script+='sp_real=$(realpath -e -- "$sp" 2>/dev/null && printf ".") || exit 1; sp_real=${sp_real%.}; sp_real=${sp_real%"$nl"}; '
    script+='dest_real="${dp_real%/}/${dest##*/}"; src_real="${sp_real%/}/${src##*/}"; '
    script+='[[ "$dest_real" != "$src_real" ]] || exit 1; '
    script+='dest_id=$(LC_ALL=C stat -c "%d:%i" -- "$dest" 2>/dev/null) || exit 1; '
    script+='src_id=$(LC_ALL=C stat -c "%d:%i" -- "$src" 2>/dev/null) || exit 1; '
    script+='[[ -n "$dest_id" && "$dest_id" != "$src_id" ]] || exit 1; '
    script+='dl=$(readlink -- "$dest" 2>/dev/null && printf ".") || exit 1; '
    script+='sl=$(readlink -- "$src" 2>/dev/null && printf ".") || exit 1; '
    script+='[[ "$dl" == "$sl" ]]; exit $?; fi; '
    script+='for p in "$dest" "$src"; do [[ ! -L "$p" && -e "$p" ]] || exit 1; done; '
    script+='dest_real=$(realpath -e -- "$dest" 2>/dev/null && printf ".") || exit 1; '
    script+='dest_real=${dest_real%.}; dest_real=${dest_real%"$nl"}; '
    script+='src_real=$(realpath -e -- "$src" 2>/dev/null && printf ".") || exit 1; '
    script+='src_real=${src_real%.}; src_real=${src_real%"$nl"}; '
    script+='[[ "$dest_real" == /* && "$dest_real" != "/" && "$src_real" == /* && "$src_real" != "/" ]] || exit 1; '
    script+='[[ "$dest_real" != "$src_real" && "$dest_real" != "$src_real/"* && "$src_real" != "$dest_real/"* ]] || exit 1; '
    script+='dest_id=$(LC_ALL=C stat -c "%d:%i" -- "$dest" 2>/dev/null) || exit 1; '
    script+='src_id=$(LC_ALL=C stat -c "%d:%i" -- "$src" 2>/dev/null) || exit 1; '
    script+='[[ -n "$dest_id" && "$dest_id" != "$src_id" ]] || exit 1; '
    script+='if [[ ! -L "$dest" && -f "$dest" ]]; then '
    script+='[[ ! -L "$src" && -f "$src" ]] && cmp -s -- "$dest" "$src" 2>/dev/null; exit $?; fi; '
    script+='[[ ! -L "$dest" && -d "$dest" && ! -L "$src" && -d "$src" ]] || exit 1; '
    script+='stream_rc=""; read_rc=0; '
    script+='while read_rc=0; IFS= read -r -d "" entry || read_rc=$?; (( read_rc == 0 )); do '
    script+='if [[ -z "$entry" ]]; then IFS= read -r -d "" stream_rc || { read_rc=$?; stream_rc=""; }; break; fi; '
    script+='[[ "$entry" == "$dest/"?* ]] || exit 1; rel=${entry#"$dest"/}; src_entry="$src/$rel"; '
    script+='cur=$dest; rest=$rel; while [[ "$rest" == */* ]]; do comp=${rest%%/*}; rest=${rest#*/}; '
    script+='cur="$cur/$comp"; [[ ! -L "$cur" && -d "$cur" ]] || exit 1; done; '
    script+='cur=$src; rest=$rel; while [[ "$rest" == */* ]]; do comp=${rest%%/*}; rest=${rest#*/}; '
    script+='cur="$cur/$comp"; [[ ! -L "$cur" && -d "$cur" ]] || exit 1; done; '
    script+='if [[ -L "$entry" ]]; then [[ -L "$src_entry" ]] || exit 1; '
    script+='dl=$(readlink -- "$entry" 2>/dev/null && printf ".") || exit 1; '
    script+='sl=$(readlink -- "$src_entry" 2>/dev/null && printf ".") || exit 1; '
    script+='[[ "$dl" == "$sl" ]] || exit 1; '
    script+='elif [[ ! -L "$entry" && -d "$entry" ]]; then [[ ! -L "$src_entry" && -d "$src_entry" ]] || exit 1; '
    script+='elif [[ ! -L "$entry" && -f "$entry" ]]; then [[ ! -L "$src_entry" && -f "$src_entry" ]] || exit 1; '
    script+='cmp -s -- "$entry" "$src_entry" 2>/dev/null || exit 1; '
    script+='else exit 1; fi; '
    script+='done < <(rc=0; find -P "$dest" -xdev -mindepth 1 -print0 2>/dev/null || rc=$?; printf "\0%s\0" "$rc"); '
    script+='[[ "$read_rc" -le 128 && "$stream_rc" == 0 ]]'
  }
  with_sudo "$use_sudo" bash -c "$script" _ "$dest" "$src" "$allow_leaf_link"
}

# Shared Python 3 helper for pinning the physical quarantine base and session
# directory by O_DIRECTORY|O_NOFOLLOW descriptors across metadata staging,
# sidecar manifest I/O, atomic replacement, and safe non-recursive retirement.
# Subcommands:
#   pin-base BASE_PHYS
#   check-base-fd BASE_ID BASE_PHYS [PROC_OK]           (fd 6 = base_fd)
#   mkdir-session BASE_ID SESSION_NAME                  (fd 6 = base_fd)
#   pin-session BASE_ID SESSION_NAME                    (fd 6 = base_fd)
#   check-session-fd BASE_ID SESS_ID NAME PATH [PROC_OK] (fd 6 = base_fd, fd 7 = sess_fd)
#   stage-meta BASE_ID SESS_ID NAME LINE                (fd 6 = base_fd, fd 7 = sess_fd)
#   write-manifest BASE_ID SESS_ID NAME MANIFEST_NAME   (fd 6 = base_fd, fd 7 = sess_fd)
#   read-manifest BASE_ID SESS_ID NAME MANIFEST_NAME DIGEST (fd 6 = base_fd, fd 7 = sess_fd)
#   read-manifest-path PATH DIGEST
#   unlink-manifest BASE_ID SESS_ID NAME MANIFEST_NAME  (fd 6 = base_fd, fd 7 = sess_fd)
#   replace-meta BASE_ID SESS_ID NAME TMP_ID SRC DST    (fd 6 = base_fd, fd 7 = sess_fd)
#   retire-session BASE_ID SESS_ID NAME                 (fd 6 = base_fd, fd 7 = sess_fd)
#   rmdir-base BASE_ID BASE_PHYS                        (fd 6 = base_fd)
# shellcheck disable=SC2016,SC2089
readonly _QUARANTINE_SESSION_PY='import ctypes, errno, hashlib, os, secrets, signal, stat, sys
def _parse_id(text):
  parts = text.split(":")
  if len(parts) != 2 or not parts[0].isdigit() or not parts[1].isdigit():
    raise ValueError("invalid dev:ino")
  return int(parts[0]), int(parts[1])
def _valid_name(name):
  return bool(name) and b"/" not in name and b"\x00" not in name and name not in (b".", b"..")
def _is_aged_manifest_name(name):
  return _valid_name(name) and name.startswith(b".aged-manifest.") and len(name) > len(b".aged-manifest.")
def _is_known_meta(name):
  return name in (b"quarantine.meta", b".hold") or _is_aged_manifest_name(name)
def _is_hex64(text):
  return len(text) == 64 and all(c in "0123456789abcdef" for c in text)
def _read_checked_manifest_fd(mfd, exp_digest):
  mst = os.fstat(mfd)
  if not stat.S_ISREG(mst.st_mode):
    return None
  h = hashlib.sha256()
  buf = bytearray()
  while True:
    chunk = os.read(mfd, 65536)
    if not chunk:
      break
    h.update(chunk)
    buf.extend(chunk)
  if not buf or buf[0] == 0 or buf[-1] != 0 or b"\x00\x00" in buf:
    return None
  if h.hexdigest() != exp_digest:
    return None
  return buf
def _open_dir_walk(path, require_ro_leaf=False):
  if not path.startswith(b"/"):
    raise OSError(errno.EINVAL, "path must be absolute")
  parts = []
  for comp in path.split(b"/"):
    if not comp or comp == b".":
      continue
    if comp == b"..":
      raise OSError(errno.EINVAL, "path contains parent directory reference")
    parts.append(comp)
  o_path = getattr(os, "O_PATH", 0o10000000)
  flags_ro = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC
  flags_path = o_path | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC
  try:
    cur = os.open(b"/", flags_ro)
  except PermissionError:
    if require_ro_leaf and not parts:
      raise
    cur = os.open(b"/", flags_path)
  try:
    for idx, comp in enumerate(parts):
      is_last = idx == len(parts) - 1
      try:
        nxt = os.open(comp, flags_ro, dir_fd=cur)
      except PermissionError:
        if require_ro_leaf and is_last:
          raise
        nxt = os.open(comp, flags_path, dir_fd=cur)
      except OSError as exc:
        if exc.errno == errno.ENOTDIR:
          lst = None
          try:
            lst = os.lstat(comp, dir_fd=cur)
          except OSError:
            pass
          if lst is not None and stat.S_ISLNK(lst.st_mode):
            raise OSError(errno.ELOOP, os.strerror(errno.ELOOP)) from None
        raise
      old, cur = cur, nxt
      os.close(old)
  except BaseException:
    try:
      os.close(cur)
    except OSError:
      pass
    raise
  return cur
def _make_rename_noreplace():
  RENAME_NOREPLACE = 1
  try:
    libc = ctypes.CDLL(None, use_errno=True)
  except OSError:
    return None
  r2 = getattr(libc, "renameat2", None)
  if r2 is not None:
    r2.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint]
    r2.restype = ctypes.c_int
    def _call(ofd, op, nfd, np):
      ctypes.set_errno(0)
      if r2(ofd, op, nfd, np, RENAME_NOREPLACE) == 0:
        return 0
      return ctypes.get_errno() or errno.EIO
    return _call
  nr = {
    "x86_64": 316, "amd64": 316,
    "aarch64": 276, "arm64": 276, "riscv64": 276, "loongarch64": 276,
    "i386": 353, "i686": 353,
    "armv7l": 382, "armv6l": 382,
    "ppc64le": 357, "ppc64": 357, "ppc": 357,
    "s390x": 347,
  }.get(os.uname().machine)
  sc = getattr(libc, "syscall", None)
  if nr is None or sc is None:
    return None
  sc.argtypes = [ctypes.c_long, ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint]
  sc.restype = ctypes.c_long
  def _call(ofd, op, nfd, np):
    ctypes.set_errno(0)
    if sc(nr, ofd, op, nfd, np, RENAME_NOREPLACE) == 0:
      return 0
    return ctypes.get_errno() or errno.EIO
  return _call
def _verify_pinned(exp_base, exp_sess, name):
  if not _valid_name(name):
    return None, None
  bst = os.fstat(6)
  sst = os.fstat(7)
  if not stat.S_ISDIR(bst.st_mode) or (bst.st_dev, bst.st_ino) != exp_base:
    return None, None
  if not stat.S_ISDIR(sst.st_mode) or (sst.st_dev, sst.st_ino) != exp_sess:
    return None, None
  cur = os.lstat(name, dir_fd=6)
  if not stat.S_ISDIR(cur.st_mode) or (cur.st_dev, cur.st_ino) != exp_sess:
    return None, None
  return bst, sst
def _main():
  args = sys.argv[1:]
  if not args:
    sys.exit(1)
  cmd = args[0]
  flags_ro = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC
  if cmd == "pin-base" and len(args) == 2:
    try:
      fd = _open_dir_walk(os.fsencode(args[1]), require_ro_leaf=True)
    except OSError as exc:
      if exc.errno == errno.ELOOP:
        sys.exit(2)
      if exc.errno in (errno.ENOENT, errno.ENOTDIR):
        sys.exit(3)
      sys.exit(1)
    try:
      st = os.fstat(fd)
    finally:
      os.close(fd)
    sys.stdout.write(f"{st.st_dev}:{st.st_ino}")
    sys.exit(0)
  if cmd == "check-base-fd" and len(args) in (3, 4):
    try:
      exp_base = _parse_id(args[1])
      base_phys = os.fsencode(args[2])
      proc_ok = args[3] != "0" if len(args) == 4 else True
      bst = os.fstat(6)
      if not stat.S_ISDIR(bst.st_mode) or (bst.st_dev, bst.st_ino) != exp_base:
        sys.exit(1)
      if proc_ok and os.readlink(b"/proc/self/fd/6") != base_phys:
        sys.exit(1)
      lst = os.lstat(base_phys)
      if stat.S_ISLNK(lst.st_mode):
        sys.exit(2)
      if not stat.S_ISDIR(lst.st_mode) or (lst.st_dev, lst.st_ino) != exp_base:
        sys.exit(1)
      sys.exit(0)
    except (OSError, ValueError):
      sys.exit(1)
  if cmd == "check-session-fd" and len(args) in (5, 6):
    try:
      exp_base = _parse_id(args[1])
      exp_sess = _parse_id(args[2])
      name = os.fsencode(args[3])
      sess_path = os.fsencode(args[4])
      proc_ok = args[5] != "0" if len(args) == 6 else True
      bst, sst = _verify_pinned(exp_base, exp_sess, name)
      if bst is None or sst is None:
        sys.exit(1)
      if proc_ok and os.readlink(b"/proc/self/fd/7") != sess_path:
        sys.exit(1)
      lst = os.lstat(sess_path)
      if stat.S_ISLNK(lst.st_mode):
        sys.exit(2)
      if not stat.S_ISDIR(lst.st_mode) or (lst.st_dev, lst.st_ino) != exp_sess:
        sys.exit(1)
      sys.exit(0)
    except (OSError, ValueError):
      sys.exit(1)
  if cmd == "mkdir-session" and len(args) == 3:
    try:
      exp_base = _parse_id(args[1])
      name = os.fsencode(args[2])
      if not _valid_name(name):
        sys.exit(1)
      bst = os.fstat(6)
      if not stat.S_ISDIR(bst.st_mode) or (bst.st_dev, bst.st_ino) != exp_base:
        sys.exit(1)
      try:
        os.mkdir(name, 0o700, dir_fd=6)
      except FileExistsError:
        sys.exit(17)
      sfd = os.open(name, flags_ro, dir_fd=6)
      try:
        sst = os.fstat(sfd)
        if sst.st_uid != os.geteuid() or (stat.S_IMODE(sst.st_mode) & 0o077) != 0 or sst.st_dev != bst.st_dev:
          sys.exit(1)
      finally:
        os.close(sfd)
      sys.stdout.write(f"{sst.st_dev}:{sst.st_ino}")
      sys.exit(0)
    except (OSError, ValueError):
      sys.exit(1)
  if cmd == "pin-session" and len(args) == 3:
    try:
      exp_base = _parse_id(args[1])
      name = os.fsencode(args[2])
      if not _valid_name(name):
        sys.exit(1)
      bst = os.fstat(6)
      if not stat.S_ISDIR(bst.st_mode) or (bst.st_dev, bst.st_ino) != exp_base:
        sys.exit(1)
      try:
        sfd = os.open(name, flags_ro, dir_fd=6)
      except OSError as exc:
        if exc.errno == errno.ENOTDIR:
          lst = None
          try:
            lst = os.lstat(name, dir_fd=6)
          except OSError:
            pass
          if lst is not None and stat.S_ISLNK(lst.st_mode):
            sys.exit(2)
        raise
      try:
        sst = os.fstat(sfd)
      finally:
        os.close(sfd)
      sys.stdout.write(f"{sst.st_dev}:{sst.st_ino}")
      sys.exit(0)
    except OSError as exc:
      if exc.errno == errno.ELOOP:
        sys.exit(2)
      if exc.errno in (errno.ENOENT, errno.ENOTDIR):
        sys.exit(3)
      sys.exit(1)
    except ValueError:
      sys.exit(1)
  if cmd == "stage-meta" and len(args) == 5:
    write_started = False
    try:
      exp_base = _parse_id(args[1])
      exp_sess = _parse_id(args[2])
      name = os.fsencode(args[3])
      data = os.fsencode(args[4])
      if not data:
        sys.exit(2)
      bst, sst = _verify_pinned(exp_base, exp_sess, name)
      if bst is None or sst is None:
        sys.exit(2)
      mfd = os.open(b"quarantine.meta", os.O_WRONLY | os.O_CREAT | os.O_APPEND | os.O_NOFOLLOW | os.O_CLOEXEC, 0o600, dir_fd=7)
      try:
        mst = os.fstat(mfd)
        if not stat.S_ISREG(mst.st_mode):
          sys.exit(2)
        view = memoryview(data)
        write_started = True
        while view:
          written = os.write(mfd, view)
          if written <= 0:
            sys.exit(1)
          view = view[written:]
        os.fsync(mfd)
      finally:
        os.close(mfd)
      os.fsync(7)
      sys.exit(0)
    except (OSError, ValueError):
      sys.exit(1 if write_started else 2)
  if cmd == "write-manifest" and len(args) == 5:
    mname = None
    created = False
    mfd = -1
    try:
      exp_base = _parse_id(args[1])
      exp_sess = _parse_id(args[2])
      name = os.fsencode(args[3])
      mname = os.fsencode(args[4])
      if not _is_aged_manifest_name(mname):
        sys.exit(1)
      bst, sst = _verify_pinned(exp_base, exp_sess, name)
      if bst is None or sst is None:
        sys.exit(1)
      mfd = os.open(mname, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW | os.O_CLOEXEC, 0o600, dir_fd=7)
      created = True
      mst = os.fstat(mfd)
      if not stat.S_ISREG(mst.st_mode):
        raise OSError(errno.EINVAL, "not regular")
      h = hashlib.sha256()
      total = 0
      last_byte = None
      while True:
        chunk = sys.stdin.buffer.read(65536)
        if not chunk:
          break
        h.update(chunk)
        total += len(chunk)
        last_byte = chunk[-1]
        view = memoryview(chunk)
        while view:
          written = os.write(mfd, view)
          if written <= 0:
            raise OSError(errno.EIO, "short write")
          view = view[written:]
      if total == 0 or last_byte != 0:
        raise ValueError("empty or unterminated manifest")
      os.fsync(mfd)
      os.close(mfd)
      mfd = -1
      os.fsync(7)
      sys.stdout.write(h.hexdigest())
      sys.exit(0)
    except (OSError, ValueError):
      if mfd >= 0:
        try:
          os.close(mfd)
        except OSError:
          pass
      if created and mname is not None:
        try:
          os.unlink(mname, dir_fd=7)
        except OSError:
          pass
      sys.exit(1)
  if cmd == "read-manifest" and len(args) == 6:
    try:
      exp_base = _parse_id(args[1])
      exp_sess = _parse_id(args[2])
      name = os.fsencode(args[3])
      mname = os.fsencode(args[4])
      exp_digest = args[5]
      if not _is_aged_manifest_name(mname) or not _is_hex64(exp_digest):
        sys.exit(1)
      bst, sst = _verify_pinned(exp_base, exp_sess, name)
      if bst is None or sst is None:
        sys.exit(1)
      try:
        mfd = os.open(mname, os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC | getattr(os, "O_NONBLOCK", 0), dir_fd=7)
      except PermissionError:
        sys.exit(3)
      try:
        buf = _read_checked_manifest_fd(mfd, exp_digest)
      finally:
        os.close(mfd)
      if buf is None:
        sys.exit(1)
      sys.stdout.buffer.write(buf)
      sys.stdout.buffer.flush()
      sys.exit(0)
    except (OSError, ValueError):
      sys.exit(1)
  if cmd == "read-manifest-path" and len(args) == 3:
    try:
      mpath = os.fsencode(args[1])
      exp_digest = args[2]
      if not mpath or not _is_hex64(exp_digest):
        sys.exit(1)
      try:
        mfd = os.open(mpath, os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC | getattr(os, "O_NONBLOCK", 0))
      except PermissionError:
        sys.exit(3)
      try:
        buf = _read_checked_manifest_fd(mfd, exp_digest)
      finally:
        os.close(mfd)
      if buf is None:
        sys.exit(1)
      sys.stdout.buffer.write(buf)
      sys.stdout.buffer.flush()
      sys.exit(0)
    except (OSError, ValueError):
      sys.exit(1)
  if cmd == "unlink-manifest" and len(args) == 5:
    try:
      exp_base = _parse_id(args[1])
      exp_sess = _parse_id(args[2])
      name = os.fsencode(args[3])
      mname = os.fsencode(args[4])
      if not _is_aged_manifest_name(mname):
        sys.exit(1)
      bst, sst = _verify_pinned(exp_base, exp_sess, name)
      if bst is None or sst is None:
        sys.exit(1)
      try:
        est = os.lstat(mname, dir_fd=7)
      except FileNotFoundError:
        sys.exit(0)
      if not stat.S_ISREG(est.st_mode):
        sys.exit(1)
      os.unlink(mname, dir_fd=7)
      os.fsync(7)
      sys.exit(0)
    except (OSError, ValueError):
      sys.exit(1)
  if cmd == "replace-meta" and len(args) == 7:
    try:
      exp_base = _parse_id(args[1])
      exp_sess = _parse_id(args[2])
      name = os.fsencode(args[3])
      exp_tmp = _parse_id(args[4])
      src_p = os.fsencode(args[5])
      dst_p = os.fsencode(args[6])
      tmp_base = os.path.basename(src_p)
      if not _valid_name(tmp_base):
        sys.exit(1)
      bst, sst = _verify_pinned(exp_base, exp_sess, name)
      if bst is None or sst is None:
        sys.exit(1)
      tst = os.lstat(tmp_base, dir_fd=6)
      if not stat.S_ISREG(tst.st_mode) or (tst.st_dev, tst.st_ino) != exp_tmp:
        sys.exit(1)
      try:
        mst = os.lstat(b"quarantine.meta", dir_fd=7)
      except FileNotFoundError:
        mst = None
      if mst is not None and not stat.S_ISREG(mst.st_mode):
        sys.exit(1)
      try:
        os.replace(tmp_base, b"quarantine.meta", src_dir_fd=6, dst_dir_fd=7)
      except OSError as exc:
        q = bytes([39])
        sys.stderr.buffer.write(
          b"mv: cannot move " + q + src_p + q + b" to " + q + dst_p + q
          + b": " + os.fsencode(exc.strerror or str(exc)) + b"\n"
        )
        sys.exit(1)
      sys.exit(0)
    except (OSError, ValueError):
      sys.exit(1)
  if cmd == "retire-session" and len(args) == 4:
    try:
      exp_base = _parse_id(args[1])
      exp_sess = _parse_id(args[2])
      name = os.fsencode(args[3])
      try:
        bst, sst = _verify_pinned(exp_base, exp_sess, name)
      except OSError:
        sys.exit(4)
      if bst is None or sst is None or sst.st_dev != bst.st_dev:
        sys.exit(4)
      entries = [os.fsencode(n) for n in os.listdir(7)]
      for entry in entries:
        if not _is_known_meta(entry):
          sys.stdout.buffer.write(entry)
          sys.exit(2)
        est = os.lstat(entry, dir_fd=7)
        if not stat.S_ISREG(est.st_mode):
          sys.stdout.buffer.write(entry)
          sys.exit(2)
      rn = _make_rename_noreplace()
      rn_ok = [rn is not None]
      unavail = (errno.EINVAL, errno.ENOSYS, errno.EOPNOTSUPP, getattr(errno, "ENOTSUP", errno.EOPNOTSUPP))
      def stash_known(entry):
        if rn_ok[0]:
          rn_unavail = False
          for _ in range(64):
            cand = b".restore-meta." + secrets.token_hex(8).encode("ascii")
            err = rn(7, entry, 6, cand)
            if err == 0:
              try:
                cst = os.lstat(cand, dir_fd=6)
              except OSError:
                return (entry, cand), True
              if not stat.S_ISREG(cst.st_mode):
                return (entry, cand), False
              return (entry, cand), True
            if err == errno.EEXIST:
              continue
            if err == errno.ENOENT:
              return None, True
            if err in unavail:
              rn_ok[0] = False
              rn_unavail = True
              break
            raise OSError(err, os.strerror(err))
          if not rn_unavail:
            raise OSError(errno.EEXIST, "could not allocate metadata stash")
        # renameat2(RENAME_NOREPLACE) unavailable: reserve an exclusive placeholder
        # in fd 6 with O_EXCL, then move the original inode across the pinned fds
        # with os.replace (never reading into RAM or unlinking).
        try:
          est = os.lstat(entry, dir_fd=7)
        except FileNotFoundError:
          return None, True
        if not stat.S_ISREG(est.st_mode):
          return None, False
        cand = None
        for _ in range(64):
          c = b".restore-meta." + secrets.token_hex(8).encode("ascii")
          try:
            pfd = os.open(c, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW | os.O_CLOEXEC, 0o600, dir_fd=6)
          except FileExistsError:
            continue
          os.close(pfd)
          cand = c
          break
        if cand is None:
          raise OSError(errno.EEXIST, "could not allocate metadata stash")
        try:
          os.replace(entry, cand, src_dir_fd=7, dst_dir_fd=6)
        except FileNotFoundError:
          try:
            os.unlink(cand, dir_fd=6)
          except OSError:
            pass
          return None, True
        except BaseException:
          try:
            os.unlink(cand, dir_fd=6)
          except OSError:
            pass
          raise
        try:
          cst = os.lstat(cand, dir_fd=6)
        except OSError:
          return (entry, cand), True
        if not stat.S_ISREG(cst.st_mode):
          return (entry, cand), False
        return (entry, cand), True
      def restore_stashed(items):
        # Forward order restores quarantine.meta before .hold; never unlink a
        # stashed original on EEXIST.
        for entry, cand in items:
          if rn_ok[0]:
            err = rn(6, cand, 7, entry)
            if err == 0:
              continue
            if err == errno.EEXIST:
              continue
            if err in unavail:
              rn_ok[0] = False
            else:
              continue
          try:
            os.lstat(entry, dir_fd=7)
          except FileNotFoundError:
            try:
              os.replace(cand, entry, src_dir_fd=6, dst_dir_fd=7)
            except OSError:
              pass
          except OSError:
            pass
      def discard_stashed(items):
        for _entry, cand in items:
          try:
            os.unlink(cand, dir_fd=6)
          except OSError:
            pass
      sigset = {signal.SIGINT, signal.SIGTERM}
      stashed = []
      retired = False
      known_order = [k for k in (b"quarantine.meta", b".hold") if k in entries]
      known_order.extend(sorted(e for e in entries if _is_aged_manifest_name(e)))
      signal.pthread_sigmask(signal.SIG_BLOCK, sigset)
      try:
        for known in known_order:
          rec, ok_type = stash_known(known)
          if rec is not None:
            stashed.append(rec)
          if not ok_type:
            restore_stashed(stashed)
            stashed.clear()
            sys.stdout.buffer.write(known)
            sys.exit(2)
        try:
          cur2 = os.lstat(name, dir_fd=6)
        except OSError:
          restore_stashed(stashed)
          stashed.clear()
          sys.exit(4)
        if not stat.S_ISDIR(cur2.st_mode) or (cur2.st_dev, cur2.st_ino) != exp_sess:
          restore_stashed(stashed)
          stashed.clear()
          sys.exit(4)
        try:
          os.rmdir(name, dir_fd=6)
        except OSError as exc:
          restore_stashed(stashed)
          stashed.clear()
          if exc.errno in (errno.ENOTEMPTY, errno.EEXIST):
            try:
              for rem in os.listdir(7):
                rem_b = os.fsencode(rem)
                if not _is_known_meta(rem_b):
                  sys.stdout.buffer.write(rem_b)
                  break
            except OSError:
              pass
            sys.exit(2)
          if exc.errno == errno.ENOENT:
            sys.exit(4)
          sys.stderr.write(f"Error: Failed to remove quarantine session: {exc.strerror or exc}\n")
          sys.exit(3)
        try:
          post_sst = os.fstat(7)
        except OSError:
          restore_stashed(stashed)
          stashed.clear()
          sys.exit(4)
        if post_sst.st_nlink != 0:
          restore_stashed(stashed)
          stashed.clear()
          sys.exit(4)
        retired = True
        discard_stashed(stashed)
        stashed.clear()
        sys.exit(0)
      finally:
        if not retired:
          if stashed:
            try:
              restore_stashed(stashed)
            except OSError:
              pass
          signal.pthread_sigmask(signal.SIG_UNBLOCK, sigset)
    except (OSError, ValueError):
      sys.exit(3)
  if cmd == "rmdir-base" and len(args) == 3:
    try:
      exp_base = _parse_id(args[1])
      base_phys = os.fsencode(args[2])
      bst = os.fstat(6)
      if not stat.S_ISDIR(bst.st_mode) or (bst.st_dev, bst.st_ino) != exp_base:
        sys.exit(0)
      parent_path, base_leaf = os.path.split(base_phys)
      if not parent_path or not _valid_name(base_leaf):
        sys.exit(0)
      pfd = _open_dir_walk(parent_path, require_ro_leaf=False)
      try:
        cur = os.lstat(base_leaf, dir_fd=pfd)
        if stat.S_ISDIR(cur.st_mode) and (cur.st_dev, cur.st_ino) == exp_base:
          try:
            os.rmdir(base_leaf, dir_fd=pfd)
          except OSError:
            pass
      finally:
        os.close(pfd)
    except (OSError, ValueError):
      pass
    sys.exit(0)
  sys.exit(1)
_main()'

_unpin_quarantine_session() {
  if [[ -n "${_QUARANTINE_SESSION_FD:-}" ]]; then
    { exec 7<&-; } 2>/dev/null || true
  fi
  if [[ -n "${_QUARANTINE_BASE_FD:-}" ]]; then
    { exec 6<&-; } 2>/dev/null || true
  fi
  _QUARANTINE_BASE_FD=""
  _QUARANTINE_BASE_ID=""
  _QUARANTINE_BASE_PHYS=""
  _QUARANTINE_SESSION_FD=""
  _QUARANTINE_SESSION_ID=""
  _QUARANTINE_SESSION_NAME=""
  _QUARANTINE_SESSION_PATH=""
  _QUARANTINE_PROC_FD_OK=false
}

# True when /proc/self/fd is mounted and resolves the given open descriptor.
_have_proc_self_fd() {
  local probe_fd="${1:-${_QUARANTINE_BASE_FD:-}}"
  [[ -d /proc/self/fd ]] || return 1
  if [[ -n "$probe_fd" ]]; then
    readlink -- "/proc/self/fd/$probe_fd" >/dev/null 2>&1
  else
    readlink -- /proc/self/fd/2 >/dev/null 2>&1
  fi
}

# True when DIR equals or lies beneath the currently pinned quarantine session.
_quarantine_path_in_pinned_session() {
  local dir="$1"
  [[ -n "${_QUARANTINE_SESSION_PATH:-}" && -n "${_QUARANTINE_BASE_PHYS:-}" \
     && "${_QUARANTINE_SESSION_ID:-}" =~ ^[0-9]+:[0-9]+$ \
     && "${_QUARANTINE_BASE_ID:-}" =~ ^[0-9]+:[0-9]+$ ]] || return 1
  [[ "$dir" == "$_QUARANTINE_SESSION_PATH" || "$dir" == "$_QUARANTINE_SESSION_PATH/"* ]]
}

# Unprivileged verification that the physical quarantine base and pinned session
# path still refer to the exact pinned inodes without following symlinks.
_quarantine_session_identity_ok() {
  [[ -n "${_QUARANTINE_BASE_PHYS:-}" && -n "${_QUARANTINE_SESSION_PATH:-}" \
     && -n "${_QUARANTINE_SESSION_NAME:-}" \
     && "${_QUARANTINE_BASE_ID:-}" =~ ^[0-9]+:[0-9]+$ \
     && "${_QUARANTINE_SESSION_ID:-}" =~ ^[0-9]+:[0-9]+$ ]] || return 1
  [[ ! -L "$_QUARANTINE_BASE_PHYS" && -d "$_QUARANTINE_BASE_PHYS" \
     && ! -L "$_QUARANTINE_SESSION_PATH" && -d "$_QUARANTINE_SESSION_PATH" ]] || return 1
  if [[ "${_QUARANTINE_PROC_FD_OK:-false}" == true \
        && -n "${_QUARANTINE_BASE_FD:-}" && -n "${_QUARANTINE_SESSION_FD:-}" ]]; then
    [[ ! -L "/proc/self/fd/$_QUARANTINE_BASE_FD/$_QUARANTINE_SESSION_NAME" \
       && -d "/proc/self/fd/$_QUARANTINE_BASE_FD/$_QUARANTINE_SESSION_NAME" \
       && "/proc/self/fd/$_QUARANTINE_BASE_FD" -ef "$_QUARANTINE_BASE_PHYS" \
       && "/proc/self/fd/$_QUARANTINE_SESSION_FD" -ef "$_QUARANTINE_SESSION_PATH" \
       && "/proc/self/fd/$_QUARANTINE_BASE_FD/$_QUARANTINE_SESSION_NAME" -ef "/proc/self/fd/$_QUARANTINE_SESSION_FD" ]] || return 1
    return 0
  fi
  local cur_base_id="" cur_sess_id=""
  cur_base_id=$(LC_ALL=C stat -c '%d:%i' -- "$_QUARANTINE_BASE_PHYS" 2>/dev/null) || return 1
  cur_sess_id=$(LC_ALL=C stat -c '%d:%i' -- "$_QUARANTINE_SESSION_PATH" 2>/dev/null) || return 1
  [[ "$cur_base_id" == "$_QUARANTINE_BASE_ID" && "$cur_sess_id" == "$_QUARANTINE_SESSION_ID" ]]
}

# Pin the physical quarantine base directory onto fd 6 without following a
# symlink at the base entry itself (symlinked ancestors of HOME such as
# /home -> /var/home are resolved physically). Returns 0 on success, 2 if the
# base is a symlink, 3 if absent/non-directory, or 1 on other error.
_pin_quarantine_base() {
  _unpin_quarantine_session
  local clean_base="" base_parent="" base_leaf="" parent_phys="" base_phys=""
  local pre_id="" fd_id="" fd_path="" post_id="" rc=0 proc_flag=0
  strip_trailing_slashes_to clean_base "$1"
  [[ -n "$clean_base" && "$clean_base" != "/" && "$clean_base" != *$'\n'* ]] || return 1
  if [[ "$clean_base" != /* ]]; then
    clean_base="$PWD/$clean_base"
  fi
  if [[ -L "$clean_base" ]]; then
    return 2
  fi
  if [[ ! -d "$clean_base" ]]; then
    return 3
  fi
  base_parent="${clean_base%/*}"
  base_leaf="${clean_base##*/}"
  [[ -n "$base_parent" ]] || base_parent="/"
  [[ -n "$base_leaf" && "$base_leaf" != "." && "$base_leaf" != ".." ]] || return 1
  parent_phys=$(canonicalize_physical "$base_parent") || return 1
  [[ "$parent_phys" == /* && "$parent_phys" != *$'\n'* ]] || return 1
  if [[ "$parent_phys" == "/" ]]; then
    base_phys="/$base_leaf"
  else
    base_phys="$parent_phys/$base_leaf"
  fi
  local use_py=false
  if command -v python3 >/dev/null 2>&1; then
    use_py=true
    pre_id=$(python3 -IBS -c "$_QUARANTINE_SESSION_PY" pin-base "$base_phys" 9>&- 8>&- 7<&- 6<&-) || rc=$?
    if [[ "$rc" -ne 0 ]]; then
      return "$rc"
    fi
  else
    [[ ! -L "$base_phys" ]] || return 2
    [[ -d "$base_phys" ]] || return 3
    pre_id=$(LC_ALL=C stat -c '%d:%i' -- "$base_phys" 2>/dev/null) || return 1
  fi
  [[ "$pre_id" =~ ^[0-9]+:[0-9]+$ ]] || return 1
  if ! { exec 6<"$base_phys/."; } 2>/dev/null; then
    [[ ! -L "$base_phys" ]] || return 2
    return 1
  fi
  if _have_proc_self_fd 6; then
    _QUARANTINE_PROC_FD_OK=true
    proc_flag=1
  else
    _QUARANTINE_PROC_FD_OK=false
    proc_flag=0
  fi
  if [[ "$use_py" == true ]]; then
    rc=0
    python3 -IBS -c "$_QUARANTINE_SESSION_PY" check-base-fd "$pre_id" "$base_phys" "$proc_flag" 7<&- 9>&- 8>&- || rc=$?
    if [[ "$rc" -ne 0 ]]; then
      { exec 6<&-; } 2>/dev/null || true
      _QUARANTINE_PROC_FD_OK=false
      return "$rc"
    fi
    fd_id="$pre_id"
  else
    fd_id=$(LC_ALL=C stat -c '%d:%i' -- - <&6 2>/dev/null) || fd_id=""
    if [[ "$_QUARANTINE_PROC_FD_OK" == true ]]; then
      fd_path=$(readlink -- "/proc/self/fd/6" 2>/dev/null && printf '.') || fd_path=""
      fd_path=${fd_path%.}
      fd_path=${fd_path%$'\n'}
    else
      fd_path="$base_phys"
    fi
    post_id=$(LC_ALL=C stat -c '%d:%i' -- "$base_phys" 2>/dev/null) || post_id=""
    if [[ -L "$base_phys" || ! -d "$base_phys" || "$fd_id" != "$pre_id" || "$post_id" != "$fd_id" || "$fd_path" != "$base_phys" ]]; then
      { exec 6<&-; } 2>/dev/null || true
      _QUARANTINE_PROC_FD_OK=false
      [[ ! -L "$base_phys" ]] || return 2
      return 1
    fi
  fi
  _QUARANTINE_BASE_FD=6
  _QUARANTINE_BASE_ID="$fd_id"
  _QUARANTINE_BASE_PHYS="$base_phys"
  return 0
}

# Open and pin an existing session entry onto fd 7 once with O_DIRECTORY|O_NOFOLLOW
# relative to the pinned quarantine base. Returns 0 on success, 2 if the session
# entry is a symlink, 3 if missing/non-directory, or 1 on other error.
_pin_quarantine_session() {
  local session_name="$1" pre_id="" fd_id="" fd_path="" post_id="" base_fd_id="" base_path_id="" rc=0
  local sess_path="" probe_path="" open_path="" use_py=false proc_flag=0
  [[ -n "${_QUARANTINE_BASE_FD:-}" && -n "${_QUARANTINE_BASE_PHYS:-}" \
     && "${_QUARANTINE_BASE_ID:-}" =~ ^[0-9]+:[0-9]+$ ]] || return 1
  [[ -n "$session_name" && "$session_name" != */* && "$session_name" != *$'\n'* \
     && "$session_name" != "." && "$session_name" != ".." && "$session_name" != .cleaner-stage.* ]] || return 1
  if [[ -n "${_QUARANTINE_SESSION_FD:-}" ]]; then
    { exec 7<&-; } 2>/dev/null || true
    _QUARANTINE_SESSION_FD=""
    _QUARANTINE_SESSION_ID=""
    _QUARANTINE_SESSION_NAME=""
    _QUARANTINE_SESSION_PATH=""
  fi
  sess_path="$_QUARANTINE_BASE_PHYS/$session_name"
  if [[ "${_QUARANTINE_PROC_FD_OK:-false}" == true ]]; then
    proc_flag=1
    probe_path="/proc/self/fd/$_QUARANTINE_BASE_FD/$session_name"
    open_path="$probe_path/."
  else
    probe_path="$sess_path"
    open_path="$sess_path/."
  fi
  if command -v python3 >/dev/null 2>&1; then
    use_py=true
    pre_id=$(python3 -IBS -c "$_QUARANTINE_SESSION_PY" pin-session "$_QUARANTINE_BASE_ID" "$session_name" 7<&- 9>&- 8>&-) || rc=$?
    if [[ "$rc" -ne 0 ]]; then
      return "$rc"
    fi
  else
    [[ ! -L "$probe_path" ]] || return 2
    [[ -d "$probe_path" ]] || return 3
    pre_id=$(LC_ALL=C stat -c '%d:%i' -- "$probe_path" 2>/dev/null) || return 1
  fi
  [[ "$pre_id" =~ ^[0-9]+:[0-9]+$ ]] || return 1
  if ! { exec 7<"$open_path"; } 2>/dev/null; then
    [[ ! -L "$probe_path" ]] || return 2
    return 1
  fi
  if [[ "$use_py" == true ]]; then
    rc=0
    python3 -IBS -c "$_QUARANTINE_SESSION_PY" check-session-fd \
      "$_QUARANTINE_BASE_ID" "$pre_id" "$session_name" "$sess_path" "$proc_flag" \
      9>&- 8>&- || rc=$?
    if [[ "$rc" -ne 0 ]]; then
      { exec 7<&-; } 2>/dev/null || true
      return "$rc"
    fi
    fd_id="$pre_id"
  else
    fd_id=$(LC_ALL=C stat -c '%d:%i' -- - <&7 2>/dev/null) || fd_id=""
    if [[ "${_QUARANTINE_PROC_FD_OK:-false}" == true ]]; then
      fd_path=$(readlink -- "/proc/self/fd/7" 2>/dev/null && printf '.') || fd_path=""
      fd_path=${fd_path%.}
      fd_path=${fd_path%$'\n'}
      post_id=$(LC_ALL=C stat -c '%d:%i' -- "$probe_path" 2>/dev/null) || post_id=""
      if [[ -L "$sess_path" || ! -d "$sess_path" || -L "$probe_path" \
            || "$fd_id" != "$pre_id" || "$post_id" != "$fd_id" || "$fd_path" != "$sess_path" \
            || ! "/proc/self/fd/$_QUARANTINE_BASE_FD" -ef "$_QUARANTINE_BASE_PHYS" ]]; then
        { exec 7<&-; } 2>/dev/null || true
        [[ ! -L "$sess_path" && ! -L "$probe_path" ]] || return 2
        return 1
      fi
    else
      base_fd_id=$(LC_ALL=C stat -c '%d:%i' -- - <&6 2>/dev/null) || base_fd_id=""
      base_path_id=$(LC_ALL=C stat -c '%d:%i' -- "$_QUARANTINE_BASE_PHYS" 2>/dev/null) || base_path_id=""
      post_id=$(LC_ALL=C stat -c '%d:%i' -- "$sess_path" 2>/dev/null) || post_id=""
      if [[ -L "$_QUARANTINE_BASE_PHYS" || ! -d "$_QUARANTINE_BASE_PHYS" \
            || -L "$sess_path" || ! -d "$sess_path" \
            || "$base_fd_id" != "$_QUARANTINE_BASE_ID" || "$base_path_id" != "$_QUARANTINE_BASE_ID" \
            || "$fd_id" != "$pre_id" || "$post_id" != "$fd_id" ]]; then
        { exec 7<&-; } 2>/dev/null || true
        [[ ! -L "$sess_path" ]] || return 2
        return 1
      fi
    fi
  fi
  _QUARANTINE_SESSION_FD=7
  _QUARANTINE_SESSION_ID="$fd_id"
  _QUARANTINE_SESSION_NAME="$session_name"
  _QUARANTINE_SESSION_PATH="$sess_path"
  return 0
}

# Create a private 0700 session directory inside the pinned quarantine base and
# pin it onto fd 7 once with O_DIRECTORY|O_NOFOLLOW. Returns 17 on EEXIST, 0 on success.
_quarantine_mkdir_and_pin_session() {
  local session_name="$1" pre_id="" rc=0 sess_path=""
  [[ -n "${_QUARANTINE_BASE_FD:-}" && -n "${_QUARANTINE_BASE_PHYS:-}" \
     && "${_QUARANTINE_BASE_ID:-}" =~ ^[0-9]+:[0-9]+$ \
     && "${_QUARANTINE_PROC_FD_OK:-false}" == true ]] || return 1
  [[ -n "$session_name" && "$session_name" != */* && "$session_name" != *$'\n'* \
     && "$session_name" != "." && "$session_name" != ".." && "$session_name" != .cleaner-stage.* ]] || return 1
  sess_path="$_QUARANTINE_BASE_PHYS/$session_name"
  if command -v python3 >/dev/null 2>&1; then
    pre_id=$(python3 -IBS -c "$_QUARANTINE_SESSION_PY" mkdir-session "$_QUARANTINE_BASE_ID" "$session_name" 7<&- 9>&- 8>&-) || rc=$?
    if [[ "$rc" -ne 0 ]]; then
      return "$rc"
    fi
    [[ "$pre_id" =~ ^[0-9]+:[0-9]+$ ]] || return 1
    if ! { exec 7<"/proc/self/fd/$_QUARANTINE_BASE_FD/$session_name/."; } 2>/dev/null; then
      return 1
    fi
    rc=0
    python3 -IBS -c "$_QUARANTINE_SESSION_PY" check-session-fd \
      "$_QUARANTINE_BASE_ID" "$pre_id" "$session_name" "$sess_path" 1 \
      9>&- 8>&- || rc=$?
    if [[ "$rc" -ne 0 ]]; then
      { exec 7<&-; } 2>/dev/null || true
      return "$rc"
    fi
    _QUARANTINE_SESSION_FD=7
    _QUARANTINE_SESSION_ID="$pre_id"
    _QUARANTINE_SESSION_NAME="$session_name"
    _QUARANTINE_SESSION_PATH="$sess_path"
    return 0
  fi
  [[ ! -L "$_QUARANTINE_BASE_PHYS" && -d "$_QUARANTINE_BASE_PHYS" \
     && "/proc/self/fd/$_QUARANTINE_BASE_FD" -ef "$_QUARANTINE_BASE_PHYS" ]] || return 1
  if ! mkdir -m 700 -- "/proc/self/fd/$_QUARANTINE_BASE_FD/$session_name" 7<&- 9>&- 8>&- 2>/dev/null; then
    if [[ -e "/proc/self/fd/$_QUARANTINE_BASE_FD/$session_name" || -L "/proc/self/fd/$_QUARANTINE_BASE_FD/$session_name" ]]; then
      return 17
    fi
    return 1
  fi
  _pin_quarantine_session "$session_name"
}

# True when DIR is an existing real directory with no symlinked or
# non-directory ancestor, verified as root when USE_SUDO is true.
# When DIR equals or lies beneath the active pinned quarantine session, also
# requires the physical quarantine base and session entry to still hold their
# pinned (st_dev, st_ino) identities.
quarantine_dir_safe() {
  local use_sudo="$1" dir="" script="" check_pin=false
  strip_trailing_slashes_to dir "$2"
  [[ -n "$dir" ]] || return 1
  if _quarantine_path_in_pinned_session "$dir"; then
    check_pin=true
  fi
  if [[ "$use_sudo" == true ]]; then
    # shellcheck disable=SC2016
    {
      script='dir=$1; [[ -d "$dir" && ! -L "$dir" ]] || exit 1; '
      script+='cur=$dir; while [[ "$cur" == /?* ]]; do cur=${cur%/*}; [[ -n "$cur" ]] || break; '
      script+='if [[ -L "$cur" ]] || [[ -e "$cur" && ! -d "$cur" ]]; then exit 1; fi; done; '
      if [[ "$check_pin" == true ]]; then
        script+='q_base=$2; q_base_id=$3; q_sess=$4; q_sess_id=$5; '
        script+='[[ -d "$q_base" && ! -L "$q_base" && -d "$q_sess" && ! -L "$q_sess" ]] || exit 1; '
        script+='[[ "$(LC_ALL=C stat -c "%d:%i" -- "$q_base" 2>/dev/null)" == "$q_base_id" ]] || exit 1; '
        script+='[[ "$(LC_ALL=C stat -c "%d:%i" -- "$q_sess" 2>/dev/null)" == "$q_sess_id" ]] || exit 1; '
      fi
      script+='exit 0'
    }
    if [[ "$check_pin" == true ]]; then
      with_sudo true bash -c "$script" _ "$dir" "$_QUARANTINE_BASE_PHYS" "$_QUARANTINE_BASE_ID" "$_QUARANTINE_SESSION_PATH" "$_QUARANTINE_SESSION_ID"
    else
      with_sudo true bash -c "$script" _ "$dir"
    fi
    return
  fi
  ! restore_ancestor_conflict false "$dir" && path_is_real_dir false "$dir" \
    && { [[ "$check_pin" != true ]] || _quarantine_session_identity_ok; }
}

# True when DEST does not exist (not even as a dangling symlink) and its parent
# and every ancestor are real directories.
quarantine_new_dest_safe() {
  local use_sudo="$1" dest="" parent="" script="" check_pin=false
  strip_trailing_slashes_to dest "$2"
  [[ -n "$dest" && "$dest" != "/" ]] || return 1
  parent="${dest%/*}"
  [[ -n "$parent" ]] || parent="/"
  if _quarantine_path_in_pinned_session "$parent"; then
    check_pin=true
  fi
  if [[ "$use_sudo" == true ]]; then
    # shellcheck disable=SC2016
    {
      script='dest=$1; parent=$2; [[ ! -e "$dest" && ! -L "$dest" ]] || exit 1; '
      script+='[[ -d "$parent" && ! -L "$parent" ]] || exit 1; '
      script+='cur=$parent; while [[ "$cur" == /?* ]]; do cur=${cur%/*}; [[ -n "$cur" ]] || break; '
      script+='if [[ -L "$cur" ]] || [[ -e "$cur" && ! -d "$cur" ]]; then exit 1; fi; done; '
      if [[ "$check_pin" == true ]]; then
        script+='q_base=$3; q_base_id=$4; q_sess=$5; q_sess_id=$6; '
        script+='[[ -d "$q_base" && ! -L "$q_base" && -d "$q_sess" && ! -L "$q_sess" ]] || exit 1; '
        script+='[[ "$(LC_ALL=C stat -c "%d:%i" -- "$q_base" 2>/dev/null)" == "$q_base_id" ]] || exit 1; '
        script+='[[ "$(LC_ALL=C stat -c "%d:%i" -- "$q_sess" 2>/dev/null)" == "$q_sess_id" ]] || exit 1; '
      fi
      script+='exit 0'
    }
    if [[ "$check_pin" == true ]]; then
      with_sudo true bash -c "$script" _ "$dest" "$parent" "$_QUARANTINE_BASE_PHYS" "$_QUARANTINE_BASE_ID" "$_QUARANTINE_SESSION_PATH" "$_QUARANTINE_SESSION_ID"
    else
      with_sudo true bash -c "$script" _ "$dest" "$parent"
    fi
    return
  fi
  quarantine_dir_safe false "$parent" && ! path_present false "$dest"
}

# Canonicalize a target whose unprivileged lookup was blocked, in one root call.
# Prints the resolved path and returns 0 when the target exists as root, or 2
# when it does not exist; returns 3 if PROBE itself is a symlink; returns 1 on
# resolution error, stepping past a non-directory, dangling symlink, or
# nonexistent component before '..', or a line feed in the resolved path.
canonicalize_physical_privileged() {
  local target="$1" probe="$2" out="" rc=0 script=""
  if [[ "$target" != /* ]]; then
    target="$PWD/$target"
  fi
  if [[ "$probe" != /* ]]; then
    probe="$PWD/$probe"
  fi
  [[ "$target" != *$'\n'* && "$probe" != *$'\n'* ]] || return 1
  # shellcheck disable=SC2016
  {
    script='target=$1; probe=$2; if [[ -L "$probe" ]]; then exit 3; fi; printf -v nl "\n"; '
    script+='IFS=/ read -r -a parts <<< "$target"; resolved="/"; cannot_descend=false; '
    script+='for comp in "${parts[@]}"; do [[ -z "$comp" ]] && continue; '
    script+='[[ "$cannot_descend" == true ]] && exit 1; [[ "$comp" == "." ]] && continue; '
    script+='if [[ "$comp" == ".." ]]; then '
    script+='[[ -e "$resolved" || -L "$resolved" ]] || exit 1; '
    script+='resolved=$(realpath -- "$resolved" 2>/dev/null && printf ".") || exit 1; '
    script+='resolved=${resolved%.}; resolved=${resolved%"$nl"}; '
    script+='[[ "$resolved" == /* && "$resolved" != *"$nl"* && -d "$resolved" ]] || exit 1; '
    script+='resolved=$(dirname -- "$resolved") || exit 1; '
    script+='else if [[ "$resolved" == "/" ]]; then next="/$comp"; else next="$resolved/$comp"; fi; '
    script+='if [[ -e "$next" || -L "$next" ]]; then '
    script+='resolved=$(realpath -- "$next" 2>/dev/null && printf ".") || exit 1; '
    script+='resolved=${resolved%.}; resolved=${resolved%"$nl"}; '
    script+='[[ "$resolved" == /* && "$resolved" != *"$nl"* ]] || exit 1; '
    script+='[[ -d "$resolved" ]] || cannot_descend=true; '
    script+='else resolved="$next"; fi; fi; done; '
    script+='[[ "$resolved" == /* && "$resolved" != *"$nl"* ]] || exit 1; printf "%s." "$resolved"; '
    script+='[[ -e "$resolved" ]] && exit 0; exit 2'
  }
  out=$(with_sudo true bash -c "$script" _ "$target" "$probe") || rc=$?
  if [[ "$rc" -ne 0 && "$rc" -ne 2 ]]; then
    return "$rc"
  fi
  out=${out%.}
  [[ "$out" == /* && "$out" != *$'\n'* ]] || return 1
  printf '%s' "$out"
  return "$rc"
}

# Read the identity as the user who will mutate the target. Include birth time
# where available so a quickly reused inode does not match its predecessor.
# Return 2 for an absent path with clean ancestors, 1 for an unsafe path.
cleanup_target_identity() {
  local clean_path="" script=""
  strip_trailing_slashes_to clean_path "$2"
  [[ -n "$clean_path" && "$clean_path" == /* && "$clean_path" != "/" ]] || return 1
  # shellcheck disable=SC2016
  {
    script='p=$1; [[ ! -L "$p" ]] || exit 1; '
    script+='cur=$p; while [[ "$cur" == /?* ]]; do cur=${cur%/*}; [[ -n "$cur" ]] || break; '
    script+='if [[ -L "$cur" ]] || [[ -e "$cur" && ! -d "$cur" ]]; then exit 1; fi; done; '
    script+='printf -v nl "\n"; if [[ ! -e "$p" ]]; then '
    script+='resolved=$(realpath -m -- "$p" 2>/dev/null && printf ".") || exit 1; '
    script+='resolved=${resolved%.}; resolved=${resolved%"$nl"}; [[ "$resolved" == "$p" ]] || exit 1; exit 2; fi; '
    script+='resolved=$(realpath -e -- "$p" 2>/dev/null && printf ".") || exit 1; '
    script+='resolved=${resolved%.}; resolved=${resolved%"$nl"}; [[ "$resolved" == "$p" ]] || exit 1; '
    script+='LC_ALL=C stat -c "%d:%i:%.9W|%z" -- "$p" 2>/dev/null || exit 1'
  }
  with_sudo "$1" bash -c "$script" _ "$clean_path"
}

cleanup_target_path_unchanged() {
  local expected="$3" identity
  identity=$(cleanup_target_identity "$1" "$2") || return "$?"
  # With no birth time, compare ctime across confirmation to catch inode reuse.
  # Once cleanup starts, our own chmod and file removals may change ctime.
  if [[ "${4:-}" != after_confirmation || ( "${expected%|*}" != *:0 && "${expected%|*}" != *:0.000000000 ) ]]; then
    identity=${identity%|*}
    expected=${expected%|*}
  fi
  [[ -n "$identity" && "$identity" == "$expected" ]] || return 3
}

# A non-directory with multiple names may have a name outside the target.
# Require a complete, physical walk before moving a whole payload for handoff.
check_payload_hard_links() {
  local use_sudo="$1" path="$2" linked
  if ! linked=$(with_sudo "$use_sudo" find -P "$path" -xdev ! -type d ! -links 1 -printf '%p.' -quit); then
    echo "${RED}Error: Could not verify hard link counts for '$path'.${NC}" >&2
    return 2
  fi
  if [[ -n "$linked" ]]; then
    echo "${RED}Error: '${linked%.}' has multiple hard links. Leaving '$path' in place.${NC}" >&2
    return 1
  fi
}

# Inspect each name in its opened parent immediately before chown. A directory
# can be replaced while find walks its children, and links can appear after mv.
chown_unshared_tree() {
  local use_sudo="$1" owner="$2" path="$3" script
  # shellcheck disable=SC2016
  {
    script='owner=$1; shift; rc=0; for entry do '
    script+='if [[ ! -L "$entry" && -d "$entry" ]] || { links=$(stat -c %h -- "$entry") && [[ "$links" == 1 ]]; }; then '
    script+='chown -h -- "$owner" "$entry" || rc=1; '
    script+='else printf "Could not verify a single hard link for %s. Skipping ownership change.\n" "$entry" >&2; rc=1; fi; done; exit "$rc"'
  }
  with_sudo "$use_sudo" find -P "$path" -xdev -depth -execdir bash -c "$script" _ "$owner" {} +
}

# Best-effort ownership restore for an aged leaf. Keep the ancestor and link
# count checks in the same sudo call as chown, including for a dangling symlink.
restore_chown_leaf() {
  local use_sudo="$1" owner="$2" file="$3" script
  # shellcheck disable=SC2016
  {
    script='cur=$2; while [[ "$cur" == /?* ]]; do cur=${cur%/*}; [[ -n "$cur" ]] || break; '
    script+='if [[ -L "$cur" ]] || [[ -e "$cur" && ! -d "$cur" ]]; then exit 1; fi; done; '
    script+='links=$(stat -c %h -- "$2") && [[ "$links" == 1 ]] && chown -h "$1" -- "$2"'
  }
  with_sudo "$use_sudo" bash -c "$script" _ "$owner" "$file" 2>/dev/null || true
}

# Shared Python 3 helper for kernel no-replace moves (renameat2 with
# RENAME_NOREPLACE). Compiled once into readonly _PAYLOAD_MOVE_PY_ONELINE so
# sudo invocations (and MOCK_SUDO_LOG) stay on one line per call and inherited
# environment values can never override it.
# Args: [--stage-dir DIR] [--pin-dir PATH=DEV:INO]... [--expect-src-id DEV:INO] [--] SRC DEST
# Exit codes:
#   0   moved (same-fs renameat2 or cross-fs exclusive stage + sync + publish + sync + rm src)
#   1   move failed before publishing DEST (DEST and SRC untouched)
#   2   EEXIST: DEST already exists (same-fs or late rival after EXDEV)
#   3   DEST was published after EXDEV, but syncing DEST parent or removing SRC failed or was signaled
#   23  safe no-replace publication (renameat2 RENAME_NOREPLACE) unavailable
#   130/143 SIGINT/SIGTERM before publish (STAGEDIR removed, SRC/DEST untouched)
# shellcheck disable=SC2016,SC2089
readonly _PAYLOAD_MOVE_PY='import signal, sys
_state = [False]
def _on_sig(signum, _frame):
  raise SystemExit(3 if _state[0] else 128 + signum)
signal.signal(signal.SIGINT, _on_sig)
signal.signal(signal.SIGTERM, _on_sig)
import ctypes, errno, os, stat
def _main():
    args = sys.argv[1:]
    stage_parent = None
    pin_dirs = {}
    expect_src_id = None
    while args:
      if args[0] == "--":
        args = args[1:]
        break
      if args[0] == "--stage-dir" and len(args) >= 2:
        stage_parent = os.fsencode(args[1])
        args = args[2:]
      elif args[0] == "--expect-src-id" and len(args) >= 2:
        s_id_parts = os.fsencode(args[1]).split(b":")
        if len(s_id_parts) != 2 or not s_id_parts[0].isdigit() or not s_id_parts[1].isdigit():
          sys.exit(1)
        expect_src_id = (int(s_id_parts[0]), int(s_id_parts[1]))
        args = args[2:]
      elif args[0] == "--pin-dir" and len(args) >= 2:
        spec = os.fsencode(args[1])
        eq = spec.rfind(b"=")
        if eq <= 0:
          sys.exit(1)
        p_path = spec[:eq]
        p_id_parts = spec[eq + 1:].split(b":")
        if len(p_id_parts) != 2 or not p_id_parts[0].isdigit() or not p_id_parts[1].isdigit():
          sys.exit(1)
        if not p_path.startswith(b"/"):
          sys.exit(1)
        p_comps = []
        for comp in p_path.split(b"/"):
          if not comp or comp == b".":
            continue
          if comp == b"..":
            sys.exit(1)
          p_comps.append(comp)
        pin_dirs[tuple(p_comps)] = (int(p_id_parts[0]), int(p_id_parts[1]))
        args = args[2:]
      else:
        break
    if len(args) != 2:
      sys.exit(1)
    src = os.fsencode(args[0])
    dest = os.fsencode(args[1])
    while len(src) > 1 and src.endswith(b"/"):
      src = src[:-1]
    while len(dest) > 1 and dest.endswith(b"/"):
      dest = dest[:-1]
    if stage_parent is not None:
      while len(stage_parent) > 1 and stage_parent.endswith(b"/"):
        stage_parent = stage_parent[:-1]
      if not stage_parent:
        sys.exit(1)
    if not src or src == b"/" or not dest or dest == b"/":
      sys.exit(1)
    src_parent, src_base = os.path.split(src)
    if not src_parent:
      src_parent = b"."
    if not src_base or src_base in (b".", b".."):
      sys.exit(1)
    dest_parent, dest_base = os.path.split(dest)
    if not dest_parent:
      dest_parent = b"."
    if not dest_base or dest_base in (b".", b".."):
      sys.exit(1)
    RENAME_NOREPLACE = 1
    try:
      libc = ctypes.CDLL(None, use_errno=True)
    except OSError as exc:
      sys.stderr.write(f"Error: Safe no-replace rename (renameat2 RENAME_NOREPLACE) is unavailable: {exc}\n")
      sys.exit(23)
    r2 = getattr(libc, "renameat2", None)
    if r2 is not None:
      r2.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint]
      r2.restype = ctypes.c_int
      def rename_noreplace(ofd, op, nfd, np):
        ctypes.set_errno(0)
        if r2(ofd, op, nfd, np, RENAME_NOREPLACE) == 0:
          return 0
        return ctypes.get_errno() or errno.EIO
    else:
      nr = {
        "x86_64": 316, "amd64": 316,
        "aarch64": 276, "arm64": 276, "riscv64": 276, "loongarch64": 276,
        "i386": 353, "i686": 353,
        "armv7l": 382, "armv6l": 382,
        "ppc64le": 357, "ppc64": 357, "ppc": 357,
        "s390x": 347,
      }.get(os.uname().machine)
      sc = getattr(libc, "syscall", None)
      if nr is None or sc is None:
        sys.stderr.write("Error: Safe no-replace rename (renameat2 RENAME_NOREPLACE) is unavailable on this platform.\n")
        sys.exit(23)
      sc.argtypes = [ctypes.c_long, ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint]
      sc.restype = ctypes.c_long
      def rename_noreplace(ofd, op, nfd, np):
        ctypes.set_errno(0)
        if sc(nr, ofd, op, nfd, np, RENAME_NOREPLACE) == 0:
          return 0
        return ctypes.get_errno() or errno.EIO
    unavail = (errno.EINVAL, errno.ENOSYS, errno.EOPNOTSUPP, getattr(errno, "ENOTSUP", errno.EOPNOTSUPP))
    o_path = getattr(os, "O_PATH", 0o10000000)
    flags_ro = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC
    flags_path = o_path | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC
    def open_dir_walk(path):
      if not path.startswith(b"/"):
        path = os.path.join(os.fsencode(os.getcwd()), path)
      parts = []
      for comp in path.split(b"/"):
        if not comp or comp == b".":
          continue
        if comp == b"..":
          raise OSError(errno.EINVAL, "path contains parent directory reference")
        parts.append(comp)
      is_ro = True
      try:
        cur = os.open(b"/", flags_ro)
      except PermissionError:
        cur = os.open(b"/", flags_path)
        is_ro = False
      try:
        if () in pin_dirs:
          cst = os.fstat(cur)
          if (cst.st_dev, cst.st_ino) != pin_dirs[()]:
            raise OSError(errno.EPERM, "pinned directory identity changed")
        for idx, comp in enumerate(parts):
          try:
            nxt = os.open(comp, flags_ro, dir_fd=cur)
            is_ro = True
          except PermissionError:
            nxt = os.open(comp, flags_path, dir_fd=cur)
            is_ro = False
          old, cur = cur, nxt
          os.close(old)
          exp_id = pin_dirs.get(tuple(parts[:idx + 1]))
          if exp_id is not None:
            cst = os.fstat(cur)
            if (cst.st_dev, cst.st_ino) != exp_id:
              raise OSError(errno.EPERM, "pinned directory identity changed")
      except BaseException:
        try:
          os.close(cur)
        except OSError:
          pass
        raise
      return cur, parts, is_ro
    def sync_staged_fd(root_fd, root_dev):
      reg_flags = os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC | getattr(os, "O_NONBLOCK", 0)
      synced_inos = set()
      def sync_reg(dfd, name, exp_ino):
        if exp_ino in synced_inos:
          return
        ffd = os.open(name, reg_flags, dir_fd=dfd)
        try:
          fst = os.fstat(ffd)
          if fst.st_dev != root_dev:
            raise OSError(errno.EXDEV, "refusing to cross filesystem boundary")
          if not stat.S_ISREG(fst.st_mode):
            raise OSError(errno.EPERM, "staged regular file changed type")
          os.fsync(ffd)
          synced_inos.add(fst.st_ino)
        finally:
          os.close(ffd)
      pst = os.lstat(b"p", dir_fd=root_fd)
      if pst.st_dev != root_dev:
        raise OSError(errno.EXDEV, "refusing to cross filesystem boundary")
      if stat.S_ISREG(pst.st_mode):
        sync_reg(root_fd, b"p", pst.st_ino)
      elif stat.S_ISDIR(pst.st_mode):
        pfd = os.open(b"p", flags_ro, dir_fd=root_fd)
        try:
          pfst = os.fstat(pfd)
          if pfst.st_dev != root_dev:
            raise OSError(errno.EXDEV, "refusing to cross filesystem boundary")
          pnames = [os.fsencode(n) for n in os.listdir(pfd)]
        except BaseException:
          os.close(pfd)
          raise
        stack = [[pfd, pnames, 0]]
        try:
          while stack:
            frame = stack[-1]
            dfd, names, idx = frame
            if idx >= len(names):
              stack.pop()
              try:
                os.fsync(dfd)
              finally:
                os.close(dfd)
              continue
            entry = names[idx]
            frame[2] = idx + 1
            est = os.lstat(entry, dir_fd=dfd)
            if est.st_dev != root_dev:
              raise OSError(errno.EXDEV, "refusing to cross filesystem boundary")
            if stat.S_ISREG(est.st_mode):
              sync_reg(dfd, entry, est.st_ino)
            elif stat.S_ISDIR(est.st_mode):
              cfd = os.open(entry, flags_ro, dir_fd=dfd)
              try:
                cst = os.fstat(cfd)
                if cst.st_dev != root_dev:
                  raise OSError(errno.EXDEV, "refusing to cross filesystem boundary")
                cnames = [os.fsencode(n) for n in os.listdir(cfd)]
              except BaseException:
                os.close(cfd)
                raise
              stack.append([cfd, cnames, 0])
        finally:
          for frame in stack:
            try:
              os.close(frame[0])
            except OSError:
              pass
      os.fsync(root_fd)
    def empty_dir_fd(root_fd, root_dev, unlock=False):
      if unlock:
        rst = os.fstat(root_fd)
        if (stat.S_IMODE(rst.st_mode) & 0o700) != 0o700:
          os.fchmod(root_fd, stat.S_IMODE(rst.st_mode) | 0o700)
      stack = [[root_fd, [os.fsencode(n) for n in os.listdir(root_fd)], 0, -1, None, None]]
      try:
        while stack:
          frame = stack[-1]
          dfd, names, idx, pfd, name, exp_ino = frame
          if idx >= len(names):
            stack.pop()
            if pfd >= 0:
              os.close(dfd)
              cst = os.lstat(name, dir_fd=pfd)
              if cst.st_dev != root_dev or cst.st_ino != exp_ino:
                raise OSError(errno.EPERM, "directory changed during removal")
              os.rmdir(name, dir_fd=pfd)
            continue
          entry = names[idx]
          frame[2] = idx + 1
          est = os.lstat(entry, dir_fd=dfd)
          if stat.S_ISDIR(est.st_mode):
            if est.st_dev != root_dev:
              raise OSError(errno.EXDEV, "refusing to cross filesystem boundary")
            try:
              cfd = os.open(entry, flags_ro, dir_fd=dfd)
            except PermissionError:
              if not unlock:
                raise
              p_fd = os.open(entry, flags_path, dir_fd=dfd)
              try:
                pst = os.fstat(p_fd)
                if pst.st_dev != root_dev:
                  raise OSError(errno.EXDEV, "refusing to cross filesystem boundary")
                os.chmod(b"/proc/self/fd/%d" % p_fd, stat.S_IMODE(pst.st_mode) | 0o700)
              finally:
                os.close(p_fd)
              cfd = os.open(entry, flags_ro, dir_fd=dfd)
            try:
              cst = os.fstat(cfd)
              if cst.st_dev != root_dev:
                raise OSError(errno.EXDEV, "refusing to cross filesystem boundary")
              if unlock and (stat.S_IMODE(cst.st_mode) & 0o700) != 0o700:
                os.fchmod(cfd, stat.S_IMODE(cst.st_mode) | 0o700)
              cnames = [os.fsencode(n) for n in os.listdir(cfd)]
            except BaseException:
              os.close(cfd)
              raise
            stack.append([cfd, cnames, 0, dfd, entry, cst.st_ino])
          else:
            os.unlink(entry, dir_fd=dfd)
      finally:
        for frame in stack:
          if frame[3] >= 0:
            try:
              os.close(frame[0])
            except OSError:
              pass
    sigset = {signal.SIGINT, signal.SIGTERM}
    src_parent_fd = -1
    dest_dir_fd = -1
    stage_dir_fd = -1
    stage_fd = -1
    stage_name = None
    stage_st = None
    def rmdir_pinned_stage():
      if stage_name is None or stage_st is None or stage_dir_fd < 0:
        return
      try:
        cur = os.lstat(stage_name, dir_fd=stage_dir_fd)
        if cur.st_dev == stage_st.st_dev and cur.st_ino == stage_st.st_ino:
          os.rmdir(stage_name, dir_fd=stage_dir_fd)
      except OSError:
        pass
    def cleanup_stage():
      if stage_fd < 0 or stage_st is None:
        return
      signal.signal(signal.SIGINT, signal.SIG_IGN)
      signal.signal(signal.SIGTERM, signal.SIG_IGN)
      try:
        empty_dir_fd(stage_fd, stage_st.st_dev, unlock=True)
      except OSError:
        pass
      rmdir_pinned_stage()
    def cleanup_empty_stage():
      if stage_name is None or stage_st is None:
        return
      signal.signal(signal.SIGINT, signal.SIG_IGN)
      signal.signal(signal.SIGTERM, signal.SIG_IGN)
      rmdir_pinned_stage()
    try:
      try:
        src_parent_fd, _, _ = open_dir_walk(src_parent)
        dest_dir_fd, dest_parts, dest_dir_ro = open_dir_walk(dest_parent)
      except OSError as exc:
        sys.stderr.write(f"Error: Failed to open payload parent directory: {exc.strerror or exc}\n")
        sys.exit(1)
      if expect_src_id is not None:
        try:
          pre_st = os.lstat(src_base, dir_fd=src_parent_fd)
        except OSError as exc:
          sys.stderr.write(f"Error: Cannot stat source payload: {exc.strerror or exc}\n")
          sys.exit(1)
        if (pre_st.st_dev, pre_st.st_ino) != expect_src_id:
          sys.stderr.write("Error: Source payload identity changed before publish.\n")
          sys.exit(1)
      # 1. Try direct kernel no-replace rename.
      err = -1
      signal.pthread_sigmask(signal.SIG_BLOCK, sigset)
      try:
        err = rename_noreplace(src_parent_fd, src_base, dest_dir_fd, dest_base)
      finally:
        if err != 0:
          signal.pthread_sigmask(signal.SIG_UNBLOCK, sigset)
      if err == 0:
        sys.exit(0)
      if err == errno.EEXIST:
        sys.exit(2)
      if err in unavail:
        sys.stderr.write(f"Error: Safe no-replace rename (renameat2 RENAME_NOREPLACE) is unavailable on this filesystem or kernel: {os.strerror(err)}\n")
        sys.exit(23)
      if err != errno.EXDEV:
        sys.stderr.write(f"Error: Failed to move payload: {os.strerror(err)}\n")
        sys.exit(1)
      # Imported only here: needed only for EXDEV, they cost ~15 ms per mover start.
      import secrets, subprocess
      # 2. EXDEV: create an exclusive 0700 staging directory on the destination
      #    filesystem, copy via pinned fds with GNU cp -axT --sparse=auto,
      #    fsync staged files/dirs and any nested staging ancestors, publish
      #    atomically with renameat2(RENAME_NOREPLACE), fsync dest_dir_fd,
      #    remove STAGEDIR only if it still matches its pinned identity, then
      #    verify and remove SRC through its pinned parent fd.
      try:
        src_st = os.lstat(src_base, dir_fd=src_parent_fd)
      except OSError as exc:
        sys.stderr.write(f"Error: Cannot stat source payload: {exc.strerror or exc}\n")
        sys.exit(1)
      if expect_src_id is not None and (src_st.st_dev, src_st.st_ino) != expect_src_id:
        sys.stderr.write("Error: Source payload identity changed before cross-filesystem copy.\n")
        sys.exit(1)
      try:
        if not dest_dir_ro:
          raise OSError(errno.EACCES, "destination directory is not readable for sync")
        if stage_parent is None:
          stage_dir_fd = dest_dir_fd
          stage_parts = dest_parts
        else:
          stage_dir_fd, stage_parts, _ = open_dir_walk(stage_parent)
          if os.fstat(stage_dir_fd).st_dev != os.fstat(dest_dir_fd).st_dev:
            raise OSError(errno.EXDEV, "staging directory is on a different filesystem from destination")
        try:
          os.lstat(dest_base, dir_fd=dest_dir_fd)
        except FileNotFoundError:
          pass
        else:
          sys.exit(2)
        cand_name = None
        for _ in range(128):
          cand = b".cleaner-stage." + secrets.token_hex(8).encode("ascii")
          try:
            os.mkdir(cand, 0o700, dir_fd=stage_dir_fd)
            cand_name = cand
            break
          except FileExistsError:
            continue
        if cand_name is None:
          raise OSError(errno.EEXIST, "could not allocate exclusive staging directory")
        # Pin the new directory by fd before recording stage_name/stage_st for
        # cleanup: if open or the ownership/mode/device check fails (swap right
        # after mkdir), leave the entry untouched and exit 1.
        sfd = os.open(cand_name, flags_ro, dir_fd=stage_dir_fd)
        try:
          sfst = os.fstat(sfd)
          if sfst.st_uid != os.geteuid() or stat.S_IMODE(sfst.st_mode) & 0o077 or sfst.st_dev != os.fstat(stage_dir_fd).st_dev:
            raise OSError(errno.EPERM, "staging directory changed after creation")
        except BaseException:
          os.close(sfd)
          raise
        stage_fd = sfd
        stage_st = sfst
        stage_name = cand_name
        cp_res = subprocess.run(
          [b"cp", b"-axT", b"--sparse=auto", b"--",
           b"/proc/self/fd/%d/" % src_parent_fd + src_base,
           b"/proc/self/fd/%d/p" % stage_fd],
          pass_fds=(src_parent_fd, stage_fd),
        )
        if cp_res.returncode != 0:
          raise OSError(errno.EIO, f"cp exited with status {cp_res.returncode}")
        # Sync staged payload tree through pinned stage_fd before publication,
        # plus any intermediate staging directories between stage_dir_fd and
        # dest_dir_fd (e.g. newly created aged staging subdirectories).
        sync_staged_fd(stage_fd, stage_st.st_dev)
        if stage_parent is not None and len(dest_parts) > len(stage_parts) + 1 and dest_parts[:len(stage_parts)] == stage_parts:
          dest_st = os.fstat(dest_dir_fd)
          cur = stage_dir_fd
          owned = False
          try:
            for idx, comp in enumerate(dest_parts[len(stage_parts):-1]):
              nxt = os.open(comp, flags_ro, dir_fd=cur)
              try:
                nst = os.fstat(nxt)
                if nst.st_dev != dest_st.st_dev:
                  raise OSError(errno.EXDEV, "destination ancestor crossed filesystem boundary")
                exp_id = pin_dirs.get(tuple(dest_parts[:len(stage_parts) + idx + 1]))
                if exp_id is not None and (nst.st_dev, nst.st_ino) != exp_id:
                  raise OSError(errno.EPERM, "pinned directory identity changed")
                os.fsync(nxt)
              except BaseException:
                os.close(nxt)
                raise
              old, was_owned = cur, owned
              cur, owned = nxt, True
              if was_owned:
                os.close(old)
            lst = os.lstat(dest_parts[-1], dir_fd=cur)
            if lst.st_dev != dest_st.st_dev or lst.st_ino != dest_st.st_ino:
              raise OSError(errno.EPERM, "destination ancestor changed during move")
          finally:
            if owned:
              try:
                os.close(cur)
              except OSError:
                pass
        if expect_src_id is not None:
          cur_pre_st = os.lstat(src_base, dir_fd=src_parent_fd)
          if (cur_pre_st.st_dev, cur_pre_st.st_ino) != expect_src_id:
            raise OSError(errno.EPERM, "source payload identity changed before publish")
        # 3. Publish staged copy atomically without replacement; block INT/TERM
        #    across publish + state update so a signal after publish exits 3.
        pub_err = -1
        signal.pthread_sigmask(signal.SIG_BLOCK, sigset)
        try:
          pub_err = rename_noreplace(stage_fd, b"p", dest_dir_fd, dest_base)
          if pub_err == 0:
            _state[0] = True
        finally:
          signal.pthread_sigmask(signal.SIG_UNBLOCK, sigset)
        if pub_err != 0:
          cleanup_stage()
          stage_name = None
          stage_st = None
          if pub_err == errno.EEXIST:
            sys.exit(2)
          if pub_err in unavail:
            sys.stderr.write(f"Error: Safe no-replace publish (renameat2 RENAME_NOREPLACE) is unavailable on this filesystem or kernel: {os.strerror(pub_err)}\n")
            sys.exit(23)
          sys.stderr.write(f"Error: Failed to publish staged copy: {os.strerror(pub_err)}\n")
          sys.exit(1)
        # Make the published entry in dest_dir_fd durable before unlinking SRC.
        os.fsync(dest_dir_fd)
        rmdir_pinned_stage()
        stage_name = None
        stage_st = None
      except SystemExit:
        if _state[0]:
          cleanup_empty_stage()
          sys.exit(3)
        if stage_fd >= 0 and stage_st is not None:
          cleanup_stage()
        raise
      except OSError as exc:
        if _state[0]:
          cleanup_empty_stage()
          sys.stderr.write(f"Error: Cross-filesystem move post-publish sync failed: {exc.strerror or exc}\n")
          sys.exit(3)
        if stage_fd >= 0 and stage_st is not None:
          cleanup_stage()
        sys.stderr.write(f"Error: Cross-filesystem move failed: {exc.strerror or exc}\n")
        sys.exit(1)
      except BaseException:
        if _state[0]:
          cleanup_empty_stage()
          sys.exit(3)
        if stage_fd >= 0 and stage_st is not None:
          cleanup_stage()
        raise
      finally:
        # Forget each fd before closing it: a signal right after close() must not make
        # the outer finally close it again.
        for fd in {stage_fd, stage_dir_fd if stage_dir_fd != dest_dir_fd else -1} - {-1}:
          try:
            os.close(fd)
          except OSError:
            pass
        stage_fd = -1
        if stage_dir_fd != dest_dir_fd:
          stage_dir_fd = -1
      # 4. Published successfully; verify source (st_dev, st_ino) via pinned
      #    src_parent_fd and remove source without path-based resolution.
      src_fd = -1
      try:
        cur_st = os.lstat(src_base, dir_fd=src_parent_fd)
        if cur_st.st_dev != src_st.st_dev or cur_st.st_ino != src_st.st_ino:
          sys.exit(3)
        if stat.S_ISDIR(src_st.st_mode):
          if not stat.S_ISDIR(cur_st.st_mode):
            sys.exit(3)
          src_fd = os.open(src_base, flags_ro, dir_fd=src_parent_fd)
          fd_st = os.fstat(src_fd)
          if fd_st.st_dev != src_st.st_dev or fd_st.st_ino != src_st.st_ino or not stat.S_ISDIR(fd_st.st_mode):
            sys.exit(3)
          empty_dir_fd(src_fd, src_st.st_dev, unlock=False)
          fd, src_fd = src_fd, -1
          os.close(fd)
          fin_st = os.lstat(src_base, dir_fd=src_parent_fd)
          if fin_st.st_dev != src_st.st_dev or fin_st.st_ino != src_st.st_ino:
            sys.exit(3)
          os.rmdir(src_base, dir_fd=src_parent_fd)
        else:
          if stat.S_ISDIR(cur_st.st_mode):
            sys.exit(3)
          os.unlink(src_base, dir_fd=src_parent_fd)
      except BaseException:
        sys.exit(3)
      finally:
        if src_fd >= 0:
          try:
            os.close(src_fd)
          except OSError:
            pass
      sys.exit(0)
    finally:
      for fd in {stage_fd, stage_dir_fd, dest_dir_fd, src_parent_fd} - {-1}:
        try:
          os.close(fd)
        except OSError:
          pass
_main()'

# Build readonly single-line Python -c invocation once so sudo invocations
# (and MOCK_SUDO_LOG) stay on one line per call and inherited environment
# values are ignored.
_payload_move_py_build="${_PAYLOAD_MOVE_PY//\\/\\\\}"
_payload_move_py_build="${_payload_move_py_build//\"/\\\"}"
_payload_move_py_build="${_payload_move_py_build//$'\n'/\\n}"
readonly _PAYLOAD_MOVE_PY_ONELINE="exec(\"# payload-move-noreplace\\n${_payload_move_py_build}\")"
unset _payload_move_py_build

# Rename SRC to DEST with GNU mv --no-copy -vnT (no copy fallback), keeping
# cleaner.lock (fd 9) open in the command-substitution supervisor until mv
# exits while closing fd 9 in mv and closing the JSON result fd (8) in both.
# Exit codes: 0 moved, 2 EEXIST (destination exists), 18 EXDEV, 1 other error.
_mv_noreplace_rename_only() {
  local src="$1" dest="$2" out="" rc=0 mv_prog="" mv_msg=""
  out=$(
    exec 8>&- 7<&- 6<&-
    trap : INT TERM HUP QUIT
    local sup_rc=0
    LC_ALL=C mv --no-copy -vnT -- "$src" "$dest" 2>&1 9>&- || sup_rc=$?
    exit "$sup_rc"
  ) || rc=$?
  if [[ "$rc" -eq 0 ]]; then
    if [[ "$out" == "renamed "* && "$out" != *$'\n'* ]]; then
      return 0
    fi
    return 2
  fi
  if [[ "$out" == *": "* && "$out" != *$'\n'* ]]; then
    mv_prog="${out%%: *}"
    mv_msg="${out#*: }"
    if [[ "$mv_prog" == "mv" || "$mv_prog" == */mv ]]; then
      if [[ "$mv_msg" == "cannot move "*": Invalid cross-device link" ]]; then
        return 18
      fi
      if [[ "$mv_msg" == "not replacing "* ]]; then
        return 2
      fi
    fi
  fi
  [[ -n "$out" ]] && printf '%s\n' "$out" >&2
  return 1
}

# Remove an exclusively created staging directory without following symlinks or
# crossing filesystem boundaries.
_payload_stage_cleanup_local() {
  local stage="$1"
  [[ -n "$stage" && "$stage" != "/" ]] || return 0
  if [[ ! -L "$stage" && -d "$stage" ]]; then
    find -P "$stage" -xdev -type d -exec chmod u+rwx -- {} + 2>/dev/null || true
    rm -rf --one-file-system -- "$stage" 2>/dev/null || true
  else
    rm -f -- "$stage" 2>/dev/null || true
  fi
}

# True when DIR and every ancestor up to "/" are existing real directories
# owned by root (uid 0) and not group- or other-writable.
_payload_root_dir_chain_safe() {
  local dir="$1" cur="" base_pwd="" st="" uid="" mode=""
  if [[ "$dir" != /* ]]; then
    base_pwd=$(pwd -P 2>/dev/null) || return 1
    [[ "$base_pwd" == /* ]] || return 1
    if [[ "$dir" == "." ]]; then
      dir="$base_pwd"
    else
      dir="${base_pwd%/}/${dir#./}"
    fi
  fi
  while [[ ${#dir} -gt 1 && "$dir" == */ ]]; do dir=${dir%/}; done
  [[ "$dir" == /* && "$dir" != */. && "$dir" != */./* && "$dir" != */.. && "$dir" != */../* ]] || return 1
  cur="$dir"
  while true; do
    while [[ ${#cur} -gt 1 && "$cur" == */ ]]; do cur=${cur%/}; done
    [[ ! -L "$cur" && -d "$cur" ]] || return 1
    st=$(LC_ALL=C stat -c '%u %a' -- "$cur" 2>/dev/null) || return 1
    read -r uid mode <<< "$st"
    [[ "$uid" == "0" && "$mode" =~ ^[0-7]+$ ]] || return 1
    # shellcheck disable=SC2004
    (( (8#$mode & 8#022) == 0 )) || return 1
    [[ "$cur" == "/" ]] && break
    cur="${cur%/*}"
    [[ -n "$cur" ]] || cur="/"
  done
  return 0
}

# Same-filesystem half of a payload move without Python: rename SRC to DEST with
# GNU mv --no-copy -vnT, only where DEST_PARENT's filesystem implements
# RENAME_NOREPLACE (checked by magic number; elsewhere GNU mv -n falls back to a
# racy lstat + rename; note that a seccomp profile blocking renameat2 cannot be
# detected without Python 3). Returns 18 on EXDEV and 23 when this path is
# unavailable (messages only unless QUIET is "quiet"); other codes as
# _mv_noreplace_rename_only.
_payload_rename_same_fs() {
  local src="$1" dest="$2" dest_parent="$3" quiet="${4:-}" fsmagic=""
  if _mv_lacks_no_copy; then
    [[ "$quiet" == quiet ]] || echo "Error: Safe no-replace payload move requires Python 3 or GNU mv --no-copy." >&2
    return 23
  fi
  [[ ! -L "$dest_parent" && -d "$dest_parent" ]] || return 1
  fsmagic=$(exec 9>&- 8>&- 7<&- 6<&-; LC_ALL=C stat -f -c '%t' -- "$dest_parent" 2>/dev/null) || fsmagic=""
  fsmagic=${fsmagic,,}
  while [[ "$fsmagic" == 0?* ]]; do fsmagic=${fsmagic#0}; done
  case "$fsmagic" in
    ef53|9123683e|58465342|1021994|f2f52010|ca451a4e|794c7630) ;;
    *)
      [[ "$quiet" == quiet ]] || echo "Error: Safe no-replace payload move without Python 3 requires a filesystem supporting RENAME_NOREPLACE (ext2/ext3/ext4, btrfs, xfs, tmpfs, f2fs, bcachefs, or overlayfs); '${dest_parent}' has filesystem magic '0x${fsmagic:-unknown}'." >&2
      return 23
      ;;
  esac
  _mv_noreplace_rename_only "$src" "$dest"
}

# Shell fallback when Python 3 is unavailable: requires GNU mv --no-copy and a
# destination filesystem whose kernel renameat2 implements RENAME_NOREPLACE
# (otherwise GNU mv --no-copy -n silently falls back to racy lstat + renameat;
# note that a seccomp profile blocking renameat2 cannot be detected without
# Python 3). Stages cross-filesystem (EXDEV) copies in an exclusive 0700
# directory via GNU cp -axT --sparse=auto, syncs the staging filesystem via
# sync -f (flushing staged files/dirs and newly created staging subdirs without
# path-walking symlinks or FIFOs), publishes without replacement, syncs
# DEST_PARENT, then checks source (st_dev, st_ino) before removing it.
_payload_move_shell_fallback() {
  local src="$1" dest="$2" stage_parent="${3:-}" expect_src_id="${4:-}" rc=0 dest_parent="" dest_base=""
  local dp_dev="" sp_dev="" src_id="" src_is_dir=false
  local stage="" published=false child_pid="" cp_rc=0 sync_rc=0 pub_rc=0 cur_id="" rm_rc=0 fb_sig_rc=0
  while [[ ${#src} -gt 1 && "$src" == */ ]]; do src=${src%/}; done
  while [[ ${#dest} -gt 1 && "$dest" == */ ]]; do dest=${dest%/}; done
  [[ -n "$src" && -n "$dest" && "$dest" != "/" ]] || return 1
  if [[ "$dest" == */* ]]; then
    dest_parent="${dest%/*}"
    [[ -n "$dest_parent" ]] || dest_parent="/"
  else
    dest_parent="."
  fi
  dest_base="${dest##*/}"
  [[ -n "$dest_base" && "$dest_base" != "." && "$dest_base" != ".." ]] || return 1
  if [[ -n "$stage_parent" ]]; then
    while [[ ${#stage_parent} -gt 1 && "$stage_parent" == */ ]]; do stage_parent=${stage_parent%/}; done
    [[ -n "$stage_parent" ]] || return 1
  else
    stage_parent="$dest_parent"
  fi
  if [[ "$dest_parent" != /* && "$dest_parent" != . && "$dest_parent" != ./* ]]; then
    dest_parent="./$dest_parent"
  fi
  if [[ "$stage_parent" != /* && "$stage_parent" != . && "$stage_parent" != ./* ]]; then
    stage_parent="./$stage_parent"
  fi
  if [[ -n "$expect_src_id" ]]; then
    [[ "$expect_src_id" =~ ^[0-9]+:[0-9]+$ ]] || return 1
    src_id=$(LC_ALL=C stat -c '%d:%i' -- "$src" 2>/dev/null) || return 1
    [[ "$src_id" == "$expect_src_id" ]] || return 1
  fi
  _payload_rename_same_fs "$src" "$dest" "$dest_parent" || rc=$?
  if [[ "$rc" -ne 18 ]]; then
    return "$rc"
  fi
  # Path-based staging as root is safe only when staging/destination parents
  # and every ancestor up to "/" are root-owned and not group/other-writable.
  if (( EUID == 0 )); then
    local src_parent="."
    if [[ "$src" == */* ]]; then
      src_parent="${src%/*}"
      [[ -n "$src_parent" ]] || src_parent="/"
    fi
    if ! _payload_root_dir_chain_safe "$src_parent" || ! _payload_root_dir_chain_safe "$stage_parent" \
       || ! _payload_root_dir_chain_safe "$dest_parent"; then
      echo "Error: Cross-filesystem payload moves as root without Python 3 require root-owned, non-group/other-writable source, destination and staging ancestors; leaving '$src' in place." >&2
      return 23
    fi
  fi
  [[ ! -L "$stage_parent" && -d "$stage_parent" ]] || return 1
  dp_dev=$(LC_ALL=C stat -c '%d' -- "$dest_parent" 2>/dev/null) || return 1
  sp_dev=$(LC_ALL=C stat -c '%d' -- "$stage_parent" 2>/dev/null) || return 1
  [[ -n "$dp_dev" && "$dp_dev" == "$sp_dev" ]] || return 1
  [[ ! -e "$dest" && ! -L "$dest" ]] || return 2
  src_id=$(LC_ALL=C stat -c '%d:%i' -- "$src" 2>/dev/null) || return 1
  [[ -n "$src_id" ]] || return 1
  if [[ -n "$expect_src_id" && "$src_id" != "$expect_src_id" ]]; then
    return 1
  fi
  [[ ! -L "$src" && -d "$src" ]] && src_is_dir=true
  (
    # shellcheck disable=SC2329  # invoked via INT/TERM traps below
    _on_fb_sig() {
      local sig_rc="$1"
      trap '' INT TERM
      if [[ -n "$child_pid" ]]; then
        kill -TERM "$child_pid" 2>/dev/null || true
        wait "$child_pid" 2>/dev/null || true
      fi
      if [[ "$published" == true ]]; then
        [[ -n "$stage" ]] && rmdir -- "$stage" 2>/dev/null || true
        exit 3
      fi
      [[ -n "$stage" ]] && _payload_stage_cleanup_local "$stage"
      exit "$sig_rc"
    }
    trap '_on_fb_sig 130' INT
    trap '_on_fb_sig 143' TERM
    stage=$(umask 077; mktemp -d -- "$stage_parent/.cleaner-stage.XXXXXXXXXX") || exit 1
    cp -axT --sparse=auto -- "$src" "$stage/p" &
    child_pid=$!
    wait "$child_pid" || cp_rc=$?
    child_pid=""
    if [[ "$cp_rc" -ne 0 ]]; then
      _payload_stage_cleanup_local "$stage"
      exit 1
    fi
    # Flush the destination filesystem (staged files, staged directories, and
    # any newly created staging ancestors) via syncfs before publication without
    # path-walking symlinks, FIFOs, sockets, or devices inside $stage/p.
    if [[ -L "$stage" || ! -d "$stage" ]]; then
      _payload_stage_cleanup_local "$stage"
      exit 1
    fi
    sync_rc=0
    sync -f -- "$stage" &
    child_pid=$!
    wait "$child_pid" || sync_rc=$?
    child_pid=""
    if [[ "$sync_rc" -ne 0 ]]; then
      _payload_stage_cleanup_local "$stage"
      exit 1
    fi
    if [[ -n "$expect_src_id" ]]; then
      cur_id=$(LC_ALL=C stat -c '%d:%i' -- "$src" 2>/dev/null) || cur_id=""
      if [[ "$cur_id" != "$expect_src_id" ]]; then
        _payload_stage_cleanup_local "$stage"
        exit 1
      fi
    fi
    fb_sig_rc=0
    trap 'fb_sig_rc=130' INT
    trap 'fb_sig_rc=143' TERM
    _mv_noreplace_rename_only "$stage/p" "$dest" || pub_rc=$?
    if [[ "$pub_rc" -eq 0 ]]; then
      published=true
    elif [[ ! -e "$stage/p" && ! -L "$stage/p" ]] && { [[ -e "$dest" || -L "$dest" ]]; }; then
      published=true
    fi
    trap '_on_fb_sig 130' INT
    trap '_on_fb_sig 143' TERM
    if [[ "$fb_sig_rc" -ne 0 ]]; then
      _on_fb_sig "$fb_sig_rc"
    fi
    if [[ "$pub_rc" -ne 0 ]]; then
      if [[ "$published" == true ]]; then
        rmdir -- "$stage" 2>/dev/null || true
        exit 3
      fi
      _payload_stage_cleanup_local "$stage"
      [[ "$pub_rc" -eq 2 ]] && exit 2
      exit 1
    fi
    # Sync the destination parent directory before unlinking the source.
    if [[ -L "$dest_parent" || ! -d "$dest_parent" ]]; then
      rmdir -- "$stage" 2>/dev/null || true
      exit 3
    fi
    sync_rc=0
    sync -- "$dest_parent" &
    child_pid=$!
    wait "$child_pid" || sync_rc=$?
    child_pid=""
    if [[ "$sync_rc" -ne 0 ]]; then
      rmdir -- "$stage" 2>/dev/null || true
      exit 3
    fi
    rmdir -- "$stage" 2>/dev/null || true
    stage=""
    cur_id=$(LC_ALL=C stat -c '%d:%i' -- "$src" 2>/dev/null) || exit 3
    [[ "$cur_id" == "$src_id" ]] || exit 3
    if [[ "$src_is_dir" == true ]]; then
      rm -rf --one-file-system -- "$src" &
      child_pid=$!
      wait "$child_pid" || rm_rc=$?
      child_pid=""
      [[ "$rm_rc" -eq 0 ]] || exit 3
    else
      unlink -- "$src" || exit 3
    fi
    exit 0
  )
}

# Cached check for python3 inside sudo's secure_path (never the caller's PATH).
_sudo_has_python3() {
  if [[ -z "${_SUDO_HAS_PYTHON3:-}" ]]; then
    if with_sudo true sh -c 'command -v python3 >/dev/null 2>&1'; then
      _SUDO_HAS_PYTHON3=true
    else
      _SUDO_HAS_PYTHON3=false
    fi
  fi
  [[ "$_SUDO_HAS_PYTHON3" == true ]]
}

# Cached check, inside sudo's secure_path, that GNU mv lacks --no-copy.
_sudo_mv_lacks_no_copy() {
  if [[ -z "${_SUDO_MV_LACKS_NO_COPY:-}" ]]; then
    local mv_help=""
    if mv_help=$(with_sudo true env LC_ALL=C mv --help 2>/dev/null) \
       && [[ "$mv_help" == *"--no-target-directory"* && "$mv_help" != *"--no-copy"* ]]; then
      _SUDO_MV_LACKS_NO_COPY=true
    else
      _SUDO_MV_LACKS_NO_COPY=false
    fi
  fi
  [[ "$_SUDO_MV_LACKS_NO_COPY" == true ]]
}

# Check before staging a quarantine mapping that the mover (and rename-only
# metadata compaction) has either Python 3 or GNU mv --no-copy available, so a
# legacy coreutils host without Python 3 never appends an unremovable pending row.
_quarantine_mover_prereqs_ok() {
  local use_sudo="$1"
  if [[ "$use_sudo" == true ]]; then
    if ! _sudo_has_python3 && _sudo_mv_lacks_no_copy; then
      echo "Error: Safe no-replace payload move requires Python 3 or GNU mv --no-copy." >&2
      return 1
    fi
    if ! command -v python3 >/dev/null 2>&1 && _mv_lacks_no_copy; then
      echo "Error: Rename-only metadata replacement requires GNU mv --no-copy or Python 3." >&2
      return 1
    fi
    return 0
  fi
  if ! command -v python3 >/dev/null 2>&1 && _mv_lacks_no_copy; then
    echo "Error: Safe no-replace payload move requires Python 3 or GNU mv --no-copy." >&2
    return 1
  fi
  return 0
}

# Safely retire an empty privileged aged staging directory after a pre-publish
# exit-23 failure: re-verify q_target and every ancestor as real directories
# inside the same root step immediately before find -empty -delete.
_retire_aged_staging_privileged() {
  local dir="" script="" check_pin=false
  strip_trailing_slashes_to dir "$1"
  [[ -n "$dir" && "$dir" == /* && "$dir" != "/" ]] || return 1
  if _quarantine_path_in_pinned_session "$dir"; then
    check_pin=true
  fi
  check_tree_mounts true "$dir" >/dev/null 2>&1 || return 1
  # shellcheck disable=SC2016
  {
    script='dir=$1; [[ -d "$dir" && ! -L "$dir" ]] || exit 1; '
    script+='cur=$dir; while [[ "$cur" == /?* ]]; do cur=${cur%/*}; [[ -n "$cur" ]] || break; '
    script+='[[ ! -L "$cur" && -d "$cur" ]] || exit 1; done; '
    if [[ "$check_pin" == true ]]; then
      script+="q_base=\$2; q_sess=\$3; [[ -d \"\$q_base\" && ! -L \"\$q_base\" && -d \"\$q_sess\" && ! -L \"\$q_sess\" ]] || exit 1; "
      script+="[[ \"\$(LC_ALL=C stat -c '%d:%i' -- \"\$q_base\" 2>/dev/null)\" == '${_QUARANTINE_BASE_ID}' ]] || exit 1; "
      script+="[[ \"\$(LC_ALL=C stat -c '%d:%i' -- \"\$q_sess\" 2>/dev/null)\" == '${_QUARANTINE_SESSION_ID}' ]] || exit 1; "
    fi
    script+='find -P "$dir" -xdev -depth -type d -empty -delete 2>/dev/null || exit 1; '
    script+='[[ ! -e "$dir" && ! -L "$dir" ]]'
  }
  if [[ "$check_pin" == true ]]; then
    with_sudo true bash -c "$script" _ "$dir" "$_QUARANTINE_BASE_PHYS" "$_QUARANTINE_SESSION_PATH"
  else
    with_sudo true bash -c "$script" _ "$dir"
  fi
}

# Publish a payload move with kernel no-replace rename (renameat2 with
# RENAME_NOREPLACE); on EXDEV, copy via GNU cp into an exclusive 0700 staging
# directory (in optional STAGE_PARENT or DEST's parent) and publish without
# replacement before verifying and removing the source. Every transfer child
# runs under an unprivileged supervisor subshell that retains cleaner.lock
# (fd 9) until the child exits (defeating bash's exec optimization with an
# explicit rc capture and exit) while closing fd 9 in the transfer child and
# closing the JSON result fd (8) in both.
# Exit codes: 0 moved, 1 error before publish, 2 EEXIST conflict,
# 3 published after EXDEV but source removal failed, 23 safe publish unavailable.
_move_payload_noreplace() {
  local use_sudo="$1" src="$2" dest="$3" stage_parent="${4:-}" expect_src_id="${5:-}" helper_defs=""
  local -a py_stage_args=() py_pin_args=() py_src_id_args=()
  local need_pin_base=false need_pin_sess=false pin_p=""
  local q_base="${_QUARANTINE_BASE_PHYS:-}" q_base_id="${_QUARANTINE_BASE_ID:-}"
  local q_sess="${_QUARANTINE_SESSION_PATH:-}" q_sess_id="${_QUARANTINE_SESSION_ID:-}"
  [[ -n "$stage_parent" ]] && py_stage_args=(--stage-dir "$stage_parent")
  if [[ -n "$expect_src_id" ]]; then
    [[ "$expect_src_id" =~ ^[0-9]+:[0-9]+$ ]] || return 1
    py_src_id_args=(--expect-src-id "$expect_src_id")
  fi
  if [[ -n "$q_base" && "$q_base_id" =~ ^[0-9]+:[0-9]+$ ]]; then
    for pin_p in "$src" "$dest" "$stage_parent"; do
      [[ -n "$pin_p" ]] || continue
      if [[ -n "$q_sess" && "$q_sess_id" =~ ^[0-9]+:[0-9]+$ \
            && ( "$pin_p" == "$q_sess" || "$pin_p" == "$q_sess/"* ) ]]; then
        need_pin_base=true
        need_pin_sess=true
        break
      elif [[ "$pin_p" == "$q_base" || "$pin_p" == "$q_base/"* ]]; then
        need_pin_base=true
      fi
    done
    if [[ "$need_pin_base" == true ]]; then
      py_pin_args+=(--pin-dir "${q_base}=${q_base_id}")
    fi
    if [[ "$need_pin_sess" == true ]]; then
      py_pin_args+=(--pin-dir "${q_sess}=${q_sess_id}")
    fi
  fi
  if [[ "$use_sudo" == true ]]; then
    if _sudo_has_python3; then
      (
        exec 8>&- 7<&- 6<&-
        trap : INT TERM HUP QUIT
        local sup_rc=0
        with_sudo true python3 -IBS -c "$_PAYLOAD_MOVE_PY_ONELINE" "${py_stage_args[@]}" "${py_pin_args[@]}" "${py_src_id_args[@]}" -- "$src" "$dest" || sup_rc=$?
        exit "$sup_rc"
      )
      return
    fi
    helper_defs=$(declare -f _mv_lacks_no_copy _mv_noreplace_rename_only _payload_rename_same_fs _payload_stage_cleanup_local _payload_root_dir_chain_safe _payload_move_shell_fallback)
    (
      exec 8>&- 7<&- 6<&-
      trap : INT TERM HUP QUIT
      local sup_rc=0 pin_guard=""
      if [[ "$need_pin_base" == true ]]; then
        # shellcheck disable=SC2016
        pin_guard='[[ -d "$4" && ! -L "$4" && "$(LC_ALL=C stat -c "%d:%i" -- "$4" 2>/dev/null)" == "$5" ]] || exit 1; '
      fi
      if [[ "$need_pin_sess" == true ]]; then
        # shellcheck disable=SC2016
        pin_guard+='[[ -d "$6" && ! -L "$6" && "$(LC_ALL=C stat -c "%d:%i" -- "$6" 2>/dev/null)" == "$7" ]] || exit 1; '
      fi
      # shellcheck disable=SC2016
      with_sudo true bash -c "$helper_defs"$'\n'"$pin_guard"'trap true INT TERM; rc=0; _payload_move_shell_fallback "$1" "$2" "$3" "$8" || rc=$?; [[ "$rc" -ne 0 ]] && exit "$rc"; '"$pin_guard"'exit 0' _ "$src" "$dest" "$stage_parent" "$q_base" "$q_base_id" "$q_sess" "$q_sess_id" "$expect_src_id" || sup_rc=$?
      exit "$sup_rc"
    )
    return
  fi
  if command -v python3 >/dev/null 2>&1; then
    # A move made with the invoking user's own rights (use_sudo=false, EUID != 0)
    # crosses no privilege boundary: any process able to swap the session or
    # plant a symlink in it could equally delete the payload and quarantine.meta
    # directly, so fd pinning protects nothing there and costs ~15 ms per file.
    # Try the same-filesystem mv fast path for every unprivileged move (pinned
    # or not) and fall back to _PAYLOAD_MOVE_PY (with --pin-dir) only on 18/23.
    # Direct root runs (EUID == 0) always walk O_NOFOLLOW parent descriptors
    # (and any --pin-dir checks) in _PAYLOAD_MOVE_PY when python3 is available.
    if [[ "$EUID" -ne 0 ]]; then
      local fast_rc=0 dest_parent="." dest_base="" src_base=""
      while [[ ${#src} -gt 1 && "$src" == */ ]]; do src=${src%/}; done
      while [[ ${#dest} -gt 1 && "$dest" == */ ]]; do dest=${dest%/}; done
      if [[ -n "$src" && "$src" != "/" && -n "$dest" && "$dest" != "/" ]]; then
        dest_base="${dest##*/}"
        src_base="${src##*/}"
        if [[ -n "$dest_base" && "$dest_base" != "." && "$dest_base" != ".." \
              && -n "$src_base" && "$src_base" != "." && "$src_base" != ".." ]]; then
          [[ "$dest" == */* ]] && dest_parent="${dest%/*}"
          [[ -n "$dest_parent" ]] || dest_parent="/"
          if [[ "$dest_parent" != /* && "$dest_parent" != . && "$dest_parent" != ./* ]]; then
            dest_parent="./$dest_parent"
          fi
          if [[ -n "$expect_src_id" ]]; then
            local fast_src_id=""
            fast_src_id=$(exec 9>&- 8>&- 7<&- 6<&-; LC_ALL=C stat -c '%d:%i' -- "$src" 2>/dev/null) || return 1
            [[ "$fast_src_id" == "$expect_src_id" ]] || return 1
          fi
          _payload_rename_same_fs "$src" "$dest" "$dest_parent" quiet || fast_rc=$?
          case "$fast_rc" in
            18|23) ;;
            *) return "$fast_rc" ;;
          esac
        fi
      fi
    fi
    (
      exec 8>&- 7<&- 6<&-
      trap : INT TERM HUP QUIT
      local sup_rc=0
      python3 -IBS -c "$_PAYLOAD_MOVE_PY_ONELINE" "${py_stage_args[@]}" "${py_pin_args[@]}" "${py_src_id_args[@]}" -- "$src" "$dest" 9>&- || sup_rc=$?
      exit "$sup_rc"
    )
    return
  fi
  (
    exec 8>&- 7<&- 6<&-
    trap : INT TERM HUP QUIT
    local sup_rc=0
    (
      exec 9>&-
      trap true INT TERM
      if [[ "$need_pin_base" == true ]]; then
        [[ -d "$q_base" && ! -L "$q_base" && "$(LC_ALL=C stat -c '%d:%i' -- "$q_base" 2>/dev/null)" == "$q_base_id" ]] || exit 1
      fi
      if [[ "$need_pin_sess" == true ]]; then
        [[ -d "$q_sess" && ! -L "$q_sess" && "$(LC_ALL=C stat -c '%d:%i' -- "$q_sess" 2>/dev/null)" == "$q_sess_id" ]] || exit 1
      fi
      local fb_rc=0
      _payload_move_shell_fallback "$src" "$dest" "$stage_parent" "$expect_src_id" || fb_rc=$?
      [[ "$fb_rc" -eq 0 ]] || exit "$fb_rc"
      if [[ "$need_pin_base" == true ]]; then
        [[ -d "$q_base" && ! -L "$q_base" && "$(LC_ALL=C stat -c '%d:%i' -- "$q_base" 2>/dev/null)" == "$q_base_id" ]] || exit 1
      fi
      if [[ "$need_pin_sess" == true ]]; then
        [[ -d "$q_sess" && ! -L "$q_sess" && "$(LC_ALL=C stat -c '%d:%i' -- "$q_sess" 2>/dev/null)" == "$q_sess_id" ]] || exit 1
      fi
      exit 0
    ) || sup_rc=$?
    exit "$sup_rc"
  )
}

# Move one aged/filtered file into quarantine, checking the file and both
# paths in the same sudo call as the no-replace move. Args after DEST_FILE are
# find predicates.
# Exit codes: 0 moved, 10 staging dir unsafe/mkdir failed, 11 target root
# changed, 12 source ancestor chain unsafe, 13 destination exists,
# 14 move failed or could not be verified, 16 source link count is not
# verifiably one, 17 no longer matches, 23 safe no-replace publish unavailable.
quarantine_privileged_aged_move() {
  local clean_path="" file="$2" clean_q_target="" dest_file="$4" script="" py_q="" helper_defs=""
  strip_trailing_slashes_to clean_path "$1"
  strip_trailing_slashes_to clean_q_target "$3"
  [[ -n "$clean_path" && "$clean_path" == /* && "$clean_path" != "/" ]] || return 11
  [[ -n "$clean_q_target" && "$clean_q_target" == /* && "$clean_q_target" != "/" ]] || return 10
  # shellcheck disable=SC2016
  {
    script='path=$1; file=$2; q_target=$3; dest_file=$4; printf -v nl "\n"; '
    script+='[[ ! -L "$path" && -d "$path" ]] || exit 11; '
    script+='cur=$path; while [[ "$cur" == /?* ]]; do cur=${cur%/*}; [[ -n "$cur" ]] || break; '
    script+='if [[ -L "$cur" ]] || [[ -e "$cur" && ! -d "$cur" ]]; then exit 11; fi; done; '
    script+='resolved=$(realpath -e -- "$path" 2>/dev/null && printf ".") || exit 11; '
    script+='resolved=${resolved%.}; resolved=${resolved%"$nl"}; [[ "$resolved" == "$path" ]] || exit 11; '
    script+='[[ "$file" == "$path/"?* && "$file" != */ ]] || exit 12; rel=${file#"$path"/}; '
    script+='cur=$path; rest=$rel; while [[ "$rest" == */* ]]; do comp=${rest%%/*}; rest=${rest#*/}; '
    script+='[[ -n "$comp" && "$comp" != "." && "$comp" != ".." ]] || exit 12; '
    script+='cur="$cur/$comp"; [[ ! -L "$cur" && -d "$cur" ]] || exit 12; done; '
    script+='[[ -n "$rest" && "$rest" != "." && "$rest" != ".." ]] || exit 12; '
    script+='[[ "$dest_file" == "$q_target/$rel" ]] || exit 10; [[ ! -L "$q_target" && -d "$q_target" ]] || exit 10; '
    script+='q_session=${q_target%/*}; q_root=${q_session%/*}; '
    script+='[[ -n "$q_root" && "$q_root" == /* && "$q_root" != "$q_session" ]] || exit 10; '
    script+='cur=$q_target; while [[ "$cur" == /?* ]]; do cur=${cur%/*}; [[ -n "$cur" ]] || break; '
    script+='if [[ -L "$cur" ]] || [[ -e "$cur" && ! -d "$cur" ]]; then exit 10; fi; done; '
    if _quarantine_path_in_pinned_session "$clean_q_target"; then
      script+="[[ \"\$(LC_ALL=C stat -c '%d:%i' -- \"\$q_session\" 2>/dev/null)\" == '${_QUARANTINE_SESSION_ID}' ]] || exit 10; "
      script+="[[ \"\$(LC_ALL=C stat -c '%d:%i' -- \"\$q_root\" 2>/dev/null)\" == '${_QUARANTINE_BASE_ID}' ]] || exit 10; "
    fi
    script+='cur=$q_target; rest=$rel; while [[ "$rest" == */* ]]; do comp=${rest%%/*}; rest=${rest#*/}; '
    script+='cur="$cur/$comp"; if [[ -e "$cur" || -L "$cur" ]]; then [[ ! -L "$cur" && -d "$cur" ]] || exit 10; '
    script+='else mkdir -- "$cur" || exit 10; fi; done; '
    script+='if [[ -e "$dest_file" || -L "$dest_file" ]]; then exit 13; fi; '
    script+='links=$(find -P "$file" -maxdepth 0 "${@:5}" -printf %n) || exit 16; '
    script+='[[ -n "$links" ]] || exit 17; [[ "$links" == 1 ]] || exit 16; '
    script+='pre_id=$(LC_ALL=C stat --printf="%d:%i:%.9W:%f:%s:%.9Y" -- "$file" 2>/dev/null) || exit 14; '
    if _sudo_has_python3; then
      py_q="'${_PAYLOAD_MOVE_PY_ONELINE//\'/\'\\\'\'}'"
      if _quarantine_path_in_pinned_session "$clean_q_target"; then
        script+="mv_rc=0; python3 -IBS -c ${py_q} --stage-dir \"\$q_root\" --pin-dir \"\$q_root=${_QUARANTINE_BASE_ID}\" --pin-dir \"\$q_session=${_QUARANTINE_SESSION_ID}\" -- \"\$file\" \"\$dest_file\" || mv_rc=\$?; "
      else
        script+="mv_rc=0; python3 -IBS -c ${py_q} --stage-dir \"\$q_root\" -- \"\$file\" \"\$dest_file\" || mv_rc=\$?; "
      fi
    else
      helper_defs=$(declare -f _mv_lacks_no_copy _mv_noreplace_rename_only _payload_rename_same_fs _payload_stage_cleanup_local _payload_root_dir_chain_safe _payload_move_shell_fallback)
      script="$helper_defs"$'\n'"$script"'trap true INT TERM; mv_rc=0; _payload_move_shell_fallback "$file" "$dest_file" "$q_root" || mv_rc=$?; '
      if _quarantine_path_in_pinned_session "$clean_q_target"; then
        script+="if [[ \"\$mv_rc\" -eq 0 ]]; then [[ -d \"\$q_session\" && ! -L \"\$q_session\" && \"\$(LC_ALL=C stat -c '%d:%i' -- \"\$q_session\" 2>/dev/null)\" == '${_QUARANTINE_SESSION_ID}' && -d \"\$q_root\" && ! -L \"\$q_root\" && \"\$(LC_ALL=C stat -c '%d:%i' -- \"\$q_root\" 2>/dev/null)\" == '${_QUARANTINE_BASE_ID}' ]] || exit 14; fi; "
      fi
    fi
    script+='if [[ "$mv_rc" -eq 2 ]]; then exit 13; elif [[ "$mv_rc" -eq 23 ]]; then exit 23; elif [[ "$mv_rc" -ne 0 ]]; then exit 14; fi; '
    script+='post_id=$(LC_ALL=C stat --printf="%d:%i:%.9W:%f:%s:%.9Y" -- "$dest_file" 2>/dev/null) || exit 14; '
    script+='rc=0; error=$(LC_ALL=C stat -- "$file" 2>&1 >/dev/null) || rc=$?; '
    script+='[[ "$rc" == 1 && "$error" == "stat: cannot stat"*": No such file or directory" ]] || exit 14; '
    script+='printf "%s %s\n" "$pre_id" "$post_id"'
  }
  AGED_MOVED_LEAF_STAT=""
  local out="" sup_rc=0 pre_id="" post_id="" extra=""
  out=$(
    exec 8>&- 7<&- 6<&-
    trap : INT TERM HUP QUIT
    local rc=0
    with_sudo true bash -c "$script" _ "$clean_path" "$file" "$clean_q_target" "$dest_file" "${@:5}" || rc=$?
    exit "$rc"
  ) || sup_rc=$?
  if [[ "$sup_rc" -eq 0 ]]; then
    if [[ "$out" != *$'\n'* ]]; then
      read -r pre_id post_id extra <<< "$out"
      if [[ -z "$extra" ]] && _aged_moved_leaf_consistent "$pre_id" "$post_id"; then
        AGED_MOVED_LEAF_STAT="$post_id"
        return 0
      fi
    fi
    return 14
  fi
  return "$sup_rc"
}

# True when SRC and DEST_DIR sit on different filesystems or mounts and SRC is
# a real directory holding a non-empty directory the current user cannot write
# (without following symlinks). GNU mv would copy, unlink writable files from
# SRC, and then fail on the read-only directory, leaving SRC half-deleted.
_cross_fs_has_unwritable_dir() {
  local src="$1" dest_dir="$2" src_stat="" dest_stat="" src_dev="" src_mnt="" dest_dev="" dest_mnt="" hit="" find_rc=0
  [[ "$EUID" -ne 0 && ! -L "$src" && -d "$src" && -n "$dest_dir" ]] || return 1
  src_stat=$(stat -c '%d %m' "$src" 2>/dev/null) || return 1
  dest_stat=$(stat -c '%d %m' "$dest_dir" 2>/dev/null) || return 1
  read -r src_dev src_mnt <<< "$src_stat"
  read -r dest_dev dest_mnt <<< "$dest_stat"
  [[ -n "$src_dev" && -n "$src_mnt" && -n "$dest_dev" && -n "$dest_mnt" ]] || return 1
  [[ "$src_dev" == "$dest_dev" && "$src_mnt" == "$dest_mnt" ]] && return 1
  hit=$(find -P "$src" -type d ! -writable ! -empty -print -quit 2>/dev/null) || find_rc=$?
  [[ -n "$hit" || "$find_rc" -ne 0 ]]
}

# Enforce the fail-closed lock invariant before any quarantine mutation.
require_quarantine_lock() {
  if [[ "${CLEANER_LOCK_HELD:-false}" != true ]]; then
    echo "Error: Quarantine mutations require flock or Python 3 to lock recovery metadata." >&2
    exit 1
  fi
}

# A failed append may have written only part of a line. Never append another
# mapping to that session afterwards. syncfs includes the new directory entries.
stage_quarantine_mapping() {
  require_quarantine_lock
  quarantine_stage_wrote=false
  local meta="$QUARANTINE_DIR/quarantine.meta" line=""
  printf -v line 'pending-%s|%s\n' "$1" "$2"
  if [[ "$quarantine_write_failed" == false ]] && quarantine_dir_safe false "$QUARANTINE_DIR"; then
    if [[ -n "${_QUARANTINE_BASE_FD:-}" && -n "${_QUARANTINE_SESSION_FD:-}" \
          && "${_QUARANTINE_PROC_FD_OK:-false}" == true ]] \
       && _quarantine_path_in_pinned_session "$QUARANTINE_DIR"; then
      local pinned_meta="/proc/self/fd/$_QUARANTINE_SESSION_FD/quarantine.meta"
      if command -v python3 >/dev/null 2>&1; then
        local stage_rc=0
        python3 -IBS -c "$_QUARANTINE_SESSION_PY" stage-meta \
          "$_QUARANTINE_BASE_ID" "$_QUARANTINE_SESSION_ID" "$_QUARANTINE_SESSION_NAME" "$line" \
          9>&- 8>&- || stage_rc=$?
        if [[ "$stage_rc" -eq 0 ]]; then
          quarantine_stage_wrote=true
          if sync -f -- "$pinned_meta" 6<&- 9>&- 8>&-; then
            # If this attempt returns a failure, publish its manual status at compaction.
            quarantine_inflight_key="pending-$1|$2" quarantine_row_updates["pending-$1|$2"]="pending-$1|$2|manual"
            return 0
          fi
        elif [[ "$stage_rc" -ne 2 ]]; then
          quarantine_stage_wrote=true
        fi
      elif _quarantine_session_identity_ok \
           && [[ ! -L "$pinned_meta" && ( ! -e "$pinned_meta" || -f "$pinned_meta" ) ]]; then
        local stage_opened=false
        if {
          stage_opened=true
          printf '%s' "$line"
        } >> "$pinned_meta"; then
          quarantine_stage_wrote=true
          if [[ ! -L "$pinned_meta" && -f "$pinned_meta" ]] \
             && sync -f -- "$pinned_meta" 6<&- 9>&- 8>&- \
             && _quarantine_session_identity_ok; then
            # If this attempt returns a failure, publish its manual status at compaction.
            quarantine_inflight_key="pending-$1|$2" quarantine_row_updates["pending-$1|$2"]="pending-$1|$2|manual"
            return 0
          fi
        elif [[ "$stage_opened" == true ]]; then
          quarantine_stage_wrote=true
        fi
      fi
    elif [[ ! -L "$meta" && ( ! -e "$meta" || -f "$meta" ) ]]; then
      local stage_opened=false
      if {
        stage_opened=true
        printf '%s' "$line"
      } >> "$meta"; then
        quarantine_stage_wrote=true
        if sync -f -- "$meta" 9>&- 8>&- 7<&- 6<&-; then
          # If this attempt returns a failure, publish its manual status at compaction.
          quarantine_inflight_key="pending-$1|$2" quarantine_row_updates["pending-$1|$2"]="pending-$1|$2|manual"
          return 0
        fi
      elif [[ "$stage_opened" == true ]]; then
        quarantine_stage_wrote=true
      fi
    fi
  fi
  quarantine_write_failed=true
  echo "Error: Could not persist recovery mapping in '$meta'. Leaving source in place." >&2
  return 1
}

complete_quarantine_mapping() {
  quarantine_row_updates["pending-$1|$2"]="$1" quarantine_inflight_key="" quarantine_moved=true
}

drop_quarantine_mapping() {
  quarantine_row_updates["pending-$1|$2"]="" quarantine_inflight_key=""
}

# 0 present (including dangling symlinks), 1 ENOENT, 2 inconclusive.
path_lookup_status() {
  local error rc=0
  error=$(with_sudo "$1" env LC_ALL=C stat -- "$2" 2>&1 >/dev/null) || rc=$?
  [[ "$rc" != 0 ]] || return 0
  [[ "$rc" == 1 && "$error" == 'stat: cannot stat'*': No such file or directory' ]] && return 1
  return 2
}

# Publish a pending quarantine or restore payload with kernel no-replace rename
# (and exclusive staging + no-replace publish on EXDEV), then verify destination
# presence and source absence without symlinked source ancestors.
move_pending_payload() {
  local move_rc=0 rc=0
  _move_payload_noreplace "$1" "$2" "$3" "${4:-}" "${5:-}" || move_rc=$?
  if [[ "$move_rc" -ne 0 ]]; then
    return "$move_rc"
  fi
  path_lookup_status "$1" "$3" || return 1
  path_lookup_status "$1" "$2" || rc=$?
  [[ "$rc" == 1 ]] && ! restore_ancestor_conflict "$1" "$2"
}

# Generate a random 16-hex token for a temporary pending-restore claim name
# without inheriting quarantine lock/pin/JSON descriptors.
_pending_claim_token() {
  local hex=""
  if [[ -r /dev/urandom ]]; then
    hex=$(exec 9>&- 8>&- 7<&- 6<&-; LC_ALL=C od -An -N8 -tx1 /dev/urandom 2>/dev/null | LC_ALL=C tr -d ' \n') || hex=""
  fi
  if [[ ! "$hex" =~ ^[0-9a-f]{16}$ ]]; then
    printf -v hex '%04x%04x%04x%04x' "$RANDOM" "$RANDOM" "$(( $$ & 0xffff ))" "$RANDOM"
  fi
  printf '%s' "$hex"
}

# Allocate a fresh single-component temporary claim name inside RESTORE_DIR
# that neither exists on disk nor matches any active root in META_FILE.
_allocate_pending_claim_rel() {
  local access="$1" restore_dir="$2" meta_file="$3"
  local -n _ap_out="$4"
  local -a existing_rows=()
  local -A used_roots=()
  local row="" trimmed="" rest="" row_rel="" row_root="" cand="" lookup_rc=0 attempt=0
  read_quarantine_metadata "$meta_file" existing_rows || return 1
  for row in "${existing_rows[@]}"; do
    trim_to trimmed "$row"
    [[ -z "$trimmed" || "$trimmed" == \#* ]] && continue
    if [[ "$row" == *'|'* ]]; then
      rest="${row#*|}"
      row_rel="${rest%%|*}"
      trim_to row_rel "$row_rel"
      row_root="${row_rel%%/*}"
      [[ -n "$row_root" ]] && used_roots["$row_root"]=1
    fi
  done
  for (( attempt = 0; attempt < 64; attempt++ )); do
    cand=".pending-claim.$(_pending_claim_token)"
    [[ -z "${used_roots[$cand]+set}" ]] || continue
    lookup_rc=0
    path_lookup_status "$access" "$restore_dir/$cand" || lookup_rc=$?
    if [[ "$lookup_rc" -eq 1 ]]; then
      _ap_out="$cand"
      return 0
    elif [[ "$lookup_rc" -eq 2 ]]; then
      return 1
    fi
  done
  return 1
}

# Durably append a temporary pending-restore claim row to META_FILE via atomic
# pinned metadata replacement before claiming the staged entry.
_record_pending_claim_row() {
  local meta_file="$1" claim_record="$2"
  local -a rows=()
  read_quarantine_metadata "$meta_file" rows || return 1
  rows+=("$claim_record")
  write_quarantine_metadata "$meta_file" true "${rows[@]}"
}

# Remove one exact temporary pending-restore claim row from META_FILE.
_remove_pending_claim_row() {
  local meta_file="$1" claim_record="$2" removed=false line=""
  local -a rows=() out_rows=()
  read_quarantine_metadata "$meta_file" rows || return 1
  for line in "${rows[@]}"; do
    if [[ "$removed" == false && "$line" == "$claim_record" ]]; then
      removed=true
      continue
    fi
    out_rows+=("$line")
  done
  [[ "$removed" == true ]] || return 0
  write_quarantine_metadata "$meta_file" true "${out_rows[@]}"
}

# Clean up a temporary pending-restore claim after claim failure, identity
# mismatch, or failed publication. When CLAIM_PATH still exists, try a
# no-replace rollback to SRC_PATH while the pinned session is intact; drop
# CLAIM_RECORD from META_FILE only once CLAIM_PATH is confirmed absent.
_cleanup_pending_claim() {
  local access="$1" restore_dir="$2" meta_file="$3" src_path="$4" claim_path="$5" claim_record="$6" try_rollback="${7:-true}"
  local claim_rc=0
  path_lookup_status "$access" "$claim_path" || claim_rc=$?
  if [[ "$claim_rc" -eq 0 && "$try_rollback" == true ]]; then
    if quarantine_dir_safe "$access" "$restore_dir" \
       && ! restore_source_conflict "$access" "$restore_dir" "$src_path" true; then
      _move_payload_noreplace "$access" "$claim_path" "$src_path" || true
    fi
    claim_rc=0
    path_lookup_status "$access" "$claim_path" || claim_rc=$?
  fi
  if [[ "$claim_rc" -eq 1 ]] && ! restore_ancestor_conflict "$access" "$claim_path"; then
    _remove_pending_claim_row "$meta_file" "$claim_record" || true
  fi
}

# Remove one or more exact rows from META_FILE in a single atomic metadata write.
_remove_pending_rows() {
  local meta_file="$1"
  shift
  local -a targets=("$@") rows=() out_rows=()
  local -a removed=()
  local line="" i=0 matched=false any_removed=false
  (( ${#targets[@]} > 0 )) || return 0
  for i in "${!targets[@]}"; do
    removed[i]=false
  done
  read_quarantine_metadata "$meta_file" rows || return 1
  for line in "${rows[@]}"; do
    matched=false
    for i in "${!targets[@]}"; do
      if [[ "${removed[i]}" == false && "$line" == "${targets[i]}" ]]; then
        removed[i]=true
        matched=true
        any_removed=true
        break
      fi
    done
    [[ "$matched" == true ]] || out_rows+=("$line")
  done
  [[ "$any_removed" == true ]] || return 0
  write_quarantine_metadata "$meta_file" true "${out_rows[@]}"
}

# Pure-bash /proc/self/mountinfo check (0 external processes) for physical paths
# whose ancestors have already been verified symlink-free. Fails closed if
# /proc/self/mountinfo is unreadable or malformed.
# Args: LEAF_IS_LINK DEST_FILE [EXTRA_DIRS...]
_mountinfo_paths_clean_local() {
  local leaf_is_link="$1" dest_file="$2"
  shift 2
  local -a extra_dirs=("$@") _mf=()
  local _mline="" _mp="" _mcount=0 _msep=0 _mi=0 _d="" _parent=""
  [[ -r /proc/self/mountinfo ]] || return 1
  if [[ "$leaf_is_link" == true && -n "$dest_file" ]]; then
    _parent="${dest_file%/*}"
    [[ -n "$_parent" ]] || _parent="/"
  fi
  while IFS= read -r _mline || [[ -n "$_mline" ]]; do
    IFS=' ' read -r -a _mf <<< "$_mline"
    _msep=0
    for (( _mi = 6; _mi < ${#_mf[@]}; _mi++ )); do
      if [[ "${_mf[_mi]}" == "-" ]]; then
        _msep=$_mi
        break
      fi
    done
    (( _msep >= 6 && ${#_mf[@]} >= _msep + 3 )) && [[ "${_mf[4]}" == /* ]] || return 1
    _mcount=$((_mcount + 1))
    _mp=${_mf[4]//\\040/ }
    _mp=${_mp//\\011/$'\t'}
    _mp=${_mp//\\012/$'\n'}
    _mp=${_mp//\\134/\\}
    if [[ -n "$dest_file" ]]; then
      if [[ "$leaf_is_link" == true ]]; then
        if [[ "$_mp" == "${_parent%/}/"* ]]; then
          return 1
        fi
      elif [[ "$_mp" == "$dest_file" || "$_mp" == "$dest_file/"* ]]; then
        return 1
      fi
    fi
    for _d in "${extra_dirs[@]}"; do
      [[ -n "$_d" ]] || continue
      if [[ "$_mp" == "$_d" || "$_mp" == "$_d/"* ]]; then
        return 1
      fi
    done
  done < /proc/self/mountinfo
  (( _mcount > 0 ))
}

# Clean up newly created empty directories for a single failed leaf, deepest first,
# refusing symlinks, non-directories, or mount points. Never touches existing dirs.
# For privileged restores, all ancestor, type, mount, and rmdir checks run in one
# root step (mirroring chown_created_dirs_deepest_first).
_prune_pending_leaf_dirs() {
  local access="$1" _ppl_dir="" _ppl_slashes="" _ppl_level=0 _ppl_max=0 _ppl_i=0 _ppl_script=""
  local -n _ppl_dirs="$2"
  local -a _ppl_valid=() _ppl_depths=() _ppl_sorted=()
  local RESTORE_ANCESTOR_CONFLICT=""
  for _ppl_dir in "${_ppl_dirs[@]}"; do
    while [[ ${#_ppl_dir} -gt 1 && "$_ppl_dir" == */ ]]; do _ppl_dir=${_ppl_dir%/}; done
    [[ -n "$_ppl_dir" && "$_ppl_dir" == /?* ]] || continue
    _ppl_valid+=("$_ppl_dir")
    _ppl_slashes="${_ppl_dir//[!\/]/}"
    _ppl_depths+=("${#_ppl_slashes}")
    (( ${#_ppl_slashes} > _ppl_max )) && _ppl_max=${#_ppl_slashes}
  done
  [[ ${#_ppl_valid[@]} -gt 0 ]] || return 0
  for (( _ppl_level = _ppl_max; _ppl_level >= 0; _ppl_level-- )); do
    for _ppl_i in "${!_ppl_valid[@]}"; do
      if (( _ppl_depths[_ppl_i] == _ppl_level )); then
        _ppl_sorted+=("${_ppl_valid[_ppl_i]}")
      fi
    done
  done
  if [[ "$access" == true ]]; then
    # Single root pass: verify mountinfo, ancestors, dir type, and run rmdir.
    # shellcheck disable=SC2016
    {
      _ppl_script='[[ -r /proc/self/mountinfo ]] || exit 1; mps=(); '
      _ppl_script+='while IFS= read -r ml || [[ -n "$ml" ]]; do IFS=" " read -r -a mf <<< "$ml"; '
      _ppl_script+='sep=0; for (( i = 6; i < ${#mf[@]}; i++ )); do if [[ "${mf[i]}" == "-" ]]; then sep=$i; break; fi; done; '
      _ppl_script+='(( sep >= 6 && ${#mf[@]} >= sep + 3 )) && [[ "${mf[4]}" == /* ]] || exit 1; '
      _ppl_script+='mp=${mf[4]//\\040/ }; mp=${mp//\\011/$'\''\t'\''}; mp=${mp//\\012/$'\''\n'\''}; mp=${mp//\\134/\\}; '
      _ppl_script+='mps+=("$mp"); done < /proc/self/mountinfo; '
      _ppl_script+='(( ${#mps[@]} > 0 )) || exit 1; '
      _ppl_script+='for d in "$@"; do while [[ ${#d} -gt 1 && "$d" == */ ]]; do d=${d%/}; done; '
      _ppl_script+='[[ -n "$d" && "$d" == /?* && ! -L "$d" && -d "$d" ]] || continue; '
      _ppl_script+='cur=$d; bad=0; '
      _ppl_script+='while [[ "$cur" == /?* ]]; do cur=${cur%/*}; [[ -n "$cur" ]] || break; '
      _ppl_script+='if [[ -L "$cur" || ! -d "$cur" ]]; then bad=1; break; fi; done; '
      _ppl_script+='(( bad == 0 )) || continue; '
      _ppl_script+='for mp in "${mps[@]}"; do if [[ "$mp" == "$d" || "$mp" == "$d/"* ]]; then bad=1; break; fi; done; '
      _ppl_script+='(( bad == 0 )) || continue; '
      _ppl_script+='[[ ! -L "$d" && -d "$d" ]] || continue; '
      _ppl_script+='rmdir -- "$d" 2>/dev/null || true; done'
    }
    with_sudo true bash -c "$_ppl_script" _ "${_ppl_sorted[@]}" 2>/dev/null || true
    return 0
  fi
  for _ppl_dir in "${_ppl_sorted[@]}"; do
    if ! restore_ancestor_conflict false "$_ppl_dir" \
       && [[ ! -L "$_ppl_dir" && -d "$_ppl_dir" ]] \
       && _mountinfo_paths_clean_local false "" "$_ppl_dir"; then
      rmdir -- "$_ppl_dir" 2>/dev/null || true
    fi
  done
}

# Create every missing directory component from / down to CLEAN_ORIG (including
# missing ancestors above CLEAN_ORIG) and any missing intermediate directories
# for FILE_REL one component at a time (no mkdir -p), recording EVERY newly
# created directory into OUT_CREATED_ARR. On failure, prunes created dirs.
_restore_pending_mkdir_chain() {
  local access="$1" clean_orig="$2" file_rel="$3"
  local -n _rpm_created="$4"
  local target_dir="$clean_orig" rest="" cur="" part=""
  _rpm_created=()
  [[ -n "$clean_orig" && "$clean_orig" == /?* ]] || return 1
  if [[ "$file_rel" == */* ]]; then
    target_dir="$clean_orig/${file_rel%/*}"
  fi
  rest="${target_dir#/}"
  cur=""
  while [[ -n "$rest" ]]; do
    if [[ "$rest" == */* ]]; then
      part="${rest%%/*}"
      rest="${rest#*/}"
    else
      part="$rest"
      rest=""
    fi
    [[ -n "$part" && "$part" != "." ]] || continue
    if [[ "$part" == ".." ]]; then
      _prune_pending_leaf_dirs "$access" _rpm_created
      _rpm_created=()
      return 1
    fi
    cur="$cur/$part"
    if [[ "$access" == true ]]; then
      local comp_rc=0
      path_lookup_status true "$cur" || comp_rc=$?
      if [[ "$comp_rc" -eq 0 ]]; then
        if ! path_is_real_dir true "$cur"; then
          _prune_pending_leaf_dirs true _rpm_created
          _rpm_created=()
          return 1
        fi
        continue
      elif [[ "$comp_rc" -eq 2 ]]; then
        _prune_pending_leaf_dirs true _rpm_created
        _rpm_created=()
        return 1
      fi
      if ! with_sudo true bash -c 'umask 077; mkdir -- "$1"' _ "$cur" 2>/dev/null; then
        _prune_pending_leaf_dirs true _rpm_created
        _rpm_created=()
        return 1
      fi
      _rpm_created+=("$cur")
    else
      if [[ -L "$cur" ]]; then
        _prune_pending_leaf_dirs false _rpm_created
        _rpm_created=()
        return 1
      elif [[ -d "$cur" ]]; then
        continue
      elif [[ -e "$cur" ]]; then
        _prune_pending_leaf_dirs false _rpm_created
        _rpm_created=()
        return 1
      fi
      if ! (umask 077; mkdir -- "$cur") 2>/dev/null; then
        _prune_pending_leaf_dirs false _rpm_created
        _rpm_created=()
        return 1
      fi
      _rpm_created+=("$cur")
    fi
  done
  return 0
}

# Roll back one claimed leaf from CLAIM_LEAF back to LEAF_SRC without replacement.
# Returns 0 only when CLAIM_LEAF is confirmed absent afterwards.
_rollback_pending_aged_claim_leaf() {
  local access="$1" restore_dir="$2" claim_leaf="$3" leaf_src="$4"
  local claim_rc=0
  path_lookup_status "$access" "$claim_leaf" || claim_rc=$?
  if [[ "$claim_rc" -eq 0 ]]; then
    if quarantine_dir_safe "$access" "$restore_dir" \
       && ! restore_source_conflict "$access" "$restore_dir" "$leaf_src" true \
       && ! restore_source_conflict "$access" "$restore_dir" "$claim_leaf" true; then
      _move_payload_noreplace "$access" "$claim_leaf" "$leaf_src" || true
    fi
    claim_rc=0
    path_lookup_status "$access" "$claim_leaf" || claim_rc=$?
  fi
  [[ "$claim_rc" -eq 1 ]] && ! restore_ancestor_conflict "$access" "$claim_leaf"
}

# Privileged pending-aged leaf step 1 (one root call inside lock supervisor):
# verify pinned base/session/staging/claim identities, create any nested dir chain
# inside CLAIM_DIR, move LEAF_SRC -> CLAIM_LEAF without replacement, verify the
# claimed leaf's exact stat identity and single hard link, verify destination
# ancestors, create missing destination directories (including ancestors above
# CLEAN_ORIG), and confirm DEST_FILE is absent. Populates OUT_CREATED_ARR.
# Exit codes: 0 ready to publish, 20 EEXIST at claim_leaf, 21 claim move failed,
#             22 claimed leaf identity/link mismatch, 23 dest conflict/mkdir failed,
#             24 pre-claim destination conflict (nothing moved).
_restore_pending_aged_claim_and_prep_privileged() {
  local restore_dir="$1" src_path="$2" leaf_src="$3" claim_dir="$4" claim_leaf="$5"
  local clean_orig="$6" file_rel="$7" dest_file="$8"
  local expected_root_id="$9" expected_claim_id="${10}" expected_stat="${11}"
  local -n _rpacp_created="${12}"
  local q_base="${_QUARANTINE_BASE_PHYS:-}" q_base_id="${_QUARANTINE_BASE_ID:-}"
  local q_sess="${_QUARANTINE_SESSION_PATH:-}" q_sess_id="${_QUARANTINE_SESSION_ID:-}"
  local check_pin=false script="" py_q="" helper_defs=""
  local tag="" val="" stream_rc="" read_rc=0
  _rpacp_created=()

  if _quarantine_path_in_pinned_session "$restore_dir" \
     && [[ -n "$q_base" && "$q_base_id" =~ ^[0-9]+:[0-9]+$ \
           && -n "$q_sess" && "$q_sess_id" =~ ^[0-9]+:[0-9]+$ ]]; then
    check_pin=true
  fi
  # shellcheck disable=SC2016
  {
    script='restore_dir=$1; src_path=$2; leaf_src=$3; claim_dir=$4; claim_leaf=$5; '
    script+='clean_orig=$6; file_rel=$7; dest_file=$8; exp_root=$9; exp_claim=${10}; exp_stat=${11}; '
    script+='q_base=${12}; q_base_id=${13}; q_sess=${14}; q_sess_id=${15}; '
    script+='target_dir=$clean_orig; [[ "$file_rel" == */* ]] && target_dir="$clean_orig/${file_rel%/*}"; '
    script+='rest=${target_dir#/}; cur=""; parent_exists=true; '
    script+='while [[ -n "$rest" ]]; do if [[ "$rest" == */* ]]; then part=${rest%%/*}; rest=${rest#*/}; else part=$rest; rest=""; fi; '
    script+='[[ -n "$part" && "$part" != "." ]] || continue; [[ "$part" != ".." ]] || exit 24; '
    script+='cur="$cur/$part"; if [[ -L "$cur" ]]; then exit 24; elif [[ -d "$cur" ]]; then continue; '
    script+='elif [[ -e "$cur" ]]; then exit 24; else parent_exists=false; break; fi; done; '
    script+='if [[ "$parent_exists" == true && ( -e "$dest_file" || -L "$dest_file" ) ]]; then exit 24; fi; '
    script+='for p in "$leaf_src" "$claim_dir"; do cur=$p; '
    script+='while [[ "$cur" == /?* ]]; do cur=${cur%/*}; [[ -n "$cur" ]] || break; '
    script+='[[ ! -L "$cur" && -d "$cur" ]] || exit 21; done; done; '
    script+='[[ ! -L "$src_path" && -d "$src_path" && ! -L "$claim_dir" && -d "$claim_dir" ]] || exit 21; '
    if [[ "$check_pin" == true ]]; then
      script+='[[ ! -L "$q_base" && -d "$q_base" && ! -L "$q_sess" && -d "$q_sess" ]] || exit 21; '
      script+='mapfile -t _ids < <(LC_ALL=C stat -c "%d:%i:%.9W" -- "$q_base" "$q_sess" "$src_path" "$claim_dir" 2>/dev/null) || exit 21; '
      script+='(( ${#_ids[@]} == 4 )) || exit 21; '
      script+='[[ "${_ids[0]%:*}" == "$q_base_id" && "${_ids[1]%:*}" == "$q_sess_id" ]] || exit 21; '
      script+='[[ "${_ids[2]}" == "$exp_root" && "${_ids[3]}" == "$exp_claim" ]] || exit 21; '
    else
      script+='mapfile -t _ids < <(LC_ALL=C stat -c "%d:%i:%.9W" -- "$src_path" "$claim_dir" 2>/dev/null) || exit 21; '
      script+='(( ${#_ids[@]} == 2 )) || exit 21; '
      script+='[[ "${_ids[0]}" == "$exp_root" && "${_ids[1]}" == "$exp_claim" ]] || exit 21; '
    fi
    script+='umask 077; '
    script+='if [[ "$file_rel" == */* ]]; then cur=$claim_dir; rest=${file_rel%/*}; '
    script+='while [[ -n "$rest" ]]; do if [[ "$rest" == */* ]]; then part=${rest%%/*}; rest=${rest#*/}; else part=$rest; rest=""; fi; '
    script+='[[ -n "$part" && "$part" != "." && "$part" != ".." ]] || exit 21; '
    script+='cur="$cur/$part"; if [[ -L "$cur" ]]; then exit 21; elif [[ -d "$cur" ]]; then continue; '
    script+='elif [[ -e "$cur" ]]; then exit 21; else mkdir -- "$cur" || exit 21; fi; done; fi; '
    script+='if [[ -e "$claim_leaf" || -L "$claim_leaf" ]]; then exit 20; fi; '
    if _sudo_has_python3; then
      py_q="'${_PAYLOAD_MOVE_PY_ONELINE//\'/\'\\\'\'}'"
      if [[ "$check_pin" == true ]]; then
        script+="mv_rc=0; python3 -IBS -c ${py_q} --pin-dir \"\$q_base=\$q_base_id\" --pin-dir \"\$q_sess=\$q_sess_id\" -- \"\$leaf_src\" \"\$claim_leaf\" || mv_rc=\$?; "
      else
        script+="mv_rc=0; python3 -IBS -c ${py_q} -- \"\$leaf_src\" \"\$claim_leaf\" || mv_rc=\$?; "
      fi
    else
      helper_defs=$(declare -f _mv_lacks_no_copy _mv_noreplace_rename_only _payload_rename_same_fs _payload_stage_cleanup_local _payload_root_dir_chain_safe _payload_move_shell_fallback)
      script="$helper_defs"$'\n'"$script"'trap true INT TERM; mv_rc=0; _payload_move_shell_fallback "$leaf_src" "$claim_leaf" "" "" || mv_rc=$?; '
    fi
    script+='if [[ "$mv_rc" -eq 2 ]]; then exit 20; elif [[ "$mv_rc" -ne 0 ]]; then exit 21; fi; '
    script+='[[ ! -e "$leaf_src" && ! -L "$leaf_src" ]] || exit 22; '
    script+='cstat=$(LC_ALL=C stat --printf="%d:%i:%.9W:%f:%s:%.9Y:%h" -- "$claim_leaf" 2>/dev/null) || exit 22; '
    script+='clinks=${cstat##*:}; cid=${cstat%:*}; '
    script+='[[ "$cid" == "$exp_stat" && "$clinks" == 1 ]] || exit 22; '
    script+='rest=${target_dir#/}; cur=""; '
    script+='while [[ -n "$rest" ]]; do if [[ "$rest" == */* ]]; then part=${rest%%/*}; rest=${rest#*/}; else part=$rest; rest=""; fi; '
    script+='[[ -n "$part" && "$part" != "." ]] || continue; '
    script+='[[ "$part" != ".." ]] || exit 23; '
    script+='cur="$cur/$part"; '
    script+='if [[ -L "$cur" ]]; then exit 23; elif [[ -d "$cur" ]]; then continue; '
    script+='elif [[ -e "$cur" ]]; then exit 23; else mkdir -- "$cur" 2>/dev/null || exit 23; printf "C\0%s\0" "$cur"; fi; done; '
    script+='if [[ -e "$dest_file" || -L "$dest_file" ]]; then exit 23; fi; exit 0'
  }
  while read_rc=0; IFS= read -r -d '' tag || read_rc=$?; (( read_rc == 0 )); do
    if [[ -z "$tag" ]]; then
      IFS= read -r -d '' stream_rc || { read_rc=$?; stream_rc=""; }
      break
    fi
    IFS= read -r -d '' val || { read_rc=$?; break; }
    if [[ "$tag" == C ]]; then
      _rpacp_created+=("$val")
    fi
  done < <(
    exec 8>&- 7<&- 6<&-
    trap : INT TERM HUP QUIT
    print0_with_status with_sudo true bash -c "$script" _ \
      "$restore_dir" "$src_path" "$leaf_src" "$claim_dir" "$claim_leaf" \
      "$clean_orig" "$file_rel" "$dest_file" \
      "$expected_root_id" "$expected_claim_id" "$expected_stat" \
      "$q_base" "$q_base_id" "$q_sess" "$q_sess_id"
  )
  [[ "$read_rc" -le 128 && "$stream_rc" =~ ^[[:digit:]]+$ ]] || return 21
  return "$stream_rc"
}

# Privileged pending-aged leaf step 2 (one root call inside lock supervisor):
# verify pinned ids & dest ancestors, publish CLAIM_LEAF -> DEST_FILE with
# expected source (st_dev, st_ino), run post-publish safety and mountinfo check
# (over DEST_FILE and any CREATED_DIRS), and chown -h the published leaf.
# Exit codes: 0 published+verified+chowned, 30 failed before publish,
#             31 published but post-publish safety/mount check failed (do not chown dirs).
_restore_pending_aged_publish_privileged() {
  local restore_dir="$1" claim_dir="$2" claim_leaf="$3" dest_file="$4"
  local expected_claim_id="$5" leaf_dev_ino="$6" leaf_is_link="$7" uid_gid="$8"
  shift 8
  local -a created_dirs=("$@")
  local q_base="${_QUARANTINE_BASE_PHYS:-}" q_base_id="${_QUARANTINE_BASE_ID:-}"
  local q_sess="${_QUARANTINE_SESSION_PATH:-}" q_sess_id="${_QUARANTINE_SESSION_ID:-}"
  local check_pin=false script="" py_q="" helper_defs=""

  if _quarantine_path_in_pinned_session "$restore_dir" \
     && [[ -n "$q_base" && "$q_base_id" =~ ^[0-9]+:[0-9]+$ \
           && -n "$q_sess" && "$q_sess_id" =~ ^[0-9]+:[0-9]+$ ]]; then
    check_pin=true
  fi
  # shellcheck disable=SC2016
  {
    script='claim_dir=$1; claim_leaf=$2; dest_file=$3; exp_claim=$4; leaf_id=$5; is_link=$6; owner=$7; '
    script+='q_base=$8; q_base_id=$9; q_sess=${10}; q_sess_id=${11}; shift 11; '
    script+='[[ ! -L "$claim_dir" && -d "$claim_dir" ]] || exit 30; '
    if [[ "$check_pin" == true ]]; then
      script+='[[ ! -L "$q_base" && -d "$q_base" && ! -L "$q_sess" && -d "$q_sess" ]] || exit 30; '
      script+='mapfile -t _ids < <(LC_ALL=C stat -c "%d:%i:%.9W" -- "$q_base" "$q_sess" "$claim_dir" 2>/dev/null) || exit 30; '
      script+='(( ${#_ids[@]} == 3 )) || exit 30; '
      script+='[[ "${_ids[0]%:*}" == "$q_base_id" && "${_ids[1]%:*}" == "$q_sess_id" && "${_ids[2]}" == "$exp_claim" ]] || exit 30; '
    else
      script+='[[ "$(LC_ALL=C stat -c "%d:%i:%.9W" -- "$claim_dir" 2>/dev/null)" == "$exp_claim" ]] || exit 30; '
    fi
    script+='for p in "$claim_leaf" "$dest_file"; do cur=$p; while [[ "$cur" == /?* ]]; do cur=${cur%/*}; [[ -n "$cur" ]] || break; '
    script+='[[ ! -L "$cur" && -d "$cur" ]] || exit 30; done; done; '
    script+='[[ ! -e "$dest_file" && ! -L "$dest_file" ]] || exit 30; '
    if _sudo_has_python3; then
      py_q="'${_PAYLOAD_MOVE_PY_ONELINE//\'/\'\\\'\'}'"
      if [[ "$check_pin" == true ]]; then
        script+="mv_rc=0; python3 -IBS -c ${py_q} --pin-dir \"\$q_base=\$q_base_id\" --pin-dir \"\$q_sess=\$q_sess_id\" --expect-src-id \"\$leaf_id\" -- \"\$claim_leaf\" \"\$dest_file\" || mv_rc=\$?; "
      else
        script+="mv_rc=0; python3 -IBS -c ${py_q} --expect-src-id \"\$leaf_id\" -- \"\$claim_leaf\" \"\$dest_file\" || mv_rc=\$?; "
      fi
    else
      helper_defs=$(declare -f _mv_lacks_no_copy _mv_noreplace_rename_only _payload_rename_same_fs _payload_stage_cleanup_local _payload_root_dir_chain_safe _payload_move_shell_fallback)
      script="$helper_defs"$'\n'"$script"'trap true INT TERM; mv_rc=0; _payload_move_shell_fallback "$claim_leaf" "$dest_file" "" "$leaf_id" || mv_rc=$?; '
    fi
    script+='[[ "$mv_rc" -eq 0 ]] || exit 30; '
    script+='[[ ! -e "$claim_leaf" && ! -L "$claim_leaf" && ( -e "$dest_file" || -L "$dest_file" ) ]] || exit 30; '
    script+='cur=$dest_file; while [[ "$cur" == /?* ]]; do cur=${cur%/*}; [[ -n "$cur" ]] || break; '
    script+='[[ ! -L "$cur" && -d "$cur" ]] || exit 31; done; '
    script+='if [[ "$is_link" != true && -L "$dest_file" ]]; then exit 31; fi; '
    script+='[[ -r /proc/self/mountinfo ]] || exit 31; mc=0; '
    script+='dparent=${dest_file%/*}; [[ -n "$dparent" ]] || dparent=/; '
    script+='while IFS= read -r ml || [[ -n "$ml" ]]; do IFS=" " read -r -a mf <<< "$ml"; '
    script+='sep=0; for (( i = 6; i < ${#mf[@]}; i++ )); do if [[ "${mf[i]}" == "-" ]]; then sep=$i; break; fi; done; '
    script+='(( sep >= 6 && ${#mf[@]} >= sep + 3 )) && [[ "${mf[4]}" == /* ]] || exit 31; mc=$((mc + 1)); '
    script+='mp=${mf[4]//\\040/ }; mp=${mp//\\011/$'\''\t'\''}; mp=${mp//\\012/$'\''\n'\''}; mp=${mp//\\134/\\}; '
    script+='if [[ "$is_link" == true ]]; then [[ "$mp" != "${dparent%/}/"* ]] || exit 31; '
    script+='else [[ "$mp" != "$dest_file" && "$mp" != "$dest_file/"* ]] || exit 31; fi; '
    script+='for cd in "$@"; do [[ -n "$cd" ]] || continue; '
    script+='[[ "$mp" != "$cd" && "$mp" != "$cd/"* ]] || exit 31; done; '
    script+='done < /proc/self/mountinfo; (( mc > 0 )) || exit 31; '
    script+='links=$(LC_ALL=C stat -c "%h" -- "$dest_file" 2>/dev/null) || links=""; '
    script+='if [[ "$links" == 1 ]]; then chown -h "$owner" -- "$dest_file" 2>/dev/null || true; fi; exit 0'
  }
  (
    exec 8>&- 7<&- 6<&-
    trap : INT TERM HUP QUIT
    local sup_rc=0
    with_sudo true bash -c "$script" _ \
      "$claim_dir" "$claim_leaf" "$dest_file" "$expected_claim_id" "$leaf_dev_ino" "$leaf_is_link" "$uid_gid" \
      "$q_base" "$q_base_id" "$q_sess" "$q_sess_id" "${created_dirs[@]}" || sup_rc=$?
    exit "$sup_rc"
  )
}

# Restore a non-manual pending-aged row with a sidecar per-leaf manifest leaf by
# leaf: allocate at most ONE temporary .pending-claim.<hex> directory + claim row
# per target (never reading/rewriting quarantine.meta per leaf), move each verified
# staged leaf into the claim dir at its relative path, re-verify it there, and
# publish it. Retire claim dir, staging dir, both rows (one metadata write), and
# sidecar together only once neither holds leaves; otherwise keep what remains.
# Returns 0 only when the row and sidecar have been retired in place; 1 otherwise.
_restore_pending_aged_leaves() {
  local access="$1" restore_dir="$2" meta_file="$3" rel_path="$4" src_path="$5"
  local original_path="$6" use_sudo="$7" uid="$8" gid="$9" identity="${10}" meta_line="${11}"
  local pa_mode="" pa_root="" pa_digest="" pa_marker=""
  local orig_rc=0 src_rc=0 w_rc=0 p_rc=0 actual="" orig_nearest="" parent=""
  local same_fs_orig=false src_dev="" orig_dev=""
  # shellcheck disable=SC2034  # dir_write_cache and dir_ok_cache are accessed via nameref
  local -A recorded_leaves=() dir_write_cache=() dir_ok_cache=() claim_dir_ok=()
  local -a staged_recs=() aged_new_dirs=() leaf_created_dirs=()
  local rec="" stream_rc="" read_rc=0 has_ambiguous=false stat_leaves=""
  local claim_created=false claim_rel="" claim_dir="" claim_dir_id="" claim_record=""
  local claim_has_leftovers=false

  [[ "$rel_path" != */* && "$original_path" != / && "$original_path" != */ \
     && "$original_path" != *//* && "$original_path" != */./* && "$original_path" != */. \
     && "$original_path" != "$restore_dir" && "$original_path" != "$restore_dir/"* ]] || return 1
  _pending_aged_parse_identity "$identity" pa_mode pa_root pa_digest pa_marker || return 1
  [[ "$pa_mode" == manifest && "$pa_marker" == manifest ]] || return 1
  check_tree_mounts "$access" "$restore_dir" >&2 || return 1
  quarantine_dir_safe "$access" "$restore_dir" || return 1
  path_lookup_status "$access" "$original_path" || orig_rc=$?
  path_lookup_status "$access" "$src_path" || src_rc=$?
  [[ "$orig_rc" != 2 && "$src_rc" != 2 ]] || return 1
  if restore_source_conflict "$access" "$restore_dir" "$src_path" false \
     || restore_ancestor_conflict "$access" "$original_path"; then
    return 1
  fi
  [[ "$src_rc" -eq 0 ]] || return 1
  path_is_real_dir "$access" "$src_path" || return 1
  pending_tree_readable "$access" "$src_path" || return 1
  if [[ "$orig_rc" -eq 0 ]]; then
    path_is_real_dir "$access" "$original_path" || return 1
    check_tree_mounts "$access" "$original_path" contents >&2 || return 1
    orig_nearest="$original_path"
  else
    check_tree_mounts "$access" "$original_path" >&2 || return 1
    parent="${original_path%/*}"
    while [[ -n "$parent" ]]; do
      p_rc=0
      path_lookup_status "$access" "$parent" || p_rc=$?
      if [[ "$p_rc" -eq 0 ]]; then
        break
      elif [[ "$p_rc" -eq 2 ]]; then
        return 1
      fi
      parent="${parent%/*}"
    done
    orig_nearest="${parent:-/}"
  fi
  _pending_dir_writable_cached "$access" "$use_sudo" "$restore_dir" dir_write_cache || w_rc=$?
  [[ "$w_rc" -eq 0 ]] || return 1
  if [[ "$orig_rc" -ne 0 || "$use_sudo" == true ]]; then
    w_rc=0
    _pending_dir_writable_cached "$access" "$use_sudo" "$orig_nearest" dir_write_cache || w_rc=$?
    [[ "$w_rc" -eq 0 ]] || return 1
  fi
  move_has_room "$src_path" "$access" "$orig_nearest" "$access" "" || return 1
  if [[ "$access" == false ]]; then
    src_dev=$(LC_ALL=C stat -c '%d' -- "$src_path" 9>&- 8>&- 7<&- 6<&- 2>/dev/null) || src_dev=""
    orig_dev=$(LC_ALL=C stat -c '%d' -- "$orig_nearest" 9>&- 8>&- 7<&- 6<&- 2>/dev/null) || orig_dev=""
    [[ -n "$src_dev" && "$src_dev" == "$orig_dev" ]] && same_fs_orig=true
  fi
  actual=$(pending_file_identity "$access" "$src_path") || return 1
  [[ "$actual" =~ ^[0-9]+:[0-9]+:-?[0-9]+([.][0-9]+)?$ ]] || return 1
  [[ "$pa_root" == "$actual" && "$actual" != *:0 && "$actual" != *:0.000000000 ]] || return 1
  _pending_aged_decode_manifest "$restore_dir" "$rel_path" "$pa_digest" recorded_leaves || return 1

  # Batch-enumerate and stat all staged non-directory entries once for the target.
  # shellcheck disable=SC2016
  stat_leaves='root=$1; shift; cd -- "$root" || exit 1; LC_ALL=C stat --printf="%d:%i:%.9W:%f:%s:%.9Y:%h:%n\0" -- "${@/#"$root"/.}"'
  while read_rc=0; IFS= read -r -d '' rec || read_rc=$?; (( read_rc == 0 )); do
    if [[ -z "$rec" ]]; then
      IFS= read -r -d '' stream_rc || { read_rc=$?; stream_rc=""; }
      break
    fi
    staged_recs+=("$rec")
  done < <(print0_with_status with_sudo "$access" find -P "$src_path" -xdev -mindepth 1 ! -type d -exec bash -c "$stat_leaves" _ "$src_path" {} +)
  if (( read_rc > 128 )) || [[ "$stream_rc" != 0 ]]; then
    return 1
  fi

  local file_rel="" leaf_src="" leaf_src_parent="" dest_file="" claim_leaf=""
  local entry_links="" entry_id="" l_dev="" l_ino="" l_btime="" l_mode="" l_size="" l_mtime=""
  local rest="" l_ftype=0 leaf_is_link=false dest_rc=0
  # shellcheck disable=SC2034  # set by _pending_aged_leaf_dest_state
  local PENDING_LEAF_NEAREST_DIR=""
  local claim_mv_rc=0 pub_mv_rc=0 claim_stat="" claim_id="" claim_uid="" claim_gid=""
  local c_cur="" c_rest="" c_part="" c_ok=true prep_rc=0 pub_rc=0
  local RESTORE_ANCESTOR_CONFLICT=""

  for rec in "${staged_recs[@]}"; do
    rest="$rec"
    [[ "$rest" == *:* ]] || { has_ambiguous=true; continue; }
    l_dev=${rest%%:*}; rest=${rest#*:}
    [[ "$rest" == *:* ]] || { has_ambiguous=true; continue; }
    l_ino=${rest%%:*}; rest=${rest#*:}
    [[ "$rest" == *:* ]] || { has_ambiguous=true; continue; }
    l_btime=${rest%%:*}; rest=${rest#*:}
    [[ "$rest" == *:* ]] || { has_ambiguous=true; continue; }
    l_mode=${rest%%:*}; rest=${rest#*:}
    [[ "$rest" == *:* ]] || { has_ambiguous=true; continue; }
    l_size=${rest%%:*}; rest=${rest#*:}
    [[ "$rest" == *:* ]] || { has_ambiguous=true; continue; }
    l_mtime=${rest%%:*}; rest=${rest#*:}
    [[ "$rest" == *:* ]] || { has_ambiguous=true; continue; }
    entry_links=${rest%%:*}; rest=${rest#*:}
    if [[ "$rest" != ./?* ]]; then
      has_ambiguous=true
      continue
    fi
    file_rel="${rest#./}"
    if [[ -z "$file_rel" || "$file_rel" == /* || "$file_rel" == */ || "$file_rel" == *//* \
          || "$file_rel" == "." || "$file_rel" == ./* || "$file_rel" == */. || "$file_rel" == */./* \
          || "$file_rel" == ".." || "$file_rel" == ../* || "$file_rel" == */.. || "$file_rel" == */../* ]]; then
      has_ambiguous=true
      continue
    fi
    entry_id="${l_dev}:${l_ino}:${l_btime}:${l_mode}:${l_size}:${l_mtime}"
    if [[ ! "$l_mode" =~ ^[0-9a-fA-F]+$ ]]; then
      has_ambiguous=true
      continue
    fi
    l_ftype=$(( 16#$l_mode & 0xf000 ))
    if (( l_ftype != 0x8000 && l_ftype != 0xa000 )); then
      has_ambiguous=true
      continue
    fi
    if [[ -z "${recorded_leaves[$file_rel]+set}" || "${recorded_leaves[$file_rel]}" != "$entry_id" ]]; then
      has_ambiguous=true
      continue
    fi
    if [[ "$use_sudo" == true && "$entry_links" != 1 ]]; then
      has_ambiguous=true
      continue
    fi
    leaf_src="$src_path/$file_rel"
    if [[ "$use_sudo" == false ]]; then
      leaf_src_parent="${leaf_src%/*}"
      if [[ ! -w "$leaf_src_parent" || ! -x "$leaf_src_parent" ]]; then
        has_ambiguous=true
        continue
      fi
    fi
    if [[ "$access" == false ]]; then
      dest_rc=0
      _pending_aged_leaf_dest_state false "$use_sudo" "$original_path" "$orig_rc" "$file_rel" dir_write_cache "$orig_nearest" dir_ok_cache || dest_rc=$?
      if [[ "$dest_rc" -ne 0 ]]; then
        has_ambiguous=true
        continue
      fi
    fi

    # Lazily create ONE claim directory and ONE claim row for the entire target.
    if [[ "$claim_created" == false ]]; then
      if [[ "${_QUARANTINE_PROC_FD_OK:-false}" != true || -z "${_QUARANTINE_SESSION_FD:-}" ]] \
         || ! _allocate_pending_claim_rel "$access" "$restore_dir" "$meta_file" claim_rel; then
        has_ambiguous=true
        break
      fi
      claim_dir="$restore_dir/$claim_rel"
      if ! mkdir -m 700 -- "/proc/self/fd/$_QUARANTINE_SESSION_FD/$claim_rel" 6<&- 9>&- 8>&- 2>/dev/null; then
        has_ambiguous=true
        break
      fi
      if ! claim_dir_id=$(pending_file_identity false "$claim_dir") \
         || [[ ! "$claim_dir_id" =~ ^[0-9]+:[0-9]+:-?[0-9]+([.][0-9]+)?$ \
               || "$claim_dir_id" == *:0 || "$claim_dir_id" == *:0.000000000 ]]; then
        rmdir -- "/proc/self/fd/$_QUARANTINE_SESSION_FD/$claim_rel" 6<&- 9>&- 8>&- 2>/dev/null || true
        has_ambiguous=true
        break
      fi
      claim_record="pending-aged|${claim_rel}|${original_path}|${use_sudo}|${uid}|${gid}|${claim_dir_id}/${pa_digest}/manifest:${rel_path}|manual"
      if ! _record_pending_claim_row "$meta_file" "$claim_record"; then
        rmdir -- "/proc/self/fd/$_QUARANTINE_SESSION_FD/$claim_rel" 6<&- 9>&- 8>&- 2>/dev/null || true
        has_ambiguous=true
        break
      fi
      claim_created=true
    fi

    dest_file="$original_path/$file_rel"
    claim_leaf="$claim_dir/$file_rel"
    leaf_is_link=false
    (( l_ftype == 0xa000 )) && leaf_is_link=true
    leaf_created_dirs=()

    if [[ "$access" == true ]]; then
      prep_rc=0
      _restore_pending_aged_claim_and_prep_privileged \
        "$restore_dir" "$src_path" "$leaf_src" "$claim_dir" "$claim_leaf" \
        "$original_path" "$file_rel" "$dest_file" \
        "$pa_root" "$claim_dir_id" "$entry_id" leaf_created_dirs || prep_rc=$?
      if [[ "$prep_rc" -ne 0 ]]; then
        has_ambiguous=true
        [[ ${#leaf_created_dirs[@]} -gt 0 ]] && _prune_pending_leaf_dirs true leaf_created_dirs
        if [[ "$prep_rc" -ne 20 && "$prep_rc" -ne 24 ]]; then
          if ! _rollback_pending_aged_claim_leaf true "$restore_dir" "$claim_leaf" "$leaf_src"; then
            claim_has_leftovers=true
          fi
        fi
        continue
      fi
      pub_rc=0
      _restore_pending_aged_publish_privileged \
        "$restore_dir" "$claim_dir" "$claim_leaf" "$dest_file" \
        "$claim_dir_id" "${l_dev}:${l_ino}" "$leaf_is_link" "$uid:$gid" \
        "${leaf_created_dirs[@]}" || pub_rc=$?
      if [[ "$pub_rc" -eq 0 ]]; then
        if [[ ${#leaf_created_dirs[@]} -gt 0 ]]; then
          aged_new_dirs+=("${leaf_created_dirs[@]}")
        fi
        orig_rc=0
      elif [[ "$pub_rc" -eq 31 ]]; then
        # Published, but post-publish safety/mount check failed: do not chown created dirs.
        has_ambiguous=true
      else
        has_ambiguous=true
        [[ ${#leaf_created_dirs[@]} -gt 0 ]] && _prune_pending_leaf_dirs true leaf_created_dirs
        if ! _rollback_pending_aged_claim_leaf true "$restore_dir" "$claim_leaf" "$leaf_src"; then
          claim_has_leftovers=true
        fi
      fi
      continue
    fi

    # Unprivileged leaf path (no per-leaf quarantine.meta I/O).
    if [[ "$file_rel" == */* ]]; then
      c_cur="$claim_dir"
      c_rest="${file_rel%/*}"
      c_ok=true
      while [[ -n "$c_rest" ]]; do
        if [[ "$c_rest" == */* ]]; then
          c_part="${c_rest%%/*}"
          c_rest="${c_rest#*/}"
        else
          c_part="$c_rest"
          c_rest=""
        fi
        c_cur="$c_cur/$c_part"
        if [[ -n "${claim_dir_ok[$c_cur]+set}" ]]; then
          continue
        fi
        if [[ -L "$c_cur" ]]; then
          c_ok=false; break
        elif [[ -d "$c_cur" ]]; then
          claim_dir_ok["$c_cur"]=1
        elif [[ -e "$c_cur" ]]; then
          c_ok=false; break
        else
          if ! (umask 077; mkdir -- "$c_cur") 2>/dev/null; then
            c_ok=false; break
          fi
          claim_dir_ok["$c_cur"]=1
        fi
      done
      if [[ "$c_ok" != true ]]; then
        has_ambiguous=true
        continue
      fi
    fi

    claim_mv_rc=0
    _move_payload_noreplace false "$leaf_src" "$claim_leaf" || claim_mv_rc=$?
    if [[ "$claim_mv_rc" -ne 0 || -e "$leaf_src" || -L "$leaf_src" || ( ! -e "$claim_leaf" && ! -L "$claim_leaf" ) ]]; then
      has_ambiguous=true
      if [[ "$claim_mv_rc" -ne 2 ]]; then
        if ! _rollback_pending_aged_claim_leaf false "$restore_dir" "$claim_leaf" "$leaf_src"; then
          claim_has_leftovers=true
        fi
      fi
      continue
    fi

    if ! claim_stat=$(LC_ALL=C stat --printf='%d:%i:%.9W:%f:%s:%.9Y:%u:%g' -- "$claim_leaf" 9>&- 8>&- 7<&- 6<&- 2>/dev/null); then
      has_ambiguous=true
      if ! _rollback_pending_aged_claim_leaf false "$restore_dir" "$claim_leaf" "$leaf_src"; then
        claim_has_leftovers=true
      fi
      continue
    fi
    claim_gid="${claim_stat##*:}"
    rest="${claim_stat%:*}"
    claim_uid="${rest##*:}"
    claim_id="${rest%:*}"
    if [[ "$claim_id" != "$entry_id" ]]; then
      has_ambiguous=true
      if ! _rollback_pending_aged_claim_leaf false "$restore_dir" "$claim_leaf" "$leaf_src"; then
        claim_has_leftovers=true
      fi
      continue
    fi

    if [[ "$orig_rc" -eq 0 && "$file_rel" != */* ]]; then
      if [[ -L "$original_path" || ! -d "$original_path" || -e "$dest_file" || -L "$dest_file" ]]; then
        has_ambiguous=true
        if ! _rollback_pending_aged_claim_leaf false "$restore_dir" "$claim_leaf" "$leaf_src"; then
          claim_has_leftovers=true
        fi
        continue
      fi
    else
      if ! _restore_pending_mkdir_chain false "$original_path" "$file_rel" leaf_created_dirs \
         || [[ -e "$dest_file" || -L "$dest_file" ]]; then
        has_ambiguous=true
        [[ ${#leaf_created_dirs[@]} -gt 0 ]] && _prune_pending_leaf_dirs false leaf_created_dirs
        if ! _rollback_pending_aged_claim_leaf false "$restore_dir" "$claim_leaf" "$leaf_src"; then
          claim_has_leftovers=true
        fi
        continue
      fi
    fi

    pub_mv_rc=0
    _move_payload_noreplace false "$claim_leaf" "$dest_file" "" "${l_dev}:${l_ino}" || pub_mv_rc=$?
    if [[ "$pub_mv_rc" -ne 0 || -e "$claim_leaf" || -L "$claim_leaf" || ( ! -e "$dest_file" && ! -L "$dest_file" ) ]]; then
      has_ambiguous=true
      [[ ${#leaf_created_dirs[@]} -gt 0 ]] && _prune_pending_leaf_dirs false leaf_created_dirs
      if ! _rollback_pending_aged_claim_leaf false "$restore_dir" "$claim_leaf" "$leaf_src"; then
        claim_has_leftovers=true
      fi
      continue
    fi

    if restore_ancestor_conflict false "$dest_file" \
       || { [[ "$leaf_is_link" != true ]] && [[ -L "$dest_file" ]]; } \
       || ! _mountinfo_paths_clean_local "$leaf_is_link" "$dest_file" "${leaf_created_dirs[@]}" \
       || { [[ ${#leaf_created_dirs[@]} -gt 0 ]] && ! check_tree_mounts false "${leaf_created_dirs[0]}" >&2; }; then
      # Post-publish safety/mount check failed: do not append created dirs for chown.
      has_ambiguous=true
      continue
    fi

    if [[ ${#leaf_created_dirs[@]} -gt 0 ]]; then
      aged_new_dirs+=("${leaf_created_dirs[@]}")
    fi
    orig_rc=0

    if [[ "$same_fs_orig" != true || "$claim_uid:$claim_gid" != "$uid:$gid" ]]; then
      restore_chown_leaf false "$uid:$gid" "$dest_file"
    fi
  done

  if [[ ${#aged_new_dirs[@]} -gt 0 ]]; then
    chown_created_dirs_deepest_first "$access" "$uid:$gid" "${aged_new_dirs[@]}"
  fi

  # Re-verify session safety and mounts once right before final retirement.
  local session_ok=true remaining_claim="" remaining_src="" cur_root_id="" cur_claim_id=""
  if ! quarantine_dir_safe "$access" "$restore_dir" \
     || ! check_tree_mounts "$access" "$restore_dir" >&2; then
    session_ok=false
  fi

  if [[ "$claim_created" == true ]]; then
    local claim_empty=false
    if [[ "$session_ok" == true && "$claim_has_leftovers" == false ]] \
       && ! restore_source_conflict "$access" "$restore_dir" "$claim_dir" false \
       && cur_claim_id=$(pending_file_identity "$access" "$claim_dir") \
       && [[ "$cur_claim_id" == "$claim_dir_id" ]] \
       && remaining_claim=$(with_sudo "$access" find -P "$claim_dir" -xdev -mindepth 1 ! -type d -print -quit 2>/dev/null) \
       && [[ -z "$remaining_claim" ]]; then
      claim_empty=true
    fi
    if [[ "$claim_empty" != true ]]; then
      # Keep both claim row + claim dir + original row + staging + sidecar.
      return 1
    fi
    if [[ "$has_ambiguous" == false ]] \
       && ! restore_source_conflict "$access" "$restore_dir" "$src_path" false \
       && cur_root_id=$(pending_file_identity "$access" "$src_path") \
       && [[ "$cur_root_id" == "$pa_root" ]] \
       && remaining_src=$(with_sudo "$access" find -P "$src_path" -xdev -mindepth 1 ! -type d -print -quit 2>/dev/null) \
       && [[ -z "$remaining_src" ]]; then
      if [[ "$access" == true ]]; then
        _retire_aged_staging_privileged "$claim_dir" || return 1
        _retire_aged_staging_privileged "$src_path" || return 1
      else
        retire_aged_staging "$claim_dir" || return 1
        retire_aged_staging "$src_path" || return 1
      fi
      # One atomic metadata write retires both the claim row and the original row.
      _remove_pending_rows "$meta_file" "$meta_line" "$claim_record" || return 1
      _unlink_aged_manifest "$restore_dir" ".aged-manifest.${rel_path}" || return 1
      return 0
    fi
    # Staging still has ambiguous leaves, while the claim dir is verified empty:
    # retire only the empty claim dir and its claim row; keep original row & sidecar.
    if [[ "$access" == true ]]; then
      _retire_aged_staging_privileged "$claim_dir" || return 1
    else
      retire_aged_staging "$claim_dir" || return 1
    fi
    _remove_pending_rows "$meta_file" "$claim_record" || return 1
    return 1
  fi

  # No claim dir was created (0 eligible leaves moved, e.g. empty staging dir).
  [[ "$session_ok" == true && "$has_ambiguous" == false ]] || return 1
  if restore_source_conflict "$access" "$restore_dir" "$src_path" false \
     || ! cur_root_id=$(pending_file_identity "$access" "$src_path") \
     || [[ "$cur_root_id" != "$pa_root" ]] \
     || ! remaining_src=$(with_sudo "$access" find -P "$src_path" -xdev -mindepth 1 ! -type d -print -quit 2>/dev/null) \
     || [[ -n "$remaining_src" ]]; then
    return 1
  fi
  if [[ "$access" == true ]]; then
    _retire_aged_staging_privileged "$src_path" || return 1
  else
    retire_aged_staging "$src_path" || return 1
  fi
  _remove_pending_rows "$meta_file" "$meta_line" || return 1
  _unlink_aged_manifest "$restore_dir" ".aged-manifest.${rel_path}" || return 1
  return 0
}

# Resolve the nearest existing ancestor of DIR (defaulting to /), failing
# closed if lookup is inconclusive. Mirrors pending_restore_state.
_pending_nearest_existing_ancestor() {
  local access="$1" probe="${2:-/}"
  local -n _pnea_out="$3"
  local p_rc=0
  [[ "$probe" == /* ]] || return 1
  while [[ ${#probe} -gt 1 && "$probe" == */ ]]; do probe="${probe%/}"; done
  while [[ -n "$probe" && "$probe" != "/" ]]; do
    p_rc=0
    path_lookup_status "$access" "$probe" || p_rc=$?
    if [[ "$p_rc" -eq 0 ]]; then
      _pnea_out="$probe"
      return 0
    elif [[ "$p_rc" -eq 2 ]]; then
      return 1
    fi
    probe="${probe%/*}"
  done
  _pnea_out="/"
  return 0
}

# Claim a verified staged pending payload under a recorded temporary name in
# the pinned session, verify the claimed object's identity against the pending
# record, create any missing destination parent directories only after
# post-claim verification succeeds, and publish it at ORIGINAL_PATH only when
# verified. On mismatch or failure, never publish to ORIGINAL_PATH, prune any
# newly created empty destination parent directories, roll the claimed entry
# back without replacement when possible, and retain the pending mapping.
_restore_pending_payload() {
  local access="$1" restore_dir="$2" meta_file="$3" type="$4" rel_path="$5"
  local src_path="$6" original_path="$7" use_sudo="$8" uid="$9" gid="${10}" identity="${11}"
  local parent="${original_path%/*}" nearest_parent=""
  local claim_rel="" claim_path="" claim_record="" root_id="" expect_src_id=""
  local claim_mv_rc=0 pub_mv_rc=0
  local -a created_dirs=()
  RESTORE_PENDING_CLAIM_LEFT=""
  RESTORE_PENDING_CREATED_DIRS=()

  quarantine_dir_safe "$access" "$restore_dir" || return 1
  pending_restore_state "$access" "$restore_dir" "$type" "$rel_path" "$original_path" "$use_sudo" "$identity" || return 1
  _pending_nearest_existing_ancestor "$access" "${parent:-/}" nearest_parent || return 1
  move_has_room "$src_path" "$access" "$nearest_parent" "$access" "" || return 1

  _allocate_pending_claim_rel "$access" "$restore_dir" "$meta_file" claim_rel || return 1
  claim_path="$restore_dir/$claim_rel"
  claim_record="${type}|${claim_rel}|${original_path}|${use_sudo}|${uid}|${gid}|${identity}|manual"
  _record_pending_claim_row "$meta_file" "$claim_record" || return 1

  move_pending_payload "$access" "$src_path" "$claim_path" || claim_mv_rc=$?
  if [[ "$claim_mv_rc" -ne 0 ]]; then
    local claim_rb=true
    [[ "$claim_mv_rc" -eq 2 ]] && claim_rb=false
    _cleanup_pending_claim "$access" "$restore_dir" "$meta_file" "$src_path" "$claim_path" "$claim_record" "$claim_rb"
    return 1
  fi

  if ! quarantine_dir_safe "$access" "$restore_dir" \
     || ! pending_restore_state "$access" "$restore_dir" "$type" "$claim_rel" "$original_path" "$use_sudo" "$identity" \
     || ! _pending_nearest_existing_ancestor "$access" "${parent:-/}" nearest_parent \
     || ! move_has_room "$claim_path" "$access" "$nearest_parent" "$access" ""; then
    _cleanup_pending_claim "$access" "$restore_dir" "$meta_file" "$src_path" "$claim_path" "$claim_record"
    return 1
  fi

  if [[ -n "$parent" && "$parent" != "/" ]]; then
    if ! _restore_pending_mkdir_chain "$access" "$parent" "" created_dirs; then
      if [[ ${#created_dirs[@]} -gt 0 ]]; then
        _prune_pending_leaf_dirs "$access" created_dirs
      fi
      _cleanup_pending_claim "$access" "$restore_dir" "$meta_file" "$src_path" "$claim_path" "$claim_record"
      return 1
    fi
  fi

  root_id="${identity%%/*}"
  expect_src_id="${root_id%:*}"
  move_pending_payload "$access" "$claim_path" "$original_path" "" "$expect_src_id" || pub_mv_rc=$?
  if [[ "$pub_mv_rc" -ne 0 ]]; then
    if [[ ${#created_dirs[@]} -gt 0 ]]; then
      _prune_pending_leaf_dirs "$access" created_dirs
    fi
    _cleanup_pending_claim "$access" "$restore_dir" "$meta_file" "$src_path" "$claim_path" "$claim_record"
    return 1
  fi

  if ! _restore_cleanup_path_safe "$access" "$original_path" \
     || ! check_tree_mounts "$access" "$original_path" >&2; then
    if [[ ${#created_dirs[@]} -gt 0 ]]; then
      _prune_pending_leaf_dirs "$access" created_dirs
    fi
    _cleanup_pending_claim "$access" "$restore_dir" "$meta_file" "$src_path" "$claim_path" "$claim_record"
    return 1
  fi

  if ! _remove_pending_claim_row "$meta_file" "$claim_record"; then
    RESTORE_PENDING_CLAIM_LEFT="$claim_record"
  fi
  RESTORE_PENDING_CREATED_DIRS=("${created_dirs[@]}")
  return 0
}

quarantine_move_full() {
  local src="$1" dest="$2" rel="$3" use_sudo="$4" owner_info="$5" planned_identity="$6"
  local record="full|$rel|$src|$use_sudo|$owner_info" identity=${planned_identity%|*}
  local move_rc=0 dest_rc=0

  check_tree_mounts "$use_sudo" "$src" >&2 || return 1
  if [[ "$use_sudo" = true ]]; then
    # Finish the tree walk before the final path checks guarding mv.
    check_payload_hard_links true "$src" || return 1
  elif _cross_fs_has_unwritable_dir "$src" "$QUARANTINE_DIR"; then
    echo "  ${RED}Error: Refusing to quarantine '$src': contains a non-empty read-only directory in a cross-filesystem move (clean without --trash or with sudo); left in place.${NC}" >&2
    return 1
  fi
  if ! cleanup_target_path_unchanged "$use_sudo" "$src" "$planned_identity"; then
    echo "  ${RED}Error: Target path '$src' changed since analysis; refusing to move to quarantine.${NC}" >&2
    return 1
  fi
  if ! quarantine_new_dest_safe "$use_sudo" "$dest"; then
    echo "  ${RED}Error: Quarantine destination '$dest' already exists or has a symlinked/non-directory ancestor; refusing to move '$src'.${NC}" >&2
    return 1
  fi
  _quarantine_mover_prereqs_ok "$use_sudo" || return 1
  stage_quarantine_mapping "$record" "$identity" || return 1
  if ! cleanup_target_path_unchanged "$use_sudo" "$src" "$planned_identity" \
     || ! quarantine_new_dest_safe "$use_sudo" "$dest"; then
    quarantine_inflight_key=""
    echo "Warning: kept partial quarantine copy if present at '$dest'. Pending mapping needs manual inspection." >&2
    return 1
  fi
  move_pending_payload "$use_sudo" "$src" "$dest" "${QUARANTINE_DIR%/*}" || move_rc=$?
  if [[ "$move_rc" -ne 0 ]]; then
    if [[ "$move_rc" -eq 23 ]]; then
      path_lookup_status "$use_sudo" "$dest" || dest_rc=$?
      if [[ "$dest_rc" -eq 1 ]] && cleanup_target_path_unchanged "$use_sudo" "$src" "$planned_identity"; then
        drop_quarantine_mapping "$record" "$identity"
        return 1
      fi
    fi
    quarantine_inflight_key=""
    echo "Warning: kept partial quarantine copy if present at '$dest'. Pending mapping needs manual inspection." >&2
    return 1
  fi
  if restore_source_conflict "$use_sudo" "$QUARANTINE_DIR" "$dest" false; then
    quarantine_inflight_key=""
    echo "Error: Quarantine destination '$dest' or an ancestor became a symlink; refusing to chown." >&2
    return 1
  fi
  if [[ "$use_sudo" == true ]]; then
    if ! check_tree_mounts true "$QUARANTINE_DIR" >&2 \
       || ! chown_unshared_tree true "$(id -u):$(id -g)" "$dest"; then
      quarantine_inflight_key=""
      return 1
    fi
  fi
  complete_quarantine_mapping "$record" "$identity"
}

# True unless SRC sits on another filesystem or mount point than DEST and is
# larger than DEST's free space. A same-mount move is a rename and needs no
# room; a cross-filesystem or cross-mount one copies, and running out mid-copy
# would fill DEST. An empty BYTES sizes SRC only once the device or mount point
# differs. An unreadable device, mount point, or free-space figure falls back
# to trying the move. Sets MOVE_NEED_BYTES and MOVE_AVAIL_BYTES for the
# caller's message.
move_has_room() {
  local src="$1" src_sudo="$2" dest="$3" dest_sudo="$4" bytes="$5"
  local src_stat dest_stat src_dev src_mnt dest_dev dest_mnt avail
  src_stat=$(with_sudo "$src_sudo" stat -c '%d %m' "$src" 2>/dev/null) || return 0
  dest_stat=$(with_sudo "$dest_sudo" stat -c '%d %m' "$dest" 2>/dev/null) || return 0
  read -r src_dev src_mnt <<< "$src_stat"
  read -r dest_dev dest_mnt <<< "$dest_stat"
  [[ -n "$src_dev" && -n "$src_mnt" && -n "$dest_dev" && -n "$dest_mnt" ]] || return 0
  [[ "$src_dev" == "$dest_dev" && "$src_mnt" == "$dest_mnt" ]] && return 0
  if [[ -z "$bytes" ]]; then
    bytes=$(with_sudo "$src_sudo" du -sb -- "$src" 2>/dev/null || true)
    bytes=${bytes%%[[:space:]]*}
  fi
  [[ "$bytes" =~ ^0*([0123456789]+)$ ]] || return 0
  MOVE_NEED_BYTES=${BASH_REMATCH[1]}
  avail=$(get_fs_avail_bytes "$dest" "$dest_sudo")
  [[ -n "$avail" ]] || return 0
  MOVE_AVAIL_BYTES=$avail
  ! decimal_exceeds "$MOVE_NEED_BYTES" "$avail"
}

# move_has_room for a target about to be quarantined under $HOME.
quarantine_has_room() {
  require_quarantine_lock
  local target="$1" use_sudo="$2" bytes="$3" base
  base="$HOME/.cache/linux-cleaner/quarantine"
  refuse_symlinked_quarantine "$base" || exit 1
  (umask 077; mkdir -p "$base") || return 0
  refuse_symlinked_quarantine "$base" || exit 1
  move_has_room "$target" "$use_sudo" "$base" false "$bytes"
}

# Permanently delete a whole target and account for it. Sets OPERATION_FAILED on a
# failed delete so an unattended run exits non-zero, per cleaner.1's EXIT STATUS
# contract. Adds the target's size to the running total only when the delete worked.
delete_path_full() {
  local target="$1" label="$2" use_sudo="$3" bytes="$4" planned_identity="$5"
  local via="" path_rc=0
  [[ "$use_sudo" = true ]] && via=" with sudo"

  status_echo "  Cleaning ${YELLOW}${label}${NC} at '${target}'${via}..."
  if ! prepare_tree_removal "$use_sudo" "$target" "$planned_identity"; then
    OPERATION_FAILED=true
    target_failed=true
    return 0
  fi
  cleanup_target_path_unchanged "$use_sudo" "$target" "$planned_identity" || path_rc=$?
  if [[ "$path_rc" -eq 2 ]]; then
    # Already absent with clean ancestors: skip cleanly with 0 accounted bytes.
    status_echo "  [${YELLOW}SKIP${NC}] $label: skipped: target no longer exists."
    target_skipped=true
    return 0
  fi
  if [[ "$path_rc" -ne 0 ]]; then
    printf "  %sError: Refusing to delete '%s'%s: path changed since analysis.%s\n" "$RED" "$target" "$via" "$NC" >&2
    OPERATION_FAILED=true
    target_failed=true
    return 0
  fi
  if with_sudo "$use_sudo" rm -rf --one-file-system -- "$target"; then
    total_deleted_bytes=$((total_deleted_bytes + bytes))
    return 0
  fi
  printf "  %sError: Failed to delete '%s'%s%s\n" "$RED" "$target" "$via" "$NC" >&2
  OPERATION_FAILED=true
  # Flag the failure for the result report; a non-zero return would abort the run under set -e.
  target_failed=true
}

# Log one restored (or skipped) quarantine record; a no-op unless logging is on.
log_restore_outcome() {
  log_operation_event --mode restore --session "$(basename "$1")" --path "$2" --outcome "$3"
}

# True when the installed GNU mv predates coreutils 9.2 and lacks --no-copy.
_mv_lacks_no_copy() {
  if [[ -z "${_MV_LACKS_NO_COPY:-}" ]]; then
    local mv_help=""
    if mv_help=$(exec 9>&- 8>&- 7<&- 6<&-; LC_ALL=C mv --help 2>/dev/null) \
       && [[ "$mv_help" == *"--no-target-directory"* && "$mv_help" != *"--no-copy"* ]]; then
      _MV_LACKS_NO_COPY=true
    else
      _MV_LACKS_NO_COPY=false
    fi
  fi
  [[ "$_MV_LACKS_NO_COPY" == true ]]
}

# Replace DEST with SRC via rename(2) only, never falling back to copy+unlink.
# When the active quarantine base and session are pinned and Python 3 is
# available, publish via renameat on the pinned base and session descriptors,
# verifying the scratch file still holds the written (st_dev, st_ino).
_rename_only_replace() {
  local src="$1" dest="$2" tmp_id="${3:-}"
  local dest_dir="${dest%/*}" dest_base="${dest##*/}" src_dir="${src%/*}"
  if [[ -n "${_QUARANTINE_BASE_FD:-}" && -n "${_QUARANTINE_SESSION_FD:-}" \
        && "${_QUARANTINE_PROC_FD_OK:-false}" == true \
        && "$dest_dir" == "${_QUARANTINE_SESSION_PATH:-}" \
        && "$dest_base" == "quarantine.meta" \
        && "$src_dir" == "/proc/self/fd/$_QUARANTINE_BASE_FD" \
        && "$tmp_id" =~ ^[0-9]+:[0-9]+$ ]] \
     && command -v python3 >/dev/null 2>&1; then
    python3 -IBS -c "$_QUARANTINE_SESSION_PY" replace-meta \
      "$_QUARANTINE_BASE_ID" "$_QUARANTINE_SESSION_ID" "$_QUARANTINE_SESSION_NAME" \
      "$tmp_id" "$src" "$dest" \
      9>&- 8>&-
    return
  fi
  if ! _mv_lacks_no_copy; then
    if [[ "$dest_base" == "quarantine.meta" ]] && _quarantine_path_in_pinned_session "$dest_dir"; then
      quarantine_dir_safe false "$dest_dir" || return 1
      [[ "${_QUARANTINE_PROC_FD_OK:-false}" == true \
         && -n "${_QUARANTINE_BASE_FD:-}" && -n "${_QUARANTINE_SESSION_FD:-}" \
         && "$src_dir" == "/proc/self/fd/$_QUARANTINE_BASE_FD" ]] || return 1
      local pinned_dest="/proc/self/fd/$_QUARANTINE_SESSION_FD/quarantine.meta"
      [[ ! -L "$pinned_dest" && ( ! -e "$pinned_dest" || -f "$pinned_dest" ) ]] || return 1
      if [[ -n "$tmp_id" ]]; then
        [[ "$(LC_ALL=C stat -c '%d:%i' -- "$src" 2>/dev/null)" == "$tmp_id" ]] || return 1
      fi
      mv --no-copy -fT -- "$src" "$pinned_dest" 9>&- 8>&-
      return
    fi
    mv --no-copy -fT -- "$src" "$dest" 9>&- 8>&- 7<&- 6<&-
  elif command -v python3 >/dev/null 2>&1; then
    python3 -IBS -c 'import os, sys
try:
    os.replace(sys.argv[1], sys.argv[2])
except OSError as exc:
    q = bytes([39])
    sys.stderr.buffer.write(
        b"mv: cannot move " + q + os.fsencode(sys.argv[1]) + q
        + b" to " + q + os.fsencode(sys.argv[2]) + q + b": "
        + os.fsencode(exc.strerror or str(exc)) + b"\n"
    )
    sys.exit(1)' "$src" "$dest" 9>&- 8>&- 7<&- 6<&-
  else
    echo "Error: Rename-only metadata replacement requires GNU mv --no-copy or Python 3." >&2
    return 1
  fi
}

# Scratch stays beside the session so an interrupted rewrite is not payload.
# When pinned, create, write, fstat, and sync the scratch file exclusively
# through the pinned base descriptor so a base swap can never publish 0 bytes.
write_quarantine_metadata() {
  require_quarantine_lock
  local meta="$1" tmp="" durable="$2" meta_dir="" scratch_base="" pinned=false tmp_id=""
  shift 2
  meta_dir="${meta%/*}"
  if _quarantine_path_in_pinned_session "$meta_dir"; then
    quarantine_dir_safe false "$meta_dir" || return 1
    [[ -n "${_QUARANTINE_BASE_FD:-}" && -n "${_QUARANTINE_SESSION_FD:-}" \
       && "${_QUARANTINE_PROC_FD_OK:-false}" == true ]] || return 1
    pinned=true
    scratch_base="/proc/self/fd/$_QUARANTINE_BASE_FD"
  else
    scratch_base=$(dirname "$(dirname "$meta")")
  fi
  if [[ "$pinned" == true ]]; then
    tmp=$(mktemp "$scratch_base/.restore-meta.XXXXXX" 7<&- 9>&- 8>&-) || return 1
  else
    tmp=$(mktemp "$scratch_base/.restore-meta.XXXXXX" 9>&- 8>&- 7<&- 6<&-) || return 1
  fi
  _QU_META_TMP="$tmp"
  if {
       { [[ $# -eq 0 ]] || printf '%s\n' "$@" >&3; } \
       && { [[ "$pinned" != true ]] || tmp_id=$(LC_ALL=C stat -c '%d:%i' -- - <&3 9>&- 8>&- 7<&- 6<&- 2>/dev/null); }
     } 3>"$tmp" \
     && { [[ "$durable" == false ]] || sync -- "$tmp" 7<&- 9>&- 8>&-; } \
     && _rename_only_replace "$tmp" "$meta" "$tmp_id"; then
    _QU_META_TMP=""
    if [[ "$durable" != false ]]; then
      if [[ "$pinned" == true ]]; then
        if quarantine_dir_safe false "$meta_dir"; then
          sync -- "$meta_dir" 9>&- 8>&- 7<&- 6<&-
        else
          sync -- "/proc/self/fd/$_QUARANTINE_SESSION_FD" 6<&- 9>&- 8>&-
        fi
      else
        sync -- "$meta_dir" 9>&- 8>&- 7<&- 6<&-
      fi
    fi
    return
  fi
  _cleanup_qu_meta_tmp
  return 1
}

# Publish once, only if the snapshot contains every synced row exactly once.
# Retire aged manifest sidecars only after the updated metadata is published.
compact_quarantine_metadata() {
  local meta="$QUARANTINE_DIR/quarantine.meta" line i val
  local c_type="" c_rel="" c_id="" c_mname=""
  local -a rows=() out_rows=() retire_manifests=()
  local -A seen=()
  quarantine_dir_safe false "$QUARANTINE_DIR" && [[ -f "$meta" && ! -L "$meta" ]] || return 1
  read_quarantine_metadata "$meta" rows || return 1
  for i in "${!rows[@]}"; do
    line=${rows[i]}
    if [[ -n "$line" && -n "${quarantine_row_updates[$line]+set}" ]]; then
      [[ -z "${seen[$line]+set}" ]] || return 1
      seen["$line"]=1
      val=${quarantine_row_updates[$line]}
      [[ -n "$val" ]] && out_rows+=("$val")
      if [[ "$line" == pending-aged\|* && "$val" != pending-aged\|* ]]; then
        IFS='|' read -r c_type c_rel _ _ _ _ c_id <<< "$line" || return 1
        trim_to c_type "${c_type:-}"
        trim_to c_rel "${c_rel:-}"
        if [[ "$c_type" == pending-aged ]] && _pending_aged_sidecar_name "$c_rel" "${c_id:-}" c_mname; then
          retire_manifests+=("$c_mname")
        fi
      fi
    else
      out_rows+=("$line")
    fi
  done
  (( ${#seen[@]} == ${#quarantine_row_updates[@]} )) || return 1
  write_quarantine_metadata "$meta" true "${out_rows[@]}" || return 1
  for c_mname in "${retire_manifests[@]}"; do
    _unlink_aged_manifest "$QUARANTINE_DIR" "$c_mname" || return 1
  done
}

# A completed checkpoint authorizes only empty-directory removal, never payload.
retire_aged_staging() {
  local src="$1"
  [[ -L "$src" ]] && return 1
  if _quarantine_path_in_pinned_session "$src"; then
    _quarantine_session_identity_ok || return 1
  fi
  if [[ -e "$src" ]]; then
    [[ -d "$src" ]] || return 1
    check_tree_mounts false "$src" >&2 || return 1
    find "$src" -depth -type d -empty -delete 2>/dev/null || return 1
  fi
  [[ ! -e "$src" && ! -L "$src" ]]
}

# Best-effort: put a kept session's directory mtime back to SECONDS-SINCE-EPOCH (arg 2).
reset_session_mtime() {
  [[ -n "$2" ]] || return 0
  if [[ "${_QUARANTINE_PROC_FD_OK:-false}" == true \
        && -n "${_QUARANTINE_SESSION_FD:-}" && "$1" == "${_QUARANTINE_SESSION_PATH:-}" ]]; then
    touch -m -d "@$2" -- "/proc/self/fd/$_QUARANTINE_SESSION_FD" 6<&- 9>&- 8>&- 2>/dev/null || true
    return 0
  fi
  touch -m -d "@$2" -- "$1" 9>&- 8>&- 7<&- 6<&- 2>/dev/null || true
}

# --hold-session / --release-session (ACTION is hold or release): create or remove
# the private .hold marker that purge, --trash-keep-days, --trash-max-size,
# --trash-keep-latest, and --trash-free-goal retention honor. The session's mtime
# is put back, so a hold never changes its age.
set_session_hold() {
  require_quarantine_lock
  local action="$1" target="$2" dir="" session_mtime
  local quarantine_base="$HOME/.cache/linux-cleaner/quarantine"
  refuse_symlinked_quarantine "$quarantine_base" || exit 1
  resolve_quarantine_session_dir "$target" dir
  local name marker="$dir/.hold"
  name=$(basename "$dir")
  if ! session_mtime=$(stat -c %Y "$dir" 2>/dev/null); then
    echo "${RED}Error: Failed to read the age of quarantine session '$dir'.${NC}" >&2
    log_operation_event --mode "$action" --session "$name" --outcome failed
    exit 1
  fi

  if [[ "$action" == hold ]]; then
    if session_is_held "$dir"; then
      echo "Session $name is already held."
      return 0
    fi
    # noclobber opens with O_EXCL, so a racing symlink is never followed.
    if ! (umask 077; set -C; : > "$marker") 2>/dev/null; then
      echo "${RED}Error: Failed to create hold marker '$marker'.${NC}" >&2
      log_operation_event --mode hold --session "$name" --outcome failed
      exit 1
    fi
    reset_session_mtime "$dir" "$session_mtime"
    log_operation_event --mode hold --session "$name" --outcome success
    echo "${GREEN}Held session $name; purges, --trash-keep-days, --trash-max-size, --trash-keep-latest, and --trash-free-goal retention skip it until --release-session $name.${NC}"
    return 0
  fi

  if [[ ! -e "$marker" && ! -L "$marker" ]]; then
    echo "Session $name is not held."
    return 0
  fi
  if [[ -d "$marker" && ! -L "$marker" ]] || ! rm -f -- "$marker"; then
    echo "${RED}Error: Failed to remove hold marker '$marker'; the session is still held.${NC}" >&2
    log_operation_event --mode release --session "$name" --outcome failed
    exit 1
  fi
  reset_session_mtime "$dir" "$session_mtime"
  log_operation_event --mode release --session "$name" --outcome success
  echo "${GREEN}Released session $name; normal purge and retention apply again.${NC}"
}

# Structural check on a quarantine.meta record before path probes or sudo.
# Sets RESTORE_RECORD_ERROR to the failed rule description when returning non-zero.
validate_restore_record() {
  local rel_path="$1" original_path="$2" use_sudo="$3" uid="$4" gid="$5"
  local type="${6:-}" raw_line="${7:-}"
  local top_rel="${rel_path%%/*}" sep_count
  local -a _vr_parts=()
  RESTORE_RECORD_ERROR=""
  IFS='|' read -r -a _vr_parts <<< "${raw_line}x"
  sep_count=$(( ${#_vr_parts[@]} - 1 ))
  if [[ "$type" == pending-full || "$type" == pending-aged ]]; then
    if (( sep_count > 7 )) || { (( sep_count == 7 )) && [[ "${raw_line##*|}" != "manual" ]]; }; then
      RESTORE_RECORD_ERROR="surplus fields ($((sep_count + 1)) fields)"
      return 1
    fi
  elif (( sep_count > 5 )); then
    RESTORE_RECORD_ERROR="surplus fields ($((sep_count + 1)) fields)"
    return 1
  fi
  if [[ -z "$rel_path" || "$rel_path" == /* \
        || "$top_rel" == "quarantine.meta" || "$top_rel" == ".hold" || "$top_rel" == .aged-manifest.* \
        || "$rel_path" == "." || "$rel_path" == ./* || "$rel_path" == */. || "$rel_path" == */./* \
        || "$rel_path" == ".." || "$rel_path" == ../* || "$rel_path" == */.. || "$rel_path" == */../* ]]; then
    RESTORE_RECORD_ERROR="invalid relative path '$rel_path'"
    return 1
  fi
  if [[ "$original_path" != /* || "$original_path" == ".." || "$original_path" == ../* || "$original_path" == */.. || "$original_path" == */../* ]]; then
    RESTORE_RECORD_ERROR="invalid original path '$original_path'"
    return 1
  fi
  if [[ "$use_sudo" != "true" && "$use_sudo" != "false" ]]; then
    RESTORE_RECORD_ERROR="invalid use_sudo '$use_sudo' (must be true or false)"
    return 1
  fi
  if [[ ( -n "$uid" && ! "$uid" =~ ^[[:digit:]]+$ ) || ( -n "$gid" && ! "$gid" =~ ^[[:digit:]]+$ ) ]]; then
    RESTORE_RECORD_ERROR="invalid uid/gid '$uid:$gid' (must be ASCII digits)"
    return 1
  fi
  return 0
}

# Return 0 for a move, 2 for a conflict (setting the record's move_conflict),
# and 1 for a move error. For a payload, return 3 if a cross-filesystem move
# published the destination and then failed to remove the source, leaving both
# paths to check before cleanup.
_restore_move_noreplace() {
  local use_sudo="$1" src="$2" dest="$3" kind="${4:-backup}" move_rc=0
  _move_payload_noreplace "$use_sudo" "$src" "$dest" || move_rc=$?
  if [[ "$move_rc" -eq 0 ]]; then
    if [[ -x "${src%/*}/" ]]; then
      # The quarantine tree is normally searchable without another sudo call.
      [[ -e "$src" || -L "$src" ]] || return 0
    elif [[ "$use_sudo" == true ]]; then
      # shellcheck disable=SC2016
      if with_sudo true bash -c '[[ -x "${1%/*}/" && ! -e "$1" && ! -L "$1" ]]' _ "$src"; then
        return 0
      fi
    fi
    move_conflict=true
    echo "${RED}Error: Could not confirm the move of '$src' to '$dest'. Conflict detected, skipping.${NC}" >&2
    return 2
  fi
  if [[ "$move_rc" -eq 2 ]]; then
    move_conflict=true
    echo "${RED}Error: Could not confirm the move of '$src' to '$dest'. Conflict detected, skipping.${NC}" >&2
    return 2
  fi
  if [[ "$move_rc" -eq 3 && "$kind" == payload ]] \
     && path_present "$use_sudo" "$src" && path_present "$use_sudo" "$dest"; then
    return 3
  fi
  return 1
}

# Rollbacks are only attempted on failed records. A late arrival at the
# rollback path makes the record a conflict and leaves the backup in place.
_restore_rollback_move() {
  local use_sudo="$1" backup="$2" dest="$3"
  if _restore_move_noreplace "$use_sudo" "$backup" "$dest"; then
    echo "Rolled back pre-restore backup '$backup' to '$dest'." >&2
  elif [[ $? -ne 2 ]]; then
    echo "${RED}Error: Failed to roll back pre-restore backup '$backup' to '$dest'.${NC}" >&2
  fi
}

# Atomically move a colliding non-symlink restore destination aside to a unique
# sibling backup path (<dest>.pre-restore-<session>[.N]). Returns 0 with
# RESTORE_BACKUP_PATH set, 2 on a symlink or late collision, or 1
# on invalid path or move error.
_backup_restore_conflict() {
  local use_sudo="$1" dest="$2" session_name="$3"
  local clean_dest base cand suffix=0 RESTORE_ANCESTOR_CONFLICT=""
  RESTORE_BACKUP_PATH=""
  strip_trailing_slashes_to clean_dest "$dest"
  if [[ -z "$clean_dest" || "$clean_dest" == "/" ]]; then
    echo "${RED}Error: Refusing to back up unsafe restore destination '$dest'.${NC}" >&2
    return 1
  fi
  if restore_ancestor_conflict "$use_sudo" "$clean_dest"; then
    echo "${RED}Error: Restore destination ancestor '$RESTORE_ANCESTOR_CONFLICT' for '$clean_dest' is a symlink or not a directory. Conflict detected, skipping.${NC}" >&2
    return 2
  fi
  if with_sudo "$use_sudo" test -L "$clean_dest"; then
    echo "${RED}Error: Restore destination '$clean_dest' is a symlink. Conflict detected, skipping.${NC}" >&2
    return 2
  fi
  base="${clean_dest}.pre-restore-${session_name}"
  cand="$base"
  while path_present "$use_sudo" "$cand"; do
    suffix=$((suffix + 1))
    if [[ "$suffix" -gt 999 ]]; then
      echo "${RED}Error: Too many existing pre-restore backups beside '$clean_dest'.${NC}" >&2
      return 1
    fi
    cand="${base}.${suffix}"
  done
  if [[ "$use_sudo" == true ]]; then
    if restore_ancestor_conflict true "$clean_dest"; then
      echo "${RED}Error: Restore destination ancestor '$RESTORE_ANCESTOR_CONFLICT' for '$clean_dest' is a symlink or not a directory. Conflict detected, skipping.${NC}" >&2
      return 2
    fi
    if with_sudo true test -L "$clean_dest"; then
      echo "${RED}Error: Restore destination '$clean_dest' is a symlink. Conflict detected, skipping.${NC}" >&2
      return 2
    fi
  fi
  local move_rc=0
  _restore_move_noreplace "$use_sudo" "$clean_dest" "$cand" || move_rc=$?
  if [[ "$move_rc" -ne 0 ]]; then
    [[ "$move_rc" -eq 2 ]] && return 2
    echo "${RED}Error: Failed to back up existing restore conflict '$clean_dest' to '$cand'.${NC}" >&2
    return 1
  fi
  RESTORE_BACKUP_PATH="$cand"
  echo "Backed up existing restore conflict '$clean_dest' to '$cand'."
  return 0
}

# Roll back leaf and newly created empty intermediate directory backups on a
# failed aged file restore, preserving any directory already holding restored files.
_rollback_aged_backups() {
  local use_sudo="$1" dest_file="$2" leaf_backup="$3" dir_target="$4" dir_backup="$5"
  if [[ -n "$leaf_backup" ]]; then
    if ! _restore_cleanup_path_safe "$use_sudo" "$dest_file" \
       || with_sudo "$use_sudo" test -L "$leaf_backup"; then
      echo "${YELLOW}Warning: skipping rollback of '$leaf_backup' to '$dest_file': destination or an ancestor is a symlink or not a directory; keeping data.${NC}" >&2
    elif ! path_present "$use_sudo" "$dest_file"; then
      _restore_rollback_move "$use_sudo" "$leaf_backup" "$dest_file"
    fi
  fi
  if [[ -n "$dir_backup" && -n "$dir_target" ]]; then
    if ! _restore_cleanup_path_safe "$use_sudo" "$dir_target" \
       || with_sudo "$use_sudo" test -L "$dir_backup"; then
      echo "${YELLOW}Warning: skipping rollback of '$dir_backup' to '$dir_target': destination or an ancestor is a symlink or not a directory; keeping data.${NC}" >&2
    elif [[ "$move_conflict" != true ]]; then
      # Remove any empty directories created at or beneath $dir_target (using find so
      # >PATH_MAX trees created by mkdir are pruned cleanly via *at syscalls).
      if check_tree_mounts "$use_sudo" "$dir_target" >&2; then
        with_sudo "$use_sudo" find "$dir_target" -depth -type d -empty -delete 2>/dev/null || true
      fi
      if [[ "$use_sudo" == true ]] \
         && { ! _restore_cleanup_path_safe true "$dir_target" || with_sudo true test -L "$dir_backup"; }; then
        echo "${YELLOW}Warning: skipping rollback of '$dir_backup' to '$dir_target': destination or an ancestor is a symlink or not a directory; keeping data.${NC}" >&2
      elif ! path_present "$use_sudo" "$dir_target"; then
        _restore_rollback_move "$use_sudo" "$dir_backup" "$dir_target"
      fi
    fi
  fi
}

# Retire the pinned quarantine session without recursive removal: move only the
# known entries (quarantine.meta and .hold) aside through the pinned session fd,
# re-verify the session entry's (st_dev, st_ino) in the pinned quarantine base,
# and remove the session via unlinkat(AT_REMOVEDIR) / rmdir. If a new entry
# prevents removal or identity changed, restore quarantine.meta (and .hold)
# into the pinned session and leave the base entry intact.
# Exit codes: 0 retired, 2 unrecorded entry remains (entry name on stdout),
#             4 session/base identity changed or uncertain, 3 other error.
_retire_pinned_quarantine_session() {
  local restore_dir="$1" rc=0
  if [[ -n "${_QUARANTINE_BASE_FD:-}" && -n "${_QUARANTINE_SESSION_FD:-}" ]] \
     && _quarantine_path_in_pinned_session "$restore_dir" \
     && command -v python3 >/dev/null 2>&1; then
    python3 -IBS -c "$_QUARANTINE_SESSION_PY" retire-session \
      "$_QUARANTINE_BASE_ID" "$_QUARANTINE_SESSION_ID" "$_QUARANTINE_SESSION_NAME" \
      9>&- 8>&- || rc=$?
    return "$rc"
  fi
  # No-Python fallback: verify pinned identity, stash known files exclusively
  # through /proc/self/fd/$_QUARANTINE_BASE_FD/..., trap INT/TERM to restore
  # them into fd 7 on interruption, rmdir through the pinned base fd (never
  # rm -rf), and verify fd 7's link count dropped to 0 before discarding.
  [[ -n "${_QUARANTINE_BASE_FD:-}" && -n "${_QUARANTINE_SESSION_FD:-}" \
     && "${_QUARANTINE_PROC_FD_OK:-false}" == true ]] || return 4
  quarantine_dir_safe false "$restore_dir" || return 4
  local base_dev="" sess_dev=""
  base_dev=$(LC_ALL=C stat -c '%d' -- - <&"$_QUARANTINE_BASE_FD" 2>/dev/null) || return 4
  sess_dev=$(LC_ALL=C stat -c '%d' -- - <&"$_QUARANTINE_SESSION_FD" 2>/dev/null) || return 4
  [[ -n "$base_dev" && "$base_dev" == "$sess_dev" ]] || return 4
  (
    local base_fd_dir="/proc/self/fd/$_QUARANTINE_BASE_FD"
    local sess_entry="$base_fd_dir/$_QUARANTINE_SESSION_NAME"
    local sess_root="/proc/self/fd/$_QUARANTINE_SESSION_FD/."
    local sess_meta="/proc/self/fd/$_QUARANTINE_SESSION_FD/quarantine.meta"
    local sess_hold="/proc/self/fd/$_QUARANTINE_SESSION_FD/.hold"
    local extra="" extra_found=false rem_found=false tmp_meta="" tmp_hold="" use_nocopy=false
    local have_meta=false have_hold=false
    local tmp_meta_init_id="" tmp_hold_init_id=""
    local meta_mv_started=false hold_mv_started=false retired=false
    local -a man_names=() man_stashed_names=() man_tmps=() man_init_ids=() man_started=()
    local man_entry="" man_stream_rc="" man_read_rc=0 man_i=0 man_idx=0 man_tmp="" man_init_id="" man_sess_f=""
    _fb_find_first() {
      local -n _ff_found="$1" _ff_name="$2"
      shift 2
      local _ff_entry="" _ff_stream_rc="" _ff_read_rc=0
      _ff_found=false
      _ff_name=""
      while _ff_read_rc=0; IFS= read -r -d '' _ff_entry || _ff_read_rc=$?; (( _ff_read_rc == 0 )); do
        if [[ -z "$_ff_entry" ]]; then
          IFS= read -r -d '' _ff_stream_rc || { _ff_read_rc=$?; _ff_stream_rc=""; }
          break
        fi
        if [[ "$_ff_found" != true ]]; then
          _ff_name="$_ff_entry"
          _ff_found=true
        fi
      done < <(print0_with_status find "$@" 2>/dev/null)
      (( _ff_read_rc <= 128 )) && [[ "$_ff_stream_rc" == 0 ]]
    }
    if [[ -L "$sess_meta" || ( -e "$sess_meta" && ! -f "$sess_meta" ) ]]; then
      printf '%s' "quarantine.meta"
      exit 2
    fi
    if [[ ! -L "$sess_meta" && -f "$sess_meta" ]]; then
      have_meta=true
    elif [[ -L "$sess_meta" || -e "$sess_meta" ]]; then
      printf '%s' "quarantine.meta"
      exit 2
    fi
    if [[ -L "$sess_hold" || ( -e "$sess_hold" && ! -f "$sess_hold" ) ]]; then
      printf '%s' ".hold"
      exit 2
    fi
    if [[ ! -L "$sess_hold" && -f "$sess_hold" ]]; then
      have_hold=true
    elif [[ -L "$sess_hold" || -e "$sess_hold" ]]; then
      printf '%s' ".hold"
      exit 2
    fi
    if ! _fb_find_first extra_found extra "$sess_root" -mindepth 1 -maxdepth 1 ! -name quarantine.meta ! \( -name .hold -type f \) ! \( -name '.aged-manifest.?*' -type f \) -printf '%f\0' -quit; then
      exit 3
    fi
    if [[ "$extra_found" == true ]]; then
      printf '%s' "$extra"
      exit 2
    fi
    while man_read_rc=0; IFS= read -r -d '' man_entry || man_read_rc=$?; (( man_read_rc == 0 )); do
      if [[ -z "$man_entry" ]]; then
        IFS= read -r -d '' man_stream_rc || { man_read_rc=$?; man_stream_rc=""; }
        break
      fi
      man_names+=("$man_entry")
    done < <(print0_with_status find "$sess_root" -mindepth 1 -maxdepth 1 -name '.aged-manifest.?*' -type f -printf '%f\0' 2>/dev/null)
    if (( man_read_rc > 128 )) || [[ "$man_stream_rc" != 0 ]]; then
      exit 3
    fi
    ! _mv_lacks_no_copy && use_nocopy=true
    _fb_restore_one() {
      local tmp_f="$1" init_id="$2" mv_started="$3" sess_f="$4" label="$5" cur_id=""
      [[ -n "$tmp_f" ]] || return 0
      if [[ "$mv_started" != true ]]; then
        rm -f -- "$tmp_f" 2>/dev/null || true
        return 0
      fi
      if ! cur_id=$(LC_ALL=C stat -c '%d:%i' -- "$tmp_f" 2>/dev/null); then
        if [[ ! -e "$tmp_f" && ! -L "$tmp_f" ]]; then
          return 0
        fi
        echo "${RED}Error: Unable to verify stashed '${label}' for session '${_QUARANTINE_SESSION_NAME}'; preserved at '${_QUARANTINE_BASE_PHYS}/${tmp_f##*/}'.${NC}" >&2
        return 1
      fi
      if [[ -n "$init_id" && "$cur_id" == "$init_id" ]]; then
        rm -f -- "$tmp_f" 2>/dev/null || true
        return 0
      fi
      if [[ ! -e "$sess_f" && ! -L "$sess_f" ]]; then
        if [[ "$use_nocopy" == true ]]; then
          mv --no-copy -nT -- "$tmp_f" "$sess_f" 2>/dev/null || true
        else
          mv -nT -- "$tmp_f" "$sess_f" 2>/dev/null || true
        fi
      fi
      if [[ -e "$tmp_f" || -L "$tmp_f" ]]; then
        echo "${RED}Error: Unable to restore stashed '${label}' into session '${_QUARANTINE_SESSION_NAME}'; preserved at '${_QUARANTINE_BASE_PHYS}/${tmp_f##*/}'.${NC}" >&2
        return 1
      fi
      return 0
    }
    _fb_discard_stashed() {
      local idx=0
      for (( idx = ${#man_tmps[@]} - 1; idx >= 0; idx-- )); do
        [[ -z "${man_tmps[idx]:-}" ]] || rm -f -- "${man_tmps[idx]}" 2>/dev/null || true
      done
      [[ -z "$tmp_hold" ]] || rm -f -- "$tmp_hold" 2>/dev/null || true
      [[ -z "$tmp_meta" ]] || rm -f -- "$tmp_meta" 2>/dev/null || true
    }
    _fb_restore_stashed() {
      local restore_rc=0 idx=0
      trap '' INT TERM
      _fb_restore_one "$tmp_meta" "$tmp_meta_init_id" "$meta_mv_started" "$sess_meta" "quarantine.meta" || restore_rc=1
      _fb_restore_one "$tmp_hold" "$tmp_hold_init_id" "$hold_mv_started" "$sess_hold" ".hold" || restore_rc=1
      for idx in "${!man_tmps[@]}"; do
        _fb_restore_one "${man_tmps[idx]:-}" "${man_init_ids[idx]:-}" "${man_started[idx]:-false}" \
          "/proc/self/fd/$_QUARANTINE_SESSION_FD/${man_stashed_names[idx]:-}" "${man_stashed_names[idx]:-}" || restore_rc=1
      done
      if [[ -n "$man_tmp" ]]; then
        rm -f -- "$man_tmp" 2>/dev/null || true
      fi
      return "$restore_rc"
    }
    # shellcheck disable=SC2329  # invoked via INT/TERM traps below
    _fb_on_sig() {
      local sig_rc="$1" sig_nlink=""
      trap '' INT TERM
      if [[ "$retired" == true ]]; then
        _fb_discard_stashed
        exit 0
      fi
      sig_nlink=$(LC_ALL=C stat -c '%h' -- - <&"$_QUARANTINE_SESSION_FD" 2>/dev/null) || sig_nlink=""
      if [[ "$sig_nlink" == "0" ]]; then
        _fb_discard_stashed
        exit 0
      fi
      _fb_restore_stashed || true
      exit "$sig_rc"
    }
    trap '_fb_on_sig 130' INT
    trap '_fb_on_sig 143' TERM
    if [[ "$have_meta" == true ]]; then
      if [[ -L "$sess_meta" || ( -e "$sess_meta" && ! -f "$sess_meta" ) ]]; then
        _fb_restore_stashed || true
        printf '%s' "quarantine.meta"
        exit 2
      fi
      if [[ ! -L "$sess_meta" && -f "$sess_meta" ]]; then
        tmp_meta=$(mktemp "$base_fd_dir/.restore-meta.XXXXXX") || exit 3
        if ! tmp_meta_init_id=$(LC_ALL=C stat -c '%d:%i' -- "$tmp_meta" 2>/dev/null) || [[ -z "$tmp_meta_init_id" ]]; then
          _fb_restore_stashed || true
          exit 3
        fi
        meta_mv_started=true
        if [[ "$use_nocopy" == true ]]; then
          if ! mv --no-copy -fT -- "$sess_meta" "$tmp_meta" 2>/dev/null; then
            _fb_restore_stashed || true
            exit 3
          fi
        elif ! mv -fT -- "$sess_meta" "$tmp_meta" 2>/dev/null; then
          _fb_restore_stashed || true
          exit 3
        fi
        if [[ -L "$tmp_meta" || ! -f "$tmp_meta" ]]; then
          _fb_restore_stashed || true
          printf '%s' "quarantine.meta"
          exit 2
        fi
      elif [[ -L "$sess_meta" || -e "$sess_meta" ]]; then
        _fb_restore_stashed || true
        printf '%s' "quarantine.meta"
        exit 2
      fi
    fi
    if [[ "$have_hold" == true ]]; then
      if [[ -L "$sess_hold" || ( -e "$sess_hold" && ! -f "$sess_hold" ) ]]; then
        _fb_restore_stashed || true
        printf '%s' ".hold"
        exit 2
      fi
      if [[ ! -L "$sess_hold" && -f "$sess_hold" ]]; then
        tmp_hold=$(mktemp "$base_fd_dir/.restore-meta.XXXXXX") || tmp_hold=""
        if [[ -z "$tmp_hold" ]]; then
          _fb_restore_stashed || true
          exit 3
        fi
        if ! tmp_hold_init_id=$(LC_ALL=C stat -c '%d:%i' -- "$tmp_hold" 2>/dev/null) || [[ -z "$tmp_hold_init_id" ]]; then
          _fb_restore_stashed || true
          exit 3
        fi
        hold_mv_started=true
        if [[ "$use_nocopy" == true ]]; then
          if ! mv --no-copy -fT -- "$sess_hold" "$tmp_hold" 2>/dev/null; then
            _fb_restore_stashed || true
            exit 3
          fi
        elif ! mv -fT -- "$sess_hold" "$tmp_hold" 2>/dev/null; then
          _fb_restore_stashed || true
          exit 3
        fi
        if [[ -L "$tmp_hold" || ! -f "$tmp_hold" ]]; then
          _fb_restore_stashed || true
          printf '%s' ".hold"
          exit 2
        fi
      elif [[ -L "$sess_hold" || -e "$sess_hold" ]]; then
        _fb_restore_stashed || true
        printf '%s' ".hold"
        exit 2
      fi
    fi
    for man_i in "${!man_names[@]}"; do
      man_sess_f="/proc/self/fd/$_QUARANTINE_SESSION_FD/${man_names[man_i]}"
      if [[ -L "$man_sess_f" || ( -e "$man_sess_f" && ! -f "$man_sess_f" ) ]]; then
        _fb_restore_stashed || true
        printf '%s' "${man_names[man_i]}"
        exit 2
      fi
      if [[ ! -L "$man_sess_f" && -f "$man_sess_f" ]]; then
        man_tmp=""
        man_tmp=$(mktemp "$base_fd_dir/.restore-meta.XXXXXX") || man_tmp=""
        if [[ -z "$man_tmp" ]]; then
          _fb_restore_stashed || true
          exit 3
        fi
        man_idx=${#man_tmps[@]}
        man_stashed_names+=("${man_names[man_i]}")
        man_init_ids+=("")
        man_started+=(false)
        man_tmps+=("$man_tmp")
        man_tmp=""
        man_init_id=$(LC_ALL=C stat -c '%d:%i' -- "${man_tmps[man_idx]}" 2>/dev/null) || man_init_id=""
        if [[ -z "$man_init_id" ]]; then
          _fb_restore_stashed || true
          exit 3
        fi
        man_init_ids[man_idx]="$man_init_id"
        man_started[man_idx]=true
        if [[ "$use_nocopy" == true ]]; then
          if ! mv --no-copy -fT -- "$man_sess_f" "${man_tmps[man_idx]}" 2>/dev/null; then
            _fb_restore_stashed || true
            exit 3
          fi
        elif ! mv -fT -- "$man_sess_f" "${man_tmps[man_idx]}" 2>/dev/null; then
          _fb_restore_stashed || true
          exit 3
        fi
        if [[ -L "${man_tmps[man_idx]}" || ! -f "${man_tmps[man_idx]}" ]]; then
          _fb_restore_stashed || true
          printf '%s' "${man_names[man_i]}"
          exit 2
        fi
      elif [[ -L "$man_sess_f" || -e "$man_sess_f" ]]; then
        _fb_restore_stashed || true
        printf '%s' "${man_names[man_i]}"
        exit 2
      fi
    done
    local cur_entry_id="" cur_nlink=""
    cur_entry_id=$(LC_ALL=C stat -c '%d:%i' -- "$sess_entry" 2>/dev/null) || cur_entry_id=""
    if [[ -L "$sess_entry" || ! -d "$sess_entry" || "$cur_entry_id" != "$_QUARANTINE_SESSION_ID" ]] \
       || ! quarantine_dir_safe false "$restore_dir"; then
      _fb_restore_stashed || true
      exit 4
    fi
    if rmdir -- "$sess_entry" 2>/dev/null; then
      cur_nlink=$(LC_ALL=C stat -c '%h' -- - <&"$_QUARANTINE_SESSION_FD" 2>/dev/null) || cur_nlink=""
      if [[ "$cur_nlink" != "0" ]]; then
        _fb_restore_stashed || true
        exit 4
      fi
      trap '' INT TERM
      retired=true
      _fb_discard_stashed
      exit 0
    fi
    cur_entry_id=""
    cur_entry_id=$(LC_ALL=C stat -c '%d:%i' -- "$sess_entry" 2>/dev/null) || cur_entry_id=""
    if [[ -L "$sess_entry" || ! -d "$sess_entry" || "$cur_entry_id" != "$_QUARANTINE_SESSION_ID" ]] \
       || ! quarantine_dir_safe false "$restore_dir"; then
      cur_nlink=$(LC_ALL=C stat -c '%h' -- - <&"$_QUARANTINE_SESSION_FD" 2>/dev/null) || cur_nlink=""
      if [[ "$cur_nlink" != "0" ]]; then
        _fb_restore_stashed || true
      fi
      exit 4
    fi
    _fb_find_first rem_found extra "$sess_root" -mindepth 1 -maxdepth 1 -printf '%f\0' -quit || true
    _fb_restore_stashed || true
    _fb_find_first extra_found extra "$sess_root" -mindepth 1 -maxdepth 1 ! -name quarantine.meta ! \( -name .hold -type f \) ! \( -name '.aged-manifest.?*' -type f \) -printf '%f\0' -quit || true
    if [[ "$extra_found" == true ]]; then
      printf '%s' "$extra"
      exit 2
    fi
    if [[ -L "$sess_meta" || ( -e "$sess_meta" && ! -f "$sess_meta" ) ]]; then
      printf '%s' "quarantine.meta"
      exit 2
    fi
    if [[ "$rem_found" == true ]]; then
      exit 2
    fi
    exit 3
  )
}

# Remove the pinned quarantine base directory if now empty, only when its
# entry in its physical parent still matches the pinned (st_dev, st_ino).
_rmdir_pinned_quarantine_base() {
  [[ -n "${_QUARANTINE_BASE_FD:-}" && -n "${_QUARANTINE_BASE_PHYS:-}" \
     && "${_QUARANTINE_BASE_ID:-}" =~ ^[0-9]+:[0-9]+$ ]] || return 0
  if command -v python3 >/dev/null 2>&1; then
    python3 -IBS -c "$_QUARANTINE_SESSION_PY" rmdir-base \
      "$_QUARANTINE_BASE_ID" "$_QUARANTINE_BASE_PHYS" \
      7<&- 9>&- 8>&- 2>/dev/null || true
    return 0
  fi
  if [[ "${_QUARANTINE_PROC_FD_OK:-false}" == true \
        && ! -L "$_QUARANTINE_BASE_PHYS" && -d "$_QUARANTINE_BASE_PHYS" \
        && "/proc/self/fd/$_QUARANTINE_BASE_FD" -ef "$_QUARANTINE_BASE_PHYS" ]]; then
    rmdir -- "$_QUARANTINE_BASE_PHYS" 2>/dev/null || true
  fi
}

# Restore files and folders from a quarantine session
restore_quarantine() {
  [[ "$DRY_RUN_EXPLICIT" == true ]] || require_quarantine_lock
  local target="$1" stream_rc=""
  local quarantine_base="$HOME/.cache/linux-cleaner/quarantine"
  refuse_symlinked_quarantine "$quarantine_base" || exit 1

  if [[ ! -d "$quarantine_base" ]]; then
    printf '%b%s%b\n' "$RED" "Error: No quarantine directory exists at '$quarantine_base'." "$NC" >&2
    exit 1
  fi
  if [[ "$target" != "latest" ]]; then
    validate_quarantine_session_name "$target"
  elif [[ ! -r "$quarantine_base" || ! -x "$quarantine_base" ]]; then
    echo "Error: Failed to enumerate quarantine sessions." >&2
    exit 1
  fi

  local base_pin_rc=0
  _pin_quarantine_base "$quarantine_base" || base_pin_rc=$?
  if [[ "$base_pin_rc" -eq 2 ]]; then
    printf '%b%s%b\n' "$RED" "Error: Refusing symlinked quarantine directory '$quarantine_base'." "$NC" >&2
    exit 1
  elif [[ "$base_pin_rc" -ne 0 ]]; then
    if [[ "$target" == "latest" ]]; then
      echo "Error: Failed to enumerate quarantine sessions." >&2
    else
      printf '%b%s%b\n' "$RED" "Error: Quarantine session directory '$quarantine_base/$target' does not exist." "$NC" >&2
    fi
    exit 1
  fi
  if [[ "$DRY_RUN_EXPLICIT" != true && "${_QUARANTINE_PROC_FD_OK:-false}" != true ]]; then
    printf '%b%s%b\n' "$RED" "Error: Restoring quarantine sessions requires /proc/self/fd (mount /proc)." "$NC" >&2
    _unpin_quarantine_session
    exit 1
  fi

  local session_name="" restore_dir=""
  if [[ "$target" == "latest" ]]; then
    local -a restore_sessions=()
    if ! collect_quarantine_sessions restore_sessions "$_QUARANTINE_BASE_PHYS" --newest-first; then
      echo "Error: Failed to enumerate quarantine sessions." >&2
      _unpin_quarantine_session
      exit 1
    fi
    if [[ ${#restore_sessions[@]} -eq 0 ]]; then
      printf '%b%s%b\n' "$RED" "Error: No quarantined sessions found in '$quarantine_base'." "$NC" >&2
      _unpin_quarantine_session
      exit 1
    fi
    session_name="${restore_sessions[0]##*/}"
  else
    session_name="$target"
    local probe_sess="$_QUARANTINE_BASE_PHYS/$session_name"
    [[ "${_QUARANTINE_PROC_FD_OK:-false}" == true ]] && probe_sess="/proc/self/fd/$_QUARANTINE_BASE_FD/$session_name"
    if [[ -L "$probe_sess" || ! -d "$probe_sess" ]]; then
      printf '%b%s%b\n' "$RED" "Error: Quarantine session directory '$quarantine_base/$session_name' does not exist." "$NC" >&2
      _unpin_quarantine_session
      exit 1
    fi
  fi

  local sess_pin_rc=0
  _pin_quarantine_session "$session_name" || sess_pin_rc=$?
  if [[ "$sess_pin_rc" -eq 2 ]]; then
    printf '%b%s%b\n' "$RED" "Error: Refusing symlinked quarantine session '$quarantine_base/$session_name'." "$NC" >&2
    _unpin_quarantine_session
    exit 1
  elif [[ "$sess_pin_rc" -ne 0 ]]; then
    printf '%b%s%b\n' "$RED" "Error: Quarantine session directory '$quarantine_base/$session_name' does not exist." "$NC" >&2
    _unpin_quarantine_session
    exit 1
  fi
  restore_dir="$_QUARANTINE_SESSION_PATH"

  # A kept session must keep its retention age (older-than reads this mtime).
  local session_mtime=""
  session_mtime=$(LC_ALL=C stat -c %Y -- - <&"$_QUARANTINE_SESSION_FD" 2>/dev/null) || session_mtime=""

  local meta_file="$restore_dir/quarantine.meta"
  local pinned_meta="$meta_file"
  [[ "${_QUARANTINE_PROC_FD_OK:-false}" == true ]] && pinned_meta="/proc/self/fd/$_QUARANTINE_SESSION_FD/quarantine.meta"
  if [[ -L "$pinned_meta" ]]; then
    echo "${RED}Error: Refusing symlinked metadata file 'quarantine.meta' in '$restore_dir'.${NC}" >&2
    _unpin_quarantine_session
    exit 1
  fi
  if [[ -e "$pinned_meta" && ! -f "$pinned_meta" ]]; then
    echo "${RED}Error: Metadata file 'quarantine.meta' in '$restore_dir' is not a regular file.${NC}" >&2
    _unpin_quarantine_session
    exit 1
  fi
  if [[ ! -f "$pinned_meta" ]]; then
    echo "${RED}Error: Metadata file 'quarantine.meta' not found in '$restore_dir'.${NC}" >&2
    _unpin_quarantine_session
    exit 1
  fi
  if [[ ! -r "$pinned_meta" ]]; then
    echo "${RED}Error: Metadata file 'quarantine.meta' in '$restore_dir' is not readable.${NC}" >&2
    _unpin_quarantine_session
    exit 1
  fi

  local held_probe="$restore_dir"
  [[ "${_QUARANTINE_PROC_FD_OK:-false}" == true ]] && held_probe="/proc/self/fd/$_QUARANTINE_SESSION_FD"
  if [[ "$DRY_RUN_EXPLICIT" == true && "$JSON_OUTPUT" != true ]]; then
    local mdate="" held=""
    mdate=$({ stat -c '%y' -- - <&"$_QUARANTINE_SESSION_FD" 2>/dev/null || true; } | cut -d'.' -f1)
    session_is_held "$held_probe" && held="  held"
    echo "${BOLD}${BLUE}=== Restoring from Quarantine Session: ${session_name}  date=${mdate:-?}${held} ===${NC}"
  elif [[ "$DRY_RUN_EXPLICIT" != true ]]; then
    echo "${BOLD}${BLUE}=== Restoring from Quarantine Session: ${session_name} ===${NC}"
  fi
  
  # Pending rows append IDENTITY and, on a failed move, the manual marker.
  # Format: TYPE|RELATIVE_PATH|ORIGINAL_PATH|USE_SUDO|UID|GID
  local type rel_path original_path use_sudo uid gid meta_line trimmed_line=""
  local RESTORE_RECORD_ERROR="" RESTORE_SRC_CONFLICT="" RESTORE_ANCESTOR_CONFLICT=""
  local pending_status root access identity durable=false reconcile_key=""
  local -a records=()
  local -A pending_collisions=() pending_aged_claimed_rel=() pending_aged_claimed_orig=()
  local pending_aged_retired_any=false
  read_quarantine_metadata "$meta_file" records || return 1
  index_pending_collisions records || return 1
  index_pending_claims records || return 1
  if metadata_has_pending records; then durable=true; fi
  local overall_success=true
  local matched_any=false
  local cnt_would_restore=0 cnt_already_restored=0 cnt_missing=0
  local cnt_unknown_type=0 cnt_conflict=0 cnt_invalid_record=0
  local cnt_would_backup_and_restore=0 cnt_requires_root=0
  local -a json_rec_types=() json_rec_origs=() json_rec_rels=() json_rec_sudos=() json_rec_statuses=()
  # Only resolved records enter reconciliation. An absent pending payload
  # still needs its mapping, including when a sibling restores successfully.
  local -A restored=()
  for meta_line in "${records[@]}"; do
    trim_to trimmed_line "$meta_line"
    [[ -z "$trimmed_line" || "$trimmed_line" == \#* ]] && continue
    IFS='|' read -r type rel_path original_path use_sudo uid gid identity <<< "$meta_line" || return 1
    trim_to type "$type"

    # Whitespace in the recorded original path is part of the filename.
    restore_selector_matches "$original_path" || continue
    matched_any=true

    trim_to rel_path "$rel_path"
    trim_to use_sudo "$use_sudo"
    trim_to uid "${uid:-}"
    trim_to gid "${gid:-}"

    if ! validate_restore_record "$rel_path" "$original_path" "$use_sudo" "$uid" "$gid" "$type" "$meta_line"; then
      if [[ "$type" == pending-full || "$type" == pending-aged ]]; then
        echo "Error: Recovery mapping for '$original_path' needs manual inspection." >&2
      fi
      if [[ "$DRY_RUN_EXPLICIT" == true ]]; then
        if [[ "$JSON_OUTPUT" == true ]]; then
          local rec_sudo="null"
          [[ "$use_sudo" == "true" || "$use_sudo" == "false" ]] && rec_sudo="$use_sudo"
          cnt_invalid_record=$((cnt_invalid_record + 1))
          json_rec_types+=("$type")
          json_rec_origs+=("$original_path")
          json_rec_rels+=("$rel_path")
          json_rec_sudos+=("$rec_sudo")
          json_rec_statuses+=("invalid_record")
        else
          printf 'invalid record  %s\n' "$original_path"
        fi
      else
        echo "${RED}Error: Refusing malformed quarantine.meta record for '$original_path' (${RESTORE_RECORD_ERROR}). Skipping.${NC}" >&2
        overall_success=false
        log_restore_outcome "$restore_dir" "$original_path" failed
      fi
      continue
    fi
    
    if [[ -z "$uid" || -z "$gid" ]]; then
      if [[ "$use_sudo" = true ]]; then
        uid=0
        gid=0
      else
        uid=$(id -u)
        gid=$(id -g)
      fi
    fi
    
    local src_path="$restore_dir/$rel_path"
    # Strip trailing / and /. so a symlinked payload cannot hide behind a
    # trailing slash in lstat probes or find.
    while [[ "$src_path" == */ || "$src_path" == */. ]]; do
      src_path="${src_path%/}"
      src_path="${src_path%/.}"
    done
    root=${rel_path%%/*}
    pending_status=""
    if [[ "$type" == pending-full || "$type" == pending-aged || ( -n "$root" && -n "${pending_collisions[$root]+set}" ) ]]; then
      pending_status=conflict
      access=false
      local pending_aged_manifest=false has_active_claim=false
      if [[ "$type" == pending-aged && "$rel_path" != .pending-claim.* ]] \
         && { [[ -n "${pending_aged_claimed_rel[$rel_path]+set}" || -n "${pending_aged_claimed_orig[$original_path]+set}" ]]; }; then
        has_active_claim=true
      fi
      if [[ "$type" == pending-aged && "$has_active_claim" != true && -z "${pending_collisions[$root]+set}" ]] \
         && _pending_aged_has_manifest "$identity"; then
        pending_aged_manifest=true
      fi
      if [[ "$has_active_claim" != true && -z "${pending_collisions[$root]+set}" ]]; then
        if [[ "$DRY_RUN_EXPLICIT" != true && "$use_sudo" == true ]] && ensure_sudo; then access=true; fi
        if [[ "$DRY_RUN_EXPLICIT" == true || "$pending_aged_manifest" != true ]]; then
          if pending_restore_state "$access" "$restore_dir" "$type" "$rel_path" "$original_path" "$use_sudo" "$identity"; then
            pending_status="would restore"
            if [[ "$use_sudo" == true && "$access" == false && ( "$DRY_RUN_EXPLICIT" != true || "$NO_SUDO" == true ) ]]; then
              pending_status="requires root"
            fi
          fi
        fi
      fi
      if [[ "$DRY_RUN_EXPLICIT" != true ]]; then
        local RESTORE_PENDING_CLAIM_LEFT=""
        local -a RESTORE_PENDING_CREATED_DIRS=()
        local pending_restored=false retired_in_place=false
        if [[ "$pending_aged_manifest" == true && ( "$use_sudo" != true || "$access" == true ) ]]; then
          if _restore_pending_aged_leaves "$access" "$restore_dir" "$meta_file" "$rel_path" "$src_path" "$original_path" "$use_sudo" "$uid" "$gid" "$identity" "$meta_line"; then
            pending_restored=true
            retired_in_place=true
            pending_aged_retired_any=true
          fi
        elif [[ "$pending_status" == "would restore" ]] \
             && _restore_pending_payload "$access" "$restore_dir" "$meta_file" "$type" "$rel_path" "$src_path" "$original_path" "$use_sudo" "$uid" "$gid" "$identity"; then
          chown_unshared_tree "$access" "$uid:$gid" "$original_path" 2>/dev/null || true
          if [[ ( "$access" == true || "$EUID" -eq 0 ) && ${#RESTORE_PENDING_CREATED_DIRS[@]} -gt 0 ]]; then
            chown_created_dirs_deepest_first "$access" "$uid:$gid" "${RESTORE_PENDING_CREATED_DIRS[@]}"
          fi
          pending_restored=true
        fi
        if [[ -n "$RESTORE_PENDING_CLAIM_LEFT" ]]; then
          reconcile_key="rec:$RESTORE_PENDING_CLAIM_LEFT"
          restored["$reconcile_key"]=$(( ${restored[$reconcile_key]:-0} + 1 ))
        fi
        if [[ "$pending_restored" == true ]]; then
          if [[ "$retired_in_place" != true ]]; then
            reconcile_key="rec:$meta_line"
            restored["$reconcile_key"]=$(( ${restored[$reconcile_key]:-0} + 1 ))
          fi
          log_restore_outcome "$restore_dir" "$original_path" success
        else
          echo "Error: Recovery mapping for '$original_path' needs manual inspection. Keeping the record." >&2
          overall_success=false
          log_restore_outcome "$restore_dir" "$original_path" conflict
        fi
        continue
      fi
    fi
    if [[ "$DRY_RUN_EXPLICIT" == true ]]; then
      # Preview probes never elevate privileges or enter the mutating restore path.
      local preview_status="would restore" preview_file preview_dest preview_parent
      local clean_prev_orig
      strip_trailing_slashes_to clean_prev_orig "$original_path"
      if [[ -n "$pending_status" ]]; then
        preview_status="$pending_status"
        if [[ "$preview_status" == conflict && "$JSON_OUTPUT" != true ]]; then
          echo "Warning: Recovery mapping for '$original_path' needs manual inspection." >&2
        fi
      elif [[ "$type" == aged-restored ]]; then
        # The real restore fails a checkpoint whose staging it cannot retire.
        preview_status="already restored"
        if restore_source_conflict false "$restore_dir" "$src_path" false \
           || aged_staging_unretirable "$src_path"; then
          preview_status="conflict"
        fi
      elif [[ "$type" != aged ]] && restore_source_conflict false "$restore_dir" "$src_path" false; then
        preview_status="conflict"
      elif [[ "$type" == aged ]] && restore_source_conflict false "$restore_dir" "$src_path" true; then
        preview_status="conflict"
      elif [[ ! -e "$src_path" ]] || aged_payload_unusable "$type" "$src_path"; then
        if [[ "$type" == full ]] && path_present false "$clean_prev_orig"; then
          # A symlinked destination or ancestor points elsewhere: not this record's restore.
          if [[ -L "$clean_prev_orig" ]] || restore_ancestor_conflict false "$clean_prev_orig"; then
            preview_status="conflict"
          else
            preview_status="already restored"
          fi
        else
          preview_status="missing"
        fi
      elif [[ "$type" != full && "$type" != aged ]]; then
        # The real restore skips this record as failed.
        preview_status="unknown type"
      elif [[ "$NO_SUDO" == true && "$use_sudo" == true ]]; then
        # Real --restore --no-sudo refuses privileged records before probing destinations.
        preview_status="requires root"
      elif [[ "$type" == full && "$use_sudo" == true ]] && ! check_payload_hard_links false "$src_path" 2>/dev/null; then
        preview_status="conflict"
      elif restore_ancestor_conflict false "$clean_prev_orig"; then
        preview_status="conflict"
      elif [[ "$type" == full ]]; then
        if path_present false "$clean_prev_orig"; then
          if [[ "$BACKUP_CONFLICTS" == true && ! -L "$clean_prev_orig" && -n "$clean_prev_orig" && "$clean_prev_orig" != "/" ]]; then
            preview_status="would backup and restore"
          else
            preview_status="conflict"
          fi
        fi
      elif [[ "$type" == aged ]]; then
        local preview_hard_conflict=false preview_backup_conflict=false preview_links
        if [[ -L "$clean_prev_orig" ]]; then
          preview_hard_conflict=true
        elif [[ -e "$clean_prev_orig" && ! -d "$clean_prev_orig" ]]; then
          if [[ "$BACKUP_CONFLICTS" == true && -n "$clean_prev_orig" && "$clean_prev_orig" != "/" ]]; then
            preview_backup_conflict=true
          else
            preview_hard_conflict=true
          fi
        fi
        if [[ "$preview_hard_conflict" == true ]]; then
          preview_status="conflict"
        else
          stream_rc=""
          local read_rc=0
          while read_rc=0; IFS= read -r -d '' preview_file || read_rc=$?; (( read_rc == 0 )); do
            if [[ -z "$preview_file" ]]; then
              IFS= read -r -d '' stream_rc || { read_rc=$?; stream_rc=""; }
              break
            fi
            IFS= read -r -d '' preview_links || { read_rc=$?; break; }
            if [[ "$use_sudo" == true && "$preview_links" != 1 ]]; then
              preview_hard_conflict=true
              continue
            fi
            preview_dest="$clean_prev_orig/${preview_file#"$src_path"/}"
            if [[ -L "$preview_dest" ]]; then
              preview_hard_conflict=true
            elif path_present false "$preview_dest"; then
              if [[ "$BACKUP_CONFLICTS" == true ]]; then
                preview_backup_conflict=true
              else
                preview_hard_conflict=true
              fi
            fi
            preview_parent="${preview_dest%/*}"
            while [[ "$preview_parent" != "$clean_prev_orig" && "$preview_parent" != / ]]; do
              if [[ -L "$preview_parent" ]]; then
                preview_hard_conflict=true
              elif [[ -e "$preview_parent" && ! -d "$preview_parent" ]]; then
                if [[ "$BACKUP_CONFLICTS" == true ]]; then
                  preview_backup_conflict=true
                else
                  preview_hard_conflict=true
                fi
              fi
              preview_parent="${preview_parent%/*}"
            done
          done < <(print0_with_status find "$src_path" -mindepth 1 \( -type f -o -type l \) -print0 -printf '%n\0')
          if (( read_rc > 128 )); then
            echo "${RED}Error: Timed out enumerating quarantined files in '$src_path' (TMOUT).${NC}" >&2
            exit 1
          elif [[ "$stream_rc" != 0 ]]; then
            preview_status="missing"
          elif [[ "$preview_hard_conflict" == true ]]; then
            preview_status="conflict"
          elif [[ "$preview_backup_conflict" == true ]]; then
            preview_status="would backup and restore"
          fi
        fi
      fi
      if [[ "$JSON_OUTPUT" == true ]]; then
        local json_status="would_restore"
        case "$preview_status" in
          "would restore")
            json_status="would_restore"
            cnt_would_restore=$((cnt_would_restore + 1))
            ;;
          "would backup and restore")
            json_status="would_backup_and_restore"
            cnt_would_backup_and_restore=$((cnt_would_backup_and_restore + 1))
            ;;
          "requires root")
            json_status="requires_root"
            cnt_requires_root=$((cnt_requires_root + 1))
            ;;
          "already restored")
            json_status="already_restored"
            cnt_already_restored=$((cnt_already_restored + 1))
            ;;
          "missing")
            json_status="missing"
            cnt_missing=$((cnt_missing + 1))
            ;;
          "unknown type")
            json_status="unknown_type"
            cnt_unknown_type=$((cnt_unknown_type + 1))
            ;;
          "conflict")
            json_status="conflict"
            cnt_conflict=$((cnt_conflict + 1))
            ;;
        esac
        json_rec_types+=("$type")
        json_rec_origs+=("$original_path")
        json_rec_rels+=("$rel_path")
        json_rec_sudos+=("$use_sudo")
        json_rec_statuses+=("$json_status")
      else
        printf '%s  %s\n' "$preview_status" "$original_path"
      fi
      continue
    fi
    if [[ "$type" == aged-restored ]]; then
      if ! restore_source_conflict false "$restore_dir" "$src_path" false \
         && retire_aged_staging "$src_path"; then
        reconcile_key="rec:$meta_line"
        restored["$reconcile_key"]=$(( ${restored[$reconcile_key]:-0} + 1 ))
        log_restore_outcome "$restore_dir" "$original_path" success
      else
        echo "${RED}Error: Completed restore staging '$src_path' still contains payload or could not be removed. Keeping its recovery record.${NC}" >&2
        overall_success=false
        log_restore_outcome "$restore_dir" "$original_path" failed
      fi
      continue
    fi
    if { [[ "$type" != aged ]] && restore_source_conflict false "$restore_dir" "$src_path" false; } \
       || { [[ "$type" == aged ]] && restore_source_conflict false "$restore_dir" "$src_path" true; }; then
      echo "${RED}Error: Quarantined source path '$src_path' escapes the session or traverses a symlink ('$RESTORE_SRC_CONFLICT'). Conflict detected, skipping.${NC}" >&2
      overall_success=false
      log_restore_outcome "$restore_dir" "$original_path" conflict
      continue
    fi
    if [[ ! -e "$src_path" ]] || aged_payload_unusable "$type" "$src_path"; then
      # A whole-target payload that is gone while its original path is back was
      # restored by an interrupted earlier run. An aged target's directory always
      # survives quarantine, so its presence proves nothing there.
      if [[ "$type" == "full" ]]; then
        local already_restored=false probe_sudo=false clean_missing_orig=""
        strip_trailing_slashes_to clean_missing_orig "$original_path"
        if path_present false "$clean_missing_orig"; then
          already_restored=true
        elif [[ "$use_sudo" = true ]]; then
          if ! ensure_sudo; then
            echo "${RED}Error: sudo authentication failed; '$original_path' was not restored.${NC}" >&2
            overall_success=false
            log_restore_outcome "$restore_dir" "$original_path" failed
            continue
          fi
          if path_present true "$clean_missing_orig"; then
            already_restored=true
            probe_sudo=true
          fi
        fi
        if [[ "$already_restored" == true ]]; then
          # A symlinked destination or ancestor points elsewhere: keep the record.
          if with_sudo "$probe_sudo" test -L "$clean_missing_orig" \
             || restore_ancestor_conflict "$probe_sudo" "$clean_missing_orig"; then
            echo "${RED}Error: Restore destination '$original_path' is a symlink or lies below a symlinked or non-directory ancestor, so it was not restored from this session. Conflict detected, skipping.${NC}" >&2
            overall_success=false
            log_restore_outcome "$restore_dir" "$original_path" conflict
            continue
          fi
          echo "Note: '$original_path' is already restored; dropping its stale record."
          reconcile_key="rec:$meta_line"
          restored["$reconcile_key"]=$(( ${restored[$reconcile_key]:-0} + 1 ))
          log_restore_outcome "$restore_dir" "$original_path" success
          continue
        fi
      fi
      echo "${YELLOW}Warning: Quarantined source path '$src_path' not found. Skipping.${NC}"
      overall_success=false
      log_restore_outcome "$restore_dir" "$original_path" missing
      continue
    fi
    
    printf 'Restoring %s%s%s...\n' "$YELLOW" "$original_path" "$NC"
    
    local success=true had_conflict=false move_conflict=false move_rc=0
    # Authenticate before the first privileged probe, so sudo never prompts
    # without the tool's explanation. A failed authentication fails this record
    # only: exiting here would skip the metadata reconciliation below.
    if [[ "$use_sudo" = true ]] && ! ensure_sudo; then
      echo "${RED}Error: sudo authentication failed; '$original_path' was not restored.${NC}" >&2
      overall_success=false
      log_restore_outcome "$restore_dir" "$original_path" failed
      continue
    fi
    # Re-verify payload confinement as root before any privileged step on the record.
    if restore_source_conflict "$use_sudo" "$restore_dir" "$src_path" false \
       || { [[ "$type" == "aged" ]] && ! path_is_real_dir "$use_sudo" "$src_path"; }; then
      echo "${RED}Error: Quarantined source path '$src_path' escapes the session or traverses a symlink ('${RESTORE_SRC_CONFLICT:-$src_path}'). Conflict detected, skipping.${NC}" >&2
      overall_success=false
      log_restore_outcome "$restore_dir" "$original_path" conflict
      continue
    fi
    if [[ "$type" == "full" ]]; then
      local full_backup="" RESTORE_BACKUP_PATH="" clean_full_orig=""
      # Check legacy and newly linked payloads before backing up a full target.
      if [[ "$use_sudo" == true ]] && ! check_payload_hard_links true "$src_path"; then
        overall_success=false
        log_restore_outcome "$restore_dir" "$original_path" conflict
        continue
      fi
      # "file/" hides an existing file from test -e. Probe and move the same spelling.
      strip_trailing_slashes_to clean_full_orig "$original_path"
      if restore_ancestor_conflict "$use_sudo" "$clean_full_orig"; then
        echo "${RED}Error: Restore destination ancestor '$RESTORE_ANCESTOR_CONFLICT' for '$original_path' is a symlink or not a directory. Conflict detected, skipping.${NC}" >&2
        overall_success=false
        log_restore_outcome "$restore_dir" "$original_path" conflict
        continue
      fi
      if path_present "$use_sudo" "$clean_full_orig"; then
        if [[ "$BACKUP_CONFLICTS" != true ]]; then
          echo "${RED}Error: Restore destination '$original_path' already exists. Conflict detected, skipping.${NC}" >&2
          overall_success=false
          log_restore_outcome "$restore_dir" "$original_path" conflict
          continue
        fi
        if with_sudo "$use_sudo" test -L "$clean_full_orig"; then
          echo "${RED}Error: Restore destination '$original_path' is a symlink. Conflict detected, skipping.${NC}" >&2
          overall_success=false
          log_restore_outcome "$restore_dir" "$original_path" conflict
          continue
        fi
        if ! move_has_room "$src_path" "$use_sudo" "$(dirname "$clean_full_orig")" "$use_sudo" ""; then
          echo "${RED}Error: Not enough free space to restore '$original_path' (needs $(format_bytes "$MOVE_NEED_BYTES"), $(format_bytes "$MOVE_AVAIL_BYTES") free); kept in quarantine.${NC}" >&2
          overall_success=false
          log_restore_outcome "$restore_dir" "$original_path" failed
          continue
        fi
        local backup_rc=0
        _backup_restore_conflict "$use_sudo" "$clean_full_orig" "$session_name" || backup_rc=$?
        if [[ "$backup_rc" -ne 0 ]]; then
          overall_success=false
          if [[ "$backup_rc" -eq 2 ]]; then
            log_restore_outcome "$restore_dir" "$original_path" conflict
          else
            log_restore_outcome "$restore_dir" "$original_path" failed
          fi
          continue
        fi
        full_backup="$RESTORE_BACKUP_PATH"
      fi

      # A failed mkdir must reach the reconciliation below, not abort under set -e.
      # Create missing parent components one by one without mkdir -p so a swapped
      # symlinked ancestor cannot redirect directory creation.
      local full_parent="" full_mkdir_rc=0 RESTORE_MKDIR_CREATED=false
      local -a RESTORE_MKDIR_CREATED_DIRS=()
      full_parent="${clean_full_orig%/*}"
      [[ -n "$full_parent" ]] || full_parent="/"
      _restore_mkdir_components "$use_sudo" "$full_parent" || full_mkdir_rc=$?
      if [[ "$full_mkdir_rc" -ne 0 ]]; then
        success=false
        if [[ "$full_mkdir_rc" -eq 2 ]]; then
          echo "${RED}Error: Restore destination ancestor '$RESTORE_ANCESTOR_CONFLICT' for '$original_path' is a symlink or not a directory. Conflict detected, skipping.${NC}" >&2
          had_conflict=true
        fi
      else
        if ! move_has_room "$src_path" "$use_sudo" "$full_parent" "$use_sudo" ""; then
          echo "${RED}Error: Not enough free space to restore '$original_path' (needs $(format_bytes "$MOVE_NEED_BYTES"), $(format_bytes "$MOVE_AVAIL_BYTES") free); kept in quarantine.${NC}" >&2
          success=false
        elif restore_source_conflict "$use_sudo" "$restore_dir" "$src_path" false; then
          echo "${RED}Error: Quarantined source path '$src_path' escapes the session or traverses a symlink ('$RESTORE_SRC_CONFLICT'). Conflict detected, skipping.${NC}" >&2
          success=false
          had_conflict=true
        elif ! check_tree_mounts "$use_sudo" "$src_path" >&2; then
          success=false
        elif restore_ancestor_conflict "$use_sudo" "$clean_full_orig" \
             || with_sudo "$use_sudo" test -L "$clean_full_orig"; then
          echo "${RED}Error: Restore destination path '$original_path' or an ancestor ('${RESTORE_ANCESTOR_CONFLICT:-$original_path}') is a symlink or not a directory. Conflict detected, skipping.${NC}" >&2
          success=false
          had_conflict=true
        elif _restore_move_noreplace "$use_sudo" "$src_path" "$clean_full_orig" payload; then
          # Re-check ancestors after the move so a user-owned parent swapped for
          # a symlink mid-restore cannot redirect chown outside the destination.
          if ! restore_ancestor_conflict "$use_sudo" "$clean_full_orig" \
             && ! with_sudo "$use_sudo" test -L "$clean_full_orig"; then
            chown_unshared_tree "$use_sudo" "$uid:$gid" "$clean_full_orig" 2>/dev/null || true
            if [[ ( "$use_sudo" == true || "$EUID" -eq 0 ) && ${#RESTORE_MKDIR_CREATED_DIRS[@]} -gt 0 ]]; then
              chown_created_dirs_deepest_first "$use_sudo" "$uid:$gid" "${RESTORE_MKDIR_CREATED_DIRS[@]}"
            fi
          fi
        else
          move_rc=$?
          success=false
          # A cross-filesystem mv that fails mid-copy leaves a partial tree at
          # the destination while the quarantined source is still intact; drop
          # it only when every copied entry is proved redundant (matching type,
          # symlink target, and exact bytes in the source) so the pre-restore
          # backup can roll back and a retry will not hit a conflict.
          if [[ "$move_rc" -eq 3 && -n "$clean_full_orig" && "$clean_full_orig" != "/" ]] \
             && path_present "$use_sudo" "$src_path" \
             && path_present "$use_sudo" "$clean_full_orig"; then
            if ! _restore_cleanup_path_safe "$use_sudo" "$clean_full_orig"; then
              echo "${YELLOW}Warning: skipping cleanup of partial restore copy '$clean_full_orig': destination or an ancestor is a symlink or not a directory; keeping data.${NC}" >&2
            elif ! partial_copy_still_in_source "$use_sudo" "$clean_full_orig" "$src_path"; then
              echo "${YELLOW}Warning: kept partial restore copy '$clean_full_orig': could not verify every entry matches '$src_path'.${NC}" >&2
            elif prepare_tree_removal "$use_sudo" "$clean_full_orig"; then
              if [[ "$use_sudo" == true ]] && ! _restore_cleanup_path_safe true "$clean_full_orig"; then
                echo "${YELLOW}Warning: skipping cleanup of partial restore copy '$clean_full_orig': destination or an ancestor is a symlink or not a directory; keeping data.${NC}" >&2
              elif ! with_sudo "$use_sudo" rm -rf --one-file-system -- "$clean_full_orig"; then
                echo "${YELLOW}Warning: could not remove partial restore copy '$clean_full_orig'.${NC}" >&2
              fi
            fi
          fi
        fi
      fi
      if [[ "$success" == false && -n "$full_backup" ]]; then
        if ! _restore_cleanup_path_safe "$use_sudo" "$clean_full_orig" \
           || with_sudo "$use_sudo" test -L "$full_backup"; then
          echo "${YELLOW}Warning: skipping rollback of '$full_backup' to '$clean_full_orig': destination or an ancestor is a symlink or not a directory; keeping data.${NC}" >&2
        elif ! path_present "$use_sudo" "$clean_full_orig"; then
          _restore_rollback_move "$use_sudo" "$full_backup" "$clean_full_orig"
        fi
      fi
      # A failed attempt removes the empty parents it created so a retry
      # recreates them and transfers their ownership after the payload.
      if [[ "$success" == false && ${#RESTORE_MKDIR_CREATED_DIRS[@]} -gt 0 ]]; then
        _prune_pending_leaf_dirs "$use_sudo" RESTORE_MKDIR_CREATED_DIRS
      fi
    elif [[ "$type" == "aged" ]]; then
      local clean_aged_orig="" aged_root_backup="" RESTORE_BACKUP_PATH=""
      strip_trailing_slashes_to clean_aged_orig "$original_path"
      if restore_ancestor_conflict "$use_sudo" "$clean_aged_orig"; then
        echo "${RED}Error: Restore destination ancestor '$RESTORE_ANCESTOR_CONFLICT' for '$original_path' is a symlink or not a directory. Conflict detected, skipping.${NC}" >&2
        overall_success=false
        log_restore_outcome "$restore_dir" "$original_path" conflict
        continue
      fi
      if with_sudo "$use_sudo" test -L "$clean_aged_orig"; then
        echo "${RED}Error: Restore destination '$original_path' is a symlink. Conflict detected, skipping.${NC}" >&2
        overall_success=false
        log_restore_outcome "$restore_dir" "$original_path" conflict
        continue
      elif with_sudo "$use_sudo" test -e "$clean_aged_orig" && ! with_sudo "$use_sudo" test -d "$clean_aged_orig"; then
        if [[ "$BACKUP_CONFLICTS" != true ]]; then
          echo "${RED}Error: Restore destination '$original_path' exists and is not a directory. Conflict detected, skipping.${NC}" >&2
          overall_success=false
          log_restore_outcome "$restore_dir" "$original_path" conflict
          continue
        fi
        if ! move_has_room "$src_path" "$use_sudo" "$(dirname "$clean_aged_orig")" "$use_sudo" ""; then
          echo "${RED}Error: Not enough free space to restore '$original_path' (needs $(format_bytes "$MOVE_NEED_BYTES"), $(format_bytes "$MOVE_AVAIL_BYTES") free); kept in quarantine.${NC}" >&2
          overall_success=false
          log_restore_outcome "$restore_dir" "$original_path" failed
          continue
        fi
        local root_backup_rc=0
        _backup_restore_conflict "$use_sudo" "$clean_aged_orig" "$session_name" || root_backup_rc=$?
        if [[ "$root_backup_rc" -ne 0 ]]; then
          overall_success=false
          if [[ "$root_backup_rc" -eq 2 ]]; then
            log_restore_outcome "$restore_dir" "$original_path" conflict
          else
            log_restore_outcome "$restore_dir" "$original_path" failed
          fi
          continue
        fi
        aged_root_backup="$RESTORE_BACKUP_PATH"
      fi
      local RESTORE_MKDIR_CREATED=false aged_root_mkdir_rc=0 aged_restored_any=false
      local -a RESTORE_MKDIR_CREATED_DIRS=() aged_new_dirs=()
      _restore_mkdir_components "$use_sudo" "$clean_aged_orig" || aged_root_mkdir_rc=$?
      if [[ "$aged_root_mkdir_rc" -ne 0 ]]; then
        success=false
        if [[ "$aged_root_mkdir_rc" -eq 2 ]]; then
          echo "${RED}Error: Restore destination path '$clean_aged_orig' or an ancestor ('$RESTORE_ANCESTOR_CONFLICT') is a symlink or not a directory. Conflict detected, skipping.${NC}" >&2
          had_conflict=true
        fi
        if [[ -n "$aged_root_backup" ]]; then
          if ! _restore_cleanup_path_safe "$use_sudo" "$clean_aged_orig" \
             || with_sudo "$use_sudo" test -L "$aged_root_backup"; then
            echo "${YELLOW}Warning: skipping rollback of '$aged_root_backup' to '$clean_aged_orig': destination or an ancestor is a symlink or not a directory; keeping data.${NC}" >&2
          elif ! path_present "$use_sudo" "$clean_aged_orig"; then
            _restore_rollback_move "$use_sudo" "$aged_root_backup" "$clean_aged_orig"
          fi
        fi
      else
        if [[ ${#RESTORE_MKDIR_CREATED_DIRS[@]} -gt 0 ]]; then
          aged_new_dirs+=("${RESTORE_MKDIR_CREATED_DIRS[@]}")
        elif [[ "$RESTORE_MKDIR_CREATED" == true ]]; then
          aged_new_dirs+=("$clean_aged_orig")
        fi
        if ! move_has_room "$src_path" "$use_sudo" "$clean_aged_orig" "$use_sudo" ""; then
          echo "${RED}Error: Not enough free space to restore '$original_path' (needs $(format_bytes "$MOVE_NEED_BYTES"), $(format_bytes "$MOVE_AVAIL_BYTES") free); kept in quarantine.${NC}" >&2
          success=false
          if [[ -n "$aged_root_backup" ]]; then
            if ! _restore_cleanup_path_safe "$use_sudo" "$clean_aged_orig" \
               || with_sudo "$use_sudo" test -L "$aged_root_backup"; then
              echo "${YELLOW}Warning: skipping rollback of '$aged_root_backup' to '$clean_aged_orig': destination or an ancestor is a symlink or not a directory; keeping data.${NC}" >&2
            elif with_sudo "$use_sudo" rmdir -- "$clean_aged_orig" 2>/dev/null; then
              if [[ "$use_sudo" == true ]] \
                 && { ! _restore_cleanup_path_safe true "$clean_aged_orig" || with_sudo true test -L "$aged_root_backup"; }; then
                echo "${YELLOW}Warning: skipping rollback of '$aged_root_backup' to '$clean_aged_orig': destination or an ancestor is a symlink or not a directory; keeping data.${NC}" >&2
              else
                _restore_rollback_move "$use_sudo" "$aged_root_backup" "$clean_aged_orig"
              fi
            fi
          fi
          if [[ ${#aged_new_dirs[@]} -gt 0 ]]; then
            _prune_pending_leaf_dirs "$use_sudo" aged_new_dirs
          fi
        else
          stream_rc=""
          local read_rc=0
          local RESTORE_PREP_CONFLICT=""
          local -a AGED_PREP_CREATED=()
          while read_rc=0; IFS= read -r -d '' file || read_rc=$?; (( read_rc == 0 )); do
            if [[ -z "$file" ]]; then
              IFS= read -r -d '' stream_rc || { read_rc=$?; stream_rc=""; }
              break
            fi
            local file_rel="${file#"$src_path"/}"
            local dest_file="$clean_aged_orig/$file_rel"
            local leaf_backup="" dir_backup="" dir_backup_target="" dir_backup_rc=0 leaf_backup_rc=0
            if [[ "$use_sudo" == true ]]; then
              # Steady state: 1 root call checks source confinement, destination
              # ancestors, intermediate dirs (creating missing ones without -p),
              # and leaf state; 1 no-replace payload move; 1 root call re-checks ancestors + chown -h.
              local prep_rc=0 prep_tries=0 prep_ready=false dir_mkdir_rc=0
              while (( prep_tries < 3 )); do
                prep_tries=$((prep_tries + 1))
                prep_rc=0
                _aged_restore_prepare_privileged "$restore_dir" "$src_path" "$file" "$clean_aged_orig" "$file_rel" "$dest_file" || prep_rc=$?
                [[ ${#AGED_PREP_CREATED[@]} -gt 0 ]] && aged_new_dirs+=("${AGED_PREP_CREATED[@]}")
                case "$prep_rc" in
                  0)
                    prep_ready=true
                    break
                    ;;
                  10)
                    echo "${RED}Error: Quarantined source path '$file' escapes the session or traverses a symlink ('${RESTORE_PREP_CONFLICT:-$file}'). Conflict detected, skipping '$dest_file'.${NC}" >&2
                    had_conflict=true
                    break
                    ;;
                  11)
                    echo "${RED}Error: Restore destination path '$dest_file' or an ancestor ('${RESTORE_PREP_CONFLICT:-$dest_file}') is a symlink or not a directory. Conflict detected, skipping.${NC}" >&2
                    had_conflict=true
                    break
                    ;;
                  12)
                    echo "${RED}Error: Restore destination path '${RESTORE_PREP_CONFLICT:-$dest_file}' is a symlink. Conflict detected, skipping '$dest_file'.${NC}" >&2
                    had_conflict=true
                    break
                    ;;
                  13)
                    if [[ "$BACKUP_CONFLICTS" == true && -z "$dir_backup" && -n "$RESTORE_PREP_CONFLICT" ]]; then
                      dir_backup_rc=0
                      _backup_restore_conflict true "$RESTORE_PREP_CONFLICT" "$session_name" || dir_backup_rc=$?
                      if [[ "$dir_backup_rc" -ne 0 ]]; then
                        [[ "$dir_backup_rc" -eq 2 ]] && had_conflict=true
                        break
                      fi
                      dir_backup="$RESTORE_BACKUP_PATH"
                      dir_backup_target="$RESTORE_PREP_CONFLICT"
                      dir_mkdir_rc=0
                      _restore_mkdir_components true "$dir_backup_target" || dir_mkdir_rc=$?
                      if [[ "$dir_mkdir_rc" -ne 0 ]]; then
                        if [[ "$dir_mkdir_rc" -eq 2 ]]; then
                          echo "${RED}Error: Restore destination path '$dir_backup_target' or an ancestor ('$RESTORE_ANCESTOR_CONFLICT') is a symlink or not a directory. Conflict detected, skipping '$dest_file'.${NC}" >&2
                          had_conflict=true
                        fi
                        break
                      fi
                      aged_new_dirs+=("$dir_backup_target")
                      continue
                    fi
                    echo "${RED}Error: Restore destination path '${RESTORE_PREP_CONFLICT:-$dest_file}' exists and is not a directory. Conflict detected, skipping '$dest_file'.${NC}" >&2
                    had_conflict=true
                    break
                    ;;
                  14)
                    echo "${RED}Error: Restore destination file '$dest_file' is a symlink. Conflict detected, skipping.${NC}" >&2
                    had_conflict=true
                    break
                    ;;
                  15)
                    if [[ "$BACKUP_CONFLICTS" == true && -z "$leaf_backup" ]]; then
                      leaf_backup_rc=0
                      _backup_restore_conflict true "$dest_file" "$session_name" || leaf_backup_rc=$?
                      if [[ "$leaf_backup_rc" -ne 0 ]]; then
                        [[ "$leaf_backup_rc" -eq 2 ]] && had_conflict=true
                        break
                      fi
                      leaf_backup="$RESTORE_BACKUP_PATH"
                      continue
                    fi
                    echo "${RED}Error: Restore destination file '$dest_file' already exists. Conflict detected, skipping.${NC}" >&2
                    had_conflict=true
                    break
                    ;;
                  17)
                    echo "${RED}Error: Could not verify a single hard link for '$file'. Keeping it in quarantine.${NC}" >&2
                    had_conflict=true
                    break
                    ;;
                  *)
                    break
                    ;;
                esac
              done
              if [[ "$prep_ready" != true ]]; then
                success=false
                _rollback_aged_backups true "$dest_file" "$leaf_backup" "$dir_backup_target" "$dir_backup"
                continue
              fi
              if _restore_move_noreplace true "$file" "$dest_file" payload; then
                aged_restored_any=true
                restore_chown_leaf true "$uid:$gid" "$dest_file"
              else
                move_rc=$?
                success=false
                [[ "$move_rc" -ne 2 ]] || continue
                if [[ "$move_rc" -eq 3 ]] && path_present true "$file" && path_present true "$dest_file"; then
                  local allow_leaf_link=false
                  # A failed cross-fs mv of a symlink leaves a copied leaf link; rm -f never follows it.
                  if with_sudo true test -L "$file"; then
                    allow_leaf_link=true
                  fi
                  if ! _restore_cleanup_path_safe true "$dest_file" "$allow_leaf_link"; then
                    echo "${YELLOW}Warning: skipping cleanup of partial restore copy '$dest_file': destination or an ancestor is a symlink or not a directory; keeping data.${NC}" >&2
                  elif ! partial_copy_still_in_source true "$dest_file" "$file" "$allow_leaf_link"; then
                    echo "${YELLOW}Warning: kept partial restore copy '$dest_file': could not verify every entry matches '$file'.${NC}" >&2
                  elif ! _restore_cleanup_path_safe true "$dest_file" "$allow_leaf_link"; then
                    echo "${YELLOW}Warning: skipping cleanup of partial restore copy '$dest_file': destination or an ancestor is a symlink or not a directory; keeping data.${NC}" >&2
                  elif ! with_sudo true rm -f -- "$dest_file"; then
                    echo "${YELLOW}Warning: could not remove partial restore copy '$dest_file'.${NC}" >&2
                  fi
                fi
                _rollback_aged_backups true "$dest_file" "$leaf_backup" "$dir_backup_target" "$dir_backup"
              fi
            else
              local dest_parent check_dir="$clean_aged_orig" rel_dir part path_conflict=false path_failed=false dir_mkdir_rc=0
              local -a missing_dirs=()
              # Parameter expansion keeps a trailing line feed that $(dirname) would strip.
              dest_parent="${dest_file%/*}"
              if [[ "$dest_parent" != "$clean_aged_orig" ]]; then
                rel_dir="${file_rel%/*}"
                while [[ -n "$rel_dir" ]]; do
                  part="${rel_dir%%/*}"
                  check_dir="$check_dir/$part"
                  if [[ -L "$check_dir" ]]; then
                    echo "${RED}Error: Restore destination path '$check_dir' is a symlink. Conflict detected, skipping '$dest_file'.${NC}" >&2
                    path_conflict=true
                    break
                  elif [[ -d "$check_dir" ]]; then
                    :
                  elif [[ -e "$check_dir" ]]; then
                    if [[ "$BACKUP_CONFLICTS" == true ]]; then
                      dir_backup_rc=0
                      _backup_restore_conflict false "$check_dir" "$session_name" || dir_backup_rc=$?
                      if [[ "$dir_backup_rc" -ne 0 ]]; then
                        if [[ "$dir_backup_rc" -eq 2 ]]; then
                          path_conflict=true
                        else
                          path_failed=true
                        fi
                        break
                      fi
                      dir_backup="$RESTORE_BACKUP_PATH"
                      dir_backup_target="$check_dir"
                      dir_mkdir_rc=0
                      _restore_mkdir_components false "$check_dir" || dir_mkdir_rc=$?
                      if [[ "$dir_mkdir_rc" -ne 0 ]]; then
                        if [[ "$dir_mkdir_rc" -eq 2 ]]; then
                          echo "${RED}Error: Restore destination path '$check_dir' or an ancestor ('$RESTORE_ANCESTOR_CONFLICT') is a symlink or not a directory. Conflict detected, skipping '$dest_file'.${NC}" >&2
                          path_conflict=true
                        else
                          path_failed=true
                        fi
                        break
                      fi
                      aged_new_dirs+=("$check_dir")
                    else
                      echo "${RED}Error: Restore destination path '$check_dir' exists and is not a directory. Conflict detected, skipping '$dest_file'.${NC}" >&2
                      path_conflict=true
                      break
                    fi
                  else
                    missing_dirs+=("$check_dir")
                  fi
                  [[ "$rel_dir" == "$part" ]] && break
                  rel_dir="${rel_dir#*/}"
                done
              fi
              if [[ "$path_conflict" == true || "$path_failed" == true ]]; then
                success=false
                [[ "$path_conflict" == true ]] && had_conflict=true
                _rollback_aged_backups false "$dest_file" "" "$dir_backup_target" "$dir_backup"
                continue
              fi
              local unpriv_mkdir_rc=0
              _restore_mkdir_components false "$dest_parent" || unpriv_mkdir_rc=$?
              if [[ "$unpriv_mkdir_rc" -ne 0 ]]; then
                success=false
                if [[ "$unpriv_mkdir_rc" -eq 2 ]]; then
                  echo "${RED}Error: Restore destination path '$dest_parent' or an ancestor ('$RESTORE_ANCESTOR_CONFLICT') is a symlink or not a directory. Conflict detected, skipping '$dest_file'.${NC}" >&2
                  had_conflict=true
                fi
                _rollback_aged_backups false "$dest_file" "" "$dir_backup_target" "$dir_backup"
                continue
              fi
              [[ ${#missing_dirs[@]} -gt 0 ]] && aged_new_dirs+=("${missing_dirs[@]}")
              if path_present false "$dest_file"; then
                if [[ "$BACKUP_CONFLICTS" != true ]]; then
                  echo "${RED}Error: Restore destination file '$dest_file' already exists. Conflict detected, skipping.${NC}" >&2
                  success=false
                  had_conflict=true
                  _rollback_aged_backups false "$dest_file" "" "$dir_backup_target" "$dir_backup"
                  continue
                fi
                if [[ -L "$dest_file" ]]; then
                  echo "${RED}Error: Restore destination file '$dest_file' is a symlink. Conflict detected, skipping.${NC}" >&2
                  success=false
                  had_conflict=true
                  _rollback_aged_backups false "$dest_file" "" "$dir_backup_target" "$dir_backup"
                  continue
                fi
                leaf_backup_rc=0
                _backup_restore_conflict false "$dest_file" "$session_name" || leaf_backup_rc=$?
                if [[ "$leaf_backup_rc" -ne 0 ]]; then
                  success=false
                  [[ "$leaf_backup_rc" -eq 2 ]] && had_conflict=true
                  _rollback_aged_backups false "$dest_file" "" "$dir_backup_target" "$dir_backup"
                  continue
                fi
                leaf_backup="$RESTORE_BACKUP_PATH"
              fi
              if [[ "$file" != "$src_path/"?* ]] \
                 || restore_source_conflict false "$restore_dir" "$file" true; then
                echo "${RED}Error: Quarantined source path '$file' escapes the session or traverses a symlink ('${RESTORE_SRC_CONFLICT:-$file}'). Conflict detected, skipping '$dest_file'.${NC}" >&2
                success=false
                had_conflict=true
                _rollback_aged_backups false "$dest_file" "$leaf_backup" "$dir_backup_target" "$dir_backup"
                continue
              fi
              if restore_ancestor_conflict false "$dest_file" || [[ -L "$dest_file" ]]; then
                echo "${RED}Error: Restore destination path '$dest_file' or an ancestor is a symlink or not a directory. Conflict detected, skipping.${NC}" >&2
                success=false
                had_conflict=true
                _rollback_aged_backups false "$dest_file" "$leaf_backup" "$dir_backup_target" "$dir_backup"
                continue
              fi
              if _restore_move_noreplace false "$file" "$dest_file" payload; then
                aged_restored_any=true
                restore_chown_leaf false "$uid:$gid" "$dest_file"
              else
                move_rc=$?
                success=false
                [[ "$move_rc" -ne 2 ]] || continue
                if [[ "$move_rc" -eq 3 ]] && path_present false "$file" && path_present false "$dest_file"; then
                  local allow_leaf_link=false
                  if with_sudo false test -L "$file"; then
                    allow_leaf_link=true
                  fi
                  if ! _restore_cleanup_path_safe false "$dest_file" "$allow_leaf_link"; then
                    echo "${YELLOW}Warning: skipping cleanup of partial restore copy '$dest_file': destination or an ancestor is a symlink or not a directory; keeping data.${NC}" >&2
                  elif ! partial_copy_still_in_source false "$dest_file" "$file" "$allow_leaf_link"; then
                    echo "${YELLOW}Warning: kept partial restore copy '$dest_file': could not verify every entry matches '$file'.${NC}" >&2
                  elif ! with_sudo false rm -f -- "$dest_file"; then
                    echo "${YELLOW}Warning: could not remove partial restore copy '$dest_file'.${NC}" >&2
                  fi
                fi
                _rollback_aged_backups false "$dest_file" "$leaf_backup" "$dir_backup_target" "$dir_backup"
              fi
            fi
          done < <(print0_with_status find "$src_path" -mindepth 1 \( -type f -o -type l \) -print0)
          [[ "$read_rc" -le 128 && "$stream_rc" == 0 ]] || success=false
          if [[ "$success" == false && -n "$aged_root_backup" ]]; then
            if ! _restore_cleanup_path_safe "$use_sudo" "$clean_aged_orig" \
               || with_sudo "$use_sudo" test -L "$aged_root_backup"; then
              echo "${YELLOW}Warning: skipping rollback of '$aged_root_backup' to '$clean_aged_orig': destination or an ancestor is a symlink or not a directory; keeping data.${NC}" >&2
            elif [[ "$move_conflict" != true ]]; then
              # An empty directory under the root may be the late arrival on a skipped move.
              if check_tree_mounts "$use_sudo" "$clean_aged_orig" >&2; then
                with_sudo "$use_sudo" find "$clean_aged_orig" -mindepth 1 -depth -type d -empty -delete 2>/dev/null || true
              fi
              if [[ "$use_sudo" == true ]] \
                 && { ! _restore_cleanup_path_safe true "$clean_aged_orig" || with_sudo true test -L "$aged_root_backup"; }; then
                echo "${YELLOW}Warning: skipping rollback of '$aged_root_backup' to '$clean_aged_orig': destination or an ancestor is a symlink or not a directory; keeping data.${NC}" >&2
              elif with_sudo "$use_sudo" rmdir -- "$clean_aged_orig" 2>/dev/null; then
                if [[ "$use_sudo" == true ]] \
                   && { ! _restore_cleanup_path_safe true "$clean_aged_orig" || with_sudo true test -L "$aged_root_backup"; }; then
                  echo "${YELLOW}Warning: skipping rollback of '$aged_root_backup' to '$clean_aged_orig': destination or an ancestor is a symlink or not a directory; keeping data.${NC}" >&2
                else
                  _restore_rollback_move "$use_sudo" "$aged_root_backup" "$clean_aged_orig"
                fi
              fi
            fi
          fi
          if [[ ( "$aged_restored_any" == true || "$success" == true ) && ${#aged_new_dirs[@]} -gt 0 ]]; then
            chown_created_dirs_deepest_first "$use_sudo" "$uid:$gid" "${aged_new_dirs[@]}"
          elif [[ ${#aged_new_dirs[@]} -gt 0 ]]; then
            # Nothing restored: remove the empty parents this attempt created so a
            # retry recreates them and transfers their ownership after the payload.
            _prune_pending_leaf_dirs "$use_sudo" aged_new_dirs
          fi
        fi
      fi
    else
      echo "${RED}Error: Unknown restore type '$type' for '$original_path'. Skipping.${NC}" >&2
      overall_success=false
      log_restore_outcome "$restore_dir" "$original_path" failed
      continue
    fi
    
    local reconcile_line="$meta_line"
    if [[ "$success" == true && "$type" == aged ]]; then
      local -a checkpoint=()
      local checkpoint_record="aged-restored|${meta_line#*|}" checkpoint_updated=false idx
      read_quarantine_metadata "$meta_file" checkpoint || return 1
      metadata_has_pending checkpoint && durable=true
      for idx in "${!checkpoint[@]}"; do
        if [[ "${checkpoint[idx]}" == "$meta_line" ]]; then
          checkpoint[idx]="$checkpoint_record"
          checkpoint_updated=true
          break
        fi
      done
      if write_quarantine_metadata "$meta_file" "$durable" "${checkpoint[@]}"; then
        [[ "$checkpoint_updated" == true ]] && reconcile_line="$checkpoint_record"
        retire_aged_staging "$src_path" || success=false
      else
        success=false
      fi
    fi

    if [[ "$success" = false ]]; then
      echo "${RED}Error: Failed to restore '$original_path'.${NC}" >&2
      overall_success=false
      if [[ "$had_conflict" == true || "$move_conflict" == true ]]; then
        log_restore_outcome "$restore_dir" "$original_path" conflict
      else
        log_restore_outcome "$restore_dir" "$original_path" failed
      fi
    else
      reconcile_key="rec:$reconcile_line"
      restored["$reconcile_key"]=$(( ${restored[$reconcile_key]:-0} + 1 ))
      log_restore_outcome "$restore_dir" "$original_path" success
    fi
  done

  # A selector that matched nothing restored nothing: fail instead of succeeding silently.
  if [[ -n "${RESTORE_ONLY:-}" && "$matched_any" != true ]]; then
    echo "${RED}Error: No quarantined target in this session matches '${RESTORE_ONLY_MODE} ${RESTORE_ONLY}'.${NC}" >&2
    exit 1
  fi

  if [[ "$DRY_RUN_EXPLICIT" == true ]]; then
    local unrecorded_count=0 problem_count=0
    unrecorded_count=$(quarantine_unrecorded_entry_count "$restore_dir") || exit 1
    cleaner_lock_held_by_other || true
    problem_count=$(quarantine_session_problem_count "$restore_dir")
    if [[ "$JSON_OUTPUT" == true ]]; then
      local held_json="false" healthy_json="true" mtime_json="null" has_sel=false sel_mode_val="" rec_idx=0
      session_is_held "$held_probe" && held_json="true"
      (( problem_count == 0 )) || healthy_json="false"
      [[ "$session_mtime" =~ ^[[:digit:]]+$ ]] && mtime_json="$session_mtime"
      if [[ -n "${RESTORE_ONLY:-}" ]]; then
        has_sel=true
        sel_mode_val="$RESTORE_ONLY_MODE"
      fi
      printf '{"session":"%s","session_mtime":%s,"held":%s,"unrecorded_entry_count":%s,"problem_record_count":%s,"healthy":%s,"selector":%s,"selector_mode":%s' \
        "$(json_escape "$session_name")" \
        "$mtime_json" \
        "$held_json" \
        "$unrecorded_count" \
        "$problem_count" \
        "$healthy_json" \
        "$(_json_str_or_null "$has_sel" "${RESTORE_ONLY:-}")" \
        "$(_json_str_or_null "$has_sel" "$sel_mode_val")"
      if [[ "$BACKUP_CONFLICTS" == true ]]; then
        printf ',"backup_conflicts":true'
      fi
      if [[ "$NO_SUDO" == true ]]; then
        printf ',"no_sudo":true'
      fi
      printf ',"records":['
      for rec_idx in "${!json_rec_statuses[@]}"; do
        [[ "$rec_idx" -eq 0 ]] || printf ','
        printf '{"type":"%s","original_path":"%s","relative_path":"%s","use_sudo":%s,"status":"%s"}' \
          "$(json_escape "${json_rec_types[$rec_idx]}")" \
          "$(json_escape "${json_rec_origs[$rec_idx]}")" \
          "$(json_escape "${json_rec_rels[$rec_idx]}")" \
          "${json_rec_sudos[$rec_idx]}" \
          "${json_rec_statuses[$rec_idx]}"
      done
      printf '],"counts":{"would_restore":%d,"already_restored":%d,"missing":%d,"unknown_type":%d,"conflict":%d,"invalid_record":%d' \
        "$cnt_would_restore" "$cnt_already_restored" "$cnt_missing" "$cnt_unknown_type" "$cnt_conflict" "$cnt_invalid_record"
      if [[ "$BACKUP_CONFLICTS" == true ]]; then
        printf ',"would_backup_and_restore":%d' "$cnt_would_backup_and_restore"
      fi
      if [[ "$NO_SUDO" == true ]]; then
        printf ',"requires_root":%d' "$cnt_requires_root"
      fi
      printf '}}\n'
    else
      if (( unrecorded_count > 0 )); then
        printf '%sWarning: %s unrecorded quarantine payload entry(s) in this session; real --restore will keep the session for manual recovery.%s\n' \
          "$YELLOW" "$unrecorded_count" "$NC"
      fi
      if (( problem_count > 0 )); then
        printf '%sWarning: %s problem record(s) in this session; this session is corrupted and cannot be fully restored.%s\n' \
          "$YELLOW" "$problem_count" "$NC"
      fi
      echo "Dry-run: nothing restored."
    fi
    _unpin_quarantine_session
    return 0
  fi

  # Keep metadata aligned with the files still in quarantine. This is required
  # after a partial failure as well as --only: successful sibling restores have
  # already moved out and must not poison a later retry as missing sources.
  local -a retained=()
  if [[ ( "$overall_success" != true || -n "${RESTORE_ONLY:-}" ) && ( ${#restored[@]} -gt 0 || "$pending_aged_retired_any" == true ) ]]; then
    local line reconcile_trimmed="" rec_type="" rec_rel="" rec_orig="" rec_id=""
    local need_meta_rewrite=false
    local -A kept_claim_rel=() kept_claim_orig=()
    read_quarantine_metadata "$meta_file" records || return 1
    metadata_has_pending records && durable=true
    # First identify any .pending-claim.* row whose claim path still exists on disk
    # (or is not marked restored) so neither it nor its parent row is dropped.
    for line in "${records[@]}"; do
      trim_to reconcile_trimmed "$line"
      [[ -z "$reconcile_trimmed" || "$reconcile_trimmed" == \#* ]] && continue
      IFS='|' read -r rec_type rec_rel rec_orig _ _ _ rec_id <<< "$line" || return 1
      trim_to rec_type "${rec_type:-}"
      trim_to rec_rel "${rec_rel:-}"
      if [[ ( "$rec_type" == pending-aged || "$rec_type" == pending-full ) && "$rec_rel" == .pending-claim.* ]]; then
        reconcile_key="rec:$line"
        if (( ${restored[$reconcile_key]:-0} == 0 )) || [[ -e "$restore_dir/$rec_rel" || -L "$restore_dir/$rec_rel" ]]; then
          [[ -n "$rec_orig" ]] && kept_claim_orig["$rec_orig"]=1
          local _kc_sc="" _kc_orig_rel=""
          if _pending_aged_sidecar_name "$rec_rel" "${rec_id:-}" _kc_sc _kc_orig_rel \
             && [[ -n "$_kc_orig_rel" && "$_kc_orig_rel" != "$rec_rel" ]]; then
            kept_claim_rel["$_kc_orig_rel"]=1
          fi
        fi
      fi
    done
    for line in "${records[@]}"; do
      trim_to reconcile_trimmed "$line"
      [[ -z "$reconcile_trimmed" || "$reconcile_trimmed" == \#* ]] && continue
      reconcile_key="rec:$line"
      if (( ${restored[$reconcile_key]:-0} > 0 )); then
        IFS='|' read -r rec_type rec_rel rec_orig _ <<< "$line" || return 1
        trim_to rec_type "${rec_type:-}"
        trim_to rec_rel "${rec_rel:-}"
        # Never drop a claim row whose claim path still exists, or a pending-aged
        # row while a claim row/dir for it remains.
        if [[ ( "$rec_type" == pending-aged || "$rec_type" == pending-full ) && "$rec_rel" == .pending-claim.* \
              && ( -e "$restore_dir/$rec_rel" || -L "$restore_dir/$rec_rel" ) ]]; then
          retained+=("$line")
          overall_success=false
          continue
        fi
        if [[ "$rec_type" == pending-aged && "$rec_rel" != .pending-claim.* ]] \
           && { [[ -n "${kept_claim_rel[$rec_rel]+set}" || -n "${kept_claim_orig[$rec_orig]+set}" ]]; }; then
          retained+=("$line")
          overall_success=false
          continue
        fi
        restored["$reconcile_key"]=$(( ${restored[$reconcile_key]} - 1 ))
        need_meta_rewrite=true
      else
        retained+=("$line")
      fi
    done

    if [[ "$need_meta_rewrite" == true ]]; then
      if ! write_quarantine_metadata "$meta_file" "$durable" "${retained[@]}"; then
        echo "${RED}Error: Failed to reconcile restore metadata; recovery records have been kept.${NC}" >&2
        overall_success=false
      fi
    fi
  fi

  if [[ "$overall_success" != true ]]; then
    reset_session_mtime "$restore_dir" "$session_mtime"
    echo "${RED}Error: Restoration completed with some errors. The quarantine session has been kept at '$restore_dir' for recovery.${NC}" >&2
    _unpin_quarantine_session
    exit 1
  fi

  # A complete restore may retire the session only when every payload entry was
  # represented by metadata, including hidden entries and empty top-level directories.
  if [[ -z "${RESTORE_ONLY:-}" || ${#retained[@]} -eq 0 ]]; then
    if ! quarantine_dir_safe false "$restore_dir"; then
      reset_session_mtime "$restore_dir" "$session_mtime"
      echo "${RED}Error: Quarantine session '$restore_dir' changed before retirement; leaving the base entry and metadata intact.${NC}" >&2
      _unpin_quarantine_session
      exit 1
    fi
    local remaining_path=""
    if ! remaining_path=$(find "$restore_dir" -mindepth 1 -maxdepth 1 ! -name quarantine.meta ! \( -name .hold -type f \) ! \( -name '.aged-manifest.?*' -type f \) -print -quit 2>/dev/null); then
      reset_session_mtime "$restore_dir" "$session_mtime"
      echo "${RED}Error: Unable to verify quarantine session contents. The session and metadata have been kept for recovery at '$restore_dir'.${NC}" >&2
      _unpin_quarantine_session
      exit 1
    fi
    if [[ -n "$remaining_path" ]]; then
      reset_session_mtime "$restore_dir" "$session_mtime"
      echo "${RED}Error: Unrecorded quarantine payload remains at '$remaining_path'. The session and metadata have been kept for manual recovery.${NC}" >&2
      _unpin_quarantine_session
      exit 1
    fi
    if ! check_tree_mounts false "$restore_dir" >&2; then
      reset_session_mtime "$restore_dir" "$session_mtime"
      _unpin_quarantine_session
      exit 1
    fi
    local retire_rc=0 retire_detail=""
    retire_detail=$(_retire_pinned_quarantine_session "$restore_dir") || retire_rc=$?
    if [[ "$retire_rc" -ne 0 ]]; then
      reset_session_mtime "$restore_dir" "$session_mtime"
      if [[ "$retire_rc" -eq 2 ]]; then
        local remain_display="$restore_dir"
        [[ -n "$retire_detail" ]] && remain_display="$restore_dir/$retire_detail"
        echo "${RED}Error: Unrecorded quarantine payload remains at '$remain_display'. The session and metadata have been kept for manual recovery.${NC}" >&2
      elif [[ "$retire_rc" -eq 4 ]]; then
        echo "${RED}Error: Quarantine session '$restore_dir' changed before retirement; leaving the base entry and metadata intact.${NC}" >&2
      else
        echo "${RED}Error: Unable to retire quarantine session '$restore_dir'. The session and metadata have been kept for recovery.${NC}" >&2
      fi
      _unpin_quarantine_session
      exit 1
    fi
    _rmdir_pinned_quarantine_base
    _unpin_quarantine_session
    echo "${BOLD}${GREEN}Restoration complete!${NC}"
    return 0
  fi

  reset_session_mtime "$restore_dir" "$session_mtime"
  _unpin_quarantine_session
  echo "${BOLD}${GREEN}Restoration complete!${NC}"
  if [[ ${#retained[@]} -gt 0 ]]; then
    echo "Session ${YELLOW}$(basename "$restore_dir")${NC} kept: ${#retained[@]} target(s) still quarantined."
  fi
}



# Authenticate for sudo. Returns non-zero when privileges are not available so a
# cleanup target can be skipped. No stdin TTY means never prompt (the daily timer).
# A failed or cancelled prompt is remembered for the rest of the run.
SUDO_AUTH_FAILED=false
ensure_sudo() {
  if [[ "${NO_SUDO:-false}" == true ]]; then
    SUDO_AUTH_FAILED=true
    return 1
  fi
  if [[ "$SUDO_AUTH_FAILED" == true ]]; then
    return 1
  fi
  if sudo -n true 2>/dev/null 9>&- 8>&- 7<&- 6<&-; then
    return 0
  fi
  # STDIN_WAS_TTY, not -t 0: callers run inside loops that redirect stdin, which
  # would hide the terminal of an interactive run. No terminal never prompts.
  if [[ "${STDIN_WAS_TTY:-false}" != true ]]; then
    SUDO_AUTH_FAILED=true
    return 1
  fi
  echo -e "${YELLOW}Target(s) require root privileges. Please authenticate for sudo:${NC}"
  if ! sudo -v 9>&- 8>&- 7<&- 6<&-; then
    SUDO_AUTH_FAILED=true
    return 1
  fi
}

# True when an ordinary target moves to quarantine instead of being deleted:
# run-wide --trash, or a row whose TRASH_POLICY (field 8) is "quarantine". There
# is no per-row opt-out, so --trash always quarantines every ordinary target.
target_uses_trash() {
  [[ "$TRASH_MODE" == true || "${1:-inherit}" == quarantine ]]
}

# One stderr warning (--quiet does not hide it) and one opt-in log line.
warn_root_skip() {
  local name="$1" path="$2" risk="$3" trash_policy="${4:-inherit}" custom_cmd="${5:-}" mode=delete
  echo "Warning: skipping '$name' ($path): requires root privileges that are not available." >&2
  if [[ "$custom_cmd" == action:* ]]; then
    log_operation_event --mode action --risk "$risk" --target "$name" --path "$path" --action "$custom_cmd" --outcome skipped --reason requires-root
  else
    if target_uses_trash "$trash_policy"; then
      mode=quarantine
    fi
    log_operation_event --mode "$mode" --risk "$risk" --target "$name" --path "$path" --outcome skipped --reason requires-root
  fi
}

# Check if the path is safe to delete
# Returns:
#   0 if safe
#   1 if it is a sensitive system directory
#   2 if it is outside the user's HOME directory
#   3 if it is a symlink itself
check_path_safety() {
  local target_path="$1"
  
  if [[ -z "$target_path" ]]; then
    return 1
  fi
  
  # Symlink Guard: Refuse to delete the target if it is a symlink itself
  if [[ -L "$target_path" ]]; then
    return 3
  fi
  
  local normalized normalized_home
  normalized=$(canonicalize_physical "$target_path") || return 1
  normalized_home=$(canonicalize_physical "$HOME") || return 1

  # Never clean HOME itself or any ancestor of HOME, including trailing-slash and dot-dot aliases.
  if [[ "$normalized" == "$normalized_home" || "$normalized_home" == "$normalized"/* ]]; then
    return 1
  fi
  
  # Block root and the /lib* prefix, even for names that do not exist.
  if [[ "$normalized" =~ ^/+$ || "$normalized" =~ ^/lib ]]; then
    return 1
  fi

  # Compare exact physical paths. A top-level name such as /bin can itself be a symlink.
  local system_dir
  for system_dir in /home /root /usr /var /etc /boot /sys /proc /dev /bin /sbin \
                    /opt /srv /tmp /run /mnt /media /lib*; do
    if [[ -L "$system_dir" ]]; then
      system_dir=$(canonicalize_physical "$system_dir") || return 1
    fi
    [[ "$normalized" != "$system_dir" ]] || return 1
  done
  
  # Warn/error if outside HOME directory
  if [[ "$normalized" != "$normalized_home"/* ]]; then
    return 2
  fi
  
  return 0
}

# Count tracked files without exposing filenames or querying Git with privileges.
# The scanned repository is untrusted: its .git/config can name a core.fsmonitor
# command that ls-files would run, so fsmonitor is forced off on every call.
# Strip repository-selecting and config-injecting environment variables and isolate
# git from global/system config so broken user/system configs cannot blind the guard.
# Returns 1 when a work tree's tracked files cannot be listed, or when git
# refuses or fails to inspect the repository, so the caller fails closed.
git_isolated() {
  local -a unset_args=(
    -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE
    -u GIT_OBJECT_DIRECTORY -u GIT_ALTERNATE_OBJECT_DIRECTORIES
    -u GIT_COMMON_DIR -u GIT_NAMESPACE -u GIT_CEILING_DIRECTORIES
    -u GIT_CONFIG_COUNT -u GIT_CONFIG_PARAMETERS
    -u GIT_REDIRECT_STDERR -u GIT_REDIRECT_STDOUT
  )
  local var
  for var in "${!GIT_TRACE@}"; do
    unset_args+=(-u "$var")
  done
  env "${unset_args[@]}" \
    GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 LC_ALL=C \
    git "$@" 7<&- 6<&-
}

# Capture stdout and stderr of git_isolated separately without temporary files,
# returning git's exit status so trace/warning lines on stderr never pollute stdout.
_git_isolated_capture() {
  local -n _gic_out="$1" _gic_err="$2"
  shift 2
  local _gic_rc="" _gic_r1=0 _gic_r2=0 _gic_r3=0
  _gic_out=""
  _gic_err=""
  {
    IFS= read -r -d '' _gic_out || _gic_r1=$?
    IFS= read -r -d '' _gic_rc || _gic_r2=$?
    IFS= read -r -d '' _gic_err || _gic_r3=$?
  } < <(
    exec 3>&1
    _e=$(
      exec 4>&1
      _r=0
      _o=$(git_isolated "$@" 2>&4 4>&- 3>&-) || _r=$?
      printf '%s\0%d\0' "$_o" "$_r" >&3
    ) || true
    printf '%s\0' "$_e" >&3
  )
  (( _gic_r1 == 0 && _gic_r2 == 0 && _gic_r3 == 0 )) || return 1
  [[ "$_gic_rc" =~ ^[0123456789]+$ ]] || return 1
  return "$_gic_rc"
}

_git_err_is_not_a_repo() {
  local err=$'\n'"$1"
  [[ "$err" == *$'\nfatal: not a git repository'* || "$err" == *$'\nfatal: Not a git repository'* ]]
}

# Match git's boolean parsing for GIT_DISCOVERY_ACROSS_FILESYSTEM (git_isolated passes it through).
_git_discovery_across_fs() {
  local val="${GIT_DISCOVERY_ACROSS_FILESYSTEM:-}"
  case "$val" in
    ""|[fF][aA][lL][sS][eE]|[nN][oO]|[oO][fF][fF]) return 1 ;;
  esac
  if [[ "$val" =~ ^[+-]?0+([xX]0+)?[kKmMgG]?$ ]]; then
    return 1
  fi
  return 0
}

# Print the repository marker in directory $1. It can be a .git directory holding
# HEAD, a gitdir: file, a .git symlink, or a bare repository with HEAD and objects.
# Ignore an empty .git directory created by another program.
_git_marker_at() {
  local dir="${1%/}" dotgit="" first_line=""
  dotgit="$dir/.git"
  if [[ -L "$dotgit" ]] || [[ -d "$dotgit" && ( -e "$dotgit/HEAD" || -L "$dotgit/HEAD" ) ]]; then
    printf '%s\n' "$dotgit"
    return 0
  fi
  if [[ -f "$dotgit" ]]; then
    IFS= read -r first_line < "$dotgit" 2>/dev/null || true
    if [[ "$first_line" == gitdir:* ]]; then
      printf '%s\n' "$dotgit"
      return 0
    fi
  fi
  [[ ( -e "$dir/HEAD" || -L "$dir/HEAD" ) && -d "$dir/objects" ]] || return 1
  printf '%s\n' "${dir:-/}"
}

# Find the nearest repository marker, respecting Git's filesystem boundary.
_find_ancestor_git_marker() {
  local probe="$1" parent="" start_dev="" parent_dev="" check_fs=true
  strip_trailing_slashes_to probe "$probe"
  if _git_discovery_across_fs; then
    check_fs=false
  else
    start_dev=$(stat -c '%d' "$probe" 2>/dev/null) || start_dev=""
    [[ -n "$start_dev" ]] || check_fs=false
  fi
  while true; do
    _git_marker_at "$probe" && return 0
    [[ "$probe" == "/" || "$probe" != */* ]] && return 1
    parent="${probe%/*}"
    parent="${parent:-/}"
    if [[ "$check_fs" == true ]]; then
      parent_dev=$(stat -c '%d' "$parent" 2>/dev/null) || parent_dev=""
      [[ -n "$parent_dev" && "$parent_dev" != "$start_dev" ]] && return 1
    fi
    probe="$parent"
  done
}

# Returns 2 for repository metadata itself: a .git directory or worktree/submodule
# .git file, anything inside a git directory, or a bare repository. ls-files counts
# none of those as tracked, so they would otherwise look safe to delete.
count_git_tracked() {
  local target_path="$1" git_dir="$1" pathspec=. count=0 git_out="" git_err=""
  # By name first, so the refusal holds where git cannot run (root, no git, a corrupt
  # config): the path is a .git entry or lies inside one.
  [[ "/${target_path%/}/" == */.git/* ]] && return 2
  if [[ "$EUID" -eq 0 ]] || ! command -v git >/dev/null 2>&1; then
    # A real Git query used during planning must still be available.
    [[ "${2:-}" != git ]] || return 1
    # Without a usable git (root runs do not consult it, or it is not installed) a
    # target that is itself a repository cannot be checked for tracked files, so
    # refuse it rather than delete a checkout. A build directory inside a repository
    # holds no .git of its own and is unaffected.
    [[ -d "$target_path" ]] && _git_marker_at "$target_path" >/dev/null && return 1
  else
    if [[ ! -d "$target_path" ]]; then
      git_dir=$(dirname -- "$target_path")
      pathspec=${target_path##*/}
    fi
    if _git_isolated_capture git_out git_err -c core.fsmonitor=false -c safe.directory='*' -C "$git_dir" rev-parse --is-inside-git-dir; then
      case "$git_out" in
        true) return 2 ;;
        false) ;;
        *) return 1 ;;
      esac
    elif ! _git_err_is_not_a_repo "$git_err"; then
      return 1
    fi
    # rev-parse exits non-zero both for a refused/broken repository and for a path
    # that is not a repository. Fail closed unless git reports "not a git repository"
    # and no ancestor .git or bare-repo HEAD+objects marker exists.
    if _git_isolated_capture git_out git_err -c core.fsmonitor=false -C "$git_dir" rev-parse --is-inside-work-tree; then
      case "$git_out" in
        true)
          count=$(git_isolated -c core.fsmonitor=false --literal-pathspecs -C "$git_dir" ls-files -z -- "$pathspec" 2>/dev/null \
            | tr -cd '\000' | wc -c) || return 1
          ;;
        false) ;;
        *) return 1 ;;
      esac
      # Git can walk past a corrupt HEAD and report zero files from an enclosing
      # checkout. Make sure the nearest marker identifies a valid Git directory.
      local marker
      if [[ "$count" -eq 0 ]] && marker=$(_find_ancestor_git_marker "$git_dir"); then
        git_isolated -c core.fsmonitor=false -C "$git_dir" rev-parse --resolve-git-dir "$marker" >/dev/null 2>&1 || return 1
      fi
    elif ! _git_err_is_not_a_repo "$git_err"; then
      return 1
    elif _git_isolated_capture git_out git_err -c core.fsmonitor=false -c safe.directory='*' -C "$git_dir" rev-parse --is-inside-work-tree \
         || ! _git_err_is_not_a_repo "$git_err"; then
      return 1
    elif _find_ancestor_git_marker "$git_dir" >/dev/null; then
      return 1
    fi
  fi
  echo "$count"
}

# Git always runs as the invoking user, including for readable sudo targets.
# A target inspected during planning must still be inspectable after confirmation.
check_cleanup_git() {
  local name="$1" path="$2" planned_check="${3:-none}" count=0 rc=0 detail
  CLEANUP_GIT_CHECK=none
  if [[ -r "$path" && ( ! -d "$path" || -x "$path" ) ]]; then
    CLEANUP_GIT_CHECK=markers
    if [[ "$EUID" -ne 0 ]] && command -v git >/dev/null 2>&1; then
      CLEANUP_GIT_CHECK=git
    fi
    count=$(count_git_tracked "$path" "$planned_check") || rc=$?
  elif [[ "$planned_check" != none ]]; then
    rc=1
  fi
  if [[ "$rc" -eq 2 ]]; then
    CLEANUP_GIT_REASON="git repository metadata"
    detail="'$path' is $CLEANUP_GIT_REASON"
  elif [[ "$rc" -ne 0 ]]; then
    CLEANUP_GIT_REASON="git-tracked check failed"
    detail="$CLEANUP_GIT_REASON"
  elif [[ "$count" -gt 0 ]]; then
    CLEANUP_GIT_REASON="$count git-tracked file(s)"
    detail="contains $CLEANUP_GIT_REASON under '$path'"
  else
    return 0
  fi
  status_echo "  [${YELLOW}SKIP${NC}] $name: skipped: $detail."
  return 1
}

# Treat validated digit-only ages as decimal strings. Bash arithmetic parses a
# leading zero as octal and can overflow on long values; only zero/nonzero is
# needed to choose the age-filter path.
has_positive_age() {
  [[ "$1" =~ [123456789] ]]
}

# Return 0 for a match, 1 for no match, or 2 if find failed.
has_matching_files() {
  local target_path="$1"
  local age_days="$2"
  local use_sudo="${3:-false}"
  local match
  local -a find_args=()

  if path_is_real_dir "$use_sudo" "$target_path" && { has_positive_age "$age_days" || [[ "$TARGET_EXCLUDE_ACTIVE" == true ]]; }; then
    # Exclusions switch MIN_AGE_DAYS=0 directories to file-by-file cleanup, so only
    # eligible files or symlinks inside make the target cleanable.
    find_args=(-mindepth 1 "${EXCLUDE_FIND_ARGS[@]}" \( -type f -o -type l \))
  else
    find_args=(-maxdepth 0 "${EXCLUDE_FIND_ARGS[@]}")
  fi
  if has_positive_age "$age_days"; then
    find_args+=(-mtime "+$age_days")
  fi
  match=$(with_sudo "$use_sudo" find "$target_path" "${find_args[@]}" -print -quit 2>/dev/null) || return 2
  [[ -n "$match" ]]
}

# Print NUL-delimited the same eligible files/symlinks as has_matching_files;
# a whole target stays compact (the target path alone).
matching_paths_print0() {
  local target_path="$1" age_days="$2" use_sudo="$3"
  local -a mtime_args=()
  if has_positive_age "$age_days"; then
    mtime_args=(-mtime "+$age_days")
  fi
  if path_is_real_dir "$use_sudo" "$target_path" && { has_positive_age "$age_days" || [[ "$TARGET_EXCLUDE_ACTIVE" == true ]]; }; then
    # An unreadable subdirectory makes find exit non-zero; under pipefail that
    # would end the whole preview, so list what is readable and carry on.
    with_sudo "$use_sudo" find "$target_path" -mindepth 1 "${EXCLUDE_FIND_ARGS[@]}" \( -type f -o -type l \) "${mtime_args[@]}" -print0 2>/dev/null || true
  elif has_positive_age "$age_days"; then
    with_sudo "$use_sudo" find "$target_path" -mtime +"$age_days" -print0 2>/dev/null || true
  else
    printf '%s\0' "$target_path"
  fi
}

# Store in variable $1 a JSON array of the paths matching_paths_print0 prints for
# TARGET AGE USE_SUDO ($2-$4), each through json_escape.
matching_paths_json_to() {
  local -n _mpj_out="$1"
  local match_path escaped_path json="[" sep="" read_rc=0
  while read_rc=0; IFS= read -r -d '' match_path || read_rc=$?; (( read_rc == 0 )); do
    json_escape "$match_path" escaped_path
    json+="$sep\"$escaped_path\""
    sep=","
  done < <(matching_paths_print0 "$2" "$3" "$4" 9>&- 8>&- 7<&- 6<&-)
  _mpj_out="$json]"
}

# List the paths matching_paths_print0 prints as indented text lines.
print_matching_paths() {
  local match_path
  matching_paths_print0 "$1" "$2" "$3" | {
    local read_rc=0
    while read_rc=0; IFS= read -r -d '' match_path || read_rc=$?; (( read_rc == 0 )); do
      # Cache file names are not trusted: a control character (escape, newline)
      # could drive the terminal or forge a match line, so show those quoted.
      if [[ "$match_path" == *[[:cntrl:]]* ]]; then
        printf '    %q\n' "$match_path"
      else
        printf '    %s\n' "$match_path"
      fi
    done
    (( read_rc <= 128 ))
  }
}

# True when PATH itself is still older than AGE days. A whole-target rm or
# quarantine move does not pass -mtime, so the cleanup loop asks again.
path_still_older_than() {
  local use_sudo="$1" target_path="$2" age_days="$3"
  [[ -n $(with_sudo "$use_sudo" find "$target_path" -maxdepth 0 -mtime +"$age_days" -print -quit 2>/dev/null) ]]
}

# Print eligible bytes only after the entire du or find scan succeeds.
get_size_bytes() {
  local target_path="$1"
  local age_days="${2:-0}"
  local use_sudo="${3:-false}"
  local size match

  if ! path_present "$use_sudo" "$target_path"; then
    echo 0
    return
  fi
  
  # Check if the target itself is excluded
  if [[ "$TARGET_EXCLUDE_ACTIVE" == true ]]; then
    match=$(with_sudo "$use_sudo" find "$target_path" -maxdepth 0 "${EXCLUDE_FIND_ARGS[@]}" -print -quit 2>/dev/null) || return 1
    if [[ -z "$match" ]]; then
      echo 0
      return
    fi
  fi

  local -a mtime_args=()
  if has_positive_age "$age_days"; then
    mtime_args=(-mtime "+$age_days")
  fi
  if path_is_real_dir "$use_sudo" "$target_path" && { (( ${#mtime_args[@]} )) || [[ "$TARGET_EXCLUDE_ACTIVE" == true ]]; }; then
    # find -exec ... {} + also fails if any du batch fails. With pipefail,
    # discard the sum even if earlier batches produced valid records.
    size=$(with_sudo "$use_sudo" find "$target_path" -mindepth 1 "${EXCLUDE_FIND_ARGS[@]}" \( -type f -o -type l \) "${mtime_args[@]}" -exec du -sb -0 {} + 2>/dev/null | sum_du0_records) || return 1
  else
    if (( ${#mtime_args[@]} )); then
      match=$(with_sudo "$use_sudo" find "$target_path" "${mtime_args[@]}" -print -quit 2>/dev/null) || return 1
      if [[ -z "$match" ]]; then
        echo 0
        return
      fi
    fi
    size=$(with_sudo "$use_sudo" du -sb -- "$target_path" 2>/dev/null) || return 1
    size=${size%%$'\t'*}
    [[ "$size" =~ ^(0|[123456789][0123456789]*)$ ]] || return 1
  fi
  printf '%s\n' "$size"
}

# Print "<bytes> <true|false>": the get_size_bytes count, and whether the same
# should_clean rule as a found target holds. The caller has already rejected
# actions, missing paths, and idle-recent trees. Exclusions are active when TARGET_EXCLUDE_ACTIVE is true.
measure_eligible_size() {
  local target_path="$1" age_days="$2" use_sudo="$3" size_bytes should_clean=false
  size_bytes=$(get_size_bytes "$target_path" "$age_days" "$use_sudo") || return 1
  if has_positive_age "$age_days" || [[ "$TARGET_EXCLUDE_ACTIVE" == true ]]; then
    if has_matching_files "$target_path" "$age_days" "$use_sudo"; then
      should_clean=true
    elif [[ $? -ne 1 ]]; then
      return 1
    fi
  elif ! path_is_real_dir "$use_sudo" "$target_path" || [[ "$size_bytes" -gt 0 ]]; then
    should_clean=true
  fi
  printf '%s %s\n' "$size_bytes" "$should_clean"
}

# Bytes a process-blocked target would reclaim if it were not in use.
# No sudo, and the result is not stored in size_bytes: action:* rows are not
# measurable ahead of time (except action:trash_expire), and a missing,
# unreadable, or recently idle path is 0.
blocked_in_use_bytes() {
  local path="$1" effective_age="$2" idle_age="$3" custom_clean_cmd="$4"
  local measurement size_bytes should_clean
  if [[ "$custom_clean_cmd" == "action:trash_expire" ]]; then
    local trash_count=0 trash_bytes=0
    # shellcheck disable=SC2034
    local trash_bad=""
    if trash_expire_preview "$path" "$effective_age" trash_count trash_bytes trash_bad \
       && [[ "$trash_count" -gt 0 ]]; then
      echo "$trash_bytes"
    else
      echo 0
    fi
    return
  fi
  if [[ "$custom_clean_cmd" == action:* ]]; then
    echo 0
    return
  fi
  if [[ ! -r "$path" ]] || { [[ -d "$path" ]] && [[ ! -x "$path" ]]; }; then
    echo 0
    return
  fi
  # Same recent-file probe as the plan's idle CLEAN branch, without sudo.
  if has_positive_age "$idle_age" \
     && [[ -n $(with_sudo false find "$path" "${EXCLUDE_FIND_ARGS[@]}" -mtime -"$idle_age" -print -quit 2>/dev/null) ]]; then
    echo 0
    return
  fi
  if measurement=$(measure_eligible_size "$path" "$effective_age" false); then
    read -r size_bytes should_clean <<< "$measurement"
    if [[ "$should_clean" == true ]]; then
      echo "$size_bytes"
      return
    fi
  fi
  echo 0
}

# Format bytes to human readable format using pure-bash arithmetic (no awk forks;
# extracted standalone by tests via awk '/^format_bytes\(\)/,/^\}/').
format_bytes() {
  local bytes="${1:-}"
  if [[ -z "$bytes" || "$bytes" -eq 0 ]]; then
    echo "0 B"
    return
  fi

  local -a units=("B" "KB" "MB" "GB" "TB")
  local unit_idx=0 whole=$bytes frac=0 q r num rem

  while (( whole >= 1024 && unit_idx < 4 )); do
    q=$((whole / 1024))
    r=$((whole % 1024))
    num=$((r * 100 + frac))
    frac=$((num / 1024))
    rem=$((num % 1024))
    if (( rem > 512 || (rem == 512 && (frac % 2) == 1) )); then
      frac=$((frac + 1))
      if (( frac >= 100 )); then
        frac=$((frac - 100))
        q=$((q + 1))
      fi
    fi
    whole=$q
    unit_idx=$((unit_idx + 1))
  done

  if (( unit_idx == 0 || frac == 0 )); then
    printf '%s %s\n' "$whole" "${units[$unit_idx]}"
  elif (( frac < 10 )); then
    printf '%s.0%s %s\n' "$whole" "$frac" "${units[$unit_idx]}"
  else
    printf '%s.%s %s\n' "$whole" "$frac" "${units[$unit_idx]}"
  fi
}

# Compact plan after the savings total. Plain printf (no color, ignores --quiet);
# the caller prints it unless --quiet and always keeps the text for the saved copy.
# --json exits before this runs.
print_plan_report() {
  local i status bytes mode=dry-run shown=0
  local found=0 clean_missing=0 skipped=0 blocked=0 unsafe_symlink=0 root_n=0 protected_n=0
  local safe_b=0 med_b=0 dang_b=0
  local reason name name_label age_note size_label protected_names=""
  local -a rank=()
  local -A skip_groups=() block_groups=()
  [[ "$DRY_RUN" != true ]] && mode=clean
  printf '%s\n' "Plan: mode=${mode} risk=${MAX_RISK} config=${CONFIG_FILE}"
  for i in "${!parsed_names[@]}"; do
    status="${parsed_statuses[$i]:-skipped}"
    bytes="${parsed_sizes[$i]:-0}"
    name="${parsed_names[$i]}"
    case "$status" in
      found) found=$((found + 1)) ;;
      clean|missing) clean_missing=$((clean_missing + 1)) ;;
      skipped)
        skipped=$((skipped + 1))
        reason="${parsed_reasons[$i]:-unspecified}"
        skip_groups["$reason"]="${skip_groups[$reason]:+${skip_groups[$reason]}, }$name"
        ;;
      blocked)
        blocked=$((blocked + 1))
        reason="${parsed_reasons[$i]:-unspecified}"
        name_label="$name"
        if [[ "${parsed_in_use_bytes[$i]:-0}" -gt 0 ]]; then
          name_label="$name ($(format_bytes "${parsed_in_use_bytes[$i]}"))"
        fi
        block_groups["$reason"]="${block_groups[$reason]:+${block_groups[$reason]}, }$name_label"
        ;;
      protected)
        protected_n=$((protected_n + 1))
        protected_names+="${protected_names:+, }$name"
        ;;
      unsafe|symlink) unsafe_symlink=$((unsafe_symlink + 1)) ;;
      root) root_n=$((root_n + 1)) ;;
    esac
    if [[ "$status" == found || "$status" == root ]]; then
      local _sum_risk=0
      _risk_to_int_to _sum_risk "${parsed_risks[$i]}" || _sum_risk=0
      case "$_sum_risk" in
        1) safe_b=$((safe_b + bytes)) ;;
        2) med_b=$((med_b + bytes)) ;;
        3) dang_b=$((dang_b + bytes)) ;;
      esac
    fi
  done
  printf '%s\n' "Targets: found=${found} clean/missing=${clean_missing} skipped=${skipped} blocked=${blocked} protected=${protected_n} unsafe/symlink=${unsafe_symlink} root=${root_n}"
  for reason in "${incomplete_discovery[@]}"; do
    printf 'Wildcard discovery incomplete: %s\n' "$reason"
  done
  printf '%s\n' "Reclaimable by risk: safe=$(format_bytes "$safe_b") medium=$(format_bytes "$med_b") danger=$(format_bytes "$dang_b")"
  if [[ $((hidden_medium + hidden_danger)) -gt 0 ]]; then
    # danger also covers medium, so one valid --risk value previews every hidden target.
    local risk_hint=medium
    [[ "$hidden_danger" -gt 0 ]] && risk_hint=danger
    printf '%s\n' "Above --risk ${MAX_RISK} (not analysed): medium=${hidden_medium} danger=${hidden_danger}; preview with --risk ${risk_hint}"
    printf '%s\n' "Hidden by risk: ${hidden_risk_names}"
  fi
  if [[ "$total_in_use_bytes" -gt 0 ]]; then
    printf '%s\n' "In use: blocked=${blocked} would_reclaim=$(format_bytes "$total_in_use_bytes")"
  fi
  if [[ "$found" -gt 0 ]]; then
    mapfile -t rank < <(
      for i in "${!parsed_names[@]}"; do
        if [[ "${parsed_statuses[$i]:-}" == found ]]; then
          printf '%s\t%s\n' "${parsed_sizes[$i]}" "$i"
        fi
      done | sort -nr | cut -f2
    )
    printf '%s\n' "Largest targets:"
    for i in "${rank[@]}"; do
      if [[ "$shown" -ge 10 ]]; then
        printf '%s\n' "  ... and $((${#rank[@]} - 10)) more"
        break
      fi
      age_note=""
      if has_positive_age "${parsed_idle[$i]:-0}"; then
        age_note=" (idle > ${parsed_idle[$i]} days)"
      elif [[ "${parsed_cmds[$i]:-}" == "action:trash_expire" ]] && has_positive_age "${parsed_ages[$i]}"; then
        age_note=" (deleted > ${parsed_ages[$i]} days)"
      elif has_positive_age "${parsed_ages[$i]}"; then
        age_note=" (files > ${parsed_ages[$i]} days)"
      fi
      size_label=$(format_bytes "${parsed_sizes[$i]}")
      # User-level prune actions are not sized in advance; 0 B would mislead.
      # action:trash_expire pre-measures expired entries with du.
      if action_is_user_level "${parsed_cmds[$i]:-}" && [[ "${parsed_cmds[$i]:-}" != "action:trash_expire" ]]; then
        size_label="(size at run time)"
      elif [[ "${parsed_cmds[$i]:-}" == action:* && "${parsed_cmds[$i]:-}" != "action:trash_expire" ]]; then
        age_note+=" (cache size; the action may keep part)"
      fi
      # Under --trash every row is quarantined; mark only the rows that differ.
      if [[ "$TRASH_MODE" != true && "${parsed_trash_policies[$i]:-inherit}" == quarantine ]]; then
        age_note+=" (quarantined: TRASH_POLICY)"
      fi
      printf '%s\n' "  ${size_label} ${parsed_risks[$i]} ${parsed_names[$i]} ${parsed_paths[$i]}${age_note}"
      shown=$((shown + 1))
    done
  fi
  for reason in "${!skip_groups[@]}"; do
    printf '%s\n' "Skipped (${reason}): ${skip_groups[$reason]}"
  done
  for reason in "${!block_groups[@]}"; do
    printf '%s\n' "Blocked (${reason}): ${block_groups[$reason]}"
  done
  if [[ "$protected_n" -gt 0 ]]; then
    printf '%s\n' "Protected (by config): ${protected_names}"
  fi
  printf '\n'
}

# Always printed, like the final summary. Counts are filled in by the cleanup loop.
print_result_report() {
  local quarantined="${total_quarantined_bytes:-0}" permanent elapsed
  local plan_blocked=0 blocked_n=0 in_use_total=0 i
  # One run can mix both: TRASH_POLICY=quarantine rows quarantine without --trash,
  # while actions and plain rows reclaim permanently.
  permanent=$((total_deleted_bytes - quarantined))
  elapsed=$((SECONDS - CLEANER_START_SECONDS))
  echo "Result: cleaned=${result_cleaned} skipped=${result_skipped} failed=${result_failed} elapsed=${elapsed}s"
  if [[ "$result_failed" -gt 0 ]]; then
    echo "Failed targets: ${result_failed_names}"
  fi
  echo "Reclaimed: quarantined=$(format_bytes "$quarantined") permanent=$(format_bytes "$permanent")"
  # Plan-blocked rows never reach the cleanup loop; runtime blocks are counted apart.
  for i in "${!parsed_statuses[@]}"; do
    if [[ "${parsed_statuses[$i]}" == blocked ]]; then
      plan_blocked=$((plan_blocked + 1))
    fi
  done
  blocked_n=$((plan_blocked + runtime_blocked_count))
  if [[ "$blocked_n" -gt 0 ]]; then
    in_use_total=$((total_in_use_bytes + runtime_blocked_bytes))
    echo "In use: blocked=${blocked_n} would_reclaim=$(format_bytes "$in_use_total")"
  fi
  echo "Accounted bytes: quarantined=$quarantined permanent=$permanent"
  if [[ -n "$QUARANTINE_DIR" ]]; then
    echo "Quarantine session: ${QUARANTINE_DIR}"
  fi
}

# Read failed targets from the last saved cleanup report into RETRY_FAILED_SET and RETRY_FAILED_LIST.
# Refuses symlinks, missing/unreadable files, or reports with zero failed targets with exit 1.
load_retry_failed_targets() {
  local state_dir report_file line failed_raw rest item
  local -a failed_targets=() exact_failed_targets=()
  state_dir=$(_xdg_dir XDG_STATE_HOME "$HOME/.local/state" && printf '.') || return 1
  state_dir="${state_dir%.}/linux-cleaner"
  report_file="${state_dir}/last-report.txt"
  if [[ -L "$state_dir" || -L "$report_file" ]]; then
    printf '%b%s%b\n' "$RED" "Error: --retry-failed refuses symlinked cleanup report or state directory ('$report_file')." "$NC" >&2
    return 1
  fi
  if [[ ! -e "$report_file" ]]; then
    printf '%b%s%b\n' "$RED" "Error: --retry-failed found no saved cleanup report at '$report_file'." "$NC" >&2
    return 1
  fi
  if [[ ! -f "$report_file" || ! -r "$report_file" ]]; then
    printf '%b%s%b\n' "$RED" "Error: --retry-failed cannot read cleanup report '$report_file'." "$NC" >&2
    return 1
  fi
  while IFS= read -r line || [[ -n "$line" ]]; do
    case "$line" in
      "Failed targets: "*)
        failed_raw="${line#Failed targets: }"
        rest="$failed_raw"
        while [[ -n "$rest" ]]; do
          if [[ "$rest" == *", "* ]]; then
            item="${rest%%, *}"
            rest="${rest#*, }"
          else
            item="$rest"
            rest=""
          fi
          [[ -n "$item" ]] && failed_targets+=("$item")
        done
        ;;
      "Failed target: "*)
        item="${line#Failed target: }"
        [[ -n "$item" ]] && exact_failed_targets+=("$item")
        ;;
    esac
  done < "$report_file" || {
    printf '%b%s%b\n' "$RED" "Error: --retry-failed cannot read cleanup report '$report_file'." "$NC" >&2
    return 1
  }
  if [[ ${#exact_failed_targets[@]} -gt 0 ]]; then
    failed_targets=("${exact_failed_targets[@]}")
  fi
  if [[ ${#failed_targets[@]} -eq 0 ]]; then
    printf '%b%s%b\n' "$RED" "Error: --retry-failed found no failed targets in '$report_file'." "$NC" >&2
    return 1
  fi
  RETRY_FAILED_SET=()
  RETRY_FAILED_MATCHED=()
  RETRY_FAILED_LIST=()
  for item in "${failed_targets[@]}"; do
    if [[ -z "${RETRY_FAILED_SET[$item]+set}" ]]; then
      RETRY_FAILED_SET["$item"]=1
      RETRY_FAILED_LIST+=("$item")
    fi
  done
  return 0
}

# Read the targets the last saved report's --max-duration stop left unattempted into
# BUDGET_RESUME_SET. Only a reordering hint: it never fails the run, and a missing,
# symlinked or unreadable report, or one without "Budget stopped: true", yields an empty set.
# Returns 0 when the set is non-empty.
load_budget_resume_targets() {
  local state_dir report_file line item budget_stopped=false
  local -a names=()
  BUDGET_RESUME_SET=()
  state_dir=$(_xdg_dir XDG_STATE_HOME "$HOME/.local/state" 2>/dev/null && printf '.') || return 1
  state_dir="${state_dir%.}/linux-cleaner"
  report_file="${state_dir}/last-report.txt"
  if [[ -L "$state_dir" || -L "$report_file" || ! -f "$report_file" || ! -r "$report_file" ]]; then
    return 1
  fi
  while IFS= read -r line || [[ -n "$line" ]]; do
    case "$line" in
      "Budget stopped: true")
        budget_stopped=true
        ;;
      "Not attempted target: "*)
        item="${line#Not attempted target: }"
        [[ -n "$item" ]] && names+=("$item")
        ;;
    esac
  done 2>/dev/null < "$report_file" || return 1
  [[ "$budget_stopped" == true ]] || return 1
  for item in "${names[@]}"; do
    BUDGET_RESUME_SET["$item"]=1
  done
  (( ${#BUDGET_RESUME_SET[@]} > 0 ))
}

# Parse one "Result: ..." line from last-report.txt into canonical result kind
# and (for completed runs) strict JSON-valid decimal counters. Shared by
# --report/--check-health, --min-interval, and --doctor so all three agree on
# recognized outcomes.
_parse_report_result_line() {
  local _line="$1" _res_var="$2" _cl_var="$3" _sk_var="$4" _fa_var="$5" _el_var="$6"
  local _res="" _cl="null" _sk="null" _fa="null" _el="null"
  case "$_line" in
    "Result: nothing to clean")
      _res="nothing_to_clean"
      ;;
    "Result: wildcard discovery incomplete")
      _res="discovery_incomplete"
      ;;
    "Result: skipped "*)
      # Split at the last space and require both the full gate phrase and a valid size.
      if LC_ALL=C parse_size_bytes "${_line##* }" >/dev/null; then
        case "${_line% *}" in
          "Result: skipped below --min-reclaim") _res="skipped_below_min_reclaim" ;;
          "Result: skipped above --max-reclaim") _res="skipped_above_max_reclaim" ;;
          "Result: skipped at or above --min-free") _res="skipped_at_or_above_min_free" ;;
        esac
      fi
      ;;
    "Result: incomplete"*)
      _res="incomplete"
      ;;
    "Result: cleaned="*)
      _res="completed"
      # Leading zeros are not valid JSON numbers: such a hand-edited line parses as malformed.
      if [[ "$_line" =~ ^Result:\ cleaned=(0|[123456789][0123456789]*)\ skipped=(0|[123456789][0123456789]*)\ failed=(0|[123456789][0123456789]*)\ elapsed=(0|[123456789][0123456789]*)s$ ]]; then
        _cl="${BASH_REMATCH[1]}"
        _sk="${BASH_REMATCH[2]}"
        _fa="${BASH_REMATCH[3]}"
        _el="${BASH_REMATCH[4]}"
      fi
      ;;
  esac
  printf -v "$_res_var" '%s' "$_res"
  [[ -z "$_cl_var" ]] || printf -v "$_cl_var" '%s' "$_cl"
  [[ -z "$_sk_var" ]] || printf -v "$_sk_var" '%s' "$_sk"
  [[ -z "$_fa_var" ]] || printf -v "$_fa_var" '%s' "$_fa"
  [[ -z "$_el_var" ]] || printf -v "$_el_var" '%s' "$_el"
}

# True when a parsed Result: kind + failed counter represent a healthy outcome
# (skip gates, nothing to clean, or a well-formed completed run with failed=0).
_report_result_is_ok() {
  local _res="$1" _fa="$2"
  case "$_res" in
    nothing_to_clean|discovery_incomplete|skipped_below_min_reclaim|skipped_above_max_reclaim|skipped_at_or_above_min_free)
      return 0
      ;;
    completed)
      [[ "$_fa" == 0 ]]
      return $?
      ;;
    *)
      return 1
      ;;
  esac
}

# Read-only print of the last saved cleanup report. A symlink is not followed.
show_last_report() {
  local state_dir report_file
  state_dir=$(_xdg_dir XDG_STATE_HOME "$HOME/.local/state" && printf '.') || return 1
  state_dir="${state_dir%.}/linux-cleaner"
  report_file="${state_dir}/last-report.txt"
  if [[ -n "$CHECK_HEALTH" ]]; then
    if [[ -L "$state_dir" || -L "$report_file" ]]; then
      echo "Unhealthy: cleanup report or state directory is symlinked." >&2
      return 1
    elif [[ ! -e "$report_file" ]]; then
      echo "Unhealthy: cleanup report is missing." >&2
      return 1
    elif [[ ! -f "$report_file" || ! -r "$report_file" ]]; then
      echo "Unhealthy: cleanup report is unreadable." >&2
      return 1
    fi
  fi
  if [[ -L "$state_dir" || -L "$report_file" || ! -f "$report_file" ]]; then
    echo "No cleanup report yet." >&2
    exit 1
  fi
  if [[ ! -r "$report_file" ]]; then
    echo "Error: Cannot read cleanup report '$report_file'." >&2
    return 1
  fi
  _show_open_report < "$report_file"
}

# Split one history.tsv line into the caller's saved, result, cleaned, skipped,
# failed, elapsed, quarantined and permanent locals; nonzero when malformed.
_history_split_record() {
  local _line="$1" _tabs _extra=""
  # Tab is IFS whitespace, so read collapses empty fields: require exactly 8 fields first.
  _tabs="${_line//[!$'\t']/}"
  IFS=$'\t' read -r saved result cleaned skipped failed elapsed quarantined permanent _extra <<< "$_line"
  if [[ ${#_tabs} -ne 7 || -n "$_extra" || ! "$saved" =~ $_HISTORY_SAVED_RE || ! "$result" =~ ^[abcdefghijklmnopqrstuvwxyz_]+$ ]] ||
     [[ ! "$cleaned" =~ $_HISTORY_COUNTER_RE || ! "$skipped" =~ $_HISTORY_COUNTER_RE || ! "$failed" =~ $_HISTORY_COUNTER_RE ]] ||
     [[ ! "$elapsed" =~ $_HISTORY_COUNTER_RE || ! "$quarantined" =~ $_HISTORY_COUNTER_RE || ! "$permanent" =~ $_HISTORY_COUNTER_RE ]]; then
    return 1
  fi
  return 0
}

# Read-only print of history.tsv, oldest run first. A symlink is not followed;
# malformed lines are skipped with one warning. With --check-health, the newest
# healthy record of the printed snapshot must be at most CHECK_HEALTH seconds old.
show_run_history() {
  local state_dir history_file line saved result cleaned skipped failed elapsed quarantined permanent
  local first=true bad=0 field value key have_success=false
  # Summary over valid records only; a byte sum that could overflow becomes null.
  local sum_runs=0 sum_unhealthy=0 sum_quarantined=0 sum_permanent=0 last_success=- sum_var
  state_dir=$(_xdg_dir XDG_STATE_HOME "$HOME/.local/state" && printf '.') || return 1
  state_dir="${state_dir%.}/linux-cleaner"
  history_file="${state_dir}/history.tsv"
  if [[ -L "$state_dir" || -L "$history_file" || ! -f "$history_file" ]]; then
    echo "No cleanup history yet." >&2
    exit 1
  fi
  if [[ ! -r "$history_file" ]]; then
    echo "Error: Cannot read cleanup history '$history_file'." >&2
    return 1
  fi
  [[ "$JSON_OUTPUT" != true ]] || printf '{"runs":['
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -n "$line" ]] || continue
    if ! _history_split_record "$line"; then
      bad=$((bad + 1))
      continue
    fi
    sum_runs=$((sum_runs + 1))
    if _report_result_is_ok "$result" "$failed"; then
      last_success="$saved"
      have_success=true
    else
      sum_unhealthy=$((sum_unhealthy + 1))
    fi
    for field in quarantined permanent; do
      sum_var="sum_${field}"
      value="${!field}"
      [[ "$value" != - && "${!sum_var}" != null ]] || continue
      # 18 digits stay below 2^63; the guard keeps the running sum below it too.
      if (( ${#value} > 18 )) || (( ${!sum_var} > 9223372036854775807 - value )); then
        printf -v "$sum_var" '%s' null
      else
        printf -v "$sum_var" '%s' "$(( ${!sum_var} + value ))"
      fi
    done
    if [[ "$JSON_OUTPUT" == true ]]; then
      [[ "$first" == true ]] || printf ','
      first=false
      if [[ "$saved" == - ]]; then
        printf '{"saved":null'
      else
        printf '{"saved":"%s"' "$saved"
      fi
      printf ',"result":"%s"' "$result"
      for field in cleaned skipped failed elapsed quarantined permanent; do
        value="${!field}"
        key="$field"
        [[ "$value" != - ]] || value=null
        case "$field" in
          elapsed) key=elapsed_seconds ;;
          quarantined|permanent) key="${field}_bytes" ;;
        esac
        printf ',"%s":%s' "$key" "$value"
      done
      printf '}'
    else
      [[ "$elapsed" == - ]] || elapsed+=s
      printf '%s %s cleaned=%s skipped=%s failed=%s elapsed=%s quarantined_bytes=%s permanent_bytes=%s\n' \
        "$saved" "$result" "$cleaned" "$skipped" "$failed" "$elapsed" "$quarantined" "$permanent"
    fi
  done < "$history_file" || {
    [[ "$JSON_OUTPUT" != true ]] || printf ']}\n'
    echo "Error: Cannot read cleanup history." >&2
    return 1
  }
  if [[ "$JSON_OUTPUT" == true ]]; then
    printf '],"summary":{"runs":%s,"unhealthy_runs":%s,"quarantined_bytes":%s,"permanent_bytes":%s,"last_success":' \
      "$sum_runs" "$sum_unhealthy" "$sum_quarantined" "$sum_permanent"
    if [[ "$last_success" == - ]]; then
      printf 'null}}\n'
    else
      printf '"%s"}}\n' "$last_success"
    fi
  else
    # Text prints an unknown sum as '-', like an unrecorded record counter.
    [[ "$sum_quarantined" != null ]] || sum_quarantined=-
    [[ "$sum_permanent" != null ]] || sum_permanent=-
    printf 'Summary: runs=%s unhealthy=%s quarantined_bytes=%s permanent_bytes=%s last_success=%s\n' \
      "$sum_runs" "$sum_unhealthy" "$sum_quarantined" "$sum_permanent" "$last_success"
  fi
  if (( bad > 0 )); then
    echo "Warning: skipped ${bad} malformed cleanup history records." >&2
  fi
  if [[ -n "$CHECK_HEALTH" ]]; then
    local success_ts now reason=""
    if [[ "$have_success" != true ]]; then
      reason="cleanup history has no healthy run"
    elif [[ "$last_success" == - ]]; then
      reason="newest healthy run has no recorded time"
    elif ! success_ts=$(exec 9>&- 8>&- 7<&- 6<&-; date -d "$last_success" +%s 2>/dev/null) \
         || ! now=$(exec 9>&- 8>&- 7<&- 6<&-; date +%s 2>/dev/null) \
         || [[ ! "$success_ts" =~ ^(0|[123456789][0123456789]*)$ || ! "$now" =~ ^(0|[123456789][0123456789]*)$ ]]; then
      reason="cannot read the newest healthy run time"
    elif (( success_ts > now )); then
      # Clock skew would otherwise read as fresh for the whole skew.
      reason="newest healthy run is dated in the future"
    elif (( now - success_ts > CHECK_HEALTH )); then
      reason="no healthy cleanup run within ${CHECK_HEALTH} seconds"
    fi
    if [[ -n "$reason" ]]; then
      printf 'Unhealthy: %s.\n' "$reason" >&2
      return 1
    fi
  fi
  return 0
}

# Print how many lines on stdin are history.tsv records --report --history
# accepts (its Summary runs count).
_history_count_records() {
  local line saved result cleaned skipped failed elapsed quarantined permanent runs=0
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -n "$line" ]] || continue
    _history_split_record "$line" || continue
    runs=$((runs + 1))
  done
  printf '%s\n' "$runs"
}

# Print the SAVED field of the newest healthy history.tsv record, with the
# symlink refusals and record validation of show_run_history. Read-only; returns
# nonzero, printing nothing, when the history is absent, unreadable or has no
# healthy record.
history_last_success_saved() {
  local state_dir history_file line saved result cleaned skipped failed elapsed quarantined permanent last=""
  state_dir=$(_xdg_dir XDG_STATE_HOME "$HOME/.local/state" && printf '.') || return 1
  state_dir="${state_dir%.}/linux-cleaner"
  history_file="${state_dir}/history.tsv"
  [[ ! -L "$state_dir" && ! -L "$history_file" && -f "$history_file" && -r "$history_file" ]] || return 1
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -n "$line" ]] || continue
    _history_split_record "$line" || continue
    ! _report_result_is_ok "$result" "$failed" || last="$saved"
  done < "$history_file" || return 1
  [[ -n "$last" ]] || return 1
  printf '%s\n' "$last"
}

# stdin pins one run even if another cleanup replaces last-report.txt.
_show_open_report() {
  if [[ "$JSON_OUTPUT" == true || -n "$CHECK_HEALTH" ]]; then
    local line saved="" result="" target_result="" cleaned="null" skipped="null" failed="null" elapsed_seconds="null"
    local failed_raw="" rest item first=true quarantine_session="" interrupted="" budget_stopped=null fail_fast_stopped=null retention_failed=null
    local free_goal_stopped=null
    local quarantined_bytes=null permanent_bytes=null
    local -a failed_targets=() exact_failed_targets=() not_attempted_targets=() incomplete_discovery=()
    while IFS= read -r line || [[ -n "$line" ]]; do
      case "$line" in
        "Saved: "*)
          saved="${line#Saved: }"
          ;;
        "Result: "*)
          _parse_report_result_line "$line" result cleaned skipped failed elapsed_seconds
          ;;
        "Target result: "*)
          if [[ "$result" == incomplete ]]; then
            _parse_report_result_line "Result: ${line#Target result: }" target_result cleaned skipped failed elapsed_seconds
          fi
          ;;
        "Wildcard discovery incomplete: "*)
          incomplete_discovery+=("${line#Wildcard discovery incomplete: }")
          ;;
        "Failed targets: "*)
          failed_raw="${line#Failed targets: }"
          rest="$failed_raw"
          while [[ -n "$rest" ]]; do
            if [[ "$rest" == *", "* ]]; then
              item="${rest%%, *}"
              rest="${rest#*, }"
            else
              item="$rest"
              rest=""
            fi
            failed_targets+=("$item")
          done
          ;;
        "Failed target: "*)
          exact_failed_targets+=("${line#Failed target: }")
          ;;
        "Not attempted target: "*)
          not_attempted_targets+=("${line#Not attempted target: }")
          ;;
        "Quarantine session: "*)
          quarantine_session="${line#Quarantine session: }"
          ;;
        Interrupted:*)
          trim_to interrupted "${line#Interrupted:}"
          interrupted="${interrupted%%[[:space:]]*}"
          [[ -n "$interrupted" ]] || interrupted="unknown"
          ;;
        "Budget stopped: true")
          budget_stopped=true
          ;;
        "Stopped early: --fail-fast "*)
          fail_fast_stopped=true
          ;;
        "Stopped early: --free-goal "*)
          free_goal_stopped=true
          ;;
        "Retention failed: true"|"Retention failed: false")
          retention_failed="${line#Retention failed: }"
          ;;
        "Accounted bytes:"*)
          quarantined_bytes=null
          permanent_bytes=null
          if [[ "$line" =~ ^Accounted\ bytes:\ quarantined=(0|[123456789][[:digit:]]*)\ permanent=(0|[123456789][[:digit:]]*)$ ]]; then
            quarantined_bytes="${BASH_REMATCH[1]}"
            permanent_bytes="${BASH_REMATCH[2]}"
          fi
          ;;
      esac
    done || {
      echo "Error: Cannot read cleanup report." >&2
      return 1
    }
    if [[ ${#exact_failed_targets[@]} -gt 0 ]]; then
      failed_targets=("${exact_failed_targets[@]}")
    fi
    if [[ "$JSON_OUTPUT" == true ]]; then
      printf '{"saved":"%s","result":"%s","cleaned":%s,"skipped":%s,"failed":%s,"elapsed_seconds":%s,"failed_targets":[' \
        "$(json_escape "$saved")" "$(json_escape "$result")" "$cleaned" "$skipped" "$failed" "$elapsed_seconds"
      for item in "${failed_targets[@]}"; do
        if [[ "$first" == true ]]; then
          first=false
        else
          printf ','
        fi
        printf '"%s"' "$(json_escape "$item")"
      done
      printf '],"failed_target_ids":['
      local -a failed_target_ids=()
      target_ids_to failed_target_ids "${failed_targets[@]}"
      first=true
      for item in "${failed_target_ids[@]}"; do
        if [[ "$first" == true ]]; then
          first=false
        else
          printf ','
        fi
        printf '"%s"' "$item"
      done
      printf '],"not_attempted_targets":['
      first=true
      for item in "${not_attempted_targets[@]}"; do
        if [[ "$first" == true ]]; then
          first=false
        else
          printf ','
        fi
        printf '"%s"' "$(json_escape "$item")"
      done
      printf '],"quarantine_session":'
      if [[ -n "$quarantine_session" ]]; then
        printf '"%s"' "$(json_escape "$quarantine_session")"
      else
        printf 'null'
      fi
      printf ',"interrupted":'
      if [[ -n "$interrupted" ]]; then
        printf '"%s"' "$(json_escape "$interrupted")"
      else
        printf 'null'
      fi
      printf ',"budget_stopped":%s,"fail_fast_stopped":%s,"free_goal_stopped":%s,"retention_failed":%s,"quarantined_bytes":%s,"permanent_bytes":%s' \
        "$budget_stopped" "$fail_fast_stopped" "$free_goal_stopped" "$retention_failed" "$quarantined_bytes" "$permanent_bytes"
      if [[ -n "$target_result" ]]; then
        printf ',"target_result":"%s"' "$target_result"
      fi
      emit_incomplete_discovery_json
      printf '}\n'
    else
      # Replay the checked report from the start, including its original line endings.
      cat -- /dev/stdin || return 1
    fi
  else
    cat || return 1
  fi
  if [[ -n "$CHECK_HEALTH" ]]; then
    local mtime now reason=""
    if ! mtime=$(stat -c '%Y' -- - 2>/dev/null) \
       || ! now=$(date +%s 2>/dev/null) \
       || [[ ! "$mtime" =~ ^[[:digit:]]+$ || ! "$now" =~ ^[[:digit:]]+$ ]]; then
      reason="cannot read cleanup report age"
    elif (( mtime > now )); then
      # A future mtime (clock skew) would otherwise read as fresh for the whole skew.
      reason="cleanup report is dated in the future"
    elif (( now - mtime > CHECK_HEALTH )); then
      reason="cleanup report is older than ${CHECK_HEALTH} seconds"
    elif [[ -n "$interrupted" ]]; then
      reason="cleanup was interrupted"
    elif [[ "$result" == incomplete ]]; then
      reason="cleanup did not finish (killed or still running)"
    elif [[ "$retention_failed" == true ]]; then
      reason="Retention failed: true"
    elif [[ "$failed" != null && "$failed" != 0 ]]; then
      reason="cleanup failed (failed=${failed})"
    elif ! _report_result_is_ok "$result" "$failed"; then
      reason="cleanup report has no successful result"
    fi
    if [[ -n "$reason" ]]; then
      printf 'Unhealthy: %s.\n' "$reason" >&2
      return 1
    fi
  fi
  return 0
}

# Check whether a successful completed cleanup finished within MIN_INTERVAL seconds.
# Refuses symlinked state directory or report file, and requires 0 <= now - mtime < MIN_INTERVAL
# plus Result: cleaned=... failed=0 without Interrupted: or Retention failed: true.
# Writes elapsed age in seconds into $1 and returns 0 when within cooldown; returns 1 otherwise.
min_interval_cooldown_age_to() {
  [[ -n "$MIN_INTERVAL" && "$MIN_INTERVAL" != 0 ]] || return 1
  local state_dir report_file
  state_dir=$(_xdg_dir XDG_STATE_HOME "$HOME/.local/state" && printf '.') || return 1
  state_dir="${state_dir%.}/linux-cleaner"
  report_file="${state_dir}/last-report.txt"
  if [[ -L "$state_dir" || -L "$report_file" || ! -f "$report_file" || ! -r "$report_file" ]]; then
    return 1
  fi
  _open_report_cooldown_age_to "$1" 2>/dev/null < "$report_file"
}

_open_report_cooldown_age_to() {
  local _out_var="$1" mtime now age
  mtime=$(stat -c '%Y' -- - 2>/dev/null) || return 1
  now=$(date +%s 2>/dev/null) || return 1
  if [[ ! "$mtime" =~ ^[0123456789]+$ || ! "$now" =~ ^[0123456789]+$ ]]; then
    return 1
  fi
  # A future mtime (clock skew) does not suppress cleanup.
  if (( 10#$mtime > 10#$now )); then
    return 1
  fi
  age=$(( 10#$now - 10#$mtime ))
  if (( age >= MIN_INTERVAL )); then
    return 1
  fi
  local line result="" failed="null" interrupted="" retention_failed="" budget_stopped=""
  while IFS= read -r line || [[ -n "$line" ]]; do
    case "$line" in
      "Result: "*)
        _parse_report_result_line "$line" result "" "" failed ""
        ;;
      Interrupted:*)
        interrupted="${line#Interrupted:}"
        [[ -n "$interrupted" ]] || interrupted="unknown"
        ;;
      "Retention failed: true"|"Retention failed: false")
        retention_failed="${line#Retention failed: }"
        ;;
      "Budget stopped: true")
        budget_stopped=true
        ;;
    esac
  done || return 1
  # A run that --max-duration stopped early left targets unattempted: never a cooldown.
  if [[ "$result" != completed || "$failed" != 0 || -n "$interrupted" || "$retention_failed" == true || "$budget_stopped" == true ]]; then
    return 1
  fi
  printf -v "$_out_var" '%s' "$age"
  return 0
}

# Send an opt-in, best-effort desktop notification summarizing the cleanup result.
notify_cleanup_result() {
  [[ "${NOTIFY:-false}" == true && "${DRY_RUN:-true}" != true ]] || return 0
  if ! command -v notify-send >/dev/null 2>&1; then
    echo "Warning: --notify requested, but notify-send is not installed." >&2
    return 0
  fi
  local first_line="${RESULT_REPORT_TEXT%%$'\n'*}"
  local reclaimed_line="" interrupted_line="" retention_failed_line="" line msg
  while IFS= read -r line; do
    if [[ "$line" == "Reclaimed: "* ]]; then
      reclaimed_line="$line"
    elif [[ "$line" == "Interrupted: "* ]]; then
      interrupted_line="$line"
    elif [[ "$line" == "Retention failed: true" ]]; then
      retention_failed_line="$line"
    fi
  done <<< "$RESULT_REPORT_TEXT"
  msg="$first_line"
  if [[ -n "$reclaimed_line" ]]; then
    msg+=$'\n'"$reclaimed_line"
  fi
  if [[ -n "$interrupted_line" ]]; then
    msg+=$'\n'"$interrupted_line"
  fi
  if [[ -n "$retention_failed_line" ]]; then
    msg+=$'\n'"$retention_failed_line"
  fi
  local -a notify_args=(--app-name=linux-cleaner)
  if (( ${result_failed:-0} > 0 )) || [[ "${OPERATION_FAILED:-false}" == true || -n "$interrupted_line" ]]; then
    notify_args+=(--urgency=critical)
  fi
  NOTIFY_SENT=true
  _send_desktop_notification "${notify_args[@]}" "linux-cleaner" "$msg"
}

# LINUX_CLEANER_PREVIEW_NOTIFY: from a cleanup dry run (the monitor timer), send one
# best-effort desktop notification when a cleanup would run. --notify stays a dry-run no-op.
notify_preview_due() {
  [[ "${PREVIEW_NOTIFY:-false}" == true && "${DRY_RUN:-false}" == true && "${preview_would_skip:-null}" == null ]] || return 0
  if ! command -v notify-send >/dev/null 2>&1; then
    echo "Warning: LINUX_CLEANER_PREVIEW_NOTIFY is set, but notify-send is not installed." >&2
    return 0
  fi
  local msg
  msg="Cleanup would reclaim $(format_bytes "${total_reclaimable_bytes:-0}")"
  msg+=$'\n'"Preview: cleaner --dry-run; apply: cleaner --clean"
  _send_desktop_notification --app-name=linux-cleaner "linux-cleaner" "$msg"
}

# Print one user unit's is-enabled state (first line, trimmed); empty without systemctl.
user_unit_state() {
  command -v systemctl >/dev/null 2>&1 || return 0
  local state
  state=$(run_desktop_helper systemctl --user is-enabled "$1" 2>/dev/null || true)
  trim_to state "${state%%$'\n'*}"
  printf '%s' "$state"
}

unit_state_is_enabled() {
  [[ "$1" == enabled || "$1" == enabled-runtime ]]
}

# A manual run ignores the env file the daily timer reads unless loaded via
# --env-file, so its risk can differ from the timer's; name the timer's state
# and risk (and point at --env-file when the env file is readable and not
# already loaded). Units stay silent: systemd sets JOURNAL_STREAM to the
# device:inode of a journal-bound stderr. Terminals inherit the variable too
# (INVOCATION_ID as well), so only a matching stderr counts.
print_timer_note() {
  [[ "$QUIET" != true ]] || return 0
  if [[ -n "${JOURNAL_STREAM:-}" ]] \
     && [[ "$(stat -L -c '%d:%i' "/proc/$$/fd/2" 2>/dev/null || true)" == "$JOURNAL_STREAM" ]]; then
    return 0
  fi
  local state env_file="$HOME/.config/linux-cleaner/env" risk=safe env_label
  local -A timer_note_vars=([LINUX_CLEANER_RISK]="")
  state=$(user_unit_state linux-cleaner-clean.timer)
  [[ -z "$state" || "$state" == not-found ]] && return 0
  if [[ ! -e "$env_file" ]]; then
    env_label=none
  elif [[ ! -f "$env_file" || ! -r "$env_file" ]] || ! read_systemd_env_file "$env_file" timer_note_vars; then
    risk=unknown
    env_label="$env_file (not readable)"
  else
    env_label="$env_file"
    risk="${timer_note_vars[LINUX_CLEANER_RISK]}"
    [[ -z "$risk" ]] && risk=safe
  fi
  if [[ "$ENV_FILE_CLI" != true && "$env_label" == "$env_file" ]]; then
    printf 'Daily timer: %s risk=%s env=%s\n' "$state" "$risk" "$env_label"
    printf '  (preview with: cleaner --env-file %q --dry-run)\n\n' "$env_file"
  else
    printf 'Daily timer: %s risk=%s env=%s\n\n' "$state" "$risk" "$env_label"
  fi
}

# Point a confirmed manual cleanup at the installed-but-disabled daily timer.
suggest_daily_timer() {
  [[ "${FORCE:-false}" == false && "${QUIET:-false}" == false && "${JSON_OUTPUT:-false}" == false && "${OPERATION_FAILED:-false}" == false ]] || return 0
  [[ "${result_cleaned:-0}" -eq 0 ]] && return 0
  local state
  state=$(user_unit_state linux-cleaner-clean.timer)
  if [[ "$state" == "disabled" ]]; then
    status_echo "Tip: run this cleanup daily with 'systemctl --user enable --now linux-cleaner-clean.timer'."
    if [[ "$TRASH_MODE" == true ]]; then
      status_echo "The timer deletes permanently unless LINUX_CLEANER_TRASH=1 is set in ~/.config/linux-cleaner/env."
    fi
  fi
}

# Share path validation and atomic replacement between cleanup and preview metrics.
write_metrics_textfile() {
  local metrics_file="$1" env_name="$2" kind="$3" metrics_dir physical_dir destination tmp
  shift 3
  if [[ "$metrics_file" != /* || "$metrics_file" == *$'\n'* || "$metrics_file" == */ ]]; then
    echo "Warning: $env_name must be a literal absolute file path without line feeds; skipping metrics export." >&2
    return 1
  fi
  if [[ -L "$metrics_file" || -d "$metrics_file" ]]; then
    echo "Warning: refusing to write $kind metrics; '$metrics_file' is a symlink or directory." >&2
    return 1
  fi
  metrics_dir=$(dirname -- "$metrics_file") || {
    echo "Warning: could not resolve $kind metrics directory for '$metrics_file'." >&2
    return 1
  }
  if [[ -L "$metrics_dir" || ! -d "$metrics_dir" ]]; then
    echo "Warning: could not write $kind metrics; directory '$metrics_dir' does not exist or is a symlink." >&2
    return 1
  fi
  # Use the checked directory for both ends of the rename. An ancestor symlink
  # retargeted during the export must not redirect publication to a state file.
  if ! physical_dir=$(realpath -e -- "$metrics_dir" 2>/dev/null && printf '.'); then
    echo "Warning: could not resolve $kind metrics directory for '$metrics_file'." >&2
    return 1
  fi
  physical_dir=${physical_dir%$'\n.'}
  destination="${physical_dir%/}/${metrics_file##*/}"
  check_output_state_path "$destination" "$kind metrics" || return 1
  tmp=$(mktemp "${physical_dir}/.linux-cleaner-metrics.XXXXXX" 2>/dev/null) || {
    echo "Warning: could not create temporary $kind metrics file in '$metrics_dir'." >&2
    return 1
  }
  chmod 0644 -- "$tmp" 2>/dev/null || true
  if ! printf '%s\n' "$@" > "$tmp"; then
    rm -f -- "$tmp" || true
    echo "Warning: could not write $kind metrics to '$metrics_file'." >&2
    return 1
  fi
  if [[ -L "$metrics_dir" || ! "$metrics_dir" -ef "$physical_dir" || -L "$destination" || -d "$destination" ]]; then
    rm -f -- "$tmp" || true
    echo "Warning: refusing to write $kind metrics; destination '$metrics_file' changed during export." >&2
    return 1
  fi
  if ! check_output_state_path "$destination" "$kind metrics"; then
    rm -f -- "$tmp" || true
    return 1
  fi
  if ! mv -fT -- "$tmp" "$destination"; then
    rm -f -- "$tmp" || true
    echo "Warning: could not save $kind metrics to '$metrics_file'." >&2
    return 1
  fi
}

# Non-fatal: a bad path or write error warns and never changes exit status.
write_cleanup_metrics() {
  local metrics_file="${LINUX_CLEANER_METRICS_FILE:-}"
  [[ -n "$metrics_file" ]] || return 0
  local line cleaned=0 skipped=0 failed=0 quarantined_bytes=0 permanent_bytes=0 interrupted="" result_incomplete=false success=1 now elapsed=""
  while IFS= read -r line || [[ -n "$line" ]]; do
    case "$line" in
      "Result: incomplete"*)
        result_incomplete=true
        ;;
      "Result: cleaned="*|"Target result: cleaned="*)
        if [[ -z "$elapsed" && "$line" =~ ^(Result|Target\ result):\ cleaned=([0123456789]+)\ skipped=([0123456789]+)\ failed=([0123456789]+)\ elapsed=([0123456789]+)s$ ]]; then
          cleaned="${BASH_REMATCH[2]}"
          skipped="${BASH_REMATCH[3]}"
          failed="${BASH_REMATCH[4]}"
          elapsed="${BASH_REMATCH[5]}"
        fi
        ;;
      "Accounted bytes:"*)
        if [[ "$line" =~ ^Accounted\ bytes:\ quarantined=(0|[123456789][[:digit:]]*)\ permanent=(0|[123456789][[:digit:]]*)$ ]]; then
          quarantined_bytes="${BASH_REMATCH[1]}"
          permanent_bytes="${BASH_REMATCH[2]}"
        fi
        ;;
      "Interrupted: "*)
        interrupted="${line#Interrupted: }"
        ;;
    esac
  done <<< "${RESULT_REPORT_TEXT:-}"
  if [[ "${OPERATION_FAILED:-false}" == true || -n "$interrupted" || "$result_incomplete" == true || "$failed" == *[^0]* ]]; then
    success=0
  fi
  local quarantine_base="$HOME/.cache/linux-cleaner/quarantine" quarantine_bytes=0 q_sessions=0 q_held=0 q_corrupted=0
  local -a quarantine_metrics=() q_session_metrics=()
  if [[ -e "$quarantine_base" || -L "$quarantine_base" ]]; then
    if [[ -L "$quarantine_base" || ! -d "$quarantine_base" ]]; then
      echo "Warning: could not measure quarantine size at '$quarantine_base'; omitting linux_cleaner_quarantine_bytes." >&2
      quarantine_bytes=""
      q_sessions=""
      q_held=""
      q_corrupted=""
    else
      if ! quarantine_bytes=$(quarantine_size_bytes "$quarantine_base" exclude-staging 2>/dev/null); then
        echo "Warning: could not measure quarantine size at '$quarantine_base'; omitting linux_cleaner_quarantine_bytes." >&2
        quarantine_bytes=""
      fi
      local q_prefix="${quarantine_base%/}/" q_name=""
      local q_session="" q_stream_rc="" q_read_rc=0 q_sessions_cnt=0 q_held_cnt=0 q_corrupted_cnt=0 q_problems=0
      while q_read_rc=0; IFS= read -r -d '' q_session || q_read_rc=$?; (( q_read_rc == 0 )); do
        if [[ -z "$q_session" ]]; then
          IFS= read -r -d '' q_stream_rc || { q_read_rc=$?; q_stream_rc=""; }
          break
        fi
        [[ "$q_session" == "$q_prefix"* ]] || continue
        q_name="${q_session#"$q_prefix"}"
        if [[ -z "$q_name" || "$q_name" == "." || "$q_name" == ".." || "$q_name" == */* || "$q_name" == *$'\n'* || "$q_name" == .cleaner-stage.* ]]; then
          continue
        fi
        q_sessions_cnt=$((q_sessions_cnt + 1))
        session_is_held "$q_session" && q_held_cnt=$((q_held_cnt + 1))
        q_problems=$(quarantine_session_problem_count "$q_session")
        (( q_problems == 0 )) || q_corrupted_cnt=$((q_corrupted_cnt + 1))
      done < <(print0_with_status find "$quarantine_base" -mindepth 1 -maxdepth 1 -type d ! -name '.cleaner-stage.*' -print0 2>/dev/null)
      if (( q_read_rc > 128 )) || [[ "$q_stream_rc" != 0 ]]; then
        echo "Warning: could not enumerate quarantine sessions at '$quarantine_base'; omitting linux_cleaner_quarantine_sessions, linux_cleaner_quarantine_held_sessions, and linux_cleaner_quarantine_corrupted_sessions." >&2
        q_sessions=""
        q_held=""
        q_corrupted=""
      else
        q_sessions="$q_sessions_cnt"
        q_held="$q_held_cnt"
        q_corrupted="$q_corrupted_cnt"
      fi
    fi
  fi
  if [[ -n "$quarantine_bytes" ]]; then
    quarantine_metrics=(
      "# HELP linux_cleaner_quarantine_bytes Current quarantine size in bytes."
      "# TYPE linux_cleaner_quarantine_bytes gauge"
      "linux_cleaner_quarantine_bytes ${quarantine_bytes}"
    )
  fi
  if [[ -n "$q_sessions" && -n "$q_held" && -n "$q_corrupted" ]]; then
    q_session_metrics=(
      "# HELP linux_cleaner_quarantine_sessions Current number of quarantine sessions."
      "# TYPE linux_cleaner_quarantine_sessions gauge"
      "linux_cleaner_quarantine_sessions ${q_sessions}"
      "# HELP linux_cleaner_quarantine_held_sessions Current number of held quarantine sessions."
      "# TYPE linux_cleaner_quarantine_held_sessions gauge"
      "linux_cleaner_quarantine_held_sessions ${q_held}"
      "# HELP linux_cleaner_quarantine_corrupted_sessions Current number of corrupted quarantine sessions."
      "# TYPE linux_cleaner_quarantine_corrupted_sessions gauge"
      "linux_cleaner_quarantine_corrupted_sessions ${q_corrupted}"
    )
  fi
  # Absent until a Result or Target result line is parsed, so an early exit does not report 0.
  local -a duration_metrics=()
  if [[ -n "$elapsed" ]]; then
    duration_metrics=(
      "# HELP linux_cleaner_last_run_duration_seconds Elapsed seconds of the last cleanup run."
      "# TYPE linux_cleaner_last_run_duration_seconds gauge"
      "linux_cleaner_last_run_duration_seconds ${elapsed}"
    )
  fi
  # Absent when the newest healthy history record has no time (an older timed record
  # is not used), when no healthy record exists, or when the history is missing,
  # unreadable or symlinked; history.tsv already holds this run, so a failed run
  # keeps the previous success time.
  local -a last_success_metrics=()
  local last_success_saved="" last_success_ts=""
  if last_success_saved=$(exec 9>&- 8>&- 7<&- 6<&-; history_last_success_saved 2>/dev/null) &&
     [[ "$last_success_saved" != - && "$last_success_saved" =~ $_HISTORY_SAVED_RE ]] &&
     last_success_ts=$(exec 9>&- 8>&- 7<&- 6<&-; date -d "$last_success_saved" +%s 2>/dev/null) &&
     [[ "$last_success_ts" =~ ^(0|[123456789][0123456789]*)$ ]]; then
    last_success_metrics=(
      "# HELP linux_cleaner_last_success_timestamp_seconds Unix timestamp of the newest healthy cleanup run in the run history."
      "# TYPE linux_cleaner_last_success_timestamp_seconds gauge"
      "linux_cleaner_last_success_timestamp_seconds ${last_success_ts}"
    )
  fi
  now=$(date +%s 2>/dev/null) || now=0
  if write_metrics_textfile "$metrics_file" LINUX_CLEANER_METRICS_FILE cleanup \
    "# HELP linux_cleaner_last_run_timestamp_seconds Unix timestamp of the last cleanup run." \
    "# TYPE linux_cleaner_last_run_timestamp_seconds gauge" \
    "linux_cleaner_last_run_timestamp_seconds ${now}" \
    "# HELP linux_cleaner_last_run_success Whether the last cleanup run succeeded (1) or failed/was interrupted (0)." \
    "# TYPE linux_cleaner_last_run_success gauge" \
    "linux_cleaner_last_run_success ${success}" \
    "# HELP linux_cleaner_targets Number of targets processed in the last cleanup run by result." \
    "# TYPE linux_cleaner_targets gauge" \
    "linux_cleaner_targets{result=\"cleaned\"} ${cleaned}" \
    "linux_cleaner_targets{result=\"skipped\"} ${skipped}" \
    "linux_cleaner_targets{result=\"failed\"} ${failed}" \
    "# HELP linux_cleaner_reclaimed_bytes Accounted bytes reclaimed in the last cleanup run by kind." \
    "# TYPE linux_cleaner_reclaimed_bytes gauge" \
    "linux_cleaner_reclaimed_bytes{kind=\"quarantined\"} ${quarantined_bytes}" \
    "linux_cleaner_reclaimed_bytes{kind=\"permanent\"} ${permanent_bytes}" \
    "${duration_metrics[@]}" \
    "${quarantine_metrics[@]}" \
    "${q_session_metrics[@]}" \
    "${last_success_metrics[@]}"; then
    CLEANUP_METRICS_WRITTEN=true
  fi
  return 0
}

write_preview_metrics() {
  local metrics_file="${LINUX_CLEANER_PREVIEW_METRICS_FILE:-}" now would_skip=0
  [[ -n "$metrics_file" ]] || return 0
  if [[ -n "${LINUX_CLEANER_METRICS_FILE:-}" ]] && same_file_destination "$metrics_file" "$LINUX_CLEANER_METRICS_FILE"; then
    echo "Warning: LINUX_CLEANER_PREVIEW_METRICS_FILE equals LINUX_CLEANER_METRICS_FILE; skipping preview metrics export." >&2
    return 0
  fi
  [[ "$preview_would_skip" != null ]] && would_skip=1
  # One series per target name (wildcard rows collapse), labelled with the id the
  # JSON preview gives the name's first row; values use the planned-total predicate.
  # Names only key pm_slot; sums live in indexed arrays, so a name never reaches
  # an arithmetic subscript (which bash would evaluate).
  local i slot
  local -a pm_ids=() pm_first=() pm_bytes=() target_metrics=()
  local -A pm_slot=()
  target_ids_to pm_ids "${parsed_names[@]}"
  for i in "${!parsed_names[@]}"; do
    slot="${pm_slot[${parsed_names[$i]}]-}"
    if [[ -z "$slot" ]]; then
      slot=${#pm_first[@]}
      pm_slot["${parsed_names[$i]}"]=$slot
      pm_first+=("$i")
      pm_bytes+=(0)
    fi
    if [[ "${parsed_exists[$i]}" == true && "${parsed_safety[$i]}" -ne 1 ]]; then
      pm_bytes[slot]=$((pm_bytes[slot] + parsed_sizes[i]))
    fi
  done
  if (( ${#pm_first[@]} )); then
    target_metrics=(
      "# HELP linux_cleaner_preview_target_reclaimable_bytes Planned reclaimable bytes per configured target in the cleanup preview."
      "# TYPE linux_cleaner_preview_target_reclaimable_bytes gauge"
    )
    for slot in "${!pm_first[@]}"; do
      i=${pm_first[$slot]}
      target_metrics+=("linux_cleaner_preview_target_reclaimable_bytes{id=\"${pm_ids[$i]}\",risk=\"${parsed_risks[$i]}\"} ${pm_bytes[$slot]}")
    done
  fi
  now=$(date +%s 2>/dev/null) || now=0
  write_metrics_textfile "$metrics_file" LINUX_CLEANER_PREVIEW_METRICS_FILE preview \
    "# HELP linux_cleaner_preview_timestamp_seconds Unix timestamp of the cleanup preview." \
    "# TYPE linux_cleaner_preview_timestamp_seconds gauge" \
    "linux_cleaner_preview_timestamp_seconds ${now}" \
    "# HELP linux_cleaner_preview_reclaimable_bytes Planned reclaimable bytes in the cleanup preview." \
    "# TYPE linux_cleaner_preview_reclaimable_bytes gauge" \
    "linux_cleaner_preview_reclaimable_bytes ${total_reclaimable_bytes}" \
    "# HELP linux_cleaner_preview_would_skip Whether cleanup would skip (1) or proceed (0)." \
    "# TYPE linux_cleaner_preview_would_skip gauge" \
    "linux_cleaner_preview_would_skip ${would_skip}" \
    "${target_metrics[@]}" || true
}

# Save the plan plus the result. Non-fatal: a bad state path or a write error
# warns and leaves the cleanup's exit status unchanged. The state path is
# untrusted, so a symlink is never followed and readers never see a partial file.
write_last_report_file() {
  local state_dir report_file tmp body failed_name saved_at
  local result_text="${1:-${RESULT_REPORT_TEXT:-}}"
  local report_state="${2:-final}"
  if ! state_dir=$(_xdg_dir XDG_STATE_HOME "$HOME/.local/state" && printf '.'); then
    echo "Warning: could not resolve the cleanup report directory." >&2
    return 0
  fi
  state_dir="${state_dir%.}/linux-cleaner"
  report_file="${state_dir}/last-report.txt"
  if [[ -L "$state_dir" || -L "$report_file" ]]; then
    echo "Warning: refusing to write the cleanup report; the state path is a symlink." >&2
    return 0
  fi
  if ! (
    umask 077
    mkdir -p -- "$state_dir"
  ); then
    echo "Warning: could not create the cleanup report directory." >&2
    return 0
  fi
  if [[ -L "$state_dir" || -L "$report_file" ]]; then
    echo "Warning: refusing to write the cleanup report; the state path is a symlink." >&2
    return 0
  fi
  if [[ ! -d "$state_dir" ]] || ! chmod 700 -- "$state_dir"; then
    echo "Warning: could not create the cleanup report directory." >&2
    return 0
  fi
  tmp=$(mktemp "${state_dir}/last-report.XXXXXX" 2>/dev/null) || {
    echo "Warning: could not create a temporary cleanup report." >&2
    return 0
  }
  saved_at=$(date '+%Y-%m-%dT%H:%M:%S') || saved_at=""
  [[ "$report_state" != final ]] || LAST_REPORT_SAVED_AT="$saved_at"
  body=$(printf 'Saved: %s\n%s\n\n%s\n' "$saved_at" "$PLAN_REPORT_TEXT" "$result_text" | sed $'s/\033\\[[0-9;]*m//g') || {
    rm -f -- "$tmp" || true
    echo "Warning: could not format the cleanup report." >&2
    return 0
  }
  for failed_name in "${RESULT_FAILED_TARGETS[@]}"; do
    body+=$'\n'"Failed target: $failed_name"
  done
  for failed_name in "${RESULT_NOT_ATTEMPTED_TARGETS[@]}"; do
    body+=$'\n'"Not attempted target: $failed_name"
  done
  if ! printf '%s\n' "$body" > "$tmp"; then
    rm -f -- "$tmp" || true
    echo "Warning: could not write the cleanup report." >&2
    return 0
  fi
  # -T: a directory at the report path must fail the save, not swallow the file.
  if ! mv -fT -- "$tmp" "$report_file"; then
    rm -f -- "$tmp" || true
    echo "Warning: could not save the cleanup report." >&2
    return 0
  fi
  # Only a saved final result may be printed by --json; never an older run's report.
  [[ -n "$result_text" && "$report_state" == final ]] && LAST_REPORT_WRITTEN=true
  return 0
}

# Bounded run history: one counters-only record per cleanup run, newest
# HISTORY_MAX_RECORDS kept. A record never holds a target name or path.
HISTORY_MAX_RECORDS=100
_HISTORY_COUNTER_RE='^(-|0|[123456789][0123456789]*)$'
_HISTORY_SAVED_RE='^(-|[0123456789]{4}-[0123456789]{2}-[0123456789]{2}T[0123456789]{2}:[0123456789]{2}:[0123456789]{2})$'
_HISTORY_RESULT_LINE_RE='^(Result|Target result): cleaned=(0|[123456789][0123456789]*) skipped=(0|[123456789][0123456789]*) failed=(0|[123456789][0123456789]*) elapsed=(0|[123456789][0123456789]*)s$'
_HISTORY_BYTES_LINE_RE='^Accounted bytes: quarantined=(0|[123456789][0123456789]*) permanent=(0|[123456789][0123456789]*)$'

# Append this run's record to history.tsv once per run. Non-fatal like
# write_last_report_file: the same symlink refusals, private directory, and a
# mktemp + mv -fT rewrite, so a reader never sees a partial file.
append_run_history() {
  [[ "$HISTORY_APPENDED" != true && -n "${RESULT_REPORT_TEXT:-}" ]] || return 0
  HISTORY_APPENDED=true
  local state_dir history_file tmp line first=true record saved="${LAST_REPORT_SAVED_AT:-}"
  local result="" cleaned=- skipped=- failed=- elapsed=- quarantined=- permanent=- interrupted=false retention_failed=false
  local -a kept=()
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$first" == true ]]; then
      first=false
      _parse_report_result_line "$line" result "" "" "" ""
    fi
    case "$line" in
      "Result: cleaned="*|"Target result: cleaned="*)
        if [[ "$elapsed" == - && "$line" =~ $_HISTORY_RESULT_LINE_RE ]]; then
          cleaned="${BASH_REMATCH[2]}"
          skipped="${BASH_REMATCH[3]}"
          failed="${BASH_REMATCH[4]}"
          elapsed="${BASH_REMATCH[5]}"
        fi
        ;;
      "Accounted bytes:"*)
        if [[ "$line" =~ $_HISTORY_BYTES_LINE_RE ]]; then
          quarantined="${BASH_REMATCH[1]}"
          permanent="${BASH_REMATCH[2]}"
        fi
        ;;
      "Interrupted:"*)
        interrupted=true
        ;;
      "Retention failed: true")
        retention_failed=true
        ;;
    esac
  done <<< "$RESULT_REPORT_TEXT"
  # A signal-stopped run must not read as a healthy completed one. A signal
  # during retention also stops it, so interrupted outranks retention_failed.
  if [[ "$interrupted" == true ]]; then
    result=interrupted
  elif [[ "$retention_failed" == true ]]; then
    result=retention_failed
  fi
  [[ -n "$result" ]] || result=unknown
  [[ -n "$saved" ]] || saved=$(date '+%Y-%m-%dT%H:%M:%S' 2>/dev/null) || saved=""
  [[ "$saved" =~ $_HISTORY_SAVED_RE ]] || saved=-
  printf -v record '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s' "$saved" "$result" "$cleaned" "$skipped" "$failed" "$elapsed" "$quarantined" "$permanent"
  if ! state_dir=$(_xdg_dir XDG_STATE_HOME "$HOME/.local/state" && printf '.'); then
    echo "Warning: could not resolve the cleanup history directory." >&2
    return 0
  fi
  state_dir="${state_dir%.}/linux-cleaner"
  history_file="${state_dir}/history.tsv"
  if [[ -L "$state_dir" || -L "$history_file" ]]; then
    echo "Warning: refusing to write the cleanup history; the state path is a symlink." >&2
    return 0
  fi
  if ! (
    umask 077
    mkdir -p -- "$state_dir"
  ); then
    echo "Warning: could not create the cleanup history directory." >&2
    return 0
  fi
  if [[ -L "$state_dir" || -L "$history_file" ]]; then
    echo "Warning: refusing to write the cleanup history; the state path is a symlink." >&2
    return 0
  fi
  if [[ ! -d "$state_dir" ]] || ! chmod 700 -- "$state_dir"; then
    echo "Warning: could not create the cleanup history directory." >&2
    return 0
  fi
  if [[ -e "$history_file" && ! -f "$history_file" ]]; then
    echo "Warning: refusing to write the cleanup history; '$history_file' is not a regular file." >&2
    return 0
  fi
  if [[ -f "$history_file" ]]; then
    while IFS= read -r line || [[ -n "$line" ]]; do
      [[ -z "$line" ]] || kept+=("$line")
    done < "$history_file" || {
      echo "Warning: could not read the cleanup history; it was left unchanged." >&2
      return 0
    }
  fi
  if (( ${#kept[@]} > HISTORY_MAX_RECORDS - 1 )); then
    kept=("${kept[@]: -$((HISTORY_MAX_RECORDS - 1))}")
  fi
  kept+=("$record")
  tmp=$(mktemp "${state_dir}/history.XXXXXX" 2>/dev/null) || {
    echo "Warning: could not create a temporary cleanup history." >&2
    return 0
  }
  if ! printf '%s\n' "${kept[@]}" > "$tmp"; then
    rm -f -- "$tmp" || true
    echo "Warning: could not write the cleanup history." >&2
    return 0
  fi
  # -T: a directory at the history path must fail the save, not swallow the file.
  if ! mv -fT -- "$tmp" "$history_file"; then
    rm -f -- "$tmp" || true
    echo "Warning: could not save the cleanup history." >&2
    return 0
  fi
  return 0
}

# Every cleanup exit records its outcome in the saved report, the run history and the metrics file.
save_last_cleanup_report() {
  write_last_report_file
  append_run_history
  write_cleanup_metrics
}

# Print the first matching command-line PID outside this run.
# The whole ancestry is excluded, not just our own PID: an invoking shell, wrapper
# script or scheduler carries our arguments in its command line too, so matching one
# of those would block every target forever while nothing is actually running.
_first_external_cmdline_pid() {
  local pids="$1" pid ancestry=" "
  # Seed from $$, not $BASHPID: at script level the two are equal, so seeding with
  # BASHPID would make the first loop test fail and the walk never start.
  pid=$$
  while [[ -n "$pid" && "$pid" != 0 && "$ancestry" != *" $pid "* ]]; do
    ancestry+="$pid "
    # Read PPid from status rather than stat: a comm containing spaces or parens
    # shifts stat's positional fields and would give the wrong parent.
    pid=$(awk '/^PPid:/{print $2}' "/proc/$pid/status" 2>/dev/null)
  done
  # Differs from $$ only inside a subshell, so add it after the walk.
  ancestry+="$BASHPID "

  while read -r pid; do
    [[ -z "$pid" ]] && continue
    # A process that has already exited cannot be the application running, and the
    # match set routinely contains short-lived helpers (pgrep itself, subshells).
    [[ -d "/proc/$pid" ]] || continue
    [[ "$ancestry" == *" $pid "* ]] && continue
    _is_own_descendant "$pid" && continue
    printf '%s\n' "$pid"
    return 0
  done <<< "$pids"
  return 1
}

# True when PID sits below this run in the process tree. A subshell or helper we
# spawned inherits our arguments, so it can match our own pattern; it is never the
# application we are guarding against. Bounded so a malformed /proc cannot loop.
_is_own_descendant() {
  local pid="$1" hops=0
  while [[ -n "$pid" && "$pid" != 0 && "$hops" -lt 32 ]]; do
    [[ "$pid" == "$$" ]] && return 0
    pid=$(awk '/^PPid:/{print $2}' "/proc/$pid/status" 2>/dev/null)
    hops=$((hops + 1))
  done
  return 1
}

# True when NAME is longer than the 15 bytes the kernel keeps of a process name.
_process_name_over_comm_limit() {
  local LC_ALL=C
  (( ${#1} > 15 ))
}

# True when VALUE contains any byte outside 7-bit ASCII.
_has_non_ascii_bytes() {
  local LC_ALL=C
  [[ "$1" == *[![:ascii:]]* ]]
}

_has_ascii_control_bytes() {
  local LC_ALL=C
  [[ "$1" == *[[:cntrl:]]* ]]
}

# True when the active LC_CTYPE decodes UTF-8. procps-ng rewrites /proc bytes it
# cannot decode in LC_CTYPE to '?', so non-ASCII patterns silently miss outside
# a UTF-8 locale.
_ctype_is_utf8() {
  if command -v locale >/dev/null 2>&1; then
    local charmap
    charmap=$(locale charmap 2>/dev/null || true)
    [[ "$charmap" == "UTF-8" || "$charmap" == "utf-8" || "$charmap" == "UTF8" || "$charmap" == "utf8" ]]
    return
  fi
  local ctype="${LC_ALL:-${LC_CTYPE:-${LANG:-}}}"
  case "$ctype" in
    [Uu][Tt][Ff]-8|[Uu][Tt][Ff]8|*.[Uu][Tt][Ff]-8|*.[Uu][Tt][Ff]-8@*|*.[Uu][Tt][Ff]8|*.[Uu][Tt][Ff]8@*)
      local probe=$'\xe2\x82\xac'
      (( ${#probe} == 1 ))
      return
      ;;
  esac
  return 1
}

# pgrep -x pattern for a name the kernel cut at 15 bytes: the longest prefix of
# whole characters that fits, plus ".*" only when that prefix is shorter than 15
# bytes, for the partial character the kernel kept after it.
_process_comm_pattern_to() {
  local prefix="$2"
  while _process_name_over_comm_limit "$prefix"; do
    prefix="${prefix%?}"
  done
  local LC_ALL=C
  if (( ${#prefix} < 15 )); then
    printf -v "$1" '%s.*' "$prefix"
  else
    printf -v "$1" '%s' "$prefix"
  fi
}

# A comm pattern must cover the whole name. Preserve the user's ERE grouping.
_process_field_matches() {
  local field="$1" pattern="$2" value="$3"
  [[ "$value" =~ $pattern ]] && [[ "$field" == cmdline || "${BASH_REMATCH[0]}" == "$value" ]]
}

# pgrep escapes control bytes and can omit unreadable processes from its output.
# Inspect the PID directories directly so an incomplete read cannot establish idle.
_match_process_bytes() {
  local IFS=' ' field="$1" pattern="$2" pids pid value status=1
  local -x LC_ALL="${LC_ALL:-${LC_CTYPE:-${LANG:-C}}}" 2>/dev/null
  local -a fields
  command -v pgrep >/dev/null 2>&1 || return 2
  # A glob, not find: find reports PID directories that vanish during the walk
  # as errors, so on a busy host the listing itself would read as unknown.
  pids=$(printf '%s\n' /proc/[0123456789]*)
  while IFS= read -r pid; do
    pid=${pid#/proc/}
    [[ "$pid" =~ ^[0123456789]+$ ]] || return 2
    # Bash can hold each argument verbatim. Check the reader's exit status
    # separately because mapfile treats a read error like EOF.
    LC_ALL=C mapfile -d '' -t fields < <(cat -- "/proc/$pid/$field" 2>/dev/null) || return 2
    if ! wait "$!"; then
      [[ ! -d "/proc/$pid" ]] || status=2
      continue
    fi
    value="${fields[*]}"
    # procfs adds one LF to comm. cmdline arguments are joined by one space.
    if [[ "$field" == comm ]]; then value="${value%$'\n'}"; fi
    _process_field_matches "$field" "$pattern" "$value" || {
      (( $? == 1 )) || return 2
      # Preserve locale character classes on text. Retry undecodable input as bytes.
      [[ "$value" =~ ^[[:print:][:cntrl:]]*$ && "$pattern" =~ ^[[:print:][:cntrl:]]+$ ]] && continue
      LC_ALL=C _process_field_matches "$field" "$pattern" "$value" || {
        (( $? == 1 )) && continue
        return 2
      }
    }
    if [[ "$field" == cmdline ]]; then
      _first_external_cmdline_pid "$pid" && return 0
    else
      printf '%s\n' "$pid"
      return 0
    fi
  done <<< "$pids"
  return "$status"
}

# Query one CHECK_PROCESSES token and print matching PID(s).
_query_process_token() {
  local pattern="$1" field=comm pids ere_meta='*[][\\(){}*+?|^$]*'
  if [[ "$pattern" == cmdline:* ]]; then
    field=cmdline
    trim_to pattern "${pattern#cmdline:}"
  fi

  if _has_ascii_control_bytes "$pattern"; then
    _match_process_bytes "$field" "$pattern"
    return
  fi
  if _has_non_ascii_bytes "$pattern"; then
    # pgrep sets all locale categories together. An unavailable sibling
    # category must not silently drop a UTF-8 process check back to C.
    local -x LC_ALL="${LC_ALL:-${LC_CTYPE:-${LANG:-C}}}" 2>/dev/null
    _ctype_is_utf8 && [[ "$pattern" =~ ^[[:print:]]+$ ]] || return 2
  fi
  if [[ "$field" == cmdline ]]; then
    pids=$(pgrep -f -- "$pattern" 2>/dev/null) || return $?
    _first_external_cmdline_pid "$pids"
  else
    # Truncate only a plain name to its kernel comm length. Regex patterns pass through;
    # '.' counts as plain because it is common in names and matches itself.
    # shellcheck disable=SC2053
    if [[ "$pattern" != $ere_meta ]] && _process_name_over_comm_limit "$pattern"; then
      _process_comm_pattern_to pattern "$pattern"
    fi
    pgrep -x -- "$pattern" 2>/dev/null
  fi
}

# Print the token and optional PID on separate lines; return 0 active, 1 idle, 2 unknown.
is_process_running() {
  local procs="$1"
  if [[ -z "$procs" ]]; then
    return 1
  fi
  
  # Split with read, not an unquoted expansion: word splitting would also
  # pathname-expand each token against the current directory, so a pattern such
  # as "app*" could turn into a stray file name and silently miss the process.
  local proc pid query_status
  local -a proc_list
  IFS=',' read -r -a proc_list <<< "$procs"
  for proc in "${proc_list[@]}"; do
    trim_to proc "$proc"
    query_status=0
    pid=$(_query_process_token "$proc") || query_status=$?
    case "$query_status" in
      0) printf '%s\n' "$proc" "${pid%%$'\n'*}"; return 0 ;;
      1) ;;
      *) printf '%s\n' "$proc"; return 2 ;;
    esac
  done
  return 1
}

# Sum the sizes of NUL-terminated `du -0` records on stdin. Bash, not awk: only
# gawk honours a NUL record separator; mawk takes the NUL string as an empty RS.
sum_du0_records() {
  local size _rest total=0 read_rc=0
  while read_rc=0; IFS=$'\t' read -r -d '' size _rest || read_rc=$?; (( read_rc == 0 )); do
    [[ "$size" =~ ^[0123456789]+$ ]] && total=$(( total + 10#$size ))
  done
  (( read_rc <= 128 )) || return 1
  printf '%s\n' "$total"
}

risk_to_int() {
  local _rti_val=""
  if _risk_to_int_to _rti_val "$1"; then
    printf '%s\n' "$_rti_val"
    return 0
  fi
  printf '%b%s%b\n' "$RED" "${2:-}Error: Unknown risk level '$1'. Valid levels are: safe, medium, danger." "$NC" >&2
  exit 1
}

# Single source of truth: map each predefined action to the binary its execution
# arm actually invokes. This is the binary the safe-degradation guard checks --
# note paccache ships separately from pacman (in pacman-contrib), so checking the
# package manager alone would not catch a missing paccache. New actions extend
# exactly this one structure (empty for an unknown token).
action_required_binary() {
  case "${1#action:}" in
    paccache_keep1|paccache_keep2|paccache_keep3) echo "paccache" ;;
    pacman_clean) echo "pacman" ;;
    apt_clean) echo "apt-get" ;;
    dnf_clean) echo "dnf" ;;
    zypper_clean) echo "zypper" ;;
    apk_clean) echo "apk" ;;
    uv_cache_prune) echo "uv" ;;
    pnpm_store_prune) echo "pnpm" ;;
    hf_cache_prune) echo "hf" ;;
    nix_store_gc) echo "nix-store" ;;
    flatpak_unused) echo "flatpak" ;;
    trash_expire) echo "" ;;
    *) echo "" ;;
  esac
}

# True when a predefined action runs as the invoking user without sudo.
action_is_user_level() {
  case "${1:-}" in
    action:uv_cache_prune|action:pnpm_store_prune|action:hf_cache_prune|action:nix_store_gc|action:flatpak_unused|action:trash_expire) return 0 ;;
    *) return 1 ;;
  esac
}

# Run one predefined action command, bounded by --action-timeout when it is set.
# sudo stays inside the wrapped command. ACTION_TIMED_OUT reports timeout(1)'s
# 124 (stopped by TERM) or 137 (killed after the grace period).
ACTION_TIMED_OUT=false
# Microseconds since the epoch. EPOCHREALTIME needs bash 5 (its radix is a comma
# under tr_TR, hence digits only); bash 4.4 falls back to GNU date.
now_us() {
  if [[ -n "${EPOCHREALTIME:-}" ]]; then
    printf '%s' "${EPOCHREALTIME//[!0-9]/}"
  else
    date +%s%6N
  fi
}
run_action() {
  ACTION_TIMED_OUT=false
  if [[ -z "$ACTION_TIMEOUT" || "$ACTION_TIMEOUT" == 0 ]]; then
    "$@" 9>&- 8>&- 7<&- 6<&-
    return
  fi
  local rc=0 started elapsed_us elapsed_s
  started=$(now_us)
  local -a timeout_args=(--kill-after=10 "$ACTION_TIMEOUT")
  if [[ "$1" == trash_expire_run ]]; then
    shift
    timed_trash_expire "$@" "${timeout_args[@]}" 9>&- 8>&- 7<&- 6<&- || rc=$?
    # On a terminal Ctrl-C went to the expiry job's process group.
    if [[ "$rc" -eq 130 && -t 0 ]]; then handle_cleanup_signal SIGINT 130; fi
  else
    # On a terminal, stay in its process group so Ctrl-C still reaches the action.
    [[ -t 0 ]] && timeout_args=(--foreground "${timeout_args[@]}")
    timeout "${timeout_args[@]}" "$@" 9>&- 8>&- 7<&- 6<&- || rc=$?
  fi
  # 124/137 also come from an action's own status or an unrelated SIGKILL (OOM).
  # Microseconds: whole SECONDS ticks would call a 0.6 s exit a 1 s timeout.
  # Compare whole elapsed seconds as decimal text so large ACTION_TIMEOUT values
  # never overflow ACTION_TIMEOUT * 1000000 in 64-bit shell arithmetic.
  elapsed_us=$(( $(now_us) - started ))
  (( elapsed_us < 0 )) && elapsed_us=0
  elapsed_s=$(( elapsed_us / 1000000 ))
  # shellcheck disable=SC2071
  if [[ ( "$rc" -eq 124 || "$rc" -eq 137 ) ]] && \
     [[ ${#elapsed_s} -gt ${#ACTION_TIMEOUT} || \
        ( ${#elapsed_s} -eq ${#ACTION_TIMEOUT} && ( "$elapsed_s" > "$ACTION_TIMEOUT" || "$elapsed_s" == "$ACTION_TIMEOUT" ) ) ]]; then
    ACTION_TIMED_OUT=true
  fi
  return "$rc"
}

action_display_command() {
  case "${1:-}" in
    action:uv_cache_prune) echo "uv cache prune" ;;
    action:pnpm_store_prune) echo "pnpm store prune" ;;
    action:hf_cache_prune) echo "hf cache prune --yes" ;;
    action:nix_store_gc) echo "nix-store --gc" ;;
    action:flatpak_unused) echo "flatpak uninstall --user --unused --assumeyes --noninteractive" ;;
    action:trash_expire) echo "built-in FreeDesktop Trash expiry (by DeletionDate)" ;;
    *) echo "" ;;
  esac
}

# Validate FreeDesktop Trash DeletionDate (YYYY-MM-DDThh:mm:ss) without forking.
_trash_valid_deletion_date() {
  local val="$1"
  [[ "$val" =~ ^([0123456789]{4})-([0123456789]{2})-([0123456789]{2})T([0123456789]{2}):([0123456789]{2}):([0123456789]{2})$ ]] || return 1
  local y=$((10#${BASH_REMATCH[1]}))
  local m=$((10#${BASH_REMATCH[2]}))
  local d=$((10#${BASH_REMATCH[3]}))
  local H=$((10#${BASH_REMATCH[4]}))
  local M=$((10#${BASH_REMATCH[5]}))
  local S=$((10#${BASH_REMATCH[6]}))
  (( m >= 1 && m <= 12 && d >= 1 && H <= 23 && M <= 59 && S <= 59 )) || return 1
  local max_d=31
  case "$m" in
    4|6|9|11) max_d=30 ;;
    2)
      if (( (y % 4 == 0 && y % 100 != 0) || y % 400 == 0 )); then
        max_d=29
      else
        max_d=28
      fi
      ;;
  esac
  (( d <= max_d ))
}

# Check a .trashinfo date against the optional cutoff. Mutating callers also
# request a snapshot to compare at removal.
_trash_check_info() {
  local info_file="$1" cutoff_num="$2"
  [[ ! -L "$info_file" && -f "$info_file" && -O "$info_file" && -r "$info_file" ]] || return 1
  local line in_section=false val del_num identity
  # The pathname test inside the loop only compares it with the open file.
  # shellcheck disable=SC2094
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    if [[ "$line" == "[Trash Info]" ]]; then
      in_section=true
    elif [[ "$line" == "["* ]]; then
      in_section=false
    elif [[ "$in_section" == true && "$line" == DeletionDate=* ]]; then
      val="${line#DeletionDate=}"
      _trash_valid_deletion_date "$val" || return 1
      if [[ -n "$cutoff_num" ]]; then
        # Numeric comparison avoids locale-dependent collation.
        del_num=${val//[!0123456789]/}
        (( 10#$del_num < 10#$cutoff_num )) || return 1
      fi
      if [[ -n "${3:-}" ]]; then
        local -n _tci_snapshot="$3"
        # stat - identifies the open file whose date we read.
        identity=$(stat -c '%d:%i:%w' -- - 2>/dev/null) || return 1
        [[ -n "$identity" && -f /dev/stdin && -O /dev/stdin && ! -L "$info_file" && "$info_file" -ef /dev/stdin ]] || return 1
        _tci_snapshot="$identity|$val"
      fi
      return 0
    fi
  done < "$info_file"
  return 1
}

_trash_info_unchanged() {
  local current
  _trash_check_info "$1" "" current && [[ "$current" == "$2" ]]
}

# Refuse symlinked, non-directory, unreadable/unsearchable, or non-user-owned
# Trash/info/files roots before inspecting or deleting (FreeDesktop Trash spec).
# Returns: 0 ok, 2 symlink refusal, 1 invalid/unreadable/unowned directory layout.
_trash_validate_dir() {
  local trash_dir="$1"
  local -n _tvd_bad="$2"
  _tvd_bad=""
  local info_dir="$trash_dir/info" files_dir="$trash_dir/files"
  if [[ -L "$trash_dir" ]]; then
    _tvd_bad="$trash_dir"
    return 2
  fi
  if [[ ! -d "$trash_dir" || ! -r "$trash_dir" || ! -x "$trash_dir" || ! -O "$trash_dir" ]]; then
    _tvd_bad="$trash_dir"
    return 1
  fi
  if [[ -L "$info_dir" ]]; then
    _tvd_bad="$info_dir"
    return 2
  fi
  if [[ -L "$files_dir" ]]; then
    _tvd_bad="$files_dir"
    return 2
  fi
  if [[ -e "$info_dir" ]] && { [[ ! -d "$info_dir" || ! -r "$info_dir" || ! -x "$info_dir" || ! -O "$info_dir" ]]; }; then
    _tvd_bad="$info_dir"
    return 1
  fi
  if [[ -e "$files_dir" ]] && { [[ ! -d "$files_dir" || ! -r "$files_dir" || ! -x "$files_dir" || ! -O "$files_dir" ]]; }; then
    _tvd_bad="$files_dir"
    return 1
  fi
  return 0
}

# Collect expired .trashinfo files and their matching files/<name> paths into nameref arrays.
# Compute the cutoff once. Only a mutating run requests per-entry snapshots.
_trash_collect_expired() {
  local trash_dir="$1" age_days="$2"
  local -n _tce_infos="$3"
  local -n _tce_payloads="$4"
  local -n _tce_bad="$5"
  _tce_infos=()
  _tce_payloads=()
  _tce_bad=""
  local snapshot snapshot_out=""
  if [[ -n "${6:-}" ]]; then
    local -n _tce_snapshots="$6"
    _tce_snapshots=()
    snapshot_out=snapshot
  fi
  local val_rc=0
  _trash_validate_dir "$trash_dir" _tce_bad || val_rc=$?
  [[ "$val_rc" -ne 0 ]] && return "$val_rc"

  local info_dir="$trash_dir/info" files_dir="$trash_dir/files"
  [[ ! -d "$info_dir" ]] && return 0

  local clean_age="${age_days#"${age_days%%[!0]*}"}"
  if [[ -z "$clean_age" || ! "$clean_age" =~ ^[0123456789]+$ ]]; then
    _tce_bad="$trash_dir"
    return 1
  fi
  # Above 99,999 days (~273 years) predates every valid Trash entry; avoid date(1) overflow.
  if [[ ${#clean_age} -gt 5 ]]; then
    return 0
  fi
  local cutoff=""
  if ! cutoff=$(date -d "${clean_age} days ago" '+%Y-%m-%dT%H:%M:%S' 2>/dev/null) \
     || ! _trash_valid_deletion_date "$cutoff"; then
    _tce_bad="$trash_dir"
    return 1
  fi

  local cutoff_num=${cutoff//[!0123456789]/}
  local had_nullglob=0 had_dotglob=0
  shopt -q nullglob && had_nullglob=1
  shopt -q dotglob && had_dotglob=1
  shopt -s nullglob dotglob
  local -a _tc_candidates=("$info_dir"/*.trashinfo)
  (( had_nullglob )) || shopt -u nullglob
  (( had_dotglob )) || shopt -u dotglob

  local info_file base entry_name
  for info_file in "${_tc_candidates[@]}"; do
    base="${info_file##*/}"
    entry_name="${base%.trashinfo}"
    if [[ -z "$entry_name" || "$entry_name" == "." || "$entry_name" == ".." || "$entry_name" == */* ]]; then
      continue
    fi
    _trash_check_info "$info_file" "$cutoff_num" "$snapshot_out" || continue
    _tce_infos+=("$info_file")
    _tce_payloads+=("$files_dir/$entry_name")
    if [[ -n "$snapshot_out" ]]; then
      _tce_snapshots+=("$snapshot")
    fi
  done
  return 0
}

# Keep each path's share of the batch so skipped entries receive no credit.
_trash_measure_paths_to() {
  local -n _tmp_sizes="$1"
  shift
  _tmp_sizes=()
  [[ $# -eq 0 ]] && return 0
  local record size path read_rc=0
  while read_rc=0; IFS= read -r -d '' record || read_rc=$?; (( read_rc == 0 )); do
    [[ -n "$record" ]] || return 0 # End marker from a successful du.
    size=${record%%$'\t'*}
    path=${record#*$'\t'}
    [[ "$size" =~ ^[0123456789]+$ && "$path" != "$record" && -n "$path" ]] || return 1
    _tmp_sizes["$path"]="$size"
  done < <(printf '%s\0' "$@" | du -sb -0 --files0-from=- 2>/dev/null && printf '\0')
  return 1
}

trash_expire_preview() {
  local trash_dir="$1" age_days="$2"
  local -n _tep_count="$3"
  local -n _tep_bytes="$4"
  local -n _tep_bad="$5"
  _tep_count=0
  _tep_bytes=0
  _tep_bad=""
  local -a _tep_infos=() _tep_payloads=() _tep_du_paths=()
  local rc=0 i payload
  _trash_collect_expired "$trash_dir" "$age_days" _tep_infos _tep_payloads _tep_bad || rc=$?
  [[ "$rc" -ne 0 ]] && return "$rc"
  _tep_count=${#_tep_infos[@]}
  [[ "$_tep_count" -eq 0 ]] && return 0
  for i in "${!_tep_infos[@]}"; do
    _tep_du_paths+=("${_tep_infos[$i]}")
    payload="${_tep_payloads[$i]}"
    if [[ -L "$payload" || -e "$payload" ]]; then
      _tep_du_paths+=("$payload")
    fi
  done
  local -A sizes=()
  local size
  _trash_measure_paths_to sizes "${_tep_du_paths[@]}" || return 3
  for size in "${sizes[@]}"; do
    _tep_bytes=$((_tep_bytes + 10#$size))
  done
}

trash_expire_run() {
  local trash_dir="$1" age_days="$2"
  local -n _ter_bytes="$3"
  _ter_bytes=0
  local -a _ter_infos=() _ter_payloads=() _ter_du_paths=() _ter_snapshots=() rm_args=()
  local rc=0 bad_path="" i info_file payload snapshot had_error=false
  _trash_collect_expired "$trash_dir" "$age_days" _ter_infos _ter_payloads bad_path _ter_snapshots || rc=$?
  if [[ "$rc" -eq 2 ]]; then
    printf '  %b%s%b\n' "$RED" "Error: Refusing to expire trash: '$bad_path' is a symlink." "$NC" >&2
    return 1
  elif [[ "$rc" -ne 0 ]]; then
    printf '  %b%s%b\n' "$RED" "Error: Refusing to expire trash: invalid trash directory '$bad_path'." "$NC" >&2
    return 1
  fi
  [[ ${#_ter_infos[@]} -eq 0 ]] && return 0
  for i in "${!_ter_infos[@]}"; do
    _ter_du_paths+=("${_ter_infos[$i]}")
    payload="${_ter_payloads[$i]}"
    if [[ -L "$payload" || -e "$payload" ]]; then
      _ter_du_paths+=("$payload")
    fi
  done
  local -A sizes=()
  local removed_bytes=0
  if ! _trash_measure_paths_to sizes "${_ter_du_paths[@]}"; then
    printf "  Error: Incomplete size scan for '%s'.\n" "$trash_dir" >&2
    return 1
  fi
  check_tree_mounts false "$trash_dir" contents >&2 || return 1
  for i in "${!_ter_infos[@]}"; do
    info_file="${_ter_infos[$i]}"
    payload="${_ter_payloads[$i]}"
    snapshot="${_ter_snapshots[$i]}"
    # Re-check the trash layout so an unsearchable or replaced files/ never
    # makes a payload look absent and strand it without its .trashinfo.
    if ! _trash_validate_dir "$trash_dir" bad_path; then
      had_error=true
      continue
    fi
    if [[ -L "$payload" || -e "$payload" ]]; then
      rm_args=(-f)
      if [[ ! -L "$payload" ]]; then
        _trash_info_unchanged "$info_file" "$snapshot" || continue
        if ! prepare_tree_removal false "$payload"; then
          had_error=true
          continue
        fi
        rm_args=(-rf --one-file-system)
      fi
      _trash_info_unchanged "$info_file" "$snapshot" || continue
      if ! rm "${rm_args[@]}" -- "$payload"; then
        had_error=true
        continue
      fi
      removed_bytes=$((removed_bytes + 10#${sizes["$payload"]:-0}))
      if ! _trash_validate_dir "$trash_dir" bad_path; then
        had_error=true
        continue
      fi
    fi
    # The desktop can re-trash this name even between the two unlinks.
    [[ -L "$payload" || -e "$payload" ]] && continue
    _trash_info_unchanged "$info_file" "$snapshot" || continue
    if ! rm -f -- "$info_file"; then
      had_error=true
    else
      removed_bytes=$((removed_bytes + 10#${sizes["$info_file"]:-0}))
    fi
  done
  if [[ "$had_error" == true ]]; then
    return 1
  fi
  _ter_bytes="$removed_bytes"
  return 0
}

# timeout(1) needs an executable. Give its Bash worker just the expiry functions
# and pass the target as an argument. Only a successful worker publishes bytes.
timed_trash_expire() {
  local trash_dir="$1" age_days="$2"
  local -n _tte_bytes="$3"
  shift 3
  _tte_bytes=$(
    export -f trash_expire_run _trash_collect_expired _trash_validate_dir _trash_check_info \
      _trash_valid_deletion_date _trash_info_unchanged _trash_measure_paths_to \
      check_tree_mounts path_is_real_dir with_sudo prepare_tree_removal || exit 1
    export RED NC
    # Give the whole worker group both terminal interrupts and deadline signals.
    [[ -t 0 ]] && set -m
    # The worker expands its own positional parameters and byte count.
    # shellcheck disable=SC2016
    BASH_ENV='' timeout "$@" "$BASH" -uo pipefail -c '
      set +m
      trap "exit 130" INT
      trap "exit 143" TERM
      trash_expire_run "$1" "$2" bytes >&2 && printf "%s\n" "$bytes"
    ' trash-expire "$trash_dir" "$age_days"
  ) || return "$?"
  [[ "$_tte_bytes" =~ ^(0|[123456789][0123456789]*)$ ]]
}

# Free space in bytes on the filesystem holding PATH.
# Prints nothing when df fails or yields no integer, so a failed probe is not 0 free.
get_fs_avail_bytes() {
  local avail
  avail=$(with_sudo "${2:-false}" df -B1 --output=avail -- "$1" 2>/dev/null |
    awk 'NR>1 && $1 ~ /^[0-9]+$/ {v=$1} END {print v}') || return 0
  if [[ "$avail" =~ ^0*([0123456789]+)$ ]]; then
    printf '%s\n' "${BASH_REMATCH[1]}"
  fi
}

# Preflight: probe the GNU-coreutils behaviors this tool depends on (du -sb,
# stat -c, find -print0/-quit, GNU realpath, mv -T) against a throwaway temp path.
# Returns 0 if all pass, 1 if a probe failed, 2 if mktemp -d could not create
# the probe directory (the userland is then unverified, not known non-GNU).
# No side effects beyond a self-cleaned temp dir.
check_gnu_userland() {
  local probe_dir probe_file ok=0
  probe_dir=$(mktemp -d 2>/dev/null) || return 2
  probe_file="$probe_dir/probe"
  : > "$probe_file"
  du -sb "$probe_file" >/dev/null 2>&1 || ok=1
  stat -c '%u' "$probe_file" >/dev/null 2>&1 || ok=1
  find "$probe_dir" -print0 -quit >/dev/null 2>&1 || ok=1
  realpath "$probe_file" >/dev/null 2>&1 || ok=1
  # Last: it moves the probe. State files are published with mv -T.
  mv -fT -- "$probe_file" "$probe_dir/moved" >/dev/null 2>&1 || ok=1
  rm -rf "$probe_dir"
  return "$ok"
}

_json_str_or_null() {
  local present="$1" val="$2" esc=""
  if [[ "$present" != true ]]; then
    printf 'null'
  else
    json_escape "$val" esc
    printf '"%s"' "$esc"
  fi
}

# Explicit selections leave CONFIG_CANDIDATES empty. Only discovery populates it.
resolve_config_source() {
  local cfg_path="$1" out_var="$2"
  local -a cfg_labels=(XDG /etc checkout)
  local i resolved_src="explicit"
  for i in "${!CONFIG_CANDIDATES[@]}"; do
    if [[ "$cfg_path" == "${CONFIG_CANDIDATES[i]}" ]]; then
      resolved_src="${cfg_labels[i]}"
      break
    fi
  done
  printf -v "$out_var" '%s' "$resolved_src"
}

run_check_config() {
  if [[ "$JSON_OUTPUT" != true ]]; then
    validate_config_file
    return $?
  fi

  local cfg_source="explicit" valid_json="false" status_str="ok"
  local targets_cnt=0 protect_cnt=0 rc=0
  local has_err=false err_msg="" err_file="" err_line="" has_err_file=false has_err_line=false
  local -a include_list=() searched_list=("${CHECK_CONFIG_SEARCHED[@]}")
  local item first=true esc="" err_line_json="null"

  resolve_config_source "$CONFIG_FILE" cfg_source || return 1

  if [[ "$CHECK_CONFIG_PRE_STATUS" == "not_found" || "$CHECK_CONFIG_PRE_STATUS" == "not_readable" ]]; then
    status_str="$CHECK_CONFIG_PRE_STATUS"
    has_err=true
    err_msg="$CHECK_CONFIG_PRE_ERROR"
    has_err_file=true
    err_file="$CONFIG_FILE"
    rc=1
  else
    _CFG_SUPPRESS_STDERR=true
    if validate_config_file >/dev/null; then
      valid_json="true"
      status_str="ok"
      targets_cnt="${_CFG_LAST_TARGET_COUNT:-0}"
      protect_cnt="${_CFG_LAST_PROTECT_COUNT:-0}"
    else
      status_str="invalid"
      has_err=true
      err_msg="$_CFG_LAST_ERROR"
      err_file="${_CFG_LAST_ERROR_FILE:-$CONFIG_FILE}"
      has_err_file=true
      if [[ -n "$_CFG_LAST_ERROR_LINE" && "$_CFG_LAST_ERROR_LINE" =~ ^[0-9]+$ ]]; then
        has_err_line=true
        err_line="$_CFG_LAST_ERROR_LINE"
      fi
      rc=1
    fi
    _CFG_SUPPRESS_STDERR=false
    include_list=("${_CFG_WALKED_FILES[@]}")
  fi

  [[ "$has_err_line" == true ]] && err_line_json="$err_line"
  printf '{"valid":%s,"status":"%s","config_file":"%s","source":"%s","targets_count":%d,"protect_count":%d,"include_files":[' \
    "$valid_json" "$status_str" "$(json_escape "$CONFIG_FILE")" "$(json_escape "$cfg_source")" "$targets_cnt" "$protect_cnt"
  first=true
  for item in "${include_list[@]}"; do
    [[ "$first" == true ]] || printf ','
    first=false
    json_escape "$item" esc
    printf '"%s"' "$esc"
  done
  printf '],"searched":['
  first=true
  for item in "${searched_list[@]}"; do
    [[ "$first" == true ]] || printf ','
    first=false
    json_escape "$item" esc
    printf '"%s"' "$esc"
  done
  printf '],"error":%s,"error_file":%s,"error_line":%s}\n' \
    "$(_json_str_or_null "$has_err" "$err_msg")" \
    "$(_json_str_or_null "$has_err_file" "$err_file")" \
    "$err_line_json"
  return "$rc"
}

# Read-only mirror of write_metrics_textfile's path checks; creates nothing.
_metrics_textfile_path_usable() {
  local metrics_file="$1" metrics_dir physical_dir
  [[ "$metrics_file" == /* && "$metrics_file" != *$'\n'* && "$metrics_file" != */ ]] || return 1
  [[ ! -L "$metrics_file" && ! -d "$metrics_file" ]] || return 1
  metrics_dir=$(dirname -- "$metrics_file") || return 1
  # mktemp in the directory needs write and search permission.
  [[ ! -L "$metrics_dir" && -d "$metrics_dir" && -w "$metrics_dir" && -x "$metrics_dir" ]] || return 1
  physical_dir=$(realpath -e -- "$metrics_dir" 2>/dev/null && printf '.') || return 1
  physical_dir=${physical_dir%$'\n.'}
  check_output_state_path "${physical_dir%/}/${metrics_file##*/}" "metrics" 2>/dev/null
}

# Collect startup-fatal and env-audit scheduler problems from an associative array
# of LINUX_CLEANER_* variables (decoded by read_systemd_env_file),
# an optional array of unknown LINUX_CLEANER_* keys, and the probed timeout/flock
# availability booleans into _out_problems.
# Shared by daily_timer_plan and monitor.env in run_doctor. The optional 7th
# argument names the unit (clean or monitor) whose metrics key is checked.
_collect_scheduler_env_problems() {
  local -n _sched_vars="$1"
  local _cfg_base="$2"
  local -n _out_problems="$3"
  local _timeout_avail="${5:-true}"
  local _flock_avail="${6:-true}"

  local _risk="${_sched_vars[LINUX_CLEANER_RISK]:-}"
  local _cfg="${_sched_vars[LINUX_CLEANER_CONFIG]:-}"
  local _only="${_sched_vars[LINUX_CLEANER_ONLY_PATH]:-}"
  local _exclude_path="${_sched_vars[LINUX_CLEANER_EXCLUDE_PATH]:-}"
  local _exclude_from="${_sched_vars[LINUX_CLEANER_EXCLUDE_FROM]:-}"
  local _only_tgt="${_sched_vars[LINUX_CLEANER_ONLY_TARGET]:-}"
  local _only_tgt_exact="${_sched_vars[LINUX_CLEANER_ONLY_TARGET_EXACT]:-}"
  local _retry_failed="${_sched_vars[LINUX_CLEANER_RETRY_FAILED]:-}"
  local _excl_tgt="${_sched_vars[LINUX_CLEANER_EXCLUDE_TARGET]:-}"
  local _excl_tgt_exact="${_sched_vars[LINUX_CLEANER_EXCLUDE_TARGET_EXACT]:-}"
  local _keep="${_sched_vars[LINUX_CLEANER_TRASH_KEEP_DAYS]:-}"
  local _max_size="${_sched_vars[LINUX_CLEANER_TRASH_MAX_SIZE]:-}"
  local _keep_latest="${_sched_vars[LINUX_CLEANER_TRASH_KEEP_LATEST]:-}"
  local _trash_free_goal="${_sched_vars[LINUX_CLEANER_TRASH_FREE_GOAL]:-}"
  local _log="${_sched_vars[LINUX_CLEANER_LOG]:-}"
  local _log_max_size="${_sched_vars[LINUX_CLEANER_LOG_MAX_SIZE]:-}"
  local _log_format="${_sched_vars[LINUX_CLEANER_LOG_FORMAT]:-}"
  local _min_reclaim="${_sched_vars[LINUX_CLEANER_MIN_RECLAIM]:-}"
  local _max_reclaim="${_sched_vars[LINUX_CLEANER_MAX_RECLAIM]:-}"
  local _min_free="${_sched_vars[LINUX_CLEANER_MIN_FREE]:-}"
  local _min_free_path="${_sched_vars[LINUX_CLEANER_MIN_FREE_PATH]:-}"
  local _free_goal="${_sched_vars[LINUX_CLEANER_FREE_GOAL]:-}"
  local _min_interval="${_sched_vars[LINUX_CLEANER_MIN_INTERVAL]:-}"
  local _min_age="${_sched_vars[LINUX_CLEANER_MIN_AGE]:-}"
  local _action_timeout="${_sched_vars[LINUX_CLEANER_ACTION_TIMEOUT]:-}"
  local _max_duration="${_sched_vars[LINUX_CLEANER_MAX_DURATION]:-}"
  local _lock_wait="${_sched_vars[LINUX_CLEANER_LOCK_WAIT]:-}"
  local -a _sched_pats=()

  if [[ -n "$_risk" ]] && ! _risk_to_int_to "" "$_risk"; then
    _out_problems+=("invalid risk")
  fi
  # The clean run refuses --only-path together with --trash-keep-days, --trash-max-size, --trash-keep-latest, or --trash-free-goal.
  if [[ -n "$_only" && -n "$_keep" ]]; then
    _out_problems+=("only-path with keep-days")
  fi
  if [[ -n "$_keep" && ! "$_keep" =~ ^[0123456789]+$ ]]; then
    _out_problems+=("invalid keep-days")
  fi
  if [[ -n "$_max_size" ]]; then
    if [[ -n "$_only" ]]; then
      _out_problems+=("only-path with trash-max-size")
    fi
    if ! parse_size_bytes "$_max_size" >/dev/null 2>&1; then
      _out_problems+=("invalid trash-max-size")
    fi
  fi
  if [[ -n "$_keep_latest" ]]; then
    if [[ -n "$_only" ]]; then
      _out_problems+=("only-path with trash-keep-latest")
    fi
    if [[ ! "$_keep_latest" =~ ^[0123456789]+$ || -z "${_keep_latest#"${_keep_latest%%[!0]*}"}" ]]; then
      _out_problems+=("invalid trash-keep-latest")
    fi
  fi
  if [[ -n "$_trash_free_goal" ]]; then
    if [[ -n "$_only" ]]; then
      _out_problems+=("only-path with trash-free-goal")
    fi
    if ! parse_size_bytes "$_trash_free_goal" >/dev/null 2>&1; then
      _out_problems+=("invalid trash-free-goal")
    fi
  fi
  if [[ -n "$_only" ]] && { [[ "$_only" != /* || "$_only" == *$'\n'* ]] || ! resolve_existing_path "$_only"; }; then
    _out_problems+=("invalid only-path")
  fi
  if [[ -n "$_exclude_path" ]] && { [[ "$_exclude_path" != /* || "$_exclude_path" == *$'\n'* ]] || ! resolve_existing_path "$_exclude_path"; }; then
    _out_problems+=("invalid exclude-path")
  fi
  if [[ -n "$_exclude_from" ]]; then
    local _excl_path="$_exclude_from"
    [[ "$_excl_path" == /* ]] || _excl_path="$_cfg_base/$_excl_path"
    if [[ "$_excl_path" == *$'\n'* || ! -f "$_excl_path" || ! -r "$_excl_path" ]]; then
      _out_problems+=("exclude-from not readable")
    elif ! (EXCLUDE_FROM="$_excl_path" load_exclude_from_file >/dev/null 2>&1); then
      _out_problems+=("exclude-from invalid")
    fi
  fi
  if [[ -n "$_only_tgt" && -n "$_only_tgt_exact" ]]; then
    _out_problems+=("conflicting only-target")
  elif [[ -n "$_only_tgt" || -n "$_only_tgt_exact" ]]; then
    case "$_retry_failed" in
      1|true|TRUE|yes|YES)
        _out_problems+=("conflicting only-target")
        ;;
    esac
  fi
  case "$_retry_failed" in
    1|true|TRUE|yes|YES)
      # Scheduled runs exit 1 when retry-failed is left on without a failed target.
      if ! (load_retry_failed_targets >/dev/null 2>&1); then
        _out_problems+=("retry-failed has no failed targets")
      fi
      ;;
  esac
  if [[ -n "$_only_tgt" ]] && ! _split_name_patterns_status "$_only_tgt" _sched_pats; then
    _out_problems+=("invalid only-target")
  fi
  if [[ -n "$_excl_tgt" && -n "$_excl_tgt_exact" ]]; then
    _out_problems+=("conflicting exclude-target")
  fi
  if [[ -n "$_excl_tgt" ]] && ! _split_name_patterns_status "$_excl_tgt" _sched_pats; then
    _out_problems+=("invalid exclude-target")
  fi
  if [[ -n "$_cfg" ]]; then
    # The user service starts in HOME, so a relative path resolves there.
    local _cfg_path="$_cfg"
    [[ "$_cfg_path" == /* ]] || _cfg_path="$_cfg_base/$_cfg_path"
    if [[ ! -f "$_cfg_path" || ! -r "$_cfg_path" ]]; then
      _out_problems+=("config not readable")
    elif ! (CONFIG_FILE="$_cfg_path" validate_config_file >/dev/null 2>&1); then
      _out_problems+=("config invalid")
    fi
  fi
  if [[ -n "$_min_reclaim" ]] && ! parse_size_bytes "$_min_reclaim" >/dev/null 2>&1; then
    _out_problems+=("invalid min-reclaim")
  fi
  if [[ -n "$_max_reclaim" ]] && ! parse_size_bytes "$_max_reclaim" >/dev/null 2>&1; then
    _out_problems+=("invalid max-reclaim")
  fi
  # Startup refuses an inverted pair, so the timer would fail every run.
  local _min_rc_bytes="" _max_rc_bytes=""
  if [[ -n "$_min_reclaim" && -n "$_max_reclaim" ]] \
     && _min_rc_bytes=$(parse_size_bytes "$_min_reclaim" 2>/dev/null) \
     && _max_rc_bytes=$(parse_size_bytes "$_max_reclaim" 2>/dev/null) \
     && (( _min_rc_bytes > _max_rc_bytes )); then
    _out_problems+=("min-reclaim exceeds max-reclaim")
  fi
  if [[ -n "$_min_free" ]] && ! parse_size_bytes "$_min_free" >/dev/null 2>&1; then
    _out_problems+=("invalid min-free")
  fi
  if [[ -n "$_free_goal" ]] && ! parse_size_bytes "$_free_goal" >/dev/null 2>&1; then
    _out_problems+=("invalid free-goal")
  fi
  if [[ -n "$_min_free_path" ]]; then
    if [[ -z "$_min_free" && -z "$_free_goal" ]]; then
      _out_problems+=("min-free-path without min-free")
    fi
    if [[ "$_min_free_path" != /* || "$_min_free_path" == *$'\n'* || ! -e "$_min_free_path" ]]; then
      _out_problems+=("invalid min-free-path")
    fi
  fi
  if [[ -n "$_min_interval" ]] && ! is_valid_min_interval "$_min_interval"; then
    _out_problems+=("invalid min-interval")
  fi
  if [[ -n "$_min_age" && ! "$_min_age" =~ ^[0123456789]+$ ]]; then
    _out_problems+=("invalid min-age")
  fi
  if [[ -n "$_action_timeout" ]]; then
    if [[ ! "$_action_timeout" =~ ^[0123456789]+$ ]]; then
      _out_problems+=("invalid action-timeout")
    elif [[ "$_timeout_avail" != true && -n "${_action_timeout#"${_action_timeout%%[!0]*}"}" ]]; then
      _out_problems+=("action-timeout requires timeout")
    fi
  fi
  if [[ -n "$_max_duration" && ! "$_max_duration" =~ ^[0123456789]+$ ]]; then
    _out_problems+=("invalid max-duration")
  fi
  if [[ -n "$_lock_wait" ]]; then
    if ! is_valid_lock_wait "$_lock_wait"; then
      _out_problems+=("invalid lock-wait")
    elif [[ "$_flock_avail" != true && -n "${_lock_wait#"${_lock_wait%%[!0]*}"}" ]]; then
      _out_problems+=("lock-wait requires flock")
    fi
  fi
  if [[ -n "$_log" ]]; then
    local _log_exp="" _log_resolved="" _home_resolved=""
    if ! expand_path_safe "$_log" _log_exp; then
      _out_problems+=("invalid log")
    else
      # The user service starts in HOME, so a relative log path resolves there.
      [[ "$_log_exp" == /* ]] || _log_exp="$_cfg_base/$_log_exp"
      if ! _log_resolved=$(canonicalize_physical "$_log_exp") \
         || ! _home_resolved=$(canonicalize_physical "$_cfg_base") \
         || [[ "$_log_resolved" == "$_home_resolved" || "$_log_resolved" != "${_home_resolved%/}"/* ]] \
         || [[ -e "$_log_resolved" && ! -f "$_log_resolved" ]] \
         || ! check_output_state_path "$_log_resolved" "operation log" 2>/dev/null; then
        _out_problems+=("invalid log")
      fi
    fi
  fi
  if [[ -n "$_log_max_size" ]]; then
    if [[ -z "$_log" ]]; then
      _out_problems+=("log-max-size without log")
    fi
    if ! parse_size_bytes "$_log_max_size" >/dev/null 2>&1; then
      _out_problems+=("invalid log-max-size")
    fi
  fi
  if [[ -n "$_log_format" ]]; then
    if [[ -z "$_log" ]]; then
      _out_problems+=("log-format without log")
    fi
    case "$_log_format" in
      text|json) ;;
      *) _out_problems+=("invalid log-format") ;;
    esac
  fi
  # Each unit writes one metrics file: the clean run the cleanup metrics, the
  # monitor dry run the preview metrics. Keys a unit never writes are not checked.
  case "${7:-}" in
    clean)
      local _metrics="${_sched_vars[LINUX_CLEANER_METRICS_FILE]:-}"
      if [[ -n "$_metrics" ]] && ! _metrics_textfile_path_usable "$_metrics"; then
        _out_problems+=("invalid metrics-file")
      fi
      ;;
    monitor)
      local _pmetrics="${_sched_vars[LINUX_CLEANER_PREVIEW_METRICS_FILE]:-}"
      local _cmetrics="${_sched_vars[LINUX_CLEANER_METRICS_FILE]:-}"
      if [[ -n "$_pmetrics" ]] && ! _metrics_textfile_path_usable "$_pmetrics"; then
        _out_problems+=("invalid preview-metrics-file")
      fi
      if [[ -n "$_pmetrics" && -n "$_cmetrics" ]] && same_file_destination "$_pmetrics" "$_cmetrics"; then
        _out_problems+=("preview-metrics-file equals metrics-file")
      fi
      ;;
  esac
  if [[ $# -ge 4 && -n "$4" ]]; then
    local -n _sched_unknown="$4"
    local _unk_key=""
    for _unk_key in "${_sched_unknown[@]}"; do
      _out_problems+=("unknown key $_unk_key")
    done
  fi
  local _bool_key="" _bool_val=""
  for _bool_key in "${CLEANER_BOOLEAN_ENV_KEYS[@]}"; do
    _bool_val="${_sched_vars[$_bool_key]:-}"
    case "$_bool_val" in
      ""|0|false|FALSE|no|NO|1|true|TRUE|yes|YES) ;;
      *) _out_problems+=("invalid boolean $_bool_key") ;;
    esac
  done
}

# Read-only environment checklist: explain config resolution, GNU userland,
# optional helper binaries, user timer states, last cleanup, and quarantine count.
# Exits 0 when cleanup can run, or 1 when the config is missing, unreadable,
# or invalid, or GNU userland is missing.
run_doctor() {
  local doctor_rc=0 cfg_path="$CONFIG_FILE" cfg_source="explicit" bin_path cfg_err="" cfg_rc=0
  local -a doc_warnings=()
  local cfg_status="ok" cfg_has_err=false
  local gnu_ok=true gnu_detail="GNU userland available (du -sb, stat -c, find -print0/-quit, realpath, mv -T)"
  local pgrep_avail=false pgrep_path="" flock_avail=false flock_path=""
  local git_avail=false git_path="" notify_avail=false notify_path=""
  local timeout_avail=false timeout_path=""
  local sudo_avail=false

  if [[ -z "$cfg_path" ]]; then
    set_default_config_candidates cfg_path || return 1
  fi
  resolve_config_source "$cfg_path" cfg_source || return 1
  if [[ ! -f "$cfg_path" ]]; then
    cfg_status="not_found"
    cfg_has_err=true
    cfg_err="not found"
    doc_warnings+=("config: $cfg_path ($cfg_source, not found)")
    [[ "$JSON_OUTPUT" == true ]] || printf 'WARN: config: %s (%s, not found)\n' "$cfg_path" "$cfg_source"
    doctor_rc=1
  elif [[ ! -r "$cfg_path" ]]; then
    cfg_status="not_readable"
    cfg_has_err=true
    cfg_err="not readable"
    doc_warnings+=("config: $cfg_path ($cfg_source, not readable)")
    [[ "$JSON_OUTPUT" == true ]] || printf 'WARN: config: %s (%s, not readable)\n' "$cfg_path" "$cfg_source"
    doctor_rc=1
  else
    # Subshell: validate_config_file exits 1, and the checklist must continue.
    # The CONFIG_FILE prefix applies only there, so the caller's value stays put.
    cfg_err=$(CONFIG_FILE="$cfg_path" validate_config_file 2>&1 >/dev/null) || cfg_rc=$?
    if [[ "$cfg_rc" -ne 0 ]]; then
      cfg_err=$(printf '%s' "$cfg_err" | sed $'s/\033\\[[0-9;]*m//g')
      cfg_err="${cfg_err//$'\n'/ }"
      trim_to cfg_err "$cfg_err"
      cfg_status="invalid"
      cfg_has_err=true
      doc_warnings+=("config: $cfg_path ($cfg_source, $cfg_err)")
      [[ "$JSON_OUTPUT" == true ]] || printf 'WARN: config: %s (%s, %s)\n' "$cfg_path" "$cfg_source" "$cfg_err"
      doctor_rc=1
    else
      [[ "$JSON_OUTPUT" == true ]] || printf 'OK: config: %s (%s)\n' "$cfg_path" "$cfg_source"
    fi
  fi

  local gnu_rc=0
  check_gnu_userland || gnu_rc=$?
  if (( gnu_rc == 0 )); then
    [[ "$JSON_OUTPUT" == true ]] || printf 'OK: check_gnu_userland: %s\n' "$gnu_detail"
  else
    gnu_ok=false
    if (( gnu_rc == 2 )); then
      gnu_detail="cannot create a temporary directory for the probe (set TMPDIR to a writable directory)"
    else
      gnu_detail="missing required GNU userland support (du -sb, stat -c, find -print0/-quit, realpath, mv -T)"
    fi
    doc_warnings+=("check_gnu_userland: $gnu_detail")
    [[ "$JSON_OUTPUT" == true ]] || printf 'WARN: check_gnu_userland: %s\n' "$gnu_detail"
    doctor_rc=1
  fi

  if bin_path=$(command -v pgrep 2>/dev/null); then
    pgrep_avail=true
    pgrep_path="$bin_path"
    [[ "$JSON_OUTPUT" == true ]] || printf 'OK: pgrep: %s\n' "$bin_path"
  else
    doc_warnings+=("pgrep: not found (CHECK_PROCESSES rows will fail process check and be skipped)")
    [[ "$JSON_OUTPUT" == true ]] || printf 'WARN: pgrep: not found (CHECK_PROCESSES rows will fail process check and be skipped)\n'
  fi

  if bin_path=$(command -v flock 2>/dev/null); then
    flock_avail=true
    flock_path="$bin_path"
    [[ "$JSON_OUTPUT" == true ]] || printf 'OK: flock: %s\n' "$bin_path"
  else
    doc_warnings+=("flock: not found (quarantine mutations require Python 3 for locking)")
    [[ "$JSON_OUTPUT" == true ]] || printf 'WARN: flock: not found (quarantine mutations require Python 3 for locking)\n'
  fi

  if bin_path=$(command -v git 2>/dev/null); then
    git_avail=true
    git_path="$bin_path"
    [[ "$JSON_OUTPUT" == true ]] || printf 'OK: git: %s\n' "$bin_path"
  else
    doc_warnings+=("git: not found (git-tracked file guard disabled)")
    [[ "$JSON_OUTPUT" == true ]] || printf 'WARN: git: not found (git-tracked file guard disabled)\n'
  fi

  if command -v sudo >/dev/null 2>&1 && sudo -n true </dev/null >/dev/null 2>&1; then
    sudo_avail=true
    [[ "$JSON_OUTPUT" == true ]] || printf 'OK: sudo -n: non-interactive sudo available\n'
  else
    [[ "$JSON_OUTPUT" == true ]] || printf 'INFO: sudo -n: non-interactive sudo unavailable (root targets will prompt or be skipped)\n'
  fi

  if bin_path=$(command -v notify-send 2>/dev/null); then
    notify_avail=true
    notify_path="$bin_path"
    [[ "$JSON_OUTPUT" == true ]] || printf 'OK: notify-send: %s\n' "$bin_path"
  else
    [[ "$JSON_OUTPUT" == true ]] || printf 'INFO: notify-send: not found (--notify unavailable)\n'
  fi

  if bin_path=$(command -v timeout 2>/dev/null); then
    timeout_avail=true
    timeout_path="$bin_path"
    [[ "$JSON_OUTPUT" == true ]] || printf 'OK: timeout: %s\n' "$bin_path"
  else
    [[ "$JSON_OUTPUT" == true ]] || printf 'INFO: timeout: not found (--action-timeout unavailable)\n'
  fi

  local clean_timer="unavailable" retention_timer="unavailable" monitor_timer="unavailable" t_unit t_state
  if command -v systemctl >/dev/null 2>&1; then
    for t_unit in linux-cleaner-clean.timer linux-cleaner-retention.timer linux-cleaner-monitor.timer; do
      t_state=$(user_unit_state "$t_unit")
      [[ -z "$t_state" ]] && t_state="not-found"
      case "$t_unit" in
        linux-cleaner-clean.timer) clean_timer="$t_state" ;;
        linux-cleaner-retention.timer) retention_timer="$t_state" ;;
        linux-cleaner-monitor.timer) monitor_timer="$t_state" ;;
      esac
    done
  fi
  [[ "$JSON_OUTPUT" == true ]] || printf 'INFO: timers (systemctl --user is-enabled): clean=%s retention=%s monitor=%s\n' "$clean_timer" "$retention_timer" "$monitor_timer"
  local clean_timer_enabled=false retention_timer_enabled=false
  unit_state_is_enabled "$clean_timer" && clean_timer_enabled=true
  unit_state_is_enabled "$retention_timer" && retention_timer_enabled=true

  local state_dir report_file report_fd report_line saved="" result="" last_level=INFO report_mtime now
  local last_status="warn" last_has_fields=false last_interrupted=false last_budget_stopped=false last_fail_fast_stopped=false last_retention_failed=false last_stale=false
  local last_free_goal_stopped=false
  local last_result_kind="" last_result_failed="null" last_notes="" last_summary="" last_detail=""
  state_dir=$(_xdg_dir XDG_STATE_HOME "$HOME/.local/state" && printf '.') || return 1
  state_dir="${state_dir%.}/linux-cleaner"
  report_file="${state_dir}/last-report.txt"
  if [[ -L "$state_dir" ]]; then
    last_detail="state directory is symlinked"
  elif [[ -L "$report_file" ]]; then
    last_detail="report is symlinked"
  elif [[ ! -e "$report_file" ]]; then
    # A failed lookup can also mean a parent is not a searchable directory.
    local report_parent="$state_dir"
    while [[ -n "$report_parent" && ! -L "$report_parent" && ! -e "$report_parent" ]]; do
      report_parent=${report_parent%/*}
    done
    if [[ -d "${report_parent:-/}" && -x "${report_parent:-/}" ]]; then
      last_status="none_recorded"
      last_detail="none recorded"
    else
      last_detail="state path is not a searchable directory"
    fi
  elif [[ ! -f "$report_file" ]]; then
    last_detail="report is not a regular file"
  elif [[ ! -r "$report_file" ]] || ! { exec {report_fd}< "$report_file"; } 2>/dev/null; then
    last_status="unreadable"
    last_detail="report not readable"
  else
    last_has_fields=true
    last_status="ok"
    while IFS= read -r report_line || [[ -n "$report_line" ]]; do
      case "$report_line" in
        "Saved: "*) saved="${report_line#Saved: }" ;;
        "Result: "*)
          result="${report_line#Result: }"
          _parse_report_result_line "$report_line" last_result_kind "" "" last_result_failed ""
          ;;
        Interrupted:*) last_status="warn"; last_interrupted=true ;;
        "Budget stopped: true") last_budget_stopped=true ;;
        "Stopped early: --fail-fast "*) last_fail_fast_stopped=true ;;
        "Stopped early: --free-goal "*) last_free_goal_stopped=true ;;
        "Retention failed: true") last_status="warn"; last_retention_failed=true ;;
      esac
    done <&"$report_fd"
    [[ "$last_retention_failed" == true ]] && last_notes+="; retention failed"
    if ! _report_result_is_ok "$last_result_kind" "$last_result_failed"; then
      last_status="warn"
      if [[ "$last_result_kind" != incomplete && ! ( "$last_result_kind" == completed && "$last_result_failed" != null && "$last_result_failed" != 0 ) ]]; then
        if [[ -z "$result" ]]; then
          last_notes+="; missing result"
        else
          last_notes+="; unrecognized result"
        fi
      fi
    fi
    if report_mtime=$(stat -c '%Y' -- - <&"$report_fd" 2>/dev/null) \
       && now=$(date +%s 2>/dev/null) \
       && [[ "$report_mtime" =~ ^-?[0123456789]+$ && "$now" =~ ^[0123456789]+$ ]]; then
      if [[ "$report_mtime" == -* ]]; then
        if [[ "$clean_timer_enabled" == true ]]; then
          last_status="warn"
          last_stale=true
        fi
      elif (( 10#$report_mtime > 10#$now )); then
        last_status="warn"
        last_notes+="; report dated in the future"
      elif [[ "$clean_timer_enabled" == true ]] \
           && (( 10#$now - 10#$report_mtime > 2 * 24 * 60 * 60 )); then
        last_status="warn"
        last_stale=true
      fi
    else
      last_status="warn"
      last_notes+="; cannot read report age"
    fi
    exec {report_fd}<&-
    if [[ -n "$saved" && -n "$result" ]]; then
      last_summary="${saved} ${result}"
    elif [[ -n "$saved" ]]; then
      last_summary="$saved"
    elif [[ -n "$result" ]]; then
      last_summary="$result"
    fi
    if [[ -n "$last_summary" ]]; then
      last_detail="${last_summary}${last_notes}"
    else
      last_detail="${last_notes#; }"
    fi
  fi
  if [[ "$last_status" == warn || "$last_status" == unreadable ]]; then
    last_level=WARN
    doc_warnings+=("last cleanup: ${last_detail}")
  fi
  [[ "$JSON_OUTPUT" == true ]] || printf '%s: last cleanup: %s\n' "$last_level" "$last_detail"

  # Read-only mirror of append_run_history's refusals, so a cleanup that only
  # warned on stderr about history.tsv shows up here. A state path the report
  # block already warned about is one root cause: report it once, above.
  local history_file="${state_dir}/history.tsv" history_fd history_status="ok" history_detail=""
  local history_runs=0 history_last="" history_has_last=false history_dir_meta=""
  if [[ "$last_level" == WARN && ( "$last_detail" == "state directory is symlinked" || "$last_detail" == "state path is not a searchable directory" ) ]]; then
    history_status="unavailable"
    history_detail="unavailable (state path reported above)"
  elif [[ -L "$history_file" ]]; then
    history_status="warn"
    history_detail="history is symlinked"
  elif [[ -e "$history_file" && ! -f "$history_file" ]]; then
    history_status="warn"
    history_detail="history is not a regular file"
  elif [[ -e "$history_file" ]] && { [[ ! -r "$history_file" ]] || ! { exec {history_fd}< "$history_file"; } 2>/dev/null; }; then
    history_status="warn"
    history_detail="history not readable"
  elif [[ -d "$state_dir" && ! -w "$state_dir" ]] \
       && ! { history_dir_meta=$(stat -c '%u %a' -- "$state_dir" 2>/dev/null) \
              && [[ "$history_dir_meta" =~ ^([0123456789]+)\ ([01234567]+)$ && "${BASH_REMATCH[1]}" == "$EUID" ]] \
              && (( (8#${BASH_REMATCH[2]} & 8#200) == 0 )); }; then
    # append_run_history first runs chmod 700, which repairs an owned directory
    # that only lacks the owner write bit; anything else stays unwritable.
    [[ -z "${history_fd:-}" ]] || exec {history_fd}<&-
    history_status="warn"
    history_detail="state directory not writable"
  elif [[ ! -e "$history_file" ]]; then
    history_status="none_recorded"
    history_detail="none recorded"
  else
    history_runs=$(exec 9>&- 8>&- 7<&- 6<&-; _history_count_records <&"$history_fd") || history_runs=0
    exec {history_fd}<&-
    history_last=$(exec 9>&- 8>&- 7<&- 6<&-; history_last_success_saved 2>/dev/null) || history_last=""
    history_detail="${history_runs} run(s), last success ${history_last:-none}"
    # A healthy record saved without a time reads '-', null in JSON like --report --history.
    [[ -n "$history_last" && "$history_last" != - ]] && history_has_last=true
  fi
  if [[ "$history_status" == warn ]]; then
    doc_warnings+=("run history: ${history_detail}")
    [[ "$JSON_OUTPUT" == true ]] || printf 'WARN: run history: %s\n' "$history_detail"
  else
    [[ "$JSON_OUTPUT" == true ]] || printf 'INFO: run history: %s\n' "$history_detail"
  fi

  # The clean unit reads this env file; trash mode there needs a retention bound.
  # The monitor unit reads monitor.env beside it, under $HOME even when XDG_CONFIG_HOME differs.
  local timer_env="$HOME/.config/linux-cleaner/env" monitor_env="$HOME/.config/linux-cleaner/monitor.env" env_risk="" env_config="" env_trash="" env_keep="" env_max_size="" env_keep_latest="" env_trash_free_goal=""
  local timer_env_source="no env file" timer_deletion=permanent
  local ret_warn=false ret_warn_env=false mon_present=false mon_readable=false mon_status="absent" mon_prob=""
  local plan_status="ok" plan_has_env=false plan_env_readable=true env_keep_valid=false env_max_size_valid=false env_keep_latest_valid=false env_trash_free_goal_valid=false
  local -a plan_problem_list=() mon_problems=()
  # Populated and read by name via read_systemd_env_file and _collect_scheduler_env_problems.
  # shellcheck disable=SC2034
  local -a doc_timer_unknown=() doc_mon_unknown=()
  local -A doc_timer_vars=() doc_mon_vars=()
  local _doc_env_key=""
  for _doc_env_key in "${CLEANER_KNOWN_ENV_KEYS[@]}"; do
    doc_timer_vars["$_doc_env_key"]=""
    # shellcheck disable=SC2034
    doc_mon_vars["$_doc_env_key"]=""
  done
  if [[ "$clean_timer_enabled" == true && -f "$timer_env" && -r "$timer_env" ]] \
     && read_systemd_env_file "$timer_env" doc_timer_vars doc_timer_unknown; then
    timer_env_source="$timer_env"
    plan_has_env=true
    env_risk="${doc_timer_vars[LINUX_CLEANER_RISK]}"
    env_config="${doc_timer_vars[LINUX_CLEANER_CONFIG]}"
    env_trash="${doc_timer_vars[LINUX_CLEANER_TRASH]}"
    env_keep="${doc_timer_vars[LINUX_CLEANER_TRASH_KEEP_DAYS]}"
    env_max_size="${doc_timer_vars[LINUX_CLEANER_TRASH_MAX_SIZE]}"
    env_keep_latest="${doc_timer_vars[LINUX_CLEANER_TRASH_KEEP_LATEST]}"
    env_trash_free_goal="${doc_timer_vars[LINUX_CLEANER_TRASH_FREE_GOAL]}"
    if [[ -n "$env_keep" && "$env_keep" =~ ^[0123456789]+$ ]]; then
      env_keep_valid=true
    fi
    if [[ -n "$env_max_size" ]] && parse_size_bytes "$env_max_size" >/dev/null 2>&1; then
      env_max_size_valid=true
    fi
    if [[ -n "$env_keep_latest" && "$env_keep_latest" =~ ^[0123456789]+$ ]]; then
      [[ -n "${env_keep_latest#"${env_keep_latest%%[!0]*}"}" ]] && env_keep_latest_valid=true
    fi
    # A free-space goal bounds the quarantine only when it parses and is not 0 (0 disables it).
    local env_trash_free_goal_bytes=0
    if [[ -n "$env_trash_free_goal" ]] && env_trash_free_goal_bytes=$(parse_size_bytes "$env_trash_free_goal" 2>/dev/null) \
       && (( env_trash_free_goal_bytes > 0 )); then
      env_trash_free_goal_valid=true
    fi
    case "$env_trash" in
      1|true|TRUE|yes|YES)
        timer_deletion=quarantine
        if [[ "$env_keep_valid" != true && "$env_max_size_valid" != true && "$env_keep_latest_valid" != true && "$env_trash_free_goal_valid" != true && "$retention_timer_enabled" != true ]]; then
          ret_warn=true
          ret_warn_env=true
          doc_warnings+=("quarantine retention: $timer_env enables LINUX_CLEANER_TRASH for the daily timer but none of LINUX_CLEANER_TRASH_KEEP_DAYS, LINUX_CLEANER_TRASH_MAX_SIZE, LINUX_CLEANER_TRASH_KEEP_LATEST, LINUX_CLEANER_TRASH_FREE_GOAL, or linux-cleaner-retention.timer bounds the quarantine")
          [[ "$JSON_OUTPUT" == true ]] || printf 'WARN: quarantine retention: %s enables LINUX_CLEANER_TRASH for the daily timer but none of LINUX_CLEANER_TRASH_KEEP_DAYS, LINUX_CLEANER_TRASH_MAX_SIZE, LINUX_CLEANER_TRASH_KEEP_LATEST, LINUX_CLEANER_TRASH_FREE_GOAL, or linux-cleaner-retention.timer bounds the quarantine\n' "$timer_env"
        fi
        ;;
    esac
  fi
  if [[ "$clean_timer_enabled" == true && "$timer_deletion" != quarantine && ( ! -e "$timer_env" || "$plan_has_env" == true ) ]] \
     && [[ "$env_keep_valid" != true && "$env_max_size_valid" != true && "$env_keep_latest_valid" != true && "$env_trash_free_goal_valid" != true && "$retention_timer_enabled" != true ]]; then
    local timer_cfg_path="$env_config" _pol=""
    if [[ -z "$timer_cfg_path" ]]; then
      set_default_config_candidates timer_cfg_path || return 1
    elif [[ "$timer_cfg_path" != /* ]]; then
      timer_cfg_path="$HOME/$timer_cfg_path"
    fi
    if [[ -f "$timer_cfg_path" && -r "$timer_cfg_path" ]] \
       && (
         CONFIG_FILE="$timer_cfg_path" validate_config_file >/dev/null 2>&1 || exit 1
         for _pol in "${CFG_TGT_POLICIES[@]}"; do
           [[ "$_pol" == quarantine ]] && exit 0
         done
         exit 1
       ); then
      ret_warn=true
      doc_warnings+=("quarantine retention: daily timer config quarantines rows ($timer_cfg_path) but none of LINUX_CLEANER_TRASH_KEEP_DAYS, LINUX_CLEANER_TRASH_MAX_SIZE, LINUX_CLEANER_TRASH_KEEP_LATEST, LINUX_CLEANER_TRASH_FREE_GOAL, or linux-cleaner-retention.timer bounds the quarantine")
      [[ "$JSON_OUTPUT" == true ]] || printf 'WARN: quarantine retention: daily timer config quarantines rows (%s) but none of LINUX_CLEANER_TRASH_KEEP_DAYS, LINUX_CLEANER_TRASH_MAX_SIZE, LINUX_CLEANER_TRASH_KEEP_LATEST, LINUX_CLEANER_TRASH_FREE_GOAL, or linux-cleaner-retention.timer bounds the quarantine\n' "$timer_cfg_path"
    fi
  fi
  if [[ "$clean_timer_enabled" == true && -e "$timer_env" && "$timer_env_source" == "no env file" ]]; then
    # systemd's EnvironmentFile=- skips only a missing file, so every timer run fails.
    plan_status="warn"
    plan_has_env=true
    plan_env_readable=false
    plan_problem_list+=("env file not readable")
    doc_warnings+=("daily timer plan: env file not readable ($timer_env)")
    [[ "$JSON_OUTPUT" == true ]] || printf 'WARN: daily timer plan: env file not readable (%s)\n' "$timer_env"
  elif [[ "$clean_timer_enabled" == true ]]; then
    local plan_level=INFO plan_config="" plan_max_size="" plan_keep_latest="" plan_trash_free_goal="" plan_problems="" plan_prob=""
    [[ -n "$env_max_size" ]] && plan_max_size=" max-size=$env_max_size"
    [[ -n "$env_keep_latest" ]] && plan_keep_latest=" keep-latest=$env_keep_latest"
    [[ -n "$env_trash_free_goal" ]] && plan_trash_free_goal=" trash-free-goal=$env_trash_free_goal"
    [[ -n "$env_config" ]] && plan_config=" config=$env_config"
    _collect_scheduler_env_problems doc_timer_vars "$HOME" plan_problem_list doc_timer_unknown "$timeout_avail" "$flock_avail" clean
    for plan_prob in "${plan_problem_list[@]}"; do
      plan_level=WARN
      plan_problems+="; $plan_prob"
    done
    if [[ "$plan_level" == WARN ]]; then
      plan_status="warn"
      doc_warnings+=("daily timer plan: risk=${env_risk:-safe} deletion=${timer_deletion} keep-days=${env_keep:-none}${plan_max_size}${plan_keep_latest}${plan_trash_free_goal}${plan_config} (${timer_env_source})${plan_problems}")
    fi
    [[ "$JSON_OUTPUT" == true ]] || printf '%s: daily timer plan: risk=%s deletion=%s keep-days=%s%s%s%s%s (%s)%s\n' "$plan_level" "${env_risk:-safe}" "$timer_deletion" "${env_keep:-none}" "$plan_max_size" "$plan_keep_latest" "$plan_trash_free_goal" "$plan_config" "$timer_env_source" "$plan_problems"
  fi
  if [[ -f "$monitor_env" && -r "$monitor_env" ]] \
     && read_systemd_env_file "$monitor_env" doc_mon_vars doc_mon_unknown; then
    mon_present=true
    mon_readable=true
    mon_status="ok"
    # The monitor unit runs a dry run, which needs neither timeout(1) nor flock.
    _collect_scheduler_env_problems doc_mon_vars "$HOME" mon_problems doc_mon_unknown true true monitor
    local mon_other_problems=""
    for mon_prob in "${mon_problems[@]}"; do
      case "$mon_prob" in
        "only-path with keep-days")
          mon_status="conflict"
          doc_warnings+=("monitor env: $monitor_env combines LINUX_CLEANER_ONLY_PATH with LINUX_CLEANER_TRASH_KEEP_DAYS")
          [[ "$JSON_OUTPUT" == true ]] || printf 'WARN: monitor env: %s combines LINUX_CLEANER_ONLY_PATH with LINUX_CLEANER_TRASH_KEEP_DAYS\n' "$monitor_env"
          ;;
        "only-path with trash-max-size")
          mon_status="conflict"
          doc_warnings+=("monitor env: $monitor_env combines LINUX_CLEANER_ONLY_PATH with LINUX_CLEANER_TRASH_MAX_SIZE")
          [[ "$JSON_OUTPUT" == true ]] || printf 'WARN: monitor env: %s combines LINUX_CLEANER_ONLY_PATH with LINUX_CLEANER_TRASH_MAX_SIZE\n' "$monitor_env"
          ;;
        "only-path with trash-keep-latest")
          mon_status="conflict"
          doc_warnings+=("monitor env: $monitor_env combines LINUX_CLEANER_ONLY_PATH with LINUX_CLEANER_TRASH_KEEP_LATEST")
          [[ "$JSON_OUTPUT" == true ]] || printf 'WARN: monitor env: %s combines LINUX_CLEANER_ONLY_PATH with LINUX_CLEANER_TRASH_KEEP_LATEST\n' "$monitor_env"
          ;;
        "only-path with trash-free-goal")
          mon_status="conflict"
          doc_warnings+=("monitor env: $monitor_env combines LINUX_CLEANER_ONLY_PATH with LINUX_CLEANER_TRASH_FREE_GOAL")
          [[ "$JSON_OUTPUT" == true ]] || printf 'WARN: monitor env: %s combines LINUX_CLEANER_ONLY_PATH with LINUX_CLEANER_TRASH_FREE_GOAL\n' "$monitor_env"
          ;;
        *)
          mon_other_problems+="; $mon_prob"
          ;;
      esac
    done
    if [[ -n "$mon_other_problems" ]]; then
      [[ "$mon_status" == conflict ]] || mon_status="warn"
      mon_other_problems="${mon_other_problems#; }"
      doc_warnings+=("monitor env: $monitor_env ($mon_other_problems)")
      [[ "$JSON_OUTPUT" == true ]] || printf 'WARN: monitor env: %s (%s)\n' "$monitor_env" "$mon_other_problems"
    fi
  elif [[ -e "$monitor_env" ]]; then
    mon_present=true
    mon_readable=false
    mon_status="unreadable"
    doc_warnings+=("monitor env: $monitor_env (not readable)")
    [[ "$JSON_OUTPUT" == true ]] || printf 'WARN: monitor env: %s (not readable)\n' "$monitor_env"
  fi

  local quarantine_base="$HOME/.cache/linux-cleaner/quarantine" q_status="ok" q_has_count=true
  local location_warning
  local -a private_dirs=("${quarantine_base%/*}" "$state_dir")
  # A symlink at the quarantine base already has its own warning below.
  [[ -L "$quarantine_base" ]] || private_dirs+=("$quarantine_base")
  location_warning=$(private_state_location_warning "${private_dirs[@]}")
  if [[ -n "$location_warning" ]]; then
    doc_warnings+=("$location_warning")
    [[ "$JSON_OUTPUT" == true ]] || printf 'WARN: %s\n' "$location_warning"
  fi
  local -a q_sessions=()
  local q_session_count=0 q_held_count=0 q_corrupted_count=0 q_problems=0 q_sess="" q_total_bytes=""
  if [[ -L "$quarantine_base" ]]; then
    q_status="symlinked"
    q_has_count=false
    doc_warnings+=("quarantine: symlinked quarantine directory refused ($quarantine_base)")
    [[ "$JSON_OUTPUT" == true ]] || printf 'WARN: quarantine: symlinked quarantine directory refused (%s)\n' "$quarantine_base"
  elif [[ -e "$quarantine_base" && ! -d "$quarantine_base" ]]; then
    # Quarantine moves and metrics refuse a non-directory here, so it is not "0 sessions".
    q_status="unreadable"
    q_has_count=false
    doc_warnings+=("quarantine: not a directory ($quarantine_base)")
    [[ "$JSON_OUTPUT" == true ]] || printf 'WARN: quarantine: not a directory (%s)\n' "$quarantine_base"
  elif [[ -d "$quarantine_base" && ! -L "$quarantine_base" ]] && \
       ! collect_quarantine_sessions q_sessions "$quarantine_base"; then
    q_status="unreadable"
    q_has_count=false
    doc_warnings+=("quarantine: cannot enumerate sessions ($quarantine_base)")
    [[ "$JSON_OUTPUT" == true ]] || printf 'WARN: quarantine: cannot enumerate sessions (%s)\n' "$quarantine_base"
  else
    if [[ -d "$quarantine_base" && ! -L "$quarantine_base" ]]; then
      q_session_count=${#q_sessions[@]}
      if (( q_session_count > 0 )); then
        cleaner_lock_held_by_other || true
      fi
      for q_sess in "${q_sessions[@]}"; do
        session_is_held "$q_sess" && q_held_count=$((q_held_count + 1))
        q_problems=$(quarantine_session_problem_count "$q_sess")
        (( q_problems == 0 )) || q_corrupted_count=$((q_corrupted_count + 1))
      done
    fi
    if [[ "$JSON_OUTPUT" != true ]]; then
      if (( q_held_count > 0 )); then
        printf 'INFO: quarantine: %d session(s), %d held (%s)\n' "$q_session_count" "$q_held_count" "$quarantine_base"
      else
        printf 'INFO: quarantine: %d session(s) (%s)\n' "$q_session_count" "$quarantine_base"
      fi
    fi
    # Same total as linux_cleaner_quarantine_bytes: whole base, leftover staging excluded.
    if [[ -d "$quarantine_base" && ! -L "$quarantine_base" ]]; then
      q_total_bytes=$(quarantine_size_bytes "$quarantine_base" exclude-staging 2>/dev/null) || q_total_bytes=""
    else
      q_total_bytes=0
    fi
    if [[ -n "$q_total_bytes" ]]; then
      [[ "$JSON_OUTPUT" == true ]] || printf 'INFO: quarantine size: %s (%s bytes)\n' "$(format_bytes "$q_total_bytes")" "$q_total_bytes"
    else
      doc_warnings+=("quarantine size: could not be measured ($quarantine_base)")
      [[ "$JSON_OUTPUT" == true ]] || printf 'WARN: quarantine size: could not be measured (%s)\n' "$quarantine_base"
    fi
    if (( q_corrupted_count > 0 )); then
      doc_warnings+=("quarantine: $q_corrupted_count corrupted session(s) detected ($quarantine_base)")
      [[ "$JSON_OUTPUT" == true ]] || printf 'WARN: quarantine: %d corrupted session(s) detected (%s)\n' "$q_corrupted_count" "$quarantine_base"
    fi
    local q_stage_warning=""
    q_stage_warning=$(leftover_quarantine_stage_warning "$quarantine_base")
    if [[ -n "$q_stage_warning" ]]; then
      doc_warnings+=("quarantine: $q_stage_warning")
      [[ "$JSON_OUTPUT" == true ]] || printf 'WARN: quarantine: %s\n' "$q_stage_warning"
    fi
  fi

  if [[ "$DOCTOR_STRICT" == true && ${#doc_warnings[@]} -gt 0 ]]; then
    doctor_rc=1
  fi

  if [[ "$JSON_OUTPUT" == true ]]; then
    local ready_json="true" esc="" first=true p=""
    [[ "$doctor_rc" -eq 0 ]] || ready_json="false"
    printf '{"ready":%s,"exit_code":%d,' "$ready_json" "$doctor_rc"
    printf '"config":{"path":"%s","source":"%s","status":"%s","error":%s},' \
      "$(json_escape "$cfg_path")" "$(json_escape "$cfg_source")" "$cfg_status" \
      "$(_json_str_or_null "$cfg_has_err" "$cfg_err")"
    printf '"gnu_userland":{"ok":%s,"detail":"%s"},' \
      "$gnu_ok" "$(json_escape "$gnu_detail")"
    printf '"tools":{"pgrep":{"available":%s,"path":%s},"flock":{"available":%s,"path":%s},"git":{"available":%s,"path":%s},"notify_send":{"available":%s,"path":%s},"timeout":{"available":%s,"path":%s}},' \
      "$pgrep_avail" "$(_json_str_or_null "$pgrep_avail" "$pgrep_path")" \
      "$flock_avail" "$(_json_str_or_null "$flock_avail" "$flock_path")" \
      "$git_avail" "$(_json_str_or_null "$git_avail" "$git_path")" \
      "$notify_avail" "$(_json_str_or_null "$notify_avail" "$notify_path")" \
      "$timeout_avail" "$(_json_str_or_null "$timeout_avail" "$timeout_path")"
    printf '"sudo_non_interactive":{"available":%s},' "$sudo_avail"
    printf '"timers":{"clean":"%s","retention":"%s","monitor":"%s"},' \
      "$(json_escape "$clean_timer")" "$(json_escape "$retention_timer")" "$(json_escape "$monitor_timer")"
    printf '"last_cleanup":{"status":"%s","saved":%s,"result":%s,"interrupted":%s,"budget_stopped":%s,"fail_fast_stopped":%s,"free_goal_stopped":%s,"retention_failed":%s,"stale":%s},' \
      "$last_status" \
      "$(_json_str_or_null "$last_has_fields" "$saved")" \
      "$(_json_str_or_null "$last_has_fields" "$result")" \
      "$last_interrupted" "$last_budget_stopped" "$last_fail_fast_stopped" "$last_free_goal_stopped" "$last_retention_failed" "$last_stale"
    if [[ "$history_status" == ok ]]; then
      printf '"run_history":{"status":"ok","runs":%s,"last_success":%s},' \
        "$history_runs" "$(_json_str_or_null "$history_has_last" "$history_last")"
    else
      printf '"run_history":{"status":"%s","runs":null,"last_success":null},' "$history_status"
    fi
    if [[ "$clean_timer_enabled" != true ]]; then
      printf '"daily_timer_plan":null,'
    else
      local plan_read_json="null" plan_has_risk=false plan_has_del=false plan_has_keep=false plan_has_max_size=false plan_has_keep_latest=false plan_has_trash_free_goal=false plan_has_cfg=false
      if [[ "$plan_env_readable" == true ]]; then
        [[ "$plan_has_env" == true ]] && plan_read_json="true"
        plan_has_risk=true
        plan_has_del=true
        [[ -n "$env_keep" ]] && plan_has_keep=true
        [[ -n "$env_max_size" ]] && plan_has_max_size=true
        [[ -n "$env_keep_latest" ]] && plan_has_keep_latest=true
        [[ -n "$env_trash_free_goal" ]] && plan_has_trash_free_goal=true
        [[ -n "$env_config" ]] && plan_has_cfg=true
      else
        plan_read_json="false"
      fi
      printf '"daily_timer_plan":{"status":"%s","env_file":%s,"readable":%s,"risk":%s,"deletion":%s,"keep_days":%s,"max_size":%s,"keep_latest":%s,"trash_free_goal":%s,"config":%s,"problems":[' \
        "$plan_status" \
        "$(_json_str_or_null "$plan_has_env" "$timer_env")" \
        "$plan_read_json" \
        "$(_json_str_or_null "$plan_has_risk" "${env_risk:-safe}")" \
        "$(_json_str_or_null "$plan_has_del" "$timer_deletion")" \
        "$(_json_str_or_null "$plan_has_keep" "$env_keep")" \
        "$(_json_str_or_null "$plan_has_max_size" "$env_max_size")" \
        "$(_json_str_or_null "$plan_has_keep_latest" "$env_keep_latest")" \
        "$(_json_str_or_null "$plan_has_trash_free_goal" "$env_trash_free_goal")" \
        "$(_json_str_or_null "$plan_has_cfg" "$env_config")"
      first=true
      for p in "${plan_problem_list[@]}"; do
        [[ "$first" == true ]] || printf ','
        first=false
        json_escape "$p" esc
        printf '"%s"' "$esc"
      done
      printf ']},'
    fi
    printf '"quarantine_retention":{"warn":%s,"env_file":%s},' \
      "$ret_warn" "$(_json_str_or_null "$ret_warn_env" "$timer_env")"
    local mon_read_json="null" mon_probs_json="" mon_prob_esc="" mon_first=true
    [[ "$mon_present" == true ]] && mon_read_json="$mon_readable"
    for mon_prob in "${mon_problems[@]}"; do
      [[ "$mon_first" == true ]] || mon_probs_json+=","
      mon_first=false
      json_escape "$mon_prob" mon_prob_esc
      mon_probs_json+="\"$mon_prob_esc\""
    done
    printf '"monitor_env":{"present":%s,"path":"%s","readable":%s,"status":"%s","problems":[%s]},' \
      "$mon_present" "$(json_escape "$monitor_env")" "$mon_read_json" "$mon_status" "$mon_probs_json"
    local q_cnt_json="null" q_held_json="null" q_corrupted_json="null" q_bytes_json="null"
    if [[ "$q_has_count" == true ]]; then
      q_cnt_json="$q_session_count"
      q_held_json="$q_held_count"
      q_corrupted_json="$q_corrupted_count"
      [[ -z "$q_total_bytes" ]] || q_bytes_json="$q_total_bytes"
    fi
    printf '"quarantine":{"path":"%s","status":"%s","session_count":%s,"held_count":%s,"corrupted_count":%s,"total_bytes":%s},' \
      "$(json_escape "$quarantine_base")" "$q_status" "$q_cnt_json" "$q_held_json" "$q_corrupted_json" "$q_bytes_json"
    printf '"warnings":['
    first=true
    for p in "${doc_warnings[@]}"; do
      [[ "$first" == true ]] || printf ','
      first=false
      json_escape "$p" esc
      printf '"%s"' "$esc"
    done
    printf ']}\n'
  fi
  return "$doctor_rc"
}

MAX_RISK_INT=0
if ! _risk_to_int_to MAX_RISK_INT "$MAX_RISK"; then
  risk_to_int "$MAX_RISK" || exit 1
fi

# Build exclude arguments for find
build_exclude_find_args

# Read-only: print the environment checklist and exit.
if [[ "$DOCTOR" == true ]]; then
  run_doctor
  exit $?
fi

# Read-only: print the saved last cleanup report (or the run history) and exit.
if [[ "$REPORT" == true ]]; then
  if [[ "$HISTORY" == true ]]; then
    show_run_history
  else
    show_last_report
  fi
  exit $?
fi

# Read-only: list quarantine sessions and exit
if [[ "$LIST_SESSIONS" == true ]]; then
  list_quarantine_sessions
  exit 0
fi

# Non-locking modes (--list-targets, previews) load --retry-failed here; mutating
# cleanup runs defer until after the lock block so --skip-if-locked and --lock-wait
# observe the settled report under the lock.
if [[ "$RETRY_FAILED" == true && ( "$LIST_TARGETS" == true || "$DRY_RUN" == true ) ]]; then
  load_retry_failed_targets || exit 1
fi

# Validate physical records before an unmatched wildcard or a filter can remove
# one from the stream. Session operations intentionally do not require a config.
if [[ -z "$RESTORE_TARGET" && -z "$PURGE_TARGET" && -z "$HOLD_TARGET" && -z "$RELEASE_TARGET" && "$CHECK_CONFIG" != true ]]; then
  validate_config_file >/dev/null || exit 1
fi

if [[ -n "$ONLY_PATH" ]]; then
  if ! resolve_existing_path "$ONLY_PATH"; then
    echo "Error: --only-path must resolve to an existing path without line feeds: '$ONLY_PATH'." >&2
    exit 1
  fi
  ONLY_PATH_CANONICAL="$RESOLVED_PATH"
fi

if [[ -n "$EXCLUDE_PATH" ]]; then
  if ! resolve_existing_path "$EXCLUDE_PATH"; then
    echo "Error: --exclude-path must resolve to an existing path without line feeds: '$EXCLUDE_PATH'." >&2
    exit 1
  fi
  EXCLUDE_PATH_CANONICAL="$RESOLVED_PATH"
fi

if [[ "$LIST_TARGETS" == true ]]; then
  list_config_targets || exit 1
  exit 0
fi

if [[ "$CHECK_CONFIG" == true ]]; then
  run_check_config
  exit $?
fi

# Load cleanup-only pattern file pre-lock (non-cleanup modes have exited or skip cleanup).
if [[ -z "${RESTORE_TARGET:-}" && -z "${PURGE_TARGET:-}" && -z "$HOLD_TARGET" && -z "$RELEASE_TARGET" ]]; then
  load_exclude_from_file || exit 1
  build_exclude_find_args
fi

# Only a cleanup run with a positive limit wraps actions in timeout(1).
if [[ "$DRY_RUN" != true && -n "$ACTION_TIMEOUT" && "$ACTION_TIMEOUT" != 0 ]] && ! command -v timeout >/dev/null 2>&1; then
  echo "Error: --action-timeout requires timeout(1) for cleanup runs." >&2
  exit 1
fi

# Serialize mutating runs (non-preview restore/purge, hold/release, and cleanup)
# with an exclusive flock so overlapping timer and manual invocations cannot race on
# the same files or quarantine sessions. Zero waits fail fast and permit missing
# flock; positive waits require flock. Nonlocking modes ignore valid wait values.
# --skip-if-locked turns a lock still busy after the wait into a clean exit 0 that
# runs before any target, session, report, metrics, or log effect, so last-report.txt
# keeps aging and --check-health still catches contention that persists.
if [[ ( ( -n "${RESTORE_TARGET:-}" || -n "${PURGE_TARGET:-}" ) && "$DRY_RUN_EXPLICIT" != true ) || -n "$HOLD_TARGET" || -n "$RELEASE_TARGET" || "$DRY_RUN" != true ]]; then
  lock_backend=flock
  if ! command -v flock >/dev/null 2>&1; then
    lock_backend=""
    if [[ "$LOCK_WAIT" != 0 ]]; then
      echo "Error: --lock-wait requires flock for mutating runs." >&2
      exit 1
    fi
    if [[ "$CFG_SELECTED_QUARANTINE" == true || -n "$RESTORE_TARGET$PURGE_TARGET$HOLD_TARGET$RELEASE_TARGET$TRASH_KEEP_DAYS$TRASH_MAX_SIZE$TRASH_KEEP_LATEST$TRASH_FREE_GOAL" ]]; then
      if command -v python3 >/dev/null 2>&1; then
        lock_backend=python3
      elif [[ -n "$RESTORE_TARGET$PURGE_TARGET$HOLD_TARGET$RELEASE_TARGET$TRASH_KEEP_DAYS$TRASH_MAX_SIZE$TRASH_KEEP_LATEST$TRASH_FREE_GOAL" || -z "$ONLY_PATH" ]] \
           || cfg_selected_quarantine_for_only_path; then
        echo "Error: Quarantine mutations require flock or Python 3 to lock recovery metadata." >&2
        exit 1
      fi
    fi
  fi
  if [[ -n "$lock_backend" ]]; then
    lock_dir="$HOME/.cache/linux-cleaner"
    lock_file="$lock_dir/cleaner.lock"
    if [[ -L "$lock_dir" || -L "$lock_file" ]]; then
      printf '%b%s%b\n' "$RED" "Error: Refusing to open symlinked lock path '$lock_file'." "$NC" >&2
      exit 1
    fi
    if ! (umask 077; mkdir -p -- "$lock_dir"); then
      printf '%b%s%b\n' "$RED" "Error: Failed to create lock directory '$lock_dir'." "$NC" >&2
      exit 1
    fi
    if [[ -L "$lock_dir" || -L "$lock_file" || ! -d "$lock_dir" ]]; then
      printf '%b%s%b\n' "$RED" "Error: Refusing to open symlinked lock path '$lock_file'." "$NC" >&2
      exit 1
    fi
    # Only create a missing lock here. A write-open on an existing FIFO would
    # block before flock could enforce --lock-wait.
    if ! { [[ -e "$lock_file" ]] || (umask 077; : >> "$lock_file"); } 2>/dev/null ||
       [[ -L "$lock_file" || ! -f "$lock_file" ]] || ! exec 9>>"$lock_file"; then
      printf '%b%s%b\n' "$RED" "Error: Failed to open lock file '$lock_file'." "$NC" >&2
      exit 1
    fi
    lock_args=(-n)
    [[ "$LOCK_WAIT" == 0 ]] || lock_args=(-w "$LOCK_WAIT")
    flock_conflict_rc=3 # Outside flock's sysexits.h error range.
    flock_rc=0
    if [[ "$lock_backend" == flock ]]; then
      flock -E "$flock_conflict_rc" "${lock_args[@]}" 9 || flock_rc=$?
    else
      # Lock the same open file description, including against flock(1) users.
      python3 -IBS -c 'import fcntl, sys
try:
    fcntl.flock(9, fcntl.LOCK_EX | fcntl.LOCK_NB)
except BlockingIOError:
    sys.exit(3)' || flock_rc=$?
    fi
    if [[ "$flock_rc" -eq "$flock_conflict_rc" ]]; then
      if [[ "$SKIP_IF_LOCKED" == true ]]; then
        echo "Skipped: another linux-cleaner run holds the lock (${lock_file})." >&2
        exit 0
      fi
      if [[ "$LOCK_WAIT" == 0 ]]; then
        printf '%b%s%b\n' "$RED" "Error: another linux-cleaner run is in progress (lock: ${lock_file})." "$NC" >&2
      else
        echo "Error: Failed to acquire linux-cleaner lock within ${LOCK_WAIT} second(s) (lock: ${lock_file})." >&2
      fi
      exit 1
    elif [[ "$flock_rc" -ne 0 ]]; then
      echo "Error: Failed to lock '$lock_file' ($lock_backend exited with status ${flock_rc})." >&2
      exit 1
    fi
    CLEANER_LOCK_HELD=true
    warn_private_state_location "$lock_dir"
  fi
fi

if [[ -n "$HOLD_TARGET" ]]; then
  set_session_hold hold "$HOLD_TARGET"
  exit 0
fi
if [[ -n "$RELEASE_TARGET" ]]; then
  set_session_hold release "$RELEASE_TARGET"
  exit 0
fi

# Check if restore mode is active
if [[ -n "${RESTORE_TARGET:-}" ]]; then
  restore_quarantine "$RESTORE_TARGET"
  exit 0
fi

# Check if purge mode is active
if [[ -n "${PURGE_TARGET:-}" ]]; then
  purge_quarantine_sessions "$PURGE_TARGET"
  if [[ "$OPERATION_FAILED" = true ]]; then
    exit 1
  fi
  exit 0
fi

# A cleanup can use the report for retry or cooldown before it saves a result.
if [[ "$DRY_RUN" != true ]]; then
  warn_private_state_location "$(_xdg_dir XDG_STATE_HOME "$HOME/.local/state" && printf '/linux-cleaner')"
fi

# Arm failure-metrics export only after pre-lock validation, non-cleanup dispatch,
# and mutation lock acquisition succeed on the cleanup path. A --retry-failed
# refusal (no failed target in the saved report) is covered; the --min-interval
# cooldown skip below disarms it again.
if [[ "$DRY_RUN" == false ]]; then
  CLEANUP_METRICS_ARMED=true
fi

if [[ "$RETRY_FAILED" == true && "$DRY_RUN" != true ]]; then
  load_retry_failed_targets || exit 1
fi

# A mutating run inside the --min-interval cooldown leaves before any disk analysis:
# it reads the saved report under the lock and touches no target, report or metrics.
min_interval_age=0
if [[ "$DRY_RUN" != true ]] && min_interval_cooldown_age_to min_interval_age; then
  echo "Last successful cleanup completed ${min_interval_age}s ago (within --min-interval ${MIN_INTERVAL}); nothing was cleaned."
  CLEANUP_METRICS_ARMED=false
  exit 0
fi

# Header output
status_echo "${BOLD}${BLUE}=== Linux Cache & Temp File Cleaner ===${NC}"
status_echo "Config file: ${YELLOW}$CONFIG_FILE${NC}"
status_echo "Max Risk Level: ${YELLOW}$MAX_RISK${NC}"
if [[ "$TRASH_MODE" = true ]]; then
  status_echo "Trash mode: ${GREEN}ON (Quarantine)${NC}"
else
  status_echo "Trash mode: ${RED}OFF (Permanent deletion)${NC}"
fi
status_echo ""

# Arrays to store processed target info
parsed_names=()
parsed_paths=()
parsed_identities=()
parsed_git_checks=()
parsed_sizes=()
# Blocked targets keep parsed_sizes at 0 so JSON bytes and --min-reclaim ignore
# them. This parallel array holds the would-reclaim estimate instead.
parsed_in_use_bytes=()
parsed_exists=()
parsed_safety=()
parsed_ages=()
parsed_idle=()
parsed_risks=()
parsed_cmds=()
# Per-row TRASH_POLICY: "quarantine" (always quarantined) or "inherit" (follows --trash).
parsed_trash_policies=()
parsed_procs=()
parsed_sudos=()
parsed_statuses=()
parsed_reasons=()
declare -A eligible_target_names=() eligible_operations=()

json_names=()
json_paths=()
json_risks=()
json_bytes=()
json_runtime_sized=()
json_statuses=()
json_reasons=()
json_descs=()
json_ages=()
json_trash_policies=()
json_matches=()

total_reclaimable_bytes=0
total_in_use_bytes=0
hidden_medium=0
hidden_danger=0
hidden_risk_names=""
hidden_risk_name_list=()
declare -A hidden_risk_seen=()
# Targets whose process starts after planning, blocked again in the cleanup loop.
runtime_blocked_count=0
runtime_blocked_bytes=0

# Collect configured and built-in protected paths before target analysis.
PROTECTED_PATHS=()
collect_protected_paths() {
  local line f1 f2 expanded stripped canonical
  PROTECTED_PATHS=()
  if [[ "${_CFG_REC_LOADED:-false}" != true || "${_CFG_REC_LOADED_CONFIG:-}" != "$CONFIG_FILE" ]]; then
    load_config_lines || return 1
  fi
  for line in "${CFG_REC_LINES[@]}"; do
    IFS='|' read -r f1 f2 _ <<< "$line"
    trim_to f1 "$f1"
    [[ "$f1" == "protect" ]] || continue
    trim_to f2 "$f2"
    if ! expand_path_safe "$f2" expanded; then
      echo "Error: protect PATH has unsafe path expansion" >&2
      return 1
    fi
    stripped=$(strip_trailing_slashes "$expanded")
    if ! canonical=$(canonicalize_physical "$stripped"); then
      echo "Error: could not resolve protect PATH" >&2
      return 1
    fi
    PROTECTED_PATHS+=("$canonical")
  done
  # Keep undo data, operation history and the live lock out of cleanup targets.
  # An unresolvable HOME needs no entry: the safety check already marks targets
  # under it unsafe.
  if canonical=$(canonicalize_physical "$HOME/.cache/linux-cleaner"); then
    PROTECTED_PATHS+=("$canonical")
  fi
}

# True when canonical target path equals, lies under, or contains a protected path
# (whole path components only: /opt/a does not match /opt/ab).
is_path_protected() {
  local target="$1" p
  for p in "${PROTECTED_PATHS[@]}"; do
    if [[ "$p" == / || "$target" == "$p" || "$target" == "$p"/* || "$p" == "$target"/* ]]; then
      return 0
    fi
  done
  return 1
}

collect_protected_paths || exit 1

# First pass: Parse config line-by-line safely and analyze targets
status_echo "${BOLD}Analyzing targets...${NC}"

# Read configuration file line by line
_CFG_EMITTED_ROWS=()
EXPAND_CONFIG_READ_ERROR=false
config_src_file="$CONFIG_FILE"
config_lineno=0
while read_expanded_config_row; do
  _CFG_EMITTED_ROWS["${config_src_file}:${config_lineno}"]=1
  # validate_config_file already rejected malformed records (field count, empty
  # NAME/PATH, CHECK_PROCESSES, CUSTOM_ACTION, risk, MIN_AGE_DAYS) before this runs.
  IFS='|' read -r risk name raw_path desc min_age check_procs custom_clean_cmd trash_policy <<< "$config_line"
  trim_to risk "$risk"
  [[ -z "$risk" || "$risk" =~ ^# ]] && continue

  trim_to name "$name"
  trim_to raw_path "$raw_path"
  trim_to desc "$desc"
  trim_to min_age "$min_age"
  trim_to check_procs "${check_procs:-}"
  trim_to custom_clean_cmd "${custom_clean_cmd:-}"
  trim_to trash_policy "${trash_policy:-}"
  # validate_config_file allows only '' or 'quarantine'; empty inherits --trash.
  trash_policy="${trash_policy:-inherit}"
  set_target_exclusions "$custom_clean_cmd"

  select_target_name "$name" || continue
  select_target_path "$raw_path" "$custom_clean_cmd" "$config_match" || continue
  select_target_action "$custom_clean_cmd" || continue
  # --min-age skips action:* rows at every risk level, so they must leave before the
  # risk ceiling counts them as hidden, and a selected row above the ceiling still
  # counts as a --min-age match.
  if [[ -n "$MIN_AGE_OVERRIDE" ]]; then
    [[ "$custom_clean_cmd" == action:* ]] && continue
    age_filter_matched=true
    age_filter_matched_count=$((age_filter_matched_count + 1))
  fi

  # Map risk levels
  target_risk_int=0
  if ! _risk_to_int_to target_risk_int "$risk"; then
    risk_to_int "$risk" "${config_src_file}:${config_lineno}: " || exit 1
  fi
  if [[ $target_risk_int -gt $MAX_RISK_INT ]]; then
    case "$target_risk_int" in
      2) hidden_medium=$((hidden_medium + 1)) ;;
      3) hidden_danger=$((hidden_danger + 1)) ;;
    esac
    # A wildcard row expands to one record per match; name it once.
    if [[ -z "${hidden_risk_seen[$name]+set}" ]]; then
      hidden_risk_seen[$name]=1
      hidden_risk_names+="${hidden_risk_names:+, }$name"
      hidden_risk_name_list+=("$name")
    fi
    continue
  fi
  
  # An empty age means the whole directory (effective 0).
  [[ -z "$min_age" ]] && min_age=0
  if [[ -n "$MIN_AGE_OVERRIDE" ]]; then
    row_age=${min_age#"${min_age%%[!0]*}"}
    row_age=${row_age:-0}
    # shellcheck disable=SC2071
    if [[ ${#MIN_AGE_OVERRIDE} -gt ${#row_age} || ( ${#MIN_AGE_OVERRIDE} -eq ${#row_age} && "$MIN_AGE_OVERRIDE" > "$row_age" ) ]]; then
      min_age="$MIN_AGE_OVERRIDE"
    fi
  fi
  effective_age="$min_age"
  idle_age=0
  if [[ "$custom_clean_cmd" == "filter:cxx_build" ]] && has_positive_age "$min_age"; then
    effective_age=0
    idle_age="$min_age"
  fi
  
  # Safe path expansions & cleanup trailing slashes
  expanded_path="$config_match"
  if [[ -z "$expanded_path" ]] && ! expand_path_safe "$raw_path" expanded_path; then
    printf 'Error: %s:%s: target PATH has unsafe path expansion\n' "$config_src_file" "$config_lineno" >&2
    exit 1
  fi
  stripped_path=$(strip_trailing_slashes "$expanded_path")
  # The symlink refusal must look past trailing "." and ".." components: "link/."
  # resolves to the link's target and "link/.." to that target's parent, while
  # [[ -L ]] on the full path follows the link and sees a directory.
  symlink_probe="$stripped_path"
  while [[ "$symlink_probe" == ?*/. || "$symlink_probe" == ?*/.. ]]; do
    symlink_probe=${symlink_probe%/*}
    while [[ "$symlink_probe" == ?*/ ]]; do symlink_probe=${symlink_probe%/}; done
  done
  
  # Resolve to canonical; a failed final symlink stays display-only and refused.
  safety_status=0
  defer_blocked_resolve=false
  if [[ -n "$ONLY_PATH" ]]; then
    path="$SELECTED_TARGET_PATH"
  elif ! path=$(canonicalize_physical "$stripped_path"); then
    if [[ -L "$symlink_probe" ]]; then
      path="$stripped_path"
      safety_status=3
    elif [[ "$custom_clean_cmd" != action:* ]] && path_lookup_blocked "$stripped_path"; then
      # An unsearchable ancestor blocked unprivileged stat before '..'; defer
      # resolution and safety checks until root access is evaluated below.
      path="$stripped_path"
      defer_blocked_resolve=true
    else
      printf 'Error: %s:%s: could not resolve target PATH\n' "$config_src_file" "$config_lineno" >&2
      exit 1
    fi
  fi

  # Quarantine records split on '|', so a resolved path holding one would restore
  # to a truncated path. (A resolved newline already aborts in canonicalize_physical.)
  if [[ "$defer_blocked_resolve" != true && "$path" == *'|'* ]]; then
    safety_status=4
  fi

  # Keep a failed-resolution symlink refused even if the leaf changes afterward.
  if [[ "$defer_blocked_resolve" != true && "$safety_status" -eq 0 ]]; then
    if [[ -L "$symlink_probe" ]]; then
      safety_status=3
    else
      check_path_safety "$path" || safety_status=$?
    fi
  fi
  
  exists=false
  size_bytes=0
  in_use_bytes=0
  runtime_sized=false
  use_sudo=false
  target_status=""
  target_reason=""
  eligible_message=""
  planned_identity=""
  CLEANUP_GIT_CHECK=none
  
  if [[ $safety_status -eq 1 ]]; then
    target_status=unsafe
    status_echo "  [${RED}UNSAFE${NC}] $name: Path '$path' is a protected system directory! Skipping."
  elif [[ $safety_status -eq 3 ]]; then
    target_status=symlink
    status_echo "  [${RED}SYMLINK${NC}] $name: Refusing to delete symlink target '$path'. Skipping."
    safety_status=1 # Treat as completely unsafe to skip deletion later
  elif [[ $safety_status -eq 4 ]]; then
    target_status=skipped
    target_reason="resolved path contains '|'"
    status_echo "  [${YELLOW}SKIP${NC}] $name: skipped: $target_reason."
    safety_status=1
  elif [[ "$defer_blocked_resolve" != true ]] && is_path_protected "$path"; then
    target_status=protected
    target_reason="protected by config"
    debug_echo "  [PROTECTED] $name: '$path' is protected by the config. Skipping."
    safety_status=1 # Treat as unsafe to skip deletion later
  elif [[ "$defer_blocked_resolve" != true && "$custom_clean_cmd" != action:* && "/${path%/}/" == */.git/* ]] \
       && { path_present false "$path" || path_lookup_blocked "$path"; }; then
    # Refused by name before any sudo probe or prompt: the answer cannot change
    # with privileges, even when the .git or its parent is unreadable.
    target_status=skipped
    target_reason="git repository metadata"
    status_echo "  [${YELLOW}SKIP${NC}] $name: skipped: '$path' is git repository metadata."
    safety_status=1
  else
    # safety_status 2 (outside HOME) is cleaned like an in-HOME target.
    if [[ "$custom_clean_cmd" == action:* ]] \
         && required_bin=$(action_required_binary "$custom_clean_cmd") \
         && [[ -n "$required_bin" ]] \
         && ! command -v "$required_bin" >/dev/null 2>&1; then
      target_status=skipped
      target_reason="'$required_bin' not available"
      status_echo "  [${YELLOW}SKIP${NC}] $name: skipped: '$required_bin' not available on this platform."
    else
      # Check if running processes block this target
      process_status=0
      running_proc=$(is_process_running "$check_procs") || process_status=$?
      running_pid=""
      if [[ "$running_proc" == *$'\n'* ]]; then
        running_pid="${running_proc#*$'\n'}"
        running_proc="${running_proc%%$'\n'*}"
      fi
      if [[ "$process_status" -eq 2 ]]; then
        target_status=skipped
        target_reason="process check failed for '$running_proc'"
        status_echo "  [${YELLOW}SKIP${NC}] $name: skipped: $target_reason."
      elif [[ "$process_status" -eq 0 ]]; then
        target_status=blocked
        target_reason="process '$running_proc' is active"
        # set_target_exclusions already ran for this row, so the estimate uses its patterns.
        in_use_bytes=$(blocked_in_use_bytes "$path" "$effective_age" "$idle_age" "$custom_clean_cmd")
        in_use_note=""
        if [[ "$in_use_bytes" -gt 0 ]]; then
          in_use_note="; $(format_bytes "$in_use_bytes") would be reclaimable otherwise"
        fi
        status_echo "  [${YELLOW}BLOCKED${NC}] $name: Skip cleanup because process '$running_proc' is active${in_use_note}.${running_pid:+ (pid $running_pid)}"
      else
        # Determine if sudo is needed. A dry-run only probes with sudo -n and
        # never prompts. A real run skips the target when privileges are unavailable.
        requires_sudo=false
        root_unavailable=false
        lookup_was_blocked=false
        # Check both resolved and configured paths: unprivileged '..' collapse
        # can hide an unsearchable parent (e.g. /srv/priv/link/.. -> /srv/priv).
        if [[ "$custom_clean_cmd" != action:* ]] \
           && { path_lookup_blocked "$path" || path_lookup_blocked "$stripped_path"; }; then
          lookup_was_blocked=true
        fi
        if { [[ "$custom_clean_cmd" == action:* ]] && ! action_is_user_level "$custom_clean_cmd"; } || \
           { [[ "$custom_clean_cmd" != action:* && -e "$path" ]] && { [[ ! -r "$path" ]] || [[ -d "$path" && ! -x "$path" ]]; }; } || \
           [[ "$lookup_was_blocked" == true ]] || \
           { [[ "$custom_clean_cmd" != action:* && "$safety_status" -eq 2 ]] && path_present false "$path" && \
             { { { [[ ! -d "$path" ]] || { ! has_positive_age "$effective_age" && [[ "$TARGET_EXCLUDE_ACTIVE" != true ]]; }; } && \
                 _parent_blocks_unlink "$path"; } || \
               [[ -d "$path" && ! -w "$path" ]] || \
               _sticky_dir_target_needs_root "$path"; }; }; then
          requires_sudo=true
          # A readable filter:cxx_build tree with a recent non-excluded file is active
          # regardless of root visibility, so skip root elevation and [ROOT] reporting.
          if has_positive_age "$idle_age" \
             && [[ "$custom_clean_cmd" != action:* ]] \
             && [[ "$lookup_was_blocked" != true ]] \
             && [[ -e "$path" && -r "$path" && ( ! -d "$path" || -x "$path" ) ]] \
             && [[ -n $(with_sudo false find "$path" "${EXCLUDE_FIND_ARGS[@]}" -mtime -"$idle_age" -print -quit 2>/dev/null) ]]; then
            requires_sudo=false
          fi
          if [[ "$requires_sudo" == true ]]; then
            if [[ "$DRY_RUN" = false ]]; then
              if [[ "$target_risk_int" -eq 3 && "$YES_DANGER" != true && -n "$JSON_RESULT_FD" ]]; then
                # --json never prompts: skip now, before a path hidden without root reads as missing.
                root_unavailable=true
                use_sudo=false
                target_status=skipped
                target_reason="danger target needs --yes-danger under --json"
                printf "  Skipping danger target '%s' (%s): --json does not prompt; add --yes-danger to clean it.\n" "$name" "$path" >&2
              elif ensure_sudo; then
                use_sudo=true
              else
                root_unavailable=true
                use_sudo=false
                target_status=skipped
                target_reason="requires root"
                warn_root_skip "$name" "$path" "$risk" "$trash_policy" "$custom_clean_cmd"
              fi
            elif [[ "${NO_SUDO:-false}" == true ]]; then
              root_unavailable=true
              use_sudo=false
              target_status=skipped
              target_reason="requires root"
              status_echo "  [${YELLOW}SKIP${NC}] $name: skipped: $target_reason."
            elif sudo -n true 2>/dev/null; then
              use_sudo=true
            else
              use_sudo=false
            fi
          fi
        fi

        # Unprivileged canonicalize_physical could not enter a root-only ancestor;
        # resolve once as root and re-run the same safety gates on the real path.
        if [[ "$use_sudo" == true && "$root_unavailable" != true && "$lookup_was_blocked" == true ]]; then
          root_resolve_rc=0
          root_resolved=""
          root_resolved=$(canonicalize_physical_privileged "$stripped_path" "$symlink_probe") || root_resolve_rc=$?
          if [[ "$root_resolve_rc" -eq 3 ]]; then
            target_status=symlink
            status_echo "  [${RED}SYMLINK${NC}] $name: Refusing to delete symlink target '$path'. Skipping."
            safety_status=1
          elif [[ ( "$root_resolve_rc" -ne 0 && "$root_resolve_rc" -ne 2 ) || -z "$root_resolved" ]]; then
            target_status=skipped
            target_reason="could not resolve target path as root"
            status_echo "  [${YELLOW}SKIP${NC}] $name: skipped: $target_reason."
            safety_status=1
          else
            path="$root_resolved"
            # Re-apply path filters only when the target exists as root, matching
            # unprivileged select_target_path (realpath -e); a dropped row gives
            # back what it added to the check_target_selection counts.
            root_filter_drop=false
            if [[ "$root_resolve_rc" -eq 0 ]]; then
              if [[ -n "$ONLY_PATH" ]] && ! path_matches_only_canonical "$path"; then
                _undo_selection_count path_filter_matched path_filter_matched_count
                if [[ -n "$EXCLUDE_PATH" ]]; then
                  _undo_selection_count exclude_path_kept exclude_path_kept_count
                fi
                root_filter_drop=true
              elif [[ -n "$EXCLUDE_PATH" ]] && path_matches_exclude_canonical "$path"; then
                _undo_selection_count exclude_path_kept exclude_path_kept_count
                root_filter_drop=true
              fi
            fi
            if [[ "$root_filter_drop" == true ]]; then
              if [[ "$SKIP_ACTIONS" == true ]]; then
                _undo_selection_count action_filter_kept action_filter_kept_count
              fi
              if [[ -n "$MIN_AGE_OVERRIDE" ]]; then
                _undo_selection_count age_filter_matched age_filter_matched_count
              fi
              continue
            fi
            safety_status=0
            if [[ "$path" == *'|'* ]]; then
              safety_status=4
            else
              check_path_safety "$path" || safety_status=$?
            fi
            if [[ $safety_status -eq 1 ]]; then
              target_status=unsafe
              status_echo "  [${RED}UNSAFE${NC}] $name: Path '$path' is a protected system directory! Skipping."
            elif [[ $safety_status -eq 3 ]]; then
              target_status=symlink
              status_echo "  [${RED}SYMLINK${NC}] $name: Refusing to delete symlink target '$path'. Skipping."
              safety_status=1
            elif [[ $safety_status -eq 4 ]]; then
              target_status=skipped
              target_reason="resolved path contains '|'"
              status_echo "  [${YELLOW}SKIP${NC}] $name: skipped: $target_reason."
              safety_status=1
            elif is_path_protected "$path"; then
              target_status=protected
              target_reason="protected by config"
              debug_echo "  [PROTECTED] $name: '$path' is protected by the config. Skipping."
              safety_status=1
            elif [[ "/${path%/}/" == */.git/* ]]; then
              target_status=skipped
              target_reason="git repository metadata"
              status_echo "  [${YELLOW}SKIP${NC}] $name: skipped: '$path' is git repository metadata."
              safety_status=1
            fi
          fi
        fi

        if [[ "$root_unavailable" == true || "$safety_status" -eq 1 ]]; then
          :
        elif [[ -e "$path" || "$use_sudo" == true ]] \
             && ! target_reason=$(check_cleanup_mounts "$use_sudo" "$path" "$custom_clean_cmd" "$effective_age"); then
          target_status=skipped
          status_echo "  [${YELLOW}SKIP${NC}] $name: skipped: $target_reason."
        elif ! check_cleanup_git "$name" "$path"; then
          target_status=skipped
          target_reason="$CLEANUP_GIT_REASON"
        elif [[ "$DRY_RUN" = true ]] && [[ "$requires_sudo" = true ]] && [[ "$use_sudo" = false ]]; then
          # The preview cannot prompt for sudo. Count only a complete unprivileged scan.
          target_status=root
          exists=true
          size_bytes=$(get_size_bytes "$path" "$effective_age" false) || size_bytes=0
          if [[ "$size_bytes" -gt 0 ]]; then
            readable_size=$(format_bytes "$size_bytes")
            eligible_message="  [${YELLOW}ROOT${NC}] $name ($readable_size): Requires sudo; size may be inaccurate and sudo is required for cleanup."
          else
            eligible_message="  [${YELLOW}ROOT${NC}] $name: Requires sudo; size is unavailable in dry-run."
          fi
        else
          if path_present "$use_sudo" "$path"; then
            activity_out=""
            activity_rc=0
            if has_positive_age "$idle_age"; then
              activity_out=$(with_sudo "$use_sudo" find "$path" "${EXCLUDE_FIND_ARGS[@]}" -mtime -"$idle_age" -print -quit 2>/dev/null) || activity_rc=$?
            fi
            if [[ "$custom_clean_cmd" == "action:trash_expire" ]]; then
              trash_scan_rc=0
              trash_bad_path=""
              trash_expired_count=0
              trash_expired_bytes=0
              trash_expire_preview "$path" "$effective_age" trash_expired_count trash_expired_bytes trash_bad_path || trash_scan_rc=$?
              if [[ "$trash_scan_rc" -eq 2 ]]; then
                target_status=symlink
                status_echo "  [${RED}SYMLINK${NC}] $name: Refusing to expire trash: '$trash_bad_path' is a symlink. Skipping."
                safety_status=1
              elif [[ "$trash_scan_rc" -ne 0 ]]; then
                target_status=skipped
                if [[ "$trash_scan_rc" -eq 3 ]]; then
                  target_reason="incomplete size scan"
                else
                  target_reason="invalid trash directory '$trash_bad_path'"
                fi
                status_echo "  [${YELLOW}SKIP${NC}] $name: skipped: $target_reason."
                safety_status=1
              elif [[ "$trash_expired_count" -gt 0 ]]; then
                size_bytes="$trash_expired_bytes"
                readable_size=$(format_bytes "$size_bytes")
                exists=true
                target_status=found
                outside_home_suffix=""
                [[ $safety_status -eq 2 ]] && outside_home_suffix=" (outside HOME)"
                eligible_message="  [${GREEN}FOUND${NC}] $name ($readable_size, ${trash_expired_count} expired): $desc (Deleted > $effective_age days)$outside_home_suffix"
              else
                target_status=clean
                debug_echo "  [${BLUE}CLEAN${NC}] $name: No trash entries deleted more than $effective_age days ago."
              fi
            elif action_is_user_level "$custom_clean_cmd"; then
              size_bytes=0
              runtime_sized=true
              exists=true
              target_status=found
              outside_home_suffix=""
              [[ $safety_status -eq 2 ]] && outside_home_suffix=" (outside HOME)"
              eligible_message="  [${GREEN}FOUND${NC}] $name: size measured at run time ($(action_display_command "$custom_clean_cmd"))$outside_home_suffix"
            elif [[ -n "$activity_out" ]]; then
              target_status=clean
              debug_echo "  [${BLUE}CLEAN${NC}] $name: active within $idle_age days."
            elif [[ "$activity_rc" -ne 0 ]]; then
              target_status=skipped
              target_reason="activity check failed"
              status_echo "  [${YELLOW}SKIP${NC}] $name: skipped: $target_reason."
            elif [[ "$DRY_RUN" == false && "$custom_clean_cmd" != action:* ]] \
                 && { ! planned_identity=$(cleanup_target_identity "$use_sudo" "$path") || [[ -z "$planned_identity" ]]; }; then
              target_status=skipped
              target_reason="could not verify target identity"
              status_echo "  [${YELLOW}SKIP${NC}] $name: skipped: $target_reason."
            elif ! measurement=$(measure_eligible_size "$path" "$effective_age" "$use_sudo"); then
              target_status=skipped
              target_reason="incomplete size scan"
              status_echo "  [${YELLOW}SKIP${NC}] $name: skipped: $target_reason."
            else
              read -r size_bytes should_clean <<< "$measurement"
              readable_size=$(format_bytes "$size_bytes")

              if [[ "$should_clean" = true ]]; then
                exists=true
                target_status=found
                outside_home_suffix=""
                [[ $safety_status -eq 2 ]] && outside_home_suffix=" (outside HOME)"
                if has_positive_age "$idle_age"; then
                  eligible_message="  [${GREEN}FOUND${NC}] $name ($readable_size): $desc (Idle > $idle_age days)$outside_home_suffix"
                elif has_positive_age "$effective_age"; then
                  eligible_message="  [${GREEN}FOUND${NC}] $name ($readable_size): $desc (Files > $effective_age days)$outside_home_suffix"
                else
                  eligible_message="  [${GREEN}FOUND${NC}] $name ($readable_size): $desc$outside_home_suffix"
                fi
              else
                target_status=clean
                if has_positive_age "$effective_age"; then
                  debug_echo "  [${BLUE}CLEAN${NC}] $name: No files older than $effective_age days."
                else
                  debug_echo "  [${BLUE}CLEAN${NC}] $name: Target size is 0 B."
                fi
              fi
            fi
          else
            target_status=missing
            debug_echo "  [${BLUE}CLEAN${NC}] $name: Path '$path' does not exist."
          fi
        fi
      fi
    fi
  fi

  # This row's --show-matches JSON array; empty when the row is not listed.
  row_matches_json=""
  if [[ "$exists" == true ]]; then
    # Only eligible rows claim a physical path. Include every execution guard so a
    # duplicate cannot bypass a danger prompt, age filter or process recheck.
    disposition=permanent
    if [[ "$custom_clean_cmd" != action:* ]] && target_uses_trash "$trash_policy"; then
      disposition=quarantine
      [[ "$DRY_RUN" == true ]] || require_quarantine_lock
    fi
    # Config fields cannot contain '|'. Compare decimal ages without leading zeroes.
    operation="$target_risk_int|${min_age#"${min_age%%[!0]*}"}|$check_procs|$custom_clean_cmd|$disposition|$use_sudo"
    if [[ -n "${eligible_target_names[$path]+set}" ]]; then
      if [[ "${eligible_operations[$path]}" != "$operation" ]]; then
        printf "Error: overlapping cleanup rows '%s' and '%s' request different handling for '%s'.\n" \
          "${eligible_target_names[$path]}" "$name" "$path" >&2
        exit 1
      fi
      exists=false
      size_bytes=0
      runtime_sized=false
      target_status=skipped
      target_reason="duplicate of '${eligible_target_names[$path]}'"
      status_echo "  [${YELLOW}SKIP${NC}] $name: skipped: $target_reason."
    else
      eligible_target_names["$path"]="$name"
      eligible_operations["$path"]="$operation"
      if [[ "$target_status" == root ]]; then
        status_echo "$eligible_message"
      else
        debug_echo "$eligible_message"
        if [[ "$SHOW_MATCHES" == true && "$custom_clean_cmd" != action:* ]]; then
          if [[ "$JSON_OUTPUT" == true ]]; then
            matching_paths_json_to row_matches_json "$path" "$effective_age" "$use_sudo"
          elif [[ "$QUIET" != true ]]; then
            print_matching_paths "$path" "$effective_age" "$use_sudo"
          fi
        fi
      fi
    fi
  fi

  if [[ "$JSON_OUTPUT" == true ]]; then
    json_names+=("$name")
    json_paths+=("$path")
    json_risks+=("$risk")
    json_bytes+=("$size_bytes")
    json_runtime_sized+=("$runtime_sized")
    json_statuses+=("${target_status:-skipped}")
    json_reasons+=("${target_reason:-}")
    json_descs+=("$desc")
    json_ages+=("$min_age")
    json_trash_policies+=("$trash_policy")
    json_matches+=("$row_matches_json")
  fi

  # Keep track of valid targets for execution
  parsed_names+=("$name")
  parsed_paths+=("$path")
  parsed_identities+=("$planned_identity")
  parsed_git_checks+=("$CLEANUP_GIT_CHECK")
  parsed_sizes+=("$size_bytes")
  parsed_in_use_bytes+=("$in_use_bytes")
  total_in_use_bytes=$((total_in_use_bytes + in_use_bytes))
  parsed_exists+=("$exists")
  parsed_safety+=("$safety_status")
  parsed_ages+=("$effective_age")
  parsed_idle+=("$idle_age")
  parsed_risks+=("$risk")
  parsed_cmds+=("$custom_clean_cmd")
  parsed_trash_policies+=("$trash_policy")
  parsed_procs+=("$check_procs")
  parsed_sudos+=("$use_sudo")
  parsed_statuses+=("${target_status:-skipped}")
  parsed_reasons+=("${target_reason:-}")

done < <(expand_config_globs)
[[ "$EXPAND_CONFIG_READ_ERROR" != true ]] || exit 1

record_configured_target_names || exit 1
check_target_selection || exit 1

# An ancestor and a descendant cannot independently own the same tree. Check
# complete path components after selection so either config order is refused.
for path in "${!eligible_target_names[@]}"; do
  ancestor="$path"
  while [[ "$ancestor" == */* ]]; do
    ancestor=${ancestor%/*}
    [[ -n "$ancestor" ]] || break
    if [[ -n "${eligible_target_names[$ancestor]+set}" ]]; then
      printf "Error: overlapping cleanup rows '%s' (%s) and '%s' (%s) target nested paths.\n" \
        "${eligible_target_names[$ancestor]}" "$ancestor" "${eligible_target_names[$path]}" "$path" >&2
      exit 1
    fi
  done
done

# User-level prune rows count as cleanable even at 0 B.
has_cleanable_target=false
permanent_actions=()
for i in "${!parsed_exists[@]}"; do
  if [[ "${parsed_exists[$i]}" == true && "${parsed_safety[$i]}" -ne 1 ]]; then
    has_cleanable_target=true
    total_reclaimable_bytes=$((total_reclaimable_bytes + parsed_sizes[i]))
    if [[ "$TRASH_MODE" == true && "${parsed_cmds[$i]}" == action:* ]]; then
      permanent_actions+=("${parsed_names[$i]} (${parsed_cmds[$i]})")
    fi
  fi
done

if [[ "$JSON_OUTPUT" != true ]]; then
  echo
  echo -e "${BOLD}Total potential space savings: ${GREEN}$(format_bytes "$total_reclaimable_bytes")${NC}"
  if [[ "$total_in_use_bytes" -gt 0 ]]; then
    echo "Held by active processes: $(format_bytes "$total_in_use_bytes") (not counted above)"
  fi
  echo

  # Captured once, with no color codes (the printer uses printf, not the color vars).
  PLAN_REPORT_TEXT=$(print_plan_report)
  if [[ "$QUIET" != true ]]; then
    printf '%s\n\n' "$PLAN_REPORT_TEXT"
  fi
  print_timer_note
elif [[ -n "$JSON_RESULT_FD" ]]; then
  # Not shown, but saved: the report (and so the --json result) keeps the plan.
  PLAN_REPORT_TEXT=$(print_plan_report)
fi

home_free_bytes=0
# A zero threshold disables the gate, like --min-reclaim 0.
if [[ "$MIN_FREE_BYTES" -gt 0 ]]; then
  # An unreadable value stays empty so it is not mistaken for 0 free.
  home_free_bytes=$({ df -B1 --output=avail -- "${MIN_FREE_PATH:-$HOME}" 2>/dev/null || true; } | awk 'NR>1 && $1 ~ /^[0-9]+$/ {v=$1} END {print v}')
  if [[ -z "$home_free_bytes" ]]; then
    printf '%b%s%b\n' "$YELLOW" "Warning: cannot read free space on the filesystem holding ${MIN_FREE_PATH:-HOME}; --min-free ${MIN_FREE} is ignored this run." "$NC" >&2
    home_free_bytes=0
  fi
fi

min_interval_active=false
min_interval_age=0
if min_interval_cooldown_age_to min_interval_age; then
  min_interval_active=true
fi

preview_would_skip=null
if [[ "$min_interval_active" == true ]]; then
  preview_would_skip='"skipped_within_min_interval"'
elif [[ -n "$MIN_RECLAIM" && "$total_reclaimable_bytes" -lt "$MIN_RECLAIM_BYTES" ]]; then
  preview_would_skip='"skipped_below_min_reclaim"'
elif [[ -n "$MAX_RECLAIM" && "$total_reclaimable_bytes" -gt "$MAX_RECLAIM_BYTES" ]]; then
  preview_would_skip='"skipped_above_max_reclaim"'
elif [[ "$MIN_FREE_BYTES" -gt 0 && "$home_free_bytes" -ge "$MIN_FREE_BYTES" ]]; then
  preview_would_skip='"skipped_at_or_above_min_free"'
elif [[ "$total_reclaimable_bytes" -eq 0 && "$has_cleanable_target" != true ]]; then
  preview_would_skip='"nothing_to_clean"'
  if (( ${#incomplete_discovery[@]} )); then
    preview_would_skip='"discovery_incomplete"'
  fi
fi
# The cleanup loop probes --free-goal before its first target too, so a goal already
# met means a cleanup run would stop before touching anything. Probed only when every
# earlier gate passed (they keep precedence) and only in a dry run (a mutating run
# probes in its loop, which warns on its own).
preview_free_goal_avail=""
if [[ "$DRY_RUN" == true && "$preview_would_skip" == null ]] && (( FREE_GOAL_BYTES > 0 )); then
  preview_free_goal_avail=$(exec 9>&- 8>&- 7<&- 6<&-; get_fs_avail_bytes "${MIN_FREE_PATH:-$HOME}" false)
  if [[ -z "$preview_free_goal_avail" ]]; then
    # An unreadable value is not 0 free: warn once and leave the verdict unchanged.
    printf '%b%s%b\n' "$YELLOW" "Warning: cannot read free space on the filesystem holding ${MIN_FREE_PATH:-HOME}; --free-goal ${FREE_GOAL} is ignored this run." "$NC" >&2
  elif (( ${#preview_free_goal_avail} > 18 )) || (( preview_free_goal_avail >= FREE_GOAL_BYTES )); then
    preview_would_skip='"free_goal_reached"'
  fi
fi
if [[ "$DRY_RUN" == true ]]; then
  write_preview_metrics
  notify_preview_due
fi
preview_exit_status=0
if [[ "$EXIT_CODE" == true && "$preview_would_skip" == null ]]; then
  preview_exit_status=2
fi

if [[ "$JSON_OUTPUT" == true && -z "$JSON_RESULT_FD" ]]; then
  emit_dry_run_json
  exit "$preview_exit_status"
fi

# If dry-run is specified, we stop here
if [[ "$DRY_RUN" = true ]]; then
  status_echo "${YELLOW}Dry-run mode active. No files were modified.${NC}"
  if [[ "$min_interval_active" == true ]]; then
    status_echo "Last successful cleanup completed ${min_interval_age}s ago (within --min-interval ${MIN_INTERVAL}): a cleanup run would skip."
  elif [[ -n "$MIN_RECLAIM" && "$total_reclaimable_bytes" -lt "$MIN_RECLAIM_BYTES" ]]; then
    status_echo "Below --min-reclaim ${MIN_RECLAIM}: a cleanup run would skip."
  elif [[ -n "$MAX_RECLAIM" && "$total_reclaimable_bytes" -gt "$MAX_RECLAIM_BYTES" ]]; then
    status_echo "Above --max-reclaim ${MAX_RECLAIM}: a cleanup run would skip."
  elif [[ "$MIN_FREE_BYTES" -gt 0 && "$home_free_bytes" -ge "$MIN_FREE_BYTES" ]]; then
    status_echo "Free space $(format_bytes "$home_free_bytes") is at or above --min-free ${MIN_FREE}: a cleanup run would skip."
  elif [[ "$preview_would_skip" == '"free_goal_reached"' ]]; then
    status_echo "Free space $(format_bytes "$preview_free_goal_avail") is at or above --free-goal ${FREE_GOAL}: a cleanup run would stop before its first target."
  fi
  # Inline retention is the one permanent step of a quarantine run, and it runs even
  # when the cleanup skips (only the --min-interval cooldown exits before it). List
  # what each selector would purge now, in apply_trash_retention's order, through the
  # read-only, lock-free --purge-sessions dry-run path; a subshell contains its exits.
  if [[ "$QUIET" != true && "$min_interval_active" != true ]] \
     && { [[ -n "$TRASH_KEEP_DAYS" || -n "$TRASH_MAX_SIZE" || -n "$TRASH_KEEP_LATEST" ]] || (( TRASH_FREE_GOAL_BYTES > 0 )); }; then
    retention_preview_selectors=()
    [[ -n "$TRASH_KEEP_DAYS" ]] && retention_preview_selectors+=("older-than:$TRASH_KEEP_DAYS")
    [[ -n "$TRASH_MAX_SIZE" ]] && retention_preview_selectors+=("max-size:$TRASH_MAX_SIZE")
    [[ -n "$TRASH_KEEP_LATEST" ]] && retention_preview_selectors+=("keep-latest:$TRASH_KEEP_LATEST")
    (( TRASH_FREE_GOAL_BYTES > 0 )) && retention_preview_selectors+=("free-goal:$TRASH_FREE_GOAL")
    status_echo "Retention preview (a cleanup run would purge after cleaning):"
    for retention_preview_selector in "${retention_preview_selectors[@]}"; do
      if ! ( DRY_RUN_EXPLICIT=true; JSON_OUTPUT=false; purge_quarantine_sessions "$retention_preview_selector" ) 9>&- 8>&- 7<&- 6<&-; then
        printf '%b%s%b\n' "$YELLOW" "Warning: retention preview for ${retention_preview_selector} is unavailable." "$NC" >&2
      fi
    done
    status_echo "Note: each retention selector above is evaluated against the current sessions; a cleanup run applies them in order, so a later one can select fewer, and counts its own new quarantine session toward max-size and keep-latest, so those can select more."
    if (( TRASH_FREE_GOAL_BYTES > 0 )); then
      status_echo "Note: a cleanup run measures free-goal after cleaning and never counts or purges its own new session, so free-goal can select fewer."
    fi
  fi
  if [[ "$preview_would_skip" == null ]]; then
    # Repeat the options that shaped this preview, so the apply run plans the same targets.
    next_args=(cleaner --clean)
    if [[ "$ENV_FILE_CLI" == true ]]; then
      next_args+=(--env-file "$ENV_FILE" "${env_file_apply_args[@]}")
    else
      [[ "$CONFIG_EXPLICIT" == true ]] && next_args+=(--config "$CONFIG_FILE")
      # A CLI --risk safe that overrides LINUX_CLEANER_RISK must be repeated too.
      [[ "$MAX_RISK" != safe || -n "${LINUX_CLEANER_RISK:-}" ]] && next_args+=(--risk "$MAX_RISK")
      [[ "$TRASH_MODE" == true ]] && next_args+=(--trash)
      [[ -n "$EXCLUDE_PATTERNS" ]] && next_args+=(--exclude "$EXCLUDE_PATTERNS")
      [[ -n "$EXCLUDE_FROM" ]] && next_args+=(--exclude-from "$EXCLUDE_FROM")
      [[ -n "$ONLY_TARGET" ]] && next_args+=(--only-target "$ONLY_TARGET")
      [[ -n "$ONLY_TARGET_EXACT" ]] && next_args+=(--only-target-exact "$ONLY_TARGET_EXACT")
      [[ "$RETRY_FAILED" == true ]] && next_args+=(--retry-failed)
      [[ -n "$EXCLUDE_TARGET" ]] && next_args+=(--exclude-target "$EXCLUDE_TARGET")
      [[ -n "$EXCLUDE_TARGET_EXACT" ]] && next_args+=(--exclude-target-exact "$EXCLUDE_TARGET_EXACT")
      [[ -n "$ONLY_PATH" ]] && next_args+=(--only-path "$ONLY_PATH")
      [[ -n "$EXCLUDE_PATH" ]] && next_args+=(--exclude-path "$EXCLUDE_PATH")
      [[ -n "$MIN_RECLAIM" ]] && next_args+=(--min-reclaim "$MIN_RECLAIM")
      [[ -n "$MAX_RECLAIM" ]] && next_args+=(--max-reclaim "$MAX_RECLAIM")
      [[ -n "$MIN_FREE" ]] && next_args+=(--min-free "$MIN_FREE")
      [[ -n "$MIN_FREE_PATH" ]] && next_args+=(--min-free-path "$MIN_FREE_PATH")
      [[ -n "$FREE_GOAL" ]] && next_args+=(--free-goal "$FREE_GOAL")
      [[ -n "$MIN_INTERVAL" ]] && next_args+=(--min-interval "$MIN_INTERVAL")
      [[ -n "$MIN_AGE_OVERRIDE" ]] && next_args+=(--min-age "$MIN_AGE_OVERRIDE")
      [[ -n "$TRASH_KEEP_DAYS" ]] && next_args+=(--trash-keep-days "$TRASH_KEEP_DAYS")
      [[ -n "$TRASH_MAX_SIZE" ]] && next_args+=(--trash-max-size "$TRASH_MAX_SIZE")
      [[ -n "$TRASH_KEEP_LATEST" ]] && next_args+=(--trash-keep-latest "$TRASH_KEEP_LATEST")
      [[ -n "$TRASH_FREE_GOAL" ]] && next_args+=(--trash-free-goal "$TRASH_FREE_GOAL")
      [[ "$NOTIFY" == true ]] && next_args+=(--notify)
      [[ "$FAIL_FAST" == true ]] && next_args+=(--fail-fast)
      [[ "$SKIP_ACTIONS" == true ]] && next_args+=(--skip-actions)
      [[ "$NO_SUDO" == true ]] && next_args+=(--no-sudo)
      # An explicit 0 must survive replay over an inherited LINUX_CLEANER_LOCK_WAIT.
      [[ "$LOCK_WAIT_CLI" == true || -n "${LINUX_CLEANER_LOCK_WAIT:-}" ]] && next_args+=(--lock-wait "$LOCK_WAIT")
      [[ "$SKIP_IF_LOCKED" == true ]] && next_args+=(--skip-if-locked)
      # An explicit 0 must survive replay over an inherited LINUX_CLEANER_ACTION_TIMEOUT.
      [[ -n "$ACTION_TIMEOUT" ]] && next_args+=(--action-timeout "$ACTION_TIMEOUT")
      # An explicit 0 must survive replay over an inherited LINUX_CLEANER_MAX_DURATION.
      [[ -n "$MAX_DURATION" ]] && next_args+=(--max-duration "$MAX_DURATION")
    fi
    # LINUX_CLEANER_FORCE=1, as in the daily timer's profile, would make the suggested command
    # delete without asking. --interactive clears it; a --force typed by the user stays.
    case "${LINUX_CLEANER_FORCE:-}" in
      1|true|TRUE|yes|YES)
        [[ "$FORCE_CLI" == true || ( "$ENV_FILE_CLI" == true && "$INTERACTIVE" == true ) ]] \
          || next_args+=(--interactive)
        ;;
    esac
    if [[ ${#next_args[@]} -eq 2 ]]; then
      status_echo "Next: run 'cleaner --clean' to apply this plan, or 'cleaner --clean --trash' to quarantine instead of deleting."
    else
      next_trash_note=""
      [[ "$TRASH_MODE" != true ]] && next_trash_note=" (add --trash to quarantine instead of deleting)"
      next_cmd=$(printf '%q ' "${next_args[@]}")
      next_cmd=${next_cmd% }
      status_echo "Next: run 'cleaner --clean' to apply this plan, repeating this preview's options${next_trash_note}:"
      status_echo "  $next_cmd"
    fi
  fi
  if [[ "$CONFIG_DISCOVERED" == true ]]; then
    user_config_parent=$(_xdg_dir XDG_CONFIG_HOME "$HOME/.config" && printf '.') || exit 1
    user_config_parent=${user_config_parent%.}
    user_config="$user_config_parent/linux-cleaner/cleaner.conf"
    if [[ ! -e "$user_config" ]]; then
      status_echo "Customize: run 'cleaner --init-config --overlay' to keep the packaged defaults and add your rows in $user_config (or 'cleaner --init-config' for a full editable copy)."
    fi
  fi
  exit "$preview_exit_status"
fi

# GNU-userland preflight: this tool relies on GNU coreutils/findutils flags on
# the deletion path; check them before any destructive operation.
gnu_userland_rc=0
check_gnu_userland || gnu_userland_rc=$?
if (( gnu_userland_rc == 0 )); then GNU_USERLAND_OK=true; else GNU_USERLAND_OK=false; fi
if (( gnu_userland_rc == 2 )); then
  echo -e "${RED}Error: cannot create a temporary directory for the GNU userland check; set TMPDIR to a writable directory, or re-run with --dry-run for a best-effort preview.${NC}" >&2
  exit 1
fi
if [[ "$GNU_USERLAND_OK" != true ]]; then
  echo -e "${RED}Error: GNU coreutils are required for cleanup (du -sb, stat -c, find -print0/-quit, GNU realpath, mv -T). Refusing to delete on a non-GNU userland; re-run with --dry-run for a best-effort preview.${NC}" >&2
  exit 1
fi

format_cleanup_result_report() {
  RESULT_REPORT_TEXT=$(print_result_report)
  if (( ${compaction_rc:-0} != 0 )); then
    RESULT_REPORT_TEXT=$'Result: incomplete (quarantine metadata)\nTarget result: '"${RESULT_REPORT_TEXT#Result: }"
  fi
  if [[ -n "${fail_fast_stopped:-}" ]]; then
    RESULT_REPORT_TEXT+=$'\n'"Stopped early: --fail-fast after ${fail_fast_stopped}; ${fail_fast_not_attempted} targets not attempted"
  elif [[ "${budget_stopped:-false}" == true ]]; then
    RESULT_REPORT_TEXT+=$'\n'"Stopped early: --max-duration ${MAX_DURATION}s reached; ${budget_not_attempted} targets not attempted"
    RESULT_REPORT_TEXT+=$'\n'"Budget stopped: true"
  elif [[ "${free_goal_stopped:-false}" == true ]]; then
    # Never "Budget stopped: true": the next --max-duration run keeps its resume order.
    RESULT_REPORT_TEXT+=$'\n'"Stopped early: --free-goal ${FREE_GOAL} reached; ${free_goal_not_attempted} targets not attempted"
  fi
}

handle_cleanup_signal() {
  local sig="$1" code="$2" context="${3:-before all targets finished}"
  trap '' INT TERM
  _cleanup_qu_meta_tmp
  if [[ "$context" == "before all targets finished" ]]; then
    if [[ -n "${quarantine_inflight_key:-}" ]]; then
      if (( ${#quarantine_row_updates[@]} )); then
        local -A _settled_row_updates=()
        local _row_key=""
        for _row_key in "${!quarantine_row_updates[@]}"; do
          if [[ "$_row_key" == "$quarantine_inflight_key" ]]; then
            continue
          fi
          _settled_row_updates["$_row_key"]="${quarantine_row_updates[$_row_key]}"
        done
        quarantine_row_updates=()
        if (( ${#_settled_row_updates[@]} )); then
          for _row_key in "${!_settled_row_updates[@]}"; do
            quarantine_row_updates["$_row_key"]="${_settled_row_updates[$_row_key]}"
          done
        fi
      fi
      quarantine_inflight_key=""
    fi
    if (( ${#quarantine_row_updates[@]} )); then
      compact_quarantine_metadata || compaction_rc=$?
      if (( compaction_rc != 0 )); then
        echo "Error: Could not finalize recovery mappings in '$QUARANTINE_DIR'." >&2
        OPERATION_FAILED=true
      fi
      quarantine_row_updates=()
    fi
  fi
  if declare -F _unpin_quarantine_session >/dev/null 2>&1; then
    _unpin_quarantine_session
  fi
  # During retention (or once already printed), the report was printed; add only the interruption line.
  if [[ "$context" != "during quarantine retention" && "${result_report_printed:-false}" != true ]]; then
    format_cleanup_result_report
    printf '%s\n' "$RESULT_REPORT_TEXT"
    result_report_printed=true
  fi
  RESULT_REPORT_TEXT+=$'\n'"Interrupted: ${sig} ${context}"
  printf '%s\n' "Interrupted: ${sig} ${context}"
  journal_error_line "Cleanup interrupted: ${sig} ${context}."
  save_last_cleanup_report
  notify_cleanup_result
  log_operation_event --mode run --outcome interrupted --signal "$sig"
  exit "$code"
}

finish_cleanup_with_retention() {
  trap 'handle_cleanup_signal SIGINT 130 "during quarantine retention"' INT
  trap 'handle_cleanup_signal SIGTERM 143 "during quarantine retention"' TERM
  apply_trash_retention
  trap - INT TERM
  save_last_cleanup_report
}

if [[ -n "$MIN_RECLAIM" && "$total_reclaimable_bytes" -lt "$MIN_RECLAIM_BYTES" ]]; then
  echo "Planned reclaim $(format_bytes "$total_reclaimable_bytes") is below --min-reclaim ${MIN_RECLAIM}; nothing was cleaned."
  RESULT_REPORT_TEXT="Result: skipped below --min-reclaim ${MIN_RECLAIM}"
  RESULT_REPORT_TEXT+=$'\nAccounted bytes: quarantined=0 permanent=0'
  finish_cleanup_with_retention
  notify_cleanup_result
  if [[ "$OPERATION_FAILED" = true ]]; then
    journal_error_line "Retention purge failed after the cleanup was skipped."
    exit 1
  fi
  CLEANUP_EXIT_OK=true
  exit 0
fi

if [[ -n "$MAX_RECLAIM" && "$total_reclaimable_bytes" -gt "$MAX_RECLAIM_BYTES" ]]; then
  echo "Planned reclaim $(format_bytes "$total_reclaimable_bytes") exceeds --max-reclaim ${MAX_RECLAIM}; nothing was cleaned."
  RESULT_REPORT_TEXT="Result: skipped above --max-reclaim ${MAX_RECLAIM}"
  RESULT_REPORT_TEXT+=$'\nAccounted bytes: quarantined=0 permanent=0'
  finish_cleanup_with_retention
  notify_cleanup_result
  if [[ "$OPERATION_FAILED" = true ]]; then
    journal_error_line "Retention purge failed after the cleanup was skipped."
    exit 1
  fi
  CLEANUP_EXIT_OK=true
  exit 0
fi

if [[ "$MIN_FREE_BYTES" -gt 0 && "$home_free_bytes" -ge "$MIN_FREE_BYTES" ]]; then
  echo "Free space $(format_bytes "$home_free_bytes") is at or above --min-free ${MIN_FREE}; nothing was cleaned."
  RESULT_REPORT_TEXT="Result: skipped at or above --min-free ${MIN_FREE}"
  RESULT_REPORT_TEXT+=$'\nAccounted bytes: quarantined=0 permanent=0'
  finish_cleanup_with_retention
  notify_cleanup_result
  if [[ "$OPERATION_FAILED" = true ]]; then
    journal_error_line "Retention purge failed after the cleanup was skipped."
    exit 1
  fi
  CLEANUP_EXIT_OK=true
  exit 0
fi

# Check if there is anything to clean
if [[ "$total_reclaimable_bytes" -eq 0 && "$has_cleanable_target" != true ]]; then
  # Overwrite the previous report so --report never shows a stale run as the last one.
  if (( ${#incomplete_discovery[@]} )); then
    echo "No cleanable targets were found. Wildcard discovery was incomplete."
    RESULT_REPORT_TEXT="Result: wildcard discovery incomplete"
  else
    echo -e "${GREEN}No files need cleaning. Everything is already clean!${NC}"
    RESULT_REPORT_TEXT="Result: nothing to clean"
  fi
  RESULT_REPORT_TEXT+=$'\nAccounted bytes: quarantined=0 permanent=0'
  finish_cleanup_with_retention
  notify_cleanup_result
  if [[ "$OPERATION_FAILED" = true ]]; then
    journal_error_line "Retention purge failed after the cleanup was skipped."
    exit 1
  fi
  CLEANUP_EXIT_OK=true
  exit 0
fi

if (( ${#permanent_actions[@]} )); then
  printf '%sWARNING:%s The following actions bypass quarantine and run directly (irreversible deletion).\n' "$YELLOW" "$NC" >&2
  printf '  %s\n' "${permanent_actions[@]}" >&2
fi

# Determine whether to proceed based on options
proceed_all=false
if [[ "$FORCE" = true ]]; then
  proceed_all=true
elif [[ "$INTERACTIVE" = false ]]; then
  # Default mode: ask for confirmation once for everything
  echo -n -e "${BOLD}Do you want to clean all the found items? [y/N]: ${NC}"
  read_confirmation_reply reply
  if [[ "$reply" =~ ^[yY](es)?$ ]]; then
    proceed_all=true
  else
    echo -e "${YELLOW}Cleanup aborted.${NC}"
    CLEANUP_EXIT_OK=true
    exit 0
  fi
fi

# Second pass: Perform deletion or move to quarantine
# Execution order: config order, except that a --max-duration run first attempts the
# targets the last budget stop left unattempted (each group in config order), so the
# same tail targets do not starve. Only the order changes, never which targets run.
# The saved report is read here, before the provisional report replaces it.
cleanup_order=()
budget_resume_count=0
if [[ -n "$MAX_DURATION" && "$MAX_DURATION" != 0 ]] && load_budget_resume_targets; then
  cleanup_order_rest=()
  for i in "${!parsed_names[@]}"; do
    if [[ -n "${parsed_names[$i]}" && -n "${BUDGET_RESUME_SET[${parsed_names[$i]}]+set}" ]]; then
      cleanup_order+=("$i")
      if [[ "${parsed_exists[$i]}" == true && "${parsed_safety[$i]}" -ne 1 ]]; then
        budget_resume_count=$((budget_resume_count + 1))
      fi
    else
      cleanup_order_rest+=("$i")
    fi
  done
  cleanup_order+=("${cleanup_order_rest[@]}")
else
  cleanup_order=("${!parsed_names[@]}")
fi
# Save a provisional report before mutating targets so a SIGKILLed or power-lost
# run is not hidden by the previous run's success report.
RESULT_REPORT_TEXT="Result: incomplete (started $(date '+%Y-%m-%dT%H:%M:%S'))"
write_last_report_file "$RESULT_REPORT_TEXT" provisional
status_echo "${BOLD}Starting cleanup...${NC}"
if (( budget_resume_count > 0 )); then
  status_echo "Resuming ${budget_resume_count} targets the last --max-duration stop left unattempted."
fi
total_deleted_bytes=0
total_action_bytes=0
# Bytes moved to quarantine; the rest of total_deleted_bytes was reclaimed for good.
total_quarantined_bytes=0
result_cleaned=0
result_skipped=0
# Analysis-time skips (requires root, git-tracked files, missing binary) never
# reach the loop below; count them so the result agrees with the plan's skipped=.
for i in "${!parsed_statuses[@]}"; do
  if [[ "${parsed_statuses[$i]}" == skipped ]]; then
    result_skipped=$((result_skipped + 1))
  fi
done
result_failed=0
result_failed_names=""
fail_fast_stopped=""
fail_fast_not_attempted=0
budget_stopped=false
budget_not_attempted=0
free_goal_stopped=false
free_goal_not_attempted=0
# A zero goal disables the stop, like --min-free 0.
free_goal_active=false
(( FREE_GOAL_BYTES > 0 )) && free_goal_active=true
RESULT_NOT_ATTEMPTED_TARGETS=()

QUARANTINE_DIR=""
declare -A quarantine_row_updates=()
quarantine_inflight_key=""
compaction_rc=0
quarantine_moved=false
quarantine_write_failed=false
quarantine_stage_wrote=false

trap 'handle_cleanup_signal SIGINT 130' INT
trap 'handle_cleanup_signal SIGTERM 143' TERM

for (( cleanup_pos = 0; cleanup_pos < ${#cleanup_order[@]}; cleanup_pos++ )); do
  i="${cleanup_order[$cleanup_pos]}"
  name="${parsed_names[$i]}"
  target_failed=false
  target_skipped=false
  path="${parsed_paths[$i]}"
  size="${parsed_sizes[$i]}"
  exists="${parsed_exists[$i]}"
  safety="${parsed_safety[$i]}"
  age="${parsed_ages[$i]}"
  risk_level="${parsed_risks[$i]}"
  row_trash_policy="${parsed_trash_policies[$i]:-inherit}"

  # Skip targets that don't exist, are unsafe, or had 0 B reclaimable size
  if [[ "$exists" != true || "$safety" -eq 1 ]]; then
    continue
  fi

  if [[ -n "$MAX_DURATION" && "$MAX_DURATION" != 0 && ${#MAX_DURATION} -le 18 ]] \
     && (( SECONDS - CLEANER_START_SECONDS >= MAX_DURATION )); then
    budget_stopped=true
    budget_not_attempted=0
    RESULT_NOT_ATTEMPTED_TARGETS=()
    declare -A budget_not_attempted_seen=()
    for (( rest_pos = cleanup_pos; rest_pos < ${#cleanup_order[@]}; rest_pos++ )); do
      j="${cleanup_order[$rest_pos]}"
      if [[ "${parsed_exists[$j]}" == true && "${parsed_safety[$j]}" -ne 1 ]]; then
        budget_not_attempted=$((budget_not_attempted + 1))
        result_skipped=$((result_skipped + 1))
        if [[ -n "${parsed_names[$j]}" && -z "${budget_not_attempted_seen[${parsed_names[$j]}]+set}" ]]; then
          budget_not_attempted_seen["${parsed_names[$j]}"]=1
          RESULT_NOT_ATTEMPTED_TARGETS+=("${parsed_names[$j]}")
        fi
      fi
    done
    status_echo "  [${YELLOW}SKIP${NC}] Stopping cleanup: --max-duration ${MAX_DURATION}s budget reached; ${budget_not_attempted} targets not attempted."
    break
  fi

  # --free-goal only stops starting targets between targets: it never interrupts one
  # and never changes which targets are eligible.
  if [[ "$free_goal_active" == true ]]; then
    free_goal_avail=$(exec 9>&- 8>&- 7<&- 6<&-; get_fs_avail_bytes "${MIN_FREE_PATH:-$HOME}" false)
    if [[ -z "$free_goal_avail" ]]; then
      # An unreadable value is not 0 free: warn once and run without the goal.
      printf '%b%s%b\n' "$YELLOW" "Warning: cannot read free space on the filesystem holding ${MIN_FREE_PATH:-HOME}; --free-goal ${FREE_GOAL} is ignored this run." "$NC" >&2
      free_goal_active=false
    elif (( ${#free_goal_avail} > 18 )) || (( free_goal_avail >= FREE_GOAL_BYTES )); then
      free_goal_stopped=true
      free_goal_not_attempted=0
      RESULT_NOT_ATTEMPTED_TARGETS=()
      declare -A free_goal_not_attempted_seen=()
      for (( rest_pos = cleanup_pos; rest_pos < ${#cleanup_order[@]}; rest_pos++ )); do
        j="${cleanup_order[$rest_pos]}"
        if [[ "${parsed_exists[$j]}" == true && "${parsed_safety[$j]}" -ne 1 ]]; then
          free_goal_not_attempted=$((free_goal_not_attempted + 1))
          result_skipped=$((result_skipped + 1))
          if [[ -n "${parsed_names[$j]}" && -z "${free_goal_not_attempted_seen[${parsed_names[$j]}]+set}" ]]; then
            free_goal_not_attempted_seen["${parsed_names[$j]}"]=1
            RESULT_NOT_ATTEMPTED_TARGETS+=("${parsed_names[$j]}")
          fi
        fi
      done
      status_echo "  [${YELLOW}SKIP${NC}] Stopping cleanup: --free-goal ${FREE_GOAL} reached ($(format_bytes "$free_goal_avail") free); ${free_goal_not_attempted} targets not attempted."
      break
    fi
  fi

  use_sudo="${parsed_sudos[$i]:-false}"
  if [[ "$use_sudo" == true ]] && ! ensure_sudo; then
    warn_root_skip "$name" "$path" "$risk_level" "$row_trash_policy" "${parsed_cmds[$i]:-}"
    result_skipped=$((result_skipped + 1))
    continue
  fi

  # Dangerous Confirmation Guard
  danger_prompted=false
  _danger_risk=0
  _risk_to_int_to _danger_risk "$risk_level" || _danger_risk=0
  if [[ "$_danger_risk" -eq 3 && "$YES_DANGER" != true && -n "$JSON_RESULT_FD" ]]; then
    # --json never prompts mid-run: without --yes-danger the danger target is skipped.
    printf "  Skipping danger target '%s' (%s): --json does not prompt; add --yes-danger to clean it.\n" "$name" "$path" >&2
    result_skipped=$((result_skipped + 1))
    continue
  fi
  if [[ "$_danger_risk" -eq 3 && "$YES_DANGER" != true ]]; then
    # printf %s: a backslash in NAME or path must not rewrite or cut the prompt.
    printf "%bDanger target '%s' (%s) requires explicit confirmation. Clean anyway? [y/N]: %b" "$RED" "$name" "$path" "$NC"
    read_confirmation_reply reply
    if [[ ! "$reply" =~ ^[yY](es)?$ ]]; then
      status_echo "  Skipping $name..."
      result_skipped=$((result_skipped + 1))
      continue
    fi
    danger_prompted=true
  fi
  
  # Interactive mode confirmation (ask for each target)
  if [[ "$INTERACTIVE" = true && "$proceed_all" = false && "$danger_prompted" != true ]]; then
    readable_size=$(format_bytes "$size")
    # User-level prune actions are not sized in advance; 0 B would mislead.
    if action_is_user_level "${parsed_cmds[$i]:-}" && [[ "${parsed_cmds[$i]:-}" != "action:trash_expire" ]]; then
      readable_size="size at run time"
    fi
    if has_positive_age "$age"; then
      printf "Clean old files (> %s days) in '%s' (%s) at '%s'? [y/N]: " "$age" "$name" "$readable_size" "$path"
    else
      printf "Clean target '%s' (%s) at '%s'? [y/N]: " "$name" "$readable_size" "$path"
    fi
    read_confirmation_reply reply
    if [[ ! "$reply" =~ ^[yY](es)?$ ]]; then
      status_echo "  Skipping $name..."
      result_skipped=$((result_skipped + 1))
      continue
    fi
  fi

  # A process can start after analysis, while the user confirms or earlier
  # targets are cleaned. Leave it in place and count the skip, not a failure.
  check_procs="${parsed_procs[$i]:-}"
  if [[ -n "$check_procs" ]]; then
    process_status=0
    running_proc=$(is_process_running "$check_procs") || process_status=$?
    running_pid=""
    if [[ "$running_proc" == *$'\n'* ]]; then
      running_pid="${running_proc#*$'\n'}"
      running_proc="${running_proc%%$'\n'*}"
    fi
    if [[ "$process_status" -eq 2 ]]; then
      status_echo "  [${YELLOW}SKIP${NC}] $name: skipped: process check failed for '$running_proc'."
      result_skipped=$((result_skipped + 1))
      continue
    elif [[ "$process_status" -eq 0 ]]; then
      runtime_blocked_count=$((runtime_blocked_count + 1))
      # Only action:trash_expire has an exact reclaimable size; other actions keep part of the directory.
      runtime_blocked_size="$size"
      if [[ "${parsed_cmds[$i]:-}" == action:* && "${parsed_cmds[$i]:-}" != "action:trash_expire" ]]; then
        runtime_blocked_size=0
      fi
      runtime_blocked_bytes=$((runtime_blocked_bytes + runtime_blocked_size))
      runtime_note=""
      if [[ "$runtime_blocked_size" -gt 0 ]]; then
        runtime_note="; $(format_bytes "$runtime_blocked_size") would be reclaimable otherwise"
      fi
      status_echo "  [${YELLOW}BLOCKED${NC}] $name: Skip cleanup because process '$running_proc' is active${runtime_note}.${running_pid:+ (pid $running_pid)}"
      result_skipped=$((result_skipped + 1))
      continue
    fi
  fi

  # Handle Cleanup
  custom_clean_cmd="${parsed_cmds[$i]:-}"
  set_target_exclusions "$custom_clean_cmd"

  # A mount may have appeared while the user confirmed or another target ran.
  if ! mount_reason=$(check_cleanup_mounts "$use_sudo" "$path" "$custom_clean_cmd" "$age"); then
    status_echo "  [${YELLOW}SKIP${NC}] $name: skipped: $mount_reason."
    result_skipped=$((result_skipped + 1))
    continue
  fi

  if [[ "$custom_clean_cmd" == action:* ]]; then
    # Safe degradation: skip an action whose actual binary is absent, before any
    # sudo call (e.g. paccache when pacman-contrib is not installed, or apt/dnf on
    # the wrong distro), so it is a clean skip rather than a failed sudo call.
    required_bin=$(action_required_binary "$custom_clean_cmd")
    if [[ -n "$required_bin" ]] && ! command -v "$required_bin" >/dev/null 2>&1; then
      status_echo "  [${YELLOW}SKIP${NC}] $name: skipped: '$required_bin' not available on this platform."
      result_skipped=$((result_skipped + 1))
      continue
    fi
    status_echo "  Executing action for ${YELLOW}$name${NC}..."
    avail_before=0
    if action_is_user_level "$custom_clean_cmd" && [[ "$custom_clean_cmd" != "action:trash_expire" ]]; then
      avail_before=$(get_fs_avail_bytes "$path")
    fi
    action_success=false
    ACTION_TIMED_OUT=false
    trash_reclaimed_bytes=0
    case "$custom_clean_cmd" in
      action:paccache_keep1)
        if run_action sudo paccache -rk1 --cachedir "$path"; then
          action_success=true
        fi
        ;;
      action:paccache_keep2)
        if run_action sudo paccache -rk2 --cachedir "$path"; then
          action_success=true
        fi
        ;;
      action:paccache_keep3)
        if run_action sudo paccache -rk3 --cachedir "$path"; then
          action_success=true
        fi
        ;;
      action:pacman_clean)
        if run_action sudo pacman -Sc --noconfirm; then
          action_success=true
        fi
        ;;
      action:apt_clean)
        if run_action sudo apt-get clean; then
          action_success=true
        fi
        ;;
      action:dnf_clean)
        if run_action sudo dnf clean all; then
          action_success=true
        fi
        ;;
      action:zypper_clean)
        if run_action sudo zypper clean -a; then
          action_success=true
        fi
        ;;
      action:apk_clean)
        if run_action sudo apk cache clean; then
          action_success=true
        fi
        ;;
      action:uv_cache_prune)
        if run_action uv cache prune --cache-dir "$path"; then
          action_success=true
        fi
        ;;
      action:pnpm_store_prune)
        if run_action pnpm store prune --store-dir "$path"; then
          action_success=true
        fi
        ;;
      action:hf_cache_prune)
        if run_action hf cache prune --yes --cache-dir "$path"; then
          action_success=true
        fi
        ;;
      action:nix_store_gc)
        if run_action nix-store --gc; then
          action_success=true
        fi
        ;;
      action:flatpak_unused)
        if run_action flatpak uninstall --user --unused --assumeyes --noninteractive; then
          action_success=true
        fi
        ;;
      action:trash_expire)
        if run_action trash_expire_run "$path" "$age" trash_reclaimed_bytes; then
          action_success=true
        fi
        ;;
    esac
    if [[ "$action_success" = true ]]; then
      credited_bytes="$size"
      if [[ "$custom_clean_cmd" == "action:trash_expire" ]]; then
        credited_bytes="$trash_reclaimed_bytes"
      elif action_is_user_level "$custom_clean_cmd"; then
        avail_after=$(get_fs_avail_bytes "$path")
        if [[ -n "$avail_before" && -n "$avail_after" ]]; then
          credited_bytes=$((avail_after - avail_before))
          if [[ "$credited_bytes" -lt 0 ]]; then
            credited_bytes=0
          fi
        else
          credited_bytes=0
        fi
      else
        # A package-cache action keeps part of the cache (paccache -rk1 keeps the newest
        # version of every package), so credit only what left the planned directory.
        if size_after=$(get_size_bytes "$path" "$age" "$use_sudo"); then
          credited_bytes=$((size - size_after))
          if [[ "$credited_bytes" -lt 0 ]]; then
            credited_bytes=0
          fi
        else
          printf "  Warning: Incomplete size scan after '%s'. Credited 0 bytes.\n" "$name" >&2
          credited_bytes=0
        fi
      fi
      total_deleted_bytes=$((total_deleted_bytes + credited_bytes))
      total_action_bytes=$((total_action_bytes + credited_bytes))
      result_cleaned=$((result_cleaned + 1))
      log_operation_event --mode action --risk "$risk_level" --target "$name" --path "$path" --action "$custom_clean_cmd" --bytes "$credited_bytes" --outcome success
    else
      if [[ "$ACTION_TIMED_OUT" == true ]]; then
        echo "  ${RED}Error: Action '$custom_clean_cmd' for '$name' timed out after ${ACTION_TIMEOUT} seconds.${NC}" >&2
      else
        echo "  ${RED}Error: Action '$custom_clean_cmd' for '$name' failed.${NC}" >&2
      fi
      OPERATION_FAILED=true
      result_failed=$((result_failed + 1))
      result_failed_names+="${result_failed_names:+, }${name}"
      RESULT_FAILED_TARGETS+=("$name")
      log_operation_event --mode action --risk "$risk_level" --target "$name" --path "$path" --action "$custom_clean_cmd" --outcome failed
      if [[ "$FAIL_FAST" == true ]]; then
        fail_fast_not_attempted=0
        for (( rest_pos = cleanup_pos + 1; rest_pos < ${#cleanup_order[@]}; rest_pos++ )); do
          j="${cleanup_order[$rest_pos]}"
          if [[ "${parsed_exists[$j]}" == true && "${parsed_safety[$j]}" -ne 1 ]]; then
            fail_fast_not_attempted=$((fail_fast_not_attempted + 1))
          fi
        done
        fail_fast_stopped="$name"
        break
      fi
    fi
    continue
  fi

  row_uses_trash=false
  target_uses_trash "$row_trash_policy" && row_uses_trash=true
  planned_identity="${parsed_identities[$i]}"
  path_rc=0
  cleanup_target_path_unchanged "$use_sudo" "$path" "$planned_identity" after_confirmation || path_rc=$?
  if [[ "$path_rc" -eq 0 ]]; then
    if ! check_cleanup_git "$name" "$path" "${parsed_git_checks[$i]}"; then
      result_skipped=$((result_skipped + 1))
      continue
    fi

    # A single file or an idle build tree can be rewritten after analysis.
    # Whole-target rm and quarantine do not reapply -mtime.
    idle_limit="${parsed_idle[$i]:-0}"
    if has_positive_age "$idle_limit"; then
      activity_rc=0
      activity_out=$(with_sudo "$use_sudo" find "$path" "${EXCLUDE_FIND_ARGS[@]}" -mtime -"$idle_limit" -print -quit 2>/dev/null) || activity_rc=$?
      if [[ -n "$activity_out" ]]; then
        status_echo "  [${YELLOW}SKIP${NC}] $name: skipped: active within $idle_limit days."
      elif [[ "$activity_rc" -ne 0 ]]; then
        status_echo "  [${YELLOW}SKIP${NC}] $name: skipped: activity check failed."
      fi
      if [[ -n "$activity_out" || "$activity_rc" -ne 0 ]]; then
        result_skipped=$((result_skipped + 1))
        continue
      fi
    fi
    if has_positive_age "$age" && ! path_is_real_dir "$use_sudo" "$path" \
       && ! path_still_older_than "$use_sudo" "$path" "$age"; then
      status_echo "  [${YELLOW}SKIP${NC}] $name: skipped: no longer older than $age days."
      result_skipped=$((result_skipped + 1))
      continue
    fi
  elif [[ "$path_rc" -eq 2 && "$row_uses_trash" != true ]]; then
    status_echo "  [${YELLOW}SKIP${NC}] $name: skipped: target no longer exists."
    result_skipped=$((result_skipped + 1))
    continue
  elif [[ "$use_sudo" != true || "$path_rc" -eq 3 ]]; then
    status_echo "  [${YELLOW}SKIP${NC}] $name: skipped: path changed since analysis."
    result_skipped=$((result_skipped + 1))
    continue
  fi

  if [[ "$path_rc" -ne 0 ]]; then
    printf "  %sError: Skipping '%s' ('%s'): path changed since analysis; left in place.%s\n" "$RED" "$name" "$path" "$NC" >&2
    OPERATION_FAILED=true
    target_failed=true
  elif [[ "$row_uses_trash" = true ]] && ! quarantine_has_room "$path" "$use_sudo" "$size"; then
    echo "  ${RED}Error: Not enough free space to quarantine '$name' (needs $(format_bytes "$size"), $(format_bytes "$MOVE_AVAIL_BYTES") free); left in place.${NC}" >&2
    OPERATION_FAILED=true
    target_failed=true
  elif [[ "$row_uses_trash" = true ]]; then
    require_quarantine_lock
    # Allocate one session lazily, after confirmation and only for a target
    # that will actually be moved to quarantine.
    if [[ -z "$QUARANTINE_DIR" ]]; then
      time_stamp=$(date +%Y-%m-%d_%H-%M-%S)
      quarantine_base="$HOME/.cache/linux-cleaner/quarantine"
      refuse_symlinked_quarantine "$quarantine_base" || exit 1
      (umask 077; mkdir -p "$quarantine_base")
      # mkdir -p can race with a swap of the base for a symlink.
      refuse_symlinked_quarantine "$quarantine_base" || exit 1
      # Pin the physical quarantine base (resolving symlinked ancestors of HOME
      # such as /home -> /var/home without following a symlink at the base itself).
      base_pin_rc=0
      _pin_quarantine_base "$quarantine_base" || base_pin_rc=$?
      if [[ "$base_pin_rc" -eq 2 ]]; then
        printf '%b%s%b\n' "$RED" "Error: Refusing symlinked quarantine directory '$quarantine_base'." "$NC" >&2
        exit 1
      elif [[ "$base_pin_rc" -ne 0 ]]; then
        printf '%b%s%b\n' "$RED" "Error: Failed to pin quarantine directory '$quarantine_base'." "$NC" >&2
        exit 1
      fi
      if [[ "${_QUARANTINE_PROC_FD_OK:-false}" != true ]]; then
        printf '%b%s%b\n' "$RED" "Error: Quarantine session pinning requires /proc/self/fd (mount /proc)." "$NC" >&2
        _unpin_quarantine_session
        exit 1
      fi
      quarantine_base="$_QUARANTINE_BASE_PHYS"
      session_suffix=0
      while true; do
        if [[ "$session_suffix" -eq 0 ]]; then
          session_name="$time_stamp"
        else
          printf -v session_suffix_text '%06d' "$session_suffix"
          session_name="${time_stamp}_${session_suffix_text}"
        fi
        QUARANTINE_DIR="$quarantine_base/$session_name"
        mkdir_pin_rc=0
        _quarantine_mkdir_and_pin_session "$session_name" || mkdir_pin_rc=$?
        if [[ "$mkdir_pin_rc" -eq 0 ]]; then
          break
        fi
        if [[ "$mkdir_pin_rc" -eq 17 ]]; then
          session_suffix=$((session_suffix + 1))
          continue
        fi
        printf '%b%s%b\n' "$RED" "Error: Failed to create quarantine session '$QUARANTINE_DIR'." "$NC" >&2
        _unpin_quarantine_session
        exit 1
      done
      quarantine_name_max=$(getconf NAME_MAX "$QUARANTINE_DIR" 2>/dev/null) || quarantine_name_max=0
      [[ "$quarantine_name_max" =~ ^[1-9][0-9]*$ ]] || quarantine_name_max=0
      status_echo "Quarantine directory: ${YELLOW}$QUARANTINE_DIR${NC}"
    fi

    status_echo "  Moving ${YELLOW}$name${NC} to quarantine..."

    # The index is unique within the session. Add the readable suffix only if it
    # fits in bytes alongside any .aged-manifest.<rel> sidecar prefix (15 bytes).
    q_rel="$i"
    if (LC_ALL=C; (( ${#i} + 1 + ${#name} + 15 <= quarantine_name_max ))); then
      q_rel+="_$(printf '%s' "$name" | tr '/[:space:]' '__')"
    fi
    q_target="$QUARANTINE_DIR/$q_rel"

    success=true
    # Failures below are recorded per target; under set -e a bare failing
    # command would otherwise end the whole run and skip every later target.
    if ! check_tree_mounts "$use_sudo" "$QUARANTINE_DIR" >&2; then
      success=false
    elif ! quarantine_dir_safe false "$QUARANTINE_DIR"; then
      echo "Error: Quarantine session directory '$QUARANTINE_DIR' is unsafe; leaving '$name' in place." >&2
      success=false
    fi

    if [[ "$success" = true ]]; then
      # Unknown ownership falls back to root for a privileged target, else to us.
      owner_fallback="$(id -u)|$(id -g)"
      [[ "$use_sudo" = true ]] && owner_fallback="0|0"
      owner_info=$(with_sudo "$use_sudo" stat -c '%u|%g' "$path" 2>/dev/null || echo "$owner_fallback")

      if has_positive_age "$age" || [[ "$TARGET_EXCLUDE_ACTIVE" == true ]]; then
        # File-by-file quarantine
        if path_is_real_dir "$use_sudo" "$path"; then
          file_match_args=( \( -type f -o -type l \) )
          if has_positive_age "$age"; then
            file_match_args+=(-mtime "+$age")
          fi
          
          aged_record="aged|$q_rel|$path|$use_sudo|$owner_info"
          aged_pending=false
          aged_moved=false
          aged_move_attempted=false
          aged_link_refused=false
          aged_moved_leaves=()
          if [[ "$success" = true ]] && ! cleanup_target_path_unchanged "$use_sudo" "$path" "$planned_identity"; then
            echo "  ${RED}Error: Target path '$path' changed since analysis; refusing to move to quarantine.${NC}" >&2
            success=false
          fi
          if [[ "$success" = true ]]; then
            stream_rc=""
            read_rc=0
            while read_rc=0; IFS= read -r -d '' file || read_rc=$?; (( read_rc == 0 )); do
              if [[ -z "$file" ]]; then
                IFS= read -r -d '' stream_rc || { read_rc=$?; stream_rc=""; }
                break
              fi
              rel_path="${file#"$path"/}"
              dest_file="$q_target/$rel_path"
              if [[ "$aged_pending" == false ]]; then
                if restore_source_conflict "$use_sudo" "$path" "$file" true; then
                  echo "Error: Source path '$file' has a symlinked or non-directory ancestor." >&2
                  success=false
                  break
                fi
                if ! match=$(with_sudo "$use_sudo" find -P "$file" -maxdepth 0 "${file_match_args[@]}" -printf 1); then
                  success=false
                  break
                elif [[ "$match" != 1 ]]; then
                  continue
                fi
                if ! quarantine_new_dest_safe "$use_sudo" "$q_target"; then
                  echo "Error: Quarantine staging path '$q_target' already exists or has a symlinked/non-directory ancestor." >&2
                  success=false
                  break
                fi
                if ! _quarantine_mover_prereqs_ok "$use_sudo"; then
                  success=false
                  break
                fi
                AGED_MANIFEST_DIGEST=""
                if ! quarantine_dir_safe false "$QUARANTINE_DIR" \
                   || [[ "${_QUARANTINE_PROC_FD_OK:-false}" != true ]] \
                   || ! _write_aged_manifest "$use_sudo" "$path" "$q_rel" "${EXCLUDE_FIND_ARGS[@]}" "${file_match_args[@]}"; then
                  success=false
                  break
                fi
                if ! mkdir -m 700 -- "/proc/self/fd/$_QUARANTINE_SESSION_FD/$q_rel" 6<&- 9>&- 8>&-; then
                  _unlink_aged_manifest "$QUARANTINE_DIR" ".aged-manifest.${q_rel}" 2>/dev/null || true
                  success=false
                  break
                fi
                if ! root_id=$(pending_file_identity false "$q_target"); then
                  rmdir -- "/proc/self/fd/$_QUARANTINE_SESSION_FD/$q_rel" 6<&- 9>&- 8>&- 2>/dev/null || true
                  _unlink_aged_manifest "$QUARANTINE_DIR" ".aged-manifest.${q_rel}" 2>/dev/null || true
                  success=false
                  break
                fi
                aged_identity="${root_id}/${AGED_MANIFEST_DIGEST}/manifest"
                if ! stage_quarantine_mapping "$aged_record" "$aged_identity"; then
                  if [[ "$quarantine_stage_wrote" == false ]]; then
                    rmdir -- "/proc/self/fd/$_QUARANTINE_SESSION_FD/$q_rel" 6<&- 9>&- 8>&- 2>/dev/null || true
                    _unlink_aged_manifest "$QUARANTINE_DIR" ".aged-manifest.${q_rel}" 2>/dev/null || true
                  fi
                  success=false
                  break
                fi
                aged_pending=true
              fi
              # ${dest_file%/*}, not $(dirname): keep a trailing line feed in a directory name.
              aged_post_stat=""
              if [[ "$use_sudo" = true ]]; then
                AGED_MOVED_LEAF_STAT=""
                mv_rc=0
                quarantine_privileged_aged_move "$path" "$file" "$q_target" "$dest_file" "${file_match_args[@]}" || mv_rc=$?
                case "$mv_rc" in
                  0)
                    aged_move_attempted=true
                    ;;
                  10)
                    echo "  ${RED}Error: Quarantine staging directory '${dest_file%/*}' has a symlink or non-directory component; leaving remaining files for '$name' in place.${NC}" >&2
                    success=false
                    break
                    ;;
                  11)
                    echo "  ${RED}Error: Target path '$path' changed since analysis; leaving remaining files for '$name' in place.${NC}" >&2
                    success=false
                    break
                    ;;
                  12)
                    echo "  ${RED}Error: Source path '$file' has a symlinked or non-directory ancestor; leaving remaining files for '$name' in place.${NC}" >&2
                    success=false
                    break
                    ;;
                  13)
                    echo "  ${RED}Error: Quarantine destination '$dest_file' already exists or has a symlinked/non-directory ancestor; leaving '$file' in place.${NC}" >&2
                    success=false
                    break
                    ;;
                  16)
                    echo "  ${RED}Error: Could not verify a single hard link for '$file'. Leaving it in place.${NC}" >&2
                    aged_link_refused=true
                    continue
                    ;;
                  17)
                    continue
                    ;;
                  23)
                    aged_move_attempted=true
                    aged_dropped=false
                    if [[ "$aged_moved" == false ]]; then
                      aged_dest_rc=0
                      path_lookup_status true "$dest_file" || aged_dest_rc=$?
                      if [[ "$aged_dest_rc" -eq 1 ]] && _retire_aged_staging_privileged "$q_target"; then
                        drop_quarantine_mapping "$aged_record" "$aged_identity"
                        aged_pending=false
                        aged_dropped=true
                      fi
                    fi
                    if [[ "$aged_dropped" != true ]]; then
                      echo "Error: Move of '$file' could not be verified. Pending mapping needs manual inspection." >&2
                    fi
                    success=false
                    break
                    ;;
                  *)
                    aged_move_attempted=true
                    echo "Error: Move of '$file' could not be verified. Pending mapping needs manual inspection." >&2
                    success=false
                    break
                    ;;
                esac
                aged_post_stat="$AGED_MOVED_LEAF_STAT"
              else
                if ! quarantine_dir_safe false "$QUARANTINE_DIR" \
                   || restore_source_conflict false "$path" "$file" true \
                   || ! _restore_mkdir_components false "${dest_file%/*}"; then
                  success=false
                  break
                fi
                if ! match=$(with_sudo false find -P "$file" -maxdepth 0 "${file_match_args[@]}" -printf 1); then
                  success=false
                  break
                elif [[ "$match" != 1 ]]; then
                  continue
                fi
                if ! quarantine_new_dest_safe false "$dest_file"; then
                  echo "Error: Move of '$file' could not be verified. Pending mapping needs manual inspection." >&2
                  success=false
                  break
                fi
                if ! aged_pre_stat=$(with_sudo false env LC_ALL=C stat --printf='%d:%i:%.9W:%f:%s:%.9Y' -- "$file" 2>/dev/null); then
                  echo "Error: Move of '$file' could not be verified. Pending mapping needs manual inspection." >&2
                  success=false
                  break
                fi
                aged_move_attempted=true
                aged_mv_rc=0
                move_pending_payload false "$file" "$dest_file" "${QUARANTINE_DIR%/*}" || aged_mv_rc=$?
                if [[ "$aged_mv_rc" -ne 0 ]]; then
                  aged_dropped=false
                  if [[ "$aged_mv_rc" -eq 23 && "$aged_moved" == false ]]; then
                    aged_dest_rc=0
                    path_lookup_status false "$dest_file" || aged_dest_rc=$?
                    if [[ "$aged_dest_rc" -eq 1 ]] && retire_aged_staging "$q_target"; then
                      drop_quarantine_mapping "$aged_record" "$aged_identity"
                      aged_pending=false
                      aged_dropped=true
                    fi
                  fi
                  if [[ "$aged_dropped" != true ]]; then
                    echo "Error: Move of '$file' could not be verified. Pending mapping needs manual inspection." >&2
                  fi
                  success=false
                  break
                fi
                if ! aged_post_stat=$(with_sudo false env LC_ALL=C stat --printf='%d:%i:%.9W:%f:%s:%.9Y' -- "$dest_file" 2>/dev/null) \
                   || ! _aged_moved_leaf_consistent "$aged_pre_stat" "$aged_post_stat"; then
                  echo "Error: Move of '$file' could not be verified. Pending mapping needs manual inspection." >&2
                  success=false
                  break
                fi
              fi
              aged_moved_leaves+=("${aged_post_stat}:./${rel_path}")
              aged_moved=true
            done < <(print0_with_status with_sudo "$use_sudo" find "$path" -xdev -mindepth 1 "${EXCLUDE_FIND_ARGS[@]}" "${file_match_args[@]}" -print0)
            [[ "$read_rc" -le 128 && "$stream_rc" == 0 ]] || success=false
            if [[ "$aged_pending" == true && "$aged_moved" == false && "$aged_move_attempted" == false ]]; then
              if [[ "$use_sudo" == true ]]; then
                if _retire_aged_staging_privileged "$q_target"; then
                  drop_quarantine_mapping "$aged_record" "$aged_identity"
                  aged_pending=false
                fi
              elif retire_aged_staging "$q_target"; then
                drop_quarantine_mapping "$aged_record" "$aged_identity"
                aged_pending=false
              fi
            fi
            if [[ "$success" == true && "$aged_moved" == true ]]; then
              if ! check_tree_mounts "$use_sudo" "$QUARANTINE_DIR" >&2; then
                success=false
              elif [[ "$use_sudo" == true ]]; then
                aged_verify_rc=0
                _verify_aged_staged_leaves true "$q_target" "$root_id" aged_moved_leaves exact || aged_verify_rc=$?
                if [[ "$aged_verify_rc" -eq 10 ]]; then
                  echo "Error: Quarantine staging directory '$q_target' or an ancestor became unsafe; refusing to chown." >&2
                  success=false
                elif [[ "$aged_verify_rc" -ne 0 ]]; then
                  echo "Error: Staged aged files in '$q_target' no longer match the moved leaves; refusing to chown. Pending mapping needs manual inspection." >&2
                  success=false
                else
                  chown_unshared_tree true "$(id -u):$(id -g)" "$q_target" || success=false
                fi
              elif ! quarantine_dir_safe false "$q_target"; then
                echo "Error: Quarantine staging directory '$q_target' or an ancestor became unsafe; refusing to chown." >&2
                success=false
              fi
            fi
            if [[ "$success" == false ]]; then
              quarantine_inflight_key=""
            fi
            check_tree_mounts "$use_sudo" "$path" contents >&2 || success=false
            if [[ "$success" == true && "$aged_moved" == true ]]; then
              aged_verify_scope=exact
              [[ "$use_sudo" == true ]] && aged_verify_scope=post_chown
              if ! _verify_aged_staged_leaves false "$q_target" "$root_id" aged_moved_leaves "$aged_verify_scope"; then
                echo "Error: Staged aged files in '$q_target' no longer match the moved leaves. Pending mapping needs manual inspection." >&2
                success=false
              else
                complete_quarantine_mapping "$aged_record" "$aged_identity"
              fi
            fi
            [[ "$aged_link_refused" == false ]] || success=false
            if [[ "$success" = true && "$aged_moved" = false && "$aged_pending" = false ]]; then
              status_echo "  [${YELLOW}SKIP${NC}] $name: no queued files still match."
              result_skipped=$((result_skipped + 1))
              continue
            fi
            [[ "$aged_pending" == false || "$aged_moved" == true ]] || success=false
            quarantine_inflight_key=""
          fi
        else
          # Single file or symlink
          if ! quarantine_move_full "$path" "$q_target" "$q_rel" "$use_sudo" "$owner_info" "$planned_identity"; then
            quarantine_inflight_key=""
            success=false
          fi
        fi
      else
        # Full folder/file quarantine (no age limit, no exclusions)
        if ! quarantine_move_full "$path" "$q_target" "$q_rel" "$use_sudo" "$owner_info" "$planned_identity"; then
          quarantine_inflight_key=""
          success=false
        fi
      fi
    fi
    quarantine_inflight_key=""
    
    if [[ "$success" = true ]]; then
      total_deleted_bytes=$((total_deleted_bytes + size))
      total_quarantined_bytes=$((total_quarantined_bytes + size))
    else
      echo "  ${RED}Error: Failed to move some files for '$name' to quarantine.${NC}" >&2
      OPERATION_FAILED=true
      target_failed=true
    fi
    
  else
    # Permanent Deletion Mode
    if has_positive_age "$age" || [[ "$TARGET_EXCLUDE_ACTIVE" == true ]]; then
      if path_is_real_dir "$use_sudo" "$path"; then
        find_mtime_args=()
        if has_positive_age "$age"; then
          find_mtime_args+=("-mtime" "+$age")
        fi
        via=""
        [[ "$use_sudo" = true ]] && via=" with sudo"

        status_echo "  Cleaning filtered files in ${YELLOW}$name${NC}${via}..."
        aged_path_rc=0
        cleanup_target_path_unchanged "$use_sudo" "$path" "$planned_identity" || aged_path_rc=$?
        if [[ "$aged_path_rc" -eq 2 ]]; then
          status_echo "  [${YELLOW}SKIP${NC}] $name: skipped: target no longer exists."
          target_skipped=true
        elif [[ "$aged_path_rc" -ne 0 ]]; then
          printf "  %sError: Refusing to clean '%s'%s: path changed since analysis.%s\n" "$RED" "$path" "$via" "$NC" >&2
          OPERATION_FAILED=true
          target_failed=true
        elif ! prune_since=$(date +%s%N); then
          OPERATION_FAILED=true
          target_failed=true
        elif deleted_count=$(exec 9>&- 8>&- 7<&- 6<&-; with_sudo "$use_sudo" find "$path" -xdev -mindepth 1 "${EXCLUDE_FIND_ARGS[@]}" \( -type f -o -type l \) "${find_mtime_args[@]}" -printf x -delete | wc -c); then
          deleted_count=${deleted_count//[[:space:]]/}
          if [[ "$deleted_count" == 0 ]]; then
            status_echo "  [${YELLOW}SKIP${NC}] $name: no queued files still match."
            result_skipped=$((result_skipped + 1))
            continue
          fi
          if check_tree_mounts "$use_sudo" "$path" contents >&2 \
             && cleanup_target_path_unchanged "$use_sudo" "$path" "$planned_identity"; then
            prune_dir_args=()
            if has_positive_age "$age"; then
              # An empty directory goes when it is old enough itself or when this run emptied
              # it. File times come from the coarse kernel clock, so allow it 20 ms.
              prune_since=$((prune_since - 20000000))
              prune_dir_args=("(" "${find_mtime_args[@]}" -o -newermt "@${prune_since:0:-9}.${prune_since: -9}" ")")
            fi
            # shortcut: an empty directory that another program makes during the run counts as
            # emptied here; record the parents of deleted files if that ever matters.
            # find reads a directory's time before it enters it, so a parent emptied by this
            # pass is seen by the next one.
            while [[ -n "$(with_sudo "$use_sudo" find "$path" -xdev -mindepth 1 "${EXCLUDE_FIND_ARGS[@]}" -type d -empty "${prune_dir_args[@]}" -delete -printf x 2>/dev/null)" ]]; do
              [[ ${#prune_dir_args[@]} -gt 0 ]] || break
            done
          fi
          total_deleted_bytes=$((total_deleted_bytes + size))
        else
          printf "  %sError: Failed to completely clean aged/filtered files in '%s'%s%s\n" "$RED" "$path" "$via" "$NC" >&2
          OPERATION_FAILED=true
          target_failed=true
        fi
      else
        # Single file or symlink deletion
        delete_path_full "$path" "$name" "$use_sudo" "$size" "$planned_identity"
      fi
    else
      # Full folder/file deletion
      delete_path_full "$path" "$name" "$use_sudo" "$size" "$planned_identity"
    fi
  fi

  if [[ "$target_skipped" == true ]]; then
    result_skipped=$((result_skipped + 1))
    continue
  fi

  # Log the quarantine/delete outcome for this target (opt-in; the predefined
  # action path logs and continues before reaching here). Records only
  # path/metadata the tool already prints -- never file contents.
  if [[ "$LOG_ENABLED" == true ]]; then
    op_bytes=""
    op_session=""
    if [[ "$target_failed" == true ]]; then
      op_outcome=failed
    else
      op_outcome=success
      op_bytes="$size"
      [[ "$row_uses_trash" = true && -n "${QUARANTINE_DIR:-}" ]] && op_session="${QUARANTINE_DIR##*/}"
    fi
    if [[ "$row_uses_trash" = true ]]; then
      log_operation_event --mode quarantine --risk "$risk_level" --target "$name" --path "$path" --bytes "$op_bytes" --session "$op_session" --outcome "$op_outcome"
    else
      log_operation_event --mode delete --risk "$risk_level" --target "$name" --path "$path" --bytes "$op_bytes" --outcome "$op_outcome"
    fi
  fi
  if [[ "$target_failed" == true ]]; then
    result_failed=$((result_failed + 1))
    result_failed_names+="${result_failed_names:+, }${name}"
    RESULT_FAILED_TARGETS+=("$name")
    if [[ "$FAIL_FAST" == true ]]; then
      fail_fast_not_attempted=0
      for (( rest_pos = cleanup_pos + 1; rest_pos < ${#cleanup_order[@]}; rest_pos++ )); do
        j="${cleanup_order[$rest_pos]}"
        if [[ "${parsed_exists[$j]}" == true && "${parsed_safety[$j]}" -ne 1 ]]; then
          fail_fast_not_attempted=$((fail_fast_not_attempted + 1))
        fi
      done
      fail_fast_stopped="$name"
      break
    fi
  else
    result_cleaned=$((result_cleaned + 1))
  fi
done
deferred_sig=""
deferred_code=0
result_report_printed=false
# Defer INT/TERM until compaction has published and the report is on stdout, so no
# window ends the run untrapped or prints the report twice; then handle it normally.
trap 'deferred_sig=SIGINT; deferred_code=130' INT
trap 'deferred_sig=SIGTERM; deferred_code=143' TERM
if (( ${#quarantine_row_updates[@]} )); then
  compact_quarantine_metadata || compaction_rc=$?
  if (( compaction_rc != 0 )); then
    echo "Error: Could not finalize recovery mappings in '$QUARANTINE_DIR'." >&2
    OPERATION_FAILED=true
  fi
  quarantine_row_updates=()
fi
quarantine_inflight_key=""
_unpin_quarantine_session
format_cleanup_result_report
printf '%s\n' "$RESULT_REPORT_TEXT"
result_report_printed=true
trap 'handle_cleanup_signal SIGINT 130 "after all targets finished"' INT
trap 'handle_cleanup_signal SIGTERM 143 "after all targets finished"' TERM
if [[ -n "$deferred_sig" ]]; then
  handle_cleanup_signal "$deferred_sig" "$deferred_code" "after all targets finished"
fi
if [[ -z "$fail_fast_stopped" ]]; then
  finish_cleanup_with_retention
else
  trap - INT TERM
  save_last_cleanup_report
fi
if [[ "$OPERATION_FAILED" == true ]] || (( result_failed > 0 )); then
  journal_error_line "Cleanup failed: failed=${result_failed}; targets: ${result_failed_names:-none}; operation_failed=${OPERATION_FAILED}; retention_failed=${RETENTION_FAILED:-false}."
fi
notify_cleanup_result

echo
if [[ "$TRASH_MODE" = true ]]; then
  if [[ "$total_action_bytes" -gt 0 ]]; then
    quarantine_bytes=$((total_deleted_bytes - total_action_bytes))
    echo -e "${BOLD}${GREEN}Cleanup finished! Total space quarantined: $(format_bytes "$quarantine_bytes"); permanently reclaimed by actions: $(format_bytes "$total_action_bytes")${NC}"
  else
    echo -e "${BOLD}${GREEN}Cleanup finished! Total space quarantined: $(format_bytes "$total_deleted_bytes")${NC}"
  fi
  print_undo_hint
elif [[ -n "$QUARANTINE_DIR" ]]; then
  # Without --trash only TRASH_POLICY=quarantine rows open a session.
  echo -e "${BOLD}${GREEN}Cleanup finished! Total space quarantined: $(format_bytes "$total_quarantined_bytes"); permanently reclaimed: $(format_bytes "$((total_deleted_bytes - total_quarantined_bytes))")${NC}"
  print_undo_hint
else
  echo -e "${BOLD}${GREEN}Cleanup finished! Total space permanently reclaimed: $(format_bytes "$total_deleted_bytes")${NC}"
fi

suggest_daily_timer

# Report a non-zero status when any target failed, so an unattended run (cron,
# systemd) can detect a failure that was otherwise only printed to stderr.
if [[ "$OPERATION_FAILED" = true ]]; then
  echo -e "${RED}One or more targets failed to clean; see the errors above.${NC}" >&2
  exit 1
fi
CLEANUP_EXIT_OK=true
