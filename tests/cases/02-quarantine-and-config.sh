# shellcheck shell=bash
# SPDX-License-Identifier: GPL-3.0-or-later
# shellcheck source=tests/lib/harness.sh
[[ -n "${CLEANER_TEST_HARNESS_LOADED:-}" ]] || source "$(dirname "${BASH_SOURCE[0]}")/../lib/harness.sh"
echo -e "\n${BOLD}Test Case: LINUX_CLEANER_ALLOW_OUTSIDE_HOME Env${NC}"
LINUX_CLEANER_ALLOW_OUTSIDE_HOME=1 PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --debug --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run \
  > "$TEST_ENV_DIR/allow_outside_env.log" 2>&1 || allow_env_ec=$?
if [[ ${allow_env_ec:-0} -eq 0 ]] \
   && grep -q "FOUND.*Outside HOME Target.*(outside HOME)$" "$TEST_ENV_DIR/allow_outside_env.log" \
   && grep -qF "Warning: LINUX_CLEANER_ALLOW_OUTSIDE_HOME is deprecated and has no effect; targets outside HOME are always allowed." "$TEST_ENV_DIR/allow_outside_env.log" \
   && ! grep -q "WARNING.*Outside HOME Target" "$TEST_ENV_DIR/allow_outside_env.log"; then
  echo -e "${GREEN}PASS: LINUX_CLEANER_ALLOW_OUTSIDE_HOME warns once and the run still succeeds.${NC}"
else
  echo -e "${RED}FAIL: LINUX_CLEANER_ALLOW_OUTSIDE_HOME did not warn or the run failed (ec=${allow_env_ec:-0}).${NC}"
  cat "$TEST_ENV_DIR/allow_outside_env.log"
  exit 1
fi

# Flag and env together still warn at most once.
setup_mock_env
echo -e "\n${BOLD}Test Case: Allow Outside HOME Deprecation Once${NC}"
both_ec=0
LINUX_CLEANER_ALLOW_OUTSIDE_HOME=1 PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --allow-outside-home --debug --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run \
  > "$TEST_ENV_DIR/allow_outside_both.log" 2>&1 || both_ec=$?
both_warns=$(grep -c 'deprecated and has no effect' "$TEST_ENV_DIR/allow_outside_both.log" || true)
if [[ "$both_ec" -eq 0 && "$both_warns" -eq 1 ]]; then
  echo -e "${GREEN}PASS: flag and env together print one deprecation warning.${NC}"
else
  echo -e "${RED}FAIL: expected one deprecation warning and exit 0 (ec=$both_ec warns=$both_warns).${NC}"
  cat "$TEST_ENV_DIR/allow_outside_both.log"
  exit 1
fi

# Default cleanup asks one question; outside-HOME targets get no extra prompt.
setup_mock_env
mkdir -p "$OUTSIDE_DIR/first" "$OUTSIDE_DIR/second"
printf 'outside one\n' > "$OUTSIDE_DIR/first/cache.txt"
printf 'outside two\n' > "$OUTSIDE_DIR/second/cache.txt"
cat > "$TEST_ENV_DIR/outside_confirmation.conf" <<EOF
safe|Outside One|$OUTSIDE_DIR/first|first outside cache|0||
safe|Outside Two|$OUTSIDE_DIR/second|second outside cache|0||
safe|Inside|$MOCK_HOME/.cache/yarn|inside cache|0||
EOF
echo -e "\n${BOLD}Test Case: Outside HOME Single Confirmation${NC}"
outside_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/outside_confirmation.conf" --clean \
  < <(printf 'y\n') > "$TEST_ENV_DIR/outside_confirmation.log" 2>&1 || outside_ec=$?
prompt_count=$(grep -oF '[y/N]:' "$TEST_ENV_DIR/outside_confirmation.log" | wc -l) || prompt_count=0
if [[ "$outside_ec" -eq 0 && "$prompt_count" -eq 1 \
      && ! -f "$OUTSIDE_DIR/first/cache.txt" && ! -f "$OUTSIDE_DIR/second/cache.txt" \
      && ! -f "$MOCK_HOME/.cache/yarn/yarn-cache.json" ]] \
   && ! grep -q 'outside HOME. Clean them too' "$TEST_ENV_DIR/outside_confirmation.log"; then
  echo -e "${GREEN}PASS: one confirmation cleans inside and outside-HOME targets.${NC}"
else
  echo -e "${RED}FAIL: expected one prompt and every target cleaned (ec=$outside_ec prompts=$prompt_count).${NC}"
  cat "$TEST_ENV_DIR/outside_confirmation.log"
  exit 1
fi

# 5. Test Case: Age Filter execution (Force Clean)
setup_mock_env
if run_test_case "Age Filter Execution" 0 "age_clean.log" --config "$TEST_ENV_DIR/test_cleaner.conf" --force; then
  # Check that old files/symlinks are deleted, but new files/symlinks are kept
  if [[ ! -f "$MOCK_HOME/.gemini/tmp/old_file.tmp" ]] && \
     [[ ! -L "$MOCK_HOME/.gemini/tmp/old_link.tmp" ]] && \
     [[ -f "$MOCK_HOME/.gemini/tmp/new_file.tmp" ]] && \
     [[ -L "$MOCK_HOME/.gemini/tmp/new_link.tmp" ]]; then
    echo -e "${GREEN}PASS: Age filter deleted old files/symlinks and preserved new files/symlinks.${NC}"
  else
    echo -e "${RED}FAIL: Age filter did not execute correctly for files or symlinks.${NC}"
    echo "Exists old file: $([[ -f "$MOCK_HOME/.gemini/tmp/old_file.tmp" ]] && echo "yes" || echo "no")"
    echo "Exists old symlink: $([[ -L "$MOCK_HOME/.gemini/tmp/old_link.tmp" ]] && echo "yes" || echo "no")"
    echo "Exists new file: $([[ -f "$MOCK_HOME/.gemini/tmp/new_file.tmp" ]] && echo "yes" || echo "no")"
    echo "Exists new symlink: $([[ -L "$MOCK_HOME/.gemini/tmp/new_link.tmp" ]] && echo "yes" || echo "no")"
    exit 1
  fi
else
  exit 1
fi

# Digit-only ages are decimal configuration values, not Bash arithmetic literals.
assert_zero_padded_age_filter() {
  local mode="$1" label="$2"
  local target old_file recent_file quarantined_old=""
  local -a mode_args=()

  setup_mock_env
  target="$MOCK_HOME/.cache/zero_padded_age"
  old_file="$target/old.txt"
  recent_file="$target/recent.txt"
  mkdir -p "$target"
  echo old > "$old_file"
  echo recent > "$recent_file"
  touch -d "10 days ago" "$old_file"
  touch -d "2 days ago" "$recent_file"
  printf 'safe|Zero Padded Age|%s|Decimal age filter|08||\n' "$target" > "$TEST_ENV_DIR/zero_padded_age.conf"
  [[ "$mode" == trash ]] && mode_args+=(--trash)

  if run_test_case "$label" 0 "zero_padded_${mode}.log" \
       --config "$TEST_ENV_DIR/zero_padded_age.conf" --force "${mode_args[@]}"; then
    if [[ "$mode" == trash ]]; then
      quarantined_old=$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -name old.txt -print -quit)
    fi
    if [[ ! -e "$old_file" && -f "$recent_file" ]] \
       && [[ "$mode" != trash || -n "$quarantined_old" ]] \
       && ! grep -q "value too great for base" "$TEST_ENV_DIR/zero_padded_${mode}.log"; then
      echo -e "${GREEN}PASS: $label treated 08 as an eight-day filter.${NC}"
      return 0
    fi
  fi

  echo -e "${RED}FAIL: $label did not preserve only the recent file.${NC}"
  cat "$TEST_ENV_DIR/zero_padded_${mode}.log"
  return 1
}

assert_zero_padded_age_filter permanent "Zero-Padded Age Permanent" || exit 1
assert_zero_padded_age_filter trash "Zero-Padded Age Trash" || exit 1

setup_mock_env
zero_age_target="$MOCK_HOME/.cache/all_zero_age"
mkdir -p "$zero_age_target"
echo payload > "$zero_age_target/payload"
printf 'safe|All Zero Age|%s|Whole target|000||\n' "$zero_age_target" > "$TEST_ENV_DIR/all_zero_age.conf"
if run_test_case "All-Zero Age Whole Target" 0 "all_zero_age.log" \
     --config "$TEST_ENV_DIR/all_zero_age.conf" --force \
   && [[ ! -e "$zero_age_target" ]]; then
  echo -e "${GREEN}PASS: an all-zero minimum age retained whole-target semantics.${NC}"
else
  echo -e "${RED}FAIL: an all-zero minimum age no longer selected the whole target.${NC}"
  cat "$TEST_ENV_DIR/all_zero_age.log"
  exit 1
fi

setup_mock_env
huge_age_target="$MOCK_HOME/.cache/huge_age"
mkdir -p "$huge_age_target"
echo recent > "$huge_age_target/recent.txt"
printf 'safe|Huge Age|%s|Overflow guard|999999999999999999999999999999999999||\n' \
  "$huge_age_target" > "$TEST_ENV_DIR/huge_age.conf"
huge_age_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/huge_age.conf" --force < /dev/null \
  > "$TEST_ENV_DIR/huge_age.log" 2>&1 || huge_age_ec=$?
if [[ "$huge_age_ec" -eq 0 ]] \
   && [[ -f "$huge_age_target/recent.txt" ]] \
   && ! grep -Eq "value too great for base|invalid arithmetic" "$TEST_ENV_DIR/huge_age.log"; then
  echo -e "${GREEN}PASS: an oversized nonzero age did not overflow into whole-target cleanup (exit $huge_age_ec).${NC}"
else
  echo -e "${RED}FAIL: an oversized age failed (exit $huge_age_ec), triggered arithmetic fallback, or removed the target.${NC}"
  cat "$TEST_ENV_DIR/huge_age.log"
  exit 1
fi

# 6. Test Case: Trash Mode (Quarantine)
setup_mock_env
if run_test_case "Trash Quarantine Mode" 0 "trash_clean.log" --config "$TEST_ENV_DIR/test_cleaner.conf" --trash --force; then
  # Verify files are moved to quarantine folder inside mock HOME
  # Target NPM Cache should be quarantined under 0_NPM_Cache
  quarantine_base="$MOCK_HOME/.cache/linux-cleaner/quarantine"
  if [[ -d "$quarantine_base" ]]; then
    # Find quarantined file
    quarantined_npm_file=$(find "$quarantine_base" -path "*/0_NPM_Cache/cache1.txt")
    if [[ -f "$quarantined_npm_file" ]]; then
      echo -e "${GREEN}PASS: NPM Cache file successfully quarantined to '$quarantined_npm_file' with sanitized index prefix.${NC}"
    else
      echo -e "${RED}FAIL: NPM Cache file not found in quarantine.${NC}"
      find "$quarantine_base"
      exit 1
    fi
  else
    echo -e "${RED}FAIL: Quarantine folder not created.${NC}"
    exit 1
  fi
  
  # Verify that original path NPM Cache is removed from mock HOME
  if [[ ! -d "$MOCK_HOME/.npm/_cacache" ]]; then
    echo -e "${GREEN}PASS: Original cache folder removed from mock HOME.${NC}"
  else
    echo -e "${RED}FAIL: Original cache folder still exists in mock HOME.${NC}"
    exit 1
  fi
else
  exit 1
fi

# The row prefix would put both display names over a 255-byte component limit.
setup_mock_env
printf -v long_ascii_name 'a%.0s' {1..255}
printf -v long_utf8_name 'é%.0s' {1..128}
long_full="$MOCK_HOME/.cache/$long_ascii_name"
long_aged="$MOCK_HOME/.cache/long-name-aged"
mkdir -p "$long_aged"
printf 'whole payload\n' > "$long_full"
printf 'aged payload\n' > "$long_aged/old"
touch -d '10 days ago' "$long_aged/old"
cat > "$TEST_ENV_DIR/long_names.conf" <<EOF
safe|$long_ascii_name|$long_full|Whole file|0||
safe|$long_utf8_name|$long_aged|Aged directory|7||
EOF
if ! run_test_case "Quarantine Long Target Names" 0 "long_names_trash.log" \
     --config "$TEST_ENV_DIR/long_names.conf" --trash --force \
   || [[ -e "$long_full" || -e "$long_aged/old" ]] \
   || ! run_test_case "List Quarantined Long Target Names" 0 "long_names_list.log" --list-sessions \
   || ! grep -qF "full  $long_full" "$TEST_ENV_DIR/long_names_list.log" \
   || ! grep -qF "aged  $long_aged" "$TEST_ENV_DIR/long_names_list.log" \
   || grep -Eq 'Corrupted:|Unrecorded entries:' "$TEST_ENV_DIR/long_names_list.log" \
   || ! run_test_case "Restore Long Target Names" 0 "long_names_restore.log" --restore latest \
   || ! grep -qx 'whole payload' "$long_full" || ! grep -qx 'aged payload' "$long_aged/old"; then
  echo -e "${RED}FAIL: quarantine, listing or restore failed for long target names.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: long ASCII and multibyte target names round-trip through quarantine.${NC}"

# A symlinked quarantine base hides sessions from find, which does not descend
# its start point. Trash must move nothing; readers must not claim the base is empty.
setup_mock_env
symlink_q_real="$TEST_ENV_DIR/quarantine_elsewhere"
mkdir -p "$symlink_q_real/2026-01-01_00-00-00" "$MOCK_HOME/.cache/linux-cleaner"
echo hidden > "$symlink_q_real/2026-01-01_00-00-00/payload"
ln -s "$symlink_q_real" "$MOCK_HOME/.cache/linux-cleaner/quarantine"
symlink_q_base="$MOCK_HOME/.cache/linux-cleaner/quarantine"
symlink_q_msg="Error: Refusing symlinked quarantine directory '$symlink_q_base'."
symlink_q_npm="$MOCK_HOME/.npm/_cacache/cache1.txt"
symlink_q_before=$(find "$symlink_q_real" -printf '%p\n' | sort)
if ! run_test_case "Trash Refuses Symlinked Quarantine Directory" 1 "trash_symlink_q.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --trash --force \
   || ! grep -qF "$symlink_q_msg" "$TEST_ENV_DIR/trash_symlink_q.log" \
   || [[ ! -f "$symlink_q_npm" ]] \
   || [[ ! -L "$symlink_q_base" ]] \
   || [[ "$(find "$symlink_q_real" -printf '%p\n' | sort)" != "$symlink_q_before" ]]; then
  echo -e "${RED}FAIL: symlinked quarantine was not refused or trash wrote through the link.${NC}"
  cat "$TEST_ENV_DIR/trash_symlink_q.log" 2>/dev/null || true
  exit 1
fi
if ! run_test_case "List Sessions Refuses Symlinked Quarantine Directory" 1 "list_symlink_q.log" \
     --list-sessions \
   || ! grep -qF "$symlink_q_msg" "$TEST_ENV_DIR/list_symlink_q.log" \
   || grep -q "No quarantine sessions found" "$TEST_ENV_DIR/list_symlink_q.log" \
   || [[ "$(find "$symlink_q_real" -printf '%p\n' | sort)" != "$symlink_q_before" ]]; then
  echo -e "${RED}FAIL: --list-sessions did not refuse a symlinked quarantine directory.${NC}"
  cat "$TEST_ENV_DIR/list_symlink_q.log" 2>/dev/null || true
  exit 1
fi
if ! run_test_case "Restore Refuses Symlinked Quarantine Directory" 1 "restore_symlink_q.log" \
     --restore latest \
   || ! grep -qF "$symlink_q_msg" "$TEST_ENV_DIR/restore_symlink_q.log" \
   || grep -q "No quarantined sessions found" "$TEST_ENV_DIR/restore_symlink_q.log" \
   || [[ ! -f "$symlink_q_real/2026-01-01_00-00-00/payload" ]]; then
  echo -e "${RED}FAIL: --restore did not refuse a symlinked quarantine directory.${NC}"
  cat "$TEST_ENV_DIR/restore_symlink_q.log" 2>/dev/null || true
  exit 1
fi
if ! run_test_case "Purge Sessions Refuses Symlinked Quarantine Directory" 1 "purge_symlink_q.log" \
     --purge-sessions all --force \
   || ! grep -qF "$symlink_q_msg" "$TEST_ENV_DIR/purge_symlink_q.log" \
   || grep -q "No quarantine sessions found" "$TEST_ENV_DIR/purge_symlink_q.log" \
   || [[ ! -f "$symlink_q_real/2026-01-01_00-00-00/payload" ]]; then
  echo -e "${RED}FAIL: --purge-sessions did not refuse a symlinked quarantine directory.${NC}"
  cat "$TEST_ENV_DIR/purge_symlink_q.log" 2>/dev/null || true
  exit 1
fi
if ! run_test_case "Doctor Symlinked Quarantine Warning" 0 "doctor_symlink_q.log" \
     --doctor --config "$TEST_ENV_DIR/test_cleaner.conf" \
   || ! grep -qxF "WARN: quarantine: symlinked quarantine directory refused ($symlink_q_base)" "$TEST_ENV_DIR/doctor_symlink_q.log" \
   || grep -q "^INFO: quarantine:" "$TEST_ENV_DIR/doctor_symlink_q.log"; then
  echo -e "${RED}FAIL: --doctor did not warn about a symlinked quarantine directory.${NC}"
  cat "$TEST_ENV_DIR/doctor_symlink_q.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: a symlinked quarantine directory is refused by trash, list, restore and purge, and --doctor warns.${NC}"

# A regular file at the quarantine base must be refused across every reader,
# retention selector, and mutator instead of reporting zero sessions.
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/linux-cleaner"
non_dir_q_base="$MOCK_HOME/.cache/linux-cleaner/quarantine"
printf 'not-a-dir\n' > "$non_dir_q_base"
non_dir_q_msg="Error: Quarantine path '$non_dir_q_base' exists and is not a directory."
if ! run_test_case "List Sessions Refuses Non-Directory Quarantine Base" 1 "list_nondir_q.log" \
     --list-sessions \
   || ! grep -qF "$non_dir_q_msg" "$TEST_ENV_DIR/list_nondir_q.log" \
   || grep -q "No quarantine sessions found" "$TEST_ENV_DIR/list_nondir_q.log" \
   || ! run_test_case "List Sessions JSON Refuses Non-Directory Quarantine Base" 1 "list_nondir_q_json.log" \
     --list-sessions --json \
   || ! grep -qF "$non_dir_q_msg" "$TEST_ENV_DIR/list_nondir_q_json.log" \
   || grep -q '"sessions"' "$TEST_ENV_DIR/list_nondir_q_json.log" \
   || ! run_test_case "Purge Older-Than Refuses Non-Directory Quarantine Base" 1 "purge_old_nondir_q.log" \
     --purge-sessions older-than:30 --force \
   || ! grep -qF "$non_dir_q_msg" "$TEST_ENV_DIR/purge_old_nondir_q.log" \
   || ! run_test_case "Purge Older-Than JSON Preview Refuses Non-Directory Quarantine Base" 1 "purge_old_nondir_q_json.log" \
     --purge-sessions older-than:30 --dry-run --json \
   || ! grep -qF "$non_dir_q_msg" "$TEST_ENV_DIR/purge_old_nondir_q_json.log" \
   || grep -q '"selector"' "$TEST_ENV_DIR/purge_old_nondir_q_json.log" \
   || ! run_test_case "Purge Max-Size Refuses Non-Directory Quarantine Base" 1 "purge_size_nondir_q.log" \
     --purge-sessions max-size:1G --force \
   || ! grep -qF "$non_dir_q_msg" "$TEST_ENV_DIR/purge_size_nondir_q.log" \
   || ! run_test_case "Purge Keep-Latest Refuses Non-Directory Quarantine Base" 1 "purge_latest_nondir_q.log" \
     --purge-sessions keep-latest:1 --force \
   || ! grep -qF "$non_dir_q_msg" "$TEST_ENV_DIR/purge_latest_nondir_q.log" \
   || ! run_test_case "Trash Clean Refuses Non-Directory Quarantine Base" 1 "trash_nondir_q.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --clean --trash --force \
   || ! grep -qF "$non_dir_q_msg" "$TEST_ENV_DIR/trash_nondir_q.log" \
   || grep -qF "mkdir:" "$TEST_ENV_DIR/trash_nondir_q.log" \
   || [[ ! -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]] \
   || ! run_test_case "Inline Retention Refuses Non-Directory Quarantine Base" 1 "inline_nondir_q.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --clean --force --trash-keep-days 30 \
   || ! grep -qF "$non_dir_q_msg" "$TEST_ENV_DIR/inline_nondir_q.log" \
   || ! grep -q '^Retention failed: true$' "$XDG_STATE_HOME/linux-cleaner/last-report.txt" \
   || ! run_test_case "Restore Refuses Non-Directory Quarantine Base" 1 "restore_nondir_q.log" \
     --restore latest \
   || ! grep -qF "$non_dir_q_msg" "$TEST_ENV_DIR/restore_nondir_q.log" \
   || ! run_test_case "Hold Refuses Non-Directory Quarantine Base" 1 "hold_nondir_q.log" \
     --hold-session latest \
   || ! grep -qF "$non_dir_q_msg" "$TEST_ENV_DIR/hold_nondir_q.log" \
   || [[ ! -f "$non_dir_q_base" || "$(cat "$non_dir_q_base")" != "not-a-dir" ]]; then
  echo -e "${RED}FAIL: non-directory quarantine base was not refused consistently.${NC}"
  cat "$TEST_ENV_DIR/list_nondir_q.log" "$TEST_ENV_DIR/purge_old_nondir_q.log" "$TEST_ENV_DIR/trash_nondir_q.log" "$TEST_ENV_DIR/inline_nondir_q.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: a regular file at the quarantine base is refused by list, purge, trash, inline retention, restore, and hold.${NC}"

# 6b. Test Case: same-second trash runs allocate distinct, chronologically sortable sessions
setup_mock_env
cat << 'EOF' > "$TEST_ENV_DIR/bin/date"
#!/usr/bin/env bash
TZ='EST5EDT,M3.2.0,M11.1.0' exec /usr/bin/date -d "${MOCK_SESSION_UTC:-2026-09-05 16:00 UTC}" "$@"
EOF
chmod +x "$TEST_ENV_DIR/bin/date"
cat << EOF > "$TEST_ENV_DIR/session_collision.conf"
safe|Collision Cache|\$HOME/.cache/session_collision|Fixed-date collision target|0||
EOF
mkdir -p "$MOCK_HOME/.cache/session_collision"
echo first > "$MOCK_HOME/.cache/session_collision/payload"
if ! run_test_case "Quarantine Session Collision First Run" 0 "session_collision_first.log" \
     --config "$TEST_ENV_DIR/session_collision.conf" --trash --force; then
  exit 1
