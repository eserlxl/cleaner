# shellcheck shell=bash
# SPDX-License-Identifier: GPL-3.0-or-later
# shellcheck source=tests/lib/harness.sh
[[ -n "${CLEANER_TEST_HARNESS_LOADED:-}" ]] || source "$(dirname "${BASH_SOURCE[0]}")/../lib/harness.sh"
# --doctor: read-only environment checklist (config resolution and schema, check_gnu_userland,
# pgrep, flock, git, sudo -n, notify-send, user timers, quarantine session count).
echo -e "\n${BOLD}Test Case: Doctor Mode Environment Checklist${NC}"
setup_mock_env
doctor_xdg="$TEST_ENV_DIR/doctor_xdg"
mkdir -p "$doctor_xdg/linux-cleaner" \
         "$MOCK_HOME/.cache/linux-cleaner/quarantine/20260101_000000" \
         "$MOCK_HOME/.cache/linux-cleaner/quarantine/20260102_000000"
cp "$TEST_ENV_DIR/test_cleaner.conf" "$doctor_xdg/linux-cleaner/cleaner.conf"
for doc_bin in pgrep flock git notify-send; do
  cat > "$TEST_ENV_DIR/bin/$doc_bin" <<'DOC_BIN_EOF'
#!/usr/bin/env bash
exit 0
DOC_BIN_EOF
  chmod +x "$TEST_ENV_DIR/bin/$doc_bin"
done
cat > "$TEST_ENV_DIR/bin/sudo" <<'DOC_SUDO_EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-n" && "${2:-}" == "true" ]]; then
  exit 0
fi
exit 1
DOC_SUDO_EOF
chmod +x "$TEST_ENV_DIR/bin/sudo"
cat > "$TEST_ENV_DIR/bin/systemctl" <<'DOC_SYSTEMCTL_EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "--user" && "${2:-}" == "is-enabled" ]]; then
  case "${3:-}" in
    linux-cleaner-clean.timer) echo "enabled"; exit 0 ;;
    linux-cleaner-retention.timer) echo "disabled"; exit 1 ;;
    linux-cleaner-monitor.timer) echo "enabled"; exit 0 ;;
  esac
fi
exit 1
DOC_SYSTEMCTL_EOF
chmod +x "$TEST_ENV_DIR/bin/systemctl"

doc_all_ec=0
XDG_CONFIG_HOME="$doctor_xdg" PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --doctor < /dev/null > "$TEST_ENV_DIR/doctor_all.log" 2>&1 || doc_all_ec=$?
if [[ "$doc_all_ec" -ne 0 ]] \
   || ! grep -qF "OK: config: $doctor_xdg/linux-cleaner/cleaner.conf (XDG)" "$TEST_ENV_DIR/doctor_all.log" \
   || ! grep -q "^OK: check_gnu_userland:" "$TEST_ENV_DIR/doctor_all.log" \
   || ! grep -q "^OK: pgrep: $TEST_ENV_DIR/bin/pgrep$" "$TEST_ENV_DIR/doctor_all.log" \
   || ! grep -q "^OK: flock: $TEST_ENV_DIR/bin/flock$" "$TEST_ENV_DIR/doctor_all.log" \
   || ! grep -q "^OK: git: $TEST_ENV_DIR/bin/git$" "$TEST_ENV_DIR/doctor_all.log" \
   || ! grep -q "^OK: sudo -n:" "$TEST_ENV_DIR/doctor_all.log" \
   || ! grep -q "^OK: notify-send: $TEST_ENV_DIR/bin/notify-send$" "$TEST_ENV_DIR/doctor_all.log" \
   || ! grep -q "^OK: timeout: " "$TEST_ENV_DIR/doctor_all.log" \
   || ! grep -q "^INFO: timers (systemctl --user is-enabled): clean=enabled retention=disabled monitor=enabled$" "$TEST_ENV_DIR/doctor_all.log" \
   || ! grep -qF "INFO: quarantine: 2 session(s) ($MOCK_HOME/.cache/linux-cleaner/quarantine)" "$TEST_ENV_DIR/doctor_all.log" \
   || [[ -e "$MOCK_HOME/.cache/linux-cleaner/cleaner.lock" ]]; then
  echo -e "${RED}FAIL: --doctor in an all-present environment did not print the expected checklist and exit 0 (ec=$doc_all_ec).${NC}"
  cat "$TEST_ENV_DIR/doctor_all.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: --doctor prints OK/INFO lines for an all-present environment without touching any lock or file.${NC}"

# The quarantine size line follows the session line and matches du (leftover staging excluded);
# a failed measurement is a WARN that --strict turns into exit 1.
echo -e "\n${BOLD}Test Case: Doctor Reports Total Quarantine Size${NC}"
doc_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
doc_qstate="$MOCK_HOME/.local/state"
# A sized .hold gives the total a payload that empty directories (0 bytes on some filesystems) lack.
head -c 3000 /dev/zero > "$doc_qbase/20260101_000000/.hold"
mkdir -p "$doc_qbase/.cleaner-stage.leftover"
head -c 5000 /dev/zero > "$doc_qbase/.cleaner-stage.leftover/blob"
doc_qsize=$(du -sb --exclude="$doc_qbase/.cleaner-stage.*" -- "$doc_qbase" | cut -f1)
doc_qsize_full=$(du -sb -- "$doc_qbase" | cut -f1)
doc_size_ec=0
XDG_STATE_HOME="$doc_qstate" XDG_CONFIG_HOME="$doctor_xdg" PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --doctor < /dev/null > "$TEST_ENV_DIR/doctor_size.log" 2>&1 || doc_size_ec=$?
rm -rf "$doc_qbase/.cleaner-stage.leftover"
doc_size_strict_ec=0
XDG_STATE_HOME="$doc_qstate" XDG_CONFIG_HOME="$doctor_xdg" PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --doctor --strict < /dev/null > /dev/null 2>&1 || doc_size_strict_ec=$?
doc_size_line=$(grep -A1 -F "INFO: quarantine: 2 session(s), 1 held ($doc_qbase)" "$TEST_ENV_DIR/doctor_size.log" | tail -n 1)
if [[ "$doc_size_ec" -ne 0 || "$doc_size_strict_ec" -ne 0 || "$doc_qsize" -lt 3000 || "$doc_qsize" == "$doc_qsize_full" ]] \
   || ! [[ "$doc_size_line" =~ ^INFO:\ quarantine\ size:\ [0-9.]+\ [KMGT]?B\ \(${doc_qsize}\ bytes\)$ ]]; then
  echo -e "${RED}FAIL: --doctor did not print 'INFO: quarantine size: ... ($doc_qsize bytes)' after the session line (ec=$doc_size_ec, line='$doc_size_line').${NC}"
  cat "$TEST_ENV_DIR/doctor_size.log"
  exit 1
fi
doc_real_du=$(type -P du)
cat > "$TEST_ENV_DIR/bin/du" <<DOC_DU_EOF
#!/usr/bin/env bash
for arg in "\$@"; do
  [[ "\$arg" == */linux-cleaner/quarantine ]] && exit 1
done
exec "$doc_real_du" "\$@"
DOC_DU_EOF
chmod +x "$TEST_ENV_DIR/bin/du"
doc_size_ec=0
XDG_STATE_HOME="$doc_qstate" XDG_CONFIG_HOME="$doctor_xdg" PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --doctor --strict < /dev/null > "$TEST_ENV_DIR/doctor_size.log" 2>&1 || doc_size_ec=$?
doc_size_json_ec=0
doc_size_json=$(XDG_STATE_HOME="$doc_qstate" XDG_CONFIG_HOME="$doctor_xdg" PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --doctor --json < /dev/null 2>/dev/null) || doc_size_json_ec=$?
rm -f "$TEST_ENV_DIR/bin/du" "$doc_qbase/20260101_000000/.hold"
if [[ "$doc_size_ec" -ne 1 || "$doc_size_json_ec" -ne 0 ]] \
   || ! grep -qxF "WARN: quarantine size: could not be measured ($doc_qbase)" "$TEST_ENV_DIR/doctor_size.log" \
   || grep -q '^INFO: quarantine size:' "$TEST_ENV_DIR/doctor_size.log" \
   || ! grep -qxF "INFO: quarantine: 2 session(s), 1 held ($doc_qbase)" "$TEST_ENV_DIR/doctor_size.log" \
   || ! python3 -c 'import json,sys; q=json.loads(sys.argv[1]); w=q["warnings"]; q=q["quarantine"]; assert q["session_count"]==2 and q["total_bytes"] is None and q["status"]=="ok", q; assert any(x.startswith("quarantine size: could not be measured") for x in w), w' "$doc_size_json"; then
  echo -e "${RED}FAIL: --doctor did not warn (and fail under --strict) when the quarantine size could not be measured (strict ec=$doc_size_ec, json ec=$doc_size_json_ec).${NC}"
  cat "$TEST_ENV_DIR/doctor_size.log"
  printf '%s\n' "$doc_size_json"
  exit 1
fi
echo -e "${GREEN}PASS: --doctor prints the quarantine size (staging excluded) and warns when it cannot be measured.${NC}"

# Last-cleanup diagnostics use disposable state and never change doctor's status.
echo -e "\n${BOLD}Test Case: Doctor Last Cleanup Outcome${NC}"
doc_state="$MOCK_HOME/doctor-state"
doc_report="$doc_state/linux-cleaner/last-report.txt"
doc_saved=$(date '+%Y-%m-%dT%H:%M:%S')
doc_result='cleaned=1 skipped=0 failed=0 elapsed=1s'
cat > "$TEST_ENV_DIR/bin/systemctl" <<'DOC_LAST_SYSTEMCTL_EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "--user" && "${2:-}" == "is-enabled" ]]; then
  case "${3:-}" in
    linux-cleaner-clean.timer) echo "${DOCTOR_CLEAN_TIMER_STATE:-enabled}"; exit 0 ;;
    linux-cleaner-retention.timer|linux-cleaner-monitor.timer) echo disabled; exit 1 ;;
  esac
fi
exit 1
DOC_LAST_SYSTEMCTL_EOF
chmod +x "$TEST_ENV_DIR/bin/systemctl"
doc_last_case() {
  local label="$1" expected="$2" timer_state="${3:-enabled}" expected_ec ec cfg
  for expected_ec in 0 1; do
    cfg="$TEST_ENV_DIR/test_cleaner.conf"
    [[ "$expected_ec" -eq 1 ]] && cfg="$TEST_ENV_DIR/no_such_doctor.conf"
    ec=0
    XDG_STATE_HOME="$doc_state" PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
      DOCTOR_CLEAN_TIMER_STATE="$timer_state" \
      "$CLEANER_SH" --doctor --config "$cfg" \
      < /dev/null > "$TEST_ENV_DIR/doctor_last.log" 2>&1 || ec=$?
    if [[ "$ec" -ne "$expected_ec" ]] \
       || [[ "$(grep '^\(INFO\|WARN\): last cleanup:' "$TEST_ENV_DIR/doctor_last.log")" != "$expected" ]]; then
      echo -e "${RED}FAIL: --doctor last cleanup ($label), expected '$expected' and exit $expected_ec (ec=$ec).${NC}"
      cat "$TEST_ENV_DIR/doctor_last.log"
      exit 1
    fi
  done
}
doc_last_case missing 'INFO: last cleanup: none recorded'
[[ ! -e "$doc_state" ]] || { echo 'FAIL: --doctor created report state'; exit 1; }
mkdir -p "$doc_state/linux-cleaner"
printf 'Saved: %s\nResult: %s\n' "$doc_saved" "$doc_result" > "$doc_report"
doc_last_case ok "INFO: last cleanup: $doc_saved $doc_result"
if [[ "$EUID" -ne 0 ]]; then
  chmod 000 "$doc_report"
  doc_last_case unreadable 'WARN: last cleanup: report not readable'
  chmod 600 "$doc_report"
fi
printf 'Saved: %s\nResult: cleaned=0 skipped=0 failed=2 elapsed=1s\n' "$doc_saved" > "$doc_report"
doc_last_case failed "WARN: last cleanup: $doc_saved cleaned=0 skipped=0 failed=2 elapsed=1s"
printf 'Saved: %s\nResult: incomplete (started 2026-01-01T00:00:00)\n' "$doc_saved" > "$doc_report"
doc_last_case incomplete "WARN: last cleanup: $doc_saved incomplete (started 2026-01-01T00:00:00)"
printf 'Saved: %s\nResult: %s\nInterrupted: TERM before all targets finished\n' "$doc_saved" "$doc_result" > "$doc_report"
doc_last_case interrupted "WARN: last cleanup: $doc_saved $doc_result"
printf 'Saved: %s\nResult: %s\nRetention failed: true\n' "$doc_saved" "$doc_result" > "$doc_report"
doc_last_case retention "WARN: last cleanup: $doc_saved $doc_result; retention failed"
printf 'Saved: %s\nResult: %s\n' "$doc_saved" "$doc_result" > "$doc_report"
touch -d '3 days ago' "$doc_report"
doc_last_case stale "WARN: last cleanup: $doc_saved $doc_result"
doc_last_case stale_disabled "INFO: last cleanup: $doc_saved $doc_result" disabled
mv "$doc_report" "$doc_state/report-target.txt"
ln -s "$doc_state/report-target.txt" "$doc_report"
doc_last_case symlink 'WARN: last cleanup: report is symlinked'
rm "$doc_report"
rmdir "$doc_state/linux-cleaner"
mkdir "$doc_state/report-dir"
mv "$doc_state/report-target.txt" "$doc_state/report-dir/last-report.txt"
ln -s "$doc_state/report-dir" "$doc_state/linux-cleaner"
doc_last_case symlink_directory 'WARN: last cleanup: state directory is symlinked'
rm -rf "$doc_state"
echo -e "${GREEN}PASS: --doctor reports missing, successful, failed, interrupted and stale cleanups, refuses report symlinks, and preserves exit codes.${NC}"

# Daily timer plans come from the clean unit's env file and preserve doctor status.
echo -e "\n${BOLD}Test Case: Doctor Daily Timer Plan${NC}"
doc_plan_env="$MOCK_HOME/.config/linux-cleaner/env"
mkdir -p "$MOCK_HOME/.config/linux-cleaner"
doc_plan_case() {
  local label="$1" expected="$2" timer_state="${3:-enabled}" expected_ec ec cfg
  for expected_ec in 0 1; do
    cfg="$TEST_ENV_DIR/test_cleaner.conf"
    [[ "$expected_ec" -eq 1 ]] && cfg="$TEST_ENV_DIR/no_such_doctor.conf"
    ec=0
    PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
      DOCTOR_CLEAN_TIMER_STATE="$timer_state" \
      "$CLEANER_SH" --doctor --config "$cfg" \
      < /dev/null > "$TEST_ENV_DIR/doctor_plan.log" 2>&1 || ec=$?
    if [[ "$ec" -ne "$expected_ec" ]] \
       || [[ "$(grep -E '^(INFO|WARN): daily timer plan:' "$TEST_ENV_DIR/doctor_plan.log" || true)" != "$expected" ]]; then
      echo -e "${RED}FAIL: --doctor daily timer plan ($label), expected '$expected' and exit $expected_ec (ec=$ec).${NC}"
      cat "$TEST_ENV_DIR/doctor_plan.log"
      exit 1
    fi
  done
}
doc_plan_case no_env 'INFO: daily timer plan: risk=safe deletion=permanent keep-days=none (no env file)'
printf 'LINUX_CLEANER_RISK=medium\nLINUX_CLEANER_TRASH=1\nLINUX_CLEANER_TRASH_KEEP_DAYS=14\n' > "$doc_plan_env"
doc_plan_case configured "INFO: daily timer plan: risk=medium deletion=quarantine keep-days=14 ($doc_plan_env)"
printf 'LINUX_CLEANER_RISK="medium"\nLINUX_CLEANER_TRASH="1"\nLINUX_CLEANER_TRASH_KEEP_DAYS="14"\n' > "$doc_plan_env"
doc_plan_case quoted "INFO: daily timer plan: risk=medium deletion=quarantine keep-days=14 ($doc_plan_env)"
doc_plan_case disabled '' disabled
printf 'LINUX_CLEANER_RISK=high\n' > "$doc_plan_env"
doc_plan_case invalid_risk "WARN: daily timer plan: risk=high deletion=permanent keep-days=none ($doc_plan_env); invalid risk"
printf 'LINUX_CLEANER_CONFIG=%s\n' "$TEST_ENV_DIR/no_such_timer.conf" > "$doc_plan_env"
doc_plan_case missing_config "WARN: daily timer plan: risk=safe deletion=permanent keep-days=none config=$TEST_ENV_DIR/no_such_timer.conf ($doc_plan_env); config not readable"
printf 'LINUX_CLEANER_CONFIG=%s\n' "$TEST_ENV_DIR/test_cleaner.conf" > "$doc_plan_env"
doc_plan_case readable_config "INFO: daily timer plan: risk=safe deletion=permanent keep-days=none config=$TEST_ENV_DIR/test_cleaner.conf ($doc_plan_env)"
printf 'LINUX_CLEANER_RISK= DaNgErOuS \n' > "$doc_plan_env"
doc_plan_case risk_alias_spaces "INFO: daily timer plan: risk=DaNgErOuS deletion=permanent keep-days=none ($doc_plan_env)"
printf 'LINUX_CLEANER_TRASH_KEEP_DAYS=14\nLINUX_CLEANER_ONLY_PATH=%s\n' "$MOCK_HOME/.cache" > "$doc_plan_env"
doc_plan_case only_path_keep_days "WARN: daily timer plan: risk=safe deletion=permanent keep-days=14 ($doc_plan_env); only-path with keep-days"
if LC_ALL=C grep -qiE '^tr_TR\.utf-?8$' < <(locale -a 2>/dev/null); then
  # Under tr_TR, bash lowercases I to a dotless i; risk names must still match.
  printf 'LINUX_CLEANER_RISK=MEDIUM\n' > "$doc_plan_env"
  (export LC_ALL=tr_TR.UTF-8; doc_plan_case turkish_risk "INFO: daily timer plan: risk=MEDIUM deletion=permanent keep-days=none ($doc_plan_env)")
  if ! LC_ALL=tr_TR.UTF-8 run_test_case "Turkish Locale Risk MEDIUM" 0 "turkish_risk.log" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --risk MEDIUM --dry-run; then
    echo -e "${RED}FAIL: --risk MEDIUM was rejected under the Turkish locale.${NC}"
    exit 1
  fi
  # Under tr_TR, a bash [0-9] range also matches non-ASCII digits such as U+0661.
  for tr_digit_case in "--lock-wait|--lock-wait must be an integer" "--min-age|--min-age expects" \
      "--action-timeout|--action-timeout expects" "--max-duration|--max-duration expects" "--trash-keep-days|--trash-keep-days expects" \
      "--trash-keep-latest|--trash-keep-latest expects" \
      "--check-health|--check-health expects"; do
    tr_digit_flag=${tr_digit_case%%|*}
    tr_digit_args=("$tr_digit_flag" $'\xd9\xa1' --dry-run)
    [[ "$tr_digit_flag" == --check-health ]] && tr_digit_args=(--report "$tr_digit_flag" $'\xd9\xa1')
    if ! LC_ALL=tr_TR.UTF-8 run_test_case "Turkish Locale Non-ASCII Digit $tr_digit_flag" 1 "turkish_digit.log" \
         --config "$TEST_ENV_DIR/test_cleaner.conf" "${tr_digit_args[@]}" \
       || ! grep -qF -- "Error: ${tr_digit_case#*|}" "$TEST_ENV_DIR/turkish_digit.log"; then
      echo -e "${RED}FAIL: $tr_digit_flag accepted a non-ASCII digit under the Turkish locale.${NC}"
      exit 1
    fi
  done
fi
printf 'LINUX_CLEANER_TRASH=1\nLINUX_CLEANER_TRASH_KEEP_DAYS=weekly\n' > "$doc_plan_env"
doc_plan_case invalid_keep_days "WARN: daily timer plan: risk=safe deletion=quarantine keep-days=weekly ($doc_plan_env); invalid keep-days"
# The service starts in HOME: a relative config resolves there, not in the caller's directory.
cp "$TEST_ENV_DIR/test_cleaner.conf" "$TEST_ENV_DIR/timer-relative.conf"
printf 'LINUX_CLEANER_CONFIG=timer-relative.conf\n' > "$doc_plan_env"
(cd "$TEST_ENV_DIR" && doc_plan_case relative_config "WARN: daily timer plan: risk=safe deletion=permanent keep-days=none config=timer-relative.conf ($doc_plan_env); config not readable")
printf 'safe|Broken\n' > "$TEST_ENV_DIR/timer-broken.conf"
printf 'LINUX_CLEANER_CONFIG=%s\n' "$TEST_ENV_DIR/timer-broken.conf" > "$doc_plan_env"
doc_plan_case invalid_config "WARN: daily timer plan: risk=safe deletion=permanent keep-days=none config=$TEST_ENV_DIR/timer-broken.conf ($doc_plan_env); config invalid"
if [[ "$EUID" -ne 0 ]]; then
  chmod 000 "$doc_plan_env"
  doc_plan_case unreadable "WARN: daily timer plan: env file not readable ($doc_plan_env)"
  chmod 600 "$doc_plan_env"
fi
rm -f "$doc_plan_env"
echo -e "${GREEN}PASS: --doctor shows configured and default daily timer plans only when enabled and preserves exit codes.${NC}"

# Under tr_TR a bash regex A-Z range skips i: option names and long process names must still match.
if LC_ALL=C grep -qiE '^tr_TR\.utf-?8$' < <(locale -a 2>/dev/null); then
  setup_mock_env
  if ! LC_ALL=tr_TR.UTF-8 run_test_case "Turkish Locale Option As Value" 1 "turkish_option_value.log" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --exclude --interactive \
     || ! grep -qF -- "Error: --exclude requires a value, got option '--interactive'." "$TEST_ENV_DIR/turkish_option_value.log" \
     || ! LC_ALL=tr_TR.UTF-8 run_test_case "Turkish Locale Long Process Name" 0 "turkish_process.log" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run \
     || ! grep -q "BLOCKED.*Yarn Cache: Skip cleanup because process 'mock_running_proc' is active." "$TEST_ENV_DIR/turkish_process.log"; then
    echo -e "${RED}FAIL: an option value or a long process name with i was misread under the Turkish locale.${NC}"
    exit 1
  fi
  echo -e "${GREEN}PASS: option names and long process names match under the Turkish locale.${NC}"
fi

# The clean unit's env file enabling trash mode needs a retention bound; --doctor
# warns only when the clean timer is enabled and neither bound is configured.
echo -e "\n${BOLD}Test Case: Doctor Quarantine Retention Warning${NC}"
doc_env_dir="$MOCK_HOME/.config/linux-cleaner"
mkdir -p "$doc_env_dir"
doc_retention_state=disabled
doc_retention_case() {
  local label="$1" expect="$2" ec=0
  cat > "$TEST_ENV_DIR/bin/systemctl" <<DOC_RET_SYSTEMCTL_EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "--user" && "\${2:-}" == "is-enabled" ]]; then
  case "\${3:-}" in
    linux-cleaner-clean.timer) echo "enabled"; exit 0 ;;
    linux-cleaner-retention.timer) echo "$doc_retention_state"; exit 0 ;;
    linux-cleaner-monitor.timer) echo "disabled"; exit 1 ;;
  esac
fi
exit 1
DOC_RET_SYSTEMCTL_EOF
  chmod +x "$TEST_ENV_DIR/bin/systemctl"
  PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
    "$CLEANER_SH" --doctor --config "$TEST_ENV_DIR/test_cleaner.conf" \
    < /dev/null > "$TEST_ENV_DIR/doctor_retention.log" 2>&1 || ec=$?
  if [[ "$ec" -ne 0 ]] \
     || { [[ "$expect" == warn ]] && ! grep -qxF "WARN: quarantine retention: $doc_env_dir/env enables LINUX_CLEANER_TRASH for the daily timer but none of LINUX_CLEANER_TRASH_KEEP_DAYS, LINUX_CLEANER_TRASH_MAX_SIZE, LINUX_CLEANER_TRASH_KEEP_LATEST, LINUX_CLEANER_TRASH_FREE_GOAL, or linux-cleaner-retention.timer bounds the quarantine" "$TEST_ENV_DIR/doctor_retention.log"; } \
     || { [[ "$expect" == none ]] && grep -q "quarantine retention" "$TEST_ENV_DIR/doctor_retention.log"; }; then
    echo -e "${RED}FAIL: --doctor quarantine retention check ($label) expected '$expect' (ec=$ec).${NC}"
    cat "$TEST_ENV_DIR/doctor_retention.log" 2>/dev/null || true
    exit 1
  fi
}
printf 'LINUX_CLEANER_FORCE=1\nLINUX_CLEANER_TRASH="1"\n# LINUX_CLEANER_TRASH_KEEP_DAYS=30\n' > "$doc_env_dir/env"
doc_retention_case "trash without retention" warn
printf 'LINUX_CLEANER_TRASH=1\nLINUX_CLEANER_TRASH_KEEP_DAYS=30\n' > "$doc_env_dir/env"
doc_retention_case "trash with keep days" none
printf 'LINUX_CLEANER_TRASH=yes\n' > "$doc_env_dir/env"
doc_retention_state=enabled
doc_retention_case "trash with retention timer" none
doc_retention_state=enabled-runtime
doc_retention_case "trash with runtime-enabled retention timer" none
doc_retention_state=disabled
printf 'LINUX_CLEANER_TRASH=1\nLINUX_CLEANER_TRASH=0\n' > "$doc_env_dir/env"
doc_retention_case "trash disabled by a later line" none
# A valid non-zero LINUX_CLEANER_TRASH_FREE_GOAL bounds the quarantine on its own; 0 disables
# the goal and an invalid value bounds nothing (and is a daily timer plan problem).
printf 'LINUX_CLEANER_TRASH=1\nLINUX_CLEANER_TRASH_FREE_GOAL=20G\n' > "$doc_env_dir/env"
doc_retention_case "trash with only a free-space goal" none
if grep -qF "invalid trash-free-goal" "$TEST_ENV_DIR/doctor_retention.log"; then
  echo -e "${RED}FAIL: --doctor reported a valid LINUX_CLEANER_TRASH_FREE_GOAL as invalid.${NC}"
  cat "$TEST_ENV_DIR/doctor_retention.log"
  exit 1
fi
# The daily timer plan shows the free-space goal like the other retention bounds: text
# `trash-free-goal=<SIZE>` after keep-days and JSON daily_timer_plan.trash_free_goal
# (null, and no text field, when the env file does not set the key).
doc_tfg_plan_check() {
  local label="$1" want="$2" ec=0 want_line="INFO: daily timer plan: risk=safe deletion=quarantine keep-days=none"
  [[ -n "$want" ]] && want_line+=" trash-free-goal=$want"
  want_line+=" ($doc_env_dir/env)"
  if ! grep -qxF "$want_line" "$TEST_ENV_DIR/doctor_retention.log" \
     || { [[ -z "$want" ]] && grep -qF "trash-free-goal=" "$TEST_ENV_DIR/doctor_retention.log"; }; then
    echo -e "${RED}FAIL: --doctor daily timer plan line was not '$want_line' ($label).${NC}"
    cat "$TEST_ENV_DIR/doctor_retention.log"
    exit 1
  fi
  PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
    "$CLEANER_SH" --doctor --json --config "$TEST_ENV_DIR/test_cleaner.conf" \
    < /dev/null > "$TEST_ENV_DIR/doctor_retention.json" 2>"$TEST_ENV_DIR/doctor_retention_json.err" || ec=$?
  if [[ "$ec" -ne 0 ]] || ! python3 - "$TEST_ENV_DIR/doctor_retention.json" "$want" <<'DOC_TFG_JSON'
import json, sys
doc = json.load(open(sys.argv[1]))
plan = doc["daily_timer_plan"]
want = sys.argv[2] or None
assert plan["trash_free_goal"] == want, plan
assert plan["keep_days"] is None and plan["max_size"] is None and plan["keep_latest"] is None, plan
assert plan["status"] == "ok" and plan["problems"] == [], plan
assert list(plan).index("trash_free_goal") == list(plan).index("keep_latest") + 1, list(plan)
assert doc["quarantine_retention"]["warn"] is False, doc["quarantine_retention"]
DOC_TFG_JSON
  then
    echo -e "${RED}FAIL: --doctor --json daily_timer_plan.trash_free_goal was not ${want:-null} ($label, ec=$ec).${NC}"
    cat "$TEST_ENV_DIR/doctor_retention.json" "$TEST_ENV_DIR/doctor_retention_json.err" 2>/dev/null || true
    exit 1
  fi
}
doc_tfg_plan_check "trash with only a free-space goal" 20G
printf 'LINUX_CLEANER_TRASH=1\n' > "$doc_env_dir/env"
doc_retention_state=enabled
doc_retention_case "trash bounded by the retention timer, no free-space goal" none
doc_tfg_plan_check "trash bounded by the retention timer, no free-space goal" ""
doc_retention_state=disabled
printf 'LINUX_CLEANER_TRASH=1\nLINUX_CLEANER_TRASH_FREE_GOAL=0\n' > "$doc_env_dir/env"
doc_retention_case "trash with a disabled free-space goal" warn
printf 'LINUX_CLEANER_TRASH=1\nLINUX_CLEANER_TRASH_FREE_GOAL=10X\n' > "$doc_env_dir/env"
doc_retention_case "trash with an invalid free-space goal" warn
if ! grep -qE '^WARN: daily timer plan: .*; invalid trash-free-goal' "$TEST_ENV_DIR/doctor_retention.log"; then
  echo -e "${RED}FAIL: --doctor did not report an invalid LINUX_CLEANER_TRASH_FREE_GOAL as a daily timer plan problem.${NC}"
  cat "$TEST_ENV_DIR/doctor_retention.log"
  exit 1
fi
if ! grep -qxF "WARN: daily timer plan: risk=safe deletion=quarantine keep-days=none trash-free-goal=10X ($doc_env_dir/env); invalid trash-free-goal" "$TEST_ENV_DIR/doctor_retention.log"; then
  echo -e "${RED}FAIL: --doctor did not show an invalid LINUX_CLEANER_TRASH_FREE_GOAL verbatim on the daily timer plan line.${NC}"
  cat "$TEST_ENV_DIR/doctor_retention.log"
  exit 1
fi
doc_tfg_only_path="$TEST_ENV_DIR/doctor_tfg_only_path"
mkdir -p "$doc_tfg_only_path"
printf 'LINUX_CLEANER_TRASH=1\nLINUX_CLEANER_TRASH_FREE_GOAL=20G\nLINUX_CLEANER_ONLY_PATH=%s\n' "$doc_tfg_only_path" > "$doc_env_dir/env"
doc_retention_case "free-space goal with only-path" none
if ! grep -qE '^WARN: daily timer plan: .*; only-path with trash-free-goal' "$TEST_ENV_DIR/doctor_retention.log" \
   || grep -qF "invalid trash-free-goal" "$TEST_ENV_DIR/doctor_retention.log"; then
  echo -e "${RED}FAIL: --doctor did not report LINUX_CLEANER_ONLY_PATH with LINUX_CLEANER_TRASH_FREE_GOAL as a daily timer plan problem.${NC}"
  cat "$TEST_ENV_DIR/doctor_retention.log"
  exit 1
fi
# The timer-config branch (a config that quarantines rows via field 8) counts the goal too.
doc_tfg_conf="$TEST_ENV_DIR/doctor_tfg_quarantine.conf"
mkdir -p "$MOCK_HOME/doctor_tfg_target"
printf 'safe|KeepRow|%s|quarantined row|0|||quarantine\n' "$MOCK_HOME/doctor_tfg_target" > "$doc_tfg_conf"
printf 'LINUX_CLEANER_CONFIG=%s\n' "$doc_tfg_conf" > "$doc_env_dir/env"
doc_retention_case "field-8 quarantine config without a bound" config-warn
if ! grep -qxF "WARN: quarantine retention: daily timer config quarantines rows ($doc_tfg_conf) but none of LINUX_CLEANER_TRASH_KEEP_DAYS, LINUX_CLEANER_TRASH_MAX_SIZE, LINUX_CLEANER_TRASH_KEEP_LATEST, LINUX_CLEANER_TRASH_FREE_GOAL, or linux-cleaner-retention.timer bounds the quarantine" "$TEST_ENV_DIR/doctor_retention.log"; then
  echo -e "${RED}FAIL: --doctor did not warn (naming LINUX_CLEANER_TRASH_FREE_GOAL) when the timer config quarantines rows without a bound.${NC}"
  cat "$TEST_ENV_DIR/doctor_retention.log"
  exit 1
fi
printf 'LINUX_CLEANER_CONFIG=%s\nLINUX_CLEANER_TRASH_FREE_GOAL=5G\n' "$doc_tfg_conf" > "$doc_env_dir/env"
doc_retention_case "field-8 quarantine config with only a free-space goal" none
rm -f "$doc_env_dir/env" "$doc_tfg_conf"
rm -rf "$doc_tfg_only_path" "$MOCK_HOME/doctor_tfg_target"
echo -e "${GREEN}PASS: --doctor warns when the daily timer quarantines with no retention bound, and only then.${NC}"

# monitor.env sits beside the home timer env file. A conflict or an unreadable
# file warns; an absent file does not. XDG_CONFIG_HOME does not move either path.
echo -e "\n${BOLD}Test Case: Doctor Monitor Env Warnings${NC}"
mkdir -p "$doc_env_dir"
doc_mon_xdg="$TEST_ENV_DIR/doctor_mon_xdg"
mkdir -p "$doc_mon_xdg/linux-cleaner"
cat > "$TEST_ENV_DIR/bin/systemctl" <<'DOC_MON_SYSTEMCTL_EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "--user" && "${2:-}" == "is-enabled" ]]; then
  case "${3:-}" in
    linux-cleaner-clean.timer) echo "enabled"; exit 0 ;;
    linux-cleaner-retention.timer) echo "disabled"; exit 1 ;;
    linux-cleaner-monitor.timer) echo "disabled"; exit 1 ;;
  esac
fi
exit 1
DOC_MON_SYSTEMCTL_EOF
chmod +x "$TEST_ENV_DIR/bin/systemctl"
printf 'LINUX_CLEANER_TRASH=1\n' > "$doc_env_dir/env"
printf 'LINUX_CLEANER_ONLY_PATH=/tmp\nLINUX_CLEANER_TRASH_KEEP_DAYS=7\n' > "$doc_env_dir/monitor.env"
doc_mon_ec=0
XDG_CONFIG_HOME="$doc_mon_xdg" PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --doctor --config "$TEST_ENV_DIR/test_cleaner.conf" \
  < /dev/null > "$TEST_ENV_DIR/doctor_monitor.log" 2>&1 || doc_mon_ec=$?
if [[ "$doc_mon_ec" -ne 0 ]] \
   || ! grep -qxF "WARN: monitor env: $doc_env_dir/monitor.env combines LINUX_CLEANER_ONLY_PATH with LINUX_CLEANER_TRASH_KEEP_DAYS" "$TEST_ENV_DIR/doctor_monitor.log" \
   || ! grep -qxF "WARN: quarantine retention: $doc_env_dir/env enables LINUX_CLEANER_TRASH for the daily timer but none of LINUX_CLEANER_TRASH_KEEP_DAYS, LINUX_CLEANER_TRASH_MAX_SIZE, LINUX_CLEANER_TRASH_KEEP_LATEST, LINUX_CLEANER_TRASH_FREE_GOAL, or linux-cleaner-retention.timer bounds the quarantine" "$TEST_ENV_DIR/doctor_monitor.log"; then
  echo -e "${RED}FAIL: --doctor did not warn about a conflicting monitor.env and the home timer env (ec=$doc_mon_ec).${NC}"
  cat "$TEST_ENV_DIR/doctor_monitor.log" 2>/dev/null || true
  exit 1
fi
printf 'LINUX_CLEANER_ONLY_PATH=/tmp\nLINUX_CLEANER_TRASH_FREE_GOAL=20G\n' > "$doc_env_dir/monitor.env"
doc_mon_ec=0
XDG_CONFIG_HOME="$doc_mon_xdg" PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --doctor --json --config "$TEST_ENV_DIR/test_cleaner.conf" \
  < /dev/null > "$TEST_ENV_DIR/doctor_monitor_tfg.json" 2>&1 || doc_mon_ec=$?
if [[ "$doc_mon_ec" -ne 0 ]] || ! python3 - "$TEST_ENV_DIR/doctor_monitor_tfg.json" "$doc_env_dir/monitor.env" <<'PY'; then
import json, pathlib, sys
d = json.loads(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))
assert d["monitor_env"]["status"] == "conflict", d["monitor_env"]
assert "only-path with trash-free-goal" in d["monitor_env"]["problems"], d["monitor_env"]
assert f"monitor env: {sys.argv[2]} combines LINUX_CLEANER_ONLY_PATH with LINUX_CLEANER_TRASH_FREE_GOAL" in d["warnings"], d["warnings"]
PY
  echo -e "${RED}FAIL: --doctor did not flag monitor.env combining LINUX_CLEANER_ONLY_PATH with LINUX_CLEANER_TRASH_FREE_GOAL (ec=$doc_mon_ec).${NC}"
  cat "$TEST_ENV_DIR/doctor_monitor_tfg.json" 2>/dev/null || true
  exit 1
fi
rm -f "$doc_env_dir/monitor.env"
doc_mon_ec=0
XDG_CONFIG_HOME="$doc_mon_xdg" PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --doctor --config "$TEST_ENV_DIR/test_cleaner.conf" \
  < /dev/null > "$TEST_ENV_DIR/doctor_monitor.log" 2>&1 || doc_mon_ec=$?
if [[ "$doc_mon_ec" -ne 0 ]] \
   || grep -q "WARN: monitor env:" "$TEST_ENV_DIR/doctor_monitor.log"; then
  echo -e "${RED}FAIL: --doctor printed a monitor env line when monitor.env was absent (ec=$doc_mon_ec).${NC}"
  cat "$TEST_ENV_DIR/doctor_monitor.log" 2>/dev/null || true
  exit 1
