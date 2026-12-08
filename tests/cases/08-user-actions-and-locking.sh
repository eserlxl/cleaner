# shellcheck shell=bash
# SPDX-License-Identifier: GPL-3.0-or-later
# shellcheck source=tests/lib/harness.sh
[[ -n "${CLEANER_TEST_HARNESS_LOADED:-}" ]] || source "$(dirname "${BASH_SOURCE[0]}")/../lib/harness.sh"
# User-level prune actions (uv, pnpm, hf): run directly as the user without sudo,
# skip when the binary is absent, block when the process is running, never run in
# dry-run, credit df free-space delta instead of planned du, and keep system
# actions routed through sudo.
echo -e "\n${BOLD}Test Case: User-Level Prune Actions${NC}"

# 1. --clean --force runs each user action with exact argv, zero sudo calls, no "requires root".
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/uv" "$MOCK_HOME/.local/share/pnpm/store" "$MOCK_HOME/.cache/huggingface/hub" "$OUTSIDE_DIR/nix_parent/store"
printf 'uv-entry\n' > "$MOCK_HOME/.cache/uv/entry.bin"
printf 'pnpm-entry\n' > "$MOCK_HOME/.local/share/pnpm/store/entry.bin"
printf 'hf-entry\n' > "$MOCK_HOME/.cache/huggingface/hub/entry.bin"
printf 'nix-entry\n' > "$OUTSIDE_DIR/nix_parent/store/entry.bin"
chmod 555 "$OUTSIDE_DIR/nix_parent"
cat > "$TEST_ENV_DIR/bin/sudo" <<'FAIL_SUDO'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$TEST_ENV_DIR/sudo_unexpected.calls"
exit 1
FAIL_SUDO
chmod +x "$TEST_ENV_DIR/bin/sudo"
cat > "$TEST_ENV_DIR/user_actions.conf" <<EOF
safe|UV Cache|\$HOME/.cache/uv|uv package manager cache (uv cache prune: unreachable entries only)|0|uv|action:uv_cache_prune
safe|PNPM Store|\$HOME/.local/share/pnpm/store|pnpm content-addressable store (pnpm store prune: unreferenced packages only)|0|pnpm|action:pnpm_store_prune
safe|Hugging Face Cache|\$HOME/.cache/huggingface/hub|Hugging Face hub cache (hf cache prune: detached revisions and incomplete downloads only)|0|hf|action:hf_cache_prune
safe|Nix Store|$OUTSIDE_DIR/nix_parent/store|Nix package store (nix-store --gc: unreachable store paths only)|0|nix,nix-build,nix-store|action:nix_store_gc
EOF
export MOCK_USER_ACTION_LOG="$TEST_ENV_DIR/user_action.calls"
: > "$MOCK_USER_ACTION_LOG"
rm -f "$TEST_ENV_DIR/sudo_unexpected.calls"
if ! run_test_case "User Actions Clean Force Without Sudo" 0 "user_actions_clean.log" \
       --config "$TEST_ENV_DIR/user_actions.conf" --clean --force \
   || [[ -e "$TEST_ENV_DIR/sudo_unexpected.calls" ]] \
   || grep -qi "requires root" "$TEST_ENV_DIR/user_actions_clean.log" \
   || grep -qF "[FOUND] UV Cache" "$TEST_ENV_DIR/user_actions_clean.log" \
   || ! cmp -s "$MOCK_USER_ACTION_LOG" <(printf 'uv cache prune --cache-dir %s\npnpm store prune --store-dir %s\nhf cache prune --yes --cache-dir %s\nnix-store --gc\n' \
          "$(realpath "$MOCK_HOME/.cache/uv")" \
          "$(realpath "$MOCK_HOME/.local/share/pnpm/store")" \
          "$(realpath "$MOCK_HOME/.cache/huggingface/hub")") \
   || ! grep -q '^Result: cleaned=4 skipped=0 failed=0 ' "$TEST_ENV_DIR/user_actions_clean.log"; then
  chmod 755 "$OUTSIDE_DIR/nix_parent" 2>/dev/null || true
  echo -e "${RED}FAIL: user actions did not run with exact argv, invoked sudo, or reported requires root.${NC}"
  cat "$TEST_ENV_DIR/user_actions_clean.log" "$MOCK_USER_ACTION_LOG" "$TEST_ENV_DIR/sudo_unexpected.calls" 2>/dev/null || true
  exit 1
fi
chmod 755 "$OUTSIDE_DIR/nix_parent"
unset MOCK_USER_ACTION_LOG
echo -e "${GREEN}PASS: user-level prune actions run with exact argv, zero sudo calls, and no 'requires root'.${NC}"

# Decline every prompt. Both permanent actions must be disclosed before the
# first decision, even when the first interactive target would be quarantined.
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/uv" "$MOCK_HOME/.cache/pnpm"
cat > "$TEST_ENV_DIR/action_consent.conf" <<'EOF'
safe|Plain Cache|$HOME/.cache/aurman|Restorable files|0||
safe|UV Cache|$HOME/.cache/uv|Prune uv cache|0||action:uv_cache_prune
safe|PNPM Store|$HOME/.cache/pnpm|Prune pnpm store|0||action:pnpm_store_prune
safe|Blocked Cache|$HOME/.cache/yarn|Busy cache|0|mock_running_proc|action:hf_cache_prune
EOF
for consent_mode in --clean --interactive; do
  consent_prompt='Do you want to clean all the found items?'
  [[ "$consent_mode" == --interactive ]] && consent_prompt="Clean target 'Plain Cache'"
  run_test_case "Trash Action Warnings Before Consent ($consent_mode)" 0 "action_consent.log" \
    --config "$TEST_ENV_DIR/action_consent.conf" "$consent_mode" --trash --quiet
  consent_output=$(<"$TEST_ENV_DIR/action_consent.log")
  before_consent=${consent_output%%"$consent_prompt"*}
  if [[ "$before_consent" == "$consent_output" || "$before_consent" != *"irreversible deletion"* \
     || "$before_consent" != *"UV Cache (action:uv_cache_prune)"* || "$before_consent" != *"PNPM Store (action:pnpm_store_prune)"* \
     || "$before_consent" == *"Plain Cache"* || "$before_consent" == *"Blocked Cache"* ]]; then
    echo -e "${RED}FAIL: --quiet $consent_mode did not disclose the eligible permanent actions before consent.${NC}"
    printf '%s\n' "$consent_output"
    exit 1
  fi
done
if ! PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --config "$TEST_ENV_DIR/action_consent.conf" --force --trash --json \
     </dev/null > "$TEST_ENV_DIR/action_consent.json" 2> "$TEST_ENV_DIR/action_consent.err" \
   || ! grep -qF 'irreversible deletion' "$TEST_ENV_DIR/action_consent.err" \
   || ! python3 -c 'import json, sys; assert json.load(sys.stdin)["cleaned"] == 3' < "$TEST_ENV_DIR/action_consent.json"; then
  echo -e "${RED}FAIL: trash action warnings must reach stderr and leave the JSON cleanup result readable.${NC}"
  cat "$TEST_ENV_DIR/action_consent.err" "$TEST_ENV_DIR/action_consent.json"
  exit 1
fi
echo -e "${GREEN}PASS: trash cleanup names permanent actions before consent under --quiet and keeps JSON stdout clean.${NC}"

# A user-level action:* row runs as the invoking user, never sudo, even when its
# target path is unreadable to that user (docs/safety.md).
echo -e "\n${BOLD}Test Case: User-Level Action Never Probes Sudo On Unreadable Path${NC}"
setup_mock_env
ua_path="$MOCK_HOME/.cache/ua_unreadable"
mkdir -p "$ua_path"
printf 'x\n' > "$ua_path/f"
chmod 000 "$ua_path"
printf 'safe|UA Prune|%s|user action unreadable|0||action:uv_cache_prune\n' "$ua_path" > "$TEST_ENV_DIR/ua.conf"
printf '#!/usr/bin/env bash\nprintf "uv %%s\\n" "$*" >> "%s/ua_uv.calls"\nexit 0\n' "$TEST_ENV_DIR" > "$TEST_ENV_DIR/bin/uv"
chmod +x "$TEST_ENV_DIR/bin/uv"
: > "$TEST_ENV_DIR/ua_uv.calls"
export MOCK_SUDO_LOG="$TEST_ENV_DIR/ua_sudo.calls"
: > "$MOCK_SUDO_LOG"
ua_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --config "$TEST_ENV_DIR/ua.conf" --force \
  </dev/null >"$TEST_ENV_DIR/ua.log" 2>&1 || ua_ec=$?
unset MOCK_SUDO_LOG
chmod 755 "$ua_path"
rm -f "$TEST_ENV_DIR/bin/uv"
if [[ "$ua_ec" -ne 0 ]] || [[ -s "$TEST_ENV_DIR/ua_sudo.calls" ]] || ! grep -q '^uv ' "$TEST_ENV_DIR/ua_uv.calls"; then
  echo -e "${RED}FAIL: a user-level action on an unreadable path probed sudo or did not run as the user (ec=$ua_ec).${NC}"
  cat "$TEST_ENV_DIR/ua_sudo.calls" "$TEST_ENV_DIR/ua.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: a user-level action on an unreadable path runs as the user without probing sudo.${NC}"

# An interactive run must be able to prompt for sudo: the analysis loop reads its
# rows from a redirected stdin, so the prompt gate uses the run's starting terminal.
# script(1) gives the run a real terminal; without it the check is skipped.
echo -e "\n${BOLD}Test Case: Interactive Run Prompts For Sudo${NC}"
if command -v script > /dev/null 2>&1; then
  setup_mock_env
  st_dir="$OUTSIDE_DIR/sudo_tty_target"
  mkdir -p "$st_dir"
  printf 'x\n' > "$st_dir/f"
  chmod 000 "$st_dir"
  printf 'safe|Sudo TTY|%s|sudo tty prompt|0||\n' "$st_dir" > "$TEST_ENV_DIR/sudo_tty.conf"
  mkdir -p "$TEST_ENV_DIR/sudo_tty_bin"
  cat > "$TEST_ENV_DIR/sudo_tty_bin/sudo" <<'SUDO_TTY_STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${SUDO_TTY_LOG:?}"
case "${1:-}" in
  -n) exit 1 ;;
  -v) exit 0 ;;
esac
[[ "${1:-}" == find || "${1:-}" == test ]] && chmod u+rwx "${SUDO_TTY_UNLOCK:?}"
exec "$@"
SUDO_TTY_STUB
  chmod +x "$TEST_ENV_DIR/sudo_tty_bin/sudo"
  : > "$TEST_ENV_DIR/sudo_tty.calls"
  SUDO_TTY_LOG="$TEST_ENV_DIR/sudo_tty.calls" SUDO_TTY_UNLOCK="$st_dir" PATH="$TEST_ENV_DIR/sudo_tty_bin:$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
    script -q -e -c "\"$CLEANER_SH\" --config \"$TEST_ENV_DIR/sudo_tty.conf\" --force" /dev/null \
    </dev/null >"$TEST_ENV_DIR/sudo_tty.log" 2>&1 || true
  chmod 755 "$st_dir" 2>/dev/null || true
  if ! grep -qx -- '-v' "$TEST_ENV_DIR/sudo_tty.calls" || ! grep -q 'Please authenticate for sudo' "$TEST_ENV_DIR/sudo_tty.log"; then
    echo -e "${RED}FAIL: an interactive run with a root-requiring target never prompted for sudo.${NC}"
    cat "$TEST_ENV_DIR/sudo_tty.calls" "$TEST_ENV_DIR/sudo_tty.log" 2>/dev/null || true
    exit 1
  fi
  : > "$TEST_ENV_DIR/sudo_tty.calls"
  mkdir -p "$st_dir"
  printf 'x\n' > "$st_dir/f"
  chmod 000 "$st_dir"
  SUDO_TTY_LOG="$TEST_ENV_DIR/sudo_tty.calls" SUDO_TTY_UNLOCK="$st_dir" PATH="$TEST_ENV_DIR/sudo_tty_bin:$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
    "$CLEANER_SH" --config "$TEST_ENV_DIR/sudo_tty.conf" --force </dev/null >/dev/null 2>&1 || true
  chmod 755 "$st_dir" 2>/dev/null || true
  if grep -qx -- '-v' "$TEST_ENV_DIR/sudo_tty.calls"; then
    echo -e "${RED}FAIL: a run without a terminal prompted for sudo.${NC}"
    exit 1
  fi
  echo -e "${GREEN}PASS: an interactive run prompts for sudo; a run without a terminal never does.${NC}"
else
  echo -e "${GREEN}PASS (skipped): script(1) is not installed; cannot give the run a terminal.${NC}"
fi

# A CHECK_PROCESSES name that starts with '-' (a login shell is '-bash') is a process
# name, never a pgrep option.
echo -e "\n${BOLD}Test Case: Process Check Name Starting With Dash${NC}"
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/dash_proc_t"
printf 'x\n' > "$MOCK_HOME/.cache/dash_proc_t/f"
printf 'safe|Dash Proc|%s/.cache/dash_proc_t|dash process name|0|-V|\n' "$MOCK_HOME" > "$TEST_ENV_DIR/dash_proc.conf"
# The real pgrep, not the harness stub: the bug is in how pgrep parses its argv.
dash_proc_ec=0
dash_proc_out=$(HOME="$MOCK_HOME" "$CLEANER_SH" --config "$TEST_ENV_DIR/dash_proc.conf" --dry-run </dev/null 2>&1) || dash_proc_ec=$?
if [[ "$dash_proc_ec" -ne 0 ]] || grep -q 'BLOCKED\|process check failed' <<< "$dash_proc_out" \
   || ! grep -q 'Targets: found=1 .* blocked=0 ' <<< "$dash_proc_out"; then
  echo -e "${RED}FAIL: CHECK_PROCESSES '-V' was parsed as a pgrep option.${NC}"
  printf '%s\n' "$dash_proc_out"
  exit 1
fi
echo -e "${GREEN}PASS: a process name starting with '-' is checked literally.${NC}"

# procps can replace a literal tab in both comm and argv when displaying them.
echo -e "\n${BOLD}Test Case: Process Check Matches ASCII Control Bytes${NC}"
setup_mock_env
tab_comm=$'lc\t'"$BASHPID"
tab_arg=$'lc-test\targ-'"$BASHPID"
cp -- "$(command -v sleep)" "$TEST_ENV_DIR/$tab_comm"
for tab_target in comm cmdline invalid; do
  printf 'guarded\n' > "$MOCK_HOME/$tab_target"
done
{
  printf 'safe|Tab Comm|%s/comm|tab in process name|0|%s|\n' "$MOCK_HOME" "$tab_comm"
  printf 'safe|Tab Cmdline|%s/cmdline|tab inside argv0|0|cmdline:^%s 60$|\n' "$MOCK_HOME" "$tab_arg"
  printf 'safe|Invalid Tab Regex|%s/invalid|invalid process pattern|0|cmdline:%s[|\n' "$MOCK_HOME" "$tab_arg"
} > "$TEST_ENV_DIR/tab.conf"
mkdir -p "$TEST_ENV_DIR/tab-bin"
cat > "$TEST_ENV_DIR/tab-bin/cat" <<'TAB_READ_ERROR'
#!/usr/bin/env bash
if [[ "${!#}" == "/proc/$TAB_PID/cmdline" ]]; then
  printf 'partial\0'
  exit 1
fi
exec /bin/cat "$@"
TAB_READ_ERROR
chmod +x "$TEST_ENV_DIR/tab-bin/cat"
(exec -a "$tab_arg" "$TEST_ENV_DIR/$tab_comm" 60) &
tab_pid=$!
for _ in {1..50}; do
  if IFS= read -r tab_seen < "/proc/$tab_pid/comm" && [[ "$tab_seen" == "$tab_comm" ]]; then break; fi
  sleep 0.02
