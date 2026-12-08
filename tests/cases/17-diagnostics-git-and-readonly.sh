# shellcheck shell=bash
# SPDX-License-Identifier: GPL-3.0-or-later
# shellcheck source=tests/lib/harness.sh
[[ -n "${CLEANER_TEST_HARNESS_LOADED:-}" ]] || source "$(dirname "${BASH_SOURCE[0]}")/../lib/harness.sh"
echo -e "\n${BOLD}Test Case: Backslash Escapes In Config And CLI Diagnostics Are Printed Literally${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'PY'; then
import json
import os
import pathlib
import pty
import select
import subprocess
import sys

cleaner = sys.argv[1]
work = pathlib.Path(sys.argv[2]) / "backslash_diag"
home = work / "home"
home.mkdir(parents=True)

bad_risk_cfg = work / "bad_risk.conf"
bad_risk_cfg.write_text(
    "bad\\crisk|Bad Risk|$HOME/cache|Unknown risk with backslash-c|0||\n",
    encoding="utf-8",
)
good_cfg = work / "good\\ccfg.conf"
good_cfg.write_text(
    "safe|Ok Target|$HOME/cache|Valid target|0||\n",
    encoding="utf-8",
)

env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
env.update(
    HOME=str(home),
    XDG_CONFIG_HOME=str(work / "xdg_cfg"),
    XDG_STATE_HOME=str(work / "xdg_state"),
    NO_COLOR="1",
)

def run_cmd(*args):
    return subprocess.run(
        [cleaner, *args],
        env=env,
        capture_output=True,
        text=True,
        check=False,
        timeout=30,
    )

expected_tail = "Error: Unknown risk level 'bad\\crisk'. Valid levels are: safe, medium, danger."

# 1. Config row with bad\crisk: --check-config (text and JSON) and --dry-run.
r_chk = run_cmd("--config", str(bad_risk_cfg), "--check-config")
assert r_chk.returncode == 1, r_chk
assert expected_tail in r_chk.stderr and r_chk.stderr.endswith(expected_tail + "\n"), r_chk

r_chk_json = run_cmd("--config", str(bad_risk_cfg), "--check-config", "--json")
assert r_chk_json.returncode == 1, r_chk_json
cj = json.loads(r_chk_json.stdout)
assert cj["valid"] is False, cj
assert expected_tail in cj["error"], cj

r_dry = run_cmd("--config", str(bad_risk_cfg), "--dry-run")
assert r_dry.returncode == 1, r_dry
assert expected_tail in r_dry.stderr and r_dry.stderr.endswith(expected_tail + "\n"), r_dry

# 2. CLI --risk 'bad\crisk' (plain and colored on a pty so NC reset and newline are verified).
r_cli = run_cmd("--config", str(good_cfg), "--risk", "bad\\crisk", "--dry-run")
assert r_cli.returncode == 1, r_cli
assert r_cli.stderr == expected_tail + "\n", repr(r_cli.stderr)

master_fd, slave_fd = pty.openpty()
color_env = dict(env)
color_env.pop("NO_COLOR", None)
proc = subprocess.Popen(
    [cleaner, "--config", str(good_cfg), "--risk", "bad\\crisk", "--dry-run"],
    env=color_env,
    stdin=slave_fd,
    stdout=slave_fd,
    stderr=slave_fd,
)
os.close(slave_fd)
chunks = []
while True:
    rlist, _, _ = select.select([master_fd], [], [], 5.0)
    if not rlist:
        break
    try:
        data = os.read(master_fd, 4096)
    except OSError:
        break
    if not data:
        break
    chunks.append(data)
os.close(master_fd)
proc.wait(timeout=30)
pty_out = b"".join(chunks).decode("utf-8", errors="replace").replace("\r\n", "\n")
assert proc.returncode == 1, (proc.returncode, pty_out)
assert expected_tail in pty_out and "\033[0m\n" in pty_out, repr(pty_out)

# 3. Other CLI diagnostics interpolating user text with \c.
r_ie = run_cmd("--init-env", "--risk", "bad\\crisk")
assert r_ie.returncode == 1, r_ie
assert r_ie.stderr == expected_tail + "\n", repr(r_ie.stderr)

r_opt = run_cmd("--bad\\copt")
assert r_opt.returncode == 1, r_opt
assert "Error: Unknown option '--bad\\copt'\n" in r_opt.stderr, repr(r_opt.stderr)

r_mr = run_cmd("--config", str(good_cfg), "--min-reclaim", "bad\\csize", "--dry-run")
assert r_mr.returncode == 1, r_mr
assert "got 'bad\\csize'.\n" in r_mr.stderr, repr(r_mr.stderr)

r_nf = run_cmd("--config", str(work / "missing\\ccfg.conf"), "--dry-run")
assert r_nf.returncode == 1, r_nf
assert "missing\\ccfg.conf'\n" in r_nf.stderr, repr(r_nf.stderr)

r_lt = run_cmd("--config", str(good_cfg), "--list-targets")
assert r_lt.returncode == 0, r_lt
assert f"Config file: {good_cfg}\n" in r_lt.stdout, repr(r_lt.stdout)
PY
  echo -e "${RED}FAIL: Backslash Escapes In Config And CLI Diagnostics test failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: Backslash sequences in config risk rows and CLI arguments print literally without truncating diagnostics or JSON errors.${NC}"

echo -e "\n${BOLD}Test Case: Doctor Warns On Malformed, Truncated, Unrecognized, Or Future-Dated Last Report${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'PY'; then
import json
import os
import pathlib
import subprocess
import sys
import time

cleaner = sys.argv[1]
work = pathlib.Path(sys.argv[2]) / "doctor_report_validity"
home = work / "home"
state_dir = work / "state" / "linux-cleaner"
bin_dir = work / "bin"
home.mkdir(parents=True)
state_dir.mkdir(parents=True)
bin_dir.mkdir(parents=True)

cfg = work / "cleaner.conf"
cfg.write_text("safe|Ok|$HOME/cache|Ok|0||\n", encoding="utf-8")

# Stub systemctl so we can control clean timer enabled/disabled deterministically.
systemctl_stub = bin_dir / "systemctl"
systemctl_stub.write_text(
    "#!/usr/bin/env bash\n"
    "if [[ \"${1:-}\" == \"--user\" && \"${2:-}\" == \"is-enabled\" ]]; then\n"
    "  case \"${3:-}\" in\n"
    "    linux-cleaner-clean.timer) echo \"${DOC_CLEAN_TIMER:-disabled}\"; exit 0 ;;\n"
    "    linux-cleaner-retention.timer|linux-cleaner-monitor.timer) echo disabled; exit 1 ;;\n"
    "  esac\n"
    "fi\n"
    "exit 1\n",
    encoding="utf-8",
)
systemctl_stub.chmod(0o755)

base_env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
base_env.update(
    HOME=str(home),
    XDG_CONFIG_HOME=str(work / "cfg"),
    XDG_STATE_HOME=str(work / "state"),
    NO_COLOR="1",
    PATH=f"{bin_dir}:{os.environ.get('PATH', '')}",
)

report = state_dir / "last-report.txt"
saved_ts = "2026-01-01T00:00:00"

def run_doc(args, timer_state="disabled"):
    env = dict(base_env, DOC_CLEAN_TIMER=timer_state)
    return subprocess.run(
        [cleaner, "--doctor", "--config", str(cfg), *args],
        env=env,
        capture_output=True,
        text=True,
        check=False,
        timeout=30,
    )

def last_line(stdout):
    lines = [l for l in stdout.splitlines() if l.startswith(("INFO: last cleanup:", "WARN: last cleanup:"))]
    assert len(lines) == 1, stdout
    return lines[0]

# 1. Malformed / truncated / unrecognized reports must WARN, fail --strict, and set JSON status="warn".
bad_cases = [
    ("0-byte", "", "WARN: last cleanup: missing result"),
    ("truncated_saved_only", f"Saved: {saved_ts}\n", f"WARN: last cleanup: {saved_ts}; missing result"),
    ("cleaned_bad", f"Saved: {saved_ts}\nResult: cleaned=bad\n", f"WARN: last cleanup: {saved_ts} cleaned=bad; unrecognized result"),
    ("unknown_result", f"Saved: {saved_ts}\nResult: unknown\n", f"WARN: last cleanup: {saved_ts} unknown; unrecognized result"),
    ("leading_zero", f"Saved: {saved_ts}\nResult: cleaned=01 skipped=0 failed=0 elapsed=1s\n", f"WARN: last cleanup: {saved_ts} cleaned=01 skipped=0 failed=0 elapsed=1s; unrecognized result"),
]
for label, body, expected_line in bad_cases:
    report.write_text(body, encoding="utf-8")
    r_txt = run_doc([])
    assert r_txt.returncode == 0, (label, r_txt)
    assert last_line(r_txt.stdout) == expected_line, (label, last_line(r_txt.stdout), expected_line)

    r_strict = run_doc(["--strict"])
    assert r_strict.returncode == 1, (label, r_strict)

    r_json = run_doc(["--json"])
    assert r_json.returncode == 0, (label, r_json)
    dj = json.loads(r_json.stdout)
    assert dj["last_cleanup"]["status"] == "warn", (label, dj["last_cleanup"])
    assert any(w.startswith("last cleanup:") for w in dj["warnings"]), (label, dj["warnings"])

    r_sj = run_doc(["--strict", "--json"])
    assert r_sj.returncode == 1, (label, r_sj)
    dsj = json.loads(r_sj.stdout)
    assert dsj["ready"] is False and dsj["exit_code"] == 1 and dsj["last_cleanup"]["status"] == "warn", (label, dsj)

# 2. Future mtime must WARN regardless of whether the clean timer is enabled or disabled.
ok_body = f"Saved: {saved_ts}\nResult: cleaned=1 skipped=0 failed=0 elapsed=2s\n"
future_ts = int(time.time()) + 600
for timer_state in ("disabled", "enabled"):
    report.write_text(ok_body, encoding="utf-8")
    os.utime(report, (future_ts, future_ts))

    r_txt = run_doc([], timer_state=timer_state)
    assert r_txt.returncode == 0, (timer_state, r_txt)
    assert last_line(r_txt.stdout) == f"WARN: last cleanup: {saved_ts} cleaned=1 skipped=0 failed=0 elapsed=2s; report dated in the future", (timer_state, last_line(r_txt.stdout))

    r_strict = run_doc(["--strict"], timer_state=timer_state)
    assert r_strict.returncode == 1, (timer_state, r_strict)

    r_sj = run_doc(["--strict", "--json"], timer_state=timer_state)
    assert r_sj.returncode == 1, (timer_state, r_sj)
    dsj = json.loads(r_sj.stdout)
    assert dsj["ready"] is False and dsj["exit_code"] == 1, (timer_state, dsj)
    assert dsj["last_cleanup"]["status"] == "warn" and dsj["last_cleanup"]["stale"] is False, (timer_state, dsj["last_cleanup"])

# 3. Recognized healthy skip-gate and nothing-to-clean reports remain INFO/ok and pass --strict.
ok_results = [
    "nothing to clean",
    "skipped below --min-reclaim 1G",
    "skipped above --max-reclaim 1G",
    "skipped at or above --min-free 1G",
    "cleaned=1 skipped=0 failed=0 elapsed=2s",
]
for res_text in ok_results:
    report.write_text(f"Saved: {saved_ts}\nResult: {res_text}\n", encoding="utf-8")
    r_txt = run_doc([])
    assert r_txt.returncode == 0, (res_text, r_txt)
    assert last_line(r_txt.stdout) == f"INFO: last cleanup: {saved_ts} {res_text}", (res_text, last_line(r_txt.stdout))

    r_json = run_doc(["--json"])
    assert r_json.returncode == 0, (res_text, r_json)
    dj = json.loads(r_json.stdout)
    assert dj["last_cleanup"]["status"] == "ok", (res_text, dj["last_cleanup"])
    assert not any(w.startswith("last cleanup:") for w in dj["warnings"]), (res_text, dj["warnings"])
PY
  echo -e "${RED}FAIL: Doctor Malformed/Future Last Report test failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --doctor warns (and fails --strict / emits JSON status=warn) on 0-byte, truncated, unrecognized, and future-dated last-report.txt.${NC}"

echo -e "\n${BOLD}Test Case: Report Recognises All Interrupted Spellings In JSON And Check-Health${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'PY'; then
import json
import os
import pathlib
import subprocess
import sys

cleaner = sys.argv[1]
work = pathlib.Path(sys.argv[2]) / "report_interrupted_spellings"
home = work / "home"
state_dir = work / "state" / "linux-cleaner"
home.mkdir(parents=True)
state_dir.mkdir(parents=True)

base_env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
base_env.update(
    HOME=str(home),
    XDG_CONFIG_HOME=str(work / "cfg"),
    XDG_STATE_HOME=str(work / "state"),
    NO_COLOR="1",
)

report = state_dir / "last-report.txt"
header = "Saved: 2026-01-01T00:00:00\nResult: cleaned=1 skipped=0 failed=0 elapsed=2s\n"

def run_report(args):
    return subprocess.run(
        [cleaner, "--report", *args],
        env=base_env,
        capture_output=True,
        text=True,
        check=False,
        timeout=30,
    )

# Baseline without Interrupted: stays healthy with null interrupted.
report.write_text(header, encoding="utf-8")
r_ok = run_report(["--json", "--check-health", "3600"])
assert r_ok.returncode == 0, r_ok
assert json.loads(r_ok.stdout)["interrupted"] is None, r_ok.stdout

cases = [
    ("bare_empty", "Interrupted:", "unknown"),
    ("no_space", "Interrupted:SIGTERM", "SIGTERM"),
    ("double_space", "Interrupted:  SIGTERM", "SIGTERM"),
    ("double_space_context", "Interrupted:  SIGTERM before all targets finished", "SIGTERM"),
]
for label, line, expected_sig in cases:
    report.write_text(f"{header}{line}\n", encoding="utf-8")

    r_json = run_report(["--json"])
    assert r_json.returncode == 0, (label, r_json)
    data = json.loads(r_json.stdout)
    assert data["interrupted"] == expected_sig, (label, data)

    r_health = run_report(["--check-health", "3600"])
    assert r_health.returncode == 1, (label, r_health)
    assert "Unhealthy: cleanup was interrupted." in r_health.stderr, (label, r_health.stderr)

    r_both = run_report(["--json", "--check-health", "3600"])
    assert r_both.returncode == 1, (label, r_both)
    assert json.loads(r_both.stdout)["interrupted"] == expected_sig, (label, r_both.stdout)
    assert "Unhealthy: cleanup was interrupted." in r_both.stderr, (label, r_both.stderr)
PY
  echo -e "${RED}FAIL: Report Interrupted spellings test failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --report --json and --check-health recognize Interrupted:, Interrupted:SIGTERM, and Interrupted:  SIGTERM.${NC}"

echo -e "\n${BOLD}Test Case: Cleanup Runs Append A Bounded Counters-Only History Shown By --report --history${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$TEST_ENV_DIR" "$SCRIPT_DIR/docs/cli-reference.md" \
    "$SCRIPT_DIR/docs/cli-env-json-governance.md" "$SCRIPT_DIR/docs/reports-and-logs.md" <<'PY'; then
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys

cleaner = sys.argv[1]
work = pathlib.Path(sys.argv[2]) / "run_history"
home = work / "home"
target = home / ".cache" / "hist-fixture"
state_dir = work / "state" / "linux-cleaner"
history = state_dir / "history.tsv"
conf = work / "c.conf"
home.mkdir(parents=True)
conf.write_text(f"safe|History Fixture|{target}|history fixture|0||\n", encoding="utf-8")

env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_", "JOURNAL_STREAM"))}
env.update(HOME=str(home), XDG_CONFIG_HOME=str(work / "cfg"), XDG_STATE_HOME=str(work / "state"), NO_COLOR="1")


def run(*args):
    return subprocess.run([cleaner, *args], env=env, capture_output=True, text=True, check=False, timeout=60)


def fill():
    target.mkdir(parents=True, exist_ok=True)
    (target / "payload").write_text("payload bytes\n", encoding="utf-8")


def clean(*extra):
    r = run("--config", str(conf), "--clean", "--force", *extra)
    assert r.returncode == 0, r
    return r


# No history before any run, in text and JSON.
for args in (("--report", "--history"), ("--report", "--history", "--json")):
    r = run(*args)
    assert r.returncode == 1 and r.stdout == "" and r.stderr == "No cleanup history yet.\n", (args, r)

# Three forced cleanups, the middle one skipped by --min-reclaim.
fill()
clean()
assert not target.exists(), "first cleanup did not clean the fixture"
fill()
clean("--min-reclaim", "1T")
assert (target / "payload").is_file(), "--min-reclaim run cleaned the fixture"
clean()
assert not target.exists(), "third cleanup did not clean the fixture"

records = history.read_text(encoding="utf-8").splitlines()
assert len(records) == 3, records
fields = [rec.split("\t") for rec in records]
assert all(len(f) == 8 for f in fields), fields
saved_re = re.compile(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}$")
assert all(saved_re.match(f[0]) for f in fields), fields
assert fields[0][1:6] == ["completed", "1", "0", "0", fields[0][5]] and fields[0][5].isdigit(), fields[0]
assert fields[0][6] == "0" and int(fields[0][7]) > 0, fields[0]
assert fields[1][1:] == ["skipped_below_min_reclaim", "-", "-", "-", "-", "0", "0"], fields[1]
assert fields[2][1:4] == ["completed", "1", "0"] and fields[2][4] == "0" and int(fields[2][7]) > 0, fields[2]
# Counters only: never a target name or path.
raw = history.read_text(encoding="utf-8")
assert "History Fixture" not in raw and str(target) not in raw and str(home) not in raw, raw
# The newest record carries the saved report's timestamp; the file is private.
saved_line = next(l for l in (state_dir / "last-report.txt").read_text(encoding="utf-8").splitlines() if l.startswith("Saved: "))
assert saved_line == f"Saved: {fields[2][0]}", (saved_line, fields[2])
assert (history.stat().st_mode & 0o777) == 0o600 and (state_dir.stat().st_mode & 0o777) == 0o700, oct(history.stat().st_mode)
assert not [p.name for p in state_dir.iterdir() if p.name.startswith("history.") and p.name != "history.tsv"], list(state_dir.iterdir())

# Runs that save no final report append no history record: a --min-interval
# cooldown skip right after the successful third cleanup, a dry run (text and
# JSON) and a declined confirmation leave history.tsv byte-identical and the fixture intact.
history_bytes = history.read_bytes()
no_record_runs = (
    ("min-interval skip", ("--config", str(conf), "--clean", "--force", "--min-interval", "3600"), None),
    ("dry run", ("--config", str(conf), "--dry-run"), None),
    ("dry run json", ("--config", str(conf), "--dry-run", "--json"), None),
    ("declined confirmation", ("--config", str(conf), "--clean"), "n\n"),
)
for label, args, reply in no_record_runs:
    fill()
    r = subprocess.run([cleaner, *args], env=env, capture_output=True, text=True, check=False, timeout=60,
                       input=reply or "")
    assert r.returncode == 0, (label, r)
    if label == "dry run json":
        json.loads(r.stdout)
    if label == "declined confirmation":
        assert "Cleanup aborted." in r.stdout, (label, r)
    if label == "min-interval skip":
        assert "(within --min-interval 3600); nothing was cleaned." in r.stdout, (label, r)
    assert (target / "payload").read_text(encoding="utf-8") == "payload bytes\n", (label, "fixture was cleaned")
    assert history.read_bytes() == history_bytes, (label, history.read_text(encoding="utf-8"))
    assert not [p.name for p in state_dir.iterdir() if p.name.startswith("history.") and p.name != "history.tsv"], (label, list(state_dir.iterdir()))
shutil.rmtree(target)

r = run("--report", "--history")
assert r.returncode == 0 and r.stderr == "", r
lines = r.stdout.splitlines()
assert len(lines) == 4, lines
assert lines[0] == (f"{fields[0][0]} completed cleaned=1 skipped=0 failed=0 elapsed={fields[0][5]}s "
                    f"quarantined_bytes=0 permanent_bytes={fields[0][7]}"), lines[0]
assert lines[1] == (f"{fields[1][0]} skipped_below_min_reclaim cleaned=- skipped=- failed=- elapsed=- "
                    "quarantined_bytes=0 permanent_bytes=0"), lines[1]
assert lines[2].startswith(f"{fields[2][0]} completed cleaned=1 skipped=0 failed=0 "), lines[2]
permanent_sum = int(fields[0][7]) + int(fields[2][7])
assert lines[3] == (f"Summary: runs=3 unhealthy=0 quarantined_bytes=0 permanent_bytes={permanent_sum} "
                    f"last_success={fields[2][0]}"), lines[3]

r = run("--report", "--history", "--json")
assert r.returncode == 0 and r.stderr == "" and r.stdout.endswith("}\n") and r.stdout.count("\n") == 1, r
runs = json.loads(r.stdout)["runs"]
assert list(json.loads(r.stdout)) == ["runs", "summary"] and len(runs) == 3, r.stdout
assert json.loads(r.stdout)["summary"] == {"runs": 3, "unhealthy_runs": 0, "quarantined_bytes": 0,
                                           "permanent_bytes": permanent_sum, "last_success": fields[2][0]}, r.stdout
keys = ["saved", "result", "cleaned", "skipped", "failed", "elapsed_seconds", "quarantined_bytes", "permanent_bytes"]
assert all(list(run_) == keys for run_ in runs), runs
assert runs[0] == {"saved": fields[0][0], "result": "completed", "cleaned": 1, "skipped": 0, "failed": 0,
                   "elapsed_seconds": int(fields[0][5]), "quarantined_bytes": 0, "permanent_bytes": int(fields[0][7])}, runs[0]
assert runs[1] == {"saved": fields[1][0], "result": "skipped_below_min_reclaim", "cleaned": None, "skipped": None,
                   "failed": None, "elapsed_seconds": None, "quarantined_bytes": 0, "permanent_bytes": 0}, runs[1]
assert runs[2]["result"] == "completed" and runs[2]["cleaned"] == 1, runs[2]

# The documented history JSON shape names the emitted runs and summary keys, in order.
emit_hist = {"runs": list(runs[0]), "summary": list(json.loads(r.stdout)["summary"])}
hist_spans = {"runs": ('{"runs":[{', "}]"), "summary": ('"summary":{', "}")}
def check_hist_doc(path, text, labels):
    doc_name = "docs/" + pathlib.Path(path).name
    for label in labels:
        opener, closer = hist_spans[label]
        found = text.count(opener)
        assert found == 1, f"{doc_name}: expected one {opener!r} span for the --report --history {label} object, found {found}"
        doc = re.findall(r'(?:^|,)"([a-z_]+)":', text.split(opener, 1)[1].split(closer, 1)[0])
        emitted = emit_hist[label]
        assert doc == emitted, (f"{doc_name} --report --history {label} keys: missing {[k for k in emitted if k not in doc]}, "
                                f"extra {[k for k in doc if k not in emitted]}, documented {doc}, emitted {emitted}")
cli_ref_hist = next(l for l in pathlib.Path(sys.argv[3]).read_text(encoding="utf-8").splitlines() if l.startswith("- **`--history`**"))
check_hist_doc(sys.argv[3], cli_ref_hist, ("runs", "summary"))
check_hist_doc(sys.argv[4], pathlib.Path(sys.argv[4]).read_text(encoding="utf-8"), ("runs", "summary"))
check_hist_doc(sys.argv[5], pathlib.Path(sys.argv[5]).read_text(encoding="utf-8"), ("summary",))

# --report itself is unchanged: it still prints the last saved report.
r = run("--report")
assert r.returncode == 0 and r.stdout.startswith(f"Saved: {fields[2][0]}\n") and "\nResult: cleaned=1 " in r.stdout, r

# A malformed line is skipped with one warning; valid records still print.
# (A doubled tab must not collapse into a valid-looking 8-field record.)
history.write_text(raw + "garbage line\n2026-01-01T00:00:00\tcompleted\t01\t0\t0\t0\t0\t0\n"
                   "2026-01-01T00:00:00\tcompleted\t\t1\t0\t0\t0\t0\t0\n", encoding="utf-8")
r = run("--report", "--history", "--json")
assert r.returncode == 0 and len(json.loads(r.stdout)["runs"]) == 3, r
assert r.stderr == "Warning: skipped 3 malformed cleanup history records.\n", r.stderr
assert json.loads(r.stdout)["summary"]["runs"] == 3, r.stdout

# Summary: unhealthy runs (failed>0, interrupted, incomplete, retention_failed, unknown,
# a completed run without a failed counter) are counted, '-' byte counters stay out of
# the sums, malformed lines are excluded, and last_success is the newest healthy run.
summary_seed = [
    "2026-02-01T00:00:00\tcompleted\t2\t0\t0\t5\t100\t1000",
    "2026-02-02T00:00:00\tcompleted\t1\t0\t2\t5\t10\t-",
    "2026-02-03T00:00:00\tnothing_to_clean\t-\t-\t-\t-\t0\t0",
    "2026-02-04T00:00:00\tinterrupted\t-\t-\t-\t-\t-\t-",
    "not\ta\trecord",
    "2026-02-05T00:00:00\tincomplete\t0\t0\t0\t1\t1\t2",
    "2026-02-06T00:00:00\tretention_failed\t1\t0\t0\t1\t3\t4",
    "2026-02-07T00:00:00\tunknown\t-\t-\t-\t-\t-\t-",
    "2026-02-08T00:00:00\tcompleted\t1\t0\t-\t-\t-\t-",
    "2026-02-09T00:00:00\tcompleted\t01\t0\t0\t0\t999\t999",
]
history.write_text("\n".join(summary_seed) + "\n", encoding="utf-8")
r = run("--report", "--history")
assert r.returncode == 0 and r.stderr == "Warning: skipped 2 malformed cleanup history records.\n", r
lines = r.stdout.splitlines()
assert len(lines) == 9, lines
assert lines[1] == ("2026-02-02T00:00:00 completed cleaned=1 skipped=0 failed=2 elapsed=5s "
                    "quarantined_bytes=10 permanent_bytes=-"), lines
