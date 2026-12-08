# shellcheck shell=bash
# SPDX-License-Identifier: GPL-3.0-or-later
# shellcheck source=tests/lib/harness.sh
[[ -n "${CLEANER_TEST_HARNESS_LOADED:-}" ]] || source "$(dirname "${BASH_SOURCE[0]}")/../lib/harness.sh"
echo -e "\n${BOLD}Test Case: Purge Dry Run Preview Consistency${NC}"
# Purge previews use the real selector/hold rules without opening the mutation path.
python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'PURGE_PREVIEW_PY'
import fcntl, hashlib, json, os, pathlib, re, subprocess, sys, tempfile, time

cleaner = sys.argv[1]
with tempfile.TemporaryDirectory(prefix="purge-preview-", dir=sys.argv[2]) as directory:
    root = pathlib.Path(directory)
    bindir = root / "bin"
    bindir.mkdir()
    trace = root / "forbidden-calls"
    for command in ("sudo", "rm", "mkdir", "rmdir", "mv", "cp", "touch", "mktemp", "flock"):
        stub = bindir / command
        stub.write_text('#!/bin/sh\nprintf "%s\\n" "$0" >> "$PURGE_PREVIEW_TRACE"\nexit 99\n')
        stub.chmod(0o755)
    base_env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
    names = [f"2020-01-0{i}_00-00-00" for i in range(1, 5)]
    cases = [("older-than:30", [0, 2], [1]), ("max-size:budget", [0], [1]),
             ("keep-latest:2", [0], [1]), ("latest", [3], []),
             ("all", [0, 2, 3], [1]), (names[2], [2], []),
             ("older-than:99999", [], []), ("max-size:1G", [], []),
             ("keep-latest:4", [], []), ("all-held", [], [0, 1, 2, 3])]

    def snapshot(home):
        result = {}
        for path in [home, *home.rglob("*")]:
            stat = path.lstat()
            result[str(path.relative_to(home))] = (
                stat.st_mode, stat.st_size, stat.st_mtime_ns, stat.st_ino,
                hashlib.sha256(path.read_bytes()).hexdigest() if path.is_file() else None)
        return result

    for index, (selector, selected, skipped) in enumerate(cases):
        home = root / str(index)
        quarantine = home / ".cache/linux-cleaner/quarantine"
        sessions = [quarantine / name for name in names]
        for i, session in enumerate(sessions):
            session.mkdir(parents=True)
            (session / "payload").write_bytes(b"x" * (64 * (i + 1)))
            (session / "quarantine.meta").write_text(f"full|payload|{home}/dest-{i}|false|0|0\n")
        (sessions[1] / ".hold").write_text("held\n")
        if selector == "all-held":
            selector = "all"
            for session in sessions:
                (session / ".hold").write_text("held\n")
        for session in sessions[:3]:
            os.utime(session, (time.time() - 40 * 86400,) * 2)
        if selector == "max-size:budget":
            budget = sum(int(subprocess.check_output(["du", "-sb", str(s)]).split()[0]) for s in sessions[2:])
            selector = f"max-size:{budget}"
        expected_rows = [
            f"  {names[i]}  size="
            + subprocess.check_output(["du", "-sh", str(sessions[i])], text=True).split()[0]
            + "  date="
            + subprocess.check_output(["stat", "-c", "%y", str(sessions[i])], text=True).split(".")[0]
            for i in selected
        ]
        log = home / "operations.log"
        log.write_text("existing log\n")
        report = home / "state/linux-cleaner/last-report.txt"
        report.parent.mkdir(parents=True)
        report.write_text("existing report\n")
        env = base_env | {"HOME": str(home), "XDG_STATE_HOME": str(home / "state"),
                          "XDG_CONFIG_HOME": str(home / "config"), "NO_COLOR": "1",
                          "LINUX_CLEANER_FORCE": "1", "LINUX_CLEANER_LOG": str(log),
                          "LINUX_CLEANER_PREVIEW_METRICS_FILE": str(home / "preview.prom"),
                          "LINUX_CLEANER_METRICS_FILE": str(home / "cleanup.prom")}
        preview_env = env | {"PATH": str(bindir) + ":" + env["PATH"], "PURGE_PREVIEW_TRACE": str(trace)}

        def preview(args, status=0):
            before = snapshot(home)
            result = subprocess.run([cleaner, *args], env=preview_env, stdin=subprocess.DEVNULL,
                                    capture_output=True, text=True, timeout=20)
            assert result.returncode == status, (selector, args, result)
            if status == 0:
                rows = [line for line in result.stdout.splitlines() if re.match(r"^  \S+  size=", line)]
                assert rows == expected_rows, (selector, rows, expected_rows, result)
                assert "Permanently delete" not in result.stdout and "Purged " not in result.stdout, result
                held = re.findall(r"^Skipping held session (\S+) ", result.stdout, re.M)
                assert held == [names[i] for i in skipped], (selector, held, skipped, result)
                if selected or skipped:
                    assert "=== Would purge Quarantine Sessions ===" in result.stdout, result
            assert snapshot(home) == before and not trace.exists(), (selector, "preview mutated state")
            return result

        args = ["--purge-sessions", selector, "--dry-run", "--log", str(home / "new.log")]
        preview(args)  # No lock exists yet, even with inherited FORCE and logging enabled.
        lock = home / ".cache/linux-cleaner/cleaner.lock"
        lock.write_text("keep lock contents\n")
        with lock.open("r+") as locked:
            fcntl.flock(locked, fcntl.LOCK_EX | fcntl.LOCK_NB)
            preview(["--dry-run", "--purge-sessions", selector, "--lock-wait", "1"])
            preview(["--force", *args])
            before_json = snapshot(home)
            json_res = subprocess.run([cleaner, *args, "--json"], env=preview_env, stdin=subprocess.DEVNULL,
                                      capture_output=True, text=True, timeout=20)
            assert json_res.returncode == 0 and json_res.stderr == "", (selector, json_res)
            pdata = json.loads(json_res.stdout)
            assert pdata["selector"] == selector, pdata
            assert [s["timestamp"] for s in pdata["sessions"]] == [names[i] for i in selected], pdata
            assert pdata["held_skipped"] == [names[i] for i in skipped], pdata
            assert pdata["purge_count"] == len(selected) and pdata["held_skipped_count"] == len(skipped), pdata
            assert snapshot(home) == before_json and not trace.exists(), (selector, "json preview mutated state")
            result = preview([*args, "--force", "--json"], 1)
            assert "json is valid only" in result.stderr, result
            result = preview(["--purge-sessions", selector, "--json"], 1)
            assert "json is valid only" in result.stderr, result
            if selector == "latest":
                (sessions[3] / ".hold").write_text("held latest\n")
                for held_selector in ("latest", names[3]):
                    result = preview(["--purge-sessions", held_selector, "--dry-run"], 1)
                    assert "is held" in result.stderr, result
                (sessions[3] / ".hold").unlink()
        result = subprocess.run([cleaner, "--purge-sessions", selector, "--force"], env=env,
                                stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=20)
        assert result.returncode == 0, result
        deleted = [i for i, session in enumerate(sessions) if not session.exists()]
        assert deleted == selected, (selector, deleted, selected, result)
        assert re.findall(r"^Purged (\S+)$", result.stdout, re.M) == [names[i] for i in selected], result
        print("PASS: Purge Preview " + selector + " matches real purge without state changes", flush=True)
PURGE_PREVIEW_PY

echo -e "\n${BOLD}Test Case: Forced Purge Sessions JSON Result${NC}"
# A real purge with the CLI --force and --json prints one result object on stdout:
# the sessions it deleted with their bytes, failures and held skips; human lines go to stderr.
if ! python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'PURGE_JSON_RESULT_PY'; then
import json, os, pathlib, re, subprocess, sys, tempfile, time

cleaner = sys.argv[1]
names = [f"2020-02-0{i}_00-00-00" for i in range(1, 5)]
cases = [("older-than:30", [0, 2], [1]), ("max-size:budget", [0], [1]),
         ("keep-latest:2", [0], [1]), ("latest", [3], []),
         ("all", [0, 2, 3], [1]), (names[2], [2], []),
         ("older-than:99999", [], []), ("max-size:1G", [], []),
         ("keep-latest:4", [], []), ("all-held", [], [0, 1, 2, 3])]
base_env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}

def make_env(home):
    return base_env | {"HOME": str(home), "XDG_STATE_HOME": str(home / "state"),
                       "XDG_CONFIG_HOME": str(home / "config"), "NO_COLOR": "1"}

def run(home, args, extra=None):
    return subprocess.run([cleaner, *args], env=make_env(home) | (extra or {}), stdin=subprocess.DEVNULL,
                          capture_output=True, text=True, timeout=30)

def one_object(res):
    assert res.stdout.endswith("\n") and res.stdout.count("\n") == 1, res
    return json.loads(res.stdout)

with tempfile.TemporaryDirectory(prefix="purge-json-result-", dir=sys.argv[2]) as directory:
    root = pathlib.Path(directory)
    for index, (selector, selected, skipped) in enumerate(cases):
        home = root / str(index)
        quarantine = home / ".cache/linux-cleaner/quarantine"
        sessions = [quarantine / name for name in names]
        for i, session in enumerate(sessions):
            session.mkdir(parents=True)
            (session / "payload").write_bytes(b"x" * (4096 * (i + 1)))
            (session / "quarantine.meta").write_text(f"full|payload|{home}/dest-{i}|false|0|0\n")
        (sessions[1] / ".hold").write_text("held\n")
        if selector == "all-held":
            selector = "all"
            for session in sessions:
                (session / ".hold").write_text("held\n")
        for session in sessions[:3]:
            os.utime(session, (time.time() - 40 * 86400,) * 2)
        if selector == "max-size:budget":
            budget = sum(int(subprocess.check_output(["du", "-sb", str(s)]).split()[0]) for s in sessions[2:])
            selector = f"max-size:{budget}"

        # The dry-run preview sizes each session with the same measure the result reports.
        preview = run(home, ["--purge-sessions", selector, "--dry-run", "--json"])
        assert preview.returncode == 0, (selector, preview)
        sizes = {s["timestamp"]: s["size_bytes"] for s in one_object(preview)["sessions"]}

        res = run(home, ["--purge-sessions", selector, "--force", "--json"])
        assert res.returncode == 0, (selector, res)
        data = one_object(res)
        want = [names[i] for i in selected]
        deleted = [names[i] for i, session in enumerate(sessions) if not session.exists()]
        assert deleted == want, (selector, deleted, want, res)
        assert data["selector"] == selector, data
        assert [p["timestamp"] for p in data["purged"]] == want, (selector, data)
        assert all(p["bytes"] > 0 and p["bytes"] == sizes[p["timestamp"]] for p in data["purged"]), (data, sizes)
        assert data["reclaimed_bytes"] == sum(p["bytes"] for p in data["purged"]), data
        assert data["purged_count"] == len(want) and data["failed"] == [] and data["failed_count"] == 0, data
        assert data["held_skipped"] == [names[i] for i in skipped], (selector, data)
        assert data["held_skipped_count"] == len(skipped), data
        assert all(sessions[i].is_dir() for i in skipped), (selector, "held session deleted")
        assert re.findall(r"^Purged (\S+)$", res.stderr, re.M) == want, (selector, res)
        assert "Purged" not in res.stdout and "Skipping held" not in res.stdout, res
        print("PASS: Forced purge JSON result " + selector + " names the deleted sessions and bytes", flush=True)

    # No quarantine directory, and an empty base: a successful empty result.
    for selector in ("older-than:30", "max-size:1G", "keep-latest:1", "all"):
        home = root / ("empty-" + selector.replace(":", "-"))
        if selector == "all":
            (home / ".cache/linux-cleaner/quarantine").mkdir(parents=True)
        else:
            home.mkdir()
        res = run(home, ["--purge-sessions", selector, "--force", "--json"])
        assert res.returncode == 0, (selector, res)
        data = one_object(res)
        assert data == {"selector": selector, "purged": [], "failed": [], "held_skipped": [], "purged_count": 0,
                        "failed_count": 0, "held_skipped_count": 0, "reclaimed_bytes": 0}, (selector, data)

    # A failed session purge still prints its object, lists the failure and exits 1: a
    # payload removal failure moves on to the next session, a recheck failure stops the purge.
    bindir = root / "bin"
    bindir.mkdir()
    for command, test in (("rm", '[ -n "$PURGE_RM_FAIL_DIR" ] && case "$arg" in "$PURGE_RM_FAIL_DIR"/*) exit 1 ;; esac'),
                          ("find", '[ "$2" = "$PURGE_FIND_FAIL_DIR" ] && [ "$arg" = "(" ] && exit 1'),
                          ("du", '[ -n "$PURGE_DU_FAIL_DIR" ] && [ "$arg" = "$PURGE_DU_FAIL_DIR" ] && exit 1')):
        real = subprocess.check_output(["sh", "-c", f"command -v {command}"], text=True).strip()
        stub = bindir / command
        stub.write_text(f'#!/bin/sh\nfor arg in "$@"; do {test}; done\nexec {real} "$@"\n')
        stub.chmod(0o755)
    for mode, extra_key, stopped in (("rm", "PURGE_RM_FAIL_DIR", False), ("find", "PURGE_FIND_FAIL_DIR", True)):
        home = root / ("failed-" + mode)
        quarantine = home / ".cache/linux-cleaner/quarantine"
        sessions = [quarantine / name for name in names[:3]]
        for session in sessions:
            (session / "payload").mkdir(parents=True)
            (session / "payload/file").write_bytes(b"y" * 8192)
            (session / "quarantine.meta").write_text(f"full|payload|{home}/dest|false|0|0\n")
        res = run(home, ["--purge-sessions", "all", "--force", "--json"],
                  {"PATH": f"{bindir}:{base_env['PATH']}", extra_key: str(sessions[1])})
        assert res.returncode == 1, (mode, res)
        data = one_object(res)
        want = [names[0]] if stopped else [names[0], names[2]]
        assert [p["timestamp"] for p in data["purged"]] == want and data["failed"] == [names[1]], (mode, data)
        assert data["purged_count"] == len(want) and data["failed_count"] == 1, (mode, data)
        assert all(p["bytes"] > 0 for p in data["purged"]), (mode, data)
        assert data["reclaimed_bytes"] == sum(p["bytes"] for p in data["purged"]), (mode, data)
        assert [s.name for s in sessions if not s.exists()] == want, (mode, "result disagrees with disk")
        assert sessions[1].is_dir(), (mode, "failed session vanished")

    # An inventory failure before any deletion prints nothing on stdout and deletes nothing.
    home = root / "failed-du"
    sessions = [home / ".cache/linux-cleaner/quarantine" / name for name in names[:3]]
    for session in sessions:
        (session / "payload").mkdir(parents=True)
        (session / "payload/file").write_bytes(b"y" * 8192)
        (session / "quarantine.meta").write_text(f"full|payload|{home}/dest|false|0|0\n")
    res = run(home, ["--purge-sessions", "all", "--force", "--json"],
              {"PATH": f"{bindir}:{base_env['PATH']}", "PURGE_DU_FAIL_DIR": str(sessions[1])})
    assert res.returncode == 1 and res.stdout == "" and "Quarantine inventory is incomplete" in res.stderr, res
    assert all(s.is_dir() for s in sessions), "inventory failure deleted a session"

    # Refusals print nothing on stdout and delete nothing.
    home = root / "refusals"
    session = home / ".cache/linux-cleaner/quarantine" / names[0]
    session.mkdir(parents=True)
    (session / "payload").write_bytes(b"z" * 4096)
    (session / "quarantine.meta").write_text(f"full|payload|{home}/dest|false|0|0\n")
    for args, extra, needle in (
        (["--purge-sessions", "all", "--json"], {"LINUX_CLEANER_FORCE": "1"}, "json is valid only"),
        (["--purge-sessions", "all", "--force"], {"LINUX_CLEANER_JSON": "1"}, "json is valid only"),
        (["--purge-sessions", "all", "--dry-run", "--force", "--json"], {}, "json is valid only"),
        (["--purge-sessions", "all", "--force", "--interactive", "--json"], {}, "json is valid only"),
        (["--restore", "latest", "--force", "--json"], {}, "json is valid only"),
        (["--purge-sessions", "older-than:x", "--force", "--json"], {}, "Invalid day count"),
    ):
        res = run(home, args, extra)
        assert res.returncode == 1 and res.stdout == "" and needle in res.stderr, (args, extra, res)
    (session / ".hold").write_text("held\n")
    res = run(home, ["--purge-sessions", names[0], "--force", "--json"])
    assert res.returncode == 1 and res.stdout == "" and "is held" in res.stderr, res
    assert session.is_dir(), "refused purge deleted a session"
print("PASS: Forced purge JSON result covers every selector, empty, failed, and refused runs", flush=True)
PURGE_JSON_RESULT_PY
  echo -e "${RED}FAIL: Forced Purge Sessions JSON Result failed.${NC}"
  exit 1
fi

echo -e "\n${BOLD}Test Case: Purge Sessions Dry Run JSON Preview${NC}"
if ! python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'PURGE_JSON_PREVIEW_PY'; then
import fcntl, json, os, pathlib, shutil, subprocess, sys, time

cleaner, test_env = sys.argv[1:]
te = pathlib.Path(test_env)
home = te / "purge_json_home"
q_base = home / ".cache/linux-cleaner/quarantine"

env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
env["HOME"] = str(home)

def run_p(args, extra=None):
    return subprocess.run(
        ["bash", cleaner] + args,
        env=env | (extra or {}),
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        timeout=20,
    )

# 1. Missing quarantine base fast paths return valid empty JSON without lock.
for sel in ("older-than:30", "max-size:1G", "keep-latest:5"):
    r_emp = run_p(["--purge-sessions", sel, "--dry-run", "--json"])
    assert r_emp.returncode == 0 and r_emp.stderr == "", (sel, r_emp)
    de = json.loads(r_emp.stdout)
    assert de == {
        "selector": sel,
        "sessions": [],
        "held_skipped": [],
        "purge_count": 0,
        "held_skipped_count": 0,
        "total_reclaimable_bytes": 0,
        "total_reclaimable_human": "0 B",
        "corrupted_count": 0,
    }, de

# Build populated sessions with aged/aged-restored/unrecorded entries and one held session.
q_base.mkdir(parents=True, exist_ok=True)
s1 = q_base / "2026-01-01_00-00-00"
s2 = q_base / "2026-01-02_00-00-00"
s3 = q_base / "2026-01-03_00-00-00"
for s in (s1, s2, s3):
    s.mkdir(parents=True, exist_ok=True)
(s1 / ".hold").write_text("hold\n", encoding="utf-8")
(s1 / "a").write_bytes(b"a" * 100)
(s2 / "b").write_bytes(b"b" * 200)
(s2 / "unrec_item").write_bytes(b"u" * 25)
(s2 / "quarantine.meta").write_text(
    "full|b|/tmp/p_b|false|1000|1000\naged-restored|ag|/tmp/p_ag|false|1000|1000\n",
    encoding="utf-8",
)
(s3 / "c").write_bytes(b"c" * 300)
(s3 / "quarantine.meta").write_text("full|c|/tmp/p_c|true|0|0\n", encoding="utf-8")
os.utime(s1, (time.time() - 40 * 86400,) * 2)
os.utime(s2, (time.time() - 40 * 86400,) * 2)

# Verify exact totals, targets schema (including aged-restored -> aged), unrecorded count,
# LINUX_CLEANER_JSON=1, and inherited LINUX_CLEANER_FORCE=1 without lock creation.
for args, extra in (
    (["--purge-sessions", "all", "--dry-run", "--json"], {}),
    (["--purge-sessions", "all", "--dry-run"], {"LINUX_CLEANER_JSON": "1"}),
    (["--purge-sessions", "all", "--dry-run", "--json"], {"LINUX_CLEANER_FORCE": "1"}),
):
    r_all = run_p(args, extra)
    assert r_all.returncode == 0 and r_all.stderr == "", (args, extra, r_all)
    da = json.loads(r_all.stdout)
    assert da["selector"] == "all", da
    assert da["purge_count"] == 2 and da["held_skipped"] == ["2026-01-01_00-00-00"] and da["held_skipped_count"] == 1, da
    assert [x["timestamp"] for x in da["sessions"]] == ["2026-01-02_00-00-00", "2026-01-03_00-00-00"], da
    exp_s2 = int(subprocess.check_output(["du", "-sb", str(s2)], text=True).split()[0])
    exp_s3 = int(subprocess.check_output(["du", "-sb", str(s3)], text=True).split()[0])
    exp_date_s2 = subprocess.check_output(["stat", "-c", "%y", str(s2)], text=True).split(".", 1)[0]
    exp_date_s3 = subprocess.check_output(["stat", "-c", "%y", str(s3)], text=True).split(".", 1)[0]
    r_list = run_p(["--list-sessions", "--json"])
    assert r_list.returncode == 0 and r_list.stderr == "", r_list
    list_by_ts = {x["timestamp"]: x for x in json.loads(r_list.stdout)["sessions"]}
    assert da["sessions"][0]["size_bytes"] == exp_s2 and da["sessions"][0]["unrecorded_entry_count"] == 1, da["sessions"][0]
    assert da["sessions"][0]["date"] == exp_date_s2 and da["sessions"][0]["date"] == list_by_ts["2026-01-02_00-00-00"]["date"] and da["sessions"][0]["date"], da["sessions"][0]
    assert da["sessions"][0]["problem_record_count"] == 0 and da["sessions"][0]["healthy"] is True, da["sessions"][0]
    assert da["sessions"][0]["targets"] == [
        {"type": "full", "path": "/tmp/p_b"},
        {"type": "aged", "path": "/tmp/p_ag"},
    ], da["sessions"][0]
    assert da["sessions"][1]["size_bytes"] == exp_s3 and da["sessions"][1]["unrecorded_entry_count"] == 0, da["sessions"][1]
    assert da["sessions"][1]["date"] == exp_date_s3 and da["sessions"][1]["date"] == list_by_ts["2026-01-03_00-00-00"]["date"] and da["sessions"][1]["date"], da["sessions"][1]
    assert da["sessions"][1]["problem_record_count"] == 0 and da["sessions"][1]["healthy"] is True, da["sessions"][1]
    assert da["corrupted_count"] == 0, da
    assert da["total_reclaimable_bytes"] == exp_s2 + exp_s3 and da["total_reclaimable_human"], da
    assert not (home / ".cache/linux-cleaner/cleaner.lock").exists()

# Named held session fails closed with empty stdout; all-held bulk selector returns purge_count 0.
r_held_named = run_p(["--purge-sessions", "2026-01-01_00-00-00", "--dry-run", "--json"])
assert r_held_named.returncode == 1 and r_held_named.stdout == "" and "is held" in r_held_named.stderr, r_held_named
(s2 / ".hold").write_text("h\n", encoding="utf-8")
(s3 / ".hold").write_text("h\n", encoding="utf-8")
r_held_latest = run_p(["--purge-sessions", "latest", "--dry-run", "--json"])
assert r_held_latest.returncode == 1 and r_held_latest.stdout == "" and "is held" in r_held_latest.stderr, r_held_latest
r_all_held = run_p(["--purge-sessions", "all", "--dry-run", "--json"])
assert r_all_held.returncode == 0 and r_all_held.stderr == "", r_all_held
dah = json.loads(r_all_held.stdout)
assert dah["purge_count"] == 0 and dah["held_skipped_count"] == 3 and dah["corrupted_count"] == 0 and dah["total_reclaimable_bytes"] == 0 and dah["total_reclaimable_human"] == "0 B", dah
(s2 / ".hold").unlink()
(s3 / ".hold").unlink()

# Session integrity reporting: healthy vs corrupted sessions, held corrupted skipped,
# and active cleaner.lock priming for a record-less in-flight session.
int_home = te / "purge_json_integrity_home"
int_q = int_home / ".cache/linux-cleaner/quarantine"
int_q.mkdir(parents=True, exist_ok=True)
int_ok = int_q / "2026-02-01_00-00-00"
int_bad = int_q / "2026-02-02_00-00-00"
int_held_bad = int_q / "2026-02-03_00-00-00"
int_inflight = int_q / "2026-02-04_00-00-00"
for d in (int_ok, int_bad, int_held_bad, int_inflight):
    d.mkdir(parents=True, exist_ok=True)
(int_ok / "ok_item").write_bytes(b"ok")
(int_ok / "quarantine.meta").write_text(f"full|ok_item|{int_home}/orig_ok|false|1000|1000\n", encoding="utf-8")
(int_bad / "quarantine.meta").write_text(
    f"full|missing_payload|{int_home}/orig_missing|false|1000|1000\n"
    f"full|bad_sudo|{int_home}/orig_bad|maybe|1000|1000\n",
    encoding="utf-8",
)
(int_held_bad / ".hold").write_text("hold\n", encoding="utf-8")
(int_held_bad / "orphan_held").write_bytes(b"h")
(int_inflight / "in_flight_item").write_bytes(b"writing")

def run_int(args):
    return subprocess.run(
        ["bash", cleaner] + args,
        env=env | {"HOME": str(int_home)},
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        timeout=20,
    )

# Without cleaner.lock held, both int_bad (2 problems) and int_inflight (1 problem) are corrupted;
# int_held_bad is skipped by hold and does not add to corrupted_count.
r_int = run_int(["--purge-sessions", "all", "--dry-run", "--json"])
assert r_int.returncode == 0 and r_int.stderr == "", r_int
di = json.loads(r_int.stdout)
assert di["purge_count"] == 3 and di["held_skipped"] == ["2026-02-03_00-00-00"] and di["held_skipped_count"] == 1, di
assert di["corrupted_count"] == 2, di
by_ts = {s["timestamp"]: s for s in di["sessions"]}
assert by_ts["2026-02-01_00-00-00"]["problem_record_count"] == 0 and by_ts["2026-02-01_00-00-00"]["healthy"] is True, by_ts
assert by_ts["2026-02-02_00-00-00"]["problem_record_count"] == 2 and by_ts["2026-02-02_00-00-00"]["healthy"] is False, by_ts
assert by_ts["2026-02-04_00-00-00"]["problem_record_count"] == 1 and by_ts["2026-02-04_00-00-00"]["healthy"] is False, by_ts

# Named selectors report integrity for that single session.
r_one_ok = run_int(["--purge-sessions", "2026-02-01_00-00-00", "--dry-run", "--json"])
assert r_one_ok.returncode == 0 and r_one_ok.stderr == "", r_one_ok
d_ok = json.loads(r_one_ok.stdout)
assert d_ok["corrupted_count"] == 0 and d_ok["sessions"][0]["problem_record_count"] == 0 and d_ok["sessions"][0]["healthy"] is True, d_ok