fi
for mon_blank_pair in $'LINUX_CLEANER_ONLY_PATH=/tmp\nLINUX_CLEANER_TRASH_KEEP_DAYS="   "\n' \
                      $'LINUX_CLEANER_ONLY_PATH=\'   \'\nLINUX_CLEANER_TRASH_KEEP_DAYS=7\n'; do
  printf '%s' "$mon_blank_pair" > "$doc_env_dir/monitor.env"
  doc_mon_ec=0
  XDG_CONFIG_HOME="$doc_mon_xdg" PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
    "$CLEANER_SH" --doctor --config "$TEST_ENV_DIR/test_cleaner.conf" \
    < /dev/null > "$TEST_ENV_DIR/doctor_monitor.log" 2>&1 || doc_mon_ec=$?
  if [[ "$doc_mon_ec" -ne 0 ]] \
     || ! grep -qxF "WARN: monitor env: $doc_env_dir/monitor.env combines LINUX_CLEANER_ONLY_PATH with LINUX_CLEANER_TRASH_KEEP_DAYS" "$TEST_ENV_DIR/doctor_monitor.log" \
     || ! grep -qE "invalid (keep-days|only-path)" "$TEST_ENV_DIR/doctor_monitor.log"; then
    echo -e "${RED}FAIL: --doctor ignored literal quoted-whitespace monitor.env value (ec=$doc_mon_ec).${NC}"
    cat "$TEST_ENV_DIR/doctor_monitor.log" 2>/dev/null || true
    exit 1
  fi
done
rm -f "$doc_env_dir/monitor.env"
mkdir "$doc_env_dir/monitor.env"
doc_mon_ec=0
XDG_CONFIG_HOME="$doc_mon_xdg" PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --doctor --config "$TEST_ENV_DIR/test_cleaner.conf" \
  < /dev/null > "$TEST_ENV_DIR/doctor_monitor.log" 2>&1 || doc_mon_ec=$?
rmdir "$doc_env_dir/monitor.env"
if [[ "$doc_mon_ec" -ne 0 ]] \
   || ! grep -qxF "WARN: monitor env: $doc_env_dir/monitor.env (not readable)" "$TEST_ENV_DIR/doctor_monitor.log" \
   || grep -q "combines LINUX_CLEANER_ONLY_PATH" "$TEST_ENV_DIR/doctor_monitor.log"; then
  echo -e "${RED}FAIL: --doctor did not warn about a directory at monitor.env (ec=$doc_mon_ec).${NC}"
  cat "$TEST_ENV_DIR/doctor_monitor.log" 2>/dev/null || true
  exit 1
fi
if [[ "$EUID" -ne 0 ]]; then
  printf 'LINUX_CLEANER_ONLY_PATH=/tmp\n' > "$doc_env_dir/monitor.env"
  chmod 000 "$doc_env_dir/monitor.env"
  doc_mon_ec=0
  XDG_CONFIG_HOME="$doc_mon_xdg" PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
    "$CLEANER_SH" --doctor --config "$TEST_ENV_DIR/test_cleaner.conf" \
    < /dev/null > "$TEST_ENV_DIR/doctor_monitor.log" 2>&1 || doc_mon_ec=$?
  chmod 600 "$doc_env_dir/monitor.env"
  if [[ "$doc_mon_ec" -ne 0 ]] \
     || ! grep -qxF "WARN: monitor env: $doc_env_dir/monitor.env (not readable)" "$TEST_ENV_DIR/doctor_monitor.log" \
     || grep -q "combines LINUX_CLEANER_ONLY_PATH" "$TEST_ENV_DIR/doctor_monitor.log"; then
    echo -e "${RED}FAIL: --doctor did not warn about an unreadable monitor.env (ec=$doc_mon_ec).${NC}"
    cat "$TEST_ENV_DIR/doctor_monitor.log" 2>/dev/null || true
    exit 1
  fi
fi
rm -f "$doc_env_dir/env" "$doc_env_dir/monitor.env"
echo -e "${GREEN}PASS: --doctor warns on a conflicting or unreadable monitor.env, stays silent when it is absent, and still reads the home timer env when XDG_CONFIG_HOME points elsewhere.${NC}"

# Checkout fallback when XDG config is absent; the /etc candidate is redirected
# in a copy so the host's own install cannot answer instead.
rm -rf "$doctor_xdg" "$MOCK_HOME/.cache/linux-cleaner/quarantine"
doc_checkout_dir="$TEST_ENV_DIR/doctor_checkout"
mkdir -p "$doc_checkout_dir"
sed 's|"/etc/linux-cleaner/cleaner.conf"|"'"$doc_checkout_dir"'/etc/cleaner.conf"|' "$CLEANER_SH" > "$doc_checkout_dir/cleaner.sh"
cp "$TEST_ENV_DIR/test_cleaner.conf" "$doc_checkout_dir/cleaner.conf"
doc_checkout_ec=0
XDG_CONFIG_HOME="$doctor_xdg" PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  bash "$doc_checkout_dir/cleaner.sh" --doctor < /dev/null > "$TEST_ENV_DIR/doctor_checkout.log" 2>&1 || doc_checkout_ec=$?
if [[ "$doc_checkout_ec" -ne 0 ]] \
   || ! grep -qxF "OK: config: $doc_checkout_dir/cleaner.conf (checkout)" "$TEST_ENV_DIR/doctor_checkout.log" \
   || ! grep -qF "INFO: quarantine: 0 session(s) ($MOCK_HOME/.cache/linux-cleaner/quarantine)" "$TEST_ENV_DIR/doctor_checkout.log" \
   || [[ -e "$MOCK_HOME/.cache/linux-cleaner/quarantine" ]]; then
  echo -e "${RED}FAIL: --doctor without XDG config did not resolve fallback config or created quarantine dir (ec=$doc_checkout_ec).${NC}"
  cat "$TEST_ENV_DIR/doctor_checkout.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: --doctor resolves fallback config and reports 0 quarantine sessions without creating the directory.${NC}"

# Missing pgrep/flock/git emit WARN lines and still exit 0 when a readable config exists.
doc_min_bin="$TEST_ENV_DIR/doctor_min_bin"
mkdir -p "$doc_min_bin"
for base_tool in bash du stat find realpath mktemp rm id dirname basename tr sed awk cut sort tail cat date chmod mkdir mv cp rmdir timeout; do
  if tool_real=$(command -v "$base_tool" 2>/dev/null); then
    ln -sf "$tool_real" "$doc_min_bin/$base_tool"
  fi
done
doc_warn_ec=0
PATH="$doc_min_bin" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --doctor --config "$TEST_ENV_DIR/test_cleaner.conf" \
  < /dev/null > "$TEST_ENV_DIR/doctor_warn.log" 2>&1 || doc_warn_ec=$?
if [[ "$doc_warn_ec" -ne 0 ]] \
   || ! grep -qxF "OK: config: $TEST_ENV_DIR/test_cleaner.conf (explicit)" "$TEST_ENV_DIR/doctor_warn.log" \
   || ! grep -q "^OK: check_gnu_userland:" "$TEST_ENV_DIR/doctor_warn.log" \
   || ! grep -q "^WARN: pgrep: not found" "$TEST_ENV_DIR/doctor_warn.log" \
   || ! grep -q "^WARN: flock: not found" "$TEST_ENV_DIR/doctor_warn.log" \
   || ! grep -q "^WARN: git: not found" "$TEST_ENV_DIR/doctor_warn.log" \
   || ! grep -q "^INFO: sudo -n:" "$TEST_ENV_DIR/doctor_warn.log" \
   || ! grep -q "^INFO: notify-send: not found" "$TEST_ENV_DIR/doctor_warn.log" \
   || ! grep -q "^INFO: timers (systemctl --user is-enabled): clean=unavailable retention=unavailable monitor=unavailable$" "$TEST_ENV_DIR/doctor_warn.log"; then
  echo -e "${RED}FAIL: --doctor with missing pgrep/flock/git did not emit WARN lines and exit 0 (ec=$doc_warn_ec).${NC}"
  cat "$TEST_ENV_DIR/doctor_warn.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: --doctor emits WARN lines for missing pgrep/flock/git while exiting 0.${NC}"

# A missing or unreadable config means cleanup cannot run: --doctor warns and exits 1,
# and cleanup refuses an unreadable config with one Error: line before any analysis.
doc_cfg_ec=0
HOME="$MOCK_HOME" "$CLEANER_SH" --doctor --config "$TEST_ENV_DIR/no_such_doctor.conf" \
  < /dev/null > "$TEST_ENV_DIR/doctor_nocfg.log" 2>&1 || doc_cfg_ec=$?
if [[ "$doc_cfg_ec" -ne 1 ]] \
   || ! grep -qxF "WARN: config: $TEST_ENV_DIR/no_such_doctor.conf (explicit, not found)" "$TEST_ENV_DIR/doctor_nocfg.log"; then
  echo -e "${RED}FAIL: --doctor with a missing config did not warn and exit 1 (ec=$doc_cfg_ec).${NC}"
  cat "$TEST_ENV_DIR/doctor_nocfg.log" 2>/dev/null || true
  exit 1
fi
if [[ "$EUID" -ne 0 ]]; then
  unreadable_cfg="$TEST_ENV_DIR/unreadable_cleaner.conf"
  cp "$TEST_ENV_DIR/test_cleaner.conf" "$unreadable_cfg"
  chmod 000 "$unreadable_cfg"
  doc_cfg_ec=0
  HOME="$MOCK_HOME" "$CLEANER_SH" --doctor --config "$unreadable_cfg" \
    < /dev/null > "$TEST_ENV_DIR/doctor_unreadable.log" 2>&1 || doc_cfg_ec=$?
  unreadable_clean_ec=0
  HOME="$MOCK_HOME" "$CLEANER_SH" --dry-run --config "$unreadable_cfg" \
    < /dev/null > "$TEST_ENV_DIR/unreadable_cfg.log" 2>&1 || unreadable_clean_ec=$?
  chmod 600 "$unreadable_cfg"
  if [[ "$doc_cfg_ec" -ne 1 ]] \
     || ! grep -qxF "WARN: config: $unreadable_cfg (explicit, not readable)" "$TEST_ENV_DIR/doctor_unreadable.log" \
     || [[ "$unreadable_clean_ec" -ne 1 ]] \
     || ! grep -qF "Error: Configuration file '$unreadable_cfg' is not readable" "$TEST_ENV_DIR/unreadable_cfg.log" \
     || grep -q "Permission denied\|Analyzing targets" "$TEST_ENV_DIR/unreadable_cfg.log"; then
    echo -e "${RED}FAIL: an unreadable config was not refused cleanly by cleanup and --doctor (doctor=$doc_cfg_ec clean=$unreadable_clean_ec).${NC}"
    cat "$TEST_ENV_DIR/doctor_unreadable.log" "$TEST_ENV_DIR/unreadable_cfg.log" 2>/dev/null || true
    exit 1
  fi
fi
echo -e "${GREEN}PASS: --doctor exits 1 for a missing or unreadable config, and cleanup refuses an unreadable config with a clear error.${NC}"

# An unreadable quarantine directory is reported as a WARN, never as zero sessions.
if [[ "$EUID" -ne 0 ]]; then
  doc_q="$MOCK_HOME/.cache/linux-cleaner/quarantine"
  mkdir -p "$doc_q/20260101_000000"
  chmod 000 "$doc_q"
  doc_q_ec=0
  HOME="$MOCK_HOME" "$CLEANER_SH" --doctor --config "$TEST_ENV_DIR/test_cleaner.conf" \
    < /dev/null > "$TEST_ENV_DIR/doctor_quarantine.log" 2>&1 || doc_q_ec=$?
  chmod 700 "$doc_q"
  if [[ "$doc_q_ec" -ne 0 ]] \
     || ! grep -qxF "WARN: quarantine: cannot enumerate sessions ($doc_q)" "$TEST_ENV_DIR/doctor_quarantine.log" \
     || grep -q "session(s)" "$TEST_ENV_DIR/doctor_quarantine.log"; then
    echo -e "${RED}FAIL: --doctor did not warn about an unreadable quarantine directory (ec=$doc_q_ec).${NC}"
    cat "$TEST_ENV_DIR/doctor_quarantine.log" 2>/dev/null || true
    exit 1
  fi
  echo -e "${GREEN}PASS: --doctor warns when the quarantine directory cannot be enumerated.${NC}"
fi

# A readable config with a schema error warns and exits 1; the rest of the
# checklist still prints. A valid config stays OK.
echo -e "\n${BOLD}Test Case: Doctor Invalid Config Schema Exits 1${NC}"
doc_schema_cfg="$TEST_ENV_DIR/doctor_schema.conf"
rm -rf "$MOCK_HOME/.cache/linux-cleaner"
doc_schema_assert() {
  local label="$1" cfg="$2" source="$3" fragment="$4" ec="$5"
  if [[ "$ec" -ne 1 ]] \
     || ! grep -qF "WARN: config: ${cfg} (${source}, " "$TEST_ENV_DIR/doctor_schema.log" \
     || ! grep -qF "$fragment" "$TEST_ENV_DIR/doctor_schema.log" \
     || ! grep -q "^OK: check_gnu_userland:" "$TEST_ENV_DIR/doctor_schema.log" \
     || ! grep -q "^INFO: quarantine:" "$TEST_ENV_DIR/doctor_schema.log" \
     || ! awk 'BEGIN { w = 0; g = 0 } /^WARN: config: / { w = NR } /^OK: check_gnu_userland:/ { g = NR } END { exit !(w > 0 && g > w) }' "$TEST_ENV_DIR/doctor_schema.log" \
     || [[ -e "$MOCK_HOME/.cache/linux-cleaner" ]]; then
    echo -e "${RED}FAIL: --doctor schema check ($label) did not warn and continue (ec=$ec).${NC}"
    cat "$TEST_ENV_DIR/doctor_schema.log" "$TEST_ENV_DIR/doctor_schema.err" 2>/dev/null || true
    exit 1
  fi
}
doc_schema_explicit() {
  local label="$1" fragment="$2" ec=0
  HOME="$MOCK_HOME" "$CLEANER_SH" --doctor --config "$doc_schema_cfg" \
    < /dev/null > "$TEST_ENV_DIR/doctor_schema.log" 2> "$TEST_ENV_DIR/doctor_schema.err" || ec=$?
  doc_schema_assert "$label" "$doc_schema_cfg" "explicit" "$fragment" "$ec"
}
printf 'bad_line_only\n' > "$doc_schema_cfg"
doc_schema_explicit "bad field count" "expected 5-8 fields"
printf 'bogus|Name|/tmp/x|desc|0\n' > "$doc_schema_cfg"
doc_schema_explicit "invalid risk" "Unknown risk level"
printf 'safe|Name|/tmp/x|desc|0||action:not_a_real_action\n' > "$doc_schema_cfg"
doc_schema_explicit "unknown action" "Unknown action"
printf 'safe|Name|/tmp/x|desc|nope\n' > "$doc_schema_cfg"
doc_schema_explicit "non-integer MIN_AGE_DAYS" "invalid MIN_AGE_DAYS"
printf 'protect|/tmp/x|extra\n' > "$doc_schema_cfg"
doc_schema_explicit "bad protect line" "protect line requires 2 fields"
doc_schema_ok_ec=0
HOME="$MOCK_HOME" "$CLEANER_SH" --doctor --config "$TEST_ENV_DIR/test_cleaner.conf" \
  < /dev/null > "$TEST_ENV_DIR/doctor_schema_ok.log" 2> "$TEST_ENV_DIR/doctor_schema_ok.err" || doc_schema_ok_ec=$?
if [[ "$doc_schema_ok_ec" -ne 0 ]] \
   || ! grep -qxF "OK: config: $TEST_ENV_DIR/test_cleaner.conf (explicit)" "$TEST_ENV_DIR/doctor_schema_ok.log" \
   || grep -q "^WARN: config:" "$TEST_ENV_DIR/doctor_schema_ok.log" \
   || [[ -e "$MOCK_HOME/.cache/linux-cleaner" ]]; then
  echo -e "${RED}FAIL: --doctor with a valid config did not print OK: config and exit 0 (ec=$doc_schema_ok_ec).${NC}"
  cat "$TEST_ENV_DIR/doctor_schema_ok.log" "$TEST_ENV_DIR/doctor_schema_ok.err" 2>/dev/null || true
  exit 1
fi
doc_schema_xdg="$TEST_ENV_DIR/doctor_schema_xdg"
mkdir -p "$doc_schema_xdg/linux-cleaner"
printf 'bad_line_only\n' > "$doc_schema_xdg/linux-cleaner/cleaner.conf"
doc_schema_ec=0
env -u LINUX_CLEANER_CONFIG XDG_CONFIG_HOME="$doc_schema_xdg" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --doctor < /dev/null > "$TEST_ENV_DIR/doctor_schema.log" 2> "$TEST_ENV_DIR/doctor_schema.err" || doc_schema_ec=$?
doc_schema_assert "XDG source" "$doc_schema_xdg/linux-cleaner/cleaner.conf" "XDG" "expected 5-8 fields" "$doc_schema_ec"
doc_schema_root="$TEST_ENV_DIR/doctor_schema_src"
mkdir -p "$doc_schema_root/etc" "$doc_schema_root/xdg-empty"
sed 's|"/etc/linux-cleaner/cleaner.conf"|"'"$doc_schema_root"'/etc/cleaner.conf"|' "$CLEANER_SH" > "$doc_schema_root/cleaner.sh"
printf 'bad_line_only\n' > "$doc_schema_root/etc/cleaner.conf"
doc_schema_ec=0
env -u LINUX_CLEANER_CONFIG XDG_CONFIG_HOME="$doc_schema_root/xdg-empty" HOME="$MOCK_HOME" \
  bash "$doc_schema_root/cleaner.sh" --doctor < /dev/null > "$TEST_ENV_DIR/doctor_schema.log" 2> "$TEST_ENV_DIR/doctor_schema.err" || doc_schema_ec=$?
doc_schema_assert "/etc source" "$doc_schema_root/etc/cleaner.conf" "/etc" "expected 5-8 fields" "$doc_schema_ec"
rm -f "$doc_schema_root/etc/cleaner.conf"
printf 'bad_line_only\n' > "$doc_schema_root/cleaner.conf"
doc_schema_ec=0
env -u LINUX_CLEANER_CONFIG XDG_CONFIG_HOME="$doc_schema_root/xdg-empty" HOME="$MOCK_HOME" \
  bash "$doc_schema_root/cleaner.sh" --doctor < /dev/null > "$TEST_ENV_DIR/doctor_schema.log" 2> "$TEST_ENV_DIR/doctor_schema.err" || doc_schema_ec=$?
doc_schema_assert "checkout source" "$doc_schema_root/cleaner.conf" "checkout" "expected 5-8 fields" "$doc_schema_ec"
echo -e "${GREEN}PASS: --doctor exits 1 on an invalid config schema, still prints the later checklist, and keeps OK for a valid config.${NC}"

# Failing GNU userland probe prints WARN and exits 1.
cat > "$TEST_ENV_DIR/bin/stat" <<'DOC_BAD_STAT_EOF'
#!/usr/bin/env bash
exit 1
DOC_BAD_STAT_EOF
chmod +x "$TEST_ENV_DIR/bin/stat"
if ! run_test_case "Doctor Failing GNU Probe Exits 1" 1 "doctor_bad_gnu.log" --doctor \
   || ! grep -q "^WARN: check_gnu_userland:" "$TEST_ENV_DIR/doctor_bad_gnu.log" \
   || ! grep -q "^WARN: check_gnu_userland: missing required GNU userland support" "$TEST_ENV_DIR/doctor_bad_gnu.log"; then
  rm -f "$TEST_ENV_DIR/bin/stat"
  echo -e "${RED}FAIL: --doctor did not exit 1 with WARN: check_gnu_userland when GNU probe failed.${NC}"
  cat "$TEST_ENV_DIR/doctor_bad_gnu.log" 2>/dev/null || true
  exit 1
fi
rm -f "$TEST_ENV_DIR/bin/stat"
echo -e "${GREEN}PASS: --doctor exits 1 when check_gnu_userland fails.${NC}"

# A missing TMPDIR is reported as an unwritable temporary directory, not a non-GNU userland.
doc_tmp_warn="cannot create a temporary directory for the probe (set TMPDIR to a writable directory)"
if ! TMPDIR="$TEST_ENV_DIR/doctor_missing_tmpdir" run_test_case "Doctor Missing TMPDIR Names The Temporary Directory" 1 \
       "doctor_bad_tmpdir.log" --doctor \
   || ! grep -qF "WARN: check_gnu_userland: $doc_tmp_warn" "$TEST_ENV_DIR/doctor_bad_tmpdir.log" \
   || grep -q "missing required GNU userland support" "$TEST_ENV_DIR/doctor_bad_tmpdir.log" \
   || ! TMPDIR="$TEST_ENV_DIR/doctor_missing_tmpdir" run_test_case "Doctor JSON Missing TMPDIR Names The Temporary Directory" 1 \
       "doctor_bad_tmpdir.json" --doctor --json \
   || ! python3 - "$TEST_ENV_DIR/doctor_bad_tmpdir.json" "check_gnu_userland: $doc_tmp_warn" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert sys.argv[2] in d["warnings"], d["warnings"]
PY
then
  echo -e "${RED}FAIL: --doctor did not name the temporary directory when TMPDIR was missing.${NC}"
  cat "$TEST_ENV_DIR/doctor_bad_tmpdir.log" "$TEST_ENV_DIR/doctor_bad_tmpdir.json" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: --doctor names the temporary directory when TMPDIR is missing.${NC}"

if ! run_test_case "Doctor With List Targets Rejected" 1 "doctor_mx_list.log" --doctor --list-targets \
   || ! run_test_case "Doctor With Only Target Rejected" 1 "doctor_mx_only.log" --doctor --only-target NPM \
   || ! run_test_case "Doctor JSON With List Targets Rejected" 1 "doctor_mx_json_list.log" --doctor --json --list-targets \
   || ! run_test_case "Doctor JSON With Only Target Rejected" 1 "doctor_mx_json_only.log" --doctor --json --only-target NPM \
   || ! run_test_case "Init Config With JSON Rejected" 1 "init_mx_json.log" --init-config --json \
   || ! run_test_case "Init Env With JSON Rejected" 1 "init_env_mx_json.log" --init-env --json; then
  echo -e "${RED}FAIL: --doctor or --init-config did not reject incompatible mode, filter, or --json flags.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --doctor rejects other modes and filter flags, and --init-config rejects --json.${NC}"

echo -e "\n${BOLD}Test Case: Doctor JSON Output${NC}"
setup_mock_env
doc_json_xdg="$TEST_ENV_DIR/doctor_json_xdg"
mkdir -p "$doc_json_xdg/linux-cleaner" \
         "$MOCK_HOME/.cache/linux-cleaner/quarantine/20260101_000000" \
         "$MOCK_HOME/.cache/linux-cleaner/quarantine/20260102_000000"
cp "$TEST_ENV_DIR/test_cleaner.conf" "$doc_json_xdg/linux-cleaner/cleaner.conf"
for doc_bin in pgrep flock git notify-send; do
  printf '#!/usr/bin/env bash\nexit 0\n' > "$TEST_ENV_DIR/bin/$doc_bin"
  chmod +x "$TEST_ENV_DIR/bin/$doc_bin"
done
cat > "$TEST_ENV_DIR/bin/sudo" <<'DOC_JSON_SUDO_EOF'
#!/usr/bin/env bash
[[ "${1:-}" == "-n" && "${2:-}" == "true" ]] && exit 0
exit 1
DOC_JSON_SUDO_EOF
chmod +x "$TEST_ENV_DIR/bin/sudo"
cat > "$TEST_ENV_DIR/bin/systemctl" <<'DOC_JSON_SYSTEMCTL_EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "--user" && "${2:-}" == "is-enabled" ]]; then
  case "${3:-}" in
    linux-cleaner-clean.timer) echo "disabled"; exit 1 ;;
    linux-cleaner-retention.timer) echo "disabled"; exit 1 ;;
    linux-cleaner-monitor.timer) echo "enabled"; exit 0 ;;
  esac
fi
exit 1
DOC_JSON_SYSTEMCTL_EOF
chmod +x "$TEST_ENV_DIR/bin/systemctl"
doc_json_state="$MOCK_HOME/doctor-json-state"
if ! python3 - "$CLEANER_SH" "$TEST_ENV_DIR" "$MOCK_HOME" "$doc_json_xdg" "$doc_json_state" "$SCRIPT_DIR/docs/cli-reference.md" <<'DOC_JSON_PY'
import json, os, pathlib, re, shutil, subprocess, sys

cleaner, test_env, home, xdg_cfg, state_dir, cli_ref_md = sys.argv[1:]
test_env_p = pathlib.Path(test_env)
home_p = pathlib.Path(home)
state_p = pathlib.Path(state_dir)
base_env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
base_env.update(
    HOME=home,
    XDG_CONFIG_HOME=xdg_cfg,
    XDG_STATE_HOME=state_dir,
    PATH=f"{test_env}/bin:{base_env.get('PATH', '')}",
)

def run_doc(args, extra_env=None):
    env = dict(base_env)
    if extra_env:
        env.update(extra_env)
    return subprocess.run(
        ["bash", cleaner, "--doctor"] + args,
        env=env,
        capture_output=True,
        text=True,
        timeout=20,
    )

# 1. All-present readiness (--doctor --json and LINUX_CLEANER_JSON=1) without creating lock or state dir.
for mode_args, extra in (
    (["--json"], None),
    ([], {"LINUX_CLEANER_JSON": "1"}),
):
    res = run_doc(mode_args, extra)
    assert res.returncode == 0, (res.returncode, res.stdout, res.stderr)
    assert res.stderr == "", res.stderr
    d = json.loads(res.stdout)
    assert d["ready"] is True and d["exit_code"] == 0, d
    assert d["config"] == {
        "path": f"{xdg_cfg}/linux-cleaner/cleaner.conf",
        "source": "XDG",
        "status": "ok",
        "error": None,
    }, d["config"]
    assert d["gnu_userland"]["ok"] is True, d["gnu_userland"]
    for tool in ("pgrep", "flock", "git", "notify_send", "timeout"):
        assert d["tools"][tool]["available"] is True and d["tools"][tool]["path"], (tool, d["tools"][tool])
    assert d["sudo_non_interactive"]["available"] is True, d["sudo_non_interactive"]
    assert d["timers"] == {"clean": "disabled", "retention": "disabled", "monitor": "enabled"}, d["timers"]
    assert d["last_cleanup"]["status"] == "none_recorded" and d["last_cleanup"]["saved"] is None, d["last_cleanup"]
    assert d["last_cleanup"]["budget_stopped"] is False and d["last_cleanup"]["fail_fast_stopped"] is False, d["last_cleanup"]
    assert d["daily_timer_plan"] is None, d["daily_timer_plan"]
    assert d["quarantine_retention"] == {"warn": False, "env_file": None}, d["quarantine_retention"]
    assert d["monitor_env"]["status"] == "absent" and d["monitor_env"]["present"] is False, d["monitor_env"]
    assert d["quarantine"]["status"] == "ok" and d["quarantine"]["session_count"] == 2 and d["quarantine"]["held_count"] == 0, d["quarantine"]
    q_du = int(subprocess.check_output(["du", "-sb", "--", str(home_p / ".cache/linux-cleaner/quarantine")]).split()[0])
    assert d["quarantine"]["total_bytes"] == q_du, (d["quarantine"], q_du)
    assert d["warnings"] == [], d["warnings"]
    assert not (home_p / ".cache/linux-cleaner/cleaner.lock").exists()
    assert not state_p.exists()

# The same XDG file can also be selected explicitly with either path spelling.
xdg_path = f"{xdg_cfg}/linux-cleaner/cleaner.conf"
for path in (xdg_path, os.path.relpath(xdg_path)):
    res = run_doc(["--json"], {"LINUX_CLEANER_CONFIG": path})
    assert res.returncode == 0 and res.stderr == "", res
    config = json.loads(res.stdout)["config"]
    assert config["path"] == path and config["source"] == "explicit", config

# 2. Warnings: enabled clean timer, bad env values, retention unbounded, conflicting monitor.env, stale failed report, symlinked quarantine.
doc_env_dir = home_p / ".config/linux-cleaner"
doc_env_dir.mkdir(parents=True, exist_ok=True)
env_file = doc_env_dir / "env"
env_file.write_text(
    "LINUX_CLEANER_RISK=bogus\n"
    "LINUX_CLEANER_TRASH=1\n"
    "LINUX_CLEANER_CONFIG=missing-rel.conf\n",
    encoding="utf-8",
)
mon_file = doc_env_dir / "monitor.env"
mon_file.write_text("LINUX_CLEANER_ONLY_PATH=/tmp\nLINUX_CLEANER_TRASH_KEEP_DAYS=7\n", encoding="utf-8")

(test_env_p / "bin/systemctl").write_text(
    "#!/usr/bin/env bash\n"
    "if [[ \"${1:-}\" == \"--user\" && \"${2:-}\" == \"is-enabled\" ]]; then\n"
    "  case \"${3:-}\" in\n"
    '    linux-cleaner-clean.timer) echo "${MOCK_CLEAN_TIMER_STATE:-enabled}"; exit 0 ;;\n'
    "    linux-cleaner-retention.timer) echo disabled; exit 1 ;;\n"
    "    linux-cleaner-monitor.timer) echo disabled; exit 1 ;;\n"
    "  esac\n"
    "fi\n"
    "exit 1\n",
    encoding="utf-8",
)
os.chmod(test_env_p / "bin/systemctl", 0o755)

report_dir = state_p / "linux-cleaner"
report_dir.mkdir(parents=True, exist_ok=True)
report_file = report_dir / "last-report.txt"
report_file.write_text(
    "Saved: 2026-01-01T00:00:00\n"
    "Result: cleaned=0 skipped=0 failed=2 elapsed=1s\n"
    "Interrupted: TERM before all targets finished\n"
    "Retention failed: true\n",
    encoding="utf-8",
)
old_ts = 1577836800
os.utime(report_file, (old_ts, old_ts))

q_dir = home_p / ".cache/linux-cleaner/quarantine"
q_real = test_env_p / "doctor_json_q_target"
q_real.mkdir(parents=True, exist_ok=True)
shutil.rmtree(q_dir)
q_dir.symlink_to(q_real)

res_warn = run_doc(["--json"])
assert res_warn.returncode == 0, (res_warn.returncode, res_warn.stdout, res_warn.stderr)
dw = json.loads(res_warn.stdout)
assert dw["ready"] is True and dw["exit_code"] == 0, dw
assert dw["last_cleanup"]["status"] == "warn"
assert dw["last_cleanup"]["interrupted"] is True
assert dw["last_cleanup"]["budget_stopped"] is False
assert dw["last_cleanup"]["fail_fast_stopped"] is False
assert dw["last_cleanup"]["retention_failed"] is True
assert dw["last_cleanup"]["stale"] is True
assert dw["daily_timer_plan"]["status"] == "warn"
assert set(dw["daily_timer_plan"]["problems"]) == {
    "invalid risk",
    "config not readable",
}, dw["daily_timer_plan"]
assert dw["quarantine_retention"] == {"warn": True, "env_file": str(env_file)}, dw["quarantine_retention"]
assert dw["monitor_env"]["status"] == "conflict", dw["monitor_env"]
assert dw["quarantine"]["status"] == "symlinked" and dw["quarantine"]["session_count"] is None and dw["quarantine"]["held_count"] is None, dw["quarantine"]
assert "total_bytes" in dw["quarantine"] and dw["quarantine"]["total_bytes"] is None, dw["quarantine"]
assert len(dw["warnings"]) == 5, dw["warnings"]

# Runtime enablement preserves the raw state and runs the same profile and report checks.
runtime = run_doc(["--json"], {"MOCK_CLEAN_TIMER_STATE": "enabled-runtime"})
assert runtime.returncode == 0, runtime
dr = json.loads(runtime.stdout)
assert dr["timers"]["clean"] == "enabled-runtime", dr["timers"]
for key in ("daily_timer_plan", "quarantine_retention", "last_cleanup", "warnings"):
    assert dr[key] == dw[key], (key, dr[key], dw[key])

# Check only-path + invalid keep-days warnings when LINUX_CLEANER_TRASH_KEEP_DAYS is set.
env_file.write_text(
    "LINUX_CLEANER_ONLY_PATH=/tmp\n"
    "LINUX_CLEANER_TRASH_KEEP_DAYS=abc\n",
    encoding="utf-8",
)
res_kd = run_doc(["--json"])
assert res_kd.returncode == 0, (res_kd.returncode, res_kd.stdout, res_kd.stderr)
dkd = json.loads(res_kd.stdout)
assert set(dkd["daily_timer_plan"]["problems"]) == {
    "only-path with keep-days",
    "invalid keep-days",
}, dkd["daily_timer_plan"]

# Restore normal quarantine and clean env for exit-1 tests
q_dir.unlink()
env_file.unlink()
mon_file.unlink()

# 2b. last_cleanup budget_stopped and fail_fast_stopped booleans match show_last_report parsing.
report_file.write_text(
    "Saved: 2026-01-01T00:00:00\n"
    "Result: cleaned=1 skipped=1 failed=0 elapsed=2s\n"
    "Stopped early: --max-duration 2s reached; 1 targets not attempted\n"
    "Budget stopped: true\n",
    encoding="utf-8",
)
res_budget = run_doc(["--json"])
assert res_budget.returncode == 0, (res_budget.returncode, res_budget.stdout, res_budget.stderr)
dbudget = json.loads(res_budget.stdout)
assert dbudget["last_cleanup"]["status"] == "ok", dbudget["last_cleanup"]
assert dbudget["last_cleanup"]["budget_stopped"] is True, dbudget["last_cleanup"]
assert dbudget["last_cleanup"]["fail_fast_stopped"] is False, dbudget["last_cleanup"]
assert dbudget["last_cleanup"]["free_goal_stopped"] is False, dbudget["last_cleanup"]

# The --doctor and --report key lists in docs/cli-reference.md name the emitted keys, in order.
cli_ref = pathlib.Path(cli_ref_md).read_text(encoding="utf-8").splitlines()
def doc_keys(bullet, start, end):
    line = next(l for l in cli_ref if l.startswith(f"- **`{bullet}`**"))
    assert start in line, (bullet, start)
    return re.findall(r"`([^`]+)`", line.split(start, 1)[1].split(end, 1)[0])
def key_drift(label, doc, emitted):
    missing = [k for k in emitted if k not in doc]
    extra = [k for k in doc if k not in emitted]
    return f"docs/cli-reference.md {label}: missing {missing}, extra {extra}, documented {doc}, emitted {emitted}"
doc_last = doc_keys("--doctor", "In JSON, `last_cleanup` exposes ", " (")
emit_last = list(dbudget["last_cleanup"])
assert doc_last == emit_last, key_drift("--doctor last_cleanup", doc_last, emit_last)
doc_hist = doc_keys("--doctor", "In JSON, `run_history` exposes ", " (")
emit_hist = list(dbudget["run_history"])
assert doc_hist == emit_hist == ["status", "runs", "last_success"], key_drift("--doctor run_history", doc_hist, emit_hist)
res_rep = subprocess.run(["bash", cleaner, "--report", "--json"], env=dict(base_env), capture_output=True, text=True, timeout=20)
assert res_rep.returncode == 0, (res_rep.returncode, res_rep.stdout, res_rep.stderr)
emit_rep = [k for k in json.loads(res_rep.stdout) if k not in ("target_result", "incomplete_discovery")]
doc_rep = doc_keys("--report", "instead of the plain text (", ")")
assert doc_rep == emit_rep, key_drift("--report --json", doc_rep, emit_rep)

report_file.write_text(
    "Saved: 2026-01-01T00:00:00\n"
    "Result: cleaned=0 skipped=0 failed=1 elapsed=1s\n"
    "Stopped early: --fail-fast after Target A; 2 targets not attempted\n",
    encoding="utf-8",
)
res_ff = run_doc(["--json"])
assert res_ff.returncode == 0, (res_ff.returncode, res_ff.stdout, res_ff.stderr)
dff = json.loads(res_ff.stdout)
assert dff["last_cleanup"]["status"] == "warn", dff["last_cleanup"]
assert dff["last_cleanup"]["budget_stopped"] is False, dff["last_cleanup"]
assert dff["last_cleanup"]["fail_fast_stopped"] is True, dff["last_cleanup"]
assert dff["last_cleanup"]["free_goal_stopped"] is False, dff["last_cleanup"]

report_file.write_text(
    "Saved: 2026-01-01T00:00:00\n"
    "Result: cleaned=1 skipped=1 failed=0 elapsed=2s\n"
    "Stopped early: --max-duration 2s reached; 1 targets not attempted\n"
    "Budget stopped: false\n",
    encoding="utf-8",
)
res_neither = run_doc(["--json"])
assert res_neither.returncode == 0, (res_neither.returncode, res_neither.stdout, res_neither.stderr)
dneither = json.loads(res_neither.stdout)
assert dneither["last_cleanup"]["status"] == "ok", dneither["last_cleanup"]
assert dneither["last_cleanup"]["budget_stopped"] is False, dneither["last_cleanup"]
assert dneither["last_cleanup"]["fail_fast_stopped"] is False, dneither["last_cleanup"]

# 3. Missing config and schema-invalid config exit 1 while emitting single valid JSON doc on stdout.
res_miss = run_doc(["--config", f"{test_env}/missing_doc.conf", "--json"])
assert res_miss.returncode == 1, (res_miss.returncode, res_miss.stdout, res_miss.stderr)
assert res_miss.stderr == "", res_miss.stderr
dm = json.loads(res_miss.stdout)
assert dm["ready"] is False and dm["exit_code"] == 1
assert dm["config"]["status"] == "not_found" and dm["config"]["error"] == "not found"

bad_cfg = test_env_p / "doctor_json_bad.conf"
bad_cfg.write_text('safe|Bad "Name"|/tmp/x|desc|0||action:bogus\n', encoding="utf-8")
res_bad = run_doc(["--config", str(bad_cfg), "--json"])
assert res_bad.returncode == 1, (res_bad.returncode, res_bad.stdout, res_bad.stderr)
assert res_bad.stderr == "", res_bad.stderr
db = json.loads(res_bad.stdout)
assert db["ready"] is False and db["exit_code"] == 1
assert db["config"]["status"] == "invalid" and "Unknown action" in db["config"]["error"], db["config"]

# 4. Failing GNU probe exits 1 and marks gnu_userland.ok false in JSON.
bad_stat = test_env_p / "bin/stat"
bad_stat.write_text("#!/usr/bin/env bash\nexit 1\n", encoding="utf-8")
os.chmod(bad_stat, 0o755)
try:
    res_gnu = run_doc(["--json"])
finally:
    bad_stat.unlink()
