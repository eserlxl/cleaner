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
    env = {"HOME": str(home), "PATH": os.environ["PATH"], "NO_COLOR": "1"}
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
env = {"HOME": str(home), "PATH": os.environ["PATH"], "NO_COLOR": "1"}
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
(sess_a / "quarantine.meta").write_text(f"full|gone|{gone}|false|||\n", encoding="utf-8")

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
(sess_anc / "quarantine.meta").write_text(f"full|item|{sym_anc}/item|false|||\n", encoding="utf-8")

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
printf 'full|0_dangling|%s/dangling_orig|false|||\n' "$MOCK_HOME" > "$dang_q/quarantine.meta"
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
printf 'full|0_missing|%s/missing_orig|false|||\n' "$MOCK_HOME" > "$miss_q/quarantine.meta"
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
printf 'aged|0_aged|%s/agedl_orig|false|||\n' "$MOCK_HOME" > "$agedl_q/quarantine.meta"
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

env = {"HOME": str(home), "PATH": os.environ["PATH"], "NO_COLOR": "1"}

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

env = {"HOME": str(home), "PATH": os.environ["PATH"], "NO_COLOR": "1"}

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
env = {"HOME": str(home), "PATH": os.environ["PATH"], "NO_COLOR": "1"}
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
    # last-wins override, non-LINUX_CLEANER_* keys, and nonexistent metrics paths pass --strict cleanly.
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
        f"LINUX_CLEANER_METRICS_FILE={tmp}/nonexistent_metrics_dir/cleanup.prom\n"
        f"LINUX_CLEANER_PREVIEW_METRICS_FILE={tmp}/nonexistent_metrics_dir/preview.prom\n"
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