r_one_bad = run_int(["--purge-sessions", "2026-02-02_00-00-00", "--dry-run", "--json"])
assert r_one_bad.returncode == 0 and r_one_bad.stderr == "", r_one_bad
d_bad = json.loads(r_one_bad.stdout)
assert d_bad["corrupted_count"] == 1 and d_bad["sessions"][0]["problem_record_count"] == 2 and d_bad["sessions"][0]["healthy"] is False, d_bad

# Human --purge-sessions --dry-run and interactive confirmation headers match --list-sessions (date= and corrupted tag).
def hdr_for(session_dir, corrupted):
    sz = subprocess.check_output(["du", "-sh", str(session_dir)], text=True).split()[0]
    md = subprocess.check_output(["stat", "-c", "%y", str(session_dir)], text=True).split(".")[0]
    return f"  {session_dir.name}  size={sz}  date={md}" + ("  corrupted" if corrupted else "")

r_int_txt = run_int(["--purge-sessions", "all", "--dry-run"])
assert r_int_txt.returncode == 0 and r_int_txt.stderr == "", r_int_txt
txt_headers = [ln for ln in r_int_txt.stdout.splitlines() if ln.startswith("  2026-02-")]
assert txt_headers == [
    hdr_for(int_ok, False),
    hdr_for(int_bad, True),
    hdr_for(int_inflight, True),
], (txt_headers, r_int_txt.stdout)

r_int_confirm = subprocess.run(
    ["bash", cleaner, "--purge-sessions", "2026-02-02_00-00-00"],
    env=env | {"HOME": str(int_home), "NO_COLOR": "1"},
    input="n\n",
    capture_output=True,
    text=True,
    timeout=20,
)
assert r_int_confirm.returncode == 0 and r_int_confirm.stderr == "", r_int_confirm
assert "=== Purge Quarantine Sessions ===" in r_int_confirm.stdout, r_int_confirm.stdout
assert hdr_for(int_bad, True) in r_int_confirm.stdout.splitlines(), r_int_confirm.stdout
assert int_bad.exists(), "declined purge deleted session"

# While another process holds cleaner.lock, the record-less in-flight session is not flagged corrupted.
int_lock = int_home / ".cache/linux-cleaner/cleaner.lock"
int_lock.write_text("", encoding="utf-8")
with int_lock.open("r+") as lk:
    fcntl.flock(lk, fcntl.LOCK_EX | fcntl.LOCK_NB)
    r_locked = run_int(["--purge-sessions", "all", "--dry-run", "--json"])
    assert r_locked.returncode == 0 and r_locked.stderr == "", r_locked
    dl = json.loads(r_locked.stdout)
    assert dl["corrupted_count"] == 1, dl
    dl_by_ts = {s["timestamp"]: s for s in dl["sessions"]}
    assert dl_by_ts["2026-02-01_00-00-00"]["problem_record_count"] == 0 and dl_by_ts["2026-02-01_00-00-00"]["healthy"] is True, dl_by_ts
    assert dl_by_ts["2026-02-02_00-00-00"]["problem_record_count"] == 2 and dl_by_ts["2026-02-02_00-00-00"]["healthy"] is False, dl_by_ts
    assert dl_by_ts["2026-02-04_00-00-00"]["problem_record_count"] == 0 and dl_by_ts["2026-02-04_00-00-00"]["healthy"] is True, dl_by_ts
    r_locked_txt = run_int(["--purge-sessions", "all", "--dry-run"])
    assert r_locked_txt.returncode == 0 and r_locked_txt.stderr == "", r_locked_txt
    locked_headers = [ln for ln in r_locked_txt.stdout.splitlines() if ln.startswith("  2026-02-")]
    assert locked_headers == [
        hdr_for(int_ok, False),
        hdr_for(int_bad, True),
        hdr_for(int_inflight, False),
    ], (locked_headers, r_locked_txt.stdout)

# Unreadable metadata fails closed BEFORE stdout JSON emission with a single clean Error line; mutating JSON combinations reject.
if os.geteuid() != 0:
    meta2 = s2 / "quarantine.meta"
    meta2.chmod(0)
    try:
        for unr_args, expect_empty_stdout in (
            (["--purge-sessions", "2026-01-02_00-00-00", "--dry-run", "--json"], True),
            (["--purge-sessions", "2026-01-02_00-00-00", "--dry-run"], False),
            (["--list-sessions", "--json"], True),
            (["--list-sessions"], False),
        ):
            r_unr = run_p(unr_args)
            assert r_unr.returncode == 1, (unr_args, r_unr)
            if expect_empty_stdout:
                assert r_unr.stdout == "", (unr_args, r_unr)
            err_lines = r_unr.stderr.splitlines()
            assert len(err_lines) == 1 and "Error: Failed to read quarantine metadata" in err_lines[0], (unr_args, r_unr)
            assert "Permission denied" not in r_unr.stderr, (unr_args, r_unr)
    finally:
        meta2.chmod(0o644)

# Symlinked quarantine base fails closed before stdout.
q_sym_home = te / "purge_json_sym_home"
q_real = te / "purge_json_sym_real"
q_real.mkdir(parents=True, exist_ok=True)
(q_sym_home / ".cache/linux-cleaner").mkdir(parents=True, exist_ok=True)
(q_sym_home / ".cache/linux-cleaner/quarantine").symlink_to(q_real)
r_sym = subprocess.run(
    ["bash", cleaner, "--purge-sessions", "all", "--dry-run", "--json"],
    env=env | {"HOME": str(q_sym_home)}, capture_output=True, text=True, timeout=20,
)
assert r_sym.returncode == 1 and r_sym.stdout == "" and "Refusing symlinked" in r_sym.stderr, r_sym

for bad_args, extra in (
    (["--purge-sessions", "all", "--dry-run", "--force", "--json"], {}),
    (["--purge-sessions", "all", "--dry-run", "--clean", "--json"], {}),
    (["--purge-sessions", "all", "--json"], {}),
    (["--purge-sessions", "all"], {"LINUX_CLEANER_JSON": "1"}),
):
    rb = run_p(bad_args, extra)
    assert rb.returncode == 1 and rb.stdout == "" and "json is valid only" in rb.stderr, (bad_args, extra, rb)

assert len(list(q_base.iterdir())) == 3, "purge JSON preview deleted sessions"
print("PASS: Purge Sessions Dry Run JSON Preview covers all selectors, fast paths, errors, and rejections", flush=True)
PURGE_JSON_PREVIEW_PY
  echo -e "${RED}FAIL: Purge Sessions Dry Run JSON Preview failed.${NC}"
  exit 1
fi
setup_mock_env

echo -e "\n${BOLD}Test Case: Check Config Valid${NC}"
if run_test_case "Check Config Valid" 0 "check_config_ok.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --check-config; then
  if grep -qE '^OK: [0-9]+ targets in ' "$TEST_ENV_DIR/check_config_ok.log" \
     && ! grep -q 'Analyzing targets' "$TEST_ENV_DIR/check_config_ok.log" \
     && ! grep -q 'Total potential space savings' "$TEST_ENV_DIR/check_config_ok.log"; then
    echo -e "${GREEN}PASS: --check-config validates without disk analysis.${NC}"
  else
    echo -e "${RED}FAIL: --check-config did not print OK or ran analysis.${NC}"
    cat "$TEST_ENV_DIR/check_config_ok.log"
    exit 1
  fi
else
  exit 1
fi

echo -e "\n${BOLD}Test Case: Check Config Invalid${NC}"
cat > "$TEST_ENV_DIR/bad_check.conf" << 'EOF'
safe|Broken|path only|
EOF
if run_test_case "Check Config Invalid" 1 "check_config_bad.log" \
     --config "$TEST_ENV_DIR/bad_check.conf" --check-config; then
  if grep -q "expected 5-8 fields" "$TEST_ENV_DIR/check_config_bad.log"; then
    echo -e "${GREEN}PASS: --check-config rejects a malformed config line.${NC}"
  else
    echo -e "${RED}FAIL: --check-config did not report the field-count error.${NC}"
    cat "$TEST_ENV_DIR/check_config_bad.log"
    exit 1
  fi
else
  exit 1
fi

echo -e "\n${BOLD}Test Case: Check Config With List Targets Rejected${NC}"
if run_test_case "Check Config With List Targets Rejected" 1 "check_config_nolist.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --check-config --list-targets; then
  if grep -q "check-config cannot be combined" "$TEST_ENV_DIR/check_config_nolist.log"; then
    echo -e "${GREEN}PASS: --check-config with --list-targets is rejected.${NC}"
  else
    echo -e "${RED}FAIL: --check-config with --list-targets was not rejected.${NC}"
    cat "$TEST_ENV_DIR/check_config_nolist.log"
    exit 1
  fi
else
  exit 1
fi

setup_mock_env
rm -rf "$TEST_ENV_DIR/xdg_cfg"
if XDG_CONFIG_HOME="$TEST_ENV_DIR/xdg_cfg" run_test_case "Init Config Creates User Config" 0 "init_config_create.log" \
     --init-config -c "$TEST_ENV_DIR/test_cleaner.conf"; then
  if [[ -f "$TEST_ENV_DIR/xdg_cfg/linux-cleaner/cleaner.conf" ]] \
     && cmp -s "$TEST_ENV_DIR/test_cleaner.conf" "$TEST_ENV_DIR/xdg_cfg/linux-cleaner/cleaner.conf" \
     && [[ "$(stat -c %a "$TEST_ENV_DIR/xdg_cfg/linux-cleaner/cleaner.conf")" == "644" ]] \
     && grep -qF "Created " "$TEST_ENV_DIR/init_config_create.log"; then
    echo -e "${GREEN}PASS: --init-config created user config with mode 644 and matching content.${NC}"
  else
    echo -e "${RED}FAIL: --init-config did not create expected user config file or output.${NC}"
    cat "$TEST_ENV_DIR/init_config_create.log"
    exit 1
  fi
else
  exit 1
fi

if XDG_CONFIG_HOME="$TEST_ENV_DIR/xdg_cfg" run_test_case "Init Config Refuses Overwrite" 1 "init_config_overwrite.log" \
     --init-config -c "$TEST_ENV_DIR/test_cleaner.conf"; then
  if cmp -s "$TEST_ENV_DIR/test_cleaner.conf" "$TEST_ENV_DIR/xdg_cfg/linux-cleaner/cleaner.conf"; then
    echo -e "${GREEN}PASS: --init-config refuses to overwrite an existing user config.${NC}"
  else
    echo -e "${RED}FAIL: --init-config modified existing user config on second run.${NC}"
    cat "$TEST_ENV_DIR/init_config_overwrite.log"
    exit 1
  fi
else
  exit 1
fi

# Inject competing destinations only at the final publication command boundary.
python3 - "$CLEANER_SH" <<'INIT_PUBLICATION_PY'
import hashlib, os, pathlib, shutil, stat, subprocess, sys, tempfile
cleaner = sys.argv[1]
with tempfile.TemporaryDirectory(prefix="cleaner-init-publication-", dir="/tmp") as directory:
    root = pathlib.Path(directory)
    source = root / "source.conf"
    source.write_text("safe|Initializer Source|$HOME/cache|source fixture|0||\n")
    real_mv = shutil.which("mv")
    bindir = root / "bin"
    bindir.mkdir()
    wrapper = bindir / "mv"
    wrapper.write_text('''#!/usr/bin/env bash
set -euo pipefail
args=("$@")
[[ "${args[-1]}" == "$INIT_DEST" && "${args[-2]}" == "$INIT_DEST".tmp.* ]] || exit 97
[[ -f "${args[-2]}" && ! -e "$INIT_DEST" && ! -L "$INIT_DEST" ]] || exit 98
printf 'publication reached\\n' > "$INIT_TRACE"
case "$INIT_KIND" in
  regular) printf 'keep competitor\\n' > "$INIT_DEST" ;;
  directory) mkdir -- "$INIT_DEST"; printf 'keep competitor\\n' > "$INIT_DEST/keep" ;;
  symlink) ln -s -- "$INIT_REFERENT" "$INIT_DEST" ;;
  dangling) ln -s -- "$INIT_REFERENT.missing" "$INIT_DEST" ;;
  failure) exit 23 ;;
  success) ;;
  *) exit 99 ;;
esac
exec "$INIT_REAL_MV" "$@"
''')
    wrapper.chmod(0o755)
    base_env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
    for kind in ("regular", "directory", "symlink", "dangling", "failure", "success"):
        print("Test Case: Init Config Publication " + kind, flush=True)
        case = root / kind
        home = case / "home"
        config_dir = home / ".config/linux-cleaner"
        config_dir.mkdir(parents=True)
        dest = config_dir / "cleaner.conf"
        referent = home / "referent"
        referent.write_text("keep referent\n")
        for name in ("cache/payload", "state/linux-cleaner/last-report.txt", ".cache/linux-cleaner/ops.log",
                     ".cache/linux-cleaner/quarantine/2099-01-01_00-00-00/quarantine.meta"):
            path = home / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text("keep sentinel\n")
        def snapshot():
            return {str(p.relative_to(home)): (stat.S_IMODE(p.lstat().st_mode),
                    os.readlink(p) if p.is_symlink() else hashlib.sha256(p.read_bytes()).hexdigest() if p.is_file() else None)
                    for p in home.rglob("*") if p != dest and dest not in p.parents}
        before = snapshot()
        trace = case / "publication.log"
        env = base_env | dict(HOME=str(home), XDG_CONFIG_HOME=str(home / ".config"), NO_COLOR="1",
                              PATH=str(bindir) + ":" + base_env["PATH"], INIT_DEST=str(dest), INIT_KIND=kind,
                              INIT_REFERENT=str(referent), INIT_TRACE=str(trace), INIT_REAL_MV=real_mv)
        result = subprocess.run([cleaner, "--init-config", "--config", str(source)], env=env,
                                capture_output=True, text=True, timeout=20)
        assert trace.is_file(), (kind, result)
        assert not list(config_dir.glob("cleaner.conf.tmp.*")), (kind, "temporary leak")
        if kind == "success":
            assert result.returncode == 0 and "Created " in result.stdout, result
            assert dest.read_bytes() == source.read_bytes() and stat.S_IMODE(dest.stat().st_mode) == 0o644
        else:
            assert result.returncode == 1 and "Created " not in result.stdout, (kind, result)
            assert ("Failed to move" if kind == "failure" else "refusing to overwrite") in result.stderr, result
            if kind == "regular":
                assert dest.is_file() and not dest.is_symlink() and dest.read_text() == "keep competitor\n"
            elif kind == "directory":
                assert dest.is_dir() and not dest.is_symlink() and (dest / "keep").read_text() == "keep competitor\n"
            elif kind in ("symlink", "dangling"):
                assert dest.is_symlink() and os.readlink(dest) == str(referent) + (".missing" if kind == "dangling" else "")
                assert not pathlib.Path(str(referent) + ".missing").exists()
            else:
                assert not dest.exists() and not dest.is_symlink()
        assert snapshot() == before, (kind, "unrelated state changed")
        assert source.read_text() == "safe|Initializer Source|$HOME/cache|source fixture|0||\n"
        print("PASS: Init Config Publication " + kind, flush=True)

    for label, name, args in (
        ("copy", "cleaner.conf", ["--init-config", "-c", str(source)]),
        ("overlay", "cleaner.conf", ["--init-config", "--overlay", "-c", str(source)]),
        ("timer", "env", ["--init-env", "--trash"]),
    ):
        print("Test Case: Init Scratch Collisions " + label, flush=True)
        home = root / label
        dest = home / ".config/linux-cleaner" / name
        dest.parent.mkdir(parents=True)
        referent = home / "referent"
        referent.write_bytes(b"keep referent\n")
        referent.chmod(0o600)
        # Occupy the old PID-based names before exec. The new files must also
        # remain writable under a restrictive caller umask and Bash noclobber.
        with subprocess.Popen(["bash", "-c", 'read -r || exit 1; exec "$@"', "bash", cleaner, *args],
                              env=base_env | {"HOME": str(home), "SHELLOPTS": "noclobber"},
                              umask=0o277, stdin=subprocess.PIPE, text=True) as proc:
            old_tmp = dest.with_name(f"{name}.tmp.{proc.pid}")
            old_set = dest.with_name(f"{name}.tmp-set.{proc.pid}")
            old_tmp.symlink_to(referent)
            old_set.write_bytes(b"keep scratch\n")
            proc.communicate("\n", timeout=20)
            assert proc.returncode == 0, label
        assert dest.is_file() and not dest.is_symlink(), dest
        assert set(dest.parent.iterdir()) == {dest, old_tmp, old_set}, list(dest.parent.iterdir())
        assert old_tmp.readlink() == referent and referent.read_bytes() == b"keep referent\n"
        assert stat.S_IMODE(referent.stat().st_mode) == 0o600
        assert not old_set.is_symlink() and old_set.read_bytes() == b"keep scratch\n"
        print("PASS: Init Scratch Collisions " + label, flush=True)
INIT_PUBLICATION_PY

echo -e "\n${BOLD}Test Case: Init Config Used By Next Run${NC}"
init_next_ec=0
env -u LINUX_CLEANER_CONFIG XDG_CONFIG_HOME="$TEST_ENV_DIR/xdg_cfg" PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --check-config < /dev/null > "$TEST_ENV_DIR/init_config_next.log" 2>&1 || init_next_ec=$?
if [[ $init_next_ec -eq 0 ]] \
   && grep -qE "^OK: [0-9]+ targets in $TEST_ENV_DIR/xdg_cfg/linux-cleaner/cleaner\\.conf$" "$TEST_ENV_DIR/init_config_next.log"; then
  echo -e "${GREEN}PASS: --check-config discovers the user config created by --init-config.${NC}"
else
  echo -e "${RED}FAIL: --check-config did not use the created user config (ec=$init_next_ec).${NC}"
  cat "$TEST_ENV_DIR/init_config_next.log"
  exit 1
fi

rm -rf "$TEST_ENV_DIR/xdg_cfg" "$TEST_ENV_DIR/xdg_sym_target"
mkdir -p "$TEST_ENV_DIR/xdg_cfg" "$TEST_ENV_DIR/xdg_sym_target"
ln -s "$TEST_ENV_DIR/xdg_sym_target" "$TEST_ENV_DIR/xdg_cfg/linux-cleaner"
if XDG_CONFIG_HOME="$TEST_ENV_DIR/xdg_cfg" run_test_case "Init Config Refuses Symlinked Directory" 1 "init_config_symlink.log" \
     --init-config -c "$TEST_ENV_DIR/test_cleaner.conf"; then
  if [[ -z "$(find "$TEST_ENV_DIR/xdg_sym_target" -mindepth 1 -print -quit)" ]]; then
    echo -e "${GREEN}PASS: --init-config refuses a symlinked linux-cleaner directory and writes nothing into the target.${NC}"
  else
    echo -e "${RED}FAIL: --init-config wrote into the symlink target directory.${NC}"
    cat "$TEST_ENV_DIR/init_config_symlink.log"
    exit 1
  fi
else
  exit 1
fi

if XDG_CONFIG_HOME="$TEST_ENV_DIR/xdg_cfg" run_test_case "Init Config With List Targets Rejected" 1 "init_config_nolist.log" \
     --init-config --list-targets; then
  if grep -q "cannot be combined" "$TEST_ENV_DIR/init_config_nolist.log"; then
    echo -e "${GREEN}PASS: --init-config with --list-targets is rejected.${NC}"
  else
    echo -e "${RED}FAIL: --init-config with --list-targets did not print mutual exclusion error.${NC}"
    cat "$TEST_ENV_DIR/init_config_nolist.log"
    exit 1
  fi
else
  exit 1
fi
rm -rf "$TEST_ENV_DIR/xdg_cfg" "$TEST_ENV_DIR/xdg_sym_target"

echo -e "\n${BOLD}Test Case: Init Config Overlay Scaffolding And Guards${NC}"
setup_mock_env
ov_xdg="$TEST_ENV_DIR/init_ov_xdg"
ov_abs_src=$(realpath -e -- "$TEST_ENV_DIR/test_cleaner.conf")
rm -rf "$ov_xdg" "$TEST_ENV_DIR/ov_bad_dir" "$TEST_ENV_DIR/ov_sym_target"
# Relative -c path must canonicalize to an absolute include|PATH and validate cleanly.
if (cd "$TEST_ENV_DIR" && XDG_CONFIG_HOME="$ov_xdg" PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
      "$CLEANER_SH" --init-config --overlay -c ./test_cleaner.conf < /dev/null > "$TEST_ENV_DIR/init_ov_rel.log" 2>&1) \
   && [[ -f "$ov_xdg/linux-cleaner/cleaner.conf" && ! -L "$ov_xdg/linux-cleaner/cleaner.conf" ]] \
   && [[ "$(stat -c %a "$ov_xdg/linux-cleaner/cleaner.conf")" == "644" ]] \
   && grep -qxF "include|${ov_abs_src}" "$ov_xdg/linux-cleaner/cleaner.conf" \
   && grep -qF "Created $ov_xdg/linux-cleaner/cleaner.conf layering over ${ov_abs_src}" "$TEST_ENV_DIR/init_ov_rel.log" \
   && python3 - "$CLEANER_SH" "$ov_xdg" "$MOCK_HOME" "$ov_abs_src" "$TEST_ENV_DIR/bin:$PATH" <<'OV_VERIFY_PY'
import json, os, pathlib, subprocess, sys
cleaner, xdg_cfg, home, abs_src, path_env = sys.argv[1:]
env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
env.update(HOME=home, XDG_CONFIG_HOME=xdg_cfg, PATH=path_env, NO_COLOR="1")
cc = subprocess.run([cleaner, "--check-config", "--json"], env=env, capture_output=True, text=True, timeout=20)
assert cc.returncode == 0 and cc.stderr == "", (cc.returncode, cc.stdout, cc.stderr)
payload = json.loads(cc.stdout)
overlay_path = str(pathlib.Path(xdg_cfg) / "linux-cleaner/cleaner.conf")
assert payload["valid"] is True and payload["status"] == "ok", payload
assert payload["config_file"] == overlay_path and payload["source"] == "XDG", payload
assert payload["include_files"] == [overlay_path, abs_src], payload
assert payload["targets_count"] >= 1, payload
# Verify overwrite refusal leaves overlay untouched.
before = pathlib.Path(overlay_path).read_bytes()
ow = subprocess.run([cleaner, "--init-config", "--overlay", "-c", abs_src], env=env, capture_output=True, text=True, timeout=20)
assert ow.returncode == 1 and "refusing to overwrite" in ow.stderr, ow
assert pathlib.Path(overlay_path).read_bytes() == before
assert not list(pathlib.Path(overlay_path).parent.glob("*.tmp.*"))
# Append a protect| rule to the generated overlay and verify dry-run protects it.
pinned = pathlib.Path(home) / ".npm/_cacache"
pinned.mkdir(parents=True, exist_ok=True)
(pinned / "keep.bin").write_bytes(b"1234")
with open(overlay_path, "a", encoding="utf-8") as fh:
    fh.write(f"protect|{pinned}\n")
dr = subprocess.run([cleaner, "--dry-run", "--json"], env=env, capture_output=True, text=True, timeout=20)
assert dr.returncode == 0, dr
dr_json = json.loads(dr.stdout)
npm_rows = [t for t in dr_json["targets"] if t["name"] == "NPM Cache"]
assert npm_rows and all(t["status"] == "protected" for t in npm_rows), npm_rows
assert (pinned / "keep.bin").exists()
OV_VERIFY_PY
then
  echo -e "${GREEN}PASS: --init-config --overlay creates a valid 0644 include| overlay and enforces overwrite refusal.${NC}"
else
  echo -e "${RED}FAIL: --init-config --overlay verification failed.${NC}"
  cat "$TEST_ENV_DIR/init_ov_rel.log" 2>/dev/null || true
  exit 1
fi
# Standalone checkout discovery + unsafe path + --overlay without --init-config + symlink refusals.
rm -rf "$ov_xdg"
mkdir -p "$TEST_ENV_DIR/ov_bad_dir" "$TEST_ENV_DIR/ov_sym_target" "$TEST_ENV_DIR/ov_checkout"
printf 'safe|Bad Path|%s/cache|bad|0||\n' "\$HOME" > "$TEST_ENV_DIR/ov_bad_dir/bad|pipe.conf"
printf 'safe|Bad Glob|%s/cache|bad|0||\n' "\$HOME" > "$TEST_ENV_DIR/ov_bad_dir/bad[glob].conf"
sed 's|"/etc/linux-cleaner/cleaner.conf"|"'"$TEST_ENV_DIR"'/ov_checkout/etc/cleaner.conf"|' "$CLEANER_SH" > "$TEST_ENV_DIR/ov_checkout/cleaner.sh"
chmod +x "$TEST_ENV_DIR/ov_checkout/cleaner.sh"
cp "$SCRIPT_DIR/cleaner.conf" "$TEST_ENV_DIR/ov_checkout/cleaner.conf"
ov_err_ok=true
if XDG_CONFIG_HOME="$ov_xdg" "$TEST_ENV_DIR/ov_checkout/cleaner.sh" --init-config --overlay < /dev/null > "$TEST_ENV_DIR/init_ov_default.log" 2>&1; then
  ov_default_src=$(realpath -e -- "$TEST_ENV_DIR/ov_checkout/cleaner.conf")
  [[ -f "$ov_xdg/linux-cleaner/cleaner.conf" ]] \
    && grep -qxF "include|${ov_default_src}" "$ov_xdg/linux-cleaner/cleaner.conf" \
    && XDG_CONFIG_HOME="$ov_xdg" run_test_case "Init Config Overlay Default Check Config" 0 "init_ov_default_cc.log" --check-config \
    || ov_err_ok=false
else
  ov_err_ok=false
fi
rm -rf "$ov_xdg" "$TEST_ENV_DIR/ov_checkout"
for bad_src in "$TEST_ENV_DIR/ov_bad_dir/bad|pipe.conf" "$TEST_ENV_DIR/ov_bad_dir/bad[glob].conf"; do
  if XDG_CONFIG_HOME="$ov_xdg" run_test_case "Init Config Overlay Rejects Unsafe Source $(basename "$bad_src")" 1 "init_ov_badsrc.log" \
       --init-config --overlay -c "$bad_src"; then
    grep -qF "cannot be represented safely in an include directive" "$TEST_ENV_DIR/init_ov_badsrc.log" || ov_err_ok=false
    [[ ! -e "$ov_xdg/linux-cleaner" ]] || ov_err_ok=false
  else
    ov_err_ok=false
  fi
