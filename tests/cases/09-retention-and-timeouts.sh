# shellcheck shell=bash
# SPDX-License-Identifier: GPL-3.0-or-later
# shellcheck source=tests/lib/harness.sh
[[ -n "${CLEANER_TEST_HARNESS_LOADED:-}" ]] || source "$(dirname "${BASH_SOURCE[0]}")/../lib/harness.sh"
# --trash-keep-latest / LINUX_CLEANER_TRASH_KEEP_LATEST: after cleanup, keep at most
# the newest N quarantine sessions. Held sessions are skipped and still count toward N.
echo -e "\n${BOLD}Test Case: Trash Keep Latest${NC}"
setup_mock_env
tkl_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
tkl_fail() {
  echo -e "${RED}FAIL: $1${NC}"
  shift
  cat "$@" 2>/dev/null || true
  exit 1
}
tkl_reset_sessions() {
  rm -rf "$tkl_qbase"
  local name
  for name in 2026-01-01_00-00-00 2026-01-02_00-00-00 2026-01-03_00-00-00; do
    mkdir -p "$tkl_qbase/$name"
    printf 'x\n' > "$tkl_qbase/$name/payload"
  done
}
cat > "$TEST_ENV_DIR/tkl_idle.conf" <<'EOF'
safe|Absent Target|$HOME/.cache/tkl_absent|Never exists|0||
EOF
tkl_reset_sessions
if ! run_test_case "Trash Keep Latest Dry Run" 0 "tkl_dry.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run --trash --trash-keep-latest 2 \
   || ! grep -qF -- "--trash-keep-latest 2" "$TEST_ENV_DIR/tkl_dry.log" \
   || [[ ! -d "$tkl_qbase/2026-01-01_00-00-00" || ! -d "$tkl_qbase/2026-01-02_00-00-00" || ! -d "$tkl_qbase/2026-01-03_00-00-00" ]]; then
  tkl_fail "--dry-run with --trash-keep-latest removed a session or omitted the flag from Next:." "$TEST_ENV_DIR/tkl_dry.log"
fi
echo -e "${GREEN}PASS: --trash-keep-latest replays in Next: and purges nothing during --dry-run.${NC}"
if ! run_test_case "Trash Keep Latest Zero Rejected" 1 "tkl_zero.log" \
     --config "$TEST_ENV_DIR/tkl_idle.conf" --trash-keep-latest 0 \
   || ! grep -qF -- "--trash-keep-latest expects an integer count of at least 1" "$TEST_ENV_DIR/tkl_zero.log" \
   || ! run_test_case "Trash Keep Latest Zero Padded Rejected" 1 "tkl_zeros.log" \
     --config "$TEST_ENV_DIR/tkl_idle.conf" --trash-keep-latest 000 \
   || ! grep -qF -- "--trash-keep-latest expects an integer count of at least 1" "$TEST_ENV_DIR/tkl_zeros.log" \
   || ! run_test_case "Trash Keep Latest Word Rejected" 1 "tkl_word.log" \
     --config "$TEST_ENV_DIR/tkl_idle.conf" --trash-keep-latest weekly \
   || ! grep -qF -- "--trash-keep-latest expects an integer count of at least 1" "$TEST_ENV_DIR/tkl_word.log" \
   || ! run_test_case "Trash Keep Latest Missing Value" 1 "tkl_missing.log" \
     --config "$TEST_ENV_DIR/tkl_idle.conf" --trash-keep-latest \
   || ! grep -qF -- "--trash-keep-latest requires a count argument" "$TEST_ENV_DIR/tkl_missing.log" \
   || ! run_test_case "Trash Keep Latest Option Value" 1 "tkl_option.log" \
     --config "$TEST_ENV_DIR/tkl_idle.conf" --trash-keep-latest --dry-run \
   || ! grep -qF -- "Error: --trash-keep-latest requires a value, got option '--dry-run'." "$TEST_ENV_DIR/tkl_option.log" \
   || [[ ! -d "$tkl_qbase/2026-01-01_00-00-00" || ! -d "$tkl_qbase/2026-01-03_00-00-00" ]]; then
  tkl_fail "--trash-keep-latest accepted 0, 000, a word, or a missing value." \
    "$TEST_ENV_DIR/tkl_zero.log" "$TEST_ENV_DIR/tkl_zeros.log" "$TEST_ENV_DIR/tkl_word.log" "$TEST_ENV_DIR/tkl_missing.log" "$TEST_ENV_DIR/tkl_option.log"
fi
echo -e "${GREEN}PASS: --trash-keep-latest rejects 0, 000, non-numeric counts, and a missing value.${NC}"
if ! run_test_case "Trash Keep Latest Only Path Rejected" 1 "tkl_only_path.log" \
     --config "$TEST_ENV_DIR/tkl_idle.conf" --only-path "$MOCK_HOME" --trash-keep-latest 2 \
   || ! grep -qF -- "--trash-keep-latest" "$TEST_ENV_DIR/tkl_only_path.log" \
   || ! run_test_case "Trash Keep Latest List Sessions Rejected" 1 "tkl_list.log" \
     --trash-keep-latest 2 --list-sessions \
   || ! grep -qF -- "--trash-keep-latest applies only to cleanup" "$TEST_ENV_DIR/tkl_list.log" \
   || ! LINUX_CLEANER_TRASH_KEEP_LATEST=2 run_test_case "Trash Keep Latest Doctor Mode Rejected" 1 "tkl_doctor_mode.log" \
     --doctor \
   || ! grep -qF -- "--trash-keep-latest applies only to cleanup" "$TEST_ENV_DIR/tkl_doctor_mode.log"; then
  tkl_fail "--trash-keep-latest was accepted with --only-path or a non-cleanup mode." \
    "$TEST_ENV_DIR/tkl_only_path.log" "$TEST_ENV_DIR/tkl_list.log" "$TEST_ENV_DIR/tkl_doctor_mode.log"
fi
echo -e "${GREEN}PASS: --trash-keep-latest refuses --only-path and non-cleanup modes.${NC}"
if ! run_test_case "Trash Keep Latest Keeps Newest" 0 "tkl_keep.log" \
     --config "$TEST_ENV_DIR/tkl_idle.conf" --clean --trash --force --trash-keep-latest 2 \
   || [[ -d "$tkl_qbase/2026-01-01_00-00-00" ]] \
   || [[ ! -d "$tkl_qbase/2026-01-02_00-00-00" || ! -d "$tkl_qbase/2026-01-03_00-00-00" ]] \
   || ! grep -qF "Purged 2026-01-01_00-00-00" "$TEST_ENV_DIR/tkl_keep.log"; then
  tkl_fail "--trash-keep-latest 2 did not keep only the two newest sessions." "$TEST_ENV_DIR/tkl_keep.log"
fi
echo -e "${GREEN}PASS: --trash-keep-latest 2 keeps the two newest sessions when nothing needs cleaning.${NC}"
tkl_reset_sessions
rm -rf "$tkl_qbase/2026-01-03_00-00-00"
tkl_real_target="$MOCK_HOME/data/tkl_real"
mkdir -p "$tkl_real_target"
printf 'real-target-payload\n' > "$tkl_real_target/payload.dat"
cat > "$TEST_ENV_DIR/tkl_real.conf" << 'EOF'
safe|Real Target|$HOME/data/tkl_real|Real target to quarantine|0||
EOF

if ! run_test_case "Keep Latest Real Run" 0 "tkl_real.log" \
     --config "$TEST_ENV_DIR/tkl_real.conf" --clean --trash --force --trash-keep-latest 1 \
     --log "$MOCK_HOME/tkl_real_op.log" \
   || [[ -d "$tkl_qbase/2026-01-01_00-00-00" || -d "$tkl_qbase/2026-01-02_00-00-00" ]] \
   || [[ -e "$tkl_real_target/payload.dat" ]] \
   || ! grep -qF "Purged 2026-01-01_00-00-00" "$TEST_ENV_DIR/tkl_real.log" \
   || ! grep -qF "Purged 2026-01-02_00-00-00" "$TEST_ENV_DIR/tkl_real.log" \
   || ! grep -q "mode=quarantine .* target='Real Target' .* outcome=success" "$MOCK_HOME/tkl_real_op.log"; then
  tkl_fail "Keep Latest Real Run did not create its own session, purge older sessions, or log quarantine." "$TEST_ENV_DIR/tkl_real.log"
fi
tkl_real_sessions=()
while IFS= read -r -d '' d; do
  tkl_real_sessions+=("$d")
done < <(find "$tkl_qbase" -mindepth 1 -maxdepth 1 -type d -print0 2>/dev/null | sort -z)
if [[ "${#tkl_real_sessions[@]}" -ne 1 ]] \
   || [[ "${tkl_real_sessions[0]##*/}" == "2026-01-01_00-00-00" || "${tkl_real_sessions[0]##*/}" == "2026-01-02_00-00-00" ]] \
   || [[ -z "$(find "${tkl_real_sessions[0]}" -type f -name payload.dat -print -quit 2>/dev/null)" ]]; then
  tkl_fail "Keep Latest Real Run did not leave only the run's own newly created session." "$TEST_ENV_DIR/tkl_real.log"
fi
echo -e "${GREEN}PASS: --clean --trash --trash-keep-latest 1 creates a new session and keeps only that session.${NC}"
tkl_reset_sessions
: > "$tkl_qbase/2026-01-02_00-00-00/.hold"
# A real hold preserves the session mtime used on filesystems without birth times.
touch -r "$tkl_qbase/2026-01-02_00-00-00/payload" "$tkl_qbase/2026-01-02_00-00-00"
if ! run_test_case "Trash Keep Latest Skips Held" 0 "tkl_held.log" \
     --config "$TEST_ENV_DIR/tkl_idle.conf" --clean --trash --force --trash-keep-latest 1 \
   || [[ -d "$tkl_qbase/2026-01-01_00-00-00" ]] \
   || [[ ! -d "$tkl_qbase/2026-01-02_00-00-00" || ! -f "$tkl_qbase/2026-01-02_00-00-00/.hold" ]] \
   || [[ ! -d "$tkl_qbase/2026-01-03_00-00-00" ]] \
   || ! grep -qF "Skipping held session 2026-01-02_00-00-00" "$TEST_ENV_DIR/tkl_held.log"; then
  tkl_fail "--trash-keep-latest 1 purged a held session or the newest session." "$TEST_ENV_DIR/tkl_held.log"
fi
echo -e "${GREEN}PASS: --trash-keep-latest skips a held session and still counts it toward N.${NC}"
tkl_reset_sessions
: > "$tkl_qbase/2026-01-03_00-00-00/.hold"
if ! run_test_case "Trash Keep Latest Held Counts Toward N" 0 "tkl_held_count.log" \
     --config "$TEST_ENV_DIR/tkl_idle.conf" --clean --trash --force --trash-keep-latest 1 \
   || [[ -d "$tkl_qbase/2026-01-01_00-00-00" || -d "$tkl_qbase/2026-01-02_00-00-00" ]] \
   || [[ ! -d "$tkl_qbase/2026-01-03_00-00-00" || ! -f "$tkl_qbase/2026-01-03_00-00-00/.hold" ]]; then
  tkl_fail "--trash-keep-latest 1 did not count the held newest session toward N." "$TEST_ENV_DIR/tkl_held_count.log"
fi
echo -e "${GREEN}PASS: a held newest session occupies the keep-latest slot.${NC}"
tkl_reset_sessions
if ! LINUX_CLEANER_TRASH_KEEP_LATEST=1 run_test_case "Trash Keep Latest CLI Overrides Env" 0 "tkl_override.log" \
     --config "$TEST_ENV_DIR/tkl_idle.conf" --clean --trash --force --trash-keep-latest 3 \
   || [[ ! -d "$tkl_qbase/2026-01-01_00-00-00" || ! -d "$tkl_qbase/2026-01-02_00-00-00" || ! -d "$tkl_qbase/2026-01-03_00-00-00" ]] \
   || ! grep -qF "No quarantine sessions beyond the newest 3." "$TEST_ENV_DIR/tkl_override.log"; then
  tkl_fail "--trash-keep-latest 3 did not override LINUX_CLEANER_TRASH_KEEP_LATEST=1." "$TEST_ENV_DIR/tkl_override.log"
fi
echo -e "${GREEN}PASS: CLI --trash-keep-latest overrides LINUX_CLEANER_TRASH_KEEP_LATEST.${NC}"
if ! LINUX_CLEANER_TRASH_KEEP_LATEST=1 run_test_case "Trash Keep Latest Env Alone" 0 "tkl_env.log" \
     --config "$TEST_ENV_DIR/tkl_idle.conf" --clean --trash --force \
   || [[ -d "$tkl_qbase/2026-01-01_00-00-00" || -d "$tkl_qbase/2026-01-02_00-00-00" ]] \
   || [[ ! -d "$tkl_qbase/2026-01-03_00-00-00" ]]; then
  tkl_fail "LINUX_CLEANER_TRASH_KEEP_LATEST=1 did not keep only the newest session." "$TEST_ENV_DIR/tkl_env.log"
fi
echo -e "${GREEN}PASS: LINUX_CLEANER_TRASH_KEEP_LATEST keeps the newest session without a CLI flag.${NC}"
tkl_reset_sessions
if ! run_test_case "Trash Keep Latest Leading Zero" 0 "tkl_zero_ok.log" \
     --config "$TEST_ENV_DIR/tkl_idle.conf" --clean --trash --force --trash-keep-latest 01 \
   || [[ -d "$tkl_qbase/2026-01-01_00-00-00" || -d "$tkl_qbase/2026-01-02_00-00-00" ]] \
   || [[ ! -d "$tkl_qbase/2026-01-03_00-00-00" ]]; then
  tkl_fail "--trash-keep-latest 01 did not keep one session." "$TEST_ENV_DIR/tkl_zero_ok.log"
fi
echo -e "${GREEN}PASS: --trash-keep-latest 01 keeps the newest session.${NC}"
# A cleanup preview names the sessions inline retention would purge, read-only.
tkl_reset_sessions
tkl_all_sessions_kept() {
  [[ -d "$tkl_qbase/2026-01-01_00-00-00" && -d "$tkl_qbase/2026-01-02_00-00-00" && -d "$tkl_qbase/2026-01-03_00-00-00" ]]
}
tkl_preview_heading="Retention preview (a cleanup run would purge after cleaning):"
if ! run_test_case "Cleanup Dry Run Previews Inline Retention" 0 "tkl_preview.log" \
     --config "$TEST_ENV_DIR/tkl_idle.conf" --dry-run --trash --trash-keep-latest 2 \
   || ! grep -qF "$tkl_preview_heading" "$TEST_ENV_DIR/tkl_preview.log" \
   || ! grep -qF "=== Would purge Quarantine Sessions ===" "$TEST_ENV_DIR/tkl_preview.log" \
   || ! grep -qE '^  2026-01-01_00-00-00  size=' "$TEST_ENV_DIR/tkl_preview.log" \
   || grep -qE '^  2026-01-0[23]_00-00-00  size=' "$TEST_ENV_DIR/tkl_preview.log" \
   || grep -qF "Permanently delete" "$TEST_ENV_DIR/tkl_preview.log" \
   || ! tkl_all_sessions_kept; then
  tkl_fail "--dry-run --trash-keep-latest 2 did not list only the oldest session, or removed a session." "$TEST_ENV_DIR/tkl_preview.log"
fi
# Without --dry-run the default preview has DRY_RUN_EXPLICIT=false: it must still only list.
if ! run_test_case "Cleanup Default Preview Previews Inline Retention" 0 "tkl_preview_implicit.log" \
     --config "$TEST_ENV_DIR/tkl_idle.conf" --trash --trash-keep-latest 2 \
   || ! grep -qF "$tkl_preview_heading" "$TEST_ENV_DIR/tkl_preview_implicit.log" \
   || ! grep -qF "=== Would purge Quarantine Sessions ===" "$TEST_ENV_DIR/tkl_preview_implicit.log" \
   || ! grep -qE '^  2026-01-01_00-00-00  size=' "$TEST_ENV_DIR/tkl_preview_implicit.log" \
   || grep -qF "Permanently delete" "$TEST_ENV_DIR/tkl_preview_implicit.log" \
   || ! tkl_all_sessions_kept; then
  tkl_fail "The default cleanup preview with --trash-keep-latest 2 did not list read-only, or removed a session." "$TEST_ENV_DIR/tkl_preview_implicit.log"
fi
: > "$tkl_qbase/2026-01-02_00-00-00/.hold"
touch -r "$tkl_qbase/2026-01-02_00-00-00/payload" "$tkl_qbase/2026-01-02_00-00-00"
if ! run_test_case "Cleanup Dry Run Retention Preview Skips Held" 0 "tkl_preview_held.log" \
     --config "$TEST_ENV_DIR/tkl_idle.conf" --dry-run --trash --trash-keep-latest 1 \
   || ! grep -qF "Skipping held session 2026-01-02_00-00-00" "$TEST_ENV_DIR/tkl_preview_held.log" \
   || ! grep -qE '^  2026-01-01_00-00-00  size=' "$TEST_ENV_DIR/tkl_preview_held.log" \
   || grep -qE '^  2026-01-0[23]_00-00-00  size=' "$TEST_ENV_DIR/tkl_preview_held.log" \
   || ! tkl_all_sessions_kept || [[ ! -f "$tkl_qbase/2026-01-02_00-00-00/.hold" ]]; then
  tkl_fail "The retention preview did not mark the held session as skipped, or removed a session." "$TEST_ENV_DIR/tkl_preview_held.log"
fi
rm -f "$tkl_qbase/2026-01-02_00-00-00/.hold"
# A fresh successful report puts the --min-interval run inside its cooldown.
tkl_report="$XDG_STATE_HOME/linux-cleaner/last-report.txt"
mkdir -p "${tkl_report%/*}"
[[ ! -e "$tkl_report" ]] || mv -- "$tkl_report" "$tkl_report.tkl-saved"
printf 'Saved: %s\nPlan: mode=clean\n\nResult: cleaned=1 skipped=0 failed=0 elapsed=1s\n' \
  "$(date '+%Y-%m-%dT%H:%M:%S')" > "$tkl_report"
if ! run_test_case "Cleanup Dry Run Retention Preview Quiet" 0 "tkl_preview_quiet.log" \
     --config "$TEST_ENV_DIR/tkl_idle.conf" --dry-run --quiet --trash --trash-keep-latest 2 \
   || grep -qF "Retention preview" "$TEST_ENV_DIR/tkl_preview_quiet.log" \
   || grep -qF "2026-01-01_00-00-00" "$TEST_ENV_DIR/tkl_preview_quiet.log" \
   || ! run_test_case "Cleanup Dry Run Without Retention Options" 0 "tkl_preview_none.log" \
     --config "$TEST_ENV_DIR/tkl_idle.conf" --dry-run --trash \
   || grep -qF "Retention preview" "$TEST_ENV_DIR/tkl_preview_none.log" \
   || grep -qF "Would purge" "$TEST_ENV_DIR/tkl_preview_none.log" \
   || ! run_test_case "Cleanup Dry Run Retention Preview JSON" 0 "tkl_preview_json.log" \
     --config "$TEST_ENV_DIR/tkl_idle.conf" --dry-run --json --trash --trash-keep-latest 2 \
   || grep -qF "Retention preview" "$TEST_ENV_DIR/tkl_preview_json.log" \
   || grep -qF "Would purge" "$TEST_ENV_DIR/tkl_preview_json.log" \
   || ! run_test_case "Cleanup Dry Run Retention Preview Min Interval" 0 "tkl_preview_cool.log" \
     --config "$TEST_ENV_DIR/tkl_idle.conf" --dry-run --trash --trash-keep-latest 2 --min-interval 3600 \
   || ! grep -qF "within --min-interval 3600" "$TEST_ENV_DIR/tkl_preview_cool.log" \
   || grep -qF "Retention preview" "$TEST_ENV_DIR/tkl_preview_cool.log" \
   || ! tkl_all_sessions_kept; then
  tkl_fail "A quiet, JSON, cooldown or retention-free dry run printed a retention preview, or a session disappeared." \
    "$TEST_ENV_DIR/tkl_preview_quiet.log" "$TEST_ENV_DIR/tkl_preview_none.log" \
    "$TEST_ENV_DIR/tkl_preview_json.log" "$TEST_ENV_DIR/tkl_preview_cool.log"
fi
rm -f -- "$tkl_report"
[[ ! -e "$tkl_report.tkl-saved" ]] || mv -- "$tkl_report.tkl-saved" "$tkl_report"
echo -e "${GREEN}PASS: a cleanup dry run lists the sessions inline retention would purge and modifies nothing.${NC}"
tkl_bin="$TEST_ENV_DIR/tkl_bin"
mkdir -p "$tkl_bin" "$MOCK_HOME/.config/linux-cleaner"
cat > "$tkl_bin/systemctl" <<'TKL_SC'
#!/usr/bin/env bash
if [[ "${1:-}" == "--user" && "${2:-}" == "is-enabled" ]]; then
  case "${3:-}" in
    linux-cleaner-clean.timer) echo "enabled"; exit 0 ;;
    linux-cleaner-retention.timer) echo "disabled"; exit 1 ;;
    linux-cleaner-monitor.timer) echo "disabled"; exit 1 ;;
  esac
fi
exit 1
TKL_SC
chmod +x "$tkl_bin/systemctl"
printf 'LINUX_CLEANER_TRASH=1\nLINUX_CLEANER_TRASH_KEEP_LATEST=2\n' > "$MOCK_HOME/.config/linux-cleaner/env"
tkl_doc_ec=0
PATH="$tkl_bin:$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --doctor --config "$TEST_ENV_DIR/test_cleaner.conf" \
  < /dev/null > "$TEST_ENV_DIR/tkl_doc.txt" 2>&1 || tkl_doc_ec=$?
if [[ "$tkl_doc_ec" -ne 0 ]] \
   || ! grep -qF "keep-days=none keep-latest=2" "$TEST_ENV_DIR/tkl_doc.txt" \
   || grep -q "quarantine retention" "$TEST_ENV_DIR/tkl_doc.txt"; then
  tkl_fail "--doctor did not treat LINUX_CLEANER_TRASH_KEEP_LATEST=2 as a quarantine bound (ec=$tkl_doc_ec)." "$TEST_ENV_DIR/tkl_doc.txt"
fi
tkl_doc_ec=0
PATH="$tkl_bin:$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --doctor --json --config "$TEST_ENV_DIR/test_cleaner.conf" \
  < /dev/null > "$TEST_ENV_DIR/tkl_doc.json" 2>"$TEST_ENV_DIR/tkl_doc_json.err" || tkl_doc_ec=$?
if [[ "$tkl_doc_ec" -ne 0 ]] || ! python3 - "$TEST_ENV_DIR/tkl_doc.json" <<'TKL_JSON'
import json, sys
doc = json.load(open(sys.argv[1]))
plan = doc["daily_timer_plan"]
assert plan["keep_latest"] == "2", plan
assert plan["keep_days"] is None, plan
assert doc["quarantine_retention"]["warn"] is False, doc["quarantine_retention"]
TKL_JSON
then
  tkl_fail "--doctor --json did not expose keep_latest or still warned about quarantine retention (ec=$tkl_doc_ec)." \
    "$TEST_ENV_DIR/tkl_doc.json" "$TEST_ENV_DIR/tkl_doc_json.err"
fi
printf 'LINUX_CLEANER_TRASH=1\nLINUX_CLEANER_TRASH_KEEP_LATEST=0\n' > "$MOCK_HOME/.config/linux-cleaner/env"
tkl_doc_ec=0
PATH="$tkl_bin:$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --doctor --config "$TEST_ENV_DIR/test_cleaner.conf" \
  < /dev/null > "$TEST_ENV_DIR/tkl_doc_bad.txt" 2>&1 || tkl_doc_ec=$?
if [[ "$tkl_doc_ec" -ne 0 ]] \
   || ! grep -qF "keep-latest=0" "$TEST_ENV_DIR/tkl_doc_bad.txt" \
   || ! grep -qF "; invalid trash-keep-latest" "$TEST_ENV_DIR/tkl_doc_bad.txt" \
   || ! grep -q "quarantine retention" "$TEST_ENV_DIR/tkl_doc_bad.txt"; then
  tkl_fail "--doctor accepted LINUX_CLEANER_TRASH_KEEP_LATEST=0 as a retention bound (ec=$tkl_doc_ec)." "$TEST_ENV_DIR/tkl_doc_bad.txt"
fi
printf 'LINUX_CLEANER_ONLY_PATH=%s\nLINUX_CLEANER_TRASH_KEEP_LATEST=2\n' "$MOCK_HOME" > "$MOCK_HOME/.config/linux-cleaner/monitor.env"
tkl_doc_ec=0
PATH="$tkl_bin:$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --doctor --config "$TEST_ENV_DIR/test_cleaner.conf" \
  < /dev/null > "$TEST_ENV_DIR/tkl_doc_mon.txt" 2>&1 || tkl_doc_ec=$?
if [[ "$tkl_doc_ec" -ne 0 ]] \
   || ! grep -qF "combines LINUX_CLEANER_ONLY_PATH with LINUX_CLEANER_TRASH_KEEP_LATEST" "$TEST_ENV_DIR/tkl_doc_mon.txt"; then
  tkl_fail "--doctor did not warn when monitor.env combines only-path with trash-keep-latest (ec=$tkl_doc_ec)." "$TEST_ENV_DIR/tkl_doc_mon.txt"
fi
echo -e "${GREEN}PASS: --doctor accepts a valid LINUX_CLEANER_TRASH_KEEP_LATEST bound and rejects 0 and only-path conflicts.${NC}"

