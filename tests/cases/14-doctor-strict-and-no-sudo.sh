# shellcheck shell=bash
# SPDX-License-Identifier: GPL-3.0-or-later
# shellcheck source=tests/lib/harness.sh
[[ -n "${CLEANER_TEST_HARNESS_LOADED:-}" ]] || source "$(dirname "${BASH_SOURCE[0]}")/../lib/harness.sh"
echo -e "\n${BOLD}Test Case: Doctor Quarantine Retention Keep-Days Validation And Daily Timer Plan Max-Size JSON${NC}"
python3 - "$CLEANER_SH" <<'PY'
import json
import os
import re
import subprocess
import tempfile
from pathlib import Path

cleaner = os.path.abspath(os.sys.argv[1])
has_tr_locale = bool(re.search(
    r"^tr_TR\.utf-?8$",
    subprocess.run(["locale", "-a"], capture_output=True, text=True, check=False).stdout,
    re.M | re.I,
))

with tempfile.TemporaryDirectory() as td:
    root = Path(td)
    bin_dir = root / "bin"
    env_dir = root / ".config/linux-cleaner"
    work_dir = root / "work"
    bin_dir.mkdir()
    env_dir.mkdir(parents=True)
    work_dir.mkdir()
    cfg = root / "doc.conf"
    cfg.write_text(f"safe|Target|{work_dir}|desc|0||\n", encoding="utf-8")
    sc = bin_dir / "systemctl"
    sc.write_text(
        "#!/usr/bin/env bash\n"
        "if [[ \"${1:-}\" == --user && \"${2:-}\" == is-enabled && \"${3:-}\" == linux-cleaner-clean.timer ]]; then\n"
        "  echo enabled; exit 0\n"
        "fi\n"
        "echo disabled; exit 1\n",
        encoding="utf-8",
    )
    os.chmod(sc, 0o755)
    base_env = {
        "HOME": str(root),
        "XDG_CONFIG_HOME": str(root / ".config"),
        "XDG_STATE_HOME": str(root / ".local/state"),
        "PATH": f"{bin_dir}:{os.environ.get('PATH', '')}",
        "TMPDIR": os.environ.get("TMPDIR", "/tmp"),
    }
    env_path = env_dir / "env"

    def run_doc(*extra, locale=None):
        env = dict(base_env)
        if locale:
            env["LC_ALL"] = locale
        return subprocess.run(
            [cleaner, "--config", str(cfg), "--doctor", *extra],
            env=env, capture_output=True, check=False,
        )

    # 1. Invalid LINUX_CLEANER_TRASH_KEEP_DAYS with LINUX_CLEANER_TRASH=1 must still warn on quarantine_retention.
    env_path.write_text("LINUX_CLEANER_TRASH=1\nLINUX_CLEANER_TRASH_KEEP_DAYS=weekly\n", encoding="utf-8")
    r_text = run_doc()
    assert r_text.returncode == 0, r_text
    text_out = r_text.stdout.decode("utf-8", errors="replace")
    assert "WARN: quarantine retention:" in text_out, text_out
    assert "WARN: daily timer plan:" in text_out and "; invalid keep-days" in text_out, text_out

    r_json = run_doc("--json")
    assert r_json.returncode == 0, r_json
    d_bad_kd = json.loads(r_json.stdout.decode("utf-8"))
    assert d_bad_kd["quarantine_retention"] == {"warn": True, "env_file": str(env_path)}, d_bad_kd
    assert d_bad_kd["daily_timer_plan"]["max_size"] is None, d_bad_kd
    assert "invalid keep-days" in d_bad_kd["daily_timer_plan"]["problems"], d_bad_kd

    # 2. Non-ASCII Arabic-Indic digit under tr_TR.UTF-8 must be rejected for keep-days and still warn on retention.
    if has_tr_locale:
        env_path.write_bytes(b"LINUX_CLEANER_TRASH=1\nLINUX_CLEANER_TRASH_KEEP_DAYS=\xd9\xa1\n")
        r_tr = run_doc("--json", locale="tr_TR.UTF-8")
        assert r_tr.returncode == 0, r_tr
        d_tr = json.loads(r_tr.stdout.decode("utf-8"))
        assert d_tr["quarantine_retention"] == {"warn": True, "env_file": str(env_path)}, d_tr
        assert "invalid keep-days" in d_tr["daily_timer_plan"]["problems"], d_tr

    # 3. Valid keep-days and max-size expose daily_timer_plan.max_size and clear quarantine_retention warning.
    env_path.write_text("LINUX_CLEANER_TRASH=1\nLINUX_CLEANER_TRASH_KEEP_DAYS=14\nLINUX_CLEANER_TRASH_MAX_SIZE=10G\n", encoding="utf-8")
    r_ok = run_doc("--json")
    assert r_ok.returncode == 0, r_ok
    d_ok = json.loads(r_ok.stdout.decode("utf-8"))
    assert d_ok["quarantine_retention"] == {"warn": False, "env_file": None}, d_ok
    assert d_ok["daily_timer_plan"]["keep_days"] == "14", d_ok
    assert d_ok["daily_timer_plan"]["max_size"] == "10G", d_ok
    assert d_ok["daily_timer_plan"]["problems"] == [], d_ok

    # 4. Unreadable env file sets daily_timer_plan.max_size to null (when non-root).
    if os.geteuid() != 0:
        os.chmod(env_path, 0o000)
        try:
            r_unr = run_doc("--json")
            assert r_unr.returncode == 0, r_unr
            d_unr = json.loads(r_unr.stdout.decode("utf-8"))
            assert d_unr["daily_timer_plan"]["readable"] is False, d_unr
            assert d_unr["daily_timer_plan"]["max_size"] is None, d_unr
        finally:
            os.chmod(env_path, 0o600)
PY
echo -e "${GREEN}PASS: --doctor validates LINUX_CLEANER_TRASH_KEEP_DAYS before skipping quarantine_retention warning and exposes daily_timer_plan.max_size.${NC}"

echo -e "\n${BOLD}Test Case: Doctor Validates Startup-Fatal Scheduler Env Settings${NC}"
python3 - "$CLEANER_SH" <<'PY'
import json
import os
import re
import subprocess
import tempfile
from pathlib import Path

cleaner = os.path.abspath(os.sys.argv[1])
has_tr_locale = bool(re.search(
    r"^tr_TR\.utf-?8$",
    subprocess.run(["locale", "-a"], capture_output=True, text=True, check=False).stdout,
    re.M | re.I,
))

with tempfile.TemporaryDirectory() as td:
    root = Path(td)
    bin_dir = root / "bin"
    env_dir = root / ".config/linux-cleaner"
    work_dir = root / "work"
    bin_dir.mkdir()
    env_dir.mkdir(parents=True)
    work_dir.mkdir()
    cfg = root / "doc.conf"
    cfg.write_text(f"safe|Target|{work_dir}|desc|0||\n", encoding="utf-8")
    sc = bin_dir / "systemctl"
    sc.write_text(
        "#!/usr/bin/env bash\n"
        "if [[ \"${1:-}\" == --user && \"${2:-}\" == is-enabled && \"${3:-}\" == linux-cleaner-clean.timer ]]; then\n"
        "  echo enabled; exit 0\n"
        "fi\n"
        "echo disabled; exit 1\n",
        encoding="utf-8",
    )
    os.chmod(sc, 0o755)
    base_env = {
        "HOME": str(root),
        "XDG_CONFIG_HOME": str(root / ".config"),
        "XDG_STATE_HOME": str(root / ".local/state"),
        "PATH": f"{bin_dir}:{os.environ.get('PATH', '')}",
        "TMPDIR": os.environ.get("TMPDIR", "/tmp"),
    }
    env_path = env_dir / "env"

    def run_doc(*extra, locale=None):
        env = dict(base_env)
        if locale:
            env["LC_ALL"] = locale
        return subprocess.run(
            [cleaner, "--config", str(cfg), "--doctor", *extra],
            env=env, capture_output=True, check=False,
        )

    # 1. Valid scheduler knobs keep status=ok and INFO daily timer plan unchanged.
    env_path.write_text(
        "LINUX_CLEANER_MIN_RECLAIM=500M\n"
        "LINUX_CLEANER_MAX_RECLAIM=20G\n"
        "LINUX_CLEANER_MIN_FREE=10G\n"
        "LINUX_CLEANER_MIN_FREE_PATH=/tmp\n"
        "LINUX_CLEANER_MIN_AGE=0\n"
        "LINUX_CLEANER_ACTION_TIMEOUT=0\n"
        "LINUX_CLEANER_MAX_DURATION=0\n"
        "LINUX_CLEANER_LOCK_WAIT=0002147483647\n"
        "LINUX_CLEANER_LOG=$HOME/ops.log\n"
        "LINUX_CLEANER_LOG_MAX_SIZE=1M\n"
        "LINUX_CLEANER_LOG_FORMAT=json\n",
        encoding="utf-8",
    )
    r_ok_txt = run_doc()
    assert r_ok_txt.returncode == 0, r_ok_txt
    ok_line = [ln for ln in r_ok_txt.stdout.decode("utf-8").splitlines() if "daily timer plan:" in ln]
    assert len(ok_line) == 1 and ok_line[0] == f"INFO: daily timer plan: risk=safe deletion=permanent keep-days=none ({env_path})", ok_line
    r_ok_json = run_doc("--json")
    assert r_ok_json.returncode == 0, r_ok_json
    d_ok = json.loads(r_ok_json.stdout.decode("utf-8"))
    assert d_ok["daily_timer_plan"]["status"] == "ok" and d_ok["daily_timer_plan"]["problems"] == [], d_ok
    assert d_ok["warnings"] == [], d_ok

    # 2. All invalid scheduler settings together warn with exact suffixes and JSON problems.
    env_path.write_text(
        "LINUX_CLEANER_MIN_RECLAIM=bad\n"
        "LINUX_CLEANER_MAX_RECLAIM=bad\n"
        "LINUX_CLEANER_MIN_FREE=99999999999T\n"
        "LINUX_CLEANER_MIN_FREE_PATH=$HOME/cache\n"
        "LINUX_CLEANER_MIN_AGE=-1\n"
        "LINUX_CLEANER_ACTION_TIMEOUT=30s\n"
        "LINUX_CLEANER_MAX_DURATION=30s\n"
        "LINUX_CLEANER_LOCK_WAIT=2147483648\n"
        "LINUX_CLEANER_LOG_MAX_SIZE=bad\n"
        "LINUX_CLEANER_LOG_FORMAT=JSON\n",
        encoding="utf-8",
    )
    expected_problems = {
        "invalid min-reclaim",
        "invalid max-reclaim",
        "invalid min-free",
        "invalid min-free-path",
        "invalid min-age",
        "invalid action-timeout",
        "invalid max-duration",
        "invalid lock-wait",
        "log-max-size without log",
        "invalid log-max-size",
        "log-format without log",
        "invalid log-format",
    }
    r_bad_txt = run_doc()
    assert r_bad_txt.returncode == 0, r_bad_txt
    bad_line = [ln for ln in r_bad_txt.stdout.decode("utf-8").splitlines() if "daily timer plan:" in ln]
    assert len(bad_line) == 1 and bad_line[0].startswith("WARN: daily timer plan: "), bad_line
    for prob in expected_problems:
        assert f"; {prob}" in bad_line[0], (prob, bad_line[0])

    r_bad_json = run_doc("--json")
    assert r_bad_json.returncode == 0, r_bad_json
    d_bad = json.loads(r_bad_json.stdout.decode("utf-8"))
    assert d_bad["daily_timer_plan"]["status"] == "warn", d_bad
    assert set(d_bad["daily_timer_plan"]["problems"]) == expected_problems, d_bad
    assert any("daily timer plan:" in w and "; invalid lock-wait" in w for w in d_bad["warnings"]), d_bad

    # 3. LINUX_CLEANER_MIN_FREE_PATH without LINUX_CLEANER_MIN_FREE warns with exact suffix.
    env_path.write_text("LINUX_CLEANER_MIN_FREE_PATH=/tmp\n", encoding="utf-8")
    r_mfp = run_doc("--json")
    assert r_mfp.returncode == 0, r_mfp
    d_mfp = json.loads(r_mfp.stdout.decode("utf-8"))
    assert d_mfp["daily_timer_plan"]["problems"] == ["min-free-path without min-free"], d_mfp

    # 3a. An unparseable or fractional LINUX_CLEANER_FREE_GOAL warns with an exact suffix,
    # and a valid goal satisfies LINUX_CLEANER_MIN_FREE_PATH the way LINUX_CLEANER_MIN_FREE does.
    for bad_goal in ("bad", "1.5G"):
        env_path.write_text(f"LINUX_CLEANER_FREE_GOAL={bad_goal}\n", encoding="utf-8")
        r_bgoal_txt = run_doc()
        assert r_bgoal_txt.returncode == 0, (bad_goal, r_bgoal_txt)
        bgoal_line = [ln for ln in r_bgoal_txt.stdout.decode("utf-8").splitlines() if "daily timer plan:" in ln]
        assert len(bgoal_line) == 1 and bgoal_line[0].startswith("WARN: daily timer plan: "), (bad_goal, bgoal_line)
        assert bgoal_line[0].endswith("; invalid free-goal"), (bad_goal, bgoal_line)
        r_bgoal_json = run_doc("--json")
        assert r_bgoal_json.returncode == 0, (bad_goal, r_bgoal_json)
        d_bgoal = json.loads(r_bgoal_json.stdout.decode("utf-8"))
        assert d_bgoal["daily_timer_plan"]["status"] == "warn", (bad_goal, d_bgoal)
        assert d_bgoal["daily_timer_plan"]["problems"] == ["invalid free-goal"], (bad_goal, d_bgoal)
    env_path.write_text("LINUX_CLEANER_FREE_GOAL=20G\nLINUX_CLEANER_MIN_FREE_PATH=/tmp\n", encoding="utf-8")
    r_goal_txt = run_doc()
    assert r_goal_txt.returncode == 0, r_goal_txt
    goal_line = [ln for ln in r_goal_txt.stdout.decode("utf-8").splitlines() if "daily timer plan:" in ln]
    assert len(goal_line) == 1 and goal_line[0].startswith("INFO: daily timer plan: "), goal_line
    r_goal_json = run_doc("--json")
    assert r_goal_json.returncode == 0, r_goal_json
    d_goal = json.loads(r_goal_json.stdout.decode("utf-8"))
    assert d_goal["daily_timer_plan"]["status"] == "ok", d_goal
    assert d_goal["daily_timer_plan"]["problems"] == [], d_goal

    # 3b. An inverted min/max reclaim pair is startup-fatal, so --doctor reports it.
    env_path.write_text("LINUX_CLEANER_MIN_RECLAIM=2G\nLINUX_CLEANER_MAX_RECLAIM=1G\n", encoding="utf-8")
    r_inv = run_doc("--json")
    assert r_inv.returncode == 0, r_inv
    d_inv = json.loads(r_inv.stdout.decode("utf-8"))
    assert d_inv["daily_timer_plan"]["problems"] == ["min-reclaim exceeds max-reclaim"], d_inv

    # 3c. LINUX_CLEANER_LOG is validated with the same expansion, canonicalization, and HOME confinement as log_operation.
    outside_link = root / "outside-log-link"
    outside_link.symlink_to("/tmp/outside-cleaner.log")
    existing_log_dir = root / "existing-log-dir"
    existing_log_dir.mkdir()
    existing_dir_link = root / "existing-dir-link"
    existing_dir_link.symlink_to(existing_log_dir)
    log_fifo = root / "log-fifo"
    os.mkfifo(log_fifo)
    for bad_log in (
        "/var/log/cleaner.log",
        "$HOME/absent/../ops.log",
        str(outside_link),
        "../outside.log",
        "~",
        "$HOME",
        ".",
        str(existing_log_dir),
        str(existing_dir_link),
        str(log_fifo),
    ):
        env_path.write_text(f"LINUX_CLEANER_LOG={bad_log}\n", encoding="utf-8")
        r_blog_txt = run_doc("--strict")
        assert r_blog_txt.returncode == 1, (bad_log, r_blog_txt)
        assert "; invalid log" in r_blog_txt.stdout.decode("utf-8"), (bad_log, r_blog_txt)
        r_blog_json = run_doc("--json", "--strict")
        assert r_blog_json.returncode == 1, (bad_log, r_blog_json)
        d_blog = json.loads(r_blog_json.stdout.decode("utf-8"))
        assert d_blog["daily_timer_plan"]["problems"] == ["invalid log"], (bad_log, d_blog)
    for good_log in ("~/.cache/linux-cleaner/ops.log", "ops.log"):
        env_path.write_text(f"LINUX_CLEANER_LOG={good_log}\n", encoding="utf-8")
        r_glog = run_doc("--json", "--strict")
        assert r_glog.returncode == 0, (good_log, r_glog)
        d_glog = json.loads(r_glog.stdout.decode("utf-8"))
        assert d_glog["daily_timer_plan"]["problems"] == [], (good_log, d_glog)

    # 4. Non-ASCII Arabic-Indic digits under tr_TR.UTF-8 fail integer and size checks.
    if has_tr_locale:
        env_path.write_bytes(
            b"LINUX_CLEANER_MIN_RECLAIM=\xd9\xa1G\n"
            b"LINUX_CLEANER_MIN_FREE=\xd9\xa1G\n"
            b"LINUX_CLEANER_MIN_AGE=\xd9\xa1\n"
            b"LINUX_CLEANER_ACTION_TIMEOUT=\xd9\xa1\n"
            b"LINUX_CLEANER_MAX_DURATION=\xd9\xa1\n"
            b"LINUX_CLEANER_LOCK_WAIT=\xd9\xa1\n"
            b"LINUX_CLEANER_LOG=$HOME/ops.log\n"
            b"LINUX_CLEANER_LOG_MAX_SIZE=\xd9\xa1M\n"
        )
        r_tr = run_doc("--json", locale="tr_TR.UTF-8")
        assert r_tr.returncode == 0, r_tr
        d_tr = json.loads(r_tr.stdout.decode("utf-8"))
        assert set(d_tr["daily_timer_plan"]["problems"]) == {
            "invalid min-reclaim",
            "invalid min-free",
            "invalid min-age",
            "invalid action-timeout",
            "invalid max-duration",
            "invalid lock-wait",
            "invalid log-max-size",
        }, d_tr

    # 5. Disabled clean timer suppresses validation output regardless of env contents.
    sc.write_text("#!/usr/bin/env bash\necho disabled; exit 1\n", encoding="utf-8")
    os.chmod(sc, 0o755)
    r_dis = run_doc("--json")
    assert r_dis.returncode == 0, r_dis
    assert json.loads(r_dis.stdout.decode("utf-8"))["daily_timer_plan"] is None

    # 6. CLI --lock-wait boundary behavior matches shared is_valid_lock_wait helper.
    for lw, exp_rc in [("0002147483647", 0), ("2147483648", 1)]:
        r_cli = subprocess.run(
            [cleaner, "--config", str(cfg), "--dry-run", "--lock-wait", lw],
            env=base_env, capture_output=True, check=False,
        )
        assert r_cli.returncode == exp_rc, (lw, r_cli)
