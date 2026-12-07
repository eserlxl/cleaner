# shellcheck shell=bash
# SPDX-License-Identifier: GPL-3.0-or-later
# shellcheck source=tests/lib/harness.sh
[[ -n "${CLEANER_TEST_HARNESS_LOADED:-}" ]] || source "$(dirname "${BASH_SOURCE[0]}")/../lib/harness.sh"

# --- Executing Test Cases ---

echo -e "\n${BOLD}Test Case: Physical Aliases of System Directories${NC}"
(
  # Call only the classifier so the test never runs cleanup on a system directory.
  # shellcheck source=/dev/null
  source <(sed -n -e '/^canonicalize_physical() {/,/^}/p' -e '/^check_path_safety() {/,/^}/p' "$CLEANER_SH")
  expect_safety() {
    local status=0
    check_path_safety "$1" || status=$?
    if [[ "$status" != "$2" ]]; then
      printf 'FAIL: check_path_safety %s returned %s, expected %s\n' "$1" "$status" "$2" >&2
      return 1
    fi
  }
  for dir in /bin /sbin /lib*; do
    [[ -d "$dir" ]] || continue
    physical=$(realpath -e -- "$dir")
    expect_safety "$physical" 1
    if [[ "$physical" != /lib* ]]; then
      expect_safety "$physical/.linux-cleaner-test-child-$$" 2
    fi
  done
  expect_safety "/library-linux-cleaner-test-$$" 1
)

# Give a fresh harness caller-owned paths beside its disposable fixture.
setup_mock_env
cp -- "$OUTSIDE_DIR/outside.txt" "$OUTSIDE_DIR/preview.prom"
cp -- "$OUTSIDE_DIR/outside.txt" "$OUTSIDE_DIR/run.prom"
TEST_ENV_DIR="$TEST_ENV_DIR/nested" GIT_INDEX_FILE="$OUTSIDE_DIR/index" XDG_CACHE_HOME="$OUTSIDE_DIR" \
  LINUX_CLEANER_PREVIEW_METRICS_FILE="$OUTSIDE_DIR/preview.prom" LINUX_CLEANER_METRICS_FILE="$OUTSIDE_DIR/run.prom" \
  MOCK_PACCACHE_PRUNE="$OUTSIDE_DIR/outside.txt" bash -s -- "$SCRIPT_DIR/tests/lib/harness.sh" <<'HARNESS_CASE'
source "$1"
setup_mock_env
git -C "$MOCK_HOME/tilde~test" init -q
git -C "$MOCK_HOME/tilde~test" add -- backup.txt
cat > "$TEST_ENV_DIR/packages.conf" <<'CONF'
medium|Packages|$XDG_CACHE_HOME/aurman|Mock package cache|0||action:paccache_keep1
CONF
export LINUX_CLEANER_RISK=medium
run_test_case "Caller Environment Isolation (preview)" 0 preview.log --config "$TEST_ENV_DIR/packages.conf" --dry-run
run_test_case "Caller Environment Isolation (cleanup)" 0 run.log --config "$TEST_ENV_DIR/packages.conf" --force
if [[ ! -s "$MOCK_HOME/tilde~test/.git/index" ]] || ! grep -qF 'Mock paccache called with: -rk1' "$TEST_ENV_DIR/run.log"; then
  echo -e "${RED}FAIL: the fixture index or the case-local package action is missing.${NC}"
  exit 1
fi
HARNESS_CASE
if [[ -e "$OUTSIDE_DIR/index" ]] || ! cmp -s "$OUTSIDE_DIR/outside.txt" "$OUTSIDE_DIR/preview.prom" \
   || ! cmp -s "$OUTSIDE_DIR/outside.txt" "$OUTSIDE_DIR/run.prom"; then
  echo -e "${RED}FAIL: the harness changed the caller's index, metrics or package sentinel.${NC}"
  exit 1
fi

echo -e "\n${BOLD}Test Case: Concurrent Harness Runs Share a Scratch Parent${NC}"
(
  parent="$TEST_ENV_DIR/shared parent"
  mkdir -p -- "$parent"
  printf 'original contents\n' > "$parent/keep"
  TEST_ENV_DIR="$parent" bash -s -- "$SCRIPT_DIR/tests/lib/harness.sh" <<'FIRST_RUN'
parent=$TEST_ENV_DIR
source "$1"
cd -- "$TEST_ENV_DIR"
touch .stale
setup_mock_env
[[ . -ef "$TEST_ENV_DIR" && ! -e .stale ]]
[[ "${TEST_ENV_DIR%/*}" == "$parent" && -f "$parent/keep" ]]
touch -- "$TEST_ENV_DIR/live"

# Start the second run while the first still owns its fixtures.
TEST_ENV_DIR="$parent" bash -c '
  parent=$TEST_ENV_DIR
  source "$1"
  setup_mock_env
  [[ "${TEST_ENV_DIR%/*}" == "$parent" && "$TEST_ENV_DIR" != "$2" && -f "$2/live" ]]
' _ "$1" "$TEST_ENV_DIR"
[[ -f "$TEST_ENV_DIR/live" ]]
FIRST_RUN
  grep -qx 'original contents' "$parent/keep"
  leftover=$(find "$parent" -mindepth 1 ! -name keep -print -quit)
  [[ -z "$leftover" ]]
)
echo -e "${GREEN}PASS: harness resets and exits preserve the scratch parent and sibling run.${NC}"

# Exercise the kernel mount table check without requiring mount privileges.
setup_mock_env
(
  cat > "$TEST_ENV_DIR/bin/awk" <<'MOUNT_AWK'
#!/usr/bin/env bash
if [[ "${!#}" == /proc/self/mountinfo ]]; then
  set -- "${@:1:$#-1}" "$TEST_ENV_DIR/mountinfo"
fi
real_awk=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v awk)
exec "$real_awk" "$@"
MOUNT_AWK
  chmod +x "$TEST_ENV_DIR/bin/awk"
  session="$MOCK_HOME/.cache/linux-cleaner/quarantine/mounted-session"
  trash="$MOCK_HOME/Trash"
  trees=("$MOCK_HOME/cache whole" "$MOCK_HOME/cache filtered" "$MOCK_HOME/quarantine whole"
         "$MOCK_HOME/quarantine filtered" "$trash/files/old" "$session/payload")
  trap 'find "$MOCK_HOME" -type d -name child -exec chmod u+rwx -- {} +' EXIT
  # Same device as / for bind mounts, distinct device for the nested tmpfs.
  printf '1 0 8:1 / / rw - ext4 /dev/root rw\n' > "$TEST_ENV_DIR/mountinfo"
  mount_id=10
  for tree in "${trees[@]}"; do
    mkdir -p "$tree/child/dir"
    printf 'keep\n' > "$tree/child/dir/file"
    touch -d '30 days ago' "$tree/child/dir/file"
    chmod 0555 "$tree/child"
    point="${tree// /\\040}/child"
    if [[ "$tree" == "$MOCK_HOME/cache filtered" ]]; then
      printf '2 1 0:42 / %s rw - tmpfs tmpfs rw\n' "$point"
    else
      printf '%d 1 8:1 /other %s rw - ext4 /dev/root rw\n' "$((++mount_id))" "$point"
    fi
  done >> "$TEST_ENV_DIR/mountinfo"
  mkdir -p "$trash/info" "$MOCK_HOME/cache"
  printf '[Trash Info]\nDeletionDate=2000-01-01T00:00:00\n' > "$trash/info/old.trashinfo"
  printf 'full|payload|%s/original|false|1000|1000\n' "$MOCK_HOME" > "$session/quarantine.meta"
  printf 'clean\n' > "$MOCK_HOME/cache/file"
  cat > "$TEST_ENV_DIR/mount.conf" <<'MOUNTS'
safe|Prefix sibling|$HOME/cache|ordinary target|0||
safe|Whole cache|$HOME/cache whole|directory|0||
safe|Filtered cache|$HOME/cache filtered|aged files|1||
safe|Whole quarantine|$HOME/quarantine whole|directory|0|||quarantine
safe|Filtered quarantine|$HOME/quarantine filtered|excluded files|0||exclude:*.keep|quarantine
safe|Desktop Trash|$HOME/Trash|expired entries|1||action:trash_expire
MOUNTS
  run_test_case "Mount Boundary Preview" 0 mount-preview.log --config "$TEST_ENV_DIR/mount.conf" --dry-run --json
  python3 - "$TEST_ENV_DIR/mount-preview.log" <<'PY'
import json, sys
targets = json.load(open(sys.argv[1]))["targets"]
assert [t["name"] for t in targets if t["status"] == "found"] == ["Prefix sibling"]
assert sum(t["status"] == "skipped" and "mount point" in t["reason"] for t in targets) == 5
PY
  # Publish the nested mounts after analysis, as the first target is removed.
  mv "$TEST_ENV_DIR/mountinfo" "$TEST_ENV_DIR/mounted"
  head -n 1 "$TEST_ENV_DIR/mounted" > "$TEST_ENV_DIR/mountinfo"
  cat > "$TEST_ENV_DIR/bin/rm" <<'MOUNT_RM'