assert lines[8] == ("Summary: runs=8 unhealthy=6 quarantined_bytes=114 permanent_bytes=1006 "
                    "last_success=2026-02-03T00:00:00"), lines[8]
r = run("--report", "--history", "--json")
assert r.returncode == 0 and r.stdout.count("\n") == 1, r
doc = json.loads(r.stdout)
assert list(doc) == ["runs", "summary"] and len(doc["runs"]) == 8, doc
assert doc["summary"] == {"runs": 8, "unhealthy_runs": 6, "quarantined_bytes": 114, "permanent_bytes": 1006,
                          "last_success": "2026-02-03T00:00:00"}, doc["summary"]
for key in ("quarantined_bytes", "permanent_bytes"):
    assert doc["summary"][key] == sum(x[key] or 0 for x in doc["runs"]), (key, doc)

# No healthy run, or a newest healthy run without a timestamp: last_success is - / null.
history.write_text("-\tnothing_to_clean\t-\t-\t-\t-\t0\t0\n"
                   "2026-02-10T00:00:00\tinterrupted\t-\t-\t-\t-\t-\t-\n", encoding="utf-8")
r = run("--report", "--history")
assert r.returncode == 0 and r.stdout.splitlines()[-1] == (
    "Summary: runs=2 unhealthy=1 quarantined_bytes=0 permanent_bytes=0 last_success=-"), r
assert r.stdout.splitlines()[0] == (
    "- nothing_to_clean cleaned=- skipped=- failed=- elapsed=- quarantined_bytes=0 permanent_bytes=0"), r
# The untimed record itself prints - in text and "saved": null in JSON.
r = run("--report", "--history", "--json")
assert r.returncode == 0, r
doc = json.loads(r.stdout)
assert doc["runs"][0] == {"saved": None, "result": "nothing_to_clean", "cleaned": None, "skipped": None,
                          "failed": None, "elapsed_seconds": None, "quarantined_bytes": 0,
                          "permanent_bytes": 0}, doc["runs"]
assert doc["runs"][1]["saved"] == "2026-02-10T00:00:00", doc["runs"]
assert doc["summary"] == {"runs": 2, "unhealthy_runs": 1, "quarantined_bytes": 0, "permanent_bytes": 0,
                          "last_success": None}, doc["summary"]
history.write_text("2026-02-10T00:00:00\tinterrupted\t-\t-\t-\t-\t-\t-\n", encoding="utf-8")
r = run("--report", "--history", "--json")
assert r.returncode == 0 and json.loads(r.stdout)["summary"] == {
    "runs": 1, "unhealthy_runs": 1, "quarantined_bytes": 0, "permanent_bytes": 0, "last_success": None}, r

# A byte counter over 18 digits, or a sum past 2^63-1, makes that sum unknown, never wrapped.
big = "9" * 18
history.write_text(f"2026-02-11T00:00:00\tcompleted\t1\t0\t0\t1\t1234567890123456789\t{big}\n"
                   + "".join(f"2026-02-12T00:00:{i:02d}\tcompleted\t1\t0\t0\t1\t5\t{big}\n" for i in range(10)),
                   encoding="utf-8")
r = run("--report", "--history")
assert r.returncode == 0 and r.stdout.splitlines()[-1] == (
    "Summary: runs=11 unhealthy=0 quarantined_bytes=- permanent_bytes=- last_success=2026-02-12T00:00:09"), r
r = run("--report", "--history", "--json")
assert r.returncode == 0 and json.loads(r.stdout)["summary"] == {
    "runs": 11, "unhealthy_runs": 0, "quarantined_bytes": None, "permanent_bytes": None,
    "last_success": "2026-02-12T00:00:09"}, r
# Nine 18-digit counters still fit below 2^63 and are summed exactly.
history.write_text("".join(f"2026-02-13T00:00:{i:02d}\tnothing_to_clean\t-\t-\t-\t-\t{big}\t0\n" for i in range(9)),
                   encoding="utf-8")
r = run("--report", "--history", "--json")
assert r.returncode == 0 and json.loads(r.stdout)["summary"]["quarantined_bytes"] == 9 * int(big), r

# Every line malformed: no records and a runs=0 summary.
history.write_text("garbage\n", encoding="utf-8")
r = run("--report", "--history")
assert r.returncode == 0 and r.stdout == (
    "Summary: runs=0 unhealthy=0 quarantined_bytes=0 permanent_bytes=0 last_success=-\n"), r
r = run("--report", "--history", "--json")
assert r.returncode == 0 and r.stdout == ('{"runs":[],"summary":{"runs":0,"unhealthy_runs":0,"quarantined_bytes":0,'
                                          '"permanent_bytes":0,"last_success":null}}\n'), r

# Cap: a pre-seeded 100-line file keeps the newest 100 records after one more run.
seed = [f"2026-01-01T{i // 60:02d}:{i % 60:02d}:00\tnothing_to_clean\t-\t-\t-\t-\t0\t0" for i in range(100)]
history.write_text("\n".join(seed) + "\n", encoding="utf-8")
clean()
records = history.read_text(encoding="utf-8").splitlines()
assert len(records) == 100, len(records)
assert records[:99] == seed[1:], records[:2]
assert records[99].split("\t")[1] == "nothing_to_clean" and records[99] not in seed, records[99]
r = run("--report", "--history", "--json")
runs = json.loads(r.stdout)["runs"]
assert r.returncode == 0 and len(runs) == 100 and runs[0]["saved"] == "2026-01-01T00:01:00", (r.returncode, runs[:1])

# A failed inline retention (the quarantine base is a regular file) exits 1 and
# records retention_failed, not a healthy result kind.
quarantine_base = home / ".cache" / "linux-cleaner" / "quarantine"
quarantine_base.parent.mkdir(parents=True, exist_ok=True)
quarantine_base.write_text("not a directory\n", encoding="utf-8")
fill()
r = run("--config", str(conf), "--clean", "--force", "--trash-keep-days", "30")
assert r.returncode == 1 and "Retention failed: true" in r.stdout, r
quarantine_base.unlink()
records = history.read_text(encoding="utf-8").splitlines()
assert len(records) == 100 and records[:99] == seed[2:] + [records[98]], records[-2:]
newest = records[99].split("\t")
assert len(newest) == 8 and newest[1] == "retention_failed", newest
r = run("--report", "--history")
assert r.returncode == 0 and r.stderr == "", r
assert r.stdout.splitlines()[-2].startswith(f"{newest[0]} retention_failed cleaned="), r.stdout.splitlines()[-2]
assert r.stdout.splitlines()[-1].startswith("Summary: runs=100 unhealthy=1 "), r.stdout.splitlines()[-1]
r = run("--report", "--history", "--json")
runs = json.loads(r.stdout)["runs"]
assert r.returncode == 0 and r.stderr == "" and len(runs) == 100 and runs[-1]["result"] == "retention_failed", (r, runs[-1:])

# A symlinked history.tsv is never followed or replaced; the run still succeeds.
decoy = work / "decoy.tsv"
decoy.write_text("decoy\n", encoding="utf-8")
history.unlink()
history.symlink_to(decoy)
fill()
r = clean()
assert "Warning: refusing to write the cleanup history; the state path is a symlink." in r.stderr, r.stderr
assert history.is_symlink() and os.readlink(history) == str(decoy), "history symlink was replaced"
assert decoy.read_text(encoding="utf-8") == "decoy\n", "history symlink target was written"
assert not [p.name for p in state_dir.iterdir() if p.name.startswith("history.") and p.name != "history.tsv"], list(state_dir.iterdir())
for args in (("--report", "--history"), ("--report", "--history", "--json")):
    r = run(*args)
    assert r.returncode == 1 and r.stdout == "" and r.stderr == "No cleanup history yet.\n", (args, r)
history.unlink()

# A directory at history.tsv is never replaced or deleted; the run still succeeds
# and still saves its report.
history.mkdir()
(state_dir / "last-report.txt").unlink()
fill()
r = clean()
assert f"Warning: refusing to write the cleanup history; '{history}' is not a regular file." in r.stderr, r.stderr
assert history.is_dir() and not history.is_symlink() and not list(history.iterdir()), "history directory was changed"
assert (state_dir / "last-report.txt").is_file(), "the report was not saved beside a directory history path"
assert not [p.name for p in state_dir.iterdir() if p.name.startswith("history.") and p.name != "history.tsv"], list(state_dir.iterdir())
history.rmdir()

# An unreadable history.tsv is left byte-for-byte unchanged; the run still succeeds.
unreadable_rec = "2026-03-01T00:00:00\tcompleted\t1\t0\t0\t1\t0\t5\n"
history.write_text(unreadable_rec, encoding="utf-8")
history.chmod(0)
try:
    if not os.access(history, os.R_OK):
        fill()
        r = clean()
        assert "Warning: could not read the cleanup history; it was left unchanged." in r.stderr, r.stderr
        assert not [p.name for p in state_dir.iterdir() if p.name.startswith("history.") and p.name != "history.tsv"], list(state_dir.iterdir())
finally:
    history.chmod(0o600)
assert history.read_text(encoding="utf-8") == unreadable_rec, "unreadable history was rewritten"
history.unlink()

# A failed history temp-file creation or rename is non-fatal: one warning, a
# byte-identical history.tsv, a saved report and no leftover temp file.
import shutil

stub_dir = work / "history_stubs"
stub_dir.mkdir()
real_mktemp = shutil.which("mktemp", path=env.get("PATH"))
real_mv = shutil.which("mv", path=env.get("PATH"))
assert real_mktemp and real_mv, (real_mktemp, real_mv)
stub_cases = (
    ("mktemp", f'case "${{!#}}" in */history.*) exit 1 ;; esac\nexec "{real_mktemp}" "$@"\n',
     "Warning: could not create a temporary cleanup history."),
    ("mv", f'case "${{!#}}" in */history.tsv) exit 1 ;; esac\nexec "{real_mv}" "$@"\n',
     "Warning: could not save the cleanup history."),
)
stub_rec = "2026-03-02T00:00:00\tcompleted\t1\t0\t0\t1\t0\t7\n"
stub_env = dict(env, PATH=f"{stub_dir}{os.pathsep}{env.get('PATH', '')}")
try:
    for name, body, warning in stub_cases:
        stub = stub_dir / name
        stub.write_text("#!/usr/bin/env bash\n" + body, encoding="utf-8")
        stub.chmod(0o755)
        history.write_text(stub_rec, encoding="utf-8")
        history.chmod(0o600)
        (state_dir / "last-report.txt").unlink(missing_ok=True)
        fill()
        r = subprocess.run([cleaner, "--config", str(conf), "--clean", "--force"], env=stub_env,
                           capture_output=True, text=True, check=False, timeout=60)
        assert r.returncode == 0, (name, r)
        assert [ln for ln in r.stderr.splitlines() if "cleanup history" in ln] == [warning], (name, r.stderr)
        assert not target.exists(), (name, "the cleanup did not clean the fixture")
        assert history.read_bytes() == stub_rec.encode("utf-8"), (name, history.read_bytes())
        assert (state_dir / "last-report.txt").is_file(), (name, "the report was not saved")
        assert not [p.name for p in state_dir.iterdir() if p.name.startswith("history.") and p.name != "history.tsv"], (name, list(state_dir.iterdir()))
        stub.unlink()
finally:
    shutil.rmtree(stub_dir, ignore_errors=True)
history.unlink()

# --check-health judges the newest healthy record; the printed history and JSON stay unchanged.
from datetime import datetime, timedelta


def stamp(delta_seconds):
    return (datetime.now() + timedelta(seconds=delta_seconds)).strftime("%Y-%m-%dT%H:%M:%S")


healthy_rec = "{}\tcompleted\t1\t0\t0\t1\t0\t5"
failed_rec = "{}\tcompleted\t0\t0\t1\t1\t0\t0"
health_cases = [
    # A recent healthy run followed by a failed one is healthy.
    ([healthy_rec.format(stamp(-120)), failed_rec.format(stamp(-60)),
      stamp(-30) + "\tinterrupted\t-\t-\t-\t-\t-\t-"], "3600", 0, ""),
    # Every record unhealthy.
    ([failed_rec.format(stamp(-60)), stamp(-30) + "\tretention_failed\t1\t0\t0\t1\t3\t4"], "3600", 1,
     "Unhealthy: cleanup history has no healthy run.\n"),
    # The newest healthy run is older than SECONDS, even with a fresh failure after it.
    ([healthy_rec.format(stamp(-7200)), failed_rec.format(stamp(-60))], "3600", 1,
     "Unhealthy: no healthy cleanup run within 3600 seconds.\n"),
    # A future-dated newest healthy run never reads as fresh.
    ([healthy_rec.format(stamp(-60)), healthy_rec.format(stamp(86400))], "3600", 1,
     "Unhealthy: newest healthy run is dated in the future.\n"),
    # A newest healthy run without a timestamp hides no older dated success.
    ([healthy_rec.format(stamp(-60)), "-\tnothing_to_clean\t-\t-\t-\t-\t0\t0"], "3600", 1,
     "Unhealthy: newest healthy run has no recorded time.\n"),
    # A newest healthy run whose timestamp date cannot convert hides no older dated success.
    ([healthy_rec.format(stamp(-60)), healthy_rec.format("2026-13-45T00:00:00")], "3600", 1,
     "Unhealthy: cannot read the newest healthy run time.\n"),
    # The largest window accepts a very old healthy run without overflow.
    ([healthy_rec.format("2000-01-01T00:00:00"), failed_rec.format(stamp(-60))], "9223372036854775807", 0, ""),
    # Malformed lines alone hold no healthy run; the warning still prints first.
    (["garbage"], "3600", 1, "Warning: skipped 1 malformed cleanup history records.\n"
     "Unhealthy: cleanup history has no healthy run.\n"),
]
for records, seconds, code, err in health_cases:
    history.write_text("\n".join(records) + "\n", encoding="utf-8")
    for json_flag in ((), ("--json",)):
        plain = run("--report", "--history", *json_flag)
        assert plain.returncode == 0, (records, plain)
        r = run("--report", "--history", *json_flag, "--check-health", seconds)
        assert r.returncode == code and r.stdout == plain.stdout, (records, json_flag, r, plain)
        assert r.stderr == err and err.startswith(plain.stderr), (records, json_flag, r, plain)
        if json_flag:
            assert list(json.loads(r.stdout)) == ["runs", "summary"], r.stdout
# A healthy history does not make a failed last report healthy: plain --check-health
# still judges the last report alone.
report_file = state_dir / "last-report.txt"
report_backup = report_file.read_bytes()
report_file.write_text(f"Saved: {stamp(-10)}\nResult: cleaned=0 skipped=0 failed=1 elapsed=1s\n", encoding="utf-8")
history.write_text(healthy_rec.format(stamp(-60)) + "\n", encoding="utf-8")
r = run("--report", "--check-health", "3600")
assert r.returncode == 1 and r.stderr == "Unhealthy: cleanup failed (failed=1).\n", r
r = run("--report", "--history", "--check-health", "3600")
assert r.returncode == 0 and r.stderr == "", r
report_file.write_bytes(report_backup)
# A missing history keeps its own message and exit 1.
history.unlink()
for json_flag in ((), ("--json",)):
    r = run("--report", "--history", *json_flag, "--check-health", "3600")
    assert r.returncode == 1 and r.stdout == "" and r.stderr == "No cleanup history yet.\n", r
# A directory at the history path reads as no history; an unreadable file names the path.
# Neither prints an Unhealthy: line under --check-health.
history.mkdir()
for extra in ((), ("--json",), ("--check-health", "3600"), ("--json", "--check-health", "3600")):
    r = run("--report", "--history", *extra)
    assert r.returncode == 1 and r.stdout == "" and r.stderr == "No cleanup history yet.\n", (extra, r)
history.rmdir()
history.write_text(healthy_rec.format(stamp(-60)) + "\n", encoding="utf-8")
history.chmod(0)
try:
    if not os.access(history, os.R_OK):
        unreadable = f"Error: Cannot read cleanup history '{history}'.\n"
        for extra in ((), ("--json",), ("--check-health", "3600"), ("--json", "--check-health", "3600")):
            r = run("--report", "--history", *extra)
            assert r.returncode == 1 and r.stdout == "" and r.stderr == unreadable, (extra, r)
finally:
    history.chmod(0o600)
history.unlink()

# Under LC_ALL=tr_TR.UTF-8 a [a-z] range drops i, so result kinds that contain i
# (interrupted, retention_failed, nothing_to_clean, discovery_incomplete, ...) must
# parse, summarize and judge health exactly as in the harness locale.
if re.search(r"^tr_TR\.utf-?8$", subprocess.run(["locale", "-a"], capture_output=True, text=True,
                                                  check=False).stdout, re.I | re.M):
    tr_env = dict(env, LC_ALL="tr_TR.UTF-8")
    c_env = {k: v for k, v in env.items() if k != "LC_ALL"}

    def run_in(run_env, *args):
        return subprocess.run([cleaner, *args], env=run_env, capture_output=True, text=True, check=False, timeout=60)

    def same_in_both(*args):
        tr, c = run_in(tr_env, *args), run_in(c_env, *args)
        assert (tr.returncode, tr.stdout, tr.stderr) == (c.returncode, c.stdout, c.stderr), (args, tr, c)
        return tr

    tr_seed = summary_seed + ["2026-02-10T00:00:00\tdiscovery_incomplete\t-\t-\t-\t-\t0\t0",
                              "2026-02-11T00:00:00\tskipped_at_or_above_min_free\t-\t-\t-\t-\t0\t0"]
    history.write_text("\n".join(tr_seed) + "\n", encoding="utf-8")
    r = same_in_both("--report", "--history")
    assert r.returncode == 0 and r.stderr == "Warning: skipped 2 malformed cleanup history records.\n", r
    lines = r.stdout.splitlines()
    assert len(lines) == 11, lines
    assert lines[2].startswith("2026-02-03T00:00:00 nothing_to_clean "), lines
    assert lines[3].startswith("2026-02-04T00:00:00 interrupted "), lines
    assert lines[5].startswith("2026-02-06T00:00:00 retention_failed "), lines
    assert lines[8].startswith("2026-02-10T00:00:00 discovery_incomplete "), lines
    assert lines[9].startswith("2026-02-11T00:00:00 skipped_at_or_above_min_free "), lines
    assert lines[10] == ("Summary: runs=10 unhealthy=6 quarantined_bytes=114 permanent_bytes=1006 "
                         "last_success=2026-02-11T00:00:00"), lines[10]
    r = same_in_both("--report", "--history", "--json")
    assert r.returncode == 0 and r.stderr == "Warning: skipped 2 malformed cleanup history records.\n", r
    doc = json.loads(r.stdout)
    assert [x["result"] for x in doc["runs"]] == [
        "completed", "completed", "nothing_to_clean", "interrupted", "incomplete", "retention_failed",
        "unknown", "completed", "discovery_incomplete", "skipped_at_or_above_min_free"], doc["runs"]
    assert doc["summary"] == {"runs": 10, "unhealthy_runs": 6, "quarantined_bytes": 114, "permanent_bytes": 1006,
                              "last_success": "2026-02-11T00:00:00"}, doc["summary"]

    # --check-health judges the same newest healthy record: a fresh discovery_incomplete
    # after an old completed run is healthy; read as malformed, the old run would fail it.
    history.write_text(healthy_rec.format(stamp(-7200)) + "\n"
                       + stamp(-90) + "\tinterrupted\t-\t-\t-\t-\t-\t-\n"
                       + stamp(-60) + "\tdiscovery_incomplete\t-\t-\t-\t-\t0\t0\n"
                       + stamp(-30) + "\tretention_failed\t1\t0\t0\t1\t3\t4\n", encoding="utf-8")
    for json_flag in ((), ("--json",)):
        r = same_in_both("--report", "--history", *json_flag, "--check-health", "3600")
        assert r.returncode == 0 and r.stderr == "", (json_flag, r)
    # A fresh nothing_to_clean alone keeps a tight window healthy past the old completed run.
    history.write_text(healthy_rec.format(stamp(-7200)) + "\n"
                       + stamp(-30) + "\tnothing_to_clean\t-\t-\t-\t-\t0\t0\n", encoding="utf-8")
    r = same_in_both("--report", "--history", "--check-health", "60")
    assert r.returncode == 0 and r.stderr == "", r
    history.unlink()

    # A real forced cleanup under the Turkish locale appends a record both locales parse.
    fill()
    r = run_in(tr_env, "--config", str(conf), "--clean", "--force")
    assert r.returncode == 0, r
    assert not target.exists(), "tr_TR cleanup did not clean the fixture"
    records = history.read_text(encoding="utf-8").splitlines()
    assert len(records) == 1, records
    rec = records[0].split("\t")
    assert len(rec) == 8 and saved_re.match(rec[0]) and rec[1] == "completed", rec
    r = same_in_both("--report", "--history", "--json")
    assert r.returncode == 0 and r.stderr == "", r
    doc = json.loads(r.stdout)
    assert len(doc["runs"]) == 1 and doc["runs"][0]["saved"] == rec[0] and doc["runs"][0]["result"] == "completed", doc
    assert doc["summary"]["runs"] == 1 and doc["summary"]["unhealthy_runs"] == 0, doc["summary"]
    history.unlink()
else:
    print("SKIP: tr_TR.UTF-8 locale not installed; cleanup history Turkish-locale parity not checked.")

# Refusals: --history needs --report and never combines with another mode.
refusals = [
    (("--history",), "Error: --history requires --report.\n"),
    (("--history", "--json"), "Error: --history requires --report.\n"),
    (("--history", "--dry-run"), "Error: --history requires --report.\n"),
    (("--config", str(conf), "--history", "--clean", "--force"), "Error: --history requires --report.\n"),
    (("--history", "--list-sessions"), "Error: --history requires --report.\n"),
    (("--history", "--check-health", "3600"), "Error: --history requires --report.\n"),
]
for args, err in refusals:
    r = run(*args)
    assert r.returncode == 1 and r.stdout == "" and r.stderr == err, (args, r)
for args in (("--report", "--history", "--doctor"), ("--report", "--history", "--list-targets")):
    r = run(*args)
    assert r.returncode == 1 and r.stdout == "" and "cannot be combined with" in r.stderr and "--report" in r.stderr, (args, r)
assert not history.exists(), "a refused run wrote history"
PY
  echo -e "${RED}FAIL: Cleanup run history test failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: cleanup runs append one counters-only history record each (capped at 100, symlink refused, a directory or unreadable history.tsv left unchanged with exit 0), shown oldest first by --report --history in text and JSON; --check-health judges the newest healthy record; --history is refused without --report.${NC}"
echo -e "${GREEN}PASS: under LC_ALL=tr_TR.UTF-8 (when installed) the cleanup history text, JSON, summary and --check-health verdict match the harness locale for result kinds containing i, and a record appended under that locale stays valid.${NC}"

echo -e "\n${BOLD}Test Case: Operation Log And Metrics Outputs Never Overwrite The Cleanup History${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'PY'; then
import os
import pathlib
import subprocess
import sys

cleaner = sys.argv[1]
work = pathlib.Path(sys.argv[2]) / "history_output_overlap"
home = work / "home"
# State lives inside HOME so the operation log reaches the cleaner-state check
# instead of the out-of-$HOME refusal.
state_home = home / ".local" / "state"
state_dir = state_home / "linux-cleaner"
history = state_dir / "history.tsv"
target = home / ".cache" / "overlap-fixture"
conf = work / "c.conf"
home.mkdir(parents=True)
conf.write_text(f"safe|Overlap Fixture|{target}|history overlap fixture|0||\n", encoding="utf-8")

env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_", "JOURNAL_STREAM"))}
env.update(HOME=str(home), XDG_CONFIG_HOME=str(work / "cfg"), XDG_STATE_HOME=str(state_home), NO_COLOR="1")


def run(*args, **extra_env):
    return subprocess.run([cleaner, "--config", str(conf), *args], env=env | extra_env,
                          capture_output=True, text=True, check=False, timeout=60)


def fill():
    target.mkdir(parents=True, exist_ok=True)
    (target / "payload").write_text("payload bytes\n", encoding="utf-8")


def records():
    lines = history.read_text(encoding="utf-8").splitlines()
    assert all(len(line.split("\t")) == 8 for line in lines), lines
    return lines


refusal = "because it overlaps cleaner state at '{}'".format(history)

# Seed one genuine history record.
fill()
r = run("--clean", "--force")
assert r.returncode == 0 and not target.exists(), r
seeded = records()
assert len(seeded) == 1, seeded

# --log and LINUX_CLEANER_METRICS_FILE at history.tsv are refused; the run still
# succeeds and history.tsv only gains this run's own record.
fill()
r = run("--clean", "--force", "--log", str(history), LINUX_CLEANER_METRICS_FILE=str(history))
assert r.returncode == 0 and not target.exists(), r
assert f"Warning: refusing operation log at '{history}' {refusal}." in r.stderr, r.stderr
assert f"Warning: refusing cleanup metrics at '{history}' {refusal}." in r.stderr, r.stderr
after = records()
assert len(after) == 2 and after[0] == seeded[0], after
raw = history.read_bytes()
assert b"mode=" not in raw and b"linux_cleaner_" not in raw, raw