done
for solo_args in "--overlay" "--overlay --doctor" "--overlay --clean" "--overlay --check-config"; do
  read -r -a solo_arr <<< "$solo_args"
  if XDG_CONFIG_HOME="$ov_xdg" run_test_case "Overlay Without Init Config ($solo_args)" 1 "init_ov_solo.log" "${solo_arr[@]}"; then
    grep -qF "Error: --overlay requires --init-config." "$TEST_ENV_DIR/init_ov_solo.log" || ov_err_ok=false
  else
    ov_err_ok=false
  fi
done
if XDG_CONFIG_HOME="$ov_xdg" run_test_case "Init Config Overlay JSON Rejected" 1 "init_ov_json.log" \
     --init-config --overlay --json -c "$TEST_ENV_DIR/test_cleaner.conf"; then
  [[ ! -e "$ov_xdg/linux-cleaner/cleaner.conf" ]] || ov_err_ok=false
else
  ov_err_ok=false
fi
# Readable symlinked -c resolves to its canonical target in include|.
ln -s "$TEST_ENV_DIR/test_cleaner.conf" "$TEST_ENV_DIR/ov_bad_dir/readable_link.conf"
if XDG_CONFIG_HOME="$ov_xdg" run_test_case "Init Config Overlay Symlinked Readable Source" 0 "init_ov_readlink.log" \
     --init-config --overlay -c "$TEST_ENV_DIR/ov_bad_dir/readable_link.conf"; then
  ov_link_target=$(realpath -e -- "$TEST_ENV_DIR/test_cleaner.conf")
  grep -qxF "include|${ov_link_target}" "$ov_xdg/linux-cleaner/cleaner.conf" \
    && XDG_CONFIG_HOME="$ov_xdg" run_test_case "Init Config Overlay Symlinked Check Config" 0 "init_ov_readlink_cc.log" --check-config \
    || ov_err_ok=false
else
  ov_err_ok=false
fi
rm -rf "$ov_xdg"
# Unreadable source configs must fail closed before creating XDG directories or writing cleaner.conf.
if [[ "$EUID" -ne 0 ]]; then
  ov_unreadable_src="$TEST_ENV_DIR/ov_bad_dir/unreadable.conf"
  cp "$TEST_ENV_DIR/test_cleaner.conf" "$ov_unreadable_src"
  chmod 000 "$ov_unreadable_src"
  for ov_mode_flag in "--init-config" "--init-config --overlay"; do
    read -r -a ov_mode_args <<< "$ov_mode_flag"
    if XDG_CONFIG_HOME="$ov_xdg" run_test_case "Init Config Rejects Unreadable Source ($ov_mode_flag)" 1 "init_unreadable.log" \
         "${ov_mode_args[@]}" -c "$ov_unreadable_src"; then
      grep -qF "is not readable" "$TEST_ENV_DIR/init_unreadable.log" || ov_err_ok=false
      [[ ! -e "$ov_xdg/linux-cleaner" ]] || ov_err_ok=false
    else
      ov_err_ok=false
    fi
  done
  chmod 644 "$ov_unreadable_src"
fi
mkdir -p "$ov_xdg"
ln -s "$TEST_ENV_DIR/ov_sym_target" "$ov_xdg/linux-cleaner"
if ! XDG_CONFIG_HOME="$ov_xdg" run_test_case "Init Config Overlay Refuses Symlinked Directory" 1 "init_ov_sym.log" \
     --init-config --overlay -c "$TEST_ENV_DIR/test_cleaner.conf" \
   || [[ -n "$(find "$TEST_ENV_DIR/ov_sym_target" -mindepth 1 -print -quit)" ]]; then
  ov_err_ok=false
fi
rm -rf "$ov_xdg" "$TEST_ENV_DIR/ov_bad_dir" "$TEST_ENV_DIR/ov_sym_target"
if [[ "$ov_err_ok" == true ]]; then
  echo -e "${GREEN}PASS: --overlay rejects missing --init-config, --json, symlinked dirs, and unsafe include paths.${NC}"
else
  echo -e "${RED}FAIL: --init-config --overlay negative guard check failed.${NC}"
  exit 1
fi

echo -e "\n${BOLD}Test Case: Init Timer Env File And Guards${NC}"
if python3 - "$CLEANER_SH" "$SCRIPT_DIR/examples/linux-cleaner.env.example" "$TEST_ENV_DIR" <<'INIT_ENV_PY'
import json, os, pathlib, shutil, stat, subprocess, sys

cleaner_sh, template_file, test_dir = sys.argv[1:]
root = pathlib.Path(test_dir) / "init-env-suite"
shutil.rmtree(root, ignore_errors=True)
root.mkdir(parents=True)
template_bytes = pathlib.Path(template_file).read_bytes()

def run_env(cmd, home, xdg=None, extra_env=None):
    env = {
        "PATH": f"{test_dir}/bin:" + os.environ.get("PATH", ""),
        "HOME": str(home),
        "LC_ALL": os.environ.get("LC_ALL", "C.UTF-8"),
    }
    if xdg is not None:
        env["XDG_CONFIG_HOME"] = str(xdg)
    if extra_env:
        env.update(extra_env)
    return subprocess.run(cmd, env=env, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=20)