fi

collision_base="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-09-05_12-00-00"
for collision_n in {1..10}; do
  printf -v collision_suffix '%06d' "$collision_n"
  mkdir -p "${collision_base}_${collision_suffix}"
  echo sentinel > "${collision_base}_${collision_suffix}/sentinel"
done

mkdir -p "$MOCK_HOME/.cache/session_collision"
echo second > "$MOCK_HOME/.cache/session_collision/payload"
if ! run_test_case "Quarantine Session Collision Second Run" 0 "session_collision_second.log" \
     --config "$TEST_ENV_DIR/session_collision.conf" --trash --force; then
  exit 1
fi

collision_latest="${collision_base}_000011"
collision_session_count=$(find "$(dirname "$collision_base")" -mindepth 1 -maxdepth 1 -type d | wc -l)
if [[ "$collision_session_count" -ne 12 ]] \
   || ! grep -qx first "$collision_base/0_Collision_Cache/payload" \
   || ! grep -qx second "$collision_latest/0_Collision_Cache/payload"; then
  echo -e "${RED}FAIL: same-second trash runs reused a session or produced the wrong payload layout.${NC}"
  find "$(dirname "$collision_base")" -mindepth 1 -printf '%P %y\n' | sort
  exit 1
fi

if run_test_case "Restore Latest Collision-Suffixed Session" 0 "session_collision_restore.log" --restore latest \
   && grep -qx second "$MOCK_HOME/.cache/session_collision/payload" \
   && [[ -f "$collision_base/0_Collision_Cache/payload" ]] \
   && [[ ! -d "$collision_latest" ]]; then
  echo -e "${GREEN}PASS: same-second trash runs use distinct padded sessions and latest restores the newest.${NC}"
else
  echo -e "${RED}FAIL: padded collision sessions did not preserve latest restore ordering.${NC}"
  cat "$TEST_ENV_DIR/session_collision_restore.log"
  exit 1
fi

# The 01:10 session after the fall-back was created after the first 01:50.
MOCK_SESSION_UTC='2026-11-01 05:50 UTC' run_test_case "Quarantine Before Clock Rollback" 0 "rollback_first.log" \
  --config "$TEST_ENV_DIR/session_collision.conf" --trash --force
sleep 1  # Separate the creation times even on a filesystem with whole-second timestamps.
mkdir -p "$MOCK_HOME/.cache/session_collision"
echo after-rollback > "$MOCK_HOME/.cache/session_collision/payload"
MOCK_SESSION_UTC='2026-11-01 06:10 UTC' run_test_case "Quarantine After Clock Rollback" 0 "rollback_last.log" \
  --config "$TEST_ENV_DIR/session_collision.conf" --trash --force
rollback_first_dir="${collision_base%/*}/2026-11-01_01-50-00"
if [[ "$(stat -c %W -- "$rollback_first_dir")" != 0 ]]; then
  touch -m -d tomorrow "$rollback_first_dir"  # Later edits do not change creation time.
fi
if ! run_test_case "Restore Latest After Clock Rollback" 0 "rollback_restore.log" --restore latest \
   || ! grep -qx after-rollback "$MOCK_HOME/.cache/session_collision/payload" \
   || ! grep -qx second "$rollback_first_dir/0_Collision_Cache/payload"; then
  echo -e "${RED}FAIL: latest restored the wrong payload after the local clock moved back.${NC}"
  cat "$TEST_ENV_DIR/rollback_restore.log"
  exit 1
fi

# 7. Test Case: Unknown Risk Levels error handling
setup_mock_env
# A. CLI option risk level typo
if run_test_case "CLI Unknown Risk Level" 1 "cli_bad_risk.log" --config "$TEST_ENV_DIR/test_cleaner.conf" --risk typo_risk; then
  if grep -q "Error: Unknown risk level 'typo_risk'" "$TEST_ENV_DIR/cli_bad_risk.log"; then
    echo -e "${GREEN}PASS: Script correctly errored and exited on unknown CLI risk level.${NC}"
  else
    echo -e "${RED}FAIL: Script errored but error message was unexpected.${NC}"
    cat "$TEST_ENV_DIR/cli_bad_risk.log"
    exit 1
  fi
else
  echo -e "${RED}FAIL: Script did not exit with expected code 1 on unknown CLI risk level.${NC}"
  exit 1
fi

# B. Configuration risk level typo
cat << EOF > "$TEST_ENV_DIR/bad_config.conf"
typo_risk|Bad target|\$HOME/.cache/yarn|Mock bad config target|0|
EOF
if run_test_case "Config Unknown Risk Level" 1 "config_bad_risk.log" --config "$TEST_ENV_DIR/bad_config.conf"; then
  if grep -q "Error: Unknown risk level 'typo_risk'" "$TEST_ENV_DIR/config_bad_risk.log"; then
    echo -e "${GREEN}PASS: Script correctly errored and exited on unknown risk level in config.${NC}"
  else
    echo -e "${RED}FAIL: Script errored but error message was unexpected.${NC}"
    cat "$TEST_ENV_DIR/config_bad_risk.log"
    exit 1
  fi
else
  echo -e "${RED}FAIL: Script did not exit with expected code 1 on unknown risk level in config.${NC}"
  exit 1
fi

# 8. Test Case: Danger Target confirmation guard
setup_mock_env
# A. Under --force without --yes-danger, the danger target should be skipped
if run_test_case "Danger Target Force Skip" 0 "danger_force_skip.log" --config "$TEST_ENV_DIR/test_cleaner.conf" --risk danger --force; then
  if grep -q "Danger target 'Danger Risk Target'" "$TEST_ENV_DIR/danger_force_skip.log" && \
     grep -q "Skipping Danger Risk Target" "$TEST_ENV_DIR/danger_force_skip.log"; then
    echo -e "${GREEN}PASS: Danger target was skipped under --force without --yes-danger.${NC}"
  else
    echo -e "${RED}FAIL: Danger target confirmation guard was bypassed or did not log correctly.${NC}"
    cat "$TEST_ENV_DIR/danger_force_skip.log"
    exit 1
  fi
  
  # Ensure the target directory itself was NOT deleted
  if [[ -d "$MOCK_HOME/.cache/danger_test" ]]; then
    echo -e "${GREEN}PASS: Danger target directory was preserved.${NC}"
  else
    echo -e "${RED}FAIL: Danger target directory was deleted despite lack of --yes-danger flag.${NC}"
    exit 1
  fi
else
  exit 1
fi

# B. Under --force with --yes-danger, the danger target should be deleted
setup_mock_env
if run_test_case "Danger Target Cleaned with Bypass" 0 "danger_bypass.log" --config "$TEST_ENV_DIR/test_cleaner.conf" --risk danger --force --yes-danger; then
  if grep -q "Cleaning Danger Risk Target" "$TEST_ENV_DIR/danger_bypass.log"; then
    echo -e "${GREEN}PASS: Danger target was processed successfully.${NC}"
  else
    echo -e "${RED}FAIL: Danger target clean statement not found in log.${NC}"
    cat "$TEST_ENV_DIR/danger_bypass.log"
    exit 1
  fi
  
  # Ensure the target directory itself WAS deleted
  if [[ ! -d "$MOCK_HOME/.cache/danger_test" ]]; then
    echo -e "${GREEN}PASS: Danger target directory was successfully deleted.${NC}"
  else
    echo -e "${RED}FAIL: Danger target directory was not deleted despite --yes-danger flag.${NC}"
    exit 1
  fi
else
  exit 1
fi

# 9. Test Case: Predefined Action Support
setup_mock_env
cat << EOF > "$TEST_ENV_DIR/sudo_custom_config.conf"
medium|Pacman Cache (Keep 3)|$OUTSIDE_DIR|Mock Pacman Cache|0||action:paccache_keep3
medium|Pacman Cache (Keep 2)|$OUTSIDE_DIR|Mock Pacman Cache 2|0||action:paccache_keep2
medium|Pacman Cache (Keep 1)|$OUTSIDE_DIR|Mock Pacman Cache 1|0||action:paccache_keep1
EOF

if ! run_test_case "Conflicting Predefined Actions" 1 "sudo_custom.log" \
       --config "$TEST_ENV_DIR/sudo_custom_config.conf" --clean --force --risk medium \
   || ! grep -q 'overlapping cleanup rows' "$TEST_ENV_DIR/sudo_custom.log" \
   || grep -q 'Mock paccache called' "$TEST_ENV_DIR/sudo_custom.log"; then
  echo -e "${RED}FAIL: incompatible retention actions on one cache must be refused before execution.${NC}"
  exit 1
fi
for keep in 3 2 1; do
  run_test_case "Predefined Action Keep $keep" 0 "sudo_custom.log" \
    --config "$TEST_ENV_DIR/sudo_custom_config.conf" --only-target-exact "Pacman Cache (Keep $keep)" --clean --force --risk medium
  grep -q "Mock paccache called with: -rk$keep" "$TEST_ENV_DIR/sudo_custom.log"
done
echo -e "${GREEN}PASS: each selected retention action executes with the configured keep count.${NC}"

# 10. Test Case: Exclusion Patterns Support
setup_mock_env
mkdir -p "$MOCK_HOME/.npm/_cacache/.git"
echo "git file content" > "$MOCK_HOME/.npm/_cacache/.git/git_file.txt"
echo "exclude this log" > "$MOCK_HOME/.npm/_cacache/excl1.log"
echo "keep this txt" > "$MOCK_HOME/.npm/_cacache/keep.txt"

# Run dry run with exclusions: --exclude ".git,*.log"
if run_test_case "Exclusions Dry Run" 0 "exclusions_dry_run.log" --config "$TEST_ENV_DIR/test_cleaner.conf" --exclude ".git,*.log" --dry-run; then
  echo -e "${GREEN}PASS: Exclusions dry run executed successfully.${NC}"
else
  exit 1
fi

# Run clean with exclusions: --exclude ".git,*.log"
if run_test_case "Exclusions Clean" 0 "exclusions_clean.log" --config "$TEST_ENV_DIR/test_cleaner.conf" --exclude ".git,*.log" --force; then
  if [[ ! -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]] && \
     [[ ! -f "$MOCK_HOME/.npm/_cacache/keep.txt" ]] && \
     [[ -f "$MOCK_HOME/.npm/_cacache/excl1.log" ]] && \
     [[ -f "$MOCK_HOME/.npm/_cacache/.git/git_file.txt" ]]; then
    echo -e "${GREEN}PASS: Exclusions cleaned successfully. Excluded files/folders were preserved.${NC}"
  else
    echo -e "${RED}FAIL: Exclusions cleanup failed. Excluded files were deleted or kept files were not cleaned.${NC}"
    echo "Exists cache1.txt: $([[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]] && echo "yes" || echo "no")"
    echo "Exists keep.txt: $([[ -f "$MOCK_HOME/.npm/_cacache/keep.txt" ]] && echo "yes" || echo "no")"
    echo "Exists excl1.log: $([[ -f "$MOCK_HOME/.npm/_cacache/excl1.log" ]] && echo "yes" || echo "no")"
    echo "Exists .git/git_file.txt: $([[ -f "$MOCK_HOME/.npm/_cacache/.git/git_file.txt" ]] && echo "yes" || echo "no")"
    exit 1
  fi
else
  exit 1
fi

# Permanent cleanup prunes ordinary empty directories. File-by-file quarantine
# keeps both the ordinary and excluded directories in place.
assert_excluded_empty_directory() {
  local test_name="$1" mode="$2" via_sudo="$3"
  local target="$MOCK_HOME/.cache/excluded-empty"
  local -a mode_args=()

  setup_mock_env
  mkdir -p "$target/keep-empty" "$target/drop-empty"
  echo "delete me" > "$target/delete.txt"
  cat << EOF > "$TEST_ENV_DIR/excluded_empty.conf"
safe|Excluded Empty|\$HOME/.cache/excluded-empty|empty directory exclusion|0||
EOF
  if [[ "$mode" == trash ]]; then
    mode_args+=(--trash)
  fi
  if [[ "$via_sudo" == true ]]; then
    chmod 000 "$target"
    export MOCK_SUDO_UNLOCK_PATH="$target"
  else
    unset MOCK_SUDO_UNLOCK_PATH || true
  fi

  if run_test_case "$test_name" 0 "${test_name// /_}.log" \
       --config "$TEST_ENV_DIR/excluded_empty.conf" --exclude keep-empty --force "${mode_args[@]}"; then
    unset MOCK_SUDO_UNLOCK_PATH || true
    if [[ -d "$target/keep-empty" && ! -e "$target/delete.txt" ]]; then
      if [[ "$mode" == trash && -d "$target/drop-empty" ]]; then
        echo -e "${GREEN}PASS: $test_name kept both empty directories.${NC}"
        return 0
      elif [[ "$mode" == permanent && ! -d "$target/drop-empty" ]]; then
        echo -e "${GREEN}PASS: $test_name pruned only the ordinary empty directory.${NC}"
        return 0
      fi
    fi
  fi

  unset MOCK_SUDO_UNLOCK_PATH || true
  chmod u+rwx "$target" 2>/dev/null || true
  echo -e "${RED}FAIL: $test_name left unexpected source entries after $mode cleanup.${NC}"
  return 1
}

assert_excluded_empty_directory "Excluded Empty Permanent Plain" permanent false || exit 1
assert_excluded_empty_directory "Excluded Empty Trash Plain" trash false || exit 1
assert_excluded_empty_directory "Excluded Empty Permanent Sudo" permanent true || exit 1
assert_excluded_empty_directory "Excluded Empty Trash Sudo" trash true || exit 1

# 11. Test Case: Quarantine and Restoration Support
setup_mock_env
if run_test_case "Quarantine for Restore" 0 "quarantine_restore_setup.log" --config "$TEST_ENV_DIR/test_cleaner.conf" --trash --force; then
  quarantine_base="$MOCK_HOME/.cache/linux-cleaner/quarantine"
  if [[ -d "$quarantine_base" ]]; then
    latest_session=$(find "$quarantine_base" -mindepth 1 -maxdepth 1 -type d | sort | tail -n 1)
    if [[ -n "$latest_session" && -f "$latest_session/quarantine.meta" ]]; then
      echo -e "${GREEN}PASS: Quarantine session created with metadata file.${NC}"
    else
      echo -e "${RED}FAIL: Quarantine metadata file not found.${NC}"
      exit 1
    fi
  else
    echo -e "${RED}FAIL: Quarantine directory not created.${NC}"
    exit 1
  fi
else
  exit 1
fi

if [[ -f "$MOCK_HOME/.cache/aurman/pkg1.tar.zst" ]]; then
  echo -e "${RED}FAIL: Aurman Cache file was not removed from original location.${NC}"
  exit 1
fi

if run_test_case "Restore Latest Session" 0 "restore_latest.log" --restore latest; then
  if [[ -f "$MOCK_HOME/.cache/aurman/pkg1.tar.zst" ]]; then
    echo -e "${GREEN}PASS: File successfully restored from quarantine.${NC}"
  else
    echo -e "${RED}FAIL: Restored file not found at original location.${NC}"
    exit 1
  fi
  
  if [[ -d "$latest_session" ]]; then
    echo -e "${RED}FAIL: Quarantine session directory was not removed after restore.${NC}"
    exit 1
  else
    echo -e "${GREEN}PASS: Quarantine session directory cleaned up after restore.${NC}"
  fi
else
  exit 1
fi

# A slash after the space keeps it inside the config path expression.
echo -e "\n${BOLD}Test Case: Exact Restore Destination With Trailing Space${NC}"
setup_mock_env
python3 - "$CLEANER_SH" "$MOCK_HOME" "$TEST_ENV_DIR" <<'SPACED_RESTORE_PY'
import json, os, pathlib, subprocess, sys

cleaner, home, root = sys.argv[1], pathlib.Path(sys.argv[2]), pathlib.Path(sys.argv[3])
config = root / "spaced.conf"
env = dict(os.environ, HOME=str(home), PATH=str(root / "bin") + ":" + os.environ["PATH"])

def run(*args, expected=0):
    result = subprocess.run([cleaner, "--config", str(config), *args], env=env,
                            stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=20)
    assert result.returncode == expected, (args, result)
    return result.stdout

for kind, age in (("full", 0), ("aged", 1)):
    sibling, original = home / kind, home / (kind + " ")
    sibling.mkdir()
    (sibling / "data").write_text("keep sibling")
    original.mkdir()
    payload = original / "data"
    payload.write_text("restore me")
    os.utime(payload, (946684800, 946684800))
    config.write_text(f"safe|Spaced|$HOME/{kind} /|trailing space|{age}||\n")
    run("--trash", "--force")
    meta, = (home / ".cache/linux-cleaner/quarantine").glob("*/quarantine.meta")
    record_type, rel, path, *_ = meta.read_bytes().split(b"|")
    assert (record_type, path) == (kind.encode(), os.fsencode(original))
    staged = meta.parent / os.fsdecode(rel)
    assert not payload.exists() and (staged / "data").read_text() == "restore me"
    assert f"      {kind}  {original}\n" in run("--list-sessions")
    if kind == "full":
        # A missing payload cannot be marked already restored just because the sibling exists.
        staged.rename(root / "held-payload")
    session, = json.loads(run("--list-sessions", "--json"))["sessions"]
    assert session["targets"] == [{"type": kind, "path": str(original)}], session
    assert session["problem_record_count"] == (1 if kind == "full" else 0), session
    if kind == "full":
        (root / "held-payload").rename(staged)
    run("--restore", "latest", "--dry-run", "--only-exact", str(sibling), expected=1)
    assert f"would restore  {original}\n" in run("--restore", "latest", "--dry-run", "--only", kind + " ")
    run("--restore", "latest", "--only-exact", str(original), "--backup-conflicts", "--log", str(home / "restore.log"))
    assert f"path='{original}' outcome=success" in (home / "restore.log").read_text()
    assert payload.read_text() == "restore me" and (sibling / "data").read_text() == "keep sibling"
    assert not meta.parent.exists() and not list(home.glob(kind + ".pre-restore-*"))
SPACED_RESTORE_PY
echo -e "${GREEN}PASS: full and aged records preserve the trailing space and restore beside the untouched sibling.${NC}"

# 11b. Test Case: Purge quarantine sessions to reclaim space
setup_mock_env

# Missing quarantine base must exit 1 before any selector work.
rm -rf "$MOCK_HOME/.cache/linux-cleaner/quarantine"
if run_test_case "Purge Missing Base" 1 "purge_missing_base.log" --purge-sessions latest --force; then
  if grep -q "No quarantine directory exists" "$TEST_ENV_DIR/purge_missing_base.log"; then
    echo -e "${GREEN}PASS: Purging with no quarantine base exits non-zero.${NC}"
  else
    echo -e "${RED}FAIL: Purge Missing Base exited 1 without the expected message.${NC}"
    cat "$TEST_ENV_DIR/purge_missing_base.log"
    exit 1
  fi
else
  exit 1
fi

if run_test_case "Quarantine for Purge" 0 "quarantine_purge_setup.log" --config "$TEST_ENV_DIR/test_cleaner.conf" --trash --force; then
  quarantine_base="$MOCK_HOME/.cache/linux-cleaner/quarantine"
  if [[ ! -d "$quarantine_base" ]] || [[ -z "$(find "$quarantine_base" -mindepth 1 -maxdepth 1 -type d)" ]]; then
    echo -e "${RED}FAIL: Quarantine session not created for purge test.${NC}"
    exit 1
  fi
else
  exit 1
fi

# Purging a non-existent named session must fail (base exists, session does not).
if run_test_case "Purge Missing Session" 1 "purge_missing.log" --purge-sessions 19700101-000000 --force; then
  echo -e "${GREEN}PASS: Purging a missing session exits non-zero.${NC}"
else
  exit 1
fi

# Path-escaping SESSION names must be rejected before any restore/purge work.
for bad_session in '../x' '.' '..'; do
  if run_test_case "Restore Invalid Session ${bad_session}" 1 "restore_invalid_${bad_session//\//_}.log" --restore "$bad_session"; then
    if grep -q "Invalid session name" "$TEST_ENV_DIR/restore_invalid_${bad_session//\//_}.log"; then
      echo -e "${GREEN}PASS: --restore '${bad_session}' rejected as Invalid session name.${NC}"
    else
      echo -e "${RED}FAIL: --restore '${bad_session}' exited 1 without Invalid session name.${NC}"
      cat "$TEST_ENV_DIR/restore_invalid_${bad_session//\//_}.log"
      exit 1
    fi
  else
    exit 1
  fi
  if run_test_case "Purge Invalid Session ${bad_session}" 1 "purge_invalid_${bad_session//\//_}.log" --purge-sessions "$bad_session" --force; then
    if grep -q "Invalid session name" "$TEST_ENV_DIR/purge_invalid_${bad_session//\//_}.log"; then
      echo -e "${GREEN}PASS: --purge-sessions '${bad_session}' rejected as Invalid session name.${NC}"
    else
      echo -e "${RED}FAIL: --purge-sessions '${bad_session}' exited 1 without Invalid session name.${NC}"
      cat "$TEST_ENV_DIR/purge_invalid_${bad_session//\//_}.log"
      exit 1
    fi
  else
    exit 1
  fi
done

# --force skips the confirmation prompt (stdin is /dev/null in the harness).
if run_test_case "Purge All Sessions" 0 "purge_all.log" --purge-sessions all --force; then
  if [[ -d "$quarantine_base" ]]; then
    echo -e "${RED}FAIL: Quarantine base still exists after purging all sessions.${NC}"
    find "$quarantine_base"
    exit 1
  else
    echo -e "${GREEN}PASS: All quarantine sessions purged and empty base removed.${NC}"
  fi
else
  exit 1
fi

# 11c. Test Case: Purge selectivity (latest) and confirmation abort
setup_mock_env
purge_qb="$MOCK_HOME/.cache/linux-cleaner/quarantine"
mkdir -p "$purge_qb/20200101-000000" "$purge_qb/20991231-235959"

# Decline at the confirmation prompt (stdin is /dev/null -> empty reply -> abort)
# must keep every session.
if run_test_case "Purge Declined Keeps Sessions" 0 "purge_decline.log" --purge-sessions all; then
  if [[ -d "$purge_qb/20200101-000000" && -d "$purge_qb/20991231-235959" ]]; then
    echo -e "${GREEN}PASS: declined purge kept all sessions.${NC}"
  else
    echo -e "${RED}FAIL: declined purge deleted sessions.${NC}"
    exit 1
  fi