# A dry-run preview metrics file at history.tsv is refused too and leaves it byte-identical.
fill()
before_stat = history.stat()
r = run("--dry-run", LINUX_CLEANER_PREVIEW_METRICS_FILE=str(history))
assert r.returncode == 0, r
assert f"Warning: refusing preview metrics at '{history}' {refusal}." in r.stderr, r.stderr
assert history.read_bytes() == raw and os.path.samestat(history.stat(), before_stat), history.read_bytes()
PY
  echo -e "${RED}FAIL: Output paths overlapping history.tsv test failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --log, LINUX_CLEANER_METRICS_FILE and LINUX_CLEANER_PREVIEW_METRICS_FILE at history.tsv are refused as overlapping cleaner state; the history keeps only genuine records.${NC}"

echo -e "\n${BOLD}Test Case: Doctor Warns On Pre-1970 Mtime And Unreadable Report Age${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'PY'; then
import json
import os
import pathlib
import shutil
import subprocess
import sys

cleaner = sys.argv[1]
work = pathlib.Path(sys.argv[2]) / "doctor_report_age_edge"
home = work / "home"
state_dir = work / "state" / "linux-cleaner"
bin_dir = work / "bin"
home.mkdir(parents=True)
state_dir.mkdir(parents=True)
bin_dir.mkdir(parents=True)

cfg = work / "cleaner.conf"
cfg.write_text("safe|Ok|$HOME/cache|Ok|0||\n", encoding="utf-8")

systemctl_stub = bin_dir / "systemctl"
systemctl_stub.write_text(
    "#!/usr/bin/env bash\n"
    "if [[ \"${1:-}\" == \"--user\" && \"${2:-}\" == \"is-enabled\" ]]; then\n"
    "  case \"${3:-}\" in\n"
    "    linux-cleaner-clean.timer) echo \"${DOC_CLEAN_TIMER:-disabled}\"; exit 0 ;;\n"
    "    linux-cleaner-retention.timer|linux-cleaner-monitor.timer) echo disabled; exit 1 ;;\n"
    "  esac\n"
    "fi\n"
    "exit 1\n",
    encoding="utf-8",
)
systemctl_stub.chmod(0o755)

base_env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
base_env.update(
    HOME=str(home),
    XDG_CONFIG_HOME=str(work / "cfg"),
    XDG_STATE_HOME=str(work / "state"),
    NO_COLOR="1",
    PATH=f"{bin_dir}:{os.environ.get('PATH', '')}",
)

report = state_dir / "last-report.txt"
saved_ts = "2026-01-01T00:00:00"
res_text = "cleaned=1 skipped=0 failed=0 elapsed=2s"
ok_body = f"Saved: {saved_ts}\nResult: {res_text}\n"

def run_doc(args, timer_state="enabled", extra_env=None):
    env = dict(base_env, DOC_CLEAN_TIMER=timer_state)
    if extra_env:
        env.update(extra_env)
    return subprocess.run(
        [cleaner, "--doctor", "--config", str(cfg), *args],
        env=env,
        capture_output=True,
        text=True,
        check=False,
        timeout=30,
    )

def last_line(stdout):
    lines = [l for l in stdout.splitlines() if l.startswith(("INFO: last cleanup:", "WARN: last cleanup:"))]
    assert len(lines) == 1, stdout
    return lines[0]

# 1. Pre-1970 mtime (-86400): stale WARN when clean timer is enabled, INFO when disabled.
report.write_text(ok_body, encoding="utf-8")
subprocess.run(["touch", "-d", "@-86400", str(report)], check=True)

r_neg_txt = run_doc([], timer_state="enabled")
assert r_neg_txt.returncode == 0, r_neg_txt
assert last_line(r_neg_txt.stdout) == f"WARN: last cleanup: {saved_ts} {res_text}", r_neg_txt.stdout

r_neg_strict = run_doc(["--strict"], timer_state="enabled")
assert r_neg_strict.returncode == 1, r_neg_strict

r_neg_sj = run_doc(["--strict", "--json"], timer_state="enabled")
assert r_neg_sj.returncode == 1, r_neg_sj
d_neg = json.loads(r_neg_sj.stdout)
assert d_neg["ready"] is False and d_neg["exit_code"] == 1, d_neg
assert d_neg["last_cleanup"]["status"] == "warn" and d_neg["last_cleanup"]["stale"] is True, d_neg["last_cleanup"]
assert f"last cleanup: {saved_ts} {res_text}" in d_neg["warnings"], d_neg["warnings"]

r_neg_dis = run_doc(["--json"], timer_state="disabled")
assert r_neg_dis.returncode == 0, r_neg_dis
d_neg_dis = json.loads(r_neg_dis.stdout)
assert d_neg_dis["last_cleanup"]["status"] == "ok" and d_neg_dis["last_cleanup"]["stale"] is False, d_neg_dis["last_cleanup"]

# 2. Stub stat that fails (or returns non-integer) on %Y while keeping check_gnu_userland's %u probe working.
real_stat = shutil.which("stat")
assert real_stat, "stat not found on PATH"
stat_stub = bin_dir / "stat"
stat_stub.write_text(
    "#!/usr/bin/env bash\n"
    "for arg in \"$@\"; do\n"
    "  if [[ \"$arg\" == \"%Y\" ]]; then\n"
    "    if [[ \"${STUB_STAT_MODE:-fail}\" == \"garbage\" ]]; then\n"
    "      echo 'not-an-int'\n"
    "      exit 0\n"
    "    fi\n"
    "    exit 1\n"
    "  fi\n"
    "done\n"
    f"exec {real_stat!r} \"$@\"\n",
    encoding="utf-8",
)
stat_stub.chmod(0o755)

report.write_text(ok_body, encoding="utf-8")
expected_age_line = f"WARN: last cleanup: {saved_ts} {res_text}; cannot read report age"
expected_age_warn = f"last cleanup: {saved_ts} {res_text}; cannot read report age"

for mode in ("fail", "garbage"):
    for timer_state in ("enabled", "disabled"):
        extra = {"STUB_STAT_MODE": mode}
        r_txt = run_doc([], timer_state=timer_state, extra_env=extra)
        assert r_txt.returncode == 0, (mode, timer_state, r_txt)
        assert "OK: check_gnu_userland:" in r_txt.stdout, (mode, timer_state, r_txt.stdout)
        assert last_line(r_txt.stdout) == expected_age_line, (mode, timer_state, last_line(r_txt.stdout))

        r_strict = run_doc(["--strict"], timer_state=timer_state, extra_env=extra)
        assert r_strict.returncode == 1, (mode, timer_state, r_strict)

        r_sj = run_doc(["--strict", "--json"], timer_state=timer_state, extra_env=extra)
        assert r_sj.returncode == 1, (mode, timer_state, r_sj)
        dj = json.loads(r_sj.stdout)
        assert dj["gnu_userland"]["ok"] is True, (mode, timer_state, dj["gnu_userland"])
        assert dj["ready"] is False and dj["exit_code"] == 1, (mode, timer_state, dj)
        assert dj["last_cleanup"]["status"] == "warn" and dj["last_cleanup"]["stale"] is False, (mode, timer_state, dj["last_cleanup"])
        assert expected_age_warn in dj["warnings"], (mode, timer_state, dj["warnings"])
PY
  echo -e "${RED}FAIL: Doctor pre-1970 mtime / unreadable report age test failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --doctor treats pre-1970 negative report mtime as stale when clean timer is enabled and warns with '; cannot read report age' on stat failure.${NC}"

# Runbook validator: lowercase env typos, .SH ENVIRONMENT-only man matching, and aur/aurgen.install.yaml coverage.
echo -e "\n${BOLD}Test Case: Runbook Validator Lowercase Env, ENVIRONMENT Scope, And AUR Install Messages${NC}"
setup_mock_env
val2_bin="$TEST_ENV_DIR/val2-bin"
val2_copy="$TEST_ENV_DIR/val2-copy"
mkdir -p "$val2_bin" "$val2_copy/scripts" "$val2_copy/aur"
for tool in bash dirname basename cat grep sort; do
  ln -s "$(type -P "$tool")" "$val2_bin/$tool"
done
cp -R "$SCRIPT_DIR/cleaner.sh" "$SCRIPT_DIR/cleaner.1" "$SCRIPT_DIR/RUNBOOK.md" "$SCRIPT_DIR/examples" "$val2_copy/"
cp "$SCRIPT_DIR/aur/aurgen.install.yaml" "$val2_copy/aur/"
cp "$SCRIPT_DIR/scripts/validate-runbook-examples.sh" "$val2_copy/scripts/"

val2_reset() {
  cp "$SCRIPT_DIR/RUNBOOK.md" "$val2_copy/RUNBOOK.md"
  cp "$SCRIPT_DIR/cleaner.1" "$val2_copy/cleaner.1"
  cp "$SCRIPT_DIR/aur/aurgen.install.yaml" "$val2_copy/aur/aurgen.install.yaml"
}

val2_run() {
  local log_file="$1"
  local extra_locale="${2:-}"
  local rc=0
  if [[ -n "$extra_locale" ]]; then
    env -i HOME="$MOCK_HOME" PATH="$val2_bin" LC_ALL="$extra_locale" \
      bash "$val2_copy/scripts/validate-runbook-examples.sh" > "$log_file" 2>&1 || rc=$?
  else
    env -i HOME="$MOCK_HOME" PATH="$val2_bin" \
      bash "$val2_copy/scripts/validate-runbook-examples.sh" > "$log_file" 2>&1 || rc=$?
  fi
  return "$rc"
}

# Baseline clean copy passes.
val2_reset
if ! val2_run "$TEST_ENV_DIR/val2_ok.log"; then
  echo -e "${RED}FAIL: runbook validator failed on clean repository copy.${NC}"
  cat "$TEST_ENV_DIR/val2_ok.log"
  exit 1
fi

# 1. Lowercase env key must fail rather than being silently dropped.
val2_reset
printf '\n    LINUX_CLEANER_trash=1 cleaner --dry-run\n' >> "$val2_copy/RUNBOOK.md"
if val2_run "$TEST_ENV_DIR/val2_lower.log" \
   || ! grep -qxF 'missing in cleaner.1: LINUX_CLEANER_trash' "$TEST_ENV_DIR/val2_lower.log"; then
  echo -e "${RED}FAIL: runbook validator did not reject LINUX_CLEANER_trash.${NC}"
  cat "$TEST_ENV_DIR/val2_lower.log"
  exit 1
fi

# 2. Trailing lowercase letter must fail rather than truncating to LINUX_CLEANER_TRASH.
val2_reset
printf '\n    LINUX_CLEANER_TRASHs=1 cleaner --dry-run\n' >> "$val2_copy/RUNBOOK.md"
if val2_run "$TEST_ENV_DIR/val2_suffix.log" \
   || ! grep -qxF 'missing in cleaner.1: LINUX_CLEANER_TRASHs' "$TEST_ENV_DIR/val2_suffix.log"; then
  echo -e "${RED}FAIL: runbook validator truncated LINUX_CLEANER_TRASHs.${NC}"
  cat "$TEST_ENV_DIR/val2_suffix.log"
  exit 1
fi
if grep -qiE '^tr_TR\.utf-?8$' < <(locale -a 2>/dev/null); then
  if val2_run "$TEST_ENV_DIR/val2_suffix_tr.log" "tr_TR.UTF-8" \
     || ! grep -qxF 'missing in cleaner.1: LINUX_CLEANER_TRASHs' "$TEST_ENV_DIR/val2_suffix_tr.log"; then
    echo -e "${RED}FAIL: runbook validator truncated LINUX_CLEANER_TRASHs under tr_TR.UTF-8.${NC}"
    cat "$TEST_ENV_DIR/val2_suffix_tr.log"
    exit 1
  fi
fi

# 3. Env name appearing only outside .SH ENVIRONMENT must not satisfy the man check.
val2_reset
awk '
  /^\.SH OPTIONS$/ { print; print ".B LINUX_CLEANER_OPTIONS_ONLY"; next }
  { print }
' "$SCRIPT_DIR/cleaner.1" > "$val2_copy/cleaner.1"
printf '\n    LINUX_CLEANER_OPTIONS_ONLY=1 cleaner --dry-run\n' >> "$val2_copy/RUNBOOK.md"
if val2_run "$TEST_ENV_DIR/val2_outside_env.log" \
   || ! grep -qxF 'missing in cleaner.1: LINUX_CLEANER_OPTIONS_ONLY' "$TEST_ENV_DIR/val2_outside_env.log"; then
  echo -e "${RED}FAIL: runbook validator accepted env name mentioned outside .SH ENVIRONMENT.${NC}"
  cat "$TEST_ENV_DIR/val2_outside_env.log"
  exit 1
fi

# 4. Env name appearing inside .SH ENVIRONMENT only in prose (not a .B LINUX_CLEANER_ line) must fail.
val2_reset
awk '
  /^\.SH ENVIRONMENT$/ { print; print ".BR LINUX_CLEANER_PROSE_ONLY"; next }
  { print }
' "$SCRIPT_DIR/cleaner.1" > "$val2_copy/cleaner.1"
printf '\n    LINUX_CLEANER_PROSE_ONLY=1 cleaner --dry-run\n' >> "$val2_copy/RUNBOOK.md"
if val2_run "$TEST_ENV_DIR/val2_prose_env.log" \
   || ! grep -qxF 'missing in cleaner.1: LINUX_CLEANER_PROSE_ONLY' "$TEST_ENV_DIR/val2_prose_env.log"; then
  echo -e "${RED}FAIL: runbook validator accepted non-.B env mention inside .SH ENVIRONMENT.${NC}"
  cat "$TEST_ENV_DIR/val2_prose_env.log"
  exit 1
fi

# 5. Mistyped flag in aur/aurgen.install.yaml must fail.
val2_reset
printf "      - '    Preview: cleaner --no-such-aur-flag'\n" >> "$val2_copy/aur/aurgen.install.yaml"
if val2_run "$TEST_ENV_DIR/val2_aur_flag.log" \
   || ! grep -qxF 'missing in help: --no-such-aur-flag' "$TEST_ENV_DIR/val2_aur_flag.log"; then
  echo -e "${RED}FAIL: runbook validator did not reject mistyped flag in aur/aurgen.install.yaml.${NC}"
  cat "$TEST_ENV_DIR/val2_aur_flag.log"
  exit 1
fi

# 6. Mistyped env key in aur/aurgen.install.yaml must fail.
val2_reset
printf "      - '    Set LINUX_CLEANER_TRASHs=1 before enabling.'\n" >> "$val2_copy/aur/aurgen.install.yaml"
if val2_run "$TEST_ENV_DIR/val2_aur_env.log" \
   || ! grep -qxF 'missing in cleaner.1: LINUX_CLEANER_TRASHs' "$TEST_ENV_DIR/val2_aur_env.log"; then
  echo -e "${RED}FAIL: runbook validator did not reject mistyped env key in aur/aurgen.install.yaml.${NC}"
  cat "$TEST_ENV_DIR/val2_aur_env.log"
  exit 1
fi
echo -e "${GREEN}PASS: runbook validator rejects lowercase env typos, non-ENVIRONMENT man mentions, and invalid flags/env keys in aur/aurgen.install.yaml.${NC}"

if [[ "$EUID" -ne 0 ]]; then
  # Git-tracked guard fails closed on malformed repo config, broken worktree gitdir,
  # malformed bare repo config, and corrupt HEAD, and isolates global/env git config.
  echo -e "\n${BOLD}Test Case: Git-Tracked Guard Fails Closed On Broken Config/Gitdir And Isolates Global Config${NC}"
  setup_mock_env
  mkdir -p "$MOCK_HOME/badcfg/build" "$MOCK_HOME/brokenwt/build" "$MOCK_HOME/corrupt_head/build" "$MOCK_HOME/plain-build"
  printf 'source\n' > "$MOCK_HOME/badcfg/build/tracked.c"
  printf 'source\n' > "$MOCK_HOME/brokenwt/build/tracked.c"
  printf 'source\n' > "$MOCK_HOME/corrupt_head/build/tracked.c"
  printf 'output\n' > "$MOCK_HOME/plain-build/output.bin"
  (
    # shellcheck disable=SC2030,SC2031  # deliberately local: this ( ... ) subshell isolates HOME and git config
    export HOME="$MOCK_HOME" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
    git init -q "$MOCK_HOME/badcfg"
    git -C "$MOCK_HOME/badcfg" config user.name 'Cleaner Test'
    git -C "$MOCK_HOME/badcfg" config user.email 'cleaner-test@example.invalid'
    git -C "$MOCK_HOME/badcfg" add -- build/tracked.c
    git -C "$MOCK_HOME/badcfg" -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -qm 'Track file'
    git init -q --bare "$MOCK_HOME/bare_bad.git"
    git init -q "$MOCK_HOME/corrupt_head"
    git -C "$MOCK_HOME/corrupt_head" config user.name 'Cleaner Test'
    git -C "$MOCK_HOME/corrupt_head" config user.email 'cleaner-test@example.invalid'
    git -C "$MOCK_HOME/corrupt_head" add -- build/tracked.c
    git -C "$MOCK_HOME/corrupt_head" -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -qm 'Track file'
  )
  printf '[broken\n' > "$MOCK_HOME/badcfg/.git/config"
  printf 'gitdir: /nonexistent/worktree\n' > "$MOCK_HOME/brokenwt/.git"
  printf '[broken\n' > "$MOCK_HOME/bare_bad.git/config"
  printf 'not-a-valid-head\n' > "$MOCK_HOME/corrupt_head/.git/HEAD"
  cat > "$TEST_ENV_DIR/git_failclosed.conf" <<'GIT_FAILCLOSED'
safe|Bad Repo Config Dir|$HOME/badcfg/build|Repo with malformed .git/config|0||
safe|Bad Repo Config File|$HOME/badcfg/build/tracked.c|File in repo with malformed .git/config|0||
safe|Broken Gitdir WT|$HOME/brokenwt/build|Worktree with broken gitdir file|0||
safe|Bad Bare Repo|$HOME/bare_bad.git|Bare repo with malformed config|0||
safe|Corrupt Head Repo|$HOME/corrupt_head/build|Repo with corrupt HEAD|0||
safe|Plain Non-Repo|$HOME/plain-build|Outside any repository|0||
GIT_FAILCLOSED
  export GIT_CEILING_DIRECTORIES="$TEST_ENV_DIR"
  if ! run_test_case "Git-Tracked Guard Broken Config/Gitdir JSON" 0 "git_failclosed_json.log" \
       --config "$TEST_ENV_DIR/git_failclosed.conf" --json --dry-run \
     || ! python3 - "$TEST_ENV_DIR/git_failclosed_json.log" "$MOCK_HOME" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
home = sys.argv[2]
targets = {t["path"]: t for t in data["targets"]}
for rel in ("/badcfg/build", "/badcfg/build/tracked.c", "/brokenwt/build", "/bare_bad.git", "/corrupt_head/build"):
    t = targets[home + rel]
    assert t["status"] == "skipped", t
    assert t["reason"] == "git-tracked check failed", t
    assert t["bytes"] == 0, t
assert targets[home + "/plain-build"]["status"] == "found", targets[home + "/plain-build"]
PY
  then
    unset GIT_CEILING_DIRECTORIES
    echo -e "${RED}FAIL: Broken repo config/gitdir/bare/HEAD targets did not fail closed in JSON dry-run.${NC}"
    cat "$TEST_ENV_DIR/git_failclosed_json.log"
    exit 1
  fi
  if ! run_test_case "Git-Tracked Guard Broken Config/Gitdir Force" 0 "git_failclosed_force.log" \
       --config "$TEST_ENV_DIR/git_failclosed.conf" --force \
     || ! grep -qF "[SKIP] Bad Repo Config Dir: skipped: git-tracked check failed." "$TEST_ENV_DIR/git_failclosed_force.log" \
     || ! grep -qF "[SKIP] Bad Repo Config File: skipped: git-tracked check failed." "$TEST_ENV_DIR/git_failclosed_force.log" \
     || ! grep -qF "[SKIP] Broken Gitdir WT: skipped: git-tracked check failed." "$TEST_ENV_DIR/git_failclosed_force.log" \
     || ! grep -qF "[SKIP] Bad Bare Repo: skipped: git-tracked check failed." "$TEST_ENV_DIR/git_failclosed_force.log" \
     || ! grep -qF "[SKIP] Corrupt Head Repo: skipped: git-tracked check failed." "$TEST_ENV_DIR/git_failclosed_force.log" \
     || [[ ! -f "$MOCK_HOME/badcfg/build/tracked.c" || ! -f "$MOCK_HOME/brokenwt/build/tracked.c" \
        || ! -d "$MOCK_HOME/bare_bad.git/objects" || ! -f "$MOCK_HOME/corrupt_head/build/tracked.c" \
        || -e "$MOCK_HOME/plain-build" ]]; then
    unset GIT_CEILING_DIRECTORIES
    echo -e "${RED}FAIL: Broken repo config/gitdir/bare/HEAD target was deleted or did not report skip.${NC}"
    cat "$TEST_ENV_DIR/git_failclosed_force.log"
    exit 1
  fi

  # Malformed $HOME/.gitconfig (and bogus GIT_CONFIG_COUNT/GIT_CONFIG_PARAMETERS) must not
  # blind the guard or block cleanup of unrelated non-repo targets.
  bad_home="$TEST_ENV_DIR/bad_gitconfig_home"
  mkdir -p "$bad_home/repo/build" "$bad_home/plain-build"
  printf 'source\n' > "$bad_home/repo/build/tracked.c"
  printf 'output\n' > "$bad_home/plain-build/output.bin"
  (
    # shellcheck disable=SC2030,SC2031  # deliberately local: this ( ... ) subshell isolates HOME and git config
    export HOME="$bad_home" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
    git init -q "$bad_home/repo"
    git -C "$bad_home/repo" config user.name 'Cleaner Test'
    git -C "$bad_home/repo" config user.email 'cleaner-test@example.invalid'
    git -C "$bad_home/repo" add -- build/tracked.c
    git -C "$bad_home/repo" -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -qm 'Track file'
  )
  printf '[broken\n' > "$bad_home/.gitconfig"
  cat > "$TEST_ENV_DIR/git_bad_home.conf" <<'GIT_BAD_HOME'
safe|Bad Home Repo|$HOME/repo/build|Valid repo under malformed HOME/.gitconfig|0||
safe|Bad Home Plain|$HOME/plain-build|Non-repo under malformed HOME/.gitconfig|0||
GIT_BAD_HOME
  bad_home_ec=0
  GIT_CONFIG_COUNT=bad GIT_CONFIG_PARAMETERS='broken' \
    PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$bad_home" \
    "$CLEANER_SH" --config "$TEST_ENV_DIR/git_bad_home.conf" --force \
    < /dev/null > "$TEST_ENV_DIR/git_bad_home.log" 2>&1 || bad_home_ec=$?
  unset GIT_CEILING_DIRECTORIES
  if [[ "$bad_home_ec" -ne 0 ]] \
     || ! grep -qF "[SKIP] Bad Home Repo: skipped: contains 1 git-tracked file(s) under '$bad_home/repo/build'." "$TEST_ENV_DIR/git_bad_home.log" \
     || [[ ! -f "$bad_home/repo/build/tracked.c" || -e "$bad_home/plain-build" ]]; then
    echo -e "${RED}FAIL: Malformed HOME/.gitconfig or env git config broke git-tracked guard or plain cleanup (ec=$bad_home_ec).${NC}"
    cat "$TEST_ENV_DIR/git_bad_home.log"
    exit 1
  fi
  echo -e "${GREEN}PASS: Broken repo config, broken gitdir, bare config, corrupt HEAD fail closed, and malformed HOME/.gitconfig is isolated.${NC}"
else
  echo -e "${YELLOW}SKIP: Broken repository and Git config isolation checks require a non-root user.${NC}"
fi

# action:* rows ignore --exclude/--exclude-from so preview sizing and credited bytes agree,
# while subsequent ordinary rows still apply file-level exclusions.
echo -e "\n${BOLD}Test Case: Action Rows Ignore File-Level Exclusions So Preview And Run Agree${NC}"
setup_mock_env
mkdir -p "$TEST_ENV_DIR/bin_act_excl" "$MOCK_HOME/act_apt" "$MOCK_HOME/act_pac" "$MOCK_HOME/ord_after" \
  "$MOCK_HOME/act_trash/files" "$MOCK_HOME/act_trash/info"
cat > "$TEST_ENV_DIR/bin_act_excl/apt-get" <<'MOCK_APT_EXCL'
#!/usr/bin/env bash
rm -rf -- "$MOCK_ACT_APT_DIR"
exit 0
MOCK_APT_EXCL
cat > "$TEST_ENV_DIR/bin_act_excl/paccache" <<'MOCK_PAC_EXCL'
#!/usr/bin/env bash
rm -f -- "$MOCK_ACT_PAC_DIR"/old.pkg.tar.zst
exit 0
MOCK_PAC_EXCL
chmod +x "$TEST_ENV_DIR/bin_act_excl/apt-get" "$TEST_ENV_DIR/bin_act_excl/paccache"