try:
    # 1. Checkout --init-env ignores XDG_CONFIG_HOME, needs no cleaner.conf, creates 0644 env in 0700 dir.
    home1 = root / "home1"
    other_xdg = root / "other-xdg"
    home1.mkdir()
    other_xdg.mkdir()
    r1 = run_env([cleaner_sh, "--init-env"], home1, xdg=other_xdg)
    dest1 = home1 / ".config/linux-cleaner/env"
    assert r1.returncode == 0, r1
    assert dest1.is_file() and not dest1.is_symlink(), dest1
    assert not (other_xdg / "linux-cleaner/env").exists(), "should ignore XDG_CONFIG_HOME"
    assert dest1.read_bytes() == template_bytes
    assert stat.S_IMODE(dest1.stat().st_mode) == 0o644, oct(dest1.stat().st_mode)
    assert stat.S_IMODE(dest1.parent.stat().st_mode) == 0o700, oct(dest1.parent.stat().st_mode)
    assert str(dest1) in r1.stdout and "cleaner --doctor" in r1.stdout, r1.stdout
    assert not list(dest1.parent.glob("*.tmp.*")), list(dest1.parent.iterdir())

    # 2. Never overwrites existing env file.
    sentinel = b"LINUX_CLEANER_TRASH=1\n"
    dest1.write_bytes(sentinel)
    r_dup = run_env([cleaner_sh, "--init-env"], home1, xdg=other_xdg)
    assert r_dup.returncode == 1 and "already exists" in r_dup.stderr and "refusing to overwrite" in r_dup.stderr, r_dup
    assert dest1.read_bytes() == sentinel
    assert not list(dest1.parent.glob("*.tmp.*"))

    # 3. Installed layout resolves ../share/linux-cleaner/linux-cleaner.env.example without examples/.
    prefix = root / "prefix"
    (prefix / "bin").mkdir(parents=True)
    (prefix / "share/linux-cleaner").mkdir(parents=True)
    copied_cleaner = prefix / "bin/cleaner"
    shutil.copy2(cleaner_sh, copied_cleaner)
    copied_cleaner.chmod(0o755)
    custom_tpl = prefix / "share/linux-cleaner/linux-cleaner.env.example"
    custom_bytes = b"# staged share template\nLINUX_CLEANER_RISK=safe\n"
    custom_tpl.write_bytes(custom_bytes)
    home2 = root / "home2"
    home2.mkdir()
    r2 = run_env([str(copied_cleaner), "--init-env"], home2)
    dest2 = home2 / ".config/linux-cleaner/env"
    assert r2.returncode == 0, r2
    assert dest2.read_bytes() == custom_bytes
    assert str(custom_tpl) in r2.stdout, r2.stdout

    # 4. Missing or symlink-only template fails (redirect system template paths for hermeticity).
    home_notpl = root / "home-notpl"
    home_notpl.mkdir()
    cleaner_src = pathlib.Path(cleaner_sh).read_text(encoding="utf-8")
    hermetic_src = (
        cleaner_src
        .replace('"/usr/local/share/linux-cleaner/linux-cleaner.env.example"', f'"{root}/no-usr-local.env"')
        .replace('"/usr/share/linux-cleaner/linux-cleaner.env.example"', f'"{root}/no-usr.env"')
    )
    assert f'"{root}/no-usr.env"' in hermetic_src, "system env candidate redirect failed"
    notpl_bin = root / "notpl/bin/cleaner"
    notpl_bin.parent.mkdir(parents=True)
    notpl_bin.write_text(hermetic_src, encoding="utf-8")
    notpl_bin.chmod(0o755)
    r_missing = run_env([str(notpl_bin), "--init-env"], home_notpl)
    assert r_missing.returncode == 1 and "No timer environment template" in r_missing.stderr, r_missing
    assert not (home_notpl / ".config/linux-cleaner/env").exists()

    sym_prefix = root / "sym-prefix"
    (sym_prefix / "bin").mkdir(parents=True)
    (sym_prefix / "share/linux-cleaner").mkdir(parents=True)
    (sym_prefix / "bin/cleaner").write_text(hermetic_src, encoding="utf-8")
    (sym_prefix / "bin/cleaner").chmod(0o755)
    (sym_prefix / "real.env").write_bytes(b"LINUX_CLEANER_RISK=safe\n")
    (sym_prefix / "share/linux-cleaner/linux-cleaner.env.example").symlink_to(sym_prefix / "real.env")
    r_sym_tpl = run_env([str(sym_prefix / "bin/cleaner"), "--init-env"], home_notpl)
    assert r_sym_tpl.returncode == 1 and "No timer environment template" in r_sym_tpl.stderr, r_sym_tpl

    # 5. Symlinked parent (~/.config), dir (~/.config/linux-cleaner), or destination (~/.config/linux-cleaner/env) refused.
    sym_parent_home = root / "sym-parent-home"
    sym_parent_home.mkdir()
    real_cfg = root / "real-cfg"
    real_cfg.mkdir()
    (sym_parent_home / ".config").symlink_to(real_cfg)
    r_sp = run_env([cleaner_sh, "--init-env"], sym_parent_home)
    assert r_sp.returncode == 1 and "symlink" in r_sp.stderr, r_sp
    assert not list(real_cfg.iterdir())

    sym_dir_home = root / "sym-dir-home"
    (sym_dir_home / ".config").mkdir(parents=True)
    real_app = root / "real-app"
    real_app.mkdir()
    (sym_dir_home / ".config/linux-cleaner").symlink_to(real_app)
    r_sd = run_env([cleaner_sh, "--init-env"], sym_dir_home)
    assert r_sd.returncode == 1 and "symlink" in r_sd.stderr, r_sd
    assert not list(real_app.iterdir())

    sym_file_home = root / "sym-file-home"
    (sym_file_home / ".config/linux-cleaner").mkdir(parents=True)
    target_keep = root / "keep.txt"
    target_keep.write_bytes(b"KEEP\n")
    (sym_file_home / ".config/linux-cleaner/env").symlink_to(target_keep)
    r_sf = run_env([cleaner_sh, "--init-env"], sym_file_home)
    assert r_sf.returncode == 1 and "refusing to overwrite" in r_sf.stderr, r_sf
    assert target_keep.read_bytes() == b"KEEP\n"

    dangling_home = root / "dangling-home"
    (dangling_home / ".config/linux-cleaner").mkdir(parents=True)
    (dangling_home / ".config/linux-cleaner/env").symlink_to(root / "does-not-exist")
    r_df = run_env([cleaner_sh, "--init-env"], dangling_home)
    assert r_df.returncode == 1 and "refusing to overwrite" in r_df.stderr, r_df
    assert not (root / "does-not-exist").exists()

    # 6. Guards: --json, LINUX_CLEANER_JSON=1, --overlay, --init-config, --check-health.
    guard_home = root / "guard-home"
    guard_home.mkdir()
    for label, args, xenv in [
        ("--json", ["--init-env", "--json"], None),
        ("LINUX_CLEANER_JSON=1", ["--init-env"], {"LINUX_CLEANER_JSON": "1"}),
        ("--overlay", ["--init-env", "--overlay"], None),
        ("--init-config", ["--init-env", "--init-config"], None),
        ("--check-health", ["--init-env", "--check-health", "60"], None),
    ]:
        rg = run_env([cleaner_sh] + args, guard_home, extra_env=xenv)
        assert rg.returncode == 1, (label, rg)
        assert not (guard_home / ".config").exists(), (label, "created .config")

    # 7. --init-env --trash / -t --init-env enables quarantine + 30d retention safely.
    trash_home = root / "trash-home"
    trash_home.mkdir()
    rt = run_env([cleaner_sh, "--init-env", "--trash"], trash_home, xdg=other_xdg)
    dest_trash = trash_home / ".config/linux-cleaner/env"
    assert rt.returncode == 0, rt
    assert dest_trash.is_file() and not dest_trash.is_symlink(), dest_trash
    assert not (other_xdg / "linux-cleaner/env").exists(), "should ignore XDG_CONFIG_HOME with --trash"
    trash_text = dest_trash.read_text(encoding="utf-8")
    trash_lines = trash_text.splitlines()
    assert "LINUX_CLEANER_TRASH=1" in trash_lines, trash_lines
    assert "LINUX_CLEANER_TRASH_KEEP_DAYS=30" in trash_lines, trash_lines
    assert "# LINUX_CLEANER_TRASH=1" not in trash_lines, trash_lines
    assert "# LINUX_CLEANER_TRASH_KEEP_DAYS=30" not in trash_lines, trash_lines
    assert stat.S_IMODE(dest_trash.stat().st_mode) == 0o644, oct(dest_trash.stat().st_mode)
    assert "quarantine enabled" in rt.stdout and "LINUX_CLEANER_TRASH=1" in rt.stdout and "LINUX_CLEANER_TRASH_KEEP_DAYS=30" in rt.stdout and "cleaner --doctor" in rt.stdout, rt.stdout
    assert not list(dest_trash.parent.glob("*.tmp*")), list(dest_trash.parent.iterdir())

    # 7a. Overwrite & symlink refusal remain enforced when --trash is passed.
    dest_trash.write_bytes(b"KEEP_CUSTOM=1\n")
    rt_dup = run_env([cleaner_sh, "--init-env", "--trash"], trash_home)
    assert rt_dup.returncode == 1 and "refusing to overwrite" in rt_dup.stderr, rt_dup
    assert dest_trash.read_bytes() == b"KEEP_CUSTOM=1\n"
    assert not list(dest_trash.parent.glob("*.tmp*"))

    rt_sym = run_env([cleaner_sh, "--init-env", "--trash"], dangling_home)
    assert rt_sym.returncode == 1 and "refusing to overwrite" in rt_sym.stderr, rt_sym
    assert not (root / "does-not-exist").exists()

    # 7b. Short flag -t before --init-env + --doctor --json validation (clean timer enabled -> zero retention warning).
    short_home = root / "short-home"
    short_home.mkdir()
    r_short = run_env([cleaner_sh, "-t", "--init-env"], short_home)
    dest_short = short_home / ".config/linux-cleaner/env"
    assert r_short.returncode == 0, r_short
    assert dest_short.read_text(encoding="utf-8") == trash_text
    assert "LINUX_CLEANER_TRASH=1" in dest_short.read_text(encoding="utf-8").splitlines()
    assert "LINUX_CLEANER_TRASH_KEEP_DAYS=30" in dest_short.read_text(encoding="utf-8").splitlines()

    doc_bin = root / "doc-bin"
    doc_bin.mkdir()
    doc_sys = doc_bin / "systemctl"
    doc_sys.write_text(
        "#!/usr/bin/env bash\n"
        "if [ \"${1:-}\" = \"--user\" ] && [ \"${2:-}\" = \"is-enabled\" ]; then\n"
        "  case \"${3:-}\" in\n"
        "    linux-cleaner-clean.timer) echo enabled; exit 0 ;;\n"
        "    *) echo disabled; exit 1 ;;\n"
        "  esac\n"
        "fi\n"
        "exit 1\n",
        encoding="utf-8",
    )
    doc_sys.chmod(0o755)
    doc_cfg = root / "doc-cleaner.conf"
    doc_cfg.write_text(f"safe|Test Cache|{short_home}/.cache/test_clean|Test cache|0||\n", encoding="utf-8")
    (short_home / ".cache/test_clean").mkdir(parents=True)
    r_doc = run_env(
        [cleaner_sh, "--doctor", "--json", "--config", str(doc_cfg)],
        short_home,
        extra_env={"PATH": f"{doc_bin}:{test_dir}/bin:" + os.environ.get("PATH", "")},
    )
    assert r_doc.returncode == 0, r_doc
    doc_json = json.loads(r_doc.stdout)
    assert doc_json["daily_timer_plan"]["status"] == "ok", doc_json["daily_timer_plan"]
    assert doc_json["daily_timer_plan"]["deletion"] == "quarantine", doc_json["daily_timer_plan"]
    assert doc_json["daily_timer_plan"]["keep_days"] == "30", doc_json["daily_timer_plan"]
    assert doc_json["quarantine_retention"] == {"warn": False, "env_file": None}, doc_json["quarantine_retention"]

    # 7c. Ambient LINUX_CLEANER_TRASH=1 without --trash does not alter bare --init-env copy.
    amb_home = root / "ambient-home"
    amb_home.mkdir()
    r_amb = run_env([cleaner_sh, "--init-env"], amb_home, extra_env={"LINUX_CLEANER_TRASH": "1"})
    assert r_amb.returncode == 0, r_amb
    assert (amb_home / ".config/linux-cleaner/env").read_bytes() == template_bytes

    # 7d. Custom staged template without TRASH lines gets both defaults appended cleanly.
    home_min_trash = root / "home-min-trash"
    home_min_trash.mkdir()
    r_min = run_env([str(copied_cleaner), "--init-env", "--trash"], home_min_trash)
    assert r_min.returncode == 0, r_min
    min_lines = (home_min_trash / ".config/linux-cleaner/env").read_text(encoding="utf-8").splitlines()
    assert "LINUX_CLEANER_RISK=safe" in min_lines
    assert "LINUX_CLEANER_TRASH=1" in min_lines
    assert "LINUX_CLEANER_TRASH_KEEP_DAYS=30" in min_lines

    # 7e. Conflicting active template setting fails closed and leaves destination absent.
    conflict_prefix = root / "conflict-prefix"
    (conflict_prefix / "bin").mkdir(parents=True)
    (conflict_prefix / "share/linux-cleaner").mkdir(parents=True)
    c_bin = conflict_prefix / "bin/cleaner"
    shutil.copy2(cleaner_sh, c_bin)
    c_bin.chmod(0o755)
    (conflict_prefix / "share/linux-cleaner/linux-cleaner.env.example").write_bytes(
        b"LINUX_CLEANER_TRASH=0\nLINUX_CLEANER_RISK=safe\n"
    )
    home_conflict = root / "home-conflict"
    home_conflict.mkdir()
    r_conf = run_env([str(c_bin), "--init-env", "--trash"], home_conflict)
    assert r_conf.returncode == 1 and "conflicting" in r_conf.stderr, r_conf
    assert not (home_conflict / ".config/linux-cleaner/env").exists()
    assert not list((home_conflict / ".config/linux-cleaner").glob("*.tmp*"))

    # 8. --risk, --min-free, --no-sudo, and --notify set their keys in one atomic scaffold:
    #    the active RISK line is replaced, the commented examples are uncommented, every
    #    other template line stays byte-identical, and --doctor accepts the result.
    combo_home = root / "combo-home"
    combo_home.mkdir()
    r_combo = run_env(
        [cleaner_sh, "--init-env", "--trash", "--risk", "MEDIUM", "--min-free", "10G", "--no-sudo", "--notify"],
        combo_home, xdg=other_xdg,
    )
    dest_combo = combo_home / ".config/linux-cleaner/env"
    assert r_combo.returncode == 0, r_combo
    assert not (other_xdg / "linux-cleaner/env").exists(), "should ignore XDG_CONFIG_HOME with setting flags"
    combo_lines = dest_combo.read_text(encoding="utf-8").splitlines()
    tpl_lines = template_bytes.decode("utf-8").splitlines()
    expected_lines = []
    for line in tpl_lines:
        expected_lines.append({
            "LINUX_CLEANER_RISK=safe": "LINUX_CLEANER_RISK=medium",
            "# LINUX_CLEANER_MIN_FREE=10G": "LINUX_CLEANER_MIN_FREE=10G",
            "# LINUX_CLEANER_NO_SUDO=1": "LINUX_CLEANER_NO_SUDO=1",
            "# LINUX_CLEANER_NOTIFY=1": "LINUX_CLEANER_NOTIFY=1",
            "# LINUX_CLEANER_TRASH=1": "LINUX_CLEANER_TRASH=1",
            "# LINUX_CLEANER_TRASH_KEEP_DAYS=30": "LINUX_CLEANER_TRASH_KEEP_DAYS=30",
        }.get(line, line))
    assert combo_lines == expected_lines, [(a, b) for a, b in zip(combo_lines, expected_lines) if a != b] or (len(combo_lines), len(expected_lines))
    for key in ("LINUX_CLEANER_RISK", "LINUX_CLEANER_MIN_FREE", "LINUX_CLEANER_NO_SUDO", "LINUX_CLEANER_NOTIFY"):
        assert sum(1 for l in combo_lines if l.lstrip(" \t").startswith(key + "=")) == 1, (key, combo_lines)
    assert stat.S_IMODE(dest_combo.stat().st_mode) == 0o644, oct(dest_combo.stat().st_mode)
    assert not list(dest_combo.parent.glob("*.tmp*")), list(dest_combo.parent.iterdir())
    for needle in ("quarantine enabled", "LINUX_CLEANER_RISK=medium", "LINUX_CLEANER_MIN_FREE=10G",
                   "LINUX_CLEANER_NO_SUDO=1", "LINUX_CLEANER_NOTIFY=1", "cleaner --doctor"):
        assert needle in r_combo.stdout, (needle, r_combo.stdout)
    assert "Warning:" not in r_combo.stderr, r_combo.stderr
    r_combo_doc = run_env(
        [cleaner_sh, "--doctor", "--config", str(doc_cfg)], combo_home,
        extra_env={"PATH": f"{doc_bin}:{test_dir}/bin:" + os.environ.get("PATH", "")},
    )
    assert r_combo_doc.returncode == 0, r_combo_doc

    # 8a. Without --trash, a risk above safe warns on stderr that timer deletions stay permanent.
    risk_home = root / "risk-home"
    risk_home.mkdir()
    r_risk = run_env([cleaner_sh, "--init-env", "--risk", "danger"], risk_home)
    assert r_risk.returncode == 0, r_risk
    risk_lines = (risk_home / ".config/linux-cleaner/env").read_text(encoding="utf-8").splitlines()
    assert "LINUX_CLEANER_RISK=danger" in risk_lines and "LINUX_CLEANER_RISK=safe" not in risk_lines, risk_lines
    assert "# LINUX_CLEANER_TRASH=1" in risk_lines, risk_lines
    assert "Warning: LINUX_CLEANER_RISK=danger" in r_risk.stderr, r_risk.stderr

    # 8b. An invalid --risk or --min-free value, or any --min-free-path, is refused before
    #     anything is created.
    bad_home = root / "bad-home"
    bad_home.mkdir()
    for label, args, needle in [
        ("bad risk", ["--init-env", "--risk", "extreme"], "Unknown risk level 'extreme'"),
        ("bad min-free", ["--init-env", "--min-free", "10X"], "--min-free expects a size"),
        ("min-free-path", ["--init-env", "--min-free", "1G", "--min-free-path", str(root)], "--min-free-path applies only to cleanup runs"),
        ("min-free-path alone", ["--init-env", "--min-free-path", str(root)], "--min-free-path requires --min-free"),
    ]:
        rb = run_env([cleaner_sh] + args, bad_home)
        assert rb.returncode == 1 and needle in rb.stderr, (label, rb)
        assert not (bad_home / ".config").exists(), (label, "created .config")

    # 8c. Ambient LINUX_CLEANER_* mirrors neither change bare --init-env nor fail it, even
    #     when invalid; only the flags decide what is written.
    amb2_home = root / "ambient2-home"
    amb2_home.mkdir()
    amb2_env = {
        "LINUX_CLEANER_RISK": "bogus",
        "LINUX_CLEANER_MIN_FREE": "zz",
        "LINUX_CLEANER_MIN_FREE_PATH": "/nonexistent-min-free-path",
        "LINUX_CLEANER_NO_SUDO": "1",
        "LINUX_CLEANER_NOTIFY": "1",
    }
    r_amb2 = run_env([cleaner_sh, "--init-env"], amb2_home, extra_env=amb2_env)
    assert r_amb2.returncode == 0, r_amb2
    assert (amb2_home / ".config/linux-cleaner/env").read_bytes() == template_bytes
    amb3_home = root / "ambient3-home"
    amb3_home.mkdir()
    r_amb3 = run_env([cleaner_sh, "--init-env", "--notify"], amb3_home, extra_env=amb2_env)
    assert r_amb3.returncode == 0, r_amb3
    amb3_lines = (amb3_home / ".config/linux-cleaner/env").read_text(encoding="utf-8").splitlines()
    assert "LINUX_CLEANER_NOTIFY=1" in amb3_lines and "LINUX_CLEANER_RISK=safe" in amb3_lines, amb3_lines
    assert "# LINUX_CLEANER_MIN_FREE=10G" in amb3_lines and "# LINUX_CLEANER_NO_SUDO=1" in amb3_lines, amb3_lines

    # 8d. A template with two active lines for a requested key fails closed; a key the
    #     template lacks is appended.
    dup_prefix = root / "dup-prefix"
    (dup_prefix / "bin").mkdir(parents=True)
    (dup_prefix / "share/linux-cleaner").mkdir(parents=True)
    dup_bin = dup_prefix / "bin/cleaner"
    shutil.copy2(cleaner_sh, dup_bin)
    dup_bin.chmod(0o755)
    (dup_prefix / "share/linux-cleaner/linux-cleaner.env.example").write_bytes(
        b"LINUX_CLEANER_RISK=safe\n# LINUX_CLEANER_NOTIFY=1\nLINUX_CLEANER_RISK=medium\n"
    )
    home_dup = root / "home-dup"
    home_dup.mkdir()
    r_dup_risk = run_env([str(dup_bin), "--init-env", "--risk", "medium"], home_dup)
    assert r_dup_risk.returncode == 1 and "conflicting LINUX_CLEANER_RISK" in r_dup_risk.stderr, r_dup_risk
    assert not (home_dup / ".config/linux-cleaner/env").exists()
    assert not list((home_dup / ".config/linux-cleaner").glob("*.tmp*"))
    r_append = run_env([str(dup_bin), "--init-env", "--notify", "--min-free", "0"], home_dup)
    assert r_append.returncode == 0, r_append
    assert (home_dup / ".config/linux-cleaner/env").read_text(encoding="utf-8").splitlines() == [
        "LINUX_CLEANER_RISK=safe", "LINUX_CLEANER_NOTIFY=1", "LINUX_CLEANER_RISK=medium", "LINUX_CLEANER_MIN_FREE=0",
    ]

    # 9. --skip-actions and the three retention flags scaffold a quarantine-only timer in one
    #    atomic write: --trash-keep-days replaces the --trash 30-day default line in place
    #    (never a second line), the other examples are uncommented, every other template
    #    line stays byte-identical, and --doctor reads back the requested budget.
    qonly_home = root / "qonly-home"
    qonly_home.mkdir()
    r_qonly = run_env(
        [cleaner_sh, "--init-env", "--trash", "--skip-actions", "--trash-keep-days", "14",
         "--trash-max-size", "5G", "--trash-keep-latest", "7"],
        qonly_home, xdg=other_xdg,
    )
    dest_qonly = qonly_home / ".config/linux-cleaner/env"
    assert r_qonly.returncode == 0, r_qonly
    assert not (other_xdg / "linux-cleaner/env").exists(), "should ignore XDG_CONFIG_HOME with retention flags"
    qonly_lines = dest_qonly.read_text(encoding="utf-8").splitlines()
    tpl_lines = template_bytes.decode("utf-8").splitlines()
    qonly_map = {
        "# LINUX_CLEANER_SKIP_ACTIONS=1": "LINUX_CLEANER_SKIP_ACTIONS=1",
        "# LINUX_CLEANER_TRASH=1": "LINUX_CLEANER_TRASH=1",
        "# LINUX_CLEANER_TRASH_KEEP_DAYS=30": "LINUX_CLEANER_TRASH_KEEP_DAYS=14",
        "# LINUX_CLEANER_TRASH_MAX_SIZE=10G": "LINUX_CLEANER_TRASH_MAX_SIZE=5G",
        "# LINUX_CLEANER_TRASH_KEEP_LATEST=14": "LINUX_CLEANER_TRASH_KEEP_LATEST=7",
    }
    assert all(k in tpl_lines for k in qonly_map), "template lost a commented example this test relies on"
    expected_lines = [qonly_map.get(line, line) for line in tpl_lines]
    assert qonly_lines == expected_lines, [(a, b) for a, b in zip(qonly_lines, expected_lines) if a != b] or (len(qonly_lines), len(expected_lines))
    for key in ("LINUX_CLEANER_TRASH", "LINUX_CLEANER_SKIP_ACTIONS", "LINUX_CLEANER_TRASH_KEEP_DAYS",
                "LINUX_CLEANER_TRASH_MAX_SIZE", "LINUX_CLEANER_TRASH_KEEP_LATEST"):
        assert sum(1 for l in qonly_lines if l.lstrip(" \t").startswith(key + "=")) == 1, (key, qonly_lines)
    assert "LINUX_CLEANER_TRASH_KEEP_DAYS=30" not in qonly_lines, qonly_lines
    assert stat.S_IMODE(dest_qonly.stat().st_mode) == 0o644, oct(dest_qonly.stat().st_mode)
    assert not list(dest_qonly.parent.glob("*.tmp*")), list(dest_qonly.parent.iterdir())
    for needle in ("quarantine enabled (LINUX_CLEANER_TRASH=1)", "LINUX_CLEANER_SKIP_ACTIONS=1",
                   "LINUX_CLEANER_TRASH_KEEP_DAYS=14", "LINUX_CLEANER_TRASH_MAX_SIZE=5G",
                   "LINUX_CLEANER_TRASH_KEEP_LATEST=7", "cleaner --doctor"):
        assert needle in r_qonly.stdout, (needle, r_qonly.stdout)
    assert "KEEP_DAYS=30" not in r_qonly.stdout, r_qonly.stdout
    r_qonly_doc = run_env(
        [cleaner_sh, "--doctor", "--json", "--config", str(doc_cfg)], qonly_home,
        extra_env={"PATH": f"{doc_bin}:{test_dir}/bin:" + os.environ.get("PATH", "")},
    )
    assert r_qonly_doc.returncode == 0, r_qonly_doc
    qonly_plan = json.loads(r_qonly_doc.stdout)["daily_timer_plan"]
    assert (qonly_plan["deletion"], qonly_plan["keep_days"], qonly_plan["max_size"], qonly_plan["keep_latest"]) \
        == ("quarantine", "14", "5G", "7"), qonly_plan

    # 9a. Without --trash, each flag uncomments only its own example; --trash stays commented.
    keep_home = root / "keep-home"
    keep_home.mkdir()
    r_keep = run_env([cleaner_sh, "--init-env", "--trash-keep-latest", "3"], keep_home)
    assert r_keep.returncode == 0, r_keep
    keep_lines = (keep_home / ".config/linux-cleaner/env").read_text(encoding="utf-8").splitlines()
    assert keep_lines == [{"# LINUX_CLEANER_TRASH_KEEP_LATEST=14": "LINUX_CLEANER_TRASH_KEEP_LATEST=3"}.get(l, l) for l in tpl_lines], keep_lines
    assert "Created " in r_keep.stdout and "LINUX_CLEANER_TRASH_KEEP_LATEST=3" in r_keep.stdout and "quarantine enabled" not in r_keep.stdout, r_keep.stdout

    # 9b. Malformed retention values are refused before anything is created.
    bad_ret_home = root / "bad-ret-home"
    bad_ret_home.mkdir()
    for label, args, needle in [
        ("bad keep-days", ["--init-env", "--trash", "--trash-keep-days", "2w"], "--trash-keep-days expects a non-negative integer"),
        ("bad max-size", ["--init-env", "--trash-max-size", "5X"], "--trash-max-size expects a size"),
        ("huge max-size", ["--init-env", "--trash-max-size", "99999999999999999999T"], "--trash-max-size '99999999999999999999T' is too large"),
        ("zero keep-latest", ["--init-env", "--trash-keep-latest", "000"], "--trash-keep-latest expects an integer count of at least 1"),
    ]:
        rb = run_env([cleaner_sh] + args, bad_ret_home)
        assert rb.returncode == 1 and needle in rb.stderr, (label, rb)
        assert not (bad_ret_home / ".config").exists(), (label, "created .config")

    # 9c. Inherited LINUX_CLEANER_SKIP_ACTIONS and retention mirrors, valid or not, neither
    #     change bare --init-env nor fail it (a valid inherited retention value used to trip
    #     the --init-env mutex); with a flag, only the flag's own value is written.
    for amb_label, amb_ret in (
        ("valid", {"LINUX_CLEANER_SKIP_ACTIONS": "1", "LINUX_CLEANER_TRASH_KEEP_DAYS": "9",
                   "LINUX_CLEANER_TRASH_MAX_SIZE": "2G", "LINUX_CLEANER_TRASH_KEEP_LATEST": "4"}),
        ("invalid", {"LINUX_CLEANER_SKIP_ACTIONS": "yes", "LINUX_CLEANER_TRASH_KEEP_DAYS": "zz",
                     "LINUX_CLEANER_TRASH_MAX_SIZE": "bad", "LINUX_CLEANER_TRASH_KEEP_LATEST": "0"}),
    ):
        amb_ret_home = root / f"ambient-ret-{amb_label}"
        amb_ret_home.mkdir()
        r_amb_ret = run_env([cleaner_sh, "--init-env"], amb_ret_home, extra_env=amb_ret)
        assert r_amb_ret.returncode == 0, (amb_label, r_amb_ret)
        assert (amb_ret_home / ".config/linux-cleaner/env").read_bytes() == template_bytes, amb_label
        amb_trash_home = root / f"ambient-ret-trash-{amb_label}"
        amb_trash_home.mkdir()
        r_amb_trash = run_env([cleaner_sh, "--init-env", "--trash", "--trash-max-size", "8G"], amb_trash_home, extra_env=amb_ret)
        assert r_amb_trash.returncode == 0, (amb_label, r_amb_trash)
        amb_trash_lines = (amb_trash_home / ".config/linux-cleaner/env").read_text(encoding="utf-8").splitlines()
        assert {"LINUX_CLEANER_TRASH=1", "LINUX_CLEANER_TRASH_KEEP_DAYS=30", "LINUX_CLEANER_TRASH_MAX_SIZE=8G",
                "# LINUX_CLEANER_SKIP_ACTIONS=1", "# LINUX_CLEANER_TRASH_KEEP_LATEST=14"} <= set(amb_trash_lines), (amb_label, amb_trash_lines)

    # 9d. A minimal template without the retention examples gets each requested key appended
    #     once, and --trash-keep-days rewrites the appended 30-day default in place.
    home_min_ret = root / "home-min-ret"
    home_min_ret.mkdir()
    r_min_ret = run_env([str(copied_cleaner), "--init-env", "--trash", "--trash-keep-days", "5", "--skip-actions"], home_min_ret)
    assert r_min_ret.returncode == 0, r_min_ret
    assert (home_min_ret / ".config/linux-cleaner/env").read_text(encoding="utf-8").splitlines() == [
        "# staged share template", "LINUX_CLEANER_RISK=safe", "LINUX_CLEANER_TRASH=1",
        "LINUX_CLEANER_TRASH_KEEP_DAYS=5", "LINUX_CLEANER_SKIP_ACTIONS=1",
    ]

    # 9e. --min-reclaim, --max-reclaim, and --max-duration scaffold their keys through the
    #     same writer, validate identically to run time, and ignore ambient mirrors.
    gates_home = root / "gates-home"
    gates_home.mkdir()
    r_gates = run_env(
        [cleaner_sh, "--init-env", "--min-reclaim", "500M", "--max-reclaim", "20G", "--max-duration", "3600"],
        gates_home, xdg=other_xdg,
    )
    dest_gates = gates_home / ".config/linux-cleaner/env"
    assert r_gates.returncode == 0, r_gates
    assert not (other_xdg / "linux-cleaner/env").exists(), "should ignore XDG_CONFIG_HOME with gate flags"
    gates_lines = dest_gates.read_text(encoding="utf-8").splitlines()
    gates_map = {
        "# LINUX_CLEANER_MIN_RECLAIM=500M": "LINUX_CLEANER_MIN_RECLAIM=500M",
        "# LINUX_CLEANER_MAX_RECLAIM=20G": "LINUX_CLEANER_MAX_RECLAIM=20G",
        "# LINUX_CLEANER_MAX_DURATION=3600": "LINUX_CLEANER_MAX_DURATION=3600",
    }
    assert all(k in tpl_lines for k in gates_map), "template lost a commented gate example"
    assert gates_lines == [gates_map.get(l, l) for l in tpl_lines], gates_lines
    for key in ("LINUX_CLEANER_MIN_RECLAIM", "LINUX_CLEANER_MAX_RECLAIM", "LINUX_CLEANER_MAX_DURATION"):
        assert sum(1 for l in gates_lines if l.lstrip(" \t").startswith(key + "=")) == 1, (key, gates_lines)
    assert stat.S_IMODE(dest_gates.stat().st_mode) == 0o644, oct(dest_gates.stat().st_mode)
    for needle in ("LINUX_CLEANER_MIN_RECLAIM=500M", "LINUX_CLEANER_MAX_RECLAIM=20G", "LINUX_CLEANER_MAX_DURATION=3600"):
        assert needle in r_gates.stdout, (needle, r_gates.stdout)
    r_gates_doc = run_env(
        [cleaner_sh, "--doctor", "--json", "--config", str(doc_cfg)], gates_home,
        extra_env={"PATH": f"{doc_bin}:{test_dir}/bin:" + os.environ.get("PATH", "")},
    )
    assert r_gates_doc.returncode == 0, r_gates_doc
    assert json.loads(r_gates_doc.stdout)["daily_timer_plan"]["problems"] == [], r_gates_doc.stdout

    # Leading zeros normalize on --max-duration and 0 is accepted; minimal template appends missing keys.
    gates_min_home = root / "gates-min-home"
    gates_min_home.mkdir()
    r_gates_min = run_env(
        [str(copied_cleaner), "--init-env", "--min-reclaim", "0", "--max-reclaim", "1G", "--max-duration", "003600"],
        gates_min_home,
    )
    assert r_gates_min.returncode == 0, r_gates_min
    assert (gates_min_home / ".config/linux-cleaner/env").read_text(encoding="utf-8").splitlines() == [
        "# staged share template", "LINUX_CLEANER_RISK=safe",
        "LINUX_CLEANER_MIN_RECLAIM=0", "LINUX_CLEANER_MAX_RECLAIM=1G", "LINUX_CLEANER_MAX_DURATION=3600",
    ]

    # Invalid, overflowing, or inverted gate values fail closed before creating .config.
    bad_gates_home = root / "bad-gates-home"
    bad_gates_home.mkdir()
    for label, args, needle in [
        ("bad min-reclaim", ["--init-env", "--min-reclaim", "5X"], "--min-reclaim expects a size"),
        ("huge min-reclaim", ["--init-env", "--min-reclaim", "99999999999999999999T"], "--min-reclaim size '99999999999999999999T' is too large"),
        ("bad max-reclaim", ["--init-env", "--max-reclaim", "20X"], "--max-reclaim expects a size"),
        ("huge max-reclaim", ["--init-env", "--max-reclaim", "99999999999999999999T"], "--max-reclaim size '99999999999999999999T' is too large"),
        ("inverted reclaim", ["--init-env", "--min-reclaim", "20G", "--max-reclaim", "5G"], "--min-reclaim (20G) cannot exceed --max-reclaim (5G)"),
        ("bad max-duration", ["--init-env", "--max-duration", "10s"], "--max-duration expects a non-negative integer"),
        ("neg max-duration", ["--init-env", "--max-duration", "-5"], "--max-duration expects a non-negative integer"),
    ]:
        rbg = run_env([cleaner_sh] + args, bad_gates_home)
        assert rbg.returncode == 1 and needle in rbg.stderr, (label, rbg)
        assert not (bad_gates_home / ".config").exists(), (label, "created .config")

    # Ambient gate mirrors (valid, invalid, or inverted) never affect or fail --init-env.
    for amb_label, amb_gates in (
        ("valid", {"LINUX_CLEANER_MIN_RECLAIM": "20G", "LINUX_CLEANER_MAX_RECLAIM": "5G", "LINUX_CLEANER_MAX_DURATION": "900"}),
        ("invalid", {"LINUX_CLEANER_MIN_RECLAIM": "bad", "LINUX_CLEANER_MAX_RECLAIM": "bad", "LINUX_CLEANER_MAX_DURATION": "bad"}),
    ):
        ag_home = root / f"ambient-gates-{amb_label}"
        ag_home.mkdir()
        r_ag = run_env([cleaner_sh, "--init-env"], ag_home, extra_env=amb_gates)
        assert r_ag.returncode == 0, (amb_label, r_ag)
        assert (ag_home / ".config/linux-cleaner/env").read_bytes() == template_bytes, amb_label
        ag_one_home = root / f"ambient-gates-one-{amb_label}"
        ag_one_home.mkdir()
        r_ag1 = run_env([cleaner_sh, "--init-env", "--max-reclaim", "5G"], ag_one_home, extra_env=amb_gates)
        assert r_ag1.returncode == 0, (amb_label, r_ag1)
        ag1_lines = (ag_one_home / ".config/linux-cleaner/env").read_text(encoding="utf-8").splitlines()
        assert {"LINUX_CLEANER_MAX_RECLAIM=5G", "# LINUX_CLEANER_MIN_RECLAIM=500M", "# LINUX_CLEANER_MAX_DURATION=3600"} <= set(ag1_lines), (amb_label, ag1_lines)

    # 9e2. --free-goal scaffolds LINUX_CLEANER_FREE_GOAL through the same writer: the
    #      template example is uncommented in place (one active line, every other line
    #      byte-identical), 0 is written as given, a malformed size or any --min-free-path
    #      exits 1 before .config exists, and an ambient LINUX_CLEANER_FREE_GOAL (valid or
    #      not) never changes or fails bare --init-env.
    assert "# LINUX_CLEANER_FREE_GOAL=20G" in tpl_lines, "template lost the commented free-goal example"
    for fg_label, fg_value in (("20G", "20G"), ("zero", "0")):
        fg_home = root / f"free-goal-home-{fg_label}"
        fg_home.mkdir()
        r_fg = run_env([cleaner_sh, "--init-env", "--free-goal", fg_value], fg_home, xdg=other_xdg)
        assert r_fg.returncode == 0, (fg_label, r_fg)
        assert not (other_xdg / "linux-cleaner/env").exists(), "should ignore XDG_CONFIG_HOME with --free-goal"
        dest_fg = fg_home / ".config/linux-cleaner/env"
        fg_lines = dest_fg.read_text(encoding="utf-8").splitlines()
        assert fg_lines == [{"# LINUX_CLEANER_FREE_GOAL=20G": f"LINUX_CLEANER_FREE_GOAL={fg_value}"}.get(l, l) for l in tpl_lines], (fg_label, fg_lines)
        assert sum(1 for l in fg_lines if l.lstrip(" \t").startswith("LINUX_CLEANER_FREE_GOAL=")) == 1, (fg_label, fg_lines)
        assert stat.S_IMODE(dest_fg.stat().st_mode) == 0o644, oct(dest_fg.stat().st_mode)
        assert not list(dest_fg.parent.glob("*.tmp*")), list(dest_fg.parent.iterdir())
        assert f"LINUX_CLEANER_FREE_GOAL={fg_value}" in r_fg.stdout and "cleaner --doctor" in r_fg.stdout, (fg_label, r_fg.stdout)
    r_fg_doc = run_env(
        [cleaner_sh, "--doctor", "--json", "--config", str(doc_cfg)], root / "free-goal-home-20G",
        extra_env={"PATH": f"{doc_bin}:{test_dir}/bin:" + os.environ.get("PATH", "")},
    )
    assert r_fg_doc.returncode == 0, r_fg_doc
    assert json.loads(r_fg_doc.stdout)["daily_timer_plan"]["problems"] == [], r_fg_doc.stdout
    # A minimal template without the example gets the key appended once.
    fg_min_home = root / "free-goal-min-home"
    fg_min_home.mkdir()
    r_fg_min = run_env([str(copied_cleaner), "--init-env", "--free-goal", "5G"], fg_min_home)
    assert r_fg_min.returncode == 0, r_fg_min
    assert (fg_min_home / ".config/linux-cleaner/env").read_text(encoding="utf-8").splitlines() == [
        "# staged share template", "LINUX_CLEANER_RISK=safe", "LINUX_CLEANER_FREE_GOAL=5G",
    ]
    bad_fg_home = root / "bad-free-goal-home"
    bad_fg_home.mkdir()
    for label, args, needle in [
        ("bad free-goal", ["--init-env", "--free-goal", "10X"], "--free-goal expects a size such as 500M or 2G, got '10X'"),
        ("fractional free-goal", ["--init-env", "--free-goal", "1.5G"], "--free-goal expects a size"),
        ("huge free-goal", ["--init-env", "--free-goal", "99999999999999999999T"], "--free-goal size '99999999999999999999T' is too large"),
        ("free-goal with path", ["--init-env", "--free-goal", "20G", "--min-free-path", str(root)], "--min-free-path applies only to cleanup runs"),
    ]:
        rbf = run_env([cleaner_sh] + args, bad_fg_home)
        assert rbf.returncode == 1 and needle in rbf.stderr, (label, rbf)
        assert not (bad_fg_home / ".config").exists(), (label, "created .config")
    for amb_label, amb_fg in (
        ("valid", {"LINUX_CLEANER_FREE_GOAL": "30G"}),
        ("invalid", {"LINUX_CLEANER_FREE_GOAL": "bad"}),
    ):
        afg_home = root / f"ambient-free-goal-{amb_label}"
        afg_home.mkdir()
        r_afg = run_env([cleaner_sh, "--init-env"], afg_home, extra_env=amb_fg)
        assert r_afg.returncode == 0, (amb_label, r_afg)
        assert (afg_home / ".config/linux-cleaner/env").read_bytes() == template_bytes, amb_label
        afg_flag_home = root / f"ambient-free-goal-flag-{amb_label}"
        afg_flag_home.mkdir()
        r_afg_flag = run_env([cleaner_sh, "--init-env", "--free-goal", "8G"], afg_flag_home, extra_env=amb_fg)
        assert r_afg_flag.returncode == 0, (amb_label, r_afg_flag)
        afg_flag_lines = (afg_flag_home / ".config/linux-cleaner/env").read_text(encoding="utf-8").splitlines()
        assert "LINUX_CLEANER_FREE_GOAL=8G" in afg_flag_lines and "LINUX_CLEANER_FREE_GOAL=30G" not in afg_flag_lines, (amb_label, afg_flag_lines)

    # 9e3. --trash-free-goal scaffolds LINUX_CLEANER_TRASH_FREE_GOAL through the same writer:
    #      with --trash the 30-day default stays and the free-goal example is uncommented in
    #      place (every other line byte-identical), --doctor reports no timer plan problem, a
    #      malformed size exits 1 before .config exists, and an ambient
    #      LINUX_CLEANER_TRASH_FREE_GOAL (valid or not) never changes or fails --init-env.
    assert "# LINUX_CLEANER_TRASH_FREE_GOAL=20G" in tpl_lines, "template lost the commented trash-free-goal example"
    tfg_home = root / "trash-free-goal-home"
    tfg_home.mkdir()
    r_tfg = run_env([cleaner_sh, "--init-env", "--trash", "--trash-free-goal", "20G"], tfg_home, xdg=other_xdg)
    assert r_tfg.returncode == 0, r_tfg
    assert not (other_xdg / "linux-cleaner/env").exists(), "should ignore XDG_CONFIG_HOME with --trash-free-goal"
    dest_tfg = tfg_home / ".config/linux-cleaner/env"
    tfg_lines = dest_tfg.read_text(encoding="utf-8").splitlines()
    tfg_map = {
        "# LINUX_CLEANER_TRASH=1": "LINUX_CLEANER_TRASH=1",
        "# LINUX_CLEANER_TRASH_KEEP_DAYS=30": "LINUX_CLEANER_TRASH_KEEP_DAYS=30",
        "# LINUX_CLEANER_TRASH_FREE_GOAL=20G": "LINUX_CLEANER_TRASH_FREE_GOAL=20G",
    }
    assert tfg_lines == [tfg_map.get(l, l) for l in tpl_lines], tfg_lines
    for key in ("LINUX_CLEANER_TRASH", "LINUX_CLEANER_TRASH_KEEP_DAYS", "LINUX_CLEANER_TRASH_FREE_GOAL"):
        assert sum(1 for l in tfg_lines if l.lstrip(" \t").startswith(key + "=")) == 1, (key, tfg_lines)
    assert stat.S_IMODE(dest_tfg.stat().st_mode) == 0o644, oct(dest_tfg.stat().st_mode)
    assert not list(dest_tfg.parent.glob("*.tmp*")), list(dest_tfg.parent.iterdir())
    assert "LINUX_CLEANER_TRASH_FREE_GOAL=20G" in r_tfg.stdout and "quarantine enabled (LINUX_CLEANER_TRASH=1, LINUX_CLEANER_TRASH_KEEP_DAYS=30)" in r_tfg.stdout, r_tfg.stdout
    r_tfg_doc = run_env(
        [cleaner_sh, "--doctor", "--json", "--config", str(doc_cfg)], tfg_home,
        extra_env={"PATH": f"{doc_bin}:{test_dir}/bin:" + os.environ.get("PATH", "")},
    )
    assert r_tfg_doc.returncode == 0, r_tfg_doc
    tfg_doc = json.loads(r_tfg_doc.stdout)
    assert tfg_doc["daily_timer_plan"]["problems"] == [], r_tfg_doc.stdout
    assert not any("quarantine retention" in w for w in tfg_doc["warnings"]), r_tfg_doc.stdout
    bad_tfg_home = root / "bad-trash-free-goal-home"
    bad_tfg_home.mkdir()
    for label, args, needle in [
        ("bad trash-free-goal", ["--init-env", "--trash-free-goal", "10X"], "--trash-free-goal expects a size such as 500M or 20G, got '10X'"),
        ("fractional trash-free-goal", ["--init-env", "--trash", "--trash-free-goal", "1.5G"], "--trash-free-goal expects a size"),
        ("huge trash-free-goal", ["--init-env", "--trash-free-goal", "99999999999999999999T"], "--trash-free-goal size '99999999999999999999T' is too large"),
    ]:
        rbt = run_env([cleaner_sh] + args, bad_tfg_home)
        assert rbt.returncode == 1 and needle in rbt.stderr, (label, rbt)
        assert not (bad_tfg_home / ".config").exists(), (label, "created .config")
    for amb_label, amb_tfg in (
        ("valid", {"LINUX_CLEANER_TRASH_FREE_GOAL": "30G"}),
        ("invalid", {"LINUX_CLEANER_TRASH_FREE_GOAL": "bad"}),
    ):
        atfg_home = root / f"ambient-trash-free-goal-{amb_label}"
        atfg_home.mkdir()
        r_atfg = run_env([cleaner_sh, "--init-env"], atfg_home, extra_env=amb_tfg)
        assert r_atfg.returncode == 0, (amb_label, r_atfg)
        assert (atfg_home / ".config/linux-cleaner/env").read_bytes() == template_bytes, amb_label
        atfg_trash_home = root / f"ambient-trash-free-goal-trash-{amb_label}"
        atfg_trash_home.mkdir()
        r_atfg_trash = run_env([cleaner_sh, "--init-env", "--trash"], atfg_trash_home, extra_env=amb_tfg)
        assert r_atfg_trash.returncode == 0, (amb_label, r_atfg_trash)
        atfg_trash_lines = (atfg_trash_home / ".config/linux-cleaner/env").read_text(encoding="utf-8").splitlines()
        assert "# LINUX_CLEANER_TRASH_FREE_GOAL=20G" in atfg_trash_lines, (amb_label, atfg_trash_lines)
        assert not any(l.lstrip(" \t").startswith("LINUX_CLEANER_TRASH_FREE_GOAL=") for l in atfg_trash_lines), (amb_label, atfg_trash_lines)
        atfg_flag_home = root / f"ambient-trash-free-goal-flag-{amb_label}"
        atfg_flag_home.mkdir()
        r_atfg_flag = run_env([cleaner_sh, "--init-env", "--trash-free-goal", "8G"], atfg_flag_home, extra_env=amb_tfg)
        assert r_atfg_flag.returncode == 0, (amb_label, r_atfg_flag)
        atfg_flag_lines = (atfg_flag_home / ".config/linux-cleaner/env").read_text(encoding="utf-8").splitlines()
        assert "LINUX_CLEANER_TRASH_FREE_GOAL=8G" in atfg_flag_lines and "LINUX_CLEANER_TRASH_FREE_GOAL=30G" not in atfg_flag_lines, (amb_label, atfg_flag_lines)

    # 9f. --min-age, --action-timeout, and --fail-fast scaffold their keys through the
    #     same writer, validate identically to run time, and ignore ambient mirrors.
    extra_gates_home = root / "extra-gates-home"
    extra_gates_home.mkdir()
    r_eg = run_env(
        [cleaner_sh, "--init-env", "--min-age", "14", "--action-timeout", "1800", "--fail-fast"],
        extra_gates_home, xdg=other_xdg,
    )
    dest_eg = extra_gates_home / ".config/linux-cleaner/env"
    assert r_eg.returncode == 0, r_eg
    assert not (other_xdg / "linux-cleaner/env").exists(), "should ignore XDG_CONFIG_HOME with extra gate flags"
    eg_lines = dest_eg.read_text(encoding="utf-8").splitlines()
    eg_map = {
        "# LINUX_CLEANER_MIN_AGE=14": "LINUX_CLEANER_MIN_AGE=14",
        "# LINUX_CLEANER_ACTION_TIMEOUT=1800": "LINUX_CLEANER_ACTION_TIMEOUT=1800",
        "# LINUX_CLEANER_FAIL_FAST=1": "LINUX_CLEANER_FAIL_FAST=1",
    }
    assert all(k in tpl_lines for k in eg_map), "template lost a commented extra gate example"
    assert eg_lines == [eg_map.get(l, l) for l in tpl_lines], eg_lines
    for key in ("LINUX_CLEANER_MIN_AGE", "LINUX_CLEANER_ACTION_TIMEOUT", "LINUX_CLEANER_FAIL_FAST"):
        assert sum(1 for l in eg_lines if l.lstrip(" \t").startswith(key + "=")) == 1, (key, eg_lines)
    assert stat.S_IMODE(dest_eg.stat().st_mode) == 0o644, oct(dest_eg.stat().st_mode)
    for needle in ("LINUX_CLEANER_MIN_AGE=14", "LINUX_CLEANER_ACTION_TIMEOUT=1800", "LINUX_CLEANER_FAIL_FAST=1"):
        assert needle in r_eg.stdout, (needle, r_eg.stdout)
    r_eg_doc = run_env(
        [cleaner_sh, "--doctor", "--json", "--config", str(doc_cfg)], extra_gates_home,
        extra_env={"PATH": f"{doc_bin}:{test_dir}/bin:" + os.environ.get("PATH", "")},
    )
    assert r_eg_doc.returncode == 0, r_eg_doc
    assert json.loads(r_eg_doc.stdout)["daily_timer_plan"]["problems"] == [], r_eg_doc.stdout

    # Leading zeros normalize on --min-age and --action-timeout, 0 is accepted, and minimal template appends missing keys.
    eg_min_home = root / "extra-gates-min-home"
    eg_min_home.mkdir()
    r_eg_min = run_env(
        [str(copied_cleaner), "--init-env", "--min-age", "0014", "--action-timeout", "000", "--fail-fast"],
        eg_min_home,
    )
    assert r_eg_min.returncode == 0, r_eg_min
    assert (eg_min_home / ".config/linux-cleaner/env").read_text(encoding="utf-8").splitlines() == [
        "# staged share template", "LINUX_CLEANER_RISK=safe",
        "LINUX_CLEANER_MIN_AGE=14", "LINUX_CLEANER_ACTION_TIMEOUT=0", "LINUX_CLEANER_FAIL_FAST=1",
    ]

    # Invalid or negative --min-age and --action-timeout values fail closed before creating .config.
    bad_eg_home = root / "bad-eg-home"
    bad_eg_home.mkdir()
    for label, args, needle in [
        ("bad min-age", ["--init-env", "--min-age", "2w"], "--min-age expects a non-negative integer"),
        ("neg min-age", ["--init-env", "--min-age", "-1"], "--min-age expects a non-negative integer"),
        ("bad action-timeout", ["--init-env", "--action-timeout", "10s"], "--action-timeout expects a non-negative integer"),
        ("neg action-timeout", ["--init-env", "--action-timeout", "-5"], "--action-timeout expects a non-negative integer"),
    ]:
        rbeg = run_env([cleaner_sh] + args, bad_eg_home)
        assert rbeg.returncode == 1 and needle in rbeg.stderr, (label, rbeg)
        assert not (bad_eg_home / ".config").exists(), (label, "created .config")

    # Ambient mirrors for MIN_AGE, ACTION_TIMEOUT, and FAIL_FAST (valid or invalid) never affect or fail --init-env.
    for amb_label, amb_eg in (
        ("valid", {"LINUX_CLEANER_MIN_AGE": "7", "LINUX_CLEANER_ACTION_TIMEOUT": "300", "LINUX_CLEANER_FAIL_FAST": "1"}),
        ("invalid", {"LINUX_CLEANER_MIN_AGE": "bad", "LINUX_CLEANER_ACTION_TIMEOUT": "bad", "LINUX_CLEANER_FAIL_FAST": "yes"}),
    ):
        aeg_home = root / f"ambient-eg-{amb_label}"
        aeg_home.mkdir()
        r_aeg = run_env([cleaner_sh, "--init-env"], aeg_home, extra_env=amb_eg)
        assert r_aeg.returncode == 0, (amb_label, r_aeg)
        assert (aeg_home / ".config/linux-cleaner/env").read_bytes() == template_bytes, amb_label
        aeg_one_home = root / f"ambient-eg-one-{amb_label}"
        aeg_one_home.mkdir()
        r_aeg1 = run_env([cleaner_sh, "--init-env", "--min-age", "7"], aeg_one_home, extra_env=amb_eg)
        assert r_aeg1.returncode == 0, (amb_label, r_aeg1)
        aeg1_lines = (aeg_one_home / ".config/linux-cleaner/env").read_text(encoding="utf-8").splitlines()
        assert {"LINUX_CLEANER_MIN_AGE=7", "# LINUX_CLEANER_ACTION_TIMEOUT=1800", "# LINUX_CLEANER_FAIL_FAST=1"} <= set(aeg1_lines), (amb_label, aeg1_lines)

    # 9g. -q/--quiet and --debug scaffold LINUX_CLEANER_QUIET=1 / LINUX_CLEANER_DEBUG=1
    #     through the same writer and ignore ambient mirrors.
    qd_home = root / "qd-home"
    qd_home.mkdir()
    r_qd = run_env([cleaner_sh, "--init-env", "--quiet", "--debug"], qd_home, xdg=other_xdg)
    dest_qd = qd_home / ".config/linux-cleaner/env"
    assert r_qd.returncode == 0, r_qd
    assert not (other_xdg / "linux-cleaner/env").exists(), "should ignore XDG_CONFIG_HOME with quiet/debug flags"
    qd_lines = dest_qd.read_text(encoding="utf-8").splitlines()
    qd_map = {
        "# LINUX_CLEANER_QUIET=1": "LINUX_CLEANER_QUIET=1",
        "# LINUX_CLEANER_DEBUG=1": "LINUX_CLEANER_DEBUG=1",
    }
    assert all(k in tpl_lines for k in qd_map), "template lost a commented quiet/debug example"
    assert qd_lines == [qd_map.get(l, l) for l in tpl_lines], qd_lines
    for key in ("LINUX_CLEANER_QUIET", "LINUX_CLEANER_DEBUG"):
        assert sum(1 for l in qd_lines if l.lstrip(" \t").startswith(key + "=")) == 1, (key, qd_lines)
    assert stat.S_IMODE(dest_qd.stat().st_mode) == 0o644, oct(dest_qd.stat().st_mode)
    for needle in ("Created ", "LINUX_CLEANER_QUIET=1", "LINUX_CLEANER_DEBUG=1", "cleaner --doctor"):
        assert needle in r_qd.stdout, (needle, r_qd.stdout)
    r_qd_doc = run_env(
        [cleaner_sh, "--doctor", "--json", "--config", str(doc_cfg)], qd_home,
        extra_env={"PATH": f"{doc_bin}:{test_dir}/bin:" + os.environ.get("PATH", "")},
    )
    assert r_qd_doc.returncode == 0, r_qd_doc
    assert json.loads(r_qd_doc.stdout)["daily_timer_plan"]["problems"] == [], r_qd_doc.stdout

    q_short_home = root / "q-short-home"
    q_short_home.mkdir()
    r_q_short = run_env([cleaner_sh, "-q", "--init-env"], q_short_home)
    assert r_q_short.returncode == 0, r_q_short
    q_short_lines = (q_short_home / ".config/linux-cleaner/env").read_text(encoding="utf-8").splitlines()
    assert q_short_lines == [{"# LINUX_CLEANER_QUIET=1": "LINUX_CLEANER_QUIET=1"}.get(l, l) for l in tpl_lines], q_short_lines
    assert "Created " in r_q_short.stdout and "LINUX_CLEANER_QUIET=1" in r_q_short.stdout, r_q_short.stdout

    qd_min_home = root / "qd-min-home"
    qd_min_home.mkdir()
    r_qd_min = run_env([str(copied_cleaner), "--init-env", "--quiet", "--debug"], qd_min_home)
    assert r_qd_min.returncode == 0, r_qd_min
    assert (qd_min_home / ".config/linux-cleaner/env").read_text(encoding="utf-8").splitlines() == [
        "# staged share template", "LINUX_CLEANER_RISK=safe",
        "LINUX_CLEANER_QUIET=1", "LINUX_CLEANER_DEBUG=1",
    ]

    for amb_label, amb_qd in (
        ("truthy", {"LINUX_CLEANER_QUIET": "1", "LINUX_CLEANER_DEBUG": "1"}),
        ("yes", {"LINUX_CLEANER_QUIET": "yes", "LINUX_CLEANER_DEBUG": "TRUE"}),
    ):
        aqd_home = root / f"ambient-qd-{amb_label}"
        aqd_home.mkdir()
        r_aqd = run_env([cleaner_sh, "--init-env"], aqd_home, extra_env=amb_qd)
        assert r_aqd.returncode == 0, (amb_label, r_aqd)
        assert (aqd_home / ".config/linux-cleaner/env").read_bytes() == template_bytes, amb_label
        aqd_one_home = root / f"ambient-qd-one-{amb_label}"
        aqd_one_home.mkdir()
        r_aqd1 = run_env([cleaner_sh, "--init-env", "--debug"], aqd_one_home, extra_env=amb_qd)
        assert r_aqd1.returncode == 0, (amb_label, r_aqd1)
        aqd1_lines = (aqd_one_home / ".config/linux-cleaner/env").read_text(encoding="utf-8").splitlines()
        assert {"LINUX_CLEANER_DEBUG=1", "# LINUX_CLEANER_QUIET=1"} <= set(aqd1_lines), (amb_label, aqd1_lines)

    # 9h. --lock-wait and --skip-if-locked scaffold LINUX_CLEANER_LOCK_WAIT /
    #     LINUX_CLEANER_SKIP_IF_LOCKED=1 through the same writer, validate with
    #     is_valid_lock_wait, and ignore ambient mirrors.
    lock_home = root / "lock-home"
    lock_home.mkdir()
    r_lock = run_env(
        [cleaner_sh, "--init-env", "--trash", "--lock-wait", "60", "--skip-if-locked"],
        lock_home, xdg=other_xdg,
    )
    dest_lock = lock_home / ".config/linux-cleaner/env"
    assert r_lock.returncode == 0, r_lock
    assert not (other_xdg / "linux-cleaner/env").exists(), "should ignore XDG_CONFIG_HOME with lock flags"
    lock_lines = dest_lock.read_text(encoding="utf-8").splitlines()
    lock_map = {
        "# LINUX_CLEANER_TRASH=1": "LINUX_CLEANER_TRASH=1",
        "# LINUX_CLEANER_TRASH_KEEP_DAYS=30": "LINUX_CLEANER_TRASH_KEEP_DAYS=30",
        "# LINUX_CLEANER_LOCK_WAIT=30": "LINUX_CLEANER_LOCK_WAIT=60",
        "# LINUX_CLEANER_SKIP_IF_LOCKED=1": "LINUX_CLEANER_SKIP_IF_LOCKED=1",
    }
    assert all(k in tpl_lines for k in lock_map), "template lost a commented lock example"
    assert lock_lines == [lock_map.get(l, l) for l in tpl_lines], lock_lines
    for key in ("LINUX_CLEANER_TRASH", "LINUX_CLEANER_TRASH_KEEP_DAYS", "LINUX_CLEANER_LOCK_WAIT", "LINUX_CLEANER_SKIP_IF_LOCKED"):
        assert sum(1 for l in lock_lines if l.lstrip(" \t").startswith(key + "=")) == 1, (key, lock_lines)
    assert stat.S_IMODE(dest_lock.stat().st_mode) == 0o644, oct(dest_lock.stat().st_mode)
    for needle in ("Created ", "quarantine enabled", "LINUX_CLEANER_LOCK_WAIT=60", "LINUX_CLEANER_SKIP_IF_LOCKED=1", "cleaner --doctor"):
        assert needle in r_lock.stdout, (needle, r_lock.stdout)
    r_lock_doc = run_env(
        [cleaner_sh, "--doctor", "--json", "--config", str(doc_cfg)], lock_home,
        extra_env={"PATH": f"{doc_bin}:{test_dir}/bin:" + os.environ.get("PATH", "")},
    )
    assert r_lock_doc.returncode == 0, r_lock_doc
    assert json.loads(r_lock_doc.stdout)["daily_timer_plan"]["problems"] == [], r_lock_doc.stdout

    # Leading zeros normalize on --lock-wait, 0 is accepted, and minimal template appends missing keys.
    lock_min_home = root / "lock-min-home"
    lock_min_home.mkdir()
    r_lock_min = run_env(
        [str(copied_cleaner), "--init-env", "--lock-wait", "0060", "--skip-if-locked"],
        lock_min_home,
    )
    assert r_lock_min.returncode == 0, r_lock_min
    assert (lock_min_home / ".config/linux-cleaner/env").read_text(encoding="utf-8").splitlines() == [
        "# staged share template", "LINUX_CLEANER_RISK=safe",
        "LINUX_CLEANER_LOCK_WAIT=60", "LINUX_CLEANER_SKIP_IF_LOCKED=1",
    ]
    lock_zero_home = root / "lock-zero-home"
    lock_zero_home.mkdir()
    r_lock_zero = run_env([str(copied_cleaner), "--init-env", "--lock-wait", "000"], lock_zero_home)
    assert r_lock_zero.returncode == 0, r_lock_zero
    assert (lock_zero_home / ".config/linux-cleaner/env").read_text(encoding="utf-8").splitlines() == [
        "# staged share template", "LINUX_CLEANER_RISK=safe",
        "LINUX_CLEANER_LOCK_WAIT=0",
    ]

    # Invalid, negative, or out-of-range --lock-wait values fail closed before creating .config.
    bad_lock_home = root / "bad-lock-home"
    bad_lock_home.mkdir()
    for label, args in [
        ("bad lock-wait", ["--init-env", "--lock-wait", "30s"]),
        ("neg lock-wait", ["--init-env", "--lock-wait", "-1"]),
        ("overflow lock-wait", ["--init-env", "--lock-wait", "2147483648"]),
    ]:
        rbl = run_env([cleaner_sh] + args, bad_lock_home)
        assert rbl.returncode == 1 and "--lock-wait must be an integer from 0 to 2147483647 seconds" in rbl.stderr, (label, rbl)
        assert not (bad_lock_home / ".config").exists(), (label, "created .config")

    # Ambient mirrors for LOCK_WAIT and SKIP_IF_LOCKED (valid or invalid) never affect or fail --init-env.
    for amb_label, amb_lock in (
        ("valid", {"LINUX_CLEANER_LOCK_WAIT": "45", "LINUX_CLEANER_SKIP_IF_LOCKED": "1"}),
        ("invalid", {"LINUX_CLEANER_LOCK_WAIT": "bad", "LINUX_CLEANER_SKIP_IF_LOCKED": "yes"}),
    ):
        al_home = root / f"ambient-lock-{amb_label}"
        al_home.mkdir()
        r_al = run_env([cleaner_sh, "--init-env"], al_home, extra_env=amb_lock)
        assert r_al.returncode == 0, (amb_label, r_al)
        assert (al_home / ".config/linux-cleaner/env").read_bytes() == template_bytes, amb_label
        al_one_home = root / f"ambient-lock-one-{amb_label}"
        al_one_home.mkdir()
        r_al1 = run_env([cleaner_sh, "--init-env", "--skip-if-locked"], al_one_home, extra_env=amb_lock)
        assert r_al1.returncode == 0, (amb_label, r_al1)
        al1_lines = (al_one_home / ".config/linux-cleaner/env").read_text(encoding="utf-8").splitlines()
        assert {"LINUX_CLEANER_SKIP_IF_LOCKED=1", "# LINUX_CLEANER_LOCK_WAIT=30"} <= set(al1_lines), (amb_label, al1_lines)

    # 10. CLI -c/--config, -e/--exclude, --log, --log-max-size, and --log-format are refused
    #     with exit 1 and create nothing (instead of being silently dropped), while the same
    #     values arriving through LINUX_CLEANER_* mirrors do not fail or change the scaffold.
    for drop_label, drop_args in [
        ("-e", ["--init-env", "-e", "x"]),
        ("--exclude with --trash", ["--init-env", "--trash", "--exclude", "*.keep"]),
        ("-c", ["--init-env", "-c", "/dev/null"]),
        ("--config", ["--init-env", "--config", str(doc_cfg)]),
        ("--log bare", ["--init-env", "--log"]),
        ("--log path", ["--init-env", "--log", str(root / "op.log")]),
        ("--log-max-size", ["--init-env", "--log-max-size", "1M"]),
        ("--log + --log-max-size", ["--init-env", "--log", "--log-max-size", "1M"]),
        ("--log-format", ["--init-env", "--log-format", "json"]),
        ("--log + --log-format", ["--init-env", "--log", "--log-format", "json"]),
    ]:
        drop_home = root / f"drop-{abs(hash(drop_label))}"
        shutil.rmtree(drop_home, ignore_errors=True)
        drop_home.mkdir()
        r_drop = run_env([cleaner_sh] + drop_args, drop_home)
        assert r_drop.returncode == 1, (drop_label, r_drop)
        assert "cannot be combined with --init-env" in r_drop.stderr, (drop_label, r_drop.stderr)
        assert not (drop_home / ".config/linux-cleaner/env").exists(), (drop_label, "created env")
        assert not (drop_home / ".config").exists(), (drop_label, "created .config")

    mirror_cases = [
        ("LINUX_CLEANER_EXCLUDE", {"LINUX_CLEANER_EXCLUDE": "*.keep"}),
        ("LINUX_CLEANER_CONFIG", {"LINUX_CLEANER_CONFIG": "/dev/null"}),
        ("LINUX_CLEANER_LOCK_WAIT", {"LINUX_CLEANER_LOCK_WAIT": "5"}),
        ("LINUX_CLEANER_SKIP_IF_LOCKED", {"LINUX_CLEANER_SKIP_IF_LOCKED": "1"}),
        ("LINUX_CLEANER_LOG", {"LINUX_CLEANER_LOG": str(root / "amb-op.log")}),
        ("LINUX_CLEANER_LOG_MAX_SIZE", {"LINUX_CLEANER_LOG_MAX_SIZE": "1M"}),
        ("LINUX_CLEANER_LOG_FORMAT", {"LINUX_CLEANER_LOG_FORMAT": "json"}),
        ("all mirrors", {
            "LINUX_CLEANER_EXCLUDE": "x",
            "LINUX_CLEANER_CONFIG": "/dev/null",
            "LINUX_CLEANER_LOCK_WAIT": "5",
            "LINUX_CLEANER_LOG": "1",
            "LINUX_CLEANER_LOG_MAX_SIZE": "1M",
            "LINUX_CLEANER_LOG_FORMAT": "json",
        }),
    ]
    for m_idx, (m_label, m_env) in enumerate(mirror_cases):
        m_home = root / f"mirror-ok-{m_idx}"
        m_home.mkdir()
        r_m = run_env([cleaner_sh, "--init-env"], m_home, extra_env=m_env)
        assert r_m.returncode == 0, (m_label, r_m)
        assert (m_home / ".config/linux-cleaner/env").read_bytes() == template_bytes, m_label