# --hold-session / --release-session: a held session survives every purge selector and
# inline retention (even with --force), keeps its original mtime, and still retires
# through a complete restore.
echo -e "\n${BOLD}Test Case: Session Hold${NC}"
setup_mock_env
hold_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
hold_a="$hold_qbase/2020-01-01_00-00-00"
hold_make_session() {
  local sess="$hold_qbase/$1"
  mkdir -p "$sess"
  printf 'payload\n' > "$sess/0_payload"
  printf 'full|0_payload|%s/.cache/hold_dest_%s|false|%s|%s\n' \
    "$MOCK_HOME" "$1" "$(id -u)" "$(id -g)" > "$sess/quarantine.meta"
  touch -d '40 days ago' "$sess"
}
hold_fail() {
  echo -e "${RED}FAIL: $1${NC}"
  shift
  cat "$@" 2>/dev/null || true
  exit 1
}
hold_make_session 2020-01-01_00-00-00
hold_make_session 2020-01-02_00-00-00
hold_make_session 2020-01-03_00-00-00
hold_mtime=$(stat -c %Y "$hold_a")
if ! run_test_case "Hold Session" 0 "hold_set.log" --hold-session 2020-01-01_00-00-00 \
   || ! grep -qF "Held session 2020-01-01_00-00-00" "$TEST_ENV_DIR/hold_set.log" \
   || [[ ! -f "$hold_a/.hold" || -L "$hold_a/.hold" ]] \
   || [[ "$(stat -c %a "$hold_a/.hold")" != 600 ]] \
   || [[ "$(stat -c %Y "$hold_a")" != "$hold_mtime" ]]; then
  hold_fail "--hold-session did not create a private marker without changing the session mtime." "$TEST_ENV_DIR/hold_set.log"
fi
if ! run_test_case "Hold Session Again" 0 "hold_again.log" --hold-session 2020-01-01_00-00-00 \
   || ! grep -qF "Session 2020-01-01_00-00-00 is already held." "$TEST_ENV_DIR/hold_again.log"; then
  hold_fail "a repeated --hold-session did not report the existing hold." "$TEST_ENV_DIR/hold_again.log"
fi
echo -e "${GREEN}PASS: --hold-session writes a private marker and keeps the session mtime.${NC}"

if ! run_test_case "Hold Listed" 0 "hold_list.log" --list-sessions \
   || ! grep -qE '^  2020-01-01_00-00-00  size=.*  held$' "$TEST_ENV_DIR/hold_list.log" \
   || grep -qE '^  2020-01-02_00-00-00  .*held' "$TEST_ENV_DIR/hold_list.log" \
   || grep -q 'Unrecorded entries' "$TEST_ENV_DIR/hold_list.log" \
   || ! run_test_case "Hold Listed JSON" 0 "hold_list.json" --list-sessions --json \
   || ! python3 - "$TEST_ENV_DIR/hold_list.json" <<'HOLD_JSON'
import json, sys
sessions = {s["timestamp"]: s for s in json.load(open(sys.argv[1]))["sessions"]}
assert sessions["2020-01-01_00-00-00"]["held"] is True, sessions
assert sessions["2020-01-02_00-00-00"]["held"] is False, sessions
assert all(s["unrecorded_entry_count"] == 0 for s in sessions.values()), sessions
assert all(s["healthy"] is True and s["problem_record_count"] == 0 for s in sessions.values()), sessions
assert json.load(open(sys.argv[1]))["corrupted_count"] == 0
HOLD_JSON
then
  hold_fail "--list-sessions did not show the hold or counted the marker as unrecorded." "$TEST_ENV_DIR/hold_list.log" "$TEST_ENV_DIR/hold_list.json"
fi
echo -e "${GREEN}PASS: --list-sessions shows the hold in text and JSON without an unrecorded entry.${NC}"

for hold_selector in all older-than:30 max-size:1 keep-latest:1; do
  hold_make_session 2020-01-02_00-00-00
  hold_make_session 2020-01-03_00-00-00
  hold_log="hold_purge_${hold_selector%%:*}.log"
  if ! run_test_case "Held Session Survives Purge ${hold_selector}" 0 "$hold_log" \
         --purge-sessions "$hold_selector" --force \
     || [[ ! -f "$hold_a/0_payload" || ! -f "$hold_a/.hold" ]] \
     || [[ -d "$hold_qbase/2020-01-02_00-00-00" ]] \
     || ! grep -qF "Skipping held session 2020-01-01_00-00-00" "$TEST_ENV_DIR/$hold_log" \
     || grep -qF "Purged 2020-01-01_00-00-00" "$TEST_ENV_DIR/$hold_log"; then
    hold_fail "--purge-sessions $hold_selector --force deleted the held session or purged nothing else." "$TEST_ENV_DIR/$hold_log"
  fi
done
echo -e "${GREEN}PASS: every bulk purge selector skips a held session even with --force.${NC}"

if ! run_test_case "Held Named Purge Refused" 1 "hold_purge_named.log" \
       --purge-sessions 2020-01-01_00-00-00 --force \
   || ! grep -qF "Quarantine session '2020-01-01_00-00-00' is held" "$TEST_ENV_DIR/hold_purge_named.log" \
   || [[ ! -f "$hold_a/0_payload" ]]; then
  hold_fail "a named purge of a held session was not refused." "$TEST_ENV_DIR/hold_purge_named.log"
fi
# The 03 session survived keep-latest:1. Recreating 02 now makes it the latest,
# even on a filesystem with whole-second timestamps.
sleep 1
hold_make_session 2020-01-02_00-00-00
if ! run_test_case "Hold Latest" 0 "hold_latest.log" --hold-session latest \
   || [[ ! -f "$hold_qbase/2020-01-02_00-00-00/.hold" ]] \
   || ! run_test_case "Held Latest Purge Refused" 1 "hold_purge_latest.log" --purge-sessions latest --force \
   || ! grep -qF "Quarantine session '2020-01-02_00-00-00' is held" "$TEST_ENV_DIR/hold_purge_latest.log" \
   || [[ ! -d "$hold_qbase/2020-01-02_00-00-00" || ! -d "$hold_qbase/2020-01-03_00-00-00" ]] \
   || ! run_test_case "Release Latest" 0 "hold_release_latest.log" --release-session latest \
   || [[ -e "$hold_qbase/2020-01-02_00-00-00/.hold" ]]; then
  hold_fail "a latest purge of a held session was not refused, or picked another session." \
    "$TEST_ENV_DIR/hold_latest.log" "$TEST_ENV_DIR/hold_purge_latest.log" "$TEST_ENV_DIR/hold_release_latest.log"
fi
echo -e "${GREEN}PASS: named and latest purges of a held session are refused without touching other sessions.${NC}"

# Inline retention skips the hold and still retires the unheld aged sessions.
if ! run_test_case "Held Session Survives Inline Retention" 0 "hold_inline.log" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --clean --trash --force --trash-keep-days 7 \
   || [[ ! -f "$hold_a/0_payload" ]] \
   || [[ -d "$hold_qbase/2020-01-02_00-00-00" ]] \
   || ! grep -qF "Skipping held session 2020-01-01_00-00-00" "$TEST_ENV_DIR/hold_inline.log"; then
  hold_fail "--trash-keep-days retention deleted the held session or skipped unheld ones." "$TEST_ENV_DIR/hold_inline.log"
fi
echo -e "${GREEN}PASS: --trash-keep-days retention skips a held session.${NC}"

# Any entry named .hold counts as a hold: a hold only ever makes purge delete less.
hold_make_session 2020-01-04_00-00-00
mkdir "$hold_qbase/2020-01-04_00-00-00/.hold"
touch -d '40 days ago' "$hold_qbase/2020-01-04_00-00-00"
if ! run_test_case "Hold Directory Marker Fails Closed" 0 "hold_dir_marker.log" --purge-sessions older-than:30 --force \
   || [[ ! -f "$hold_qbase/2020-01-04_00-00-00/0_payload" ]] \
   || ! grep -qF "Skipping held session 2020-01-04_00-00-00" "$TEST_ENV_DIR/hold_dir_marker.log"; then
  hold_fail "a non-file .hold entry did not keep its session." "$TEST_ENV_DIR/hold_dir_marker.log"
fi
echo -e "${GREEN}PASS: a non-file .hold entry still protects its session.${NC}"

for hold_bad in ../x a/b . ..; do
  for hold_flag in --hold-session --release-session; do
    if ! run_test_case "Unsafe Hold Name ${hold_flag} ${hold_bad}" 1 "hold_bad.log" "$hold_flag" "$hold_bad" \
       || ! grep -qF "Invalid session name '$hold_bad'" "$TEST_ENV_DIR/hold_bad.log"; then
      hold_fail "$hold_flag '$hold_bad' was not refused as an invalid session name." "$TEST_ENV_DIR/hold_bad.log"
    fi
  done
done
echo -e "${GREEN}PASS: --hold-session and --release-session refuse unsafe session names.${NC}"

for hold_combo in "--hold-session latest --release-session latest" "--release-session latest --dry-run" \
  "--hold-session latest --json" "--hold-session latest --purge-sessions all --force" "--hold-session latest --restore latest" \
  "--hold-session latest --clean" "--release-session latest --interactive"; do
  # shellcheck disable=SC2086  # each combo is intentionally word-split into flags and values
  if ! run_test_case "Hold Combination ${hold_combo}" 1 "hold_combo.log" $hold_combo \
     || ! grep -qE -- '--(hold|release)-session cannot be combined with' "$TEST_ENV_DIR/hold_combo.log" \
     || [[ ! -f "$hold_a/.hold" || ! -f "$hold_a/0_payload" ]]; then
    hold_fail "'$hold_combo' was not refused before touching any session." "$TEST_ENV_DIR/hold_combo.log"
  fi
done
echo -e "${GREEN}PASS: hold modes refuse every other mode, --dry-run, and --json.${NC}"

if ! run_test_case "Release Session" 0 "hold_release.log" --release-session 2020-01-01_00-00-00 \
   || [[ -e "$hold_a/.hold" || -L "$hold_a/.hold" ]] \
   || [[ "$(stat -c %Y "$hold_a")" != "$hold_mtime" ]] \
   || ! run_test_case "Release Session Again" 0 "hold_release_again.log" --release-session 2020-01-01_00-00-00 \
   || ! grep -qF "Session 2020-01-01_00-00-00 is not held." "$TEST_ENV_DIR/hold_release_again.log" \
   || ! run_test_case "Released Session Expires" 0 "hold_release_purge.log" --purge-sessions older-than:30 --force \
   || [[ -d "$hold_a" ]]; then
  hold_fail "--release-session did not restore normal expiry with the original mtime." \
    "$TEST_ENV_DIR/hold_release.log" "$TEST_ENV_DIR/hold_release_again.log" "$TEST_ENV_DIR/hold_release_purge.log"
fi
echo -e "${GREEN}PASS: --release-session removes the hold and the session expires on its original age.${NC}"

setup_mock_env
hold_make_session 2020-01-05_00-00-00
if ! run_test_case "Hold Before Restore" 0 "hold_restore_set.log" --hold-session 2020-01-05_00-00-00 \
   || ! run_test_case "Complete Restore Of Held Session" 0 "hold_restore.log" --restore 2020-01-05_00-00-00 \
   || [[ -d "$hold_qbase/2020-01-05_00-00-00" ]] \
   || [[ "$(cat "$MOCK_HOME/.cache/hold_dest_2020-01-05_00-00-00" 2>/dev/null)" != payload ]]; then
  hold_fail "a complete restore of a held session did not retire it." "$TEST_ENV_DIR/hold_restore_set.log" "$TEST_ENV_DIR/hold_restore.log"
fi
echo -e "${GREEN}PASS: a complete restore removes the hold marker and retires the session.${NC}"

# --hold-session and --release-session record mode=hold / mode=release events
# in text and --log-format json operation logs on success and failure.
setup_mock_env
hold_make_session 2020-01-06_00-00-00
hold_text_log="$MOCK_HOME/.cache/linux-cleaner/hold_ops.log"
hold_json_log="$MOCK_HOME/.cache/linux-cleaner/hold_ops.jsonl"
if ! run_test_case "Hold Session Writes Text Operation Log" 0 "hold_log_set.log" \
       --hold-session 2020-01-06_00-00-00 --log "$hold_text_log" \
   || ! run_test_case "Hold Session Again Does Not Duplicate Log" 0 "hold_log_again.log" \
       --hold-session 2020-01-06_00-00-00 --log "$hold_text_log" \
   || ! run_test_case "Release Session Writes Text Operation Log" 0 "hold_log_rel.log" \
       --release-session 2020-01-06_00-00-00 --log "$hold_text_log" \
   || ! run_test_case "Release Session Again Does Not Duplicate Log" 0 "hold_log_rel_again.log" \
       --release-session 2020-01-06_00-00-00 --log "$hold_text_log" \
   || ! mkdir "$hold_qbase/2020-01-06_00-00-00/.hold" \
   || ! run_test_case "Release Failure Writes Text Operation Log" 1 "hold_log_rel_fail.log" \
       --release-session 2020-01-06_00-00-00 --log "$hold_text_log" \
   || ! rmdir "$hold_qbase/2020-01-06_00-00-00/.hold" \
   || [[ "$(grep -c " mode=hold session='2020-01-06_00-00-00' outcome=success$" "$hold_text_log" 2>/dev/null)" -ne 1 ]] \
   || [[ "$(grep -c " mode=release session='2020-01-06_00-00-00' outcome=success$" "$hold_text_log" 2>/dev/null)" -ne 1 ]] \
   || [[ "$(grep -c " mode=release session='2020-01-06_00-00-00' outcome=failed$" "$hold_text_log" 2>/dev/null)" -ne 1 ]]; then
  hold_fail "--hold-session / --release-session did not write expected text operation-log records." \
    "$TEST_ENV_DIR/hold_log_set.log" "$TEST_ENV_DIR/hold_log_rel.log" "$TEST_ENV_DIR/hold_log_rel_fail.log" "$hold_text_log"
fi
if [[ "$EUID" -ne 0 ]]; then
  chmod 0500 "$hold_qbase/2020-01-06_00-00-00"
  hold_fail_rc=0
  run_test_case "Hold Failure Writes Text Operation Log" 1 "hold_log_set_fail.log" \
    --hold-session 2020-01-06_00-00-00 --log "$hold_text_log" || hold_fail_rc=$?
  chmod 0700 "$hold_qbase/2020-01-06_00-00-00"
  if [[ "$hold_fail_rc" -ne 0 ]] \
     || [[ "$(grep -c " mode=hold session='2020-01-06_00-00-00' outcome=failed$" "$hold_text_log" 2>/dev/null)" -ne 1 ]]; then
    hold_fail "failed --hold-session did not write mode=hold outcome=failed to text operation log." \
      "$TEST_ENV_DIR/hold_log_set_fail.log" "$hold_text_log"
  fi
fi
if ! run_test_case "Hold Session Writes JSON Operation Log" 0 "hold_jlog_set.log" \
       --hold-session 2020-01-06_00-00-00 --log "$hold_json_log" --log-format json \
   || ! run_test_case "Release Session Writes JSON Operation Log" 0 "hold_jlog_rel.log" \
       --release-session 2020-01-06_00-00-00 --log "$hold_json_log" --log-format json \
   || ! mkdir "$hold_qbase/2020-01-06_00-00-00/.hold" \
   || ! run_test_case "Release Failure Writes JSON Operation Log" 1 "hold_jlog_rel_fail.log" \
       --release-session 2020-01-06_00-00-00 --log "$hold_json_log" --log-format json \
   || ! rmdir "$hold_qbase/2020-01-06_00-00-00/.hold" \
   || ! python3 - "$hold_json_log" <<'HOLD_LOG_JSON'
import json, sys
rows = [json.loads(line) for line in open(sys.argv[1], encoding="utf-8") if line.strip()]
assert [(r["mode"], r["action"], r["session"], r["outcome"]) for r in rows] == [
    ("hold", "hold", "2020-01-06_00-00-00", "success"),
    ("release", "release", "2020-01-06_00-00-00", "success"),
    ("release", "release", "2020-01-06_00-00-00", "failed"),
], rows
for r in rows:
    assert r["target"] is None and r["id"] is None and r["path"] is None and r["bytes"] is None, r
    assert r["timestamp"] and r["ts"] == r["timestamp"], r
HOLD_LOG_JSON
then
  hold_fail "--hold-session / --release-session did not write expected NDJSON operation-log records." \
    "$TEST_ENV_DIR/hold_jlog_set.log" "$TEST_ENV_DIR/hold_jlog_rel.log" "$TEST_ENV_DIR/hold_jlog_rel_fail.log" "$hold_json_log"
fi
echo -e "${GREEN}PASS: --hold-session and --release-session record mode=hold/release in text and NDJSON operation logs.${NC}"
unset -f hold_make_session hold_fail

# --report --json: emit machine-readable JSON for the saved cleanup report
# (completed, nothing_to_clean, skipped_below_min_reclaim, and interrupted runs),
# or exit 1 when no report exists yet.
setup_mock_env
rjson_state_dir="$XDG_STATE_HOME/linux-cleaner"
rjson_report_file="$rjson_state_dir/last-report.txt"
rm -rf "$XDG_STATE_HOME"

if ! run_test_case "Report JSON Without Report" 1 "report_json_missing.log" \
       --report --json \
   || ! grep -qx 'No cleanup report yet.' "$TEST_ENV_DIR/report_json_missing.log"; then
  echo -e "${RED}FAIL: --report --json did not exit 1 with 'No cleanup report yet.' when no report exists.${NC}"
  cat "$TEST_ENV_DIR/report_json_missing.log" 2>/dev/null || true
  exit 1
fi

mkdir -p "$MOCK_HOME/.cache/rjson_target"
truncate -s 1537 "$MOCK_HOME/.cache/rjson_target/file.txt"
cat > "$TEST_ENV_DIR/rjson.conf" <<'EOF'
safe|Report JSON Target|$HOME/.cache/rjson_target/file.txt|Report JSON test target|0||
EOF

if ! run_test_case "Report JSON Seed Cleanup" 0 "report_json_seed.log" \
       --config "$TEST_ENV_DIR/rjson.conf" --clean --trash --force; then
  exit 1
fi

if ! run_test_case "Report JSON After Cleanup" 0 "report_json_clean.log" \
       --report --json \
   || ! python3 -m json.tool < "$TEST_ENV_DIR/report_json_clean.log" > "$TEST_ENV_DIR/report_json_clean_parsed.out" 2>"$TEST_ENV_DIR/report_json_clean.err" \
   || ! python3 - "$TEST_ENV_DIR/report_json_clean_parsed.out" <<'PY'
import json, re, sys
with open(sys.argv[1], encoding="utf-8") as fh:
    d = json.load(fh)
assert re.match(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}$", d["saved"]), d
assert d["result"] == "completed", d
assert d["cleaned"] == 1 and isinstance(d["cleaned"], int), d
assert d["skipped"] == 0 and isinstance(d["skipped"], int), d
assert d["failed"] == 0 and isinstance(d["failed"], int), d
assert isinstance(d["elapsed_seconds"], int) and d["elapsed_seconds"] >= 0, d
assert d["failed_targets"] == [], d
assert isinstance(d["quarantine_session"], str) and "/quarantine/" in d["quarantine_session"], d
assert d["interrupted"] is None, d
assert d["budget_stopped"] is None, d
assert d["fail_fast_stopped"] is None, d
assert d["retention_failed"] is None, d
assert (d["quarantined_bytes"], d["permanent_bytes"]) == (1537, 0), d
PY
then
  echo -e "${RED}FAIL: --report --json after cleanup did not emit valid expected JSON.${NC}"
  cat "$TEST_ENV_DIR/report_json_clean.log" "$TEST_ENV_DIR/report_json_clean.err" 2>/dev/null || true
  exit 1
fi

# Verify nothing_to_clean and skipped_below_min_reclaim result variants as well.
if ! run_test_case "Report JSON Seed Nothing To Clean" 0 "report_json_empty_seed.log" \
       --config "$TEST_ENV_DIR/rjson.conf" --clean --force \
   || ! "$CLEANER_SH" --report --json > "$TEST_ENV_DIR/report_json_empty.log" 2>&1 \
   || ! python3 -m json.tool < "$TEST_ENV_DIR/report_json_empty.log" > "$TEST_ENV_DIR/report_json_empty_parsed.out" \
   || ! python3 - "$TEST_ENV_DIR/report_json_empty_parsed.out" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as fh:
    d = json.load(fh)
assert d["result"] == "nothing_to_clean", d
assert (d["quarantined_bytes"], d["permanent_bytes"]) == (0, 0), d
assert d["cleaned"] is None and d["skipped"] is None and d["failed"] is None and d["elapsed_seconds"] is None, d
assert d["failed_targets"] == [] and d["quarantine_session"] is None and d["interrupted"] is None, d
PY
then
  echo -e "${RED}FAIL: --report --json after nothing-to-clean run did not match schema.${NC}"
  cat "$TEST_ENV_DIR/report_json_empty.log" 2>/dev/null || true
  exit 1
fi

mkdir -p "$MOCK_HOME/.cache/rjson_target"
printf 'tiny\n' > "$MOCK_HOME/.cache/rjson_target/file.txt"
if ! run_test_case "Report JSON Seed Min Reclaim" 0 "report_json_min_seed.log" \
       --config "$TEST_ENV_DIR/rjson.conf" --clean --force --min-reclaim 10M \
   || ! "$CLEANER_SH" --report --json > "$TEST_ENV_DIR/report_json_min.log" 2>&1 \
   || ! python3 -m json.tool < "$TEST_ENV_DIR/report_json_min.log" > "$TEST_ENV_DIR/report_json_min_parsed.out" \
   || ! python3 - "$TEST_ENV_DIR/report_json_min_parsed.out" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as fh:
    d = json.load(fh)
assert d["result"] == "skipped_below_min_reclaim", d
assert (d["quarantined_bytes"], d["permanent_bytes"]) == (0, 0), d
assert d["cleaned"] is None and d["skipped"] is None and d["failed"] is None and d["elapsed_seconds"] is None, d
assert d["failed_targets"] == [] and d["quarantine_session"] is None and d["interrupted"] is None, d
PY
then
  echo -e "${RED}FAIL: --report --json after --min-reclaim skip did not match schema.${NC}"
  cat "$TEST_ENV_DIR/report_json_min.log" 2>/dev/null || true
  exit 1
fi

# Exact permanent bytes survive human rounding; declining another run preserves them.
truncate -s 1537 "$MOCK_HOME/.cache/rjson_target/file.txt"
if ! run_test_case "Report JSON Seed Permanent Bytes" 0 "report_permanent_seed.log" \
       --config "$TEST_ENV_DIR/rjson.conf" --clean --force \
   || ! run_test_case "Report JSON Permanent Bytes" 0 "report_permanent.json" --report --json \
   || ! python3 - "$TEST_ENV_DIR/report_permanent.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert (d["quarantined_bytes"], d["permanent_bytes"]) == (0, 1537), d
PY
then
  echo -e "${RED}FAIL: saved report rounded permanent byte accounting.${NC}"
  exit 1
fi
cp "$rjson_report_file" "$TEST_ENV_DIR/report_before_cancel.txt"
truncate -s 1537 "$MOCK_HOME/.cache/rjson_target/file.txt"
if ! run_test_case "Report Cancel Preserves Bytes" 0 "report_cancel.log" \
       --config "$TEST_ENV_DIR/rjson.conf" --clean \
   || ! grep -q 'Cleanup aborted' "$TEST_ENV_DIR/report_cancel.log" \
   || ! cmp -s "$rjson_report_file" "$TEST_ENV_DIR/report_before_cancel.txt" \
   || [[ ! -f "$MOCK_HOME/.cache/rjson_target/file.txt" ]]; then
  echo -e "${RED}FAIL: cancelled cleanup replaced the previous byte report.${NC}"
  exit 1
fi

for byte_case in incomplete negative leading-zero decimal trailing-text; do
  case "$byte_case" in
    incomplete) byte_record='Accounted bytes: quarantined=0' ;;
    negative) byte_record='Accounted bytes: quarantined=0 permanent=-1' ;;
    leading-zero) byte_record='Accounted bytes: quarantined=01 permanent=2' ;;
    decimal) byte_record='Accounted bytes: quarantined=0 permanent=1.5' ;;
    trailing-text) byte_record='Accounted bytes: quarantined=0 permanent=1 extra' ;;
  esac
  printf 'Saved: 2026-10-17T12:34:56\nResult: nothing to clean\nReclaimed: quarantined=0 B permanent=0 B\n%s\n' \
    "$byte_record" > "$rjson_report_file"
  if ! run_test_case "Report JSON Malformed Bytes ($byte_case)" 0 "report_malformed.json" --report --json \
     || ! python3 - "$TEST_ENV_DIR/report_malformed.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert d["quarantined_bytes"] is None and d["permanent_bytes"] is None, d
PY
  then
    echo -e "${RED}FAIL: malformed byte record became a numeric report ($byte_case).${NC}"
    exit 1
  fi
done

# Historical interrupted report: rounded text must not become exact byte counts.
cat > "$rjson_report_file" <<'EOF'
Saved: 2026-10-17T12:34:56
Plan: mode=clean risk=safe config=/tmp/rjson.conf
Targets: found=3 clean/missing=0 skipped=1 blocked=0 protected=0 unsafe/symlink=0 root=0
Reclaimable by risk: safe=12.00 KB medium=0 B danger=0 B

Result: cleaned=1 skipped=1 failed=2 elapsed=4s
Failed targets: Alpha Cache, Beta Build
Reclaimed: quarantined=0 B permanent=4.00 KB
Interrupted: SIGTERM before all targets finished
EOF

if ! run_test_case "Report JSON After Interrupted Cleanup" 0 "report_json_interrupted.log" \
       --report --json \
   || ! python3 -m json.tool < "$TEST_ENV_DIR/report_json_interrupted.log" > "$TEST_ENV_DIR/report_json_interrupted_parsed.out" 2>"$TEST_ENV_DIR/report_json_interrupted.err" \
   || ! python3 - "$TEST_ENV_DIR/report_json_interrupted_parsed.out" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as fh:
    d = json.load(fh)
assert d == {
    "saved": "2026-10-17T12:34:56",
    "result": "completed",
    "cleaned": 1,
    "skipped": 1,
    "failed": 2,
    "elapsed_seconds": 4,
    "failed_targets": ["Alpha Cache", "Beta Build"],
    "failed_target_ids": ["alpha_cache", "beta_build"],
    "not_attempted_targets": [],
    "quarantine_session": None,
    "interrupted": "SIGTERM",
    "budget_stopped": None,
    "fail_fast_stopped": None,
    "free_goal_stopped": None,
    "retention_failed": None,
    "quarantined_bytes": None,
    "permanent_bytes": None,
}, d
PY
then
  echo -e "${RED}FAIL: --report --json after interrupted cleanup did not emit expected JSON.${NC}"
  cat "$TEST_ENV_DIR/report_json_interrupted.log" "$TEST_ENV_DIR/report_json_interrupted.err" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: --report --json emits valid JSON matching the saved report and exits 1 when absent.${NC}"

