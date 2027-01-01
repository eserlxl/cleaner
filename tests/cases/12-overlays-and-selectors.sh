# shellcheck shell=bash
# SPDX-License-Identifier: GPL-3.0-or-later
# shellcheck source=tests/lib/harness.sh
[[ -n "${CLEANER_TEST_HARNESS_LOADED:-}" ]] || source "$(dirname "${BASH_SOURCE[0]}")/../lib/harness.sh"
echo -e "\n${BOLD}Test Case: Shared Globstar Prefix Skips Unrelated Unsafe Matches${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$MOCK_HOME" "$TEST_ENV_DIR" "$OUTSIDE_DIR" <<'GLOB_SHARED_WARN_PY'
import json, os, pathlib, subprocess, sys

cleaner, mock_home, test_dir, outside_dir = sys.argv[1:]
opt_root = pathlib.Path(outside_dir) / "shared_glob_opt"
valid_gemini = opt_root / "a" / ".gemini" / "model_debug_logs"
unrelated_pipe = opt_root / "bad|pipe" / "sub" / "model_debug_logs"
matching_nl = opt_root / "bad\nnl" / ".gemini" / "model_debug_logs"
unrelated_nl = opt_root / "other\nnl" / "sub" / "logs"
for p in (valid_gemini, unrelated_pipe, matching_nl, unrelated_nl):
    p.mkdir(parents=True, exist_ok=True)

state_dir = pathlib.Path(test_dir) / "glob_warn_state"
state_dir.mkdir(parents=True, exist_ok=True)
cfg = pathlib.Path(test_dir) / "shared_glob_warn.conf"
cfg.write_text(
    f"safe|Gemini|{opt_root}/**/.gemini/model_debug_logs|gemini logs|0||\n"
    f"safe|Codex|{opt_root}/**/.codex/logs|codex logs|0||\n",
    encoding="utf-8",
)
env = {
    "PATH": f"{test_dir}/bin:/usr/bin:/bin",
    "HOME": mock_home,
    "XDG_STATE_HOME": str(state_dir),
    "TMPDIR": os.environ.get("TMPDIR", "/tmp"),
    "NO_COLOR": "1",
}
proc = subprocess.run(
    [cleaner, "--config", str(cfg), "--list-targets", "--json"],
    env=env,
    check=True,
    capture_output=True,
    text=True,
)
data = json.loads(proc.stdout)
assert [t["path"] for t in data["targets"]] == [str(valid_gemini)], (data, proc.stderr)
assert "bad\\|pipe" not in proc.stderr, proc.stderr
assert "other" not in proc.stderr, proc.stderr
assert f"{cfg}:1: skipping wildcard match that cannot be represented safely" in proc.stderr, proc.stderr
assert f"{cfg}:2:" not in proc.stderr, proc.stderr
GLOB_SHARED_WARN_PY
then
  echo -e "${RED}FAIL: shared globstar prefix emitted spurious safety warnings or mis-matched newline paths.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: shared globstar expansion skips unrelated unsafe directories and still warns accurately on matching newline paths.${NC}"

if [[ "$EUID" -ne 0 ]]; then
  echo -e "\n${BOLD}Test Case: Active Filter Cxx Build Under Unwritable Parent${NC}"
  setup_mock_env
  if ! python3 - "$CLEANER_SH" "$MOCK_HOME" "$TEST_ENV_DIR" "$OUTSIDE_DIR" <<'ACTIVE_CXX_RO_PY'
import json, os, pathlib, subprocess, sys

cleaner, mock_home, test_dir, outside_dir = sys.argv[1:]
ro_parent = pathlib.Path(outside_dir) / "cxx_ro_parent"
active_rw = ro_parent / "active_rw"
active_ro = ro_parent / "active_ro"
idle_rw = ro_parent / "idle_rw"
tracked_rw = ro_parent / "tracked_repo" / "build"
for d in (active_rw, active_ro, idle_rw, tracked_rw):
    (d / "CMakeFiles").mkdir(parents=True, exist_ok=True)
    (d / "CMakeCache.txt").write_text("CMAKE_CACHE_MAJOR_VERSION:INTERNAL=3\n", encoding="utf-8")
    (d / "CMakeFiles" / "a.o").write_bytes(b"x" * 10240)

old_ts = (1000000000, 1000000000)
for r, ds, fs in os.walk(idle_rw, topdown=False):
    for fn in fs:
        os.utime(os.path.join(r, fn), old_ts)
    for dn in ds:
        os.utime(os.path.join(r, dn), old_ts)
os.utime(idle_rw, old_ts)
os.utime(active_rw / "CMakeCache.txt", old_ts)
os.utime(active_ro / "CMakeCache.txt", old_ts)

# Put tracked_rw inside a repository with a tracked file so git-tracked precedence
# still wins. The repository sits above the build dir: a .git inside it would make
# filter:cxx_build drop the target before the git-tracked check runs.
if (subprocess.run(["git", "--version"], capture_output=True).returncode == 0):
    tracked_repo = tracked_rw.parent
    subprocess.run(["git", "init", "-q"], cwd=tracked_repo, check=True)
    subprocess.run(["git", "config", "user.email", "test@example.invalid"], cwd=tracked_repo, check=True)
    subprocess.run(["git", "config", "user.name", "Test"], cwd=tracked_repo, check=True)
    subprocess.run(["git", "add", "build/CMakeCache.txt"], cwd=tracked_repo, check=True)
else:
    tracked_rw = None

sudo_stub = pathlib.Path(test_dir) / "bin" / "sudo"
sudo_stub.write_text("#!/usr/bin/env bash\nexit 1\n", encoding="utf-8")
sudo_stub.chmod(0o755)

state_dir = pathlib.Path(test_dir) / "cxx_ro_state"
state_dir.mkdir(parents=True, exist_ok=True)
cfg = pathlib.Path(test_dir) / "cxx_ro.conf"
rows = [
    f"safe|Active RW|{active_rw}|active build under 0555 parent|14||filter:cxx_build\n",
    f"safe|Active RO|{active_ro}|readable 0555 active build|14||filter:cxx_build\n",
    f"safe|Idle RW|{idle_rw}|idle build under 0555 parent|14||filter:cxx_build\n",
]
if tracked_rw is not None:
    rows.append(f"safe|Tracked RW|{tracked_rw}|git-tracked active build|14||filter:cxx_build\n")
cfg.write_text("".join(rows), encoding="utf-8")

env = {
    "PATH": f"{test_dir}/bin:/usr/bin:/bin",
    "HOME": mock_home,
    "XDG_STATE_HOME": str(state_dir),
    "TMPDIR": os.environ.get("TMPDIR", "/tmp"),
    "NO_COLOR": "1",
}

active_ro.chmod(0o555)
ro_parent.chmod(0o555)
try:
    for tgt in ("Active RW", "Active RO"):
        r_dry = subprocess.run(
            [cleaner, "--config", str(cfg), "--only-target", tgt, "--dry-run", "--json", "--exit-code"],
            env=env, capture_output=True, text=True,
        )
        j_dry = json.loads(r_dry.stdout)
        assert r_dry.returncode == 0, (tgt, r_dry.returncode, r_dry.stdout, r_dry.stderr)
        assert j_dry["total_reclaimable_bytes"] == 0, (tgt, j_dry)
        assert j_dry["would_skip"] == "nothing_to_clean", (tgt, j_dry)
        assert j_dry["targets"][0]["status"] == "clean", (tgt, j_dry)

        r_clean = subprocess.run(
            [cleaner, "--config", str(cfg), "--only-target", tgt, "--clean", "--force"],
            env=env, capture_output=True, text=True,
        )
        assert r_clean.returncode == 0, (tgt, r_clean.returncode, r_clean.stdout, r_clean.stderr)
        assert "requires root" not in (r_clean.stderr + r_clean.stdout), (tgt, r_clean.stderr, r_clean.stdout)

    assert (active_rw / "CMakeFiles" / "a.o").exists()
    assert (active_ro / "CMakeFiles" / "a.o").exists()

    r_idle_dry = subprocess.run(
        [cleaner, "--config", str(cfg), "--only-target", "Idle RW", "--dry-run", "--json", "--exit-code"],
        env=env, capture_output=True, text=True,
    )
    j_idle = json.loads(r_idle_dry.stdout)
    assert r_idle_dry.returncode == 2, (r_idle_dry.returncode, j_idle)
    assert j_idle["targets"][0]["status"] == "root", j_idle

    r_idle_clean = subprocess.run(
        [cleaner, "--config", str(cfg), "--only-target", "Idle RW", "--clean", "--force"],
        env=env, capture_output=True, text=True,
    )
    assert r_idle_clean.returncode == 0 and "Skipped (requires root): Idle RW" in r_idle_clean.stdout, (r_idle_clean.returncode, r_idle_clean.stdout)
    assert (idle_rw / "CMakeFiles" / "a.o").exists()

    if tracked_rw is not None:
        r_tr = subprocess.run(
            [cleaner, "--config", str(cfg), "--only-target", "Tracked RW", "--dry-run", "--json"],
            env=env, capture_output=True, text=True, check=True,
        )
        j_tr = json.loads(r_tr.stdout)
        assert j_tr["targets"][0]["status"] == "skipped" and "git-tracked file(s)" in j_tr["targets"][0]["reason"], j_tr
finally:
    ro_parent.chmod(0o755)
    active_ro.chmod(0o755)
ACTIVE_CXX_RO_PY
  then
    echo -e "${RED}FAIL: active filter:cxx_build target under 0555 parent was misreported or required sudo.${NC}"
    exit 1
  fi
  echo -e "${GREEN}PASS: active readable filter:cxx_build trees under 0555 parents report clean without sudo while idle and git-tracked siblings preserve their guards.${NC}"
fi

if [[ "$EUID" -ne 0 ]]; then
  echo -e "\n${BOLD}Test Case: Privileged Quarantine Refuses A Swapped Staging Path${NC}"
  setup_mock_env
  pq_canary_full="$OUTSIDE_DIR/etc_canary_qfull"
  pq_src_full="$MOCK_HOME/.cache/priv_q_full"
  mkdir -p "$pq_canary_full" "$pq_src_full"
  printf 'root-canary\n' > "$pq_canary_full/passwd"
  printf 'keep-source\n' > "$pq_src_full/payload.txt"
  chmod 000 "$pq_src_full"
  cat > "$TEST_ENV_DIR/priv_q_full.conf" <<'EOF'
safe|Priv Quarantine Full|$HOME/.cache/priv_q_full|Privileged full quarantine race|0||
EOF
  pq_full_marker="$TEST_ENV_DIR/q_full_swapped"
  pq_full_log="$TEST_ENV_DIR/q_full.sudo"
  : > "$pq_full_log"
  cat > "$TEST_ENV_DIR/hook_q_full.sh" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "du" ]]; then
  chmod 755 "$pq_src_full" 2>/dev/null || true
fi
if [[ ! -f "$pq_full_marker" && -d "$MOCK_HOME/.cache/linux-cleaner/quarantine" ]]; then
  sess=\$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -mindepth 1 -maxdepth 1 -type d -print -quit 2>/dev/null)
  if [[ -n "\$sess" ]]; then
    : > "$pq_full_marker"
    ln -s "$pq_canary_full" "\$sess/0_Priv_Quarantine_Full"
  fi
fi
EOF
  chmod +x "$TEST_ENV_DIR/hook_q_full.sh"
  pq_full_ok=true
  MOCK_SUDO_LOG="$pq_full_log" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_q_full.sh" \
    run_test_case "Privileged Full Quarantine Swapped Staging Path" 1 "priv_q_full.log" \
      --config "$TEST_ENV_DIR/priv_q_full.conf" --clean --trash --force || pq_full_ok=false
  chmod 755 "$pq_src_full" 2>/dev/null || true
  if [[ "$pq_full_ok" != true ]] \
     || [[ ! -f "$pq_full_marker" ]] \
     || ! grep -qx 'keep-source' "$pq_src_full/payload.txt" \
     || ! grep -qx 'root-canary' "$pq_canary_full/passwd" \
     || [[ -e "$pq_canary_full/priv_q_full" ]] \
     || grep -qE '^(mv |chown |rm |python3 -IBS -c exec\("# payload-move-noreplace)' "$pq_full_log" \
     || grep -qF "$pq_canary_full" "$pq_full_log"; then
    echo -e "${RED}FAIL: privileged full quarantine followed or mutated a swapped staging symlink.${NC}"
    cat "$TEST_ENV_DIR/priv_q_full.log" "$pq_full_log" 2>/dev/null || true
    exit 1
  fi

  setup_mock_env
  pq_canary_aged="$OUTSIDE_DIR/etc_canary_qaged"
  pq_src_aged="$MOCK_HOME/.cache/priv_q_aged"
  mkdir -p "$pq_canary_aged" "$pq_src_aged/nested"
  printf 'root-canary-aged\n' > "$pq_canary_aged/passwd"
  printf 'keep-aged\n' > "$pq_src_aged/nested/old.txt"
  touch -d '10 days ago' "$pq_src_aged/nested/old.txt"
  chmod 000 "$pq_src_aged"
  cat > "$TEST_ENV_DIR/priv_q_aged.conf" <<'EOF'
safe|Priv Quarantine Aged|$HOME/.cache/priv_q_aged|Privileged aged quarantine race|7||
EOF
  pq_aged_marker="$TEST_ENV_DIR/q_aged_swapped"
  pq_aged_log="$TEST_ENV_DIR/q_aged.sudo"
  : > "$pq_aged_log"
  cat > "$TEST_ENV_DIR/hook_q_aged.sh" <<EOF
#!/usr/bin/env bash
if [[ ! -f "$pq_aged_marker" && -d "$MOCK_HOME/.cache/linux-cleaner/quarantine" ]]; then
  sess=\$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -mindepth 1 -maxdepth 1 -type d -print -quit 2>/dev/null)
  if [[ -n "\$sess" ]]; then
    : > "$pq_aged_marker"
    ln -s "$pq_canary_aged" "\$sess/0_Priv_Quarantine_Aged"
  fi
fi
EOF
  chmod +x "$TEST_ENV_DIR/hook_q_aged.sh"
  pq_aged_ok=true
  MOCK_SUDO_UNLOCK_PATH="$pq_src_aged" MOCK_SUDO_LOG="$pq_aged_log" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_q_aged.sh" \
    run_test_case "Privileged Aged Quarantine Swapped Staging Path" 1 "priv_q_aged.log" \
      --config "$TEST_ENV_DIR/priv_q_aged.conf" --clean --trash --force || pq_aged_ok=false
  chmod 755 "$pq_src_aged" 2>/dev/null || true
  if [[ "$pq_aged_ok" != true ]] \
     || [[ ! -f "$pq_aged_marker" ]] \
     || ! grep -qx 'keep-aged' "$pq_src_aged/nested/old.txt" \
     || ! grep -qx 'root-canary-aged' "$pq_canary_aged/passwd" \
     || [[ -e "$pq_canary_aged/nested" ]] \
     || grep -qE '^(mkdir |mv |chown |rm |python3 -IBS -c exec\("# payload-move-noreplace)' "$pq_aged_log" \
     || grep -qF "$pq_canary_aged" "$pq_aged_log"; then
    echo -e "${RED}FAIL: privileged aged quarantine followed or mutated a swapped staging symlink.${NC}"
    cat "$TEST_ENV_DIR/priv_q_aged.log" "$pq_aged_log" 2>/dev/null || true
    exit 1
  fi

  # The session directory itself swapped for a symlink before the privileged move.
  setup_mock_env
  pq_canary_sess="$OUTSIDE_DIR/etc_canary_qsess"
  pq_src_sess="$MOCK_HOME/.cache/priv_q_sess"
  mkdir -p "$pq_canary_sess" "$pq_src_sess"
  printf 'root-canary\n' > "$pq_canary_sess/passwd"
  printf 'keep-source\n' > "$pq_src_sess/payload.txt"
  chmod 000 "$pq_src_sess"
  cat > "$TEST_ENV_DIR/priv_q_sess.conf" <<'EOF'