else
  exit 1
fi

# --purge-sessions latest removes only the newest session, keeping older ones.
if run_test_case "Purge Latest Selectivity" 0 "purge_latest.log" --purge-sessions latest --force; then
  if [[ -d "$purge_qb/20200101-000000" && ! -d "$purge_qb/20991231-235959" ]]; then
    echo -e "${GREEN}PASS: purge latest removed only the newest session.${NC}"
  else
    echo -e "${RED}FAIL: purge latest did not select the newest session correctly.${NC}"
    exit 1
  fi
else
  exit 1
fi

# 12. Test Case: Ownership Metadata and Preservation
setup_mock_env
current_uid=$(id -u)
current_gid=$(id -g)

if run_test_case "Quarantine for Ownership Test" 0 "quarantine_ownership.log" --config "$TEST_ENV_DIR/test_cleaner.conf" --trash --force; then
  quarantine_base="$MOCK_HOME/.cache/linux-cleaner/quarantine"
  latest_session=$(find "$quarantine_base" -mindepth 1 -maxdepth 1 -type d | sort | tail -n 1)
  meta_file="$latest_session/quarantine.meta"
  
  if [[ -f "$meta_file" ]]; then
    meta_line=$(head -n 1 "$meta_file")
    echo "Inspecting metadata line: $meta_line"
    
    if [[ "$meta_line" == *"$current_uid|$current_gid" ]]; then
      echo -e "${GREEN}PASS: Original ownership UID ($current_uid) and GID ($current_gid) correctly recorded in quarantine.meta.${NC}"
    else
      echo -e "${RED}FAIL: Incorrect ownership metadata in quarantine.meta: '$meta_line'. Expected suffix: '|$current_uid|$current_gid'${NC}"
      exit 1
    fi
  else
    echo -e "${RED}FAIL: quarantine.meta not found for ownership test.${NC}"
    exit 1
  fi
else
  exit 1
fi

# Stub chown command to log arguments
cat << 'EOF' > "$TEST_ENV_DIR/bin/chown"
#!/usr/bin/env bash
echo "chown called with: $@" >> "$TEST_ENV_DIR/chown_calls.log"
exit 0
EOF
chmod +x "$TEST_ENV_DIR/bin/chown"
rm -f "$TEST_ENV_DIR/chown_calls.log"

# Modify quarantine.meta to use a dummy owner UID/GID to verify chown gets called with these values
sed -i "s/|$current_uid|$current_gid$/|9999|8888/" "$meta_file"

if run_test_case "Restore with Ownership Preservation" 0 "restore_ownership.log" --restore latest; then
  if [[ -f "$TEST_ENV_DIR/chown_calls.log" ]]; then
    chown_log=$(cat "$TEST_ENV_DIR/chown_calls.log")
    echo "Chown calls log:"
    cat "$TEST_ENV_DIR/chown_calls.log"
    if grep -q "9999:8888" "$TEST_ENV_DIR/chown_calls.log"; then
      echo -e "${GREEN}PASS: chown command was executed with the preserved UID:GID (9999:8888).${NC}"
    else
      echo -e "${RED}FAIL: chown was not called with preserved UID:GID. Log content: $chown_log${NC}"
      echo "--- restore_ownership.log Content ---"
      cat "$TEST_ENV_DIR/restore_ownership.log"
      exit 1
    fi
  else
    echo -e "${RED}FAIL: Mock chown was not called during restore.${NC}"
    echo "--- restore_ownership.log Content ---"
    cat "$TEST_ENV_DIR/restore_ownership.log"
    exit 1
  fi
else
  exit 1
fi

# 13. Test Case: Partial Restoration Failure Safety
setup_mock_env
if run_test_case "Quarantine for Failure Safety Test" 0 "quarantine_failure.log" --config "$TEST_ENV_DIR/test_cleaner.conf" --trash --force; then
  quarantine_base="$MOCK_HOME/.cache/linux-cleaner/quarantine"
  latest_session=$(find "$quarantine_base" -mindepth 1 -maxdepth 1 -type d | sort | tail -n 1)
  meta_file="$latest_session/quarantine.meta"
  
  # Inject a nonexistent target into metadata to cause restore failure
  echo "full|nonexistent_target|/nonexistent/original/path|false|0|0" >> "$meta_file"
  
  # Remove mock chown stub for clean restore run
  rm -f "$TEST_ENV_DIR/bin/chown"
  
  if run_test_case "Restore with Partial Failure" 1 "restore_failure.log" --restore latest; then
    if [[ -d "$latest_session" ]]; then
      echo -e "${GREEN}PASS: Quarantine session directory was preserved after a partial restore failure.${NC}"
    else
      echo -e "${RED}FAIL: Quarantine session directory was deleted despite restore failure!${NC}"
      exit 1
    fi
    
    if [[ -f "$MOCK_HOME/.cache/aurman/pkg1.tar.zst" ]]; then
      echo -e "${GREEN}PASS: Successfully processed items were restored despite overall failure.${NC}"
    else
      echo -e "${RED}FAIL: Successfully restored files are missing.${NC}"
      exit 1
    fi
  else
    exit 1
  fi
else
  exit 1
fi