done
tab_rc=0
tab_out=$(LC_ALL=C PATH=/usr/bin:/bin HOME="$MOCK_HOME" "$CLEANER_SH" --config "$TEST_ENV_DIR/tab.conf" --clean --force </dev/null 2>&1) || tab_rc=$?
tab_error_out=$(LC_ALL=C PATH="$TEST_ENV_DIR/tab-bin:/usr/bin:/bin" TAB_PID="$tab_pid" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/tab.conf" --only-target-exact 'Tab Cmdline' --clean --force </dev/null 2>&1) || tab_rc=$?
kill "$tab_pid" 2>/dev/null || true
wait "$tab_pid" 2>/dev/null || true
if [[ "$tab_rc" -ne 0 ]] || ! grep -q "BLOCKED.*Tab Comm.* (pid $tab_pid)$" <<< "$tab_out" \
   || ! grep -q "BLOCKED.*Tab Cmdline.* (pid $tab_pid)$" <<< "$tab_out" \
   || ! grep -q 'SKIP.*Invalid Tab Regex.*process check failed' <<< "$tab_out" \
   || ! grep -q 'SKIP.*Tab Cmdline.*process check failed' <<< "$tab_error_out" \
   || [[ ! -f "$MOCK_HOME/comm" || ! -f "$MOCK_HOME/cmdline" || ! -f "$MOCK_HOME/invalid" ]]; then
  echo -e "${RED}FAIL: tab-bearing process checks did not preserve and report their guarded targets.${NC}"
  printf '%s\n' "$tab_out" "$tab_error_out"
  exit 1
fi
echo -e "${GREEN}PASS: live tab-bearing names and arguments block cleanup, and invalid patterns or incomplete reads preserve the target.${NC}"

# The kernel keeps the first 15 BYTES of a process name: a multibyte name longer
# than that must still block its target, not read as idle and get cleaned.
echo -e "\n${BOLD}Test Case: Process Check Matches A Multibyte Name By Bytes${NC}"
setup_mock_env
mb_locale=""
for mb_try in tr_TR.UTF-8 C.UTF-8; do
  if LC_ALL=C grep -qiE -- "^${mb_try%.UTF-8}\\.utf-?8$" < <(locale -a 2>/dev/null); then mb_locale="$mb_try"; break; fi
done
if [[ -z "$mb_locale" ]]; then
  echo -e "${YELLOW:-}SKIP: no UTF-8 locale installed; the multibyte process name check did not run.${NC}"
else
  mb_name='İndirici_servisi'
  mb_split_name='aaaaaaaaaaaaaaİab'
  mkdir -p "$TEST_ENV_DIR/mb_bin" "$MOCK_HOME/.cache/mb_target" "$MOCK_HOME/.cache/mb_split_target"
  printf 'x\n' > "$MOCK_HOME/.cache/mb_target/f"
  printf 'x\n' > "$MOCK_HOME/.cache/mb_split_target/f"
  cp -- "$(command -v sleep)" "$TEST_ENV_DIR/mb_bin/$mb_name"
  cp -- "$(command -v sleep)" "$TEST_ENV_DIR/mb_bin/$mb_split_name"
  "$TEST_ENV_DIR/mb_bin/$mb_name" 30 &
  mb_pid=$!
  "$TEST_ENV_DIR/mb_bin/$mb_split_name" 30 &
  mb_split_pid=$!
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    [[ -r "/proc/$mb_pid/comm" && -r "/proc/$mb_split_pid/comm" ]] && break
    sleep 0.1
  done
  {
    printf 'safe|MB Proc|%s/.cache/mb_target|multibyte process guard|0|%s|\n' "$MOCK_HOME" "$mb_name"
    printf 'safe|MB Split Proc|%s/.cache/mb_split_target|multibyte mid-char guard|0|%s|\n' "$MOCK_HOME" "$mb_split_name"
  } > "$TEST_ENV_DIR/mb.conf"
  # Real pgrep, not the harness stub: the kernel's truncation is what is under test.
  mb_out=$(LC_ALL="$mb_locale" PATH=/usr/bin:/bin HOME="$MOCK_HOME" "$CLEANER_SH" --config "$TEST_ENV_DIR/mb.conf" --clean --force </dev/null 2>&1) || true
  kill "$mb_pid" "$mb_split_pid" 2>/dev/null || true
  wait "$mb_pid" "$mb_split_pid" 2>/dev/null || true
  if [[ ! -f "$MOCK_HOME/.cache/mb_target/f" ]] || ! grep -q 'BLOCKED.*MB Proc' <<< "$mb_out"; then
    echo -e "${RED}FAIL: a running process with a multibyte name over 15 bytes did not block its target.${NC}"
    printf '%s\n' "$mb_out"
    exit 1
  fi
  if [[ ! -f "$MOCK_HOME/.cache/mb_split_target/f" ]] || ! grep -q 'BLOCKED.*MB Split Proc' <<< "$mb_out"; then
    echo -e "${RED}FAIL: a running process whose name is cut mid-character at byte 15 did not block its target.${NC}"
    printf '%s\n' "$mb_out"
    exit 1
  fi
  echo -e "${GREEN}PASS: multibyte process names (whole-char and mid-char at byte 15) block their targets.${NC}"
fi

# Non-ASCII CHECK_PROCESSES tokens cannot be matched reliably outside a UTF-8
# locale or when containing invalid bytes; fail closed (skip as process check
# failed) while leaving printable ASCII tokens unchanged.
echo -e "\n${BOLD}Test Case: Process Check Fails Closed On Non-ASCII Names Outside UTF-8${NC}"
setup_mock_env
mb_fc_locale=""
for mb_try in tr_TR.UTF-8 C.UTF-8; do
  if LC_ALL=C grep -qiE -- "^${mb_try%.UTF-8}\\.utf-?8$" < <(locale -a 2>/dev/null); then mb_fc_locale="$mb_try"; break; fi
done
mb_fc_name='İndirici_servisi'
mkdir -p "$TEST_ENV_DIR/mb_fc_bin" \
  "$MOCK_HOME/.cache/mb_fc_plain" \
  "$MOCK_HOME/.cache/mb_fc_cmd" \
  "$MOCK_HOME/.cache/mb_fc_ascii" \
  "$MOCK_HOME/.cache/mb_fc_empty"
printf 'x\n' > "$MOCK_HOME/.cache/mb_fc_plain/f"
printf 'x\n' > "$MOCK_HOME/.cache/mb_fc_cmd/f"
printf 'x\n' > "$MOCK_HOME/.cache/mb_fc_ascii/f"
printf 'x\n' > "$MOCK_HOME/.cache/mb_fc_empty/f"
cp -- "$(command -v sleep)" "$TEST_ENV_DIR/mb_fc_bin/$mb_fc_name"
"$TEST_ENV_DIR/mb_fc_bin/$mb_fc_name" 30 &
mb_fc_pid=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do [[ -r "/proc/$mb_fc_pid/comm" ]] && break; sleep 0.1; done
{
  printf 'safe|MB C Plain|%s/.cache/mb_fc_plain|non-ASCII plain under C|0|%s|\n' "$MOCK_HOME" "$mb_fc_name"
  printf 'safe|MB C Cmdline|%s/.cache/mb_fc_cmd|non-ASCII cmdline under C|0|cmdline:/opt/%s/app|\n' "$MOCK_HOME" "$mb_fc_name"
  printf 'safe|MB C ASCII|%s/.cache/mb_fc_ascii|ASCII idle under C|0|no_such_ascii_proc_w12|\n' "$MOCK_HOME"
} > "$TEST_ENV_DIR/mb_fc_c.conf"
mb_fc_c_out=$(LC_ALL=C PATH=/usr/bin:/bin HOME="$MOCK_HOME" "$CLEANER_SH" --config "$TEST_ENV_DIR/mb_fc_c.conf" --clean --force </dev/null 2>&1) || true
printf 'safe|MB Empty Locale|%s/.cache/mb_fc_empty|non-ASCII under empty locale|0|%s|\n' "$MOCK_HOME" "$mb_fc_name" > "$TEST_ENV_DIR/mb_fc_empty.conf"
mb_fc_empty_out=$(env -i PATH=/usr/bin:/bin HOME="$MOCK_HOME" XDG_STATE_HOME="$XDG_STATE_HOME" ${TMPDIR:+"TMPDIR=$TMPDIR"} "$CLEANER_SH" --config "$TEST_ENV_DIR/mb_fc_empty.conf" --clean --force </dev/null 2>&1) || true
if [[ -n "$mb_fc_locale" ]]; then
  mkdir -p "$MOCK_HOME/.cache/mb_fc_sibling"
  printf 'x\n' > "$MOCK_HOME/.cache/mb_fc_sibling/f"
  mb_fc_bad_time="zz_ZZ.UTF-8"
  for mb_bad_try in zz_ZZ.UTF-8 fr_FR.UTF-8 xx_XX.UTF-8; do
    if ! LC_ALL=C grep -qiE -- "^${mb_bad_try%.UTF-8}\\.utf-?8$" < <(locale -a 2>/dev/null); then mb_fc_bad_time="$mb_bad_try"; break; fi
  done
  printf 'safe|MB Sibling Locale|%s/.cache/mb_fc_sibling|non-ASCII under uninstalled LC_TIME|0|%s|\n' "$MOCK_HOME" "$mb_fc_name" > "$TEST_ENV_DIR/mb_fc_sibling.conf"
  mb_fc_sibling_out=$(env -i PATH=/usr/bin:/bin HOME="$MOCK_HOME" XDG_STATE_HOME="$XDG_STATE_HOME" ${TMPDIR:+"TMPDIR=$TMPDIR"} LANG="$mb_fc_locale" LC_TIME="$mb_fc_bad_time" "$CLEANER_SH" --config "$TEST_ENV_DIR/mb_fc_sibling.conf" --clean --force </dev/null 2>&1) || true
fi
kill "$mb_fc_pid" 2>/dev/null || true
wait "$mb_fc_pid" 2>/dev/null || true
if [[ ! -f "$MOCK_HOME/.cache/mb_fc_plain/f" ]] || ! grep -q 'SKIP.*MB C Plain.*process check failed' <<< "$mb_fc_c_out"; then
  echo -e "${RED}FAIL: non-ASCII plain token under LC_ALL=C did not fail closed and keep its target.${NC}"
  printf '%s\n' "$mb_fc_c_out"
  exit 1
fi
if [[ ! -f "$MOCK_HOME/.cache/mb_fc_cmd/f" ]] || ! grep -q 'SKIP.*MB C Cmdline.*process check failed' <<< "$mb_fc_c_out"; then
  echo -e "${RED}FAIL: non-ASCII cmdline token under LC_ALL=C did not fail closed and keep its target.${NC}"
  printf '%s\n' "$mb_fc_c_out"
  exit 1
fi
if [[ -e "$MOCK_HOME/.cache/mb_fc_ascii/f" ]]; then
  echo -e "${RED}FAIL: idle ASCII token under LC_ALL=C was not cleaned normally.${NC}"
  printf '%s\n' "$mb_fc_c_out"
  exit 1
fi
if [[ ! -f "$MOCK_HOME/.cache/mb_fc_empty/f" ]] || ! grep -q 'SKIP.*MB Empty Locale.*process check failed' <<< "$mb_fc_empty_out"; then
  echo -e "${RED}FAIL: non-ASCII plain token under empty locale did not fail closed and keep its target.${NC}"
  printf '%s\n' "$mb_fc_empty_out"
  exit 1
fi
if [[ -z "$mb_fc_locale" ]]; then
  echo -e "${YELLOW:-}SKIP: no UTF-8 locale installed; UTF-8-locale non-ASCII process checks did not run.${NC}"
else
  mkdir -p \
    "$MOCK_HOME/.cache/mb_fc_tab" \
    "$MOCK_HOME/.cache/mb_fc_bad_plain" \
    "$MOCK_HOME/.cache/mb_fc_bad_iso" \
    "$MOCK_HOME/.cache/mb_fc_bad_cmd"
  printf 'x\n' > "$MOCK_HOME/.cache/mb_fc_tab/f"
  printf 'x\n' > "$MOCK_HOME/.cache/mb_fc_bad_plain/f"
  printf 'x\n' > "$MOCK_HOME/.cache/mb_fc_bad_iso/f"
  printf 'x\n' > "$MOCK_HOME/.cache/mb_fc_bad_cmd/f"
  if [[ ! -f "$MOCK_HOME/.cache/mb_fc_sibling/f" ]] || ! grep -q 'BLOCKED.*MB Sibling Locale' <<< "$mb_fc_sibling_out"; then
    echo -e "${RED}FAIL: running multibyte process did not block its target under LANG=$mb_fc_locale LC_TIME=$mb_fc_bad_time.${NC}"
    printf '%s\n' "$mb_fc_sibling_out"
    exit 1
  fi
  mb_fc_tab_arg="/opt/${mb_fc_name}"$'\t'"dír/$BASHPID/app"
  mb_fc_tab_pattern="/opt/${mb_fc_name}"$'\t'"d[[:alpha:]]r/$BASHPID/app"
  python3 -c 'import time; time.sleep(30)' "$mb_fc_tab_arg" &
  mb_fc_tab_pid=$!
  for _ in 1 2 3 4 5 6 7 8 9 10; do [[ -r "/proc/$mb_fc_tab_pid/cmdline" ]] && break; sleep 0.1; done
  printf 'safe|MB Tab Cmdline|%s/.cache/mb_fc_tab|non-ASCII tab in cmdline|0|cmdline:%s|\n' "$MOCK_HOME" "$mb_fc_tab_pattern" > "$TEST_ENV_DIR/mb_fc_tab.conf"
  mb_fc_tab_out=$(LC_ALL="$mb_fc_locale" PATH=/usr/bin:/bin HOME="$MOCK_HOME" "$CLEANER_SH" --config "$TEST_ENV_DIR/mb_fc_tab.conf" --clean --force </dev/null 2>&1) || true
  kill "$mb_fc_tab_pid" 2>/dev/null || true
  wait "$mb_fc_tab_pid" 2>/dev/null || true
  if [[ ! -f "$MOCK_HOME/.cache/mb_fc_tab/f" ]] || ! grep -q "BLOCKED.*MB Tab Cmdline.* (pid $mb_fc_tab_pid)$" <<< "$mb_fc_tab_out"; then
    echo -e "${RED}FAIL: the live non-ASCII argument containing a tab did not block cleanup of its target.${NC}"
    printf '%s\n' "$mb_fc_tab_out"
    exit 1
  fi
  {
    printf 'safe|Bad UTF8 Plain|%s/.cache/mb_fc_bad_plain|invalid UTF-8 plain|0|node\377|\n' "$MOCK_HOME"
    printf 'safe|Bad ISO Plain|%s/.cache/mb_fc_bad_iso|ISO-8859-9 bytes in UTF-8|0|\335ndirici|\n' "$MOCK_HOME"
    printf 'safe|Bad UTF8 Cmdline|%s/.cache/mb_fc_bad_cmd|invalid UTF-8 cmdline|0|cmdline:/opt/dir\377/app|\n' "$MOCK_HOME"
  } > "$TEST_ENV_DIR/mb_fc_bad.conf"
  mb_fc_bad_out=$(LC_ALL="$mb_fc_locale" PATH=/usr/bin:/bin HOME="$MOCK_HOME" "$CLEANER_SH" --config "$TEST_ENV_DIR/mb_fc_bad.conf" --clean --force </dev/null 2>&1) || true
  if [[ ! -f "$MOCK_HOME/.cache/mb_fc_bad_plain/f" ]] || ! grep -q 'SKIP.*Bad UTF8 Plain.*process check failed' <<< "$mb_fc_bad_out" \
     || [[ ! -f "$MOCK_HOME/.cache/mb_fc_bad_iso/f" ]] || ! grep -q 'SKIP.*Bad ISO Plain.*process check failed' <<< "$mb_fc_bad_out" \
     || [[ ! -f "$MOCK_HOME/.cache/mb_fc_bad_cmd/f" ]] || ! grep -q 'SKIP.*Bad UTF8 Cmdline.*process check failed' <<< "$mb_fc_bad_out"; then
    echo -e "${RED}FAIL: invalid-UTF-8 CHECK_PROCESSES tokens under UTF-8 locale did not fail closed.${NC}"
    printf '%s\n' "$mb_fc_bad_out"
    exit 1
  fi
  echo -e "${GREEN}PASS: non-ASCII tokens outside UTF-8 and invalid-UTF-8 tokens fail closed while ASCII tokens behave normally.${NC}"
fi

# A config row with fields but an empty risk level is a mistake, not a comment: it
# must fail validation instead of being dropped without a word.
echo -e "\n${BOLD}Test Case: Config Row With Empty Risk Fails Validation${NC}"
setup_mock_env
printf 'safe|Keep|%s/.cache/npm|keep|0||\n|NPM Cache|/tmp/npm|missing risk|0||\n' "$MOCK_HOME" > "$TEST_ENV_DIR/empty_risk.conf"
er_ec=0
HOME="$MOCK_HOME" "$CLEANER_SH" --config "$TEST_ENV_DIR/empty_risk.conf" --check-config </dev/null >"$TEST_ENV_DIR/empty_risk.log" 2>&1 || er_ec=$?
if [[ "$er_ec" -ne 1 ]] || ! grep -q "empty_risk.conf:2: Error: Unknown risk level ''" "$TEST_ENV_DIR/empty_risk.log"; then
  echo -e "${RED}FAIL: a row with an empty risk level was not rejected (ec=$er_ec).${NC}"
  cat "$TEST_ENV_DIR/empty_risk.log"
  exit 1
fi
echo -e "${GREEN}PASS: a config row with an empty risk level fails validation with its line.${NC}"

# --exclude made only of separators or blanks excludes nothing, so it must not switch
# a target to file-by-file mode (which leaves the target directory behind).
echo -e "\n${BOLD}Test Case: Empty Exclude Pattern List Excludes Nothing${NC}"
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/empty_ex/sub"
printf 'x\n' > "$MOCK_HOME/.cache/empty_ex/sub/f"
printf 'safe|Empty Ex|%s/.cache/empty_ex|empty exclude|0||\n' "$MOCK_HOME" > "$TEST_ENV_DIR/empty_ex.conf"
ee_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --config "$TEST_ENV_DIR/empty_ex.conf" --force --exclude ', ,' \
  </dev/null >"$TEST_ENV_DIR/empty_ex.log" 2>&1 || ee_ec=$?
if [[ "$ee_ec" -ne 0 || -e "$MOCK_HOME/.cache/empty_ex" ]]; then
  echo -e "${RED}FAIL: an empty --exclude list changed how the target was cleaned (ec=$ee_ec).${NC}"
  cat "$TEST_ENV_DIR/empty_ex.log"
  exit 1
fi
echo -e "${GREEN}PASS: an --exclude list of only separators cleans the target like no --exclude.${NC}"

# A trailing slash on XDG_CONFIG_HOME must not let --init-config follow a symlinked
# parent that the same path without the slash is refused for.
echo -e "\n${BOLD}Test Case: Init Config Refuses A Symlinked XDG Parent With Trailing Slash${NC}"
setup_mock_env
icx_real="$TEST_ENV_DIR/icx_real"
mkdir -p "$icx_real"
ln -sfn "$icx_real" "$TEST_ENV_DIR/icx_link"
icx_ec=0
HOME="$MOCK_HOME" XDG_CONFIG_HOME="$TEST_ENV_DIR/icx_link/" "$CLEANER_SH" --init-config -c "$SCRIPT_DIR/cleaner.conf" </dev/null >"$TEST_ENV_DIR/icx.log" 2>&1 || icx_ec=$?
if [[ "$icx_ec" -ne 1 || -e "$icx_real/linux-cleaner" ]] || ! grep -q 'is a symlink' "$TEST_ENV_DIR/icx.log"; then
  echo -e "${RED}FAIL: --init-config followed a symlinked XDG_CONFIG_HOME given with a trailing slash (ec=$icx_ec).${NC}"
  cat "$TEST_ENV_DIR/icx.log"; ls -la "$icx_real"
  exit 1
fi
echo -e "${GREEN}PASS: --init-config refuses a symlinked XDG_CONFIG_HOME even with a trailing slash.${NC}"

# A regular file where the quarantine directory belongs breaks quarantine moves and
# metrics, so --doctor must warn instead of reporting zero sessions.
echo -e "\n${BOLD}Test Case: Doctor Warns On A Non-Directory Quarantine Path${NC}"
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/linux-cleaner"
rm -rf "$MOCK_HOME/.cache/linux-cleaner/quarantine"
: > "$MOCK_HOME/.cache/linux-cleaner/quarantine"
dnq_ec=0
dnq_json=$(PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --doctor --strict --json </dev/null 2>/dev/null) || dnq_ec=$?
rm -f "$MOCK_HOME/.cache/linux-cleaner/quarantine"
if [[ "$dnq_ec" -ne 1 ]] || ! python3 -c 'import json,sys; q=json.loads(sys.argv[1])["quarantine"]; assert q["status"]=="unreadable" and q["session_count"] is None, q' "$dnq_json"; then
  echo -e "${RED}FAIL: --doctor --strict accepted a regular file as the quarantine directory (ec=$dnq_ec).${NC}"
  printf '%s\n' "$dnq_json"
  exit 1
fi
echo -e "${GREEN}PASS: --doctor flags a non-directory quarantine path.${NC}"

# Counters with leading zeros (a hand-edited report) are not JSON numbers: --report
# --json must stay valid JSON and --check-health must not call it healthy.
echo -e "\n${BOLD}Test Case: Report JSON Rejects Leading-Zero Counters${NC}"
setup_mock_env
mkdir -p "$XDG_STATE_HOME/linux-cleaner"
printf 'Saved: %s\nPlan: mode=clean\n\nResult: cleaned=01 skipped=00 failed=00 elapsed=02s\n' "$(date '+%Y-%m-%dT%H:%M:%S')" > "$XDG_STATE_HOME/linux-cleaner/last-report.txt"
rlz_json=$(HOME="$MOCK_HOME" "$CLEANER_SH" --report --json </dev/null 2>/dev/null) || true
rlz_ec=0
HOME="$MOCK_HOME" "$CLEANER_SH" --report --check-health 60 </dev/null >/dev/null 2>&1 || rlz_ec=$?
rm -f "$XDG_STATE_HOME/linux-cleaner/last-report.txt"
if [[ "$rlz_ec" -ne 1 ]] || ! python3 -c 'import json,sys; d=json.loads(sys.argv[1]); assert d["cleaned"] is None, d' "$rlz_json"; then
  echo -e "${RED}FAIL: a leading-zero report produced invalid JSON or passed --check-health (ec=$rlz_ec).${NC}"
  printf '%s\n' "$rlz_json"
  exit 1
fi
echo -e "${GREEN}PASS: --report --json stays valid and --check-health fails on leading-zero counters.${NC}"

# filter:cxx_build must never take a folder of project checkouts for build output:
# a marker beside a CMakeLists.txt, or any .git within two levels, means source.
echo -e "\n${BOLD}Test Case: Cxx Build Filter Spares Folders Of Checkouts${NC}"
setup_mock_env
cxb="$MOCK_HOME/cxb"
# "**" spans at least one component, so each candidate sits one level below $cxb.
mkdir -p "$cxb/w/builds/app" "$cxb/w/builds2/mk/.git" "$cxb/w/build-own/.git" "$cxb/proj/build/Debug"
# build-own holds its own .git that git cannot count (as when git is missing or the
# run is root): the filter itself must refuse it, not leave it to the git check.
printf 'x\n' > "$cxb/w/build-own/CMakeCache.txt"
printf 'project(x)\n' > "$cxb/w/builds/app/CMakeLists.txt"
printf '[]\n' > "$cxb/w/builds/app/compile_commands.json"
printf '[]\n' > "$cxb/w/builds2/mk/compile_commands.json"
printf 'x\n' > "$cxb/proj/build/Debug/CMakeCache.txt"
find "$cxb" -exec touch -h -d '30 days ago' {} +
printf 'safe|Cxx Build|%s/**/build*|cxx build|14||filter:cxx_build\n' "$cxb" > "$TEST_ENV_DIR/cxb.conf"
cxb_out=$(PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --config "$TEST_ENV_DIR/cxb.conf" --dry-run --show-matches </dev/null 2>&1) || true
if grep -qF "$cxb/w/builds" <<< "$cxb_out" || grep -qF "$cxb/w/build-own" <<< "$cxb_out" \
   || ! grep -qF "$cxb/proj/build" <<< "$cxb_out"; then
  echo -e "${RED}FAIL: filter:cxx_build matched a folder of checkouts or missed a real build tree.${NC}"
  printf '%s\n' "$cxb_out"
  exit 1
fi
echo -e "${GREEN}PASS: filter:cxx_build spares folders of checkouts and still finds a multi-config build tree.${NC}"

# Repository metadata is never a cleanup target: a .git directory or file, a path
# inside one, or a bare repository.
echo -e "\n${BOLD}Test Case: Git Repository Metadata Is Refused${NC}"
setup_mock_env
grm="$MOCK_HOME/grm"
mkdir -p "$grm/repo"
git -C "$grm/repo" init -q
printf 'a\n' > "$grm/repo/f"
git -C "$grm/repo" add f
git -C "$grm/repo" -c user.email=t@t -c user.name=t commit -qm init
git init -q --bare "$grm/bare.git"
printf 'safe|G Dir|%s/repo/.git|g|0||\nsafe|G Obj|%s/repo/.git/objects|g|0||\nsafe|G Bare|%s/bare.git|g|0||\n' "$grm" "$grm" "$grm" > "$TEST_ENV_DIR/grm.conf"
grm_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --config "$TEST_ENV_DIR/grm.conf" --force </dev/null >"$TEST_ENV_DIR/grm.log" 2>&1 || grm_ec=$?
grm_bare_reason="'$grm/bare.git' is git repository metadata."
if [[ "$EUID" -eq 0 ]]; then
  grm_bare_reason='git-tracked check failed.'
fi
if [[ "$grm_ec" -ne 0 || ! -d "$grm/repo/.git/objects" || ! -d "$grm/bare.git/objects" ]] \
   || [[ "$(grep -cF '[SKIP]' "$TEST_ENV_DIR/grm.log")" -ne 3 ]] \
   || ! grep -qF "[SKIP] G Dir: skipped: '$grm/repo/.git' is git repository metadata." "$TEST_ENV_DIR/grm.log" \
   || ! grep -qF "[SKIP] G Obj: skipped: '$grm/repo/.git/objects' is git repository metadata." "$TEST_ENV_DIR/grm.log" \
   || ! grep -qF "[SKIP] G Bare: skipped: $grm_bare_reason" "$TEST_ENV_DIR/grm.log"; then
  echo -e "${RED}FAIL: git repository metadata was cleaned or not refused (ec=$grm_ec).${NC}"
  cat "$TEST_ENV_DIR/grm.log"
  exit 1
fi
# The name check holds where git cannot answer (root, no git, a corrupt config).
mkdir -p "$TEST_ENV_DIR/grm_gitfail"
printf '#!/usr/bin/env bash\nexit 128\n' > "$TEST_ENV_DIR/grm_gitfail/git"
chmod +x "$TEST_ENV_DIR/grm_gitfail/git"
printf 'safe|G Obj|%s/repo/.git/objects|g|0||\n' "$grm" > "$TEST_ENV_DIR/grm_nogit.conf"
PATH="$TEST_ENV_DIR/grm_gitfail:$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --config "$TEST_ENV_DIR/grm_nogit.conf" --force </dev/null >"$TEST_ENV_DIR/grm_nogit.log" 2>&1 || true
if [[ ! -d "$grm/repo/.git/objects" ]] || ! grep -q 'is git repository metadata' "$TEST_ENV_DIR/grm_nogit.log"; then
  echo -e "${RED}FAIL: a path inside .git was cleaned when git could not answer.${NC}"
  cat "$TEST_ENV_DIR/grm_nogit.log"
  exit 1
fi
# Nor may an unreadable .git skip the name check and fall to the sudo path.
mkdir -p "$grm/locked/.git/objects"
chmod 000 "$grm/locked/.git"
printf 'safe|G Locked|%s/locked/.git|g|0||\n' "$grm" > "$TEST_ENV_DIR/grm_locked.conf"
grm_locked_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --config "$TEST_ENV_DIR/grm_locked.conf" --dry-run --no-sudo --exit-code </dev/null >"$TEST_ENV_DIR/grm_locked.log" 2>&1 || grm_locked_ec=$?
chmod 755 "$grm/locked/.git"
# A .git under an unsearchable parent, and a real run: refused by name, never
# reported as needing root.
mkdir -p "$grm/lockedp/.git"
chmod 000 "$grm/lockedp"
printf 'safe|G LockedP|%s/lockedp/.git|g|0||\n' "$grm" >> "$TEST_ENV_DIR/grm_locked.conf"
chmod 000 "$grm/locked/.git"
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --config "$TEST_ENV_DIR/grm_locked.conf" --dry-run --no-sudo --exit-code </dev/null >>"$TEST_ENV_DIR/grm_locked.log" 2>&1 || grm_locked_ec=$?
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --config "$TEST_ENV_DIR/grm_locked.conf" --clean --force --no-sudo </dev/null >"$TEST_ENV_DIR/grm_locked_real.log" 2>&1 || grm_locked_ec=$?
chmod 755 "$grm/locked/.git" "$grm/lockedp"
if [[ "$(grep -c 'is git repository metadata' "$TEST_ENV_DIR/grm_locked_real.log")" -ne 2 ]] \
   || grep -qi 'requires root' "$TEST_ENV_DIR/grm_locked_real.log" "$TEST_ENV_DIR/grm_locked.log"; then
  grm_locked_ec=99
fi
if [[ "$grm_locked_ec" -ne 0 ]] || ! grep -q 'is git repository metadata' "$TEST_ENV_DIR/grm_locked.log"; then
  echo -e "${RED}FAIL: an unreadable .git was not refused as git repository metadata (ec=$grm_locked_ec).${NC}"
  cat "$TEST_ENV_DIR/grm_locked.log" "$TEST_ENV_DIR/grm_locked_real.log"
  exit 1
fi
echo -e "${GREEN}PASS: .git directories, paths inside them and bare repositories are refused, with or without git.${NC}"

# The symlink refusal looks past trailing "." and "..": "link/." is the link's target
# and "link/.." that target's parent.
echo -e "\n${BOLD}Test Case: Symlink Refusal Sees Through Trailing Dot Components${NC}"
setup_mock_env
sdc="$MOCK_HOME/sdc"
mkdir -p "$sdc/victim/sub"
printf 'keep\n' > "$sdc/victim/sub/f"
ln -sfn "$sdc/victim/sub" "$sdc/link"
printf 'safe|S Dot|%s/link/.|d|0||\nsafe|S DotDot|%s/link/..|d|0||\n' "$sdc" "$sdc" > "$TEST_ENV_DIR/sdc.conf"
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --config "$TEST_ENV_DIR/sdc.conf" --force </dev/null >"$TEST_ENV_DIR/sdc.log" 2>&1 || true
if [[ ! -f "$sdc/victim/sub/f" ]] || [[ "$(grep -c '\[SYMLINK\]' "$TEST_ENV_DIR/sdc.log")" -ne 2 ]]; then
  echo -e "${RED}FAIL: a target ending in /. or /.. behind a symlink was cleaned.${NC}"
  cat "$TEST_ENV_DIR/sdc.log"
  exit 1
fi
echo -e "${GREEN}PASS: link/. and link/.. are refused like the symlink itself.${NC}"

# A "--log" path whose ".." follows a missing directory fails resolution, warns,
# creates nothing outside HOME, and writes no log; a resolvable ".." path still
# writes and rotates through its resolved path inside HOME.
echo -e "\n${BOLD}Test Case: Log Path Creates Nothing Outside HOME${NC}"
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/logp_t"
printf 'x\n' > "$MOCK_HOME/.cache/logp_t/f"
printf 'safe|LogP|%s/.cache/logp_t|log path|0||\n' "$MOCK_HOME" > "$TEST_ENV_DIR/logp.conf"
logp_out="$TEST_ENV_DIR/logp_outside"
logp_missing_out=$(PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --config "$TEST_ENV_DIR/logp.conf" --force \
  --log "$logp_out/../mock_home/logp.log" </dev/null 2>&1) || true
if [[ -e "$logp_out" || -e "$MOCK_HOME/logp.log" ]] \
   || ! grep -qF "Warning: could not resolve log path; logging disabled." <<< "$logp_missing_out"; then
  echo -e "${RED}FAIL: --log through a missing directory did not disable logging cleanly or created files.${NC}"
  printf '%s\n' "$logp_missing_out"
  exit 1
fi
# A resolvable path with ".." through an existing directory still writes and rotates inside HOME.
logp_existing="$TEST_ENV_DIR/logp_existing"
mkdir -p "$logp_existing" "$MOCK_HOME/.cache/logp_t"
printf 'x\n' > "$MOCK_HOME/.cache/logp_t/f"
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --config "$TEST_ENV_DIR/logp.conf" --force \
  --log "$logp_existing/../mock_home/logp_rot.log" </dev/null >/dev/null 2>&1 || true
mkdir -p "$MOCK_HOME/.cache/logp_t"
printf 'x\n' > "$MOCK_HOME/.cache/logp_t/f"
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --config "$TEST_ENV_DIR/logp.conf" --force \
  --log "$logp_existing/../mock_home/logp_rot.log" --log-max-size 1 </dev/null >/dev/null 2>&1 || true
if [[ ! -s "$MOCK_HOME/logp_rot.log" || ! -s "$MOCK_HOME/logp_rot.log.1" ]]; then
  echo -e "${RED}FAIL: resolvable --log with '..' did not write and rotate inside HOME.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --log through missing '..' warns and creates nothing; resolvable '..' writes and rotates inside HOME.${NC}"








# 2. Missing binary skips its row cleanly (no failure, exits 0, no sudo calls).
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/uv" "$MOCK_HOME/.local/share/pnpm/store" "$MOCK_HOME/.cache/huggingface/hub" "$OUTSIDE_DIR/nix/store"
user_missing_bin="$TEST_ENV_DIR/user_missing_bin"
mkdir -p "$user_missing_bin"
for tool in bash basename cat dirname realpath sed du df awk tr id sort find stat date rm mv mktemp; do
  ln -s "$(command -v "$tool")" "$user_missing_bin/$tool"
done
# The mock pgrep keeps a real uv/hf process on the host from blocking these rows.
ln -s "$TEST_ENV_DIR/bin/pgrep" "$user_missing_bin/pgrep"
ln -s "$TEST_ENV_DIR/bin/uv" "$user_missing_bin/uv"
ln -s "$TEST_ENV_DIR/bin/hf" "$user_missing_bin/hf"
# pnpm and nix-store intentionally omitted from user_missing_bin
cat > "$user_missing_bin/sudo" <<'FAIL_SUDO2'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$TEST_ENV_DIR/sudo_missing_unexpected.calls"
exit 1
FAIL_SUDO2
chmod +x "$user_missing_bin/sudo"
cat > "$TEST_ENV_DIR/user_actions.conf" <<EOF
safe|UV Cache|\$HOME/.cache/uv|uv package manager cache (uv cache prune: unreachable entries only)|0|uv|action:uv_cache_prune
safe|PNPM Store|\$HOME/.local/share/pnpm/store|pnpm content-addressable store (pnpm store prune: unreferenced packages only)|0|pnpm|action:pnpm_store_prune
safe|Hugging Face Cache|\$HOME/.cache/huggingface/hub|Hugging Face hub cache (hf cache prune: detached revisions and incomplete downloads only)|0|hf|action:hf_cache_prune
safe|Nix Store|$OUTSIDE_DIR/nix/store|Nix package store (nix-store --gc: unreachable store paths only)|0|nix,nix-build,nix-store|action:nix_store_gc
EOF
export MOCK_USER_ACTION_LOG="$TEST_ENV_DIR/user_missing.calls"
: > "$MOCK_USER_ACTION_LOG"
echo -e "\n${BOLD}Test Case: User Actions Missing Binary Skips Cleanly${NC}"
missing_ec=0
PATH="$user_missing_bin" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/user_actions.conf" --clean --force \
  < /dev/null > "$TEST_ENV_DIR/user_actions_missing.log" 2>&1 || missing_ec=$?
unset MOCK_USER_ACTION_LOG
if [[ "$missing_ec" -ne 0 ]] \
   || [[ -e "$TEST_ENV_DIR/sudo_missing_unexpected.calls" ]] \
   || ! grep -q "PNPM Store: skipped: 'pnpm' not available on this platform." "$TEST_ENV_DIR/user_actions_missing.log" \
   || ! grep -q "Nix Store: skipped: 'nix-store' not available on this platform." "$TEST_ENV_DIR/user_actions_missing.log" \
   || ! cmp -s "$TEST_ENV_DIR/user_missing.calls" <(printf 'uv cache prune --cache-dir %s\nhf cache prune --yes --cache-dir %s\n' \
          "$(realpath "$MOCK_HOME/.cache/uv")" \
          "$(realpath "$MOCK_HOME/.cache/huggingface/hub")") \
   || ! grep -q '^Result: cleaned=2 skipped=2 failed=0 ' "$TEST_ENV_DIR/user_actions_missing.log"; then
  echo -e "${RED}FAIL: missing user-action binary did not skip cleanly (ec=$missing_ec).${NC}"
  cat "$TEST_ENV_DIR/user_actions_missing.log" "$TEST_ENV_DIR/user_missing.calls" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: a missing user-action binary skips its row cleanly and exits 0.${NC}"

# 3. A running process of that name blocks the row via CHECK_PROCESSES.
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/uv" "$MOCK_HOME/.local/share/pnpm/store" "$MOCK_HOME/.cache/huggingface/hub"
cat > "$TEST_ENV_DIR/bin/pgrep" <<'PGREP_UV'
#!/usr/bin/env bash
[[ "${1:-}" == "-x" && "${2:-}" == "--" ]] && set -- "$1" "${@:3}"
if [[ "$1" == "-x" && "$2" == "uv" ]]; then
  exit 0
fi
exit 1
PGREP_UV
chmod +x "$TEST_ENV_DIR/bin/pgrep"
cat > "$TEST_ENV_DIR/user_actions.conf" <<'EOF'
safe|UV Cache|$HOME/.cache/uv|uv package manager cache (uv cache prune: unreachable entries only)|0|uv|action:uv_cache_prune
safe|PNPM Store|$HOME/.local/share/pnpm/store|pnpm content-addressable store (pnpm store prune: unreferenced packages only)|0|pnpm|action:pnpm_store_prune
safe|Hugging Face Cache|$HOME/.cache/huggingface/hub|Hugging Face hub cache (hf cache prune: detached revisions and incomplete downloads only)|0|hf|action:hf_cache_prune
EOF
export MOCK_USER_ACTION_LOG="$TEST_ENV_DIR/user_blocked.calls"
: > "$MOCK_USER_ACTION_LOG"
if ! run_test_case "User Actions Blocked By Running Process" 0 "user_actions_blocked.log" \
       --config "$TEST_ENV_DIR/user_actions.conf" --clean --force \
   || ! grep -q "BLOCKED.*UV Cache: Skip cleanup because process 'uv' is active." "$TEST_ENV_DIR/user_actions_blocked.log" \
   || ! cmp -s "$MOCK_USER_ACTION_LOG" <(printf 'pnpm store prune --store-dir %s\nhf cache prune --yes --cache-dir %s\n' \
          "$(realpath "$MOCK_HOME/.local/share/pnpm/store")" \
          "$(realpath "$MOCK_HOME/.cache/huggingface/hub")") \
   || ! grep -q '^Targets: found=2 .* blocked=1 ' "$TEST_ENV_DIR/user_actions_blocked.log"; then
  echo -e "${RED}FAIL: running 'uv' process did not block UV Cache row.${NC}"
  cat "$TEST_ENV_DIR/user_actions_blocked.log" "$MOCK_USER_ACTION_LOG" 2>/dev/null || true
  exit 1
fi
unset MOCK_USER_ACTION_LOG
echo -e "${GREEN}PASS: running process blocks its user-action row while siblings still run.${NC}"

# A process idle at analysis and active before this target is cleaned must block it.
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/late-proc"
printf 'keep-me\n' > "$MOCK_HOME/.cache/late-proc/cache.txt"
cat > "$TEST_ENV_DIR/late_proc.conf" <<'EOF'
safe|Late Process|$HOME/.cache/late-proc|cache whose process starts after analysis|0|late_proc|
EOF
cat > "$TEST_ENV_DIR/bin/pgrep" <<'EOF'
#!/usr/bin/env bash
count_file="$TEST_ENV_DIR/pgrep_late_calls"
count=0
if [[ -f "$count_file" ]]; then
  count=$(cat "$count_file")
fi
count=$((count + 1))
printf '%s\n' "$count" > "$count_file"
if [[ "$count" -eq 1 ]]; then
  exit 1
fi
printf '%s\n' 12345 67890
exit 0
EOF
chmod +x "$TEST_ENV_DIR/bin/pgrep"
if run_test_case "Process Started After Analysis Blocks Cleanup" 0 "late_proc.log" \
     --config "$TEST_ENV_DIR/late_proc.conf" --clean --force; then
  late_block=$(grep -n 'BLOCKED' "$TEST_ENV_DIR/late_proc.log" | head -1 | cut -d: -f1) || true
  late_start=$(grep -n 'Starting cleanup' "$TEST_ENV_DIR/late_proc.log" | head -1 | cut -d: -f1) || true
  if [[ -n "$late_block" && -n "$late_start" && "$late_start" -lt "$late_block" ]] \
     && grep -q "BLOCKED.*Late Process: Skip cleanup because process 'late_proc' is active.* (pid 12345)$" "$TEST_ENV_DIR/late_proc.log" \
     && grep -q '^Result: cleaned=0 skipped=1 failed=0 ' "$TEST_ENV_DIR/late_proc.log" \
     && [[ -f "$MOCK_HOME/.cache/late-proc/cache.txt" ]]; then
    echo -e "${GREEN}PASS: a process that starts after analysis blocks cleanup and leaves the cache in place.${NC}"
  else
    echo -e "${RED}FAIL: late process did not block cleanup.${NC}"
    cat "$TEST_ENV_DIR/late_proc.log"
    exit 1
  fi
else
  exit 1
fi

# A process check that passes at analysis and fails (exit 2) at execution must skip the target.
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/late-proc-err"
printf 'keep-me\n' > "$MOCK_HOME/.cache/late-proc-err/cache.txt"
cat > "$TEST_ENV_DIR/late_proc_err.conf" <<'EOF'
safe|Late Process Error|$HOME/.cache/late-proc-err|cache whose process check fails at execution|0|late_proc|
EOF
cat > "$TEST_ENV_DIR/bin/pgrep" <<'EOF'
#!/usr/bin/env bash
count_file="$TEST_ENV_DIR/pgrep_late_err_calls"
count=0
if [[ -f "$count_file" ]]; then
  count=$(cat "$count_file")
fi
count=$((count + 1))
printf '%s\n' "$count" > "$count_file"
if [[ "$count" -eq 1 ]]; then
  exit 1
fi
exit 2
EOF
chmod +x "$TEST_ENV_DIR/bin/pgrep"
if run_test_case "Runtime Process Check Failure Skips The Target" 0 "late_proc_err.log" \
     --config "$TEST_ENV_DIR/late_proc_err.conf" --clean --force; then
  late_err_skip=$(grep -nE '\[[^]]*SKIP[^]]*\].*process check failed' "$TEST_ENV_DIR/late_proc_err.log" | head -1 | cut -d: -f1) || true
  late_err_start=$(grep -n 'Starting cleanup' "$TEST_ENV_DIR/late_proc_err.log" | head -1 | cut -d: -f1) || true
  if [[ -n "$late_err_skip" && -n "$late_err_start" && "$late_err_start" -lt "$late_err_skip" ]] \
     && grep -qE '\[[^]]*SKIP[^]]*\] Late Process Error: skipped: process check failed for '\''late_proc'\''\.$' "$TEST_ENV_DIR/late_proc_err.log" \
     && grep -q '^Result: cleaned=0 skipped=1 failed=0 ' "$TEST_ENV_DIR/late_proc_err.log" \
     && [[ -f "$MOCK_HOME/.cache/late-proc-err/cache.txt" ]]; then
    echo -e "${GREEN}PASS: runtime process check failure skips the target and leaves it in place.${NC}"
  else
    echo -e "${RED}FAIL: runtime process check failure did not skip the target.${NC}"
    cat "$TEST_ENV_DIR/late_proc_err.log"
    exit 1
  fi
else
  exit 1
fi

# The size planned before the process started is the result report's in-use total.
setup_mock_env
mkdir -p "$MOCK_HOME/.cache"
truncate -s 2M "$MOCK_HOME/.cache/late-in-use.bin"
cat > "$TEST_ENV_DIR/late_in_use.conf" <<'EOF'
safe|Late In Use|$HOME/.cache/late-in-use.bin|cache whose process starts after analysis|0|late_proc|
EOF
cat > "$TEST_ENV_DIR/bin/pgrep" <<'EOF'
#!/usr/bin/env bash
count_file="$TEST_ENV_DIR/pgrep_late_in_use_calls"
count=0
if [[ -f "$count_file" ]]; then
  count=$(cat "$count_file")
fi
count=$((count + 1))
printf '%s\n' "$count" > "$count_file"
if [[ "$count" -eq 1 ]]; then
  exit 1
fi
exit 0
EOF
chmod +x "$TEST_ENV_DIR/bin/pgrep"
if run_test_case "Late Process In-Use Result Size" 0 "late_in_use.log" \
     --config "$TEST_ENV_DIR/late_in_use.conf" --clean --force; then
  late_in_use_block=$(grep -n 'BLOCKED' "$TEST_ENV_DIR/late_in_use.log" | head -1 | cut -d: -f1) || true
  late_in_use_start=$(grep -n 'Starting cleanup' "$TEST_ENV_DIR/late_in_use.log" | head -1 | cut -d: -f1) || true
  if [[ -n "$late_in_use_block" && -n "$late_in_use_start" && "$late_in_use_start" -lt "$late_in_use_block" ]] \
     && grep -qF "Late In Use: Skip cleanup because process 'late_proc' is active; 2 MB would be reclaimable otherwise." "$TEST_ENV_DIR/late_in_use.log" \
     && awk '
          /^Reclaimed:/ { seen=1 }
          seen && /^In use: blocked=1 would_reclaim=2 MB$/ { found=1 }
          END { exit !found }
        ' "$TEST_ENV_DIR/late_in_use.log" \
     && [[ -f "$MOCK_HOME/.cache/late-in-use.bin" ]]; then
    echo -e "${GREEN}PASS: a process that starts after analysis counts its planned size in the result In use line.${NC}"
  else
    echo -e "${RED}FAIL: late process in-use size missing from the result report.${NC}"
    cat "$TEST_ENV_DIR/late_in_use.log"
    exit 1
  fi
else
  exit 1
fi

# A non-trash_expire action:* row blocked at runtime must report 0 in-use bytes (matching
# blocked_in_use_bytes), while action:trash_expire blocked at runtime still reports expired bytes.
setup_mock_env
mkdir -p "$OUTSIDE_DIR/late_paccache"
truncate -s 2M "$OUTSIDE_DIR/late_paccache/pkg.tar.zst"
late_te_old=$(date -d "40 days ago" '+%Y-%m-%dT%H:%M:%S')
late_te_dir="$MOCK_HOME/.local/share/LateTrashBlocked"
mkdir -p "$late_te_dir/files" "$late_te_dir/info"
truncate -s 2M "$late_te_dir/files/old.bin"
cat > "$late_te_dir/info/old.bin.trashinfo" <<EOF
[Trash Info]
Path=/tmp/old.bin
DeletionDate=${late_te_old}
EOF
cat > "$TEST_ENV_DIR/late_action_in_use.conf" <<EOF
medium|Late Paccache|$OUTSIDE_DIR/late_paccache|pacman cache|0|late_act_proc|action:paccache_keep1
EOF
cat > "$TEST_ENV_DIR/late_trash_in_use.conf" <<'EOF'
medium|Late Trash|$HOME/.local/share/LateTrashBlocked|trash expire|30|late_trash_proc|action:trash_expire
EOF
cat > "$TEST_ENV_DIR/bin/pgrep" <<'EOF'
#!/usr/bin/env bash
count_file="$TEST_ENV_DIR/pgrep_late_action_calls"
count=0
if [[ -f "$count_file" ]]; then
  count=$(cat "$count_file")
fi
count=$((count + 1))
printf '%s\n' "$count" > "$count_file"
if [[ "$count" -eq 1 ]]; then
  exit 1
fi
exit 0
EOF
chmod +x "$TEST_ENV_DIR/bin/pgrep"
rm -f "$TEST_ENV_DIR/pgrep_late_action_calls"
if ! run_test_case "Late Process Action In-Use Size Is Zero" 0 "late_action_in_use.log" \
       --config "$TEST_ENV_DIR/late_action_in_use.conf" --risk medium --clean --force \
   || ! grep -qF "Late Paccache: Skip cleanup because process 'late_act_proc' is active." "$TEST_ENV_DIR/late_action_in_use.log" \
   || grep -q "would be reclaimable otherwise" "$TEST_ENV_DIR/late_action_in_use.log" \
   || ! awk '
        /^Reclaimed:/ { seen=1 }
        seen && /^In use: blocked=1 would_reclaim=0 B$/ { found=1 }
        END { exit !found }
      ' "$TEST_ENV_DIR/late_action_in_use.log"; then
  echo -e "${RED}FAIL: runtime-blocked non-trash_expire action:* reported non-zero in-use bytes.${NC}"
  cat "$TEST_ENV_DIR/late_action_in_use.log" 2>/dev/null || true
  exit 1
fi
rm -f "$TEST_ENV_DIR/pgrep_late_action_calls"
if ! run_test_case "Late Process Trash Expire In-Use Size Retained" 0 "late_trash_in_use.log" \
       --config "$TEST_ENV_DIR/late_trash_in_use.conf" --risk medium --clean --force \
   || ! grep -qF "Late Trash: Skip cleanup because process 'late_trash_proc' is active; 2 MB would be reclaimable otherwise." "$TEST_ENV_DIR/late_trash_in_use.log" \
   || ! awk '
        /^Reclaimed:/ { seen=1 }
        seen && /^In use: blocked=1 would_reclaim=2 MB$/ { found=1 }
        END { exit !found }
      ' "$TEST_ENV_DIR/late_trash_in_use.log"; then
  echo -e "${RED}FAIL: runtime-blocked action:trash_expire lost its expired in-use bytes.${NC}"
  cat "$TEST_ENV_DIR/late_trash_in_use.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: runtime-blocked non-trash_expire action:* reports 0 in-use bytes while action:trash_expire keeps its expired size.${NC}"

# 3a. Shipped commented Nix Store row, once uncommented, is not blocked when nix-daemon is running, runs, and still blocks during nix-store/nix-build.
setup_mock_env
shipped_nix_row=$(sed -n 's/^[[:space:]]*#[[:space:]]*\(safe|Nix Store|.*\)$/\1/p' "$SCRIPT_DIR/cleaner.conf")
if [[ -z "$shipped_nix_row" ]]; then
  echo -e "${RED}FAIL: could not extract commented Nix Store row from cleaner.conf.${NC}"
  exit 1
fi
printf '%s\n' "$shipped_nix_row" > "$TEST_ENV_DIR/shipped_nix_daemon.conf"

cat > "$TEST_ENV_DIR/bin/pgrep" <<'PGREP_DAEMON'
#!/usr/bin/env bash
[[ "${1:-}" == "-x" && "${2:-}" == "--" ]] && set -- "$1" "${@:3}"
if [[ "$1" == "-x" && "$2" == "nix-daemon" ]]; then
  exit 0
fi
exit 1
PGREP_DAEMON
chmod +x "$TEST_ENV_DIR/bin/pgrep"

if ! run_test_case "Shipped Nix Row Not Blocked By Nix-Daemon" 0 "nix_daemon.log" \
       --config "$TEST_ENV_DIR/shipped_nix_daemon.conf" --dry-run --debug \
   || grep -q "BLOCKED.*process 'nix-daemon' is active" "$TEST_ENV_DIR/nix_daemon.log" \
   || grep -q "Blocked (process 'nix-daemon' is active)" "$TEST_ENV_DIR/nix_daemon.log"; then
  echo -e "${RED}FAIL: shipped Nix row was blocked by nix-daemon.${NC}"
  cat "$TEST_ENV_DIR/nix_daemon.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: shipped commented Nix row, once uncommented, is not blocked when only nix-daemon is running.${NC}"

mkdir -p "$OUTSIDE_DIR/nix/store"
sed "s|/nix/store|$OUTSIDE_DIR/nix/store|" "$TEST_ENV_DIR/shipped_nix_daemon.conf" > "$TEST_ENV_DIR/nix_active_test.conf"
export MOCK_USER_ACTION_LOG="$TEST_ENV_DIR/nix_run.calls"
: > "$MOCK_USER_ACTION_LOG"
if ! run_test_case "Uncommented Nix Row Runs While Nix-Daemon Active" 0 "nix_runs.log" \
       --config "$TEST_ENV_DIR/nix_active_test.conf" --clean --force \
   || ! grep -qx "nix-store --gc" "$MOCK_USER_ACTION_LOG" \
   || ! grep -q '^Result: cleaned=1 skipped=0 failed=0 ' "$TEST_ENV_DIR/nix_runs.log"; then
  echo -e "${RED}FAIL: uncommented Nix row did not run while nix-daemon was active.${NC}"
  cat "$TEST_ENV_DIR/nix_runs.log" "$MOCK_USER_ACTION_LOG" 2>/dev/null || true
  exit 1
fi
unset MOCK_USER_ACTION_LOG
echo -e "${GREEN}PASS: uncommented Nix row runs while nix-daemon is active.${NC}"

for active_proc in nix-store nix-build; do
  cat > "$TEST_ENV_DIR/bin/pgrep" <<PGREP_BLOCK
#!/usr/bin/env bash
[[ "\${1:-}" == "-x" && "\${2:-}" == "--" ]] && set -- "\$1" "\${@:3}"
if [[ "\$1" == "-x" && "\$2" == "$active_proc" ]]; then
  exit 0
fi
exit 1
PGREP_BLOCK
  chmod +x "$TEST_ENV_DIR/bin/pgrep"
  export MOCK_USER_ACTION_LOG="$TEST_ENV_DIR/nix_${active_proc}.calls"
  : > "$MOCK_USER_ACTION_LOG"
  if ! run_test_case "Uncommented Nix Row Blocked By Active $active_proc" 0 "nix_${active_proc}_blocked.log" \
         --config "$TEST_ENV_DIR/nix_active_test.conf" --clean --force \
     || [[ -s "$MOCK_USER_ACTION_LOG" ]] \
     || ! grep -q "BLOCKED.*Nix Store: Skip cleanup because process '$active_proc' is active." "$TEST_ENV_DIR/nix_${active_proc}_blocked.log" \
     || ! grep -q '^Targets: found=0 .* blocked=1 ' "$TEST_ENV_DIR/nix_${active_proc}_blocked.log"; then
    echo -e "${RED}FAIL: active '$active_proc' did not block uncommented Nix row.${NC}"
    cat "$TEST_ENV_DIR/nix_${active_proc}_blocked.log" "$MOCK_USER_ACTION_LOG" 2>/dev/null || true
    exit 1
  fi
  unset MOCK_USER_ACTION_LOG
  echo -e "${GREEN}PASS: active '$active_proc' blocks the uncommented Nix row.${NC}"
done


# 4. --dry-run invokes none of the mocks and reports 0 B reclaimable with run-time size message.
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/uv" "$MOCK_HOME/.local/share/pnpm/store" "$MOCK_HOME/.cache/huggingface/hub" "$OUTSIDE_DIR/nix/store"
truncate -s 3M "$MOCK_HOME/.cache/uv/large.bin"
cat > "$TEST_ENV_DIR/user_actions.conf" <<EOF
safe|UV Cache|\$HOME/.cache/uv|uv package manager cache (uv cache prune: unreachable entries only)|0|uv|action:uv_cache_prune
safe|PNPM Store|\$HOME/.local/share/pnpm/store|pnpm content-addressable store (pnpm store prune: unreferenced packages only)|0|pnpm|action:pnpm_store_prune
safe|Hugging Face Cache|\$HOME/.cache/huggingface/hub|Hugging Face hub cache (hf cache prune: detached revisions and incomplete downloads only)|0|hf|action:hf_cache_prune
safe|Nix Store|$OUTSIDE_DIR/nix/store|Nix package store (nix-store --gc: unreachable store paths only)|0|nix,nix-build,nix-store|action:nix_store_gc
EOF
export MOCK_USER_ACTION_LOG="$TEST_ENV_DIR/user_dry.calls"
: > "$MOCK_USER_ACTION_LOG"
if ! run_test_case "User Actions Dry Run Invokes No Mocks" 0 "user_actions_dry.log" \
       --config "$TEST_ENV_DIR/user_actions.conf" --dry-run --debug \
   || [[ -s "$MOCK_USER_ACTION_LOG" ]] \
   || ! grep -qF "[FOUND] UV Cache: size measured at run time (uv cache prune)" "$TEST_ENV_DIR/user_actions_dry.log" \
   || ! grep -qF "[FOUND] PNPM Store: size measured at run time (pnpm store prune)" "$TEST_ENV_DIR/user_actions_dry.log" \
   || ! grep -qF "[FOUND] Hugging Face Cache: size measured at run time (hf cache prune --yes)" "$TEST_ENV_DIR/user_actions_dry.log" \
   || ! grep -qF "[FOUND] Nix Store: size measured at run time (nix-store --gc) (outside HOME)" "$TEST_ENV_DIR/user_actions_dry.log" \
   || ! grep -q "Total potential space savings: .*0 B" "$TEST_ENV_DIR/user_actions_dry.log" \
   || ! grep -q "^Reclaimable by risk: safe=0 B medium=0 B danger=0 B$" "$TEST_ENV_DIR/user_actions_dry.log" \
   || ! grep -q "^  (size at run time) safe UV Cache " "$TEST_ENV_DIR/user_actions_dry.log" \
   || grep -q "^  0 B safe UV Cache " "$TEST_ENV_DIR/user_actions_dry.log"; then
  echo -e "${RED}FAIL: --dry-run invoked user-action mocks or credited directory du to potential space savings.${NC}"
  cat "$TEST_ENV_DIR/user_actions_dry.log" "$MOCK_USER_ACTION_LOG" 2>/dev/null || true
  exit 1
fi
unset MOCK_USER_ACTION_LOG
echo -e "${GREEN}PASS: --dry-run invokes none of the user-action mocks and contributes 0 B to planned savings.${NC}"

# 4a. --only-path refuses action:nix_store_gc like every action row.
if ! run_test_case "Nix Store GC Refused By --only-path" 1 "nix_only_path.log" \
       --config "$TEST_ENV_DIR/user_actions.conf" --only-target "Nix Store" --only-path "$OUTSIDE_DIR/nix" --dry-run \
   || ! grep -qF "Error: No eligible config target resolves at or below '--only-path $OUTSIDE_DIR/nix'." "$TEST_ENV_DIR/nix_only_path.log"; then
  echo -e "${RED}FAIL: --only-path did not refuse action:nix_store_gc.${NC}"
  cat "$TEST_ENV_DIR/nix_only_path.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: action:nix_store_gc is refused by --only-path like every action row.${NC}"

# 4b. --dry-run --json marks user-level prune actions with size_at_run_time:true and size_human:"size at run time", while ordinary targets have size_at_run_time:false.
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/uv" "$MOCK_HOME/.local/share/pnpm/store" "$MOCK_HOME/.cache/huggingface/hub" "$MOCK_HOME/.cache/plain_json"
truncate -s 3M "$MOCK_HOME/.cache/uv/large.bin"
printf 'plain-bytes\n' > "$MOCK_HOME/.cache/plain_json/data.txt"
cat > "$TEST_ENV_DIR/user_actions.conf" <<'EOF'
safe|UV Cache|$HOME/.cache/uv|uv package manager cache (uv cache prune: unreachable entries only)|0|uv|action:uv_cache_prune
safe|PNPM Store|$HOME/.local/share/pnpm/store|pnpm content-addressable store (pnpm store prune: unreferenced packages only)|0|pnpm|action:pnpm_store_prune
safe|Hugging Face Cache|$HOME/.cache/huggingface/hub|Hugging Face hub cache (hf cache prune: detached revisions and incomplete downloads only)|0|hf|action:hf_cache_prune
EOF
cat > "$TEST_ENV_DIR/user_actions_json_plain.conf" <<'EOF'
safe|UV Cache|$HOME/.cache/uv|uv package manager cache (uv cache prune: unreachable entries only)|0|uv|action:uv_cache_prune
safe|Plain Cache|$HOME/.cache/plain_json|Plain target|0||
EOF
if ! run_test_case "User Actions Dry Run JSON Marks Run-Time Size" 0 "user_actions_dry_json.log" \
       --config "$TEST_ENV_DIR/user_actions.conf" --dry-run --json \
   || ! python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
by_name = {t["name"]: t for t in d.get("targets", [])}
uv = by_name["UV Cache"]
assert uv["size_at_run_time"] is True
assert uv["size_human"] == "size at run time"
assert uv["bytes"] == 0
assert uv["status"] == "found"
' "$TEST_ENV_DIR/user_actions_dry_json.log" 2>/dev/null \
   || ! run_test_case "User Actions Dry Run JSON Plain Target False" 0 "user_actions_dry_json_plain.log" \
       --config "$TEST_ENV_DIR/user_actions_json_plain.conf" --dry-run --json \
   || ! python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
by_name = {t["name"]: t for t in d.get("targets", [])}
uv = by_name["UV Cache"]
plain = by_name["Plain Cache"]
assert uv["size_at_run_time"] is True and uv["size_human"] == "size at run time" and uv["bytes"] == 0
assert plain["size_at_run_time"] is False and plain["status"] == "found" and plain["bytes"] > 0
' "$TEST_ENV_DIR/user_actions_dry_json_plain.log" 2>/dev/null; then
  echo -e "${RED}FAIL: --dry-run --json did not mark run-time size on user actions or false on ordinary targets.${NC}"
  cat "$TEST_ENV_DIR/user_actions_dry_json.log" "$TEST_ENV_DIR/user_actions_dry_json_plain.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: --dry-run --json marks user-level prune actions with size_at_run_time=true and ordinary targets with false.${NC}"

# 5. Result does not credit planned du; credits df free-space delta (clamped at 0) and warns under --trash.
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/uv" "$MOCK_HOME/.local/share/pnpm/store" "$MOCK_HOME/.cache/huggingface/hub"
# Create a real 4 MB file that the mock does NOT delete; planned du would be >= 4 MB.
dd if=/dev/zero of="$MOCK_HOME/.cache/uv/hardlinked_blob.bin" bs=1M count=4 status=none
# Mock df with deterministic before/after available bytes so the test is immune to background FS noise:
# First call (before uv) -> 10000000, second call (after uv) -> 10000000 (0 B freed, despite 4 MB du).
# Third call (before pnpm) -> 20000000, fourth call (after pnpm) -> 21048576 (1 MB = 1048576 B freed).
# Fifth call (before hf) -> 30000000, sixth call (after hf) -> 29000000 (negative delta -> clamped to 0 B).
cat > "$TEST_ENV_DIR/bin/df" <<'MOCK_DF'
#!/usr/bin/env bash
count_file="$TEST_ENV_DIR/df_call_count"
n=0
[[ -f "$count_file" ]] && n=$(cat "$count_file")
n=$((n + 1))
echo "$n" > "$count_file"
case "$n" in
  1) avail=10000000 ;;
  2) avail=10000000 ;;
  3) avail=20000000 ;;
  4) avail=21048576 ;;
  5) avail=30000000 ;;
  *) avail=29000000 ;;