# Exact failure records preserve NAME boundaries and bytes across shared save paths.
for failed_names_case in completed retention interrupted; do
  setup_mock_env
  export MOCK_FAILED_NAMES_HOME="$MOCK_HOME"
  python3 - "$TEST_ENV_DIR" "$MOCK_HOME" "$failed_names_case" <<'FAILED_NAMES_CONFIG'
import json, pathlib, sys
root, home = map(pathlib.Path, sys.argv[1:3])
names = ['Comma, Cache', 'Ordinary "quoted" \\name\tinside\b\f\v\x01\r\x1b[31mred\x1b[0m end']
rows = []
payloads = {}
for name, leaf, action in [(names[0], "action", "action:uv_cache_prune"),
                           (names[1], "ordinary", ""),
                           ("Signal Target", "signal", "")][:3 if sys.argv[3] == "interrupted" else 2]:
    target = home / ".cache/exact-failures" / leaf
    target.mkdir(parents=True)
    payload = target / "payload"
    payload.write_text(leaf + " payload\n")
    payloads[str(payload)] = payload.read_text()
    rows.append(f"safe|{name}|{target}|Exact failed name fixture|0||{action}\n")
session = home / ".cache/linux-cleaner/quarantine/2099-01-01_00-00-00"
session.mkdir(parents=True)
for leaf in ("payload", "quarantine.meta"):
    path = session / leaf
    path.write_text("keep recovery data\n")
    payloads[str(path)] = path.read_text()
(root / "failed_names.conf").write_text("".join(rows))
(root / "failed_names_expected.json").write_text(json.dumps(dict(names=names, payloads=payloads)))
FAILED_NAMES_CONFIG
  cat > "$TEST_ENV_DIR/bin/uv" <<'FAILED_NAMES_UV'
#!/usr/bin/env bash
exit 73
FAILED_NAMES_UV
  cat > "$TEST_ENV_DIR/bin/rm" <<'FAILED_NAMES_RM'
#!/usr/bin/env bash
for arg; do
  if [[ "$arg" == "$MOCK_FAILED_NAMES_HOME/.cache/exact-failures/ordinary" ]]; then
    exit 73
  elif [[ "$arg" == "$MOCK_FAILED_NAMES_HOME/.cache/exact-failures/signal" ]]; then
    kill -TERM "$PPID"
    exit 73
  fi
done
real_rm=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v rm)
exec "$real_rm" "$@"
FAILED_NAMES_RM
  chmod +x "$TEST_ENV_DIR/bin/uv" "$TEST_ENV_DIR/bin/rm"
  failed_names_args=()
  failed_names_exit=1
  [[ "$failed_names_case" == retention ]] && failed_names_args+=(--trash-keep-days 7)
  [[ "$failed_names_case" == interrupted ]] && failed_names_exit=143
  if ! run_test_case "Report Exact Failed Names ($failed_names_case)" "$failed_names_exit" "failed_names_run.log" \
       --config "$TEST_ENV_DIR/failed_names.conf" --clean --force "${failed_names_args[@]}" \
     || ! run_test_case "Report JSON Exact Failed Names ($failed_names_case)" 0 "failed_names_report.json" --report --json \
     || ! python3 - "$TEST_ENV_DIR" "$XDG_STATE_HOME" "$failed_names_case" <<'FAILED_NAMES_JSON'
import json, pathlib, sys
root, state = map(pathlib.Path, sys.argv[1:3])
expected = json.loads((root / "failed_names_expected.json").read_text())
report = json.loads((root / "failed_names_report.json").read_text())
assert report["failed_targets"] == expected["names"], report
assert report["failed_target_ids"] == ["comma_cache", "ordinary_quoted_name_inside_31mred_0m_end"], report
assert report["failed"] == len(expected["names"]) == 2 and report["cleaned"] == 0, report
assert report["interrupted"] == ("SIGTERM" if sys.argv[3] == "interrupted" else None), report
assert report["retention_failed"] is (False if sys.argv[3] == "retention" else None), report
assert (report["quarantined_bytes"], report["permanent_bytes"]) == (0, 0), report
saved = (state / "linux-cleaner/last-report.txt").read_bytes()
records = [line[len(b"Failed target: "):] for line in saved.split(b"\n") if line.startswith(b"Failed target: ")]
assert records == [name.encode() for name in expected["names"]], records
stdout = (root / "failed_names_run.log").read_bytes()
assert b"\nFailed targets: " in stdout and b"\nFailed target: " not in stdout, stdout
for path, contents in expected["payloads"].items():
    assert pathlib.Path(path).read_text() == contents, path
FAILED_NAMES_JSON
  then
    echo -e "${RED}FAIL: exact failed NAMEs, counts, or payload changed ($failed_names_case).${NC}"
    exit 1
  fi
done
unset MOCK_FAILED_NAMES_HOME
echo -e "${GREEN}PASS: exact failed NAMEs survive completion, retention rewrites, and interrupted saves.${NC}"

# Inline retention outcomes are saved independently of cleanup-target failures.
setup_retention_report() {
  setup_mock_env
  retention_old="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-01-01_00-00-00"
  retention_target="$MOCK_HOME/.cache/retention_target"
  mkdir -p "$retention_old" "$retention_target"
  printf 'old payload\n' > "$retention_old/payload"
  printf 'full|payload|%s/prior|false|%s|%s\n' "$MOCK_HOME" "$(id -u)" "$(id -g)" > "$retention_old/quarantine.meta"
  touch -d '10 days ago' "$retention_old"
  printf 'target payload\n' > "$retention_target/file"
  printf 'safe|Retention Target|%s|retention report fixture|0||\n' "$retention_target" > "$TEST_ENV_DIR/retention_report.conf"
  export MOCK_RETENTION_MODE="$1" MOCK_RETENTION_OLD="$retention_old" MOCK_RETENTION_TARGET="$retention_target"
  cat > "$TEST_ENV_DIR/bin/rm" <<'RETENTION_RM'
#!/usr/bin/env bash
for arg; do
  case "$MOCK_RETENTION_MODE" in
    completed|nothing|min-reclaim|min-free|standalone)
      # Purge removes the payload entries before the session directory itself.
      [[ "$arg" == "$MOCK_RETENTION_OLD" || "$arg" == "$MOCK_RETENTION_OLD"/* ]] && exit 1 ;;
    target-failed)
      [[ "$arg" == "$MOCK_RETENTION_TARGET" ]] && exit 1 ;;
    TERM|KILL)
      if [[ "$arg" == "$MOCK_RETENTION_OLD" || "$arg" == "$MOCK_RETENTION_OLD"/* ]]; then
        kill -s "$MOCK_RETENTION_MODE" "$PPID"
        exit 1
      fi ;;
  esac
done
real_rm=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v rm)
exec "$real_rm" "$@"
RETENTION_RM
  cat > "$TEST_ENV_DIR/bin/find" <<'RETENTION_FIND'
#!/usr/bin/env bash
if [[ "$MOCK_RETENTION_MODE" == enumeration && "${1:-}" == "${MOCK_RETENTION_OLD%/*}" ]]; then
  exit 1
fi
real_find=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v find)
exec "$real_find" "$@"
RETENTION_FIND
  chmod +x "$TEST_ENV_DIR/bin/rm" "$TEST_ENV_DIR/bin/find"
}

for retention_case in completed nothing min-reclaim enumeration target-failed cancelled; do
  setup_retention_report "$retention_case"
  retention_credited_bytes=$(du -sb "$retention_target" | cut -f1)
  case "$retention_case" in
    nothing|min-reclaim|target-failed|cancelled) retention_credited_bytes=0 ;;
  esac
  retention_args=(--force)
  retention_exit=1
  retention_failed=true
  case "$retention_case" in
    nothing|cancelled) rm -rf "$retention_target" ;;
    min-reclaim) retention_args+=(--min-reclaim 1G) ;;
  esac
  if [[ "$retention_case" == cancelled ]]; then
    retention_args=()
    retention_exit=0
  fi
  [[ "$retention_case" == target-failed || "$retention_case" == cancelled ]] && retention_failed=false
  if ! run_test_case "Retention Report ($retention_case)" "$retention_exit" "retention_run.log" \
       --config "$TEST_ENV_DIR/retention_report.conf" --clean --trash-keep-days 7 "${retention_args[@]}" \
     || ! grep -qx "Retention failed: $retention_failed" "$TEST_ENV_DIR/retention_run.log" \
     || ! grep -qx "Retention failed: $retention_failed" "$XDG_STATE_HOME/linux-cleaner/last-report.txt" \
     || ! run_test_case "Retention Report JSON ($retention_case)" 0 "retention_report.json" --report --json \
     || ! python3 - "$TEST_ENV_DIR/retention_report.json" "$retention_case" "$retention_credited_bytes" <<'RETENTION_JSON'
import json, sys
d = json.load(open(sys.argv[1]))
case = sys.argv[2]
assert (d["quarantined_bytes"], d["permanent_bytes"]) == (0, int(sys.argv[3])), d
assert d["retention_failed"] is (case not in ("target-failed", "cancelled")), d
expected = {"nothing": "nothing_to_clean", "cancelled": "nothing_to_clean", "min-reclaim": "skipped_below_min_reclaim"}.get(case, "completed")
assert d["result"] == expected, d
if expected == "completed":
    assert d["failed"] == (1 if case == "target-failed" else 0), d
    assert d["cleaned"] == (0 if case == "target-failed" else 1), d
else:
    assert d["failed"] is None and d["cleaned"] is None, d
assert d["failed_targets"] == (["Retention Target"] if case == "target-failed" else []), d
RETENTION_JSON
  then
    echo -e "${RED}FAIL: inline retention outcome was lost or changed target counts ($retention_case).${NC}"
    cat "$TEST_ENV_DIR/retention_run.log" "$TEST_ENV_DIR/retention_report.json" 2>/dev/null || true
    exit 1
  fi
  if [[ "$retention_case" == target-failed ]]; then
    [[ ! -e "$retention_old" && -f "$retention_target/file" ]] || exit 1
  else
    grep -qx 'old payload' "$retention_old/payload" || exit 1
  fi
done

# Require history.tsv to hold exactly one record whose fields 2-5 and 7-8 are
# the given values; field 6 (elapsed) is '-' when the counters are, else a count.
retention_history_is() {
  python3 - "$XDG_STATE_HOME/linux-cleaner/history.tsv" "$@" <<'RETENTION_HISTORY_PY'
import re, sys
lines = open(sys.argv[1]).read().splitlines()
assert len(lines) == 1, lines
fields = lines[0].split("\t")
assert len(fields) == 8, fields
assert re.fullmatch(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}", fields[0]), fields
assert fields[1:5] + fields[6:8] == sys.argv[2:8], (fields, sys.argv[2:8])
if fields[2] == "-":
    assert fields[5] == "-", fields
else:
    assert re.fullmatch(r"0|[1-9][0-9]*", fields[5]), fields
RETENTION_HISTORY_PY
}

setup_retention_report TERM
retention_credited_bytes=$(du -sb "$retention_target" | cut -f1)
mkdir -p "$XDG_STATE_HOME/linux-cleaner"
printf 'Saved: 2000-01-01T00:00:00\nResult: nothing to clean\n' > "$XDG_STATE_HOME/linux-cleaner/last-report.txt"
if ! run_test_case "Retention Interrupted Keeps Current Report" 143 "retention_interrupted.log" \
       --config "$TEST_ENV_DIR/retention_report.conf" --clean --force --trash-keep-days 7 \
   || ! grep -Fxq 'Interrupted: SIGTERM during quarantine retention' "$XDG_STATE_HOME/linux-cleaner/last-report.txt" \
   || ! run_test_case "Retention Interrupted Report Health" 1 "retention_interrupted_health.log" --report --check-health 60 \
   || ! grep -Fq 'cleanup was interrupted' "$TEST_ENV_DIR/retention_interrupted_health.log" \
   || ! run_test_case "Retention Interrupted Report JSON" 0 "retention_interrupted.json" --report --json \
   || ! python3 - "$TEST_ENV_DIR/retention_interrupted.json" "$retention_credited_bytes" <<'RETENTION_INTERRUPTED'
import json, sys
d = json.load(open(sys.argv[1]))
assert d["result"] == "completed" and d["cleaned"] == 1 and d["failed"] == 0, d
assert d["saved"] != "2000-01-01T00:00:00" and d["retention_failed"] is None, d
assert d["interrupted"] == "SIGTERM", d
assert (d["quarantined_bytes"], d["permanent_bytes"]) == (0, int(sys.argv[2])), d
RETENTION_INTERRUPTED
then
  echo -e "${RED}FAIL: interruption during retention lost the current cleanup report.${NC}"
  exit 1
fi
grep -qx 'old payload' "$retention_old/payload" || exit 1
if ! retention_history_is interrupted 1 0 0 0 "$retention_credited_bytes"; then
  echo -e "${RED}FAIL: SIGTERM during retention did not append exactly one interrupted history record.${NC}"
  cat "$XDG_STATE_HOME/linux-cleaner/history.tsv" 2>/dev/null || true
  exit 1
fi

setup_retention_report TERM
if ! run_test_case "Retention Interrupted Keeps Min-Reclaim Skip Report" 143 "retention_skip_interrupted.log" \
       --config "$TEST_ENV_DIR/retention_report.conf" --clean --force --min-reclaim 1G --trash-keep-days 7 \
   || ! grep -Fxq 'Result: skipped below --min-reclaim 1G' "$XDG_STATE_HOME/linux-cleaner/last-report.txt" \
   || ! grep -Fxq 'Interrupted: SIGTERM during quarantine retention' "$XDG_STATE_HOME/linux-cleaner/last-report.txt" \
   || ! run_test_case "Retention Interrupted Skip Report Health" 1 "retention_skip_interrupted_health.log" --report --check-health 60 \
   || ! grep -Fq 'cleanup was interrupted' "$TEST_ENV_DIR/retention_skip_interrupted_health.log" \
   || ! grep -qx 'old payload' "$retention_old/payload" \
   || ! grep -qx 'target payload' "$retention_target/file"; then
  echo -e "${RED}FAIL: interruption during retention lost the skip report or changed payloads.${NC}"
  exit 1
fi
if ! retention_history_is interrupted - - - 0 0; then
  echo -e "${RED}FAIL: SIGTERM during a min-reclaim skip's retention did not append exactly one interrupted history record.${NC}"
  cat "$XDG_STATE_HOME/linux-cleaner/history.tsv" 2>/dev/null || true
  exit 1
fi

for retention_case in completed min-reclaim; do
  setup_retention_report KILL
  retention_args=()
  retention_credited_bytes=$(du -sb "$retention_target" | cut -f1)
  if [[ "$retention_case" == min-reclaim ]]; then
    retention_args=(--min-reclaim 1G)
    retention_credited_bytes=0
  fi
  if ! LINUX_CLEANER_METRICS_FILE="$TEST_ENV_DIR/retention.prom" run_test_case "SIGKILL During Retention ($retention_case)" 137 "retention_killed.log" \
         --config "$TEST_ENV_DIR/retention_report.conf" --clean --force --trash-keep-days 7 "${retention_args[@]}" \
     || ! run_test_case "SIGKILL Retention Report Health ($retention_case)" 1 "retention_health.log" --report --check-health 60 \
     || ! grep -Fxq 'Result: incomplete (retention pending)' "$TEST_ENV_DIR/retention_health.log" \
     || ! grep -Fxq 'Unhealthy: cleanup did not finish (killed or still running).' "$TEST_ENV_DIR/retention_health.log" \
     || ! grep -qx 'old payload' "$retention_old/payload" \
     || [[ -e "$TEST_ENV_DIR/retention.prom" ]] \
     || ! run_test_case "SIGKILL Retention Report JSON ($retention_case)" 0 "retention_killed.json" --report --json \
     || ! python3 - "$TEST_ENV_DIR/retention_killed.json" "$retention_case" "$retention_credited_bytes" <<'RETENTION_KILLED'
import json, sys
report = json.load(open(sys.argv[1]))
assert report["result"] == "incomplete" and report["retention_failed"] is None and report["interrupted"] is None, report
assert (report["quarantined_bytes"], report["permanent_bytes"]) == (0, int(sys.argv[3])), report
if sys.argv[2] == "completed":
    assert report["target_result"] == "completed" and (report["cleaned"], report["skipped"], report["failed"]) == (1, 0, 0), report
else:
    assert report["target_result"] == "skipped_below_min_reclaim" and report["cleaned"] is None, report
RETENTION_KILLED
  then
    echo -e "${RED}FAIL: SIGKILL during retention lost the target outcome or published success ($retention_case).${NC}"
    exit 1
  fi
  # A killed run never reaches the history append: no record, not even a file.
  if [[ -e "$XDG_STATE_HOME/linux-cleaner/history.tsv" || -L "$XDG_STATE_HOME/linux-cleaner/history.tsv" ]]; then
    echo -e "${RED}FAIL: SIGKILL during retention left a history record ($retention_case).${NC}"
    cat "$XDG_STATE_HOME/linux-cleaner/history.tsv" 2>/dev/null || true
    exit 1
  fi
  if [[ "$retention_case" == min-reclaim ]]; then
    grep -Fxq 'Target result: skipped below --min-reclaim 1G' "$TEST_ENV_DIR/retention_health.log" || exit 1
    grep -Fxq 'target payload' "$retention_target/file" || exit 1
  fi
done

setup_retention_report standalone
if ! run_test_case "Retention Standalone Purge Failure" 1 "retention_standalone.log" --purge-sessions older-than:7 --force \
   || ! grep -qx 'old payload' "$retention_old/payload" \
   || [[ -e "$XDG_STATE_HOME/linux-cleaner/last-report.txt" ]]; then
  echo -e "${RED}FAIL: standalone purge failure lost payload, changed status, or wrote a cleanup report.${NC}"
  exit 1
fi
# Under systemd, failed retention purges name themselves at error priority.
# Previews and early purge exits name their exit status; cleanup reports name retention.
for retention_journal in standalone selector preview min-reclaim min-free nothing completed; do
  setup_retention_report "$retention_journal"
  retention_journal_err="$TEST_ENV_DIR/retention_journal.err"
  : > "$retention_journal_err"
  retention_journal_risk=safe
  retention_journal_args=(--config "$TEST_ENV_DIR/retention_report.conf" --clean --trash-keep-days 7 --force)
  retention_journal_text='Retention purge failed after the cleanup was skipped.'
  case "$retention_journal" in
    standalone)
      retention_journal_args=(--purge-sessions older-than:7 --force)
      retention_journal_text='Quarantine purge older-than:7 failed with exit status 1.'
      ;;
    selector)
      retention_journal_args=(--purge-sessions older-than:30d --force)
      retention_journal_text='Quarantine purge older-than:30d failed with exit status 1.'
      ;;
    preview)
      retention_journal_risk=bogus
      retention_journal_args=(--config "$TEST_ENV_DIR/retention_report.conf" --dry-run)
      retention_journal_text='Run stopped with exit status 1 before cleaning.'
      ;;
    min-reclaim) retention_journal_args+=(--min-reclaim 1G) ;;
    min-free) retention_journal_args+=(--min-free 1) ;;
    nothing) rm -rf "$retention_target" ;;
    completed) retention_journal_text='Cleanup failed: failed=0; targets: none; operation_failed=true; retention_failed=true.' ;;
  esac
  retention_journal_exit=0
  retention_journal_stream=$(stat -L -c '%d:%i' "$retention_journal_err")
  JOURNAL_STREAM="$retention_journal_stream" PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
    LINUX_CLEANER_RISK="$retention_journal_risk" "$CLEANER_SH" "${retention_journal_args[@]}" < /dev/null > /dev/null 2> "$retention_journal_err" || retention_journal_exit=$?
  if [[ "$retention_journal_exit" -ne 1 ]] \
     || [[ "$(grep -c '^<3>linux-cleaner:' "$retention_journal_err" || true)" -ne 1 ]] \
     || ! grep -Fqx "<3>linux-cleaner: $retention_journal_text" "$retention_journal_err"; then
    echo -e "${RED}FAIL: retention journal line ($retention_journal, exit=$retention_journal_exit).${NC}"
    cat "$retention_journal_err"
    exit 1
  fi
done
unset MOCK_RETENTION_MODE MOCK_RETENTION_OLD MOCK_RETENTION_TARGET
echo -e "${GREEN}PASS: retention outcomes survive cleanup exits without changing target counters or historical reports.${NC}"

# Legacy sessions on a filesystem without birth times, spanning both occurrences
# of 01:00. Two sessions in the second hour also share an absolute second.
setup_mock_env
rollback_base="$MOCK_HOME/.cache/linux-cleaner/quarantine"
rollback_edt=2026-11-01_01-50-00
rollback_est=2026-11-01_01-10-00
rollback_tie="${rollback_est}_000001"
for rollback_name in "$rollback_tie" "$rollback_est" "$rollback_edt"; do
  mkdir -p "$rollback_base/$rollback_name"
  printf '%s\n' "$rollback_name" > "$rollback_base/$rollback_name/payload"
done
touch -d '2026-11-01 05:50 UTC' "$rollback_base/$rollback_edt"
touch -d '2026-11-01 06:10 UTC' "$rollback_base/$rollback_est" "$rollback_base/$rollback_tie"
rollback_budget=$(du -sb -- "$rollback_base/$rollback_tie" | cut -f1)
cat > "$TEST_ENV_DIR/bin/stat" <<'ROLLBACK_STAT'
#!/usr/bin/env bash
if [[ "$1" == --printf && "$2" == *%.9W* ]]; then
  /usr/bin/stat --printf "${2//%.9W/0.000000000}" "${@:3}" || exit 1
  [[ "${MOCK_SESSION_STAT_FAIL:-0}" == 0 ]]
  exit
fi
exec /usr/bin/stat "$@"
ROLLBACK_STAT
chmod +x "$TEST_ENV_DIR/bin/stat"
if ! run_test_case "Purge Latest After Clock Rollback" 0 "rollback_latest.log" --purge-sessions latest --dry-run \
   || ! grep -qF "  $rollback_tie  size=" "$TEST_ENV_DIR/rollback_latest.log" \
   || ! run_test_case "Size Retention After Clock Rollback" 0 "rollback_size.log" --purge-sessions "max-size:$rollback_budget" --dry-run \
   || ! grep -qF "  $rollback_edt  size=" "$TEST_ENV_DIR/rollback_size.log" \
   || ! grep -qF "  $rollback_est  size=" "$TEST_ENV_DIR/rollback_size.log" \
   || grep -qF "  $rollback_tie  size=" "$TEST_ENV_DIR/rollback_size.log"; then
  tkl_fail "Purge previews misordered sessions across the repeated hour." "$TEST_ENV_DIR"/rollback_*.log
fi
if ! MOCK_SESSION_STAT_FAIL=1 run_test_case "Retention Refuses Incomplete Session Times" 1 "rollback_stat.log" \
       --purge-sessions keep-latest:1 --force \
   || [[ ! -f "$rollback_base/$rollback_edt/payload" || ! -f "$rollback_base/$rollback_est/payload" || ! -f "$rollback_base/$rollback_tie/payload" ]] \
   || ! run_test_case "Keep Latest After Clock Rollback" 0 "rollback_keep.log" --purge-sessions keep-latest:1 --force \
   || [[ -e "$rollback_base/$rollback_edt" || -e "$rollback_base/$rollback_est" ]] \
   || ! grep -qxF "$rollback_tie" "$rollback_base/$rollback_tie/payload"; then
  tkl_fail "keep-latest:1 did not preserve the latest recoverable session." "$TEST_ENV_DIR"/rollback_*.log
fi

# --purge-sessions max-size:SIZE: keep newest sessions within a byte budget
# and purge older ones; exit 0 when within budget or when no quarantine base
# exists; exit 1 on malformed or overflowing SIZE.
setup_mock_env
ms_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
ms_s1="$ms_qbase/2026-01-01_00-00-00"
ms_s2="$ms_qbase/2026-01-02_00-00-00"
ms_s3="$ms_qbase/2026-01-03_00-00-00"
mkdir -p "$ms_s1" "$ms_s2" "$ms_s3"
dd if=/dev/zero of="$ms_s1/payload.bin" bs=1048576 count=2 status=none
dd if=/dev/zero of="$ms_s2/payload.bin" bs=1048576 count=2 status=none
dd if=/dev/zero of="$ms_s3/payload.bin" bs=1048576 count=2 status=none

if ! run_test_case "Purge Sessions Max Size Keeps Newest" 0 "purge_max_size_keep.log" \
       --purge-sessions max-size:5M --force \
   || [[ -d "$ms_s1" ]] \
   || [[ ! -d "$ms_s2" ]] \
   || [[ ! -d "$ms_s3" ]] \
   || ! grep -q "Purged 2026-01-01_00-00-00" "$TEST_ENV_DIR/purge_max_size_keep.log" \
   || ! grep -q "Purged 1 session(s)." "$TEST_ENV_DIR/purge_max_size_keep.log"; then
  echo -e "${RED}FAIL: --purge-sessions max-size:5M did not keep the two newest sessions and purge the oldest.${NC}"
  cat "$TEST_ENV_DIR/purge_max_size_keep.log" 2>/dev/null || true
  exit 1
fi

if ! run_test_case "Purge Sessions Max Size Nothing To Purge" 0 "purge_max_size_none.log" \
       --purge-sessions max-size:5M --force \
   || ! grep -qF "No quarantine sessions beyond the max-size:5M budget." "$TEST_ENV_DIR/purge_max_size_none.log" \
   || [[ ! -d "$ms_s2" ]] \
   || [[ ! -d "$ms_s3" ]]; then
  echo -e "${RED}FAIL: --purge-sessions max-size:5M when within budget did not report nothing to purge and keep sessions.${NC}"
  cat "$TEST_ENV_DIR/purge_max_size_none.log" 2>/dev/null || true
  exit 1
fi

rm -rf "$ms_qbase"
if ! run_test_case "Purge Sessions Max Size Missing Base" 0 "purge_max_size_missing_base.log" \
       --purge-sessions max-size:5M --force \
   || ! grep -qF "No quarantine sessions beyond the max-size:5M budget." "$TEST_ENV_DIR/purge_max_size_missing_base.log"; then
  echo -e "${RED}FAIL: --purge-sessions max-size:5M without quarantine base did not exit 0 with nothing-to-purge message.${NC}"
  cat "$TEST_ENV_DIR/purge_max_size_missing_base.log" 2>/dev/null || true
  exit 1
fi

if ! run_test_case "Purge Sessions Max Size Invalid" 1 "purge_max_size_invalid.log" \
       --purge-sessions max-size:10X --force \
   || ! grep -qF "Error: Invalid size in 'max-size:10X'. Use max-size:<size>, e.g. max-size:5G." "$TEST_ENV_DIR/purge_max_size_invalid.log" \
   || ! run_test_case "Purge Sessions Max Size Too Large" 1 "purge_max_size_overflow.log" \
       --purge-sessions max-size:99999999999T --force \
   || ! grep -qF "Error: max-size '99999999999T' in 'max-size:99999999999T' is too large." "$TEST_ENV_DIR/purge_max_size_overflow.log"; then
  echo -e "${RED}FAIL: --purge-sessions max-size did not reject malformed or overflowing SIZE.${NC}"
  cat "$TEST_ENV_DIR/purge_max_size_invalid.log" "$TEST_ENV_DIR/purge_max_size_overflow.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: --purge-sessions max-size:SIZE keeps newest sessions within budget and validates SIZE.${NC}"

# --purge-sessions free-goal:SIZE: purge only the oldest unheld sessions whose
# sizes bring the measured free space up to SIZE; held sessions are skipped and
# never counted, a met goal selects nothing, and an unreadable df purges nothing.
setup_mock_env
fg_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
fg_s1="$fg_qbase/2026-01-01_00-00-00"
fg_s2="$fg_qbase/2026-01-02_00-00-00"
fg_s3="$fg_qbase/2026-01-03_00-00-00"
fg_s4="$fg_qbase/2026-01-04_00-00-00"
for fg_s in "$fg_s1" "$fg_s2" "$fg_s3" "$fg_s4"; do
  mkdir -p "$fg_s"
  dd if=/dev/zero of="$fg_s/payload.bin" bs=1048576 count=2 status=none
done
cat > "$TEST_ENV_DIR/bin/df" <<'FREE_GOAL_DF'
#!/usr/bin/env bash
[[ "${FG_DF_AVAIL:-}" != unreadable ]] || exit 1
printf 'Avail\n%s\n' "${FG_DF_AVAIL:-0}"
FREE_GOAL_DF
chmod +x "$TEST_ENV_DIR/bin/df"
fg_all_present() {
  [[ -f "$fg_s1/payload.bin" && -f "$fg_s2/payload.bin" && -f "$fg_s3/payload.bin" && -f "$fg_s4/payload.bin" ]]
}

# 1 MiB free and a 4M goal need 3 MiB: the two oldest 2 MiB sessions, no more.
if ! FG_DF_AVAIL=1048576 run_test_case "Purge Sessions Free Goal Preview" 0 "purge_free_goal_preview.log" \
       --purge-sessions free-goal:4M --dry-run \
   || ! grep -qF "  2026-01-01_00-00-00  size=" "$TEST_ENV_DIR/purge_free_goal_preview.log" \
   || ! grep -qF "  2026-01-02_00-00-00  size=" "$TEST_ENV_DIR/purge_free_goal_preview.log" \
   || grep -qF "  2026-01-03_00-00-00  size=" "$TEST_ENV_DIR/purge_free_goal_preview.log" \
   || grep -qF "  2026-01-04_00-00-00  size=" "$TEST_ENV_DIR/purge_free_goal_preview.log" \
   || ! fg_all_present; then
  tkl_fail "--purge-sessions free-goal:4M --dry-run did not preview exactly the two oldest sessions." "$TEST_ENV_DIR/purge_free_goal_preview.log"
fi

fg_json_rc=0
FG_DF_AVAIL=1048576 PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --purge-sessions free-goal:4M --dry-run --json \
  < /dev/null > "$TEST_ENV_DIR/purge_free_goal_preview.json" 2> "$TEST_ENV_DIR/purge_free_goal_preview.err" || fg_json_rc=$?
if [[ "$fg_json_rc" -ne 0 ]] \
   || ! python3 - "$TEST_ENV_DIR/purge_free_goal_preview.json" <<'FREE_GOAL_JSON_PY' \
   || ! fg_all_present; then
import json, sys
text = open(sys.argv[1]).read()
assert text.count("\n") == 1, text
doc = json.loads(text)
assert doc["selector"] == "free-goal:4M", doc
assert [s["timestamp"] for s in doc["sessions"]] == ["2026-01-01_00-00-00", "2026-01-02_00-00-00"], doc
assert doc["purge_count"] == 2 and doc["held_skipped"] == [], doc
FREE_GOAL_JSON_PY
  tkl_fail "--purge-sessions free-goal:4M --dry-run --json did not print one preview naming the two oldest sessions." \
    "$TEST_ENV_DIR/purge_free_goal_preview.json" "$TEST_ENV_DIR/purge_free_goal_preview.err"
fi

# A held oldest session is reported and skipped; its size does not count, so
# the next two unheld sessions are selected instead.
: > "$fg_s1/.hold"
if ! FG_DF_AVAIL=1048576 run_test_case "Purge Sessions Free Goal Skips Held" 0 "purge_free_goal_held.log" \
       --purge-sessions free-goal:4M --dry-run \
   || ! grep -qF "Skipping held session 2026-01-01_00-00-00" "$TEST_ENV_DIR/purge_free_goal_held.log" \
   || grep -qF "  2026-01-01_00-00-00  size=" "$TEST_ENV_DIR/purge_free_goal_held.log" \
   || ! grep -qF "  2026-01-02_00-00-00  size=" "$TEST_ENV_DIR/purge_free_goal_held.log" \
   || ! grep -qF "  2026-01-03_00-00-00  size=" "$TEST_ENV_DIR/purge_free_goal_held.log" \
   || grep -qF "  2026-01-04_00-00-00  size=" "$TEST_ENV_DIR/purge_free_goal_held.log" \
   || ! fg_all_present; then
  tkl_fail "--purge-sessions free-goal:4M counted or selected a held session." "$TEST_ENV_DIR/purge_free_goal_held.log"
fi

if ! FG_DF_AVAIL=1048576 run_test_case "Purge Sessions Free Goal Needs Confirmation" 0 "purge_free_goal_abort.log" \
       --purge-sessions free-goal:4M \
   || ! grep -qF "Aborted. No sessions were purged." "$TEST_ENV_DIR/purge_free_goal_abort.log" \
   || ! fg_all_present; then
  tkl_fail "--purge-sessions free-goal:4M without --force purged without confirmation." "$TEST_ENV_DIR/purge_free_goal_abort.log"
fi

if ! FG_DF_AVAIL=10737418240 run_test_case "Purge Sessions Free Goal Already Met" 0 "purge_free_goal_met.log" \
       --purge-sessions free-goal:4M --force \
   || ! grep -qF "No quarantine sessions needed: 10 GB free already meets free-goal:4M." "$TEST_ENV_DIR/purge_free_goal_met.log" \
   || grep -qF "Purged" "$TEST_ENV_DIR/purge_free_goal_met.log" \
   || ! fg_all_present; then
  tkl_fail "--purge-sessions free-goal:4M with the goal already met did not select nothing." "$TEST_ENV_DIR/purge_free_goal_met.log"
fi

# A df reading too long for shell arithmetic (it would wrap negative) is a met goal.
if ! FG_DF_AVAIL=18446744073709551615 run_test_case "Purge Sessions Free Goal Huge Df" 0 "purge_free_goal_huge.log" \
       --purge-sessions free-goal:4M --force \
   || ! grep -qF "No quarantine sessions needed: 18446744073709551615 B free already meets free-goal:4M." "$TEST_ENV_DIR/purge_free_goal_huge.log" \
   || grep -qF "Purged" "$TEST_ENV_DIR/purge_free_goal_huge.log" \
   || grep -qE -- "-[0-9]+(\.[0-9]+)? (B|KB|MB|GB|TB)" "$TEST_ENV_DIR/purge_free_goal_huge.log" \
   || ! fg_all_present; then
  tkl_fail "--purge-sessions free-goal:4M with a 20-digit df reading purged a session or printed a negative size." "$TEST_ENV_DIR/purge_free_goal_huge.log"
fi

if ! FG_DF_AVAIL=unreadable run_test_case "Purge Sessions Free Goal Unreadable Df" 1 "purge_free_goal_df.log" \
       --purge-sessions free-goal:4M --force \
   || ! grep -qF "Error: Cannot read free space for '$fg_qbase'; no sessions were purged." "$TEST_ENV_DIR/purge_free_goal_df.log" \
   || grep -qF "Purged" "$TEST_ENV_DIR/purge_free_goal_df.log" \
   || ! fg_all_present; then
  tkl_fail "--purge-sessions free-goal:4M did not fail closed on an unreadable df." "$TEST_ENV_DIR/purge_free_goal_df.log"
fi

if ! FG_DF_AVAIL=0 run_test_case "Purge Sessions Free Goal Out Of Reach" 0 "purge_free_goal_short.log" \
       --purge-sessions free-goal:1T --dry-run \
   || ! grep -qE "Note: purging every unheld session leaves an estimated 6(\.[0-9]+)? MB free, below free-goal:1T\." "$TEST_ENV_DIR/purge_free_goal_short.log" \
   || ! grep -qF "  2026-01-02_00-00-00  size=" "$TEST_ENV_DIR/purge_free_goal_short.log" \
   || ! grep -qF "  2026-01-04_00-00-00  size=" "$TEST_ENV_DIR/purge_free_goal_short.log" \
   || grep -qF "  2026-01-01_00-00-00  size=" "$TEST_ENV_DIR/purge_free_goal_short.log" \
   || ! fg_all_present; then
  tkl_fail "--purge-sessions free-goal:1T did not select every unheld session with a shortfall note." "$TEST_ENV_DIR/purge_free_goal_short.log"
fi

# A --json preview of an unreachable goal keeps stdout one JSON document listing
# every unheld session (the held one under held_skipped); the shortfall note
# goes to stderr only.
fg_short_json_rc=0
FG_DF_AVAIL=0 PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --purge-sessions free-goal:1T --dry-run --json \
  < /dev/null > "$TEST_ENV_DIR/purge_free_goal_short.json" 2> "$TEST_ENV_DIR/purge_free_goal_short.err" || fg_short_json_rc=$?
if [[ "$fg_short_json_rc" -ne 0 ]] \
   || ! python3 - "$TEST_ENV_DIR/purge_free_goal_short.json" <<'FREE_GOAL_SHORT_JSON_PY' \
   || ! grep -qF "Note: purging every unheld session leaves an estimated" "$TEST_ENV_DIR/purge_free_goal_short.err" \
   || grep -qF "Note: purging every unheld session leaves an estimated" "$TEST_ENV_DIR/purge_free_goal_short.json" \
   || ! fg_all_present; then
import json, sys
text = open(sys.argv[1]).read()
assert text.count("\n") == 1, text
doc = json.loads(text)
assert doc["selector"] == "free-goal:1T", doc
assert [s["timestamp"] for s in doc["sessions"]] == ["2026-01-02_00-00-00", "2026-01-03_00-00-00", "2026-01-04_00-00-00"], doc
assert doc["purge_count"] == 3 and doc["held_skipped"] == ["2026-01-01_00-00-00"], doc
FREE_GOAL_SHORT_JSON_PY
  tkl_fail "--purge-sessions free-goal:1T --dry-run --json did not keep stdout one preview of every unheld session with the shortfall note on stderr." \
    "$TEST_ENV_DIR/purge_free_goal_short.json" "$TEST_ENV_DIR/purge_free_goal_short.err"
fi

fg_force_rc=0
FG_DF_AVAIL=1048576 PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --purge-sessions free-goal:4M --force --json \
  < /dev/null > "$TEST_ENV_DIR/purge_free_goal_force.json" 2> "$TEST_ENV_DIR/purge_free_goal_force.err" || fg_force_rc=$?
if [[ "$fg_force_rc" -ne 0 ]] \
   || ! python3 - "$TEST_ENV_DIR/purge_free_goal_force.json" <<'FREE_GOAL_FORCE_PY' \
   || [[ -e "$fg_s2" || -e "$fg_s3" || ! -f "$fg_s1/payload.bin" || ! -f "$fg_s4/payload.bin" ]] \
   || ! grep -qF "Purged 2 session(s)." "$TEST_ENV_DIR/purge_free_goal_force.err"; then
import json, sys
text = open(sys.argv[1]).read()
assert text.count("\n") == 1, text
doc = json.loads(text)
assert doc["selector"] == "free-goal:4M", doc
assert [p["timestamp"] for p in doc["purged"]] == ["2026-01-02_00-00-00", "2026-01-03_00-00-00"], doc
assert all(p["bytes"] >= 2097152 for p in doc["purged"]), doc
assert doc["held_skipped"] == ["2026-01-01_00-00-00"] and doc["failed"] == [], doc
assert doc["purged_count"] == 2 and doc["held_skipped_count"] == 1, doc
FREE_GOAL_FORCE_PY
  tkl_fail "--purge-sessions free-goal:4M --force --json did not purge the two oldest unheld sessions with one result." \
    "$TEST_ENV_DIR/purge_free_goal_force.json" "$TEST_ENV_DIR/purge_free_goal_force.err"
fi

# A forced --json purge whose goal is already met prints one empty result object
# on stdout, the met-goal line on stderr, and deletes nothing.
fg_met_json_rc=0
FG_DF_AVAIL=10737418240 PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --purge-sessions free-goal:4M --force --json \
  < /dev/null > "$TEST_ENV_DIR/purge_free_goal_met.json" 2> "$TEST_ENV_DIR/purge_free_goal_met.err" || fg_met_json_rc=$?
if [[ "$fg_met_json_rc" -ne 0 ]] \
   || ! python3 - "$TEST_ENV_DIR/purge_free_goal_met.json" <<'FREE_GOAL_MET_JSON_PY' \
   || ! grep -qF "No quarantine sessions needed: 10 GB free already meets free-goal:4M." "$TEST_ENV_DIR/purge_free_goal_met.err" \
   || [[ ! -f "$fg_s1/payload.bin" || ! -f "$fg_s4/payload.bin" ]]; then
import json, sys
text = open(sys.argv[1]).read()
assert text.count("\n") == 1, text
doc = json.loads(text)
assert doc["selector"] == "free-goal:4M", doc
assert doc["purged"] == [] and doc["failed"] == [] and doc["held_skipped"] == [], doc
assert doc["purged_count"] == 0 and doc["reclaimed_bytes"] == 0, doc
FREE_GOAL_MET_JSON_PY
  tkl_fail "--purge-sessions free-goal:4M --force --json with the goal already met did not print one empty result and keep every session." \
    "$TEST_ENV_DIR/purge_free_goal_met.json" "$TEST_ENV_DIR/purge_free_goal_met.err"
fi

if ! run_test_case "Purge Sessions Free Goal Invalid" 1 "purge_free_goal_invalid.log" \
       --purge-sessions free-goal:10X --force \
   || ! grep -qF "Error: Invalid size in 'free-goal:10X'. Use free-goal:<size>, e.g. free-goal:20G." "$TEST_ENV_DIR/purge_free_goal_invalid.log" \
   || ! run_test_case "Purge Sessions Free Goal Too Large" 1 "purge_free_goal_overflow.log" \
       --purge-sessions free-goal:99999999999T --force \
   || ! grep -qF "Error: free-goal '99999999999T' in 'free-goal:99999999999T' is too large." "$TEST_ENV_DIR/purge_free_goal_overflow.log" \
   || [[ ! -f "$fg_s1/payload.bin" || ! -f "$fg_s4/payload.bin" ]]; then
  tkl_fail "--purge-sessions free-goal did not reject malformed or overflowing SIZE." \
    "$TEST_ENV_DIR/purge_free_goal_invalid.log" "$TEST_ENV_DIR/purge_free_goal_overflow.log"
fi

rm -rf "$fg_qbase"
if ! FG_DF_AVAIL=0 run_test_case "Purge Sessions Free Goal Missing Base" 0 "purge_free_goal_missing_base.log" \
       --purge-sessions free-goal:4M --force \
   || ! grep -qF "No quarantine sessions needed for free-goal:4M." "$TEST_ENV_DIR/purge_free_goal_missing_base.log"; then
  tkl_fail "--purge-sessions free-goal:4M without a quarantine base did not exit 0 with nothing to purge." \
    "$TEST_ENV_DIR/purge_free_goal_missing_base.log"
fi
rm -f "$TEST_ENV_DIR/bin/df"
echo -e "${GREEN}PASS: --purge-sessions free-goal:SIZE purges only the oldest unheld sessions the goal needs and fails closed on df.${NC}"

# --trash-free-goal SIZE / LINUX_CLEANER_TRASH_FREE_GOAL: after cleaning, purge the
# oldest older sessions until the measured free space meets SIZE. The session this
# run created never counts toward the goal and is never purged, a met goal purges
# nothing, and an unreadable df fails retention without purging.
setup_mock_env
tfg_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
tfg_old=(2026-01-01_00-00-00 2026-01-02_00-00-00 2026-01-03_00-00-00)
tfg_reset() {
  rm -rf "$tfg_qbase"
  local name
  for name in "${tfg_old[@]}"; do
    mkdir -p "$tfg_qbase/$name"
    dd if=/dev/zero of="$tfg_qbase/$name/payload.bin" bs=1048576 count=2 status=none
  done
  mkdir -p "$MOCK_HOME/data/tfg_real"
  printf 'tfg-payload\n' > "$MOCK_HOME/data/tfg_real/payload.dat"
}
tfg_present() {
  local name
  for name in "$@"; do
    [[ -f "$tfg_qbase/$name/payload.bin" ]] || return 1
  done
}
tfg_absent() {
  local name
  for name in "$@"; do
    [[ ! -e "$tfg_qbase/$name" ]] || return 1
  done
}
# Succeeds when exactly one session other than the fixtures holds the run's payload.
tfg_new_session_kept() {
  local d found=0
  for d in "$tfg_qbase"/*/; do
    d="${d%/}"
    case "${d##*/}" in 2026-01-0[123]_00-00-00) continue ;; esac
    [[ -n "$(find "$d" -type f -name payload.dat -print -quit 2>/dev/null)" ]] || return 1
    found=$((found + 1))
  done
  [[ "$found" -eq 1 ]]
}
cat > "$TEST_ENV_DIR/bin/df" <<'TRASH_FREE_GOAL_DF'
#!/usr/bin/env bash
[[ "${FG_DF_AVAIL:-}" != unreadable ]] || exit 1
printf 'Avail\n%s\n' "${FG_DF_AVAIL:-0}"
TRASH_FREE_GOAL_DF
chmod +x "$TEST_ENV_DIR/bin/df"
cat > "$TEST_ENV_DIR/tfg_real.conf" <<'EOF'
safe|TFG Target|$HOME/data/tfg_real|Real target to quarantine|0||
EOF
cat > "$TEST_ENV_DIR/tfg_idle.conf" <<'EOF'
safe|Absent Target|$HOME/.cache/tfg_absent|Never exists|0||
EOF