# 14. Test Case: Restore Conflict Check
setup_mock_env
if run_test_case "Quarantine for Conflict Test" 0 "quarantine_conflict.log" --config "$TEST_ENV_DIR/test_cleaner.conf" --trash --force; then
  quarantine_base="$MOCK_HOME/.cache/linux-cleaner/quarantine"
  latest_session=$(find "$quarantine_base" -mindepth 1 -maxdepth 1 -type d | sort | tail -n 1)
  
  # Re-create original directory/file to trigger a conflict
  mkdir -p "$MOCK_HOME/.npm/_cacache"
  echo "conflicting file" > "$MOCK_HOME/.npm/_cacache/cache1.txt"
  
  if run_test_case "Restore with Conflict" 1 "restore_conflict.log" --restore latest; then
    if grep -q "Conflict detected" "$TEST_ENV_DIR/restore_conflict.log"; then
      echo -e "${GREEN}PASS: Restore conflict was detected and logged.${NC}"
    else
      echo -e "${RED}FAIL: Conflict error message not found in log.${NC}"
      cat "$TEST_ENV_DIR/restore_conflict.log"
      exit 1
    fi
    
    if [[ -d "$latest_session" ]]; then
      echo -e "${GREEN}PASS: Quarantine session directory was preserved after conflict check failure.${NC}"
    else
      echo -e "${RED}FAIL: Quarantine session directory was deleted despite conflict!${NC}"
      exit 1
    fi
  else
    exit 1
  fi

  conflict_meta="$latest_session/quarantine.meta"
  if [[ "$(grep -c '^[^#[:space:]]' "$conflict_meta")" -eq 1 ]] \
     && grep -qF "|$MOCK_HOME/.npm/_cacache|" "$conflict_meta"; then
    echo -e "${GREEN}PASS: partial restore metadata retained only the conflicted target.${NC}"
  else
    echo -e "${RED}FAIL: partial restore metadata retained stale records for targets already restored.${NC}"
    cat "$conflict_meta"
    exit 1
  fi

  rm -rf "$MOCK_HOME/.npm/_cacache"
  if run_test_case "Restore Retry After Conflict" 0 "restore_conflict_retry.log" --restore latest; then
    if [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" && ! -d "$latest_session" ]]; then
      echo -e "${GREEN}PASS: restore retry succeeded after the destination conflict was cleared.${NC}"
    else
      echo -e "${RED}FAIL: restore retry did not restore the remaining target or retire the session.${NC}"
      cat "$TEST_ENV_DIR/restore_conflict_retry.log"
      exit 1
    fi
  else
    exit 1
  fi
else
  exit 1
fi

# 14b. Test Case: Restore Ancestor Symlink and Non-Directory Conflict Check
setup_mock_env
anc_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-06_00-00-00"
anc_outside="$TEST_ENV_DIR/ancestor_outside"
mkdir -p "$anc_session/0_Full" "$anc_session/1_Aged/sub" "$MOCK_HOME/.cache" "$anc_outside"
printf 'full-payload\n' > "$anc_session/0_Full/f.txt"
printf 'aged-payload\n' > "$anc_session/1_Aged/sub/a.txt"
printf 'full|0_Full|%s|false||\naged|1_Aged|%s|false||\n' \
  "$MOCK_HOME/.cache/blocker_full/target" \
  "$MOCK_HOME/.cache/blocker_aged/target" > "$anc_session/quarantine.meta"
ln -s "$anc_outside" "$MOCK_HOME/.cache/blocker_full"
ln -s "$anc_outside" "$MOCK_HOME/.cache/blocker_aged"

if run_test_case "Restore Dry-Run With Symlinked Ancestor" 0 "restore_anc_sym_dry.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --restore 2026-03-06_00-00-00 --dry-run \
   && grep -qF "conflict  $MOCK_HOME/.cache/blocker_full/target" "$TEST_ENV_DIR/restore_anc_sym_dry.log" \
   && grep -qF "conflict  $MOCK_HOME/.cache/blocker_aged/target" "$TEST_ENV_DIR/restore_anc_sym_dry.log" \
   && run_test_case "Restore Dry-Run JSON With Symlinked Ancestor" 0 "restore_anc_sym_json.log" \
        --config "$TEST_ENV_DIR/test_cleaner.conf" --restore 2026-03-06_00-00-00 --dry-run --json \
   && grep -qF '"conflict":2' "$TEST_ENV_DIR/restore_anc_sym_json.log" \
   && run_test_case "Restore Refuses Symlinked Ancestor" 1 "restore_anc_sym_real.log" \
        --config "$TEST_ENV_DIR/test_cleaner.conf" --restore 2026-03-06_00-00-00 --backup-conflicts --force \
   && grep -qF "Conflict detected" "$TEST_ENV_DIR/restore_anc_sym_real.log" \
   && [[ -z "$(ls -A "$anc_outside")" ]] \
   && [[ -f "$anc_session/0_Full/f.txt" && -f "$anc_session/1_Aged/sub/a.txt" ]] \
   && [[ "$(grep -c '^[^#[:space:]]' "$anc_session/quarantine.meta")" -eq 2 ]]; then
  echo -e "${GREEN}PASS: Restore refused symlinked ancestors for full and aged records without writing through the symlink.${NC}"
else
  echo -e "${RED}FAIL: Restore did not refuse symlinked ancestors for full and aged records.${NC}"
  cat "$TEST_ENV_DIR/restore_anc_sym_dry.log" "$TEST_ENV_DIR/restore_anc_sym_json.log" "$TEST_ENV_DIR/restore_anc_sym_real.log" 2>/dev/null || true
  exit 1
fi

rm -f "$MOCK_HOME/.cache/blocker_full" "$MOCK_HOME/.cache/blocker_aged"
printf 'file-blocker\n' > "$MOCK_HOME/.cache/blocker_full"
printf 'file-blocker\n' > "$MOCK_HOME/.cache/blocker_aged"

if run_test_case "Restore Dry-Run With Regular-File Ancestor" 0 "restore_anc_file_dry.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --restore 2026-03-06_00-00-00 --dry-run \
   && grep -qF "conflict  $MOCK_HOME/.cache/blocker_full/target" "$TEST_ENV_DIR/restore_anc_file_dry.log" \
   && grep -qF "conflict  $MOCK_HOME/.cache/blocker_aged/target" "$TEST_ENV_DIR/restore_anc_file_dry.log" \
   && run_test_case "Restore Refuses Regular-File Ancestor" 1 "restore_anc_file_real.log" \
        --config "$TEST_ENV_DIR/test_cleaner.conf" --restore 2026-03-06_00-00-00 --backup-conflicts --force \
   && grep -qF "Conflict detected" "$TEST_ENV_DIR/restore_anc_file_real.log" \
   && [[ -f "$MOCK_HOME/.cache/blocker_full" && ! -d "$MOCK_HOME/.cache/blocker_full" ]] \
   && [[ -f "$MOCK_HOME/.cache/blocker_aged" && ! -d "$MOCK_HOME/.cache/blocker_aged" ]] \
   && [[ -f "$anc_session/0_Full/f.txt" && -f "$anc_session/1_Aged/sub/a.txt" ]] \
   && [[ "$(grep -c '^[^#[:space:]]' "$anc_session/quarantine.meta")" -eq 2 ]]; then
  echo -e "${GREEN}PASS: Restore refused regular-file ancestors for full and aged records in preview and live restore.${NC}"
else
  echo -e "${RED}FAIL: Restore did not refuse regular-file ancestors for full and aged records.${NC}"
  cat "$TEST_ENV_DIR/restore_anc_file_dry.log" "$TEST_ENV_DIR/restore_anc_file_real.log" 2>/dev/null || true
  exit 1
fi

# A payload-less full record reached through a symlinked ancestor is not "already restored".
setup_mock_env
anc_gone_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-07_00-00-00"
anc_gone_outside="$TEST_ENV_DIR/ancestor_gone_outside"
mkdir -p "$anc_gone_session" "$anc_gone_outside/target" "$MOCK_HOME/.cache"
printf 'full|0_Gone|%s|false||\n' "$MOCK_HOME/.cache/gone_link/target" > "$anc_gone_session/quarantine.meta"
ln -s "$anc_gone_outside" "$MOCK_HOME/.cache/gone_link"
if run_test_case "Restore Dry-Run Missing Payload Behind Symlinked Ancestor" 0 "restore_anc_gone_dry.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --restore 2026-03-07_00-00-00 --dry-run \
   && grep -qF "conflict  $MOCK_HOME/.cache/gone_link/target" "$TEST_ENV_DIR/restore_anc_gone_dry.log" \
   && run_test_case "Restore Missing Payload Behind Symlinked Ancestor" 1 "restore_anc_gone_real.log" \
        --config "$TEST_ENV_DIR/test_cleaner.conf" --restore 2026-03-07_00-00-00 --force \
   && grep -qF "Conflict detected" "$TEST_ENV_DIR/restore_anc_gone_real.log" \
   && ! grep -qF "already restored" "$TEST_ENV_DIR/restore_anc_gone_real.log" \
   && [[ "$(grep -c '^full|0_Gone|' "$anc_gone_session/quarantine.meta")" -eq 1 ]]; then
  echo -e "${GREEN}PASS: A payload-less record behind a symlinked ancestor is reported as a conflict and kept.${NC}"
else
  echo -e "${RED}FAIL: A payload-less record behind a symlinked ancestor was treated as already restored.${NC}"
  cat "$TEST_ENV_DIR/restore_anc_gone_dry.log" "$TEST_ENV_DIR/restore_anc_gone_real.log" 2>/dev/null || true
  exit 1
fi

# A payload-less full record whose destination is itself a symlink is not "already restored".
setup_mock_env
link_gone_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-08_00-00-00"
mkdir -p "$link_gone_session" "$MOCK_HOME/.cache"
printf 'full|0_Gone|%s|false||\n' "$MOCK_HOME/.cache/gone_dest" > "$link_gone_session/quarantine.meta"
ln -s "$TEST_ENV_DIR/missing_symlink_target" "$MOCK_HOME/.cache/gone_dest"
if run_test_case "Restore Dry-Run Missing Payload Symlinked Destination" 0 "restore_link_dest_dry.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --restore 2026-03-08_00-00-00 --dry-run \
   && grep -qF "conflict  $MOCK_HOME/.cache/gone_dest" "$TEST_ENV_DIR/restore_link_dest_dry.log" \
   && run_test_case "Restore Dry-Run JSON Missing Payload Symlinked Destination" 0 "restore_link_dest_json.log" \
        --config "$TEST_ENV_DIR/test_cleaner.conf" --restore 2026-03-08_00-00-00 --dry-run --json \
   && grep -qF '"conflict":1' "$TEST_ENV_DIR/restore_link_dest_json.log" \
   && run_test_case "Restore Missing Payload Symlinked Destination" 1 "restore_link_dest_real.log" \
        --config "$TEST_ENV_DIR/test_cleaner.conf" --restore 2026-03-08_00-00-00 --force \
   && grep -qF "Conflict detected" "$TEST_ENV_DIR/restore_link_dest_real.log" \
   && ! grep -qF "already restored" "$TEST_ENV_DIR/restore_link_dest_real.log" \
   && [[ -L "$MOCK_HOME/.cache/gone_dest" && ! -e "$MOCK_HOME/.cache/gone_dest" ]] \
   && [[ "$(grep -c '^full|0_Gone|' "$link_gone_session/quarantine.meta")" -eq 1 ]]; then
  echo -e "${GREEN}PASS: A payload-less record whose destination is a dangling symlink is a conflict and is kept.${NC}"
else
  echo -e "${RED}FAIL: A payload-less record whose destination is a dangling symlink was treated as already restored.${NC}"
  cat "$TEST_ENV_DIR/restore_link_dest_dry.log" "$TEST_ENV_DIR/restore_link_dest_json.log" "$TEST_ENV_DIR/restore_link_dest_real.log" 2>/dev/null || true
  exit 1
fi

link_gone_dir="$TEST_ENV_DIR/symlink_dest_dir"
mkdir -p "$link_gone_dir"
rm -f "$MOCK_HOME/.cache/gone_dest"
ln -s "$link_gone_dir" "$MOCK_HOME/.cache/gone_dest"
if run_test_case "Restore Dry-Run Missing Payload Symlink To Directory" 0 "restore_link_dir_dry.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --restore 2026-03-08_00-00-00 --dry-run \
   && grep -qF "conflict  $MOCK_HOME/.cache/gone_dest" "$TEST_ENV_DIR/restore_link_dir_dry.log" \
   && run_test_case "Restore Dry-Run JSON Missing Payload Symlink To Directory" 0 "restore_link_dir_json.log" \
        --config "$TEST_ENV_DIR/test_cleaner.conf" --restore 2026-03-08_00-00-00 --dry-run --json \
   && grep -qF '"conflict":1' "$TEST_ENV_DIR/restore_link_dir_json.log" \
   && run_test_case "Restore Missing Payload Symlink To Directory" 1 "restore_link_dir_real.log" \
        --config "$TEST_ENV_DIR/test_cleaner.conf" --restore 2026-03-08_00-00-00 --force \
   && grep -qF "Conflict detected" "$TEST_ENV_DIR/restore_link_dir_real.log" \
   && ! grep -qF "already restored" "$TEST_ENV_DIR/restore_link_dir_real.log" \
   && [[ -L "$MOCK_HOME/.cache/gone_dest" ]] \
   && [[ -z "$(ls -A "$link_gone_dir")" ]] \
   && [[ "$(grep -c '^full|0_Gone|' "$link_gone_session/quarantine.meta")" -eq 1 ]]; then
  echo -e "${GREEN}PASS: A payload-less record whose destination is a symlink to a directory is a conflict and is kept.${NC}"
else
  echo -e "${RED}FAIL: A payload-less record whose destination is a symlink to a directory was treated as already restored.${NC}"
  cat "$TEST_ENV_DIR/restore_link_dir_dry.log" "$TEST_ENV_DIR/restore_link_dir_json.log" "$TEST_ENV_DIR/restore_link_dir_real.log" 2>/dev/null || true
  exit 1
fi

# A payload-less full record below a regular-file ancestor is not present, so preview
# reports it missing. That still must not be treated as already restored.
setup_mock_env
file_anc_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-08_00-00-00"
mkdir -p "$file_anc_session" "$MOCK_HOME/.cache"
printf 'full|0_Gone|%s|false||\n' "$MOCK_HOME/.cache/file_blocker/target" > "$file_anc_session/quarantine.meta"
printf 'blocker\n' > "$MOCK_HOME/.cache/file_blocker"
if run_test_case "Restore Dry-Run Missing Payload Below Regular-File Ancestor" 0 "restore_file_anc_gone_dry.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --restore 2026-03-08_00-00-00 --dry-run \
   && grep -qF "missing  $MOCK_HOME/.cache/file_blocker/target" "$TEST_ENV_DIR/restore_file_anc_gone_dry.log" \
   && ! grep -qF "already restored" "$TEST_ENV_DIR/restore_file_anc_gone_dry.log" \
   && ! grep -qF "conflict  $MOCK_HOME/.cache/file_blocker/target" "$TEST_ENV_DIR/restore_file_anc_gone_dry.log" \
   && [[ -f "$MOCK_HOME/.cache/file_blocker" && ! -L "$MOCK_HOME/.cache/file_blocker" ]]; then
  echo -e "${GREEN}PASS: A payload-less record below a regular-file ancestor is missing in preview, not already restored.${NC}"
else
  echo -e "${RED}FAIL: A payload-less record below a regular-file ancestor was not reported as missing.${NC}"
  cat "$TEST_ENV_DIR/restore_file_anc_gone_dry.log" 2>/dev/null || true
  exit 1
fi

# JSON count for a payload-less record reached through a symlinked ancestor.
setup_mock_env
anc_json_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-08_00-00-00"
anc_json_outside="$TEST_ENV_DIR/ancestor_json_outside"
mkdir -p "$anc_json_session" "$anc_json_outside/target" "$MOCK_HOME/.cache"
printf 'full|0_Gone|%s|false||\n' "$MOCK_HOME/.cache/gone_link/target" > "$anc_json_session/quarantine.meta"
ln -s "$anc_json_outside" "$MOCK_HOME/.cache/gone_link"
if run_test_case "Restore Dry-Run JSON Missing Payload Behind Symlinked Ancestor" 0 "restore_anc_gone_json.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --restore 2026-03-08_00-00-00 --dry-run --json \
   && grep -qF '"conflict":1' "$TEST_ENV_DIR/restore_anc_gone_json.log" \
   && ! grep -qF '"already_restored":1' "$TEST_ENV_DIR/restore_anc_gone_json.log"; then
  echo -e "${GREEN}PASS: A payload-less record behind a symlinked ancestor counts as one JSON conflict.${NC}"
else
  echo -e "${RED}FAIL: A payload-less record behind a symlinked ancestor did not count as one JSON conflict.${NC}"
  cat "$TEST_ENV_DIR/restore_anc_gone_json.log" 2>/dev/null || true
  exit 1
fi

# 15. Test Case: Invalid/Empty Exclusion Patterns
setup_mock_env
if run_test_case "Invalid Exclusions Dry Run" 0 "exclusions_invalid.log" --debug --config "$TEST_ENV_DIR/test_cleaner.conf" --exclude ",," --dry-run; then
  if grep -q "NPM Cache" "$TEST_ENV_DIR/exclusions_invalid.log"; then
    echo -e "${GREEN}PASS: Invalid/empty exclusion patterns did not cause find to crash and dry-run completed successfully.${NC}"
  else
    echo -e "${RED}FAIL: Target not found in log, find may have failed.${NC}"
    cat "$TEST_ENV_DIR/exclusions_invalid.log"
    exit 1
  fi
else
  exit 1
fi

# 15b. Test Case: Value-taking options refuse an option name as their value
setup_mock_env
if run_test_case "Refuse Option Value (--force -e --dry-run)" 1 "opt_val_exclude.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --force -e --dry-run \
   && grep -qF "Error: -e requires a value, got option '--dry-run'." "$TEST_ENV_DIR/opt_val_exclude.log" \
   && [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
  echo -e "${GREEN}PASS: --force -e --dry-run exited 1 with the expected message and left the target intact.${NC}"
else
  echo -e "${RED}FAIL: --force -e --dry-run did not exit 1 with the expected message or deleted the target.${NC}"
  cat "$TEST_ENV_DIR/opt_val_exclude.log" 2>/dev/null || true
  exit 1
fi

setup_mock_env
if run_test_case "Refuse Option Value (--force --exclude-target --dry-run)" 1 "opt_val_exclude_target.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --force --exclude-target --dry-run \
   && grep -qF "Error: --exclude-target requires a value, got option '--dry-run'." "$TEST_ENV_DIR/opt_val_exclude_target.log" \
   && [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
  echo -e "${GREEN}PASS: --force --exclude-target --dry-run exited 1 with the expected message and left the target intact.${NC}"
else
  echo -e "${RED}FAIL: --force --exclude-target --dry-run did not exit 1 with the expected message or deleted the target.${NC}"
  cat "$TEST_ENV_DIR/opt_val_exclude_target.log" 2>/dev/null || true
  exit 1
fi

setup_mock_env
printf 'dash-glob-keep\n' > "$MOCK_HOME/.npm/_cacache/-xfile.txt"
if run_test_case "Accept Dash-Leading Glob Value (-e '-x*')" 0 "opt_val_dash_glob.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --force -e '-x*' \
   && [[ ! -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]] \
   && [[ -f "$MOCK_HOME/.npm/_cacache/-xfile.txt" ]]; then
  echo -e "${GREEN}PASS: -e '-x*' is accepted and preserves matching dash-leading files.${NC}"
else
  echo -e "${RED}FAIL: -e '-x*' was rejected or did not exclude matching files.${NC}"
  cat "$TEST_ENV_DIR/opt_val_dash_glob.log" 2>/dev/null || true
  exit 1
fi

setup_mock_env
if run_test_case "Refuse Dry-Run Short Flag Value (--force -e -d)" 1 "opt_val_exclude_short.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --force -e -d \
   && grep -qF "Error: -e requires a value, got option '-d'." "$TEST_ENV_DIR/opt_val_exclude_short.log" \
   && [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
  echo -e "${GREEN}PASS: --force -e -d exited 1 with the expected message and left the target intact.${NC}"
else
  echo -e "${RED}FAIL: --force -e -d was not refused with the expected message or deleted the target.${NC}"
  cat "$TEST_ENV_DIR/opt_val_exclude_short.log" 2>/dev/null || true
  exit 1
fi

setup_mock_env
if run_test_case "Refuse Option Value (--force --only-path --dry-run)" 1 "opt_val_only_path.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --force --only-path --dry-run \
   && grep -qF "Error: --only-path requires a value, got option '--dry-run'." "$TEST_ENV_DIR/opt_val_only_path.log" \
   && [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
  echo -e "${GREEN}PASS: --force --only-path --dry-run exited 1 with the expected message and left the target intact.${NC}"
else
  echo -e "${RED}FAIL: --force --only-path --dry-run did not exit 1 with the expected message or deleted the target.${NC}"
  cat "$TEST_ENV_DIR/opt_val_only_path.log" 2>/dev/null || true
  exit 1
fi

setup_mock_env
if run_test_case "Refuse Dry-Run Short Flag Value (--force --only-path -d)" 1 "opt_val_only_path_short.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --force --only-path -d \
   && grep -qF "Error: --only-path requires a value, got option '-d'." "$TEST_ENV_DIR/opt_val_only_path_short.log" \
   && [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
  echo -e "${GREEN}PASS: --force --only-path -d exited 1 with the expected message and left the target intact.${NC}"
else
  echo -e "${RED}FAIL: --force --only-path -d was not refused with the expected message or deleted the target.${NC}"
  cat "$TEST_ENV_DIR/opt_val_only_path_short.log" 2>/dev/null || true
  exit 1
fi

setup_mock_env
if run_test_case "Refuse Option Value (--force --lock-wait --dry-run)" 1 "opt_val_lock_wait.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --force --lock-wait --dry-run \
   && grep -qF "Error: --lock-wait requires a value, got option '--dry-run'." "$TEST_ENV_DIR/opt_val_lock_wait.log" \
   && [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
  echo -e "${GREEN}PASS: --force --lock-wait --dry-run exited 1 with the expected message and left the target intact.${NC}"
else
  echo -e "${RED}FAIL: --force --lock-wait --dry-run did not exit 1 with the expected message or deleted the target.${NC}"
  cat "$TEST_ENV_DIR/opt_val_lock_wait.log" 2>/dev/null || true
  exit 1
fi

setup_mock_env
if run_test_case "Refuse Dry-Run Short Flag Value (--force --lock-wait -d)" 1 "opt_val_lock_wait_short.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --force --lock-wait -d \
   && grep -qF "Error: --lock-wait requires a value, got option '-d'." "$TEST_ENV_DIR/opt_val_lock_wait_short.log" \
   && [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
  echo -e "${GREEN}PASS: --force --lock-wait -d exited 1 with the expected message and left the target intact.${NC}"
else
  echo -e "${RED}FAIL: --force --lock-wait -d was not refused with the expected message or deleted the target.${NC}"
  cat "$TEST_ENV_DIR/opt_val_lock_wait_short.log" 2>/dev/null || true
  exit 1
fi

setup_mock_env
if run_test_case "Refuse Option Value (--force --min-reclaim --dry-run)" 1 "opt_val_min_reclaim.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --force --min-reclaim --dry-run \
   && grep -qF "Error: --min-reclaim requires a value, got option '--dry-run'." "$TEST_ENV_DIR/opt_val_min_reclaim.log" \
   && [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
  echo -e "${GREEN}PASS: --force --min-reclaim --dry-run exited 1 with the expected message and left the target intact.${NC}"
else
  echo -e "${RED}FAIL: --force --min-reclaim --dry-run did not exit 1 with the expected message or deleted the target.${NC}"
  cat "$TEST_ENV_DIR/opt_val_min_reclaim.log" 2>/dev/null || true
  exit 1
fi

setup_mock_env
if run_test_case "Refuse Dry-Run Short Flag Value (--force --min-reclaim -d)" 1 "opt_val_min_reclaim_short.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --force --min-reclaim -d \
   && grep -qF "Error: --min-reclaim requires a value, got option '-d'." "$TEST_ENV_DIR/opt_val_min_reclaim_short.log" \
   && [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
  echo -e "${GREEN}PASS: --force --min-reclaim -d exited 1 with the expected message and left the target intact.${NC}"
else
  echo -e "${RED}FAIL: --force --min-reclaim -d was not refused with the expected message or deleted the target.${NC}"
  cat "$TEST_ENV_DIR/opt_val_min_reclaim_short.log" 2>/dev/null || true
  exit 1
fi

setup_mock_env
if run_test_case "Refuse Option Value (--force --max-reclaim --dry-run)" 1 "opt_val_max_reclaim.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --force --max-reclaim --dry-run \
   && grep -qF "Error: --max-reclaim requires a value, got option '--dry-run'." "$TEST_ENV_DIR/opt_val_max_reclaim.log" \
   && [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
  echo -e "${GREEN}PASS: --force --max-reclaim --dry-run exited 1 with the expected message and left the target intact.${NC}"
else
  echo -e "${RED}FAIL: --force --max-reclaim --dry-run did not exit 1 with the expected message or deleted the target.${NC}"
  cat "$TEST_ENV_DIR/opt_val_max_reclaim.log" 2>/dev/null || true
  exit 1
fi

setup_mock_env
if run_test_case "Refuse Dry-Run Short Flag Value (--force --max-reclaim -d)" 1 "opt_val_max_reclaim_short.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --force --max-reclaim -d \
   && grep -qF "Error: --max-reclaim requires a value, got option '-d'." "$TEST_ENV_DIR/opt_val_max_reclaim_short.log" \
   && [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
  echo -e "${GREEN}PASS: --force --max-reclaim -d exited 1 with the expected message and left the target intact.${NC}"
else
  echo -e "${RED}FAIL: --force --max-reclaim -d was not refused with the expected message or deleted the target.${NC}"
  cat "$TEST_ENV_DIR/opt_val_max_reclaim_short.log" 2>/dev/null || true
  exit 1
fi

setup_mock_env
if run_test_case "Refuse Option Value (--force --min-free --dry-run)" 1 "opt_val_min_free.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --force --min-free --dry-run \
   && grep -qF "Error: --min-free requires a value, got option '--dry-run'." "$TEST_ENV_DIR/opt_val_min_free.log" \
   && [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
  echo -e "${GREEN}PASS: --force --min-free --dry-run exited 1 with the expected message and left the target intact.${NC}"
else
  echo -e "${RED}FAIL: --force --min-free --dry-run did not exit 1 with the expected message or deleted the target.${NC}"
  cat "$TEST_ENV_DIR/opt_val_min_free.log" 2>/dev/null || true
  exit 1
fi

setup_mock_env
if run_test_case "Refuse Dry-Run Short Flag Value (--force --min-free -d)" 1 "opt_val_min_free_short.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --force --min-free -d \
   && grep -qF "Error: --min-free requires a value, got option '-d'." "$TEST_ENV_DIR/opt_val_min_free_short.log" \
   && [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
  echo -e "${GREEN}PASS: --force --min-free -d exited 1 with the expected message and left the target intact.${NC}"
else
  echo -e "${RED}FAIL: --force --min-free -d was not refused with the expected message or deleted the target.${NC}"
  cat "$TEST_ENV_DIR/opt_val_min_free_short.log" 2>/dev/null || true
  exit 1
fi

setup_mock_env
if run_test_case "Refuse Option Value (--force --min-age --dry-run)" 1 "opt_val_min_age.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --force --min-age --dry-run \
   && grep -qF "Error: --min-age requires a value, got option '--dry-run'." "$TEST_ENV_DIR/opt_val_min_age.log" \
   && [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
  echo -e "${GREEN}PASS: --force --min-age --dry-run exited 1 with the expected message and left the target intact.${NC}"
else
  echo -e "${RED}FAIL: --force --min-age --dry-run did not exit 1 with the expected message or deleted the target.${NC}"
  cat "$TEST_ENV_DIR/opt_val_min_age.log" 2>/dev/null || true
  exit 1
fi

setup_mock_env
if run_test_case "Refuse Dry-Run Short Flag Value (--force --min-age -d)" 1 "opt_val_min_age_short.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --force --min-age -d \
   && grep -qF "Error: --min-age requires a value, got option '-d'." "$TEST_ENV_DIR/opt_val_min_age_short.log" \
   && [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
  echo -e "${GREEN}PASS: --force --min-age -d exited 1 with the expected message and left the target intact.${NC}"
else
  echo -e "${RED}FAIL: --force --min-age -d was not refused with the expected message or deleted the target.${NC}"
  cat "$TEST_ENV_DIR/opt_val_min_age_short.log" 2>/dev/null || true
  exit 1
fi

setup_mock_env
if run_test_case "Refuse Option Value (--force --action-timeout --dry-run)" 1 "opt_val_action_timeout.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --force --action-timeout --dry-run \
   && grep -qF "Error: --action-timeout requires a value, got option '--dry-run'." "$TEST_ENV_DIR/opt_val_action_timeout.log" \
   && [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
  echo -e "${GREEN}PASS: --force --action-timeout --dry-run exited 1 with the expected message and left the target intact.${NC}"
else
  echo -e "${RED}FAIL: --force --action-timeout --dry-run did not exit 1 with the expected message or deleted the target.${NC}"
  cat "$TEST_ENV_DIR/opt_val_action_timeout.log" 2>/dev/null || true
  exit 1
fi

setup_mock_env
if run_test_case "Refuse Dry-Run Short Flag Value (--force --action-timeout -d)" 1 "opt_val_action_timeout_short.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --force --action-timeout -d \
   && grep -qF "Error: --action-timeout requires a value, got option '-d'." "$TEST_ENV_DIR/opt_val_action_timeout_short.log" \
   && [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
  echo -e "${GREEN}PASS: --force --action-timeout -d exited 1 with the expected message and left the target intact.${NC}"
else
  echo -e "${RED}FAIL: --force --action-timeout -d was not refused with the expected message or deleted the target.${NC}"
  cat "$TEST_ENV_DIR/opt_val_action_timeout_short.log" 2>/dev/null || true
  exit 1
fi

setup_mock_env
if run_test_case "Refuse Option Value (--force --trash-keep-days --dry-run)" 1 "opt_val_trash_keep_days.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --force --trash-keep-days --dry-run \
   && grep -qF "Error: --trash-keep-days requires a value, got option '--dry-run'." "$TEST_ENV_DIR/opt_val_trash_keep_days.log" \
   && [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
  echo -e "${GREEN}PASS: --force --trash-keep-days --dry-run exited 1 with the expected message and left the target intact.${NC}"
else
  echo -e "${RED}FAIL: --force --trash-keep-days --dry-run did not exit 1 with the expected message or deleted the target.${NC}"
  cat "$TEST_ENV_DIR/opt_val_trash_keep_days.log" 2>/dev/null || true
  exit 1
fi

setup_mock_env
if run_test_case "Refuse Dry-Run Short Flag Value (--force --trash-keep-days -d)" 1 "opt_val_trash_keep_days_short.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --force --trash-keep-days -d \
   && grep -qF "Error: --trash-keep-days requires a value, got option '-d'." "$TEST_ENV_DIR/opt_val_trash_keep_days_short.log" \
   && [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
  echo -e "${GREEN}PASS: --force --trash-keep-days -d exited 1 with the expected message and left the target intact.${NC}"
else
  echo -e "${RED}FAIL: --force --trash-keep-days -d was not refused with the expected message or deleted the target.${NC}"
  cat "$TEST_ENV_DIR/opt_val_trash_keep_days_short.log" 2>/dev/null || true
  exit 1
fi

# 16. Test Case: Canonicalization ..-traversal escape is FOUND at the canonical outside path
setup_mock_env
dotdot_canon="$(realpath -m "$MOCK_HOME/../dotdot_escape_probe")"
mkdir -p "$dotdot_canon"
echo probe > "$dotdot_canon/probe.txt"
cat << EOF > "$TEST_ENV_DIR/dotdot_escape.conf"
safe|Dotdot Escape Probe|\$HOME/../dotdot_escape_probe|Path climbing above HOME via ..|0||
EOF
if run_test_case "Canonicalization Dotdot Escape" 0 "dotdot_escape.log" --debug --config "$TEST_ENV_DIR/dotdot_escape.conf" --dry-run; then
  if grep -q "FOUND.*Dotdot Escape Probe.*(outside HOME)" "$TEST_ENV_DIR/dotdot_escape.log" \
     && grep -qF "$dotdot_canon" "$TEST_ENV_DIR/dotdot_escape.log" \
     && ! grep -qF "$MOCK_HOME/../dotdot_escape_probe" "$TEST_ENV_DIR/dotdot_escape.log"; then
    echo -e "${GREEN}PASS: '..'-traversal path was FOUND under its canonical outside path.${NC}"
  else
    echo -e "${RED}FAIL: '..'-traversal escape was not FOUND at the canonical path.${NC}"
    cat "$TEST_ENV_DIR/dotdot_escape.log"
    exit 1
  fi
else
  exit 1
fi

# 17. Test Case: Symlinked-parent escape resolves to the canonical outside path and is FOUND
setup_mock_env
mkdir -p "$OUTSIDE_DIR/sub"
echo kept > "$OUTSIDE_DIR/sub/kept.txt"
ln -s "$OUTSIDE_DIR" "$MOCK_HOME/escape_link"
symlink_canon="$(realpath "$OUTSIDE_DIR/sub")"
cat << EOF > "$TEST_ENV_DIR/symlink_parent.conf"
safe|Symlinked Parent Escape|\$HOME/escape_link/sub|Target under a symlinked parent that escapes HOME|0||
EOF
if run_test_case "Symlinked Parent Escape" 0 "symlink_parent.log" --debug --config "$TEST_ENV_DIR/symlink_parent.conf" --dry-run; then
  if grep -q "FOUND.*Symlinked Parent Escape.*(outside HOME)" "$TEST_ENV_DIR/symlink_parent.log" \
     && grep -qF "$symlink_canon" "$TEST_ENV_DIR/symlink_parent.log" \
     && ! grep -qF "$MOCK_HOME/escape_link/sub" "$TEST_ENV_DIR/symlink_parent.log" \
     && [[ -f "$OUTSIDE_DIR/sub/kept.txt" ]]; then
    echo -e "${GREEN}PASS: Symlinked parent was FOUND at its canonical outside path; real outside dir untouched.${NC}"
  else
    echo -e "${RED}FAIL: Symlinked-parent escape was not FOUND at the canonical path.${NC}"
    cat "$TEST_ENV_DIR/symlink_parent.log"
    exit 1
  fi
else
  exit 1
fi

# A resolved '|' must never enter deletion or quarantine metadata (a resolved
# newline aborts the run instead; see the canonical-path cases).
setup_mock_env
python3 - "$CLEANER_SH" "$MOCK_HOME" "$TEST_ENV_DIR" <<'RESOLVED_DELIMITERS_PY'
import json, os, pathlib, subprocess, sys
cleaner, home, root = sys.argv[1], pathlib.Path(sys.argv[2]), pathlib.Path(sys.argv[3])
env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
env.update(HOME=str(home), XDG_STATE_HOME=str(root / "xdg-state"), NO_COLOR="1",
           PATH=str(root / "bin") + ":" + env["PATH"])
reason = "resolved path contains '|'"
config = root / "resolved-delimiters.conf"
config.write_text("safe|PipeTest|$HOME/link/cache|test|0||\n"
                  "safe|Ordinary|$HOME/ordinary|control|0||\n")
for delimiter in ("|",):
    physical = home / ("foo" + delimiter + "bar") / "cache"
    physical.mkdir(parents=True)
    payload = physical / "data.txt"
    payload.write_text("keep payload\n")
    link = home / "link"
    link.symlink_to(physical.parent, target_is_directory=True)
    cases = [("JSON", ["--dry-run", "--json"]), ("dry run", ["--dry-run"]),
             ("clean", ["--clean", "--force"]), ("trash", ["--clean", "--force", "--trash"])]
    if delimiter == "|":
        cases.append(("scoped JSON", ["--dry-run", "--json", "--only-path", str(home)]))
    for label, args in cases:
        ordinary = home / "ordinary"
        ordinary.mkdir(exist_ok=True)
        (ordinary / "data.txt").write_text("ordinary payload\n")
        result = subprocess.run([cleaner, "--config", str(config)] + args, env=env,
                                capture_output=True, text=True, timeout=20)
        assert result.returncode == 0, (delimiter, label, result)
        if "--json" in args:
            targets = {t["name"]: t for t in json.loads(result.stdout)["targets"]}
            assert targets["PipeTest"]["status"] == "skipped", targets
            assert targets["PipeTest"]["reason"] == reason, targets
            assert targets["PipeTest"]["bytes"] == 0, targets
            assert targets["Ordinary"]["status"] == "found", targets
        else:
            assert "[SKIP] PipeTest: skipped: " + reason in result.stdout, result
            assert "skipped=1" in result.stdout, result
        assert payload.read_text() == "keep payload\n", (delimiter, label)
        assert not (home / "foo").exists(), (delimiter, label)
        assert ordinary.exists() == ("--clean" not in args), (delimiter, label, result)
        for meta in (home / ".cache/linux-cleaner/quarantine").glob("*/quarantine.meta"):
            assert b"/foo" not in meta.read_bytes(), (delimiter, label, meta)
        print("PASS: Resolved delimiter " + repr(delimiter) + " " + label, flush=True)
    link.unlink()
RESOLVED_DELIMITERS_PY

# 18. Test Case: Protected system directory classified UNSAFE
setup_mock_env
cat << 'EOF' > "$TEST_ENV_DIR/system_dir.conf"
safe|System Usr Probe|/usr|Hardcoded blocked system directory|0||
EOF
if run_test_case "Protected System Dir UNSAFE" 0 "system_dir.log" --config "$TEST_ENV_DIR/system_dir.conf" --dry-run; then
  if grep -q "UNSAFE.*System Usr Probe.*protected system directory" "$TEST_ENV_DIR/system_dir.log" && [[ -d /usr ]]; then
    echo -e "${GREEN}PASS: Protected system directory '/usr' was classified UNSAFE and left intact.${NC}"
  else
    echo -e "${RED}FAIL: '/usr' was not classified UNSAFE (or was somehow affected).${NC}"
    cat "$TEST_ENV_DIR/system_dir.log"
    exit 1
  fi
else
  exit 1
fi

# 19. Test Case: ..-traversal that canonicalizes onto a system directory -> UNSAFE
setup_mock_env
root_from_cache=$(realpath --relative-to="$MOCK_HOME/.cache" /)
cat << EOF > "$TEST_ENV_DIR/dotdot_system.conf"
safe|Dotdot System Escape|\$HOME/.cache/$root_from_cache/etc|.. path that resolves onto /etc|0||
EOF
if run_test_case "Dotdot Onto System Dir" 0 "dotdot_system.log" --config "$TEST_ENV_DIR/dotdot_system.conf" --dry-run; then
  if grep -q "UNSAFE.*Dotdot System Escape.*protected system directory" "$TEST_ENV_DIR/dotdot_system.log" && [[ -d /etc ]]; then
    echo -e "${GREEN}PASS: '..'-traversal resolving onto /etc was classified UNSAFE; canonicalizer and block-list cooperate.${NC}"
  else
    echo -e "${RED}FAIL: '..'-onto-system-dir was not classified UNSAFE.${NC}"
    cat "$TEST_ENV_DIR/dotdot_system.log"
    exit 1
  fi
else
  exit 1
fi

# Test Case: HOME itself, including aliases, is protected even with bypass flags.
setup_mock_env
home_sentinel="$MOCK_HOME/home-sentinel.txt"
echo "must survive" > "$home_sentinel"
cat << EOF > "$TEST_ENV_DIR/home_root.conf"
safe|HOME Root|\$HOME|Mock HOME root|0||
safe|HOME Slash|\$HOME/|Mock HOME trailing slash|0||
safe|HOME Dotdot|\$HOME/.cache/..|Mock HOME dot-dot alias|0||
safe|NPM Descendant|\$HOME/.npm/_cacache|Allowed HOME descendant|0||
EOF
if run_test_case "HOME Root Protected from Bypass Flags" 0 "home_root.log" --debug --force --allow-outside-home --dry-run --config "$TEST_ENV_DIR/home_root.conf"; then
  if grep -q "UNSAFE.*HOME Root" "$TEST_ENV_DIR/home_root.log" && \
     grep -q "UNSAFE.*HOME Slash" "$TEST_ENV_DIR/home_root.log" && \
     grep -q "UNSAFE.*HOME Dotdot" "$TEST_ENV_DIR/home_root.log" && \
     grep -q "FOUND.*NPM Descendant" "$TEST_ENV_DIR/home_root.log" && \
     [[ -f "$home_sentinel" ]]; then
    echo -e "${GREEN}PASS: HOME root aliases stay protected while descendants remain allowed, even with bypass flags.${NC}"
  else
    echo -e "${RED}FAIL: HOME root protection, alias handling, or descendant allowance regressed.${NC}"
    cat "$TEST_ENV_DIR/home_root.log"
    exit 1
  fi
else
  exit 1
fi

# Test Case: Ancestor of HOME is classified UNSAFE and never deleted.
setup_mock_env
nested_parent="$TEST_ENV_DIR/home_ancestor"
nested_home="$nested_parent/svc/home"
mkdir -p "$nested_home/.cache"
echo "keep" > "$nested_home/.cache/keep.txt"
cat << 'EOF' > "$TEST_ENV_DIR/home_ancestor.conf"
safe|Parent Of Home|$HOME/..|ancestor of HOME|0||
EOF
echo -e "\n${BOLD}Test Case: Ancestor of HOME UNSAFE${NC}"
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$nested_home" "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/home_ancestor.conf" --dry-run --debug < /dev/null \
  > "$TEST_ENV_DIR/home_ancestor_dry.log" 2>&1
if grep -q "UNSAFE.*Parent Of Home" "$TEST_ENV_DIR/home_ancestor_dry.log" && \
   ! grep -q "FOUND.*Parent Of Home" "$TEST_ENV_DIR/home_ancestor_dry.log"; then
  echo -e "${GREEN}PASS: Ancestor of HOME was classified UNSAFE in dry-run.${NC}"
else
  echo -e "${RED}FAIL: Ancestor of HOME was not classified UNSAFE (or was FOUND) in dry-run.${NC}"
  cat "$TEST_ENV_DIR/home_ancestor_dry.log"
  exit 1
fi
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$nested_home" "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/home_ancestor.conf" --clean --force < /dev/null \
  > "$TEST_ENV_DIR/home_ancestor_clean.log" 2>&1
if [[ -f "$nested_home/.cache/keep.txt" ]]; then
  echo -e "${GREEN}PASS: Ancestor of HOME survived --clean --force.${NC}"
else
  echo -e "${RED}FAIL: Ancestor of HOME was deleted by --clean --force.${NC}"
  cat "$TEST_ENV_DIR/home_ancestor_clean.log"
  exit 1
fi

# 20. Test Case: --force cleans an outside-HOME target with no extra flag
setup_mock_env
if run_test_case "Actual Outside HOME Clean" 0 "outside_clean.log" --config "$TEST_ENV_DIR/test_cleaner.conf" --force; then
  if [[ ! -f "$OUTSIDE_DIR/outside.txt" ]]; then
    echo -e "${GREEN}PASS: Outside-HOME target was deleted under --force.${NC}"
  else
    echo -e "${RED}FAIL: Outside-HOME target survived a destructive --force run.${NC}"
    cat "$TEST_ENV_DIR/outside_clean.log"
    exit 1
  fi
else
  exit 1
fi

# 21. Test Case: a root-requiring target is skipped when sudo cannot authenticate
setup_mock_env
root_target="$MOCK_HOME/.cache/needs-root"
plain_target="$MOCK_HOME/.cache/plain-sibling"
mkdir -p "$root_target" "$plain_target"
echo secret > "$root_target/secret.txt"
echo plain > "$plain_target/plain.txt"
root_canon="$(realpath "$root_target")"
chmod 000 "$root_target"
printf '#!/usr/bin/env bash\nexit 1\n' > "$TEST_ENV_DIR/bin/sudo"
chmod +x "$TEST_ENV_DIR/bin/sudo"
cat > "$TEST_ENV_DIR/root_skip.conf" <<EOF
safe|Needs Root|$root_target|unreadable cache|0||
safe|Plain Sibling|$plain_target|writable cache|0||
EOF
root_log="$MOCK_HOME/root-skip.log"
if run_test_case "Root Skip Without Privileges" 0 "root_skip_run.log" \
     --config "$TEST_ENV_DIR/root_skip.conf" --clean --force --log "$root_log"; then
  chmod u+rwx "$root_target" 2>/dev/null || true
  if grep -qF "Warning: skipping 'Needs Root' ($root_canon): requires root privileges that are not available." "$TEST_ENV_DIR/root_skip_run.log" \
     && grep -qF "outcome=skipped reason=requires-root" "$root_log" \
     && grep -qF "Skipped (requires root): Needs Root" "$TEST_ENV_DIR/root_skip_run.log" \
     && grep -qF "Skipped (requires root): Needs Root" "$XDG_STATE_HOME/linux-cleaner/last-report.txt" \
     && grep -q '^Targets: found=1 .* skipped=1 ' "$XDG_STATE_HOME/linux-cleaner/last-report.txt" \
     && grep -q '^Result: cleaned=1 skipped=1 failed=0 ' "$XDG_STATE_HOME/linux-cleaner/last-report.txt" \
     && [[ ! -e "$plain_target" ]] \
     && [[ -f "$root_target/secret.txt" ]]; then
    echo -e "${GREEN}PASS: root target was skipped with a warning and log record, counted once in plan and result; the sibling was cleaned.${NC}"
  else
    echo -e "${RED}FAIL: root skip did not warn, log, list the plan skip, and clean the sibling.${NC}"
    cat "$TEST_ENV_DIR/root_skip_run.log" "$root_log" "$XDG_STATE_HOME/linux-cleaner/last-report.txt" 2>/dev/null
    exit 1
  fi
else
  chmod u+rwx "$root_target" 2>/dev/null || true
  exit 1
fi

# 21b. Test Case: an existing outside-HOME target under an unwritable parent requires root
setup_mock_env
outside_parent="$OUTSIDE_DIR/unwritable_parent"
outside_full="$outside_parent/full_target"
outside_aged="$outside_parent/aged_target"
outside_excluded="$outside_parent/excluded_target"
mkdir -p "$outside_full/sub" "$outside_aged" "$outside_excluded"
echo keep_full > "$outside_full/sub/f"
echo old_aged > "$outside_aged/old.txt"
touch -d "10 days ago" "$outside_aged/old.txt"
echo drop_exc > "$outside_excluded/drop.txt"
echo keep_exc > "$outside_excluded/keep.lock"
outside_full_canon="$(realpath "$outside_full")"
chmod 555 "$outside_parent"
printf '#!/usr/bin/env bash\nexit 1\n' > "$TEST_ENV_DIR/bin/sudo"
chmod +x "$TEST_ENV_DIR/bin/sudo"
cat > "$TEST_ENV_DIR/outside_unwritable_parent.conf" <<EOF
safe|Outside Full Unwritable Parent|$outside_full|whole outside target under unwritable parent|0||
safe|Outside Aged Unwritable Parent|$outside_aged|aged outside target under unwritable parent|5||
safe|Outside Excluded Unwritable Parent|$outside_excluded|excluded outside target under unwritable parent|0||exclude:*.lock
EOF
outside_root_log="$MOCK_HOME/outside-unwritable-parent.log"
if run_test_case "Outside HOME Unwritable Parent Skip Without Privileges" 0 "outside_unwritable_parent_run.log" \
     --config "$TEST_ENV_DIR/outside_unwritable_parent.conf" --clean --force --log "$outside_root_log"; then
  chmod 755 "$outside_parent" 2>/dev/null || true
  if grep -qF "Warning: skipping 'Outside Full Unwritable Parent' ($outside_full_canon): requires root privileges that are not available." "$TEST_ENV_DIR/outside_unwritable_parent_run.log" \
     && grep -qF "outcome=skipped reason=requires-root" "$outside_root_log" \
     && grep -qF "Skipped (requires root): Outside Full Unwritable Parent" "$TEST_ENV_DIR/outside_unwritable_parent_run.log" \
     && [[ -f "$outside_full/sub/f" ]] \
     && [[ ! -e "$outside_aged/old.txt" && -d "$outside_aged" ]] \
     && [[ ! -e "$outside_excluded/drop.txt" && -f "$outside_excluded/keep.lock" ]]; then
    echo -e "${GREEN}PASS: existing outside-HOME target under unwritable parent was skipped as requiring root with contents intact, while aged and excluded siblings cleaned file-by-file without sudo.${NC}"
  else
    echo -e "${RED}FAIL: outside-HOME target under unwritable parent was not handled as expected.${NC}"
    cat "$TEST_ENV_DIR/outside_unwritable_parent_run.log" "$outside_root_log" 2>/dev/null
    exit 1
  fi
else
  chmod 755 "$outside_parent" 2>/dev/null || true
  exit 1
fi

# 21c. Test Case: absent outside-HOME targets under searchable unwritable parents stay missing, while unsearchable parents require root
if [[ "$EUID" -ne 0 ]]; then
  setup_mock_env
  outside_ro_parent="$OUTSIDE_DIR/ro_searchable_parent"
  outside_locked_parent="$OUTSIDE_DIR/locked_unsearchable_parent"
  mkdir -p "$outside_ro_parent" "$outside_locked_parent/hidden_cache"
  printf 'hidden\n' > "$outside_locked_parent/hidden_cache/file.bin"
  chmod 555 "$outside_ro_parent"
  chmod 000 "$outside_locked_parent"
  printf '#!/usr/bin/env bash\nexit 1\n' > "$TEST_ENV_DIR/bin/sudo"
  chmod +x "$TEST_ENV_DIR/bin/sudo"
  cat > "$TEST_ENV_DIR/outside_absent_ro.conf" <<EOF
safe|Absent Direct Outside|$outside_ro_parent/absent_cache|absent outside target under searchable ro parent|0||
safe|Absent Nested Outside|$outside_ro_parent/absent_dir/cache|nested absent outside target under searchable ro parent|0||
EOF
  cat > "$TEST_ENV_DIR/outside_locked_parent.conf" <<EOF
safe|Blocked Lookup Outside|$outside_locked_parent/hidden_cache|target behind unsearchable ancestor|0||
EOF
  if ! run_test_case "Absent Outside Searchable RO Dry Run JSON Exit Code" 0 "outside_absent_ro_dry.json" \
         --config "$TEST_ENV_DIR/outside_absent_ro.conf" --dry-run --json --exit-code \
     || ! python3 - "$TEST_ENV_DIR/outside_absent_ro_dry.json" <<'PY'
import json, sys
doc = json.load(open(sys.argv[1]))
assert doc["would_skip"] == "nothing_to_clean", doc
assert [t["status"] for t in doc["targets"]] == ["missing", "missing"], doc["targets"]
assert all(t["bytes"] == 0 and t["reason"] == "" for t in doc["targets"]), doc["targets"]
PY
  then
    chmod 755 "$outside_ro_parent" "$outside_locked_parent" 2>/dev/null || true
    echo -e "${RED}FAIL: absent outside-HOME target under searchable 0555 parent was not reported missing in --dry-run --json --exit-code.${NC}"
    cat "$TEST_ENV_DIR/outside_absent_ro_dry.json" 2>/dev/null || true
    exit 1
  fi
  if ! run_test_case "Absent Outside Searchable RO Clean Force" 0 "outside_absent_ro_clean.log" \
         --config "$TEST_ENV_DIR/outside_absent_ro.conf" --clean --force \
     || grep -qi "requires root" "$TEST_ENV_DIR/outside_absent_ro_clean.log" \
     || ! grep -qF "Result: nothing to clean" "$XDG_STATE_HOME/linux-cleaner/last-report.txt"; then
    chmod 755 "$outside_ro_parent" "$outside_locked_parent" 2>/dev/null || true
    echo -e "${RED}FAIL: absent outside-HOME target under searchable 0555 parent required root during --clean --force.${NC}"
    cat "$TEST_ENV_DIR/outside_absent_ro_clean.log" "$XDG_STATE_HOME/linux-cleaner/last-report.txt" 2>/dev/null || true
    exit 1
  fi
  if ! run_test_case "Unsearchable Ancestor Dry Run JSON Exit Code" 2 "outside_locked_dry.json" \
         --config "$TEST_ENV_DIR/outside_locked_parent.conf" --dry-run --json --exit-code \
     || ! python3 - "$TEST_ENV_DIR/outside_locked_dry.json" <<'PY'
import json, sys
doc = json.load(open(sys.argv[1]))
assert [t["status"] for t in doc["targets"]] == ["root"], doc["targets"]
PY
  then
    chmod 755 "$outside_ro_parent" "$outside_locked_parent" 2>/dev/null || true
    echo -e "${RED}FAIL: target behind unsearchable 0000 parent was not reported as root in --dry-run.${NC}"
    cat "$TEST_ENV_DIR/outside_locked_dry.json" 2>/dev/null || true
    exit 1
  fi
  if ! run_test_case "Unsearchable Ancestor Clean Skip Without Privileges" 0 "outside_locked_clean.log" \
         --config "$TEST_ENV_DIR/outside_locked_parent.conf" --clean --force \
     || ! grep -qF "Skipped (requires root): Blocked Lookup Outside" "$TEST_ENV_DIR/outside_locked_clean.log"; then
    chmod 755 "$outside_ro_parent" "$outside_locked_parent" 2>/dev/null || true
    echo -e "${RED}FAIL: target behind unsearchable 0000 parent was not skipped as requiring root.${NC}"
    cat "$TEST_ENV_DIR/outside_locked_clean.log" 2>/dev/null || true
    exit 1
  fi
  chmod 755 "$outside_ro_parent" "$outside_locked_parent"
  echo -e "${GREEN}PASS: absent outside-HOME targets under searchable 0555 parents stay missing without sudo, while unsearchable 0000 parents require root.${NC}"
fi

# 22. Test Case: format_bytes GB scaling (unit_idx reaching 3)
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/gb_probe"
truncate -s 2G "$MOCK_HOME/.cache/gb_probe/big.sparse"
cat << EOF > "$TEST_ENV_DIR/gb_size.conf"
safe|GB Size Probe|\$HOME/.cache/gb_probe|Sparse 2G file to exercise GB scaling|0||
EOF
if run_test_case "format_bytes GB Scaling" 0 "gb_size.log" --debug --config "$TEST_ENV_DIR/gb_size.conf" --dry-run; then
  if grep -q "GB Size Probe (2 GB)" "$TEST_ENV_DIR/gb_size.log"; then
    echo -e "${GREEN}PASS: format_bytes rendered a GB-magnitude target as '2 GB'.${NC}"
  else
    echo -e "${RED}FAIL: GB-magnitude size was not rendered as '2 GB'.${NC}"
    cat "$TEST_ENV_DIR/gb_size.log"
    exit 1
  fi
else
  exit 1
fi

# 23. Test Case: format_bytes TB scaling and the unit_idx < 4 cap
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/tb_probe"
truncate -s 2T "$MOCK_HOME/.cache/tb_probe/big.sparse"
cat << EOF > "$TEST_ENV_DIR/tb_size.conf"
safe|TB Size Probe|\$HOME/.cache/tb_probe|Sparse 2T file to exercise TB scaling and the cap|0||
EOF
if run_test_case "format_bytes TB Scaling" 0 "tb_size.log" --debug --config "$TEST_ENV_DIR/tb_size.conf" --dry-run; then
  if grep -q "TB Size Probe (2 TB)" "$TEST_ENV_DIR/tb_size.log"; then
    echo -e "${GREEN}PASS: format_bytes scaled to '2 TB' and capped at the TB unit.${NC}"
  else
    echo -e "${RED}FAIL: TB-magnitude size was not rendered as '2 TB'.${NC}"
    cat "$TEST_ENV_DIR/tb_size.log"
    exit 1
  fi
else
  exit 1
fi

# 24. Test Case: format_bytes direct-invocation fallback (deterministic, FS-independent GB/TB)
# Extract only the format_bytes function from cleaner.sh and run it on exact byte
# inputs, so GB/TB coverage holds even where sparse-file fixtures are not viable.
fb_gb=$( { awk '/^format_bytes\(\) \{/,/^\}/' "$CLEANER_SH"; echo 'format_bytes 2147483648'; } | bash )
fb_tb=$( { awk '/^format_bytes\(\) \{/,/^\}/' "$CLEANER_SH"; echo 'format_bytes 2199023255552'; } | bash )
echo -e "\n${BOLD}Test Case: format_bytes Direct GB/TB${NC}"
if [[ "$fb_gb" == "2 GB" && "$fb_tb" == "2 TB" ]]; then
  echo -e "${GREEN}PASS: format_bytes(2147483648)='2 GB' and format_bytes(2199023255552)='2 TB' via direct invocation.${NC}"
else
  echo -e "${RED}FAIL: direct format_bytes gave GB='$fb_gb' TB='$fb_tb' (expected '2 GB' / '2 TB').${NC}"
  exit 1
fi

echo -e "\n${BOLD}Test Case: Exact Bytes From du And df${NC}"
# The sourced probe functions invoke these command stubs.
# shellcheck disable=SC2329
(
  # shellcheck source=/dev/null
  source <(awk '/^(with_sudo|move_has_room|get_fs_avail_bytes|decimal_exceeds)\(\) \{/,/^\}/' "$CLEANER_SH")
  stat() { printf '1 %s\n' "${!#}"; } # Different mount points.
  du() { printf '%s\t%s\n' "$needed" "${!#}"; }
  df() { printf '  Avail\n  %s\n' "$available"; }

  for needed in 9007199254740993 9223372036854775807; do
    available=$((needed - 1))
    if move_has_room /src false /dest false ""; then
      echo "FAIL: move allowed with $available bytes free for a $needed-byte source."
      exit 1
    fi
    available=$needed
    if ! move_has_room /src false /dest false "" || [[ "$(get_fs_avail_bytes /dest)" != "$available" ]]; then
      echo "FAIL: move or free-space probe lost precision at $available bytes."
      exit 1
    fi
  done
)
echo -e "${GREEN}PASS: large byte measurements distinguish an exact fit from a one-byte shortfall.${NC}"

# 25. Test Case: Malformed structure (field-count contract, line-numbered errors)
setup_mock_env
# A. Too few fields (4 < 5) on a known line number (row 2)
cat << EOF > "$TEST_ENV_DIR/too_few.conf"
# header comment
safe|Too Few Fields|\$HOME/.cache/aurman|Missing min_age and beyond
EOF
if run_test_case "Malformed Too Few Fields" 1 "too_few.log" --config "$TEST_ENV_DIR/too_few.conf" --dry-run; then
  if grep -q ":2: expected 5-8 fields, found 4" "$TEST_ENV_DIR/too_few.log"; then
    echo -e "${GREEN}PASS: Too-few-fields line rejected with the correct line number.${NC}"
  else
    echo -e "${RED}FAIL: Too-few-fields error/line-number not found.${NC}"
    cat "$TEST_ENV_DIR/too_few.log"
    exit 1
  fi
else
  echo -e "${RED}FAIL: Too-few-fields config did not exit non-zero.${NC}"
  exit 1
fi

# B. Too many fields (9 > 8) on a known line number (row 2)
cat << EOF > "$TEST_ENV_DIR/too_many.conf"
# header comment
safe|Too Many Fields|\$HOME/.cache/aurman|desc|0|proc||quarantine|stray
EOF
if run_test_case "Malformed Too Many Fields" 1 "too_many.log" --config "$TEST_ENV_DIR/too_many.conf" --dry-run; then
  if grep -q ":2: expected 5-8 fields, found 9" "$TEST_ENV_DIR/too_many.log"; then
    echo -e "${GREEN}PASS: Too-many-fields line rejected with the correct line number.${NC}"
  else
    echo -e "${RED}FAIL: Too-many-fields error/line-number not found.${NC}"
    cat "$TEST_ENV_DIR/too_many.log"
    exit 1
  fi
else
  echo -e "${RED}FAIL: Too-many-fields config did not exit non-zero.${NC}"
  exit 1
fi

# A NUL can hide a trailing quarantine policy, even on the final unterminated row.
setup_mock_env
nul_config="$TEST_ENV_DIR/nul.conf"
printf '%s\n' "safe|Earlier|$MOCK_HOME/.cache/aurman|Earlier target|0||" > "$nul_config"
printf 'safe|Keep|%s|Restorable target|0||\0|quarantine' "$MOCK_HOME/.cache/yarn" >> "$nul_config"
printf 'include|%s\n' "$nul_config" > "$TEST_ENV_DIR/nul_overlay.conf"
for cfg in "$nul_config" "$TEST_ENV_DIR/nul_overlay.conf"; do
  for mode in --check-config --list-targets --dry-run --force; do
    if ! run_test_case "Reject NUL in ${cfg##*/} with $mode" 1 "nul.log" --config "$cfg" "$mode" \
       || ! grep -Fxq "Error: $nul_config:2: NUL byte in configuration file" "$TEST_ENV_DIR/nul.log" \
       || [[ ! -f "$MOCK_HOME/.cache/aurman/pkg1.tar.zst" || ! -f "$MOCK_HOME/.cache/yarn/yarn-cache.json" ]]; then
      echo -e "${RED}FAIL: $mode did not reject the damaged config before acting.${NC}"
      cat "$TEST_ENV_DIR/nul.log"
      exit 1
    fi
  done
done

# 25c. TRASH_POLICY (optional field 8): 'quarantine' is the only accepted value,
# never on an action:* row, and an empty field 8 inherits --trash.
setup_mock_env
printf '%s\n' '# header' "safe|Bad Policy|\$HOME/.cache/aurman|desc|0|||never" > "$TEST_ENV_DIR/tp_bad.conf"
if run_test_case "Trash Policy Unknown Value Rejected" 1 "tp_bad.log" \
     --config "$TEST_ENV_DIR/tp_bad.conf" --check-config; then
  if grep -qF "tp_bad.conf:2: invalid TRASH_POLICY 'never' (field 8 accepts only 'quarantine' or empty)" "$TEST_ENV_DIR/tp_bad.log"; then
    echo -e "${GREEN}PASS: --check-config rejects an unknown TRASH_POLICY with file:line.${NC}"
  else
    echo -e "${RED}FAIL: unknown TRASH_POLICY error/line-number not found.${NC}"
    cat "$TEST_ENV_DIR/tp_bad.log"
    exit 1
  fi
else
  exit 1
fi
printf '# header\nmedium|Action Policy|/var/cache/pacman/pkg|desc|0||action:pacman_clean|quarantine\n' > "$TEST_ENV_DIR/tp_action.conf"
if run_test_case "Trash Policy On Action Row Rejected" 1 "tp_action.log" \
     --config "$TEST_ENV_DIR/tp_action.conf" --check-config; then
  if grep -qF "tp_action.conf:2: TRASH_POLICY 'quarantine' cannot be used with action:pacman_clean (actions bypass quarantine)" "$TEST_ENV_DIR/tp_action.log"; then
    echo -e "${GREEN}PASS: --check-config rejects TRASH_POLICY on an action:* row.${NC}"
  else
    echo -e "${RED}FAIL: action-row TRASH_POLICY error/line-number not found.${NC}"
    cat "$TEST_ENV_DIR/tp_action.log"
    exit 1
  fi
else
  exit 1
fi
printf '%s\n' "safe|Empty Policy|\$HOME/.cache/aurman|desc|0|||" \
  "safe|Quarantine Policy|\$HOME/.cache/yarn|desc|0||| quarantine " > "$TEST_ENV_DIR/tp_ok.conf"
if run_test_case "Trash Policy Valid Values Accepted" 0 "tp_ok.log" \
     --config "$TEST_ENV_DIR/tp_ok.conf" --check-config; then
  if grep -q "^OK: 2 targets in " "$TEST_ENV_DIR/tp_ok.log"; then
    echo -e "${GREEN}PASS: --check-config accepts an empty and a trimmed 'quarantine' field 8.${NC}"
  else
    echo -e "${RED}FAIL: valid TRASH_POLICY rows were not accepted.${NC}"
    cat "$TEST_ENV_DIR/tp_ok.log"
    exit 1
  fi
else
  exit 1
fi

# A mixed run without --trash: the plain row is deleted for good, the
# TRASH_POLICY=quarantine row goes to a restorable quarantine session.
setup_mock_env
mkdir -p "$MOCK_HOME/data/drop" "$MOCK_HOME/data/keep"
echo drop > "$MOCK_HOME/data/drop/drop.dat"
echo keep > "$MOCK_HOME/data/keep/keep.dat"
cat > "$TEST_ENV_DIR/tp_mixed.conf" << 'EOF'
safe|Drop|$HOME/data/drop|Regenerable cache|0||
safe|Keep|$HOME/data/keep|Hard to recreate|0|||quarantine
EOF
if ! run_test_case "Trash Policy JSON Dry Run" 0 "tp_dry.json" \
       --config "$TEST_ENV_DIR/tp_mixed.conf" --dry-run --json \
   || ! run_test_case "Trash Policy List Targets JSON" 0 "tp_list.json" \
       --config "$TEST_ENV_DIR/tp_mixed.conf" --list-targets --json \
   || ! python3 - "$TEST_ENV_DIR/tp_dry.json" "$TEST_ENV_DIR/tp_list.json" <<'PY'
import json, sys
for path in sys.argv[1:]:
    with open(path, encoding="utf-8") as f:
        targets = {t["name"]: t for t in json.load(f)["targets"]}
    assert targets["Drop"]["trash_policy"] == "inherit", (path, targets)
    assert targets["Keep"]["trash_policy"] == "quarantine", (path, targets)
PY
then
  echo -e "${RED}FAIL: dry-run or --list-targets JSON lacks the per-target trash_policy field.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: dry-run and --list-targets JSON report trash_policy quarantine/inherit.${NC}"
if ! run_test_case "Trash Policy Dry Run Note" 0 "tp_dry.log" \
       --config "$TEST_ENV_DIR/tp_mixed.conf" --dry-run \
   || ! grep -qF "Keep $MOCK_HOME/data/keep (quarantined: TRASH_POLICY)" "$TEST_ENV_DIR/tp_dry.log" \
   || grep -qF "Drop $MOCK_HOME/data/drop (quarantined: TRASH_POLICY)" "$TEST_ENV_DIR/tp_dry.log"; then
  echo -e "${RED}FAIL: dry-run plan note did not mark the TRASH_POLICY row or marked the plain row.${NC}"
  cat "$TEST_ENV_DIR/tp_dry.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: dry-run plan marks the TRASH_POLICY row with (quarantined: TRASH_POLICY).${NC}"
if ! run_test_case "Trash Policy Mixed Run Without Trash" 0 "tp_mixed.log" \
       --config "$TEST_ENV_DIR/tp_mixed.conf" --force --log "$MOCK_HOME/tp_mixed_op.log"; then
  exit 1
fi
tp_meta=$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -mindepth 2 -maxdepth 2 -name quarantine.meta -print -quit 2>/dev/null || true)
if [[ ! -e "$MOCK_HOME/data/drop/drop.dat" && ! -e "$MOCK_HOME/data/keep/keep.dat" \
      && -n "$tp_meta" ]] \
   && grep -q "|$MOCK_HOME/data/keep|" "$tp_meta" \
   && ! grep -q "/data/drop" "$tp_meta" \
   && [[ -n "$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -type f -name keep.dat -print -quit)" ]] \
   && [[ -z "$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -type f -name drop.dat -print -quit)" ]] \
   && grep -q "^Accounted bytes: quarantined=5 permanent=5$" "$TEST_ENV_DIR/tp_mixed.log" \
   && grep -q "Total space quarantined: 5 B; permanently reclaimed: 5 B" "$TEST_ENV_DIR/tp_mixed.log" \
   && grep -q "mode=quarantine .* target='Keep' .* outcome=success" "$MOCK_HOME/tp_mixed_op.log" \
   && grep -q "mode=delete .* target='Drop' .* outcome=success" "$MOCK_HOME/tp_mixed_op.log"; then
  echo -e "${GREEN}PASS: without --trash, the plain row is deleted and the quarantine row is quarantined.${NC}"