#!/usr/bin/env bash
if [[ "${!#}" == "$HOME/cache" ]]; then
  cp -- "$TEST_ENV_DIR/mounted" "$TEST_ENV_DIR/mountinfo" || exit 1
fi
real_rm=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v rm)
exec "$real_rm" "$@"
MOUNT_RM
  chmod +x "$TEST_ENV_DIR/bin/rm"
  run_test_case "Recursive Cleanup Mount Boundaries" 0 mount.log --config "$TEST_ENV_DIR/mount.conf" --force
  run_test_case "Purge Session Mount Boundary" 1 mount-purge.log --purge-sessions mounted-session --force
  for tree in "${trees[@]}"; do
    [[ "$(stat -c %a -- "$tree/child")" == 555 ]] && grep -qx keep "$tree/child/dir/file" || exit 1
  done
  for name in 'Whole cache' 'Filtered cache' 'Whole quarantine' 'Filtered quarantine' 'Desktop Trash'; do
    grep -F "$name" "$TEST_ENV_DIR/mount.log" | grep -F 'mount point' >/dev/null || exit 1
  done
  grep -F "$session" "$TEST_ENV_DIR/mount-purge.log" | grep -F 'mount point' >/dev/null
  [[ ! -e "$MOCK_HOME/cache" && -f "$trash/info/old.trashinfo" && -s "$session/quarantine.meta" ]]
  mkdir -p "${session%/*}/older"
  printf 'keep\n' > "${session%/*}/older/file"
  run_test_case "Purge Size Budget Mount Boundary" 1 mount-budget.log --purge-sessions max-size:1 --force
  grep -F 'mount point' "$TEST_ENV_DIR/mount-budget.log" >/dev/null
  [[ -f "${session%/*}/older/file" ]]
  : > "$TEST_ENV_DIR/mountinfo"
  run_test_case "Empty Mount Table Refuses Cleanup" 0 mount-unknown.log \
    --config "$TEST_ENV_DIR/mount.conf" --only-target-exact 'Whole cache' --force
  grep -F 'cannot verify mount points' "$TEST_ENV_DIR/mount-unknown.log" >/dev/null
  [[ -f "${trees[0]}/child/dir/file" && "$(stat -c %a -- "${trees[0]}/child")" == 555 ]]
  # Valid 9-field empty-source mountinfo entries (containers, Flatpak, bubblewrap)
  # must pass verification while still enforcing nested mount boundaries.
  mkdir -p "$MOCK_HOME/cache"
  printf 'clean\n' > "$MOCK_HOME/cache/file"
  point="${trees[0]// /\\040}/child"
  {
    printf '984 925 0:125 / / rw,relatime - tmpfs  rw,nosuid,nodev\n'
    printf '985 984 0:126 / /dev/shm rw,relatime shared:1 - tmpfs  rw,nosuid,nodev\n'
    printf '986 984 0:127 / %s rw,relatime - tmpfs  rw,nosuid,nodev\n' "$point"
  } > "$TEST_ENV_DIR/mountinfo"
  run_test_case "Empty-Source 9-Field Mountinfo Preview" 0 mount-9field.log \
    --config "$TEST_ENV_DIR/mount.conf" --dry-run --json
  python3 - "$TEST_ENV_DIR/mount-9field.log" <<'PY'
import json, sys
by_name = {t["name"]: t for t in json.load(open(sys.argv[1]))["targets"]}
assert by_name["Prefix sibling"]["status"] == "found", by_name["Prefix sibling"]
assert by_name["Whole cache"]["status"] == "skipped" and "mount point" in by_name["Whole cache"]["reason"], by_name["Whole cache"]
assert "cannot verify mount points" not in by_name["Whole cache"]["reason"], by_name["Whole cache"]
PY
  # Truncated (8-field), optional-truncated (9-field with sep=8), separator-less,
  # misplaced-separator, and non-absolute-mountpoint lines must still fail closed.
  for bad_case in \
    'truncated-8|984 925 0:125 / /dev/shm rw,relatime - tmpfs' \
    'truncated-opt-9|984 925 0:125 / /dev/shm rw,relatime shared:1 - tmpfs' \
    'no-sep-9|984 925 0:125 / /dev/shm rw,relatime tmpfs none rw' \
    'no-sep-10|984 925 0:125 / /dev/shm rw,relatime shared:1 tmpfs none rw' \
    'early-sep|984 925 0:125 / /dev/shm - tmpfs none rw' \
    'rel-mount|984 925 0:125 / dev/shm rw,relatime - tmpfs  rw,nosuid,nodev'; do
    bad_label=${bad_case%%|*}
    bad_line=${bad_case#*|}
    {
      printf '1 0 8:1 / / rw - ext4 /dev/root rw\n'
      printf '%s\n' "$bad_line"
    } > "$TEST_ENV_DIR/mountinfo"
    run_test_case "Malformed Mount Table Refuses Cleanup ($bad_label)" 0 "mount-bad-$bad_label.log" \
      --config "$TEST_ENV_DIR/mount.conf" --only-target-exact 'Whole cache' --force
    grep -F 'cannot verify mount points' "$TEST_ENV_DIR/mount-bad-$bad_label.log" >/dev/null
    [[ -f "${trees[0]}/child/dir/file" && "$(stat -c %a -- "${trees[0]}/child")" == 555 ]]
  done

  # Octal escapes followed by digits 0-7 (\0401, \0400, \0111, \0121) and
  # literal-backslash sequences (\134040, \134\0401) must decode literally
  # without consuming trailing octal digits or truncating on NUL.
  rm -f "$TEST_ENV_DIR/bin/rm"
  oct_tab_dir="$MOCK_HOME/octal_dir"$'\t'"1"
  oct_lf_dir="$MOCK_HOME/octal_dir"$'\n'"1"
  oct_bs040_dir="$MOCK_HOME/octal_dir\\040"
  oct_bs040x_dir="$MOCK_HOME/octal_dir\\040x"
  oct_bssp1_dir="$MOCK_HOME/octal_dir\\ 1"
  oct_trash_mounted="$MOCK_HOME/octal_trash 1"
  oct_trash_clean="$MOCK_HOME/octal_trash"
  mkdir -p \
    "$MOCK_HOME/octal_backup 1" \
    "$MOCK_HOME/octal_backup 0" \
    "$MOCK_HOME/octal_backup" \
    "$oct_tab_dir" \
    "$MOCK_HOME/octal_dirI" \
    "$oct_lf_dir" \
    "$MOCK_HOME/octal_dirQ" \
    "$oct_bs040_dir" \
    "$oct_bs040x_dir" \
    "$MOCK_HOME/octal_dir " \
    "$MOCK_HOME/octal_dir x" \
    "$oct_bssp1_dir" \
    "$oct_trash_mounted/files/old" "$oct_trash_mounted/info" \
    "$oct_trash_clean/files/old" "$oct_trash_clean/info"
  for oct_d in \
    "$MOCK_HOME/octal_backup 1" \
    "$MOCK_HOME/octal_backup 0" \
    "$MOCK_HOME/octal_backup" \
    "$oct_tab_dir" \
    "$MOCK_HOME/octal_dirI" \
    "$oct_lf_dir" \
    "$MOCK_HOME/octal_dirQ" \
    "$oct_bs040_dir" \
    "$oct_bs040x_dir" \
    "$MOCK_HOME/octal_dir " \
    "$MOCK_HOME/octal_dir x" \
    "$oct_bssp1_dir" \
    "$oct_trash_mounted/files/old" \
    "$oct_trash_clean/files/old"; do
    printf 'keep-octal\n' > "$oct_d/file"
  done
  printf '[Trash Info]\nDeletionDate=2000-01-01T00:00:00\n' > "$oct_trash_mounted/info/old.trashinfo"
  printf '[Trash Info]\nDeletionDate=2000-01-01T00:00:00\n' > "$oct_trash_clean/info/old.trashinfo"
  {
    printf '1 0 8:1 / / rw - ext4 /dev/root rw\n'
    printf '21 1 8:1 /o1 %s/octal_backup\\0401 rw - ext4 /dev/root rw\n' "$MOCK_HOME"
    printf '22 1 8:1 /o2 %s/octal_backup\\0400 rw - ext4 /dev/root rw\n' "$MOCK_HOME"
    printf '23 1 8:1 /o3 %s/octal_dir\\0111 rw - ext4 /dev/root rw\n' "$MOCK_HOME"
    printf '24 1 8:1 /o4 %s/octal_dir\\0121 rw - ext4 /dev/root rw\n' "$MOCK_HOME"
    printf '25 1 8:1 /o5 %s/octal_dir\\134040 rw - ext4 /dev/root rw\n' "$MOCK_HOME"
    printf '26 1 8:1 /o6 %s/octal_dir\\134040x rw - ext4 /dev/root rw\n' "$MOCK_HOME"
    printf '27 1 8:1 /o7 %s/octal_dir\\134\\0401 rw - ext4 /dev/root rw\n' "$MOCK_HOME"
    printf '28 1 8:1 /o8 %s/octal_trash\\0401/files/old rw - ext4 /dev/root rw\n' "$MOCK_HOME"
  } > "$TEST_ENV_DIR/mountinfo"
  # shellcheck disable=SC2016
  {
    printf 'safe|Octal Space 1|$HOME/octal_backup 1|space+1 mount|0||\n'
    printf 'safe|Octal Space 0|$HOME/octal_backup 0|space+0 mount|0||\n'
    printf 'safe|Octal Space Plain|$HOME/octal_backup|unmounted prefix|0||\n'
    printf 'safe|Octal Tab 1|$HOME/octal_dir\t1|tab+1 mount|0||\n'
    printf 'safe|Octal Tab I|$HOME/octal_dirI|unmounted I sibling|0||\n'
    printf 'safe|Octal LF Q|$HOME/octal_dirQ|unmounted Q sibling|0||\n'
    printf 'safe|Octal BS040|$HOME/octal_dir\\040|literal bs040 mount|0||\n'
    printf 'safe|Octal Space X|$HOME/octal_dir x|unmounted space x sibling|0||\n'
    printf 'safe|Octal Trash 1|$HOME/octal_trash 1|timed trash with space+1 mount|1||action:trash_expire\n'
    printf 'safe|Octal Trash Clean|$HOME/octal_trash|timed trash without mount|1||action:trash_expire\n'
  } > "$TEST_ENV_DIR/mount-octal.conf"
  run_test_case "Octal-Digit Mount Escape Preview" 0 mount-octal-preview.log \
    --config "$TEST_ENV_DIR/mount-octal.conf" --dry-run --json
  python3 - "$TEST_ENV_DIR/mount-octal-preview.log" <<'PY'
import json, sys
by_name = {t["name"]: t for t in json.load(open(sys.argv[1]))["targets"]}
for mounted in ("Octal Space 1", "Octal Space 0", "Octal Tab 1", "Octal BS040", "Octal Trash 1"):
    assert by_name[mounted]["status"] == "skipped" and "mount point" in by_name[mounted]["reason"], by_name[mounted]
for unmounted in ("Octal Space Plain", "Octal Tab I", "Octal LF Q", "Octal Space X", "Octal Trash Clean"):
    assert by_name[unmounted]["status"] == "found", by_name[unmounted]
PY
  run_test_case "Octal-Digit Mount Escape Cleanup And Timed Trash" 0 mount-octal-clean.log \
    --config "$TEST_ENV_DIR/mount-octal.conf" --action-timeout 30 --force
  for oct_keep in \
    "$MOCK_HOME/octal_backup 1" \
    "$MOCK_HOME/octal_backup 0" \
    "$oct_tab_dir" \
    "$oct_bs040_dir" \
    "$oct_trash_mounted/files/old"; do
    grep -qx 'keep-octal' "$oct_keep/file"
  done
  for oct_gone in \
    "$MOCK_HOME/octal_backup" \
    "$MOCK_HOME/octal_dirI" \
    "$MOCK_HOME/octal_dirQ" \
    "$MOCK_HOME/octal_dir x" \
    "$oct_trash_clean/files/old"; do
    [[ ! -e "$oct_gone" ]]
  done
  # Directly verify check_tree_mounts for paths that cleaner.conf cannot spell literally
  # (embedded LF in \0121, trailing space beside \134040, and combined \134\0401).
  (
    PATH="$TEST_ENV_DIR/bin:$PATH"
    # shellcheck source=/dev/null
    source <(awk '/^(with_sudo|path_is_real_dir|check_tree_mounts)\(\) \{/,/^\}/' "$CLEANER_SH")
    for oct_mounted in \
      "$MOCK_HOME/octal_backup 1" \
      "$MOCK_HOME/octal_backup 0" \
      "$oct_tab_dir" \
      "$oct_lf_dir" \
      "$oct_bs040_dir" \
      "$oct_bs040x_dir" \
      "$oct_bssp1_dir"; do
      oct_msg=""
      if oct_msg=$(check_tree_mounts false "$oct_mounted"); then
        printf 'FAIL: check_tree_mounts missed mounted path %q\n' "$oct_mounted" >&2
        exit 1
      fi
      [[ "$oct_msg" == *"mount point"* ]] || { printf 'FAIL: unexpected reason for %q: %s\n' "$oct_mounted" "$oct_msg" >&2; exit 1; }
    done
    for oct_clean in \
      "$MOCK_HOME/octal_backup" \
      "$MOCK_HOME/octal_dirI" \
      "$MOCK_HOME/octal_dirQ" \
      "$MOCK_HOME/octal_dir " \
      "$MOCK_HOME/octal_dir x"; do
      if ! check_tree_mounts false "$oct_clean" >/dev/null; then
        printf 'FAIL: check_tree_mounts falsely refused unmounted path %q\n' "$oct_clean" >&2
        exit 1
      fi
    done
  )
)