safe|Priv Quarantine Sess|$HOME/.cache/priv_q_sess|Privileged session dir race|0||
EOF
  pq_sess_marker="$TEST_ENV_DIR/q_sess_swapped"
  pq_sess_log="$TEST_ENV_DIR/q_sess.sudo"
  : > "$pq_sess_log"
  cat > "$TEST_ENV_DIR/hook_q_sess.sh" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "du" ]]; then
  chmod 755 "$pq_src_sess" 2>/dev/null || true
fi
if [[ ! -f "$pq_sess_marker" && -d "$MOCK_HOME/.cache/linux-cleaner/quarantine" ]]; then
  sess=\$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -mindepth 1 -maxdepth 1 -type d -print -quit 2>/dev/null)
  if [[ -n "\$sess" ]]; then
    : > "$pq_sess_marker"
    mv -T -- "\$sess" "\$sess.aside"
    ln -s "$pq_canary_sess" "\$sess"
  fi
fi
EOF
  chmod +x "$TEST_ENV_DIR/hook_q_sess.sh"
  pq_sess_ok=true
  MOCK_SUDO_LOG="$pq_sess_log" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_q_sess.sh" \
    run_test_case "Privileged Quarantine Swapped Session Directory" 1 "priv_q_sess.log" \
      --config "$TEST_ENV_DIR/priv_q_sess.conf" --clean --trash --force || pq_sess_ok=false
  chmod 755 "$pq_src_sess" 2>/dev/null || true
  if [[ "$pq_sess_ok" != true ]] \
     || [[ ! -f "$pq_sess_marker" ]] \
     || ! grep -qx 'keep-source' "$pq_src_sess/payload.txt" \
     || [[ "$(find "$pq_canary_sess" -mindepth 1 | wc -l)" -ne 1 ]] \
     || grep -qE '^(mv |chown |rm |mkdir |python3 -IBS -c exec\("# payload-move-noreplace)' "$pq_sess_log"; then
    echo -e "${RED}FAIL: privileged quarantine moved into a session directory swapped for a symlink.${NC}"
    cat "$TEST_ENV_DIR/priv_q_sess.log" "$pq_sess_log" 2>/dev/null || true
    exit 1
  fi
  echo -e "${GREEN}PASS: privileged full and aged quarantine refuse a swapped staging symlink or session directory and leave source and canary intact.${NC}"
fi

if [[ "$EUID" -ne 0 ]]; then
  echo -e "\n${BOLD}Test Case: Privileged Quarantine Refuses Chown On Post-Move Swapped Path${NC}"
  # Full quarantine: swap destination for a symlink right after the privileged mv succeeds.
  setup_mock_env
  pqc_canary_full="$OUTSIDE_DIR/etc_canary_qfull_chown"
  pqc_src_full="$MOCK_HOME/.cache/priv_q_full_chown"
  mkdir -p "$pqc_canary_full" "$pqc_src_full"
  printf 'root-canary-full-chown\n' > "$pqc_canary_full/passwd"
  printf 'move-me\n' > "$pqc_src_full/payload.txt"
  chmod 000 "$pqc_src_full"
  cat > "$TEST_ENV_DIR/priv_q_full_chown.conf" <<'EOF'
safe|Priv Quarantine Full Chown|$HOME/.cache/priv_q_full_chown|Privileged full post-mv chown race|0||
EOF
  pqc_full_marker="$TEST_ENV_DIR/q_full_chown_swapped"
  pqc_full_log="$TEST_ENV_DIR/q_full_chown.sudo"
  : > "$pqc_full_log"
  cat > "$TEST_ENV_DIR/hook_q_full_chown.sh" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "du" ]]; then
  chmod 755 "$pqc_src_full" 2>/dev/null || true
fi
if [[ ! -f "$pqc_full_marker" && -d "$MOCK_HOME/.cache/linux-cleaner/quarantine" ]]; then
  sess=\$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -mindepth 1 -maxdepth 1 -type d -print -quit 2>/dev/null)
  if [[ -n "\$sess" && -f "\$sess/0_Priv_Quarantine_Full_Chown/payload.txt" ]]; then
    : > "$pqc_full_marker"
    mv -T -- "\$sess/0_Priv_Quarantine_Full_Chown" "\$sess/0_Priv_Quarantine_Full_Chown.aside"
    ln -s -- "$pqc_canary_full" "\$sess/0_Priv_Quarantine_Full_Chown"
  fi
fi
EOF
  chmod +x "$TEST_ENV_DIR/hook_q_full_chown.sh"
  pqc_full_ok=true
  MOCK_SUDO_LOG="$pqc_full_log" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_q_full_chown.sh" \
    run_test_case "Privileged Full Quarantine Post-Move Chown Guard" 1 "priv_q_full_chown.log" \
      --config "$TEST_ENV_DIR/priv_q_full_chown.conf" --clean --trash --force || pqc_full_ok=false
  chmod 755 "$pqc_src_full" 2>/dev/null || true
  if [[ "$pqc_full_ok" != true ]] \
     || [[ ! -f "$pqc_full_marker" ]] \
     || ! grep -qE '^(mv |python3 -IBS -c exec\("# payload-move-noreplace)' "$pqc_full_log" \
     || grep -qE '^chown ' "$pqc_full_log" \
     || ! grep -qF "refusing to chown" "$TEST_ENV_DIR/priv_q_full_chown.log" \
     || ! grep -qx 'root-canary-full-chown' "$pqc_canary_full/passwd" \
     || [[ "$(find "$pqc_canary_full" -mindepth 1 | wc -l)" -ne 1 ]]; then
    echo -e "${RED}FAIL: privileged full quarantine did not refuse chown on a post-move swapped destination.${NC}"
    cat "$TEST_ENV_DIR/priv_q_full_chown.log" "$pqc_full_log" 2>/dev/null || true
    exit 1
  fi

  # Aged quarantine: swap staging directory for a symlink right after the privileged per-file move succeeds.
  setup_mock_env
  pqc_canary_aged="$OUTSIDE_DIR/etc_canary_qaged_chown"
  pqc_src_aged="$MOCK_HOME/.cache/priv_q_aged_chown"
  mkdir -p "$pqc_canary_aged" "$pqc_src_aged/nested"
  printf 'root-canary-aged-chown\n' > "$pqc_canary_aged/passwd"
  printf 'move-aged\n' > "$pqc_src_aged/nested/old.txt"
  touch -d '10 days ago' "$pqc_src_aged/nested/old.txt"
  chmod 000 "$pqc_src_aged"
  cat > "$TEST_ENV_DIR/priv_q_aged_chown.conf" <<'EOF'
safe|Priv Quarantine Aged Chown|$HOME/.cache/priv_q_aged_chown|Privileged aged post-mv chown race|7||
EOF
  pqc_aged_marker="$TEST_ENV_DIR/q_aged_chown_swapped"
  pqc_aged_log="$TEST_ENV_DIR/q_aged_chown.sudo"
  : > "$pqc_aged_log"
  cat > "$TEST_ENV_DIR/hook_q_aged_chown.sh" <<EOF
#!/usr/bin/env bash
if [[ ! -f "$pqc_aged_marker" && -d "$MOCK_HOME/.cache/linux-cleaner/quarantine" ]]; then
  sess=\$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -mindepth 1 -maxdepth 1 -type d -print -quit 2>/dev/null)
  if [[ -n "\$sess" && -f "\$sess/0_Priv_Quarantine_Aged_Chown/nested/old.txt" ]]; then
    : > "$pqc_aged_marker"
    mv -T -- "\$sess/0_Priv_Quarantine_Aged_Chown" "\$sess/0_Priv_Quarantine_Aged_Chown.aside"
    ln -s -- "$pqc_canary_aged" "\$sess/0_Priv_Quarantine_Aged_Chown"
  fi
fi
EOF
  chmod +x "$TEST_ENV_DIR/hook_q_aged_chown.sh"
  pqc_aged_ok=true
  MOCK_SUDO_UNLOCK_PATH="$pqc_src_aged" MOCK_SUDO_LOG="$pqc_aged_log" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_q_aged_chown.sh" \
    run_test_case "Privileged Aged Quarantine Post-Move Chown Guard" 1 "priv_q_aged_chown.log" \
      --config "$TEST_ENV_DIR/priv_q_aged_chown.conf" --clean --trash --force || pqc_aged_ok=false
  chmod 755 "$pqc_src_aged" 2>/dev/null || true
  if [[ "$pqc_aged_ok" != true ]] \
     || [[ ! -f "$pqc_aged_marker" ]] \
     || [[ -e "$pqc_src_aged/nested/old.txt" ]] \
     || grep -qE '^chown ' "$pqc_aged_log" \
     || ! grep -qF "refusing to chown" "$TEST_ENV_DIR/priv_q_aged_chown.log" \
     || ! grep -qx 'root-canary-aged-chown' "$pqc_canary_aged/passwd" \
     || [[ "$(find "$pqc_canary_aged" -mindepth 1 | wc -l)" -ne 1 ]]; then
    echo -e "${RED}FAIL: privileged aged quarantine did not refuse chown on a post-move swapped staging directory.${NC}"
    cat "$TEST_ENV_DIR/priv_q_aged_chown.log" "$pqc_aged_log" 2>/dev/null || true
    exit 1
  fi
  echo -e "${GREEN}PASS: privileged full and aged quarantine refuse chown on a post-move swapped symlink and leave canary untouched.${NC}"
fi

if [[ "$EUID" -ne 0 ]]; then
  echo -e "\n${BOLD}Test Case: Privileged Quarantine Keeps Partial Copy In Swapped Session${NC}"
  setup_mock_env
  pqp_canary="$OUTSIDE_DIR/etc_canary_qpartial"
  pqp_src="$MOCK_HOME/.cache/priv_q_partial"
  mkdir -p "$pqp_canary/0_Priv_Quarantine_Partial" "$pqp_src"
  printf 'canary-must-survive\n' > "$pqp_canary/0_Priv_Quarantine_Partial/payload.txt"
  printf 'root-canary\n' > "$pqp_canary/passwd"
  printf 'keep-source\n' > "$pqp_src/payload.txt"
  chmod 000 "$pqp_src"
  cat > "$TEST_ENV_DIR/priv_q_partial.conf" <<'EOF'
safe|Priv Quarantine Partial|$HOME/.cache/priv_q_partial|Privileged partial copy cleanup race|0||
EOF
  pqp_marker="$TEST_ENV_DIR/q_partial_swapped"
  pqp_log="$TEST_ENV_DIR/q_partial.sudo"
  : > "$pqp_log"
  cat > "$TEST_ENV_DIR/bin/python3" <<'PQP_PY'