PY
echo -e "${GREEN}PASS: --doctor validates startup-fatal scheduler env settings in daily timer plan.${NC}"

echo -e "\n${BOLD}Test Case: Doctor Flags Unusable Metrics File Paths Per Scheduler Unit${NC}"
python3 - "$CLEANER_SH" <<'PY'
import json
import os
import subprocess
import tempfile
from pathlib import Path

cleaner = os.path.abspath(os.sys.argv[1])

with tempfile.TemporaryDirectory() as td:
    root = Path(td)
    bin_dir = root / "bin"
    env_dir = root / ".config/linux-cleaner"
    work_dir = root / "work"
    metrics_dir = root / "metrics"
    state_dir = root / ".local/state/linux-cleaner"
    for d in (bin_dir, env_dir, work_dir, metrics_dir, state_dir):
        d.mkdir(parents=True)
    cfg = root / "doc.conf"
    cfg.write_text(f"safe|Target|{work_dir}|desc|0||\n", encoding="utf-8")
    sc = bin_dir / "systemctl"
    sc.write_text(
        "#!/usr/bin/env bash\n"
        "if [[ \"${1:-}\" == --user && \"${2:-}\" == is-enabled && \"${3:-}\" == linux-cleaner-clean.timer ]]; then\n"
        "  echo enabled; exit 0\n"
        "fi\n"
        "echo disabled; exit 1\n",
        encoding="utf-8",
    )
    os.chmod(sc, 0o755)
    base_env = {
        "HOME": str(root),
        "XDG_CONFIG_HOME": str(root / ".config"),
        "XDG_STATE_HOME": str(root / ".local/state"),
        "PATH": f"{bin_dir}:{os.environ.get('PATH', '')}",
        "TMPDIR": os.environ.get("TMPDIR", "/tmp"),
    }
    env_path = env_dir / "env"
    mon_path = env_dir / "monitor.env"

    def run_doc(*extra):
        return subprocess.run(
            [cleaner, "--config", str(cfg), "--doctor", *extra],
            env=dict(base_env), capture_output=True, check=False,
        )

    def clear_envs():
        for p in (env_path, mon_path):
            if p.exists():
                p.unlink()

    def write_env(path, key, value):
        clear_envs()
        path.write_text(f"{key}={value}\n", encoding="utf-8")

    target_file = metrics_dir / "target.prom"
    target_file.write_text("", encoding="utf-8")
    file_link = root / "file-link.prom"
    file_link.symlink_to(target_file)
    dir_link = root / "metrics-link"
    dir_link.symlink_to(metrics_dir)
    readonly_dir = root / "readonly"
    readonly_dir.mkdir()
    os.chmod(readonly_dir, 0o555)
    bad_values = [
        "relative.prom",
        "$HOME/metrics/run.prom",
        f"{metrics_dir}/",
        str(file_link),
        str(metrics_dir),
        str(root / "absent" / "run.prom"),
        str(dir_link / "run.prom"),
        str(state_dir / "history.tsv"),
        str(state_dir / "last-report.txt"),
    ]
    if os.geteuid() != 0:
        bad_values.append(str(readonly_dir / "run.prom"))

    try:
        # 1. The clean unit writes LINUX_CLEANER_METRICS_FILE: each refused path warns on the plan line.
        for bad in bad_values:
            write_env(env_path, "LINUX_CLEANER_METRICS_FILE", bad)
            r_txt = run_doc()
            assert r_txt.returncode == 0, (bad, r_txt)
            plan = [ln for ln in r_txt.stdout.decode("utf-8").splitlines() if "daily timer plan:" in ln]
            assert len(plan) == 1 and plan[0].startswith("WARN: daily timer plan: "), (bad, plan)
            assert plan[0].endswith("; invalid metrics-file"), (bad, plan)
            r_json = run_doc("--json", "--strict")
            assert r_json.returncode == 1, (bad, r_json)
            d = json.loads(r_json.stdout.decode("utf-8"))
            assert d["daily_timer_plan"]["status"] == "warn", (bad, d)
            assert d["daily_timer_plan"]["problems"] == ["invalid metrics-file"], (bad, d)
            # The clean unit never writes preview metrics: the same path there gives no label.
            write_env(env_path, "LINUX_CLEANER_PREVIEW_METRICS_FILE", bad)
            d_neg = json.loads(run_doc("--json").stdout.decode("utf-8"))
            assert d_neg["daily_timer_plan"]["problems"] == [], (bad, d_neg)

        # 2. The monitor unit writes LINUX_CLEANER_PREVIEW_METRICS_FILE.
        for bad in bad_values:
            write_env(mon_path, "LINUX_CLEANER_PREVIEW_METRICS_FILE", bad)
            r_txt = run_doc()
            assert r_txt.returncode == 0, (bad, r_txt)
            assert f"WARN: monitor env: {mon_path} (invalid preview-metrics-file)" in r_txt.stdout.decode("utf-8"), (bad, r_txt)
            r_json = run_doc("--json", "--strict")
            assert r_json.returncode == 1, (bad, r_json)
            d = json.loads(r_json.stdout.decode("utf-8"))
            assert d["monitor_env"]["status"] == "warn", (bad, d)
            assert d["monitor_env"]["problems"] == ["invalid preview-metrics-file"], (bad, d)
            assert d["daily_timer_plan"]["problems"] == [], (bad, d)
            # The monitor unit never writes cleanup metrics: the same path there gives no label.
            write_env(mon_path, "LINUX_CLEANER_METRICS_FILE", bad)
            d_neg = json.loads(run_doc("--json").stdout.decode("utf-8"))
            assert d_neg["monitor_env"]["status"] == "ok" and d_neg["monitor_env"]["problems"] == [], (bad, d_neg)

        # 3. monitor.env naming one file for both keys makes the monitor run skip its preview export.
        for other in (f"{metrics_dir}/same.prom", f"{metrics_dir}/./same.prom"):
            clear_envs()
            mon_path.write_text(
                f"LINUX_CLEANER_PREVIEW_METRICS_FILE={metrics_dir}/same.prom\n"
                f"LINUX_CLEANER_METRICS_FILE={other}\n",
                encoding="utf-8",
            )
            r_txt = run_doc()
            assert f"WARN: monitor env: {mon_path} (preview-metrics-file equals metrics-file)" in r_txt.stdout.decode("utf-8"), (other, r_txt)
            d = json.loads(run_doc("--json").stdout.decode("utf-8"))
            assert d["monitor_env"]["problems"] == ["preview-metrics-file equals metrics-file"], (other, d)
            # The clean unit writes only the cleanup metrics, so one file for both keys is fine there.
            mon_path.rename(env_path)
            d_clean = json.loads(run_doc("--json").stdout.decode("utf-8"))
            assert d_clean["daily_timer_plan"]["problems"] == [], (other, d_clean)

        # 4. Valid paths give no label and the audit creates no file.
        clear_envs()
        env_path.write_text(f"LINUX_CLEANER_METRICS_FILE={metrics_dir}/cleanup.prom\n", encoding="utf-8")
        mon_path.write_text(
            f"LINUX_CLEANER_PREVIEW_METRICS_FILE={metrics_dir}/preview.prom\n"
            f"LINUX_CLEANER_METRICS_FILE={metrics_dir}/cleanup.prom\n",
            encoding="utf-8",
        )
        r_ok = run_doc("--json", "--strict")
        assert r_ok.returncode == 0, r_ok
        d_ok = json.loads(r_ok.stdout.decode("utf-8"))
        assert d_ok["daily_timer_plan"]["status"] == "ok" and d_ok["daily_timer_plan"]["problems"] == [], d_ok
        assert d_ok["monitor_env"]["status"] == "ok" and d_ok["monitor_env"]["problems"] == [], d_ok
        r_ok_txt = run_doc("--strict")
        assert r_ok_txt.returncode == 0, r_ok_txt
        assert sorted(p.name for p in metrics_dir.iterdir()) == ["target.prom"], list(metrics_dir.iterdir())
        assert list(readonly_dir.iterdir()) == [], list(readonly_dir.iterdir())
        assert not (root / "absent").exists()
    finally:
        os.chmod(readonly_dir, 0o755)
PY
echo -e "${GREEN}PASS: --doctor flags unusable metrics file paths for the unit that writes them.${NC}"

# Positive LINUX_CLEANER_ACTION_TIMEOUT requires timeout(1) and positive
# LINUX_CLEANER_LOCK_WAIT requires flock; --doctor probes timeout alongside the
# other tools and flags missing tools for the clean-timer env (monitor.env runs a dry run and needs neither).
echo -e "\n${BOLD}Test Case: Doctor Flags Scheduler Env Action-Timeout Or Lock-Wait Missing Tool${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$TEST_ENV_DIR" "$MOCK_HOME" <<'PY'; then
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

cleaner, test_env, mock_home = sys.argv[1:]
root = Path(test_env) / "doctor_tool_deps"
home = Path(mock_home)
base_bin = root / "base_bin"
timeout_bin = root / "timeout_bin"
flock_bin = root / "flock_bin"
env_dir = home / ".config/linux-cleaner"
work_dir = root / "work"
for p in (base_bin, timeout_bin, flock_bin, env_dir, work_dir):
    p.mkdir(parents=True, exist_ok=True)

cfg = root / "doc.conf"
cfg.write_text(f"safe|Target|{work_dir}|desc|0||\n", encoding="utf-8")

for util in (
    "bash", "env", "du", "stat", "find", "realpath", "mktemp", "rm", "id",
    "dirname", "basename", "tr", "sed", "awk", "cut", "sort", "tail",
    "cat", "date", "chmod", "mkdir", "mv", "cp", "rmdir",
):
    real = shutil.which(util)
    if real:
        (base_bin / util).symlink_to(real)

for stub_name in ("pgrep", "git"):
    stub = base_bin / stub_name
    stub.write_text("#!/usr/bin/env bash\nexit 0\n", encoding="utf-8")
    stub.chmod(0o755)

sc = base_bin / "systemctl"
sc.write_text(
    "#!/usr/bin/env bash\n"
    'if [[ "${1:-}" == --user && "${2:-}" == is-enabled && "${3:-}" == linux-cleaner-clean.timer ]]; then\n'
    "  echo enabled; exit 0\n"
    "fi\n"
    "echo disabled; exit 1\n",
    encoding="utf-8",
)
sc.chmod(0o755)

real_timeout = shutil.which("timeout")
if real_timeout:
    (timeout_bin / "timeout").symlink_to(real_timeout)
else:
    t_stub = timeout_bin / "timeout"
    t_stub.write_text('#!/usr/bin/env bash\nwhile [[ "${1:-}" == -* ]]; do shift; done\nshift\nexec "$@"\n', encoding="utf-8")
    t_stub.chmod(0o755)

real_flock = shutil.which("flock")
if real_flock:
    (flock_bin / "flock").symlink_to(real_flock)
else:
    f_stub = flock_bin / "flock"
    f_stub.write_text("#!/usr/bin/env bash\nexit 0\n", encoding="utf-8")
    f_stub.chmod(0o755)

env_path = env_dir / "env"
mon_path = env_dir / "monitor.env"

def run_doc(*extra, with_timeout=True, with_flock=True):
    path_parts = [str(base_bin)]
    if with_timeout:
        path_parts.insert(0, str(timeout_bin))
    if with_flock:
        path_parts.insert(0, str(flock_bin))
    env = {
        "HOME": str(home),
        "XDG_CONFIG_HOME": str(home / ".config"),
        "XDG_STATE_HOME": str(home / ".local/state"),
        "PATH": ":".join(path_parts),
        "TMPDIR": os.environ.get("TMPDIR", "/tmp"),
        "NO_COLOR": "1",
    }
    return subprocess.run(
        [str(base_bin / "bash"), cleaner, "--config", str(cfg), "--doctor", *extra],
        env=env, capture_output=True, text=True, check=False,
    )

# 1. Both timeout and flock present: positive values pass --doctor --strict cleanly.
env_path.write_text(
    "LINUX_CLEANER_ACTION_TIMEOUT=1800\n"
    "LINUX_CLEANER_LOCK_WAIT=005\n",
    encoding="utf-8",
)
r_both_txt = run_doc("--strict")
assert r_both_txt.returncode == 0, r_both_txt
assert f"OK: timeout: {timeout_bin / 'timeout'}" in r_both_txt.stdout, r_both_txt.stdout
assert f"OK: flock: {flock_bin / 'flock'}" in r_both_txt.stdout, r_both_txt.stdout
assert "action-timeout requires timeout" not in r_both_txt.stdout, r_both_txt.stdout
assert "lock-wait requires flock" not in r_both_txt.stdout, r_both_txt.stdout

r_both_json = run_doc("--strict", "--json")
assert r_both_json.returncode == 0, r_both_json
d_both = json.loads(r_both_json.stdout)
assert d_both["ready"] is True and d_both["exit_code"] == 0, d_both
assert d_both["tools"]["timeout"] == {"available": True, "path": str(timeout_bin / "timeout")}, d_both["tools"]
assert d_both["tools"]["flock"] == {"available": True, "path": str(flock_bin / "flock")}, d_both["tools"]
assert d_both["daily_timer_plan"]["status"] == "ok" and d_both["daily_timer_plan"]["problems"] == [], d_both
assert d_both["warnings"] == [], d_both

# 2. timeout hidden + zero action-timeout: INFO note only, --doctor --strict stays ready.
env_path.write_text("LINUX_CLEANER_ACTION_TIMEOUT=000\n", encoding="utf-8")
r_zero_t_txt = run_doc("--strict", with_timeout=False, with_flock=True)
assert r_zero_t_txt.returncode == 0, r_zero_t_txt
assert "INFO: timeout: not found (--action-timeout unavailable)" in r_zero_t_txt.stdout, r_zero_t_txt.stdout
r_zero_t_json = run_doc("--strict", "--json", with_timeout=False, with_flock=True)
assert r_zero_t_json.returncode == 0, r_zero_t_json
d_zero_t = json.loads(r_zero_t_json.stdout)
assert d_zero_t["ready"] is True and d_zero_t["tools"]["timeout"] == {"available": False, "path": None}, d_zero_t
assert d_zero_t["daily_timer_plan"]["problems"] == [] and d_zero_t["warnings"] == [], d_zero_t

# 3. timeout hidden + positive action-timeout in timer env: --doctor --strict exits 1 naming the problem.
for val in ("1800", "0030"):
    env_path.write_text(f"LINUX_CLEANER_ACTION_TIMEOUT={val}\n", encoding="utf-8")
    r_nt_txt = run_doc("--strict", with_timeout=False, with_flock=True)
    assert r_nt_txt.returncode == 1, (val, r_nt_txt)
    assert "INFO: timeout: not found (--action-timeout unavailable)" in r_nt_txt.stdout, r_nt_txt.stdout
    assert "; action-timeout requires timeout" in r_nt_txt.stdout, r_nt_txt.stdout
    r_nt_json = run_doc("--strict", "--json", with_timeout=False, with_flock=True)
    assert r_nt_json.returncode == 1, (val, r_nt_json)
    d_nt = json.loads(r_nt_json.stdout)
    assert d_nt["ready"] is False and d_nt["exit_code"] == 1, d_nt
    assert d_nt["tools"]["timeout"] == {"available": False, "path": None}, d_nt["tools"]
    assert d_nt["daily_timer_plan"]["status"] == "warn", d_nt["daily_timer_plan"]
    assert d_nt["daily_timer_plan"]["problems"] == ["action-timeout requires timeout"], d_nt["daily_timer_plan"]
    assert any("action-timeout requires timeout" in w for w in d_nt["warnings"]), d_nt["warnings"]

# 4. timeout hidden + invalid action-timeout reports only invalid action-timeout.
env_path.write_text("LINUX_CLEANER_ACTION_TIMEOUT=30s\n", encoding="utf-8")
d_bad_t = json.loads(run_doc("--json", with_timeout=False, with_flock=True).stdout)
assert d_bad_t["daily_timer_plan"]["problems"] == ["invalid action-timeout"], d_bad_t

# 5. timeout hidden + positive action-timeout in monitor.env: the monitor unit runs a dry
# run, which needs no timeout(1), so monitor.env gets no prerequisite problem.
env_path.unlink()
mon_path.write_text("LINUX_CLEANER_ACTION_TIMEOUT=1800\n", encoding="utf-8")
r_mon_t_txt = run_doc("--strict", with_timeout=False, with_flock=True)
assert "requires timeout" not in r_mon_t_txt.stdout, r_mon_t_txt.stdout
d_mon_t = json.loads(run_doc("--strict", "--json", with_timeout=False, with_flock=True).stdout)
assert d_mon_t["monitor_env"]["status"] == "ok" and d_mon_t["monitor_env"]["problems"] == [], d_mon_t
mon_path.unlink()

# 6. flock hidden + zero lock-wait does not add lock-wait requires flock.
env_path.write_text("LINUX_CLEANER_LOCK_WAIT=000\n", encoding="utf-8")
d_zero_f = json.loads(run_doc("--json", with_timeout=True, with_flock=False).stdout)
assert d_zero_f["tools"]["flock"] == {"available": False, "path": None}, d_zero_f["tools"]
assert d_zero_f["daily_timer_plan"]["status"] == "ok" and d_zero_f["daily_timer_plan"]["problems"] == [], d_zero_f