dd if=/dev/zero of="$MOCK_HOME/act_apt/old.pkg.tar.zst" bs=1024 count=8 2>/dev/null
printf 'keep\n' > "$MOCK_HOME/act_apt/meta.txt"
dd if=/dev/zero of="$MOCK_HOME/act_pac/old.pkg.tar.zst" bs=1024 count=8 2>/dev/null
dd if=/dev/zero of="$MOCK_HOME/act_pac/keep.pkg.tar.zst" bs=1024 count=4 2>/dev/null
dd if=/dev/zero of="$MOCK_HOME/ord_after/keep.pkg.tar.zst" bs=1024 count=8 2>/dev/null
printf 'clean\n' > "$MOCK_HOME/ord_after/drop.tmp"
dd if=/dev/zero of="$MOCK_HOME/act_trash/files/old.pkg.tar.zst" bs=1024 count=2 2>/dev/null
printf '[Trash Info]\nPath=/tmp/old.pkg.tar.zst\nDeletionDate=2020-01-01T00:00:00\n' \
  > "$MOCK_HOME/act_trash/info/old.pkg.tar.zst.trashinfo"
printf '*.pkg.tar.zst\n' > "$TEST_ENV_DIR/act_excl.patterns"

cat > "$TEST_ENV_DIR/act_excl.conf" <<'ACT_EXCL_CONF'
medium|Mock Apt Action|$HOME/act_apt|Mock apt clean|0||action:apt_clean
medium|Mock Pac Action|$HOME/act_pac|Mock paccache keep1|0||action:paccache_keep1
safe|Mock Trash Action|$HOME/act_trash|Mock trash expire|30||action:trash_expire
safe|Ordinary After Action|$HOME/ord_after|Ordinary sibling target|0||
ACT_EXCL_CONF

act_excl_run() {
  local out_file="$1"
  shift
  local rc=0
  MOCK_ACT_APT_DIR="$MOCK_HOME/act_apt" MOCK_ACT_PAC_DIR="$MOCK_HOME/act_pac" \
    PATH="$TEST_ENV_DIR/bin_act_excl:$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
    "$CLEANER_SH" --config "$TEST_ENV_DIR/act_excl.conf" --risk medium "$@" \
    < /dev/null > "$out_file" 2>"${out_file}.err" || rc=$?
  return "$rc"
}

if ! act_excl_run "$TEST_ENV_DIR/act_excl_base.json" --dry-run --json \
   || ! act_excl_run "$TEST_ENV_DIR/act_excl_cli.json" --dry-run --json --exclude '*.pkg.tar.zst' \
   || ! act_excl_run "$TEST_ENV_DIR/act_excl_from.json" --dry-run --json --exclude-from "$TEST_ENV_DIR/act_excl.patterns" \
   || ! act_excl_run "$TEST_ENV_DIR/act_excl_apt_run.json" --force --json --only-target-exact 'Mock Apt Action' --exclude '*.pkg.tar.zst' \
   || ! act_excl_run "$TEST_ENV_DIR/act_excl_pac_run.json" --force --json --only-target-exact 'Mock Pac Action' --exclude-from "$TEST_ENV_DIR/act_excl.patterns" \
   || ! act_excl_run "$TEST_ENV_DIR/act_excl_trash_run.json" --force --json --only-target-exact 'Mock Trash Action' --exclude '*.pkg.tar.zst' \
   || ! python3 - "$TEST_ENV_DIR/act_excl_base.json" "$TEST_ENV_DIR/act_excl_cli.json" \
        "$TEST_ENV_DIR/act_excl_from.json" "$TEST_ENV_DIR/act_excl_apt_run.json" \
        "$TEST_ENV_DIR/act_excl_pac_run.json" "$TEST_ENV_DIR/act_excl_trash_run.json" <<'PY'
import json, sys
base = {t["name"]: t for t in json.load(open(sys.argv[1]))["targets"]}
cli = {t["name"]: t for t in json.load(open(sys.argv[2]))["targets"]}
frm = {t["name"]: t for t in json.load(open(sys.argv[3]))["targets"]}
apt_run = json.load(open(sys.argv[4]))
pac_run = json.load(open(sys.argv[5]))
trash_run = json.load(open(sys.argv[6]))

for name in ("Mock Apt Action", "Mock Pac Action", "Mock Trash Action"):
    assert base[name]["status"] == "found", base[name]
    assert cli[name]["bytes"] == base[name]["bytes"] and cli[name]["bytes"] >= 2048, (name, cli[name], base[name])
    assert frm[name]["bytes"] == base[name]["bytes"], (name, frm[name], base[name])

# Full-dir mock action credits the exact dry-run --json bytes under the same --exclude.
assert apt_run["permanent_bytes"] == cli["Mock Apt Action"]["bytes"], (apt_run, cli["Mock Apt Action"])
# Partial-prune mock paccache credits the exact 8192-byte pruned file instead of 0.
assert pac_run["permanent_bytes"] == 8192, pac_run
# Built-in action:trash_expire credits the exact dry-run --json bytes under --exclude.
assert trash_run["permanent_bytes"] == cli["Mock Trash Action"]["bytes"], (trash_run, cli["Mock Trash Action"])
# Ordinary target right after action:* rows still applies --exclude and --exclude-from.
assert cli["Ordinary After Action"]["bytes"] == 6, cli["Ordinary After Action"]
assert frm["Ordinary After Action"]["bytes"] == 6, frm["Ordinary After Action"]
assert cli["Ordinary After Action"]["bytes"] < base["Ordinary After Action"]["bytes"]
PY
then
  echo -e "${RED}FAIL: action:* rows did not ignore --exclude/--exclude-from consistently between preview and run.${NC}"
  head -n 40 "$TEST_ENV_DIR"/act_excl_*.json "$TEST_ENV_DIR"/act_excl_*.json.err
  exit 1
fi
echo -e "${GREEN}PASS: action:* rows ignore --exclude/--exclude-from so dry-run sizing and credited bytes agree while ordinary rows still exclude.${NC}"

# Invalid install paths must fail before creating or removing anything in or beside DESTDIR.
echo -e "\n${BOLD}Test Case: Installer Non-Empty Absolute Path Variable Validation${NC}"
setup_mock_env
path_installers=(install.sh)
command -v make >/dev/null 2>&1 && path_installers+=(make)
path_cwd="$TEST_ENV_DIR/path_guard_cwd"
mkdir -p "$path_cwd/rel/path"
printf 'keep-cwd\n' > "$path_cwd/rel/path/cleaner"

for path_var in PREFIX BINDIR SYSCONFDIR MANDIR DATADIR SYSTEMDUSERUNITDIR; do
  for path_bad in '' 'rel/path' '.' '/../path_guard_cwd/rel/path' '/..'; do
    path_error='must be a non-empty absolute path'
    [[ "$path_bad" == /* ]] && path_error="must not contain '..' components"
    for path_inst in "${path_installers[@]}"; do
      path_modes=(env)
      [[ "$path_inst" == make ]] && path_modes=(env cli)
      for path_mode in "${path_modes[@]}"; do
        # 1. install must fail non-zero and create neither DESTDIR nor files in $PWD.
        path_in_root="$TEST_ENV_DIR/path_guard_in"
        rm -rf "$path_in_root"
        path_in_rc=0
        if [[ "$path_inst" == install.sh ]]; then
          (
            cd "$path_cwd"
            env "$path_var=$path_bad" DESTDIR="$path_in_root" \
              sh "$SCRIPT_DIR/install.sh" install
          ) > "$TEST_ENV_DIR/path_guard.log" 2>&1 || path_in_rc=$?
        elif [[ "$path_mode" == env ]]; then
          (
            cd "$path_cwd"
            env "$path_var=$path_bad" \
              make -s -C "$SCRIPT_DIR" install DESTDIR="$path_in_root"
          ) > "$TEST_ENV_DIR/path_guard.log" 2>&1 || path_in_rc=$?
        else
          (
            cd "$path_cwd"
            make -s -C "$SCRIPT_DIR" install DESTDIR="$path_in_root" "$path_var=$path_bad"
          ) > "$TEST_ENV_DIR/path_guard.log" 2>&1 || path_in_rc=$?
        fi
        if [[ "$path_in_rc" -eq 0 ]] || { [[ "$path_inst" == install.sh ]] && [[ "$path_in_rc" -ne 1 ]]; } \
           || [[ -e "$path_in_root" ]] \
           || [[ -e "$path_cwd/bin" ]] || [[ -e "$path_cwd/share" ]] || [[ -e "$path_cwd/etc" ]] \
           || ! grep -qxF 'keep-cwd' "$path_cwd/rel/path/cleaner" \
           || ! grep -qF "$path_error" "$TEST_ENV_DIR/path_guard.log"; then
          echo -e "${RED}FAIL: $path_inst ($path_mode) install accepted $path_var='$path_bad' or touched filesystem (rc=$path_in_rc).${NC}"
          cat "$TEST_ENV_DIR/path_guard.log"
          exit 1
        fi

        # 2. uninstall must fail non-zero and remove nothing in DESTDIR or $PWD.
        path_un_root="$TEST_ENV_DIR/path_guard_un"
        rm -rf "$path_un_root"
        mkdir -p "$path_un_root/usr/bin" "$path_un_root/usr/local/bin" \
          "$path_un_root/etc/linux-cleaner" "$path_un_root/rel/path"
        printf 'keep-root\n' > "$path_un_root/cleaner"
        printf 'keep-usr\n' > "$path_un_root/usr/bin/cleaner"
        printf 'keep-local\n' > "$path_un_root/usr/local/bin/cleaner"
        printf 'keep-ex\n' > "$path_un_root/etc/linux-cleaner/cleaner.conf.example"
        printf 'keep-rel\n' > "$path_un_root/rel/path/cleaner"
        path_un_rc=0
        if [[ "$path_inst" == install.sh ]]; then
          (
            cd "$path_cwd"
            env "$path_var=$path_bad" DESTDIR="$path_un_root" \
              sh "$SCRIPT_DIR/install.sh" uninstall
          ) > "$TEST_ENV_DIR/path_guard_un.log" 2>&1 || path_un_rc=$?
        elif [[ "$path_mode" == env ]]; then
          (
            cd "$path_cwd"
            env "$path_var=$path_bad" \
              make -s -C "$SCRIPT_DIR" uninstall DESTDIR="$path_un_root"
          ) > "$TEST_ENV_DIR/path_guard_un.log" 2>&1 || path_un_rc=$?
        else
          (
            cd "$path_cwd"
            make -s -C "$SCRIPT_DIR" uninstall DESTDIR="$path_un_root" "$path_var=$path_bad"
          ) > "$TEST_ENV_DIR/path_guard_un.log" 2>&1 || path_un_rc=$?
        fi
        if [[ "$path_un_rc" -eq 0 ]] || { [[ "$path_inst" == install.sh ]] && [[ "$path_un_rc" -ne 1 ]]; } \
           || [[ ! -f "$path_un_root/cleaner" ]] \
           || [[ ! -f "$path_un_root/usr/bin/cleaner" ]] \
           || [[ ! -f "$path_un_root/usr/local/bin/cleaner" ]] \
           || [[ ! -f "$path_un_root/etc/linux-cleaner/cleaner.conf.example" ]] \
           || [[ ! -f "$path_un_root/rel/path/cleaner" ]] \
           || [[ ! -f "$path_cwd/rel/path/cleaner" ]] \
           || ! grep -qF "$path_error" "$TEST_ENV_DIR/path_guard_un.log"; then
          echo -e "${RED}FAIL: $path_inst ($path_mode) uninstall accepted $path_var='$path_bad' or removed files (rc=$path_un_rc).${NC}"
          cat "$TEST_ENV_DIR/path_guard_un.log"
          exit 1
        fi
      done
    done
  done
done

# 3. make install-man also enforces check-paths.
if command -v make >/dev/null 2>&1; then
  for man_pair in 'MANDIR|' 'MANDIR|rel/man' 'PREFIX|' 'MANDIR|/./../path_guard_cwd'; do
    man_var="${man_pair%%|*}"
    man_val="${man_pair#*|}"
    man_error='must be a non-empty absolute path'
    [[ "$man_val" == /* ]] && man_error="must not contain '..' components"
    man_root="$TEST_ENV_DIR/path_guard_man"
    rm -rf "$man_root"
    man_rc=0
    env "$man_var=$man_val" make -s -C "$SCRIPT_DIR" install-man DESTDIR="$man_root" \
      > "$TEST_ENV_DIR/path_guard_man.log" 2>&1 || man_rc=$?
    if [[ "$man_rc" -eq 0 ]] || [[ -e "$man_root" || -e "$path_cwd/man1" ]] \
       || ! grep -qF "$man_error" "$TEST_ENV_DIR/path_guard_man.log"; then
      echo -e "${RED}FAIL: make install-man accepted $man_var='$man_val' or created DESTDIR (rc=$man_rc).${NC}"
      cat "$TEST_ENV_DIR/path_guard_man.log"
      exit 1
    fi
  done
fi

# 4. Positive control: unset defaults and valid absolute overrides still install and uninstall cleanly.
for path_inst in "${path_installers[@]}"; do
  ok_root="$TEST_ENV_DIR/path_guard_ok_$path_inst"
  rm -rf "$ok_root"
  if [[ "$path_inst" == install.sh ]]; then
    env -u PREFIX -u BINDIR -u SYSCONFDIR -u MANDIR -u DATADIR -u SYSTEMDUSERUNITDIR \
      DESTDIR="$ok_root" sh "$SCRIPT_DIR/install.sh" install > "$TEST_ENV_DIR/path_ok.log" 2>&1
    env -u PREFIX -u BINDIR -u SYSCONFDIR -u MANDIR -u DATADIR -u SYSTEMDUSERUNITDIR \
      DESTDIR="$ok_root" sh "$SCRIPT_DIR/install.sh" uninstall >> "$TEST_ENV_DIR/path_ok.log" 2>&1
  else
    env -u PREFIX -u BINDIR -u SYSCONFDIR -u MANDIR -u DATADIR -u SYSTEMDUSERUNITDIR \
      make -s -C "$SCRIPT_DIR" install DESTDIR="$ok_root" > "$TEST_ENV_DIR/path_ok.log" 2>&1
    env -u PREFIX -u BINDIR -u SYSCONFDIR -u MANDIR -u DATADIR -u SYSTEMDUSERUNITDIR \
      make -s -C "$SCRIPT_DIR" uninstall DESTDIR="$ok_root" >> "$TEST_ENV_DIR/path_ok.log" 2>&1
  fi
  if [[ -e "$ok_root/usr/local/bin/cleaner" ]] || [[ ! -f "$ok_root/etc/linux-cleaner/cleaner.conf" ]]; then
    echo -e "${RED}FAIL: $path_inst unset default install/uninstall did not succeed cleanly.${NC}"
    cat "$TEST_ENV_DIR/path_ok.log"
    exit 1
  fi
done
echo -e "${GREEN}PASS: Makefile and install.sh reject empty, relative, and parent-traversing staged paths before touching the filesystem.${NC}"

echo -e "\n${BOLD}Test Case: Literal Installer Names And Directories${NC}"
setup_mock_env
literal_installers=(install.sh)
command -v make >/dev/null 2>&1 && literal_installers+=(make-env make-cli)
run_literal_installer() {
  local entry=$1 action=$2
  shift 2
  case "$entry" in
    install.sh) env "$@" sh "$SCRIPT_DIR/install.sh" "$action" ;;
    make-env) env "$@" make -s -k -j2 -C "$SCRIPT_DIR" "$action" ;;
    make-cli) make -s -k -j2 -C "$SCRIPT_DIR" "$action" "$@" ;;
  esac
}

# Both the staging root and install directories contain literal shell and Make syntax.
literal_ref="\$(true)"
literal_dir="/space 'single' \"double\" \$x $literal_ref \\path"
for literal_inst in "${literal_installers[@]}"; do
  literal_root="$TEST_ENV_DIR/$literal_inst"
  literal_log="$TEST_ENV_DIR/literal_install.log"
  literal_keep="$literal_root/uninstall/usr/bin/cleaner"
  mkdir -p "${literal_keep%/*}"
  printf 'keep\n' > "$literal_keep"
  for literal_var in BINNAME PKGNAME; do
    for literal_bad in 'cl"ea"ner' "cl${literal_ref}eaner" 'cl\ceaner'; do
      for literal_action in install uninstall; do
        if run_literal_installer "$literal_inst" "$literal_action" "DESTDIR=$literal_root/$literal_action" \
             PREFIX=/usr "$literal_var=$literal_bad" > "$literal_log" 2>&1 \
           || [[ -e "$literal_root/install" || ! -f "$literal_keep" ]] \
           || ! grep -qF "Error: $literal_var '$literal_bad'" "$literal_log"; then
          echo -e "${RED}FAIL: $literal_inst $literal_action did not reject the literal $literal_var before changing files.${NC}"
          cat "$literal_log"
          exit 1
        fi
      done
    done
  done

  literal_stage="$literal_root$literal_dir"
  literal_args=("DESTDIR=$literal_stage" "PREFIX=/usr$literal_dir" "SYSCONFDIR=/etc$literal_dir")
  literal_bin="$literal_stage/usr$literal_dir/bin/cleaner"
  literal_man="$literal_stage/usr$literal_dir/share/man/man1/cleaner.1"
  literal_config="$literal_stage/etc$literal_dir/linux-cleaner/cleaner.conf"
  if ! run_literal_installer "$literal_inst" install "${literal_args[@]}" > "$literal_log" 2>&1 \
     || [[ ! -x "$literal_bin" || ! -f "$literal_man" || ! -f "$literal_config" ]] \
     || ! run_literal_installer "$literal_inst" uninstall "${literal_args[@]}" >> "$literal_log" 2>&1 \
     || [[ -e "$literal_bin" || -e "$literal_man" || ! -f "$literal_config" ]]; then
    echo -e "${RED}FAIL: $literal_inst did not use the literal install directories.${NC}"
    cat "$literal_log"
    exit 1
  fi
done
echo -e "${GREEN}PASS: both installers validate literal basenames before writing and preserve literal directories.${NC}"

# release-notes.sh roll: rolls docs/test-coverage-matrix.md (via COVERAGE_MATRIX copy) alongside CHANGELOG.md.
echo -e "\n${BOLD}Test Case: Release Notes Roll Coverage Matrix${NC}"
setup_mock_env
rnm_sh="$SCRIPT_DIR/release-notes.sh"
rnm_cl_sha_before=$(sha256sum "$SCRIPT_DIR/CHANGELOG.md")
rnm_mat_sha_before=$(sha256sum "$SCRIPT_DIR/docs/test-coverage-matrix.md")

rnm_cl="$TEST_ENV_DIR/rnm-changelog.md"
rnm_mat="$TEST_ENV_DIR/rnm-matrix.md"
rnm_base="https://example.invalid/owner/repo"

rnm_write_cl() {
  local body="$1"
  {
    printf '# Changelog\n\n## [Unreleased]\n\n%s\n## [1.6.0] - 2026-10-19\n\n### Added\n\n- Prior release.\n\n' "$body"
    printf '[Unreleased]: %s/compare/v1.6.0...HEAD\n[1.6.0]: %s/releases/tag/v1.6.0\n' "$rnm_base" "$rnm_base"
  } > "$rnm_cl"
  chmod 0644 "$rnm_cl"
}

rnm_write_mat() {
  local body="$1"
  {
    printf '# Test coverage matrix\n\n## Unreleased\n\n%s\n## 1.6.0 shipped feature inventory\n\n| ID | Feature | Test case |\n|----|---------|-----------|\n| U-86 | Prior feature | Prior test |\n' "$body"
  } > "$rnm_mat"
  chmod 0644 "$rnm_mat"
}

rnm_unreleased_rows() {
  LC_ALL=C awk '/^## Unreleased/{f=1;next} f&&/^## /{exit} f&&/^\| U-[0123456789]+/{c++} END{print c+0}' "$1"
}

# 1. Rolling CHANGELOG + COVERAGE_MATRIX moves Unreleased rows under the new version inventory heading.
rnm_write_cl $'### Added\n\n- New 1.10.0 feature.\n'
rnm_write_mat $'| ID | Feature | Test case |\n|----|---------|-----------|\n| U-138 | First new feature | First test |\n| U-202 | Second new feature | Second test |\n'
CHANGELOG="$rnm_cl" "$rnm_sh" extract Unreleased > "$TEST_ENV_DIR/rnm_before.md"
rnm_rc=0
CHANGELOG="$rnm_cl" COVERAGE_MATRIX="$rnm_mat" "$rnm_sh" roll 1.10.0 2026-11-29 > "$TEST_ENV_DIR/rnm_roll.log" 2>&1 || rnm_rc=$?
CHANGELOG="$rnm_cl" "$rnm_sh" extract 1.10.0 > "$TEST_ENV_DIR/rnm_after.md" 2>&1 || rnm_rc=$?
if [[ "$rnm_rc" -ne 0 ]] \
   || ! cmp -s "$TEST_ENV_DIR/rnm_before.md" "$TEST_ENV_DIR/rnm_after.md" \
   || [[ "$(rnm_unreleased_rows "$rnm_mat")" -ne 0 ]] \
   || ! grep -qxF '## Unreleased' "$rnm_mat" \
   || ! grep -qxF 'No unreleased rows yet.' "$rnm_mat" \
   || ! grep -qxF '## 1.10.0 shipped feature inventory' "$rnm_mat" \
   || ! grep -qF 'Rows below moved here after the 1.10.0 release;' "$rnm_mat" \
   || ! grep -qF '| U-138 | First new feature | First test |' "$rnm_mat" \
   || ! grep -qF '| U-202 | Second new feature | Second test |' "$rnm_mat" \
   || ! grep -qxF '## 1.6.0 shipped feature inventory' "$rnm_mat" \
   || [[ "$(stat -c %a "$rnm_mat")" != 644 ]]; then
  echo -e "${RED}FAIL: release-notes.sh roll did not roll COVERAGE_MATRIX Unreleased rows into 1.10.0 shipped feature inventory (rc=$rnm_rc).${NC}"
  cat "$TEST_ENV_DIR/rnm_roll.log" "$rnm_mat"
  exit 1
fi

# 2. Patch release where COVERAGE_MATRIX has no Unreleased rows leaves the matrix untouched.
rnm_write_cl $'### Fixed\n\n- Docs typo.\n'
rnm_write_mat $'No unreleased rows yet.\n'
cp "$rnm_mat" "$TEST_ENV_DIR/rnm_mat_empty.snap"
rnm_patch_rc=0
CHANGELOG="$rnm_cl" COVERAGE_MATRIX="$rnm_mat" "$rnm_sh" roll 1.10.1 2026-11-30 > "$TEST_ENV_DIR/rnm_patch.log" 2>&1 || rnm_patch_rc=$?
if [[ "$rnm_patch_rc" -ne 0 ]] \
   || ! grep -qxF '## [1.10.1] - 2026-11-30' "$rnm_cl" \
   || ! cmp -s "$rnm_mat" "$TEST_ENV_DIR/rnm_mat_empty.snap"; then
  echo -e "${RED}FAIL: release-notes.sh roll modified an already-empty COVERAGE_MATRIX (rc=$rnm_patch_rc).${NC}"
  cat "$TEST_ENV_DIR/rnm_patch.log" "$rnm_mat"
  exit 1
fi

# 3. Refusals on COVERAGE_MATRIX leave BOTH CHANGELOG and COVERAGE_MATRIX byte-identical.
rnm_refused() {
  local ver="$1" mat_path="$2" expect="$3" ec=0
  cp "$rnm_cl" "$TEST_ENV_DIR/rnm_cl.snap"
  [[ -f "$rnm_mat" ]] && cp "$rnm_mat" "$TEST_ENV_DIR/rnm_mat.snap"
  CHANGELOG="$rnm_cl" COVERAGE_MATRIX="$mat_path" "$rnm_sh" roll "$ver" 2026-11-29 > "$TEST_ENV_DIR/rnm_bad.log" 2>&1 || ec=$?
  if [[ "$ec" -ne 1 ]] || ! grep -qF "$expect" "$TEST_ENV_DIR/rnm_bad.log" \
     || ! cmp -s "$rnm_cl" "$TEST_ENV_DIR/rnm_cl.snap" \
     || { [[ -f "$rnm_mat" ]] && ! cmp -s "$rnm_mat" "$TEST_ENV_DIR/rnm_mat.snap"; }; then
    echo -e "${RED}FAIL: release-notes.sh roll ($ver, mat='$mat_path') was not refused cleanly without modifying files (ec=$ec).${NC}"
    cat "$TEST_ENV_DIR/rnm_bad.log"
    exit 1
  fi
}

# 3a. Duplicate section already in matrix (version absent from CHANGELOG so matrix check triggers).
rnm_write_cl $'### Added\n\n- Entry.\n'
rnm_write_mat $'| ID | Feature | Test case |\n|----|---------|-----------|\n| U-203 | Feature | Test |\n\n## 1.9.0 shipped feature inventory\n'
rnm_refused "1.9.0" "$rnm_mat" "'$rnm_mat' already has a section"

# 3b. Missing ## Unreleased heading in matrix.
rnm_write_cl $'### Added\n\n- Entry.\n'
printf '# Test coverage matrix\n\n## 1.6.0 shipped feature inventory\n' > "$rnm_mat"
rnm_refused "1.10.0" "$rnm_mat" "no '## Unreleased' heading"

# 3c. Merge-conflict marker in matrix.
rnm_write_cl $'### Added\n\n- Entry.\n'
rnm_write_mat $'<<<<<<< HEAD\n| U-203 | Feature | Test |\n'
rnm_refused "1.10.0" "$rnm_mat" "merge-conflict markers"

# 3d. Missing or explicit-empty COVERAGE_MATRIX.
rnm_write_cl $'### Added\n\n- Entry.\n'
rnm_write_mat $'| U-203 | Feature | Test |\n'
rnm_refused "1.10.0" "$TEST_ENV_DIR/no-such-matrix.md" "coverage matrix not found"
rnm_refused "1.10.0" "" "coverage matrix not found"

# 3e. Unreadable COVERAGE_MATRIX (mode 0000).
if [[ "$EUID" -ne 0 ]]; then
  rnm_write_cl $'### Added\n\n- Entry.\n'
  rnm_write_mat $'| U-203 | Feature | Test |\n'
  cp "$rnm_cl" "$TEST_ENV_DIR/rnm_cl.snap"
  chmod 000 "$rnm_mat"
  rnm_unr_ec=0
  CHANGELOG="$rnm_cl" COVERAGE_MATRIX="$rnm_mat" "$rnm_sh" roll 1.10.0 2026-11-29 \
    > "$TEST_ENV_DIR/rnm_unr.out" 2> "$TEST_ENV_DIR/rnm_unr.err" || rnm_unr_ec=$?
  chmod 0644 "$rnm_mat"
  if [[ "$rnm_unr_ec" -ne 1 ]] || [[ -s "$TEST_ENV_DIR/rnm_unr.out" ]] \
     || ! grep -qF "not readable" "$TEST_ENV_DIR/rnm_unr.err" \
     || grep -qi "Permission denied" "$TEST_ENV_DIR/rnm_unr.err" \
     || ! cmp -s "$rnm_cl" "$TEST_ENV_DIR/rnm_cl.snap"; then
    echo -e "${RED}FAIL: release-notes.sh roll did not refuse unreadable COVERAGE_MATRIX cleanly (ec=$rnm_unr_ec).${NC}"
    cat "$TEST_ENV_DIR/rnm_unr.out" "$TEST_ENV_DIR/rnm_unr.err"
    exit 1
  fi
fi

# 3f. Refused CHANGELOG leaves COVERAGE_MATRIX untouched.
rnm_write_cl ''
rnm_write_mat $'| U-203 | Feature | Test |\n'
rnm_refused "1.10.0" "$rnm_mat" "has no entries to roll"

# 4. Locale safety under LC_ALL=tr_TR.UTF-8.
if grep -qiE '^tr_TR\.utf-?8$' < <(locale -a 2>/dev/null); then
  rnm_write_cl $'### Added\n\n- Turkish locale roll.\n'
  rnm_write_mat $'| ID | Feature | Test case |\n|----|---------|-----------|\n| U-204 | Feature | Test |\n'
  if ! LC_ALL=tr_TR.UTF-8 CHANGELOG="$rnm_cl" COVERAGE_MATRIX="$rnm_mat" "$rnm_sh" roll 1.10.0 2026-11-29 \
       > "$TEST_ENV_DIR/rnm_tr.log" 2>&1 \
     || [[ "$(rnm_unreleased_rows "$rnm_mat")" -ne 0 ]] \
     || ! grep -qxF '## 1.10.0 shipped feature inventory' "$rnm_mat"; then
    echo -e "${RED}FAIL: release-notes.sh roll COVERAGE_MATRIX failed under LC_ALL=tr_TR.UTF-8.${NC}"
    cat "$TEST_ENV_DIR/rnm_tr.log" "$rnm_mat"
    exit 1
  fi
fi

# 5. Overriding only CHANGELOG (COVERAGE_MATRIX unset) never touches the real repo matrix,
#    and neither real repo file was modified by any test above.
rnm_write_cl $'### Added\n\n- Changelog-only roll.\n'
if ! env -u COVERAGE_MATRIX CHANGELOG="$rnm_cl" "$rnm_sh" roll 1.10.2 2026-12-01 > "$TEST_ENV_DIR/rnm_cl_only.log" 2>&1 \
   || [[ "$(sha256sum "$SCRIPT_DIR/CHANGELOG.md")" != "$rnm_cl_sha_before" ]] \
   || [[ "$(sha256sum "$SCRIPT_DIR/docs/test-coverage-matrix.md")" != "$rnm_mat_sha_before" ]]; then
  echo -e "${RED}FAIL: release-notes.sh roll modified the real repository CHANGELOG.md or docs/test-coverage-matrix.md.${NC}"
  cat "$TEST_ENV_DIR/rnm_cl_only.log"
  exit 1
fi
echo -e "${GREEN}PASS: release-notes.sh roll updates COVERAGE_MATRIX atomically alongside CHANGELOG, skips empty matrices, and fails closed without touching real repo files.${NC}"

echo -e "\n${BOLD}Test Case: Release Notes Roll Recovery${NC}"
setup_mock_env
rnm_write_cl $'### Fixed\n\n- Retry this release.\n'
rnm_write_mat $'| U-1 | Retry feature | Retry test |\n'
chmod 0640 "$rnm_cl"
rnm_repo="$MOCK_HOME/release repo"
mkdir -p "$rnm_repo/docs" "$TEST_ENV_DIR/rnm-bin"
cp -- "$rnm_sh" "$rnm_repo/"
(
  cd -- "$rnm_repo"
  unset CHANGELOG COVERAGE_MATRIX
  rnm_roll=(./release-notes.sh roll 1.10.0 2026-11-29)
  rnm_log="$TEST_ENV_DIR/rnm-recovery.log"
  rnm_default_mat=docs/test-coverage-matrix.md
  cp -p -- "$rnm_cl" CHANGELOG.md
  ln -- CHANGELOG.md "$TEST_ENV_DIR/rnm-original-link"
  rnm_ec=0
  "${rnm_roll[@]}" > "$rnm_log" 2>&1 || rnm_ec=$?
  if [[ "$rnm_ec" -ne 1 || -e "$rnm_default_mat" ]] || ! grep -qF 'coverage matrix not found' "$rnm_log" \
     || ! cmp -s -- "$rnm_cl" CHANGELOG.md; then
    echo -e "${RED}FAIL: a missing repository matrix did not stop the roll before publication.${NC}"
    cat "$rnm_log"
    exit 1
  fi

  cp -- "$rnm_mat" "$rnm_default_mat"
  cat > "$TEST_ENV_DIR/rnm-bin/mv" <<'RNM_MV'
#!/usr/bin/env bash
case "${!#}" in
  */CHANGELOG.md|*/test-coverage-matrix.md)
    echo publish >> "$TEST_ENV_DIR/rnm-renames"
    if [[ "$(wc -l < "$TEST_ENV_DIR/rnm-renames")" -eq 2 ]]; then
      echo 'injected second rename failure' >&2
      exit 1
    fi
    ;;
esac
command -p mv "$@"
RNM_MV
  chmod +x "$TEST_ENV_DIR/rnm-bin/mv"
  rnm_ec=0
  PATH="$TEST_ENV_DIR/rnm-bin:$PATH" CHANGELOG=./CHANGELOG.md "${rnm_roll[@]}" > "$rnm_log" 2>&1 || rnm_ec=$?
  if [[ "$rnm_ec" -ne 1 ]] || ! grep -qxF 'injected second rename failure' "$rnm_log" \
     || [[ ! CHANGELOG.md -ef "$TEST_ENV_DIR/rnm-original-link" || "$(stat -c %a CHANGELOG.md)" != 640 ]] \
     || ! cmp -s -- "$rnm_cl" CHANGELOG.md \
     || ! cmp -s -- "$rnm_mat" "$rnm_default_mat"; then
    echo -e "${RED}FAIL: a failed second rename did not preserve both release documents.${NC}"
    cat "$rnm_log"
    exit 1
  fi

  if ! "${rnm_roll[@]}" > "$rnm_log" 2>&1 || ! grep -qxF '## [1.10.0] - 2026-11-29' CHANGELOG.md \
     || ! grep -qxF '## 1.10.0 shipped feature inventory' "$rnm_default_mat"; then
    echo -e "${RED}FAIL: retrying the same release did not roll both documents.${NC}"
    cat "$rnm_log"
    exit 1
  fi
)
echo -e "${GREEN}PASS: the same release can be retried after a missing matrix or failed second rename.${NC}"