assert res_gnu.returncode == 1, (res_gnu.returncode, res_gnu.stdout, res_gnu.stderr)
dg = json.loads(res_gnu.stdout)
assert dg["ready"] is False and dg["exit_code"] == 1 and dg["gnu_userland"]["ok"] is False, dg
DOC_JSON_PY
then
  echo -e "${RED}FAIL: --doctor --json failed schema or readiness assertions.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --doctor --json emits structured readiness, warning, and failure JSON while remaining read-only.${NC}"

# A discovery miss names every searched location and points at --doctor; the
# /etc candidate is redirected in a copy so the host's own install cannot hide the miss.
echo -e "\n${BOLD}Test Case: Config Not Found Lists Searched Locations${NC}"
nc_dir="$TEST_ENV_DIR/no_config_checkout"
mkdir -p "$nc_dir/xdg"
sed 's|"/etc/linux-cleaner/cleaner.conf"|"'"$nc_dir"'/etc/cleaner.conf"|' "$CLEANER_SH" > "$nc_dir/cleaner.sh"
nc_ec=0
XDG_CONFIG_HOME="$nc_dir/xdg" HOME="$MOCK_HOME" bash "$nc_dir/cleaner.sh" < /dev/null > "$nc_dir/miss.log" 2>&1 || nc_ec=$?
if [[ "$nc_ec" -ne 1 ]] \
   || ! grep -qxF "  searched: $nc_dir/xdg/linux-cleaner/cleaner.conf" "$nc_dir/miss.log" \
   || ! grep -qxF "  searched: $nc_dir/etc/cleaner.conf" "$nc_dir/miss.log" \
   || ! grep -qxF "  searched: $nc_dir/cleaner.conf" "$nc_dir/miss.log" \
   || ! grep -qxF "Run 'cleaner --doctor' to check the environment." "$nc_dir/miss.log"; then
  echo -e "${RED}FAIL: a config discovery miss did not list the searched locations and the --doctor hint (ec=$nc_ec).${NC}"
  cat "$nc_dir/miss.log" 2>/dev/null || true
  exit 1
fi
nc_ec=0
HOME="$MOCK_HOME" bash "$nc_dir/cleaner.sh" -c "$nc_dir/missing.conf" < /dev/null > "$nc_dir/explicit.log" 2>&1 || nc_ec=$?
if [[ "$nc_ec" -ne 1 ]] || ! grep -qF "Configuration file not found at '$nc_dir/missing.conf'" "$nc_dir/explicit.log" \
   || grep -q "searched:\|--doctor" "$nc_dir/explicit.log"; then
  echo -e "${RED}FAIL: an explicit missing config path changed its error (ec=$nc_ec).${NC}"
  cat "$nc_dir/explicit.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: a config discovery miss lists every searched location and the --doctor hint; an explicit path does not.${NC}"

# A file or build tree can be rewritten after analysis and before deletion.
# The pre-delete process check is the seam: its second pgrep touches the
# target, which must then be skipped instead of removed. A still-old control
# is cleaned. Removing the freshness re-check deletes the touched path.
echo -e "\n${BOLD}Test Case: Freshness Recheck Before Whole-Target Cleanup${NC}"
freshness_recheck_case() {
  local kind="$1" mode="$2"
  local fresh control conf log control_bytes skip_line
  setup_mock_env
  conf="$TEST_ENV_DIR/freshness.conf"
  log="freshness_${kind}_${mode}.log"
  rm -f "$TEST_ENV_DIR/freshness_pgrep_count"
  if [[ "$kind" == "file" ]]; then
    fresh="$MOCK_HOME/stale_file.txt"
    control="$MOCK_HOME/still_old.txt"
    printf 'stale\n' > "$fresh"
    printf 'old\n' > "$control"
    touch -d '40 days ago' "$fresh" "$control"
    printf '%s\n' "$fresh" > "$TEST_ENV_DIR/freshness_touch_path"
    cat > "$conf" <<'EOF'
safe|Stale File|$HOME/stale_file.txt|single file past min age|14|fresh_probe|
safe|Still Old|$HOME/still_old.txt|control file past min age|14||
EOF
    skip_line="[SKIP] Stale File: skipped: no longer older than 14 days."
  else
    fresh="$MOCK_HOME/proj/stale/build"
    control="$MOCK_HOME/proj/idle/build"
    mkdir -p "$fresh/CMakeFiles" "$control/CMakeFiles"
    printf 'CMAKE_CACHE_MAJOR_VERSION:INTERNAL=3\n' > "$fresh/CMakeCache.txt"
    printf 'stale-obj\n' > "$fresh/CMakeFiles/old.o"
    printf 'CMAKE_CACHE_MAJOR_VERSION:INTERNAL=3\n' > "$control/CMakeCache.txt"
    printf 'idle-obj\n' > "$control/CMakeFiles/old.o"
    touch -d '40 days ago' "$fresh/CMakeCache.txt" "$fresh/CMakeFiles/old.o" \
      "$fresh/CMakeFiles" "$fresh" \
      "$control/CMakeCache.txt" "$control/CMakeFiles/old.o" \
      "$control/CMakeFiles" "$control"
    printf '%s\n' "$fresh/CMakeFiles/old.o" > "$TEST_ENV_DIR/freshness_touch_path"
    cat > "$conf" <<'EOF'
safe|Stale Build|$HOME/proj/stale/build|idle cxx build|14|fresh_probe|filter:cxx_build
safe|Still Idle|$HOME/proj/idle/build|control idle cxx build|14||filter:cxx_build
EOF
    skip_line="[SKIP] Stale Build: skipped: active within 14 days."
  fi
  cat > "$TEST_ENV_DIR/bin/pgrep" <<'EOF'
#!/usr/bin/env bash
count_file="${TEST_ENV_DIR}/freshness_pgrep_count"
n=0
[[ -f "$count_file" ]] && n=$(cat "$count_file")
n=$((n + 1))
printf '%s\n' "$n" > "$count_file"
if [[ "$n" -eq 2 ]]; then
  touch -- "$(cat "${TEST_ENV_DIR}/freshness_touch_path")"
fi
exit 1
EOF
  chmod +x "$TEST_ENV_DIR/bin/pgrep"
  control_bytes=$(du -sb "$control" | awk '{print $1}')
  local -a flags=(--config "$conf" --clean --force)
  [[ "$mode" == "trash" ]] && flags+=(--trash)
  if ! run_test_case "Freshness $kind $mode" 0 "$log" "${flags[@]}"; then
    return 1
  fi
  local survived=false accounted="Accounted bytes: quarantined=0 permanent=${control_bytes}"
  if [[ "$kind" == "file" ]]; then
    [[ -f "$fresh" ]] && grep -qxF 'stale' "$fresh" && survived=true
  else
    [[ -f "$fresh/CMakeFiles/old.o" ]] && grep -qxF 'stale-obj' "$fresh/CMakeFiles/old.o" && survived=true
  fi
  [[ "$mode" == "trash" ]] && accounted="Accounted bytes: quarantined=${control_bytes} permanent=0"
  if [[ "$survived" != true ]] \
     || [[ -e "$control" ]] \
     || ! grep -qF "$skip_line" "$TEST_ENV_DIR/$log" \
     || ! grep -q '^Result: cleaned=1 skipped=1 failed=0 elapsed=' "$TEST_ENV_DIR/$log" \
     || ! grep -qF "$accounted" "$TEST_ENV_DIR/$log" \
     || [[ "$(cat "$TEST_ENV_DIR/freshness_pgrep_count")" != "2" ]]; then
    echo -e "${RED}FAIL: freshness re-check ($kind, $mode) did not skip the rewritten target and clean only the still-old control.${NC}"
    cat "$TEST_ENV_DIR/$log" 2>/dev/null || true
    return 1
  fi
  return 0
}
for freshness_kind in file build; do
  for freshness_mode in clean trash; do
    freshness_recheck_case "$freshness_kind" "$freshness_mode" || exit 1
  done
done
echo -e "${GREEN}PASS: a single file or cxx_build tree rewritten after analysis is skipped for --clean and --trash; a still-old control is cleaned.${NC}"

# Structurally malformed quarantine.meta records (rules a-d) are refused before
# path probes or sudo in both --restore --dry-run and real --restore, while a
# valid sibling record still previews and restores normally.
echo -e "\n${BOLD}Test Case: Refuse Structurally Malformed Quarantine Metadata Records${NC}"
setup_mock_env
mal_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-05-05_00-00-00"
mkdir -p "$MOCK_HOME/.cache/linux-cleaner/quarantine/bad_rel" \
  "$mal_session/1_bad_orig" "$mal_session/2_bad_sudo" "$mal_session/3_bad_uid" "$mal_session/4_valid"
printf 'escape-rel\n' > "$MOCK_HOME/.cache/linux-cleaner/quarantine/bad_rel/f"
printf 'bad-orig\n' > "$mal_session/1_bad_orig/f"
printf 'bad-sudo\n' > "$mal_session/2_bad_sudo/f"
printf 'bad-uid\n' > "$mal_session/3_bad_uid/f"
printf 'valid-sibling\n' > "$mal_session/4_valid/f"
cat > "$mal_session/quarantine.meta" <<EOF
full|../bad_rel|$MOCK_HOME/.cache/dest_bad_rel|true|0|0
full|1_bad_orig|relative/bad_orig|true|0|0
full|2_bad_sudo|$MOCK_HOME/.cache/dest_bad_sudo|yes|0|0
full|3_bad_uid|$MOCK_HOME/.cache/dest_bad_uid|true|root|0
full|4_valid|$MOCK_HOME/.cache/dest_valid|false|$(id -u)|$(id -g)
EOF
cp "$mal_session/quarantine.meta" "$TEST_ENV_DIR/mal_meta.before"
cat > "$TEST_ENV_DIR/bin/sudo" <<'MAL_SUDO'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$TEST_ENV_DIR/mal_sudo.calls"
exit 1
MAL_SUDO
chmod +x "$TEST_ENV_DIR/bin/sudo"
mal_ops_log="$MOCK_HOME/.cache/linux-cleaner/operations.log"
rm -f "$mal_ops_log" "$TEST_ENV_DIR/mal_sudo.calls"

if ! run_test_case "Restore Preview Malformed Records" 0 "mal_preview.log" \
       --restore 2020-05-05_00-00-00 --dry-run --log \
   || ! grep -Fxq "invalid record  $MOCK_HOME/.cache/dest_bad_rel" "$TEST_ENV_DIR/mal_preview.log" \
   || ! grep -Fxq "invalid record  relative/bad_orig" "$TEST_ENV_DIR/mal_preview.log" \
   || ! grep -Fxq "invalid record  $MOCK_HOME/.cache/dest_bad_sudo" "$TEST_ENV_DIR/mal_preview.log" \
   || ! grep -Fxq "invalid record  $MOCK_HOME/.cache/dest_bad_uid" "$TEST_ENV_DIR/mal_preview.log" \
   || ! grep -Fxq "would restore  $MOCK_HOME/.cache/dest_valid" "$TEST_ENV_DIR/mal_preview.log" \
   || ! grep -Fxq "Dry-run: nothing restored." "$TEST_ENV_DIR/mal_preview.log" \
   || [[ -e "$TEST_ENV_DIR/mal_sudo.calls" ]] \
   || [[ -e "$mal_ops_log" ]] \
   || [[ -e "$MOCK_HOME/.cache/dest_valid" ]] \
   || [[ ! -f "$mal_session/4_valid/f" ]] \
   || ! cmp -s "$mal_session/quarantine.meta" "$TEST_ENV_DIR/mal_meta.before"; then
  echo -e "${RED}FAIL: --restore --dry-run did not preview malformed records as 'invalid record' without side effects.${NC}"
  cat "$TEST_ENV_DIR/mal_preview.log" 2>/dev/null || true
  exit 1
fi

if ! run_test_case "Restore Real Malformed Records" 1 "mal_restore.log" \
       --restore 2020-05-05_00-00-00 --log \
   || [[ -e "$TEST_ENV_DIR/mal_sudo.calls" ]] \
   || ! grep -qxF "valid-sibling" "$MOCK_HOME/.cache/dest_valid/f" \
   || [[ -e "$mal_session/4_valid" ]] \
   || [[ ! -f "$MOCK_HOME/.cache/linux-cleaner/quarantine/bad_rel/f" ]] \
   || [[ ! -f "$mal_session/1_bad_orig/f" ]] \
   || [[ ! -f "$mal_session/2_bad_sudo/f" ]] \
   || [[ ! -f "$mal_session/3_bad_uid/f" ]] \
   || [[ -e "$MOCK_HOME/.cache/dest_bad_rel" ]] \
   || [[ -e "$MOCK_HOME/.cache/dest_bad_sudo" ]] \
   || [[ -e "$MOCK_HOME/.cache/dest_bad_uid" ]] \
   || grep -q '4_valid' "$mal_session/quarantine.meta" \
   || ! grep -Fxq "full|../bad_rel|$MOCK_HOME/.cache/dest_bad_rel|true|0|0" "$mal_session/quarantine.meta" \
   || ! grep -Fxq "full|1_bad_orig|relative/bad_orig|true|0|0" "$mal_session/quarantine.meta" \
   || ! grep -Fxq "full|2_bad_sudo|$MOCK_HOME/.cache/dest_bad_sudo|yes|0|0" "$mal_session/quarantine.meta" \
   || ! grep -Fxq "full|3_bad_uid|$MOCK_HOME/.cache/dest_bad_uid|true|root|0" "$mal_session/quarantine.meta" \
   || ! grep -qF "Refusing malformed quarantine.meta record for '$MOCK_HOME/.cache/dest_bad_rel' (invalid relative path '../bad_rel')" "$TEST_ENV_DIR/mal_restore.log" \
   || ! grep -qF "Refusing malformed quarantine.meta record for 'relative/bad_orig' (invalid original path 'relative/bad_orig')" "$TEST_ENV_DIR/mal_restore.log" \
   || ! grep -qF "Refusing malformed quarantine.meta record for '$MOCK_HOME/.cache/dest_bad_sudo' (invalid use_sudo 'yes'" "$TEST_ENV_DIR/mal_restore.log" \
   || ! grep -qF "Refusing malformed quarantine.meta record for '$MOCK_HOME/.cache/dest_bad_uid' (invalid uid/gid 'root:0'" "$TEST_ENV_DIR/mal_restore.log" \
   || ! grep -q "mode=restore session='2020-05-05_00-00-00' path='$MOCK_HOME/.cache/dest_bad_rel' outcome=failed" "$mal_ops_log" \
   || ! grep -q "mode=restore session='2020-05-05_00-00-00' path='relative/bad_orig' outcome=failed" "$mal_ops_log" \
   || ! grep -q "mode=restore session='2020-05-05_00-00-00' path='$MOCK_HOME/.cache/dest_bad_sudo' outcome=failed" "$mal_ops_log" \
   || ! grep -q "mode=restore session='2020-05-05_00-00-00' path='$MOCK_HOME/.cache/dest_bad_uid' outcome=failed" "$mal_ops_log" \
   || ! grep -q "mode=restore session='2020-05-05_00-00-00' path='$MOCK_HOME/.cache/dest_valid' outcome=success" "$mal_ops_log"; then
  echo -e "${RED}FAIL: real restore did not refuse malformed records (a)-(d), log failed outcomes, keep their payload/meta, and restore the valid sibling.${NC}"
  cat "$TEST_ENV_DIR/mal_restore.log" "$mal_session/quarantine.meta" "$mal_ops_log" 2>/dev/null || true
  exit 1
fi

# Additional component shapes for rules (a), (b), and (d) (empty/leading-slash/dotdot
# rel_path, dotdot original_path, and non-ASCII/non-numeric gid).
setup_mock_env
mal2_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-05-06_00-00-00"
mkdir -p "$mal2_session/ok_rel"
printf 'stay\n' > "$mal2_session/ok_rel/f"
cat > "$mal2_session/quarantine.meta" <<EOF
full||$MOCK_HOME/.cache/empty_rel|false|0|0
full|/abs_rel|$MOCK_HOME/.cache/abs_rel|false|0|0
full|..|$MOCK_HOME/.cache/dotdot_rel|false|0|0
full|sub/..|$MOCK_HOME/.cache/end_dotdot_rel|false|0|0
full|sub/../leaf|$MOCK_HOME/.cache/mid_dotdot_rel|false|0|0
full|ok_rel|$MOCK_HOME/.cache/../escape_orig|false|0|0
full|ok_rel|$MOCK_HOME/.cache/end_dotdot_orig/..|false|0|0
full|ok_rel|$MOCK_HOME/.cache/bad_gid|false|0|١
EOF
if ! run_test_case "Restore Preview Additional Malformed Variants" 0 "mal2_preview.log" \
       --restore 2020-05-06_00-00-00 --dry-run \
   || [[ "$(grep -c '^invalid record  ' "$TEST_ENV_DIR/mal2_preview.log")" -ne 8 ]] \
   || ! run_test_case "Restore Real Additional Malformed Variants" 1 "mal2_restore.log" \
       --restore 2020-05-06_00-00-00 --log \
   || [[ ! -f "$mal2_session/ok_rel/f" ]] \
   || [[ "$(grep -c '^full|' "$mal2_session/quarantine.meta")" -ne 8 ]]; then
  echo -e "${RED}FAIL: additional malformed quarantine.meta variants were not all refused.${NC}"
  cat "$TEST_ENV_DIR/mal2_preview.log" "$TEST_ENV_DIR/mal2_restore.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: restore and restore preview refuse structurally malformed quarantine.meta records across rules (a)-(d) while restoring valid siblings.${NC}"

# Surplus '|' separators on completed records (legacy pipe-containing paths or a
# trailing pipe creating an empty 7th field) and malformed pending-* rows must be
# rejected before path probes across preview, audit, and restore, while valid
# 4-/5-/6-field completed records and valid pending-* rows still work.
echo -e "\n${BOLD}Test Case: Restore Rejects Surplus Legacy Fields${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$TEST_ENV_DIR" "$MOCK_HOME" <<'SURPLUS_PY'
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

cleaner, work, home = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3])
q_base = home / ".cache/linux-cleaner/quarantine"
cache = home / ".cache"
cache.mkdir(parents=True, exist_ok=True)
cfg = work / "test_cleaner.conf"
uid, gid = os.getuid(), os.getgid()

real_stat = shutil.which("stat")
assert real_stat, "stat binary not found"

sudo_log = work / "surplus_sudo.calls"
stat_log = work / "surplus_stat.calls"
sudo_stub = work / "bin/sudo"
sudo_stub.write_text(
    "#!/usr/bin/env bash\n"
    f'printf "%s\\n" "$*" >> "{sudo_log}"\n'
    "exit 1\n",
    encoding="utf-8",
)
sudo_stub.chmod(0o755)
stat_stub = work / "bin/stat"
stat_stub.write_text(
    "#!/usr/bin/env bash\n"
    'for arg in "$@"; do\n'
    '  case "$arg" in\n'
    f'    *trunc_*|*trail_*|*pend_bad_*) printf "%s\\n" "$*" >> "{stat_log}"; break ;;\n'
    "  esac\n"
    "done\n"
    f'exec "{real_stat}" "$@"\n',
    encoding="utf-8",
)
stat_stub.chmod(0o755)

base_env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
base_env.update(
    HOME=str(home),
    XDG_STATE_HOME=str(work / "xdg-state"),
    PATH=f"{work}/bin:{base_env.get('PATH', '')}",
    NO_COLOR="1",
)

def run(*args, rc=0):
    p = subprocess.run(
        ["bash", cleaner, *args],
        env=base_env,
        input="",
        capture_output=True,
        text=True,
        timeout=30,
    )
    assert p.returncode == rc, (args, p.returncode, p.stdout, p.stderr)
    return p

def file_id(path):
    return subprocess.check_output(
        [real_stat, "-c", "%d:%i:%.9W", "--", str(path)],
        env=base_env | {"LC_ALL": "C"},
        text=True,
    ).strip()

def leaf_id(root):
    p = subprocess.run(
        [
            "bash", "-c",
            'root=$1; cd -- "$root" || exit 1; '
            f'find -P . -xdev -mindepth 1 ! -type d -exec env LC_ALL=C "{real_stat}" '
            '--printf="%d:%i:%.9W:%f:%s:%.9Y:%n\\0" -- {} + '
            "| LC_ALL=C sort -z | sha256sum",
            "_", str(root),
        ],
        env=base_env,
        capture_output=True,
        text=True,
        check=True,
    )
    return p.stdout.split()[0]

# 1. Completed records with pipe-containing legacy paths or trailing-pipe 7th fields.
s_comp = q_base / "2020-05-07_00-00-00"
for rel in ("0_pipe_priv", "1_pipe_user", "3_trail_full", "4_trail_empty", "5_trail_aged"):
    (s_comp / rel).mkdir(parents=True)
    (s_comp / rel / "f").write_text(f"{rel}\n", encoding="utf-8")
(s_comp / "6_trail_restored").mkdir(parents=True)
trunc_existing = cache / "trunc_existing"
trunc_existing.write_text("do-not-touch\n", encoding="utf-8")

comp_dests = [
    cache / "trunc_priv",
    cache / "trunc_user",
    trunc_existing,
    cache / "trail_full",
    cache / "trail_empty",
    cache / "trail_aged",
    cache / "trail_restored",
]
comp_meta = "\n".join([
    f"full|0_pipe_priv|{cache}/trunc_priv|true|0|0|false|{uid}|{gid}",
    f"full|1_pipe_user|{cache}/trunc_user|false|{uid}|{gid}|false|{uid}|{gid}",
    f"full|2_pipe_absent|{trunc_existing}|false|{uid}|{gid}|extra",
    f"full|3_trail_full|{cache}/trail_full|false|{uid}|{gid}|",
    f"full|4_trail_empty|{cache}/trail_empty|false|||",
    f"aged|5_trail_aged|{cache}/trail_aged|false|{uid}|{gid}|",
    f"aged-restored|6_trail_restored|{cache}/trail_restored|false|{uid}|{gid}|",
]) + "\n"
(s_comp / "quarantine.meta").write_text(comp_meta, encoding="utf-8")

prev_json = json.loads(run("--restore", s_comp.name, "--dry-run", "--json").stdout)
assert prev_json["healthy"] is False and prev_json["problem_record_count"] == 7, prev_json
assert prev_json["counts"]["invalid_record"] == 7, prev_json["counts"]
assert all(r["status"] == "invalid_record" for r in prev_json["records"]), prev_json["records"]

prev_text = run("--restore", s_comp.name, "--dry-run").stdout
for dest in comp_dests:
    assert f"invalid record  {dest}\n" in prev_text, (dest, prev_text)
assert "Dry-run: nothing restored." in prev_text, prev_text

listed = json.loads(run("--list-sessions", "--json").stdout)
assert listed["corrupted_count"] == 1, listed
assert listed["sessions"][0]["problem_record_count"] == 7 and listed["sessions"][0]["healthy"] is False, listed

ops_log = home / ".cache/linux-cleaner/operations.log"
ops_log.unlink(missing_ok=True)
rest = run("--restore", s_comp.name, "--backup-conflicts", "--log", rc=1)
assert rest.stderr.count("surplus fields") == 7, rest.stderr
assert (s_comp / "quarantine.meta").read_text(encoding="utf-8") == comp_meta
for rel in ("0_pipe_priv", "1_pipe_user", "3_trail_full", "4_trail_empty", "5_trail_aged"):
    assert (s_comp / rel / "f").read_text(encoding="utf-8") == f"{rel}\n"
assert (s_comp / "6_trail_restored").is_dir()
for dest in comp_dests:
    if dest != trunc_existing:
        assert not dest.exists() and not dest.is_symlink(), dest
assert trunc_existing.read_text(encoding="utf-8") == "do-not-touch\n"
assert not list(cache.glob("trunc_existing.pre-restore-*"))
assert ops_log.read_text(encoding="utf-8").count("outcome=failed") == 7
assert not sudo_log.exists(), sudo_log.read_text(encoding="utf-8")
assert not stat_log.exists(), stat_log.read_text(encoding="utf-8")

doc = json.loads(run("--doctor", "--strict", "--json", "--config", str(cfg), rc=1).stdout)
assert doc["quarantine"]["corrupted_count"] == 1, doc["quarantine"]
assert not stat_log.exists(), stat_log.read_text(encoding="utf-8")
sudo_log.unlink(missing_ok=True)
shutil.rmtree(s_comp)
trunc_existing.unlink()

# 2. Pending rows with >7 separators or a 7-separator row whose 8th field is not exact "manual".
s_pend_bad = q_base / "2020-05-08_00-00-00"
for rel in ("0_pend_trail", "1_pend_bad8", "2_pend_ws8", "3_pend_8sep", "4_pend_aged_pipe"):
    (s_pend_bad / rel).mkdir(parents=True)
    (s_pend_bad / rel / "f").write_text(f"{rel}\n", encoding="utf-8")
pend_bad_meta = "\n".join([
    f"pending-full|0_pend_trail|{cache}/pend_bad_trail|false|{uid}|{gid}|1:2:3|",
    f"pending-full|1_pend_bad8|{cache}/pend_bad_other|false|{uid}|{gid}|1:2:3|other",
    f"pending-full|2_pend_ws8|{cache}/pend_bad_ws|false|{uid}|{gid}|1:2:3|manual ",
    f"pending-full|3_pend_8sep|{cache}/pend_bad_8sep|false|{uid}|{gid}|1:2:3|manual|extra",
    f"pending-aged|4_pend_aged_pipe|{cache}/pend_bad_aged_trunc|true|0|0|false|{uid}|{gid}|1:2:3/abcd",
]) + "\n"
(s_pend_bad / "quarantine.meta").write_text(pend_bad_meta, encoding="utf-8")

pb_prev = json.loads(run("--restore", s_pend_bad.name, "--dry-run", "--json").stdout)
assert pb_prev["healthy"] is False and pb_prev["problem_record_count"] == 5, pb_prev
assert pb_prev["counts"]["invalid_record"] == 5, pb_prev["counts"]
assert all(r["status"] == "invalid_record" for r in pb_prev["records"]), pb_prev["records"]

pb_list = json.loads(run("--list-sessions", "--json").stdout)
assert pb_list["corrupted_count"] == 1 and pb_list["sessions"][0]["problem_record_count"] == 5, pb_list

pb_purge = run("--purge-sessions", s_pend_bad.name, "--dry-run", "--json", rc=1)
assert "incomplete" in pb_purge.stderr and pb_purge.stdout == "", pb_purge

pb_rest = run("--restore", s_pend_bad.name, "--backup-conflicts", rc=1)
assert pb_rest.stderr.count("surplus fields") == 5, pb_rest.stderr
assert (s_pend_bad / "quarantine.meta").read_text(encoding="utf-8") == pend_bad_meta
for name in ("pend_bad_trail", "pend_bad_other", "pend_bad_ws", "pend_bad_8sep", "pend_bad_aged_trunc"):
    assert not (cache / name).exists()
assert not sudo_log.exists(), sudo_log.read_text(encoding="utf-8")
assert not stat_log.exists(), stat_log.read_text(encoding="utf-8")
shutil.rmtree(s_pend_bad)

# 3. Valid 4-, 5-, and 6-field completed records still audit healthy and restore.
s_valid = q_base / "2020-05-09_00-00-00"
valid_files = {
    "0_four": ("valid_four", "four\n"),
    "1_five": ("valid_five", "five\n"),
    "2_six": ("valid_six", "six\n"),
    "3_six_empty": ("valid_six_empty", "six-empty\n"),
    "4_aged_four": ("valid_aged_four", "aged-four\n"),
}
for rel, (_, body) in valid_files.items():
    (s_valid / rel).mkdir(parents=True)
    (s_valid / rel / "f").write_text(body, encoding="utf-8")
(s_valid / "5_aged_restored").mkdir(parents=True)
(s_valid / "quarantine.meta").write_text("\n".join([
    f"full|0_four|{cache}/valid_four|false",
    f"full|1_five|{cache}/valid_five|false|{uid}",
    f"full|2_six|{cache}/valid_six|false|{uid}|{gid}",
    f"full|3_six_empty|{cache}/valid_six_empty|false||",
    f"aged|4_aged_four|{cache}/valid_aged_four|false",
    f"aged-restored|5_aged_restored|{cache}/valid_aged_restored|false|{uid}|{gid}",
]) + "\n", encoding="utf-8")

v_list = json.loads(run("--list-sessions", "--json").stdout)
assert v_list["corrupted_count"] == 0 and v_list["sessions"][0]["problem_record_count"] == 0 and v_list["sessions"][0]["healthy"] is True, v_list
v_prev = json.loads(run("--restore", s_valid.name, "--dry-run", "--json").stdout)
assert v_prev["healthy"] is True and v_prev["problem_record_count"] == 0, v_prev
assert v_prev["counts"]["invalid_record"] == 0 and v_prev["counts"]["would_restore"] == 5 and v_prev["counts"]["already_restored"] == 1, v_prev["counts"]
run("--restore", s_valid.name)
assert not s_valid.exists()
for _, (dest_name, body) in valid_files.items():
    assert (cache / dest_name / "f").read_text(encoding="utf-8") == body

# 4. Valid 6-separator pending-full / pending-aged rows restore, and a 7-separator
# pending row with exact "manual" 8th field remains structurally valid (conflict, not invalid_record).
s_pf = q_base / "2020-05-10_00-00-00"
s_pf.mkdir(parents=True)
pf_src = s_pf / "0_pfull"
pf_src.write_text("pfull\n", encoding="utf-8")
(s_pf / "quarantine.meta").write_text(
    f"pending-full|0_pfull|{cache}/valid_pfull|false|{uid}|{gid}|{file_id(pf_src)}\n",
    encoding="utf-8",
)
pf_list = json.loads(run("--list-sessions", "--json").stdout)
assert pf_list["corrupted_count"] == 0 and pf_list["sessions"][0]["healthy"] is True, pf_list
pf_prev = json.loads(run("--restore", s_pf.name, "--dry-run", "--json").stdout)
assert pf_prev["healthy"] is True and pf_prev["records"][0]["status"] == "would_restore", pf_prev
run("--restore", s_pf.name)
assert not s_pf.exists() and (cache / "valid_pfull").read_text(encoding="utf-8") == "pfull\n"

s_pa = q_base / "2020-05-11_00-00-00"
pa_dir = s_pa / "0_paged"
(pa_dir / "sub").mkdir(parents=True)
(pa_dir / "sub/leaf").write_text("paged\n", encoding="utf-8")
(s_pa / "quarantine.meta").write_text(
    f"pending-aged|0_paged|{cache}/valid_paged|false|{uid}|{gid}|{file_id(pa_dir)}/{leaf_id(pa_dir)}\n",
    encoding="utf-8",
)
pa_list = json.loads(run("--list-sessions", "--json").stdout)
assert pa_list["corrupted_count"] == 0 and pa_list["sessions"][0]["healthy"] is True, pa_list
pa_prev = json.loads(run("--restore", s_pa.name, "--dry-run", "--json").stdout)
assert pa_prev["healthy"] is True and pa_prev["records"][0]["status"] == "would_restore", pa_prev
run("--restore", s_pa.name)
assert not s_pa.exists() and (cache / "valid_paged/sub/leaf").read_text(encoding="utf-8") == "paged\n"

s_pm = q_base / "2020-05-12_00-00-00"
s_pm.mkdir(parents=True)
pm_src = s_pm / "0_pmanual"
pm_src.write_text("pmanual\n", encoding="utf-8")
pam_dir = s_pm / "1_pamanual"
pam_dir.mkdir(parents=True)
(pam_dir / "f").write_text("pamanual\n", encoding="utf-8")
(s_pm / "quarantine.meta").write_text("\n".join([
    f"pending-full|0_pmanual|{cache}/valid_pmanual|false|{uid}|{gid}|{file_id(pm_src)}|manual",
    f"pending-aged|1_pamanual|{cache}/valid_pamanual|false|{uid}|{gid}|{file_id(pam_dir)}/{leaf_id(pam_dir)}|manual",
]) + "\n", encoding="utf-8")
pm_prev = json.loads(run("--restore", s_pm.name, "--dry-run", "--json").stdout)
assert pm_prev["healthy"] is False and pm_prev["problem_record_count"] == 2, pm_prev
assert pm_prev["counts"]["invalid_record"] == 0 and pm_prev["counts"]["conflict"] == 2, pm_prev["counts"]
assert [r["status"] for r in pm_prev["records"]] == ["conflict", "conflict"], pm_prev["records"]
pm_purge = json.loads(run("--purge-sessions", s_pm.name, "--dry-run", "--json").stdout)
assert pm_purge["sessions"][0]["problem_record_count"] == 2 and pm_purge["sessions"][0]["healthy"] is False, pm_purge
pm_rest = run("--restore", s_pm.name, rc=1)
assert pm_rest.stderr.count("manual inspection") == 2 and "surplus fields" not in pm_rest.stderr, pm_rest.stderr
assert pm_src.read_text(encoding="utf-8") == "pmanual\n" and not (cache / "valid_pmanual").exists()
assert (pam_dir / "f").read_text(encoding="utf-8") == "pamanual\n" and not (cache / "valid_pamanual").exists()
SURPLUS_PY
then
  echo -e "${RED}FAIL: Restore Rejects Surplus Legacy Fields failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: surplus fields in completed and pending quarantine records are rejected before path probes while valid 4-/5-/6-field and pending rows still work.${NC}"

# A failed before-probe must not credit the later free-space reading as reclaimed bytes.
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/uv"
printf 'uv-entry\n' > "$MOCK_HOME/.cache/uv/entry.bin"
cat > "$TEST_ENV_DIR/bin/df" <<'MOCK_DF_PROBE'
#!/usr/bin/env bash
count_file="$TEST_ENV_DIR/df_probe_fail_count"
n=0
[[ -f "$count_file" ]] && n=$(cat "$count_file")
n=$((n + 1))
printf '%s\n' "$n" > "$count_file"
if [[ "$n" -eq 1 ]]; then
  exit 1
fi
printf 'Avail\n10000000\n'
MOCK_DF_PROBE
chmod +x "$TEST_ENV_DIR/bin/df"
cat > "$TEST_ENV_DIR/probe_fail.conf" <<'EOF'
safe|UV Cache|$HOME/.cache/uv|uv package manager cache (uv cache prune: unreachable entries only)|0|uv|action:uv_cache_prune
EOF
export MOCK_USER_ACTION_LOG="$TEST_ENV_DIR/probe_fail.calls"
: > "$MOCK_USER_ACTION_LOG"
probe_metrics="$TEST_ENV_DIR/probe_fail.prom"
probe_df_calls=0
if ! LINUX_CLEANER_METRICS_FILE="$probe_metrics" \
     run_test_case "Failed Free-Space Probe Credits Zero" 0 "probe_fail.log" \
       --config "$TEST_ENV_DIR/probe_fail.conf" --clean --force; then
  echo -e "${RED}FAIL: failed free-space probe run did not exit 0.${NC}"
  cat "$TEST_ENV_DIR/probe_fail.log" 2>/dev/null || true
  exit 1
fi
[[ -f "$TEST_ENV_DIR/df_probe_fail_count" ]] && probe_df_calls=$(cat "$TEST_ENV_DIR/df_probe_fail_count")
if [[ "$probe_df_calls" != 2 ]] \
   || ! grep -qx "uv cache prune --cache-dir $(realpath "$MOCK_HOME/.cache/uv")" "$MOCK_USER_ACTION_LOG" \
   || ! grep -q '^Result: cleaned=1 skipped=0 failed=0 ' "$TEST_ENV_DIR/probe_fail.log" \
   || ! grep -qx 'Reclaimed: quarantined=0 B permanent=0 B' "$TEST_ENV_DIR/probe_fail.log" \
   || ! grep -qx 'Accounted bytes: quarantined=0 permanent=0' "$TEST_ENV_DIR/probe_fail.log" \
   || ! grep -qF 'Total space permanently reclaimed: 0 B' "$TEST_ENV_DIR/probe_fail.log" \
   || grep -q '10000000' "$TEST_ENV_DIR/probe_fail.log" \
   || ! grep -qx 'Accounted bytes: quarantined=0 permanent=0' "$XDG_STATE_HOME/linux-cleaner/last-report.txt" \
   || grep -q '10000000' "$XDG_STATE_HOME/linux-cleaner/last-report.txt" \
   || ! grep -qx 'linux_cleaner_reclaimed_bytes{kind="quarantined"} 0' "$probe_metrics" \
   || ! grep -qx 'linux_cleaner_reclaimed_bytes{kind="permanent"} 0' "$probe_metrics" \
   || grep -q '10000000' "$probe_metrics" \
   || ! run_test_case "Failed Free-Space Probe Report JSON" 0 "probe_fail.json" --report --json \
   || ! python3 - "$TEST_ENV_DIR/probe_fail.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert d["cleaned"] == 1, d
assert (d["quarantined_bytes"], d["permanent_bytes"]) == (0, 0), d
PY
then
  echo -e "${RED}FAIL: a failed free-space probe credited the later probe value instead of 0 bytes.${NC}"
  cat "$TEST_ENV_DIR/probe_fail.log" "$MOCK_USER_ACTION_LOG" "$XDG_STATE_HOME/linux-cleaner/last-report.txt" "$probe_metrics" 2>/dev/null || true
  exit 1
fi
unset MOCK_USER_ACTION_LOG
echo -e "${GREEN}PASS: a failed free-space probe credits 0 bytes in the total, report, JSON, and metrics.${NC}"

# Wildcard rows filtered out by --only-target / --exclude-target must not expand
# their prefix trees with find, while unfiltered runs and selected rows remain unchanged.
echo -e "\n${BOLD}Test Case: Name Filter Skips Unselected Wildcard Expansion${NC}"
setup_mock_env
mkdir -p "$MOCK_HOME/first_tree/a/cache" "$MOCK_HOME/first_tree/b/cache" \
         "$MOCK_HOME/second_tree/x/cache" "$MOCK_HOME/second_tree/y/cache"
cat > "$TEST_ENV_DIR/wildcard_name_filter.conf" <<'EOF'
safe|First Wildcard|$HOME/first_tree/*/cache|First wildcard row|0||
safe|Second Wildcard|$HOME/second_tree/*/cache|Second wildcard row|0||
EOF
if ! run_test_case "Wildcard Name Filter Baseline" 0 "wnf_baseline.log" \
       --config "$TEST_ENV_DIR/wildcard_name_filter.conf" --list-targets; then
  exit 1
fi
real_find=$(command -v find)
cat > "$TEST_ENV_DIR/bin/find" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\$TEST_ENV_DIR/find_calls.log"
exec "$real_find" "\$@"
EOF
chmod +x "$TEST_ENV_DIR/bin/find"