finally:
    shutil.rmtree(root, ignore_errors=True)
INIT_ENV_PY
then
  echo -e "${GREEN}PASS: --init-env scaffolds 0644 timer env cleanly and enforces template, overwrite, symlink, and mode guards.${NC}"
else
  echo -e "${RED}FAIL: --init-env test suite failed.${NC}"
  exit 1
fi

echo -e "\n${BOLD}Test Case: List Targets Read-Only${NC}"
if run_test_case "List Targets" 0 "list_targets.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --list-targets; then
  if grep -q $'NPM Cache\tsafe\t' "$TEST_ENV_DIR/list_targets.log" \
     && grep -q $'Mock NPM cache' "$TEST_ENV_DIR/list_targets.log" \
     && ! grep -q 'Total potential space savings' "$TEST_ENV_DIR/list_targets.log" \
     && ! grep -q 'Analyzing targets' "$TEST_ENV_DIR/list_targets.log"; then
    echo -e "${GREEN}PASS: --list-targets prints configured targets without dry-run analysis.${NC}"
  else
    echo -e "${RED}FAIL: --list-targets output missing targets/description or ran analysis.${NC}"
    cat "$TEST_ENV_DIR/list_targets.log"
    exit 1
  fi
else
  exit 1
fi

echo -e "\n${BOLD}Test Case: List Targets JSON Output${NC}"
setup_mock_env
if run_test_case "List Targets JSON" 0 "list_targets_json.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --list-targets --json; then
  if python3 -m json.tool < "$TEST_ENV_DIR/list_targets_json.log" > "$TEST_ENV_DIR/list_targets_json_parsed.out" 2>"$TEST_ENV_DIR/list_targets_json_parse.err"; then
    if python3 - "$TEST_ENV_DIR/list_targets_json_parsed.out" << 'PY'
import json, sys
data = json.load(open(sys.argv[1]))
targets = data.get("targets", [])
names = [t.get("name") for t in targets]
assert "NPM Cache" in names
assert all("risk" in t and "path" in t for t in targets)
assert all("description" in t and "min_age_days" in t for t in targets)
assert all("check_processes" in t and "custom_action" in t for t in targets)
npm = next(t for t in targets if t.get("name") == "NPM Cache")
assert isinstance(npm.get("description"), str) and len(npm["description"]) > 0
assert isinstance(npm.get("min_age_days"), str)
assert npm.get("check_processes") == "node,npm"
assert npm.get("custom_action") == ""
assert npm.get("id") == "npm_cache"
import re
ids = [t.get("id") for t in targets]
assert all(isinstance(i, str) and re.fullmatch(r"[a-z0-9]+(_[a-z0-9]+)*", i) for i in ids), ids
assert len(set(ids)) == len(ids), ids
PY
    then
      echo -e "${GREEN}PASS: --list-targets --json emits valid JSON inventory.${NC}"
    else
      echo -e "${RED}FAIL: --list-targets JSON missing expected target fields.${NC}"
      cat "$TEST_ENV_DIR/list_targets_json_parsed.out"
      exit 1
    fi
  else
    echo -e "${RED}FAIL: --list-targets --json is not valid JSON.${NC}"
    cat "$TEST_ENV_DIR/list_targets_json_parse.err"
    cat "$TEST_ENV_DIR/list_targets_json.log"
    exit 1
  fi
else
  exit 1
fi

# Target ids: locale-safe ASCII slugs, unique per output with _2, _3 in config order.
echo -e "\n${BOLD}Test Case: Target Id Slugs In JSON${NC}"
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/id_a" "$MOCK_HOME/.cache/id_b" "$MOCK_HOME/.cache/id_c" "$MOCK_HOME/.cache/id_d"
printf 'payload\n' > "$MOCK_HOME/.cache/id_a/f"
printf '%s\n' \
  "safe|NPM Cache|\$HOME/.cache/id_a|Id fixture|0||" \
  "safe|Pip İIıi Cache|\$HOME/.cache/id_b|Id fixture|0||" \
  "safe|NPM Cache|\$HOME/.cache/id_c|Id fixture|0||" \
  "safe|npm-cache|\$HOME/.cache/id_d|Id fixture|0||" > "$TEST_ENV_DIR/target_ids.conf"
target_ids_locale=C.UTF-8
if grep -qiE '^tr_TR\.utf-?8$' < <(locale -a 2>/dev/null); then
  target_ids_locale=tr_TR.UTF-8
fi
target_ids_ok=true
for target_ids_mode in --list-targets --dry-run; do
  target_ids_ec=0
  LC_ALL="$target_ids_locale" PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
    --config "$TEST_ENV_DIR/target_ids.conf" "$target_ids_mode" --json \
    < /dev/null > "$TEST_ENV_DIR/target_ids.json" 2> "$TEST_ENV_DIR/target_ids.err" || target_ids_ec=$?
  if [[ "$target_ids_ec" -ne 0 ]] || ! python3 - "$TEST_ENV_DIR/target_ids.json" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as fh:
    d = json.load(fh)
pairs = [(t["name"], t["id"]) for t in d["targets"]]
assert pairs == [
    ("NPM Cache", "npm_cache"),
    ("Pip İIıi Cache", "pip_i_i_cache"),
    ("NPM Cache", "npm_cache_2"),
    ("npm-cache", "npm_cache_3"),
], pairs
PY
  then
    echo -e "${RED}FAIL: $target_ids_mode --json target ids wrong under LC_ALL=$target_ids_locale (ec=$target_ids_ec).${NC}"
    cat "$TEST_ENV_DIR/target_ids.json" "$TEST_ENV_DIR/target_ids.err"
    target_ids_ok=false
  fi