if [[ "$EUID" -ne 0 ]]; then
  # Git-tracked guard isolates GIT_TRACE*/GIT_REDIRECT_STDERR, separates rev-parse stdout/stderr,
  # ignores stderr warning lines when classifying non-repos, and fails closed on non-boolean stdout.
  echo -e "\n${BOLD}Test Case: Git-Tracked Guard Isolates GIT_TRACE* And Separates Rev-Parse Stdout/Stderr${NC}"
  setup_mock_env
  mkdir -p "$MOCK_HOME/trace_repo/build" "$MOCK_HOME/trace_plain"
  printf 'source\n' > "$MOCK_HOME/trace_repo/build/tracked.c"
  printf 'cache\n' > "$MOCK_HOME/trace_plain/cache.tmp"
  (
    # shellcheck disable=SC2030,SC2031  # deliberately local: this ( ... ) subshell isolates HOME and git config
    export HOME="$MOCK_HOME" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
    git init -q "$MOCK_HOME/trace_repo"
    git -C "$MOCK_HOME/trace_repo" config user.name 'Cleaner Test'
    git -C "$MOCK_HOME/trace_repo" config user.email 'cleaner-test@example.invalid'
    git -C "$MOCK_HOME/trace_repo" add -- build/tracked.c
    git -C "$MOCK_HOME/trace_repo" -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -qm 'Track file'
    git init -q --bare "$MOCK_HOME/trace_bare.git"
  )
  cat > "$TEST_ENV_DIR/git_trace.conf" <<'GIT_TRACE_CONF'
safe|Trace Tracked|$HOME/trace_repo/build/tracked.c|Tracked worktree file|0||
safe|Trace Bare|$HOME/trace_bare.git|Bare repository|0||
safe|Trace Plain|$HOME/trace_plain|Plain non-repo cache|0||
GIT_TRACE_CONF
  export GIT_CEILING_DIRECTORIES="$TEST_ENV_DIR"

  # 1. GIT_TRACE=1 + GIT_TRACE_PERFORMANCE=1 + GIT_REDIRECT_STDERR=2>&1
  trace_rc=0
  GIT_TRACE=1 GIT_TRACE_PERFORMANCE=1 GIT_REDIRECT_STDERR='2>&1' \
    PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
    "$CLEANER_SH" --config "$TEST_ENV_DIR/git_trace.conf" --force \
    < /dev/null > "$TEST_ENV_DIR/git_trace1.log" 2>&1 || trace_rc=$?
  if [[ "$trace_rc" -ne 0 ]] \
     || ! grep -qF "[SKIP] Trace Tracked: skipped: contains 1 git-tracked file(s) under '$MOCK_HOME/trace_repo/build/tracked.c'." "$TEST_ENV_DIR/git_trace1.log" \
     || ! grep -qF "[SKIP] Trace Bare: skipped: '$MOCK_HOME/trace_bare.git' is git repository metadata." "$TEST_ENV_DIR/git_trace1.log" \
     || grep -qF "[SKIP] Trace Plain:" "$TEST_ENV_DIR/git_trace1.log" \
     || [[ ! -f "$MOCK_HOME/trace_repo/build/tracked.c" || ! -d "$MOCK_HOME/trace_bare.git/objects" || -e "$MOCK_HOME/trace_plain" ]]; then
    unset GIT_CEILING_DIRECTORIES
    echo -e "${RED}FAIL: GIT_TRACE=1 broke git-tracked protection or refused plain non-repo cache (rc=$trace_rc).${NC}"
    cat "$TEST_ENV_DIR/git_trace1.log"
    exit 1
  fi

  # 2. GIT_TRACE2_EVENT (both stdout/stderr and file target must be unset in git_isolated)
  mkdir -p "$MOCK_HOME/trace_plain"
  printf 'cache\n' > "$MOCK_HOME/trace_plain/cache.tmp"
  trace2_rc=0
  GIT_TRACE2_EVENT=1 GIT_TRACE2=1 \
    PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
    "$CLEANER_SH" --config "$TEST_ENV_DIR/git_trace.conf" --force \
    < /dev/null > "$TEST_ENV_DIR/git_trace2.log" 2>&1 || trace2_rc=$?
  if [[ "$trace2_rc" -ne 0 ]] \
     || ! grep -qF "[SKIP] Trace Tracked: skipped: contains 1 git-tracked file(s) under '$MOCK_HOME/trace_repo/build/tracked.c'." "$TEST_ENV_DIR/git_trace2.log" \
     || ! grep -qF "[SKIP] Trace Bare: skipped: '$MOCK_HOME/trace_bare.git' is git repository metadata." "$TEST_ENV_DIR/git_trace2.log" \
     || grep -qF "[SKIP] Trace Plain:" "$TEST_ENV_DIR/git_trace2.log" \
     || [[ ! -f "$MOCK_HOME/trace_repo/build/tracked.c" || ! -d "$MOCK_HOME/trace_bare.git/objects" || -e "$MOCK_HOME/trace_plain" ]]; then
    unset GIT_CEILING_DIRECTORIES
    echo -e "${RED}FAIL: GIT_TRACE2_EVENT=1 broke git-tracked protection or refused plain non-repo cache (rc=$trace2_rc).${NC}"
    cat "$TEST_ENV_DIR/git_trace2.log"
    exit 1
  fi

  mkdir -p "$MOCK_HOME/trace_plain"
  printf 'cache\n' > "$MOCK_HOME/trace_plain/cache.tmp"
  trace2_file="$TEST_ENV_DIR/trace2_should_not_exist.log"
  trace2f_rc=0
  GIT_TRACE2_EVENT="$trace2_file" \
    PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
    "$CLEANER_SH" --config "$TEST_ENV_DIR/git_trace.conf" --force \
    < /dev/null > "$TEST_ENV_DIR/git_trace2f.log" 2>&1 || trace2f_rc=$?
  if [[ "$trace2f_rc" -ne 0 || -e "$trace2_file" || -e "$MOCK_HOME/trace_plain" \
        || ! -f "$MOCK_HOME/trace_repo/build/tracked.c" || ! -d "$MOCK_HOME/trace_bare.git/objects" ]]; then
    unset GIT_CEILING_DIRECTORIES
    echo -e "${RED}FAIL: GIT_TRACE2_EVENT file variable was not unset by git_isolated (rc=$trace2f_rc).${NC}"
    cat "$TEST_ENV_DIR/git_trace2f.log"
    exit 1
  fi

  # 3. Warning lines on git stderr must neither pollute stdout nor break non-repo classification.
  real_git_bin=$(command -v git)
  mkdir -p "$TEST_ENV_DIR/bin_git_warn" "$MOCK_HOME/trace_plain"
  printf 'cache\n' > "$MOCK_HOME/trace_plain/cache.tmp"
  cat > "$TEST_ENV_DIR/bin_git_warn/git" <<EOF
#!/usr/bin/env bash
printf 'warning: mock ambient git warning\n' >&2
exec "$real_git_bin" "\$@"
EOF
  chmod +x "$TEST_ENV_DIR/bin_git_warn/git"
  warn_rc=0
  PATH="$TEST_ENV_DIR/bin_git_warn:$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
    "$CLEANER_SH" --config "$TEST_ENV_DIR/git_trace.conf" --force \
    < /dev/null > "$TEST_ENV_DIR/git_warn.log" 2>&1 || warn_rc=$?
  if [[ "$warn_rc" -ne 0 ]] \
     || ! grep -qF "[SKIP] Trace Tracked: skipped: contains 1 git-tracked file(s) under '$MOCK_HOME/trace_repo/build/tracked.c'." "$TEST_ENV_DIR/git_warn.log" \
     || ! grep -qF "[SKIP] Trace Bare: skipped: '$MOCK_HOME/trace_bare.git' is git repository metadata." "$TEST_ENV_DIR/git_warn.log" \
     || grep -qF "[SKIP] Trace Plain:" "$TEST_ENV_DIR/git_warn.log" \
     || [[ ! -f "$MOCK_HOME/trace_repo/build/tracked.c" || ! -d "$MOCK_HOME/trace_bare.git/objects" || -e "$MOCK_HOME/trace_plain" ]]; then
    unset GIT_CEILING_DIRECTORIES
    echo -e "${RED}FAIL: git stderr warning broke rev-parse stdout/stderr separation or non-repo classification (rc=$warn_rc).${NC}"
    cat "$TEST_ENV_DIR/git_warn.log"
    exit 1
  fi

  # 4. Unexpected non-boolean stdout on rev-parse exit 0 must fail closed.
  mkdir -p "$TEST_ENV_DIR/bin_git_bogus" "$MOCK_HOME/trace_plain"
  printf 'cache\n' > "$MOCK_HOME/trace_plain/cache.tmp"
  cat > "$TEST_ENV_DIR/bin_git_bogus/git" <<'EOF'
#!/usr/bin/env bash
printf 'unexpected-rev-parse-output\n'
exit 0
EOF
  chmod +x "$TEST_ENV_DIR/bin_git_bogus/git"
  bogus_rc=0
  PATH="$TEST_ENV_DIR/bin_git_bogus:$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
    "$CLEANER_SH" --config "$TEST_ENV_DIR/git_trace.conf" --force \
    < /dev/null > "$TEST_ENV_DIR/git_bogus.log" 2>&1 || bogus_rc=$?
  unset GIT_CEILING_DIRECTORIES
  if [[ "$bogus_rc" -ne 0 ]] \
     || ! grep -qF "[SKIP] Trace Tracked: skipped: git-tracked check failed." "$TEST_ENV_DIR/git_bogus.log" \
     || ! grep -qF "[SKIP] Trace Bare: skipped: git-tracked check failed." "$TEST_ENV_DIR/git_bogus.log" \
     || ! grep -qF "[SKIP] Trace Plain: skipped: git-tracked check failed." "$TEST_ENV_DIR/git_bogus.log" \
     || [[ ! -f "$MOCK_HOME/trace_repo/build/tracked.c" || ! -d "$MOCK_HOME/trace_bare.git/objects" || ! -f "$MOCK_HOME/trace_plain/cache.tmp" ]]; then
    echo -e "${RED}FAIL: non-boolean rev-parse stdout did not fail closed (rc=$bogus_rc).${NC}"
    cat "$TEST_ENV_DIR/git_bogus.log"
    exit 1
  fi
  echo -e "${GREEN}PASS: git-tracked guard isolates GIT_TRACE*/GIT_REDIRECT_STDERR, separates stdout/stderr across warnings, and fails closed on non-boolean rev-parse stdout.${NC}"

  # Bare repo with valid config and objects/ but corrupt HEAD exercises the HEAD+objects
  # branch of _find_ancestor_git_marker for both the repo root and a subdirectory inside it.
  echo -e "\n${BOLD}Test Case: Bare Repo With Corrupt HEAD Skips Root And Subdir Keeping objects/${NC}"
  setup_mock_env
  mkdir -p "$MOCK_HOME/bare_corrupt_plain"
  printf 'cache\n' > "$MOCK_HOME/bare_corrupt_plain/cache.tmp"
  (
    # shellcheck disable=SC2030,SC2031  # deliberately local: this ( ... ) subshell isolates HOME and git config
    export HOME="$MOCK_HOME" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
    git init -q --bare "$MOCK_HOME/bare_corrupt.git"
  )
  mkdir -p "$MOCK_HOME/bare_corrupt.git/sub"
  printf 'payload\n' > "$MOCK_HOME/bare_corrupt.git/sub/item.dat"
  printf 'not-a-valid-head\n' > "$MOCK_HOME/bare_corrupt.git/HEAD"
  cat > "$TEST_ENV_DIR/bare_corrupt_head.conf" <<'BARE_CORRUPT_CONF'
safe|Bare Corrupt Root|$HOME/bare_corrupt.git|Bare repo root with corrupt HEAD|0||
safe|Bare Corrupt Sub|$HOME/bare_corrupt.git/sub|Subdir inside bare repo with corrupt HEAD|0||
safe|Bare Corrupt Plain|$HOME/bare_corrupt_plain|Plain sibling outside repo|0||
BARE_CORRUPT_CONF
  export GIT_CEILING_DIRECTORIES="$TEST_ENV_DIR"
  if ! run_test_case "Bare Corrupt HEAD JSON" 0 "bare_corrupt_json.log" \
       --config "$TEST_ENV_DIR/bare_corrupt_head.conf" --json --dry-run \
     || ! python3 - "$TEST_ENV_DIR/bare_corrupt_json.log" "$MOCK_HOME" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
home = sys.argv[2]
targets = {t["path"]: t for t in data["targets"]}
for rel in ("/bare_corrupt.git", "/bare_corrupt.git/sub"):
    t = targets[home + rel]
    assert t["status"] == "skipped", t
    assert t["reason"] == "git-tracked check failed", t
    assert t["bytes"] == 0, t
assert targets[home + "/bare_corrupt_plain"]["status"] == "found", targets[home + "/bare_corrupt_plain"]
PY
  then
    unset GIT_CEILING_DIRECTORIES
    echo -e "${RED}FAIL: Bare repo with corrupt HEAD root/subdir did not fail closed in JSON dry-run.${NC}"
    cat "$TEST_ENV_DIR/bare_corrupt_json.log"
    exit 1
  fi
  if ! run_test_case "Bare Corrupt HEAD Force" 0 "bare_corrupt_force.log" \
       --config "$TEST_ENV_DIR/bare_corrupt_head.conf" --force \
     || ! grep -qF "[SKIP] Bare Corrupt Root: skipped: git-tracked check failed." "$TEST_ENV_DIR/bare_corrupt_force.log" \
     || ! grep -qF "[SKIP] Bare Corrupt Sub: skipped: git-tracked check failed." "$TEST_ENV_DIR/bare_corrupt_force.log" \
     || [[ ! -d "$MOCK_HOME/bare_corrupt.git/objects" || ! -f "$MOCK_HOME/bare_corrupt.git/sub/item.dat" || -e "$MOCK_HOME/bare_corrupt_plain" ]]; then
    unset GIT_CEILING_DIRECTORIES
    echo -e "${RED}FAIL: Bare repo with corrupt HEAD root/subdir was deleted or did not skip.${NC}"
    cat "$TEST_ENV_DIR/bare_corrupt_force.log"
    exit 1
  fi
  unset GIT_CEILING_DIRECTORIES
  echo -e "${GREEN}PASS: Bare repo with valid config and objects/ but corrupt HEAD skips root and subdir while keeping objects/.${NC}"
else
  echo -e "${YELLOW}SKIP: Git trace, rev-parse output and corrupt bare repository checks require a non-root user.${NC}"
fi

# purge_quarantine_sessions makes user-owned 0555 directories writable without following
# symlinks, removes payload before quarantine.meta, and keeps quarantine.meta on failure.
echo -e "\n${BOLD}Test Case: Purge Sessions Handles 0555 Dirs For Manual And Retention Purges And Keeps Meta On Failure${NC}"
setup_mock_env
qbase_ro="$MOCK_HOME/.cache/linux-cleaner/quarantine"
ext_ro_dir="$TEST_ENV_DIR/ext_ro_target"
mkdir -p "$ext_ro_dir"
printf 'keep\n' > "$ext_ro_dir/keep.txt"
chmod 0555 "$ext_ro_dir"

make_ro_session() {
  local sdir="$1"
  mkdir -p "$sdir/0_rodir/sub"
  printf 'payload\n' > "$sdir/0_rodir/sub/file.txt"
  ln -s "$ext_ro_dir" "$sdir/1_extlink"
  printf 'full|0_rodir|%s/orig_ro|false|%s|%s\n' "$MOCK_HOME" "$(id -u)" "$(id -g)" > "$sdir/quarantine.meta"
  chmod 0555 "$sdir/0_rodir/sub" "$sdir/0_rodir"
}

# 1. Manual --purge-sessions all --force removes the 0555 session cleanly without chmod'ing symlink target.
sess_manual="$qbase_ro/2026-01-01_00-00-00"
make_ro_session "$sess_manual"
if ! run_test_case "Purge 0555 Session Manual" 0 "purge_ro_manual.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --purge-sessions all --force \
   || ! grep -qF "Purged 1 session(s)." "$TEST_ENV_DIR/purge_ro_manual.log" \
   || [[ -e "$sess_manual" || ! -f "$ext_ro_dir/keep.txt" || "$(stat -c '%a' "$ext_ro_dir")" != "555" ]]; then
  chmod u+rwx "$ext_ro_dir" 2>/dev/null || true
  chmod -R u+rwx "$sess_manual" 2>/dev/null || true
  echo -e "${RED}FAIL: --purge-sessions all --force failed on 0555 dir or followed symlink.${NC}"
  cat "$TEST_ENV_DIR/purge_ro_manual.log"
  exit 1
fi

# 2. Inline retention (--trash-keep-days) purges an expired session holding a non-empty 0555 dir.
sess_ret="$qbase_ro/2026-01-02_00-00-00"
make_ro_session "$sess_ret"
touch -d "10 days ago" "$sess_ret"
cat > "$TEST_ENV_DIR/purge_ro_ret.conf" <<'PURGE_RO_RET'
safe|Empty Cache|$HOME/.cache/empty_ro_ret|Nothing to clean|0||
PURGE_RO_RET
if ! run_test_case "Purge 0555 Session Retention" 0 "purge_ro_ret.log" \
     --config "$TEST_ENV_DIR/purge_ro_ret.conf" --force --trash --trash-keep-days 7 \
   || ! grep -qF "Retention failed: false" "$TEST_ENV_DIR/purge_ro_ret.log" \
   || [[ -e "$sess_ret" || "$(stat -c '%a' "$ext_ro_dir")" != "555" ]]; then
  chmod u+rwx "$ext_ro_dir" 2>/dev/null || true
  chmod -R u+rwx "$sess_ret" 2>/dev/null || true
  echo -e "${RED}FAIL: --trash-keep-days retention failed to purge 0555 session cleanly.${NC}"
  cat "$TEST_ENV_DIR/purge_ro_ret.log"
  exit 1