# 1 MiB free and a 4M goal need 3 MiB: the two oldest 2 MiB sessions, never the new one.
tfg_reset
if ! FG_DF_AVAIL=1048576 run_test_case "Trash Free Goal Purges Oldest" 0 "tfg_real.log" \
       --config "$TEST_ENV_DIR/tfg_real.conf" --clean --trash --force --trash-free-goal 4M \
   || ! tfg_absent 2026-01-01_00-00-00 2026-01-02_00-00-00 || ! tfg_present 2026-01-03_00-00-00 \
   || ! tfg_new_session_kept || [[ -e "$MOCK_HOME/data/tfg_real/payload.dat" ]] \
   || ! grep -qF "Purged 2026-01-01_00-00-00" "$TEST_ENV_DIR/tfg_real.log" \
   || ! grep -qF "Purged 2026-01-02_00-00-00" "$TEST_ENV_DIR/tfg_real.log" \
   || ! grep -qxF "Retention failed: false" "$TEST_ENV_DIR/tfg_real.log"; then
  tkl_fail "--trash-free-goal 4M did not purge exactly the two oldest sessions and keep the new one." "$TEST_ENV_DIR/tfg_real.log"
fi
# Out of reach: every older session goes, the run's own session still stays.
tfg_reset
if ! FG_DF_AVAIL=0 run_test_case "Trash Free Goal Keeps New Session" 0 "tfg_short.log" \
       --config "$TEST_ENV_DIR/tfg_real.conf" --clean --trash --force --trash-free-goal 1T \
   || ! tfg_absent "${tfg_old[@]}" || ! tfg_new_session_kept \
   || ! grep -qF "Note: purging every unheld session except this run's leaves an estimated" "$TEST_ENV_DIR/tfg_short.log" \
   || ! grep -qF "Purged 3 session(s)." "$TEST_ENV_DIR/tfg_short.log" \
   || ! grep -qxF "Retention failed: false" "$TEST_ENV_DIR/tfg_short.log"; then
  tkl_fail "--trash-free-goal 1T purged the run's own session or kept an older one." "$TEST_ENV_DIR/tfg_short.log"
fi
tfg_reset
if ! FG_DF_AVAIL=10737418240 run_test_case "Trash Free Goal Already Met" 0 "tfg_met.log" \
       --config "$TEST_ENV_DIR/tfg_idle.conf" --clean --trash --force --trash-free-goal 4M \
   || ! tfg_present "${tfg_old[@]}" \
   || ! grep -qF "No quarantine sessions needed: 10 GB free already meets free-goal:4M." "$TEST_ENV_DIR/tfg_met.log" \
   || grep -qF "Purged" "$TEST_ENV_DIR/tfg_met.log" \
   || ! grep -qxF "Retention failed: false" "$TEST_ENV_DIR/tfg_met.log"; then
  tkl_fail "--trash-free-goal 4M with the goal already met purged a session." "$TEST_ENV_DIR/tfg_met.log"
fi
tfg_reset
# 99999999999999999999 also exceeds 2^64, so format_bytes would print a bogus size.
if ! FG_DF_AVAIL=99999999999999999999 run_test_case "Trash Free Goal Huge Df" 0 "tfg_huge.log" \
       --config "$TEST_ENV_DIR/tfg_idle.conf" --clean --trash --force --trash-free-goal 4M \
   || ! tfg_present "${tfg_old[@]}" \
   || ! grep -qF "No quarantine sessions needed: 99999999999999999999 B free already meets free-goal:4M." "$TEST_ENV_DIR/tfg_huge.log" \
   || grep -qF "Purged" "$TEST_ENV_DIR/tfg_huge.log" \
   || ! grep -qxF "Retention failed: false" "$TEST_ENV_DIR/tfg_huge.log"; then
  tkl_fail "--trash-free-goal 4M with a 20-digit df reading purged a session." "$TEST_ENV_DIR/tfg_huge.log"
fi
if ! FG_DF_AVAIL=unreadable run_test_case "Trash Free Goal Unreadable Df" 1 "tfg_df.log" \
       --config "$TEST_ENV_DIR/tfg_real.conf" --clean --trash --force --trash-free-goal 4M \
   || ! tfg_present "${tfg_old[@]}" || ! tfg_new_session_kept \
   || ! grep -qF "Error: Cannot read free space for '$tfg_qbase'; no sessions were purged." "$TEST_ENV_DIR/tfg_df.log" \
   || grep -qF "Purged" "$TEST_ENV_DIR/tfg_df.log" \
   || ! grep -qxF "Retention failed: true" "$TEST_ENV_DIR/tfg_df.log" \
   || ! grep -qxF "Retention failed: true" "$XDG_STATE_HOME/linux-cleaner/last-report.txt"; then
  tkl_fail "--trash-free-goal did not fail retention closed on an unreadable df." "$TEST_ENV_DIR/tfg_df.log"
fi
# Age retention runs first and the goal counts only what it left: 2026-01-01 expires,
# then 1 MiB free and a 4M goal need both remaining 2 MiB sessions. With the goal first
# it would spend its budget on 2026-01-01 and 2026-01-03 would survive.
tfg_reset
touch -d '40 days ago' "$tfg_qbase/2026-01-01_00-00-00"
touch -d '3 days ago' "$tfg_qbase/2026-01-02_00-00-00"
touch -d '2 days ago' "$tfg_qbase/2026-01-03_00-00-00"
tfg_kd_log="$TEST_ENV_DIR/tfg_keep_days.log"
if ! FG_DF_AVAIL=1048576 run_test_case "Trash Free Goal After Keep Days" 0 "tfg_keep_days.log" \
       --config "$TEST_ENV_DIR/tfg_real.conf" --clean --trash --force --trash-keep-days 30 --trash-free-goal 4M \
   || ! tfg_absent "${tfg_old[@]}" || ! tfg_new_session_kept \
   || ! grep -qxF "Retention failed: false" "$tfg_kd_log" \
   || ! grep -qF "Purged 1 session(s)." "$tfg_kd_log" \
   || ! grep -qF "Purged 2 session(s)." "$tfg_kd_log"; then
  tkl_fail "--trash-keep-days 30 --trash-free-goal 4M did not purge by age first and then the remaining older sessions." "$tfg_kd_log"
fi
tfg_kd_age_line="$(command grep -nF "Purged 2026-01-01_00-00-00" "$tfg_kd_log")" || tfg_kd_age_line=""
tfg_kd_goal_line="$(command grep -nF "Purged 2026-01-02_00-00-00" "$tfg_kd_log")" || tfg_kd_goal_line=""
tfg_kd_age_line="${tfg_kd_age_line%%:*}"
tfg_kd_goal_line="${tfg_kd_goal_line%%:*}"
if [[ ! "$tfg_kd_age_line" =~ ^[0-9]+$ || ! "$tfg_kd_goal_line" =~ ^[0-9]+$ ]] \
   || (( tfg_kd_age_line >= tfg_kd_goal_line )); then
  tkl_fail "--trash-keep-days did not log its purge before the --trash-free-goal purge." "$tfg_kd_log"
fi
echo -e "${GREEN}PASS: --trash-free-goal purges the oldest older sessions, keeps this run's session, and fails closed on df.${NC}"

tfg_reset
if ! LINUX_CLEANER_TRASH_FREE_GOAL=4M FG_DF_AVAIL=1048576 run_test_case "Trash Free Goal Env Alone" 0 "tfg_env.log" \
       --config "$TEST_ENV_DIR/tfg_idle.conf" --clean --trash --force \
   || ! tfg_absent 2026-01-01_00-00-00 2026-01-02_00-00-00 || ! tfg_present 2026-01-03_00-00-00 \
   || ! grep -qxF "Retention failed: false" "$TEST_ENV_DIR/tfg_env.log"; then
  tkl_fail "LINUX_CLEANER_TRASH_FREE_GOAL=4M did not purge the two oldest sessions." "$TEST_ENV_DIR/tfg_env.log"