done
[[ "$target_ids_ok" == true ]] || exit 1
echo -e "${GREEN}PASS: --list-targets and --dry-run JSON emit unique locale-safe target ids.${NC}"

# Inventory NAME Selection: share cleanup matching without disk or process analysis.
setup_mock_env
python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'INVENTORY_PY'
import hashlib, json, os, pathlib, stat, subprocess, sys
cleaner, test_dir = sys.argv[1:]
root = pathlib.Path(test_dir) / "name-inventory"
home = root / "home"
(home / "cache").mkdir(parents=True)
(home / "cache/payload").write_text("keep cache data\n")
for child in ("a", "b"):
    (home / "builds" / child).mkdir(parents=True)
state = home / "state/linux-cleaner"
state.mkdir(parents=True)
(state / "last-report.txt").write_text("keep saved report\n")
session = home / ".cache/linux-cleaner/quarantine/2020-01-01_00-00-00"
session.mkdir(parents=True)
(session / "quarantine.meta").write_text("keep metadata\n")
(session / "payload").write_text("keep recovery data\n")
config = root / "inventory.conf"
config.write_text("""safe|NPM Cache|$HOME/cache|npm|0|node|action:uv_cache_prune
medium|npm Lower|$HOME/cache|lower case|0|node|
danger|Yarn Cache|$HOME/cache|yarn|0|node|
medium|Literal[*?] Cache|$HOME/cache|literal patterns|0||
safe|Literalabc Cache|$HOME/cache|ordinary letters|0||
safe|Wild Builds|$HOME/builds/*|wildcard inventory|0||
protect|$HOME/cache
""")
bindir = root / "bin"
bindir.mkdir()
trace = root / "forbidden-calls"
for command in ("du", "pgrep", "df", "sudo", "rm", "mv", "flock", "uv", "pnpm", "hf", "paccache", "pacman"):
    stub = bindir / command
    stub.write_text('#!/bin/sh\nprintf "%s\\n" "$0" >> "$INVENTORY_TRACE"\nexit 99\n')
    stub.chmod(0o755)
env = {key: value for key, value in os.environ.items()
       if not key.startswith(("LINUX_CLEANER_", "XDG_"))}
env.update(HOME=str(home), XDG_STATE_HOME=str(home / "state"),
           PATH=str(bindir) + ":" + env["PATH"], NO_COLOR="1", INVENTORY_TRACE=str(trace))
def snapshot():
    return {str(path.relative_to(home)): (stat.S_IMODE(path.stat().st_mode),
            hashlib.sha256(path.read_bytes()).hexdigest() if path.is_file() else None)
            for path in home.rglob("*")}
before = snapshot()
all_names = ["NPM Cache", "npm Lower", "Yarn Cache", "Literal[*?] Cache", "Literalabc Cache", "Wild Builds", "Wild Builds"]
cases = [
    ("include", ["--only-target", "NPM"], {}, ["NPM Cache"], None),
    ("comma spaces", ["--only-target", " NPM , Yarn "], {}, ["NPM Cache", "Yarn Cache"], None),
    ("exclude comma", ["--exclude-target", " NPM , Yarn "], {}, [n for n in all_names if n not in ("NPM Cache", "Yarn Cache")], None),
    ("exclusion wins", ["--only-target", "NPM,Yarn", "--exclude-target", "Yarn"], {}, ["NPM Cache"], None),
    ("case", ["--only-target", "npm"], {}, ["npm Lower"], None),
    ("literal", ["--only-target", "[*?]"], {}, ["Literal[*?] Cache"], None),
    ("wildcard", ["--only-target", "Wild"], {}, ["Wild Builds", "Wild Builds"], None),
    ("no match", ["--only-target", "absent"], {}, [], "No config target NAME matches"),
    ("priority", ["--only-target", "absent", "--exclude-target", "Cache"], {}, [], "No config target NAME matches"),
    ("all excluded", ["--only-target", "NPM", "--exclude-target", "NPM"], {}, [], "left no config targets"),
    ("empty include", ["--only-target", "NPM,,Yarn"], {}, [], "empty pattern"),
    ("empty exclude", ["--exclude-target", "NPM,"], {}, [], "empty pattern"),
    ("environment", [], {"LINUX_CLEANER_ONLY_TARGET": "NPM,Yarn", "LINUX_CLEANER_EXCLUDE_TARGET": "Yarn"}, ["NPM Cache"], None),
    ("CLI overrides", ["--only-target", "Yarn", "--exclude-target", "NPM"], {"LINUX_CLEANER_ONLY_TARGET": "NPM", "LINUX_CLEANER_EXCLUDE_TARGET": "Yarn"}, ["Yarn Cache"], None),
]
# Commas are the only separators; LF is either trimmed field whitespace or a
# literal internal character, never a reason to discard the rest of the value.
for route in ("CLI", "environment"):
    for flag in ("only", "exclude"):
        for label, value, expected, error in (
            ("comma whitespace", "NPM,\nYarn", ["NPM Cache", "Yarn Cache"] if flag == "only" else [], None if flag == "only" else "left no config targets"),
            ("internal literal", "NPM\nYarn", [] if flag == "only" else ["NPM Cache"], "No config target NAME matches" if flag == "only" else None),
            ("later fields", "absent,\nNPM,Yarn", ["NPM Cache", "Yarn Cache"] if flag == "only" else [], None if flag == "only" else "left no config targets"),
            ("leading empty", ",\nNPM", [], "empty pattern"),
            ("hidden consecutive empty", "NPM,\n,Yarn", [], "empty pattern"),
            ("hidden trailing empty", "NPM,\nYarn,", [], "empty pattern"),
            ("hidden whitespace empty", "NPM,\n", [], "empty pattern"),
        ):
            args, overrides = [], {}
            if flag == "exclude":
                args = ["--only-target", "NPM" if label == "internal literal" else "NPM,Yarn"]
            if route == "CLI":
                args += ["--" + flag + "-target", value]
            else:
                overrides["LINUX_CLEANER_" + flag.upper() + "_TARGET"] = value
            cases.append(("LF " + route + " " + flag + " " + label, args, overrides, expected, error))
cases.append(("LF CLI overrides complete environment", ["--only-target", "NPM,\nYarn", "--exclude-target", "Yarn"],
              {"LINUX_CLEANER_ONLY_TARGET": "NPM\nYarn", "LINUX_CLEANER_EXCLUDE_TARGET": "NPM,\nYarn"}, ["NPM Cache"], None))
for fmt in ("human", "json"):
    for label, args, overrides, expected, error in cases:
        if label.startswith("LF "):
            print("Test Case: Inventory NAME Selection (" + fmt + " " + label + ")", flush=True)
        result = subprocess.run([cleaner, "--config", str(config), "--list-targets"] + args
                                + (["--json"] if fmt == "json" else []),
                                env=env | overrides, capture_output=True, text=True)
        assert result.returncode == (1 if error else 0), (fmt, label, result)
        if error:
            assert error in result.stderr, (fmt, label, result)
            if fmt == "json":
                assert result.stdout == "", (label, result.stdout)
        else:
            rows = json.loads(result.stdout)["targets"] if fmt == "json" else [
                dict(zip(("name", "risk", "path", "description"), line.split("\t")))
                for line in result.stdout.splitlines() if "\t" in line]
            assert sorted(row["name"] for row in rows) == sorted(expected), (fmt, label, rows)
            if label == "wildcard":
                assert {row["path"] for row in rows} == {str(home / "builds/a"), str(home / "builds/b")}, rows
        print("PASS: Inventory NAME Selection (" + fmt + " " + label + ")")
    config.write_text(config.read_text() + "safe|Filtered Invalid|$HOME/cache|bad age|invalid||\n")
    result = subprocess.run([cleaner, "--config", str(config), "--list-targets", "--only-target", "NPM"]
                            + (["--json"] if fmt == "json" else []), env=env, capture_output=True, text=True)
    assert result.returncode == 1 and "invalid MIN_AGE_DAYS" in result.stderr, result
    assert result.stdout == "", result
    config.write_text(config.read_text().split("safe|Filtered Invalid|")[0])
    print("PASS: Inventory NAME Selection (" + fmt + " raw validation)")
assert not trace.exists(), trace.read_text() if trace.exists() else ""
assert snapshot() == before, "inventory changed cache, quarantine, report, lock, or permissions"
print("PASS: Inventory NAME Selection leaves data unchanged without analysis or mutation commands")
# These selected targets are protected, so dry-run parity needs no sizing,
# process, action, privilege, or mutation probes either.
for label, args, overrides, expected, error in (
    ("comma whitespace", ["--only-target", "NPM,\nYarn"], {}, ["NPM Cache", "Yarn Cache"], None),
    ("internal exclusion", ["--only-target", "NPM", "--exclude-target", "NPM\nYarn"], {}, ["NPM Cache"], None),
    ("later fields", ["--only-target", "absent,\nNPM,Yarn"], {}, ["NPM Cache", "Yarn Cache"], None),
    ("environment composition", [], {"LINUX_CLEANER_ONLY_TARGET": "NPM,\nYarn", "LINUX_CLEANER_EXCLUDE_TARGET": "Yarn"}, ["NPM Cache"], None),
    ("hidden empty", ["--only-target", "NPM,\n,Yarn"], {}, [], "empty pattern"),
):
    print("Test Case: NAME LF Dry Run " + label, flush=True)
    result = subprocess.run([cleaner, "--config", str(config), "--dry-run", "--json", "--risk", "danger"] + args,
                            env=env | overrides, capture_output=True, text=True)
    assert result.returncode == (1 if error else 0), (label, result)
    if error:
        assert error in result.stderr and result.stdout == "", (label, result)
    else:
        targets = json.loads(result.stdout)["targets"]
        assert [t["name"] for t in targets] == expected and all(t["status"] == "protected" for t in targets), (label, targets)
    assert snapshot() == before and not trace.exists(), "preview changed state or probed analysis/mutation tools"
    print("PASS: NAME LF Dry Run " + label, flush=True)
INVENTORY_PY

# trim must preserve values that bash echo treats as options across config and
# both NAME filter interfaces.
echo "Test Case: NAME Trim Echo Options"
python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'TRIM_OPTIONS_PY'
import json, os, pathlib, subprocess, sys
cleaner, test_dir = sys.argv[1:]
root = pathlib.Path(test_dir) / "trim-options"
root.mkdir()
home = root / "home"
(home / "cache").mkdir(parents=True)
(home / "cache/payload").write_text("keep fixture payload\n")
before = {str(path.relative_to(home)): path.read_bytes() if path.is_file() else None
          for path in home.rglob("*")}
config = root / "trim-options.conf"
config.write_text(r"""safe|-n|$HOME/cache|-n|0||
safe|-e|$HOME/cache|-e|0||
safe|-E|$HOME/cache|100% backslash\path|0||
safe|-ne|$HOME/cache|-ne|0||
protect|$HOME/cache
""")
env = {key: value for key, value in os.environ.items()
       if not key.startswith(("LINUX_CLEANER_", "XDG_"))}
env.update(HOME=str(home), NO_COLOR="1")
def run(args, overrides=None):
    return subprocess.run([cleaner, "--config", str(config)] + args,
                          env=env | (overrides or {}), capture_output=True, text=True)
def names(result):
    assert result.returncode == 0, result
    return json.loads(result.stdout)["targets"]
for args, overrides, expected in (
    (["--list-targets", "--json", "--only-target", "-n"], {}, ["-n", "-ne"]),
    (["--list-targets", "--json", "--only-target", " \t-n \n"], {}, ["-n", "-ne"]),
    (["--list-targets", "--json"], {"LINUX_CLEANER_ONLY_TARGET": "-E"}, ["-E"]),
    (["--list-targets", "--json", "--exclude-target", "-e"], {}, ["-n", "-E", "-ne"]),
    (["--list-targets", "--json"], {"LINUX_CLEANER_EXCLUDE_TARGET": "-ne"}, ["-n", "-e", "-E"]),
):
    rows = names(run(args, overrides))
    assert [row["name"] for row in rows] == expected, (args, overrides, rows)
rows = names(run(["--list-targets", "--json"]))
assert [(row["name"], row["description"]) for row in rows] == [
    ("-n", "-n"), ("-e", "-e"), ("-E", r"100% backslash\path"), ("-ne", "-ne")], rows
check = run(["--check-config"])
assert check.returncode == 0, check
empty = run(["--list-targets", "--json", "--only-target", ",-n"])
assert empty.returncode == 1 and "empty pattern" in empty.stderr and empty.stdout == "", empty
preview = run(["--dry-run", "--json", "--risk", "danger", "--only-target", "-n"])
preview_rows = json.loads(preview.stdout)["targets"]
assert preview.returncode == 0 and [row["name"] for row in preview_rows] == ["-n", "-ne"], preview
assert all(row["status"] == "protected" for row in preview_rows), preview_rows
assert {str(path.relative_to(home)): path.read_bytes() if path.is_file() else None
        for path in home.rglob("*")} == before
print("PASS: NAME Trim Echo Options")
TRIM_OPTIONS_PY

# Positive PATH scope narrows shared wildcard NAMEs without widening side effects.
setup_mock_env
python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'ONLY_PATH_PY'
import hashlib, json, os, pathlib, shutil, stat, subprocess, sys, tempfile, time
cleaner, test_dir = sys.argv[1:]
with tempfile.TemporaryDirectory(prefix="cleaner-only-path-", dir="/tmp") as directory:
    root = pathlib.Path(directory)
    home = root / "home"
    projects = home / "projects"
    alpha = projects / "alpha [*?] space"
    beta = projects / "beta"
    sibling = projects / "alpha [*?] space-sibling"
    for project in (alpha, beta, sibling):
        for leaf, files in (("build", ("CMakeCache.txt", "object.o")), ("logs", ("keep.log", "old.log"))):
            target = project / leaf
            target.mkdir(parents=True)
            for name in files:
                (target / name).write_text("keep fixture payload\n")
    for leaf in ("plain/cache", "plain/blocked", "plain/protected", "plain/aged", "medium/cache",
                 "fail-resolution", "no-targets", "lf-real", "lf-real\n"):
        target = home / leaf
        target.mkdir(parents=True)
        (target / "payload").write_text("keep " + leaf + "\n")
    (home / "plain/aged/old").write_text("old payload\n")
    os.utime(home / "plain/aged/old", (time.time() - 30 * 86400,) * 2)
    (home / "exact-file").write_text("exact file payload\n")
    outside = root / "outside/build"
    outside.mkdir(parents=True)
    (outside / "payload").write_text("outside payload\n")
    for link, target in ((home / "scope-alias", alpha), (home / "in-alias", alpha),
                         (home / "plain/out-alias", outside.parent),
                         (home / "link-target", home / "plain/cache"),
                         (home / "lf-alias", home / "lf-real\n")):
        link.symlink_to(target, target_is_directory=True)
    state = home / "state/linux-cleaner"
    state.mkdir(parents=True)
    (state / "last-report.txt").write_text("keep prior report\n")
    session = home / ".cache/linux-cleaner/quarantine/2099-01-01_00-00-00"
    session.mkdir(parents=True)
    (session / "quarantine.meta").write_text("keep metadata\n")
    (session / "payload").write_text("keep quarantine payload\n")
    config = root / "scope.conf"
    rows = [
        "safe|Shared Builds|$HOME/projects/*/build*|build outputs|0||filter:cxx_build",
        "safe|Shared Logs|$HOME/projects/*/logs|logs|0||exclude:keep*",
        "safe|Ancestor|$HOME/projects|ancestor must not match a child scope|0||",
        "safe|Alias In|$HOME/in-alias/build|physical inside alias|0||",
        "safe|Alias Out|$HOME/plain/out-alias/build|physical outside alias|0||",
        "safe|Literal File|$HOME/exact-file|ordinary file|0||",
        "safe|Plain Cache|$HOME/plain/cache|ordinary directory|0||",
        "safe|Blocked Cache|$HOME/plain/blocked|process guard|0|scope_blocked|",
        "safe|Protected Cache|$HOME/plain/protected|protected directory|0||",
        "safe|Aged Cache|$HOME/plain/aged|age guard|7||",
        "medium|Medium Cache|$HOME/medium/cache|risk guard|0||",
        "safe|Shared Action|$HOME/projects/*/build*|external effects excluded|0||action:uv_cache_prune",
        "safe|Missing|$HOME/missing|unresolved candidate|0||",
        "safe|Failed Resolution|$HOME/fail-resolution|failed resolver|0||",
        "safe|LF Alias|$HOME/lf-alias|physical LF must not truncate|0||",
        "safe|Symlink Target|$HOME/link-target|symlink guard|0||",
        "protect|$HOME/plain/protected",
    ]
    def write_config(selected=rows):
        config.write_text("\n".join(selected) + "\n")
    write_config()
    bindir, invbin = root / "bin", root / "inventory-bin"
    bindir.mkdir()
    invbin.mkdir()
    trace = root / "forbidden-calls"
    forbidden = '#!/bin/sh\nprintf "%s\\n" "$0" >> "$SCOPE_TRACE"\nexit 99\n'
    for command in ("uv", "pnpm", "hf", "paccache", "pacman", "apt-get", "dnf", "zypper", "apk"):
        (bindir / command).write_text(forbidden)
    for command in ("du", "pgrep", "df", "sudo", "rm", "mv", "flock"):
        (invbin / command).write_text(forbidden)
    (bindir / "pgrep").write_text('#!/bin/sh\n[ "$2" = scope_blocked ] || [ "$3" = scope_blocked ]\n')
    realpath = shutil.which("realpath")
    (bindir / "realpath").write_text('#!/bin/bash\nif [[ "$1" == -e && "${!#}" == "${SCOPE_FAIL_RESOLVE:-}" ]]; then exit 23; fi\nexec "' + realpath + '" "$@"\n')
    for path in list(bindir.iterdir()) + list(invbin.iterdir()):
        path.chmod(0o755)
    env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
    env.update(HOME=str(home), XDG_STATE_HOME=str(home / "state"), NO_COLOR="1", SCOPE_TRACE=str(trace))
    env["PATH"] = str(bindir) + ":" + env["PATH"]
    def run(label, args, error=None, inventory=False, overrides=None):
        print("Test Case: Only Path " + label, flush=True)
        current = env | (overrides or {})
        if inventory:
            current["PATH"] = str(invbin) + ":" + current["PATH"]
        result = subprocess.run([cleaner, "--config", str(config)] + args, env=current,
                                capture_output=True, text=True, timeout=20)
        assert result.returncode == (1 if error else 0), (label, result)
        if error:
            assert error in result.stderr, (label, result)
            if "--json" in args:
                assert result.stdout == "", (label, result)
        print("PASS: Only Path " + label, flush=True)
        return result
    def snapshot():
        return {str(p.relative_to(home)): (stat.S_IMODE(p.lstat().st_mode),
                os.readlink(p) if p.is_symlink() else hashlib.sha256(p.read_bytes()).hexdigest() if p.is_file() else None)
                for p in home.rglob("*")}
    before = snapshot()
    selected = [str(alpha / "build"), str(alpha / "logs"), "$HOME/in-alias/build"]
    plain = ["$HOME/plain/cache", "$HOME/plain/blocked", "$HOME/plain/protected", "$HOME/plain/aged", "$HOME/link-target"]
    resolved = [str(p / leaf) for leaf in ("build", "logs") for p in (alpha, beta, sibling)] + [
        "$HOME/projects", "$HOME/in-alias/build", "$HOME/plain/out-alias/build", "$HOME/exact-file",
        "$HOME/plain/cache", "$HOME/plain/blocked", "$HOME/plain/protected", "$HOME/plain/aged",
        "$HOME/medium/cache", "$HOME/fail-resolution", "$HOME/link-target"]
    cases = [
        ("literal metacharacters and boundaries", ["--only-path", str(alpha)], selected, None, {}),
        ("trailing slash", ["--only-path", str(alpha) + "/"], selected, None, {}),
        ("scope alias", ["--only-path", str(home / "scope-alias")], selected, None, {}),
        ("exact directory", ["--only-path", str(home / "plain/cache")], ["$HOME/plain/cache", "$HOME/link-target"], None, {}),
        ("exact file", ["--only-path", str(home / "exact-file")], ["$HOME/exact-file"], None, {}),
        ("root", ["--only-path", "/"], resolved, None, {}),
        ("outside alias", ["--only-path", str(home / "plain")], plain, None, {}),
        ("NAME composition", ["--only-path", str(alpha), "--only-target", "Shared", "--exclude-target", "Logs,Action"], [str(alpha / "build")], None, {}),
        ("NAME error priority", ["--only-path", str(alpha), "--only-target", "absent"], [], "No config target NAME matches", {}),
        ("exclusion error priority", ["--only-path", str(alpha), "--only-target", "Shared", "--exclude-target", "Shared"], [], "left no config targets", {}),
        ("actions ineligible", ["--only-path", str(alpha), "--only-target", "Action"], [], "No eligible config target", {}),
        ("empty scope selection", ["--only-path", str(home / "no-targets")], [], "No eligible config target", {}),
        ("failed candidate resolution", ["--only-path", str(home), "--only-target", "Failed Resolution"], [], "No eligible config target", {"SCOPE_FAIL_RESOLVE": str(home / "fail-resolution")}),
        ("all risk levels", ["--only-path", str(home / "medium")], ["$HOME/medium/cache"], None, {}),
        ("last occurrence wins", ["--only-path", str(beta), "--only-path", str(alpha)], selected, None, {}),
        ("environment scope", [], selected, None, {"LINUX_CLEANER_ONLY_PATH": str(alpha)}),
        ("environment NAME composition", ["--only-target", "Shared", "--exclude-target", "Logs,Action"],
         [str(alpha / "build")], None, {"LINUX_CLEANER_ONLY_PATH": str(alpha)}),
        ("environment NAME error priority", ["--only-target", "absent"], [], "No config target NAME matches",
         {"LINUX_CLEANER_ONLY_PATH": str(alpha)}),
        ("CLI overrides environment", ["--only-path", str(alpha)], selected, None, {"LINUX_CLEANER_ONLY_PATH": str(beta)}),
        ("CLI overrides relative environment", ["--only-path", str(alpha)], selected, None, {"LINUX_CLEANER_ONLY_PATH": "projects"}),
        ("CLI overrides LF environment", ["--only-path", str(alpha)], selected, None, {"LINUX_CLEANER_ONLY_PATH": str(beta) + "\n"}),
    ]
    for fmt in ("human", "json"):
        for label, args, expected, error, overrides in cases:
            result = run(fmt + " " + label, ["--list-targets"] + args + (["--json"] if fmt == "json" else []),
                         error, inventory=True, overrides=overrides)
            if not error:
                paths = [r["path"] for r in json.loads(result.stdout)["targets"]] if fmt == "json" else [
                    line.split("\t")[2] for line in result.stdout.splitlines() if "\t" in line]
                assert sorted(paths) == sorted(expected), (fmt, label, paths, expected)
    for label, args, error, overrides in [
        ("missing argument", ["--only-path"], "literal absolute path", {}),
        ("empty argument", ["--only-path", ""], "literal absolute path", {}),
        ("relative argument", ["--only-path", "projects"], "literal absolute path", {}),
        ("LF argument", ["--only-path", str(home) + "\n"], "literal absolute path", {}),
        ("missing scope", ["--only-path", str(home / "missing-scope")], "must resolve", {}),
        ("LF scope alias", ["--only-path", str(home / "lf-alias")], "must resolve", {}),
        ("failed scope resolution", ["--only-path", str(alpha), "--clean", "--force"], "must resolve", {"SCOPE_FAIL_RESOLVE": str(alpha)}),
        ("relative environment", [], "literal absolute path", {"LINUX_CLEANER_ONLY_PATH": "projects"}),
        ("literal environment placeholder", [], "literal absolute path", {"LINUX_CLEANER_ONLY_PATH": "$HOME/projects"}),
        ("LF environment", [], "literal absolute path", {"LINUX_CLEANER_ONLY_PATH": str(alpha) + "\n"}),
        ("missing environment scope", [], "must resolve", {"LINUX_CLEANER_ONLY_PATH": str(home / "missing-scope")}),
        ("LF environment alias", [], "must resolve", {"LINUX_CLEANER_ONLY_PATH": str(home / "lf-alias")}),
        ("invalid CLI with valid environment", ["--only-path", "relative", "--only-path", str(alpha)], "literal absolute path",
         {"LINUX_CLEANER_ONLY_PATH": str(alpha)}),
    ]:
        run(label, args, error, inventory=True, overrides=overrides)
    for partner in (["--restore", "latest"], ["--purge-sessions", "all"], ["--list-sessions"],
                    ["--check-config"], ["--report"], ["--init-config"], ["--trash-keep-days", "0"]):
        run("mutex " + partner[0], ["--only-path", str(alpha)] + partner, "--only-path applies only", inventory=True)
        run("environment mutex " + partner[0], partner, "--only-path applies only", inventory=True,
            overrides={"LINUX_CLEANER_ONLY_PATH": str(alpha)})
    run("inherited retention mutex", ["--only-path", str(alpha)], "--only-path applies only", inventory=True,
        overrides={"LINUX_CLEANER_TRASH_KEEP_DAYS": "7"})
    run("environment retention mutex", [], "--only-path applies only", inventory=True,
        overrides={"LINUX_CLEANER_ONLY_PATH": str(alpha), "LINUX_CLEANER_TRASH_KEEP_DAYS": "7"})
    write_config(rows + ["safe|Excluded Invalid|$HOME/missing|invalid age|invalid||"])
    run("raw validation first", ["--only-path", str(home / "missing-scope"), "--only-target", "Shared", "--list-targets", "--json"],
        "invalid MIN_AGE_DAYS", inventory=True)
    run("environment raw validation first", ["--list-targets", "--json"], "invalid MIN_AGE_DAYS", inventory=True,
        overrides={"LINUX_CLEANER_ONLY_PATH": str(home / "missing-scope")})
    write_config()
    for label, overrides in (("unset environment", {}), ("empty environment", {"LINUX_CLEANER_ONLY_PATH": ""})):
        unscoped = run(label, ["--list-targets", "--json"], inventory=True, overrides=overrides)
        assert {"Shared Action", "Missing", "LF Alias"} <= {r["name"] for r in json.loads(unscoped.stdout)["targets"]}
    assert snapshot() == before and not trace.exists(), "inventory changed state or probed analysis/mutation tools"
    preview = run("dry-run parity", ["--only-path", str(alpha), "--only-target", "Shared", "--json"])
    assert [r["path"] for r in json.loads(preview.stdout)["targets"]] == [str(alpha / "build"), str(alpha / "logs")]
    env_preview = run("environment dry-run parity", ["--only-target", "Shared", "--json"],
                      overrides={"LINUX_CLEANER_ONLY_PATH": str(alpha)})
    assert json.loads(env_preview.stdout)["targets"] == json.loads(preview.stdout)["targets"]
    assert snapshot() == before and not trace.exists(), "preview changed fixture state or called an external action"
    risk = run("risk ceiling keeps selection valid", ["--only-path", str(home / "medium"), "--json"])
    assert json.loads(risk.stdout)["targets"] == []
    for name, target, status in [("Blocked", "plain/blocked", "blocked"), ("Protected", "plain/protected", "protected"),
                                 ("Symlink", "plain/cache", "symlink")]:
        result = run(name + " guard", ["--only-path", str(home / target), "--only-target", name, "--json"])
        assert [r["status"] for r in json.loads(result.stdout)["targets"]] == [status], result
    write_config([rows[14]])
    run("LF candidate cannot delete sibling", ["--only-path", str(home), "--clean", "--force"], "No eligible config target")
    assert (home / "lf-real/payload").read_text() == "keep lf-real\n"
    assert (home / "lf-real\n/payload").read_text() == "keep lf-real\n\n"
    write_config()
    run("clean one shared-NAME project", ["--only-path", str(alpha), "--only-target", "Shared", "--clean", "--force"])
    assert not (alpha / "build").exists() and not (alpha / "logs/old.log").exists()
    assert (alpha / "logs/keep.log").is_file()
    for project in (beta, sibling):
        assert (project / "build/object.o").is_file() and (project / "logs/old.log").is_file(), project
    assert (outside / "payload").read_text() == "outside payload\n" and not trace.exists()
    run("environment clean one shared-NAME project", ["--only-target", "Shared", "--clean", "--force"],
        overrides={"LINUX_CLEANER_ONLY_PATH": str(beta)})
    assert not (beta / "build").exists() and not (beta / "logs/old.log").exists()
    assert (beta / "logs/keep.log").is_file() and (alpha / "logs/keep.log").is_file()
    assert (sibling / "build/object.o").is_file() and (sibling / "logs/old.log").is_file()
    assert (outside / "payload").read_text() == "outside payload\n" and not trace.exists()
    run("age guard cleanup", ["--only-path", str(home / "plain/aged"), "--clean", "--force"])
    assert not (home / "plain/aged/old").exists() and (home / "plain/aged/payload").is_file()