# 7. flock hidden + positive lock-wait in timer env: --doctor --strict exits 1 naming the problem.
for val in ("5", "005"):
    env_path.write_text(f"LINUX_CLEANER_LOCK_WAIT={val}\n", encoding="utf-8")
    r_nf_txt = run_doc("--strict", with_timeout=True, with_flock=False)
    assert r_nf_txt.returncode == 1, (val, r_nf_txt)
    assert "; lock-wait requires flock" in r_nf_txt.stdout, r_nf_txt.stdout
    r_nf_json = run_doc("--strict", "--json", with_timeout=True, with_flock=False)
    assert r_nf_json.returncode == 1, (val, r_nf_json)
    d_nf = json.loads(r_nf_json.stdout)
    assert d_nf["ready"] is False and d_nf["exit_code"] == 1, d_nf
    assert d_nf["tools"]["flock"] == {"available": False, "path": None}, d_nf["tools"]
    assert d_nf["daily_timer_plan"]["status"] == "warn", d_nf["daily_timer_plan"]
    assert d_nf["daily_timer_plan"]["problems"] == ["lock-wait requires flock"], d_nf["daily_timer_plan"]
    assert any("lock-wait requires flock" in w for w in d_nf["warnings"]), d_nf["warnings"]

# 8. flock hidden + invalid lock-wait reports only invalid lock-wait.
env_path.write_text("LINUX_CLEANER_LOCK_WAIT=2147483648\n", encoding="utf-8")
d_bad_f = json.loads(run_doc("--json", with_timeout=True, with_flock=False).stdout)
assert d_bad_f["daily_timer_plan"]["problems"] == ["invalid lock-wait"], d_bad_f

# 9. flock hidden + positive lock-wait in monitor.env: the monitor's dry run takes no
# lock, so monitor.env gets no prerequisite problem.
env_path.unlink()
mon_path.write_text("LINUX_CLEANER_LOCK_WAIT=5\n", encoding="utf-8")
r_mon_f_txt = run_doc("--strict", with_timeout=True, with_flock=False)
assert "lock-wait requires flock" not in r_mon_f_txt.stdout, r_mon_f_txt.stdout
d_mon_f = json.loads(run_doc("--strict", "--json", with_timeout=True, with_flock=False).stdout)
assert d_mon_f["monitor_env"]["status"] == "ok" and d_mon_f["monitor_env"]["problems"] == [], d_mon_f
PY
  echo -e "${RED}FAIL: --doctor did not probe timeout(1) or flag missing timeout/flock for scheduler env settings.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --doctor probes timeout(1) and flags scheduler env positive action-timeout/lock-wait lacking timeout/flock.${NC}"

# U-183: --strict fails with exit 1 (and JSON ready: false, exit_code: 1) whenever --doctor emits any warning.
echo -e "\n${BOLD}Test Case: Doctor Strict Mode${NC}"
if ! python3 - "$CLEANER_SH" <<'PY'; then
import json, os, pathlib, subprocess, sys, tempfile

cleaner = sys.argv[1]
with tempfile.TemporaryDirectory() as td:
    root = pathlib.Path(td)
    bin_dir = root / "bin"
    cfg_dir = root / ".config" / "linux-cleaner"
    state_dir = root / ".local" / "state" / "linux-cleaner"
    work = root / "work"
    for p in (bin_dir, cfg_dir, state_dir, work):
        p.mkdir(parents=True)
    cfg = root / "c.conf"
    cfg.write_text(f"safe|T|{work}|desc|0||\n", encoding="utf-8")

    for cmd in ("pgrep", "flock", "git"):
        exe = bin_dir / cmd
        exe.write_text("#!/usr/bin/env bash\nexit 0\n", encoding="utf-8")
        os.chmod(exe, 0o755)
    # Minimal systemctl reporting disabled timers; omit notify-send and keep sudo -n failing to prove INFO notes stay non-fatal.
    sc = bin_dir / "systemctl"
    sc.write_text("#!/usr/bin/env bash\necho disabled\nexit 1\n", encoding="utf-8")
    os.chmod(sc, 0o755)
    sudo_shim = bin_dir / "sudo"
    sudo_shim.write_text("#!/usr/bin/env bash\nexit 1\n", encoding="utf-8")
    os.chmod(sudo_shim, 0o755)

    # Provide only POSIX/coreutils on PATH so optional notify-send absence does not trigger warnings.
    clean_path = f"{bin_dir}:{os.environ['PATH']}"
    env = {
        "HOME": str(root),
        "XDG_CONFIG_HOME": str(root / ".config"),
        "XDG_STATE_HOME": str(root / ".local" / "state"),
        "PATH": clean_path,
        "TMPDIR": os.environ.get("TMPDIR", "/tmp"),
        "NO_COLOR": "1",
    }

    def run_cmd(*args):
        return subprocess.run([cleaner, *args], env=env, capture_output=True, text=True, check=False)

    # 1. --strict without --doctor fails closed before lock/cleanup across invocations.
    for bad_args in (["--strict"], ["--config", str(cfg), "--strict", "--clean"], ["--strict", "--report"], ["--strict", "--restore", "2026-01-01_00-00-00"]):
        r_bad = run_cmd(*bad_args)
        assert r_bad.returncode == 1 and "--strict applies only to --doctor" in r_bad.stderr, (bad_args, r_bad)

    # 2. Zero warnings -> --doctor --strict [--json] exits 0 with ready=True and exit_code=0.
    r_ok_txt = run_cmd("--config", str(cfg), "--doctor", "--strict")
    assert r_ok_txt.returncode == 0, r_ok_txt
    r_ok_json = run_cmd("--config", str(cfg), "--doctor", "--strict", "--json")
    assert r_ok_json.returncode == 0, r_ok_json
    d_ok = json.loads(r_ok_json.stdout)
    assert d_ok["warnings"] == [] and d_ok["ready"] is True and d_ok["exit_code"] == 0, d_ok

    # Invalid report storage alone fails strict doctor, even for dangling links.
    def assert_report_warning(detail):
        r = run_cmd("--config", str(cfg), "--doctor", "--strict", "--json")
        assert r.returncode == 1, r
        d = json.loads(r.stdout)
        assert d["ready"] is False and d["exit_code"] == 1, d
        assert d["warnings"] == [f"last cleanup: {detail}"], d["warnings"]
        last = d["last_cleanup"]
        assert last["status"] == "warn" and last["saved"] is None and last["result"] is None, last

    # The run history follows the same state path: a report-only problem leaves it
    # readable, a state path problem is one root cause reported once, above.
    def assert_run_history(status, text_line):
        d = json.loads(run_cmd("--config", str(cfg), "--doctor", "--json").stdout)
        assert d["run_history"] == {"status": status, "runs": None, "last_success": None}, d["run_history"]
        r_txt = run_cmd("--config", str(cfg), "--doctor")
        assert [ln for ln in r_txt.stdout.splitlines() if ": run history: " in ln] == [text_line], r_txt.stdout

    report = state_dir / "last-report.txt"
    report.mkdir()
    assert_report_warning("report is not a regular file")
    assert_run_history("none_recorded", "INFO: run history: none recorded")
    report.rmdir()
    report.symlink_to(root / "missing-report")
    assert_report_warning("report is symlinked")
    assert_run_history("none_recorded", "INFO: run history: none recorded")
    report.unlink()
    state_dir.rmdir()
    state_dir.symlink_to(root / "missing-state")
    assert_report_warning("state directory is symlinked")
    assert_run_history("unavailable", "INFO: run history: unavailable (state path reported above)")
    state_dir.unlink()
    state_dir.touch()
    assert_report_warning("state path is not a searchable directory")
    assert_run_history("unavailable", "INFO: run history: unavailable (state path reported above)")
    state_dir.unlink()
    state_dir.mkdir()

    # 3. Any warning (quarantine_retention, daily_timer_plan, monitor_env, last_cleanup, symlinked quarantine)
    # makes --doctor --strict exit 1 with ready=False, exit_code=1 while plain --doctor keeps exit 0.
    (cfg_dir / "monitor.env").write_text("LINUX_CLEANER_ONLY_PATH=/tmp\nLINUX_CLEANER_TRASH_KEEP_DAYS=7\n", encoding="utf-8")
    r_warn_plain = run_cmd("--config", str(cfg), "--doctor", "--json")
    assert r_warn_plain.returncode == 0, r_warn_plain
    dw_plain = json.loads(r_warn_plain.stdout)
    assert len(dw_plain["warnings"]) >= 1 and dw_plain["ready"] is True and dw_plain["exit_code"] == 0, dw_plain

    r_warn_strict = run_cmd("--config", str(cfg), "--doctor", "--strict", "--json")
    assert r_warn_strict.returncode == 1, r_warn_strict
    dw_strict = json.loads(r_warn_strict.stdout)
    assert dw_strict["warnings"] == dw_plain["warnings"] and dw_strict["ready"] is False and dw_strict["exit_code"] == 1, dw_strict

    r_warn_strict_txt = run_cmd("--config", str(cfg), "--doctor", "--strict")
    assert r_warn_strict_txt.returncode == 1 and "WARN: monitor env:" in r_warn_strict_txt.stdout, r_warn_strict_txt

    # 4. Also verify symlinked quarantine directory fails --strict cleanly on its own.
    (cfg_dir / "monitor.env").unlink()
    q_parent = root / ".cache" / "linux-cleaner"
    q_parent.mkdir(parents=True)
    (q_parent / "quarantine").symlink_to("/tmp/nonexistent-q")
    r_q_strict = run_cmd("--config", str(cfg), "--doctor", "--strict", "--json")
    assert r_q_strict.returncode == 1, r_q_strict
    dq = json.loads(r_q_strict.stdout)
    assert dq["ready"] is False and dq["exit_code"] == 1 and any("symlinked quarantine" in w for w in dq["warnings"]), dq
PY
  echo -e "${RED}FAIL: Doctor Strict Mode checks failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --doctor --strict fails closed on diagnostic warnings while preserving default --doctor behavior.${NC}"

echo -e "\n${BOLD}Test Case: No Sudo Mode (--no-sudo / LINUX_CLEANER_NO_SUDO)${NC}"
if ! python3 - "$CLEANER_SH" <<'PY'; then
import json
import os
import shutil
import stat
import subprocess
import sys
import tempfile
from pathlib import Path