else
  echo -e "${RED}FAIL: mixed TRASH_POLICY run did not split quarantine and permanent deletion.${NC}"
  cat "$TEST_ENV_DIR/tp_mixed.log"
  exit 1
fi
if run_test_case "Trash Policy Restore Latest" 0 "tp_restore.log" --restore latest \
   && [[ "$(cat "$MOCK_HOME/data/keep/keep.dat" 2>/dev/null)" == keep && ! -e "$MOCK_HOME/data/drop/drop.dat" ]]; then
  echo -e "${GREEN}PASS: --restore latest restores the TRASH_POLICY=quarantine row.${NC}"
else
  echo -e "${RED}FAIL: --restore latest did not restore the quarantined row.${NC}"
  cat "$TEST_ENV_DIR/tp_restore.log"
  exit 1
fi

# With --trash every ordinary row is quarantined, whatever field 8 says.
mkdir -p "$MOCK_HOME/data/drop"
echo drop > "$MOCK_HOME/data/drop/drop.dat"
rm -rf "$MOCK_HOME/.cache/linux-cleaner/quarantine"
if run_test_case "Trash Policy With Trash Quarantines All" 0 "tp_trash.log" \
     --config "$TEST_ENV_DIR/tp_mixed.conf" --force --trash \
   && [[ ! -e "$MOCK_HOME/data/drop/drop.dat" && ! -e "$MOCK_HOME/data/keep/keep.dat" ]] \
   && [[ -n "$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -type f -name keep.dat -print -quit)" ]] \
   && [[ -n "$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -type f -name drop.dat -print -quit)" ]] \
   && grep -q "^Accounted bytes: quarantined=10 permanent=0$" "$TEST_ENV_DIR/tp_trash.log"; then
  echo -e "${GREEN}PASS: with --trash both the plain and the quarantine row are quarantined.${NC}"