if [[ "$EUID" -ne 0 ]]; then
  # Tracked files protect the entire target, including untracked build output.
  for git_target in "\$HOME/proj/build" "\$HOME/proj/build*"; do
    setup_mock_env
    mkdir -p "$MOCK_HOME/proj/build" "$MOCK_HOME/proj/build2" "$MOCK_HOME/plain-build"
    printf 'cache\n' > "$MOCK_HOME/proj/build/CMakeCache.txt"
    printf 'old output\n' > "$MOCK_HOME/proj/build/old.bin"
    touch -d '30 days ago' "$MOCK_HOME/proj/build/old.bin"
    printf 'source\n' > "$MOCK_HOME/proj/build/tracked.c"
    git_newline_file="$MOCK_HOME/proj/build/"$'tracked\nsource.c'
    printf 'source\n' > "$git_newline_file"
    printf 'cache\n' > "$MOCK_HOME/proj/build2/CMakeCache.txt"
    printf 'ignored output\n' > "$MOCK_HOME/proj/build2/output.bin"
    printf 'output\n' > "$MOCK_HOME/plain-build/output.bin"
    printf 'build2/\n' > "$MOCK_HOME/proj/.gitignore"
    (
      export HOME="$MOCK_HOME"
      git init -q "$MOCK_HOME/proj"
      git -C "$MOCK_HOME/proj" config user.name 'Cleaner Test'
      git -C "$MOCK_HOME/proj" config user.email 'cleaner-test@example.invalid'
      git -C "$MOCK_HOME/proj" add -- build/tracked.c "$git_newline_file"
      git -C "$MOCK_HOME/proj" -c commit.gpgsign=false -c core.hooksPath=/dev/null \
        commit -qm 'Track source in build tree'
      # An untrusted repository config must never run a command during the scan.
      git -C "$MOCK_HOME/proj" config core.fsmonitor "touch '$TEST_ENV_DIR/fsmonitor_ran'; false"
    )
    rm -f "$TEST_ENV_DIR/fsmonitor_ran"
    cat > "$TEST_ENV_DIR/git_guard.conf" <<GIT_GUARD
safe|Tracked Build|$git_target|Build tree with source|0||filter:cxx_build
safe|Tracked File|\$HOME/proj/build/tracked.c|Single source file|0||
safe|Plain Build|\$HOME/plain-build|Outside any repository|0||
GIT_GUARD
    if [[ "$git_target" != *'*' ]]; then
      printf '%s\n' "safe|Ignored Build|\$HOME/proj/build2|Ignored output|0||filter:cxx_build" \
        >> "$TEST_ENV_DIR/git_guard.conf"
    fi
    if ! run_test_case "Git-Tracked Target Guard JSON ($git_target)" 0 "git_guard_json.log" \
         --config "$TEST_ENV_DIR/git_guard.conf" --json --dry-run \
       || ! python3 - "$TEST_ENV_DIR/git_guard_json.log" "$MOCK_HOME" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
home = sys.argv[2]
targets = {target["path"]: target for target in data["targets"]}
for path in (home + "/proj/build", home + "/proj/build/tracked.c"):
    assert targets[path]["status"] == "skipped", targets[path]
    assert targets[path]["bytes"] == 0, targets[path]
for path in (home + "/proj/build2", home + "/plain-build"):
    assert targets[path]["status"] == "found", targets[path]