cleaner = sys.argv[1]
root = Path(tempfile.mkdtemp(prefix="test_no_sudo_"))
try:
    bin_dir = root / "bin"
    bin_dir.mkdir()
    sudo_log = root / "sudo.log"
    apt_log = root / "apt.log"

    sudo_shim = bin_dir / "sudo"
    sudo_shim.write_text(
        f"#!/usr/bin/env bash\n"
        f"echo \"CALLED $*\" >> {str(sudo_log)!r}\n"
        f"if [[ \"${{1:-}}\" == -n || \"${{1:-}}\" == -v ]]; then exit 0; fi\n"
        f"\"$@\"\n",
        encoding="utf-8",
    )
    sudo_shim.chmod(0o755)

    apt_shim = bin_dir / "apt-get"
    apt_shim.write_text(f"#!/usr/bin/env bash\necho \"APT $*\" >> {str(apt_log)!r}\nexit 0\n", encoding="utf-8")
    apt_shim.chmod(0o755)

    user_cache = root / "home" / "user_cache"
    user_cache.mkdir(parents=True)
    (user_cache / "item.tmp").write_text("user payload\n", encoding="utf-8")
    user_cache_bytes = int(subprocess.check_output(["du", "-sb", str(user_cache)], text=True).split()[0])

    ro_parent = root / "ro_parent"
    root_priv = ro_parent / "priv"
    root_priv.mkdir(parents=True)
    (root_priv / "secret.bin").write_text("root payload\n", encoding="utf-8")
    os.chmod(root_priv, 0o000)
    os.chmod(ro_parent, 0o555)

    apt_cache = root / "apt_cache"
    apt_cache.mkdir()
    (apt_cache / "pkg.deb").write_bytes(b"a" * 8192)

    cfg = root / "c.conf"
    cfg.write_text(
        f"safe|UserCache|{user_cache}|user|0||\n"
        f"safe|RootPriv|{root_priv}|root|0||\n"
        f"safe|AptClean|{apt_cache}|root|0||action:apt_clean\n",
        encoding="utf-8",
    )

    base_env = {
        "HOME": str(root / "home"),
        "XDG_CONFIG_HOME": str(root / ".config"),
        "XDG_CACHE_HOME": str(root / ".cache"),
        "XDG_STATE_HOME": str(root / ".local" / "state"),
        "PATH": f"{bin_dir}:{os.environ['PATH']}",
        "TMPDIR": os.environ.get("TMPDIR", "/tmp"),
        "NO_COLOR": "1",
    }

    def run_cmd(*args, extra_env=None):
        env = dict(base_env)
        if extra_env:
            env.update(extra_env)
        return subprocess.run([cleaner, *args], env=env, capture_output=True, text=True, check=False)

    # 1. Dry-run with CLI --no-sudo and env LINUX_CLEANER_NO_SUDO=1 never probes sudo,
    #    reports root targets skipped ("requires root"), keeps their bytes out of totals,
    #    and replays --no-sudo in Next: when a user target is cleanable.
    for label, args, xenv in (
        ("cli", ["--config", str(cfg), "--dry-run", "--no-sudo"], None),
        ("env", ["--config", str(cfg), "--dry-run"], {"LINUX_CLEANER_NO_SUDO": "1"}),
    ):
        r_dry = run_cmd(*args, extra_env=xenv)
        assert r_dry.returncode == 0, (label, r_dry)
        assert not sudo_log.exists(), (label, sudo_log.read_text() if sudo_log.exists() else "")
        assert not apt_log.exists(), (label, apt_log.read_text() if apt_log.exists() else "")
        assert "--no-sudo" in r_dry.stdout, (label, r_dry.stdout)
        assert "[ROOT]" not in r_dry.stdout, (label, r_dry.stdout)
        assert "[SKIP] RootPriv: skipped: requires root." in r_dry.stdout, (label, r_dry.stdout)
        assert "[SKIP] AptClean: skipped: requires root." in r_dry.stdout, (label, r_dry.stdout)

        r_json = run_cmd(*args, "--json", extra_env=xenv)
        assert r_json.returncode == 0, (label, r_json)
        doc = json.loads(r_json.stdout)
        by_name = {t["name"]: t for t in doc["targets"]}
        assert by_name["UserCache"]["status"] == "found" and by_name["UserCache"]["bytes"] == user_cache_bytes, (label, doc)
        for rname in ("RootPriv", "AptClean"):
            assert by_name[rname]["status"] == "skipped", (label, rname, by_name[rname])
            assert by_name[rname]["reason"] == "requires root", (label, rname, by_name[rname])
            assert by_name[rname]["bytes"] == 0, (label, rname, by_name[rname])
        assert doc["total_reclaimable_bytes"] == user_cache_bytes, (label, doc)
        assert doc["would_skip"] is None, (label, doc)

    # Root-only dry-run under --no-sudo skips with nothing_to_clean, exits 0 under --exit-code,
    # and prints no Next: suggestion; root bytes also cannot satisfy --min-reclaim.
    r_root_only_txt = run_cmd("--config", str(cfg), "--dry-run", "--no-sudo", "--only-target", "AptClean", "--exit-code")
    assert r_root_only_txt.returncode == 0, r_root_only_txt
    assert "[ROOT]" not in r_root_only_txt.stdout and "Next:" not in r_root_only_txt.stdout, r_root_only_txt.stdout
    assert "[SKIP] AptClean: skipped: requires root." in r_root_only_txt.stdout, r_root_only_txt.stdout

    r_root_only_json = run_cmd("--config", str(cfg), "--dry-run", "--no-sudo", "--only-target", "AptClean", "--exit-code", "--json")
    assert r_root_only_json.returncode == 0, r_root_only_json
    doc_ro = json.loads(r_root_only_json.stdout)
    assert doc_ro["total_reclaimable_bytes"] == 0 and doc_ro["would_skip"] == "nothing_to_clean", doc_ro
    assert len(doc_ro["targets"]) == 1 and doc_ro["targets"][0]["status"] == "skipped" and doc_ro["targets"][0]["reason"] == "requires root" and doc_ro["targets"][0]["bytes"] == 0, doc_ro

    r_min = run_cmd("--config", str(cfg), "--dry-run", "--no-sudo", "--min-reclaim", "6K", "--exit-code", "--json")
    assert r_min.returncode == 0, r_min
    doc_min = json.loads(r_min.stdout)
    assert doc_min["total_reclaimable_bytes"] == user_cache_bytes and doc_min["would_skip"] == "skipped_below_min_reclaim", doc_min
    assert not sudo_log.exists() and not apt_log.exists()

    # 2. Live --clean --trash --force --no-sudo quarantines user cache, skips root target and root action, never invokes sudo or apt-get.
    r_clean = run_cmd("--config", str(cfg), "--clean", "--trash", "--force", "--no-sudo")
    assert r_clean.returncode == 0, r_clean
    assert not user_cache.exists(), "user_cache should have been quarantined"
    assert not sudo_log.exists(), "sudo must never be called under --no-sudo"
    assert not apt_log.exists(), "apt-get action must not run under --no-sudo"
    assert "skipping 'RootPriv'" in r_clean.stderr and "skipping 'AptClean'" in r_clean.stderr, r_clean.stderr
    assert "requires root privileges" in r_clean.stderr, r_clean.stderr
    assert "Skipped (requires root): RootPriv, AptClean" in r_clean.stdout, r_clean.stdout

    # 3a. --restore --dry-run [--no-sudo] [--json] reports requires root / requires_root
    #     for non-already-restored use_sudo=true records only when --no-sudo is set.
    q_root = root / "home" / ".cache" / "linux-cleaner" / "quarantine"
    prev_sess = q_root / "20990101_000001"
    prev_sess.mkdir()
    (prev_sess / "0_user_full").mkdir()
    (prev_sess / "0_user_full" / "u.txt").write_text("u\n", encoding="utf-8")
    (prev_sess / "1_root_full").mkdir()
    (prev_sess / "1_root_full" / "r.txt").write_text("r\n", encoding="utf-8")
    (prev_sess / "2_root_aged").mkdir()
    (prev_sess / "2_root_aged" / "a.tmp").write_text("a\n", encoding="utf-8")
    (prev_sess / "4_root_aged_done").mkdir()
    (prev_sess / "5_root_collide").mkdir()
    (prev_sess / "5_root_collide" / "c.txt").write_text("c\n", encoding="utf-8")

    p_user_full = root / "home" / "prev_user_full"
    p_root_full = root / "home" / "prev_root_full"
    p_root_aged = root / "home" / "prev_root_aged"
    p_root_done = root / "home" / "prev_root_done"
    p_root_done.mkdir()
    p_root_aged_done = root / "home" / "prev_root_aged_done"
    p_root_collide = root / "home" / "prev_root_collide"
    p_root_collide.write_text("existing\n", encoding="utf-8")

    (prev_sess / "quarantine.meta").write_text(
        f"full|0_user_full|{p_user_full}|false|1000|1000\n"
        f"full|1_root_full|{p_root_full}|true|0|0\n"
        f"aged|2_root_aged|{p_root_aged}|true|0|0\n"
        f"full|3_root_done|{p_root_done}|true|0|0\n"
        f"aged-restored|4_root_aged_done|{p_root_aged_done}|true|0|0\n"
        f"full|5_root_collide|{p_root_collide}|true|0|0\n",
        encoding="utf-8",
    )
    prev_mtime_before = prev_sess.stat().st_mtime_ns

    # Baseline without --no-sudo: byte-identical schema (no no_sudo / requires_root keys).
    r_prev_base_txt = run_cmd("--restore", prev_sess.name, "--dry-run")
    assert r_prev_base_txt.returncode == 0, r_prev_base_txt
    assert f"would restore  {p_user_full}" in r_prev_base_txt.stdout, r_prev_base_txt.stdout
    assert f"would restore  {p_root_full}" in r_prev_base_txt.stdout, r_prev_base_txt.stdout
    assert f"would restore  {p_root_aged}" in r_prev_base_txt.stdout, r_prev_base_txt.stdout
    assert f"already restored  {p_root_done}" in r_prev_base_txt.stdout, r_prev_base_txt.stdout
    assert f"already restored  {p_root_aged_done}" in r_prev_base_txt.stdout, r_prev_base_txt.stdout
    assert f"conflict  {p_root_collide}" in r_prev_base_txt.stdout, r_prev_base_txt.stdout
    assert "requires root" not in r_prev_base_txt.stdout, r_prev_base_txt.stdout

    r_prev_base_json = run_cmd("--restore", prev_sess.name, "--dry-run", "--json")
    assert r_prev_base_json.returncode == 0, r_prev_base_json
    dj_base = json.loads(r_prev_base_json.stdout)
    assert "no_sudo" not in dj_base, dj_base
    assert set(dj_base["counts"].keys()) == {
        "would_restore", "already_restored", "missing", "unknown_type", "conflict", "invalid_record"
    }, dj_base
    assert [r["status"] for r in dj_base["records"]] == [
        "would_restore", "would_restore", "would_restore", "already_restored", "already_restored", "conflict"
    ], dj_base

    # With CLI --no-sudo and env LINUX_CLEANER_NO_SUDO=1: non-already-restored use_sudo=true records report requires root / requires_root.
    for ns_label, ns_args, ns_env in (
        ("cli", ["--restore", prev_sess.name, "--dry-run", "--no-sudo"], None),
        ("env", ["--restore", prev_sess.name, "--dry-run"], {"LINUX_CLEANER_NO_SUDO": "1"}),
    ):
        r_ns_txt = run_cmd(*ns_args, extra_env=ns_env)
        assert r_ns_txt.returncode == 0, (ns_label, r_ns_txt)
        assert f"would restore  {p_user_full}" in r_ns_txt.stdout, (ns_label, r_ns_txt.stdout)
        assert f"requires root  {p_root_full}" in r_ns_txt.stdout, (ns_label, r_ns_txt.stdout)
        assert f"requires root  {p_root_aged}" in r_ns_txt.stdout, (ns_label, r_ns_txt.stdout)
        assert f"already restored  {p_root_done}" in r_ns_txt.stdout, (ns_label, r_ns_txt.stdout)
        assert f"already restored  {p_root_aged_done}" in r_ns_txt.stdout, (ns_label, r_ns_txt.stdout)
        assert f"requires root  {p_root_collide}" in r_ns_txt.stdout, (ns_label, r_ns_txt.stdout)

        r_ns_json = run_cmd(*(ns_args + ["--json"]), extra_env=ns_env)
        assert r_ns_json.returncode == 0, (ns_label, r_ns_json)
        dj_ns = json.loads(r_ns_json.stdout)
        assert dj_ns.get("no_sudo") is True, (ns_label, dj_ns)
        assert dj_ns["counts"].get("requires_root") == 3, (ns_label, dj_ns)
        assert dj_ns["counts"]["would_restore"] == 1, (ns_label, dj_ns)
        assert dj_ns["counts"]["already_restored"] == 2, (ns_label, dj_ns)
        assert dj_ns["counts"]["conflict"] == 0, (ns_label, dj_ns)
        assert [r["status"] for r in dj_ns["records"]] == [
            "would_restore", "requires_root", "requires_root", "already_restored", "already_restored", "requires_root"
        ], (ns_label, dj_ns)

    # User-only selection under --no-sudo still emits no_sudo=true and requires_root=0.
    r_ns_only = run_cmd("--restore", prev_sess.name, "--only-exact", str(p_user_full), "--dry-run", "--no-sudo", "--json")
    assert r_ns_only.returncode == 0, r_ns_only
    dj_only = json.loads(r_ns_only.stdout)
    assert dj_only.get("no_sudo") is True and dj_only["counts"].get("requires_root") == 0, dj_only
    assert dj_only["counts"]["would_restore"] == 1 and dj_only["records"][0]["status"] == "would_restore", dj_only

    # Combining --backup-conflicts and --no-sudo emits both additive fields and keeps privileged collisions requires_root.
    r_ns_bc = run_cmd("--restore", prev_sess.name, "--dry-run", "--backup-conflicts", "--no-sudo", "--json")
    assert r_ns_bc.returncode == 0, r_ns_bc
    dj_bc = json.loads(r_ns_bc.stdout)
    assert dj_bc.get("backup_conflicts") is True and dj_bc.get("no_sudo") is True, dj_bc
    assert dj_bc["counts"].get("would_backup_and_restore") == 0 and dj_bc["counts"].get("requires_root") == 3, dj_bc
    assert dj_bc["records"][-1]["status"] == "requires_root", dj_bc
    assert not sudo_log.exists(), "sudo must not be invoked during --restore --dry-run --no-sudo"
    assert prev_sess.stat().st_mtime_ns == prev_mtime_before, "dry-run must not change session mtime"
    shutil.rmtree(prev_sess)
    shutil.rmtree(p_root_done)
    p_root_collide.unlink()

    # 3. --restore with both use_sudo=false and use_sudo=true records: restores user record, skips root record without calling sudo.
    q_root = root / "home" / ".cache" / "linux-cleaner" / "quarantine"
    sessions = [p for p in q_root.iterdir() if p.is_dir()]
    assert len(sessions) == 1, sessions
    sess_dir = sessions[0]
    root_payload_q = sess_dir / "1_RootFake"
    root_payload_q.mkdir()
    (root_payload_q / "file").write_text("root data\n", encoding="utf-8")
    root_dest = root / "home" / "restored_root_target"
    with (sess_dir / "quarantine.meta").open("a", encoding="utf-8") as mf:
        mf.write(f"full|1_RootFake|{root_dest}|true|0|0\n")

    r_rest = run_cmd("--config", str(cfg), "--restore", sess_dir.name, "--no-sudo")
    assert r_rest.returncode == 1, r_rest
    assert not sudo_log.exists(), "sudo must not be invoked during --restore --no-sudo"
    assert (user_cache / "item.tmp").exists(), "user-owned record should have been restored"
    assert not root_dest.exists(), "use_sudo=true record must not restore under --no-sudo"
    assert sess_dir.exists() and "1_RootFake" in (sess_dir / "quarantine.meta").read_text(encoding="utf-8")

    # Env LINUX_CLEANER_NO_SUDO=1 also suppresses sudo on --restore retries.
    r_rest_env = run_cmd("--config", str(cfg), "--restore", sess_dir.name, extra_env={"LINUX_CLEANER_NO_SUDO": "1"})
    assert r_rest_env.returncode == 1 and "sudo authentication failed" in r_rest_env.stderr, r_rest_env
    assert not sudo_log.exists(), "sudo must not be invoked when LINUX_CLEANER_NO_SUDO=1 is set on --restore"

    # 4. Inherited LINUX_CLEANER_NO_SUDO=1 is ignored cleanly by non-cleanup/non-restore modes.
    for ro_args in (
        ["--config", str(cfg), "--check-config"],
        ["--config", str(cfg), "--list-targets"],
        ["--config", str(cfg), "--list-sessions"],
        ["--config", str(cfg), "--report"],
    ):
        r_ro = run_cmd(*ro_args, extra_env={"LINUX_CLEANER_NO_SUDO": "1"})
        assert r_ro.returncode == 0, (ro_args, r_ro)
        assert not sudo_log.exists(), (ro_args, "sudo invoked")
    r_doc_env = run_cmd("--config", str(cfg), "--doctor", extra_env={"LINUX_CLEANER_NO_SUDO": "1"})
    assert r_doc_env.returncode == 0, r_doc_env

    # 5. CLI --no-sudo rejects incompatible modes cleanly (--init-env accepts it and writes
    #    LINUX_CLEANER_NO_SUDO=1; see the Init Timer Env File And Guards suite).
    for bad_args, needle in (
        (["--config", str(cfg), "--no-sudo", "--doctor"], "applies only to cleanup runs, --restore, or --init-env"),
        (["--config", str(cfg), "--no-sudo", "--check-config"], "applies only to cleanup runs, --restore, or --init-env"),
        (["--config", str(cfg), "--no-sudo", "--report"], "applies only to cleanup runs, --restore, or --init-env"),
        (["--config", str(cfg), "--no-sudo", "--report", "--check-health", "60"], "applies only to cleanup runs, --restore, or --init-env"),
        (["--config", str(cfg), "--no-sudo", "--list-targets"], "applies only to cleanup runs, --restore, or --init-env"),
        (["--config", str(cfg), "--no-sudo", "--list-sessions"], "applies only to cleanup runs, --restore, or --init-env"),
        (["--config", str(cfg), "--no-sudo", "--purge-sessions", sess_dir.name], "applies only to cleanup runs, --restore, or --init-env"),
        (["--config", str(cfg), "--no-sudo", "--init-config"], "applies only to cleanup runs, --restore, or --init-env"),
        (["--config", str(cfg), "--no-sudo", "--hold-session", sess_dir.name], "--no-sudo"),
        (["--config", str(cfg), "--no-sudo", "--release-session", sess_dir.name], "--no-sudo"),
    ):
        r_bad = run_cmd(*bad_args)
        assert r_bad.returncode == 1 and needle in r_bad.stderr, (bad_args, needle, r_bad)
finally:
    for p in (root / "ro_parent", root / "ro_parent" / "priv"):
        if p.exists():
            os.chmod(p, stat.S_IRWXU)
    shutil.rmtree(root, ignore_errors=True)
PY
  echo -e "${RED}FAIL: No Sudo Mode checks failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --no-sudo and LINUX_CLEANER_NO_SUDO keep cleanup and restore unprivileged.${NC}"

if [[ "$EUID" -ne 0 ]]; then
  echo -e "\n${BOLD}Test Case: Unwritable Outside-HOME Directory Under Writable Parent Requires Sudo${NC}"
  if ! python3 - "$CLEANER_SH" <<'PY'; then
import json
import os
import shutil
import stat
import subprocess
import sys
import tempfile
from pathlib import Path

cleaner = sys.argv[1]
root = Path(tempfile.mkdtemp(prefix="test_ro_outside_dir_sudo_"))
writable_parent = root / "writable_parent"
ro_dir = writable_parent / "ro_build"
active_cxx = writable_parent / "active_cxx"
idle_cxx = writable_parent / "idle_cxx"
try:
    bin_dir = root / "bin"
    bin_dir.mkdir()
    sudo_log = root / "sudo.log"
    sudo_shim = bin_dir / "sudo"
    sudo_shim.write_text(
        f"#!/usr/bin/env bash\n"
        f"echo \"CALLED $*\" >> {str(sudo_log)!r}\n"
        f"exit 1\n",
        encoding="utf-8",
    )
    sudo_shim.chmod(0o755)

    (root / "home").mkdir()
    ro_dir.mkdir(parents=True)
    (ro_dir / "artifact.o").write_bytes(b"x" * 4096)

    for d in (active_cxx, idle_cxx):
        (d / "CMakeFiles").mkdir(parents=True)
        (d / "CMakeCache.txt").write_text("CMAKE_CACHE_MAJOR_VERSION:INTERNAL=3\n", encoding="utf-8")
        (d / "CMakeFiles" / "a.o").write_bytes(b"y" * 4096)

    old_ts = (1000000000, 1000000000)
    for r, ds, fs in os.walk(idle_cxx, topdown=False):
        for fn in fs:
            os.utime(os.path.join(r, fn), old_ts)
        for dn in ds:
            os.utime(os.path.join(r, dn), old_ts)
    os.utime(idle_cxx, old_ts)
    os.utime(active_cxx / "CMakeCache.txt", old_ts)

    for d in (ro_dir, active_cxx, idle_cxx):
        os.chmod(d, 0o555)

    cfg = root / "ro_dir.conf"
    cfg.write_text(
        f"safe|RO Dir|{ro_dir}|unwritable outside dir under writable parent|0||\n"
        f"safe|Active Cxx|{active_cxx}|active unwritable cxx build under writable parent|14||filter:cxx_build\n"
        f"safe|Idle Cxx|{idle_cxx}|idle unwritable cxx build under writable parent|14||filter:cxx_build\n",
        encoding="utf-8",
    )

    env = {
        "HOME": str(root / "home"),
        "XDG_CONFIG_HOME": str(root / ".config"),
        "XDG_CACHE_HOME": str(root / ".cache"),
        "XDG_STATE_HOME": str(root / ".local" / "state"),
        "PATH": f"{bin_dir}:{os.environ['PATH']}",
        "TMPDIR": os.environ.get("TMPDIR", "/tmp"),
        "NO_COLOR": "1",
    }

    def run_cmd(*args):
        return subprocess.run([cleaner, "--config", str(cfg), *args], env=env, capture_output=True, text=True, check=False)

    # With --no-sudo, RO Dir and Idle Cxx skip as requires root (exit 0 under --exit-code) without calling sudo.
    for tgt in ("RO Dir", "Idle Cxx"):
        r_ns = run_cmd("--only-target-exact", tgt, "--dry-run", "--no-sudo", "--exit-code", "--json")
        assert r_ns.returncode == 0, (tgt, r_ns)
        doc_ns = json.loads(r_ns.stdout)
        assert doc_ns["total_reclaimable_bytes"] == 0 and doc_ns["would_skip"] == "nothing_to_clean", (tgt, doc_ns)
        assert len(doc_ns["targets"]) == 1 and doc_ns["targets"][0]["status"] == "skipped" and doc_ns["targets"][0]["reason"] == "requires root", (tgt, doc_ns)
        assert not sudo_log.exists(), (tgt, "sudo must not be invoked under --no-sudo")

    # Without --no-sudo (failing sudo), RO Dir dry-run reports status=root (not found) and --clean skips it cleanly.
    r_dry = run_cmd("--only-target-exact", "RO Dir", "--dry-run", "--exit-code", "--json")
    assert r_dry.returncode == 2, r_dry
    doc_dry = json.loads(r_dry.stdout)
    assert len(doc_dry["targets"]) == 1 and doc_dry["targets"][0]["status"] == "root", doc_dry

    r_clean = run_cmd("--only-target-exact", "RO Dir", "--clean", "--force")
    assert r_clean.returncode == 0, r_clean
    assert "Skipped (requires root): RO Dir" in r_clean.stdout, r_clean.stdout
    assert "Permission denied" not in (r_clean.stdout + r_clean.stderr), r_clean
    assert (ro_dir / "artifact.o").exists()

    # Active readable filter:cxx_build tree still reports clean without sudo.
    sudo_log.unlink(missing_ok=True)
    r_act = run_cmd("--only-target-exact", "Active Cxx", "--dry-run", "--exit-code", "--json")
    assert r_act.returncode == 0, r_act
    doc_act = json.loads(r_act.stdout)
    assert len(doc_act["targets"]) == 1 and doc_act["targets"][0]["status"] == "clean" and doc_act["total_reclaimable_bytes"] == 0, doc_act
    assert not sudo_log.exists(), "active filter:cxx_build must not probe sudo"
finally:
    for d in (ro_dir, active_cxx, idle_cxx):
        if d.exists():
            os.chmod(d, stat.S_IRWXU)
    shutil.rmtree(root, ignore_errors=True)
PY
    echo -e "${RED}FAIL: unwritable outside-HOME directory under writable parent sudo checks failed.${NC}"
    exit 1
  fi
  echo -e "${GREEN}PASS: unwritable outside-HOME directories under writable parents require sudo while active filter:cxx_build stays clean.${NC}"
fi

if [[ "$EUID" -ne 0 ]]; then
  echo -e "\n${BOLD}Test Case: Foreign Target In Sticky Outside-HOME Directory Requires Sudo${NC}"
  setup_mock_env
  if ! python3 - "$CLEANER_SH" "$OUTSIDE_DIR" "$TEST_ENV_DIR" "$MOCK_HOME" <<'PY'; then
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

cleaner, outside_arg, test_env_arg, mock_home_arg = sys.argv[1:5]
outside = Path(outside_arg)
test_env = Path(test_env_arg)
mock_home = Path(mock_home_arg)
sticky_foreign = outside / "sticky_foreign"
sticky_mine = outside / "sticky_mine"
nonsticky_foreign = outside / "nonsticky_foreign"
for d, mode in ((sticky_foreign, 0o1777), (sticky_mine, 0o1777), (nonsticky_foreign, 0o777)):
    d.mkdir(parents=True, exist_ok=True)
    os.chmod(d, mode)

foreign_in_sticky = sticky_foreign / "foreign.cache"
mine_in_sticky = sticky_foreign / "mine.cache"
foreign_in_mine = sticky_mine / "foreign_in_mine.cache"
foreign_in_plain = nonsticky_foreign / "foreign_plain.cache"
for f in (foreign_in_sticky, mine_in_sticky, foreign_in_mine, foreign_in_plain):
    f.write_bytes(b"z" * 4096)
    os.chmod(f, 0o644)