else
  echo -e "${RED}FAIL: --trash did not quarantine every ordinary row.${NC}"
  cat "$TEST_ENV_DIR/tp_trash.log"
  exit 1
fi

# No --trash and no quarantine row: no quarantine session is created.
mkdir -p "$MOCK_HOME/data/drop"
echo drop > "$MOCK_HOME/data/drop/drop.dat"
rm -rf "$MOCK_HOME/.cache/linux-cleaner/quarantine"
printf '%s\n' "safe|Drop|\$HOME/data/drop|Regenerable cache|0|||" > "$TEST_ENV_DIR/tp_plain.conf"
if run_test_case "Trash Policy Inherit Without Trash" 0 "tp_plain.log" \
     --config "$TEST_ENV_DIR/tp_plain.conf" --force \
   && [[ ! -e "$MOCK_HOME/data/drop/drop.dat" && ! -e "$MOCK_HOME/.cache/linux-cleaner/quarantine" ]]; then
  echo -e "${GREEN}PASS: an empty field 8 deletes permanently without creating a quarantine session.${NC}"
else
  echo -e "${RED}FAIL: an inherit row without --trash created a session or kept its files.${NC}"
  cat "$TEST_ENV_DIR/tp_plain.log"
  exit 1
fi

# A filter:cxx_build row with TRASH_POLICY=quarantine on a non-build directory:
# field 7 filter takes effect and skips the directory, leaving it untouched without quarantine.
setup_mock_env
mkdir -p "$MOCK_HOME/data/not_a_build"
echo "not a build" > "$MOCK_HOME/data/not_a_build/notes.txt"
cat > "$TEST_ENV_DIR/tp_filter.conf" << 'EOF'
safe|Not Build|$HOME/data/not_a_build|Plain directory with build filter|0||filter:cxx_build|quarantine
EOF
if run_test_case "Trash Policy Filter Row Untouched" 0 "tp_filter.log" \
     --config "$TEST_ENV_DIR/tp_filter.conf" --force \
   && [[ -f "$MOCK_HOME/data/not_a_build/notes.txt" && ! -e "$MOCK_HOME/.cache/linux-cleaner/quarantine" ]]; then
  echo -e "${GREEN}PASS: filter:cxx_build with TRASH_POLICY on a non-build directory leaves it untouched without quarantine.${NC}"
else
  echo -e "${RED}FAIL: filter:cxx_build row with TRASH_POLICY modified non-build directory or created quarantine.${NC}"
  cat "$TEST_ENV_DIR/tp_filter.log" 2>/dev/null || true
  exit 1
fi

# A wildcard row with TRASH_POLICY=quarantine quarantines each matched directory without --trash.
setup_mock_env
mkdir -p "$MOCK_HOME/data/wild/sub1" "$MOCK_HOME/data/wild/sub2"
echo "w1" > "$MOCK_HOME/data/wild/sub1/w1.dat"
echo "w2" > "$MOCK_HOME/data/wild/sub2/w2.dat"
cat > "$TEST_ENV_DIR/tp_wild.conf" << 'EOF'
safe|Wild Targets|$HOME/data/wild/*|Wildcard with quarantine policy|0|||quarantine
EOF
if ! run_test_case "Trash Policy Wildcard Row Quarantined" 0 "tp_wild.log" \
       --config "$TEST_ENV_DIR/tp_wild.conf" --force --log "$MOCK_HOME/tp_wild_op.log"; then
  exit 1
fi
tp_wild_meta=$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -mindepth 2 -maxdepth 2 -name quarantine.meta -print -quit 2>/dev/null || true)
if [[ ! -e "$MOCK_HOME/data/wild/sub1/w1.dat" && ! -e "$MOCK_HOME/data/wild/sub2/w2.dat" \
      && -n "$tp_wild_meta" ]] \
   && grep -q "|$MOCK_HOME/data/wild/sub1|" "$tp_wild_meta" \
   && grep -q "|$MOCK_HOME/data/wild/sub2|" "$tp_wild_meta" \
   && [[ -n "$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -type f -name w1.dat -print -quit)" ]] \
   && [[ -n "$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -type f -name w2.dat -print -quit)" ]] \
   && grep -q "mode=quarantine .* target='Wild Targets' path='$MOCK_HOME/data/wild/sub1' outcome=success" "$MOCK_HOME/tp_wild_op.log" \
   && grep -q "mode=quarantine .* target='Wild Targets' path='$MOCK_HOME/data/wild/sub2' outcome=success" "$MOCK_HOME/tp_wild_op.log"; then
  echo -e "${GREEN}PASS: a wildcard row with TRASH_POLICY=quarantine quarantines expanded targets without --trash.${NC}"
else
  echo -e "${RED}FAIL: wildcard row with TRASH_POLICY=quarantine did not quarantine expanded targets.${NC}"
  cat "$TEST_ENV_DIR/tp_wild.log" 2>/dev/null || true
  exit 1
fi

# An aged row with TRASH_POLICY=quarantine creates an aged| metadata record without --trash.
setup_mock_env
tp_aged_empty="$MOCK_HOME/data/aged_target/empty-sibling"
mkdir -p "$tp_aged_empty"
printf 'old-payload\n' > "$MOCK_HOME/data/aged_target/old.txt"
touch -d '14 days ago' "$MOCK_HOME/data/aged_target/old.txt"
printf 'new-payload\n' > "$MOCK_HOME/data/aged_target/new.txt"
touch -d '1 day ago' "$MOCK_HOME/data/aged_target/new.txt"
cat > "$TEST_ENV_DIR/tp_aged.conf" << 'EOF'
safe|Aged Target|$HOME/data/aged_target|Target with age limit|7|||quarantine
EOF
if ! run_test_case "Trash Policy Aged Row Quarantined" 0 "tp_aged.log" \
       --config "$TEST_ENV_DIR/tp_aged.conf" --force --log "$MOCK_HOME/tp_aged_op.log"; then
  exit 1
fi
tp_aged_meta=$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -mindepth 2 -maxdepth 2 -name quarantine.meta -print -quit 2>/dev/null || true)
if [[ ! -e "$MOCK_HOME/data/aged_target/old.txt" && -f "$MOCK_HOME/data/aged_target/new.txt" \
      && -n "$tp_aged_meta" ]] \
   && grep -q "^aged|.*|$MOCK_HOME/data/aged_target|" "$tp_aged_meta" \
   && ! grep -q "^full|" "$tp_aged_meta" \
   && [[ -n "$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -type f -name old.txt -print -quit)" ]] \
   && [[ -z "$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -type f -name new.txt -print -quit)" ]] \
   && grep -q "mode=quarantine .* target='Aged Target' .* outcome=success" "$MOCK_HOME/tp_aged_op.log"; then
  echo -e "${GREEN}PASS: an aged row with TRASH_POLICY=quarantine records aged| metadata without --trash.${NC}"
else
  echo -e "${RED}FAIL: aged row with TRASH_POLICY=quarantine did not record aged| metadata or retained wrong files.${NC}"
  cat "$TEST_ENV_DIR/tp_aged.log" 2>/dev/null || true
  exit 1
fi

if [[ -d "$tp_aged_empty" ]] \
   && run_test_case "Restore Aged Payload Beside Empty Sibling" 0 "tp_aged_restore.log" --restore latest \
   && [[ -d "$tp_aged_empty" ]] && grep -qx 'old-payload' "$MOCK_HOME/data/aged_target/old.txt"; then
  echo -e "${GREEN}PASS: the empty sibling survived both quarantine and restore of the aged file.${NC}"
else
  echo -e "${RED}FAIL: the aged file did not round-trip with its empty sibling in place.${NC}"
  exit 1
fi

# A field-8 row without --trash is refused by the free-space guard when space is insufficient.
setup_mock_env
tp_space_target="$MOCK_HOME/data/space_target"
mkdir -p "$tp_space_target"
printf 'space-guard-payload\n' > "$tp_space_target/payload.bin"
cat > "$TEST_ENV_DIR/tp_space.conf" << 'EOF'
safe|Space Target|$HOME/data/space_target|Target with quarantine policy|0|||quarantine
EOF

cat > "$TEST_ENV_DIR/bin/stat" <<'MOCK_TP_STAT'
#!/usr/bin/env bash
real_stat=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v stat)
if [[ "${1:-}" == "-c" && ( "${2:-}" == "%d" || "${2:-}" == "%d %m" ) ]]; then
  case "${3:-}" in
    *space_target*)
      if [[ "${2:-}" == "%d %m" ]]; then echo "999991 /mnt/space"; else echo 999991; fi
      exit 0
      ;;
    */.cache/linux-cleaner/quarantine*)
      if [[ "${2:-}" == "%d %m" ]]; then echo "999992 /home"; else echo 999992; fi
      exit 0
      ;;
  esac
fi
exec "$real_stat" "$@"
MOCK_TP_STAT
chmod +x "$TEST_ENV_DIR/bin/stat"

cat > "$TEST_ENV_DIR/bin/df" <<'MOCK_TP_DF'
#!/usr/bin/env bash
real_df=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v df)
for arg in "$@"; do
  case "$arg" in
    */.cache/linux-cleaner/quarantine*)
      "$real_df" "$@" > /dev/null 2>&1 || exit 1
      printf 'Avail\n1\n'
      exit 0
      ;;
  esac
done
exec "$real_df" "$@"
MOCK_TP_DF
chmod +x "$TEST_ENV_DIR/bin/df"

tp_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
if ! run_test_case "Trash Policy Free Space Guard Without Trash" 1 "tp_space.log" \
       --config "$TEST_ENV_DIR/tp_space.conf" --force \
   || ! grep -q "Error: Not enough free space to quarantine 'Space Target' (needs .*, 1 B free); left in place\." "$TEST_ENV_DIR/tp_space.log" \
   || ! grep -q '^Result: cleaned=0 skipped=0 failed=1 ' "$TEST_ENV_DIR/tp_space.log" \
   || ! grep -qx 'Failed targets: Space Target' "$TEST_ENV_DIR/tp_space.log" \
   || ! grep -qx 'space-guard-payload' "$tp_space_target/payload.bin" \
   || [[ -n "$(find "$tp_qbase" -mindepth 1 -maxdepth 1 -type d -print -quit 2>/dev/null)" ]] \
   || [[ -n "$(find "$tp_qbase" -name quarantine.meta -print -quit 2>/dev/null)" ]]; then
  rm -f "$TEST_ENV_DIR/bin/stat" "$TEST_ENV_DIR/bin/df"
  echo -e "${RED}FAIL: field-8 row without --trash was not refused by free-space guard or modified target.${NC}"
  cat "$TEST_ENV_DIR/tp_space.log" 2>/dev/null || true
  exit 1
fi
rm -f "$TEST_ENV_DIR/bin/stat" "$TEST_ENV_DIR/bin/df"
echo -e "${GREEN}PASS: a field-8 row without --trash is refused by the free-space guard when space is insufficient.${NC}"

# 26b. Test Case: Malformed CHECK_PROCESSES token shape (and a valid control)
setup_mock_env
printf '# header\nsafe|N|/p|desc|0|node,,npm\n' > "$TEST_ENV_DIR/cp_bad.conf"
if run_test_case "CheckProcs Malformed" 1 "cp_bad.log" --config "$TEST_ENV_DIR/cp_bad.conf" --dry-run; then
  if grep -q ":2: malformed CHECK_PROCESSES 'node,,npm'" "$TEST_ENV_DIR/cp_bad.log"; then
    echo -e "${GREEN}PASS: Malformed CHECK_PROCESSES 'node,,npm' rejected with a line-numbered error.${NC}"
  else
    echo -e "${RED}FAIL: Malformed CHECK_PROCESSES error not found.${NC}"
    cat "$TEST_ENV_DIR/cp_bad.log"
    exit 1
  fi
else
  echo -e "${RED}FAIL: Malformed CHECK_PROCESSES did not exit non-zero.${NC}"
  exit 1
fi
# Control: a normal comma-separated process list must still load
# shellcheck disable=SC2016  # literal $HOME is intentional; the tool expands it at runtime
printf 'safe|N|$HOME/.cache/aurman|desc|0|node,npm\n' > "$TEST_ENV_DIR/cp_ok.conf"
if run_test_case "CheckProcs Valid Control" 0 "cp_ok.log" --config "$TEST_ENV_DIR/cp_ok.conf" --dry-run; then
  echo -e "${GREEN}PASS: Normal comma-separated CHECK_PROCESSES 'node,npm' still loads.${NC}"
else
  echo -e "${RED}FAIL: Valid CHECK_PROCESSES 'node,npm' was rejected.${NC}"
  cat "$TEST_ENV_DIR/cp_ok.log"
  exit 1
fi

# 26. Test Case: Value violations (line-numbered errors, malformed line on row 2)
setup_mock_env
assert_value_error() {
  local case_name="$1" conf="$2" pattern="$3"
  if run_test_case "$case_name" 1 "${case_name// /_}.log" --config "$conf" --dry-run; then
    if grep -q "$pattern" "$TEST_ENV_DIR/${case_name// /_}.log"; then
      echo -e "${GREEN}PASS: $case_name rejected with line-numbered error.${NC}"
    else
      echo -e "${RED}FAIL: $case_name did not produce the expected '$pattern'.${NC}"
      cat "$TEST_ENV_DIR/${case_name// /_}.log"
      exit 1
    fi
  else
    echo -e "${RED}FAIL: $case_name did not exit non-zero.${NC}"
    exit 1
  fi
}

printf '# header\nsafe|N|/p|desc|notanumber\n' > "$TEST_ENV_DIR/vv_age.conf"
assert_value_error "Value Nonnumeric Age" "$TEST_ENV_DIR/vv_age.conf" ":2: invalid MIN_AGE_DAYS 'notanumber'"

printf '# header\nsafe||/p|desc|0\n' > "$TEST_ENV_DIR/vv_name.conf"
assert_value_error "Value Empty Name" "$TEST_ENV_DIR/vv_name.conf" ":2: NAME (field 2) is empty"

printf '# header\nsafe|N||desc|0\n' > "$TEST_ENV_DIR/vv_path.conf"
assert_value_error "Value Empty Path" "$TEST_ENV_DIR/vv_path.conf" ":2: PATH (field 3) is empty"

printf '# header\nbadrisk|N|/p|desc|0\n' > "$TEST_ENV_DIR/vv_risk.conf"
assert_value_error "Value Risk LineNumber" "$TEST_ENV_DIR/vv_risk.conf" ":2: Error: Unknown risk level 'badrisk'"