: > "$TEST_ENV_DIR/find_calls.log"
if ! run_test_case "Wildcard Only Target Skips Second Find" 0 "wnf_only.log" \
       --config "$TEST_ENV_DIR/wildcard_name_filter.conf" --list-targets --only-target "First Wildcard" \
   || ! grep -qF "$MOCK_HOME/first_tree/a/cache" "$TEST_ENV_DIR/wnf_only.log" \
   || ! grep -qF "$MOCK_HOME/first_tree/b/cache" "$TEST_ENV_DIR/wnf_only.log" \
   || grep -qF "second_tree" "$TEST_ENV_DIR/wnf_only.log" \
   || ! grep -qF "$MOCK_HOME/first_tree" "$TEST_ENV_DIR/find_calls.log" \
   || grep -qF "$MOCK_HOME/second_tree" "$TEST_ENV_DIR/find_calls.log"; then
  echo -e "${RED}FAIL: --only-target walked the unselected wildcard prefix or omitted selected matches.${NC}"
  cat "$TEST_ENV_DIR/wnf_only.log" "$TEST_ENV_DIR/find_calls.log" 2>/dev/null || true
  exit 1
fi

: > "$TEST_ENV_DIR/find_calls.log"
if ! run_test_case "Wildcard Exclude Target Skips Excluded Find" 0 "wnf_exclude.log" \
       --config "$TEST_ENV_DIR/wildcard_name_filter.conf" --list-targets --exclude-target "Second Wildcard" \
   || ! grep -qF "$MOCK_HOME/first_tree/a/cache" "$TEST_ENV_DIR/wnf_exclude.log" \
   || ! grep -qF "$MOCK_HOME/first_tree/b/cache" "$TEST_ENV_DIR/wnf_exclude.log" \
   || grep -qF "second_tree" "$TEST_ENV_DIR/wnf_exclude.log" \
   || ! grep -qF "$MOCK_HOME/first_tree" "$TEST_ENV_DIR/find_calls.log" \
   || grep -qF "$MOCK_HOME/second_tree" "$TEST_ENV_DIR/find_calls.log"; then
  echo -e "${RED}FAIL: --exclude-target walked the excluded wildcard prefix or omitted kept matches.${NC}"
  cat "$TEST_ENV_DIR/wnf_exclude.log" "$TEST_ENV_DIR/find_calls.log" 2>/dev/null || true
  exit 1
fi

: > "$TEST_ENV_DIR/find_calls.log"
if ! run_test_case "Wildcard Unfiltered Output Unchanged" 0 "wnf_unfiltered.log" \
       --config "$TEST_ENV_DIR/wildcard_name_filter.conf" --list-targets \
   || ! cmp -s "$TEST_ENV_DIR/wnf_baseline.log" "$TEST_ENV_DIR/wnf_unfiltered.log" \
   || ! grep -qF "$MOCK_HOME/first_tree/a/cache" "$TEST_ENV_DIR/wnf_unfiltered.log" \
   || ! grep -qF "$MOCK_HOME/second_tree/x/cache" "$TEST_ENV_DIR/wnf_unfiltered.log" \
   || ! grep -qF "$MOCK_HOME/first_tree" "$TEST_ENV_DIR/find_calls.log" \
   || ! grep -qF "$MOCK_HOME/second_tree" "$TEST_ENV_DIR/find_calls.log"; then
  echo -e "${RED}FAIL: unfiltered wildcard output changed.${NC}"
  cat "$TEST_ENV_DIR/wnf_unfiltered.log" "$TEST_ENV_DIR/find_calls.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: --only-target and --exclude-target skip find for filtered-out wildcard rows while preserving unfiltered output.${NC}"

# Dry-run JSON reports hidden_by_risk counts and names without sizing hidden targets.
echo -e "\n${BOLD}Test Case: Dry-Run JSON Reports Targets Hidden by Risk${NC}"
setup_mock_env
mkdir -p "$MOCK_HOME/.cache"
truncate -s 32 "$MOCK_HOME/.cache/risk-safe.bin"
truncate -s 64 "$MOCK_HOME/.cache/risk-medium.bin"
truncate -s 128 "$MOCK_HOME/.cache/risk-danger.bin"
mkdir -p "$MOCK_HOME/.cache/risk-wild-a" "$MOCK_HOME/.cache/risk-wild-b"
cat > "$TEST_ENV_DIR/hidden_risk_pair.conf" <<'EOF'
safe|Visible Cache|$HOME/.cache/risk-safe.bin|safe cache|0||
medium|Hidden Cache|$HOME/.cache/risk-medium.bin|medium cache|0||
danger|Danger Cache|$HOME/.cache/risk-danger.bin|danger cache|0||
EOF
cat > "$TEST_ENV_DIR/hidden_risk_json.conf" <<'EOF'
safe|Visible Cache|$HOME/.cache/risk-safe.bin|safe cache|0||
medium|Hidden Cache|$HOME/.cache/risk-medium.bin|medium cache|0||
medium|Wild Cache|$HOME/.cache/risk-wild-*|wildcard row named once|0||
medium|Browser, GPU|$HOME/.cache/risk-browser-gpu|name holding the separator|0||
medium|GPU|$HOME/.cache/risk-gpu|distinct name inside another|0||
danger|Danger Cache|$HOME/.cache/risk-danger.bin|danger cache|0||
EOF
if ! run_test_case "Hidden Risk JSON Pair Safe" 0 "hr_pair_safe.json" \
       --config "$TEST_ENV_DIR/hidden_risk_pair.conf" --dry-run --json --risk safe \
   || ! run_test_case "Hidden Risk JSON Pair Danger" 0 "hr_pair_danger.json" \
       --config "$TEST_ENV_DIR/hidden_risk_pair.conf" --dry-run --json --risk danger \
   || ! run_test_case "Hidden Risk JSON Pair Only Medium" 0 "hr_pair_only_med.json" \
       --config "$TEST_ENV_DIR/hidden_risk_pair.conf" --dry-run --json --risk safe --only-target "Hidden Cache" \
   || ! run_test_case "Hidden Risk JSON Pair Only Safe" 0 "hr_pair_only_safe.json" \
       --config "$TEST_ENV_DIR/hidden_risk_pair.conf" --dry-run --json --risk safe --only-target "Visible Cache" \
   || ! run_test_case "Hidden Risk JSON Fixture Default" 0 "hr_fix_default.json" \
       --config "$TEST_ENV_DIR/hidden_risk_json.conf" --dry-run --json \
   || ! run_test_case "Hidden Risk JSON Fixture Medium" 0 "hr_fix_medium.json" \
       --config "$TEST_ENV_DIR/hidden_risk_json.conf" --dry-run --json --risk medium \
   || ! run_test_case "Hidden Risk JSON Fixture No Danger" 0 "hr_fix_nodanger.json" \
       --config "$TEST_ENV_DIR/hidden_risk_json.conf" --dry-run --json --exclude-target "Danger Cache" \
   || ! run_test_case "Hidden Risk JSON Fixture Only Safe" 0 "hr_fix_only_safe.json" \
       --config "$TEST_ENV_DIR/hidden_risk_json.conf" --dry-run --json --only-target "Visible Cache" \
   || ! run_test_case "Hidden Risk JSON Fixture Danger" 0 "hr_fix_danger.json" \
       --config "$TEST_ENV_DIR/hidden_risk_json.conf" --dry-run --json --risk danger \
   || ! python3 - "$TEST_ENV_DIR" <<'PY'
import json, os, sys

d = sys.argv[1]
def load(name):
    with open(os.path.join(d, name), encoding="utf-8") as f:
        return json.load(f)

expected_keys = ["config", "total_reclaimable_bytes", "total_reclaimable_human", "would_skip", "hidden_by_risk", "targets"]

pair_safe = load("hr_pair_safe.json")
assert list(pair_safe.keys()) == expected_keys, pair_safe
assert pair_safe["hidden_by_risk"] == {"medium": 1, "danger": 1, "names": ["Hidden Cache", "Danger Cache"]}, pair_safe
assert pair_safe["total_reclaimable_bytes"] == 32, pair_safe
assert [t["name"] for t in pair_safe["targets"]] == ["Visible Cache"], pair_safe

pair_danger = load("hr_pair_danger.json")
assert pair_danger["hidden_by_risk"] == {"medium": 0, "danger": 0, "names": []}, pair_danger
assert pair_danger["total_reclaimable_bytes"] == 32 + 64 + 128, pair_danger
assert [t["name"] for t in pair_danger["targets"]] == ["Visible Cache", "Hidden Cache", "Danger Cache"], pair_danger

pair_only_med = load("hr_pair_only_med.json")
assert pair_only_med["hidden_by_risk"] == {"medium": 1, "danger": 0, "names": ["Hidden Cache"]}, pair_only_med
assert pair_only_med["total_reclaimable_bytes"] == 0, pair_only_med
assert pair_only_med["targets"] == [], pair_only_med

pair_only_safe = load("hr_pair_only_safe.json")
assert pair_only_safe["hidden_by_risk"] == {"medium": 0, "danger": 0, "names": []}, pair_only_safe
assert pair_only_safe["total_reclaimable_bytes"] == 32, pair_only_safe

fix_default = load("hr_fix_default.json")
assert fix_default["hidden_by_risk"] == {
    "medium": 5,
    "danger": 1,
    "names": ["Hidden Cache", "Wild Cache", "Browser, GPU", "GPU", "Danger Cache"],
}, fix_default
assert fix_default["total_reclaimable_bytes"] == 32, fix_default

fix_medium = load("hr_fix_medium.json")
assert fix_medium["hidden_by_risk"] == {"medium": 0, "danger": 1, "names": ["Danger Cache"]}, fix_medium

fix_nodanger = load("hr_fix_nodanger.json")
assert fix_nodanger["hidden_by_risk"] == {
    "medium": 5,
    "danger": 0,
    "names": ["Hidden Cache", "Wild Cache", "Browser, GPU", "GPU"],
}, fix_nodanger

fix_only_safe = load("hr_fix_only_safe.json")
assert fix_only_safe["hidden_by_risk"] == {"medium": 0, "danger": 0, "names": []}, fix_only_safe

fix_danger = load("hr_fix_danger.json")
assert fix_danger["hidden_by_risk"] == {"medium": 0, "danger": 0, "names": []}, fix_danger
PY
then
  echo -e "${RED}FAIL: dry-run JSON hidden_by_risk mismatch.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: dry-run JSON reports hidden_by_risk counts and names without sizing hidden targets.${NC}"

# Permanent aged/excluded directory cleanup treats empty-directory pruning as best-effort
# (matching --trash mode), while still failing when an unsearchable subdirectory blocks traversal.
if [[ "$EUID" -ne 0 ]]; then
  echo -e "\n${BOLD}Test Case: Permanent Aged Cleanup Best-Effort Empty Dir Prune${NC}"
  setup_mock_env
  aged_prune_dir="$MOCK_HOME/.cache/aged_ro_prune"
  mkdir -p "$aged_prune_dir/writable_empty" "$aged_prune_dir/fresh_ro/stuck_empty"
  printf '0123456789abcdef' > "$aged_prune_dir/writable_empty/old.bin"
  touch -d "10 days ago" "$aged_prune_dir/writable_empty/old.bin"
  printf 'keep1234' > "$aged_prune_dir/fresh_ro/keep.bin"
  chmod 0555 "$aged_prune_dir/fresh_ro"
  cat > "$TEST_ENV_DIR/aged_ro_prune.conf" <<'EOF'
safe|Aged Read-Only Prune|$HOME/.cache/aged_ro_prune|Aged cache with preserved read-only subdir|7||
EOF
  if ! run_test_case "Permanent Aged Empty Dir Under Read-Only Subdir" 0 "aged_ro_prune.log" \
       --config "$TEST_ENV_DIR/aged_ro_prune.conf" --clean --force \
     || ! run_test_case "Permanent Aged Empty Dir Report JSON" 0 "aged_ro_prune_report.json" \
       --report --json; then
    chmod 0755 "$aged_prune_dir/fresh_ro" 2>/dev/null || true
    exit 1
  fi
  chmod 0755 "$aged_prune_dir/fresh_ro"
  if [[ -e "$aged_prune_dir/writable_empty" ]] \
     || [[ ! -f "$aged_prune_dir/fresh_ro/keep.bin" ]] \
     || [[ ! -d "$aged_prune_dir/fresh_ro/stuck_empty" ]] \
     || ! python3 - "$TEST_ENV_DIR/aged_ro_prune_report.json" <<'PY'
import json, sys
rep = json.load(open(sys.argv[1]))
assert rep["cleaned"] == 1 and rep["failed"] == 0 and rep["permanent_bytes"] == 16, rep
PY
  then
    echo -e "${RED}FAIL: permanent aged cleanup did not prune writable empty dirs, keep 0555 subdir, and credit bytes.${NC}"
    cat "$TEST_ENV_DIR/aged_ro_prune.log" "$TEST_ENV_DIR/aged_ro_prune_report.json" 2>/dev/null || true
    exit 1
  fi

  mkdir -p "$aged_prune_dir/writable_again" "$aged_prune_dir/blocked_sub"
  printf '0123456789abcdef' > "$aged_prune_dir/writable_again/old2.bin"
  touch -d "10 days ago" "$aged_prune_dir/writable_again/old2.bin"
  printf 'blocked!' > "$aged_prune_dir/blocked_sub/old3.bin"
  touch -d "10 days ago" "$aged_prune_dir/blocked_sub/old3.bin"
  # Revoke access at deletion time so a complete planning scan still exercises
  # the error path for a failed destructive find.
  cat > "$TEST_ENV_DIR/bin/find" <<'AGED_PRUNE_FIND'
#!/usr/bin/env bash
if [[ "${!#}" == -delete && "$1" -ef "$HOME/.cache/aged_ro_prune" ]]; then
  chmod 0000 "$1/blocked_sub"
fi
real_find=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v find)
exec "$real_find" "$@"
AGED_PRUNE_FIND
  chmod +x "$TEST_ENV_DIR/bin/find"
  if ! run_test_case "Permanent Aged Unsearchable Subdir Fails" 1 "aged_ro_blocked.log" \
       --config "$TEST_ENV_DIR/aged_ro_prune.conf" --clean --force; then
    chmod 0755 "$aged_prune_dir/blocked_sub" 2>/dev/null || true
    exit 1
  fi
  chmod 0755 "$aged_prune_dir/blocked_sub"
  if [[ ! -f "$aged_prune_dir/blocked_sub/old3.bin" ]] \
     || ! grep -qF 'Failed to completely clean aged/filtered files' "$TEST_ENV_DIR/aged_ro_blocked.log"; then
    echo -e "${RED}FAIL: unsearchable 0000 subdirectory did not preserve blocked payload and fail cleanup.${NC}"
    exit 1
  fi
  echo -e "${GREEN}PASS: permanent aged cleanup treats empty-directory pruning as best-effort while failing on unsearchable subdirectories.${NC}"
fi

echo -e "\n${BOLD}Test Case: Permanent Aged And Excluded Targets Skip When Zero Files Match In Cleanup Loop${NC}"
setup_mock_env

# 1. Permanent aged target whose sole eligible file vanishes before the cleanup loop's find
#    skips cleanly, preserves pre-existing empty subdirectories, credits 0 bytes, and logs no success.
perm_zm_van_dir="$MOCK_HOME/.cache/perm_aged_vanish"
mkdir -p "$perm_zm_van_dir/preexisting_empty" "$perm_zm_van_dir/sub"
printf '%4096s' '' > "$perm_zm_van_dir/sub/old.bin"
touch -d "10 days ago" "$perm_zm_van_dir/sub/old.bin"
cat > "$TEST_ENV_DIR/perm_zm_van.conf" <<'EOF'
safe|Perm Aged Vanish|$HOME/.cache/perm_aged_vanish|aged target vanishes before cleanup find|5||
EOF
cat > "$TEST_ENV_DIR/bin/find" <<'PERM_ZM_VAN_FIND'
#!/usr/bin/env bash
if [[ "${!#}" == -delete && "$*" != *"-type d -empty"* && "$1" -ef "$HOME/.cache/perm_aged_vanish" && ! -e "$TEST_ENV_DIR/perm_zm_van.fired" ]]; then
  : > "$TEST_ENV_DIR/perm_zm_van.fired"
  rm -f -- "$1/sub/old.bin"
fi
real_find=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v find)
exec "$real_find" "$@"
PERM_ZM_VAN_FIND
chmod +x "$TEST_ENV_DIR/bin/find"
if ! run_test_case "Permanent Aged Vanish Skips Cleanly" 0 "perm_zm_van.log" \
       --config "$TEST_ENV_DIR/perm_zm_van.conf" --clean --force --no-sudo --log "$MOCK_HOME/perm_zm_van_op.log" \
   || ! run_test_case "Permanent Aged Vanish Report JSON" 0 "perm_zm_van_report.json" \
       --report --json; then
  rm -f "$TEST_ENV_DIR/bin/find"
  exit 1
fi
rm -f "$TEST_ENV_DIR/bin/find"
if [[ ! -f "$TEST_ENV_DIR/perm_zm_van.fired" ]] \
   || [[ ! -d "$perm_zm_van_dir/preexisting_empty" ]] \
   || [[ ! -d "$perm_zm_van_dir/sub" ]] \
   || ! grep -qF '[SKIP] Perm Aged Vanish: no queued files still match.' "$TEST_ENV_DIR/perm_zm_van.log" \
   || ! grep -q '^Result: cleaned=0 skipped=1 failed=0 ' "$TEST_ENV_DIR/perm_zm_van.log" \
   || ! grep -qF 'Accounted bytes: quarantined=0 permanent=0' "$TEST_ENV_DIR/perm_zm_van.log" \
   || [[ -s "$MOCK_HOME/perm_zm_van_op.log" ]] \
   || ! python3 - "$TEST_ENV_DIR/perm_zm_van_report.json" <<'PY'
import json, sys
rep = json.load(open(sys.argv[1]))
assert rep["cleaned"] == 0 and rep["skipped"] == 1 and rep["failed"] == 0, rep
assert rep["permanent_bytes"] == 0 and rep["quarantined_bytes"] == 0, rep
PY
then
  echo -e "${RED}FAIL: permanent aged vanish did not skip cleanly and preserve empty subdirs.${NC}"
  cat "$TEST_ENV_DIR/perm_zm_van.log" "$TEST_ENV_DIR/perm_zm_van_report.json" "$MOCK_HOME/perm_zm_van_op.log" 2>/dev/null || true
  exit 1
fi

# 2. Permanent aged target whose sole eligible file refreshes (becomes newer) before the cleanup loop's find
#    skips cleanly, preserves pre-existing empty subdirectories and the refreshed file, credits 0 bytes, and logs no success.
perm_zm_ref_dir="$MOCK_HOME/.cache/perm_aged_refresh"
mkdir -p "$perm_zm_ref_dir/preexisting_empty" "$perm_zm_ref_dir/sub"
printf 'refresh-sentinel-%4079s' '' > "$perm_zm_ref_dir/sub/old.bin"
touch -d "10 days ago" "$perm_zm_ref_dir/sub/old.bin"
cat > "$TEST_ENV_DIR/perm_zm_ref.conf" <<'EOF'
safe|Perm Aged Refresh|$HOME/.cache/perm_aged_refresh|aged target refreshes before cleanup find|5||
EOF
cat > "$TEST_ENV_DIR/bin/find" <<'PERM_ZM_REF_FIND'
#!/usr/bin/env bash
if [[ "${!#}" == -delete && "$*" != *"-type d -empty"* && "$1" -ef "$HOME/.cache/perm_aged_refresh" && ! -e "$TEST_ENV_DIR/perm_zm_ref.fired" ]]; then
  : > "$TEST_ENV_DIR/perm_zm_ref.fired"
  touch -- "$1/sub/old.bin"
fi
real_find=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v find)
exec "$real_find" "$@"
PERM_ZM_REF_FIND
chmod +x "$TEST_ENV_DIR/bin/find"
if ! run_test_case "Permanent Aged Refresh Skips Cleanly" 0 "perm_zm_ref.log" \
       --config "$TEST_ENV_DIR/perm_zm_ref.conf" --clean --force --no-sudo --log "$MOCK_HOME/perm_zm_ref_op.log" \
   || ! run_test_case "Permanent Aged Refresh Report JSON" 0 "perm_zm_ref_report.json" \
       --report --json; then
  rm -f "$TEST_ENV_DIR/bin/find"
  exit 1
fi
rm -f "$TEST_ENV_DIR/bin/find"
if [[ ! -f "$TEST_ENV_DIR/perm_zm_ref.fired" ]] \
   || [[ ! -d "$perm_zm_ref_dir/preexisting_empty" ]] \
   || [[ ! -f "$perm_zm_ref_dir/sub/old.bin" ]] \
   || ! grep -qF 'refresh-sentinel-' "$perm_zm_ref_dir/sub/old.bin" \
   || ! grep -qF '[SKIP] Perm Aged Refresh: no queued files still match.' "$TEST_ENV_DIR/perm_zm_ref.log" \
   || ! grep -q '^Result: cleaned=0 skipped=1 failed=0 ' "$TEST_ENV_DIR/perm_zm_ref.log" \
   || ! grep -qF 'Accounted bytes: quarantined=0 permanent=0' "$TEST_ENV_DIR/perm_zm_ref.log" \
   || [[ -s "$MOCK_HOME/perm_zm_ref_op.log" ]] \
   || ! python3 - "$TEST_ENV_DIR/perm_zm_ref_report.json" <<'PY'
import json, sys
rep = json.load(open(sys.argv[1]))
assert rep["cleaned"] == 0 and rep["skipped"] == 1 and rep["failed"] == 0, rep
assert rep["permanent_bytes"] == 0 and rep["quarantined_bytes"] == 0, rep
PY
then
  echo -e "${RED}FAIL: permanent aged refresh did not skip cleanly and preserve empty subdirs and refreshed file.${NC}"
  cat "$TEST_ENV_DIR/perm_zm_ref.log" "$TEST_ENV_DIR/perm_zm_ref_report.json" "$MOCK_HOME/perm_zm_ref_op.log" 2>/dev/null || true
  exit 1
fi

# 3. Permanent excluded target (age=0 with --exclude) whose sole eligible file vanishes before the cleanup loop's find
#    skips cleanly, preserves pre-existing empty subdirectories and excluded files, credits 0 bytes, and logs no success.
perm_zm_exc_dir="$MOCK_HOME/.cache/perm_excl_vanish"
mkdir -p "$perm_zm_exc_dir/preexisting_empty" "$perm_zm_exc_dir/sub"
printf 'keep-me\n' > "$perm_zm_exc_dir/sub/keep.keep"
printf '%4096s' '' > "$perm_zm_exc_dir/sub/gone.tmp"
cat > "$TEST_ENV_DIR/perm_zm_exc.conf" <<'EOF'
safe|Perm Excluded Vanish|$HOME/.cache/perm_excl_vanish|excluded target vanishes before cleanup find|0||
EOF
cat > "$TEST_ENV_DIR/bin/find" <<'PERM_ZM_EXC_FIND'
#!/usr/bin/env bash
if [[ "${!#}" == -delete && "$*" != *"-type d -empty"* && "$1" -ef "$HOME/.cache/perm_excl_vanish" && ! -e "$TEST_ENV_DIR/perm_zm_exc.fired" ]]; then
  : > "$TEST_ENV_DIR/perm_zm_exc.fired"
  rm -f -- "$1/sub/gone.tmp"
fi
real_find=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v find)
exec "$real_find" "$@"
PERM_ZM_EXC_FIND
chmod +x "$TEST_ENV_DIR/bin/find"
if ! run_test_case "Permanent Excluded Vanish Skips Cleanly" 0 "perm_zm_exc.log" \
       --config "$TEST_ENV_DIR/perm_zm_exc.conf" --exclude '*.keep' --clean --force --no-sudo --log "$MOCK_HOME/perm_zm_exc_op.log" \
   || ! run_test_case "Permanent Excluded Vanish Report JSON" 0 "perm_zm_exc_report.json" \
       --report --json; then
  rm -f "$TEST_ENV_DIR/bin/find"
  exit 1
fi
rm -f "$TEST_ENV_DIR/bin/find"
if [[ ! -f "$TEST_ENV_DIR/perm_zm_exc.fired" ]] \
   || [[ ! -d "$perm_zm_exc_dir/preexisting_empty" ]] \
   || [[ ! -f "$perm_zm_exc_dir/sub/keep.keep" ]] \
   || ! grep -qxF 'keep-me' "$perm_zm_exc_dir/sub/keep.keep" \
   || ! grep -qF '[SKIP] Perm Excluded Vanish: no queued files still match.' "$TEST_ENV_DIR/perm_zm_exc.log" \
   || ! grep -q '^Result: cleaned=0 skipped=1 failed=0 ' "$TEST_ENV_DIR/perm_zm_exc.log" \
   || ! grep -qF 'Accounted bytes: quarantined=0 permanent=0' "$TEST_ENV_DIR/perm_zm_exc.log" \
   || [[ -s "$MOCK_HOME/perm_zm_exc_op.log" ]] \
   || ! python3 - "$TEST_ENV_DIR/perm_zm_exc_report.json" <<'PY'
import json, sys
rep = json.load(open(sys.argv[1]))
assert rep["cleaned"] == 0 and rep["skipped"] == 1 and rep["failed"] == 0, rep
assert rep["permanent_bytes"] == 0 and rep["quarantined_bytes"] == 0, rep
PY
then
  echo -e "${RED}FAIL: permanent excluded vanish did not skip cleanly and preserve empty subdirs and excluded file.${NC}"
  cat "$TEST_ENV_DIR/perm_zm_exc.log" "$TEST_ENV_DIR/perm_zm_exc_report.json" "$MOCK_HOME/perm_zm_exc_op.log" 2>/dev/null || true
  exit 1
fi

# 4. Positive control: when one eligible file refreshes but another still matches and is deleted,
#    empty directories are still pruned, bytes are credited, and outcome=success is logged.
perm_zm_part_dir="$MOCK_HOME/.cache/perm_aged_partial"
mkdir -p "$perm_zm_part_dir/preexisting_empty" "$perm_zm_part_dir/emptied_sub" "$perm_zm_part_dir/kept_sub"
printf '%2048s' '' > "$perm_zm_part_dir/emptied_sub/old1.bin"
printf 'stay-fresh-%2037s' '' > "$perm_zm_part_dir/kept_sub/old2.bin"
touch -d "10 days ago" "$perm_zm_part_dir/preexisting_empty" "$perm_zm_part_dir/emptied_sub/old1.bin" "$perm_zm_part_dir/kept_sub/old2.bin"
cat > "$TEST_ENV_DIR/perm_zm_part.conf" <<'EOF'
safe|Perm Aged Partial Clean|$HOME/.cache/perm_aged_partial|one aged file refreshes while another deletes|5||
EOF
cat > "$TEST_ENV_DIR/bin/find" <<'PERM_ZM_PART_FIND'
#!/usr/bin/env bash
if [[ "${!#}" == -delete && "$*" != *"-type d -empty"* && "$1" -ef "$HOME/.cache/perm_aged_partial" && ! -e "$TEST_ENV_DIR/perm_zm_part.fired" ]]; then
  : > "$TEST_ENV_DIR/perm_zm_part.fired"
  touch -- "$1/kept_sub/old2.bin"
fi
real_find=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v find)
exec "$real_find" "$@"
PERM_ZM_PART_FIND
chmod +x "$TEST_ENV_DIR/bin/find"
if ! run_test_case "Permanent Aged Partial Match Still Cleans" 0 "perm_zm_part.log" \
       --config "$TEST_ENV_DIR/perm_zm_part.conf" --clean --force --no-sudo --log "$MOCK_HOME/perm_zm_part_op.log" \
   || ! run_test_case "Permanent Aged Partial Match Report JSON" 0 "perm_zm_part_report.json" \
       --report --json; then
  rm -f "$TEST_ENV_DIR/bin/find"
  exit 1
fi
rm -f "$TEST_ENV_DIR/bin/find"
if [[ ! -f "$TEST_ENV_DIR/perm_zm_part.fired" ]] \
   || [[ -e "$perm_zm_part_dir/emptied_sub" ]] \
   || [[ -e "$perm_zm_part_dir/preexisting_empty" ]] \
   || [[ ! -f "$perm_zm_part_dir/kept_sub/old2.bin" ]] \
   || ! grep -qF 'stay-fresh-' "$perm_zm_part_dir/kept_sub/old2.bin" \
   || grep -qF 'no queued files still match.' "$TEST_ENV_DIR/perm_zm_part.log" \
   || ! grep -q '^Result: cleaned=1 skipped=0 failed=0 ' "$TEST_ENV_DIR/perm_zm_part.log" \
   || ! grep -qF 'outcome=success' "$MOCK_HOME/perm_zm_part_op.log" \
   || ! python3 - "$TEST_ENV_DIR/perm_zm_part_report.json" <<'PY'
import json, sys
rep = json.load(open(sys.argv[1]))
assert rep["cleaned"] == 1 and rep["skipped"] == 0 and rep["failed"] == 0, rep
assert rep["permanent_bytes"] == 4096 and rep["quarantined_bytes"] == 0, rep
PY
then
  echo -e "${RED}FAIL: permanent aged partial match did not prune empty dirs, preserve refreshed file, and credit bytes.${NC}"
  cat "$TEST_ENV_DIR/perm_zm_part.log" "$TEST_ENV_DIR/perm_zm_part_report.json" "$MOCK_HOME/perm_zm_part_op.log" 2>/dev/null || true
  exit 1
fi

# 5. Negative control: when the cleanup loop's find exits non-zero after matching zero files,
#    the target still fails (failed=1, outcome=failed), skips empty-dir pruning, and preserves files.
perm_zm_err_dir="$MOCK_HOME/.cache/perm_aged_find_err"
mkdir -p "$perm_zm_err_dir/preexisting_empty" "$perm_zm_err_dir/sub"
printf 'err-sentinel-%4083s' '' > "$perm_zm_err_dir/sub/old.bin"
touch -d "10 days ago" "$perm_zm_err_dir/sub/old.bin"
cat > "$TEST_ENV_DIR/perm_zm_err.conf" <<'EOF'
safe|Perm Aged Find Error|$HOME/.cache/perm_aged_find_err|delete find exits non-zero with zero matches|5||
EOF
cat > "$TEST_ENV_DIR/bin/find" <<'PERM_ZM_ERR_FIND'
#!/usr/bin/env bash
if [[ "${!#}" == -delete && "$*" != *"-type d -empty"* && "$1" -ef "$HOME/.cache/perm_aged_find_err" && ! -e "$TEST_ENV_DIR/perm_zm_err.fired" ]]; then
  : > "$TEST_ENV_DIR/perm_zm_err.fired"
  echo "find: simulated delete scan error" >&2
  exit 1
fi
real_find=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v find)
exec "$real_find" "$@"
PERM_ZM_ERR_FIND
chmod +x "$TEST_ENV_DIR/bin/find"
if ! run_test_case "Permanent Aged Zero-Match Find Error Fails" 1 "perm_zm_err.log" \
       --config "$TEST_ENV_DIR/perm_zm_err.conf" --clean --force --no-sudo --log "$MOCK_HOME/perm_zm_err_op.log" \
   || ! run_test_case "Permanent Aged Zero-Match Find Error Report JSON" 0 "perm_zm_err_report.json" \
       --report --json; then
  rm -f "$TEST_ENV_DIR/bin/find"
  exit 1
fi
rm -f "$TEST_ENV_DIR/bin/find"
if [[ ! -f "$TEST_ENV_DIR/perm_zm_err.fired" ]] \
   || [[ ! -d "$perm_zm_err_dir/preexisting_empty" ]] \
   || [[ ! -f "$perm_zm_err_dir/sub/old.bin" ]] \
   || ! grep -qF 'err-sentinel-' "$perm_zm_err_dir/sub/old.bin" \
   || grep -qF 'no queued files still match.' "$TEST_ENV_DIR/perm_zm_err.log" \
   || ! grep -qF 'Failed to completely clean aged/filtered files' "$TEST_ENV_DIR/perm_zm_err.log" \
   || ! grep -q '^Result: cleaned=0 skipped=0 failed=1 ' "$TEST_ENV_DIR/perm_zm_err.log" \
   || ! grep -qF 'Accounted bytes: quarantined=0 permanent=0' "$TEST_ENV_DIR/perm_zm_err.log" \
   || ! grep -qF 'outcome=failed' "$MOCK_HOME/perm_zm_err_op.log" \
   || grep -qF 'outcome=success' "$MOCK_HOME/perm_zm_err_op.log" \
   || ! python3 - "$TEST_ENV_DIR/perm_zm_err_report.json" <<'PY'
import json, sys
rep = json.load(open(sys.argv[1]))
assert rep["cleaned"] == 0 and rep["skipped"] == 0 and rep["failed"] == 1, rep
assert rep["permanent_bytes"] == 0 and rep["quarantined_bytes"] == 0, rep
PY
then
  echo -e "${RED}FAIL: permanent aged zero-match find error did not fail cleanup and log outcome=failed.${NC}"
  cat "$TEST_ENV_DIR/perm_zm_err.log" "$TEST_ENV_DIR/perm_zm_err_report.json" "$MOCK_HOME/perm_zm_err_op.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: permanent aged and excluded targets skip cleanly on zero cleanup matches, preserve empty subdirs, still clean partial matches, and fail on find errors.${NC}"

echo -e "\n${BOLD}Test Case: Vanished Permanent Targets Skip Consistently In delete_path_full And prepare_tree_removal${NC}"
setup_mock_env
van_dpf_report="$XDG_STATE_HOME/linux-cleaner/last-report.txt"
van_dpf_bash=$(command -v bash)
van_dpf_realpath=$(command -v realpath)

# 1. Whole-target (age=0) permanent target vanishing after post-confirmation recheck into delete_path_full.
van_dpf_whole_dir="$MOCK_HOME/.cache/vanish_whole_dfull"
mkdir -p "$van_dpf_whole_dir"
printf '%16384s' '' > "$van_dpf_whole_dir/data.bin"
cat > "$TEST_ENV_DIR/van_dpf_whole.conf" <<'EOF'
safe|Vanish Whole DFull|$HOME/.cache/vanish_whole_dfull|whole target vanishes after outer recheck|0||
EOF
rm -f "$van_dpf_report"
cat > "$TEST_ENV_DIR/bin/realpath" <<EOF
#!$van_dpf_bash
if [[ "\${1:-}" == "-m" && "\${!#}" == "$van_dpf_whole_dir" && -f "$van_dpf_report" ]]; then
  if [[ ! -f "$TEST_ENV_DIR/van_dpf_whole.seen_mounts" ]]; then
    : > "$TEST_ENV_DIR/van_dpf_whole.seen_mounts"
  elif [[ ! -f "$TEST_ENV_DIR/van_dpf_whole.fired" ]]; then
    : > "$TEST_ENV_DIR/van_dpf_whole.fired"
    rm -rf -- "$van_dpf_whole_dir"
  fi
fi
exec "$van_dpf_realpath" "\$@"
EOF
chmod +x "$TEST_ENV_DIR/bin/realpath"
if ! run_test_case "Late Vanish Whole Target In delete_path_full" 0 "van_dpf_whole.log" \
       --config "$TEST_ENV_DIR/van_dpf_whole.conf" --clean --force --no-sudo --log "$MOCK_HOME/van_dpf_whole_op.log" --log-format json \
   || ! run_test_case "Late Vanish Whole Target Report JSON" 0 "van_dpf_whole_report.json" \
       --report --json; then
  rm -f "$TEST_ENV_DIR/bin/realpath"
  exit 1
fi
rm -f "$TEST_ENV_DIR/bin/realpath"
if [[ ! -f "$TEST_ENV_DIR/van_dpf_whole.fired" ]] \
   || ! grep -qF "Cleaning Vanish Whole DFull at '$van_dpf_whole_dir'..." "$TEST_ENV_DIR/van_dpf_whole.log" \
   || ! grep -qF '[SKIP] Vanish Whole DFull: skipped: target no longer exists.' "$TEST_ENV_DIR/van_dpf_whole.log" \
   || ! grep -q '^Result: cleaned=0 skipped=1 failed=0 ' "$TEST_ENV_DIR/van_dpf_whole.log" \
   || ! grep -qF 'Accounted bytes: quarantined=0 permanent=0' "$TEST_ENV_DIR/van_dpf_whole.log" \
   || [[ -s "$MOCK_HOME/van_dpf_whole_op.log" ]] \
   || ! python3 - "$TEST_ENV_DIR/van_dpf_whole_report.json" <<'PY'
import json, sys
rep = json.load(open(sys.argv[1]))
assert rep["cleaned"] == 0 and rep["skipped"] == 1 and rep["failed"] == 0, rep
assert rep["permanent_bytes"] == 0 and rep["quarantined_bytes"] == 0, rep
PY
then
  echo -e "${RED}FAIL: late vanish of whole-target age=0 in delete_path_full did not skip cleanly.${NC}"
  cat "$TEST_ENV_DIR/van_dpf_whole.log" "$TEST_ENV_DIR/van_dpf_whole_report.json" "$MOCK_HOME/van_dpf_whole_op.log" 2>/dev/null || true
  exit 1
fi

# 2. Single-file aged (age>0) permanent target vanishing after post-confirmation recheck into delete_path_full.
van_dpf_aged_file="$MOCK_HOME/.cache/vanish_aged_single.bin"
printf '%32768s' '' > "$van_dpf_aged_file"
touch -d "10 days ago" "$van_dpf_aged_file"
cat > "$TEST_ENV_DIR/van_dpf_aged.conf" <<'EOF'
safe|Vanish Aged Single|$HOME/.cache/vanish_aged_single.bin|single aged file vanishes after outer recheck|5||
EOF
rm -f "$van_dpf_report"
cat > "$TEST_ENV_DIR/bin/realpath" <<EOF
#!$van_dpf_bash
if [[ "\${1:-}" == "-m" && "\${!#}" == "$van_dpf_aged_file" && -f "$van_dpf_report" ]]; then
  if [[ ! -f "$TEST_ENV_DIR/van_dpf_aged.seen_mounts" ]]; then
    : > "$TEST_ENV_DIR/van_dpf_aged.seen_mounts"
  elif [[ ! -f "$TEST_ENV_DIR/van_dpf_aged.fired" ]]; then
    : > "$TEST_ENV_DIR/van_dpf_aged.fired"
    rm -f -- "$van_dpf_aged_file"
  fi