real_stat = shutil.which("stat")
assert real_stat, "stat binary not found"
bin_dir = test_env / "sticky_bin"
bin_dir.mkdir(parents=True, exist_ok=True)
sudo_log = test_env / "sticky_sudo.log"
sudo_shim = bin_dir / "sudo"
sudo_shim.write_text(
    f"#!/usr/bin/env bash\necho \"CALLED $*\" >> {str(sudo_log)!r}\nexit 1\n",
    encoding="utf-8",
)
sudo_shim.chmod(0o755)

foreign_paths = {
    os.path.realpath(p)
    for p in (sticky_foreign, foreign_in_sticky, foreign_in_mine, nonsticky_foreign, foreign_in_plain)
}
# Unprivileged tests cannot chown files under $OUTSIDE_DIR to another UID; stub
# stat -c %u for the designated foreign paths so the real sticky-dir decision runs.
case_arms = "|".join(f'"{p}"' for p in sorted(foreign_paths))
stat_shim = bin_dir / "stat"
stat_shim.write_text(
    "#!/usr/bin/env bash\n"
    "if [[ \"${1:-}\" == \"-c\" && \"${2:-}\" == \"%u\" ]]; then\n"
    "  p=\"${3:-}\"\n"
    "  [[ \"$p\" == \"--\" ]] && p=\"${4:-}\"\n"
    f"  case \"$p\" in {case_arms}) printf '0\\n'; exit 0 ;; esac\n"
    "fi\n"
    f"exec {real_stat!r} \"$@\"\n",
    encoding="utf-8",
)
stat_shim.chmod(0o755)

cfg = test_env / "sticky_sudo.conf"
cfg.write_text(
    f"safe|Sticky Foreign|{foreign_in_sticky}|foreign file in foreign sticky dir|0||\n"
    f"safe|Sticky Own File|{mine_in_sticky}|user-owned file in foreign sticky dir|0||\n"
    f"safe|Own Sticky Foreign File|{foreign_in_mine}|foreign file in user-owned sticky dir|0||\n"
    f"safe|Non-Sticky Foreign|{foreign_in_plain}|foreign file in non-sticky writable dir|0||\n"
    f"safe|Foreign Sticky Dir|{sticky_foreign}|the foreign sticky directory itself|0||\n"
    f"safe|Own Sticky Dir|{sticky_mine}|a user-owned sticky directory|0||\n",
    encoding="utf-8",
)

env = {
    "HOME": str(mock_home),
    "XDG_CONFIG_HOME": str(test_env / ".config"),
    "XDG_CACHE_HOME": str(test_env / ".cache"),
    "XDG_STATE_HOME": str(test_env / "xdg-state"),
    "PATH": f"{bin_dir}:{os.environ['PATH']}",
    "TMPDIR": os.environ.get("TMPDIR", "/tmp"),
    "NO_COLOR": "1",
}

def run_cmd(*args):
    return subprocess.run([cleaner, "--config", str(cfg), *args], env=env, capture_output=True, text=True, check=False)

# Foreign file inside a foreign sticky directory must require sudo:
# --dry-run --no-sudo --exit-code skips with exit 0 and no sudo invocation.
r_ns = run_cmd("--only-target-exact", "Sticky Foreign", "--dry-run", "--no-sudo", "--exit-code", "--json")
assert r_ns.returncode == 0, r_ns
doc_ns = json.loads(r_ns.stdout)
assert doc_ns["total_reclaimable_bytes"] == 0 and doc_ns["would_skip"] == "nothing_to_clean", doc_ns
assert len(doc_ns["targets"]) == 1 and doc_ns["targets"][0]["status"] == "skipped" and doc_ns["targets"][0]["reason"] == "requires root", doc_ns
assert not sudo_log.exists(), "sudo must not be invoked under --no-sudo"

# Without --no-sudo (failing sudo), dry-run reports status=root and --clean skips cleanly.
r_dry = run_cmd("--only-target-exact", "Sticky Foreign", "--dry-run", "--exit-code", "--json")
assert r_dry.returncode == 2, r_dry
doc_dry = json.loads(r_dry.stdout)
assert len(doc_dry["targets"]) == 1 and doc_dry["targets"][0]["status"] == "root", doc_dry

r_clean = run_cmd("--only-target-exact", "Sticky Foreign", "--clean", "--force")
assert r_clean.returncode == 0, r_clean
assert "Skipped (requires root): Sticky Foreign" in r_clean.stdout, r_clean.stdout
assert "Operation not permitted" not in (r_clean.stdout + r_clean.stderr), r_clean
assert foreign_in_sticky.exists()

# A foreign sticky directory as the target itself: -w reads true on 1777, but the
# user may only remove their own entries there, so it requires sudo too.
r_dir = run_cmd("--only-target-exact", "Foreign Sticky Dir", "--dry-run", "--no-sudo", "--exit-code", "--json")
assert r_dir.returncode == 0, r_dir
doc_dir = json.loads(r_dir.stdout)
assert doc_dir["targets"][0]["status"] == "skipped" and doc_dir["targets"][0]["reason"] == "requires root", doc_dir

# User owns the file, or owns the sticky parent or directory, or parent is non-sticky: no sudo needed.
sudo_log.unlink(missing_ok=True)
for tgt in ("Sticky Own File", "Own Sticky Foreign File", "Non-Sticky Foreign", "Own Sticky Dir"):
    r_ok = run_cmd("--only-target-exact", tgt, "--dry-run", "--no-sudo", "--exit-code", "--json")
    assert r_ok.returncode == 2, (tgt, r_ok)
    doc_ok = json.loads(r_ok.stdout)
    assert len(doc_ok["targets"]) == 1 and doc_ok["targets"][0]["status"] == "found" and doc_ok["total_reclaimable_bytes"] > 0, (tgt, doc_ok)
assert not sudo_log.exists()
PY
    echo -e "${RED}FAIL: sticky outside-HOME directory sudo checks failed.${NC}"
    exit 1
  fi
  echo -e "${GREEN}PASS: foreign targets in sticky outside-HOME directories require sudo while owned/non-sticky siblings stay unprivileged.${NC}"
fi

# U-185: LINUX_CLEANER_METRICS_FILE exposes quarantine total and held session counts safely.
echo -e "\n${BOLD}Test Case: Quarantine Session Prometheus Metrics${NC}"
if ! python3 - "$CLEANER_SH" <<'PY'; then
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import time
from pathlib import Path

cleaner = sys.argv[1]
root = Path(tempfile.mkdtemp(prefix="test_q_metrics_"))
q_base = root / "home" / ".cache" / "linux-cleaner" / "quarantine"
try:
    (root / "home").mkdir(parents=True)
    mf = root / "metrics.prom"
    base_env = {
        "HOME": str(root / "home"),
        "XDG_STATE_HOME": str(root / "state"),
        "PATH": os.environ["PATH"],
        "TMPDIR": os.environ.get("TMPDIR", "/tmp"),
        "NO_COLOR": "1",
    }

    def run_cmd(*args, metrics=True):
        env = dict(base_env)
        if metrics:
            env["LINUX_CLEANER_METRICS_FILE"] = str(mf)
        return subprocess.run([cleaner, *args], env=env, capture_output=True, text=True, check=False)

    # 1. Absent quarantine directory -> 0 sessions, 0 held sessions.
    t_empty = root / "home" / "empty_src"
    t_empty.mkdir()
    (t_empty / "a").write_text("x\n", encoding="utf-8")
    c_perm = root / "perm.conf"
    c_perm.write_text(f"safe|Perm|{t_empty}|Perm|0||\n", encoding="utf-8")
    r0 = run_cmd("--config", str(c_perm), "--clean", "--force")
    assert r0.returncode == 0, r0
    lines0 = mf.read_text(encoding="utf-8").splitlines()
    assert "# TYPE linux_cleaner_quarantine_sessions gauge" in lines0, lines0
    assert "# TYPE linux_cleaner_quarantine_held_sessions gauge" in lines0, lines0
    assert "# TYPE linux_cleaner_quarantine_corrupted_sessions gauge" in lines0, lines0
    assert "linux_cleaner_quarantine_sessions 0" in lines0, lines0
    assert "linux_cleaner_quarantine_held_sessions 0" in lines0, lines0
    assert "linux_cleaner_quarantine_corrupted_sessions 0" in lines0, lines0

    # 2. Quarantine S1, hold it, add expired unheld S0 + active S2 with retention, check counts.
    s1 = root / "home" / "s1"
    s1.mkdir()
    (s1 / "f1").write_text("one\n", encoding="utf-8")
    c1 = root / "c1.conf"
    c1.write_text(f"safe|S1|{s1}|S1|0||\n", encoding="utf-8")
    r1 = run_cmd("--config", str(c1), "--clean", "--trash", "--force")
    assert r1.returncode == 0, r1
    lines1 = mf.read_text(encoding="utf-8").splitlines()
    assert "linux_cleaner_quarantine_sessions 1" in lines1, lines1
    assert "linux_cleaner_quarantine_held_sessions 0" in lines1, lines1
    assert "linux_cleaner_quarantine_corrupted_sessions 0" in lines1, lines1

    rh = run_cmd("--hold-session", "latest", metrics=False)
    assert rh.returncode == 0, rh
    sess_dirs = [p for p in q_base.iterdir() if p.is_dir()]
    assert len(sess_dirs) == 1, sess_dirs
    old_ts = time.time() - 10 * 86400
    os.utime(sess_dirs[0], (old_ts, old_ts))

    s0 = q_base / "2020-01-01_00-00-00"
    s0.mkdir()
    (s0 / "expired").write_text("exp\n", encoding="utf-8")
    os.utime(s0, (old_ts, old_ts))

    s2 = root / "home" / "s2"
    s2.mkdir()
    (s2 / "f2").write_text("two\n", encoding="utf-8")
    c2 = root / "c2.conf"
    c2.write_text(f"safe|S2|{s2}|S2|0||\n", encoding="utf-8")
    r2 = run_cmd("--config", str(c2), "--clean", "--trash", "--force", "--trash-keep-days", "7")
    assert r2.returncode == 0, r2
    assert not s0.exists(), "expired unheld session should have been purged"
    assert sess_dirs[0].exists(), "held session must survive retention"
    lines2 = mf.read_text(encoding="utf-8").splitlines()
    assert "linux_cleaner_quarantine_sessions 2" in lines2, lines2
    assert "linux_cleaner_quarantine_held_sessions 1" in lines2, lines2
    assert "linux_cleaner_quarantine_corrupted_sessions 0" in lines2, lines2

    # 3. Release held session -> held_sessions drops to 0 cleanly.
    rr = run_cmd("--release-session", sess_dirs[0].name, metrics=False)
    assert rr.returncode == 0, rr
    r3 = run_cmd("--config", str(c_perm), "--clean", "--force")
    assert r3.returncode == 0, r3
    lines3 = mf.read_text(encoding="utf-8").splitlines()
    assert "linux_cleaner_quarantine_sessions 2" in lines3, lines3
    assert "linux_cleaner_quarantine_held_sessions 0" in lines3, lines3
    assert "linux_cleaner_quarantine_corrupted_sessions 0" in lines3, lines3

    # 4. Unsearchable quarantine directory omits session gauges cleanly without failing cleanup.
    if os.geteuid() != 0:
        os.chmod(q_base, 0o000)
        try:
            r_unr = run_cmd("--config", str(c_perm), "--clean", "--force")
            assert r_unr.returncode == 0, r_unr
            assert "omitting linux_cleaner_quarantine_sessions" in r_unr.stderr, r_unr.stderr
            assert "linux_cleaner_quarantine_corrupted_sessions" in r_unr.stderr, r_unr.stderr
            text_unr = mf.read_text(encoding="utf-8")
            assert "linux_cleaner_quarantine_sessions" not in text_unr, text_unr
            assert "linux_cleaner_quarantine_held_sessions" not in text_unr, text_unr
            assert "linux_cleaner_quarantine_corrupted_sessions" not in text_unr, text_unr
        finally:
            os.chmod(q_base, stat.S_IRWXU)

    # 5. Symlinked quarantine base omits bytes, sessions, held_sessions, and corrupted_sessions without failing cleanup.
    shutil.rmtree(q_base)
    sym_target = root / "ext_q"
    sym_target.mkdir()
    q_base.symlink_to(sym_target)
    r_sym = run_cmd("--config", str(c_perm), "--clean", "--force")
    assert r_sym.returncode == 0, r_sym
    text_sym = mf.read_text(encoding="utf-8")
    assert "linux_cleaner_quarantine_bytes" not in text_sym, text_sym
    assert "linux_cleaner_quarantine_sessions" not in text_sym, text_sym
    assert "linux_cleaner_quarantine_held_sessions" not in text_sym, text_sym
    assert "linux_cleaner_quarantine_corrupted_sessions" not in text_sym, text_sym
finally:
    if q_base.exists() and not q_base.is_symlink():
        os.chmod(q_base, stat.S_IRWXU)
    shutil.rmtree(root, ignore_errors=True)
PY
  echo -e "${RED}FAIL: Quarantine Session Prometheus Metrics checks failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: LINUX_CLEANER_METRICS_FILE exports quarantine session and held-session gauges safely.${NC}"

echo -e "\n${BOLD}Test Case: Doctor Monitor Env Startup-Fatal Validation${NC}"
python3 - "$CLEANER_SH" <<'PY'
import json
import os
import re
import subprocess
import tempfile
from pathlib import Path

cleaner = os.path.abspath(os.sys.argv[1])
has_tr_locale = bool(re.search(
    r"^tr_TR\.utf-?8$",
    subprocess.run(["locale", "-a"], capture_output=True, text=True, check=False).stdout,
    re.M | re.I,
))