fi

# 3. Forced failure (entry user cannot chmod/remove) leaves quarantine.meta intact in both manual and retention purges.
real_chmod_bin=$(command -v chmod)
mkdir -p "$TEST_ENV_DIR/bin_chmod_block"
cat > "$TEST_ENV_DIR/bin_chmod_block/chmod" <<EOF
#!/usr/bin/env bash
for arg in "\$@"; do
  if [[ "\$arg" == *0_stuck* ]]; then
    exit 1
  fi
done
exec "$real_chmod_bin" "\$@"
EOF
chmod +x "$TEST_ENV_DIR/bin_chmod_block/chmod"

sess_fail="$qbase_ro/2026-01-03_00-00-00"
mkdir -p "$sess_fail/0_ok" "$sess_fail/0_stuck"
printf 'ok\n' > "$sess_fail/0_ok/ok.txt"
printf 'stuck\n' > "$sess_fail/0_stuck/file.txt"
printf 'full|0_stuck|%s/orig_stuck|false|%s|%s\n' "$MOCK_HOME" "$(id -u)" "$(id -g)" > "$sess_fail/quarantine.meta"
cp "$sess_fail/quarantine.meta" "$TEST_ENV_DIR/sess_fail_meta.snap"
chmod 0555 "$sess_fail/0_stuck"
touch -d "10 days ago" "$sess_fail"

fail_manual_rc=0
PATH="$TEST_ENV_DIR/bin_chmod_block:$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/test_cleaner.conf" --purge-sessions all --force \
  < /dev/null > "$TEST_ENV_DIR/purge_ro_fail_manual.log" 2>&1 || fail_manual_rc=$?
if [[ "$fail_manual_rc" -ne 1 ]] \
   || ! grep -qF "Error: Failed to purge '$sess_fail'." "$TEST_ENV_DIR/purge_ro_fail_manual.log" \
   || [[ ! -f "$sess_fail/quarantine.meta" || ! -f "$sess_fail/0_stuck/file.txt" ]] \
   || ! cmp -s "$sess_fail/quarantine.meta" "$TEST_ENV_DIR/sess_fail_meta.snap"; then
  chmod u+rwx "$sess_fail/0_stuck" "$ext_ro_dir" 2>/dev/null || true
  echo -e "${RED}FAIL: failed manual purge removed quarantine.meta or did not exit 1 (rc=$fail_manual_rc).${NC}"
  cat "$TEST_ENV_DIR/purge_ro_fail_manual.log"
  exit 1
fi

touch -d "10 days ago" "$sess_fail"
fail_ret_rc=0
PATH="$TEST_ENV_DIR/bin_chmod_block:$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/purge_ro_ret.conf" --force --trash --trash-keep-days 7 \
  < /dev/null > "$TEST_ENV_DIR/purge_ro_fail_ret.log" 2>&1 || fail_ret_rc=$?
chmod u+rwx "$sess_fail/0_stuck" "$ext_ro_dir" 2>/dev/null || true
if [[ "$fail_ret_rc" -ne 1 ]] \
   || ! grep -qF "Retention failed: true" "$TEST_ENV_DIR/purge_ro_fail_ret.log" \
   || [[ ! -f "$sess_fail/quarantine.meta" || ! -f "$sess_fail/0_stuck/file.txt" ]] \
   || ! cmp -s "$sess_fail/quarantine.meta" "$TEST_ENV_DIR/sess_fail_meta.snap"; then
  echo -e "${RED}FAIL: failed retention purge removed quarantine.meta or did not exit 1 (rc=$fail_ret_rc).${NC}"
  cat "$TEST_ENV_DIR/purge_ro_fail_ret.log"
  exit 1
fi
echo -e "${GREEN}PASS: purge_quarantine_sessions cleans 0555 dirs in manual and retention purges without following symlinks and preserves quarantine.meta on failure.${NC}"

# --- Cross-filesystem read-only directory partial-copy cleanup and pre-move guard ---
# 1. quarantine_move_full: a failed unprivileged cross-mount move of a tree holding a
# nested 0555 directory must keep both trees, their modes and the recovery mapping.
echo -e "\n${BOLD}Test Case: Failed Quarantine Move Preserves 0555 Partial Copy${NC}"
setup_mock_env
ro_q_src="$MOCK_HOME/.cache/ro_partial_q_src"
ro_q_ext="$OUTSIDE_DIR/ro_q_ext_link_target"
mkdir -p "$ro_q_src/ro_sub/deep" "$ro_q_ext"
printf 'top-keep\n' > "$ro_q_src/top.txt"
printf 'deep-keep\n' > "$ro_q_src/ro_sub/deep/item.txt"
printf 'ext-keep\n' > "$ro_q_ext/ext.txt"
ln -s "$ro_q_ext" "$ro_q_src/ext_link"
chmod 0555 "$ro_q_src/ro_sub/deep" "$ro_q_src/ro_sub" "$ro_q_ext"
cat << 'RO_Q_CONF' > "$TEST_ENV_DIR/ro_partial_q.conf"
safe|RO Partial Q|$HOME/.cache/ro_partial_q_src|Whole target with 0555 subdir whose copy fails|0||
RO_Q_CONF
cat << 'RO_Q_PY' > "$TEST_ENV_DIR/bin/python3"
#!/usr/bin/env bash
src="${@: -2:1}" dest="${!#}"
if [[ "$*" == *"# payload-move-noreplace"* && "$dest" == *"/.cache/linux-cleaner/quarantine/"*/* ]]; then
  case "$src" in
    */.cache/ro_partial_q_src)
      cp -a -- "$src" "$dest"
      exit 3
      ;;
  esac
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
RO_Q_PY
cat << 'RO_Q_MV' > "$TEST_ENV_DIR/bin/mv"
#!/usr/bin/env bash
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == */.cache/ro_partial_q_src && "${!#}" == *"/.cache/linux-cleaner/quarantine/"*/* ]]; then
  echo "mv: cannot move '${@: -2:1}' to '${!#}': Invalid cross-device link" >&2
  exit 1
fi
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
exec "$real_mv" "$@"
RO_Q_MV
chmod +x "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
ro_q_ok=true
run_test_case "Failed Quarantine Move Preserves 0555 Partial Copy" 1 "ro_partial_q.log" \
  --config "$TEST_ENV_DIR/ro_partial_q.conf" --clean --force --trash || ro_q_ok=false
rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
ro_q_base="$MOCK_HOME/.cache/linux-cleaner/quarantine"
ro_q_sess=""
ro_q_left=""
ro_q_meta=""
if [[ -d "$ro_q_base" ]]; then
  ro_q_sess=$(find "$ro_q_base" -mindepth 1 -maxdepth 1 -type d -print -quit)
fi
if [[ -n "$ro_q_sess" ]]; then
  ro_q_left=$(find "$ro_q_sess" -mindepth 1 -maxdepth 1 ! -name quarantine.meta -print -quit)
  if [[ -f "$ro_q_sess/quarantine.meta" ]]; then
    ro_q_meta=$(grep -F 'ro_partial_q_src' "$ro_q_sess/quarantine.meta" || true)
  fi
fi
ro_q_ext_mode=$(stat -c '%a' "$ro_q_ext")
ro_q_copy_mode=$(stat -c '%a' "$ro_q_left/ro_sub/deep" 2>/dev/null || true)
[[ -z "$ro_q_left" ]] || chmod u+rwx "$ro_q_left/ro_sub" "$ro_q_left/ro_sub/deep"
chmod u+rwx "$ro_q_src/ro_sub" "$ro_q_src/ro_sub/deep" "$ro_q_ext" 2>/dev/null || true
if [[ "$ro_q_ok" != true ]] \
   || [[ ! -f "$ro_q_src/top.txt" || ! -f "$ro_q_src/ro_sub/deep/item.txt" ]] \
   || ! grep -qx 'top-keep' "$ro_q_src/top.txt" \
   || ! grep -qx 'deep-keep' "$ro_q_src/ro_sub/deep/item.txt" \
   || [[ -z "$ro_q_sess" || "$ro_q_copy_mode" != 555 || "$ro_q_meta" != pending-full\|* ]] \
   || ! grep -qx deep-keep "$ro_q_left/ro_sub/deep/item.txt" \
   || grep -qF "could not remove partial quarantine copy" "$TEST_ENV_DIR/ro_partial_q.log" \
   || [[ "$ro_q_ext_mode" != "555" ]]; then
  chmod -R u+rwx "$ro_q_base" 2>/dev/null || true
  echo -e "${RED}FAIL: failed quarantine move lost 0555 partial copy, modified source, or followed symlink (ext_mode=$ro_q_ext_mode).${NC}"
  cat "$TEST_ENV_DIR/ro_partial_q.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: quarantine_move_full preserves a 0555 partial copy and its mapping without following symlinks.${NC}"

# 2. restore_quarantine: a failed unprivileged cross-mount full restore under
# --backup-conflicts must unlock the redundant 0555 partial restore copy before rm -rf
# (without following symlinks) so the pre-restore backup rolls back and a retry succeeds.
echo -e "\n${BOLD}Test Case: Failed Full Restore Removes 0555 Partial Copy and Rolls Back${NC}"
setup_mock_env
ro_r_uid=$(id -u)
ro_r_gid=$(id -g)
ro_r_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-11_00-00-02"
ro_r_orig="$MOCK_HOME/.cache/ro_partial_restore_full"
ro_r_ext="$OUTSIDE_DIR/ro_r_ext_link_target"
mkdir -p "$ro_r_sess/0_FullRoPartial/ro_sub/deep" "$ro_r_orig" "$ro_r_ext"
printf 'q-ro-item\n' > "$ro_r_sess/0_FullRoPartial/ro_sub/deep/item.txt"
printf 'live-original\n' > "$ro_r_orig/live.txt"
printf 'ext-keep\n' > "$ro_r_ext/ext.txt"
ln -s "$ro_r_ext" "$ro_r_sess/0_FullRoPartial/ext_link"
chmod 0555 "$ro_r_sess/0_FullRoPartial/ro_sub/deep" "$ro_r_sess/0_FullRoPartial/ro_sub" "$ro_r_ext"
printf 'full|0_FullRoPartial|%s|false|%s|%s\n' "$ro_r_orig" "$ro_r_uid" "$ro_r_gid" > "$ro_r_sess/quarantine.meta"
cat << 'RO_R_PY' > "$TEST_ENV_DIR/bin/python3"
#!/usr/bin/env bash
src="${@: -2:1}" dest="${!#}"
if [[ "$*" == *"# payload-move-noreplace"* && "$src" == */0_FullRoPartial ]]; then
  cp -a -- "$src" "$dest"
  exit 3
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
RO_R_PY
cat << 'RO_R_MV' > "$TEST_ENV_DIR/bin/mv"
#!/usr/bin/env bash
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == */0_FullRoPartial ]]; then
  echo "mv: cannot move '${@: -2:1}' to '${!#}': Invalid cross-device link" >&2
  exit 1
fi
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
exec "$real_mv" "$@"
RO_R_MV
chmod +x "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
ro_r_ok=true
run_test_case "Failed Full Restore Removes 0555 Partial Copy" 1 "ro_partial_r_fail.log" \
  --restore 2026-03-11_00-00-02 --backup-conflicts || ro_r_ok=false
rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
ro_r_ext_mode=$(stat -c '%a' "$ro_r_ext")
if [[ "$ro_r_ok" != true ]] \
   || ! grep -qF "Rolled back pre-restore backup" "$TEST_ENV_DIR/ro_partial_r_fail.log" \
   || grep -qF "could not remove partial restore copy" "$TEST_ENV_DIR/ro_partial_r_fail.log" \
   || ! grep -qx 'live-original' "$ro_r_orig/live.txt" \
   || [[ -e "$ro_r_orig/ro_sub" ]] \
   || [[ -n "$(find "$MOCK_HOME/.cache" -maxdepth 1 -name 'ro_partial_restore_full.pre-restore-*')" ]] \
   || ! grep -qx 'q-ro-item' "$ro_r_sess/0_FullRoPartial/ro_sub/deep/item.txt" \
   || ! grep -q '^full|0_FullRoPartial|' "$ro_r_sess/quarantine.meta" \
   || [[ "$ro_r_ext_mode" != "555" ]]; then
  chmod -R u+rwx "$ro_r_orig" "$ro_r_sess" "$ro_r_ext" 2>/dev/null || true
  echo -e "${RED}FAIL: failed full restore did not remove 0555 partial copy, roll back backup, or keep symlink target 555 (ext_mode=$ro_r_ext_mode).${NC}"
  cat "$TEST_ENV_DIR/ro_partial_r_fail.log" 2>/dev/null || true
  exit 1
fi
ro_r_retry_ok=true
run_test_case "Retry Full Restore After 0555 Rollback" 0 "ro_partial_r_retry.log" \
  --restore 2026-03-11_00-00-02 --backup-conflicts || ro_r_retry_ok=false
chmod -R u+rwx "$ro_r_orig" "$ro_r_ext" 2>/dev/null || true
if [[ "$ro_r_retry_ok" != true ]] \
   || ! grep -qx 'q-ro-item' "$ro_r_orig/ro_sub/deep/item.txt" \
   || [[ -e "$ro_r_orig/live.txt" ]] \
   || ! grep -qx 'live-original' "${ro_r_orig}.pre-restore-2026-03-11_00-00-02/live.txt" \
   || [[ -d "$ro_r_sess" ]]; then
  echo -e "${RED}FAIL: retry full restore after 0555 partial-copy rollback failed.${NC}"
  cat "$TEST_ENV_DIR/ro_partial_r_retry.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: restore_quarantine unlocks and removes a 0555 partial copy so --backup-conflicts rollback and retry succeed.${NC}"

# 2b. restore_quarantine: when redundancy of a 0555 partial restore copy cannot be
# proved (e.g. a symlink target diverged, or an unreadable 0000 file when unprivileged),
# keep both trees without unlocking 0555 modes, keep the backup, and keep the mapping.
echo -e "\n${BOLD}Test Case: Failed Full Restore Preserves Unprovable 0555 Partial Copy${NC}"
setup_mock_env
ro_u_uid=$(id -u)
ro_u_gid=$(id -g)
ro_u_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-11_00-00-03"
ro_u_orig="$MOCK_HOME/.cache/ro_unprovable_restore_full"
ro_u_ext="$OUTSIDE_DIR/ro_u_ext_link_target"
ro_u_other="$OUTSIDE_DIR/ro_u_other_link_target"
mkdir -p "$ro_u_sess/0_FullRoDiverged/ro_sub/deep" "$ro_u_orig" "$ro_u_ext" "$ro_u_other"
printf 'q-ro-item\n' > "$ro_u_sess/0_FullRoDiverged/ro_sub/deep/item.txt"
printf 'live-original\n' > "$ro_u_orig/live.txt"
ln -s "$ro_u_ext" "$ro_u_sess/0_FullRoDiverged/ext_link"
chmod 0555 "$ro_u_sess/0_FullRoDiverged/ro_sub/deep" "$ro_u_sess/0_FullRoDiverged/ro_sub" "$ro_u_ext"
printf 'full|0_FullRoDiverged|%s|false|%s|%s\n' "$ro_u_orig" "$ro_u_uid" "$ro_u_gid" > "$ro_u_sess/quarantine.meta"
cat << RO_U_PY > "$TEST_ENV_DIR/bin/python3"
#!/usr/bin/env bash
src="\${@: -2:1}" dest="\${!#}"
if [[ "\$*" == *"# payload-move-noreplace"* && "\$src" == */0_FullRoDiverged ]]; then
  cp -a -- "\$src" "\$dest"
  rm -f -- "\$src/ext_link"
  ln -s "$ro_u_other" "\$src/ext_link"
  exit 3
fi
real_py=\$(PATH="\${PATH#"\$TEST_ENV_DIR/bin:"}" command -v python3)
exec "\$real_py" "\$@"
RO_U_PY
cat << 'RO_U_MV' > "$TEST_ENV_DIR/bin/mv"
#!/usr/bin/env bash
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == */0_FullRoDiverged ]]; then
  echo "mv: cannot move '${@: -2:1}' to '${!#}': Invalid cross-device link" >&2
  exit 1
fi
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
exec "$real_mv" "$@"
RO_U_MV
chmod +x "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
ro_u_ok=true
run_test_case "Failed Full Restore Preserves Diverged 0555 Partial Copy" 1 "ro_unprovable_r_fail.log" \
  --restore 2026-03-11_00-00-03 --backup-conflicts || ro_u_ok=false
rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
ro_u_copy_mode=$(stat -c '%a' "$ro_u_orig/ro_sub/deep" 2>/dev/null || true)
ro_u_ext_mode=$(stat -c '%a' "$ro_u_ext")
ro_u_dest_link=$(readlink -- "$ro_u_orig/ext_link" 2>/dev/null || true)
ro_u_src_link=$(readlink -- "$ro_u_sess/0_FullRoDiverged/ext_link" 2>/dev/null || true)
chmod -R u+rwx "$ro_u_orig" "$ro_u_sess" "$ro_u_ext" 2>/dev/null || true
if [[ "$ro_u_ok" != true ]] \
   || ! grep -qF "kept partial restore copy" "$TEST_ENV_DIR/ro_unprovable_r_fail.log" \
   || grep -qF "Rolled back pre-restore backup" "$TEST_ENV_DIR/ro_unprovable_r_fail.log" \
   || [[ "$ro_u_copy_mode" != "555" || "$ro_u_ext_mode" != "555" ]] \
   || [[ "$ro_u_dest_link" != "$ro_u_ext" || "$ro_u_src_link" != "$ro_u_other" ]] \
   || ! grep -qx 'q-ro-item' "$ro_u_orig/ro_sub/deep/item.txt" \
   || ! grep -qx 'live-original' "${ro_u_orig}.pre-restore-2026-03-11_00-00-03/live.txt" \
   || ! grep -q '^full|0_FullRoDiverged|' "$ro_u_sess/quarantine.meta"; then
  echo -e "${RED}FAIL: failed full restore unlocked or removed a 0555 partial copy whose symlink target diverged (copy_mode=$ro_u_copy_mode ext_mode=$ro_u_ext_mode).${NC}"
  cat "$TEST_ENV_DIR/ro_unprovable_r_fail.log" 2>/dev/null || true
  exit 1
fi
if [[ "$EUID" -ne 0 ]]; then
  setup_mock_env
  ro_nr_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-11_00-00-04"
  ro_nr_orig="$MOCK_HOME/.cache/ro_unreadable_restore_full"
  mkdir -p "$ro_nr_sess/0_FullRoUnreadable/ro_sub" "$ro_nr_orig"
  printf 'secret-item\n' > "$ro_nr_sess/0_FullRoUnreadable/ro_sub/unreadable.txt"
  printf 'live-original\n' > "$ro_nr_orig/live.txt"
  chmod 0000 "$ro_nr_sess/0_FullRoUnreadable/ro_sub/unreadable.txt"
  chmod 0555 "$ro_nr_sess/0_FullRoUnreadable/ro_sub"
  printf 'full|0_FullRoUnreadable|%s|false|%s|%s\n' "$ro_nr_orig" "$ro_u_uid" "$ro_u_gid" > "$ro_nr_sess/quarantine.meta"
  cat << 'RO_NR_PY' > "$TEST_ENV_DIR/bin/python3"
#!/usr/bin/env bash
src="${@: -2:1}" dest="${!#}"
if [[ "$*" == *"# payload-move-noreplace"* && "$src" == */0_FullRoUnreadable ]]; then
  mkdir -p -- "$dest/ro_sub"
  printf 'secret-item\n' > "$dest/ro_sub/unreadable.txt"
  chmod 0000 "$dest/ro_sub/unreadable.txt"
  chmod 0555 "$dest/ro_sub"
  exit 3
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
RO_NR_PY
  cat << 'RO_NR_MV' > "$TEST_ENV_DIR/bin/mv"
#!/usr/bin/env bash
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == */0_FullRoUnreadable ]]; then
  echo "mv: cannot move '${@: -2:1}' to '${!#}': Invalid cross-device link" >&2
  exit 1
fi
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
exec "$real_mv" "$@"
RO_NR_MV
  chmod +x "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
  ro_nr_ok=true
  run_test_case "Failed Full Restore Preserves Unreadable 0000 Partial Copy" 1 "ro_unreadable_r_fail.log" \
    --restore 2026-03-11_00-00-04 --backup-conflicts || ro_nr_ok=false
  rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
  ro_nr_dir_mode=$(stat -c '%a' "$ro_nr_orig/ro_sub" 2>/dev/null || true)
  ro_nr_file_mode=$(stat -c '%a' "$ro_nr_orig/ro_sub/unreadable.txt" 2>/dev/null || true)
  chmod -R u+rwx "$ro_nr_orig" "$ro_nr_sess" 2>/dev/null || true
  if [[ "$ro_nr_ok" != true ]] \
     || ! grep -qF "kept partial restore copy" "$TEST_ENV_DIR/ro_unreadable_r_fail.log" \
     || grep -qF "Rolled back pre-restore backup" "$TEST_ENV_DIR/ro_unreadable_r_fail.log" \
     || [[ "$ro_nr_dir_mode" != "555" || "$ro_nr_file_mode" != "0" ]] \
     || ! grep -qx 'secret-item' "$ro_nr_orig/ro_sub/unreadable.txt" \
     || ! grep -qx 'secret-item' "$ro_nr_sess/0_FullRoUnreadable/ro_sub/unreadable.txt" \
     || ! grep -qx 'live-original' "${ro_nr_orig}.pre-restore-2026-03-11_00-00-04/live.txt" \
     || ! grep -q '^full|0_FullRoUnreadable|' "$ro_nr_sess/quarantine.meta"; then
    echo -e "${RED}FAIL: failed full restore unlocked or removed a partial copy with an unreadable 0000 file (dir_mode=$ro_nr_dir_mode file_mode=$ro_nr_file_mode).${NC}"
    cat "$TEST_ENV_DIR/ro_unreadable_r_fail.log" 2>/dev/null || true
    exit 1
  fi
fi
echo -e "${GREEN}PASS: restore_quarantine keeps unprovable 0555/0000 partial copies and backups untouched.${NC}"

# 3. Pre-move cross-filesystem guard: an unprivileged whole-target cross-fs or cross-mount
# (bind mount: same %d, different %m) move of a source holding a non-empty unwritable
# directory, or an unreadable writable (0300) directory (find_rc != 0 fail-closed), must
# be refused before mv runs (leaving the source untouched and reporting the target), while
# an empty 0555 dir / external link on cross-fs and a non-empty 0555 dir on the same fs
# still quarantine cleanly.
echo -e "\n${BOLD}Test Case: Cross-Filesystem Quarantine Refuses Non-Empty Read-Only Directory${NC}"
setup_mock_env
xro_nonempty="$OUTSIDE_DIR/xro_nonempty"
xro_bind="$OUTSIDE_DIR/xro_bind"
xro_unreadable="$OUTSIDE_DIR/xro_unreadable"
xro_empty="$OUTSIDE_DIR/xro_empty"
xro_samefs="$MOCK_HOME/.cache/xro_samefs"
xro_ext="$OUTSIDE_DIR/xro_ext_ro"
mkdir -p "$xro_nonempty/ro_sub" "$xro_bind/ro_sub" "$xro_unreadable/unreadable_sub" "$xro_empty/ro_empty_sub" "$xro_samefs/ro_sub" "$xro_ext"
printf 'writable-untouched\n' > "$xro_nonempty/writable.txt"
printf 'ro-untouched\n' > "$xro_nonempty/ro_sub/keep.txt"
printf 'bind-writable-untouched\n' > "$xro_bind/writable.txt"
printf 'bind-ro-untouched\n' > "$xro_bind/ro_sub/keep.txt"
printf 'unreadable-writable-untouched\n' > "$xro_unreadable/writable.txt"
printf 'hidden-entry\n' > "$xro_unreadable/unreadable_sub/hidden.txt"
printf 'empty-ok\n' > "$xro_empty/ok.txt"
printf 'ext-ro\n' > "$xro_ext/ext.txt"
ln -s "$xro_ext" "$xro_empty/ext_link"
printf 'samefs-ro\n' > "$xro_samefs/ro_sub/keep.txt"
chmod 0555 "$xro_nonempty/ro_sub" "$xro_bind/ro_sub" "$xro_empty/ro_empty_sub" "$xro_samefs/ro_sub" "$xro_ext"
cat > "$TEST_ENV_DIR/xro_nonempty.conf" <<EOF
safe|XFS ReadOnly|$xro_nonempty|Cross-fs target holding non-empty 0555 dir|0||
EOF
cat > "$TEST_ENV_DIR/xro_bind.conf" <<EOF
safe|Bind ReadOnly|$xro_bind|Same-device different-mount target holding non-empty 0555 dir|0||
EOF
cat > "$TEST_ENV_DIR/xro_unreadable.conf" <<EOF
safe|XFS Unreadable|$xro_unreadable|Cross-fs target holding unreadable writable 0300 dir|0||
EOF
cat > "$TEST_ENV_DIR/xro_empty.conf" <<EOF
safe|XFS EmptyRO|$xro_empty|Cross-fs target holding empty 0555 dir and symlink|0||
EOF
cat > "$TEST_ENV_DIR/xro_samefs.conf" <<EOF
safe|SameFS ReadOnly|$xro_samefs|Same-fs target holding non-empty 0555 dir|0||
EOF
cat > "$TEST_ENV_DIR/bin/stat" <<'XRO_STAT'
#!/usr/bin/env bash
real_stat=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v stat)
if [[ "${1:-}" == "-c" && ( "${2:-}" == "%d" || "${2:-}" == "%d %m" ) ]]; then
  # Revoke access after sizing, when the cross-filesystem move checks its mounts.
  if [[ "$2" == "%d %m" && "$3" -ef "$TEST_ENV_DIR/outside_dir/xro_unreadable" ]]; then
    chmod 0300 "$3/unreadable_sub"
  fi
  case "${3:-}" in
    *xro_nonempty*|*xro_unreadable*|*xro_empty*)
      if [[ "${2:-}" == "%d %m" ]]; then echo "999991 /mnt/xro"; else echo 999991; fi
      exit 0
      ;;
    *xro_bind*)
      if [[ "${2:-}" == "%d %m" ]]; then echo "999992 /mnt/xro_bind"; else echo 999992; fi
      exit 0
      ;;
    */.cache/linux-cleaner/quarantine*)
      if [[ "${2:-}" == "%d %m" ]]; then echo "999992 /home"; else echo 999992; fi
      exit 0
      ;;
  esac