fi
exec "$van_dpf_realpath" "\$@"
EOF
chmod +x "$TEST_ENV_DIR/bin/realpath"
if ! run_test_case "Late Vanish Aged Single File In delete_path_full" 0 "van_dpf_aged.log" \
       --config "$TEST_ENV_DIR/van_dpf_aged.conf" --clean --force --no-sudo --log "$MOCK_HOME/van_dpf_aged_op.log" --log-format json \
   || ! run_test_case "Late Vanish Aged Single File Report JSON" 0 "van_dpf_aged_report.json" \
       --report --json; then
  rm -f "$TEST_ENV_DIR/bin/realpath"
  exit 1
fi
rm -f "$TEST_ENV_DIR/bin/realpath"
if [[ ! -f "$TEST_ENV_DIR/van_dpf_aged.fired" ]] \
   || ! grep -qF "Cleaning Vanish Aged Single at '$van_dpf_aged_file'..." "$TEST_ENV_DIR/van_dpf_aged.log" \
   || ! grep -qF '[SKIP] Vanish Aged Single: skipped: target no longer exists.' "$TEST_ENV_DIR/van_dpf_aged.log" \
   || ! grep -q '^Result: cleaned=0 skipped=1 failed=0 ' "$TEST_ENV_DIR/van_dpf_aged.log" \
   || ! grep -qF 'Accounted bytes: quarantined=0 permanent=0' "$TEST_ENV_DIR/van_dpf_aged.log" \
   || [[ -s "$MOCK_HOME/van_dpf_aged_op.log" ]] \
   || ! python3 - "$TEST_ENV_DIR/van_dpf_aged_report.json" <<'PY'
import json, sys
rep = json.load(open(sys.argv[1]))
assert rep["cleaned"] == 0 and rep["skipped"] == 1 and rep["failed"] == 0, rep
assert rep["permanent_bytes"] == 0 and rep["quarantined_bytes"] == 0, rep
PY
then
  echo -e "${RED}FAIL: late vanish of single-file aged target in delete_path_full did not skip cleanly.${NC}"
  cat "$TEST_ENV_DIR/van_dpf_aged.log" "$TEST_ENV_DIR/van_dpf_aged_report.json" "$MOCK_HOME/van_dpf_aged_op.log" 2>/dev/null || true
  exit 1
fi

# 3. Single-file excluded (age=0 with --exclude) permanent target vanishing after post-confirmation recheck into delete_path_full.
van_dpf_excl_file="$MOCK_HOME/.cache/vanish_excl_single.tmp"
printf '%8192s' '' > "$van_dpf_excl_file"
cat > "$TEST_ENV_DIR/van_dpf_excl.conf" <<'EOF'
safe|Vanish Excl Single|$HOME/.cache/vanish_excl_single.tmp|single excluded-mode file vanishes after outer recheck|0||
EOF
rm -f "$van_dpf_report"
cat > "$TEST_ENV_DIR/bin/realpath" <<EOF
#!$van_dpf_bash
if [[ "\${1:-}" == "-m" && "\${!#}" == "$van_dpf_excl_file" && -f "$van_dpf_report" ]]; then
  if [[ ! -f "$TEST_ENV_DIR/van_dpf_excl.seen_mounts" ]]; then
    : > "$TEST_ENV_DIR/van_dpf_excl.seen_mounts"
  elif [[ ! -f "$TEST_ENV_DIR/van_dpf_excl.fired" ]]; then
    : > "$TEST_ENV_DIR/van_dpf_excl.fired"
    rm -f -- "$van_dpf_excl_file"
  fi
fi
exec "$van_dpf_realpath" "\$@"
EOF
chmod +x "$TEST_ENV_DIR/bin/realpath"
if ! run_test_case "Late Vanish Excluded Single File In delete_path_full" 0 "van_dpf_excl.log" \
       --config "$TEST_ENV_DIR/van_dpf_excl.conf" --exclude '*.keep' --clean --force --no-sudo --log "$MOCK_HOME/van_dpf_excl_op.log" --log-format json \
   || ! run_test_case "Late Vanish Excluded Single File Report JSON" 0 "van_dpf_excl_report.json" \
       --report --json; then
  rm -f "$TEST_ENV_DIR/bin/realpath"
  exit 1
fi
rm -f "$TEST_ENV_DIR/bin/realpath"
if [[ ! -f "$TEST_ENV_DIR/van_dpf_excl.fired" ]] \
   || ! grep -qF "Cleaning Vanish Excl Single at '$van_dpf_excl_file'..." "$TEST_ENV_DIR/van_dpf_excl.log" \
   || ! grep -qF '[SKIP] Vanish Excl Single: skipped: target no longer exists.' "$TEST_ENV_DIR/van_dpf_excl.log" \
   || ! grep -q '^Result: cleaned=0 skipped=1 failed=0 ' "$TEST_ENV_DIR/van_dpf_excl.log" \
   || ! grep -qF 'Accounted bytes: quarantined=0 permanent=0' "$TEST_ENV_DIR/van_dpf_excl.log" \
   || [[ -s "$MOCK_HOME/van_dpf_excl_op.log" ]] \
   || ! python3 - "$TEST_ENV_DIR/van_dpf_excl_report.json" <<'PY'
import json, sys
rep = json.load(open(sys.argv[1]))
assert rep["cleaned"] == 0 and rep["skipped"] == 1 and rep["failed"] == 0, rep
assert rep["permanent_bytes"] == 0 and rep["quarantined_bytes"] == 0, rep
PY
then
  echo -e "${RED}FAIL: late vanish of single-file excluded target in delete_path_full did not skip cleanly.${NC}"
  cat "$TEST_ENV_DIR/van_dpf_excl.log" "$TEST_ENV_DIR/van_dpf_excl_report.json" "$MOCK_HOME/van_dpf_excl_op.log" 2>/dev/null || true
  exit 1
fi

# 4. Unprivileged directory vanishing between prepare_tree_removal's -d check and its identity check.
van_dpf_prep_dir="$MOCK_HOME/.cache/vanish_prep_tree"
mkdir -p "$van_dpf_prep_dir"
printf '%8192s' '' > "$van_dpf_prep_dir/payload.bin"
cat > "$TEST_ENV_DIR/van_dpf_prep.conf" <<'EOF'
safe|Vanish Prep Dir|$HOME/.cache/vanish_prep_tree|dir vanishes between -d and identity check in prepare_tree_removal|0||
EOF
rm -f "$van_dpf_report" "$TEST_ENV_DIR/van_dpf_prep.calls"
cat > "$TEST_ENV_DIR/bin/bash" <<EOF
#!$van_dpf_bash
if [[ "\${1:-}" == "-c" && "\${3:-}" == "_" && "\${4:-}" == "$van_dpf_prep_dir" && -f "$van_dpf_report" ]]; then
  printf 'call\n' >> "$TEST_ENV_DIR/van_dpf_prep.calls"
  if [[ ! -f "$TEST_ENV_DIR/van_dpf_prep.seen_outer" ]]; then
    : > "$TEST_ENV_DIR/van_dpf_prep.seen_outer"
  elif [[ ! -f "$TEST_ENV_DIR/van_dpf_prep.fired" ]]; then
    : > "$TEST_ENV_DIR/van_dpf_prep.fired"
    rm -rf -- "$van_dpf_prep_dir"
  fi
fi
exec "$van_dpf_bash" "\$@"
EOF
chmod +x "$TEST_ENV_DIR/bin/bash"
if ! run_test_case "Unprivileged Dir Vanish In prepare_tree_removal" 0 "van_dpf_prep.log" \
       --config "$TEST_ENV_DIR/van_dpf_prep.conf" --clean --force --no-sudo --log "$MOCK_HOME/van_dpf_prep_op.log" --log-format json \
   || ! run_test_case "Unprivileged Dir Vanish In prepare_tree_removal Report JSON" 0 "van_dpf_prep_report.json" \
       --report --json; then
  rm -f "$TEST_ENV_DIR/bin/bash"
  exit 1
fi
rm -f "$TEST_ENV_DIR/bin/bash"
if [[ ! -f "$TEST_ENV_DIR/van_dpf_prep.fired" ]] \
   || [[ "$(wc -l < "$TEST_ENV_DIR/van_dpf_prep.calls")" -ne 3 ]] \
   || grep -qF 'Refusing to change permissions under' "$TEST_ENV_DIR/van_dpf_prep.log" \
   || ! grep -qF '[SKIP] Vanish Prep Dir: skipped: target no longer exists.' "$TEST_ENV_DIR/van_dpf_prep.log" \
   || ! grep -q '^Result: cleaned=0 skipped=1 failed=0 ' "$TEST_ENV_DIR/van_dpf_prep.log" \
   || ! grep -qF 'Accounted bytes: quarantined=0 permanent=0' "$TEST_ENV_DIR/van_dpf_prep.log" \
   || [[ -s "$MOCK_HOME/van_dpf_prep_op.log" ]] \
   || ! python3 - "$TEST_ENV_DIR/van_dpf_prep_report.json" <<'PY'
import json, sys
rep = json.load(open(sys.argv[1]))
assert rep["cleaned"] == 0 and rep["skipped"] == 1 and rep["failed"] == 0, rep
assert rep["permanent_bytes"] == 0 and rep["quarantined_bytes"] == 0, rep
PY
then
  echo -e "${RED}FAIL: unprivileged directory vanish at prepare_tree_removal did not exit 0 as a clean skip.${NC}"
  cat "$TEST_ENV_DIR/van_dpf_prep.log" "$TEST_ENV_DIR/van_dpf_prep_report.json" "$MOCK_HOME/van_dpf_prep_op.log" 2>/dev/null || true
  exit 1
fi

# 5a. Negative control: directory swapped for a symlink (rc=1) at prepare_tree_removal's identity check still refuses with exit 1.
van_dpf_sym_dir="$MOCK_HOME/.cache/prep_swap_sym"
van_dpf_sym_canary="$OUTSIDE_DIR/prep_swap_sym_canary"
van_dpf_sym_saved="$TEST_ENV_DIR/prep_swap_sym_saved"
mkdir -p "$van_dpf_sym_dir" "$van_dpf_sym_canary"
printf 'keep-canary\n' > "$van_dpf_sym_canary/secret.txt"
printf '%4096s' '' > "$van_dpf_sym_dir/orig.bin"
chmod 0555 "$van_dpf_sym_canary"
cat > "$TEST_ENV_DIR/van_dpf_sym.conf" <<'EOF'
safe|Prep Swap Sym|$HOME/.cache/prep_swap_sym|dir swapped for symlink in prepare_tree_removal|0||
EOF
rm -f "$van_dpf_report"
cat > "$TEST_ENV_DIR/bin/bash" <<EOF
#!$van_dpf_bash
if [[ "\${1:-}" == "-c" && "\${3:-}" == "_" && "\${4:-}" == "$van_dpf_sym_dir" && -f "$van_dpf_report" ]]; then
  if [[ ! -f "$TEST_ENV_DIR/van_dpf_sym.seen_outer" ]]; then
    : > "$TEST_ENV_DIR/van_dpf_sym.seen_outer"
  elif [[ ! -f "$TEST_ENV_DIR/van_dpf_sym.fired" ]]; then
    : > "$TEST_ENV_DIR/van_dpf_sym.fired"
    mv -- "$van_dpf_sym_dir" "$van_dpf_sym_saved"
    ln -s "$van_dpf_sym_canary" "$van_dpf_sym_dir"
  fi
fi
exec "$van_dpf_bash" "\$@"
EOF
chmod +x "$TEST_ENV_DIR/bin/bash"
van_dpf_sym_ok=true
run_test_case "Prepare Tree Removal Refuses Symlink Swap" 1 "van_dpf_sym.log" \
  --config "$TEST_ENV_DIR/van_dpf_sym.conf" --clean --force --no-sudo --log "$MOCK_HOME/van_dpf_sym_op.log" --log-format json || van_dpf_sym_ok=false
rm -f "$TEST_ENV_DIR/bin/bash"
van_dpf_sym_mode=$(stat -c '%a' -- "$van_dpf_sym_canary" 2>/dev/null || true)
chmod 0755 "$van_dpf_sym_canary" 2>/dev/null || true
if [[ "$van_dpf_sym_ok" != true ]] \
   || [[ ! -f "$TEST_ENV_DIR/van_dpf_sym.fired" ]] \
   || [[ "$van_dpf_sym_mode" != "555" ]] \
   || ! grep -qxF 'keep-canary' "$van_dpf_sym_canary/secret.txt" \
   || [[ ! -f "$van_dpf_sym_saved/orig.bin" ]] \
   || ! grep -qF "Error: Refusing to change permissions under '$van_dpf_sym_dir': path changed since analysis." "$TEST_ENV_DIR/van_dpf_sym.log" \
   || grep -qF 'skipped: target no longer exists.' "$TEST_ENV_DIR/van_dpf_sym.log" \
   || ! grep -q '^Result: cleaned=0 skipped=0 failed=1 ' "$TEST_ENV_DIR/van_dpf_sym.log" \
   || ! grep -qF '"outcome":"failed"' "$MOCK_HOME/van_dpf_sym_op.log" \
   || grep -qF '"outcome":"success"' "$MOCK_HOME/van_dpf_sym_op.log"; then
  echo -e "${RED}FAIL: prepare_tree_removal did not refuse a directory swapped for a symlink.${NC}"
  cat "$TEST_ENV_DIR/van_dpf_sym.log" "$MOCK_HOME/van_dpf_sym_op.log" 2>/dev/null || true
  exit 1
fi
rm -f "$van_dpf_sym_dir"

# 5b. Negative control: absent directory behind a symlinked ancestor (rc=1) at prepare_tree_removal still refuses with exit 1.
van_dpf_anc_dir="$MOCK_HOME/.cache/prep_swap_anc"
van_dpf_anc_canary="$OUTSIDE_DIR/prep_swap_anc_canary"
van_dpf_anc_saved="$TEST_ENV_DIR/prep_swap_anc_saved_cache"
mkdir -p "$van_dpf_anc_dir" "$van_dpf_anc_canary"
printf '%4096s' '' > "$van_dpf_anc_dir/orig.bin"
cat > "$TEST_ENV_DIR/van_dpf_anc.conf" <<'EOF'
safe|Prep Swap Anc|$HOME/.cache/prep_swap_anc|ancestor swapped for symlink in prepare_tree_removal|0||
EOF
rm -f "$van_dpf_report"
cat > "$TEST_ENV_DIR/bin/bash" <<EOF
#!$van_dpf_bash
if [[ "\${1:-}" == "-c" && "\${3:-}" == "_" && "\${4:-}" == "$van_dpf_anc_dir" && -f "$van_dpf_report" ]]; then
  if [[ ! -f "$TEST_ENV_DIR/van_dpf_anc.seen_outer" ]]; then
    : > "$TEST_ENV_DIR/van_dpf_anc.seen_outer"
  elif [[ ! -f "$TEST_ENV_DIR/van_dpf_anc.fired" ]]; then
    : > "$TEST_ENV_DIR/van_dpf_anc.fired"
    mv -- "$MOCK_HOME/.cache" "$van_dpf_anc_saved"
    ln -s "$van_dpf_anc_canary" "$MOCK_HOME/.cache"
  fi
fi
exec "$van_dpf_bash" "\$@"
EOF
chmod +x "$TEST_ENV_DIR/bin/bash"
van_dpf_anc_ok=true
run_test_case "Prepare Tree Removal Refuses Symlinked Ancestor" 1 "van_dpf_anc.log" \
  --config "$TEST_ENV_DIR/van_dpf_anc.conf" --clean --force --no-sudo --log "$MOCK_HOME/van_dpf_anc_op.log" --log-format json || van_dpf_anc_ok=false
rm -f "$TEST_ENV_DIR/bin/bash"
if [[ -L "$MOCK_HOME/.cache" && -d "$van_dpf_anc_saved" ]]; then
  rm -f "$MOCK_HOME/.cache"
  mv -- "$van_dpf_anc_saved" "$MOCK_HOME/.cache"
fi
if [[ "$van_dpf_anc_ok" != true ]] \
   || [[ ! -f "$TEST_ENV_DIR/van_dpf_anc.fired" ]] \
   || [[ ! -f "$van_dpf_anc_dir/orig.bin" ]] \
   || ! grep -qF "Error: Refusing to change permissions under '$van_dpf_anc_dir': path changed since analysis." "$TEST_ENV_DIR/van_dpf_anc.log" \
   || grep -qF 'skipped: target no longer exists.' "$TEST_ENV_DIR/van_dpf_anc.log" \
   || ! grep -q '^Result: cleaned=0 skipped=0 failed=1 ' "$TEST_ENV_DIR/van_dpf_anc.log" \
   || ! grep -qF '"outcome":"failed"' "$MOCK_HOME/van_dpf_anc_op.log" \
   || grep -qF '"outcome":"success"' "$MOCK_HOME/van_dpf_anc_op.log"; then
  echo -e "${RED}FAIL: prepare_tree_removal did not refuse a directory absent behind a symlinked ancestor.${NC}"
  cat "$TEST_ENV_DIR/van_dpf_anc.log" "$MOCK_HOME/van_dpf_anc_op.log" 2>/dev/null || true
  exit 1
fi

# 5c. Negative control: directory replaced with a different inode (rc=3) at prepare_tree_removal still refuses with exit 1.
van_dpf_ino_dir="$MOCK_HOME/.cache/prep_swap_ino"
van_dpf_ino_saved="$TEST_ENV_DIR/prep_swap_ino_saved"
mkdir -p "$van_dpf_ino_dir"
printf '%4096s' '' > "$van_dpf_ino_dir/orig.bin"
cat > "$TEST_ENV_DIR/van_dpf_ino.conf" <<'EOF'
safe|Prep Swap Inode|$HOME/.cache/prep_swap_ino|dir replaced with different inode in prepare_tree_removal|0||
EOF
rm -f "$van_dpf_report"
cat > "$TEST_ENV_DIR/bin/bash" <<EOF
#!$van_dpf_bash
if [[ "\${1:-}" == "-c" && "\${3:-}" == "_" && "\${4:-}" == "$van_dpf_ino_dir" && -f "$van_dpf_report" ]]; then
  if [[ ! -f "$TEST_ENV_DIR/van_dpf_ino.seen_outer" ]]; then
    : > "$TEST_ENV_DIR/van_dpf_ino.seen_outer"
  elif [[ ! -f "$TEST_ENV_DIR/van_dpf_ino.fired" ]]; then
    : > "$TEST_ENV_DIR/van_dpf_ino.fired"
    mv -- "$van_dpf_ino_dir" "$van_dpf_ino_saved"
    mkdir -p "$van_dpf_ino_dir"
    printf 'replacement-inode\n' > "$van_dpf_ino_dir/new.txt"
    chmod 0555 "$van_dpf_ino_dir"
  fi
fi
exec "$van_dpf_bash" "\$@"
EOF
chmod +x "$TEST_ENV_DIR/bin/bash"
van_dpf_ino_ok=true
run_test_case "Prepare Tree Removal Refuses Replaced Inode" 1 "van_dpf_ino.log" \
  --config "$TEST_ENV_DIR/van_dpf_ino.conf" --clean --force --no-sudo --log "$MOCK_HOME/van_dpf_ino_op.log" --log-format json || van_dpf_ino_ok=false
rm -f "$TEST_ENV_DIR/bin/bash"
van_dpf_ino_mode=$(stat -c '%a' -- "$van_dpf_ino_dir" 2>/dev/null || true)
chmod 0755 "$van_dpf_ino_dir" 2>/dev/null || true
if [[ "$van_dpf_ino_ok" != true ]] \
   || [[ ! -f "$TEST_ENV_DIR/van_dpf_ino.fired" ]] \
   || [[ "$van_dpf_ino_mode" != "555" ]] \
   || ! grep -qxF 'replacement-inode' "$van_dpf_ino_dir/new.txt" \
   || [[ ! -f "$van_dpf_ino_saved/orig.bin" ]] \
   || ! grep -qF "Error: Refusing to change permissions under '$van_dpf_ino_dir': path changed since analysis." "$TEST_ENV_DIR/van_dpf_ino.log" \
   || grep -qF 'skipped: target no longer exists.' "$TEST_ENV_DIR/van_dpf_ino.log" \
   || ! grep -q '^Result: cleaned=0 skipped=0 failed=1 ' "$TEST_ENV_DIR/van_dpf_ino.log" \
   || ! grep -qF '"outcome":"failed"' "$MOCK_HOME/van_dpf_ino_op.log" \
   || grep -qF '"outcome":"success"' "$MOCK_HOME/van_dpf_ino_op.log"; then
  echo -e "${RED}FAIL: prepare_tree_removal did not refuse a directory replaced with a different inode.${NC}"
  cat "$TEST_ENV_DIR/van_dpf_ino.log" "$MOCK_HOME/van_dpf_ino_op.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: vanished permanent targets skip consistently in delete_path_full and prepare_tree_removal while symlink and inode swaps still refuse.${NC}"

echo -e "\n${BOLD}Test Case: Vanished Aged And Excluded Permanent Directories Skip Consistently At Cleanup Loop Rechecks${NC}"
setup_mock_env
van_af_report="$XDG_STATE_HOME/linux-cleaner/last-report.txt"
van_af_bash=$(command -v bash)

# 1. Unprivileged aged (MIN_AGE_DAYS=5) permanent directory vanishing between path_is_real_dir and inner recheck.
van_af_aged_in_dir="$MOCK_HOME/.cache/van_aged_inner"
mkdir -p "$van_af_aged_in_dir"
printf '%8192s' '' > "$van_af_aged_in_dir/old.bin"
touch -d "10 days ago" "$van_af_aged_in_dir/old.bin"
cat > "$TEST_ENV_DIR/van_af_aged_in.conf" <<'EOF'
safe|Aged Van Inner|$HOME/.cache/van_aged_inner|aged dir vanishes between path_is_real_dir and inner recheck|5||
EOF
rm -f "$van_af_report" "$TEST_ENV_DIR/van_af_aged_in.calls"
cat > "$TEST_ENV_DIR/bin/bash" <<EOF
#!$van_af_bash
if [[ "\${1:-}" == "-c" && "\${3:-}" == "_" && "\${4:-}" == "$van_af_aged_in_dir" && -f "$van_af_report" ]]; then
  printf 'call\n' >> "$TEST_ENV_DIR/van_af_aged_in.calls"
  if [[ ! -f "$TEST_ENV_DIR/van_af_aged_in.seen_outer" ]]; then
    : > "$TEST_ENV_DIR/van_af_aged_in.seen_outer"
  elif [[ ! -f "$TEST_ENV_DIR/van_af_aged_in.fired" ]]; then
    : > "$TEST_ENV_DIR/van_af_aged_in.fired"
    rm -rf -- "$van_af_aged_in_dir"
  fi
fi
exec "$van_af_bash" "\$@"
EOF
chmod +x "$TEST_ENV_DIR/bin/bash"
if ! run_test_case "Unprivileged Aged Dir Vanish At Inner Recheck" 0 "van_af_aged_in.log" \
       --config "$TEST_ENV_DIR/van_af_aged_in.conf" --clean --force --no-sudo --log "$MOCK_HOME/van_af_aged_in_op.log" --log-format json \
   || ! run_test_case "Unprivileged Aged Dir Vanish At Inner Recheck Report JSON" 0 "van_af_aged_in_report.json" \
       --report --json; then
  rm -f "$TEST_ENV_DIR/bin/bash"
  exit 1
fi
rm -f "$TEST_ENV_DIR/bin/bash"
if [[ ! -f "$TEST_ENV_DIR/van_af_aged_in.fired" ]] \
   || [[ "$(wc -l < "$TEST_ENV_DIR/van_af_aged_in.calls")" -ne 2 ]] \
   || ! grep -qF 'Cleaning filtered files in Aged Van Inner...' "$TEST_ENV_DIR/van_af_aged_in.log" \
   || ! grep -qF '[SKIP] Aged Van Inner: skipped: target no longer exists.' "$TEST_ENV_DIR/van_af_aged_in.log" \
   || grep -qF 'Refusing to clean' "$TEST_ENV_DIR/van_af_aged_in.log" \
   || ! grep -q '^Result: cleaned=0 skipped=1 failed=0 ' "$TEST_ENV_DIR/van_af_aged_in.log" \
   || ! grep -qF 'Accounted bytes: quarantined=0 permanent=0' "$TEST_ENV_DIR/van_af_aged_in.log" \
   || [[ -s "$MOCK_HOME/van_af_aged_in_op.log" ]] \
   || ! python3 - "$TEST_ENV_DIR/van_af_aged_in_report.json" <<'PY'
import json, sys
rep = json.load(open(sys.argv[1]))
assert rep["cleaned"] == 0 and rep["skipped"] == 1 and rep["failed"] == 0, rep
assert rep["permanent_bytes"] == 0 and rep["quarantined_bytes"] == 0, rep
PY
then
  echo -e "${RED}FAIL: unprivileged aged permanent directory vanish at inner recheck did not skip cleanly.${NC}"
  cat "$TEST_ENV_DIR/van_af_aged_in.log" "$TEST_ENV_DIR/van_af_aged_in_report.json" "$MOCK_HOME/van_af_aged_in_op.log" 2>/dev/null || true
  exit 1
fi

# 2. Unprivileged excluded (exclude:keep.txt) permanent directory vanishing between path_is_real_dir and inner recheck.
van_af_excl_in_dir="$MOCK_HOME/.cache/van_excl_inner"
mkdir -p "$van_af_excl_in_dir"
printf 'keep-me\n' > "$van_af_excl_in_dir/keep.txt"
printf '%8192s' '' > "$van_af_excl_in_dir/drop.bin"
cat > "$TEST_ENV_DIR/van_af_excl_in.conf" <<'EOF'
safe|Excl Van Inner|$HOME/.cache/van_excl_inner|excluded dir vanishes between path_is_real_dir and inner recheck|0||exclude:keep.txt
EOF
rm -f "$van_af_report" "$TEST_ENV_DIR/van_af_excl_in.calls"
cat > "$TEST_ENV_DIR/bin/bash" <<EOF
#!$van_af_bash
if [[ "\${1:-}" == "-c" && "\${3:-}" == "_" && "\${4:-}" == "$van_af_excl_in_dir" && -f "$van_af_report" ]]; then
  printf 'call\n' >> "$TEST_ENV_DIR/van_af_excl_in.calls"
  if [[ ! -f "$TEST_ENV_DIR/van_af_excl_in.seen_outer" ]]; then
    : > "$TEST_ENV_DIR/van_af_excl_in.seen_outer"
  elif [[ ! -f "$TEST_ENV_DIR/van_af_excl_in.fired" ]]; then
    : > "$TEST_ENV_DIR/van_af_excl_in.fired"
    rm -rf -- "$van_af_excl_in_dir"
  fi
fi
exec "$van_af_bash" "\$@"
EOF
chmod +x "$TEST_ENV_DIR/bin/bash"
if ! run_test_case "Unprivileged Excluded Dir Vanish At Inner Recheck" 0 "van_af_excl_in.log" \
       --config "$TEST_ENV_DIR/van_af_excl_in.conf" --clean --force --no-sudo --log "$MOCK_HOME/van_af_excl_in_op.log" --log-format json \
   || ! run_test_case "Unprivileged Excluded Dir Vanish At Inner Recheck Report JSON" 0 "van_af_excl_in_report.json" \
       --report --json; then
  rm -f "$TEST_ENV_DIR/bin/bash"
  exit 1
fi
rm -f "$TEST_ENV_DIR/bin/bash"
if [[ ! -f "$TEST_ENV_DIR/van_af_excl_in.fired" ]] \
   || [[ "$(wc -l < "$TEST_ENV_DIR/van_af_excl_in.calls")" -ne 2 ]] \
   || ! grep -qF 'Cleaning filtered files in Excl Van Inner...' "$TEST_ENV_DIR/van_af_excl_in.log" \
   || ! grep -qF '[SKIP] Excl Van Inner: skipped: target no longer exists.' "$TEST_ENV_DIR/van_af_excl_in.log" \
   || grep -qF 'Refusing to clean' "$TEST_ENV_DIR/van_af_excl_in.log" \
   || ! grep -q '^Result: cleaned=0 skipped=1 failed=0 ' "$TEST_ENV_DIR/van_af_excl_in.log" \
   || ! grep -qF 'Accounted bytes: quarantined=0 permanent=0' "$TEST_ENV_DIR/van_af_excl_in.log" \
   || [[ -s "$MOCK_HOME/van_af_excl_in_op.log" ]] \
   || ! python3 - "$TEST_ENV_DIR/van_af_excl_in_report.json" <<'PY'
import json, sys
rep = json.load(open(sys.argv[1]))
assert rep["cleaned"] == 0 and rep["skipped"] == 1 and rep["failed"] == 0, rep
assert rep["permanent_bytes"] == 0 and rep["quarantined_bytes"] == 0, rep
PY
then
  echo -e "${RED}FAIL: unprivileged excluded permanent directory vanish at inner recheck did not skip cleanly.${NC}"
  cat "$TEST_ENV_DIR/van_af_excl_in.log" "$TEST_ENV_DIR/van_af_excl_in_report.json" "$MOCK_HOME/van_af_excl_in_op.log" 2>/dev/null || true
  exit 1
fi

# 3. Unprivileged aged permanent directory vanishing before the outer post-confirmation recheck.
van_af_aged_out_dir="$MOCK_HOME/.cache/van_aged_outer"
mkdir -p "$van_af_aged_out_dir"
printf '%8192s' '' > "$van_af_aged_out_dir/old.bin"
touch -d "10 days ago" "$van_af_aged_out_dir/old.bin"
cat > "$TEST_ENV_DIR/van_af_aged_out.conf" <<'EOF'
safe|Aged Van Outer|$HOME/.cache/van_aged_outer|aged dir vanishes before outer recheck|5||
EOF
rm -f "$van_af_report" "$TEST_ENV_DIR/van_af_aged_out.calls"
cat > "$TEST_ENV_DIR/bin/bash" <<EOF
#!$van_af_bash
if [[ "\${1:-}" == "-c" && "\${3:-}" == "_" && "\${4:-}" == "$van_af_aged_out_dir" && -f "$van_af_report" ]]; then
  printf 'call\n' >> "$TEST_ENV_DIR/van_af_aged_out.calls"
  if [[ ! -f "$TEST_ENV_DIR/van_af_aged_out.fired" ]]; then
    : > "$TEST_ENV_DIR/van_af_aged_out.fired"
    rm -rf -- "$van_af_aged_out_dir"
  fi
fi
exec "$van_af_bash" "\$@"
EOF
chmod +x "$TEST_ENV_DIR/bin/bash"
if ! run_test_case "Unprivileged Aged Dir Vanish Before Outer Recheck" 0 "van_af_aged_out.log" \
       --config "$TEST_ENV_DIR/van_af_aged_out.conf" --clean --force --no-sudo --log "$MOCK_HOME/van_af_aged_out_op.log" --log-format json \
   || ! run_test_case "Unprivileged Aged Dir Vanish Before Outer Recheck Report JSON" 0 "van_af_aged_out_report.json" \
       --report --json; then
  rm -f "$TEST_ENV_DIR/bin/bash"
  exit 1
fi
rm -f "$TEST_ENV_DIR/bin/bash"
if [[ ! -f "$TEST_ENV_DIR/van_af_aged_out.fired" ]] \
   || [[ "$(wc -l < "$TEST_ENV_DIR/van_af_aged_out.calls")" -ne 1 ]] \
   || ! grep -qF '[SKIP] Aged Van Outer: skipped: target no longer exists.' "$TEST_ENV_DIR/van_af_aged_out.log" \
   || grep -qF 'skipped: path changed since analysis.' "$TEST_ENV_DIR/van_af_aged_out.log" \
   || grep -qF 'Cleaning filtered files' "$TEST_ENV_DIR/van_af_aged_out.log" \
   || ! grep -q '^Result: cleaned=0 skipped=1 failed=0 ' "$TEST_ENV_DIR/van_af_aged_out.log" \
   || ! grep -qF 'Accounted bytes: quarantined=0 permanent=0' "$TEST_ENV_DIR/van_af_aged_out.log" \
   || [[ -s "$MOCK_HOME/van_af_aged_out_op.log" ]] \
   || ! python3 - "$TEST_ENV_DIR/van_af_aged_out_report.json" <<'PY'
import json, sys
rep = json.load(open(sys.argv[1]))
assert rep["cleaned"] == 0 and rep["skipped"] == 1 and rep["failed"] == 0, rep
assert rep["permanent_bytes"] == 0 and rep["quarantined_bytes"] == 0, rep
PY
then
  echo -e "${RED}FAIL: unprivileged aged permanent directory vanish before outer recheck did not skip as target no longer exists.${NC}"
  cat "$TEST_ENV_DIR/van_af_aged_out.log" "$TEST_ENV_DIR/van_af_aged_out_report.json" "$MOCK_HOME/van_af_aged_out_op.log" 2>/dev/null || true
  exit 1
fi

# 4. Unprivileged excluded permanent directory vanishing before the outer post-confirmation recheck.
van_af_excl_out_dir="$MOCK_HOME/.cache/van_excl_outer"
mkdir -p "$van_af_excl_out_dir"
printf 'keep-me\n' > "$van_af_excl_out_dir/keep.txt"
printf '%8192s' '' > "$van_af_excl_out_dir/drop.bin"
cat > "$TEST_ENV_DIR/van_af_excl_out.conf" <<'EOF'
safe|Excl Van Outer|$HOME/.cache/van_excl_outer|excluded dir vanishes before outer recheck|0||exclude:keep.txt
EOF
rm -f "$van_af_report" "$TEST_ENV_DIR/van_af_excl_out.calls"
cat > "$TEST_ENV_DIR/bin/bash" <<EOF
#!$van_af_bash
if [[ "\${1:-}" == "-c" && "\${3:-}" == "_" && "\${4:-}" == "$van_af_excl_out_dir" && -f "$van_af_report" ]]; then
  printf 'call\n' >> "$TEST_ENV_DIR/van_af_excl_out.calls"
  if [[ ! -f "$TEST_ENV_DIR/van_af_excl_out.fired" ]]; then
    : > "$TEST_ENV_DIR/van_af_excl_out.fired"
    rm -rf -- "$van_af_excl_out_dir"
  fi
fi
exec "$van_af_bash" "\$@"
EOF
chmod +x "$TEST_ENV_DIR/bin/bash"
if ! run_test_case "Unprivileged Excluded Dir Vanish Before Outer Recheck" 0 "van_af_excl_out.log" \
       --config "$TEST_ENV_DIR/van_af_excl_out.conf" --clean --force --no-sudo --log "$MOCK_HOME/van_af_excl_out_op.log" --log-format json \
   || ! run_test_case "Unprivileged Excluded Dir Vanish Before Outer Recheck Report JSON" 0 "van_af_excl_out_report.json" \
       --report --json; then
  rm -f "$TEST_ENV_DIR/bin/bash"
  exit 1
fi
rm -f "$TEST_ENV_DIR/bin/bash"
if [[ ! -f "$TEST_ENV_DIR/van_af_excl_out.fired" ]] \
   || [[ "$(wc -l < "$TEST_ENV_DIR/van_af_excl_out.calls")" -ne 1 ]] \
   || ! grep -qF '[SKIP] Excl Van Outer: skipped: target no longer exists.' "$TEST_ENV_DIR/van_af_excl_out.log" \
   || grep -qF 'skipped: path changed since analysis.' "$TEST_ENV_DIR/van_af_excl_out.log" \
   || grep -qF 'Cleaning filtered files' "$TEST_ENV_DIR/van_af_excl_out.log" \
   || ! grep -q '^Result: cleaned=0 skipped=1 failed=0 ' "$TEST_ENV_DIR/van_af_excl_out.log" \
   || ! grep -qF 'Accounted bytes: quarantined=0 permanent=0' "$TEST_ENV_DIR/van_af_excl_out.log" \
   || [[ -s "$MOCK_HOME/van_af_excl_out_op.log" ]] \
   || ! python3 - "$TEST_ENV_DIR/van_af_excl_out_report.json" <<'PY'
import json, sys
rep = json.load(open(sys.argv[1]))
assert rep["cleaned"] == 0 and rep["skipped"] == 1 and rep["failed"] == 0, rep
assert rep["permanent_bytes"] == 0 and rep["quarantined_bytes"] == 0, rep
PY
then
  echo -e "${RED}FAIL: unprivileged excluded permanent directory vanish before outer recheck did not skip as target no longer exists.${NC}"
  cat "$TEST_ENV_DIR/van_af_excl_out.log" "$TEST_ENV_DIR/van_af_excl_out_report.json" "$MOCK_HOME/van_af_excl_out_op.log" 2>/dev/null || true
  exit 1
fi

# 4b. Negative control: unprivileged quarantine (--trash) aged directory vanishing before the outer recheck keeps 'path changed since analysis'.
van_af_q_out_dir="$MOCK_HOME/.cache/van_aged_q_outer"
mkdir -p "$van_af_q_out_dir"
printf '%8192s' '' > "$van_af_q_out_dir/old.bin"
touch -d "10 days ago" "$van_af_q_out_dir/old.bin"
cat > "$TEST_ENV_DIR/van_af_q_out.conf" <<'EOF'
safe|Aged Q Van Outer|$HOME/.cache/van_aged_q_outer|quarantine aged dir vanishes before outer recheck|5||
EOF
rm -f "$van_af_report"
cat > "$TEST_ENV_DIR/bin/bash" <<EOF
#!$van_af_bash
if [[ "\${1:-}" == "-c" && "\${3:-}" == "_" && "\${4:-}" == "$van_af_q_out_dir" && -f "$van_af_report" && ! -f "$TEST_ENV_DIR/van_af_q_out.fired" ]]; then
  : > "$TEST_ENV_DIR/van_af_q_out.fired"
  rm -rf -- "$van_af_q_out_dir"
fi
exec "$van_af_bash" "\$@"
EOF
chmod +x "$TEST_ENV_DIR/bin/bash"
if ! run_test_case "Unprivileged Quarantine Aged Dir Vanish Keeps Outer Label" 0 "van_af_q_out.log" \
       --config "$TEST_ENV_DIR/van_af_q_out.conf" --trash --clean --force --no-sudo --log "$MOCK_HOME/van_af_q_out_op.log" --log-format json; then
  rm -f "$TEST_ENV_DIR/bin/bash"
  exit 1