assert data["total_reclaimable_bytes"] == sum(target["bytes"] for target in targets.values())
PY
    then
      echo -e "${RED}FAIL: Git-tracked targets were not skipped with zero reclaimable bytes.${NC}"
      cat "$TEST_ENV_DIR/git_guard_json.log"
      exit 1
    fi
    # Force the same targets with the checkout root as the inherited ceiling.
    if ! GIT_CEILING_DIRECTORIES="$MOCK_HOME/proj" \
         run_test_case "Git-Tracked Target Guard With Inherited Ceiling ($git_target)" 0 "git_guard.log" \
         --config "$TEST_ENV_DIR/git_guard.conf" --force \
       || ! grep -qF "[SKIP] Tracked Build: skipped: contains 2 git-tracked file(s) under '$MOCK_HOME/proj/build'." \
         "$TEST_ENV_DIR/git_guard.log" \
       || ! grep -qF "[SKIP] Tracked File: skipped: contains 1 git-tracked file(s)" "$TEST_ENV_DIR/git_guard.log" \
       || [[ ! -f "$MOCK_HOME/proj/build/tracked.c" || ! -f "$git_newline_file" \
          || ! -f "$MOCK_HOME/proj/build/CMakeCache.txt" || ! -f "$MOCK_HOME/proj/build/old.bin" \
          || -e "$MOCK_HOME/proj/build2" || -e "$MOCK_HOME/plain-build" \
          || -e "$TEST_ENV_DIR/fsmonitor_ran" ]]; then
      echo -e "${RED}FAIL: Git-tracked content or its untracked siblings were cleaned, or output controls were preserved.${NC}"
      cat "$TEST_ENV_DIR/git_guard.log"
      exit 1
    fi
    echo -e "${GREEN}PASS: Git-tracked targets and all contents survive --force; ignored and non-repo output is cleaned.${NC}"
  done

  # Inherited GIT_DIR / GIT_INDEX_FILE from hooks or rebase --exec must not blind the guard.
  setup_mock_env
  mkdir -p "$MOCK_HOME/proj/build" "$MOCK_HOME/plain-build" "$TEST_ENV_DIR/empty_git_dir"
  printf 'cache\n' > "$MOCK_HOME/proj/build/CMakeCache.txt"
  printf 'source\n' > "$MOCK_HOME/proj/build/tracked.c"
  printf 'output\n' > "$MOCK_HOME/plain-build/output.bin"
  HOME="$MOCK_HOME" git init -q "$MOCK_HOME/proj"
  HOME="$MOCK_HOME" git -C "$MOCK_HOME/proj" config user.name 'Cleaner Test'
  HOME="$MOCK_HOME" git -C "$MOCK_HOME/proj" config user.email 'cleaner-test@example.invalid'
  HOME="$MOCK_HOME" git -C "$MOCK_HOME/proj" add -- build/tracked.c
  HOME="$MOCK_HOME" git -C "$MOCK_HOME/proj" -c commit.gpgsign=false -c core.hooksPath=/dev/null \
    commit -qm 'Track source in build tree'
  cat > "$TEST_ENV_DIR/git_guard_env.conf" <<'GIT_GUARD_ENV'
safe|Tracked Build|$HOME/proj/build|Build tree with source|0||filter:cxx_build
safe|Tracked File|$HOME/proj/build/tracked.c|Single source file|0||
safe|Plain Build|$HOME/plain-build|Outside any repository|0||
GIT_GUARD_ENV
  export GIT_INDEX_FILE="$TEST_ENV_DIR/missing_index" GIT_DIR="$TEST_ENV_DIR/empty_git_dir"
  if ! run_test_case "Git-Tracked Target Guard Inherited Git Env" 0 "git_guard_env.log" \
       --config "$TEST_ENV_DIR/git_guard_env.conf" --force \
     || ! grep -qF "[SKIP] Tracked Build: skipped: contains 1 git-tracked file(s) under '$MOCK_HOME/proj/build'." \
       "$TEST_ENV_DIR/git_guard_env.log" \
     || ! grep -qF "[SKIP] Tracked File: skipped: contains 1 git-tracked file(s)" "$TEST_ENV_DIR/git_guard_env.log" \
     || [[ ! -f "$MOCK_HOME/proj/build/tracked.c" || ! -f "$MOCK_HOME/proj/build/CMakeCache.txt" \
        || -e "$MOCK_HOME/plain-build" ]]; then
    unset GIT_INDEX_FILE GIT_DIR
    echo -e "${RED}FAIL: Inherited GIT_DIR/GIT_INDEX_FILE blinded the git-tracked guard or preserved plain output.${NC}"
    cat "$TEST_ENV_DIR/git_guard_env.log"
    exit 1
  fi
  unset GIT_INDEX_FILE GIT_DIR
  echo -e "${GREEN}PASS: Git-tracked guard ignores inherited GIT_DIR and GIT_INDEX_FILE and preserves tracked targets.${NC}"

  # A work tree whose index cannot be read fails closed and skips the target.
  setup_mock_env
  mkdir -p "$MOCK_HOME/proj/build" "$MOCK_HOME/plain-build"
  printf 'cache\n' > "$MOCK_HOME/proj/build/CMakeCache.txt"
  printf 'source\n' > "$MOCK_HOME/proj/build/tracked.c"
  printf 'output\n' > "$MOCK_HOME/plain-build/output.bin"
  HOME="$MOCK_HOME" git init -q "$MOCK_HOME/proj"
  HOME="$MOCK_HOME" git -C "$MOCK_HOME/proj" config user.name 'Cleaner Test'
  HOME="$MOCK_HOME" git -C "$MOCK_HOME/proj" config user.email 'cleaner-test@example.invalid'
  HOME="$MOCK_HOME" git -C "$MOCK_HOME/proj" add -- build/tracked.c
  HOME="$MOCK_HOME" git -C "$MOCK_HOME/proj" -c commit.gpgsign=false -c core.hooksPath=/dev/null \
    commit -qm 'Track source in build tree'
  printf 'corrupt index\n' > "$MOCK_HOME/proj/.git/index"
  cat > "$TEST_ENV_DIR/git_guard_corrupt.conf" <<'GIT_GUARD_CORRUPT'
safe|Corrupt Repo Build|$HOME/proj/build|Build tree in repo with corrupt index|0||filter:cxx_build
safe|Corrupt Repo File|$HOME/proj/build/tracked.c|Single file in repo with corrupt index|0||
safe|Plain Build|$HOME/plain-build|Outside any repository|0||
GIT_GUARD_CORRUPT
  if ! run_test_case "Git-Tracked Target Guard Corrupt Index JSON" 0 "git_guard_corrupt_json.log" \
       --config "$TEST_ENV_DIR/git_guard_corrupt.conf" --json --dry-run \
     || ! python3 - "$TEST_ENV_DIR/git_guard_corrupt_json.log" "$MOCK_HOME" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
home = sys.argv[2]
targets = {target["path"]: target for target in data["targets"]}
for path in (home + "/proj/build", home + "/proj/build/tracked.c"):
    assert targets[path]["status"] == "skipped", targets[path]
    assert targets[path]["reason"] == "git-tracked check failed", targets[path]
    assert targets[path]["bytes"] == 0, targets[path]
assert targets[home + "/plain-build"]["status"] == "found", targets[home + "/plain-build"]
PY
  then
    echo -e "${RED}FAIL: Corrupt git index targets were not skipped with 'git-tracked check failed' in JSON dry-run.${NC}"
    cat "$TEST_ENV_DIR/git_guard_corrupt_json.log"
    exit 1
  fi
  if ! run_test_case "Git-Tracked Target Guard Corrupt Index" 0 "git_guard_corrupt.log" \
       --config "$TEST_ENV_DIR/git_guard_corrupt.conf" --force \
     || ! grep -qF "[SKIP] Corrupt Repo Build: skipped: git-tracked check failed." "$TEST_ENV_DIR/git_guard_corrupt.log" \
     || ! grep -qF "[SKIP] Corrupt Repo File: skipped: git-tracked check failed." "$TEST_ENV_DIR/git_guard_corrupt.log" \
     || [[ ! -f "$MOCK_HOME/proj/build/tracked.c" || ! -f "$MOCK_HOME/proj/build/CMakeCache.txt" \
        || -e "$MOCK_HOME/plain-build" ]]; then
    echo -e "${RED}FAIL: Corrupt git index target was cleaned or plain target was preserved.${NC}"
    cat "$TEST_ENV_DIR/git_guard_corrupt.log"
    exit 1
  fi
  echo -e "${GREEN}PASS: Corrupt git index fails closed with [SKIP] and preserves work-tree targets.${NC}"

  # A repository git refuses (dubious ownership) fails closed and skips the target.
  setup_mock_env
  mkdir -p "$MOCK_HOME/proj/build" "$MOCK_HOME/plain-build"
  printf 'cache\n' > "$MOCK_HOME/proj/build/CMakeCache.txt"
  printf 'source\n' > "$MOCK_HOME/proj/build/tracked.c"
  printf 'output\n' > "$MOCK_HOME/plain-build/output.bin"
  HOME="$MOCK_HOME" git init -q "$MOCK_HOME/proj"
  HOME="$MOCK_HOME" git -C "$MOCK_HOME/proj" config user.name 'Cleaner Test'
  HOME="$MOCK_HOME" git -C "$MOCK_HOME/proj" config user.email 'cleaner-test@example.invalid'
  HOME="$MOCK_HOME" git -C "$MOCK_HOME/proj" add -- build/tracked.c
  HOME="$MOCK_HOME" git -C "$MOCK_HOME/proj" -c commit.gpgsign=false -c core.hooksPath=/dev/null \
    commit -qm 'Track source in build tree'
  cat > "$TEST_ENV_DIR/git_guard_dubious.conf" <<'GIT_GUARD_DUBIOUS'
safe|Dubious Repo Build|$HOME/proj/build|Build tree in repo git refuses|0||filter:cxx_build
safe|Dubious Repo File|$HOME/proj/build/tracked.c|Single file in repo git refuses|0||
safe|Plain Build|$HOME/plain-build|Untracked output beside the repository|0||
GIT_GUARD_DUBIOUS
  # The ownership switch also makes any checkout enclosing the scratch directory dubious.
  dubious_found=1
  if git -c safe.directory='*' -C "$MOCK_HOME/plain-build" rev-parse --show-toplevel >/dev/null 2>&1; then
    dubious_found=0
  fi
  export GIT_TEST_ASSUME_DIFFERENT_OWNER=1 GIT_CEILING_DIRECTORIES="$TEST_ENV_DIR"
  if ! run_test_case "Git-Tracked Target Guard Dubious Ownership JSON" 0 "git_guard_dubious_json.log" \
       --config "$TEST_ENV_DIR/git_guard_dubious.conf" --json --dry-run \
     || ! python3 - "$TEST_ENV_DIR/git_guard_dubious_json.log" "$MOCK_HOME" "$dubious_found" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