ONLY_PATH_PY

echo -e "\n${BOLD}Test Case: Exclude Path Wildcard Dry Run JSON${NC}"
setup_mock_env
mkdir -p "$MOCK_HOME/proj_a/build" "$MOCK_HOME/proj_b/build" "$MOCK_HOME/proj_ab/build"
echo "obj_a" > "$MOCK_HOME/proj_a/build/a.o"
echo "obj_b" > "$MOCK_HOME/proj_b/build/b.o"
echo "obj_ab" > "$MOCK_HOME/proj_ab/build/ab.o"
cat > "$TEST_ENV_DIR/exclude_path.conf" <<'EOF'
safe|C++ Build Dirs|$HOME/**/build*|Wildcard build directories|0||
safe|Action In Excluded|$HOME/proj_a/build|Action under excluded path|0||action:uv_cache_prune
safe|Missing Target|$HOME/never_created|Missing target is never excluded|0||
EOF
if run_test_case "Exclude Path Wildcard Dry Run JSON" 0 "exclude_path_json.log" \
     --config "$TEST_ENV_DIR/exclude_path.conf" --exclude-path "$MOCK_HOME/proj_a" --dry-run --json \
   && run_test_case "Exclude Path List Targets" 0 "exclude_path_list.log" \
     --config "$TEST_ENV_DIR/exclude_path.conf" --exclude-path "$MOCK_HOME/proj_a" --list-targets \
   && run_test_case "Exclude Path List Targets JSON" 0 "exclude_path_list_json.log" \
     --config "$TEST_ENV_DIR/exclude_path.conf" --exclude-path "$MOCK_HOME/proj_a" --list-targets --json; then
  if python3 - "$TEST_ENV_DIR/exclude_path_json.log" "$TEST_ENV_DIR/exclude_path_list.log" "$TEST_ENV_DIR/exclude_path_list_json.log" "$MOCK_HOME" <<'PY'
import json, sys
dry_log, list_log, list_json_log, home = sys.argv[1:]
dry = json.load(open(dry_log))
dry_paths = [t["path"] for t in dry["targets"]]
assert f"{home}/proj_a/build" not in dry_paths, dry_paths
assert f"{home}/proj_b/build" in dry_paths, dry_paths
assert f"{home}/proj_ab/build" in dry_paths, dry_paths
assert f"{home}/never_created" in dry_paths, dry_paths
list_text = open(list_log).read()
assert f"{home}/proj_a/build" not in list_text, list_text
assert f"{home}/proj_b/build" in list_text and f"{home}/proj_ab/build" in list_text, list_text
assert "$HOME/never_created" in list_text, list_text
lt = json.load(open(list_json_log))
lt_paths = [t["path"] for t in lt["targets"]]
assert f"{home}/proj_a/build" not in lt_paths, lt_paths
assert f"{home}/proj_b/build" in lt_paths and f"{home}/proj_ab/build" in lt_paths, lt_paths
assert "$HOME/never_created" in lt_paths, lt_paths
PY
  then
    echo -e "${GREEN}PASS: --exclude-path omits targets at/below the path in --dry-run --json and --list-targets while keeping other matches and missing targets.${NC}"
  else
    echo -e "${RED}FAIL: --exclude-path did not filter expected targets in --dry-run --json or --list-targets.${NC}"
    cat "$TEST_ENV_DIR/exclude_path_json.log"
    exit 1
  fi
else
  exit 1
fi

echo -e "\n${BOLD}Test Case: Exclude Path Wildcard Force Cleanup${NC}"
if run_test_case "Exclude Path Wildcard Force Cleanup" 0 "exclude_path_force.log" \
     --config "$TEST_ENV_DIR/exclude_path.conf" --exclude-path "$MOCK_HOME/proj_a" --force; then
  if [[ -f "$MOCK_HOME/proj_a/build/a.o" && ! -d "$MOCK_HOME/proj_b/build" && ! -d "$MOCK_HOME/proj_ab/build" ]]; then
    echo -e "${GREEN}PASS: --exclude-path leaves excluded wildcard match intact under --force while cleaning other matches.${NC}"
  else
    echo -e "${RED}FAIL: --exclude-path --force did not preserve only the excluded path.${NC}"
    cat "$TEST_ENV_DIR/exclude_path_force.log"
    exit 1
  fi
else
  exit 1
fi

echo -e "\n${BOLD}Test Case: Exclude Path Env Mirror${NC}"
mkdir -p "$MOCK_HOME/proj_a/build" "$MOCK_HOME/proj_b/build"
echo "obj_a" > "$MOCK_HOME/proj_a/build/a.o"
echo "obj_b" > "$MOCK_HOME/proj_b/build/b.o"
if LINUX_CLEANER_EXCLUDE_PATH="$MOCK_HOME/proj_a" \
     run_test_case "Exclude Path Env Mirror" 0 "exclude_path_env.log" \
     --config "$TEST_ENV_DIR/exclude_path.conf" --dry-run --json \
   && LINUX_CLEANER_EXCLUDE_PATH="$MOCK_HOME/proj_a" \
     run_test_case "Exclude Path CLI Override Exposes Overlap" 1 "exclude_path_overlap.log" \
     --config "$TEST_ENV_DIR/exclude_path.conf" --exclude-path "$MOCK_HOME/proj_b" --force \
   && grep -q 'overlapping cleanup rows' "$TEST_ENV_DIR/exclude_path_overlap.log" \
   && [[ -f "$MOCK_HOME/proj_a/build/a.o" ]] \
   && LINUX_CLEANER_EXCLUDE_PATH="$MOCK_HOME/proj_a" \
     run_test_case "Exclude Path CLI Overrides Env" 0 "exclude_path_cli_override.log" \
     --config "$TEST_ENV_DIR/exclude_path.conf" --exclude-path "$MOCK_HOME/proj_b" --only-target-exact "C++ Build Dirs" --force; then
  if python3 - "$TEST_ENV_DIR/exclude_path_env.log" "$MOCK_HOME" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
home = sys.argv[2]
paths = [t["path"] for t in data["targets"]]
assert f"{home}/proj_a/build" not in paths and f"{home}/proj_b/build" in paths, paths
PY
  then
    if [[ ! -d "$MOCK_HOME/proj_a/build" && -f "$MOCK_HOME/proj_b/build/b.o" ]]; then
      echo -e "${GREEN}PASS: LINUX_CLEANER_EXCLUDE_PATH filters targets and is overridden by CLI --exclude-path.${NC}"
    else
      echo -e "${RED}FAIL: CLI --exclude-path did not override LINUX_CLEANER_EXCLUDE_PATH during --force.${NC}"
      cat "$TEST_ENV_DIR/exclude_path_cli_override.log"
      exit 1
    fi
  else
    echo -e "${RED}FAIL: LINUX_CLEANER_EXCLUDE_PATH did not exclude the expected target in --dry-run --json.${NC}"
    cat "$TEST_ENV_DIR/exclude_path_env.log"
    exit 1
  fi
else
  exit 1
fi

echo -e "\n${BOLD}Test Case: Exclude Path Nonexistent Path${NC}"
if run_test_case "Exclude Path Nonexistent Path" 1 "exclude_path_nonexistent.log" \
     --config "$TEST_ENV_DIR/exclude_path.conf" --exclude-path "$MOCK_HOME/no_such_dir" --dry-run \
   && run_test_case "Exclude Path Missing Value Refused" 1 "exclude_path_optval.log" \
     --config "$TEST_ENV_DIR/exclude_path.conf" --exclude-path --dry-run \
   && run_test_case "Exclude Path Relative Path Refused" 1 "exclude_path_rel.log" \
     --config "$TEST_ENV_DIR/exclude_path.conf" --exclude-path "relative/path" --dry-run; then
  if grep -qF "Error: --exclude-path must resolve to an existing path without line feeds: '$MOCK_HOME/no_such_dir'." "$TEST_ENV_DIR/exclude_path_nonexistent.log" \
     && grep -qF "Error: --exclude-path requires a value, got option '--dry-run'." "$TEST_ENV_DIR/exclude_path_optval.log" \
     && grep -qF "Error: --exclude-path requires a literal absolute path without line feeds." "$TEST_ENV_DIR/exclude_path_rel.log"; then
    echo -e "${GREEN}PASS: --exclude-path rejects nonexistent, option-like, and relative paths with exit 1.${NC}"
  else
    echo -e "${RED}FAIL: --exclude-path validation errors did not match expected messages.${NC}"
    cat "$TEST_ENV_DIR/exclude_path_nonexistent.log" "$TEST_ENV_DIR/exclude_path_optval.log" "$TEST_ENV_DIR/exclude_path_rel.log"
    exit 1
  fi
else
  exit 1
fi

echo -e "\n${BOLD}Test Case: Exclude Path Left No Targets${NC}"
mkdir -p "$MOCK_HOME/proj_a/build"
cat > "$TEST_ENV_DIR/exclude_path_only_a.conf" <<'EOF'
safe|Only A Build|$HOME/proj_a/build|Only target|0||
EOF
if run_test_case "Exclude Path Left No Targets" 1 "exclude_path_empty.log" \
     --config "$TEST_ENV_DIR/exclude_path_only_a.conf" --exclude-path "$MOCK_HOME/proj_a" --dry-run; then
  if grep -qF "Error: --exclude-path $MOCK_HOME/proj_a left no config targets to process." "$TEST_ENV_DIR/exclude_path_empty.log"; then
    echo -e "${GREEN}PASS: --exclude-path exits 1 when it removes every remaining target.${NC}"
  else
    echo -e "${RED}FAIL: --exclude-path did not emit the expected left-no-targets error.${NC}"
    cat "$TEST_ENV_DIR/exclude_path_empty.log"
    exit 1
  fi
else
  exit 1
fi

echo -e "\n${BOLD}Test Case: Exclude Path Parent Target${NC}"
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/t/keep" "$MOCK_HOME/.cache/other"
echo "keep_payload" > "$MOCK_HOME/.cache/t/keep/f"
echo "other_payload" > "$MOCK_HOME/.cache/other/f"
cat > "$TEST_ENV_DIR/exclude_path_parent.conf" <<'EOF'
safe|Parent Target|$HOME/.cache/t|Parent target containing excluded subdir|0||
safe|Other Target|$HOME/.cache/other|Unrelated target|0||
EOF
if run_test_case "Exclude Path Parent Target List Targets" 0 "exclude_path_parent_list.log" \
     --config "$TEST_ENV_DIR/exclude_path_parent.conf" --exclude-path "$MOCK_HOME/.cache/t/keep" --list-targets \
   && run_test_case "Exclude Path Parent Target Force Cleanup" 0 "exclude_path_parent_force.log" \
     --config "$TEST_ENV_DIR/exclude_path_parent.conf" --exclude-path "$MOCK_HOME/.cache/t/keep" --force; then
  if ! grep -q "Parent Target" "$TEST_ENV_DIR/exclude_path_parent_list.log" \
     && grep -q "Other Target" "$TEST_ENV_DIR/exclude_path_parent_list.log" \
     && [[ -f "$MOCK_HOME/.cache/t/keep/f" && ! -d "$MOCK_HOME/.cache/other" ]]; then
    echo -e "${GREEN}PASS: --exclude-path skips parent target containing the excluded path in --list-targets and --force while cleaning unrelated rows.${NC}"
  else
    echo -e "${RED}FAIL: --exclude-path did not skip parent target or failed to clean unrelated row.${NC}"
    cat "$TEST_ENV_DIR/exclude_path_parent_list.log" "$TEST_ENV_DIR/exclude_path_parent_force.log"
    exit 1
  fi
else
  exit 1
fi

echo -e "\n${BOLD}Test Case: Exclude Path Symlinked Parent${NC}"
setup_mock_env
mkdir -p "$MOCK_HOME/.cache" "$OUTSIDE_DIR/x/build" "$MOCK_HOME/other"
ln -s "$OUTSIDE_DIR/x" "$MOCK_HOME/.cache/x"
echo "sym_payload" > "$OUTSIDE_DIR/x/build/f"
echo "other_payload" > "$MOCK_HOME/other/f"
cat > "$TEST_ENV_DIR/exclude_path_sym_parent.conf" <<'EOF'
safe|Symlinked Parent Target|$HOME/.cache/x/build|Target under symlinked parent|0||
safe|Other Target|$HOME/other|Unrelated target outside symlinked branch|0||
EOF
if run_test_case "Exclude Path Symlinked Parent List Targets" 0 "exclude_path_sym_list.log" \
     --config "$TEST_ENV_DIR/exclude_path_sym_parent.conf" --exclude-path "$MOCK_HOME/.cache" --list-targets \
   && run_test_case "Exclude Path Symlinked Parent Force Cleanup" 0 "exclude_path_sym_force.log" \
     --config "$TEST_ENV_DIR/exclude_path_sym_parent.conf" --exclude-path "$MOCK_HOME/.cache" --force; then
  if ! grep -q "Symlinked Parent Target" "$TEST_ENV_DIR/exclude_path_sym_list.log" \
     && grep -q "Other Target" "$TEST_ENV_DIR/exclude_path_sym_list.log" \
     && [[ -f "$OUTSIDE_DIR/x/build/f" && ! -d "$MOCK_HOME/other" ]]; then
    echo -e "${GREEN}PASS: --exclude-path skips target reaching or reached through a symlinked parent in --list-targets and --force.${NC}"
  else
    echo -e "${RED}FAIL: --exclude-path did not skip target under symlinked parent.${NC}"
    cat "$TEST_ENV_DIR/exclude_path_sym_list.log" "$TEST_ENV_DIR/exclude_path_sym_force.log"
    exit 1
  fi
else
  exit 1
fi


# The shipped monitor command stays a preview with optional independent settings.
python3 - "$CLEANER_SH" "$SCRIPT_DIR/examples/systemd/linux-cleaner-monitor.service" <<'MONITOR_PROFILE_PY'
import hashlib, json, os, pathlib, shlex, stat, subprocess, sys, tempfile
cleaner, unit_path = sys.argv[1:]
unit = pathlib.Path(unit_path).read_text().splitlines()
exec_starts = [line.removeprefix("ExecStart=") for line in unit if line.startswith("ExecStart=")]
env_files = [line.removeprefix("EnvironmentFile=") for line in unit if line.startswith("EnvironmentFile=")]
assert exec_starts == ["/usr/bin/env cleaner --quiet --dry-run --json"], exec_starts
assert env_files == ["-%h/.config/linux-cleaner/monitor.env"], env_files
command = shlex.split(exec_starts[0])
profile_spec = env_files[0]
assert not any(line.startswith("Environment=LINUX_CLEANER_JSON=") for line in unit)
with tempfile.TemporaryDirectory(prefix="cleaner-monitor-profile-", dir="/tmp") as directory:
    root = pathlib.Path(directory)
    home, bindir = root / "home", root / "bin"
    config_dir = home / ".config/linux-cleaner"
    config_dir.mkdir(parents=True)
    bindir.mkdir()
    (bindir / "cleaner").symlink_to(cleaner)
    trace = root / "forbidden-calls"
    for name in ("rm", "mv", "mkdir", "flock", "sudo", "uv", "pnpm", "hf", "pacman", "paccache"):
        path = bindir / name
        path.write_text('#!/bin/sh\nprintf "%s\\n" "$0" >> "$MONITOR_TRACE"\nexit 99\n')
        path.chmod(0o755)
    (bindir / "pgrep").write_text("#!/bin/sh\nexit 1\n")
    (bindir / "pgrep").chmod(0o755)
    alpha = home / "projects/alpha [*?] space"
    for project in (alpha, home / "projects/beta"):
        cache = project / "cache"
        cache.mkdir(parents=True)
        for name, size in (("eligible", 13), ("global.keep", 11), ("row.keep", 7)):
            (cache / name).write_bytes(b"x" * size)
    (home / "default").write_bytes(b"x" * 31)
    for name, size in (("projects/alpha [*?] space/medium", 17),
                       ("projects/alpha [*?] space/other", 19)):
        path = home / name
        path.mkdir(parents=True)
        (path / "payload").write_bytes(b"x" * size)
    default = config_dir / "cleaner.conf"
    default.write_text("safe|Default|$HOME/default|default config|0||\n")
    custom = root / "custom.conf"
    custom.write_text("safe|Shared Cache|$HOME/projects/*/cache|cache|0||exclude:row.keep\n"
                      "medium|Shared Medium|$HOME/projects/*/medium|medium|0||\n"
                      "safe|Other|$HOME/projects/*/other|other|0||\n"
                      "safe|Shared Action|$HOME/default|external action|0||action:uv_cache_prune\n")
    for name in ("state/linux-cleaner/last-report.txt", ".cache/linux-cleaner/ops.log",
                 ".cache/linux-cleaner/quarantine/2099-01-01_00-00-00/quarantine.meta",
                 ".cache/linux-cleaner/quarantine/2099-01-01_00-00-00/payload"):
        path = home / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("keep sentinel\n")
    env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
    env.update(HOME=str(home), XDG_CONFIG_HOME=str(home / ".config"), XDG_STATE_HOME=str(home / "state"),
               PATH=str(bindir) + ":" + env["PATH"], NO_COLOR="1", MONITOR_TRACE=str(trace))
    profile = pathlib.Path(profile_spec[1:].replace("%h", str(home)))
    shared = dict(LINUX_CLEANER_CONFIG=str(custom), LINUX_CLEANER_RISK="medium",
                  LINUX_CLEANER_ONLY_TARGET="Shared", LINUX_CLEANER_EXCLUDE_TARGET="Other",
                  LINUX_CLEANER_ONLY_PATH=str(alpha), LINUX_CLEANER_EXCLUDE="global.keep")
    cleanup_profile = config_dir / "env"
    cleanup_profile.write_text("\n".join(k + "=" + shlex.quote(v) for k, v in shared.items()) + "\n")
    def snapshot():
        return {str(p.relative_to(home)): (stat.S_IMODE(p.lstat().st_mode), p.lstat().st_mtime_ns,
                os.readlink(p) if p.is_symlink() else hashlib.sha256(p.read_bytes()).hexdigest() if p.is_file() else None)
                for p in home.rglob("*")}
    def run(label, settings, expected=None, error=None, share=False):
        print("Test Case: Monitor Profile " + label, flush=True)
        if profile.exists() or profile.is_symlink():
            profile.unlink()
        if share:
            profile.symlink_to(cleanup_profile.name)
            assert profile.read_bytes() == cleanup_profile.read_bytes()
        elif settings is not None:
            profile.write_text("\n".join(k + "=" + shlex.quote(v) for k, v in settings.items()) + "\n")
        before = snapshot()
        # Supply controlled profile values directly; live systemd loading is not exercised.
        result = subprocess.run(command, env=env | (settings or {}), capture_output=True, text=True, timeout=20)
        assert result.returncode == (1 if error else 0), (label, result)
        if error:
            assert error in result.stderr and result.stdout == "", (label, result)
        else:
            data = json.loads(result.stdout)
            assert data["config"] == str(custom if settings and "LINUX_CLEANER_CONFIG" in settings else default)
            assert [(t["name"], t["bytes"]) for t in data["targets"]] == expected, (label, data)
            assert data["total_reclaimable_bytes"] == sum(size for _, size in expected), (label, data)
        assert snapshot() == before and not trace.exists(), (label, "preview changed state or called mutation/action tool")
        print("PASS: Monitor Profile " + label, flush=True)
    run("absent ignores cleanup profile", None, [("Default", 31)])
    run("empty defaults", {}, [("Default", 31)])
    run("independent scoped safe", shared | {"LINUX_CLEANER_RISK": "safe"}, [("Shared Cache", 13)])
    run("independent scoped medium", shared, [("Shared Cache", 13), ("Shared Medium", 17)])
    run("NAME exclusion", shared | {"LINUX_CLEANER_EXCLUDE_TARGET": "Medium"}, [("Shared Cache", 13)])
    run("explicit shared symlink", shared, [("Shared Cache", 13), ("Shared Medium", 17)], share=True)
    preview = dict(LINUX_CLEANER_FORCE="1", LINUX_CLEANER_JSON="0", LINUX_CLEANER_TRASH="1",
                   LINUX_CLEANER_LOG=str(home / ".cache/linux-cleaner/ops.log"), LINUX_CLEANER_MIN_RECLAIM="1G")
    run("execution settings stay JSON preview", shared | preview, [("Shared Cache", 13), ("Shared Medium", 17)])
    run("retention stays preview", preview | {"LINUX_CLEANER_TRASH_KEEP_DAYS": "7"}, [("Default", 31)])
    for label, settings, error in [
        ("invalid risk", {"LINUX_CLEANER_RISK": "invalid"}, "Unknown risk"),
        ("invalid scope", {"LINUX_CLEANER_ONLY_PATH": "relative"}, "literal absolute path"),
        ("invalid min age", {"LINUX_CLEANER_MIN_AGE": "bad"}, "non-negative integer"),
        ("invalid action timeout", {"LINUX_CLEANER_ACTION_TIMEOUT": "bad"}, "non-negative integer"),
        ("invalid max duration", {"LINUX_CLEANER_MAX_DURATION": "bad"}, "non-negative integer"),
        ("invalid retention", {"LINUX_CLEANER_TRASH_KEEP_DAYS": "bad"}, "non-negative integer"),
        ("scope retention conflict", shared | {"LINUX_CLEANER_TRASH_KEEP_DAYS": "7"}, "--only-path applies only"),
    ]:
        run(label, settings, error=error)
MONITOR_PROFILE_PY