with tempfile.TemporaryDirectory() as td:
    root = Path(td)
    bin_dir = root / "bin"
    env_dir = root / ".config/linux-cleaner"
    work_dir = root / "work"
    bin_dir.mkdir()
    env_dir.mkdir(parents=True)
    work_dir.mkdir()
    cfg = root / "doc.conf"
    cfg.write_text(f"safe|Target|{work_dir}|desc|0||\n", encoding="utf-8")
    rel_ok = root / "rel-ok.conf"
    rel_ok.write_text(f"safe|Rel|{work_dir}|desc|0||\n", encoding="utf-8")
    rel_bad = root / "rel-bad.conf"
    rel_bad.write_text("broken-line\n", encoding="utf-8")
    sc = bin_dir / "systemctl"
    sc.write_text("#!/usr/bin/env bash\necho disabled\nexit 1\n", encoding="utf-8")
    os.chmod(sc, 0o755)
    base_env = {
        "HOME": str(root),
        "XDG_CONFIG_HOME": str(root / ".config"),
        "XDG_STATE_HOME": str(root / ".local/state"),
        "PATH": f"{bin_dir}:{os.environ.get('PATH', '')}",
        "TMPDIR": os.environ.get("TMPDIR", "/tmp"),
    }
    mon_path = env_dir / "monitor.env"

    def run_doc(*extra, locale=None):
        env = dict(base_env)
        if locale:
            env["LC_ALL"] = locale
        return subprocess.run(
            [cleaner, "--config", str(cfg), "--doctor", *extra],
            env=env, capture_output=True, text=True, check=False,
        )

    # 1. Absent monitor.env -> absent, problems == [].
    r_abs = run_doc("--json")
    assert r_abs.returncode == 0, r_abs.stderr
    d_abs = json.loads(r_abs.stdout)
    assert d_abs["monitor_env"]["present"] is False, d_abs
    assert d_abs["monitor_env"]["status"] == "absent", d_abs
    assert d_abs["monitor_env"]["problems"] == [], d_abs

    # 2. Unquoted whitespace leaves keep-days empty in a valid monitor.env.
    mon_path.write_text(
        'LINUX_CLEANER_RISK=medium\n'
        'LINUX_CLEANER_CONFIG=rel-ok.conf\n'
        'LINUX_CLEANER_TRASH_KEEP_DAYS=   \n'
        'LINUX_CLEANER_TRASH_MAX_SIZE=1G\n'
        'LINUX_CLEANER_MIN_RECLAIM=500M\n'
        'LINUX_CLEANER_MAX_RECLAIM=20G\n'
        'LINUX_CLEANER_MIN_FREE=5G\n'
        'LINUX_CLEANER_MIN_FREE_PATH=/tmp\n'
        'LINUX_CLEANER_MIN_AGE=7\n'
        'LINUX_CLEANER_ACTION_TIMEOUT=30\n'
        'LINUX_CLEANER_MAX_DURATION=30\n'
        'LINUX_CLEANER_LOCK_WAIT=005\n'
        'LINUX_CLEANER_LOG=$HOME/mon.log\n'
        'LINUX_CLEANER_LOG_MAX_SIZE=1M\n'
        'LINUX_CLEANER_LOG_FORMAT=json\n',
        encoding="utf-8",
    )
    r_ok = run_doc("--json", "--strict")
    assert r_ok.returncode == 0, (r_ok.returncode, r_ok.stdout, r_ok.stderr)
    d_ok = json.loads(r_ok.stdout)
    assert d_ok["monitor_env"]["status"] == "ok", d_ok
    assert d_ok["monitor_env"]["problems"] == [], d_ok

    # Quoted spaces are a nonempty, invalid day count.
    mon_path.write_text('LINUX_CLEANER_TRASH_KEEP_DAYS="   "\n', encoding="utf-8")
    r_spaces = run_doc("--json", "--strict")
    assert r_spaces.returncode == 1, r_spaces
    d_spaces = json.loads(r_spaces.stdout)
    assert d_spaces["monitor_env"]["status"] == "warn", d_spaces
    assert d_spaces["monitor_env"]["problems"] == ["invalid keep-days"], d_spaces

    # 3. Non-conflict startup-fatal settings -> status=warn, problems exact, --strict fails.
    mon_path.write_text(
        "LINUX_CLEANER_RISK=bogus\n"
        "LINUX_CLEANER_CONFIG=rel-bad.conf\n"
        "LINUX_CLEANER_TRASH_KEEP_DAYS=weekly\n"
        "LINUX_CLEANER_TRASH_MAX_SIZE=nope\n"
        "LINUX_CLEANER_MIN_RECLAIM=bad\n"
        "LINUX_CLEANER_MAX_RECLAIM=bad\n"
        "LINUX_CLEANER_MIN_FREE=bad\n"
        "LINUX_CLEANER_MIN_FREE_PATH=relative/path\n"
        "LINUX_CLEANER_MIN_AGE=nope\n"
        "LINUX_CLEANER_ACTION_TIMEOUT=nope\n"
        "LINUX_CLEANER_MAX_DURATION=nope\n"
        "LINUX_CLEANER_LOCK_WAIT=9999999999\n"
        "LINUX_CLEANER_LOG_MAX_SIZE=bad\n"
        "LINUX_CLEANER_LOG_FORMAT=JSON\n",
        encoding="utf-8",
    )
    r_warn_txt = run_doc()
    assert r_warn_txt.returncode == 0, r_warn_txt.stderr
    assert "WARN: monitor env:" in r_warn_txt.stdout, r_warn_txt.stdout
    assert "invalid risk" in r_warn_txt.stdout, r_warn_txt.stdout
    r_warn_json = run_doc("--json", "--strict")
    assert r_warn_json.returncode == 1, r_warn_json
    d_warn = json.loads(r_warn_json.stdout)
    assert d_warn["ready"] is False and d_warn["exit_code"] == 1, d_warn
    assert d_warn["monitor_env"]["status"] == "warn", d_warn
    expected_warn = {
        "invalid risk",
        "invalid keep-days",
        "invalid trash-max-size",
        "config invalid",
        "invalid min-reclaim",
        "invalid max-reclaim",
        "invalid min-free",
        "invalid min-free-path",
        "invalid min-age",
        "invalid action-timeout",
        "invalid max-duration",
        "invalid lock-wait",
        "log-max-size without log",
        "invalid log-max-size",
        "log-format without log",
        "invalid log-format",
    }
    assert set(d_warn["monitor_env"]["problems"]) == expected_warn, d_warn

    # 4. Missing config + min-free-path without min-free + invalid log.
    mon_path.write_text(
        "LINUX_CLEANER_CONFIG=missing.conf\n"
        "LINUX_CLEANER_MIN_FREE_PATH=/tmp\n"
        "LINUX_CLEANER_LOG=/var/log/cleaner.log\n",
        encoding="utf-8",
    )
    r_cfg_missing = run_doc("--json", "--strict")
    assert r_cfg_missing.returncode == 1, r_cfg_missing.stderr
    d_cfg_missing = json.loads(r_cfg_missing.stdout)
    assert d_cfg_missing["monitor_env"]["status"] == "warn", d_cfg_missing
    assert set(d_cfg_missing["monitor_env"]["problems"]) == {
        "config not readable",
        "min-free-path without min-free",
        "invalid log",
    }, d_cfg_missing

    # 5. Combined ONLY_PATH conflicts + invalid setting keep status=conflict & legacy WARN lines.
    mon_path.write_text(
        "LINUX_CLEANER_ONLY_PATH=/tmp\n"
        "LINUX_CLEANER_TRASH_KEEP_DAYS=7\n"
        "LINUX_CLEANER_TRASH_MAX_SIZE=1G\n"
        "LINUX_CLEANER_MIN_FREE=bad\n",
        encoding="utf-8",
    )
    r_conf_txt = run_doc()
    assert r_conf_txt.returncode == 0, r_conf_txt.stderr
    assert "combines LINUX_CLEANER_ONLY_PATH with LINUX_CLEANER_TRASH_KEEP_DAYS" in r_conf_txt.stdout
    assert "combines LINUX_CLEANER_ONLY_PATH with LINUX_CLEANER_TRASH_MAX_SIZE" in r_conf_txt.stdout
    assert "(invalid min-free)" in r_conf_txt.stdout
    r_conf_json = run_doc("--json")
    assert r_conf_json.returncode == 0, r_conf_json.stderr
    d_conf = json.loads(r_conf_json.stdout)
    assert d_conf["monitor_env"]["status"] == "conflict", d_conf
    assert set(d_conf["monitor_env"]["problems"]) == {
        "only-path with keep-days",
        "only-path with trash-max-size",
        "invalid min-free",
    }, d_conf

    # 6. Unreadable monitor.env keeps status=unreadable and problems=[].
    os.chmod(mon_path, 0o000)
    try:
        r_unr = run_doc("--json", "--strict")
        assert r_unr.returncode == 1, r_unr
        d_unr = json.loads(r_unr.stdout)
        assert d_unr["monitor_env"]["status"] == "unreadable", d_unr
        assert d_unr["monitor_env"]["readable"] is False, d_unr
        assert d_unr["monitor_env"]["problems"] == [], d_unr
    finally:
        os.chmod(mon_path, 0o600)

    # 7. LC_ALL=tr_TR.UTF-8 non-ASCII Arabic-Indic digits are rejected cleanly.
    if has_tr_locale:
        mon_path.write_text(
            "LINUX_CLEANER_TRASH_KEEP_DAYS=٧\n"
            "LINUX_CLEANER_MIN_AGE=٥\n"
            "LINUX_CLEANER_ACTION_TIMEOUT=١٠\n"
            "LINUX_CLEANER_MAX_DURATION=١٠\n"
            "LINUX_CLEANER_LOCK_WAIT=٣\n",
            encoding="utf-8",
        )
        r_tr = run_doc("--json", locale="tr_TR.UTF-8")
        assert r_tr.returncode == 0, r_tr.stderr
        d_tr = json.loads(r_tr.stdout)
        assert d_tr["monitor_env"]["status"] == "warn", d_tr
        assert set(d_tr["monitor_env"]["problems"]) == {
            "invalid keep-days",
            "invalid min-age",
            "invalid action-timeout",
            "invalid max-duration",
            "invalid lock-wait",
        }, d_tr
PY
echo -e "${GREEN}PASS: --doctor validates startup-fatal monitor.env settings cleanly via shared helper.${NC}"

echo -e "\n${BOLD}Test Case: Large Config Validation And List Targets In-Process Fast Path${NC}"
python3 - "$CLEANER_SH" <<'PY'
import json
import os
import re
import subprocess
import tempfile
import time
from pathlib import Path

cleaner = os.path.abspath(os.sys.argv[1])
has_tr_locale = bool(re.search(
    r"^tr_TR\.utf-?8$",
    subprocess.run(["locale", "-a"], capture_output=True, text=True, check=False).stdout,
    re.M | re.I,
))

with tempfile.TemporaryDirectory() as td:
    root = Path(td)
    prot = root / ".cache/prot"
    prot.mkdir(parents=True)
    inc = root / "inc.conf"
    inc.write_text(f"DANGEROUS|IncDanger|{root}/.cache/inc_danger|Included|0||\n", encoding="utf-8")
    cfg = root / "fast300.conf"
    risks = ["Safe", "MEDIUM", "Danger", "safe"]
    rows = [f"include|{inc}\n", f"protect|{prot}\n"]
    for i in range(300):
        rows.append(f"{risks[i % len(risks)]}|T_{i:03d}|{root}/.cache/t_{i}|Desc {i}|0||\n")
    cfg.write_text("".join(rows), encoding="utf-8")

    # One target with real cleanable content per tier for dry-run / danger-guard verification.
    tier_cfg = root / "tiers.conf"
    for nm in ("s", "m", "d"):
        (root / f".cache/{nm}").mkdir(parents=True, exist_ok=True)
        (root / f".cache/{nm}/file.bin").write_bytes(b"x" * 64)
    tier_cfg.write_text(
        f"Safe|SafeT|{root}/.cache/s|safe|0||\n"
        f"MEDIUM|MedT|{root}/.cache/m|med|0||\n"
        f"DANGEROUS|DangT|{root}/.cache/d|dang|0||\n",
        encoding="utf-8",
    )

    env = {
        "PATH": os.environ.get("PATH", "/usr/bin:/bin"),
        "TMPDIR": os.environ.get("TMPDIR", "/tmp"),
        "HOME": str(root),
        "XDG_STATE_HOME": str(root / "state"),
        "NO_COLOR": "1",
    }
    if has_tr_locale:
        env["LC_ALL"] = "tr_TR.UTF-8"

    t0 = time.monotonic()
    r_chk = subprocess.run([cleaner, "--config", str(cfg), "--check-config", "--json"], env=env, capture_output=True, text=True, check=True)
    dt_chk = time.monotonic() - t0
    d_chk = json.loads(r_chk.stdout)
    assert dt_chk < 1.0, f"300-target --check-config too slow: {dt_chk:.3f}s"
    assert d_chk["targets_count"] == 301 and d_chk["protect_count"] == 1, d_chk

    t1 = time.monotonic()
    r_lt = subprocess.run([cleaner, "--config", str(cfg), "--list-targets", "--json"], env=env, capture_output=True, text=True, check=True)
    dt_lt = time.monotonic() - t1
    d_lt = json.loads(r_lt.stdout)
    assert dt_lt < 1.0, f"300-target --list-targets --json too slow: {dt_lt:.3f}s"
    assert len(d_lt["targets"]) == 301, len(d_lt["targets"])

    # Dry-run summary and hidden_by_risk counts preserve mixed-case ASCII classification.
    r_dry = subprocess.run([cleaner, "--config", str(tier_cfg), "--risk", "Safe", "--dry-run", "--json"], env=env, capture_output=True, text=True, check=True)
    d_dry = json.loads(r_dry.stdout)
    assert d_dry["hidden_by_risk"]["medium"] == 1 and d_dry["hidden_by_risk"]["danger"] == 1, d_dry

    # Danger confirmation guard still triggers without --yes-danger when risk is mixed/uppercase.
    r_force = subprocess.run([cleaner, "--config", str(tier_cfg), "--risk", "DANGER", "--force"], input="n\n", env=env, capture_output=True, text=True, check=True)
    assert "requires explicit confirmation" in r_force.stdout, r_force.stdout
    assert (root / ".cache/d/file.bin").exists(), "danger file should survive declined confirmation"

    # Invalid risks (including Turkish non-ASCII dotted/dotless-I variants) fail with exact file:line diagnostics.
    bad_cfg = root / "bad_risk.conf"
    bad_tok = "MEDİUM" if has_tr_locale else "BOGUS"
    bad_cfg.write_text(f"Safe|Ok|{root}/.cache/s|ok|0||\n{bad_tok}|Bad|{root}/.cache/m|bad|0||\n", encoding="utf-8")
    r_bad_txt = subprocess.run([cleaner, "--config", str(bad_cfg), "--check-config"], env=env, capture_output=True, text=True, check=False)
    assert r_bad_txt.returncode == 1 and f"{bad_cfg}:2: " in r_bad_txt.stderr and f"Unknown risk level '{bad_tok}'" in r_bad_txt.stderr, r_bad_txt.stderr
    r_bad_json = subprocess.run([cleaner, "--config", str(bad_cfg), "--check-config", "--json"], env=env, capture_output=True, text=True, check=False)
    assert r_bad_json.returncode == 1, r_bad_json
    d_bad = json.loads(r_bad_json.stdout)
    assert d_bad["valid"] is False and d_bad["error_file"] == str(bad_cfg) and d_bad["error_line"] == 2, d_bad
PY
echo -e "${GREEN}PASS: large config validation and target listing run in-process without risk/reload overhead.${NC}"

# U-188: --doctor detects remaining startup-fatal scheduler env settings across daily_timer_plan and monitor_env.
echo -e "\n${BOLD}Test Case: Doctor Validates All Remaining Startup-Fatal Scheduler Env Settings${NC}"
if ! python3 - "$CLEANER_SH" <<'PY'; then
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

cleaner = sys.argv[1]
root = Path(tempfile.mkdtemp(prefix="test_doc_sched_all_"))
try:
    home = root / "home"
    cfg_dir = home / ".config" / "linux-cleaner"
    bin_dir = root / "bin"
    ok_dir = home / ".cache" / "ok"
    scope_dir = home / ".cache"
    cfg_dir.mkdir(parents=True)
    bin_dir.mkdir()
    ok_dir.mkdir(parents=True)

    cfg = root / "test.conf"
    cfg.write_text(f"safe|OK|{ok_dir}|ok|0||\n", encoding="utf-8")

    sc = bin_dir / "systemctl"
    sc.write_text("#!/usr/bin/env bash\necho enabled\nexit 0\n", encoding="utf-8")
    os.chmod(sc, 0o755)
    for helper in ("pgrep", "flock", "git"):
        hb = bin_dir / helper
        hb.write_text("#!/usr/bin/env bash\nexit 0\n", encoding="utf-8")
        os.chmod(hb, 0o755)

    valid_excl = home / "valid.excl"
    valid_excl.write_text("# comment\n*.tmp\n", encoding="utf-8")
    cr_excl = root / "cr.excl"
    cr_excl.write_bytes(b"*.tmp\r\n")
    dangling = root / "dangling"
    os.symlink(root / "no_such_target", dangling)

    base_env = {
        "HOME": str(home),
        "XDG_CONFIG_HOME": str(home / ".config"),
        "XDG_STATE_HOME": str(home / "state"),
        "PATH": f"{bin_dir}:{os.environ.get('PATH', '/usr/bin:/bin')}",
        "TMPDIR": os.environ.get("TMPDIR", "/tmp"),
        "NO_COLOR": "1",
    }

    def run_doc(*args):
        return subprocess.run(
            [cleaner, "--config", str(cfg), "--doctor", *args],
            env=base_env,
            capture_output=True,
            text=True,
            check=False,
        )

    # 1. Valid existing path, relative-under-HOME exclude-from, and non-conflicting target selectors succeed cleanly.
    valid_text = (
        f"LINUX_CLEANER_MIN_FREE=1G\n"
        f"LINUX_CLEANER_MIN_FREE_PATH={scope_dir}\n"
        f"LINUX_CLEANER_ONLY_PATH={scope_dir}\n"
        f"LINUX_CLEANER_EXCLUDE_PATH={ok_dir}\n"
        f"LINUX_CLEANER_EXCLUDE_FROM=valid.excl\n"
        f"LINUX_CLEANER_ONLY_TARGET=OK\n"
        f"LINUX_CLEANER_EXCLUDE_TARGET=Other,Skip\n"
    )
    (cfg_dir / "env").write_text(valid_text, encoding="utf-8")
    (cfg_dir / "monitor.env").write_text(valid_text, encoding="utf-8")
    r_ok = run_doc("--strict", "--json")
    assert r_ok.returncode == 0, (r_ok.returncode, r_ok.stdout, r_ok.stderr)
    d_ok = json.loads(r_ok.stdout)
    assert d_ok["ready"] is True and d_ok["daily_timer_plan"]["status"] == "ok" and d_ok["daily_timer_plan"]["problems"] == [], d_ok
    assert d_ok["monitor_env"]["status"] == "ok" and d_ok["monitor_env"]["problems"] == [], d_ok

    # 2. Startup-fatal path/exclude/target errors trigger WARN in both text and JSON --strict.
    fatal_text = (
        f"LINUX_CLEANER_MIN_FREE=1G\n"
        f"LINUX_CLEANER_MIN_FREE_PATH={root}/missing_min_free\n"
        f"LINUX_CLEANER_ONLY_PATH={dangling}\n"
        f"LINUX_CLEANER_EXCLUDE_PATH=rel/exclude\n"
        f"LINUX_CLEANER_EXCLUDE_FROM=missing.excl\n"
        f"LINUX_CLEANER_ONLY_TARGET=a,\n"
        f"LINUX_CLEANER_ONLY_TARGET_EXACT=OK\n"
        f"LINUX_CLEANER_EXCLUDE_TARGET=,b\n"
        f"LINUX_CLEANER_EXCLUDE_TARGET_EXACT=Other\n"
    )
    (cfg_dir / "env").write_text(fatal_text, encoding="utf-8")
    (cfg_dir / "monitor.env").write_text(fatal_text, encoding="utf-8")
    expected = {
        "invalid min-free-path",
        "invalid only-path",
        "invalid exclude-path",
        "exclude-from not readable",
        "conflicting only-target",
        "invalid only-target",
        "conflicting exclude-target",
        "invalid exclude-target",
    }
    r_bad_txt = run_doc()
    assert r_bad_txt.returncode == 0, r_bad_txt
    for prob in expected:
        assert f"; {prob}" in r_bad_txt.stdout or f"({prob}" in r_bad_txt.stdout, (prob, r_bad_txt.stdout)
    r_bad_json = run_doc("--strict", "--json")
    assert r_bad_json.returncode == 1, r_bad_json
    d_bad = json.loads(r_bad_json.stdout)
    assert d_bad["ready"] is False and d_bad["exit_code"] == 1, d_bad
    assert set(d_bad["daily_timer_plan"]["problems"]) == expected, d_bad
    assert set(d_bad["monitor_env"]["problems"]) == expected, d_bad
    assert d_bad["monitor_env"]["status"] == "warn", d_bad

    # 3. CR-containing LINUX_CLEANER_EXCLUDE_FROM fails with exclude-from invalid and preserves monitor conflict status.
    cr_text = (
        f"LINUX_CLEANER_ONLY_PATH={scope_dir}\n"
        f"LINUX_CLEANER_TRASH_KEEP_DAYS=7\n"
        f"LINUX_CLEANER_EXCLUDE_FROM={cr_excl}\n"
    )
    (cfg_dir / "env").write_text(cr_text, encoding="utf-8")
    (cfg_dir / "monitor.env").write_text(cr_text, encoding="utf-8")
    r_cr = run_doc("--strict", "--json")
    assert r_cr.returncode == 1, r_cr
    d_cr = json.loads(r_cr.stdout)
    assert set(d_cr["daily_timer_plan"]["problems"]) == {"only-path with keep-days", "exclude-from invalid"}, d_cr
    assert d_cr["monitor_env"]["status"] == "conflict", d_cr
    assert set(d_cr["monitor_env"]["problems"]) == {"only-path with keep-days", "exclude-from invalid"}, d_cr

    # 4. Combining both only-target keys with LINUX_CLEANER_RETRY_FAILED=1 reports conflicting only-target once per env file.
    conflict_text = (
        "LINUX_CLEANER_ONLY_TARGET=OK\n"
        "LINUX_CLEANER_ONLY_TARGET_EXACT=OK\n"
        "LINUX_CLEANER_RETRY_FAILED=1\n"
    )
    (cfg_dir / "env").write_text(conflict_text, encoding="utf-8")
    (cfg_dir / "monitor.env").write_text(conflict_text, encoding="utf-8")
    r_dup = run_doc("--json")
    assert r_dup.returncode == 0, r_dup
    d_dup = json.loads(r_dup.stdout)
    assert d_dup["daily_timer_plan"]["problems"].count("conflicting only-target") == 1, d_dup
    assert d_dup["monitor_env"]["problems"].count("conflicting only-target") == 1, d_dup
