# shellcheck shell=bash
# SPDX-License-Identifier: GPL-3.0-or-later
# shellcheck source=tests/lib/harness.sh
[[ -n "${CLEANER_TEST_HARNESS_LOADED:-}" ]] || source "$(dirname "${BASH_SOURCE[0]}")/../lib/harness.sh"
# NUL-safe quarantine session enumeration: newline-named child under quarantine base is skipped with a warning and never purges a cwd fragment.
echo -e "\n${BOLD}Test Case: NUL-Safe Quarantine Session Enumeration${NC}"
setup_mock_env
q_base="$MOCK_HOME/.cache/linux-cleaner/quarantine"
nl_sess_name=$'2026-01-01_00-00-00\nVictim'
mkdir -p "$q_base/2026-01-01_00-00-00" "$q_base/$nl_sess_name" "$TEST_ENV_DIR/cwd_victim/Victim"
printf 'keep\n' > "$TEST_ENV_DIR/cwd_victim/Victim/sentinel.txt"
nl_rc=0
(
  cd "$TEST_ENV_DIR/cwd_victim"
  PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
    --config "$TEST_ENV_DIR/test_cleaner.conf" --purge-sessions all --force \
    < /dev/null > "$TEST_ENV_DIR/nl_purge.out" 2> "$TEST_ENV_DIR/nl_purge.err"
) || nl_rc=$?
if [[ "$nl_rc" -ne 0 ]] \
   || [[ ! -d "$TEST_ENV_DIR/cwd_victim/Victim" ]] \
   || [[ ! -f "$TEST_ENV_DIR/cwd_victim/Victim/sentinel.txt" ]] \
   || [[ -d "$q_base/2026-01-01_00-00-00" ]] \
   || [[ ! -d "$q_base/$nl_sess_name" ]] \
   || ! grep -qF "Warning: Skipping quarantine entry with a line feed in its name." "$TEST_ENV_DIR/nl_purge.err"; then
  echo -e "${RED}FAIL: newline-named quarantine session deleted cwd fragment or failed to purge valid session (rc=$nl_rc).${NC}"
  cat "$TEST_ENV_DIR/nl_purge.out" "$TEST_ENV_DIR/nl_purge.err"
  exit 1
fi
echo -e "${GREEN}PASS: newline-named quarantine entry is skipped with a warning and cwd fragment directory survives --purge-sessions all --force.${NC}"

# A line feed plus digits in a file name must not add a bogus du record to the planned size.
echo -e "\n${BOLD}Test Case: Newline File Name Does Not Inflate Aged Size${NC}"
setup_mock_env
nlsz_dir="$MOCK_HOME/.cache/nl_size"
mkdir -p "$nlsz_dir"
printf 'a' > "$nlsz_dir/x"$'\n''999999999999'
touch -d '2020-01-01' "$nlsz_dir/x"$'\n''999999999999'
printf 'safe|NL Size|%s|newline size test|1||\n' "$nlsz_dir" > "$TEST_ENV_DIR/nl_size.conf"
if ! run_test_case "Newline File Name Size" 0 "nl_size.json" --config "$TEST_ENV_DIR/nl_size.conf" --dry-run --json \
   || ! grep -qE '"total_reclaimable_bytes":1[,}]' "$TEST_ENV_DIR/nl_size.json"; then
  echo -e "${RED}FAIL: a line feed in a file name inflated the aged target size.${NC}"
  cat "$TEST_ENV_DIR/nl_size.json" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: a line feed in a file name does not inflate the aged target size.${NC}"

# A backslash escape in NAME must not cut the --interactive prompt before the path and [y/N].
echo -e "\n${BOLD}Test Case: Interactive Prompt Prints Backslash Names Literally${NC}"
setup_mock_env
bsl_dir="$MOCK_HOME/.cache/bsl_target"
mkdir -p "$bsl_dir"
printf 'x\n' > "$bsl_dir/f"
printf 'safe|na\\cme|%s|backslash prompt test|0||\n' "$bsl_dir" > "$TEST_ENV_DIR/bsl.conf"
bsl_ec=0
printf 'n\n' | PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" --config "$TEST_ENV_DIR/bsl.conf" --interactive \
  > "$TEST_ENV_DIR/bsl_prompt.log" 2>&1 || bsl_ec=$?
if [[ $bsl_ec -ne 0 ]] \
   || ! grep -qF "Clean target 'na\\cme' (" "$TEST_ENV_DIR/bsl_prompt.log" \
   || ! grep -qF "at '$bsl_dir'? [y/N]: " "$TEST_ENV_DIR/bsl_prompt.log" \
   || [[ ! -f "$bsl_dir/f" ]]; then
  echo -e "${RED}FAIL: --interactive prompt did not print a backslash NAME and its path literally (ec=$bsl_ec).${NC}"
  cat "$TEST_ENV_DIR/bsl_prompt.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: --interactive prompt prints backslash names and paths literally.${NC}"

# A backslash escape in NAME must not truncate status or cleaning lines under --force and --trash.
setup_mock_env
bsl_status_dir="$MOCK_HOME/.cache/bsl_status_target"
mkdir -p "$bsl_status_dir"
printf 'x\n' > "$bsl_status_dir/f"
printf 'safe|na\\cme|%s|backslash status test|0||\n' "$bsl_status_dir" > "$TEST_ENV_DIR/bsl_status.conf"
if ! run_test_case "Status Lines Print Backslash Names Literally" 0 "bsl_status_trash.log" \
     --config "$TEST_ENV_DIR/bsl_status.conf" --clean --force --trash \
   || ! grep -qF "Moving na\\cme to quarantine..." "$TEST_ENV_DIR/bsl_status_trash.log"; then
  echo -e "${RED}FAIL: --trash status line did not print a backslash NAME literally.${NC}"
  cat "$TEST_ENV_DIR/bsl_status_trash.log" 2>/dev/null || true
  exit 1
fi
mkdir -p "$bsl_status_dir"
printf 'x\n' > "$bsl_status_dir/f"
if ! run_test_case "Status Lines Print Backslash Names Literally" 0 "bsl_status_clean.log" \
     --config "$TEST_ENV_DIR/bsl_status.conf" --clean --force \
   || ! grep -qF "Cleaning na\\cme at '$bsl_status_dir'..." "$TEST_ENV_DIR/bsl_status_clean.log"; then
  echo -e "${RED}FAIL: permanent cleaning line did not print a backslash NAME literally.${NC}"
  cat "$TEST_ENV_DIR/bsl_status_clean.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: status and cleaning lines print backslash names literally.${NC}"

# U-200: --doctor reports held quarantine session count in text and JSON, leaving --strict unaffected.
echo -e "\n${BOLD}Test Case: Doctor Held Quarantine Session Count${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" <<'PY'; then
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

cleaner = sys.argv[1]
root = Path(tempfile.mkdtemp(prefix="test_doctor_q_"))
try:
    home_dir = root / "home"
    home_dir.mkdir(parents=True)
    cfg_dir = home_dir / ".config" / "linux-cleaner"
    cfg_dir.mkdir(parents=True)
    cfg_file = cfg_dir / "cleaner.conf"
    dummy_target = home_dir / "dummy"
    dummy_target.mkdir()
    cfg_file.write_text(f"safe|Dummy|{dummy_target}|dummy desc|0||\n", encoding="utf-8")

    env = {
        "HOME": str(home_dir),
        "PATH": os.environ["PATH"],
        "TMPDIR": os.environ.get("TMPDIR", "/tmp"),
        "NO_COLOR": "1",
    }

    def run_cmd(*args):
        return subprocess.run([cleaner, "--config", str(cfg_file), *args], env=env, capture_output=True, text=True, check=False)

    q_base = home_dir / ".cache" / "linux-cleaner" / "quarantine"

    # 1. No quarantine directory -> session_count: 0, held_count: 0, status: ok
    r_empty_json = run_cmd("--doctor", "--json")
    assert r_empty_json.returncode == 0, r_empty_json
    d_empty = json.loads(r_empty_json.stdout)
    assert d_empty["quarantine"]["status"] == "ok", d_empty["quarantine"]
    assert d_empty["quarantine"]["session_count"] == 0, d_empty["quarantine"]
    assert d_empty["quarantine"]["held_count"] == 0, d_empty["quarantine"]
    assert d_empty["quarantine"]["corrupted_count"] == 0, d_empty["quarantine"]

    r_empty_txt = run_cmd("--doctor")
    assert r_empty_txt.returncode == 0, r_empty_txt
    assert f"INFO: quarantine: 0 session(s) ({q_base})" in r_empty_txt.stdout, r_empty_txt.stdout
    q_line0 = [l for l in r_empty_txt.stdout.splitlines() if l.startswith("INFO: quarantine:")][0]
    assert " held" not in q_line0

    r_empty_strict = run_cmd("--doctor", "--strict")
    assert r_empty_strict.returncode == 0, r_empty_strict

    # 2. Quarantine exists with unheld sessions -> session_count: 2, held_count: 0
    s1 = q_base / "2026-01-01_10-00-00"
    s2 = q_base / "2026-01-02_10-00-00"
    s1.mkdir(parents=True)
    s2.mkdir(parents=True)

    r_unheld_json = run_cmd("--doctor", "--json")
    assert r_unheld_json.returncode == 0, r_unheld_json
    d_unheld = json.loads(r_unheld_json.stdout)
    assert d_unheld["quarantine"]["status"] == "ok", d_unheld["quarantine"]
    assert d_unheld["quarantine"]["session_count"] == 2, d_unheld["quarantine"]
    assert d_unheld["quarantine"]["held_count"] == 0, d_unheld["quarantine"]
    assert d_unheld["quarantine"]["corrupted_count"] == 0, d_unheld["quarantine"]

    r_unheld_txt = run_cmd("--doctor")
    assert r_unheld_txt.returncode == 0, r_unheld_txt
    assert f"INFO: quarantine: 2 session(s) ({q_base})" in r_unheld_txt.stdout, r_unheld_txt.stdout
    q_line2 = [l for l in r_unheld_txt.stdout.splitlines() if l.startswith("INFO: quarantine:")][0]
    assert " held" not in q_line2

    r_unheld_strict = run_cmd("--doctor", "--strict")
    assert r_unheld_strict.returncode == 0, r_unheld_strict

    # 3. Mark one session held (.hold) -> session_count: 2, held_count: 1
    (s1 / ".hold").touch()

    r_held_json = run_cmd("--doctor", "--json")
    assert r_held_json.returncode == 0, r_held_json
    d_held = json.loads(r_held_json.stdout)
    assert d_held["quarantine"]["status"] == "ok", d_held["quarantine"]
    assert d_held["quarantine"]["session_count"] == 2, d_held["quarantine"]
    assert d_held["quarantine"]["held_count"] == 1, d_held["quarantine"]
    assert d_held["warnings"] == []
    assert d_held["ready"] is True
    assert d_held["exit_code"] == 0

    r_held_txt = run_cmd("--doctor")
    assert r_held_txt.returncode == 0, r_held_txt
    assert f"INFO: quarantine: 2 session(s), 1 held ({q_base})" in r_held_txt.stdout, r_held_txt.stdout

    # Held session is deliberate: --doctor --strict must be unaffected (exit 0)
    r_held_strict = run_cmd("--doctor", "--strict")
    assert r_held_strict.returncode == 0, r_held_strict
    r_held_strict_json = run_cmd("--doctor", "--strict", "--json")
    assert r_held_strict_json.returncode == 0, r_held_strict_json
    d_held_strict = json.loads(r_held_strict_json.stdout)
    assert d_held_strict["ready"] is True
    assert d_held_strict["exit_code"] == 0

    # 4. Mark second session held (.hold) -> session_count: 2, held_count: 2
    (s2 / ".hold").touch()

    r_held2_json = run_cmd("--doctor", "--json")
    assert r_held2_json.returncode == 0, r_held2_json
    d_held2 = json.loads(r_held2_json.stdout)
    assert d_held2["quarantine"]["session_count"] == 2
    assert d_held2["quarantine"]["held_count"] == 2

    r_held2_txt = run_cmd("--doctor")
    assert r_held2_txt.returncode == 0, r_held2_txt
    assert f"INFO: quarantine: 2 session(s), 2 held ({q_base})" in r_held2_txt.stdout, r_held2_txt.stdout

    r_held2_strict = run_cmd("--doctor", "--strict")
    assert r_held2_strict.returncode == 0, r_held2_strict

    # 5. Symlinked quarantine base -> session_count: None, held_count: None, status: symlinked
    shutil.rmtree(q_base)
    q_target = root / "external_q"
    q_target.mkdir()
    q_base.symlink_to(q_target)

    r_sym_json = run_cmd("--doctor", "--json")
    assert r_sym_json.returncode == 0, r_sym_json
    d_sym = json.loads(r_sym_json.stdout)
    assert d_sym["quarantine"]["status"] == "symlinked", d_sym["quarantine"]
    assert d_sym["quarantine"]["session_count"] is None, d_sym["quarantine"]
    assert d_sym["quarantine"]["held_count"] is None, d_sym["quarantine"]
    assert d_sym["quarantine"]["corrupted_count"] is None, d_sym["quarantine"]

    r_sym_strict = run_cmd("--doctor", "--strict")
    assert r_sym_strict.returncode == 1, r_sym_strict

    # 6. Unreadable quarantine directory -> session_count: None, held_count: None, status: unreadable
    if os.geteuid() != 0:
        q_base.unlink()
        q_base.mkdir()
        (q_base / "sess1").mkdir()
        os.chmod(q_base, 0o000)
        try:
            r_unr_json = run_cmd("--doctor", "--json")
            assert r_unr_json.returncode == 0, r_unr_json
            d_unr = json.loads(r_unr_json.stdout)
            assert d_unr["quarantine"]["status"] == "unreadable", d_unr
            assert d_unr["quarantine"]["session_count"] is None, d_unr["quarantine"]
            assert d_unr["quarantine"]["held_count"] is None, d_unr["quarantine"]
            assert d_unr["quarantine"]["corrupted_count"] is None, d_unr["quarantine"]
            r_unr_strict = run_cmd("--doctor", "--strict")
            assert r_unr_strict.returncode == 1, r_unr_strict
        finally:
            os.chmod(q_base, 0o700)

finally:
    shutil.rmtree(root, ignore_errors=True)
PY
  echo -e "${RED}FAIL: Doctor Held Quarantine Session Count checks failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --doctor reports held quarantine session count in text and JSON, leaving --strict unaffected.${NC}"

echo -e "\n${BOLD}Test Case: Pending Quarantine Recovery And Inventory${NC}"
setup_mock_env
python3 - "$CLEANER_SH" "$MOCK_HOME" "$TEST_ENV_DIR" <<'PENDING'
import fcntl
import json
import os
import shutil
import signal
import subprocess
import sys
from pathlib import Path

cleaner, home, work = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3])
base = home / ".cache/linux-cleaner/quarantine"
env = dict(os.environ, HOME=str(home), PATH=f"{work}/bin:{os.environ['PATH']}", NO_COLOR="1")
owner = f"false|{os.getuid()}|{os.getgid()}"
source = home / "interrupted"
source.write_text("recover me")
cfg = work / "pending.conf"
cfg.write_text(f"safe|Interrupted|{source}|pending mapping|0||\n")

def run(*args, rc=0, **settings):
    cmd = ["bash", "-c", 'export CLEANER_TEST_PID=$$; exec "$@"', "_", cleaner, *args]
    p = subprocess.run(cmd, env=env | settings, capture_output=True, text=True, timeout=30)
    assert p.returncode == rc, (args, p)
    return p

def stub(name, script):
    path = work / "bin" / name
    path.write_text("#!/usr/bin/env bash\nset -eu\n" + script)
    path.chmod(0o755)
    return path

def file_id(path):
    return subprocess.check_output(["stat", "-c", "%d:%i:%.9W", "--", path],
                                   env=env | {"LC_ALL": "C"}, text=True).strip()

def full_row(rel, orig, identity):
    return f"pending-full|{rel}|{orig}|{owner}|{identity}\n"

row = full_row("0_Interrupted", source, file_id(source))
sync = stub("sync", """
/usr/bin/sync "$@"
if [[ "${!#}" == */quarantine.meta ]]; then cp -- "${!#}" "$TEST_ENV_DIR/synced"; fi
""")
py_mv = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* && "${{@: -2:1}}" == "$HOME/interrupted" ]]; then
  dst=${{!#}}
  if cmp -s -- "$TEST_ENV_DIR/synced" "${{dst%/*}}/quarantine.meta"; then touch "$TEST_ENV_DIR/synced-before-mv"; fi
  if [[ ! -e /proc/$$/fd/9 ]]; then touch "$TEST_ENV_DIR/child-no-fd9"; fi
  "{sys.executable}" "$@"
  kill -KILL "$CLEANER_TEST_PID"
  while [[ -e "/proc/$CLEANER_TEST_PID/fd/9" ]]; do sleep 0.01; done
  if ! flock -n "$HOME/.cache/linux-cleaner/cleaner.lock" true; then touch "$TEST_ENV_DIR/locked-during-mv"; fi
  exit
fi
exec "{sys.executable}" "$@"
""")
mv_mv = stub("mv", """
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == "$HOME/interrupted" ]]; then
  dst=${!#}
  if cmp -s -- "$TEST_ENV_DIR/synced" "${dst%/*}/quarantine.meta"; then touch "$TEST_ENV_DIR/synced-before-mv"; fi
  if [[ ! -e /proc/$$/fd/9 ]]; then touch "$TEST_ENV_DIR/child-no-fd9"; fi
  /usr/bin/mv "$@"
  kill -KILL "$CLEANER_TEST_PID"
  while [[ -e "/proc/$CLEANER_TEST_PID/fd/9" ]]; do sleep 0.01; done
  if ! flock -n "$HOME/.cache/linux-cleaner/cleaner.lock" true; then touch "$TEST_ENV_DIR/locked-during-mv"; fi
  exit
fi
exec /usr/bin/mv "$@"
""")
run("--config", cfg, "--trash", "--force", rc=-signal.SIGKILL)
py_mv.unlink()
mv_mv.unlink()
sync.unlink()
session, = base.iterdir()
assert (work / "synced-before-mv").exists() and (session / "quarantine.meta").read_text() == row
assert (work / "child-no-fd9").exists() and (work / "locked-during-mv").exists()
assert subprocess.run(["flock", "-w", "2", str(home / ".cache/linux-cleaner/cleaner.lock"), "true"], check=False).returncode == 0
assert (session / "0_Interrupted").read_text() == "recover me" and not source.exists()
assert json.loads(run("--list-sessions", "--json").stdout)["sessions"][0]["healthy"]
run("--restore", session.name)
assert source.read_text() == "recover me" and not session.exists()

# Kill after the aged leaves move. Restore can identify them if their root is rotated.
aged = home / "aged"
(aged / "sub").mkdir(parents=True)
(aged / "sub/file").write_text("aged")
(aged / "link").symlink_to("missing")
for leaf in (aged / "sub/file", aged / "link"):
    os.utime(leaf, (1, 1), follow_symlinks=False)
aged_cfg = work / "aged.conf"
aged_cfg.write_text(f"safe|Aged|{aged}|aged target|5||\n")
py_mv = stub("python3", f"""
"{sys.executable}" "$@"
if [[ "$*" == *"# payload-move-noreplace"* && "${{@: -2:1}}" == "$HOME/aged/"* && ! -f "$HOME/aged/sub/file" && ! -L "$HOME/aged/link" ]]; then
  kill -KILL "$CLEANER_TEST_PID"
fi
""")
mv_mv = stub("mv", """
/usr/bin/mv "$@"
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == "$HOME/aged/"* && ! -f "$HOME/aged/sub/file" && ! -L "$HOME/aged/link" ]]; then
  kill -KILL "$CLEANER_TEST_PID"
fi
""")
run("--config", aged_cfg, "--trash", "--force", rc=-signal.SIGKILL)
py_mv.unlink()
mv_mv.unlink()
aged.rename(home / "rotated-aged")
run("--restore", "latest")
assert (aged / "sub/file").read_text() == "aged" and (aged / "link").is_symlink()

# Simulate a full metadata disk at final publication. Both targets must
# already have synced rows, and the failed compaction must preserve them.
second = home / "second"
second.write_text("second copy")
cfg.write_text(cfg.read_text() + f"safe|Second|{second}|second target|0||\n")
py_comp = stub("python3", f"""
if [[ "${{!#}}" == */quarantine.meta ]]; then
  echo attempt >> "$TEST_ENV_DIR/compactions"
  exit 1
fi
exec "{sys.executable}" "$@"
""")
mv = stub("mv", """
if [[ "${!#}" == */quarantine.meta ]]; then
  echo attempt >> "$TEST_ENV_DIR/compactions"
  exit 1
fi
exec /usr/bin/mv "$@"
""")
second_row = full_row("1_Second", second, file_id(second))
assert "Result: incomplete (quarantine metadata)" in run("--config", cfg, "--trash", "--force", rc=1).stdout
py_comp.unlink()
mv.unlink()
session, = base.iterdir()
assert (work / "compactions").read_text() == "attempt\n"
assert (session / "quarantine.meta").read_text() == row + second_row
run("--restore", session.name)
assert source.read_text() == "recover me" and second.read_text() == "second copy"
second.unlink()

# Publish a competing destination inside the move, after the cleaner's last check.
py_mv = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* && "${{@: -2:1}}" == "$HOME/interrupted" ]]; then
  printf rival > "${{!#}}"
  rc=0
  "{sys.executable}" "$@" || rc=$?
  /usr/bin/mv "$HOME/interrupted" "$HOME/rotated"
  exit "$rc"
fi
exec "{sys.executable}" "$@"
""")
mv_mv = stub("mv", """
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == "$HOME/interrupted" ]]; then
  printf rival > "${!#}"
  rc=0
  /usr/bin/mv "$@" || rc=$?
  /usr/bin/mv "$HOME/interrupted" "$HOME/rotated"
  exit "$rc"
fi
exec /usr/bin/mv "$@"
""")
run("--config", cfg, "--trash", "--force", rc=1)
py_mv.unlink()
mv_mv.unlink()
raced, = base.iterdir()
assert (raced / "quarantine.meta").read_text() == row.rstrip() + "|manual\n"
assert (raced / "0_Interrupted").read_text() == "rival" and not source.exists()
assert "manual inspection" in run("--restore", raced.name, rc=1).stderr
assert not source.exists() and (raced / "0_Interrupted").read_text() == "rival"
(home / "rotated").rename(source)

# Save every byte before trying ambiguous rows, including a selected completed
# sibling which claims the same staging name as a pending row.
def fixture(name, staged=True, live=False, duplicate=False, orig=None):
    d = base / name
    d.mkdir()
    orig = orig or home / name
    if live:
        orig.write_text("live")
    if staged:
        (d / "payload").mkdir()
        (d / "payload/data").write_text("staged")
    meta = full_row("payload", orig, file_id(d / "payload") if staged else "manual")
    if duplicate:
        meta = f"full|payload/|{home}/other|{owner}\n" + meta
    (d / "quarantine.meta").write_text(meta)
    return d

def snapshot(d):
    return {p.relative_to(d): (None if p.is_dir() else p.read_bytes()) for p in d.rglob("*")}

sessions = [raced, fixture("untouched", False, True), fixture("missing", False),
            fixture("duplicate", duplicate=True), fixture("lookup"), fixture("unreadable")]
legacy = fixture("legacy")
(legacy / "quarantine.meta").write_text(f"pending-full|payload|{home}/legacy|{owner}\n")
sessions.append(legacy)
before = {d: snapshot(d) for d in sessions}
stat = stub("stat", """
if [[ "${!#}" == "$HOME/lookup" ]]; then echo 'stat: Input/output error' >&2; exit 1; fi
exec /usr/bin/stat "$@"
""")
find = stub("find", """
if [[ "${2:-}" == */unreadable/payload && "$*" == *-readable* ]]; then exit 1; fi
exec /usr/bin/find "$@"
""")
inventory = json.loads(run("--list-sessions", "--json").stdout)
assert inventory["corrupted_count"] == len(sessions), inventory
assert all(s["problem_record_count"] == (2 if s["timestamp"] == "duplicate" else 1)
           and not s["healthy"] for s in inventory["sessions"]), inventory
assert json.loads(run("--doctor", "--json").stdout)["quarantine"]["corrupted_count"] == len(sessions)
preview = json.loads(run("--purge-sessions", "untouched", "--dry-run", "--json").stdout)
assert preview["corrupted_count"] == 1 and not preview["sessions"][0]["healthy"], preview
preview = run("--purge-sessions", "all", "--dry-run", "--json", rc=1)
assert "incomplete" in preview.stderr and not preview.stdout
run("--restore", "duplicate", "--only-exact", home / "other", "--backup-conflicts", rc=1)
for d in sessions:
    assert "manual inspection" in run("--restore", d.name, "--backup-conflicts", rc=1).stderr
assert not (home / "other").exists()
assert "incomplete" in run("--purge-sessions", "all", "--force", rc=1).stderr
assert before == {d: snapshot(d) for d in sessions}
stat.unlink()
assert "incomplete" in run("--purge-sessions", "all", "--force", rc=1).stderr
assert before == {d: snapshot(d) for d in sessions}
find.unlink()

# An incomplete cross-filesystem restore must leave the new partial destination
# beside the staged original, including when retry requests backups.
partial = fixture("partial")
py_mv = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* && "${{@: -2:1}}" == */partial/.pending-claim.* && "${{!#}}" == "$HOME/partial" ]]; then
  mkdir -- "${{!#}}"
  printf part > "${{!#}}/data"
  exit 3
fi
exec "{sys.executable}" "$@"
""")
mv_mv = stub("mv", """
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == */partial/.pending-claim.* && "${!#}" == "$HOME/partial" ]]; then
  echo "mv: cannot move '${@: -2:1}' to '${!#}': Invalid cross-device link" >&2
  exit 1
fi
exec /usr/bin/mv "$@"
""")
partial_before = snapshot(partial)
for _ in range(2):
    assert "manual inspection" in run("--restore", "partial", "--backup-conflicts", rc=1).stderr
    assert snapshot(partial) == partial_before and (home / "partial/data").read_text() == "part"
py_mv.unlink()
mv_mv.unlink()
if os.geteuid() != 0:
    blocked = partial / "payload"
    blocked.chmod(0)
    try:
        assert "manual inspection" in run("--restore", "partial", rc=1).stderr
        assert "incomplete" in run("--purge-sessions", "all", "--force", rc=1).stderr
        assert not os.access(blocked, os.X_OK)
    finally:
        blocked.chmod(0o700)
    assert snapshot(partial) == partial_before and before == {d: snapshot(d) for d in sessions}

# A bind mount can have the same device number as its parent.
mount = stub("awk", """
if [[ "${!#}" == /proc/self/mountinfo ]]; then
  /usr/bin/awk "$@"
  printf '%s\\n' "$HOME/.cache/linux-cleaner/quarantine/unreadable/payload/data"
  exit
fi
exec /usr/bin/awk "$@"
""")
assert "manual inspection" in run("--restore", "unreadable", rc=1).stderr
assert "corrupted" in run("--list-sessions").stdout
assert "incomplete" in run("--purge-sessions", "all", "--force", rc=1).stderr
assert before == {d: snapshot(d) for d in sessions}
if os.geteuid() != 0:
    mounted = base / "unreadable"
    mounted.chmod(0)
    try:
        run("--purge-sessions", "all", "--force", rc=1)
    finally:
        mounted.chmod(0o700)
    assert before == {d: snapshot(d) for d in sessions}
mount.unlink()
run("--purge-sessions", "all", "--force")
assert not base.exists() and source.read_text() == "recover me"
assert (home / "untouched").read_text() == "live" and not list(home.glob("*.pre-restore-*"))

# A large checked mapping must survive compaction and completed-only restore
# when Bash cannot create its temporary here-string file.
cfg.write_text(f"safe|Interrupted|{source}|pending mapping|0||\n")
sync = stub("sync", """
if [[ "${!#}" == */quarantine.meta ]]; then
  for ((i=0; i<4000; i++)); do echo '# padding'; done >> "${!#}"
fi
exec /usr/bin/sync "$@"
""")
mktemp = stub("mktemp", """
if [[ "$*" == -d ]]; then exec /usr/bin/mktemp -d -- "$TEST_ENV_DIR/probe.XXXXXXXX"; fi
exec /usr/bin/mktemp "$@"
""")
run("--config", cfg, "--trash", "--force", TMPDIR="/proc/self/fd")
session, = base.iterdir()
assert (session / "quarantine.meta").read_text() == f"full|0_Interrupted|{source}|{owner}\n" + "# padding\n" * 4000
run("--restore", session.name, TMPDIR="/proc/self/fd")
assert source.read_text() == "recover me"
mktemp.unlink()
sync.unlink()

# A selective restore must read past a delayed comment to retain the next row,
# without unsetting a readonly TMOUT inherited from BASH_ENV.
d = base / "timed-read"
d.mkdir(parents=True)
for rel in ("selected", "later"):
    (d / rel).write_text(rel)
meta = d / "quarantine.meta"
later = f"full|later|{home}/later|{owner}\n"
meta.write_text(f"full|selected|{home}/selected|{owner}\n#" + "x" * 9700 + "\n" + later)
cat = stub("cat", """
meta_arg="${!#}"
if [[ "$meta_arg" == /proc/self/fd/*/quarantine.meta ]]; then
  fd_part="${meta_arg#/proc/self/fd/}"
  meta_arg="$(readlink "/proc/$$/fd/${fd_part%/quarantine.meta}")/quarantine.meta"
fi
if [[ "$meta_arg" == */timed-read/quarantine.meta ]]; then
  head -n 2 -- "${!#}"
  if [[ "${FAIL_METADATA_READ:-}" == yes ]]; then exit 1; fi
  sleep 0.1
  exec tail -n +3 -- "${!#}"
fi
exec /usr/bin/cat "$@"
""")
before = snapshot(d)
assert "manual inspection" in run("--restore", d.name, rc=1, FAIL_METADATA_READ="yes").stderr
assert snapshot(d) == before and not (home / "selected").exists()
run("--restore", d.name, "--only-exact", home / "selected", TMOUT="0.02")
assert (home / "selected").read_text() == "selected" and (d / "later").read_text() == "later"
assert meta.read_text() == later
cat.unlink()
run("--restore", d.name)
ro_tmout = work / "readonly-tmout"
ro_tmout.write_text("readonly TMOUT=900\n")
run("--list-sessions", BASH_ENV=str(ro_tmout))
run("--config", cfg, "--dry-run", BASH_ENV=str(ro_tmout))

# A NUL in the original field must never turn two path fragments into one.
sync = stub("sync", r"""
if [[ "${!#}" == */quarantine.meta ]]; then
  printf 'pending-full|other|%s/a\0b|false|0|0\n' "$HOME" >> "${!#}"
  cp -- "${!#}" "$TEST_ENV_DIR/binary-meta"
fi
exec /usr/bin/sync "$@"
""")
assert "incomplete (quarantine metadata)" in run("--config", cfg, "--trash", "--force", rc=1).stdout
sync.unlink()
session, = base.iterdir()
(session / "other").write_text("wrong destination")
binary = (work / "binary-meta").read_bytes()
assert b"\x00" in binary and (session / "quarantine.meta").read_bytes() == binary
assert "manual inspection" in run("--restore", session.name, rc=1).stderr
run("--list-sessions", "--json", rc=1)
assert json.loads(run("--doctor", "--json").stdout)["quarantine"]["corrupted_count"] == 1
run("--purge-sessions", "all", "--force", rc=1)
assert (session / "quarantine.meta").read_bytes() == binary and not (home / "ab").exists()
assert not source.exists() and (session / "other").read_text() == "wrong destination"
(session / "other").unlink()
(session / "quarantine.meta").write_bytes(binary.split(b"\n", 1)[0] + b"\n")
run("--restore", session.name)

# A competing entry and a rotated original still have different identities
# if SIGKILL prevents cleanup from marking the collision manual.
py_mv = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* && "${{@: -2:1}}" == "$HOME/interrupted" ]]; then
  printf rival > "${{!#}}"
  "{sys.executable}" "$@" || :
  /usr/bin/mv "$HOME/interrupted" "$HOME/rotated"
  kill -KILL "$CLEANER_TEST_PID"
  exit 1
fi
exec "{sys.executable}" "$@"
""")
mv_mv = stub("mv", """
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == "$HOME/interrupted" ]]; then
  printf rival > "${!#}"
  /usr/bin/mv "$@" || :
  /usr/bin/mv "$HOME/interrupted" "$HOME/rotated"
  kill -KILL "$CLEANER_TEST_PID"
  exit 1
fi
exec /usr/bin/mv "$@"
""")
run("--config", cfg, "--trash", "--force", rc=-signal.SIGKILL)
py_mv.unlink()
mv_mv.unlink()
session, = base.iterdir()
before = snapshot(session)
assert "manual inspection" in run("--restore", session.name, rc=1).stderr
assert snapshot(session) == before and not source.exists() and (home / "rotated").read_text() == "recover me"
run("--purge-sessions", session.name, "--force")
(home / "rotated").rename(source)

# The aged quarantine helpers must reject an existing destination (EEXIST -> exit 2 / 13)
# rather than treating it as moved. Rotate the whole original after cleanup so presence alone would accept the rival.
for privileged in (False, True) if os.geteuid() else (False,):
    (aged / "sub/file").unlink()
    (aged / "link").unlink(missing_ok=True)
    (aged / "sub/file").write_text("aged original")
    os.utime(aged / "sub/file", (1, 1))
    if privileged:
        aged.chmod(0)
    py_mv = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* && "${{@: -2:1}}" == "$HOME/aged/sub/file" ]]; then
  printf rival > "${{!#}}"
  rc=0
  "{sys.executable}" "$@" || rc=$?
  /usr/bin/mv "$HOME/aged/sub/file" "$HOME/aged/save"
  if [[ "$KILL_BEFORE_COMPACTION" == yes ]]; then kill -KILL "$CLEANER_TEST_PID"; fi
  exit "$rc"
fi
exec "{sys.executable}" "$@"
""")
    mv_mv = stub("mv", """
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == "$HOME/aged/sub/file" ]]; then
  printf rival > "${!#}"
  rc=0
  /usr/bin/mv "$@" || rc=$?
  /usr/bin/mv "$HOME/aged/sub/file" "$HOME/aged/save"
  if [[ "$KILL_BEFORE_COMPACTION" == yes ]]; then kill -KILL "$CLEANER_TEST_PID"; fi
  exit "$rc"
fi
exec /usr/bin/mv "$@"
""")
    try:
        run("--config", aged_cfg, "--trash", "--force", rc=1 if privileged else -signal.SIGKILL,
            MOCK_SUDO_UNLOCK_PATH=str(aged), KILL_BEFORE_COMPACTION="no" if privileged else "yes")
    finally:
        aged.chmod(0o700)
        py_mv.unlink()
        mv_mv.unlink()
    session, = base.iterdir()
    metadata = (session / "quarantine.meta").read_text()
    assert f"|{str(privileged).lower()}|" in metadata and metadata.endswith("|manual\n") == privileged
    assert (session / "0_Aged/sub/file").read_text() == "rival"
    saved = home / "saved-aged"
    aged.rename(saved)
    assert "manual inspection" in run("--restore", session.name, rc=1).stderr and not aged.exists()
    assert (saved / "save").read_text() == "aged original"
    run("--purge-sessions", session.name, "--force")
    saved.rename(aged)
    (aged / "save").rename(aged / "sub/file")

# Mount discovery for a selected completed-only session fails before its
# healthy sibling is touched, including when the healthy sibling sorts first.
base.mkdir(parents=True)
for name in ("first", "second"):
    d = base / name
    d.mkdir()
    (d / "payload").write_text(name)
    (d / "quarantine.meta").write_text(f"full|payload|{home}/{name}|{owner}\n")
mount = stub("realpath", """
if [[ "$1" == -m && "${!#}" == */quarantine/second ]]; then exit 1; fi
exec /usr/bin/realpath "$@"
""")
before = snapshot(base)
assert "cannot verify mount points" in run("--purge-sessions", "all", "--force", rc=1).stderr
assert snapshot(base) == before
mount.unlink()

# Fail the first session's mount or entry recheck after both passed preflight,
# or return a partial size for the second completed-only session in preflight.
for tool, failure in (
    ("realpath", '''if [[ "$1" == -m && "${!#}" == */quarantine/first ]]; then
  [[ ! -e "$TEST_ENV_DIR/checked-first" ]] || exit 1
  touch "$TEST_ENV_DIR/checked-first"
fi'''),
    ("find", '''if [[ "${2:-}" == */quarantine/first && "${!#}" == -print0 ]]; then exit 1; fi'''),
    ("du", '''if [[ "${!#}" == */quarantine/second ]]; then echo "4K partial"; exit 1; fi'''),
):
    probe = stub(tool, failure + f'\nexec /usr/bin/{tool} "$@"\n')
    run("--purge-sessions", "all", "--force", rc=1)
    assert snapshot(base) == before, tool
    probe.unlink()

# Force a real here-string redirection failure only in the indicated reader.
# A previous completed row supplies stale field values if the failed read is ignored.
meta = base / "second/quarantine.meta"
completed = meta.read_text()
(base / "second/partial").write_text("keep staged")
split_hook = work / "split-tmpdir"
split_hook.write_text('''set -T
trap 'if [[ ${FUNCNAME[0]:-} == "$FAIL_SPLIT_IN" ]]; then TMPDIR=/proc/self/fd; else TMPDIR=$TEST_ENV_DIR; fi' DEBUG
''')
for reader, flags in (
    ("index_pending_collisions", ("--force",)),
    ("quarantine_session_problem_count", ("--force",)),
    ("quarantine_unrecorded_entry_count", ("--force",)),
    ("print_session_contents", ("--force",)),
    ("_emit_session_targets_json", ("--dry-run", "--json")),
):
    # Even without the split failure, the counter must refuse ENAMETOOLONG.
    original = home / ("x" * 5000 if reader == "quarantine_session_problem_count" else "unprobed")
    meta.write_text(completed + full_row("partial", original, "x" * (96 * 1024)))
    before = snapshot(base)
    p = run("--purge-sessions", "all", *flags, rc=1, BASH_ENV=str(split_hook), FAIL_SPLIT_IN=reader)
    assert snapshot(base) == before, reader
    if "--json" in flags:
        assert not p.stdout
meta.write_text(completed)
(base / "second/partial").unlink()

blocked = home / "blocked-parent"
blocked.mkdir()
d = base / "staging-conflict"
d.mkdir()
(d / "payload").symlink_to(source)
(d / "quarantine.meta").write_text(full_row("payload", blocked / "original", "manual"))
stat = stub("stat", """
if [[ "${!#}" == "$HOME/blocked-parent/original" ]]; then echo 'stat: Permission denied' >&2; exit 1; fi
exec /usr/bin/stat "$@"
""")
assert "incomplete" in run("--purge-sessions", "all", "--force", rc=1).stderr
assert (d / "payload").is_symlink() and (base / "first/payload").read_text() == "first"
stat.unlink()
if os.geteuid() != 0:
    readonly = fixture("readonly", orig=blocked / "new/leaf")
    blocked.chmod(0o555)
    try:
        preview = json.loads(run("--purge-sessions", "readonly", "--dry-run", "--json").stdout)
        assert not preview["sessions"][0]["healthy"] and preview["corrupted_count"] == 1
        listing = json.loads(run("--list-sessions", "--json").stdout)
        assert next(s for s in listing["sessions"] if s["timestamp"] == "readonly")["problem_record_count"] == 1
        assert json.loads(run("--doctor", "--json").stdout)["quarantine"]["corrupted_count"] == 2
        assert "manual inspection" in run("--restore", "readonly", rc=1).stderr
        assert (readonly / "payload/data").read_text() == "staged" and not (blocked / "new").exists()
    finally:
        blocked.chmod(0o700)
    before = snapshot(readonly)
    readonly.chmod(0o555)
    try:
        listing = json.loads(run("--purge-sessions", readonly.name, "--dry-run", "--json").stdout)
        assert listing["sessions"][0]["problem_record_count"] == 1 and not listing["sessions"][0]["healthy"]
        assert "manual inspection" in run("--restore", readonly.name, rc=1).stderr
        assert snapshot(readonly) == before and not (blocked / "new").exists()
    finally:
        readonly.chmod(0o700)

# Root can bypass directory permissions, but both mount option sets must allow writes
# for both the destination parent and the staging session directory.
priv = fixture("privileged-mount", orig=blocked / "absent/leaf")
meta = priv / "quarantine.meta"
meta.write_text(meta.read_text().replace(f"|{owner}|", "|true|0|0|"))
before = snapshot(priv)
mountinfo = work / "mountinfo"
mountinfo_ro = work / "mountinfo-ro"
mount = stub("awk", """
if [[ "${!#}" == /proc/self/mountinfo ]]; then
  if [[ -n "${RO_MOUNT_DIR:-}" && "$(readlink /proc/self/fd/0 2>/dev/null || true)" == "$RO_MOUNT_DIR" ]]; then
    set -- "${@:1:$#-1}" "$TEST_ENV_DIR/mountinfo-ro"
  else
    set -- "${@:1:$#-1}" "$TEST_ENV_DIR/mountinfo"
  fi
fi
exec /usr/bin/awk "$@"
""")
def write_mountinfo(path, vfs, fs):
    rows = []
    for line in Path("/proc/self/mountinfo").read_text().splitlines():
        fields = line.split()
        fields[5], fields[-1] = vfs, fs
        rows.append(" ".join(fields))
    path.write_text("\n".join(rows) + "\n")
for vfs, fs in (("ro", "rw"), ("rw", "ro"), ("rw", "rw")):
    write_mountinfo(mountinfo, vfs, fs)
    inventory = json.loads(run("--purge-sessions", priv.name, "--dry-run", "--json").stdout)
    assert inventory["sessions"][0]["healthy"] == (vfs == fs == "rw"), inventory
    if vfs != fs:
        assert "manual inspection" in run("--restore", priv.name, rc=1).stderr
        assert snapshot(priv) == before and not (blocked / "absent").exists()
for vfs, fs in (("ro", "rw"), ("rw", "ro")):
    write_mountinfo(mountinfo_ro, vfs, fs)
    inventory = json.loads(run("--purge-sessions", priv.name, "--dry-run", "--json",
                               RO_MOUNT_DIR=str(priv)).stdout)
    assert not inventory["sessions"][0]["healthy"] and inventory["sessions"][0]["problem_record_count"] == 1, inventory
    listing = json.loads(run("--list-sessions", "--json", RO_MOUNT_DIR=str(priv)).stdout)
    assert next(s for s in listing["sessions"] if s["timestamp"] == priv.name)["problem_record_count"] == 1
    assert "manual inspection" in run("--restore", priv.name, rc=1, RO_MOUNT_DIR=str(priv)).stderr
    assert snapshot(priv) == before and not (blocked / "absent").exists()
# 9-field empty-source mountinfo entries (kernel show_mountinfo with empty source)
# must yield exact writable/read-only verdicts, while empty, truncated, separator-less,
# or non-absolute mountinfo lines must remain inconclusive (fail closed).
def write_mountinfo_rows(path, transform):
    rows = []
    for line in Path("/proc/self/mountinfo").read_text().splitlines():
        fields = line.split()
        sep = fields.index("-")
        fstype = fields[sep + 1]
        rows.append(transform(fields, fstype))
    path.write_text("\n".join(rows) + ("\n" if rows else ""))
for vfs, fs in (("ro", "rw"), ("rw", "ro"), ("rw", "rw")):
    write_mountinfo_rows(
        mountinfo,
        lambda f, fst, v=vfs, s=fs: f"{f[0]} {f[1]} {f[2]} {f[3]} {f[4]} {v},relatime - {fst}  {s},nosuid,nodev",
    )
    inventory = json.loads(run("--purge-sessions", priv.name, "--dry-run", "--json").stdout)
    assert inventory["sessions"][0]["healthy"] == (vfs == fs == "rw"), inventory
    assert inventory["sessions"][0]["problem_record_count"] == (0 if vfs == fs == "rw" else 1), inventory
    if vfs != fs:
        assert "manual inspection" in run("--restore", priv.name, rc=1).stderr
        assert snapshot(priv) == before and not (blocked / "absent").exists()
for vfs, fs in (("ro", "rw"), ("rw", "ro")):
    write_mountinfo_rows(
        mountinfo_ro,
        lambda f, fst, v=vfs, s=fs: f"{f[0]} {f[1]} {f[2]} {f[3]} {f[4]} {v},relatime - {fst}  {s},nosuid,nodev",
    )
    inventory = json.loads(run("--purge-sessions", priv.name, "--dry-run", "--json",
                               RO_MOUNT_DIR=str(priv)).stdout)
    assert not inventory["sessions"][0]["healthy"] and inventory["sessions"][0]["problem_record_count"] == 1, inventory
    assert "manual inspection" in run("--restore", priv.name, rc=1, RO_MOUNT_DIR=str(priv)).stderr
    assert snapshot(priv) == before and not (blocked / "absent").exists()
write_mountinfo_rows(
    mountinfo_ro,
    lambda f, fst: f"{f[0]} {f[1]} {f[2]} {f[3]} {f[4]} rw,relatime shared:1 - {fst}  rw,nosuid,nodev",
)
inventory = json.loads(run("--purge-sessions", priv.name, "--dry-run", "--json",
                           RO_MOUNT_DIR=str(priv)).stdout)
assert inventory["sessions"][0]["healthy"] and inventory["sessions"][0]["problem_record_count"] == 0, inventory
bad_mountinfo_cases = (
    ("empty", None),
    ("truncated-8-fstype", lambda f, fst: f"{f[0]} {f[1]} {f[2]} {f[3]} {f[4]} rw - {fst}"),
    ("truncated-8-rw", lambda f, fst: f"{f[0]} {f[1]} {f[2]} {f[3]} {f[4]} rw - rw"),
    ("truncated-opt-9", lambda f, fst: f"{f[0]} {f[1]} {f[2]} {f[3]} {f[4]} rw shared:1 - rw"),
    ("no-sep-9", lambda f, fst: f"{f[0]} {f[1]} {f[2]} {f[3]} {f[4]} rw {fst} none rw"),
    ("no-sep-10", lambda f, fst: f"{f[0]} {f[1]} {f[2]} {f[3]} {f[4]} rw shared:1 {fst} none rw"),
    ("early-sep", lambda f, fst: f"{f[0]} {f[1]} {f[2]} {f[3]} {f[4]} - {fst} none rw"),
    ("rel-mount", lambda f, fst: f"{f[0]} {f[1]} {f[2]} {f[3]} {f[4].lstrip('/') or 'rel'} rw - {fst}  rw"),
)
for bad_name, bad_transform in bad_mountinfo_cases:
    if bad_transform is None:
        mountinfo_ro.write_text("")
    else:
        write_mountinfo_rows(mountinfo_ro, bad_transform)
    p_bad = run("--purge-sessions", priv.name, "--dry-run", "--json", rc=1, RO_MOUNT_DIR=str(priv))
    assert "incomplete" in p_bad.stderr, (bad_name, p_bad)
    listing = json.loads(run("--list-sessions", "--json", RO_MOUNT_DIR=str(priv)).stdout)
    assert next(s for s in listing["sessions"] if s["timestamp"] == priv.name)["problem_record_count"] == 1, bad_name
    assert "manual inspection" in run("--restore", priv.name, rc=1, RO_MOUNT_DIR=str(priv)).stderr, bad_name
    assert snapshot(priv) == before and not (blocked / "absent").exists(), bad_name
mount.unlink()
run("--purge-sessions", "all", "--force")

# Try a selective restore while cleanup holds the lock using its zero-wait
# fallback. Both backends must contend for the very same kernel lock.
missing_flock = work / "hide-flock"
missing_flock.write_text('''command() {
  if [[ ( "$*" == "-v flock" && ${HIDE_FLOCK:-yes} == yes ) || ( "$*" == "-v python3" && ${HIDE_PYTHON:-} == yes ) ]]; then return 1; fi
  builtin command "$@"
}
if [[ ${HIDE_PYTHON:-} == yes ]]; then python3() { return 127; }; fi
''')
policy_cfg = work / "policy.conf"
policy_cfg.write_text(f"safe|Interrupted|{source}|quarantine policy|0|||quarantine\n")
assert "require flock or Python" in run("--config", policy_cfg, "--force", rc=1,
                                        BASH_ENV=str(missing_flock), HIDE_PYTHON="yes").stderr
assert not base.exists() and source.read_text() == "recover me"
policy_cfg.write_text(policy_cfg.read_text() + f"safe|Permanent|{home}/perm*|ordinary|0||\n")
permanent = home / "permanent"
permanent.mkdir()
(permanent / "leaf").write_text("remove selected")
run("--config", policy_cfg, "--force", "--only-target", "Perm", BASH_ENV=str(missing_flock), HIDE_PYTHON="yes")
assert not permanent.exists() and not base.exists() and source.read_text() == "recover me"
permanent.mkdir()
(permanent / "leaf").write_text("remove by path")
assert "require flock or Python" in run("--config", policy_cfg, "--force", "--only-path", source, rc=1,
                                        BASH_ENV=str(missing_flock), HIDE_PYTHON="yes").stderr
assert "require flock or Python" in run("--config", policy_cfg, "--trash", "--force", "--only-path", permanent, rc=1,
                                        BASH_ENV=str(missing_flock), HIDE_PYTHON="yes").stderr
assert not base.exists() and source.read_text() == "recover me" and permanent.exists()
run("--config", policy_cfg, "--force", "--only-path", permanent, BASH_ENV=str(missing_flock), HIDE_PYTHON="yes")
assert not permanent.exists() and not base.exists() and source.read_text() == "recover me"

# B.1: When flock is missing and python3 IS available, take the Python lock
# whenever CFG_SELECTED_QUARANTINE is true, before any --only-path narrowing.
permanent.mkdir()
(permanent / "leaf").write_text("keep under busy lock")
lock_file = home / ".cache/linux-cleaner/cleaner.lock"
lock_file.parent.mkdir(parents=True, exist_ok=True)
with lock_file.open("a") as lock_fh:
    fcntl.flock(lock_fh, fcntl.LOCK_EX | fcntl.LOCK_NB)
    p_b1 = run("--config", policy_cfg, "--force", "--only-path", permanent, rc=1,
               BASH_ENV=str(missing_flock), HIDE_PYTHON="")
    assert "another linux-cleaner run" in p_b1.stderr and permanent.exists(), p_b1

# B.2: Incomplete wildcard discovery (empty src record) in cfg_selected_quarantine_for_only_path
# fails closed and treats quarantine as selected when both flock and python3 are missing.
inc_root = home / "inc-wild"
(inc_root / "sub").mkdir(parents=True)
inc_cfg = work / "inc-wild.conf"
inc_cfg.write_text(
    f"safe|HiddenQ|{inc_root}/*/cache|wildcard quarantine|0|||quarantine\n"
    f"safe|Permanent|{permanent}|ordinary|0||\n"
)
find_fail = stub("find", f"""
if [[ "${{1:-}}" == "{inc_root}" ]]; then exit 1; fi
exec /usr/bin/find "$@"
""")
try:
    p_b2 = run("--config", inc_cfg, "--force", "--only-path", permanent, rc=1,
               BASH_ENV=str(missing_flock), HIDE_PYTHON="yes")
    assert "require flock or Python" in p_b2.stderr and permanent.exists(), p_b2
finally:
    find_fail.unlink()

# B.3: Fail-closed lock invariant before planning a quarantine disposition,
# creating a quarantine session, or writing quarantine.meta.
only_dir = home / "b3-only"
only_dir.mkdir()
late_q = only_dir / "late_q"
b3_perm = only_dir / "perm"
b3_perm.mkdir()
(b3_perm / "f").write_text("keep")
b3_cfg = work / "b3.conf"
b3_cfg.write_text(
    f"safe|LateQ|{late_q}|appears after pre-lock narrowing|0|||quarantine\n"
    f"safe|B3Perm|{b3_perm}|ordinary|0||\n"
)
late_hook = work / "late-q-hook"
late_hook.write_text(missing_flock.read_text() + f'''
set -T
trap 'if [[ ${{FUNCNAME[0]:-}} == collect_protected_paths && ! -e "{late_q}" ]]; then
  mkdir -p "{late_q}" && printf late > "{late_q}/data"; fi' DEBUG
''')
p_b3_plan = run("--config", b3_cfg, "--force", "--only-path", only_dir, rc=1,
                BASH_ENV=str(late_hook), HIDE_PYTHON="yes")
assert "require flock or Python" in p_b3_plan.stderr and not base.exists(), p_b3_plan
assert (late_q / "data").read_text() == "late" and (b3_perm / "f").read_text() == "keep"

# Even if lock state were bypassed before session creation or stage/write metadata, fail closed.
for fn_name in ("quarantine_has_room", "stage_quarantine_mapping", "write_quarantine_metadata"):
    drop_lock_hook = work / f"drop-lock-{fn_name}"
    drop_lock_hook.write_text(f'''set -T
trap 'if [[ ${{FUNCNAME[0]:-}} == {fn_name} ]]; then CLEANER_LOCK_HELD=false; fi' DEBUG
''')
    p_b3_fn = run("--config", policy_cfg, "--force", "--only-target-exact", "Interrupted", rc=1,
                  BASH_ENV=str(drop_lock_hook))
    assert "require flock or Python" in p_b3_fn.stderr, (fn_name, p_b3_fn)
    if fn_name == "quarantine_has_room":
        assert not base.exists() and source.read_text() == "recover me"
    elif fn_name == "stage_quarantine_mapping":
        assert source.read_text() == "recover me"
        for s in list(base.iterdir()) if base.exists() else []:
            assert not (s / "quarantine.meta").exists()
            s.rmdir()
        if base.exists():
            base.rmdir()
    else:
        # write_quarantine_metadata failed at compaction; pending row stayed synced and restorable.
        run("--restore", "latest")
        assert source.read_text() == "recover me" and not base.exists()
run("--config", policy_cfg, "--force", "--only-path", permanent, BASH_ENV=str(missing_flock), HIDE_PYTHON="yes")
assert not permanent.exists() and not base.exists() and source.read_text() == "recover me"
second.write_text("second copy")
cfg.write_text(cfg.read_text() + f"safe|Second|{second}|second target|0||\n")
py_mv = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* && "${{@: -2:1}}" == "$HOME/second" ]]; then
  for mode in native fallback; do
    [[ "$mode" == fallback ]] || unset BASH_ENV
    [[ "$mode" == native ]] || export BASH_ENV="$TEST_ENV_DIR/hide-flock"
    rc=0
    "$TEST_CLEANER" --restore latest --only-exact "$HOME/interrupted" > "$TEST_ENV_DIR/$mode.log" 2>&1 || rc=$?
    [[ $rc == 1 ]] && grep -q 'another linux-cleaner run' "$TEST_ENV_DIR/$mode.log" || exit 1
  done
fi
exec "{sys.executable}" "$@"
""")
mv_mv = stub("mv", """
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == "$HOME/second" ]]; then
  for mode in native fallback; do
    [[ "$mode" == fallback ]] || unset BASH_ENV
    [[ "$mode" == native ]] || export BASH_ENV="$TEST_ENV_DIR/hide-flock"
    rc=0
    "$TEST_CLEANER" --restore latest --only-exact "$HOME/interrupted" > "$TEST_ENV_DIR/$mode.log" 2>&1 || rc=$?
    [[ $rc == 1 ]] && grep -q 'another linux-cleaner run' "$TEST_ENV_DIR/$mode.log" || exit 1
  done
fi
exec /usr/bin/mv "$@"
""")
run("--config", cfg, "--trash", "--force", BASH_ENV=str(missing_flock), TEST_CLEANER=cleaner)
py_mv.unlink()
mv_mv.unlink()
session, = base.iterdir()
run("--restore", "latest", "--only-exact", source, BASH_ENV=str(missing_flock))
assert source.read_text() == "recover me" and (session / "1_Second").read_text() == "second copy"
assert (session / "quarantine.meta").read_text() == f"full|1_Second|{second}|{owner}\n"
run("--restore", "latest", BASH_ENV=str(missing_flock), HIDE_FLOCK="no", HIDE_PYTHON="yes")
assert second.read_text() == "second copy"

# Append siblings after the initial snapshot and again after the aged
# checkpoint. Each publication must retain the rows already on disk.
d = base / "checkpoint"
(d / "payload").mkdir(parents=True)
(d / "payload/file").write_text("aged leaf")
dest = home / "checkpoint-dest"
(d / "quarantine.meta").write_text(f"aged|payload|{dest}|{owner}\n")
py_mv = stub("python3", f"""
"{sys.executable}" "$@"
meta="$HOME/.cache/linux-cleaner/quarantine/checkpoint/quarantine.meta"
if [[ "$*" == *"# payload-move-noreplace"* && "${{@: -2:1}}" == */checkpoint/payload/file ]]; then
  printf '%s\\n' "$ROW_B" >> "$meta"
elif [[ "${{!#}}" == "$meta" ]] && grep -q '^aged-restored|' "$meta"; then
  cp -- "$meta" "$TEST_ENV_DIR/checkpoint"
  printf '%s\\n' "$ROW_C" >> "$meta"
fi
""")
mv = stub("mv", """
/usr/bin/mv "$@"
meta="$HOME/.cache/linux-cleaner/quarantine/checkpoint/quarantine.meta"
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == */checkpoint/payload/file ]]; then
  printf '%s\\n' "$ROW_B" >> "$meta"
elif [[ "${!#}" == "$meta" ]] && grep -q '^aged-restored|' "$meta"; then
  cp -- "$meta" "$TEST_ENV_DIR/checkpoint"
  printf '%s\n' "$ROW_C" >> "$meta"
fi
""")
b = full_row("payload", home / "b", "manual")
c = full_row("c", home / "c", "manual")
run("--restore", "checkpoint", "--only-exact", dest, ROW_B=b.rstrip(), ROW_C=c.rstrip())
py_mv.unlink()
mv.unlink()
assert (work / "checkpoint").read_text() == f"aged-restored|payload|{dest}|{owner}\n" + b
assert (d / "quarantine.meta").read_text() == b + c and (dest / "file").read_text() == "aged leaf"

# C.1 & C.2: Signals during compaction or print_result_report after the final target.
signal_hook = work / "report-signal"
signal_hook.write_text('''set -T
trap 'if [[ ( ${FUNCNAME[0]:-} == compact_quarantine_metadata || ${FUNCNAME[0]:-} == print_result_report ) && ! -e "$TEST_ENV_DIR/report-entered" ]]; then
  echo "${FUNCNAME[0]}" > "$TEST_ENV_DIR/report-entered"; kill -s "${TEST_SIGNAL:-TERM}" "$$"; fi' DEBUG
''')
notify_log = work / "sig-notify.log"
notify_stub = stub("notify-send", f"""
printf '%s\\n---\\n' "$*" >> "{notify_log}"
""")
metrics_file = work / "sig-metrics.prom"
op_log = home / "sig-op.log"
report = Path(env["XDG_STATE_HOME"]) / "linux-cleaner/last-report.txt"

def run_with_journal(*args, rc=0, stdin_text=None, **settings):
    err_path = work / "journal-stderr.log"
    err_path.write_text("")
    st = os.stat(err_path)
    jstream = f"{st.st_dev}:{st.st_ino}"
    cmd = ["bash", "-c", 'export CLEANER_TEST_PID=$$; exec "$@"', "_", cleaner, *args]
    with err_path.open("wb") as ef:
        p = subprocess.run(cmd, env=env | {"JOURNAL_STREAM": jstream} | settings, input=stdin_text,
                           stdout=subprocess.PIPE, stderr=ef, text=True, timeout=30)
    err_text = err_path.read_text()
    assert p.returncode == rc, (args, p.returncode, p.stdout, err_text)
    return p.stdout, err_text

# C.1a: SIGTERM during compact_quarantine_metadata is deferred until compaction publishes,
# then runs full interruption handling with "after all targets finished".
notify_log.write_text("")
op_log.unlink(missing_ok=True)
metrics_file.unlink(missing_ok=True)
out_c1, err_c1 = run_with_journal(
    "--config", cfg, "--trash", "--force", "--notify", "--log", op_log,
    rc=143, BASH_ENV=str(signal_hook), LINUX_CLEANER_METRICS_FILE=str(metrics_file),
)
assert (work / "report-entered").read_text().strip() == "compact_quarantine_metadata"
assert "Interrupted: SIGTERM after all targets finished" in out_c1 and "before all targets finished" not in out_c1, out_c1
assert "Interrupted: SIGTERM after all targets finished" in report.read_text(), report.read_text()
assert "linux_cleaner_last_run_success 0" in metrics_file.read_text(), metrics_file.read_text()
assert "<3>linux-cleaner: Cleanup interrupted: SIGTERM after all targets finished." in err_c1, err_c1
assert "--urgency=critical" in notify_log.read_text() and "Interrupted: SIGTERM after all targets finished" in notify_log.read_text()
assert "outcome=interrupted" in op_log.read_text() and "signal=SIGTERM" in op_log.read_text(), op_log.read_text()
compacted, = [s for s in base.iterdir() if s.name != "checkpoint"]
assert not list(base.glob(".restore-meta.*")), list(base.glob(".restore-meta.*"))
meta_text = (compacted / "quarantine.meta").read_text()
assert "pending-" not in meta_text and f"full|0_Interrupted|{source}|{owner}\n" in meta_text, meta_text
run("--restore", compacted.name)
assert source.read_text() == "recover me" and second.read_text() == "second copy"

# C.1b: Signal interrupting sync during compaction removes temporary file, preserves synced
# pending rows, and records failure across report/metrics/journal/notify/log.
notify_log.write_text("")
op_log.unlink(missing_ok=True)
metrics_file.unlink(missing_ok=True)
sync_int = stub("sync", """
if [[ "${!#}" == */.restore-meta.* ]]; then
  kill -TERM "$CLEANER_TEST_PID"
  exit 143
fi
exec /usr/bin/sync "$@"
""")
try:
    out_c1b, err_c1b = run_with_journal(
        "--config", cfg, "--trash", "--force", "--notify", "--log", op_log,
        rc=143, LINUX_CLEANER_METRICS_FILE=str(metrics_file),
    )
finally:
    sync_int.unlink()
assert "Interrupted: SIGTERM after all targets finished" in out_c1b and "before all targets finished" not in out_c1b, out_c1b
assert "Result: incomplete (quarantine metadata)" in report.read_text() and "Interrupted: SIGTERM after all targets finished" in report.read_text()
assert "linux_cleaner_last_run_success 0" in metrics_file.read_text()
assert "<3>linux-cleaner: Cleanup interrupted: SIGTERM after all targets finished." in err_c1b, err_c1b
assert "--urgency=critical" in notify_log.read_text()
assert "outcome=interrupted" in op_log.read_text() and "signal=SIGTERM" in op_log.read_text()
assert not list(base.glob(".restore-meta.*")), list(base.glob(".restore-meta.*"))
compacted_b, = [s for s in base.iterdir() if s.name != "checkpoint"]
assert "pending-full|0_Interrupted|" in (compacted_b / "quarantine.meta").read_text()
run("--restore", compacted_b.name)
assert source.read_text() == "recover me" and second.read_text() == "second copy"

# C.2a: SIGTERM during print_result_report records failure across report/metrics/journal/notify/log.
(work / "report-entered").unlink()
notify_log.write_text("")
op_log.unlink(missing_ok=True)
metrics_file.unlink(missing_ok=True)
out_c2, err_c2 = run_with_journal(
    "--config", cfg, "--force", "--notify", "--log", op_log,
    rc=143, BASH_ENV=str(signal_hook), LINUX_CLEANER_METRICS_FILE=str(metrics_file),
)
assert (work / "report-entered").read_text().strip() == "print_result_report" and not source.exists() and not second.exists()
assert "Interrupted: SIGTERM after all targets finished" in out_c2 and "before all targets finished" not in out_c2, out_c2
assert "Interrupted: SIGTERM after all targets finished" in report.read_text()
assert "linux_cleaner_last_run_success 0" in metrics_file.read_text()
assert "<3>linux-cleaner: Cleanup interrupted: SIGTERM after all targets finished." in err_c2, err_c2
assert "--urgency=critical" in notify_log.read_text() and "Interrupted: SIGTERM after all targets finished" in notify_log.read_text()
assert "outcome=interrupted" in op_log.read_text() and "signal=SIGTERM" in op_log.read_text()

# C.2b: Even an untrapped signal (SIGUSR1) during print_result_report (where Bash invokes EXIT
# with $? == 0) must make notify_failed_exit record failure metrics, journal error line, and --notify.
source.write_text("recover me")
second.write_text("second copy")
(work / "report-entered").unlink()
notify_log.write_text("")
metrics_file.unlink(missing_ok=True)
out_c2u, err_c2u = run_with_journal(
    "--config", cfg, "--force", "--notify",
    rc=-signal.SIGUSR1, BASH_ENV=str(signal_hook), TEST_SIGNAL="USR1",
    LINUX_CLEANER_METRICS_FILE=str(metrics_file),
)
assert (work / "report-entered").read_text().strip() == "print_result_report"
assert "linux_cleaner_last_run_success 0" in metrics_file.read_text(), metrics_file.read_text()
assert "<3>linux-cleaner: Cleanup stopped by signal before finishing." in err_c2u, err_c2u
assert "--urgency=critical" in notify_log.read_text() and "stopped by signal" in notify_log.read_text(), notify_log.read_text()
# C.3: every successful exit of a real cleanup without quarantine stays a success once failure
# metrics are armed: no journal error line, no critical notification, success metrics.
ok_target = home / "ok_exit_target"
ok_cfg = work / "ok_exit.conf"
ok_cfg.write_text(f"safe|Ok Exit|{ok_target}|successful exit fixture|0||\n")
for ok_name, ok_args, ok_input, ok_fill in (
    ("delete", ["--force"], None, True),
    ("json", ["--force", "--json"], None, True),
    ("min-reclaim", ["--force", "--min-reclaim", "1G"], None, True),
    ("max-reclaim", ["--force", "--max-reclaim", "1"], None, True),
    ("min-free", ["--force", "--min-free", "1"], None, True),
    ("nothing-to-clean", ["--force"], None, False),
    ("declined", [], "n\n", True),
):
    shutil.rmtree(ok_target, ignore_errors=True)
    if ok_fill:
        ok_target.mkdir()
        (ok_target / "f").write_text("x" * 4096)
    notify_log.write_text("")
    metrics_file.unlink(missing_ok=True)
    out_ok, err_ok = run_with_journal(
        "--config", ok_cfg, "--clean", "--notify", *ok_args, stdin_text=ok_input,
        LINUX_CLEANER_METRICS_FILE=str(metrics_file),
    )
    assert "<3>linux-cleaner:" not in err_ok and "stopped" not in err_ok, (ok_name, err_ok)
    assert "--urgency=critical" not in notify_log.read_text(), (ok_name, notify_log.read_text())
    assert not metrics_file.exists() or "linux_cleaner_last_run_success 0" not in metrics_file.read_text(), (
        ok_name, metrics_file.read_text())
    if ok_name in ("delete", "json"):
        assert not (ok_target / "f").exists() and "linux_cleaner_last_run_success 1" in metrics_file.read_text(), (
            ok_name, metrics_file.read_text() if metrics_file.exists() else None)
    elif ok_fill:
        assert (ok_target / "f").exists(), ok_name
shutil.rmtree(ok_target, ignore_errors=True)
notify_stub.unlink()

# A.1, A.2, A.3: TMOUT startup unsetting, interactive prompt timeout, and fail-closed slow reads.
# A.1: Writable TMOUT is unset at startup so slow internal reads succeed.
tm_sess = base / "2026-01-01_00-00-01"
tm_sess.mkdir(parents=True)
(tm_sess / "p").write_text("ok")
(tm_sess / "quarantine.meta").write_text(f"full|p|{home}/tm-orig|{owner}\n")
tm_sess2 = base / "2026-01-01_00-00-02"
tm_sess2.mkdir(parents=True)
(tm_sess2 / "p").write_text("ok2")
(tm_sess2 / "quarantine.meta").write_text(f"full|p|{home}/tm-orig2|{owner}\n")
slow_stat = stub("stat", """
if [[ "${1:-}" == "--printf" ]]; then sleep 0.15; fi
exec /usr/bin/stat "$@"
""")
try:
    p_a1 = run("--purge-sessions", "keep-latest:1", "--dry-run", TMOUT="0.05")
    assert tm_sess.name in p_a1.stdout, p_a1.stdout
finally:
    slow_stat.unlink()

# A.2: Interactive confirmation prompts honor positive CALLER_TMOUT and count timeout as "no".
# The "y" arrives only after the timeout: earlier typeahead is discarded before each prompt,
# so it could not tell a timed-out prompt from an empty reply. TMOUT=0 does not pass -t 0.
import time
def run_slow_stdin(args, reply, tmout, delay, rc=0):
    # Send the reply only after the y/N prompt is on screen, plus `delay` seconds.
    p = subprocess.Popen([cleaner, *args], env=env | {"TMOUT": tmout}, stdin=subprocess.PIPE,
                         stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    seen = b""
    while b"[y/N]: " not in seen:
        chunk = os.read(p.stdout.fileno(), 4096)
        assert chunk, (args, seen)
        seen += chunk
    time.sleep(delay)
    try:
        p.stdin.write(reply.encode())
        p.stdin.close()
    except BrokenPipeError:
        pass
    rest, err = p.communicate(timeout=30)
    out = (seen + rest).decode()
    assert p.returncode == rc, (args, tmout, p.returncode, out, err)
    return subprocess.CompletedProcess(args, p.returncode, out, err.decode())

a2_file = home / "a2-target"
a2_file.write_text("keep me")
a2_danger = home / "a2-danger"
a2_danger.write_text("keep danger")
a2_cfg = work / "a2.conf"
a2_cfg.write_text(
    f"safe|A2 Safe|{a2_file}|safe target|0||\n"
    f"danger|A2 Danger|{a2_danger}|danger target|0||\n"
)
# Permanent cleanup y/N prompt times out and leaves target intact (even with partial "y").
p_a2_clean = run_slow_stdin(["--config", str(a2_cfg), "--clean"], "y\n", "0.05", 0.4)
assert "Cleanup aborted." in p_a2_clean.stdout and a2_file.exists(), p_a2_clean
# Danger prompt times out and skips danger target.
p_a2_danger = run_slow_stdin(["--config", str(a2_cfg), "--clean", "--force", "--risk", "danger", "--only-target-exact", "A2 Danger"],
                             "y\n", "0.05", 0.4)
assert "Skipping A2 Danger" in p_a2_danger.stdout and a2_danger.exists(), p_a2_danger
# Interactive -i prompt times out and skips target.
p_a2_int = run_slow_stdin(["--config", str(a2_cfg), "--interactive", "--only-target-exact", "A2 Safe"],
                          "y\n", "0.05", 0.4)
assert "Skipping A2 Safe" in p_a2_int.stdout and a2_file.exists(), p_a2_int
# Purge confirmation prompt times out and leaves session intact.
p_a2_purge = run_slow_stdin(["--purge-sessions", tm_sess2.name], "y\n", "0.05", 0.4)
assert "Aborted. No sessions were purged." in p_a2_purge.stdout and tm_sess2.exists(), p_a2_purge
# TMOUT=0 is not positive -> waits for delayed "y\n" and proceeds.
p_a2_zero = run_slow_stdin(["--config", str(a2_cfg), "--clean", "--only-target-exact", "A2 Safe"],
                           "y\n", "0", 0.2)
assert not a2_file.exists(), p_a2_zero
# A positive TMOUT below one microsecond must not turn the prompt into a poll (read -t 0).
a2_file.write_text("keep me")
p_a2_tiny = run_slow_stdin(["--config", str(a2_cfg), "--clean", "--only-target-exact", "A2 Safe"],
                           "y\n", "0.0000001", 0.2)
assert not a2_file.exists(), p_a2_tiny

# A.3: Readonly TMOUT read timeout (> 128) fails closed in every internal pipe/process-substitution loop.
ro_short_tmout = work / "ro-short-tmout"
ro_short_tmout.write_text("readonly TMOUT=0.05\n")

# A.3a: read_expanded_config_row / _expand_glob_walk (both single and shared ** prefix)
a3_wild = home / "a3-wild"
(a3_wild / "d1/cache").mkdir(parents=True)
(a3_wild / "d1/cache/f").write_text("x")
a3_wcfg = work / "a3-wild.conf"
a3_wcfg.write_text(
    f"safe|A3 Wild|{a3_wild}/*/cache|wildcard|0||\n"
    f"safe|A3 Deep1|{a3_wild}/**/cache|deep1|0||\n"
    f"safe|A3 Deep2|{a3_wild}/**/other|deep2|0||\n"
)
slow_find = stub("find", f"""
if [[ "${{1:-}}" == "{a3_wild}" ]]; then sleep 0.15; fi
exec /usr/bin/find "$@"
""")
try:
    p_a3_lt = run("--config", a3_wcfg, "--list-targets", rc=1, BASH_ENV=str(ro_short_tmout))
    p_a3_dr = run("--config", a3_wcfg, "--dry-run", rc=1, BASH_ENV=str(ro_short_tmout))
    assert "Error:" in p_a3_lt.stderr and "Error:" in p_a3_dr.stderr
finally:
    slow_find.unlink()

# A.3b: sorted_quarantine_session_paths (sleep without writing again so pipefail alone cannot mask timeout)
slow_stat = stub("stat", """
if [[ "${1:-}" == "--printf" ]]; then /usr/bin/stat "$1" "$2" "$3" "$4"; sleep 2; exit 0; fi
exec /usr/bin/stat "$@"
""")
try:
    p_a3_sess = run("--purge-sessions", "keep-latest:1", "--dry-run", rc=1, BASH_ENV=str(ro_short_tmout))
    assert "Failed to enumerate quarantine sessions" in p_a3_sess.stderr, p_a3_sess
finally:
    slow_stat.unlink()

# A.3c: aged quarantine find loop
a3_aged = home / "a3-aged"
a3_aged.mkdir()
for fn in ("f1", "f2"):
    (a3_aged / fn).write_text(fn)
    os.utime(a3_aged / fn, (1, 1))
a3_acfg = work / "a3-aged.conf"
a3_acfg.write_text(f"safe|A3 Aged|{a3_aged}|aged|5||\n")
slow_find = stub("find", f"""
if [[ "${{1:-}}" == "{a3_aged}" && "$*" == *-print0* ]]; then
  printf '%s\\0' "{a3_aged}/f1"
  sleep 2
  printf '%s\\0' "{a3_aged}/f2"
  exit 0
fi
exec /usr/bin/find "$@"
""")
try:
    p_a3_aq = run("--config", a3_acfg, "--trash", "--force", rc=1, BASH_ENV=str(ro_short_tmout))
finally:
    slow_find.unlink()
aq_sess, = [s for s in base.iterdir() if s.name not in ("checkpoint", tm_sess.name, tm_sess2.name)]
assert "pending-aged|0_A3_Aged|" in (aq_sess / "quarantine.meta").read_text() and "|manual" in (aq_sess / "quarantine.meta").read_text()
run("--purge-sessions", aq_sess.name, "--force")

# A.3d: aged restore preview and aged restore find loops
a3_rsess = base / "2026-01-01_00-00-03"
(a3_rsess / "0_Aged").mkdir(parents=True)
(a3_rsess / "0_Aged/f1").write_text("one")
(a3_rsess / "0_Aged/f2").write_text("two")
a3_rdest = home / "a3-rdest"
(a3_rsess / "quarantine.meta").write_text(f"aged|0_Aged|{a3_rdest}|{owner}\n")
slow_find = stub("find", f"""
if [[ "${{1:-}}" == "{a3_rsess}/0_Aged" && "$*" == *-print0* ]]; then sleep 0.15; fi
exec /usr/bin/find "$@"
""")
try:
    p_a3_rprev = run("--restore", a3_rsess.name, "--dry-run", rc=1, BASH_ENV=str(ro_short_tmout))
    assert "TMOUT" in p_a3_rprev.stderr, p_a3_rprev
    p_a3_rreal = run("--restore", a3_rsess.name, rc=1, BASH_ENV=str(ro_short_tmout))
    assert a3_rsess.exists() and (a3_rsess / "0_Aged/f1").exists(), p_a3_rreal
finally:
    slow_find.unlink()

# A.3e: sum_du0_records fails closed instead of reporting a partial/zero sum (no SIGPIPE).
(a3_aged / "f3").write_text("three")
os.utime(a3_aged / "f3", (1, 1))
slow_du = stub("du", f"""
if [[ "$*" == *-0* && "$*" == *"{a3_aged}"* ]]; then printf '5\\t{a3_aged}/f3\\0'; sleep 2; exit 0; fi
exec /usr/bin/du "$@"
""")
try:
    p_a3_du = json.loads(run("--config", a3_acfg, "--dry-run", "--json", BASH_ENV=str(ro_short_tmout)).stdout)
    assert p_a3_du["targets"][0]["status"] == "skipped" and "incomplete size scan" in p_a3_du["targets"][0]["reason"], p_a3_du
finally:
    slow_du.unlink()

# A.3f: _collect_config_lines_walk and read_systemd_env_file fail closed on slow cat (no SIGPIPE).
a3_env_file = work / "a3.env"
a3_env_file.write_text("LINUX_CLEANER_QUIET=1\n")
slow_cat = stub("cat", f"""
if [[ "${{!#}}" == "{a3_acfg}" || "${{!#}}" == "{a3_env_file}" ]]; then sleep 0.15; exit 0; fi
exec /usr/bin/cat "$@"
""")
try:
    run("--config", a3_acfg, "--check-config", rc=1, BASH_ENV=str(ro_short_tmout))
    run("--env-file", a3_env_file, "--config", a3_acfg, "--check-config", rc=1, BASH_ENV=str(ro_short_tmout))
finally:
    slow_cat.unlink()
PENDING

# --list-sessions and --doctor audit session recoverability read-only: a missing
# payload, a malformed or unknown-type record, or missing metadata beside payload
# marks a session corrupted, while an already-restored full record, an
# aged-restored checkpoint, and an empty session stay healthy.
echo -e "\n${BOLD}Test Case: Quarantine Session Integrity Audit${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" <<'PY'; then
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

cleaner = sys.argv[1]
root = Path(tempfile.mkdtemp(prefix="test_q_integrity_"))
try:
    home = root / "home"
    cfg_dir = home / ".config" / "linux-cleaner"
    cfg_dir.mkdir(parents=True)
    cfg = cfg_dir / "cleaner.conf"
    dummy = home / "dummy"
    dummy.mkdir()
    cfg.write_text(f"safe|Dummy|{dummy}|dummy desc|0||\n", encoding="utf-8")
    env = {"HOME": str(home), "PATH": os.environ["PATH"], "TMPDIR": os.environ.get("TMPDIR", "/tmp"), "NO_COLOR": "1"}
    uid, gid = os.getuid(), os.getgid()
    q_base = home / ".cache" / "linux-cleaner" / "quarantine"

    def run(*args):
        return subprocess.run([cleaner, "--config", str(cfg), *args], env=env,
                              capture_output=True, text=True, check=False, timeout=30)

    def make(name, records, payloads=()):
        sess = q_base / name
        sess.mkdir(parents=True)
        for rel in payloads:
            (sess / rel).mkdir(parents=True, exist_ok=True)
            (sess / rel / "f").write_text("data\n", encoding="utf-8")
        if records is not None:
            (sess / "quarantine.meta").write_text("".join(r + "\n" for r in records), encoding="utf-8")
        return sess

    def snapshot():
        out = {}
        for p in [q_base, *q_base.rglob("*")]:
            st = p.lstat()
            out[str(p)] = (st.st_mode, st.st_size, st.st_mtime_ns,
                           hashlib.sha256(p.read_bytes()).hexdigest() if p.is_file() else None)
        return out

    def rec(kind, rel, orig, sudo="false"):
        return f"{kind}|{rel}|{orig}|{sudo}|{uid}|{gid}"

    # Healthy sessions only: recorded payload, already-restored full record
    # (payload gone, original back), aged-restored checkpoint, empty session.
    restored_orig = home / "restored_back"
    restored_orig.mkdir()
    make("2026-01-01_00-00-00", [rec("full", "0_ok", home / "ok"), rec("aged", "1_aged", home / "aged")],
         payloads=("0_ok", "1_aged"))
    make("2026-01-02_00-00-00", ["# comment", rec("full", "0_back", restored_orig),
                                 rec("aged-restored", "1_done", home / "done")])
    (q_base / "2026-01-03_00-00-00").mkdir()

    r = run("--doctor", "--strict", "--json")
    assert r.returncode == 0, r
    d = json.loads(r.stdout)
    assert d["quarantine"]["corrupted_count"] == 0 and d["quarantine"]["session_count"] == 3, d["quarantine"]
    assert d["warnings"] == [], d["warnings"]
    r = run("--doctor")
    assert r.returncode == 0 and "corrupted" not in r.stdout, r
    r = run("--list-sessions", "--json")
    assert r.returncode == 0, r
    lj = json.loads(r.stdout)
    assert lj["corrupted_count"] == 0, lj
    assert all(s["healthy"] is True and s["problem_record_count"] == 0 for s in lj["sessions"]), lj
    r = run("--list-sessions")
    assert r.returncode == 0 and "corrupted" not in r.stdout and "Corrupted:" not in r.stdout, r

    # Corrupted sessions: missing full and aged payloads (2 problems), a malformed
    # record beside a healthy one (1), payload without metadata (1), unknown type (1).
    make("2026-02-01_00-00-00", [rec("full", "0_gone", home / "gone"), rec("aged", "1_gone", home / "agone")])
    make("2026-02-02_00-00-00", [rec("full", "0_bad", home / "bad", sudo="maybe"), rec("full", "1_fine", home / "fine")],
         payloads=("0_bad", "1_fine"))
    make("2026-02-03_00-00-00", None, payloads=("0_orphan",))
    make("2026-02-04_00-00-00", [rec("weird", "0_u", home / "u")], payloads=("0_u",))
    expected = {
        "2026-01-01_00-00-00": 0, "2026-01-02_00-00-00": 0, "2026-01-03_00-00-00": 0,
        "2026-02-01_00-00-00": 2, "2026-02-02_00-00-00": 1, "2026-02-03_00-00-00": 1,
        "2026-02-04_00-00-00": 1,
    }
    before = snapshot()

    r = run("--list-sessions", "--json")
    assert r.returncode == 0, r
    lj = json.loads(r.stdout)
    got = {s["timestamp"]: (s["problem_record_count"], s["healthy"]) for s in lj["sessions"]}
    assert got == {k: (v, v == 0) for k, v in expected.items()}, got
    assert lj["corrupted_count"] == 4, lj

    r = run("--list-sessions")
    assert r.returncode == 0, r
    headers = {line.split()[0]: line for line in r.stdout.splitlines() if line.startswith("  2026-")}
    for name, count in expected.items():
        assert headers[name].endswith("  corrupted") == (count > 0), (name, headers[name])
    assert r.stdout.count("Corrupted: ") == 4, r.stdout
    assert "Corrupted: 2 problem record(s)" in r.stdout, r.stdout

    q_line = f"WARN: quarantine: 4 corrupted session(s) detected ({q_base})"
    r = run("--doctor")
    assert r.returncode == 0 and q_line in r.stdout, r
    assert f"INFO: quarantine: 7 session(s) ({q_base})" in r.stdout, r.stdout
    r = run("--doctor", "--strict")
    assert r.returncode == 1 and q_line in r.stdout, r
    r = run("--doctor", "--strict", "--json")
    assert r.returncode == 1, r
    d = json.loads(r.stdout)
    assert d["quarantine"]["corrupted_count"] == 4 and d["ready"] is False and d["exit_code"] == 1, d
    assert q_line[len("WARN: "):] in d["warnings"], d["warnings"]

    # The audit never writes: every session, payload, and metadata file is unchanged.
    assert snapshot() == before, "integrity audit mutated quarantine state"

    # A symlinked quarantine base leaves the corrupted count unknown, like the other counts.
    shutil.rmtree(q_base)
    elsewhere = root / "elsewhere"
    elsewhere.mkdir()
    q_base.symlink_to(elsewhere)
    d = json.loads(run("--doctor", "--json").stdout)
    assert d["quarantine"]["status"] == "symlinked" and d["quarantine"]["corrupted_count"] is None, d["quarantine"]
finally:
    shutil.rmtree(root, ignore_errors=True)
PY
  echo -e "${RED}FAIL: Quarantine Session Integrity Audit checks failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --list-sessions and --doctor flag corrupted quarantine sessions read-only and keep already-restored records healthy.${NC}"

echo -e "\n${BOLD}Test Case: Reject Session Bookkeeping As Quarantine Payload${NC}"
setup_mock_env
if ! HOME="$MOCK_HOME" python3 - "$CLEANER_SH" <<'PY'; then
import json
import subprocess
import sys
from pathlib import Path

def run(*args, expected=0):
    result = subprocess.run([sys.argv[1], *args], stdin=subprocess.DEVNULL,
                            capture_output=True, text=True, timeout=30)
    assert result.returncode == expected, result
    return result

home = Path.home()
session = home / ".cache/linux-cleaner/quarantine/20260101-000000-1"
session.mkdir(parents=True)
index = session / "quarantine.meta"
marker = session / ".hold"
marker.write_bytes(b"held\n")
rejected = home / "rejected"
invalid = ("quarantine.meta", ".hold", "quarantine.meta/child", ".hold/child")
records = [f"full|{rel}|{rejected}/{rel}|false||\n" for rel in invalid]
valid = (".hold.bak/quarantine.meta", "quarantine.meta.bak/.hold")
for rel in valid:
    (session / rel).parent.mkdir()
    (session / rel).touch()
    records.append(f"full|{rel}|{home}/{rel}|false||\n")
metadata = "".join(records).encode()
index.write_bytes(metadata)

listed, = json.loads(run("--list-sessions", "--json").stdout)["sessions"]
assert listed["healthy"] is False and listed["problem_record_count"] == len(invalid), listed
preview = json.loads(run("--restore", "latest", "--dry-run", "--json").stdout)
statuses = {r["relative_path"]: r["status"] for r in preview["records"]}
for rel in invalid:
    assert statuses[rel] == "invalid_record", statuses
for rel in valid:
    assert statuses[rel] == "would_restore", statuses

result = run("--restore", "latest", "--force", "--only", str(rejected), expected=1)
for rel in invalid:
    assert f"invalid relative path '{rel}'" in result.stderr, result
assert index.read_bytes() == metadata and marker.read_bytes() == b"held\n"
assert not rejected.exists(), rejected
PY
  echo -e "${RED}FAIL: session bookkeeping payload validation failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: inventory and restore reject session bookkeeping and preserve the index and hold marker.${NC}"

echo -e "\n${BOLD}Test Case: Quarantine Lock Holder Missing From /proc/locks${NC}"
setup_mock_env
(
  session="$MOCK_HOME/.cache/linux-cleaner/quarantine/20260101-000000-1"
  mkdir -p -- "$session"
  touch -- "$session/in_flight_payload"
  # Force a gate miss on every host while keeping the real fd and fdinfo views.
  sed 's|/proc/locks|/dev/null|g' "$CLEANER_SH" > "$TEST_ENV_DIR/empty-gate.sh"
  expect_corrupted_count() {
    bash "$TEST_ENV_DIR/empty-gate.sh" --list-sessions --json 9>&- |
      python3 -c 'import json, sys; data = json.load(sys.stdin); assert data["corrupted_count"] == int(sys.argv[1]), data' "$1" 9>&-
  }
  exec 9>"$MOCK_HOME/.cache/linux-cleaner/cleaner.lock"
  flock 9
  expect_corrupted_count 0
  flock -u 9
  expect_corrupted_count 1
)

# A payload-less full record whose original path is a symlink (including a
# dangling symlink) or sits below a symlinked ancestor must be flagged unhealthy
# to match --restore, and a record-less session with payload must not be flagged
# corrupted while another process holds cleaner.lock.
echo -e "\n${BOLD}Test Case: Quarantine Session Health Parity With --restore And Active Lock${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$MOCK_HOME" <<'PY'; then
import json
import os
import signal
import subprocess
import sys
import time
from pathlib import Path

cleaner = sys.argv[1]
home = Path(sys.argv[2])
env = {"HOME": str(home), "PATH": os.environ["PATH"], "TMPDIR": os.environ.get("TMPDIR", "/tmp"), "NO_COLOR": "1"}
q_base = home / ".cache" / "linux-cleaner" / "quarantine"
lock_file = home / ".cache" / "linux-cleaner" / "cleaner.lock"

cfg_dir = home / ".config" / "linux-cleaner"
cfg_dir.mkdir(parents=True, exist_ok=True)
cfg = cfg_dir / "cleaner.conf"
dummy = home / "dummy_health_parity"
dummy.mkdir(exist_ok=True)
cfg.write_text(f"safe|Dummy|{dummy}|dummy desc|0||\n", encoding="utf-8")

def run(*args):
    return subprocess.run([cleaner, *args], env=env,
                          capture_output=True, text=True, check=False, timeout=30)

# (a) Payload-less full record whose original path is a dangling symlink:
# --list-sessions --json reports healthy: false and --restore latest --force exits 1.
sess_a = q_base / "20260101-000000-1"
sess_a.mkdir(parents=True)
gone = home / "gone"
gone.symlink_to("/nonexistent")
(sess_a / "quarantine.meta").write_text(f"full|gone|{gone}|false||\n", encoding="utf-8")

r = run("--list-sessions", "--json")
assert r.returncode == 0, r
lj = json.loads(r.stdout)
assert lj["corrupted_count"] == 1, lj
assert len(lj["sessions"]) == 1 and lj["sessions"][0]["healthy"] is False, lj
assert lj["sessions"][0]["problem_record_count"] == 1, lj
assert not lock_file.exists(), "read-only --list-sessions created cleaner.lock"

r = run("--restore", "latest", "--force")
assert r.returncode == 1, r

# Also cover a payload-less full record under a symlinked ancestor.
real_anc = home / "real_anc"
real_anc.mkdir()
(real_anc / "item").write_text("x\n", encoding="utf-8")
sym_anc = home / "sym_anc"
sym_anc.symlink_to(real_anc)
sess_anc = q_base / "20260101-000000-2"
sess_anc.mkdir(parents=True)
(sess_anc / "quarantine.meta").write_text(f"full|item|{sym_anc}/item|false||\n", encoding="utf-8")

r = run("--list-sessions", "--json")
assert r.returncode == 0, r
lj = json.loads(r.stdout)
by_ts = {s["timestamp"]: s for s in lj["sessions"]}
assert by_ts["20260101-000000-2"]["healthy"] is False, by_ts
assert by_ts["20260101-000000-2"]["problem_record_count"] == 1, by_ts
assert lj["corrupted_count"] == 2, lj

# (b) Record-less session with payload while another process holds cleaner.lock:
# corrupted_count is 0 while held, and becomes 1 once the lock holder ends.
for child in q_base.iterdir():
    if child.is_dir():
        for p in sorted(child.rglob("*"), reverse=True):
            p.unlink() if p.is_file() or p.is_symlink() else p.rmdir()
        child.rmdir()

sess_b = q_base / "20260101-000000-3"
sess_b.mkdir(parents=True)
(sess_b / "in_flight_payload").write_text("moving\n", encoding="utf-8")

lock_file.parent.mkdir(parents=True, exist_ok=True)
holder = subprocess.Popen(
    ["bash", "-c", "exec 9>\"$1\"; flock 9; exec sleep 30", "_", str(lock_file)],
    start_new_session=True,
    stdout=subprocess.DEVNULL,
    stderr=subprocess.DEVNULL,
)
try:
    deadline = time.monotonic() + 5.0
    locked = False
    while time.monotonic() < deadline:
        if lock_file.exists():
            probe = subprocess.run(["flock", "-s", "-n", str(lock_file), "true"],
                                   check=False, timeout=5)
            if probe.returncode != 0:
                locked = True
                break
        time.sleep(0.02)
    assert locked, "background flock holder did not acquire cleaner.lock in time"

    r = run("--list-sessions", "--json")
    assert r.returncode == 0, r
    lj = json.loads(r.stdout)
    assert lj["corrupted_count"] == 0, lj
    assert len(lj["sessions"]) == 1 and lj["sessions"][0]["healthy"] is True, lj

    r = run("--doctor", "--strict", "--json", "--config", str(cfg))
    assert r.returncode == 0, r
    dj = json.loads(r.stdout)
    assert dj["quarantine"]["corrupted_count"] == 0, dj["quarantine"]
finally:
    try:
        os.killpg(holder.pid, signal.SIGTERM)
    except ProcessLookupError:
        pass
    holder.wait(timeout=10)

r = run("--list-sessions", "--json")
assert r.returncode == 0, r
lj = json.loads(r.stdout)
assert lj["corrupted_count"] == 1, lj
assert len(lj["sessions"]) == 1 and lj["sessions"][0]["healthy"] is False, lj
assert lj["sessions"][0]["problem_record_count"] == 1, lj

r = run("--doctor", "--strict", "--json", "--config", str(cfg))
assert r.returncode == 1, r
dj = json.loads(r.stdout)
assert dj["quarantine"]["corrupted_count"] == 1, dj["quarantine"]

# (c) A holder on another fd than the cleaner's fd 9 is still found by the full pass.
holder = subprocess.Popen(
    ["bash", "-c", "exec 8>\"$1\"; flock 8; exec sleep 30", "_", str(lock_file)],
    start_new_session=True,
    stdout=subprocess.DEVNULL,
    stderr=subprocess.DEVNULL,
)
try:
    deadline = time.monotonic() + 5.0
    locked = False
    while time.monotonic() < deadline:
        probe = subprocess.run(["flock", "-s", "-n", str(lock_file), "true"], check=False, timeout=5)
        if probe.returncode != 0:
            locked = True
            break
        time.sleep(0.02)
    assert locked, "fd 8 flock holder did not acquire cleaner.lock in time"
    r = run("--list-sessions", "--json")
    assert r.returncode == 0, r
    assert json.loads(r.stdout)["corrupted_count"] == 0, r.stdout
finally:
    try:
        os.killpg(holder.pid, signal.SIGTERM)
    except ProcessLookupError:
        pass
    holder.wait(timeout=10)
PY
  echo -e "${RED}FAIL: Quarantine Session Health Parity With --restore And Active Lock checks failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: Session health check agrees with --restore on symlink conflicts and skips record-less payloads while another run holds cleaner.lock.${NC}"

# A full record whose payload is a dangling symlink cannot be restored, so the
# session health check must report it like --restore does: missing, not healthy.
echo -e "\n${BOLD}Test Case: Quarantine Session Health Dangling Payload${NC}"
setup_mock_env
dang_q="$MOCK_HOME/.cache/linux-cleaner/quarantine/20260101-000000-1"
mkdir -p "$dang_q"
ln -s /nonexistent "$dang_q/0_dangling"
printf 'full|0_dangling|%s/dangling_orig|false||\n' "$MOCK_HOME" > "$dang_q/quarantine.meta"
dang_json=$(HOME="$MOCK_HOME" "$CLEANER_SH" --list-sessions --json </dev/null 2>/dev/null) || true
dang_restore_ec=0
HOME="$MOCK_HOME" "$CLEANER_SH" --restore latest --force </dev/null >/dev/null 2>&1 || dang_restore_ec=$?
if ! python3 -c 'import json,sys; d=json.loads(sys.argv[1]); s=d["sessions"][0]; assert s["healthy"] is False and s["problem_record_count"]==1 and d["corrupted_count"]==1, d' "$dang_json" \
   || [[ "$dang_restore_ec" -ne 1 ]]; then
  echo -e "${RED}FAIL: a dangling-symlink payload was reported healthy or --restore did not fail it (restore ec=$dang_restore_ec).${NC}"
  printf '%s\n' "$dang_json"
  exit 1
fi
# Also exercise an absent non-symlink full payload (neither payload nor original present)
# so quarantine_session_problem_count's missing-payload branch is reached past restore_source_conflict.
setup_mock_env
miss_q="$MOCK_HOME/.cache/linux-cleaner/quarantine/20260101-000000-2"
mkdir -p "$miss_q"
printf 'full|0_missing|%s/missing_orig|false||\n' "$MOCK_HOME" > "$miss_q/quarantine.meta"
miss_list_json=$(HOME="$MOCK_HOME" "$CLEANER_SH" --list-sessions --json </dev/null 2>/dev/null) || true
miss_prev_json=$(HOME="$MOCK_HOME" "$CLEANER_SH" --restore latest --dry-run --json </dev/null 2>/dev/null) || true
miss_restore_ec=0
HOME="$MOCK_HOME" "$CLEANER_SH" --restore latest --force </dev/null >/dev/null 2>&1 || miss_restore_ec=$?
if ! python3 -c 'import json,sys
d=json.loads(sys.argv[1]); s=d["sessions"][0]
p=json.loads(sys.argv[2])
assert s["healthy"] is False and s["problem_record_count"]==1 and d["corrupted_count"]==1, d
assert p["healthy"] is False and p["problem_record_count"]==1 and [r["status"] for r in p["records"]]==["missing"] and p["counts"]["missing"]==1, p' "$miss_list_json" "$miss_prev_json" \
   || [[ "$miss_restore_ec" -ne 1 ]]; then
  echo -e "${RED}FAIL: an absent non-symlink full payload was not counted unhealthy or previewed as missing (restore ec=$miss_restore_ec).${NC}"
  printf '%s\n%s\n' "$miss_list_json" "$miss_prev_json"
  exit 1
fi
echo -e "${GREEN}PASS: dangling-symlink and absent non-symlink payloads make the session unhealthy, matching --restore.${NC}"

# An aged record's payload is the run's own staging directory; --restore cannot
# walk it through a symlink, so the health check must not call it healthy.
echo -e "\n${BOLD}Test Case: Quarantine Session Health Symlinked Aged Payload${NC}"
setup_mock_env
agedl_q="$MOCK_HOME/.cache/linux-cleaner/quarantine/20260101-000000-1"
mkdir -p "$agedl_q" "$MOCK_HOME/agedl_real" "$MOCK_HOME/agedl_orig"
printf 'x\n' > "$MOCK_HOME/agedl_real/f"
ln -s "$MOCK_HOME/agedl_real" "$agedl_q/0_aged"
printf 'aged|0_aged|%s/agedl_orig|false||\n' "$MOCK_HOME" > "$agedl_q/quarantine.meta"
agedl_json=$(HOME="$MOCK_HOME" "$CLEANER_SH" --list-sessions --json </dev/null 2>/dev/null) || true
agedl_restore_ec=0
HOME="$MOCK_HOME" "$CLEANER_SH" --restore latest --force </dev/null >/dev/null 2>&1 || agedl_restore_ec=$?
if ! python3 -c 'import json,sys; d=json.loads(sys.argv[1]); s=d["sessions"][0]; assert s["healthy"] is False and s["problem_record_count"]==1, d' "$agedl_json" \
   || [[ "$agedl_restore_ec" -ne 1 ]]; then
  echo -e "${RED}FAIL: a symlinked aged payload was reported healthy or --restore did not fail it (restore ec=$agedl_restore_ec).${NC}"
  printf '%s\n' "$agedl_json"
  exit 1
fi
echo -e "${GREEN}PASS: a symlinked aged payload makes the session unhealthy, matching --restore.${NC}"

# An aged record whose payload is a symlink holds nothing --restore can walk: the
# preview says missing and a real restore fails without marking the record restored.
echo -e "\n${BOLD}Test Case: Restore Treats A Symlinked Aged Payload As Missing${NC}"
setup_mock_env
asp_q="$MOCK_HOME/.cache/linux-cleaner/quarantine/20260101-000000-1"
mkdir -p "$asp_q" "$MOCK_HOME/asp_real" "$MOCK_HOME/asp_orig"
printf 'x\n' > "$MOCK_HOME/asp_real/f"
ln -s "$MOCK_HOME/asp_real" "$asp_q/0_aged"
printf 'aged|0_aged|%s/asp_orig|false|%s|%s\n' "$MOCK_HOME" "$(id -u)" "$(id -g)" > "$asp_q/quarantine.meta"
asp_prev=$(HOME="$MOCK_HOME" "$CLEANER_SH" --restore latest --dry-run --json </dev/null 2>/dev/null) || true
asp_ec=0
HOME="$MOCK_HOME" "$CLEANER_SH" --restore latest --force </dev/null >"$TEST_ENV_DIR/asp.log" 2>&1 || asp_ec=$?
if ! python3 -c 'import json,sys; d=json.loads(sys.argv[1]); assert [r["status"] for r in d["records"]]==["missing"], d' "$asp_prev" \
   || [[ "$asp_ec" -ne 1 ]] || ! grep -q '^aged|0_aged|' "$asp_q/quarantine.meta"; then
  echo -e "${RED}FAIL: a symlinked aged payload was previewed or restored as restorable (ec=$asp_ec).${NC}"
  printf '%s\n' "$asp_prev"; cat "$TEST_ENV_DIR/asp.log" "$asp_q/quarantine.meta"
  exit 1
fi
echo -e "${GREEN}PASS: a symlinked aged payload is missing for --restore and its record is kept.${NC}"

# An aged-restored record whose staging still holds a file cannot be retired, so the
# session audit must not call it healthy.
echo -e "\n${BOLD}Test Case: Session Audit Flags Unretirable Aged Staging${NC}"
setup_mock_env
aus_q="$MOCK_HOME/.cache/linux-cleaner/quarantine/20260101-000000-1"
mkdir -p "$aus_q/0_aged/sub"
printf 'left\n' > "$aus_q/0_aged/sub/f"
printf 'aged-restored|0_aged|%s/aus_orig|false|%s|%s\n' "$MOCK_HOME" "$(id -u)" "$(id -g)" > "$aus_q/quarantine.meta"
aus_json=$(HOME="$MOCK_HOME" "$CLEANER_SH" --list-sessions --json </dev/null 2>/dev/null) || true
rm -f "$aus_q/0_aged/sub/f"
aus_clean=$(HOME="$MOCK_HOME" "$CLEANER_SH" --list-sessions --json </dev/null 2>/dev/null) || true
if ! python3 -c 'import json,sys; a=json.loads(sys.argv[1]); b=json.loads(sys.argv[2]); assert a["sessions"][0]["healthy"] is False and b["sessions"][0]["healthy"] is True, (a, b)' "$aus_json" "$aus_clean"; then
  echo -e "${RED}FAIL: an aged-restored record with unretirable staging was reported healthy (or an empty one unhealthy).${NC}"
  printf '%s\n%s\n' "$aus_json" "$aus_clean"
  exit 1
fi
echo -e "${GREEN}PASS: the session audit flags aged staging that --restore cannot retire.${NC}"

# A record whose payload path is a symlink (full) or traverses a symlink inside
# the session (aged or aged-restored) is refused by --restore, so every health
# surface (--list-sessions, purge preview, --doctor, metrics) must count it.
echo -e "\n${BOLD}Test Case: Session Health Counts A Symlinked Payload Path${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$MOCK_HOME" "$OUTSIDE_DIR" <<'PY'; then
import json
import os
import subprocess
import sys
from pathlib import Path

cleaner = sys.argv[1]
home = Path(sys.argv[2])
outside = Path(sys.argv[3])
q_base = home / ".cache" / "linux-cleaner" / "quarantine"
cfg_dir = home / ".config" / "linux-cleaner"
cfg_dir.mkdir(parents=True, exist_ok=True)
cfg = cfg_dir / "cleaner.conf"
dummy = home / "dummy_sym_payload"
dummy.mkdir(exist_ok=True)
cfg.write_text(f"safe|Dummy|{dummy}|dummy desc|0||\n", encoding="utf-8")

env = {"HOME": str(home), "PATH": os.environ["PATH"], "TMPDIR": os.environ.get("TMPDIR", "/tmp"), "NO_COLOR": "1"}

def run(*args, extra_env=None):
    e = dict(env)
    if extra_env:
        e.update(extra_env)
    return subprocess.run([cleaner, *args], env=e,
                          capture_output=True, text=True, check=False, timeout=30)

# 1. full record with a non-dangling symlink leaf payload
ext_file = outside / "sym_full_target"
ext_file.write_text("secret\n", encoding="utf-8")
s_full = q_base / "20260101-000001-1"
s_full.mkdir(parents=True)
(s_full / "0_link").symlink_to(ext_file)
(s_full / "quarantine.meta").write_text(
    f"full|0_link|{home / 'dst_full'}|false||\n", encoding="utf-8"
)

# 2. aged record whose payload traverses a symlink inside the session
ext_aged = outside / "sym_aged_escape"
(ext_aged / "dir").mkdir(parents=True)
(ext_aged / "dir" / "f").write_text("x\n", encoding="utf-8")
s_aged = q_base / "20260101-000001-2"
s_aged.mkdir(parents=True)
(s_aged / "escape").symlink_to(ext_aged)
(s_aged / "quarantine.meta").write_text(
    f"aged|escape/dir|{home / 'dst_aged'}|false||\n", encoding="utf-8"
)

# 3. aged-restored checkpoint whose staging traverses a symlink inside the session
ext_restored = outside / "sym_restored_escape"
(ext_restored / "empty").mkdir(parents=True)
s_restored = q_base / "20260101-000001-3"
s_restored.mkdir(parents=True)
(s_restored / "escape").symlink_to(ext_restored)
(s_restored / "quarantine.meta").write_text(
    f"aged-restored|escape/empty|{home / 'dst_restored'}|false||\n", encoding="utf-8"
)

sessions = ["20260101-000001-1", "20260101-000001-2", "20260101-000001-3"]

# --list-sessions (human and JSON)
r = run("--list-sessions")
assert r.returncode == 0, r
assert r.stdout.count("Corrupted: 1 problem record(s)") == 3, r.stdout

r = run("--list-sessions", "--json")
assert r.returncode == 0, r
lj = json.loads(r.stdout)
assert lj["corrupted_count"] == 3, lj
by_ts = {s["timestamp"]: s for s in lj["sessions"]}
for ts in sessions:
    assert by_ts[ts]["healthy"] is False and by_ts[ts]["problem_record_count"] == 1, by_ts[ts]

# --purge-sessions --dry-run --json
r = run("--purge-sessions", "all", "--dry-run", "--json")
assert r.returncode == 0, r
pj = json.loads(r.stdout)
assert pj["corrupted_count"] == 3, pj
p_by_ts = {s["timestamp"]: s for s in pj["sessions"]}
for ts in sessions:
    assert p_by_ts[ts]["healthy"] is False and p_by_ts[ts]["problem_record_count"] == 1, p_by_ts[ts]

# --doctor --strict --json
r = run("--doctor", "--strict", "--json", "--config", str(cfg))
assert r.returncode == 1, r
dj = json.loads(r.stdout)
assert dj["quarantine"]["corrupted_count"] == 3, dj["quarantine"]

# corrupted-sessions Prometheus metric
metrics_file = home / "corrupted_metrics.prom"
r = run("--force", "--config", str(cfg), extra_env={"LINUX_CLEANER_METRICS_FILE": str(metrics_file)})
assert r.returncode == 0, r
metrics_lines = metrics_file.read_text(encoding="utf-8").splitlines()
assert "linux_cleaner_quarantine_corrupted_sessions 3" in metrics_lines, metrics_lines

# Parity with --restore --dry-run --json and real --restore
for ts in sessions:
    rp = run("--restore", ts, "--dry-run", "--json")
    assert rp.returncode == 0, (ts, rp)
    prj = json.loads(rp.stdout)
    assert [rec["status"] for rec in prj["records"]] == ["conflict"], (ts, prj)
    rr = run("--restore", ts, "--force")
    assert rr.returncode == 1, (ts, rr)
PY
  echo -e "${RED}FAIL: Session Health Counts A Symlinked Payload Path checks failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: session health counts symlinked and symlink-traversing payload paths across all health surfaces.${NC}"

# A session whose quarantine.meta is a directory or symlink (dangling or to a
# regular file) must count as corrupted across all health surfaces instead of
# looking absent/healthy while --restore fails.
echo -e "\n${BOLD}Test Case: Session Health Counts Directory And Symlinked quarantine.meta${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$MOCK_HOME" "$OUTSIDE_DIR" <<'PY'; then
import json
import os
import subprocess
import sys
from pathlib import Path

cleaner = sys.argv[1]
home = Path(sys.argv[2])
outside = Path(sys.argv[3])
q_base = home / ".cache" / "linux-cleaner" / "quarantine"
cfg_dir = home / ".config" / "linux-cleaner"
cfg_dir.mkdir(parents=True, exist_ok=True)
cfg = cfg_dir / "cleaner.conf"
dummy = home / "dummy_meta_health"
dummy.mkdir(exist_ok=True)
cfg.write_text(f"safe|Dummy|{dummy}|dummy desc|0||\n", encoding="utf-8")

env = {"HOME": str(home), "PATH": os.environ["PATH"], "TMPDIR": os.environ.get("TMPDIR", "/tmp"), "NO_COLOR": "1"}

def run(*args):
    return subprocess.run([cleaner, *args], env=env,
                          capture_output=True, text=True, check=False, timeout=30)

# 1. quarantine.meta is a directory
s_dir = q_base / "20260101-000002-1"
(s_dir / "quarantine.meta").mkdir(parents=True)

# 2. quarantine.meta is a dangling symlink
s_dang = q_base / "20260101-000002-2"
s_dang.mkdir(parents=True)
(s_dang / "quarantine.meta").symlink_to(outside / "no_such_meta")

# 3. quarantine.meta is a symlink to an existing regular file
ext_meta = outside / "real_meta_file"
ext_target = home / "ext_meta_target"
ext_meta.write_text(f"full|0_ext|{ext_target}|false||\n", encoding="utf-8")
s_sym = q_base / "20260101-000002-3"
s_sym.mkdir(parents=True)
(s_sym / "0_ext").write_text("payload\n", encoding="utf-8")
(s_sym / "quarantine.meta").symlink_to(ext_meta)

sessions = ["20260101-000002-1", "20260101-000002-2", "20260101-000002-3"]

r = run("--list-sessions")
assert r.returncode == 0, r
assert r.stdout.count("Corrupted: 1 problem record(s)") == 3, r.stdout
assert r.stdout.count("(no metadata)") == 3, r.stdout
assert str(ext_target) not in r.stdout, r.stdout

r = run("--list-sessions", "--json")
assert r.returncode == 0, r
lj = json.loads(r.stdout)
assert lj["corrupted_count"] == 3, lj
by_ts = {s["timestamp"]: s for s in lj["sessions"]}
for ts in sessions:
    assert by_ts[ts]["healthy"] is False and by_ts[ts]["problem_record_count"] == 1, by_ts[ts]
assert by_ts["20260101-000002-3"]["targets"] == [], by_ts["20260101-000002-3"]
assert by_ts["20260101-000002-3"]["unrecorded_entry_count"] == 1, by_ts["20260101-000002-3"]

r = run("--purge-sessions", "all", "--dry-run", "--json")
assert r.returncode == 0, r
pj = json.loads(r.stdout)
assert pj["corrupted_count"] == 3, pj
p_by_ts = {s["timestamp"]: s for s in pj["sessions"]}
for ts in sessions:
    assert p_by_ts[ts]["healthy"] is False and p_by_ts[ts]["problem_record_count"] == 1, p_by_ts[ts]
assert p_by_ts["20260101-000002-3"]["targets"] == [], p_by_ts["20260101-000002-3"]
assert p_by_ts["20260101-000002-3"]["unrecorded_entry_count"] == 1, p_by_ts["20260101-000002-3"]

r = run("--doctor", "--strict", "--json", "--config", str(cfg))
assert r.returncode == 1, r
dj = json.loads(r.stdout)
assert dj["quarantine"]["corrupted_count"] == 3, dj["quarantine"]

expected_err = {
    "20260101-000002-1": "is not a regular file",
    "20260101-000002-2": "Refusing symlinked metadata file 'quarantine.meta'",
    "20260101-000002-3": "Refusing symlinked metadata file 'quarantine.meta'",
}
for ts in sessions:
    for mode_args in (("--force",), ("--dry-run",), ("--dry-run", "--json")):
        rr = run("--restore", ts, *mode_args)
        assert rr.returncode == 1 and expected_err[ts] in rr.stderr, (ts, mode_args, rr)
        assert "Restoration complete" not in rr.stdout, (ts, mode_args, rr)
        if "--json" in mode_args:
            assert rr.stdout == "", (ts, mode_args, rr)
        assert (q_base / ts).is_dir(), (ts, mode_args)
assert (s_sym / "0_ext").is_file() and not ext_target.exists()
PY
  echo -e "${RED}FAIL: Session Health Counts Directory And Symlinked quarantine.meta checks failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: session health counts directory and symlinked quarantine.meta across all health surfaces.${NC}"

if [[ "$EUID" -ne 0 ]]; then
  echo -e "\n${BOLD}Test Case: Unreadable quarantine.meta Fails Cleanly Before Restore Banner${NC}"
  setup_mock_env
  if ! python3 - "$CLEANER_SH" "$MOCK_HOME" <<'UNREADABLE_META_PY'; then
import os
from pathlib import Path
import subprocess
import sys

cleaner, home = sys.argv[1], Path(sys.argv[2])
q_base = home / ".cache" / "linux-cleaner" / "quarantine"
sess = q_base / "2026-01-02_00-00-00"
sess.mkdir(parents=True)
orig = home / "unreadable_meta_orig"
(sess / "0_item").write_text("payload\n", encoding="utf-8")
meta = sess / "quarantine.meta"
meta.write_text(f"full|0_item|{orig}|false||\n", encoding="utf-8")
meta.chmod(0o000)
env = {"HOME": str(home), "PATH": os.environ["PATH"], "TMPDIR": os.environ.get("TMPDIR", "/tmp"), "NO_COLOR": "1"}
try:
    if not os.access(meta, os.R_OK):
        for mode_args in ((), ("--dry-run",), ("--dry-run", "--json")):
            res = subprocess.run([cleaner, "--restore", "latest", *mode_args], env=env,
                                 capture_output=True, text=True, check=False, timeout=20)
            assert res.returncode == 1, (mode_args, res)
            assert res.stdout == "", (mode_args, res)
            assert "=== Restoring from Quarantine Session" not in res.stdout, (mode_args, res)
            assert "Error:" in res.stderr and "not readable" in res.stderr, (mode_args, res)
            assert "Permission denied" not in res.stderr, (mode_args, res)
            assert sess.is_dir() and (sess / "0_item").is_file() and not orig.exists(), (mode_args, res)
finally:
    meta.chmod(0o600)
UNREADABLE_META_PY
    echo -e "${RED}FAIL: unreadable quarantine.meta leaked banner or raw Permission denied.${NC}"
    exit 1
  fi
  echo -e "${GREEN}PASS: unreadable quarantine.meta fails cleanly with Error: before any stdout banner.${NC}"
fi



# --doctor warns when the enabled clean timer's config quarantines rows via field 8
# without a retention bound, even when LINUX_CLEANER_TRASH is not enabled.
echo -e "\n${BOLD}Test Case: Doctor Quarantine Retention Warning For Field-8 Quarantine Config${NC}"
setup_mock_env
doc_tp_env_dir="$MOCK_HOME/.config/linux-cleaner"
doc_tp_target="$MOCK_HOME/tp_quarantine_dir"
mkdir -p "$doc_tp_env_dir" "$doc_tp_target"
doc_tp_q_conf="$TEST_ENV_DIR/doc_tp_quarantine.conf"
doc_tp_plain_conf="$TEST_ENV_DIR/doc_tp_plain.conf"
printf 'safe|KeepRow|%s|quarantined row|0|||quarantine\n' "$doc_tp_target" > "$doc_tp_q_conf"
printf 'safe|PlainRow|%s|plain row|0||\n' "$doc_tp_target" > "$doc_tp_plain_conf"
doc_tp_ret_state=disabled
write_doc_tp_systemctl() {
  cat > "$TEST_ENV_DIR/bin/systemctl" <<DOC_TP_SYSTEMCTL_EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "--user" && "\${2:-}" == "is-enabled" ]]; then
  case "\${3:-}" in
    linux-cleaner-clean.timer) echo "enabled"; exit 0 ;;
    linux-cleaner-retention.timer) echo "$doc_tp_ret_state"; exit 0 ;;
    linux-cleaner-monitor.timer) echo "disabled"; exit 1 ;;
  esac
fi
exit 1
DOC_TP_SYSTEMCTL_EOF
  chmod +x "$TEST_ENV_DIR/bin/systemctl"
}
write_doc_tp_systemctl

# 1. Warn without retention bound (text WARN, --strict exit 1, JSON quarantine_retention.warn true).
printf 'LINUX_CLEANER_CONFIG=%s\n' "$doc_tp_q_conf" > "$doc_tp_env_dir/env"
doc_tp_ec=0
XDG_STATE_HOME='' PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$doc_tp_q_conf" --doctor \
  < /dev/null > "$TEST_ENV_DIR/doc_tp_warn.log" 2>&1 || doc_tp_ec=$?
if [[ "$doc_tp_ec" -ne 0 ]] || ! grep -q "config quarantines rows" "$TEST_ENV_DIR/doc_tp_warn.log"; then
  echo -e "${RED}FAIL: --doctor did not warn when timer config quarantines rows without a retention bound (ec=$doc_tp_ec).${NC}"
  cat "$TEST_ENV_DIR/doc_tp_warn.log" 2>/dev/null || true
  exit 1
fi

doc_tp_strict_ec=0
XDG_STATE_HOME='' PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$doc_tp_q_conf" --doctor --strict \
  < /dev/null > "$TEST_ENV_DIR/doc_tp_strict.log" 2>&1 || doc_tp_strict_ec=$?
if [[ "$doc_tp_strict_ec" -ne 1 ]]; then
  echo -e "${RED}FAIL: --doctor --strict did not exit 1 when timer config quarantines rows without a retention bound (ec=$doc_tp_strict_ec).${NC}"
  cat "$TEST_ENV_DIR/doc_tp_strict.log" 2>/dev/null || true
  exit 1
fi

doc_tp_json_ec=0
XDG_STATE_HOME='' PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$doc_tp_q_conf" --doctor --json \
  < /dev/null > "$TEST_ENV_DIR/doc_tp_warn.json" 2>&1 || doc_tp_json_ec=$?
if [[ "$doc_tp_json_ec" -ne 0 ]] || ! python3 - "$TEST_ENV_DIR/doc_tp_warn.json" <<'PY'; then
import json, pathlib, sys
d = json.loads(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))
assert d["quarantine_retention"]["warn"] is True, d["quarantine_retention"]
assert any("config quarantines rows" in w for w in d["warnings"]), d["warnings"]
assert d["quarantine_retention"]["env_file"] is None, d["quarantine_retention"]
PY
  echo -e "${RED}FAIL: --doctor --json did not set quarantine_retention.warn=true for field-8 quarantine config (ec=$doc_tp_json_ec).${NC}"
  cat "$TEST_ENV_DIR/doc_tp_warn.json" 2>/dev/null || true
  exit 1
fi

# 2. Cleared by LINUX_CLEANER_TRASH_KEEP_LATEST=3 (and by retention timer).
printf 'LINUX_CLEANER_CONFIG=%s\nLINUX_CLEANER_TRASH_KEEP_LATEST=3\n' "$doc_tp_q_conf" > "$doc_tp_env_dir/env"
doc_tp_bound_ec=0
XDG_STATE_HOME='' PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$doc_tp_q_conf" --doctor --strict \
  < /dev/null > "$TEST_ENV_DIR/doc_tp_bound.log" 2>&1 || doc_tp_bound_ec=$?
if [[ "$doc_tp_bound_ec" -ne 0 ]] || grep -q "quarantine retention" "$TEST_ENV_DIR/doc_tp_bound.log"; then
  echo -e "${RED}FAIL: LINUX_CLEANER_TRASH_KEEP_LATEST=3 did not clear the field-8 quarantine retention warning (ec=$doc_tp_bound_ec).${NC}"
  cat "$TEST_ENV_DIR/doc_tp_bound.log" 2>/dev/null || true
  exit 1
fi

printf 'LINUX_CLEANER_CONFIG=%s\n' "$doc_tp_q_conf" > "$doc_tp_env_dir/env"
doc_tp_ret_state=enabled
write_doc_tp_systemctl
doc_tp_timer_ec=0
XDG_STATE_HOME='' PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$doc_tp_q_conf" --doctor --strict \
  < /dev/null > "$TEST_ENV_DIR/doc_tp_timer.log" 2>&1 || doc_tp_timer_ec=$?
if [[ "$doc_tp_timer_ec" -ne 0 ]] || grep -q "quarantine retention" "$TEST_ENV_DIR/doc_tp_timer.log"; then
  echo -e "${RED}FAIL: enabled retention timer did not clear the field-8 quarantine retention warning (ec=$doc_tp_timer_ec).${NC}"
  cat "$TEST_ENV_DIR/doc_tp_timer.log" 2>/dev/null || true
  exit 1
fi
doc_tp_ret_state=disabled
write_doc_tp_systemctl

# 3. No warning for a config without field-8 quarantine rows.
printf 'LINUX_CLEANER_CONFIG=%s\n' "$doc_tp_plain_conf" > "$doc_tp_env_dir/env"
doc_tp_plain_ec=0
XDG_STATE_HOME='' PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$doc_tp_plain_conf" --doctor --strict \
  < /dev/null > "$TEST_ENV_DIR/doc_tp_plain.log" 2>&1 || doc_tp_plain_ec=$?
if [[ "$doc_tp_plain_ec" -ne 0 ]] || grep -q "quarantine retention" "$TEST_ENV_DIR/doc_tp_plain.log"; then
  echo -e "${RED}FAIL: --doctor warned on a config without field-8 quarantine rows (ec=$doc_tp_plain_ec).${NC}"
  cat "$TEST_ENV_DIR/doc_tp_plain.log" 2>/dev/null || true
  exit 1
fi
# 4. Doctor Field8 Glob Config: a glob row in the same config must not hide the quarantine row.
mkdir -p "$MOCK_HOME/tp_glob_a"
doc_tp_glob_conf="$TEST_ENV_DIR/doc_tp_glob.conf"
printf 'safe|GlobRow|%s/tp_glob_*|glob row|0||\nsafe|KeepRow|%s|quarantined row|0|||quarantine\n' "$MOCK_HOME" "$doc_tp_target" > "$doc_tp_glob_conf"
printf 'LINUX_CLEANER_CONFIG=%s\n' "$doc_tp_glob_conf" > "$doc_tp_env_dir/env"
doc_tp_glob_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$doc_tp_glob_conf" --doctor \
  < /dev/null > "$TEST_ENV_DIR/doc_tp_glob.log" 2>&1 || doc_tp_glob_ec=$?
if [[ "$doc_tp_glob_ec" -ne 0 ]] || ! grep -q "config quarantines rows" "$TEST_ENV_DIR/doc_tp_glob.log"; then
  echo -e "${RED}FAIL: Doctor Field8 Glob Config: a glob row hid the field-8 quarantine row (ec=$doc_tp_glob_ec).${NC}"
  cat "$TEST_ENV_DIR/doc_tp_glob.log" 2>/dev/null || true
  exit 1
fi

# 5. Without a profile, the service discovers its XDG config independently of --config.
rm -f "$doc_tp_env_dir/env"
doc_tp_xdg="$TEST_ENV_DIR/doc_tp_xdg"
mkdir -p "$doc_tp_xdg/linux-cleaner"
cp "$doc_tp_q_conf" "$doc_tp_xdg/linux-cleaner/cleaner.conf"
doc_tp_noenv_ec=0
XDG_CONFIG_HOME="$doc_tp_xdg" PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$doc_tp_plain_conf" --doctor \
  < /dev/null > "$TEST_ENV_DIR/doc_tp_noenv.log" 2>&1 || doc_tp_noenv_ec=$?
if [[ "$doc_tp_noenv_ec" -ne 0 ]] || ! grep -qF "config quarantines rows ($doc_tp_xdg/linux-cleaner/cleaner.conf)" "$TEST_ENV_DIR/doc_tp_noenv.log"; then
  echo -e "${RED}FAIL: without an env file --doctor did not check the daily service's XDG config (ec=$doc_tp_noenv_ec).${NC}"
  cat "$TEST_ENV_DIR/doc_tp_noenv.log" 2>/dev/null || true
  exit 1
fi
# A profile without a config setting also uses discovery when only the manual config quarantines.
printf 'LINUX_CLEANER_RISK=medium\n' > "$doc_tp_env_dir/env"
cp "$doc_tp_plain_conf" "$doc_tp_xdg/linux-cleaner/cleaner.conf"
XDG_CONFIG_HOME="$doc_tp_xdg" XDG_STATE_HOME='' run_test_case "Doctor Uses Plain Daily Config With Quarantining Manual Config" 0 doc_tp_plain_daily.log \
  --config "$doc_tp_q_conf" --doctor --strict

# 6. A relative LINUX_CLEANER_CONFIG resolves under $HOME, as the user service does.
cp "$doc_tp_q_conf" "$MOCK_HOME/tp_rel.conf"
printf 'LINUX_CLEANER_CONFIG=tp_rel.conf\n' > "$doc_tp_env_dir/env"
doc_tp_rel_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$doc_tp_plain_conf" --doctor \
  < /dev/null > "$TEST_ENV_DIR/doc_tp_rel.log" 2>&1 || doc_tp_rel_ec=$?
if [[ "$doc_tp_rel_ec" -ne 0 ]] || ! grep -q "config quarantines rows ($MOCK_HOME/tp_rel.conf)" "$TEST_ENV_DIR/doc_tp_rel.log"; then
  echo -e "${RED}FAIL: a relative LINUX_CLEANER_CONFIG was not resolved under HOME for the field-8 probe (ec=$doc_tp_rel_ec).${NC}"
  cat "$TEST_ENV_DIR/doc_tp_rel.log" 2>/dev/null || true
  exit 1
fi
rm -f "$doc_tp_env_dir/env"
echo -e "${GREEN}PASS: --doctor warns when the timer config quarantines rows without a retention bound.${NC}"

# A long-lived helper must not hold the --json result pipe open after the run ends.
echo -e "\n${BOLD}Test Case: JSON Result Pipe Not Held By Helpers${NC}"
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/json_fd_t"
printf 'x\n' > "$MOCK_HOME/.cache/json_fd_t/f"
printf 'safe|JSON FD|%s/.cache/json_fd_t|json fd test|0||\n' "$MOCK_HOME" > "$TEST_ENV_DIR/json_fd.conf"
cat > "$TEST_ENV_DIR/bin/notify-send" <<JSON_FD_NOTIFY
#!/usr/bin/env bash
sleep 20 </dev/null >/dev/null 2>&1 &
echo \$! > "$TEST_ENV_DIR/json_fd.pid"
exit 0
JSON_FD_NOTIFY
chmod +x "$TEST_ENV_DIR/bin/notify-send"
json_fd_start=$(date +%s)
json_fd_out=$(PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" timeout 15 "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/json_fd.conf" --clean --force --json --notify </dev/null 2>/dev/null) || true
json_fd_elapsed=$(( $(date +%s) - json_fd_start ))
rm -f "$TEST_ENV_DIR/bin/notify-send"
[[ -s "$TEST_ENV_DIR/json_fd.pid" ]] && kill "$(cat "$TEST_ENV_DIR/json_fd.pid")" 2>/dev/null || true
if [[ "$json_fd_elapsed" -ge 10 ]] \
   || ! python3 -c 'import json,sys; json.loads(sys.argv[1])' "$json_fd_out" 2>/dev/null; then
  echo -e "${RED}FAIL: --json result pipe stayed open behind a helper (${json_fd_elapsed}s) or was not one JSON object.${NC}"
  printf '%s\n' "$json_fd_out"
  exit 1
fi
echo -e "${GREEN}PASS: a --json cleanup run closes its result pipe even when a helper outlives it.${NC}"

# A --json cleanup run whose report cannot be saved must not print an older run's report.
echo -e "\n${BOLD}Test Case: JSON Result Not Stale When Report Save Fails${NC}"
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/json_stale_t"
printf 'x\n' > "$MOCK_HOME/.cache/json_stale_t/f"
printf 'safe|JSON Stale|%s/.cache/json_stale_t|json stale test|0||\n' "$MOCK_HOME" > "$TEST_ENV_DIR/json_stale.conf"
json_stale_first=$(PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/json_stale.conf" --clean --force --json </dev/null 2>/dev/null) || true
mkdir -p "$MOCK_HOME/.cache/json_stale_t"
printf 'x\n' > "$MOCK_HOME/.cache/json_stale_t/f"
cat > "$TEST_ENV_DIR/bin/mktemp" <<'JSON_STALE_MKTEMP'
#!/usr/bin/env bash
case "$*" in *last-report.*) exit 1 ;; esac
exec /usr/bin/mktemp "$@"
JSON_STALE_MKTEMP
chmod +x "$TEST_ENV_DIR/bin/mktemp"
json_stale_out=$(PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/json_stale.conf" --clean --force --json </dev/null 2>"$TEST_ENV_DIR/json_stale.err") || true
rm -f "$TEST_ENV_DIR/bin/mktemp"
if ! python3 -c 'import json,sys; json.loads(sys.argv[1])' "$json_stale_first" 2>/dev/null \
   || [[ -n "$json_stale_out" ]] \
   || ! grep -q 'Warning: could not create a temporary cleanup report' "$TEST_ENV_DIR/json_stale.err"; then
  echo -e "${RED}FAIL: a --json run that could not save its report printed a stale or missing result.${NC}"
  printf 'first=%s\nsecond=%s\n' "$json_stale_first" "$json_stale_out"
  cat "$TEST_ENV_DIR/json_stale.err" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: a --json run that cannot save its report prints no older run's JSON.${NC}"

# A root-owned danger row that --json will skip without --yes-danger must not call ensure_sudo.
echo -e "\n${BOLD}Test Case: JSON Danger Skip Does Not Invoke Sudo${NC}"
setup_mock_env
json_sudo_parent="$OUTSIDE_DIR/json_sudo_danger_parent"
json_sudo_danger="$json_sudo_parent/danger_target"
mkdir -p "$json_sudo_danger"
printf 'danger payload\n' > "$json_sudo_danger/payload"
chmod 555 "$json_sudo_parent"
printf 'danger|Root Danger Target|%s|root-owned danger target|0||\n' "$json_sudo_danger" > "$TEST_ENV_DIR/json_sudo_danger.conf"
export MOCK_SUDO_LOG="$TEST_ENV_DIR/json_sudo_danger.calls"
: > "$MOCK_SUDO_LOG"
json_sudo_ec=0
json_sudo_stdout=$(PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/json_sudo_danger.conf" --force --json --risk danger \
  </dev/null 2>"$TEST_ENV_DIR/json_sudo_danger.err") || json_sudo_ec=$?
if [[ "$json_sudo_ec" -ne 0 ]] \
   || [[ -s "$MOCK_SUDO_LOG" ]] \
   || [[ ! -f "$json_sudo_danger/payload" ]] \
   || ! grep -qF "Skipping danger target 'Root Danger Target' ($json_sudo_danger): --json does not prompt; add --yes-danger to clean it." "$TEST_ENV_DIR/json_sudo_danger.err" \
   || ! python3 -c 'import json,sys; d=json.loads(sys.argv[1]); assert d["failed"] in (0, None) and d["result"] in ("nothing_to_clean", "completed"), d' "$json_sudo_stdout"; then
  unset MOCK_SUDO_LOG
  chmod 755 "$json_sudo_parent" 2>/dev/null || true
  echo -e "${RED}FAIL: --force --json --risk danger invoked sudo or failed to skip the root danger target (ec=$json_sudo_ec).${NC}"
  cat "$TEST_ENV_DIR/json_sudo_danger.calls" "$TEST_ENV_DIR/json_sudo_danger.err" 2>/dev/null || true
  printf '%s\n' "$json_sudo_stdout"
  exit 1
fi
: > "$MOCK_SUDO_LOG"
export MOCK_SUDO_LOG="$TEST_ENV_DIR/json_sudo_danger.calls"
json_sudo_yes_ec=0
json_sudo_yes_stdout=$(PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/json_sudo_danger.conf" --force --json --risk danger --yes-danger \
  </dev/null 2>"$TEST_ENV_DIR/json_sudo_danger_yes.err") || json_sudo_yes_ec=$?
unset MOCK_SUDO_LOG
chmod 755 "$json_sudo_parent" 2>/dev/null || true
# The mock sudo cannot really elevate, so the removal itself may fail; what matters
# is that --yes-danger takes the sudo path instead of the --json danger skip.
if [[ ! -s "$TEST_ENV_DIR/json_sudo_danger.calls" ]] \
   || grep -qF "Skipping danger target 'Root Danger Target'" "$TEST_ENV_DIR/json_sudo_danger_yes.err" \
   || ! python3 -c 'import json,sys; d=json.loads(sys.argv[1]); assert d["skipped"]==0, d' "$json_sudo_yes_stdout"; then
  echo -e "${RED}FAIL: --force --json --risk danger --yes-danger did not take the sudo path for the root danger target (ec=$json_sudo_yes_ec).${NC}"
  cat "$TEST_ENV_DIR/json_sudo_danger.calls" "$TEST_ENV_DIR/json_sudo_danger_yes.err" 2>/dev/null || true
  printf '%s\n' "$json_sudo_yes_stdout"
  exit 1
fi
echo -e "${GREEN}PASS: --force --json skips a root-requiring danger target without calling sudo, and takes the sudo path when --yes-danger is given.${NC}"

# JSON Danger Skip Unsearchable Parent: a danger row hidden behind a parent the user
# cannot enter is still counted skipped with the note, not silently treated as missing.
echo -e "\n${BOLD}Test Case: JSON Danger Skip Unsearchable Parent${NC}"
setup_mock_env
json_us_parent="$OUTSIDE_DIR/json_us_parent"
json_us_target="$json_us_parent/danger_target"
mkdir -p "$json_us_target"
printf 'payload\n' > "$json_us_target/payload"
chmod 000 "$json_us_parent"
printf 'danger|Hidden Danger Target|%s|unsearchable parent|0||\n' "$json_us_target" > "$TEST_ENV_DIR/json_us.conf"
export MOCK_SUDO_LOG="$TEST_ENV_DIR/json_us.calls"
: > "$MOCK_SUDO_LOG"
json_us_ec=0
json_us_out=$(PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/json_us.conf" --force --json --risk danger \
  </dev/null 2>"$TEST_ENV_DIR/json_us.err") || json_us_ec=$?
unset MOCK_SUDO_LOG
chmod 755 "$json_us_parent"
if [[ "$json_us_ec" -ne 0 ]] \
   || [[ -s "$TEST_ENV_DIR/json_us.calls" ]] \
   || [[ ! -f "$json_us_target/payload" ]] \
   || ! grep -qF "Skipping danger target 'Hidden Danger Target' ($json_us_target): --json does not prompt; add --yes-danger to clean it." "$TEST_ENV_DIR/json_us.err" \
   || ! python3 -c 'import json,sys; d=json.loads(sys.argv[1]); assert d["failed"] in (0, None) and d["result"] in ("nothing_to_clean", "completed"), d' "$json_us_out"; then
  echo -e "${RED}FAIL: a danger row behind an unsearchable parent was not skipped with the note under --json (ec=$json_us_ec).${NC}"
  cat "$TEST_ENV_DIR/json_us.calls" "$TEST_ENV_DIR/json_us.err" 2>/dev/null || true
  printf '%s\n' "$json_us_out"
  exit 1
fi
echo -e "${GREEN}PASS: a danger row behind an unsearchable parent is skipped with the note under --json.${NC}"

# --init-env --risk danger explains that unattended runs still skip danger rows; --yes-danger is refused.
echo -e "\n${BOLD}Test Case: Init Env Danger Risk Note And Yes-Danger Refusal${NC}"
setup_mock_env
ied_home="$TEST_ENV_DIR/ied_home"
mkdir -p "$ied_home"
ied_ec=0
HOME="$ied_home" "$CLEANER_SH" --init-env --risk danger < /dev/null > "$TEST_ENV_DIR/ied.log" 2>&1 || ied_ec=$?
ied_yes_home="$TEST_ENV_DIR/ied_yes_home"
mkdir -p "$ied_yes_home"
ied_yes_ec=0
HOME="$ied_yes_home" "$CLEANER_SH" --init-env --yes-danger < /dev/null > "$TEST_ENV_DIR/ied_yes.log" 2>&1 || ied_yes_ec=$?
if [[ "$ied_ec" -ne 0 ]] \
   || ! grep -qF "unless LINUX_CLEANER_YES_DANGER=1 is added to the env file by hand" "$TEST_ENV_DIR/ied.log" \
   || ! grep -qx "LINUX_CLEANER_RISK=danger" "$ied_home/.config/linux-cleaner/env" \
   || [[ "$ied_yes_ec" -ne 1 ]] \
   || ! grep -qF "Error: --yes-danger cannot be combined with --init-env" "$TEST_ENV_DIR/ied_yes.log" \
   || [[ -e "$ied_yes_home/.config/linux-cleaner/env" ]]; then
  echo -e "${RED}FAIL: --init-env did not explain the danger skip or did not refuse --yes-danger (ec=$ied_ec/$ied_yes_ec).${NC}"
  cat "$TEST_ENV_DIR/ied.log" "$TEST_ENV_DIR/ied_yes.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: --init-env --risk danger notes the unattended danger skip and --yes-danger is refused.${NC}"

# --retry-failed / LINUX_CLEANER_RETRY_FAILED selects only targets recorded as failed in last-report.txt.
echo -e "\n${BOLD}Test Case: Retry Failed Targets Selector And Env Mirror${NC}"
if ! python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'RETRY_FAILED_PY'; then
import json, os, pathlib, shutil, subprocess, sys, tempfile

cleaner, test_env = sys.argv[1], sys.argv[2]
tmp = pathlib.Path(tempfile.mkdtemp(dir=test_env, prefix="retry_failed_"))
try:
    home = tmp / "home"
    state_dir = tmp / "state" / "linux-cleaner"
    report_file = state_dir / "last-report.txt"
    for rel in [".cache/alpha", ".cache/beta", ".cache/comma", ".cache/glob_a/sub", ".cache/glob_b/sub"]:
        d = home / rel
        d.mkdir(parents=True, exist_ok=True)
        (d / "item.bin").write_text("payload")
    cfg = tmp / "retry.conf"
    cfg.write_text(
        "safe|Alpha|$HOME/.cache/alpha|Alpha cache|0||\n"
        "safe|Beta|$HOME/.cache/beta|Beta cache|0||\n"
        "safe|Comma, Target|$HOME/.cache/comma|Comma cache|0||\n"
        "safe|Glob Target|$HOME/.cache/glob_*/sub|Glob cache|0||\n",
        encoding="utf-8",
    )
    base_env = {k: v for k, v in os.environ.items() if not k.startswith("LINUX_CLEANER_")}
    base_env.update({
        "HOME": str(home),
        "NO_COLOR": "1",
        "XDG_CONFIG_HOME": str(tmp / "xdg_cfg"),
        "XDG_STATE_HOME": str(tmp / "state"),
        "XDG_CACHE_HOME": str(tmp / "xdg_cache"),
    })

    def run_cli(args, extra_env=None, check=False):
        env = dict(base_env)
        if extra_env:
            env.update(extra_env)
        return subprocess.run(["bash", cleaner, "--config", str(cfg), *args], env=env, capture_output=True, text=True, check=check)

    # 1. Missing report -> exit 1 with explicit error.
    r_missing = run_cli(["--retry-failed", "--list-targets"])
    assert r_missing.returncode == 1 and "--retry-failed found no saved cleanup report" in r_missing.stderr, r_missing

    # 2. Symlinked state dir or symlinked report file -> exit 1.
    real_rep = tmp / "real_report.txt"
    real_rep.write_text("Saved: 2026-11-22T00:00:00\nResult: cleaned=0 skipped=0 failed=1 elapsed=1s\nFailed target: Alpha\n", encoding="utf-8")
    state_dir.mkdir(parents=True, exist_ok=True)
    report_file.symlink_to(real_rep)
    r_sym_file = run_cli(["--retry-failed", "--list-targets"])
    assert r_sym_file.returncode == 1 and "refuses symlinked cleanup report" in r_sym_file.stderr, r_sym_file
    report_file.unlink()
    state_dir.rmdir()
    state_dir.symlink_to(tmp)
    r_sym_dir = run_cli(["--retry-failed", "--list-targets"])
    assert r_sym_dir.returncode == 1 and "refuses symlinked cleanup report" in r_sym_dir.stderr, r_sym_dir
    state_dir.unlink()

    # 3. Unreadable / non-regular report -> exit 1.
    state_dir.mkdir(parents=True, exist_ok=True)
    report_file.mkdir()
    r_dir_rep = run_cli(["--retry-failed", "--list-targets"])
    assert r_dir_rep.returncode == 1 and "cannot read cleanup report" in r_dir_rep.stderr, r_dir_rep
    report_file.rmdir()

    # 4. Report with zero failed targets -> exit 1.
    report_file.write_text("Saved: 2026-11-22T00:00:00\nResult: cleaned=2 skipped=0 failed=0 elapsed=1s\nAccounted bytes: quarantined=0 permanent=10\n", encoding="utf-8")
    r_zero = run_cli(["--retry-failed", "--list-targets"])
    assert r_zero.returncode == 1 and "--retry-failed found no failed targets" in r_zero.stderr, r_zero

    # 5. Exact Failed target: <NAME> lines (including commas) select only matching targets across --list-targets, --dry-run, and --clean.
    report_file.write_text(
        "Saved: 2026-11-22T00:00:00\n"
        "Result: cleaned=1 skipped=0 failed=2 elapsed=1s\n"
        "Failed targets: Alpha, Comma, Target\n"
        "Accounted bytes: quarantined=0 permanent=0\n"
        "Failed target: Alpha\n"
        "Failed target: Comma, Target\n",
        encoding="utf-8",
    )
    r_lt = run_cli(["--list-targets", "--retry-failed"], check=True)
    assert "Alpha" in r_lt.stdout and "Comma, Target" in r_lt.stdout and "Beta" not in r_lt.stdout and "Glob Target" not in r_lt.stdout, r_lt.stdout
    r_lt_json = json.loads(run_cli(["--list-targets", "--json", "--retry-failed"], check=True).stdout)
    assert [t["name"] for t in r_lt_json["targets"]] == ["Alpha", "Comma, Target"], r_lt_json

    # 6. Env mirror LINUX_CLEANER_RETRY_FAILED truthy values and dry-run Next: replay.
    for truthy in ("1", "true", "TRUE", "yes", "YES"):
        r_dr_json = json.loads(run_cli(["--dry-run", "--json"], extra_env={"LINUX_CLEANER_RETRY_FAILED": truthy}, check=True).stdout)
        assert [t["name"] for t in r_dr_json["targets"]] == ["Alpha", "Comma, Target"], (truthy, r_dr_json)
    r_dr_text = run_cli(["--dry-run", "--retry-failed"], check=True)
    assert "Next: run 'cleaner --clean' to apply this plan" in r_dr_text.stdout and "--retry-failed" in r_dr_text.stdout, r_dr_text.stdout

    # 7. Real cleanup with --retry-failed cleans only the failed targets and leaves Beta and Glob Target untouched.
    run_cli(["--clean", "--force", "--retry-failed"], check=True)
    assert not (home / ".cache/alpha/item.bin").exists()
    assert not (home / ".cache/comma/item.bin").exists()
    assert (home / ".cache/beta/item.bin").exists()
    assert (home / ".cache/glob_a/sub/item.bin").exists()

    # 8. Recorded failed target absent from active config -> exit 1.
    report_file.write_text(
        "Saved: 2026-11-22T00:00:00\n"
        "Result: cleaned=0 skipped=0 failed=2 elapsed=1s\n"
        "Failed target: Beta\n"
        "Failed target: Nonexistent Target\n",
        encoding="utf-8",
    )
    r_unmatched = run_cli(["--list-targets", "--retry-failed"])
    assert r_unmatched.returncode == 1 and "No config target NAME matches '--retry-failed' entry 'Nonexistent Target'" in r_unmatched.stderr, r_unmatched

    # 9. Legacy report with only 'Failed targets: Beta, Glob Target' fallback works too.
    report_file.write_text(
        "Saved: 2026-11-22T00:00:00\n"
        "Result: cleaned=0 skipped=0 failed=2 elapsed=1s\n"
        "Failed targets: Beta, Glob Target\n",
        encoding="utf-8",
    )
    r_legacy = json.loads(run_cli(["--list-targets", "--json", "--retry-failed"], check=True).stdout)
    assert [t["name"] for t in r_legacy["targets"]] == ["Beta", "Glob Target", "Glob Target"], r_legacy

    # 10. Mutex with --only-target and --only-target-exact (CLI and env).
    for bad_args, bad_env in [
        (["--retry-failed", "--only-target", "Beta"], None),
        (["--only-target", "Beta", "--retry-failed"], None),
        (["--retry-failed", "--only-target-exact", "Beta"], None),
        (["--only-target-exact", "Beta", "--retry-failed"], None),
        (["--only-target", "Beta"], {"LINUX_CLEANER_RETRY_FAILED": "1"}),
        (["--only-target-exact", "Beta"], {"LINUX_CLEANER_RETRY_FAILED": "1"}),
        (["--retry-failed"], {"LINUX_CLEANER_ONLY_TARGET": "Beta"}),
        (["--retry-failed"], {"LINUX_CLEANER_ONLY_TARGET_EXACT": "Beta"}),
    ]:
        rb = run_cli(bad_args, extra_env=bad_env)
        assert rb.returncode == 1 and "cannot be combined" in rb.stderr, (bad_args, bad_env, rb.returncode, rb.stderr)
finally:
    shutil.rmtree(tmp, ignore_errors=True)
RETRY_FAILED_PY
  echo -e "${RED}FAIL: --retry-failed selector tests failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --retry-failed and LINUX_CLEANER_RETRY_FAILED select only recorded failed targets and enforce report and mutex checks.${NC}"

# Mutating --retry-failed runs read last-report.txt after acquiring cleaner.lock so
# --skip-if-locked exits 0 on a busy lock even when the report has no failed targets.
echo -e "\n${BOLD}Test Case: Retry Failed Defers Report Read Until Lock Acquired${NC}"
if ! python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'RETRY_FAILED_LOCK_PY'; then
import os, pathlib, shutil, signal, subprocess, sys, tempfile, time

cleaner, test_env = sys.argv[1], sys.argv[2]
tmp = pathlib.Path(tempfile.mkdtemp(dir=test_env, prefix="retry_failed_lock_"))
holder = None
try:
    home = tmp / "home"
    state_dir = tmp / "state" / "linux-cleaner"
    lock_dir = home / ".cache" / "linux-cleaner"
    lock_file = lock_dir / "cleaner.lock"
    target_dir = home / ".cache" / "alpha"
    for d in (state_dir, lock_dir, target_dir):
        d.mkdir(parents=True, exist_ok=True)
    (target_dir / "item.bin").write_text("payload", encoding="utf-8")

    cfg = tmp / "retry_lock.conf"
    cfg.write_text("safe|Alpha|$HOME/.cache/alpha|Alpha cache|0||\n", encoding="utf-8")

    report_file = state_dir / "last-report.txt"
    report_file.write_text(
        "Saved: 2026-11-22T00:00:00\n"
        "Result: cleaned=1 skipped=0 failed=0 elapsed=1s\n"
        "Accounted bytes: quarantined=0 permanent=7\n",
        encoding="utf-8",
    )

    base_env = {k: v for k, v in os.environ.items() if not k.startswith("LINUX_CLEANER_")}
    base_env.update({
        "HOME": str(home),
        "NO_COLOR": "1",
        "XDG_CONFIG_HOME": str(tmp / "xdg_cfg"),
        "XDG_STATE_HOME": str(tmp / "state"),
        "XDG_CACHE_HOME": str(tmp / "xdg_cache"),
    })

    def run_cli(args):
        return subprocess.run(
            ["bash", cleaner, "--config", str(cfg), *args],
            env=base_env,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=30,
        )

    holder = subprocess.Popen(
        ["flock", str(lock_file), "sleep", "30"],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    deadline = time.monotonic() + 10
    while True:
        assert holder.poll() is None, "background flock holder exited early"
        probe = subprocess.run(["flock", "-n", str(lock_file), "true"], stdin=subprocess.DEVNULL, capture_output=True)
        if probe.returncode != 0:
            break
        assert time.monotonic() < deadline, "background flock holder did not acquire lock in time"
        time.sleep(0.05)

    expected_skip = f"Skipped: another linux-cleaner run holds the lock ({lock_file})."
    r_skip = run_cli(["--force", "--retry-failed", "--skip-if-locked"])
    assert r_skip.returncode == 0, r_skip
    assert r_skip.stdout == "", r_skip
    assert r_skip.stderr.strip() == expected_skip, r_skip

    r_noskip = run_cli(["--force", "--retry-failed"])
    assert r_noskip.returncode == 1, r_noskip
    assert "another linux-cleaner run is in progress" in r_noskip.stderr, r_noskip
    assert "Skipped: another linux-cleaner run" not in r_noskip.stderr, r_noskip

    # Non-locking modes still read the report immediately without taking the lock.
    r_lt = run_cli(["--retry-failed", "--list-targets"])
    assert r_lt.returncode == 1 and "--retry-failed found no failed targets" in r_lt.stderr, r_lt
    r_dr = run_cli(["--retry-failed", "--dry-run"])
    assert r_dr.returncode == 1 and "--retry-failed found no failed targets" in r_dr.stderr, r_dr

    os.killpg(holder.pid, signal.SIGTERM)
    holder.wait(timeout=10)
    holder = None

    # Once the lock is released, the mutating run reads the report under the lock and exits 1.
    r_after = run_cli(["--force", "--retry-failed", "--skip-if-locked"])
    assert r_after.returncode == 1 and "--retry-failed found no failed targets" in r_after.stderr, r_after
finally:
    if holder is not None:
        try:
            os.killpg(holder.pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
        try:
            holder.wait(timeout=5)
        except subprocess.TimeoutExpired:
            try:
                os.killpg(holder.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            holder.wait(timeout=5)
    shutil.rmtree(tmp, ignore_errors=True)
RETRY_FAILED_LOCK_PY
  echo -e "${RED}FAIL: --retry-failed under-lock test failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: mutating --retry-failed runs defer reading last-report.txt until after acquiring cleaner.lock.${NC}"

# Provisional Result: incomplete report is written right before the mutating cleanup
# pass (after confirmation, under the mutation lock, without touching metrics) so a
# SIGKILLed run is not hidden by a previous success report.
echo -e "\n${BOLD}Test Case: Provisional Incomplete Report On SIGKILL${NC}"
if ! python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'PROVISIONAL_INCOMPLETE_PY'; then
import json, os, pathlib, shutil, signal, subprocess, sys, tempfile, time

cleaner, test_env = sys.argv[1], sys.argv[2]
tmp = pathlib.Path(tempfile.mkdtemp(dir=test_env, prefix="provisional_incomplete_"))
try:
    home = tmp / "home"
    state = tmp / "state"
    bin_dir = tmp / "bin"
    for d in (home / ".cache/lca", home / ".cache/lcb", bin_dir):
        d.mkdir(parents=True, exist_ok=True)
    (home / ".cache/lca/f").write_text("x\n", encoding="utf-8")
    (home / ".cache/lcb/f").write_text("y\n", encoding="utf-8")

    c1 = tmp / "c1.conf"
    c2 = tmp / "c2.conf"
    c1.write_text(f"safe|Target A|{home}/.cache/lca|target a|0||\n", encoding="utf-8")
    c2.write_text(f"safe|Target B|{home}/.cache/lcb|target b|0||\n", encoding="utf-8")

    metrics_file = tmp / "metrics.prom"
    base_env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_", "JOURNAL_STREAM"))}
    base_env.update({
        "HOME": str(home),
        "NO_COLOR": "1",
        "XDG_STATE_HOME": str(state),
        "XDG_CONFIG_HOME": str(tmp / "xdg_cfg"),
        "XDG_CACHE_HOME": str(tmp / "xdg_cache"),
        "LINUX_CLEANER_METRICS_FILE": str(metrics_file),
    })

    def run_cli(args, extra_env=None, input_data=None):
        env = dict(base_env)
        if extra_env:
            env.update(extra_env)
        kw = {"input": input_data} if input_data is not None else {"stdin": subprocess.DEVNULL}
        return subprocess.run(["bash", cleaner, *args], env=env, capture_output=True, text=True, timeout=30, **kw)

    report_file = state / "linux-cleaner" / "last-report.txt"

    # 1. Seed a fresh successful cleanup run.
    r1 = run_cli(["-c", str(c1), "--force"])
    assert r1.returncode == 0, r1
    assert report_file.is_file()
    saved_success = report_file.read_text(encoding="utf-8")
    assert "Result: cleaned=1 skipped=0 failed=0" in saved_success, saved_success
    saved_metrics = metrics_file.read_text(encoding="utf-8")
    assert "linux_cleaner_last_run_success 1" in saved_metrics, saved_metrics

    r_health_ok = run_cli(["--report", "--check-health", "3600"])
    assert r_health_ok.returncode == 0 and r_health_ok.stderr == "", r_health_ok

    # 2. Preview and declined confirmation must not touch last-report.txt or metrics.
    r_preview = run_cli(["-c", str(c2), "--dry-run"])
    assert r_preview.returncode == 0, r_preview
    assert report_file.read_text(encoding="utf-8") == saved_success
    assert metrics_file.read_text(encoding="utf-8") == saved_metrics

    r_declined = run_cli(["-c", str(c2), "--clean"], input_data="n\n")
    assert r_declined.returncode == 0, r_declined
    assert report_file.read_text(encoding="utf-8") == saved_success
    assert metrics_file.read_text(encoding="utf-8") == saved_metrics

    # 3. Start a second mutating cleanup with a slow rm stub and SIGKILL it mid-pass.
    marker = tmp / "rm_started"
    rm_stub = bin_dir / "rm"
    rm_stub.write_text(
        "#!/usr/bin/env bash\n"
        f"for a; do case \"$a\" in */.cache/lcb) : > '{marker}'; sleep 30;; esac; done\n"
        "exec /usr/bin/rm \"$@\"\n",
        encoding="utf-8",
    )
    rm_stub.chmod(0o755)

    kill_env = dict(base_env)
    kill_env["PATH"] = f"{bin_dir}:{base_env.get('PATH', '')}"
    proc = subprocess.Popen(
        ["bash", cleaner, "-c", str(c2), "--force"],
        env=kill_env,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        start_new_session=True,
    )
    deadline = time.monotonic() + 20
    while not marker.exists():
        assert proc.poll() is None, ("cleaner exited before slow rm started", proc.communicate())
        assert time.monotonic() < deadline, "slow rm stub never started"
        time.sleep(0.05)

    os.killpg(proc.pid, signal.SIGKILL)
    proc.communicate(timeout=10)

    # 4. Provisional report is in place; metrics file was not overwritten by the provisional write.
    inc_text = report_file.read_text(encoding="utf-8")
    assert "\nResult: incomplete (started " in inc_text, inc_text
    assert "Plan: mode=clean " in inc_text, inc_text
    assert metrics_file.read_text(encoding="utf-8") == saved_metrics

    # 5. --report --check-health 3600 exits 1 with the incomplete reason.
    r_health_inc = run_cli(["--report", "--check-health", "3600"])
    assert r_health_inc.returncode == 1, r_health_inc
    assert r_health_inc.stderr.strip() == "Unhealthy: cleanup did not finish (killed or still running).", r_health_inc.stderr
    assert r_health_inc.stdout == inc_text, r_health_inc.stdout

    # 6. --report --json shows "result":"incomplete" (and fails --check-health too).
    r_json_inc = run_cli(["--report", "--json", "--check-health", "3600"])
    assert r_json_inc.returncode == 1, r_json_inc
    assert r_json_inc.stderr.strip() == "Unhealthy: cleanup did not finish (killed or still running).", r_json_inc.stderr
    j_inc = json.loads(r_json_inc.stdout)
    assert j_inc["result"] == "incomplete", j_inc
    assert j_inc["cleaned"] is None and j_inc["skipped"] is None and j_inc["failed"] is None and j_inc["elapsed_seconds"] is None, j_inc

    # 7. --doctor prints WARN: last cleanup and --doctor --strict exits 1.
    r_doc = run_cli(["-c", str(c2), "--doctor"])
    assert r_doc.returncode == 0, r_doc
    assert "WARN: last cleanup: " in r_doc.stdout and " incomplete (started " in r_doc.stdout, r_doc.stdout

    r_doc_strict = run_cli(["-c", str(c2), "--doctor", "--strict", "--json"])
    assert r_doc_strict.returncode == 1, r_doc_strict
    dj = json.loads(r_doc_strict.stdout)
    assert dj["ready"] is False and dj["exit_code"] == 1, dj
    assert dj["last_cleanup"]["status"] == "warn" and dj["last_cleanup"]["result"].startswith("incomplete (started "), dj["last_cleanup"]

    # 8. A normal run afterward overwrites the incomplete report cleanly.
    rm_stub.unlink()
    r_finish = run_cli(["-c", str(c2), "--force", "--json"])
    assert r_finish.returncode == 0, r_finish
    jf = json.loads(r_finish.stdout)
    assert jf["result"] == "completed" and jf["cleaned"] == 1 and jf["failed"] == 0, jf
    assert run_cli(["--report", "--check-health", "3600"]).returncode == 0
finally:
    shutil.rmtree(tmp, ignore_errors=True)
PROVISIONAL_INCOMPLETE_PY
  echo -e "${RED}FAIL: Provisional Incomplete Report On SIGKILL test failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: provisional Result: incomplete report exposes SIGKILLed cleanups to --report --check-health, --report --json, and --doctor.${NC}"

# Audit unknown LINUX_CLEANER_* keys and invalid boolean values in --doctor,
# and verify the single-source-of-truth allowlist covers every key referenced
# in cleaner.sh.
echo -e "\n${BOLD}Test Case: Doctor Audits Unknown LINUX_CLEANER_* Keys And Invalid Booleans${NC}"
mkdir -p "$TEST_ENV_DIR"
if ! python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'DOCTOR_ENV_AUDIT_PY'; then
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

# 1. Single-source-of-truth allowlist completeness check against cleaner.sh.
src = pathlib.Path(cleaner).read_text(encoding="utf-8")
key_pat = re.compile(r"LINUX_CLEANER_[ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_]*")

def extract_readonly_array(text, name):
    m = re.search(rf"^readonly -a {re.escape(name)}=\((.*?)\n\)", text, re.M | re.S)
    assert m is not None, f"missing readonly array {name}"
    return [tok for tok in m.group(1).split() if tok]

known_list = extract_readonly_array(src, "CLEANER_KNOWN_ENV_KEYS")
bool_list = extract_readonly_array(src, "CLEANER_BOOLEAN_ENV_KEYS")
assert len(known_list) == len(set(known_list)), ("duplicate keys in CLEANER_KNOWN_ENV_KEYS", known_list)
assert len(bool_list) == len(set(bool_list)), ("duplicate keys in CLEANER_BOOLEAN_ENV_KEYS", bool_list)
known_set = set(known_list)
bool_set = set(bool_list)
assert bool_set.issubset(known_set), ("boolean keys missing from allowlist", bool_set - known_set)

# Strip both allowlist array definitions before scanning cleaner.sh for every
# referenced LINUX_CLEANER_* identifier.
src_without_lists = re.sub(
    r"^readonly -a CLEANER_(?:KNOWN|BOOLEAN)_ENV_KEYS=\(.*?\n\)",
    "",
    src,
    flags=re.M | re.S,
)
referenced = {k for k in key_pat.findall(src_without_lists) if k != "LINUX_CLEANER_"}
missing_from_allowlist = referenced - known_set
stale_in_allowlist = known_set - referenced
assert not missing_from_allowlist, f"keys referenced in cleaner.sh but missing from CLEANER_KNOWN_ENV_KEYS: {sorted(missing_from_allowlist)}"
assert not stale_in_allowlist, f"keys in CLEANER_KNOWN_ENV_KEYS never referenced in cleaner.sh: {sorted(stale_in_allowlist)}"

# Verify every boolean case mirror in cleaner.sh is in CLEANER_BOOLEAN_ENV_KEYS.
case_bool_keys = set(
    re.findall(
        r'^\s*case "\$\{(LINUX_CLEANER_[ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_]+):-\}" in\s*$',
        src_without_lists,
        flags=re.M,
    )
)
assert bool_set == case_bool_keys, (sorted(bool_set - case_bool_keys), sorted(case_bool_keys - bool_set))

# 2. Functional --doctor audit tests for timer env and monitor.env.
tmp = pathlib.Path(tempfile.mkdtemp(dir=test_env, prefix="doctor_env_audit_"))
try:
    home = tmp / "home"
    cfg_dir = home / ".config" / "linux-cleaner"
    bin_dir = tmp / "bin"
    cache_dir = home / ".cache" / "demo"
    for d in (cfg_dir, bin_dir, cache_dir):
        d.mkdir(parents=True, exist_ok=True)

    conf = tmp / "c.conf"
    conf.write_text(f"safe|Demo|{cache_dir}|demo cache|0||\n", encoding="utf-8")

    for helper in ("pgrep", "flock", "git"):
        hb = bin_dir / helper
        hb.write_text("#!/usr/bin/env bash\nexit 0\n", encoding="utf-8")
        hb.chmod(0o755)

    sc_state = tmp / "clean_timer_state"
    sc_state.write_text("enabled\n", encoding="utf-8")
    sc = bin_dir / "systemctl"
    sc.write_text(
        "#!/usr/bin/env bash\n"
        "if [[ \"${1:-}\" == \"--user\" && \"${2:-}\" == \"is-enabled\" ]]; then\n"
        "  case \"${3:-}\" in\n"
        f"    linux-cleaner-clean.timer) state=$(cat '{sc_state}'); echo \"$state\"; [[ \"$state\" == enabled ]] ;;\n"
        "    linux-cleaner-retention.timer) echo enabled; exit 0 ;;\n"
        "    linux-cleaner-monitor.timer) echo disabled; exit 1 ;;\n"
        "  esac\n"
        "  exit $?\n"
        "fi\n"
        "exit 1\n",
        encoding="utf-8",
    )
    sc.chmod(0o755)

    base_env = {
        k: v
        for k, v in os.environ.items()
        if not k.startswith(("LINUX_CLEANER_", "XDG_", "JOURNAL_STREAM"))
    }
    base_env.update({
        "HOME": str(home),
        "XDG_CONFIG_HOME": str(tmp / "xdg_cfg"),
        "XDG_STATE_HOME": str(home / "xdg_state"),
        "XDG_CACHE_HOME": str(tmp / "xdg_cache"),
        "PATH": f"{bin_dir}:{os.environ.get('PATH', '/usr/bin:/bin')}",
        "NO_COLOR": "1",
    })

    def run_doc(args, extra_env=None):
        env = dict(base_env)
        if extra_env:
            env.update(extra_env)
        return subprocess.run(
            ["bash", cleaner, "-c", str(conf), "--doctor", *args],
            env=env,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=30,
            check=False,
        )

    env_path = cfg_dir / "env"
    mon_path = cfg_dir / "monitor.env"

    # 2a. Unknown keys and invalid booleans warn in both env and monitor.env,
    # in text and JSON, and fail --strict. Duplicate unknown keys appear once.
    bad_content = (
        "# LINUX_CLEANER_COMMENTED_TYPO=1\n"
        "; LINUX_CLEANER_SEMICOLON_TYPO=1\n"
        "OTHER_VAR=on\n"
        "MY_LINUX_CLEANER_FOO=1\n"
        "LINUX_CLEANER_TRSH=1\n"
        "LINUX_CLEANER_TRSH=2\n"
        "LINUX_CLEANER_trash = 1\n"
        "LINUX_CLEANER_=1\n"
        "LINUX_CLEANER_TRASH=on\n"
        "LINUX_CLEANER_FORCE=True\n"
        "LINUX_CLEANER_QUIET=2\n"
        "LINUX_CLEANER_DEBUG=y\n"
        "LINUX_CLEANER_NO_SUDO=\"False\"\n"
        "LINUX_CLEANER_YES_DANGER=\"   \"\n"
        "LINUX_CLEANER_ALLOW_OUTSIDE_HOME='yes '\n"
        "LINUX_CLEANER_NOTIFY=\"1\n"
    )
    # Quoted spaces and the unmatched quote in NOTIFY are literal.
    env_path.write_text(bad_content, encoding="utf-8")
    mon_path.write_text(bad_content, encoding="utf-8")

    expected_probs = [
        "unknown key LINUX_CLEANER_TRSH",
        "unknown key LINUX_CLEANER_trash",
        "unknown key LINUX_CLEANER_",
        "invalid boolean LINUX_CLEANER_QUIET",
        "invalid boolean LINUX_CLEANER_DEBUG",
        "invalid boolean LINUX_CLEANER_NOTIFY",
        "invalid boolean LINUX_CLEANER_NO_SUDO",
        "invalid boolean LINUX_CLEANER_TRASH",
        "invalid boolean LINUX_CLEANER_FORCE",
        "invalid boolean LINUX_CLEANER_YES_DANGER",
        "invalid boolean LINUX_CLEANER_ALLOW_OUTSIDE_HOME",
    ]

    r_txt = run_doc([])
    assert r_txt.returncode == 0, (r_txt.returncode, r_txt.stdout, r_txt.stderr)
    r_strict_txt = run_doc(["--strict"])
    assert r_strict_txt.returncode == 1, (r_strict_txt.returncode, r_strict_txt.stdout, r_strict_txt.stderr)
    warn_lines = [ln for ln in r_txt.stdout.splitlines() if ln.startswith("WARN:")]
    plan_warns = [ln for ln in warn_lines if ln.startswith("WARN: daily timer plan:")]
    mon_warns = [ln for ln in warn_lines if ln.startswith("WARN: monitor env:")]
    assert len(plan_warns) == 1 and len(mon_warns) == 1, warn_lines
    for prob in expected_probs:
        assert prob in plan_warns[0], (prob, plan_warns[0])
        assert prob in mon_warns[0], (prob, mon_warns[0])
    assert "OTHER_VAR" not in r_txt.stdout and "MY_LINUX_CLEANER_FOO" not in r_txt.stdout, r_txt.stdout
    assert "COMMENTED_TYPO" not in r_txt.stdout and "SEMICOLON_TYPO" not in r_txt.stdout, r_txt.stdout

    r_json = run_doc(["--strict", "--json"])
    assert r_json.returncode == 1, (r_json.returncode, r_json.stdout, r_json.stderr)
    dj = json.loads(r_json.stdout)
    assert dj["ready"] is False and dj["exit_code"] == 1, dj
    assert dj["daily_timer_plan"]["status"] == "warn", dj["daily_timer_plan"]
    assert dj["monitor_env"]["status"] == "warn", dj["monitor_env"]
    assert dj["daily_timer_plan"]["problems"] == expected_probs, dj["daily_timer_plan"]["problems"]
    assert dj["monitor_env"]["problems"] == expected_probs, dj["monitor_env"]["problems"]
    assert dj["daily_timer_plan"]["problems"].count("unknown key LINUX_CLEANER_TRSH") == 1
    assert dj["monitor_env"]["problems"].count("unknown key LINUX_CLEANER_TRSH") == 1
    for prob in expected_probs:
        assert any(w.startswith("daily timer plan:") and prob in w for w in dj["warnings"]), (prob, dj["warnings"])
        assert any(w.startswith("monitor env:") and prob in w for w in dj["warnings"]), (prob, dj["warnings"])

    # 2b. All canonical boolean values (including empty values and padding outside quotes),
    # last-wins override, non-LINUX_CLEANER_* keys, and usable metrics paths pass --strict cleanly.
    (tmp / "metrics_dir").mkdir()
    valid_content = (
        "NO_COLOR=1\n"
        "CUSTOM_FLAG=on\n"
        "LINUX_CLEANER_QUIET=0\n"
        "LINUX_CLEANER_DEBUG=false\n"
        "LINUX_CLEANER_NOTIFY=FALSE\n"
        "LINUX_CLEANER_FAIL_FAST=yes\n"
        "LINUX_CLEANER_SKIP_ACTIONS=NO\n"
        "LINUX_CLEANER_NO_SUDO=1\n"
        "LINUX_CLEANER_SKIP_IF_LOCKED=true\n"
        "LINUX_CLEANER_JSON=TRUE\n"
        "LINUX_CLEANER_RETRY_FAILED=no\n"
        "LINUX_CLEANER_TRASH=on\n"
        "LINUX_CLEANER_TRASH =  \"YES\"  \n"
        "LINUX_CLEANER_FORCE=''\n"
        "LINUX_CLEANER_YES_DANGER=\"\"   \n"
        "LINUX_CLEANER_ALLOW_OUTSIDE_HOME=\n"
        "LINUX_CLEANER_EXCLUDE=*.log,*.tmp\n"
        f"LINUX_CLEANER_METRICS_FILE={tmp}/metrics_dir/cleanup.prom\n"
        f"LINUX_CLEANER_PREVIEW_METRICS_FILE={tmp}/metrics_dir/preview.prom\n"
    )
    env_path.write_text(valid_content, encoding="utf-8")
    mon_path.write_text(valid_content, encoding="utf-8")

    r_ok = run_doc(["--strict", "--json"])
    assert r_ok.returncode == 0, (r_ok.returncode, r_ok.stdout, r_ok.stderr)
    d_ok = json.loads(r_ok.stdout)
    assert d_ok["ready"] is True and d_ok["exit_code"] == 0, d_ok
    assert d_ok["daily_timer_plan"]["status"] == "ok" and d_ok["daily_timer_plan"]["problems"] == [], d_ok
    assert d_ok["monitor_env"]["status"] == "ok" and d_ok["monitor_env"]["problems"] == [], d_ok
    assert d_ok["warnings"] == [], d_ok["warnings"]
    assert list((tmp / "metrics_dir").iterdir()) == [], list((tmp / "metrics_dir").iterdir())

    # 2c. Disabled clean timer does not emit daily_timer_plan warnings for env,
    # while monitor.env is still audited.
    sc_state.write_text("disabled\n", encoding="utf-8")
    env_path.write_text("LINUX_CLEANER_TRSH=1\nLINUX_CLEANER_TRASH=on\n", encoding="utf-8")
    mon_path.unlink()
    r_dis_clean = run_doc(["--strict", "--json"])
    assert r_dis_clean.returncode == 0, (r_dis_clean.returncode, r_dis_clean.stdout, r_dis_clean.stderr)
    d_dis = json.loads(r_dis_clean.stdout)
    assert d_dis["daily_timer_plan"] is None and d_dis["warnings"] == [], d_dis

    mon_path.write_text("LINUX_CLEANER_TRSH=1\nLINUX_CLEANER_TRASH=on\n", encoding="utf-8")
    r_dis_mon = run_doc(["--strict", "--json"])
    assert r_dis_mon.returncode == 1, (r_dis_mon.returncode, r_dis_mon.stdout, r_dis_mon.stderr)
    d_dis_mon = json.loads(r_dis_mon.stdout)
    assert d_dis_mon["daily_timer_plan"] is None, d_dis_mon
    assert d_dis_mon["monitor_env"]["problems"] == [
        "unknown key LINUX_CLEANER_TRSH",
        "invalid boolean LINUX_CLEANER_TRASH",
    ], d_dis_mon["monitor_env"]

    # 2d. Turkish locale (tr_TR.UTF-8) handles I/i keys and boolean values safely.
    loc_out = subprocess.run(["locale", "-a"], capture_output=True, text=True, check=False).stdout
    if re.search(r"^tr_TR\.utf-?8$", loc_out, flags=re.M | re.I):
        sc_state.write_text("enabled\n", encoding="utf-8")
        env_path.write_text(
            "LINUX_CLEANER_INVAL_KEY=1\n"
            "LINUX_CLEANER_SKIP_IF_LOCKED=on\n"
            "LINUX_CLEANER_RETRY_FAILED=true\n",
            encoding="utf-8",
        )
        mon_path.unlink()
        r_tr = run_doc(["--strict", "--json"], extra_env={"LC_ALL": "tr_TR.UTF-8"})
        assert r_tr.returncode == 1, (r_tr.returncode, r_tr.stdout, r_tr.stderr)
        d_tr = json.loads(r_tr.stdout)
        assert d_tr["daily_timer_plan"]["problems"] == [
            "retry-failed has no failed targets",
            "unknown key LINUX_CLEANER_INVAL_KEY",
            "invalid boolean LINUX_CLEANER_SKIP_IF_LOCKED",
        ], d_tr["daily_timer_plan"]
finally:
    shutil.rmtree(tmp, ignore_errors=True)
DOCTOR_ENV_AUDIT_PY
  echo -e "${RED}FAIL: Doctor unknown key / invalid boolean audit test failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --doctor audits unknown LINUX_CLEANER_* keys and invalid boolean values in env and monitor.env, and allowlist covers every key in cleaner.sh.${NC}"

echo -e "\n${BOLD}Test Case: Quarantine Corrupted Sessions Prometheus Gauge${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'CORRUPTED_METRICS_PY'; then
import json
import os
import shutil
import stat
import subprocess
import sys
import time
from pathlib import Path

cleaner = sys.argv[1]
root = Path(sys.argv[2]) / "corrupted_q_metrics"
shutil.rmtree(root, ignore_errors=True)
home_dir = root / "home"
state_dir = root / "state"
q_base = home_dir / ".cache" / "linux-cleaner" / "quarantine"
mf = root / "metrics.prom"
home_dir.mkdir(parents=True)
state_dir.mkdir(parents=True)

base_env = {
    "HOME": str(home_dir),
    "XDG_STATE_HOME": str(state_dir),
    "PATH": os.environ["PATH"],
    "TMPDIR": os.environ.get("TMPDIR", "/tmp"),
    "NO_COLOR": "1",
}

def run_cmd(*args, metrics=True):
    env = dict(base_env)
    if metrics:
        env["LINUX_CLEANER_METRICS_FILE"] = str(mf)
    return subprocess.run([cleaner, *args], env=env, capture_output=True, text=True, check=False)

try:
    # 1. Absent quarantine directory -> 0 corrupted sessions with HELP/TYPE lines.
    demo_dir = home_dir / ".cache" / "demo_absent"
    demo_dir.mkdir(parents=True)
    (demo_dir / "a").write_text("x\n", encoding="utf-8")
    conf = root / "demo.conf"
    conf.write_text(f"safe|Demo|{demo_dir}|Demo cache|0||\n", encoding="utf-8")
    r0 = run_cmd("-c", str(conf), "--clean", "--force")
    assert r0.returncode == 0, r0
    lines0 = mf.read_text(encoding="utf-8").splitlines()
    assert "# HELP linux_cleaner_quarantine_corrupted_sessions Current number of corrupted quarantine sessions." in lines0, lines0
    assert "# TYPE linux_cleaner_quarantine_corrupted_sessions gauge" in lines0, lines0
    assert "linux_cleaner_quarantine_corrupted_sessions 0" in lines0, lines0

    # 2. Healthy quarantined session -> 0 corrupted sessions, matching --list-sessions --json.
    demo_dir.mkdir(parents=True, exist_ok=True)
    (demo_dir / "b").write_text("y\n", encoding="utf-8")
    r1 = run_cmd("-c", str(conf), "--clean", "--trash", "--force")
    assert r1.returncode == 0, r1
    ls1 = run_cmd("--list-sessions", "--json", metrics=False)
    assert ls1.returncode == 0, ls1
    assert json.loads(ls1.stdout)["corrupted_count"] == 0, ls1.stdout
    lines1 = mf.read_text(encoding="utf-8").splitlines()
    assert "linux_cleaner_quarantine_sessions 1" in lines1, lines1
    assert "linux_cleaner_quarantine_corrupted_sessions 0" in lines1, lines1

    # 3. Record-less session holding payload -> 1 corrupted session even on a succeeding cleanup.
    orphan_sess = q_base / "20260101-000000-1"
    orphan_sess.mkdir(parents=True)
    (orphan_sess / "0_orphan").write_text("orphan", encoding="utf-8")
    r2 = run_cmd("-c", str(conf), "--clean", "--force")
    assert r2.returncode == 0, r2
    ls2 = run_cmd("--list-sessions", "--json", metrics=False)
    assert ls2.returncode == 0, ls2
    assert json.loads(ls2.stdout)["corrupted_count"] == 1, ls2.stdout
    lines2 = mf.read_text(encoding="utf-8").splitlines()
    assert "linux_cleaner_last_run_success 1" in lines2, lines2
    assert "linux_cleaner_quarantine_sessions 2" in lines2, lines2
    assert "linux_cleaner_quarantine_corrupted_sessions 1" in lines2, lines2

    # 4. Inline retention purges the aged corrupted session -> gauge drops back to 0.
    old_ts = time.time() - 10 * 86400
    os.utime(orphan_sess, (old_ts, old_ts))
    r3 = run_cmd("-c", str(conf), "--clean", "--force", "--trash-keep-days", "7")
    assert r3.returncode == 0, r3
    assert not orphan_sess.exists(), "expired corrupted session should be purged by inline retention"
    ls3 = run_cmd("--list-sessions", "--json", metrics=False)
    assert ls3.returncode == 0, ls3
    assert json.loads(ls3.stdout)["corrupted_count"] == 0, ls3.stdout
    lines3 = mf.read_text(encoding="utf-8").splitlines()
    assert "linux_cleaner_quarantine_sessions 1" in lines3, lines3
    assert "linux_cleaner_quarantine_corrupted_sessions 0" in lines3, lines3

    # 5. Unreadable quarantine base omits the gauge with a warning without failing cleanup.
    if os.geteuid() != 0:
        os.chmod(q_base, 0o000)
        try:
            r_unr = run_cmd("-c", str(conf), "--clean", "--force")
            assert r_unr.returncode == 0, r_unr
            assert "omitting linux_cleaner_quarantine_sessions" in r_unr.stderr, r_unr.stderr
            assert "linux_cleaner_quarantine_corrupted_sessions" in r_unr.stderr, r_unr.stderr
            assert "linux_cleaner_quarantine_corrupted_sessions" not in mf.read_text(encoding="utf-8")
        finally:
            os.chmod(q_base, stat.S_IRWXU)

    # 6. Symlinked quarantine base omits the gauge with a warning without failing cleanup.
    shutil.rmtree(q_base)
    sym_target = root / "ext_quarantine"
    sym_target.mkdir()
    q_base.symlink_to(sym_target)
    r_sym = run_cmd("-c", str(conf), "--clean", "--force")
    assert r_sym.returncode == 0, r_sym
    assert "omitting linux_cleaner_quarantine_bytes" in r_sym.stderr, r_sym.stderr
    assert "linux_cleaner_quarantine_corrupted_sessions" not in mf.read_text(encoding="utf-8")
finally:
    if q_base.exists() and not q_base.is_symlink():
        os.chmod(q_base, stat.S_IRWXU)
    shutil.rmtree(root, ignore_errors=True)
CORRUPTED_METRICS_PY
  echo -e "${RED}FAIL: Quarantine Corrupted Sessions Prometheus Gauge test failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: LINUX_CLEANER_METRICS_FILE exports linux_cleaner_quarantine_corrupted_sessions accurately.${NC}"

echo -e "\n${BOLD}Test Case: Restore Rejects Duplicate Completed Staging Claims${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$MOCK_HOME" "$TEST_ENV_DIR" <<'DUP_STAGING_PY'; then
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

cleaner, home, work = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3])
base = home / ".cache" / "linux-cleaner" / "quarantine"
cfg = work / "dup_staging.conf"
dummy = home / "dup_dummy"
dummy.mkdir(parents=True, exist_ok=True)
cfg.write_text(f"safe|DupDummy|{dummy}|dummy target|0||\n", encoding="utf-8")
owner = f"false|{os.getuid()}|{os.getgid()}"
env = {
    "HOME": str(home),
    "XDG_STATE_HOME": str(work / "state"),
    "PATH": f"{work}/bin:{os.environ['PATH']}",
    "TMPDIR": os.environ.get("TMPDIR", "/tmp"),
    "NO_COLOR": "1",
    "TEST_ENV_DIR": str(work),
}

def run(*args, rc=0, extra_env=None):
    run_env = dict(env)
    if extra_env:
        run_env.update(extra_env)
    p = subprocess.run([cleaner, *args], env=run_env, stdin=subprocess.DEVNULL,
                       capture_output=True, text=True, timeout=30, check=False)
    assert p.returncode == rc, (args, p.returncode, p.stdout, p.stderr)
    return p

def snapshot(d):
    return {
        str(p.relative_to(d)): (None if p.is_dir() else p.read_bytes())
        for p in sorted(d.rglob("*"))
    }

def stub(name, script):
    path = work / "bin" / name
    path.write_text("#!/usr/bin/env bash\nset -eu\n" + script, encoding="utf-8")
    path.chmod(0o755)
    return path

# 1. Exact duplicate staging claim (and trailing-slash alias) across completed full rows.
s_dup = base / "2026-03-01_00-00-00"
(s_dup / "0_Shared").mkdir(parents=True)
(s_dup / "0_Shared" / "data").write_text("sole payload\n", encoding="utf-8")
orig_a = home / "dup_a"
orig_b = home / "dup_b"
orig_a_existing = home / "dup_a_existing"
orig_a_existing.write_text("live destination\n", encoding="utf-8")
meta_dup_text = (
    f"full|0_Shared|{orig_a}|{owner}\n"
    f"full|0_Shared/|{orig_b}|{owner}\n"
)
(s_dup / "quarantine.meta").write_text(meta_dup_text, encoding="utf-8")

# 2. Ancestor / descendant completed staging claims (full + aged).
s_nest = base / "2026-03-02_00-00-00"
(s_nest / "0_Tree" / "sub").mkdir(parents=True)
(s_nest / "0_Tree" / "sub" / "leaf").write_text("nested leaf\n", encoding="utf-8")
nest_a = home / "nest_a"
nest_b = home / "nest_b"
meta_nest_text = (
    f"full|0_Tree|{nest_a}|{owner}\n"
    f"aged|0_Tree/sub|{nest_b}|{owner}\n"
)
(s_nest / "quarantine.meta").write_text(meta_nest_text, encoding="utf-8")

# 3. aged-restored colliding with aged on the same staging root.
s_ar = base / "2026-03-03_00-00-00"
(s_ar / "0_Ar").mkdir(parents=True)
ar_a = home / "ar_a"
ar_b = home / "ar_b"
meta_ar_text = (
    f"aged-restored|0_Ar|{ar_a}|{owner}\n"
    f"aged|0_Ar|{ar_b}|{owner}\n"
)
(s_ar / "quarantine.meta").write_text(meta_ar_text, encoding="utf-8")

# 4. Two full rows where one looks already-restored (payload absent, orig exists)
#    and another claims the same staging root.
s_alr = base / "2026-03-04_00-00-00"
s_alr.mkdir(parents=True)
alr_b = home / "alr_b"
meta_alr_text = (
    f"full|0_Gone|{orig_a_existing}|{owner}\n"
    f"full|0_Gone|{alr_b}|{owner}\n"
)
(s_alr / "quarantine.meta").write_text(meta_alr_text, encoding="utf-8")

# 5. Comment line with same staging root does NOT create a false collision.
s_ok = base / "2026-03-05_00-00-00"
(s_ok / "0_Clean").mkdir(parents=True)
(s_ok / "0_Clean" / "f").write_text("clean\n", encoding="utf-8")
clean_orig = home / "clean_orig"
(s_ok / "quarantine.meta").write_text(
    f"# full|0_Clean|{home}/commented|{owner}\n"
    f"full|0_Clean|{clean_orig}|{owner}\n",
    encoding="utf-8",
)

# Audit surfaces: --list-sessions (text & JSON), --purge-sessions --dry-run --json, --doctor --strict --json.
lj = json.loads(run("--list-sessions", "--json").stdout)
assert lj["corrupted_count"] == 4, lj
by_ts = {s["timestamp"]: s for s in lj["sessions"]}
for ts in (s_dup.name, s_nest.name, s_ar.name, s_alr.name):
    assert by_ts[ts]["healthy"] is False and by_ts[ts]["problem_record_count"] == 2, (ts, by_ts[ts])
assert by_ts[s_ok.name]["healthy"] is True and by_ts[s_ok.name]["problem_record_count"] == 0, by_ts[s_ok.name]

ls_txt = run("--list-sessions").stdout
assert ls_txt.count("Corrupted: 2 problem record(s)") == 4, ls_txt

pj = json.loads(run("--purge-sessions", "all", "--dry-run", "--json").stdout)
assert pj["corrupted_count"] == 4, pj
p_by_ts = {s["timestamp"]: s for s in pj["sessions"]}
for ts in (s_dup.name, s_nest.name, s_ar.name, s_alr.name):
    assert p_by_ts[ts]["healthy"] is False and p_by_ts[ts]["problem_record_count"] == 2, (ts, p_by_ts[ts])

dj = json.loads(run("--config", str(cfg), "--doctor", "--strict", "--json", rc=1).stdout)
assert dj["quarantine"]["corrupted_count"] == 4 and dj["ready"] is False, dj

# Preview & real restore for colliding sessions: with and without --only/--only-exact/--backup-conflicts.
for sess, first_orig, second_orig in (
    (s_dup, orig_a, orig_b),
    (s_nest, nest_a, nest_b),
    (s_ar, ar_a, ar_b),
    (s_alr, orig_a_existing, alr_b),
):
    before = snapshot(sess)
    # Full preview JSON
    p_all = run("--restore", sess.name, "--dry-run", "--json")
    assert p_all.stderr == "", p_all
    d_all = json.loads(p_all.stdout)
    assert d_all["healthy"] is False and d_all["problem_record_count"] == 2, (sess.name, d_all)
    assert [r["status"] for r in d_all["records"]] == ["conflict", "conflict"], (sess.name, d_all)
    assert d_all["counts"]["conflict"] == 2, (sess.name, d_all)

    # Human preview
    p_txt = run("--restore", sess.name, "--dry-run")
    assert f"conflict  {first_orig}" in p_txt.stdout and f"conflict  {second_orig}" in p_txt.stdout, p_txt
    assert "manual inspection" in p_txt.stderr, p_txt

    # Selective preview (--only-exact) on each colliding row
    for sel in (first_orig, second_orig):
        p_sel = json.loads(run("--restore", sess.name, "--dry-run", "--json", "--only-exact", str(sel)).stdout)
        assert [r["status"] for r in p_sel["records"]] == ["conflict"], (sess.name, sel, p_sel)

    # Backup-conflicts preview still reports conflict
    p_bak = json.loads(run("--restore", sess.name, "--dry-run", "--json", "--backup-conflicts").stdout)
    assert [r["status"] for r in p_bak["records"]] == ["conflict", "conflict"], (sess.name, p_bak)

    # Real restore: full, --only, --only-exact (first & second), --backup-conflicts
    for extra in (
        [],
        ["--only", second_orig.name],
        ["--only-exact", str(first_orig)],
        ["--only-exact", str(second_orig)],
        ["--only-exact", str(first_orig), "--backup-conflicts"],
        ["--backup-conflicts"],
    ):
        r = run("--restore", sess.name, *extra, rc=1)
        assert "manual inspection" in r.stderr, (sess.name, extra, r)
        assert snapshot(sess) == before, (sess.name, extra)

assert not orig_a.exists() and not orig_b.exists()
assert not nest_a.exists() and not nest_b.exists()
assert not ar_a.exists() and not ar_b.exists()
assert not alr_b.exists() and orig_a_existing.read_text(encoding="utf-8") == "live destination\n"
assert not list(home.glob("*.pre-restore-*"))

# Comment-only sibling restores cleanly.
run("--restore", s_ok.name)
assert (clean_orig / "f").read_text(encoding="utf-8") == "clean\n" and not s_ok.exists()

# 6. Non-colliding sibling alongside colliding rows (including same-prefix staging root):
#    only the colliding rows count as problems; restoring the healthy sibling retires only it.
s_mix = base / "2026-03-06_00-00-00"
(s_mix / "0_Pay").mkdir(parents=True)
(s_mix / "0_Pay" / "v").write_text("keep colliding\n", encoding="utf-8")
(s_mix / "0_Pay_ok").mkdir(parents=True)
(s_mix / "0_Pay_ok" / "v").write_text("restore healthy\n", encoding="utf-8")
mix_a = home / "mix_a"
mix_b = home / "mix_b"
mix_ok = home / "mix_ok"
row_mix_a = f"full|0_Pay|{mix_a}|{owner}\n"
row_mix_b = f"full|0_Pay/sub|{mix_b}|{owner}\n"
row_mix_ok = f"full|0_Pay_ok|{mix_ok}|{owner}\n"
(s_mix / "quarantine.meta").write_text(row_mix_a + row_mix_b + row_mix_ok, encoding="utf-8")

pm = json.loads(run("--restore", s_mix.name, "--dry-run", "--json").stdout)
assert pm["problem_record_count"] == 2 and pm["healthy"] is False, pm
assert [r["status"] for r in pm["records"]] == ["conflict", "conflict", "would_restore"], pm

# Full restore restores mix_ok, refuses mix_a & mix_b, and reconciles only mix_ok out.
r_mix = run("--restore", s_mix.name, rc=1)
assert "manual inspection" in r_mix.stderr, r_mix
assert (mix_ok / "v").read_text(encoding="utf-8") == "restore healthy\n"
assert not mix_a.exists() and not mix_b.exists()
assert (s_mix / "0_Pay" / "v").read_text(encoding="utf-8") == "keep colliding\n"
assert not (s_mix / "0_Pay_ok").exists()
assert (s_mix / "quarantine.meta").read_text(encoding="utf-8") == row_mix_a + row_mix_b

# Selective restore of healthy sibling also retains both colliding rows untouched.
shutil.rmtree(mix_ok)
(s_mix / "0_Pay_ok").mkdir()
(s_mix / "0_Pay_ok" / "v").write_text("restore healthy 2\n", encoding="utf-8")
(s_mix / "quarantine.meta").write_text(row_mix_a + row_mix_b + row_mix_ok, encoding="utf-8")
run("--restore", s_mix.name, "--only-exact", str(mix_ok))
assert (mix_ok / "v").read_text(encoding="utf-8") == "restore healthy 2\n"
assert (s_mix / "quarantine.meta").read_text(encoding="utf-8") == row_mix_a + row_mix_b
assert (s_mix / "0_Pay" / "v").read_text(encoding="utf-8") == "keep colliding\n"

# 7. Per-record aged checkpoint and completed reconciliation: a completed row
#    claiming the same staging name appended mid-restore must neither be rewritten
#    to aged-restored nor retired by reconciliation.
s_rec = base / "2026-03-07_00-00-00"
(s_rec / "payload").mkdir(parents=True)
(s_rec / "payload" / "leaf").write_text("aged data\n", encoding="utf-8")
rec_a = home / "rec_aged_a"
rec_b = home / "rec_aged_b"
rec_c = home / "rec_full_c"
row_rec_a = f"aged|payload|{rec_a}|{owner}\n"
row_rec_b = f"aged|payload|{rec_b}|{owner}\n"
row_rec_c = f"full|payload|{rec_c}|{owner}\n"
(s_rec / "quarantine.meta").write_text(row_rec_a, encoding="utf-8")
py_stub = stub("python3", f"""
"{sys.executable}" "$@"
meta="{s_rec}/quarantine.meta"
if [[ "$*" == *"# payload-move-noreplace"* && "${{@: -2:1}}" == "{s_rec}/payload/leaf" ]]; then
  printf '%s\\n%s\\n' "$ROW_B" "$ROW_C" >> "$meta"
elif [[ "${{!#}}" == "$meta" ]] && grep -q '^aged-restored|' "$meta"; then
  cp -- "$meta" "$TEST_ENV_DIR/rec_checkpoint"
fi
""")
mv_stub = stub("mv", f"""
/usr/bin/mv "$@"
meta="{s_rec}/quarantine.meta"
if [[ "$*" == *"--no-copy"* && "${{@: -2:1}}" == "{s_rec}/payload/leaf" ]]; then
  printf '%s\\n%s\\n' "$ROW_B" "$ROW_C" >> "$meta"
elif [[ "${{!#}}" == "$meta" ]] && grep -q '^aged-restored|' "$meta"; then
  cp -- "$meta" "$TEST_ENV_DIR/rec_checkpoint"
fi
""")
try:
    run("--restore", s_rec.name, "--only-exact", str(rec_a),
        extra_env={"ROW_B": row_rec_b.rstrip("\n"), "ROW_C": row_rec_c.rstrip("\n")})
finally:
    py_stub.unlink()
    mv_stub.unlink()
assert (rec_a / "leaf").read_text(encoding="utf-8") == "aged data\n"
assert (work / "rec_checkpoint").read_text(encoding="utf-8") == (
    f"aged-restored|payload|{rec_a}|{owner}\n" + row_rec_b + row_rec_c
)
assert (s_rec / "quarantine.meta").read_text(encoding="utf-8") == row_rec_b + row_rec_c

# 8. Per-record completed full reconciliation: an appended completed full row
#    with the same staging name (or even an exact duplicate line) is retained.
s_frec = base / "2026-03-08_00-00-00"
s_frec.mkdir(parents=True)
(s_frec / "payload").write_text("full data\n", encoding="utf-8")
frec_a = home / "frec_a"
frec_b = home / "frec_b"
row_frec_a = f"full|payload|{frec_a}|{owner}\n"
row_frec_b = f"full|payload|{frec_b}|{owner}\n"
(s_frec / "quarantine.meta").write_text(row_frec_a, encoding="utf-8")
py_stub = stub("python3", f"""
"{sys.executable}" "$@"
meta="{s_frec}/quarantine.meta"
if [[ "$*" == *"# payload-move-noreplace"* && "${{@: -2:1}}" == "{s_frec}/payload" ]]; then
  printf '%s\\n%s\\n' "$ROW_B" "$ROW_A" >> "$meta"
fi
""")
mv_stub = stub("mv", f"""
/usr/bin/mv "$@"
meta="{s_frec}/quarantine.meta"
if [[ "$*" == *"--no-copy"* && "${{@: -2:1}}" == "{s_frec}/payload" ]]; then
  printf '%s\\n%s\\n' "$ROW_B" "$ROW_A" >> "$meta"
fi
""")
try:
    run("--restore", s_frec.name, "--only-exact", str(frec_a),
        extra_env={"ROW_A": row_frec_a.rstrip("\n"), "ROW_B": row_frec_b.rstrip("\n")})
finally:
    py_stub.unlink()
    mv_stub.unlink()
assert frec_a.read_text(encoding="utf-8") == "full data\n"
assert (s_frec / "quarantine.meta").read_text(encoding="utf-8") == row_frec_b + row_frec_a

# 9. Privileged colliding completed rows report conflict (not requires_root) under --no-sudo
#    and fail real --restore without invoking sudo.
s_priv = base / "2026-03-09_00-00-00"
(s_priv / "0_Root").mkdir(parents=True)
(s_priv / "0_Root" / "f").write_text("root payload\n", encoding="utf-8")
priv_a = home / "priv_a"
priv_b = home / "priv_b"
(s_priv / "quarantine.meta").write_text(
    f"full|0_Root|{priv_a}|true|0|0\n"
    f"full|0_Root/sub|{priv_b}|true|0|0\n",
    encoding="utf-8",
)
before_priv = snapshot(s_priv)
sudo_log = work / "dup_sudo.log"
p_priv = json.loads(run("--restore", s_priv.name, "--dry-run", "--no-sudo", "--json").stdout)
assert p_priv["healthy"] is False and p_priv["problem_record_count"] == 2, p_priv
assert [r["status"] for r in p_priv["records"]] == ["conflict", "conflict"], p_priv
assert p_priv["counts"]["requires_root"] == 0 and p_priv["counts"]["conflict"] == 2, p_priv
r_priv = run("--restore", s_priv.name, rc=1, extra_env={"MOCK_SUDO_LOG": str(sudo_log)})
assert "manual inspection" in r_priv.stderr and not sudo_log.exists(), (r_priv, sudo_log.exists())
assert snapshot(s_priv) == before_priv and not priv_a.exists() and not priv_b.exists()
DUP_STAGING_PY
  echo -e "${RED}FAIL: Restore Rejects Duplicate Completed Staging Claims failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: audit, preview, and restore reject duplicate completed staging claims and reconcile completed rows per record.${NC}"

echo -e "\n${BOLD}Test Case: Cross-Filesystem Move Preserves Late Rival Destination${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$MOCK_HOME" "$TEST_ENV_DIR" <<'XFS_RIVAL_PY'; then
import json
import os
import re
import shlex
import shutil
import signal
import socket
import stat
import subprocess
import sys
import tempfile
import time
from pathlib import Path

cleaner, home, work = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3])
base = home / ".cache" / "linux-cleaner" / "quarantine"
owner = f"false|{os.getuid()}|{os.getgid()}"
real_py = sys.executable
real_mv = shutil.which("mv")
real_cp = shutil.which("cp")
real_rm = shutil.which("rm")
real_stat = shutil.which("stat")
real_realpath = shutil.which("realpath")
strace_bin = shutil.which("strace")

env = {
    "HOME": str(home),
    "XDG_STATE_HOME": str(work / "state"),
    "PATH": f"{work}/bin:{os.environ['PATH']}",
    "TMPDIR": os.environ.get("TMPDIR", "/tmp"),
    "NO_COLOR": "1",
    "TEST_ENV_DIR": str(work),
}

def run_cmd(*args, rc=0, extra_env=None):
    run_env = dict(env)
    if extra_env:
        run_env.update(extra_env)
    p = subprocess.run([cleaner, *args], env=run_env, stdin=subprocess.DEVNULL,
                       capture_output=True, text=True, timeout=30, check=False)
    assert p.returncode == rc, (args, p.returncode, p.stdout, p.stderr)
    return p

def stub(name, script):
    path = work / "bin" / name
    path.write_text("#!/usr/bin/env bash\nset -eu\n" + script, encoding="utf-8")
    path.chmod(0o755)
    return path

def reset_quarantine():
    if base.exists():
        for p in sorted(base.rglob("*"), reverse=True):
            if p.is_dir() and not p.is_symlink():
                try:
                    p.chmod(0o700)
                except OSError:
                    pass
                p.rmdir()
            else:
                p.unlink()
        base.rmdir()

def no_stage_left(directory):
    return not list(directory.glob(".cleaner-stage.*"))

def writable_xdev_dir(reference):
    """First writable directory on another filesystem than reference, or None."""
    try:
        candidates = [tempfile.gettempdir()]
    except OSError:
        candidates = []
    candidates.append("/tmp")
    ref_dev = os.stat(reference).st_dev
    for cand in candidates:
        try:
            if not os.path.isdir(cand) or os.stat(cand).st_dev == ref_dev:
                continue
        except OSError:
            continue
        if os.access(cand, os.W_OK | os.X_OK):
            return cand
    return None

# Probe whether strace syscall injection works in this environment.
strace_ok = False
if strace_bin:
    probe_src = work / "strace_probe_src"
    probe_dst = work / "strace_probe_dst"
    probe_src.write_text("p", encoding="utf-8")
    probe_res = subprocess.run(
        [strace_bin, "-qq", "-o", "/dev/null",
         "-e", "inject=renameat2:error=EXDEV:when=1",
         real_py, "-IBS", "-c",
         "import ctypes, errno, os, sys; libc=ctypes.CDLL(None, use_errno=True); "
         "fn=libc.renameat2; fn.argtypes=[ctypes.c_int,ctypes.c_char_p,ctypes.c_int,ctypes.c_char_p,ctypes.c_uint]; "
         "fn.restype=ctypes.c_int; ctypes.set_errno(0); "
         "rc=fn(-100, os.fsencode(sys.argv[1]), -100, os.fsencode(sys.argv[2]), 1); "
         "sys.exit(0 if rc==-1 and ctypes.get_errno()==errno.EXDEV else 1)",
         str(probe_src), str(probe_dst)],
        capture_output=True, text=True, timeout=10, check=False,
    )
    strace_ok = probe_res.returncode == 0 and probe_src.exists() and not probe_dst.exists()
    probe_src.unlink(missing_ok=True)
    probe_dst.unlink(missing_ok=True)

assert strace_ok, "strace renameat2 EXDEV injection is required to exercise late rival races"

def run_with_late_rival(args, match_src, rival_content, expected_stage_parent=None,
                        rival_symlink=None, extra_env=None, expected_rc=1, match_dest=None):
    dest_file = work / "xfs_rival.dest"
    stage_log = work / "xfs_rival.stage"
    dest_file.unlink(missing_ok=True)
    stage_log.unlink(missing_ok=True)
    if match_dest is not None:
        src_cond = f'"$src" == "{match_src}"* && "$dest" == "{match_dest}"'
        mv_cond = f'"${{@: -2:1}}" == "{match_src}"* && "${{!#}}" == "{match_dest}"'
        cp_src_cond = f'"$src" == "{match_src}"*'
    else:
        src_cond = f'"$src" == "{match_src}"'
        mv_cond = f'"${{@: -2:1}}" == "{match_src}"'
        cp_src_cond = f'"$src" == "{match_src}"'
    py_stub = stub("python3", f"""
src="${{@: -2:1}}" dest="${{!#}}"
if [[ "$*" == *"# payload-move-noreplace"* && {src_cond} ]]; then
  printf '%s' "$dest" > "{dest_file}"
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=EXDEV:when=1 "{real_py}" "$@"
fi
exec "{real_py}" "$@"
""")
    mv_stub = stub("mv", f"""
if [[ "$*" == *"--no-copy"* && {mv_cond} ]]; then
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=EXDEV:when=1 "{real_mv}" "$@"
fi
exec "{real_mv}" "$@"
""")
    if rival_symlink is not None:
        plant_cmd = f'ln -s -- {shlex.quote(rival_symlink)} "$dest"'
    else:
        plant_cmd = f'printf %s {shlex.quote(rival_content)} > "$dest"'
    cp_stub = stub("cp", f"""
src_arg="${{@: -2:1}}" stage_p="${{!#}}"
src="$src_arg"
if [[ "$src_arg" == /proc/self/fd/*/* ]]; then
  src_rest="${{src_arg#/proc/self/fd/}}"
  src_parent_abs=$(readlink "/proc/$$/fd/${{src_rest%%/*}}")
  src="${{src_parent_abs%/}}/${{src_rest#*/}}"
fi
if [[ "$src_arg" == /proc/self/fd/*/* && {cp_src_cond} && "$stage_p" == /proc/self/fd/*/p && -f "{dest_file}" ]]; then
  # The mover hands cp both its pinned source parent and staging directory as inherited fds.
  stage_fd="${{stage_p#/proc/self/fd/}}"
  stage_abs=$(readlink "/proc/$$/fd/${{stage_fd%/p}}")
  stage_dir="${{stage_abs##*/}}"
  stage_mode=$("{real_stat}" -c '%a' -- "$stage_abs")
  printf '%s|%s|%s\\n' "${{stage_abs%/*}}" "$stage_dir" "$stage_mode" > "{stage_log}"
  dest=$(cat "{dest_file}")
  {plant_cmd}
fi
exec "{real_cp}" "$@"
""")
    try:
        res = run_cmd(*args, rc=expected_rc, extra_env=extra_env)
    finally:
        py_stub.unlink(missing_ok=True)
        mv_stub.unlink(missing_ok=True)
        cp_stub.unlink(missing_ok=True)
    assert dest_file.exists(), ("mover was not invoked", res)
    assert stage_log.exists(), ("expected exclusive staging directory during EXDEV cp", res)
    stage_pwd, stage_dir, stage_mode = stage_log.read_text(encoding="utf-8").strip().split("|")
    assert stage_dir.startswith(".cleaner-stage."), stage_dir
    assert stage_mode == "700", stage_mode
    dest_path = Path(dest_file.read_text(encoding="utf-8"))
    want_parent = expected_stage_parent if expected_stage_parent is not None else dest_path.parent
    assert Path(stage_pwd).resolve() == Path(want_parent).resolve(), (stage_pwd, want_parent)
    return res, dest_path

# 1. Unprivileged whole-target single-file quarantine (move_pending_payload via quarantine_move_full).
#    STAGEDIR must live in quarantine root beside the session, never inside the session.
reset_quarantine()
src_full = home / "xfs_full_file"
src_full.write_text("source-full-payload\n", encoding="utf-8")
cfg_full = work / "xfs_full.conf"
cfg_full.write_text(f"safe|Xfs Full|{src_full}|single file xfs|0||\n", encoding="utf-8")
res_full, dest_full = run_with_late_rival(
    ["--config", str(cfg_full), "--clean", "--trash", "--force"],
    match_src=str(src_full),
    rival_content="precious-rival-full\n",
    expected_stage_parent=base,
)
sess_full, = base.iterdir()
assert dest_full == sess_full / "0_Xfs_Full", dest_full
assert dest_full.read_text(encoding="utf-8") == "precious-rival-full\n", dest_full.read_text()
assert src_full.read_text(encoding="utf-8") == "source-full-payload\n"
assert no_stage_left(base) and no_stage_left(sess_full), (list(base.iterdir()), list(sess_full.iterdir()))
meta_full = (sess_full / "quarantine.meta").read_text(encoding="utf-8")
assert meta_full.startswith("pending-full|0_Xfs_Full|") and meta_full.endswith("|manual\n"), meta_full

# 2. Unprivileged aged single-file quarantine (move_pending_payload in aged loop).
#    STAGEDIR must live in quarantine root beside the session, never inside 0_Aged subtrees.
reset_quarantine()
aged_unpriv = home / "xfs_aged_unpriv"
(aged_unpriv / "sub").mkdir(parents=True)
aged_file = aged_unpriv / "sub" / "old.txt"
aged_file.write_text("source-aged-unpriv\n", encoding="utf-8")
os.utime(aged_file, (1, 1))
cfg_aged = work / "xfs_aged_unpriv.conf"
cfg_aged.write_text(f"safe|Xfs Aged|{aged_unpriv}|aged unpriv xfs|5||\n", encoding="utf-8")
res_aged, dest_aged = run_with_late_rival(
    ["--config", str(cfg_aged), "--clean", "--trash", "--force", "--no-sudo"],
    match_src=str(aged_file),
    rival_content="precious-rival-aged\n",
    expected_stage_parent=base,
)
sess_aged, = base.iterdir()
assert dest_aged == sess_aged / "0_Xfs_Aged" / "sub" / "old.txt", dest_aged
assert dest_aged.read_text(encoding="utf-8") == "precious-rival-aged\n"
assert aged_file.read_text(encoding="utf-8") == "source-aged-unpriv\n"
assert no_stage_left(base) and no_stage_left(sess_aged) and no_stage_left(dest_aged.parent)
meta_aged = (sess_aged / "quarantine.meta").read_text(encoding="utf-8")
assert meta_aged.startswith("pending-aged|0_Xfs_Aged|") and meta_aged.endswith("|manual\n"), meta_aged

# 3. Privileged aged single-file quarantine (quarantine_privileged_aged_move).
#    STAGEDIR must live in quarantine root beside the session.
if os.geteuid() != 0:
    reset_quarantine()
    aged_priv = home / "xfs_aged_priv"
    (aged_priv / "sub").mkdir(parents=True)
    priv_file = aged_priv / "sub" / "old.txt"
    priv_file.write_text("source-aged-priv\n", encoding="utf-8")
    os.utime(priv_file, (1, 1))
    aged_priv.chmod(0)
    cfg_priv = work / "xfs_aged_priv.conf"
    cfg_priv.write_text(f"safe|Xfs Priv|{aged_priv}|aged priv xfs|5||\n", encoding="utf-8")
    try:
        res_priv, dest_priv = run_with_late_rival(
            ["--config", str(cfg_priv), "--clean", "--trash", "--force"],
            match_src=str(priv_file),
            rival_content="precious-rival-priv\n",
            expected_stage_parent=base,
            extra_env={"MOCK_SUDO_UNLOCK_PATH": str(aged_priv)},
        )
    finally:
        aged_priv.chmod(0o700)
    sess_priv, = base.iterdir()
    assert dest_priv == sess_priv / "0_Xfs_Priv" / "sub" / "old.txt", dest_priv
    assert dest_priv.read_text(encoding="utf-8") == "precious-rival-priv\n"
    assert priv_file.read_text(encoding="utf-8") == "source-aged-priv\n"
    assert no_stage_left(base) and no_stage_left(sess_priv) and no_stage_left(dest_priv.parent)
    meta_priv = (sess_priv / "quarantine.meta").read_text(encoding="utf-8")
    assert meta_priv.startswith("pending-aged|0_Xfs_Priv|") and "|true|" in meta_priv and meta_priv.endswith("|manual\n"), meta_priv

# 4. Restore (_restore_move_noreplace): full single-file, aged leaf (regular rival and dangling-symlink rival).
#    STAGEDIR lives in destination parent.
for case_kind, use_sudo_str, rival_sym in (
    ("full", "false", None),
    ("aged", "false", None),
    ("aged", "true", "/nonexistent-rival-target"),
):
    reset_quarantine()
    sess_r = base / "2026-04-01_00-00-00"
    orig_r = home / f"restore_rival_{case_kind}_{use_sudo_str}"
    if case_kind == "full":
        sess_r.mkdir(parents=True)
        src_r = sess_r / "0_Payload"
        src_r.write_text("quarantined-restore-data\n", encoding="utf-8")
        dest_expect = orig_r
    else:
        (sess_r / "0_Payload" / "sub").mkdir(parents=True)
        src_r = sess_r / "0_Payload" / "sub" / "leaf.txt"
        src_r.write_text("quarantined-restore-data\n", encoding="utf-8")
        dest_expect = orig_r / "sub" / "leaf.txt"
    rec_r = f"{case_kind}|0_Payload|{orig_r}|{use_sudo_str}|{os.getuid()}|{os.getgid()}\n"
    (sess_r / "quarantine.meta").write_text(rec_r, encoding="utf-8")
    ops_log = home / f"xfs_ops_{case_kind}_{use_sudo_str}.log"
    ops_log.unlink(missing_ok=True)
    res_r, dest_r = run_with_late_rival(
        ["--restore", sess_r.name, "--log", str(ops_log)],
        match_src=str(src_r),
        rival_content="precious-restore-rival\n",
        rival_symlink=rival_sym,
    )
    assert dest_r == dest_expect, (dest_r, dest_expect)
    if rival_sym is not None:
        assert dest_r.is_symlink() and os.readlink(dest_r) == rival_sym
    else:
        assert dest_r.read_text(encoding="utf-8") == "precious-restore-rival\n"
    assert src_r.read_text(encoding="utf-8") == "quarantined-restore-data\n"
    assert no_stage_left(dest_r.parent), list(dest_r.parent.iterdir())
    assert (sess_r / "quarantine.meta").read_text(encoding="utf-8") == rec_r
    assert f"path='{orig_r}' outcome=conflict" in ops_log.read_text(encoding="utf-8")

# 5. Directory restore (_restore_move_noreplace): EXDEV + late rival created mid-cp before publish.
reset_quarantine()
sess_dir = base / "2026-04-02_00-00-00"
orig_dir = home / "restore_rival_dir"
(sess_dir / "0_Dir" / "sub").mkdir(parents=True)
(sess_dir / "0_Dir" / "sub" / "item.txt").write_text("dir-payload\n", encoding="utf-8")
rec_dir = f"full|0_Dir|{orig_dir}|{owner}\n"
(sess_dir / "quarantine.meta").write_text(rec_dir, encoding="utf-8")
py_dir_stub = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* && "${{@: -2:1}}" == "{sess_dir}/0_Dir" ]]; then
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=EXDEV:when=1 "{real_py}" "$@"
fi
exec "{real_py}" "$@"
""")
mv_dir_stub = stub("mv", f"""
if [[ "$*" == *"--no-copy"* && "${{@: -2:1}}" == "{sess_dir}/0_Dir" ]]; then
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=EXDEV:when=1 "{real_mv}" "$@"
fi
exec "{real_mv}" "$@"
""")
cp_dir_stub = stub("cp", f"""
src_arg="${{@: -2:1}}" stage_p="${{!#}}"
src="$src_arg"
if [[ "$src_arg" == /proc/self/fd/*/* ]]; then
  src_rest="${{src_arg#/proc/self/fd/}}"
  src_parent_abs=$(readlink "/proc/$$/fd/${{src_rest%%/*}}")
  src="${{src_parent_abs%/}}/${{src_rest#*/}}"
fi
if [[ "$src" == "{sess_dir}/0_Dir" && "$stage_p" == /proc/self/fd/*/p ]]; then
  printf 'precious-dir-rival\\n' > "{orig_dir}"
fi
exec "{real_cp}" "$@"
""")
try:
    run_cmd("--restore", sess_dir.name, rc=1)
finally:
    py_dir_stub.unlink(missing_ok=True)
    mv_dir_stub.unlink(missing_ok=True)
    cp_dir_stub.unlink(missing_ok=True)
assert orig_dir.is_file() and orig_dir.read_text(encoding="utf-8") == "precious-dir-rival\n"
assert (sess_dir / "0_Dir" / "sub" / "item.txt").read_text(encoding="utf-8") == "dir-payload\n"
assert no_stage_left(home), list(home.glob(".cleaner-stage.*"))
assert (sess_dir / "quarantine.meta").read_text(encoding="utf-8") == rec_dir

# 6. Pending row restore (move_pending_payload in restore_quarantine): EXDEV + late rival.
reset_quarantine()
sess_pend = base / "2026-04-03_00-00-00"
sess_pend.mkdir(parents=True)
pend_src = sess_pend / "0_Pend"
pend_src.write_text("pending-payload\n", encoding="utf-8")
pend_orig = home / "restore_rival_pending"
pend_id = subprocess.check_output(
    ["stat", "-c", "%d:%i:%.9W", "--", str(pend_src)],
    env=env | {"LC_ALL": "C"}, text=True,
).strip()
pend_rec = f"pending-full|0_Pend|{pend_orig}|{owner}|{pend_id}\n"
(sess_pend / "quarantine.meta").write_text(pend_rec, encoding="utf-8")
res_pend, dest_pend = run_with_late_rival(
    ["--restore", sess_pend.name],
    match_src=f"{sess_pend}/.pending-claim.",
    match_dest=str(pend_orig),
    rival_content="precious-pending-rival\n",
)
assert "manual inspection" in res_pend.stderr, res_pend.stderr
assert dest_pend == pend_orig and pend_orig.read_text(encoding="utf-8") == "precious-pending-rival\n"
assert pend_src.read_text(encoding="utf-8") == "pending-payload\n"
assert no_stage_left(home), list(home.glob(".cleaner-stage.*"))
assert (sess_pend / "quarantine.meta").read_text(encoding="utf-8") == pend_rec

# 7. Positive cross-filesystem moves without rival succeed cleanly: 0444 file, dangling symlink,
#    directory with 0555 subdir + symlink + internal hard link + FIFO + socket, and a 4 MiB sparse
#    file that keeps its allocated size small across quarantine and restore.
reset_quarantine()
pos_dir = home / "xfs_pos_dir"
(pos_dir / "ro_sub").mkdir(parents=True)
(pos_dir / "ro_sub" / "keep.txt").write_text("ro-sub-data\n", encoding="utf-8")
(pos_dir / "ro.txt").write_text("readonly-file\n", encoding="utf-8")
os.link(pos_dir / "ro.txt", pos_dir / "ro_link.txt")
(pos_dir / "dangling").symlink_to("/nonexistent-pos-target")
os.mkfifo(pos_dir / "pipe")
sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
prev_cwd = os.getcwd()
try:
    os.chdir(pos_dir)
    sock.bind("sock")
finally:
    os.chdir(prev_cwd)
    sock.close()
(pos_dir / "ro.txt").chmod(0o444)
if os.geteuid() == 0:
    (pos_dir / "ro_sub").chmod(0o555)
pos_file = home / "xfs_pos_file"
pos_file.write_text("single-ro-file\n", encoding="utf-8")
pos_file.chmod(0o444)
sparse_size = 4 * 1024 * 1024
sparse_file = home / "xfs_sparse_4m"
with open(sparse_file, "wb") as sfp:
    sfp.write(b"HEAD")
    sfp.seek(sparse_size - 4)
    sfp.write(b"TAIL")
assert sparse_file.stat().st_size == sparse_size
assert sparse_file.stat().st_blocks * 512 < 512 * 1024, sparse_file.stat().st_blocks
cfg_pos = work / "xfs_pos.conf"
cfg_pos.write_text(
    f"safe|Pos Dir|{pos_dir}|pos dir xfs|0||\n"
    f"safe|Pos File|{pos_file}|pos file xfs|0||\n"
    f"safe|Pos Sparse|{sparse_file}|4 MiB sparse file xfs|0||\n",
    encoding="utf-8",
)
py_pos_stub = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
  case "${{@: -2:1}}" in
    "{pos_dir}"|"{pos_file}"|"{sparse_file}"|*/0_Pos_Dir|*/1_Pos_File|*/2_Pos_Sparse)
      exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=EXDEV:when=1 "{real_py}" "$@"
      ;;
  esac
fi
exec "{real_py}" "$@"
""")
mv_pos_stub = stub("mv", f"""
if [[ "$*" == *"--no-copy"* ]]; then
  case "${{@: -2:1}}" in
    "{pos_dir}"|"{pos_file}"|"{sparse_file}"|*/0_Pos_Dir|*/1_Pos_File|*/2_Pos_Sparse)
      exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=EXDEV:when=1 "{real_mv}" "$@"
      ;;
  esac
fi
exec "{real_mv}" "$@"
""")
try:
    run_cmd("--config", str(cfg_pos), "--clean", "--trash", "--force")
    sess_pos, = base.iterdir()
    assert not pos_dir.exists() and not pos_file.exists() and not sparse_file.exists()
    assert no_stage_left(base) and no_stage_left(sess_pos)
    assert stat.S_IMODE((sess_pos / "1_Pos_File").stat().st_mode) == 0o444
    assert (sess_pos / "0_Pos_Dir" / "ro.txt").stat().st_ino == (sess_pos / "0_Pos_Dir" / "ro_link.txt").stat().st_ino
    assert os.readlink(sess_pos / "0_Pos_Dir" / "dangling") == "/nonexistent-pos-target"
    assert stat.S_ISFIFO((sess_pos / "0_Pos_Dir" / "pipe").lstat().st_mode)
    assert stat.S_ISSOCK((sess_pos / "0_Pos_Dir" / "sock").lstat().st_mode)
    q_sparse_st = (sess_pos / "2_Pos_Sparse").stat()
    assert q_sparse_st.st_size == sparse_size
    assert q_sparse_st.st_blocks * 512 < 512 * 1024, q_sparse_st.st_blocks
    run_cmd("--restore", sess_pos.name)
finally:
    py_pos_stub.unlink(missing_ok=True)
    mv_pos_stub.unlink(missing_ok=True)
assert not base.exists()
assert pos_file.read_text(encoding="utf-8") == "single-ro-file\n" and stat.S_IMODE(pos_file.stat().st_mode) == 0o444
assert (pos_dir / "ro_sub" / "keep.txt").read_text(encoding="utf-8") == "ro-sub-data\n"
assert (pos_dir / "ro.txt").stat().st_ino == (pos_dir / "ro_link.txt").stat().st_ino
assert os.readlink(pos_dir / "dangling") == "/nonexistent-pos-target"
assert stat.S_ISFIFO((pos_dir / "pipe").lstat().st_mode)
assert stat.S_ISSOCK((pos_dir / "sock").lstat().st_mode)
r_sparse_st = sparse_file.stat()
assert r_sparse_st.st_size == sparse_size
assert r_sparse_st.st_blocks * 512 < 512 * 1024, r_sparse_st.st_blocks
with open(sparse_file, "rb") as sfp:
    assert sfp.read(4) == b"HEAD"
    sfp.seek(sparse_size - 4)
    assert sfp.read(4) == b"TAIL"
assert no_stage_left(home)

# Real cross-device move when a writable directory (TMPDIR, then /tmp) is on a different
# filesystem from MOCK_HOME.
real_xdev_parent = writable_xdev_dir(home)
if real_xdev_parent is not None:
    real_xdev_dir = Path(tempfile.mkdtemp(dir=real_xdev_parent, prefix="cleaner_real_xdev_"))
    try:
        rx_file = real_xdev_dir / "payload.txt"
        rx_file.write_text("real-cross-device\n", encoding="utf-8")
        rx_file.chmod(0o444)
        rx_cfg = work / "rx.conf"
        rx_cfg.write_text(f"safe|Real Xdev|{rx_file}|real cross-device file|0||\n", encoding="utf-8")
        run_cmd("--config", str(rx_cfg), "--clean", "--trash", "--force")
        assert not rx_file.exists()
        rx_sess, = base.iterdir()
        assert (rx_sess / "0_Real_Xdev").read_text(encoding="utf-8") == "real-cross-device\n"
        run_cmd("--restore", rx_sess.name)
        assert rx_file.read_text(encoding="utf-8") == "real-cross-device\n"
        assert stat.S_IMODE(rx_file.stat().st_mode) == 0o444
        assert not base.exists()
    finally:
        shutil.rmtree(real_xdev_dir, ignore_errors=True)

# 8. Safe publication unavailable (exit 23: ENOSYS, EINVAL, EOPNOTSUPP) fails closed and drops
#    the staged mapping when nothing moved (no pending-*|manual row left behind).
for err_name in ("ENOSYS", "EINVAL", "EOPNOTSUPP"):
    reset_quarantine()
    unavail_src = home / f"xfs_unavail_{err_name}"
    unavail_src.write_text("must-stay\n", encoding="utf-8")
    unavail_ok = home / f"xfs_ok_{err_name}"
    unavail_ok.write_text("moves-ok\n", encoding="utf-8")
    unavail_cfg = work / f"xfs_unavail_{err_name}.conf"
    unavail_cfg.write_text(
        f"safe|Unavail {err_name}|{unavail_src}|unavail test|0||\n"
        f"safe|Ok {err_name}|{unavail_ok}|sibling ok|0||\n",
        encoding="utf-8",
    )
    py_unavail = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* && "${{@: -2:1}}" == "{unavail_src}" ]]; then
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error={err_name} "{real_py}" "$@"
fi
exec "{real_py}" "$@"
""")
    # Report an unlisted filesystem magic (FUSE) so the fast path yields 23 to Python.
    stat_unavail = stub("stat", f"""
if [[ "${{1:-}}" == -f && "${{2:-}}" == -c && "${{3:-}}" == %t ]]; then
  echo 65735546
  exit 0
fi
exec "{real_stat}" "$@"
""")
    try:
        r_unavail = run_cmd("--config", str(unavail_cfg), "--clean", "--trash", "--force", rc=1)
    finally:
        py_unavail.unlink(missing_ok=True)
        stat_unavail.unlink(missing_ok=True)
    assert "Safe no-replace rename" in r_unavail.stderr, (err_name, r_unavail.stderr)
    assert "Pending mapping needs manual inspection" not in r_unavail.stderr, r_unavail.stderr
    assert unavail_src.read_text(encoding="utf-8") == "must-stay\n"
    assert not unavail_ok.exists()
    sess_u, = base.iterdir()
    assert not (sess_u / f"0_Unavail_{err_name}").exists()
    assert no_stage_left(base) and no_stage_left(sess_u)
    meta_u = (sess_u / "quarantine.meta").read_text(encoding="utf-8")
    assert "pending-" not in meta_u and "|manual" not in meta_u, meta_u
    assert meta_u.startswith(f"full|1_Ok_{err_name}|"), meta_u
    ls_u = json.loads(run_cmd("--list-sessions", "--json").stdout)
    assert ls_u["corrupted_count"] == 0 and ls_u["sessions"][0]["healthy"] is True, ls_u
    run_cmd("--restore", sess_u.name)
    assert unavail_ok.read_text(encoding="utf-8") == "moves-ok\n"
    assert not base.exists()

# Aged quarantine exit 23 before any file moves also drops the staged mapping and retires empty staging dir.
reset_quarantine()
unavail_aged = home / "xfs_unavail_aged"
(unavail_aged / "sub").mkdir(parents=True)
ua_file = unavail_aged / "sub" / "old.txt"
ua_file.write_text("aged-must-stay\n", encoding="utf-8")
os.utime(ua_file, (1, 1))
ua_cfg = work / "xfs_unavail_aged.conf"
ua_cfg.write_text(f"safe|Unavail Aged|{unavail_aged}|unavail aged test|5||\n", encoding="utf-8")
py_ua = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* && "${{@: -2:1}}" == "{ua_file}" ]]; then
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=ENOSYS "{real_py}" "$@"
fi
exec "{real_py}" "$@"
""")
stat_ua = stub("stat", f"""
if [[ "${{1:-}}" == -f && "${{2:-}}" == -c && "${{3:-}}" == %t ]]; then
  echo 65735546
  exit 0
fi
exec "{real_stat}" "$@"
""")
try:
    r_ua = run_cmd("--config", str(ua_cfg), "--clean", "--trash", "--force", "--no-sudo", rc=1)
finally:
    py_ua.unlink(missing_ok=True)
    stat_ua.unlink(missing_ok=True)
assert "Safe no-replace rename" in r_ua.stderr and "manual inspection" not in r_ua.stderr, r_ua.stderr
assert ua_file.read_text(encoding="utf-8") == "aged-must-stay\n"
sess_ua, = base.iterdir()
assert not (sess_ua / "0_Unavail_Aged").exists()
assert (sess_ua / "quarantine.meta").read_text(encoding="utf-8") == ""
ls_ua = json.loads(run_cmd("--list-sessions", "--json").stdout)
assert ls_ua["corrupted_count"] == 0 and ls_ua["sessions"][0]["healthy"] is True, ls_ua

# 8b (T3a, guards R3). Privileged aged quarantine exit 23 before any file moves removes empty
#    staging directory and drops the pending-aged mapping.
if os.geteuid() != 0:
    reset_quarantine()
    unavail_priv = home / "xfs_unavail_priv_aged"
    (unavail_priv / "sub").mkdir(parents=True)
    up_file = unavail_priv / "sub" / "old.txt"
    up_file.write_text("priv-aged-must-stay\n", encoding="utf-8")
    os.utime(up_file, (1, 1))
    unavail_priv.chmod(0)
    up_cfg = work / "xfs_unavail_priv_aged.conf"
    up_cfg.write_text(f"safe|Unavail Priv|{unavail_priv}|unavail priv aged test|5||\n", encoding="utf-8")
    py_up = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* && "${{@: -2:1}}" == "{up_file}" ]]; then
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=ENOSYS "{real_py}" "$@"
fi
exec "{real_py}" "$@"
""")
    try:
        r_up = run_cmd("--config", str(up_cfg), "--clean", "--trash", "--force",
                       rc=1, extra_env={"MOCK_SUDO_UNLOCK_PATH": str(unavail_priv)})
    finally:
        py_up.unlink(missing_ok=True)
        unavail_priv.chmod(0o700)
    assert "Safe no-replace rename" in r_up.stderr and "manual inspection" not in r_up.stderr, r_up.stderr
    assert up_file.read_text(encoding="utf-8") == "priv-aged-must-stay\n"
    sess_up, = base.iterdir()
    assert not (sess_up / "0_Unavail_Priv").exists()
    assert (sess_up / "quarantine.meta").read_text(encoding="utf-8") == ""
    ls_up = json.loads(run_cmd("--list-sessions", "--json").stdout)
    assert ls_up["corrupted_count"] == 0 and ls_up["sessions"][0]["healthy"] is True, ls_up

    # 8c (T3b, guards R3). If the session directory is swapped for a symlink before the privileged
    #    exit-23 empty-dir cleanup runs, the root step re-checks ancestors immediately before find
    #    and refuses to delete the symlink target, keeping the pending row for manual inspection.
    reset_quarantine()
    r3_src = home / "xfs_r3_priv_aged"
    (r3_src / "sub").mkdir(parents=True)
    r3_file = r3_src / "sub" / "old.txt"
    r3_file.write_text("r3-must-stay\n", encoding="utf-8")
    os.utime(r3_file, (1, 1))
    r3_src.chmod(0)
    r3_decoy = work / "r3_decoy_session"
    (r3_decoy / "0_R3_Swap" / "keep_empty").mkdir(parents=True)
    r3_cfg = work / "xfs_r3_priv_aged.conf"
    r3_cfg.write_text(f"safe|R3 Swap|{r3_src}|r3 swap test|5||\n", encoding="utf-8")
    r3_swapped = work / "r3_swapped.flag"
    r3_swapped.unlink(missing_ok=True)
    r3_hook = work / "r3_swap_hook.sh"
    r3_hook.write_text(f"""#!/usr/bin/env bash
set -eu
if [[ ! -f "{r3_swapped}" && ( ( "${{1:-}}" == bash && "${{2:-}}" == -c && "${{3:-}}" == *"-empty -delete"* ) || ( "${{1:-}}" == find && "${{2:-}}" == -P && "$*" == *"-empty -delete"* ) ) ]]; then
  if [[ "${{1:-}}" == bash ]]; then
    q_target="${{5:-}}"
  else
    q_target="${{3:-}}"
  fi
  sess_dir="${{q_target%/*}}"
  if [[ -d "$sess_dir" && ! -L "$sess_dir" ]]; then
    "{real_mv}" -T -- "$sess_dir" "${{sess_dir}}.aside"
    ln -s -- "{r3_decoy}" "$sess_dir"
    : > "{r3_swapped}"
  fi
fi
""", encoding="utf-8")
    r3_hook.chmod(0o755)
    py_r3 = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* && "${{@: -2:1}}" == "{r3_file}" ]]; then
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=ENOSYS "{real_py}" "$@"
fi
exec "{real_py}" "$@"
""")
    try:
        r_r3 = run_cmd("--config", str(r3_cfg), "--clean", "--trash", "--force", rc=1,
                       extra_env={"MOCK_SUDO_UNLOCK_PATH": str(r3_src), "MOCK_SUDO_BEFORE": str(r3_hook)})
    finally:
        py_r3.unlink(missing_ok=True)
        r3_hook.unlink(missing_ok=True)
        r3_src.chmod(0o700)
        if base.exists():
            for item in list(base.iterdir()):
                if item.is_symlink():
                    item.unlink()
    assert r3_swapped.exists(), ("expected R3 swap hook to trigger on exit-23 cleanup", r_r3.stderr)
    assert (r3_decoy / "0_R3_Swap" / "keep_empty").is_dir(), "exit-23 cleanup deleted through swapped session symlink!"
    assert "manual inspection" in r_r3.stderr, r_r3.stderr
    assert r3_file.read_text(encoding="utf-8") == "r3-must-stay\n"

# Restore also fails closed on ENOSYS without touching destination or removing source.
reset_quarantine()
sess_u_res = base / "2026-04-04_00-00-00"
sess_u_res.mkdir(parents=True)
(sess_u_res / "0_U").write_text("keep-in-quarantine\n", encoding="utf-8")
u_orig = home / "xfs_unavail_restore"
u_rec = f"full|0_U|{u_orig}|{owner}\n"
(sess_u_res / "quarantine.meta").write_text(u_rec, encoding="utf-8")
py_u_res = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* && "${{@: -2:1}}" == "{sess_u_res}/0_U" ]]; then
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=ENOSYS "{real_py}" "$@"
fi
exec "{real_py}" "$@"
""")
stat_u_res = stub("stat", f"""
if [[ "${{1:-}}" == -f && "${{2:-}}" == -c && "${{3:-}}" == %t ]]; then
  echo 65735546
  exit 0
fi
exec "{real_stat}" "$@"
""")
try:
    r_u_res = run_cmd("--restore", sess_u_res.name, rc=1)
finally:
    py_u_res.unlink(missing_ok=True)
    stat_u_res.unlink(missing_ok=True)
assert "Safe no-replace rename" in r_u_res.stderr, r_u_res.stderr
assert not u_orig.exists() and (sess_u_res / "0_U").read_text(encoding="utf-8") == "keep-in-quarantine\n"
assert (sess_u_res / "quarantine.meta").read_text(encoding="utf-8") == u_rec

# 9. Shell fallback (no Python 3, GNU mv --no-copy available):
hide_py = work / "xfs_hide_py.env"
hide_py.write_text(
    'command() {\n'
    '  if [[ "$*" == "-v python3" ]]; then return 1; fi\n'
    '  builtin command "$@"\n'
    '}\n'
    'python3() { return 127; }\n',
    encoding="utf-8",
)

# 9a. EXDEV + late rival planted during cp -axT --sparse=auto preserves rival, leaves source intact,
#     removes staging directory, and retains mapping.
reset_quarantine()
fb_sess = base / "2026-04-05_00-00-00"
fb_sess.mkdir(parents=True)
fb_src = fb_sess / "0_Fb"
fb_src.write_text("fallback-source\n", encoding="utf-8")
fb_orig = home / "xfs_fallback_rival"
fb_rec = f"full|0_Fb|{fb_orig}|{owner}\n"
(fb_sess / "quarantine.meta").write_text(fb_rec, encoding="utf-8")
mv_fb = stub("mv", f"""
if [[ "${{@: -2:1}}" == "{fb_src}" ]]; then
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=EXDEV:when=1 "{real_mv}" "$@"
fi
exec "{real_mv}" "$@"
""")
cp_fb = stub("cp", f"""
if [[ "${{@: -2:1}}" == "{fb_src}" && "${{!#}}" == "{home}/.cleaner-stage."*"/p" ]]; then
  printf 'precious-fallback-rival\\n' > "{fb_orig}"
fi
exec "{real_cp}" "$@"
""")
try:
    run_cmd("--restore", fb_sess.name, rc=1, extra_env={"BASH_ENV": str(hide_py)})
finally:
    mv_fb.unlink(missing_ok=True)
    cp_fb.unlink(missing_ok=True)
assert fb_orig.read_text(encoding="utf-8") == "precious-fallback-rival\n"
assert fb_src.read_text(encoding="utf-8") == "fallback-source\n"
assert no_stage_left(home), list(home.glob(".cleaner-stage.*"))
assert (fb_sess / "quarantine.meta").read_text(encoding="utf-8") == fb_rec

# 9b (T6, guards R6). No Python 3 + EINVAL injected on renameat2 (strace) + destination filesystem
#     magic outside the RENAME_NOREPLACE allowlist (e.g. 6969 for nfs): must fail closed with exit 23
#     without running racy mv, keeping late rival intact and source untouched.
reset_quarantine()
nfs_src = home / "xfs_nfs_src"
nfs_src.write_text("nfs-source\n", encoding="utf-8")
nfs_cfg = work / "xfs_nfs.conf"
nfs_cfg.write_text(f"safe|Nfs Target|{nfs_src}|unsupported fs fallback|0||\n", encoding="utf-8")
mv_called_flag = work / "xfs_nfs_mv_called"
mv_called_flag.unlink(missing_ok=True)
stat_nfs = stub("stat", f"""
if [[ "$*" == *"-f"* && "$*" == *"%t"* ]]; then
  printf '6969\\n'
  exit 0
fi
exec "{real_stat}" "$@"
""")
mv_einval = stub("mv", f"""
if [[ "$*" == *"--no-copy"* && "${{@: -2:1}}" == "{nfs_src}" ]]; then
  : > "{mv_called_flag}"
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=EINVAL "{real_mv}" "$@"
fi
exec "{real_mv}" "$@"
""")
try:
    r_nfs = run_cmd("--config", str(nfs_cfg), "--clean", "--trash", "--force",
                    rc=1, extra_env={"BASH_ENV": str(hide_py)})
finally:
    stat_nfs.unlink(missing_ok=True)
    mv_einval.unlink(missing_ok=True)
assert "RENAME_NOREPLACE" in r_nfs.stderr and "0x6969" in r_nfs.stderr, r_nfs.stderr
assert not mv_called_flag.exists(), "fallback must reject unsupported filesystem before calling mv"
assert nfs_src.read_text(encoding="utf-8") == "nfs-source\n"
sess_nfs, = base.iterdir()
assert (sess_nfs / "quarantine.meta").read_text(encoding="utf-8") == ""

# Also verify shell fallback directly returns exit 23 on unsupported fs magic (fuseblk 65735546,
# nfs 6969) and accepts allowed magic numbers (794c7630 overlayfs, ca451a4e bcachefs).
helper_script = Path(cleaner).read_text(encoding="utf-8")
def extract_bash_funcs(src_text, names):
    out = []
    lines = src_text.splitlines()
    for name in names:
        start = next(i for i, l in enumerate(lines) if l.startswith(f"{name}() {{"))
        end = next(i for i in range(start + 1, len(lines)) if lines[i] == "}")
        out.append("\n".join(lines[start:end + 1]))
    return "\n".join(out)

fb_funcs = extract_bash_funcs(
    helper_script,
    ["_mv_lacks_no_copy", "_mv_noreplace_rename_only", "_payload_stage_cleanup_local",
     "_payload_root_dir_chain_safe", "_payload_rename_same_fs", "_payload_move_shell_fallback"],
)
mover_funcs = extract_bash_funcs(helper_script, ["_move_payload_noreplace"])
direct_dir = work / "fb_direct"
direct_dir.mkdir(exist_ok=True)
d_src = direct_dir / "src"
d_dst = direct_dir / "dst"
d_src.write_text("direct-src\n", encoding="utf-8")
d_dst.write_text("late-rival\n", encoding="utf-8")
for bad_magic in ("6969", "65735546"):
    stat_bad = stub("stat", f"""
if [[ "$*" == *"-f"* && "$*" == *"%t"* ]]; then
  printf '{bad_magic}\\n'
  exit 0
fi
exec "{real_stat}" "$@"
""")
    mv_einval2 = stub("mv", f"""
if [[ "$*" == *"--no-copy"* ]]; then
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=EINVAL "{real_mv}" "$@"
fi
exec "{real_mv}" "$@"
""")
    try:
        p_fb23 = subprocess.run(
            ["bash", "-euo", "pipefail", "-c",
             fb_funcs + '\n_MV_LACKS_NO_COPY=""\n_payload_move_shell_fallback "$1" "$2"',
             "_", str(d_src), str(d_dst)],
            env=env, capture_output=True, text=True, check=False,
        )
    finally:
        stat_bad.unlink(missing_ok=True)
        mv_einval2.unlink(missing_ok=True)
    assert p_fb23.returncode == 23, (bad_magic, p_fb23.returncode, p_fb23.stderr)
    assert f"0x{bad_magic}" in p_fb23.stderr, (bad_magic, p_fb23.stderr)
    assert d_dst.read_text(encoding="utf-8") == "late-rival\n"
    assert d_src.read_text(encoding="utf-8") == "direct-src\n"

# T6 positive: overlayfs (794c7630) and bcachefs (ca451a4e) magic numbers are accepted.
for ok_magic in ("794c7630", "ca451a4e"):
    ok_dir = work / f"fb_magic_{ok_magic}"
    ok_dir.mkdir(exist_ok=True)
    ok_src = ok_dir / "src"
    ok_dst = ok_dir / "dst"
    ok_src.write_text(f"magic-{ok_magic}\n", encoding="utf-8")
    stat_ok = stub("stat", f"""
if [[ "$*" == *"-f"* && "$*" == *"%t"* ]]; then
  printf '{ok_magic}\\n'
  exit 0
fi
exec "{real_stat}" "$@"
""")
    try:
        p_ok = subprocess.run(
            ["bash", "-euo", "pipefail", "-c",
             fb_funcs + '\n_MV_LACKS_NO_COPY=""\n_payload_move_shell_fallback "$1" "$2"',
             "_", str(ok_src), str(ok_dst)],
            env=env, capture_output=True, text=True, check=False,
        )
    finally:
        stat_ok.unlink(missing_ok=True)
    assert p_ok.returncode == 0, (ok_magic, p_ok.returncode, p_ok.stderr)
    assert not ok_src.exists() and ok_dst.read_text(encoding="utf-8") == f"magic-{ok_magic}\n"

# 9d (guards R7). Root-run EXDEV shell fallback is allowed only when staging parent, destination
#     parent, and every ancestor up to "/" are owned by root and not group- or other-writable.
r7_dir = work / "r7_root_chain"
(r7_dir / "stage").mkdir(parents=True, exist_ok=True)
(r7_dir / "dest").mkdir(parents=True, exist_ok=True)
r7_fb_as_root = fb_funcs.replace("(( EUID == 0 ))", "(( 1 == 1 ))")
for r7_case, stat_out, want_rc in (
    ("root_safe", "0 700", 0),
    ("non_root_owner", "1000 700", 23),
    ("group_writable", "0 770", 23),
    ("other_writable", "0 1777", 23),
):
    r7_src = r7_dir / f"src_{r7_case}"
    r7_dst = r7_dir / "dest" / f"dst_{r7_case}"
    r7_src.write_text(f"r7-{r7_case}\n", encoding="utf-8")
    r7_dst.unlink(missing_ok=True)
    stat_r7 = stub("stat", f"""
if [[ "$*" == *"%u %a"* ]]; then
  printf '{stat_out}\\n'
  exit 0
fi
exec "{real_stat}" "$@"
""")
    mv_r7 = stub("mv", f"""
if [[ "${{@: -2:1}}" == "{r7_src}" ]]; then
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=EXDEV:when=1 "{real_mv}" "$@"
fi
exec "{real_mv}" "$@"
""")
    try:
        p_r7 = subprocess.run(
            ["bash", "-euo", "pipefail", "-c",
             r7_fb_as_root + '\n_MV_LACKS_NO_COPY=""\n_payload_move_shell_fallback "$1" "$2" "$3"',
             "_", str(r7_src), str(r7_dst), str(r7_dir / "stage")],
            env=env, capture_output=True, text=True, check=False,
        )
    finally:
        stat_r7.unlink(missing_ok=True)
        mv_r7.unlink(missing_ok=True)
    assert p_r7.returncode == want_rc, (r7_case, p_r7.returncode, p_r7.stderr)
    if want_rc == 0:
        assert not r7_src.exists() and r7_dst.read_text(encoding="utf-8") == f"r7-{r7_case}\n"
    else:
        assert r7_src.read_text(encoding="utf-8") == f"r7-{r7_case}\n" and not r7_dst.exists()
    assert no_stage_left(r7_dir / "stage")
# Symlinked ancestor is also refused even if every stat reports 0 700.
r7_sym_anc = r7_dir / "sym_anc"
if r7_sym_anc.is_symlink():
    r7_sym_anc.unlink()
r7_sym_anc.symlink_to(r7_dir / "dest")
(r7_dir / "dest" / "sub").mkdir(exist_ok=True)
stat_r7_sym = stub("stat", f"""
if [[ "$*" == *"%u %a"* ]]; then
  printf '0 700\\n'
  exit 0
fi
exec "{real_stat}" "$@"
""")
try:
    p_r7_sym = subprocess.run(
        ["bash", "-euo", "pipefail", "-c",
         fb_funcs + '\n_payload_root_dir_chain_safe "$1"',
         "_", str(r7_sym_anc / "sub")],
        env=env, capture_output=True, text=True, check=False,
    )
finally:
    stat_r7_sym.unlink(missing_ok=True)
assert p_r7_sym.returncode == 1, (p_r7_sym.returncode, p_r7_sym.stderr)

# 9c. Shell fallback silent exit-0 skip from mv --no-copy -vnT becomes exit 2 (conflict),
#     and anchored error matching ignores paths containing 'Invalid cross-device link' or 'not replacing'.
mv_silent = stub("mv", f"""
if [[ "$*" == *"--no-copy"* && "$*" == *"-vnT"* ]]; then
  exit 0
fi
exec "{real_mv}" "$@"
""")
try:
    p_silent = subprocess.run(
        ["bash", "-euo", "pipefail", "-c",
         fb_funcs + '\n_MV_LACKS_NO_COPY=""\n_payload_move_shell_fallback "$1" "$2"',
         "_", str(d_src), str(d_dst)],
        env=env, capture_output=True, text=True, check=False,
    )
finally:
    mv_silent.unlink(missing_ok=True)
assert p_silent.returncode == 2, (p_silent.returncode, p_silent.stderr)
assert d_dst.read_text(encoding="utf-8") == "late-rival\n"
assert d_src.read_text(encoding="utf-8") == "direct-src\n"

tricky_missing = direct_dir / "not replacing: Invalid cross-device link"
p_tricky = subprocess.run(
    ["bash", "-euo", "pipefail", "-c",
     fb_funcs + '\n_MV_LACKS_NO_COPY=""\n_mv_noreplace_rename_only "$1" "$2"',
     "_", str(tricky_missing), str(direct_dir / "unused_dst")],
    env=env, capture_output=True, text=True, check=False,
)
assert p_tricky.returncode == 1, (p_tricky.returncode, p_tricky.stderr)

# Slash-free relative DEST in shell fallback gives parent "." and publishes cleanly on EXDEV.
rel_dir = work / "fb_rel"
rel_dir.mkdir(exist_ok=True)
(rel_dir / "rel_src").write_text("rel-payload\n", encoding="utf-8")
mv_rel = stub("mv", f"""
if [[ "${{@: -2:1}}" == "rel_src" ]]; then
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=EXDEV:when=1 "{real_mv}" "$@"
fi
exec "{real_mv}" "$@"
""")
try:
    p_rel = subprocess.run(
        ["bash", "-euo", "pipefail", "-c",
         fb_funcs + '\n_MV_LACKS_NO_COPY=""\n_payload_move_shell_fallback "rel_src" "rel_dst"',
         "_"],
        cwd=str(rel_dir), env=env, capture_output=True, text=True, check=False,
    )
finally:
    mv_rel.unlink(missing_ok=True)
assert p_rel.returncode == 0, (p_rel.returncode, p_rel.stderr)
assert not (rel_dir / "rel_src").exists()
assert (rel_dir / "rel_dst").read_text(encoding="utf-8") == "rel-payload\n"
assert no_stage_left(rel_dir)

# 10 (T4, guards R4). Neither Python 3 nor GNU mv --no-copy available: quarantine fails closed
#     before stage_quarantine_mapping, leaving no pending row and no compaction error (whole and aged).
reset_quarantine()
legacy_src = home / "xfs_legacy_src"
legacy_src.write_text("keep-legacy\n", encoding="utf-8")
legacy_aged = home / "xfs_legacy_aged"
(legacy_aged / "sub").mkdir(parents=True)
legacy_aged_file = legacy_aged / "sub" / "old.txt"
legacy_aged_file.write_text("keep-legacy-aged\n", encoding="utf-8")
os.utime(legacy_aged_file, (1, 1))
legacy_cfg = work / "xfs_legacy.conf"
legacy_cfg.write_text(
    f"safe|Legacy|{legacy_src}|legacy fail closed|0||\n"
    f"safe|Legacy Aged|{legacy_aged}|legacy aged fail closed|5||\n",
    encoding="utf-8",
)
mv_leg = stub("mv", f"""
if [[ "${{1:-}}" == --help ]]; then
  "{real_mv}" --help | grep -v -- '--no-copy'
  exit 0
fi
exec "{real_mv}" "$@"
""")
try:
    r_leg = run_cmd("--config", str(legacy_cfg), "--clean", "--trash", "--force", "--no-sudo",
                    rc=1, extra_env={"BASH_ENV": str(hide_py)})
finally:
    mv_leg.unlink(missing_ok=True)
assert "Safe no-replace payload move requires Python 3 or GNU mv --no-copy" in r_leg.stderr, r_leg.stderr
assert "Could not finalize recovery mappings" not in r_leg.stderr, r_leg.stderr
assert "manual inspection" not in r_leg.stderr, r_leg.stderr
assert legacy_src.read_text(encoding="utf-8") == "keep-legacy\n"
assert legacy_aged_file.read_text(encoding="utf-8") == "keep-legacy-aged\n"
sess_leg, = base.iterdir()
assert not (sess_leg / "0_Legacy").exists()
assert not (sess_leg / "1_Legacy_Aged").exists()
assert not (sess_leg / "quarantine.meta").exists(), (sess_leg / "quarantine.meta").read_text(encoding="utf-8")
ls_leg = json.loads(run_cmd("--list-sessions", "--json").stdout)
assert ls_leg["corrupted_count"] == 0 and ls_leg["sessions"][0]["healthy"] is True, ls_leg

# 11. Exported _PAYLOAD_MOVE_PY_ONELINE from environment is completely ignored (unprivileged and sudo).
reset_quarantine()
env_canary = work / "env_inject_pwned"
env_canary.unlink(missing_ok=True)
inject_code = f'open({str(env_canary)!r}, "w").write("pwned")'
sess_env = base / "2026-04-05_01-00-00"
sess_env.mkdir(parents=True)
(sess_env / "0_Unpriv").write_text("env-unpriv\n", encoding="utf-8")
(sess_env / "1_Priv").write_text("env-priv\n", encoding="utf-8")
orig_env_u = home / "env_unpriv_dest"
orig_env_p = home / "env_priv_dest"
(sess_env / "quarantine.meta").write_text(
    f"full|0_Unpriv|{orig_env_u}|false|{os.getuid()}|{os.getgid()}\n"
    f"full|1_Priv|{orig_env_p}|true|{os.getuid()}|{os.getgid()}\n",
    encoding="utf-8",
)
run_cmd("--restore", sess_env.name, extra_env={"_PAYLOAD_MOVE_PY_ONELINE": inject_code})
assert not env_canary.exists(), "exported _PAYLOAD_MOVE_PY_ONELINE was executed!"
assert orig_env_u.read_text(encoding="utf-8") == "env-unpriv\n"
assert orig_env_p.read_text(encoding="utf-8") == "env-priv\n"

# 12. Sudo path checks python3 inside sudo's secure_path (cached once), falling back to shell
#     fallback under sudo when root lacks python3 even though the invoking user's PATH has it.
reset_quarantine()
no_py_dir = work / "root_secure_bin"
no_py_dir.mkdir(exist_ok=True)
for tool in ("sh", "bash", "mv", "cp", "rm", "rmdir", "unlink", "stat", "mktemp", "find",
             "chmod", "chown", "realpath", "awk", "test", "env", "mkdir", "grep", "sort",
             "sha256sum", "du", "df", "cat", "cmp", "readlink", "dirname", "basename", "tr", "cut"):
    tpath = shutil.which(tool)
    if tpath:
        link = no_py_dir / tool
        if not link.exists():
            link.symlink_to(tpath)
orig_sudo = (work / "bin" / "sudo").read_text(encoding="utf-8")
sudo_log_f4 = work / "f4_sudo.log"
sudo_log_f4.write_text("", encoding="utf-8")
sudo_f4 = stub("sudo", f"""
printf '%s\\n' "$*" >> "{sudo_log_f4}"
while [[ $# -gt 0 ]]; do
  case "$1" in
    -n|-v) exit 0 ;;
    *) break ;;
  esac
done
export PATH="{no_py_dir}"
exec "$@"
""")
sess_f4 = base / "2026-04-05_02-00-00"
(sess_f4 / "0_F4" / "sub").mkdir(parents=True)
(sess_f4 / "0_F4" / "sub" / "a.txt").write_text("f4-a\n", encoding="utf-8")
(sess_f4 / "0_F4" / "sub" / "b.txt").write_text("f4-b\n", encoding="utf-8")
f4_orig = home / "f4_restored"
(sess_f4 / "quarantine.meta").write_text(
    f"aged|0_F4|{f4_orig}|true|{os.getuid()}|{os.getgid()}\n",
    encoding="utf-8",
)
try:
    run_cmd("--restore", sess_f4.name)
finally:
    (work / "bin" / "sudo").write_text(orig_sudo, encoding="utf-8")
    (work / "bin" / "sudo").chmod(0o755)
assert (f4_orig / "sub" / "a.txt").read_text(encoding="utf-8") == "f4-a\n"
assert (f4_orig / "sub" / "b.txt").read_text(encoding="utf-8") == "f4-b\n"
f4_lines = sudo_log_f4.read_text(encoding="utf-8").splitlines()
probe_lines = [l for l in f4_lines if l == "sh -c command -v python3 >/dev/null 2>&1"]
assert len(probe_lines) == 1, f4_lines
assert not any(l.startswith("python3 ") for l in f4_lines), f4_lines

# 12b (T7). quarantine_privileged_aged_move uses _sudo_has_python3: privileged aged quarantine
#     with python3 absent from sudo's PATH falls back to shell fallback with one cached probe.
if os.geteuid() != 0:
    reset_quarantine()
    f7_dir = home / "xfs_f7_priv_aged"
    (f7_dir / "sub").mkdir(parents=True)
    for fn in ("a.txt", "b.txt"):
        fp = f7_dir / "sub" / fn
        fp.write_text(f"f7-{fn}\n", encoding="utf-8")
        os.utime(fp, (1, 1))
    f7_dir.chmod(0)
    f7_cfg = work / "xfs_f7.conf"
    f7_cfg.write_text(f"safe|F7 Priv|{f7_dir}|priv aged sudo no-python3 fallback|5||\n", encoding="utf-8")
    sudo_log_f7 = work / "f7_sudo.log"
    sudo_log_f7.write_text("", encoding="utf-8")
    stub("sudo", f"""
printf '%s\\n' "$*" >> "{sudo_log_f7}"
while [[ $# -gt 0 ]]; do
  case "$1" in
    -n|-v) exit 0 ;;
    *) break ;;
  esac
done
if [[ -n "${{MOCK_SUDO_UNLOCK_PATH:-}}" && "${{1:-}}" == "find" ]]; then
  chmod u+rwx "$MOCK_SUDO_UNLOCK_PATH"
fi
export PATH="{no_py_dir}"
exec "$@"
""")
    try:
        run_cmd("--config", str(f7_cfg), "--clean", "--trash", "--force",
                extra_env={"MOCK_SUDO_UNLOCK_PATH": str(f7_dir)})
    finally:
        (work / "bin" / "sudo").write_text(orig_sudo, encoding="utf-8")
        (work / "bin" / "sudo").chmod(0o755)
        f7_dir.chmod(0o700)
    sess_f7, = base.iterdir()
    assert (sess_f7 / "0_F7_Priv" / "sub" / "a.txt").read_text(encoding="utf-8") == "f7-a.txt\n"
    assert (sess_f7 / "0_F7_Priv" / "sub" / "b.txt").read_text(encoding="utf-8") == "f7-b.txt\n"
    assert list((f7_dir / "sub").iterdir()) == []
    meta_f7 = (sess_f7 / "quarantine.meta").read_text(encoding="utf-8")
    assert meta_f7.startswith("aged|0_F7_Priv|") and "|true|" in meta_f7, meta_f7
    f7_lines = sudo_log_f7.read_text(encoding="utf-8").splitlines()
    f7_probes = [l for l in f7_lines if l == "sh -c command -v python3 >/dev/null 2>&1"]
    assert len(f7_probes) == 1, f7_lines
    assert not any("python3 -IBS" in l for l in f7_lines), f7_lines

# 13. Python mover signals: SIGINT -> 130 (no traceback, STAGEDIR removed), SIGTERM -> 143
#     (no traceback, STAGEDIR removed), SIGINT/SIGTERM during/after publish -> 3 (no traceback).
m_py = re.search(r"readonly _PAYLOAD_MOVE_PY='(.*?)'\n", helper_script, re.S)
assert m_py, "could not locate _PAYLOAD_MOVE_PY in cleaner.sh"
mover_src = m_py.group(1)

for sig_num, want_rc in ((signal.SIGINT, 130), (signal.SIGTERM, 143)):
    sig_dir = work / f"sig_pre_{sig_num}"
    sig_dir.mkdir(exist_ok=True)
    s_src = sig_dir / "src"
    s_dst = sig_dir / "dst"
    s_src.write_text("sig-data\n", encoding="utf-8")
    cp_sig = stub("cp", f"""
src_arg="${{@: -2:1}}" stage_p="${{!#}}"
src="$src_arg"
if [[ "$src_arg" == /proc/self/fd/*/* ]]; then
  src_rest="${{src_arg#/proc/self/fd/}}"
  src_parent_abs=$(readlink "/proc/$$/fd/${{src_rest%%/*}}")
  src="${{src_parent_abs%/}}/${{src_rest#*/}}"
fi
if [[ "$src" == "{s_src}" && "$stage_p" == /proc/self/fd/*/p ]]; then
  kill -{int(sig_num)} "$PPID"
  exec sleep 5
fi
exec "{real_cp}" "$@"
""")
    try:
        p_sig = subprocess.run(
            [strace_bin, "-qq", "-o", "/dev/null", "-e", "inject=renameat2:error=EXDEV:when=1",
             real_py, "-IBS", "-c", mover_src, "--", str(s_src), str(s_dst)],
            env=env, capture_output=True, text=True, timeout=15, check=False,
        )
    finally:
        cp_sig.unlink(missing_ok=True)
    assert p_sig.returncode == want_rc, (sig_num, p_sig.returncode, p_sig.stderr)
    assert "Traceback" not in p_sig.stderr and "KeyboardInterrupt" not in p_sig.stderr, p_sig.stderr
    assert no_stage_left(sig_dir), list(sig_dir.iterdir())
    assert s_src.read_text(encoding="utf-8") == "sig-data\n" and not s_dst.exists()

# Signals arriving right across renameat2 (guards R5 pthread_sigmask), during post-publish
# rmdir_pinned_stage (unlinkat when=1), and during fd-relative source removal (unlinkat when=2).
for sig_num, sig_name in ((signal.SIGINT, "SIGINT"), (signal.SIGTERM, "SIGTERM")):
    same_sig = work / f"sig_samefs_{sig_num}"
    same_sig.mkdir(exist_ok=True)
    ss_src = same_sig / "src"
    ss_dst = same_sig / "dst"
    ss_src.write_text("samefs-sig\n", encoding="utf-8")
    p_same = subprocess.run(
        [strace_bin, "-qq", "-o", "/dev/null",
         "-e", f"inject=renameat2:signal={sig_name}:when=1",
         real_py, "-IBS", "-c", mover_src, "--", str(ss_src), str(ss_dst)],
        env=env, capture_output=True, text=True, timeout=15, check=False,
    )
    assert p_same.returncode == 0, (sig_name, p_same.returncode, p_same.stderr)
    assert "Traceback" not in p_same.stderr and "KeyboardInterrupt" not in p_same.stderr, p_same.stderr
    assert ss_dst.read_text(encoding="utf-8") == "samefs-sig\n" and not ss_src.exists()

    for inject_spec, tag in (
        (f"unlinkat:signal={sig_name}:when=1", "at_rmdir_stage"),
        (f"unlinkat:signal={sig_name}:when=2", "during_src_rm"),
    ):
        sig_post = work / f"sig_post_{sig_num}_{tag}"
        sig_post.mkdir(exist_ok=True)
        sp_src = sig_post / "src_dir"
        sp_src.mkdir()
        (sp_src / "f").write_text("post-pub\n", encoding="utf-8")
        sp_dst = sig_post / "dst_dir"
        p_post = subprocess.run(
            [strace_bin, "-qq", "-o", "/dev/null",
             "-e", "inject=renameat2:error=EXDEV:when=1",
             "-e", f"inject={inject_spec}",
             real_py, "-IBS", "-c", mover_src, "--", str(sp_src), str(sp_dst)],
            env=env, capture_output=True, text=True, timeout=15, check=False,
        )
        assert p_post.returncode == 3, (sig_name, tag, p_post.returncode, p_post.stderr)
        assert "Traceback" not in p_post.stderr and "KeyboardInterrupt" not in p_post.stderr, p_post.stderr
        assert no_stage_left(sig_post), list(sig_post.iterdir())
        assert (sp_dst / "f").read_text(encoding="utf-8") == "post-pub\n"

    xpub_parent = writable_xdev_dir(work)
    if xpub_parent is not None:
        xpub_tmp = Path(tempfile.mkdtemp(dir=xpub_parent, prefix="cleaner_xpub_sig_"))
        xpub_dst_dir = work / f"sig_xpub_{sig_num}"
        xpub_dst_dir.mkdir(exist_ok=True)
        try:
            xpub_src = xpub_tmp / "src"
            xpub_src.write_text("xpub-sig\n", encoding="utf-8")
            xpub_dst = xpub_dst_dir / "dst"
            p_xpub = subprocess.run(
                [strace_bin, "-qq", "-o", "/dev/null",
                 "-e", f"inject=renameat2:signal={sig_name}:when=2",
                 real_py, "-IBS", "-c", mover_src, "--", str(xpub_src), str(xpub_dst)],
                env=env, capture_output=True, text=True, timeout=15, check=False,
            )
            assert p_xpub.returncode == 3, (sig_name, p_xpub.returncode, p_xpub.stderr)
            assert "Traceback" not in p_xpub.stderr and "KeyboardInterrupt" not in p_xpub.stderr, p_xpub.stderr
            assert no_stage_left(xpub_dst_dir), list(xpub_dst_dir.iterdir())
            assert xpub_dst.read_text(encoding="utf-8") == "xpub-sig\n"
        finally:
            shutil.rmtree(xpub_tmp, ignore_errors=True)

# 13b. The staging directory is pinned by fd: renaming it during cp and planting a symlink at its
#      name (possible for whoever owns the destination parent of a privileged restore) must not
#      redirect the copy or the publish into the symlink's target.
swap_dir = work / "swap_case"
swap_dir.mkdir(exist_ok=True)
swap_src = swap_dir / "src"
swap_dst = swap_dir / "dst"
swap_src.write_text("swap-data\n", encoding="utf-8")
swap_decoy = work / "swap_decoy"
swap_decoy.mkdir(exist_ok=True)
(swap_decoy / "p").write_text("victim\n", encoding="utf-8")
cp_swap = stub("cp", f"""
src_arg="${{@: -2:1}}" stage_p="${{!#}}"
src="$src_arg"
if [[ "$src_arg" == /proc/self/fd/*/* ]]; then
  src_rest="${{src_arg#/proc/self/fd/}}"
  src_parent_abs=$(readlink "/proc/$$/fd/${{src_rest%%/*}}")
  src="${{src_parent_abs%/}}/${{src_rest#*/}}"
fi
if [[ "$src" == "{swap_src}" && "$stage_p" == /proc/self/fd/*/p ]]; then
  for d in "{swap_dir}"/.cleaner-stage.*; do
    mv -- "$d" "{swap_dir}/moved-stage"
    ln -s -- "{swap_decoy}" "$d"
  done
fi
exec "{real_cp}" "$@"
""")
try:
    p_swap = subprocess.run(
        [strace_bin, "-qq", "-o", "/dev/null", "-e", "inject=renameat2:error=EXDEV:when=1",
         real_py, "-IBS", "-c", mover_src, "--", str(swap_src), str(swap_dst)],
        env=env, capture_output=True, text=True, timeout=15, check=False,
    )
finally:
    cp_swap.unlink(missing_ok=True)
assert (swap_dir / "moved-stage").is_dir(), list(swap_dir.iterdir())
assert (swap_decoy / "p").read_text(encoding="utf-8") == "victim\n", p_swap.stderr
assert sorted(x.name for x in swap_decoy.iterdir()) == ["p"], list(swap_decoy.iterdir())
assert p_swap.returncode == 0, (p_swap.returncode, p_swap.stderr)
assert swap_dst.read_text(encoding="utf-8") == "swap-data\n" and not swap_src.exists()

# 13c (T1a, guards R1 & R8). During cp move a non-empty decoy directory onto .cleaner-stage.<hex>
#     and plant a rival at DEST: cleanup_stage must empty only the pinned (renamed) stage_fd, leave
#     the decoy intact (including read-only subdir permissions), and exit 2. Also verify post-publish
#     rmdir refuses to remove an empty decoy swapped onto .cleaner-stage.<hex> (R8).
r1_dir = work / "r1_swap_rival"
r1_dir.mkdir(exist_ok=True)
r1_src = r1_dir / "src"
r1_dst = r1_dir / "dst"
r1_src.write_text("r1-src-data\n", encoding="utf-8")
r1_decoy = work / "r1_decoy"
(r1_decoy / "ro_sub").mkdir(parents=True)
(r1_decoy / "victim.txt").write_text("do-not-delete\n", encoding="utf-8")
(r1_decoy / "ro_sub" / "keep.txt").write_text("keep-ro\n", encoding="utf-8")
(r1_decoy / "ro_sub").chmod(0o555)
r1_stage_name_file = work / "r1_stage_name"
r1_stage_name_file.unlink(missing_ok=True)
cp_r1 = stub("cp", f"""
src_arg="${{@: -2:1}}" stage_p="${{!#}}"
src="$src_arg"
if [[ "$src_arg" == /proc/self/fd/*/* ]]; then
  src_rest="${{src_arg#/proc/self/fd/}}"
  src_parent_abs=$(readlink "/proc/$$/fd/${{src_rest%%/*}}")
  src="${{src_parent_abs%/}}/${{src_rest#*/}}"
fi
if [[ "$src" == "{r1_src}" && "$stage_p" == /proc/self/fd/*/p ]]; then
  for d in "{r1_dir}"/.cleaner-stage.*; do
    printf '%s' "${{d##*/}}" > "{r1_stage_name_file}"
    "{real_mv}" -- "$d" "{r1_dir}/moved-stage"
    "{real_mv}" -- "{r1_decoy}" "$d"
  done
  printf 'r1-rival\\n' > "{r1_dst}"
fi
exec "{real_cp}" "$@"
""")
try:
    p_r1 = subprocess.run(
        [strace_bin, "-qq", "-o", "/dev/null", "-e", "inject=renameat2:error=EXDEV:when=1",
         real_py, "-IBS", "-c", mover_src, "--", str(r1_src), str(r1_dst)],
        env=env, capture_output=True, text=True, timeout=15, check=False,
    )
finally:
    cp_r1.unlink(missing_ok=True)
r1_swapped_decoy = r1_dir / r1_stage_name_file.read_text(encoding="utf-8")
try:
    assert p_r1.returncode == 2, (p_r1.returncode, p_r1.stderr)
    assert r1_dst.read_text(encoding="utf-8") == "r1-rival\n"
    assert r1_src.read_text(encoding="utf-8") == "r1-src-data\n"
    assert (r1_swapped_decoy / "victim.txt").read_text(encoding="utf-8") == "do-not-delete\n"
    assert (r1_swapped_decoy / "ro_sub" / "keep.txt").read_text(encoding="utf-8") == "keep-ro\n"
    assert stat.S_IMODE((r1_swapped_decoy / "ro_sub").lstat().st_mode) == 0o555
    assert (r1_dir / "moved-stage").is_dir() and list((r1_dir / "moved-stage").iterdir()) == []
finally:
    if (r1_swapped_decoy / "ro_sub").exists():
        (r1_swapped_decoy / "ro_sub").chmod(0o700)

# R8: post-publish rmdir must not remove an empty decoy directory swapped onto .cleaner-stage.<hex>.
r8_dir = work / "r8_swap_empty"
r8_dir.mkdir(exist_ok=True)
r8_src = r8_dir / "src"
r8_dst = r8_dir / "dst"
r8_src.write_text("r8-src-data\n", encoding="utf-8")
r8_empty_decoy = work / "r8_empty_decoy"
r8_empty_decoy.mkdir()
r8_stage_name_file = work / "r8_stage_name"
r8_stage_name_file.unlink(missing_ok=True)
cp_r8 = stub("cp", f"""
src_arg="${{@: -2:1}}" stage_p="${{!#}}"
src="$src_arg"
if [[ "$src_arg" == /proc/self/fd/*/* ]]; then
  src_rest="${{src_arg#/proc/self/fd/}}"
  src_parent_abs=$(readlink "/proc/$$/fd/${{src_rest%%/*}}")
  src="${{src_parent_abs%/}}/${{src_rest#*/}}"
fi
if [[ "$src" == "{r8_src}" && "$stage_p" == /proc/self/fd/*/p ]]; then
  for d in "{r8_dir}"/.cleaner-stage.*; do
    printf '%s' "${{d##*/}}" > "{r8_stage_name_file}"
    "{real_mv}" -- "$d" "{r8_dir}/moved-stage"
    "{real_mv}" -- "{r8_empty_decoy}" "$d"
  done
fi
exec "{real_cp}" "$@"
""")
try:
    p_r8 = subprocess.run(
        [strace_bin, "-qq", "-o", "/dev/null", "-e", "inject=renameat2:error=EXDEV:when=1",
         real_py, "-IBS", "-c", mover_src, "--", str(r8_src), str(r8_dst)],
        env=env, capture_output=True, text=True, timeout=15, check=False,
    )
finally:
    cp_r8.unlink(missing_ok=True)
assert p_r8.returncode == 0, (p_r8.returncode, p_r8.stderr)
assert r8_dst.read_text(encoding="utf-8") == "r8-src-data\n" and not r8_src.exists()
r8_swapped_decoy = r8_dir / r8_stage_name_file.read_text(encoding="utf-8")
assert r8_swapped_decoy.is_dir() and not r8_swapped_decoy.is_symlink(), "post-publish rmdir deleted swapped empty decoy!"

# 13d (T1b, guards R1 mkdir->open swap). From a wrapper around the mover's os.mkdir, swap the new
#     .cleaner-stage.<hex> between mkdir and open with (a) a mode-0755 non-empty decoy directory
#     and (b) a symlink to a non-empty decoy directory: mover must leave both untouched and exit 1.
for swap_kind in ("mode0755", "symlink"):
    m_dir = work / f"r1_mkdir_open_{swap_kind}"
    m_dir.mkdir(exist_ok=True)
    m_src = m_dir / "src"
    m_dst = m_dir / "dst"
    m_src.write_text("m-src\n", encoding="utf-8")
    m_decoy = work / f"r1_mkdir_decoy_{swap_kind}"
    m_decoy.mkdir(mode=0o755)
    m_decoy.chmod(0o755)
    (m_decoy / "precious.txt").write_text(f"keep-{swap_kind}\n", encoding="utf-8")
    # Swap synchronously inside the mover's own os.mkdir (no timing race): a prefix wraps
    # os.mkdir so the new .cleaner-stage.<hex> is replaced before the mover opens it.
    swap_prefix = (
        "import os as _sw_os\n"
        "_sw_real_mkdir = _sw_os.mkdir\n"
        "def _sw_mkdir(name, mode=0o777, *, dir_fd=None):\n"
        "    _sw_real_mkdir(name, mode, dir_fd=dir_fd)\n"
        "    if dir_fd is not None and bytes(name).startswith(b'.cleaner-stage.'):\n"
        "        _sw_os.rename(name, b'real-stage-aside', src_dir_fd=dir_fd, dst_dir_fd=dir_fd)\n"
        f"        if {swap_kind!r} == 'mode0755':\n"
        f"            _sw_os.rename({str(m_decoy)!r}, name, dst_dir_fd=dir_fd)\n"
        "        else:\n"
        f"            _sw_os.symlink({str(m_decoy)!r}, name, dir_fd=dir_fd)\n"
        "_sw_os.mkdir = _sw_mkdir\n"
    )
    p_m = subprocess.run(
        [strace_bin, "-qq", "-o", "/dev/null",
         "-e", "inject=renameat2:error=EXDEV:when=1",
         real_py, "-IBS", "-c", swap_prefix + mover_src, "--", str(m_src), str(m_dst)],
        env=env, capture_output=True, text=True, timeout=15, check=False,
    )
    swapped_path = list(m_dir.glob(".cleaner-stage.*"))
    assert len(swapped_path) == 1 and (m_dir / "real-stage-aside").is_dir(), (swap_kind, p_m.stderr)
    assert p_m.returncode == 1, (swap_kind, p_m.returncode, p_m.stderr)
    assert m_src.read_text(encoding="utf-8") == "m-src\n" and not m_dst.exists()
    if swap_kind == "mode0755":
        assert (swapped_path[0] / "precious.txt").read_text(encoding="utf-8") == "keep-mode0755\n"
    else:
        assert swapped_path[0].is_symlink()
        assert (m_decoy / "precious.txt").read_text(encoding="utf-8") == "keep-symlink\n"

# 13e (T5, guards R5 shell fallback). Mirror test #13 signals for _payload_move_shell_fallback:
#     pre-publish SIGINT -> 130 and SIGTERM -> 143 with stage removed; during-publish and
#     post-publish SIGINT/SIGTERM -> 3 with stage removed and DEST intact.
for sig_num, want_rc in ((signal.SIGINT, 130), (signal.SIGTERM, 143)):
    fb_sig_dir = work / f"fb_sig_pre_{sig_num}"
    fb_sig_dir.mkdir(exist_ok=True)
    fs_src = fb_sig_dir / "src"
    fs_dst = fb_sig_dir / "dst"
    fs_src.write_text("fb-sig-data\n", encoding="utf-8")
    mv_fb_sig = stub("mv", f"""
if [[ "${{@: -2:1}}" == "{fs_src}" ]]; then
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=EXDEV:when=1 "{real_mv}" "$@"
fi
exec "{real_mv}" "$@"
""")
    cp_fb_sig = stub("cp", f"""
if [[ "${{@: -2:1}}" == "{fs_src}" && "${{!#}}" == "{fb_sig_dir}/.cleaner-stage."*"/p" ]]; then
  kill -{int(sig_num)} "$PPID"
  exec sleep 5
fi
exec "{real_cp}" "$@"
""")
    try:
        p_fb_sig = subprocess.run(
            ["bash", "-euo", "pipefail", "-c",
             fb_funcs + '\n_MV_LACKS_NO_COPY=""\n_payload_move_shell_fallback "$1" "$2"',
             "_", str(fs_src), str(fs_dst)],
            env=env, capture_output=True, text=True, timeout=15, check=False,
        )
    finally:
        mv_fb_sig.unlink(missing_ok=True)
        cp_fb_sig.unlink(missing_ok=True)
    assert p_fb_sig.returncode == want_rc, (sig_num, p_fb_sig.returncode, p_fb_sig.stderr)
    assert no_stage_left(fb_sig_dir), list(fb_sig_dir.iterdir())
    assert fs_src.read_text(encoding="utf-8") == "fb-sig-data\n" and not fs_dst.exists()

for sig_num in (signal.SIGINT, signal.SIGTERM):
    # Signal to the whole process group right after the publishing mv renamed stage/p -> dst,
    # through the privileged entry point (sudo mocked, no root python3): the outer bash -c must
    # wait and the fallback must defer the signal and exit 3, never 130/143 or killed. The
    # wrapper's own trap stands in for the cleaner's main-shell handlers.
    fb_pub_dir = work / f"fb_sig_pub_{sig_num}"
    fb_pub_dir.mkdir(exist_ok=True)
    fp_src = fb_pub_dir / "src"
    fp_dst = fb_pub_dir / "dst"
    fp_src.write_text("fb-pub-sig\n", encoding="utf-8")
    mv_fb_pub = stub("mv", f"""
if [[ "${{@: -2:1}}" == "{fp_src}" ]]; then
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=EXDEV:when=1 "{real_mv}" "$@"
fi
if [[ "${{@: -2:1}}" == "{fb_pub_dir}/.cleaner-stage."*"/p" ]]; then
  trap '' INT TERM
  rc=0
  "{real_mv}" "$@" || rc=$?
  kill -{int(sig_num)} 0
  exit "$rc"
fi
exec "{real_mv}" "$@"
""")
    try:
        p_fb_pub = subprocess.run(
            ["bash", "-euo", "pipefail", "-c",
             fb_funcs + "\n" + mover_funcs
             + '\nwith_sudo() { shift; "$@"; }\n_sudo_has_python3() { return 1; }'
             + '\n_MV_LACKS_NO_COPY=""\ntrap true INT TERM\nrc=0\n_move_payload_noreplace true "$1" "$2" || rc=$?\nexit "$rc"',
             "_", str(fp_src), str(fp_dst)],
            env=env, capture_output=True, text=True, timeout=15, check=False,
            start_new_session=True,
        )
    finally:
        mv_fb_pub.unlink(missing_ok=True)
    assert p_fb_pub.returncode == 3, (sig_num, p_fb_pub.returncode, p_fb_pub.stderr)
    assert no_stage_left(fb_pub_dir), list(fb_pub_dir.iterdir())
    assert fp_dst.read_text(encoding="utf-8") == "fb-pub-sig\n"
    assert fp_src.read_text(encoding="utf-8") == "fb-pub-sig\n"

    # Signal arriving post-publish during directory source removal.
    fb_post_dir = work / f"fb_sig_post_{sig_num}"
    fb_post_dir.mkdir(exist_ok=True)
    fpost_src = fb_post_dir / "src_dir"
    fpost_src.mkdir()
    (fpost_src / "f").write_text("fb-post-pub\n", encoding="utf-8")
    fpost_dst = fb_post_dir / "dst_dir"
    mv_fb_post = stub("mv", f"""
if [[ "${{@: -2:1}}" == "{fpost_src}" ]]; then
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=EXDEV:when=1 "{real_mv}" "$@"
fi
exec "{real_mv}" "$@"
""")
    rm_fb_post = stub("rm", f"""
if [[ "${{!#}}" == "{fpost_src}" ]]; then
  kill -{int(sig_num)} "$PPID"
  exec sleep 5
fi
exec "{real_rm}" "$@"
""")
    try:
        p_fb_post = subprocess.run(
            ["bash", "-euo", "pipefail", "-c",
             fb_funcs + '\n_MV_LACKS_NO_COPY=""\n_payload_move_shell_fallback "$1" "$2"',
             "_", str(fpost_src), str(fpost_dst)],
            env=env, capture_output=True, text=True, timeout=15, check=False,
        )
    finally:
        mv_fb_post.unlink(missing_ok=True)
        rm_fb_post.unlink(missing_ok=True)
    assert p_fb_post.returncode == 3, (sig_num, p_fb_post.returncode, p_fb_post.stderr)
    assert no_stage_left(fb_post_dir), list(fb_post_dir.iterdir())
    assert (fpost_dst / "f").read_text(encoding="utf-8") == "fb-post-pub\n"

# 13g (perf). Unprivileged same-filesystem moves rename with mv --no-copy without starting the
#     Python mover; on EXDEV or unlisted filesystem magic (exit 23) the Python mover still runs
#     and completes the move.
fast_dir = work / "fast_same_fs"
fast_dir.mkdir(exist_ok=True)
py_log = fast_dir / "python-calls.log"
py_stub = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
  echo mover >> "{py_log}"
fi
exec "{real_py}" "$@"
""")
fast_cmd = (fb_funcs + "\n" + mover_funcs
            + '\n_MV_LACKS_NO_COPY=""\n_PAYLOAD_MOVE_PY_ONELINE="$MOVER_ONELINE"'
            + '\nrc=0\n_move_payload_noreplace false "$1" "$2" || rc=$?\nexit "$rc"')
fast_env = dict(env, MOVER_ONELINE='exec("# payload-move-noreplace\\n" + ' + repr(mover_src) + ')')
try:
    f_src = fast_dir / "src"
    f_dst = fast_dir / "dst"
    f_src.write_text("fast\n", encoding="utf-8")
    p_fast = subprocess.run(["bash", "-euo", "pipefail", "-c", fast_cmd, "_", str(f_src), str(f_dst)],
                            env=fast_env, capture_output=True, text=True, timeout=15, check=False)
    assert p_fast.returncode == 0, (p_fast.returncode, p_fast.stderr)
    assert f_dst.read_text(encoding="utf-8") == "fast\n" and not f_src.exists()
    assert not py_log.exists(), py_log.read_text(encoding="utf-8")
    # A rival destination still wins on the fast path (exit 2, both kept).
    f_src.write_text("fast2\n", encoding="utf-8")
    p_rival = subprocess.run(["bash", "-euo", "pipefail", "-c", fast_cmd, "_", str(f_src), str(f_dst)],
                             env=fast_env, capture_output=True, text=True, timeout=15, check=False)
    assert p_rival.returncode == 2, (p_rival.returncode, p_rival.stderr)
    assert f_dst.read_text(encoding="utf-8") == "fast\n" and f_src.read_text(encoding="utf-8") == "fast2\n"
    assert not py_log.exists(), py_log.read_text(encoding="utf-8")
    # EXDEV from mv: the Python mover runs and finishes the cross-filesystem move.
    x_src = fast_dir / "xsrc"
    x_dst = fast_dir / "xdst"
    x_src.write_text("cross\n", encoding="utf-8")
    mv_fast_x = stub("mv", f"""
if [[ "${{@: -2:1}}" == "{x_src}" ]]; then
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=EXDEV:when=1 "{real_mv}" "$@"
fi
exec "{real_mv}" "$@"
""")
    try:
        p_x = subprocess.run(["bash", "-euo", "pipefail", "-c", fast_cmd, "_", str(x_src), str(x_dst)],
                             env=fast_env, capture_output=True, text=True, timeout=15, check=False)
    finally:
        mv_fast_x.unlink(missing_ok=True)
    assert p_x.returncode == 0, (p_x.returncode, p_x.stderr)
    assert x_dst.read_text(encoding="utf-8") == "cross\n" and not x_src.exists()
    assert py_log.read_text(encoding="utf-8") == "mover\n"
    # Unlisted filesystem magic (exit 23 from _payload_rename_same_fs): quiet fallback to Python.
    u_src = fast_dir / "usrc"
    u_dst = fast_dir / "udst"
    u_src.write_text("unlisted\n", encoding="utf-8")
    stat_fast_u = stub("stat", f"""
if [[ "${{1:-}}" == -f && "${{2:-}}" == -c && "${{3:-}}" == %t ]]; then
  echo 65735546
  exit 0
fi
exec "{real_stat}" "$@"
""")
    try:
        p_u = subprocess.run(["bash", "-euo", "pipefail", "-c", fast_cmd, "_", str(u_src), str(u_dst)],
                             env=fast_env, capture_output=True, text=True, timeout=15, check=False)
    finally:
        stat_fast_u.unlink(missing_ok=True)
    assert p_u.returncode == 0 and p_u.stderr == "", (p_u.returncode, p_u.stderr)
    assert u_dst.read_text(encoding="utf-8") == "unlisted\n" and not u_src.exists()
    assert py_log.read_text(encoding="utf-8") == "mover\nmover\n"
finally:
    py_stub.unlink(missing_ok=True)

# 13f (T2, guards R2). Replacing the source after cp copies must exit 3 leaving the replacement
#     intact (Python mover file & directory, and shell fallback). Also verify swapped source
#     ancestor during cp does not redirect removal, and symlinked non-final destination/staging
#     ancestors are refused by the component-by-component O_NOFOLLOW walk.
t2_dir = work / "t2_replace"
t2_dir.mkdir(exist_ok=True)
t2_py_src = t2_dir / "py_file_src"
t2_py_dst = t2_dir / "py_file_dst"
t2_py_src.write_text("t2-orig-file\n", encoding="utf-8")
cp_t2_py = stub("cp", f"""
src_arg="${{@: -2:1}}" stage_p="${{!#}}"
"{real_cp}" "$@"
src="$src_arg"
if [[ "$src_arg" == /proc/self/fd/*/* ]]; then
  src_rest="${{src_arg#/proc/self/fd/}}"
  src_parent_abs=$(readlink "/proc/$$/fd/${{src_rest%%/*}}")
  src="${{src_parent_abs%/}}/${{src_rest#*/}}"
fi
if [[ "$src" == "{t2_py_src}" && "$stage_p" == /proc/self/fd/*/p ]]; then
  printf 't2-replacement-file\\n' > "{t2_py_src}.new"
  "{real_mv}" -f -- "{t2_py_src}.new" "{t2_py_src}"
fi
""")
try:
    p_t2_py = subprocess.run(
        [strace_bin, "-qq", "-o", "/dev/null", "-e", "inject=renameat2:error=EXDEV:when=1",
         real_py, "-IBS", "-c", mover_src, "--", str(t2_py_src), str(t2_py_dst)],
        env=env, capture_output=True, text=True, timeout=15, check=False,
    )
finally:
    cp_t2_py.unlink(missing_ok=True)
assert p_t2_py.returncode == 3, (p_t2_py.returncode, p_t2_py.stderr)
assert t2_py_dst.read_text(encoding="utf-8") == "t2-orig-file\n"
assert t2_py_src.read_text(encoding="utf-8") == "t2-replacement-file\n"
assert no_stage_left(t2_dir)

# Python mover directory source replaced after cp.
t2_dsrc = t2_dir / "py_dir_src"
t2_ddst = t2_dir / "py_dir_dst"
t2_dsrc.mkdir()
(t2_dsrc / "orig.txt").write_text("t2-orig-dir\n", encoding="utf-8")
cp_t2_dir = stub("cp", f"""
src_arg="${{@: -2:1}}" stage_p="${{!#}}"
"{real_cp}" "$@"
src="$src_arg"
if [[ "$src_arg" == /proc/self/fd/*/* ]]; then
  src_rest="${{src_arg#/proc/self/fd/}}"
  src_parent_abs=$(readlink "/proc/$$/fd/${{src_rest%%/*}}")
  src="${{src_parent_abs%/}}/${{src_rest#*/}}"
fi
if [[ "$src" == "{t2_dsrc}" && "$stage_p" == /proc/self/fd/*/p ]]; then
  "{real_mv}" -- "{t2_dsrc}" "{t2_dsrc}.aside"
  mkdir -- "{t2_dsrc}"
  printf 't2-replacement-dir\\n' > "{t2_dsrc}/new.txt"
fi
""")
try:
    p_t2_dir = subprocess.run(
        [strace_bin, "-qq", "-o", "/dev/null", "-e", "inject=renameat2:error=EXDEV:when=1",
         real_py, "-IBS", "-c", mover_src, "--", str(t2_dsrc), str(t2_ddst)],
        env=env, capture_output=True, text=True, timeout=15, check=False,
    )
finally:
    cp_t2_dir.unlink(missing_ok=True)
assert p_t2_dir.returncode == 3, (p_t2_dir.returncode, p_t2_dir.stderr)
assert (t2_ddst / "orig.txt").read_text(encoding="utf-8") == "t2-orig-dir\n"
assert (t2_dsrc / "new.txt").read_text(encoding="utf-8") == "t2-replacement-dir\n"
assert no_stage_left(t2_dir)

# Swapped source ancestor during cp cannot redirect directory removal onto a decoy tree.
t2_anc_dir = work / "t2_anc_swap"
(t2_anc_dir / "real_anc" / "sub" / "src_tree").mkdir(parents=True)
(t2_anc_dir / "real_anc" / "sub" / "src_tree" / "item.txt").write_text("anc-payload\n", encoding="utf-8")
(t2_anc_dir / "decoy_anc" / "sub" / "src_tree").mkdir(parents=True)
(t2_anc_dir / "decoy_anc" / "sub" / "src_tree" / "victim.txt").write_text("anc-decoy-intact\n", encoding="utf-8")
t2_anc_src = t2_anc_dir / "real_anc" / "sub" / "src_tree"
t2_anc_dst = t2_anc_dir / "dst_tree"
cp_t2_anc = stub("cp", f"""
src_arg="${{@: -2:1}}" stage_p="${{!#}}"
"{real_cp}" "$@"
src="$src_arg"
if [[ "$src_arg" == /proc/self/fd/*/* ]]; then
  src_rest="${{src_arg#/proc/self/fd/}}"
  src_parent_abs=$(readlink "/proc/$$/fd/${{src_rest%%/*}}")
  src="${{src_parent_abs%/}}/${{src_rest#*/}}"
fi
if [[ "$src" == "{t2_anc_src}" && "$stage_p" == /proc/self/fd/*/p ]]; then
  "{real_mv}" -- "{t2_anc_dir}/real_anc" "{t2_anc_dir}/real_anc.moved"
  ln -s -- "{t2_anc_dir}/decoy_anc" "{t2_anc_dir}/real_anc"
fi
""")
try:
    p_t2_anc = subprocess.run(
        [strace_bin, "-qq", "-o", "/dev/null", "-e", "inject=renameat2:error=EXDEV:when=1",
         real_py, "-IBS", "-c", mover_src, "--", str(t2_anc_src), str(t2_anc_dst)],
        env=env, capture_output=True, text=True, timeout=15, check=False,
    )
finally:
    cp_t2_anc.unlink(missing_ok=True)
assert p_t2_anc.returncode == 0, (p_t2_anc.returncode, p_t2_anc.stderr)
assert (t2_anc_dst / "item.txt").read_text(encoding="utf-8") == "anc-payload\n"
assert not (t2_anc_dir / "real_anc.moved" / "sub" / "src_tree").exists()
assert (t2_anc_dir / "decoy_anc" / "sub" / "src_tree" / "victim.txt").read_text(encoding="utf-8") == "anc-decoy-intact\n"

# Non-final symlinked ancestor in dest_parent or stage_parent is refused by open_dir_walk.
t2_sym_dir = work / "t2_sym_parent"
(t2_sym_dir / "real_target" / "sub").mkdir(parents=True)
(t2_sym_dir / "sym_anc").symlink_to(t2_sym_dir / "real_target")
t2_sym_src = t2_sym_dir / "src"
t2_sym_src.write_text("stay-put\n", encoding="utf-8")
p_t2_sym = subprocess.run(
    [real_py, "-IBS", "-c", mover_src, "--", str(t2_sym_src), str(t2_sym_dir / "sym_anc" / "sub" / "dst")],
    env=env, capture_output=True, text=True, timeout=15, check=False,
)
assert p_t2_sym.returncode == 1, (p_t2_sym.returncode, p_t2_sym.stderr)
assert t2_sym_src.read_text(encoding="utf-8") == "stay-put\n"
assert not (t2_sym_dir / "real_target" / "sub" / "dst").exists()

# Shell fallback source replaced after cp.
t2_fb_src = t2_dir / "fb_file_src"
t2_fb_dst = t2_dir / "fb_file_dst"
t2_fb_src.write_text("t2-fb-orig\n", encoding="utf-8")
mv_t2_fb = stub("mv", f"""
if [[ "${{@: -2:1}}" == "{t2_fb_src}" ]]; then
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=EXDEV:when=1 "{real_mv}" "$@"
fi
exec "{real_mv}" "$@"
""")
cp_t2_fb = stub("cp", f"""
"{real_cp}" "$@"
if [[ "${{@: -2:1}}" == "{t2_fb_src}" && "${{!#}}" == "{t2_dir}/.cleaner-stage."*"/p" ]]; then
  printf 't2-fb-replacement\\n' > "{t2_fb_src}.new"
  "{real_mv}" -f -- "{t2_fb_src}.new" "{t2_fb_src}"
fi
""")
try:
    p_t2_fb = subprocess.run(
        ["bash", "-euo", "pipefail", "-c",
         fb_funcs + '\n_MV_LACKS_NO_COPY=""\n_payload_move_shell_fallback "$1" "$2"',
         "_", str(t2_fb_src), str(t2_fb_dst)],
        env=env, capture_output=True, text=True, timeout=15, check=False,
    )
finally:
    mv_t2_fb.unlink(missing_ok=True)
    cp_t2_fb.unlink(missing_ok=True)
assert p_t2_fb.returncode == 3, (p_t2_fb.returncode, p_t2_fb.stderr)
assert t2_fb_dst.read_text(encoding="utf-8") == "t2-fb-orig\n"
assert t2_fb_src.read_text(encoding="utf-8") == "t2-fb-replacement\n"
assert no_stage_left(t2_dir)

# 14. Real-mover exit-3 test (publish succeeds on EXDEV, source unlink fails with EACCES on 0500
#     source parent): both copies and the pending mapping are retained and reported.
if os.geteuid() != 0:
    reset_quarantine()
    e3_root = home / "xfs_real_exit3"
    (e3_root / "ro_sub").mkdir(parents=True)
    e3_file = e3_root / "ro_sub" / "old.txt"
    e3_file.write_text("real-exit3-data\n", encoding="utf-8")
    os.utime(e3_file, (1, 1))
    (e3_root / "ro_sub").chmod(0o500)
    e3_cfg = work / "xfs_real_exit3.conf"
    e3_cfg.write_text(f"safe|Real Exit3|{e3_root}|real exit 3 test|5||\n", encoding="utf-8")
    py_e3 = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* && "${{@: -2:1}}" == "{e3_file}" ]]; then
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=EXDEV:when=1 "{real_py}" "$@"
fi
exec "{real_py}" "$@"
""")
    mv_e3 = stub("mv", f"""
if [[ "$*" == *"--no-copy"* && "${{@: -2:1}}" == "{e3_file}" ]]; then
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=EXDEV:when=1 "{real_mv}" "$@"
fi
exec "{real_mv}" "$@"
""")
    try:
        r_e3 = run_cmd("--config", str(e3_cfg), "--clean", "--trash", "--force", "--no-sudo", rc=1)
    finally:
        py_e3.unlink(missing_ok=True)
        mv_e3.unlink(missing_ok=True)
        (e3_root / "ro_sub").chmod(0o700)
    assert "manual inspection" in r_e3.stderr, r_e3.stderr
    sess_e3, = base.iterdir()
    assert no_stage_left(base) and no_stage_left(sess_e3)
    assert e3_file.read_text(encoding="utf-8") == "real-exit3-data\n"
    assert (sess_e3 / "0_Real_Exit3" / "ro_sub" / "old.txt").read_text(encoding="utf-8") == "real-exit3-data\n"
    meta_e3 = (sess_e3 / "quarantine.meta").read_text(encoding="utf-8")
    assert meta_e3.startswith("pending-aged|0_Real_Exit3|") and meta_e3.endswith("|manual\n"), meta_e3

# 14b (T8, guards partial_copy_still_in_source matching-symlink branch). Real-mover aged symlink
#     exit-3 rollback with --backup-conflicts: published dangling symlink matches quarantined source,
#     so restore removes the published symlink and rolls back the pre-restore backup.
reset_quarantine()
sess_sym3 = base / "2026-04-05_03-00-00"
(sess_sym3 / "0_SymE3" / "sub").mkdir(parents=True)
sym3_src = sess_sym3 / "0_SymE3" / "sub" / "link"
sym3_src.symlink_to("/nonexistent-sym3-target")
sym3_orig = home / "xfs_sym3_orig"
(sym3_orig / "sub").mkdir(parents=True)
sym3_dest = sym3_orig / "sub" / "link"
sym3_dest.write_text("orig-before-rollback\n", encoding="utf-8")
sym3_rec = f"aged|0_SymE3|{sym3_orig}|{owner}\n"
(sess_sym3 / "quarantine.meta").write_text(sym3_rec, encoding="utf-8")
py_sym3 = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* && "${{@: -2:1}}" == "{sym3_src}" ]]; then
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=EXDEV:when=1 -e inject=unlinkat:error=EACCES:when=2 "{real_py}" "$@"
fi
exec "{real_py}" "$@"
""")
mv_sym3 = stub("mv", f"""
if [[ "$*" == *"--no-copy"* && "${{@: -2:1}}" == "{sym3_src}" ]]; then
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=EXDEV:when=1 "{real_mv}" "$@"
fi
exec "{real_mv}" "$@"
""")
try:
    r_sym3 = run_cmd("--restore", sess_sym3.name, "--backup-conflicts", rc=1)
finally:
    py_sym3.unlink(missing_ok=True)
    mv_sym3.unlink(missing_ok=True)
assert "kept partial restore copy" not in r_sym3.stderr, r_sym3.stderr
assert "skipping cleanup of partial restore copy" not in r_sym3.stderr, r_sym3.stderr
assert not sym3_dest.is_symlink() and sym3_dest.read_text(encoding="utf-8") == "orig-before-rollback\n"
assert not (sym3_orig / "sub" / f"link.pre-restore-{sess_sym3.name}").exists()
assert sym3_src.is_symlink() and os.readlink(sym3_src) == "/nonexistent-sym3-target"
assert (sess_sym3 / "quarantine.meta").read_text(encoding="utf-8") == sym3_rec
assert no_stage_left(sym3_orig / "sub")

# 15. Leftover .cleaner-stage.* directory in quarantine root is reported once as a leftover staging
#     directory to remove by hand, excluded from inventory/du/metrics/doctor session counts, refused
#     by name, and skipped by purge.
reset_quarantine()
keep_sess = base / "2026-04-06_00-00-00"
keep_sess.mkdir(parents=True)
(keep_sess / "0_Item").write_text("small\n", encoding="utf-8")
(keep_sess / "quarantine.meta").write_text(
    f"full|0_Item|{home}/keep_item|{owner}\n", encoding="utf-8"
)
leftover_stage = base / ".cleaner-stage.deadbeef00112233"
leftover_stage.mkdir(mode=0o700)
(leftover_stage / "p").write_bytes(b"X" * 100000)

r_ls_txt = run_cmd("--list-sessions")
assert r_ls_txt.stderr.count("leftover staging directory") == 1, r_ls_txt.stderr
assert "remove it by hand" in r_ls_txt.stderr, r_ls_txt.stderr
assert ".cleaner-stage." not in r_ls_txt.stdout, r_ls_txt.stdout
assert "2026-04-06_00-00-00" in r_ls_txt.stdout

r_ls_json = run_cmd("--list-sessions", "--json")
assert r_ls_json.stderr.count("leftover staging directory") == 1, r_ls_json.stderr
ls_data = json.loads(r_ls_json.stdout)
assert [s["timestamp"] for s in ls_data["sessions"]] == ["2026-04-06_00-00-00"], ls_data
assert ls_data["corrupted_count"] == 0 and ls_data["sessions"][0]["unrecorded_entry_count"] == 0, ls_data

r_doc = run_cmd("--doctor", "--json")
doc_data = json.loads(r_doc.stdout)
assert doc_data["quarantine"]["session_count"] == 1 and doc_data["quarantine"]["corrupted_count"] == 0, doc_data
assert any("leftover staging directory" in w for w in doc_data["warnings"]), doc_data["warnings"]

empty_cfg = work / "xfs_metrics_empty.conf"
empty_cfg.write_text("# empty\n", encoding="utf-8")
metrics_path = work / "xfs_stage_metrics.prom"
run_cmd("--config", str(empty_cfg), "--clean", "--force",
        extra_env={"LINUX_CLEANER_METRICS_FILE": str(metrics_path)})
m_text = metrics_path.read_text(encoding="utf-8")
assert "linux_cleaner_quarantine_sessions 1\n" in m_text, m_text
assert "linux_cleaner_quarantine_corrupted_sessions 0\n" in m_text, m_text
m_bytes = int(re.search(r"^linux_cleaner_quarantine_bytes (\d+)$", m_text, re.M).group(1))
assert m_bytes < 50000, f"leftover 100 KiB staging dir was counted in quarantine_bytes={m_bytes}"

run_cmd("--restore", leftover_stage.name, rc=1)
run_cmd("--purge-sessions", leftover_stage.name, "--force", rc=1)
assert leftover_stage.is_dir() and (leftover_stage / "p").stat().st_size == 100000

r_purge = run_cmd("--purge-sessions", "all", "--force")
assert r_purge.stderr.count("leftover staging directory") == 1, r_purge.stderr
assert not keep_sess.exists()
assert leftover_stage.is_dir() and (leftover_stage / "p").stat().st_size == 100000

# 16. Completed full restore calls check_tree_mounts on source before moving (fails closed on mount check error).
reset_quarantine()
sess_mnt = base / "2026-04-07_00-00-00"
(sess_mnt / "0_Mnt").mkdir(parents=True)
(sess_mnt / "0_Mnt" / "data.txt").write_text("mnt-payload\n", encoding="utf-8")
mnt_orig = home / "mnt_full_orig"
(sess_mnt / "quarantine.meta").write_text(f"full|0_Mnt|{mnt_orig}|{owner}\n", encoding="utf-8")
rp_stub = stub("realpath", f"""
if [[ "${{1:-}}" == -m && "${{!#}}" == "{sess_mnt}/0_Mnt" ]]; then
  exit 1
fi
exec "{real_realpath}" "$@"
""")
try:
    r_mnt = run_cmd("--restore", sess_mnt.name, rc=1)
finally:
    rp_stub.unlink(missing_ok=True)
assert "cannot verify mount points" in r_mnt.stderr, r_mnt.stderr
assert not mnt_orig.exists() and (sess_mnt / "0_Mnt" / "data.txt").read_text(encoding="utf-8") == "mnt-payload\n"
XFS_RIVAL_PY
  echo -e "${RED}FAIL: Cross-Filesystem Move Preserves Late Rival Destination failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: cross-filesystem payload moves stage exclusively, publish via renameat2(RENAME_NOREPLACE), preserve late rivals, and fail closed when safe publication is unavailable.${NC}"

echo -e "\n${BOLD}Test Case: Aged Quarantine Syncs Before Unlink${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$MOCK_HOME" "$TEST_ENV_DIR" <<'AGED_SYNC_PY'; then
import os
import re
import shutil
import signal
import socket
import stat
import subprocess
import sys
from pathlib import Path

cleaner, home, work = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3])
base = home / ".cache" / "linux-cleaner" / "quarantine"
real_py = sys.executable
real_mv = shutil.which("mv")
real_sync = shutil.which("sync")
strace_bin = shutil.which("strace")
assert strace_bin, "strace is required to verify EXDEV fsync ordering and error handling"

env = {
    "HOME": str(home),
    "XDG_STATE_HOME": str(work / "state"),
    "PATH": f"{work}/bin:{os.environ['PATH']}",
    "TMPDIR": os.environ.get("TMPDIR", "/tmp"),
    "NO_COLOR": "1",
    "TEST_ENV_DIR": str(work),
}

def run_cmd(*args, rc=0, extra_env=None):
    run_env = dict(env)
    if extra_env:
        run_env.update(extra_env)
    p = subprocess.run([cleaner, *args], env=run_env, stdin=subprocess.DEVNULL,
                       capture_output=True, text=True, timeout=30, check=False)
    assert p.returncode == rc, (args, p.returncode, p.stdout, p.stderr)
    return p

def stub(name, script):
    path = work / "bin" / name
    path.write_text("#!/usr/bin/env bash\nset -eu\n" + script, encoding="utf-8")
    path.chmod(0o755)
    return path

def reset_quarantine():
    if base.exists():
        for p in sorted(base.rglob("*"), reverse=True):
            if p.is_dir() and not p.is_symlink():
                try:
                    p.chmod(0o700)
                except OSError:
                    pass
                p.rmdir()
            else:
                p.unlink()
        base.rmdir()

def no_stage_left(directory):
    return not list(directory.glob(".cleaner-stage.*"))

def parse_trace(trace_path):
    events = []
    for line in trace_path.read_text(encoding="utf-8").splitlines():
        m = re.match(r"^(?:\[pid\s+\d+\]\s+)?(fsync|fdatasync|syncfs|renameat2|unlinkat)\((.*)\)\s+=\s+(-?\d+)(.*)$", line)
        if m:
            events.append((m.group(1), m.group(2), int(m.group(3)), m.group(4)))
    return events

def fsync_target(arg_str):
    m = re.search(r"<([^>]+)>", arg_str)
    return m.group(1) if m else arg_str

helper_script = Path(cleaner).read_text(encoding="utf-8")
m_py = re.search(r"readonly _PAYLOAD_MOVE_PY='(.*?)'\n", helper_script, re.S)
assert m_py, "could not locate _PAYLOAD_MOVE_PY in cleaner.sh"
mover_src = m_py.group(1)

def extract_bash_funcs(src_text, names):
    out = []
    lines = src_text.splitlines()
    for name in names:
        start = next(i for i, l in enumerate(lines) if l.startswith(f"{name}() {{"))
        end = next(i for i in range(start + 1, len(lines)) if lines[i] == "}")
        out.append("\n".join(lines[start:end + 1]))
    return "\n".join(out)

fb_funcs = extract_bash_funcs(
    helper_script,
    ["_mv_lacks_no_copy", "_mv_noreplace_rename_only", "_payload_stage_cleanup_local",
     "_payload_root_dir_chain_safe", "_payload_rename_same_fs", "_payload_move_shell_fallback"],
)
mover_funcs = extract_bash_funcs(helper_script, ["_move_payload_noreplace"])

# 1. Unprivileged aged EXDEV move (Python mover): verify fsync order and injected fsync failures
#    at staged regular file (pre-publish -> exit 1), nested staging ancestor (pre-publish -> exit 1),
#    and destination parent dir (post-publish -> exit 3, source kept alongside published copy).
def make_aged_target(dirname, payload):
    tdir = home / dirname
    if tdir.exists():
        shutil.rmtree(tdir)
    (tdir / "deep" / "sub").mkdir(parents=True)
    f = tdir / "deep" / "sub" / "old.txt"
    f.write_text(payload, encoding="utf-8")
    os.utime(f, (1, 1))
    return tdir, f

reset_quarantine()
u_dir, u_file = make_aged_target("aged_sync_unpriv_ok", "aged-unpriv-bytes\n")
u_cfg = work / "aged_sync_unpriv.conf"
u_cfg.write_text(f"safe|Aged Sync Unpriv|{u_dir}|aged unpriv sync order|5||\n", encoding="utf-8")
u_trace = work / "aged_sync_unpriv.strace"
u_trace.unlink(missing_ok=True)
py_u_ok = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* && "${{@: -2:1}}" == "{u_file}" ]]; then
  exec "{strace_bin}" -qq -y -o "{u_trace}" -e trace=fsync,renameat2,unlinkat -e inject=renameat2:error=EXDEV:when=1 "{real_py}" "$@"
fi
exec "{real_py}" "$@"
""")
mv_u_ok = stub("mv", f"""
if [[ "$*" == *"--no-copy"* && "${{@: -2:1}}" == "{u_file}" ]]; then
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=EXDEV:when=1 "{real_mv}" "$@"
fi
exec "{real_mv}" "$@"
""")
try:
    run_cmd("--config", str(u_cfg), "--clean", "--trash", "--force", "--no-sudo")
finally:
    py_u_ok.unlink(missing_ok=True)
    mv_u_ok.unlink(missing_ok=True)

sess_u, = base.iterdir()
u_dest = sess_u / "0_Aged_Sync_Unpriv" / "deep" / "sub" / "old.txt"
assert not u_file.exists() and u_dest.read_text(encoding="utf-8") == "aged-unpriv-bytes\n"
assert no_stage_left(base) and no_stage_left(sess_u) and no_stage_left(u_dest.parent)
u_events = parse_trace(u_trace)
pub_idx = next(i for i, e in enumerate(u_events) if e[0] == "renameat2" and e[2] == 0)
src_unlink_idx = next(i for i, e in enumerate(u_events)
                      if e[0] == "unlinkat" and '"old.txt"' in e[1] and "AT_REMOVEDIR" not in e[1])
pre_fsyncs = [fsync_target(e[1]) for e in u_events[:pub_idx] if e[0] == "fsync" and e[2] == 0]
post_fsyncs = [fsync_target(e[1]) for e in u_events[pub_idx + 1:src_unlink_idx] if e[0] == "fsync" and e[2] == 0]
assert any("/.cleaner-stage." in p and p.endswith("/p") for p in pre_fsyncs), pre_fsyncs
assert any("/.cleaner-stage." in p and not p.endswith("/p") for p in pre_fsyncs), pre_fsyncs
assert any(p.endswith("/0_Aged_Sync_Unpriv") for p in pre_fsyncs), pre_fsyncs
assert any(p.endswith("/0_Aged_Sync_Unpriv/deep") for p in pre_fsyncs), pre_fsyncs
assert any(p.endswith("/0_Aged_Sync_Unpriv/deep/sub") for p in post_fsyncs), post_fsyncs
assert pub_idx < src_unlink_idx, u_events
pre_count = len(pre_fsyncs)
post_when = pre_count + 1

for label, fail_when, expect_published in (
    ("pre_file", 1, False),
    ("pre_ancestor", pre_count, False),
    ("post_dest_dir", post_when, True),
):
    reset_quarantine()
    f_dir, f_file = make_aged_target(f"aged_sync_u_{label}", f"u-{label}-bytes\n")
    f_cfg = work / f"aged_sync_u_{label}.conf"
    f_cfg.write_text(f"safe|Aged Sync U {label}|{f_dir}|aged unpriv fsync err|5||\n", encoding="utf-8")
    py_f = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* && "${{@: -2:1}}" == "{f_file}" ]]; then
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=EXDEV:when=1 -e inject=fsync:error=EIO:when={fail_when} "{real_py}" "$@"
fi
exec "{real_py}" "$@"
""")
    mv_f = stub("mv", f"""
if [[ "$*" == *"--no-copy"* && "${{@: -2:1}}" == "{f_file}" ]]; then
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=EXDEV:when=1 "{real_mv}" "$@"
fi
exec "{real_mv}" "$@"
""")
    try:
        r_f = run_cmd("--config", str(f_cfg), "--clean", "--trash", "--force", "--no-sudo", rc=1)
    finally:
        py_f.unlink(missing_ok=True)
        mv_f.unlink(missing_ok=True)
    assert "manual inspection" in r_f.stderr, (label, r_f.stderr)
    assert f_file.read_text(encoding="utf-8") == f"u-{label}-bytes\n", (label, "source lost!")
    sess_f, = base.iterdir()
    f_dest = sess_f / f"0_Aged_Sync_U_{label}" / "deep" / "sub" / "old.txt"
    if expect_published:
        assert f_dest.read_text(encoding="utf-8") == f"u-{label}-bytes\n", (label, "dest missing after post-publish fsync error")
    else:
        assert not f_dest.exists() and not f_dest.is_symlink(), (label, "dest published despite pre-publish fsync error")
    assert no_stage_left(base) and no_stage_left(sess_f) and no_stage_left(f_dest.parent)
    meta_f = (sess_f / "quarantine.meta").read_text(encoding="utf-8")
    assert meta_f.startswith(f"pending-aged|0_Aged_Sync_U_{label}|") and meta_f.endswith("|manual\n"), meta_f

# 2. Privileged aged EXDEV move (quarantine_privileged_aged_move): verify fsync order and
#    pre-publish / post-publish injected fsync failures.
if os.geteuid() != 0:
    reset_quarantine()
    p_dir, p_file = make_aged_target("aged_sync_priv_ok", "aged-priv-bytes\n")
    p_dir.chmod(0)
    p_cfg = work / "aged_sync_priv_ok.conf"
    p_cfg.write_text(f"safe|Aged Sync Priv|{p_dir}|aged priv sync order|5||\n", encoding="utf-8")
    p_trace = work / "aged_sync_priv.strace"
    p_trace.unlink(missing_ok=True)
    py_p_ok = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* && "${{@: -2:1}}" == "{p_file}" ]]; then
  exec "{strace_bin}" -qq -y -o "{p_trace}" -e trace=fsync,renameat2,unlinkat -e inject=renameat2:error=EXDEV:when=1 "{real_py}" "$@"
fi
exec "{real_py}" "$@"
""")
    try:
        run_cmd("--config", str(p_cfg), "--clean", "--trash", "--force",
                extra_env={"MOCK_SUDO_UNLOCK_PATH": str(p_dir)})
    finally:
        py_p_ok.unlink(missing_ok=True)
        p_dir.chmod(0o700)
    sess_p, = base.iterdir()
    p_dest = sess_p / "0_Aged_Sync_Priv" / "deep" / "sub" / "old.txt"
    assert not p_file.exists() and p_dest.read_text(encoding="utf-8") == "aged-priv-bytes\n"
    p_events = parse_trace(p_trace)
    p_pub_idx = next(i for i, e in enumerate(p_events) if e[0] == "renameat2" and e[2] == 0)
    p_unlink_idx = next(i for i, e in enumerate(p_events)
                        if e[0] == "unlinkat" and '"old.txt"' in e[1] and "AT_REMOVEDIR" not in e[1])
    p_pre = [fsync_target(e[1]) for e in p_events[:p_pub_idx] if e[0] == "fsync" and e[2] == 0]
    p_post = [fsync_target(e[1]) for e in p_events[p_pub_idx + 1:p_unlink_idx] if e[0] == "fsync" and e[2] == 0]
    assert any("/.cleaner-stage." in x and x.endswith("/p") for x in p_pre), p_pre
    assert any(x.endswith("/0_Aged_Sync_Priv/deep") for x in p_pre), p_pre
    assert any(x.endswith("/0_Aged_Sync_Priv/deep/sub") for x in p_post), p_post
    p_post_when = len(p_pre) + 1

    for label, fail_when, expect_published in (
        ("pre_file", 1, False),
        ("post_dest_dir", p_post_when, True),
    ):
        reset_quarantine()
        pf_dir, pf_file = make_aged_target(f"aged_sync_p_{label}", f"p-{label}-bytes\n")
        pf_dir.chmod(0)
        pf_cfg = work / f"aged_sync_p_{label}.conf"
        pf_cfg.write_text(f"safe|Aged Sync P {label}|{pf_dir}|aged priv fsync err|5||\n", encoding="utf-8")
        py_pf = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* && "${{@: -2:1}}" == "{pf_file}" ]]; then
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=EXDEV:when=1 -e inject=fsync:error=EIO:when={fail_when} "{real_py}" "$@"
fi
exec "{real_py}" "$@"
""")
        try:
            r_pf = run_cmd("--config", str(pf_cfg), "--clean", "--trash", "--force",
                           rc=1, extra_env={"MOCK_SUDO_UNLOCK_PATH": str(pf_dir)})
        finally:
            py_pf.unlink(missing_ok=True)
            pf_dir.chmod(0o700)
        assert "manual inspection" in r_pf.stderr, (label, r_pf.stderr)
        assert pf_file.read_text(encoding="utf-8") == f"p-{label}-bytes\n"
        sess_pf, = base.iterdir()
        pf_dest = sess_pf / f"0_Aged_Sync_P_{label}" / "deep" / "sub" / "old.txt"
        if expect_published:
            assert pf_dest.read_text(encoding="utf-8") == f"p-{label}-bytes\n"
        else:
            assert not pf_dest.exists() and not pf_dest.is_symlink()
        assert no_stage_left(base) and no_stage_left(sess_pf) and no_stage_left(pf_dest.parent)
        meta_pf = (sess_pf / "quarantine.meta").read_text(encoding="utf-8")
        assert meta_pf.startswith(f"pending-aged|0_Aged_Sync_P_{label}|") and "|true|" in meta_pf and meta_pf.endswith("|manual\n"), meta_pf

# 3. Direct Python mover: directory tree (0444 file, hard link, 0555 subdir, dangling symlink,
#    FIFO, socket), leaf dangling symlink, signals during fsync, and no fsync on same-fs fast path.
dir_case = work / "sync_dir_case"
dir_case.mkdir(exist_ok=True)
def build_complex_tree(root):
    if root.exists():
        for p in sorted(root.rglob("*"), reverse=True):
            if p.is_dir() and not p.is_symlink():
                p.chmod(0o700)
                p.rmdir()
            else:
                p.unlink()
        root.rmdir()
    (root / "sub").mkdir(parents=True)
    (root / "ro_sub").mkdir(parents=True)
    (root / "sub" / "a.txt").write_text("alpha\n", encoding="utf-8")
    (root / "ro_sub" / "b.txt").write_text("beta\n", encoding="utf-8")
    (root / "ro.txt").write_text("readonly\n", encoding="utf-8")
    os.link(root / "ro.txt", root / "ro_link.txt")
    (root / "dang").symlink_to("/nonexistent-sync-target")
    os.mkfifo(root / "pipe")
    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    prev = os.getcwd()
    try:
        os.chdir(root)
        sock.bind("sock")
    finally:
        os.chdir(prev)
        sock.close()
    (root / "ro.txt").chmod(0o444)
    if os.geteuid() == 0:
        (root / "ro_sub").chmod(0o555)

d_src = dir_case / "src_tree"
d_dst = dir_case / "dst_tree"
build_complex_tree(d_src)
d_trace = work / "sync_dir_case.strace"
p_dir_ok = subprocess.run(
    [strace_bin, "-qq", "-y", "-o", str(d_trace),
     "-e", "trace=fsync,renameat2,unlinkat",
     "-e", "inject=renameat2:error=EXDEV:when=1",
     real_py, "-IBS", "-c", mover_src, "--", str(d_src), str(d_dst)],
    env=env, capture_output=True, text=True, timeout=15, check=False,
)
assert p_dir_ok.returncode == 0, (p_dir_ok.returncode, p_dir_ok.stderr)
assert not d_src.exists() and (d_dst / "sub" / "a.txt").read_text(encoding="utf-8") == "alpha\n"
assert (d_dst / "ro_sub" / "b.txt").read_text(encoding="utf-8") == "beta\n"
assert (d_dst / "ro.txt").stat().st_ino == (d_dst / "ro_link.txt").stat().st_ino
assert os.readlink(d_dst / "dang") == "/nonexistent-sync-target"
assert stat.S_ISFIFO((d_dst / "pipe").lstat().st_mode)
assert stat.S_ISSOCK((d_dst / "sock").lstat().st_mode)
assert no_stage_left(dir_case)
d_events = parse_trace(d_trace)
d_pub_idx = next(i for i, e in enumerate(d_events) if e[0] == "renameat2" and e[2] == 0)
d_first_src_rm = next(i for i, e in enumerate(d_events)
                      if i > d_pub_idx and e[0] == "unlinkat" and ".cleaner-stage." not in e[1])
d_pre = [fsync_target(e[1]) for e in d_events[:d_pub_idx] if e[0] == "fsync" and e[2] == 0]
d_post = [fsync_target(e[1]) for e in d_events[d_pub_idx + 1:d_first_src_rm] if e[0] == "fsync" and e[2] == 0]
assert any(p.endswith("/p/sub/a.txt") for p in d_pre), d_pre
assert any(p.endswith("/p/ro_sub/b.txt") for p in d_pre), d_pre
assert any(p.endswith("/p/ro.txt") or p.endswith("/p/ro_link.txt") for p in d_pre), d_pre
# Hard-linked regular file synced once, not twice.
assert sum(1 for p in d_pre if p.endswith("/p/ro.txt") or p.endswith("/p/ro_link.txt")) == 1, d_pre
assert any(p.endswith("/p/sub") for p in d_pre), d_pre
assert any(p.endswith("/p/ro_sub") for p in d_pre), d_pre
assert any(p.endswith("/p") for p in d_pre), d_pre
assert any("/.cleaner-stage." in p and not p.endswith("/p") and "/p/" not in p for p in d_pre), d_pre
assert any(Path(p).resolve() == dir_case.resolve() for p in d_post), d_post
d_post_when = len(d_pre) + 1

# Pre-publish fsync error on directory payload -> exit 1, stage cleaned up (even with 0555 subdir).
d_src2 = dir_case / "src_tree_pre"
d_dst2 = dir_case / "dst_tree_pre"
build_complex_tree(d_src2)
(d_src2 / "ro_sub").chmod(0o555)
try:
    p_dir_pre = subprocess.run(
        [strace_bin, "-qq", "-o", "/dev/null",
         "-e", "inject=renameat2:error=EXDEV:when=1",
         "-e", "inject=fsync:error=EIO:when=1",
         real_py, "-IBS", "-c", mover_src, "--", str(d_src2), str(d_dst2)],
        env=env, capture_output=True, text=True, timeout=15, check=False,
    )
finally:
    (d_src2 / "ro_sub").chmod(0o700)
assert p_dir_pre.returncode == 1, (p_dir_pre.returncode, p_dir_pre.stderr)
assert not d_dst2.exists() and (d_src2 / "sub" / "a.txt").read_text(encoding="utf-8") == "alpha\n"
assert no_stage_left(dir_case)

# Unreadable (0300) destination parent on EXDEV fails closed before publish (exit 1, source intact).
if os.geteuid() != 0:
    ro_dest_parent = dir_case / "unreadable_dest_parent"
    ro_dest_parent.mkdir(exist_ok=True)
    u300_src = dir_case / "src_300"
    u300_src.write_text("keep-300\n", encoding="utf-8")
    ro_dest_parent.chmod(0o300)
    try:
        p_300 = subprocess.run(
            [strace_bin, "-qq", "-o", "/dev/null",
             "-e", "inject=renameat2:error=EXDEV:when=1",
             real_py, "-IBS", "-c", mover_src, "--", str(u300_src), str(ro_dest_parent / "dst")],
            env=env, capture_output=True, text=True, timeout=15, check=False,
        )
    finally:
        ro_dest_parent.chmod(0o700)
    assert p_300.returncode == 1, (p_300.returncode, p_300.stderr)
    assert u300_src.read_text(encoding="utf-8") == "keep-300\n"
    assert not (ro_dest_parent / "dst").exists()
    assert no_stage_left(ro_dest_parent)

# Post-publish fsync error on directory payload -> exit 3, both copies kept, stage removed.
d_src3 = dir_case / "src_tree_post"
d_dst3 = dir_case / "dst_tree_post"
build_complex_tree(d_src3)
p_dir_post = subprocess.run(
    [strace_bin, "-qq", "-o", "/dev/null",
     "-e", "inject=renameat2:error=EXDEV:when=1",
     "-e", f"inject=fsync:error=EIO:when={d_post_when}",
     real_py, "-IBS", "-c", mover_src, "--", str(d_src3), str(d_dst3)],
    env=env, capture_output=True, text=True, timeout=15, check=False,
)
assert p_dir_post.returncode == 3, (p_dir_post.returncode, p_dir_post.stderr)
assert (d_dst3 / "sub" / "a.txt").read_text(encoding="utf-8") == "alpha\n"
assert (d_src3 / "sub" / "a.txt").read_text(encoding="utf-8") == "alpha\n"
assert no_stage_left(dir_case)

# Leaf dangling symlink on EXDEV: never follows symlink, syncs stage_fd before publish and dest_dir_fd after.
sym_dir = work / "sync_sym_case"
sym_dir.mkdir(exist_ok=True)
sym_src = sym_dir / "src_link"
sym_dst = sym_dir / "dst_link"
sym_src.symlink_to("/nonexistent-aged-symlink-target")
sym_trace = work / "sync_sym_case.strace"
p_sym = subprocess.run(
    [strace_bin, "-qq", "-y", "-o", str(sym_trace),
     "-e", "trace=fsync,renameat2,unlinkat",
     "-e", "inject=renameat2:error=EXDEV:when=1",
     real_py, "-IBS", "-c", mover_src, "--", str(sym_src), str(sym_dst)],
    env=env, capture_output=True, text=True, timeout=15, check=False,
)
assert p_sym.returncode == 0, (p_sym.returncode, p_sym.stderr)
assert not sym_src.is_symlink() and os.readlink(sym_dst) == "/nonexistent-aged-symlink-target"
sym_events = parse_trace(sym_trace)
sym_pub = next(i for i, e in enumerate(sym_events) if e[0] == "renameat2" and e[2] == 0)
sym_rm = next(i for i, e in enumerate(sym_events)
              if e[0] == "unlinkat" and '"src_link"' in e[1] and "AT_REMOVEDIR" not in e[1])
assert any(e[0] == "fsync" and e[2] == 0 and "/.cleaner-stage." in fsync_target(e[1]) for e in sym_events[:sym_pub]), sym_events
assert any(e[0] == "fsync" and e[2] == 0 and Path(fsync_target(e[1])).resolve() == sym_dir.resolve()
           for e in sym_events[sym_pub + 1:sym_rm]), sym_events
# Pre-publish fsync error on symlink -> exit 1, source intact, dest absent.
sym_src2 = sym_dir / "src_link2"
sym_dst2 = sym_dir / "dst_link2"
sym_src2.symlink_to("/nonexistent-aged-symlink-target")
p_sym_err = subprocess.run(
    [strace_bin, "-qq", "-o", "/dev/null",
     "-e", "inject=renameat2:error=EXDEV:when=1",
     "-e", "inject=fsync:error=EIO:when=1",
     real_py, "-IBS", "-c", mover_src, "--", str(sym_src2), str(sym_dst2)],
    env=env, capture_output=True, text=True, timeout=15, check=False,
)
assert p_sym_err.returncode == 1, (p_sym_err.returncode, p_sym_err.stderr)
assert sym_src2.is_symlink() and not sym_dst2.is_symlink() and not sym_dst2.exists()
assert no_stage_left(sym_dir)

# Signals during Python mover fsync: pre-publish -> 130/143 (stage cleaned, source intact);
# post-publish -> 3 (empty stage cleaned, both dest and source intact).
for sig_name, pre_rc in (("SIGINT", 130), ("SIGTERM", 143)):
    fsig_dir = work / f"fsync_sig_{sig_name}"
    fsig_dir.mkdir(exist_ok=True)
    fs_src = fsig_dir / "src_pre"
    fs_dst = fsig_dir / "dst_pre"
    fs_src.write_text("fsig-pre\n", encoding="utf-8")
    p_fs_pre = subprocess.run(
        [strace_bin, "-qq", "-o", "/dev/null",
         "-e", "inject=renameat2:error=EXDEV:when=1",
         "-e", f"inject=fsync:signal={sig_name}:when=1",
         real_py, "-IBS", "-c", mover_src, "--", str(fs_src), str(fs_dst)],
        env=env, capture_output=True, text=True, timeout=15, check=False,
    )
    assert p_fs_pre.returncode == pre_rc, (sig_name, p_fs_pre.returncode, p_fs_pre.stderr)
    assert "Traceback" not in p_fs_pre.stderr and "KeyboardInterrupt" not in p_fs_pre.stderr
    assert fs_src.read_text(encoding="utf-8") == "fsig-pre\n" and not fs_dst.exists()
    assert no_stage_left(fsig_dir)

    fs_src2 = fsig_dir / "src_post"
    fs_dst2 = fsig_dir / "dst_post"
    fs_src2.write_text("fsig-post\n", encoding="utf-8")
    # Without --stage-dir: fsync #1 = stage/p, fsync #2 = stage_fd, fsync #3 = dest_dir_fd (post-publish).
    p_fs_post = subprocess.run(
        [strace_bin, "-qq", "-o", "/dev/null",
         "-e", "inject=renameat2:error=EXDEV:when=1",
         "-e", f"inject=fsync:signal={sig_name}:when=3",
         real_py, "-IBS", "-c", mover_src, "--", str(fs_src2), str(fs_dst2)],
        env=env, capture_output=True, text=True, timeout=15, check=False,
    )
    assert p_fs_post.returncode == 3, (sig_name, p_fs_post.returncode, p_fs_post.stderr)
    assert "Traceback" not in p_fs_post.stderr and "KeyboardInterrupt" not in p_fs_post.stderr
    assert fs_dst2.read_text(encoding="utf-8") == "fsig-post\n"
    assert fs_src2.read_text(encoding="utf-8") == "fsig-post\n"
    assert no_stage_left(fsig_dir)

# Same-filesystem fast path must NOT call fsync, fdatasync, or syncfs.
samefs_dir = work / "sync_samefs_fast"
samefs_dir.mkdir(exist_ok=True)
sf_src = samefs_dir / "src"
sf_dst = samefs_dir / "dst"
sf_src.write_text("samefs-fast\n", encoding="utf-8")
sf_trace = work / "sync_samefs_fast.strace"
fast_cmd = (fb_funcs + "\n" + mover_funcs
            + '\n_MV_LACKS_NO_COPY=""\n_PAYLOAD_MOVE_PY_ONELINE="$MOVER_ONELINE"'
            + '\nrc=0\n_move_payload_noreplace false "$1" "$2" || rc=$?\nexit "$rc"')
fast_env = dict(env, MOVER_ONELINE='exec("# payload-move-noreplace\\n" + ' + repr(mover_src) + ')')
p_sf = subprocess.run(
    [strace_bin, "-qq", "-f", "-o", str(sf_trace),
     "-e", "trace=fsync,fdatasync,syncfs",
     "bash", "-euo", "pipefail", "-c", fast_cmd, "_", str(sf_src), str(sf_dst)],
    env=fast_env, capture_output=True, text=True, timeout=15, check=False,
)
assert p_sf.returncode == 0, (p_sf.returncode, p_sf.stderr)
assert not sf_src.exists() and sf_dst.read_text(encoding="utf-8") == "samefs-fast\n"
assert parse_trace(sf_trace) == [], sf_trace.read_text(encoding="utf-8")

# 4. Shell fallback (no python3): aged EXDEV sync order, pre-publish sync -f error (-> exit 1),
#    post-publish sync error (-> exit 3, source kept), and pre/post-publish signal handling.
hide_py = work / "sync_hide_py.env"
hide_py.write_text(
    'command() {\n'
    '  if [[ "$*" == "-v python3" ]]; then return 1; fi\n'
    '  builtin command "$@"\n'
    '}\n'
    'python3() { return 127; }\n',
    encoding="utf-8",
)

# 4a. Successful aged EXDEV via shell fallback: verify sync -f before publish and sync after publish before unlink.
reset_quarantine()
fb_dir, fb_file = make_aged_target("aged_sync_fb_ok", "fb-ok-bytes\n")
fb_cfg = work / "aged_sync_fb_ok.conf"
fb_cfg.write_text(f"safe|Aged Sync Fb Ok|{fb_dir}|shell fallback sync order|5||\n", encoding="utf-8")
fb_sync_log = work / "aged_sync_fb_ok.log"
fb_sync_log.unlink(missing_ok=True)
mv_fb_ok = stub("mv", f"""
if [[ "${{@: -2:1}}" == "{fb_file}" ]]; then
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=EXDEV:when=1 "{real_mv}" "$@"
fi
exec "{real_mv}" "$@"
""")
sync_fb_ok = stub("sync", f"""
target="${{!#}}"
src_exists=0; [[ -e "{fb_file}" ]] && src_exists=1
dest_exists=0
if [[ "$target" == */0_Aged_Sync_Fb_Ok/deep/sub && -e "$target/old.txt" ]]; then
  dest_exists=1
elif [[ "$target" == */.cleaner-stage.* ]]; then
  for d in "{base}"/*/0_Aged_Sync_Fb_Ok/deep/sub/old.txt; do
    [[ -e "$d" ]] && dest_exists=1
  done
fi
printf '%s|src=%s|dest=%s\\n' "$*" "$src_exists" "$dest_exists" >> "{fb_sync_log}"
exec "{real_sync}" "$@"
""")
try:
    run_cmd("--config", str(fb_cfg), "--clean", "--trash", "--force", "--no-sudo",
            extra_env={"BASH_ENV": str(hide_py)})
finally:
    mv_fb_ok.unlink(missing_ok=True)
    sync_fb_ok.unlink(missing_ok=True)

sess_fb, = base.iterdir()
fb_dest = sess_fb / "0_Aged_Sync_Fb_Ok" / "deep" / "sub" / "old.txt"
assert not fb_file.exists() and fb_dest.read_text(encoding="utf-8") == "fb-ok-bytes\n"
assert no_stage_left(base) and no_stage_left(sess_fb) and no_stage_left(fb_dest.parent)
fb_log_lines = fb_sync_log.read_text(encoding="utf-8").splitlines()
stage_sync_lines = [i for i, l in enumerate(fb_log_lines) if l.startswith("-f -- ") and "/.cleaner-stage." in l]
dest_sync_lines = [i for i, l in enumerate(fb_log_lines) if l.startswith("-- ") and "/0_Aged_Sync_Fb_Ok/deep/sub|" in l]
assert len(stage_sync_lines) == 1 and len(dest_sync_lines) == 1, fb_log_lines
assert stage_sync_lines[0] < dest_sync_lines[0], fb_log_lines
assert fb_log_lines[stage_sync_lines[0]].endswith("|src=1|dest=0"), fb_log_lines
assert fb_log_lines[dest_sync_lines[0]].endswith("|src=1|dest=1"), fb_log_lines

# 4b. Shell fallback pre-publish sync -f failure (exit 1, source intact, dest absent, stage cleaned)
#     and post-publish sync failure (exit 3, source intact, dest present, empty stage cleaned).
for label, match_cond, expect_published in (
    ("pre", '[[ "${1:-}" == -f && "${!#}" == */.cleaner-stage.* ]]', False),
    ("post", '[[ "${1:-}" == -- && "${!#}" == */0_Aged_Sync_Fb_post/deep/sub ]]', True),
):
    reset_quarantine()
    fe_dir, fe_file = make_aged_target(f"aged_sync_fb_{label}", f"fb-{label}-bytes\n")
    fe_cfg = work / f"aged_sync_fb_{label}.conf"
    fe_cfg.write_text(f"safe|Aged Sync Fb {label}|{fe_dir}|shell fallback sync err|5||\n", encoding="utf-8")
    mv_fe = stub("mv", f"""
if [[ "${{@: -2:1}}" == "{fe_file}" ]]; then
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=EXDEV:when=1 "{real_mv}" "$@"
fi
exec "{real_mv}" "$@"
""")
    sync_fe = stub("sync", f"""
if {match_cond}; then
  exit 1
fi
exec "{real_sync}" "$@"
""")
    try:
        r_fe = run_cmd("--config", str(fe_cfg), "--clean", "--trash", "--force", "--no-sudo",
                       rc=1, extra_env={"BASH_ENV": str(hide_py)})
    finally:
        mv_fe.unlink(missing_ok=True)
        sync_fe.unlink(missing_ok=True)
    assert "manual inspection" in r_fe.stderr, (label, r_fe.stderr)
    assert fe_file.read_text(encoding="utf-8") == f"fb-{label}-bytes\n"
    sess_fe, = base.iterdir()
    fe_dest = sess_fe / f"0_Aged_Sync_Fb_{label}" / "deep" / "sub" / "old.txt"
    if expect_published:
        assert fe_dest.read_text(encoding="utf-8") == f"fb-{label}-bytes\n"
    else:
        assert not fe_dest.exists() and not fe_dest.is_symlink()
    assert no_stage_left(base) and no_stage_left(sess_fe) and no_stage_left(fe_dest.parent)
    meta_fe = (sess_fe / "quarantine.meta").read_text(encoding="utf-8")
    assert meta_fe.startswith(f"pending-aged|0_Aged_Sync_Fb_{label}|") and meta_fe.endswith("|manual\n"), meta_fe

# 4c. Direct shell fallback signal during pre-publish sync -f (-> 130/143) and post-publish sync (-> 3).
for sig_num, pre_rc in ((signal.SIGINT, 130), (signal.SIGTERM, 143)):
    fbs_dir = work / f"fb_sync_sig_{int(sig_num)}"
    fbs_dir.mkdir(exist_ok=True)
    for phase in ("pre", "post"):
        s_src = fbs_dir / f"src_{phase}"
        s_dst = fbs_dir / f"dst_{phase}"
        s_src.write_text(f"fb-sig-{phase}\n", encoding="utf-8")
        mv_s = stub("mv", f"""
if [[ "${{@: -2:1}}" == "{s_src}" ]]; then
  exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=EXDEV:when=1 "{real_mv}" "$@"
fi
exec "{real_mv}" "$@"
""")
        if phase == "pre":
            cond = f'[[ "${{1:-}}" == -f && "${{!#}}" == "{fbs_dir}/.cleaner-stage."* ]]'
        else:
            cond = f'[[ "${{1:-}}" == -- && "${{!#}}" == "{fbs_dir}" ]]'
        sync_s = stub("sync", f"""
if {cond}; then
  kill -{int(sig_num)} "$PPID"
  exec sleep 5
fi
exec "{real_sync}" "$@"
""")
        try:
            p_s = subprocess.run(
                ["bash", "-euo", "pipefail", "-c",
                 fb_funcs + '\n_MV_LACKS_NO_COPY=""\n_payload_move_shell_fallback "$1" "$2"',
                 "_", str(s_src), str(s_dst)],
                env=env, capture_output=True, text=True, timeout=15, check=False,
            )
        finally:
            mv_s.unlink(missing_ok=True)
            sync_s.unlink(missing_ok=True)
        want_rc = pre_rc if phase == "pre" else 3
        assert p_s.returncode == want_rc, (sig_num, phase, p_s.returncode, p_s.stderr)
        assert no_stage_left(fbs_dir), list(fbs_dir.iterdir())
        assert s_src.read_text(encoding="utf-8") == f"fb-sig-{phase}\n"
        if phase == "post":
            assert s_dst.read_text(encoding="utf-8") == f"fb-sig-{phase}\n"
        else:
            assert not s_dst.exists()
AGED_SYNC_PY
  echo -e "${RED}FAIL: Aged Quarantine Syncs Before Unlink failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: cross-filesystem aged and payload moves sync staged data and destination directories before source unlink and handle sync errors and signals safely.${NC}"

echo -e "\n${BOLD}Test Case: Killed Cleaner Keeps Lock Until Transfer Exits${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$MOCK_HOME" "$TEST_ENV_DIR" <<'SUPERVISOR_LOCK_PY'; then
import os
import select
import shutil
import signal
import subprocess
import sys
import time
from pathlib import Path

cleaner, home, work = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3])
base = home / ".cache" / "linux-cleaner" / "quarantine"
lock_file = home / ".cache" / "linux-cleaner" / "cleaner.lock"
real_py = sys.executable
real_mv = shutil.which("mv")
real_unlink = shutil.which("unlink")
real_cp = shutil.which("cp")
orig_sudo = (work / "bin" / "sudo").read_text(encoding="utf-8")

env = {
    "HOME": str(home),
    "XDG_STATE_HOME": str(work / "state"),
    "PATH": f"{work}/bin:{os.environ['PATH']}",
    "TMPDIR": os.environ.get("TMPDIR", "/tmp"),
    "NO_COLOR": "1",
    "TEST_ENV_DIR": str(work),
}

def stub(name, script):
    path = work / "bin" / name
    path.write_text("#!/usr/bin/env bash\nset -eu\n" + script, encoding="utf-8")
    path.chmod(0o755)
    return path

def reset_quarantine():
    if base.exists():
        for p in sorted(base.rglob("*"), reverse=True):
            if p.is_dir() and not p.is_symlink():
                try:
                    p.chmod(0o700)
                except OSError:
                    pass
                p.rmdir()
            else:
                p.unlink()
        base.rmdir()

def run_cmd(*args, rc=0, extra_env=None):
    run_env = dict(env)
    if extra_env:
        run_env.update(extra_env)
    p = subprocess.run(
        [cleaner, *args],
        env=run_env,
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        timeout=30,
        check=False,
    )
    assert p.returncode == rc, (args, p.returncode, p.stdout, p.stderr)
    return p

def flock_is_free():
    p = subprocess.run(["flock", "-n", str(lock_file), "true"], stdin=subprocess.DEVNULL, check=False)
    return p.returncode == 0

def wait_for(pred, msg, timeout=10.0):
    deadline = time.monotonic() + timeout
    while not pred():
        assert time.monotonic() < deadline, msg
        time.sleep(0.02)

def kill_pid_if_alive(pid_file):
    if not pid_file.exists():
        return
    for tok in pid_file.read_text(encoding="utf-8").split():
        try:
            os.kill(int(tok), signal.SIGKILL)
        except (ValueError, OSError):
            pass

def run_killed_transfer(label, cleaner_args, *, started, release, bad, pids_file, extra_env=None, check_json_eof=False):
    for p in (started, release, bad, pids_file):
        p.unlink(missing_ok=True)
    run_env = dict(env)
    if extra_env:
        run_env.update(extra_env)
    err_log = work / f"sup_{label}.err"
    json_r = None
    json_w = None
    if check_json_eof:
        json_r, json_w = os.pipe()
    with open(err_log, "wb") as err_fh:
        proc = subprocess.Popen(
            ["bash", "-c", 'export CLEANER_TEST_PID=$$; exec "$@"', "_", cleaner, *cleaner_args],
            env=run_env,
            stdin=subprocess.DEVNULL,
            stdout=json_w if check_json_eof else subprocess.DEVNULL,
            stderr=err_fh,
        )
    if json_w is not None:
        os.close(json_w)
    try:
        wait_for(
            lambda: started.exists() or proc.poll() is not None,
            f"{label}: transfer child never started (stderr={err_log.read_text(encoding='utf-8', errors='replace')})",
        )
        assert started.exists(), f"{label}: cleaner exited early (rc={proc.returncode}, stderr={err_log.read_text(encoding='utf-8', errors='replace')})"
        assert not bad.exists(), f"{label}: fd/supervisor invariant failed: {bad.read_text(encoding='utf-8')}"

        os.kill(proc.pid, signal.SIGKILL)
        rc = proc.wait(timeout=10)
        assert rc == -signal.SIGKILL, (label, rc)

        if json_r is not None:
            ready, _, _ = select.select([json_r], [], [], 2.0)
            assert ready, f"{label}: --json stdout pipe stayed open after SIGKILL while transfer child slept"
            assert os.read(json_r, 64) == b"", f"{label}: unexpected data on --json pipe after SIGKILL"

        # While transfer child is still sleeping, cleaner.lock MUST remain held and block forced purge.
        assert not flock_is_free(), f"{label}: cleaner.lock was released before transfer child exited"
        purge_blocked = run_cmd("--purge-sessions", "all", "--force", rc=1)
        assert "another linux-cleaner run is in progress" in purge_blocked.stderr, (label, purge_blocked.stderr)

        # Let transfer child finish and exit; supervisor must release cleaner.lock right after.
        release.touch()
        wait_for(flock_is_free, f"{label}: cleaner.lock stayed held after transfer child exited")
        assert not bad.exists(), f"{label}: post-kill invariant failed: {bad.read_text(encoding='utf-8')}"
    finally:
        if json_r is not None:
            os.close(json_r)
        if proc.poll() is None:
            try:
                os.kill(proc.pid, signal.SIGKILL)
                proc.wait(timeout=5)
            except OSError:
                pass
        release.touch()
        # Give any still-running stub a brief moment to exit cleanly; otherwise kill it.
        if not flock_is_free():
            time.sleep(0.2)
            if not flock_is_free():
                kill_pid_if_alive(pids_file)

# 1. Unprivileged same-filesystem mv --no-copy path (with --json to also verify fd 8 is closed
#    in both supervisor and transfer child while fd 9 stays held in the supervisor).
reset_quarantine()
s1_src = home / "sup_mv_src"
s1_src.write_text("keep-mv\n", encoding="utf-8")
s1_cfg = work / "sup_mv.conf"
s1_cfg.write_text(f"safe|Sup MV|{s1_src}|same-fs supervisor test|0||\n", encoding="utf-8")
s1_started = work / "s1.started"
s1_release = work / "s1.release"
s1_bad = work / "s1.bad"
s1_pids = work / "s1.pids"
s1_check = f"""
  if [[ -e /proc/$$/fd/9 ]]; then echo "child-has-fd9" >> "{s1_bad}"; fi
  if [[ -e /proc/$$/fd/8 ]]; then echo "child-has-fd8" >> "{s1_bad}"; fi
  if [[ "$PPID" == "${{CLEANER_TEST_PID:-}}" ]]; then echo "no-supervisor-exec-opt" >> "{s1_bad}"; fi
  if [[ ! /proc/$PPID/fd/9 -ef "{lock_file}" ]]; then echo "supervisor-missing-fd9" >> "{s1_bad}"; fi
  if [[ -e /proc/$PPID/fd/8 ]]; then echo "supervisor-has-fd8" >> "{s1_bad}"; fi
  printf '%s %s\\n' "$$" "$PPID" > "{s1_pids}"
  touch "{s1_started}"
  while [[ ! -e "{s1_release}" ]]; do sleep 0.02; done
"""
mv_s1 = stub("mv", f"""
if [[ "$*" == *"--no-copy"* && "${{@: -2:1}}" == "{s1_src}" ]]; then
{s1_check}
  exec "{real_mv}" "$@"
fi
exec "{real_mv}" "$@"
""")
py_s1 = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* && "${{@: -2:1}}" == "{s1_src}" ]]; then
{s1_check}
  exec "{real_py}" "$@"
fi
exec "{real_py}" "$@"
""")
try:
    run_killed_transfer(
        "samefs_mv",
        ["--config", str(s1_cfg), "--trash", "--force", "--json"],
        started=s1_started,
        release=s1_release,
        bad=s1_bad,
        pids_file=s1_pids,
        check_json_eof=True,
    )
finally:
    mv_s1.unlink(missing_ok=True)
    py_s1.unlink(missing_ok=True)
sess_s1, = base.iterdir()
assert not s1_src.exists() and (sess_s1 / "0_Sup_MV").read_text(encoding="utf-8") == "keep-mv\n"
run_cmd("--purge-sessions", "all", "--force")
assert not base.exists() or list(base.iterdir()) == []

# 2. Unprivileged cross-filesystem (EXDEV) Python 3 mover path:
#    simulate copy+publish completed before source unlink; forced purge must be blocked while
#    python3 is still active so staged copy and mapping survive for restore.
reset_quarantine()
s2_src = home / "sup_py_src"
s2_src.write_text("keep-py-xdev\n", encoding="utf-8")
s2_cfg = work / "sup_py.conf"
s2_cfg.write_text(f"safe|Sup Py|{s2_src}|xdev python supervisor test|0||\n", encoding="utf-8")
s2_started = work / "s2.started"
s2_release = work / "s2.release"
s2_bad = work / "s2.bad"
s2_pids = work / "s2.pids"
mv_s2 = stub("mv", f"""
if [[ "$*" == *"--no-copy"* && "${{@: -2:1}}" == "{s2_src}" ]]; then
  printf "mv: cannot move '%s' to '%s': Invalid cross-device link\\n" "${{@: -2:1}}" "${{!#}}" >&2
  exit 1
fi
exec "{real_mv}" "$@"
""")
py_s2 = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* && "${{@: -2:1}}" == "{s2_src}" ]]; then
  src="${{@: -2:1}}"
  dst="${{!#}}"
  if [[ -e /proc/$$/fd/9 ]]; then echo "child-has-fd9" >> "{s2_bad}"; fi
  if [[ -e /proc/$$/fd/8 ]]; then echo "child-has-fd8" >> "{s2_bad}"; fi
  if [[ "$PPID" == "${{CLEANER_TEST_PID:-}}" ]]; then echo "no-supervisor-exec-opt" >> "{s2_bad}"; fi
  if [[ ! /proc/$PPID/fd/9 -ef "{lock_file}" ]]; then echo "supervisor-missing-fd9" >> "{s2_bad}"; fi
  "{real_cp}" -a -- "$src" "$dst"
  printf '%s %s\\n' "$$" "$PPID" > "{s2_pids}"
  touch "{s2_started}"
  while [[ ! -e "{s2_release}" ]]; do sleep 0.02; done
  rm -f -- "$src"
  exit 0
fi
exec "{real_py}" "$@"
""")
try:
    run_killed_transfer(
        "xdev_py",
        ["--config", str(s2_cfg), "--trash", "--force"],
        started=s2_started,
        release=s2_release,
        bad=s2_bad,
        pids_file=s2_pids,
    )
finally:
    mv_s2.unlink(missing_ok=True)
    py_s2.unlink(missing_ok=True)
sess_s2, = base.iterdir()
assert not s2_src.exists() and (sess_s2 / "0_Sup_Py").read_text(encoding="utf-8") == "keep-py-xdev\n"
assert (sess_s2 / "quarantine.meta").read_text(encoding="utf-8").startswith("pending-full|0_Sup_Py|")
run_cmd("--purge-sessions", "all", "--force")
assert not base.exists() or list(base.iterdir()) == []

# 3. Unprivileged shell fallback path (no python3): EXDEV copy + publish complete, sleeping at unlink.
reset_quarantine()
s3_src = home / "sup_fb_src"
s3_src.write_text("keep-fb-xdev\n", encoding="utf-8")
s3_cfg = work / "sup_fb.conf"
s3_cfg.write_text(f"safe|Sup Fb|{s3_src}|shell fallback supervisor test|0||\n", encoding="utf-8")
s3_started = work / "s3.started"
s3_release = work / "s3.release"
s3_bad = work / "s3.bad"
s3_pids = work / "s3.pids"
hide_py_sup = work / "sup_hide_py.env"
hide_py_sup.write_text(
    'command() {\n'
    '  if [[ "$*" == "-v python3" ]]; then return 1; fi\n'
    '  builtin command "$@"\n'
    '}\n'
    'python3() { return 127; }\n',
    encoding="utf-8",
)
mv_s3 = stub("mv", f"""
if [[ "$*" == *"--no-copy"* && "${{@: -2:1}}" == "{s3_src}" ]]; then
  printf "mv: cannot move '%s' to '%s': Invalid cross-device link\\n" "${{@: -2:1}}" "${{!#}}" >&2
  exit 1
fi
exec "{real_mv}" "$@"
""")
unlink_s3 = stub("unlink", f"""
if [[ "${{!#}}" == "{s3_src}" ]]; then
  if [[ -e /proc/$$/fd/9 ]]; then echo "unlink-has-fd9" >> "{s3_bad}"; fi
  if [[ -e /proc/$$/fd/8 ]]; then echo "unlink-has-fd8" >> "{s3_bad}"; fi
  if [[ -e /proc/$PPID/fd/9 ]]; then echo "fallback-shell-has-fd9" >> "{s3_bad}"; fi
  printf '%s %s\\n' "$$" "$PPID" > "{s3_pids}"
  touch "{s3_started}"
  while [[ ! -e "{s3_release}" ]]; do sleep 0.02; done
  exec "{real_unlink}" "$@"
fi
exec "{real_unlink}" "$@"
""")
try:
    run_killed_transfer(
        "xdev_shell_fb",
        ["--config", str(s3_cfg), "--trash", "--force", "--no-sudo"],
        started=s3_started,
        release=s3_release,
        bad=s3_bad,
        pids_file=s3_pids,
        extra_env={"BASH_ENV": str(hide_py_sup)},
    )
finally:
    mv_s3.unlink(missing_ok=True)
    unlink_s3.unlink(missing_ok=True)
sess_s3, = base.iterdir()
assert not s3_src.exists() and (sess_s3 / "0_Sup_Fb").read_text(encoding="utf-8") == "keep-fb-xdev\n"
assert (sess_s3 / "quarantine.meta").read_text(encoding="utf-8").startswith("pending-full|0_Sup_Fb|")
run_cmd("--purge-sessions", "all", "--force")
assert not base.exists() or list(base.iterdir()) == []

# 4. Privileged payload transfers: whole-target python3, whole-target shell fallback, and
#    privileged aged move (quarantine_privileged_aged_move).
if os.geteuid() != 0:
    # Build a PATH without python3 for the privileged shell-fallback subcase.
    no_py_sup = work / "sup_no_py_bin"
    no_py_sup.mkdir(exist_ok=True)
    for tool in ("bash", "sh", "mv", "cp", "rm", "rmdir", "mkdir", "mktemp", "stat",
                 "find", "sync", "unlink", "chmod", "chown", "realpath", "du", "df",
                 "awk", "sed", "grep", "sort", "tr", "id", "cut", "head", "tail",
                 "dirname", "basename", "env", "true", "test", "sleep", "touch"):
        tp = shutil.which(tool)
        if tp:
            dst_link = no_py_sup / tool
            if not dst_link.exists():
                dst_link.symlink_to(tp)

    # 4a & 4b: Privileged whole-target (_move_payload_noreplace true with python3 and shell fallback).
    for priv_mode in ("python3", "shell_fb"):
        reset_quarantine()
        p_parent = work / f"sup_priv_parent_{priv_mode}"
        p_parent.mkdir(exist_ok=True)
        p_src = p_parent / "target_file"
        p_src.write_text(f"keep-priv-{priv_mode}\n", encoding="utf-8")
        p_parent.chmod(0o555)
        p_cfg = work / f"sup_priv_{priv_mode}.conf"
        p_cfg.write_text(f"safe|Sup Priv {priv_mode}|{p_src}|priv whole supervisor test|0||\n", encoding="utf-8")
        p_started = work / f"s4_{priv_mode}.started"
        p_release = work / f"s4_{priv_mode}.release"
        p_bad = work / f"s4_{priv_mode}.bad"
        p_pids = work / f"s4_{priv_mode}.pids"
        match_expr = (
            '[[ "${1:-}" == python3 && "$*" == *"# payload-move-noreplace"* ]]'
            if priv_mode == "python3"
            else '[[ "${1:-}" == bash && "${2:-}" == -c && "${3:-}" == *"_payload_move_shell_fallback"* ]]'
        )
        path_override = f'export PATH="{no_py_sup}"' if priv_mode == "shell_fb" else ""
        stub("sudo", f"""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -n|-v) exit 0 ;;
    *) break ;;
  esac
done
{path_override}
if {match_expr}; then
  if [[ -e /proc/$$/fd/9 ]]; then echo "sudo-has-fd9" >> "{p_bad}"; fi
  if [[ -e /proc/$$/fd/8 ]]; then echo "sudo-has-fd8" >> "{p_bad}"; fi
  if [[ "$PPID" == "${{CLEANER_TEST_PID:-}}" ]]; then echo "no-supervisor-exec-opt" >> "{p_bad}"; fi
  if [[ ! /proc/$PPID/fd/9 -ef "{lock_file}" ]]; then echo "supervisor-missing-fd9" >> "{p_bad}"; fi
  printf '%s %s\\n' "$$" "$PPID" > "{p_pids}"
  touch "{p_started}"
  while [[ ! -e "{p_release}" ]]; do sleep 0.02; done
  chmod 0700 "{p_parent}"
fi
exec "$@"
""")
        try:
            run_killed_transfer(
                f"priv_full_{priv_mode}",
                ["--config", str(p_cfg), "--trash", "--force"],
                started=p_started,
                release=p_release,
                bad=p_bad,
                pids_file=p_pids,
            )
        finally:
            (work / "bin" / "sudo").write_text(orig_sudo, encoding="utf-8")
            (work / "bin" / "sudo").chmod(0o755)
            p_parent.chmod(0o700)
        sess_p, = base.iterdir()
        assert not p_src.exists()
        assert (sess_p / f"0_Sup_Priv_{priv_mode}").read_text(encoding="utf-8") == f"keep-priv-{priv_mode}\n"
        run_cmd("--purge-sessions", "all", "--force")

    # 4c: Privileged aged move (quarantine_privileged_aged_move).
    reset_quarantine()
    pa_dir = home / "sup_priv_aged"
    (pa_dir / "sub").mkdir(parents=True)
    pa_file = pa_dir / "sub" / "old.txt"
    pa_file.write_text("keep-priv-aged\n", encoding="utf-8")
    os.utime(pa_file, (1, 1))
    pa_dir.chmod(0)
    pa_cfg = work / "sup_priv_aged.conf"
    pa_cfg.write_text(f"safe|Sup Priv Aged|{pa_dir}|priv aged supervisor test|5||\n", encoding="utf-8")
    pa_started = work / "s4_aged.started"
    pa_release = work / "s4_aged.release"
    pa_bad = work / "s4_aged.bad"
    pa_pids = work / "s4_aged.pids"
    stub("sudo", f"""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -n|-v) exit 0 ;;
    *) break ;;
  esac
done
if [[ -n "${{MOCK_SUDO_UNLOCK_PATH:-}}" && "${{1:-}}" == "find" ]]; then
  chmod u+rwx "$MOCK_SUDO_UNLOCK_PATH"
fi
if [[ "${{1:-}}" == bash && "${{2:-}}" == -c && "${{3:-}}" == *'dest_file=$4'* ]]; then
  if [[ -e /proc/$$/fd/9 ]]; then echo "sudo-aged-has-fd9" >> "{pa_bad}"; fi
  if [[ -e /proc/$$/fd/8 ]]; then echo "sudo-aged-has-fd8" >> "{pa_bad}"; fi
  if [[ "$PPID" == "${{CLEANER_TEST_PID:-}}" ]]; then echo "no-supervisor-exec-opt" >> "{pa_bad}"; fi
  if [[ ! /proc/$PPID/fd/9 -ef "{lock_file}" ]]; then echo "supervisor-missing-fd9" >> "{pa_bad}"; fi
  printf '%s %s\\n' "$$" "$PPID" > "{pa_pids}"
  touch "{pa_started}"
  while [[ ! -e "{pa_release}" ]]; do sleep 0.02; done
fi
exec "$@"
""")
    try:
        run_killed_transfer(
            "priv_aged",
            ["--config", str(pa_cfg), "--trash", "--force"],
            started=pa_started,
            release=pa_release,
            bad=pa_bad,
            pids_file=pa_pids,
            extra_env={"MOCK_SUDO_UNLOCK_PATH": str(pa_dir)},
        )
    finally:
        (work / "bin" / "sudo").write_text(orig_sudo, encoding="utf-8")
        (work / "bin" / "sudo").chmod(0o755)
        pa_dir.chmod(0o700)
    sess_pa, = base.iterdir()
    assert not pa_file.exists()
    assert (sess_pa / "0_Sup_Priv_Aged" / "sub" / "old.txt").read_text(encoding="utf-8") == "keep-priv-aged\n"
    run_cmd("--purge-sessions", "all", "--force")

# 5. Restore path (_restore_move_noreplace -> _move_payload_noreplace): killing cleaner during
#    restore keeps cleaner.lock held until the restore transfer finishes.
reset_quarantine()
s5_src = home / "sup_restore_src"
s5_src.write_text("keep-restore\n", encoding="utf-8")
s5_cfg = work / "sup_restore.conf"
s5_cfg.write_text(f"safe|Sup Restore|{s5_src}|restore supervisor test|0||\n", encoding="utf-8")
run_cmd("--config", str(s5_cfg), "--trash", "--force")
sess_s5, = base.iterdir()
s5_payload = sess_s5 / "0_Sup_Restore"
assert not s5_src.exists() and s5_payload.read_text(encoding="utf-8") == "keep-restore\n"
s5_started = work / "s5.started"
s5_release = work / "s5.release"
s5_bad = work / "s5.bad"
s5_pids = work / "s5.pids"
s5_check = f"""
  if [[ -e /proc/$$/fd/9 ]]; then echo "restore-child-has-fd9" >> "{s5_bad}"; fi
  if [[ "$PPID" == "${{CLEANER_TEST_PID:-}}" ]]; then echo "restore-no-supervisor" >> "{s5_bad}"; fi
  if [[ ! /proc/$PPID/fd/9 -ef "{lock_file}" ]]; then echo "restore-supervisor-missing-fd9" >> "{s5_bad}"; fi
  printf '%s %s\\n' "$$" "$PPID" > "{s5_pids}"
  touch "{s5_started}"
  while [[ ! -e "{s5_release}" ]]; do sleep 0.02; done
"""
mv_s5 = stub("mv", f"""
if [[ "$*" == *"--no-copy"* && "${{@: -2:1}}" == "{s5_payload}" ]]; then
{s5_check}
  exec "{real_mv}" "$@"
fi
exec "{real_mv}" "$@"
""")
py_s5 = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* && "${{@: -2:1}}" == "{s5_payload}" ]]; then
{s5_check}
  exec "{real_py}" "$@"
fi
exec "{real_py}" "$@"
""")
try:
    run_killed_transfer(
        "restore_mv",
        ["--restore", sess_s5.name],
        started=s5_started,
        release=s5_release,
        bad=s5_bad,
        pids_file=s5_pids,
    )
finally:
    mv_s5.unlink(missing_ok=True)
    py_s5.unlink(missing_ok=True)
assert s5_src.read_text(encoding="utf-8") == "keep-restore\n" and not s5_payload.exists()
SUPERVISOR_LOCK_PY
  echo -e "${RED}FAIL: Killed Cleaner Keeps Lock Until Transfer Exits failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: killing cleaner during a payload transfer keeps cleaner.lock held in the supervisor until the transfer exits.${NC}"

echo -e "\n${BOLD}Test Case: Pending Restore Verifies Claimed Payload Before Publish${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$MOCK_HOME" "$TEST_ENV_DIR" <<'PENDING_CLAIM_PY'; then
import json
import os
import shutil
import signal
import subprocess
import sys
from pathlib import Path

cleaner, home, work = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3])
base = home / ".cache/linux-cleaner/quarantine"
real_mv = shutil.which("mv")
real_py = sys.executable
env = dict(os.environ, HOME=str(home), PATH=f"{work}/bin:{os.environ['PATH']}", NO_COLOR="1")
uid, gid = os.getuid(), os.getgid()
owner = f"false|{uid}|{gid}"

def run_cmd(*args, rc=0, extra_env=None):
    run_env = env | (extra_env or {})
    cmd = ["bash", "-c", 'export CLEANER_TEST_PID=$$; exec "$@"', "_", cleaner, *args]
    p = subprocess.run(cmd, env=run_env, capture_output=True, text=True, timeout=30, check=False)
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

def file_id(path):
    return subprocess.check_output(
        ["stat", "-c", "%d:%i:%.9W", "--", str(path)],
        env=env | {"LC_ALL": "C"}, text=True,
    ).strip()

def aged_leaf_id(root):
    script = (
        'root=$1; shift; cd -- "$root" || exit 1; '
        'LC_ALL=C stat --printf="%d:%i:%.9W:%f:%s:%.9Y:%n\\0" -- "${@/#"$root"/.}"'
    )
    out = subprocess.check_output(
        ["bash", "-c",
         'find -P "$1" -xdev -mindepth 1 ! -type d -exec bash -c "$2" _ "$1" {} + | LC_ALL=C sort -z | sha256sum',
         "_", str(root), script],
        env=env | {"LC_ALL": "C"}, text=True,
    )
    return out.split()[0]

# 1. Unprivileged pending-full swap after the pre-move check:
#    Verify the temporary claim name is recorded in quarantine.meta before moving,
#    swap the staged leaf aside and place a different regular file at its name,
#    and confirm publication stops, both files survive intact, exit is non-zero,
#    and the pending mapping is retained.
reset_quarantine()
s1 = base / "2026-04-06_00-00-01"
s1.mkdir(parents=True)
s1_staged = s1 / "0_Pend"
s1_staged.write_text("original-verified\n", encoding="utf-8")
s1_orig = home / "pending_claim_orig_1"
s1_aside = home / "pending_claim_aside_1"
s1_meta_rec = f"pending-full|0_Pend|{s1_orig}|{owner}|{file_id(s1_staged)}\n"
(s1 / "quarantine.meta").write_text(s1_meta_rec, encoding="utf-8")
s1_recorded_flag = work / "s1_recorded_before_claim"
s1_swapped_flag = work / "s1_swapped"
s1_swap_body = f"""
if [[ ! -e "{s1_swapped_flag}" && "${{@: -2:1}}" == "{s1_staged}" ]]; then
  dst="${{!#}}"
  dst_base="${{dst##*/}}"
  if [[ "$dst" == "{s1}/.pending-claim."* ]] && grep -qF "pending-full|${{dst_base}}|{s1_orig}|{owner}|" "{s1}/quarantine.meta"; then
    touch "{s1_recorded_flag}"
  fi
  touch "{s1_swapped_flag}"
  "{real_mv}" -T -- "{s1_staged}" "{s1_aside}"
  printf 'attacker-replacement\\n' > "{s1_staged}"
fi
"""
mv_s1 = stub("mv", f"""
if [[ "$*" == *"--no-copy"* ]]; then
{s1_swap_body}
fi
exec "{real_mv}" "$@"
""")
py_s1 = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
{s1_swap_body}
fi
exec "{real_py}" "$@"
""")
try:
    p1 = run_cmd("--restore", s1.name, rc=1)
finally:
    mv_s1.unlink(missing_ok=True)
    py_s1.unlink(missing_ok=True)
assert s1_swapped_flag.exists(), "swap hook did not fire"
assert s1_recorded_flag.exists(), "temporary claim name was not recorded in quarantine.meta before claim move"
assert "manual inspection" in p1.stderr, p1.stderr
assert not s1_orig.exists(), "replacement file was published to original path"
assert s1_aside.read_text(encoding="utf-8") == "original-verified\n"
assert s1_staged.read_text(encoding="utf-8") == "attacker-replacement\n"
assert (s1 / "quarantine.meta").read_text(encoding="utf-8") == s1_meta_rec
assert not list(s1.glob(".pending-claim.*")), list(s1.iterdir())
s1_aside.unlink()

# 2. Swap after pre-move check + late EEXIST at staged name during rollback:
#    Rollback must never overwrite the newly arrived file at 0_Pend; all three files
#    stay intact, and the recorded temporary claim row stays in quarantine.meta so
#    inventory sees zero unrecorded entries and flags the session unhealthy.
reset_quarantine()
s2 = base / "2026-04-06_00-00-02"
s2.mkdir(parents=True)
s2_staged = s2 / "0_Pend"
s2_staged.write_text("original-verified-2\n", encoding="utf-8")
s2_orig = home / "pending_claim_orig_2"
s2_aside = home / "pending_claim_aside_2"
s2_meta_rec = f"pending-full|0_Pend|{s2_orig}|{owner}|{file_id(s2_staged)}\n"
(s2 / "quarantine.meta").write_text(s2_meta_rec, encoding="utf-8")
s2_swapped_flag = work / "s2_swapped"
s2_swap_and_reoccupy = f"""
if [[ ! -e "{s2_swapped_flag}" && "${{@: -2:1}}" == "{s2_staged}" ]]; then
  touch "{s2_swapped_flag}"
  "{real_mv}" -T -- "{s2_staged}" "{s2_aside}"
  printf 'attacker-replacement-2\\n' > "{s2_staged}"
  rc=0
  "$REAL_TOOL" "$@" || rc=$?
  printf 'third-arrival\\n' > "{s2_staged}"
  exit "$rc"
fi
"""
mv_s2 = stub("mv", f"""
REAL_TOOL="{real_mv}"
if [[ "$*" == *"--no-copy"* ]]; then
{s2_swap_and_reoccupy}
fi
exec "{real_mv}" "$@"
""")
py_s2 = stub("python3", f"""
REAL_TOOL="{real_py}"
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
{s2_swap_and_reoccupy}
fi
exec "{real_py}" "$@"
""")
try:
    p2 = run_cmd("--restore", s2.name, rc=1)
finally:
    mv_s2.unlink(missing_ok=True)
    py_s2.unlink(missing_ok=True)
assert s2_swapped_flag.exists() and "manual inspection" in p2.stderr, p2.stderr
assert not s2_orig.exists()
assert s2_aside.read_text(encoding="utf-8") == "original-verified-2\n"
assert s2_staged.read_text(encoding="utf-8") == "third-arrival\n"
s2_claims = list(s2.glob(".pending-claim.*"))
assert len(s2_claims) == 1 and s2_claims[0].read_text(encoding="utf-8") == "attacker-replacement-2\n", s2_claims
s2_meta_lines = (s2 / "quarantine.meta").read_text(encoding="utf-8").splitlines()
assert s2_meta_rec.rstrip("\n") in s2_meta_lines, s2_meta_lines
assert any(l.startswith(f"pending-full|{s2_claims[0].name}|{s2_orig}|") and l.endswith("|manual") for l in s2_meta_lines), s2_meta_lines
s2_inv = json.loads(run_cmd("--list-sessions", "--json").stdout)
assert len(s2_inv["sessions"]) == 1
assert s2_inv["sessions"][0]["unrecorded_entry_count"] == 0 and not s2_inv["sessions"][0]["healthy"], s2_inv
s2_aside.unlink()

# 3. SIGKILL after the claim move and before publish leaves the claimed payload
#    recorded in quarantine.meta (zero unrecorded entries, unhealthy, manual inspection).
reset_quarantine()
s3 = base / "2026-04-06_00-00-03"
s3.mkdir(parents=True)
s3_staged = s3 / "0_Pend"
s3_staged.write_text("original-crash-claimed\n", encoding="utf-8")
s3_orig = home / "pending_claim_orig_3"
s3_meta_rec = f"pending-full|0_Pend|{s3_orig}|{owner}|{file_id(s3_staged)}\n"
(s3 / "quarantine.meta").write_text(s3_meta_rec, encoding="utf-8")
s3_kill_body = f"""
if [[ "${{@: -2:1}}" == "{s3_staged}" && "${{!#}}" == "{s3}/.pending-claim."* ]]; then
  "$REAL_TOOL" "$@"
  kill -KILL "$CLEANER_TEST_PID"
  exit 0
fi
"""
mv_s3 = stub("mv", f"""
REAL_TOOL="{real_mv}"
if [[ "$*" == *"--no-copy"* ]]; then
{s3_kill_body}
fi
exec "{real_mv}" "$@"
""")
py_s3 = stub("python3", f"""
REAL_TOOL="{real_py}"
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
{s3_kill_body}
fi
exec "{real_py}" "$@"
""")
try:
    run_cmd("--restore", s3.name, rc=-signal.SIGKILL)
finally:
    mv_s3.unlink(missing_ok=True)
    py_s3.unlink(missing_ok=True)
assert not s3_orig.exists() and not s3_staged.exists()
s3_claims = list(s3.glob(".pending-claim.*"))
assert len(s3_claims) == 1 and s3_claims[0].read_text(encoding="utf-8") == "original-crash-claimed\n", s3_claims
s3_inv = json.loads(run_cmd("--list-sessions", "--json").stdout)
assert s3_inv["sessions"][0]["unrecorded_entry_count"] == 0 and not s3_inv["sessions"][0]["healthy"], s3_inv
p3_retry = run_cmd("--restore", s3.name, rc=1)
assert "manual inspection" in p3_retry.stderr and not s3_orig.exists()
assert s3_claims[0].read_text(encoding="utf-8") == "original-crash-claimed\n"

# 4. pending-aged leaf swap after the pre-move check stops publication to the
#    original directory, keeps both leaf files intact, exits non-zero, and retains mapping.
reset_quarantine()
s4 = base / "2026-04-06_00-00-04"
s4_staged = s4 / "0_Aged"
(s4_staged / "sub").mkdir(parents=True)
s4_leaf = s4_staged / "sub" / "leaf.txt"
s4_leaf.write_text("aged-verified\n", encoding="utf-8")
s4_orig = home / "pending_claim_aged_orig"
s4_aside = home / "pending_claim_aged_aside"
s4_meta_rec = f"pending-aged|0_Aged|{s4_orig}|{owner}|{file_id(s4_staged)}/{aged_leaf_id(s4_staged)}\n"
(s4 / "quarantine.meta").write_text(s4_meta_rec, encoding="utf-8")
s4_swapped = work / "s4_aged_swapped"
s4_swap_body = f"""
if [[ ! -e "{s4_swapped}" && "${{@: -2:1}}" == "{s4_staged}" ]]; then
  touch "{s4_swapped}"
  "{real_mv}" -T -- "{s4_leaf}" "{s4_aside}"
  printf 'aged-replacement\\n' > "{s4_leaf}"
fi
"""
mv_s4 = stub("mv", f"""
if [[ "$*" == *"--no-copy"* ]]; then
{s4_swap_body}
fi
exec "{real_mv}" "$@"
""")
py_s4 = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
{s4_swap_body}
fi
exec "{real_py}" "$@"
""")
try:
    p4 = run_cmd("--restore", s4.name, rc=1)
finally:
    mv_s4.unlink(missing_ok=True)
    py_s4.unlink(missing_ok=True)
assert s4_swapped.exists() and "manual inspection" in p4.stderr, p4.stderr
assert not s4_orig.exists()
assert s4_aside.read_text(encoding="utf-8") == "aged-verified\n"
assert s4_leaf.read_text(encoding="utf-8") == "aged-replacement\n"
assert (s4 / "quarantine.meta").read_text(encoding="utf-8") == s4_meta_rec
assert not list(s4.glob(".pending-claim.*")), list(s4.iterdir())
s4_aside.unlink()

# 5. Privileged (use_sudo=true) pending-full swap after pre-move check, and
#    privileged swap of the claimed leaf right before publish (--expect-src-id).
if os.geteuid() != 0:
    reset_quarantine()
    s5 = base / "2026-04-06_00-00-05"
    s5.mkdir(parents=True)
    s5_staged = s5 / "0_Priv"
    s5_staged.write_text("priv-verified\n", encoding="utf-8")
    s5_orig = home / "pending_claim_priv_orig"
    s5_aside = home / "pending_claim_priv_aside"
    s5_meta_rec = f"pending-full|0_Priv|{s5_orig}|true|{uid}|{gid}|{file_id(s5_staged)}\n"
    (s5 / "quarantine.meta").write_text(s5_meta_rec, encoding="utf-8")
    s5_swapped = work / "s5_priv_swapped"
    py_s5 = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* && ! -e "{s5_swapped}" && "${{@: -2:1}}" == "{s5_staged}" ]]; then
  touch "{s5_swapped}"
  "{real_mv}" -T -- "{s5_staged}" "{s5_aside}"
  printf 'priv-replacement\\n' > "{s5_staged}"
fi
exec "{real_py}" "$@"
""")
    try:
        p5 = run_cmd("--restore", s5.name, rc=1)
    finally:
        py_s5.unlink(missing_ok=True)
    assert s5_swapped.exists() and "manual inspection" in p5.stderr, p5.stderr
    assert not s5_orig.exists()
    assert s5_aside.read_text(encoding="utf-8") == "priv-verified\n"
    assert s5_staged.read_text(encoding="utf-8") == "priv-replacement\n"
    assert (s5 / "quarantine.meta").read_text(encoding="utf-8") == s5_meta_rec
    assert not list(s5.glob(".pending-claim.*")), list(s5.iterdir())
    # Restore original staged file and test swap of the claimed temporary entry right before publish.
    s5_staged.unlink()
    s5_aside.rename(s5_staged)
    s5_pub_swapped = work / "s5_pub_swapped"
    py_s5_pub = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* && ! -e "{s5_pub_swapped}" && "${{@: -2:1}}" == "{s5}/.pending-claim."* && "${{!#}}" == "{s5_orig}" ]]; then
  touch "{s5_pub_swapped}"
  claim_src="${{@: -2:1}}"
  "{real_mv}" -T -- "$claim_src" "{s5_aside}"
  printf 'priv-pub-replacement\\n' > "$claim_src"
fi
exec "{real_py}" "$@"
""")
    try:
        p5b = run_cmd("--restore", s5.name, rc=1)
    finally:
        py_s5_pub.unlink(missing_ok=True)
    assert s5_pub_swapped.exists() and "manual inspection" in p5b.stderr, p5b.stderr
    assert not s5_orig.exists()
    assert s5_aside.read_text(encoding="utf-8") == "priv-verified\n"
    assert s5_staged.read_text(encoding="utf-8") == "priv-pub-replacement\n"
    assert (s5 / "quarantine.meta").read_text(encoding="utf-8") == s5_meta_rec
    s5_aside.unlink()

# 6. No-Python fallback path (HIDE_PYTHON=yes) also claims, verifies, stops publish,
#    keeps both files intact, and retains the pending mapping on swap.
reset_quarantine()
s6 = base / "2026-04-06_00-00-06"
s6.mkdir(parents=True)
s6_staged = s6 / "0_NoPy"
s6_staged.write_text("nopy-verified\n", encoding="utf-8")
s6_orig = home / "pending_claim_nopy_orig"
s6_aside = home / "pending_claim_nopy_aside"
s6_meta_rec = f"pending-full|0_NoPy|{s6_orig}|{owner}|{file_id(s6_staged)}\n"
(s6 / "quarantine.meta").write_text(s6_meta_rec, encoding="utf-8")
hide_py_pc = work / "pending_claim_hide_py.env"
hide_py_pc.write_text(
    'command() {\n'
    '  if [[ "$*" == "-v python3" ]]; then return 1; fi\n'
    '  builtin command "$@"\n'
    '}\n'
    'python3() { return 127; }\n',
    encoding="utf-8",
)
s6_swapped = work / "s6_nopy_swapped"
mv_s6 = stub("mv", f"""
if [[ "$*" == *"--no-copy"* && ! -e "{s6_swapped}" && "${{@: -2:1}}" == "{s6_staged}" ]]; then
  touch "{s6_swapped}"
  "{real_mv}" -T -- "{s6_staged}" "{s6_aside}"
  printf 'nopy-replacement\\n' > "{s6_staged}"
fi
exec "{real_mv}" "$@"
""")
try:
    p6 = run_cmd("--restore", s6.name, rc=1, extra_env={"BASH_ENV": str(hide_py_pc)})
finally:
    mv_s6.unlink(missing_ok=True)
assert s6_swapped.exists() and "manual inspection" in p6.stderr, p6.stderr
assert not s6_orig.exists()
assert s6_aside.read_text(encoding="utf-8") == "nopy-verified\n"
assert s6_staged.read_text(encoding="utf-8") == "nopy-replacement\n"
assert (s6 / "quarantine.meta").read_text(encoding="utf-8") == s6_meta_rec
assert not list(s6.glob(".pending-claim.*")), list(s6.iterdir())
s6_aside.unlink()

# 7. Positive control: unswapped pending-full and pending-aged rows restore cleanly
#    through claim -> verify -> publish and retire the session cleanly.
reset_quarantine()
s7 = base / "2026-04-06_00-00-07"
s7_aged = s7 / "1_AgedOk"
(s7_aged / "dir").mkdir(parents=True)
s7_full = s7 / "0_FullOk"
s7_full.write_text("full-ok\n", encoding="utf-8")
(s7_aged / "dir" / "item.txt").write_text("aged-ok\n", encoding="utf-8")
s7_full_orig = home / "pending_claim_full_ok"
s7_aged_orig = home / "pending_claim_aged_ok"
(s7 / "quarantine.meta").write_text(
    f"pending-full|0_FullOk|{s7_full_orig}|{owner}|{file_id(s7_full)}\n"
    f"pending-aged|1_AgedOk|{s7_aged_orig}|{owner}|{file_id(s7_aged)}/{aged_leaf_id(s7_aged)}\n",
    encoding="utf-8",
)
run_cmd("--restore", s7.name, rc=0)
assert s7_full_orig.read_text(encoding="utf-8") == "full-ok\n"
assert (s7_aged_orig / "dir" / "item.txt").read_text(encoding="utf-8") == "aged-ok\n"
assert not s7.exists() and not base.exists()
PENDING_CLAIM_PY
  echo -e "${RED}FAIL: Pending Restore Verifies Claimed Payload Before Publish failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: pending restore claims and verifies staged payloads under a recorded temporary name before publishing to the original path.${NC}"

echo -e "\n${BOLD}Test Case: Aged Cleanup Verifies Staged Leaves Before Promotion${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$MOCK_HOME" "$TEST_ENV_DIR" <<'AGED_PROMOTE_PY'; then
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
real_realpath = shutil.which("realpath")
real_chown = shutil.which("chown")
real_find = shutil.which("find")
env = dict(os.environ, HOME=str(home), PATH=f"{work}/bin:{os.environ['PATH']}", NO_COLOR="1")

def run_cmd(*args, rc=0, extra_env=None):
    run_env = env | (extra_env or {})
    p = subprocess.run([cleaner, *args], env=run_env, capture_output=True, text=True, timeout=30, check=False)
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

def make_aged_target(dirname, files, links=()):
    root = home / dirname
    if root.exists():
        shutil.rmtree(root)
    root.mkdir(parents=True)
    for rel, content in files.items():
        p = root / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(content, encoding="utf-8")
        os.utime(p, (1, 1))
    for rel, target in links:
        p = root / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.symlink_to(target)
        os.utime(p, (1, 1), follow_symlinks=False)
    return root

# 1. Unprivileged aged cleanup: renaming a staged file a -> b right before promotion
#    prevents promotion to an aged row, fails the cleanup target with the pending-aged
#    manual row retained, and prevents restore from writing b.
reset_quarantine()
orig1 = make_aged_target("aged_promo_rename", {"a": "alpha\n"})
cfg1 = work / "aged_promo_1.conf"
cfg1.write_text(f"safe|Aged Promo Rename|{orig1}|aged rename before promotion|5||\n", encoding="utf-8")
flag1 = work / "aged_promo_1_renamed"
rp1 = stub("realpath", f"""
if [[ "${{1:-}}" == -m && "${{!#}}" == "{orig1}" && ! -e "{orig1}/a" && ! -e "{flag1}" ]]; then
  sess=$("{real_find}" "{base}" -mindepth 1 -maxdepth 1 -type d -print -quit 2>/dev/null || true)
  if [[ -n "$sess" && -f "$sess/0_Aged_Promo_Rename/a" ]]; then
    touch "{flag1}"
    "{real_mv}" -T -- "$sess/0_Aged_Promo_Rename/a" "$sess/0_Aged_Promo_Rename/b"
  fi
fi
exec "{real_realpath}" "$@"
""")
try:
    p1 = run_cmd("--config", str(cfg1), "--clean", "--trash", "--force", "--no-sudo", rc=1)
finally:
    rp1.unlink(missing_ok=True)
assert flag1.exists(), "post-move rename hook did not fire"
assert "no longer match the moved leaves" in p1.stderr and "manual inspection" in p1.stderr, p1.stderr
sess1, = base.iterdir()
meta1 = (sess1 / "quarantine.meta").read_text(encoding="utf-8")
assert meta1.startswith(f"pending-aged|0_Aged_Promo_Rename|{orig1}|false|") and meta1.endswith("|manual\n"), meta1
assert "\naged|" not in f"\n{meta1}", meta1
assert (sess1 / "0_Aged_Promo_Rename/b").read_text(encoding="utf-8") == "alpha\n"
assert not (orig1 / "a").exists() and not (orig1 / "b").exists()
inv1 = json.loads(run_cmd("--list-sessions", "--json").stdout)
assert len(inv1["sessions"]) == 1 and not inv1["sessions"][0]["healthy"]
assert inv1["sessions"][0]["problem_record_count"] == 1 and inv1["sessions"][0]["unrecorded_entry_count"] == 0
r1 = run_cmd("--restore", sess1.name, rc=1)
assert "manual inspection" in r1.stderr, r1.stderr
assert not (orig1 / "b").exists() and not (orig1 / "a").exists()
assert (sess1 / "0_Aged_Promo_Rename/b").read_text(encoding="utf-8") == "alpha\n"
assert (sess1 / "quarantine.meta").read_text(encoding="utf-8") == meta1

# 2. Unprivileged aged cleanup: renaming an already-moved sibling while moving a second
#    leaf (stubbing both mv --no-copy and python3 # payload-move-noreplace) also prevents
#    promotion and blocks restore from writing the renamed leaf.
reset_quarantine()
orig2 = make_aged_target("aged_promo_mid", {"a": "alpha-2\n", "sub/c": "gamma-2\n"})
cfg2 = work / "aged_promo_2.conf"
cfg2.write_text(f"safe|Aged Promo Mid|{orig2}|aged mid-loop rename|5||\n", encoding="utf-8")
flag2 = work / "aged_promo_2_renamed"
mid_body = f"""
rc=0
"$REAL_TOOL" "$@" || rc=$?
if [[ "$rc" -eq 0 && ! -e "{flag2}" ]]; then
  dst="${{!#}}"
  if [[ "$dst" == */0_Aged_Promo_Mid/sub/c && -f "${{dst%/sub/c}}/a" ]]; then
    touch "{flag2}"
    "{real_mv}" -T -- "${{dst%/sub/c}}/a" "${{dst%/sub/c}}/b"
  elif [[ "$dst" == */0_Aged_Promo_Mid/a && -f "${{dst%/a}}/sub/c" ]]; then
    touch "{flag2}"
    "{real_mv}" -T -- "${{dst%/a}}/sub/c" "${{dst%/a}}/sub/b"
  fi
fi
exit "$rc"
"""
mv2 = stub("mv", f"""
REAL_TOOL="{real_mv}"
if [[ "$*" == *"--no-copy"* ]]; then
{mid_body}
fi
exec "{real_mv}" "$@"
""")
py2 = stub("python3", f"""
REAL_TOOL="{real_py}"
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
{mid_body}
fi
exec "{real_py}" "$@"
""")
try:
    p2 = run_cmd("--config", str(cfg2), "--clean", "--trash", "--force", "--no-sudo", rc=1)
finally:
    mv2.unlink(missing_ok=True)
    py2.unlink(missing_ok=True)
assert flag2.exists(), "mid-loop rename hook did not fire"
assert "no longer match the moved leaves" in p2.stderr and "manual inspection" in p2.stderr, p2.stderr
sess2, = base.iterdir()
meta2 = (sess2 / "quarantine.meta").read_text(encoding="utf-8")
assert meta2.startswith(f"pending-aged|0_Aged_Promo_Mid|{orig2}|false|") and meta2.endswith("|manual\n"), meta2
assert "\naged|" not in f"\n{meta2}", meta2
r2 = run_cmd("--restore", sess2.name, rc=1)
assert "manual inspection" in r2.stderr, r2.stderr
assert not (orig2 / "b").exists() and not (orig2 / "sub/b").exists()

# 3. Unprivileged aged cleanup: replacing a staged leaf with a different file at the same
#    relative name (even with identical size and mtime) fails identity verification.
reset_quarantine()
orig3 = make_aged_target("aged_promo_swap", {"a": "original-a\n"})
aside3 = home / "aged_promo_3_aside"
cfg3 = work / "aged_promo_3.conf"
cfg3.write_text(f"safe|Aged Promo Swap|{orig3}|aged leaf swap before promotion|5||\n", encoding="utf-8")
flag3 = work / "aged_promo_3_swapped"
rp3 = stub("realpath", f"""
if [[ "${{1:-}}" == -m && "${{!#}}" == "{orig3}" && ! -e "{orig3}/a" && ! -e "{flag3}" ]]; then
  sess=$("{real_find}" "{base}" -mindepth 1 -maxdepth 1 -type d -print -quit 2>/dev/null || true)
  if [[ -n "$sess" && -f "$sess/0_Aged_Promo_Swap/a" ]]; then
    touch "{flag3}"
    "{real_mv}" -T -- "$sess/0_Aged_Promo_Swap/a" "{aside3}"
    printf 'tampered-a\\n' > "$sess/0_Aged_Promo_Swap/a"
    touch -d '@1' -- "$sess/0_Aged_Promo_Swap/a"
  fi
fi
exec "{real_realpath}" "$@"
""")
try:
    p3 = run_cmd("--config", str(cfg3), "--clean", "--trash", "--force", "--no-sudo", rc=1)
finally:
    rp3.unlink(missing_ok=True)
assert flag3.exists(), "leaf swap hook did not fire"
assert "no longer match the moved leaves" in p3.stderr and "manual inspection" in p3.stderr, p3.stderr
sess3, = base.iterdir()
meta3 = (sess3 / "quarantine.meta").read_text(encoding="utf-8")
assert meta3.startswith(f"pending-aged|0_Aged_Promo_Swap|{orig3}|false|") and meta3.endswith("|manual\n"), meta3
assert aside3.read_text(encoding="utf-8") == "original-a\n"
assert (sess3 / "0_Aged_Promo_Swap/a").read_text(encoding="utf-8") == "tampered-a\n"
r3 = run_cmd("--restore", sess3.name, rc=1)
assert "manual inspection" in r3.stderr and not (orig3 / "a").exists()
aside3.unlink()

# 4. Unprivileged aged cleanup: injecting an extra leaf b alongside a before promotion
#    fails verification and prevents restore from writing b.
reset_quarantine()
orig4 = make_aged_target("aged_promo_extra", {"a": "alpha-4\n"})
cfg4 = work / "aged_promo_4.conf"
cfg4.write_text(f"safe|Aged Promo Extra|{orig4}|aged extra leaf before promotion|5||\n", encoding="utf-8")
flag4 = work / "aged_promo_4_extra"
rp4 = stub("realpath", f"""
if [[ "${{1:-}}" == -m && "${{!#}}" == "{orig4}" && ! -e "{orig4}/a" && ! -e "{flag4}" ]]; then
  sess=$("{real_find}" "{base}" -mindepth 1 -maxdepth 1 -type d -print -quit 2>/dev/null || true)
  if [[ -n "$sess" && -f "$sess/0_Aged_Promo_Extra/a" ]]; then
    touch "{flag4}"
    printf 'injected\\n' > "$sess/0_Aged_Promo_Extra/b"
  fi
fi
exec "{real_realpath}" "$@"
""")
try:
    p4 = run_cmd("--config", str(cfg4), "--clean", "--trash", "--force", "--no-sudo", rc=1)
finally:
    rp4.unlink(missing_ok=True)
assert flag4.exists(), "extra leaf hook did not fire"
assert "no longer match the moved leaves" in p4.stderr and "manual inspection" in p4.stderr, p4.stderr
sess4, = base.iterdir()
meta4 = (sess4 / "quarantine.meta").read_text(encoding="utf-8")
assert meta4.startswith(f"pending-aged|0_Aged_Promo_Extra|{orig4}|false|") and meta4.endswith("|manual\n"), meta4
r4 = run_cmd("--restore", sess4.name, rc=1)
assert "manual inspection" in r4.stderr and not (orig4 / "b").exists() and not (orig4 / "a").exists()

# 5. Privileged (use_sudo=true) aged cleanup:
#    5a) Renaming a -> b before chown refuses chown, retains pending-aged|manual, blocks restore.
#    5b) Renaming a -> b during chown still refuses promotion, retains pending-aged|manual, blocks restore.
#    5c) Positive control with a setuid (04755) file + symlink passes post-chown verification and restores cleanly.
if os.geteuid() != 0:
    # 5a: rename before chown_unshared_tree
    reset_quarantine()
    orig5a = make_aged_target("aged_promo_priv1", {"a": "priv-a\n"})
    orig5a.chmod(0)
    cfg5a = work / "aged_promo_5a.conf"
    cfg5a.write_text(f"safe|Aged Promo Priv1|{orig5a}|privileged aged pre-chown rename|5||\n", encoding="utf-8")
    flag5a = work / "aged_promo_5a_renamed"
    sudo_log5a = work / "aged_promo_5a.sudo"
    sudo_log5a.write_text("", encoding="utf-8")
    hook5a = work / "aged_promo_5a_hook.sh"
    hook5a.write_text(f"""#!/usr/bin/env bash
set -eu
if [[ ! -e "{flag5a}" && -d "{base}" ]]; then
  sess=$("{real_find}" "{base}" -mindepth 1 -maxdepth 1 -type d -print -quit 2>/dev/null || true)
  if [[ -n "$sess" && -f "$sess/0_Aged_Promo_Priv1/a" && ! -e "{orig5a}/a" ]]; then
    touch "{flag5a}"
    "{real_mv}" -T -- "$sess/0_Aged_Promo_Priv1/a" "$sess/0_Aged_Promo_Priv1/b"
  fi
fi
""", encoding="utf-8")
    hook5a.chmod(0o755)
    try:
        p5a = run_cmd(
            "--config", str(cfg5a), "--clean", "--trash", "--force", rc=1,
            extra_env={
                "MOCK_SUDO_UNLOCK_PATH": str(orig5a),
                "MOCK_SUDO_BEFORE": str(hook5a),
                "MOCK_SUDO_LOG": str(sudo_log5a),
            },
        )
    finally:
        orig5a.chmod(0o700)
    assert flag5a.exists(), "privileged pre-chown rename hook did not fire"
    assert "refusing to chown" in p5a.stderr and "manual inspection" in p5a.stderr, p5a.stderr
    assert "chown -h" not in sudo_log5a.read_text(encoding="utf-8"), sudo_log5a.read_text(encoding="utf-8")
    sess5a, = base.iterdir()
    meta5a = (sess5a / "quarantine.meta").read_text(encoding="utf-8")
    assert meta5a.startswith(f"pending-aged|0_Aged_Promo_Priv1|{orig5a}|true|") and meta5a.endswith("|manual\n"), meta5a
    r5a = run_cmd("--restore", sess5a.name, rc=1)
    assert "manual inspection" in r5a.stderr and not (orig5a / "b").exists() and not (orig5a / "a").exists()

    # 5b: rename during chown_unshared_tree
    reset_quarantine()
    orig5b = make_aged_target("aged_promo_priv2", {"a": "priv-b\n"})
    orig5b.chmod(0)
    cfg5b = work / "aged_promo_5b.conf"
    cfg5b.write_text(f"safe|Aged Promo Priv2|{orig5b}|privileged aged post-chown rename|5||\n", encoding="utf-8")
    flag5b = work / "aged_promo_5b_renamed"
    chown5b = stub("chown", f"""
"{real_chown}" "$@"
if [[ ! -e "{flag5b}" && "${{!#}}" == "./a" && "$PWD" == */0_Aged_Promo_Priv2 ]]; then
  touch "{flag5b}"
  "{real_mv}" -T -- "$PWD/a" "$PWD/b"
fi
""")
    try:
        p5b = run_cmd(
            "--config", str(cfg5b), "--clean", "--trash", "--force", rc=1,
            extra_env={"MOCK_SUDO_UNLOCK_PATH": str(orig5b)},
        )
    finally:
        chown5b.unlink(missing_ok=True)
        orig5b.chmod(0o700)
    assert flag5b.exists(), "privileged chown rename hook did not fire"
    assert "no longer match the moved leaves" in p5b.stderr and "manual inspection" in p5b.stderr, p5b.stderr
    sess5b, = base.iterdir()
    meta5b = (sess5b / "quarantine.meta").read_text(encoding="utf-8")
    assert meta5b.startswith(f"pending-aged|0_Aged_Promo_Priv2|{orig5b}|true|") and meta5b.endswith("|manual\n"), meta5b
    r5b = run_cmd("--restore", sess5b.name, rc=1)
    assert "manual inspection" in r5b.stderr and not (orig5b / "b").exists() and not (orig5b / "a").exists()

    # 5c: positive control with setuid (04755) file + regular file + symlink
    reset_quarantine()
    orig5c = make_aged_target(
        "aged_promo_priv_ok",
        {"suid.bin": "suid-bytes\n", "sub/plain.txt": "plain\n"},
        links=[("sub/link", "plain.txt")],
    )
    os.chmod(orig5c / "suid.bin", 0o4755)
    orig5c.chmod(0)
    cfg5c = work / "aged_promo_5c.conf"
    cfg5c.write_text(f"safe|Aged Promo PrivOk|{orig5c}|privileged aged setuid positive control|5||\n", encoding="utf-8")
    try:
        run_cmd(
            "--config", str(cfg5c), "--clean", "--trash", "--force", rc=0,
            extra_env={"MOCK_SUDO_UNLOCK_PATH": str(orig5c)},
        )
    finally:
        orig5c.chmod(0o700)
    sess5c, = base.iterdir()
    meta5c = (sess5c / "quarantine.meta").read_text(encoding="utf-8")
    assert meta5c.startswith(f"aged|0_Aged_Promo_PrivOk|{orig5c}|true|"), meta5c
    run_cmd("--restore", sess5c.name, rc=0)
    assert (orig5c / "suid.bin").read_text(encoding="utf-8") == "suid-bytes\n"
    assert (orig5c / "sub/plain.txt").read_text(encoding="utf-8") == "plain\n"
    assert (orig5c / "sub/link").is_symlink() and os.readlink(orig5c / "sub/link") == "plain.txt"
    assert not sess5c.exists()

# 6. Unprivileged positive control: regular file, nested symlink, filename with a newline,
#    and a sibling refreshed after find (leaving an empty subdir in staging) all promote
#    cleanly to aged and restore cleanly.
reset_quarantine()
orig6 = make_aged_target(
    "aged_promo_ok",
    {"a": "ok-a\n", "nl\nname": "ok-nl\n", "sub2/refreshed": "keep-fresh\n"},
    links=[("sub/link", "rel-target")],
)
cfg6 = work / "aged_promo_6.conf"
cfg6.write_text(f"safe|Aged Promo Ok|{orig6}|aged positive control|5||\n", encoding="utf-8")
flag6 = work / "aged_promo_6_refreshed"
find6 = stub("find", f"""
if [[ "${{1:-}}" == "{orig6}" && "${{!#}}" == -print0 && ! -e "{flag6}" ]]; then
  touch "{flag6}"
  "{real_find}" "$@" > "{work}/aged_promo_6.paths"
  touch -- "{orig6}/sub2/refreshed"
  exec sort -z "{work}/aged_promo_6.paths"
fi
exec "{real_find}" "$@"
""")
try:
    run_cmd("--config", str(cfg6), "--clean", "--trash", "--force", "--no-sudo", rc=0)
finally:
    find6.unlink(missing_ok=True)
assert flag6.exists()
sess6, = base.iterdir()
meta6 = (sess6 / "quarantine.meta").read_text(encoding="utf-8")
assert meta6.startswith(f"aged|0_Aged_Promo_Ok|{orig6}|false|") and "pending-aged|" not in meta6, meta6
assert (orig6 / "sub2/refreshed").read_text(encoding="utf-8") == "keep-fresh\n"
assert not (orig6 / "a").exists() and not (orig6 / "nl\nname").exists() and not (orig6 / "sub/link").is_symlink()
run_cmd("--restore", sess6.name, rc=0)
assert (orig6 / "a").read_text(encoding="utf-8") == "ok-a\n"
assert (orig6 / "nl\nname").read_text(encoding="utf-8") == "ok-nl\n"
assert (orig6 / "sub/link").is_symlink() and os.readlink(orig6 / "sub/link") == "rel-target"
assert (orig6 / "sub2/refreshed").read_text(encoding="utf-8") == "keep-fresh\n"
assert not sess6.exists() and not base.exists()

# 7. Unprivileged aged cleanup (T1): replacing the source leaf with a different file
#    of different size between the pre-move stat and the move fails the target,
#    retains pending-aged|manual without promoting, and blocks restore.
reset_quarantine()
orig7 = make_aged_target("aged_promo_src_replace", {"a": "orig-a\n"})
orig7_st = (orig7 / "a").stat()
aside7 = home / "aged_promo_7_aside"
aside7.unlink(missing_ok=True)
cfg7 = work / "aged_promo_7.conf"
cfg7.write_text(f"safe|Aged Promo SrcReplace|{orig7}|aged source replace before move|5||\n", encoding="utf-8")
flag7 = work / "aged_promo_7_replaced"
replace_body7 = f"""
if [[ $# -ge 2 && ! -e "{flag7}" ]]; then
  src="${{@: -2:1}}"
  if [[ "$src" == "{orig7}/a" && -f "$src" ]]; then
    touch "{flag7}"
    "{real_mv}" -T -- "$src" "{aside7}"
    printf 'replaced-with-a-different-size-file\\n' > "$src"
  fi
fi
"""
mv7 = stub("mv", f"""
if [[ "$*" == *"--no-copy"* ]]; then
{replace_body7}
fi
exec "{real_mv}" "$@"
""")
py7 = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
{replace_body7}
fi
exec "{real_py}" "$@"
""")
try:
    p7 = run_cmd("--config", str(cfg7), "--clean", "--trash", "--force", "--no-sudo", rc=1)
finally:
    mv7.unlink(missing_ok=True)
    py7.unlink(missing_ok=True)
assert flag7.exists(), "unprivileged source-replace hook did not fire"
assert "could not be verified" in p7.stderr and "manual inspection" in p7.stderr, p7.stderr
sess7, = base.iterdir()
meta7 = (sess7 / "quarantine.meta").read_text(encoding="utf-8")
assert meta7.startswith(f"pending-aged|0_Aged_Promo_SrcReplace|{orig7}|false|") and meta7.endswith("|manual\n"), meta7
assert "\naged|" not in f"\n{meta7}", meta7
assert aside7.read_text(encoding="utf-8") == "orig-a\n"
staged7 = sess7 / "0_Aged_Promo_SrcReplace/a"
assert staged7.read_text(encoding="utf-8") == "replaced-with-a-different-size-file\n"
staged7_st = staged7.stat()
assert staged7_st.st_ino != orig7_st.st_ino and staged7_st.st_size != orig7_st.st_size, (orig7_st, staged7_st)
assert not (orig7 / "a").exists()
r7 = run_cmd("--restore", sess7.name, rc=1)
assert "manual inspection" in r7.stderr and not (orig7 / "a").exists(), r7.stderr
assert (sess7 / "quarantine.meta").read_text(encoding="utf-8") == meta7
aside7.unlink()

# 8. Unprivileged aged cleanup (T2): modifying the same source inode in place
#    (appending bytes so size and mtime change while dev:ino stays unchanged)
#    between the pre-move stat and the move fails the target, retains
#    pending-aged|manual without promoting, and blocks restore.
reset_quarantine()
orig8 = make_aged_target("aged_promo_src_inplace", {"a": "orig-a\n"})
orig8_st = (orig8 / "a").stat()
cfg8 = work / "aged_promo_8.conf"
cfg8.write_text(f"safe|Aged Promo SrcInplace|{orig8}|aged source in-place edit before move|5||\n", encoding="utf-8")
flag8 = work / "aged_promo_8_edited"
inplace_body8 = f"""
if [[ $# -ge 2 && ! -e "{flag8}" ]]; then
  src="${{@: -2:1}}"
  if [[ "$src" == "{orig8}/a" && -f "$src" ]]; then
    touch "{flag8}"
    printf 'appended-in-place-bytes\\n' >> "$src"
  fi
fi
"""
mv8 = stub("mv", f"""
if [[ "$*" == *"--no-copy"* ]]; then
{inplace_body8}
fi
exec "{real_mv}" "$@"
""")
py8 = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
{inplace_body8}
fi
exec "{real_py}" "$@"
""")
try:
    p8 = run_cmd("--config", str(cfg8), "--clean", "--trash", "--force", "--no-sudo", rc=1)
finally:
    mv8.unlink(missing_ok=True)
    py8.unlink(missing_ok=True)
assert flag8.exists(), "unprivileged in-place edit hook did not fire"
assert "could not be verified" in p8.stderr and "manual inspection" in p8.stderr, p8.stderr
sess8, = base.iterdir()
meta8 = (sess8 / "quarantine.meta").read_text(encoding="utf-8")
assert meta8.startswith(f"pending-aged|0_Aged_Promo_SrcInplace|{orig8}|false|") and meta8.endswith("|manual\n"), meta8
assert "\naged|" not in f"\n{meta8}", meta8
staged8 = sess8 / "0_Aged_Promo_SrcInplace/a"
assert staged8.read_text(encoding="utf-8") == "orig-a\nappended-in-place-bytes\n"
staged8_st = staged8.stat()
assert staged8_st.st_dev == orig8_st.st_dev and staged8_st.st_ino == orig8_st.st_ino, (orig8_st, staged8_st)
assert staged8_st.st_size != orig8_st.st_size and staged8_st.st_mtime_ns != orig8_st.st_mtime_ns, (orig8_st, staged8_st)
assert not (orig8 / "a").exists()
r8 = run_cmd("--restore", sess8.name, rc=1)
assert "manual inspection" in r8.stderr and not (orig8 / "a").exists(), r8.stderr
assert (sess8 / "quarantine.meta").read_text(encoding="utf-8") == meta8

# 9. Privileged (use_sudo=true) aged cleanup (T3):
#    9a) Replacing the source leaf with a different file of different size between
#        the in-sudo pre-move stat and the python3 move fails the target, skips
#        chown, retains pending-aged|manual without promoting, and blocks restore.
#    9b) Modifying the same source inode in place (append bytes, same dev:ino)
#        between the in-sudo pre-move stat and the python3 move fails the target,
#        skips chown, retains pending-aged|manual without promoting, and blocks restore.
if os.geteuid() != 0:
    # 9a: privileged source replacement
    reset_quarantine()
    orig9a = make_aged_target("aged_promo_priv_src_replace", {"a": "priv-orig-a\n"})
    orig9a_st = (orig9a / "a").stat()
    orig9a.chmod(0)
    aside9a = home / "aged_promo_9a_aside"
    aside9a.unlink(missing_ok=True)
    cfg9a = work / "aged_promo_9a.conf"
    cfg9a.write_text(f"safe|Aged Promo PrivSrcReplace|{orig9a}|privileged aged source replace before move|5||\n", encoding="utf-8")
    flag9a = work / "aged_promo_9a_replaced"
    sudo_log9a = work / "aged_promo_9a.sudo"
    sudo_log9a.write_text("", encoding="utf-8")
    py9a = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* && $# -ge 2 && ! -e "{flag9a}" ]]; then
  src="${{@: -2:1}}"
  if [[ "$src" == "{orig9a}/a" && -f "$src" ]]; then
    touch "{flag9a}"
    "{real_mv}" -T -- "$src" "{aside9a}"
    printf 'priv-replaced-with-different-size\\n' > "$src"
  fi
fi
exec "{real_py}" "$@"
""")
    try:
        p9a = run_cmd(
            "--config", str(cfg9a), "--clean", "--trash", "--force", rc=1,
            extra_env={
                "MOCK_SUDO_UNLOCK_PATH": str(orig9a),
                "MOCK_SUDO_LOG": str(sudo_log9a),
            },
        )
    finally:
        py9a.unlink(missing_ok=True)
        orig9a.chmod(0o700)
    assert flag9a.exists(), "privileged source-replace hook did not fire"
    assert "could not be verified" in p9a.stderr and "manual inspection" in p9a.stderr, p9a.stderr
    assert "chown -h" not in sudo_log9a.read_text(encoding="utf-8"), sudo_log9a.read_text(encoding="utf-8")
    sess9a, = base.iterdir()
    meta9a = (sess9a / "quarantine.meta").read_text(encoding="utf-8")
    assert meta9a.startswith(f"pending-aged|0_Aged_Promo_PrivSrcReplace|{orig9a}|true|") and meta9a.endswith("|manual\n"), meta9a
    assert "\naged|" not in f"\n{meta9a}", meta9a
    assert aside9a.read_text(encoding="utf-8") == "priv-orig-a\n"
    staged9a = sess9a / "0_Aged_Promo_PrivSrcReplace/a"
    assert staged9a.read_text(encoding="utf-8") == "priv-replaced-with-different-size\n"
    staged9a_st = staged9a.stat()
    assert staged9a_st.st_ino != orig9a_st.st_ino and staged9a_st.st_size != orig9a_st.st_size, (orig9a_st, staged9a_st)
    assert not (orig9a / "a").exists()
    r9a = run_cmd("--restore", sess9a.name, rc=1)
    assert "manual inspection" in r9a.stderr and not (orig9a / "a").exists(), r9a.stderr
    assert (sess9a / "quarantine.meta").read_text(encoding="utf-8") == meta9a
    aside9a.unlink()

    # 9b: privileged same-inode in-place modification
    reset_quarantine()
    orig9b = make_aged_target("aged_promo_priv_src_inplace", {"a": "priv-orig-b\n"})
    orig9b_st = (orig9b / "a").stat()
    orig9b.chmod(0)
    cfg9b = work / "aged_promo_9b.conf"
    cfg9b.write_text(f"safe|Aged Promo PrivSrcInplace|{orig9b}|privileged aged source in-place edit before move|5||\n", encoding="utf-8")
    flag9b = work / "aged_promo_9b_edited"
    sudo_log9b = work / "aged_promo_9b.sudo"
    sudo_log9b.write_text("", encoding="utf-8")
    py9b = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* && $# -ge 2 && ! -e "{flag9b}" ]]; then
  src="${{@: -2:1}}"
  if [[ "$src" == "{orig9b}/a" && -f "$src" ]]; then
    touch "{flag9b}"
    printf 'priv-appended-in-place-bytes\\n' >> "$src"
  fi
fi
exec "{real_py}" "$@"
""")
    try:
        p9b = run_cmd(
            "--config", str(cfg9b), "--clean", "--trash", "--force", rc=1,
            extra_env={
                "MOCK_SUDO_UNLOCK_PATH": str(orig9b),
                "MOCK_SUDO_LOG": str(sudo_log9b),
            },
        )
    finally:
        py9b.unlink(missing_ok=True)
        orig9b.chmod(0o700)
    assert flag9b.exists(), "privileged in-place edit hook did not fire"
    assert "could not be verified" in p9b.stderr and "manual inspection" in p9b.stderr, p9b.stderr
    assert "chown -h" not in sudo_log9b.read_text(encoding="utf-8"), sudo_log9b.read_text(encoding="utf-8")
    sess9b, = base.iterdir()
    meta9b = (sess9b / "quarantine.meta").read_text(encoding="utf-8")
    assert meta9b.startswith(f"pending-aged|0_Aged_Promo_PrivSrcInplace|{orig9b}|true|") and meta9b.endswith("|manual\n"), meta9b
    assert "\naged|" not in f"\n{meta9b}", meta9b
    staged9b = sess9b / "0_Aged_Promo_PrivSrcInplace/a"
    assert staged9b.read_text(encoding="utf-8") == "priv-orig-b\npriv-appended-in-place-bytes\n"
    staged9b_st = staged9b.stat()
    assert staged9b_st.st_dev == orig9b_st.st_dev and staged9b_st.st_ino == orig9b_st.st_ino, (orig9b_st, staged9b_st)
    assert staged9b_st.st_size != orig9b_st.st_size and staged9b_st.st_mtime_ns != orig9b_st.st_mtime_ns, (orig9b_st, staged9b_st)
    assert not (orig9b / "a").exists()
    r9b = run_cmd("--restore", sess9b.name, rc=1)
    assert "manual inspection" in r9b.stderr and not (orig9b / "a").exists(), r9b.stderr
    assert (sess9b / "quarantine.meta").read_text(encoding="utf-8") == meta9b
AGED_PROMOTE_PY
  echo -e "${RED}FAIL: Aged Cleanup Verifies Staged Leaves Before Promotion failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: aged cleanup verifies staged leaf names and identities before promoting pending-aged rows.${NC}"

echo -e "\n${BOLD}Test Case: Restore Recovers Pending Aged Leaves File By File${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$MOCK_HOME" "$TEST_ENV_DIR" <<'PENDING_AGED_LEAVES_PY'; then
import fcntl
import json
import os
import shutil
import signal
import subprocess
import sys
from pathlib import Path

cleaner, home, work = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3])
base = home / ".cache/linux-cleaner/quarantine"
lock_path = home / ".cache/linux-cleaner/cleaner.lock"
real_mv = shutil.which("mv")
real_py = sys.executable
real_mktemp = shutil.which("mktemp")
real_find = shutil.which("find")
env = dict(os.environ, HOME=str(home), PATH=f"{work}/bin:{os.environ['PATH']}", NO_COLOR="1")
uid, gid = os.getuid(), os.getgid()

def wait_lock_released():
    if lock_path.exists():
        with lock_path.open("rb") as lfh:
            fcntl.flock(lfh.fileno(), fcntl.LOCK_EX)
            fcntl.flock(lfh.fileno(), fcntl.LOCK_UN)

def run_cmd(*args, rc=0, extra_env=None, timeout=30):
    run_env = dict(env)
    if extra_env:
        run_env.update(extra_env)
    cmd = ["bash", "-c", 'export CLEANER_TEST_PID=$$; exec "$@"', "_", cleaner, *args]
    p = subprocess.run(cmd, env=run_env, capture_output=True, text=True, timeout=timeout, check=False)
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

def make_aged_target(dirname, files, links=(), fresh_files=()):
    root = home / dirname
    if root.exists():
        shutil.rmtree(root)
    root.mkdir(parents=True)
    for rel, content in files.items():
        p = root / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(content, encoding="utf-8")
        os.utime(p, (1, 1))
    for rel, target in links:
        p = root / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.symlink_to(target)
        os.utime(p, (1, 1), follow_symlinks=False)
    for rel, content in fresh_files:
        p = root / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(content, encoding="utf-8")
    return root

def run_interrupted_aged(cfg_path, target_root, kill_after_moves, extra_env=None):
    counter = work / "pa_move_count"
    counter.write_text("0\n", encoding="utf-8")
    body = f"""
if [[ $# -ge 2 ]]; then
  src="${{@: -2:1}}"
  if [[ "$src" == "{target_root}/"* ]]; then
    n=$(cat "{counter}")
    if (( n >= {kill_after_moves} )); then
      kill -KILL "$CLEANER_TEST_PID"
      exit 1
    fi
    rc=0
    "$REAL_TOOL" "$@" || rc=$?
    if [[ "$rc" -eq 0 ]]; then
      printf '%s\\n' "$((n + 1))" > "{counter}"
    fi
    exit "$rc"
  fi
fi
"""
    mv_stub = stub("mv", f"""
REAL_TOOL="{real_mv}"
if [[ "$*" == *"--no-copy"* ]]; then
{body}
fi
exec "{real_mv}" "$@"
""")
    py_stub = stub("python3", f"""
REAL_TOOL="{real_py}"
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
{body}
fi
exec "{real_py}" "$@"
""")
    try:
        run_cmd("--config", str(cfg_path), "--clean", "--trash", "--force",
                rc=-signal.SIGKILL, extra_env=extra_env)
    finally:
        mv_stub.unlink(missing_ok=True)
        py_stub.unlink(missing_ok=True)
        wait_lock_released()
    sess, = base.iterdir()
    return sess

def run_kill_after_all_moves(cfg_path, target_root, total_moves, extra_env=None):
    counter = work / "pa_all_move_count"
    counter.write_text("0\n", encoding="utf-8")
    body = f"""
if [[ $# -ge 2 ]]; then
  src="${{@: -2:1}}"
  if [[ "$src" == "{target_root}/"* ]]; then
    rc=0
    "$REAL_TOOL" "$@" || rc=$?
    if [[ "$rc" -eq 0 ]]; then
      n=$(( $(cat "{counter}") + 1 ))
      printf '%s\\n' "$n" > "{counter}"
      if (( n >= {total_moves} )); then
        kill -KILL "$CLEANER_TEST_PID"
      fi
    fi
    exit "$rc"
  fi
fi
"""
    mv_stub = stub("mv", f"""
REAL_TOOL="{real_mv}"
if [[ "$*" == *"--no-copy"* ]]; then
{body}
fi
exec "{real_mv}" "$@"
""")
    py_stub = stub("python3", f"""
REAL_TOOL="{real_py}"
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
{body}
fi
exec "{real_py}" "$@"
""")
    try:
        run_cmd("--config", str(cfg_path), "--clean", "--trash", "--force",
                rc=-signal.SIGKILL, extra_env=extra_env)
    finally:
        mv_stub.unlink(missing_ok=True)
        py_stub.unlink(missing_ok=True)
        wait_lock_released()
    sess, = base.iterdir()
    return sess

# 1. Interrupted aged quarantine mid-loop (original dir still exists with unmoved
#    and fresh files, nested dir, and dangling symlink): audit is healthy, preview
#    reports would_restore, and --restore returns all verified staged leaves and
#    retires staging, the pending-aged row, and the session.
reset_quarantine()
orig1 = make_aged_target(
    "pa_clean",
    {"a.txt": "alpha\n", "sub/b.txt": "beta\n", "c.txt": "gamma\n"},
    links=[("sub/dangling", "/nonexistent-pa-target")],
    fresh_files=[("fresh.txt", "keep-fresh\n")],
)
cfg1 = work / "pa_1.conf"
cfg1.write_text(f"safe|PA Clean|{orig1}|interrupted aged clean restore|5||\n", encoding="utf-8")
sess1 = run_interrupted_aged(cfg1, orig1, kill_after_moves=2)
meta1 = (sess1 / "quarantine.meta").read_text(encoding="utf-8")
assert meta1.startswith(f"pending-aged|0_PA_Clean|{orig1}|false|") and not meta1.endswith("|manual\n"), meta1
# Ensure original dir still exists and exactly 2 leaves were staged while 2 aged leaves remain in orig1.
staged1 = [p.relative_to(sess1 / "0_PA_Clean") for p in (sess1 / "0_PA_Clean").rglob("*") if not p.is_dir()]
assert len(staged1) == 2, staged1
for rel in staged1:
    assert not (orig1 / rel).exists() and not (orig1 / rel).is_symlink(), rel
assert (orig1 / "fresh.txt").read_text(encoding="utf-8") == "keep-fresh\n"

inv1 = json.loads(run_cmd("--list-sessions", "--json").stdout)
assert inv1["corrupted_count"] == 0 and inv1["sessions"][0]["healthy"] is True, inv1
assert inv1["sessions"][0]["problem_record_count"] == 0 and inv1["sessions"][0]["unrecorded_entry_count"] == 0, inv1
doc1 = json.loads(run_cmd("--config", str(cfg1), "--doctor", "--json").stdout)
assert doc1["quarantine"]["corrupted_count"] == 0, doc1["quarantine"]
assert not any("corrupted session" in w for w in doc1["warnings"]), doc1["warnings"]
prev1 = json.loads(run_cmd("--restore", sess1.name, "--dry-run", "--json").stdout)
assert prev1["healthy"] is True and prev1["problem_record_count"] == 0, prev1
assert prev1["records"][0]["status"] == "would_restore" and prev1["counts"]["would_restore"] == 1, prev1
prev1_txt = run_cmd("--restore", sess1.name, "--dry-run").stdout
assert f"would restore  {orig1}" in prev1_txt, prev1_txt

run_cmd("--restore", sess1.name, rc=0)
assert not sess1.exists() and not base.exists()
assert (orig1 / "a.txt").read_text(encoding="utf-8") == "alpha\n"
assert (orig1 / "sub/b.txt").read_text(encoding="utf-8") == "beta\n"
assert (orig1 / "c.txt").read_text(encoding="utf-8") == "gamma\n"
assert (orig1 / "sub/dangling").is_symlink() and os.readlink(orig1 / "sub/dangling") == "/nonexistent-pa-target"
assert (orig1 / "fresh.txt").read_text(encoding="utf-8") == "keep-fresh\n"

# 2. Existing original leaf path: verified absent leaves still restore while the
#    conflicting leaf and existing file remain untouched (even with --backup-conflicts),
#    the pending-aged row remains with manual-inspection error and exit 1, and
#    retrying after clearing the collision completes restore and retires the session.
reset_quarantine()
orig2 = make_aged_target(
    "pa_exist",
    {"ok1.txt": "ok-one\n", "nested/ok2.txt": "ok-two\n", "clash.txt": "staged-clash\n"},
    fresh_files=[("fresh.txt", "live-fresh\n")],
)
cfg2 = work / "pa_2.conf"
cfg2.write_text(f"safe|PA Exist|{orig2}|existing leaf conflict|5||\n", encoding="utf-8")
sess2 = run_kill_after_all_moves(cfg2, orig2, total_moves=3)
(orig2 / "clash.txt").write_text("new-live-clash\n", encoding="utf-8")

inv2 = json.loads(run_cmd("--list-sessions", "--json").stdout)
assert inv2["corrupted_count"] == 1 and inv2["sessions"][0]["healthy"] is False, inv2
assert inv2["sessions"][0]["problem_record_count"] == 1, inv2
doc2 = json.loads(run_cmd("--config", str(cfg2), "--doctor", "--json").stdout)
assert doc2["quarantine"]["corrupted_count"] == 1, doc2["quarantine"]
assert any("corrupted session" in w for w in doc2["warnings"]), doc2["warnings"]
prev2 = json.loads(run_cmd("--restore", sess2.name, "--dry-run", "--backup-conflicts", "--json").stdout)
assert prev2["healthy"] is False and prev2["records"][0]["status"] == "conflict", prev2
prev2_txt = run_cmd("--restore", sess2.name, "--dry-run")
assert f"conflict  {orig2}" in prev2_txt.stdout and "manual inspection" in prev2_txt.stderr, prev2_txt

r2 = run_cmd("--restore", sess2.name, "--backup-conflicts", rc=1)
assert "manual inspection" in r2.stderr, r2.stderr
assert (orig2 / "ok1.txt").read_text(encoding="utf-8") == "ok-one\n"
assert (orig2 / "nested/ok2.txt").read_text(encoding="utf-8") == "ok-two\n"
assert (orig2 / "fresh.txt").read_text(encoding="utf-8") == "live-fresh\n"
assert (orig2 / "clash.txt").read_text(encoding="utf-8") == "new-live-clash\n"
assert not list(orig2.glob("*.pre-restore-*"))
assert (sess2 / "0_PA_Exist/clash.txt").read_text(encoding="utf-8") == "staged-clash\n"
assert not (sess2 / "0_PA_Exist/ok1.txt").exists() and not (sess2 / "0_PA_Exist/nested/ok2.txt").exists()
assert "pending-aged|0_PA_Exist|" in (sess2 / "quarantine.meta").read_text(encoding="utf-8")

# Resolve conflict and retry -> retires staging, row, and session cleanly.
(orig2 / "clash.txt").unlink()
inv2b = json.loads(run_cmd("--list-sessions", "--json").stdout)
assert inv2b["corrupted_count"] == 0 and inv2b["sessions"][0]["healthy"] is True, inv2b
run_cmd("--restore", sess2.name, rc=0)
assert (orig2 / "clash.txt").read_text(encoding="utf-8") == "staged-clash\n"
assert not sess2.exists() and not base.exists()

# 3. Mismatched-identity leaf and unrecorded extra leaf in staging alongside a
#    verified leaf and a healthy sibling full record: verified leaf and sibling
#    restore, sibling is reconciled out of quarantine.meta, while mismatched and
#    unrecorded leaves stay in staging with the pending-aged row and exit 1.
reset_quarantine()
orig3 = make_aged_target(
    "pa_mismatch",
    {"good.txt": "good-leaf\n", "tampered.txt": "orig-tamper\n"},
    fresh_files=[("fresh.txt", "keep3\n")],
)
cfg3 = work / "pa_3.conf"
cfg3.write_text(f"safe|PA Mismatch|{orig3}|mismatched and extra leaf|5||\n", encoding="utf-8")
sess3 = run_kill_after_all_moves(cfg3, orig3, total_moves=2)
stage3 = sess3 / "0_PA_Mismatch"
# Replace tampered.txt with a new inode having identical byte length and mtime.
(stage3 / "tampered.txt").unlink()
(stage3 / "tampered.txt").write_text("evil-tamper\n", encoding="utf-8")
os.utime(stage3 / "tampered.txt", (1, 1))
# Inject an unrecorded extra leaf in staging.
(stage3 / "unrecorded.txt").write_text("injected\n", encoding="utf-8")
# Add a healthy sibling full record to verify partial metadata reconciliation.
sib3_orig = home / "pa_sibling_full"
(sess3 / "1_Sibling").write_text("sibling-ok\n", encoding="utf-8")
with (sess3 / "quarantine.meta").open("a", encoding="utf-8") as fh:
    fh.write(f"full|1_Sibling|{sib3_orig}|false|{uid}|{gid}\n")

inv3 = json.loads(run_cmd("--list-sessions", "--json").stdout)
assert inv3["corrupted_count"] == 1 and inv3["sessions"][0]["problem_record_count"] == 1, inv3
r3 = run_cmd("--restore", sess3.name, rc=1)
assert "manual inspection" in r3.stderr, r3.stderr
assert (orig3 / "good.txt").read_text(encoding="utf-8") == "good-leaf\n"
assert sib3_orig.read_text(encoding="utf-8") == "sibling-ok\n"
assert not (orig3 / "tampered.txt").exists() and not (orig3 / "unrecorded.txt").exists()
assert (stage3 / "tampered.txt").read_text(encoding="utf-8") == "evil-tamper\n"
assert (stage3 / "unrecorded.txt").read_text(encoding="utf-8") == "injected\n"
meta3_after = (sess3 / "quarantine.meta").read_text(encoding="utf-8")
assert "pending-aged|0_PA_Mismatch|" in meta3_after and "1_Sibling" not in meta3_after, meta3_after

# 4. Mid-restore claim swap on a 3-part pending-aged leaf stops publication of
#    the swapped leaf while still restoring the clean sibling leaf.
reset_quarantine()
orig4 = make_aged_target(
    "pa_swap",
    {"clean.txt": "clean-4\n", "raced.txt": "raced-4\n"},
    fresh_files=[("fresh.txt", "keep4\n")],
)
cfg4 = work / "pa_4.conf"
cfg4.write_text(f"safe|PA Swap|{orig4}|mid-restore leaf swap|5||\n", encoding="utf-8")
sess4 = run_kill_after_all_moves(cfg4, orig4, total_moves=2)
stage4 = sess4 / "0_PA_Swap"
aside4 = home / "pa_swap_aside"
flag4 = work / "pa_swap_fired"
swap4_body = f"""
if [[ ! -e "{flag4}" && "${{@: -2:1}}" == "{stage4}/raced.txt" ]]; then
  touch "{flag4}"
  "{real_mv}" -T -- "{stage4}/raced.txt" "{aside4}"
  printf 'swapped-evil\\n' > "{stage4}/raced.txt"
fi
"""
mv4 = stub("mv", f"""
if [[ "$*" == *"--no-copy"* ]]; then
{swap4_body}
fi
exec "{real_mv}" "$@"
""")
py4 = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
{swap4_body}
fi
exec "{real_py}" "$@"
""")
try:
    r4 = run_cmd("--restore", sess4.name, rc=1)
finally:
    mv4.unlink(missing_ok=True)
    py4.unlink(missing_ok=True)
assert flag4.exists() and "manual inspection" in r4.stderr, r4.stderr
assert (orig4 / "clean.txt").read_text(encoding="utf-8") == "clean-4\n"
assert not (orig4 / "raced.txt").exists()
assert aside4.read_text(encoding="utf-8") == "raced-4\n"
assert (stage4 / "raced.txt").read_text(encoding="utf-8") == "swapped-evil\n"
assert not list(sess4.glob(".pending-claim.*")), list(sess4.iterdir())
assert "pending-aged|0_PA_Swap|" in (sess4 / "quarantine.meta").read_text(encoding="utf-8")
aside4.unlink()

# 5. Blocking symlink intermediate component at orig/sub blocks sub/blocked.txt
#    without following the symlink or backing it up, while clean top-level leaf restores.
reset_quarantine()
orig5 = make_aged_target(
    "pa_symdir",
    {"top.txt": "top-5\n", "sub/blocked.txt": "blocked-5\n"},
    fresh_files=[("fresh.txt", "keep5\n")],
)
cfg5 = work / "pa_5.conf"
cfg5.write_text(f"safe|PA Symdir|{orig5}|symlink intermediate|5||\n", encoding="utf-8")
sess5 = run_kill_after_all_moves(cfg5, orig5, total_moves=2)
ext5 = home / "pa_ext5"
ext5.mkdir()
(orig5 / "sub").rmdir()
(orig5 / "sub").symlink_to(ext5)
r5 = run_cmd("--restore", sess5.name, "--backup-conflicts", rc=1)
assert "manual inspection" in r5.stderr, r5.stderr
assert (orig5 / "top.txt").read_text(encoding="utf-8") == "top-5\n"
assert (orig5 / "sub").is_symlink() and not (ext5 / "blocked.txt").exists()
assert (sess5 / "0_PA_Symdir/sub/blocked.txt").read_text(encoding="utf-8") == "blocked-5\n"
assert not list(orig5.glob("*.pre-restore-*"))

# 6. A pending-aged|...|manual row is never partially restored even when staged
#    leaves match the sidecar manifest and original paths are absent; a corrupted
#    sidecar (digest mismatch), missing sidecar, or symlinked sidecar also refuses
#    all leaves without falling back to whole-directory restore.
reset_quarantine()
orig6 = make_aged_target("pa_manual", {"ok.txt": "ok-6\n"}, fresh_files=[("fresh.txt", "keep6\n")])
cfg6 = work / "pa_6.conf"
cfg6.write_text(f"safe|PA Manual|{orig6}|manual flag guard|5||\n", encoding="utf-8")
sess6 = run_kill_after_all_moves(cfg6, orig6, total_moves=1)
meta6_orig = (sess6 / "quarantine.meta").read_text(encoding="utf-8").rstrip("\n")
sidecar6 = sess6 / ".aged-manifest.0_PA_Manual"
assert sidecar6.is_file() and not sidecar6.is_symlink(), list(sess6.iterdir())
sidecar6_orig = sidecar6.read_bytes()
parts6 = meta6_orig.split("|")
id_parts6 = parts6[6].split("/")
assert len(id_parts6) == 3 and id_parts6[2] == "manifest", id_parts6

(sess6 / "quarantine.meta").write_text(meta6_orig + "|manual\n", encoding="utf-8")
r6 = run_cmd("--restore", sess6.name, rc=1)
assert "manual inspection" in r6.stderr and not (orig6 / "ok.txt").exists()
assert (sess6 / "0_PA_Manual/ok.txt").read_text(encoding="utf-8") == "ok-6\n"

# Corrupt the sidecar manifest bytes while removing |manual -> digest mismatch refuses all leaves.
(sess6 / "quarantine.meta").write_text(meta6_orig + "\n", encoding="utf-8")
sidecar6.write_bytes(b"corrupted" + sidecar6_orig)
inv6 = json.loads(run_cmd("--list-sessions", "--json").stdout)
assert inv6["corrupted_count"] == 1 and inv6["sessions"][0]["healthy"] is False, inv6
assert inv6["sessions"][0]["unrecorded_entry_count"] == 0, inv6
r6b = run_cmd("--restore", sess6.name, rc=1)
assert "manual inspection" in r6b.stderr and not (orig6 / "ok.txt").exists()
assert (sess6 / "0_PA_Manual/ok.txt").read_text(encoding="utf-8") == "ok-6\n"

# A well-formed sidecar with one extra record parses cleanly and still matches
# ok.txt, so only the digest check can refuse it.
rec6 = sidecar6_orig.split(b"\0")[0]
ghost6 = rec6.rsplit(b":", 1)[0] + b":./ghost.txt\0"
sidecar6.write_bytes(sidecar6_orig + ghost6)
r6g = run_cmd("--restore", sess6.name, rc=1)
assert "manual inspection" in r6g.stderr and not (orig6 / "ok.txt").exists(), r6g.stderr
assert (sess6 / "0_PA_Manual/ok.txt").read_text(encoding="utf-8") == "ok-6\n"

# Missing sidecar (even if orig6 itself is absent!) -> manual inspection, never whole-directory restore.
sidecar6.unlink()
inv6c = json.loads(run_cmd("--list-sessions", "--json").stdout)
assert inv6c["corrupted_count"] == 1 and inv6c["sessions"][0]["healthy"] is False, inv6c
orig6_aside = orig6.with_name(orig6.name + ".aside")
orig6.rename(orig6_aside)
r6c = run_cmd("--restore", sess6.name, rc=1)
assert "manual inspection" in r6c.stderr and not orig6.exists(), r6c.stderr
assert (sess6 / "0_PA_Manual/ok.txt").read_text(encoding="utf-8") == "ok-6\n"
orig6_aside.rename(orig6)

# A FIFO in place of the sidecar is refused at once instead of blocking the run.
os.mkfifo(sidecar6)
inv6f = json.loads(run_cmd("--list-sessions", "--json").stdout)
assert inv6f["sessions"][0]["healthy"] is False, inv6f
r6f = run_cmd("--restore", sess6.name, rc=1)
assert "manual inspection" in r6f.stderr and not (orig6 / "ok.txt").exists(), r6f.stderr
sidecar6.unlink()

# Symlinked sidecar pointing to valid bytes -> refused (O_NOFOLLOW) and counted as unrecorded.
sidecar6_real = work / "pa6_sidecar_outside"
sidecar6_real.write_bytes(sidecar6_orig)
sidecar6.symlink_to(sidecar6_real)
inv6d = json.loads(run_cmd("--list-sessions", "--json").stdout)
assert inv6d["corrupted_count"] == 1 and inv6d["sessions"][0]["healthy"] is False, inv6d
assert inv6d["sessions"][0]["unrecorded_entry_count"] == 1, inv6d
r6d = run_cmd("--restore", sess6.name, rc=1)
assert "manual inspection" in r6d.stderr and not (orig6 / "ok.txt").exists()
assert (sess6 / "0_PA_Manual/ok.txt").read_text(encoding="utf-8") == "ok-6\n"
sidecar6_real.unlink()

# 7. Special filename characters (|, :, space, newline) in aged leaf paths survive
#    manifest recording, audit, and per-leaf restore cleanly.
reset_quarantine()
weird_rel = "sub/a|b:c d\ne.txt"
orig7 = make_aged_target(
    "pa_weird",
    {weird_rel: "weird-payload\n"},
    fresh_files=[("fresh.txt", "keep7\n")],
)
cfg7 = work / "pa_7.conf"
cfg7.write_text(f"safe|PA Weird|{orig7}|special chars leaf|5||\n", encoding="utf-8")
sess7 = run_kill_after_all_moves(cfg7, orig7, total_moves=1)
inv7 = json.loads(run_cmd("--list-sessions", "--json").stdout)
assert inv7["corrupted_count"] == 0 and inv7["sessions"][0]["healthy"] is True, inv7
run_cmd("--restore", sess7.name, rc=0)
assert (orig7 / weird_rel).read_text(encoding="utf-8") == "weird-payload\n"
assert not sess7.exists() and not base.exists()

# 8. No-Python fallback (HIDE_PYTHON=yes) records per-leaf manifest and restores
#    verified staged leaves file by file cleanly.
reset_quarantine()
orig8 = make_aged_target(
    "pa_nopy",
    {"one.txt": "nopy-one\n", "two.txt": "nopy-two\n"},
    fresh_files=[("fresh.txt", "keep8\n")],
)
cfg8 = work / "pa_8.conf"
cfg8.write_text(f"safe|PA NoPy|{orig8}|no-python pending aged|5||\n", encoding="utf-8")
hide_py8 = work / "pa_hide_py.env"
hide_py8.write_text(
    'command() {\n'
    '  if [[ "$*" == "-v python3" ]]; then return 1; fi\n'
    '  builtin command "$@"\n'
    '}\n'
    'python3() { return 127; }\n',
    encoding="utf-8",
)
sess8 = run_interrupted_aged(cfg8, orig8, kill_after_moves=1, extra_env={"BASH_ENV": str(hide_py8)})
run_cmd("--restore", sess8.name, rc=0, extra_env={"BASH_ENV": str(hide_py8)})
assert (orig8 / "one.txt").read_text(encoding="utf-8") == "nopy-one\n"
assert (orig8 / "two.txt").read_text(encoding="utf-8") == "nopy-two\n"
assert (orig8 / "fresh.txt").read_text(encoding="utf-8") == "keep8\n"
assert not sess8.exists() and not base.exists()

# 9. Privileged (use_sudo=true) interrupted aged quarantine: --restore --no-sudo
#    refuses without touching files, while privileged --restore recovers staged
#    leaves and retires staging cleanly.
if os.geteuid() != 0:
    reset_quarantine()
    orig9 = make_aged_target(
        "pa_priv",
        {"sub/p1.txt": "priv-1\n", "p2.txt": "priv-2\n"},
        fresh_files=[("fresh.txt", "keep9\n")],
    )
    orig9.chmod(0)
    cfg9 = work / "pa_9.conf"
    cfg9.write_text(f"safe|PA Priv|{orig9}|privileged interrupted aged|5||\n", encoding="utf-8")
    try:
        sess9 = run_interrupted_aged(
            cfg9, orig9, kill_after_moves=1,
            extra_env={"MOCK_SUDO_UNLOCK_PATH": str(orig9)},
        )
        staged9_before = [p.relative_to(sess9 / "0_PA_Priv") for p in (sess9 / "0_PA_Priv").rglob("*") if not p.is_dir()]
        assert len(staged9_before) == 1, staged9_before
        staged9_rel = staged9_before[0]
        # --no-sudo must refuse without restoring anything.
        r9_ns = run_cmd("--restore", sess9.name, "--no-sudo", rc=1)
        assert "manual inspection" in r9_ns.stderr, r9_ns.stderr
        assert sess9.exists()
        assert (sess9 / "0_PA_Priv" / staged9_rel).exists(), staged9_rel
        orig9.chmod(0o700)
        assert not (orig9 / staged9_rel).exists() and not (orig9 / staged9_rel).is_symlink(), staged9_rel
        orig9.chmod(0)
        # Real privileged restore recovers staged leaf and retires session cleanly.
        run_cmd("--restore", sess9.name, rc=0, extra_env={"MOCK_SUDO_UNLOCK_PATH": str(orig9)})
        assert not sess9.exists() and not base.exists()
    finally:
        orig9.chmod(0o700)
    assert (orig9 / "sub/p1.txt").read_text(encoding="utf-8") == "priv-1\n"
    assert (orig9 / "p2.txt").read_text(encoding="utf-8") == "priv-2\n"
    assert (orig9 / "fresh.txt").read_text(encoding="utf-8") == "keep9\n"

# 10. Interrupted aged quarantine killed before the first leaf moves (0 staged
#     leaves, empty staging directory): audit is healthy and --restore retires
#     the empty staging directory, pending-aged row, and session cleanly.
reset_quarantine()
orig10 = make_aged_target("pa_empty_stage", {"a.txt": "stay-a\n", "b.txt": "stay-b\n"})
cfg10 = work / "pa_10.conf"
cfg10.write_text(f"safe|PA Empty Stage|{orig10}|killed before first move|5||\n", encoding="utf-8")
sess10 = run_interrupted_aged(cfg10, orig10, kill_after_moves=0)
assert not any(p for p in (sess10 / "0_PA_Empty_Stage").rglob("*") if not p.is_dir())
inv10 = json.loads(run_cmd("--list-sessions", "--json").stdout)
assert inv10["corrupted_count"] == 0 and inv10["sessions"][0]["healthy"] is True, inv10
run_cmd("--restore", sess10.name, rc=0)
assert not sess10.exists() and not base.exists()
assert (orig10 / "a.txt").read_text(encoding="utf-8") == "stay-a\n"
assert (orig10 / "b.txt").read_text(encoding="utf-8") == "stay-b\n"

# 11. Inconclusive destination lookup on one leaf (chmod 000 intermediate subdir)
#     alongside a clean leaf (and a known conflict leaf): audit flags unhealthy,
#     purge refuses as incomplete (rc 2 takes precedence over rc 1), while
#     --restore still recovers the verified leaf and retains the rest with exit 1.
if os.geteuid() != 0:
    reset_quarantine()
    orig11 = make_aged_target(
        "pa_inconclusive",
        {"open.txt": "open-11\n", "clash.txt": "clash-11\n", "locked/hidden.txt": "hidden-11\n"},
        fresh_files=[("fresh.txt", "keep11\n")],
    )
    cfg11 = work / "pa_11.conf"
    cfg11.write_text(f"safe|PA Inconclusive|{orig11}|inconclusive lookup|5||\n", encoding="utf-8")
    sess11 = run_kill_after_all_moves(cfg11, orig11, total_moves=3)
    (orig11 / "clash.txt").write_text("live-clash-11\n", encoding="utf-8")
    (orig11 / "locked").chmod(0)
    try:
        inv11 = json.loads(run_cmd("--list-sessions", "--json").stdout)
        assert inv11["corrupted_count"] == 1 and inv11["sessions"][0]["healthy"] is False, inv11
        purge11 = run_cmd("--purge-sessions", "all", "--force", rc=1)
        assert "incomplete" in purge11.stderr, purge11.stderr
        assert sess11.exists()
        r11 = run_cmd("--restore", sess11.name, rc=1)
        assert "manual inspection" in r11.stderr, r11.stderr
        assert (orig11 / "open.txt").read_text(encoding="utf-8") == "open-11\n"
        assert (orig11 / "clash.txt").read_text(encoding="utf-8") == "live-clash-11\n"
        assert (sess11 / "0_PA_Inconclusive/locked/hidden.txt").read_text(encoding="utf-8") == "hidden-11\n"
        assert (sess11 / "0_PA_Inconclusive/clash.txt").read_text(encoding="utf-8") == "clash-11\n"
        assert "pending-aged|0_PA_Inconclusive|" in (sess11 / "quarantine.meta").read_text(encoding="utf-8")
    finally:
        (orig11 / "locked").chmod(0o700)

# 12. Special file (FIFO) injected into staging alongside a verified leaf:
#     verified leaf still restores while FIFO and pending-aged row remain with exit 1.
reset_quarantine()
orig12 = make_aged_target("pa_fifo", {"ok.txt": "ok-12\n"}, fresh_files=[("fresh.txt", "keep12\n")])
cfg12 = work / "pa_12.conf"
cfg12.write_text(f"safe|PA Fifo|{orig12}|fifo in staging|5||\n", encoding="utf-8")
sess12 = run_kill_after_all_moves(cfg12, orig12, total_moves=1)
os.mkfifo(sess12 / "0_PA_Fifo/pipe.fifo")
inv12 = json.loads(run_cmd("--list-sessions", "--json").stdout)
assert inv12["corrupted_count"] == 1 and inv12["sessions"][0]["healthy"] is False, inv12
r12 = run_cmd("--restore", sess12.name, rc=1)
assert "manual inspection" in r12.stderr, r12.stderr
assert (orig12 / "ok.txt").read_text(encoding="utf-8") == "ok-12\n"
assert not (orig12 / "pipe.fifo").exists()
assert (sess12 / "0_PA_Fifo/pipe.fifo").is_fifo()
assert "pending-aged|0_PA_Fifo|" in (sess12 / "quarantine.meta").read_text(encoding="utf-8")

# 13. SIGKILL after a leaf was moved into the single .pending-claim.<hex> dir
#     but before publish: the next --restore must never lose the leaf's relative
#     path (keeps claim dir + claim row + original row + sidecar with manual
#     inspection and exit 1), and --doctor / --list-sessions stay consistent.
reset_quarantine()
orig13 = make_aged_target(
    "pa_kill_claim",
    {"sub/important.txt": "precious-13\n", "other.txt": "other-13\n"},
    fresh_files=[("fresh.txt", "keep13\n")],
)
cfg13 = work / "pa_13.conf"
cfg13.write_text(f"safe|PA KillClaim|{orig13}|kill between claim and publish|5||\n", encoding="utf-8")
sess13 = run_kill_after_all_moves(cfg13, orig13, total_moves=2)
kill13_body = f"""
if [[ $# -ge 2 ]]; then
  src="${{@: -2:1}}"
  dst="${{@: -1}}"
  if [[ "$src" == "{sess13}/.pending-claim."*"/sub/important.txt" && "$dst" == "{orig13}/sub/important.txt" ]]; then
    kill -KILL "$CLEANER_TEST_PID"
    exit 1
  fi
fi
"""
mv13 = stub("mv", f"""
if [[ "$*" == *"--no-copy"* ]]; then
{kill13_body}
fi
exec "{real_mv}" "$@"
""")
py13 = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
{kill13_body}
fi
exec "{real_py}" "$@"
""")
try:
    run_cmd("--restore", sess13.name, rc=-signal.SIGKILL)
finally:
    mv13.unlink(missing_ok=True)
    py13.unlink(missing_ok=True)
    wait_lock_released()

claims13 = list(sess13.glob(".pending-claim.*"))
assert len(claims13) == 1 and claims13[0].is_dir(), list(sess13.iterdir())
claim13_dir = claims13[0]
assert (claim13_dir / "sub/important.txt").read_text(encoding="utf-8") == "precious-13\n"
assert not (orig13 / "sub/important.txt").exists()
assert (sess13 / ".aged-manifest.0_PA_KillClaim").is_file()
meta13_killed = (sess13 / "quarantine.meta").read_text(encoding="utf-8")
assert "pending-aged|0_PA_KillClaim|" in meta13_killed, meta13_killed
assert f"pending-aged|{claim13_dir.name}|{orig13}|false|{uid}|{gid}|" in meta13_killed, meta13_killed
assert "/manifest:0_PA_KillClaim|manual" in meta13_killed, meta13_killed

inv13_a = json.loads(run_cmd("--list-sessions", "--json").stdout)
assert inv13_a["corrupted_count"] == 1 and inv13_a["sessions"][0]["healthy"] is False, inv13_a
assert inv13_a["sessions"][0]["unrecorded_entry_count"] == 0, inv13_a
assert inv13_a["sessions"][0]["problem_record_count"] == 2, inv13_a
doc13_a = json.loads(run_cmd("--config", str(cfg13), "--doctor", "--json").stdout)
assert doc13_a["quarantine"]["corrupted_count"] == 1, doc13_a["quarantine"]

r13_next = run_cmd("--restore", sess13.name, rc=1)
assert "manual inspection" in r13_next.stderr, r13_next.stderr
# Claimed leaf keeps its exact relative path, claim row, original row, and sidecar.
assert (claim13_dir / "sub/important.txt").read_text(encoding="utf-8") == "precious-13\n"
assert (sess13 / ".aged-manifest.0_PA_KillClaim").is_file()
meta13_after = (sess13 / "quarantine.meta").read_text(encoding="utf-8")
assert "pending-aged|0_PA_KillClaim|" in meta13_after, meta13_after
assert f"pending-aged|{claim13_dir.name}|" in meta13_after and "|manual" in meta13_after, meta13_after
inv13_b = json.loads(run_cmd("--list-sessions", "--json").stdout)
assert inv13_b["corrupted_count"] == 1 and inv13_b["sessions"][0]["healthy"] is False, inv13_b
assert inv13_b["sessions"][0]["unrecorded_entry_count"] == 0, inv13_b
doc13_b = json.loads(run_cmd("--config", str(cfg13), "--doctor", "--json").stdout)
assert doc13_b["quarantine"]["corrupted_count"] == 1, doc13_b["quarantine"]

# 14. 2000-leaf aged target: quarantine.meta row stays bounded (sidecar manifest,
#     no inline payload), and a full leaf-by-leaf restore performs a constant
#     number of quarantine.meta rewrites independent of leaf count.
reset_quarantine()
orig14 = make_aged_target(
    "pa_scale",
    {f"f{i:04d}.txt": f"v{i}\n" for i in range(2000)},
    fresh_files=[("fresh.txt", "keep14\n")],
)
cfg14 = work / "pa_14.conf"
cfg14.write_text(f"safe|PA Scale|{orig14}|2000-leaf scale test|5||\n", encoding="utf-8")
# Kill right after all 2000 moves complete, when _verify_aged_staged_leaves runs sha256sum.
sha14_stub = stub("sha256sum", f"""
kill -KILL "$CLEANER_TEST_PID"
exit 1
""")
try:
    run_cmd("--config", str(cfg14), "--clean", "--trash", "--force",
            rc=-signal.SIGKILL, timeout=120)
finally:
    sha14_stub.unlink(missing_ok=True)
    wait_lock_released()

sess14, = base.iterdir()
meta14_lines = (sess14 / "quarantine.meta").read_text(encoding="utf-8").splitlines()
assert len(meta14_lines) == 1, meta14_lines
assert len(meta14_lines[0]) < 512, (len(meta14_lines[0]), meta14_lines[0][:200])
assert meta14_lines[0].endswith("/manifest"), meta14_lines[0]
assert (sess14 / ".aged-manifest.0_PA_Scale").is_file()
staged14_cnt = sum(1 for _ in (sess14 / "0_PA_Scale").iterdir())
assert staged14_cnt == 2000, staged14_cnt

inv14 = json.loads(run_cmd("--list-sessions", "--json", timeout=60).stdout)
assert inv14["corrupted_count"] == 0 and inv14["sessions"][0]["healthy"] is True, inv14
assert inv14["sessions"][0]["unrecorded_entry_count"] == 0, inv14

mktemp14_log = work / "pa_14_mktemp.log"
mktemp14_log.write_text("", encoding="utf-8")
mktemp14_stub = stub("mktemp", f"""
out=$("{real_mktemp}" "$@")
if [[ "$out" == *".restore-meta."* ]]; then
  printf '%s\\n' "$out" >> "{mktemp14_log}"
fi
printf '%s\\n' "$out"
""")
try:
    run_cmd("--restore", sess14.name, rc=0, timeout=120)
finally:
    mktemp14_stub.unlink(missing_ok=True)

rewrites14 = [ln for ln in mktemp14_log.read_text(encoding="utf-8").splitlines() if ln.strip()]
# Constant: 1 write to add the single claim row + 1 write to retire both rows together.
assert len(rewrites14) == 2, rewrites14
assert not sess14.exists() and not base.exists()
assert (orig14 / "f0000.txt").read_text(encoding="utf-8") == "v0\n"
assert (orig14 / "f1999.txt").read_text(encoding="utf-8") == "v1999\n"
assert (orig14 / "fresh.txt").read_text(encoding="utf-8") == "keep14\n"
assert sum(1 for _ in orig14.iterdir()) == 2001

# 15. Privileged prune symlink race (single sudo step) and missing ancestors
#     above clean_orig recorded for deepest-first privileged chown (findings 2a, 3b).
if os.geteuid() != 0:
    reset_quarantine()
    orig15 = make_aged_target(
        "pa_priv_prune",
        {"a/b/leaf.txt": "priv-prune-15\n"},
        fresh_files=[("fresh.txt", "keep15\n")],
    )
    orig15.chmod(0)
    cfg15 = work / "pa_15.conf"
    cfg15.write_text(f"safe|PA PrivPrune|{orig15}|privileged prune symlink guard|5||\n", encoding="utf-8")
    try:
        sess15 = run_kill_after_all_moves(
            cfg15, orig15, total_moves=1,
            extra_env={"MOCK_SUDO_UNLOCK_PATH": str(orig15)},
        )
        orig15.chmod(0o700)
        (orig15 / "a/b").rmdir()
        (orig15 / "a").rmdir()
        outside15 = home / "pa_outside15"
        (outside15 / "b").mkdir(parents=True)
        flag15 = work / "pa_15_swapped"
        sudo15_log = work / "pa_15_sudo.log"
        sudo15_log.write_text("", encoding="utf-8")
        # Intercept privileged publish of a/b/leaf.txt: swap orig15/a -> symlink to outside15, fail publish.
        py15 = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
  src="${{@: -2:1}}"
  dst="${{@: -1}}"
  if [[ ! -e "{flag15}" && "$src" == "{sess15}/.pending-claim."*"/a/b/leaf.txt" && "$dst" == "{orig15}/a/b/leaf.txt" ]]; then
    touch "{flag15}"
    "{real_mv}" -T -- "{orig15}/a" "{orig15}/a.real"
    ln -s "{outside15}" "{orig15}/a"
    exit 1
  fi
fi
exec "{real_py}" "$@"
""")
        try:
            r15 = run_cmd("--restore", sess15.name, rc=1, extra_env={"MOCK_SUDO_LOG": str(sudo15_log)})
        finally:
            py15.unlink(missing_ok=True)
        assert flag15.exists() and "manual inspection" in r15.stderr, r15.stderr
        assert (outside15 / "b").is_dir(), "privileged prune followed symlink and removed outside dir!"
        assert (orig15 / "a").is_symlink() and (orig15 / "a.real/b").is_dir()
        assert (sess15 / "0_PA_PrivPrune/a/b/leaf.txt").read_text(encoding="utf-8") == "priv-prune-15\n"
        prune_sudo_lines = [ln for ln in sudo15_log.read_text(encoding="utf-8").splitlines() if "rmdir --" in ln]
        assert len(prune_sudo_lines) == 1, prune_sudo_lines
    finally:
        orig15.chmod(0o700)

    # 15b. Missing ancestors above clean_orig are recorded and chowned deepest-first.
    reset_quarantine()
    anc_parent15 = home / "pa_anc_root"
    if anc_parent15.exists():
        shutil.rmtree(anc_parent15)
    orig15b = make_aged_target(
        "pa_anc_root/m1/m2",
        {"sub/item.txt": "anc-15b\n"},
    )
    orig15b.chmod(0)
    cfg15b = work / "pa_15b.conf"
    cfg15b.write_text(f"safe|PA Anc|{orig15b}|missing ancestors above orig|5||\n", encoding="utf-8")
    try:
        sess15b = run_kill_after_all_moves(
            cfg15b, orig15b, total_moves=1,
            extra_env={"MOCK_SUDO_UNLOCK_PATH": str(orig15b)},
        )
        orig15b.chmod(0o700)
        shutil.rmtree(anc_parent15 / "m1")
        sudo15b_log = work / "pa_15b_sudo.log"
        sudo15b_log.write_text("", encoding="utf-8")
        run_cmd("--restore", sess15b.name, rc=0, extra_env={"MOCK_SUDO_LOG": str(sudo15b_log)})
        assert not sess15b.exists() and not base.exists()
        assert (orig15b / "sub/item.txt").read_text(encoding="utf-8") == "anc-15b\n"
        chown_lines = [ln for ln in sudo15b_log.read_text(encoding="utf-8").splitlines() if "chown -h" in ln and "for d in" in ln]
        assert len(chown_lines) == 1, chown_lines
        cl = chown_lines[0]
        p_sub = str(orig15b / "sub")
        p_m2 = str(orig15b)
        p_m1 = str(anc_parent15 / "m1")
        assert cl.split()[-3:] == [p_sub, p_m2, p_m1], cl
    finally:
        if orig15b.exists():
            orig15b.chmod(0o700)

# 16. Failed final metadata write keeps BOTH original row and claim row (plus
#     sidecar) and exits 1 (finding 3a).
reset_quarantine()
orig16 = make_aged_target("pa_meta_fail", {"one.txt": "meta-16\n"}, fresh_files=[("fresh.txt", "keep16\n")])
cfg16 = work / "pa_16.conf"
cfg16.write_text(f"safe|PA MetaFail|{orig16}|final metadata write failure|5||\n", encoding="utf-8")
sess16 = run_kill_after_all_moves(cfg16, orig16, total_moves=1)
mk16_cnt = work / "pa_16_mk_cnt"
mk16_cnt.write_text("0\n", encoding="utf-8")
mk16_stub = stub("mktemp", f"""
if [[ "$*" == *".restore-meta."* ]]; then
  n=$(( $(cat "{mk16_cnt}") + 1 ))
  printf '%s\\n' "$n" > "{mk16_cnt}"
  if (( n >= 2 )); then
    exit 1
  fi
fi
exec "{real_mktemp}" "$@"
""")
try:
    r16 = run_cmd("--restore", sess16.name, rc=1)
finally:
    mk16_stub.unlink(missing_ok=True)
assert "manual inspection" in r16.stderr, r16.stderr
assert (orig16 / "one.txt").read_text(encoding="utf-8") == "meta-16\n"
assert sess16.exists() and (sess16 / ".aged-manifest.0_PA_MetaFail").is_file()
meta16_after = (sess16 / "quarantine.meta").read_text(encoding="utf-8")
assert "pending-aged|0_PA_MetaFail|" in meta16_after, meta16_after
assert "pending-aged|.pending-claim." in meta16_after and "/manifest:0_PA_MetaFail|manual" in meta16_after, meta16_after

# 17. Vanished last matching aged file before manifest write leaves no unrecorded
#     empty staging dir or orphaned sidecar (finding 3d).
reset_quarantine()
orig17 = make_aged_target("pa_vanish", {"only.txt": "vanish-17\n"})
cfg17 = work / "pa_17.conf"
cfg17.write_text(f"safe|PA Vanish|{orig17}|vanished last file|5||\n", encoding="utf-8")
find17_stub = stub("find", f"""
if [[ "$*" == *"{orig17}"* && "$*" == *'%d:%i:%.9W:%f:%s:%.9Y:%n'* ]]; then
  rm -f -- "{orig17}/only.txt"
fi
exec "{real_find}" "$@"
""")
try:
    run_cmd("--config", str(cfg17), "--clean", "--trash", "--force", rc=1)
finally:
    find17_stub.unlink(missing_ok=True)
if base.exists():
    leftover17 = [p.name for s in base.iterdir() if s.is_dir() for p in s.iterdir() if p.name not in ("quarantine.meta",)]
    assert not leftover17, leftover17
l17 = json.loads(run_cmd("--list-sessions", "--json").stdout)
assert l17["corrupted_count"] == 0, l17
for s17 in l17["sessions"]:
    assert s17["unrecorded_entry_count"] == 0, s17

# 18. Existing 0555 original root with a writable 0755 subdirectory: unprivileged
#     pending-aged restore defers root writability to each leaf's nearest existing
#     parent (matching --list-sessions and --restore --dry-run), restoring verified
#     leaves inside the writable subdirectory and retiring the row when none remain,
#     while refusing leaves whose direct or nearest existing parent is the 0555 root
#     and still rejecting a missing root under a 0555 ancestor up front.
if os.geteuid() != 0:
    # 18a. All staged leaves belong under the writable 0755 subdir (including a
    #      recreated nested subdir) beneath an existing 0555 root.
    reset_quarantine()
    orig18a = make_aged_target(
        ".cache/pa_ro_root_ok",
        {"writable_sub/old1.txt": "ro-sub-1\n", "writable_sub/deep/old2.txt": "ro-sub-2\n"},
        fresh_files=[("writable_sub/fresh.txt", "keep18a\n")],
    )
    (orig18a / "writable_sub").chmod(0o755)
    cfg18a = work / "pa_18a.conf"
    cfg18a.write_text(f"safe|PA RO Root Ok|{orig18a}|0555 root with writable subdir|5||\n", encoding="utf-8")
    orig18a.chmod(0o555)
    try:
        sess18a = run_kill_after_all_moves(cfg18a, orig18a, total_moves=2)
        (orig18a / "writable_sub/deep").rmdir()
        meta18a = (sess18a / "quarantine.meta").read_text(encoding="utf-8")
        assert meta18a.startswith(f"pending-aged|0_PA_RO_Root_Ok|{orig18a}|false|") and not meta18a.endswith("|manual\n"), meta18a

        inv18a = json.loads(run_cmd("--list-sessions", "--json").stdout)
        assert inv18a["corrupted_count"] == 0 and inv18a["sessions"][0]["healthy"] is True, inv18a
        assert inv18a["sessions"][0]["problem_record_count"] == 0 and inv18a["sessions"][0]["unrecorded_entry_count"] == 0, inv18a
        prev18a = json.loads(run_cmd("--restore", sess18a.name, "--dry-run", "--json").stdout)
        assert prev18a["healthy"] is True and prev18a["problem_record_count"] == 0, prev18a
        assert prev18a["records"][0]["status"] == "would_restore" and prev18a["counts"]["would_restore"] == 1, prev18a

        run_cmd("--restore", sess18a.name, rc=0)
        assert not sess18a.exists() and not base.exists()
        assert (orig18a / "writable_sub/old1.txt").read_text(encoding="utf-8") == "ro-sub-1\n"
        assert (orig18a / "writable_sub/deep/old2.txt").read_text(encoding="utf-8") == "ro-sub-2\n"
        assert (orig18a / "writable_sub/fresh.txt").read_text(encoding="utf-8") == "keep18a\n"
        assert (orig18a.stat().st_mode & 0o777) == 0o555
    finally:
        orig18a.chmod(0o755)

    # 18b. Mixed leaves under an existing 0555 root: leaf in 0755 writable_sub restores,
    #      while leaves whose direct or nearest existing parent is the 0555 root stay
    #      staged under manual inspection until the root becomes writable.
    reset_quarantine()
    orig18b = make_aged_target(
        ".cache/pa_ro_root_mixed",
        {
            "writable_sub/ok.txt": "ro-mix-ok\n",
            "direct.txt": "ro-mix-direct\n",
            "missing_sub/blocked.txt": "ro-mix-missing\n",
        },
        fresh_files=[("writable_sub/fresh.txt", "keep18b\n")],
    )
    (orig18b / "writable_sub").chmod(0o755)
    cfg18b = work / "pa_18b.conf"
    cfg18b.write_text(f"safe|PA RO Root Mixed|{orig18b}|0555 root mixed leaves|5||\n", encoding="utf-8")
    sess18b = run_kill_after_all_moves(cfg18b, orig18b, total_moves=3)
    (orig18b / "missing_sub").rmdir()
    orig18b.chmod(0o555)
    try:
        inv18b = json.loads(run_cmd("--list-sessions", "--json").stdout)
        assert inv18b["corrupted_count"] == 1 and inv18b["sessions"][0]["healthy"] is False, inv18b
        assert inv18b["sessions"][0]["problem_record_count"] == 1, inv18b
        prev18b = json.loads(run_cmd("--restore", sess18b.name, "--dry-run", "--json").stdout)
        assert prev18b["healthy"] is False and prev18b["records"][0]["status"] == "conflict", prev18b

        r18b = run_cmd("--restore", sess18b.name, rc=1)
        assert "manual inspection" in r18b.stderr, r18b.stderr
        assert (orig18b / "writable_sub/ok.txt").read_text(encoding="utf-8") == "ro-mix-ok\n"
        assert (orig18b / "writable_sub/fresh.txt").read_text(encoding="utf-8") == "keep18b\n"
        assert not (sess18b / "0_PA_RO_Root_Mixed/writable_sub/ok.txt").exists()
        assert not (orig18b / "direct.txt").exists() and not (orig18b / "missing_sub").exists()
        assert (sess18b / "0_PA_RO_Root_Mixed/direct.txt").read_text(encoding="utf-8") == "ro-mix-direct\n"
        assert (sess18b / "0_PA_RO_Root_Mixed/missing_sub/blocked.txt").read_text(encoding="utf-8") == "ro-mix-missing\n"
        assert not list(sess18b.glob(".pending-claim.*")), list(sess18b.iterdir())
        assert (sess18b / ".aged-manifest.0_PA_RO_Root_Mixed").is_file()
        assert "pending-aged|0_PA_RO_Root_Mixed|" in (sess18b / "quarantine.meta").read_text(encoding="utf-8")
        assert (orig18b.stat().st_mode & 0o777) == 0o555

        # Unlocking the root allows the remaining leaves to restore and retire the row/session.
        orig18b.chmod(0o755)
        inv18b_ok = json.loads(run_cmd("--list-sessions", "--json").stdout)
        assert inv18b_ok["corrupted_count"] == 0 and inv18b_ok["sessions"][0]["healthy"] is True, inv18b_ok
        run_cmd("--restore", sess18b.name, rc=0)
        assert not sess18b.exists() and not base.exists()
        assert (orig18b / "direct.txt").read_text(encoding="utf-8") == "ro-mix-direct\n"
        assert (orig18b / "missing_sub/blocked.txt").read_text(encoding="utf-8") == "ro-mix-missing\n"
    finally:
        orig18b.chmod(0o755)

    # 18c. Missing original root under an unwritable 0555 ancestor still aborts up front.
    reset_quarantine()
    parent18c = home / ".cache/pa_ro_parent"
    if parent18c.exists():
        shutil.rmtree(parent18c)
    orig18c = make_aged_target(".cache/pa_ro_parent/missing_root", {"sub/a.txt": "ro-parent-18c\n"})
    cfg18c = work / "pa_18c.conf"
    cfg18c.write_text(f"safe|PA RO Parent|{orig18c}|missing root under 0555 ancestor|5||\n", encoding="utf-8")
    sess18c = run_kill_after_all_moves(cfg18c, orig18c, total_moves=1)
    shutil.rmtree(orig18c)
    parent18c.chmod(0o555)
    try:
        inv18c = json.loads(run_cmd("--list-sessions", "--json").stdout)
        assert inv18c["corrupted_count"] == 1 and inv18c["sessions"][0]["healthy"] is False, inv18c
        prev18c = json.loads(run_cmd("--restore", sess18c.name, "--dry-run", "--json").stdout)
        assert prev18c["healthy"] is False and prev18c["records"][0]["status"] == "conflict", prev18c
        r18c = run_cmd("--restore", sess18c.name, rc=1)
        assert "manual inspection" in r18c.stderr, r18c.stderr
        assert not orig18c.exists()
        assert (sess18c / "0_PA_RO_Parent/sub/a.txt").read_text(encoding="utf-8") == "ro-parent-18c\n"
        assert not list(sess18c.glob(".pending-claim.*")), list(sess18c.iterdir())
        assert "pending-aged|0_PA_RO_Parent|" in (sess18c / "quarantine.meta").read_text(encoding="utf-8")
    finally:
        parent18c.chmod(0o755)
PENDING_AGED_LEAVES_PY
  echo -e "${RED}FAIL: Restore Recovers Pending Aged Leaves File By File failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: interrupted pending-aged rows recover verified leaves file by file and retain ambiguous leaves for manual inspection.${NC}"

echo -e "\n${BOLD}Test Case: Stray Dot-Aged-Manifest Regular File Counted And Preserved${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$MOCK_HOME" "$TEST_ENV_DIR" <<'STRAY_AGED_MANIFEST_PY'; then
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

cleaner, home, work = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3])
base = home / ".cache/linux-cleaner/quarantine"
real_find = shutil.which("find")
real_rm = shutil.which("rm")
real_mktemp = shutil.which("mktemp")
real_py = sys.executable
env = dict(os.environ, HOME=str(home), PATH=f"{work}/bin:{os.environ['PATH']}", NO_COLOR="1")
uid, gid = os.getuid(), os.getgid()

hide_py = work / "stray_am_hide_py.env"
hide_py.write_text(
    'command() {\n'
    '  if [[ "$*" == "-v python3" ]]; then return 1; fi\n'
    '  builtin command "$@"\n'
    '}\n'
    'python3() { return 127; }\n',
    encoding="utf-8",
)

def run_cmd(*args, rc=0, extra_env=None, timeout=30):
    run_env = dict(env)
    if extra_env:
        run_env.update(extra_env)
    p = subprocess.run([cleaner, *args], env=run_env, capture_output=True, text=True, timeout=timeout, check=False)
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

def seed_full_session(ts, tag, stray_name=None, stray_text="stray-payload\n"):
    reset_quarantine()
    orig = home / f"stray_am_{tag}"
    if orig.exists():
        shutil.rmtree(orig)
    sess = base / ts
    staged = sess / f"0_{tag}"
    staged.mkdir(parents=True)
    (staged / "item.txt").write_text(f"payload-{tag}\n", encoding="utf-8")
    meta_text = f"full|0_{tag}|{orig}|false|{uid}|{gid}\n"
    (sess / "quarantine.meta").write_text(meta_text, encoding="utf-8")
    stray = None
    if stray_name is not None:
        stray = sess / stray_name
        stray.write_text(stray_text, encoding="utf-8")
    return orig, sess, stray, meta_text

# 1. Pre-existing stray '.aged-manifest.' regular file with a valid recorded entry:
#    counted as unrecorded by --list-sessions and --restore --dry-run, blocks
#    retirement, and survives untouched both with Python 3 and without Python 3.
for mode, extra in (("python3", None), ("no_python3", {"BASH_ENV": str(hide_py)})):
    orig, sess, stray, meta_text = seed_full_session("2026-05-01_00-00-01", f"pre_{mode}", ".aged-manifest.", f"keep-{mode}\n")
    stray_ino = stray.lstat().st_ino

    inv_json = json.loads(run_cmd("--list-sessions", "--json", extra_env=extra).stdout)
    assert len(inv_json["sessions"]) == 1, inv_json
    assert inv_json["sessions"][0]["unrecorded_entry_count"] == 1, inv_json
    assert inv_json["sessions"][0]["problem_record_count"] == 0 and inv_json["sessions"][0]["healthy"] is True, inv_json
    assert inv_json["corrupted_count"] == 0, inv_json

    inv_human = run_cmd("--list-sessions", extra_env=extra).stdout
    assert "Unrecorded entries: 1" in inv_human, inv_human

    dr_json = json.loads(run_cmd("--restore", sess.name, "--dry-run", "--json", extra_env=extra).stdout)
    assert dr_json["unrecorded_entry_count"] == 1, dr_json
    assert dr_json["problem_record_count"] == 0 and dr_json["healthy"] is True, dr_json
    assert dr_json["counts"]["would_restore"] == 1, dr_json

    dr_human = run_cmd("--restore", sess.name, "--dry-run", extra_env=extra).stdout
    assert "1 unrecorded quarantine payload entry(s)" in dr_human, dr_human

    retire_called = work / f"stray_am_retire_{mode}.marker"
    retire_called.unlink(missing_ok=True)
    py_guard = None
    if mode == "python3":
        py_guard = stub("python3", f"""
if [[ "${{1:-}}" == "-IBS" && "${{2:-}}" == "-c" && "${{@: -4:1}}" == "retire-session" ]]; then
  : > "{retire_called}"
fi
exec "{real_py}" "$@"
""")
    try:
        res = run_cmd("--restore", sess.name, rc=1, extra_env=extra)
    finally:
        if py_guard is not None:
            py_guard.unlink(missing_ok=True)
    assert not retire_called.exists(), "restore_quarantine pre-retirement scan must reject '.aged-manifest.' before calling retire-session"
    assert "Unrecorded quarantine payload remains" in res.stderr and ".aged-manifest." in res.stderr, res.stderr
    assert "Restoration complete!" not in res.stdout, res.stdout
    assert (orig / "item.txt").read_text(encoding="utf-8") == f"payload-pre_{mode}\n"
    assert sess.is_dir()
    assert stray.is_file() and not stray.is_symlink()
    assert stray.read_text(encoding="utf-8") == f"keep-{mode}\n"
    assert stray.lstat().st_ino == stray_ino
    assert (sess / "quarantine.meta").read_text(encoding="utf-8") == meta_text
    assert not list(base.glob(".restore-meta.*")), list(base.glob(".restore-meta.*"))

# 2. Record-less session (empty quarantine.meta) holding only a stray '.aged-manifest.'
#    regular file: audited as unrecorded AND corrupted (problem_record_count == 1),
#    and preserved by --restore with and without Python 3.
for mode, extra in (("python3", None), ("no_python3", {"BASH_ENV": str(hide_py)})):
    reset_quarantine()
    sess_empty = base / "2026-05-01_00-00-02"
    sess_empty.mkdir(parents=True)
    (sess_empty / "quarantine.meta").write_text("", encoding="utf-8")
    stray_empty = sess_empty / ".aged-manifest."
    stray_empty.write_text(f"orphan-{mode}\n", encoding="utf-8")
    stray_empty_ino = stray_empty.lstat().st_ino

    inv_e = json.loads(run_cmd("--list-sessions", "--json", extra_env=extra).stdout)
    assert len(inv_e["sessions"]) == 1, inv_e
    assert inv_e["sessions"][0]["unrecorded_entry_count"] == 1, inv_e
    assert inv_e["sessions"][0]["problem_record_count"] == 1, inv_e
    assert inv_e["sessions"][0]["healthy"] is False and inv_e["corrupted_count"] == 1, inv_e

    dr_e = json.loads(run_cmd("--restore", sess_empty.name, "--dry-run", "--json", extra_env=extra).stdout)
    assert dr_e["unrecorded_entry_count"] == 1, dr_e
    assert dr_e["problem_record_count"] == 1 and dr_e["healthy"] is False, dr_e

    res_e = run_cmd("--restore", sess_empty.name, rc=1, extra_env=extra)
    assert "Unrecorded quarantine payload remains" in res_e.stderr and ".aged-manifest." in res_e.stderr, res_e.stderr
    assert sess_empty.is_dir() and stray_empty.is_file() and not stray_empty.is_symlink()
    assert stray_empty.read_text(encoding="utf-8") == f"orphan-{mode}\n"
    assert stray_empty.lstat().st_ino == stray_empty_ino
    assert (sess_empty / "quarantine.meta").is_file()

# 3a. No-Python retirement fallback pre-stash scan: a late '.aged-manifest.' arriving
#     after restore_quarantine's pre-check blocks retirement and survives untouched.
orig_3a, sess_3a, _, meta_3a = seed_full_session("2026-05-01_00-00-03", "late_pre")
meta_3a_ino = (sess_3a / "quarantine.meta").lstat().st_ino
marker_3a = work / "stray_am_3a.marker"
marker_3a.unlink(missing_ok=True)
stash_3a = work / "stray_am_3a_stash.marker"
stash_3a.unlink(missing_ok=True)
find_3a = stub("find", f"""
"{real_find}" "$@" || exit $?
if [[ "${{1:-}}" == "{sess_3a}" && "$*" == *"-mindepth 1 -maxdepth 1 ! -name quarantine.meta"*"-print -quit"* && ! -e "{marker_3a}" ]]; then
  : > "{marker_3a}"
  printf 'late-pre-retire\\n' > "{sess_3a}/.aged-manifest."
fi
""")
mktemp_3a = stub("mktemp", f"""
if [[ "$*" == *".restore-meta."* ]]; then
  : > "{stash_3a}"
fi
exec "{real_mktemp}" "$@"
""")
try:
    res_3a = run_cmd("--restore", sess_3a.name, rc=1, extra_env={"BASH_ENV": str(hide_py)})
finally:
    find_3a.unlink(missing_ok=True)
    mktemp_3a.unlink(missing_ok=True)
assert marker_3a.exists()
assert not stash_3a.exists(), "no-Python fallback initial scan must reject '.aged-manifest.' before stashing quarantine.meta"
assert "Unrecorded quarantine payload remains" in res_3a.stderr and ".aged-manifest." in res_3a.stderr, res_3a.stderr
assert "Restoration complete!" not in res_3a.stdout, res_3a.stdout
assert (orig_3a / "item.txt").read_text(encoding="utf-8") == "payload-late_pre\n"
assert (sess_3a / ".aged-manifest.").read_text(encoding="utf-8") == "late-pre-retire\n"
assert (sess_3a / "quarantine.meta").read_text(encoding="utf-8") == meta_3a
assert (sess_3a / "quarantine.meta").lstat().st_ino == meta_3a_ino
assert not list(base.glob(".restore-meta.*")), list(base.glob(".restore-meta.*"))

# 3b. No-Python retirement fallback mid-retirement race: a late '.aged-manifest.'
#     arriving after _retire_pinned_quarantine_session's initial extra scan must NOT
#     be stashed/discarded as a manifest sidecar; rmdir fails, quarantine.meta is
#     restored, and '.aged-manifest.' is reported as unrecorded and preserved.
orig_3b, sess_3b, _, meta_3b = seed_full_session("2026-05-01_00-00-04", "late_mid")
meta_3b_ino = (sess_3b / "quarantine.meta").lstat().st_ino
marker_3b = work / "stray_am_3b.marker"
marker_3b.unlink(missing_ok=True)
find_3b = stub("find", f"""
"{real_find}" "$@" || exit $?
if [[ "${{1:-}}" == /proc/self/fd/*/. && "$*" == *"-mindepth 1 -maxdepth 1 ! -name quarantine.meta"*"-printf %f\\0 -quit"* && ! -e "{marker_3b}" ]]; then
  : > "{marker_3b}"
  printf 'late-mid-retire\\n' > "{sess_3b}/.aged-manifest."
fi
""")
try:
    res_3b = run_cmd("--restore", sess_3b.name, rc=1, extra_env={"BASH_ENV": str(hide_py)})
finally:
    find_3b.unlink(missing_ok=True)
assert marker_3b.exists()
assert "Unrecorded quarantine payload remains" in res_3b.stderr and ".aged-manifest." in res_3b.stderr, res_3b.stderr
assert "Restoration complete!" not in res_3b.stdout, res_3b.stdout
assert (orig_3b / "item.txt").read_text(encoding="utf-8") == "payload-late_mid\n"
assert (sess_3b / ".aged-manifest.").read_text(encoding="utf-8") == "late-mid-retire\n"
assert (sess_3b / "quarantine.meta").read_text(encoding="utf-8") == meta_3b
assert (sess_3b / "quarantine.meta").lstat().st_ino == meta_3b_ino
assert not list(base.glob(".restore-meta.*")), list(base.glob(".restore-meta.*"))

# 4. Purge ordering: '.aged-manifest.' is deleted in the payload phase BEFORE
#    quarantine.meta, so a failed deletion of '.aged-manifest.' keeps quarantine.meta.
_, sess_p, stray_p, meta_p = seed_full_session("2026-05-01_00-00-05", "purge_ord", ".aged-manifest.", "purge-stray\n")
rm_p_marker = work / "stray_am_rm.marker"
rm_p_marker.unlink(missing_ok=True)
rm_p_stub = stub("rm", f"""
if [[ $# -ge 1 && "${{!#}}" == "{stray_p}" ]]; then
  : > "{rm_p_marker}"
  exit 1
fi
exec "{real_rm}" "$@"
""")
try:
    run_cmd("--purge-sessions", sess_p.name, "--force", rc=1)
finally:
    rm_p_stub.unlink(missing_ok=True)
assert rm_p_marker.exists()
assert (sess_p / "quarantine.meta").read_text(encoding="utf-8") == meta_p
assert stray_p.read_text(encoding="utf-8") == "purge-stray\n"
run_cmd("--purge-sessions", sess_p.name, "--force", rc=0)
assert not sess_p.exists()

# 4b. Purge post-metadata manifest phase: a late '.aged-manifest.' appearing
#     after quarantine.meta is removed must NOT be deleted as a manifest sidecar.
_, sess_p2, _, _ = seed_full_session("2026-05-01_00-00-07", "purge_late")
rm_p2_marker = work / "stray_am_rm2.marker"
rm_p2_marker.unlink(missing_ok=True)
rm_p2_stub = stub("rm", f"""
"{real_rm}" "$@" || exit $?
if [[ $# -ge 1 && "${{!#}}" == "{sess_p2}/quarantine.meta" && ! -e "{rm_p2_marker}" ]]; then
  : > "{rm_p2_marker}"
  printf 'purge-late-stray\\n' > "{sess_p2}/.aged-manifest."
fi
""")
try:
    run_cmd("--purge-sessions", sess_p2.name, "--force", rc=1)
finally:
    rm_p2_stub.unlink(missing_ok=True)
assert rm_p2_marker.exists()
assert (sess_p2 / ".aged-manifest.").read_text(encoding="utf-8") == "purge-late-stray\n"
run_cmd("--purge-sessions", sess_p2.name, "--force", rc=0)
assert not sess_p2.exists()

# 5. Positive control: a regular '.aged-manifest.<rel>' sidecar with a non-empty
#    suffix is still treated as metadata and cleanly retired with and without Python 3.
for mode, extra in (("python3", None), ("no_python3", {"BASH_ENV": str(hide_py)})):
    orig_ok, sess_ok, _, _ = seed_full_session(
        "2026-05-01_00-00-06", f"valid_{mode}", f".aged-manifest.0_valid_{mode}", "valid-sidecar\n"
    )
    inv_ok = json.loads(run_cmd("--list-sessions", "--json", extra_env=extra).stdout)
    assert inv_ok["sessions"][0]["unrecorded_entry_count"] == 0 and inv_ok["sessions"][0]["healthy"] is True, inv_ok
    dr_ok = json.loads(run_cmd("--restore", sess_ok.name, "--dry-run", "--json", extra_env=extra).stdout)
    assert dr_ok["unrecorded_entry_count"] == 0 and dr_ok["healthy"] is True, dr_ok
    run_cmd("--restore", sess_ok.name, rc=0, extra_env=extra)
    assert (orig_ok / "item.txt").read_text(encoding="utf-8") == f"payload-valid_{mode}\n"
    assert not sess_ok.exists() and not base.exists()
STRAY_AGED_MANIFEST_PY
  echo -e "${RED}FAIL: Stray Dot-Aged-Manifest Regular File Counted And Preserved failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: stray .aged-manifest. regular files are counted as unrecorded payload, keep metadata on purge error, and survive restore with and without Python 3.${NC}"

echo -e "\n${BOLD}Test Case: Signal Compacts Settled Quarantine Metadata Before Unpinning${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$MOCK_HOME" "$TEST_ENV_DIR" <<'SIGNAL_COMPACT_PY'; then
import fcntl
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

cleaner, home, work = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3])
base = home / ".cache/linux-cleaner/quarantine"
lock_path = home / ".cache/linux-cleaner/cleaner.lock"
report_path = Path(os.environ["XDG_STATE_HOME"]) / "linux-cleaner/last-report.txt"
real_mv = shutil.which("mv")
real_py = sys.executable
real_rm = shutil.which("rm")
real_sync = shutil.which("sync")
real_mktemp = shutil.which("mktemp")
strace_bin = shutil.which("strace")
assert strace_bin, "strace is required to inject EXDEV/ENOSYS for signal compaction tests"
env = dict(os.environ, HOME=str(home), PATH=f"{work}/bin:{os.environ['PATH']}", NO_COLOR="1")
uid, gid = os.getuid(), os.getgid()

def wait_lock_released():
    if lock_path.exists():
        with lock_path.open("rb") as lfh:
            fcntl.flock(lfh.fileno(), fcntl.LOCK_EX)
            fcntl.flock(lfh.fileno(), fcntl.LOCK_UN)

def run_cmd(*args, rc=0, timeout=30):
    cmd = ["bash", "-c", 'export CLEANER_TEST_PID=$$; exec "$@"', "_", cleaner, *args]
    p = subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=timeout, check=False)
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

def make_aged_target(dirname, files, fresh_files=()):
    root = home / dirname
    if root.exists():
        shutil.rmtree(root)
    root.mkdir(parents=True)
    for rel, content in files.items():
        p = root / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(content, encoding="utf-8")
        os.utime(p, (1, 1))
    for rel, content in fresh_files:
        p = root / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(content, encoding="utf-8")
    return root

# 1. Target 0 (aged) fails _verify_aged_staged_leaves due to tampered staging,
#    then target 1 receives SIGTERM mid-move: target 0 must retain |manual
#    (blocking auto-restore of tampered staging), while interrupted in-flight
#    target 1 stays unmarked pending-full for verified auto-recovery.
reset_quarantine()
orig1_0 = make_aged_target("sig_t0_tampered", {"good.txt": "good-0\n"}, fresh_files=[("fresh.txt", "fresh-0\n")])
orig1_1 = home / "sig_t1_inflight"
orig1_1.write_text("inflight-1\n", encoding="utf-8")
orig1_2 = home / "sig_t2_unreached"
orig1_2.write_text("unreached-2\n", encoding="utf-8")
cfg1 = work / "sig_compact_1.conf"
cfg1.write_text(
    f"safe|Failed Aged|{orig1_0}|tampered aged target|5||\n"
    f"safe|Inflight Full|{orig1_1}|interrupted full target|0||\n"
    f"safe|Unreached|{orig1_2}|never reached|0||\n",
    encoding="utf-8",
)
hook1 = f"""
if [[ $# -ge 2 ]]; then
  src="${{@: -2:1}}"
  dst="${{@: -1}}"
  if [[ "$src" == "{orig1_0}/good.txt" ]]; then
    "$REAL_TOOL" "$@"
    printf 'evil-0\\n' > "${{dst%/*}}/evil.txt"
    exit 0
  elif [[ "$src" == "{orig1_1}" ]]; then
    "$REAL_TOOL" "$@"
    kill -TERM "$CLEANER_TEST_PID"
    exit 0
  fi
fi
"""
mv1 = stub("mv", f"""
REAL_TOOL="{real_mv}"
if [[ "$*" == *"--no-copy"* ]]; then
{hook1}
fi
exec "{real_mv}" "$@"
""")
py1 = stub("python3", f"""
REAL_TOOL="{real_py}"
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
{hook1}
fi
exec "{real_py}" "$@"
""")
try:
    p1 = run_cmd("--config", str(cfg1), "--clean", "--trash", "--force", rc=143)
finally:
    mv1.unlink(missing_ok=True)
    py1.unlink(missing_ok=True)
    wait_lock_released()

assert "Interrupted: SIGTERM before all targets finished" in p1.stdout, p1.stdout
assert orig1_2.read_text(encoding="utf-8") == "unreached-2\n"
sess1, = base.iterdir()
meta1_lines = (sess1 / "quarantine.meta").read_text(encoding="utf-8").splitlines()
assert len(meta1_lines) == 2, meta1_lines
assert meta1_lines[0].startswith(f"pending-aged|0_Failed_Aged|{orig1_0}|false|{uid}|{gid}|") and meta1_lines[0].endswith("/manifest|manual"), meta1_lines
assert meta1_lines[1].startswith(f"pending-full|1_Inflight_Full|{orig1_1}|false|{uid}|{gid}|") and not meta1_lines[1].endswith("|manual"), meta1_lines
assert (sess1 / ".aged-manifest.0_Failed_Aged").is_file()
assert not (orig1_0 / "good.txt").exists() and not orig1_1.exists()

r1 = run_cmd("--restore", sess1.name, rc=1)
assert "manual inspection" in r1.stderr, r1.stderr
# Tampered target 0 must NOT auto-restore any file.
assert not (orig1_0 / "good.txt").exists() and not (orig1_0 / "evil.txt").exists()
assert (orig1_0 / "fresh.txt").read_text(encoding="utf-8") == "fresh-0\n"
assert (sess1 / "0_Failed_Aged/good.txt").read_text(encoding="utf-8") == "good-0\n"
assert (sess1 / "0_Failed_Aged/evil.txt").read_text(encoding="utf-8") == "evil-0\n"
# Unmarked in-flight target 1 must auto-recover cleanly.
assert orig1_1.read_text(encoding="utf-8") == "inflight-1\n"
assert not (sess1 / "1_Inflight_Full").exists()
meta1_after = (sess1 / "quarantine.meta").read_text(encoding="utf-8").splitlines()
assert meta1_after == [meta1_lines[0]], meta1_after

# 2. Target 0 completes a cross-fs (EXDEV) full move, target 1 drops its mapping
#    on ENOSYS (exit 23), and target 2 (aged) receives SIGINT mid-move:
#    target 0 is promoted to full|..., target 1 is removed from quarantine.meta,
#    target 2 stays unmarked pending-aged|...|manifest, health is clean, and
#    --restore recovers both targets cleanly with exit 0.
reset_quarantine()
orig2_0 = home / "sig_t0_xdev"
orig2_0.write_text("xdev-payload-0\n", encoding="utf-8")
orig2_0_ino = orig2_0.stat().st_ino
orig2_1 = home / "sig_t1_dropped"
orig2_1.write_text("dropped-stay-1\n", encoding="utf-8")
orig2_2 = make_aged_target("sig_t2_aged_inflight", {"a.txt": "aged-a\n", "b.txt": "aged-b\n"}, fresh_files=[("fresh.txt", "fresh-2\n")])
orig2_3 = home / "sig_t3_unreached"
orig2_3.write_text("unreached-3\n", encoding="utf-8")
cfg2 = work / "sig_compact_2.conf"
cfg2.write_text(
    f"safe|Completed Xdev|{orig2_0}|cross-fs full target|0||\n"
    f"safe|Dropped Enosys|{orig2_1}|dropped target|0||\n"
    f"safe|Inflight Aged|{orig2_2}|interrupted aged target|5||\n"
    f"safe|Unreached Two|{orig2_3}|never reached|0||\n",
    encoding="utf-8",
)
cnt2 = work / "sig_compact_2_cnt"
cnt2.write_text("0\n", encoding="utf-8")
hook2_py = f"""
if [[ $# -ge 2 ]]; then
  src="${{@: -2:1}}"
  if [[ "$src" == "{orig2_0}" ]]; then
    exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=EXDEV:when=1 "{real_py}" "$@"
  elif [[ "$src" == "{orig2_1}" ]]; then
    exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=ENOSYS "{real_py}" "$@"
  elif [[ "$src" == "{orig2_2}/"* ]]; then
    n=$(cat "{cnt2}")
    "{real_py}" "$@"
    n=$((n + 1))
    printf '%s\\n' "$n" > "{cnt2}"
    if (( n == 1 )); then
      kill -INT "$CLEANER_TEST_PID"
    fi
    exit 0
  fi
fi
"""
hook2_mv = f"""
if [[ $# -ge 2 ]]; then
  src="${{@: -2:1}}"
  if [[ "$src" == "{orig2_0}" ]]; then
    exec "{strace_bin}" -qq -o /dev/null -e inject=renameat2:error=EXDEV:when=1 "{real_mv}" "$@"
  elif [[ "$src" == "{orig2_1}" ]]; then
    printf "mv: cannot move '%s' to '%s': Invalid cross-device link\\n" "$src" "${{@: -1}}" >&2
    exit 1
  elif [[ "$src" == "{orig2_2}/"* ]]; then
    n=$(cat "{cnt2}")
    "{real_mv}" "$@"
    n=$((n + 1))
    printf '%s\\n' "$n" > "{cnt2}"
    if (( n == 1 )); then
      kill -INT "$CLEANER_TEST_PID"
    fi
    exit 0
  fi
fi
"""
mv2 = stub("mv", f"""
if [[ "$*" == *"--no-copy"* ]]; then
{hook2_mv}
fi
exec "{real_mv}" "$@"
""")
py2 = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
{hook2_py}
fi
exec "{real_py}" "$@"
""")
try:
    p2 = run_cmd("--config", str(cfg2), "--clean", "--trash", "--force", rc=130)
finally:
    mv2.unlink(missing_ok=True)
    py2.unlink(missing_ok=True)
    wait_lock_released()

assert "Interrupted: SIGINT before all targets finished" in p2.stdout, p2.stdout
assert orig2_1.read_text(encoding="utf-8") == "dropped-stay-1\n"
assert orig2_3.read_text(encoding="utf-8") == "unreached-3\n"
sess2, = base.iterdir()
assert (sess2 / "0_Completed_Xdev").read_text(encoding="utf-8") == "xdev-payload-0\n"
assert (sess2 / "0_Completed_Xdev").stat().st_ino != orig2_0_ino, "expected cross-fs copy to allocate a new inode"
assert not (sess2 / "1_Dropped_Enosys").exists()
meta2_lines = (sess2 / "quarantine.meta").read_text(encoding="utf-8").splitlines()
assert len(meta2_lines) == 2, meta2_lines
assert meta2_lines[0] == f"full|0_Completed_Xdev|{orig2_0}|false|{uid}|{gid}", meta2_lines
assert meta2_lines[1].startswith(f"pending-aged|2_Inflight_Aged|{orig2_2}|false|{uid}|{gid}|") and meta2_lines[1].endswith("/manifest"), meta2_lines
assert (sess2 / ".aged-manifest.2_Inflight_Aged").is_file()
staged2_leaves = [p.name for p in (sess2 / "2_Inflight_Aged").iterdir() if not p.is_dir()]
assert len(staged2_leaves) == 1 and ((orig2_2 / "a.txt").exists() != (orig2_2 / "b.txt").exists()), staged2_leaves
inv2 = json.loads(run_cmd("--list-sessions", "--json").stdout)
assert inv2["corrupted_count"] == 0 and inv2["sessions"][0]["healthy"] is True, inv2
run_cmd("--restore", sess2.name, rc=0)
assert orig2_0.read_text(encoding="utf-8") == "xdev-payload-0\n"
assert (orig2_2 / "a.txt").read_text(encoding="utf-8") == "aged-a\n"
assert (orig2_2 / "b.txt").read_text(encoding="utf-8") == "aged-b\n"
assert (orig2_2 / "fresh.txt").read_text(encoding="utf-8") == "fresh-2\n"
assert not sess2.exists() and not base.exists()

# 3. Completed aged target 0 (retiring its .aged-manifest.* sidecar) + failed
#    full target 1 (rival destination -> |manual) + SIGTERM during permanent
#    target 2 + a second SIGTERM during signal-time compaction (masked by
#    trap '' INT TERM): compaction still publishes cleanly before unpinning.
reset_quarantine()
orig3_0 = make_aged_target("sig_t0_aged_ok", {"ok.txt": "aged-ok-0\n"}, fresh_files=[("fresh.txt", "fresh-3\n")])
orig3_1 = home / "sig_t1_rival"
orig3_1.write_text("rival-orig-1\n", encoding="utf-8")
orig3_2 = home / "sig_t2_perm"
orig3_2.write_text("perm-2\n", encoding="utf-8")
cfg3 = work / "sig_compact_3.conf"
cfg3.write_text(
    f"safe|Aged Ok|{orig3_0}|completed aged target|5|||quarantine\n"
    f"safe|Rival Full|{orig3_1}|failed full target|0|||quarantine\n"
    f"safe|Perm Stop|{orig3_2}|permanent target triggers signal|0||\n",
    encoding="utf-8",
)
second_sig_marker = work / "sig_compact_3_second_sig"
second_sig_marker.unlink(missing_ok=True)
hook3 = f"""
if [[ $# -ge 2 && "${{@: -2:1}}" == "{orig3_1}" ]]; then
  printf 'rival-dest\\n' > "${{@: -1}}"
  rc=0
  "$REAL_TOOL" "$@" || rc=$?
  exit "$rc"
fi
"""
mv3 = stub("mv", f"""
REAL_TOOL="{real_mv}"
if [[ "$*" == *"--no-copy"* ]]; then
{hook3}
fi
exec "{real_mv}" "$@"
""")
py3 = stub("python3", f"""
REAL_TOOL="{real_py}"
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
{hook3}
fi
exec "{real_py}" "$@"
""")
rm3 = stub("rm", f"""
for arg in "$@"; do
  if [[ "$arg" == "{orig3_2}" ]]; then
    kill -TERM "$CLEANER_TEST_PID"
    exit 0
  fi
done
exec "{real_rm}" "$@"
""")
sync3 = stub("sync", f"""
if [[ "${{!#}}" == */.restore-meta.* && ! -e "{second_sig_marker}" ]]; then
  touch "{second_sig_marker}"
  kill -TERM "$CLEANER_TEST_PID"
fi
exec "{real_sync}" "$@"
""")
try:
    p3 = run_cmd("--config", str(cfg3), "--clean", "--force", rc=143)
finally:
    mv3.unlink(missing_ok=True)
    py3.unlink(missing_ok=True)
    rm3.unlink(missing_ok=True)
    sync3.unlink(missing_ok=True)
    wait_lock_released()

assert second_sig_marker.exists(), "expected second SIGTERM to fire during signal-time compaction"
assert "Interrupted: SIGTERM before all targets finished" in p3.stdout, p3.stdout
sess3, = base.iterdir()
assert not list(base.glob(".restore-meta.*")), list(base.glob(".restore-meta.*"))
assert not (sess3 / ".aged-manifest.0_Aged_Ok").exists(), "promoted aged sidecar must be unlinked before unpinning"
meta3_lines = (sess3 / "quarantine.meta").read_text(encoding="utf-8").splitlines()
assert len(meta3_lines) == 2, meta3_lines
assert meta3_lines[0] == f"aged|0_Aged_Ok|{orig3_0}|false|{uid}|{gid}", meta3_lines
assert meta3_lines[1].startswith(f"pending-full|1_Rival_Full|{orig3_1}|false|{uid}|{gid}|") and meta3_lines[1].endswith("|manual"), meta3_lines
run_cmd("--restore", sess3.name, "--only-exact", str(orig3_0), rc=0)
assert (orig3_0 / "ok.txt").read_text(encoding="utf-8") == "aged-ok-0\n"
r3_fail = run_cmd("--restore", sess3.name, rc=1)
assert "manual inspection" in r3_fail.stderr and (sess3 / "1_Rival_Full").read_text(encoding="utf-8") == "rival-dest\n"

# 4. Signal-time compaction failure sets compaction_rc / OPERATION_FAILED=true,
#    reports Result: incomplete (quarantine metadata), removes temp files, and
#    preserves synced pending rows for recovery.
reset_quarantine()
orig4_0 = home / "sig_cf_0"
orig4_0.write_text("cf-0\n", encoding="utf-8")
orig4_1 = home / "sig_cf_1"
orig4_1.write_text("cf-1\n", encoding="utf-8")
cfg4 = work / "sig_compact_4.conf"
cfg4.write_text(
    f"safe|CF Zero|{orig4_0}|settled before signal|0||\n"
    f"safe|CF One|{orig4_1}|signal mid-move|0||\n",
    encoding="utf-8",
)
hook4 = f"""
if [[ $# -ge 2 && "${{@: -2:1}}" == "{orig4_1}" ]]; then
  "$REAL_TOOL" "$@"
  kill -TERM "$CLEANER_TEST_PID"
  exit 0
fi
"""
mv4 = stub("mv", f"""
REAL_TOOL="{real_mv}"
if [[ "$*" == *"--no-copy"* ]]; then
{hook4}
fi
exec "{real_mv}" "$@"
""")
py4 = stub("python3", f"""
REAL_TOOL="{real_py}"
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
{hook4}
fi
exec "{real_py}" "$@"
""")
mk4 = stub("mktemp", f"""
if [[ "$*" == *".restore-meta."* ]]; then
  exit 1
fi
exec "{real_mktemp}" "$@"
""")
try:
    p4 = run_cmd("--config", str(cfg4), "--clean", "--trash", "--force", rc=143)
finally:
    mv4.unlink(missing_ok=True)
    py4.unlink(missing_ok=True)
    mk4.unlink(missing_ok=True)
    wait_lock_released()

assert "Result: incomplete (quarantine metadata)" in p4.stdout, p4.stdout
assert "Interrupted: SIGTERM before all targets finished" in p4.stdout, p4.stdout
assert "Could not finalize recovery mappings" in p4.stderr, p4.stderr
rep4 = report_path.read_text(encoding="utf-8")
assert "Result: incomplete (quarantine metadata)" in rep4 and "Interrupted: SIGTERM before all targets finished" in rep4, rep4
assert not list(base.glob(".restore-meta.*")), list(base.glob(".restore-meta.*"))
sess4, = base.iterdir()
meta4_lines = (sess4 / "quarantine.meta").read_text(encoding="utf-8").splitlines()
assert len(meta4_lines) == 2 and meta4_lines[0].startswith("pending-full|0_CF_Zero|") and meta4_lines[1].startswith("pending-full|1_CF_One|"), meta4_lines
run_cmd("--restore", sess4.name, rc=0)
assert orig4_0.read_text(encoding="utf-8") == "cf-0\n" and orig4_1.read_text(encoding="utf-8") == "cf-1\n"
assert not sess4.exists() and not base.exists()
SIGNAL_COMPACT_PY
  echo -e "${RED}FAIL: Signal Compacts Settled Quarantine Metadata Before Unpinning failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: cleanup signals compact settled quarantine metadata updates before unpinning while keeping in-flight targets unmarked pending-*.${NC}"

echo -e "\n${BOLD}Test Case: Pending Restore Defers Destination Parent Creation Until Verified${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$MOCK_HOME" "$TEST_ENV_DIR" <<'PENDING_DEFER_MKDIR_PY'; then
import os
import shutil
import subprocess
import sys
from pathlib import Path

cleaner, home, work = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3])
base = home / ".cache/linux-cleaner/quarantine"
real_mv = shutil.which("mv")
real_py = sys.executable
real_stat = shutil.which("stat")
real_df = shutil.which("df")
real_mkdir = shutil.which("mkdir")
real_chown = shutil.which("chown")
env = dict(os.environ, HOME=str(home), PATH=f"{work}/bin:{os.environ['PATH']}", NO_COLOR="1")
uid, gid = os.getuid(), os.getgid()
owner = f"false|{uid}|{gid}"

def run_cmd(*args, rc=0, extra_env=None):
    run_env = env | (extra_env or {})
    cmd = ["bash", "-c", 'export CLEANER_TEST_PID=$$; exec "$@"', "_", cleaner, *args]
    p = subprocess.run(cmd, env=run_env, capture_output=True, text=True, timeout=30, check=False)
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

def file_id(path):
    return subprocess.check_output(
        ["stat", "-c", "%d:%i:%.9W", "--", str(path)],
        env=env | {"LC_ALL": "C"}, text=True,
    ).strip()

def aged_leaf_id(root):
    script = (
        'root=$1; shift; cd -- "$root" || exit 1; '
        'LC_ALL=C stat --printf="%d:%i:%.9W:%f:%s:%.9Y:%n\\0" -- "${@/#"$root"/.}"'
    )
    out = subprocess.check_output(
        ["bash", "-c",
         'find -P "$1" -xdev -mindepth 1 ! -type d -exec bash -c "$2" _ "$1" {} + | LC_ALL=C sort -z | sha256sum',
         "_", str(root), script],
        env=env | {"LC_ALL": "C"}, text=True,
    )
    return out.split()[0]

# 1. Post-claim identity mismatch on pending-full with missing destination ancestors:
#    neither missing_a nor missing_a/missing_b is created on disk.
reset_quarantine()
s1 = base / "2026-04-07_00-00-01"
s1.mkdir(parents=True)
s1_staged = s1 / "0_Pend"
s1_staged.write_text("defer-orig-1\n", encoding="utf-8")
s1_top = home / "defer_id_a"
s1_orig = s1_top / "defer_id_b" / "orig_file"
s1_aside = home / "defer_id_aside_1"
s1_meta_rec = f"pending-full|0_Pend|{s1_orig}|{owner}|{file_id(s1_staged)}\n"
(s1 / "quarantine.meta").write_text(s1_meta_rec, encoding="utf-8")
s1_swapped = work / "d1_swapped"
s1_parent_during_claim = work / "d1_parent_existed_at_claim"
s1_swap_body = f"""
if [[ ! -e "{s1_swapped}" && "${{@: -2:1}}" == "{s1_staged}" ]]; then
  touch "{s1_swapped}"
  if [[ -e "{s1_top}" ]]; then
    touch "{s1_parent_during_claim}"
  fi
  "{real_mv}" -T -- "{s1_staged}" "{s1_aside}"
  printf 'defer-tampered-1\\n' > "{s1_staged}"
fi
"""
mv_s1 = stub("mv", f"""
if [[ "$*" == *"--no-copy"* ]]; then
{s1_swap_body}
fi
exec "{real_mv}" "$@"
""")
py_s1 = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
{s1_swap_body}
fi
exec "{real_py}" "$@"
""")
try:
    p1 = run_cmd("--restore", s1.name, rc=1)
finally:
    mv_s1.unlink(missing_ok=True)
    py_s1.unlink(missing_ok=True)
assert s1_swapped.exists() and "manual inspection" in p1.stderr, p1.stderr
assert not s1_parent_during_claim.exists(), "destination parent was eagerly created before claim"
assert not s1_top.exists(), "missing destination ancestor left behind after post-claim identity mismatch"
assert s1_aside.read_text(encoding="utf-8") == "defer-orig-1\n"
assert s1_staged.read_text(encoding="utf-8") == "defer-tampered-1\n"
assert (s1 / "quarantine.meta").read_text(encoding="utf-8") == s1_meta_rec
assert not list(s1.glob(".pending-claim.*")), list(s1.iterdir())
s1_aside.unlink()

# 2. Post-claim identity mismatch on legacy pending-aged (no manifest) with missing ancestors:
#    no missing destination ancestors are created.
reset_quarantine()
s2 = base / "2026-04-07_00-00-02"
s2_staged = s2 / "0_AgedLegacy"
(s2_staged / "sub").mkdir(parents=True)
s2_leaf = s2_staged / "sub" / "leaf.txt"
s2_leaf.write_text("legacy-aged-orig\n", encoding="utf-8")
s2_top = home / "defer_aged_a"
s2_orig = s2_top / "defer_aged_b" / "orig_dir"
s2_aside = home / "defer_aged_aside"
s2_meta_rec = f"pending-aged|0_AgedLegacy|{s2_orig}|{owner}|{file_id(s2_staged)}/{aged_leaf_id(s2_staged)}\n"
(s2 / "quarantine.meta").write_text(s2_meta_rec, encoding="utf-8")
s2_swapped = work / "d2_swapped"
s2_swap_body = f"""
if [[ ! -e "{s2_swapped}" && "${{@: -2:1}}" == "{s2_staged}" ]]; then
  touch "{s2_swapped}"
  "{real_mv}" -T -- "{s2_leaf}" "{s2_aside}"
  printf 'legacy-aged-tampered\\n' > "{s2_leaf}"
fi
"""
mv_s2 = stub("mv", f"""
if [[ "$*" == *"--no-copy"* ]]; then
{s2_swap_body}
fi
exec "{real_mv}" "$@"
""")
py_s2 = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
{s2_swap_body}
fi
exec "{real_py}" "$@"
""")
try:
    p2 = run_cmd("--restore", s2.name, rc=1)
finally:
    mv_s2.unlink(missing_ok=True)
    py_s2.unlink(missing_ok=True)
assert s2_swapped.exists() and "manual inspection" in p2.stderr, p2.stderr
assert not s2_top.exists(), "missing destination ancestor left behind after legacy pending-aged mismatch"
assert s2_aside.read_text(encoding="utf-8") == "legacy-aged-orig\n"
assert s2_leaf.read_text(encoding="utf-8") == "legacy-aged-tampered\n"
assert (s2 / "quarantine.meta").read_text(encoding="utf-8") == s2_meta_rec
assert not list(s2.glob(".pending-claim.*")), list(s2.iterdir())
s2_aside.unlink()

# 3. Pre-claim refusal via insufficient room (move_has_room on nearest existing ancestor):
#    resolves $HOME as nearest existing ancestor, refuses before claim, creates no dirs.
reset_quarantine()
s3 = base / "2026-04-07_00-00-03"
s3.mkdir(parents=True)
s3_staged = s3 / "0_Room"
s3_staged.write_text("payload-exceeds-one-byte\n", encoding="utf-8")
s3_top = home / "defer_room_a"
s3_orig = s3_top / "defer_room_b" / "orig_file"
s3_meta_rec = f"pending-full|0_Room|{s3_orig}|{owner}|{file_id(s3_staged)}\n"
(s3 / "quarantine.meta").write_text(s3_meta_rec, encoding="utf-8")
s3_stat_hit = work / "d3_room_stat_hit"
s3_df_hit = work / "d3_room_df_hit"
stat_s3 = stub("stat", f"""
if [[ "${{1:-}}" == "-c" && "${{2:-}}" == "%d %m" && "${{3:-}}" == "{home}" ]]; then
  touch "{s3_stat_hit}"
  printf '999999 /mock-dest\\n'
  exit 0
fi
exec "{real_stat}" "$@"
""")
df_s3 = stub("df", f"""
if [[ "$*" == *"-B1 --output=avail -- {home}"* ]]; then
  touch "{s3_df_hit}"
  printf 'Avail\\n1\\n'
  exit 0
fi
exec "{real_df}" "$@"
""")
try:
    p3 = run_cmd("--restore", s3.name, rc=1)
finally:
    stat_s3.unlink(missing_ok=True)
    df_s3.unlink(missing_ok=True)
assert s3_stat_hit.exists() and s3_df_hit.exists(), "move_has_room did not probe nearest existing ancestor"
assert "manual inspection" in p3.stderr, p3.stderr
assert not s3_top.exists(), "missing destination ancestor left behind after pre-claim insufficient room"
assert s3_staged.read_text(encoding="utf-8") == "payload-exceeds-one-byte\n"
assert (s3 / "quarantine.meta").read_text(encoding="utf-8") == s3_meta_rec
assert not list(s3.glob(".pending-claim.*")), list(s3.iterdir())

# 3b. Post-claim refusal via insufficient room (disk fills after claim, before deferred mkdir):
#     first move_has_room passes, claim succeeds, second move_has_room fails on nearest existing
#     ancestor -> claim rolls back and no missing destination ancestors are created.
reset_quarantine()
s3b = base / "2026-04-07_00-00-10"
s3b.mkdir(parents=True)
s3b_staged = s3b / "0_PostRoom"
s3b_staged.write_text("post-claim-room-payload\n", encoding="utf-8")
s3b_top = home / "defer_postroom_a"
s3b_orig = s3b_top / "defer_postroom_b" / "orig_file"
s3b_meta_rec = f"pending-full|0_PostRoom|{s3b_orig}|{owner}|{file_id(s3b_staged)}\n"
(s3b / "quarantine.meta").write_text(s3b_meta_rec, encoding="utf-8")
s3b_df_count = work / "d3b_df_count"
stat_s3b = stub("stat", f"""
if [[ "${{1:-}}" == "-c" && "${{2:-}}" == "%d %m" && "${{3:-}}" == "{home}" ]]; then
  printf '999999 /mock-dest\\n'
  exit 0
fi
exec "{real_stat}" "$@"
""")
df_s3b = stub("df", f"""
if [[ "$*" == *"-B1 --output=avail -- {home}"* ]]; then
  n=0
  [[ -f "{s3b_df_count}" ]] && n=$(<"{s3b_df_count}")
  n=$((n + 1))
  printf '%d\\n' "$n" > "{s3b_df_count}"
  if (( n == 1 )); then
    printf 'Avail\\n999999999999\\n'
  else
    printf 'Avail\\n1\\n'
  fi
  exit 0
fi
exec "{real_df}" "$@"
""")
try:
    p3b = run_cmd("--restore", s3b.name, rc=1)
finally:
    stat_s3b.unlink(missing_ok=True)
    df_s3b.unlink(missing_ok=True)
assert s3b_df_count.exists() and int(s3b_df_count.read_text(encoding="utf-8").strip()) == 2, s3b_df_count
assert "manual inspection" in p3b.stderr, p3b.stderr
assert not s3b_top.exists(), "missing destination ancestor left behind after post-claim insufficient room"
assert s3b_staged.read_text(encoding="utf-8") == "post-claim-room-payload\n"
assert (s3b / "quarantine.meta").read_text(encoding="utf-8") == s3b_meta_rec
assert not list(s3b.glob(".pending-claim.*")), list(s3b.iterdir())

# 4. Pre-claim refusal via late identity swap (passes caller check, fails inside _restore_pending_payload):
#    refuses before claim or mkdir, leaving no newly created ancestors on disk.
reset_quarantine()
s4 = base / "2026-04-07_00-00-04"
s4.mkdir(parents=True)
s4_staged = s4 / "0_PreId"
s4_staged.write_text("pre-claim-orig\n", encoding="utf-8")
s4_top = home / "defer_preid_a"
s4_orig = s4_top / "defer_preid_b" / "orig_file"
s4_aside = home / "defer_preid_aside"
s4_meta_rec = f"pending-full|0_PreId|{s4_orig}|{owner}|{file_id(s4_staged)}\n"
(s4 / "quarantine.meta").write_text(s4_meta_rec, encoding="utf-8")
s4_swapped = work / "d4_preid_swapped"
stat_s4 = stub("stat", f"""
if [[ ! -e "{s4_swapped}" && "${{1:-}}" == "-c" && "${{2:-}}" == "%d:%i:%.9W" && "${{3:-}}" == "--" && "${{4:-}}" == "{s4_staged}" ]]; then
  out=$("{real_stat}" "$@")
  touch "{s4_swapped}"
  "{real_mv}" -T -- "{s4_staged}" "{s4_aside}"
  printf 'pre-claim-tampered\\n' > "{s4_staged}"
  printf '%s\\n' "$out"
  exit 0
fi
exec "{real_stat}" "$@"
""")
try:
    p4 = run_cmd("--restore", s4.name, rc=1)
finally:
    stat_s4.unlink(missing_ok=True)
assert s4_swapped.exists() and "manual inspection" in p4.stderr, p4.stderr
assert not s4_top.exists(), "missing destination ancestor left behind after pre-claim identity refusal"
assert s4_aside.read_text(encoding="utf-8") == "pre-claim-orig\n"
assert s4_staged.read_text(encoding="utf-8") == "pre-claim-tampered\n"
assert (s4 / "quarantine.meta").read_text(encoding="utf-8") == s4_meta_rec
assert not list(s4.glob(".pending-claim.*")), list(s4.iterdir())
s4_aside.unlink()

# 5. Partial parent creation failure (second component fails mkdir):
#    first newly created component is pruned and pre-existing empty ancestor is preserved.
reset_quarantine()
s5 = base / "2026-04-07_00-00-05"
s5.mkdir(parents=True)
s5_staged = s5 / "0_MkFail"
s5_staged.write_text("mkfail-payload\n", encoding="utf-8")
s5_existing = home / "defer_existing_empty"
s5_existing.mkdir()
s5_top = s5_existing / "mkfail_a"
s5_sub = s5_top / "mkfail_b"
s5_orig = s5_sub / "orig_file"
s5_meta_rec = f"pending-full|0_MkFail|{s5_orig}|{owner}|{file_id(s5_staged)}\n"
(s5 / "quarantine.meta").write_text(s5_meta_rec, encoding="utf-8")
s5_mk_hit = work / "d5_mkfail_hit"
mkdir_s5 = stub("mkdir", f"""
if [[ "${{!#}}" == "{s5_sub}" ]]; then
  touch "{s5_mk_hit}"
  exit 1
fi
exec "{real_mkdir}" "$@"
""")
try:
    p5 = run_cmd("--restore", s5.name, rc=1)
finally:
    mkdir_s5.unlink(missing_ok=True)
assert s5_mk_hit.exists() and "manual inspection" in p5.stderr, p5.stderr
assert not s5_top.exists(), "partially created parent directory was not pruned on mkdir failure"
assert s5_existing.is_dir(), "pre-existing empty ancestor directory was unexpectedly removed"
assert s5_staged.read_text(encoding="utf-8") == "mkfail-payload\n"
assert (s5 / "quarantine.meta").read_text(encoding="utf-8") == s5_meta_rec
assert not list(s5.glob(".pending-claim.*")), list(s5.iterdir())

# 6. Failed publication (mover failure after deferred parent creation):
#    newly created empty ancestors are pruned, pre-existing empty ancestor survives, claim rolls back.
reset_quarantine()
s6 = base / "2026-04-07_00-00-06"
s6.mkdir(parents=True)
s6_staged = s6 / "0_PubFail"
s6_staged.write_text("pubfail-payload\n", encoding="utf-8")
s6_top = s5_existing / "pubfail_a"
s6_sub = s6_top / "pubfail_b"
s6_orig = s6_sub / "orig_file"
s6_meta_rec = f"pending-full|0_PubFail|{s6_orig}|{owner}|{file_id(s6_staged)}\n"
(s6 / "quarantine.meta").write_text(s6_meta_rec, encoding="utf-8")
s6_pub_hit = work / "d6_pubfail_hit"
s6_fail_body = f"""
if [[ "${{@: -2:1}}" == "{s6}/.pending-claim."* && "${{!#}}" == "{s6_orig}" ]]; then
  if [[ -d "{s6_sub}" ]]; then
    touch "{s6_pub_hit}"
  fi
  exit 1
fi
"""
mv_s6 = stub("mv", f"""
if [[ "$*" == *"--no-copy"* ]]; then
{s6_fail_body}
fi
exec "{real_mv}" "$@"
""")
py_s6 = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
{s6_fail_body}
fi
exec "{real_py}" "$@"
""")
try:
    p6 = run_cmd("--restore", s6.name, rc=1)
finally:
    mv_s6.unlink(missing_ok=True)
    py_s6.unlink(missing_ok=True)
assert s6_pub_hit.exists() and "manual inspection" in p6.stderr, p6.stderr
assert not s6_top.exists(), "newly created empty destination ancestors were not pruned after failed publication"
assert s5_existing.is_dir(), "pre-existing empty ancestor directory was unexpectedly removed"
assert s6_staged.read_text(encoding="utf-8") == "pubfail-payload\n"
assert (s6 / "quarantine.meta").read_text(encoding="utf-8") == s6_meta_rec
assert not list(s6.glob(".pending-claim.*")), list(s6.iterdir())
s5_existing.rmdir()

# 7. Destination conflict right before publication (rival file created inside newly created parent):
#    publication refuses with EEXIST, rival file survives intact, claim rolls back cleanly.
reset_quarantine()
s7 = base / "2026-04-07_00-00-07"
s7.mkdir(parents=True)
s7_staged = s7 / "0_PubConflict"
s7_staged.write_text("pubconflict-payload\n", encoding="utf-8")
s7_top = home / "defer_conflict_a"
s7_orig = s7_top / "defer_conflict_b" / "orig_file"
s7_meta_rec = f"pending-full|0_PubConflict|{s7_orig}|{owner}|{file_id(s7_staged)}\n"
(s7 / "quarantine.meta").write_text(s7_meta_rec, encoding="utf-8")
s7_rival_hit = work / "d7_rival_hit"
s7_conflict_body = f"""
if [[ ! -e "{s7_rival_hit}" && "${{@: -2:1}}" == "{s7}/.pending-claim."* && "${{!#}}" == "{s7_orig}" ]]; then
  touch "{s7_rival_hit}"
  printf 'rival-wins\\n' > "{s7_orig}"
fi
"""
mv_s7 = stub("mv", f"""
if [[ "$*" == *"--no-copy"* ]]; then
{s7_conflict_body}
fi
exec "{real_mv}" "$@"
""")
py_s7 = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
{s7_conflict_body}
fi
exec "{real_py}" "$@"
""")
try:
    p7 = run_cmd("--restore", s7.name, rc=1)
finally:
    mv_s7.unlink(missing_ok=True)
    py_s7.unlink(missing_ok=True)
assert s7_rival_hit.exists() and "manual inspection" in p7.stderr, p7.stderr
assert s7_orig.read_text(encoding="utf-8") == "rival-wins\n"
assert s7_staged.read_text(encoding="utf-8") == "pubconflict-payload\n"
assert (s7 / "quarantine.meta").read_text(encoding="utf-8") == s7_meta_rec
assert not list(s7.glob(".pending-claim.*")), list(s7.iterdir())
shutil.rmtree(s7_top)

# 8. Privileged (use_sudo=true) publication failure (--expect-src-id mismatch after deferred mkdir):
#    prunes newly created empty directories via privileged single-pass prune, keeps pending row,
#    and emits zero chown calls on newly created parents or payload.
if os.geteuid() != 0:
    reset_quarantine()
    s8 = base / "2026-04-07_00-00-08"
    s8.mkdir(parents=True)
    s8_staged = s8 / "0_PrivPubFail"
    s8_staged.write_text("priv-pub-verified\n", encoding="utf-8")
    s8_top = home / "defer_priv_a"
    s8_sub = s8_top / "defer_priv_b"
    s8_orig = s8_sub / "orig_priv"
    s8_aside = home / "defer_priv_aside"
    s8_meta_rec = f"pending-full|0_PrivPubFail|{s8_orig}|true|{uid}|{gid}|{file_id(s8_staged)}\n"
    (s8 / "quarantine.meta").write_text(s8_meta_rec, encoding="utf-8")
    s8_swapped = work / "d8_priv_swapped"
    s8_chown_log = work / "d8_priv_chown.log"
    s8_chown_log.write_text("", encoding="utf-8")
    chown_s8 = stub("chown", f"""
printf '%s|%s\\n' "$PWD" "$*" >> "{s8_chown_log}"
exec "{real_chown}" "$@"
""")
    py_s8 = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* && ! -e "{s8_swapped}" && "${{@: -2:1}}" == "{s8}/.pending-claim."* && "${{!#}}" == "{s8_orig}" ]]; then
  if [[ -d "{s8_sub}" ]]; then
    touch "{s8_swapped}"
  fi
  claim_src="${{@: -2:1}}"
  "{real_mv}" -T -- "$claim_src" "{s8_aside}"
  printf 'priv-pub-tampered\\n' > "$claim_src"
fi
exec "{real_py}" "$@"
""")
    try:
        p8 = run_cmd("--restore", s8.name, rc=1)
    finally:
        py_s8.unlink(missing_ok=True)
        chown_s8.unlink(missing_ok=True)
    assert s8_swapped.exists() and "manual inspection" in p8.stderr, p8.stderr
    assert not s8_top.exists(), "privileged newly created destination ancestors were not pruned after failed publication"
    assert s8_chown_log.read_text(encoding="utf-8") == "", s8_chown_log.read_text(encoding="utf-8")
    assert s8_aside.read_text(encoding="utf-8") == "priv-pub-verified\n"
    assert s8_staged.read_text(encoding="utf-8") == "priv-pub-tampered\n"
    assert (s8 / "quarantine.meta").read_text(encoding="utf-8") == s8_meta_rec
    assert not list(s8.glob(".pending-claim.*")), list(s8.iterdir())
    s8_aside.unlink()

    # 8b. Privileged legacy pending-aged (no manifest) publication failure after deferred mkdir:
    #     prunes newly created empty parents, keeps pending row, and emits zero chown calls.
    reset_quarantine()
    s8b = base / "2026-04-07_00-00-88"
    s8b_staged = s8b / "0_PrivAgedFail"
    (s8b_staged / "sub").mkdir(parents=True)
    (s8b_staged / "sub" / "leaf.txt").write_text("priv-aged-verified\n", encoding="utf-8")
    s8b_top = home / "defer_priv_aged_fail_a"
    s8b_sub = s8b_top / "defer_priv_aged_fail_b"
    s8b_orig = s8b_sub / "orig_priv_aged"
    s8b_meta_rec = f"pending-aged|0_PrivAgedFail|{s8b_orig}|true|{uid}|{gid}|{file_id(s8b_staged)}/{aged_leaf_id(s8b_staged)}\n"
    (s8b / "quarantine.meta").write_text(s8b_meta_rec, encoding="utf-8")
    s8b_hit = work / "d8b_priv_aged_hit"
    s8b_chown_log = work / "d8b_priv_aged_chown.log"
    s8b_chown_log.write_text("", encoding="utf-8")
    chown_s8b = stub("chown", f"""
printf '%s|%s\\n' "$PWD" "$*" >> "{s8b_chown_log}"
exec "{real_chown}" "$@"
""")
    py_s8b = stub("python3", f"""
if [[ "$*" == *"# payload-move-noreplace"* && ! -e "{s8b_hit}" && "${{@: -2:1}}" == "{s8b}/.pending-claim."* && "${{!#}}" == "{s8b_orig}" ]]; then
  if [[ -d "{s8b_sub}" ]]; then
    touch "{s8b_hit}"
  fi
  exit 1
fi
exec "{real_py}" "$@"
""")
    try:
        p8b = run_cmd("--restore", s8b.name, rc=1)
    finally:
        py_s8b.unlink(missing_ok=True)
        chown_s8b.unlink(missing_ok=True)
    assert s8b_hit.exists() and "manual inspection" in p8b.stderr, p8b.stderr
    assert not s8b_top.exists(), "privileged legacy pending-aged parents were not pruned after failed publication"
    assert s8b_chown_log.read_text(encoding="utf-8") == "", s8b_chown_log.read_text(encoding="utf-8")
    assert (s8b_staged / "sub" / "leaf.txt").read_text(encoding="utf-8") == "priv-aged-verified\n"
    assert (s8b / "quarantine.meta").read_text(encoding="utf-8") == s8b_meta_rec
    assert not list(s8b.glob(".pending-claim.*")), list(s8b.iterdir())

# 9. Positive control: valid pending-full, legacy pending-aged, and privileged pending-full /
#    legacy pending-aged restores with missing destination parent directories create them (0700),
#    publish cleanly, and for privileged records chown every newly created parent deepest-first
#    after payload chown while leaving pre-existing ancestors untouched.
reset_quarantine()
s9 = base / "2026-04-07_00-00-09"
s9_aged = s9 / "1_AgedOk"
(s9_aged / "sub").mkdir(parents=True)
s9_full = s9 / "0_FullOk"
s9_full.write_text("ok-full-missing-parent\n", encoding="utf-8")
(s9_aged / "sub" / "item.txt").write_text("ok-aged-missing-parent\n", encoding="utf-8")
s9_full_orig = home / "defer_ok_full_a" / "defer_ok_full_b" / "orig_file"
s9_aged_orig = home / "defer_ok_aged_a" / "defer_ok_aged_b" / "orig_dir"
s9_rows = [
    f"pending-full|0_FullOk|{s9_full_orig}|{owner}|{file_id(s9_full)}\n",
    f"pending-aged|1_AgedOk|{s9_aged_orig}|{owner}|{file_id(s9_aged)}/{aged_leaf_id(s9_aged)}\n",
]
s9_priv_orig = home / "defer_ok_priv_a" / "defer_ok_priv_b" / "orig_priv"
s9_priv_exist = home / "defer_ok_priv_exist"
s9_priv_aged_orig = s9_priv_exist / "defer_ok_pa_a" / "defer_ok_pa_b" / "orig_priv_aged"
s9_chown_log = work / "d9_priv_chown.log"
s9_chown_log.write_text("", encoding="utf-8")
chown_s9 = None
if os.geteuid() != 0:
    s9_priv_exist.mkdir(parents=True, exist_ok=True)
    s9_priv = s9 / "2_PrivOk"
    s9_priv.write_text("ok-priv-missing-parent\n", encoding="utf-8")
    s9_rows.append(f"pending-full|2_PrivOk|{s9_priv_orig}|true|{uid}|{gid}|{file_id(s9_priv)}\n")
    s9_priv_aged = s9 / "3_PrivAgedOk"
    (s9_priv_aged / "sub").mkdir(parents=True)
    (s9_priv_aged / "sub" / "leaf.txt").write_text("ok-priv-aged-missing-parent\n", encoding="utf-8")
    s9_rows.append(
        f"pending-aged|3_PrivAgedOk|{s9_priv_aged_orig}|true|{uid}|{gid}|"
        f"{file_id(s9_priv_aged)}/{aged_leaf_id(s9_priv_aged)}\n"
    )
    chown_s9 = stub("chown", f"""
printf '%s|%s\\n' "$PWD" "$*" >> "{s9_chown_log}"
exec "{real_chown}" "$@"
""")
(s9 / "quarantine.meta").write_text("".join(s9_rows), encoding="utf-8")
try:
    run_cmd("--restore", s9.name, rc=0)
finally:
    if chown_s9 is not None:
        chown_s9.unlink(missing_ok=True)
assert s9_full_orig.read_text(encoding="utf-8") == "ok-full-missing-parent\n"
assert (s9_aged_orig / "sub" / "item.txt").read_text(encoding="utf-8") == "ok-aged-missing-parent\n"
assert (s9_full_orig.parent.stat().st_mode & 0o777) == 0o700
assert (s9_aged_orig.parent.stat().st_mode & 0o777) == 0o700
if os.geteuid() != 0:
    assert s9_priv_orig.read_text(encoding="utf-8") == "ok-priv-missing-parent\n"
    assert (s9_priv_orig.parent.stat().st_mode & 0o777) == 0o700
    assert (s9_priv_orig.parent.parent.stat().st_mode & 0o777) == 0o700
    assert (s9_priv_aged_orig / "sub" / "leaf.txt").read_text(encoding="utf-8") == "ok-priv-aged-missing-parent\n"
    assert (s9_priv_aged_orig.parent.stat().st_mode & 0o777) == 0o700
    assert (s9_priv_aged_orig.parent.parent.stat().st_mode & 0o777) == 0o700
    entries = []
    for raw in s9_chown_log.read_text(encoding="utf-8").splitlines():
        cwd, args = raw.split("|", 1)
        toks = args.split()
        assert toks[0] == "-h", raw
        target = toks[-1]
        resolved = os.path.normpath(os.path.join(cwd, target)) if not os.path.isabs(target) else os.path.normpath(target)
        entries.append((resolved, args))
    paths = [p for p, _ in entries]
    for untouched in (str(home), str(s9_priv_exist)):
        assert os.path.normpath(untouched) not in paths, (untouched, entries)
    # Privileged pending-full: payload chown before defer_ok_priv_b before defer_ok_priv_a.
    pf_pay = paths.index(os.path.normpath(str(s9_priv_orig)))
    pf_b = paths.index(os.path.normpath(str(s9_priv_orig.parent)))
    pf_a = paths.index(os.path.normpath(str(s9_priv_orig.parent.parent)))
    assert pf_pay < pf_b < pf_a, (pf_pay, pf_b, pf_a, entries)
    assert entries[pf_b][1] == f"-h {uid}:{gid} -- {s9_priv_orig.parent}", entries[pf_b]
    assert entries[pf_a][1] == f"-h {uid}:{gid} -- {s9_priv_orig.parent.parent}", entries[pf_a]
    # Privileged legacy pending-aged: payload tree chowned before defer_ok_pa_b before defer_ok_pa_a.
    pa_leaf = paths.index(os.path.normpath(str(s9_priv_aged_orig / "sub" / "leaf.txt")))
    pa_sub = paths.index(os.path.normpath(str(s9_priv_aged_orig / "sub")))
    pa_root = paths.index(os.path.normpath(str(s9_priv_aged_orig)))
    pa_b = paths.index(os.path.normpath(str(s9_priv_aged_orig.parent)))
    pa_a = paths.index(os.path.normpath(str(s9_priv_aged_orig.parent.parent)))
    assert pa_leaf < pa_sub < pa_root < pa_b < pa_a, (pa_leaf, pa_sub, pa_root, pa_b, pa_a, entries)
    assert entries[pa_b][1] == f"-h {uid}:{gid} -- {s9_priv_aged_orig.parent}", entries[pa_b]
    assert entries[pa_a][1] == f"-h {uid}:{gid} -- {s9_priv_aged_orig.parent.parent}", entries[pa_a]
assert not s9.exists() and not base.exists()
PENDING_DEFER_MKDIR_PY
  echo -e "${RED}FAIL: Pending Restore Defers Destination Parent Creation Until Verified failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: pending restore defers destination parent creation until claimed identity is verified and prunes newly created empty parents on failure.${NC}"

echo -e "\n${BOLD}Test Case: Aged Quarantine Retires Empty Staging When Zero Files Move${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$MOCK_HOME" "$TEST_ENV_DIR" "$OUTSIDE_DIR" <<'AGED_ZERO_MOVED_PY'; then
import json
import os
import shutil
import stat
import subprocess
import sys
from pathlib import Path

cleaner, home, work, outside = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4])
base = home / ".cache/linux-cleaner/quarantine"
real_mv = shutil.which("mv")
real_py = sys.executable
real_sync = shutil.which("sync")
real_find = shutil.which("find")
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

def make_aged_target(dirname, files):
    root = home / dirname
    if root.exists():
        shutil.rmtree(root)
    root.mkdir(parents=True)
    for rel, content in files.items():
        p = root / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(content, encoding="utf-8")
        os.utime(p, (1, 1))
    return root

# 1. Privileged aged hard-link refusal (mv_rc=16) when the target's sole old
#    file has 2 hard links: target fails (exit 1), source and outside canary
#    stay untouched, empty nested staging dir and .aged-manifest.* sidecar are
#    retired, and no pending-aged|...|manual row or corruption remains.
if os.geteuid() != 0:
    reset_quarantine()
    canary = outside / "aged_hl_only_canary"
    canary.unlink(missing_ok=True)
    canary.write_text("shared-aged-only\n", encoding="utf-8")
    os.utime(canary, (1, 1))
    canary.chmod(0o4755)
    canary_st = canary.stat()
    hl_dir = home / "aged_priv_hl_only"
    if hl_dir.exists():
        shutil.rmtree(hl_dir)
    (hl_dir / "sub/deep").mkdir(parents=True)
    hl_file = hl_dir / "sub/deep/shared.txt"
    os.link(canary, hl_file)
    hl_dir.chmod(0)
    hl_cfg = work / "aged_priv_hl_only.conf"
    hl_cfg.write_text(f"safe|Priv Hardlink Only|{hl_dir}|sole old file has 2 hard links|5||\n", encoding="utf-8")
    try:
        p_hl = run_cmd("--config", str(hl_cfg), "--clean", "--trash", "--force", rc=1,
                       extra_env={"MOCK_SUDO_UNLOCK_PATH": str(hl_dir)})
    finally:
        hl_dir.chmod(0o700)
    assert "hard link" in p_hl.stderr and "manual inspection" not in p_hl.stderr, p_hl.stderr
    assert os.path.samefile(hl_file, canary)
    c_after = canary.stat()
    assert (c_after.st_uid, c_after.st_gid, stat.S_IMODE(c_after.st_mode)) == (
        canary_st.st_uid, canary_st.st_gid, stat.S_IMODE(canary_st.st_mode)
    ), (canary_st, c_after)
    sess_hl, = base.iterdir()
    assert not (sess_hl / "0_Priv_Hardlink_Only").exists() and not (sess_hl / "0_Priv_Hardlink_Only").is_symlink()
    assert not (sess_hl / ".aged-manifest.0_Priv_Hardlink_Only").exists()
    assert [p.name for p in sess_hl.iterdir()] == ["quarantine.meta"], list(sess_hl.iterdir())
    assert (sess_hl / "quarantine.meta").read_text(encoding="utf-8") == ""
    ls_hl = json.loads(run_cmd("--list-sessions", "--json").stdout)
    assert ls_hl["corrupted_count"] == 0, ls_hl
    assert ls_hl["sessions"][0]["healthy"] is True, ls_hl
    assert ls_hl["sessions"][0]["unrecorded_entry_count"] == 0, ls_hl
    assert ls_hl["sessions"][0]["problem_record_count"] == 0, ls_hl
    canary.unlink(missing_ok=True)

# 2. Unprivileged aged target whose sole old file refreshes AFTER staging
#    (hits match != 1 inside the unprivileged aged loop): retires empty staging,
#    drops pending-aged, unlinks .aged-manifest.*, skips cleanly with exit 0,
#    and leaves a healthy session.
reset_quarantine()
ref_u_dir = make_aged_target("aged_unpriv_refresh", {"sub/deep/refresh.txt": "still-fresh-now\n"})
ref_u_file = ref_u_dir / "sub/deep/refresh.txt"
ref_u_cfg = work / "aged_unpriv_refresh.conf"
ref_u_cfg.write_text(f"safe|Unpriv Refresh|{ref_u_dir}|refreshes after staging|5||\n", encoding="utf-8")
ref_u_flag = work / "aged_unpriv_refresh.flag"
ref_u_flag.unlink(missing_ok=True)
sync_ref_u = stub("sync", f"""
"{real_sync}" "$@" || exit $?
if [[ "${{!#}}" == */quarantine.meta && ! -e "{ref_u_flag}" ]]; then
  : > "{ref_u_flag}"
  touch -- "{ref_u_file}"
fi
""")
try:
    p_ref_u = run_cmd("--config", str(ref_u_cfg), "--clean", "--trash", "--force", "--no-sudo", rc=0)
finally:
    sync_ref_u.unlink(missing_ok=True)
assert ref_u_flag.exists(), "expected sync hook to refresh file after staging"
assert "no queued files still match." in p_ref_u.stdout, p_ref_u.stdout
assert "manual inspection" not in p_ref_u.stderr and "Failed to move" not in p_ref_u.stderr, p_ref_u.stderr
assert ref_u_file.read_text(encoding="utf-8") == "still-fresh-now\n"
sess_ru, = base.iterdir()
assert not (sess_ru / "0_Unpriv_Refresh").exists() and not (sess_ru / "0_Unpriv_Refresh").is_symlink()
assert not (sess_ru / ".aged-manifest.0_Unpriv_Refresh").exists()
assert [p.name for p in sess_ru.iterdir()] == ["quarantine.meta"], list(sess_ru.iterdir())
assert (sess_ru / "quarantine.meta").read_text(encoding="utf-8") == ""
ls_ru = json.loads(run_cmd("--list-sessions", "--json").stdout)
assert ls_ru["corrupted_count"] == 0, ls_ru
assert ls_ru["sessions"][0]["healthy"] is True, ls_ru
assert ls_ru["sessions"][0]["unrecorded_entry_count"] == 0, ls_ru
assert ls_ru["sessions"][0]["problem_record_count"] == 0, ls_ru

# 3. Privileged aged target whose sole old file refreshes AFTER staging
#    (mv_rc=17): retires empty nested staging, drops pending-aged, unlinks
#    .aged-manifest.*, skips cleanly with exit 0, and leaves a healthy session.
if os.geteuid() != 0:
    reset_quarantine()
    ref_p_dir = make_aged_target("aged_priv_refresh", {"sub/deep/refresh.txt": "priv-fresh-now\n"})
    ref_p_file = ref_p_dir / "sub/deep/refresh.txt"
    ref_p_dir.chmod(0)
    ref_p_cfg = work / "aged_priv_refresh.conf"
    ref_p_cfg.write_text(f"safe|Priv Refresh|{ref_p_dir}|priv refreshes after staging|5||\n", encoding="utf-8")
    ref_p_flag = work / "aged_priv_refresh.flag"
    ref_p_flag.unlink(missing_ok=True)
    sync_ref_p = stub("sync", f"""
"{real_sync}" "$@" || exit $?
if [[ "${{!#}}" == */quarantine.meta && ! -e "{ref_p_flag}" ]]; then
  : > "{ref_p_flag}"
  touch -- "{ref_p_file}"
fi
""")
    try:
        p_ref_p = run_cmd("--config", str(ref_p_cfg), "--clean", "--trash", "--force", rc=0,
                          extra_env={"MOCK_SUDO_UNLOCK_PATH": str(ref_p_dir)})
    finally:
        sync_ref_p.unlink(missing_ok=True)
        ref_p_dir.chmod(0o700)
    assert ref_p_flag.exists(), "expected sync hook to refresh privileged file after staging"
    assert "no queued files still match." in p_ref_p.stdout, p_ref_p.stdout
    assert "manual inspection" not in p_ref_p.stderr and "Failed to move" not in p_ref_p.stderr, p_ref_p.stderr
    assert ref_p_file.read_text(encoding="utf-8") == "priv-fresh-now\n"
    sess_rp, = base.iterdir()
    assert not (sess_rp / "0_Priv_Refresh").exists() and not (sess_rp / "0_Priv_Refresh").is_symlink()
    assert not (sess_rp / ".aged-manifest.0_Priv_Refresh").exists()
    assert [p.name for p in sess_rp.iterdir()] == ["quarantine.meta"], list(sess_rp.iterdir())
    assert (sess_rp / "quarantine.meta").read_text(encoding="utf-8") == ""
    ls_rp = json.loads(run_cmd("--list-sessions", "--json").stdout)
    assert ls_rp["corrupted_count"] == 0 and ls_rp["sessions"][0]["healthy"] is True, ls_rp
    assert ls_rp["sessions"][0]["unrecorded_entry_count"] == 0, ls_rp

# 4. Pre-write stage_quarantine_mapping failure (stage-meta exit 2 on read-only
#    quarantine.meta) removes empty aged staging and sidecar (zero unrecorded
#    entries), while post-write sync failure retains staged artifacts alongside
#    the appended row.
if os.geteuid() != 0:
    reset_quarantine()
    ok0_dir = home / "aged_pw15_ok0"
    if ok0_dir.exists():
        shutil.rmtree(ok0_dir)
    ok0_dir.mkdir(parents=True)
    (ok0_dir / "item.txt").write_text("ok0-payload\n", encoding="utf-8")
    pw_aged_dir = make_aged_target("aged_pw15_aged1", {"sub/old.txt": "stay-in-place\n"})
    cfg_pw15 = work / "aged_pw15.conf"
    cfg_pw15.write_text(
        f"safe|Ok Zero|{ok0_dir}|records meta then chmods it read-only|0||\n"
        f"safe|Aged Prewrite|{pw_aged_dir}|pre-write stage-meta exit 2|5||\n",
        encoding="utf-8",
    )
    hook_pw15 = f"""
if [[ $# -ge 2 && "${{@: -2:1}}" == "{ok0_dir}" ]]; then
  dest="${{!#}}"
  chmod u-w "${{dest%/*}}/quarantine.meta"
fi
"""
    mv_pw15 = stub("mv", f"""
"{real_mv}" "$@" || exit $?
if [[ "$*" == *"--no-copy"* ]]; then
{hook_pw15}
fi
""")
    py_pw15 = stub("python3", f"""
"{real_py}" "$@" || exit $?
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
{hook_pw15}
fi
""")
    try:
        run_cmd("--config", str(cfg_pw15), "--clean", "--trash", "--force", "--no-sudo", rc=1)
    finally:
        mv_pw15.unlink(missing_ok=True)
        py_pw15.unlink(missing_ok=True)
    sess_pw15, = base.iterdir()
    assert (pw_aged_dir / "sub/old.txt").read_text(encoding="utf-8") == "stay-in-place\n"
    assert not (sess_pw15 / "1_Aged_Prewrite").exists() and not (sess_pw15 / "1_Aged_Prewrite").is_symlink()
    assert not (sess_pw15 / ".aged-manifest.1_Aged_Prewrite").exists()
    ls_pw15 = json.loads(run_cmd("--list-sessions", "--json").stdout)
    assert ls_pw15["corrupted_count"] == 0, ls_pw15
    assert ls_pw15["sessions"][0]["unrecorded_entry_count"] == 0, ls_pw15
    assert ls_pw15["sessions"][0]["healthy"] is True, ls_pw15
    run_cmd("--restore", sess_pw15.name, rc=0)
    assert (ok0_dir / "item.txt").read_text(encoding="utf-8") == "ok0-payload\n"
    assert not base.exists()

# 5. Privileged shell-fallback post-move pin mismatch exits 14 (not 10),
#    marking aged_move_attempted=true so the moved file and pending-aged row
#    are preserved for manual inspection instead of retired.
if os.geteuid() != 0:
    reset_quarantine()
    pp_dir = make_aged_target("aged_priv_postpin", {"sub/moved.txt": "postpin-bytes\n"})
    pp_dir.chmod(0)
    pp_cfg = work / "aged_priv_postpin.conf"
    pp_cfg.write_text(f"safe|Priv PostPin|{pp_dir}|post-move pin mismatch exit 14|5||\n", encoding="utf-8")
    no_py_dir = work / "aged_postpin_nopy_bin"
    if no_py_dir.exists():
        shutil.rmtree(no_py_dir)
    no_py_dir.mkdir(parents=True)
    for tool in ("sh", "bash", "cp", "rm", "rmdir", "unlink", "stat", "mktemp", "find",
                 "chmod", "chown", "realpath", "awk", "test", "env", "mkdir", "grep", "sort",
                 "sha256sum", "du", "df", "cat", "cmp", "readlink", "dirname", "basename", "tr", "cut", "sync"):
        tpath = shutil.which(tool)
        if tpath:
            (no_py_dir / tool).symlink_to(tpath)
    pp_flag = work / "aged_priv_postpin.swapped"
    pp_sess_file = work / "aged_priv_postpin.sess"
    pp_flag.unlink(missing_ok=True)
    pp_sess_file.unlink(missing_ok=True)
    mv_nopy = no_py_dir / "mv"
    mv_nopy.write_text(f"""#!/usr/bin/env bash
set -eu
"{real_mv}" "$@" || exit $?
if [[ "$*" == *"--no-copy"* && ! -e "{pp_flag}" && "${{@: -2:1}}" == "{pp_dir}/sub/moved.txt" ]]; then
  : > "{pp_flag}"
  dest="${{!#}}"
  sess="${{dest%/0_Priv_PostPin/sub/moved.txt}}"
  printf '%s' "$sess" > "{pp_sess_file}"
  "{real_mv}" -T -- "$sess" "${{sess}}.aside"
  mkdir -m 700 -p -- "$sess/0_Priv_PostPin/sub"
fi
""", encoding="utf-8")
    mv_nopy.chmod(0o755)
    sudo_path = work / "bin" / "sudo"
    orig_sudo = sudo_path.read_text(encoding="utf-8")
    stub("sudo", f"""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -n|-v) exit 0 ;;
    *) break ;;
  esac
done
if [[ -n "${{MOCK_SUDO_UNLOCK_PATH:-}}" && "${{1:-}}" == "find" ]]; then
  chmod u+rwx "$MOCK_SUDO_UNLOCK_PATH"
fi
export PATH="{no_py_dir}"
exec "$@"
""")
    try:
        p_pp = run_cmd("--config", str(pp_cfg), "--clean", "--trash", "--force", rc=1,
                       extra_env={"MOCK_SUDO_UNLOCK_PATH": str(pp_dir)})
    finally:
        sudo_path.write_text(orig_sudo, encoding="utf-8")
        sudo_path.chmod(0o755)
        pp_dir.chmod(0o700)
        shutil.rmtree(no_py_dir, ignore_errors=True)
    assert pp_flag.exists(), ("expected post-move pin swap to fire", p_pp.stderr)
    assert "manual inspection" in p_pp.stderr and "has a symlink or non-directory component" not in p_pp.stderr, p_pp.stderr
    pp_sess = Path(pp_sess_file.read_text(encoding="utf-8"))
    aside_sess = Path(f"{pp_sess}.aside")
    assert (aside_sess / "0_Priv_PostPin/sub/moved.txt").read_text(encoding="utf-8") == "postpin-bytes\n"
    assert (aside_sess / ".aged-manifest.0_Priv_PostPin").is_file()
    meta_pp = (aside_sess / "quarantine.meta").read_text(encoding="utf-8")
    assert meta_pp.startswith("pending-aged|0_Priv_PostPin|"), meta_pp

# 6. Aged quarantine target whose eligible file vanishes between analysis and
#    the cleanup loop's find skips cleanly with zero accounted bytes, no
#    outcome=success log entry, and a healthy empty session.
reset_quarantine()
van_dir = make_aged_target("aged_vanish_prefind", {"sub/old.bin": "x" * 65536})
van_file = van_dir / "sub/old.bin"
van_cfg = work / "aged_vanish_prefind.conf"
van_cfg.write_text(f"safe|Aged Vanish PreFind|{van_dir}|vanishes before cleanup find|5||\n", encoding="utf-8")
van_log = home / "aged_vanish_prefind.log"
van_log.unlink(missing_ok=True)
van_flag = work / "aged_vanish_prefind.flag"
van_flag.unlink(missing_ok=True)
find_van = stub("find", f"""
if [[ "${{1:-}}" == "{van_dir}" && "$*" == *"-xdev"* && "$*" == *"-print0"* && ! -e "{van_flag}" ]]; then
  : > "{van_flag}"
  rm -f -- "{van_file}"
fi
exec "{real_find}" "$@"
""")
try:
    p_van = run_cmd("--config", str(van_cfg), "--clean", "--trash", "--force", "--no-sudo", "--log", str(van_log), rc=0)
finally:
    find_van.unlink(missing_ok=True)
assert van_flag.exists(), "expected find hook to remove aged file before cleanup find"
assert "[SKIP] Aged Vanish PreFind: no queued files still match." in p_van.stdout, p_van.stdout
assert "Result: cleaned=0 skipped=1 failed=0 " in p_van.stdout, p_van.stdout
assert "Reclaimed: quarantined=0 B permanent=0 B" in p_van.stdout, p_van.stdout
assert "Accounted bytes: quarantined=0 permanent=0" in p_van.stdout, p_van.stdout
assert "Undo: cleaner --restore" not in p_van.stdout, p_van.stdout
assert "Failed to move" not in p_van.stderr and "manual inspection" not in p_van.stderr, p_van.stderr
van_log_text = van_log.read_text(encoding="utf-8") if van_log.exists() else ""
assert "outcome=success" not in van_log_text and van_log_text == "", van_log_text
sess_van, = base.iterdir()
assert list(sess_van.iterdir()) == [], list(sess_van.iterdir())
ls_van = json.loads(run_cmd("--list-sessions", "--json").stdout)
assert ls_van["corrupted_count"] == 0, ls_van
assert ls_van["sessions"][0]["healthy"] is True, ls_van
assert ls_van["sessions"][0]["unrecorded_entry_count"] == 0, ls_van
assert ls_van["sessions"][0]["problem_record_count"] == 0, ls_van
assert ls_van["sessions"][0]["targets"] == [], ls_van

# 7. Aged quarantine target whose eligible file refreshes (becomes newer) before
#    the cleanup loop's find skips cleanly, preserves the file, credits 0 bytes,
#    writes no outcome=success log entry, and leaves a healthy session.
reset_quarantine()
ref0_dir = make_aged_target("aged_refresh_prefind", {"sub/old.bin": "r" * 65536})
ref0_file = ref0_dir / "sub/old.bin"
ref0_cfg = work / "aged_refresh_prefind.conf"
ref0_cfg.write_text(f"safe|Aged Refresh PreFind|{ref0_dir}|refreshes before cleanup find|5||\n", encoding="utf-8")
ref0_log = home / "aged_refresh_prefind.log"
ref0_log.unlink(missing_ok=True)
ref0_flag = work / "aged_refresh_prefind.flag"
ref0_flag.unlink(missing_ok=True)
find_ref0 = stub("find", f"""
if [[ "${{1:-}}" == "{ref0_dir}" && "$*" == *"-xdev"* && "$*" == *"-print0"* && ! -e "{ref0_flag}" ]]; then
  : > "{ref0_flag}"
  touch -- "{ref0_file}"
fi
exec "{real_find}" "$@"
""")
try:
    p_ref0 = run_cmd("--config", str(ref0_cfg), "--clean", "--trash", "--force", "--no-sudo", "--log", str(ref0_log), rc=0)
finally:
    find_ref0.unlink(missing_ok=True)
assert ref0_flag.exists(), "expected find hook to refresh aged file before cleanup find"
assert "[SKIP] Aged Refresh PreFind: no queued files still match." in p_ref0.stdout, p_ref0.stdout
assert "Result: cleaned=0 skipped=1 failed=0 " in p_ref0.stdout, p_ref0.stdout
assert "Accounted bytes: quarantined=0 permanent=0" in p_ref0.stdout, p_ref0.stdout
assert "Undo: cleaner --restore" not in p_ref0.stdout, p_ref0.stdout
assert "Failed to move" not in p_ref0.stderr and "manual inspection" not in p_ref0.stderr, p_ref0.stderr
assert ref0_file.read_text(encoding="utf-8") == "r" * 65536
ref0_log_text = ref0_log.read_text(encoding="utf-8") if ref0_log.exists() else ""
assert "outcome=success" not in ref0_log_text and ref0_log_text == "", ref0_log_text
sess_ref0, = base.iterdir()
assert list(sess_ref0.iterdir()) == [], list(sess_ref0.iterdir())
ls_ref0 = json.loads(run_cmd("--list-sessions", "--json").stdout)
assert ls_ref0["corrupted_count"] == 0, ls_ref0
assert ls_ref0["sessions"][0]["healthy"] is True, ls_ref0
assert ls_ref0["sessions"][0]["unrecorded_entry_count"] == 0, ls_ref0
assert ls_ref0["sessions"][0]["problem_record_count"] == 0, ls_ref0
assert ls_ref0["sessions"][0]["targets"] == [], ls_ref0

# 8. Excluded quarantine target (age=0 with --exclude) whose sole eligible file
#    vanishes before the cleanup loop's find skips cleanly with zero bytes, no
#    outcome=success log entry, untouched excluded sibling, and healthy session.
reset_quarantine()
exc_dir = make_aged_target("excl_vanish_prefind", {"sub/keep.keep": "keep-me\n", "sub/gone.tmp": "e" * 65536})
exc_keep = exc_dir / "sub/keep.keep"
exc_gone = exc_dir / "sub/gone.tmp"
exc_cfg = work / "excl_vanish_prefind.conf"
exc_cfg.write_text(f"safe|Excluded Vanish PreFind|{exc_dir}|excluded target vanishes before find|0||\n", encoding="utf-8")
exc_log = home / "excl_vanish_prefind.log"
exc_log.unlink(missing_ok=True)
exc_flag = work / "excl_vanish_prefind.flag"
exc_flag.unlink(missing_ok=True)
find_exc = stub("find", f"""
if [[ "${{1:-}}" == "{exc_dir}" && "$*" == *"-xdev"* && "$*" == *"-print0"* && ! -e "{exc_flag}" ]]; then
  : > "{exc_flag}"
  rm -f -- "{exc_gone}"
fi
exec "{real_find}" "$@"
""")
try:
    p_exc = run_cmd("--config", str(exc_cfg), "--exclude", "*.keep", "--clean", "--trash", "--force", "--no-sudo",
                    "--log", str(exc_log), rc=0)
finally:
    find_exc.unlink(missing_ok=True)
assert exc_flag.exists(), "expected find hook to remove eligible file in excluded target"
assert "[SKIP] Excluded Vanish PreFind: no queued files still match." in p_exc.stdout, p_exc.stdout
assert "Result: cleaned=0 skipped=1 failed=0 " in p_exc.stdout, p_exc.stdout
assert "Accounted bytes: quarantined=0 permanent=0" in p_exc.stdout, p_exc.stdout
assert "Undo: cleaner --restore" not in p_exc.stdout, p_exc.stdout
assert exc_keep.read_text(encoding="utf-8") == "keep-me\n"
exc_log_text = exc_log.read_text(encoding="utf-8") if exc_log.exists() else ""
assert "outcome=success" not in exc_log_text and exc_log_text == "", exc_log_text
sess_exc, = base.iterdir()
assert list(sess_exc.iterdir()) == [], list(sess_exc.iterdir())
ls_exc = json.loads(run_cmd("--list-sessions", "--json").stdout)
assert ls_exc["corrupted_count"] == 0, ls_exc
assert ls_exc["sessions"][0]["healthy"] is True, ls_exc
assert ls_exc["sessions"][0]["unrecorded_entry_count"] == 0, ls_exc
assert ls_exc["sessions"][0]["problem_record_count"] == 0, ls_exc
assert ls_exc["sessions"][0]["targets"] == [], ls_exc

# 9. Negative control: when the cleanup loop's find exits non-zero after
#    emitting zero records, the target still fails (not skipped), credits 0
#    bytes, leaves the source intact, and logs outcome=failed.
reset_quarantine()
ferr_dir = make_aged_target("aged_find_err", {"sub/old.bin": "f" * 65536})
ferr_file = ferr_dir / "sub/old.bin"
ferr_cfg = work / "aged_find_err.conf"
ferr_cfg.write_text(f"safe|Aged Find Error|{ferr_dir}|find fails in cleanup loop|5||\n", encoding="utf-8")
ferr_log = home / "aged_find_err.log"
ferr_log.unlink(missing_ok=True)
ferr_flag = work / "aged_find_err.flag"
ferr_flag.unlink(missing_ok=True)
find_err = stub("find", f"""
if [[ "${{1:-}}" == "{ferr_dir}" && "$*" == *"-xdev"* && "$*" == *"-print0"* && ! -e "{ferr_flag}" ]]; then
  : > "{ferr_flag}"
  echo "find: simulated read error" >&2
  exit 1
fi
exec "{real_find}" "$@"
""")
try:
    p_ferr = run_cmd("--config", str(ferr_cfg), "--clean", "--trash", "--force", "--no-sudo", "--log", str(ferr_log), rc=1)
finally:
    find_err.unlink(missing_ok=True)
assert ferr_flag.exists(), "expected find error hook to fire"
assert "no queued files still match." not in p_ferr.stdout, p_ferr.stdout
assert "Result: cleaned=0 skipped=0 failed=1 " in p_ferr.stdout, p_ferr.stdout
assert "Accounted bytes: quarantined=0 permanent=0" in p_ferr.stdout, p_ferr.stdout
assert "Failed to move" in p_ferr.stderr, p_ferr.stderr
assert ferr_file.read_text(encoding="utf-8") == "f" * 65536
ferr_log_text = ferr_log.read_text(encoding="utf-8") if ferr_log.exists() else ""
assert "outcome=failed" in ferr_log_text and "outcome=success" not in ferr_log_text, ferr_log_text
ls_ferr = json.loads(run_cmd("--list-sessions", "--json").stdout)
assert ls_ferr["corrupted_count"] == 0 and ls_ferr["sessions"][0]["healthy"] is True, ls_ferr
AGED_ZERO_MOVED_PY
  echo -e "${RED}FAIL: Aged Quarantine Retires Empty Staging When Zero Files Move failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: zero-moved aged targets retire empty staging, drop pending-aged mappings, and clean up pre-write metadata failures.${NC}"

echo -e "\n${BOLD}Test Case: Restore Mountinfo Parsers Decode Escapes Literally And Validate Separators${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'RESTORE_MOUNTINFO_PY'; then
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

cleaner = Path(sys.argv[1]).read_text(encoding="utf-8")
work = Path(sys.argv[2]) / "restore_mountinfo_check"
work.mkdir(parents=True)
mock_mountinfo = work / "mountinfo"
root = work / "tree"
root.mkdir()

def extract_func(name: str) -> str:
    m = re.search(rf"^{re.escape(name)}\(\) \{{.*?\n\}}$", cleaner, re.M | re.S)
    assert m is not None, f"missing function {name}"
    return m.group(0)

m_py = re.search(
    r"^readonly _PAYLOAD_MOVE_PY='.*?^unset _payload_move_py_build$",
    cleaner,
    re.M | re.S,
)
assert m_py is not None, "missing _PAYLOAD_MOVE_PY block"
py_block = m_py.group(0)

fn_local = extract_func("_mountinfo_paths_clean_local")
fn_prune = extract_func("_prune_pending_leaf_dirs")
fn_pub = extract_func("_restore_pending_aged_publish_privileged")
for label, body in (("local", fn_local), ("prune", fn_prune), ("pub", fn_pub)):
    assert "/proc/self/mountinfo" in body, f"{label} missing /proc/self/mountinfo"

harness = work / "harness.sh"
harness.write_text(
    "\n".join([
        "set -euo pipefail",
        'with_sudo() { shift; "$@"; }',
        "restore_ancestor_conflict() { return 1; }",
        "_quarantine_path_in_pinned_session() { return 1; }",
        "_sudo_has_python3() { return 0; }",
        py_block,
        fn_local.replace("/proc/self/mountinfo", str(mock_mountinfo)),
        fn_prune.replace("/proc/self/mountinfo", str(mock_mountinfo)),
        fn_pub.replace("/proc/self/mountinfo", str(mock_mountinfo)),
        "",
    ]),
    encoding="utf-8",
)

def enc_mount(path: str) -> str:
    return (
        path.replace("\\", "\\134")
        .replace(" ", "\\040")
        .replace("\t", "\\011")
        .replace("\n", "\\012")
    )

def run_bash(snippet: str, *args: str) -> subprocess.CompletedProcess:
    return subprocess.run(
        ["bash", "-c", f'source "{harness}"\n{snippet}', "_", *args],
        capture_output=True,
        text=True,
        check=False,
    )

def call_local(leaf_is_link: str, dest_file: str, *extra_dirs: str) -> int:
    res = run_bash('_mountinfo_paths_clean_local "$@"', leaf_is_link, dest_file, *extra_dirs)
    return res.returncode

def call_prune(access: str, target_dir: Path) -> None:
    res = run_bash('dirs=("$2"); _prune_pending_leaf_dirs "$1" dirs', access, str(target_dir))
    assert res.returncode == 0, (access, target_dir, res)

owner = f"{os.getuid()}:{os.getgid()}"
claim_seq = 0

def call_publish(dest_file: Path, created_dirs: list[Path], *, is_link: bool = False) -> int:
    global claim_seq
    claim_seq += 1
    cdir = work / f"claim_{claim_seq}"
    cdir.mkdir()
    cleaf = cdir / "leaf"
    if is_link:
        cleaf.symlink_to("target")
    else:
        cleaf.write_text("payload\n", encoding="utf-8")
    claim_id = subprocess.check_output(
        ["stat", "-c", "%d:%i:%.9W", "--", str(cdir)], text=True
    ).strip()
    leaf_id = subprocess.check_output(
        ["stat", "-c", "%d:%i", "--", str(cleaf)], text=True
    ).strip()
    res = run_bash(
        'rc=0; _restore_pending_aged_publish_privileged "$@" || rc=$?; exit "$rc"',
        str(work),
        str(cdir),
        str(cleaf),
        str(dest_file),
        claim_id,
        leaf_id,
        "true" if is_link else "false",
        owner,
        *(str(d) for d in created_dirs),
    )
    shutil.rmtree(cdir, ignore_errors=True)
    return res.returncode

# 1. Literal escape decoding for \0401, \0400, \0111, \0121, \134040, \134\0401
#    alongside valid 9-field empty-source lines.
mounted_names = [
    "backup 1",
    "backup 0",
    "dir\t1",
    "dir\n1",
    r"dir\040",
    r"dir\ 1",
]
clean_names = [
    "backup",
    "dirI",
    "dirQ",
    "dir ",
    "dir",
]

mount_lines = [
    "984 925 0:125 / / rw,relatime - tmpfs  rw,nosuid,nodev",
    "985 984 0:126 / /dev/shm rw,relatime shared:1 - tmpfs  rw,nosuid,nodev",
]
for idx, name in enumerate(mounted_names, start=20):
    mount_lines.append(f"{idx} 1 8:1 /m{idx} {enc_mount(str(root / name))} rw - ext4 /dev/root rw")
mount_lines.append(f"40 1 8:1 /ls {enc_mount(str(root / 'link_parent 1/sub'))} rw - ext4 /dev/root rw")
mount_lines.append(f"41 1 8:1 /ls0 {enc_mount(str(root / 'link_parent 0/sub'))} rw - ext4 /dev/root rw")
mock_mountinfo.write_text("\n".join(mount_lines) + "\n", encoding="utf-8")

# 1a. _mountinfo_paths_clean_local
for name in mounted_names:
    p = str(root / name)
    assert call_local("false", p) == 1, f"local missed mounted dest {name!r}"
    assert call_local("false", str(root / "other"), p) == 1, f"local missed mounted extra dir {name!r}"
for name in clean_names:
    p = str(root / name)
    assert call_local("false", p) == 0, f"local falsely blocked unmounted dest {name!r}"
    assert call_local("false", "", p) == 0, f"local falsely blocked unmounted extra dir {name!r}"
assert call_local("true", str(root / "link_parent 1/sym")) == 1
assert call_local("true", str(root / "link_parent 0/sym")) == 1
assert call_local("true", str(root / "link_parent/sym")) == 0

# 1b. _prune_pending_leaf_dirs (privileged bash -c script AND unprivileged local helper)
for access in ("true", "false"):
    for name in mounted_names:
        d = root / name
        d.mkdir(exist_ok=True)
        call_prune(access, d)
        assert d.is_dir(), f"prune(access={access}) removed mounted dir {name!r}"
        d.rmdir()
    for name in clean_names:
        d = root / name
        d.mkdir(exist_ok=True)
        call_prune(access, d)
        assert not d.exists(), f"prune(access={access}) falsely refused unmounted dir {name!r}"

# 1c. _restore_pending_aged_publish_privileged
for name in mounted_names:
    dest = root / name
    rc = call_publish(dest, [])
    assert rc == 31, f"publish missed mounted dest {name!r}: rc={rc}"
    dest.unlink()
    parent = root / name
    parent.mkdir()
    child = parent / "leaf"
    rc_dir = call_publish(child, [parent])
    assert rc_dir == 31, f"publish missed mounted created_dir {name!r}: rc={rc_dir}"
    child.unlink()
    parent.rmdir()
for name in clean_names:
    dest = root / name
    rc = call_publish(dest, [])
    assert rc == 0, f"publish falsely failed on unmounted dest {name!r}: rc={rc}"
    assert dest.read_text(encoding="utf-8") == "payload\n"
    dest.unlink()
(root / "link_parent 1").mkdir()
(root / "link_parent").mkdir()
assert call_publish(root / "link_parent 1/sym", [], is_link=True) == 31
(root / "link_parent 1/sym").unlink()
assert call_publish(root / "link_parent/sym", [], is_link=True) == 0
(root / "link_parent/sym").unlink()
(root / "link_parent 1").rmdir()
(root / "link_parent").rmdir()

# 2. Malformed mountinfo lines (empty, <2 fields after '-', early '-', no '-',
#    relative mount point, trailing truncated line without LF) fail closed in all three parsers.
bad_cases = [
    ("empty", ""),
    ("truncated-8", "1 0 8:1 / / rw - ext4 /dev/root rw\n984 925 0:125 / /dev/shm rw,relatime - tmpfs\n"),
    ("truncated-opt-9", "1 0 8:1 / / rw - ext4 /dev/root rw\n984 925 0:125 / /dev/shm rw,relatime shared:1 - tmpfs\n"),
    ("truncated-opt2-10", "1 0 8:1 / / rw - ext4 /dev/root rw\n984 925 0:125 / /dev/shm rw,relatime shared:1 master:2 - tmpfs\n"),
    ("zero-after-sep-9", "1 0 8:1 / / rw - ext4 /dev/root rw\n984 925 0:125 / /dev/shm rw,relatime shared:1 master:2 - \n"),
    ("early-sep-9", "1 0 8:1 / / rw - ext4 /dev/root rw\n984 925 0:125 / /dev/shm - tmpfs none rw\n"),
    ("no-sep-9", "1 0 8:1 / / rw - ext4 /dev/root rw\n984 925 0:125 / /dev/shm rw,relatime tmpfs none rw\n"),
    ("no-sep-10", "1 0 8:1 / / rw - ext4 /dev/root rw\n984 925 0:125 / /dev/shm rw,relatime shared:1 tmpfs none rw\n"),
    ("rel-mount", "1 0 8:1 / / rw - ext4 /dev/root rw\n984 925 0:125 / dev/shm rw,relatime - tmpfs  rw,nosuid,nodev\n"),
    ("no-nl-truncated-opt-9", "1 0 8:1 / / rw - ext4 /dev/root rw\n984 925 0:125 / /dev/shm rw,relatime shared:1 - tmpfs"),
]
for label, content in bad_cases:
    mock_mountinfo.write_text(content, encoding="utf-8")
    assert call_local("false", str(root / "clean")) == 1, f"local accepted bad mountinfo {label}"
    for access in ("true", "false"):
        keep_dir = root / f"keep_{label}_{access}"
        keep_dir.mkdir()
        call_prune(access, keep_dir)
        assert keep_dir.is_dir(), f"prune(access={access}) accepted bad mountinfo {label}"
        keep_dir.rmdir()
    pub_dest = root / f"pub_{label}"
    rc = call_publish(pub_dest, [])
    assert rc == 31, f"publish accepted bad mountinfo {label}: rc={rc}"
    pub_dest.unlink()
RESTORE_MOUNTINFO_PY
  echo -e "${RED}FAIL: Restore mountinfo parsers did not decode escapes literally or reject malformed separators.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: restore mountinfo parsers decode escapes literally and reject lines with fewer than two fields after '-'.${NC}"

echo -e "\n${BOLD}Test Case: No-Python Pinned Quarantine Retirement And Metadata I/O Parity${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$MOCK_HOME" "$TEST_ENV_DIR" <<'NOPY_PIN_PARITY_PY'; then
import os
import shutil
import subprocess
import sys
from pathlib import Path

cleaner, home, work = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3])
base = home / ".cache/linux-cleaner/quarantine"
real_find = shutil.which("find")
real_rmdir = shutil.which("rmdir")
real_sync = shutil.which("sync")
real_cat = shutil.which("cat")
real_mktemp = shutil.which("mktemp")
env = dict(os.environ, HOME=str(home), PATH=f"{work}/bin:{os.environ['PATH']}", NO_COLOR="1")
uid, gid = os.getuid(), os.getgid()

hide_py = work / "nopy_pin_parity_hide_py.env"
hide_py.write_text(
    'command() {\n'
    '  if [[ "$*" == "-v python3" ]]; then return 1; fi\n'
    '  builtin command "$@"\n'
    '}\n'
    'python3() { return 127; }\n',
    encoding="utf-8",
)

helper_script = Path(cleaner).read_text(encoding="utf-8")
def extract_bash_funcs(src_text, names):
    out = []
    lines = src_text.splitlines()
    for name in names:
        start = next(i for i, l in enumerate(lines) if l.startswith(f"{name}() {{"))
        end = next(i for i in range(start + 1, len(lines)) if lines[i] == "}")
        out.append("\n".join(lines[start:end + 1]))
    return "\n".join(out)

pin_funcs = extract_bash_funcs(
    helper_script,
    [
        "strip_trailing_slashes_to",
        "canonicalize_physical",
        "print0_with_status",
        "with_sudo",
        "path_is_real_dir",
        "restore_ancestor_conflict",
        "_unpin_quarantine_session",
        "_have_proc_self_fd",
        "_quarantine_path_in_pinned_session",
        "_quarantine_session_identity_ok",
        "_pin_quarantine_base",
        "_pin_quarantine_session",
        "quarantine_dir_safe",
        "require_quarantine_lock",
        "stage_quarantine_mapping",
        "read_quarantine_metadata",
        "_mv_lacks_no_copy",
        "_retire_pinned_quarantine_session",
    ],
)

def stub(name, script):
    path = work / "bin" / name
    path.write_text("#!/usr/bin/env bash\nset -eu\n" + script, encoding="utf-8")
    path.chmod(0o755)
    return path

def reset_quarantine():
    if base.exists():
        shutil.rmtree(base)

def run_cleaner(*args, rc=0, extra_env=None):
    run_env = dict(env, BASH_ENV=str(hide_py))
    if extra_env:
        run_env.update(extra_env)
    p = subprocess.run([cleaner, *args], env=run_env, capture_output=True, text=True, timeout=30, check=False)
    assert p.returncode == rc, (args, p.returncode, p.stdout, p.stderr)
    return p

def run_direct_bash(body, *args, binary=False):
    prelude = (
        'set -euo pipefail\n'
        'RED="" YELLOW="" GREEN="" BOLD="" NC=""\n'
        'CLEANER_LOCK_HELD=true\n'
        'quarantine_write_failed=false\n'
        'quarantine_stage_wrote=false\n'
        'quarantine_inflight_key=""\n'
        'declare -A quarantine_row_updates=()\n'
        '_MV_LACKS_NO_COPY=""\n'
        + pin_funcs + "\n"
    )
    run_env = dict(env, BASH_ENV=str(hide_py))
    return subprocess.run(
        ["bash", "-c", prelude + body, "_", *args],
        env=run_env, capture_output=True, text=not binary, timeout=30, check=False,
    )

def seed_full_session(ts, label):
    reset_quarantine()
    orig = home / f"nopy_pin_{label}"
    if orig.exists():
        shutil.rmtree(orig)
    sess = base / ts
    (sess / f"0_{label}").mkdir(parents=True)
    (sess / f"0_{label}" / "item.txt").write_text(f"payload-{label}\n", encoding="utf-8")
    meta_text = f"full|0_{label}|{orig}|false|{uid}|{gid}\n"
    (sess / "quarantine.meta").write_text(meta_text, encoding="utf-8")
    return orig, sess, meta_text

# 1a. Direct no-Python _retire_pinned_quarantine_session on pre-existing $'\n' payload -> exit 2, stdout == b"\n".
reset_quarantine()
sess_1a = base / "2026-06-01_00-00-01"
sess_1a.mkdir(parents=True)
(sess_1a / "quarantine.meta").write_text("# nl-pre\n", encoding="utf-8")
meta_1a_ino = (sess_1a / "quarantine.meta").lstat().st_ino
nl_1a = sess_1a / "\n"
nl_1a.write_text("newline-pre\n", encoding="utf-8")
stash_1a = work / "nopy_nl_1a_stash.marker"
stash_1a.unlink(missing_ok=True)
mktemp_1a = stub("mktemp", f"""
if [[ "$*" == *".restore-meta."* ]]; then
  : > "{stash_1a}"
fi
exec "{real_mktemp}" "$@"
""")
try:
    p_1a = run_direct_bash(
        '_pin_quarantine_base "$1"\n'
        '_pin_quarantine_session "$2"\n'
        'rc=0\n'
        '_retire_pinned_quarantine_session "$_QUARANTINE_SESSION_PATH" || rc=$?\n'
        'exit "$rc"\n',
        str(base), sess_1a.name, binary=True,
    )
finally:
    mktemp_1a.unlink(missing_ok=True)
assert not stash_1a.exists(), "initial scan must reject $'\\n' before stashing quarantine.meta"
assert p_1a.returncode == 2, (p_1a.returncode, p_1a.stdout, p_1a.stderr)
assert p_1a.stdout == b"\n", p_1a.stdout
assert nl_1a.read_text(encoding="utf-8") == "newline-pre\n"
assert (sess_1a / "quarantine.meta").read_text(encoding="utf-8") == "# nl-pre\n"
assert (sess_1a / "quarantine.meta").lstat().st_ino == meta_1a_ino
assert not list(base.glob(".restore-meta.*")), list(base.glob(".restore-meta.*"))

# 1b. Direct no-Python _retire_pinned_quarantine_session on late $'\n' blocking rmdir -> exit 2, stdout == b"\n".
reset_quarantine()
sess_1b = base / "2026-06-01_00-00-02"
sess_1b.mkdir(parents=True)
(sess_1b / "quarantine.meta").write_text("# nl-late\n", encoding="utf-8")
meta_1b_ino = (sess_1b / "quarantine.meta").lstat().st_ino
marker_1b = work / "nopy_nl_1b.marker"
marker_1b.unlink(missing_ok=True)
rmdir_1b = stub("rmdir", f"""
if [[ "${{!#}}" == /proc/self/fd/*/{sess_1b.name} && ! -e "{marker_1b}" ]]; then
  : > "{marker_1b}"
  printf 'newline-late\\n' > "{sess_1b}/"$'\\n'
fi
exec "{real_rmdir}" "$@"
""")
try:
    p_1b = run_direct_bash(
        '_pin_quarantine_base "$1"\n'
        '_pin_quarantine_session "$2"\n'
        'rc=0\n'
        '_retire_pinned_quarantine_session "$_QUARANTINE_SESSION_PATH" || rc=$?\n'
        'exit "$rc"\n',
        str(base), sess_1b.name, binary=True,
    )
finally:
    rmdir_1b.unlink(missing_ok=True)
assert marker_1b.exists()
assert p_1b.returncode == 2, (p_1b.returncode, p_1b.stdout, p_1b.stderr)
assert p_1b.stdout == b"\n", p_1b.stdout
assert (sess_1b / "\n").read_text(encoding="utf-8") == "newline-late\n"
assert (sess_1b / "quarantine.meta").read_text(encoding="utf-8") == "# nl-late\n"
assert (sess_1b / "quarantine.meta").lstat().st_ino == meta_1b_ino
assert not list(base.glob(".restore-meta.*")), list(base.glob(".restore-meta.*"))

# 1c. End-to-end no-Python --restore when a late $'\n' arrives after initial retirement scan.
orig_1c, sess_1c, meta_1c = seed_full_session("2026-06-01_00-00-03", "nl_e2e")
meta_1c_ino = (sess_1c / "quarantine.meta").lstat().st_ino
marker_1c = work / "nopy_nl_1c.marker"
marker_1c.unlink(missing_ok=True)
find_1c = stub("find", f"""
"{real_find}" "$@" || exit $?
if [[ "${{1:-}}" == /proc/self/fd/*/. && "$*" == *"-mindepth 1 -maxdepth 1 ! -name quarantine.meta"*"-printf %f\\0 -quit"* && ! -e "{marker_1c}" ]]; then
  : > "{marker_1c}"
  printf 'newline-e2e\\n' > "{sess_1c}/"$'\\n'
fi
""")
try:
    res_1c = run_cleaner("--restore", sess_1c.name, rc=1)
finally:
    find_1c.unlink(missing_ok=True)
assert marker_1c.exists()
assert "Unrecorded quarantine payload remains" in res_1c.stderr, res_1c.stderr
assert "Unable to retire quarantine session" not in res_1c.stderr, res_1c.stderr
assert "Restoration complete!" not in res_1c.stdout, res_1c.stdout
assert (orig_1c / "item.txt").read_text(encoding="utf-8") == "payload-nl_e2e\n"
assert (sess_1c / "\n").read_text(encoding="utf-8") == "newline-e2e\n"
assert (sess_1c / "quarantine.meta").read_text(encoding="utf-8") == meta_1c
assert (sess_1c / "quarantine.meta").lstat().st_ino == meta_1c_ino
assert not list(base.glob(".restore-meta.*")), list(base.glob(".restore-meta.*"))

# 2a. Direct no-Python _retire_pinned_quarantine_session on late regular .hold,
#     .aged-manifest.?*, and quarantine.meta blocking rmdir -> exit 2 (empty stdout).
for idx, late_name in enumerate((".hold", ".aged-manifest.0_Late", "quarantine.meta"), start=1):
    reset_quarantine()
    sess_2a = base / f"2026-06-02_00-00-0{idx}"
    sess_2a.mkdir(parents=True)
    orig_meta_text = f"# orig-meta-{idx}\n"
    (sess_2a / "quarantine.meta").write_text(orig_meta_text, encoding="utf-8")
    meta_2a_ino = (sess_2a / "quarantine.meta").lstat().st_ino
    marker_2a = work / f"nopy_late_meta_{idx}.marker"
    marker_2a.unlink(missing_ok=True)
    rmdir_2a = stub("rmdir", f"""
if [[ "${{!#}}" == /proc/self/fd/*/{sess_2a.name} && ! -e "{marker_2a}" ]]; then
  : > "{marker_2a}"
  printf 'late-{late_name}\\n' > "{sess_2a}/{late_name}"
fi
exec "{real_rmdir}" "$@"
""")
    try:
        p_2a = run_direct_bash(
            '_pin_quarantine_base "$1"\n'
            '_pin_quarantine_session "$2"\n'
            'rc=0\n'
            '_retire_pinned_quarantine_session "$_QUARANTINE_SESSION_PATH" || rc=$?\n'
            'exit "$rc"\n',
            str(base), sess_2a.name, binary=True,
        )
    finally:
        rmdir_2a.unlink(missing_ok=True)
    assert marker_2a.exists(), late_name
    assert p_2a.returncode == 2, (late_name, p_2a.returncode, p_2a.stdout, p_2a.stderr)
    assert p_2a.stdout == b"", (late_name, p_2a.stdout)
    assert (sess_2a / late_name).read_text(encoding="utf-8") == f"late-{late_name}\n"
    if late_name == "quarantine.meta":
        preserved = list(base.glob(".restore-meta.*"))
        assert len(preserved) == 1, preserved
        assert preserved[0].read_text(encoding="utf-8") == orig_meta_text
        assert preserved[0].lstat().st_ino == meta_2a_ino
    else:
        assert (sess_2a / "quarantine.meta").read_text(encoding="utf-8") == orig_meta_text
        assert (sess_2a / "quarantine.meta").lstat().st_ino == meta_2a_ino
        assert not list(base.glob(".restore-meta.*")), list(base.glob(".restore-meta.*"))

# 2b. End-to-end no-Python --restore when a late regular .hold blocks rmdir reports
#     unrecorded payload (exit 2 path) instead of generic retirement failure (exit 3).
orig_2b, sess_2b, meta_2b = seed_full_session("2026-06-02_00-00-10", "late_hold_e2e")
meta_2b_ino = (sess_2b / "quarantine.meta").lstat().st_ino
marker_2b = work / "nopy_late_hold_2b.marker"
marker_2b.unlink(missing_ok=True)
find_2b = stub("find", f"""
"{real_find}" "$@" || exit $?
if [[ "${{1:-}}" == /proc/self/fd/*/. && "$*" == *"-mindepth 1 -maxdepth 1 ! -name quarantine.meta"*"-printf %f\\0 -quit"* && ! -e "{marker_2b}" ]]; then
  : > "{marker_2b}"
  printf 'late-hold-e2e\\n' > "{sess_2b}/.hold"
fi
""")
try:
    res_2b = run_cleaner("--restore", sess_2b.name, rc=1)
finally:
    find_2b.unlink(missing_ok=True)
assert marker_2b.exists()
assert "Unrecorded quarantine payload remains" in res_2b.stderr, res_2b.stderr
assert "Unable to retire quarantine session" not in res_2b.stderr, res_2b.stderr
assert "Restoration complete!" not in res_2b.stdout, res_2b.stdout
assert (orig_2b / "item.txt").read_text(encoding="utf-8") == "payload-late_hold_e2e\n"
assert (sess_2b / ".hold").read_text(encoding="utf-8") == "late-hold-e2e\n"
assert (sess_2b / "quarantine.meta").read_text(encoding="utf-8") == meta_2b
assert (sess_2b / "quarantine.meta").lstat().st_ino == meta_2b_ino
assert not list(base.glob(".restore-meta.*")), list(base.glob(".restore-meta.*"))

# 2c. Negative control: empty session with generic rmdir OS error still exits 3.
reset_quarantine()
sess_2c = base / "2026-06-02_00-00-11"
sess_2c.mkdir(parents=True)
(sess_2c / "quarantine.meta").write_text("# rmdir-os-err\n", encoding="utf-8")
meta_2c_ino = (sess_2c / "quarantine.meta").lstat().st_ino
rmdir_2c = stub("rmdir", f"""
if [[ "${{!#}}" == /proc/self/fd/*/{sess_2c.name} ]]; then
  exit 1
fi
exec "{real_rmdir}" "$@"
""")
try:
    p_2c = run_direct_bash(
        '_pin_quarantine_base "$1"\n'
        '_pin_quarantine_session "$2"\n'
        'rc=0\n'
        '_retire_pinned_quarantine_session "$_QUARANTINE_SESSION_PATH" || rc=$?\n'
        'exit "$rc"\n',
        str(base), sess_2c.name, binary=True,
    )
finally:
    rmdir_2c.unlink(missing_ok=True)
assert p_2c.returncode == 3, (p_2c.returncode, p_2c.stdout, p_2c.stderr)
assert p_2c.stdout == b"", p_2c.stdout
assert (sess_2c / "quarantine.meta").read_text(encoding="utf-8") == "# rmdir-os-err\n"
assert (sess_2c / "quarantine.meta").lstat().st_ino == meta_2c_ino
assert not list(base.glob(".restore-meta.*")), list(base.glob(".restore-meta.*"))

# 3a. Vanished session entry via rename before rmdir (st_nlink > 0) -> exit 4,
#     stashed files restored into moved-aside session, end-to-end reports identity change.
orig_3a, sess_3a, meta_3a = seed_full_session("2026-06-03_00-00-01", "vanish_mv")
(sess_3a / ".hold").write_text("held-3a\n", encoding="utf-8")
meta_3a_ino = (sess_3a / "quarantine.meta").lstat().st_ino
hold_3a_ino = (sess_3a / ".hold").lstat().st_ino
marker_3a = work / "nopy_vanish_3a.marker"
marker_3a.unlink(missing_ok=True)
rmdir_3a = stub("rmdir", f"""
if [[ "${{!#}}" == /proc/self/fd/*/{sess_3a.name} && ! -e "{marker_3a}" ]]; then
  : > "{marker_3a}"
  /usr/bin/mv -T -- "{sess_3a}" "{sess_3a}.aside"
fi
exec "{real_rmdir}" "$@"
""")
try:
    res_3a = run_cleaner("--restore", sess_3a.name, rc=1)
finally:
    rmdir_3a.unlink(missing_ok=True)
assert marker_3a.exists()
assert "changed before retirement" in res_3a.stderr, res_3a.stderr
assert "Unable to retire quarantine session" not in res_3a.stderr, res_3a.stderr
assert "Restoration complete!" not in res_3a.stdout, res_3a.stdout
assert (orig_3a / "item.txt").read_text(encoding="utf-8") == "payload-vanish_mv\n"
aside_3a = Path(f"{sess_3a}.aside")
assert not sess_3a.exists() and aside_3a.is_dir()
assert (aside_3a / "quarantine.meta").read_text(encoding="utf-8") == meta_3a
assert (aside_3a / "quarantine.meta").lstat().st_ino == meta_3a_ino
assert (aside_3a / ".hold").read_text(encoding="utf-8") == "held-3a\n"
assert (aside_3a / ".hold").lstat().st_ino == hold_3a_ino
assert not list(base.glob(".restore-meta.*")), list(base.glob(".restore-meta.*"))

# 3b. Vanished session entry via external rmdir before rmdir (st_nlink == 0) -> exit 4
#     without calling _fb_restore_stashed (no restore error on stderr, stashed file kept).
reset_quarantine()
sess_3b = base / "2026-06-03_00-00-02"
sess_3b.mkdir(parents=True)
(sess_3b / "quarantine.meta").write_text("# unlinked-3b\n", encoding="utf-8")
meta_3b_ino = (sess_3b / "quarantine.meta").lstat().st_ino
marker_3b = work / "nopy_vanish_3b.marker"
marker_3b.unlink(missing_ok=True)
rmdir_3b = stub("rmdir", f"""
if [[ "${{!#}}" == /proc/self/fd/*/{sess_3b.name} && ! -e "{marker_3b}" ]]; then
  : > "{marker_3b}"
  "{real_rmdir}" -- "{sess_3b}"
fi
exec "{real_rmdir}" "$@"
""")
try:
    p_3b = run_direct_bash(
        '_pin_quarantine_base "$1"\n'
        '_pin_quarantine_session "$2"\n'
        'rc=0\n'
        '_retire_pinned_quarantine_session "$_QUARANTINE_SESSION_PATH" || rc=$?\n'
        'exit "$rc"\n',
        str(base), sess_3b.name, binary=True,
    )
finally:
    rmdir_3b.unlink(missing_ok=True)
assert marker_3b.exists()
assert p_3b.returncode == 4, (p_3b.returncode, p_3b.stdout, p_3b.stderr)
assert p_3b.stdout == b"", p_3b.stdout
assert b"Unable to restore stashed" not in p_3b.stderr, p_3b.stderr
stashed_3b = list(base.glob(".restore-meta.*"))
assert len(stashed_3b) == 1, stashed_3b
assert stashed_3b[0].read_text(encoding="utf-8") == "# unlinked-3b\n"
assert stashed_3b[0].lstat().st_ino == meta_3b_ino

# 3c. Replaced with non-empty decoy dir right before rmdir (ENOTEMPTY + identity change) -> exit 4.
reset_quarantine()
sess_3c = base / "2026-06-03_00-00-03"
sess_3c.mkdir(parents=True)
(sess_3c / "quarantine.meta").write_text("# decoy-swap-3c\n", encoding="utf-8")
meta_3c_ino = (sess_3c / "quarantine.meta").lstat().st_ino
marker_3c = work / "nopy_vanish_3c.marker"
marker_3c.unlink(missing_ok=True)
rmdir_3c = stub("rmdir", f"""
if [[ "${{!#}}" == /proc/self/fd/*/{sess_3c.name} && ! -e "{marker_3c}" ]]; then
  : > "{marker_3c}"
  /usr/bin/mv -T -- "{sess_3c}" "{sess_3c}.aside"
  mkdir -m 700 -- "{sess_3c}"
  printf 'decoy-blocker\\n' > "{sess_3c}/blocker.txt"
fi
exec "{real_rmdir}" "$@"
""")
try:
    p_3c = run_direct_bash(
        '_pin_quarantine_base "$1"\n'
        '_pin_quarantine_session "$2"\n'
        'rc=0\n'
        '_retire_pinned_quarantine_session "$_QUARANTINE_SESSION_PATH" || rc=$?\n'
        'exit "$rc"\n',
        str(base), sess_3c.name, binary=True,
    )
finally:
    rmdir_3c.unlink(missing_ok=True)
assert marker_3c.exists()
assert p_3c.returncode == 4, (p_3c.returncode, p_3c.stdout, p_3c.stderr)
assert p_3c.stdout == b"", p_3c.stdout
assert (sess_3c / "blocker.txt").read_text(encoding="utf-8") == "decoy-blocker\n"
aside_3c = Path(f"{sess_3c}.aside")
assert (aside_3c / "quarantine.meta").read_text(encoding="utf-8") == "# decoy-swap-3c\n"
assert (aside_3c / "quarantine.meta").lstat().st_ino == meta_3c_ino
assert not list(base.glob(".restore-meta.*")), list(base.glob(".restore-meta.*"))

# 4a. End-to-end no-Python staging syncs /proc/self/fd/7/quarantine.meta with fds 6/8/9 closed,
#     and end-to-end no-Python restore reads through /proc/self/fd/7/quarantine.meta with fds 6/8/9 closed.
reset_quarantine()
io_src = home / "nopy_pin_io_src"
if io_src.exists():
    shutil.rmtree(io_src)
io_src.mkdir(parents=True)
(io_src / "data.txt").write_text("pinned-io-bytes\n", encoding="utf-8")
io_cfg = work / "nopy_pin_io.conf"
io_cfg.write_text(f"safe|Pin IO|{io_src}|pinned fd no-python io|0||\n", encoding="utf-8")
sync_io_log = work / "nopy_pin_sync.log"
cat_io_log = work / "nopy_pin_cat.log"
sync_io_log.unlink(missing_ok=True)
cat_io_log.unlink(missing_ok=True)
fd_probe = (
    'f6=0; f7=0; f8=0; f9=0; '
    '[[ -e /proc/$$/fd/6 ]] && f6=1; [[ -e /proc/$$/fd/7 ]] && f7=1; '
    '[[ -e /proc/$$/fd/8 ]] && f8=1; [[ -e /proc/$$/fd/9 ]] && f9=1'
)
sync_io = stub("sync", f"""
if [[ "${{!#}}" == */quarantine.meta ]]; then
  {fd_probe}
  printf '%s|fd6=%s|fd7=%s|fd8=%s|fd9=%s\\n' "$*" "$f6" "$f7" "$f8" "$f9" >> "{sync_io_log}"
fi
exec "{real_sync}" "$@"
""")
cat_io = stub("cat", f"""
if [[ "${{!#}}" == */quarantine.meta ]]; then
  {fd_probe}
  printf '%s|fd6=%s|fd7=%s|fd8=%s|fd9=%s\\n' "$*" "$f6" "$f7" "$f8" "$f9" >> "{cat_io_log}"
fi
exec "{real_cat}" "$@"
""")
try:
    run_cleaner("--config", str(io_cfg), "--clean", "--trash", "--force", "--no-sudo", rc=0)
    sess_io, = base.iterdir()
    assert not io_src.exists()
    sync_lines = sync_io_log.read_text(encoding="utf-8").splitlines()
    assert "-f -- /proc/self/fd/7/quarantine.meta|fd6=0|fd7=1|fd8=0|fd9=0" in sync_lines, sync_lines
    assert all("/proc/self/fd/7/quarantine.meta" in l for l in sync_lines), sync_lines
    cat_io_log.unlink(missing_ok=True)
    run_cleaner("--restore", sess_io.name, rc=0)
finally:
    sync_io.unlink(missing_ok=True)
    cat_io.unlink(missing_ok=True)
assert (io_src / "data.txt").read_text(encoding="utf-8") == "pinned-io-bytes\n"
assert not base.exists()
cat_lines = cat_io_log.read_text(encoding="utf-8").splitlines()
assert "-- /proc/self/fd/7/quarantine.meta|fd6=0|fd7=1|fd8=0|fd9=0" in cat_lines, cat_lines
assert all("/proc/self/fd/7/quarantine.meta" in l for l in cat_lines), cat_lines

# 4b. Direct no-Python stage_quarantine_mapping appends and syncs via fd 7 even if the
#     unpinned session pathname is swapped right before append, then fails on post-sync
#     _quarantine_session_identity_ok re-verification without touching the decoy.
reset_quarantine()
sess_4b = base / "2026-06-04_00-00-01"
sess_4b.mkdir(parents=True)
sync_4b_log = work / "nopy_stage_4b_sync.log"
sync_4b_log.unlink(missing_ok=True)
sync_4b = stub("sync", f"""
if [[ "${{!#}}" == */quarantine.meta ]]; then
  {fd_probe}
  printf '%s|fd6=%s|fd7=%s|fd8=%s|fd9=%s\\n' "$*" "$f6" "$f7" "$f8" "$f9" >> "{sync_4b_log}"
fi
exec "{real_sync}" "$@"
""")
try:
    p_4b = run_direct_bash(
        '_pin_quarantine_base "$1"\n'
        '_pin_quarantine_session "$2"\n'
        'QUARANTINE_DIR="$_QUARANTINE_SESSION_PATH"\n'
        'eval "$(declare -f _quarantine_session_identity_ok | sed "1s/^_quarantine_session_identity_ok/_real_q_id_ok/")"\n'
        'id_calls=0\n'
        '_quarantine_session_identity_ok() {\n'
        '  id_calls=$((id_calls + 1))\n'
        '  if [[ "$id_calls" -eq 2 ]]; then\n'
        '    /usr/bin/mv -T -- "$QUARANTINE_DIR" "${QUARANTINE_DIR}.aside"\n'
        '    mkdir -m 700 -- "$QUARANTINE_DIR"\n'
        '    printf "# decoy\\n" > "$QUARANTINE_DIR/quarantine.meta"\n'
        '    return 0\n'
        '  fi\n'
        '  _real_q_id_ok\n'
        '}\n'
        'rc=0\n'
        'stage_quarantine_mapping "full|0_PinStage|/tmp/orig|false|0|0" "1:2:3" || rc=$?\n'
        'printf "rc=%s|wrote=%s|failed=%s|calls=%s\\n" "$rc" "$quarantine_stage_wrote" "$quarantine_write_failed" "$id_calls"\n',
        str(base), sess_4b.name,
    )
finally:
    sync_4b.unlink(missing_ok=True)
assert p_4b.returncode == 0, (p_4b.returncode, p_4b.stdout, p_4b.stderr)
assert "rc=1|wrote=true|failed=true|calls=3" in p_4b.stdout, (p_4b.stdout, p_4b.stderr)
assert (sess_4b / "quarantine.meta").read_text(encoding="utf-8") == "# decoy\n"
aside_4b = Path(f"{sess_4b}.aside")
assert (aside_4b / "quarantine.meta").read_text(encoding="utf-8") == "pending-full|0_PinStage|/tmp/orig|false|0|0|1:2:3\n"
sync_4b_lines = sync_4b_log.read_text(encoding="utf-8").splitlines()
assert sync_4b_lines == ["-f -- /proc/self/fd/7/quarantine.meta|fd6=0|fd7=1|fd8=0|fd9=0"], sync_4b_lines

# 4c. Direct no-Python read_quarantine_metadata passes /proc/self/fd/7/quarantine.meta to cat
#     so swapping the session pathname before cat never reads the decoy file and post-read
#     identity verification still rejects the read.
reset_quarantine()
sess_4c = base / "2026-06-04_00-00-02"
sess_4c.mkdir(parents=True)
orig_row_4c = f"full|0_PinRead|{home}/pin_read_orig|false|{uid}|{gid}\n"
(sess_4c / "quarantine.meta").write_text(orig_row_4c, encoding="utf-8")
cat_4c_arg = work / "nopy_read_4c.arg"
cat_4c_seen = work / "nopy_read_4c.seen"
cat_4c_arg.unlink(missing_ok=True)
cat_4c_seen.unlink(missing_ok=True)
cat_4c = stub("cat", f"""
printf '%s\\n' "${{!#}}" > "{cat_4c_arg}"
if [[ ! -d "{sess_4c}.aside" ]]; then
  /usr/bin/mv -T -- "{sess_4c}" "{sess_4c}.aside"
  mkdir -m 700 -- "{sess_4c}"
  printf 'DECOY-META\\n' > "{sess_4c}/quarantine.meta"
fi
"{real_cat}" "$@" | tee -- "{cat_4c_seen}"
""")
try:
    p_4c = run_direct_bash(
        '_pin_quarantine_base "$1"\n'
        '_pin_quarantine_session "$2"\n'
        'rows=()\n'
        'rc=0\n'
        'read_quarantine_metadata "$_QUARANTINE_SESSION_PATH/quarantine.meta" rows || rc=$?\n'
        'printf "rc=%s|nrows=%s\\n" "$rc" "${#rows[@]}"\n',
        str(base), sess_4c.name,
    )
finally:
    cat_4c.unlink(missing_ok=True)
assert p_4c.returncode == 0, (p_4c.returncode, p_4c.stdout, p_4c.stderr)
assert "rc=1|nrows=0" in p_4c.stdout, (p_4c.stdout, p_4c.stderr)
assert cat_4c_arg.read_text(encoding="utf-8").strip() == "/proc/self/fd/7/quarantine.meta"
assert cat_4c_seen.read_text(encoding="utf-8") == orig_row_4c
NOPY_PIN_PARITY_PY
  echo -e "${RED}FAIL: No-Python Pinned Quarantine Retirement And Metadata I/O Parity failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: no-Python pinned retirement classifies newline payloads, late metadata, and vanished sessions matching Python, and pinned metadata I/O uses /proc/self/fd.${NC}"