esac
printf 'Avail\n%s\n' "$avail"
MOCK_DF
chmod +x "$TEST_ENV_DIR/bin/df"
cat > "$TEST_ENV_DIR/user_actions_size.conf" <<'EOF'
safe|UV Cache|$HOME/.cache/uv|uv package manager cache (uv cache prune: unreachable entries only)|0|uv|action:uv_cache_prune
safe|PNPM Store|$HOME/.local/share/pnpm/store|pnpm content-addressable store (pnpm store prune: unreferenced packages only)|0|pnpm|action:pnpm_store_prune
safe|Hugging Face Cache|$HOME/.cache/huggingface/hub|Hugging Face hub cache (hf cache prune: detached revisions and incomplete downloads only)|0|hf|action:hf_cache_prune
EOF
if ! run_test_case "User Actions Credit DF Delta Not Planned DU" 0 "user_actions_size.log" \
       --config "$TEST_ENV_DIR/user_actions_size.conf" --clean --force --trash \
   || [[ ! -f "$MOCK_HOME/.cache/uv/hardlinked_blob.bin" ]] \
   || ! grep -q "bypass quarantine and run directly (irreversible deletion)" "$TEST_ENV_DIR/user_actions_size.log" \
   || ! grep -q '^Reclaimed: quarantined=0 B permanent=1 MB$' "$TEST_ENV_DIR/user_actions_size.log" \
   || grep -q '4 MB' "$TEST_ENV_DIR/user_actions_size.log"; then
  echo -e "${RED}FAIL: user action credited planned du instead of df delta, failed negative clamping, or missed trash warning.${NC}"
  cat "$TEST_ENV_DIR/user_actions_size.log"
  exit 1
fi
echo -e "${GREEN}PASS: user actions credit df free-space delta (clamped at 0), never planned du, and warn under --trash.${NC}"
if ! run_test_case "Report JSON Action DF Bytes" 0 "action_report.json" --report --json \
   || ! python3 - "$TEST_ENV_DIR/action_report.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert (d["quarantined_bytes"], d["permanent_bytes"]) == (0, 1048576), d
PY
then
  echo -e "${RED}FAIL: saved report changed action delta credits or negative clamping.${NC}"
  exit 1
fi

# 6. A system action (paccache) still goes through sudo alongside a user action.
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/uv" "$OUTSIDE_DIR/paccache_pkg"
dd if=/dev/zero of="$OUTSIDE_DIR/paccache_pkg/pkg.tar.zst" bs=1M count=2 status=none
export MOCK_SUDO_LOG="$TEST_ENV_DIR/sudo_system.calls"
export MOCK_USER_ACTION_LOG="$TEST_ENV_DIR/user_system.calls"
: > "$MOCK_SUDO_LOG"
: > "$MOCK_USER_ACTION_LOG"
cat > "$TEST_ENV_DIR/mixed_actions.conf" <<EOF
safe|UV Cache|\$HOME/.cache/uv|uv cache|0|uv|action:uv_cache_prune
medium|Pacman Cache (Keep 1)|$OUTSIDE_DIR/paccache_pkg|pacman cache|0||action:paccache_keep1
EOF
if ! run_test_case "System Action Still Uses Sudo Alongside User Action" 0 "mixed_actions.log" \
       --config "$TEST_ENV_DIR/mixed_actions.conf" --clean --force --risk medium \
   || ! grep -qxF "paccache -rk1 --cachedir $OUTSIDE_DIR/paccache_pkg" "$MOCK_SUDO_LOG" \
   || grep -q "uv" "$MOCK_SUDO_LOG" \
   || ! grep -qx "uv cache prune --cache-dir $(realpath "$MOCK_HOME/.cache/uv")" "$MOCK_USER_ACTION_LOG" \
   || ! grep -q '^Result: cleaned=2 skipped=0 failed=0 ' "$TEST_ENV_DIR/mixed_actions.log"; then
  echo -e "${RED}FAIL: system action did not route through sudo or user action leaked into sudo.${NC}"
  cat "$TEST_ENV_DIR/mixed_actions.log" "$MOCK_SUDO_LOG" "$MOCK_USER_ACTION_LOG" 2>/dev/null || true
  exit 1
fi
unset MOCK_SUDO_LOG MOCK_USER_ACTION_LOG
echo -e "${GREEN}PASS: system action still routes through sudo while user action runs directly as the user.${NC}"

echo -e "\n${BOLD}Test Case: Flatpak Unused Action${NC}"
setup_mock_env
mkdir -p "$MOCK_HOME/.local/share/flatpak"
chmod 555 "$MOCK_HOME/.local/share"
cat > "$TEST_ENV_DIR/bin/sudo" <<'FAIL_FLATPAK_SUDO'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$TEST_ENV_DIR/flatpak_sudo.calls"
exit 1
FAIL_FLATPAK_SUDO
chmod +x "$TEST_ENV_DIR/bin/sudo"
export MOCK_USER_ACTION_LOG="$TEST_ENV_DIR/flatpak_action.calls"
: > "$MOCK_USER_ACTION_LOG"
rm -f "$TEST_ENV_DIR/flatpak_sudo.calls"
flatpak_clean_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" XDG_DATA_HOME="$MOCK_HOME/.local/share" "$CLEANER_SH" \
  --config "$SCRIPT_DIR/cleaner.conf" --only-target-exact "Flatpak Unused Runtimes" --clean --force \
  < /dev/null > "$TEST_ENV_DIR/flatpak_clean.log" 2>&1 || flatpak_clean_ec=$?
if [[ "$flatpak_clean_ec" -ne 0 ]] \
   || [[ -e "$TEST_ENV_DIR/flatpak_sudo.calls" ]] \
   || grep -qi "requires root" "$TEST_ENV_DIR/flatpak_clean.log" \
   || ! cmp -s "$MOCK_USER_ACTION_LOG" <(printf 'flatpak uninstall --user --unused --assumeyes --noninteractive\n') \
   || ! grep -q '^Result: cleaned=1 skipped=0 failed=0 ' "$TEST_ENV_DIR/flatpak_clean.log"; then
  chmod 755 "$MOCK_HOME/.local/share" 2>/dev/null || true
  unset MOCK_USER_ACTION_LOG
  echo -e "${RED}FAIL: shipped Flatpak Unused Runtimes row failed or invoked sudo (ec=$flatpak_clean_ec).${NC}"
  cat "$TEST_ENV_DIR/flatpak_clean.log" "$MOCK_USER_ACTION_LOG" "$TEST_ENV_DIR/flatpak_sudo.calls" 2>/dev/null || true
  exit 1
fi
chmod 755 "$MOCK_HOME/.local/share"

# Custom XDG_DATA_HOME resolves the shipped Flatpak row without mutating $HOME/.local/share.
custom_fp_xdg="$TEST_ENV_DIR/custom_xdg_data"
mkdir -p "$custom_fp_xdg/flatpak"
: > "$MOCK_USER_ACTION_LOG"
flatpak_dry_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" XDG_DATA_HOME="$custom_fp_xdg" "$CLEANER_SH" \
  --config "$SCRIPT_DIR/cleaner.conf" --only-target-exact "Flatpak Unused Runtimes" --dry-run --debug \
  < /dev/null > "$TEST_ENV_DIR/flatpak_dry_debug.log" 2>&1 || flatpak_dry_ec=$?
flatpak_dry_json_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" XDG_DATA_HOME="$custom_fp_xdg" "$CLEANER_SH" \
  --config "$SCRIPT_DIR/cleaner.conf" --only-target-exact "Flatpak Unused Runtimes" --dry-run --json \
  < /dev/null > "$TEST_ENV_DIR/flatpak_dry.json" 2>&1 || flatpak_dry_json_ec=$?
if [[ "$flatpak_dry_ec" -ne 0 || "$flatpak_dry_json_ec" -ne 0 ]] \
   || [[ -s "$MOCK_USER_ACTION_LOG" ]] \
   || ! grep -qF "[FOUND] Flatpak Unused Runtimes: size measured at run time (flatpak uninstall --user --unused --assumeyes --noninteractive)" "$TEST_ENV_DIR/flatpak_dry_debug.log" \
   || ! python3 - "$TEST_ENV_DIR/flatpak_dry.json" "$custom_fp_xdg/flatpak" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
t = [x for x in d.get("targets", []) if x.get("name") == "Flatpak Unused Runtimes"]
assert len(t) == 1, d
item = t[0]
assert item["path"] == sys.argv[2], item
assert item["status"] == "found" and item["size_at_run_time"] is True and item["size_human"] == "size at run time" and item["bytes"] == 0, item
PY
then
  unset MOCK_USER_ACTION_LOG
  echo -e "${RED}FAIL: custom XDG_DATA_HOME or --dry-run JSON failed for action:flatpak_unused.${NC}"
  cat "$TEST_ENV_DIR/flatpak_dry_debug.log" "$TEST_ENV_DIR/flatpak_dry.json" 2>/dev/null || true
  exit 1
fi

# Missing flatpak binary skips cleanly (exit 0, no sudo).
fp_missing_bin="$TEST_ENV_DIR/fp_missing_bin"
mkdir -p "$fp_missing_bin"
for fp_tool in bash basename cat chmod dirname realpath sed du df awk tr id sort find stat date rm mktemp mkdir grep mv; do
  ln -s "$(command -v "$fp_tool")" "$fp_missing_bin/$fp_tool"
done
ln -s "$TEST_ENV_DIR/bin/pgrep" "$fp_missing_bin/pgrep"
cp "$TEST_ENV_DIR/bin/sudo" "$fp_missing_bin/sudo"
chmod +x "$fp_missing_bin/sudo"
: > "$MOCK_USER_ACTION_LOG"
fp_missing_ec=0
PATH="$fp_missing_bin" HOME="$MOCK_HOME" XDG_DATA_HOME="$MOCK_HOME/.local/share" "$CLEANER_SH" \
  --config "$SCRIPT_DIR/cleaner.conf" --only-target-exact "Flatpak Unused Runtimes" --clean --force \
  < /dev/null > "$TEST_ENV_DIR/flatpak_missing.log" 2>&1 || fp_missing_ec=$?
if [[ "$fp_missing_ec" -ne 0 ]] \
   || [[ -e "$TEST_ENV_DIR/flatpak_sudo.calls" ]] \
   || ! grep -q "Flatpak Unused Runtimes: skipped: 'flatpak' not available on this platform." "$TEST_ENV_DIR/flatpak_missing.log" \
   || ! grep -q '^Targets: found=0 .* skipped=1 ' "$TEST_ENV_DIR/flatpak_missing.log" \
   || ! grep -q '^No files need cleaning\. Everything is already clean!$' "$TEST_ENV_DIR/flatpak_missing.log"; then
  unset MOCK_USER_ACTION_LOG
  echo -e "${RED}FAIL: missing flatpak binary did not skip cleanly (ec=$fp_missing_ec).${NC}"
  cat "$TEST_ENV_DIR/flatpak_missing.log" 2>/dev/null || true
  exit 1
fi

# Active flatpak process blocks execution cleanly.
cat > "$TEST_ENV_DIR/bin/pgrep" <<'PGREP_FLATPAK'
#!/usr/bin/env bash
[[ "${1:-}" == "-x" && "${2:-}" == "--" ]] && set -- "$1" "${@:3}"
if [[ "${1:-}" == "-x" && "${2:-}" == "flatpak" ]]; then
  exit 0
fi
exit 1
PGREP_FLATPAK
chmod +x "$TEST_ENV_DIR/bin/pgrep"
: > "$MOCK_USER_ACTION_LOG"
fp_blocked_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" XDG_DATA_HOME="$MOCK_HOME/.local/share" "$CLEANER_SH" \
  --config "$SCRIPT_DIR/cleaner.conf" --only-target-exact "Flatpak Unused Runtimes" --clean --force \
  < /dev/null > "$TEST_ENV_DIR/flatpak_blocked.log" 2>&1 || fp_blocked_ec=$?