fi
tfg_reset
if ! LINUX_CLEANER_TRASH_FREE_GOAL=1T FG_DF_AVAIL=0 run_test_case "Trash Free Goal Zero Overrides Env" 0 "tfg_zero.log" \
       --config "$TEST_ENV_DIR/tfg_idle.conf" --clean --trash --force --trash-free-goal 0 \
   || ! tfg_present "${tfg_old[@]}" \
   || grep -qF "Purged" "$TEST_ENV_DIR/tfg_zero.log" \
   || grep -qF "Retention failed" "$TEST_ENV_DIR/tfg_zero.log"; then
  tkl_fail "--trash-free-goal 0 did not disable an inherited LINUX_CLEANER_TRASH_FREE_GOAL." "$TEST_ENV_DIR/tfg_zero.log"
fi
echo -e "${GREEN}PASS: LINUX_CLEANER_TRASH_FREE_GOAL behaves like the flag and --trash-free-goal 0 disables it.${NC}"

tfg_reset
if ! FG_DF_AVAIL=1048576 run_test_case "Trash Free Goal Dry Run Preview" 0 "tfg_preview.log" \
       --config "$TEST_ENV_DIR/tfg_real.conf" --dry-run --trash --trash-free-goal 4M \
   || ! grep -qF "Retention preview (a cleanup run would purge after cleaning):" "$TEST_ENV_DIR/tfg_preview.log" \
   || ! grep -qE '^  2026-01-01_00-00-00  size=' "$TEST_ENV_DIR/tfg_preview.log" \
   || ! grep -qE '^  2026-01-02_00-00-00  size=' "$TEST_ENV_DIR/tfg_preview.log" \
   || grep -qE '^  2026-01-03_00-00-00  size=' "$TEST_ENV_DIR/tfg_preview.log" \
   || ! grep -qF "Note: a cleanup run measures free-goal after cleaning" "$TEST_ENV_DIR/tfg_preview.log" \
   || ! grep -qE "^  cleaner --clean .*--trash-free-goal 4M( |$)" "$TEST_ENV_DIR/tfg_preview.log" \
   || ! tfg_present "${tfg_old[@]}" || [[ ! -f "$MOCK_HOME/data/tfg_real/payload.dat" ]]; then
  tkl_fail "--dry-run --trash-free-goal 4M did not preview the free-goal selector and replay it in Next:." "$TEST_ENV_DIR/tfg_preview.log"
fi
# An unreadable df makes only the free-goal preview unavailable: the dry run warns,
# keeps the keep-days preview and the Next: line, exits 0 and deletes nothing.
tfg_reset
if ! FG_DF_AVAIL=unreadable run_test_case "Trash Free Goal Dry Run Preview Unreadable Df" 0 "tfg_preview_df.log" \
       --config "$TEST_ENV_DIR/tfg_real.conf" --dry-run --trash --trash-keep-days 30 --trash-free-goal 4M \
   || ! grep -qF "Retention preview (a cleanup run would purge after cleaning):" "$TEST_ENV_DIR/tfg_preview_df.log" \
   || ! grep -qF "No quarantine sessions older than 30 day(s)." "$TEST_ENV_DIR/tfg_preview_df.log" \
   || ! grep -qF "Warning: retention preview for free-goal:4M is unavailable." "$TEST_ENV_DIR/tfg_preview_df.log" \
   || ! grep -qE "^  cleaner --clean .*--trash-free-goal 4M( |$)" "$TEST_ENV_DIR/tfg_preview_df.log" \
   || grep -qF "Purged" "$TEST_ENV_DIR/tfg_preview_df.log" \
   || ! tfg_present "${tfg_old[@]}" || [[ ! -f "$MOCK_HOME/data/tfg_real/payload.dat" ]]; then
  tkl_fail "--dry-run --trash-free-goal 4M with an unreadable df did not warn and keep the rest of the preview." "$TEST_ENV_DIR/tfg_preview_df.log"
fi
echo -e "${GREEN}PASS: a cleanup dry run lists the free-goal retention selector and replays --trash-free-goal in Next:.${NC}"

tfg_init_home="$TEST_ENV_DIR/tfg_init_home"
rm -rf -- "$tfg_init_home"
mkdir -p "$tfg_init_home"
tfg_init_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$tfg_init_home" \
  "$CLEANER_SH" --init-env --trash-free-goal 4M \
  < /dev/null > "$TEST_ENV_DIR/tfg_init_env.log" 2>&1 || tfg_init_ec=$?
if ! run_test_case "Trash Free Goal Only Path Rejected" 1 "tfg_only_path.log" \
       --config "$TEST_ENV_DIR/tfg_idle.conf" --only-path "$MOCK_HOME" --trash-free-goal 4M \
   || ! grep -qF -- "cannot be combined with --trash-keep-days, --trash-max-size, --trash-keep-latest, or --trash-free-goal." "$TEST_ENV_DIR/tfg_only_path.log" \
   || [[ "$tfg_init_ec" -ne 0 ]] \
   || grep -qF -- "applies only to cleanup runs" "$TEST_ENV_DIR/tfg_init_env.log" \
   || [[ "$(command grep -cx 'LINUX_CLEANER_TRASH_FREE_GOAL=4M' "$tfg_init_home/.config/linux-cleaner/env" 2>/dev/null)" != 1 ]] \
   || [[ -e "$MOCK_HOME/.config/linux-cleaner/env" ]] \
   || ! LINUX_CLEANER_TRASH_FREE_GOAL=4M run_test_case "Trash Free Goal Env List Sessions Rejected" 1 "tfg_list.log" \
       --list-sessions \
   || ! grep -qF -- "Error: --trash-free-goal applies only to cleanup runs or --init-env (not --restore, --purge-sessions, --list-sessions, --list-targets, --check-config, --report, --check-health, --init-config, or --doctor)." "$TEST_ENV_DIR/tfg_list.log" \
   || ! run_test_case "Trash Free Goal Invalid Size" 1 "tfg_invalid.log" \
       --config "$TEST_ENV_DIR/tfg_idle.conf" --trash-free-goal 10X \
   || ! grep -qF -- "Error: --trash-free-goal expects a size such as 500M or 20G, got '10X'." "$TEST_ENV_DIR/tfg_invalid.log" \
   || ! run_test_case "Trash Free Goal Too Large" 1 "tfg_overflow.log" \
       --config "$TEST_ENV_DIR/tfg_idle.conf" --trash-free-goal 99999999999T \
   || ! grep -qF -- "Error: --trash-free-goal size '99999999999T' is too large." "$TEST_ENV_DIR/tfg_overflow.log" \
   || ! run_test_case "Trash Free Goal Missing Value" 1 "tfg_missing.log" \
       --config "$TEST_ENV_DIR/tfg_idle.conf" --trash-free-goal \
   || ! grep -qF -- "--trash-free-goal requires a size argument" "$TEST_ENV_DIR/tfg_missing.log" \
   || ! tfg_present "${tfg_old[@]}"; then
  tkl_fail "--trash-free-goal accepted --only-path, a non-cleanup mode, or a bad size, or --init-env did not write it (init-env ec=$tfg_init_ec)." \
    "$TEST_ENV_DIR/tfg_only_path.log" "$TEST_ENV_DIR/tfg_init_env.log" "$TEST_ENV_DIR/tfg_list.log" \
    "$TEST_ENV_DIR/tfg_invalid.log" "$TEST_ENV_DIR/tfg_overflow.log" "$TEST_ENV_DIR/tfg_missing.log"
fi
rm -f "$TEST_ENV_DIR/bin/df"
rm -rf -- "$tfg_init_home"
echo -e "${GREEN}PASS: --trash-free-goal refuses --only-path, non-cleanup modes, and invalid sizes, and --init-env writes LINUX_CLEANER_TRASH_FREE_GOAL.${NC}"

# --purge-sessions keep-latest:N: keep the N newest sessions and purge older
# ones; exit 0 when at most N sessions exist or when no quarantine base exists;
# exit 1 on an invalid count.
setup_mock_env
kl_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
kl_s1="$kl_qbase/2026-01-01_00-00-00"
kl_s2="$kl_qbase/2026-01-02_00-00-00"
kl_s3="$kl_qbase/2026-01-03_00-00-00"
mkdir -p "$kl_s1" "$kl_s2" "$kl_s3"
printf 'one\n' > "$kl_s1/payload.txt"
printf 'two\n' > "$kl_s2/payload.txt"
printf 'three\n' > "$kl_s3/payload.txt"

if ! run_test_case "Purge Sessions Keep Latest Keeps Newest" 0 "purge_keep_latest_keep.log" \
       --purge-sessions keep-latest:2 --force \
   || [[ -d "$kl_s1" ]] \
   || [[ ! -d "$kl_s2" ]] \
   || [[ ! -d "$kl_s3" ]] \
   || ! grep -q "Purged 2026-01-01_00-00-00" "$TEST_ENV_DIR/purge_keep_latest_keep.log" \
   || ! grep -q "Purged 1 session(s)." "$TEST_ENV_DIR/purge_keep_latest_keep.log"; then
  echo -e "${RED}FAIL: --purge-sessions keep-latest:2 did not keep the two newest sessions and purge the oldest.${NC}"
  cat "$TEST_ENV_DIR/purge_keep_latest_keep.log" 2>/dev/null || true
  exit 1
fi

if ! run_test_case "Purge Sessions Keep Latest Nothing To Purge" 0 "purge_keep_latest_none.log" \
       --purge-sessions keep-latest:2 --force \
   || ! grep -qF "No quarantine sessions beyond the newest 2." "$TEST_ENV_DIR/purge_keep_latest_none.log" \
   || [[ ! -d "$kl_s2" ]] \
   || [[ ! -d "$kl_s3" ]]; then
  echo -e "${RED}FAIL: --purge-sessions keep-latest:2 when within count did not report nothing to purge and keep sessions.${NC}"
  cat "$TEST_ENV_DIR/purge_keep_latest_none.log" 2>/dev/null || true
  exit 1
fi

# A count too large for shell arithmetic keeps everything instead of wrapping.
if ! run_test_case "Purge Sessions Keep Latest Huge Count" 0 "purge_keep_latest_huge.log" \
       --purge-sessions keep-latest:18446744073709551615 --force \
   || ! grep -qF "No quarantine sessions beyond the newest 18446744073709551615." "$TEST_ENV_DIR/purge_keep_latest_huge.log" \
   || [[ ! -d "$kl_s2" ]] \
   || [[ ! -d "$kl_s3" ]]; then
  echo -e "${RED}FAIL: --purge-sessions keep-latest with a huge count purged a session.${NC}"
  cat "$TEST_ENV_DIR/purge_keep_latest_huge.log" 2>/dev/null || true
  exit 1
fi

rm -rf "$kl_qbase"
if ! run_test_case "Purge Sessions Keep Latest Missing Base" 0 "purge_keep_latest_missing_base.log" \
       --purge-sessions keep-latest:2 --force \
   || ! grep -qF "No quarantine sessions beyond the newest 2." "$TEST_ENV_DIR/purge_keep_latest_missing_base.log"; then
  echo -e "${RED}FAIL: --purge-sessions keep-latest:2 without quarantine base did not exit 0 with nothing-to-purge message.${NC}"
  cat "$TEST_ENV_DIR/purge_keep_latest_missing_base.log" 2>/dev/null || true
  exit 1
fi

if ! run_test_case "Purge Sessions Keep Latest Invalid" 1 "purge_keep_latest_invalid.log" \
       --purge-sessions keep-latest:x --force \
   || ! grep -qF "Error: Invalid count in 'keep-latest:x'. Use keep-latest:<count> with a count of at least 1, e.g. keep-latest:5." "$TEST_ENV_DIR/purge_keep_latest_invalid.log"; then
  echo -e "${RED}FAIL: --purge-sessions keep-latest:x did not reject an invalid count.${NC}"
  cat "$TEST_ENV_DIR/purge_keep_latest_invalid.log" 2>/dev/null || true
  exit 1
fi

# keep-latest:0 and zero-padded zeros must exit 1, leave every session in place,
# and refuse to purge; positive counts like keep-latest:01 keep the requested count.
mkdir -p "$kl_s1" "$kl_s2" "$kl_s3"
printf 'one\n' > "$kl_s1/payload.txt"
printf 'two\n' > "$kl_s2/payload.txt"
printf 'three\n' > "$kl_s3/payload.txt"

if ! run_test_case "Purge Sessions Keep Latest Zero Rejected" 1 "purge_keep_latest_zero.log" \
       --purge-sessions keep-latest:0 --force \
   || ! grep -qF "Error: Invalid count in 'keep-latest:0'. Use keep-latest:<count> with a count of at least 1, e.g. keep-latest:5." "$TEST_ENV_DIR/purge_keep_latest_zero.log" \
   || [[ ! -d "$kl_s1" ]] \
   || [[ ! -d "$kl_s2" ]] \
   || [[ ! -d "$kl_s3" ]]; then
  echo -e "${RED}FAIL: --purge-sessions keep-latest:0 did not exit 1 or purged a session.${NC}"
  cat "$TEST_ENV_DIR/purge_keep_latest_zero.log" 2>/dev/null || true
  exit 1
fi

if ! run_test_case "Purge Sessions Keep Latest Zero Padded Rejected" 1 "purge_keep_latest_zero_padded.log" \
       --purge-sessions keep-latest:000 --force \
   || ! grep -qF "Error: Invalid count in 'keep-latest:000'. Use keep-latest:<count> with a count of at least 1, e.g. keep-latest:5." "$TEST_ENV_DIR/purge_keep_latest_zero_padded.log" \
   || [[ ! -d "$kl_s1" ]] \
   || [[ ! -d "$kl_s2" ]] \
   || [[ ! -d "$kl_s3" ]]; then
  echo -e "${RED}FAIL: --purge-sessions keep-latest:000 did not exit 1 or purged a session.${NC}"
  cat "$TEST_ENV_DIR/purge_keep_latest_zero_padded.log" 2>/dev/null || true
  exit 1
fi

if ! run_test_case "Purge Sessions Keep Latest Zero Padded Positive" 0 "purge_keep_latest_zero_padded_pos.log" \
       --purge-sessions keep-latest:01 --force \
   || [[ -d "$kl_s1" ]] \
   || [[ -d "$kl_s2" ]] \
   || [[ ! -d "$kl_s3" ]] \
   || ! grep -q "Purged 2 session(s)." "$TEST_ENV_DIR/purge_keep_latest_zero_padded_pos.log"; then
  echo -e "${RED}FAIL: --purge-sessions keep-latest:01 did not keep exactly one newest session and purge older.${NC}"
  cat "$TEST_ENV_DIR/purge_keep_latest_zero_padded_pos.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: --purge-sessions keep-latest:N keeps newest sessions within count and validates count.${NC}"

# --min-age DAYS / LINUX_CLEANER_MIN_AGE: raise every ordinary target's age
# threshold for one run, keep larger row thresholds, skip action:* rows, and
# reject invalid values or incompatible modes.
echo -e "\n${BOLD}Test Case: Min Age Override${NC}"
setup_mock_env
ma_dir="$MOCK_HOME/.cache/min_age_target"
ma_high_dir="$MOCK_HOME/.cache/min_age_high"
mkdir -p "$ma_dir" "$ma_high_dir"
printf 'old-file-payload\n' > "$ma_dir/old.txt"
printf 'fresh\n' > "$ma_dir/fresh.txt"
touch -d "40 days ago" "$ma_dir/old.txt"
printf 'high-age-payload\n' > "$ma_high_dir/mid.txt"
touch -d "40 days ago" "$ma_high_dir/mid.txt"
ma_old_bytes=$(du -sb "$ma_dir/old.txt" | awk '{print $1}')
# An age-0 plan sizes the whole directory, not the sum of its files.
ma_dir_bytes=$(du -sb "$ma_dir" | awk '{print $1}')
cat > "$TEST_ENV_DIR/min_age.conf" <<EOF
safe|Min Age Target|\$HOME/.cache/min_age_target|Min age test target|0||
safe|High Age Target|\$HOME/.cache/min_age_high|High age target|60||
safe|Action Target|/var/cache/pacman/pkg|Pacman action|0||action:pacman_clean
EOF

if ! run_test_case "Min Age Dry Run JSON" 0 "min_age_json.log" \
       --config "$TEST_ENV_DIR/min_age.conf" --dry-run --json --min-age 30 \
   || ! python3 - "$TEST_ENV_DIR/min_age_json.log" "$ma_old_bytes" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
old_bytes = int(sys.argv[2])
assert d["total_reclaimable_bytes"] == old_bytes, d
by_name = {t["name"]: t for t in d["targets"]}
assert "Action Target" not in by_name, by_name
t = by_name["Min Age Target"]
assert t["min_age_days"] == "30" and t["bytes"] == old_bytes and t["status"] == "found", t
h = by_name["High Age Target"]
assert h["min_age_days"] == "60" and h["bytes"] == 0 and h["status"] == "clean", h
PY
then
  echo -e "${RED}FAIL: --dry-run --json --min-age 30 did not report min_age_days '30', old file bytes only, preserved larger row age, and excluded action:* rows.${NC}"
  cat "$TEST_ENV_DIR/min_age_json.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: --dry-run --json --min-age 30 reports raised min_age_days, old file bytes only, and skips action:* rows.${NC}"

echo -e "\n${BOLD}Test Case: Min Age Env Dry Run JSON${NC}"
min_age_env_ec=0
LINUX_CLEANER_MIN_AGE=30 PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/min_age.conf" --dry-run --json \
  < /dev/null > "$TEST_ENV_DIR/min_age_env_json.log" 2>&1 || min_age_env_ec=$?
if [[ "$min_age_env_ec" -ne 0 ]] \
   || ! python3 - "$TEST_ENV_DIR/min_age_env_json.log" "$ma_old_bytes" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
old_bytes = int(sys.argv[2])
assert d["total_reclaimable_bytes"] == old_bytes, d
by_name = {t["name"]: t for t in d["targets"]}
assert "Action Target" not in by_name, by_name
t = by_name["Min Age Target"]
assert t["min_age_days"] == "30" and t["bytes"] == old_bytes and t["status"] == "found", t
h = by_name["High Age Target"]
assert h["min_age_days"] == "60" and h["bytes"] == 0 and h["status"] == "clean", h
PY
then
  echo -e "${RED}FAIL: LINUX_CLEANER_MIN_AGE=30 did not report min_age_days '30' and old file bytes only (ec=$min_age_env_ec).${NC}"
  cat "$TEST_ENV_DIR/min_age_env_json.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: LINUX_CLEANER_MIN_AGE=30 raises min_age_days to '30' and plans only old file bytes.${NC}"

echo -e "\n${BOLD}Test Case: Min Age CLI Overrides Env${NC}"
min_age_override_ec=0
LINUX_CLEANER_MIN_AGE=30 PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/min_age.conf" --dry-run --json --min-age 0 \
  < /dev/null > "$TEST_ENV_DIR/min_age_override_json.log" 2>&1 || min_age_override_ec=$?
if [[ "$min_age_override_ec" -ne 0 ]] \
   || ! python3 - "$TEST_ENV_DIR/min_age_override_json.log" "$ma_dir_bytes" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
total_bytes = int(sys.argv[2])
assert d["total_reclaimable_bytes"] == total_bytes, d
by_name = {t["name"]: t for t in d["targets"]}
assert "Action Target" not in by_name, by_name
t = by_name["Min Age Target"]
assert t["min_age_days"] == "0" and t["bytes"] == total_bytes and t["status"] == "found", t
h = by_name["High Age Target"]
assert h["min_age_days"] == "60" and h["bytes"] == 0 and h["status"] == "clean", h
PY
then
  echo -e "${RED}FAIL: --min-age 0 did not override LINUX_CLEANER_MIN_AGE=30 to plan the whole directory (ec=$min_age_override_ec).${NC}"
  cat "$TEST_ENV_DIR/min_age_override_json.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: --min-age 0 overrides LINUX_CLEANER_MIN_AGE=30 so the fresh file is planned again.${NC}"

if ! run_test_case "Min Age Clean Deletes Only Old" 0 "min_age_clean.log" \
       --config "$TEST_ENV_DIR/min_age.conf" --clean --force --min-age 30 \
   || [[ -e "$ma_dir/old.txt" ]] \
   || [[ ! -f "$ma_dir/fresh.txt" ]] \
   || [[ ! -f "$ma_high_dir/mid.txt" ]]; then
  echo -e "${RED}FAIL: --clean --force --min-age 30 did not delete only the old file.${NC}"
  cat "$TEST_ENV_DIR/min_age_clean.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: --clean --force --min-age 30 deletes only the 40-day-old file and keeps fresh and higher-threshold files.${NC}"

echo -e "\n${BOLD}Test Case: Min Age Env Invalid Value${NC}"
min_age_env_bad_ec=0
LINUX_CLEANER_MIN_AGE=bad PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/min_age.conf" --dry-run \
  < /dev/null > "$TEST_ENV_DIR/min_age_env_bad.log" 2>&1 || min_age_env_bad_ec=$?
if [[ "$min_age_env_bad_ec" -ne 1 ]] \
   || ! grep -q -- "--min-age expects a non-negative integer" "$TEST_ENV_DIR/min_age_env_bad.log"; then
  echo -e "${RED}FAIL: LINUX_CLEANER_MIN_AGE=bad did not exit 1 with expected error (ec=$min_age_env_bad_ec).${NC}"
  cat "$TEST_ENV_DIR/min_age_env_bad.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: LINUX_CLEANER_MIN_AGE=bad exits 1 with a clear error.${NC}"

if ! run_test_case "Min Age Invalid Value" 1 "min_age_bad.log" \
       --config "$TEST_ENV_DIR/min_age.conf" --min-age abc --dry-run \
   || ! grep -q -- "--min-age expects a non-negative integer" "$TEST_ENV_DIR/min_age_bad.log" \
   || ! run_test_case "Min Age Missing Value" 1 "min_age_noarg.log" \
       --config "$TEST_ENV_DIR/min_age.conf" --min-age \
   || ! grep -q -- "--min-age requires a day count" "$TEST_ENV_DIR/min_age_noarg.log" \
   || ! run_test_case "Min Age With Report Rejected" 1 "min_age_report.log" \
       --min-age 5 --report \
   || ! grep -q -- "--min-age applies only to cleanup" "$TEST_ENV_DIR/min_age_report.log" \
   || ! run_test_case "Min Age Large Decimal No Overflow" 0 "min_age_huge.log" \
       --config "$TEST_ENV_DIR/min_age.conf" --dry-run --min-age 0099999999999999999999; then
  echo -e "${RED}FAIL: --min-age validation, mode exclusion, or large decimal handling failed.${NC}"
  cat "$TEST_ENV_DIR/min_age_bad.log" "$TEST_ENV_DIR/min_age_noarg.log" "$TEST_ENV_DIR/min_age_report.log" "$TEST_ENV_DIR/min_age_huge.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: --min-age rejects invalid values and incompatible modes and handles huge decimal values without overflow.${NC}"

cat > "$TEST_ENV_DIR/min_age_action_only.conf" <<EOF
safe|Action Target|/var/cache/pacman/pkg|Pacman action|0||action:pacman_clean
EOF

if ! run_test_case "Min Age Action Only Selection Rejected" 1 "min_age_action_only.log" \
       --config "$TEST_ENV_DIR/min_age_action_only.conf" --min-age 5 --dry-run \
   || ! grep -qF "Error: No eligible config target remains for '--min-age 5' (action:* rows are skipped)." "$TEST_ENV_DIR/min_age_action_only.log" \
   || ! run_test_case "Min Age Only Target Action Rejected" 1 "min_age_action_target.log" \
       --config "$TEST_ENV_DIR/min_age.conf" --min-age 5 --only-target "Action Target" --dry-run \
   || ! grep -qF "Error: No eligible config target remains for '--min-age 5' (action:* rows are skipped)." "$TEST_ENV_DIR/min_age_action_target.log" \
   || ! run_test_case "Min Age Ordinary Target Selection" 0 "min_age_target_ok.log" \
       --config "$TEST_ENV_DIR/min_age.conf" --min-age 5 --only-target "Min Age"; then
  echo -e "${RED}FAIL: --min-age did not exit 1 on action-only targets or succeed on ordinary target selection.${NC}"
  cat "$TEST_ENV_DIR/min_age_action_only.log" "$TEST_ENV_DIR/min_age_action_target.log" "$TEST_ENV_DIR/min_age_target_ok.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: --min-age fails when selection leaves only action rows and succeeds for ordinary rows.${NC}"

# A filter:cxx_build row takes the raised age as its idle threshold: a build tree
# last touched 10 days ago is planned at age 0 but active under --min-age 30.
ma_build="$MOCK_HOME/min_age_build"
mkdir -p "$ma_build"
printf 'cache\n' > "$ma_build/CMakeCache.txt"
touch -d "10 days ago" "$ma_build/CMakeCache.txt" "$ma_build"
cat > "$TEST_ENV_DIR/min_age_build.conf" <<EOF
safe|Min Age Build|\$HOME/min_age_build|Idle build tree|0||filter:cxx_build
EOF
for ma_case in "0:found" "30:clean"; do
  ma_args=(--config "$TEST_ENV_DIR/min_age_build.conf" --dry-run --json)
  [[ "${ma_case%%:*}" == 0 ]] || ma_args+=(--min-age "${ma_case%%:*}")
  if ! run_test_case "Min Age Build Idle ${ma_case}" 0 "min_age_build.log" "${ma_args[@]}" \
     || ! python3 - "$TEST_ENV_DIR/min_age_build.log" "${ma_case##*:}" <<'PY'
import json, sys
t = {t["name"]: t for t in json.load(open(sys.argv[1], encoding="utf-8"))["targets"]}["Min Age Build"]
assert t["status"] == sys.argv[2], t
PY
  then
    echo -e "${RED}FAIL: filter:cxx_build row did not report '${ma_case##*:}' for idle threshold ${ma_case%%:*}.${NC}"
    cat "$TEST_ENV_DIR/min_age_build.log" 2>/dev/null || true
    exit 1
  fi