fi
rm -f "$TEST_ENV_DIR/bin/bash"
if [[ ! -f "$TEST_ENV_DIR/van_af_q_out.fired" ]] \
   || ! grep -qF '[SKIP] Aged Q Van Outer: skipped: path changed since analysis.' "$TEST_ENV_DIR/van_af_q_out.log" \
   || grep -qF 'skipped: target no longer exists.' "$TEST_ENV_DIR/van_af_q_out.log" \
   || ! grep -q '^Result: cleaned=0 skipped=1 failed=0 ' "$TEST_ENV_DIR/van_af_q_out.log" \
   || [[ -s "$MOCK_HOME/van_af_q_out_op.log" ]]; then
  echo -e "${RED}FAIL: unprivileged quarantine aged directory vanish changed outer recheck behavior.${NC}"
  cat "$TEST_ENV_DIR/van_af_q_out.log" "$MOCK_HOME/van_af_q_out_op.log" 2>/dev/null || true
  exit 1
fi

# 5. Privileged aged permanent directories vanishing before the outer recheck and at the inner recheck.
if [[ "$EUID" -ne 0 ]]; then
  # 5a. Privileged aged permanent directory vanishing before the outer recheck.
  van_af_priv_out_dir="$MOCK_HOME/.cache/van_priv_aged_outer"
  mkdir -p "$van_af_priv_out_dir"
  printf '%8192s' '' > "$van_af_priv_out_dir/old.bin"
  touch -d "10 days ago" "$van_af_priv_out_dir/old.bin"
  chmod 000 "$van_af_priv_out_dir"
  cat > "$TEST_ENV_DIR/van_af_priv_out.conf" <<'EOF'
safe|Priv Aged Van Outer|$HOME/.cache/van_priv_aged_outer|privileged aged dir vanishes before outer recheck|5||
EOF
  van_af_priv_out_sudo="$TEST_ENV_DIR/van_af_priv_out.sudo"
  : > "$van_af_priv_out_sudo"
  rm -f "$van_af_report"
  cat > "$TEST_ENV_DIR/hook_van_af_priv_out.sh" <<EOF
#!$van_af_bash
if [[ "\${1:-}" == "bash" && "\${2:-}" == "-c" && "\${4:-}" == "_" && "\${5:-}" == "$van_af_priv_out_dir" && -f "$van_af_report" && ! -f "$TEST_ENV_DIR/van_af_priv_out.fired" ]]; then
  : > "$TEST_ENV_DIR/van_af_priv_out.fired"
  chmod 755 "$van_af_priv_out_dir" 2>/dev/null || true
  rm -rf -- "$van_af_priv_out_dir"
fi
EOF
  chmod +x "$TEST_ENV_DIR/hook_van_af_priv_out.sh"
  van_af_priv_out_ok=true
  MOCK_SUDO_UNLOCK_PATH="$van_af_priv_out_dir" MOCK_SUDO_LOG="$van_af_priv_out_sudo" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_van_af_priv_out.sh" \
    run_test_case "Privileged Aged Dir Vanish Before Outer Recheck" 0 "van_af_priv_out.log" \
      --config "$TEST_ENV_DIR/van_af_priv_out.conf" --clean --force --log "$MOCK_HOME/van_af_priv_out_op.log" --log-format json \
    && run_test_case "Privileged Aged Dir Vanish Before Outer Recheck Report JSON" 0 "van_af_priv_out_report.json" \
      --report --json || van_af_priv_out_ok=false
  chmod 755 "$van_af_priv_out_dir" 2>/dev/null || true
  if [[ "$van_af_priv_out_ok" != true ]] \
     || [[ ! -f "$TEST_ENV_DIR/van_af_priv_out.fired" ]] \
     || ! grep -qF '[SKIP] Priv Aged Van Outer: skipped: target no longer exists.' "$TEST_ENV_DIR/van_af_priv_out.log" \
     || grep -qF "Error: Skipping 'Priv Aged Van Outer'" "$TEST_ENV_DIR/van_af_priv_out.log" \
     || grep -qF 'path changed since analysis' "$TEST_ENV_DIR/van_af_priv_out.log" \
     || grep -qE '^rm | -delete' "$van_af_priv_out_sudo" \
     || ! grep -q '^Result: cleaned=0 skipped=1 failed=0 ' "$TEST_ENV_DIR/van_af_priv_out.log" \
     || ! grep -qF 'Accounted bytes: quarantined=0 permanent=0' "$TEST_ENV_DIR/van_af_priv_out.log" \
     || [[ -s "$MOCK_HOME/van_af_priv_out_op.log" ]] \
     || ! python3 - "$TEST_ENV_DIR/van_af_priv_out_report.json" <<'PY'
import json, sys
rep = json.load(open(sys.argv[1]))
assert rep["cleaned"] == 0 and rep["skipped"] == 1 and rep["failed"] == 0, rep
assert rep["permanent_bytes"] == 0 and rep["quarantined_bytes"] == 0, rep
PY
  then
    echo -e "${RED}FAIL: privileged aged permanent directory vanish before outer recheck did not skip cleanly.${NC}"
    cat "$TEST_ENV_DIR/van_af_priv_out.log" "$TEST_ENV_DIR/van_af_priv_out_report.json" "$MOCK_HOME/van_af_priv_out_op.log" "$van_af_priv_out_sudo" 2>/dev/null || true
    exit 1
  fi

  # 5b. Privileged aged permanent directory vanishing between path_is_real_dir and inner recheck.
  van_af_priv_in_dir="$MOCK_HOME/.cache/van_priv_aged_inner"
  mkdir -p "$van_af_priv_in_dir"
  printf '%8192s' '' > "$van_af_priv_in_dir/old.bin"
  touch -d "10 days ago" "$van_af_priv_in_dir/old.bin"
  chmod 000 "$van_af_priv_in_dir"
  cat > "$TEST_ENV_DIR/van_af_priv_in.conf" <<'EOF'
safe|Priv Aged Van Inner|$HOME/.cache/van_priv_aged_inner|privileged aged dir vanishes at inner recheck|5||
EOF
  van_af_priv_in_sudo="$TEST_ENV_DIR/van_af_priv_in.sudo"
  : > "$van_af_priv_in_sudo"
  rm -f "$van_af_report"
  cat > "$TEST_ENV_DIR/hook_van_af_priv_in.sh" <<EOF
#!$van_af_bash
if [[ "\${1:-}" == "bash" && "\${2:-}" == "-c" && "\${4:-}" == "_" && "\${5:-}" == "$van_af_priv_in_dir" && -f "$van_af_report" ]]; then
  if [[ ! -f "$TEST_ENV_DIR/van_af_priv_in.seen_outer" ]]; then
    : > "$TEST_ENV_DIR/van_af_priv_in.seen_outer"
  elif [[ ! -f "$TEST_ENV_DIR/van_af_priv_in.fired" ]]; then
    : > "$TEST_ENV_DIR/van_af_priv_in.fired"
    chmod 755 "$van_af_priv_in_dir" 2>/dev/null || true
    rm -rf -- "$van_af_priv_in_dir"
  fi
fi
EOF
  chmod +x "$TEST_ENV_DIR/hook_van_af_priv_in.sh"
  van_af_priv_in_ok=true
  MOCK_SUDO_UNLOCK_PATH="$van_af_priv_in_dir" MOCK_SUDO_LOG="$van_af_priv_in_sudo" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_van_af_priv_in.sh" \
    run_test_case "Privileged Aged Dir Vanish At Inner Recheck" 0 "van_af_priv_in.log" \
      --config "$TEST_ENV_DIR/van_af_priv_in.conf" --clean --force --log "$MOCK_HOME/van_af_priv_in_op.log" --log-format json \
    && run_test_case "Privileged Aged Dir Vanish At Inner Recheck Report JSON" 0 "van_af_priv_in_report.json" \
      --report --json || van_af_priv_in_ok=false
  chmod 755 "$van_af_priv_in_dir" 2>/dev/null || true
  if [[ "$van_af_priv_in_ok" != true ]] \
     || [[ ! -f "$TEST_ENV_DIR/van_af_priv_in.fired" ]] \
     || ! grep -qF 'Cleaning filtered files in Priv Aged Van Inner with sudo...' "$TEST_ENV_DIR/van_af_priv_in.log" \
     || ! grep -qF '[SKIP] Priv Aged Van Inner: skipped: target no longer exists.' "$TEST_ENV_DIR/van_af_priv_in.log" \
     || grep -qF 'Refusing to clean' "$TEST_ENV_DIR/van_af_priv_in.log" \
     || grep -qE '^rm | -delete' "$van_af_priv_in_sudo" \
     || ! grep -q '^Result: cleaned=0 skipped=1 failed=0 ' "$TEST_ENV_DIR/van_af_priv_in.log" \
     || ! grep -qF 'Accounted bytes: quarantined=0 permanent=0' "$TEST_ENV_DIR/van_af_priv_in.log" \
     || [[ -s "$MOCK_HOME/van_af_priv_in_op.log" ]] \
     || ! python3 - "$TEST_ENV_DIR/van_af_priv_in_report.json" <<'PY'
import json, sys
rep = json.load(open(sys.argv[1]))
assert rep["cleaned"] == 0 and rep["skipped"] == 1 and rep["failed"] == 0, rep
assert rep["permanent_bytes"] == 0 and rep["quarantined_bytes"] == 0, rep
PY
  then
    echo -e "${RED}FAIL: privileged aged permanent directory vanish at inner recheck did not skip cleanly.${NC}"
    cat "$TEST_ENV_DIR/van_af_priv_in.log" "$TEST_ENV_DIR/van_af_priv_in_report.json" "$MOCK_HOME/van_af_priv_in_op.log" "$van_af_priv_in_sudo" 2>/dev/null || true
    exit 1
  fi

  # 5c. Privileged excluded permanent directory vanishing before the outer recheck.
  van_af_priv_excl_out_dir="$MOCK_HOME/.cache/van_priv_excl_outer"
  mkdir -p "$van_af_priv_excl_out_dir"
  printf 'keep-me\n' > "$van_af_priv_excl_out_dir/keep.txt"
  printf '%8192s' '' > "$van_af_priv_excl_out_dir/drop.bin"
  chmod 000 "$van_af_priv_excl_out_dir"
  cat > "$TEST_ENV_DIR/van_af_priv_excl_out.conf" <<'EOF'
safe|Priv Excl Van Outer|$HOME/.cache/van_priv_excl_outer|privileged excluded dir vanishes before outer recheck|0||exclude:keep.txt
EOF
  van_af_priv_excl_out_sudo="$TEST_ENV_DIR/van_af_priv_excl_out.sudo"
  : > "$van_af_priv_excl_out_sudo"
  rm -f "$van_af_report"
  cat > "$TEST_ENV_DIR/hook_van_af_priv_excl_out.sh" <<EOF
#!$van_af_bash
if [[ "\${1:-}" == "bash" && "\${2:-}" == "-c" && "\${4:-}" == "_" && "\${5:-}" == "$van_af_priv_excl_out_dir" && -f "$van_af_report" && ! -f "$TEST_ENV_DIR/van_af_priv_excl_out.fired" ]]; then
  : > "$TEST_ENV_DIR/van_af_priv_excl_out.fired"
  chmod 755 "$van_af_priv_excl_out_dir" 2>/dev/null || true
  rm -rf -- "$van_af_priv_excl_out_dir"
fi
EOF
  chmod +x "$TEST_ENV_DIR/hook_van_af_priv_excl_out.sh"
  van_af_priv_excl_out_ok=true
  MOCK_SUDO_UNLOCK_PATH="$van_af_priv_excl_out_dir" MOCK_SUDO_LOG="$van_af_priv_excl_out_sudo" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_van_af_priv_excl_out.sh" \
    run_test_case "Privileged Excluded Dir Vanish Before Outer Recheck" 0 "van_af_priv_excl_out.log" \
      --config "$TEST_ENV_DIR/van_af_priv_excl_out.conf" --clean --force --log "$MOCK_HOME/van_af_priv_excl_out_op.log" --log-format json \
    && run_test_case "Privileged Excluded Dir Vanish Before Outer Recheck Report JSON" 0 "van_af_priv_excl_out_report.json" \
      --report --json || van_af_priv_excl_out_ok=false
  chmod 755 "$van_af_priv_excl_out_dir" 2>/dev/null || true
  if [[ "$van_af_priv_excl_out_ok" != true ]] \
     || [[ ! -f "$TEST_ENV_DIR/van_af_priv_excl_out.fired" ]] \
     || ! grep -qF '[SKIP] Priv Excl Van Outer: skipped: target no longer exists.' "$TEST_ENV_DIR/van_af_priv_excl_out.log" \
     || grep -qF "Error: Skipping 'Priv Excl Van Outer'" "$TEST_ENV_DIR/van_af_priv_excl_out.log" \
     || grep -qF 'path changed since analysis' "$TEST_ENV_DIR/van_af_priv_excl_out.log" \
     || grep -qE '^rm | -delete' "$van_af_priv_excl_out_sudo" \
     || ! grep -q '^Result: cleaned=0 skipped=1 failed=0 ' "$TEST_ENV_DIR/van_af_priv_excl_out.log" \
     || ! grep -qF 'Accounted bytes: quarantined=0 permanent=0' "$TEST_ENV_DIR/van_af_priv_excl_out.log" \
     || [[ -s "$MOCK_HOME/van_af_priv_excl_out_op.log" ]] \
     || ! python3 - "$TEST_ENV_DIR/van_af_priv_excl_out_report.json" <<'PY'
import json, sys
rep = json.load(open(sys.argv[1]))
assert rep["cleaned"] == 0 and rep["skipped"] == 1 and rep["failed"] == 0, rep
assert rep["permanent_bytes"] == 0 and rep["quarantined_bytes"] == 0, rep
PY
  then
    echo -e "${RED}FAIL: privileged excluded permanent directory vanish before outer recheck did not skip cleanly.${NC}"
    cat "$TEST_ENV_DIR/van_af_priv_excl_out.log" "$TEST_ENV_DIR/van_af_priv_excl_out_report.json" "$MOCK_HOME/van_af_priv_excl_out_op.log" "$van_af_priv_excl_out_sudo" 2>/dev/null || true
    exit 1
  fi

  # 5d. Privileged excluded permanent directory vanishing between path_is_real_dir and inner recheck.
  van_af_priv_excl_in_dir="$MOCK_HOME/.cache/van_priv_excl_inner"
  mkdir -p "$van_af_priv_excl_in_dir"
  printf 'keep-me\n' > "$van_af_priv_excl_in_dir/keep.txt"
  printf '%8192s' '' > "$van_af_priv_excl_in_dir/drop.bin"
  chmod 000 "$van_af_priv_excl_in_dir"
  cat > "$TEST_ENV_DIR/van_af_priv_excl_in.conf" <<'EOF'
safe|Priv Excl Van Inner|$HOME/.cache/van_priv_excl_inner|privileged excluded dir vanishes at inner recheck|0||exclude:keep.txt
EOF
  van_af_priv_excl_in_sudo="$TEST_ENV_DIR/van_af_priv_excl_in.sudo"
  : > "$van_af_priv_excl_in_sudo"
  rm -f "$van_af_report"
  cat > "$TEST_ENV_DIR/hook_van_af_priv_excl_in.sh" <<EOF
#!$van_af_bash
if [[ "\${1:-}" == "bash" && "\${2:-}" == "-c" && "\${4:-}" == "_" && "\${5:-}" == "$van_af_priv_excl_in_dir" && -f "$van_af_report" ]]; then
  if [[ ! -f "$TEST_ENV_DIR/van_af_priv_excl_in.seen_outer" ]]; then
    : > "$TEST_ENV_DIR/van_af_priv_excl_in.seen_outer"
  elif [[ ! -f "$TEST_ENV_DIR/van_af_priv_excl_in.fired" ]]; then
    : > "$TEST_ENV_DIR/van_af_priv_excl_in.fired"
    chmod 755 "$van_af_priv_excl_in_dir" 2>/dev/null || true
    rm -rf -- "$van_af_priv_excl_in_dir"
  fi
fi
EOF
  chmod +x "$TEST_ENV_DIR/hook_van_af_priv_excl_in.sh"
  van_af_priv_excl_in_ok=true
  MOCK_SUDO_UNLOCK_PATH="$van_af_priv_excl_in_dir" MOCK_SUDO_LOG="$van_af_priv_excl_in_sudo" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_van_af_priv_excl_in.sh" \
    run_test_case "Privileged Excluded Dir Vanish At Inner Recheck" 0 "van_af_priv_excl_in.log" \
      --config "$TEST_ENV_DIR/van_af_priv_excl_in.conf" --clean --force --log "$MOCK_HOME/van_af_priv_excl_in_op.log" --log-format json \
    && run_test_case "Privileged Excluded Dir Vanish At Inner Recheck Report JSON" 0 "van_af_priv_excl_in_report.json" \
      --report --json || van_af_priv_excl_in_ok=false
  chmod 755 "$van_af_priv_excl_in_dir" 2>/dev/null || true
  if [[ "$van_af_priv_excl_in_ok" != true ]] \
     || [[ ! -f "$TEST_ENV_DIR/van_af_priv_excl_in.fired" ]] \
     || ! grep -qF 'Cleaning filtered files in Priv Excl Van Inner with sudo...' "$TEST_ENV_DIR/van_af_priv_excl_in.log" \
     || ! grep -qF '[SKIP] Priv Excl Van Inner: skipped: target no longer exists.' "$TEST_ENV_DIR/van_af_priv_excl_in.log" \
     || grep -qF 'Refusing to clean' "$TEST_ENV_DIR/van_af_priv_excl_in.log" \
     || grep -qE '^rm | -delete' "$van_af_priv_excl_in_sudo" \
     || ! grep -q '^Result: cleaned=0 skipped=1 failed=0 ' "$TEST_ENV_DIR/van_af_priv_excl_in.log" \
     || ! grep -qF 'Accounted bytes: quarantined=0 permanent=0' "$TEST_ENV_DIR/van_af_priv_excl_in.log" \
     || [[ -s "$MOCK_HOME/van_af_priv_excl_in_op.log" ]] \
     || ! python3 - "$TEST_ENV_DIR/van_af_priv_excl_in_report.json" <<'PY'
import json, sys
rep = json.load(open(sys.argv[1]))
assert rep["cleaned"] == 0 and rep["skipped"] == 1 and rep["failed"] == 0, rep
assert rep["permanent_bytes"] == 0 and rep["quarantined_bytes"] == 0, rep
PY
  then
    echo -e "${RED}FAIL: privileged excluded permanent directory vanish at inner recheck did not skip cleanly.${NC}"
    cat "$TEST_ENV_DIR/van_af_priv_excl_in.log" "$TEST_ENV_DIR/van_af_priv_excl_in_report.json" "$MOCK_HOME/van_af_priv_excl_in_op.log" "$van_af_priv_excl_in_sudo" 2>/dev/null || true
    exit 1
  fi

  # 5e. Negative control: privileged quarantine (--trash) aged directory vanishing before the outer recheck still fails as path changed.
  van_af_priv_q_dir="$MOCK_HOME/.cache/van_priv_aged_q_outer"
  mkdir -p "$van_af_priv_q_dir"
  printf '%8192s' '' > "$van_af_priv_q_dir/old.bin"
  touch -d "10 days ago" "$van_af_priv_q_dir/old.bin"
  chmod 000 "$van_af_priv_q_dir"
  cat > "$TEST_ENV_DIR/van_af_priv_q.conf" <<'EOF'
safe|Priv Aged Q Outer|$HOME/.cache/van_priv_aged_q_outer|privileged quarantine aged dir vanishes before outer recheck|5||
EOF
  rm -f "$van_af_report"
  cat > "$TEST_ENV_DIR/hook_van_af_priv_q.sh" <<EOF
#!$van_af_bash
if [[ "\${1:-}" == "bash" && "\${2:-}" == "-c" && "\${4:-}" == "_" && "\${5:-}" == "$van_af_priv_q_dir" && -f "$van_af_report" && ! -f "$TEST_ENV_DIR/van_af_priv_q.fired" ]]; then
  : > "$TEST_ENV_DIR/van_af_priv_q.fired"
  chmod 755 "$van_af_priv_q_dir" 2>/dev/null || true
  rm -rf -- "$van_af_priv_q_dir"
fi
EOF
  chmod +x "$TEST_ENV_DIR/hook_van_af_priv_q.sh"
  van_af_priv_q_ok=true
  MOCK_SUDO_UNLOCK_PATH="$van_af_priv_q_dir" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_van_af_priv_q.sh" \
    run_test_case "Privileged Quarantine Aged Dir Vanish Keeps Outer Failure" 1 "van_af_priv_q.log" \
      --config "$TEST_ENV_DIR/van_af_priv_q.conf" --trash --clean --force --log "$MOCK_HOME/van_af_priv_q_op.log" --log-format json || van_af_priv_q_ok=false
  chmod 755 "$van_af_priv_q_dir" 2>/dev/null || true
  if [[ "$van_af_priv_q_ok" != true ]] \
     || [[ ! -f "$TEST_ENV_DIR/van_af_priv_q.fired" ]] \
     || ! grep -qF "Error: Skipping 'Priv Aged Q Outer' ('$van_af_priv_q_dir'): path changed since analysis; left in place." "$TEST_ENV_DIR/van_af_priv_q.log" \
     || grep -qF 'skipped: target no longer exists.' "$TEST_ENV_DIR/van_af_priv_q.log" \
     || ! grep -q '^Result: cleaned=0 skipped=0 failed=1 ' "$TEST_ENV_DIR/van_af_priv_q.log" \
     || ! grep -qF '"outcome":"failed"' "$MOCK_HOME/van_af_priv_q_op.log"; then
    echo -e "${RED}FAIL: privileged quarantine aged directory vanish changed outer recheck behavior.${NC}"
    cat "$TEST_ENV_DIR/van_af_priv_q.log" "$MOCK_HOME/van_af_priv_q_op.log" 2>/dev/null || true
    exit 1
  fi
fi

# 6a. Negative control: aged permanent directory swapped for a symlink (rc=1) at inner recheck refuses with exit 1.
van_af_sym_dir="$MOCK_HOME/.cache/aged_inner_swap_sym"
van_af_sym_canary="$OUTSIDE_DIR/aged_inner_swap_sym_canary"
van_af_sym_saved="$TEST_ENV_DIR/aged_inner_swap_sym_saved"
mkdir -p "$van_af_sym_dir" "$van_af_sym_canary"
printf 'keep-canary\n' > "$van_af_sym_canary/secret_old.txt"
printf '%4096s' '' > "$van_af_sym_dir/orig_old.bin"
touch -d "10 days ago" "$van_af_sym_canary/secret_old.txt" "$van_af_sym_dir/orig_old.bin"
cat > "$TEST_ENV_DIR/van_af_sym.conf" <<'EOF'
safe|Aged Inner Swap Sym|$HOME/.cache/aged_inner_swap_sym|aged dir swapped for symlink at inner recheck|5||
EOF
rm -f "$van_af_report"
cat > "$TEST_ENV_DIR/bin/bash" <<EOF
#!$van_af_bash
if [[ "\${1:-}" == "-c" && "\${3:-}" == "_" && "\${4:-}" == "$van_af_sym_dir" && -f "$van_af_report" ]]; then
  if [[ ! -f "$TEST_ENV_DIR/van_af_sym.seen_outer" ]]; then
    : > "$TEST_ENV_DIR/van_af_sym.seen_outer"
  elif [[ ! -f "$TEST_ENV_DIR/van_af_sym.fired" ]]; then
    : > "$TEST_ENV_DIR/van_af_sym.fired"
    mv -- "$van_af_sym_dir" "$van_af_sym_saved"
    ln -s "$van_af_sym_canary" "$van_af_sym_dir"
  fi
fi
exec "$van_af_bash" "\$@"
EOF
chmod +x "$TEST_ENV_DIR/bin/bash"
van_af_sym_ok=true
run_test_case "Aged Inner Recheck Refuses Symlink Swap" 1 "van_af_sym.log" \
  --config "$TEST_ENV_DIR/van_af_sym.conf" --clean --force --no-sudo --log "$MOCK_HOME/van_af_sym_op.log" --log-format json || van_af_sym_ok=false
rm -f "$TEST_ENV_DIR/bin/bash"
if [[ "$van_af_sym_ok" != true ]] \
   || [[ ! -f "$TEST_ENV_DIR/van_af_sym.fired" ]] \
   || ! grep -qxF 'keep-canary' "$van_af_sym_canary/secret_old.txt" \
   || [[ ! -f "$van_af_sym_saved/orig_old.bin" ]] \
   || ! grep -qF "Error: Refusing to clean '$van_af_sym_dir': path changed since analysis." "$TEST_ENV_DIR/van_af_sym.log" \
   || grep -qF 'skipped: target no longer exists.' "$TEST_ENV_DIR/van_af_sym.log" \
   || ! grep -q '^Result: cleaned=0 skipped=0 failed=1 ' "$TEST_ENV_DIR/van_af_sym.log" \
   || ! grep -qF '"outcome":"failed"' "$MOCK_HOME/van_af_sym_op.log" \
   || grep -qF '"outcome":"success"' "$MOCK_HOME/van_af_sym_op.log"; then
  echo -e "${RED}FAIL: aged inner recheck did not refuse a directory swapped for a symlink.${NC}"
  cat "$TEST_ENV_DIR/van_af_sym.log" "$MOCK_HOME/van_af_sym_op.log" 2>/dev/null || true
  exit 1
fi
rm -f "$van_af_sym_dir"

# 6b. Negative control: absent aged permanent directory behind a symlinked ancestor (rc=1) at inner recheck refuses with exit 1.
van_af_anc_dir="$MOCK_HOME/.cache/aged_inner_swap_anc"
van_af_anc_canary="$OUTSIDE_DIR/aged_inner_swap_anc_canary"
van_af_anc_saved="$TEST_ENV_DIR/aged_inner_swap_anc_saved_cache"
mkdir -p "$van_af_anc_dir" "$van_af_anc_canary"
printf '%4096s' '' > "$van_af_anc_dir/orig_old.bin"
touch -d "10 days ago" "$van_af_anc_dir/orig_old.bin"
cat > "$TEST_ENV_DIR/van_af_anc.conf" <<'EOF'
safe|Aged Inner Swap Anc|$HOME/.cache/aged_inner_swap_anc|aged dir absent behind symlinked ancestor at inner recheck|5||
EOF
rm -f "$van_af_report"
cat > "$TEST_ENV_DIR/bin/bash" <<EOF
#!$van_af_bash
if [[ "\${1:-}" == "-c" && "\${3:-}" == "_" && "\${4:-}" == "$van_af_anc_dir" && -f "$van_af_report" ]]; then
  if [[ ! -f "$TEST_ENV_DIR/van_af_anc.seen_outer" ]]; then
    : > "$TEST_ENV_DIR/van_af_anc.seen_outer"
  elif [[ ! -f "$TEST_ENV_DIR/van_af_anc.fired" ]]; then
    : > "$TEST_ENV_DIR/van_af_anc.fired"
    mv -- "$MOCK_HOME/.cache" "$van_af_anc_saved"
    ln -s "$van_af_anc_canary" "$MOCK_HOME/.cache"
  fi
fi
exec "$van_af_bash" "\$@"
EOF
chmod +x "$TEST_ENV_DIR/bin/bash"
van_af_anc_ok=true
run_test_case "Aged Inner Recheck Refuses Symlinked Ancestor" 1 "van_af_anc.log" \
  --config "$TEST_ENV_DIR/van_af_anc.conf" --clean --force --no-sudo --log "$MOCK_HOME/van_af_anc_op.log" --log-format json || van_af_anc_ok=false
rm -f "$TEST_ENV_DIR/bin/bash"
if [[ -L "$MOCK_HOME/.cache" && -d "$van_af_anc_saved" ]]; then
  rm -f "$MOCK_HOME/.cache"
  mv -- "$van_af_anc_saved" "$MOCK_HOME/.cache"
fi
if [[ "$van_af_anc_ok" != true ]] \
   || [[ ! -f "$TEST_ENV_DIR/van_af_anc.fired" ]] \
   || [[ ! -f "$van_af_anc_dir/orig_old.bin" ]] \
   || ! grep -qF "Error: Refusing to clean '$van_af_anc_dir': path changed since analysis." "$TEST_ENV_DIR/van_af_anc.log" \
   || grep -qF 'skipped: target no longer exists.' "$TEST_ENV_DIR/van_af_anc.log" \
   || ! grep -q '^Result: cleaned=0 skipped=0 failed=1 ' "$TEST_ENV_DIR/van_af_anc.log" \
   || ! grep -qF '"outcome":"failed"' "$MOCK_HOME/van_af_anc_op.log" \
   || grep -qF '"outcome":"success"' "$MOCK_HOME/van_af_anc_op.log"; then
  echo -e "${RED}FAIL: aged inner recheck did not refuse an absent directory behind a symlinked ancestor.${NC}"
  cat "$TEST_ENV_DIR/van_af_anc.log" "$MOCK_HOME/van_af_anc_op.log" 2>/dev/null || true
  exit 1
fi

# 6c. Negative control: aged permanent directory replaced with a different inode (rc=3) at inner recheck refuses with exit 1.
van_af_ino_dir="$MOCK_HOME/.cache/aged_inner_swap_ino"
van_af_ino_saved="$TEST_ENV_DIR/aged_inner_swap_ino_saved"
mkdir -p "$van_af_ino_dir"
printf '%4096s' '' > "$van_af_ino_dir/orig_old.bin"
touch -d "10 days ago" "$van_af_ino_dir/orig_old.bin"
cat > "$TEST_ENV_DIR/van_af_ino.conf" <<'EOF'
safe|Aged Inner Swap Inode|$HOME/.cache/aged_inner_swap_ino|aged dir replaced with different inode at inner recheck|5||
EOF
rm -f "$van_af_report"
cat > "$TEST_ENV_DIR/bin/bash" <<EOF
#!$van_af_bash
if [[ "\${1:-}" == "-c" && "\${3:-}" == "_" && "\${4:-}" == "$van_af_ino_dir" && -f "$van_af_report" ]]; then
  if [[ ! -f "$TEST_ENV_DIR/van_af_ino.seen_outer" ]]; then
    : > "$TEST_ENV_DIR/van_af_ino.seen_outer"
  elif [[ ! -f "$TEST_ENV_DIR/van_af_ino.fired" ]]; then
    : > "$TEST_ENV_DIR/van_af_ino.fired"
    mv -- "$van_af_ino_dir" "$van_af_ino_saved"
    mkdir -p "$van_af_ino_dir"
    printf 'replacement-inode\n' > "$van_af_ino_dir/new_old.txt"
    touch -d "10 days ago" "$van_af_ino_dir/new_old.txt"
  fi
fi
exec "$van_af_bash" "\$@"
EOF
chmod +x "$TEST_ENV_DIR/bin/bash"
van_af_ino_ok=true
run_test_case "Aged Inner Recheck Refuses Replaced Inode" 1 "van_af_ino.log" \
  --config "$TEST_ENV_DIR/van_af_ino.conf" --clean --force --no-sudo --log "$MOCK_HOME/van_af_ino_op.log" --log-format json || van_af_ino_ok=false
rm -f "$TEST_ENV_DIR/bin/bash"
if [[ "$van_af_ino_ok" != true ]] \
   || [[ ! -f "$TEST_ENV_DIR/van_af_ino.fired" ]] \
   || ! grep -qxF 'replacement-inode' "$van_af_ino_dir/new_old.txt" \
   || [[ ! -f "$van_af_ino_saved/orig_old.bin" ]] \
   || ! grep -qF "Error: Refusing to clean '$van_af_ino_dir': path changed since analysis." "$TEST_ENV_DIR/van_af_ino.log" \
   || grep -qF 'skipped: target no longer exists.' "$TEST_ENV_DIR/van_af_ino.log" \
   || ! grep -q '^Result: cleaned=0 skipped=0 failed=1 ' "$TEST_ENV_DIR/van_af_ino.log" \
   || ! grep -qF '"outcome":"failed"' "$MOCK_HOME/van_af_ino_op.log" \
   || grep -qF '"outcome":"success"' "$MOCK_HOME/van_af_ino_op.log"; then
  echo -e "${RED}FAIL: aged inner recheck did not refuse a directory replaced with a different inode.${NC}"
  cat "$TEST_ENV_DIR/van_af_ino.log" "$MOCK_HOME/van_af_ino_op.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: vanished aged and excluded permanent directories skip cleanly at outer and inner cleanup rechecks while symlink, ancestor, inode swaps, and quarantine behavior remain unchanged.${NC}"

echo -e "\n${BOLD}Test Case: Quarantine Named Symlink Refusal, Restore Latest Enumeration Error, and Symlinked Quarantine Metrics${NC}"
setup_mock_env
q_sym_base="$MOCK_HOME/.cache/linux-cleaner/quarantine"
q_sym_ext="$TEST_ENV_DIR/external_quarantine_target"
mkdir -p "$q_sym_base" "$q_sym_ext"
printf 'keep-me\n' > "$q_sym_ext/precious.txt"
printf 'full|0_ext|%s/restored_ext|false|%s|%s\n' "$MOCK_HOME" "$(id -u)" "$(id -g)" > "$q_sym_ext/quarantine.meta"
mkdir -p "$q_sym_ext/0_ext"
printf 'payload\n' > "$q_sym_ext/0_ext/data.txt"
ln -s "$q_sym_ext" "$q_sym_base/2026-02-02_00-00-00"

if ! run_test_case "Purge Named Symlink Session Refused" 1 "purge_sym_sess.log" \
       --purge-sessions 2026-02-02_00-00-00 --force \
   || ! grep -qF "Error: Quarantine session directory '$q_sym_base/2026-02-02_00-00-00' does not exist." "$TEST_ENV_DIR/purge_sym_sess.log" \
   || ! run_test_case "Purge Dry Run Named Symlink Session Refused" 1 "purge_dry_sym_sess.log" \
       --purge-sessions 2026-02-02_00-00-00 --dry-run \
   || ! grep -qF "Error: Quarantine session directory '$q_sym_base/2026-02-02_00-00-00' does not exist." "$TEST_ENV_DIR/purge_dry_sym_sess.log" \
   || ! run_test_case "Restore Named Symlink Session Refused" 1 "restore_sym_sess.log" \
       --restore 2026-02-02_00-00-00 \
   || ! grep -qF "Error: Quarantine session directory '$q_sym_base/2026-02-02_00-00-00' does not exist." "$TEST_ENV_DIR/restore_sym_sess.log" \
   || ! run_test_case "Restore Dry Run Named Symlink Session Refused" 1 "restore_dry_sym_sess.log" \
       --restore 2026-02-02_00-00-00 --dry-run \
   || ! grep -qF "Error: Quarantine session directory '$q_sym_base/2026-02-02_00-00-00' does not exist." "$TEST_ENV_DIR/restore_dry_sym_sess.log" \
   || [[ ! -f "$q_sym_ext/precious.txt" || -e "$MOCK_HOME/restored_ext" ]]; then
  echo -e "${RED}FAIL: named purge or restore followed a symlinked quarantine session entry.${NC}"
  cat "$TEST_ENV_DIR/purge_sym_sess.log" "$TEST_ENV_DIR/restore_sym_sess.log" 2>/dev/null || true
  exit 1
fi
rm -f "$q_sym_base/2026-02-02_00-00-00"

if [[ "$EUID" -ne 0 ]]; then
  mkdir -p "$q_sym_base/2026-02-03_00-00-00"
  chmod 0000 "$q_sym_base"
  if ! run_test_case "Restore Latest Enumeration Failure" 1 "restore_latest_enum_fail.log" \
         --restore latest; then
    chmod 0700 "$q_sym_base" 2>/dev/null || true
    exit 1
  fi
  chmod 0700 "$q_sym_base"
  if ! grep -qF "Error: Failed to enumerate quarantine sessions." "$TEST_ENV_DIR/restore_latest_enum_fail.log"; then
    echo -e "${RED}FAIL: --restore latest did not report quarantine enumeration failure.${NC}"
    cat "$TEST_ENV_DIR/restore_latest_enum_fail.log" 2>/dev/null || true
    exit 1
  fi
fi

rm -rf "$q_sym_base"
ln -s "$q_sym_ext" "$q_sym_base"
mkdir -p "$MOCK_HOME/.cache/metrics_sym_clean"
printf 'clean-me\n' > "$MOCK_HOME/.cache/metrics_sym_clean/item.bin"
cat > "$TEST_ENV_DIR/metrics_sym_q.conf" <<'EOF'
safe|Metrics Sym Clean|$HOME/.cache/metrics_sym_clean|permanent clean with symlinked quarantine base|0||
EOF
q_sym_prom="$TEST_ENV_DIR/metrics_sym_q.prom"
if ! LINUX_CLEANER_METRICS_FILE="$q_sym_prom" run_test_case "Cleanup Metrics Symlinked Quarantine Base" 0 "metrics_sym_q.log" \
       --config "$TEST_ENV_DIR/metrics_sym_q.conf" --clean --force \
   || ! grep -qF "Warning: could not measure quarantine size at '$q_sym_base'; omitting linux_cleaner_quarantine_bytes." "$TEST_ENV_DIR/metrics_sym_q.log" \
   || grep -q "linux_cleaner_quarantine_bytes" "$q_sym_prom" \
   || ! grep -q '^linux_cleaner_last_run_success 1$' "$q_sym_prom"; then
  echo -e "${RED}FAIL: cleanup metrics followed symlinked quarantine base instead of warning and omitting linux_cleaner_quarantine_bytes.${NC}"
  cat "$TEST_ENV_DIR/metrics_sym_q.log" "$q_sym_prom" 2>/dev/null || true
  exit 1
fi
rm -f "$q_sym_base"
echo -e "${GREEN}PASS: quarantine refuses symlinked named sessions, reports --restore latest enumeration errors, and omits symlinked quarantine size metrics.${NC}"

echo -e "\n${BOLD}Test Case: Exclude Trailing Slashes Normalized Without Widening Star-Slash${NC}"
setup_mock_env
excl_slash_dir="$MOCK_HOME/.cache/excl_slash"
mkdir -p "$excl_slash_dir/sub" "$excl_slash_dir/a/b" "$excl_slash_dir/triple"
printf 'keep-sub\n' > "$excl_slash_dir/sub/a.txt"
printf 'keep-ab\n' > "$excl_slash_dir/a/b/nested.txt"
printf 'keep-triple\n' > "$excl_slash_dir/triple/c.txt"
printf 'drop-me\n' > "$excl_slash_dir/drop.txt"
cat > "$TEST_ENV_DIR/excl_slash_cli.conf" <<'EOF'
safe|Exclude Slash CLI|$HOME/.cache/excl_slash|trailing slash cli exclude test|0||
EOF
cat > "$TEST_ENV_DIR/excl_slash_row.conf" <<'EOF'
safe|Exclude Slash Row|$HOME/.cache/excl_slash|trailing slash row exclude test|0||exclude:sub/,a/b/,triple///
EOF