finally:
    shutil.rmtree(root, ignore_errors=True)
PY
  echo -e "${RED}FAIL: Doctor startup-fatal remaining scheduler env checks failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --doctor detects all remaining startup-fatal scheduler env settings.${NC}"

# U-189: --restore --backup-conflicts rolls back intermediate dir_backup even when nested mkdir -p fails partway.
echo -e "\n${BOLD}Test Case: Aged Backup Conflicts Nested Mkdir Failure Rolls Back Intermediate Backup${NC}"
if ! python3 - "$CLEANER_SH" <<'PY'; then
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile

cleaner = sys.argv[1]
root = pathlib.Path(tempfile.mkdtemp(prefix="test_rb_nested_"))
orig_cwd = os.getcwd()
try:
    home = root / ("h" * 200)
    home.mkdir()
    sess = home / ".cache" / "linux-cleaner" / "quarantine" / "2026-01-01_00-00-00"
    tgt = home / ("t" * 200)
    tgt.mkdir(parents=True)
    (tgt / "sub").write_text("BLOCK_FILE\n", encoding="utf-8")

    deep = sess / "t1" / "sub"
    deep.mkdir(parents=True)
    os.chdir(deep)
    seg = "d" * 200
    for _ in range(19):
        os.mkdir(seg)
        os.chdir(seg)
    pathlib.Path("f.txt").write_text("x\n", encoding="utf-8")
    os.chdir(orig_cwd)

    (sess / "quarantine.meta").write_text(
        f"aged|t1|{tgt}|false|{os.getuid()}|{os.getgid()}\n",
        encoding="utf-8",
    )
    r = subprocess.run(
        [cleaner, "--restore", "latest", "--backup-conflicts"],
        env={"PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOME": str(home), "TMPDIR": os.environ.get("TMPDIR", "/tmp"), "NO_COLOR": "1"},
        capture_output=True,
        text=True,
        check=False,
    )
    assert r.returncode == 1, r
    assert (tgt / "sub").is_file() and (tgt / "sub").read_text(encoding="utf-8") == "BLOCK_FILE\n", r
    assert not (tgt / "sub.pre-restore-2026-01-01_00-00-00").exists(), r

    # Privileged (use_sudo=true): nested mkdir inside _aged_restore_prepare_privileged exits 16
    # after backing up the intermediate blocking file; empty dirs are removed and backup rolls back via sudo.
    priv_home = root / "ph"
    priv_home.mkdir()
    priv_sess_name = "2026-01-01_00-00-01"
    priv_sess = priv_home / ".cache" / "linux-cleaner" / "quarantine" / priv_sess_name
    priv_tgt = root / ("u" * 200) / ("v" * 200)
    priv_tgt.mkdir(parents=True)
    (priv_tgt / "sub").write_text("PRIV_BLOCK_FILE\n", encoding="utf-8")

    priv_deep = priv_sess / "t1" / "sub"
    priv_deep.mkdir(parents=True)
    os.chdir(priv_deep)
    for _ in range(19):
        os.mkdir(seg)
        os.chdir(seg)
    pathlib.Path("f.txt").write_text("px\n", encoding="utf-8")
    os.chdir(orig_cwd)

    priv_meta = f"aged|t1|{priv_tgt}|true|{os.getuid()}|{os.getgid()}\n"
    (priv_sess / "quarantine.meta").write_text(priv_meta, encoding="utf-8")
    priv_bin = root / "priv_bin"
    priv_bin.mkdir()
    mock_sudo = priv_bin / "sudo"
    mock_sudo.write_text(
        "#!/usr/bin/env bash\n"
        "if [[ -n \"${MOCK_SUDO_LOG:-}\" ]]; then printf '%s\\n' \"$*\" >> \"$MOCK_SUDO_LOG\"; fi\n"
        "while [[ $# -gt 0 ]]; do\n"
        "  case \"$1\" in -n|-v) exit 0 ;; *) break ;; esac\n"
        "done\n"
        "exec \"$@\"\n",
        encoding="utf-8",
    )
    mock_sudo.chmod(0o755)
    priv_sudo_log = root / "priv_nested_mkdir.sudo"
    priv_sudo_log.write_text("", encoding="utf-8")
    priv_ops_log = priv_home / "priv_nested_mkdir_ops.log"
    r_priv = subprocess.run(
        [cleaner, "--restore", priv_sess_name, "--backup-conflicts", "--log", str(priv_ops_log)],
        env={
            "PATH": f"{priv_bin}:{os.environ.get('PATH', '/usr/bin:/bin')}",
            "TMPDIR": os.environ.get("TMPDIR", "/tmp"),
            "HOME": str(priv_home),
            "MOCK_SUDO_LOG": str(priv_sudo_log),
            "NO_COLOR": "1",
        },
        capture_output=True,
        text=True,
        check=False,
    )
    assert r_priv.returncode == 1, r_priv
    assert (priv_tgt / "sub").is_file() and not (priv_tgt / "sub").is_dir(), r_priv
    assert (priv_tgt / "sub").read_text(encoding="utf-8") == "PRIV_BLOCK_FILE\n", r_priv
    assert not (priv_tgt / f"sub.pre-restore-{priv_sess_name}").exists(), r_priv
    assert not list(priv_tgt.glob("sub.pre-restore-*")), r_priv
    assert (priv_sess / "quarantine.meta").read_text(encoding="utf-8") == priv_meta, r_priv
    priv_ops_txt = priv_ops_log.read_text(encoding="utf-8")
    assert f"mode=restore session='{priv_sess_name}' path='{priv_tgt}' outcome=failed" in priv_ops_txt, priv_ops_txt
    sudo_lines = priv_sudo_log.read_text(encoding="utf-8").splitlines()
    assert "-n true" in sudo_lines, sudo_lines
    py_mv_prefix = 'python3 -IBS -c exec("# payload-move-noreplace'
    assert any(ln.startswith(py_mv_prefix) and ln.endswith(f" -- {priv_tgt}/sub {priv_tgt}/sub.pre-restore-{priv_sess_name}") for ln in sudo_lines), sudo_lines
    assert f"find {priv_tgt}/sub -depth -type d -empty -delete" in sudo_lines, sudo_lines
    assert any(ln.startswith(py_mv_prefix) and ln.endswith(f" -- {priv_tgt}/sub.pre-restore-{priv_sess_name} {priv_tgt}/sub") for ln in sudo_lines), sudo_lines
    assert sum(1 for ln in sudo_lines if "exit 16" in ln and f"{priv_tgt}/sub" in ln) >= 2, sudo_lines
    assert not any((ln.startswith("mv ") or ln.startswith(py_mv_prefix)) and ln.endswith("/f.txt") for ln in sudo_lines), sudo_lines
finally:
    os.chdir(orig_cwd)
    shutil.rmtree(root, ignore_errors=True)
PY
  echo -e "${RED}FAIL: Aged backup-conflicts nested mkdir rollback failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --restore --backup-conflicts rolls back intermediate dir_backup when nested mkdir -p fails partway.${NC}"

# --backup-conflicts must back up the colliding file itself, even when its name ends
# in a line feed, and never touch the unrelated file that name would collapse to.
echo -e "\n${BOLD}Test Case: Restore Backup Conflicts Keeps Trailing Newline Names${NC}"
setup_mock_env
nlb_orig="$MOCK_HOME/nlb_orig"
nlb_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/20260101-000000-1"
nlb_name=$'keep\n'
mkdir -p "$nlb_orig" "$nlb_sess/0_aged"
printf 'unrelated\n' > "$nlb_orig/keep"
printf 'old\n' > "$nlb_orig/$nlb_name"
printf 'new\n' > "$nlb_sess/0_aged/$nlb_name"
printf 'aged|0_aged|%s|false|%s|%s\n' "$nlb_orig" "$(id -u)" "$(id -g)" > "$nlb_sess/quarantine.meta"
nlb_ec=0
HOME="$MOCK_HOME" "$CLEANER_SH" --restore latest --force --backup-conflicts </dev/null >"$TEST_ENV_DIR/nlb.log" 2>&1 || nlb_ec=$?
nlb_backups=$(find "$nlb_orig" -maxdepth 1 -name 'keep*pre-restore*' -print0 | tr -cd '\0' | wc -c)
if [[ "$nlb_ec" -ne 0 ]] || [[ "$(cat "$nlb_orig/keep")" != unrelated ]] \
   || [[ "$(cat "$nlb_orig/$nlb_name")" != new ]] || [[ "$nlb_backups" -ne 1 ]] \
   || [[ "$(cat "$nlb_orig/$nlb_name.pre-restore-20260101-000000-1" 2>/dev/null)" != old ]]; then
  echo -e "${RED}FAIL: --backup-conflicts mishandled a file name ending in a line feed (ec=$nlb_ec backups=$nlb_backups).${NC}"
  cat "$TEST_ENV_DIR/nlb.log"; ls -la "$nlb_orig"
  exit 1
fi
echo -e "${GREEN}PASS: --backup-conflicts backs up a colliding name ending in a line feed and leaves the unrelated file alone.${NC}"

# U-192: A relative wildcard row produces no targets, even if its literal spelling exists.
echo -e "\n${BOLD}Test Case: Relative Wildcard Refusal${NC}"
setup_mock_env
rel_wd="$TEST_ENV_DIR/rel_glob_wd"
mkdir -p "$rel_wd/foo*" "$rel_wd/foo/foo_sub" "$rel_wd/foo_sib/bar" "$rel_wd/rel/sub1" "$MOCK_HOME/foo_home"
printf 'keep_literal\n' > "$rel_wd/foo*/sentinel.txt"
printf 'keep_sub\n' > "$rel_wd/foo/foo_sub/sentinel.txt"
printf 'keep_sib\n' > "$rel_wd/foo_sib/sentinel.txt"
printf 'keep_bar\n' > "$rel_wd/foo_sib/bar/sentinel.txt"
printf 'keep_rel\n' > "$rel_wd/rel/sub1/sentinel.txt"
printf 'clean_home\n' > "$MOCK_HOME/foo_home/clean.txt"
cat > "$TEST_ENV_DIR/rel_glob.conf" <<'EOF'
safe|Rel Star Suffix|foo*|Relative wildcard suffix|0||
safe|Rel Star Mid|foo*/bar|Relative wildcard mid|0||
safe|Rel Bare Star|*|Bare wildcard|0||
safe|Rel Sub Star|rel/sub*|Relative subdir wildcard|0||
safe|Home Wildcard|$HOME/foo*|Absolute HOME wildcard|0||
EOF

if ! (
  cd "$rel_wd" &&
  PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
    --config "$TEST_ENV_DIR/rel_glob.conf" --list-targets \
    < /dev/null > "$TEST_ENV_DIR/rel_list.out" 2> "$TEST_ENV_DIR/rel_list.err" &&
  PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
    --config "$TEST_ENV_DIR/rel_glob.conf" --list-targets --json \
    < /dev/null > "$TEST_ENV_DIR/rel_list_json.out" 2> "$TEST_ENV_DIR/rel_list_json.err" &&
  PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
    --config "$TEST_ENV_DIR/rel_glob.conf" --dry-run --debug \
    < /dev/null > "$TEST_ENV_DIR/rel_dry.out" 2> "$TEST_ENV_DIR/rel_dry.err" &&
  PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
    --config "$TEST_ENV_DIR/rel_glob.conf" --dry-run --json \
    < /dev/null > "$TEST_ENV_DIR/rel_dry_json.out" 2> "$TEST_ENV_DIR/rel_dry_json.err" &&
  PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
    --config "$TEST_ENV_DIR/rel_glob.conf" --clean --force \
    < /dev/null > "$TEST_ENV_DIR/rel_clean.out" 2> "$TEST_ENV_DIR/rel_clean.err"
); then
  echo -e "${RED}FAIL: cleaner invocation failed during relative wildcard test.${NC}"
  exit 1
fi
if [[ ! -f "$rel_wd/foo*/sentinel.txt" ]] \
   || [[ ! -f "$rel_wd/foo/foo_sub/sentinel.txt" ]] \
   || [[ ! -f "$rel_wd/foo_sib/sentinel.txt" ]] \
   || [[ ! -f "$rel_wd/foo_sib/bar/sentinel.txt" ]] \
   || [[ ! -f "$rel_wd/rel/sub1/sentinel.txt" ]] \
   || [[ -e "$MOCK_HOME/foo_home" ]]; then
  echo -e "${RED}FAIL: relative wildcard paths modified \$PWD targets or failed to clean \$HOME wildcard.${NC}"
  exit 1
fi
if ! python3 - "$TEST_ENV_DIR" "$rel_wd" "$MOCK_HOME" <<'PY'; then
import json
import pathlib
import sys

env_dir = pathlib.Path(sys.argv[1])
rel_wd = sys.argv[2]
mock_home = sys.argv[3]
expected_rels = ["foo*", "foo*/bar", "*", "rel/sub*"]

for err_name in ("rel_list.err", "rel_list_json.err", "rel_dry.err", "rel_dry_json.err", "rel_clean.err"):
    err_text = (env_dir / err_name).read_text(encoding="utf-8")
    for pat in expected_rels:
        needle = f"skipping '{pat}' (wildcard PATH must be absolute)"
        assert needle in err_text, (err_name, needle, err_text)
    assert "foo_home" not in err_text, (err_name, err_text)

list_out = (env_dir / "rel_list.out").read_text(encoding="utf-8")
for pat in expected_rels:
    assert f"\t{pat}\t" not in list_out, (pat, list_out)
assert f"\t{mock_home}/foo_home\t" in list_out, list_out
assert "foo_sub" not in list_out and "foo_sib" not in list_out and "sub1" not in list_out, list_out

list_json = json.loads((env_dir / "rel_list_json.out").read_text(encoding="utf-8"))
by_name_list = {t["name"]: t for t in list_json["targets"]}
assert set(by_name_list) == {"Home Wildcard"}, by_name_list
assert by_name_list["Home Wildcard"]["path"] == f"{mock_home}/foo_home", by_name_list

dry_out = (env_dir / "rel_dry.out").read_text(encoding="utf-8")
for pat in expected_rels:
    assert f"'{rel_wd}/{pat}'" not in dry_out, (pat, dry_out)
assert "Targets: found=1 clean/missing=0 " in dry_out, dry_out
assert "Total potential space savings: 11 B" in dry_out, dry_out

dry_json = json.loads((env_dir / "rel_dry_json.out").read_text(encoding="utf-8"))
assert dry_json["total_reclaimable_bytes"] == 11, dry_json
by_name_dry = {t["name"]: t for t in dry_json["targets"]}
assert set(by_name_dry) == {"Home Wildcard"}, by_name_dry
assert by_name_dry["Home Wildcard"]["path"] == f"{mock_home}/foo_home", by_name_dry["Home Wildcard"]
assert by_name_dry["Home Wildcard"]["status"] == "found", by_name_dry["Home Wildcard"]
assert by_name_dry["Home Wildcard"]["bytes"] == 11, by_name_dry["Home Wildcard"]
PY
  echo -e "${RED}FAIL: relative wildcard output assertions failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: relative wildcard rows warn and leave all \$PWD sentinels intact while the \$HOME wildcard is cleaned.${NC}"

# U-193: install.sh and Makefile reject unsafe PKGNAME values and non-ASCII BINNAME/PKGNAME under LC_ALL=tr_TR.UTF-8.
echo -e "\n${BOLD}Test Case: Installer ASCII BINNAME And PKGNAME Validation${NC}"
setup_mock_env
pkg_installers=(install.sh)
command -v make >/dev/null 2>&1 && pkg_installers+=(make)
for unsafe_pkgname in '' '.' '..' '-bad' '../escape' 'bad name'; do
  for pkg_installer in "${pkg_installers[@]}"; do
    unsafe_pkg_root="$TEST_ENV_DIR/unsafe_pkgname_install"
    rm -rf "$unsafe_pkg_root"
    pkg_rc=0
    if [[ "$pkg_installer" == install.sh ]]; then
      DESTDIR="$unsafe_pkg_root" PREFIX=/usr PKGNAME="$unsafe_pkgname" \
        sh "$SCRIPT_DIR/install.sh" install > "$TEST_ENV_DIR/unsafe_pkgname.log" 2>&1 || pkg_rc=$?
    else
      make -s -C "$SCRIPT_DIR" install DESTDIR="$unsafe_pkg_root" PREFIX=/usr PKGNAME="$unsafe_pkgname" \
        > "$TEST_ENV_DIR/unsafe_pkgname.log" 2>&1 || pkg_rc=$?
    fi
    if [[ "$pkg_rc" -eq 0 ]] || { [[ "$pkg_installer" == install.sh ]] && [[ "$pkg_rc" -ne 1 ]]; } \
       || [[ -e "$unsafe_pkg_root" ]] || ! grep -qF 'must be a plain name' "$TEST_ENV_DIR/unsafe_pkgname.log"; then
      echo -e "${RED}FAIL: $pkg_installer install accepted PKGNAME='$unsafe_pkgname' or touched DESTDIR (rc=$pkg_rc).${NC}"
      cat "$TEST_ENV_DIR/unsafe_pkgname.log"
      exit 1
    fi

    unsafe_un_root="$TEST_ENV_DIR/unsafe_pkgname_uninstall"
    rm -rf "$unsafe_un_root"
    mkdir -p "$unsafe_un_root/etc"
    printf 'keep\n' > "$unsafe_un_root/etc/keep.txt"
    un_rc=0
    if [[ "$pkg_installer" == install.sh ]]; then
      DESTDIR="$unsafe_un_root" PREFIX=/usr PKGNAME="$unsafe_pkgname" \
        sh "$SCRIPT_DIR/install.sh" uninstall > "$TEST_ENV_DIR/unsafe_pkgname_un.log" 2>&1 || un_rc=$?
    else
      make -s -C "$SCRIPT_DIR" uninstall DESTDIR="$unsafe_un_root" PREFIX=/usr PKGNAME="$unsafe_pkgname" \
        > "$TEST_ENV_DIR/unsafe_pkgname_un.log" 2>&1 || un_rc=$?
    fi
    if [[ "$un_rc" -eq 0 ]] || { [[ "$pkg_installer" == install.sh ]] && [[ "$un_rc" -ne 1 ]]; } \
       || [[ ! -f "$unsafe_un_root/etc/keep.txt" ]] || ! grep -qF 'must be a plain name' "$TEST_ENV_DIR/unsafe_pkgname_un.log"; then
      echo -e "${RED}FAIL: $pkg_installer uninstall accepted PKGNAME='$unsafe_pkgname' or altered DESTDIR (rc=$un_rc).${NC}"
      cat "$TEST_ENV_DIR/unsafe_pkgname_un.log"
      exit 1
    fi
  done