done
echo -e "${GREEN}PASS: --min-age raises a filter:cxx_build row's idle threshold.${NC}"

# --min-age skips action:* rows at every risk level, so a selected ordinary row above
# the risk ceiling still matches it, and an action row is not counted as hidden.
echo -e "\n${BOLD}Test Case: Min Age Override Before The Risk Ceiling${NC}"
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/mao_med"
printf 'x\n' > "$MOCK_HOME/.cache/mao_med/f"
printf 'medium|Mao Medium|%s/.cache/mao_med|medium row|0||\nmedium|Mao Action|%s/.cache/mao_act|action row|0||action:apt_clean\n' "$MOCK_HOME" "$MOCK_HOME" > "$TEST_ENV_DIR/mao.conf"
mao_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --config "$TEST_ENV_DIR/mao.conf" --dry-run --only-target 'Mao Medium' --min-age 7 </dev/null >/dev/null 2>&1 || mao_ec=$?
mao_json=$(PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --config "$TEST_ENV_DIR/mao.conf" --dry-run --min-age 7 --json </dev/null 2>/dev/null) || true
if [[ "$mao_ec" -ne 0 ]] || ! python3 -c 'import json,sys; h=json.loads(sys.argv[1])["hidden_by_risk"]; assert h["medium"]==1 and h["names"]==["Mao Medium"], h' "$mao_json"; then
  echo -e "${RED}FAIL: --min-age dropped a selected row above the risk ceiling or counted an action row as hidden (ec=$mao_ec).${NC}"
  printf '%s\n' "$mao_json"
  exit 1
fi
echo -e "${GREEN}PASS: --min-age matches a selected row above the risk ceiling and never counts action rows as hidden.${NC}"


# --quiet hides per-target status lines in a cleanup run, the "Cleaning ..." line included.
echo -e "\n${BOLD}Test Case: Quiet Cleanup Hides The Cleaning Line${NC}"
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/quiet_clean_t"
printf 'x\n' > "$MOCK_HOME/.cache/quiet_clean_t/f"
printf 'safe|Quiet Clean|%s/.cache/quiet_clean_t|quiet clean|0||\n' "$MOCK_HOME" > "$TEST_ENV_DIR/quiet_clean.conf"
qc_out=$(PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --config "$TEST_ENV_DIR/quiet_clean.conf" --clean --force --quiet </dev/null 2>&1) || true
if grep -q 'Cleaning Quiet Clean' <<< "$qc_out" || [[ -e "$MOCK_HOME/.cache/quiet_clean_t" ]]; then
  echo -e "${RED}FAIL: --quiet printed the per-target Cleaning line or did not clean.${NC}"
  printf '%s\n' "$qc_out"
  exit 1
fi
echo -e "${GREEN}PASS: --quiet hides the per-target Cleaning line.${NC}"

# --action-timeout SECONDS / LINUX_CLEANER_ACTION_TIMEOUT: a hung action:* command
# is stopped and counted as a failed target while later targets and retention still
# run; with no positive limit the action runs without timeout(1).
echo -e "\n${BOLD}Test Case: Action Timeout${NC}"
setup_mock_env
at_real_timeout=$(command -v timeout)
at_later="$MOCK_HOME/.cache/action_timeout_later"
at_old_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-01-01_00-00-00"
at_action_trace="$TEST_ENV_DIR/action_timeout_uv.trace"
at_timeout_trace="$TEST_ENV_DIR/action_timeout_wrap.trace"
cat > "$TEST_ENV_DIR/action_timeout.conf" <<EOF
safe|Hung Action|\$HOME/.cache/uv|Hung action fixture|0||action:uv_cache_prune
safe|Later Target|\$HOME/.cache/action_timeout_later|Later ordinary target|0||
EOF
cat > "$TEST_ENV_DIR/bin/uv" <<EOF
#!/usr/bin/env bash
printf 'started\n' >> "$at_action_trace"
sleep "\${MOCK_ACTION_SLEEP:-5}"
printf 'finished\n' >> "$at_action_trace"
exit "\${MOCK_ACTION_EXIT:-0}"
EOF
cat > "$TEST_ENV_DIR/bin/timeout" <<EOF
#!/usr/bin/env bash
# Trace only action wrapping; the daily timer note's systemctl probe also uses timeout.
[[ "\$*" == *" systemctl "* ]] || printf '%s\n' "\$*" >> "$at_timeout_trace"
exec "$at_real_timeout" "\$@"
EOF
chmod +x "$TEST_ENV_DIR/bin/uv" "$TEST_ENV_DIR/bin/timeout"
at_reset() {
  rm -f "$at_action_trace" "$at_timeout_trace"
  mkdir -p "$MOCK_HOME/.cache/uv" "$at_later" "$at_old_sess/0_Old_Target"
  printf 'later\n' > "$at_later/later.txt"
  printf 'old-quarantined\n' > "$at_old_sess/0_Old_Target/old.txt"
  printf 'full|0_Old_Target|%s/.cache/old_target|false|%s|%s\n' \
    "$MOCK_HOME" "$(id -u)" "$(id -g)" > "$at_old_sess/quarantine.meta"
  touch -d "10 days ago" "$at_old_sess"
}

at_reset
if ! run_test_case "Action Timeout Stops Hung Action" 1 "action_timeout_hung.log" \
       --config "$TEST_ENV_DIR/action_timeout.conf" --clean --force --action-timeout 1 --trash-keep-days 7 \
   || ! grep -qF "Error: Action 'action:uv_cache_prune' for 'Hung Action' timed out after 1 seconds." "$TEST_ENV_DIR/action_timeout_hung.log" \
   || ! grep -qF "Failed targets: Hung Action" "$TEST_ENV_DIR/action_timeout_hung.log" \
   || ! grep -qF "Purged 2020-01-01_00-00-00" "$TEST_ENV_DIR/action_timeout_hung.log" \
   || [[ -e "$at_later/later.txt" || -d "$at_old_sess" ]] \
   || [[ "$(cat "$at_action_trace")" != started ]] \
   || [[ "$(cat "$at_timeout_trace")" != "--kill-after=10 1 uv cache prune --cache-dir $(realpath "$MOCK_HOME/.cache/uv")" ]]; then
  echo -e "${RED}FAIL: --action-timeout 1 did not stop the hung action, count it failed, and still clean the later target and run retention.${NC}"
  cat "$TEST_ENV_DIR/action_timeout_hung.log" "$at_action_trace" "$at_timeout_trace" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: --action-timeout 1 stops a hung action, counts it failed, cleans the later target, runs retention, and exits 1.${NC}"

for at_case in "unset|" "zero|0"; do
  at_reset
  if ! LINUX_CLEANER_ACTION_TIMEOUT="${at_case#*|}" MOCK_ACTION_SLEEP=0 \
       run_test_case "Action Timeout ${at_case%%|*} Runs Unwrapped" 0 "action_timeout_${at_case%%|*}.log" \
         --config "$TEST_ENV_DIR/action_timeout.conf" --clean --force \
     || [[ -e "$at_timeout_trace" ]] \
     || [[ "$(cat "$at_action_trace")" != $'started\nfinished' ]]; then
    echo -e "${RED}FAIL: an ${at_case%%|*} action timeout wrapped the action in timeout(1) or did not run it.${NC}"
    cat "$TEST_ENV_DIR/action_timeout_${at_case%%|*}.log" "$at_timeout_trace" 2>/dev/null || true
    exit 1
  fi
done
echo -e "${GREEN}PASS: an unset or zero action timeout runs the action without timeout(1).${NC}"

at_reset
if ! LINUX_CLEANER_ACTION_TIMEOUT=0030 MOCK_ACTION_SLEEP=0 \
     run_test_case "Action Timeout Env Wraps Action" 0 "action_timeout_env.log" \
       --config "$TEST_ENV_DIR/action_timeout.conf" --clean --force \
   || [[ "$(cat "$at_timeout_trace")" != "--kill-after=10 30 uv cache prune --cache-dir $(realpath "$MOCK_HOME/.cache/uv")" ]] \
   || [[ "$(cat "$at_action_trace")" != $'started\nfinished' ]]; then
  echo -e "${RED}FAIL: LINUX_CLEANER_ACTION_TIMEOUT=0030 did not wrap a finishing action with a 30 second limit.${NC}"
  cat "$TEST_ENV_DIR/action_timeout_env.log" "$at_timeout_trace" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: LINUX_CLEANER_ACTION_TIMEOUT wraps the action with the normalized limit and a finished action succeeds.${NC}"

# An action killed before the limit (OOM, kill -9) exits 137 too: report a failure, not a timeout,
# including large decimal limits that would overflow 64-bit ACTION_TIMEOUT * 1000000 arithmetic.
for at_limit in 30 10000000000000 99999999999999999999; do
  at_reset
  if ! MOCK_ACTION_SLEEP=0 MOCK_ACTION_EXIT=137 \
       run_test_case "Action Timeout Early Kill Is Not A Timeout ($at_limit)" 1 "action_timeout_early_kill_${at_limit}.log" \
         --config "$TEST_ENV_DIR/action_timeout.conf" --clean --force --action-timeout "$at_limit" \
     || ! grep -qF "Error: Action 'action:uv_cache_prune' for 'Hung Action' failed." "$TEST_ENV_DIR/action_timeout_early_kill_${at_limit}.log" \
     || grep -q 'timed out after' "$TEST_ENV_DIR/action_timeout_early_kill_${at_limit}.log"; then
    echo -e "${RED}FAIL: an action that exited 137 before limit $at_limit was reported as a timeout.${NC}"
    cat "$TEST_ENV_DIR/action_timeout_early_kill_${at_limit}.log" 2>/dev/null || true
    exit 1
  fi
done
echo -e "${GREEN}PASS: an early exit 137 is reported as a failed action, not a timeout, including large decimal limits.${NC}"

at_env_bad_ec=0
LINUX_CLEANER_ACTION_TIMEOUT=-1 PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/action_timeout.conf" --dry-run \
  < /dev/null > "$TEST_ENV_DIR/action_timeout_env_bad.log" 2>&1 || at_env_bad_ec=$?
if [[ "$at_env_bad_ec" -ne 1 ]] \
   || ! grep -q -- "--action-timeout expects a non-negative integer" "$TEST_ENV_DIR/action_timeout_env_bad.log" \
   || ! run_test_case "Action Timeout Invalid Value" 1 "action_timeout_bad.log" \
       --config "$TEST_ENV_DIR/action_timeout.conf" --action-timeout 1.5 --dry-run \
   || ! grep -q -- "--action-timeout expects a non-negative integer" "$TEST_ENV_DIR/action_timeout_bad.log" \
   || ! run_test_case "Action Timeout Missing Value" 1 "action_timeout_noarg.log" \
       --config "$TEST_ENV_DIR/action_timeout.conf" --action-timeout \
   || ! grep -q -- "--action-timeout requires a seconds argument" "$TEST_ENV_DIR/action_timeout_noarg.log" \
   || ! run_test_case "Action Timeout With Report Rejected" 1 "action_timeout_report.log" \
       --action-timeout 5 --report \
   || ! grep -q -- "--action-timeout applies only to cleanup" "$TEST_ENV_DIR/action_timeout_report.log" \
   || ! LINUX_CLEANER_ACTION_TIMEOUT=5 run_test_case "Action Timeout Env With List Sessions Rejected" 1 "action_timeout_list.log" \
       --list-sessions \
   || ! grep -q -- "--action-timeout applies only to cleanup" "$TEST_ENV_DIR/action_timeout_list.log"; then
  echo -e "${RED}FAIL: --action-timeout validation or mode exclusion failed (env ec=$at_env_bad_ec).${NC}"
  cat "$TEST_ENV_DIR/action_timeout_env_bad.log" "$TEST_ENV_DIR/action_timeout_bad.log" "$TEST_ENV_DIR/action_timeout_noarg.log" \
    "$TEST_ENV_DIR/action_timeout_report.log" "$TEST_ENV_DIR/action_timeout_list.log" 2>/dev/null || true
  exit 1
fi

# Positive --action-timeout on a cleanup run must fail closed pre-lock when timeout(1)
# is absent from PATH, without deleting targets, starting actions, or creating the lock.
at_reset
at_no_timeout_bin="$TEST_ENV_DIR/bin_no_timeout"
rm -rf "$at_no_timeout_bin" "$MOCK_HOME/.cache/linux-cleaner/cleaner.lock"
mkdir -p "$at_no_timeout_bin"
for at_tool in awk bash basename cat chmod cp cut date df dirname du env find flock grep head id mkdir mktemp mv realpath rm rmdir sed sleep sort stat tail tr wc; do
  at_tool_path=$(command -v "$at_tool" 2>/dev/null || true)
  [[ -n "$at_tool_path" ]] && ln -s "$at_tool_path" "$at_no_timeout_bin/$at_tool"
done
ln -s "$TEST_ENV_DIR/bin/uv" "$at_no_timeout_bin/uv"
at_missing_ec=0
PATH="$at_no_timeout_bin" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/action_timeout.conf" --clean --force --action-timeout 5 \
  < /dev/null > "$TEST_ENV_DIR/action_timeout_missing_bin.log" 2>&1 || at_missing_ec=$?
at_missing_dry_ec=0
PATH="$at_no_timeout_bin" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/action_timeout.conf" --dry-run --action-timeout 5 \
  < /dev/null > "$TEST_ENV_DIR/action_timeout_missing_bin_dry.log" 2>&1 || at_missing_dry_ec=$?
if [[ "$at_missing_ec" -ne 1 ]] \
   || ! grep -qF "Error: --action-timeout requires timeout(1) for cleanup runs." "$TEST_ENV_DIR/action_timeout_missing_bin.log" \
   || [[ ! -f "$at_later/later.txt" || ! -f "$at_old_sess/0_Old_Target/old.txt" ]] \
   || [[ -e "$at_action_trace" || -e "$MOCK_HOME/.cache/linux-cleaner/cleaner.lock" ]] \
   || [[ "$at_missing_dry_ec" -ne 0 ]]; then
  echo -e "${RED}FAIL: --action-timeout without timeout(1) did not fail closed pre-lock or broke --dry-run (clean ec=$at_missing_ec dry ec=$at_missing_dry_ec).${NC}"
  cat "$TEST_ENV_DIR/action_timeout_missing_bin.log" "$TEST_ENV_DIR/action_timeout_missing_bin_dry.log" 2>/dev/null || true
  exit 1
fi
rm -rf "$at_no_timeout_bin"
echo -e "${GREEN}PASS: --action-timeout without timeout(1) refuses cleanup runs pre-lock without deleting anything while --dry-run still works.${NC}"

rm -f "$TEST_ENV_DIR/bin/uv" "$TEST_ENV_DIR/bin/timeout"
echo -e "${GREEN}PASS: --action-timeout rejects invalid values and read-only modes from the CLI and the environment.${NC}"

# Stall only the mutating unlink, after expiry has inspected and sized the entry.
at_reset
at_trash="$MOCK_HOME/.local/share/Trash"
at_payload="$at_trash/files/old file"
at_info="$at_trash/info/old file.trashinfo"
at_report="$XDG_STATE_HOME/linux-cleaner/last-report.txt"
mkdir -p "$at_trash/files" "$at_trash/info"
printf 'expired payload\n' > "$at_payload"
printf '[Trash Info]\nPath=/old%%20file\nDeletionDate=2000-01-01T00:00:00\n' > "$at_info"
at_bytes=$(( $(stat -c %s "$at_payload") + $(stat -c %s "$at_info") ))
cat > "$TEST_ENV_DIR/trash_timeout.conf" <<'EOF'
safe|Desktop Trash|$HOME/.local/share/Trash|Expired entries|1||action:trash_expire
safe|Later Target|$HOME/.cache/action_timeout_later|Later ordinary target|0||
EOF
cat > "$TEST_ENV_DIR/bin/rm" <<'EOF'
#!/usr/bin/env bash
if [[ "${!#}" == "${MOCK_STALLED_PAYLOAD:-}" ]]; then
  trap 'echo stopped >> "$TEST_ENV_DIR/trash_rm.trace"; exit 143' TERM
  echo started > "$TEST_ENV_DIR/trash_rm.trace"
  [[ ! -e /proc/self/fd/9 ]] || echo 'inherited lock' >> "$TEST_ENV_DIR/trash_rm.trace"
  sleep 5
elif [[ -n "${MOCK_REFRESH_TRASHINFO:-}" && "${!#}" == */files/"old file" ]]; then
  printf '[Trash Info]\nDeletionDate=2099-01-01T00:00:00\n' > "$MOCK_REFRESH_TRASHINFO"
fi
exec env PATH="${PATH#"$TEST_ENV_DIR/bin:"}" rm "$@"
EOF
chmod +x "$TEST_ENV_DIR/bin/rm"
if ! MOCK_STALLED_PAYLOAD="$at_payload" run_test_case "Desktop Trash Expiry Timeout With Fail-Fast" 1 "trash_timeout.log" \
       --config "$TEST_ENV_DIR/trash_timeout.conf" --clean --force --action-timeout 1 --fail-fast --trash-keep-days 7 \
   || ! grep -qF "Action 'action:trash_expire' for 'Desktop Trash' timed out after 1 seconds." "$TEST_ENV_DIR/trash_timeout.log" \
   || ! grep -qxF "Failed targets: Desktop Trash" "$at_report" \
   || ! grep -qxF "Stopped early: --fail-fast after Desktop Trash; 1 targets not attempted" "$at_report" \
   || ! grep -qxF "Accounted bytes: quarantined=0 permanent=0" "$at_report" \
   || [[ "$(cat "$TEST_ENV_DIR/trash_rm.trace")" != $'started\nstopped' ]] \
   || [[ ! -f "$at_payload" || ! -f "$at_info" || ! -f "$at_later/later.txt" || ! -d "$at_old_sess" ]]; then
  echo -e "${RED}FAIL: timed-out Trash expiry did not stop the unlink, record the failure, and leave later work untouched.${NC}"
  cat "$TEST_ENV_DIR/trash_timeout.log" "$TEST_ENV_DIR/trash_rm.trace" 2>/dev/null || true
  exit 1
fi
# Refresh a queued entry on retry, so the actual byte count differs from the plan.
at_reused="$at_trash/info/reused.trashinfo"
cp -- "$at_info" "$at_reused"
printf 'keep\n' > "$at_trash/files/reused"
if ! MOCK_REFRESH_TRASHINFO="$at_reused" run_test_case "Timed Desktop Trash Expiry Reacquires Lock And Credits Removed Bytes" 0 "trash_timeout_retry.log" \
       --config "$TEST_ENV_DIR/trash_timeout.conf" --clean --force --retry-failed --action-timeout 30 \
   || ! grep -qxF "Accounted bytes: quarantined=0 permanent=$at_bytes" "$at_report" \
   || [[ -e "$at_payload" || -e "$at_info" || ! -f "$at_reused" || ! -f "$at_trash/files/reused" || ! -f "$at_later/later.txt" ]]; then
  echo -e "${RED}FAIL: the expiry retry did not acquire the mutation lock and credit the removed payload and metadata.${NC}"
  cat "$TEST_ENV_DIR/trash_timeout_retry.log" 2>/dev/null || true
  exit 1
fi

# --max-duration / LINUX_CLEANER_MAX_DURATION: cooperative wall-clock cleanup budget checked between targets.
setup_mock_env
md_second="$MOCK_HOME/.cache/md_second"
md_old_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-01-01_00-00-00"
md_report_file="$XDG_STATE_HOME/linux-cleaner/last-report.txt"
cat > "$TEST_ENV_DIR/max_duration.conf" <<EOF
safe|Slow First|\$HOME/.cache/uv|Slow first target|0||action:uv_cache_prune
safe|Second Cache|$md_second|Second target after budget|0||
safe|Missing Third|$MOCK_HOME/.cache/md_missing|Trailing missing target|0||
EOF
cat > "$TEST_ENV_DIR/bin/uv" <<'EOF'
#!/usr/bin/env bash
sleep "${MOCK_MD_SLEEP:-2}"
exit 0
EOF
chmod +x "$TEST_ENV_DIR/bin/uv"
md_reset() {
  mkdir -p "$MOCK_HOME/.cache/uv" "$md_second" "$md_old_sess/0_Old_Target"
  printf 'keep-me\n' > "$md_second/second.txt"
  printf 'old-quarantined\n' > "$md_old_sess/0_Old_Target/old.txt"
  printf 'full|0_Old_Target|%s/.cache/old_target|false|%s|%s\n' \
    "$MOCK_HOME" "$(id -u)" "$(id -g)" > "$md_old_sess/quarantine.meta"
  touch -d "10 days ago" "$md_old_sess"
}

md_reset
# The budget counts from startup, analysis included: leave headroom for a loaded host.
export MOCK_MD_SLEEP=5
if ! run_test_case "Max Duration Stops Between Targets" 0 "max_duration_stop.log" \
       --config "$TEST_ENV_DIR/max_duration.conf" --clean --force --max-duration 3 --trash-keep-days 7 \
   || [[ ! -f "$md_second/second.txt" || -d "$md_old_sess" ]] \
   || ! grep -qF -- "--max-duration 3s budget reached; 1 targets not attempted." "$TEST_ENV_DIR/max_duration_stop.log" \
   || ! grep -q '^Result: cleaned=1 skipped=1 failed=0 ' "$TEST_ENV_DIR/max_duration_stop.log" \
   || ! grep -qxF "Stopped early: --max-duration 3s reached; 1 targets not attempted" "$TEST_ENV_DIR/max_duration_stop.log" \
   || ! grep -qxF "Budget stopped: true" "$TEST_ENV_DIR/max_duration_stop.log" \
   || ! grep -q '^Result: cleaned=1 skipped=1 failed=0 ' "$md_report_file" \
   || ! grep -qxF "Stopped early: --max-duration 3s reached; 1 targets not attempted" "$md_report_file" \
   || ! grep -qxF "Budget stopped: true" "$md_report_file" \
   || ! grep -qxF "Not attempted target: Second Cache" "$md_report_file" \
   || [[ "$(grep -c '^Not attempted target: ' "$md_report_file")" != 1 ]] \
   || ! run_test_case "Max Duration Report JSON" 0 "max_duration_report.json" --report --json --check-health 60 \
   || ! python3 - "$TEST_ENV_DIR/max_duration_report.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
assert d["result"] == "completed", d
assert (d["cleaned"], d["skipped"], d["failed"]) == (1, 1, 0), d
assert d["budget_stopped"] is True, d
assert d["not_attempted_targets"] == ["Second Cache"], d
assert d["fail_fast_stopped"] is None, d
assert d["interrupted"] is None and d["retention_failed"] is False, d
PY
then
  echo -e "${RED}FAIL: --max-duration 3 did not stop cleanly between targets, save Budget stopped: true, run inline retention, and pass --report --check-health.${NC}"
  cat "$TEST_ENV_DIR/max_duration_stop.log" "$md_report_file" "$TEST_ENV_DIR/max_duration_report.json" 2>/dev/null || true
  exit 1
fi
unset MOCK_MD_SLEEP
echo -e "${GREEN}PASS: --max-duration 3 stops cleanly between targets, leaves later targets untouched, runs inline retention, and records Budget stopped: true.${NC}"

# Print the 0-based position of the first cleanup-phase line containing each argument
# (-1 when absent); the plan above "Starting cleanup..." also names every target.
md_cleanup_positions() {
  python3 - "$@" <<'PY'
import re, sys
lines = [re.sub(r"\x1b\[[0-9;]*m", "", l) for l in open(sys.argv[1], encoding="utf-8", errors="replace")]
start = next((n for n, l in enumerate(lines) if "Starting cleanup..." in l), None)
out = []
for needle in sys.argv[2:]:
    pos = -1
    if start is not None:
        pos = next((n for n in range(start, len(lines)) if needle in lines[n]), -1)
    out.append(str(pos))
print(" ".join(out))
PY
}

# The next --max-duration run attempts the target the budget stop left unattempted
# before the rest. The budget is generous so a loaded host cannot stop it early.
md_reset
md_second_pos=-1 md_uv_pos=-1
if ! MOCK_MD_SLEEP=0 run_test_case "Max Duration Resumes Unattempted Targets First" 0 "max_duration_resume.log" \
       --config "$TEST_ENV_DIR/max_duration.conf" --clean --force --max-duration 60 \
   || [[ -e "$md_second/second.txt" ]] \
   || ! grep -qxF "Resuming 1 targets the last --max-duration stop left unattempted." "$TEST_ENV_DIR/max_duration_resume.log" \
   || ! read -r md_second_pos md_uv_pos < <(md_cleanup_positions "$TEST_ENV_DIR/max_duration_resume.log" "Second Cache" "Executing action for Slow First") \
   || (( md_second_pos < 0 || md_uv_pos < 0 || md_second_pos > md_uv_pos )) \
   || grep -q '^Budget stopped:' "$md_report_file" \
   || grep -q '^Not attempted target:' "$md_report_file"; then
  echo -e "${RED}FAIL: a --max-duration run after a budget stop did not attempt the unattempted target first (positions: ${md_second_pos} ${md_uv_pos}).${NC}"
  cat "$TEST_ENV_DIR/max_duration_resume.log" "$md_report_file" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: the next --max-duration run attempts the targets the last budget stop left unattempted first.${NC}"

# The last report has no "Budget stopped: true", so the env budget keeps config order.
md_reset
if ! LINUX_CLEANER_MAX_DURATION=1 run_test_case "Max Duration Env Stops Between Targets" 0 "max_duration_env.log" \
       --config "$TEST_ENV_DIR/max_duration.conf" --clean --force \
   || [[ ! -f "$md_second/second.txt" ]] \
   || grep -q 'Resuming .* targets the last --max-duration stop' "$TEST_ENV_DIR/max_duration_env.log" \
   || ! grep -qxF "Budget stopped: true" "$md_report_file"; then
  echo -e "${RED}FAIL: LINUX_CLEANER_MAX_DURATION=1 did not stop cleanly between targets.${NC}"
  cat "$TEST_ENV_DIR/max_duration_env.log" "$md_report_file" 2>/dev/null || true
  exit 1
fi