if ! run_test_case "Exclude Trailing Slash CLI Dry Run Show Matches" 0 "excl_slash_cli_dry.log" \
       --config "$TEST_ENV_DIR/excl_slash_cli.conf" --exclude 'sub/,a/b/,triple///' --dry-run --show-matches \
   || ! grep -qF "drop.txt" "$TEST_ENV_DIR/excl_slash_cli_dry.log" \
   || grep -qF "sub/a.txt" "$TEST_ENV_DIR/excl_slash_cli_dry.log" \
   || grep -qF "a/b/nested.txt" "$TEST_ENV_DIR/excl_slash_cli_dry.log" \
   || grep -qF "triple/c.txt" "$TEST_ENV_DIR/excl_slash_cli_dry.log" \
   || ! run_test_case "Exclude Trailing Slash Row Dry Run Show Matches" 0 "excl_slash_row_dry.log" \
       --config "$TEST_ENV_DIR/excl_slash_row.conf" --dry-run --show-matches \
   || ! grep -qF "drop.txt" "$TEST_ENV_DIR/excl_slash_row_dry.log" \
   || grep -qF "sub/a.txt" "$TEST_ENV_DIR/excl_slash_row_dry.log" \
   || grep -qF "a/b/nested.txt" "$TEST_ENV_DIR/excl_slash_row_dry.log" \
   || grep -qF "triple/c.txt" "$TEST_ENV_DIR/excl_slash_row_dry.log" \
   || ! run_test_case "Exclude Star-Slash Does Not Widen To Star" 0 "excl_star_slash.log" \
       --config "$TEST_ENV_DIR/excl_slash_cli.conf" --exclude '*/' --dry-run --show-matches \
   || ! grep -qF "drop.txt" "$TEST_ENV_DIR/excl_star_slash.log" \
   || ! run_test_case "Exclude Trailing Slash Row Clean Force" 0 "excl_slash_row_clean.log" \
       --config "$TEST_ENV_DIR/excl_slash_row.conf" --clean --force \
   || [[ ! -f "$excl_slash_dir/sub/a.txt" || ! -f "$excl_slash_dir/a/b/nested.txt" || ! -f "$excl_slash_dir/triple/c.txt" || -e "$excl_slash_dir/drop.txt" ]]; then
  echo -e "${RED}FAIL: trailing-slash exclude normalization failed or widened '*/' to '*'.${NC}"
  cat "$TEST_ENV_DIR/excl_slash_cli_dry.log" "$TEST_ENV_DIR/excl_slash_row_dry.log" "$TEST_ENV_DIR/excl_star_slash.log" "$TEST_ENV_DIR/excl_slash_row_clean.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: trailing slashes in CLI --exclude and config exclude: patterns are normalized safely without widening '*/'.${NC}"

echo -e "\n${BOLD}Test Case: Strip Trailing Slashes Preserves Echo Option Strings${NC}"
setup_mock_env
if ! (
  eval "$(awk '/^strip_trailing_slashes\(\)/,/^}/' "$CLEANER_SH")"
  [[ "$(strip_trailing_slashes -n)" == "-n" ]] \
    && [[ "$(strip_trailing_slashes -n///)" == "-n" ]] \
    && [[ "$(strip_trailing_slashes -e)" == "-e" ]] \
    && [[ "$(strip_trailing_slashes -e///)" == "-e" ]] \
    && [[ "$(strip_trailing_slashes -E)" == "-E" ]] \
    && [[ "$(strip_trailing_slashes -ne///)" == "-ne" ]] \
    && [[ "$(strip_trailing_slashes ///)" == "/" ]]
); then
  echo -e "${RED}FAIL: strip_trailing_slashes corrupted echo-flag-like or root inputs.${NC}"
  exit 1
fi
printf 'safe|DashN|-n///|dash-n path|0||\n' > "$TEST_ENV_DIR/dash_n_strip.conf"
if ! run_test_case "Strip Trailing Slashes Preserves -n In Target Path" 0 "dash_n_strip.log" \
       --config "$TEST_ENV_DIR/dash_n_strip.conf" --dry-run --debug \
   || ! grep -qF "Path '$PWD/-n' does not exist." "$TEST_ENV_DIR/dash_n_strip.log"; then
  echo -e "${RED}FAIL: -n/// config path was corrupted instead of stripping to '-n'.${NC}"
  cat "$TEST_ENV_DIR/dash_n_strip.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: strip_trailing_slashes preserves -n, -e, -E, -ne, and / inputs.${NC}"

echo -e "\n${BOLD}Test Case: -i/--interactive and -f/--force Mutually Clear Each Other${NC}"
setup_mock_env
if_dir="$MOCK_HOME/.cache/if_precedence"
mkdir -p "$if_dir"
printf 'keep-or-clean\n' > "$if_dir/item.txt"
cat > "$TEST_ENV_DIR/if_precedence.conf" <<'EOF'
safe|IF Precedence|$HOME/.cache/if_precedence|interactive vs force precedence test|0||
EOF

if_ec=0
printf 'n\n' | PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/if_precedence.conf" -f -i > "$TEST_ENV_DIR/if_force_then_i.log" 2>&1 || if_ec=$?
if [[ $if_ec -ne 0 ]] || ! grep -qF "Clean target 'IF Precedence'" "$TEST_ENV_DIR/if_force_then_i.log" \
   || [[ ! -f "$if_dir/item.txt" ]]; then
  echo -e "${RED}FAIL: -f -i bypassed interactive confirmation or deleted target (ec=$if_ec).${NC}"
  cat "$TEST_ENV_DIR/if_force_then_i.log" 2>/dev/null || true
  exit 1
fi

if_ec=0
printf 'n\n' | LINUX_CLEANER_FORCE=1 PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/if_precedence.conf" -i > "$TEST_ENV_DIR/if_env_then_i.log" 2>&1 || if_ec=$?
if [[ $if_ec -ne 0 ]] || ! grep -qF "Clean target 'IF Precedence'" "$TEST_ENV_DIR/if_env_then_i.log" \
   || [[ ! -f "$if_dir/item.txt" ]]; then
  echo -e "${RED}FAIL: LINUX_CLEANER_FORCE=1 -i bypassed interactive confirmation or deleted target (ec=$if_ec).${NC}"
  cat "$TEST_ENV_DIR/if_env_then_i.log" 2>/dev/null || true
  exit 1
fi

if_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/if_precedence.conf" -i -f < /dev/null > "$TEST_ENV_DIR/if_i_then_force.log" 2>&1 || if_ec=$?
if [[ $if_ec -ne 0 ]] || grep -qF "Clean target 'IF Precedence'" "$TEST_ENV_DIR/if_i_then_force.log" \
   || [[ -e "$if_dir/item.txt" ]]; then
  echo -e "${RED}FAIL: -i -f failed to clear interactive mode or left target behind (ec=$if_ec).${NC}"
  cat "$TEST_ENV_DIR/if_i_then_force.log" 2>/dev/null || true
  exit 1
fi

mkdir -p "$if_dir"
printf 'clean-forced\n' > "$if_dir/item.txt"
if ! run_test_case "Force Then Clean Stays Forced" 0 "if_force_clean.log" \
       --config "$TEST_ENV_DIR/if_precedence.conf" --force --clean \
   || [[ -e "$if_dir/item.txt" ]]; then
  echo -e "${RED}FAIL: --force --clean stopped running forced.${NC}"
  cat "$TEST_ENV_DIR/if_force_clean.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: -i/--interactive and -f/--force mutually clear each other while --clean stays non-clobbering.${NC}"

if [[ "$EUID" -ne 0 ]]; then
  echo -e "\n${BOLD}Test Case: Outside-HOME Files And Unwritable Dirs Under Age/Exclude Require Sudo${NC}"
  setup_mock_env
  ro_out_p="$OUTSIDE_DIR/ro_parent_filtered"
  ro_out_d_age="$OUTSIDE_DIR/ro_dir_aged"
  ro_out_d_exc="$OUTSIDE_DIR/ro_dir_excluded"
  rw_out_d_age="$ro_out_p/writable_sub"
  mkdir -p "$ro_out_p" "$ro_out_d_age" "$ro_out_d_exc" "$rw_out_d_age"
  printf 'old-file-age\n' > "$ro_out_p/old_age.txt"
  printf 'old-file-exc\n' > "$ro_out_p/old_exc.txt"
  printf 'old-dir-age\n' > "$ro_out_d_age/old.txt"
  printf 'old-dir-exc\n' > "$ro_out_d_exc/drop.txt"
  printf 'keep-dir-exc\n' > "$ro_out_d_exc/keep.lock"
  printf 'old-writable-sub\n' > "$rw_out_d_age/old.txt"
  touch -d '10 days ago' "$ro_out_p/old_age.txt" "$ro_out_d_age/old.txt" "$rw_out_d_age/old.txt"
  chmod 555 "$ro_out_p" "$ro_out_d_age" "$ro_out_d_exc"
  printf '#!/usr/bin/env bash\nexit 1\n' > "$TEST_ENV_DIR/bin/sudo"
  chmod +x "$TEST_ENV_DIR/bin/sudo"
  cat > "$TEST_ENV_DIR/outside_filtered_sudo.conf" <<EOF
safe|RO Parent Aged File|$ro_out_p/old_age.txt|aged outside single file under 0555 parent|5||
safe|RO Parent Excluded File|$ro_out_p/old_exc.txt|excluded outside single file under 0555 parent|0||exclude:*.keep
safe|RO Aged Dir|$ro_out_d_age|0555 outside dir with min_age|5||
safe|RO Excluded Dir|$ro_out_d_exc|0555 outside dir with exclude|0||exclude:*.lock
safe|Writable Sub Under RO Parent|$rw_out_d_age|0755 dir under 0555 parent with min_age|5||
EOF
  if ! run_test_case "Outside HOME Filtered Sudo Requirements Without Privileges" 0 "outside_filtered_sudo.log" \
         --config "$TEST_ENV_DIR/outside_filtered_sudo.conf" --clean --force; then
    chmod 755 "$ro_out_p" "$ro_out_d_age" "$ro_out_d_exc" 2>/dev/null || true
    exit 1
  fi
  chmod 755 "$ro_out_p" "$ro_out_d_age" "$ro_out_d_exc"
  if ! grep -qF "Warning: skipping 'RO Parent Aged File' " "$TEST_ENV_DIR/outside_filtered_sudo.log" \
     || ! grep -qF "Warning: skipping 'RO Parent Excluded File' " "$TEST_ENV_DIR/outside_filtered_sudo.log" \
     || ! grep -qF "Warning: skipping 'RO Aged Dir' " "$TEST_ENV_DIR/outside_filtered_sudo.log" \
     || ! grep -qF "Warning: skipping 'RO Excluded Dir' " "$TEST_ENV_DIR/outside_filtered_sudo.log" \
     || ! grep -qF "Skipped (requires root): RO Parent Aged File, RO Parent Excluded File, RO Aged Dir, RO Excluded Dir" "$TEST_ENV_DIR/outside_filtered_sudo.log" \
     || [[ ! -f "$ro_out_p/old_age.txt" || ! -f "$ro_out_p/old_exc.txt" || ! -f "$ro_out_d_age/old.txt" || ! -f "$ro_out_d_exc/drop.txt" ]] \
     || [[ -e "$rw_out_d_age/old.txt" || ! -d "$rw_out_d_age" ]]; then
    echo -e "${RED}FAIL: outside-HOME aged/excluded files or 0555 dirs did not require sudo, or 0755 dir failed to clean without sudo.${NC}"
    cat "$TEST_ENV_DIR/outside_filtered_sudo.log" 2>/dev/null || true
    exit 1
  fi
  echo -e "${GREEN}PASS: outside-HOME aged/excluded single files and 0555 dirs require sudo while 0755 dirs under 0555 parents still clean without sudo.${NC}"
fi

echo -e "\n${BOLD}Test Case: Prometheus Metrics Pre-Lock And Non-Cleanup Preservation${NC}"
setup_mock_env
prelock_metrics_dir="$TEST_ENV_DIR/prelock_metrics"
prelock_metrics_file="$prelock_metrics_dir/linux_cleaner.prom"
mkdir -p "$prelock_metrics_dir" "$MOCK_HOME/.cache/prelock_target" "$MOCK_HOME/.cache/linux-cleaner"
printf 'keep-or-clean\n' > "$MOCK_HOME/.cache/prelock_target/item.txt"
printf 'safe|Prelock Target|%s/.cache/prelock_target|Pre-lock metrics preservation test|0||\n' "$MOCK_HOME" > "$TEST_ENV_DIR/prelock_metrics.conf"
printf 'linux_cleaner_last_run_success 1\n' > "$prelock_metrics_file"

# Lock contention must not overwrite existing cleanup metrics without holding cleaner.lock.
lock_ec=0
flock -x "$MOCK_HOME/.cache/linux-cleaner/cleaner.lock" -c \
  "LINUX_CLEANER_METRICS_FILE=\"$prelock_metrics_file\" PATH=\"$TEST_ENV_DIR/bin:\$PATH\" HOME=\"$MOCK_HOME\" XDG_STATE_HOME=\"$TEST_ENV_DIR/xdg_state\" \"$CLEANER_SH\" --config \"$TEST_ENV_DIR/prelock_metrics.conf\" --clean --force" \
  > "$TEST_ENV_DIR/metrics_lock_contention.log" 2>&1 || lock_ec=$?
if [[ $lock_ec -ne 1 ]] \
   || ! grep -q "another linux-cleaner run is in progress" "$TEST_ENV_DIR/metrics_lock_contention.log" \
   || [[ "$(cat "$prelock_metrics_file")" != "linux_cleaner_last_run_success 1" ]]; then
  echo -e "${RED}FAIL: lock contention modified metrics or exited unexpectedly (ec=$lock_ec).${NC}"
  cat "$prelock_metrics_file" "$TEST_ENV_DIR/metrics_lock_contention.log" 2>/dev/null || true
  exit 1
fi

# Pre-lock invalid --only-path, missing config, and failed --purge-sessions --force / --restore leave metrics intact.
if ! LINUX_CLEANER_METRICS_FILE="$prelock_metrics_file" \
     run_test_case "Prometheus Metrics Invalid Only-Path Preserved" 1 "metrics_bad_only_path.log" \
       --config "$TEST_ENV_DIR/prelock_metrics.conf" --only-path "/nonexistent_pw_metrics_path" --clean --force \
   || [[ "$(cat "$prelock_metrics_file")" != "linux_cleaner_last_run_success 1" ]] \
   || ! LINUX_CLEANER_METRICS_FILE="$prelock_metrics_file" \
     run_test_case "Prometheus Metrics Missing Config Preserved" 1 "metrics_missing_cfg.log" \
       --config "$TEST_ENV_DIR/nonexistent_metrics.conf" --clean --force \
   || [[ "$(cat "$prelock_metrics_file")" != "linux_cleaner_last_run_success 1" ]] \
   || ! LINUX_CLEANER_METRICS_FILE="$prelock_metrics_file" \
     run_test_case "Prometheus Metrics Failed Purge Preserved" 1 "metrics_bad_purge.log" \
       --purge-sessions latest --force \
   || [[ "$(cat "$prelock_metrics_file")" != "linux_cleaner_last_run_success 1" ]] \
   || ! LINUX_CLEANER_METRICS_FILE="$prelock_metrics_file" \
     run_test_case "Prometheus Metrics Failed Restore Preserved" 1 "metrics_bad_restore.log" \
       --restore latest \
   || [[ "$(cat "$prelock_metrics_file")" != "linux_cleaner_last_run_success 1" ]]; then
  echo -e "${RED}FAIL: pre-lock failure or failed purge/restore overwrote LINUX_CLEANER_METRICS_FILE.${NC}"
  cat "$prelock_metrics_file" 2>/dev/null || true
  exit 1
fi

# Post-lock cleanup failure (quarantine creation error) still records success 0.
rm -rf "$MOCK_HOME/.cache/linux-cleaner/quarantine"
printf 'not a directory\n' > "$MOCK_HOME/.cache/linux-cleaner/quarantine"
if ! LINUX_CLEANER_METRICS_FILE="$prelock_metrics_file" \
     run_test_case "Prometheus Metrics Post-Lock Quarantine Error" 1 "metrics_postlock_fail.log" \
       --config "$TEST_ENV_DIR/prelock_metrics.conf" --clean --trash --force \
   || ! grep -qx 'linux_cleaner_last_run_success 0' "$prelock_metrics_file"; then
  rm -f "$MOCK_HOME/.cache/linux-cleaner/quarantine"
  echo -e "${RED}FAIL: post-lock cleanup failure did not record linux_cleaner_last_run_success 0.${NC}"
  cat "$prelock_metrics_file" "$TEST_ENV_DIR/metrics_postlock_fail.log" 2>/dev/null || true
  exit 1
fi
rm -f "$MOCK_HOME/.cache/linux-cleaner/quarantine"
echo -e "${GREEN}PASS: pre-lock failures and failed purge/restore leave metrics untouched while post-lock cleanup failures export success 0.${NC}"

echo -e "\n${BOLD}Test Case: Systemd EnvironmentFile Outer Quote Preservation${NC}"
setup_mock_env
envq_cfg_dir="$TEST_ENV_DIR/env'quoted"
envq_dquote_dir="$TEST_ENV_DIR/env\"quoted"
envq_env_dir="$MOCK_HOME/.config/linux-cleaner"
mkdir -p "$envq_cfg_dir" "$envq_dquote_dir" "$envq_env_dir"
printf 'safe|Quoted Path|%s/.cache/q|Quoted env test|0||\n' "$MOCK_HOME" > "$envq_cfg_dir/c.conf"
printf 'safe|Double Quoted Path|%s/.cache/q|Double quoted env test|0||\n' "$MOCK_HOME" > "$envq_dquote_dir/c.conf"
cat > "$TEST_ENV_DIR/bin/systemctl" <<'ENVQ_SYSTEMCTL'
#!/usr/bin/env bash
if [[ "${1:-}" == --user && "${2:-}" == is-enabled ]]; then
  echo enabled
  exit 0
fi
exit 1
ENVQ_SYSTEMCTL
chmod +x "$TEST_ENV_DIR/bin/systemctl"

printf 'LINUX_CLEANER_CONFIG=" %s/c.conf "\nLINUX_CLEANER_RISK='\''danger'\''\n' "$envq_cfg_dir" > "$envq_env_dir/env"
printf 'LINUX_CLEANER_ONLY_PATH="/tmp/quoted'\''path"\nLINUX_CLEANER_TRASH_KEEP_DAYS="7"\n' > "$envq_env_dir/monitor.env"
envq_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --doctor --config "$TEST_ENV_DIR/test_cleaner.conf" < /dev/null > "$TEST_ENV_DIR/envq_doctor1.log" 2>&1 || envq_ec=$?
if [[ $envq_ec -ne 0 ]] \
   || ! grep -qF "WARN: daily timer plan: risk=danger deletion=permanent keep-days=none config= $envq_cfg_dir/c.conf  ($envq_env_dir/env); config not readable" "$TEST_ENV_DIR/envq_doctor1.log" \
   || ! grep -qxF "WARN: monitor env: $envq_env_dir/monitor.env combines LINUX_CLEANER_ONLY_PATH with LINUX_CLEANER_TRASH_KEEP_DAYS" "$TEST_ENV_DIR/envq_doctor1.log"; then
  echo -e "${RED}FAIL: --doctor corrupted embedded quotes in double-quoted env or monitor.env (ec=$envq_ec).${NC}"
  cat "$TEST_ENV_DIR/envq_doctor1.log" 2>/dev/null || true
  exit 1
fi

printf "LINUX_CLEANER_CONFIG='%s/c.conf'\nLINUX_CLEANER_RISK=medium\n" "$envq_dquote_dir" > "$envq_env_dir/env"
rm -f "$envq_env_dir/monitor.env"
envq_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --doctor --config "$TEST_ENV_DIR/test_cleaner.conf" < /dev/null > "$TEST_ENV_DIR/envq_doctor2.log" 2>&1 || envq_ec=$?
if [[ $envq_ec -ne 0 ]] \
   || ! grep -qF "INFO: daily timer plan: risk=medium deletion=permanent keep-days=none config=$envq_dquote_dir/c.conf ($envq_env_dir/env)" "$TEST_ENV_DIR/envq_doctor2.log"; then
  echo -e "${RED}FAIL: --doctor corrupted embedded double quotes in single-quoted LINUX_CLEANER_CONFIG (ec=$envq_ec).${NC}"
  cat "$TEST_ENV_DIR/envq_doctor2.log" 2>/dev/null || true
  exit 1
fi

printf 'LINUX_CLEANER_RISK="safe'\''risk"\n' > "$envq_env_dir/env"
if ! run_test_case "Timer Note Embedded Quote Preserved" 0 "envq_timer_note.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run \
   || ! grep -qxF "Daily timer: enabled risk=safe'risk env=$envq_env_dir/env" "$TEST_ENV_DIR/envq_timer_note.log"; then
  echo -e "${RED}FAIL: print_timer_note stripped embedded quote from outer-quoted LINUX_CLEANER_RISK.${NC}"
  cat "$TEST_ENV_DIR/envq_timer_note.log" 2>/dev/null || true
  exit 1
fi
# systemd strips whitespace around '=', so "KEY = value" must count as an assignment.
printf 'LINUX_CLEANER_RISK = medium\n' > "$envq_env_dir/env"
if ! run_test_case "Timer Note Spaced Assignment" 0 "envq_timer_spaced.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run \
   || ! grep -qxF "Daily timer: enabled risk=medium env=$envq_env_dir/env" "$TEST_ENV_DIR/envq_timer_spaced.log"; then
  echo -e "${RED}FAIL: print_timer_note ignored a 'KEY = value' EnvironmentFile assignment.${NC}"
  cat "$TEST_ENV_DIR/envq_timer_spaced.log" 2>/dev/null || true
  exit 1
fi
rm -f "$envq_env_dir/env" "$TEST_ENV_DIR/bin/systemctl"
echo -e "${GREEN}PASS: systemd EnvironmentFile outer quotes are stripped without corrupting embedded quotes, and spaced assignments are read.${NC}"

regression_env_logical_assignments() {
  setup_mock_env
  local dir="$MOCK_HOME/.config/linux-cleaner" conf="$TEST_ENV_DIR/test_cleaner.conf"
  local preview="$TEST_ENV_DIR/logical_preview.log" doctor="$TEST_ENV_DIR/logical_doctor.log"
  local quoted_config="$TEST_ENV_DIR/"$'profile\\\nLINUX_CLEANER_RISK=danger' separator
  local -A separators=([CR]='\r' [NUL]='\0')
  mkdir -p "$dir"
  printf '#!/bin/sh\necho enabled\n' > "$TEST_ENV_DIR/bin/systemctl"
  chmod +x "$TEST_ENV_DIR/bin/systemctl"
  cat > "$dir/env" <<'LOGICAL_ENV'
LINUX_CLEANER_RISK=me\
dium
NOTE="An escaped quote \" stays in the note.
LINUX_CLEANER_RISK=danger
LINUX_CLEANER_UNKNOWN_IN_NOTE=1
" 'Single quotes preserve the backslash and newline here: \
LINUX_CLEANER_ONLY_TARGET=no such target
'
LINUX_CLEANER_TRASH="y\
es"
OTHER=continued\
LINUX_CLEANER_TRASH=0
LINUX_CLEANER_TRASH_KEEP_DAYS=3\0
LOGICAL_ENV
  cp -- "$dir/env" "$dir/monitor.env"
  run_test_case "Preview Logical EnvironmentFile Assignments" 0 logical_preview.log \
    --env-file "$dir/env" --config "$conf" --dry-run || return 1
  run_test_case "Doctor Logical EnvironmentFile Assignments" 0 logical_doctor.log \
    --config "$conf" --doctor || return 1
  if ! grep -qxF 'Max Risk Level: medium' "$preview" \
     || ! grep -qxF 'Trash mode: ON (Quarantine)' "$preview" \
     || ! grep -qxF "Daily timer: enabled risk=medium env=$dir/env" "$preview" \
     || ! grep -qxF "INFO: daily timer plan: risk=medium deletion=quarantine keep-days=30 ($dir/env)" "$doctor" \
     || grep -qF LINUX_CLEANER_UNKNOWN_IN_NOTE "$preview" "$doctor"; then
    cat "$preview" "$doctor"
    return 1
  fi

  # A single-quoted backslash and LF are both part of this config filename.
  cp -- "$conf" "$quoted_config"
  printf "LINUX_CLEANER_CONFIG='%s'" "$quoted_config" > "$dir/env"
  run_test_case "Quoted Newline In EnvironmentFile Value" 0 logical_preview.log \
    --env-file "$dir/env" --dry-run || return 1
  [[ "$(<"$preview")" == *"Config file: $quoted_config"$'\n'* ]] || return 1

  for separator in CR NUL; do
    printf 'LINUX_CLEANER_RISK=medium\nNOTE=text%bLINUX_CLEANER_FORCE=1\n' "${separators[$separator]}" > "$dir/env"
    run_test_case "Refuse Unsupported Profile Separator $separator" 1 logical_preview.log \
      --env-file "$dir/env" --config "$conf" --dry-run || return 1
    run_test_case "Doctor Refuses Unsupported Profile Separator $separator" 0 logical_doctor.log \
      --config "$conf" --doctor || return 1
    grep -qxF "WARN: daily timer plan: env file not readable ($dir/env)" "$doctor" || return 1
  done
}
regression_env_logical_assignments

echo -e "\n${BOLD}Test Case: --env-file Loads Systemd Profiles Safely Without Shell Sourcing${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'ENV_FILE_PY'; then
import json
import os
import pathlib
import re
import shlex
import shutil
import subprocess
import sys
import tempfile

cleaner, test_env = sys.argv[1], sys.argv[2]
tmp = pathlib.Path(tempfile.mkdtemp(dir=test_env, prefix="env_file_"))
try:
    home = tmp / "home"
    safe_dir = home / ".cache" / "ef_safe"
    med_dir = home / ".cache" / "ef_med"
    for d in (home, safe_dir, med_dir):
        d.mkdir(parents=True, exist_ok=True)
    (safe_dir / "s.dat").write_text("safe-bytes", encoding="utf-8")
    (med_dir / "m.dat").write_text("medium-bytes", encoding="utf-8")

    conf = tmp / "ef.conf"
    conf.write_text(
        f"safe|EF Safe|{safe_dir}|Safe fixture|0||\n"
        f"medium|EF Medium|{med_dir}|Medium fixture|0||\n",
        encoding="utf-8",
    )

    base_env = {
        k: v
        for k, v in os.environ.items()
        if not k.startswith(("LINUX_CLEANER_", "XDG_", "JOURNAL_STREAM"))
    }
    base_env.update({
        "HOME": str(home),
        "XDG_CONFIG_HOME": str(tmp / "xdg_cfg"),
        "XDG_STATE_HOME": str(tmp / "xdg_state"),
        "XDG_CACHE_HOME": str(tmp / "xdg_cache"),
        "NO_COLOR": "1",
    })

    def run_ef(args, extra_env=None, cwd=None):
        env = dict(base_env)
        if extra_env:
            env.update(extra_env)
        return subprocess.run(
            ["bash", cleaner, *args],
            env=env,
            cwd=str(cwd) if cwd is not None else None,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=30,
            check=False,
        )

    # 1. File setting LINUX_CLEANER_RISK=medium, LINUX_CLEANER_CONFIG, and
    # LINUX_CLEANER_FORCE=1 makes --dry-run include the medium row without deleting.
    timer_env = tmp / "timer.env"
    timer_env.write_text(
        f"LINUX_CLEANER_CONFIG={conf}\n"
        "LINUX_CLEANER_RISK=medium\n"
        "LINUX_CLEANER_FORCE=1\n",
        encoding="utf-8",
    )
    r1 = run_ef(["--env-file", str(timer_env), "--dry-run", "--json"])
    assert r1.returncode == 0, (r1.returncode, r1.stdout, r1.stderr)
    assert (med_dir / "m.dat").is_file(), "CLI --dry-run did not override LINUX_CLEANER_FORCE=1"
    j1 = json.loads(r1.stdout)
    names1 = {t["name"]: t["status"] for t in j1["targets"]}
    assert names1 == {"EF Safe": "found", "EF Medium": "found"}, j1

    # 2. CLI --risk safe overrides LINUX_CLEANER_RISK=medium from the file.
    r2 = run_ef(["--env-file", str(timer_env), "--risk", "safe", "--dry-run", "--json"])
    assert r2.returncode == 0, (r2.returncode, r2.stdout, r2.stderr)
    j2 = json.loads(r2.stdout)
    names2 = {t["name"]: t["status"] for t in j2["targets"]}
    assert "EF Medium" not in names2 and j2["hidden_by_risk"]["medium"] == 1, j2

    # 3. Ambient LINUX_CLEANER_RISK is overridden by the file (both non-empty and empty),
    # while an ambient key not mentioned in the file stays intact.
    risk_only_env = tmp / "risk_only.env"
    risk_only_env.write_text("LINUX_CLEANER_RISK=medium\n", encoding="utf-8")
    r3 = run_ef(
        ["-c", str(conf), "--env-file", str(risk_only_env), "--dry-run", "--json"],
        extra_env={"LINUX_CLEANER_RISK": "safe", "LINUX_CLEANER_ONLY_TARGET": "EF Medium"},
    )
    assert r3.returncode == 0, (r3.returncode, r3.stdout, r3.stderr)
    j3 = json.loads(r3.stdout)
    assert [t["name"] for t in j3["targets"]] == ["EF Medium"], j3

    clear_risk_env = tmp / "clear_risk.env"
    clear_risk_env.write_text("LINUX_CLEANER_RISK=\n", encoding="utf-8")
    r3b = run_ef(
        ["-c", str(conf), "--env-file", str(clear_risk_env), "--dry-run", "--json"],
        extra_env={"LINUX_CLEANER_RISK": "medium"},
    )
    assert r3b.returncode == 0, (r3b.returncode, r3b.stdout, r3b.stderr)
    j3b = json.loads(r3b.stdout)
    assert [t["name"] for t in j3b["targets"]] == ["EF Safe"] and j3b["hidden_by_risk"]["medium"] == 1, j3b

    # 4. Quoted values unquote as systemd does, last assignment wins, and comments /
    # non-LINUX_CLEANER_ lines are ignored without warning; relative path resolves against cwd.
    spaced_dir = tmp / "dir with 'quote'"
    spaced_dir.mkdir()
    quoted_conf = spaced_dir / "q.conf"
    shutil.copy2(conf, quoted_conf)
    quoted_env = tmp / "quoted.env"
    quoted_env.write_text(
        "# LINUX_CLEANER_BOGUS_COMMENT=1\n"
        "; LINUX_CLEANER_SEMI_COMMENT=1\n"
        "OTHER_VAR=hello\n"
        "MY_LINUX_CLEANER_OTHER=1\n"
        f'LINUX_CLEANER_CONFIG = "{quoted_conf}"\n'
        "LINUX_CLEANER_RISK='safe'\n"
        '  LINUX_CLEANER_RISK = "  medium  " \n',
        encoding="utf-8",
    )
    r4 = run_ef(["--env-file", "quoted.env", "--dry-run", "--json"], cwd=tmp)
    assert r4.returncode == 1 and "  medium  " in r4.stdout + r4.stderr, r4
    quoted_env.write_text(quoted_env.read_text().replace('"  medium  "', '"medium"'))
    r4 = run_ef(["--env-file", "quoted.env", "--dry-run", "--json"], cwd=tmp)
    assert r4.returncode == 0, (r4.returncode, r4.stdout, r4.stderr)
    assert "Warning:" not in r4.stderr, r4.stderr
    j4 = json.loads(r4.stdout)
    assert j4["config"] == str(quoted_conf), j4
    assert {t["name"] for t in j4["targets"]} == {"EF Safe", "EF Medium"}, j4

    # 5. Unknown LINUX_CLEANER_* keys warn once each on stderr and are ignored.
    unk_env = tmp / "unknown.env"
    unk_env.write_text(
        "LINUX_CLEANER_RISK=medium\n"
        "LINUX_CLEANER_BOGUS=1\n"
        "LINUX_CLEANER_BOGUS=2\n"
        "LINUX_CLEANER_=empty\n",
        encoding="utf-8",
    )
    r5 = run_ef(["-c", str(conf), "--env-file", str(unk_env), "--dry-run", "--json"])
    assert r5.returncode == 0, (r5.returncode, r5.stdout, r5.stderr)
    assert r5.stderr.count("LINUX_CLEANER_BOGUS") == 1, r5.stderr
    assert r5.stderr.count("LINUX_CLEANER_'") == 1, r5.stderr
    j5 = json.loads(r5.stdout)
    assert {t["name"] for t in j5["targets"]} == {"EF Safe", "EF Medium"}, j5

    # 6. Shell metacharacters are taken literally and never executed.
    sentinel = tmp / "pwned_sentinel"
    meta_env = tmp / "meta.env"
    meta_env.write_text(
        f'LINUX_CLEANER_EXCLUDE="$(touch {sentinel})"\n'
        f"LINUX_CLEANER_ONLY_TARGET='`touch {sentinel}`'\n",
        encoding="utf-8",
    )
    # Expect exit 1 only because no target NAME literally contains `touch ...`;
    # the crucial invariant is that neither command substitution nor backticks ran.
    r6 = run_ef(["-c", str(conf), "--env-file", str(meta_env), "--dry-run"])
    assert r6.returncode == 1, (r6.returncode, r6.stdout, r6.stderr)
    assert not sentinel.exists(), "shell metacharacter in --env-file was executed!"

    # 7. Missing file, directory, non-regular file (FIFO), unreadable file, LF in path,
    # missing/option value, and repeated --env-file all exit 1.
    r_missing = run_ef(["-c", str(conf), "--env-file", str(tmp / "does_not_exist.env"), "--dry-run"])
    assert r_missing.returncode == 1 and "does not exist" in r_missing.stderr, r_missing

    r_dir = run_ef(["-c", str(conf), "--env-file", str(tmp), "--dry-run"])
    assert r_dir.returncode == 1 and "directory" in r_dir.stderr, r_dir

    fifo_path = tmp / "env.fifo"
    os.mkfifo(fifo_path)
    r_fifo = run_ef(["-c", str(conf), "--env-file", str(fifo_path), "--dry-run"])
    assert r_fifo.returncode == 1 and "regular file" in r_fifo.stderr, r_fifo

    if os.geteuid() != 0:
        unreadable = tmp / "unreadable.env"
        unreadable.write_text("LINUX_CLEANER_RISK=medium\n", encoding="utf-8")
        unreadable.chmod(0o000)
        try:
            r_unr = run_ef(["-c", str(conf), "--env-file", str(unreadable), "--dry-run"])
            assert r_unr.returncode == 1 and "not readable" in r_unr.stderr, r_unr
        finally:
            unreadable.chmod(0o644)

    r_lf = run_ef(["-c", str(conf), "--env-file", f"{timer_env}\nextra", "--dry-run"])
    assert r_lf.returncode == 1 and "line feeds" in r_lf.stderr, r_lf

    for bad_args in (
        ["--env-file"],
        ["--env-file", ""],
        ["--env-file", "--dry-run"],
        ["--env-file", "-d"],
        ["--env-file", str(timer_env), "--env-file", str(risk_only_env), "--dry-run"],
    ):
        rb = run_ef(bad_args)
        assert rb.returncode == 1, (bad_args, rb.returncode, rb.stdout, rb.stderr)

    # 8. --env-file with --init-env is refused in both orders and writes nothing.
    ie_home = tmp / "ie_home"
    ie_home.mkdir()
    for ie_args in (
        ["--env-file", str(timer_env), "--init-env"],
        ["--init-env", "--env-file", str(timer_env)],
    ):
        rie = run_ef(ie_args, extra_env={"HOME": str(ie_home)})
        assert rie.returncode == 1 and "cannot be combined with --init-env" in rie.stderr, (ie_args, rie)
    assert not (ie_home / ".config" / "linux-cleaner" / "env").exists()

    # 9. Works with other modes (--list-targets) and env-only / pre-mirror keys
    # (LINUX_CLEANER_PREVIEW_METRICS_FILE, LINUX_CLEANER_LOG, LINUX_CLEANER_LOCK_WAIT).
    preview_prom = tmp / "preview.prom"
    log_path = home / "ef.log"
    extras_env = tmp / "extras.env"
    extras_env.write_text(
        f"LINUX_CLEANER_CONFIG={conf}\n"
        "LINUX_CLEANER_ONLY_TARGET=EF Medium\n"
        f"LINUX_CLEANER_PREVIEW_METRICS_FILE={preview_prom}\n"
        f"LINUX_CLEANER_LOG={log_path}\n"
        "LINUX_CLEANER_LOG_MAX_SIZE=1M\n"
        "LINUX_CLEANER_LOCK_WAIT=5\n",
        encoding="utf-8",
    )
    r_lt = run_ef(["--env-file", str(extras_env), "--list-targets", "--json"])
    assert r_lt.returncode == 0, (r_lt.returncode, r_lt.stdout, r_lt.stderr)
    j_lt = json.loads(r_lt.stdout)
    assert [t["name"] for t in j_lt["targets"]] == ["EF Medium"], j_lt

    r_pm = run_ef(["--env-file", str(extras_env), "--risk", "medium", "--dry-run"])
    assert r_pm.returncode == 0, (r_pm.returncode, r_pm.stdout, r_pm.stderr)
    assert preview_prom.is_file() and "linux_cleaner_preview_reclaimable_bytes" in preview_prom.read_text(encoding="utf-8")

    # Invalid LINUX_CLEANER_LOCK_WAIT in --env-file is caught by validation (proving pre-mirror ordering).
    bad_lw = tmp / "bad_lw.env"
    bad_lw.write_text("LINUX_CLEANER_LOCK_WAIT=notanumber\n", encoding="utf-8")
    r_lw = run_ef(["-c", str(conf), "--env-file", str(bad_lw), "--dry-run"])
    assert r_lw.returncode == 1 and "--lock-wait" in r_lw.stderr, r_lw

    # 10. Turkish locale (tr_TR.UTF-8) handles I/i keys safely.
    loc_out = subprocess.run(["locale", "-a"], capture_output=True, text=True, check=False).stdout
    if re.search(r"^tr_TR\.utf-?8$", loc_out, flags=re.M | re.I):
        tr_env = tmp / "tr.env"
        tr_env.write_text("LINUX_CLEANER_RISK=medium\nLINUX_CLEANER_INVAL_KEY=1\n", encoding="utf-8")
        r_tr = run_ef(["-c", str(conf), "--env-file", str(tr_env), "--dry-run", "--json"], extra_env={"LC_ALL": "tr_TR.UTF-8"})
        assert r_tr.returncode == 0, (r_tr.returncode, r_tr.stdout, r_tr.stderr)
        assert "LINUX_CLEANER_INVAL_KEY" in r_tr.stderr, r_tr.stderr
        assert {t["name"] for t in json.loads(r_tr.stdout)["targets"]} == {"EF Safe", "EF Medium"}

    # 11. Invalid assigned boolean values warn once per key and remain off at run time;
    # all accepted boolean literals and empty assignments do not warn, nor do unassigned ambient values.
    bad_bool_env = tmp / "bad_bool.env"
    bad_bool_env.write_text(
        'LINUX_CLEANER_TRASH="on"\n'
        "LINUX_CLEANER_TRASH=on\n"
        "LINUX_CLEANER_FORCE=True\n"
        "LINUX_CLEANER_QUIET=2\n",
        encoding="utf-8",
    )
    r_bb = run_ef(
        ["-c", str(conf), "--env-file", str(bad_bool_env)],
        extra_env={"LINUX_CLEANER_TRASH": "1"},
    )
    assert r_bb.returncode == 0, (r_bb.returncode, r_bb.stdout, r_bb.stderr)
    for bad_key in ("LINUX_CLEANER_TRASH", "LINUX_CLEANER_FORCE", "LINUX_CLEANER_QUIET"):
        expected_warn = f"Warning: --env-file '{bad_bool_env}': ignoring invalid boolean value for '{bad_key}'."
        assert r_bb.stderr.count(expected_warn) == 1, (bad_key, r_bb.stderr)
    # Invalid LINUX_CLEANER_FORCE stays off (no deletion) and overrides ambient LINUX_CLEANER_TRASH=1 to off.
    assert (safe_dir / "s.dat").is_file(), "invalid LINUX_CLEANER_FORCE unexpectedly deleted files"
    assert "Trash mode: OFF" in r_bb.stdout, r_bb.stdout

    good_bool_env = tmp / "good_bool.env"
    good_bool_env.write_text(
        "LINUX_CLEANER_TRASH=on\n"
        'LINUX_CLEANER_TRASH="true"\n'
        "LINUX_CLEANER_QUIET=\n"
        "LINUX_CLEANER_DEBUG=0\n"
        "LINUX_CLEANER_NOTIFY=TRUE\n"
        "LINUX_CLEANER_FAIL_FAST=false\n"
        "LINUX_CLEANER_SKIP_ACTIONS=FALSE\n"
        "LINUX_CLEANER_NO_SUDO=no\n"
        "LINUX_CLEANER_RETRY_FAILED=NO\n"
        "LINUX_CLEANER_SKIP_IF_LOCKED=1\n"
        "LINUX_CLEANER_YES_DANGER=yes\n"
        "LINUX_CLEANER_FORCE=YES\n",
        encoding="utf-8",
    )
    r_gb = run_ef(
        ["-c", str(conf), "--env-file", str(good_bool_env), "--dry-run"],
        extra_env={"LINUX_CLEANER_JSON": "bogus_ambient"},
    )
    assert r_gb.returncode == 0, (r_gb.returncode, r_gb.stdout, r_gb.stderr)
    assert "ignoring invalid boolean value" not in r_gb.stderr, r_gb.stderr

    # 12. Replay the printed command with the same parent environment and closed stdin.
    profile = tmp / "apply profile.env"
    ambient = {"LINUX_CLEANER_FORCE": "1", "LINUX_CLEANER_CONFIG": conf.name}

    def replay_profile(file_force, *overrides, only_target=""):
        profile.write_text(
            f"LINUX_CLEANER_FORCE={file_force}\n"
            "LINUX_CLEANER_RISK=medium\n"
            f"LINUX_CLEANER_ONLY_TARGET_EXACT={only_target}\n"
            "LINUX_CLEANER_YES_DANGER=0\n"
            "LINUX_CLEANER_LOG_FORMAT=json\n",
            encoding="utf-8",
        )
        preview = run_ef(
            ["--env-file", profile.name, "--log", *overrides, "--dry-run"], extra_env=ambient, cwd=tmp,
        )
        assert preview.returncode == 0, preview
        line = next(line for line in preview.stdout.splitlines() if line.startswith("  cleaner --clean"))
        replay = run_ef(shlex.split(line)[1:], extra_env=ambient, cwd=tmp)
        assert replay.returncode == 0, replay
        return replay.stdout

    summary = replay_profile(0, "--risk", "safe", "--show-matches")
    assert "Cleanup aborted." in summary and "Targets: found=1 " in summary, summary
    assert (safe_dir / "s.dat").is_file() and (med_dir / "m.dat").is_file()

    interactive = replay_profile(1, "--interactive", "--only-target-exact", "EF Safe", only_target="EF Medium")
    assert "Clean target 'EF Safe'" in interactive and (safe_dir / "s.dat").is_file(), interactive

    danger_file = home / "danger.dat"
    danger_file.write_text("danger fixture", encoding="utf-8")
    with conf.open("a", encoding="utf-8") as config:
        config.write(f"danger|--exact|{danger_file}|Danger fixture|0||\n")
    # This profile selector is a literal NAME that the CLI would reject as an option argument.
    replay_profile(0, "--force", "--yes-danger", "--risk", "danger", only_target="--exact")
    assert not danger_file.exists() and (safe_dir / "s.dat").is_file() and (med_dir / "m.dat").is_file()