# Expansion must reject unrepresentable paths before a checked scope can see a sibling.
setup_mock_env
python3 - "$CLEANER_SH" <<'PATH_EXPANSION_PY'
import json, os, pathlib, subprocess, sys, tempfile
cleaner = sys.argv[1]
with tempfile.TemporaryDirectory(prefix="cleaner-path-expansion-", dir="/tmp") as directory:
    root = pathlib.Path(directory)
    home = root / "home"
    home.mkdir()
    config = root / "expansion.conf"
    base = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
    base.update(HOME=str(home), USER="fixture-user", XDG_STATE_HOME=str(root / "state"), NO_COLOR="1")
    def run(label, rows, args, env, status, diagnostic=None):
        print("Test Case: Path Expansion Safety " + label, flush=True)
        config.write_text("\n".join(rows) + "\n")
        result = subprocess.run([cleaner, "--config", str(config)] + args, env=env,
                                capture_output=True, text=True, timeout=20)
        assert result.returncode == status, (label, result)
        if diagnostic:
            assert diagnostic in result.stderr, (label, result)
        if status and "--json" in args:
            assert result.stdout == "", (label, result)
        return result
    def passed(label):
        print("PASS: Path Expansion Safety " + label, flush=True)
    def target(path, action=""):
        return "safe|Fixture|" + str(path) + "|expansion identity|0||" + action
    # First case is the observed scoped deletion: a trailing-LF XDG value must
    # never select the existing sibling produced by command-substitution trimming.
    for variable in ("XDG_CACHE_HOME", "HOME", "USER", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME"):
        parent = root / variable
        normal, physical = parent / "project", parent / "project\n"
        for path in (normal, physical):
            path.mkdir(parents=True)
            (path / "payload").write_text("keep exact identity\n")
        env = base | {variable: "project\n" if variable == "USER" else str(physical)}
        raw = str(parent) + "/$USER" if variable == "USER" else "$" + variable
        for fmt, args in (("cleanup", ["--clean", "--force"]), ("human", ["--list-targets"]),
                          ("json", ["--list-targets", "--json"])):
            label = variable + " used " + fmt
            run(label, [target(raw)], ["--only-path", str(parent)] + args, env, 1, "No eligible config target")
            assert all((path / "payload").read_text() == "keep exact identity\n" for path in (normal, physical))
            passed(label)
        label = variable + " unused"
        result = run(label, [target(normal)], ["--only-path", str(parent), "--list-targets", "--json"], env, 0)
        assert [row["path"] for row in json.loads(result.stdout)["targets"]] == [str(normal)]
        passed(label)
    parent = root / "discovery"
    normal, physical = parent / "project", parent / "project\n"
    for path in (normal, physical):
        for leaf in (path, path / "build"):
            leaf.mkdir(parents=True, exist_ok=True)
            (leaf / "CMakeCache.txt").write_text("keep build marker\n")
            (leaf / "payload").write_text("keep discovery payload\n")
    env = base | {"XDG_CACHE_HOME": str(physical)}
    for label, raw, action in (("wildcard", "$XDG_CACHE_HOME/*", ""),
                               ("literal build filter", "$XDG_CACHE_HOME", "filter:cxx_build"),
                               ("wildcard build filter", "$XDG_CACHE_HOME/*", "filter:cxx_build")):
        run(label, [target(raw, action)], ["--only-path", str(parent), "--clean", "--force"], env, 1, "unsafe path expansion")
        assert all((path / "build/payload").read_text() == "keep discovery payload\n" for path in (normal, physical))
        passed(label)
    good = root / "good"
    good.mkdir()
    (good / "payload").write_text("keep until complete analysis\n")
    label = "unscoped analysis aborts before cleanup"
    run(label, [target(good), target("$XDG_CACHE_HOME")], ["--clean", "--force"], env, 1, "target PATH has unsafe path expansion")
    assert (good / "payload").read_text() == "keep until complete analysis\n"
    assert all((path / "payload").read_text() == "keep discovery payload\n" for path in (normal, physical))
    passed(label)
    for mode in (["--check-config"], ["--clean", "--force"]):
        label = "protection rejects expansion " + mode[0]
        run(label, [target(good), "protect|$XDG_CACHE_HOME"], mode, env, 1, "protect PATH has unsafe path expansion")
        assert (good / "payload").read_text() == "keep until complete analysis\n"
        passed(label)
    label = "unsafe log disabled without fallback write"
    log_sibling, log_physical = home / "log", home / "log\n"
    for path in (log_sibling, log_physical):
        path.write_text("keep log sentinel\n")
    env = base | {"XDG_CACHE_HOME": str(log_physical)}
    run(label, [target(good)], ["--clean", "--force", "--log", "$XDG_CACHE_HOME"], env, 0, "disabling log with unsafe path expansion")
    assert not good.exists()
    assert all(path.read_text() == "keep log sentinel\n" for path in (log_sibling, log_physical))
    assert not (home / ".cache/linux-cleaner/operations.log").exists()
    passed(label)
PATH_EXPANSION_PY

# Physical resolution must preserve identity and fail before any cleanup execution.
setup_mock_env
python3 - "$CLEANER_SH" <<'CANONICAL_PATH_PY'
import hashlib, json, os, pathlib, shutil, subprocess, sys, tempfile
cleaner = sys.argv[1]
source = pathlib.Path(cleaner).read_text()
def body(name):
    start = source.index(name + "() {")
    return source[start:source.index("\n}", start) + 2]
with tempfile.TemporaryDirectory(prefix="cleaner-canonical-path-", dir="/tmp") as directory:
    root = pathlib.Path(directory)
    home = root / "home"
    home.mkdir()
    normal, physical = home / "project", home / "project\n"
    for parent in (normal, physical):
        (parent / "sub").mkdir(parents=True)
        (parent / "sub/payload").write_text("keep exact physical identity\n")
    alias = home / "alias"
    alias.symlink_to(physical, target_is_directory=True)
    good = home / "good"
    good.mkdir()
    (good / "payload").write_text("keep unrelated target\n")
    config = root / "canonical.conf"
    bindir = root / "bin"
    bindir.mkdir()
    # Only these exact fixture paths can trigger producer failures. Partial
    # stdout must never become a successful canonical path.
    for command, variable, code in (("realpath", "CANON_REALPATH_FAIL", 23), ("dirname", "CANON_DIRNAME_FAIL", 24)):
        executable = shutil.which(command)
        (bindir / command).write_text('#!/bin/bash\nif [[ "${!#}" == "${' + variable + ':-}" ]]; then printf "%s\\n" "$CANON_PARTIAL"; exit ' + str(code) + '; fi\nexec "' + executable + '" "$@"\n')
        (bindir / command).chmod(0o755)
    env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
    env.update(HOME=str(home), XDG_STATE_HOME=str(root / "state"), NO_COLOR="1",
               PATH=str(bindir) + ":" + env["PATH"], CANON_PARTIAL=str(normal / "sub"))
    def row(path):
        return "safe|Fixture|" + str(path) + "|canonical identity|0||"
    def snapshot():
        return {str(p.relative_to(root)): hashlib.sha256(p.read_bytes()).hexdigest()
                for p in root.rglob("*") if p.is_file() and not p.is_symlink()
                and p != config and p.name != "cleaner.lock"}
    def run(label, rows, args, status=0, diagnostic=None, overrides=None):
        print("Test Case: Canonical Path " + label, flush=True)
        config.write_text("\n".join(rows) + "\n")
        before = snapshot()
        result = subprocess.run([cleaner, "--config", str(config)] + args,
                                env=env | (overrides or {}), capture_output=True, text=True, timeout=20)
        assert result.returncode == status, (label, result)
        if diagnostic:
            assert diagnostic in result.stderr, (label, result)
        if status and "--json" in args:
            assert result.stdout == "", (label, result)
        assert snapshot() == before, (label, "fixture payload or metadata changed")
        print("PASS: Canonical Path " + label, flush=True)
        return result
    # Old/fixed comparison uses only dry-run output; never delete on the baseline.
    run("resolved LF alias dry run", [row(alias / "sub")], ["--dry-run", "--json"], 1, "could not resolve target PATH")
    failures = [("partial realpath", good, {"CANON_REALPATH_FAIL": str(good)}),
                ("dirname", str(good) + "/../project/sub", {"CANON_DIRNAME_FAIL": str(good)})]
    for label, path, overrides in failures:
        run(label + " dry run", [row(path)], ["--dry-run", "--json"], 1, "could not resolve target PATH", overrides)
    if os.environ.get("CANONICAL_PREVIEW_ONLY") != "1":
        for label, path, overrides in [("resolved LF alias", alias / "sub", {})] + failures:
            run(label + " aborts cleanup", [row(good), row(path)], ["--clean", "--force"], 1, "could not resolve target PATH", overrides)
    run("extra protection fails closed", [row(good), "protect|" + str(alias / "sub")],
        ["--dry-run", "--json"], 1, "could not resolve protect PATH")
    home_failure = run("HOME resolution fails unsafe", [row(good)], ["--dry-run", "--json"],
                       overrides={"HOME": str(alias)})
    assert [t["status"] for t in json.loads(home_failure.stdout)["targets"]] == ["unsafe"]
    for label, path, expected in (("missing tail", good / "missing/deeper", good / "missing/deeper"),
                                  ("dot dot", str(good) + "/../project/sub", normal / "sub"),
                                  ("root", "/", pathlib.Path("/")), ("HOME", home, home)):
        result = run(label, [row(path)], ["--dry-run", "--json"])
        target = json.loads(result.stdout)["targets"][0]
        assert target["path"] == str(expected), (label, target)
        if label in ("root", "HOME"):
            assert target["status"] == "unsafe", target
    for label, destination in (("valid", good), ("dangling", home / "absent/leaf"), ("unrepresentable", physical)):
        link = home / (label + "-link")
        link.symlink_to(destination, target_is_directory=True)
        result = run(label + " final symlink", [row(link)], ["--dry-run", "--json"])
        target = json.loads(result.stdout)["targets"][0]
        assert target["status"] == "symlink", target
        if label == "valid":
            assert target["path"] == str(good), target
    # Exercise the actual helper bodies for inputs unavailable in line records
    # and for each consumer's failure return without a full-script side effect.
    probe = root / "probe.sh"
    probe.write_text("#!/bin/bash\nset -euo pipefail\n" + "\n".join(body(n) for n in
                     ("canonicalize_physical", "check_path_safety", "log_operation")) + '\n"$@"\n')
    def probe_run(label, command, status, output=None, overrides=None, cwd=None):
        print("Test Case: Canonical Path " + label, flush=True)
        before = snapshot()
        result = subprocess.run(["bash", str(probe)] + command, cwd=cwd, env=env | (overrides or {}), capture_output=True, text=True, timeout=20)
        assert result.returncode == status, (label, result)
        if output is not None:
            assert result.stdout == output, (label, result)
        assert snapshot() == before, (label, "probe mutated fixture")
        print("PASS: Canonical Path " + label, flush=True)
        return result
    probe_run("raw LF rejected", ["canonicalize_physical", str(physical)], 1, "")
    probe_run("relative path", ["canonicalize_physical", "good/../project/tail"], 0, str(normal / "tail"), cwd=home)
    probe_run("relative missing dotdot rejected", ["canonicalize_physical", "good/missing/../tail"], 1, "", cwd=home)
    probe_run("relative LF PWD rejected", ["canonicalize_physical", "sub"], 1, "", cwd=physical)
    probe_run("target safety failure", ["check_path_safety", str(good)], 1, "", {"CANON_REALPATH_FAIL": str(good)})
    probe_run("HOME safety failure", ["check_path_safety", str(good)], 1, "", {"HOME": str(alias)})
    probe_run("system safety", ["check_path_safety", "/etc/.."], 1, "")
    for path in (normal / "log", physical / "log"):
        path.write_text("keep log sentinel\n")
    result = probe_run("failed log resolution writes nothing", ["log_operation", "must not append"], 0, "",
                       {"LOG_ENABLED": "true", "LOG_FILE": str(alias / "log")})
    assert "logging disabled" in result.stderr, result
    result = probe_run("partial log resolution writes nothing", ["log_operation", "must not append"], 0, "",
                       {"LOG_ENABLED": "true", "LOG_FILE": str(normal / "log"), "CANON_REALPATH_FAIL": str(normal)})
    assert "logging disabled" in result.stderr, result
    # Stepping through an existing non-directory or dangling symlink (via .., ., or a child)
    # must fail closed instead of resolving lexically into a sibling directory.
    keep_dir = home / "keep"
    keep_dir.mkdir()
    (keep_dir / "precious").write_text("must survive dotdot traversal\n")
    reg_file = home / "regfile"
    reg_file.write_text("regular file sentinel\n")
    dangling = home / "dlink"
    dangling.symlink_to(home / "absent_target")
    file_link = home / "flink"
    file_link.symlink_to(reg_file)
    dir_link = home / "link_to_keep"
    dir_link.symlink_to(keep_dir, target_is_directory=True)
    for label, bad_path in (
        ("file dotdot sibling", str(reg_file) + "/../keep"),
        ("file child", str(reg_file) + "/sub"),
        ("file dot", str(reg_file) + "/."),
        ("file-symlink dotdot sibling", str(file_link) + "/../keep"),
        ("dangling-symlink dotdot sibling", str(dangling) + "/../keep"),
        ("dangling-symlink child", str(dangling) + "/sub"),
        ("missing dotdot sibling", str(home / "absent/../keep")),
        ("missing dotdot symlink", str(home / "absent/../link_to_keep")),
    ):
        probe_run("reject " + label, ["canonicalize_physical", bad_path], 1, "")
        run(label + " dry run", [row(bad_path)], ["--dry-run", "--json"], 1, "could not resolve target PATH")
        if os.environ.get("CANONICAL_PREVIEW_ONLY") != "1":
            run(label + " aborts cleanup", [row(good), row(bad_path)], ["--clean", "--force"], 1, "could not resolve target PATH")
    # Trailing /. or /.. on a dangling symlink fails canonicalize_physical and stays refused as symlink.
    for label, bad_path in (("dangling-symlink dot", str(dangling) + "/."), ("dangling-symlink dotdot", str(dangling) + "/..")):
        probe_run("reject " + label, ["canonicalize_physical", bad_path], 1, "")
        res = run(label + " refused as symlink", [row(bad_path)], ["--dry-run", "--json"])
        assert json.loads(res.stdout)["targets"][0]["status"] == "symlink", res.stdout
    # Existing leaf regular file still canonicalizes, and protect/log callers fail closed on stepped-through paths.
    probe_run("regular file leaf resolves", ["canonicalize_physical", str(reg_file)], 0, str(reg_file))
    for label, bad_path in (
        ("file dotdot protect", str(reg_file) + "/../keep"),
        ("dangling dotdot protect", str(dangling) + "/../keep"),
        ("missing dotdot protect", str(home / "absent/../keep")),
    ):
        run(label, [row(good), "protect|" + bad_path], ["--dry-run", "--json"], 1, "could not resolve protect PATH")
    for label, bad_log in (
        ("file dotdot log", str(reg_file) + "/../keep/ops.log"),
        ("dangling dotdot log", str(dangling) + "/../keep/ops.log"),
        ("missing dotdot log", str(home / "absent/../keep/ops.log")),
    ):
        result = probe_run(label + " writes nothing", ["log_operation", "must not append"], 0, "",
                           {"LOG_ENABLED": "true", "LOG_FILE": bad_log})
        assert "logging disabled" in result.stderr, result
CANONICAL_PATH_PY

# XDG storage paths may contain LF; preserve their identity instead of trimming it.
setup_mock_env
python3 - "$CLEANER_SH" <<'XDG_STORAGE_PY'
import hashlib, json, os, pathlib, stat, subprocess, sys, tempfile
cleaner = sys.argv[1]
source = pathlib.Path(cleaner).read_text()
def body(name):
    start = source.index(name + "() {")
    return source[start:source.index("\n}", start) + 2]
with tempfile.TemporaryDirectory(prefix="cleaner-xdg-storage-", dir="/tmp") as directory:
    root = pathlib.Path(directory)
    home = root / "home"
    home.mkdir()
    env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
    env.update(HOME=str(home), NO_COLOR="1")
    cache = home / "cache"
    cache.mkdir()
    (cache / "payload").write_text("keep cache payload\n")
    def config_text(marker):
        return "safe|" + marker + "|" + str(cache) + "|fixture|0||\n"
    def report_text(marker):
        return "Saved: " + marker + "\nResult: cleaned=1 skipped=0 failed=0 elapsed=2s\n"
    def seed(parent, filename, text):
        destination = parent / "linux-cleaner" / filename
        destination.parent.mkdir(parents=True, exist_ok=True)
        destination.write_text(text)
        return destination
    def snapshot():
        return {str(p.relative_to(root)): (stat.S_IMODE(p.lstat().st_mode),
                os.readlink(p) if p.is_symlink() else hashlib.sha256(p.read_bytes()).hexdigest() if p.is_file() else None)
                for p in root.rglob("*")}
    def run(label, args, overrides=None, status=0, readonly=True):
        print("Test Case: XDG Storage " + label, flush=True)
        before = snapshot()
        result = subprocess.run([cleaner] + args, env=env | (overrides or {}), capture_output=True, text=True, timeout=20)
        assert result.returncode == status, (label, result)
        if readonly:
            assert snapshot() == before, (label, "read-only operation changed fixture")
        return result
    def passed(label):
        print("PASS: XDG Storage " + label, flush=True)
    for suffix, marker in (("", "PLAIN"), ("\n", "LF"), ("\n\n", "MULTIPLE_LF")):
        state, config_parent = root / ("state" + suffix), root / ("config" + suffix)
        report = seed(state, "last-report.txt", report_text(marker))
        config = seed(config_parent, "cleaner.conf", config_text(marker))
        for fmt in ("human", "json"):
            label = marker + " report " + fmt
            result = run(label, ["--report"] + (["--json"] if fmt == "json" else []), {"XDG_STATE_HOME": str(state)})
            assert (json.loads(result.stdout)["saved"] == marker if fmt == "json" else result.stdout == report.read_text()), result
            passed(label)
        label = marker + " config discovery"
        result = run(label, ["--list-targets", "--json"], {"XDG_CONFIG_HOME": str(config_parent)})
        inventory = json.loads(result.stdout)
        assert inventory["config"] == str(config) and inventory["targets"][0]["name"] == marker, inventory
        passed(label)
        label = marker + " config check"
        result = run(label, ["--check-config"], {"XDG_CONFIG_HOME": str(config_parent)})
        assert result.stdout == "OK: 1 targets in " + str(config) + "\n", result
        passed(label)
    default_report = seed(home / ".local/state", "last-report.txt", report_text("DEFAULT"))
    default_config = seed(home / ".config", "cleaner.conf", config_text("DEFAULT"))
    for label, value in (("unset", None), ("empty", ""), ("relative", "relative/path")):
        overrides = {} if value is None else {"XDG_STATE_HOME": value, "XDG_CONFIG_HOME": value}
        result = run(label + " report default", ["--report"], overrides)
        assert result.stdout == default_report.read_text(), result
        passed(label + " report default")
        result = run(label + " config default", ["--list-targets", "--json"], overrides)
        assert json.loads(result.stdout)["config"] == str(default_config), result
        passed(label + " config default")
    explicit = root / "explicit.conf"
    explicit.write_text(config_text("EXPLICIT"))
    result = run("explicit config precedence", ["--config", str(explicit), "--list-targets", "--json"],
                 {"XDG_CONFIG_HOME": str(root / "config\n\n")})
    assert json.loads(result.stdout)["targets"][0]["name"] == "EXPLICIT", result
    passed("explicit config precedence")
    if os.environ.get("XDG_STORAGE_READ_ONLY") != "1":
        # Never execute these writers on a buggy baseline comparison.
        for suffix in ("\n", "\n\n"):
            parent = root / ("init" + suffix)
            sibling = seed(root / "init", "sentinel", "keep config sibling\n")
            label = "initialize exact config " + repr(suffix)
            run(label, ["--config", str(explicit), "--init-config"], {"XDG_CONFIG_HOME": str(parent)}, readonly=False)
            destination = parent / "linux-cleaner/cleaner.conf"
            assert destination.read_bytes() == explicit.read_bytes()
            assert stat.S_IMODE(parent.stat().st_mode) == 0o700
            assert stat.S_IMODE(destination.parent.stat().st_mode) == 0o700
            assert stat.S_IMODE(destination.stat().st_mode) == 0o644
            assert sibling.read_text() == "keep config sibling\n" and not sibling.with_name("cleaner.conf").exists()
            passed(label)
            label = "exact overwrite refused " + repr(suffix)
            run(label, ["--config", str(explicit), "--init-config"], {"XDG_CONFIG_HOME": str(parent)}, status=1)
            passed(label)
        link_parent = root / "init-link\n"
        link_parent.symlink_to(root / "init", target_is_directory=True)
        result = run("exact init symlink refused", ["--config", str(explicit), "--init-config"], {"XDG_CONFIG_HOME": str(link_parent)}, status=1)
        assert "is a symlink" in result.stderr, result
        passed("exact init symlink refused")
        writer = root / "writer.sh"
        writer.write_text("#!/bin/bash\nset -euo pipefail\n" + body("_xdg_dir") + "\n" + body("write_cleanup_metrics") + "\n" + body("write_last_report_file") + "\n" + "append_run_history() { :; }\n" + body("save_last_cleanup_report") +
                          '\nPLAN_REPORT_TEXT="Plan: exact storage"\nRESULT_REPORT_TEXT="Result: cleaned=1 skipped=0 failed=0 elapsed=2s"\nRESULT_FAILED_TARGETS=()\numask 022\nsave_last_cleanup_report\n')
        for suffix in ("\n", "\n\n"):
            parent = root / ("written" + suffix)
            sibling = seed(root / "written", "last-report.txt", "keep report sibling\n")
            label = "save exact report " + repr(suffix)
            print("Test Case: XDG Storage " + label, flush=True)
            result = subprocess.run(["bash", str(writer)], env=env | {"XDG_STATE_HOME": str(parent)}, capture_output=True, text=True, timeout=20)
            assert result.returncode == 0 and not result.stderr, result
            destination = parent / "linux-cleaner/last-report.txt"
            assert "Plan: exact storage" in destination.read_text()
            assert stat.S_IMODE(destination.parent.stat().st_mode) == 0o700 and stat.S_IMODE(destination.stat().st_mode) == 0o600
            assert sibling.read_text() == "keep report sibling\n"
            passed(label)
            result = run("read written report " + repr(suffix), ["--report", "--json"], {"XDG_STATE_HOME": str(parent)})
            assert json.loads(result.stdout)["cleaned"] == 1, result
            passed("read written report " + repr(suffix))
        protected = root / "writer-link\n/linux-cleaner"
        protected.parent.mkdir()
        protected.symlink_to(root / "written/linux-cleaner", target_is_directory=True)
        before = snapshot()
        print("Test Case: XDG Storage exact report symlink refused", flush=True)
        result = subprocess.run(["bash", str(writer)], env=env | {"XDG_STATE_HOME": str(protected.parent)}, capture_output=True, text=True, timeout=20)
        assert result.returncode == 0 and "symlink" in result.stderr and snapshot() == before, result
        passed("exact report symlink refused")
        result = run("exact reader symlink refused", ["--report"], {"XDG_STATE_HOME": str(protected.parent)}, status=1)
        assert "No cleanup report yet" in result.stderr, result
        passed("exact reader symlink refused")
        # Inject a failing stdout helper only around the actual consumers, keeping
        # failure propagation observable without changing the executable under test.
        failure = '_xdg_dir() { printf "%s" "$HOME/partial\\n"; return 23; }\n'
        discovery_start = source.index('# Check if config file exists')
        discovery = source[discovery_start:source.index("\nname_matches_any()", discovery_start)]
        for label, code, status in (("init helper failure", body("init_user_config") + "\ninit_user_config", 1),
                                    ("reader helper failure", body("show_last_report") + "\nshow_last_report", 1),
                                    ("writer helper failure best effort", body("write_cleanup_metrics") + "\n" + body("write_last_report_file") + "\n" + "append_run_history() { :; }\n" + body("save_last_cleanup_report") + "\nsave_last_cleanup_report", 0),
                                    ("discovery helper failure", body("set_default_config_candidates") + "\n" + discovery, 1),
                                    ("explicit config skips discovery helper", body("set_default_config_candidates") + '\nCONFIG_FILE="$EXPLICIT"\n' + discovery, 0)):
            probe = root / "helper-failure.sh"
            probe.write_text('#!/bin/bash\nset -euo pipefail\nCONFIG_FILE=""\nSCRIPT_DIR="$HOME"\nRESTORE_TARGET=""\nPURGE_TARGET=""\nHOLD_TARGET=""\nRELEASE_TARGET=""\nLIST_SESSIONS=false\nREPORT=false\nDOCTOR=false\nINIT_ENV=false\nCHECK_CONFIG=false\nJSON_OUTPUT=false\n' + failure + code + "\n")
            before = snapshot()
            print("Test Case: XDG Storage " + label, flush=True)
            result = subprocess.run(["bash", str(probe)], env=env | {"EXPLICIT": str(explicit)}, capture_output=True, text=True, timeout=20)
            assert result.returncode == status and result.stdout == "" and snapshot() == before, (label, result)
            if label.startswith("writer"):
                assert "could not resolve the cleanup report directory" in result.stderr, result
            passed(label)
XDG_STORAGE_PY

if run_test_case "List Targets With Restore Rejected" 1 "list_targets_bad.log" \
     --restore latest --list-targets; then
  if grep -q "list-targets cannot be combined" "$TEST_ENV_DIR/list_targets_bad.log"; then
    echo -e "${GREEN}PASS: --list-targets with --restore is rejected.${NC}"
  else
    echo -e "${RED}FAIL: --list-targets with --restore was not rejected.${NC}"
    cat "$TEST_ENV_DIR/list_targets_bad.log"
    exit 1
  fi
else
  exit 1
fi

if run_test_case "List Targets With Purge Rejected" 1 "list_targets_nopurge.log" \
     --purge-sessions all --list-targets; then
  if grep -q "list-targets cannot be combined" "$TEST_ENV_DIR/list_targets_nopurge.log"; then
    echo -e "${GREEN}PASS: --list-targets with --purge-sessions is rejected.${NC}"
  else
    echo -e "${RED}FAIL: --list-targets with --purge-sessions was not rejected.${NC}"
    cat "$TEST_ENV_DIR/list_targets_nopurge.log"
    exit 1
  fi
else
  exit 1
fi

if run_test_case "List Targets With List Sessions Rejected" 1 "list_targets_nolistsess.log" \
     --list-sessions --list-targets; then
  if grep -q "list-targets cannot be combined" "$TEST_ENV_DIR/list_targets_nolistsess.log"; then
    echo -e "${GREEN}PASS: --list-targets with --list-sessions is rejected.${NC}"
  else
    echo -e "${RED}FAIL: --list-targets with --list-sessions was not rejected.${NC}"
    cat "$TEST_ENV_DIR/list_targets_nolistsess.log"
    exit 1
  fi
else
  exit 1
fi

session_mutex_qsession="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-01-01_00-00-00"
session_mutex_dest="$MOCK_HOME/.cache/session_mutex_dest"
mkdir -p "$session_mutex_qsession"
printf 'quarantined\n' > "$session_mutex_qsession/payload"
printf 'full|payload|%s|false|%s|%s\n' \
  "$session_mutex_dest" "$(id -u)" "$(id -g)" > "$session_mutex_qsession/quarantine.meta"

if run_test_case "Restore With Purge Sessions Rejected" 1 "session_mutex_rp.log" \
     --restore latest --purge-sessions older-than:30 --force \
   && run_test_case "Restore With List Sessions Rejected" 1 "session_mutex_rl.log" \
     --restore latest --list-sessions \
   && run_test_case "Purge Sessions With List Sessions Rejected" 1 "session_mutex_pl.log" \
     --purge-sessions all --force --list-sessions; then
  if grep -qF "Error: --restore, --purge-sessions and --list-sessions cannot be combined." "$TEST_ENV_DIR/session_mutex_rp.log" \
     && grep -qF "Error: --restore, --purge-sessions and --list-sessions cannot be combined." "$TEST_ENV_DIR/session_mutex_rl.log" \
     && grep -qF "Error: --restore, --purge-sessions and --list-sessions cannot be combined." "$TEST_ENV_DIR/session_mutex_pl.log" \
     && [[ -f "$session_mutex_qsession/payload" && ! -e "$session_mutex_dest" ]]; then
    echo -e "${GREEN}PASS: combining any pair of --restore, --purge-sessions, and --list-sessions is rejected without touching sessions.${NC}"
  else
    echo -e "${RED}FAIL: session mode combinations did not report the expected conflict error or touched the session.${NC}"
    cat "$TEST_ENV_DIR/session_mutex_rp.log" "$TEST_ENV_DIR/session_mutex_rl.log" "$TEST_ENV_DIR/session_mutex_pl.log"
    exit 1
  fi
else
  exit 1
fi
rm -rf "$MOCK_HOME/.cache/linux-cleaner/quarantine"