home = sys.argv[2]
targets = {target["path"]: target for target in data["targets"]}
refused = [home + "/proj/build", home + "/proj/build/tracked.c"]
if sys.argv[3] == "0":
    refused.append(home + "/plain-build")
else:
    assert targets[home + "/plain-build"]["status"] == "found", targets[home + "/plain-build"]
for path in refused:
    assert targets[path]["status"] == "skipped", targets[path]
    assert targets[path]["reason"] == "git-tracked check failed", targets[path]
    assert targets[path]["bytes"] == 0, targets[path]
PY
  then
    unset GIT_TEST_ASSUME_DIFFERENT_OWNER GIT_CEILING_DIRECTORIES
    echo -e "${RED}FAIL: Dubious-ownership targets were not skipped with 'git-tracked check failed' in JSON dry-run.${NC}"
    cat "$TEST_ENV_DIR/git_guard_dubious_json.log"
    exit 1
  fi
  if ! run_test_case "Git-Tracked Target Guard Dubious Ownership" 0 "git_guard_dubious.log" \
       --config "$TEST_ENV_DIR/git_guard_dubious.conf" --dry-run \
     || ! grep -qF "[SKIP] Dubious Repo Build: skipped: git-tracked check failed." "$TEST_ENV_DIR/git_guard_dubious.log" \
     || ! grep -qF "[SKIP] Dubious Repo File: skipped: git-tracked check failed." "$TEST_ENV_DIR/git_guard_dubious.log" \
     || ! grep -qF "Targets: found=$dubious_found " "$TEST_ENV_DIR/git_guard_dubious.log" \
     || [[ ! -f "$MOCK_HOME/proj/build/tracked.c" || ! -f "$MOCK_HOME/proj/build/CMakeCache.txt" \
        || ! -e "$MOCK_HOME/plain-build" ]]; then
    unset GIT_TEST_ASSUME_DIFFERENT_OWNER GIT_CEILING_DIRECTORIES
    echo -e "${RED}FAIL: Dubious-ownership dry-run reported the wrong targets.${NC}"
    cat "$TEST_ENV_DIR/git_guard_dubious.log"
    exit 1
  fi
  unset GIT_TEST_ASSUME_DIFFERENT_OWNER GIT_CEILING_DIRECTORIES
  echo -e "${GREEN}PASS: Dubious ownership skips every target inside a refused checkout.${NC}"

  # A readable outside-HOME target under an unwritable parent still runs the unprivileged git-tracked guard.
  setup_mock_env
  mkdir -p "$OUTSIDE_DIR/proj/sub/build"
  printf 'source\n' > "$OUTSIDE_DIR/proj/sub/build/tracked.c"
  HOME="$MOCK_HOME" git init -q "$OUTSIDE_DIR/proj"
  HOME="$MOCK_HOME" git -C "$OUTSIDE_DIR/proj" config user.name 'Cleaner Test'
  HOME="$MOCK_HOME" git -C "$OUTSIDE_DIR/proj" config user.email 'cleaner-test@example.invalid'
  HOME="$MOCK_HOME" git -C "$OUTSIDE_DIR/proj" add -- sub/build/tracked.c
  HOME="$MOCK_HOME" git -C "$OUTSIDE_DIR/proj" -c commit.gpgsign=false -c core.hooksPath=/dev/null \
    commit -qm 'Track source under unwritable parent'
  chmod 555 "$OUTSIDE_DIR/proj/sub"
  cat > "$TEST_ENV_DIR/git_guard_sudo_readable.conf" <<GIT_GUARD_SUDO_READABLE
safe|Readable Sudo Repo Build|$OUTSIDE_DIR/proj/sub/build|Readable build under unwritable parent|0||
GIT_GUARD_SUDO_READABLE
  if ! run_test_case "Git-Tracked Target Guard Readable Sudo Target" 0 "git_guard_sudo_readable.log" \
       --config "$TEST_ENV_DIR/git_guard_sudo_readable.conf" --force \
     || ! grep -qF "[SKIP] Readable Sudo Repo Build: skipped: contains 1 git-tracked file(s) under '$OUTSIDE_DIR/proj/sub/build'." \
       "$TEST_ENV_DIR/git_guard_sudo_readable.log" \
     || [[ ! -f "$OUTSIDE_DIR/proj/sub/build/tracked.c" ]]; then
    chmod 755 "$OUTSIDE_DIR/proj/sub" 2>/dev/null || true
    echo -e "${RED}FAIL: Readable sudo target with git-tracked file was not skipped or tracked file was removed.${NC}"
    cat "$TEST_ENV_DIR/git_guard_sudo_readable.log"
    exit 1
  fi
  chmod 755 "$OUTSIDE_DIR/proj/sub"
  echo -e "${GREEN}PASS: Readable sudo target under an unwritable parent preserves git-tracked files.${NC}"
else
  echo -e "${YELLOW}SKIP: Git-tracked target guards (literal, wildcard, inherited environment, corrupt index, dubious ownership and readable sudo target) require a non-root user.${NC}"
fi

# Old transcripts and durable memory share a tree and cannot be separated by age.
assert_row_exclusion() {
  local age="$1" mode="$2" global_source="${3:-none}"
  local target second test_name
  local -a mode_args=() global_args=()
  setup_mock_env
  target="$MOCK_HOME/projects"
  second="$MOCK_HOME/other-projects"
  test_name="Row Exclusion Age $age ($mode, $global_source)"
  mkdir -p "$target/p1/memory/empty" "$target/p1/uuid" "$second/p2/memory"
  printf 'old transcript\n' > "$target/p1/old.jsonl"
  printf 'nested transcript\n' > "$target/p1/uuid/old.jsonl"
  printf 'new transcript\n' > "$target/p1/new.jsonl"
  printf 'durable memory\n' > "$target/p1/memory/MEMORY.md"
  printf 'durable note\n' > "$target/p1/memory/note.md"
  printf 'disposable memory\n' > "$second/p2/memory/old.md"
  touch -d '30 days ago' "$target/p1/old.jsonl" "$target/p1/uuid/old.jsonl" \
    "$target/p1/memory/MEMORY.md" "$target/p1/memory/note.md" "$second/p2/memory/old.md"
  cat > "$TEST_ENV_DIR/row_exclusion.conf" <<'ROW_EXCLUSION'
medium|T|$HOME/projects|session transcripts|AGE||exclude:memory
medium|Next|$HOME/other-projects|no row exclusion|7||
ROW_EXCLUSION
  sed -i "s/|AGE|/|$age|/" "$TEST_ENV_DIR/row_exclusion.conf"
  [[ "$mode" == trash ]] && mode_args=(--trash)
  case "$global_source" in
    cli) global_args=(--exclude '*.keep') ;;
    env) export LINUX_CLEANER_EXCLUDE='*.keep' ;;
  esac
  if [[ "$global_source" != none ]]; then
    printf 'global exclusion\n' > "$target/p1/global.keep"
    printf 'global exclusion\n' > "$second/p2/global.keep"
    touch -d '30 days ago' "$target/p1/global.keep" "$second/p2/global.keep"
  fi
  if ! run_test_case "$test_name" 0 "row_exclusion.log" --config "$TEST_ENV_DIR/row_exclusion.conf" \
       --risk medium --force "${mode_args[@]}" "${global_args[@]}" \
     || [[ ! -d "$target" || ! -d "$target/p1/memory/empty" \
           || -e "$target/p1/old.jsonl" || -e "$target/p1/uuid/old.jsonl" \
           || -e "$second/p2/memory/old.md" ]] \
     || ! cmp -s "$target/p1/memory/MEMORY.md" <(printf 'durable memory\n') \
     || ! cmp -s "$target/p1/memory/note.md" <(printf 'durable note\n') \
     || { [[ "$age" == 7 ]] && [[ ! -f "$target/p1/new.jsonl" ]]; } \
     || { [[ "$age" == 0 ]] && [[ -e "$target/p1/new.jsonl" ]]; } \
     || { [[ "$global_source" != none ]] && \
          [[ ! -f "$target/p1/global.keep" || ! -f "$second/p2/global.keep" ]]; } \
     || grep -qE 'Executing action|Requires sudo|predefined action' "$TEST_ENV_DIR/row_exclusion.log"; then
    echo -e "${RED}FAIL: $test_name lost protected data, kept transcripts, or leaked exclusions.${NC}"
    cat "$TEST_ENV_DIR/row_exclusion.log"
    return 1
  fi
  unset LINUX_CLEANER_EXCLUDE
  echo -e "${GREEN}PASS: $test_name preserves memory and prunes the next target independently.${NC}"
}

assert_row_exclusion 7 permanent || exit 1
assert_row_exclusion 0 permanent || exit 1
assert_row_exclusion 7 trash || exit 1
assert_row_exclusion 0 trash || exit 1
assert_row_exclusion 7 permanent cli || exit 1
assert_row_exclusion 0 trash env || exit 1

