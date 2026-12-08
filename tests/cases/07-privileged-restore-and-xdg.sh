# shellcheck shell=bash
# SPDX-License-Identifier: GPL-3.0-or-later
# shellcheck source=tests/lib/harness.sh
[[ -n "${CLEANER_TEST_HARNESS_LOADED:-}" ]] || source "$(dirname "${BASH_SOURCE[0]}")/../lib/harness.sh"

# Even a same-UID/GID chown clears setuid on Linux. Check it alongside the
# numeric owners so the real inode exposes a handoff under the unprivileged sudo shim.
setup_mock_env
hl_canary="$OUTSIDE_DIR/shared"
printf 'shared payload\n' > "$hl_canary"
touch -d '10 days ago' "$hl_canary"
chmod 4755 "$hl_canary"
hl_attrs=$(stat -c '%u:%g:%a' -- "$hl_canary")
if [[ "$EUID" -ne 0 ]]; then
  cat > "$TEST_ENV_DIR/unlock_link_target" <<'HL_UNLOCK'
#!/bin/sh
[ ! -d "$HL_TARGET" ] || chmod u+rwx -- "$HL_TARGET"
HL_UNLOCK
  chmod +x "$TEST_ENV_DIR/unlock_link_target"
  for hl_age in 0 5; do
    hl_target="$MOCK_HOME/.cache/linked-$hl_age"
    mkdir -p "$hl_target/sub"
    ln -- "$hl_canary" "$hl_target/sub/shared"
    printf 'ordinary payload\n' > "$hl_target/sub/ordinary"
    touch -d '10 days ago' "$hl_target/sub/ordinary"
    printf 'safe|Linked|%s|Hard link test|%s||\n' "$hl_target" "$hl_age" > "$TEST_ENV_DIR/linked.conf"
    chmod 000 "$hl_target"
    HL_TARGET="$hl_target" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/unlock_link_target" \
      run_test_case "Privileged Quarantine With External Hard Link (age $hl_age)" 1 link_clean.log \
        --config "$TEST_ENV_DIR/linked.conf" --clean --trash --force
    if [[ ! "$hl_target/sub/shared" -ef "$hl_canary" || "$(stat -c '%u:%g:%a' -- "$hl_canary")" != "$hl_attrs" ]] \
       || ! grep -q 'hard link' "$TEST_ENV_DIR/link_clean.log"; then
      echo -e "${RED}FAIL: privileged quarantine moved or changed the shared inode, or missed the refusal.${NC}"
      exit 1
    fi
    if [[ "$hl_age" == 0 ]]; then
      [[ -f "$hl_target/sub/ordinary" ]]
      [[ -z $(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -name quarantine.meta -print -quit) ]]
    else
      [[ ! -e "$hl_target/sub/ordinary" ]]
      run_test_case "Restore Unshared Sibling From Partial Aged Quarantine" 0 link_retry.log --restore latest
      grep -qx 'ordinary payload' "$hl_target/sub/ordinary"
    fi
  done
fi

# Links can also appear after quarantine, including in older sessions. Keep
# privileged payloads for retry and preserve the inode on ordinary restores.
hl_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-02-06_00-00-00"
mkdir -p "$hl_session"
for hl_type in full aged; do
  for hl_sudo in true false; do
    hl_rel="$hl_type-$hl_sudo"
    mkdir -p "$hl_session/$hl_rel/sub"
    ln -- "$hl_canary" "$hl_session/$hl_rel/sub/shared"
    printf '%s|%s|%s/%s|%s|%s|%s\n' "$hl_type" "$hl_rel" "$MOCK_HOME" "$hl_rel" \
      "$hl_sudo" "$(id -u)" "$(id -g)" >> "$hl_session/quarantine.meta"
  done
done
run_test_case "Preview Restore With External Hard Links" 0 link_preview.log --restore "${hl_session##*/}" --dry-run
run_test_case "Restore With External Hard Links" 1 link_restore.log --restore "${hl_session##*/}"
for hl_type in full aged; do
  if [[ -e "$MOCK_HOME/$hl_type-true/sub/shared" || ! "$hl_session/$hl_type-true/sub/shared" -ef "$hl_canary" \
        || ! "$MOCK_HOME/$hl_type-false/sub/shared" -ef "$hl_canary" ]] \
     || ! grep -qxF "conflict  $MOCK_HOME/$hl_type-true" "$TEST_ENV_DIR/link_preview.log" \
     || ! grep -qxF "would restore  $MOCK_HOME/$hl_type-false" "$TEST_ENV_DIR/link_preview.log" \
     || ! grep -qF "$hl_type|$hl_type-true|" "$hl_session/quarantine.meta" \
     || grep -qF "$hl_type|$hl_type-false|" "$hl_session/quarantine.meta"; then
    echo -e "${RED}FAIL: $hl_type restore mishandled a shared inode or its recovery record.${NC}"
    exit 1
  fi
done
[[ "$(stat -c '%u:%g:%a' -- "$hl_canary")" == "$hl_attrs" ]]
echo -e "${GREEN}PASS: quarantine and restore preserve ownership through external hard links.${NC}"

# A privileged restore must never move or chown a root-owned path reached through
# a symlinked payload or ancestor inside the user-owned quarantine session, nor
# accept a "." component (such as "0_aged/.") in quarantine.meta; --dry-run must
# agree with the real restore.
echo -e "\n${BOLD}Test Case: Privileged Restore Refuses A Symlinked Payload Path${NC}"
setup_mock_env
sym_pay_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-02-06_00-00-01"
sym_pay_canary="$OUTSIDE_DIR/etc_canary"
mkdir -p "$sym_pay_session/1_raced/sub" "$sym_pay_canary/cron.d" "$sym_pay_canary/raced_dir"
printf 'root-canary-shadow\n' > "$sym_pay_canary/shadow"
printf 'root-canary-cron\n' > "$sym_pay_canary/cron.d/job"
printf 'root-canary-direct\n' > "$sym_pay_canary/direct_secret"
printf 'root-canary-raced\n' > "$sym_pay_canary/raced_dir/secret.txt"
printf 'staged-payload\n' > "$sym_pay_session/1_raced/sub/secret.txt"
ln -s -- "$sym_pay_canary" "$sym_pay_session/escape"
ln -s -- "$sym_pay_canary/cron.d" "$sym_pay_session/0_aged"
ln -s -- "$sym_pay_canary/direct_secret" "$sym_pay_session/0_direct"
sym_pay_uid=$(id -u)
sym_pay_gid=$(id -g)
cat > "$sym_pay_session/quarantine.meta" <<EOF
full|escape/shadow|$MOCK_HOME/out_shadow|true|$sym_pay_uid|$sym_pay_gid
aged|0_aged/.|$MOCK_HOME/out_cron|true|$sym_pay_uid|$sym_pay_gid
full|0_direct|$MOCK_HOME/out_direct|true|$sym_pay_uid|$sym_pay_gid
aged|escape/cron.d|$MOCK_HOME/out_escape_cron|true|$sym_pay_uid|$sym_pay_gid
aged|1_raced|$MOCK_HOME/out_raced|true|$sym_pay_uid|$sym_pay_gid
EOF
sym_pay_prev_sudo="$TEST_ENV_DIR/sym_pay_prev_sudo.log"
: > "$sym_pay_prev_sudo"
export MOCK_SUDO_LOG="$sym_pay_prev_sudo"
sym_pay_prev=$(PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --restore 2020-02-06_00-00-01 --dry-run --json </dev/null 2>/dev/null) || true
unset MOCK_SUDO_LOG
if ! python3 -c 'import json,sys; d=json.loads(sys.argv[1]); got=[(r["relative_path"], r["status"]) for r in d["records"]]; want=[("escape/shadow","conflict"),("0_aged/.","invalid_record"),("0_direct","conflict"),("escape/cron.d","conflict"),("1_raced","would_restore")]; assert got==want, got' "$sym_pay_prev" 2>/dev/null \
   || [[ -s "$sym_pay_prev_sudo" ]]; then
  echo -e "${RED}FAIL: --restore --dry-run did not report the expected conflict/invalid_record statuses for symlinked/dot payloads without sudo.${NC}"
  printf '%s\n' "$sym_pay_prev"
  cat "$sym_pay_prev_sudo" 2>/dev/null || true
  exit 1
fi
sym_pay_sudo_log="$TEST_ENV_DIR/sym_pay_sudo.log"
sym_pay_marker="$TEST_ENV_DIR/sym_pay_swapped"
sym_pay_ops_log="$MOCK_HOME/.cache/linux-cleaner/operations.log"
: > "$sym_pay_sudo_log"
rm -f "$sym_pay_marker" "$sym_pay_ops_log"
cat > "$TEST_ENV_DIR/sym_pay_hook.sh" <<'SYM_PAY_HOOK'
#!/usr/bin/env bash
if [[ "${1:-}" == "bash" && "$*" == *"/out_raced/sub"* && ! -e "$SYM_PAY_MARKER" ]]; then
  : > "$SYM_PAY_MARKER"
  mv -T -- "$SYM_PAY_RACED_SUB" "${SYM_PAY_RACED_SUB}.aside"
  ln -s -- "$SYM_PAY_RACED_CANARY" "$SYM_PAY_RACED_SUB"
fi
SYM_PAY_HOOK
chmod +x "$TEST_ENV_DIR/sym_pay_hook.sh"
export MOCK_SUDO_LOG="$sym_pay_sudo_log"
export MOCK_SUDO_BEFORE="$TEST_ENV_DIR/sym_pay_hook.sh"
export SYM_PAY_MARKER="$sym_pay_marker"
export SYM_PAY_RACED_SUB="$sym_pay_session/1_raced/sub"
export SYM_PAY_RACED_CANARY="$sym_pay_canary/raced_dir"
sym_pay_ok=true
run_test_case "Privileged Restore Refuses A Symlinked Payload Path" 1 "sym_pay_restore.log" \
  --restore 2020-02-06_00-00-01 --log || sym_pay_ok=false
unset MOCK_SUDO_LOG MOCK_SUDO_BEFORE SYM_PAY_MARKER SYM_PAY_RACED_SUB SYM_PAY_RACED_CANARY
if [[ "$sym_pay_ok" != true ]] \
   || [[ ! -e "$sym_pay_marker" ]] \
   || ! grep -qx 'root-canary-shadow' "$sym_pay_canary/shadow" \
   || ! grep -qx 'root-canary-cron' "$sym_pay_canary/cron.d/job" \
   || ! grep -qx 'root-canary-direct' "$sym_pay_canary/direct_secret" \
   || ! grep -qx 'root-canary-raced' "$sym_pay_canary/raced_dir/secret.txt" \
   || [[ -e "$MOCK_HOME/out_shadow" || -e "$MOCK_HOME/out_cron" || -e "$MOCK_HOME/out_direct" || -e "$MOCK_HOME/out_escape_cron" || -e "$MOCK_HOME/out_raced/sub/secret.txt" ]] \
   || grep -Eq '^(mv |python3 -IBS -c exec\("# payload-move-noreplace)' "$sym_pay_sudo_log" \
   || grep -Eq '^chown .*(out_shadow|out_cron|out_direct|out_escape_cron|secret\.txt|etc_canary)' "$sym_pay_sudo_log" \
   || [[ "$(grep -c '^[^#[:space:]]' "$sym_pay_session/quarantine.meta")" -ne 5 ]] \
   || ! grep -q "path='$MOCK_HOME/out_shadow' outcome=conflict" "$sym_pay_ops_log" \
   || ! grep -q "path='$MOCK_HOME/out_cron' outcome=failed" "$sym_pay_ops_log" \
   || ! grep -q "path='$MOCK_HOME/out_direct' outcome=conflict" "$sym_pay_ops_log" \
   || ! grep -q "path='$MOCK_HOME/out_escape_cron' outcome=conflict" "$sym_pay_ops_log" \
   || ! grep -q "path='$MOCK_HOME/out_raced' outcome=conflict" "$sym_pay_ops_log"; then
  echo -e "${RED}FAIL: privileged restore followed a symlinked payload/ancestor or modified canary files.${NC}"
  cat "$TEST_ENV_DIR/sym_pay_restore.log" "$sym_pay_sudo_log" "$sym_pay_ops_log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: privileged restore and preview refuse symlinked payload paths, '.' components, and mid-restore aged source swaps.${NC}"

# If a user-owned ancestor above a privileged restore destination is renamed aside
# and swapped for a symlink mid-restore, neither deferred directory chown nor the
# post-move full-record chown may follow the symlink into a canary tree.
echo -e "\n${BOLD}Test Case: Privileged Restore Chown Rechecks Ancestors${NC}"
setup_mock_env
# (a) Aged restore: fire the swap from MOCK_SUDO_BEFORE at the first chown call
# (the restored file's chown), before chown_created_dirs_deepest_first runs.
rc_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-02-06_00-00-02"
rc_canary="$OUTSIDE_DIR/etc_chown_canary"
rc_ancestor="$MOCK_HOME/swap_parent"
mkdir -p "$rc_session/0_AgedChown/sub" "$rc_canary/root/sub" "$rc_ancestor"
printf 'leaf-data\n' > "$rc_session/0_AgedChown/sub/leaf.txt"
printf 'root-only\n' > "$rc_canary/root/sub/sudoers_canary"
printf 'canary-leaf\n' > "$rc_canary/root/sub/leaf.txt"
rc_canary_leaf_owner=$(stat -c '%u:%g' "$rc_canary/root/sub/leaf.txt")
printf 'aged|0_AgedChown|%s/root|true|33|33\n' "$rc_ancestor" > "$rc_session/quarantine.meta"
rc_sudo_log="$TEST_ENV_DIR/rc_aged_sudo.log"
rc_mv_seen="$TEST_ENV_DIR/rc_aged_mv_seen"
rc_marker="$TEST_ENV_DIR/rc_aged_swapped"
: > "$rc_sudo_log"
rm -f "$rc_mv_seen" "$rc_marker"
cat > "$TEST_ENV_DIR/rc_aged_hook.sh" <<'RC_AGED_HOOK'
#!/usr/bin/env bash
if [[ "${1:-}" == "mv" || ( "${1:-}" == "python3" && "$*" == *"# payload-move-noreplace"* ) ]]; then
  : > "$RC_MV_SEEN"
elif [[ -e "$RC_MV_SEEN" && ! -e "$RC_MARKER" ]] && [[ "${1:-}" == "chown" || ( "${1:-}" == "bash" && "$*" == *"chown -h"* ) ]]; then
  : > "$RC_MARKER"
  mv -T -- "$RC_ANCESTOR" "${RC_ANCESTOR}.aside"
  ln -s -- "$RC_CANARY" "$RC_ANCESTOR"
fi
RC_AGED_HOOK
chmod +x "$TEST_ENV_DIR/rc_aged_hook.sh"
cat > "$TEST_ENV_DIR/bin/chown" <<'RC_AGED_CHOWN'
#!/usr/bin/env bash
if [[ -n "${MOCK_SUDO_LOG:-}" ]]; then
  printf 'chown %s\n' "$*" >> "$MOCK_SUDO_LOG"
fi
exec /usr/bin/chown "$@"
RC_AGED_CHOWN
chmod +x "$TEST_ENV_DIR/bin/chown"
export MOCK_SUDO_LOG="$rc_sudo_log"
export MOCK_SUDO_BEFORE="$TEST_ENV_DIR/rc_aged_hook.sh"
export RC_MV_SEEN="$rc_mv_seen"
export RC_MARKER="$rc_marker"
export RC_ANCESTOR="$rc_ancestor"
export RC_CANARY="$rc_canary"
rc_aged_ok=true
run_test_case "Privileged Restore Chown Rechecks Ancestors (Aged)" 0 "rc_aged_restore.log" \
  --restore 2020-02-06_00-00-02 || rc_aged_ok=false
unset MOCK_SUDO_LOG MOCK_SUDO_BEFORE RC_MV_SEEN RC_MARKER RC_ANCESTOR RC_CANARY
if [[ "$rc_aged_ok" != true ]] \
   || [[ ! -e "$rc_marker" ]] \
   || [[ ! -L "$rc_ancestor" ]] \
   || ! grep -qx 'root-only' "$rc_canary/root/sub/sudoers_canary" \
   || ! grep -qx 'canary-leaf' "$rc_canary/root/sub/leaf.txt" \
   || [[ "$(stat -c '%u:%g' "$rc_canary/root/sub/leaf.txt")" != "$rc_canary_leaf_owner" ]] \
   || ! grep -qx 'leaf-data' "${rc_ancestor}.aside/root/sub/leaf.txt" \
   || grep -qxF -- "chown -h 33:33 -- $rc_ancestor/root/sub/leaf.txt" "$rc_sudo_log" \
   || grep -qxF -- "chown -h 33:33 -- $rc_ancestor/root/sub" "$rc_sudo_log" \
   || grep -qxF -- "chown -h 33:33 -- $rc_ancestor/root" "$rc_sudo_log" \
   || grep -q '^chown ' "$rc_sudo_log"; then
  echo -e "${RED}FAIL: privileged aged restore chown followed a symlinked ancestor into the canary tree.${NC}"
  cat "$TEST_ENV_DIR/rc_aged_restore.log" "$rc_sudo_log" 2>/dev/null || true
  exit 1
fi
# (b) Full record: swap the user-owned ancestor right after mv so the post-move
# ownership check must see the symlinked ancestor. Keep logging each chown
# so the assertion covers commands invoked by find as well.
rc_full_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-02-06_00-00-03"
rc_full_canary="$OUTSIDE_DIR/etc_full_chown_canary"
rc_full_ancestor="$MOCK_HOME/swap_full_parent"
mkdir -p "$rc_full_session/0_FullChown" "$rc_full_canary/target" "$rc_full_ancestor"
printf 'full-payload\n' > "$rc_full_session/0_FullChown/item.txt"
printf 'root-full-only\n' > "$rc_full_canary/target/secret.txt"
printf 'full|0_FullChown|%s/target|true|33|33\n' "$rc_full_ancestor" > "$rc_full_session/quarantine.meta"
rc_full_sudo_log="$TEST_ENV_DIR/rc_full_sudo.log"
rc_full_mv_seen="$TEST_ENV_DIR/rc_full_mv_seen"
rc_full_swapped="$TEST_ENV_DIR/rc_full_swapped"
: > "$rc_full_sudo_log"
rm -f "$rc_full_mv_seen" "$rc_full_swapped"
cat > "$TEST_ENV_DIR/rc_full_hook.sh" <<'RC_FULL_HOOK'
#!/usr/bin/env bash
if [[ "${1:-}" == "mv" || ( "${1:-}" == "python3" && "$*" == *"# payload-move-noreplace"* ) ]]; then
  : > "$RC_FULL_MV_SEEN"
elif [[ -e "$RC_FULL_MV_SEEN" && ! -e "$RC_FULL_SWAPPED" ]] && [[ "${1:-}" == "test" || "${1:-}" == "bash" || "${1:-}" == "chown" ]]; then
  : > "$RC_FULL_SWAPPED"
  mv -T -- "$RC_FULL_ANCESTOR" "${RC_FULL_ANCESTOR}.aside"
  ln -s -- "$RC_FULL_CANARY" "$RC_FULL_ANCESTOR"
fi
RC_FULL_HOOK
chmod +x "$TEST_ENV_DIR/rc_full_hook.sh"
export MOCK_SUDO_LOG="$rc_full_sudo_log"
export MOCK_SUDO_BEFORE="$TEST_ENV_DIR/rc_full_hook.sh"
export RC_FULL_MV_SEEN="$rc_full_mv_seen"
export RC_FULL_SWAPPED="$rc_full_swapped"
export RC_FULL_ANCESTOR="$rc_full_ancestor"
export RC_FULL_CANARY="$rc_full_canary"
rc_full_ok=true
run_test_case "Privileged Restore Chown Rechecks Ancestors (Full)" 0 "rc_full_restore.log" \
  --restore 2020-02-06_00-00-03 || rc_full_ok=false
unset MOCK_SUDO_LOG MOCK_SUDO_BEFORE RC_FULL_MV_SEEN RC_FULL_SWAPPED RC_FULL_ANCESTOR RC_FULL_CANARY
rm -f "$TEST_ENV_DIR/bin/chown"
if [[ "$rc_full_ok" != true ]] \
   || [[ ! -e "$rc_full_swapped" ]] \
   || [[ ! -L "$rc_full_ancestor" ]] \
   || ! grep -qx 'root-full-only' "$rc_full_canary/target/secret.txt" \
   || ! grep -qx 'full-payload' "${rc_full_ancestor}.aside/target/item.txt" \
   || grep -q '^chown ' "$rc_full_sudo_log"; then
  echo -e "${RED}FAIL: full-record post-move chown followed a symlinked ancestor into the canary tree.${NC}"
  cat "$TEST_ENV_DIR/rc_full_restore.log" "$rc_full_sudo_log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: privileged restore chown rechecks ancestors before deferred directory chown and full-record chown.${NC}"

# Deferred directory chown for a privileged aged restore must batch all created
# directories into one root call (deepest first) instead of 4 sudo calls per dir.
echo -e "\n${BOLD}Test Case: Privileged Restore Chown Batch Stays Within Budget${NC}"
setup_mock_env
cb_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-02-06_00-00-04"
cb_dest="$OUTSIDE_DIR/cb_dest"
mkdir -p "$cb_dest"
for cb_i in $(seq -w 1 20); do
  mkdir -p "$cb_session/0_Batch/d${cb_i}/sub"
  printf 'payload-%s\n' "$cb_i" > "$cb_session/0_Batch/d${cb_i}/sub/f.txt"
done
printf 'aged|0_Batch|%s|true|33|33\n' "$cb_dest" > "$cb_session/quarantine.meta"
cb_sudo_log="$TEST_ENV_DIR/cb_sudo.log"
cb_chown_log="$TEST_ENV_DIR/cb_chown.log"
: > "$cb_sudo_log"
: > "$cb_chown_log"
cat > "$TEST_ENV_DIR/bin/chown" <<'CB_CHOWN'
#!/usr/bin/env bash
if [[ -n "${CB_CHOWN_LOG:-}" ]]; then
  printf 'chown %s\n' "$*" >> "$CB_CHOWN_LOG"
fi
exec /usr/bin/chown "$@"
CB_CHOWN
chmod +x "$TEST_ENV_DIR/bin/chown"
export MOCK_SUDO_LOG="$cb_sudo_log"
export CB_CHOWN_LOG="$cb_chown_log"
cb_ok=true
run_test_case "Privileged Restore Chown Batch Stays Within Budget" 0 "cb_restore.log" \
  --restore 2020-02-06_00-00-04 || cb_ok=false
unset MOCK_SUDO_LOG CB_CHOWN_LOG
rm -f "$TEST_ENV_DIR/bin/chown"
# Count sudo invocations (non-indented command lines; multiline bash -c bodies from
# record-level restore_ancestor_conflict are indented continuation lines).
cb_sudo_calls=$(grep -c '^[^[:space:]]' "$cb_sudo_log" || true)
cb_sudo_budget=$((20 * 3 + 20))
cb_restored_files=0
for cb_i in $(seq -w 1 20); do
  if grep -qx "payload-${cb_i}" "$cb_dest/d${cb_i}/sub/f.txt" 2>/dev/null; then
    cb_restored_files=$((cb_restored_files + 1))
  fi
done
if [[ "$cb_ok" != true ]] \
   || [[ "$cb_restored_files" -ne 20 ]] \
   || [[ -e "$cb_session" ]] \
   || [[ "$cb_sudo_calls" -gt "$cb_sudo_budget" ]] \
   || ! python3 - "$cb_chown_log" "$cb_dest" <<'CB_ORDER_PY'; then
import sys
log, dest = sys.argv[1], sys.argv[2]
lines = open(log, encoding="utf-8").read().splitlines()
for i in range(1, 21):
    tag = f"d{i:02d}"
    parent = f"chown -h 33:33 -- {dest}/{tag}"
    child = f"chown -h 33:33 -- {dest}/{tag}/sub"
    assert child in lines and parent in lines, (tag, len(lines))
    assert lines.index(child) < lines.index(parent), (tag, lines.index(child), lines.index(parent))
CB_ORDER_PY
  echo -e "${RED}FAIL: privileged aged restore chown batch used $cb_sudo_calls sudo calls (budget $cb_sudo_budget), restored $cb_restored_files/20 files, or misordered dir chowns.${NC}"
  cat "$TEST_ENV_DIR/cb_restore.log" "$cb_sudo_log" "$cb_chown_log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: privileged aged restore batches 40 created directory chowns deepest-first within budget ($cb_sudo_calls sudo calls for 20 files).${NC}"

# If a user-owned ancestor of a privileged restore destination is swapped for a
# symlink mid-restore, neither aged per-file mkdir/conflict-backup/mv nor full
# parent mkdir may follow the symlink into a canary root tree.
echo -e "\n${BOLD}Test Case: Privileged Aged Restore Rechecks Destination Before Mkdir And Backup${NC}"
setup_mock_env
ra_uid=$(id -u)
ra_gid=$(id -g)
# (a) Aged record with --backup-conflicts: swap the ancestor right after record-level
# room checks pass and before the first per-file mkdir/backup/move runs.
ra_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-02-06_00-00-10"
ra_canary="$OUTSIDE_DIR/fake_root_a"
ra_parent="$MOCK_HOME/swap_a_parent"
mkdir -p "$ra_session/0_a/2_new/sub" "$ra_canary/etc" "$ra_parent/etc"
printf 'staged-passwd\n' > "$ra_session/0_a/passwd"
printf 'staged-nested\n' > "$ra_session/0_a/2_new/sub/x"
printf 'staged-leaf\n' > "$ra_session/0_a/1_leaf"
printf 'orig-passwd\n' > "$ra_parent/etc/passwd"
printf 'root-passwd-canary\n' > "$ra_canary/etc/passwd"
printf 'aged|0_a|%s/etc|true|%s|%s\n' "$ra_parent" "$ra_uid" "$ra_gid" > "$ra_session/quarantine.meta"
ra_sudo_log="$TEST_ENV_DIR/ra_aged_sudo.log"
ra_stat_seen="$TEST_ENV_DIR/ra_aged_stat_seen"
ra_swapped="$TEST_ENV_DIR/ra_aged_swapped"
: > "$ra_sudo_log"
rm -f "$ra_stat_seen" "$ra_swapped"
cat > "$TEST_ENV_DIR/ra_aged_hook.sh" <<'RA_AGED_HOOK'
#!/usr/bin/env bash
if [[ "${1:-}" == "stat" && "$*" == *"/swap_a_parent/etc"* ]]; then
  : > "$RA_STAT_SEEN"
elif [[ -e "$RA_STAT_SEEN" && ! -e "$RA_SWAPPED" ]] && [[ "${1:-}" == "bash" || "${1:-}" == "test" ]]; then
  : > "$RA_SWAPPED"
  mv -T -- "$RA_PARENT" "${RA_PARENT}.aside"
  ln -s -- "$RA_CANARY" "$RA_PARENT"
fi
RA_AGED_HOOK
chmod +x "$TEST_ENV_DIR/ra_aged_hook.sh"
export MOCK_SUDO_LOG="$ra_sudo_log"
export MOCK_SUDO_BEFORE="$TEST_ENV_DIR/ra_aged_hook.sh"
export RA_STAT_SEEN="$ra_stat_seen"
export RA_SWAPPED="$ra_swapped"
export RA_PARENT="$ra_parent"
export RA_CANARY="$ra_canary"
ra_aged_ok=true
run_test_case "Privileged Aged Restore Rechecks Destination Before Mkdir And Backup (Aged)" 1 "ra_aged_restore.log" \
  --restore 2020-02-06_00-00-10 --backup-conflicts || ra_aged_ok=false
unset MOCK_SUDO_LOG MOCK_SUDO_BEFORE RA_STAT_SEEN RA_SWAPPED RA_PARENT RA_CANARY
if [[ "$ra_aged_ok" != true ]] \
   || [[ ! -e "$ra_swapped" ]] \
   || [[ ! -L "$ra_parent" ]] \
   || ! grep -qx 'root-passwd-canary' "$ra_canary/etc/passwd" \
   || [[ -n "$(find "$ra_canary/etc" -maxdepth 1 -name 'passwd.pre-restore-*')" ]] \
   || [[ -e "$ra_canary/etc/2_new" ]] \
   || [[ -e "$ra_canary/etc/1_leaf" ]] \
   || ! grep -qx 'staged-passwd' "$ra_session/0_a/passwd" \
   || ! grep -qx 'staged-nested' "$ra_session/0_a/2_new/sub/x" \
   || ! grep -qx 'staged-leaf' "$ra_session/0_a/1_leaf" \
   || ! grep -q '^aged|0_a|' "$ra_session/quarantine.meta" \
   || grep -qE '^(mv |python3 -IBS -c exec\("# payload-move-noreplace)' "$ra_sudo_log"; then
  echo -e "${RED}FAIL: privileged aged restore created dirs or backed up/moved files through a swapped symlinked ancestor.${NC}"
  cat "$TEST_ENV_DIR/ra_aged_restore.log" "$ra_sudo_log" 2>/dev/null || true
  exit 1
fi
# (b) Full record: swap the ancestor right before parent directory creation so
# component-by-component mkdir refuses instead of creating dirs in the canary root.
ra_full_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-02-06_00-00-15"
ra_full_canary="$OUTSIDE_DIR/fake_root_a_full"
ra_full_parent="$MOCK_HOME/swap_a_full_parent"
mkdir -p "$ra_full_session/0_Full" "$ra_full_canary" "$ra_full_parent"
printf 'full-item\n' > "$ra_full_session/0_Full/item.txt"
printf 'full|0_Full|%s/deep/new_parent/target|true|%s|%s\n' "$ra_full_parent" "$ra_uid" "$ra_gid" > "$ra_full_session/quarantine.meta"
ra_full_sudo_log="$TEST_ENV_DIR/ra_full_sudo.log"
ra_full_probe_seen="$TEST_ENV_DIR/ra_full_probe_seen"
ra_full_swapped="$TEST_ENV_DIR/ra_full_swapped"
: > "$ra_full_sudo_log"
rm -f "$ra_full_probe_seen" "$ra_full_swapped"
cat > "$TEST_ENV_DIR/ra_full_hook.sh" <<'RA_FULL_HOOK'
#!/usr/bin/env bash
if [[ "${1:-}" == "test" && "${2:-}" == "-L" && "${3:-}" == *"/deep/new_parent/target" ]]; then
  : > "$RA_FULL_PROBE_SEEN"
elif [[ -e "$RA_FULL_PROBE_SEEN" && ! -e "$RA_FULL_SWAPPED" && "${1:-}" == "bash" ]]; then
  : > "$RA_FULL_SWAPPED"
  mv -T -- "$RA_FULL_PARENT" "${RA_FULL_PARENT}.aside"
  ln -s -- "$RA_FULL_CANARY" "$RA_FULL_PARENT"
fi
RA_FULL_HOOK
chmod +x "$TEST_ENV_DIR/ra_full_hook.sh"
export MOCK_SUDO_LOG="$ra_full_sudo_log"
export MOCK_SUDO_BEFORE="$TEST_ENV_DIR/ra_full_hook.sh"
export RA_FULL_PROBE_SEEN="$ra_full_probe_seen"
export RA_FULL_SWAPPED="$ra_full_swapped"
export RA_FULL_PARENT="$ra_full_parent"
export RA_FULL_CANARY="$ra_full_canary"
ra_full_ok=true
run_test_case "Privileged Aged Restore Rechecks Destination Before Mkdir And Backup (Full Parent Mkdir)" 1 "ra_full_restore.log" \
  --restore 2020-02-06_00-00-15 || ra_full_ok=false
unset MOCK_SUDO_LOG MOCK_SUDO_BEFORE RA_FULL_PROBE_SEEN RA_FULL_SWAPPED RA_FULL_PARENT RA_FULL_CANARY
if [[ "$ra_full_ok" != true ]] \
   || [[ ! -e "$ra_full_swapped" ]] \
   || [[ ! -L "$ra_full_parent" ]] \
   || [[ -e "$ra_full_canary/deep" ]] \
   || ! grep -qx 'full-item' "$ra_full_session/0_Full/item.txt" \
   || ! grep -q '^full|0_Full|' "$ra_full_session/quarantine.meta" \
   || grep -qE '^(mv |python3 -IBS -c exec\("# payload-move-noreplace)' "$ra_full_sudo_log"; then
  echo -e "${RED}FAIL: privileged full restore parent mkdir followed a swapped symlinked ancestor into the canary tree.${NC}"
  cat "$TEST_ENV_DIR/ra_full_restore.log" "$ra_full_sudo_log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: privileged aged and full restore recheck destination ancestors before mkdir, conflict backup, and move.${NC}"

# Failed-restore cleanup and rollback must verify destination ancestors and
# non-symlink status as root before pruning empty dirs, removing partial copies,
# or rolling back pre-restore backups.
echo -e "\n${BOLD}Test Case: Privileged Restore Cleanup Refuses A Swapped Destination${NC}"
setup_mock_env
rb_uid=$(id -u)
rb_gid=$(id -g)
# (a) Aged root that started as a regular file (aged_root_backup set): swapping an
# ancestor before the file loop fails the file and must not run find -empty -delete
# or rmdir through the symlink into the canary tree.
rb_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-02-06_00-00-11"
rb_canary="$OUTSIDE_DIR/etc_b_canary"
rb_parent="$MOCK_HOME/swap_b_parent"
rb_root="$rb_parent/etc"
mkdir -p "$rb_session/0_a" "$rb_canary/etc/empty_sub" "$rb_parent"
printf 'staged-item\n' > "$rb_session/0_a/item.txt"
printf 'orig-root-file\n' > "$rb_root"
printf 'aged|0_a|%s|true|%s|%s\n' "$rb_root" "$rb_uid" "$rb_gid" > "$rb_session/quarantine.meta"
rb_sudo_log="$TEST_ENV_DIR/rb_aged_sudo.log"
rb_stat_seen="$TEST_ENV_DIR/rb_aged_stat_seen"
rb_swapped="$TEST_ENV_DIR/rb_aged_swapped"
: > "$rb_sudo_log"
rm -f "$rb_stat_seen" "$rb_swapped"
cat > "$TEST_ENV_DIR/rb_aged_hook.sh" <<'RB_AGED_HOOK'
#!/usr/bin/env bash
if [[ "${1:-}" == "stat" && "$*" == *"/swap_b_parent/etc"* ]]; then
  : > "$RB_STAT_SEEN"
elif [[ -e "$RB_STAT_SEEN" && ! -e "$RB_SWAPPED" ]] && [[ "${1:-}" == "bash" || "${1:-}" == "test" ]]; then
  : > "$RB_SWAPPED"
  mv -T -- "$RB_PARENT" "${RB_PARENT}.aside"
  ln -s -- "$RB_CANARY" "$RB_PARENT"
fi
RB_AGED_HOOK
chmod +x "$TEST_ENV_DIR/rb_aged_hook.sh"
export MOCK_SUDO_LOG="$rb_sudo_log"
export MOCK_SUDO_BEFORE="$TEST_ENV_DIR/rb_aged_hook.sh"
export RB_STAT_SEEN="$rb_stat_seen"
export RB_SWAPPED="$rb_swapped"
export RB_PARENT="$rb_parent"
export RB_CANARY="$rb_canary"
rb_aged_ok=true
run_test_case "Privileged Restore Cleanup Refuses A Swapped Destination (Aged Root Rollback)" 1 "rb_aged_restore.log" \
  --restore 2020-02-06_00-00-11 --backup-conflicts || rb_aged_ok=false
unset MOCK_SUDO_LOG MOCK_SUDO_BEFORE RB_STAT_SEEN RB_SWAPPED RB_PARENT RB_CANARY
if [[ "$rb_aged_ok" != true ]] \
   || [[ ! -e "$rb_swapped" ]] \
   || [[ ! -d "$rb_canary/etc/empty_sub" ]] \
   || [[ ! -d "$rb_canary/etc" ]] \
   || ! grep -qx 'orig-root-file' "${rb_parent}.aside/etc.pre-restore-2020-02-06_00-00-11" \
   || ! grep -qx 'staged-item' "$rb_session/0_a/item.txt" \
   || grep -q '^find ' "$rb_sudo_log" \
   || grep -q '^rmdir ' "$rb_sudo_log" \
   || ! grep -qF 'Warning: skipping rollback' "$TEST_ENV_DIR/rb_aged_restore.log"; then
  echo -e "${RED}FAIL: aged_root_backup cleanup/rollback followed a swapped symlinked ancestor into the canary tree.${NC}"
  cat "$TEST_ENV_DIR/rb_aged_restore.log" "$rb_sudo_log" 2>/dev/null || true
  exit 1
fi
# (b) Full restore failed mv: partial-copy rm -rf and full_backup rollback must refuse
# a swapped ancestor and keep the canary directory and backup intact.
rb_full_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-02-06_00-00-12"
rb_full_canary="$OUTSIDE_DIR/etc_bf_canary"
rb_full_parent="$MOCK_HOME/swap_bf_parent"
rb_full_target="$rb_full_parent/target"
mkdir -p "$rb_full_session/0_Full" "$rb_full_canary/target" "$rb_full_target"
printf 'staged-full\n' > "$rb_full_session/0_Full/canary.txt"
printf 'orig-live\n' > "$rb_full_target/live.txt"
printf 'must-not-delete\n' > "$rb_full_canary/target/canary.txt"
printf 'canary-bak\n' > "$rb_full_canary/target.pre-restore-2020-02-06_00-00-12"
printf 'full|0_Full|%s|true|%s|%s\n' "$rb_full_target" "$rb_uid" "$rb_gid" > "$rb_full_session/quarantine.meta"
cat > "$TEST_ENV_DIR/bin/python3" <<'RB_FULL_PY'
#!/usr/bin/env bash
src="${@: -2:1}" dest="${!#}"
if [[ "$*" == *"# payload-move-noreplace"* && "$src" == */0_Full ]]; then
  mkdir -p -- "$dest"
  printf 'partial' > "$dest/canary.txt"
  /usr/bin/mv -T -- "$RB_FULL_PARENT" "${RB_FULL_PARENT}.aside"
  ln -s -- "$RB_FULL_CANARY" "$RB_FULL_PARENT"
  exit 3
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
RB_FULL_PY
chmod +x "$TEST_ENV_DIR/bin/python3"
rb_full_sudo_log="$TEST_ENV_DIR/rb_full_sudo.log"
: > "$rb_full_sudo_log"
export MOCK_SUDO_LOG="$rb_full_sudo_log"
export RB_FULL_PARENT="$rb_full_parent"
export RB_FULL_CANARY="$rb_full_canary"
rb_full_ok=true
run_test_case "Privileged Restore Cleanup Refuses A Swapped Destination (Full Partial And Rollback)" 1 "rb_full_restore.log" \
  --restore 2020-02-06_00-00-12 --backup-conflicts || rb_full_ok=false
unset MOCK_SUDO_LOG RB_FULL_PARENT RB_FULL_CANARY
rm -f "$TEST_ENV_DIR/bin/python3"
if [[ "$rb_full_ok" != true ]] \
   || ! grep -qx 'must-not-delete' "$rb_full_canary/target/canary.txt" \
   || ! grep -qx 'canary-bak' "$rb_full_canary/target.pre-restore-2020-02-06_00-00-12" \
   || ! grep -qx 'orig-live' "${rb_full_parent}.aside/target.pre-restore-2020-02-06_00-00-12/live.txt" \
   || grep -q '^rm -rf ' "$rb_full_sudo_log" \
   || ! grep -qF 'Warning: skipping cleanup of partial restore copy' "$TEST_ENV_DIR/rb_full_restore.log"; then
  echo -e "${RED}FAIL: full partial-copy cleanup or backup rollback acted through a swapped symlinked ancestor.${NC}"
  cat "$TEST_ENV_DIR/rb_full_restore.log" "$rb_full_sudo_log" 2>/dev/null || true
  exit 1
fi
# (c) Aged leaf failed mv: leaf rm -f and _rollback_aged_backups must refuse a
# swapped ancestor and keep the canary leaf file intact.
rb_leaf_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-02-06_00-00-13"
rb_leaf_canary="$OUTSIDE_DIR/etc_bl_canary"
rb_leaf_parent="$MOCK_HOME/swap_bl_parent"
rb_leaf_root="$rb_leaf_parent/root"
mkdir -p "$rb_leaf_session/0_Leaf" "$rb_leaf_canary/root" "$rb_leaf_root"
printf 'staged-leaf\n' > "$rb_leaf_session/0_Leaf/leaf.txt"
printf 'orig-leaf\n' > "$rb_leaf_root/leaf.txt"
printf 'canary-leaf\n' > "$rb_leaf_canary/root/leaf.txt"
printf 'aged|0_Leaf|%s|true|%s|%s\n' "$rb_leaf_root" "$rb_uid" "$rb_gid" > "$rb_leaf_session/quarantine.meta"
cat > "$TEST_ENV_DIR/bin/python3" <<'RB_LEAF_PY'
#!/usr/bin/env bash
src="${@: -2:1}" dest="${!#}"
if [[ "$*" == *"# payload-move-noreplace"* && "$src" == */0_Leaf/leaf.txt ]]; then
  printf 'partial' > "$dest"
  /usr/bin/mv -T -- "$RB_LEAF_PARENT" "${RB_LEAF_PARENT}.aside"
  ln -s -- "$RB_LEAF_CANARY" "$RB_LEAF_PARENT"
  exit 3
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
RB_LEAF_PY
chmod +x "$TEST_ENV_DIR/bin/python3"
rb_leaf_sudo_log="$TEST_ENV_DIR/rb_leaf_sudo.log"
: > "$rb_leaf_sudo_log"
export MOCK_SUDO_LOG="$rb_leaf_sudo_log"
export RB_LEAF_PARENT="$rb_leaf_parent"
export RB_LEAF_CANARY="$rb_leaf_canary"
rb_leaf_ok=true
run_test_case "Privileged Restore Cleanup Refuses A Swapped Destination (Aged Leaf Rm And Rollback)" 1 "rb_leaf_restore.log" \
  --restore 2020-02-06_00-00-13 --backup-conflicts || rb_leaf_ok=false
unset MOCK_SUDO_LOG RB_LEAF_PARENT RB_LEAF_CANARY
rm -f "$TEST_ENV_DIR/bin/python3"
if [[ "$rb_leaf_ok" != true ]] \
   || ! grep -qx 'canary-leaf' "$rb_leaf_canary/root/leaf.txt" \
   || ! grep -qx 'orig-leaf' "${rb_leaf_parent}.aside/root/leaf.txt.pre-restore-2020-02-06_00-00-13" \
   || grep -q '^rm -f ' "$rb_leaf_sudo_log" \
   || ! grep -qF 'Warning: skipping cleanup of partial restore copy' "$TEST_ENV_DIR/rb_leaf_restore.log" \
   || ! grep -qF 'Warning: skipping rollback' "$TEST_ENV_DIR/rb_leaf_restore.log"; then
  echo -e "${RED}FAIL: aged leaf partial-copy rm -f or _rollback_aged_backups acted through a swapped symlinked ancestor.${NC}"
  cat "$TEST_ENV_DIR/rb_leaf_restore.log" "$rb_leaf_sudo_log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: privileged restore cleanup and rollback refuse swapped symlinked ancestors and keep canary data intact.${NC}"

# Steady-state cost budget: an aged privileged restore of 20 files at depth 1
# (under one subdirectory) must take at most 3 sudo calls per file (1 prep/check/
# mkdir + 1 mv -nT + 1 post-move ancestor check/chown) plus a constant 20 for auth,
# record-level probes, room check, and deferred chown of the created subdir (<= 80).
echo -e "\n${BOLD}Test Case: Privileged Aged Restore Sudo Call Budget${NC}"
setup_mock_env
cost_uid=$(id -u)
cost_gid=$(id -g)
cost_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-02-06_00-00-14"
cost_dest="$OUTSIDE_DIR/aged_cost_dest"
mkdir -p "$cost_session/0_Cost/sub" "$cost_dest"
for cost_i in $(seq -w 1 20); do
  printf 'payload-%s\n' "$cost_i" > "$cost_session/0_Cost/sub/file_${cost_i}.txt"
done
printf 'aged|0_Cost|%s|true|%s|%s\n' "$cost_dest" "$cost_uid" "$cost_gid" > "$cost_session/quarantine.meta"
cost_sudo_log="$TEST_ENV_DIR/aged_cost_sudo.log"
: > "$cost_sudo_log"
export MOCK_SUDO_LOG="$cost_sudo_log"
cost_ok=true
run_test_case "Privileged Aged Restore Sudo Call Budget" 0 "aged_cost_restore.log" \
  --restore 2020-02-06_00-00-14 || cost_ok=false
unset MOCK_SUDO_LOG
# Count sudo invocations (non-indented command lines; multiline bash -c bodies from
# record-level restore_ancestor_conflict are indented continuation lines).
cost_sudo_calls=$(grep -c '^[^[:space:]]' "$cost_sudo_log" || true)
cost_mv_calls=$(grep -c '^python3 -IBS -c exec("# payload-move-noreplace' "$cost_sudo_log" || true)
# Budget: at most 3 sudo calls per file (60) + constant 20 for auth/record checks/deferred chown = 80.
cost_limit=$((3 * 20 + 20))
cost_files_ok=true
for cost_i in $(seq -w 1 20); do
  if ! grep -qx "payload-${cost_i}" "$cost_dest/sub/file_${cost_i}.txt"; then
    cost_files_ok=false
    break
  fi
done
if [[ "$cost_ok" != true ]] \
   || [[ "$cost_files_ok" != true ]] \
   || [[ -e "$cost_session" ]] \
   || [[ "$cost_mv_calls" -ne 20 ]] \
   || [[ "$cost_sudo_calls" -gt "$cost_limit" ]]; then
  echo -e "${RED}FAIL: aged privileged restore of 20 depth-1 files took ${cost_sudo_calls} sudo calls (budget <= ${cost_limit}, mv -nT calls=${cost_mv_calls}).${NC}"
  cat "$TEST_ENV_DIR/aged_cost_restore.log" "$cost_sudo_log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: aged privileged restore of 20 depth-1 files completed in ${cost_sudo_calls} sudo calls (budget <= ${cost_limit}).${NC}"

# A restore preview agrees with the real restore on an aged-restored checkpoint whose
# staging still holds a file: the real restore fails it, so the preview is a conflict.
setup_mock_env
aged_prev_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-02-06_00-00-00"
mkdir -p "$aged_prev_session/0_Stuck" "$MOCK_HOME/.cache/aged_prev_dest"
printf 'left\n' > "$aged_prev_session/0_Stuck/left.txt"
printf 'aged-restored|0_Stuck|%s/.cache/aged_prev_dest|false|%s|%s\n' "$MOCK_HOME" "$(id -u)" "$(id -g)" > "$aged_prev_session/quarantine.meta"
aged_prev_json=$(PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --restore 2020-02-06_00-00-00 --dry-run --json </dev/null 2>/dev/null) || true
if ! python3 -c 'import json,sys; d=json.loads(sys.argv[1]); assert [r["status"] for r in d["records"]] == ["conflict"], d' "$aged_prev_json" 2>/dev/null; then
  echo -e "${RED}FAIL: the restore preview reported an unretirable aged-restored checkpoint as already restored.${NC}"
  printf '%s\n' "$aged_prev_json"
  exit 1
fi
echo -e "${GREEN}PASS: the restore preview reports an unretirable aged-restored checkpoint as a conflict.${NC}"

# A full record whose original path ends in "/" must still see the existing file
# there: "file/" fails existence tests, and the failed-move cleanup then removed it.
setup_mock_env
slash_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-03-01_00-00-00"
mkdir -p "$slash_session/0_x"
printf 'payload\n' > "$slash_session/0_x/p"
printf 'precious\n' > "$MOCK_HOME/slash_notes.txt"
printf 'full|0_x|%s/slash_notes.txt/|false|%s|%s\n' "$MOCK_HOME" "$(id -u)" "$(id -g)" > "$slash_session/quarantine.meta"
slash_out=$(PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --restore 2020-03-01_00-00-00 </dev/null 2>&1) || true
if ! grep -qx 'precious' "$MOCK_HOME/slash_notes.txt" 2>/dev/null \
   || ! grep -q 'already exists. Conflict detected' <<< "$slash_out" \
   || [[ ! -f "$slash_session/0_x/p" ]]; then
  echo -e "${RED}FAIL: a trailing slash on a full record's original path removed the existing file or lost the payload.${NC}"
  printf '%s\n' "$slash_out"
  exit 1
fi
echo -e "${GREEN}PASS: a full record with a trailing slash refuses an existing file as a conflict.${NC}"

# The root ancestor probe fails closed: a probe that cannot run (no process slot,
# interrupted) must refuse the privileged step, not read as "no conflict".
echo -e "\n${BOLD}Test Case: Ancestor Probe Failure Fails Closed${NC}"
setup_mock_env
pf_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-04-01_00-00-00"
pf_dest="$OUTSIDE_DIR/probe_fail_full"
mkdir -p "$pf_session/0_P" "$TEST_ENV_DIR/probefail_bin"
printf 'payload\n' > "$pf_session/0_P/f"
printf 'full|0_P|%s|true|%s|%s\n' "$pf_dest" "$(id -u)" "$(id -g)" > "$pf_session/quarantine.meta"
cat > "$TEST_ENV_DIR/probefail_bin/sudo" <<'PROBEFAIL_SUDO'
#!/usr/bin/env bash
# Fail only restore_ancestor_conflict's root walk; every other call goes through.
if [[ "${1:-}" == bash && "${3:-}" == *'printf "%s" "$cur"'* ]]; then
  exit 126
fi
exec "$TEST_ENV_DIR/bin/sudo" "$@"
PROBEFAIL_SUDO
chmod +x "$TEST_ENV_DIR/probefail_bin/sudo"
pf_out=$(PATH="$TEST_ENV_DIR/probefail_bin:$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --restore 2020-04-01_00-00-00 </dev/null 2>&1) || true
if [[ -e "$pf_dest" ]] || [[ ! -f "$pf_session/0_P/f" ]] \
   || ! grep -q 'Conflict detected' <<< "$pf_out"; then
  echo -e "${RED}FAIL: a failed root ancestor probe let a privileged restore proceed.${NC}"
  printf '%s\n' "$pf_out"
  exit 1
fi
echo -e "${GREEN}PASS: a failed root ancestor probe refuses the privileged restore and keeps the payload.${NC}"

# Restore creates private directories even when sudo resets its command's umask.
for restore_route in Direct Sudo; do
  setup_mock_env
  private_target="$MOCK_HOME/private restore"
  mkdir -p "$private_target/private/deeper"
  chmod 755 "$TEST_ENV_DIR" "$MOCK_HOME" "$private_target"
  chmod 700 "$private_target/private" "$private_target/private/deeper"
  printf 'private payload\n' > "$private_target/private/deeper/secret"
  chmod 644 "$private_target/private/deeper/secret"
  touch -d '10 days ago' "$private_target/private/deeper/secret"
  cat > "$TEST_ENV_DIR/private_restore.conf" <<'PRIVATE_RESTORE'
safe|Private Restore|$HOME/private restore|private aged directory|7||
PRIVATE_RESTORE
  # Remove the emptied directories so restore has to recreate them.
  if ! run_test_case "Trash For Private Restore ($restore_route)" 0 "private_restore_trash.log" \
         --config "$TEST_ENV_DIR/private_restore.conf" --clean --trash --force \
     || ! rmdir "$private_target/private/deeper" "$private_target/private"; then
    echo -e "${RED}FAIL: could not prepare the emptied private directories for restore.${NC}"
    exit 1
  fi
  private_session=$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -mindepth 1 -maxdepth 1 -type d)
  mkdir -p "$private_session/1_Aged" "$private_session/2_Full"
  printf 'aged root\n' > "$private_session/1_Aged/item"
  printf 'full payload\n' > "$private_session/2_Full/item"
  chmod 750 "$private_session/2_Full"
  printf 'aged|1_Aged|%s/new aged/root|false|%s|%s\nfull|2_Full|%s/new full/parent/target|false|%s|%s\n' \
    "$MOCK_HOME" "$(id -u)" "$(id -g)" "$MOCK_HOME" "$(id -u)" "$(id -g)" >> "$private_session/quarantine.meta"
  if [[ "$restore_route" == Sudo ]]; then
    sed -i 's/|false|/|true|/' "$private_session/quarantine.meta"
  fi
  cat > "$TEST_ENV_DIR/bin/sudo" <<'PRIVATE_SUDO'
#!/usr/bin/env bash
[[ "${1:-}" == -n || "${1:-}" == -v ]] && exit 0
umask 022
printf '%s\n' "$*" >> "$TEST_ENV_DIR/private_restore_sudo.calls"
exec "$@"
PRIVATE_SUDO
  chmod +x "$TEST_ENV_DIR/bin/sudo"
  if ! (umask 022; run_test_case "Restore Private Directories $restore_route" 0 "private_restore.log" --restore latest) \
     || ! grep -qx 'private payload' "$private_target/private/deeper/secret" \
     || ! grep -qx 'aged root' "$MOCK_HOME/new aged/root/item" \
     || ! grep -qx 'full payload' "$MOCK_HOME/new full/parent/target/item" \
     || [[ "$(stat -c %a "$private_target")" != 755 ]] \
     || [[ "$(stat -c %a "$MOCK_HOME/new full/parent/target")" != 750 ]] \
     || [[ -e "$private_session" ]]; then
    echo -e "${RED}FAIL: private restore lost contents, changed existing modes, or kept its session.${NC}"
    cat "$TEST_ENV_DIR/private_restore.log"
    exit 1
  fi
  for private_dir in "$private_target/private" "$private_target/private/deeper" \
      "$MOCK_HOME/new aged" "$MOCK_HOME/new aged/root" "$MOCK_HOME/new full" "$MOCK_HOME/new full/parent"; do
    if [[ "$(stat -c %a "$private_dir")" != 700 ]]; then
      echo -e "${RED}FAIL: $restore_route restore created a non-private directory: $private_dir${NC}"
      exit 1
    fi
  done
  if [[ "$restore_route" == Sudo ]] && [[ ! -s "$TEST_ENV_DIR/private_restore_sudo.calls" ]]; then
    echo -e "${RED}FAIL: private restore did not exercise the sudo route.${NC}"
    exit 1
  fi
  echo -e "${GREEN}PASS: $restore_route restore creates private directories and preserves existing modes and contents.${NC}"
done

# A restore whose second record cannot create its destination parent must report
# the failure, keep that record, and drop the record it already restored.
setup_mock_env
mkdir_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-03-03_00-00-00"
mkdir -p "$mkdir_session/0_first" "$mkdir_session/1_second"
printf 'first\n' > "$mkdir_session/0_first/f"
printf 'second\n' > "$mkdir_session/1_second/f"
: > "$MOCK_HOME/.cache/blocker"
printf 'full|0_first|%s/.cache/restored_first|false|%s|%s\nfull|1_second|%s/.cache/blocker/restored_second|false|%s|%s\n' \
  "$MOCK_HOME" "$(id -u)" "$(id -g)" "$MOCK_HOME" "$(id -u)" "$(id -g)" > "$mkdir_session/quarantine.meta"
if ! run_test_case "Restore Mkdir Failure" 1 "restore_mkdir.log" --restore 2020-03-03_00-00-00 \
   || ! grep -qx first "$MOCK_HOME/.cache/restored_first/f" \
   || grep -q '0_first' "$mkdir_session/quarantine.meta" \
   || ! grep -q '1_second' "$mkdir_session/quarantine.meta" \
   || ! grep -q 'Restoration completed with some errors' "$TEST_ENV_DIR/restore_mkdir.log"; then
  echo -e "${RED}FAIL: a restore mkdir failure aborted before metadata reconciliation.${NC}"
  cat "$TEST_ENV_DIR/restore_mkdir.log" "$mkdir_session/quarantine.meta"
  exit 1
fi
echo -e "${GREEN}PASS: restore mkdir failure keeps metadata aligned and reports the error.${NC}"

# A parent chain whose mkdir fails after earlier components were created (here a
# component longer than NAME_MAX) must prune those components while keeping the
# pre-existing ancestor, the payload and the records, on both access routes.
for pc_sudo in false true; do
  setup_mock_env
  pc_name_max=$(getconf NAME_MAX "$MOCK_HOME" 2>/dev/null || true)
  if [[ "$pc_name_max" != 255 ]]; then
    echo -e "${YELLOW}SKIP: Restore Parent Chain Failure Prunes Created Components ($pc_sudo): NAME_MAX for $MOCK_HOME is '${pc_name_max:-unknown}', not 255.${NC}"
    continue
  fi
  printf -v pc_long '%*s' 256 ''
  pc_long=${pc_long// /a}
  pc_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-03-04_00-00-00"
  pc_exist="$MOCK_HOME/pc_exist"
  mkdir -p "$pc_session/0_PcFull" "$pc_session/1_PcAged/sub" "$pc_exist"
  printf 'pc-full\n' > "$pc_session/0_PcFull/item.txt"
  printf 'pc-aged\n' > "$pc_session/1_PcAged/sub/leaf.txt"
  printf 'full|0_PcFull|%s/newA/%s/target|%s|%s|%s\naged|1_PcAged|%s/newB/%s/target|%s|%s|%s\n' \
    "$pc_exist" "$pc_long" "$pc_sudo" "$(id -u)" "$(id -g)" \
    "$pc_exist" "$pc_long" "$pc_sudo" "$(id -u)" "$(id -g)" > "$pc_session/quarantine.meta"
  pc_sudo_log="$TEST_ENV_DIR/restore_parent_chain_sudo.calls"
  : > "$pc_sudo_log"
  pc_ok=true
  MOCK_SUDO_LOG="$pc_sudo_log" \
    run_test_case "Restore Parent Chain Failure Prunes Created Components ($pc_sudo)" 1 "restore_parent_chain_$pc_sudo.log" \
    --restore 2020-03-04_00-00-00 || pc_ok=false
  # The true route must create the chain through the root mkdir helper; the
  # false route must never call sudo for it.
  pc_mkdir_calls=$(command grep -c '^bash -c umask 077; target=.1;' "$pc_sudo_log" || true)
  if [[ "$pc_ok" != true ]] \
     || { [[ "$pc_sudo" == true ]] && [[ "$pc_mkdir_calls" != 2 ]]; } \
     || { [[ "$pc_sudo" == false ]] && [[ "$pc_mkdir_calls" != 0 ]]; } \
     || ! grep -qx 'pc-full' "$pc_session/0_PcFull/item.txt" \
     || ! grep -qx 'pc-aged' "$pc_session/1_PcAged/sub/leaf.txt" \
     || ! grep -q '^full|0_PcFull|' "$pc_session/quarantine.meta" \
     || ! grep -q '^aged|1_PcAged|' "$pc_session/quarantine.meta"; then
    echo -e "${RED}FAIL: a $pc_sudo-route restore whose parent chain failed mid-creation took the wrong access route or lost its payload or records.${NC}"
    cat "$TEST_ENV_DIR/restore_parent_chain_$pc_sudo.log" "$pc_session/quarantine.meta" "$pc_sudo_log" 2>/dev/null || true
    exit 1
  fi
  if [[ -e "$pc_exist/newA" || -L "$pc_exist/newA" ]] \
     || [[ -e "$pc_exist/newB" || -L "$pc_exist/newB" ]] \
     || [[ ! -d "$pc_exist" ]]; then
    echo -e "${RED}FAIL: a $pc_sudo-route restore whose parent chain failed mid-creation left created components behind or removed the existing ancestor.${NC}"
    ls -la "$pc_exist" 2>/dev/null || true
    cat "$TEST_ENV_DIR/restore_parent_chain_$pc_sudo.log" 2>/dev/null || true
    exit 1
  fi
  echo -e "${GREEN}PASS: a $pc_sudo-route restore prunes parent components it created before a mid-chain mkdir failure.${NC}"
done

# An aged restore refused for lack of space after creating its destination
# parents must prune them, keep the pre-existing ancestor, and keep the record.
for ns_sudo in false true; do
  setup_mock_env
  ns_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-03-05_00-00-00"
  ns_exist="$MOCK_HOME/ns_exist"
  mkdir -p "$ns_session/0_NsAged/sub" "$ns_exist"
  printf 'ns-aged\n' > "$ns_session/0_NsAged/sub/leaf.txt"
  printf 'aged|0_NsAged|%s/newC/newD/target|%s|%s|%s\n' \
    "$ns_exist" "$ns_sudo" "$(id -u)" "$(id -g)" > "$ns_session/quarantine.meta"
  ns_meta=$(cat "$ns_session/quarantine.meta")
  cat > "$TEST_ENV_DIR/bin/stat" <<'MOCK_NS_RESTORE_STAT'
#!/usr/bin/env bash
real_stat=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v stat)
if [[ "${1:-}" == "-c" && ( "${2:-}" == "%d" || "${2:-}" == "%d %m" ) ]]; then
  case "${3:-}" in
    */.cache/linux-cleaner/quarantine/*)
      if [[ "${2:-}" == "%d %m" ]]; then echo "999991 /home"; else echo 999991; fi
      exit 0
      ;;
    */mock_home/ns_exist/*)
      if [[ "${2:-}" == "%d %m" ]]; then echo "999992 /mnt/ns"; else echo 999992; fi
      exit 0
      ;;
  esac
fi
exec "$real_stat" "$@"
MOCK_NS_RESTORE_STAT
  cat > "$TEST_ENV_DIR/bin/df" <<'MOCK_NS_RESTORE_DF'
#!/usr/bin/env bash
real_df=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v df)
for arg in "$@"; do
  case "$arg" in
    */mock_home/ns_exist/*)
      "$real_df" "$@" > /dev/null 2>&1 || exit 1
      printf 'Avail\n1\n'
      exit 0
      ;;
  esac
done
exec "$real_df" "$@"
MOCK_NS_RESTORE_DF
  chmod +x "$TEST_ENV_DIR/bin/stat" "$TEST_ENV_DIR/bin/df"
  ns_ok=true
  run_test_case "Restore Aged No Space Prunes Created Parents ($ns_sudo)" 1 "restore_aged_nospace_$ns_sudo.log" \
    --restore 2020-03-05_00-00-00 || ns_ok=false
  rm -f "$TEST_ENV_DIR/bin/stat" "$TEST_ENV_DIR/bin/df"
  if [[ "$ns_ok" != true ]] \
     || ! grep -q "Error: Not enough free space to restore '$ns_exist/newC/newD/target' (needs .*, 1 B free); kept in quarantine\." "$TEST_ENV_DIR/restore_aged_nospace_$ns_sudo.log" \
     || ! grep -qx 'ns-aged' "$ns_session/0_NsAged/sub/leaf.txt" \
     || [[ "$(cat "$ns_session/quarantine.meta")" != "$ns_meta" ]] \
     || [[ -e "$ns_exist/newC" || -L "$ns_exist/newC" ]] \
     || [[ ! -d "$ns_exist" ]]; then
    echo -e "${RED}FAIL: a $ns_sudo-route aged restore refused for space left created parents behind, removed the existing ancestor, or lost its payload or record.${NC}"
    ls -la "$ns_exist" 2>/dev/null || true
    cat "$TEST_ENV_DIR/restore_aged_nospace_$ns_sudo.log" 2>/dev/null || true
    exit 1
  fi
  echo -e "${GREEN}PASS: a $ns_sudo-route aged restore refused for space prunes the parents it created.${NC}"
done

# A failed sudo authentication for the second record must fail that record only:
# the first record was already restored, so it has to leave the metadata too.
setup_mock_env
auth_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-04-04_00-00-00"
mkdir -p "$auth_session/0_first" "$auth_session/1_second"
printf 'first\n' > "$auth_session/0_first/f"
printf 'second\n' > "$auth_session/1_second/f"
printf 'full|0_first|%s/.cache/auth_first|false|%s|%s\nfull|1_second|%s/.cache/auth_second|true|%s|%s\n' \
  "$MOCK_HOME" "$(id -u)" "$(id -g)" "$MOCK_HOME" "$(id -u)" "$(id -g)" > "$auth_session/quarantine.meta"
printf '#!/usr/bin/env bash\nexit 1\n' > "$TEST_ENV_DIR/bin/sudo"
chmod +x "$TEST_ENV_DIR/bin/sudo"
if ! run_test_case "Restore Sudo Auth Failure" 1 "restore_auth.log" --restore 2020-04-04_00-00-00 \
   || ! grep -qx first "$MOCK_HOME/.cache/auth_first/f" \
   || grep -q '0_first' "$auth_session/quarantine.meta" \
   || ! grep -q '1_second' "$auth_session/quarantine.meta" \
   || [[ ! -f "$auth_session/1_second/f" ]] \
   || ! grep -q 'Restoration completed with some errors' "$TEST_ENV_DIR/restore_auth.log"; then
  echo -e "${RED}FAIL: a failed sudo authentication aborted restore before metadata reconciliation.${NC}"
  cat "$TEST_ENV_DIR/restore_auth.log" "$auth_session/quarantine.meta"
  exit 1
fi
echo -e "${GREEN}PASS: a failed sudo authentication fails only its record and keeps metadata aligned.${NC}"

# When a stale-record probe sees a missing full-target staging directory with
# use_sudo=true, unprivileged-visible paths drop their stale record without sudo;
# lookup-blocked paths authenticate via ensure_sudo first (caching failure and
# recording outcome=failed rather than outcome=missing if sudo fails).
if [[ "$EUID" -ne 0 ]]; then
  setup_mock_env
  stale_priv_dir="$MOCK_HOME/.cache/stale_priv_parent"
  stale_priv_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-04-05_00-00-00"
  stale_ops_log="$MOCK_HOME/.cache/linux-cleaner/operations.log"
  mkdir -p "$stale_priv_dir" "$stale_priv_sess"
  printf 'restored\n' > "$stale_priv_dir/target_a"
  printf 'restored\n' > "$stale_priv_dir/target_b"
  printf 'full|0_priv_a|%s/target_a|true|%s|%s\nfull|1_priv_b|%s/target_b|true|%s|%s\n' \
    "$stale_priv_dir" "$(id -u)" "$(id -g)" "$stale_priv_dir" "$(id -u)" "$(id -g)" > "$stale_priv_sess/quarantine.meta"
  rm -f "$TEST_ENV_DIR/stale_sudo.calls" "$stale_ops_log"
  cat > "$TEST_ENV_DIR/bin/sudo" <<'STALE_SUDO_FAIL'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${TEST_ENV_DIR}/stale_sudo.calls"
exit 1
STALE_SUDO_FAIL
  chmod +x "$TEST_ENV_DIR/bin/sudo"
  chmod 0000 "$stale_priv_dir"
  stale_auth_ec=0
  run_test_case "Restore Stale Privileged Probe Sudo Failure" 1 "restore_stale_priv_fail.log" \
    --restore 2020-04-05_00-00-00 --log || stale_auth_ec=1
  chmod 0755 "$stale_priv_dir"
  if [[ "$stale_auth_ec" -ne 0 ]] \
     || [[ "$(wc -l < "$TEST_ENV_DIR/stale_sudo.calls")" -ne 1 ]] \
     || ! grep -qxF -- '-n true' "$TEST_ENV_DIR/stale_sudo.calls" \
     || ! grep -qF "sudo authentication failed; '$stale_priv_dir/target_a' was not restored." "$TEST_ENV_DIR/restore_stale_priv_fail.log" \
     || ! grep -qF "sudo authentication failed; '$stale_priv_dir/target_b' was not restored." "$TEST_ENV_DIR/restore_stale_priv_fail.log" \
     || grep -qF "not found" "$TEST_ENV_DIR/restore_stale_priv_fail.log" \
     || [[ "$(grep -c "outcome=failed" "$stale_ops_log" || true)" -ne 2 ]] \
     || grep -q "outcome=missing" "$stale_ops_log" \
     || [[ ! -f "$stale_priv_sess/quarantine.meta" ]]; then
    echo -e "${RED}FAIL: stale privileged full-target probe bypassed ensure_sudo or logged outcome=missing on sudo auth failure.${NC}"
    cat "$TEST_ENV_DIR/restore_stale_priv_fail.log" "$TEST_ENV_DIR/stale_sudo.calls" "$stale_ops_log" 2>/dev/null || true
    exit 1
  fi
  rm -f "$TEST_ENV_DIR/stale_sudo.calls" "$stale_ops_log"
  if ! run_test_case "Restore Stale Privileged Visible Without Sudo" 0 "restore_stale_priv_pub.log" \
         --restore 2020-04-05_00-00-00 --log \
     || [[ -e "$TEST_ENV_DIR/stale_sudo.calls" ]] \
     || [[ "$(grep -c "already restored; dropping its stale record." "$TEST_ENV_DIR/restore_stale_priv_pub.log" || true)" -ne 2 ]] \
     || [[ "$(grep -c "outcome=success" "$stale_ops_log" || true)" -ne 2 ]] \
     || [[ -d "$stale_priv_sess" ]]; then
    echo -e "${RED}FAIL: visible already-restored full target invoked sudo or did not drop its stale record.${NC}"
    cat "$TEST_ENV_DIR/restore_stale_priv_pub.log" "$TEST_ENV_DIR/stale_sudo.calls" "$stale_ops_log" 2>/dev/null || true
    exit 1
  fi
  mkdir -p "$stale_priv_sess"
  printf 'full|0_priv_a|%s/target_a|true|%s|%s\n' \
    "$stale_priv_dir" "$(id -u)" "$(id -g)" > "$stale_priv_sess/quarantine.meta"
  rm -f "$TEST_ENV_DIR/stale_sudo.calls" "$stale_ops_log"
  cat > "$TEST_ENV_DIR/bin/sudo" <<STALE_SUDO_OK
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "${TEST_ENV_DIR}/stale_sudo.calls"
if [[ "\${1:-}" == "-n" && "\${2:-}" == "true" ]]; then
  exit 0
fi
chmod 0755 "$stale_priv_dir"
"\$@"
rc=\$?
chmod 0000 "$stale_priv_dir"
exit "\$rc"
STALE_SUDO_OK
  chmod +x "$TEST_ENV_DIR/bin/sudo"
  chmod 0000 "$stale_priv_dir"
  stale_ok_ec=0
  run_test_case "Restore Stale Privileged Succeeds After Sudo Auth" 0 "restore_stale_priv_ok.log" \
    --restore 2020-04-05_00-00-00 --log || stale_ok_ec=1
  chmod 0755 "$stale_priv_dir"
  if [[ "$stale_ok_ec" -ne 0 ]] \
     || ! grep -qxF -- '-n true' "$TEST_ENV_DIR/stale_sudo.calls" \
     || ! grep -qF "Note: '$stale_priv_dir/target_a' is already restored; dropping its stale record." "$TEST_ENV_DIR/restore_stale_priv_ok.log" \
     || ! grep -q "outcome=success" "$stale_ops_log" \
     || [[ -d "$stale_priv_sess" ]]; then
    echo -e "${RED}FAIL: stale privileged full-target probe failed when sudo authenticated.${NC}"
    cat "$TEST_ENV_DIR/restore_stale_priv_ok.log" "$TEST_ENV_DIR/stale_sudo.calls" "$stale_ops_log" 2>/dev/null || true
    exit 1
  fi
  echo -e "${GREEN}PASS: stale privileged full-target restore drops unprivileged-visible records without sudo and probes via ensure_sudo when lookup requires root.${NC}"
fi

# A failing chown after a privileged aged quarantine is recorded for that target,
# and the run still processes the next target.
setup_mock_env
chown_target="$MOCK_HOME/.cache/aged-root"
mkdir -p "$chown_target/sub" "$MOCK_HOME/.cache/after-chown"
printf 'old\n' > "$chown_target/sub/old.bin"
touch -d '10 days ago' "$chown_target/sub/old.bin"
printf 'next\n' > "$MOCK_HOME/.cache/after-chown/next.bin"
printf '#!/usr/bin/env bash\nexit 1\n' > "$TEST_ENV_DIR/bin/chown"
chmod +x "$TEST_ENV_DIR/bin/chown"
chmod 000 "$chown_target"
export MOCK_SUDO_UNLOCK_PATH="$chown_target"
cat > "$TEST_ENV_DIR/chown_fail.conf" <<'CHOWN_FAIL'
safe|Aged Root|$HOME/.cache/aged-root|privileged aged target|5||
safe|After Chown|$HOME/.cache/after-chown|next target|0||
CHOWN_FAIL
chown_ok=true
run_test_case "Aged Quarantine Chown Failure" 1 "chown_fail.log" \
  --config "$TEST_ENV_DIR/chown_fail.conf" --clean --trash --force || chown_ok=false
unset MOCK_SUDO_UNLOCK_PATH
chmod u+rwx "$chown_target" 2>/dev/null || true
if [[ "$chown_ok" != true ]] \
   || ! grep -q "Failed to move some files for 'Aged Root'" "$TEST_ENV_DIR/chown_fail.log" \
   || [[ -e "$MOCK_HOME/.cache/after-chown" ]]; then
  echo -e "${RED}FAIL: a failing chown aborted the run or went unreported.${NC}"
  cat "$TEST_ENV_DIR/chown_fail.log"
  exit 1
fi
echo -e "${GREEN}PASS: aged quarantine chown failure is recorded and later targets still run.${NC}"

# package.install_messages is printed verbatim as the pacman scriptlet. Every
# timer it names must be a unit this repository ships, and upgrades stay quiet.
echo -e "\n${BOLD}Test Case: Package Install Scriptlet Is Hint Only${NC}"
install_yaml="$SCRIPT_DIR/aur/aurgen.install.yaml"
install_pkg=$(awk '
  /^package:[[:space:]]*(#.*)?$/ { on = 1; next }
  on && /^[^[:space:]#]/ { exit }
  on { print }
' "$install_yaml")
install_msgs=$(awk '
  /^  install_messages:[[:space:]]*(#.*)?$/ { on = 1; next }
  on && /^  [^[:space:]#]/ { exit }
  on { print }
' <<<"$install_pkg")
install_pre_remove=$(awk '
  /^    pre_remove:[[:space:]]*(#.*)?$/ { on = 1; next }
  on && /^    [^[:space:]#]/ { exit }
  on { print }
' <<<"$install_msgs")
install_timers=$(printf '%s\n' "$install_msgs" | LC_ALL=C grep -oE "[^[:space:]'\"(),;:]+\.timer" | sort -u || true)
install_missing=""
if grep -qE '^  install:([[:space:]]|$)' <<<"$install_pkg"; then
  install_missing+=" package.install"
fi
if ! grep -qx 'linux-cleaner-clean.timer' <<<"$install_timers"; then
  install_missing+=" linux-cleaner-clean.timer"
fi
if grep -qE '^    post_upgrade:' <<<"$install_msgs"; then
  install_missing+=" post_upgrade"
fi
if ! grep -qF 'nothing was enabled' <<<"$install_msgs"; then
  install_missing+=" hint"
fi
if ! grep -qF 'systemctl --user disable --now linux-cleaner-clean.timer linux-cleaner-retention.timer linux-cleaner-monitor.timer' <<<"$install_pre_remove"; then
  install_missing+=" pre_remove.disable"
fi
if ! grep -qF 'systemctl --user daemon-reload' <<<"$install_pre_remove"; then
  install_missing+=" pre_remove.daemon-reload"
fi
while IFS= read -r unit; do
  [[ -n "$unit" ]] || continue
  if [[ "$unit" == */* || ! -f "$SCRIPT_DIR/examples/systemd/$unit" ]]; then
    install_missing+=" $unit"
  fi
done <<<"$install_timers"
if [[ -z "$install_missing" ]]; then
  echo -e "${GREEN}PASS: install messages name shipped timer units, include pre_remove timer cleanup, and omit post_upgrade and package.install.${NC}"
else
  echo -e "${RED}FAIL: install messages in aur/aurgen.install.yaml:$install_missing${NC}"
  printf '%s\n' "$install_msgs"
  exit 1
fi

# The AUR check() runs make check-package, not the full suite: it must pass on its
# own and stay the target the packaging config names.
echo -e "\n${BOLD}Test Case: Package Check Target${NC}"
if ! grep -qx '  check: make check-package' "$install_yaml"; then
  echo -e "${RED}FAIL: aur/aurgen.install.yaml does not set package.check to make check-package.${NC}"
  exit 1
fi
if command -v make > /dev/null 2>&1; then
  if ! pkgcheck_out=$(make -s --no-print-directory -C "$SCRIPT_DIR" check-package 2>&1) \
     || [[ "$pkgcheck_out" != *"check-package: OK"* ]]; then
    echo -e "${RED}FAIL: make check-package did not pass:${NC}"
    printf '%s\n' "$pkgcheck_out"
    exit 1
  fi
fi
echo -e "${GREEN}PASS: aurgen check() runs make check-package, which passes.${NC}"

# Debug output: --debug and LINUX_CLEANER_DEBUG expose [FOUND] and [CLEAN] lines; hidden by default and --quiet.
echo -e "\n${BOLD}Test Case: Debug Dry Run Output${NC}"
setup_mock_env
mkdir -p "$MOCK_HOME/debug_clean_target"
echo "recent content" > "$MOCK_HOME/debug_clean_target/recent.txt"
mkdir -p "$MOCK_HOME/debug_found_target" "$TEST_ENV_DIR/debug_outside_target"
echo "found content" > "$MOCK_HOME/debug_found_target/found.txt"
echo "outside content" > "$TEST_ENV_DIR/debug_outside_target/outside.txt"
cat << 'EOF' > "$TEST_ENV_DIR/debug_test.conf"
safe|Clean Age Target|$HOME/debug_clean_target|Clean age target|7||
safe|Missing Target|$HOME/debug_missing_target|Missing target|0||
safe|Debug Found Target|$HOME/debug_found_target|Found target|0||
EOF
echo "safe|Debug Outside Target|$TEST_ENV_DIR/debug_outside_target|Outside HOME target|0||" >> "$TEST_ENV_DIR/debug_test.conf"

PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/debug_test.conf" --dry-run \
  < /dev/null > "$TEST_ENV_DIR/debug_default.log" 2>&1 || true

PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/debug_test.conf" --debug --dry-run \
  < /dev/null > "$TEST_ENV_DIR/debug_flag.log" 2>&1 || true

LINUX_CLEANER_DEBUG=1 PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/debug_test.conf" --dry-run \
  < /dev/null > "$TEST_ENV_DIR/debug_env.log" 2>&1 || true

PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/debug_test.conf" --debug --quiet --dry-run \
  < /dev/null > "$TEST_ENV_DIR/debug_quiet.log" 2>&1 || true

if grep -qE '(CLEAN|FOUND|REJECTED)\]' "$TEST_ENV_DIR/debug_default.log"; then
  echo -e "${RED}FAIL: default run without --debug printed CLEAN, FOUND or REJECTED lines.${NC}"
  cat "$TEST_ENV_DIR/debug_default.log"
  exit 1
fi

if ! grep -q 'No files older than' "$TEST_ENV_DIR/debug_flag.log" \
   || ! grep -q 'does not exist' "$TEST_ENV_DIR/debug_flag.log" \
   || ! grep -q 'FOUND.*Debug Found Target' "$TEST_ENV_DIR/debug_flag.log" \
   || ! grep -q 'FOUND.*Debug Outside Target.*(outside HOME)' "$TEST_ENV_DIR/debug_flag.log"; then
  echo -e "${RED}FAIL: --debug did not print clean, missing, and FOUND status lines.${NC}"
  cat "$TEST_ENV_DIR/debug_flag.log"
  exit 1
fi

if ! grep -q 'No files older than' "$TEST_ENV_DIR/debug_env.log" \
   || ! grep -q 'does not exist' "$TEST_ENV_DIR/debug_env.log" \
   || ! grep -q 'FOUND.*Debug Found Target' "$TEST_ENV_DIR/debug_env.log" \
   || ! grep -q 'FOUND.*Debug Outside Target.*(outside HOME)' "$TEST_ENV_DIR/debug_env.log"; then
  echo -e "${RED}FAIL: LINUX_CLEANER_DEBUG=1 did not print clean, missing, and FOUND status lines.${NC}"
  cat "$TEST_ENV_DIR/debug_env.log"
  exit 1
fi

if grep -qE '(CLEAN|FOUND|REJECTED)\]' "$TEST_ENV_DIR/debug_quiet.log"; then
  echo -e "${RED}FAIL: --debug --quiet did not suppress CLEAN, FOUND or REJECTED status lines.${NC}"
  cat "$TEST_ENV_DIR/debug_quiet.log"
  exit 1
fi

echo -e "${GREEN}PASS: --debug and LINUX_CLEANER_DEBUG show FOUND and CLEAN lines; default and --quiet suppress them.${NC}"

# Plan report (after the totals line, without --debug) and result report (after cleanup).
setup_mock_env
mkdir -p "$MOCK_HOME/report_found" "$MOCK_HOME/report_old"
echo 'found-bytes' > "$MOCK_HOME/report_found/cache.txt"
echo 'old-bytes' > "$MOCK_HOME/report_old/cache.txt"
touch -d '30 days ago' "$MOCK_HOME/report_old/cache.txt"
cat > "$TEST_ENV_DIR/plan_report.conf" <<'EOF'
safe|Report Found|$HOME/report_found|found cache|0||
safe|Report Old|$HOME/report_old|old cache|3||
EOF

if run_test_case "Plan Report Dry Run" 0 "plan_report.log" \
     --config "$TEST_ENV_DIR/plan_report.conf" --dry-run; then
  plan_totals=$(grep -n 'Total potential space savings' "$TEST_ENV_DIR/plan_report.log" | head -1 | cut -d: -f1)
  plan_header=$(grep -n '^Plan: mode=dry-run risk=safe config=' "$TEST_ENV_DIR/plan_report.log" | head -1 | cut -d: -f1)
  if [[ -n "$plan_totals" && -n "$plan_header" && "$plan_header" -gt "$plan_totals" ]] \
     && awk '
          /^Largest targets:/ { in_largest=1 }
          in_largest && /Report Found/ { found=1 }
          in_largest && /Report Old/ && /files > 3 days/ { aged=1 }
          END { exit !(found && aged) }
        ' "$TEST_ENV_DIR/plan_report.log" \
     && ! grep -q '\[FOUND\]' "$TEST_ENV_DIR/plan_report.log"; then
    echo -e "${GREEN}PASS: dry-run plan report follows the totals and lists found targets without --debug.${NC}"
  else
    echo -e "${RED}FAIL: dry-run plan report missing header, largest targets, or age filter.${NC}"
    cat "$TEST_ENV_DIR/plan_report.log"
    exit 1
  fi
else
  exit 1
fi

if run_test_case "Plan Report Quiet" 0 "plan_report_quiet.log" \
     --config "$TEST_ENV_DIR/plan_report.conf" --quiet --dry-run; then
  if grep -q 'Total potential space savings' "$TEST_ENV_DIR/plan_report_quiet.log" \
     && ! grep -q '^Plan:' "$TEST_ENV_DIR/plan_report_quiet.log" \
     && ! grep -q 'Largest targets:' "$TEST_ENV_DIR/plan_report_quiet.log"; then
    echo -e "${GREEN}PASS: --quiet keeps the savings total and suppresses the plan report.${NC}"
  else
    echo -e "${RED}FAIL: --quiet did not suppress the plan report.${NC}"
    cat "$TEST_ENV_DIR/plan_report_quiet.log"
    exit 1
  fi
else
  exit 1
fi

if run_test_case "Plan Report JSON" 0 "plan_report_json.log" \
     --config "$TEST_ENV_DIR/plan_report.conf" --json --dry-run; then
  if python3 -m json.tool < "$TEST_ENV_DIR/plan_report_json.log" >/dev/null \
     && ! grep -q '^Plan:' "$TEST_ENV_DIR/plan_report_json.log" \
     && ! grep -q 'Largest targets:' "$TEST_ENV_DIR/plan_report_json.log" \
     && ! grep -q '^Result:' "$TEST_ENV_DIR/plan_report_json.log" \
     && ! grep -q 'Reclaimed:' "$TEST_ENV_DIR/plan_report_json.log"; then
    echo -e "${GREEN}PASS: --json output contains no plan or result report text.${NC}"
  else
    echo -e "${RED}FAIL: --json output included report text or was not JSON.${NC}"
    cat "$TEST_ENV_DIR/plan_report_json.log"
    exit 1
  fi
else
  exit 1
fi

if run_test_case "Result Report Clean" 0 "plan_report_clean.log" \
     --config "$TEST_ENV_DIR/plan_report.conf" --clean --force; then
  clean_plan=$(grep -n '^Plan: mode=clean ' "$TEST_ENV_DIR/plan_report_clean.log" | head -1 | cut -d: -f1)
  clean_start=$(grep -n 'Starting cleanup' "$TEST_ENV_DIR/plan_report_clean.log" | head -1 | cut -d: -f1)
  clean_result=$(grep -n '^Result: cleaned=2 skipped=0 failed=0 elapsed=' "$TEST_ENV_DIR/plan_report_clean.log" | head -1 | cut -d: -f1)
  clean_done=$(grep -n 'Cleanup finished!' "$TEST_ENV_DIR/plan_report_clean.log" | head -1 | cut -d: -f1)
  if [[ -n "$clean_plan" && -n "$clean_start" && -n "$clean_result" && -n "$clean_done" \
        && "$clean_plan" -lt "$clean_start" && "$clean_start" -lt "$clean_result" \
        && "$clean_result" -lt "$clean_done" ]] \
     && grep -q 'Reclaimed: quarantined=0 B permanent=' "$TEST_ENV_DIR/plan_report_clean.log" \
     && ! grep -q 'Quarantine session:' "$TEST_ENV_DIR/plan_report_clean.log" \
     && [[ ! -f "$MOCK_HOME/report_found/cache.txt" && ! -f "$MOCK_HOME/report_old/cache.txt" ]]; then
    echo -e "${GREEN}PASS: --clean prints the plan report before cleanup and the result report after it.${NC}"
  else
    echo -e "${RED}FAIL: result report missing cleaned count or printed out of order.${NC}"
    cat "$TEST_ENV_DIR/plan_report_clean.log"
    exit 1
  fi
else
  exit 1
fi

# Health probes use saved fixtures only, with a fixed clock for inclusive age boundaries.
echo -e "\n${BOLD}Test Case: Report Health Probe${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" <<'HEALTH_PY'
import os
from pathlib import Path
import subprocess
import sys

root = Path(os.environ["TEST_ENV_DIR"]) / "health"
state = root / "state"
report_dir = state / "linux-cleaner"
report_dir.mkdir(parents=True)
report = report_dir / "last-report.txt"
bin_dir = root / "bin"
bin_dir.mkdir()
clock = bin_dir / "date"
clock.write_text("#!/bin/sh\nprintf '%s\\n' 2000000000\n")
clock.chmod(0o755)
env = os.environ | {"HOME": str(root), "XDG_STATE_HOME": str(state),
                    "PATH": str(bin_dir) + os.pathsep + os.environ["PATH"]}
env.pop("JOURNAL_STREAM", None)

def run(args, status=0, reason=""):
    result = subprocess.run([sys.argv[1], *args], env=env, capture_output=True,
                            text=True, timeout=20)
    assert result.returncode == status, (args, result)
    if reason:
        assert reason in result.stderr and len(result.stderr.splitlines()) == 1, (args, result)
    else:
        assert not result.stderr, (args, result)
    return result.stdout

def save(body, age=0):
    report.write_text("Saved: 1999-01-01T00:00:00\nPlan: fixture\n" + body + "\n")
    subprocess.run(["touch", "-d", "@" + str(2000000000 - age), str(report)], check=True)

success = "Result: cleaned=1 skipped=2 failed=0 elapsed=1s"
cases = [("fresh", success, 59, 0, ""),
         ("boundary", success, 60, 0, ""),
         ("stale", success, 61, 1, "older than 60 seconds"),
         ("future", success, -1, 1, "dated in the future"),
         ("failed", success.replace("failed=0", "failed=1"), 0, 1, "cleanup failed"),
         ("interrupted", success + "\nInterrupted: SIGTERM before all targets finished", 0, 1, "interrupted"),
         ("incomplete", "Result: incomplete (started 1999-01-01T00:00:00)", 0, 1, "cleanup did not finish (killed or still running)"),
         ("retention failed", success + "\nRetention failed: true", 0, 1, "Retention failed: true"),
         ("retention succeeded", success + "\nRetention failed: false", 0, 0, ""),
         ("skipped targets", "Result: cleaned=0 skipped=2 failed=0 elapsed=0s", 0, 0, ""),
         ("nothing", "Result: nothing to clean", 0, 0, ""),
         ("min reclaim", "Result: skipped below --min-reclaim 1G", 0, 0, ""),
         ("max reclaim", "Result: skipped above --max-reclaim 1G", 0, 0, ""),
         ("min free", "Result: skipped at or above --min-free 1G", 0, 0, ""),
         ("skip retention failed", "Result: nothing to clean\nRetention failed: true", 0, 1, "Retention failed: true"),
         ("unknown", "Result: unknown", 0, 1, "no successful result"),
         ("malformed", "Result: cleaned=unknown", 0, 1, "no successful result")]
for label, body, age, status, reason in cases:
    save(body, age)
    before = (report.read_bytes(), report.stat().st_mtime_ns)
    for fmt in ([], ["--json"]):
        normal = run(["--report", *fmt])
        if not fmt:
            assert normal == report.read_text(), label
        checked = run(["--report", *fmt, "--check-health", "60"], status, reason)
        assert checked == normal, (label, fmt, checked, normal)
    assert before == (report.read_bytes(), report.stat().st_mtime_ns), label
    print("PASS: report health " + label)

save(success)
for seconds in ("0", "00060", "0" * 40 + "60", "9223372036854775807"):
    run(["--check-health", seconds, "--report"])
save(success, 60)
run(["--report", "--check-health", "1", "--check-health", "60"])
run(["--report", "--check-health", "60", "--check-health", "1"], 1, "older than 1 seconds")
for seconds in ("-1", "+1", "1.5", "1s", "1+2", "9223372036854775808", "9" * 40):
    run(["--report", "--check-health", seconds], 1, "expects an integer")
for args, reason in [(["--check-health", "60"], "requires --report"),
                     (["--check-health", "60", "--json"], "requires --report"),
                     (["--report", "--check-health"], "requires a seconds argument"),
                     (["--report", "--check-health", ""], "requires a seconds argument"),
                     (["--report", "--check-health", "--json"], "requires a value"),
                     (["--report", "--check-health", "-d"], "requires a value")]:
    run(args, 1, reason)

for fmt in ([], ["--json"]):
    args = ["--report", *fmt, "--check-health", "60"]
    report.unlink()
    assert run(args, 1, "report is missing") == ""
    report.symlink_to(root / "missing")
    assert run(args, 1, "symlinked") == ""
    report.unlink()
    save(success)
    target = root / "target.txt"
    report.rename(target)
    report.symlink_to(target)
    assert run(args, 1, "symlinked") == ""
    report.unlink()
    target.rename(report)
    report.chmod(0)
    if not os.access(report, os.R_OK):
        assert run(args, 1, "unreadable") == ""
    report.chmod(0o600)
    report.unlink()
    report.mkdir()
    assert run(args, 1, "unreadable") == ""
    report.rmdir()
    save(success)
    real_dir = state / "real"
    report_dir.rename(real_dir)
    report_dir.symlink_to(real_dir, target_is_directory=True)
    assert run(args, 1, "symlinked") == ""
    report_dir.unlink()
    real_dir.rename(report_dir)

stat_stub = bin_dir / "stat"
stat_stub.write_text("#!/bin/sh\nexit 1\n")
stat_stub.chmod(0o755)
for fmt in ([], ["--json"]):
    normal = run(["--report", *fmt])
    assert run(["--report", *fmt, "--check-health", "60"], 1,
               "cannot read cleanup report age") == normal
print("PASS: report health arguments, missing/unreadable/symlinked reports and stat failure")
HEALTH_PY
then
  echo -e "${RED}FAIL: report health probe regression.${NC}"
  exit 1
fi

echo -e "\n${BOLD}Test Case: Unreadable Cleanup Report Fails Cleanly${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$MOCK_HOME" "$XDG_STATE_HOME" <<'UNREADABLE_REPORT_PY'
import os
from pathlib import Path
import subprocess
import sys

cleaner, home, state = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3])
report_dir = state / "linux-cleaner"
report_dir.mkdir(parents=True, exist_ok=True)
report = report_dir / "last-report.txt"
report.write_text("Saved: 2026-01-01T00:00:00\nPlan: mode=clean\n\nResult: cleaned=1 skipped=0 failed=0 elapsed=1s\n", encoding="utf-8")
report.chmod(0o000)
env = {"HOME": str(home), "XDG_STATE_HOME": str(state), "PATH": os.environ["PATH"], "TMPDIR": os.environ.get("TMPDIR", "/tmp"), "NO_COLOR": "1"}
try:
    if not os.access(report, os.R_OK):
        for args in (["--report"], ["--report", "--json"]):
            res = subprocess.run([cleaner, *args], env=env, capture_output=True, text=True, check=False, timeout=20)
            assert res.returncode == 1, (args, res)
            assert res.stdout == "", (args, res)
            assert "Error:" in res.stderr, (args, res)
            assert "Permission denied" not in res.stderr, (args, res)
            assert len(res.stderr.splitlines()) == 1, (args, res)
finally:
    report.chmod(0o600)
    report.unlink(missing_ok=True)
print("PASS: unreadable last-report.txt fails cleanly with Error: and no raw bash/cat error")
UNREADABLE_REPORT_PY
then
  echo -e "${RED}FAIL: unreadable cleanup report did not fail cleanly.${NC}"
  exit 1
fi
setup_mock_env

# Last cleanup report: written only after a real cleanup, printed by --report.
setup_mock_env
mkdir -p "$MOCK_HOME/last_report_target"
printf 'bytes\n' > "$MOCK_HOME/last_report_target/cache.txt"
cat > "$TEST_ENV_DIR/last_report.conf" <<'EOF'
safe|Last Report Target|$HOME/last_report_target|last report cache|0||
EOF
report_state_dir="$XDG_STATE_HOME/linux-cleaner"
report_file="$report_state_dir/last-report.txt"

if run_test_case "Last Report Dry Run" 0 "last_report_dry.log" \
     --config "$TEST_ENV_DIR/last_report.conf" --dry-run; then
  if [[ ! -e "$XDG_STATE_HOME" && ! -e "$report_file" ]]; then
    echo -e "${GREEN}PASS: --dry-run does not create the last cleanup report.${NC}"
  else
    echo -e "${RED}FAIL: --dry-run created last-report state.${NC}"
    exit 1
  fi
else
  exit 1
fi

if run_test_case "Last Report Missing" 1 "last_report_missing.log" --report; then
  if grep -q 'No cleanup report yet.' "$TEST_ENV_DIR/last_report_missing.log"; then
    echo -e "${GREEN}PASS: --report exits 1 when no cleanup report has been saved.${NC}"
  else
    echo -e "${RED}FAIL: --report missing-file message was not printed.${NC}"
    cat "$TEST_ENV_DIR/last_report_missing.log"
    exit 1
  fi
else
  exit 1
fi

if run_test_case "Last Report Saved" 0 "last_report_saved.log" \
     --config "$TEST_ENV_DIR/last_report.conf" --clean --force; then
  report_mode=""
  if [[ -d "$report_state_dir" && ! -L "$report_state_dir" ]]; then
    report_mode=$(stat -c '%a' "$report_state_dir")
  fi
  if [[ -f "$report_file" && ! -L "$report_file" && "$report_mode" == 700 ]] \
     && grep -q '^Plan: mode=clean ' "$report_file" \
     && grep -q '^Result: cleaned=' "$report_file" \
     && ! grep -q $'\033' "$report_file"; then
    echo -e "${GREEN}PASS: --clean --force wrote the plan and result into a mode 0700 state dir.${NC}"
  else
    echo -e "${RED}FAIL: last cleanup report missing, colored, or not in a mode 0700 directory (mode='$report_mode').${NC}"
    cat "$report_file" 2>/dev/null || true
    exit 1
  fi
else
  exit 1
fi

if run_test_case "Last Report Print" 0 "last_report_print.log" --report; then
  if diff -q "$report_file" "$TEST_ENV_DIR/last_report_print.log" >/dev/null; then
    echo -e "${GREEN}PASS: --report prints the saved cleanup report and exits 0.${NC}"
  else
    echo -e "${RED}FAIL: --report output did not match the saved report.${NC}"
    cat "$TEST_ENV_DIR/last_report_print.log"
    exit 1
  fi
else
  exit 1
fi

# A later run with nothing to clean replaces the report, so --report never shows a stale run.
if run_test_case "Last Report Nothing To Clean" 0 "last_report_empty.log" \
     --config "$TEST_ENV_DIR/last_report.conf" --clean --force; then
  if grep -q '^Result: nothing to clean' "$report_file" && grep -q '^Saved: ' "$report_file"; then
    echo -e "${GREEN}PASS: a nothing-to-clean run overwrote the saved report.${NC}"
  else
    echo -e "${RED}FAIL: nothing-to-clean run left a stale report.${NC}"
    cat "$report_file" 2>/dev/null || true
    exit 1
  fi
else
  exit 1
fi

mkdir -p "$MOCK_HOME/last_report_target"
printf 'bytes\n' > "$MOCK_HOME/last_report_target/cache.txt"
if run_test_case "Last Report Quiet" 0 "last_report_quiet.log" \
     --config "$TEST_ENV_DIR/last_report.conf" --clean --force --quiet; then
  if ! grep -q '^Plan:' "$TEST_ENV_DIR/last_report_quiet.log" \
     && grep -q '^Result: cleaned=' "$TEST_ENV_DIR/last_report_quiet.log" \
     && grep -q '^Plan: mode=clean ' "$report_file" \
     && grep -q '^Result: cleaned=' "$report_file"; then
    echo -e "${GREEN}PASS: --quiet hides the plan on screen and still saves it.${NC}"
  else
    echo -e "${RED}FAIL: quiet cleanup did not keep the plan in the saved report only.${NC}"
    cat "$TEST_ENV_DIR/last_report_quiet.log"
    cat "$report_file" 2>/dev/null || true
    exit 1
  fi
else
  exit 1
fi

mkdir -p "$MOCK_HOME/last_report_target"
printf 'bytes\n' > "$MOCK_HOME/last_report_target/cache.txt"
symlink_target="$TEST_ENV_DIR/symlink-report-target"
rm -rf "$XDG_STATE_HOME"
mkdir -p "$XDG_STATE_HOME" "$symlink_target"
printf 'untouched\n' > "$symlink_target/marker"
ln -s "$symlink_target" "$XDG_STATE_HOME/linux-cleaner"
if run_test_case "Last Report Symlink" 0 "last_report_symlink.log" \
     --config "$TEST_ENV_DIR/last_report.conf" --clean --force; then
  if grep -q 'state path is a symlink' "$TEST_ENV_DIR/last_report_symlink.log" \
     && [[ -L "$XDG_STATE_HOME/linux-cleaner" ]] \
     && [[ "$(cat "$symlink_target/marker")" == "untouched" ]] \
     && [[ -z "$(find "$symlink_target" -mindepth 1 ! -name marker -print)" ]] \
     && [[ ! -e "$MOCK_HOME/last_report_target/cache.txt" ]]; then
    echo -e "${GREEN}PASS: a symlinked state directory was refused and its target stayed untouched.${NC}"
  else
    echo -e "${RED}FAIL: symlinked state directory was followed or cleanup did not finish.${NC}"
    cat "$TEST_ENV_DIR/last_report_symlink.log"
    find "$symlink_target" -print
    exit 1
  fi
else
  exit 1
fi

# A directory at the report path must fail the save with a warning; mv without -T
# moved each temp report into it and the run claimed a saved report.
mkdir -p "$MOCK_HOME/last_report_target"
printf 'bytes\n' > "$MOCK_HOME/last_report_target/cache.txt"
rm -rf "$XDG_STATE_HOME"
mkdir -p "$XDG_STATE_HOME/linux-cleaner/last-report.txt"
if run_test_case "Last Report Path Is A Directory" 0 "last_report_dir.log" \
     --config "$TEST_ENV_DIR/last_report.conf" --clean --force; then
  if grep -q 'could not save the cleanup report' "$TEST_ENV_DIR/last_report_dir.log" \
     && [[ -z "$(find "$XDG_STATE_HOME/linux-cleaner" -mindepth 1 ! -path "$XDG_STATE_HOME/linux-cleaner/last-report.txt" ! -path "$XDG_STATE_HOME/linux-cleaner/history.tsv" -print)" ]] \
     && [[ ! -e "$MOCK_HOME/last_report_target/cache.txt" ]]; then
    echo -e "${GREEN}PASS: a directory at the report path fails the save and leaves no temp report.${NC}"
  else
    echo -e "${RED}FAIL: a directory at the report path swallowed a temp report or the run did not finish.${NC}"
    cat "$TEST_ENV_DIR/last_report_dir.log"
    find "$XDG_STATE_HOME" -print
    exit 1
  fi
else
  exit 1
fi
rm -rf "$XDG_STATE_HOME"
mkdir -p "$XDG_STATE_HOME"

if run_test_case "Report With List Sessions Rejected" 1 "last_report_mutex.log" \
     --report --list-sessions; then
  if grep -q 'report cannot be combined' "$TEST_ENV_DIR/last_report_mutex.log"; then
    echo -e "${GREEN}PASS: --report with --list-sessions is rejected.${NC}"
  else
    echo -e "${RED}FAIL: --report with --list-sessions was not rejected.${NC}"
    cat "$TEST_ENV_DIR/last_report_mutex.log"
    exit 1
  fi
else
  exit 1
fi

echo -e "\n${BOLD}Test Case: Relative XDG_STATE_HOME Ignored${NC}"
setup_mock_env
mkdir -p "$TEST_ENV_DIR/relcwd"
ec=0
( cd "$TEST_ENV_DIR/relcwd" && XDG_STATE_HOME=rel PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --config "$TEST_ENV_DIR/test_cleaner.conf" --clean --force < /dev/null > "$TEST_ENV_DIR/rel_state.log" 2>&1 ) || ec=$?
report_ec=0
( cd "$TEST_ENV_DIR/relcwd" && XDG_STATE_HOME=rel PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --report < /dev/null > "$TEST_ENV_DIR/rel_report.log" 2>&1 ) || report_ec=$?
if [[ $ec -eq 0 ]] \
   && [[ -f "$MOCK_HOME/.local/state/linux-cleaner/last-report.txt" ]] \
   && [[ ! -e "$TEST_ENV_DIR/relcwd/rel" ]] \
   && [[ $report_ec -eq 0 ]] \
   && grep -q '^Result:' "$TEST_ENV_DIR/rel_report.log"; then
  echo -e "${GREEN}PASS: relative XDG_STATE_HOME was ignored in favor of \$HOME/.local/state.${NC}"
else
  echo -e "${RED}FAIL: relative XDG_STATE_HOME was not ignored or report missing.${NC}"
  cat "$TEST_ENV_DIR/rel_state.log" 2>/dev/null || true
  cat "$TEST_ENV_DIR/rel_report.log" 2>/dev/null || true
  exit 1
fi

echo -e "\n${BOLD}Test Case: Relative XDG_CONFIG_HOME Ignored${NC}"
mkdir -p "$TEST_ENV_DIR/relcwd/rel/linux-cleaner"
cat > "$TEST_ENV_DIR/relcwd/rel/linux-cleaner/cleaner.conf" <<'EOF'
safe|Relative Config Marker|$HOME/rel_marker|relative config marker test|0||
EOF
rel_config_ec=0
( cd "$TEST_ENV_DIR/relcwd" && env -u LINUX_CLEANER_CONFIG XDG_CONFIG_HOME=rel PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --list-targets < /dev/null > "$TEST_ENV_DIR/rel_config.log" 2>&1 ) || rel_config_ec=$?
if [[ "$rel_config_ec" -eq 0 ]] \
   && grep -qF "NPM Cache" "$TEST_ENV_DIR/rel_config.log" \
   && ! grep -q "Relative Config Marker" "$TEST_ENV_DIR/rel_config.log"; then
  echo -e "${GREEN}PASS: relative XDG_CONFIG_HOME was ignored during config discovery.${NC}"
else
  echo -e "${RED}FAIL: relative XDG_CONFIG_HOME was used for config discovery or --list-targets failed (exit $rel_config_ec).${NC}"
  cat "$TEST_ENV_DIR/rel_config.log" 2>/dev/null || true
  exit 1
fi

echo -e "\n${BOLD}Test Case: Private State Directory Locations${NC}"
setup_mock_env
python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'PY'
import json
import os
from pathlib import Path
import subprocess
import sys

cleaner, root = sys.argv[1], Path(sys.argv[2])
physical = root / "physical-home"
home = root / "linked-home"
inside = physical / "cache-volume"
outside = root / "physical-home-other"
inside.mkdir(parents=True)
outside.mkdir()
home.symlink_to(physical)
cache = home / ".cache"
target = home / "target"
config = root / "locations.conf"
config.write_text("safe|Fixture|$HOME/target|location test|0||\n")
env = {"PATH": os.environ["PATH"], "HOME": str(home), "TMPDIR": os.environ.get("TMPDIR", "/tmp"), "NO_COLOR": "1"}

def run(*args, status=0):
    result = subprocess.run([cleaner, "--config", config, *args], env=env, stdin=subprocess.DEVNULL,
                            capture_output=True, text=True, timeout=30)
    assert result.returncode == status, result
    return result

def check_stderr(result, destination):
    if destination is None:
        assert result.stderr == "", result
    else:
        lines = result.stderr.splitlines()
        assert len(lines) == 1 and lines[0].startswith("Warning:") and "outside HOME" in lines[0], result
        assert str(destination.relative_to(root)) in lines[0], result

target.mkdir()
(target / "item").write_text("keep me")
for volume in (inside, outside):
    cache.symlink_to(volume)
    private = volume / "linux-cleaner"
    redirected = volume == outside
    doctor = run("--doctor", "--strict", "--json", status=int(redirected))
    info = json.loads(doctor.stdout)
    assert info["ready"] == (not redirected) and info["exit_code"] == int(redirected), info
    if redirected:
        warning, = info["warnings"]
        assert "outside HOME" in warning and str(private.relative_to(root)) in warning, warning
        assert "WARN: " + warning in run("--doctor").stdout
    else:
        assert info["warnings"] == [], info
    assert not private.exists() and doctor.stderr == "", doctor

    check_stderr(run("--clean", "--force", "--trash"), private if redirected else None)
    assert not target.exists() and (private / "cleaner.lock").is_file()
    assert len(list((private / "quarantine").glob("*/quarantine.meta"))) == 1
    sessions = run("--list-sessions", "--json")
    check_stderr(sessions, private / "quarantine" if redirected else None)
    assert len(json.loads(sessions.stdout)["sessions"]) == 1
    check_stderr(run("--restore", "latest", "--force"), private if redirected else None)
    assert (target / "item").read_text() == "keep me"
    cache.unlink()

# The report location can also be redirected through a link or set explicitly.
cache.symlink_to(inside)
state = home / "state"
state.symlink_to(outside / "reports")
(outside / "reports").mkdir()
env["XDG_STATE_HOME"] = str(state)
report_dir = outside / "reports/linux-cleaner"
doctor = run("--doctor", "--strict", "--json", status=1)
warning, = json.loads(doctor.stdout)["warnings"]
assert "outside HOME" in warning and str(report_dir.relative_to(root)) in warning and not report_dir.exists(), doctor
env["XDG_STATE_HOME"] = str(report_dir.parent)
check_stderr(run("--clean", "--force"), report_dir)
assert not target.exists() and "Result: cleaned=1 " in (report_dir / "last-report.txt").read_text()
PY

# Built-in protection keeps the cleaner's undo data, log and live lock safe.
setup_mock_env
state_dir="$MOCK_HOME/.cache/linux-cleaner"
state_session="$state_dir/quarantine/2026-01-01_00-00-00"
mkdir -p "$MOCK_HOME/.cache/linux-cleaner-other"
printf 'clean sibling\n' > "$MOCK_HOME/.cache/linux-cleaner-other/payload"
cat > "$TEST_ENV_DIR/state_protect.conf" <<'EOF'
safe|All Cache|$HOME/.cache|contains cleaner state|0||
safe|Cleaner State|$HOME/.cache/linux-cleaner|equals cleaner state|0||
safe|Cleaner Quarantine|$HOME/.cache/linux-cleaner/quarantine|under cleaner state|0||
safe|State Sibling|$HOME/.cache/linux-cleaner-other|unprotected sibling|0||
EOF
if ! run_test_case "Built-in Protection Missing State" 0 "state_missing.json" \
       --config "$TEST_ENV_DIR/state_protect.conf" --dry-run --json \
   || [[ -e "$state_dir" ]] \
   || ! python3 - "$TEST_ENV_DIR/state_missing.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
targets = data["targets"]
assert [t["name"] for t in targets] == ["All Cache", "Cleaner State", "Cleaner Quarantine", "State Sibling"], targets
assert all(t["status"] == "protected" and t["bytes"] == 0 for t in targets[:3]), targets
assert targets[3]["status"] == "found", targets[3]
assert data["total_reclaimable_bytes"] == targets[3]["bytes"] > 0, data
PY
then
  echo -e "${RED}FAIL: built-in protection did not cover missing state without creating it.${NC}"
  cat "$TEST_ENV_DIR/state_missing.json"
  exit 1
fi
mkdir -p "$state_session"
printf 'keep undo payload\n' > "$state_session/payload"
printf 'keep operation history\n' > "$state_dir/operations.log"
touch "$state_dir/cleaner.lock"
state_lock_identity=$(stat -c '%d:%i' "$state_dir/cleaner.lock")
cat >> "$TEST_ENV_DIR/state_protect.conf" <<'EOF'
safe|Wildcard State|$HOME/.cache/linux-cleane?|wildcard matching cleaner state|0||
EOF
if ! run_test_case "Built-in Protection Text Preview" 0 "state_preview.log" \
       --config "$TEST_ENV_DIR/state_protect.conf" --dry-run --debug \
   || ! grep -q '^Protected (by config): All Cache, Cleaner State, Cleaner Quarantine, Wildcard State$' "$TEST_ENV_DIR/state_preview.log" \
   || ! grep -q 'protected=4' "$TEST_ENV_DIR/state_preview.log" \
   || ! run_test_case "Built-in Protection JSON Preview" 0 "state_preview.json" \
       --config "$TEST_ENV_DIR/state_protect.conf" --dry-run --json \
   || ! python3 - "$TEST_ENV_DIR/state_preview.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
targets = {t["name"]: t for t in data["targets"]}
assert set(targets) == {"All Cache", "Cleaner State", "Cleaner Quarantine", "Wildcard State", "State Sibling"}, targets
for name in ("All Cache", "Cleaner State", "Cleaner Quarantine", "Wildcard State"):
    assert targets[name]["status"] == "protected" and targets[name]["bytes"] == 0, targets[name]
assert targets["State Sibling"]["status"] == "found", targets
assert data["total_reclaimable_bytes"] == targets["State Sibling"]["bytes"] > 0, data
PY
then
  echo -e "${RED}FAIL: built-in protection did not cover equal, under, containing and wildcard preview targets.${NC}"
  cat "$TEST_ENV_DIR/state_preview.log" "$TEST_ENV_DIR/state_preview.json"
  exit 1
fi
if ! run_test_case "Built-in Protection Clean Force" 0 "state_clean.log" \
       --config "$TEST_ENV_DIR/state_protect.conf" --clean --force --debug --log \
   || ! grep -q '^Protected (by config): All Cache, Cleaner State, Cleaner Quarantine, Wildcard State$' "$TEST_ENV_DIR/state_clean.log" \
   || [[ "$(cat "$state_session/payload")" != 'keep undo payload' ]] \
   || ! grep -qxF 'keep operation history' "$state_dir/operations.log" \
   || [[ ! -f "$state_dir/cleaner.lock" ]] \
   || [[ "$(stat -c '%d:%i' "$state_dir/cleaner.lock")" != "$state_lock_identity" ]] \
   || [[ -e "$MOCK_HOME/.cache/linux-cleaner-other" ]]; then
  echo -e "${RED}FAIL: cleanup lost cleaner state or lock identity, or failed to clean its sibling.${NC}"
  cat "$TEST_ENV_DIR/state_clean.log"
  exit 1
fi
echo -e "${GREEN}PASS: built-in protection preserves undo data, history and the lock while cleaning sibling targets.${NC}"

# User-defined protected paths via protect|PATH config lines: equal, under,
# contains, and wildcard matches are skipped; whole-component sibling is cleaned;
# --debug, --dry-run --json, --list-targets, and --check-config validation work.
setup_mock_env
mkdir -p "$MOCK_HOME/keep/sub" "$MOCK_HOME/parent/keep" "$MOCK_HOME/parent/other" \
         "$MOCK_HOME/keepsake" "$MOCK_HOME/wild/keep_dir" "$MOCK_HOME/wild/clean_dir"
printf 'keep-root\n' > "$MOCK_HOME/keep/file.txt"
printf 'keep-sub\n' > "$MOCK_HOME/keep/sub/file.txt"
printf 'parent-keep\n' > "$MOCK_HOME/parent/keep/file.txt"
printf 'parent-other\n' > "$MOCK_HOME/parent/other/file.txt"
printf 'sibling\n' > "$MOCK_HOME/keepsake/file.txt"
printf 'wild-keep\n' > "$MOCK_HOME/wild/keep_dir/file.txt"
printf 'wild-clean\n' > "$MOCK_HOME/wild/clean_dir/file.txt"

cat > "$TEST_ENV_DIR/protect.conf" <<'EOF'
protect|$HOME/keep
protect|$HOME/parent/keep
protect|$HOME/wild/keep_dir
protect|$HOME/nonexistent_protected
safe|Equal Protected|$HOME/keep|equal protected target|0||
safe|Under Protected|$HOME/keep/sub|under protected target|0||
safe|Contains Protected|$HOME/parent|contains protected target|0||
safe|Wildcard Target|$HOME/wild/*_dir|wildcard target|0||
safe|Sibling Keepsake|$HOME/keepsake|unrelated sibling target|0||
EOF

if ! run_test_case "Protect Check Config Valid" 0 "protect_check.log" \
       --config "$TEST_ENV_DIR/protect.conf" --check-config \
   || ! grep -q '^OK: 5 targets in ' "$TEST_ENV_DIR/protect_check.log"; then
  echo -e "${RED}FAIL: --check-config did not accept valid protect lines or miscounted targets.${NC}"
  cat "$TEST_ENV_DIR/protect_check.log"
  exit 1
fi

if ! run_test_case "Protect List Targets" 0 "protect_lt.log" \
       --config "$TEST_ENV_DIR/protect.conf" --list-targets \
   || grep -q 'protect|' "$TEST_ENV_DIR/protect_lt.log" \
   || grep -q 'nonexistent_protected' "$TEST_ENV_DIR/protect_lt.log" \
   || ! run_test_case "Protect List Targets JSON" 0 "protect_lt_json.log" \
       --config "$TEST_ENV_DIR/protect.conf" --list-targets --json \
   || ! python3 -m json.tool < "$TEST_ENV_DIR/protect_lt_json.log" >/dev/null \
   || grep -q '"risk":"protect"' "$TEST_ENV_DIR/protect_lt_json.log"; then
  echo -e "${RED}FAIL: --list-targets included protect lines or produced invalid JSON.${NC}"
  cat "$TEST_ENV_DIR/protect_lt.log" "$TEST_ENV_DIR/protect_lt_json.log"
  exit 1
fi

if ! run_test_case "Protect Debug Dry Run" 0 "protect_debug.log" \
       --config "$TEST_ENV_DIR/protect.conf" --debug --dry-run \
   || ! grep -qF "  [PROTECTED] Equal Protected: '$MOCK_HOME/keep' is protected by the config. Skipping." "$TEST_ENV_DIR/protect_debug.log" \
   || ! grep -qF "  [PROTECTED] Under Protected: '$MOCK_HOME/keep/sub' is protected by the config. Skipping." "$TEST_ENV_DIR/protect_debug.log" \
   || ! grep -qF "  [PROTECTED] Contains Protected: '$MOCK_HOME/parent' is protected by the config. Skipping." "$TEST_ENV_DIR/protect_debug.log" \
   || ! grep -qF "  [PROTECTED] Wildcard Target: '$MOCK_HOME/wild/keep_dir' is protected by the config. Skipping." "$TEST_ENV_DIR/protect_debug.log" \
   || ! grep -q '^Protected (by config): Equal Protected, Under Protected, Contains Protected, Wildcard Target$' "$TEST_ENV_DIR/protect_debug.log" \
   || ! grep -q 'protected=4' "$TEST_ENV_DIR/protect_debug.log"; then
  echo -e "${RED}FAIL: --debug dry-run did not show [PROTECTED] lines or plan report summary.${NC}"
  cat "$TEST_ENV_DIR/protect_debug.log"
  exit 1
fi

if ! run_test_case "Protect Dry Run JSON" 0 "protect_json.log" \
       --config "$TEST_ENV_DIR/protect.conf" --dry-run --json \
   || ! python3 -m json.tool < "$TEST_ENV_DIR/protect_json.log" >/dev/null \
   || [[ "$(grep -o '"status":"protected"' "$TEST_ENV_DIR/protect_json.log" | wc -l)" -ne 4 ]]; then
  echo -e "${RED}FAIL: --dry-run --json did not emit 4 protected statuses or valid JSON.${NC}"
  cat "$TEST_ENV_DIR/protect_json.log"
  exit 1
fi

if ! run_test_case "Protect Clean Force" 0 "protect_clean.log" \
       --config "$TEST_ENV_DIR/protect.conf" --clean --force \
   || [[ ! -f "$MOCK_HOME/keep/file.txt" ]] \
   || [[ ! -f "$MOCK_HOME/keep/sub/file.txt" ]] \
   || [[ ! -f "$MOCK_HOME/parent/keep/file.txt" ]] \
   || [[ ! -f "$MOCK_HOME/parent/other/file.txt" ]] \
   || [[ ! -f "$MOCK_HOME/wild/keep_dir/file.txt" ]] \
   || [[ -e "$MOCK_HOME/wild/clean_dir" ]] \
   || [[ -e "$MOCK_HOME/keepsake" ]]; then
  echo -e "${RED}FAIL: --clean --force did not preserve protected targets or failed to clean unprotected ones.${NC}"
  cat "$TEST_ENV_DIR/protect_clean.log"
  exit 1
fi
echo -e "${GREEN}PASS: protect|PATH skips equal, under, contains, and wildcard matches while cleaning sibling targets.${NC}"

for bad_case in \
    "empty:protect|" \
    "relative:protect|relative/path" \
    "glob_star:protect|\$HOME/*" \
    "glob_qmark:protect|\$HOME/keep?" \
    "glob_bracket:protect|\$HOME/keep[0-9]" \
    "extra:protect|\$HOME/a|extra"; do
  bad_label="${bad_case%%:*}"
  bad_line="${bad_case#*:}"
  printf "# header\n%s\nsafe|Valid|\$HOME/keepsake|valid|0||\n" "$bad_line" > "$TEST_ENV_DIR/protect_bad_${bad_label}.conf"
  if ! run_test_case "Protect Invalid ($bad_label)" 1 "protect_bad_${bad_label}.log" \
         --config "$TEST_ENV_DIR/protect_bad_${bad_label}.conf" --check-config \
     || ! grep -qF "$TEST_ENV_DIR/protect_bad_${bad_label}.conf:2:" "$TEST_ENV_DIR/protect_bad_${bad_label}.log"; then
    echo -e "${RED}FAIL: --check-config did not reject invalid protect line '$bad_line' with config:line.${NC}"
    cat "$TEST_ENV_DIR/protect_bad_${bad_label}.log"
    exit 1
  fi
done
echo -e "${GREEN}PASS: --check-config rejects malformed protect| lines with file:line errors.${NC}"

# filter:cxx_build with MIN_AGE_DAYS > 0 cleans C++ build directories only when
# idle as a whole; active build trees survive untouched, and non-cxx_build aged
# rows keep per-file age deletion.
setup_mock_env
active_build="$MOCK_HOME/proj/active/build"
idle_build="$MOCK_HOME/proj/idle/build"
aged_plain="$MOCK_HOME/proj/aged_plain"
mkdir -p "$active_build/CMakeFiles" "$idle_build/CMakeFiles" "$aged_plain"
printf 'CMAKE_CACHE_MAJOR_VERSION:INTERNAL=3\n' > "$active_build/CMakeCache.txt"
printf 'old-obj\n' > "$active_build/CMakeFiles/old.o"
printf 'fresh-obj\n' > "$active_build/CMakeFiles/fresh.o"
touch -d '30 days ago' "$active_build/CMakeCache.txt" "$active_build/CMakeFiles/old.o" \
  "$active_build/CMakeFiles" "$active_build"
touch "$active_build/CMakeFiles/fresh.o"

printf 'CMAKE_CACHE_MAJOR_VERSION:INTERNAL=3\n' > "$idle_build/CMakeCache.txt"
printf 'idle-obj\n' > "$idle_build/CMakeFiles/idle.o"
touch -d '30 days ago' "$idle_build/CMakeCache.txt" "$idle_build/CMakeFiles/idle.o" \
  "$idle_build/CMakeFiles" "$idle_build"

printf 'old-cache\n' > "$aged_plain/old.txt"
printf 'new-cache\n' > "$aged_plain/new.txt"
touch -d '30 days ago' "$aged_plain/old.txt"

cat > "$TEST_ENV_DIR/idle_builds.conf" <<'EOF'
safe|Idle Builds|$HOME/proj/**/build*|Per-project build output|14||filter:cxx_build
safe|Aged Plain|$HOME/proj/aged_plain|Per-file aged cache|14||
EOF

if ! run_test_case "Idle Builds Debug Dry Run" 0 "idle_builds_dry.log" \
       --config "$TEST_ENV_DIR/idle_builds.conf" --debug --dry-run \
   || ! grep -q '\[CLEAN\] Idle Builds: active within 14 days\.' "$TEST_ENV_DIR/idle_builds_dry.log" \
   || ! grep -q '\[FOUND\] Idle Builds ' "$TEST_ENV_DIR/idle_builds_dry.log" \
   || ! awk '
        /^Largest targets:/ { in_largest=1 }
        in_largest && /Idle Builds/ && /\(idle > 14 days\)/ { idle_ok=1 }
        in_largest && /Aged Plain/ && /\(files > 14 days\)/ { files_ok=1 }
        END { exit !(idle_ok && files_ok) }
      ' "$TEST_ENV_DIR/idle_builds_dry.log"; then
  echo -e "${RED}FAIL: --debug --dry-run did not report active build as CLEAN, idle build as FOUND, or (idle > 14 days) in plan report.${NC}"
  cat "$TEST_ENV_DIR/idle_builds_dry.log"
  exit 1
fi

if ! run_test_case "Idle Builds Clean Force" 0 "idle_builds_clean.log" \
       --config "$TEST_ENV_DIR/idle_builds.conf" --clean --force \
   || [[ ! -f "$active_build/CMakeCache.txt" ]] \
   || [[ ! -f "$active_build/CMakeFiles/old.o" ]] \
   || [[ ! -f "$active_build/CMakeFiles/fresh.o" ]] \
   || [[ -e "$idle_build" ]] \
   || [[ -e "$aged_plain/old.txt" ]] \
   || [[ ! -f "$aged_plain/new.txt" ]]; then
  echo -e "${RED}FAIL: --clean --force did not preserve active build whole, remove idle build whole, or keep per-file age semantics on plain row.${NC}"
  cat "$TEST_ENV_DIR/idle_builds_clean.log"
  exit 1
fi
echo -e "${GREEN}PASS: filter:cxx_build idle threshold preserves active build trees whole, removes idle build trees whole, and keeps per-file age deletion on other rows.${NC}"

# An unreadable subtree must not turn an unknown activity state into idle.
# Also revoke access after planning to exercise the pre-delete probe.
if [[ "$EUID" -ne 0 ]]; then
  for activity_phase in analysis cleanup; do
    setup_mock_env
    activity_build="$MOCK_HOME/proj/build"
    activity_control="$MOCK_HOME/proj/idle-build"
    mkdir -p "$activity_build/CMakeFiles/unreadable" "$activity_control"
    printf 'CMAKE_CACHE_MAJOR_VERSION:INTERNAL=3\n' > "$activity_build/CMakeCache.txt"
    printf 'CMAKE_CACHE_MAJOR_VERSION:INTERNAL=3\n' > "$activity_control/CMakeCache.txt"
    printf 'idle-object\n' > "$activity_control/old.o"
    printf 'keep-object\n' > "$activity_build/CMakeFiles/old.o"
    printf 'hidden-object\n' > "$activity_build/CMakeFiles/unreadable/hidden.o"
    touch -d '30 days ago' "$activity_build/CMakeCache.txt" \
      "$activity_build/CMakeFiles/old.o" "$activity_build/CMakeFiles/unreadable/hidden.o" \
      "$activity_build/CMakeFiles/unreadable" "$activity_build/CMakeFiles" "$activity_build" \
      "$activity_control/CMakeCache.txt" "$activity_control/old.o" "$activity_control"
    cat > "$TEST_ENV_DIR/activity_failure.conf" <<'EOF'
safe|Unreadable Build|$HOME/proj/build|Build activity inspection failure|14|activity_probe|filter:cxx_build
safe|Idle Control|$HOME/proj/idle-build|Readable idle build|14||filter:cxx_build
EOF
    activity_failed=false
    if [[ "$activity_phase" == analysis ]]; then
      chmod 000 "$activity_build/CMakeFiles/unreadable"
      if ! run_test_case "Build Activity Failure Preview" 0 "activity_preview.log" \
             --config "$TEST_ENV_DIR/activity_failure.conf" --dry-run \
         || ! grep -qF '[SKIP] Unreadable Build: skipped: activity check failed.' "$TEST_ENV_DIR/activity_preview.log"; then
        activity_failed=true
      fi
    else
      cat > "$TEST_ENV_DIR/bin/pgrep" <<'EOF'
#!/usr/bin/env bash
count_file="${TEST_ENV_DIR}/activity_pgrep_count"
n=0
[[ -f "$count_file" ]] && n=$(cat "$count_file")
n=$((n + 1))
printf '%s\n' "$n" > "$count_file"
if [[ "$n" -eq 2 ]]; then
  chmod 000 "${HOME}/proj/build/CMakeFiles/unreadable"
fi
exit 1
EOF
      chmod +x "$TEST_ENV_DIR/bin/pgrep"
    fi
    if ! run_test_case "Build Activity Failure Clean ($activity_phase)" 0 "activity_clean.log" \
           --config "$TEST_ENV_DIR/activity_failure.conf" --clean --force; then
      activity_failed=true
    fi
    # Restore access before any assertion can exit and trigger test teardown.
    chmod 700 "$activity_build/CMakeFiles/unreadable"
    if [[ "$activity_failed" == true ]] \
       || ! grep -qF '[SKIP] Unreadable Build: skipped: activity check failed.' "$TEST_ENV_DIR/activity_clean.log" \
       || ! grep -q '^Result: cleaned=1 skipped=1 failed=0 elapsed=' "$TEST_ENV_DIR/activity_clean.log" \
       || [[ -e "$activity_control" ]] \
       || [[ ! -f "$activity_build/CMakeCache.txt" ]] \
       || ! grep -qxF 'keep-object' "$activity_build/CMakeFiles/old.o" \
       || ! grep -qxF 'hidden-object' "$activity_build/CMakeFiles/unreadable/hidden.o"; then
      echo -e "${RED}FAIL: failed build activity probe ($activity_phase) did not skip and preserve the build tree.${NC}"
      cat "$TEST_ENV_DIR/activity_clean.log"
      exit 1
    fi
  done
  echo -e "${GREEN}PASS: failed build activity probes skip unreadable trees in preview and cleanup, including access revoked after planning.${NC}"
else
  echo 'SKIP: unreadable build activity probes require a non-root user.'
fi
setup_mock_env

# Symlink target with trailing slashes: strip_trailing_slashes removes all
# trailing slashes so a symlink target is refused as [SYMLINK] and its referent
# outside HOME survives --clean --force and --clean --force --trash.
echo -e "\n${BOLD}Test Case: Symlink Target Trailing Slashes${NC}"
for link_spelling in 'link' 'link/' 'link//' 'link////'; do
  setup_mock_env
  printf 'x\n' > "$OUTSIDE_DIR/referent.txt"
  ln -s "$OUTSIDE_DIR" "$MOCK_HOME/link"
  printf "safe|T|\$HOME/%s|d|0||\n" "$link_spelling" > "$TEST_ENV_DIR/symlink_slashes.conf"
  if ! run_test_case "Symlink Trailing Slashes Dry Run ($link_spelling)" 0 "symlink_slashes_dry.log" \
         --config "$TEST_ENV_DIR/symlink_slashes.conf" --dry-run --debug \
     || ! grep -q '\[SYMLINK\] T: Refusing to delete symlink target' "$TEST_ENV_DIR/symlink_slashes_dry.log" \
     || grep -q '\[FOUND\]' "$TEST_ENV_DIR/symlink_slashes_dry.log" \
     || ! run_test_case "Symlink Trailing Slashes Clean ($link_spelling)" 0 "symlink_slashes_clean.log" \
         --config "$TEST_ENV_DIR/symlink_slashes.conf" --clean --force \
     || [[ ! -L "$MOCK_HOME/link" || ! -f "$OUTSIDE_DIR/referent.txt" ]] \
     || ! run_test_case "Symlink Trailing Slashes Trash ($link_spelling)" 0 "symlink_slashes_trash.log" \
         --config "$TEST_ENV_DIR/symlink_slashes.conf" --clean --force --trash \
     || [[ ! -L "$MOCK_HOME/link" || ! -f "$OUTSIDE_DIR/referent.txt" ]]; then
    echo -e "${RED}FAIL: symlink target '$link_spelling' bypassed [SYMLINK] guard or deleted referent.${NC}"
    cat "$TEST_ENV_DIR"/symlink_slashes_*.log 2>/dev/null || true
    exit 1
  fi
done
echo -e "${GREEN}PASS: symlink targets with one or more trailing slashes are refused as [SYMLINK] and leave referent and link intact.${NC}"

# Quarantine session and base directories are created mode 0700 even under
# umask 022 and a 0755 HOME/.cache, for both aged and full targets.
echo -e "\n${BOLD}Test Case: Quarantine Session And Base Mode 0700${NC}"
setup_mock_env
chmod 755 "$MOCK_HOME" "$MOCK_HOME/.cache"
mkdir -p "$MOCK_HOME/aged_target/priv"
chmod 700 "$MOCK_HOME/aged_target/priv"
printf 'secret\n' > "$MOCK_HOME/aged_target/priv/old.txt"
chmod 644 "$MOCK_HOME/aged_target/priv/old.txt"
touch -d '10 days ago' "$MOCK_HOME/aged_target/priv/old.txt"
cat > "$TEST_ENV_DIR/umask_aged.conf" <<'EOF'
safe|Aged Private|$HOME/aged_target|aged target with private subdir|7||
EOF
aged_umask_ec=0
(
  umask 022
  PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
    --config "$TEST_ENV_DIR/umask_aged.conf" --clean --force --trash \
    < /dev/null > "$TEST_ENV_DIR/umask_aged.log" 2>&1
) || aged_umask_ec=$?
q_base="$MOCK_HOME/.cache/linux-cleaner/quarantine"
aged_sess=$(find "$q_base" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | head -n 1)
if [[ "$aged_umask_ec" -ne 0 || -z "$aged_sess" ]] \
   || [[ "$(stat -c %a "$MOCK_HOME/.cache/linux-cleaner")" != "700" ]] \
   || [[ "$(stat -c %a "$q_base")" != "700" ]] \
   || [[ "$(stat -c %a "$aged_sess")" != "700" ]] \
   || [[ ! -f "$aged_sess/0_Aged_Private/priv/old.txt" ]]; then
  echo -e "${RED}FAIL: aged quarantine under umask 022 did not create 0700 base and session directories.${NC}"
  cat "$TEST_ENV_DIR/umask_aged.log" 2>/dev/null || true
  exit 1
fi

setup_mock_env
chmod 755 "$MOCK_HOME" "$MOCK_HOME/.cache"
mkdir -p "$MOCK_HOME/full_target"
printf 'full-secret\n' > "$MOCK_HOME/full_target/item.txt"
chmod 644 "$MOCK_HOME/full_target/item.txt"
cat > "$TEST_ENV_DIR/umask_full.conf" <<'EOF'
safe|Full Target|$HOME/full_target|full target|0||
EOF
full_umask_ec=0
(
  umask 022
  PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
    --config "$TEST_ENV_DIR/umask_full.conf" --clean --force --trash \
    < /dev/null > "$TEST_ENV_DIR/umask_full.log" 2>&1
) || full_umask_ec=$?
full_sess=$(find "$q_base" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | head -n 1)
if [[ "$full_umask_ec" -ne 0 || -z "$full_sess" ]] \
   || [[ "$(stat -c %a "$q_base")" != "700" ]] \
   || [[ "$(stat -c %a "$full_sess")" != "700" ]] \
   || [[ ! -f "$full_sess/0_Full_Target/item.txt" ]]; then
  echo -e "${RED}FAIL: full quarantine under umask 022 did not create 0700 base and session directories.${NC}"
  cat "$TEST_ENV_DIR/umask_full.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: quarantine base and session directories are mode 0700 under umask 022 for aged and full targets.${NC}"

# Restore refuses symlink conflicts at the original path (full and aged) or any
# intermediate directory component between an aged record's original path and
# the destination file's parent, leaving quarantined files intact, logging
# outcome=conflict, and succeeding after the symlink is removed.
echo -e "\n${BOLD}Test Case: Restore Symlink Conflicts${NC}"
# (a) Aged record whose emptied sub directory is replaced by a symlink before restore.
setup_mock_env
mkdir -p "$MOCK_HOME/aged_sym_sub/sub/nested" "$MOCK_HOME/other_mock_dir"
printf 'aged-sub-payload\n' > "$MOCK_HOME/aged_sym_sub/sub/nested/old.txt"
touch -d '10 days ago' "$MOCK_HOME/aged_sym_sub/sub/nested/old.txt"
cat > "$TEST_ENV_DIR/aged_sym_sub.conf" <<'EOF'
safe|Aged Sym Sub|$HOME/aged_sym_sub|aged target with subdir|7||
EOF
ops_log="$MOCK_HOME/.cache/linux-cleaner/operations.log"
rm -f "$ops_log"
if ! run_test_case "Quarantine Aged Sub Symlink" 0 "q_aged_sym_sub.log" \
       --config "$TEST_ENV_DIR/aged_sym_sub.conf" --clean --force --trash; then
  exit 1
fi
q_base="$MOCK_HOME/.cache/linux-cleaner/quarantine"
aged_sub_sess=$(find "$q_base" -mindepth 1 -maxdepth 1 -type d | sort | tail -n 1)
rmdir "$MOCK_HOME/aged_sym_sub/sub/nested" "$MOCK_HOME/aged_sym_sub/sub"
ln -s "$MOCK_HOME/other_mock_dir" "$MOCK_HOME/aged_sym_sub/sub"
if ! run_test_case "Restore Aged Subdir Symlink Conflict" 1 "r_aged_sym_sub_conflict.log" \
       --restore latest --log \
   || ! grep -q "Conflict detected" "$TEST_ENV_DIR/r_aged_sym_sub_conflict.log" \
   || [[ -n "$(find "$MOCK_HOME/other_mock_dir" -mindepth 1 -print -quit)" ]] \
   || [[ ! -f "$aged_sub_sess/0_Aged_Sym_Sub/sub/nested/old.txt" ]] \
   || [[ ! -d "$aged_sub_sess" ]] \
   || ! grep -qF "|$MOCK_HOME/aged_sym_sub|" "$aged_sub_sess/quarantine.meta" \
   || ! grep -q "mode=restore .*path='$MOCK_HOME/aged_sym_sub' outcome=conflict" "$ops_log"; then
  echo -e "${RED}FAIL: aged restore followed a symlinked subdir or failed to preserve session/log conflict.${NC}"
  cat "$TEST_ENV_DIR/r_aged_sym_sub_conflict.log" "$ops_log" 2>/dev/null || true
  exit 1
fi
rm -f "$MOCK_HOME/aged_sym_sub/sub"
if ! run_test_case "Restore Aged Subdir Symlink Retry" 0 "r_aged_sym_sub_retry.log" \
       --restore latest \
   || [[ ! -f "$MOCK_HOME/aged_sym_sub/sub/nested/old.txt" ]] \
   || ! grep -qx "aged-sub-payload" "$MOCK_HOME/aged_sym_sub/sub/nested/old.txt" \
   || [[ -d "$aged_sub_sess" ]]; then
  echo -e "${RED}FAIL: second restore after removing subdir symlink did not restore file or retire session.${NC}"
  cat "$TEST_ENV_DIR/r_aged_sym_sub_retry.log" 2>/dev/null || true
  exit 1
fi

# (b) Aged record whose original path itself is replaced by a symlink before restore.
setup_mock_env
mkdir -p "$MOCK_HOME/aged_sym_orig/sub" "$MOCK_HOME/other_orig_dir"
printf 'aged-orig-payload\n' > "$MOCK_HOME/aged_sym_orig/sub/old.txt"
touch -d '10 days ago' "$MOCK_HOME/aged_sym_orig/sub/old.txt"
cat > "$TEST_ENV_DIR/aged_sym_orig.conf" <<'EOF'
safe|Aged Sym Orig|$HOME/aged_sym_orig|aged target whose root becomes symlink|7||
EOF
ops_log="$MOCK_HOME/.cache/linux-cleaner/operations.log"
rm -f "$ops_log"
if ! run_test_case "Quarantine Aged Orig Symlink" 0 "q_aged_sym_orig.log" \
       --config "$TEST_ENV_DIR/aged_sym_orig.conf" --clean --force --trash; then
  exit 1
fi
aged_orig_sess=$(find "$q_base" -mindepth 1 -maxdepth 1 -type d | sort | tail -n 1)
rmdir "$MOCK_HOME/aged_sym_orig/sub" "$MOCK_HOME/aged_sym_orig"
ln -s "$MOCK_HOME/other_orig_dir" "$MOCK_HOME/aged_sym_orig"
if ! run_test_case "Restore Aged Original Path Symlink Conflict" 1 "r_aged_sym_orig_conflict.log" \
       --restore latest --log \
   || ! grep -q "Conflict detected" "$TEST_ENV_DIR/r_aged_sym_orig_conflict.log" \
   || [[ -n "$(find "$MOCK_HOME/other_orig_dir" -mindepth 1 -print -quit)" ]] \
   || [[ ! -f "$aged_orig_sess/0_Aged_Sym_Orig/sub/old.txt" ]] \
   || [[ ! -d "$aged_orig_sess" ]] \
   || ! grep -qF "|$MOCK_HOME/aged_sym_orig|" "$aged_orig_sess/quarantine.meta" \
   || ! grep -q "mode=restore .*path='$MOCK_HOME/aged_sym_orig' outcome=conflict" "$ops_log"; then
  echo -e "${RED}FAIL: aged restore followed a symlinked original path or failed to preserve session/log conflict.${NC}"
  cat "$TEST_ENV_DIR/r_aged_sym_orig_conflict.log" "$ops_log" 2>/dev/null || true
  exit 1
fi
rm -f "$MOCK_HOME/aged_sym_orig"
if ! run_test_case "Restore Aged Original Path Symlink Retry" 0 "r_aged_sym_orig_retry.log" \
       --restore latest \
   || [[ ! -f "$MOCK_HOME/aged_sym_orig/sub/old.txt" ]] \
   || ! grep -qx "aged-orig-payload" "$MOCK_HOME/aged_sym_orig/sub/old.txt" \
   || [[ -d "$aged_orig_sess" ]]; then
  echo -e "${RED}FAIL: second restore after removing original-path symlink did not restore file or retire session.${NC}"
  cat "$TEST_ENV_DIR/r_aged_sym_orig_retry.log" 2>/dev/null || true
  exit 1
fi

# (b2) Aged record whose original path or intermediate directory became a regular
# file before restore matches --dry-run --json conflict status and logs outcome=conflict.
setup_mock_env
mkdir -p "$MOCK_HOME/aged_file_orig/sub"
printf 'aged-file-orig\n' > "$MOCK_HOME/aged_file_orig/sub/old.txt"
touch -d '10 days ago' "$MOCK_HOME/aged_file_orig/sub/old.txt"
cat > "$TEST_ENV_DIR/aged_file_orig.conf" <<'EOF'
safe|Aged File Orig|$HOME/aged_file_orig|aged target whose root becomes file|7||
EOF
ops_log="$MOCK_HOME/.cache/linux-cleaner/operations.log"
rm -f "$ops_log"
if ! run_test_case "Quarantine Aged File Orig" 0 "q_aged_file_orig.log" \
       --config "$TEST_ENV_DIR/aged_file_orig.conf" --clean --force --trash; then
  exit 1
fi
aged_file_orig_sess=$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -mindepth 1 -maxdepth 1 -type d | sort | tail -n 1)
rmdir "$MOCK_HOME/aged_file_orig/sub" "$MOCK_HOME/aged_file_orig"
printf 'blocking-file\n' > "$MOCK_HOME/aged_file_orig"
if ! run_test_case "Restore Aged Orig File Conflict Dry Run" 0 "r_aged_file_orig_dry.log" \
       --restore latest --dry-run --json \
   || ! grep -q '"status":"conflict"' "$TEST_ENV_DIR/r_aged_file_orig_dry.log" \
   || ! run_test_case "Restore Aged Orig File Conflict Live" 1 "r_aged_file_orig_live.log" \
       --restore latest --log \
   || ! grep -q "Conflict detected" "$TEST_ENV_DIR/r_aged_file_orig_live.log" \
   || grep -q "^mkdir:" "$TEST_ENV_DIR/r_aged_file_orig_live.log" \
   || [[ ! -f "$aged_file_orig_sess/0_Aged_File_Orig/sub/old.txt" ]] \
   || ! grep -qF "|$MOCK_HOME/aged_file_orig|" "$aged_file_orig_sess/quarantine.meta" \
   || ! grep -q "mode=restore .*path='$MOCK_HOME/aged_file_orig' outcome=conflict" "$ops_log"; then
  echo -e "${RED}FAIL: aged restore with regular-file original path did not match dry-run conflict or log outcome=conflict.${NC}"
  cat "$TEST_ENV_DIR/r_aged_file_orig_dry.log" "$TEST_ENV_DIR/r_aged_file_orig_live.log" "$ops_log" 2>/dev/null || true
  exit 1
fi
rm -f "$MOCK_HOME/aged_file_orig"
if ! run_test_case "Restore Aged Orig File Conflict Retry" 0 "r_aged_file_orig_retry.log" \
       --restore latest \
   || ! grep -qx "aged-file-orig" "$MOCK_HOME/aged_file_orig/sub/old.txt" \
   || [[ -d "$aged_file_orig_sess" ]]; then
  echo -e "${RED}FAIL: retry after removing original-path blocking file did not restore or retire session.${NC}"
  cat "$TEST_ENV_DIR/r_aged_file_orig_retry.log" 2>/dev/null || true
  exit 1
fi

setup_mock_env
mkdir -p "$MOCK_HOME/aged_file_sub/sub/nested" "$MOCK_HOME/aged_file_sub/sibling"
printf 'aged-sub-file\n' > "$MOCK_HOME/aged_file_sub/sub/nested/old.txt"
printf 'aged-sib-ok\n' > "$MOCK_HOME/aged_file_sub/sibling/ok.txt"
touch -d '10 days ago' "$MOCK_HOME/aged_file_sub/sub/nested/old.txt" "$MOCK_HOME/aged_file_sub/sibling/ok.txt"
cat > "$TEST_ENV_DIR/aged_file_sub.conf" <<'EOF'
safe|Aged File Sub|$HOME/aged_file_sub|aged target whose subdir becomes file|7||
EOF
ops_log="$MOCK_HOME/.cache/linux-cleaner/operations.log"
rm -f "$ops_log"
if ! run_test_case "Quarantine Aged File Sub" 0 "q_aged_file_sub.log" \
       --config "$TEST_ENV_DIR/aged_file_sub.conf" --clean --force --trash; then
  exit 1
fi
aged_file_sub_sess=$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -mindepth 1 -maxdepth 1 -type d | sort | tail -n 1)
rmdir "$MOCK_HOME/aged_file_sub/sub/nested" "$MOCK_HOME/aged_file_sub/sub"
printf 'blocking-sub\n' > "$MOCK_HOME/aged_file_sub/sub"
if ! run_test_case "Restore Aged Subdir File Conflict Dry Run" 0 "r_aged_file_sub_dry.log" \
       --restore latest --dry-run --json \
   || ! grep -q '"status":"conflict"' "$TEST_ENV_DIR/r_aged_file_sub_dry.log" \
   || ! run_test_case "Restore Aged Subdir File Conflict Live" 1 "r_aged_file_sub_live.log" \
       --restore latest --log \
   || ! grep -q "Conflict detected" "$TEST_ENV_DIR/r_aged_file_sub_live.log" \
   || grep -q "^mkdir:" "$TEST_ENV_DIR/r_aged_file_sub_live.log" \
   || ! grep -qx "aged-sib-ok" "$MOCK_HOME/aged_file_sub/sibling/ok.txt" \
   || [[ ! -f "$aged_file_sub_sess/0_Aged_File_Sub/sub/nested/old.txt" ]] \
   || ! grep -qF "|$MOCK_HOME/aged_file_sub|" "$aged_file_sub_sess/quarantine.meta" \
   || ! grep -q "mode=restore .*path='$MOCK_HOME/aged_file_sub' outcome=conflict" "$ops_log"; then
  echo -e "${RED}FAIL: aged restore with regular-file intermediate dir did not isolate conflict or log outcome=conflict.${NC}"
  cat "$TEST_ENV_DIR/r_aged_file_sub_dry.log" "$TEST_ENV_DIR/r_aged_file_sub_live.log" "$ops_log" 2>/dev/null || true
  exit 1
fi
rm -f "$MOCK_HOME/aged_file_sub/sub"
if ! run_test_case "Restore Aged Subdir File Conflict Retry" 0 "r_aged_file_sub_retry.log" \
       --restore latest \
   || ! grep -qx "aged-sub-file" "$MOCK_HOME/aged_file_sub/sub/nested/old.txt" \
   || [[ -d "$aged_file_sub_sess" ]]; then
  echo -e "${RED}FAIL: retry after removing intermediate blocking file did not restore or retire session.${NC}"
  cat "$TEST_ENV_DIR/r_aged_file_sub_retry.log" 2>/dev/null || true
  exit 1
fi

# (c) Full record whose original path became a symlink before restore.
setup_mock_env
mkdir -p "$MOCK_HOME/full_sym_orig" "$MOCK_HOME/other_full_dir"
printf 'full-orig-payload\n' > "$MOCK_HOME/full_sym_orig/item.txt"
cat > "$TEST_ENV_DIR/full_sym_orig.conf" <<'EOF'
safe|Full Sym Orig|$HOME/full_sym_orig|full target whose root becomes symlink|0||
EOF
ops_log="$MOCK_HOME/.cache/linux-cleaner/operations.log"
rm -f "$ops_log"
if ! run_test_case "Quarantine Full Orig Symlink" 0 "q_full_sym_orig.log" \
       --config "$TEST_ENV_DIR/full_sym_orig.conf" --clean --force --trash; then
  exit 1
fi
full_orig_sess=$(find "$q_base" -mindepth 1 -maxdepth 1 -type d | sort | tail -n 1)
ln -s "$MOCK_HOME/other_full_dir" "$MOCK_HOME/full_sym_orig"
if ! run_test_case "Restore Full Original Path Symlink Conflict" 1 "r_full_sym_orig_conflict.log" \
       --restore latest --log \
   || ! grep -q "Conflict detected" "$TEST_ENV_DIR/r_full_sym_orig_conflict.log" \
   || [[ -n "$(find "$MOCK_HOME/other_full_dir" -mindepth 1 -print -quit)" ]] \
   || [[ ! -f "$full_orig_sess/0_Full_Sym_Orig/item.txt" ]] \
   || [[ ! -d "$full_orig_sess" ]] \
   || ! grep -qF "|$MOCK_HOME/full_sym_orig|" "$full_orig_sess/quarantine.meta" \
   || ! grep -q "mode=restore .*path='$MOCK_HOME/full_sym_orig' outcome=conflict" "$ops_log"; then
  echo -e "${RED}FAIL: full restore followed a symlinked original path or failed to preserve session/log conflict.${NC}"
  cat "$TEST_ENV_DIR/r_full_sym_orig_conflict.log" "$ops_log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: restore rejects symlink conflicts on full and aged original paths and aged intermediate directories.${NC}"

# In a pattern containing "**", only a "**" component may span multiple
# directory levels; "*" and "?" must match within a single component only,
# and a rejected parent candidate must not prune a valid deeper match.
echo -e "\n${BOLD}Test Case: Wildcard Component Matching With Globstar${NC}"
setup_mock_env
for rel_dir in \
    "glob/p/app/one/build" \
    "glob/p/q/app/one/build" \
    "glob/p/app/one/extra/build" \
    "glob/p/app/one/extra/app/two/build" \
    "glob2/a/x/m/build" \
    "glob2/a/b/x/m/build"; do
  mkdir -p "$MOCK_HOME/$rel_dir"
  printf 'payload\n' > "$MOCK_HOME/$rel_dir/out.o"
done
cat > "$TEST_ENV_DIR/glob_comp.conf" <<'EOF'
safe|Glob App Build|$HOME/glob/**/app/*/build|globstar before single-component star|0||
safe|Glob2 Build|$HOME/glob2/*/x/**/b?ild|single-component star before globstar and qmark|0||
EOF

if ! run_test_case "Wildcard Component Matching Dry Run" 0 "glob_comp_dry.log" \
       --config "$TEST_ENV_DIR/glob_comp.conf" --dry-run --debug \
   || [[ "$(grep -c '\[FOUND\] Glob App Build ' "$TEST_ENV_DIR/glob_comp_dry.log")" -ne 3 ]] \
   || [[ "$(grep -c '\[FOUND\] Glob2 Build ' "$TEST_ENV_DIR/glob_comp_dry.log")" -ne 1 ]] \
   || ! grep -qF "Glob App Build $MOCK_HOME/glob/p/app/one/build" "$TEST_ENV_DIR/glob_comp_dry.log" \
   || ! grep -qF "Glob App Build $MOCK_HOME/glob/p/q/app/one/build" "$TEST_ENV_DIR/glob_comp_dry.log" \
   || ! grep -qF "Glob App Build $MOCK_HOME/glob/p/app/one/extra/app/two/build" "$TEST_ENV_DIR/glob_comp_dry.log" \
   || grep -qE "Glob App Build $MOCK_HOME/glob/p/app/one/extra/build$" "$TEST_ENV_DIR/glob_comp_dry.log" \
   || ! grep -qF "Glob2 Build $MOCK_HOME/glob2/a/x/m/build" "$TEST_ENV_DIR/glob_comp_dry.log" \
   || grep -qF "$MOCK_HOME/glob2/a/b/x/m/build" "$TEST_ENV_DIR/glob_comp_dry.log" \
   || [[ "$(grep -c '\[FOUND\]' "$TEST_ENV_DIR/glob_comp_dry.log")" -ne 4 ]]; then
  echo -e "${RED}FAIL: wildcard component matching with '**' selected multi-component '*' matches or pruned a valid deeper match.${NC}"
  cat "$TEST_ENV_DIR/glob_comp_dry.log"
  exit 1
fi
echo -e "${GREEN}PASS: '**' spans multiple directory levels while '*' and '?' match single components only.${NC}"

# Pin the physical quarantine base and session entry across staging, moves,
# compaction, restore selection, and session retirement.
echo -e "\n${BOLD}Test Case: Quarantine And Restore Pin Session Identity${NC}"

# (a1) Unprivileged full quarantine: replacing the session directory with a new
# real directory after stage_quarantine_mapping stops the move and leaves the
# source and replacement decoy metadata untouched.
setup_mock_env
pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
pin_full_src="$MOCK_HOME/.cache/pin_full_src"
mkdir -p "$pin_full_src"
printf 'full-secret\n' > "$pin_full_src/keep.txt"
cat > "$TEST_ENV_DIR/pin_full.conf" <<'EOF'
safe|Pin Full|$HOME/.cache/pin_full_src|session pin full test|0||
EOF
pin_full_marker="$TEST_ENV_DIR/pin_full_swapped"
pin_full_sess_file="$TEST_ENV_DIR/pin_full_sess"
rm -f "$pin_full_marker" "$pin_full_sess_file"
cat > "$TEST_ENV_DIR/bin/sync" <<'PIN_FULL_SYNC'
#!/usr/bin/env bash
real_sync=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v sync)
"$real_sync" "$@" || exit $?
last="${!#}"
if [[ "$last" == */quarantine.meta && ! -e "$PIN_SWAP_MARKER" ]]; then
  : > "$PIN_SWAP_MARKER"
  if [[ "$last" == /proc/self/fd/*/quarantine.meta ]]; then
    fd_part="${last#/proc/self/fd/}"
    sess=$(readlink "/proc/$$/fd/${fd_part%/quarantine.meta}")
  else
    sess="${last%/quarantine.meta}"
  fi
  printf '%s' "$sess" > "$PIN_SWAP_SESS_FILE"
  /usr/bin/mv -T -- "$sess" "${sess}.aside"
  mkdir -m 700 -- "$sess"
  printf '# decoy-meta\n' > "$sess/quarantine.meta"
fi
PIN_FULL_SYNC
chmod +x "$TEST_ENV_DIR/bin/sync"
pin_full_ok=true
PIN_SWAP_MARKER="$pin_full_marker" PIN_SWAP_SESS_FILE="$pin_full_sess_file" \
  run_test_case "Quarantine And Restore Pin Session Identity (Full Replaced After Staging)" 1 "pin_full.log" \
    --config "$TEST_ENV_DIR/pin_full.conf" --clean --trash --force || pin_full_ok=false
rm -f "$TEST_ENV_DIR/bin/sync"
pin_full_sess=$(cat "$pin_full_sess_file" 2>/dev/null || true)
if [[ "$pin_full_ok" != true || ! -e "$pin_full_marker" || -z "$pin_full_sess" ]] \
   || ! grep -qx 'full-secret' "$pin_full_src/keep.txt" \
   || [[ -e "$pin_full_sess/0_Pin_Full" ]] \
   || ! grep -qx '# decoy-meta' "$pin_full_sess/quarantine.meta" \
   || ! grep -q '^pending-full|0_Pin_Full|' "${pin_full_sess}.aside/quarantine.meta"; then
  echo -e "${RED}FAIL: replacing the session after full staging moved payload into or altered the replacement directory.${NC}"
  cat "$TEST_ENV_DIR/pin_full.log" 2>/dev/null || true
  exit 1
fi

# (a2) Unprivileged aged quarantine: replacing the session directory with a new
# real directory (even pre-populated with the aged staging dir) after staging
# stops the move before any aged file moves.
setup_mock_env
pin_aged_src="$MOCK_HOME/.cache/pin_aged_src"
mkdir -p "$pin_aged_src/sub"
printf 'aged-secret\n' > "$pin_aged_src/sub/old.txt"
touch -d '10 days ago' "$pin_aged_src/sub/old.txt"
cat > "$TEST_ENV_DIR/pin_aged.conf" <<'EOF'
safe|Pin Aged|$HOME/.cache/pin_aged_src|session pin aged test|7||
EOF
pin_aged_marker="$TEST_ENV_DIR/pin_aged_swapped"
pin_aged_sess_file="$TEST_ENV_DIR/pin_aged_sess"
rm -f "$pin_aged_marker" "$pin_aged_sess_file"
cat > "$TEST_ENV_DIR/bin/sync" <<'PIN_AGED_SYNC'
#!/usr/bin/env bash
real_sync=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v sync)
"$real_sync" "$@" || exit $?
last="${!#}"
if [[ "$last" == */quarantine.meta && ! -e "$PIN_SWAP_MARKER" ]]; then
  : > "$PIN_SWAP_MARKER"
  if [[ "$last" == /proc/self/fd/*/quarantine.meta ]]; then
    fd_part="${last#/proc/self/fd/}"
    sess=$(readlink "/proc/$$/fd/${fd_part%/quarantine.meta}")
  else
    sess="${last%/quarantine.meta}"
  fi
  printf '%s' "$sess" > "$PIN_SWAP_SESS_FILE"
  /usr/bin/mv -T -- "$sess" "${sess}.aside"
  mkdir -m 700 -p -- "$sess/0_Pin_Aged"
fi
PIN_AGED_SYNC
chmod +x "$TEST_ENV_DIR/bin/sync"
pin_aged_ok=true
PIN_SWAP_MARKER="$pin_aged_marker" PIN_SWAP_SESS_FILE="$pin_aged_sess_file" \
  run_test_case "Quarantine And Restore Pin Session Identity (Aged Replaced After Staging)" 1 "pin_aged.log" \
    --config "$TEST_ENV_DIR/pin_aged.conf" --clean --trash --force || pin_aged_ok=false
rm -f "$TEST_ENV_DIR/bin/sync"
pin_aged_sess=$(cat "$pin_aged_sess_file" 2>/dev/null || true)
if [[ "$pin_aged_ok" != true || ! -e "$pin_aged_marker" || -z "$pin_aged_sess" ]] \
   || ! grep -qx 'aged-secret' "$pin_aged_src/sub/old.txt" \
   || [[ -e "$pin_aged_sess/0_Pin_Aged/sub" ]] \
   || ! grep -q '^pending-aged|0_Pin_Aged|' "${pin_aged_sess}.aside/quarantine.meta"; then
  echo -e "${RED}FAIL: replacing the session after aged staging moved files into the replacement directory.${NC}"
  cat "$TEST_ENV_DIR/pin_aged.log" 2>/dev/null || true
  exit 1
fi

# (a3) Privileged full and aged quarantine: replacing the session with a new
# real directory after staging stops privileged moves across sudo.
if [[ "$EUID" -ne 0 ]]; then
  setup_mock_env
  pin_pfull_src="$MOCK_HOME/.cache/pin_priv_full"
  mkdir -p "$pin_pfull_src"
  printf 'priv-full-secret\n' > "$pin_pfull_src/secret.txt"
  chmod 000 "$pin_pfull_src"
  cat > "$TEST_ENV_DIR/pin_pfull.conf" <<'EOF'
safe|Pin Priv Full|$HOME/.cache/pin_priv_full|privileged session pin full|0||
EOF
  pin_pfull_marker="$TEST_ENV_DIR/pin_pfull_swapped"
  pin_pfull_sess_file="$TEST_ENV_DIR/pin_pfull_sess"
  pin_pfull_sudo="$TEST_ENV_DIR/pin_pfull.sudo"
  : > "$pin_pfull_sudo"
  rm -f "$pin_pfull_marker" "$pin_pfull_sess_file"
  cat > "$TEST_ENV_DIR/pin_pfull_unlock.sh" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "du" ]]; then chmod 755 "$pin_pfull_src" 2>/dev/null || true; fi
EOF
  chmod +x "$TEST_ENV_DIR/pin_pfull_unlock.sh"
  cat > "$TEST_ENV_DIR/bin/sync" <<'PIN_PFULL_SYNC'
#!/usr/bin/env bash
real_sync=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v sync)
"$real_sync" "$@" || exit $?
last="${!#}"
if [[ "$last" == */quarantine.meta && ! -e "$PIN_SWAP_MARKER" ]]; then
  : > "$PIN_SWAP_MARKER"
  if [[ "$last" == /proc/self/fd/*/quarantine.meta ]]; then
    fd_part="${last#/proc/self/fd/}"
    sess=$(readlink "/proc/$$/fd/${fd_part%/quarantine.meta}")
  else
    sess="${last%/quarantine.meta}"
  fi
  printf '%s' "$sess" > "$PIN_SWAP_SESS_FILE"
  /usr/bin/mv -T -- "$sess" "${sess}.aside"
  mkdir -m 700 -- "$sess"
fi
PIN_PFULL_SYNC
  chmod +x "$TEST_ENV_DIR/bin/sync"
  pin_pfull_ok=true
  PIN_SWAP_MARKER="$pin_pfull_marker" PIN_SWAP_SESS_FILE="$pin_pfull_sess_file" \
    MOCK_SUDO_LOG="$pin_pfull_sudo" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/pin_pfull_unlock.sh" \
    run_test_case "Quarantine And Restore Pin Session Identity (Privileged Full Replaced After Staging)" 1 "pin_pfull.log" \
      --config "$TEST_ENV_DIR/pin_pfull.conf" --clean --trash --force || pin_pfull_ok=false
  rm -f "$TEST_ENV_DIR/bin/sync"
  chmod 755 "$pin_pfull_src" 2>/dev/null || true
  pin_pfull_sess=$(cat "$pin_pfull_sess_file" 2>/dev/null || true)
  if [[ "$pin_pfull_ok" != true || ! -e "$pin_pfull_marker" || -z "$pin_pfull_sess" ]] \
     || ! grep -qx 'priv-full-secret' "$pin_pfull_src/secret.txt" \
     || [[ -e "$pin_pfull_sess/0_Pin_Priv_Full" ]] \
     || grep -qE '^(mv |chown |python3 -IBS -c exec\("# payload-move-noreplace)|(^| )chown -h' "$pin_pfull_sudo" \
     || ! grep -q '^pending-full|0_Pin_Priv_Full|' "${pin_pfull_sess}.aside/quarantine.meta"; then
    echo -e "${RED}FAIL: privileged full quarantine moved payload into a replacement session directory.${NC}"
    cat "$TEST_ENV_DIR/pin_pfull.log" "$pin_pfull_sudo" 2>/dev/null || true
    exit 1
  fi

  setup_mock_env
  pin_paged_src="$MOCK_HOME/.cache/pin_priv_aged"
  mkdir -p "$pin_paged_src/sub"
  printf 'priv-aged-secret\n' > "$pin_paged_src/sub/old.txt"
  touch -d '10 days ago' "$pin_paged_src/sub/old.txt"
  chmod 000 "$pin_paged_src"
  cat > "$TEST_ENV_DIR/pin_paged.conf" <<'EOF'
safe|Pin Priv Aged|$HOME/.cache/pin_priv_aged|privileged session pin aged|7||
EOF
  pin_paged_marker="$TEST_ENV_DIR/pin_paged_swapped"
  pin_paged_sess_file="$TEST_ENV_DIR/pin_paged_sess"
  pin_paged_sudo="$TEST_ENV_DIR/pin_paged.sudo"
  : > "$pin_paged_sudo"
  rm -f "$pin_paged_marker" "$pin_paged_sess_file"
  cat > "$TEST_ENV_DIR/bin/sync" <<'PIN_PAGED_SYNC'
#!/usr/bin/env bash
real_sync=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v sync)
"$real_sync" "$@" || exit $?
last="${!#}"
if [[ "$last" == */quarantine.meta && ! -e "$PIN_SWAP_MARKER" ]]; then
  : > "$PIN_SWAP_MARKER"
  if [[ "$last" == /proc/self/fd/*/quarantine.meta ]]; then
    fd_part="${last#/proc/self/fd/}"
    sess=$(readlink "/proc/$$/fd/${fd_part%/quarantine.meta}")
  else
    sess="${last%/quarantine.meta}"
  fi
  printf '%s' "$sess" > "$PIN_SWAP_SESS_FILE"
  /usr/bin/mv -T -- "$sess" "${sess}.aside"
  mkdir -m 700 -p -- "$sess/0_Pin_Priv_Aged"
fi
PIN_PAGED_SYNC
  chmod +x "$TEST_ENV_DIR/bin/sync"
  pin_paged_ok=true
  PIN_SWAP_MARKER="$pin_paged_marker" PIN_SWAP_SESS_FILE="$pin_paged_sess_file" \
    MOCK_SUDO_UNLOCK_PATH="$pin_paged_src" MOCK_SUDO_LOG="$pin_paged_sudo" \
    run_test_case "Quarantine And Restore Pin Session Identity (Privileged Aged Replaced After Staging)" 1 "pin_paged.log" \
      --config "$TEST_ENV_DIR/pin_paged.conf" --clean --trash --force || pin_paged_ok=false
  rm -f "$TEST_ENV_DIR/bin/sync"
  chmod 755 "$pin_paged_src" 2>/dev/null || true
  pin_paged_sess=$(cat "$pin_paged_sess_file" 2>/dev/null || true)
  if [[ "$pin_paged_ok" != true || ! -e "$pin_paged_marker" || -z "$pin_paged_sess" ]] \
     || ! grep -qx 'priv-aged-secret' "$pin_paged_src/sub/old.txt" \
     || [[ -e "$pin_paged_sess/0_Pin_Priv_Aged/sub" ]] \
     || grep -qE '(^| )chown -h' "$pin_paged_sudo" \
     || ! grep -q '^pending-aged|0_Pin_Priv_Aged|' "${pin_paged_sess}.aside/quarantine.meta"; then
    echo -e "${RED}FAIL: privileged aged quarantine moved files into a replacement session directory.${NC}"
    cat "$TEST_ENV_DIR/pin_paged.log" "$pin_paged_sudo" 2>/dev/null || true
    exit 1
  fi
fi

# (a4) Post-move session swap before compaction: compaction refuses to rewrite
# copied metadata in a replacement directory while payload and pending mapping
# remain together in the original session.
setup_mock_env
pin_comp_src="$MOCK_HOME/.cache/pin_comp_src"
mkdir -p "$pin_comp_src"
printf 'comp-secret\n' > "$pin_comp_src/item.txt"
cat > "$TEST_ENV_DIR/pin_comp.conf" <<'EOF'
safe|Pin Comp|$HOME/.cache/pin_comp_src|post-move compaction pin test|0||
EOF
pin_comp_marker="$TEST_ENV_DIR/pin_comp_swapped"
pin_comp_sess_file="$TEST_ENV_DIR/pin_comp_sess"
pin_comp_repl_snap="$TEST_ENV_DIR/pin_comp_repl_meta.before"
pin_comp_repl_ino_file="$TEST_ENV_DIR/pin_comp_repl_meta.ino"
rm -f "$pin_comp_marker" "$pin_comp_sess_file" "$pin_comp_repl_snap" "$pin_comp_repl_ino_file"
cat > "$TEST_ENV_DIR/bin/python3" <<'PIN_COMP_PY'
#!/usr/bin/env bash
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
"$real_py" "$@" || exit $?
if [[ "$*" == *"# payload-move-noreplace"* && "${@: -2:1}" == */pin_comp_src && ! -e "$PIN_COMP_MARKER" ]]; then
  : > "$PIN_COMP_MARKER"
  dest="${!#}"
  sess="${dest%/*}"
  printf '%s' "$sess" > "$PIN_COMP_SESS_FILE"
  /usr/bin/mv -T -- "$sess" "${sess}.aside"
  mkdir -m 700 -- "$sess"
  cp -- "${sess}.aside/quarantine.meta" "$sess/quarantine.meta"
  cp -- "$sess/quarantine.meta" "$PIN_COMP_REPL_SNAP"
  stat -c '%i' -- "$sess/quarantine.meta" > "$PIN_COMP_REPL_INO"
fi
PIN_COMP_PY
cat > "$TEST_ENV_DIR/bin/mv" <<'PIN_COMP_MV'
#!/usr/bin/env bash
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
"$real_mv" "$@" || exit $?
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == */pin_comp_src && ! -e "$PIN_COMP_MARKER" ]]; then
  : > "$PIN_COMP_MARKER"
  dest="${!#}"
  sess="${dest%/*}"
  printf '%s' "$sess" > "$PIN_COMP_SESS_FILE"
  /usr/bin/mv -T -- "$sess" "${sess}.aside"
  mkdir -m 700 -- "$sess"
  cp -- "${sess}.aside/quarantine.meta" "$sess/quarantine.meta"
  cp -- "$sess/quarantine.meta" "$PIN_COMP_REPL_SNAP"
  stat -c '%i' -- "$sess/quarantine.meta" > "$PIN_COMP_REPL_INO"
fi
PIN_COMP_MV
chmod +x "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
pin_comp_ok=true
PIN_COMP_MARKER="$pin_comp_marker" PIN_COMP_SESS_FILE="$pin_comp_sess_file" \
  PIN_COMP_REPL_SNAP="$pin_comp_repl_snap" PIN_COMP_REPL_INO="$pin_comp_repl_ino_file" \
  run_test_case "Quarantine And Restore Pin Session Identity (Compaction Refuses Swapped Session)" 1 "pin_comp.log" \
    --config "$TEST_ENV_DIR/pin_comp.conf" --clean --trash --force || pin_comp_ok=false
rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
pin_comp_sess=$(cat "$pin_comp_sess_file" 2>/dev/null || true)
pin_comp_repl_ino=$(cat "$pin_comp_repl_ino_file" 2>/dev/null || true)
if [[ "$pin_comp_ok" != true || ! -e "$pin_comp_marker" || -z "$pin_comp_sess" \
      || ! -f "$pin_comp_repl_snap" || -z "$pin_comp_repl_ino" ]] \
   || ! grep -qx 'comp-secret' "${pin_comp_sess}.aside/0_Pin_Comp/item.txt" \
   || ! grep -q '^pending-full|0_Pin_Comp|' "${pin_comp_sess}.aside/quarantine.meta" \
   || ! grep -q '^pending-full|0_Pin_Comp|' "$pin_comp_sess/quarantine.meta" \
   || grep -q '^full|' "$pin_comp_sess/quarantine.meta" \
   || ! cmp -s "$pin_comp_sess/quarantine.meta" "$pin_comp_repl_snap" \
   || [[ "$(stat -c '%i' -- "$pin_comp_sess/quarantine.meta")" != "$pin_comp_repl_ino" ]] \
   || ! grep -qF 'Could not finalize recovery mappings' "$TEST_ENV_DIR/pin_comp.log"; then
  echo -e "${RED}FAIL: compaction rewrote metadata in a replacement directory or lost original session pairing.${NC}"
  cat "$TEST_ENV_DIR/pin_comp.log" 2>/dev/null || true
  exit 1
fi

# (b1) Restore selection (--restore latest): substituting a symlink during
# session enumeration leaves the linked directory, its payload, and its copied
# metadata completely intact.
setup_mock_env
pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
pin_sel_sess="$pin_qbase/2026-04-01_00-00-00"
pin_sel_victim="$OUTSIDE_DIR/pin_sel_victim"
pin_sel_dest="$MOCK_HOME/.cache/pin_sel_dest"
mkdir -p "$pin_sel_sess/0_Real" "$pin_sel_victim/0_Victim"
printf 'real-data\n' > "$pin_sel_sess/0_Real/item.txt"
printf 'victim-secret\n' > "$pin_sel_victim/0_Victim/item.txt"
printf 'full|0_Real|%s|false|%s|%s\n' "$pin_sel_dest" "$(id -u)" "$(id -g)" > "$pin_sel_sess/quarantine.meta"
printf 'full|0_Victim|%s|false|%s|%s\n' "$pin_sel_dest" "$(id -u)" "$(id -g)" > "$pin_sel_victim/quarantine.meta"
cp -- "$pin_sel_victim/quarantine.meta" "$TEST_ENV_DIR/pin_sel_victim_meta.before"
pin_sel_marker="$TEST_ENV_DIR/pin_sel_swapped"
rm -f "$pin_sel_marker"
cat > "$TEST_ENV_DIR/bin/stat" <<'PIN_SEL_STAT'
#!/usr/bin/env bash
real_stat=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v stat)
"$real_stat" "$@" || exit $?
if [[ "$*" == *'%.9W'* && "$*" == *"$PIN_SEL_SESS"* && ! -e "$PIN_SEL_MARKER" ]]; then
  : > "$PIN_SEL_MARKER"
  /usr/bin/mv -T -- "$PIN_SEL_SESS" "${PIN_SEL_SESS}.aside"
  ln -s -- "$PIN_SEL_VICTIM" "$PIN_SEL_SESS"
fi
PIN_SEL_STAT
chmod +x "$TEST_ENV_DIR/bin/stat"
pin_sel_ok=true
PIN_SEL_SESS="$pin_sel_sess" PIN_SEL_VICTIM="$pin_sel_victim" PIN_SEL_MARKER="$pin_sel_marker" \
  run_test_case "Quarantine And Restore Pin Session Identity (Restore Latest Symlink Swap)" 1 "pin_sel_latest.log" \
    --restore latest || pin_sel_ok=false
rm -f "$TEST_ENV_DIR/bin/stat"
if [[ "$pin_sel_ok" != true || ! -e "$pin_sel_marker" ]] \
   || [[ ! -d "$pin_sel_victim" ]] \
   || ! grep -qx 'victim-secret' "$pin_sel_victim/0_Victim/item.txt" \
   || ! cmp -s "$pin_sel_victim/quarantine.meta" "$TEST_ENV_DIR/pin_sel_victim_meta.before" \
   || [[ -e "$pin_sel_dest" ]]; then
  echo -e "${RED}FAIL: --restore latest followed a symlink substituted during selection into the linked directory.${NC}"
  cat "$TEST_ENV_DIR/pin_sel_latest.log" 2>/dev/null || true
  exit 1
fi

# (b2) Named restore selection: substituting a symlink right before the session
# is opened leaves the linked directory and its copied metadata intact.
setup_mock_env
pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
pin_named_sess="$pin_qbase/2026-04-01_00-00-01"
pin_named_victim="$OUTSIDE_DIR/pin_named_victim"
pin_named_dest="$MOCK_HOME/.cache/pin_named_dest"
mkdir -p "$pin_named_sess/0_Real" "$pin_named_victim/0_Victim"
printf 'real-named\n' > "$pin_named_sess/0_Real/item.txt"
printf 'named-victim\n' > "$pin_named_victim/0_Victim/item.txt"
printf 'full|0_Real|%s|false|%s|%s\n' "$pin_named_dest" "$(id -u)" "$(id -g)" > "$pin_named_sess/quarantine.meta"
printf 'full|0_Victim|%s|false|%s|%s\n' "$pin_named_dest" "$(id -u)" "$(id -g)" > "$pin_named_victim/quarantine.meta"
cp -- "$pin_named_victim/quarantine.meta" "$TEST_ENV_DIR/pin_named_victim_meta.before"
pin_named_marker="$TEST_ENV_DIR/pin_named_swapped"
rm -f "$pin_named_marker"
cat > "$TEST_ENV_DIR/bin/python3" <<'PIN_NAMED_PY'
#!/usr/bin/env bash
if [[ "${@: -3:1}" == "pin-session" && "${!#}" == "2026-04-01_00-00-01" && ! -e "$PIN_NAMED_MARKER" ]]; then
  : > "$PIN_NAMED_MARKER"
  /usr/bin/mv -T -- "$PIN_NAMED_SESS" "${PIN_NAMED_SESS}.aside"
  ln -s -- "$PIN_NAMED_VICTIM" "$PIN_NAMED_SESS"
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
PIN_NAMED_PY
chmod +x "$TEST_ENV_DIR/bin/python3"
pin_named_ok=true
PIN_NAMED_SESS="$pin_named_sess" PIN_NAMED_VICTIM="$pin_named_victim" PIN_NAMED_MARKER="$pin_named_marker" \
  run_test_case "Quarantine And Restore Pin Session Identity (Restore Named Symlink Swap)" 1 "pin_sel_named.log" \
    --restore 2026-04-01_00-00-01 || pin_named_ok=false
rm -f "$TEST_ENV_DIR/bin/python3"
if [[ "$pin_named_ok" != true || ! -e "$pin_named_marker" ]] \
   || [[ ! -d "$pin_named_victim" ]] \
   || ! grep -qx 'named-victim' "$pin_named_victim/0_Victim/item.txt" \
   || ! cmp -s "$pin_named_victim/quarantine.meta" "$TEST_ENV_DIR/pin_named_victim_meta.before" \
   || [[ -e "$pin_named_dest" ]] \
   || ! grep -qF "Refusing symlinked quarantine session" "$TEST_ENV_DIR/pin_sel_named.log"; then
  echo -e "${RED}FAIL: named --restore followed a symlink substituted before opening the session or misclassified pin-session ENOTDIR.${NC}"
  cat "$TEST_ENV_DIR/pin_sel_named.log" 2>/dev/null || true
  exit 1
fi

# (b3) Quarantine base symlink swap right before pin-base: pin-base maps ENOTDIR
# on a symlink to exit 2 and reports the symlink refusal rather than does-not-exist.
setup_mock_env
pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
pin_b3_sess="$pin_qbase/2026-04-01_00-00-02"
pin_b3_victim="$OUTSIDE_DIR/pin_b3_victim"
pin_b3_dest="$MOCK_HOME/.cache/pin_b3_dest"
mkdir -p "$pin_b3_sess/0_Real" "$pin_b3_victim/2026-04-01_00-00-02/0_Victim"
printf 'real-b3\n' > "$pin_b3_sess/0_Real/item.txt"
printf 'victim-b3\n' > "$pin_b3_victim/2026-04-01_00-00-02/0_Victim/item.txt"
printf 'full|0_Real|%s|false|%s|%s\n' "$pin_b3_dest" "$(id -u)" "$(id -g)" > "$pin_b3_sess/quarantine.meta"
printf 'full|0_Victim|%s|false|%s|%s\n' "$pin_b3_dest" "$(id -u)" "$(id -g)" > "$pin_b3_victim/2026-04-01_00-00-02/quarantine.meta"
pin_b3_marker="$TEST_ENV_DIR/pin_b3_swapped"
rm -f "$pin_b3_marker"
cat > "$TEST_ENV_DIR/bin/python3" <<'PIN_B3_PY'
#!/usr/bin/env bash
if [[ "${@: -2:1}" == "pin-base" && "${!#}" == "$PIN_B3_BASE" && ! -e "$PIN_B3_MARKER" ]]; then
  : > "$PIN_B3_MARKER"
  /usr/bin/mv -T -- "$PIN_B3_BASE" "${PIN_B3_BASE}.aside"
  ln -s -- "$PIN_B3_VICTIM" "$PIN_B3_BASE"
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
PIN_B3_PY
chmod +x "$TEST_ENV_DIR/bin/python3"
pin_b3_ok=true
PIN_B3_BASE="$pin_qbase" PIN_B3_VICTIM="$pin_b3_victim" PIN_B3_MARKER="$pin_b3_marker" \
  run_test_case "Quarantine And Restore Pin Session Identity (Pin Base Symlink Swap)" 1 "pin_base_sym.log" \
    --restore 2026-04-01_00-00-02 || pin_b3_ok=false
rm -f "$TEST_ENV_DIR/bin/python3"
if [[ "$pin_b3_ok" != true || ! -e "$pin_b3_marker" ]] \
   || ! grep -qx 'victim-b3' "$pin_b3_victim/2026-04-01_00-00-02/0_Victim/item.txt" \
   || [[ -e "$pin_b3_dest" ]] \
   || ! grep -qF "Refusing symlinked quarantine directory" "$TEST_ENV_DIR/pin_base_sym.log"; then
  echo -e "${RED}FAIL: pin-base did not map a symlinked quarantine base to exit 2 / symlink refusal.${NC}"
  cat "$TEST_ENV_DIR/pin_base_sym.log" 2>/dev/null || true
  exit 1
fi

# (c1) Restore retirement: a file arriving after restore's final scan prevents
# retirement and preserves both the new file and quarantine.meta (and .hold).
setup_mock_env
pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
pin_ret_sess="$pin_qbase/2026-04-02_00-00-00"
pin_ret_dest="$MOCK_HOME/.cache/pin_ret_dest"
mkdir -p "$pin_ret_sess/0_Retire"
printf 'retire-payload\n' > "$pin_ret_sess/0_Retire/item.txt"
printf 'full|0_Retire|%s|false|%s|%s\n' "$pin_ret_dest" "$(id -u)" "$(id -g)" > "$pin_ret_sess/quarantine.meta"
printf 'held\n' > "$pin_ret_sess/.hold"
cp -- "$pin_ret_sess/quarantine.meta" "$TEST_ENV_DIR/pin_ret_meta.before"
touch -d '@1700000100' "$pin_ret_sess"
pin_ret_mtime=$(stat -c '%Y' "$pin_ret_sess")
pin_ret_marker="$TEST_ENV_DIR/pin_ret_dropped"
rm -f "$pin_ret_marker"
cat > "$TEST_ENV_DIR/bin/find" <<'PIN_RET_FIND'
#!/usr/bin/env bash
real_find=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v find)
"$real_find" "$@" || exit $?
if [[ "${1:-}" == "$PIN_RET_SESS" && "$*" == *"-mindepth 1 -maxdepth 1 ! -name quarantine.meta"*"-print -quit"* && ! -e "$PIN_RET_MARKER" ]]; then
  : > "$PIN_RET_MARKER"
  printf 'late-precious\n' > "$PIN_RET_SESS/late_arrival.txt"
fi
PIN_RET_FIND
chmod +x "$TEST_ENV_DIR/bin/find"
pin_ret_ok=true
PIN_RET_SESS="$pin_ret_sess" PIN_RET_MARKER="$pin_ret_marker" \
  run_test_case "Quarantine And Restore Pin Session Identity (Late File After Final Scan)" 1 "pin_ret_late.log" \
    --restore 2026-04-02_00-00-00 || pin_ret_ok=false
rm -f "$TEST_ENV_DIR/bin/find"
if [[ "$pin_ret_ok" != true || ! -e "$pin_ret_marker" ]] \
   || ! grep -qx 'retire-payload' "$pin_ret_dest/item.txt" \
   || [[ ! -d "$pin_ret_sess" ]] \
   || ! grep -qx 'late-precious' "$pin_ret_sess/late_arrival.txt" \
   || ! cmp -s "$pin_ret_sess/quarantine.meta" "$TEST_ENV_DIR/pin_ret_meta.before" \
   || ! grep -qx 'held' "$pin_ret_sess/.hold" \
   || [[ "$(stat -c '%Y' "$pin_ret_sess")" != "$pin_ret_mtime" ]] \
   || [[ -n "$(find "$pin_qbase" -maxdepth 1 -name '.restore-meta.*' -print -quit)" ]] \
   || ! grep -qF 'Unrecorded quarantine payload remains' "$TEST_ENV_DIR/pin_ret_late.log" \
   || grep -qF 'Restoration complete!' "$TEST_ENV_DIR/pin_ret_late.log"; then
  echo -e "${RED}FAIL: late file arriving after restore's final scan was deleted or lost quarantine.meta.${NC}"
  cat "$TEST_ENV_DIR/pin_ret_late.log" 2>/dev/null || true
  exit 1
fi

# (c2) ENOTEMPTY from unlinkat(AT_REMOVEDIR) after listdir restores
# quarantine.meta and .hold with the exact same inode and content.
if command -v strace >/dev/null 2>&1; then
  pin_strace_probe="$TEST_ENV_DIR/pin_strace_dir"
  mkdir -p "$pin_strace_probe"
  if ! strace -qq -o /dev/null -e inject=unlinkat:error=ENOTEMPTY:when=1 \
         python3 -IBS -c 'import os, sys; fd=os.open(sys.argv[1], os.O_RDONLY|os.O_DIRECTORY); os.rmdir(os.fsencode(sys.argv[2]), dir_fd=fd); os.close(fd)' \
         "$TEST_ENV_DIR" "pin_strace_dir" 2>/dev/null && [[ -d "$pin_strace_probe" ]]; then
    rmdir "$pin_strace_probe"
    setup_mock_env
    pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
    pin_eno_sess="$pin_qbase/2026-04-02_00-00-01"
    pin_eno_dest="$MOCK_HOME/.cache/pin_eno_dest"
    mkdir -p "$pin_eno_sess/0_Eno"
    printf 'eno-payload\n' > "$pin_eno_sess/0_Eno/item.txt"
    printf 'full|0_Eno|%s|false|%s|%s\n' "$pin_eno_dest" "$(id -u)" "$(id -g)" > "$pin_eno_sess/quarantine.meta"
    printf 'held-eno\n' > "$pin_eno_sess/.hold"
    cp -- "$pin_eno_sess/quarantine.meta" "$TEST_ENV_DIR/pin_eno_meta.before"
    pin_eno_ino=$(stat -c '%i' "$pin_eno_sess/quarantine.meta")
    pin_eno_marker="$TEST_ENV_DIR/pin_eno_injected"
    rm -f "$pin_eno_marker"
    cat > "$TEST_ENV_DIR/bin/python3" <<'PIN_ENO_PY'
#!/usr/bin/env bash
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
if [[ "${@: -4:1}" == "retire-session" && "${!#}" == "2026-04-02_00-00-01" && ! -e "$PIN_ENO_MARKER" ]]; then
  : > "$PIN_ENO_MARKER"
  exec strace -qq -o /dev/null -e inject=unlinkat:error=ENOTEMPTY:when=1 "$real_py" "$@"
fi
exec "$real_py" "$@"
PIN_ENO_PY
    chmod +x "$TEST_ENV_DIR/bin/python3"
    pin_eno_ok=true
    PIN_ENO_MARKER="$pin_eno_marker" \
      run_test_case "Quarantine And Restore Pin Session Identity (Retire unlinkat ENOTEMPTY Restores Meta)" 1 "pin_ret_eno.log" \
        --restore 2026-04-02_00-00-01 || pin_eno_ok=false
    rm -f "$TEST_ENV_DIR/bin/python3"
    if [[ "$pin_eno_ok" != true || ! -e "$pin_eno_marker" ]] \
       || ! grep -qx 'eno-payload' "$pin_eno_dest/item.txt" \
       || [[ ! -d "$pin_eno_sess" ]] \
       || ! cmp -s "$pin_eno_sess/quarantine.meta" "$TEST_ENV_DIR/pin_eno_meta.before" \
       || [[ "$(stat -c '%i' "$pin_eno_sess/quarantine.meta")" != "$pin_eno_ino" ]] \
       || ! grep -qx 'held-eno' "$pin_eno_sess/.hold" \
       || [[ -n "$(find "$pin_qbase" -maxdepth 1 -name '.restore-meta.*' -print -quit)" ]] \
       || grep -qF 'Restoration complete!' "$TEST_ENV_DIR/pin_ret_eno.log"; then
      echo -e "${RED}FAIL: ENOTEMPTY on retire unlinkat(AT_REMOVEDIR) did not restore quarantine.meta and .hold.${NC}"
      cat "$TEST_ENV_DIR/pin_ret_eno.log" 2>/dev/null || true
      exit 1
    fi
  else
    rm -rf "$pin_strace_probe"
  fi
fi

# (c3) No-Python fallback retirement: late file arriving after final find scan
# prevents rmdir and preserves both the new file and quarantine.meta (and .hold).
setup_mock_env
pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
pin_fb_sess="$pin_qbase/2026-04-02_00-00-02"
pin_fb_dest="$MOCK_HOME/.cache/pin_fb_dest"
mkdir -p "$pin_fb_sess/0_Fb"
printf 'fb-payload\n' > "$pin_fb_sess/0_Fb/item.txt"
printf 'full|0_Fb|%s|false|%s|%s\n' "$pin_fb_dest" "$(id -u)" "$(id -g)" > "$pin_fb_sess/quarantine.meta"
printf 'held-fb\n' > "$pin_fb_sess/.hold"
cp -- "$pin_fb_sess/quarantine.meta" "$TEST_ENV_DIR/pin_fb_meta.before"
pin_fb_meta_ino=$(stat -c '%i' -- "$pin_fb_sess/quarantine.meta")
pin_fb_hold_ino=$(stat -c '%i' -- "$pin_fb_sess/.hold")
cat > "$TEST_ENV_DIR/pin_hide_py.env" <<'PIN_HIDE_PY'
command() {
  if [[ "$*" == "-v python3" ]]; then return 1; fi
  builtin command "$@"
}
python3() { return 127; }
PIN_HIDE_PY
pin_fb_marker="$TEST_ENV_DIR/pin_fb_dropped"
rm -f "$pin_fb_marker"
cat > "$TEST_ENV_DIR/bin/find" <<'PIN_FB_FIND'
#!/usr/bin/env bash
real_find=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v find)
"$real_find" "$@" || exit $?
if [[ "${1:-}" == /proc/self/fd/*/. && "$*" == *"-mindepth 1 -maxdepth 1 ! -name quarantine.meta"*"-printf %f\0 -quit"* && ! -e "$PIN_FB_MARKER" ]]; then
  : > "$PIN_FB_MARKER"
  printf 'fb-late-precious\n' > "$PIN_FB_SESS/fb_late.txt"
fi
PIN_FB_FIND
chmod +x "$TEST_ENV_DIR/bin/find"
pin_fb_ok=true
BASH_ENV="$TEST_ENV_DIR/pin_hide_py.env" PIN_FB_SESS="$pin_fb_sess" PIN_FB_MARKER="$pin_fb_marker" \
  run_test_case "Quarantine And Restore Pin Session Identity (No-Python Fallback Late File)" 1 "pin_ret_fb.log" \
    --restore 2026-04-02_00-00-02 || pin_fb_ok=false
rm -f "$TEST_ENV_DIR/bin/find" "$TEST_ENV_DIR/pin_hide_py.env"
if [[ "$pin_fb_ok" != true || ! -e "$pin_fb_marker" ]] \
   || ! grep -qx 'fb-payload' "$pin_fb_dest/item.txt" \
   || [[ ! -d "$pin_fb_sess" ]] \
   || ! grep -qx 'fb-late-precious' "$pin_fb_sess/fb_late.txt" \
   || ! cmp -s "$pin_fb_sess/quarantine.meta" "$TEST_ENV_DIR/pin_fb_meta.before" \
   || [[ "$(stat -c '%i' -- "$pin_fb_sess/quarantine.meta")" != "$pin_fb_meta_ino" ]] \
   || ! grep -qx 'held-fb' "$pin_fb_sess/.hold" \
   || [[ "$(stat -c '%i' -- "$pin_fb_sess/.hold")" != "$pin_fb_hold_ino" ]] \
   || [[ -n "$(find "$pin_qbase" -maxdepth 1 -name '.restore-meta.*' -print -quit)" ]] \
   || ! grep -qF 'Unrecorded quarantine payload remains' "$TEST_ENV_DIR/pin_ret_fb.log" \
   || grep -qF 'Restoration complete!' "$TEST_ENV_DIR/pin_ret_fb.log"; then
  echo -e "${RED}FAIL: no-Python fallback retirement did not preserve late file and quarantine.meta.${NC}"
  cat "$TEST_ENV_DIR/pin_ret_fb.log" 2>/dev/null || true
  exit 1
fi

# (c4) Session replaced by a different directory holding only copied
# quarantine.meta right before retirement: leave the replacement base entry and
# both metadata files intact.
setup_mock_env
pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
pin_swap_sess="$pin_qbase/2026-04-02_00-00-03"
pin_swap_dest="$MOCK_HOME/.cache/pin_swap_dest"
mkdir -p "$pin_swap_sess/0_Swap"
printf 'swap-payload\n' > "$pin_swap_sess/0_Swap/item.txt"
printf 'full|0_Swap|%s|false|%s|%s\n' "$pin_swap_dest" "$(id -u)" "$(id -g)" > "$pin_swap_sess/quarantine.meta"
cp -- "$pin_swap_sess/quarantine.meta" "$TEST_ENV_DIR/pin_swap_meta.before"
pin_swap_marker="$TEST_ENV_DIR/pin_ret_swapped"
rm -f "$pin_swap_marker"
cat > "$TEST_ENV_DIR/bin/find" <<'PIN_SWAP_FIND'
#!/usr/bin/env bash
real_find=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v find)
"$real_find" "$@" || exit $?
if [[ "${1:-}" == "$PIN_SWAP_SESS" && "$*" == *"-mindepth 1 -maxdepth 1 ! -name quarantine.meta"*"-print -quit"* && ! -e "$PIN_SWAP_MARKER" ]]; then
  : > "$PIN_SWAP_MARKER"
  /usr/bin/mv -T -- "$PIN_SWAP_SESS" "${PIN_SWAP_SESS}.aside"
  mkdir -m 700 -- "$PIN_SWAP_SESS"
  cp -- "${PIN_SWAP_SESS}.aside/quarantine.meta" "$PIN_SWAP_SESS/quarantine.meta"
fi
PIN_SWAP_FIND
chmod +x "$TEST_ENV_DIR/bin/find"
pin_swap_ok=true
PIN_SWAP_SESS="$pin_swap_sess" PIN_SWAP_MARKER="$pin_swap_marker" \
  run_test_case "Quarantine And Restore Pin Session Identity (Retire Refuses Swapped Directory)" 1 "pin_ret_swap.log" \
    --restore 2026-04-02_00-00-03 || pin_swap_ok=false
rm -f "$TEST_ENV_DIR/bin/find"
if [[ "$pin_swap_ok" != true || ! -e "$pin_swap_marker" ]] \
   || ! grep -qx 'swap-payload' "$pin_swap_dest/item.txt" \
   || [[ ! -d "$pin_swap_sess" ]] \
   || ! cmp -s "$pin_swap_sess/quarantine.meta" "$TEST_ENV_DIR/pin_swap_meta.before" \
   || [[ ! -d "${pin_swap_sess}.aside" ]] \
   || ! cmp -s "${pin_swap_sess}.aside/quarantine.meta" "$TEST_ENV_DIR/pin_swap_meta.before" \
   || grep -qF 'Restoration complete!' "$TEST_ENV_DIR/pin_ret_swap.log"; then
  echo -e "${RED}FAIL: session retirement removed or altered a replacement directory holding copied metadata.${NC}"
  cat "$TEST_ENV_DIR/pin_ret_swap.log" 2>/dev/null || true
  exit 1
fi

# (d1a) D1: Swapping the quarantine base between scratch mktemp and writing the
# metadata must never truncate quarantine.meta to 0 bytes or write into the
# replacement base directory.
setup_mock_env
pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
pin_d1a_src="$MOCK_HOME/.cache/pin_d1a_src"
mkdir -p "$pin_d1a_src"
printf 'd1a-secret\n' > "$pin_d1a_src/item.txt"
cat > "$TEST_ENV_DIR/pin_d1a.conf" <<'EOF'
safe|Pin D1A|$HOME/.cache/pin_d1a_src|D1 base swap after mktemp|0||
EOF
pin_d1a_marker="$TEST_ENV_DIR/pin_d1a_swapped"
rm -f "$pin_d1a_marker"
cat > "$TEST_ENV_DIR/bin/mktemp" <<'PIN_D1A_MKTEMP'
#!/usr/bin/env bash
real_mktemp=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mktemp)
out=$("$real_mktemp" "$@") || exit $?
if [[ "${!#}" == */.restore-meta.XXXXXX && ! -e "$PIN_D1A_MARKER" ]]; then
  : > "$PIN_D1A_MARKER"
  /usr/bin/mv -T -- "$PIN_D1A_BASE" "${PIN_D1A_BASE}.aside"
  mkdir -m 700 -- "$PIN_D1A_BASE"
fi
printf '%s\n' "$out"
PIN_D1A_MKTEMP
chmod +x "$TEST_ENV_DIR/bin/mktemp"
pin_d1a_ok=true
PIN_D1A_BASE="$pin_qbase" PIN_D1A_MARKER="$pin_d1a_marker" \
  run_test_case "Quarantine And Restore Pin Session Identity (D1 Base Swap Between mktemp And Write)" 0 "pin_d1a.log" \
    --config "$TEST_ENV_DIR/pin_d1a.conf" --clean --trash --force || pin_d1a_ok=false
rm -f "$TEST_ENV_DIR/bin/mktemp"
pin_d1a_sess=$(find "${pin_qbase}.aside" -mindepth 1 -maxdepth 1 -type d -print -quit 2>/dev/null || true)
if [[ "$pin_d1a_ok" != true || ! -e "$pin_d1a_marker" || -z "$pin_d1a_sess" ]] \
   || [[ ! -s "$pin_d1a_sess/quarantine.meta" ]] \
   || ! grep -q '^full|0_Pin_D1A|' "$pin_d1a_sess/quarantine.meta" \
   || ! grep -qx 'd1a-secret' "$pin_d1a_sess/0_Pin_D1A/item.txt" \
   || [[ -n "$(find "$pin_qbase" -mindepth 1 -print -quit 2>/dev/null)" ]] \
   || [[ -n "$(find "${pin_qbase}.aside" -maxdepth 1 -name '.restore-meta.*' -print -quit 2>/dev/null)" ]]; then
  echo -e "${RED}FAIL: base swap between scratch mktemp and write truncated quarantine.meta or wrote into replacement base.${NC}"
  cat "$TEST_ENV_DIR/pin_d1a.log" 2>/dev/null || true
  exit 1
fi

# (d1b) D1: Swapping the scratch file inside pinned base fd for a 0-byte decoy
# inode before replace-meta must be refused by replace-meta's (st_dev, st_ino) check.
setup_mock_env
pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
pin_d1b_src="$MOCK_HOME/.cache/pin_d1b_src"
mkdir -p "$pin_d1b_src"
printf 'd1b-secret\n' > "$pin_d1b_src/item.txt"
cat > "$TEST_ENV_DIR/pin_d1b.conf" <<'EOF'
safe|Pin D1B|$HOME/.cache/pin_d1b_src|D1 replace-meta inode check|0||
EOF
pin_d1b_marker="$TEST_ENV_DIR/pin_d1b_swapped"
rm -f "$pin_d1b_marker"
cat > "$TEST_ENV_DIR/bin/python3" <<'PIN_D1B_PY'
#!/usr/bin/env bash
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
if [[ "${@: -7:1}" == "replace-meta" && ! -e "$PIN_D1B_MARKER" ]]; then
  : > "$PIN_D1B_MARKER"
  src_p="${@: -2:1}"
  tmp_leaf="${src_p##*/}"
  : > "$PIN_D1B_BASE/.d1b-decoy"
  /usr/bin/mv -fT -- "$PIN_D1B_BASE/.d1b-decoy" "$PIN_D1B_BASE/$tmp_leaf"
fi
exec "$real_py" "$@"
PIN_D1B_PY
chmod +x "$TEST_ENV_DIR/bin/python3"
pin_d1b_ok=true
PIN_D1B_BASE="$pin_qbase" PIN_D1B_MARKER="$pin_d1b_marker" \
  run_test_case "Quarantine And Restore Pin Session Identity (D1 replace-meta Rejects Swapped Scratch Inode)" 1 "pin_d1b.log" \
    --config "$TEST_ENV_DIR/pin_d1b.conf" --clean --trash --force || pin_d1b_ok=false
rm -f "$TEST_ENV_DIR/bin/python3"
pin_d1b_sess=$(find "$pin_qbase" -mindepth 1 -maxdepth 1 -type d -print -quit 2>/dev/null || true)
if [[ "$pin_d1b_ok" != true || ! -e "$pin_d1b_marker" || -z "$pin_d1b_sess" ]] \
   || [[ ! -s "$pin_d1b_sess/quarantine.meta" ]] \
   || ! grep -q '^pending-full|0_Pin_D1B|' "$pin_d1b_sess/quarantine.meta" \
   || ! grep -qF 'Could not finalize recovery mappings' "$TEST_ENV_DIR/pin_d1b.log" \
   || [[ -n "$(find "$pin_qbase" -maxdepth 1 -name '.restore-meta.*' -print -quit 2>/dev/null)" ]]; then
  echo -e "${RED}FAIL: replace-meta published a swapped 0-byte scratch file instead of preserving quarantine.meta.${NC}"
  cat "$TEST_ENV_DIR/pin_d1b.log" 2>/dev/null || true
  exit 1
fi

# (d2a) D2+S2: No-Python retirement fallback with quarantine base swapped after
# stashing restores quarantine.meta and .hold through pinned fds into the
# original session and leaves the replacement base untouched.
setup_mock_env
pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
pin_d2a_sess="$pin_qbase/2026-04-03_00-00-01"
pin_d2a_dest="$MOCK_HOME/.cache/pin_d2a_dest"
mkdir -p "$pin_d2a_sess/0_D2a"
printf 'd2a-payload\n' > "$pin_d2a_sess/0_D2a/item.txt"
printf 'full|0_D2a|%s|false|%s|%s\n' "$pin_d2a_dest" "$(id -u)" "$(id -g)" > "$pin_d2a_sess/quarantine.meta"
printf 'held-d2a\n' > "$pin_d2a_sess/.hold"
cp -- "$pin_d2a_sess/quarantine.meta" "$TEST_ENV_DIR/pin_d2a_meta.before"
pin_d2a_meta_ino=$(stat -c '%i' -- "$pin_d2a_sess/quarantine.meta")
pin_d2a_hold_ino=$(stat -c '%i' -- "$pin_d2a_sess/.hold")
cat > "$TEST_ENV_DIR/pin_d2_hide_py.env" <<'PIN_D2_HIDE_PY'
command() {
  if [[ "$*" == "-v python3" ]]; then return 1; fi
  builtin command "$@"
}
python3() { return 127; }
PIN_D2_HIDE_PY
pin_d2a_marker="$TEST_ENV_DIR/pin_d2a_swapped"
rm -f "$pin_d2a_marker"
cat > "$TEST_ENV_DIR/bin/mv" <<'PIN_D2A_MV'
#!/usr/bin/env bash
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
"$real_mv" "$@" || exit $?
if [[ "${@: -2:1}" == /proc/self/fd/*/.hold && "${!#}" == /proc/self/fd/*/.restore-meta.* && ! -e "$PIN_D2A_MARKER" ]]; then
  : > "$PIN_D2A_MARKER"
  /usr/bin/mv -T -- "$PIN_D2A_BASE" "${PIN_D2A_BASE}.aside"
  mkdir -m 700 -- "$PIN_D2A_BASE"
fi
PIN_D2A_MV
chmod +x "$TEST_ENV_DIR/bin/mv"
pin_d2a_ok=true
BASH_ENV="$TEST_ENV_DIR/pin_d2_hide_py.env" PIN_D2A_BASE="$pin_qbase" PIN_D2A_MARKER="$pin_d2a_marker" \
  run_test_case "Quarantine And Restore Pin Session Identity (D2 Fallback Base Swap After Stash)" 1 "pin_d2a.log" \
    --restore 2026-04-03_00-00-01 || pin_d2a_ok=false
rm -f "$TEST_ENV_DIR/bin/mv"
pin_d2a_orig="${pin_qbase}.aside/2026-04-03_00-00-01"
if [[ "$pin_d2a_ok" != true || ! -e "$pin_d2a_marker" ]] \
   || ! grep -qx 'd2a-payload' "$pin_d2a_dest/item.txt" \
   || [[ ! -d "$pin_d2a_orig" ]] \
   || ! cmp -s "$pin_d2a_orig/quarantine.meta" "$TEST_ENV_DIR/pin_d2a_meta.before" \
   || [[ "$(stat -c '%i' -- "$pin_d2a_orig/quarantine.meta")" != "$pin_d2a_meta_ino" ]] \
   || ! grep -qx 'held-d2a' "$pin_d2a_orig/.hold" \
   || [[ "$(stat -c '%i' -- "$pin_d2a_orig/.hold")" != "$pin_d2a_hold_ino" ]] \
   || [[ -n "$(find "$pin_qbase" -mindepth 1 -print -quit 2>/dev/null)" ]] \
   || [[ -n "$(find "${pin_qbase}.aside" -maxdepth 1 -name '.restore-meta.*' -print -quit 2>/dev/null)" ]] \
   || ! grep -qF 'changed before retirement' "$TEST_ENV_DIR/pin_d2a.log"; then
  echo -e "${RED}FAIL: no-Python retirement fallback lost metadata or touched replacement base on base swap.${NC}"
  cat "$TEST_ENV_DIR/pin_d2a.log" 2>/dev/null || true
  exit 1
fi

# (d2b) D2+S2: No-Python retirement fallback hit by SIGTERM after stashing and
# before rmdir restores quarantine.meta and .hold into the pinned session.
setup_mock_env
pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
pin_d2b_sess="$pin_qbase/2026-04-03_00-00-02"
pin_d2b_dest="$MOCK_HOME/.cache/pin_d2b_dest"
mkdir -p "$pin_d2b_sess/0_D2b"
printf 'd2b-payload\n' > "$pin_d2b_sess/0_D2b/item.txt"
printf 'full|0_D2b|%s|false|%s|%s\n' "$pin_d2b_dest" "$(id -u)" "$(id -g)" > "$pin_d2b_sess/quarantine.meta"
printf 'held-d2b\n' > "$pin_d2b_sess/.hold"
cp -- "$pin_d2b_sess/quarantine.meta" "$TEST_ENV_DIR/pin_d2b_meta.before"
pin_d2b_meta_ino=$(stat -c '%i' -- "$pin_d2b_sess/quarantine.meta")
pin_d2b_hold_ino=$(stat -c '%i' -- "$pin_d2b_sess/.hold")
cat > "$TEST_ENV_DIR/pin_d2_hide_py.env" <<'PIN_D2_HIDE_PY2'
command() {
  if [[ "$*" == "-v python3" ]]; then return 1; fi
  builtin command "$@"
}
python3() { return 127; }
PIN_D2_HIDE_PY2
pin_d2b_marker="$TEST_ENV_DIR/pin_d2b_signaled"
rm -f "$pin_d2b_marker"
cat > "$TEST_ENV_DIR/bin/rmdir" <<'PIN_D2B_RMDIR'
#!/usr/bin/env bash
if [[ "${!#}" == /proc/self/fd/*/2026-04-03_00-00-02 && ! -e "$PIN_D2B_MARKER" ]]; then
  : > "$PIN_D2B_MARKER"
  kill -TERM "$PPID"
  exit 143
fi
real_rmdir=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v rmdir)
exec "$real_rmdir" "$@"
PIN_D2B_RMDIR
chmod +x "$TEST_ENV_DIR/bin/rmdir"
pin_d2b_ok=true
BASH_ENV="$TEST_ENV_DIR/pin_d2_hide_py.env" PIN_D2B_MARKER="$pin_d2b_marker" \
  run_test_case "Quarantine And Restore Pin Session Identity (D2 Fallback SIGTERM Restores Meta)" 1 "pin_d2b.log" \
    --restore 2026-04-03_00-00-02 || pin_d2b_ok=false
rm -f "$TEST_ENV_DIR/bin/rmdir" "$TEST_ENV_DIR/pin_d2_hide_py.env"
if [[ "$pin_d2b_ok" != true || ! -e "$pin_d2b_marker" ]] \
   || ! grep -qx 'd2b-payload' "$pin_d2b_dest/item.txt" \
   || [[ ! -d "$pin_d2b_sess" ]] \
   || ! cmp -s "$pin_d2b_sess/quarantine.meta" "$TEST_ENV_DIR/pin_d2b_meta.before" \
   || [[ "$(stat -c '%i' -- "$pin_d2b_sess/quarantine.meta")" != "$pin_d2b_meta_ino" ]] \
   || ! grep -qx 'held-d2b' "$pin_d2b_sess/.hold" \
   || [[ "$(stat -c '%i' -- "$pin_d2b_sess/.hold")" != "$pin_d2b_hold_ino" ]] \
   || [[ -n "$(find "$pin_qbase" -maxdepth 1 -name '.restore-meta.*' -print -quit 2>/dev/null)" ]]; then
  echo -e "${RED}FAIL: SIGTERM during no-Python retirement fallback did not restore quarantine.meta and .hold.${NC}"
  cat "$TEST_ENV_DIR/pin_d2b.log" 2>/dev/null || true
  exit 1
fi

# (d3a) D3: Python retire-session without renameat2(RENAME_NOREPLACE) moves the
# original inodes via O_EXCL + os.replace (never into RAM/unlink), preserving
# both inodes on rmdir failure.
setup_mock_env
pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
pin_d3a_sess="$pin_qbase/2026-04-03_00-00-03"
pin_d3a_dest="$MOCK_HOME/.cache/pin_d3a_dest"
mkdir -p "$pin_d3a_sess/0_D3a"
printf 'd3a-payload\n' > "$pin_d3a_sess/0_D3a/item.txt"
printf 'full|0_D3a|%s|false|%s|%s\n' "$pin_d3a_dest" "$(id -u)" "$(id -g)" > "$pin_d3a_sess/quarantine.meta"
printf 'held-d3a\n' > "$pin_d3a_sess/.hold"
cp -- "$pin_d3a_sess/quarantine.meta" "$TEST_ENV_DIR/pin_d3a_meta.before"
pin_d3a_meta_ino=$(stat -c '%i' -- "$pin_d3a_sess/quarantine.meta")
pin_d3a_hold_ino=$(stat -c '%i' -- "$pin_d3a_sess/.hold")
pin_d3a_marker="$TEST_ENV_DIR/pin_d3a_hooked"
rm -f "$pin_d3a_marker"
cat > "$TEST_ENV_DIR/bin/python3" <<'PIN_D3A_PY'
#!/usr/bin/env bash
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
if [[ "${1:-}" == "-IBS" && "${2:-}" == "-c" && "${@: -4:1}" == "retire-session" && "${!#}" == "2026-04-03_00-00-03" && ! -e "$PIN_D3A_MARKER" ]]; then
  : > "$PIN_D3A_MARKER"
  shim='import ctypes as _c, errno as _e, os as _o
class _NoR2CDLL:
  def __init__(self, *a, **k):
    def _enosys(*args):
      _c.set_errno(_e.ENOSYS)
      return -1
    self.renameat2 = _enosys
    self.syscall = _enosys
_c.CDLL = _NoR2CDLL
def _fail_rmdir(p, *a, **k):
  raise OSError(_e.ENOTEMPTY, "Directory not empty")
_o.rmdir = _fail_rmdir'
  exec "$real_py" "$1" "$2" "$shim"$'\n'"$3" "${@:4}"
fi
exec "$real_py" "$@"
PIN_D3A_PY
chmod +x "$TEST_ENV_DIR/bin/python3"
pin_d3a_ok=true
PIN_D3A_MARKER="$pin_d3a_marker" \
  run_test_case "Quarantine And Restore Pin Session Identity (D3 Retire Without renameat2 Keeps Inodes)" 1 "pin_d3a.log" \
    --restore 2026-04-03_00-00-03 || pin_d3a_ok=false
rm -f "$TEST_ENV_DIR/bin/python3"
if [[ "$pin_d3a_ok" != true || ! -e "$pin_d3a_marker" ]] \
   || ! grep -qx 'd3a-payload' "$pin_d3a_dest/item.txt" \
   || [[ ! -d "$pin_d3a_sess" ]] \
   || ! cmp -s "$pin_d3a_sess/quarantine.meta" "$TEST_ENV_DIR/pin_d3a_meta.before" \
   || [[ "$(stat -c '%i' -- "$pin_d3a_sess/quarantine.meta")" != "$pin_d3a_meta_ino" ]] \
   || ! grep -qx 'held-d3a' "$pin_d3a_sess/.hold" \
   || [[ "$(stat -c '%i' -- "$pin_d3a_sess/.hold")" != "$pin_d3a_hold_ino" ]] \
   || [[ -n "$(find "$pin_qbase" -maxdepth 1 -name '.restore-meta.*' -print -quit 2>/dev/null)" ]]; then
  echo -e "${RED}FAIL: retire-session without renameat2 did not preserve original metadata/hold inodes on disk.${NC}"
  cat "$TEST_ENV_DIR/pin_d3a.log" 2>/dev/null || true
  exit 1
fi

# (d3b) D3: restore_stashed never unlinks the stashed original on EEXIST and
# restores quarantine.meta before .hold.
setup_mock_env
pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
pin_d3b_sess="$pin_qbase/2026-04-03_00-00-04"
pin_d3b_dest="$MOCK_HOME/.cache/pin_d3b_dest"
mkdir -p "$pin_d3b_sess/0_D3b"
printf 'd3b-payload\n' > "$pin_d3b_sess/0_D3b/item.txt"
printf 'full|0_D3b|%s|false|%s|%s\n' "$pin_d3b_dest" "$(id -u)" "$(id -g)" > "$pin_d3b_sess/quarantine.meta"
printf 'held-d3b\n' > "$pin_d3b_sess/.hold"
cp -- "$pin_d3b_sess/quarantine.meta" "$TEST_ENV_DIR/pin_d3b_meta.before"
pin_d3b_meta_ino=$(stat -c '%i' -- "$pin_d3b_sess/quarantine.meta")
pin_d3b_marker="$TEST_ENV_DIR/pin_d3b_hooked"
pin_d3b_order="$TEST_ENV_DIR/pin_d3b_order.log"
rm -f "$pin_d3b_marker" "$pin_d3b_order"
cat > "$TEST_ENV_DIR/bin/python3" <<'PIN_D3B_PY'
#!/usr/bin/env bash
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
if [[ "${1:-}" == "-IBS" && "${2:-}" == "-c" && "${@: -4:1}" == "retire-session" && "${!#}" == "2026-04-03_00-00-04" && ! -e "$PIN_D3B_MARKER" ]]; then
  : > "$PIN_D3B_MARKER"
  shim='import ctypes as _c, errno as _e, os as _o
_order_log = _o.environ["PIN_D3B_ORDER"]
def _rec(name):
  with open(_order_log, "ab") as _f:
    _f.write((name if isinstance(name, bytes) else _o.fsencode(name)) + b"\n")
_orig_cdll = _c.CDLL
class _LogCDLL:
  def __init__(self, *a, **k):
    real = _orig_cdll(*a, **k)
    r2 = getattr(real, "renameat2", None)
    if r2 is not None:
      def _r2(ofd, op, nfd, np, flags):
        if ofd == 6 and nfd == 7:
          _rec(np)
        return r2(ofd, op, nfd, np, flags)
      self.renameat2 = _r2
      self._real_r2 = r2
    sc = getattr(real, "syscall", None)
    if sc is not None:
      def _sc(nr, ofd, op, nfd, np, flags):
        if ofd == 6 and nfd == 7:
          _rec(np)
        return sc(nr, ofd, op, nfd, np, flags)
      self.syscall = _sc
      self._real_sc = sc
  def __setattr__(self, k, v):
    object.__setattr__(self, k, v)
_c.CDLL = _LogCDLL
_orig_replace = _o.replace
def _log_replace(src, dst, *a, **k):
  if k.get("src_dir_fd") == 6 and k.get("dst_dir_fd") == 7:
    _rec(dst)
  return _orig_replace(src, dst, *a, **k)
_o.replace = _log_replace
def _rival_rmdir(p, *a, **k):
  rfd = _o.open(b"quarantine.meta", _o.O_WRONLY | _o.O_CREAT | _o.O_EXCL, 0o600, dir_fd=7)
  _o.write(rfd, b"# rival-meta\n")
  _o.close(rfd)
  raise OSError(_e.ENOTEMPTY, "Directory not empty")
_o.rmdir = _rival_rmdir'
  exec "$real_py" "$1" "$2" "$shim"$'\n'"$3" "${@:4}"
fi
exec "$real_py" "$@"
PIN_D3B_PY
chmod +x "$TEST_ENV_DIR/bin/python3"
pin_d3b_ok=true
PIN_D3B_MARKER="$pin_d3b_marker" PIN_D3B_ORDER="$pin_d3b_order" \
  run_test_case "Quarantine And Restore Pin Session Identity (D3 Restore Order And EEXIST Preserves Stash)" 1 "pin_d3b.log" \
    --restore 2026-04-03_00-00-04 || pin_d3b_ok=false
rm -f "$TEST_ENV_DIR/bin/python3"
pin_d3b_stashed=$(find "$pin_qbase" -maxdepth 1 -name '.restore-meta.*' -print -quit 2>/dev/null || true)
pin_d3b_order_txt=$(cat "$pin_d3b_order" 2>/dev/null || true)
if [[ "$pin_d3b_ok" != true || ! -e "$pin_d3b_marker" || -z "$pin_d3b_stashed" ]] \
   || ! grep -qx '# rival-meta' "$pin_d3b_sess/quarantine.meta" \
   || ! grep -qx 'held-d3b' "$pin_d3b_sess/.hold" \
   || ! cmp -s "$pin_d3b_stashed" "$TEST_ENV_DIR/pin_d3b_meta.before" \
   || [[ "$(stat -c '%i' -- "$pin_d3b_stashed")" != "$pin_d3b_meta_ino" ]] \
   || [[ "$pin_d3b_order_txt" != $'quarantine.meta\n.hold' ]]; then
  echo -e "${RED}FAIL: restore_stashed unlinked stashed original on EEXIST or restored .hold before quarantine.meta.${NC}"
  cat "$TEST_ENV_DIR/pin_d3b.log" "$pin_d3b_order" 2>/dev/null || true
  exit 1
fi

# (d4a) D4 + surviving mutant: Python retire-session swaps the session entry for
# an empty decoy after stashing in BOTH timing windows:
#   Window 1 (before pre-rmdir lstat): decoy must survive (kills removing pre-rmdir check).
#   Window 2 (after pre-rmdir lstat, before os.rmdir): st_nlink != 0 must restore
#   stashed files into fd 7 and exit 4 (kills removing st_nlink == 0 check).
setup_mock_env
pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
pin_d4a1_sess="$pin_qbase/2026-04-04_00-00-01"
pin_d4a1_dest="$MOCK_HOME/.cache/pin_d4a1_dest"
mkdir -p "$pin_d4a1_sess/0_D4a1"
printf 'd4a1-payload\n' > "$pin_d4a1_sess/0_D4a1/item.txt"
printf 'full|0_D4a1|%s|false|%s|%s\n' "$pin_d4a1_dest" "$(id -u)" "$(id -g)" > "$pin_d4a1_sess/quarantine.meta"
printf 'held-d4a1\n' > "$pin_d4a1_sess/.hold"
cp -- "$pin_d4a1_sess/quarantine.meta" "$TEST_ENV_DIR/pin_d4a1_meta.before"
pin_d4a1_meta_ino=$(stat -c '%i' -- "$pin_d4a1_sess/quarantine.meta")
pin_d4a1_hold_ino=$(stat -c '%i' -- "$pin_d4a1_sess/.hold")
pin_d4a1_decoy_ino_file="$TEST_ENV_DIR/pin_d4a1_decoy.ino"
pin_d4a1_marker="$TEST_ENV_DIR/pin_d4a1_swapped"
rm -f "$pin_d4a1_decoy_ino_file" "$pin_d4a1_marker"
cat > "$TEST_ENV_DIR/bin/python3" <<'PIN_D4A1_PY'
#!/usr/bin/env bash
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
if [[ "${1:-}" == "-IBS" && "${2:-}" == "-c" && "${@: -4:1}" == "retire-session" && "${!#}" == "2026-04-04_00-00-01" && ! -e "$PIN_D4A1_MARKER" ]]; then
  : > "$PIN_D4A1_MARKER"
  shim='import os as _o
_orig_lstat = _o.lstat
_stash_seen = [0]
_swapped = [False]
def _hook_lstat(p, *a, **k):
  res = _orig_lstat(p, *a, **k)
  if not _swapped[0] and k.get("dir_fd") == 6 and isinstance(p, bytes) and p.startswith(b".restore-meta."):
    _stash_seen[0] += 1
    if _stash_seen[0] == 2:
      _swapped[0] = True
      sess = _o.environ["PIN_D4A1_SESS"]
      _o.rename(sess, sess + ".aside")
      _o.mkdir(sess, 0o700)
      with open(_o.environ["PIN_D4A1_DECOY_INO"], "w") as _f:
        _f.write(str(_orig_lstat(sess).st_ino))
  return res
_o.lstat = _hook_lstat'
  exec "$real_py" "$1" "$2" "$shim"$'\n'"$3" "${@:4}"
fi
exec "$real_py" "$@"
PIN_D4A1_PY
chmod +x "$TEST_ENV_DIR/bin/python3"
pin_d4a1_ok=true
PIN_D4A1_SESS="$pin_d4a1_sess" PIN_D4A1_DECOY_INO="$pin_d4a1_decoy_ino_file" PIN_D4A1_MARKER="$pin_d4a1_marker" \
  run_test_case "Quarantine And Restore Pin Session Identity (D4 Python Pre-rmdir Decoy Swap)" 1 "pin_d4a1.log" \
    --restore 2026-04-04_00-00-01 || pin_d4a1_ok=false
rm -f "$TEST_ENV_DIR/bin/python3"
pin_d4a1_decoy_ino=$(cat "$pin_d4a1_decoy_ino_file" 2>/dev/null || true)
if [[ "$pin_d4a1_ok" != true || ! -e "$pin_d4a1_marker" || -z "$pin_d4a1_decoy_ino" ]] \
   || ! grep -qx 'd4a1-payload' "$pin_d4a1_dest/item.txt" \
   || [[ ! -d "$pin_d4a1_sess" ]] \
   || [[ "$(stat -c '%i' -- "$pin_d4a1_sess")" != "$pin_d4a1_decoy_ino" ]] \
   || [[ ! -d "${pin_d4a1_sess}.aside" ]] \
   || ! cmp -s "${pin_d4a1_sess}.aside/quarantine.meta" "$TEST_ENV_DIR/pin_d4a1_meta.before" \
   || [[ "$(stat -c '%i' -- "${pin_d4a1_sess}.aside/quarantine.meta")" != "$pin_d4a1_meta_ino" ]] \
   || ! grep -qx 'held-d4a1' "${pin_d4a1_sess}.aside/.hold" \
   || [[ "$(stat -c '%i' -- "${pin_d4a1_sess}.aside/.hold")" != "$pin_d4a1_hold_ino" ]] \
   || [[ -n "$(find "$pin_qbase" -maxdepth 1 -name '.restore-meta.*' -print -quit 2>/dev/null)" ]] \
   || ! grep -qF 'changed before retirement' "$TEST_ENV_DIR/pin_d4a1.log"; then
  echo -e "${RED}FAIL: Python retire-session removed the empty decoy or lost metadata on pre-rmdir swap.${NC}"
  cat "$TEST_ENV_DIR/pin_d4a1.log" 2>/dev/null || true
  exit 1
fi

setup_mock_env
pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
pin_d4a2_sess="$pin_qbase/2026-04-04_00-00-02"
pin_d4a2_dest="$MOCK_HOME/.cache/pin_d4a2_dest"
mkdir -p "$pin_d4a2_sess/0_D4a2"
printf 'd4a2-payload\n' > "$pin_d4a2_sess/0_D4a2/item.txt"
printf 'full|0_D4a2|%s|false|%s|%s\n' "$pin_d4a2_dest" "$(id -u)" "$(id -g)" > "$pin_d4a2_sess/quarantine.meta"
printf 'held-d4a2\n' > "$pin_d4a2_sess/.hold"
cp -- "$pin_d4a2_sess/quarantine.meta" "$TEST_ENV_DIR/pin_d4a2_meta.before"
pin_d4a2_meta_ino=$(stat -c '%i' -- "$pin_d4a2_sess/quarantine.meta")
pin_d4a2_hold_ino=$(stat -c '%i' -- "$pin_d4a2_sess/.hold")
pin_d4a2_marker="$TEST_ENV_DIR/pin_d4a2_swapped"
rm -f "$pin_d4a2_marker"
cat > "$TEST_ENV_DIR/bin/python3" <<'PIN_D4A2_PY'
#!/usr/bin/env bash
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
if [[ "${1:-}" == "-IBS" && "${2:-}" == "-c" && "${@: -4:1}" == "retire-session" && "${!#}" == "2026-04-04_00-00-02" && ! -e "$PIN_D4A2_MARKER" ]]; then
  : > "$PIN_D4A2_MARKER"
  shim='import os as _o
_orig_rmdir = _o.rmdir
_swapped = [False]
def _hook_rmdir(p, *a, **k):
  if not _swapped[0] and k.get("dir_fd") == 6:
    _swapped[0] = True
    sess = _o.environ["PIN_D4A2_SESS"]
    _o.rename(sess, sess + ".aside")
    _o.mkdir(sess, 0o700)
  return _orig_rmdir(p, *a, **k)
_o.rmdir = _hook_rmdir'
  exec "$real_py" "$1" "$2" "$shim"$'\n'"$3" "${@:4}"
fi
exec "$real_py" "$@"
PIN_D4A2_PY
chmod +x "$TEST_ENV_DIR/bin/python3"
pin_d4a2_ok=true
PIN_D4A2_SESS="$pin_d4a2_sess" PIN_D4A2_MARKER="$pin_d4a2_marker" \
  run_test_case "Quarantine And Restore Pin Session Identity (D4 Python Post-lstat Decoy Swap st_nlink Check)" 1 "pin_d4a2.log" \
    --restore 2026-04-04_00-00-02 || pin_d4a2_ok=false
rm -f "$TEST_ENV_DIR/bin/python3"
if [[ "$pin_d4a2_ok" != true || ! -e "$pin_d4a2_marker" ]] \
   || ! grep -qx 'd4a2-payload' "$pin_d4a2_dest/item.txt" \
   || [[ ! -d "${pin_d4a2_sess}.aside" ]] \
   || ! cmp -s "${pin_d4a2_sess}.aside/quarantine.meta" "$TEST_ENV_DIR/pin_d4a2_meta.before" \
   || [[ "$(stat -c '%i' -- "${pin_d4a2_sess}.aside/quarantine.meta")" != "$pin_d4a2_meta_ino" ]] \
   || ! grep -qx 'held-d4a2' "${pin_d4a2_sess}.aside/.hold" \
   || [[ "$(stat -c '%i' -- "${pin_d4a2_sess}.aside/.hold")" != "$pin_d4a2_hold_ino" ]] \
   || [[ -n "$(find "$pin_qbase" -maxdepth 1 -name '.restore-meta.*' -print -quit 2>/dev/null)" ]] \
   || ! grep -qF 'changed before retirement' "$TEST_ENV_DIR/pin_d4a2.log"; then
  echo -e "${RED}FAIL: Python retire-session discarded stashed metadata when rmdir removed a decoy instead of fd 7.${NC}"
  cat "$TEST_ENV_DIR/pin_d4a2.log" 2>/dev/null || true
  exit 1
fi

# (d4b) D4: No-Python retirement fallback decoy swap after stashing (Window 1
# before pre-rmdir stat check, and Window 2 right before rmdir testing st_nlink).
setup_mock_env
pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
pin_d4b1_sess="$pin_qbase/2026-04-04_00-00-03"
pin_d4b1_dest="$MOCK_HOME/.cache/pin_d4b1_dest"
mkdir -p "$pin_d4b1_sess/0_D4b1"
printf 'd4b1-payload\n' > "$pin_d4b1_sess/0_D4b1/item.txt"
printf 'full|0_D4b1|%s|false|%s|%s\n' "$pin_d4b1_dest" "$(id -u)" "$(id -g)" > "$pin_d4b1_sess/quarantine.meta"
printf 'held-d4b1\n' > "$pin_d4b1_sess/.hold"
cp -- "$pin_d4b1_sess/quarantine.meta" "$TEST_ENV_DIR/pin_d4b1_meta.before"
pin_d4b1_meta_ino=$(stat -c '%i' -- "$pin_d4b1_sess/quarantine.meta")
pin_d4b1_hold_ino=$(stat -c '%i' -- "$pin_d4b1_sess/.hold")
cat > "$TEST_ENV_DIR/pin_d4_hide_py.env" <<'PIN_D4_HIDE_PY'
command() {
  if [[ "$*" == "-v python3" ]]; then return 1; fi
  builtin command "$@"
}
python3() { return 127; }
PIN_D4_HIDE_PY
pin_d4b1_marker="$TEST_ENV_DIR/pin_d4b1_swapped"
pin_d4b1_decoy_ino_file="$TEST_ENV_DIR/pin_d4b1_decoy.ino"
rm -f "$pin_d4b1_marker" "$pin_d4b1_decoy_ino_file"
cat > "$TEST_ENV_DIR/bin/mv" <<'PIN_D4B1_MV'
#!/usr/bin/env bash
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
"$real_mv" "$@" || exit $?
if [[ "${@: -2:1}" == /proc/self/fd/*/.hold && "${!#}" == /proc/self/fd/*/.restore-meta.* && ! -e "$PIN_D4B1_MARKER" ]]; then
  : > "$PIN_D4B1_MARKER"
  /usr/bin/mv -T -- "$PIN_D4B1_SESS" "${PIN_D4B1_SESS}.aside"
  mkdir -m 700 -- "$PIN_D4B1_SESS"
  stat -c '%i' -- "$PIN_D4B1_SESS" > "$PIN_D4B1_DECOY_INO"
fi
PIN_D4B1_MV
chmod +x "$TEST_ENV_DIR/bin/mv"
pin_d4b1_ok=true
BASH_ENV="$TEST_ENV_DIR/pin_d4_hide_py.env" PIN_D4B1_SESS="$pin_d4b1_sess" \
  PIN_D4B1_DECOY_INO="$pin_d4b1_decoy_ino_file" PIN_D4B1_MARKER="$pin_d4b1_marker" \
  run_test_case "Quarantine And Restore Pin Session Identity (D4 Fallback Pre-rmdir Decoy Swap)" 1 "pin_d4b1.log" \
    --restore 2026-04-04_00-00-03 || pin_d4b1_ok=false
rm -f "$TEST_ENV_DIR/bin/mv"
pin_d4b1_decoy_ino=$(cat "$pin_d4b1_decoy_ino_file" 2>/dev/null || true)
if [[ "$pin_d4b1_ok" != true || ! -e "$pin_d4b1_marker" || -z "$pin_d4b1_decoy_ino" ]] \
   || [[ ! -d "$pin_d4b1_sess" ]] \
   || [[ "$(stat -c '%i' -- "$pin_d4b1_sess")" != "$pin_d4b1_decoy_ino" ]] \
   || ! cmp -s "${pin_d4b1_sess}.aside/quarantine.meta" "$TEST_ENV_DIR/pin_d4b1_meta.before" \
   || [[ "$(stat -c '%i' -- "${pin_d4b1_sess}.aside/quarantine.meta")" != "$pin_d4b1_meta_ino" ]] \
   || ! grep -qx 'held-d4b1' "${pin_d4b1_sess}.aside/.hold" \
   || [[ "$(stat -c '%i' -- "${pin_d4b1_sess}.aside/.hold")" != "$pin_d4b1_hold_ino" ]] \
   || ! grep -qF 'changed before retirement' "$TEST_ENV_DIR/pin_d4b1.log"; then
  echo -e "${RED}FAIL: no-Python fallback removed decoy or lost metadata on pre-rmdir decoy swap.${NC}"
  cat "$TEST_ENV_DIR/pin_d4b1.log" 2>/dev/null || true
  exit 1
fi

setup_mock_env
pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
pin_d4b2_sess="$pin_qbase/2026-04-04_00-00-04"
pin_d4b2_dest="$MOCK_HOME/.cache/pin_d4b2_dest"
mkdir -p "$pin_d4b2_sess/0_D4b2"
printf 'd4b2-payload\n' > "$pin_d4b2_sess/0_D4b2/item.txt"
printf 'full|0_D4b2|%s|false|%s|%s\n' "$pin_d4b2_dest" "$(id -u)" "$(id -g)" > "$pin_d4b2_sess/quarantine.meta"
printf 'held-d4b2\n' > "$pin_d4b2_sess/.hold"
cp -- "$pin_d4b2_sess/quarantine.meta" "$TEST_ENV_DIR/pin_d4b2_meta.before"
pin_d4b2_meta_ino=$(stat -c '%i' -- "$pin_d4b2_sess/quarantine.meta")
pin_d4b2_hold_ino=$(stat -c '%i' -- "$pin_d4b2_sess/.hold")
cat > "$TEST_ENV_DIR/pin_d4_hide_py.env" <<'PIN_D4_HIDE_PY2'
command() {
  if [[ "$*" == "-v python3" ]]; then return 1; fi
  builtin command "$@"
}
python3() { return 127; }
PIN_D4_HIDE_PY2
pin_d4b2_marker="$TEST_ENV_DIR/pin_d4b2_swapped"
rm -f "$pin_d4b2_marker"
cat > "$TEST_ENV_DIR/bin/rmdir" <<'PIN_D4B2_RMDIR'
#!/usr/bin/env bash
if [[ "${!#}" == /proc/self/fd/*/2026-04-04_00-00-04 && ! -e "$PIN_D4B2_MARKER" ]]; then
  : > "$PIN_D4B2_MARKER"
  /usr/bin/mv -T -- "$PIN_D4B2_SESS" "${PIN_D4B2_SESS}.aside"
  mkdir -m 700 -- "$PIN_D4B2_SESS"
fi
real_rmdir=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v rmdir)
exec "$real_rmdir" "$@"
PIN_D4B2_RMDIR
chmod +x "$TEST_ENV_DIR/bin/rmdir"
pin_d4b2_ok=true
BASH_ENV="$TEST_ENV_DIR/pin_d4_hide_py.env" PIN_D4B2_SESS="$pin_d4b2_sess" PIN_D4B2_MARKER="$pin_d4b2_marker" \
  run_test_case "Quarantine And Restore Pin Session Identity (D4 Fallback Post-check Decoy Swap st_nlink Check)" 1 "pin_d4b2.log" \
    --restore 2026-04-04_00-00-04 || pin_d4b2_ok=false
rm -f "$TEST_ENV_DIR/bin/rmdir" "$TEST_ENV_DIR/pin_d4_hide_py.env"
if [[ "$pin_d4b2_ok" != true || ! -e "$pin_d4b2_marker" ]] \
   || ! grep -qx 'd4b2-payload' "$pin_d4b2_dest/item.txt" \
   || [[ ! -d "${pin_d4b2_sess}.aside" ]] \
   || ! cmp -s "${pin_d4b2_sess}.aside/quarantine.meta" "$TEST_ENV_DIR/pin_d4b2_meta.before" \
   || [[ "$(stat -c '%i' -- "${pin_d4b2_sess}.aside/quarantine.meta")" != "$pin_d4b2_meta_ino" ]] \
   || ! grep -qx 'held-d4b2' "${pin_d4b2_sess}.aside/.hold" \
   || [[ "$(stat -c '%i' -- "${pin_d4b2_sess}.aside/.hold")" != "$pin_d4b2_hold_ino" ]] \
   || [[ -n "$(find "$pin_qbase" -maxdepth 1 -name '.restore-meta.*' -print -quit 2>/dev/null)" ]] \
   || ! grep -qF 'changed before retirement' "$TEST_ENV_DIR/pin_d4b2.log"; then
  echo -e "${RED}FAIL: no-Python fallback discarded stashed metadata when rmdir removed an empty decoy.${NC}"
  cat "$TEST_ENV_DIR/pin_d4b2.log" 2>/dev/null || true
  exit 1
fi

# (s1a) S1: Swapping the session directory for a new real directory BETWEEN the
# pre-check and the privileged payload mover must never let the replacement
# receive payload (privileged full and privileged aged quarantine).
if [[ "$EUID" -ne 0 ]]; then
  setup_mock_env
  pin_s1pq_src="$MOCK_HOME/.cache/pin_s1pq_src"
  mkdir -p "$pin_s1pq_src"
  printf 's1pq-secret\n' > "$pin_s1pq_src/keep.txt"
  chmod 000 "$pin_s1pq_src"
  cat > "$TEST_ENV_DIR/pin_s1pq.conf" <<'EOF'
safe|Pin S1PQ|$HOME/.cache/pin_s1pq_src|S1 privileged full quarantine swap before mover|0||
EOF
  pin_s1pq_marker="$TEST_ENV_DIR/pin_s1pq_swapped"
  pin_s1pq_sess_file="$TEST_ENV_DIR/pin_s1pq_sess"
  rm -f "$pin_s1pq_marker" "$pin_s1pq_sess_file"
  cat > "$TEST_ENV_DIR/pin_s1pq_before.sh" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "du" ]]; then chmod 755 "$pin_s1pq_src" 2>/dev/null || true; fi
if [[ "\${1:-}" == "python3" && "\$*" == *"# payload-move-noreplace"* && "\${@: -2:1}" == "$pin_s1pq_src" && ! -e "$pin_s1pq_marker" ]]; then
  : > "$pin_s1pq_marker"
  dest="\${!#}"
  sess="\${dest%/*}"
  printf '%s' "\$sess" > "$pin_s1pq_sess_file"
  /usr/bin/mv -T -- "\$sess" "\${sess}.aside"
  mkdir -m 700 -- "\$sess"
fi
EOF
  chmod +x "$TEST_ENV_DIR/pin_s1pq_before.sh"
  pin_s1pq_ok=true
  MOCK_SUDO_BEFORE="$TEST_ENV_DIR/pin_s1pq_before.sh" \
    run_test_case "Quarantine And Restore Pin Session Identity (S1 Privileged Full Quarantine Swap Before Mover)" 1 "pin_s1pq.log" \
      --config "$TEST_ENV_DIR/pin_s1pq.conf" --clean --trash --force || pin_s1pq_ok=false
  chmod 755 "$pin_s1pq_src" 2>/dev/null || true
  pin_s1pq_sess=$(cat "$pin_s1pq_sess_file" 2>/dev/null || true)
  if [[ "$pin_s1pq_ok" != true || ! -e "$pin_s1pq_marker" || -z "$pin_s1pq_sess" ]] \
     || ! grep -qx 's1pq-secret' "$pin_s1pq_src/keep.txt" \
     || [[ -e "$pin_s1pq_sess/0_Pin_S1PQ" ]] \
     || ! grep -q '^pending-full|0_Pin_S1PQ|' "${pin_s1pq_sess}.aside/quarantine.meta"; then
    echo -e "${RED}FAIL: privileged full quarantine mover placed payload into a replacement session swapped after pre-check.${NC}"
    cat "$TEST_ENV_DIR/pin_s1pq.log" 2>/dev/null || true
    exit 1
  fi

  setup_mock_env
  pin_s1pa_src="$MOCK_HOME/.cache/pin_s1pa_src"
  mkdir -p "$pin_s1pa_src/sub"
  printf 's1pa-secret\n' > "$pin_s1pa_src/sub/old.txt"
  touch -d '10 days ago' "$pin_s1pa_src/sub/old.txt"
  chmod 000 "$pin_s1pa_src"
  cat > "$TEST_ENV_DIR/pin_s1pa.conf" <<'EOF'
safe|Pin S1PA|$HOME/.cache/pin_s1pa_src|S1 privileged aged quarantine swap before mover|7||
EOF
  pin_s1pa_marker="$TEST_ENV_DIR/pin_s1pa_swapped"
  pin_s1pa_sess_file="$TEST_ENV_DIR/pin_s1pa_sess"
  rm -f "$pin_s1pa_marker" "$pin_s1pa_sess_file"
  cat > "$TEST_ENV_DIR/bin/python3" <<'PIN_S1PA_PY'
#!/usr/bin/env bash
if [[ "$*" == *"# payload-move-noreplace"* && "${@: -2:1}" == */pin_s1pa_src/sub/old.txt && ! -e "$PIN_S1PA_MARKER" ]]; then
  : > "$PIN_S1PA_MARKER"
  dest="${!#}"
  sess="${dest%/0_Pin_S1PA/sub/old.txt}"
  printf '%s' "$sess" > "$PIN_S1PA_SESS"
  /usr/bin/mv -T -- "$sess" "${sess}.aside"
  mkdir -m 700 -p -- "$sess/0_Pin_S1PA/sub"
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
PIN_S1PA_PY
  chmod +x "$TEST_ENV_DIR/bin/python3"
  pin_s1pa_ok=true
  PIN_S1PA_MARKER="$pin_s1pa_marker" PIN_S1PA_SESS="$pin_s1pa_sess_file" \
    MOCK_SUDO_UNLOCK_PATH="$pin_s1pa_src" \
    run_test_case "Quarantine And Restore Pin Session Identity (S1 Privileged Aged Quarantine Swap Before Mover)" 1 "pin_s1pa.log" \
      --config "$TEST_ENV_DIR/pin_s1pa.conf" --clean --trash --force || pin_s1pa_ok=false
  rm -f "$TEST_ENV_DIR/bin/python3"
  chmod 755 "$pin_s1pa_src" 2>/dev/null || true
  pin_s1pa_sess=$(cat "$pin_s1pa_sess_file" 2>/dev/null || true)
  if [[ "$pin_s1pa_ok" != true || ! -e "$pin_s1pa_marker" || -z "$pin_s1pa_sess" ]] \
     || ! grep -qx 's1pa-secret' "$pin_s1pa_src/sub/old.txt" \
     || [[ -e "$pin_s1pa_sess/0_Pin_S1PA/sub/old.txt" ]] \
     || ! grep -q '^pending-aged|0_Pin_S1PA|' "${pin_s1pa_sess}.aside/quarantine.meta"; then
    echo -e "${RED}FAIL: privileged aged quarantine mover placed payload into a replacement session swapped before mover.${NC}"
    cat "$TEST_ENV_DIR/pin_s1pa.log" 2>/dev/null || true
    exit 1
  fi
fi

# (s1b) S1: Swapping the session directory for a new real directory BETWEEN the
# restore pre-check and the privileged payload mover must never restore attacker
# payload from the replacement.
if [[ "$EUID" -ne 0 ]]; then
  setup_mock_env
  pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
  pin_s1pr_sess="$pin_qbase/2026-04-05_00-00-02"
  pin_s1pr_dest="$MOCK_HOME/.cache/pin_s1pr_dest"
  mkdir -p "$pin_s1pr_sess/0_S1PR"
  printf 's1pr-real\n' > "$pin_s1pr_sess/0_S1PR/item.txt"
  printf 'full|0_S1PR|%s|true|%s|%s\n' "$pin_s1pr_dest" "$(id -u)" "$(id -g)" > "$pin_s1pr_sess/quarantine.meta"
  pin_s1pr_marker="$TEST_ENV_DIR/pin_s1pr_swapped"
  rm -f "$pin_s1pr_marker"
  cat > "$TEST_ENV_DIR/pin_s1pr_before.sh" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "python3" && "\$*" == *"# payload-move-noreplace"* && "\${@: -2:1}" == "$pin_s1pr_sess/0_S1PR" && ! -e "$pin_s1pr_marker" ]]; then
  : > "$pin_s1pr_marker"
  /usr/bin/mv -T -- "$pin_s1pr_sess" "${pin_s1pr_sess}.aside"
  mkdir -m 700 -p -- "$pin_s1pr_sess/0_S1PR"
  printf 'priv-attacker-poison\n' > "$pin_s1pr_sess/0_S1PR/item.txt"
fi
EOF
  chmod +x "$TEST_ENV_DIR/pin_s1pr_before.sh"
  pin_s1pr_ok=true
  MOCK_SUDO_BEFORE="$TEST_ENV_DIR/pin_s1pr_before.sh" \
    run_test_case "Quarantine And Restore Pin Session Identity (S1 Privileged Restore Swap Before Mover)" 1 "pin_s1pr.log" \
      --restore 2026-04-05_00-00-02 || pin_s1pr_ok=false
  if [[ "$pin_s1pr_ok" != true || ! -e "$pin_s1pr_marker" ]] \
     || [[ -e "$pin_s1pr_dest" ]] \
     || ! grep -qx 's1pr-real' "${pin_s1pr_sess}.aside/0_S1PR/item.txt" \
     || ! grep -qx 'priv-attacker-poison' "$pin_s1pr_sess/0_S1PR/item.txt"; then
    echo -e "${RED}FAIL: privileged restore mover accepted payload from a replacement session swapped after pre-check.${NC}"
    cat "$TEST_ENV_DIR/pin_s1pr.log" 2>/dev/null || true
    exit 1
  fi
fi

# (f1) F1: Unprivileged same-filesystem moves into and out of a pinned session
# use the fast mv path without invoking the Python payload mover (0 matches for
# "# payload-move-noreplace") and still retire the mapping cleanly.
if [[ "$EUID" -ne 0 ]]; then
  setup_mock_env
  pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
  pin_f1_src="$MOCK_HOME/.cache/pin_f1_src"
  mkdir -p "$pin_f1_src"
  printf 'f1-fast-secret\n' > "$pin_f1_src/keep.txt"
  cat > "$TEST_ENV_DIR/pin_f1.conf" <<'EOF'
safe|Pin F1|$HOME/.cache/pin_f1_src|F1 unprivileged same-fs fast path|0||
EOF
  pin_f1_py_log="$TEST_ENV_DIR/pin_f1_mover_py.log"
  pin_f1_py_seen="$TEST_ENV_DIR/pin_f1_py_seen"
  rm -f "$pin_f1_py_log" "$pin_f1_py_seen"
  : > "$pin_f1_py_log"
  cat > "$TEST_ENV_DIR/bin/python3" <<'PIN_F1_PY'
#!/usr/bin/env bash
: > "$PIN_F1_PY_SEEN"
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
  echo "mover" >> "$PIN_F1_PY_LOG"
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
PIN_F1_PY
  chmod +x "$TEST_ENV_DIR/bin/python3"
  pin_f1_ok=true
  PIN_F1_PY_LOG="$pin_f1_py_log" PIN_F1_PY_SEEN="$pin_f1_py_seen" \
    run_test_case "Quarantine And Restore Pin Session Identity (F1 Unprivileged Same-FS Quarantine Skips Python Mover)" 0 "pin_f1_q.log" \
      --config "$TEST_ENV_DIR/pin_f1.conf" --clean --trash --force || pin_f1_ok=false
  pin_f1_sess=$(find "$pin_qbase" -mindepth 1 -maxdepth 1 -type d -print -quit 2>/dev/null || true)
  pin_f1_sess_name="${pin_f1_sess##*/}"
  if [[ "$pin_f1_ok" == true && -n "$pin_f1_sess_name" ]]; then
    PIN_F1_PY_LOG="$pin_f1_py_log" PIN_F1_PY_SEEN="$pin_f1_py_seen" \
      run_test_case "Quarantine And Restore Pin Session Identity (F1 Unprivileged Same-FS Restore Skips Python Mover)" 0 "pin_f1_r.log" \
        --restore "$pin_f1_sess_name" || pin_f1_ok=false
  else
    pin_f1_ok=false
  fi
  rm -f "$TEST_ENV_DIR/bin/python3"
  pin_f1_mover_count=$(wc -l < "$pin_f1_py_log" 2>/dev/null || echo 999)
  if [[ "$pin_f1_ok" != true || ! -e "$pin_f1_py_seen" || "$pin_f1_mover_count" -ne 0 ]] \
     || ! grep -qx 'f1-fast-secret' "$pin_f1_src/keep.txt" \
     || [[ -e "$pin_f1_sess" ]] \
     || [[ -d "$pin_qbase" && -n "$(find "$pin_qbase" -maxdepth 1 -name '.restore-meta.*' -print -quit 2>/dev/null)" ]] \
     || ! grep -qF 'Restoration complete!' "$TEST_ENV_DIR/pin_f1_r.log"; then
    echo -e "${RED}FAIL: unprivileged same-fs pinned quarantine/restore invoked Python payload mover (count=$pin_f1_mover_count) or failed to retire mapping.${NC}"
    cat "$pin_f1_py_log" "$TEST_ENV_DIR/pin_f1_q.log" "$TEST_ENV_DIR/pin_f1_r.log" 2>/dev/null || true
    exit 1
  fi
fi

# (c1) C1: Spawned action, sudo, transfer supervisor/mover, and desktop
# notification helpers (including after SIGTERM in handle_cleanup_signal) must
# not inherit _QUARANTINE_BASE_FD or _QUARANTINE_SESSION_FD.
setup_mock_env
pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
pin_c1_first="$MOCK_HOME/.cache/pin_c1_first"
pin_c1_uv="$MOCK_HOME/.cache/pin_c1_uv"
mkdir -p "$pin_c1_first" "$pin_c1_uv"
printf 'c1-first\n' > "$pin_c1_first/item.txt"
printf 'c1-uv\n' > "$pin_c1_uv/item.txt"
cat > "$TEST_ENV_DIR/pin_c1.conf" <<'EOF'
safe|Pin C1 First|$HOME/.cache/pin_c1_first|opens pinned session|0||
safe|Pin C1 Action|$HOME/.cache/pin_c1_uv|runs action while pinned|0||action:uv_cache_prune
EOF
pin_c1_leaks="$TEST_ENV_DIR/pin_c1_leaks.log"
pin_c1_probes="$TEST_ENV_DIR/pin_c1_probes.log"
rm -f "$pin_c1_leaks" "$pin_c1_probes"
: > "$pin_c1_leaks"
: > "$pin_c1_probes"
cat > "$TEST_ENV_DIR/bin/uv" <<'PIN_C1_UV'
#!/usr/bin/env bash
echo "uv" >> "$PIN_C1_PROBES"
for fd in /proc/$$/fd/*; do
  num="${fd##*/}"
  tgt=$(readlink "$fd" 2>/dev/null || true)
  if [[ "$num" == "6" || "$num" == "7" || "$tgt" == "$PIN_C1_QBASE" || "$tgt" == "$PIN_C1_QBASE/"* ]]; then
    printf 'uv-leak fd=%s target=%s\n' "$num" "$tgt" >> "$PIN_C1_LEAKS"
  fi
done
if [[ "${PIN_C1_SEND_TERM:-false}" == true ]]; then
  p="$PPID"
  while [[ "$p" -gt 1 ]]; do
    if tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null | grep -qE 'cleaner[^[:space:]]*\.sh'; then
      kill -TERM "$p"
      exit 143
    fi
    p=$(awk '/^PPid:/{print $2}' "/proc/$p/status" 2>/dev/null || echo 0)
  done
fi
exit 0
PIN_C1_UV
cat > "$TEST_ENV_DIR/bin/python3" <<'PIN_C1_PY'
#!/usr/bin/env bash
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
  echo "mover" >> "$PIN_C1_PROBES"
  for check_pid in "$$" "$PPID"; do
    for fd in /proc/"$check_pid"/fd/*; do
      num="${fd##*/}"
      tgt=$(readlink "$fd" 2>/dev/null || true)
      if [[ "$num" == "6" || "$num" == "7" || "$tgt" == "$PIN_C1_QBASE" || "$tgt" == "$PIN_C1_QBASE/"* ]]; then
        printf 'mover-leak pid=%s fd=%s target=%s\n' "$check_pid" "$num" "$tgt" >> "$PIN_C1_LEAKS"
      fi
    done
  done
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
PIN_C1_PY
cat > "$TEST_ENV_DIR/bin/mv" <<'PIN_C1_MV'
#!/usr/bin/env bash
if [[ "$*" == *"--no-copy"* && "$*" == *"-vnT"* ]]; then
  echo "mover-mv" >> "$PIN_C1_PROBES"
  for check_pid in "$$" "$PPID"; do
    for fd in /proc/"$check_pid"/fd/*; do
      num="${fd##*/}"
      tgt=$(readlink "$fd" 2>/dev/null || true)
      if [[ "$num" == "6" || "$num" == "7" || "$tgt" == "$PIN_C1_QBASE" || "$tgt" == "$PIN_C1_QBASE/"* ]]; then
        printf 'mover-mv-leak pid=%s fd=%s target=%s\n' "$check_pid" "$num" "$tgt" >> "$PIN_C1_LEAKS"
      fi
    done
  done
fi
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
exec "$real_mv" "$@"
PIN_C1_MV
cat > "$TEST_ENV_DIR/bin/notify-send" <<'PIN_C1_NOTIFY'
#!/usr/bin/env bash
echo "notify" >> "$PIN_C1_PROBES"
for fd in /proc/$$/fd/*; do
  num="${fd##*/}"
  tgt=$(readlink "$fd" 2>/dev/null || true)
  if [[ "$num" == "6" || "$num" == "7" || "$tgt" == "$PIN_C1_QBASE" || "$tgt" == "$PIN_C1_QBASE/"* ]]; then
    printf 'notify-leak fd=%s target=%s\n' "$num" "$tgt" >> "$PIN_C1_LEAKS"
  fi
done
p="$PPID"
while [[ "$p" -gt 1 ]]; do
  if tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null | grep -qE 'cleaner[^[:space:]]*\.sh'; then
    echo "notify-parent" >> "$PIN_C1_PROBES"
    for fd in /proc/"$p"/fd/*; do
      num="${fd##*/}"
      tgt=$(readlink "$fd" 2>/dev/null || true)
      if [[ "$num" == "6" || "$num" == "7" || "$tgt" == "$PIN_C1_QBASE" || "$tgt" == "$PIN_C1_QBASE/"* ]]; then
        printf 'cleaner-still-pinned-during-notify fd=%s target=%s\n' "$num" "$tgt" >> "$PIN_C1_LEAKS"
      fi
    done
    break
  fi
  p=$(awk '/^PPid:/{print $2}' "/proc/$p/status" 2>/dev/null || echo 0)
done
exit 0
PIN_C1_NOTIFY
chmod +x "$TEST_ENV_DIR/bin/uv" "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv" "$TEST_ENV_DIR/bin/notify-send"
pin_c1_ok=true
PIN_C1_QBASE="$pin_qbase" PIN_C1_LEAKS="$pin_c1_leaks" PIN_C1_PROBES="$pin_c1_probes" \
  run_test_case "Quarantine And Restore Pin Session Identity (C1 Action And Mover Do Not Inherit Pinned Fds)" 0 "pin_c1_act.log" \
    --config "$TEST_ENV_DIR/pin_c1.conf" --clean --trash --force || pin_c1_ok=false
mkdir -p "$pin_c1_first"
printf 'c1-first-sig\n' > "$pin_c1_first/item.txt"
PIN_C1_QBASE="$pin_qbase" PIN_C1_LEAKS="$pin_c1_leaks" PIN_C1_PROBES="$pin_c1_probes" PIN_C1_SEND_TERM=true \
  run_test_case "Quarantine And Restore Pin Session Identity (C1 Signal Handler Unpins Before Notify)" 143 "pin_c1_sig.log" \
    --config "$TEST_ENV_DIR/pin_c1.conf" --clean --trash --force --notify || pin_c1_ok=false
rm -f "$TEST_ENV_DIR/bin/uv" "$TEST_ENV_DIR/bin/mv" "$TEST_ENV_DIR/bin/notify-send"
if [[ "$EUID" -ne 0 ]]; then
  pin_c1_rsess="$pin_qbase/2026-04-05_00-00-09"
  pin_c1_rdest="$MOCK_HOME/.cache/pin_c1_rdest"
  mkdir -p "$pin_c1_rsess/0_C1Sudo"
  printf 'c1-sudo\n' > "$pin_c1_rsess/0_C1Sudo/item.txt"
  printf 'full|0_C1Sudo|%s|true|%s|%s\n' "$pin_c1_rdest" "$(id -u)" "$(id -g)" > "$pin_c1_rsess/quarantine.meta"
  cp -- "$TEST_ENV_DIR/bin/sudo" "$TEST_ENV_DIR/bin/sudo.orig"
  cat > "$TEST_ENV_DIR/bin/sudo" <<'PIN_C1_SUDO'
#!/usr/bin/env bash
echo "sudo" >> "$PIN_C1_PROBES"
for fd in /proc/$$/fd/*; do
  num="${fd##*/}"
  tgt=$(readlink "$fd" 2>/dev/null || true)
  if [[ "$num" == "6" || "$num" == "7" || "$tgt" == "$PIN_C1_QBASE" || "$tgt" == "$PIN_C1_QBASE/"* ]]; then
    printf 'sudo-leak args=%s fd=%s target=%s\n' "$*" "$num" "$tgt" >> "$PIN_C1_LEAKS"
  fi
done
exec "$TEST_ENV_DIR/bin/sudo.orig" "$@"
PIN_C1_SUDO
  chmod +x "$TEST_ENV_DIR/bin/sudo"
  PIN_C1_QBASE="$pin_qbase" PIN_C1_LEAKS="$pin_c1_leaks" PIN_C1_PROBES="$pin_c1_probes" \
    run_test_case "Quarantine And Restore Pin Session Identity (C1 Sudo Does Not Inherit Pinned Fds)" 0 "pin_c1_sudo.log" \
      --restore 2026-04-05_00-00-09 || pin_c1_ok=false
  mv -f "$TEST_ENV_DIR/bin/sudo.orig" "$TEST_ENV_DIR/bin/sudo"
fi
rm -f "$TEST_ENV_DIR/bin/python3"
if [[ "$pin_c1_ok" != true ]] \
   || ! grep -qx 'uv' "$pin_c1_probes" \
   || ! grep -qx 'mover' "$pin_c1_probes" \
   || { [[ "$EUID" -ne 0 ]] && ! grep -qx 'mover-mv' "$pin_c1_probes"; } \
   || ! grep -qx 'notify' "$pin_c1_probes" \
   || ! grep -qx 'notify-parent' "$pin_c1_probes" \
   || { [[ "$EUID" -ne 0 ]] && ! grep -qx 'sudo' "$pin_c1_probes"; } \
   || [[ -s "$pin_c1_leaks" ]]; then
  echo -e "${RED}FAIL: spawned action, sudo, mover supervisor, or notify-send inherited pinned quarantine fds.${NC}"
  cat "$pin_c1_probes" "$pin_c1_leaks" "$TEST_ENV_DIR/pin_c1_act.log" "$TEST_ENV_DIR/pin_c1_sig.log" "$TEST_ENV_DIR/pin_c1_sudo.log" 2>/dev/null || true
  exit 1
fi

# (c2) C2+F4: Without /proc/self/fd, --restore --dry-run (text and --json, both
# Python and no-Python paths) keeps working, while real --restore and forced
# --clean --trash fail closed with a clear error naming /proc/self/fd (never a
# false "does not exist").
setup_mock_env
pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
pin_c2_sess="$pin_qbase/2026-04-06_00-00-01"
pin_c2_dest="$MOCK_HOME/.cache/pin_c2_dest"
pin_c2_src="$MOCK_HOME/.cache/pin_c2_src"
mkdir -p "$pin_c2_sess/0_C2" "$pin_c2_src"
printf 'c2-payload\n' > "$pin_c2_sess/0_C2/item.txt"
printf 'full|0_C2|%s|false|%s|%s\n' "$pin_c2_dest" "$(id -u)" "$(id -g)" > "$pin_c2_sess/quarantine.meta"
printf 'held-c2\n' > "$pin_c2_sess/.hold"
printf 'c2-clean-keep\n' > "$pin_c2_src/keep.txt"
cat > "$TEST_ENV_DIR/pin_c2.conf" <<'EOF'
safe|Pin C2 Clean|$HOME/.cache/pin_c2_src|C2 clean trash fail closed without /proc/self/fd|0||
EOF
cat > "$TEST_ENV_DIR/bin/readlink" <<'PIN_C2_RL'
#!/usr/bin/env bash
for a in "$@"; do
  if [[ "$a" == /proc/self/fd || "$a" == /proc/self/fd/* ]]; then
    exit 1
  fi
done
real_rl=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v readlink)
exec "$real_rl" "$@"
PIN_C2_RL
cat > "$TEST_ENV_DIR/bin/python3" <<'PIN_C2_PY'
#!/usr/bin/env bash
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
if [[ "${1:-}" == "-IBS" && "${2:-}" == "-c" ]]; then
  shim='import os as _o
def _is_proc_fd(p):
  if isinstance(p, _o.PathLike):
    p = _o.fspath(p)
  return (isinstance(p, bytes) and (p == b"/proc/self/fd" or p.startswith(b"/proc/self/fd/"))) or (isinstance(p, str) and (p == "/proc/self/fd" or p.startswith("/proc/self/fd/")))
def _wrap_proc(fn):
  def _inner(p, *a, **k):
    if _is_proc_fd(p):
      raise FileNotFoundError(2, "No such file or directory", p)
    return fn(p, *a, **k)
  return _inner
_o.readlink = _wrap_proc(_o.readlink)
_o.open = _wrap_proc(_o.open)
_o.lstat = _wrap_proc(_o.lstat)
_o.stat = _wrap_proc(_o.stat)'
  exec "$real_py" "$1" "$2" "$shim"$'\n'"$3" "${@:4}"
fi
exec "$real_py" "$@"
PIN_C2_PY
cat > "$TEST_ENV_DIR/pin_c2_hide_py.env" <<'PIN_C2_HIDE_PY'
command() {
  if [[ "$*" == "-v python3" ]]; then return 1; fi
  builtin command "$@"
}
python3() { return 127; }
PIN_C2_HIDE_PY
chmod +x "$TEST_ENV_DIR/bin/readlink" "$TEST_ENV_DIR/bin/python3"
pin_c2_ok=true
run_test_case "Quarantine And Restore Pin Session Identity (C2 No /proc/self/fd Dry-Run Text)" 0 "pin_c2_dry.log" \
  --restore 2026-04-06_00-00-01 --dry-run || pin_c2_ok=false
run_test_case "Quarantine And Restore Pin Session Identity (C2 No /proc/self/fd Dry-Run JSON)" 0 "pin_c2_json.log" \
  --restore 2026-04-06_00-00-01 --dry-run --json || pin_c2_ok=false
BASH_ENV="$TEST_ENV_DIR/pin_c2_hide_py.env" \
  run_test_case "Quarantine And Restore Pin Session Identity (C2 No /proc/self/fd No-Python Dry-Run)" 0 "pin_c2_nopy.log" \
    --restore latest --dry-run || pin_c2_ok=false
run_test_case "Quarantine And Restore Pin Session Identity (C2 No /proc/self/fd Real Restore Fails Closed)" 1 "pin_c2_real.log" \
  --restore 2026-04-06_00-00-01 || pin_c2_ok=false
run_test_case "Quarantine And Restore Pin Session Identity (C2 No /proc/self/fd Clean Trash Fails Closed)" 1 "pin_c2_clean.log" \
  --config "$TEST_ENV_DIR/pin_c2.conf" --clean --trash --force || pin_c2_ok=false
rm -f "$TEST_ENV_DIR/bin/readlink" "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/pin_c2_hide_py.env"
if [[ "$pin_c2_ok" != true ]] \
   || ! grep -qF 'would restore' "$TEST_ENV_DIR/pin_c2_dry.log" \
   || ! grep -qF 'held' "$TEST_ENV_DIR/pin_c2_dry.log" \
   || ! grep -qF '"session":"2026-04-06_00-00-01"' "$TEST_ENV_DIR/pin_c2_json.log" \
   || ! grep -qF '"held":true' "$TEST_ENV_DIR/pin_c2_json.log" \
   || ! grep -qF '"would_restore":1' "$TEST_ENV_DIR/pin_c2_json.log" \
   || ! grep -qF 'would restore' "$TEST_ENV_DIR/pin_c2_nopy.log" \
   || ! grep -qF '/proc/self/fd' "$TEST_ENV_DIR/pin_c2_real.log" \
   || grep -qF 'does not exist' "$TEST_ENV_DIR/pin_c2_real.log" \
   || [[ -e "$pin_c2_dest" ]] \
   || ! grep -qx 'c2-payload' "$pin_c2_sess/0_C2/item.txt" \
   || ! grep -qF '/proc/self/fd' "$TEST_ENV_DIR/pin_c2_clean.log" \
   || ! grep -qx 'c2-clean-keep' "$pin_c2_src/keep.txt" \
   || [[ "$(find "$pin_qbase" -mindepth 1 -maxdepth 1 -type d | wc -l)" -ne 1 ]]; then
  echo -e "${RED}FAIL: missing /proc/self/fd broke --restore --dry-run, reported false does-not-exist on real restore, or did not fail closed on --clean --trash.${NC}"
  cat "$TEST_ENV_DIR/pin_c2_dry.log" "$TEST_ENV_DIR/pin_c2_json.log" "$TEST_ENV_DIR/pin_c2_nopy.log" "$TEST_ENV_DIR/pin_c2_real.log" "$TEST_ENV_DIR/pin_c2_clean.log" 2>/dev/null || true
  exit 1
fi

# (f2a) F2 Event Sequence A: in the no-Python retirement fallback, if mv
# completes rename(2) on quarantine.meta and SIGTERM arrives alongside a rival
# quarantine.meta before bash marks stashing complete, _fb_restore_stashed must
# recognize the real inode (not the placeholder), NEVER unlink it on collision,
# preserve it in the quarantine base, report it, and exit non-zero.
setup_mock_env
pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
pin_f2a_sess="$pin_qbase/2026-04-07_00-00-01"
pin_f2a_dest="$MOCK_HOME/.cache/pin_f2a_dest"
mkdir -p "$pin_f2a_sess/0_F2a"
printf 'f2a-payload\n' > "$pin_f2a_sess/0_F2a/item.txt"
printf 'full|0_F2a|%s|false|%s|%s\n' "$pin_f2a_dest" "$(id -u)" "$(id -g)" > "$pin_f2a_sess/quarantine.meta"
printf 'held-f2a\n' > "$pin_f2a_sess/.hold"
cp -- "$pin_f2a_sess/quarantine.meta" "$TEST_ENV_DIR/pin_f2a_meta.before"
pin_f2a_meta_ino=$(stat -c '%i' -- "$pin_f2a_sess/quarantine.meta")
pin_f2a_hold_ino=$(stat -c '%i' -- "$pin_f2a_sess/.hold")
cat > "$TEST_ENV_DIR/pin_f2_hide_py.env" <<'PIN_F2_HIDE_PY'
command() {
  if [[ "$*" == "-v python3" ]]; then return 1; fi
  builtin command "$@"
}
python3() { return 127; }
PIN_F2_HIDE_PY
pin_f2a_marker="$TEST_ENV_DIR/pin_f2a_raced"
rm -f "$pin_f2a_marker"
cat > "$TEST_ENV_DIR/bin/mv" <<'PIN_F2A_MV'
#!/usr/bin/env bash
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
if [[ "${@: -2:1}" == /proc/self/fd/*/quarantine.meta && "${!#}" == /proc/self/fd/*/.restore-meta.* && ! -e "$PIN_F2A_MARKER" ]]; then
  : > "$PIN_F2A_MARKER"
  "$real_mv" "$@" || exit $?
  printf '# rival-f2a\n' > "$PIN_F2A_SESS/quarantine.meta"
  kill -TERM "$PPID"
  exit 143
fi
exec "$real_mv" "$@"
PIN_F2A_MV
chmod +x "$TEST_ENV_DIR/bin/mv"
pin_f2a_ok=true
BASH_ENV="$TEST_ENV_DIR/pin_f2_hide_py.env" PIN_F2A_SESS="$pin_f2a_sess" PIN_F2A_MARKER="$pin_f2a_marker" \
  run_test_case "Quarantine And Restore Pin Session Identity (F2A Fallback Signal Collision Preserves Stashed Meta)" 1 "pin_f2a.log" \
    --restore 2026-04-07_00-00-01 || pin_f2a_ok=false
rm -f "$TEST_ENV_DIR/bin/mv"
pin_f2a_stashed=$(find "$pin_qbase" -maxdepth 1 -name '.restore-meta.*' -print -quit 2>/dev/null || true)
if [[ "$pin_f2a_ok" != true || ! -e "$pin_f2a_marker" || -z "$pin_f2a_stashed" ]] \
   || ! grep -qx 'f2a-payload' "$pin_f2a_dest/item.txt" \
   || ! grep -qx '# rival-f2a' "$pin_f2a_sess/quarantine.meta" \
   || ! grep -qx 'held-f2a' "$pin_f2a_sess/.hold" \
   || [[ "$(stat -c '%i' -- "$pin_f2a_sess/.hold")" != "$pin_f2a_hold_ino" ]] \
   || ! cmp -s "$pin_f2a_stashed" "$TEST_ENV_DIR/pin_f2a_meta.before" \
   || [[ "$(stat -c '%i' -- "$pin_f2a_stashed")" != "$pin_f2a_meta_ino" ]] \
   || ! grep -qF "$pin_f2a_stashed" "$TEST_ENV_DIR/pin_f2a.log"; then
  echo -e "${RED}FAIL: no-Python fallback deleted stashed quarantine.meta on signal+collision or failed to report preserved stash.${NC}"
  cat "$TEST_ENV_DIR/pin_f2a.log" 2>/dev/null || true
  exit 1
fi

# (f2b) F2 Event Sequence B: in the no-Python retirement fallback, if .hold or
# quarantine.meta vanishes right before its stash mv runs, _fb_restore_stashed
# must recognize the untouched 0-byte mktemp placeholder by dev:ino, remove it,
# and NEVER promote the placeholder into the session.
setup_mock_env
pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
pin_f2b1_sess="$pin_qbase/2026-04-07_00-00-02"
pin_f2b1_dest="$MOCK_HOME/.cache/pin_f2b1_dest"
mkdir -p "$pin_f2b1_sess/0_F2b1"
printf 'f2b1-payload\n' > "$pin_f2b1_sess/0_F2b1/item.txt"
printf 'full|0_F2b1|%s|false|%s|%s\n' "$pin_f2b1_dest" "$(id -u)" "$(id -g)" > "$pin_f2b1_sess/quarantine.meta"
printf 'held-f2b1\n' > "$pin_f2b1_sess/.hold"
cp -- "$pin_f2b1_sess/quarantine.meta" "$TEST_ENV_DIR/pin_f2b1_meta.before"
pin_f2b1_meta_ino=$(stat -c '%i' -- "$pin_f2b1_sess/quarantine.meta")
cat > "$TEST_ENV_DIR/pin_f2_hide_py.env" <<'PIN_F2_HIDE_PY2'
command() {
  if [[ "$*" == "-v python3" ]]; then return 1; fi
  builtin command "$@"
}
python3() { return 127; }
PIN_F2_HIDE_PY2
pin_f2b1_marker="$TEST_ENV_DIR/pin_f2b1_vanished"
rm -f "$pin_f2b1_marker"
cat > "$TEST_ENV_DIR/bin/mv" <<'PIN_F2B1_MV'
#!/usr/bin/env bash
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
if [[ "${@: -2:1}" == /proc/self/fd/*/.hold && "${!#}" == /proc/self/fd/*/.restore-meta.* && ! -e "$PIN_F2B1_MARKER" ]]; then
  : > "$PIN_F2B1_MARKER"
  rm -f -- "$PIN_F2B1_SESS/.hold"
fi
exec "$real_mv" "$@"
PIN_F2B1_MV
chmod +x "$TEST_ENV_DIR/bin/mv"
pin_f2b1_ok=true
BASH_ENV="$TEST_ENV_DIR/pin_f2_hide_py.env" PIN_F2B1_SESS="$pin_f2b1_sess" PIN_F2B1_MARKER="$pin_f2b1_marker" \
  run_test_case "Quarantine And Restore Pin Session Identity (F2B Fallback Vanished Hold Never Promotes Placeholder)" 1 "pin_f2b1.log" \
    --restore 2026-04-07_00-00-02 || pin_f2b1_ok=false
rm -f "$TEST_ENV_DIR/bin/mv"
if [[ "$pin_f2b1_ok" != true || ! -e "$pin_f2b1_marker" ]] \
   || ! grep -qx 'f2b1-payload' "$pin_f2b1_dest/item.txt" \
   || [[ -e "$pin_f2b1_sess/.hold" || -L "$pin_f2b1_sess/.hold" ]] \
   || ! cmp -s "$pin_f2b1_sess/quarantine.meta" "$TEST_ENV_DIR/pin_f2b1_meta.before" \
   || [[ "$(stat -c '%i' -- "$pin_f2b1_sess/quarantine.meta")" != "$pin_f2b1_meta_ino" ]] \
   || [[ -n "$(find "$pin_qbase" -maxdepth 1 -name '.restore-meta.*' -print -quit 2>/dev/null)" ]]; then
  echo -e "${RED}FAIL: no-Python fallback promoted 0-byte mktemp placeholder into .hold or lost quarantine.meta.${NC}"
  cat "$TEST_ENV_DIR/pin_f2b1.log" 2>/dev/null || true
  exit 1
fi

setup_mock_env
pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
pin_f2b2_sess="$pin_qbase/2026-04-07_00-00-03"
pin_f2b2_dest="$MOCK_HOME/.cache/pin_f2b2_dest"
mkdir -p "$pin_f2b2_sess/0_F2b2"
printf 'f2b2-payload\n' > "$pin_f2b2_sess/0_F2b2/item.txt"
printf 'full|0_F2b2|%s|false|%s|%s\n' "$pin_f2b2_dest" "$(id -u)" "$(id -g)" > "$pin_f2b2_sess/quarantine.meta"
cat > "$TEST_ENV_DIR/pin_f2_hide_py.env" <<'PIN_F2_HIDE_PY3'
command() {
  if [[ "$*" == "-v python3" ]]; then return 1; fi
  builtin command "$@"
}
python3() { return 127; }
PIN_F2_HIDE_PY3
pin_f2b2_marker="$TEST_ENV_DIR/pin_f2b2_vanished"
rm -f "$pin_f2b2_marker"
cat > "$TEST_ENV_DIR/bin/mv" <<'PIN_F2B2_MV'
#!/usr/bin/env bash
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
if [[ "${@: -2:1}" == /proc/self/fd/*/quarantine.meta && "${!#}" == /proc/self/fd/*/.restore-meta.* && ! -e "$PIN_F2B2_MARKER" ]]; then
  : > "$PIN_F2B2_MARKER"
  rm -f -- "$PIN_F2B2_SESS/quarantine.meta"
fi
exec "$real_mv" "$@"
PIN_F2B2_MV
chmod +x "$TEST_ENV_DIR/bin/mv"
pin_f2b2_ok=true
BASH_ENV="$TEST_ENV_DIR/pin_f2_hide_py.env" PIN_F2B2_SESS="$pin_f2b2_sess" PIN_F2B2_MARKER="$pin_f2b2_marker" \
  run_test_case "Quarantine And Restore Pin Session Identity (F2B Fallback Vanished Meta Never Promotes Placeholder)" 1 "pin_f2b2.log" \
    --restore 2026-04-07_00-00-03 || pin_f2b2_ok=false
rm -f "$TEST_ENV_DIR/bin/mv" "$TEST_ENV_DIR/pin_f2_hide_py.env"
if [[ "$pin_f2b2_ok" != true || ! -e "$pin_f2b2_marker" ]] \
   || ! grep -qx 'f2b2-payload' "$pin_f2b2_dest/item.txt" \
   || [[ -e "$pin_f2b2_sess/quarantine.meta" || -L "$pin_f2b2_sess/quarantine.meta" ]] \
   || [[ -n "$(find "$pin_qbase" -maxdepth 1 -name '.restore-meta.*' -print -quit 2>/dev/null)" ]]; then
  echo -e "${RED}FAIL: no-Python fallback promoted 0-byte mktemp placeholder into quarantine.meta or left temp behind.${NC}"
  cat "$TEST_ENV_DIR/pin_f2b2.log" 2>/dev/null || true
  exit 1
fi

# (f3) F3: In the no-Python retirement fallback, a signal delivered right after
# rmdir removes the pinned session (st_nlink == 0) cleans up the stashed temps
# and yields a successful restore with no leftover .restore-meta.* files.
setup_mock_env
pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
pin_f3_sess="$pin_qbase/2026-04-08_00-00-01"
pin_f3_dest="$MOCK_HOME/.cache/pin_f3_dest"
mkdir -p "$pin_f3_sess/0_F3"
printf 'f3-payload\n' > "$pin_f3_sess/0_F3/item.txt"
printf 'full|0_F3|%s|false|%s|%s\n' "$pin_f3_dest" "$(id -u)" "$(id -g)" > "$pin_f3_sess/quarantine.meta"
printf 'held-f3\n' > "$pin_f3_sess/.hold"
cat > "$TEST_ENV_DIR/pin_f3_hide_py.env" <<'PIN_F3_HIDE_PY'
command() {
  if [[ "$*" == "-v python3" ]]; then return 1; fi
  builtin command "$@"
}
python3() { return 127; }
PIN_F3_HIDE_PY
pin_f3_marker="$TEST_ENV_DIR/pin_f3_signaled"
rm -f "$pin_f3_marker"
cat > "$TEST_ENV_DIR/bin/rmdir" <<'PIN_F3_RMDIR'
#!/usr/bin/env bash
real_rmdir=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v rmdir)
"$real_rmdir" "$@" || exit $?
if [[ "${!#}" == /proc/self/fd/*/2026-04-08_00-00-01 && ! -e "$PIN_F3_MARKER" ]]; then
  : > "$PIN_F3_MARKER"
  kill -TERM "$PPID"
fi
PIN_F3_RMDIR
chmod +x "$TEST_ENV_DIR/bin/rmdir"
pin_f3_ok=true
BASH_ENV="$TEST_ENV_DIR/pin_f3_hide_py.env" PIN_F3_MARKER="$pin_f3_marker" \
  run_test_case "Quarantine And Restore Pin Session Identity (F3 Fallback SIGTERM After rmdir Succeeds Cleanly)" 0 "pin_f3.log" \
    --restore 2026-04-08_00-00-01 || pin_f3_ok=false
rm -f "$TEST_ENV_DIR/bin/rmdir" "$TEST_ENV_DIR/pin_f3_hide_py.env"
if [[ "$pin_f3_ok" != true || ! -e "$pin_f3_marker" ]] \
   || ! grep -qx 'f3-payload' "$pin_f3_dest/item.txt" \
   || [[ -e "$pin_f3_sess" ]] \
   || [[ -d "$pin_qbase" && -n "$(find "$pin_qbase" -maxdepth 1 -name '.restore-meta.*' -print -quit 2>/dev/null)" ]] \
   || ! grep -qF 'Restoration complete!' "$TEST_ENV_DIR/pin_f3.log"; then
  echo -e "${RED}FAIL: signal delivered right after fallback rmdir failed the completed restore or left .restore-meta.* behind.${NC}"
  cat "$TEST_ENV_DIR/pin_f3.log" 2>/dev/null || true
  exit 1
fi

# (f5a) F5(a): Swapping the session name under the pinned base for another real
# directory right before replace-meta (while fd 7 remains open on the original
# directory) must be refused by _verify_pinned's (cur.st_dev, cur.st_ino) check.
setup_mock_env
pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
pin_f5a_src="$MOCK_HOME/.cache/pin_f5a_src"
mkdir -p "$pin_f5a_src"
printf 'f5a-secret\n' > "$pin_f5a_src/item.txt"
cat > "$TEST_ENV_DIR/pin_f5a.conf" <<'EOF'
safe|Pin F5A|$HOME/.cache/pin_f5a_src|F5a _verify_pinned session dev:ino check|0||
EOF
pin_f5a_marker="$TEST_ENV_DIR/pin_f5a_swapped"
pin_f5a_sess_file="$TEST_ENV_DIR/pin_f5a_sess"
rm -f "$pin_f5a_marker" "$pin_f5a_sess_file"
cat > "$TEST_ENV_DIR/bin/python3" <<'PIN_F5A_PY'
#!/usr/bin/env bash
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
if [[ "${@: -7:1}" == "replace-meta" && ! -e "$PIN_F5A_MARKER" ]]; then
  : > "$PIN_F5A_MARKER"
  sess_name="${@: -4:1}"
  sess="$PIN_F5A_BASE/$sess_name"
  printf '%s' "$sess" > "$PIN_F5A_SESS_FILE"
  /usr/bin/mv -T -- "$sess" "${sess}.aside"
  mkdir -m 700 -- "$sess"
fi
exec "$real_py" "$@"
PIN_F5A_PY
chmod +x "$TEST_ENV_DIR/bin/python3"
pin_f5a_ok=true
PIN_F5A_BASE="$pin_qbase" PIN_F5A_MARKER="$pin_f5a_marker" PIN_F5A_SESS_FILE="$pin_f5a_sess_file" \
  run_test_case "Quarantine And Restore Pin Session Identity (F5A Verify Pinned Rejects Swapped Session Dir Before replace-meta)" 1 "pin_f5a.log" \
    --config "$TEST_ENV_DIR/pin_f5a.conf" --clean --trash --force || pin_f5a_ok=false
rm -f "$TEST_ENV_DIR/bin/python3"
pin_f5a_sess=$(cat "$pin_f5a_sess_file" 2>/dev/null || true)
if [[ "$pin_f5a_ok" != true || ! -e "$pin_f5a_marker" || -z "$pin_f5a_sess" ]] \
   || ! grep -qx 'f5a-secret' "${pin_f5a_sess}.aside/0_Pin_F5A/item.txt" \
   || ! grep -q '^pending-full|0_Pin_F5A|' "${pin_f5a_sess}.aside/quarantine.meta" \
   || grep -q '^full|' "${pin_f5a_sess}.aside/quarantine.meta" \
   || [[ -e "$pin_f5a_sess/quarantine.meta" ]] \
   || [[ -n "$(find "$pin_qbase" -maxdepth 1 -name '.restore-meta.*' -print -quit 2>/dev/null)" ]] \
   || ! grep -qF 'Could not finalize recovery mappings' "$TEST_ENV_DIR/pin_f5a.log"; then
  echo -e "${RED}FAIL: _verify_pinned accepted a different real directory under fd 6 before replace-meta.${NC}"
  cat "$TEST_ENV_DIR/pin_f5a.log" 2>/dev/null || true
  exit 1
fi

# (f6a) No-Python retirement fallback: a .hold arriving after the emptiness
# check must NOT be stashed or deleted; rmdir must fail, quarantine.meta must
# be restored, .hold and the session must survive, and restore must exit 1.
setup_mock_env
pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
pin_f6a_sess="$pin_qbase/2026-04-09_00-00-01"
pin_f6a_dest="$MOCK_HOME/.cache/pin_f6a_dest"
mkdir -p "$pin_f6a_sess/0_F6a"
printf 'f6a-payload\n' > "$pin_f6a_sess/0_F6a/item.txt"
printf 'full|0_F6a|%s|false|%s|%s\n' "$pin_f6a_dest" "$(id -u)" "$(id -g)" > "$pin_f6a_sess/quarantine.meta"
cp -- "$pin_f6a_sess/quarantine.meta" "$TEST_ENV_DIR/pin_f6a_meta.before"
pin_f6a_meta_ino=$(stat -c '%i' -- "$pin_f6a_sess/quarantine.meta")
cat > "$TEST_ENV_DIR/pin_f6_hide_py.env" <<'PIN_F6_HIDE_PY'
command() {
  if [[ "$*" == "-v python3" ]]; then return 1; fi
  builtin command "$@"
}
python3() { return 127; }
PIN_F6_HIDE_PY
pin_f6a_marker="$TEST_ENV_DIR/pin_f6a_arrived"
rm -f "$pin_f6a_marker"
cat > "$TEST_ENV_DIR/bin/find" <<'PIN_F6A_FIND'
#!/usr/bin/env bash
real_find=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v find)
"$real_find" "$@" || exit $?
if [[ "${1:-}" == /proc/self/fd/*/. && "$*" == *"-mindepth 1 -maxdepth 1 ! -name quarantine.meta"*"-printf %f\0 -quit"* && ! -e "$PIN_F6A_MARKER" ]]; then
  : > "$PIN_F6A_MARKER"
  printf 'late-hold-f6a\n' > "$PIN_F6A_SESS/.hold"
fi
PIN_F6A_FIND
chmod +x "$TEST_ENV_DIR/bin/find"
pin_f6a_ok=true
BASH_ENV="$TEST_ENV_DIR/pin_f6_hide_py.env" PIN_F6A_SESS="$pin_f6a_sess" PIN_F6A_MARKER="$pin_f6a_marker" \
  run_test_case "Quarantine And Restore Pin Session Identity (F6A Fallback Late Hold Kept And Blocks Retirement)" 1 "pin_f6a.log" \
    --restore 2026-04-09_00-00-01 || pin_f6a_ok=false
rm -f "$TEST_ENV_DIR/bin/find"
if [[ "$pin_f6a_ok" != true || ! -e "$pin_f6a_marker" ]] \
   || ! grep -qx 'f6a-payload' "$pin_f6a_dest/item.txt" \
   || [[ ! -d "$pin_f6a_sess" ]] \
   || [[ -L "$pin_f6a_sess/.hold" || ! -f "$pin_f6a_sess/.hold" ]] \
   || ! grep -qx 'late-hold-f6a' "$pin_f6a_sess/.hold" \
   || ! cmp -s "$pin_f6a_sess/quarantine.meta" "$TEST_ENV_DIR/pin_f6a_meta.before" \
   || [[ "$(stat -c '%i' -- "$pin_f6a_sess/quarantine.meta")" != "$pin_f6a_meta_ino" ]] \
   || [[ -n "$(find "$pin_qbase" -maxdepth 1 -name '.restore-meta.*' -print -quit 2>/dev/null)" ]] \
   || grep -qF 'Restoration complete!' "$TEST_ENV_DIR/pin_f6a.log"; then
  echo -e "${RED}FAIL: no-Python fallback deleted a late .hold arriving after the emptiness check or failed to keep the session.${NC}"
  cat "$TEST_ENV_DIR/pin_f6a.log" 2>/dev/null || true
  exit 1
fi

# (f6b) No-Python retirement fallback: a symlinked .hold pointing to a regular
# file must never be followed or deleted — both when swapped before .hold's
# pre-stash ! -L check and when swapped right before .hold's mv (caught by the
# post-mv non-symlink regular-file verification).
for pin_f6b_phase in pre_stash pre_mv; do
  setup_mock_env
  pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
  pin_f6b_sess="$pin_qbase/2026-04-09_00-00-02"
  pin_f6b_dest="$MOCK_HOME/.cache/pin_f6b_dest"
  pin_f6b_canary="$OUTSIDE_DIR/f6b_canary_${pin_f6b_phase}"
  mkdir -p "$pin_f6b_sess/0_F6b"
  printf 'f6b-payload\n' > "$pin_f6b_sess/0_F6b/item.txt"
  printf 'full|0_F6b|%s|false|%s|%s\n' "$pin_f6b_dest" "$(id -u)" "$(id -g)" > "$pin_f6b_sess/quarantine.meta"
  printf 'orig-hold-f6b\n' > "$pin_f6b_sess/.hold"
  printf 'canary-hold-target\n' > "$pin_f6b_canary"
  cp -- "$pin_f6b_sess/quarantine.meta" "$TEST_ENV_DIR/pin_f6b_meta.before"
  pin_f6b_meta_ino=$(stat -c '%i' -- "$pin_f6b_sess/quarantine.meta")
  cat > "$TEST_ENV_DIR/pin_f6_hide_py.env" <<'PIN_F6B_HIDE_PY'
command() {
  if [[ "$*" == "-v python3" ]]; then return 1; fi
  builtin command "$@"
}
python3() { return 127; }
PIN_F6B_HIDE_PY
  pin_f6b_marker="$TEST_ENV_DIR/pin_f6b_swapped"
  rm -f "$pin_f6b_marker"
  cat > "$TEST_ENV_DIR/bin/mv" <<'PIN_F6B_MV'
#!/usr/bin/env bash
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
if [[ "$PIN_F6B_PHASE" == "pre_stash" \
      && "${@: -2:1}" == /proc/self/fd/*/quarantine.meta \
      && "${!#}" == /proc/self/fd/*/.restore-meta.* \
      && ! -e "$PIN_F6B_MARKER" ]]; then
  : > "$PIN_F6B_MARKER"
  rm -f -- "$PIN_F6B_SESS/.hold"
  ln -s -- "$PIN_F6B_CANARY" "$PIN_F6B_SESS/.hold"
elif [[ "$PIN_F6B_PHASE" == "pre_mv" \
        && "${@: -2:1}" == /proc/self/fd/*/.hold \
        && "${!#}" == /proc/self/fd/*/.restore-meta.* \
        && ! -e "$PIN_F6B_MARKER" ]]; then
  : > "$PIN_F6B_MARKER"
  rm -f -- "$PIN_F6B_SESS/.hold"
  ln -s -- "$PIN_F6B_CANARY" "$PIN_F6B_SESS/.hold"
fi
exec "$real_mv" "$@"
PIN_F6B_MV
  chmod +x "$TEST_ENV_DIR/bin/mv"
  pin_f6b_ok=true
  BASH_ENV="$TEST_ENV_DIR/pin_f6_hide_py.env" PIN_F6B_PHASE="$pin_f6b_phase" \
    PIN_F6B_SESS="$pin_f6b_sess" PIN_F6B_CANARY="$pin_f6b_canary" PIN_F6B_MARKER="$pin_f6b_marker" \
    run_test_case "Quarantine And Restore Pin Session Identity (F6B Fallback Symlinked Hold Kept: ${pin_f6b_phase})" 1 "pin_f6b_${pin_f6b_phase}.log" \
      --restore 2026-04-09_00-00-02 || pin_f6b_ok=false
  rm -f "$TEST_ENV_DIR/bin/mv"
  if [[ "$pin_f6b_ok" != true || ! -e "$pin_f6b_marker" ]] \
     || ! grep -qx 'f6b-payload' "$pin_f6b_dest/item.txt" \
     || [[ ! -d "$pin_f6b_sess" ]] \
     || [[ ! -L "$pin_f6b_sess/.hold" ]] \
     || [[ "$(readlink -- "$pin_f6b_sess/.hold" 2>/dev/null || true)" != "$pin_f6b_canary" ]] \
     || ! grep -qx 'canary-hold-target' "$pin_f6b_canary" \
     || ! cmp -s "$pin_f6b_sess/quarantine.meta" "$TEST_ENV_DIR/pin_f6b_meta.before" \
     || [[ "$(stat -c '%i' -- "$pin_f6b_sess/quarantine.meta")" != "$pin_f6b_meta_ino" ]] \
     || [[ -n "$(find "$pin_qbase" -maxdepth 1 -name '.restore-meta.*' -print -quit 2>/dev/null)" ]] \
     || ! grep -qF "$pin_f6b_sess/.hold" "$TEST_ENV_DIR/pin_f6b_${pin_f6b_phase}.log" \
     || grep -qF 'Restoration complete!' "$TEST_ENV_DIR/pin_f6b_${pin_f6b_phase}.log"; then
    echo -e "${RED}FAIL: no-Python fallback followed or deleted a symlinked .hold (${pin_f6b_phase}).${NC}"
    cat "$TEST_ENV_DIR/pin_f6b_${pin_f6b_phase}.log" 2>/dev/null || true
    exit 1
  fi
done

# (f6c) Python retire-session: a SIGTERM delivered right after os.rmdir removes
# the pinned session must stay masked through exit(0) so restore exits 0 with
# no error printed and leaves no .restore-meta.* files behind.
setup_mock_env
pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
pin_f6c_sess="$pin_qbase/2026-04-09_00-00-03"
pin_f6c_dest="$MOCK_HOME/.cache/pin_f6c_dest"
mkdir -p "$pin_f6c_sess/0_F6c"
printf 'f6c-payload\n' > "$pin_f6c_sess/0_F6c/item.txt"
printf 'full|0_F6c|%s|false|%s|%s\n' "$pin_f6c_dest" "$(id -u)" "$(id -g)" > "$pin_f6c_sess/quarantine.meta"
printf 'held-f6c\n' > "$pin_f6c_sess/.hold"
pin_f6c_marker="$TEST_ENV_DIR/pin_f6c_signaled"
rm -f "$pin_f6c_marker"
cat > "$TEST_ENV_DIR/bin/python3" <<'PIN_F6C_PY'
#!/usr/bin/env bash
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
if [[ "${1:-}" == "-IBS" && "${2:-}" == "-c" && "${4:-}" == "retire-session" ]]; then
  shim='import os as _o, signal as _s
_orig_rmdir = _o.rmdir
def _wrapped_rmdir(*a, **k):
  r = _orig_rmdir(*a, **k)
  open(_o.environ["PIN_F6C_MARKER"], "w").close()
  _o.kill(_o.getpid(), _s.SIGTERM)
  return r
_o.rmdir = _wrapped_rmdir'
  exec "$real_py" "$1" "$2" "$shim"$'\n'"$3" "${@:4}"
fi
exec "$real_py" "$@"
PIN_F6C_PY
chmod +x "$TEST_ENV_DIR/bin/python3"
pin_f6c_ok=true
PIN_F6C_MARKER="$pin_f6c_marker" \
  run_test_case "Quarantine And Restore Pin Session Identity (F6C Python retire-session SIGTERM After rmdir Exits 0)" 0 "pin_f6c.log" \
    --restore 2026-04-09_00-00-03 || pin_f6c_ok=false
rm -f "$TEST_ENV_DIR/bin/python3"
if [[ "$pin_f6c_ok" != true || ! -e "$pin_f6c_marker" ]] \
   || ! grep -qx 'f6c-payload' "$pin_f6c_dest/item.txt" \
   || [[ -e "$pin_f6c_sess" ]] \
   || [[ -d "$pin_qbase" && -n "$(find "$pin_qbase" -maxdepth 1 -name '.restore-meta.*' -print -quit 2>/dev/null)" ]] \
   || grep -qF 'Error:' "$TEST_ENV_DIR/pin_f6c.log" \
   || ! grep -qF 'Restoration complete!' "$TEST_ENV_DIR/pin_f6c.log"; then
  echo -e "${RED}FAIL: SIGTERM after Python retire-session rmdir reported a retirement error or failed restore.${NC}"
  cat "$TEST_ENV_DIR/pin_f6c.log" 2>/dev/null || true
  exit 1
fi

# (f6d) No-Python retirement fallback: a SIGTERM arriving while stat'ing the
# mktemp placeholder in the .aged-manifest.* stash loop must not abort on an
# unbound array element under set -u; it must restore all stashed entries and
# remove the 0-byte placeholder.
setup_mock_env
pin_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
pin_f6d_sess="$pin_qbase/2026-04-09_00-00-04"
pin_f6d_dest="$MOCK_HOME/.cache/pin_f6d_dest"
mkdir -p "$pin_f6d_sess/0_F6d"
printf 'f6d-payload\n' > "$pin_f6d_sess/0_F6d/item.txt"
printf 'full|0_F6d|%s|false|%s|%s\n' "$pin_f6d_dest" "$(id -u)" "$(id -g)" > "$pin_f6d_sess/quarantine.meta"
printf 'held-f6d\n' > "$pin_f6d_sess/.hold"
printf 'manifest-a-f6d\n' > "$pin_f6d_sess/.aged-manifest.0_F6d"
printf 'manifest-b-f6d\n' > "$pin_f6d_sess/.aged-manifest.1_F6d"
cp -- "$pin_f6d_sess/quarantine.meta" "$TEST_ENV_DIR/pin_f6d_meta.before"
pin_f6d_meta_ino=$(stat -c '%i' -- "$pin_f6d_sess/quarantine.meta")
pin_f6d_hold_ino=$(stat -c '%i' -- "$pin_f6d_sess/.hold")
pin_f6d_man0_ino=$(stat -c '%i' -- "$pin_f6d_sess/.aged-manifest.0_F6d")
pin_f6d_man1_ino=$(stat -c '%i' -- "$pin_f6d_sess/.aged-manifest.1_F6d")
cat > "$TEST_ENV_DIR/pin_f6_hide_py.env" <<'PIN_F6D_HIDE_PY'
command() {
  if [[ "$*" == "-v python3" ]]; then return 1; fi
  builtin command "$@"
}
python3() { return 127; }
PIN_F6D_HIDE_PY
pin_f6d_marker="$TEST_ENV_DIR/pin_f6d_signaled"
pin_f6d_count="$TEST_ENV_DIR/pin_f6d_stat_count"
rm -f "$pin_f6d_marker" "$pin_f6d_count"
cat > "$TEST_ENV_DIR/bin/stat" <<'PIN_F6D_STAT'
#!/usr/bin/env bash
real_stat=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v stat)
if [[ "${1:-}" == "-c" && "${2:-}" == "%d:%i" \
      && "${!#}" == /proc/self/fd/*/.restore-meta.* \
      && ! -e "$PIN_F6D_MARKER" ]]; then
  cnt=0
  [[ -f "$PIN_F6D_COUNT" ]] && cnt=$(cat "$PIN_F6D_COUNT")
  cnt=$((cnt + 1))
  printf '%s' "$cnt" > "$PIN_F6D_COUNT"
  # 1: quarantine.meta, 2: .hold, 3: first .aged-manifest.*, 4: second .aged-manifest.*
  if [[ "$cnt" -eq 4 ]]; then
    p="$PPID"
    while [[ "$p" -gt 1 ]]; do
      sigcgt=$(awk '/^SigCgt:/{print $2}' "/proc/$p/status" 2>/dev/null || true)
      if [[ -n "$sigcgt" ]] && (( (16#$sigcgt & 0x4000) != 0 )); then
        : > "$PIN_F6D_MARKER"
        kill -TERM "$p"
        exit 143
      fi
      p=$(awk '/^PPid:/{print $2}' "/proc/$p/status" 2>/dev/null || echo 0)
    done
  fi
fi
exec "$real_stat" "$@"
PIN_F6D_STAT
chmod +x "$TEST_ENV_DIR/bin/stat"
pin_f6d_ok=true
BASH_ENV="$TEST_ENV_DIR/pin_f6_hide_py.env" PIN_F6D_MARKER="$pin_f6d_marker" PIN_F6D_COUNT="$pin_f6d_count" \
  run_test_case "Quarantine And Restore Pin Session Identity (F6D Fallback Sidecar Stash Signal Restores Without Unbound Abort)" 1 "pin_f6d.log" \
    --restore 2026-04-09_00-00-04 || pin_f6d_ok=false
rm -f "$TEST_ENV_DIR/bin/stat" "$TEST_ENV_DIR/pin_f6_hide_py.env"
if [[ "$pin_f6d_ok" != true || ! -e "$pin_f6d_marker" ]] \
   || ! grep -qx 'f6d-payload' "$pin_f6d_dest/item.txt" \
   || grep -qi 'unbound variable' "$TEST_ENV_DIR/pin_f6d.log" \
   || ! cmp -s "$pin_f6d_sess/quarantine.meta" "$TEST_ENV_DIR/pin_f6d_meta.before" \
   || [[ "$(stat -c '%i' -- "$pin_f6d_sess/quarantine.meta")" != "$pin_f6d_meta_ino" ]] \
   || ! grep -qx 'held-f6d' "$pin_f6d_sess/.hold" \
   || [[ "$(stat -c '%i' -- "$pin_f6d_sess/.hold")" != "$pin_f6d_hold_ino" ]] \
   || ! grep -qx 'manifest-a-f6d' "$pin_f6d_sess/.aged-manifest.0_F6d" \
   || [[ "$(stat -c '%i' -- "$pin_f6d_sess/.aged-manifest.0_F6d")" != "$pin_f6d_man0_ino" ]] \
   || ! grep -qx 'manifest-b-f6d' "$pin_f6d_sess/.aged-manifest.1_F6d" \
   || [[ "$(stat -c '%i' -- "$pin_f6d_sess/.aged-manifest.1_F6d")" != "$pin_f6d_man1_ino" ]] \
   || [[ -n "$(find "$pin_qbase" -maxdepth 1 -name '.restore-meta.*' -print -quit 2>/dev/null)" ]]; then
  echo -e "${RED}FAIL: signal during fallback sidecar stash aborted on unbound variable, failed to restore files, or leaked a placeholder.${NC}"
  cat "$TEST_ENV_DIR/pin_f6d.log" 2>/dev/null || true
  exit 1
fi

# (f6e) Direct-root (EUID == 0) moves must always use _PAYLOAD_MOVE_PY when
# python3 is available, even when py_pin_args is empty (pre-restore conflict
# backups and rollbacks outside pinned quarantine directories).
setup_mock_env
pin_f6e_dir="$MOCK_HOME/.cache/pin_f6e"
pin_f6e_src="$pin_f6e_dir/live.txt"
pin_f6e_dst="$pin_f6e_dir/live.txt.pre-restore-2026-04-09_00-00-05"
mkdir -p "$pin_f6e_dir"
printf 'f6e-root-move\n' > "$pin_f6e_src"
pin_f6e_mv_log="$TEST_ENV_DIR/pin_f6e_mv.log"
pin_f6e_py_log="$TEST_ENV_DIR/pin_f6e_py.log"
: > "$pin_f6e_mv_log"
: > "$pin_f6e_py_log"
cat > "$TEST_ENV_DIR/bin/mv" <<'PIN_F6E_MV'
#!/usr/bin/env bash
echo "mv $*" >> "$PIN_F6E_MV_LOG"
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
exec "$real_mv" "$@"
PIN_F6E_MV
cat > "$TEST_ENV_DIR/bin/python3" <<'PIN_F6E_PY'
#!/usr/bin/env bash
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
  echo "mover" >> "$PIN_F6E_PY_LOG"
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
PIN_F6E_PY
chmod +x "$TEST_ENV_DIR/bin/mv" "$TEST_ENV_DIR/bin/python3"
pin_f6e_harness="$TEST_ENV_DIR/pin_f6e_driver.sh"
python3 - "$CLEANER_SH" "$pin_f6e_harness" "$EUID" <<'PIN_F6E_EXTRACT'
import sys
from pathlib import Path

cleaner_text = Path(sys.argv[1]).read_text(encoding="utf-8")
out_path = Path(sys.argv[2])
cur_euid = int(sys.argv[3])
lines = cleaner_text.splitlines()

py_start = next(i for i, l in enumerate(lines) if l.startswith("readonly _PAYLOAD_MOVE_PY='"))
py_end = next(i for i in range(py_start + 1, len(lines)) if lines[i] == "unset _payload_move_py_build")
parts = ["\n".join(lines[py_start:py_end + 1])]

for fn in ("_mv_lacks_no_copy", "_mv_noreplace_rename_only", "_payload_rename_same_fs", "_move_payload_noreplace"):
    s = next(i for i, l in enumerate(lines) if l.startswith(f"{fn}() {{"))
    e = next(i for i in range(s + 1, len(lines)) if lines[i] == "}")
    body = "\n".join(lines[s:e + 1])
    if fn == "_move_payload_noreplace" and cur_euid != 0:
        patched = body.replace('"$EUID"', '"0"')
        assert patched != body, "expected $EUID check in _move_payload_noreplace"
        body = patched
    parts.append(body)

parts.append('_QUARANTINE_BASE_PHYS="" _QUARANTINE_BASE_ID="" _QUARANTINE_SESSION_PATH="" _QUARANTINE_SESSION_ID=""')
parts.append('_move_payload_noreplace false "$1" "$2"')
out_path.write_text("#!/usr/bin/env bash\nset -euo pipefail\n" + "\n".join(parts) + "\n", encoding="utf-8")
PIN_F6E_EXTRACT
pin_f6e_rc=0
pin_f6e_path="$TEST_ENV_DIR/bin:$PATH"
PATH="$pin_f6e_path" TEST_ENV_DIR="$TEST_ENV_DIR" \
  PIN_F6E_MV_LOG="$pin_f6e_mv_log" PIN_F6E_PY_LOG="$pin_f6e_py_log" \
  bash "$pin_f6e_harness" "$pin_f6e_src" "$pin_f6e_dst" 2>"$TEST_ENV_DIR/pin_f6e.err" || pin_f6e_rc=$?
rm -f "$TEST_ENV_DIR/bin/mv" "$TEST_ENV_DIR/bin/python3" "$pin_f6e_harness"
pin_f6e_py_count=$(wc -l < "$pin_f6e_py_log" 2>/dev/null || echo 0)
if [[ "$pin_f6e_rc" -ne 0 ]] \
   || [[ -e "$pin_f6e_src" ]] \
   || ! grep -qx 'f6e-root-move' "$pin_f6e_dst" \
   || [[ -s "$pin_f6e_mv_log" ]] \
   || [[ "$pin_f6e_py_count" -ne 1 ]]; then
  echo -e "${RED}FAIL: direct-root move with empty py_pin_args took the plain mv fast path (py_count=${pin_f6e_py_count}, rc=${pin_f6e_rc}).${NC}"
  cat "$pin_f6e_mv_log" "$pin_f6e_py_log" "$TEST_ENV_DIR/pin_f6e.err" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: quarantine and restore pin session identity across staging, moves, compaction, selection, and non-recursive retirement.${NC}"

# Privileged full and aged restores with missing multi-level destination parent
# directories must chown every newly created parent deepest-first only after the
# payload is published and chowned, leave pre-existing ancestors untouched, skip
# parent chown on failed restores, refuse mid-restore ancestor symlink swaps, and
# keep single-line MOCK_SUDO_LOG entries with zero extra parent chown when parents exist.
echo -e "\n${BOLD}Test Case: Privileged Restore Chowns Newly Created Destination Parent Directories${NC}"
setup_mock_env
mp_uid=33
mp_gid=33
# (a) Privileged full and aged restores with multi-level missing parents.
mp_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-04-10_00-00-01"
mp_exist_full="$MOCK_HOME/mp_exist_full"
mp_exist_aged="$MOCK_HOME/mp_exist_aged"
mp_full_a="$mp_exist_full/miss_full_a"
mp_full_b="$mp_full_a/miss_full_b"
mp_full_target="$mp_full_b/target_full"
mp_aged_a="$mp_exist_aged/miss_aged_a"
mp_aged_b="$mp_aged_a/miss_aged_b"
mp_aged_target="$mp_aged_b/target_aged"
mkdir -p "$mp_session/0_FullDir/sub" "$mp_session/1_AgedDir/sub" "$mp_exist_full" "$mp_exist_aged"
printf 'mp-full-payload\n' > "$mp_session/0_FullDir/sub/payload.txt"
printf 'mp-aged-leaf\n' > "$mp_session/1_AgedDir/sub/leaf.txt"
cat > "$mp_session/quarantine.meta" <<EOF
full|0_FullDir|$mp_full_target|true|$mp_uid|$mp_gid
aged|1_AgedDir|$mp_aged_target|true|$mp_uid|$mp_gid
EOF
mp_sudo_log="$TEST_ENV_DIR/mp_ok_sudo.log"
mp_chown_log="$TEST_ENV_DIR/mp_ok_chown.log"
: > "$mp_sudo_log"
: > "$mp_chown_log"
cat > "$TEST_ENV_DIR/bin/chown" <<'MP_CHOWN'
#!/usr/bin/env bash
if [[ -n "${MP_CHOWN_LOG:-}" ]]; then
  printf '%s|%s\n' "$PWD" "$*" >> "$MP_CHOWN_LOG"
fi
exec /usr/bin/chown "$@"
MP_CHOWN
chmod +x "$TEST_ENV_DIR/bin/chown"
export MOCK_SUDO_LOG="$mp_sudo_log"
export MP_CHOWN_LOG="$mp_chown_log"
mp_ok=true
run_test_case "Privileged Full And Aged Restore Chowns Missing Parents" 0 "mp_ok_restore.log" \
  --restore 2026-04-10_00-00-01 || mp_ok=false
unset MOCK_SUDO_LOG MP_CHOWN_LOG
if [[ "$mp_ok" != true ]] \
   || ! grep -qx 'mp-full-payload' "$mp_full_target/sub/payload.txt" \
   || ! grep -qx 'mp-aged-leaf' "$mp_aged_target/sub/leaf.txt" \
   || [[ -e "$mp_session" ]] \
   || [[ "$(stat -c %a "$mp_full_a")" != 700 ]] \
   || [[ "$(stat -c %a "$mp_full_b")" != 700 ]] \
   || [[ "$(stat -c %a "$mp_aged_a")" != 700 ]] \
   || [[ "$(stat -c %a "$mp_aged_b")" != 700 ]] \
   || [[ "$(stat -c %a "$mp_aged_target")" != 700 ]] \
   || [[ "$(stat -c %a "$mp_aged_target/sub")" != 700 ]] \
   || ! python3 - "$mp_chown_log" "$mp_sudo_log" "$MOCK_HOME" \
        "$mp_exist_full" "$mp_full_a" "$mp_full_b" "$mp_full_target" \
        "$mp_exist_aged" "$mp_aged_a" "$mp_aged_b" "$mp_aged_target" <<'MP_OK_PY'; then
import os, sys
chown_log, sudo_log, home = sys.argv[1:4]
exist_full, full_a, full_b, full_target = sys.argv[4:8]
exist_aged, aged_a, aged_b, aged_target = sys.argv[8:12]

entries = []
for raw in open(chown_log, encoding="utf-8").read().splitlines():
    cwd, args = raw.split("|", 1)
    toks = args.split()
    assert toks[0] == "-h", raw
    target = toks[-1]
    resolved = os.path.normpath(os.path.join(cwd, target)) if not os.path.isabs(target) else os.path.normpath(target)
    entries.append((resolved, args))

paths = [p for p, _ in entries]
for untouched in (home, exist_full, exist_aged):
    assert untouched not in paths, (untouched, entries)

# Full restore: payload chowned first, then miss_full_b before miss_full_a.
p_full_file = paths.index(os.path.normpath(os.path.join(full_target, "sub/payload.txt")))
p_full_sub = paths.index(os.path.normpath(os.path.join(full_target, "sub")))
p_full_tgt = paths.index(os.path.normpath(full_target))
p_full_b = paths.index(os.path.normpath(full_b))
p_full_a = paths.index(os.path.normpath(full_a))
assert p_full_file < p_full_sub < p_full_tgt < p_full_b < p_full_a, (p_full_file, p_full_sub, p_full_tgt, p_full_b, p_full_a, entries)
assert entries[p_full_b][1] == f"-h 33:33 -- {full_b}", entries[p_full_b]
assert entries[p_full_a][1] == f"-h 33:33 -- {full_a}", entries[p_full_a]

# Aged restore: leaf chowned first, then sub < target < miss_aged_b < miss_aged_a.
p_aged_leaf = paths.index(os.path.normpath(os.path.join(aged_target, "sub/leaf.txt")))
p_aged_sub = paths.index(os.path.normpath(os.path.join(aged_target, "sub")))
p_aged_tgt = paths.index(os.path.normpath(aged_target))
p_aged_b = paths.index(os.path.normpath(aged_b))
p_aged_a = paths.index(os.path.normpath(aged_a))
assert p_aged_leaf < p_aged_sub < p_aged_tgt < p_aged_b < p_aged_a, (p_aged_leaf, p_aged_sub, p_aged_tgt, p_aged_b, p_aged_a, entries)
assert entries[p_aged_b][1] == f"-h 33:33 -- {aged_b}", entries[p_aged_b]
assert entries[p_aged_a][1] == f"-h 33:33 -- {aged_a}", entries[p_aged_a]

# _restore_mkdir_components stays a single-line sudo invocation in MOCK_SUDO_LOG.
sudo_lines = open(sudo_log, encoding="utf-8").read().splitlines()
mkdir_lines = [ln for ln in sudo_lines if ln.startswith("bash -c umask 077; target=$1;")]
assert len(mkdir_lines) == 2, mkdir_lines
MP_OK_PY
  echo -e "${RED}FAIL: privileged full/aged restore did not chown missing parents deepest-first after payload chown.${NC}"
  cat "$TEST_ENV_DIR/mp_ok_restore.log" "$mp_chown_log" "$mp_sudo_log" 2>/dev/null || true
  rm -f "$TEST_ENV_DIR/bin/chown"
  exit 1
fi

# (b) Failed privileged full and aged restores must never chown newly created parent directories.
mp_fail_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-04-10_00-00-02"
mp_fail_exist="$MOCK_HOME/mp_fail_exist"
mp_fail_full="$mp_fail_exist/miss_ff_a/miss_ff_b/target_ff"
mp_fail_aged="$mp_fail_exist/miss_af_a/miss_af_b/target_af"
mkdir -p "$mp_fail_session/0_FailFull" "$mp_fail_session/1_FailAged/sub" "$mp_fail_exist"
printf 'fail-full\n' > "$mp_fail_session/0_FailFull/item.txt"
printf 'fail-aged\n' > "$mp_fail_session/1_FailAged/sub/leaf.txt"
cat > "$mp_fail_session/quarantine.meta" <<EOF
full|0_FailFull|$mp_fail_full|true|$mp_uid|$mp_gid
aged|1_FailAged|$mp_fail_aged|true|$mp_uid|$mp_gid
EOF
mp_fail_chown_log="$TEST_ENV_DIR/mp_fail_chown.log"
: > "$mp_fail_chown_log"
cat > "$TEST_ENV_DIR/bin/python3" <<'MP_FAIL_PY'
#!/usr/bin/env bash
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
  exit 1
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
MP_FAIL_PY
chmod +x "$TEST_ENV_DIR/bin/python3"
export MP_CHOWN_LOG="$mp_fail_chown_log"
mp_fail_ok=true
run_test_case "Failed Privileged Full And Aged Restore Skips Parent Chown" 1 "mp_fail_restore.log" \
  --restore 2026-04-10_00-00-02 || mp_fail_ok=false
unset MP_CHOWN_LOG
rm -f "$TEST_ENV_DIR/bin/python3"
if [[ "$mp_fail_ok" != true ]] \
   || [[ -s "$mp_fail_chown_log" ]] \
   || ! grep -qx 'fail-full' "$mp_fail_session/0_FailFull/item.txt" \
   || ! grep -qx 'fail-aged' "$mp_fail_session/1_FailAged/sub/leaf.txt"; then
  echo -e "${RED}FAIL: failed privileged full/aged restore chowned directories or lost staged payload.${NC}"
  cat "$TEST_ENV_DIR/mp_fail_restore.log" "$mp_fail_chown_log" 2>/dev/null || true
  rm -f "$TEST_ENV_DIR/bin/chown"
  exit 1
fi
# The failed attempt must prune the empty parents it created (never the
# pre-existing ancestor), so the retry recreates them and chowns them.
if [[ -e "$mp_fail_exist/miss_ff_a" || -L "$mp_fail_exist/miss_ff_a" ]] \
   || [[ -e "$mp_fail_exist/miss_af_a" || -L "$mp_fail_exist/miss_af_a" ]] \
   || [[ ! -d "$mp_fail_exist" ]]; then
  echo -e "${RED}FAIL: failed privileged full/aged restore left newly created parent directories behind or removed an existing ancestor.${NC}"
  ls -laR "$mp_fail_exist" 2>/dev/null || true
  cat "$TEST_ENV_DIR/mp_fail_restore.log" 2>/dev/null || true
  rm -f "$TEST_ENV_DIR/bin/chown"
  exit 1
fi
mp_retry_chown_log="$TEST_ENV_DIR/mp_retry_chown.log"
: > "$mp_retry_chown_log"
export MP_CHOWN_LOG="$mp_retry_chown_log"
mp_retry_ok=true
run_test_case "Retried Privileged Full And Aged Restore Chowns Recreated Parents" 0 "mp_retry_restore.log" \
  --restore 2026-04-10_00-00-02 || mp_retry_ok=false
unset MP_CHOWN_LOG
if [[ "$mp_retry_ok" != true ]] \
   || ! grep -qx 'fail-full' "$mp_fail_full/item.txt" \
   || ! grep -qx 'fail-aged' "$mp_fail_aged/sub/leaf.txt" \
   || ! python3 - "$mp_retry_chown_log" "$mp_fail_exist" <<'MP_RETRY_PY'; then
import os, sys
chown_log, exist = sys.argv[1:3]
paths = []
for raw in open(chown_log, encoding="utf-8").read().splitlines():
    cwd, args = raw.split("|", 1)
    target = args.split()[-1]
    paths.append(os.path.normpath(target if os.path.isabs(target) else os.path.join(cwd, target)))
assert exist not in paths, paths
for a, b, leaf in (("miss_ff_a", "miss_ff_b", "target_ff/item.txt"),
                   ("miss_af_a", "miss_af_b", "target_af/sub/leaf.txt")):
    pa = paths.index(os.path.join(exist, a))
    pb = paths.index(os.path.join(exist, a, b))
    pl = paths.index(os.path.join(exist, a, b, leaf))
    assert pl < pb < pa, (a, pl, pb, pa, paths)
MP_RETRY_PY
  echo -e "${RED}FAIL: retried privileged full/aged restore did not restore payloads or chown recreated parents deepest-first.${NC}"
  cat "$TEST_ENV_DIR/mp_retry_restore.log" "$mp_retry_chown_log" 2>/dev/null || true
  rm -f "$TEST_ENV_DIR/bin/chown"
  exit 1
fi

# (c) Ancestor-symlink swap between payload chown and parent chown on privileged
# full restore must refuse to chown directories inside the swapped canary tree.
mp_swap_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-04-10_00-00-03"
mp_swap_exist="$MOCK_HOME/mp_swap_exist"
mp_swap_canary="$OUTSIDE_DIR/mp_swap_canary"
mp_swap_a="$mp_swap_exist/miss_s_a"
mp_swap_b="$mp_swap_a/miss_s_b"
mp_swap_target="$mp_swap_b/target_s"
mkdir -p "$mp_swap_session/0_SwapFull" "$mp_swap_exist" "$mp_swap_canary/miss_s_a/miss_s_b"
printf 'swap-full-payload\n' > "$mp_swap_session/0_SwapFull/item.txt"
printf 'canary-secret\n' > "$mp_swap_canary/miss_s_a/miss_s_b/secret.txt"
printf 'full|0_SwapFull|%s|true|%s|%s\n' "$mp_swap_target" "$mp_uid" "$mp_gid" > "$mp_swap_session/quarantine.meta"
mp_swap_chown_log="$TEST_ENV_DIR/mp_swap_chown.log"
mp_swap_find_seen="$TEST_ENV_DIR/mp_swap_find_seen"
mp_swap_done="$TEST_ENV_DIR/mp_swap_done"
: > "$mp_swap_chown_log"
rm -f "$mp_swap_find_seen" "$mp_swap_done"
cat > "$TEST_ENV_DIR/mp_swap_hook.sh" <<'MP_SWAP_HOOK'
#!/usr/bin/env bash
if [[ "${1:-}" == "find" && "$*" == *"target_s"* ]]; then
  : > "$MP_SWAP_FIND_SEEN"
elif [[ -e "$MP_SWAP_FIND_SEEN" && ! -e "$MP_SWAP_DONE" && "${1:-}" == "bash" && "$*" == *"chown -h"* ]]; then
  : > "$MP_SWAP_DONE"
  mv -T -- "$MP_SWAP_EXIST" "${MP_SWAP_EXIST}.aside"
  ln -s -- "$MP_SWAP_CANARY" "$MP_SWAP_EXIST"
fi
MP_SWAP_HOOK
chmod +x "$TEST_ENV_DIR/mp_swap_hook.sh"
export MOCK_SUDO_BEFORE="$TEST_ENV_DIR/mp_swap_hook.sh"
export MP_CHOWN_LOG="$mp_swap_chown_log"
export MP_SWAP_FIND_SEEN="$mp_swap_find_seen"
export MP_SWAP_DONE="$mp_swap_done"
export MP_SWAP_EXIST="$mp_swap_exist"
export MP_SWAP_CANARY="$mp_swap_canary"
mp_swap_ok=true
run_test_case "Privileged Full Parent Chown Refuses Swapped Ancestor" 0 "mp_swap_restore.log" \
  --restore 2026-04-10_00-00-03 || mp_swap_ok=false
unset MOCK_SUDO_BEFORE MP_CHOWN_LOG MP_SWAP_FIND_SEEN MP_SWAP_DONE MP_SWAP_EXIST MP_SWAP_CANARY
if [[ "$mp_swap_ok" != true ]] \
   || [[ ! -e "$mp_swap_done" ]] \
   || [[ ! -L "$mp_swap_exist" ]] \
   || ! grep -qx 'canary-secret' "$mp_swap_canary/miss_s_a/miss_s_b/secret.txt" \
   || ! grep -qx 'swap-full-payload' "${mp_swap_exist}.aside/miss_s_a/miss_s_b/target_s/item.txt" \
   || grep -qF -- "-h 33:33 -- $mp_swap_b" "$mp_swap_chown_log" \
   || grep -qF -- "-h 33:33 -- $mp_swap_a" "$mp_swap_chown_log"; then
  echo -e "${RED}FAIL: privileged full parent chown followed a swapped symlinked ancestor into the canary tree.${NC}"
  cat "$TEST_ENV_DIR/mp_swap_restore.log" "$mp_swap_chown_log" 2>/dev/null || true
  rm -f "$TEST_ENV_DIR/bin/chown"
  exit 1
fi

# (d) Privileged full restore with pre-existing parent emits no extra parent
# chown sudo call and keeps _restore_mkdir_components single-line in MOCK_SUDO_LOG.
mp_ex_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-04-10_00-00-04"
mp_ex_parent="$MOCK_HOME/mp_existing_parent"
mkdir -p "$mp_ex_session/0_ExFull" "$mp_ex_parent"
printf 'existing-parent-payload\n' > "$mp_ex_session/0_ExFull/item.txt"
printf 'full|0_ExFull|%s/target_ex|true|%s|%s\n' "$mp_ex_parent" "$mp_uid" "$mp_gid" > "$mp_ex_session/quarantine.meta"
mp_ex_sudo_log="$TEST_ENV_DIR/mp_ex_sudo.log"
mp_ex_chown_log="$TEST_ENV_DIR/mp_ex_chown.log"
: > "$mp_ex_sudo_log"
: > "$mp_ex_chown_log"
export MOCK_SUDO_LOG="$mp_ex_sudo_log"
export MP_CHOWN_LOG="$mp_ex_chown_log"
mp_ex_ok=true
run_test_case "Privileged Full Restore Existing Parent Skips Extra Chown" 0 "mp_ex_restore.log" \
  --restore 2026-04-10_00-00-04 || mp_ex_ok=false
unset MOCK_SUDO_LOG MP_CHOWN_LOG
rm -f "$TEST_ENV_DIR/bin/chown"
if [[ "$mp_ex_ok" != true ]] \
   || ! grep -qx 'existing-parent-payload' "$mp_ex_parent/target_ex/item.txt" \
   || grep -qF 'for d in "$@"' "$mp_ex_sudo_log" \
   || grep -qF -- " $mp_ex_parent" "$mp_ex_chown_log" \
   || [[ "$(grep -c '^bash -c umask 077; target=' "$mp_ex_sudo_log" || true)" -ne 1 ]]; then
  echo -e "${RED}FAIL: privileged full restore with existing parent emitted unexpected parent chown or multiline mkdir sudo call.${NC}"
  cat "$TEST_ENV_DIR/mp_ex_restore.log" "$mp_ex_sudo_log" "$mp_ex_chown_log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: privileged full and aged restores chown newly created parents deepest-first after payload chown and honor failure, swap, and existing-parent guards.${NC}"