# Without --max-duration, a budget-stopped report never changes the config order.
md_second_pos=-1 md_uv_pos=-1
if ! grep -qxF "Not attempted target: Second Cache" "$md_report_file" \
   || ! MOCK_MD_SLEEP=0 run_test_case "No Max Duration Keeps Config Order After Budget Stop" 0 "max_duration_none.log" \
       --config "$TEST_ENV_DIR/max_duration.conf" --clean --force \
   || grep -q 'Resuming .* targets the last --max-duration stop' "$TEST_ENV_DIR/max_duration_none.log" \
   || [[ -e "$md_second/second.txt" ]] \
   || ! read -r md_second_pos md_uv_pos < <(md_cleanup_positions "$TEST_ENV_DIR/max_duration_none.log" "Second Cache" "Executing action for Slow First") \
   || (( md_second_pos < 0 || md_uv_pos < 0 || md_uv_pos > md_second_pos )); then
  echo -e "${RED}FAIL: a run without --max-duration after a budget stop did not keep config order (positions: ${md_second_pos} ${md_uv_pos}).${NC}"
  cat "$TEST_ENV_DIR/max_duration_none.log" "$md_report_file" 2>/dev/null || true
  exit 1
fi

# A report without "Budget stopped: true", or a symlinked one, never reorders the run.
md_resume_src="$TEST_ENV_DIR/max_duration_resume_src.txt"
printf 'Saved: 2026-01-01T00:00:00\nPlan: mode=clean\n\nResult: cleaned=1 skipped=1 failed=0 elapsed=1s\nStopped early: --max-duration 1s reached; 1 targets not attempted\nBudget stopped: true\nNot attempted target: Second Cache\n' > "$md_resume_src"
for md_foreign_case in "unstopped" "symlink"; do
  md_reset
  rm -f -- "$md_report_file"
  if [[ "$md_foreign_case" == unstopped ]]; then
    grep -vxF "Budget stopped: true" "$md_resume_src" > "$md_report_file"
  else
    ln -s "$md_resume_src" "$md_report_file"
  fi
  md_second_pos=-1 md_uv_pos=-1
  if ! MOCK_MD_SLEEP=0 run_test_case "Max Duration Keeps Config Order After Foreign Report ($md_foreign_case)" 0 "max_duration_foreign.log" \
         --config "$TEST_ENV_DIR/max_duration.conf" --clean --force --max-duration 60 \
     || grep -q 'Resuming .* targets the last --max-duration stop' "$TEST_ENV_DIR/max_duration_foreign.log" \
     || [[ -e "$md_second/second.txt" ]] \
     || ! read -r md_second_pos md_uv_pos < <(md_cleanup_positions "$TEST_ENV_DIR/max_duration_foreign.log" "Second Cache" "Executing action for Slow First") \
     || (( md_second_pos < 0 || md_uv_pos < 0 || md_uv_pos > md_second_pos )); then
    echo -e "${RED}FAIL: a --max-duration run after a ${md_foreign_case} report did not keep config order (positions: ${md_second_pos} ${md_uv_pos}).${NC}"
    cat "$TEST_ENV_DIR/max_duration_foreign.log" 2>/dev/null || true
    exit 1
  fi
done
rm -f -- "$md_report_file" "$md_resume_src"
echo -e "${GREEN}PASS: runs without --max-duration, or after a report without Budget stopped: true, keep config order.${NC}"

# --fail-fast in a resumed run counts the targets after the failed one in execution
# order: the resumed order is Fail, Later, Last, Slow First, so a failure of the
# first resumed target leaves 3 targets (config index + 1 would count only 2).
ffr_fail="$MOCK_HOME/.cache/ffr_fail"
ffr_later="$MOCK_HOME/.cache/ffr_later"
ffr_last="$MOCK_HOME/.cache/ffr_last"
cat > "$TEST_ENV_DIR/max_duration_ff.conf" <<EOF
safe|Slow First|\$HOME/.cache/uv|Slow first target|0||action:uv_cache_prune
safe|FF Resume Fail|$ffr_fail|Fails when resumed|0||
safe|FF Resume Later|$ffr_later|Later resumed target|0||
safe|FF Resume Last|$ffr_last|Last resumed target|0||
EOF
mkdir -p "$MOCK_HOME/.cache/uv" "$ffr_fail" "$ffr_later" "$ffr_last"
printf 'fail payload\n' > "$ffr_fail/file"
printf 'later payload\n' > "$ffr_later/file"
printf 'last payload\n' > "$ffr_last/file"
# The budget counts from startup, analysis included: leave headroom for a loaded host.
if ! MOCK_MD_SLEEP=5 run_test_case "Max Duration Fail Fast Seed Budget Stop" 0 "max_duration_ff_seed.log" \
       --config "$TEST_ENV_DIR/max_duration_ff.conf" --clean --force --max-duration 3 \
   || ! grep -qxF "Stopped early: --max-duration 3s reached; 3 targets not attempted" "$md_report_file" \
   || ! grep -qxF "Budget stopped: true" "$md_report_file" \
   || [[ "$(grep -c '^Not attempted target: FF Resume ' "$md_report_file")" != 3 ]] \
   || [[ ! -f "$ffr_fail/file" || ! -f "$ffr_later/file" || ! -f "$ffr_last/file" ]]; then
  echo -e "${RED}FAIL: the --max-duration seed run did not stop after the slow first target with 3 targets not attempted.${NC}"
  cat "$TEST_ENV_DIR/max_duration_ff_seed.log" "$md_report_file" 2>/dev/null || true
  exit 1
fi
# Fail only the first resumed target, leaving report writes functional.
cat > "$TEST_ENV_DIR/bin/rm" <<EOF
#!/usr/bin/env bash
real_rm=\$(PATH="\${PATH#"\$TEST_ENV_DIR/bin:"}" command -v rm)
for arg in "\$@"; do
  [[ "\$arg" == "$ffr_fail" ]] && exit 1
done
exec "\$real_rm" "\$@"
EOF
chmod +x "$TEST_ENV_DIR/bin/rm"
ffr_ok=true
if ! MOCK_MD_SLEEP=0 run_test_case "Max Duration Resumed Fail Fast Counts Execution Order" 1 "max_duration_ff_resume.log" \
       --config "$TEST_ENV_DIR/max_duration_ff.conf" --clean --force --max-duration 60 --fail-fast \
   || ! grep -qxF "Resuming 3 targets the last --max-duration stop left unattempted." "$TEST_ENV_DIR/max_duration_ff_resume.log" \
   || ! grep -qxF "Stopped early: --fail-fast after FF Resume Fail; 3 targets not attempted" "$TEST_ENV_DIR/max_duration_ff_resume.log" \
   || ! grep -qxF "Stopped early: --fail-fast after FF Resume Fail; 3 targets not attempted" "$md_report_file" \
   || ! grep -q '^Result: cleaned=0 skipped=0 failed=1 ' "$md_report_file" \
   || grep -q "Executing action for Slow First" "$TEST_ENV_DIR/max_duration_ff_resume.log" \
   || [[ ! -f "$ffr_fail/file" || ! -f "$ffr_later/file" || ! -f "$ffr_last/file" ]]; then
  ffr_ok=false
fi
rm -f -- "$TEST_ENV_DIR/bin/rm"
if [[ "$ffr_ok" != true ]]; then
  echo -e "${RED}FAIL: a resumed --max-duration --fail-fast run miscounted the targets not attempted after the failure.${NC}"
  cat "$TEST_ENV_DIR/max_duration_ff_resume.log" "$md_report_file" 2>/dev/null || true
  exit 1
fi
rm -rf -- "$ffr_fail" "$ffr_later" "$ffr_last"
rm -f -- "$md_report_file" "$TEST_ENV_DIR/max_duration_ff.conf"
echo -e "${GREEN}PASS: a resumed --max-duration --fail-fast run counts the targets not attempted in execution order.${NC}"

for md_zero_case in "cli" "env" "override"; do
  md_reset
  md_zero_ok=false
  case "$md_zero_case" in
    cli)
      MOCK_MD_SLEEP=0 run_test_case "Max Duration Zero CLI Disables" 0 "max_duration_zero_cli.log" \
        --config "$TEST_ENV_DIR/max_duration.conf" --clean --force --max-duration 0 && md_zero_ok=true
      ;;
    env)
      LINUX_CLEANER_MAX_DURATION=0 MOCK_MD_SLEEP=0 run_test_case "Max Duration Zero Env Disables" 0 "max_duration_zero_env.log" \
        --config "$TEST_ENV_DIR/max_duration.conf" --clean --force && md_zero_ok=true
      ;;
    override)
      LINUX_CLEANER_MAX_DURATION=1 run_test_case "Max Duration Zero CLI Overrides Env" 0 "max_duration_zero_override.log" \
        --config "$TEST_ENV_DIR/max_duration.conf" --clean --force --max-duration 0 && md_zero_ok=true
      ;;
  esac
  if [[ "$md_zero_ok" != true || -e "$md_second/second.txt" ]] \
     || grep -q '^Budget stopped:' "$md_report_file" \
     || grep -q '^Stopped early:' "$md_report_file" \
     || ! run_test_case "Max Duration Zero Report JSON ($md_zero_case)" 0 "max_duration_zero.json" --report --json \
     || ! python3 - "$TEST_ENV_DIR/max_duration_zero.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
assert (d["cleaned"], d["skipped"], d["failed"]) == (2, 0, 0), d
assert d["budget_stopped"] is None, d
PY
  then
    echo -e "${RED}FAIL: --max-duration 0 ($md_zero_case) did not disable the budget.${NC}"
    cat "$TEST_ENV_DIR/max_duration_zero_${md_zero_case}.log" "$md_report_file" "$TEST_ENV_DIR/max_duration_zero.json" 2>/dev/null || true
    exit 1
  fi
done
echo -e "${GREEN}PASS: --max-duration 0 and LINUX_CLEANER_MAX_DURATION=0 disable the budget and CLI overrides the environment.${NC}"

md_env_bad_ec=0
LINUX_CLEANER_MAX_DURATION=-1 PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/max_duration.conf" --dry-run \
  < /dev/null > "$TEST_ENV_DIR/max_duration_env_bad.log" 2>&1 || md_env_bad_ec=$?
if [[ "$md_env_bad_ec" -ne 1 ]] \
   || ! grep -q -- "--max-duration expects a non-negative integer" "$TEST_ENV_DIR/max_duration_env_bad.log" \
   || ! run_test_case "Max Duration Invalid Value" 1 "max_duration_bad.log" \
       --config "$TEST_ENV_DIR/max_duration.conf" --max-duration 1.5 --dry-run \
   || ! grep -q -- "--max-duration expects a non-negative integer" "$TEST_ENV_DIR/max_duration_bad.log" \
   || ! run_test_case "Max Duration Missing Value" 1 "max_duration_noarg.log" \
       --config "$TEST_ENV_DIR/max_duration.conf" --max-duration \
   || ! grep -q -- "--max-duration requires a seconds argument" "$TEST_ENV_DIR/max_duration_noarg.log" \
   || ! run_test_case "Max Duration Option As Value Rejected" 1 "max_duration_optval.log" \
       --config "$TEST_ENV_DIR/max_duration.conf" --max-duration --dry-run \
   || ! grep -qF "Error: --max-duration requires a value, got option '--dry-run'." "$TEST_ENV_DIR/max_duration_optval.log" \
   || ! run_test_case "Max Duration With Report Rejected" 1 "max_duration_report.log" \
       --max-duration 5 --report \
   || ! grep -q -- "--max-duration applies only to cleanup" "$TEST_ENV_DIR/max_duration_report.log" \
   || ! LINUX_CLEANER_MAX_DURATION=5 run_test_case "Max Duration Env With List Sessions Rejected" 1 "max_duration_list.log" \
       --list-sessions \
   || ! grep -q -- "--max-duration applies only to cleanup" "$TEST_ENV_DIR/max_duration_list.log"; then
  echo -e "${RED}FAIL: --max-duration validation or mode exclusion failed (env ec=$md_env_bad_ec).${NC}"
  cat "$TEST_ENV_DIR/max_duration_env_bad.log" "$TEST_ENV_DIR/max_duration_bad.log" "$TEST_ENV_DIR/max_duration_noarg.log" \
    "$TEST_ENV_DIR/max_duration_optval.log" "$TEST_ENV_DIR/max_duration_report.log" "$TEST_ENV_DIR/max_duration_list.log" 2>/dev/null || true
  exit 1
fi
rm -f "$TEST_ENV_DIR/bin/uv"
echo -e "${GREEN}PASS: --max-duration rejects invalid values and read-only modes from the CLI and the environment.${NC}"

# --free-goal / LINUX_CLEANER_FREE_GOAL: stop starting targets once the measured filesystem
# has at least SIZE free. The df stub reports a full filesystem until the first target's
# payload is gone, then plenty of space; it logs every avail probe and the path it measured.
setup_mock_env
fg_first="$MOCK_HOME/.cache/fg_first"
fg_second="$MOCK_HOME/.cache/fg_second"
fg_third="$MOCK_HOME/.cache/fg_third"
fg_report_file="$XDG_STATE_HOME/linux-cleaner/last-report.txt"
fg_probe_log="$TEST_ENV_DIR/fg_df_probes.log"
cat > "$TEST_ENV_DIR/free_goal.conf" <<EOF
safe|Goal First|$fg_first|First target|0||
safe|Goal Second|$fg_second|Second target|0||
safe|Goal Third|$fg_third|Third target|0||
EOF
cat > "$TEST_ENV_DIR/bin/df" <<'MOCK_FG_DF'
#!/usr/bin/env bash
real_df=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v df)
if [[ " $* " == *" --output=avail "* ]]; then
  for fg_arg in "$@"; do :; done
  printf '%s\n' "$fg_arg" >> "$FG_PROBE_LOG"
  case "${MOCK_FG_DF:-rise}" in
    fail) exit 1 ;;
    low) printf 'Avail\n100\n'; exit 0 ;;
  esac
  if [[ -e "$FG_FIRST/payload.bin" ]]; then
    printf 'Avail\n100\n'
  else
    printf 'Avail\n5000000000\n'
  fi
  exit 0
fi
exec "$real_df" "$@"
MOCK_FG_DF
chmod +x "$TEST_ENV_DIR/bin/df"
export FG_PROBE_LOG="$fg_probe_log" FG_FIRST="$fg_first"
fg_reset() {
  rm -f -- "$fg_probe_log"
  mkdir -p "$fg_first" "$fg_second" "$fg_third"
  printf 'first\n' > "$fg_first/payload.bin"
  printf 'second\n' > "$fg_second/payload.bin"
  printf 'third\n' > "$fg_third/payload.bin"
}

fg_reset
if ! run_test_case "Free Goal Stops Between Targets" 0 "free_goal_stop.log" \
       --config "$TEST_ENV_DIR/free_goal.conf" --clean --force --free-goal 1G \
   || [[ -e "$fg_first/payload.bin" || ! -f "$fg_second/payload.bin" || ! -f "$fg_third/payload.bin" ]] \
   || [[ "$(grep -c '' "$fg_probe_log" 2>/dev/null)" != 2 ]] \
   || [[ "$(sort -u "$fg_probe_log")" != "$MOCK_HOME" ]] \
   || ! grep -qF -- "[SKIP] Stopping cleanup: --free-goal 1G reached (4.66 GB free); 2 targets not attempted." "$TEST_ENV_DIR/free_goal_stop.log" \
   || ! grep -q '^Result: cleaned=1 skipped=2 failed=0 ' "$fg_report_file" \
   || ! grep -qxF "Stopped early: --free-goal 1G reached; 2 targets not attempted" "$TEST_ENV_DIR/free_goal_stop.log" \
   || ! grep -qxF "Stopped early: --free-goal 1G reached; 2 targets not attempted" "$fg_report_file" \
   || ! grep -qxF "Not attempted target: Goal Second" "$fg_report_file" \
   || ! grep -qxF "Not attempted target: Goal Third" "$fg_report_file" \
   || grep -q '^Budget stopped:' "$fg_report_file" \
   || ! run_test_case "Free Goal Report JSON" 0 "free_goal_report.json" --report --json --check-health 60 \
   || ! python3 - "$TEST_ENV_DIR/free_goal_report.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
assert d["result"] == "completed", d
assert (d["cleaned"], d["skipped"], d["failed"]) == (1, 2, 0), d
assert d["not_attempted_targets"] == ["Goal Second", "Goal Third"], d
assert d["budget_stopped"] is None and d["fail_fast_stopped"] is None, d
assert d["free_goal_stopped"] is True, d
assert d["interrupted"] is None, d
PY
then
  echo -e "${RED}FAIL: --free-goal 1G did not stop between targets once the goal was reached, record the unattempted targets without Budget stopped: true, and pass --report --check-health.${NC}"
  cat "$TEST_ENV_DIR/free_goal_stop.log" "$fg_report_file" "$fg_probe_log" "$TEST_ENV_DIR/free_goal_report.json" 2>/dev/null || true
  exit 1
fi
# --doctor --json reports the same stop as last_cleanup.free_goal_stopped.
fg_doctor_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --config "$TEST_ENV_DIR/free_goal.conf" --doctor --json \
  < /dev/null > "$TEST_ENV_DIR/free_goal_doctor.json" 2>"$TEST_ENV_DIR/free_goal_doctor.err" || fg_doctor_ec=$?
if [[ "$fg_doctor_ec" -ne 0 ]] || ! python3 - "$TEST_ENV_DIR/free_goal_doctor.json" <<'PY'
import json, sys
lc = json.load(open(sys.argv[1], encoding="utf-8"))["last_cleanup"]
assert lc["free_goal_stopped"] is True, lc
assert lc["budget_stopped"] is False and lc["fail_fast_stopped"] is False, lc
keys = list(lc)
assert keys[keys.index("fail_fast_stopped") + 1] == "free_goal_stopped", keys
PY
then
  echo -e "${RED}FAIL: --doctor --json did not report last_cleanup.free_goal_stopped true after a --free-goal stop (ec=$fg_doctor_ec).${NC}"
  cat "$TEST_ENV_DIR/free_goal_doctor.json" "$TEST_ENV_DIR/free_goal_doctor.err" 2>/dev/null || true
  exit 1
fi

# A mutating --json cleanup prints the same free_goal_stopped: true on stdout.
fg_reset
fg_json_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --config "$TEST_ENV_DIR/free_goal.conf" --clean --force --json --free-goal 1G \
  < /dev/null > "$TEST_ENV_DIR/free_goal_clean.json" 2>"$TEST_ENV_DIR/free_goal_clean.err" || fg_json_ec=$?
if [[ "$fg_json_ec" -ne 0 || -e "$fg_first/payload.bin" || ! -f "$fg_second/payload.bin" || ! -f "$fg_third/payload.bin" ]] \
   || ! run_test_case "Free Goal JSON Cleanup Report Parity" 0 "free_goal_clean_rep.json" --report --json \
   || ! cmp -s "$TEST_ENV_DIR/free_goal_clean.json" "$TEST_ENV_DIR/free_goal_clean_rep.json" \
   || ! python3 - "$TEST_ENV_DIR/free_goal_clean.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
assert d["not_attempted_targets"] == ["Goal Second", "Goal Third"], d
assert d["free_goal_stopped"] is True, d
assert d["budget_stopped"] is None and d["fail_fast_stopped"] is None, d
keys = list(d)
assert keys[keys.index("fail_fast_stopped") + 1] == "free_goal_stopped", keys
assert keys[keys.index("free_goal_stopped") + 1] == "retention_failed", keys
PY
then
  echo -e "${RED}FAIL: --clean --force --json --free-goal 1G did not print free_goal_stopped: true matching --report --json (ec=$fg_json_ec).${NC}"
  cat "$TEST_ENV_DIR/free_goal_clean.json" "$TEST_ENV_DIR/free_goal_clean.err" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: --free-goal 1G stops starting targets once the goal is reached, leaves later targets untouched, and records them as not attempted.${NC}"

# A --free-goal stop is not a budget stop: the next --max-duration run keeps config order.
fg_reset
fg_second_pos=-1 fg_first_pos=-1
if ! MOCK_FG_DF=low run_test_case "Free Goal Stop Keeps Max Duration Order" 0 "free_goal_md_order.log" \
       --config "$TEST_ENV_DIR/free_goal.conf" --clean --force --max-duration 600 \
   || grep -q 'Resuming .* targets the last --max-duration stop' "$TEST_ENV_DIR/free_goal_md_order.log" \
   || [[ -e "$fg_first/payload.bin" || -e "$fg_second/payload.bin" || -e "$fg_third/payload.bin" ]] \
   || ! read -r fg_first_pos fg_second_pos < <(md_cleanup_positions "$TEST_ENV_DIR/free_goal_md_order.log" "Goal First" "Goal Second") \
   || (( fg_first_pos < 0 || fg_second_pos < 0 || fg_first_pos > fg_second_pos )) \
   || [[ -e "$fg_probe_log" ]]; then
  echo -e "${RED}FAIL: a --max-duration run after a --free-goal stop did not keep config order (positions: ${fg_first_pos} ${fg_second_pos}).${NC}"
  cat "$TEST_ENV_DIR/free_goal_md_order.log" "$fg_report_file" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: a --free-goal stop leaves the --max-duration resume order untouched, and runs without --free-goal never probe df.${NC}"

# LINUX_CLEANER_FREE_GOAL from the environment, measured on LINUX_CLEANER_MIN_FREE_PATH
# (which --free-goal accepts without --min-free).
fg_reset
if ! LINUX_CLEANER_FREE_GOAL=2G LINUX_CLEANER_MIN_FREE_PATH="$MOCK_HOME/.cache" run_test_case "Free Goal From Env" 0 "free_goal_env.log" \
       --config "$TEST_ENV_DIR/free_goal.conf" --clean --force \
   || [[ -e "$fg_first/payload.bin" || ! -f "$fg_second/payload.bin" || ! -f "$fg_third/payload.bin" ]] \
   || [[ "$(sort -u "$fg_probe_log")" != "$MOCK_HOME/.cache" ]] \
   || ! grep -qxF "Stopped early: --free-goal 2G reached; 2 targets not attempted" "$fg_report_file"; then
  echo -e "${RED}FAIL: LINUX_CLEANER_FREE_GOAL with LINUX_CLEANER_MIN_FREE_PATH did not stop on the measured path.${NC}"
  cat "$TEST_ENV_DIR/free_goal_env.log" "$fg_report_file" "$fg_probe_log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: LINUX_CLEANER_FREE_GOAL stops the cleanup on the LINUX_CLEANER_MIN_FREE_PATH filesystem.${NC}"

# An unreached goal, an unreadable df (warned once, goal ignored), and a zero goal all
# clean every target and save no stop line.
for fg_case in low fail zero; do
  fg_reset
  fg_ok=false
  case "$fg_case" in
    low)
      MOCK_FG_DF=low run_test_case "Free Goal Not Reached" 0 "free_goal_$fg_case.log" \
        --config "$TEST_ENV_DIR/free_goal.conf" --clean --force --free-goal 1G \
        && [[ "$(grep -c '' "$fg_probe_log" 2>/dev/null)" == 3 ]] && fg_ok=true
      ;;
    fail)
      MOCK_FG_DF=fail run_test_case "Free Goal Unreadable Df" 0 "free_goal_$fg_case.log" \
        --config "$TEST_ENV_DIR/free_goal.conf" --clean --force --free-goal 1G \
        && [[ "$(grep -c '' "$fg_probe_log" 2>/dev/null)" == 1 ]] \
        && [[ "$(grep -cF -- "--free-goal 1G is ignored this run." "$TEST_ENV_DIR/free_goal_$fg_case.log")" == 1 ]] \
        && fg_ok=true
      ;;
    zero)
      LINUX_CLEANER_FREE_GOAL=1G run_test_case "Free Goal Zero CLI Disables" 0 "free_goal_$fg_case.log" \
        --config "$TEST_ENV_DIR/free_goal.conf" --clean --force --free-goal 0 \
        && [[ ! -e "$fg_probe_log" ]] && fg_ok=true
      ;;
  esac
  if [[ "$fg_ok" != true || -e "$fg_first/payload.bin" || -e "$fg_second/payload.bin" || -e "$fg_third/payload.bin" ]] \
     || ! grep -q '^Result: cleaned=3 skipped=0 failed=0 ' "$fg_report_file" \
     || grep -q '^Stopped early:' "$fg_report_file" \
     || grep -q '^Not attempted target:' "$fg_report_file" \
     || ! run_test_case "Free Goal Not Stopped Report JSON" 0 "free_goal_${fg_case}_report.json" --report --json \
     || ! run_test_case "Free Goal Not Stopped Doctor JSON" 0 "free_goal_${fg_case}_doctor.json" \
            --config "$TEST_ENV_DIR/free_goal.conf" --doctor --json \
     || ! python3 - "$TEST_ENV_DIR/free_goal_${fg_case}_report.json" "$TEST_ENV_DIR/free_goal_${fg_case}_doctor.json" <<'PY'
import json, sys
report = json.load(open(sys.argv[1], encoding="utf-8"))
assert report["free_goal_stopped"] is None, report
doctor = json.load(open(sys.argv[2], encoding="utf-8"))
assert doctor["last_cleanup"]["free_goal_stopped"] is False, doctor["last_cleanup"]
PY
  then
    echo -e "${RED}FAIL: --free-goal ($fg_case) did not clean every target, or reported free_goal_stopped without a stop.${NC}"
    cat "$TEST_ENV_DIR/free_goal_$fg_case.log" "$fg_report_file" "$fg_probe_log" \
      "$TEST_ENV_DIR/free_goal_${fg_case}_report.json" "$TEST_ENV_DIR/free_goal_${fg_case}_doctor.json" 2>/dev/null || true
    exit 1
  fi
done
echo -e "${GREEN}PASS: an unreached goal, an unreadable df, and --free-goal 0 clean every target.${NC}"

# Dry runs replay --free-goal; invalid sizes and non-cleanup modes are refused.
fg_reset
fg_next_expect="  cleaner --clean --config $(printf '%q' "$TEST_ENV_DIR/free_goal.conf") --free-goal 20G"
fg_env_bad_ec=0
fg_init_home="$TEST_ENV_DIR/free_goal_init_home"
rm -rf -- "$fg_init_home"
mkdir -p "$fg_init_home"
fg_init_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$fg_init_home" \
  "$CLEANER_SH" --init-env --free-goal 1G \
  < /dev/null > "$TEST_ENV_DIR/free_goal_init_env.log" 2>&1 || fg_init_ec=$?
LINUX_CLEANER_FREE_GOAL=bad PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/free_goal.conf" --dry-run \
  < /dev/null > "$TEST_ENV_DIR/free_goal_env_bad.log" 2>&1 || fg_env_bad_ec=$?