setup_mock_env
mkdir -p "$MOCK_HOME/projects/p1/memory"
printf 'old jsonl\n' > "$MOCK_HOME/projects/p1/old.jsonl"
printf 'new jsonl\n' > "$MOCK_HOME/projects/p1/new.jsonl"
printf 'large durable memory that must not count\n' > "$MOCK_HOME/projects/p1/memory/MEMORY.md"
touch -d '30 days ago' "$MOCK_HOME/projects/p1/old.jsonl" "$MOCK_HOME/projects/p1/memory/MEMORY.md"
for row_age in 7 0; do
  printf "medium|T|\$HOME/projects|size test|%s||exclude:memory\n" "$row_age" > "$TEST_ENV_DIR/row_size.conf"
  expected_bytes=$(stat -c %s "$MOCK_HOME/projects/p1/old.jsonl")
  if [[ "$row_age" == 0 ]]; then
    expected_bytes=$((expected_bytes + $(stat -c %s "$MOCK_HOME/projects/p1/new.jsonl")))
  fi
  if ! run_test_case "Row Exclusion Dry Run Size (age $row_age)" 0 "row_size.log" \
       --config "$TEST_ENV_DIR/row_size.conf" --risk medium --dry-run --json \
     || ! python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["total_reclaimable_bytes"] == int(sys.argv[2])' \
       "$TEST_ENV_DIR/row_size.log" "$expected_bytes"; then
    echo -e "${RED}FAIL: row exclusion size included memory or ignored age.${NC}"
    exit 1
  fi
  echo -e "${GREEN}PASS: row exclusion dry-run size counts only eligible jsonl bytes.${NC}"
done

# Complete global lists must retain later patterns and appended row protection.
python3 - "$CLEANER_SH" <<'EXCLUSION_LIST_PY'
import hashlib, json, os, pathlib, stat, subprocess, sys, tempfile, time
cleaner = sys.argv[1]
with tempfile.TemporaryDirectory(prefix="cleaner-exclusion-list-", dir="/tmp") as directory:
    root = pathlib.Path(directory)
    home = root / "home"
    first, second = home / "first", home / "second"
    first.mkdir(parents=True)
    second.mkdir()
    for parent, files in ((first, {"keep-a": 19, "keep-b": 29, "row.keep": 41, "eligible": 7,
                                  "keep-a\nkeep-b": 13, "fresh": 5}),
                          (second, {"row.keep": 43, "eligible": 3})):
        for name, size in files.items():
            path = parent / name
            path.write_bytes(b"p" * size)
            if name != "fresh":
                os.utime(path, (time.time() - 30 * 86400,) * 2)
    state = home / "state/linux-cleaner"
    state.mkdir(parents=True)
    (state / "last-report.txt").write_text("keep report metadata\n")
    quarantine = home / ".cache/linux-cleaner/quarantine/2099-01-01_00-00-00"
    quarantine.mkdir(parents=True)
    (quarantine / "quarantine.meta").write_text("keep recovery metadata\n")
    (quarantine / "payload").write_text("keep recovery payload\n")
    config = root / "exclusion.conf"
    bindir = root / "bin"
    bindir.mkdir()
    trace = root / "forbidden-calls"
    for command in ("rm", "mv", "flock", "sudo", "uv", "pnpm", "hf", "pacman"):
        stub = bindir / command
        stub.write_text('#!/bin/sh\nprintf "%s\\n" "$0" >> "$EXCLUSION_TRACE"\nexit 99\n')
        stub.chmod(0o755)
    env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
    env.update(HOME=str(home), XDG_STATE_HOME=str(home / "state"), NO_COLOR="1",
               PATH=str(bindir) + ":" + env["PATH"], EXCLUSION_TRACE=str(trace))
    def snapshot():
        return {str(p.relative_to(home)): (stat.S_IMODE(p.stat().st_mode), p.stat().st_mtime_ns,
                hashlib.sha256(p.read_bytes()).hexdigest() if p.is_file() else None)
                for p in home.rglob("*")}
    before = snapshot()
    # Expected first-target sizes include the fresh 5 bytes only at age zero.
    cases = [
        ("CLI control", ["--exclude", "keep-a,keep-b"], {}, 20),
        ("CLI comma LF", ["--exclude", "keep-a,\nkeep-b"], {}, 20),
        ("environment comma LF", [], {"LINUX_CLEANER_EXCLUDE": "keep-a,\nkeep-b"}, 20),
        ("CLI internal LF literal", ["--exclude", "keep-a\nkeep-b"], {}, 55),
        ("environment internal LF literal", [], {"LINUX_CLEANER_EXCLUDE": "keep-a\nkeep-b"}, 55),
        ("later comma fields", ["--exclude", "absent,\nkeep-a,keep-b"], {}, 20),
        ("empty entries ignored", ["--exclude", ",keep-a,\n,,keep-b,,"], {}, 20),
        ("all empty entries ignored", ["--exclude", ",\n,,"], {}, 68),
        ("CLI overrides environment", ["--exclude", "keep-a,\nkeep-b"], {"LINUX_CLEANER_EXCLUDE": "keep-a\nkeep-b"}, 20),
    ]
    for age in (0, 7):
        config.write_text("safe|Row Protected|$HOME/first|row composition|" + str(age) + "||exclude:row.keep\n"
                          "safe|Next Target|$HOME/second|row reset|" + str(age) + "||\n")
        for label, args, overrides, old_bytes in cases:
            print("Test Case: Complete Exclusion List " + label + " age " + str(age), flush=True)
            result = subprocess.run([cleaner, "--config", str(config), "--dry-run", "--json"] + args,
                                    env=env | overrides, capture_output=True, text=True, timeout=20)
            assert result.returncode == 0, (label, age, result)
            data = json.loads(result.stdout)
            expected = old_bytes + (5 if age == 0 else 0)
            targets = data["targets"]
            assert [(t["name"], t["bytes"], t["status"]) for t in targets] == [
                ("Row Protected", expected, "found"), ("Next Target", 46, "found")], (label, age, targets)
            assert data["total_reclaimable_bytes"] == expected + 46, (label, age, data)
            assert snapshot() == before and not trace.exists(), "preview changed data/metadata or invoked mutation tools"
            print("PASS: Complete Exclusion List " + label + " age " + str(age), flush=True)
EXCLUSION_LIST_PY

# Wildcard inventory must retain the token and ordinary ancestor pruning.
mkdir -p "$MOCK_HOME/projects/p1/nested"
printf "medium|T|\$HOME/projects/**|inventory|7||exclude:memory\n" > "$TEST_ENV_DIR/row_inventory.conf"
for row_output in text json; do
  row_output_args=()
  [[ "$row_output" == json ]] && row_output_args=(--json)
  if ! run_test_case "Row Exclusion Wildcard Inventory ($row_output)" 0 "row_inventory.log" \
       --config "$TEST_ENV_DIR/row_inventory.conf" --list-targets "${row_output_args[@]}" \
     || { [[ "$row_output" == json ]] && ! grep -q 'exclude:memory' "$TEST_ENV_DIR/row_inventory.log"; } \
     || grep -q '/p1/nested' "$TEST_ENV_DIR/row_inventory.log"; then
    echo -e "${RED}FAIL: row exclusion changed wildcard pruning or inventory token.${NC}"
    exit 1
  fi
  echo -e "${GREEN}PASS: row exclusion inventory retains its token and wildcard pruning.${NC}"
done

for row_token in 'exclude:' 'exclude:a,,b' 'exclude:a,' 'exclude: ,b' 'exclude:a, ,b' \
                 'exclude:a|b' $'exclude:a\nb' 'exclude:memory' 'exclude:memory,cache'; do
  row_expected_exit=1
  case "$row_token" in
    exclude:memory|exclude:memory,cache) row_expected_exit=0 ;;
  esac
  printf "medium|T|\$HOME/projects|validation|7||%s\n" "$row_token" > "$TEST_ENV_DIR/row_validation.conf"
  if ! run_test_case "Row Exclusion Validation ($row_token)" "$row_expected_exit" "row_validation.log" \
       --config "$TEST_ENV_DIR/row_validation.conf" --check-config \
     || { [[ "$row_expected_exit" == 1 ]] && \
          ! grep -qE 'row_validation.conf:[12]:' "$TEST_ENV_DIR/row_validation.log"; }; then
    echo -e "${RED}FAIL: row exclusion validation returned the wrong result or omitted its source line.${NC}"
    exit 1
  fi
  echo -e "${GREEN}PASS: row exclusion validation reports the expected result.${NC}"
done

# An action row runs its own command over the whole cache, so a file age it cannot honor is refused.
for action_age in 0 00 7 18446744073709551616; do
  action_age_exit=1
  [[ "$action_age" == 0 || "$action_age" == 00 ]] && action_age_exit=0
  printf "safe|UV Cache|\$HOME/.cache/uv|validation|%s|uv|action:uv_cache_prune\n" "$action_age" > "$TEST_ENV_DIR/action_age.conf"
  if ! run_test_case "Action Row Age Validation ($action_age)" "$action_age_exit" "action_age.log" \
       --config "$TEST_ENV_DIR/action_age.conf" --check-config \
     || { [[ "$action_age_exit" == 1 ]] && \
          ! grep -qF 'action_age.conf:1: MIN_AGE_DAYS must be 0 for action:uv_cache_prune' "$TEST_ENV_DIR/action_age.log"; }; then
    echo -e "${RED}FAIL: an action row with MIN_AGE_DAYS ${action_age} was validated wrongly.${NC}"
    exit 1
  fi