finally:
    shutil.rmtree(tmp, ignore_errors=True)
ENV_FILE_PY
  echo -e "${RED}FAIL: --env-file profile loading test failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --env-file safely loads systemd-style profiles, overrides ambient env, respects CLI overrides, warns on unknown keys, refuses shell execution and --init-env.${NC}"

# --env-file is pre-scanned from argv before the main parser, so the pre-scan must know
# every option that takes a value (else that value is read as a flag), and every
# LINUX_CLEANER_* key must be read after the file is loaded.
echo -e "\n${BOLD}Test Case: Env File Pre-Scan Knows Every Value Option${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" <<'ENVFILE_PRESCAN_PY'; then
import re, sys
src = open(sys.argv[1], encoding="utf-8").read()
help_opts = set()
for line in src.splitlines():
    m = re.match(r"^  (?:(-[A-Za-z]), )?(--[a-z-]+) [A-Z]", line)
    if m:
        if m.group(1):
            help_opts.add(m.group(1))
        help_opts.add(m.group(2))
help_opts.discard("--env-file")
assert len(help_opts) > 20, help_opts
start = src.index('_pre_args=("$@")')
end = src.index('load_cli_env_file "$ENV_FILE"', start)
block = src[start:end]
m = re.search(r"\n\s+([^)\n]*--config[^)\n]*)\)\n\s+_pre_i=\$\(\(_pre_i \+ 2\)\)", block)
assert m, "pre-scan value-option case arm not found"
prescan = {o for o in m.group(1).split("|") if o.startswith("-")}
missing = sorted(help_opts - prescan)
assert not missing, missing
# No LINUX_CLEANER_* mirror may be read before the env file is loaded.
early = [l for l in src[:src.index('load_cli_env_file "$ENV_FILE"')].splitlines()
         if re.search(r"\$\{LINUX_CLEANER_[A-Z0-9_]+:-", l)]
assert not early, early
ENVFILE_PRESCAN_PY
  echo -e "${RED}FAIL: the --env-file pre-scan misses a value option or a mirror is read before the file loads.${NC}"
  exit 1
fi
mkdir -p "$MOCK_HOME/.cache/envfile_lf_t"
printf 'x\n' > "$MOCK_HOME/.cache/envfile_lf_t/f"
printf 'safe|EnvFile LF|%s/.cache/envfile_lf_t|env file log format|0||\n' "$MOCK_HOME" > "$TEST_ENV_DIR/envfile_lf.conf"
printf 'LINUX_CLEANER_LOG=%s/envfile_ops.log\nLINUX_CLEANER_LOG_FORMAT=json\n' "$MOCK_HOME" > "$TEST_ENV_DIR/envfile_lf.env"
rm -f "$MOCK_HOME/envfile_ops.log"
envfile_lf_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --env-file "$TEST_ENV_DIR/envfile_lf.env" \
  --config "$TEST_ENV_DIR/envfile_lf.conf" --force </dev/null >/dev/null 2>&1 || envfile_lf_ec=$?
envfile_mv_err=$(HOME="$MOCK_HOME" "$CLEANER_SH" --max-duration --env-file "$TEST_ENV_DIR/envfile_missing.env" --dry-run </dev/null 2>&1 >/dev/null) || true
if [[ "$envfile_lf_ec" -ne 0 ]] || [[ ! -s "$MOCK_HOME/envfile_ops.log" ]] \
   || ! python3 -c 'import json,sys; [json.loads(l) for l in open(sys.argv[1]) if l.strip()]' "$MOCK_HOME/envfile_ops.log" 2>/dev/null \
   || ! grep -qF -- "--max-duration requires a value" <<< "$envfile_mv_err"; then
  echo -e "${RED}FAIL: --env-file LINUX_CLEANER_LOG_FORMAT=json was ignored, or a value option swallowed --env-file (ec=$envfile_lf_ec).${NC}"
  cat "$MOCK_HOME/envfile_ops.log" 2>/dev/null || true
  printf '%s\n' "$envfile_mv_err"
  exit 1
fi
echo -e "${GREEN}PASS: the --env-file pre-scan knows every value option and the file sets LINUX_CLEANER_LOG_FORMAT.${NC}"

# --help and --version exit at once, so a following --env-file must not be opened.
echo -e "\n${BOLD}Test Case: Help And Version Ignore Env File${NC}"
help_ef_ok=true
HOME="$MOCK_HOME" "$CLEANER_SH" --help --env-file "$TEST_ENV_DIR/no_such.env" </dev/null >/dev/null 2>&1 || help_ef_ok=false
HOME="$MOCK_HOME" "$CLEANER_SH" --env-file "$TEST_ENV_DIR/no_such.env" --version </dev/null >/dev/null 2>&1 || help_ef_ok=false
if [[ "$help_ef_ok" != true ]] || HOME="$MOCK_HOME" "$CLEANER_SH" --env-file "$TEST_ENV_DIR/no_such.env" --dry-run </dev/null >/dev/null 2>&1; then
  echo -e "${RED}FAIL: --help/--version opened --env-file, or a missing env file did not fail a real run.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --help and --version exit 0 without opening --env-file.${NC}"

# An inherited LINUX_CLEANER_FORCE=1 (the shipped env template sets it) must not make
# --dry-run --exit-code or --dry-run --show-matches refuse: --dry-run overrides it.
echo -e "\n${BOLD}Test Case: Preview Gates Ignore Inherited Force${NC}"
setup_mock_env
printf 'LINUX_CLEANER_FORCE=1\n' > "$TEST_ENV_DIR/force_env.env"
pgf_ec=0; pgf_sm_ec=0; pgf_cli_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --env-file "$TEST_ENV_DIR/force_env.env" --dry-run --exit-code </dev/null >/dev/null 2>"$TEST_ENV_DIR/force_env.err" || pgf_ec=$?
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" LINUX_CLEANER_FORCE=1 "$CLEANER_SH" --dry-run --show-matches </dev/null >/dev/null 2>>"$TEST_ENV_DIR/force_env.err" || pgf_sm_ec=$?
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --force --dry-run --exit-code </dev/null >/dev/null 2>&1 || pgf_cli_ec=$?
if grep -q 'cannot be combined' "$TEST_ENV_DIR/force_env.err" || [[ "$pgf_ec" -eq 1 || "$pgf_sm_ec" -ne 0 || "$pgf_cli_ec" -ne 1 ]]; then
  echo -e "${RED}FAIL: an inherited LINUX_CLEANER_FORCE refused a --dry-run preview gate, or CLI --force stopped being refused (ec=$pgf_ec sm=$pgf_sm_ec cli=$pgf_cli_ec).${NC}"
  cat "$TEST_ENV_DIR/force_env.err"
  exit 1
fi
echo -e "${GREEN}PASS: --dry-run --exit-code/--show-matches accept an inherited LINUX_CLEANER_FORCE; CLI --force stays refused.${NC}"

echo -e "\n${BOLD}Test Case: Doctor Trailing-Newline XDG_STATE_HOME Preservation${NC}"
setup_mock_env
doc_nl_xdg="$TEST_ENV_DIR/doc_state"$'\n\n'
mkdir -p "$doc_nl_xdg/linux-cleaner"
printf 'Saved: 2026-01-01T00:00:00\nResult: cleaned=1 skipped=0 failed=0 elapsed=1s\n' > "$doc_nl_xdg/linux-cleaner/last-report.txt"
doc_nl_ec=0
XDG_STATE_HOME="$doc_nl_xdg" PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --doctor --config "$TEST_ENV_DIR/test_cleaner.conf" < /dev/null > "$TEST_ENV_DIR/doc_nl.log" 2>&1 || doc_nl_ec=$?
if [[ $doc_nl_ec -ne 0 ]] \
   || ! grep -qxF "INFO: last cleanup: 2026-01-01T00:00:00 cleaned=1 skipped=0 failed=0 elapsed=1s" "$TEST_ENV_DIR/doc_nl.log"; then
  echo -e "${RED}FAIL: --doctor missed last-report.txt when XDG_STATE_HOME ended in trailing newlines (ec=$doc_nl_ec).${NC}"
  cat "$TEST_ENV_DIR/doc_nl.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: --doctor preserves trailing newlines in XDG_STATE_HOME when reading last-report.txt.${NC}"

echo -e "\n${BOLD}Test Case: Parse Size Bytes Zero-Padded Inputs${NC}"
setup_mock_env
rm -rf "$MOCK_HOME/.cache/linux-cleaner/quarantine"
if ! run_test_case "Min Reclaim Zero-Padded 1G" 0 "size_pad_1g.log" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --min-reclaim 0000000000000000001G --dry-run \
   || ! run_test_case "Min Reclaim Zero-Padded Zero" 0 "size_pad_zero.log" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --min-reclaim 000000000000000000000 --dry-run \
   || ! run_test_case "Purge Max-Size Zero-Padded 1K" 0 "size_pad_purge_1k.log" \
       --purge-sessions max-size:0000000000000000001K --force \
   || ! run_test_case "Min Reclaim Real Overflow Rejected" 1 "size_pad_overflow.log" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --min-reclaim 99999999999T --dry-run \
   || ! grep -qF "is too large." "$TEST_ENV_DIR/size_pad_overflow.log" \
   || ! run_test_case "Min Reclaim Padded Huge Overflow Rejected" 1 "size_pad_huge_overflow.log" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --min-reclaim 000000000000000000099999999999999999999 --dry-run \
   || ! grep -qF "is too large." "$TEST_ENV_DIR/size_pad_huge_overflow.log"; then
  echo -e "${RED}FAIL: parse_size_bytes zero-padded or overflow size handling failed.${NC}"
  cat "$TEST_ENV_DIR/size_pad_1g.log" "$TEST_ENV_DIR/size_pad_zero.log" "$TEST_ENV_DIR/size_pad_purge_1k.log" "$TEST_ENV_DIR/size_pad_overflow.log" "$TEST_ENV_DIR/size_pad_huge_overflow.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: parse_size_bytes accepts zero-padded valid sizes and rejects real 64-bit overflows.${NC}"

echo -e "\n${BOLD}Test Case: Shared Globstar Prefix Single Walk Cache${NC}"
setup_mock_env
shared_opt="$OUTSIDE_DIR/shared_opt"
mkdir -p "$shared_opt/p1/build/nested/build" \
         "$shared_opt/p2/.gemini/model_debug_logs" \
         "$shared_opt/p3/.codex/logs" \
         "$shared_opt/p4/builder" \
         "$shared_opt/sym_real/logs"
printf 'CMAKE_CACHE_MAJOR_VERSION:INTERNAL=3\n' > "$shared_opt/p1/build/CMakeCache.txt"
printf 'CMAKE_CACHE_MAJOR_VERSION:INTERNAL=3\n' > "$shared_opt/p1/build/nested/build/CMakeCache.txt"
printf 'not build\n' > "$shared_opt/p4/builder/readme.txt"
mkdir -p "$shared_opt/p5/.remember"
ln -s "$shared_opt/sym_real/logs" "$shared_opt/p5/.remember/logs"
shared_trace="$TEST_ENV_DIR/shared_find_trace.log"
: > "$shared_trace"
shared_real_find=$(command -v find)
cat > "$TEST_ENV_DIR/bin/find" <<SHARED_FIND
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$shared_trace"
exec "$shared_real_find" "\$@"
SHARED_FIND
chmod +x "$TEST_ENV_DIR/bin/find"
cat > "$TEST_ENV_DIR/shared_globstar.conf" <<EOF
safe|Build Output|$shared_opt/**/build*|C/C++ build trees|14||filter:cxx_build
safe|CMake Build Output|$shared_opt/**/cmake-build*|CMake build trees|14||filter:cxx_build
safe|Gemini Logs|$shared_opt/**/.gemini/model_debug_logs|Gemini logs|7||
safe|Codex Logs|$shared_opt/**/.codex/logs|Codex logs|7||
safe|Remember Logs|$shared_opt/**/.remember/logs|Remember logs|365||
EOF
if ! run_test_case "Shared Globstar Prefix List Targets" 0 "shared_globstar_list.log" \
       --config "$TEST_ENV_DIR/shared_globstar.conf" --list-targets --json; then
  rm -f "$TEST_ENV_DIR/bin/find"
  exit 1
fi
rm -f "$TEST_ENV_DIR/bin/find"
if ! python3 - "$TEST_ENV_DIR/shared_globstar_list.log" "$shared_opt" "$shared_trace" <<'SHARED_GLOB_PY'
import json, pathlib, sys
data = json.loads(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))
opt = sys.argv[2]
trace = pathlib.Path(sys.argv[3]).read_text(encoding="utf-8").splitlines()
opt_walks = [ln for ln in trace if ln.startswith(opt + " -mindepth")]
paths = sorted(t["path"] for t in data["targets"])
expected = sorted([
    f"{opt}/p1/build",
    f"{opt}/p2/.gemini/model_debug_logs",
    f"{opt}/p3/.codex/logs",
])
assert paths == expected, (paths, expected)
assert len(opt_walks) == 1, opt_walks
SHARED_GLOB_PY
then
  echo -e "${RED}FAIL: shared globstar prefix walk repeated find traversals or altered targets.${NC}"
  cat "$TEST_ENV_DIR/shared_globstar_list.log" "$shared_trace" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: shared /** rows reuse one cached directory walk and preserve filtering, pruning, and symlink refusal.${NC}"

echo -e "\n${BOLD}Test Case: Associative Quarantine Reference Lookup Scale And Partial Restore${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$MOCK_HOME" "$TEST_ENV_DIR" <<'QUAR_INDEX_PY'
import json, os, pathlib, subprocess, sys, time

cleaner, mock_home, test_dir = sys.argv[1:]
home = pathlib.Path(mock_home)
qbase = home / ".cache" / "linux-cleaner" / "quarantine"
state_dir = pathlib.Path(test_dir) / "quar_index_state"
state_dir.mkdir(parents=True, exist_ok=True)
env = {"TMPDIR": os.environ.get("TMPDIR", "/tmp"), "PATH": f"{test_dir}/bin:/usr/bin:/bin", "HOME": mock_home, "XDG_STATE_HOME": str(state_dir), "NO_COLOR": "1"}

# 1. 300 full targets + 1 aged nested target + 1 unrecorded entry must complete quickly and count 1 unrecorded.
sess = qbase / "2026-01-01_00-00-00"
sess.mkdir(parents=True, exist_ok=True)
meta_lines = []
for i in range(1, 301):
    (sess / f"{i}_t").mkdir()
    meta_lines.append(f"full|{i}_t|{home}/.cache/t_{i}|false|1000|1000\n")
(sess / "aged_dir" / "nested").mkdir(parents=True)
(sess / "aged_dir" / "nested" / "old.txt").write_text("old\n", encoding="utf-8")
meta_lines.append(f"aged|aged_dir/nested/old.txt|{home}/.cache/aged_dir|false|0|0\n")
(sess / "extra_unrec").mkdir()
(sess / "quarantine.meta").write_text("".join(meta_lines), encoding="utf-8")

t0 = time.monotonic()
proc = subprocess.run([cleaner, "--list-sessions", "--json"], env=env, capture_output=True, text=True, check=True)
dt = time.monotonic() - t0
data = json.loads(proc.stdout)
assert len(data["sessions"]) == 1, data
assert data["sessions"][0]["unrecorded_entry_count"] == 1, data["sessions"][0]
assert len(data["sessions"][0]["targets"]) == 301, len(data["sessions"][0]["targets"])
assert dt < 0.80, f"--list-sessions --json too slow for 300+ targets: {dt:.3f}s"

# 2. Partial restore with 200 records keeps only conflicted leftover record in quarantine.meta.
sess2 = qbase / "2026-01-02_00-00-00"
sess2.mkdir(parents=True, exist_ok=True)
meta2_lines = []
for i in range(1, 201):
    (sess2 / f"r_{i}").mkdir()
    (sess2 / f"r_{i}" / "f.txt").write_text("data\n", encoding="utf-8")
    meta2_lines.append(f"full|r_{i}|{home}/.cache/restore_dest_{i}|false|1000|1000\n")
(sess2 / "quarantine.meta").write_text("".join(meta2_lines), encoding="utf-8")
conflict = home / ".cache" / "restore_dest_200"
conflict.mkdir(parents=True, exist_ok=True)
(conflict / "keep.txt").write_text("keep\n", encoding="utf-8")

rproc = subprocess.run([cleaner, "--restore", "2026-01-02_00-00-00"], env=env, input="n\n", capture_output=True, text=True)
assert rproc.returncode == 1, (rproc.returncode, rproc.stdout, rproc.stderr)
remaining_meta = [ln for ln in (sess2 / "quarantine.meta").read_text(encoding="utf-8").splitlines() if ln]
assert len(remaining_meta) == 1 and remaining_meta[0].startswith("full|r_200|"), remaining_meta
assert (home / ".cache" / "restore_dest_1" / "f.txt").is_file()
assert (home / ".cache" / "restore_dest_199" / "f.txt").is_file()
assert (conflict / "keep.txt").is_file()
lproc = subprocess.run([cleaner, "--list-sessions", "--json"], env=env, capture_output=True, text=True, check=True)
ldata = {s["timestamp"]: s for s in json.loads(lproc.stdout)["sessions"]}
assert ldata["2026-01-02_00-00-00"]["unrecorded_entry_count"] == 0, ldata
QUAR_INDEX_PY
then
  echo -e "${RED}FAIL: quarantine associative reference indexing scale or partial restore test failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: associative quarantine reference lookup stays fast on 300+ entries and reconciles partial restores accurately.${NC}"

echo -e "\n${BOLD}Test Case: Pure Bash format_bytes Compatibility And Performance${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" <<'FORMAT_BYTES_PY'
import pathlib, re, subprocess, sys, time

text = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
m = re.search(r"^format_bytes\(\)\s*\{.*?^\}", text, re.M | re.S)
assert m is not None, "could not extract format_bytes"
fn_body = m.group(0)

cases = [
    ("0", "0 B"),
    ("1023", "1023 B"),
    ("1024", "1 KB"),
    ("1152", "1.12 KB"),
    ("1408", "1.38 KB"),
    ("1536", "1.50 KB"),
    ("1048570", "1023.99 KB"),
    ("1048571", "1 MB"),
    ("1048575", "1 MB"),
    ("1048576", "1 MB"),
    ("2147483648", "2 GB"),
    ("2199023255552", "2 TB"),
    ("9223372036854775807", "8388608 TB"),
]
script = fn_body + "\nPATH=\"\"\n" + "\n".join(f'printf "%s\\n" "$(format_bytes {val})"' for val, _ in cases)
proc = subprocess.run(["bash", "-euo", "pipefail", "-c", script], capture_output=True, text=True, check=True)
got = proc.stdout.splitlines()
expected = [exp for _, exp in cases]
assert got == expected, (got, expected)

perf_script = fn_body + '\nPATH=""\ni=0\nwhile (( i < 200 )); do\n  format_bytes 2199023255552 >/dev/null\n  i=$((i + 1))\ndone\n'
t0 = time.monotonic()
subprocess.run(["bash", "-euo", "pipefail", "-c", perf_script], check=True)
dt = time.monotonic() - t0
assert dt < 0.25, f"200 format_bytes calls took too long: {dt:.3f}s"
FORMAT_BYTES_PY
then
  echo -e "${RED}FAIL: pure bash format_bytes compatibility or performance check failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: standalone pure-bash format_bytes matches exact outputs with PATH='' and runs 200 calls in <0.25s.${NC}"

echo -e "\n${BOLD}Test Case: Config Validation And Target Inventory With Padded Whitespace${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$MOCK_HOME" "$TEST_ENV_DIR" <<'TRIM_TO_PY'
import json, os, pathlib, re, subprocess, sys, time

cleaner, mock_home, test_dir = sys.argv[1:]
text = pathlib.Path(cleaner).read_text(encoding="utf-8")
cnt = sum(len(re.findall(r"\$\(trim\b", ln)) for ln in text.splitlines())
assert cnt <= 10, f"expected <=10 $(trim ...) subshells, found {cnt}"

home = pathlib.Path(mock_home)
state_dir = pathlib.Path(test_dir) / "trim_to_state"
state_dir.mkdir(parents=True, exist_ok=True)
env = {
    "PATH": f"{test_dir}/bin:/usr/bin:/bin",
    "HOME": mock_home,
    "XDG_STATE_HOME": str(state_dir),
    "TMPDIR": os.environ.get("TMPDIR", "/tmp"),
    "NO_COLOR": "1",
}

prot_dir = home / ".cache" / "padded_protected"
prot_dir.mkdir(parents=True, exist_ok=True)
(prot_dir / "keep.txt").write_text("keep\n", encoding="utf-8")
target0 = home / ".cache" / "padded_0"
target0.mkdir(parents=True, exist_ok=True)
(target0 / "drop.txt").write_text("drop\n", encoding="utf-8")
(target0 / "excluded.txt").write_text("excl\n", encoding="utf-8")

cfg = pathlib.Path(test_dir) / "padded.conf"
rows = [f"\t protect \t | \t {prot_dir} \t \n"]
for i in range(300):
    tpath = home / ".cache" / ("padded_protected" if i == 1 else f"padded_{i}")
    rows.append(
        f"  safe \t | \t T_{i:03d}   |  {tpath}  | \t Desc {i}  | \t 0 \t |  | \t \n"
    )
cfg.write_text("".join(rows), encoding="utf-8")

subprocess.run([cleaner, "--config", str(cfg), "--check-config"], env=env, check=True, capture_output=True)

t0 = time.monotonic()
list_proc = subprocess.run(
    [cleaner, "--config", str(cfg), "--list-targets", "--json"],
    env=env,
    check=True,
    capture_output=True,
    text=True,
)
dt = time.monotonic() - t0
assert dt < 2.2, f"300-target --list-targets --json too slow: {dt:.3f}s"

targets = json.loads(list_proc.stdout)["targets"]
assert len(targets) == 300, len(targets)
assert targets[0]["name"] == "T_000", targets[0]
assert targets[0]["risk"] == "safe", targets[0]
assert targets[0]["path"] == str(target0), targets[0]
assert targets[0]["description"] == "Desc 0", targets[0]

# Padded --only-target patterns, --exclude, and protect rows trim in-process.
sel_proc = subprocess.run(
    [cleaner, "--config", str(cfg), "--only-target", "  T_000 ,  T_001  ", "--exclude", "  excluded.txt ,  *.bak ", "--dry-run", "--json"],
    env=env,
    check=True,
    capture_output=True,
    text=True,
)
sel_data = json.loads(sel_proc.stdout)
by_name = {t["name"]: t for t in sel_data["targets"]}
assert sorted(by_name) == ["T_000", "T_001"], by_name
assert by_name["T_000"]["status"] == "found", by_name["T_000"]
assert by_name["T_001"]["status"] == "protected", by_name["T_001"]

show_proc = subprocess.run(
    [cleaner, "--config", str(cfg), "--only-target", "  T_000  ", "--exclude", "  excluded.txt ,  *.bak ", "--dry-run", "--show-matches"],
    env=env,
    check=True,
    capture_output=True,
    text=True,
)
assert f"{target0}/drop.txt" in show_proc.stdout and f"{target0}/excluded.txt" not in show_proc.stdout, show_proc.stdout

tr_env = dict(env, LC_ALL="tr_TR.UTF-8")
subprocess.run([cleaner, "--config", str(cfg), "--check-config"], env=tr_env, check=True, capture_output=True)
TRIM_TO_PY
then
  echo -e "${RED}FAIL: config validation or target inventory whitespace trimming regression failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: config validation, target listing, protection, and filtering trim in-process cleanly and quickly.${NC}"

regression_env_quoted_whitespace() {
  setup_mock_env
  printf 'LINUX_CLEANER_RISK=  safe  \n' > "$TEST_ENV_DIR/whitespace.env"
  run_test_case "EnvironmentFile Quoted Whitespace" 0 "env_whitespace.log" \
    --config "$TEST_ENV_DIR/test_cleaner.conf" --env-file "$TEST_ENV_DIR/whitespace.env" --dry-run || return 1
  python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'ENV_WHITESPACE_PY'
import json
import os
import pathlib
import subprocess
import sys

cleaner, fixture = sys.argv[1], pathlib.Path(sys.argv[2])
home = fixture / "quoted-home"
home.mkdir()
cache = home / "cache"
cache.mkdir()
(cache / "keep").write_text("fixture data")
config = home / "quoted'config.conf \t"
config.write_text(f"safe|Quoted cache|{cache}|fixture|0||\n")
timer = home / ".config/linux-cleaner/env"
timer.parent.mkdir(parents=True)
systemctl = fixture / "bin/systemctl"
systemctl.write_text('#!/bin/sh\ncase "$3" in linux-cleaner-clean.timer) echo enabled;; *) echo disabled;; esac\n')
systemctl.chmod(0o755)
env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_", "JOURNAL_STREAM"))}
env.update(HOME=str(home), XDG_STATE_HOME=str(home / "state"), PATH=f"{fixture}/bin:/usr/bin:/bin", NO_COLOR="1")

def run(*args):
    return subprocess.run(["bash", cleaner, *args], env=env, stdin=subprocess.DEVNULL,
                          capture_output=True, text=True, timeout=30)

def doctor():
    result = run("--config", str(config), "--doctor")
    assert result.returncode == 0, result
    return next(line for line in result.stdout.splitlines() if ": daily timer plan:" in line)

# Paired quotes preserve trailing spaces/tabs and embedded quotes in a real filename.
for quote in ('"', "'"):
    path = config if quote == '"' else home / 'double"config.conf \t'
    path.write_text(config.read_text())
    timer.write_text(f"LINUX_CLEANER_CONFIG= {quote}{path}{quote} \t\nLINUX_CLEANER_RISK= safe \t\n")
    result = run("--env-file", str(timer), "--dry-run", "--json")
    assert result.returncode == 0, result
    assert json.loads(result.stdout)["config"] == str(path), result
    assert f" config={path} " in doctor() and "config not readable" not in doctor()

# Padded risk and integer values are literal invalid values, not normalized input.
for key, value, label in (("RISK", " \tmedium\t ", "invalid risk"),
                          ("TRASH_KEEP_DAYS", " \t7\t ", "invalid keep-days")):
    for quote in ('"', "'"):
        timer.write_text(f"LINUX_CLEANER_{key}={quote}{value}{quote}\n")
        result = run("--config", str(config), "--env-file", str(timer), "--dry-run")
        assert result.returncode == 1, result
        assert label in doctor(), doctor()
        if key == "RISK":
            note = run("--config", str(config), "--dry-run")
            assert f"Daily timer: enabled risk={value} env=" in note.stdout, note

# A padded quoted TRASH value must not turn permanent cleanup into quarantine.
for value, enabled in (("1", True), (" 1 ", False), ("true", True), ("\ttrue\t", False), ("   ", False)):
    for quote in ('"', "'"):
        timer.write_text(f"LINUX_CLEANER_TRASH={quote}{value}{quote}\n")
        result = run("--config", str(config), "--env-file", str(timer), "--dry-run")
        assert result.returncode == 0, result
        assert ("Trash mode: ON (Quarantine)" in result.stdout) == enabled, result
        assert ("invalid boolean value" in result.stderr) != enabled, result
        plan = doctor()
        assert ("deletion=quarantine" in plan) == enabled, plan
        assert ("invalid boolean LINUX_CLEANER_TRASH" in plan) != enabled, plan
assert (cache / "keep").read_text() == "fixture data"
print("PASS: quoted whitespace survives env-file loading, timer notes and doctor validation.")
ENV_WHITESPACE_PY
}
regression_env_quoted_whitespace

regression_init_env_effective_settings() {
  setup_mock_env
  local checkout="$TEST_ENV_DIR/init-env" env_dir="$MOCK_HOME/.config/linux-cleaner"
  local template="$checkout/examples/linux-cleaner.env.example" key contents
  mkdir -p "$checkout/examples"
  cp -- "$CLEANER_SH" "$checkout/cleaner.sh"
  local CLEANER_SH="$checkout/cleaner.sh"

  for key in TRASH TRASH_KEEP_DAYS RISK; do
    case "$key" in
      TRASH) contents=$'# LINUX_CLEANER_TRASH=1\n\tLINUX_CLEANER_TRASH = 0' ;;
      TRASH_KEEP_DAYS) contents='LINUX_CLEANER_TRASH_KEEP_DAYS = "0"' ;;
      RISK) contents=$'LINUX_CLEANER_RISK=safe\nLINUX_CLEANER_RISK\t= medium' ;;
    esac
    printf '%s' "$contents" > "$template"
    run_test_case "Init Env Refuses Spaced $key Conflict" 1 "init_env_conflict.log" \
      --init-env --trash --risk medium || return 1
    if ! grep -q 'conflicting' "$TEST_ENV_DIR/init_env_conflict.log" \
       || [[ -d "$env_dir" && -n "$(find "$env_dir" -mindepth 1 -print -quit)" ]]; then
      echo "FAIL: --init-env did not refuse the $key conflict cleanly."
      return 1
    fi
  done

  printf '%s\n' $'\tLINUX_CLEANER_TRASH = "YES"\r' 'LINUX_CLEANER_TRASH_KEEP_DAYS = 30' \
    'LINUX_CLEANER_RISK = safe' > "$template"
  # A successful writer can still leave an overriding line in the staged file.
  mkdir -p "$checkout/bin"
  cat > "$checkout/bin/awk" <<'STAGED_ENV_AWK'
#!/usr/bin/env bash
command -p awk "$@" || exit $?
printf '%s\n' 'LINUX_CLEANER_TRASH = 0'
STAGED_ENV_AWK
  chmod +x "$checkout/bin/awk"
  PATH="$checkout/bin:$PATH" run_test_case "Init Env Verifies Staged Profile" 1 "init_env_verify.log" \
    --init-env --trash || return 1
  if ! grep -qF 'failed verification for LINUX_CLEANER_TRASH=1' "$TEST_ENV_DIR/init_env_verify.log" \
     || [[ -n "$(find "$env_dir" -mindepth 1 -print -quit)" ]]; then
    echo "FAIL: --init-env did not discard the contradictory staged profile."
    return 1
  fi

  run_test_case "Init Env Effective Settings" 0 "init_env_spaced.log" \
    --init-env --trash --trash-keep-days 7 --risk medium || return 1
  run_test_case "Preview Init Env Effective Settings" 0 "init_env_preview.log" \
    --env-file "$env_dir/env" --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run || return 1
  if [[ "$(wc -l < "$env_dir/env")" -ne 3 ]] \
     || ! grep -qxF 'Trash mode: ON (Quarantine)' "$TEST_ENV_DIR/init_env_preview.log" \
     || ! grep -qxF 'Max Risk Level: medium' "$TEST_ENV_DIR/init_env_preview.log" \
     || ! grep -qxF 'LINUX_CLEANER_TRASH_KEEP_DAYS=7' "$env_dir/env" \
     || ! grep -qF -- "--env-file $env_dir/env" "$TEST_ENV_DIR/init_env_preview.log"; then
    echo "FAIL: the timer profile did not apply each requested setting in place."
    cat "$env_dir/env" "$TEST_ENV_DIR/init_env_preview.log"
    return 1
  fi
}
regression_init_env_effective_settings

regression_init_env_multiline_settings() {
  setup_mock_env
  local checkout="$TEST_ENV_DIR/init-env" dest="$MOCK_HOME/.config/linux-cleaner/env"
  local expected="$TEST_ENV_DIR/expected.env"
  mkdir -p "$checkout/examples"
  cp -- "$CLEANER_SH" "$checkout/cleaner.sh"
  local CLEANER_SH="$checkout/cleaner.sh"
  cat > "$checkout/examples/linux-cleaner.env.example" <<'TEMPLATE'
NOTE="Keep these examples as text.
# LINUX_CLEANER_NOTIFY=0
LINUX_CLEANER_RISK=danger
"
LINUX_CLEANER_RISK='old value
LINUX_CLEANER_YES_DANGER=1
'
# LINUX_CLEANER_NOTIFY=0
TEMPLATE
  cat > "$expected" <<'EXPECTED'
NOTE="Keep these examples as text.
# LINUX_CLEANER_NOTIFY=0
LINUX_CLEANER_RISK=danger
"
LINUX_CLEANER_RISK=safe
LINUX_CLEANER_NOTIFY=1
EXPECTED
  # systemd accepts a quote through EOF. Adding an LF here would disable trash.
  printf '%s' 'LINUX_CLEANER_TRASH="1' >> "$checkout/examples/linux-cleaner.env.example"
  printf '%s' 'LINUX_CLEANER_TRASH="1' >> "$expected"
  run_test_case "Init Env Replaces Whole Logical Assignments" 0 init_env_logical.log \
    --init-env --risk safe --notify || return 1
  diff -u "$expected" "$dest"
}
regression_init_env_multiline_settings