# 27. Test Case: Positive control — a valid config with trailing-empty optionals parses clean
setup_mock_env
cat << EOF > "$TEST_ENV_DIR/positive_control.conf"
# a valid target with trailing-empty optional fields (like cleaner.conf's |0||)
safe|Positive Control|\$HOME/.cache/aurman|Valid target with trailing empties|0||
EOF
if run_test_case "Positive Control Valid Config" 0 "positive_control.log" --config "$TEST_ENV_DIR/positive_control.conf" --dry-run; then
  if ! grep -q "expected 5-8 fields\|invalid MIN_AGE_DAYS\|is empty\|malformed CHECK_PROCESSES\|Unknown risk level\|Unknown action" "$TEST_ENV_DIR/positive_control.log"; then
    echo -e "${GREEN}PASS: Valid config with trailing-empty optional fields parsed and ran clean.${NC}"
  else
    echo -e "${RED}FAIL: A valid config triggered a validation error.${NC}"
    cat "$TEST_ENV_DIR/positive_control.log"
    exit 1
  fi
else
  echo -e "${RED}FAIL: Valid config did not exit 0.${NC}"
  exit 1
fi

# 28. Test Case: Self-consistency — the shipped cleaner.conf passes the validator
setup_mock_env
if run_test_case "Shipped Config Self-Validates" 0 "shipped_config.log" --config "$SCRIPT_DIR/cleaner.conf" --dry-run; then
  if ! grep -q "expected 5-8 fields\|invalid MIN_AGE_DAYS\|is empty\|malformed CHECK_PROCESSES\|Unknown risk level\|Unknown action" "$TEST_ENV_DIR/shipped_config.log"; then
    echo -e "${GREEN}PASS: The shipped cleaner.conf passes the field/value validator.${NC}"
  else
    echo -e "${RED}FAIL: The shipped cleaner.conf triggered a validation error.${NC}"
    cat "$TEST_ENV_DIR/shipped_config.log"
    exit 1
  fi
else
  echo -e "${RED}FAIL: Dry-run against the shipped cleaner.conf did not exit 0.${NC}"
  cat "$TEST_ENV_DIR/shipped_config.log"
  exit 1
fi