done
echo -e "${GREEN}PASS: action rows refuse a positive MIN_AGE_DAYS.${NC}"

setup_mock_env

# 1. Test Case: Dry Run Mode (Default without flags)
  if run_test_case "Dry Run Mode (Default)" 0 "dry_run.log" --debug --config "$TEST_ENV_DIR/test_cleaner.conf"; then
  # Verify that no files were deleted
  if [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]] && \
     [[ -f "$MOCK_HOME/.gemini/tmp/old_file.tmp" ]] && \
     [[ -f "$OUTSIDE_DIR/outside.txt" ]]; then
    echo -e "${GREEN}PASS: Dry run (default mode) completed and no files were deleted.${NC}"
  else
    echo -e "${RED}FAIL: Dry run default mode deleted files!${NC}"
    exit 1
  fi
  
  # Assertions on dry_run.log outputs
  # A. Symlink danger check
  if grep -q "SYMLINK.*Symlink Danger: Refusing to delete symlink target" "$TEST_ENV_DIR/dry_run.log"; then
    echo -e "${GREEN}PASS: Symlink danger guard block detected and logged.${NC}"
  else
    echo -e "${RED}FAIL: Symlink was not recognized or blocked.${NC}"
    cat "$TEST_ENV_DIR/dry_run.log"
    exit 1
  fi
  
  # B. Running process check
  if grep -q "BLOCKED.*Yarn Cache: Skip cleanup because process 'mock_running_proc' is active." "$TEST_ENV_DIR/dry_run.log"; then
    echo -e "${GREEN}PASS: Running process 'mock_running_proc' blocked Yarn Cache cleanup.${NC}"
  else
    echo -e "${RED}FAIL: Process check did not block cleanup.${NC}"
    cat "$TEST_ENV_DIR/dry_run.log"
    exit 1
  fi
  
  # C. Outside HOME is FOUND without a special flag
  if grep -q "FOUND.*Outside HOME Target.*(outside HOME)$" "$TEST_ENV_DIR/dry_run.log"; then
    echo -e "${GREEN}PASS: Target outside HOME was listed as FOUND.${NC}"
  else
    echo -e "${RED}FAIL: Outside HOME target was not listed as FOUND.${NC}"
    cat "$TEST_ENV_DIR/dry_run.log"
    exit 1
  fi

  # D. Size formatting check (2 MB)
  if grep -q "NPM Cache (2 MB)" "$TEST_ENV_DIR/dry_run.log"; then
    echo -e "${GREEN}PASS: Size formatting verified (2 MB).${NC}"
  else
    echo -e "${RED}FAIL: Size formatting assertion failed (could not find 'NPM Cache (2 MB)').${NC}"
    cat "$TEST_ENV_DIR/dry_run.log"
    exit 1
  fi
else
  exit 1
fi

# Targets above the risk ceiling are named without contributing reclaimable bytes.
mkdir -p "$MOCK_HOME/.cache"
truncate -s 32 "$MOCK_HOME/.cache/risk-safe.bin"
truncate -s 64 "$MOCK_HOME/.cache/risk-medium.bin"
truncate -s 128 "$MOCK_HOME/.cache/risk-danger.bin"
mkdir -p "$MOCK_HOME/.cache/risk-wild-a" "$MOCK_HOME/.cache/risk-wild-b"
cat > "$TEST_ENV_DIR/hidden_risk.conf" <<'EOF'
safe|Visible Cache|$HOME/.cache/risk-safe.bin|safe cache|0||
medium|Hidden Cache|$HOME/.cache/risk-medium.bin|medium cache|0||
medium|Wild Cache|$HOME/.cache/risk-wild-*|wildcard row named once|0||
medium|Browser, GPU|$HOME/.cache/risk-browser-gpu|name holding the separator|0||
medium|GPU|$HOME/.cache/risk-gpu|distinct name inside another|0||
danger|Danger Cache|$HOME/.cache/risk-danger.bin|danger cache|0||
EOF
# case#args#expected Above line#expected Hidden line (empty Above = neither line)
while IFS='#' read -r hidden_risk_case hidden_risk_arg hidden_risk_above hidden_risk_names; do
  hidden_risk_args=()
  case "$hidden_risk_arg" in
    risk-medium) hidden_risk_args=(--risk medium) ;;
    no-danger) hidden_risk_args=(--exclude-target 'Danger Cache') ;;
    only-safe) hidden_risk_args=(--only-target 'Visible Cache') ;;
    risk-danger) hidden_risk_args=(--risk danger) ;;
  esac
  if ! run_test_case "Hidden Risk ($hidden_risk_case)" 0 "hidden_risk.log" \
       --config "$TEST_ENV_DIR/hidden_risk.conf" --dry-run "${hidden_risk_args[@]}"; then
    echo -e "${RED}FAIL: hidden risk dry run ($hidden_risk_case) failed.${NC}"
    exit 1
  fi
  if [[ -n "$hidden_risk_above" ]]; then
    if ! grep -qFx "Above --risk $hidden_risk_above" "$TEST_ENV_DIR/hidden_risk.log" \
       || ! grep -qFx "Hidden by risk: $hidden_risk_names" "$TEST_ENV_DIR/hidden_risk.log" \
       || ! grep -q '^Reclaimable by risk: .* danger=0 B$' "$TEST_ENV_DIR/hidden_risk.log" \
       || { [[ "$hidden_risk_above" == safe* ]] && ! grep -q ' medium=0 B danger' "$TEST_ENV_DIR/hidden_risk.log"; }; then
      echo -e "${RED}FAIL: hidden risk lines wrong ($hidden_risk_case).${NC}"
      cat "$TEST_ENV_DIR/hidden_risk.log"
      exit 1
    fi
  elif grep -qE '^(Above --risk |Hidden by risk:)' "$TEST_ENV_DIR/hidden_risk.log"; then
    echo -e "${RED}FAIL: hidden risk lines appeared with nothing above the ceiling ($hidden_risk_case).${NC}"
    exit 1
  fi
done <<'HIDDEN_RISK_CASES'
default##safe (not analysed): medium=5 danger=1; preview with --risk danger#Hidden Cache, Wild Cache, Browser, GPU, GPU, Danger Cache
medium#risk-medium#medium (not analysed): medium=0 danger=1; preview with --risk danger#Danger Cache
no-danger#no-danger#safe (not analysed): medium=5 danger=0; preview with --risk medium#Hidden Cache, Wild Cache, Browser, GPU, GPU
only-safe#only-safe##
danger#risk-danger##
HIDDEN_RISK_CASES
echo -e "${GREEN}PASS: the plan names targets above the risk ceiling without sizing them.${NC}"

# Blocked targets report an in-use size without adding it to the savings total.
mkdir -p "$MOCK_HOME/.cache"
truncate -s 2M "$MOCK_HOME/.cache/in-use-held.bin"
cat > "$TEST_ENV_DIR/in_use_held.conf" <<'EOF'
safe|Held Cache|$HOME/.cache/in-use-held.bin|cache held by a running process|0|mock_running_proc|
EOF
if run_test_case "Blocked Target In-Use Size Dry Run" 0 "in_use_held.log" \
     --config "$TEST_ENV_DIR/in_use_held.conf" --dry-run; then
  if grep -qF "Skip cleanup because process 'mock_running_proc' is active; 2 MB would be reclaimable otherwise." "$TEST_ENV_DIR/in_use_held.log" \
     && grep -qF "Held by active processes: 2 MB (not counted above)" "$TEST_ENV_DIR/in_use_held.log" \
     && grep -qF "Blocked (process 'mock_running_proc' is active): Held Cache (2 MB)" "$TEST_ENV_DIR/in_use_held.log" \
     && grep -qF "In use: blocked=1 would_reclaim=2 MB" "$TEST_ENV_DIR/in_use_held.log" \
     && grep -qF "Total potential space savings: 0 B" "$TEST_ENV_DIR/in_use_held.log" \
     && awk '
          /Reclaimable by risk:/ { risk=NR }
          /In use: blocked=1 would_reclaim=2 MB/ && !seen { inuse=NR; seen=1 }
          END { exit !(risk && inuse && inuse > risk) }
        ' "$TEST_ENV_DIR/in_use_held.log"; then
    echo -e "${GREEN}PASS: blocked target shows its in-use size and leaves it out of the savings total.${NC}"
  else
    echo -e "${RED}FAIL: blocked in-use size missing from the status line, held line, or plan report.${NC}"
    cat "$TEST_ENV_DIR/in_use_held.log"
    exit 1
  fi
else
  exit 1
fi
if run_test_case "Blocked Target In-Use Size JSON Unchanged" 0 "in_use_held.json" \
     --config "$TEST_ENV_DIR/in_use_held.conf" --dry-run --json \
   && python3 - "$TEST_ENV_DIR/in_use_held.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