done
if grep -qiE '^tr_TR\.utf-?8$' < <(locale -a 2>/dev/null); then
  for tr_pair in "BINNAME|cleaner_ı" "BINNAME|cleaner_İ" "PKGNAME|pkg_ı"; do
    tr_var="${tr_pair%%|*}"
    tr_val="${tr_pair#*|}"
    for pkg_installer in "${pkg_installers[@]}"; do
      for tr_action in install uninstall; do
        tr_root="$TEST_ENV_DIR/tr_unsafe_root"
        rm -rf "$tr_root"
        if [[ "$tr_action" == uninstall ]]; then
          mkdir -p "$tr_root/keep"
          printf 'keep\n' > "$tr_root/keep/sentinel.txt"
        fi
        tr_rc=0
        if [[ "$pkg_installer" == install.sh ]]; then
          if [[ "$tr_var" == BINNAME ]]; then
            LC_ALL=tr_TR.UTF-8 DESTDIR="$tr_root" PREFIX=/usr BINNAME="$tr_val" \
              sh "$SCRIPT_DIR/install.sh" "$tr_action" > "$TEST_ENV_DIR/tr_unsafe.log" 2>&1 || tr_rc=$?
          else
            LC_ALL=tr_TR.UTF-8 DESTDIR="$tr_root" PREFIX=/usr PKGNAME="$tr_val" \
              sh "$SCRIPT_DIR/install.sh" "$tr_action" > "$TEST_ENV_DIR/tr_unsafe.log" 2>&1 || tr_rc=$?
          fi
        else
          if [[ "$tr_var" == BINNAME ]]; then
            LC_ALL=tr_TR.UTF-8 make -s -C "$SCRIPT_DIR" "$tr_action" DESTDIR="$tr_root" PREFIX=/usr BINNAME="$tr_val" \
              > "$TEST_ENV_DIR/tr_unsafe.log" 2>&1 || tr_rc=$?
          else
            LC_ALL=tr_TR.UTF-8 make -s -C "$SCRIPT_DIR" "$tr_action" DESTDIR="$tr_root" PREFIX=/usr PKGNAME="$tr_val" \
              > "$TEST_ENV_DIR/tr_unsafe.log" 2>&1 || tr_rc=$?
          fi
        fi
        if [[ "$tr_rc" -eq 0 ]] || { [[ "$pkg_installer" == install.sh ]] && [[ "$tr_rc" -ne 1 ]]; } \
           || ! grep -qF 'must be a plain name' "$TEST_ENV_DIR/tr_unsafe.log" \
           || { [[ "$tr_action" == install ]] && [[ -e "$tr_root" ]]; } \
           || { [[ "$tr_action" == uninstall ]] && [[ ! -f "$tr_root/keep/sentinel.txt" ]]; }; then
          echo -e "${RED}FAIL: $pkg_installer $tr_action accepted $tr_var='$tr_val' under LC_ALL=tr_TR.UTF-8 (rc=$tr_rc).${NC}"
          cat "$TEST_ENV_DIR/tr_unsafe.log"
          exit 1
        fi
      done
    done
  done
fi
echo -e "${GREEN}PASS: both installers enforce ASCII BINNAME and PKGNAME validation on install and uninstall (including LC_ALL=tr_TR.UTF-8).${NC}"

# U-194: install.sh rejects extra/empty positional arguments and both help targets list BINNAME/PKGNAME.
echo -e "\n${BOLD}Test Case: Installer Positional Arguments And Help Vars${NC}"
setup_mock_env
for pos_case in 'install|extra' 'uninstall|extra' '--help|extra' 'EMPTY'; do
  pos_root="$TEST_ENV_DIR/pos_guard_root"
  rm -rf "$pos_root"
  pos_rc=0
  if [[ "$pos_case" == EMPTY ]]; then
    DESTDIR="$pos_root" PREFIX=/usr sh "$SCRIPT_DIR/install.sh" "" > "$TEST_ENV_DIR/pos_guard.log" 2>&1 || pos_rc=$?
    pos_untouched=$([[ ! -e "$pos_root" ]] && echo ok || echo bad)
  elif [[ "$pos_case" == 'uninstall|extra' ]]; then
    mkdir -p "$pos_root/usr/bin"
    printf 'keep\n' > "$pos_root/usr/bin/cleaner"
    DESTDIR="$pos_root" PREFIX=/usr sh "$SCRIPT_DIR/install.sh" uninstall extra > "$TEST_ENV_DIR/pos_guard.log" 2>&1 || pos_rc=$?
    pos_untouched=$([[ -f "$pos_root/usr/bin/cleaner" ]] && echo ok || echo bad)
  else
    pos_a="${pos_case%%|*}"
    pos_b="${pos_case#*|}"
    DESTDIR="$pos_root" PREFIX=/usr sh "$SCRIPT_DIR/install.sh" "$pos_a" "$pos_b" > "$TEST_ENV_DIR/pos_guard.log" 2>&1 || pos_rc=$?
    pos_untouched=$([[ ! -e "$pos_root" ]] && echo ok || echo bad)
  fi
  if [[ "$pos_rc" -ne 1 ]] || [[ "$pos_untouched" != ok ]] || ! grep -q "Usage:" "$TEST_ENV_DIR/pos_guard.log"; then
    echo -e "${RED}FAIL: install.sh positional guard failed for '$pos_case' (rc=$pos_rc, untouched=$pos_untouched).${NC}"
    cat "$TEST_ENV_DIR/pos_guard.log"
    exit 1
  fi
done
default_pos_root="$TEST_ENV_DIR/default_pos_root"
rm -rf "$default_pos_root"
if ! DESTDIR="$default_pos_root" PREFIX=/usr sh "$SCRIPT_DIR/install.sh" > "$TEST_ENV_DIR/default_pos.log" 2>&1 \
   || [[ ! -f "$default_pos_root/usr/bin/cleaner" ]]; then
  echo -e "${RED}FAIL: zero-argument install.sh did not default to install.${NC}"
  cat "$TEST_ENV_DIR/default_pos.log"
  exit 1
fi
if ! sh "$SCRIPT_DIR/install.sh" --help > "$TEST_ENV_DIR/help_vars_sh.log" 2>&1 \
   || ! grep -qE '^Vars: .*BINNAME \(=.*PKGNAME \(=' "$TEST_ENV_DIR/help_vars_sh.log"; then
  echo -e "${RED}FAIL: install.sh --help Vars: omits BINNAME or PKGNAME.${NC}"
  cat "$TEST_ENV_DIR/help_vars_sh.log"
  exit 1
fi
if command -v make >/dev/null 2>&1; then
  if ! make -s --no-print-directory -C "$SCRIPT_DIR" help > "$TEST_ENV_DIR/help_vars_make.log" 2>&1 \
     || ! grep -qE '^Vars: .*BINNAME \(=.*PKGNAME \(=' "$TEST_ENV_DIR/help_vars_make.log"; then
    echo -e "${RED}FAIL: make help Vars: omits BINNAME or PKGNAME.${NC}"
    cat "$TEST_ENV_DIR/help_vars_make.log"
    exit 1
  fi
fi
echo -e "${GREEN}PASS: install.sh rejects extra/empty positional args, zero-arg defaults to install, and help lists BINNAME and PKGNAME.${NC}"

# U-195: check-package syntax checks and remaining installer/uninstaller paths.
echo -e "\n${BOLD}Test Case: Installer Renamed Uninstall Custom Dirs Default Prefix And Make Check Package${NC}"
setup_mock_env
u195_installers=(install.sh)
command -v make >/dev/null 2>&1 && u195_installers+=(make)

if command -v make >/dev/null 2>&1; then
  pkgcheck_plan=$(make -n --no-print-directory -C "$SCRIPT_DIR" check-package 2>&1) || {
    echo -e "${RED}FAIL: make -n check-package failed.${NC}"
    exit 1
  }
  for syntax_cmd in 'sh -n install.sh' 'bash -n release-notes.sh' 'bash -n scripts/validate-runbook-examples.sh'; do
    if ! grep -qxF "$syntax_cmd" <<< "$pkgcheck_plan"; then
      echo -e "${RED}FAIL: make check-package does not invoke '$syntax_cmd'.${NC}"
      printf '%s\n' "$pkgcheck_plan"
      exit 1
    fi
  done
  if ! pkgcheck_out=$(make -s --no-print-directory -C "$SCRIPT_DIR" check-package 2>&1) \
     || [[ "$pkgcheck_out" != *"check-package: OK"* ]]; then
    echo -e "${RED}FAIL: expanded make check-package failed.${NC}"
    printf '%s\n' "$pkgcheck_out"
    exit 1
  fi
fi

for u195_inst in "${u195_installers[@]}"; do
  # 1. Renamed BINNAME=cache-cleaner uninstall preserves config and sibling custom units.
  ren_un_root="$TEST_ENV_DIR/u195_ren_un_$u195_inst"
  rm -rf "$ren_un_root"
  mkdir -p "$ren_un_root/usr/lib/systemd/user"
  printf 'ExecStart=/usr/bin/env cleaner --clean --force\n' > "$ren_un_root/usr/lib/systemd/user/linux-cleaner-custom.service"
  if [[ "$u195_inst" == install.sh ]]; then
    DESTDIR="$ren_un_root" PREFIX=/usr BINNAME=cache-cleaner sh "$SCRIPT_DIR/install.sh" install > "$TEST_ENV_DIR/u195.log" 2>&1
    DESTDIR="$ren_un_root" PREFIX=/usr BINNAME=cache-cleaner sh "$SCRIPT_DIR/install.sh" uninstall >> "$TEST_ENV_DIR/u195.log" 2>&1
  else
    make -s -C "$SCRIPT_DIR" install DESTDIR="$ren_un_root" PREFIX=/usr BINNAME=cache-cleaner > "$TEST_ENV_DIR/u195.log" 2>&1
    make -s -C "$SCRIPT_DIR" uninstall DESTDIR="$ren_un_root" PREFIX=/usr BINNAME=cache-cleaner >> "$TEST_ENV_DIR/u195.log" 2>&1
  fi
  if [[ -e "$ren_un_root/usr/bin/cache-cleaner" ]] \
     || [[ -e "$ren_un_root/usr/share/man/man1/cache-cleaner.1" ]] \
     || [[ -e "$ren_un_root/usr/share/bash-completion/completions/cache-cleaner" ]] \
     || [[ -e "$ren_un_root/usr/share/zsh/site-functions/_cache-cleaner" ]] \
     || [[ -e "$ren_un_root/usr/share/fish/vendor_completions.d/cache-cleaner.fish" ]] \
     || [[ -e "$ren_un_root/usr/lib/systemd/user/linux-cleaner-clean.service" ]] \
     || [[ -e "$ren_un_root/usr/lib/systemd/user/linux-cleaner-clean.timer" ]] \
     || [[ -e "$ren_un_root/usr/lib/systemd/user/linux-cleaner-retention.service" ]] \
     || [[ -e "$ren_un_root/usr/lib/systemd/user/linux-cleaner-retention.timer" ]] \
     || [[ -e "$ren_un_root/usr/lib/systemd/user/linux-cleaner-monitor.service" ]] \
     || [[ -e "$ren_un_root/usr/lib/systemd/user/linux-cleaner-monitor.timer" ]] \
     || [[ ! -f "$ren_un_root/etc/linux-cleaner/cleaner.conf" ]] \
     || [[ ! -f "$ren_un_root/usr/lib/systemd/user/linux-cleaner-custom.service" ]]; then
    echo -e "${RED}FAIL: $u195_inst BINNAME=cache-cleaner uninstall left shipped files or removed config/sibling unit.${NC}"
    cat "$TEST_ENV_DIR/u195.log"
    exit 1
  fi

  # 2. Custom SYSTEMDUSERUNITDIR, BINDIR, and MANDIR overrides on install and uninstall.
  cust_root="$TEST_ENV_DIR/u195_cust_$u195_inst"
  rm -rf "$cust_root"
  mkdir -p "$cust_root/custom/systemd/user"
  printf '[Unit]\nDescription=Keep sibling\n' > "$cust_root/custom/systemd/user/sibling.service"
  if [[ "$u195_inst" == install.sh ]]; then
    DESTDIR="$cust_root" PREFIX=/usr BINDIR=/custom/sbin MANDIR=/custom/docs/man SYSTEMDUSERUNITDIR=/custom/systemd/user \
      sh "$SCRIPT_DIR/install.sh" install > "$TEST_ENV_DIR/u195_cust.log" 2>&1
  else
    make -s -C "$SCRIPT_DIR" install DESTDIR="$cust_root" PREFIX=/usr BINDIR=/custom/sbin MANDIR=/custom/docs/man SYSTEMDUSERUNITDIR=/custom/systemd/user \
      > "$TEST_ENV_DIR/u195_cust.log" 2>&1
  fi
  if [[ ! -f "$cust_root/custom/sbin/cleaner" ]] \
     || [[ ! -f "$cust_root/custom/docs/man/man1/cleaner.1" ]] \
     || [[ ! -f "$cust_root/custom/systemd/user/linux-cleaner-clean.service" ]] \
     || [[ -e "$cust_root/usr/bin/cleaner" ]] \
     || [[ -e "$cust_root/usr/lib/systemd/user" ]]; then
    echo -e "${RED}FAIL: $u195_inst ignored custom BINDIR/MANDIR/SYSTEMDUSERUNITDIR on install.${NC}"
    cat "$TEST_ENV_DIR/u195_cust.log"
    exit 1
  fi
  if [[ "$u195_inst" == install.sh ]]; then
    DESTDIR="$cust_root" PREFIX=/usr BINDIR=/custom/sbin MANDIR=/custom/docs/man SYSTEMDUSERUNITDIR=/custom/systemd/user \
      sh "$SCRIPT_DIR/install.sh" uninstall >> "$TEST_ENV_DIR/u195_cust.log" 2>&1
  else
    make -s -C "$SCRIPT_DIR" uninstall DESTDIR="$cust_root" PREFIX=/usr BINDIR=/custom/sbin MANDIR=/custom/docs/man SYSTEMDUSERUNITDIR=/custom/systemd/user \
      >> "$TEST_ENV_DIR/u195_cust.log" 2>&1
  fi
  if [[ -e "$cust_root/custom/sbin/cleaner" ]] \
     || [[ -e "$cust_root/custom/docs/man/man1/cleaner.1" ]] \
     || [[ -e "$cust_root/custom/systemd/user/linux-cleaner-clean.service" ]] \
     || [[ ! -f "$cust_root/custom/systemd/user/sibling.service" ]]; then
    echo -e "${RED}FAIL: $u195_inst custom dir uninstall left shipped files or deleted sibling unit.${NC}"
    cat "$TEST_ENV_DIR/u195_cust.log"
    exit 1
  fi

  # 3. Default PREFIX (unset -> /usr/local) DESTDIR staging.
  def_root="$TEST_ENV_DIR/u195_def_prefix_$u195_inst"
  rm -rf "$def_root"
  if [[ "$u195_inst" == install.sh ]]; then
    env -u PREFIX DESTDIR="$def_root" sh "$SCRIPT_DIR/install.sh" install > "$TEST_ENV_DIR/u195_def.log" 2>&1
  else
    env -u PREFIX make -s -C "$SCRIPT_DIR" install DESTDIR="$def_root" > "$TEST_ENV_DIR/u195_def.log" 2>&1
  fi
  if [[ ! -f "$def_root/usr/local/bin/cleaner" ]] \
     || [[ ! -f "$def_root/usr/local/share/man/man1/cleaner.1" ]] \
     || [[ ! -f "$def_root/usr/local/share/linux-cleaner/linux-cleaner.env.example" ]] \
     || [[ ! -f "$def_root/usr/local/lib/systemd/user/linux-cleaner-clean.timer" ]] \
     || [[ ! -f "$def_root/etc/linux-cleaner/cleaner.conf" ]]; then
    echo -e "${RED}FAIL: $u195_inst unset PREFIX did not default to /usr/local.${NC}"
    cat "$TEST_ENV_DIR/u195_def.log"
    exit 1
  fi
done

# 4. make install existing-config cleaner.conf.example preservation and make uninstall .example cleanup.
if command -v make >/dev/null 2>&1; then
  mk_ex_root="$TEST_ENV_DIR/u195_make_example"
  rm -rf "$mk_ex_root"
  mkdir -p "$mk_ex_root/etc/linux-cleaner"
  printf '# custom user config\n' > "$mk_ex_root/etc/linux-cleaner/cleaner.conf"
  make -s -C "$SCRIPT_DIR" install DESTDIR="$mk_ex_root" PREFIX=/usr > "$TEST_ENV_DIR/u195_mk_ex.log" 2>&1
  if ! grep -qxF '# custom user config' "$mk_ex_root/etc/linux-cleaner/cleaner.conf" \
     || ! cmp -s "$SCRIPT_DIR/cleaner.conf" "$mk_ex_root/etc/linux-cleaner/cleaner.conf.example"; then
    echo -e "${RED}FAIL: make install overwrote existing cleaner.conf or omitted cleaner.conf.example.${NC}"
    cat "$TEST_ENV_DIR/u195_mk_ex.log"
    exit 1
  fi
  make -s -C "$SCRIPT_DIR" uninstall DESTDIR="$mk_ex_root" PREFIX=/usr >> "$TEST_ENV_DIR/u195_mk_ex.log" 2>&1
  if [[ -e "$mk_ex_root/etc/linux-cleaner/cleaner.conf.example" ]] \
     || ! grep -qxF '# custom user config' "$mk_ex_root/etc/linux-cleaner/cleaner.conf"; then
    echo -e "${RED}FAIL: make uninstall failed to remove cleaner.conf.example or modified cleaner.conf.${NC}"
    cat "$TEST_ENV_DIR/u195_mk_ex.log"
    exit 1
  fi
fi
echo -e "${GREEN}PASS: expanded check-package and remaining installer/uninstaller paths passed cleanly.${NC}"