if [[ "$fp_blocked_ec" -ne 0 ]] \
   || [[ -s "$MOCK_USER_ACTION_LOG" ]] \
   || ! grep -q "BLOCKED.*Flatpak Unused Runtimes: Skip cleanup because process 'flatpak' is active." "$TEST_ENV_DIR/flatpak_blocked.log" \
   || ! grep -q '^Targets: found=0 .* blocked=1 ' "$TEST_ENV_DIR/flatpak_blocked.log"; then
  unset MOCK_USER_ACTION_LOG
  echo -e "${RED}FAIL: active flatpak process did not block action:flatpak_unused.${NC}"
  cat "$TEST_ENV_DIR/flatpak_blocked.log" 2>/dev/null || true
  exit 1
fi
unset MOCK_USER_ACTION_LOG

# --only-path refuses action:flatpak_unused, --skip-actions excludes it, and MIN_AGE_DAYS>0 fails check-config.
cat > "$TEST_ENV_DIR/flatpak_pos_age.conf" <<'EOF'
safe|Flatpak Unused Runtimes|$XDG_DATA_HOME/flatpak|Flatpak unused|1|flatpak|action:flatpak_unused
EOF
# A shipped wildcard can warn on stderr. Read the JSON inventory from stdout.
if ! run_test_case "Flatpak Refused By --only-path" 1 "flatpak_only_path.log" \
       --config "$SCRIPT_DIR/cleaner.conf" --only-target-exact "Flatpak Unused Runtimes" --only-path "$MOCK_HOME/.local/share" --dry-run \
   || ! grep -qF "Error: No eligible config target resolves at or below '--only-path $MOCK_HOME/.local/share'." "$TEST_ENV_DIR/flatpak_only_path.log" \
   || ! PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
       --config "$SCRIPT_DIR/cleaner.conf" --skip-actions --list-targets --json > "$TEST_ENV_DIR/flatpak_skip_actions.log" \
   || ! python3 - "$TEST_ENV_DIR/flatpak_skip_actions.log" <<'PY'; then
import json, sys
d = json.load(open(sys.argv[1]))
assert all(t.get("name") != "Flatpak Unused Runtimes" for t in d.get("targets", [])), d
PY
  echo -e "${RED}FAIL: action:flatpak_unused failed --only-path or --skip-actions check.${NC}"
  exit 1
fi
if ! run_test_case "Flatpak Positive Min Age Rejected" 1 "flatpak_pos_age.log" \
       --config "$TEST_ENV_DIR/flatpak_pos_age.conf" --check-config \
   || ! grep -qF "MIN_AGE_DAYS must be 0 for action:flatpak_unused" "$TEST_ENV_DIR/flatpak_pos_age.log"; then
  echo -e "${RED}FAIL: action:flatpak_unused did not reject MIN_AGE_DAYS > 0 in --check-config.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: action:flatpak_unused runs without sudo, honors XDG_DATA_HOME/dry-run/guards, and skips/blocks cleanly.${NC}"

echo -e "\n${BOLD}Test Case: Trash Expire Action${NC}"
setup_mock_env
te_trash="$MOCK_HOME/.local/share/Trash"
mkdir -p "$te_trash/files" "$te_trash/info" "$OUTSIDE_DIR/trash_keep"
printf 'keep outside dir target\n' > "$OUTSIDE_DIR/trash_keep/dir_referent.txt"
printf 'keep outside link target\n' > "$OUTSIDE_DIR/trash_keep/link_referent.txt"
te_old_date=$(date -d "40 days ago" '+%Y-%m-%dT%H:%M:%S')
te_today_date=$(date '+%Y-%m-%dT%H:%M:%S')

# (a) File trashed 40 days ago (fresh mtime proves expiry uses DeletionDate, not mtime).
printf 'expired file payload\n' > "$te_trash/files/old_trashed.txt"
cat > "$te_trash/info/old_trashed.txt.trashinfo" <<EOF
[Trash Info]
Path=/tmp/old_trashed.txt
DeletionDate=${te_old_date}
EOF

# (b) File with 40-day-old mtime trashed today: must stay with its .trashinfo.
printf 'recently trashed old mtime\n' > "$te_trash/files/old_mtime_new_trash.txt"
touch -d "40 days ago" "$te_trash/files/old_mtime_new_trash.txt"
cat > "$te_trash/info/old_mtime_new_trash.txt.trashinfo" <<EOF
[Trash Info]
Path=/tmp/old_mtime_new_trash.txt
DeletionDate=${te_today_date}
EOF

# (c) Directory trashed 40 days ago (with fresh nested file and symlink outside Trash).
mkdir -p "$te_trash/files/old_dir/sub"
printf 'nested in old dir\n' > "$te_trash/files/old_dir/sub/nested.txt"
ln -s "$OUTSIDE_DIR/trash_keep/dir_referent.txt" "$te_trash/files/old_dir/escape_link"
cat > "$te_trash/info/old_dir.trashinfo" <<EOF
[Trash Info]
Path=/tmp/old_dir
DeletionDate=${te_old_date}
EOF

# (d) Orphaned expired .trashinfo (no matching files/ entry): .trashinfo must go.
cat > "$te_trash/info/orphan_expired.trashinfo" <<EOF
[Trash Info]
Path=/tmp/orphan_expired
DeletionDate=${te_old_date}
EOF

# (e) files/ entry without .trashinfo (even with old mtime): must stay.
printf 'no info entry\n' > "$te_trash/files/no_info.txt"
touch -d "40 days ago" "$te_trash/files/no_info.txt"

# (f) .trashinfo with garbage DeletionDate (even with old mtime): both must stay.
printf 'garbage date entry\n' > "$te_trash/files/garbage_date.txt"
touch -d "40 days ago" "$te_trash/files/garbage_date.txt"
cat > "$te_trash/info/garbage_date.txt.trashinfo" <<'EOF'
[Trash Info]
Path=/tmp/garbage_date.txt
DeletionDate=not-a-valid-date
EOF

# (g) Symlink in files/ trashed 40 days ago: symlink and .trashinfo go; outside referent stays.
ln -s "$OUTSIDE_DIR/trash_keep/link_referent.txt" "$te_trash/files/old_link"
cat > "$te_trash/info/old_link.trashinfo" <<EOF
[Trash Info]
Path=/tmp/old_link
DeletionDate=${te_old_date}
EOF

cat > "$TEST_ENV_DIR/bin/sudo" <<'FAIL_TRASH_SUDO'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$TEST_ENV_DIR/trash_sudo.calls"
exit 1
FAIL_TRASH_SUDO
chmod +x "$TEST_ENV_DIR/bin/sudo"
rm -f "$TEST_ENV_DIR/trash_sudo.calls"

# Dry-run previews expired bytes and count without deleting anything or invoking sudo.
te_dry_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$SCRIPT_DIR/cleaner.conf" --only-target-exact "System Trash" --risk medium --dry-run --debug \
  < /dev/null > "$TEST_ENV_DIR/trash_dry_debug.log" 2>&1 || te_dry_ec=$?
te_dry_json_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$SCRIPT_DIR/cleaner.conf" --only-target-exact "System Trash" --risk medium --dry-run --json \
  < /dev/null > "$TEST_ENV_DIR/trash_dry.json" 2>&1 || te_dry_json_ec=$?
if [[ "$te_dry_ec" -ne 0 || "$te_dry_json_ec" -ne 0 ]] \
   || [[ -e "$TEST_ENV_DIR/trash_sudo.calls" ]] \
   || [[ ! -f "$te_trash/files/old_trashed.txt" || ! -f "$te_trash/info/orphan_expired.trashinfo" ]] \
   || ! grep -qF "4 expired" "$TEST_ENV_DIR/trash_dry_debug.log" \
   || ! python3 - "$TEST_ENV_DIR/trash_dry.json" "$te_trash" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
t = [x for x in d.get("targets", []) if x.get("name") == "System Trash"]
assert len(t) == 1, d
item = t[0]
assert item["path"] == sys.argv[2], item
assert item["status"] == "found" and item["size_at_run_time"] is False and item["bytes"] > 0, item
PY
then
  echo -e "${RED}FAIL: action:trash_expire dry-run preview failed or modified Trash.${NC}"
  cat "$TEST_ENV_DIR/trash_dry_debug.log" "$TEST_ENV_DIR/trash_dry.json" 2>/dev/null || true
  exit 1
fi

# Clean execution removes only (a), (c), (d), (g) and their .trashinfo files without sudo.
te_clean_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$SCRIPT_DIR/cleaner.conf" --only-target-exact "System Trash" --risk medium --clean --force \
  < /dev/null > "$TEST_ENV_DIR/trash_clean.log" 2>&1 || te_clean_ec=$?
if [[ "$te_clean_ec" -ne 0 ]] \
   || [[ -e "$TEST_ENV_DIR/trash_sudo.calls" ]] \
   || grep -qi "requires root" "$TEST_ENV_DIR/trash_clean.log" \
   || ! grep -q '^Result: cleaned=1 skipped=0 failed=0 ' "$TEST_ENV_DIR/trash_clean.log" \
   || grep -q 'reclaimed=0 B' "$TEST_ENV_DIR/trash_clean.log" \
   || [[ -e "$te_trash/files/old_trashed.txt" || -e "$te_trash/info/old_trashed.txt.trashinfo" ]] \
   || [[ -e "$te_trash/files/old_dir" || -e "$te_trash/info/old_dir.trashinfo" ]] \
   || [[ -e "$te_trash/info/orphan_expired.trashinfo" ]] \
   || [[ -L "$te_trash/files/old_link" || -e "$te_trash/info/old_link.trashinfo" ]] \
   || [[ ! -f "$te_trash/files/old_mtime_new_trash.txt" || ! -f "$te_trash/info/old_mtime_new_trash.txt.trashinfo" ]] \
   || [[ ! -f "$te_trash/files/no_info.txt" ]] \
   || [[ ! -f "$te_trash/files/garbage_date.txt" || ! -f "$te_trash/info/garbage_date.txt.trashinfo" ]] \
   || [[ ! -f "$OUTSIDE_DIR/trash_keep/dir_referent.txt" || ! -f "$OUTSIDE_DIR/trash_keep/link_referent.txt" ]]; then
  echo -e "${RED}FAIL: action:trash_expire did not expire the exact FreeDesktop Trash set safely (ec=$te_clean_ec).${NC}"
  cat "$TEST_ENV_DIR/trash_clean.log" "$TEST_ENV_DIR/trash_sudo.calls" 2>/dev/null || true
  ls -la "$te_trash/files" "$te_trash/info" "$OUTSIDE_DIR/trash_keep" 2>/dev/null || true
  exit 1
fi

# Re-running dry-run after expiry reports clean (0 expired entries).
te_after_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$SCRIPT_DIR/cleaner.conf" --only-target-exact "System Trash" --risk medium --dry-run \
  < /dev/null > "$TEST_ENV_DIR/trash_after.log" 2>&1 || te_after_ec=$?
if [[ "$te_after_ec" -ne 0 ]] \
   || ! grep -q '^Targets: found=0 clean/missing=1 ' "$TEST_ENV_DIR/trash_after.log"; then
  echo -e "${RED}FAIL: action:trash_expire did not report clean after expiring entries.${NC}"
  cat "$TEST_ENV_DIR/trash_after.log" 2>/dev/null || true
  exit 1
fi

# Refusal when files/ is a symlink: neither the outside victim nor the .trashinfo is deleted.
te_sym_trash="$MOCK_HOME/.local/share/TrashSymlink"
mkdir -p "$te_sym_trash/info" "$OUTSIDE_DIR/trash_victim"
printf 'victim payload\n' > "$OUTSIDE_DIR/trash_victim/target.txt"
ln -s "$OUTSIDE_DIR/trash_victim" "$te_sym_trash/files"
cat > "$te_sym_trash/info/target.txt.trashinfo" <<EOF
[Trash Info]
Path=/tmp/target.txt
DeletionDate=${te_old_date}
EOF
cat > "$TEST_ENV_DIR/trash_symlink.conf" <<'EOF'
medium|System Trash|$HOME/.local/share/TrashSymlink|Trash symlink refusal|30||action:trash_expire
EOF
if ! run_test_case "Trash Expire Refuses Symlinked files/ Dry Run" 0 "trash_sym_dry.log" \
       --config "$TEST_ENV_DIR/trash_symlink.conf" --risk medium --dry-run \
   || ! grep -q '\[SYMLINK\].*Refusing to expire trash' "$TEST_ENV_DIR/trash_sym_dry.log" \
   || ! run_test_case "Trash Expire Refuses Symlinked files/ Clean" 0 "trash_sym_clean.log" \
       --config "$TEST_ENV_DIR/trash_symlink.conf" --risk medium --clean --force \
   || ! grep -q '\[SYMLINK\].*Refusing to expire trash' "$TEST_ENV_DIR/trash_sym_clean.log" \
   || [[ ! -L "$te_sym_trash/files" || ! -f "$OUTSIDE_DIR/trash_victim/target.txt" || ! -f "$te_sym_trash/info/target.txt.trashinfo" ]]; then
  echo -e "${RED}FAIL: action:trash_expire did not refuse symlinked files/ directory.${NC}"
  cat "$TEST_ENV_DIR/trash_sym_dry.log" "$TEST_ENV_DIR/trash_sym_clean.log" 2>/dev/null || true
  exit 1
fi

# Validator accepts MIN_AGE_DAYS 30 and rejects 0/empty for action:trash_expire while keeping rejection for other actions.
cat > "$TEST_ENV_DIR/trash_age_ok.conf" <<'EOF'
medium|System Trash|$HOME/.local/share/Trash|Trash expire|30||action:trash_expire
EOF
cat > "$TEST_ENV_DIR/trash_age_zero.conf" <<'EOF'
medium|System Trash|$HOME/.local/share/Trash|Trash expire|0||action:trash_expire
EOF
cat > "$TEST_ENV_DIR/trash_age_empty.conf" <<'EOF'
medium|System Trash|$HOME/.local/share/Trash|Trash expire|||action:trash_expire
EOF
if ! run_test_case "Trash Expire Accepts Positive Min Age" 0 "trash_age_ok.log" \
       --config "$TEST_ENV_DIR/trash_age_ok.conf" --check-config \
   || ! run_test_case "Trash Expire Rejects Zero Min Age" 1 "trash_age_zero.log" \
       --config "$TEST_ENV_DIR/trash_age_zero.conf" --check-config \
   || ! grep -qF "MIN_AGE_DAYS must be > 0 for action:trash_expire" "$TEST_ENV_DIR/trash_age_zero.log" \
   || ! run_test_case "Trash Expire Rejects Empty Min Age" 1 "trash_age_empty.log" \
       --config "$TEST_ENV_DIR/trash_age_empty.conf" --check-config \
   || ! grep -qF "MIN_AGE_DAYS must be > 0 for action:trash_expire" "$TEST_ENV_DIR/trash_age_empty.log"; then
  echo -e "${RED}FAIL: action:trash_expire validator age checks failed.${NC}"
  cat "$TEST_ENV_DIR/trash_age_ok.log" "$TEST_ENV_DIR/trash_age_zero.log" "$TEST_ENV_DIR/trash_age_empty.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: action:trash_expire expires by DeletionDate, refuses symlinks, requires MIN_AGE_DAYS > 0, and runs without sudo.${NC}"

# Simulate the desktop reusing Trash names during expiry.
setup_mock_env
te_trash="$MOCK_HOME/.local/share/Trash"
te_old_date=$(date -d "40 days ago" '+%Y-%m-%dT%H:%M:%S')
te_today_date=$(date '+%Y-%m-%dT%H:%M:%S')
mkdir -p "$te_trash/files" "$te_trash/info"
for te_entry in a_retrashed b_replaced c_refreshed d_expired; do
  printf 'old payload\n' > "$te_trash/files/$te_entry"
  printf '[Trash Info]\nPath=/test/%s\nDeletionDate=%s\n' "$te_entry" "$te_old_date" > "$te_trash/info/$te_entry.trashinfo"
done
printf '[Trash Info]\nPath=/test/a_retrashed\nDeletionDate=%s\n' "$te_today_date" > "$TEST_ENV_DIR/new.trashinfo"
cp -- "$te_trash/info/b_replaced.trashinfo" "$TEST_ENV_DIR/same-date.trashinfo"
printf 'replacement payload\n' > "$TEST_ENV_DIR/new-payload"
te_removed_bytes=$(cat "$te_trash/files/a_retrashed" "$te_trash/files/d_expired" "$te_trash/info/d_expired.trashinfo" | wc -c)

# Publish fresh metadata after the first payload unlink and move its payload in later.
# Also replace a queued inode with an identical date and refresh another date in place.
cat > "$TEST_ENV_DIR/bin/rm" <<'RETRASH_RM'
#!/usr/bin/env bash
set -eu
trash="$HOME/.local/share/Trash"
real_rm=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v rm)
"$real_rm" "$@"
if [[ "${!#}" == "$trash/files/a_retrashed" ]]; then
  mv -fT -- "$TEST_ENV_DIR/new.trashinfo" "$trash/info/a_retrashed.trashinfo"
  mv -fT -- "$TEST_ENV_DIR/same-date.trashinfo" "$trash/info/b_replaced.trashinfo"
  mv -fT -- "$TEST_ENV_DIR/new-payload" "$trash/files/b_replaced"
  sed 's|/test/a_retrashed|/test/c_refreshed|' "$trash/info/a_retrashed.trashinfo" > "$trash/info/c_refreshed.trashinfo"
elif [[ "${!#}" == "$trash/files/d_expired" ]]; then
  printf 'fresh payload\n' > "$trash/files/a_retrashed"
fi
RETRASH_RM
chmod +x "$TEST_ENV_DIR/bin/rm"
if ! run_test_case "Trash Expire Preserves Re-Trashed Payload And Metadata" 0 "trash_reused.log" \
       --config "$SCRIPT_DIR/cleaner.conf" --only-target-exact "System Trash" --risk medium --clean --force \
   || ! grep -Fxq 'fresh payload' "$te_trash/files/a_retrashed" \
   || ! grep -Fxq "DeletionDate=$te_today_date" "$te_trash/info/a_retrashed.trashinfo" \
   || ! grep -Fxq 'replacement payload' "$te_trash/files/b_replaced" \
   || ! grep -Fxq "DeletionDate=$te_old_date" "$te_trash/info/b_replaced.trashinfo" \
   || [[ ! -f "$te_trash/files/c_refreshed" ]] \
   || ! grep -Fxq "DeletionDate=$te_today_date" "$te_trash/info/c_refreshed.trashinfo" \
   || [[ -e "$te_trash/files/d_expired" || -e "$te_trash/info/d_expired.trashinfo" ]] \
   || ! grep -Fq "Total space permanently reclaimed: $te_removed_bytes B" "$TEST_ENV_DIR/trash_reused.log"; then
  echo -e "${RED}FAIL: Trash expiry removed or credited a reused entry.${NC}"
  cat "$TEST_ENV_DIR/trash_reused.log"
  exit 1
fi

echo -e "\n${BOLD}Test Case: Trash Expire Blocked In-Use Bytes${NC}"
setup_mock_env
te_blk_old_date=$(date -d "40 days ago" '+%Y-%m-%dT%H:%M:%S')
te_blk_today_date=$(date '+%Y-%m-%dT%H:%M:%S')
te_blk_trash="$MOCK_HOME/.local/share/TrashBlocked"
mkdir -p "$te_blk_trash/files" "$te_blk_trash/info"
truncate -s 2M "$te_blk_trash/files/expired.bin"
cat > "$te_blk_trash/info/expired.bin.trashinfo" <<EOF
[Trash Info]
Path=/tmp/expired.bin
DeletionDate=${te_blk_old_date}
EOF
truncate -s 4M "$te_blk_trash/files/recent.bin"
cat > "$te_blk_trash/info/recent.bin.trashinfo" <<EOF
[Trash Info]
Path=/tmp/recent.bin
DeletionDate=${te_blk_today_date}
EOF
cat > "$TEST_ENV_DIR/trash_blocked.conf" <<'EOF'
medium|Blocked Trash|$HOME/.local/share/TrashBlocked|Blocked trash expire|30|mock_running_proc|action:trash_expire
EOF
if ! run_test_case "Trash Expire Blocked In-Use Dry Run" 0 "trash_blocked_dry.log" \
       --config "$TEST_ENV_DIR/trash_blocked.conf" --risk medium --dry-run \
   || ! grep -qF "Skip cleanup because process 'mock_running_proc' is active; 2 MB would be reclaimable otherwise." "$TEST_ENV_DIR/trash_blocked_dry.log" \
   || ! grep -qF "Held by active processes: 2 MB (not counted above)" "$TEST_ENV_DIR/trash_blocked_dry.log" \
   || ! grep -qF "Blocked (process 'mock_running_proc' is active): Blocked Trash (2 MB)" "$TEST_ENV_DIR/trash_blocked_dry.log" \
   || ! grep -qF "In use: blocked=1 would_reclaim=2 MB" "$TEST_ENV_DIR/trash_blocked_dry.log" \
   || ! grep -qF "Total potential space savings: 0 B" "$TEST_ENV_DIR/trash_blocked_dry.log" \
   || [[ ! -f "$te_blk_trash/files/expired.bin" || ! -f "$te_blk_trash/info/expired.bin.trashinfo" ]] \
   || ! run_test_case "Trash Expire Blocked In-Use Dry Run JSON" 0 "trash_blocked_dry.json" \
       --config "$TEST_ENV_DIR/trash_blocked.conf" --risk medium --dry-run --json \
   || ! python3 - "$TEST_ENV_DIR/trash_blocked_dry.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
assert data["total_reclaimable_bytes"] == 0, data
target = data["targets"][0]
assert target["name"] == "Blocked Trash" and target["status"] == "blocked", target
assert target["bytes"] == 0, target
PY
then
  echo -e "${RED}FAIL: blocked action:trash_expire did not report expired in-use bytes like an ordinary blocked target.${NC}"
  cat "$TEST_ENV_DIR/trash_blocked_dry.log" "$TEST_ENV_DIR/trash_blocked_dry.json" 2>/dev/null || true
  exit 1
fi

# Blocked action:trash_expire with only recent entries or symlinked files/ reports 0 in-use bytes.
te_blk_recent="$MOCK_HOME/.local/share/TrashBlockedRecent"
mkdir -p "$te_blk_recent/files" "$te_blk_recent/info"
truncate -s 2M "$te_blk_recent/files/recent.bin"
cat > "$te_blk_recent/info/recent.bin.trashinfo" <<EOF
[Trash Info]
Path=/tmp/recent.bin
DeletionDate=${te_blk_today_date}
EOF
te_blk_sym="$MOCK_HOME/.local/share/TrashBlockedSymlink"
mkdir -p "$te_blk_sym/info" "$OUTSIDE_DIR/trash_blk_victim"
truncate -s 2M "$OUTSIDE_DIR/trash_blk_victim/expired.bin"
ln -s "$OUTSIDE_DIR/trash_blk_victim" "$te_blk_sym/files"
cat > "$te_blk_sym/info/expired.bin.trashinfo" <<EOF
[Trash Info]
Path=/tmp/expired.bin
DeletionDate=${te_blk_old_date}
EOF
cat > "$TEST_ENV_DIR/trash_blocked_zero.conf" <<'EOF'
medium|Recent Blocked Trash|$HOME/.local/share/TrashBlockedRecent|No expired entries|30|mock_running_proc|action:trash_expire
medium|Symlink Blocked Trash|$HOME/.local/share/TrashBlockedSymlink|Symlinked trash files|30|mock_running_proc|action:trash_expire
EOF
if ! run_test_case "Trash Expire Blocked Zero In-Use Dry Run" 0 "trash_blocked_zero.log" \
       --config "$TEST_ENV_DIR/trash_blocked_zero.conf" --risk medium --dry-run \
   || ! grep -qF "Recent Blocked Trash: Skip cleanup because process 'mock_running_proc' is active." "$TEST_ENV_DIR/trash_blocked_zero.log" \
   || ! grep -qF "Symlink Blocked Trash: Skip cleanup because process 'mock_running_proc' is active." "$TEST_ENV_DIR/trash_blocked_zero.log" \
   || grep -q "would be reclaimable otherwise" "$TEST_ENV_DIR/trash_blocked_zero.log" \
   || grep -qF "Held by active processes:" "$TEST_ENV_DIR/trash_blocked_zero.log" \
   || grep -q '^In use:' "$TEST_ENV_DIR/trash_blocked_zero.log"; then
  echo -e "${RED}FAIL: blocked action:trash_expire with no expired entries or invalid layout reported non-zero in-use bytes.${NC}"
  cat "$TEST_ENV_DIR/trash_blocked_zero.log" 2>/dev/null || true
  exit 1
fi

# Real run records blocked action:trash_expire in-use bytes in the result report and saved --report.
mkdir -p "$MOCK_HOME/.cache"
printf 'sibling\n' > "$MOCK_HOME/.cache/trash_blk_sibling.bin"
cat > "$TEST_ENV_DIR/trash_blocked_clean.conf" <<'EOF'
medium|Blocked Trash|$HOME/.local/share/TrashBlocked|Blocked trash expire|30|mock_running_proc|action:trash_expire
safe|Sibling Cache|$HOME/.cache/trash_blk_sibling.bin|Cleaned sibling|0||
EOF
if ! run_test_case "Trash Expire Blocked In-Use Result Report" 0 "trash_blocked_clean.log" \
       --config "$TEST_ENV_DIR/trash_blocked_clean.conf" --risk medium --clean --force \
   || ! grep -qxF "In use: blocked=1 would_reclaim=2 MB" "$TEST_ENV_DIR/trash_blocked_clean.log" \
   || [[ ! -f "$te_blk_trash/files/expired.bin" || -e "$MOCK_HOME/.cache/trash_blk_sibling.bin" ]] \
   || ! run_test_case "Trash Expire Blocked In-Use Saved Report" 0 "trash_blocked_report.log" --report \
   || ! grep -qxF "In use: blocked=1 would_reclaim=2 MB" "$TEST_ENV_DIR/trash_blocked_report.log"; then
  echo -e "${RED}FAIL: blocked action:trash_expire in-use bytes missing from clean result report or --report.${NC}"
  cat "$TEST_ENV_DIR/trash_blocked_clean.log" "$TEST_ENV_DIR/trash_blocked_report.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: blocked action:trash_expire reports expired in-use bytes and returns 0 when nothing is expired or layout is invalid.${NC}"

echo -e "\n${BOLD}Test Case: Trash Expire Guards (Unsearchable files/, Ownership, Timeout Reset)${NC}"
setup_mock_env
te_guard_old_date=$(date -d "40 days ago" '+%Y-%m-%dT%H:%M:%S')

# (1) Unsearchable or unreadable files/ must be rejected (both dry-run and clean),
# and a mid-run chmod 000 on files/ must never delete a .trashinfo whose payload cannot be checked.
if [[ "$EUID" -ne 0 ]]; then
  te_noexec_trash="$MOCK_HOME/.local/share/TrashNoExec"
  mkdir -p "$te_noexec_trash/files" "$te_noexec_trash/info"
  printf 'stranded payload\n' > "$te_noexec_trash/files/doc.txt"
  cat > "$te_noexec_trash/info/doc.txt.trashinfo" <<EOF
[Trash Info]
Path=/tmp/doc.txt
DeletionDate=${te_guard_old_date}
EOF
  cat > "$TEST_ENV_DIR/trash_noexec.conf" <<'EOF'
medium|System Trash|$HOME/.local/share/TrashNoExec|Trash unsearchable files|30||action:trash_expire
EOF
  for te_mode in 000 400 100; do
    chmod "$te_mode" "$te_noexec_trash/files"
    te_ne_dry_ec=0
    PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
      --config "$TEST_ENV_DIR/trash_noexec.conf" --risk medium --dry-run --json \
      < /dev/null > "$TEST_ENV_DIR/trash_ne_dry_${te_mode}.json" 2>&1 || te_ne_dry_ec=$?
    te_ne_clean_ec=0
    PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
      --config "$TEST_ENV_DIR/trash_noexec.conf" --risk medium --clean --force \
      < /dev/null > "$TEST_ENV_DIR/trash_ne_clean_${te_mode}.log" 2>&1 || te_ne_clean_ec=$?
    chmod 755 "$te_noexec_trash/files"
    if [[ "$te_ne_dry_ec" -ne 0 || "$te_ne_clean_ec" -ne 0 ]] \
       || ! grep -qF "invalid trash directory '$te_noexec_trash/files'" "$TEST_ENV_DIR/trash_ne_clean_${te_mode}.log" \
       || [[ ! -f "$te_noexec_trash/info/doc.txt.trashinfo" || ! -f "$te_noexec_trash/files/doc.txt" ]] \
       || ! python3 - "$TEST_ENV_DIR/trash_ne_dry_${te_mode}.json" "$te_noexec_trash/files" <<'PY'
import json, sys
doc = json.load(open(sys.argv[1]))
assert doc["total_reclaimable_bytes"] == 0, doc
t = doc["targets"]
assert len(t) == 1 and t[0]["status"] == "skipped" and "invalid trash directory" in t[0]["reason"] and sys.argv[2] in t[0]["reason"], t
PY
    then
      echo -e "${RED}FAIL: action:trash_expire did not reject mode ${te_mode} files/ or stranded payload.${NC}"
      cat "$TEST_ENV_DIR/trash_ne_dry_${te_mode}.json" "$TEST_ENV_DIR/trash_ne_clean_${te_mode}.log" 2>/dev/null || true
      exit 1
    fi
  done

  # Mid-run chmod 000 on files/ between entries must fail the run and preserve the second .trashinfo and payload.
  te_race_trash="$MOCK_HOME/.local/share/TrashRace"
  mkdir -p "$te_race_trash/files" "$te_race_trash/info"
  printf 'first payload\n' > "$te_race_trash/files/a_first.txt"
  printf 'second payload\n' > "$te_race_trash/files/b_second.txt"
  cat > "$te_race_trash/info/a_first.txt.trashinfo" <<EOF
[Trash Info]
Path=/tmp/a_first.txt
DeletionDate=${te_guard_old_date}
EOF
  cat > "$te_race_trash/info/b_second.txt.trashinfo" <<EOF
[Trash Info]
Path=/tmp/b_second.txt
DeletionDate=${te_guard_old_date}
EOF
  cat > "$TEST_ENV_DIR/trash_race.conf" <<'EOF'
medium|System Trash|$HOME/.local/share/TrashRace|Trash mid-run unsearchable files|30||action:trash_expire
EOF
  cat > "$TEST_ENV_DIR/bin/rm" <<EOF
#!/usr/bin/env bash
real_rm=\$(PATH="\${PATH#"$TEST_ENV_DIR/bin:"}" command -v rm)
"\$real_rm" "\$@"
rc=\$?
for arg in "\$@"; do
  if [[ "\$arg" == "$te_race_trash/files/a_first.txt" ]]; then
    chmod 000 "$te_race_trash/files"
  fi