fi
exec "$real_stat" "$@"
XRO_STAT
chmod +x "$TEST_ENV_DIR/bin/stat"
cat > "$TEST_ENV_DIR/bin/df" <<'XRO_DF'
#!/usr/bin/env bash
real_df=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v df)
for arg in "$@"; do
  case "$arg" in
    */.cache/linux-cleaner/quarantine*)
      "$real_df" "$@" > /dev/null 2>&1 || exit 1
      printf 'Avail\n1073741824\n'
      exit 0
      ;;
  esac
done
exec "$real_df" "$@"
XRO_DF
chmod +x "$TEST_ENV_DIR/bin/df"
xro_mv_log="$TEST_ENV_DIR/xro_mv_calls.log"
: > "$xro_mv_log"
cat > "$TEST_ENV_DIR/bin/mv" <<XRO_MV
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$xro_mv_log"
exec /usr/bin/mv "\$@"
XRO_MV
cat > "$TEST_ENV_DIR/bin/python3" <<XRO_PY
#!/usr/bin/env bash
if [[ "\$*" == *"# payload-move-noreplace"* ]]; then
  printf '%s %s\n' "\${@: -2:1}" "\${!#}" >> "$xro_mv_log"
fi
real_py=\$(PATH="\${PATH#"\$TEST_ENV_DIR/bin:"}" command -v python3)
exec "\$real_py" "\$@"
XRO_PY
chmod +x "$TEST_ENV_DIR/bin/mv" "$TEST_ENV_DIR/bin/python3"

xro_ok=true
run_test_case "Cross-FS Read-Only Dir Refused" 1 "xro_nonempty.log" \
  --config "$TEST_ENV_DIR/xro_nonempty.conf" --clean --trash --force || xro_ok=false
xro_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
if [[ "$xro_ok" != true ]] \
   || ! grep -qF "non-empty read-only directory in a cross-filesystem move" "$TEST_ENV_DIR/xro_nonempty.log" \
   || ! grep -q '^Result: cleaned=0 skipped=0 failed=1 ' "$TEST_ENV_DIR/xro_nonempty.log" \
   || ! grep -qx 'Failed targets: XFS ReadOnly' "$TEST_ENV_DIR/xro_nonempty.log" \
   || grep -qF 'xro_nonempty' "$xro_mv_log" \
   || ! grep -qx 'writable-untouched' "$xro_nonempty/writable.txt" \
   || ! grep -qx 'ro-untouched' "$xro_nonempty/ro_sub/keep.txt" \
   || [[ -n "$(find "$xro_qbase" -mindepth 2 -print -quit 2>/dev/null)" ]]; then
  rm -f "$TEST_ENV_DIR/bin/stat" "$TEST_ENV_DIR/bin/df" "$TEST_ENV_DIR/bin/mv" "$TEST_ENV_DIR/bin/python3"
  chmod -R u+rwx "$xro_nonempty" "$xro_bind" "$xro_unreadable" "$xro_empty" "$xro_samefs" "$xro_ext" "$xro_qbase" 2>/dev/null || true
  echo -e "${RED}FAIL: cross-fs quarantine did not refuse non-empty 0555 dir before mv or modified source.${NC}"
  cat "$TEST_ENV_DIR/xro_nonempty.log" "$xro_mv_log" 2>/dev/null || true
  exit 1
fi

# Same device (%d), different mount point (%m) (bind mount): must also refuse before mv.
xro_bind_ok=true
run_test_case "Cross-Mount Same-Device Read-Only Dir Refused" 1 "xro_bind.log" \
  --config "$TEST_ENV_DIR/xro_bind.conf" --clean --trash --force || xro_bind_ok=false
if [[ "$xro_bind_ok" != true ]] \
   || ! grep -qF "non-empty read-only directory in a cross-filesystem move" "$TEST_ENV_DIR/xro_bind.log" \
   || ! grep -q '^Result: cleaned=0 skipped=0 failed=1 ' "$TEST_ENV_DIR/xro_bind.log" \
   || ! grep -qx 'Failed targets: Bind ReadOnly' "$TEST_ENV_DIR/xro_bind.log" \
   || grep -qF 'xro_bind' "$xro_mv_log" \
   || ! grep -qx 'bind-writable-untouched' "$xro_bind/writable.txt" \
   || ! grep -qx 'bind-ro-untouched' "$xro_bind/ro_sub/keep.txt" \
   || [[ -n "$(find "$xro_qbase" -mindepth 2 -print -quit 2>/dev/null)" ]]; then
  rm -f "$TEST_ENV_DIR/bin/stat" "$TEST_ENV_DIR/bin/df" "$TEST_ENV_DIR/bin/mv" "$TEST_ENV_DIR/bin/python3"
  chmod -R u+rwx "$xro_nonempty" "$xro_bind" "$xro_unreadable" "$xro_empty" "$xro_samefs" "$xro_ext" "$xro_qbase" 2>/dev/null || true
  echo -e "${RED}FAIL: cross-mount same-device (bind mount) quarantine did not refuse non-empty 0555 dir before mv.${NC}"
  cat "$TEST_ENV_DIR/xro_bind.log" "$xro_mv_log" 2>/dev/null || true
  exit 1
fi

# Cross-fs target with writable file and unreadable writable (0300) subdir: find exits non-zero
# without a hit, so _cross_fs_has_unwritable_dir must fail closed before mv runs.
xro_unreadable_ok=true
run_test_case "Cross-FS Unreadable Writable Dir Refused" 1 "xro_unreadable.log" \
  --config "$TEST_ENV_DIR/xro_unreadable.conf" --clean --trash --force || xro_unreadable_ok=false
if [[ "$xro_unreadable_ok" != true ]] \
   || ! grep -qF "non-empty read-only directory in a cross-filesystem move" "$TEST_ENV_DIR/xro_unreadable.log" \
   || ! grep -q '^Result: cleaned=0 skipped=0 failed=1 ' "$TEST_ENV_DIR/xro_unreadable.log" \
   || ! grep -qx 'Failed targets: XFS Unreadable' "$TEST_ENV_DIR/xro_unreadable.log" \
   || grep -qF 'xro_unreadable' "$xro_mv_log" \
   || ! grep -qx 'unreadable-writable-untouched' "$xro_unreadable/writable.txt" \
   || [[ ! -d "$xro_unreadable/unreadable_sub" ]] \
   || [[ -n "$(find "$xro_qbase" -mindepth 2 -print -quit 2>/dev/null)" ]]; then
  rm -f "$TEST_ENV_DIR/bin/stat" "$TEST_ENV_DIR/bin/df" "$TEST_ENV_DIR/bin/mv" "$TEST_ENV_DIR/bin/python3"
  chmod -R u+rwx "$xro_nonempty" "$xro_bind" "$xro_unreadable" "$xro_empty" "$xro_samefs" "$xro_ext" "$xro_qbase" 2>/dev/null || true
  echo -e "${RED}FAIL: cross-fs quarantine did not fail closed on unreadable writable (0300) dir before mv.${NC}"
  cat "$TEST_ENV_DIR/xro_unreadable.log" "$xro_mv_log" 2>/dev/null || true
  exit 1
fi

# Empty 0555 subdir and symlink to external non-empty 0555 dir on cross-fs are allowed.
xro_empty_ok=true
run_test_case "Cross-FS Empty 0555 Dir Allowed" 0 "xro_empty.log" \
  --config "$TEST_ENV_DIR/xro_empty.conf" --clean --trash --force || xro_empty_ok=false
if [[ "$xro_empty_ok" != true ]] \
   || [[ -e "$xro_empty" ]] \
   || ! grep -q '^Result: cleaned=1 skipped=0 failed=0 ' "$TEST_ENV_DIR/xro_empty.log" \
   || [[ "$(stat -c '%a' "$xro_ext")" != "555" ]]; then
  rm -f "$TEST_ENV_DIR/bin/stat" "$TEST_ENV_DIR/bin/df" "$TEST_ENV_DIR/bin/mv" "$TEST_ENV_DIR/bin/python3"
  chmod -R u+rwx "$xro_nonempty" "$xro_bind" "$xro_unreadable" "$xro_empty" "$xro_samefs" "$xro_ext" "$xro_qbase" 2>/dev/null || true
  echo -e "${RED}FAIL: cross-fs quarantine wrongly refused empty 0555 dir or followed symlink.${NC}"
  cat "$TEST_ENV_DIR/xro_empty.log" 2>/dev/null || true
  exit 1
fi

# Same-fs non-empty 0555 dir renames cleanly without refusal.
rm -f "$TEST_ENV_DIR/bin/stat" "$TEST_ENV_DIR/bin/df" "$TEST_ENV_DIR/bin/mv" "$TEST_ENV_DIR/bin/python3"
xro_same_ok=true
run_test_case "Same-FS Non-Empty 0555 Dir Allowed" 0 "xro_samefs.log" \
  --config "$TEST_ENV_DIR/xro_samefs.conf" --clean --trash --force || xro_same_ok=false
chmod -R u+rwx "$xro_nonempty" "$xro_bind" "$xro_unreadable" "$xro_samefs" "$xro_ext" "$xro_qbase" 2>/dev/null || true
if [[ "$xro_same_ok" != true ]] \
   || [[ -e "$xro_samefs" ]] \
   || ! grep -q '^Result: cleaned=1 skipped=0 failed=0 ' "$TEST_ENV_DIR/xro_samefs.log"; then
  echo -e "${RED}FAIL: same-fs quarantine wrongly refused non-empty 0555 dir.${NC}"
  cat "$TEST_ENV_DIR/xro_samefs.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: cross-filesystem and bind-mount quarantine refuse non-empty unwritable and unreadable (0300) dirs before mv while allowing empty 0555 dirs, symlinks, and same-fs moves.${NC}"

# 4. Unprivileged whole-target permanent deletion (delete_path_full, including an idle
# filter:cxx_build tree) unlocks user-owned 0555 subdirectories without following
# symlinks or running _unlock_user_dirs on the sudo path. Aged/excluded file-by-file
# cleanup deliberately leaves read-only subtrees alone (see the best-effort prune test).
echo -e "\n${BOLD}Test Case: Permanent Deletion Unlocks User-Owned 0555 Directories${NC}"
setup_mock_env
perm_ro_full="$MOCK_HOME/.cache/perm_ro_full"
perm_ro_cxx="$MOCK_HOME/proj_cxx/build"
perm_ro_ext="$OUTSIDE_DIR/perm_ro_ext"
perm_ro_sudo="$OUTSIDE_DIR/perm_ro_sudo"
mkdir -p "$perm_ro_full/ro_sub/deep" \
  "$perm_ro_cxx/ro_sub" \
  "$perm_ro_ext" "$perm_ro_sudo"

printf 'writable\n' > "$perm_ro_full/writable.txt"
printf 'ro-deep\n' > "$perm_ro_full/ro_sub/deep/keep.txt"
ln -s "$perm_ro_ext" "$perm_ro_full/ext_link"
printf 'ext\n' > "$perm_ro_ext/ext.txt"

printf 'CMAKE_PROJECT_NAME:STATIC=demo\n' > "$perm_ro_cxx/CMakeCache.txt"
printf 'obj\n' > "$perm_ro_cxx/ro_sub/demo.o"
touch -d "10 days ago" "$perm_ro_cxx/CMakeCache.txt" "$perm_ro_cxx/ro_sub/demo.o" "$perm_ro_cxx/ro_sub" "$perm_ro_cxx"

printf 'sudo-item\n' > "$perm_ro_sudo/item.txt"

chmod 0555 "$perm_ro_full/ro_sub/deep" "$perm_ro_full/ro_sub" \
  "$perm_ro_cxx/ro_sub" \
  "$perm_ro_ext" "$perm_ro_sudo"

cat > "$TEST_ENV_DIR/perm_ro.conf" <<EOF
safe|Perm RO Full|$perm_ro_full|Full delete with 0555 subdir|0||
safe|Perm RO Cxx|$perm_ro_cxx|Idle C++ build with 0555 subdir|5||filter:cxx_build
EOF
cat > "$TEST_ENV_DIR/perm_ro_sudo.conf" <<EOF
safe|Perm RO Sudo|$perm_ro_sudo|Privileged delete must not run _unlock_user_dirs|0||
EOF

perm_ro_ok=true
run_test_case "Permanent Deletion Unlocks 0555 Targets" 0 "perm_ro.log" \
  --config "$TEST_ENV_DIR/perm_ro.conf" --clean --force || perm_ro_ok=false
if [[ "$perm_ro_ok" != true ]] \
   || ! grep -q '^Result: cleaned=2 skipped=0 failed=0 ' "$TEST_ENV_DIR/perm_ro.log" \
   || [[ -e "$perm_ro_full" ]] \
   || [[ -e "$perm_ro_cxx" ]] \
   || [[ "$(stat -c '%a' "$perm_ro_ext")" != "555" ]]; then
  chmod -R u+rwx "$perm_ro_full" "$perm_ro_cxx" "$perm_ro_ext" "$perm_ro_sudo" 2>/dev/null || true
  echo -e "${RED}FAIL: whole-target permanent deletion failed on a 0555 dir or followed a symlink.${NC}"
  cat "$TEST_ENV_DIR/perm_ro.log" 2>/dev/null || true
  exit 1
fi

# Sudo delete_path_full must never call _unlock_user_dirs (chmod).
perm_chmod_log="$TEST_ENV_DIR/perm_sudo_chmod.log"
: > "$perm_chmod_log"
cat > "$TEST_ENV_DIR/bin/chmod" <<PERM_CHMOD
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$perm_chmod_log"
exec /usr/bin/chmod "\$@"
PERM_CHMOD
chmod +x "$TEST_ENV_DIR/bin/chmod"
cat > "$TEST_ENV_DIR/perm_sudo_before.sh" <<PERM_SUDO_BEFORE
#!/usr/bin/env bash
if [[ "\${1:-}" == "rm" ]]; then
  /usr/bin/chmod u+rwx -- "$perm_ro_sudo" 2>/dev/null || true
fi
PERM_SUDO_BEFORE
chmod +x "$TEST_ENV_DIR/perm_sudo_before.sh"
perm_sudo_ok=true
MOCK_SUDO_BEFORE="$TEST_ENV_DIR/perm_sudo_before.sh" run_test_case "Sudo delete_path_full Skips _unlock_user_dirs" 0 "perm_ro_sudo.log" \
  --config "$TEST_ENV_DIR/perm_ro_sudo.conf" --clean --force || perm_sudo_ok=false
rm -f "$TEST_ENV_DIR/bin/chmod" "$TEST_ENV_DIR/perm_sudo_before.sh"
chmod -R u+rwx "$perm_ro_ext" "$perm_ro_sudo" 2>/dev/null || true
if [[ "$perm_sudo_ok" != true ]] \
   || [[ -e "$perm_ro_sudo" ]] \
   || ! grep -q '^Result: cleaned=1 skipped=0 failed=0 ' "$TEST_ENV_DIR/perm_ro_sudo.log" \
   || ! grep -qF "with sudo" "$TEST_ENV_DIR/perm_ro_sudo.log" \
   || grep -qF "perm_ro_sudo" "$perm_chmod_log"; then
  echo -e "${RED}FAIL: sudo delete_path_full failed or called chmod via _unlock_user_dirs.${NC}"
  cat "$TEST_ENV_DIR/perm_ro_sudo.log" "$perm_chmod_log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: whole-target permanent deletion (plain and idle filter:cxx_build) unlocks user-owned 0555 dirs without following symlinks, and the sudo path never runs chmod.${NC}"

# 5. action:trash_expire (trash_expire_run) unlocks user-owned 0555 subdirectories in
# expired Trash payloads before rm -rf without following symlinks or touching non-expired entries.
echo -e "\n${BOLD}Test Case: action:trash_expire Unlocks User-Owned 0555 Directories In Expired Payloads${NC}"
setup_mock_env
te_ro_trash="$MOCK_HOME/.local/share/TrashRO"
te_ro_ext="$OUTSIDE_DIR/trash_ro_ext"
mkdir -p "$te_ro_trash/files/expired_ro/ro_sub/deep" "$te_ro_trash/files/fresh_ro/ro_sub" "$te_ro_trash/info" "$te_ro_ext"
printf 'expired-deep\n' > "$te_ro_trash/files/expired_ro/ro_sub/deep/item.txt"
ln -s "$te_ro_ext" "$te_ro_trash/files/expired_ro/ext_link"
printf 'ext-keep\n' > "$te_ro_ext/keep.txt"
printf 'fresh-stay\n' > "$te_ro_trash/files/fresh_ro/ro_sub/stay.txt"
chmod 0555 "$te_ro_trash/files/expired_ro/ro_sub/deep" "$te_ro_trash/files/expired_ro/ro_sub" \
  "$te_ro_trash/files/fresh_ro/ro_sub" "$te_ro_ext"

te_ro_old_date=$(date -d "40 days ago" +%Y-%m-%dT%H:%M:%S)
te_ro_new_date=$(date -d "2 days ago" +%Y-%m-%dT%H:%M:%S)
cat > "$te_ro_trash/info/expired_ro.trashinfo" <<EOF
[Trash Info]
Path=/tmp/expired_ro
DeletionDate=${te_ro_old_date}
EOF
cat > "$te_ro_trash/info/fresh_ro.trashinfo" <<EOF
[Trash Info]
Path=/tmp/fresh_ro
DeletionDate=${te_ro_new_date}
EOF
cat > "$TEST_ENV_DIR/trash_ro.conf" <<EOF
medium|Trash RO|$te_ro_trash|Expired Trash holding 0555 subdir|30||action:trash_expire
EOF

te_ro_ok=true
run_test_case "action:trash_expire Removes Expired 0555 Payload" 0 "trash_ro.log" \
  --config "$TEST_ENV_DIR/trash_ro.conf" --risk medium --clean --force || te_ro_ok=false
te_ro_fresh_mode=$(stat -c '%a' "$te_ro_trash/files/fresh_ro/ro_sub" 2>/dev/null || echo "")
te_ro_ext_mode=$(stat -c '%a' "$te_ro_ext" 2>/dev/null || echo "")
chmod -R u+rwx "$te_ro_trash" "$te_ro_ext" 2>/dev/null || true
if [[ "$te_ro_ok" != true ]] \
   || ! grep -q '^Result: cleaned=1 skipped=0 failed=0 ' "$TEST_ENV_DIR/trash_ro.log" \
   || [[ -e "$te_ro_trash/files/expired_ro" || -e "$te_ro_trash/info/expired_ro.trashinfo" ]] \
   || [[ ! -f "$te_ro_trash/files/fresh_ro/ro_sub/stay.txt" || ! -f "$te_ro_trash/info/fresh_ro.trashinfo" ]] \
   || [[ "$te_ro_fresh_mode" != "555" || "$te_ro_ext_mode" != "555" ]]; then
  echo -e "${RED}FAIL: action:trash_expire failed on expired 0555 payload, kept .trashinfo, followed symlink, or unlocked fresh entry.${NC}"
  cat "$TEST_ENV_DIR/trash_ro.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: action:trash_expire unlocks and removes expired 0555 payloads along with .trashinfo without following symlinks or touching non-expired entries.${NC}"

if [[ "$EUID" -ne 0 ]]; then
  # _find_ancestor_git_marker stops at stat -c %d device boundaries unless GIT_DISCOVERY_ACROSS_FILESYSTEM
  # is truthy, so targets on a separate mount under a dotfiles-repo HOME clean normally while a
  # same-device broken .git (or cross-device walk with GIT_DISCOVERY_ACROSS_FILESYSTEM=1) still fails closed.
  echo -e "\n${BOLD}Test Case: Git Ancestor Marker Honors Filesystem Boundaries And GIT_DISCOVERY_ACROSS_FILESYSTEM${NC}"
  setup_mock_env
  (
    # shellcheck disable=SC2030,SC2031  # deliberately local: this ( ... ) subshell isolates HOME and git config
    export HOME="$MOCK_HOME" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
    git init -q "$MOCK_HOME"
  )
  mkdir -p "$MOCK_HOME/mnt_cache/target"
  printf 'cache\n' > "$MOCK_HOME/mnt_cache/target/item.tmp"
  cat > "$TEST_ENV_DIR/git_fs_boundary.conf" <<'GIT_FS_CONF'
safe|Mount Cache|$HOME/mnt_cache/target|Separate mount under dotfiles HOME|0||
GIT_FS_CONF
  real_git_fs_bin=$(command -v git)
  cat > "$TEST_ENV_DIR/bin/stat" <<'GIT_FS_STAT'