if ! run_test_case "Free Goal Dry Run Next" 0 "free_goal_next.log" \
       --config "$TEST_ENV_DIR/free_goal.conf" --free-goal 20G --dry-run \
   || ! grep -qxF -- "$fg_next_expect" "$TEST_ENV_DIR/free_goal_next.log" \
   || [[ ! -f "$fg_first/payload.bin" ]] \
   || [[ "$fg_env_bad_ec" -ne 1 ]] \
   || ! grep -qF -- "Error: --free-goal expects a size such as 500M or 2G, got 'bad'." "$TEST_ENV_DIR/free_goal_env_bad.log" \
   || ! run_test_case "Free Goal Invalid Size" 1 "free_goal_bad.log" \
       --config "$TEST_ENV_DIR/free_goal.conf" --free-goal 1.5G --clean --force \
   || ! grep -qF -- "Error: --free-goal expects a size such as 500M or 2G, got '1.5G'." "$TEST_ENV_DIR/free_goal_bad.log" \
   || [[ ! -f "$fg_first/payload.bin" ]] \
   || ! run_test_case "Free Goal Missing Value" 1 "free_goal_noarg.log" \
       --config "$TEST_ENV_DIR/free_goal.conf" --free-goal \
   || ! grep -qF -- "Error: --free-goal requires a size argument." "$TEST_ENV_DIR/free_goal_noarg.log" \
   || ! run_test_case "Free Goal With Restore Rejected" 1 "free_goal_restore.log" \
       --free-goal 1G --restore latest \
   || ! grep -qF -- "Error: --free-goal applies only to cleanup runs or --init-env (not --restore, --purge-sessions, --list-sessions, --list-targets, --check-config, --report, --check-health, --init-config, or --doctor)." "$TEST_ENV_DIR/free_goal_restore.log" \
   || [[ "$fg_init_ec" -ne 0 ]] \
   || grep -qF -- "applies only to cleanup runs" "$TEST_ENV_DIR/free_goal_init_env.log" \
   || [[ "$(command grep -cx 'LINUX_CLEANER_FREE_GOAL=1G' "$fg_init_home/.config/linux-cleaner/env" 2>/dev/null)" != 1 ]] \
   || [[ -e "$MOCK_HOME/.config/linux-cleaner/env" ]]; then
  echo -e "${RED}FAIL: --free-goal dry-run replay, validation, mode exclusion, or --init-env scaffold failed (env ec=$fg_env_bad_ec, init-env ec=$fg_init_ec).${NC}"
  cat "$TEST_ENV_DIR/free_goal_next.log" "$TEST_ENV_DIR/free_goal_env_bad.log" "$TEST_ENV_DIR/free_goal_bad.log" \
    "$TEST_ENV_DIR/free_goal_noarg.log" "$TEST_ENV_DIR/free_goal_restore.log" "$TEST_ENV_DIR/free_goal_init_env.log" 2>/dev/null || true
  exit 1
fi
rm -rf -- "$fg_init_home"
echo -e "${GREEN}PASS: --free-goal replays in the dry-run Next: command, rejects invalid sizes and --restore, and --init-env writes LINUX_CLEANER_FREE_GOAL.${NC}"

# A cleanup dry run previews a --free-goal already met as would_skip "free_goal_reached"
# (the cleanup loop probes before its first target): a note, --exit-code 0, preview
# gauge 1, and no preview notification. An unmet goal, an unreadable df (warned once),
# no goal, and an earlier gate that already skips leave every preview output unchanged.
fg_metrics_file="$TEST_ENV_DIR/fg_preview.prom"
fg_notify_log="$TEST_ENV_DIR/fg_notify.log"
cat > "$TEST_ENV_DIR/bin/notify-send" <<'FG_NOTIFY'
#!/usr/bin/env bash
printf '%s\n' "$*" "---" >> "$FG_NOTIFY_LOG"
FG_NOTIFY
chmod +x "$TEST_ENV_DIR/bin/notify-send"
export FG_NOTIFY_LOG="$fg_notify_log"
fg_preview_note="Free space 4.66 GB is at or above --free-goal 1G: a cleanup run would stop before its first target."
fg_unreadable_warning="Warning: cannot read free space on the filesystem holding HOME; --free-goal 1G is ignored this run."
for fg_case in reached low fail none precedence; do
  fg_reset
  fg_df_mode=rise fg_expect_skip=null fg_expect_probes=1
  fg_args=(--config "$TEST_ENV_DIR/free_goal.conf" --free-goal 1G)
  case "$fg_case" in
    reached) rm -f -- "$fg_first/payload.bin"; fg_expect_skip=free_goal_reached ;;
    low) fg_df_mode=low ;;
    fail) fg_df_mode=fail ;;
    none) fg_args=(--config "$TEST_ENV_DIR/free_goal.conf"); fg_expect_probes=0 ;;
    precedence)
      rm -f -- "$fg_first/payload.bin"
      fg_args+=(--min-reclaim 1G)
      fg_expect_skip=skipped_below_min_reclaim fg_expect_probes=0
      ;;
  esac
  fg_expect_ec=0 fg_expect_gauge=1 fg_expect_notes=0
  if [[ "$fg_expect_skip" == null ]]; then
    fg_expect_ec=2 fg_expect_gauge=0 fg_expect_notes=1
  fi
  fg_preview_ok=true
  for fg_format in text json; do
    rm -f -- "$fg_probe_log" "$fg_metrics_file" "$fg_notify_log"
    fg_run_args=("${fg_args[@]}" --dry-run --exit-code)
    [[ "$fg_format" == json ]] && fg_run_args+=(--json)
    echo -e "\n${BOLD}Test Case: Free Goal Preview Would Skip $fg_case $fg_format${NC}"
    fg_ec=0
    MOCK_FG_DF="$fg_df_mode" LINUX_CLEANER_PREVIEW_NOTIFY=1 LINUX_CLEANER_PREVIEW_METRICS_FILE="$fg_metrics_file" \
      PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" "${fg_run_args[@]}" \
      < /dev/null > "$TEST_ENV_DIR/fg_preview.out" 2> "$TEST_ENV_DIR/fg_preview.err" || fg_ec=$?
    fg_probes=0
    [[ -e "$fg_probe_log" ]] && fg_probes=$(grep -c '' "$fg_probe_log")
    fg_notes=0
    [[ -e "$fg_notify_log" ]] && fg_notes=$(grep -c '^---$' "$fg_notify_log")
    fg_warnings=$(grep -cF -- "$fg_unreadable_warning" "$TEST_ENV_DIR/fg_preview.err" || true)
    fg_expect_warnings=0
    [[ "$fg_case" == fail ]] && fg_expect_warnings=1
    if [[ "$fg_ec" -ne "$fg_expect_ec" || "$fg_probes" -ne "$fg_expect_probes" || "$fg_notes" -ne "$fg_expect_notes" ]] \
       || [[ "$fg_warnings" -ne "$fg_expect_warnings" ]] \
       || ! grep -qxF "linux_cleaner_preview_would_skip $fg_expect_gauge" "$fg_metrics_file" \
       || [[ ! -f "$fg_second/payload.bin" || ! -f "$fg_third/payload.bin" ]]; then
      fg_preview_ok=false
    elif [[ "$fg_format" == json ]]; then
      python3 - "$TEST_ENV_DIR/fg_preview.out" "$fg_expect_skip" <<'PY' || fg_preview_ok=false
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
expected = None if sys.argv[2] == "null" else sys.argv[2]
assert d["would_skip"] == expected, d
PY
    elif [[ "$fg_expect_skip" == free_goal_reached ]]; then
      if ! grep -qxF -- "$fg_preview_note" "$TEST_ENV_DIR/fg_preview.out" \
         || grep -q '^Next:' "$TEST_ENV_DIR/fg_preview.out"; then
        fg_preview_ok=false
      fi
    elif grep -qF -- "--free-goal 1G: a cleanup run would stop" "$TEST_ENV_DIR/fg_preview.out"; then
      fg_preview_ok=false
    elif [[ "$fg_expect_skip" == null ]] && ! grep -q '^Next:' "$TEST_ENV_DIR/fg_preview.out"; then
      fg_preview_ok=false
    fi
    if [[ "$fg_preview_ok" != true ]]; then
      echo -e "${RED}FAIL: --free-goal dry-run preview ($fg_case, $fg_format) expected would_skip $fg_expect_skip, exit $fg_expect_ec, $fg_expect_probes probes, $fg_expect_notes notifications, gauge $fg_expect_gauge (got exit $fg_ec, $fg_probes probes, $fg_notes notifications, $fg_warnings warnings).${NC}"
      cat "$TEST_ENV_DIR/fg_preview.out" "$TEST_ENV_DIR/fg_preview.err" "$fg_metrics_file" "$fg_notify_log" 2>/dev/null || true
      exit 1
    fi
  done
done
rm -f "$TEST_ENV_DIR/bin/notify-send" "$fg_metrics_file" "$fg_notify_log"
unset FG_NOTIFY_LOG
echo -e "${GREEN}PASS: a cleanup dry run previews a met --free-goal as free_goal_reached (note, exit 0, gauge 1, no notification) and leaves unmet, unreadable, absent, and earlier-gated previews unchanged.${NC}"
rm -f "$TEST_ENV_DIR/bin/df"
unset FG_PROBE_LOG FG_FIRST

# --show-matches previews exactly the eligible paths, without mutating targets.
setup_mock_env
sm_dir="$MOCK_HOME/.cache/show matches"
mkdir -p "$sm_dir"
printf 'old\n' > "$sm_dir/old file.txt"
printf 'new\n' > "$sm_dir/new file.txt"
printf 'excluded\n' > "$sm_dir/excluded.txt"
touch -d '10 days ago' "$sm_dir/old file.txt" "$sm_dir/excluded.txt"
cat > "$TEST_ENV_DIR/show_matches.conf" <<EOF
safe|Match Target|\$HOME/.cache/show matches|Match preview|7||
EOF
if ! run_test_case "Show Matches Lists Only Eligible Files" 0 "show_matches.log" \
       --config "$TEST_ENV_DIR/show_matches.conf" --show-matches --dry-run --exclude excluded.txt \
   || [[ $(grep '^    /' "$TEST_ENV_DIR/show_matches.log") != "    $sm_dir/old file.txt" ]] \
   || ! grep -qxF "    $sm_dir/old file.txt" < <(grep -A1 -F '[FOUND] Match Target' "$TEST_ENV_DIR/show_matches.log") \
   || ! run_test_case "No Match Listing Without Flag" 0 "no_show_matches.log" \
       --config "$TEST_ENV_DIR/show_matches.conf" --debug --dry-run --exclude excluded.txt \
   || grep -qF "$sm_dir/old file.txt" "$TEST_ENV_DIR/no_show_matches.log" \
   || ! run_test_case "Quiet Suppresses Match Listing" 0 "quiet_show_matches.log" \
       --config "$TEST_ENV_DIR/show_matches.conf" --show-matches --quiet --dry-run \
   || grep -q '^    /' "$TEST_ENV_DIR/quiet_show_matches.log"; then
  echo -e "${RED}FAIL: match listing did not respect age, exclusions, target grouping, or output flags.${NC}"
  exit 1
fi

for sm_mode in --clean --force -f --interactive -i --restore --purge-sessions \
    --list-sessions --list-targets --check-config --report --init-config --init-env --doctor; do
  sm_args=("$sm_mode")
  case "$sm_mode" in
    --restore) sm_args+=(latest) ;;
    --purge-sessions) sm_args+=(all) ;;
  esac
  if ! run_test_case "Show Matches Rejects $sm_mode" 1 "show_matches_conflict.log" \
         --config "$TEST_ENV_DIR/show_matches.conf" --show-matches "${sm_args[@]}" \
     || ! grep -q 'cannot be combined' "$TEST_ENV_DIR/show_matches_conflict.log" \
     || ! run_test_case "Show Matches Rejects $sm_mode Before Dry Run" 1 "show_matches_conflict.log" \
         --config "$TEST_ENV_DIR/show_matches.conf" "${sm_args[@]}" --dry-run --show-matches \
     || ! grep -q 'cannot be combined' "$TEST_ENV_DIR/show_matches_conflict.log" \
     || [[ ! -f "$sm_dir/old file.txt" || ! -f "$sm_dir/new file.txt" || ! -f "$sm_dir/excluded.txt" ]]; then
    echo -e "${RED}FAIL: --show-matches accepted $sm_mode or changed a target.${NC}"
    exit 1
  fi
done

# A JSON dry run carries the same eligible paths as a "matches" array on each
# listed target (raw names JSON-escaped, invalid UTF-8 as U+FFFD) and omits the
# key elsewhere; a mutating JSON cleanup still refuses --show-matches.
echo -e "\n${BOLD}Test Case: Show Matches JSON Lists Only Eligible Files${NC}"
sm_odd_dir="$MOCK_HOME/.cache/sm odd"
mkdir -p "$sm_odd_dir"
printf 'x\n' > "$sm_odd_dir/bad"$'\xff'"name"
printf 'x\n' > "$sm_odd_dir/nl"$'\n'"name"
printf 'x\n' > "$sm_odd_dir/excluded.txt"
cat > "$TEST_ENV_DIR/show_matches_json.conf" <<EOF
safe|Missing Target|\$HOME/.cache/sm missing|Missing preview|0||
safe|Match Target|\$HOME/.cache/show matches|Match preview|7||
safe|Odd Names|\$HOME/.cache/sm odd|Odd file names|0||
EOF
smj_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --config "$TEST_ENV_DIR/show_matches_json.conf" \
  --dry-run --json --show-matches --exclude excluded.txt \
  < /dev/null > "$TEST_ENV_DIR/show_matches_json.out" 2> "$TEST_ENV_DIR/show_matches_json.err" || smj_ec=$?
smj_plain_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --config "$TEST_ENV_DIR/show_matches_json.conf" \
  --dry-run --json --exclude excluded.txt \
  < /dev/null > "$TEST_ENV_DIR/show_matches_json_plain.out" 2>&1 || smj_plain_ec=$?
smj_check_ec=0
python3 - "$TEST_ENV_DIR/show_matches_json.out" "$TEST_ENV_DIR/show_matches_json_plain.out" "$sm_dir" "$sm_odd_dir" <<'PY' || smj_check_ec=$?
import json, sys
out, plain_out, sm_dir, odd_dir = sys.argv[1:]
with open(out, encoding="utf-8") as fh:
    data = json.load(fh)
targets = {t["name"]: t for t in data["targets"]}
assert targets["Match Target"]["status"] == "found", targets["Match Target"]
assert targets["Match Target"]["matches"] == [sm_dir + "/old file.txt"], targets["Match Target"]
assert sorted(targets["Odd Names"]["matches"]) == sorted(
    [odd_dir + "/bad�name", odd_dir + "/nl\nname"]), targets["Odd Names"]
assert targets["Missing Target"]["status"] == "missing", targets["Missing Target"]
assert "matches" not in targets["Missing Target"], targets["Missing Target"]
with open(plain_out, encoding="utf-8") as fh:
    plain = json.load(fh)
assert all("matches" not in t for t in plain["targets"]), plain
PY
if [[ $smj_ec -ne 0 || $smj_plain_ec -ne 0 || $smj_check_ec -ne 0 || -s "$TEST_ENV_DIR/show_matches_json.err" ]] \
   || ! run_test_case "Show Matches Rejects --clean --json" 1 "show_matches_conflict.log" \
       --config "$TEST_ENV_DIR/show_matches_json.conf" --clean --json --show-matches \
   || ! grep -q 'cannot be combined' "$TEST_ENV_DIR/show_matches_conflict.log" \
   || [[ ! -f "$sm_dir/old file.txt" || ! -f "$sm_dir/new file.txt" || ! -f "$sm_dir/excluded.txt" ]] \
   || [[ ! -f "$sm_odd_dir/bad"$'\xff'"name" || ! -f "$sm_odd_dir/nl"$'\n'"name" || ! -f "$sm_odd_dir/excluded.txt" ]]; then
  echo -e "${RED}FAIL: --dry-run --json --show-matches did not list exactly the eligible paths per target (exit $smj_ec/$smj_plain_ec/$smj_check_ec), or a JSON cleanup accepted it.${NC}"
  cat "$TEST_ENV_DIR/show_matches_json.out" "$TEST_ENV_DIR/show_matches_json.err"
  exit 1
fi
rm -rf "$sm_odd_dir"
echo -e "${GREEN}PASS: --dry-run --json --show-matches lists exactly the eligible paths per target.${NC}"

for ec_mode in --clean --force -f --interactive -i --restore --purge-sessions \
    --hold-session --release-session --list-sessions --list-targets --check-config --report --init-config --init-env --doctor; do
  ec_args=("$ec_mode")
  case "$ec_mode" in
    --restore|--hold-session|--release-session) ec_args+=(latest) ;;
    --purge-sessions) ec_args+=(all) ;;
  esac
  if ! run_test_case "Exit Code Rejects $ec_mode" 1 "exit_code_conflict.log" \
         --config "$TEST_ENV_DIR/show_matches.conf" --exit-code "${ec_args[@]}" \
     || ! grep -q 'cannot be combined' "$TEST_ENV_DIR/exit_code_conflict.log" \
     || ! run_test_case "Exit Code Rejects $ec_mode Before Dry Run" 1 "exit_code_conflict.log" \
         --config "$TEST_ENV_DIR/show_matches.conf" "${ec_args[@]}" --dry-run --exit-code \
     || ! grep -q 'cannot be combined' "$TEST_ENV_DIR/exit_code_conflict.log" \
     || [[ ! -f "$sm_dir/old file.txt" || ! -f "$sm_dir/new file.txt" || ! -f "$sm_dir/excluded.txt" ]]; then
    echo -e "${RED}FAIL: --exit-code accepted $ec_mode or changed a target.${NC}"
    exit 1
  fi
done
# An inherited force without --dry-run is a cleanup run: refused. (With --dry-run it is a
# preview and accepted; see "Preview Gates Ignore Inherited Force".)
if ! LINUX_CLEANER_FORCE=1 run_test_case "Exit Code Rejects Inherited Force" 1 "exit_code_force.log" \
       --config "$TEST_ENV_DIR/show_matches.conf" --exit-code \
   || ! run_test_case "Exit Code With Match Listing" 2 "exit_code_matches.log" \
       --config "$TEST_ENV_DIR/show_matches.conf" --show-matches --exit-code \
   || ! grep -qxF "    $sm_dir/old file.txt" "$TEST_ENV_DIR/exit_code_matches.log"; then
  echo -e "${RED}FAIL: --exit-code ignored inherited force or broke match listings.${NC}"
  exit 1
fi

cat > "$TEST_ENV_DIR/show_matches.conf" <<EOF
safe|Match Target|\$HOME/.cache/show matches|Match preview|0||
EOF
if ! run_test_case "Unfiltered Match Shows Only Target" 0 "show_matches_whole.log" \
       --config "$TEST_ENV_DIR/show_matches.conf" --show-matches \
   || [[ $(grep '^    /' "$TEST_ENV_DIR/show_matches_whole.log") != "    $sm_dir" ]] \
   || ! run_test_case "Exclusion Only Match Listing" 0 "show_matches_exclude.log" \
       --config "$TEST_ENV_DIR/show_matches.conf" --show-matches --exclude excluded.txt \
   || ! grep -qxF "    $sm_dir/old file.txt" "$TEST_ENV_DIR/show_matches_exclude.log" \
   || ! grep -qxF "    $sm_dir/new file.txt" "$TEST_ENV_DIR/show_matches_exclude.log" \
   || grep -qF "$sm_dir/excluded.txt" "$TEST_ENV_DIR/show_matches_exclude.log"; then
  echo -e "${RED}FAIL: unfiltered or exclusion-only match listing is incorrect.${NC}"
  exit 1
fi

ln -s 'old file.txt' "$sm_dir/old link"
touch -h -d '10 days ago' "$sm_dir/old link"
cat > "$TEST_ENV_DIR/show_matches.conf" <<EOF
safe|Old File|\$HOME/.cache/show matches/old file.txt|Old single file|7||
safe|New File|\$HOME/.cache/show matches/new file.txt|New single file|7||
safe|Excluded File|\$HOME/.cache/show matches/excluded.txt|Excluded single file|7||
safe|Directory|\$HOME/.cache/show matches|Files and symlinks|7||
EOF
if ! run_test_case "Single File And Directory Overlap" 1 "show_matches_overlap.log" \
       --config "$TEST_ENV_DIR/show_matches.conf" --show-matches --exclude excluded.txt \
   || ! grep -q 'overlapping cleanup rows' "$TEST_ENV_DIR/show_matches_overlap.log" \
   || ! run_test_case "Single File Matches" 0 "show_matches_files.log" \
       --config "$TEST_ENV_DIR/show_matches.conf" --show-matches --exclude excluded.txt --exclude-target-exact Directory \
   || [[ $(grep -cxF "    $sm_dir/old file.txt" "$TEST_ENV_DIR/show_matches_files.log") != 1 ]] \
   || grep -qF "$sm_dir/new file.txt" "$TEST_ENV_DIR/show_matches_files.log" \
   || grep -qF "$sm_dir/excluded.txt" "$TEST_ENV_DIR/show_matches_files.log" \
   || ! run_test_case "Directory And Symlink Matches" 0 "show_matches_dir.log" \
       --config "$TEST_ENV_DIR/show_matches.conf" --show-matches --exclude excluded.txt --only-target-exact Directory \
   || [[ $(grep -cxF "    $sm_dir/old file.txt" "$TEST_ENV_DIR/show_matches_dir.log") != 1 ]] \
   || ! grep -qxF "    $sm_dir/old link" "$TEST_ENV_DIR/show_matches_dir.log" \
   || grep -qF "$sm_dir/new file.txt" "$TEST_ENV_DIR/show_matches_dir.log" \
   || grep -qF "$sm_dir/excluded.txt" "$TEST_ENV_DIR/show_matches_dir.log"; then
  echo -e "${RED}FAIL: single-file or symlink match listing is incorrect.${NC}"
  exit 1
fi
# A file name with an escape and a newline is printed quoted on one line.
sm_ctrl_name=$'evil\e[2Jname\n    forged'
printf 'c\n' > "$sm_dir/$sm_ctrl_name"
touch -d '10 days ago' "$sm_dir/$sm_ctrl_name"
cat > "$TEST_ENV_DIR/show_matches.conf" <<EOF
safe|Directory|\$HOME/.cache/show matches|Files and symlinks|7||
EOF
if ! run_test_case "Show Matches Quotes Control Characters" 0 "show_matches_ctrl.log" \
       --config "$TEST_ENV_DIR/show_matches.conf" --show-matches \
   || grep -q $'\e' "$TEST_ENV_DIR/show_matches_ctrl.log" \
   || grep -qxF '    forged' "$TEST_ENV_DIR/show_matches_ctrl.log" \
   || ! grep -qF "    $(printf '%q' "$sm_dir/$sm_ctrl_name")" "$TEST_ENV_DIR/show_matches_ctrl.log"; then
  echo -e "${RED}FAIL: --show-matches printed a raw control character or a forged line.${NC}"
  exit 1
fi
rm -f -- "$sm_dir/$sm_ctrl_name"

# An unreadable subdirectory must not end the preview of later targets.
mkdir -p "$sm_dir/locked" "$MOCK_HOME/.cache/after"
printf 'z\n' > "$sm_dir/locked/z"
printf 'a\n' > "$MOCK_HOME/.cache/after/a"
chmod 000 "$sm_dir/locked"
cat > "$TEST_ENV_DIR/show_matches.conf" <<EOF
safe|Directory|\$HOME/.cache/show matches|Files and symlinks|7||
safe|After|\$HOME/.cache/after|Later target|0||
EOF
sm_locked_ok=true
if ! run_test_case "Show Matches Survives Unreadable Subdirectory" 0 "show_matches_locked.log" \
       --config "$TEST_ENV_DIR/show_matches.conf" --show-matches \
   || ! grep -qxF "    $MOCK_HOME/.cache/after" "$TEST_ENV_DIR/show_matches_locked.log"; then
  sm_locked_ok=false
fi
chmod 755 "$sm_dir/locked"
if [[ "$sm_locked_ok" != true ]]; then
  echo -e "${RED}FAIL: --show-matches stopped at an unreadable subdirectory.${NC}"
  cat "$TEST_ENV_DIR/show_matches_locked.log"
  exit 1
fi
echo -e "${GREEN}PASS: --show-matches lists eligible paths only and refuses incompatible modes without deletion.${NC}"

# Inline retention counts this run's own session. When it purges that session, no Undo
# command may be offered for it.
echo -e "\n${BOLD}Test Case: No Undo For A Purged Own Session${NC}"
own_purge="$TEST_ENV_DIR/own-purge"
for own_purge_limit in 100K 10M; do
  rm -rf "$own_purge"
  mkdir -p "$own_purge/home" "$own_purge/big"
  head -c 300000 /dev/zero > "$own_purge/big/file"
  printf 'safe|Big|%s/big|Larger than the limit|0||\n' "$own_purge" > "$own_purge/c.conf"
  own_purge_rc=0
  HOME="$own_purge/home" XDG_CONFIG_HOME="$own_purge/home/.config" XDG_STATE_HOME="$own_purge/home/.local/state" "$CLEANER_SH" --config "$own_purge/c.conf" --clean --force --trash --trash-max-size "$own_purge_limit" > "$own_purge/log" 2>&1 || own_purge_rc=$?
  own_purge_left=$({ find "$own_purge/home/.cache/linux-cleaner/quarantine" -mindepth 1 -maxdepth 1 -name '2*' 2>/dev/null || true; } | wc -l)
  own_purge_undo=$(grep -c '^Undo: cleaner --restore ' "$own_purge/log" || true)
  own_purge_warn=$(grep -c "already purged this run's own session" "$own_purge/log" || true)
  if [[ "$own_purge_rc $own_purge_left $own_purge_undo $own_purge_warn" != "0 $([[ "$own_purge_limit" == 100K ]] && echo '0 0 1' || echo '1 1 0')" ]]; then
    echo -e "${RED}FAIL: wrong undo hint at --trash-max-size $own_purge_limit (rc=$own_purge_rc sessions=$own_purge_left undo=$own_purge_undo warning=$own_purge_warn).${NC}"
    cat "$own_purge/log"
    exit 1
  fi
done
echo -e "${GREEN}PASS: the Undo command is offered only while the session exists.${NC}"