#!/usr/bin/env bash
src="${@: -2:1}" dest="${!#}"
if [[ "$*" == *"# payload-move-noreplace"* && "$src" == */.cache/priv_q_partial ]]; then
  cp -a -- "$src" "$dest" || exit 1
  sess=${dest%/*}
  /usr/bin/mv -T -- "$sess" "$sess.aside" && ln -s -- "$PQP_CANARY" "$sess" && touch "$PQP_MARKER"
  exit 3
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
PQP_PY
  chmod +x "$TEST_ENV_DIR/bin/python3"
  cat > "$TEST_ENV_DIR/hook_q_partial.sh" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "du" ]]; then chmod 755 "$pqp_src"; fi
EOF
  chmod +x "$TEST_ENV_DIR/hook_q_partial.sh"
  pqp_ok=true
  PQP_CANARY="$pqp_canary" PQP_MARKER="$pqp_marker" MOCK_SUDO_LOG="$pqp_log" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_q_partial.sh" \
    run_test_case "Privileged Quarantine Keeps Partial Copy In Swapped Session" 1 "priv_q_partial.log" \
      --config "$TEST_ENV_DIR/priv_q_partial.conf" --clean --trash --force || pqp_ok=false
  rm -f "$TEST_ENV_DIR/bin/python3"
  chmod 755 "$pqp_src" 2>/dev/null || true
  if [[ "$pqp_ok" != true ]] \
     || [[ ! -f "$pqp_marker" ]] \
     || ! grep -qx 'keep-source' "$pqp_src/payload.txt" \
     || ! grep -qx 'canary-must-survive' "$pqp_canary/0_Priv_Quarantine_Partial/payload.txt" \
     || ! grep -qx 'root-canary' "$pqp_canary/passwd" \
     || ! grep -qF "manual inspection" "$TEST_ENV_DIR/priv_q_partial.log" \
     || ! grep -qx keep-source "$MOCK_HOME"/.cache/linux-cleaner/quarantine/*.aside/0_Priv_Quarantine_Partial/payload.txt \
     || ! grep -q '^pending-full|' "$MOCK_HOME"/.cache/linux-cleaner/quarantine/*.aside/quarantine.meta \
     || grep -qE '^rm ' "$pqp_log" \
     || grep -qF "$pqp_canary" "$pqp_log"; then
    echo -e "${RED}FAIL: privileged quarantine partial-copy cleanup deleted through a swapped session symlink.${NC}"
    cat "$TEST_ENV_DIR/priv_q_partial.log" "$pqp_log" 2>/dev/null || true
    exit 1
  fi
  echo -e "${GREEN}PASS: privileged quarantine preserves the partial copy, its record, the source and the canary.${NC}"
fi

if [[ "$EUID" -ne 0 ]]; then
  echo -e "\n${BOLD}Test Case: Privileged Delete Rechecks The Path After Confirmation${NC}"
  setup_mock_env
  pd_canary_full="$OUTSIDE_DIR/etc_canary_del_full"
  pd_src_full="$MOCK_HOME/.cache/priv_del_full"
  pd_saved_full="$TEST_ENV_DIR/saved_cache_full"
  mkdir -p "$pd_canary_full/priv_del_full" "$pd_src_full"
  printf 'must-survive-full\n' > "$pd_canary_full/priv_del_full/secret.txt"
  printf 'cache-data\n' > "$pd_src_full/cache.txt"
  chmod 000 "$pd_src_full"
  cat > "$TEST_ENV_DIR/priv_del_full.conf" <<'EOF'
safe|Priv Delete Full|$HOME/.cache/priv_del_full|Privileged full delete race|0||
EOF
  pd_full_marker="$TEST_ENV_DIR/del_full_swapped"
  pd_full_log="$TEST_ENV_DIR/del_full.sudo"
  pd_full_report="${XDG_STATE_HOME:-$MOCK_HOME/.local/state}/linux-cleaner/last-report.txt"
  : > "$pd_full_log"
  cat > "$TEST_ENV_DIR/hook_del_full.sh" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "du" ]]; then
  chmod 755 "$pd_src_full" 2>/dev/null || true
fi
if [[ ! -f "$pd_full_marker" && -f "$pd_full_report" ]]; then
  : > "$pd_full_marker"
  mv "$MOCK_HOME/.cache" "$pd_saved_full"
  ln -s "$pd_canary_full" "$MOCK_HOME/.cache"
fi
EOF
  chmod +x "$TEST_ENV_DIR/hook_del_full.sh"
  pd_full_ok=true
  MOCK_SUDO_LOG="$pd_full_log" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_del_full.sh" \
    run_test_case "Privileged Full Delete Path Swap After Confirmation" 1 "priv_del_full.log" \
      --config "$TEST_ENV_DIR/priv_del_full.conf" --clean --force || pd_full_ok=false
  chmod 755 "$pd_saved_full/priv_del_full" "$pd_src_full" 2>/dev/null || true
  if [[ "$pd_full_ok" != true ]] \
     || [[ ! -f "$pd_full_marker" ]] \
     || ! grep -qx 'must-survive-full' "$pd_canary_full/priv_del_full/secret.txt" \
     || ! grep -qx 'cache-data' "$pd_saved_full/priv_del_full/cache.txt" \
     || ! grep -qF "path changed since analysis" "$TEST_ENV_DIR/priv_del_full.log" \
     || grep -qE '^rm ' "$pd_full_log" \
     || grep -qF "$pd_canary_full" "$pd_full_log"; then
    echo -e "${RED}FAIL: privileged full delete did not refuse a path whose parent was swapped for a symlink after analysis.${NC}"
    cat "$TEST_ENV_DIR/priv_del_full.log" "$pd_full_log" 2>/dev/null || true
    exit 1
  fi

  setup_mock_env
  pd_canary_aged="$OUTSIDE_DIR/etc_canary_del_aged"
  pd_src_aged="$MOCK_HOME/.cache/priv_del_aged"
  pd_saved_aged="$TEST_ENV_DIR/saved_cache_aged"
  mkdir -p "$pd_canary_aged/priv_del_aged" "$pd_src_aged"
  printf 'must-survive-aged\n' > "$pd_canary_aged/priv_del_aged/secret_old.txt"
  printf 'old-cache\n' > "$pd_src_aged/old.txt"
  touch -d '10 days ago' "$pd_canary_aged/priv_del_aged/secret_old.txt" "$pd_src_aged/old.txt"
  chmod 000 "$pd_src_aged"
  cat > "$TEST_ENV_DIR/priv_del_aged.conf" <<'EOF'
safe|Priv Delete Aged|$HOME/.cache/priv_del_aged|Privileged aged delete race|7||
EOF
  pd_aged_marker="$TEST_ENV_DIR/del_aged_swapped"
  pd_aged_log="$TEST_ENV_DIR/del_aged.sudo"
  pd_aged_report="${XDG_STATE_HOME:-$MOCK_HOME/.local/state}/linux-cleaner/last-report.txt"
  : > "$pd_aged_log"
  cat > "$TEST_ENV_DIR/hook_del_aged.sh" <<EOF
#!/usr/bin/env bash
if [[ ! -f "$pd_aged_marker" && -f "$pd_aged_report" ]]; then
  : > "$pd_aged_marker"
  mv "$MOCK_HOME/.cache" "$pd_saved_aged"
  ln -s "$pd_canary_aged" "$MOCK_HOME/.cache"
fi
EOF
  chmod +x "$TEST_ENV_DIR/hook_del_aged.sh"
  pd_aged_ok=true
  MOCK_SUDO_UNLOCK_PATH="$pd_src_aged" MOCK_SUDO_LOG="$pd_aged_log" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_del_aged.sh" \
    run_test_case "Privileged Aged Delete Path Swap After Confirmation" 1 "priv_del_aged.log" \
      --config "$TEST_ENV_DIR/priv_del_aged.conf" --clean --force || pd_aged_ok=false
  chmod 755 "$pd_saved_aged/priv_del_aged" "$pd_src_aged" 2>/dev/null || true
  if [[ "$pd_aged_ok" != true ]] \
     || [[ ! -f "$pd_aged_marker" ]] \
     || ! grep -qx 'must-survive-aged' "$pd_canary_aged/priv_del_aged/secret_old.txt" \
     || ! grep -qx 'old-cache' "$pd_saved_aged/priv_del_aged/old.txt" \
     || ! grep -qF "path changed since analysis" "$TEST_ENV_DIR/priv_del_aged.log" \
     || grep -qE '^rm | -delete' "$pd_aged_log" \
     || grep -qF "$pd_canary_aged" "$pd_aged_log"; then
    echo -e "${RED}FAIL: privileged aged delete did not refuse a path whose parent was swapped for a symlink after analysis.${NC}"
    cat "$TEST_ENV_DIR/priv_del_aged.log" "$pd_aged_log" 2>/dev/null || true
    exit 1
  fi
  echo -e "${GREEN}PASS: privileged full and aged delete re-verify the target path as root and refuse symlink-swapped paths.${NC}"
fi

if [[ "$EUID" -ne 0 ]]; then
  echo -e "\n${BOLD}Test Case: Privileged Aged Quarantine Rechecks Each File Chain${NC}"
  setup_mock_env
  ac_canary="$OUTSIDE_DIR/etc_canary_aged_chain"
  ac_src="$MOCK_HOME/.cache/priv_aged_chain"
  mkdir -p "$ac_canary" "$ac_src/sub"
  printf 'root-secret\n' > "$ac_canary/shadow"
  printf 'old-cache\n' > "$ac_src/sub/shadow"
  touch -d '10 days ago' "$ac_src/sub/shadow"
  chmod 000 "$ac_src"
  cat > "$TEST_ENV_DIR/priv_aged_chain.conf" <<'EOF'
safe|Priv Aged Chain|$HOME/.cache/priv_aged_chain|Privileged aged subdir race|7||
EOF
  ac_marker="$TEST_ENV_DIR/aged_chain_swapped"
  ac_log="$TEST_ENV_DIR/aged_chain.sudo"
  : > "$ac_log"
  cat > "$TEST_ENV_DIR/hook_aged_chain.sh" <<EOF
#!/usr/bin/env bash
if [[ ! -f "$ac_marker" && "\$*" == *"/sub/shadow"* ]]; then
  : > "$ac_marker"
  chmod 700 "$ac_src"
  mv -T -- "$ac_src/sub" "$ac_src/sub.bak"
  ln -s "$ac_canary" "$ac_src/sub"
fi
EOF
  chmod +x "$TEST_ENV_DIR/hook_aged_chain.sh"
  ac_ok=true
  MOCK_SUDO_UNLOCK_PATH="$ac_src" MOCK_SUDO_LOG="$ac_log" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_aged_chain.sh" \
    run_test_case "Privileged Aged Quarantine Swapped Subdir Chain" 1 "priv_aged_chain.log" \
      --config "$TEST_ENV_DIR/priv_aged_chain.conf" --clean --trash --force || ac_ok=false
  chmod 755 "$ac_src" 2>/dev/null || true
  if [[ "$ac_ok" != true ]] \
     || [[ ! -f "$ac_marker" ]] \
     || ! grep -qx 'root-secret' "$ac_canary/shadow" \
     || ! grep -qx 'old-cache' "$ac_src/sub.bak/shadow" \
     || [[ -n "$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -name shadow 2>/dev/null)" ]] \
     || ! grep -qF "symlinked or non-directory ancestor" "$TEST_ENV_DIR/priv_aged_chain.log" \
     || grep -qE '^chown ' "$ac_log" \
     || grep -qF "$ac_canary" "$ac_log"; then
    echo -e "${RED}FAIL: privileged aged quarantine followed a swapped subdirectory symlink under the target.${NC}"
    cat "$TEST_ENV_DIR/priv_aged_chain.log" "$ac_log" 2>/dev/null || true
    exit 1
  fi

  # Steady-state sudo cost for 20 files at depth 1: at most 2 sudo calls per file
  # plus a constant 26 covering analysis probes, session/staging setup, find,
  # chown, staging cleanup, and the once-per-run root python3 probe.
  setup_mock_env
  ac_cost_src="$MOCK_HOME/.cache/priv_aged_cost"
  mkdir -p "$ac_cost_src/sub"
  for ac_idx in 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15 16 17 18 19 20; do
    printf 'aged-%s\n' "$ac_idx" > "$ac_cost_src/sub/f_${ac_idx}.txt"
    touch -d '10 days ago' "$ac_cost_src/sub/f_${ac_idx}.txt"
  done
  chmod 000 "$ac_cost_src"
  cat > "$TEST_ENV_DIR/priv_aged_cost.conf" <<'EOF'
safe|Priv Aged Cost|$HOME/.cache/priv_aged_cost|Privileged aged cost check|7||
EOF
  ac_cost_log="$TEST_ENV_DIR/aged_cost.sudo"
  : > "$ac_cost_log"
  ac_cost_ok=true
  MOCK_SUDO_UNLOCK_PATH="$ac_cost_src" MOCK_SUDO_LOG="$ac_cost_log" \
    run_test_case "Privileged Aged Quarantine Steady-State Sudo Cost" 0 "priv_aged_cost.log" \
      --config "$TEST_ENV_DIR/priv_aged_cost.conf" --clean --trash --force || ac_cost_ok=false
  chmod 755 "$ac_cost_src" 2>/dev/null || true
  ac_sudo_calls=$(wc -l < "$ac_cost_log")
  ac_sudo_budget=$((2 * 20 + 26))
  ac_moved_count=$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -type f -name 'f_*.txt' 2>/dev/null | wc -l)
  if [[ "$ac_cost_ok" != true ]] \
     || [[ "$ac_moved_count" -ne 20 ]] \
     || [[ -z "$(find "$ac_cost_src/sub" -maxdepth 0 -type d -empty -print)" ]] \
     || [[ "$ac_sudo_calls" -gt "$ac_sudo_budget" ]]; then
    echo -e "${RED}FAIL: expected 20 quarantined files and an empty source subdirectory (moved $ac_moved_count, used $ac_sudo_calls of $ac_sudo_budget sudo calls).${NC}"
    cat "$TEST_ENV_DIR/priv_aged_cost.log" 2>/dev/null || true
    exit 1
  fi
  echo -e "${GREEN}PASS: privileged aged quarantine rechecks each file ancestor chain in one root step ($ac_sudo_calls sudo calls for 20 files).${NC}"
fi

if [[ "$EUID" -ne 0 ]]; then
  echo -e "\n${BOLD}Test Case: Privileged Blocked Lookup Resolves As Root${NC}"
  setup_mock_env
  bl_root="$OUTSIDE_DIR/priv_blocked_root"
  mkdir -p "$bl_root/v1/cache"
  printf 'blocked-cache-data\n' > "$bl_root/v1/cache/item.bin"
  ln -s "$bl_root/v1" "$bl_root/current"
  chmod 000 "$bl_root"
  cat > "$TEST_ENV_DIR/priv_blocked_ok.conf" <<EOF
safe|Priv Blocked App|$bl_root/current/cache|Target inside root-only dir behind symlink|0||
EOF
  bl_marker="$TEST_ENV_DIR/blocked_unlocked"
  bl_log="$TEST_ENV_DIR/blocked_ok.sudo"
  : > "$bl_log"
  cat > "$TEST_ENV_DIR/hook_blocked_ok.sh" <<EOF
#!/usr/bin/env bash
if [[ ! -f "$bl_marker" ]]; then
  : > "$bl_marker"
  chmod 700 "$bl_root"
fi
EOF
  chmod +x "$TEST_ENV_DIR/hook_blocked_ok.sh"
  bl_ok=true
  MOCK_SUDO_LOG="$bl_log" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_blocked_ok.sh" \
    run_test_case "Privileged Blocked Lookup Cleans Resolved Target" 0 "priv_blocked_ok.log" \
      --config "$TEST_ENV_DIR/priv_blocked_ok.conf" --clean --force || bl_ok=false
  chmod 700 "$bl_root" 2>/dev/null || true
  if [[ "$bl_ok" != true ]] \
     || [[ ! -f "$bl_marker" ]] \
     || [[ -e "$bl_root/v1/cache" ]] \
     || [[ ! -d "$bl_root/v1" ]] \
     || grep -qF "path changed since analysis" "$TEST_ENV_DIR/priv_blocked_ok.log"; then
    echo -e "${RED}FAIL: privileged target behind a symlink inside a blocked directory was refused instead of resolved as root.${NC}"
    cat "$TEST_ENV_DIR/priv_blocked_ok.log" "$bl_log" 2>/dev/null || true
    exit 1
  fi

  # Safety gates must re-run on the root-resolved path (protected path, '|' refusal,
  # leaf symlink, [UNSAFE] HOME/system directory, and .git metadata).
  setup_mock_env
  bl_root2="$OUTSIDE_DIR/priv_blocked_guard"
  bl_root_home="$OUTSIDE_DIR/priv_blocked_home"
  bl_root_git="$OUTSIDE_DIR/priv_blocked_git"
  bl_prot="$OUTSIDE_DIR/priv_blocked_prot"
  bl_leaf_canary="$OUTSIDE_DIR/priv_blocked_leaf_canary"
  bl_git="$OUTSIDE_DIR/priv_blocked_repo"
  mkdir -p "$bl_root2/v1" "$bl_root2/bad|pipe/cache" "$bl_root_home" "$bl_root_git" \
    "$bl_prot/sub" "$bl_leaf_canary" "$bl_git/.git/objects"
  printf 'keep-prot\n' > "$bl_prot/sub/keep.txt"
  printf 'keep-pipe\n' > "$bl_root2/bad|pipe/cache/keep.txt"
  printf 'keep-leaf\n' > "$bl_leaf_canary/keep.txt"
  printf 'keep-home\n' > "$MOCK_HOME/blocked_home_canary.txt"
  printf 'keep-git\n' > "$bl_git/.git/objects/keep.txt"
  ln -s "$bl_prot" "$bl_root2/to_prot"
  ln -s "$bl_root2/bad|pipe" "$bl_root2/to_pipe"
  ln -s "$bl_root2/v1" "$bl_root2/current"
  ln -s "$bl_leaf_canary" "$bl_root2/v1/leaf_link"
  ln -s "$(dirname "$MOCK_HOME")" "$bl_root_home/to_home_parent"
  ln -s "$bl_git/.git" "$bl_root_git/to_git"
  # Give the HOME and .git rows their own blocked parents so unlocking an earlier
  # row never makes them resolvable unprivileged, and keep .git/objects unreadable
  # unprivileged so count_git_tracked does not mask the root-resolved .git branch.
  chmod 000 "$bl_root2" "$bl_root_home" "$bl_root_git" "$bl_git/.git/objects"
  cat > "$TEST_ENV_DIR/priv_blocked_guard.conf" <<EOF
protect|$bl_prot
safe|Blocked Protected|$bl_root2/to_prot/sub|Resolves under protected path|0||
safe|Blocked Pipe|$bl_root2/to_pipe/cache|Resolves to path containing pipe|0||
safe|Blocked Leaf Link|$bl_root2/current/leaf_link|Resolves to leaf symlink|0||
safe|Blocked Home|$bl_root_home/to_home_parent/$(basename "$MOCK_HOME")|Resolves to HOME itself|0||
safe|Blocked Git Meta|$bl_root_git/to_git/objects|Resolves to .git/objects|0||
EOF
  bl_marker2="$TEST_ENV_DIR/blocked_guard_unlocked"
  bl_log2="$TEST_ENV_DIR/blocked_guard.sudo"
  : > "$bl_log2"
  cat > "$TEST_ENV_DIR/hook_blocked_guard.sh" <<EOF
#!/usr/bin/env bash
case "\$*" in
  *"$bl_root2/"*) : > "$bl_marker2"; chmod 700 "$bl_root2" ;;
  *"$bl_root_home/"*) : > "$bl_marker2"; chmod 700 "$bl_root_home" ;;
  *"$bl_root_git/"*) : > "$bl_marker2"; chmod 700 "$bl_root_git" ;;
esac
EOF
  chmod +x "$TEST_ENV_DIR/hook_blocked_guard.sh"
  bl_guard_ok=true
  MOCK_SUDO_LOG="$bl_log2" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_blocked_guard.sh" \
    run_test_case "Privileged Blocked Lookup Re-runs Safety Checks" 0 "priv_blocked_guard.log" \
      --config "$TEST_ENV_DIR/priv_blocked_guard.conf" --clean --force || bl_guard_ok=false
  chmod 700 "$bl_root2" "$bl_root_home" "$bl_root_git" "$bl_git/.git/objects" 2>/dev/null || true
  if [[ "$bl_guard_ok" != true ]] \
     || [[ ! -f "$bl_marker2" ]] \
     || ! grep -qx 'keep-prot' "$bl_prot/sub/keep.txt" \
     || ! grep -qx 'keep-pipe' "$bl_root2/bad|pipe/cache/keep.txt" \
     || ! grep -qx 'keep-leaf' "$bl_leaf_canary/keep.txt" \
     || ! grep -qx 'keep-home' "$MOCK_HOME/blocked_home_canary.txt" \
     || ! grep -qx 'keep-git' "$bl_git/.git/objects/keep.txt" \
     || ! grep -qF "resolved path contains '|'" "$TEST_ENV_DIR/priv_blocked_guard.log" \
     || ! grep -qF "Refusing to delete symlink target" "$TEST_ENV_DIR/priv_blocked_guard.log" \
     || ! grep -qF "[UNSAFE] Blocked Home:" "$TEST_ENV_DIR/priv_blocked_guard.log" \
     || ! grep -qF "Blocked Git Meta: skipped: '$bl_git/.git/objects' is git repository metadata." "$TEST_ENV_DIR/priv_blocked_guard.log" \
     || grep -qE '^rm ' "$bl_log2"; then
    echo -e "${RED}FAIL: root-resolved blocked target bypassed protected/pipe/symlink/unsafe/git safety checks.${NC}"
    cat "$TEST_ENV_DIR/priv_blocked_guard.log" "$bl_log2" 2>/dev/null || true
    exit 1
  fi
  echo -e "${GREEN}PASS: privileged blocked-lookup targets resolve once as root and re-run safety checks before cleanup.${NC}"
fi

if [[ "$EUID" -ne 0 ]]; then
  echo -e "\n${BOLD}Test Case: Privileged Blocked Dot-Dot Target Resolves As Root${NC}"
  setup_mock_env
  bd_priv="$OUTSIDE_DIR/priv_dotdot_root"
  bd_priv_loop="$OUTSIDE_DIR/priv_dotdot_loop"
  bd_priv_reg="$OUTSIDE_DIR/priv_dotdot_reg"
  bd_canary="$OUTSIDE_DIR/priv_dotdot_canary"
  bd_prot="$OUTSIDE_DIR/priv_dotdot_prot"
  mkdir -p "$bd_priv" "$bd_priv_loop" "$bd_priv_reg/keep" "$bd_canary/sub" "$bd_prot/nested/sub"
  printf 'keep-priv-root\n' > "$bd_priv/keep.txt"
  printf 'keep-canary\n' > "$bd_canary/secret.txt"
  printf 'keep-prot\n' > "$bd_prot/keep.txt"
  printf 'regfile-data\n' > "$bd_priv_reg/regfile"
  printf 'keep-reg-sibling\n' > "$bd_priv_reg/keep/canary.txt"
  ln -s "$bd_canary/sub" "$bd_priv/link"
  ln -s "$bd_prot/nested" "$bd_priv/to_prot"
  ln -s loop "$bd_priv_loop/loop"
  bd_priv_dl="$OUTSIDE_DIR/priv_dotdot_dangling"
  mkdir -p "$bd_priv_dl/keep"
  printf 'keep-dangling-sibling\n' > "$bd_priv_dl/keep/canary.txt"
  ln -s "$OUTSIDE_DIR/priv_dotdot_missing" "$bd_priv_dl/dlink"
  bd_priv_abs="$OUTSIDE_DIR/priv_dotdot_absent"
  mkdir -p "$bd_priv_abs/keep"
  printf 'keep-absent-link-sibling\n' > "$bd_priv_abs/keep/canary.txt"
  ln -s "$bd_priv_abs/keep" "$bd_priv_abs/link"
  chmod 000 "$bd_priv" "$bd_priv_loop" "$bd_priv_reg" "$bd_priv_dl" "$bd_priv_abs"
  cat > "$TEST_ENV_DIR/priv_dotdot.conf" <<EOF
protect|$bd_prot
safe|Blocked Link DotDot|$bd_priv/link/..|Symlink followed by .. inside blocked dir|0||
safe|Blocked Prot DotDot|$bd_priv/to_prot/sub/../..|Symlink followed by ../.. resolving to protected dir|0||
safe|Blocked Loop Sub|$bd_priv_loop/loop/sub|Symlink loop inside blocked dir|0||
safe|Blocked Regfile DotDot|$bd_priv_reg/regfile/../keep|Regular file followed by .. inside blocked dir|0||
safe|Blocked Dangling DotDot|$bd_priv_dl/dlink/../keep|Dangling symlink followed by .. inside blocked dir|0||
safe|Blocked Absent Link DotDot|$bd_priv_abs/absent/../link|Missing dir before .. to symlink inside blocked dir|0||
EOF
  bd_marker="$TEST_ENV_DIR/dotdot_unlocked"
  bd_log="$TEST_ENV_DIR/dotdot.sudo"
  cat > "$TEST_ENV_DIR/hook_dotdot.sh" <<EOF
#!/usr/bin/env bash
case "\$*" in
  *"$bd_priv"*) : > "$bd_marker"; chmod 700 "$bd_priv" ;;
  *"$bd_priv_loop"*) : > "$bd_marker"; chmod 700 "$bd_priv_loop" ;;
  *"$bd_priv_reg"*) : > "$bd_marker"; chmod 700 "$bd_priv_reg" ;;
  *"$bd_priv_dl"*) : > "$bd_marker"; chmod 700 "$bd_priv_dl" ;;
  *"$bd_priv_abs"*) : > "$bd_marker"; chmod 700 "$bd_priv_abs" ;;
esac
EOF
  chmod +x "$TEST_ENV_DIR/hook_dotdot.sh"
  : > "$bd_log"
  bd_json_ok=true
  MOCK_SUDO_LOG="$bd_log" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_dotdot.sh" \
    run_test_case "Privileged Blocked Dot-Dot Target Resolves As Root JSON" 0 "priv_dotdot_json.log" \
      --config "$TEST_ENV_DIR/priv_dotdot.conf" --dry-run --json || bd_json_ok=false
  chmod 000 "$bd_priv" "$bd_priv_loop" "$bd_priv_reg" "$bd_priv_dl" "$bd_priv_abs" 2>/dev/null || true
  rm -f "$bd_marker"
  : > "$bd_log"
  bd_ok=true
  MOCK_SUDO_LOG="$bd_log" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_dotdot.sh" \
    run_test_case "Privileged Blocked Dot-Dot Target Resolves As Root" 0 "priv_dotdot.log" \
      --config "$TEST_ENV_DIR/priv_dotdot.conf" --clean --force || bd_ok=false
  chmod 700 "$bd_priv" "$bd_priv_loop" "$bd_priv_reg" "$bd_priv_dl" "$bd_priv_abs" 2>/dev/null || true
  bd_json_check=true
  python3 - "$TEST_ENV_DIR/priv_dotdot_json.log" <<'PY' || bd_json_check=false
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
by_name = {t["name"]: t for t in d["targets"]}
for name in ("Blocked Loop Sub", "Blocked Regfile DotDot", "Blocked Dangling DotDot", "Blocked Absent Link DotDot"):
    t = by_name[name]
    assert t["status"] == "skipped" and t["reason"] == "could not resolve target path as root", t
PY
  if [[ "$bd_json_ok" != true || "$bd_ok" != true || "$bd_json_check" != true ]] \
     || [[ ! -f "$bd_marker" ]] \
     || ! grep -qx 'keep-priv-root' "$bd_priv/keep.txt" \
     || ! grep -qx 'keep-canary' "$bd_canary/secret.txt" \
     || ! grep -qx 'keep-prot' "$bd_prot/keep.txt" \
     || ! grep -qx 'keep-reg-sibling' "$bd_priv_reg/keep/canary.txt" \
     || ! grep -qx 'keep-dangling-sibling' "$bd_priv_dl/keep/canary.txt" \
     || ! grep -qx 'keep-absent-link-sibling' "$bd_priv_abs/keep/canary.txt" \
     || ! grep -qF "Refusing to delete symlink target" "$TEST_ENV_DIR/priv_dotdot.log" \
     || ! grep -qF "Blocked Loop Sub: skipped: could not resolve target path as root." "$TEST_ENV_DIR/priv_dotdot.log" \
     || ! grep -qF "Blocked Regfile DotDot: skipped: could not resolve target path as root." "$TEST_ENV_DIR/priv_dotdot.log" \
     || ! grep -qF "Blocked Dangling DotDot: skipped: could not resolve target path as root." "$TEST_ENV_DIR/priv_dotdot.log" \
     || ! grep -qF "Blocked Absent Link DotDot: skipped: could not resolve target path as root." "$TEST_ENV_DIR/priv_dotdot.log" \
     || grep -qE '^rm ' "$bd_log"; then
    echo -e "${RED}FAIL: privileged blocked '..' target bypassed root resolution or deleted the blocked parent/protected/sibling dir.${NC}"
    cat "$TEST_ENV_DIR/priv_dotdot_json.log" "$TEST_ENV_DIR/priv_dotdot.log" "$bd_log" 2>/dev/null || true
    exit 1
  fi
  echo -e "${GREEN}PASS: privileged blocked '..' targets resolve as root, refuse symlink probes and non-descendable paths, and re-run safety gates.${NC}"
fi

if [[ "$EUID" -ne 0 ]]; then
  echo -e "\n${BOLD}Test Case: Privileged Blocked Lookup Honours Exclude Path${NC}"
  setup_mock_env
  be_priv="$OUTSIDE_DIR/priv_excl_root"
  be_keep="$OUTSIDE_DIR/priv_excl_keep"
  be_other="$MOCK_HOME/.cache/priv_excl_other"
  mkdir -p "$be_priv" "$be_keep/v1/cache" "$be_other"
  printf 'keep-excluded\n' > "$be_keep/v1/cache/keep.txt"
  printf 'drop-other\n' > "$be_other/drop.txt"
  ln -s "$be_keep/v1" "$be_priv/current"
  chmod 000 "$be_priv"
  cat > "$TEST_ENV_DIR/priv_excl_two.conf" <<EOF
safe|Blocked Excluded|$be_priv/current/cache|Resolves under excluded path|0||
safe|Other Cleanable|$be_other|Ordinary target not excluded|0||
EOF
  cat > "$TEST_ENV_DIR/priv_excl_one.conf" <<EOF
safe|Blocked Excluded|$be_priv/current/cache|Only target resolves under excluded path|0||
EOF
  cat > "$TEST_ENV_DIR/priv_excl_missing.conf" <<EOF
safe|Blocked Missing|$be_priv/current/missing|Missing target behind blocked symlink|0||
EOF
  cat > "$TEST_ENV_DIR/priv_excl_action.conf" <<EOF
safe|Action Row|\$HOME/.cache/uv|Skipped action row|0||action:uv_cache_prune
safe|Blocked Excluded|$be_priv/current/cache|Only non-action row resolves under excluded path|0||
EOF
  be_marker="$TEST_ENV_DIR/excl_unlocked"
  be_log="$TEST_ENV_DIR/excl.sudo"
  cat > "$TEST_ENV_DIR/hook_excl.sh" <<EOF
#!/usr/bin/env bash
if [[ ! -f "$be_marker" ]]; then
  : > "$be_marker"
  chmod 700 "$be_priv"
fi
EOF
  chmod +x "$TEST_ENV_DIR/hook_excl.sh"
  : > "$be_log"
  rm -f "$be_marker"
  be_json_ok=true
  MOCK_SUDO_LOG="$be_log" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_excl.sh" \
    run_test_case "Privileged Blocked Lookup Exclude Path JSON" 0 "priv_excl_json.log" \
      --config "$TEST_ENV_DIR/priv_excl_two.conf" --exclude-path "$be_keep" --dry-run --json || be_json_ok=false
  chmod 000 "$be_priv" 2>/dev/null || true
  : > "$be_log"
  rm -f "$be_marker"
  be_clean_ok=true
  MOCK_SUDO_LOG="$be_log" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_excl.sh" \
    run_test_case "Privileged Blocked Lookup Exclude Path Clean" 0 "priv_excl_clean.log" \
      --config "$TEST_ENV_DIR/priv_excl_two.conf" --exclude-path "$be_keep" --clean --force || be_clean_ok=false
  chmod 000 "$be_priv" 2>/dev/null || true
  be_one_log="$TEST_ENV_DIR/excl_one.sudo"
  : > "$be_one_log"
  rm -f "$be_marker"
  be_empty_ok=true
  MOCK_SUDO_LOG="$be_one_log" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_excl.sh" \
    run_test_case "Privileged Blocked Lookup Exclude Path Leaves No Targets" 1 "priv_excl_empty.log" \
      --config "$TEST_ENV_DIR/priv_excl_one.conf" --exclude-path "$be_keep" --clean --force || be_empty_ok=false
  chmod 000 "$be_priv" 2>/dev/null || true
  be_miss_log="$TEST_ENV_DIR/excl_miss.sudo"
  : > "$be_miss_log"
  rm -f "$be_marker"
  be_miss_ok=true
  MOCK_SUDO_LOG="$be_miss_log" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_excl.sh" \
    run_test_case "Privileged Blocked Lookup Missing Target Kept Under Exclude Path" 0 "priv_excl_missing.log" \
      --config "$TEST_ENV_DIR/priv_excl_missing.conf" --exclude-path "$be_keep" --dry-run --json || be_miss_ok=false
  chmod 000 "$be_priv" 2>/dev/null || true
  be_skip_log="$TEST_ENV_DIR/excl_skip.sudo"
  : > "$be_skip_log"
  rm -f "$be_marker"
  be_skip_ok=true
  MOCK_SUDO_LOG="$be_skip_log" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_excl.sh" \
    run_test_case "Privileged Blocked Lookup Exclude Path With Skip Actions" 1 "priv_excl_skip_actions.log" \
      --config "$TEST_ENV_DIR/priv_excl_action.conf" --exclude-path "$be_keep" --skip-actions --clean --force || be_skip_ok=false
  chmod 000 "$be_priv" 2>/dev/null || true
  be_age_log="$TEST_ENV_DIR/excl_age.sudo"
  : > "$be_age_log"
  rm -f "$be_marker"
  be_age_ok=true
  MOCK_SUDO_LOG="$be_age_log" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_excl.sh" \
    run_test_case "Privileged Blocked Lookup Exclude Path With Min Age" 1 "priv_excl_min_age.log" \
      --config "$TEST_ENV_DIR/priv_excl_action.conf" --exclude-path "$be_keep" --min-age 7 --clean --force || be_age_ok=false
  chmod 700 "$be_priv" 2>/dev/null || true
  if [[ "$be_json_ok" != true ]] \
     || [[ "$be_clean_ok" != true ]] \
     || [[ "$be_empty_ok" != true ]] \
     || [[ "$be_miss_ok" != true ]] \
     || [[ "$be_skip_ok" != true ]] \
     || [[ "$be_age_ok" != true ]] \
     || ! python3 - "$TEST_ENV_DIR/priv_excl_json.log" "$TEST_ENV_DIR/priv_excl_missing.log" <<'BE_JSON_PY' \
     || ! grep -qx 'keep-excluded' "$be_keep/v1/cache/keep.txt" \
     || [[ -e "$be_other" ]] \
     || ! grep -qF "Error: --exclude-path $be_keep left no config targets to process." "$TEST_ENV_DIR/priv_excl_empty.log" \
     || ! grep -qF "Error: --skip-actions left no config targets to process." "$TEST_ENV_DIR/priv_excl_skip_actions.log" \
     || ! grep -qF "Error: No eligible config target remains for '--min-age 7' (action:* rows are skipped)." "$TEST_ENV_DIR/priv_excl_min_age.log" \
     || grep -qE '^rm ' "$be_one_log" \
     || grep -qE '^rm ' "$be_skip_log" \
     || grep -qE '^rm ' "$be_age_log"; then
import json, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
names = [t["name"] for t in data["targets"]]
assert names == ["Other Cleanable"], names
miss = json.load(open(sys.argv[2], encoding="utf-8"))
rows = [(t["name"], t["status"]) for t in miss["targets"]]
assert rows == [("Blocked Missing", "missing")], rows
BE_JSON_PY
    echo -e "${RED}FAIL: root-resolved blocked target did not honour --exclude-path, missing-target handling, or filter counter rollbacks.${NC}"
    cat "$TEST_ENV_DIR/priv_excl_json.log" "$TEST_ENV_DIR/priv_excl_clean.log" "$TEST_ENV_DIR/priv_excl_empty.log" "$TEST_ENV_DIR/priv_excl_missing.log" "$TEST_ENV_DIR/priv_excl_skip_actions.log" "$TEST_ENV_DIR/priv_excl_min_age.log" "$be_log" "$be_one_log" "$be_skip_log" "$be_age_log" 2>/dev/null || true
    exit 1
  fi
  echo -e "${GREEN}PASS: privileged blocked-lookup targets honour --exclude-path only when present as root and roll back filter counters when none remain.${NC}"
fi

if [[ "$EUID" -ne 0 ]]; then
  echo -e "\n${BOLD}Test Case: Privileged Delete Of A Vanished Target Is A No-op${NC}"
  setup_mock_env
  pv_src="$MOCK_HOME/.cache/priv_del_vanished"
  mkdir -p "$pv_src"
  printf 'vanishing-cache\n' > "$pv_src/cache.txt"
  chmod 000 "$pv_src"
  cat > "$TEST_ENV_DIR/priv_del_van.conf" <<'EOF'
safe|Priv Del Vanished|$HOME/.cache/priv_del_vanished|Privileged vanished delete target|0||
EOF
  pv_marker="$TEST_ENV_DIR/del_van_removed"
  pv_log="$TEST_ENV_DIR/del_van.sudo"
  pv_report="${XDG_STATE_HOME:-$MOCK_HOME/.local/state}/linux-cleaner/last-report.txt"
  : > "$pv_log"
  cat > "$TEST_ENV_DIR/hook_van_ok.sh" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "du" ]]; then
  chmod 755 "$pv_src" 2>/dev/null || true
fi
if [[ ! -f "$pv_marker" && -f "$pv_report" ]]; then
  : > "$pv_marker"
  rm -rf -- "$pv_src"
fi
EOF
  chmod +x "$TEST_ENV_DIR/hook_van_ok.sh"
  pv_ok=true
  MOCK_SUDO_LOG="$pv_log" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_van_ok.sh" \
    run_test_case "Privileged Delete Vanished Target Clean Ancestors" 0 "priv_del_van_ok.log" \
      --config "$TEST_ENV_DIR/priv_del_van.conf" --clean --force || pv_ok=false
  chmod 755 "$pv_src" 2>/dev/null || true
  if [[ "$pv_ok" != true ]] \
     || [[ ! -f "$pv_marker" ]] \
     || [[ -e "$pv_src" ]] \
     || grep -qF "path changed since analysis" "$TEST_ENV_DIR/priv_del_van_ok.log" \
     || grep -qE '^rm ' "$pv_log"; then
    echo -e "${RED}FAIL: privileged MIN_AGE_DAYS=0 delete of a vanished target with clean ancestors did not succeed as a no-op.${NC}"
    cat "$TEST_ENV_DIR/priv_del_van_ok.log" "$pv_log" 2>/dev/null || true
    exit 1
  fi

  # A target that is absent only because an ancestor became a symlink must still be refused.
  setup_mock_env
  pv_sym_src="$MOCK_HOME/.cache/priv_del_van_sym"
  pv_sym_canary="$OUTSIDE_DIR/etc_canary_van_sym"
  pv_sym_saved="$TEST_ENV_DIR/saved_cache_van_sym"
  mkdir -p "$pv_sym_src" "$pv_sym_canary"
  printf 'cache-data\n' > "$pv_sym_src/cache.txt"
  chmod 000 "$pv_sym_src"
  cat > "$TEST_ENV_DIR/priv_del_van_sym.conf" <<'EOF'
safe|Priv Del Van Sym|$HOME/.cache/priv_del_van_sym|Privileged vanished behind symlink|0||
EOF
  pv_sym_marker="$TEST_ENV_DIR/del_van_sym_swapped"
  pv_sym_log="$TEST_ENV_DIR/del_van_sym.sudo"
  pv_sym_report="${XDG_STATE_HOME:-$MOCK_HOME/.local/state}/linux-cleaner/last-report.txt"
  : > "$pv_sym_log"
  cat > "$TEST_ENV_DIR/hook_van_sym.sh" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "du" ]]; then
  chmod 755 "$pv_sym_src" 2>/dev/null || true
fi
if [[ ! -f "$pv_sym_marker" && -f "$pv_sym_report" ]]; then
  : > "$pv_sym_marker"
  mv "$MOCK_HOME/.cache" "$pv_sym_saved"
  ln -s "$pv_sym_canary" "$MOCK_HOME/.cache"
fi
EOF
  chmod +x "$TEST_ENV_DIR/hook_van_sym.sh"
  pv_sym_ok=true
  MOCK_SUDO_LOG="$pv_sym_log" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_van_sym.sh" \
    run_test_case "Privileged Delete Vanished Behind Symlink Ancestor" 1 "priv_del_van_sym.log" \
      --config "$TEST_ENV_DIR/priv_del_van_sym.conf" --clean --force || pv_sym_ok=false
  chmod 755 "$pv_sym_saved/priv_del_van_sym" "$pv_sym_src" 2>/dev/null || true
  if [[ "$pv_sym_ok" != true ]] \
     || [[ ! -f "$pv_sym_marker" ]] \
     || ! grep -qF "path changed since analysis" "$TEST_ENV_DIR/priv_del_van_sym.log" \
     || grep -qE '^rm ' "$pv_sym_log" \
     || grep -qF "$pv_sym_canary" "$pv_sym_log"; then
    echo -e "${RED}FAIL: privileged delete treated an absent target behind a symlinked ancestor as a no-op instead of refusing.${NC}"
    cat "$TEST_ENV_DIR/priv_del_van_sym.log" "$pv_sym_log" 2>/dev/null || true
    exit 1
  fi
  echo -e "${GREEN}PASS: privileged delete treats a vanished target with clean ancestors as a no-op and still refuses symlinked ancestors.${NC}"
fi

echo -e "\n${BOLD}Test Case: Config Include Directive Overlay And Guards${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$TEST_ENV_DIR" "$MOCK_HOME" <<'INCLUDE_PY'; then
import json, os, pathlib, shutil, subprocess, sys, tempfile

cleaner, test_dir, mock_home = sys.argv[1:]
root = pathlib.Path(test_dir) / "include_directive"
home = pathlib.Path(mock_home) / "inc_home"
shutil.rmtree(root, ignore_errors=True)
shutil.rmtree(home, ignore_errors=True)
home.mkdir(parents=True)
root.mkdir(parents=True)

for sub in (".cache/base_a", ".cache/pin_b", ".cache/ext_c", ".cache/shared_inc",
            "ws/proj1/logs", "ws/proj2/sub/cache", "ws_inc/a"):
    (home / sub).mkdir(parents=True, exist_ok=True)
(home / ".cache/base_a/a.txt").write_text("base\n")
(home / ".cache/pin_b/b.txt").write_text("pin\n")
(home / ".cache/ext_c/c.txt").write_text("ext\n")
(home / ".cache/shared_inc/s.txt").write_text("shared\n")
(home / "ws/proj1/logs/l.txt").write_text("log\n")
(home / "ws/proj2/sub/cache/k.txt").write_text("k\n")

shared_conf = root / "shared.conf"
shared_conf.write_text("safe|Shared Inc|$HOME/.cache/shared_inc|shared|0||\n")

base_conf = root / "sub dir\twith space" / "-leading-dash base.conf"
base_conf.parent.mkdir(parents=True)
base_conf.write_text(f"""include|{shared_conf}
safe|Base A|$HOME/.cache/base_a|base|0||
safe|Pinned B|$HOME/.cache/pin_b|pin|0||
safe|Base Globstar|$HOME/ws/**/logs|glob base|0||
""")

# Also test diamond include (shared.conf included via both base.conf and top.conf)
# plus shared ** prefix spanning included + top files.
top_conf = root / "-top.conf"
top_conf.write_text(f"""include|{base_conf}
include|{shared_conf}
protect|$HOME/.cache/pin_b
safe|Extra C|$HOME/.cache/ext_c|extra|0||
safe|Top Globstar|$HOME/ws/**/cache|glob top|0||
""")

env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
env.update(HOME=str(home), NO_COLOR="1", PATH="/usr/bin:/bin")

chk = subprocess.run(["bash", cleaner, "--config", str(top_conf), "--check-config"], env=env, capture_output=True, text=True)
assert chk.returncode == 0 and f"OK: 7 targets in {top_conf}" in chk.stdout, (chk.returncode, chk.stdout, chk.stderr)

doc = subprocess.run(["bash", cleaner, "--config", str(top_conf), "--doctor"], env=env, capture_output=True, text=True)
assert "OK: config:" in doc.stdout, (doc.returncode, doc.stdout, doc.stderr)

lt = json.loads(subprocess.run(["bash", cleaner, "--config", str(top_conf), "--list-targets", "--json"], env=env, capture_output=True, text=True, check=True).stdout)
lt_names = [t["name"] for t in lt["targets"]]
assert "Base A" in lt_names and "Extra C" in lt_names and "Base Globstar" in lt_names and "Top Globstar" in lt_names, lt_names

dry = json.loads(subprocess.run(["bash", cleaner, "--config", str(top_conf), "--dry-run", "--json"], env=env, capture_output=True, text=True, check=True).stdout)
statuses = {t["name"]: t["status"] for t in dry["targets"]}
assert statuses["Pinned B"] == "protected", statuses
assert statuses["Base A"] == "found" and statuses["Extra C"] == "found", statuses
assert statuses["Base Globstar"] == "found" and statuses["Top Globstar"] == "found", statuses

cln = subprocess.run(["bash", cleaner, "--config", str(top_conf), "--clean", "--force"], env=env, capture_output=True, text=True, check=True)
assert (home / ".cache/pin_b/b.txt").exists(), cln.stdout
assert not (home / ".cache/base_a").exists() and not (home / ".cache/ext_c").exists()
assert not (home / "ws/proj1/logs").exists() and not (home / "ws/proj2/sub/cache").exists()

# Error attribution must name exact included file and line number.
bad_inc = root / "bad_inc.conf"
bad_inc.write_text("# comment\n# ok\nbad|line|only\n")
wrap_bad = root / "wrap_bad.conf"
wrap_bad.write_text(f"include|{bad_inc}\n")
rb = subprocess.run(["bash", cleaner, "--config", str(wrap_bad), "--check-config"], env=env, capture_output=True, text=True)
assert rb.returncode == 1 and f"{bad_inc}:3: expected 5-8 fields" in rb.stderr, (rb.returncode, rb.stderr)

# Fail-closed validation cases.
dir_inc = root / "dir_inc"
dir_inc.mkdir()
unreadable = root / "unreadable.conf"
unreadable.write_text("safe|U|$HOME/.cache/u|u|0||\n")
unreadable.chmod(0o000)

cyc_a = root / "cyc_a.conf"
cyc_b = root / "cyc_b.conf"
cyc_a.write_text(f"include|{cyc_b}\n")
cyc_b.write_text(f"include|{cyc_a}\n")
sym_cyc = root / "sym_cyc.conf"
sym_cyc.symlink_to(cyc_a)
cyc_b.write_text(f"include|{sym_cyc}\n")

self_cyc = root / "self_cyc.conf"
self_cyc.write_text(f"include|{self_cyc}\n")

depth_files = [root / f"d{i}.conf" for i in range(10)]
for i in range(9):
    depth_files[i].write_text(f"include|{depth_files[i + 1]}\n")
depth_files[9].write_text("safe|Leaf|$HOME/.cache/leaf|leaf|0||\n")

bad_cases = [
    ("extra_field", f"include|{shared_conf}|extra\n", "include line requires 2 fields"),
    ("empty", "include|\n", "include PATH is empty"),
    ("relative", "include|relative.conf\n", "must be absolute"),
    ("glob", f"include|{root}/*.conf\n", "cannot contain glob characters"),
    ("missing", f"include|{root}/missing.conf\n", "does not exist or is not a regular file"),
    ("directory", f"include|{dir_inc}\n", "does not exist or is not a regular file"),
    ("self_cycle", f"include|{self_cyc}\n", "circular include"),
    ("sym_cycle", None, "circular include"),
    ("depth_exceeded", None, "include depth exceeds limit"),
]
try:
    for label, text, err_sub in bad_cases:
        if label == "sym_cycle":
            cfg_p = cyc_a
        elif label == "depth_exceeded":
            cfg_p = depth_files[0]
        else:
            cfg_p = root / f"bad_{label}.conf"
            cfg_p.write_text(text)
        res = subprocess.run(["bash", cleaner, "--config", str(cfg_p), "--check-config"], env=env, capture_output=True, text=True)
        assert res.returncode == 1 and err_sub in res.stderr, (label, res.returncode, res.stderr)

    # Check unreadable only when non-root (root ignores 0000 mode bits)
    if os.geteuid() != 0:
        unr_wrap = root / "bad_unr.conf"
        unr_wrap.write_text(f"include|{unreadable}\n")
        ru = subprocess.run(["bash", cleaner, "--config", str(unr_wrap), "--check-config"], env=env, capture_output=True, text=True)
        assert ru.returncode == 1 and "is not readable" in ru.stderr, (ru.returncode, ru.stderr)

    # Depth 8 (0..8 = 9 files) succeeds cleanly.
    ok_d8 = root / "d8_ok.conf"
    ok_d8.write_text(f"include|{depth_files[2]}\n")
    # depth_files[2] -> 3 -> 4 -> 5 -> 6 -> 7 -> 8 -> 9 is depth 8 from ok_d8
    rd8 = subprocess.run(["bash", cleaner, "--config", str(ok_d8), "--check-config"], env=env, capture_output=True, text=True)
    assert rd8.returncode == 0 and f"OK: 1 targets in {ok_d8}" in rd8.stdout, (rd8.returncode, rd8.stdout, rd8.stderr)
finally:
    unreadable.chmod(0o644)
INCLUDE_PY
  echo -e "${RED}FAIL: Config include|PATH directive tests failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: Config include|PATH overlays shipped/base configs, preserves file:line attribution, and fails closed on invalid or cyclic includes.${NC}"

echo -e "\n${BOLD}Test Case: Exact Target Selection And Mode Exclusion Parity${NC}"
if ! python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'EXACT_TARGET_PY'; then
import json, os, shutil, subprocess, tempfile
from pathlib import Path
import sys

cleaner, test_env = sys.argv[1], sys.argv[2]
tmp = Path(tempfile.mkdtemp(dir=test_env, prefix="exact_target_"))
try:
    home = tmp / "home"
    for rel in [".npm/_cacache", ".local/share/pnpm", ".cache/lit", ".cache/globlit", ".cache/dashn"]:
        d = home / rel
        d.mkdir(parents=True, exist_ok=True)
        (d / "item.bin").write_text("payload")
    cfg = tmp / "targets.conf"
    cfg.write_text(
        "safe|NPM Cache|$HOME/.npm/_cacache|npm|0||\n"
        "safe|PNPM Store|$HOME/.local/share/pnpm|pnpm|0||\n"
        "safe|Literal, Name|$HOME/.cache/lit|lit|0||\n"
        "safe|*glob? [x]|$HOME/.cache/globlit|glob|0||\n"
        "safe|-n|$HOME/.cache/dashn|dashn|0||\n"
    )
    base_env = {k: v for k, v in os.environ.items() if not k.startswith("LINUX_CLEANER_")}
    base_env.update({"HOME": str(home), "NO_COLOR": "1", "XDG_CONFIG_HOME": str(tmp / "xdg_cfg"), "XDG_STATE_HOME": str(tmp / "xdg_state"), "XDG_CACHE_HOME": str(tmp / "xdg_cache")})

    def run_cli(args, extra_env=None, check=False):
        env = dict(base_env)
        if extra_env:
            env.update(extra_env)
        return subprocess.run(["bash", cleaner, "--config", str(cfg), *args], env=env, capture_output=True, text=True, check=check)

    # Disambiguation: --only-target-exact "NPM Cache" must not hit PNPM Store.
    r_only_json = json.loads(run_cli(["--only-target-exact", "NPM Cache", "--list-targets", "--json"], check=True).stdout)
    assert [t["name"] for t in r_only_json["targets"]] == ["NPM Cache"], r_only_json
    r_only_hum = run_cli(["--only-target-exact", "NPM Cache", "--list-targets"], check=True)
    assert "NPM Cache" in r_only_hum.stdout and "PNPM Store" not in r_only_hum.stdout, r_only_hum.stdout

    # Substring fragments and missing names fail closed.
    r_sub = run_cli(["--only-target-exact", "NPM", "--list-targets"])
    assert r_sub.returncode == 1 and "--only-target-exact NPM" in r_sub.stderr, (r_sub.returncode, r_sub.stderr)

    # Literal commas, glob metacharacters, and '-n' are matched without splitting or globbing.
    for exact_name in ["Literal, Name", "*glob? [x]", "-n"]:
        j = json.loads(run_cli(["--only-target-exact", exact_name, "--dry-run", "--json"], check=True).stdout)
        assert [t["name"] for t in j["targets"]] == [exact_name], (exact_name, j)
    r_split = run_cli(["--only-target-exact", "Literal", "--dry-run"])
    assert r_split.returncode == 1, r_split

    # --exclude-target-exact skips only the literal exact NAME.
    r_ex = json.loads(run_cli(["--exclude-target-exact", "PNPM Store", "--list-targets", "--json"], check=True).stdout)
    assert [t["name"] for t in r_ex["targets"]] == ["NPM Cache", "Literal, Name", "*glob? [x]", "-n"], r_ex
    r_ex_sub = json.loads(run_cli(["--exclude-target-exact", "NPM", "--list-targets", "--json"], check=True).stdout)
    assert len(r_ex_sub["targets"]) == 5, r_ex_sub

    # Last exact flag wins; composition with substring partner works; empty intersection fails.
    r_last = json.loads(run_cli(["--only-target-exact", "PNPM Store", "--only-target-exact", "NPM Cache", "--list-targets", "--json"], check=True).stdout)
    assert [t["name"] for t in r_last["targets"]] == ["NPM Cache"], r_last
    r_empty = run_cli(["--only-target-exact", "NPM Cache", "--exclude-target-exact", "NPM Cache", "--list-targets"])
    assert r_empty.returncode == 1 and "--exclude-target-exact NPM Cache left no config targets" in r_empty.stderr, (r_empty.returncode, r_empty.stderr)

    # Value guards & pair mutexes (CLI + env).
    for bad_args in [
        ["--only-target-exact", ""],
        ["--exclude-target-exact", ""],
        ["--force", "--only-target-exact", "--dry-run"],
        ["--force", "--only-target-exact", "-d"],
        ["--force", "--exclude-target-exact", "--dry-run"],
        ["--force", "--exclude-target-exact", "-d"],
        ["--only-target", "NPM", "--only-target-exact", "NPM Cache"],
        ["--only-target-exact", "NPM Cache", "--only-target", "NPM"],
        ["--exclude-target", "NPM", "--exclude-target-exact", "PNPM Store"],
        ["--exclude-target-exact", "PNPM Store", "--exclude-target", "NPM"],
    ]:
        rb = run_cli(bad_args)
        assert rb.returncode == 1, (bad_args, rb.returncode, rb.stderr)

    # Env mirrors and CLI overrides (even over comma-invalid inherited substring var).
    r_env = json.loads(run_cli(["--list-targets", "--json"], extra_env={
        "LINUX_CLEANER_ONLY_TARGET_EXACT": "Literal, Name",
    }, check=True).stdout)
    assert [t["name"] for t in r_env["targets"]] == ["Literal, Name"], r_env
    r_ovr1 = json.loads(run_cli(["--only-target-exact", "NPM Cache", "--list-targets", "--json"], extra_env={
        "LINUX_CLEANER_ONLY_TARGET": "PNPM,,bad",
    }, check=True).stdout)
    assert [t["name"] for t in r_ovr1["targets"]] == ["NPM Cache"], r_ovr1
    r_ovr2 = json.loads(run_cli(["--only-target", "PNPM", "--list-targets", "--json"], extra_env={
        "LINUX_CLEANER_ONLY_TARGET_EXACT": "NPM Cache",
    }, check=True).stdout)
    assert [t["name"] for t in r_ovr2["targets"]] == ["PNPM Store"], r_ovr2
    r_ovr3 = json.loads(run_cli(["--exclude-target-exact", "PNPM Store", "--list-targets", "--json"], extra_env={
        "LINUX_CLEANER_EXCLUDE_TARGET": "NPM,,bad",
    }, check=True).stdout)
    assert [t["name"] for t in r_ovr3["targets"]] == ["NPM Cache", "Literal, Name", "*glob? [x]", "-n"], r_ovr3
    r_ovr4 = json.loads(run_cli(["--exclude-target", "Cache, Store, Name", "--list-targets", "--json"], extra_env={
        "LINUX_CLEANER_EXCLUDE_TARGET_EXACT": "-n",
    }, check=True).stdout)
    assert [t["name"] for t in r_ovr4["targets"]] == ["*glob? [x]", "-n"], r_ovr4

    # Inheriting both substring + exact in env without CLI override fails closed.
    r_both_env1 = run_cli(["--list-targets"], extra_env={
        "LINUX_CLEANER_ONLY_TARGET": "NPM",
        "LINUX_CLEANER_ONLY_TARGET_EXACT": "NPM Cache",
    })
    assert r_both_env1.returncode == 1 and "cannot be combined" in r_both_env1.stderr, r_both_env1
    r_both_env2 = run_cli(["--list-targets"], extra_env={
        "LINUX_CLEANER_EXCLUDE_TARGET": "NPM",
        "LINUX_CLEANER_EXCLUDE_TARGET_EXACT": "PNPM Store",
    })
    assert r_both_env2.returncode == 1 and "cannot be combined" in r_both_env2.stderr, r_both_env2

    # Wildcard rows filtered out by exact selectors do not expand/fail on skipped wildcards.
    glob_ok = home / "wg_keep" / "a" / "b"
    glob_skip = home / "wg_skip" / "sub"
    glob_ok.mkdir(parents=True, exist_ok=True)
    glob_skip.mkdir(parents=True, exist_ok=True)
    (glob_ok / "f.tmp").write_text("keep")
    (glob_skip / "s.tmp").write_text("skip")
    wcfg = tmp / "w.conf"
    wcfg.write_text(
        "safe|Keep Glob|$HOME/wg_keep/**/b|keep|0||\n"
        "safe|Skip Glob|$HOME/wg_skip/**/sub|skip|0||\n"
    )
    rw = json.loads(subprocess.run(
        ["bash", cleaner, "--config", str(wcfg), "--only-target-exact", "Keep Glob", "--list-targets", "--json"],
        env=base_env, capture_output=True, text=True, check=True,
    ).stdout)
    assert [t["name"] for t in rw["targets"]] == ["Keep Glob"] and rw["targets"][0]["path"].endswith("/b"), rw

    # Dry-run Next: replay quotes exact target names cleanly.
    r_next = run_cli(["--only-target-exact", "NPM Cache", "--dry-run"], check=True)
    assert "Next: run 'cleaner --clean' to apply this plan" in r_next.stdout and "--only-target-exact NPM\\ Cache" in r_next.stdout, r_next.stdout
    r_next_ex = run_cli(["--dry-run"], extra_env={"LINUX_CLEANER_EXCLUDE_TARGET_EXACT": "PNPM Store"}, check=True)
    assert "Next: run 'cleaner --clean' to apply this plan" in r_next_ex.stdout and "--exclude-target-exact PNPM\\ Store" in r_next_ex.stdout, r_next_ex.stdout

    # Real cleanup with --only-target-exact deletes only NPM Cache and leaves PNPM Store untouched.
    run_cli(["--only-target-exact", "NPM Cache", "--clean", "--force"], check=True)
    assert not (home / ".npm/_cacache/item.bin").exists()
    assert (home / ".local/share/pnpm/item.bin").exists()
finally:
    shutil.rmtree(tmp, ignore_errors=True)
EXACT_TARGET_PY
  echo -e "${RED}FAIL: Exact target selection tests failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: Exact target selection disambiguates names, preserves commas/globs, honors env/CLI overrides, and replays Next: safely.${NC}"

echo -e "\n${BOLD}Test Case: Exclude-From Pattern File And Parity${NC}"
if ! python3 - "$CLEANER_SH" <<'EXCLUDE_FROM_PY'; then
import json, os, pathlib, shutil, stat, subprocess, tempfile

cleaner = os.sys.argv[1]
tmp = pathlib.Path(tempfile.mkdtemp(prefix="cleaner-excl-from-"))
try:
    home = tmp / "home"
    cache = home / ".cache/ex"
    cxx = home / "projects/build"
    (cache / "sub,v1").mkdir(parents=True)
    (cache / "slash,dir/deep").mkdir(parents=True)
    cxx.mkdir(parents=True)

    # Fixture files for permanent, trash, and composition tests.
    (cache / "keep,comma.txt").write_bytes(b"1234567")
    (cache / "sub,v1/inside.bin").write_bytes(b"12345678901")
    (cache / "slash,dir/deep/keep.dat").write_bytes(b"1234567890123")
    (cache / "row.keep").write_bytes(b"12345")
    (cache / "cli.tmp").write_bytes(b"123456")
    (cache / "drop.bin").write_bytes(b"drop!")
    # Recent excluded file in filter:cxx_build must NOT block idle-dir cleanup.
    (cxx / "CMakeCache.txt").write_text("cmake\n", encoding="utf-8")
    (cxx / "recent,ignored.o").write_bytes(b"obj")
    (cxx / "old.o").write_bytes(b"123456789")
    old_ts = 1700000000
    os.utime(cxx / "CMakeCache.txt", (old_ts, old_ts))
    os.utime(cxx / "old.o", (old_ts, old_ts))
    os.utime(cxx, (old_ts, old_ts))

    pat_dir = tmp / "space dir"
    pat_dir.mkdir()
    pat_file = pat_dir / "global.exclude"
    pat_file.write_text(
        "# Global exclusion rules\n"
        "   # indented comment\n"
        "\n"
        "  keep,comma.txt  \n"
        "\tsub,v1/nested.missing\n"
        "  sub,v1/inside.bin\t\n"
        "slash,dir///\n"
        "recent,ignored.o\n"
        "*/\n",
        encoding="utf-8",
    )
    comments_only = pat_dir / "comments_only.exclude"
    comments_only.write_text("# only comments\n\n   \t \n", encoding="utf-8")

    cfg = tmp / "cleaner.conf"
    cfg.write_text(
        "safe|Ex Tree|$HOME/.cache/ex|exclusion composition|0||exclude:row.keep\n"
        "safe|Cxx Build|$HOME/projects/build|cxx build tree|7||filter:cxx_build\n",
        encoding="utf-8",
    )

    base_env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
    base_env.update(HOME=str(home), XDG_CONFIG_HOME=str(tmp / "xdg_cfg"), XDG_STATE_HOME=str(tmp / "xdg_state"), NO_COLOR="1")

    def run_cli(args, extra_env=None, check=False):
        env = base_env | (extra_env or {})
        return subprocess.run(["bash", cleaner, "--config", str(cfg)] + args, env=env, capture_output=True, text=True, check=check)

    # Dry-run JSON & show-matches honor --exclude-from + --exclude + row exclude: and filter:cxx_build.
    r_json = json.loads(run_cli(["--exclude-from", str(pat_file), "--exclude", "*.tmp", "--dry-run", "--json"], check=True).stdout)
    by_name = {t["name"]: t for t in r_json["targets"]}
    assert by_name["Ex Tree"]["bytes"] == 5 and by_name["Ex Tree"]["status"] == "found", by_name
    assert by_name["Cxx Build"]["bytes"] > 0 and by_name["Cxx Build"]["status"] == "found", by_name

    r_show = run_cli(["--exclude-from", str(pat_file), "--exclude", "*.tmp", "--dry-run", "--show-matches"], check=True)
    assert "drop.bin" in r_show.stdout and "keep,comma.txt" not in r_show.stdout and "row.keep" not in r_show.stdout and "cli.tmp" not in r_show.stdout and "keep.dat" not in r_show.stdout, r_show.stdout
    assert "Next: run 'cleaner --clean' to apply this plan" in r_show.stdout and "--exclude-from" in r_show.stdout and "global.exclude" in r_show.stdout, r_show.stdout

    # Comments-only pattern file excludes nothing and replays in Next:.
    r_empty_pat = run_cli(["--exclude-from", str(comments_only), "--dry-run", "--json"], check=True)
    by_empty = {t["name"]: t for t in json.loads(r_empty_pat.stdout)["targets"]}
    assert by_empty["Ex Tree"]["bytes"] >= 7 + 11 + 13 + 6 + 5, by_empty

    # Env mirror + Next: replay + last-CLI overrides bad env.
    r_env_dry = run_cli(["--dry-run"], extra_env={"LINUX_CLEANER_EXCLUDE_FROM": str(pat_file)}, check=True)
    assert "--exclude-from" in r_env_dry.stdout, r_env_dry.stdout
    pat_other = tmp / "other.exclude"
    pat_other.write_text("drop.bin\n", encoding="utf-8")
    r_last = json.loads(run_cli(
        ["--exclude-from", str(pat_other), "--exclude-from", str(pat_file), "--exclude", "*.tmp", "--dry-run", "--json"],
        extra_env={"LINUX_CLEANER_EXCLUDE_FROM": str(tmp / "nonexistent.excl")},
        check=True,
    ).stdout)
    assert next(t for t in r_last["targets"] if t["name"] == "Ex Tree")["bytes"] == 5, r_last

    # Non-cleanup modes ignore invalid LINUX_CLEANER_EXCLUDE_FROM, while CLI flag is refused.
    bad_env = {"LINUX_CLEANER_EXCLUDE_FROM": str(tmp / "nonexistent.excl")}
    for mode_args in [["--list-targets"], ["--check-config"], ["--list-sessions"]]:
        r_ok = run_cli(mode_args, extra_env=bad_env)
        assert r_ok.returncode == 0, (mode_args, r_ok.returncode, r_ok.stderr)
    for bad_mode in ["--list-targets", "--check-config", "--report", "--list-sessions", "--init-config", "--init-env", "--doctor"]:
        r_mx = run_cli(["--exclude-from", str(pat_file), bad_mode])
        assert r_mx.returncode == 1, (bad_mode, r_mx.returncode, r_mx.stderr)

    # Pre-lock invalid pattern file errors leave existing metrics file untouched.
    metrics = tmp / "metrics.prom"
    metrics.write_text("sentinel\n", encoding="utf-8")
    fifo = tmp / "pipe.exclude"
    os.mkfifo(fifo)
    cr_pat = tmp / "cr.exclude"
    cr_pat.write_bytes(b"keep.txt\r\n")
    cr_comment = tmp / "cr_comment.exclude"
    cr_comment.write_bytes(b"# cr\r\nkeep.txt\n")
    bad_inputs = [
        tmp / "missing.exclude",
        pat_dir,
        fifo,
        cr_pat,
        cr_comment,
    ]
    for bi in bad_inputs:
        r_fail = run_cli(["--exclude-from", str(bi), "--clean", "--force"], extra_env={"LINUX_CLEANER_METRICS_FILE": str(metrics)})
        assert r_fail.returncode == 1, (bi, r_fail.returncode, r_fail.stderr)
        assert metrics.read_text(encoding="utf-8") == "sentinel\n"
    if os.geteuid() != 0:
        unreadable = tmp / "unreadable.exclude"
        unreadable.write_text("x\n", encoding="utf-8")
        unreadable.chmod(0o000)
        try:
            r_unr = run_cli(["--exclude-from", str(unreadable), "--dry-run"], extra_env={"LINUX_CLEANER_METRICS_FILE": str(metrics)})
            assert r_unr.returncode == 1 and metrics.read_text(encoding="utf-8") == "sentinel\n", r_unr
        finally:
            unreadable.chmod(0o600)
    for cli_bad in [["--exclude-from", ""], ["--exclude-from"], ["--exclude-from", "--clean"], ["--exclude-from", "-d"], ["--exclude-from", "bad\nline"]]:
        r_cb = run_cli(cli_bad)
        assert r_cb.returncode == 1, (cli_bad, r_cb.returncode, r_cb.stderr)

    # Quarantine sweep (--trash --clean --force) moves drop.bin and preserves excluded patterns, then restores drop.bin.
    run_cli(["--exclude-from", str(pat_file), "--exclude", "*.tmp", "--trash", "--clean", "--force"], check=True)
    assert not (cache / "drop.bin").exists()
    assert (cache / "keep,comma.txt").exists()
    assert (cache / "sub,v1/inside.bin").exists()
    assert (cache / "slash,dir/deep/keep.dat").exists()
    assert (cache / "row.keep").exists()
    assert (cache / "cli.tmp").exists()
    assert not (cxx / "old.o").exists() and (cxx / "recent,ignored.o").exists()

    run_cli(["--restore", "latest", "--force"], check=True)
    assert (cache / "drop.bin").exists()

    # Permanent sweep (--clean --force) deletes drop.bin cleanly while preserving all excluded entries.
    run_cli(["--exclude-from", str(pat_file), "--exclude", "*.tmp", "--clean", "--force"], check=True)
    assert not (cache / "drop.bin").exists()
    assert (cache / "keep,comma.txt").exists()
    assert (cache / "sub,v1/inside.bin").exists()
    assert (cache / "slash,dir/deep/keep.dat").exists()
    assert (cache / "row.keep").exists()
    assert (cache / "cli.tmp").exists()
finally:
    shutil.rmtree(tmp, ignore_errors=True)
EXCLUDE_FROM_PY
  echo -e "${RED}FAIL: --exclude-from tests failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --exclude-from pattern files preserve commas/comments/trailing slashes across dry-run, trash, permanent cleanup, and parity checks.${NC}"

echo -e "\n${BOLD}Test Case: Skip Actions Target Selection And Parity${NC}"
if ! python3 - "$CLEANER_SH" <<'SKIP_ACTIONS_PY'; then
import json, os, pathlib, shutil, subprocess, tempfile

cleaner = os.sys.argv[1]
tmp = pathlib.Path(tempfile.mkdtemp(prefix="cleaner-skip-act-"))
try:
    home = tmp / "home"
    ord_dir = home / ".cache/ord"
    med_dir = home / ".cache/med"
    cxx_dir = home / "projects/build"
    uv_dir = home / ".cache/uv"
    ord_dir.mkdir(parents=True)
    med_dir.mkdir(parents=True)
    cxx_dir.mkdir(parents=True)
    uv_dir.mkdir(parents=True)

    (ord_dir / "item.bin").write_bytes(b"12345")
    (med_dir / "med.bin").write_bytes(b"123456")
    (uv_dir / "uv.bin").write_bytes(b"1234567")
    (cxx_dir / "CMakeCache.txt").write_text("cmake\n", encoding="utf-8")
    (cxx_dir / "old.o").write_bytes(b"12345678")
    old_ts = 1700000000
    os.utime(cxx_dir / "CMakeCache.txt", (old_ts, old_ts))
    os.utime(cxx_dir / "old.o", (old_ts, old_ts))
    os.utime(cxx_dir, (old_ts, old_ts))

    bindir = tmp / "bin"
    bindir.mkdir()
    called = tmp / "action_called"
    for cmd in ("uv", "paccache", "nix-store", "sudo"):
        stub = bindir / cmd
        stub.write_text(f"#!/bin/sh\necho {cmd} >> {str(called)!r}\nexit 0\n", encoding="utf-8")
        stub.chmod(0o755)

    mixed_cfg = tmp / "mixed.conf"
    mixed_cfg.write_text(
        "safe|Ord|$HOME/.cache/ord|ordinary safe|0||\n"
        "safe|Cxx|$HOME/projects/build|cxx build|7||filter:cxx_build\n"
        "medium|Med Ord|$HOME/.cache/med|ordinary medium|0||\n"
        "safe|UV Action|$HOME/.cache/uv|uv prune|0||action:uv_cache_prune\n"
        "medium|Pacman Action|/var/cache/pacman/pkg|pacman prune|0||action:paccache_keep1\n"
        "danger|Nix Action|$HOME/.local/share/nix|nix gc|0||action:nix_store_gc\n",
        encoding="utf-8",
    )
    actions_only_cfg = tmp / "actions.conf"
    actions_only_cfg.write_text("safe|UV Action|$HOME/.cache/uv|uv prune|0||action:uv_cache_prune\n", encoding="utf-8")

    base_env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
    base_env.update(
        HOME=str(home),
        XDG_CONFIG_HOME=str(tmp / "xdg_cfg"),
        XDG_STATE_HOME=str(tmp / "xdg_state"),
        NO_COLOR="1",
        PATH=str(bindir) + ":" + base_env.get("PATH", ""),
    )

    def run_cli(args, cfg=mixed_cfg, extra_env=None, check=False):
        env = base_env | (extra_env or {})
        return subprocess.run(["bash", cleaner, "--config", str(cfg)] + args, env=env, capture_output=True, text=True, check=check)

    # 1. --list-targets (human + JSON) excludes action:* rows and keeps ordinary + filter:cxx_build rows.
    lt_human = run_cli(["--skip-actions", "--list-targets"], check=True)
    assert "Ord" in lt_human.stdout and "Cxx" in lt_human.stdout and "UV Action" not in lt_human.stdout, lt_human.stdout
    lt_json = json.loads(run_cli(["--skip-actions", "--list-targets", "--json"], check=True).stdout)
    assert [t["name"] for t in lt_json["targets"]] == ["Ord", "Cxx", "Med Ord"], lt_json

    # 2. --dry-run --json excludes action:* before hidden_by_risk, sizing, and probes.
    dry_json = json.loads(run_cli(["--skip-actions", "--dry-run", "--json"], check=True).stdout)
    assert [t["name"] for t in dry_json["targets"]] == ["Ord", "Cxx"], dry_json
    assert dry_json["hidden_by_risk"] == {"medium": 1, "danger": 0, "names": ["Med Ord"]}, dry_json["hidden_by_risk"]
    assert not called.exists(), called.read_text()

    # 3. Dry-run Next: replays --skip-actions for both CLI and env mirror.
    dry_text = run_cli(["--skip-actions", "--dry-run"], check=True)
    assert "Next: run 'cleaner --clean' to apply this plan" in dry_text.stdout and "--skip-actions" in dry_text.stdout, dry_text.stdout
    dry_env_text = run_cli(["--dry-run"], extra_env={"LINUX_CLEANER_SKIP_ACTIONS": "yes"}, check=True)
    assert "Next: run 'cleaner --clean' to apply this plan" in dry_env_text.stdout and "--skip-actions" in dry_env_text.stdout, dry_env_text.stdout

    # 4. Truthy vs non-truthy env values, and non-cleanup mode ignores env mirror.
    for val in ("1", "true", "TRUE", "yes", "YES"):
        r_t = json.loads(run_cli(["--list-targets", "--json"], extra_env={"LINUX_CLEANER_SKIP_ACTIONS": val}, check=True).stdout)
        assert [t["name"] for t in r_t["targets"]] == ["Ord", "Cxx", "Med Ord"], (val, r_t)
    for val in ("0", "false", "no"):
        r_f = json.loads(run_cli(["--list-targets", "--json"], extra_env={"LINUX_CLEANER_SKIP_ACTIONS": val}, check=True).stdout)
        assert any(t["name"] == "UV Action" for t in r_f["targets"]), (val, r_f)
    for m_args in [["--check-config"], ["--list-sessions"]]:
        r_ok = run_cli(m_args, extra_env={"LINUX_CLEANER_SKIP_ACTIONS": "1"})
        assert r_ok.returncode == 0, (m_args, r_ok.returncode, r_ok.stderr)

    # 5. All-actions config or filter intersection leaving zero targets fails with clear error.
    for z_args in [["--skip-actions", "--list-targets"], ["--skip-actions", "--dry-run"], ["--skip-actions", "--clean", "--force"]]:
        r_zero = run_cli(z_args, cfg=actions_only_cfg)
        assert r_zero.returncode == 1 and "Error: --skip-actions left no config targets to process." in r_zero.stderr, (z_args, r_zero.returncode, r_zero.stderr)
    r_empty_combo = run_cli(["--only-target", "Action", "--skip-actions", "--list-targets"])
    assert r_empty_combo.returncode == 1 and "Error: --skip-actions left no config targets to process." in r_empty_combo.stderr, r_empty_combo

    # 6. CLI mutexes with non-cleanup/non-inventory modes (--init-env accepts the flag and
    #    writes LINUX_CLEANER_SKIP_ACTIONS=1; see the Init Timer Env File And Guards suite).
    for bad_mode in ["--check-config", "--report", "--list-sessions", "--init-config", "--doctor"]:
        r_mx = run_cli(["--skip-actions", bad_mode])
        assert r_mx.returncode == 1, (bad_mode, r_mx.returncode, r_mx.stderr)
        assert "applies only to cleanup runs, --list-targets, or --init-env" in r_mx.stderr, (bad_mode, r_mx.stderr)

    # 7. --trash --clean --force --trash-keep-days 7 --skip-actions cleans ordinary+cxx, preserves uv cache, never runs actions/sudo.
    run_cli(["--skip-actions", "--trash", "--clean", "--force", "--trash-keep-days", "7"], check=True)
    assert not called.exists(), called.read_text()
    assert not (ord_dir / "item.bin").exists()
    assert not (cxx_dir / "old.o").exists()
    assert (med_dir / "med.bin").exists()
    assert (uv_dir / "uv.bin").exists()
finally:
    shutil.rmtree(tmp, ignore_errors=True)
SKIP_ACTIONS_PY
  echo -e "${RED}FAIL: --skip-actions tests failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --skip-actions excludes action:* rows cleanly across list/dry-run/quarantine/retention without calling external binaries.${NC}"

echo -e "\n${BOLD}Test Case: Child Processes Do Not Inherit Mutation Lock FD 9${NC}"
if ! python3 - "$CLEANER_SH" <<'LOCK_FD_PY'
import os, pathlib, signal, subprocess, sys, tempfile, time

cleaner = sys.argv[1]
tmp = pathlib.Path(tempfile.mkdtemp(prefix="cleaner-lock-fd-"))
helper_pids = []
try:
    home = tmp / "home"
    ord_dir = home / ".cache/ord"
    uv_dir = home / ".cache/uv"
    bindir = tmp / "bin"
    ord_dir.mkdir(parents=True)
    uv_dir.mkdir(parents=True)
    bindir.mkdir()
    (ord_dir / "item.bin").write_bytes(b"abc")
    (uv_dir / "uv.bin").write_bytes(b"xyz")

    uv_pid_file = tmp / "uv_helper.pid"
    notify_pid_file = tmp / "notify_helper.pid"
    fd_state_file = tmp / "fd9.state"

    uv_stub = bindir / "uv"
    uv_stub.write_text(
        f"""#!/usr/bin/env bash
if [[ -e /proc/self/fd/9 ]]; then echo OPEN > {str(fd_state_file)!r}; else echo CLOSED > {str(fd_state_file)!r}; fi
# setsid: leave timeout(1)'s process group like a daemonizing helper; without a
# terminal stdin, timeout signals its whole group and would kill a plain child.
setsid sleep 10 </dev/null >/dev/null 2>&1 &
echo $! > {str(uv_pid_file)!r}
wait
""",
        encoding="utf-8",
    )
    uv_stub.chmod(0o755)

    notify_stub = bindir / "notify-send"
    notify_stub.write_text(
        f"""#!/usr/bin/env bash
if [[ -e /proc/self/fd/9 ]]; then echo OPEN >> {str(fd_state_file)!r}; else echo CLOSED >> {str(fd_state_file)!r}; fi
sleep 10 </dev/null >/dev/null 2>&1 &
echo $! > {str(notify_pid_file)!r}
exit 0
""",
        encoding="utf-8",
    )
    notify_stub.chmod(0o755)

    cfg = tmp / "lock_fd.conf"
    cfg.write_text(
        f"safe|Ord|{ord_dir}|ordinary|0||\n"
        f"safe|UV|{uv_dir}|uv prune|0||action:uv_cache_prune\n",
        encoding="utf-8",
    )

    base_env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
    base_env.update(
        HOME=str(home),
        XDG_STATE_HOME=str(tmp / "state"),
        NO_COLOR="1",
        PATH=f"{bindir}:{base_env.get('PATH', '')}",
    )

    # 1. Timed-out action + --notify both spawn longer-lived child helpers; neither may inherit fd 9.
    r1 = subprocess.run(
        ["bash", cleaner, "--config", str(cfg), "--only-target", "UV", "--clean", "--force", "--action-timeout", "1", "--notify"],
        env=base_env,
        capture_output=True,
        text=True,
        timeout=20,
    )
    assert r1.returncode == 1 and "timed out after 1 seconds" in r1.stderr + r1.stdout, (r1.returncode, r1.stdout, r1.stderr)
    assert fd_state_file.read_text(encoding="utf-8").splitlines() == ["CLOSED", "CLOSED"], fd_state_file.read_text()

    for pf in (uv_pid_file, notify_pid_file):
        pid = int(pf.read_text(encoding="utf-8").strip())
        helper_pids.append(pid)
        os.kill(pid, 0)  # helper outlived action timeout and cleaner exit

    # 2. Immediate next mutating run acquires cleaner.lock even while both child helpers are still alive.
    r2 = subprocess.run(
        ["bash", cleaner, "--config", str(cfg), "--only-target", "Ord", "--clean", "--force"],
        env=base_env,
        capture_output=True,
        text=True,
        timeout=20,
    )
    assert r2.returncode == 0 and "cleaned=1" in r2.stdout, (r2.returncode, r2.stdout, r2.stderr)
    assert not (ord_dir / "item.bin").exists()
finally:
    for pid in helper_pids:
        try:
            os.kill(pid, signal.SIGTERM)
        except OSError:
            pass
    import shutil
    shutil.rmtree(tmp, ignore_errors=True)
LOCK_FD_PY
then
  echo -e "${RED}FAIL: spawned child helpers inherited cleaner.lock fd 9.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: timed-out actions and notify-send helpers do not inherit cleaner.lock fd 9.${NC}"

echo -e "\n${BOLD}Test Case: Excluded Age-Zero Directory Targets Report Clean Without Eligible Files${NC}"
if ! python3 - "$CLEANER_SH" <<'EXCL_AGE0_PY'
import json, os, pathlib, shutil, subprocess, sys, tempfile

cleaner = sys.argv[1]
tmp = pathlib.Path(tempfile.mkdtemp(prefix="cleaner-excl-age0-"))
try:
    home = tmp / "home"
    target = home / ".cache/foo"
    empty_sub = target / "only_dir"
    empty_sub.mkdir(parents=True)
    log_file = target / "keep.log"
    log_file.write_text("keep\n", encoding="utf-8")

    excl_file = tmp / "excl.patterns"
    excl_file.write_text("*.log\n", encoding="utf-8")

    row_cfg = tmp / "row.conf"
    row_cfg.write_text(f"safe|Foo|{target}|desc|0||exclude:*.log\n", encoding="utf-8")
    plain_cfg = tmp / "plain.conf"
    plain_cfg.write_text(f"safe|Foo|{target}|desc|0||\n", encoding="utf-8")

    base_env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
    base_env.update(HOME=str(home), XDG_STATE_HOME=str(tmp / "state"), NO_COLOR="1")

    def run_cli(cfg, args):
        return subprocess.run(["bash", cleaner, "--config", str(cfg)] + args, env=base_env, capture_output=True, text=True, timeout=20)

    # 1. All-excluded MIN_AGE_DAYS=0 directory across row exclude:, --exclude, and --exclude-from
    for cfg, extra in (
        (row_cfg, []),
        (plain_cfg, ["--exclude", "*.log"]),
        (plain_cfg, ["--exclude-from", str(excl_file)]),
    ):
        rj = run_cli(cfg, ["--dry-run", "--json", "--exit-code"] + extra)
        assert rj.returncode == 0, (cfg, extra, rj.returncode, rj.stdout, rj.stderr)
        data = json.loads(rj.stdout)
        assert data["would_skip"] == "nothing_to_clean", data
        assert data["targets"][0]["status"] == "clean", data

        rt = run_cli(cfg, ["--trash", "--clean", "--force"] + extra)
        assert rt.returncode == 0 and "No files need cleaning. Everything is already clean!" in rt.stdout, (rt.returncode, rt.stdout, rt.stderr)
        rr = run_cli(cfg, ["--report"])
        assert rr.returncode == 0 and "Result: nothing to clean" in rr.stdout, (rr.returncode, rr.stdout, rr.stderr)
        q_base = home / ".cache/linux-cleaner/quarantine"
        assert not q_base.exists() or list(q_base.iterdir()) == [], list(q_base.iterdir())
        assert log_file.read_text(encoding="utf-8") == "keep\n"

    # 2. Positive control: 0-byte eligible file alongside excluded file still cleans and keeps keep.log
    zero_file = target / "empty.tmp"
    zero_file.write_bytes(b"")
    re = run_cli(row_cfg, ["--dry-run", "--json", "--exit-code"])
    assert re.returncode == 2, (re.returncode, re.stdout, re.stderr)
    data_pos = json.loads(re.stdout)
    assert data_pos["would_skip"] is None and data_pos["targets"][0]["status"] == "found", data_pos

    rc = run_cli(row_cfg, ["--clean", "--force"])
    assert rc.returncode == 0 and "cleaned=1" in rc.stdout, (rc.returncode, rc.stdout, rc.stderr)
    assert not zero_file.exists() and log_file.read_text(encoding="utf-8") == "keep\n"
finally:
    shutil.rmtree(tmp, ignore_errors=True)
EXCL_AGE0_PY
then
  echo -e "${RED}FAIL: excluded age-0 directory target check failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: excluded MIN_AGE_DAYS=0 directories report clean without eligible files and still clean zero-byte eligible files.${NC}"

setup_mock_env
mkdir "$MOCK_HOME/cache"
printf '0123456789' > "$MOCK_HOME/cache/item"
ln -s "$MOCK_HOME/cache" "$MOCK_HOME/alias"
cat > "$TEST_ENV_DIR/overlap.conf" <<'OVERLAP_CONFIG'
safe|First|$HOME/cache/item|file|0||
SAFE|Alias|$HOME/alias/item|same file|00||
OVERLAP_CONFIG
run_test_case "Resolve Overlapping Cleanup Rows Before Reclaim Gates" 0 overlap-preview.json \
  --config "$TEST_ENV_DIR/overlap.conf" --dry-run --json --exit-code --min-reclaim 15
python3 - "$CLEANER_SH" "$TEST_ENV_DIR" "$MOCK_HOME" <<'OVERLAP_PY'
import json, os, pathlib, subprocess, sys

cleaner, test_dir, mock_home = sys.argv[1:]
home = pathlib.Path(mock_home)
target = home / "cache" / "item"
config = pathlib.Path(test_dir) / "overlap.conf"
env = {"TMPDIR": os.environ.get("TMPDIR", "/tmp"), "PATH": f"{test_dir}/bin:/usr/bin:/bin", "HOME": mock_home,
       "XDG_STATE_HOME": str(pathlib.Path(test_dir) / "state"), "NO_COLOR": "1"}

def run(*args, expected=0):
    result = subprocess.run([cleaner, "--config", str(config), *args], env=env,
                            capture_output=True, text=True, stdin=subprocess.DEVNULL)
    assert result.returncode == expected, (args, result)
    return result

first = config.read_text().splitlines(keepends=True)[0]
preview = json.loads((pathlib.Path(test_dir) / "overlap-preview.json").read_text())
assert (preview["total_reclaimable_bytes"], preview["would_skip"]) == (10, "skipped_below_min_reclaim"), preview
assert [(t["status"], t["bytes"]) for t in preview["targets"]] == [("found", 10), ("skipped", 0)], preview
assert "First" in preview["targets"][1]["reason"], preview
matches = run("--dry-run", "--show-matches").stdout.splitlines()
assert matches.count("    " + str(target.resolve())) == 1, matches
run("--clean", "--force", "--min-reclaim", "15")
assert target.read_bytes() == b"0123456789"

quarantine = "safe|Keep|$HOME/alias/item|restorable file|0|||quarantine\n"
parent = "safe|Parent|$HOME/cache|whole tree|0||\n"
sibling = home / "cache-other"
sibling.write_bytes(b"keep until the plan passes")
independent = "safe|Sibling|$HOME/cache-other|separate path|0||\n"
for row, name in ((first, "First"), (parent, "Parent")):
    for pair in (row + quarantine, quarantine + row):
        config.write_text(independent + pair)
        for args in (("--dry-run", "--json"), ("--clean", "--force")):
            error = run(*args, expected=1).stderr
            assert "overlap" in error and name in error and "Keep" in error, error
        assert target.read_bytes() == b"0123456789" and sibling.is_file()
assert not (home / ".cache/linux-cleaner/quarantine").exists()

# Equal disposal modes cannot discard a danger row's confirmation guard.
config.write_text(first + "danger|Confirm|$HOME/alias/item|guarded file|0||\n")
error = run("--clean", "--force", "--risk", "danger", expected=1).stderr
assert "overlap" in error and "Confirm" in error and target.read_bytes() == b"0123456789", error

# A shared prefix is safe, and a row outside the selection cannot cause a conflict.
config.write_text(independent + parent + quarantine)
preview = json.loads(run("--dry-run", "--json", "--exclude-target-exact", "Keep").stdout)
assert [t["status"] for t in preview["targets"]] == ["found", "found"], preview

# With --trash, both same-path rows request the same operation. Move and restore the file once.
config.write_text(first + quarantine)
result = run("--clean", "--force", "--trash").stdout
assert "cleaned=1 skipped=1 failed=0" in result and "quarantined=10 permanent=0" in result, result
assert not target.exists()
run("--restore", "latest")
assert target.read_bytes() == b"0123456789"
OVERLAP_PY
echo -e "${GREEN}PASS: overlapping targets respect reclaim gates, quarantine and selection in both row orders.${NC}"

# Two filter:cxx_build rows that match nested directories: the outer match owns the tree,
# whichever row comes first, and an active outer build keeps its idle inner one.
echo -e "\n${BOLD}Test Case: Nested CMake Build Dirs Across Filter Rows${NC}"
nested_cxx="$TEST_ENV_DIR/nested-cxx"
for nested_order in "build* cmake-build*" "cmake-build* build*"; do
  rm -rf "$nested_cxx"
  mkdir -p "$nested_cxx/home" "$nested_cxx/src/idle/cmake-build-debug/_deps/fmt-build" "$nested_cxx/src/idle/cmake-build-debug/build" \
    "$nested_cxx/src/outer/build/cmake-build-inner" "$nested_cxx/src/active/cmake-build-debug/build" "$nested_cxx/src/plain/build" "$nested_cxx/other"
  for nested_dir in idle/cmake-build-debug idle/cmake-build-debug/build outer/build outer/build/cmake-build-inner \
    active/cmake-build-debug active/cmake-build-debug/build plain/build; do
    echo cache > "$nested_cxx/src/$nested_dir/CMakeCache.txt"
  done
  find "$nested_cxx/src" -depth -exec touch -h -d '40 days ago' {} +
  echo object > "$nested_cxx/src/active/cmake-build-debug/new.o"
  echo junk > "$nested_cxx/other/junk"
  : > "$nested_cxx/c.conf"
  read -r -a nested_leaves <<< "$nested_order"
  for nested_leaf in "${nested_leaves[@]}"; do
    printf 'safe|Rows %s|%s/src/**/%s|Build output|14||filter:cxx_build\n' "${nested_leaf%\*}" "$nested_cxx" "$nested_leaf" >> "$nested_cxx/c.conf"
  done
  printf 'safe|Other|%s/other|Unrelated|0||\n' "$nested_cxx" >> "$nested_cxx/c.conf"
  nested_rc=0
  HOME="$nested_cxx/home" XDG_CONFIG_HOME="$nested_cxx/home/.config" XDG_STATE_HOME="$nested_cxx/home/.local/state" "$CLEANER_SH" --config "$nested_cxx/c.conf" --clean --force > "$nested_cxx/log" 2>&1 || nested_rc=$?
  if [[ "$nested_rc" -ne 0 || -e "$nested_cxx/other/junk" || -e "$nested_cxx/src/idle/cmake-build-debug" || -e "$nested_cxx/src/outer/build" \
        || -e "$nested_cxx/src/plain/build" || ! -f "$nested_cxx/src/active/cmake-build-debug/build/CMakeCache.txt" ]]; then
    echo -e "${RED}FAIL: nested build directories of two rows ($nested_order) stopped the run or lost an active build (rc=$nested_rc).${NC}"
    cat "$nested_cxx/log"
    exit 1
  fi
done
# An outer match that a path selector drops does not take the inner one with it.
nested_outer="$nested_cxx/src/picked/cmake-build-debug"
mkdir -p "$nested_outer/build" "$nested_outer/keep" "$nested_cxx/src/picked/keep"
echo cache | tee "$nested_outer/CMakeCache.txt" > "$nested_outer/build/CMakeCache.txt"
find "$nested_cxx/src/picked" -depth -exec touch -h -d '40 days ago' {} +
for nested_select in "--only-path=build" "--exclude-path=keep" "--exclude-path=../keep"; do
  nested_args=("${nested_select%%=*}" "$nested_outer/${nested_select#*=}")
  nested_rc=0
  HOME="$nested_cxx/home" XDG_CONFIG_HOME="$nested_cxx/home/.config" XDG_STATE_HOME="$nested_cxx/home/.local/state" "$CLEANER_SH" --config "$nested_cxx/c.conf" "${nested_args[@]}" --dry-run > "$nested_cxx/log" 2>&1 || nested_rc=$?
  if [[ "$nested_rc" -ne 0 ]] || ! grep -qF "$nested_outer/build" "$nested_cxx/log"; then
    echo -e "${RED}FAIL: $nested_select lost the build directory inside an unselected one (rc=$nested_rc).${NC}"
    cat "$nested_cxx/log"
    exit 1
  fi
done
echo -e "${GREEN}PASS: the outer of two nested build directories owns the tree in either row order.${NC}"

# An absolute exclusion written through a symlinked directory protects the same files as
# its physical spelling, with and without wildcards, from the option and from a file.
echo -e "\n${BOLD}Test Case: Absolute Exclude Through Symlinked Parent${NC}"
link_excl="$TEST_ENV_DIR/link-exclude"
for link_excl_mode in option glob file trash; do
  rm -rf "$link_excl"
  mkdir -p "$link_excl/home" "$link_excl/disk [1]/app/keep" "$link_excl/disk [1]/app/sub"
  ln -s "$link_excl/disk [1]" "$link_excl/home/cache"
  ln -s elsewhere "$link_excl/disk [1]/app/link"
  echo keep > "$link_excl/disk [1]/app/keep/file"
  echo junk > "$link_excl/disk [1]/app/sub/junk"
  printf 'safe|Linked|%s/home/cache/app|Symlinked parent|0||\n' "$link_excl" > "$link_excl/c.conf"
  printf '%s\n' "$link_excl/home/cache/app/keep/" "$link_excl/home/cache/app/link" > "$link_excl/list"
  case "$link_excl_mode" in
    option) link_excl_args=(--exclude "$link_excl/home/cache/app/keep,$link_excl/home/cache/app/link") ;;
    glob) link_excl_args=(--exclude "$link_excl/home/cache/app/k*p/f?le,$link_excl/home/cache/app/l*k") ;;
    file) link_excl_args=(--exclude-from "$link_excl/list") ;;
    trash) link_excl_args=(--trash --exclude-from "$link_excl/list") ;;
  esac
  link_excl_rc=0
  HOME="$link_excl/home" XDG_CONFIG_HOME="$link_excl/home/.config" XDG_STATE_HOME="$link_excl/home/.local/state" "$CLEANER_SH" --config "$link_excl/c.conf" "${link_excl_args[@]}" --clean --force > "$link_excl/log" 2>&1 || link_excl_rc=$?
  if [[ "$link_excl_rc" -ne 0 || ! -f "$link_excl/disk [1]/app/keep/file" || ! -L "$link_excl/disk [1]/app/link" || -e "$link_excl/disk [1]/app/sub/junk" ]]; then
    echo -e "${RED}FAIL: an absolute exclusion through a symlinked parent did not hold ($link_excl_mode, rc=$link_excl_rc).${NC}"
    cat "$link_excl/log"
    exit 1
  fi
done
echo -e "${GREEN}PASS: absolute exclusions hold when a parent directory is a symlink.${NC}"

# The kernel keeps 15 bytes of a process name. A longer name with a space must still find
# the running program (real pgrep, real process).
echo -e "\n${BOLD}Test Case: Long Process Name With Spaces${NC}"
if command -v pgrep >/dev/null 2>&1; then
  long_comm="$TEST_ENV_DIR/long-comm"
  mkdir -p "$long_comm/home" "$long_comm/cache" "$long_comm/idle" "$long_comm/regex"
  echo live > "$long_comm/regex/file"
  echo live > "$long_comm/cache/file"
  echo junk > "$long_comm/idle/file"
  printf '#!/bin/sh\nread -r _\n' > "$long_comm/Isolated Web Content"
  chmod +x "$long_comm/Isolated Web Content"
  mkfifo "$long_comm/hold"
  exec {long_comm_fd}<>"$long_comm/hold"
  "$long_comm/Isolated Web Content" < "$long_comm/hold" &
  long_comm_pid=$!
  for _ in {1..50}; do
    [[ "$(< "/proc/$long_comm_pid/comm")" == "Isolated Web Co" ]] && break
    sleep 0.1
  done
  printf 'safe|Running|%s/cache|Running program|0|Isolated Web Content|\nsafe|Idle|%s/idle|Program not running|0|Isolated Xeb Content|\nsafe|Regex|%s/regex|Backslash regex|0|Isolated\\sWeb\\sCo|\n' \
    "$long_comm" "$long_comm" "$long_comm" > "$long_comm/c.conf"
  long_comm_rc=0
  HOME="$long_comm/home" XDG_CONFIG_HOME="$long_comm/home/.config" XDG_STATE_HOME="$long_comm/home/.local/state" "$CLEANER_SH" --config "$long_comm/c.conf" --clean --force > "$long_comm/log" 2>&1 || long_comm_rc=$?
  echo go >&"$long_comm_fd"
  wait "$long_comm_pid" || true
  exec {long_comm_fd}>&-
  if [[ "$long_comm_rc" -eq 0 && -f "$long_comm/cache/file" && -f "$long_comm/regex/file" && "$(grep -c '\[BLOCKED\]' "$long_comm/log")" == 2 && ! -e "$long_comm/idle/file" ]]; then
    echo -e "${GREEN}PASS: a running program with a long spaced name keeps its files.${NC}"
  else
    echo -e "${RED}FAIL: a long process name with spaces was treated as not running (rc=$long_comm_rc).${NC}"
    cat "$long_comm/log"
    exit 1
  fi
else
  echo -e "${YELLOW}SKIP: pgrep is not installed.${NC}"
fi

# Aged cleanup removes directories that are old and empty or that it emptied itself, never
# an empty directory somebody has just made.
echo -e "\n${BOLD}Test Case: Aged Cleanup Keeps Fresh Empty Directories${NC}"
fresh_dir="$TEST_ENV_DIR/fresh-dir"
mkdir -p "$fresh_dir/home" "$fresh_dir/t/a/b/c" "$fresh_dir/t/old-empty" "$fresh_dir/t/fresh/empty" "$fresh_dir/t/mixed/sub"
echo old > "$fresh_dir/t/a/b/c/file"
echo old > "$fresh_dir/t/mixed/sub/old"
echo new > "$fresh_dir/t/mixed/new"
touch -d '40 days ago' "$fresh_dir/t/a/b/c/file" "$fresh_dir/t/mixed/sub/old" "$fresh_dir/t/old-empty"
mkdir -p "$fresh_dir/t/locked/empty"
touch -d '40 days ago' "$fresh_dir/t/locked/empty"
chmod 555 "$fresh_dir/t/locked"
touch -d '5 days ago' "$fresh_dir/t/fresh/empty" "$fresh_dir/t/a/b" "$fresh_dir/t/a"
printf 'safe|Aged|%s/t|Aged files|30||\n' "$fresh_dir" > "$fresh_dir/c.conf"
fresh_dir_rc=0
HOME="$fresh_dir/home" XDG_CONFIG_HOME="$fresh_dir/home/.config" XDG_STATE_HOME="$fresh_dir/home/.local/state" timeout -k 5 60 "$CLEANER_SH" --config "$fresh_dir/c.conf" --no-sudo --clean --force > "$fresh_dir/log" 2>&1 || fresh_dir_rc=$?
chmod 755 "$fresh_dir/t/locked" 2>/dev/null || true
if [[ "$fresh_dir_rc" -eq 0 && -d "$fresh_dir/t/fresh/empty" && -f "$fresh_dir/t/mixed/new" \
      && ! -e "$fresh_dir/t/a" && ! -e "$fresh_dir/t/old-empty" && ! -e "$fresh_dir/t/mixed/sub" ]]; then
  echo -e "${GREEN}PASS: aged cleanup pruned old and emptied directories and kept the fresh one.${NC}"
else
  echo -e "${RED}FAIL: aged cleanup pruned the wrong directories (rc=$fresh_dir_rc).${NC}"
  cat "$fresh_dir/log"
  find "$fresh_dir/t"
  exit 1
fi