#!/usr/bin/env bash
real_stat=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v stat)
if [[ "${1:-}" == "-c" && "${2:-}" == "%d" ]]; then
  case "${3:-}" in
    */mnt_cache|*/mnt_cache/*) echo 999901; exit 0 ;;
    *) echo 999900; exit 0 ;;
  esac
fi
exec "$real_stat" "$@"
GIT_FS_STAT
  chmod +x "$TEST_ENV_DIR/bin/stat"
  cat > "$TEST_ENV_DIR/bin/git" <<EOF
#!/usr/bin/env bash
across=true
case "\${GIT_DISCOVERY_ACROSS_FILESYSTEM:-}" in
  ""|[fF][aA][lL][sS][eE]|[nN][oO]|[oO][fF][fF]) across=false ;;
esac
if [[ "\${GIT_DISCOVERY_ACROSS_FILESYSTEM:-}" =~ ^[+-]?0+([xX]0+)?[kKmMgG]?\$ ]]; then
  across=false
fi
if [[ "\$across" == false ]]; then
  for arg in "\$@"; do
    case "\$arg" in
      *"$MOCK_HOME/mnt_cache"|*"$MOCK_HOME/mnt_cache/"*)
        printf 'fatal: not a git repository (or any parent up to mount point %s)\nStopping at filesystem boundary (GIT_DISCOVERY_ACROSS_FILESYSTEM not set).\n' "$MOCK_HOME/mnt_cache" >&2
        exit 128
        ;;
    esac
  done
fi
# Confine real Git to the fixture's simulated filesystem, even inside a checkout.
GIT_CEILING_DIRECTORIES="$TEST_ENV_DIR" exec "$real_git_fs_bin" "\$@"
EOF
  chmod +x "$TEST_ENV_DIR/bin/git"
  # The fallback must inspect the marker at HOME despite the caller's ceiling.
  export GIT_CEILING_DIRECTORIES="$MOCK_HOME"

  # 1. Separate device under a dotfiles-repo HOME cleans normally when GIT_DISCOVERY_ACROSS_FILESYSTEM is unset or falsy.
  fs_cross_rc=0
  env -u GIT_DISCOVERY_ACROSS_FILESYSTEM \
    PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
    "$CLEANER_SH" --config "$TEST_ENV_DIR/git_fs_boundary.conf" --force \
    < /dev/null > "$TEST_ENV_DIR/git_fs_cross.log" 2>&1 || fs_cross_rc=$?
  if [[ "$fs_cross_rc" -ne 0 ]] \
     || grep -qF "git-tracked check failed" "$TEST_ENV_DIR/git_fs_cross.log" \
     || [[ -e "$MOCK_HOME/mnt_cache/target" ]]; then
    rm -f "$TEST_ENV_DIR/bin/stat" "$TEST_ENV_DIR/bin/git"
    unset GIT_CEILING_DIRECTORIES
    echo -e "${RED}FAIL: separate-mount target under dotfiles HOME was falsely refused (rc=$fs_cross_rc).${NC}"
    cat "$TEST_ENV_DIR/git_fs_cross.log"
    exit 1
  fi

  mkdir -p "$MOCK_HOME/mnt_cache/target"
  printf 'cache\n' > "$MOCK_HOME/mnt_cache/target/item.tmp"
  fs_false_rc=0
  GIT_DISCOVERY_ACROSS_FILESYSTEM=false \
    PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
    "$CLEANER_SH" --config "$TEST_ENV_DIR/git_fs_boundary.conf" --force \
    < /dev/null > "$TEST_ENV_DIR/git_fs_false.log" 2>&1 || fs_false_rc=$?
  if [[ "$fs_false_rc" -ne 0 ]] \
     || grep -qF "git-tracked check failed" "$TEST_ENV_DIR/git_fs_false.log" \
     || [[ -e "$MOCK_HOME/mnt_cache/target" ]]; then
    rm -f "$TEST_ENV_DIR/bin/stat" "$TEST_ENV_DIR/bin/git"
    unset GIT_CEILING_DIRECTORIES
    echo -e "${RED}FAIL: separate-mount target was refused when GIT_DISCOVERY_ACROSS_FILESYSTEM=false (rc=$fs_false_rc).${NC}"
    cat "$TEST_ENV_DIR/git_fs_false.log"
    exit 1
  fi

  # 2. Same layout with broken .git on the same device still fails closed.
  rm -rf "$MOCK_HOME/.git"
  mkdir -p "$MOCK_HOME/.git" "$MOCK_HOME/same_dev/target" "$MOCK_HOME/mnt_cache/target"
  # A broken repository still has HEAD; an empty .git is not a repository to git.
  printf 'ref: refs/heads/main\n' > "$MOCK_HOME/.git/HEAD"
  printf 'keep\n' > "$MOCK_HOME/same_dev/target/item.tmp"
  printf 'cross\n' > "$MOCK_HOME/mnt_cache/target/item.tmp"
  cat > "$TEST_ENV_DIR/git_fs_same.conf" <<'GIT_FS_SAME_CONF'
safe|Same Dev Target|$HOME/same_dev/target|Same-device target under broken .git|0||
GIT_FS_SAME_CONF
  fs_same_rc=0
  env -u GIT_DISCOVERY_ACROSS_FILESYSTEM \
    PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
    "$CLEANER_SH" --config "$TEST_ENV_DIR/git_fs_same.conf" --force \
    < /dev/null > "$TEST_ENV_DIR/git_fs_same.log" 2>&1 || fs_same_rc=$?
  if [[ "$fs_same_rc" -ne 0 ]] \
     || ! grep -qF "[SKIP] Same Dev Target: skipped: git-tracked check failed." "$TEST_ENV_DIR/git_fs_same.log" \
     || [[ ! -f "$MOCK_HOME/same_dev/target/item.tmp" ]]; then
    rm -f "$TEST_ENV_DIR/bin/stat" "$TEST_ENV_DIR/bin/git"
    unset GIT_CEILING_DIRECTORIES
    echo -e "${RED}FAIL: same-device target under broken .git did not fail closed (rc=$fs_same_rc).${NC}"
    cat "$TEST_ENV_DIR/git_fs_same.log"
    exit 1
  fi

  # 3. With GIT_DISCOVERY_ACROSS_FILESYSTEM=1, the ancestor walk crosses the device boundary like git and fails closed on broken .git.
  fs_across_rc=0
  GIT_DISCOVERY_ACROSS_FILESYSTEM=1 \
    PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
    "$CLEANER_SH" --config "$TEST_ENV_DIR/git_fs_boundary.conf" --force \
    < /dev/null > "$TEST_ENV_DIR/git_fs_across.log" 2>&1 || fs_across_rc=$?
  rm -f "$TEST_ENV_DIR/bin/stat" "$TEST_ENV_DIR/bin/git"
  unset GIT_CEILING_DIRECTORIES
  if [[ "$fs_across_rc" -ne 0 ]] \
     || ! grep -qF "[SKIP] Mount Cache: skipped: git-tracked check failed." "$TEST_ENV_DIR/git_fs_across.log" \
     || [[ ! -f "$MOCK_HOME/mnt_cache/target/item.tmp" ]]; then
    echo -e "${RED}FAIL: GIT_DISCOVERY_ACROSS_FILESYSTEM=1 did not cross device boundary to fail closed on broken .git (rc=$fs_across_rc).${NC}"
    cat "$TEST_ENV_DIR/git_fs_across.log"
    exit 1
  fi
  echo -e "${GREEN}PASS: git ancestor marker walk stops at filesystem boundaries unless GIT_DISCOVERY_ACROSS_FILESYSTEM is truthy and still fails closed on same-device broken .git.${NC}"
else
  echo -e "${YELLOW}SKIP: Git ancestor filesystem boundary checks require a non-root user.${NC}"
fi

# --doctor catches truthy LINUX_CLEANER_RETRY_FAILED in timer env and monitor.env when last-report.txt has no failed targets.
echo -e "\n${BOLD}Test Case: Doctor Flags Truthy LINUX_CLEANER_RETRY_FAILED Without Failed Targets${NC}"
if ! python3 - "$CLEANER_SH" <<'DOCTOR_RETRY_FAILED_PY'; then
import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile

cleaner = sys.argv[1]
root = pathlib.Path(tempfile.mkdtemp(prefix="test_doc_retry_failed_"))
try:
    home = root / "home"
    cfg_dir = home / ".config/linux-cleaner"
    state_dir = home / "state/linux-cleaner"
    bin_dir = root / "bin"
    cfg_dir.mkdir(parents=True)
    state_dir.mkdir(parents=True)
    bin_dir.mkdir()

    cfg = root / "cleaner.conf"
    cfg.write_text(f"safe|Dummy|{home}/dummy|Dummy target|0||\n", encoding="utf-8")

    for tool in ("pgrep", "flock", "git", "notify-send"):
        tb = bin_dir / tool
        tb.write_text("#!/usr/bin/env bash\nexit 0\n", encoding="utf-8")
        tb.chmod(0o755)
    tb_timeout = bin_dir / "timeout"
    tb_timeout.write_text("#!/usr/bin/env bash\nwhile [[ \"${1:-}\" == -* ]]; do shift; done\nshift\nexec \"$@\"\n", encoding="utf-8")
    tb_timeout.chmod(0o755)

    sc = bin_dir / "systemctl"
    sc.write_text(
        "#!/usr/bin/env bash\n"
        'if [[ "${1:-}" == "--user" && "${2:-}" == "is-enabled" ]]; then\n'
        '  case "${3:-}" in\n'
        "    linux-cleaner-clean.timer) echo enabled; exit 0 ;;\n"
        "    *) echo disabled; exit 1 ;;\n"
        "  esac\n"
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
        "XDG_CONFIG_HOME": str(home / ".config"),
        "XDG_STATE_HOME": str(state_dir.parent),
        "PATH": f"{bin_dir}:{os.environ.get('PATH', '/usr/bin:/bin')}",
        "NO_COLOR": "1",
    })

    def run_doc(*args):
        return subprocess.run(
            ["bash", cleaner, "--config", str(cfg), "--doctor", *args],
            env=base_env,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=30,
            check=False,
        )

    env_file = cfg_dir / "env"
    mon_file = cfg_dir / "monitor.env"
    report_file = state_dir / "last-report.txt"

    # 1. Missing last-report.txt with truthy LINUX_CLEANER_RETRY_FAILED fails --strict in both env and monitor.env.
    env_file.write_text("LINUX_CLEANER_RETRY_FAILED=1\n", encoding="utf-8")
    mon_file.write_text("LINUX_CLEANER_RETRY_FAILED=YES\n", encoding="utf-8")
    r_txt = run_doc()
    assert r_txt.returncode == 0, (r_txt.returncode, r_txt.stdout, r_txt.stderr)
    assert "WARN: daily timer plan:" in r_txt.stdout and "; retry-failed has no failed targets" in r_txt.stdout, r_txt.stdout
    assert "WARN: monitor env:" in r_txt.stdout and "(retry-failed has no failed targets)" in r_txt.stdout, r_txt.stdout

    r_miss = run_doc("--strict", "--json")
    assert r_miss.returncode == 1, (r_miss.returncode, r_miss.stdout, r_miss.stderr)
    d_miss = json.loads(r_miss.stdout)
    assert d_miss["ready"] is False and d_miss["exit_code"] == 1, d_miss
    assert d_miss["daily_timer_plan"]["status"] == "warn", d_miss["daily_timer_plan"]
    assert d_miss["daily_timer_plan"]["problems"] == ["retry-failed has no failed targets"], d_miss["daily_timer_plan"]
    assert d_miss["monitor_env"]["status"] == "warn", d_miss["monitor_env"]
    assert d_miss["monitor_env"]["problems"] == ["retry-failed has no failed targets"], d_miss["monitor_env"]

    # 2. Report with zero failed targets still flags retry-failed has no failed targets.
    report_file.write_text(
        "Saved: 2026-11-29 12:00:00\n"
        "Result: cleaned=1 skipped=0 failed=0 elapsed=1s\n",
        encoding="utf-8",
    )
    r_zero = run_doc("--strict", "--json")
    assert r_zero.returncode == 1, (r_zero.returncode, r_zero.stdout, r_zero.stderr)
    d_zero = json.loads(r_zero.stdout)
    assert d_zero["daily_timer_plan"]["problems"] == ["retry-failed has no failed targets"], d_zero["daily_timer_plan"]
    assert d_zero["monitor_env"]["problems"] == ["retry-failed has no failed targets"], d_zero["monitor_env"]

    # 3. Report with a recorded failed target clears the retry-failed problem in both env files.
    report_file.write_text(
        "Saved: 2026-11-29 12:00:00\n"
        "Result: cleaned=0 skipped=0 failed=1 elapsed=1s\n"
        "Failed target: Dummy\n",
        encoding="utf-8",
    )
    r_has = run_doc("--json")
    assert r_has.returncode == 0, (r_has.returncode, r_has.stdout, r_has.stderr)
    d_has = json.loads(r_has.stdout)
    assert d_has["daily_timer_plan"]["status"] == "ok" and d_has["daily_timer_plan"]["problems"] == [], d_has["daily_timer_plan"]
    assert d_has["monitor_env"]["status"] == "ok" and d_has["monitor_env"]["problems"] == [], d_has["monitor_env"]

    # 4. Falsy LINUX_CLEANER_RETRY_FAILED with no report passes --strict cleanly.
    report_file.unlink()
    env_file.write_text("LINUX_CLEANER_RETRY_FAILED=0\n", encoding="utf-8")
    mon_file.write_text("LINUX_CLEANER_RETRY_FAILED=false\n", encoding="utf-8")
    r_off = run_doc("--strict", "--json")
    assert r_off.returncode == 0, (r_off.returncode, r_off.stdout, r_off.stderr)
    d_off = json.loads(r_off.stdout)
    assert d_off["ready"] is True and d_off["daily_timer_plan"]["problems"] == [] and d_off["monitor_env"]["problems"] == [], d_off
finally:
    shutil.rmtree(root, ignore_errors=True)
DOCTOR_RETRY_FAILED_PY
  echo -e "${RED}FAIL: Doctor retry-failed env check failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --doctor detects truthy LINUX_CLEANER_RETRY_FAILED without failed targets in env and monitor.env.${NC}"

if [[ "$EUID" -ne 0 ]]; then
  # An empty .git directory above a target is not a repository (git ignores it; another
  # process can create one under /tmp at any moment), so it must not refuse the target,
  # while a .git holding HEAD (a broken repository) still does.
  echo -e "\n${BOLD}Test Case: Empty Ancestor .git Is Not A Repository Marker${NC}"
  setup_mock_env
  eg_empty="$MOCK_HOME/eg_empty"
  # Git can discover a healthy outer checkout past the broken inner HEAD.
  git init -q "$MOCK_HOME/enclosing"
  eg_head="$MOCK_HOME/enclosing/eg_head"
  mkdir -p "$eg_empty/.git" "$eg_empty/cache/sub" "$eg_head/.git" "$eg_head/cache/sub"
  printf 'payload\n' > "$eg_empty/cache/sub/f"
  printf 'payload\n' > "$eg_head/cache/sub/f"
  printf 'ref: refs/heads/main\n' > "$eg_head/.git/HEAD"
  cat > "$TEST_ENV_DIR/empty_git.conf" <<EOF
safe|Empty Git Ancestor|$eg_empty/cache|empty .git above|0||
safe|Head Git Ancestor|$eg_head/cache|.git with HEAD above|0||
EOF
  eg_json="$TEST_ENV_DIR/empty_git.json"
  if ! GIT_CEILING_DIRECTORIES="$MOCK_HOME/enclosing" HOME="$MOCK_HOME" PATH="$TEST_ENV_DIR/bin:$PATH" \
       "$CLEANER_SH" --config "$TEST_ENV_DIR/empty_git.conf" --dry-run --json > "$eg_json" 2>/dev/null \
     || ! python3 - "$eg_json" <<'EMPTY_GIT_PY'
import json, sys
d = json.load(open(sys.argv[1]))
by = {t["name"]: t for t in d["targets"]}
assert by["Empty Git Ancestor"]["status"] == "found", by["Empty Git Ancestor"]
assert by["Head Git Ancestor"]["status"] == "skipped", by["Head Git Ancestor"]
assert by["Head Git Ancestor"].get("reason") == "git-tracked check failed", by["Head Git Ancestor"]
EMPTY_GIT_PY
  then
    echo -e "${RED}FAIL: an empty ancestor .git refused a target, or a .git holding HEAD did not.${NC}"
    cat "$eg_json" 2>/dev/null || true
    exit 1
  fi
  echo -e "${GREEN}PASS: an empty ancestor .git is ignored while a .git holding HEAD still fails closed.${NC}"
else
  echo -e "${YELLOW}SKIP: Empty and broken ancestor .git checks require a non-root user.${NC}"
fi

echo -e "\n${BOLD}Test Case: Repository Target Is Refused As Root Without Git Checks${NC}"
# As root (or without git) the tracked-file check cannot run, so a target that is
# itself a repository is refused, while a build dir inside a repository still counts.
if [[ "$EUID" -eq 0 ]] || command -v fakeroot >/dev/null 2>&1; then
  root_git_runner=()
  if [[ "$EUID" -ne 0 ]]; then
    root_git_runner=(fakeroot --)
  fi
  setup_mock_env
  cat > "$TEST_ENV_DIR/bin/git" <<'ROOT_GIT_STUB'
#!/usr/bin/env bash
: > "$0.called"
exit 1
ROOT_GIT_STUB
  chmod +x "$TEST_ENV_DIR/bin/git"
  rg_base="$MOCK_HOME/rootgit"
  mkdir -p "$rg_base/repo/.git" "$rg_base/linked" "$rg_base/bare/objects" "$rg_base/emptygit/.git" \
    "$rg_base/proj/.git" "$rg_base/proj/build"
  printf 'ref: refs/heads/main\n' > "$rg_base/repo/.git/HEAD"
  printf 'gitdir: %s\n' "$rg_base/proj/.git" > "$rg_base/linked/.git"
  printf 'ref: refs/heads/main\n' > "$rg_base/bare/HEAD"
  printf 'ref: refs/heads/main\n' > "$rg_base/proj/.git/HEAD"
  printf 'object\n' > "$rg_base/proj/build/a.o"
  printf 'payload\n' > "$rg_base/emptygit/f"
  cat > "$TEST_ENV_DIR/rootgit.conf" <<EOF
safe|Repo Target|$rg_base/repo|work tree|0||
safe|Linked Target|$rg_base/linked|gitdir file|0||
safe|Bare Target|$rg_base/bare|bare repository|0||
safe|Empty Git Target|$rg_base/emptygit|empty .git|0||
safe|Build In Repo|$rg_base/proj/build|build output|0||
EOF
  rg_json="$TEST_ENV_DIR/rootgit.json"
  if ! GIT_CEILING_DIRECTORIES="$TEST_ENV_DIR" HOME="$MOCK_HOME" PATH="$TEST_ENV_DIR/bin:$PATH" \
       "${root_git_runner[@]}" "$CLEANER_SH" --config "$TEST_ENV_DIR/rootgit.conf" --dry-run --json > "$rg_json" 2>/dev/null \
     || ! python3 - "$rg_json" <<'ROOT_GIT_PY'
import json, sys
d = json.load(open(sys.argv[1]))
by = {t["name"]: t for t in d["targets"]}
for name in ("Repo Target", "Linked Target", "Bare Target"):
    assert by[name]["status"] == "skipped", by[name]
    assert by[name].get("reason") == "git-tracked check failed", by[name]
for name in ("Empty Git Target", "Build In Repo"):
    assert by[name]["status"] == "found", by[name]
ROOT_GIT_PY
  then
    echo -e "${RED}FAIL: as root a repository target was not refused, or a non-repository target was.${NC}"
    cat "$rg_json" 2>/dev/null || true
    exit 1
  fi
  if [[ -e "$TEST_ENV_DIR/bin/git.called" ]]; then
    echo -e "${RED}FAIL: the root repository guard invoked git.${NC}"
    exit 1
  fi
  echo -e "${GREEN}PASS: as root a repository target is refused while a build dir inside a repository is still found.${NC}"
else
  echo -e "${YELLOW}SKIP: the root repository-target check requires root or fakeroot.${NC}"
fi

echo -e "\n${BOLD}Test Case: Doctor Reports The Run History State Read-Only${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'DOCTOR_HISTORY_PY'; then
import json
import os
import pathlib
import shutil
import subprocess
import sys

cleaner = sys.argv[1]
work = pathlib.Path(sys.argv[2]) / "doctor_history"
home = work / "home"
state_root = work / "state"
state_dir = state_root / "linux-cleaner"
history = state_dir / "history.tsv"
target = home / ".cache" / "doctor-history-fixture"
conf = work / "c.conf"
bin_dir = work / "bin"
home.mkdir(parents=True)
bin_dir.mkdir()
conf.write_text(f"safe|Doctor History Fixture|{target}|doctor history fixture|0||\n", encoding="utf-8")
# Disabled timers keep the doctor output independent of the host's user units.
(bin_dir / "systemctl").write_text("#!/usr/bin/env bash\necho disabled\nexit 1\n", encoding="utf-8")
(bin_dir / "systemctl").chmod(0o755)
real_stat = shutil.which("stat")
assert real_stat, "stat not found"
# Reports the state directory as root-owned mode 0500 when DOCTOR_HISTORY_FOREIGN names it:
# only the owner, not the mode, keeps chmod 700 from repairing it.
(bin_dir / "stat").write_text(
    "#!/usr/bin/env bash\n"
    'if [[ -n "${DOCTOR_HISTORY_FOREIGN:-}" && "$1" == -c && "$2" == "%u %a" && "$3" == -- && "$4" == "$DOCTOR_HISTORY_FOREIGN" ]]; then\n'
    "  echo '0 500'\n"
    "  exit 0\n"
    "fi\n"
    f'exec "{real_stat}" "$@"\n',
    encoding="utf-8",
)
(bin_dir / "stat").chmod(0o755)

env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_", "JOURNAL_STREAM", "DOCTOR_HISTORY_"))}
env.update(HOME=str(home), XDG_CONFIG_HOME=str(work / "cfg"), XDG_STATE_HOME=str(state_root), NO_COLOR="1",
           PATH=f"{bin_dir}{os.pathsep}{env.get('PATH', '')}")


def run(*args, extra=None):
    return subprocess.run([cleaner, "--config", str(conf), *args], env=dict(env, **(extra or {})),
                          capture_output=True, text=True, check=False, timeout=120)


def snapshot():
    # Every entry under the state root with its type, mode, size, mtime and link target.
    out = {}
    if not state_root.exists():
        return out
    for dirpath, dirnames, filenames in os.walk(state_root):
        for name in dirnames + filenames:
            p = pathlib.Path(dirpath) / name
            st = p.lstat()
            out[str(p)] = (st.st_mode, st.st_size, st.st_mtime_ns, os.readlink(p) if p.is_symlink() else None)
    return out


def check(label, level, detail, status, runs=None, last_success=None, extra=None):
    before = snapshot()
    r_txt = run("--doctor", extra=extra)
    r_json = run("--doctor", "--json", extra=extra)
    r_strict = run("--doctor", "--strict", extra=extra)
    r_strict_json = run("--doctor", "--strict", "--json", extra=extra)
    assert snapshot() == before, (label, "doctor changed the state tree", before, snapshot())
    assert r_txt.returncode == 0 and r_json.returncode == 0, (label, r_txt, r_json)
    lines = r_txt.stdout.splitlines()
    hist_lines = [ln for ln in lines if ": run history: " in ln]
    assert hist_lines == [f"{level}: run history: {detail}"], (label, hist_lines)
    idx = lines.index(hist_lines[0])
    assert lines[idx - 1].split(": ", 1)[1].startswith("last cleanup: "), (label, lines[idx - 1])
    d = json.loads(r_json.stdout)
    keys = list(d)
    assert keys.index("run_history") == keys.index("last_cleanup") + 1, (label, keys)
    assert d["run_history"] == {"status": status, "runs": runs, "last_success": last_success}, (label, d["run_history"])
    hist_warnings = [w for w in d["warnings"] if w.startswith("run history: ")]
    d_strict = json.loads(r_strict_json.stdout)
    if level == "WARN":
        assert hist_warnings == [f"run history: {detail}"], (label, d["warnings"])
        assert r_strict.returncode == 1 and r_strict_json.returncode == 1, (label, r_strict, r_strict_json)
        assert d_strict["ready"] is False and d_strict["exit_code"] == 1, (label, d_strict)
    else:
        assert hist_warnings == [], (label, d["warnings"])
        expected_rc = 1 if d["warnings"] else 0
        assert r_strict.returncode == expected_rc and r_strict_json.returncode == expected_rc, (label, d["warnings"], r_strict)
    assert d_strict["warnings"] == d["warnings"], (label, d_strict["warnings"], d["warnings"])
    return d


def history_summary():
    r = subprocess.run([cleaner, "--report", "--history", "--json"], env=env, capture_output=True, text=True, check=False, timeout=60)
    assert r.returncode == 0, r
    return json.loads(r.stdout)["summary"]


# Absent: no state directory at all, then an empty one.
check("absent-no-state-dir", "INFO", "none recorded", "none_recorded")
state_dir.mkdir(parents=True, mode=0o700)
check("absent", "INFO", "none recorded", "none_recorded")

# Healthy: the count and last success match --report --history.
ok1 = "2026-01-01T00:00:00\tcompleted\t1\t0\t0\t3\t0\t5"
bad_run = "2026-01-02T00:00:00\tcompleted\t1\t0\t2\t3\t-\t-"
ok2 = "2026-01-03T00:00:00\tnothing_to_clean\t0\t0\t0\t1\t-\t-"
history.write_text("\n".join([ok1, ok2, bad_run]) + "\n", encoding="utf-8")
history.chmod(0o600)
summary = history_summary()
assert summary["runs"] == 3 and summary["last_success"] == "2026-01-03T00:00:00", summary
check("healthy", "INFO", "3 run(s), last success 2026-01-03T00:00:00", "ok", 3, "2026-01-03T00:00:00")

# No healthy record.
history.write_text(bad_run + "\n" + bad_run.replace("01-02", "01-04") + "\n", encoding="utf-8")
assert history_summary()["runs"] == 2 and history_summary()["last_success"] is None
check("no-healthy", "INFO", "2 run(s), last success none", "ok", 2, None)

# One malformed line is not counted, like --report --history.
history.write_text("\n".join([ok1, "not\ta\trecord", ok2]) + "\n", encoding="utf-8")
summary = history_summary()
assert summary["runs"] == 2, summary
check("malformed", "INFO", "2 run(s), last success 2026-01-03T00:00:00", "ok", 2, "2026-01-03T00:00:00")

# A healthy record saved without a time prints '-' and is null in JSON.
history.write_text(ok1.replace("2026-01-01T00:00:00", "-", 1) + "\n", encoding="utf-8")
check("untimed", "INFO", "1 run(s), last success -", "ok", 1, None)
history.unlink()

# Symlinked history.tsv, dangling or not.
decoy = work / "decoy.tsv"
decoy.write_text(ok1 + "\n", encoding="utf-8")
history.symlink_to(decoy)
check("symlink", "WARN", "history is symlinked", "warn")
history.unlink()
history.symlink_to(work / "missing.tsv")
check("dangling-symlink", "WARN", "history is symlinked", "warn")
history.unlink()

# A directory at the history path.
history.mkdir()
check("directory", "WARN", "history is not a regular file", "warn")
history.rmdir()

# An unreadable history.tsv, and a state directory the cleanup cannot make writable:
# the stat stub reports it root-owned, so chmod 700 could not repair it.
history.write_text(ok1 + "\n", encoding="utf-8")
if os.geteuid() != 0:
    history.chmod(0)
    try:
        if not os.access(history, os.R_OK):
            check("unreadable", "WARN", "history not readable", "warn")
    finally:
        history.chmod(0o600)
    state_dir.chmod(0o500)
    try:
        check("foreign-unwritable", "WARN", "state directory not writable", "warn",
              extra={"DOCTOR_HISTORY_FOREIGN": str(state_dir)})
        # An owned directory that only lacks the write bit is repaired by the
        # cleanup's chmod 700, so the doctor reports it healthy and a real cleanup appends.
        check("owned-0500", "INFO", "1 run(s), last success 2026-01-01T00:00:00", "ok", 1, "2026-01-01T00:00:00")
        target.mkdir(parents=True)
        (target / "f").write_text("x", encoding="utf-8")
        r = run("--clean", "--force")
        assert r.returncode == 0 and "cleanup history" not in r.stderr, r
        assert len(history.read_text(encoding="utf-8").splitlines()) == 2, history.read_text(encoding="utf-8")
    finally:
        state_dir.chmod(0o700)
    # No history yet in an unwritable foreign state directory also warns.
    history.unlink()
    state_dir.chmod(0o500)
    try:
        check("foreign-unwritable-absent", "WARN", "state directory not writable", "warn",
              extra={"DOCTOR_HISTORY_FOREIGN": str(state_dir)})
    finally:
        state_dir.chmod(0o700)
else:
    print("SKIP: unreadable and unwritable run history checks require a non-root user.")
DOCTOR_HISTORY_PY
  echo -e "${RED}FAIL: --doctor run history line test failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --doctor reports absent, healthy, malformed, symlinked, non-regular, unreadable and unwritable run history read-only, and --strict fails on its warnings.${NC}"