done
exit "\$rc"
EOF
  chmod +x "$TEST_ENV_DIR/bin/rm"
  te_race_ec=0
  PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
    --config "$TEST_ENV_DIR/trash_race.conf" --risk medium --clean --force \
    < /dev/null > "$TEST_ENV_DIR/trash_race.log" 2>&1 || te_race_ec=$?
  rm -f "$TEST_ENV_DIR/bin/rm"
  chmod 755 "$te_race_trash/files"
  if [[ "$te_race_ec" -ne 1 ]] \
     || [[ ! -f "$te_race_trash/info/b_second.txt.trashinfo" || ! -f "$te_race_trash/files/b_second.txt" ]]; then
    echo -e "${RED}FAIL: trash_expire_run deleted .trashinfo when files/ became unsearchable mid-run (ec=$te_race_ec).${NC}"
    cat "$TEST_ENV_DIR/trash_race.log" 2>/dev/null || true
    exit 1
  fi
fi

# (2) Ownership: refuse trash dir, info/, or files/ not owned by effective user (dry-run & clean consistent),
# and skip .trashinfo files not owned by the effective user.
if [[ -d /usr/share && ! -O /usr/share ]]; then
  cat > "$TEST_ENV_DIR/trash_foreign_dir.conf" <<'EOF'
medium|Foreign Trash|/usr/share|Trash dir not owned by user|30||action:trash_expire
EOF
  te_fd_dry_ec=0
  PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
    --config "$TEST_ENV_DIR/trash_foreign_dir.conf" --risk medium --dry-run --json \
    < /dev/null > "$TEST_ENV_DIR/trash_fd_dry.json" 2>&1 || te_fd_dry_ec=$?
  if [[ "$te_fd_dry_ec" -ne 0 ]] \
     || ! python3 - "$TEST_ENV_DIR/trash_fd_dry.json" <<'PY'
import json, sys
doc = json.load(open(sys.argv[1]))
t = doc["targets"]
assert len(t) == 1 and t[0]["status"] == "skipped" and t[0]["reason"] == "invalid trash directory '/usr/share'", t
PY
  then
    echo -e "${RED}FAIL: action:trash_expire did not refuse non-owned trash directory /usr/share.${NC}"
    cat "$TEST_ENV_DIR/trash_fd_dry.json" 2>/dev/null || true
    exit 1
  fi
fi

if command -v fakeroot >/dev/null 2>&1; then
  if ! fakeroot -- bash -s "$CLEANER_SH" "$TEST_ENV_DIR" "$MOCK_HOME" "$te_guard_old_date" <<'FAKEROOT_TRASH'
set -euo pipefail
cleaner_sh="$1"
test_env="$2"
mock_home="$3"
old_date="$4"

check_refused_dir() {
  local label="$1" chown_rel="$2"
  local tdir="$mock_home/.local/share/TrashOwn_${label}"
  mkdir -p "$tdir/files" "$tdir/info"
  printf 'other user payload\n' > "$tdir/files/doc.txt"
  cat > "$tdir/info/doc.txt.trashinfo" <<EOF
[Trash Info]
Path=/tmp/doc.txt
DeletionDate=${old_date}
EOF
  local bad_target="$tdir"
  [[ -n "$chown_rel" ]] && bad_target="$tdir/$chown_rel"
  chown 1000:1000 "$bad_target"
  cat > "$test_env/trash_own_${label}.conf" <<EOF
medium|System Trash|${tdir}|Ownership check ${label}|30||action:trash_expire
EOF
  PATH="$test_env/bin:$PATH" HOME="$mock_home" "$cleaner_sh" \
    --config "$test_env/trash_own_${label}.conf" --risk medium --dry-run --json \
    < /dev/null > "$test_env/trash_own_${label}_dry.json"
  python3 - "$test_env/trash_own_${label}_dry.json" "$bad_target" <<'PY'
import json, sys
doc = json.load(open(sys.argv[1]))
assert doc["total_reclaimable_bytes"] == 0, doc
t = doc["targets"]
assert len(t) == 1 and t[0]["status"] == "skipped" and t[0]["reason"] == f"invalid trash directory '{sys.argv[2]}'", t
PY
  PATH="$test_env/bin:$PATH" HOME="$mock_home" "$cleaner_sh" \
    --config "$test_env/trash_own_${label}.conf" --risk medium --clean --force \
    < /dev/null > "$test_env/trash_own_${label}_clean.log" 2>&1
  grep -qF "invalid trash directory '${bad_target}'" "$test_env/trash_own_${label}_clean.log"
  [[ -f "$tdir/files/doc.txt" && -f "$tdir/info/doc.txt.trashinfo" ]]
}

check_refused_dir root ""
check_refused_dir info "info"
check_refused_dir files "files"

# Owned trash dir with one owned .trashinfo and one foreign .trashinfo: only the owned entry expires.
tdir="$mock_home/.local/share/TrashOwn_entry"
mkdir -p "$tdir/files" "$tdir/info"
printf 'mine\n' > "$tdir/files/mine.txt"
printf 'other\n' > "$tdir/files/other.txt"
cat > "$tdir/info/mine.txt.trashinfo" <<EOF
[Trash Info]
Path=/tmp/mine.txt
DeletionDate=${old_date}
EOF
cat > "$tdir/info/other.txt.trashinfo" <<EOF
[Trash Info]
Path=/tmp/other.txt
DeletionDate=${old_date}
EOF
chown 1000:1000 "$tdir/info/other.txt.trashinfo" "$tdir/files/other.txt"
cat > "$test_env/trash_own_entry.conf" <<EOF
medium|System Trash|${tdir}|Ownership per-entry|30||action:trash_expire
EOF
PATH="$test_env/bin:$PATH" HOME="$mock_home" "$cleaner_sh" \
  --config "$test_env/trash_own_entry.conf" --risk medium --dry-run --debug \
  < /dev/null > "$test_env/trash_own_entry_dry.log" 2>&1
grep -qF "1 expired" "$test_env/trash_own_entry_dry.log"
PATH="$test_env/bin:$PATH" HOME="$mock_home" "$cleaner_sh" \
  --config "$test_env/trash_own_entry.conf" --risk medium --clean --force \
  < /dev/null > "$test_env/trash_own_entry_clean.log" 2>&1
[[ ! -e "$tdir/files/mine.txt" && ! -e "$tdir/info/mine.txt.trashinfo" ]]
[[ -f "$tdir/files/other.txt" && -f "$tdir/info/other.txt.trashinfo" ]]
FAKEROOT_TRASH
  then
    echo -e "${RED}FAIL: action:trash_expire ownership checks under fakeroot failed.${NC}"
    exit 1
  fi
else
  echo -e "${YELLOW}SKIP: fakeroot is not installed; the action:trash_expire ownership checks did not run.${NC}"
fi

# (5) ACTION_TIMED_OUT must reset before each action so a failing trash_expire after an earlier timeout prints "failed", not "timed out".
if [[ "$EUID" -ne 0 ]] && command -v timeout >/dev/null 2>&1; then
  te_to_uv="$MOCK_HOME/.cache/uv_timeout"
  te_to_trash="$MOCK_HOME/.local/share/TrashAfterTimeout"
  mkdir -p "$te_to_uv" "$te_to_trash/files/locked_dir" "$te_to_trash/info"
  printf 'uv data\n' > "$te_to_uv/data.bin"
  printf 'locked child\n' > "$te_to_trash/files/locked_dir/child.txt"
  cat > "$te_to_trash/info/locked_dir.trashinfo" <<EOF
[Trash Info]
Path=/tmp/locked_dir
DeletionDate=${te_guard_old_date}
EOF
  # Force the trash removal to fail; a read-only directory no longer does (it is unlocked first).
  cat > "$TEST_ENV_DIR/bin/rm" <<'TRASH_TO_RM'
#!/usr/bin/env bash
for arg; do
  [[ "$arg" == */TrashAfterTimeout/files/locked_dir ]] && exit 1
done
real_rm=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v rm)
exec "$real_rm" "$@"
TRASH_TO_RM
  chmod +x "$TEST_ENV_DIR/bin/rm"
  cat > "$TEST_ENV_DIR/bin/uv" <<'SLOW_UV'
#!/usr/bin/env bash
sleep 3
exit 0
SLOW_UV
  chmod +x "$TEST_ENV_DIR/bin/uv"
  cat > "$TEST_ENV_DIR/trash_after_timeout.conf" <<'EOF'
safe|Slow UV|$HOME/.cache/uv_timeout|Slow uv action|0||action:uv_cache_prune
medium|System Trash|$HOME/.local/share/TrashAfterTimeout|Failing trash expire after timeout|30||action:trash_expire
EOF
  te_to_ec=0
  PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
    --config "$TEST_ENV_DIR/trash_after_timeout.conf" --risk medium --action-timeout 1 --clean --force \
    < /dev/null > "$TEST_ENV_DIR/trash_after_timeout.log" 2>&1 || te_to_ec=$?
  rm -f "$TEST_ENV_DIR/bin/rm"
  if [[ "$te_to_ec" -ne 1 ]] \
     || ! grep -qF "Action 'action:uv_cache_prune' for 'Slow UV' timed out after 1 seconds." "$TEST_ENV_DIR/trash_after_timeout.log" \
     || ! grep -qF "Action 'action:trash_expire' for 'System Trash' failed." "$TEST_ENV_DIR/trash_after_timeout.log" \
     || grep -qF "Action 'action:trash_expire' for 'System Trash' timed out" "$TEST_ENV_DIR/trash_after_timeout.log" \
     || [[ ! -f "$te_to_trash/files/locked_dir/child.txt" || ! -f "$te_to_trash/info/locked_dir.trashinfo" ]]; then
    echo -e "${RED}FAIL: failing action:trash_expire after an earlier action timeout misreported timeout (ec=$te_to_ec).${NC}"
    cat "$TEST_ENV_DIR/trash_after_timeout.log" 2>/dev/null || true
    exit 1
  fi
fi
echo -e "${GREEN}PASS: action:trash_expire guards unsearchable files/, enforces ownership, and resets ACTION_TIMED_OUT.${NC}"

# 6b. A package-cache action credits only what left its directory, not the planned
# cache size: paccache -rk1 keeps the newest packages, and may remove nothing.
setup_mock_env
pk_dir="$OUTSIDE_DIR/paccache_keep"
mkdir -p "$pk_dir"
cat > "$TEST_ENV_DIR/paccache_keep.conf" <<EOF
medium|Pacman Cache (Keep 1)|$pk_dir|pacman cache|0||action:paccache_keep1
EOF
for pk_case in "prune|1 MB" "keep-all|0 B"; do
  dd if=/dev/zero of="$pk_dir/new.pkg.tar.zst" bs=1M count=2 status=none
  dd if=/dev/zero of="$pk_dir/old.pkg.tar.zst" bs=1M count=1 status=none
  pk_rm=""
  [[ "${pk_case%%|*}" == prune ]] && pk_rm="rm -f -- '$pk_dir/old.pkg.tar.zst'"
  printf '#!/usr/bin/env bash\n%s\nexit 0\n' "$pk_rm" > "$TEST_ENV_DIR/bin/paccache"
  chmod +x "$TEST_ENV_DIR/bin/paccache"
  if ! run_test_case "Package Cache Action Credits Removed Bytes (${pk_case%%|*})" 0 "paccache_keep_${pk_case%%|*}.log" \
         --config "$TEST_ENV_DIR/paccache_keep.conf" --clean --force --risk medium \
     || ! grep -qxF "Reclaimed: quarantined=0 B permanent=${pk_case#*|}" "$TEST_ENV_DIR/paccache_keep_${pk_case%%|*}.log" \
     || ! grep -qF "  3 MB medium Pacman Cache (Keep 1) $pk_dir (cache size; the action may keep part)" "$TEST_ENV_DIR/paccache_keep_${pk_case%%|*}.log"; then
    echo -e "${RED}FAIL: package-cache action (${pk_case%%|*}) credited the planned cache size instead of the removed bytes, or the plan lost its cache-size note.${NC}"
    cat "$TEST_ENV_DIR/paccache_keep_${pk_case%%|*}.log" 2>/dev/null || true
    exit 1
  fi
done
echo -e "${GREEN}PASS: package-cache actions credit only the bytes that left the cache and label the plan size as the cache size.${NC}"

# 7. --interactive shows "size at run time" rather than 0 B for user-level prune actions.
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/uv"
printf 'uv-entry\n' > "$MOCK_HOME/.cache/uv/entry.bin"
cat > "$TEST_ENV_DIR/user_action_interactive.conf" <<'EOF'
safe|UV Cache|$HOME/.cache/uv|uv package manager cache (uv cache prune: unreachable entries only)|0|uv|action:uv_cache_prune
EOF
echo -e "\n${BOLD}Test Case: User Action Interactive Shows Run-Time Size${NC}"
inter_log="$TEST_ENV_DIR/user_action_interactive.log"
inter_ec=0
printf 'y\n' | PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/user_action_interactive.conf" --interactive > "$inter_log" 2>&1 || inter_ec=$?
if [[ $inter_ec -eq 0 ]] \
   && grep -q "Clean target 'UV Cache' (size at run time) at" "$inter_log" \
   && ! grep -q "Clean target 'UV Cache' (0 B)" "$inter_log"; then
  echo -e "${GREEN}PASS: --interactive shows 'size at run time' for user-level prune actions.${NC}"
else
  echo -e "${RED}FAIL: --interactive did not show 'size at run time' for user-level prune action (ec=$inter_ec).${NC}"
  cat "$inter_log"
  exit 1
fi

# An aged quarantine run killed mid-loop (after the first moved file) must
# retain its pending mapping and both trees. An uninterrupted run completes
# the single record after verifying the moves.
setup_mock_env
aged_int_target="$MOCK_HOME/.cache/aged_interrupted"
mkdir -p "$aged_int_target"
printf 'first-aged\n' > "$aged_int_target/first.txt"
printf 'second-aged\n' > "$aged_int_target/second.txt"
touch -d '10 days ago' "$aged_int_target/first.txt" "$aged_int_target/second.txt"
cat > "$TEST_ENV_DIR/aged_interrupted.conf" <<'EOF'
safe|Aged Interrupted|$HOME/.cache/aged_interrupted|Aged target interrupted mid-loop|7||
EOF
cat > "$TEST_ENV_DIR/bin/python3" <<'KILL_PY'
#!/usr/bin/env bash
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
  case "${@: -2:1}" in
    *aged_interrupted*)
      if [[ -f "$TEST_ENV_DIR/aged_mv_once" ]]; then
        kill -9 "$AGED_CLEANER_PID"
        exit 1
      fi
      : > "$TEST_ENV_DIR/aged_mv_once"
      "$real_py" "$@"
      exit $?
      ;;
  esac
fi
exec "$real_py" "$@"
KILL_PY
cat > "$TEST_ENV_DIR/bin/mv" <<'KILL_MV'
#!/usr/bin/env bash
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
if [[ "$*" == *"--no-copy"* ]]; then
  case "${@: -2:1}" in
    *aged_interrupted*)
      if [[ -f "$TEST_ENV_DIR/aged_mv_once" ]]; then
        kill -9 "$AGED_CLEANER_PID"
        exit 1
      fi
      : > "$TEST_ENV_DIR/aged_mv_once"
      "$real_mv" "$@"
      exit $?
      ;;
  esac
fi
exec "$real_mv" "$@"
KILL_MV
chmod +x "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"

echo -e "\n${BOLD}Test Case: Trash Aged Interrupted Keeps Metadata${NC}"
aged_int_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" bash -c 'export AGED_CLEANER_PID=$$; exec "$@"' _ "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/aged_interrupted.conf" --clean --trash --force \
  < /dev/null > "$TEST_ENV_DIR/aged_interrupted.log" 2>&1 || aged_int_ec=$?
rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
if [[ -f "$MOCK_HOME/.cache/linux-cleaner/cleaner.lock" ]]; then
  flock -w 5 "$MOCK_HOME/.cache/linux-cleaner/cleaner.lock" true 2>/dev/null || true
fi
aged_int_meta=$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -name quarantine.meta -print -quit 2>/dev/null)
if [[ "$aged_int_ec" -ne 137 ]] \
   || [[ ! -f "$aged_int_meta" ]] \
   || [[ "$(grep -c '^pending-aged|0_Aged_Interrupted|' "$aged_int_meta")" -ne 1 ]] \
   || [[ -f "$aged_int_target/first.txt" && -f "$aged_int_target/second.txt" ]] \
   || [[ ! -f "$aged_int_target/first.txt" && ! -f "$aged_int_target/second.txt" ]]; then
  echo -e "${RED}FAIL: interrupted aged quarantine did not leave exactly one moved file and one quarantine.meta record (ec=$aged_int_ec).${NC}"
  cat "$aged_int_meta" "$TEST_ENV_DIR/aged_interrupted.log" 2>/dev/null || true
  exit 1
fi
aged_int_sess="${aged_int_meta%/*}"
aged_int_stage="$aged_int_sess/0_Aged_Interrupted"
aged_int_name=$(find "$aged_int_stage" -type f -printf '%f')
if [[ -z "$aged_int_name" ]] \
   || ! run_test_case "Restore Interrupted Aged Quarantine" 0 aged_interrupted_restore.log --restore latest \
   || ! grep -qx first-aged "$aged_int_target/first.txt" \
   || ! grep -qx second-aged "$aged_int_target/second.txt" \
   || [[ -e "$aged_int_sess" ]]; then
  echo "FAIL: restore did not recover the verified staged leaf and retire the interrupted aged session."
  cat "$TEST_ENV_DIR/aged_interrupted_restore.log" 2>/dev/null || true
  exit 1
fi
# Exercise a separate uninterrupted run now that the interrupted session retired cleanly.
touch -d '10 days ago' "$aged_int_target/first.txt" "$aged_int_target/second.txt"
if ! run_test_case "Uninterrupted Aged Quarantine Single Record" 0 "aged_uninterrupted.log" \
       --config "$TEST_ENV_DIR/aged_interrupted.conf" --clean --trash --force; then
  exit 1
fi
aged_unint_meta=$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -name quarantine.meta -print -quit 2>/dev/null)
if [[ ! -f "$aged_unint_meta" ]] \
   || [[ "$(wc -l < "$aged_unint_meta")" -ne 1 ]] \
   || [[ "$(grep -c '^aged|0_Aged_Interrupted|' "$aged_unint_meta")" -ne 1 ]]; then
  echo -e "${RED}FAIL: uninterrupted aged quarantine did not write exactly one metadata record.${NC}"
  cat "$aged_unint_meta" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: interrupted aged quarantine records per-leaf identities and restores verified staged leaves cleanly.${NC}"

# A failed metadata sync must stop the loop before its first move.
setup_mock_env
aged_stop_target="$MOCK_HOME/.cache/aged_meta_stop"
mkdir -p "$aged_stop_target"
printf 'first-aged\n' > "$aged_stop_target/first.txt"
printf 'second-aged\n' > "$aged_stop_target/second.txt"
printf 'third-aged\n' > "$aged_stop_target/third.txt"
touch -d '10 days ago' "$aged_stop_target/first.txt" "$aged_stop_target/second.txt" "$aged_stop_target/third.txt"
cat > "$TEST_ENV_DIR/aged_meta_stop.conf" <<'EOF'
safe|Aged Meta Stop|$HOME/.cache/aged_meta_stop|Aged target whose metadata append fails|7||
EOF
cat > "$TEST_ENV_DIR/bin/sync" <<'META_SYNC'
#!/usr/bin/env bash
[[ "${!#}" != */quarantine.meta ]] || exit 1
exec /usr/bin/sync "$@"
META_SYNC
chmod +x "$TEST_ENV_DIR/bin/sync"

aged_stop_ok=true
if ! run_test_case "Trash Aged Metadata Append Failure Stops Moves" 1 "aged_meta_stop.log" \
     --config "$TEST_ENV_DIR/aged_meta_stop.conf" --clean --trash --force; then
  aged_stop_ok=false
fi
rm -f "$TEST_ENV_DIR/bin/sync"
aged_stop_session=$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -mindepth 1 -maxdepth 1 -type d -print -quit 2>/dev/null || true)
aged_stop_left=0
for aged_stop_name in first.txt second.txt third.txt; do
  if [[ -f "$aged_stop_target/$aged_stop_name" ]]; then
    aged_stop_left=$((aged_stop_left + 1))
  fi
done
aged_stop_moved=0
if [[ -n "$aged_stop_session" ]]; then
  aged_stop_moved=$(find "$aged_stop_session" -type f ! -name quarantine.meta ! -name '.aged-manifest.*' | wc -l)
fi
if [[ "$aged_stop_ok" == true && "$aged_stop_left" -eq 3 && "$aged_stop_moved" -eq 0 ]] \
   && [[ -n "$aged_stop_session" && -d "$aged_stop_session/0_Aged_Meta_Stop" \
         && -f "$aged_stop_session/.aged-manifest.0_Aged_Meta_Stop" ]] \
   && grep -q '^pending-aged|0_Aged_Meta_Stop|' "$aged_stop_session/quarantine.meta"; then
  echo -e "${GREEN}PASS: a failed metadata sync kept all three aged files in place and retained staged artifacts alongside the appended row.${NC}"
else
  echo -e "${RED}FAIL: aged metadata append failure did not stop before moving files or dropped post-write staged artifacts (left=$aged_stop_left moved=$aged_stop_moved).${NC}"
  cat "$TEST_ENV_DIR/aged_meta_stop.log" 2>/dev/null || true
  find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -print 2>/dev/null || true
  exit 1
fi

# Pre-write stage_quarantine_mapping failures must remove empty aged staging and
# .aged-manifest.* sidecars so zero unrecorded entries remain, while post-write
# sync failures keep staged artifacts alongside the appended metadata row.
setup_mock_env
if ! python3 - "$CLEANER_SH" "$MOCK_HOME" "$TEST_ENV_DIR" <<'AGED_STAGE_PREWRITE_PY'; then
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

cleaner, home, work = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3])
base = home / ".cache/linux-cleaner/quarantine"
real_mv = shutil.which("mv")
real_py = sys.executable
real_sync = shutil.which("sync")
env = dict(os.environ, HOME=str(home), PATH=f"{work}/bin:{os.environ['PATH']}", NO_COLOR="1")

def run_cmd(*args, rc=0, extra_env=None):
    run_env = dict(env)
    if extra_env:
        run_env.update(extra_env)
    p = subprocess.run([cleaner, *args], env=run_env, capture_output=True, text=True, check=False)
    assert p.returncode == rc, (args, p.returncode, p.stdout, p.stderr)
    return p

def stub(name, script):
    path = work / "bin" / name
    path.write_text("#!/usr/bin/env bash\nset -eu\n" + script, encoding="utf-8")
    path.chmod(0o755)
    return path

def reset_quarantine():
    if base.exists():
        shutil.rmtree(base)

def make_aged(dirname, rel, content):
    root = home / ".cache" / dirname
    if root.exists():
        shutil.rmtree(root)
    f = root / rel
    f.parent.mkdir(parents=True, exist_ok=True)
    f.write_text(content, encoding="utf-8")
    os.utime(f, (1, 1))
    return root, f

# 1. Post-write sync failure on target 0 (aged) retains staged dir + manifest
#    alongside the appended pending-aged row, while target 1 (aged) hitting
#    quarantine_write_failed=true pre-write cleans up its empty dir + manifest.
reset_quarantine()
pw0_dir, pw0_file = make_aged("aged_pw_sync0", "sub/a.txt", "pw0\n")
pw1_dir, pw1_file = make_aged("aged_pw_skip1", "sub/b.txt", "pw1\n")
cfg_pw = work / "aged_pw_mixed.conf"
cfg_pw.write_text(
    f"safe|Aged PostSync|{pw0_dir}|post-write sync failure|7||\n"
    f"safe|Aged PreWriteBlocked|{pw1_dir}|pre-write blocked after failure|7||\n",
    encoding="utf-8",
)
sync_stub = stub("sync", f"""
[[ "${{!#}}" != */quarantine.meta ]] || exit 1
exec "{real_sync}" "$@"
""")
try:
    run_cmd("--config", str(cfg_pw), "--clean", "--trash", "--force", rc=1)
finally:
    sync_stub.unlink(missing_ok=True)

sess_pw, = base.iterdir()
assert pw0_file.read_text(encoding="utf-8") == "pw0\n"
assert pw1_file.read_text(encoding="utf-8") == "pw1\n"
assert (sess_pw / "0_Aged_PostSync").is_dir()
assert (sess_pw / ".aged-manifest.0_Aged_PostSync").is_file()
meta_pw = (sess_pw / "quarantine.meta").read_text(encoding="utf-8")
assert meta_pw.startswith("pending-aged|0_Aged_PostSync|") and "1_Aged_PreWriteBlocked" not in meta_pw, meta_pw
assert not (sess_pw / "1_Aged_PreWriteBlocked").exists() and not (sess_pw / "1_Aged_PreWriteBlocked").is_symlink()
assert not (sess_pw / ".aged-manifest.1_Aged_PreWriteBlocked").exists()
ls_pw = json.loads(run_cmd("--list-sessions", "--json").stdout)
assert ls_pw["sessions"][0]["unrecorded_entry_count"] == 0, ls_pw

# 2. Pre-write EACCES on quarantine.meta (stage-meta exit 2 and no-Python open
#    refusal) cleans up empty aged staging and .aged-manifest.* sidecars.
if os.geteuid() != 0:
    hide_py = work / "aged_prewrite_hide_py.env"
    hide_py.write_text(
        'command() {\n'
        '  if [[ "$*" == "-v python3" ]]; then return 1; fi\n'
        '  builtin command "$@"\n'
        '}\n'
        'python3() { return 127; }\n',
        encoding="utf-8",
    )
    for mode, extra_env in (("python", None), ("nopython", {"BASH_ENV": str(hide_py)})):
        reset_quarantine()
        rec_dir = home / ".cache" / f"aged_pre_rec_{mode}"
        if rec_dir.exists():
            shutil.rmtree(rec_dir)
        rec_dir.mkdir(parents=True)
        (rec_dir / "keep.txt").write_text(f"rec-{mode}\n", encoding="utf-8")
        ro_dir, ro_file = make_aged(f"aged_pre_ro_{mode}", "sub/old.txt", f"ro-{mode}\n")
        blk_dir, blk_file = make_aged(f"aged_pre_blk_{mode}", "old2.txt", f"blk-{mode}\n")
        cfg_ro = work / f"aged_pre_ro_{mode}.conf"
        cfg_ro.write_text(
            f"safe|Recorded Sibling|{rec_dir}|records meta then chmods it read-only|0||\n"
            f"safe|Aged Prewrite RO|{ro_dir}|hits pre-write EACCES on quarantine.meta|7||\n"
            f"safe|Aged Prewrite After|{blk_dir}|hits quarantine_write_failed pre-write|7||\n",
            encoding="utf-8",
        )
        chmod_hook = f"""
if [[ $# -ge 2 && "${{@: -2:1}}" == "{rec_dir}" ]]; then
  dest="${{!#}}"
  chmod u-w "${{dest%/*}}/quarantine.meta"
fi
"""
        mv_ro = stub("mv", f"""
"{real_mv}" "$@" || exit $?
if [[ "$*" == *"--no-copy"* ]]; then
{chmod_hook}
fi
""")
        py_ro = stub("python3", f"""
"{real_py}" "$@" || exit $?
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
{chmod_hook}
fi
""")
        try:
            run_cmd("--config", str(cfg_ro), "--clean", "--trash", "--force", "--no-sudo",
                    rc=1, extra_env=extra_env)
        finally:
            mv_ro.unlink(missing_ok=True)
            py_ro.unlink(missing_ok=True)
        sess_ro, = base.iterdir()
        assert not rec_dir.exists()
        assert ro_file.read_text(encoding="utf-8") == f"ro-{mode}\n"
        assert blk_file.read_text(encoding="utf-8") == f"blk-{mode}\n"
        assert not (sess_ro / "1_Aged_Prewrite_RO").exists() and not (sess_ro / "1_Aged_Prewrite_RO").is_symlink(), mode
        assert not (sess_ro / ".aged-manifest.1_Aged_Prewrite_RO").exists(), mode
        assert not (sess_ro / "2_Aged_Prewrite_After").exists() and not (sess_ro / "2_Aged_Prewrite_After").is_symlink(), mode
        assert not (sess_ro / ".aged-manifest.2_Aged_Prewrite_After").exists(), mode
        meta_ro = (sess_ro / "quarantine.meta").read_text(encoding="utf-8")
        assert meta_ro.startswith("full|0_Recorded_Sibling|") and "pending-aged" not in meta_ro, (mode, meta_ro)
        ls_ro = json.loads(run_cmd("--list-sessions", "--json").stdout)
        assert ls_ro["corrupted_count"] == 0, (mode, ls_ro)
        assert ls_ro["sessions"][0]["unrecorded_entry_count"] == 0, (mode, ls_ro)
        assert ls_ro["sessions"][0]["problem_record_count"] == 0, (mode, ls_ro)
        assert ls_ro["sessions"][0]["healthy"] is True, (mode, ls_ro)
        run_cmd("--restore", sess_ro.name, rc=0)
        assert (rec_dir / "keep.txt").read_text(encoding="utf-8") == f"rec-{mode}\n"
        assert not base.exists()
AGED_STAGE_PREWRITE_PY
  echo -e "${RED}FAIL: Pre-Write stage_quarantine_mapping Cleanup failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: pre-write stage_quarantine_mapping failures remove empty aged staging and manifests while post-write sync failures retain them.${NC}"

# A mutating run (--clean, --restore, --purge-sessions) takes an exclusive
# non-blocking flock on $HOME/.cache/linux-cleaner/cleaner.lock and refuses a
# concurrent mutating run with exit 1 and nothing deleted, while refusing a
# symlinked lock path. Dry-run and read-only modes never take the lock.
setup_mock_env
# Seed a saved report before locking so --report has a report to read while locked.
if ! run_test_case "Concurrent Run Lock Seed Report" 0 "concurrent_lock_seed.log" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --only-target Aurman --clean --force; then
  exit 1
fi
mkdir -p "$MOCK_HOME/.cache/aurman"
echo "dummy aurman pkg" > "$MOCK_HOME/.cache/aurman/pkg1.tar.zst"

lock_dir="$MOCK_HOME/.cache/linux-cleaner"
lock_file="$lock_dir/cleaner.lock"
(umask 077; mkdir -p "$lock_dir")
q_lock_sess="$lock_dir/quarantine/2026-02-02_00-00-00"
mkdir -p "$q_lock_sess/0_Lock_Target"
printf 'quarantined-payload\n' > "$q_lock_sess/0_Lock_Target/item.txt"
printf 'full|0_Lock_Target|%s/.cache/lock_restored|false|%s|%s\n' \
  "$MOCK_HOME" "$(id -u)" "$(id -g)" > "$q_lock_sess/quarantine.meta"