# 28a. Test Case: each commented example row in the shipped cleaner.conf validates
# once uncommented. Every row goes alone into a mock-HOME config; cleaner.conf is
# only read. The count pin catches an example that was removed or reworded away.
setup_mock_env
echo -e "\n${BOLD}Test Case: Shipped Config Commented Examples Validate When Uncommented${NC}"
mapfile -t shipped_example_lines < <(grep -E '^#[[:space:]]*(safe|medium|danger|protect)\|' "$SCRIPT_DIR/cleaner.conf")
if (( ${#shipped_example_lines[@]} != 10 )); then
  echo -e "${RED}FAIL: expected 10 commented example rows in cleaner.conf, found ${#shipped_example_lines[@]}.${NC}"
  printf '%s\n' "${shipped_example_lines[@]}"
  exit 1
fi
shipped_example_idx=0
for shipped_example_line in "${shipped_example_lines[@]}"; do
  shipped_example_idx=$((shipped_example_idx + 1))
  shipped_example_row=${shipped_example_line#\#}
  shipped_example_row=${shipped_example_row#"${shipped_example_row%%[![:space:]]*}"}
  shipped_example_conf="$MOCK_HOME/shipped_example_$shipped_example_idx.conf"
  printf '%s\n' "$shipped_example_row" > "$shipped_example_conf"
  if [[ "$shipped_example_row" == protect\|* ]]; then
    shipped_example_targets=0 shipped_example_protects=1
  else
    shipped_example_targets=1 shipped_example_protects=0
  fi
  shipped_example_rc=0
  PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --check-config --config "$shipped_example_conf" \
    < /dev/null > "$TEST_ENV_DIR/shipped_example.log" 2>&1 || shipped_example_rc=$?
  if [[ "$shipped_example_rc" -ne 0 ]] \
     || ! grep -qxF "OK: $shipped_example_targets targets in $shipped_example_conf" "$TEST_ENV_DIR/shipped_example.log"; then
    echo -e "${RED}FAIL: uncommented example row did not pass --check-config (exit $shipped_example_rc): $shipped_example_row${NC}"
    cat "$TEST_ENV_DIR/shipped_example.log"
    exit 1
  fi
  shipped_example_rc=0
  PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --check-config --json --config "$shipped_example_conf" \
    < /dev/null > "$TEST_ENV_DIR/shipped_example.json" 2> "$TEST_ENV_DIR/shipped_example.err" || shipped_example_rc=$?
  if [[ "$shipped_example_rc" -ne 0 || -s "$TEST_ENV_DIR/shipped_example.err" ]] \
     || ! python3 - "$TEST_ENV_DIR/shipped_example.json" "$shipped_example_targets" "$shipped_example_protects" << 'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as fh:
    d = json.load(fh)
assert d["valid"] is True and d["status"] == "ok", d
assert d["targets_count"] == int(sys.argv[2]), d
assert d["protect_count"] == int(sys.argv[3]), d
assert d["error"] is None and d["error_line"] is None, d
PY
  then
    echo -e "${RED}FAIL: uncommented example row did not pass --check-config --json (exit $shipped_example_rc): $shipped_example_row${NC}"
    cat "$TEST_ENV_DIR/shipped_example.json" "$TEST_ENV_DIR/shipped_example.err"
    exit 1
  fi
done
echo -e "${GREEN}PASS: all 10 commented example rows in cleaner.conf validate with --check-config and --check-config --json once uncommented.${NC}"

# 29. Test Case: --version prints a version token and exits 0
setup_mock_env
if run_test_case "Version Flag" 0 "version.log" --version; then
  if grep -qE '[0-9]+\.[0-9]+' "$TEST_ENV_DIR/version.log"; then
    echo -e "${GREEN}PASS: --version printed a version token and exited 0.${NC}"
  else
    echo -e "${RED}FAIL: --version output had no version token.${NC}"
    cat "$TEST_ENV_DIR/version.log"
    exit 1
  fi
else
  echo -e "${RED}FAIL: --version did not exit 0.${NC}"
  exit 1
fi

# Trash cleanup prints one runnable Undo command naming its own session; a
# delete run, a --quiet run and a trash run that quarantined nothing print none.
write_undo_configs() {
  cat > "$TEST_ENV_DIR/undo.conf" << 'EOF'
safe|Undo Target|$HOME/.cache/yarn|Undo target|0||
EOF
  cat > "$TEST_ENV_DIR/undo_aged.conf" << 'EOF'
safe|Undo Aged|$HOME/.gemini/tmp|Nothing old enough|30||
EOF
}
setup_mock_env
write_undo_configs
undo_file="$MOCK_HOME/.cache/yarn/yarn-cache.json"
if ! run_test_case "Trash Prints Undo Command" 0 "undo_trash.log" \
     --config "$TEST_ENV_DIR/undo.conf" --trash --force; then
  exit 1
fi
undo_lines=$(grep -c '^Undo: ' "$TEST_ENV_DIR/undo_trash.log" || true)
undo_line=$(grep '^Undo: ' "$TEST_ENV_DIR/undo_trash.log" || true)
read -ra undo_cmd <<< "${undo_line#Undo: }"
undo_session="${undo_cmd[2]:-}"
if [[ "$undo_lines" != 1 || "${undo_cmd[0]:-}" != cleaner || "${undo_cmd[1]:-}" != --restore \
      || ${#undo_cmd[@]} -ne 3 || -z "$undo_session" || -e "$undo_file" ]]; then
  echo -e "${RED}FAIL: trash cleanup did not print exactly one 'Undo: cleaner --restore SESSION' line.${NC}"
  cat "$TEST_ENV_DIR/undo_trash.log"
  exit 1
fi
if ! run_test_case "Undo Session Listed" 0 "undo_list.log" --list-sessions \
   || ! grep -qF "$undo_session" "$TEST_ENV_DIR/undo_list.log"; then
  echo -e "${RED}FAIL: --list-sessions did not show the Undo session '$undo_session'.${NC}"
  cat "$TEST_ENV_DIR/undo_list.log"
  exit 1
fi
# Run the printed command itself, with "cleaner" mapped to the script under test.
if ! run_test_case "Undo Command Restores" 0 "undo_restore.log" "${undo_cmd[@]:1}" \
   || [[ "$(cat "$undo_file" 2>/dev/null)" != "dummy yarn cache" ]]; then
  echo -e "${RED}FAIL: the printed Undo command did not restore '$undo_file'.${NC}"
  cat "$TEST_ENV_DIR/undo_restore.log"
  exit 1
fi
if ! run_test_case "Delete Run Prints No Undo" 0 "undo_delete.log" \
     --config "$TEST_ENV_DIR/undo.conf" --force \
   || [[ -e "$undo_file" ]] || grep -q '^Undo: ' "$TEST_ENV_DIR/undo_delete.log"; then
  echo -e "${RED}FAIL: a delete run did not clean the target or printed an Undo line.${NC}"
  cat "$TEST_ENV_DIR/undo_delete.log"
  exit 1
fi
setup_mock_env
write_undo_configs
if ! run_test_case "Quiet Trash Prints No Undo" 0 "undo_quiet.log" \
     --config "$TEST_ENV_DIR/undo.conf" --trash --force --quiet; then
  exit 1
fi
if ! run_test_case "Empty Trash Prints No Undo" 0 "undo_empty.log" \
     --config "$TEST_ENV_DIR/undo_aged.conf" --trash --force; then
  exit 1
fi
if [[ -e "$undo_file" || ! -e "$MOCK_HOME/.gemini/tmp/old_file.tmp" ]] \
   || grep -q '^Undo: ' "$TEST_ENV_DIR/undo_quiet.log" "$TEST_ENV_DIR/undo_empty.log"; then
  echo -e "${RED}FAIL: a --quiet or nothing-quarantined run printed an Undo line (or did not run as set up).${NC}"
  cat "$TEST_ENV_DIR/undo_quiet.log" "$TEST_ENV_DIR/undo_empty.log"
  exit 1
fi
# An aged target whose moves all fail leaves a session without metadata: nothing to undo.
setup_mock_env
cat > "$TEST_ENV_DIR/undo_aged_fail.conf" << 'EOF'
safe|Undo Aged Fail|$HOME/.gemini/tmp|Old files only|5||
EOF
cat > "$TEST_ENV_DIR/bin/python3" << 'UNDO_PY'
#!/usr/bin/env bash
[[ "$*" == *"# payload-move-noreplace"* && "${@: -2:1}" == *'/.gemini/tmp/'* ]] && exit 1
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
UNDO_PY
chmod +x "$TEST_ENV_DIR/bin/python3"
# Same-filesystem moves rename with mv --no-copy before any Python mover: fail that path too.
cat > "$TEST_ENV_DIR/bin/mv" << 'UNDO_MV'
#!/usr/bin/env bash
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == *'/.gemini/tmp/'* ]]; then
  echo "mv: cannot move '${@: -2:1}' to '${!#}': Permission denied" >&2
  exit 1
fi
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
exec "$real_mv" "$@"
UNDO_MV
chmod +x "$TEST_ENV_DIR/bin/mv"
undo_aged_fail_rc=0
run_test_case "Failed Aged Trash Prints No Undo" 1 "undo_aged_fail.log" \
  --config "$TEST_ENV_DIR/undo_aged_fail.conf" --trash --force || undo_aged_fail_rc=1
rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
[[ "$undo_aged_fail_rc" -eq 0 ]] || exit 1
if [[ ! -e "$MOCK_HOME/.gemini/tmp/old_file.tmp" ]] \
   || ! compgen -G "$MOCK_HOME/.cache/linux-cleaner/quarantine/*" > /dev/null \
   || grep -q '^Undo: ' "$TEST_ENV_DIR/undo_aged_fail.log"; then
  echo -e "${RED}FAIL: a trash run that quarantined nothing printed an Undo line (or no session was created).${NC}"
  cat "$TEST_ENV_DIR/undo_aged_fail.log"
  exit 1
fi
echo -e "${GREEN}PASS: trash cleanup prints one runnable Undo command; delete, --quiet and empty runs print none.${NC}"

# 30. Test Case: --list-sessions lists a session (read-only) and reports empty state
setup_mock_env
if run_test_case "Quarantine for Listing" 0 "list_setup.log" --config "$TEST_ENV_DIR/test_cleaner.conf" --trash --force; then
  quarantine_base="$MOCK_HOME/.cache/linux-cleaner/quarantine"
  latest_session=$(find "$quarantine_base" -mindepth 1 -maxdepth 1 -type d | sort | tail -n 1)
  session_ts=$(basename "$latest_session")
  if run_test_case "List Sessions" 0 "list_sessions.log" --list-sessions; then
    if grep -q "$session_ts" "$TEST_ENV_DIR/list_sessions.log" && [[ -d "$latest_session" ]]; then
      echo -e "${GREEN}PASS: --list-sessions listed the session and left it intact.${NC}"
    else
      echo -e "${RED}FAIL: --list-sessions did not list the session or it was modified.${NC}"
      cat "$TEST_ENV_DIR/list_sessions.log"
      exit 1
    fi
  else
    exit 1
  fi
else
  exit 1
fi
# Empty-quarantine state: fresh mock HOME with no quarantine
setup_mock_env
if run_test_case "List Sessions Empty" 0 "list_empty.log" --list-sessions; then
  if grep -qi "No quarantine sessions found" "$TEST_ENV_DIR/list_empty.log"; then
    echo -e "${GREEN}PASS: --list-sessions reports the empty state cleanly.${NC}"
  else
    echo -e "${RED}FAIL: --list-sessions empty-state message not found.${NC}"
    cat "$TEST_ENV_DIR/list_empty.log"
    exit 1
  fi
else
  exit 1
fi

# --list-sessions --json: empty inventory has an empty sessions array (plus the additive
# corrupted_count) with no human banners.
if run_test_case "List Sessions JSON Empty" 0 "list_sessions_json_empty.log" --list-sessions --json; then
  if python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d=={"sessions":[],"corrupted_count":0}' \
       "$TEST_ENV_DIR/list_sessions_json_empty.log" 2>/dev/null \
     && ! grep -q "Quarantine Sessions" "$TEST_ENV_DIR/list_sessions_json_empty.log"; then
    echo -e "${GREEN}PASS: --list-sessions --json emits an empty sessions array.${NC}"
  else
    echo -e "${RED}FAIL: --list-sessions --json empty inventory was not valid JSON.${NC}"
    cat "$TEST_ENV_DIR/list_sessions_json_empty.log"
    exit 1
  fi
else
  exit 1
fi

# Populated --list-sessions --json after a trash run.
setup_mock_env
if run_test_case "Quarantine for List Sessions JSON" 0 "list_sessions_json_setup.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --trash --force; then
  if run_test_case "List Sessions JSON" 0 "list_sessions_json.log" --list-sessions --json; then
    if python3 -c '
import json,sys
d=json.load(open(sys.argv[1]))
assert "sessions" in d and len(d["sessions"])>=1
s=d["sessions"][0]
assert "timestamp" in s and "size_bytes" in s and isinstance(s["size_bytes"], int)
assert "size_human" in s and isinstance(s["size_human"], str) and len(s["size_human"])>0
assert "date" in s and isinstance(s["date"], str) and len(s["date"])>0
assert any(t.get("type")=="full" and "/.npm/_cacache" in t.get("path","") for t in s.get("targets",[]))
' "$TEST_ENV_DIR/list_sessions_json.log" 2>/dev/null \
       && ! grep -q "Quarantine Sessions" "$TEST_ENV_DIR/list_sessions_json.log"; then
      echo -e "${GREEN}PASS: --list-sessions --json emits session timestamps and target paths.${NC}"
    else
      echo -e "${RED}FAIL: --list-sessions --json populated inventory was incomplete.${NC}"
      cat "$TEST_ENV_DIR/list_sessions_json.log"
      exit 1
    fi
  else
    exit 1
  fi
else
  exit 1
fi

# --list-sessions --only/--only-exact lists only the sessions and targets whose recorded
# original path matches the restore selector, and each printed Restore: hint restores them.
echo -e "\n${BOLD}Test Case: List Sessions Filtered By Restore Selector${NC}"
setup_mock_env
python3 - "$CLEANER_SH" "$MOCK_HOME" "$TEST_ENV_DIR" <<'LIST_ONLY_PY'
import json, os, pathlib, shlex, shutil, subprocess, sys

cleaner, home, root = sys.argv[1], pathlib.Path(sys.argv[2]), pathlib.Path(sys.argv[3])
env = dict(os.environ, HOME=str(home), PATH=str(root / "bin") + ":" + os.environ["PATH"])
base = home / ".cache/linux-cleaner/quarantine"

def run(args, expected=0):
    result = subprocess.run([cleaner, *args], env=env, stdin=subprocess.DEVNULL,
                            capture_output=True, text=True, timeout=60)
    assert result.returncode == expected, (args, result)
    return result

alpha, beta, gamma = home / "alpha_cache", home / "beta_cache", home / "gamma cache"
for path in (alpha, beta, gamma):
    path.mkdir()
    (path / "data").write_text(path.name)
config = root / "list_only.conf"
config.write_text("safe|Alpha|$HOME/alpha_cache/|alpha|0||\n")
run(["--config", str(config), "--trash", "--force"])
first, = base.iterdir()
old = base / "2026-01-01_00-00-00"
first.rename(old)
config.write_text("safe|Beta|$HOME/beta_cache/|beta|0||\nsafe|Gamma|$HOME/gamma cache/|gamma|0||\n")
run(["--config", str(config), "--trash", "--force"])
new, = (p for p in base.iterdir() if p != old)
assert not alpha.exists() and not beta.exists() and not gamma.exists()

plain = run(["--list-sessions"]).stdout
assert old.name in plain and new.name in plain and "Restore:" not in plain, plain

out = run(["--list-sessions", "--only", "alpha_"]).stdout
assert old.name in out and new.name not in out, out
assert f"      full  {alpha}\n" in out and str(beta) not in out, out
assert f"      Restore: cleaner --restore {old.name} --only alpha_\n" in out, out

out = run(["--list-sessions", "--only", "beta"]).stdout
assert new.name in out and old.name not in out, out
assert f"      full  {beta}\n" in out and str(gamma) not in out and str(alpha) not in out, out
beta_hint, = (line for line in out.splitlines() if line.startswith("      Restore: "))

out = run(["--list-sessions", "--only-exact", str(gamma)]).stdout
assert new.name in out and old.name not in out and str(beta) not in out, out
gamma_hint, = (line for line in out.splitlines() if line.startswith("      Restore: "))
assert shlex.split(gamma_hint.split(": ", 1)[1]) == ["cleaner", "--restore", new.name, "--only-exact", str(gamma)], gamma_hint

# --only-exact is equality: a prefix of a recorded path matches nothing.
for args in (["--only-exact", str(home / "beta")], ["--only", "zzz"]):
    out = run(["--list-sessions", *args]).stdout
    assert out.strip().endswith(f"No quarantine session holds a target matching '{args[0]} {args[1]}'."), out
    assert "=== Quarantine Sessions ===" not in out, out
    assert json.loads(run(["--list-sessions", "--json", *args]).stdout) == {"sessions": [], "corrupted_count": 0}

doc = json.loads(run(["--list-sessions", "--json", "--only", "beta"]).stdout)
assert [s["timestamp"] for s in doc["sessions"]] == [new.name], doc
assert doc["sessions"][0]["targets"] == [{"type": "full", "path": str(beta)}], doc
assert doc["corrupted_count"] == 0, doc
doc = json.loads(run(["--list-sessions", "--json", "--only", "_cache"]).stdout)
assert sorted(s["timestamp"] for s in doc["sessions"]) == sorted([old.name, new.name]), doc
doc = json.loads(run(["--list-sessions", "--json"]).stdout)
assert len(doc["sessions"]) == 2 and sum(len(s["targets"]) for s in doc["sessions"]) == 3, doc

# A filtered JSON listing counts only the corrupted sessions it lists: with old's payload
# gone (alpha still absent) old is corrupted, so --only beta reports 0 and --only alpha_ 1.
moved_out = root / "list_only_moved"
moved_out.mkdir()
moved = [entry.name for entry in old.iterdir() if entry.name != "quarantine.meta"]
assert moved, list(old.iterdir())
for name in moved:
    shutil.move(str(old / name), str(moved_out / name))
doc = json.loads(run(["--list-sessions", "--json"]).stdout)
assert doc["corrupted_count"] == 1, doc
assert [s["healthy"] for s in doc["sessions"] if s["timestamp"] == old.name] == [False], doc
doc = json.loads(run(["--list-sessions", "--json", "--only", "beta"]).stdout)
assert [s["timestamp"] for s in doc["sessions"]] == [new.name], doc
assert doc["corrupted_count"] == 0, doc
doc = json.loads(run(["--list-sessions", "--json", "--only", "alpha_"]).stdout)
assert [s["timestamp"] for s in doc["sessions"]] == [old.name], doc
assert doc["sessions"][0]["healthy"] is False and doc["sessions"][0]["problem_record_count"] >= 1, doc
assert doc["corrupted_count"] == 1, doc
out = run(["--list-sessions", "--only", "beta"]).stdout
assert "corrupted" not in out, out
for name in moved:
    shutil.move(str(moved_out / name), str(old / name))
moved_out.rmdir()
assert json.loads(run(["--list-sessions", "--json"]).stdout)["corrupted_count"] == 0

# Without --restore or --list-sessions a selector is still a usage error.
result = run(["--only", "beta", "--dry-run"], expected=1)
assert "--only requires --restore or --list-sessions" in result.stdout + result.stderr, result

# The printed hints restore exactly the listed target; the others stay quarantined.
run(shlex.split(beta_hint.split(": ", 1)[1])[1:])
assert (beta / "data").read_text() == "beta_cache" and not gamma.exists() and not alpha.exists()
run(shlex.split(gamma_hint.split(": ", 1)[1])[1:])
assert (gamma / "data").read_text() == "gamma cache" and not alpha.exists() and old.exists()

# An unreadable quarantine.meta fails a filtered listing instead of hiding a session
# that may hold the path ("delta" matches only that session; "_cache" also matches old).
delta = home / "delta_cache"
delta.mkdir()
(delta / "data").write_text("delta")
config.write_text("safe|Delta|$HOME/delta_cache/|delta|0||\n")
before = set(base.iterdir())
run(["--config", str(config), "--trash", "--force"])
locked, = set(base.iterdir()) - before
locked_meta = locked / "quarantine.meta"
assert locked_meta.is_file() and not locked_meta.is_symlink(), locked
mode = locked_meta.stat().st_mode & 0o7777
locked_meta.chmod(0)
try:
    if os.geteuid() == 0 or os.access(locked_meta, os.R_OK):
        print("SKIP: unreadable quarantine.meta cannot be simulated (root or DAC override).")
    else:
        for pattern in ("delta", "_cache"):
            for extra in ([], ["--json"]):
                args = ["--list-sessions", *extra, "--only", pattern]
                result = subprocess.run([cleaner, *args], env=env, stdin=subprocess.DEVNULL,
                                        capture_output=True, text=True, timeout=60)
                assert result.returncode != 0, (args, result)
                assert "No quarantine session holds a target matching" not in result.stdout, (args, result)
                if extra:
                    assert '"sessions"' not in result.stdout, (args, result)
                else:
                    assert "=== Quarantine Sessions ===" not in result.stdout, (args, result)
finally:
    locked_meta.chmod(mode)
assert run(["--list-sessions", "--only", "delta"]).stdout.count("Restore: ") == 1
LIST_ONLY_PY
echo -e "${GREEN}PASS: --list-sessions --only/--only-exact filters sessions and targets (text and JSON), prints working restore hints and fails on unreadable metadata.${NC}"

# Recorded paths print literally: a backslash sequence such as \c must not act as an escape.
setup_mock_env
bs_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-01-03_00-00-00"
mkdir -p "$bs_session"
printf 'keep payload\n' > "$bs_session/payload"
printf 'full|payload|%s/foo\\cbar|false|%s|%s\n' "$MOCK_HOME" "$(id -u)" "$(id -g)" > "$bs_session/quarantine.meta"
for bs_args in "--list-sessions" "--purge-sessions 2026-01-03_00-00-00 --dry-run"; do
  read -ra bs_argv <<< "$bs_args"
  if ! HOME="$MOCK_HOME" "$CLEANER_SH" "${bs_argv[@]}" < /dev/null > "$TEST_ENV_DIR/bs.out" 2>&1 \
     || ! grep -qF "$MOCK_HOME/foo\\cbar" "$TEST_ENV_DIR/bs.out" \
     || [[ ! -f "$bs_session/payload" ]]; then
    echo -e "${RED}FAIL: $bs_args did not print a recorded backslash path literally.${NC}"
    cat "$TEST_ENV_DIR/bs.out"
    exit 1
  fi
done
echo -e "${GREEN}PASS: session inventory and purge preview print recorded backslash paths literally.${NC}"

# A literal \c in a recorded restore path must not cut the conflict sentence.
setup_mock_env
bs_restore_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-06_00-00-00"
bs_restore_dest="$MOCK_HOME/.cache/a\\cb"
mkdir -p "$bs_restore_session/0_A" "$bs_restore_dest"
printf 'x\n' > "$bs_restore_session/0_A/f"
printf 'full|0_A|%s|false||\n' "$bs_restore_dest" > "$bs_restore_session/quarantine.meta"
if run_test_case "Restore Messages Print Backslash Paths Literally" 1 "restore_bslash_conflict.log" \
     --config "$SCRIPT_DIR/cleaner.conf" --restore 2026-03-06_00-00-00 --force \
   && grep -qF "Error: Restore destination '$bs_restore_dest' already exists. Conflict detected, skipping." \
        "$TEST_ENV_DIR/restore_bslash_conflict.log" \
   && [[ -d "$bs_restore_dest" && -f "$bs_restore_session/0_A/f" ]]; then
  echo -e "${GREEN}PASS: restore conflict lines print a backslash-c path and the full skipping sentence.${NC}"
else
  echo -e "${RED}FAIL: restore conflict line dropped the skipping sentence or rewrote the backslash path.${NC}"
  cat "$TEST_ENV_DIR/restore_bslash_conflict.log" 2>/dev/null || true
  exit 1
fi

# A failed inventory scan must not publish a successful empty or partial list.
for inventory_format in human json; do
  for inventory_failure in total partial; do
    echo -e "\n${BOLD}Test Case: List Sessions Enumeration Failure ($inventory_format $inventory_failure)${NC}"
    setup_mock_env
    inventory_base="$MOCK_HOME/.cache/linux-cleaner/quarantine"
    for inventory_session in 2026-01-01_00-00-00 2026-01-02_00-00-00; do
      mkdir -p "$inventory_base/$inventory_session"
      printf 'keep payload\n' > "$inventory_base/$inventory_session/payload"
      printf 'full|payload|%s/original|false|%s|%s\n' "$MOCK_HOME" "$(id -u)" "$(id -g)" \
        > "$inventory_base/$inventory_session/quarantine.meta"
    done
    sha256sum "$inventory_base/"*/payload "$inventory_base/"*/quarantine.meta > "$TEST_ENV_DIR/inventory.sha256"
    export MOCK_INVENTORY_BASE="$inventory_base" MOCK_INVENTORY_FAILURE="$inventory_failure"
    cat > "$TEST_ENV_DIR/bin/find" <<'INVENTORY_FIND'
#!/usr/bin/env bash
if [[ "${1:-}" == "$MOCK_INVENTORY_BASE" ]]; then
  [[ "$MOCK_INVENTORY_FAILURE" == partial ]] && printf '%s\n' "$MOCK_INVENTORY_BASE/2026-01-01_00-00-00"
  exit 23
fi
real_find=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v find)
exec "$real_find" "$@"
INVENTORY_FIND
    chmod +x "$TEST_ENV_DIR/bin/find"
    inventory_args=(--list-sessions)
    [[ "$inventory_format" == json ]] && inventory_args+=(--json)
    inventory_exit=0
    PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" "${inventory_args[@]}" \
      < /dev/null > "$TEST_ENV_DIR/inventory.out" 2> "$TEST_ENV_DIR/inventory.err" || inventory_exit=$?
    if [[ "$inventory_exit" -ne 1 || -s "$TEST_ENV_DIR/inventory.out" ]] \
       || ! grep -qx 'Error: Failed to enumerate quarantine sessions.' "$TEST_ENV_DIR/inventory.err" \
       || ! sha256sum -c "$TEST_ENV_DIR/inventory.sha256" > "$TEST_ENV_DIR/inventory_check.log" 2>&1; then
      echo -e "${RED}FAIL: failed $inventory_format inventory emitted success, lost its error, or changed payload (exit=$inventory_exit).${NC}"
      cat "$TEST_ENV_DIR/inventory.out" "$TEST_ENV_DIR/inventory.err"
      exit 1
    fi
  done
done
unset MOCK_INVENTORY_BASE MOCK_INVENTORY_FAILURE
echo -e "${GREEN}PASS: total and partial inventory scans fail safely in human and JSON formats.${NC}"

# Immediate unrecorded entry accounting is read-only and fails closed before purge.
python3 - "$CLEANER_SH" <<'UNRECORDED_PY'
import hashlib, json, os, pathlib, shutil, stat, subprocess, sys, tempfile
with tempfile.TemporaryDirectory(prefix="cleaner-unrecorded-") as directory:
    root = pathlib.Path(directory)
    home, bindir = root / "home", root / "bin"
    base = home / ".cache/linux-cleaner/quarantine"
    mixed, missing, zero = [base / f"2025-01-0{i}_00-00-00" for i in (1, 2, 3)]
    for session in (mixed, missing, zero): session.mkdir(parents=True)
    for name in ("known", "known-prefix", "nested", "aged", ".hidden", "empty", "literal [*?] $,\\"):
        (mixed / name).mkdir()
    (mixed / "regular").write_text("keep regular\n")
    (mixed / "line\nbreak").write_text("keep newline name\n")
    os.mkfifo(mixed / "fifo")
    (mixed / "link").symlink_to(mixed / "known", target_is_directory=True)
    (mixed / "dangling").symlink_to(mixed / "absent")
    (mixed / "nested/deep").write_text("nested reference\n")
    (mixed / "quarantine.meta").write_text(
        "# ignored|known-prefix|/ignored\n\n full | known |/recorded\n"
        "aged|nested/deep|/nested\naged-restored|aged|/aged\n"
        "full|literal [*?] $,\\|/literal\nfull|./regular|/not-normalized\n")
    (missing / "payload").write_text("no metadata\n")
    (missing / "empty").mkdir()
    (zero / "recorded").mkdir()
    (zero / "recorded/unlisted-descendant").write_text("not inspected\n")
    (zero / "quarantine.meta").write_text("aged-restored|recorded|/zero\n")
    for session in (mixed, missing, zero): os.utime(session, (0, 0))
    config = root / "nothing.conf"
    config.write_text("safe|Missing|$HOME/missing|No cleanup payload|0||\n")
    bindir.mkdir()
    env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
    env.update(HOME=str(home), XDG_STATE_HOME=str(home / "state"), NO_COLOR="1")
    def snapshot(path):
        return {str(p.relative_to(path)): (p.lstat().st_mode, os.readlink(p) if p.is_symlink()
                else hashlib.sha256(p.read_bytes()).hexdigest() if stat.S_ISREG(p.lstat().st_mode) else None)
                for p in path.rglob("*")}
    def run(label, args, current=env, reply=""):
        print("Test Case: Unrecorded Inventory " + label, flush=True)
        result = subprocess.run([sys.argv[1]] + args, env=current, input=reply,
                                capture_output=True, text=True, timeout=20)
        return result
    before = snapshot(home)
    result = run("mixed zero and missing metadata JSON", ["--list-sessions", "--json"])
    assert result.returncode == 0, result
    sessions = json.loads(result.stdout)["sessions"]
    assert [s["unrecorded_entry_count"] for s in sessions] == [8, 2, 0], sessions
    assert len(sessions[0]["targets"]) == 5 and sessions[2]["targets"] == [{"type": "aged", "path": "/zero"}]
    assert snapshot(home) == before
    print("PASS: mixed, literal, nested, all-type, missing-metadata and zero counts", flush=True)
    result = run("human warning", ["--list-sessions"])
    assert result.returncode == 0 and "Unrecorded entries: 8" in result.stdout and "inspect" in result.stdout
    assert snapshot(home) == before
    print("PASS: human warning and inventory leave state unchanged", flush=True)
    for producer in ("cat", "find"):
        real = shutil.which(producer)
        script = bindir / producer
        script.write_text('#!/usr/bin/env bash\n'
            'if [[ "$1" == "$FAIL_SESSION"' + ('/quarantine.meta' if producer == 'cat' else '') + ' ]]; then\n'
            '  [[ "$FAIL_STYLE" != total ]] && ' + ('"' + real + '" "$@"' if producer == 'cat'
                else 'printf "known\\0"') + '\n  exit 23\nfi\nexec "' + real + '" "$@"\n')
        # cat is invoked with -- before its metadata operand.
        if producer == "cat": script.write_text(script.read_text().replace('if [[ "$1"', '[[ "${1:-}" == -- ]] && shift\nif [[ "$1"'))
        script.chmod(0o755)
        for mode, style in (("json", "total"), ("json", "partial"), ("json", "late"),
                            ("human", "total"), ("human", "partial"), ("forced", "total"),
                            ("forced", "partial"), ("prompt", "partial"), ("retention", "partial")):
            current = env | {"PATH": str(bindir) + ":" + env["PATH"], "FAIL_STYLE": style,
                             "FAIL_SESSION": str(zero if style == "late" else mixed)}
            args = ["--list-sessions"] + (["--json"] if mode == "json" else [])
            if mode in ("forced", "prompt"): args = ["--purge-sessions", "all"] + (["--force"] if mode == "forced" else [])
            if mode == "retention": args = ["--config", str(config), "--clean", "--force", "--trash-keep-days", "0"]
            state = snapshot(base)
            result = run(f"{producer} {style} {mode}", args, current, "y\n")
            assert result.returncode == 1 and "Error: Failed to " in result.stderr, result
            assert snapshot(base) == state and "Permanently delete" not in result.stdout, result
            if mode == "json": assert not result.stdout, result
            if mode == "retention":
                assert "Retention failed: true" in result.stdout, result
                report = subprocess.run([sys.argv[1], "--report", "--json"], env=env, capture_output=True, text=True)
                assert report.returncode == 0 and json.loads(report.stdout)["retention_failed"] is True, report
            print("PASS: checked failure preserves every quarantine entry", flush=True)
        script.unlink()
    result = run("positive count permits declined purge", ["--purge-sessions", "all"], reply="n\n")
    assert result.returncode == 0 and "Unrecorded entries: 8" in result.stdout and "No sessions were purged" in result.stdout
    state = snapshot(base)
    result = run("positive count remains informational under force", ["--purge-sessions", mixed.name, "--force"])
    assert result.returncode == 0 and not mixed.exists() and missing.exists() and zero.exists(), result
    print("PASS: counts preserve existing confirmation and force policy", flush=True)
UNRECORDED_PY

# Exact size failures must precede JSON output and every budgeted deletion.
for size_mode in json budget; do
  for size_failure in first late partial malformed; do
    echo -e "\n${BOLD}Test Case: Quarantine Size Failure ($size_mode $size_failure)${NC}"
    setup_mock_env
    size_base="$MOCK_HOME/.cache/linux-cleaner/quarantine"
    for size_session in 2026-01-01_00-00-00 2026-01-02_00-00-00; do
      mkdir -p "$size_base/$size_session"
      printf 'keep payload\n' > "$size_base/$size_session/payload"
      printf 'full|payload|%s/original|false|%s|%s\n' "$MOCK_HOME" "$(id -u)" "$(id -g)" \
        > "$size_base/$size_session/quarantine.meta"
    done
    sha256sum "$size_base/"*/payload "$size_base/"*/quarantine.meta > "$TEST_ENV_DIR/size.sha256"
    size_failed_session=2026-01-02_00-00-00
    if [[ "$size_mode:$size_failure" == json:first || ( "$size_mode" == budget && "$size_failure" != first ) ]]; then
      size_failed_session=2026-01-01_00-00-00
    fi
    export MOCK_SIZE_BASE="$size_base" MOCK_SIZE_FAILURE="$size_failure"
    export MOCK_SIZE_FAILED_PATH="$size_base/$size_failed_session"
    cat > "$TEST_ENV_DIR/bin/du" <<'SIZE_DU'
#!/usr/bin/env bash
if [[ "${1:-}" == -sb && "${!#}" == "$MOCK_SIZE_FAILED_PATH" ]]; then
  case "$MOCK_SIZE_FAILURE" in
    partial) printf '12345\t%s\n' "$MOCK_SIZE_FAILED_PATH" ;;
    malformed) printf 'not-a-size\t%s\n' "$MOCK_SIZE_FAILED_PATH"; exit 0 ;;
  esac
  exit 23
fi
real_du=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v du)
exec "$real_du" "$@"
SIZE_DU
    cat > "$TEST_ENV_DIR/bin/rm" <<'SIZE_RM'
#!/usr/bin/env bash
# Refuse every removal so a regression can never destroy the fixture payload.
printf '%s\n' "$*" >> "$TEST_ENV_DIR/size_rm_attempts"
exit 23
SIZE_RM
    chmod +x "$TEST_ENV_DIR/bin/du" "$TEST_ENV_DIR/bin/rm"
    size_args=(--list-sessions --json)
    [[ "$size_mode" == budget ]] && size_args=(--purge-sessions max-size:1 --force)
    size_exit=0
    PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" "${size_args[@]}" \
      < /dev/null > "$TEST_ENV_DIR/size.out" 2> "$TEST_ENV_DIR/size.err" || size_exit=$?
    if [[ "$size_exit" -ne 1 || -s "$TEST_ENV_DIR/size.out" || -s "$TEST_ENV_DIR/size_rm_attempts" ]] \
       || ! grep -Fxq "Error: Failed to measure quarantine session '$MOCK_SIZE_FAILED_PATH'." "$TEST_ENV_DIR/size.err" \
       || ! sha256sum -c "$TEST_ENV_DIR/size.sha256" > "$TEST_ENV_DIR/size_check.log" 2>&1; then
      echo -e "${RED}FAIL: $size_mode $size_failure size failure emitted success, attempted removal, or changed payload (exit=$size_exit).${NC}"
      cat "$TEST_ENV_DIR/size.out" "$TEST_ENV_DIR/size.err"
      exit 1
    fi
  done
done
unset MOCK_SIZE_BASE MOCK_SIZE_FAILURE MOCK_SIZE_FAILED_PATH
echo -e "${GREEN}PASS: unavailable or invalid session sizes stop inventory and budgeted purge safely.${NC}"

# 31. Test Case: Opt-in operation logging (default-off, opt-in-on, no-leak, $HOME-confined)
setup_mock_env
log_path="$MOCK_HOME/.cache/linux-cleaner/operations.log"

# (a) Default run writes no log file
if run_test_case "Log Default Off" 0 "log_default.log" --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run; then
  if [[ ! -f "$log_path" ]]; then
    echo -e "${GREEN}PASS: Default run wrote no operation log.${NC}"
  else
    echo -e "${RED}FAIL: An operation log was created without opt-in.${NC}"
    exit 1
  fi
else
  exit 1
fi

# (b)+(c) Opted-in clean run writes a log entry and leaks no file contents
setup_mock_env
if run_test_case "Log Opt-In Write" 0 "log_optin.log" --config "$TEST_ENV_DIR/test_cleaner.conf" --force --log; then
  if [[ -f "$log_path" ]] && grep -q "target='NPM Cache'" "$log_path"; then
    echo -e "${GREEN}PASS: Opted-in run logged a cleaned target.${NC}"
  else
    echo -e "${RED}FAIL: Opted-in run did not log the expected target.${NC}"
    cat "$log_path" 2>/dev/null
    exit 1
  fi
  if ! grep -qE "dummy npm cache|dummy aurman pkg|dummy yarn cache" "$log_path"; then
    echo -e "${GREEN}PASS: Operation log leaked no mock file contents.${NC}"
  else
    echo -e "${RED}FAIL: Operation log leaked file contents.${NC}"
    cat "$log_path"
    exit 1
  fi
else
  exit 1
fi

# A symlinked HOME keeps the default log: confinement compares canonical paths on both sides.
setup_mock_env
ln -s "$MOCK_HOME" "$TEST_ENV_DIR/home_link"
mkdir -p "$MOCK_HOME/.cache/symlog_target"
printf 'old\n' > "$MOCK_HOME/.cache/symlog_target/file.txt"
# shellcheck disable=SC2016  # $HOME is expanded by the cleaner, not here
printf 'safe|Symlog Target|$HOME/.cache/symlog_target|log via symlinked HOME|0||\n' > "$TEST_ENV_DIR/symlog.conf"
symlog_exit=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$TEST_ENV_DIR/home_link" "$CLEANER_SH" --config "$TEST_ENV_DIR/symlog.conf" \
  --clean --force --log < /dev/null > "$TEST_ENV_DIR/symlog.log" 2>&1 || symlog_exit=$?
if [[ "$symlog_exit" -ne 0 ]] || grep -qi 'Refusing to write log outside' "$TEST_ENV_DIR/symlog.log" \
   || ! grep -q "target='Symlog Target'" "$MOCK_HOME/.cache/linux-cleaner/operations.log" 2>/dev/null; then
  echo -e "${RED}FAIL: a symlinked HOME disabled the default operations log.${NC}"
  cat "$TEST_ENV_DIR/symlog.log"
  exit 1
fi
rm -f "$TEST_ENV_DIR/home_link"
echo -e "${GREEN}PASS: a symlinked HOME keeps the default operations log.${NC}"

# (d) Out-of-$HOME log path is refused (no file created outside HOME)
setup_mock_env
outside_log="$OUTSIDE_DIR/should_not_exist.log"
if run_test_case "Log Outside HOME Rejected" 0 "log_outside.log" --config "$TEST_ENV_DIR/test_cleaner.conf" --force --log "$outside_log"; then
  if [[ ! -f "$outside_log" ]] && grep -qi "Refusing to write log outside" "$TEST_ENV_DIR/log_outside.log"; then
    echo -e "${GREEN}PASS: Out-of-HOME log path was refused; no file created.${NC}"
  else
    echo -e "${RED}FAIL: Out-of-HOME log path was not properly refused.${NC}"
    cat "$TEST_ENV_DIR/log_outside.log"
    exit 1
  fi
else
  exit 1
fi

# (b) LINUX_CLEANER_LOG env enables logging without --log
setup_mock_env
env_log_path="$MOCK_HOME/.cache/linux-cleaner/env-ops.log"
env_ec=0
LINUX_CLEANER_LOG="$env_log_path" PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/test_cleaner.conf" --force < /dev/null \
  > "$TEST_ENV_DIR/log_env.log" 2>&1 || env_ec=$?
if [[ $env_ec -ne 0 ]]; then
  echo -e "${RED}FAIL: LINUX_CLEANER_LOG activation run exited $env_ec.${NC}"
  cat "$TEST_ENV_DIR/log_env.log"
  exit 1
fi
if [[ -f "$env_log_path" ]] && grep -q "target='NPM Cache'" "$env_log_path"; then
  echo -e "${GREEN}PASS: LINUX_CLEANER_LOG enabled logging without --log.${NC}"
else
  echo -e "${RED}FAIL: LINUX_CLEANER_LOG did not write the expected log entry.${NC}"
  cat "$env_log_path" 2>/dev/null
  exit 1
fi

# (c) LINUX_CLEANER_LOG tilde expansion resolves under mock HOME
setup_mock_env
tilde_log_path="$MOCK_HOME/.cache/linux-cleaner/tilde-log-test.log"
tilde_ec=0
# shellcheck disable=SC2088  # literal ~ is intentional; cleaner expands it at runtime
LINUX_CLEANER_LOG='~/.cache/linux-cleaner/tilde-log-test.log' PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/test_cleaner.conf" --force < /dev/null \
  > "$TEST_ENV_DIR/log_tilde.log" 2>&1 || tilde_ec=$?
if [[ $tilde_ec -ne 0 ]]; then
  echo -e "${RED}FAIL: LINUX_CLEANER_LOG tilde expansion run exited $tilde_ec.${NC}"
  cat "$TEST_ENV_DIR/log_tilde.log"
  exit 1
fi
if [[ -f "$tilde_log_path" ]] && grep -q "target='NPM Cache'" "$tilde_log_path"; then
  echo -e "${GREEN}PASS: LINUX_CLEANER_LOG tilde path expanded and logged under mock HOME.${NC}"
else
  echo -e "${RED}FAIL: tilde log path was not created at '$tilde_log_path'.${NC}"
  cat "$TEST_ENV_DIR/log_tilde.log"
  exit 1
fi