assert data["total_reclaimable_bytes"] == 0, data
target = data["targets"][0]
assert target["name"] == "Held Cache" and target["status"] == "blocked", target
assert target["bytes"] == 0, target
PY
then
  echo -e "${GREEN}PASS: blocked in-use size stays out of JSON bytes and total_reclaimable_bytes.${NC}"
else
  echo -e "${RED}FAIL: blocked in-use size changed the JSON bytes contract.${NC}"
  cat "$TEST_ENV_DIR/in_use_held.json"
  exit 1
fi

# A missing path and an action row are not measurable, so they add no in-use size.
mkdir -p "$MOCK_HOME/.cache/in-use-action"
truncate -s 2M "$MOCK_HOME/.cache/in-use-action/blob.bin"
cat > "$TEST_ENV_DIR/in_use_unmeasurable.conf" <<'EOF'
safe|Missing Blocked|$HOME/.cache/in-use-missing|path does not exist|0|mock_running_proc|
safe|Action Blocked|$HOME/.cache/in-use-action|user action|0|mock_running_proc|action:uv_cache_prune
EOF
if run_test_case "Blocked Target Unmeasurable In-Use Size" 0 "in_use_unmeasurable.log" \
     --config "$TEST_ENV_DIR/in_use_unmeasurable.conf" --dry-run; then
  if grep -qF "Missing Blocked: Skip cleanup because process 'mock_running_proc' is active." "$TEST_ENV_DIR/in_use_unmeasurable.log" \
     && grep -qF "Action Blocked: Skip cleanup because process 'mock_running_proc' is active." "$TEST_ENV_DIR/in_use_unmeasurable.log" \
     && grep -qF "Blocked (process 'mock_running_proc' is active): Missing Blocked, Action Blocked" "$TEST_ENV_DIR/in_use_unmeasurable.log" \
     && ! grep -q "would be reclaimable otherwise" "$TEST_ENV_DIR/in_use_unmeasurable.log" \
     && ! grep -qF "Held by active processes:" "$TEST_ENV_DIR/in_use_unmeasurable.log" \
     && ! grep -q '^In use:' "$TEST_ENV_DIR/in_use_unmeasurable.log"; then
    echo -e "${GREEN}PASS: missing and action blocked targets show no in-use size.${NC}"
  else
    echo -e "${RED}FAIL: unmeasurable blocked target showed an in-use size.${NC}"
    cat "$TEST_ENV_DIR/in_use_unmeasurable.log"
    exit 1
  fi
else
  exit 1
fi

# A real run records the plan-blocked in-use size in the result report and --report.
truncate -s 2M "$MOCK_HOME/.cache/in-use-held.bin"
printf 'sibling\n' > "$MOCK_HOME/.cache/in-use-sibling.bin"
cat > "$TEST_ENV_DIR/in_use_result.conf" <<'EOF'
safe|Held Cache|$HOME/.cache/in-use-held.bin|cache held by a running process|0|mock_running_proc|
safe|Sibling Cache|$HOME/.cache/in-use-sibling.bin|cleaned sibling|0||
EOF
cat > "$TEST_ENV_DIR/bin/notify-send" <<'NOTIFY_STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$TEST_ENV_DIR/in_use_notify.log"
exit 0
NOTIFY_STUB
chmod +x "$TEST_ENV_DIR/bin/notify-send"
export LINUX_CLEANER_METRICS_FILE="$TEST_ENV_DIR/in_use_blocked.prom"
if run_test_case "Blocked Target In-Use Result Report" 0 "in_use_result.log" \
     --config "$TEST_ENV_DIR/in_use_result.conf" --clean --force --notify; then
  in_use_result_ok=0
  if grep -qF "In use: blocked=1 would_reclaim=2 MB" "$TEST_ENV_DIR/in_use_result.log" \
     && awk '
          /^Reclaimed:/ { seen=1 }
          seen && /^In use: blocked=1 would_reclaim=2 MB$/ { found=1 }
          END { exit !found }
        ' "$TEST_ENV_DIR/in_use_result.log" \
     && [[ -f "$MOCK_HOME/.cache/in-use-held.bin" ]] \
     && [[ ! -f "$MOCK_HOME/.cache/in-use-sibling.bin" ]] \
     && grep -qF 'linux_cleaner_targets{result="cleaned"} 1' "$TEST_ENV_DIR/in_use_blocked.prom" \
     && ! grep -q 'In use:' "$TEST_ENV_DIR/in_use_notify.log" \
     && grep -q '^Reclaimed: ' "$TEST_ENV_DIR/in_use_notify.log"; then
    in_use_result_ok=1
  fi
else
  in_use_result_ok=0
fi
unset LINUX_CLEANER_METRICS_FILE
rm -f "$TEST_ENV_DIR/bin/notify-send"
if [[ "$in_use_result_ok" -ne 1 ]] \
   || ! run_test_case "Blocked Target In-Use Saved Report" 0 "in_use_report.log" --report \
   || ! awk '
        /^Reclaimed:/ { seen=1 }
        seen && /^In use: blocked=1 would_reclaim=2 MB$/ { found=1 }
        END { exit !found }
      ' "$TEST_ENV_DIR/in_use_report.log" \
   || ! run_test_case "Blocked Target In-Use Report JSON" 0 "in_use_report.json" --report --json \
   || ! python3 - "$TEST_ENV_DIR/in_use_report.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
assert data["result"] == "completed", data
assert data["cleaned"] == 1, data
assert "would_reclaim" not in data, data
PY
then
  echo -e "${RED}FAIL: plan-blocked in-use size missing from the result report or --report.${NC}"
  cat "$TEST_ENV_DIR/in_use_result.log" "$TEST_ENV_DIR/in_use_report.log" "$TEST_ENV_DIR/in_use_notify.log" "$TEST_ENV_DIR/in_use_blocked.prom" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: plan-blocked in-use size is in the result report and saved --report, and parsers ignore it.${NC}"

# 2. Test Case: Risk Levels Filter
# Default --risk safe: Medium Risk Target should NOT be in dry_run.log as FOUND or WARNING
if grep -q "Medium Risk Target" < <(grep -v '^Hidden by risk:' "$TEST_ENV_DIR/dry_run.log"); then
  echo -e "${RED}FAIL: Medium Risk Target was included in default risk run.${NC}"
  exit 1
else
  echo -e "${GREEN}PASS: Medium risk targets successfully filtered out in default safe mode.${NC}"
fi

# Dry run with --risk medium
if run_test_case "Dry Run with Risk Medium" 0 "dry_run_medium.log" --debug --config "$TEST_ENV_DIR/test_cleaner.conf" --risk medium --dry-run; then
  if grep -q "Medium Risk Target" "$TEST_ENV_DIR/dry_run_medium.log" \
     && ! grep -q "Danger Risk Target" < <(grep -v '^Hidden by risk:' "$TEST_ENV_DIR/dry_run_medium.log"); then
    echo -e "${GREEN}PASS: Medium risk target was included, danger risk target was excluded.${NC}"
  else
    echo -e "${RED}FAIL: Risk level filtering logic failed for medium/danger.${NC}"
    cat "$TEST_ENV_DIR/dry_run_medium.log"
    exit 1
  fi
else
  exit 1
fi

# 3. Test Case: Tilde Expansion safety
# Verify tilde~test folder backup.txt size is detected (meaning it resolved the path literally and did not map ~ to HOME in the middle of the string)
if grep -q "Tilde Tilde Test" "$TEST_ENV_DIR/dry_run.log"; then
  # The path was $HOME/tilde~test. Check if it was resolved correctly (not as $HOME/tilde<expanded-HOME>test)
  if [[ -f "$MOCK_HOME/tilde~test/backup.txt" ]]; then
    echo -e "${GREEN}PASS: Path containing internal ~ did not undergo unsafe expansion.${NC}"
  else
    echo -e "${RED}FAIL: Unsafe tilde expansion affected literal tilde files.${NC}"
    exit 1
  fi
else
  echo -e "${RED}FAIL: Tilde Tilde Test target was skipped or errored.${NC}"
  exit 1
fi

# 4. Test Case: deprecated --allow-outside-home is a no-op warning; outside HOME stays FOUND.
if run_test_case "Outside HOME with --allow-outside-home" 0 "outside_home.log" --debug --config "$TEST_ENV_DIR/test_cleaner.conf" --allow-outside-home --dry-run; then
  if grep -q "FOUND.*Outside HOME Target.*(outside HOME)$" "$TEST_ENV_DIR/outside_home.log" \
     && grep -qF "Warning: --allow-outside-home is deprecated and has no effect; targets outside HOME are always allowed." "$TEST_ENV_DIR/outside_home.log" \
     && ! grep -q "WARNING.*Outside HOME Target" "$TEST_ENV_DIR/outside_home.log"; then
    echo -e "${GREEN}PASS: --allow-outside-home warns once and outside HOME stays FOUND.${NC}"
  else
    echo -e "${RED}FAIL: --allow-outside-home did not warn, or the outside HOME target was not FOUND.${NC}"
    cat "$TEST_ENV_DIR/outside_home.log"
    exit 1
  fi
else
  exit 1
fi

# Deprecated env mirror: one warning, the run still succeeds, outside HOME stays FOUND.
setup_mock_env