exec 8>"$lock_file"
lock_contents="$TEST_ENV_DIR/expected-lock-contents"
printf 'existing lock contents\n' > "$lock_contents"
cat "$lock_contents" >&8
if ! flock -n 8; then
  exec 8>&-
  echo -e "${RED}FAIL: test could not acquire initial flock on '$lock_file'.${NC}"
  exit 1
fi

lock_expected_msg="Error: another linux-cleaner run is in progress (lock: ${lock_file})."
if ! run_test_case "Concurrent Run Lock" 1 "concurrent_lock_clean.log" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --clean --force \
   || ! grep -qF "$lock_expected_msg" "$TEST_ENV_DIR/concurrent_lock_clean.log" \
   || [[ ! -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]] \
   || ! run_test_case "Concurrent Run Lock Restore" 1 "concurrent_lock_restore.log" \
       --restore latest \
   || ! grep -qF "$lock_expected_msg" "$TEST_ENV_DIR/concurrent_lock_restore.log" \
   || [[ -e "$MOCK_HOME/.cache/lock_restored" ]] \
   || [[ ! -f "$q_lock_sess/0_Lock_Target/item.txt" ]] \
   || ! run_test_case "Concurrent Run Lock Purge" 1 "concurrent_lock_purge.log" \
       --purge-sessions all --force \
   || ! grep -qF "$lock_expected_msg" "$TEST_ENV_DIR/concurrent_lock_purge.log" \
   || [[ ! -d "$q_lock_sess" ]]; then
  exec 8>&-
  echo -e "${RED}FAIL: concurrent mutating run did not exit 1 with the lock error or modified files.${NC}"
  cat "$TEST_ENV_DIR"/concurrent_lock_*.log 2>/dev/null || true
  exit 1
fi

if ! run_test_case "Concurrent Run Lock Dry Run Unaffected" 0 "concurrent_lock_dry.log" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run \
   || ! grep -q "Total potential space savings:" "$TEST_ENV_DIR/concurrent_lock_dry.log" \
   || ! run_test_case "Concurrent Run Lock List Targets Unaffected" 0 "concurrent_lock_lt.log" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --list-targets \
   || ! run_test_case "Concurrent Run Lock List Sessions Unaffected" 0 "concurrent_lock_ls.log" \
       --list-sessions \
   || ! run_test_case "Concurrent Run Lock Check Config Unaffected" 0 "concurrent_lock_cc.log" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --check-config \
   || ! run_test_case "Concurrent Run Lock Report Unaffected" 0 "concurrent_lock_report.log" \
       --report; then
  exec 8>&-
  echo -e "${RED}FAIL: dry-run or read-only modes failed while the lock was held.${NC}"
  cat "$TEST_ENV_DIR"/concurrent_lock_*.log 2>/dev/null || true
  exit 1
fi

# --skip-if-locked (and LINUX_CLEANER_SKIP_IF_LOCKED) turns the busy lock into a clean
# exit 0 with one stderr line, before any target, session, or last-report.txt effect,
# so --check-health keeps aging the previous report while contention persists.
echo -e "\n${BOLD}Test Case: Skip If Locked (busy lock)${NC}"
sil_report="$XDG_STATE_HOME/linux-cleaner/last-report.txt"
sil_expected="Skipped: another linux-cleaner run holds the lock (${lock_file})."
sil_state() {
  stat -c '%n %s %y' "$sil_report" 2>&1
  cksum "$sil_report" 2>&1
  cksum "$XDG_STATE_HOME/linux-cleaner/history.tsv" 2>&1
  find "$lock_dir/quarantine" -printf '%p %s %T@\n' 2>&1 | LC_ALL=C sort
}
sil_before=$(sil_state)
sil_fail=""
sil_run() {
  # sil_run <label> <extra env assignment or -> <args...>: expect exit 0, the skip line on
  # stderr only, nothing on stdout, and unchanged report/quarantine state.
  local label="$1" env_kv="$2" ec=0
  shift 2
  local -a env_args=()
  [[ "$env_kv" == - ]] || env_args=("$env_kv")
  env "${env_args[@]}" PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" "$@" \
    < /dev/null > "$TEST_ENV_DIR/sil_out.log" 2> "$TEST_ENV_DIR/sil_err.log" || ec=$?
  if [[ $ec -ne 0 ]] || [[ -s "$TEST_ENV_DIR/sil_out.log" ]] \
     || [[ "$(cat "$TEST_ENV_DIR/sil_err.log")" != "$sil_expected" ]] \
     || [[ "$(sil_state)" != "$sil_before" ]]; then
    sil_fail+=" $label(ec=$ec)"
    echo "--- $label stdout ---"; cat "$TEST_ENV_DIR/sil_out.log"
    echo "--- $label stderr ---"; cat "$TEST_ENV_DIR/sil_err.log"
  fi
}
sil_run clean - --config "$TEST_ENV_DIR/test_cleaner.conf" --clean --force --skip-if-locked
sil_run clean-json - --config "$TEST_ENV_DIR/test_cleaner.conf" --clean --force --json --skip-if-locked
sil_run env-mirror LINUX_CLEANER_SKIP_IF_LOCKED=yes --config "$TEST_ENV_DIR/test_cleaner.conf" --force
sil_run restore - --restore latest --skip-if-locked
sil_run purge LINUX_CLEANER_SKIP_IF_LOCKED=1 --purge-sessions all --force
sil_run hold - --hold-session latest --skip-if-locked
sil_run release - --release-session latest --skip-if-locked
if [[ ! -f "$MOCK_HOME/.npm/_cacache/cache1.txt" || -e "$MOCK_HOME/.cache/lock_restored" \
      || ! -f "$q_lock_sess/0_Lock_Target/item.txt" || -e "$q_lock_sess/.hold" ]]; then
  sil_fail+=" files-changed"
fi
# A falsy mirror keeps the existing exit 1 lock error.
sil_ec=0
LINUX_CLEANER_SKIP_IF_LOCKED=0 PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/test_cleaner.conf" --clean --force < /dev/null > "$TEST_ENV_DIR/sil_falsy.log" 2>&1 || sil_ec=$?
if [[ $sil_ec -ne 1 ]] || ! grep -qF "$lock_expected_msg" "$TEST_ENV_DIR/sil_falsy.log" \
   || grep -qF "Skipped: another linux-cleaner run" "$TEST_ENV_DIR/sil_falsy.log"; then
  sil_fail+=" falsy-mirror(ec=$sil_ec)"
fi
# With --lock-wait the skip happens only after the wait expires.
sil_ec=0
sil_t0=$(date +%s%N)
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/test_cleaner.conf" --clean --force --lock-wait 1 --skip-if-locked \
  < /dev/null > "$TEST_ENV_DIR/sil_wait_out.log" 2> "$TEST_ENV_DIR/sil_wait_err.log" || sil_ec=$?
sil_elapsed_ms=$(( ($(date +%s%N) - sil_t0) / 1000000 ))
if [[ $sil_ec -ne 0 || $sil_elapsed_ms -lt 900 ]] || [[ -s "$TEST_ENV_DIR/sil_wait_out.log" ]] \
   || [[ "$(cat "$TEST_ENV_DIR/sil_wait_err.log")" != "$sil_expected" ]] \
   || [[ "$(sil_state)" != "$sil_before" ]] || [[ ! -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
  sil_fail+=" lock-wait(ec=$sil_ec,ms=$sil_elapsed_ms)"
  cat "$TEST_ENV_DIR/sil_wait_out.log" "$TEST_ENV_DIR/sil_wait_err.log" 2>/dev/null || true
fi
if [[ -n "$sil_fail" ]]; then
  exec 8>&-
  echo -e "${RED}FAIL: --skip-if-locked did not skip a busy lock cleanly:$sil_fail${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --skip-if-locked exits 0 with one stderr line and no target, session, or report change while the lock is busy (also after --lock-wait expires).${NC}"

# Release the lock and verify a mutating run now succeeds without contention.
exec 8>&-
if ! run_test_case "Concurrent Run Lock Released Clean Succeeds" 0 "concurrent_lock_after.log" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --only-target Aurman --clean --force \
   || [[ -e "$MOCK_HOME/.cache/aurman" ]]; then
  echo -e "${RED}FAIL: cleanup did not succeed after the lock was released.${NC}"
  cat "$TEST_ENV_DIR/concurrent_lock_after.log" 2>/dev/null || true
  exit 1
fi

# A free lock makes --skip-if-locked a no-op: the run cleans and saves its report.
mkdir -p "$MOCK_HOME/.cache/aurman"
echo "dummy aurman pkg" > "$MOCK_HOME/.cache/aurman/pkg1.tar.zst"
sil_report_before=$(stat -c '%y %s' "$sil_report" 2>&1; cksum "$sil_report" 2>&1)
if ! run_test_case "Skip If Locked (free lock runs normally)" 0 "sil_free.log" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --only-target Aurman --clean --force --skip-if-locked \
   || [[ -e "$MOCK_HOME/.cache/aurman/pkg1.tar.zst" ]] \
   || grep -qF "Skipped: another linux-cleaner run" "$TEST_ENV_DIR/sil_free.log" \
   || [[ "$(stat -c '%y %s' "$sil_report" 2>&1; cksum "$sil_report" 2>&1)" == "$sil_report_before" ]] \
   || ! grep -q '^Result: cleaned=' "$sil_report"; then
  echo -e "${RED}FAIL: --skip-if-locked changed a cleanup that found the lock free.${NC}"
  cat "$TEST_ENV_DIR/sil_free.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: --skip-if-locked leaves an uncontended cleanup unchanged.${NC}"

if ! cmp -s -- "$lock_contents" "$lock_file"; then
  echo -e "${RED}FAIL: lock contention or acquisition changed the existing lock contents.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: lock contents survive both contention and acquisition.${NC}"

# No reader opens this FIFO. Bound the process group so a blocking open fails the test.
rm -f "$lock_file"
mkfifo "$lock_file"
fifo_lock_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" timeout -k 1 5 "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/test_cleaner.conf" --clean --force --lock-wait 1 --skip-if-locked \
  </dev/null >"$TEST_ENV_DIR/fifo_lock.log" 2>&1 || fifo_lock_ec=$?
if [[ "$fifo_lock_ec" -ne 1 || ! -p "$lock_file" || ! -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]] \
   || ! grep -qF "Failed to open lock file '$lock_file'." "$TEST_ENV_DIR/fifo_lock.log"; then
  echo -e "${RED}FAIL: FIFO lock did not fail before cleanup (exit $fifo_lock_ec).${NC}"
  cat "$TEST_ENV_DIR/fifo_lock.log"
  exit 1
fi
echo -e "${GREEN}PASS: a FIFO lock is refused before cleanup.${NC}"

# A symlinked lock file is refused before any deletion.
rm -f "$lock_file"
ln -s "$TEST_ENV_DIR/lock_symlink_target" "$lock_file"
if ! run_test_case "Concurrent Run Lock Refuses Symlink" 1 "concurrent_lock_sym.log" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --clean --force \
   || ! grep -qF "Refusing to open symlinked lock path '$lock_file'." "$TEST_ENV_DIR/concurrent_lock_sym.log" \
   || [[ ! -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]] \
   || [[ -e "$TEST_ENV_DIR/lock_symlink_target" ]]; then
  echo -e "${RED}FAIL: symlinked lock path was not refused or followed the symlink.${NC}"
  cat "$TEST_ENV_DIR/concurrent_lock_sym.log" 2>/dev/null || true
  exit 1
fi

# A symlinked lock directory ($HOME/.cache/linux-cleaner -> outside HOME) is refused
# across every mutating mode without creating cleaner.lock in the target directory.
lock_dir_outside="$OUTSIDE_DIR/lock_dir_target"
mkdir -p "$lock_dir_outside/quarantine/2026-02-02_00-00-00/0_Lock_Target"
printf 'quarantined-payload\n' > "$lock_dir_outside/quarantine/2026-02-02_00-00-00/0_Lock_Target/item.txt"
printf 'full|0_Lock_Target|%s/.cache/lock_dir_restored|false|%s|%s\n' \
  "$MOCK_HOME" "$(id -u)" "$(id -g)" > "$lock_dir_outside/quarantine/2026-02-02_00-00-00/quarantine.meta"
rm -rf "$lock_dir"
ln -s "$lock_dir_outside" "$lock_dir"
if ! run_test_case "Concurrent Run Lock Dir Symlink (clean)" 1 "concurrent_lock_dir_clean.log" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --clean --force \
   || ! grep -qF "Refusing to open symlinked lock path '$lock_file'." "$TEST_ENV_DIR/concurrent_lock_dir_clean.log" \
   || ! run_test_case "Concurrent Run Lock Dir Symlink (restore)" 1 "concurrent_lock_dir_restore.log" \
       --restore latest \
   || ! grep -qF "Refusing to open symlinked lock path '$lock_file'." "$TEST_ENV_DIR/concurrent_lock_dir_restore.log" \
   || ! run_test_case "Concurrent Run Lock Dir Symlink (purge)" 1 "concurrent_lock_dir_purge.log" \
       --purge-sessions all --force \
   || ! grep -qF "Refusing to open symlinked lock path '$lock_file'." "$TEST_ENV_DIR/concurrent_lock_dir_purge.log" \
   || ! run_test_case "Concurrent Run Lock Dir Symlink (hold)" 1 "concurrent_lock_dir_hold.log" \
       --hold-session latest \
   || ! grep -qF "Refusing to open symlinked lock path '$lock_file'." "$TEST_ENV_DIR/concurrent_lock_dir_hold.log" \
   || [[ -e "$lock_dir_outside/cleaner.lock" ]] \
   || [[ ! -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]] \
   || [[ -e "$MOCK_HOME/.cache/lock_dir_restored" ]] \
   || [[ ! -f "$lock_dir_outside/quarantine/2026-02-02_00-00-00/0_Lock_Target/item.txt" ]] \
   || [[ -e "$lock_dir_outside/quarantine/2026-02-02_00-00-00/.hold" ]]; then
  echo -e "${RED}FAIL: symlinked lock directory was not refused across mutating modes or created cleaner.lock in target.${NC}"
  cat "$TEST_ENV_DIR"/concurrent_lock_dir_*.log 2>/dev/null || true
  exit 1
fi
rm -f "$lock_dir"
echo -e "${GREEN}PASS: concurrent mutating runs exit 1 on lock contention while dry-run and read-only modes remain unaffected.${NC}"

# Bounded waits use the same real flock and fd lifetime, with explicit handshakes.
python3 - "$CLEANER_SH" <<'LOCK_WAIT_PY'
import hashlib, os, pathlib, select, shutil, signal, stat, subprocess, sys, tempfile
with tempfile.TemporaryDirectory(prefix="cleaner-lock-wait-") as directory:
    root = pathlib.Path(directory)
    cleaner, real_flock, real_rm = sys.argv[1], shutil.which("flock"), shutil.which("rm")
    home, bindir = root / "home", root / "bin"
    home.mkdir(); bindir.mkdir()
    payload = home / "cache"
    config = root / "fixture.conf"
    config.write_text("safe|Fixture|$HOME/cache|Fixture payload|0||\n")
    lock = home / ".cache/linux-cleaner/cleaner.lock"
    lock.parent.mkdir(parents=True)
    lock.touch()
    report = home / "state/linux-cleaner/last-report.txt"
    report.parent.mkdir(parents=True); report.write_text("prior report\n")
    log = home / "operations.log"; log.write_text("prior log\n")
    session = lock.parent / "quarantine/2026-01-01_00-00-00"
    session.mkdir(parents=True); (session / "payload").write_text("quarantined\n")
    (session / "quarantine.meta").write_text(f"full|payload|{home}/restored|false|{os.getuid()}|{os.getgid()}\n")
    trace = root / "removals"
    (bindir / "rm").write_text('#!/usr/bin/env bash\nfor arg in "$@"; do\n'
        ' [[ "$arg" != "$LOCK_TEST_PAYLOAD" ]] || printf "remove\\n" >> "$LOCK_TEST_TRACE"\n'
        'done\nexec "' + real_rm + '" "$@"\n')
    (bindir / "flock").write_text('#!/usr/bin/env bash\n'
        'printf "%s\\n" "$*" >&"$LOCK_TEST_NOTIFY_FD"\nexec "' + real_flock + '" "$@"\n')
    for p in bindir.iterdir(): p.chmod(0o755)
    env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
    env.update(HOME=str(home), XDG_STATE_HOME=str(home / "state"), NO_COLOR="1",
               PATH=str(bindir) + ":" + env["PATH"], LOCK_TEST_PAYLOAD=str(payload), LOCK_TEST_TRACE=str(trace))
    def snapshot():
        return {str(p.relative_to(home)): (p.lstat().st_mode, os.readlink(p) if p.is_symlink()
                else hashlib.sha256(p.read_bytes()).hexdigest() if stat.S_ISREG(p.lstat().st_mode) else None)
                for p in home.rglob("*")}
    def run(label, args, current=env, expected=0):
        print("Test Case: Lock Wait " + label, flush=True)
        r = subprocess.run([cleaner, "--config", str(config)] + args, env=current,
                           capture_output=True, text=True, timeout=10)
        assert r.returncode == expected, (label, r)
        print("PASS: Lock Wait " + label, flush=True)
        return r
    # Baseline comparison stops here, on a read-only unsupported-option failure.
    run("valid setting on inventory", ["--list-targets", "--json", "--lock-wait", "1"])
    for value in ("-1", "+1", " 1", "1 ", "1\n", "1.5", "1s", "2147483648", "9" * 100):
        before = snapshot()
        r = run("invalid effective CLI " + repr(value), ["--init-config", "--lock-wait", value], expected=1)
        assert "--lock-wait must be an integer" in r.stderr and snapshot() == before
    for args in (["--lock-wait"], ["--lock-wait", ""]):
        before = snapshot()
        r = run("missing or empty CLI", args, expected=1)
        assert "requires a seconds argument" in r.stderr and snapshot() == before
    for value in ("bad", "-1", "2147483648"):
        before = snapshot()
        r = run("invalid inherited input " + value, ["--init-config"], env | {"LINUX_CLEANER_LOCK_WAIT": value}, 1)
        assert "--lock-wait must be an integer" in r.stderr and snapshot() == before
    for value in ("", "0", "000000", "0002147483647", "0" * 100 + "1"):
        before = snapshot()
        run("valid inherited bound " + repr(value), ["--list-targets", "--json"], env | {"LINUX_CLEANER_LOCK_WAIT": value})
        assert snapshot() == before
    run("CLI overrides malformed environment and earlier CLI", ["--list-targets", "--lock-wait", "bad", "--lock-wait", "0002"], env | {"LINUX_CLEANER_LOCK_WAIT": "bad"})
    holder = subprocess.Popen([real_flock, str(lock), sys.executable, "-u", "-c",
        'print("held", flush=True); input()'], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
        stderr=subprocess.PIPE, text=True, start_new_session=True)
    processes = [holder]
    try:
        assert select.select([holder.stdout], [], [], 5)[0] and holder.stdout.readline() == "held\n"
        def locked(label, args, expected_args, current=env, release=False):
            print("Test Case: Lock Wait " + label, flush=True)
            read_fd, write_fd = os.pipe()
            before = snapshot()
            try:
                child = subprocess.Popen([cleaner, "--config", str(config)] + args,
                    env=current | {"LOCK_TEST_NOTIFY_FD": str(write_fd)}, pass_fds=(write_fd,),
                    stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, start_new_session=True)
                processes.append(child); os.close(write_fd); write_fd = None
                assert select.select([read_fd], [], [], 5)[0], label
                assert os.read(read_fd, 128).decode().strip() == f"-E 3 {expected_args}", label
                if release:
                    assert child.poll() is None and snapshot() == before
                    holder.communicate("release\n", timeout=5)
                stdout, stderr = child.communicate(timeout=8)
                assert child.returncode == (0 if release else 1), (label, stdout, stderr)
                if not release:
                    assert holder.poll() is None and snapshot() == before
                    assert ("another linux-cleaner run is in progress" if expected_args == "-n 9"
                            else "Failed to acquire linux-cleaner lock within 1 second(s)") in stderr, stderr
                print("PASS: Lock Wait " + label, flush=True)
            finally:
                os.close(read_fd)
                if write_fd is not None: os.close(write_fd)
        payload.mkdir(); (payload / "item").write_text("cleanup once\n")
        for label, extra, current in (("default zero", [], env), ("explicit zero overrides env", ["--lock-wait", "000"], env | {"LINUX_CLEANER_LOCK_WAIT": "3"})):
            locked(label, ["--clean", "--force"] + extra, "-n 9", current)
        for label, args in (("cleanup timeout", ["--clean", "--force"]), ("restore timeout", ["--restore", "latest"]),
                            ("purge timeout", ["--purge-sessions", "all", "--force"])):
            locked(label, args + ["--lock-wait", "01", "--log", str(log)], "-w 1 9")
        before = snapshot()
        for args in (["--dry-run", "--json"], ["--list-targets", "--json"], ["--list-sessions", "--json"], ["--report"], ["--check-config"]):
            run("held lock ignored " + args[0], args + ["--lock-wait", "2147483647"])
            assert snapshot() == before
        locked("release before deadline cleans once", ["--clean", "--force", "--lock-wait", "0005"], "-w 5 9", env | {"LINUX_CLEANER_LOCK_WAIT": "bad"}, True)
        assert not payload.exists() and trace.read_text() == "remove\n"
        holder = subprocess.Popen([real_flock, str(lock), sys.executable, "-u", "-c",
            'print("held", flush=True); input()'], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            stderr=subprocess.PIPE, text=True, start_new_session=True)
        processes.append(holder)
        assert select.select([holder.stdout], [], [], 5)[0] and holder.stdout.readline() == "held\n"
        locked("environment wait restores after release", ["--restore", "latest"], "-w 3 9",
               env | {"LINUX_CLEANER_LOCK_WAIT": "0003"}, True)
        assert (home / "restored").read_text() == "quarantined\n" and not session.exists()
    finally:
        for child in processes:
            if child.poll() is None:
                os.killpg(child.pid, signal.SIGTERM)
                child.communicate(timeout=5)
    # Simulate EX_IOERR from flock while the lock is free.
    (bindir / "flock").write_text("#!/bin/sh\nexit 74\n")
    payload.mkdir(); (payload / "item").write_text("fallback payload\n")
    before = snapshot()
    for extra in (["--skip-if-locked"], ["--lock-wait", "1"], ["--lock-wait", "1", "--skip-if-locked"]):
        r = run("flock I/O error with " + " ".join(extra),
                ["--clean", "--force", "--log", str(log)] + extra, expected=1)
        assert not r.stdout and r.stderr == f"Error: Failed to lock '{lock}' (flock exited with status 74).\n", r
        assert snapshot() == before
    # Removing only flock from PATH proves positive refusal and zero fallback.
    missing = root / "without-flock"; missing.mkdir()
    for tool in "bash basename cat dirname realpath sed du awk tr id sort find stat date rm mktemp mkdir mv cp chmod rmdir cut grep df".split():
        (missing / tool).symlink_to(shutil.which(tool))
    current = env | {"PATH": str(missing)}
    lock.unlink(); lock.parent.rmdir()
    before = snapshot()
    r = run("positive requires installed flock before state", ["--clean", "--force", "--lock-wait", "1"], current, 1)
    assert "requires flock" in r.stderr and snapshot() == before
    run("zero retains optional-flock fallback", ["--clean", "--force", "--lock-wait", "0"], current)
    assert not payload.exists()
    run("init ignores valid wait without flock", ["--init-config", "--lock-wait", "1"], current)
    assert (home / ".config/linux-cleaner/cleaner.conf").read_bytes() == config.read_bytes()
    assert stat.S_IMODE((home / ".config/linux-cleaner/cleaner.conf").stat().st_mode) == 0o644
LOCK_WAIT_PY

# An interrupted cleanup (SIGINT/SIGTERM) saves a partial result report with
# "Interrupted: SIGINT|SIGTERM before all targets finished", logs one
# mode=run outcome=interrupted line when --log is enabled, and exits 130/143;
# an uninterrupted run has no "Interrupted:" line.
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/int_first" "$MOCK_HOME/.cache/int_second" "$MOCK_HOME/.cache/int_third"
printf 'first-payload\n' > "$MOCK_HOME/.cache/int_first/a.txt"
printf 'second-payload\n' > "$MOCK_HOME/.cache/int_second/b.txt"
printf 'third-payload\n' > "$MOCK_HOME/.cache/int_third/c.txt"
cat > "$TEST_ENV_DIR/interrupted_clean.conf" <<'EOF'
safe|Int First|$HOME/.cache/int_first|First target cleaned before signal|0||
safe|Int Second|$HOME/.cache/int_second|Second target triggers SIGTERM|0||
safe|Int Third|$HOME/.cache/int_third|Third target never reached|0||
EOF
cat > "$TEST_ENV_DIR/bin/rm" <<'TERM_RM'
#!/usr/bin/env bash
real_rm=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v rm)
for arg in "$@"; do
  case "$arg" in
    *int_second*)
      "$real_rm" "$@"
      kill -TERM "$PPID"
      exit 0
      ;;
  esac
done
exec "$real_rm" "$@"
TERM_RM
chmod +x "$TEST_ENV_DIR/bin/rm"
int_ops_log="$MOCK_HOME/.cache/linux-cleaner/operations.log"
rm -f "$int_ops_log"
int_report_file="$XDG_STATE_HOME/linux-cleaner/last-report.txt"
rm -f "$int_report_file"
int_credited_bytes=$(du -sb "$MOCK_HOME/.cache/int_first" | cut -f1)

if ! run_test_case "Interrupted Cleanup Saves Report" 143 "interrupted_clean.log" \
       --config "$TEST_ENV_DIR/interrupted_clean.conf" --clean --force --log; then
  rm -f "$TEST_ENV_DIR/bin/rm"
  exit 1
fi
rm -f "$TEST_ENV_DIR/bin/rm"

if [[ -e "$MOCK_HOME/.cache/int_first" ]] \
   || [[ ! -f "$MOCK_HOME/.cache/int_third/c.txt" ]] \
   || [[ ! -f "$int_report_file" ]] \
   || ! grep -q '^Result: cleaned=1 skipped=0 failed=0 ' "$int_report_file" \
   || ! grep -qx 'Interrupted: SIGTERM before all targets finished' "$int_report_file" \
   || ! grep -qx 'Interrupted: SIGTERM before all targets finished' "$TEST_ENV_DIR/interrupted_clean.log" \
   || ! grep -q 'mode=run outcome=interrupted' "$int_ops_log"; then
  echo -e "${RED}FAIL: SIGTERM-interrupted cleanup did not save partial report, print Interrupted line, or log outcome=interrupted.${NC}"
  cat "$TEST_ENV_DIR/interrupted_clean.log" "$int_report_file" "$int_ops_log" 2>/dev/null || true
  exit 1
fi

# The signal handler's save path appends exactly one history record, marked
# interrupted (never completed), carrying the saved report's counters and bytes.
if ! python3 - "$XDG_STATE_HOME/linux-cleaner/history.tsv" "$int_credited_bytes" <<'INT_HISTORY_PY'
import re, sys
lines = open(sys.argv[1]).read().splitlines()
assert len(lines) == 1, lines
fields = lines[0].split("\t")
assert len(fields) == 8, fields
assert re.fullmatch(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}", fields[0]), fields
assert fields[1:5] == ["interrupted", "1", "0", "0"], fields
assert re.fullmatch(r"0|[1-9][0-9]*", fields[5]), fields
assert fields[6:8] == ["0", sys.argv[2]], fields
INT_HISTORY_PY
then
  echo -e "${RED}FAIL: SIGTERM-interrupted cleanup did not append exactly one interrupted history record with the saved counters and bytes.${NC}"
  cat "$XDG_STATE_HOME/linux-cleaner/history.tsv" 2>/dev/null || true
  exit 1
fi

if ! run_test_case "Interrupted Cleanup Report Command" 0 "interrupted_report_cmd.log" --report \
   || ! grep -qx 'Interrupted: SIGTERM before all targets finished' "$TEST_ENV_DIR/interrupted_report_cmd.log" \
   || ! cmp -s "$int_report_file" "$TEST_ENV_DIR/interrupted_report_cmd.log"; then
  echo -e "${RED}FAIL: --report did not print the saved interrupted cleanup report.${NC}"
  cat "$TEST_ENV_DIR/interrupted_report_cmd.log" 2>/dev/null || true
  exit 1
fi

if ! run_test_case "Report JSON Interrupted Accounted Bytes" 0 "interrupted_bytes.json" --report --json \
   || ! python3 - "$TEST_ENV_DIR/interrupted_bytes.json" "$int_credited_bytes" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert d["interrupted"] == "SIGTERM", d
assert (d["quarantined_bytes"], d["permanent_bytes"]) == (0, int(sys.argv[2])), d
PY
then
  echo -e "${RED}FAIL: interrupted report did not retain only already-credited bytes.${NC}"
  exit 1
fi

# Uninterrupted cleanup has no "Interrupted:" line in stdout or last-report.txt.
mkdir -p "$MOCK_HOME/.cache/int_first" "$MOCK_HOME/.cache/int_second" "$MOCK_HOME/.cache/int_third"
printf 'first-payload\n' > "$MOCK_HOME/.cache/int_first/a.txt"
printf 'second-payload\n' > "$MOCK_HOME/.cache/int_second/b.txt"
printf 'third-payload\n' > "$MOCK_HOME/.cache/int_third/c.txt"
if ! run_test_case "Uninterrupted Cleanup Report Has No Interrupted Line" 0 "uninterrupted_clean.log" \
       --config "$TEST_ENV_DIR/interrupted_clean.conf" --clean --force \
   || grep -q 'Interrupted:' "$TEST_ENV_DIR/uninterrupted_clean.log" \
   || grep -q 'Interrupted:' "$int_report_file" \
   || ! grep -q '^Result: cleaned=3 skipped=0 failed=0 ' "$int_report_file"; then
  echo -e "${RED}FAIL: uninterrupted cleanup report contained an unexpected Interrupted: line.${NC}"
  cat "$TEST_ENV_DIR/uninterrupted_clean.log" "$int_report_file" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: interrupted cleanup saves partial report and logs outcome=interrupted; uninterrupted run has no Interrupted line.${NC}"

# Completed aged records remain retryable across metadata replacement and cleanup.
setup_restore_checkpoint() {
  setup_mock_env
  checkpoint_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-02_00-00-00"
  checkpoint_first="$MOCK_HOME/.cache/checkpoint_first"
  checkpoint_second="$MOCK_HOME/.cache/checkpoint_second"
  checkpoint_sibling="$MOCK_HOME/.cache/checkpoint_sibling"
  mkdir -p "$checkpoint_session/0_First" "$checkpoint_session/1_Second" "$checkpoint_first" "$checkpoint_second"
  printf 'first\n' > "$checkpoint_session/0_First/item"
  printf 'second\n' > "$checkpoint_session/1_Second/item"
  printf 'sibling\n' > "$checkpoint_session/2_Sibling"
  printf 'aged|0_First|%s|false|%s|%s\naged|1_Second|%s|false|%s|%s\nfull|2_Sibling|%s|false|%s|%s\n' \
    "$checkpoint_first" "$(id -u)" "$(id -g)" "$checkpoint_second" "$(id -u)" "$(id -g)" \
    "$checkpoint_sibling" "$(id -u)" "$(id -g)" > "$checkpoint_session/quarantine.meta"
  export MOCK_RESTORE_SESSION="$checkpoint_session" MOCK_RESTORE_HOOK="$1"
  cat > "$TEST_ENV_DIR/bin/mv" <<'CHECKPOINT_MV'
#!/usr/bin/env bash
src="${@: -2:1}" dest="${@: -1}"
if [[ "$dest" == "$MOCK_RESTORE_SESSION/quarantine.meta" ]]; then
  case "$MOCK_RESTORE_HOOK" in
    before-marker|checkpoint-fail)
      if grep -q '^aged-restored|0_First|' "$src"; then
        [[ "$MOCK_RESTORE_HOOK" == before-marker ]] && kill -TERM "$PPID"
        exit 1
      fi
      ;;
    before-reconcile|reconcile-fail)
      if ! grep -q '^aged-restored|' "$src"; then
        [[ "$MOCK_RESTORE_HOOK" == before-reconcile ]] && kill -TERM "$PPID"
        exit 1
      fi
      ;;
  esac
fi
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
"$real_mv" "$@" || exit $?
if [[ "$dest" == "$MOCK_RESTORE_SESSION/quarantine.meta" && "$MOCK_RESTORE_HOOK" == after-marker ]] \
   && grep -q '^aged-restored|1_Second|' "$dest"; then
  kill -TERM "$PPID"
fi
CHECKPOINT_MV
  cat > "$TEST_ENV_DIR/bin/python3" <<'CHECKPOINT_PY'
#!/usr/bin/env bash
src="${@: -2:1}" dest="${@: -1}"
if [[ "$dest" == "$MOCK_RESTORE_SESSION/quarantine.meta" ]]; then
  case "$MOCK_RESTORE_HOOK" in
    before-marker|checkpoint-fail)
      if grep -q '^aged-restored|0_First|' "$src"; then
        [[ "$MOCK_RESTORE_HOOK" == before-marker ]] && kill -TERM "$PPID"
        exit 1
      fi
      ;;
    before-reconcile|reconcile-fail)
      if ! grep -q '^aged-restored|' "$src"; then
        [[ "$MOCK_RESTORE_HOOK" == before-reconcile ]] && kill -TERM "$PPID"
        exit 1
      fi
      ;;
  esac
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
"$real_py" "$@" || exit $?
if [[ "$dest" == "$MOCK_RESTORE_SESSION/quarantine.meta" && "$MOCK_RESTORE_HOOK" == after-marker ]] \
   && grep -q '^aged-restored|1_Second|' "$dest"; then
  kill -TERM "$PPID"
fi
CHECKPOINT_PY
  cat > "$TEST_ENV_DIR/bin/find" <<'CHECKPOINT_FIND'
#!/usr/bin/env bash
real_find=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v find)
if [[ "$MOCK_RESTORE_HOOK" == after-root && "${1:-}" == "$MOCK_RESTORE_SESSION/0_First" && "${2:-}" == -depth ]]; then
  "$real_find" "$@" || exit $?
  kill -TERM "$PPID"
  exit 1
fi
exec "$real_find" "$@"
CHECKPOINT_FIND
  chmod +x "$TEST_ENV_DIR/bin/mv" "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/find"
}

for checkpoint_hook in after-root before-marker after-marker before-reconcile; do
  setup_restore_checkpoint "$checkpoint_hook"
  checkpoint_args=()
  [[ "$checkpoint_hook" == before-reconcile ]] && checkpoint_args=(--only checkpoint_first)
  if ! run_test_case "Aged Restore Interrupted ($checkpoint_hook)" 143 "checkpoint_killed.log" --restore latest "${checkpoint_args[@]}" \
     || ! grep -qx first "$checkpoint_first/item"; then
    echo -e "${RED}FAIL: aged restore interruption did not leave its restored file intact.${NC}"
    exit 1
  fi
  case "$checkpoint_hook" in
    before-marker)
      [[ -d "$checkpoint_session/0_First" ]] && grep -q '^aged|0_First|' "$checkpoint_session/quarantine.meta" || exit 1
      checkpoint_scratch=$(find "$(dirname "$checkpoint_session")" -maxdepth 1 -name '.restore-meta.*' -print -quit)
      # The exit path removes the interrupted rewrite's scratch copy; the old map stays authoritative.
      [[ -z "$checkpoint_scratch" ]] || exit 1
      ;;
    after-marker)
      [[ "$(grep -c '^aged-restored|' "$checkpoint_session/quarantine.meta")" -eq 2 \
         && ! -e "$checkpoint_session/0_First" && -d "$checkpoint_session/1_Second" ]] || exit 1
      ;;
    *)
      [[ ! -e "$checkpoint_session/0_First" ]] && grep -q '^aged-restored|0_First|' "$checkpoint_session/quarantine.meta" || exit 1
      ;;
  esac
  rm -f "$TEST_ENV_DIR/bin/mv" "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/find"
  if ! run_test_case "Aged Restore Interrupted Retry ($checkpoint_hook)" 0 "checkpoint_retry.log" --restore latest \
     || ! grep -qx first "$checkpoint_first/item" || ! grep -qx second "$checkpoint_second/item" \
     || ! grep -qx sibling "$checkpoint_sibling" || [[ -e "$checkpoint_session" ]]; then
    echo -e "${RED}FAIL: checkpointed aged restore could not finish after $checkpoint_hook.${NC}"
    exit 1
  fi
done

for checkpoint_hook in checkpoint-fail reconcile-fail; do
  setup_restore_checkpoint "$checkpoint_hook"
  checkpoint_args=()
  [[ "$checkpoint_hook" == reconcile-fail ]] && checkpoint_args=(--only checkpoint_first)
  if ! run_test_case "Aged Restore Metadata Failure ($checkpoint_hook)" 1 "checkpoint_failure.log" --restore latest "${checkpoint_args[@]}" \
     || ! grep -qx first "$checkpoint_first/item"; then
    exit 1
  fi
  if [[ "$checkpoint_hook" == checkpoint-fail ]]; then
    [[ -d "$checkpoint_session/0_First" && "$(wc -l < "$checkpoint_session/quarantine.meta")" -eq 1 ]] \
      && grep -q '^aged|0_First|' "$checkpoint_session/quarantine.meta" \
      && grep -qx second "$checkpoint_second/item" && grep -qx sibling "$checkpoint_sibling" || exit 1
  else
    [[ ! -e "$checkpoint_session/0_First" && "$(wc -l < "$checkpoint_session/quarantine.meta")" -eq 3 ]] \
      && grep -q '^aged-restored|0_First|' "$checkpoint_session/quarantine.meta" \
      && [[ -f "$checkpoint_session/1_Second/item" && -f "$checkpoint_session/2_Sibling" ]] || exit 1
  fi
  rm -f "$TEST_ENV_DIR/bin/mv" "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/find"
  if ! run_test_case "Aged Restore Metadata Failure Retry ($checkpoint_hook)" 0 "checkpoint_failure_retry.log" --restore latest \
     || [[ -e "$checkpoint_session" ]]; then
    exit 1
  fi
done

for checkpoint_payload in file fifo symlink dangling root-symlink root-dangling; do
  setup_restore_checkpoint none
  rm "$checkpoint_session/0_First/item"
  sed -i 's/^aged|0_First|/aged-restored|0_First|/' "$checkpoint_session/quarantine.meta"
  protected_payload="$checkpoint_session/0_First/payload"
  case "$checkpoint_payload" in
    file) printf 'keep\n' > "$protected_payload" ;;
    fifo) mkfifo "$protected_payload" ;;
    symlink) ln -s "$checkpoint_session/1_Second" "$protected_payload" ;;
    dangling) ln -s "$checkpoint_session/absent" "$protected_payload" ;;
    root-*)
      rmdir "$checkpoint_session/0_First"
      protected_payload="$checkpoint_session/0_First"
      if [[ "$checkpoint_payload" == root-symlink ]]; then
        ln -s "$checkpoint_session/1_Second" "$protected_payload"
      else
        ln -s "$checkpoint_session/absent" "$protected_payload"
      fi
      ;;
  esac
  if ! run_test_case "Aged Restore Marked Payload Kept ($checkpoint_payload)" 1 "checkpoint_payload.log" --restore latest --only checkpoint_first \
     || [[ ! -e "$protected_payload" && ! -L "$protected_payload" ]] \
     || ! grep -q '^aged-restored|0_First|' "$checkpoint_session/quarantine.meta" \
     || ! grep -qx second "$checkpoint_session/1_Second/item"; then
    echo -e "${RED}FAIL: completed marker discarded remaining $checkpoint_payload payload.${NC}"
    exit 1
  fi
done

setup_restore_checkpoint none
rm "$checkpoint_session/0_First/item"
sed -i 's/^aged|0_First|/aged-restored|0_First|/' "$checkpoint_session/quarantine.meta"
if ! run_test_case "Aged Restore Marker Human Inventory" 0 "checkpoint_inventory.log" --list-sessions \
   || ! grep -q "aged  $checkpoint_first" "$TEST_ENV_DIR/checkpoint_inventory.log" \
   || grep -q aged-restored "$TEST_ENV_DIR/checkpoint_inventory.log" \
   || ! run_test_case "Aged Restore Marker JSON Inventory" 0 "checkpoint_inventory.json" --list-sessions --json \
   || ! python3 - "$TEST_ENV_DIR/checkpoint_inventory.json" "$checkpoint_first" <<'CHECKPOINT_JSON'
import json, sys
targets = json.load(open(sys.argv[1]))["sessions"][0]["targets"]
assert all(t["type"] in ("full", "aged") for t in targets), targets
assert any(t == {"type": "aged", "path": sys.argv[2]} for t in targets), targets
CHECKPOINT_JSON
then
  exit 1
fi
if ! run_test_case "Aged Restore Marker Selective" 0 "checkpoint_only.log" --restore latest --only checkpoint_first \
   || [[ -e "$checkpoint_session/0_First" || "$(wc -l < "$checkpoint_session/quarantine.meta")" -ne 2 ]] \
   || ! grep -qx second "$checkpoint_session/1_Second/item" || ! grep -qx sibling "$checkpoint_session/2_Sibling" \
   || ! run_test_case "Aged Restore Marker Selective Retry" 0 "checkpoint_only_retry.log" --restore latest \
   || [[ -e "$checkpoint_session" ]]; then
  exit 1
fi
# Exact selection shares aged checkpoint retirement and leaves siblings retryable.
for exact_layout in aged aged-restored; do
  setup_restore_checkpoint none
  if [[ "$exact_layout" == aged-restored ]]; then
    mv "$checkpoint_session/0_First/item" "$checkpoint_first/item"
    sed -i 's/^aged|0_First|/aged-restored|0_First|/' "$checkpoint_session/quarantine.meta"
  fi
  if ! run_test_case "Restore Exact Aged Selection ($exact_layout)" 0 "checkpoint_exact.log" \
       --restore latest --only-exact "$checkpoint_first" \
     || ! grep -qx first "$checkpoint_first/item" || [[ -e "$checkpoint_session/0_First" ]] \
     || [[ "$(wc -l < "$checkpoint_session/quarantine.meta")" -ne 2 ]] \
     || ! grep -qx second "$checkpoint_session/1_Second/item" || ! grep -qx sibling "$checkpoint_session/2_Sibling" \
     || ! run_test_case "Restore Exact Aged Followup ($exact_layout)" 0 "checkpoint_exact_retry.log" --restore latest \
     || [[ -e "$checkpoint_session" ]] || ! grep -qx second "$checkpoint_second/item" \
     || ! grep -qx sibling "$checkpoint_sibling"; then
    echo -e "${RED}FAIL: exact aged selection did not preserve pending sibling recovery.${NC}"
    exit 1
  fi
done
unset MOCK_RESTORE_SESSION MOCK_RESTORE_HOOK
echo -e "${GREEN}PASS: completed aged checkpoints survive interruptions and metadata failures without discarding pending payload.${NC}"

# Metadata publication must use a rename-only replacement so a cross-device EXDEV
# never falls back to unlinking/copying quarantine.meta. On EXDEV, selective restore,
# aged checkpointing, and cleanup compaction all fail closed, clean up the scratch
# file, and leave the existing map (byte-for-byte and same inode) and sibling
# payloads intact. Same-filesystem publication installs the complete replacement map.
setup_xdev_publish_stubs() {
  local mode="$1"
  cat > "$TEST_ENV_DIR/bin/mv" <<'XDEV_MV'
#!/usr/bin/env bash
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
dest="${@: -1}"
if [[ "$dest" == */quarantine.meta ]]; then
  if [[ "${MOCK_XDEV_USE_STRACE:-false}" == true ]]; then
    exec strace -qq -o /dev/null -e inject=rename,renameat,renameat2:error=EXDEV "$real_mv" "$@"
  fi
  src="${@: -2:1}"
  has_no_copy=false
  for arg in "$@"; do
    [[ "$arg" == -- ]] && break
    [[ "$arg" == --no-copy ]] && has_no_copy=true
  done
  if [[ "$has_no_copy" == true ]]; then
    printf "mv: cannot move '%s' to '%s': Invalid cross-device link\n" "$src" "$dest" >&2
    exit 1
  fi
  # Without --no-copy, GNU mv -fT falls back to unlinking and copying dest on EXDEV.
  rm -f -- "$dest" && cp -- "$src" "$dest" && rm -f -- "$src"
  exit $?
fi
exec "$real_mv" "$@"
XDEV_MV
  cat > "$TEST_ENV_DIR/bin/python3" <<'XDEV_PY'
#!/usr/bin/env bash
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
if [[ "${@: -1}" == */quarantine.meta ]]; then
  if [[ "${MOCK_XDEV_USE_STRACE:-false}" == true ]]; then
    exec strace -qq -o /dev/null -e inject=rename,renameat,renameat2:error=EXDEV "$real_py" "$@"
  fi
  printf "mv: cannot move '%s' to '%s': Invalid cross-device link\n" "${@: -2:1}" "${@: -1}" >&2
  exit 1
fi
exec "$real_py" "$@"
XDEV_PY
  chmod +x "$TEST_ENV_DIR/bin/mv" "$TEST_ENV_DIR/bin/python3"
  export MOCK_XDEV_USE_STRACE="$mode"
}

clear_xdev_publish_stubs() {
  rm -f "$TEST_ENV_DIR/bin/mv" "$TEST_ENV_DIR/bin/python3"
  unset MOCK_XDEV_USE_STRACE
}

setup_mock_env
xdev_use_strace=false
if command -v strace >/dev/null 2>&1; then
  xdev_probe_src="$TEST_ENV_DIR/xdev_probe_src"
  xdev_probe_dst="$TEST_ENV_DIR/xdev_probe_dst"
  printf 'old\n' > "$xdev_probe_dst"
  printf 'new\n' > "$xdev_probe_src"
  if ! strace -qq -o /dev/null -e inject=rename,renameat,renameat2:error=EXDEV \
         python3 -IBS -c 'import os, sys; os.replace(sys.argv[1], sys.argv[2])' \
         "$xdev_probe_src" "$xdev_probe_dst" 2>/dev/null \
     && [[ -f "$xdev_probe_src" ]] && grep -qx 'old' "$xdev_probe_dst"; then
    xdev_use_strace=true
  fi
  rm -f "$xdev_probe_src" "$xdev_probe_dst"
fi

# 1. Selective --restore --only refuses cross-device metadata publication and
# preserves the old map byte-for-byte along with unselected sibling payloads.
xdev_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
xdev_sess="$xdev_qbase/2026-03-02_01-00-00"
xdev_sel="$MOCK_HOME/.cache/xdev_selected"
xdev_sib="$MOCK_HOME/.cache/xdev_sibling"
mkdir -p "$xdev_sess/0_Selected" "$xdev_sess/1_Sibling"
printf 'selected-payload\n' > "$xdev_sess/0_Selected/item.txt"
printf 'sibling-payload\n' > "$xdev_sess/1_Sibling/item.txt"
printf 'full|0_Selected|%s|false|%s|%s\nfull|1_Sibling|%s|false|%s|%s\n' \
  "$xdev_sel" "$(id -u)" "$(id -g)" "$xdev_sib" "$(id -u)" "$(id -g)" > "$xdev_sess/quarantine.meta"
cp -- "$xdev_sess/quarantine.meta" "$TEST_ENV_DIR/xdev_sel_meta.before"
xdev_sel_ino=$(stat -c '%i' -- "$xdev_sess/quarantine.meta")
setup_xdev_publish_stubs "$xdev_use_strace"
if ! run_test_case "Selective Restore Refuses Cross-Device Metadata Publication" 1 "xdev_selective.log" \
       --restore latest --only xdev_selected \
   || ! grep -qx 'selected-payload' "$xdev_sel/item.txt" \
   || ! cmp -s "$xdev_sess/quarantine.meta" "$TEST_ENV_DIR/xdev_sel_meta.before" \
   || [[ "$(stat -c '%i' -- "$xdev_sess/quarantine.meta")" != "$xdev_sel_ino" ]] \
   || ! grep -qx 'sibling-payload' "$xdev_sess/1_Sibling/item.txt" \
   || [[ -e "$xdev_sib" ]] \
   || [[ -n "$(find "$xdev_qbase" -maxdepth 1 -name '.restore-meta.*' -print -quit)" ]] \
   || ! grep -qF 'Failed to reconcile restore metadata' "$TEST_ENV_DIR/xdev_selective.log" \
   || ! grep -qF 'Invalid cross-device link' "$TEST_ENV_DIR/xdev_selective.log"; then
  clear_xdev_publish_stubs
  echo -e "${RED}FAIL: selective restore did not refuse cross-device metadata publication cleanly.${NC}"
  cat "$TEST_ENV_DIR/xdev_selective.log" "$xdev_sess/quarantine.meta" 2>/dev/null || true
  exit 1
fi
clear_xdev_publish_stubs

# Same-filesystem selective restore installs the complete replacement map and
# keeps unselected sibling payload intact for a follow-up full restore.
setup_mock_env
xdev_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
xdev_sess="$xdev_qbase/2026-03-02_01-00-01"
xdev_sel="$MOCK_HOME/.cache/xdev_selected"
xdev_sib="$MOCK_HOME/.cache/xdev_sibling"
mkdir -p "$xdev_sess/0_Selected" "$xdev_sess/1_Sibling"
printf 'selected-payload\n' > "$xdev_sess/0_Selected/item.txt"
printf 'sibling-payload\n' > "$xdev_sess/1_Sibling/item.txt"
printf 'full|0_Selected|%s|false|%s|%s\nfull|1_Sibling|%s|false|%s|%s\n' \
  "$xdev_sel" "$(id -u)" "$(id -g)" "$xdev_sib" "$(id -u)" "$(id -g)" > "$xdev_sess/quarantine.meta"
if ! run_test_case "Selective Restore Same-Filesystem Metadata Publication" 0 "xdev_samefs_sel.log" \
       --restore latest --only xdev_selected \
   || ! grep -qx 'selected-payload' "$xdev_sel/item.txt" \
   || [[ "$(cat "$xdev_sess/quarantine.meta")" != "full|1_Sibling|${xdev_sib}|false|$(id -u)|$(id -g)" ]] \
   || ! grep -qx 'sibling-payload' "$xdev_sess/1_Sibling/item.txt" \
   || [[ -n "$(find "$xdev_qbase" -maxdepth 1 -name '.restore-meta.*' -print -quit)" ]] \
   || ! run_test_case "Selective Restore Same-Filesystem Sibling Followup" 0 "xdev_samefs_rest.log" \
        --restore latest \
   || ! grep -qx 'sibling-payload' "$xdev_sib/item.txt" \
   || [[ -e "$xdev_sess" ]]; then
  echo -e "${RED}FAIL: same-filesystem selective restore did not install the replacement map or complete follow-up restore.${NC}"
  cat "$TEST_ENV_DIR/xdev_samefs_sel.log" "$TEST_ENV_DIR/xdev_samefs_rest.log" 2>/dev/null || true
  exit 1
fi

# 2. Aged restore checkpoint refuses EXDEV without retiring staging or altering the map.
setup_mock_env
xdev_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
xdev_sess="$xdev_qbase/2026-03-02_01-00-02"
xdev_aged="$MOCK_HOME/.cache/xdev_aged"
xdev_sib="$MOCK_HOME/.cache/xdev_sibling"
mkdir -p "$xdev_sess/0_Aged" "$xdev_sess/1_Sibling" "$xdev_aged"
printf 'aged-payload\n' > "$xdev_sess/0_Aged/item.txt"
printf 'sibling-payload\n' > "$xdev_sess/1_Sibling/item.txt"
printf 'aged|0_Aged|%s|false|%s|%s\nfull|1_Sibling|%s|false|%s|%s\n' \
  "$xdev_aged" "$(id -u)" "$(id -g)" "$xdev_sib" "$(id -u)" "$(id -g)" > "$xdev_sess/quarantine.meta"
cp -- "$xdev_sess/quarantine.meta" "$TEST_ENV_DIR/xdev_aged_meta.before"
xdev_aged_ino=$(stat -c '%i' -- "$xdev_sess/quarantine.meta")
setup_xdev_publish_stubs "$xdev_use_strace"
if ! run_test_case "Aged Checkpoint Refuses Cross-Device Metadata Publication" 1 "xdev_aged.log" \
       --restore latest --only xdev_aged \
   || ! grep -qx 'aged-payload' "$xdev_aged/item.txt" \
   || [[ ! -d "$xdev_sess/0_Aged" ]] \
   || ! cmp -s "$xdev_sess/quarantine.meta" "$TEST_ENV_DIR/xdev_aged_meta.before" \
   || [[ "$(stat -c '%i' -- "$xdev_sess/quarantine.meta")" != "$xdev_aged_ino" ]] \
   || ! grep -qx 'sibling-payload' "$xdev_sess/1_Sibling/item.txt" \
   || [[ -n "$(find "$xdev_qbase" -maxdepth 1 -name '.restore-meta.*' -print -quit)" ]] \
   || ! grep -qF 'Invalid cross-device link' "$TEST_ENV_DIR/xdev_aged.log"; then
  clear_xdev_publish_stubs
  echo -e "${RED}FAIL: aged restore checkpoint did not refuse cross-device metadata publication cleanly.${NC}"
  cat "$TEST_ENV_DIR/xdev_aged.log" "$xdev_sess/quarantine.meta" 2>/dev/null || true
  exit 1
fi
clear_xdev_publish_stubs

# 3. Cleanup compaction refuses EXDEV while keeping durable sync steps and preserving
# the synced pending rows intact; same-fs compaction syncs temp and session dir.
setup_mock_env
xdev_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
xdev_comp_a="$MOCK_HOME/.cache/xdev_comp_a"
xdev_comp_b="$MOCK_HOME/.cache/xdev_comp_b"
mkdir -p "$xdev_comp_a" "$xdev_comp_b"
printf 'comp-a\n' > "$xdev_comp_a/a.txt"
printf 'comp-b\n' > "$xdev_comp_b/b.txt"
printf 'safe|Xdev Comp A|%s|Compaction target A|0||\nsafe|Xdev Comp B|%s|Compaction target B|0||\n' \
  "$xdev_comp_a" "$xdev_comp_b" > "$TEST_ENV_DIR/xdev_comp.conf"
xdev_sync_log="$TEST_ENV_DIR/xdev_sync.calls"
: > "$xdev_sync_log"
cat > "$TEST_ENV_DIR/bin/sync" <<'XDEV_SYNC'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${MOCK_XDEV_SYNC_LOG:?}"
real_sync=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v sync)
exec "$real_sync" "$@"
XDEV_SYNC
chmod +x "$TEST_ENV_DIR/bin/sync"
export MOCK_XDEV_SYNC_LOG="$xdev_sync_log"
setup_xdev_publish_stubs "$xdev_use_strace"
if ! run_test_case "Cleanup Compaction Refuses Cross-Device Metadata Publication" 1 "xdev_comp.log" \
       --config "$TEST_ENV_DIR/xdev_comp.conf" --clean --trash --force; then
  clear_xdev_publish_stubs
  rm -f "$TEST_ENV_DIR/bin/sync"
  unset MOCK_XDEV_SYNC_LOG
  exit 1
fi
clear_xdev_publish_stubs
rm -f "$TEST_ENV_DIR/bin/sync"
unset MOCK_XDEV_SYNC_LOG
xdev_comp_sess=$(find "$xdev_qbase" -mindepth 1 -maxdepth 1 -type d -print -quit)
if [[ -z "$xdev_comp_sess" ]] \
   || [[ "$(grep -c '^pending-full|' "$xdev_comp_sess/quarantine.meta")" -ne 2 ]] \
   || grep -q '^full|' "$xdev_comp_sess/quarantine.meta" \
   || [[ -n "$(find "$xdev_qbase" -maxdepth 1 -name '.restore-meta.*' -print -quit)" ]] \
   || ! grep -q -- '-- .*/\.restore-meta\.' "$xdev_sync_log" \
   || grep -qxF -- "-- $xdev_comp_sess" "$xdev_sync_log" \
   || ! grep -qF 'Could not finalize recovery mappings' "$TEST_ENV_DIR/xdev_comp.log" \
   || ! grep -qF 'Invalid cross-device link' "$TEST_ENV_DIR/xdev_comp.log" \
   || ! run_test_case "Cleanup Compaction Recovery After EXDEV" 0 "xdev_comp_recover.log" --restore latest \
   || ! grep -qx 'comp-a' "$xdev_comp_a/a.txt" \
   || ! grep -qx 'comp-b' "$xdev_comp_b/b.txt" \
   || [[ -e "$xdev_comp_sess" ]]; then
  echo -e "${RED}FAIL: cleanup compaction did not preserve synced pending rows or durable sync ordering on EXDEV.${NC}"
  cat "$TEST_ENV_DIR/xdev_comp.log" "$xdev_sync_log" "$TEST_ENV_DIR/xdev_comp_recover.log" 2>/dev/null || true
  exit 1
fi

# Verify same-fs compaction keeps both durable sync steps (temp file before rename, session dir after).
: > "$xdev_sync_log"
cat > "$TEST_ENV_DIR/bin/sync" <<'XDEV_SYNC2'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${MOCK_XDEV_SYNC_LOG:?}"
real_sync=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v sync)
exec "$real_sync" "$@"
XDEV_SYNC2
chmod +x "$TEST_ENV_DIR/bin/sync"
export MOCK_XDEV_SYNC_LOG="$xdev_sync_log"
if ! run_test_case "Cleanup Compaction Same-Filesystem Durable Sync" 0 "xdev_comp_ok.log" \
       --config "$TEST_ENV_DIR/xdev_comp.conf" --clean --trash --force; then
  rm -f "$TEST_ENV_DIR/bin/sync"
  unset MOCK_XDEV_SYNC_LOG
  exit 1
fi
rm -f "$TEST_ENV_DIR/bin/sync"
unset MOCK_XDEV_SYNC_LOG
xdev_comp_sess2=$(find "$xdev_qbase" -mindepth 1 -maxdepth 1 -type d -print -quit)
if [[ -z "$xdev_comp_sess2" ]] \
   || [[ "$(grep -c '^full|' "$xdev_comp_sess2/quarantine.meta")" -ne 2 ]] \
   || grep -q '^pending-' "$xdev_comp_sess2/quarantine.meta" \
   || [[ -n "$(find "$xdev_qbase" -maxdepth 1 -name '.restore-meta.*' -print -quit)" ]] \
   || ! grep -q -- '-- .*/\.restore-meta\.' "$xdev_sync_log" \
   || ! grep -qxF -- "-- $xdev_comp_sess2" "$xdev_sync_log"; then
  echo -e "${RED}FAIL: same-filesystem compaction did not sync temp file and session directory or publish complete map.${NC}"
  cat "$TEST_ENV_DIR/xdev_comp_ok.log" "$xdev_sync_log" 2>/dev/null || true
  exit 1
fi

# 4. Older GNU coreutils (mv without --no-copy) falls back to Python 3 os.replace
# (still refusing EXDEV), and fails closed when Python 3 is also unavailable.
setup_mock_env
xdev_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
xdev_sess="$xdev_qbase/2026-03-02_01-00-03"
xdev_sel="$MOCK_HOME/.cache/xdev_legacy_sel"
xdev_sib="$MOCK_HOME/.cache/xdev_legacy_sib"
mkdir -p "$xdev_sess/0_Selected" "$xdev_sess/1_Sibling"
printf 'legacy-selected\n' > "$xdev_sess/0_Selected/item.txt"
printf 'legacy-sibling\n' > "$xdev_sess/1_Sibling/item.txt"
printf 'full|0_Selected|%s|false|%s|%s\nfull|1_Sibling|%s|false|%s|%s\n' \
  "$xdev_sel" "$(id -u)" "$(id -g)" "$xdev_sib" "$(id -u)" "$(id -g)" > "$xdev_sess/quarantine.meta"
cat > "$TEST_ENV_DIR/bin/mv" <<'LEGACY_MV'
#!/usr/bin/env bash
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
if [[ "${1:-}" == --help ]]; then
  "$real_mv" --help | grep -v -- '--no-copy'
  exit 0
fi
for arg in "$@"; do
  [[ "$arg" == -- ]] && break
  if [[ "$arg" == --no-copy ]]; then
    echo "mv: unrecognized option '--no-copy'" >&2
    exit 1
  fi
done
exec "$real_mv" "$@"
LEGACY_MV
chmod +x "$TEST_ENV_DIR/bin/mv"
if ! run_test_case "Selective Restore Legacy mv Falls Back To Python Rename" 0 "xdev_legacy_ok.log" \
       --restore latest --only xdev_legacy_sel \
   || ! grep -qx 'legacy-selected' "$xdev_sel/item.txt" \
   || [[ "$(cat "$xdev_sess/quarantine.meta")" != "full|1_Sibling|${xdev_sib}|false|$(id -u)|$(id -g)" ]] \
   || ! grep -qx 'legacy-sibling' "$xdev_sess/1_Sibling/item.txt" \
   || [[ -n "$(find "$xdev_qbase" -maxdepth 1 -name '.restore-meta.*' -print -quit)" ]]; then
  rm -f "$TEST_ENV_DIR/bin/mv"
  echo -e "${RED}FAIL: legacy GNU mv without --no-copy did not publish via Python 3 rename.${NC}"
  cat "$TEST_ENV_DIR/xdev_legacy_ok.log" 2>/dev/null || true
  exit 1
fi

# Legacy mv + Python 3 still refuses EXDEV.
rm -rf "$xdev_sel" "$xdev_sess"
mkdir -p "$xdev_sess/0_Selected" "$xdev_sess/1_Sibling"
printf 'legacy-selected\n' > "$xdev_sess/0_Selected/item.txt"
printf 'legacy-sibling\n' > "$xdev_sess/1_Sibling/item.txt"
printf 'full|0_Selected|%s|false|%s|%s\nfull|1_Sibling|%s|false|%s|%s\n' \
  "$xdev_sel" "$(id -u)" "$(id -g)" "$xdev_sib" "$(id -u)" "$(id -g)" > "$xdev_sess/quarantine.meta"
cp -- "$xdev_sess/quarantine.meta" "$TEST_ENV_DIR/xdev_legacy_meta.before"
xdev_legacy_ino=$(stat -c '%i' -- "$xdev_sess/quarantine.meta")
cat > "$TEST_ENV_DIR/bin/python3" <<'LEGACY_PY_XDEV'
#!/usr/bin/env bash
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
if [[ "${@: -1}" == */quarantine.meta ]]; then
  if [[ "${MOCK_XDEV_USE_STRACE:-false}" == true ]]; then
    exec strace -qq -o /dev/null -e inject=rename,renameat,renameat2:error=EXDEV "$real_py" "$@"
  fi
  printf "mv: cannot move '%s' to '%s': Invalid cross-device link\n" "${@: -2:1}" "${@: -1}" >&2
  exit 1
fi
exec "$real_py" "$@"
LEGACY_PY_XDEV
chmod +x "$TEST_ENV_DIR/bin/python3"
export MOCK_XDEV_USE_STRACE="$xdev_use_strace"
if ! run_test_case "Selective Restore Legacy mv Python Rename Refuses EXDEV" 1 "xdev_legacy_exdev.log" \
       --restore latest --only xdev_legacy_sel \
   || ! cmp -s "$xdev_sess/quarantine.meta" "$TEST_ENV_DIR/xdev_legacy_meta.before" \
   || [[ "$(stat -c '%i' -- "$xdev_sess/quarantine.meta")" != "$xdev_legacy_ino" ]] \
   || ! grep -qx 'legacy-sibling' "$xdev_sess/1_Sibling/item.txt" \
   || [[ -n "$(find "$xdev_qbase" -maxdepth 1 -name '.restore-meta.*' -print -quit)" ]] \
   || ! grep -qF 'Invalid cross-device link' "$TEST_ENV_DIR/xdev_legacy_exdev.log"; then
  rm -f "$TEST_ENV_DIR/bin/mv" "$TEST_ENV_DIR/bin/python3"
  unset MOCK_XDEV_USE_STRACE
  echo -e "${RED}FAIL: legacy GNU mv Python fallback did not refuse EXDEV cleanly.${NC}"
  cat "$TEST_ENV_DIR/xdev_legacy_exdev.log" 2>/dev/null || true
  exit 1
fi
rm -f "$TEST_ENV_DIR/bin/python3"
unset MOCK_XDEV_USE_STRACE

# Legacy mv without Python 3 fails closed on both payload moves and metadata publication
# rather than falling back to copy-capable mv -nT / mv -fT.
rm -rf "$xdev_sel" "$xdev_sess"
mkdir -p "$xdev_sess/0_Selected" "$xdev_sess/1_Sibling"
printf 'legacy-selected\n' > "$xdev_sess/0_Selected/item.txt"
printf 'legacy-sibling\n' > "$xdev_sess/1_Sibling/item.txt"
printf 'full|0_Selected|%s|false|%s|%s\nfull|1_Sibling|%s|false|%s|%s\n' \
  "$xdev_sel" "$(id -u)" "$(id -g)" "$xdev_sib" "$(id -u)" "$(id -g)" > "$xdev_sess/quarantine.meta"
cp -- "$xdev_sess/quarantine.meta" "$TEST_ENV_DIR/xdev_nopy_meta.before"
xdev_nopy_ino=$(stat -c '%i' -- "$xdev_sess/quarantine.meta")
cat > "$TEST_ENV_DIR/xdev_hide_python.env" <<'HIDE_PY_ENV'
command() {
  if [[ "$*" == "-v python3" ]]; then return 1; fi
  builtin command "$@"
}
python3() { return 127; }
HIDE_PY_ENV
if ! BASH_ENV="$TEST_ENV_DIR/xdev_hide_python.env" \
       run_test_case "Selective Restore Legacy mv Without Python Fails Closed (Payload Move)" 1 "xdev_legacy_nopy_move.log" \
       --restore latest --only xdev_legacy_sel \
   || [[ -e "$xdev_sel" ]] \
   || ! grep -qx 'legacy-selected' "$xdev_sess/0_Selected/item.txt" \
   || ! cmp -s "$xdev_sess/quarantine.meta" "$TEST_ENV_DIR/xdev_nopy_meta.before" \
   || [[ "$(stat -c '%i' -- "$xdev_sess/quarantine.meta")" != "$xdev_nopy_ino" ]] \
   || ! grep -qx 'legacy-sibling' "$xdev_sess/1_Sibling/item.txt" \
   || ! grep -qF 'Safe no-replace payload move requires Python 3 or GNU mv --no-copy' "$TEST_ENV_DIR/xdev_legacy_nopy_move.log"; then
  rm -f "$TEST_ENV_DIR/bin/mv" "$TEST_ENV_DIR/xdev_hide_python.env"
  echo -e "${RED}FAIL: legacy GNU mv without Python 3 did not fail closed on payload move.${NC}"
  cat "$TEST_ENV_DIR/xdev_legacy_nopy_move.log" 2>/dev/null || true
  exit 1
fi
# Also exercise metadata reconciliation directly (already-restored selected row) with legacy mv + no Python 3.
mv -- "$xdev_sess/0_Selected" "$xdev_sel"
if ! BASH_ENV="$TEST_ENV_DIR/xdev_hide_python.env" \
       run_test_case "Selective Restore Legacy mv Without Python Fails Closed" 1 "xdev_legacy_nopy.log" \
       --restore latest --only xdev_legacy_sel \
   || ! cmp -s "$xdev_sess/quarantine.meta" "$TEST_ENV_DIR/xdev_nopy_meta.before" \
   || [[ "$(stat -c '%i' -- "$xdev_sess/quarantine.meta")" != "$xdev_nopy_ino" ]] \
   || ! grep -qx 'legacy-sibling' "$xdev_sess/1_Sibling/item.txt" \
   || [[ -n "$(find "$xdev_qbase" -maxdepth 1 -name '.restore-meta.*' -print -quit)" ]] \
   || ! grep -qF 'Rename-only metadata replacement requires GNU mv --no-copy or Python 3' "$TEST_ENV_DIR/xdev_legacy_nopy.log"; then
  rm -f "$TEST_ENV_DIR/bin/mv" "$TEST_ENV_DIR/xdev_hide_python.env"
  echo -e "${RED}FAIL: legacy GNU mv without Python 3 did not fail closed.${NC}"
  cat "$TEST_ENV_DIR/xdev_legacy_nopy.log" 2>/dev/null || true
  exit 1
fi
rm -f "$TEST_ENV_DIR/bin/mv" "$TEST_ENV_DIR/xdev_hide_python.env"
echo -e "${GREEN}PASS: quarantine metadata publication is rename-only across selective restore, aged checkpointing, cleanup compaction, and legacy coreutils fallback.${NC}"

# A retried --restore after an interrupted restore treats a missing payload
# whose original path is already present as already restored, drops its stale
# record, restores remaining targets, and retires the session; a missing payload
# whose original path is also absent still fails and keeps the session.
setup_mock_env
q_retry_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-03_00-00-00"
mkdir -p "$q_retry_sess/0_First_Target" "$q_retry_sess/1_Second_Target"
printf 'first-restored\n' > "$q_retry_sess/0_First_Target/a.txt"
printf 'second-pending\n' > "$q_retry_sess/1_Second_Target/b.txt"
printf 'full|0_First_Target|%s/.cache/retry_first|false|%s|%s\nfull|1_Second_Target|%s/.cache/retry_second|false|%s|%s\n' \
  "$MOCK_HOME" "$(id -u)" "$(id -g)" "$MOCK_HOME" "$(id -u)" "$(id -g)" > "$q_retry_sess/quarantine.meta"
# Simulate an interrupted restore: first target payload already moved back, record still in quarantine.meta.
mv "$q_retry_sess/0_First_Target" "$MOCK_HOME/.cache/retry_first"
retry_ops_log="$MOCK_HOME/.cache/linux-cleaner/operations.log"
rm -f "$retry_ops_log"

if ! run_test_case "Restore Retry After Interrupted Restore" 0 "restore_retry_interrupted.log" \
       --restore latest --log \
   || ! grep -qF "Note: '$MOCK_HOME/.cache/retry_first' is already restored; dropping its stale record." "$TEST_ENV_DIR/restore_retry_interrupted.log" \
   || ! grep -qx 'first-restored' "$MOCK_HOME/.cache/retry_first/a.txt" \
   || ! grep -qx 'second-pending' "$MOCK_HOME/.cache/retry_second/b.txt" \
   || [[ -d "$q_retry_sess" ]] \
   || ! grep -q "mode=restore session='2026-03-03_00-00-00' path='$MOCK_HOME/.cache/retry_first' outcome=success" "$retry_ops_log" \
   || ! grep -q "mode=restore session='2026-03-03_00-00-00' path='$MOCK_HOME/.cache/retry_second' outcome=success" "$retry_ops_log"; then
  echo -e "${RED}FAIL: retried restore after interruption did not complete or retire the session.${NC}"
  cat "$TEST_ENV_DIR/restore_retry_interrupted.log" "$retry_ops_log" 2>/dev/null || true
  exit 1
fi

setup_mock_env
q_missing_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-04_00-00-00"
mkdir -p "$q_missing_sess/1_Present_Target"
printf 'present-payload\n' > "$q_missing_sess/1_Present_Target/b.txt"
printf 'full|0_Missing_Target|%s/.cache/truly_missing|false|%s|%s\nfull|1_Present_Target|%s/.cache/present_restored|false|%s|%s\n' \
  "$MOCK_HOME" "$(id -u)" "$(id -g)" "$MOCK_HOME" "$(id -u)" "$(id -g)" > "$q_missing_sess/quarantine.meta"
missing_ops_log="$MOCK_HOME/.cache/linux-cleaner/operations.log"
rm -f "$missing_ops_log"

if ! run_test_case "Restore Missing Source Still Fails" 1 "restore_missing_source.log" \
       --restore latest --log \
   || ! grep -qF "Warning: Quarantined source path '$q_missing_sess/0_Missing_Target' not found. Skipping." "$TEST_ENV_DIR/restore_missing_source.log" \
   || [[ -e "$MOCK_HOME/.cache/truly_missing" ]] \
   || ! grep -qx 'present-payload' "$MOCK_HOME/.cache/present_restored/b.txt" \
   || [[ ! -d "$q_missing_sess" ]] \
   || ! grep -qF "|$MOCK_HOME/.cache/truly_missing|" "$q_missing_sess/quarantine.meta" \
   || grep -qF "|$MOCK_HOME/.cache/present_restored|" "$q_missing_sess/quarantine.meta" \
   || ! grep -q "mode=restore session='2026-03-04_00-00-00' path='$MOCK_HOME/.cache/truly_missing' outcome=missing" "$missing_ops_log"; then
  echo -e "${RED}FAIL: missing quarantine payload with absent original path did not fail or keep its metadata record.${NC}"
  cat "$TEST_ENV_DIR/restore_missing_source.log" "$q_missing_sess/quarantine.meta" "$missing_ops_log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: retried restore after interruption completes and retires the session; truly missing source still fails.${NC}"

# An aged target's directory survives quarantine, so a missing aged payload is
# never mistaken for an already-restored one.
setup_mock_env
q_aged_missing_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-05_00-00-00"
mkdir -p "$q_aged_missing_sess" "$MOCK_HOME/.cache/aged_kept_dir"
printf 'aged|0_Aged_Missing|%s/.cache/aged_kept_dir|false|%s|%s\n' \
  "$MOCK_HOME" "$(id -u)" "$(id -g)" > "$q_aged_missing_sess/quarantine.meta"
if ! run_test_case "Restore Missing Aged Source Still Fails" 1 "restore_missing_aged.log" --restore latest \
   || ! grep -qF "|$MOCK_HOME/.cache/aged_kept_dir|" "$q_aged_missing_sess/quarantine.meta"; then
  echo -e "${RED}FAIL: a missing aged payload was treated as already restored.${NC}"
  cat "$TEST_ENV_DIR/restore_missing_aged.log" 2>/dev/null || true
  exit 1
fi

# Cross-filesystem quarantine checks available space on the quarantine base
# before moving: refuses a target larger than free space (leaving it in place
# with no session record and exiting 1), while a fitting cross-filesystem target
# quarantines normally.
setup_mock_env
xfs_target="$OUTSIDE_DIR/xfs_build"
mkdir -p "$xfs_target"
printf 'cross-fs-payload\n' > "$xfs_target/artifact.bin"
bind_target="$OUTSIDE_DIR/bind_build"
mkdir -p "$bind_target"
printf 'bind-mount-payload\n' > "$bind_target/artifact.bin"
xfs_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
cat > "$TEST_ENV_DIR/xfs_trash.conf" <<EOF
safe|XFS Build|$xfs_target|Cross-filesystem build target|0||
EOF
cat > "$TEST_ENV_DIR/bind_trash.conf" <<EOF
safe|Bind Build|$bind_target|Same-device different-mount target|0||
EOF

cat > "$TEST_ENV_DIR/bin/stat" <<'MOCK_XFS_STAT'
#!/usr/bin/env bash
real_stat=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v stat)
if [[ "${1:-}" == "-c" && ( "${2:-}" == "%d" || "${2:-}" == "%d %m" ) ]]; then
  case "${3:-}" in
    *xfs_build*)
      if [[ "${2:-}" == "%d %m" ]]; then echo "999991 /mnt/xfs"; else echo 999991; fi
      exit 0
      ;;
    *bind_build*)
      if [[ "${2:-}" == "%d %m" ]]; then echo "999992 /mnt/bind"; else echo 999992; fi
      exit 0
      ;;
    */.cache/linux-cleaner/quarantine*)
      if [[ "${2:-}" == "%d %m" ]]; then echo "999992 /home"; else echo 999992; fi
      exit 0
      ;;
  esac
fi
exec "$real_stat" "$@"
MOCK_XFS_STAT
chmod +x "$TEST_ENV_DIR/bin/stat"

cat > "$TEST_ENV_DIR/bin/df" <<'MOCK_XFS_DF_LOW'
#!/usr/bin/env bash
real_df=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v df)
for arg in "$@"; do
  case "$arg" in
    */.cache/linux-cleaner/quarantine*)
      # Reject flags the real df would reject, so the mock cannot hide them.
      "$real_df" "$@" > /dev/null 2>&1 || exit 1
      printf 'Avail\n1\n'
      exit 0
      ;;
  esac
done
exec "$real_df" "$@"
MOCK_XFS_DF_LOW
chmod +x "$TEST_ENV_DIR/bin/df"

if ! run_test_case "Trash Cross Filesystem Space Guard" 1 "xfs_trash_low.log" \
       --config "$TEST_ENV_DIR/xfs_trash.conf" --clean --trash --force \
   || ! grep -q "Error: Not enough free space to quarantine 'XFS Build' (needs .*, 1 B free); left in place\." "$TEST_ENV_DIR/xfs_trash_low.log" \
   || ! grep -q '^Result: cleaned=0 skipped=0 failed=1 ' "$TEST_ENV_DIR/xfs_trash_low.log" \
   || ! grep -qx 'Failed targets: XFS Build' "$TEST_ENV_DIR/xfs_trash_low.log" \
   || ! grep -qx 'cross-fs-payload' "$xfs_target/artifact.bin" \
   || [[ -n "$(find "$xfs_qbase" -mindepth 1 -maxdepth 1 -type d -print -quit 2>/dev/null)" ]] \
   || [[ -n "$(find "$xfs_qbase" -name quarantine.meta -print -quit 2>/dev/null)" ]]; then
  rm -f "$TEST_ENV_DIR/bin/stat" "$TEST_ENV_DIR/bin/df"
  echo -e "${RED}FAIL: cross-filesystem quarantine with 1 B free did not fail cleanly or modified the target/session.${NC}"
  cat "$TEST_ENV_DIR/xfs_trash_low.log" 2>/dev/null || true
  exit 1
fi

if ! run_test_case "Trash Cross Mount Same Device Space Guard" 1 "bind_trash_low.log" \
       --config "$TEST_ENV_DIR/bind_trash.conf" --clean --trash --force \
   || ! grep -q "Error: Not enough free space to quarantine 'Bind Build' (needs .*, 1 B free); left in place\." "$TEST_ENV_DIR/bind_trash_low.log" \
   || ! grep -q '^Result: cleaned=0 skipped=0 failed=1 ' "$TEST_ENV_DIR/bind_trash_low.log" \
   || ! grep -qx 'Failed targets: Bind Build' "$TEST_ENV_DIR/bind_trash_low.log" \
   || ! grep -qx 'bind-mount-payload' "$bind_target/artifact.bin" \
   || [[ -n "$(find "$xfs_qbase" -mindepth 1 -maxdepth 1 -type d -print -quit 2>/dev/null)" ]] \
   || [[ -n "$(find "$xfs_qbase" -name quarantine.meta -print -quit 2>/dev/null)" ]]; then
  rm -f "$TEST_ENV_DIR/bin/stat" "$TEST_ENV_DIR/bin/df"
  echo -e "${RED}FAIL: cross-mount same-device quarantine with 1 B free did not fail cleanly or modified the target/session.${NC}"
  cat "$TEST_ENV_DIR/bind_trash_low.log" 2>/dev/null || true
  exit 1
fi

cat > "$TEST_ENV_DIR/bin/df" <<'MOCK_XFS_DF_PLENTY'
#!/usr/bin/env bash
real_df=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v df)
for arg in "$@"; do
  case "$arg" in
    */.cache/linux-cleaner/quarantine*)
      # Reject flags the real df would reject, so the mock cannot hide them.
      "$real_df" "$@" > /dev/null 2>&1 || exit 1
      printf 'Avail\n1073741824\n'
      exit 0
      ;;
  esac
done
exec "$real_df" "$@"
MOCK_XFS_DF_PLENTY
chmod +x "$TEST_ENV_DIR/bin/df"

if ! run_test_case "Trash Cross Filesystem Space Guard Fits" 0 "xfs_trash_fits.log" \
       --config "$TEST_ENV_DIR/xfs_trash.conf" --clean --trash --force \
   || [[ -e "$xfs_target" ]] \
   || ! grep -q '^Result: cleaned=1 skipped=0 failed=0 ' "$TEST_ENV_DIR/xfs_trash_fits.log" \
   || [[ -z "$(find "$xfs_qbase" -name quarantine.meta -print -quit 2>/dev/null)" ]]; then
  rm -f "$TEST_ENV_DIR/bin/stat" "$TEST_ENV_DIR/bin/df"
  echo -e "${RED}FAIL: cross-filesystem quarantine that fits did not succeed.${NC}"
  cat "$TEST_ENV_DIR/xfs_trash_fits.log" 2>/dev/null || true
  exit 1
fi
rm -f "$TEST_ENV_DIR/bin/stat" "$TEST_ENV_DIR/bin/df"
echo -e "${GREEN}PASS: cross-filesystem quarantine refuses targets larger than free space and allows fitting ones.${NC}"

# Restore checks the full payload or the entire aged staging directory before
# moving anything, preserving the record for a retry when space is insufficient.
for xfs_restore_type in Full Aged; do
  setup_mock_env
  xfs_restore_target="$OUTSIDE_DIR/xfs_restore/${xfs_restore_type,,}"
  xfs_restore_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-06_00-00-00"
  xfs_restore_src="$xfs_restore_session/0_XFS_Restore"
  mkdir -p "$xfs_restore_src/nested"
  printf 'cross-fs-restore\n' > "$xfs_restore_src/artifact.bin"
  printf 'nested-restore\n' > "$xfs_restore_src/nested/old.bin"
  if [[ "$xfs_restore_type" == Aged ]]; then
    mkdir -p "$xfs_restore_target"
    printf 'retained-file\n' > "$xfs_restore_target/recent.bin"
  fi
  printf '%s|0_XFS_Restore|%s|false|%s|%s\n' \
    "${xfs_restore_type,,}" "$xfs_restore_target" "$(id -u)" "$(id -g)" > "$xfs_restore_session/quarantine.meta"
  xfs_restore_meta=$(cat "$xfs_restore_session/quarantine.meta")

  cat > "$TEST_ENV_DIR/bin/stat" <<'MOCK_XFS_RESTORE_STAT'
#!/usr/bin/env bash
real_stat=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v stat)
if [[ "${1:-}" == "-c" && ( "${2:-}" == "%d" || "${2:-}" == "%d %m" ) ]]; then
  case "${3:-}" in
    */.cache/linux-cleaner/quarantine/*)
      if [[ "${2:-}" == "%d %m" ]]; then echo "999991 /home"; else echo 999991; fi
      exit 0
      ;;
    */outside_dir/xfs_restore*)
      if [[ "${2:-}" == "%d %m" ]]; then echo "999992 /mnt/xfs"; else echo 999992; fi
      exit 0
      ;;
  esac
fi
exec "$real_stat" "$@"
MOCK_XFS_RESTORE_STAT
  cat > "$TEST_ENV_DIR/bin/df" <<'MOCK_XFS_RESTORE_DF'
#!/usr/bin/env bash
real_df=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v df)
for arg in "$@"; do
  case "$arg" in
    */outside_dir/xfs_restore*)
      "$real_df" "$@" > /dev/null 2>&1 || exit 1
      printf 'Avail\n%s\n' "${MOCK_RESTORE_AVAIL:-1}"
      exit 0
      ;;
  esac
done
exec "$real_df" "$@"
MOCK_XFS_RESTORE_DF
  chmod +x "$TEST_ENV_DIR/bin/stat" "$TEST_ENV_DIR/bin/df"

  if ! run_test_case "Restore $xfs_restore_type Cross Filesystem Space Guard" 1 "xfs_restore_low.log" --restore latest \
     || ! grep -q "Error: Not enough free space to restore '$xfs_restore_target' (needs .*, 1 B free); kept in quarantine\." "$TEST_ENV_DIR/xfs_restore_low.log" \
     || ! grep -qx 'cross-fs-restore' "$xfs_restore_src/artifact.bin" \
     || ! grep -qx 'nested-restore' "$xfs_restore_src/nested/old.bin" \
     || [[ "$(cat "$xfs_restore_session/quarantine.meta")" != "$xfs_restore_meta" ]] \
     || [[ -e "$xfs_restore_target/artifact.bin" || -e "$xfs_restore_target/nested/old.bin" ]]; then
    echo -e "${RED}FAIL: $xfs_restore_type cross-filesystem restore with 1 B free modified the payload or record.${NC}"
    cat "$TEST_ENV_DIR/xfs_restore_low.log" 2>/dev/null || true
    exit 1
  fi

  if ! MOCK_RESTORE_AVAIL=1073741824 \
       run_test_case "Restore $xfs_restore_type Cross Filesystem Space Guard Fits" 0 "xfs_restore_fits.log" --restore latest \
     || ! grep -qx 'cross-fs-restore' "$xfs_restore_target/artifact.bin" \
     || ! grep -qx 'nested-restore' "$xfs_restore_target/nested/old.bin" \
     || [[ -d "$xfs_restore_session" ]]; then
    echo -e "${RED}FAIL: $xfs_restore_type cross-filesystem restore that fits did not succeed.${NC}"
    cat "$TEST_ENV_DIR/xfs_restore_fits.log" 2>/dev/null || true
    exit 1
  fi
  if [[ "$xfs_restore_type" == Aged ]] && ! grep -qx 'retained-file' "$xfs_restore_target/recent.bin"; then
    echo -e "${RED}FAIL: aged cross-filesystem restore modified a retained destination file.${NC}"
    exit 1
  fi
  rm -f "$TEST_ENV_DIR/bin/stat" "$TEST_ENV_DIR/bin/df"
  echo -e "${GREEN}PASS: $xfs_restore_type cross-filesystem restore keeps oversized payloads and records, then restores when space permits.${NC}"
done

# --trash-keep-days / LINUX_CLEANER_TRASH_KEEP_DAYS: purge quarantine sessions
# older than DAYS at the end of a non-dry-run cleanup, never the newly created
# session, and never in dry-run mode.
setup_mock_env
tkd_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
tkd_old_sess="$tkd_qbase/2020-01-01_00-00-00"
mkdir -p "$tkd_old_sess/0_Old_Target"
printf 'old-quarantined\n' > "$tkd_old_sess/0_Old_Target/old.txt"
printf 'full|0_Old_Target|%s/.cache/old_target|false|%s|%s\n' \
  "$MOCK_HOME" "$(id -u)" "$(id -g)" > "$tkd_old_sess/quarantine.meta"
touch -d "10 days ago" "$tkd_old_sess"

# Dry-run purges nothing even when --trash-keep-days is passed.
if ! run_test_case "Trash Keep Days Dry Run Purges Nothing" 0 "tkd_dry.log" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run --trash --trash-keep-days 7 \
   || [[ ! -d "$tkd_old_sess" ]]; then
  echo -e "${RED}FAIL: --dry-run with --trash-keep-days removed the old quarantine session.${NC}"
  cat "$TEST_ENV_DIR/tkd_dry.log" 2>/dev/null || true
  exit 1
fi

if ! run_test_case "Trash Keep Days Purges Old Sessions" 0 "tkd_purge.log" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --clean --trash --force --trash-keep-days 7 \
   || [[ -d "$tkd_old_sess" ]] \
   || [[ "$(find "$tkd_qbase" -mindepth 1 -maxdepth 1 -type d | wc -l)" -ne 1 ]] \
   || ! grep -q "Purged 2020-01-01_00-00-00" "$TEST_ENV_DIR/tkd_purge.log"; then
  echo -e "${RED}FAIL: --trash-keep-days 7 did not purge the 10-day-old session or lost the newly created session.${NC}"
  cat "$TEST_ENV_DIR/tkd_purge.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: --trash-keep-days 7 purged the old session and kept the newly created one.${NC}"

setup_mock_env
tkd_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
tkd_recent_sess="$tkd_qbase/2026-01-01_00-00-00"
mkdir -p "$tkd_recent_sess/0_Recent_Target"
printf 'recent-quarantined\n' > "$tkd_recent_sess/0_Recent_Target/recent.txt"
printf 'full|0_Recent_Target|%s/.cache/recent_target|false|%s|%s\n' \
  "$MOCK_HOME" "$(id -u)" "$(id -g)" > "$tkd_recent_sess/quarantine.meta"
touch -d "2 days ago" "$tkd_recent_sess"

if ! LINUX_CLEANER_TRASH_KEEP_DAYS=1 LINUX_CLEANER_TRASH=1 \
     run_test_case "Trash Keep Days Keeps Recent Sessions" 0 "tkd_recent.log" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --clean --force --trash-keep-days 7 \
   || [[ ! -d "$tkd_recent_sess" ]] \
   || [[ "$(find "$tkd_qbase" -mindepth 1 -maxdepth 1 -type d | wc -l)" -ne 2 ]] \
   || ! grep -q "No quarantine sessions older than 7 day(s)." "$TEST_ENV_DIR/tkd_recent.log"; then
  echo -e "${RED}FAIL: --trash-keep-days 7 (overriding LINUX_CLEANER_TRASH_KEEP_DAYS=1) did not keep the 2-day-old session and the new session.${NC}"
  cat "$TEST_ENV_DIR/tkd_recent.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: --trash-keep-days keeps recent sessions and overrides LINUX_CLEANER_TRASH_KEEP_DAYS.${NC}"

if ! run_test_case "Trash Keep Days Rejected With Restore" 1 "tkd_norestore.log" \
       --trash-keep-days 7 --restore latest \
   || ! grep -q "trash-keep-days applies only to cleanup" "$TEST_ENV_DIR/tkd_norestore.log" \
   || ! run_test_case "Trash Keep Days Invalid Value Rejected" 1 "tkd_invalid.log" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --trash-keep-days -5 --dry-run \
   || ! grep -q -- "--trash-keep-days expects a non-negative integer" "$TEST_ENV_DIR/tkd_invalid.log"; then
  echo -e "${RED}FAIL: --trash-keep-days validation or mutual exclusion with --restore did not behave as expected.${NC}"
  cat "$TEST_ENV_DIR/tkd_norestore.log" "$TEST_ENV_DIR/tkd_invalid.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: --trash-keep-days rejects invalid day counts and non-cleanup modes.${NC}"

# A run with nothing to clean still retires old sessions, so a quiet day (or a
# --min-reclaim skip) cannot let quarantine grow.
setup_mock_env
tkd_idle_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-02-02_00-00-00"
mkdir -p "$tkd_idle_sess"
touch -d "10 days ago" "$tkd_idle_sess"
cat > "$TEST_ENV_DIR/tkd_idle.conf" <<'EOF'
safe|Absent Target|$HOME/.cache/tkd_absent|Never exists|0||
EOF
if ! run_test_case "Trash Keep Days Nothing To Clean" 0 "tkd_idle.log" \
       --config "$TEST_ENV_DIR/tkd_idle.conf" --clean --trash --force --trash-keep-days 7 \
   || ! grep -q "Everything is already clean" "$TEST_ENV_DIR/tkd_idle.log" \
   || [[ -d "$tkd_idle_sess" ]]; then
  echo -e "${RED}FAIL: a cleanup with nothing to clean did not apply --trash-keep-days.${NC}"
  cat "$TEST_ENV_DIR/tkd_idle.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: --trash-keep-days also runs when there is nothing to clean.${NC}"

