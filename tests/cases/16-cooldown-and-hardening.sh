# shellcheck shell=bash
# SPDX-License-Identifier: GPL-3.0-or-later
# shellcheck source=tests/lib/harness.sh
[[ -n "${CLEANER_TEST_HARNESS_LOADED:-}" ]] || source "$(dirname "${BASH_SOURCE[0]}")/../lib/harness.sh"
echo -e "\n${BOLD}Test Case: Min Interval Cooldown Skip Gate (--min-interval / LINUX_CLEANER_MIN_INTERVAL)${NC}"
setup_mock_env
if ! CLEANER_SH="$CLEANER_SH" TEST_ENV_DIR="$TEST_ENV_DIR" python3 - <<'MIN_INTERVAL_PY'
import json
import os
import pathlib
import shutil
import subprocess
import tempfile
import time

cleaner = os.environ["CLEANER_SH"]
base_dir = os.environ["TEST_ENV_DIR"]
tmp = pathlib.Path(tempfile.mkdtemp(prefix="min_interval_", dir=base_dir))
try:
    home = tmp / "home"
    state_home = tmp / "state"
    cfg_home = tmp / "config"
    cache_home = tmp / "cache"
    metrics_dir = tmp / "metrics"
    for d in (home, state_home, cfg_home, cache_home, metrics_dir):
        d.mkdir(parents=True, exist_ok=True)

    target_dir = home / ".cache" / "demo"
    cfg = tmp / "cleaner.conf"
    cfg.write_text("safe|Demo|$HOME/.cache/demo|demo cache|0||\n", encoding="utf-8")

    report_file = state_home / "linux-cleaner" / "last-report.txt"
    metrics_file = metrics_dir / "cleanup.prom"
    preview_metrics_file = metrics_dir / "preview.prom"

    def run_cli(args, extra_env=None, home_override=None, state_override=None):
        env = {
            k: v for k, v in os.environ.items()
            if not k.startswith("LINUX_CLEANER_")
        }
        env["HOME"] = str(home_override or home)
        env["XDG_STATE_HOME"] = str(state_override or state_home)
        env["XDG_CONFIG_HOME"] = str(cfg_home)
        env["XDG_CACHE_HOME"] = str(cache_home)
        env["NO_COLOR"] = "1"
        if extra_env:
            env.update(extra_env)
        return subprocess.run(
            ["bash", cleaner] + args,
            env=env,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            timeout=30,
        )

    def seed_target(name="a"):
        target_dir.mkdir(parents=True, exist_ok=True)
        f = target_dir / name
        f.write_text("payload\n", encoding="utf-8")
        return f

    # 1. No prior report: --min-interval does not skip; cleanup succeeds and saves last-report.txt.
    f1 = seed_target("a")
    r_clean = run_cli(
        ["-c", str(cfg), "--clean", "--force", "--min-interval", "3600"],
        extra_env={"LINUX_CLEANER_METRICS_FILE": str(metrics_file)},
    )
    assert r_clean.returncode == 0, r_clean
    assert not f1.exists(), "initial cleanup should delete target"
    assert report_file.is_file()
    saved_report = report_file.read_text(encoding="utf-8")
    assert "Result: cleaned=1 skipped=0 failed=0 " in saved_report, saved_report
    saved_mtime_ns = report_file.stat().st_mtime_ns
    saved_metrics = metrics_file.read_text(encoding="utf-8")

    # 2. Within interval: dry-run JSON, --exit-code, preview metrics, text preview, and mutating clean all skip.
    f2 = seed_target("b")
    r_dj = run_cli(
        ["-c", str(cfg), "--dry-run", "--min-interval", "3600", "--json", "--exit-code"],
        extra_env={"LINUX_CLEANER_PREVIEW_METRICS_FILE": str(preview_metrics_file)},
    )
    assert r_dj.returncode == 0, r_dj
    dj = json.loads(r_dj.stdout)
    assert dj["would_skip"] == "skipped_within_min_interval", dj
    assert dj["total_reclaimable_bytes"] > 0, dj
    assert "linux_cleaner_preview_would_skip 1\n" in preview_metrics_file.read_text(encoding="utf-8")

    # Env mirror triggers the same skip.
    r_env_dj = run_cli(
        ["-c", str(cfg), "--dry-run", "--json"],
        extra_env={"LINUX_CLEANER_MIN_INTERVAL": "003600"},
    )
    assert r_env_dj.returncode == 0, r_env_dj
    assert json.loads(r_env_dj.stdout)["would_skip"] == "skipped_within_min_interval"

    # Text dry-run prints the cooldown note and omits Next:.
    r_dt = run_cli(["-c", str(cfg), "--dry-run", "--min-interval", "3600"])
    assert r_dt.returncode == 0, r_dt
    assert "within --min-interval 3600): a cleanup run would skip." in r_dt.stdout, r_dt.stdout
    assert "Next:" not in r_dt.stdout, r_dt.stdout

    # Mutating cleanup skips with exit 0, one status line on stdout, and leaves target, report mtime, and metrics untouched.
    r_skip = run_cli(
        ["-c", str(cfg), "--clean", "--force", "--quiet", "--min-interval", "3600"],
        extra_env={"LINUX_CLEANER_METRICS_FILE": str(metrics_file)},
    )
    assert r_skip.returncode == 0, r_skip
    out_lines = [ln for ln in r_skip.stdout.splitlines() if ln.strip()]
    assert len(out_lines) == 1 and "within --min-interval 3600); nothing was cleaned." in out_lines[0], r_skip.stdout
    assert f2.exists(), "skipped cleanup must leave target untouched"
    assert report_file.read_text(encoding="utf-8") == saved_report
    assert report_file.stat().st_mtime_ns == saved_mtime_ns
    assert metrics_file.read_text(encoding="utf-8") == saved_metrics

    # Mutating cleanup with --json prints nothing on stdout when skipped (no new report saved).
    r_skip_json = run_cli(["-c", str(cfg), "--clean", "--force", "--min-interval", "3600", "--json"])
    assert r_skip_json.returncode == 0, r_skip_json
    assert r_skip_json.stdout == "", r_skip_json.stdout
    assert f2.exists()
    assert report_file.stat().st_mtime_ns == saved_mtime_ns

    # 3. Interval of 0 disables the gate (and overrides inherited LINUX_CLEANER_MIN_INTERVAL).
    r_zero_dj = run_cli(
        ["-c", str(cfg), "--dry-run", "--min-interval", "0", "--json", "--exit-code"],
        extra_env={
            "LINUX_CLEANER_MIN_INTERVAL": "3600",
            "LINUX_CLEANER_PREVIEW_METRICS_FILE": str(preview_metrics_file),
        },
    )
    assert r_zero_dj.returncode == 2, r_zero_dj
    assert json.loads(r_zero_dj.stdout)["would_skip"] is None
    assert "linux_cleaner_preview_would_skip 0\n" in preview_metrics_file.read_text(encoding="utf-8")

    r_zero_txt = run_cli(["-c", str(cfg), "--dry-run", "--min-interval", "0"], extra_env={"LINUX_CLEANER_MIN_INTERVAL": "3600"})
    assert r_zero_txt.returncode == 0, r_zero_txt
    assert "--min-interval 0" in r_zero_txt.stdout, r_zero_txt.stdout

    r_zero_clean = run_cli(["-c", str(cfg), "--clean", "--force", "--min-interval", "0"], extra_env={"LINUX_CLEANER_MIN_INTERVAL": "3600"})
    assert r_zero_clean.returncode == 0, r_zero_clean
    assert not f2.exists(), "--min-interval 0 must allow cleanup to run"

    # 4. Expired interval (age == MIN_INTERVAL) proceeds and Next: replays --min-interval.
    f3 = seed_target("c")
    past = int(time.time()) - 3600
    os.utime(report_file, (past, past))
    r_exp = run_cli(["-c", str(cfg), "--dry-run", "--min-interval", "3600", "--exit-code"])
    assert r_exp.returncode == 2, r_exp
    assert "--min-interval 3600" in r_exp.stdout, r_exp.stdout

    # 5. Future mtime does not suppress cleanup.
    future = int(time.time()) + 600
    os.utime(report_file, (future, future))
    r_fut = run_cli(["-c", str(cfg), "--dry-run", "--min-interval", "3600", "--json"])
    assert r_fut.returncode == 0, r_fut
    assert json.loads(r_fut.stdout)["would_skip"] is None

    print("Test Case: Atomic Report Replacement Keeps Contents And Age Together", flush=True)
    # Publish the other run once the reader has opened the report for parsing
    # (--report/--doctor) or obtained its mtime (--min-interval).
    hook = tmp / "replace-report.bash"
    hook.write_text("""\
replace_report() {
  if [[ -f "$RACE_REPORT.next" && ( /dev/stdin -ef "$RACE_REPORT" || "$1" -ef "$RACE_REPORT" ) ]]; then
    mv -fT -- "$RACE_REPORT.next" "$RACE_REPORT" || exit 1
  fi
}
read() {
  replace_report /dev/stdin
  builtin read "$@"
}
stat() {
  command stat "$@" || return 1
  if [[ " $* " == *' %Y '* ]]; then replace_report "${!#}"; fi
}
""", encoding="utf-8")
    future_success = ("Saved: success\nResult: cleaned=1 skipped=0 failed=0 elapsed=1s\n\n", future)
    fresh_failure = ("Saved: failure\nResult: cleaned=0 skipped=0 failed=1 elapsed=2s\n", int(time.time()))
    next_report = report_file.with_name("last-report.txt.next")

    def run_replacing(args, original=future_success, replacement=fresh_failure):
        for path, (body, mtime) in ((report_file, original), (next_report, replacement)):
            path.write_text(body, encoding="utf-8")
            os.utime(path, (mtime, mtime))
        result = run_cli(args, {"BASH_ENV": str(hook), "RACE_REPORT": str(report_file)})
        assert not next_report.exists(), ("report was never replaced", args)
        return result

    for fmt in ([], ["--json"]):
        checked = run_replacing(["--report", "--check-health", "60", *fmt])
        assert checked.returncode == 1 and "dated in the future" in checked.stderr, checked
        if fmt:
            summary = json.loads(checked.stdout)
            assert (summary["saved"], summary["cleaned"], summary["failed"]) == ("success", 1, 0), summary
        else:
            assert checked.stdout == future_success[0], checked
    doctor = run_replacing(["--doctor", "-c", str(cfg)])
    assert doctor.returncode == 0, doctor
    assert "WARN: last cleanup: success cleaned=1 skipped=0 failed=0 elapsed=1s; report dated in the future" in doctor.stdout, doctor
    preview = run_replacing(["--dry-run", "-c", str(cfg), "--min-interval", "3600", "--json"],
                            fresh_failure, future_success)
    assert preview.returncode == 0 and json.loads(preview.stdout)["would_skip"] is None, preview
    print("PASS: report health, doctor and cooldown use the opened report's contents and age.")

    print("Test Case: Threshold Skip Report Health", flush=True)
    health_args = ["--report", "--check-health", "60", "--json"]
    for gate, size, kind in (
        ("below --min-reclaim", "0008k", "skipped_below_min_reclaim"),
        ("above --max-reclaim", "0", "skipped_above_max_reclaim"),
        ("at or above --min-free", "1G", "skipped_at_or_above_min_free"),
    ):
        for accounting in ("", "Accounted bytes: quarantined=0 permanent=0\n"):
            report_file.write_text(f"Result: skipped {gate} {size}\n{accounting}", encoding="utf-8")
            checked = run_cli(health_args)
            assert checked.returncode == 0 and json.loads(checked.stdout)["result"] == kind, (gate, checked)

    for malformed in (
        "below --min-reclaimBROKEN", "above --max-reclaim", "at or above --min-free ",
        "below --min-reclaim  1G", "above --max-reclaim 1GiB", "at or above --min-free 8388608T",
        "below --min-reclaim 1G extra", "above --max-reclaim extra 1G",
    ):
        report_file.write_text(f"Result: skipped {malformed}\n", encoding="utf-8")
        checked = run_cli(health_args)
        assert checked.returncode == 1 and "no successful result" in checked.stderr, (malformed, checked)
        assert json.loads(checked.stdout)["result"] == "", (malformed, checked)

    # 6. Failed, interrupted, retention-failed, incomplete, and prior skip-gate reports do not suppress cleanup.
    non_suppressing_reports = [
        "Saved: 2026-01-01T00:00:00\nPlan: mode=clean\n\nResult: cleaned=0 skipped=0 failed=1 elapsed=0s\n",
        "Saved: 2026-01-01T00:00:00\nPlan: mode=clean\n\nResult: cleaned=1 skipped=0 failed=0 elapsed=0s\nInterrupted: SIGTERM before all targets finished\n",
        "Saved: 2026-01-01T00:00:00\nPlan: mode=clean\n\nResult: cleaned=1 skipped=0 failed=0 elapsed=0s\nRetention failed: true\n",
        "Saved: 2026-01-01T00:00:00\nPlan: mode=clean\n\nResult: incomplete (started 2026-01-01T00:00:00)\n",
        "Saved: 2026-01-01T00:00:00\nPlan: mode=clean\n\nResult: skipped below --min-reclaim 1G\n",
        "Saved: 2026-01-01T00:00:00\nPlan: mode=clean\n\nResult: skipped above --max-reclaim 1G\n",
        "Saved: 2026-01-01T00:00:00\nPlan: mode=clean\n\nResult: skipped at or above --min-free 1G\n",
        "Saved: 2026-01-01T00:00:00\nPlan: mode=clean\n\nResult: nothing to clean\n",
    ]
    for body in non_suppressing_reports:
        report_file.write_text(body, encoding="utf-8")
        r_ns = run_cli(["-c", str(cfg), "--dry-run", "--min-interval", "3600", "--json"])
        assert r_ns.returncode == 0, (body, r_ns)
        assert json.loads(r_ns.stdout)["would_skip"] is None, (body, r_ns.stdout)

    # Confirm a failed last report also allows mutating cleanup to proceed immediately.
    report_file.write_text(non_suppressing_reports[0], encoding="utf-8")
    r_retry = run_cli(["-c", str(cfg), "--clean", "--force", "--min-interval", "3600"])
    assert r_retry.returncode == 0, r_retry
    assert not f3.exists(), "failed last report must not suppress cleanup"

    # 7. Symlinked report file or state directory does not suppress cleanup.
    f4 = seed_target("d")
    sym_state = tmp / "sym_state"
    (sym_state / "linux-cleaner").mkdir(parents=True, exist_ok=True)
    real_ok = tmp / "real_ok.txt"
    real_ok.write_text(saved_report, encoding="utf-8")
    (sym_state / "linux-cleaner" / "last-report.txt").symlink_to(real_ok)
    r_sym = run_cli(["-c", str(cfg), "--dry-run", "--min-interval", "3600", "--json"], state_override=sym_state)
    assert r_sym.returncode == 0, r_sym
    assert json.loads(r_sym.stdout)["would_skip"] is None, r_sym.stdout
    assert f4.exists()

    # 8. Invalid values exit 1 (CLI and env).
    for bad in ("-1", "abc", "60s", "9223372036854775808", "99999999999999999999", "\u0661"):
        r_bad_cli = run_cli(["-c", str(cfg), "--dry-run", "--min-interval", bad])
        assert r_bad_cli.returncode == 1, (bad, r_bad_cli)
        r_bad_env = run_cli(["-c", str(cfg), "--dry-run"], extra_env={"LINUX_CLEANER_MIN_INTERVAL": bad})
        assert r_bad_env.returncode == 1, (bad, r_bad_env)
    for bad_args in (
        ["-c", str(cfg), "--force", "--min-interval"],
        ["-c", str(cfg), "--force", "--min-interval", "--dry-run"],
        ["-c", str(cfg), "--force", "--min-interval", "-d"],
    ):
        r_bad_opt = run_cli(bad_args)
        assert r_bad_opt.returncode == 1, (bad_args, r_bad_opt)
        assert f4.exists()

    # 9. --init-env --min-interval scaffolds LINUX_CLEANER_MIN_INTERVAL and ignores ambient env.
    ie_home = tmp / "ie_home"
    ie_home.mkdir()
    r_ie = run_cli(["--init-env", "--min-interval", "86400"], home_override=ie_home)
    assert r_ie.returncode == 0, r_ie
    ie_env = (ie_home / ".config" / "linux-cleaner" / "env").read_text(encoding="utf-8")
    assert "\nLINUX_CLEANER_MIN_INTERVAL=86400\n" in ie_env, ie_env

    ie_amb = tmp / "ie_amb"
    ie_amb.mkdir()
    r_ie_amb = run_cli(["--init-env"], extra_env={"LINUX_CLEANER_MIN_INTERVAL": "bad"}, home_override=ie_amb)
    assert r_ie_amb.returncode == 0, r_ie_amb
    assert "\nLINUX_CLEANER_MIN_INTERVAL=" not in (ie_amb / ".config" / "linux-cleaner" / "env").read_text(encoding="utf-8")

    ie_bad = tmp / "ie_bad"
    ie_bad.mkdir()
    r_ie_bad = run_cli(["--init-env", "--min-interval", "bad"], home_override=ie_bad)
    assert r_ie_bad.returncode == 1, r_ie_bad
    assert not (ie_bad / ".config" / "linux-cleaner" / "env").exists()

    # 10. --doctor validates LINUX_CLEANER_MIN_INTERVAL in both timer env and monitor.env.
    doc_home = tmp / "doc_home"
    doc_bin = tmp / "doc_bin"
    (doc_home / ".config" / "linux-cleaner").mkdir(parents=True)
    doc_bin.mkdir()
    systemctl_stub = doc_bin / "systemctl"
    systemctl_stub.write_text("#!/usr/bin/env bash\necho enabled\n", encoding="utf-8")
    systemctl_stub.chmod(0o755)
    doc_env_file = doc_home / ".config" / "linux-cleaner" / "env"
    doc_mon_file = doc_home / ".config" / "linux-cleaner" / "monitor.env"

    doc_env_file.write_text("LINUX_CLEANER_MIN_INTERVAL=86400\n", encoding="utf-8")
    doc_mon_file.write_text("LINUX_CLEANER_MIN_INTERVAL=0\n", encoding="utf-8")
    r_doc_ok = run_cli(
        ["-c", str(cfg), "--doctor", "--json"],
        extra_env={"PATH": f"{doc_bin}:{os.environ.get('PATH', '')}"},
        home_override=doc_home,
    )
    assert r_doc_ok.returncode == 0, r_doc_ok
    dj_ok = json.loads(r_doc_ok.stdout)
    assert "invalid min-interval" not in dj_ok["daily_timer_plan"]["problems"], dj_ok
    assert "invalid min-interval" not in dj_ok["monitor_env"]["problems"], dj_ok

    doc_env_file.write_text("LINUX_CLEANER_MIN_INTERVAL=bad\n", encoding="utf-8")
    doc_mon_file.write_text("LINUX_CLEANER_MIN_INTERVAL=9223372036854775808\n", encoding="utf-8")
    r_doc_bad = run_cli(
        ["-c", str(cfg), "--doctor", "--json"],
        extra_env={"PATH": f"{doc_bin}:{os.environ.get('PATH', '')}"},
        home_override=doc_home,
    )
    assert r_doc_bad.returncode == 0, r_doc_bad
    dj_bad = json.loads(r_doc_bad.stdout)
    assert "invalid min-interval" in dj_bad["daily_timer_plan"]["problems"], dj_bad
    assert "invalid min-interval" in dj_bad["monitor_env"]["problems"], dj_bad
finally:
    shutil.rmtree(tmp, ignore_errors=True)
MIN_INTERVAL_PY
then
  echo -e "${RED}FAIL: Min Interval Cooldown Skip Gate test failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --min-interval / LINUX_CLEANER_MIN_INTERVAL skips within cooldown, respects failed/expired/0/invalid cases, scaffolds --init-env, and validates in --doctor.${NC}"

# A real run inside the --min-interval cooldown must leave before any disk analysis,
# so an hourly timer's skip costs no du/find walk over the targets.
echo -e "\n${BOLD}Test Case: Min Interval Skip Runs No Disk Analysis${NC}"
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/minint_du_t"
printf 'x\n' > "$MOCK_HOME/.cache/minint_du_t/f"
printf 'safe|MinInt DU|%s/.cache/minint_du_t|min interval du test|0||\n' "$MOCK_HOME" > "$TEST_ENV_DIR/minint_du.conf"
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/minint_du.conf" --clean --force </dev/null >/dev/null 2>&1 || true
mkdir -p "$MOCK_HOME/.cache/minint_du_t"
printf 'y\n' > "$MOCK_HOME/.cache/minint_du_t/g"
cat > "$TEST_ENV_DIR/bin/du" <<'MININT_DU_STUB'
#!/usr/bin/env bash
printf 'du called\n' >> "${MININT_DU_LOG:?}"
exec /usr/bin/du "$@"
MININT_DU_STUB
chmod +x "$TEST_ENV_DIR/bin/du"
: > "$TEST_ENV_DIR/minint_du.log"
minint_du_ec=0
minint_du_out=$(MININT_DU_LOG="$TEST_ENV_DIR/minint_du.log" PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/minint_du.conf" --clean --force --min-interval 3600 </dev/null 2>&1) || minint_du_ec=$?
rm -f "$TEST_ENV_DIR/bin/du"
if [[ "$minint_du_ec" -ne 0 ]] \
   || [[ -s "$TEST_ENV_DIR/minint_du.log" ]] \
   || [[ ! -f "$MOCK_HOME/.cache/minint_du_t/g" ]] \
   || ! grep -q 'within --min-interval 3600' <<< "$minint_du_out"; then
  echo -e "${RED}FAIL: a --min-interval skip analysed the disk or did not skip (ec=$minint_du_ec).${NC}"
  printf '%s\n' "$minint_du_out"
  exit 1
fi
echo -e "${GREEN}PASS: a --min-interval skip exits before any disk analysis.${NC}"

# A run that --max-duration stopped early left targets unattempted, so it must not
# start a --min-interval cooldown that would keep the next run from finishing them.
echo -e "\n${BOLD}Test Case: Min Interval Ignores Budget-Stopped Run${NC}"
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/budget_cool_t" "$XDG_STATE_HOME/linux-cleaner"
printf 'x\n' > "$MOCK_HOME/.cache/budget_cool_t/f"
printf 'safe|Budget Cool|%s/.cache/budget_cool_t|budget cooldown test|0||\n' "$MOCK_HOME" > "$TEST_ENV_DIR/budget_cool.conf"
printf 'Saved: %s\nPlan: mode=clean\n\nResult: cleaned=1 skipped=1 failed=0 elapsed=1s\nStopped early: --max-duration 1s reached; 1 targets not attempted\nBudget stopped: true\n' \
  "$(date '+%Y-%m-%dT%H:%M:%S')" > "$XDG_STATE_HOME/linux-cleaner/last-report.txt"
budget_cool_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/budget_cool.conf" --clean --force --min-interval 3600 </dev/null >"$TEST_ENV_DIR/budget_cool.out" 2>&1 || budget_cool_ec=$?
if [[ "$budget_cool_ec" -ne 0 ]] || [[ -e "$MOCK_HOME/.cache/budget_cool_t/f" ]] \
   || grep -q 'within --min-interval' "$TEST_ENV_DIR/budget_cool.out"; then
  echo -e "${RED}FAIL: a budget-stopped report started a --min-interval cooldown (ec=$budget_cool_ec).${NC}"
  cat "$TEST_ENV_DIR/budget_cool.out"
  exit 1
fi
echo -e "${GREEN}PASS: a budget-stopped run does not start a --min-interval cooldown.${NC}"

# A '..' after a nonexistent directory component must fail resolution (matching
# kernel ENOENT) instead of collapsing lexically into a sibling or symlink, both
# unprivileged and behind a blocked root-only ancestor.
echo -e "\n${BOLD}Test Case: Missing-Parent DotDot Targets Are Refused Across Filters And Symlinks${NC}"
setup_mock_env
mkdir -p "$MOCK_HOME/keep" "$MOCK_HOME/other"
printf 'keep-me\n' > "$MOCK_HOME/keep/secret.txt"
printf 'drop-me\n' > "$MOCK_HOME/other/drop.txt"
ln -s "$MOCK_HOME/keep" "$MOCK_HOME/link"
cat > "$TEST_ENV_DIR/dotdot_filter_two.conf" <<'EOF'
safe|DotDot Keep|$HOME/absent/../keep|missing parent dotdot|0||
safe|Other|$HOME/other|ordinary target|0||
EOF
cat > "$TEST_ENV_DIR/dotdot_link.conf" <<'EOF'
safe|Linked|$HOME/absent/../link|missing parent dotdot symlink|0||
EOF
if ! run_test_case "Unprivileged Absent DotDot Symlink Refused" 1 "dd_link_clean.log" \
       --config "$TEST_ENV_DIR/dotdot_link.conf" --clean --force \
   || ! grep -qF "could not resolve target PATH" "$TEST_ENV_DIR/dd_link_clean.log" \
   || ! grep -qx 'keep-me' "$MOCK_HOME/keep/secret.txt" \
   || [[ ! -L "$MOCK_HOME/link" ]]; then
  echo -e "${RED}FAIL: unprivileged absent/../link was not refused or deleted symlink target.${NC}"
  cat "$TEST_ENV_DIR/dd_link_clean.log" 2>/dev/null || true
  exit 1
fi
if ! run_test_case "Exclude Path Absent DotDot Aborts Cleanly" 1 "dd_excl_clean.log" \
       --config "$TEST_ENV_DIR/dotdot_filter_two.conf" --exclude-path "$MOCK_HOME/keep" --clean --force \
   || ! grep -qF "could not resolve target PATH" "$TEST_ENV_DIR/dd_excl_clean.log" \
   || ! grep -qx 'keep-me' "$MOCK_HOME/keep/secret.txt" \
   || ! grep -qx 'drop-me' "$MOCK_HOME/other/drop.txt"; then
  echo -e "${RED}FAIL: --exclude-path with missing-parent '..' target did not abort cleanly or mutated files.${NC}"
  cat "$TEST_ENV_DIR/dd_excl_clean.log" 2>/dev/null || true
  exit 1
fi
if ! run_test_case "Only Path Does Not Match Absent DotDot" 1 "dd_only_clean.log" \
       --config "$TEST_ENV_DIR/dotdot_filter_two.conf" --only-path "$MOCK_HOME/keep" --clean --force \
   || ! grep -qF "No eligible config target resolves at or below '--only-path $MOCK_HOME/keep'." "$TEST_ENV_DIR/dd_only_clean.log" \
   || ! grep -qx 'keep-me' "$MOCK_HOME/keep/secret.txt" \
   || ! grep -qx 'drop-me' "$MOCK_HOME/other/drop.txt"; then
  echo -e "${RED}FAIL: --only-path matched missing-parent '..' target or mutated files.${NC}"
  cat "$TEST_ENV_DIR/dd_only_clean.log" 2>/dev/null || true
  exit 1
fi
if [[ "$EUID" -ne 0 ]]; then
  setup_mock_env
  dd_priv="$OUTSIDE_DIR/priv_dd_root"
  dd_priv_link="$OUTSIDE_DIR/priv_dd_link"
  dd_keep="$OUTSIDE_DIR/priv_dd_keep"
  dd_other="$MOCK_HOME/.cache/priv_dd_other"
  mkdir -p "$dd_priv" "$dd_priv_link" "$dd_keep/sub" "$dd_other"
  printf 'keep-priv-dotdot\n' > "$dd_keep/sub/keep.txt"
  printf 'drop-priv-other\n' > "$dd_other/drop.txt"
  ln -s "$dd_keep" "$dd_priv/link"
  ln -s "$dd_keep" "$dd_priv_link/link"
  chmod 000 "$dd_priv" "$dd_priv_link"
  cat > "$TEST_ENV_DIR/priv_dd_two.conf" <<EOF
safe|Blocked DotDot|$dd_priv/absent/../link/sub|missing parent dotdot behind blocked root|0||
safe|Blocked Absent Link|$dd_priv_link/absent/../link|missing parent dotdot symlink behind blocked root|0||
safe|Other|$dd_other|ordinary target|0||
EOF
  dd_priv_marker="$TEST_ENV_DIR/priv_dd_unlocked"
  dd_priv_log="$TEST_ENV_DIR/priv_dd.sudo"
  cat > "$TEST_ENV_DIR/hook_priv_dd.sh" <<EOF
#!/usr/bin/env bash
case "\$*" in
  *"$dd_priv"*) : > "$dd_priv_marker"; chmod 700 "$dd_priv" ;;
  *"$dd_priv_link"*) : > "$dd_priv_marker"; chmod 700 "$dd_priv_link" ;;
esac
EOF
  chmod +x "$TEST_ENV_DIR/hook_priv_dd.sh"
  : > "$dd_priv_log"
  rm -f "$dd_priv_marker"
  dd_priv_two_ok=true
  MOCK_SUDO_LOG="$dd_priv_log" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_priv_dd.sh" \
    run_test_case "Privileged Blocked Absent DotDot Skipped" 0 "priv_dd_clean.log" \
      --config "$TEST_ENV_DIR/priv_dd_two.conf" --clean --force || dd_priv_two_ok=false
  chmod 700 "$dd_priv" "$dd_priv_link" 2>/dev/null || true
  if [[ "$dd_priv_two_ok" != true ]] \
     || ! grep -qx 'keep-priv-dotdot' "$dd_keep/sub/keep.txt" \
     || [[ ! -L "$dd_priv/link" || ! -L "$dd_priv_link/link" ]] \
     || [[ -e "$dd_other" ]] \
     || ! grep -qF "Blocked DotDot: skipped: could not resolve target path as root." "$TEST_ENV_DIR/priv_dd_clean.log" \
     || ! grep -qF "Blocked Absent Link: skipped: could not resolve target path as root." "$TEST_ENV_DIR/priv_dd_clean.log" \
     || grep -qE '^rm ' "$dd_priv_log"; then
    echo -e "${RED}FAIL: privileged blocked missing-parent '..' target was not skipped or deleted sibling/symlink target.${NC}"
    cat "$TEST_ENV_DIR/priv_dd_clean.log" "$dd_priv_log" 2>/dev/null || true
    exit 1
  fi
fi
echo -e "${GREEN}PASS: missing-parent '..' targets are refused unprivileged and skipped as root without touching siblings or symlink targets.${NC}"

# Cross-filesystem quarantine_has_room must refuse a symlinked quarantine base
# before checking df free space.
echo -e "\n${BOLD}Test Case: Trash Cross Filesystem Symlinked Quarantine Base Refusal${NC}"
setup_mock_env
xfs_sym_target="$OUTSIDE_DIR/xfs_sym_build"
xfs_sym_dest="$OUTSIDE_DIR/xfs_sym_qdest"
xfs_sym_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
mkdir -p "$xfs_sym_target" "$xfs_sym_dest" "$(dirname "$xfs_sym_qbase")"
printf 'cross-fs-sym-payload\n' > "$xfs_sym_target/artifact.bin"
ln -s "$xfs_sym_dest" "$xfs_sym_qbase"
cat > "$TEST_ENV_DIR/xfs_sym_trash.conf" <<EOF
safe|XFS Sym Build|$xfs_sym_target|Cross-filesystem symlinked quarantine test|0||
EOF
cat > "$TEST_ENV_DIR/bin/stat" <<'MOCK_XFS_SYM_STAT'
#!/usr/bin/env bash
real_stat=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v stat)
if [[ "${1:-}" == "-c" && ( "${2:-}" == "%d" || "${2:-}" == "%d %m" ) ]]; then
  case "${3:-}" in
    *xfs_sym_build*)
      if [[ "${2:-}" == "%d %m" ]]; then echo "999991 /mnt/xfs"; else echo 999991; fi
      exit 0
      ;;
    */.cache/linux-cleaner/quarantine*)
      if [[ "${2:-}" == "%d %m" ]]; then echo "999992 /home"; else echo 999992; fi
      exit 0
      ;;
  esac
fi
exec "$real_stat" "$@"
MOCK_XFS_SYM_STAT
chmod +x "$TEST_ENV_DIR/bin/stat"
cat > "$TEST_ENV_DIR/bin/df" <<'MOCK_XFS_SYM_DF'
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
MOCK_XFS_SYM_DF
chmod +x "$TEST_ENV_DIR/bin/df"
xfs_sym_ok=true
run_test_case "Trash Cross Filesystem Symlinked Quarantine Base" 1 "xfs_sym_q.log" \
  --config "$TEST_ENV_DIR/xfs_sym_trash.conf" --clean --trash --force || xfs_sym_ok=false
rm -f "$TEST_ENV_DIR/bin/stat" "$TEST_ENV_DIR/bin/df"
if [[ "$xfs_sym_ok" != true ]] \
   || ! grep -qF "Refusing symlinked quarantine directory" "$TEST_ENV_DIR/xfs_sym_q.log" \
   || grep -qF "Not enough free space" "$TEST_ENV_DIR/xfs_sym_q.log" \
   || ! grep -qx 'cross-fs-sym-payload' "$xfs_sym_target/artifact.bin" \
   || [[ -n "$(find "$xfs_sym_dest" -mindepth 1 -print -quit 2>/dev/null)" ]]; then
  echo -e "${RED}FAIL: cross-filesystem symlinked quarantine base was not refused before df space check.${NC}"
  cat "$TEST_ENV_DIR/xfs_sym_q.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: cross-filesystem quarantine_has_room refuses a symlinked quarantine base before reporting free space.${NC}"

echo -e "\n${BOLD}Test Case: Ordinary Targets Rechecked After Confirmation${NC}"
setup_mock_env
python3 - "$CLEANER_SH" "$MOCK_HOME" "$TEST_ENV_DIR" <<'RECHECK_PY'
import os, select, stat, subprocess, sys
from pathlib import Path

cleaner, home, work = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3])
env = {"HOME": str(home), "PATH": os.environ["PATH"], "TMPDIR": str(work), "NO_COLOR": "1"}
parent, saved = home / "parent", home / "saved-parent"
readonly = parent / "cache/readonly"
readonly.mkdir(parents=True)
(readonly / "keep").write_text("original")
to_move = home / "to-quarantine"
to_move.mkdir()
(to_move / "keep").write_text("planned")
repo = home / "repo"
aged = repo / "build"
aged.mkdir(parents=True)
subprocess.run(["git", "init", "-q", repo], env=env, check=True)
for name in ("source", "sibling"):
    (aged / name).write_text(name)
    os.utime(aged / name, (1, 1))
(home / "control").write_bytes(b"ok")
config = work / "recheck.conf"
config.write_text(
    "safe|Redirected|$HOME/parent/cache|full delete|0||\n"
    "safe|Replaced|$HOME/to-quarantine|full move|0|||quarantine\n"
    "safe|Newly tracked|$HOME/repo/build|aged delete|1||\n"
    "safe|Control|$HOME/control|eligible file|0||\n"
)
with subprocess.Popen([cleaner, "--config", config, "--clean", "--interactive", "--no-sudo"],
                      env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT) as proc:
    try:
        output = b""
        while b"Clean target 'Redirected'" not in output:
            assert select.select([proc.stdout], [], [], 15)[0], output
            chunk = os.read(proc.stdout.fileno(), 8192)
            assert chunk, output
            output += chunk
        # The symlink still leads to the *same inode*. Only the ancestor check
        # can stop the cleaner from unlocking and removing this directory.
        parent.rename(saved)
        parent.symlink_to(saved)
        readonly.chmod(0o500)
        to_move.rename(home / "planned-dir")
        to_move.mkdir()
        (to_move / "keep").write_text("replacement")
        if os.geteuid() == 0:
            # Root uses the repository-marker guard instead of querying Git.
            subprocess.run(["git", "init", "-q", aged], env=env, check=True)
        subprocess.run(["git", "-C", aged, "add", "--", "source"], env=env, check=True)
        output += proc.communicate(b"y\ny\ny\ny\n", timeout=20)[0]
        assert proc.returncode == 0, output
        assert (readonly / "keep").read_text() == "original" and stat.S_IMODE(readonly.stat().st_mode) == 0o500
    finally:
        proc.kill()
        if readonly.exists():
            readonly.chmod(0o700)
assert (to_move / "keep").read_text() == "replacement" and (home / "planned-dir/keep").read_text() == "planned"
assert not (home / ".cache/linux-cleaner/quarantine").exists()
assert (aged / "source").read_text() == "source" and (aged / "sibling").read_text() == "sibling"
if os.geteuid() != 0:
    assert b"Newly tracked: skipped: contains 1 git-tracked file(s)" in output, output
assert not (home / "control").exists()
assert b"Result: cleaned=1 skipped=3 failed=0 " in output, output
assert b"Accounted bytes: quarantined=0 permanent=2" in output.splitlines(), output
RECHECK_PY
echo -e "${GREEN}PASS: redirected, replaced and newly tracked targets survive confirmation with their permissions and no credited bytes.${NC}"

# Change matched entries after find has selected them. Sort the saved stream so
# the unchanged controls reach the mover after the two stale matches.
for queued_sudo in false true; do
  [[ "$queued_sudo" == false || "$EUID" -ne 0 ]] || continue
  setup_mock_env
  queued_root="$MOCK_HOME/queued"
  mkdir -- "$queued_root"
  printf 'keep\n' > "$queued_root/refreshed"
  touch "$queued_root/replaced"
  printf 'move\n' > "$queued_root/still-old"
  ln -s missing "$queued_root/still-link"
  touch -h -d '20 days ago' "$queued_root/"*
  cat > "$TEST_ENV_DIR/queued.conf" <<'EOF'
safe|Queued|$HOME/queued|Queued aged files|1||
EOF
  cat > "$TEST_ENV_DIR/bin/find" <<'QUEUED_FIND'
#!/usr/bin/env bash
set -eu
if [[ "$1" == "$HOME/queued" && "${!#}" == -print0 ]]; then
  /usr/bin/find "$@" > "$TEST_ENV_DIR/queued.paths"
  # Still older than the configured day, but not a match for -mtime +7.
  touch -d '7 days ago' "$1/refreshed"
  mv -- "$1/replaced" "$TEST_ENV_DIR/original"
  mkdir -- "$1/replaced"
  touch -d '20 days ago' "$1/replaced"
  exec sort -z "$TEST_ENV_DIR/queued.paths"
fi
exec /usr/bin/find "$@"
QUEUED_FIND
  chmod +x "$TEST_ENV_DIR/bin/find"
  if [[ "$queued_sudo" == true ]]; then
    chmod 000 "$queued_root"
  fi
  MOCK_SUDO_UNLOCK_PATH="$queued_root" run_test_case "Queued Aged Quarantine Rechecks Type And Age (sudo=$queued_sudo)" 0 queued.log \
    --config "$TEST_ENV_DIR/queued.conf" --min-age 7 --clean --trash --force
  queued_meta=$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -name quarantine.meta -print -quit)
  queued_payload="${queued_meta%/*}/0_Queued"
  if ! grep -qx 'keep' "$queued_root/refreshed" || [[ ! -d "$queued_root/replaced" ]] \
     || [[ -e "$queued_payload/refreshed" || -e "$queued_payload/replaced" ]] \
     || [[ -e "$queued_root/still-old" || -L "$queued_root/still-link" ]] \
     || ! grep -qx 'move' "$queued_payload/still-old" || [[ "$(readlink "$queued_payload/still-link")" != missing ]] \
     || ! grep -qF "aged|0_Queued|$queued_root|$queued_sudo|" "$queued_meta"; then
    echo -e "${RED}FAIL: aged quarantine did not keep the changed entries and move the unchanged matches (sudo=$queued_sudo).${NC}"
    exit 1
  fi
done

# Inner privileged path re-checks in quarantine_move_full,
# delete_path_full, and aged find -delete must still refuse swaps occurring
# after the outer execution-loop pre-check passes.
if [[ "$EUID" -ne 0 ]]; then
  echo -e "\n${BOLD}Test Case: Inner Privileged Path Rechecks Refuse Post-Outer-Check Swaps${NC}"

  # (a) quarantine_move_full: swap on the owner stat -c '%u|%g' after outer check.
  setup_mock_env
  in_q_canary="$OUTSIDE_DIR/etc_canary_inner_qfull"
  in_q_src="$MOCK_HOME/.cache/priv_inner_qfull"
  in_q_saved="$TEST_ENV_DIR/saved_cache_inner_qfull"
  mkdir -p "$in_q_canary/priv_inner_qfull" "$in_q_src"
  printf 'must-survive-inner-qfull\n' > "$in_q_canary/priv_inner_qfull/secret.txt"
  printf 'cache-inner-qfull\n' > "$in_q_src/payload.txt"
  chmod 000 "$in_q_src"
  cat > "$TEST_ENV_DIR/priv_inner_qfull.conf" <<'EOF'
safe|Priv Inner QFull|$HOME/.cache/priv_inner_qfull|Inner quarantine_move_full race|0||
EOF
  in_q_marker="$TEST_ENV_DIR/inner_qfull_swapped"
  in_q_log="$TEST_ENV_DIR/inner_qfull.sudo"
  : > "$in_q_log"
  cat > "$TEST_ENV_DIR/hook_inner_qfull.sh" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "du" ]]; then
  chmod 755 "$in_q_src" 2>/dev/null || true
fi
if [[ ! -f "$in_q_marker" && "\${1:-}" == "stat" && "\${2:-}" == "-c" && "\${3:-}" == "%u|%g" ]]; then
  : > "$in_q_marker"
  mv "$MOCK_HOME/.cache" "$in_q_saved"
  ln -s "$in_q_canary" "$MOCK_HOME/.cache"
fi
EOF
  chmod +x "$TEST_ENV_DIR/hook_inner_qfull.sh"
  in_q_ok=true
  MOCK_SUDO_LOG="$in_q_log" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_inner_qfull.sh" \
    run_test_case "Inner quarantine_move_full Path Recheck" 1 "priv_inner_qfull.log" \
      --config "$TEST_ENV_DIR/priv_inner_qfull.conf" --clean --trash --force || in_q_ok=false
  chmod 755 "$in_q_saved/priv_inner_qfull" "$in_q_src" 2>/dev/null || true
  if [[ "$in_q_ok" != true ]] \
     || [[ ! -f "$in_q_marker" ]] \
     || ! grep -qx 'must-survive-inner-qfull' "$in_q_canary/priv_inner_qfull/secret.txt" \
     || ! grep -qx 'cache-inner-qfull' "$in_q_saved/priv_inner_qfull/payload.txt" \
     || ! grep -qF "changed since analysis; refusing to move to quarantine." "$TEST_ENV_DIR/priv_inner_qfull.log" \
     || grep -qF "Error: Skipping 'Priv Inner QFull'" "$TEST_ENV_DIR/priv_inner_qfull.log" \
     || grep -qE '^(mv |python3 -IBS -c exec\("# payload-move-noreplace)' "$in_q_log"; then
    echo -e "${RED}FAIL: inner quarantine_move_full path recheck did not refuse post-outer-check swap.${NC}"
    cat "$TEST_ENV_DIR/priv_inner_qfull.log" "$in_q_log" 2>/dev/null || true
    exit 1
  fi

  # (b) delete_path_full: let the outer check pass, then swap on the next sudo call.
  setup_mock_env
  in_df_canary="$OUTSIDE_DIR/etc_canary_inner_dfull"
  in_df_src="$MOCK_HOME/.cache/priv_inner_dfull"
  in_df_saved="$TEST_ENV_DIR/saved_cache_inner_dfull"
  mkdir -p "$in_df_canary/priv_inner_dfull" "$in_df_src"
  printf 'must-survive-inner-dfull\n' > "$in_df_canary/priv_inner_dfull/secret.txt"
  printf 'cache-inner-dfull\n' > "$in_df_src/cache.txt"
  chmod 000 "$in_df_src"
  cat > "$TEST_ENV_DIR/priv_inner_dfull.conf" <<'EOF'
safe|Priv Inner DFull|$HOME/.cache/priv_inner_dfull|Inner delete_path_full race|0||
EOF
  in_df_seen="$TEST_ENV_DIR/inner_dfull_seen_outer"
  in_df_marker="$TEST_ENV_DIR/inner_dfull_swapped"
  in_df_log="$TEST_ENV_DIR/inner_dfull.sudo"
  in_df_report="${XDG_STATE_HOME:-$MOCK_HOME/.local/state}/linux-cleaner/last-report.txt"
  : > "$in_df_log"
  cat > "$TEST_ENV_DIR/hook_inner_dfull.sh" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "du" ]]; then
  chmod 755 "$in_df_src" 2>/dev/null || true
fi
if [[ -f "$in_df_report" ]]; then
  if [[ ! -f "$in_df_seen" && "\${1:-}" == "bash" && "\${2:-}" == "-c" ]]; then
    : > "$in_df_seen"
  elif [[ -f "$in_df_seen" && ! -f "$in_df_marker" ]]; then
    : > "$in_df_marker"
    mv "$MOCK_HOME/.cache" "$in_df_saved"
    ln -s "$in_df_canary" "$MOCK_HOME/.cache"
  fi
fi
EOF
  chmod +x "$TEST_ENV_DIR/hook_inner_dfull.sh"
  in_df_ok=true
  MOCK_SUDO_LOG="$in_df_log" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_inner_dfull.sh" \
    run_test_case "Inner delete_path_full Path Recheck" 1 "priv_inner_dfull.log" \
      --config "$TEST_ENV_DIR/priv_inner_dfull.conf" --clean --force || in_df_ok=false
  chmod 755 "$in_df_saved/priv_inner_dfull" "$in_df_src" 2>/dev/null || true
  if [[ "$in_df_ok" != true ]] \
     || [[ ! -f "$in_df_marker" ]] \
     || ! grep -qx 'must-survive-inner-dfull' "$in_df_canary/priv_inner_dfull/secret.txt" \
     || ! grep -qx 'cache-inner-dfull' "$in_df_saved/priv_inner_dfull/cache.txt" \
     || ! grep -qF "Refusing to delete '$in_df_src' with sudo: path changed since analysis." "$TEST_ENV_DIR/priv_inner_dfull.log" \
     || grep -qF "Error: Skipping 'Priv Inner DFull'" "$TEST_ENV_DIR/priv_inner_dfull.log" \
     || grep -qE '^rm ' "$in_df_log"; then
    echo -e "${RED}FAIL: inner delete_path_full path recheck did not refuse post-outer-check swap.${NC}"
    cat "$TEST_ENV_DIR/priv_inner_dfull.log" "$in_df_log" 2>/dev/null || true
    exit 1
  fi

  # (c) aged find -delete: let the outer check pass, then swap on test -d before find -delete.
  setup_mock_env
  in_da_canary="$OUTSIDE_DIR/etc_canary_inner_daged"
  in_da_src="$MOCK_HOME/.cache/priv_inner_daged"
  in_da_saved="$TEST_ENV_DIR/saved_cache_inner_daged"
  mkdir -p "$in_da_canary/priv_inner_daged" "$in_da_src"
  printf 'must-survive-inner-daged\n' > "$in_da_canary/priv_inner_daged/secret_old.txt"
  printf 'old-inner-daged\n' > "$in_da_src/old.txt"
  touch -d '10 days ago' "$in_da_canary/priv_inner_daged/secret_old.txt" "$in_da_src/old.txt"
  chmod 000 "$in_da_src"
  cat > "$TEST_ENV_DIR/priv_inner_daged.conf" <<'EOF'
safe|Priv Inner DAged|$HOME/.cache/priv_inner_daged|Inner aged find -delete race|7||
EOF
  in_da_seen="$TEST_ENV_DIR/inner_daged_seen_outer"
  in_da_marker="$TEST_ENV_DIR/inner_daged_swapped"
  in_da_log="$TEST_ENV_DIR/inner_daged.sudo"
  in_da_report="${XDG_STATE_HOME:-$MOCK_HOME/.local/state}/linux-cleaner/last-report.txt"
  : > "$in_da_log"
  cat > "$TEST_ENV_DIR/hook_inner_daged.sh" <<EOF
#!/usr/bin/env bash
if [[ -f "$in_da_report" ]]; then
  if [[ ! -f "$in_da_seen" && "\${1:-}" == "bash" && "\${2:-}" == "-c" ]]; then
    : > "$in_da_seen"
  elif [[ -f "$in_da_seen" && ! -f "$in_da_marker" && "\${1:-}" == "test" && "\${2:-}" == "-d" ]]; then
    : > "$in_da_marker"
    mv "$MOCK_HOME/.cache" "$in_da_saved"
    ln -s "$in_da_canary" "$MOCK_HOME/.cache"
  fi
fi
EOF
  chmod +x "$TEST_ENV_DIR/hook_inner_daged.sh"
  in_da_ok=true
  MOCK_SUDO_UNLOCK_PATH="$in_da_src" MOCK_SUDO_LOG="$in_da_log" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_inner_daged.sh" \
    run_test_case "Inner Aged Delete Path Recheck" 1 "priv_inner_daged.log" \
      --config "$TEST_ENV_DIR/priv_inner_daged.conf" --clean --force || in_da_ok=false
  chmod 755 "$in_da_saved/priv_inner_daged" "$in_da_src" 2>/dev/null || true
  if [[ "$in_da_ok" != true ]] \
     || [[ ! -f "$in_da_marker" ]] \
     || ! grep -qx 'must-survive-inner-daged' "$in_da_canary/priv_inner_daged/secret_old.txt" \
     || ! grep -qx 'old-inner-daged' "$in_da_saved/priv_inner_daged/old.txt" \
     || ! grep -qF "Refusing to clean '$in_da_src' with sudo: path changed since analysis." "$TEST_ENV_DIR/priv_inner_daged.log" \
     || grep -qF "Error: Skipping 'Priv Inner DAged'" "$TEST_ENV_DIR/priv_inner_daged.log" \
     || grep -qE '^rm | -delete' "$in_da_log"; then
    echo -e "${RED}FAIL: inner aged find -delete path recheck did not refuse post-outer-check swap.${NC}"
    cat "$TEST_ENV_DIR/priv_inner_daged.log" "$in_da_log" 2>/dev/null || true
    exit 1
  fi
  echo -e "${GREEN}PASS: inner privileged path rechecks in quarantine_move_full, delete_path_full, and aged find -delete refuse post-outer-check swaps.${NC}"
fi

# cleaner_lock_held_by_other must not follow a symlinked cleaner.lock (or
# symlinked ~/.cache/linux-cleaner dir) pointing at an unrelated held flock:
# a record-less payload session must still count corrupted.
echo -e "\n${BOLD}Test Case: Symlinked cleaner.lock Does Not Suppress Corrupted Session${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$MOCK_HOME" "$OUTSIDE_DIR" <<'PY'; then
import fcntl
import json
import os
import signal
import subprocess
import sys
import time
from pathlib import Path

cleaner = sys.argv[1]
home = Path(sys.argv[2])
outside = Path(sys.argv[3])
base_env = {"HOME": str(home), "PATH": os.environ["PATH"], "TMPDIR": os.environ.get("TMPDIR", "/tmp"), "NO_COLOR": "1"}

cfg_dir = home / ".config" / "linux-cleaner"
cfg_dir.mkdir(parents=True, exist_ok=True)
cfg = cfg_dir / "cleaner.conf"
dummy = home / "dummy_symlock"
dummy.mkdir(exist_ok=True)
cfg.write_text(f"safe|Dummy|{dummy}|dummy desc|0||\n", encoding="utf-8")

def start_holder(path):
    proc = subprocess.Popen(
        [sys.executable, "-c",
         "import fcntl, sys, time; f = open(sys.argv[1], 'w'); "
         "fcntl.flock(f, fcntl.LOCK_EX); sys.stdout.write('ok\\n'); sys.stdout.flush(); time.sleep(30)",
         str(path)],
        start_new_session=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        text=True,
    )
    assert proc.stdout.readline().strip() == "ok", "flock holder did not lock"
    return proc

def stop_holder(proc):
    try:
        os.killpg(proc.pid, signal.SIGTERM)
    except ProcessLookupError:
        pass
    proc.wait(timeout=10)

# Control: a real held cleaner.lock suppresses the record-less payload defect.
q_base = home / ".cache" / "linux-cleaner" / "quarantine"
sess = q_base / "20260101-000003-1"
sess.mkdir(parents=True)
(sess / "in_flight_payload").write_text("moving\n", encoding="utf-8")
lock_file = home / ".cache" / "linux-cleaner" / "cleaner.lock"
holder = start_holder(lock_file)
try:
    r = subprocess.run([cleaner, "--list-sessions", "--json"], env=base_env,
                       capture_output=True, text=True, check=False, timeout=30)
    assert r.returncode == 0, r
    assert json.loads(r.stdout)["corrupted_count"] == 0, r.stdout
finally:
    stop_holder(holder)

# 1. Symlinked cleaner.lock pointing at an unrelated held flock.
other_lock = outside / "unrelated_held.lock"
lock_file.unlink()
lock_file.symlink_to(other_lock)
holder = start_holder(other_lock)
try:
    r = subprocess.run([cleaner, "--list-sessions", "--json"], env=base_env,
                       capture_output=True, text=True, check=False, timeout=30)
    assert r.returncode == 0, r
    lj = json.loads(r.stdout)
    assert lj["corrupted_count"] == 1 and lj["sessions"][0]["healthy"] is False, lj
    r = subprocess.run([cleaner, "--doctor", "--strict", "--json", "--config", str(cfg)],
                       env=base_env, capture_output=True, text=True, check=False, timeout=30)
    assert r.returncode == 1, r
    assert json.loads(r.stdout)["quarantine"]["corrupted_count"] == 1, r.stdout
finally:
    stop_holder(holder)

# 2. Symlinked ~/.cache/linux-cleaner directory containing a held cleaner.lock.
sym_home = home / "sym_probe_dir_home"
real_cache = outside / "real_probe_cache"
(real_cache / "quarantine" / "20260101-000003-2").mkdir(parents=True)
(real_cache / "quarantine" / "20260101-000003-2" / "in_flight_payload").write_text("moving\n", encoding="utf-8")
(sym_home / ".cache").mkdir(parents=True)
(sym_home / ".cache" / "linux-cleaner").symlink_to(real_cache)
holder = start_holder(real_cache / "cleaner.lock")
try:
    env_sym = dict(base_env, HOME=str(sym_home))
    r = subprocess.run([cleaner, "--list-sessions", "--json"], env=env_sym,
                       capture_output=True, text=True, check=False, timeout=30)
    assert r.returncode == 0, r
    lj = json.loads(r.stdout)
    assert lj["corrupted_count"] == 1 and lj["sessions"][0]["healthy"] is False, lj
finally:
    stop_holder(holder)
PY
  echo -e "${RED}FAIL: Symlinked cleaner.lock Does Not Suppress Corrupted Session checks failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: cleaner_lock_held_by_other ignores symlinked cleaner.lock and symlinked cache directories.${NC}"

# A non-blank quarantine.meta record whose TYPE field is empty must count as an
# unknown-type problem record instead of being skipped as blank.
echo -e "\n${BOLD}Test Case: Empty-TYPE Quarantine Metadata Record Is Corrupted And Preserved${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$MOCK_HOME" <<'PY'; then
import json, os, shutil, subprocess, sys
from pathlib import Path

cleaner = sys.argv[1]
home = Path(sys.argv[2])
base_env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
base_env.update(HOME=str(home), NO_COLOR="1")

cfg_dir = home / ".config" / "linux-cleaner"
cfg_dir.mkdir(parents=True, exist_ok=True)
cfg = cfg_dir / "cleaner.conf"
dummy = home / "dummy_empty_type"
dummy.mkdir(exist_ok=True)
cfg.write_text(f"safe|Dummy|{dummy}|dummy desc|0||\n", encoding="utf-8")

q_base = home / ".cache" / "linux-cleaner" / "quarantine"
uid, gid = os.getuid(), os.getgid()

def run(*args):
    return subprocess.run([cleaner, *args], env=base_env, capture_output=True, text=True, check=False, timeout=30)

# Case 1: Empty-TYPE record WITH payload present plus blank and comment lines.
s1 = q_base / "2026-03-01_00-00-00"
s1.mkdir(parents=True)
(s1 / "0_Lost").write_text("precious\n", encoding="utf-8")
lost_dest = home / "lost"
(s1 / "quarantine.meta").write_text(
    f"\n   # comment line\n|0_Lost|{lost_dest}|false|{uid}|{gid}\n",
    encoding="utf-8",
)

r_lj = run("--list-sessions", "--json")
assert r_lj.returncode == 0 and r_lj.stderr == "", r_lj
lj = json.loads(r_lj.stdout)
assert lj["corrupted_count"] == 1 and len(lj["sessions"]) == 1, lj
sec = lj["sessions"][0]
assert sec["problem_record_count"] == 1 and sec["healthy"] is False, sec
assert sec["unrecorded_entry_count"] == 0, sec
assert sec["targets"] == [{"type": "", "path": str(lost_dest)}], sec

r_lh = run("--list-sessions")
assert r_lh.returncode == 0 and r_lh.stderr == "", r_lh
assert "  corrupted" in r_lh.stdout and str(lost_dest) in r_lh.stdout, r_lh.stdout
assert "Unrecorded entries:" not in r_lh.stdout, r_lh.stdout

r_pj = run("--purge-sessions", "all", "--dry-run", "--json")
assert r_pj.returncode == 0 and r_pj.stderr == "", r_pj
pj = json.loads(r_pj.stdout)
assert pj["corrupted_count"] == 1 and pj["sessions"][0]["problem_record_count"] == 1 and pj["sessions"][0]["healthy"] is False, pj
assert pj["sessions"][0]["targets"] == [{"type": "", "path": str(lost_dest)}], pj

r_rj = run("--restore", s1.name, "--dry-run", "--json")
assert r_rj.returncode == 0 and r_rj.stderr == "", r_rj
rj = json.loads(r_rj.stdout)
assert rj["problem_record_count"] == 1 and rj["healthy"] is False and rj["unrecorded_entry_count"] == 0, rj
assert rj["counts"]["unknown_type"] == 1, rj
assert rj["records"] == [{
    "type": "",
    "original_path": str(lost_dest),
    "relative_path": "0_Lost",
    "use_sudo": False,
    "status": "unknown_type",
}], rj

r_doc = run("--doctor", "--strict", "--json", "--config", str(cfg))
assert r_doc.returncode == 1, r_doc
dj = json.loads(r_doc.stdout)
assert dj["quarantine"]["corrupted_count"] == 1, dj["quarantine"]

r_res = run("--restore", s1.name, "--force")
assert r_res.returncode == 1, r_res
assert "Unknown restore type" in r_res.stderr, r_res
assert "Restoration complete!" not in r_res.stdout, r_res
assert s1.is_dir() and (s1 / "0_Lost").is_file() and (s1 / "quarantine.meta").is_file(), "restore deleted session"

# Case 2: Empty-TYPE record WITHOUT payload on disk (previously deleted by --restore with exit 0).
shutil.rmtree(s1)
s2 = q_base / "2026-03-02_00-00-00"
s2.mkdir(parents=True)
lost_missing = home / "lost_missing"
(s2 / "quarantine.meta").write_text(f"|0_Lost|{lost_missing}|false|{uid}|{gid}\n", encoding="utf-8")

r_lj2 = run("--list-sessions", "--json")
assert r_lj2.returncode == 0, r_lj2
lj2 = json.loads(r_lj2.stdout)
assert lj2["corrupted_count"] == 1 and lj2["sessions"][0]["problem_record_count"] == 1 and lj2["sessions"][0]["healthy"] is False, lj2

r_doc2 = run("--doctor", "--strict", "--json", "--config", str(cfg))
assert r_doc2.returncode == 1, r_doc2
assert json.loads(r_doc2.stdout)["quarantine"]["corrupted_count"] == 1, r_doc2.stdout

r_res2 = run("--restore", s2.name, "--force")
assert r_res2.returncode == 1, r_res2
assert "Restoration complete!" not in r_res2.stdout, r_res2
assert s2.is_dir() and (s2 / "quarantine.meta").is_file(), "restore deleted session with empty-TYPE record"

# Control: blank and comment lines alongside a healthy record remain healthy.
shutil.rmtree(s2)
s3 = q_base / "2026-03-03_00-00-00"
s3.mkdir(parents=True)
(s3 / "0_Ok").write_text("ok\n", encoding="utf-8")
(s3 / "quarantine.meta").write_text(
    f"\n  # comment only\nfull|0_Ok|{home / 'ok_dest'}|false|{uid}|{gid}\n",
    encoding="utf-8",
)
r_lj3 = run("--list-sessions", "--json")
assert r_lj3.returncode == 0, r_lj3
lj3 = json.loads(r_lj3.stdout)
assert lj3["corrupted_count"] == 0 and lj3["sessions"][0]["problem_record_count"] == 0 and lj3["sessions"][0]["healthy"] is True, lj3
r_doc3 = run("--doctor", "--strict", "--json", "--config", str(cfg))
assert r_doc3.returncode == 0, r_doc3
PY
  echo -e "${RED}FAIL: Empty-TYPE Quarantine Metadata Record test failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: Empty-TYPE quarantine.meta records count as corrupted and fail restore while preserving the session.${NC}"

# log_operation must require the resolved log path strictly under HOME and not an existing
# directory, warning once and disabling logging without rotating beside HOME or spamming EISDIR.
echo -e "\n${BOLD}Test Case: Log Path Refuses HOME And Existing Directories${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'PY'; then
import os, subprocess, sys
from pathlib import Path

cleaner = sys.argv[1]
work = Path(sys.argv[2]) / "log_dir_guard"
home = work / "home"
home.mkdir(parents=True)

def prep_targets():
    for name in ("t1", "t2"):
        d = home / ".cache" / name
        d.mkdir(parents=True, exist_ok=True)
        (d / "f.txt").write_text("payload\n", encoding="utf-8")

cfg = work / "cleaner.conf"
cfg.write_text(
    "safe|Target One|$HOME/.cache/t1|first target|0||\n"
    "safe|Target Two|$HOME/.cache/t2|second target|0||\n",
    encoding="utf-8",
)
existing_dir = home / "logs_dir"
existing_dir.mkdir()
dir_link = home / "logs_dir_link"
dir_link.symlink_to(existing_dir)

base_env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
base_env.update(HOME=str(home), XDG_STATE_HOME=str(work / "state"), NO_COLOR="1")

def run_clean(log_arg, extra_args=()):
    prep_targets()
    return subprocess.run(
        [cleaner, "--config", str(cfg), "--clean", "--force", "--log", log_arg, *extra_args],
        env=base_env,
        capture_output=True,
        text=True,
        check=False,
        timeout=30,
    )

# 1. --log ~ (and --log "$HOME") with --log-max-size 1: warn once, disable logging, never rotate beside HOME.
for arg in ("~", str(home)):
    r = run_clean(arg, ("--log-max-size", "1"))
    assert r.returncode == 0, (arg, r)
    assert r.stderr.count("logging disabled.") == 1, (arg, r.stderr)
    assert "Refusing to write log outside $HOME" in r.stderr, (arg, r.stderr)
    assert "could not write to log" not in r.stderr, (arg, r.stderr)
    assert not (work / "home.1").exists(), (arg, "rotation created sibling beside HOME")

# 2. --log on an existing directory (and symlink to existing directory) under HOME: warn once, disable logging.
for arg in (str(existing_dir), str(dir_link)):
    r = run_clean(arg)
    assert r.returncode == 0, (arg, r)
    assert r.stderr.count("logging disabled.") == 1, (arg, r.stderr)
    assert "Refusing to write log to directory" in r.stderr, (arg, r.stderr)
    assert "could not write to log" not in r.stderr, (arg, r.stderr)

# 3. Control: valid log path under HOME logs both cleaned targets without warnings.
valid_log = home / ".cache" / "linux-cleaner" / "ops.log"
r_ok = run_clean(str(valid_log))
assert r_ok.returncode == 0, r_ok
assert "logging disabled." not in r_ok.stderr and "could not write to log" not in r_ok.stderr, r_ok.stderr
log_txt = valid_log.read_text(encoding="utf-8")
assert "target='Target One'" in log_txt and "target='Target Two'" in log_txt, log_txt
PY
  echo -e "${RED}FAIL: Log Path Refuses HOME And Existing Directories test failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --log ~ and existing directory log paths warn once and disable logging without EISDIR spam or beside-HOME rotation.${NC}"

# restore_quarantine metadata writers must skip trimmed blank and #-comment lines:
# selective --only reconciliation must retire the session once the last real record
# is restored (and never count comments as targets), and aged checkpoint rewrites
# must leave # lines untouched verbatim.
echo -e "\n${BOLD}Test Case: Quarantine Metadata Writers Skip Blank And Comment Lines${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'PY'; then
import os, subprocess, sys
from pathlib import Path

cleaner = sys.argv[1]
work = Path(sys.argv[2]) / "meta_writers_comments"
home = work / "home"
qbase = home / ".cache" / "linux-cleaner" / "quarantine"
qbase.mkdir(parents=True)
uid, gid = os.getuid(), os.getgid()

base_env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
base_env.update(HOME=str(home), XDG_STATE_HOME=str(work / "state"), NO_COLOR="1")

def run_cleaner(*args):
    return subprocess.run(
        [cleaner, *args],
        env=base_env,
        capture_output=True,
        text=True,
        check=False,
        timeout=30,
    )

# 1. Selective --restore S --only ok with indented comment and whitespace-only lines retires S.
s1 = qbase / "2026-01-01_00-00-01"
(s1 / "0_Ok").mkdir(parents=True)
(s1 / "0_Ok" / "a.txt").write_text("ok\n", encoding="utf-8")
ok_orig = home / "restore_ok_only"
(s1 / "quarantine.meta").write_text(
    f"  # leading comment\n   \t  \nfull|0_Ok|{ok_orig}|false|{uid}|{gid}\n# trailing\n",
    encoding="utf-8",
)
r1 = run_cleaner("--restore", s1.name, "--only", "restore_ok_only")
assert r1.returncode == 0, r1
assert not s1.exists(), f"session should be retired, stdout={r1.stdout!r} stderr={r1.stderr!r}"
assert "kept:" not in r1.stdout, r1.stdout
assert (ok_orig / "a.txt").read_text(encoding="utf-8") == "ok\n"

# 2. Selective --restore S --only ok with a sibling real record counts only real targets.
s2 = qbase / "2026-01-01_00-00-02"
(s2 / "0_Ok").mkdir(parents=True)
(s2 / "0_Ok" / "b.txt").write_text("b\n", encoding="utf-8")
(s2 / "1_Keep").mkdir(parents=True)
(s2 / "1_Keep" / "c.txt").write_text("c\n", encoding="utf-8")
ok2 = home / "restore_ok_two"
keep2 = home / "restore_keep_two"
(s2 / "quarantine.meta").write_text(
    f"  # comment\n   \nfull|0_Ok|{ok2}|false|{uid}|{gid}\nfull|1_Keep|{keep2}|false|{uid}|{gid}\n",
    encoding="utf-8",
)
r2 = run_cleaner("--restore", s2.name, "--only", "restore_ok_two")
assert r2.returncode == 0, r2
assert s2.exists(), r2
assert "kept: 1 target(s) still quarantined." in r2.stdout, r2.stdout
assert (s2 / "quarantine.meta").read_text(encoding="utf-8") == f"full|1_Keep|{keep2}|false|{uid}|{gid}\n"

# 3. Aged checkpoint rewrite must leave # lines matching |<rel>| untouched verbatim.
s3 = qbase / "2026-01-01_00-00-03"
(s3 / "0_Aged").mkdir(parents=True)
(s3 / "0_Aged" / "old.txt").write_text("aged\n", encoding="utf-8")
# Extra unrecorded file prevents session retirement without triggering reconciliation,
# leaving the checkpointed quarantine.meta on disk for inspection.
(s3 / "unrecorded.txt").write_text("keep-session\n", encoding="utf-8")
aged_orig = home / "restore_aged_target"
(s3 / "quarantine.meta").write_text(
    f"# note|0_Aged|/x\n  # indent|0_Aged|/y\naged|0_Aged|{aged_orig}|false|{uid}|{gid}\n",
    encoding="utf-8",
)
r3 = run_cleaner("--restore", s3.name)
assert r3.returncode == 1, r3
assert "Unrecorded quarantine payload remains" in r3.stderr, r3.stderr
assert (aged_orig / "old.txt").read_text(encoding="utf-8") == "aged\n"
meta3 = (s3 / "quarantine.meta").read_text(encoding="utf-8").splitlines()
assert meta3 == [
    "# note|0_Aged|/x",
    "  # indent|0_Aged|/y",
    f"aged-restored|0_Aged|{aged_orig}|false|{uid}|{gid}",
], meta3
PY
  echo -e "${RED}FAIL: Quarantine Metadata Writers Skip Blank And Comment Lines test failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: Quarantine metadata writers skip blank and comment lines without retaining or rewriting them.${NC}"

# Non-regular .hold entries (directories or symlinks) must count as unrecorded entries
# and as session problems when no active records exist, matching restore_quarantine.
echo -e "\n${BOLD}Test Case: Non-Regular Hold Marker Counts As Unrecorded And Corrupted${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'PY'; then
import json, os, subprocess, sys
from pathlib import Path

cleaner = sys.argv[1]
work = Path(sys.argv[2]) / "nonregular_hold"
home = work / "home"
qbase = home / ".cache" / "linux-cleaner" / "quarantine"
qbase.mkdir(parents=True)
uid, gid = os.getuid(), os.getgid()

base_env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
base_env.update(HOME=str(home), XDG_STATE_HOME=str(work / "state"), NO_COLOR="1")

def run_json(*args):
    r = subprocess.run(
        [cleaner, *args],
        env=base_env,
        capture_output=True,
        text=True,
        check=False,
        timeout=30,
    )
    assert r.returncode == 0, (args, r.returncode, r.stdout, r.stderr)
    return json.loads(r.stdout)

# 1. Directory .hold alongside a recorded target: unrecorded_entry_count == 1 in restore preview.
s_dir_rec = qbase / "2026-01-02_00-00-01"
(s_dir_rec / "0_Item").mkdir(parents=True)
(s_dir_rec / "0_Item" / "f.txt").write_text("data\n", encoding="utf-8")
(s_dir_rec / ".hold").mkdir()
(s_dir_rec / "quarantine.meta").write_text(
    f"full|0_Item|{home / 'orig1'}|false|{uid}|{gid}\n",
    encoding="utf-8",
)
d1 = run_json("--restore", s_dir_rec.name, "--dry-run", "--json")
assert d1["unrecorded_entry_count"] == 1, d1

# 2. Directory .hold in a record-less session: unrecorded == 1, problem == 1, healthy == False.
s_dir_empty = qbase / "2026-01-02_00-00-02"
s_dir_empty.mkdir(parents=True)
(s_dir_empty / ".hold").mkdir()
(s_dir_empty / "quarantine.meta").write_text("", encoding="utf-8")
d2 = run_json("--restore", s_dir_empty.name, "--dry-run", "--json")
assert d2["unrecorded_entry_count"] == 1, d2
assert d2["problem_record_count"] == 1, d2
assert d2["healthy"] is False, d2

# 3. Symlink .hold (pointing to a regular file) in a record-less session: unrecorded == 1, problem == 1, healthy == False.
s_link = qbase / "2026-01-02_00-00-03"
s_link.mkdir(parents=True)
outside_file = work / "hold_target.txt"
outside_file.write_text("x\n", encoding="utf-8")
(s_link / ".hold").symlink_to(outside_file)
(s_link / "quarantine.meta").write_text("", encoding="utf-8")
d3 = run_json("--restore", s_link.name, "--dry-run", "--json")
assert d3["unrecorded_entry_count"] == 1, d3
assert d3["problem_record_count"] == 1, d3
assert d3["healthy"] is False, d3

# 4. Control: regular-file .hold stays excluded (unrecorded == 0, problem == 0, healthy == True).
s_reg = qbase / "2026-01-02_00-00-04"
s_reg.mkdir(parents=True)
(s_reg / ".hold").write_text("", encoding="utf-8")
(s_reg / "quarantine.meta").write_text("", encoding="utf-8")
d4 = run_json("--restore", s_reg.name, "--dry-run", "--json")
assert d4["unrecorded_entry_count"] == 0, d4
assert d4["problem_record_count"] == 0, d4
assert d4["healthy"] is True, d4
assert d4["held"] is True, d4

# 5. --list-sessions --json agrees across all four sessions.
ls_data = run_json("--list-sessions", "--json")
by_ts = {s["timestamp"]: s for s in ls_data["sessions"]}
assert by_ts[s_dir_rec.name]["unrecorded_entry_count"] == 1, by_ts[s_dir_rec.name]
assert by_ts[s_dir_empty.name]["unrecorded_entry_count"] == 1, by_ts[s_dir_empty.name]
assert by_ts[s_dir_empty.name]["problem_record_count"] == 1, by_ts[s_dir_empty.name]
assert by_ts[s_dir_empty.name]["healthy"] is False, by_ts[s_dir_empty.name]
assert by_ts[s_link.name]["unrecorded_entry_count"] == 1, by_ts[s_link.name]
assert by_ts[s_link.name]["problem_record_count"] == 1, by_ts[s_link.name]
assert by_ts[s_link.name]["healthy"] is False, by_ts[s_link.name]
assert by_ts[s_reg.name]["unrecorded_entry_count"] == 0, by_ts[s_reg.name]
assert by_ts[s_reg.name]["problem_record_count"] == 0, by_ts[s_reg.name]
assert by_ts[s_reg.name]["healthy"] is True, by_ts[s_reg.name]
PY
  echo -e "${RED}FAIL: Non-Regular Hold Marker Counts As Unrecorded And Corrupted test failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: Directory and symlink .hold markers report as unrecorded and corrupted while regular-file .hold stays excluded.${NC}"

# When stat -c fails on a session directory, session mdate pipelines must fall back
# cleanly under set -euo pipefail instead of aborting silently.
echo -e "\n${BOLD}Test Case: Session Date Stat Failure Falls Back Cleanly${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'PY'; then
import json, os, shutil, stat, subprocess, sys
from pathlib import Path

cleaner = sys.argv[1]
work = Path(sys.argv[2]) / "stat_mdate_fallback"
home = work / "home"
qbase = home / ".cache" / "linux-cleaner" / "quarantine"
sess = qbase / "2026-01-03_00-00-01"
(sess / "0_Item").mkdir(parents=True)
(sess / "0_Item" / "f.txt").write_text("hi\n", encoding="utf-8")
uid, gid = os.getuid(), os.getgid()
(sess / "quarantine.meta").write_text(
    f"full|0_Item|{home / 'orig'}|false|{uid}|{gid}\n",
    encoding="utf-8",
)

real_stat = shutil.which("stat")
assert real_stat, "stat binary not found"
stub_bin = work / "stub_bin"
stub_bin.mkdir(parents=True)
stub_stat = stub_bin / "stat"
stub_stat.write_text(
    f"#!/usr/bin/env bash\n"
    f"for arg in \"$@\"; do\n"
    f"  [[ \"$arg\" == -c ]] && exit 1\n"
    f"done\n"
    f"exec {real_stat!r} \"$@\"\n",
    encoding="utf-8",
)
stub_stat.chmod(0o755)

env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
env.update(
    HOME=str(home),
    XDG_STATE_HOME=str(work / "state"),
    NO_COLOR="1",
    PATH=f"{stub_bin}:{os.environ.get('PATH', '')}",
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

r_restore = run_cmd("--restore", sess.name, "--dry-run")
assert r_restore.returncode == 0, r_restore
assert "date=?" in r_restore.stdout, r_restore.stdout

r_list = run_cmd("--list-sessions")
assert r_list.returncode == 0, r_list
assert "date=?" in r_list.stdout, r_list.stdout

r_list_json = run_cmd("--list-sessions", "--json")
assert r_list_json.returncode == 0, r_list_json
lj = json.loads(r_list_json.stdout)
assert lj["sessions"][0]["date"] == "", lj

r_purge = run_cmd("--purge-sessions", sess.name, "--dry-run")
assert r_purge.returncode == 0, r_purge
assert "date=?" in r_purge.stdout, r_purge.stdout

r_purge_json = run_cmd("--purge-sessions", sess.name, "--dry-run", "--json")
assert r_purge_json.returncode == 0, r_purge_json
pj = json.loads(r_purge_json.stdout)
assert pj["sessions"][0]["date"] == "", pj
PY
  echo -e "${RED}FAIL: Session Date Stat Failure Falls Back Cleanly test failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: Session date stat -c failures fall back cleanly to date=? / empty JSON date with exit 0.${NC}"

# Cross-filesystem partial copies of symlinks must survive a failed quarantine.
# Completed aged restore records retain their existing rollback behavior.
echo -e "\n${BOLD}Test Case: Cross-Filesystem Symlink Partial-Copy Cleanup${NC}"
setup_mock_env
xfs_link_canary="$OUTSIDE_DIR/xfs_link_canary.txt"
printf 'canary-intact\n' > "$xfs_link_canary"
# (1) Unprivileged aged quarantine: symlink in a 0500 parent copied then mv fails.
xfs_q_src="$MOCK_HOME/.cache/xfs_link_q"
mkdir -p "$xfs_q_src/ro_sub"
ln -s "$xfs_link_canary" "$xfs_q_src/ro_sub/old_link"
touch -h -d '10 days ago' "$xfs_q_src/ro_sub/old_link"
chmod 0500 "$xfs_q_src/ro_sub"
cat > "$TEST_ENV_DIR/xfs_link_q.conf" <<'EOF'
safe|Xfs Link Q|$HOME/.cache/xfs_link_q|Cross-fs symlink in 0500 parent|7||
EOF
cat > "$TEST_ENV_DIR/bin/python3" <<'XFS_Q_PY'
#!/usr/bin/env bash
src="${@: -2:1}" dest="${!#}"
if [[ "$*" == *"# payload-move-noreplace"* && "$src" == */ro_sub/old_link ]]; then
  /usr/bin/cp -P -- "$src" "$dest"
  exit 3
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
XFS_Q_PY
cat > "$TEST_ENV_DIR/bin/mv" <<'XFS_Q_MV'
#!/usr/bin/env bash
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == */ro_sub/old_link ]]; then
  echo "mv: cannot move '${@: -2:1}' to '${!#}': Invalid cross-device link" >&2
  exit 1
fi
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
exec "$real_mv" "$@"
XFS_Q_MV
chmod +x "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
xfs_q_ok=true
run_test_case "Unprivileged Aged Quarantine Keeps Copied Partial Symlink" 1 "xfs_link_q.log" \
  --config "$TEST_ENV_DIR/xfs_link_q.conf" --clean --trash --force --no-sudo || xfs_q_ok=false
rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
chmod 700 "$xfs_q_src/ro_sub" 2>/dev/null || true
xfs_q_sess=$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -mindepth 1 -maxdepth 1 -type d -print -quit 2>/dev/null || true)
xfs_q_ls_ok=true
if [[ -n "$xfs_q_sess" ]]; then
  HOME="$MOCK_HOME" "$CLEANER_SH" --list-sessions --json > "$TEST_ENV_DIR/xfs_q_ls.json" 2>/dev/null || xfs_q_ls_ok=false
  python3 - "$TEST_ENV_DIR/xfs_q_ls.json" "$(basename "$xfs_q_sess")" <<'PY' || xfs_q_ls_ok=false
import json, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
by_ts = {s["timestamp"]: s for s in data["sessions"]}
s = by_ts[sys.argv[2]]
assert s["unrecorded_entry_count"] == 0, s
assert s["problem_record_count"] == 1, s
assert s["healthy"] is False, s
PY
fi
if [[ "$xfs_q_ok" != true || "$xfs_q_ls_ok" != true || -z "$xfs_q_sess" || ! -L "$xfs_q_sess/0_Xfs_Link_Q/ro_sub/old_link" ]] \
   || [[ ! -L "$xfs_q_src/ro_sub/old_link" ]] \
   || ! grep -qx 'canary-intact' "$xfs_link_canary"; then
  echo -e "${RED}FAIL: unprivileged aged quarantine lost a copied partial symlink or damaged the source/canary.${NC}"
  cat "$TEST_ENV_DIR/xfs_link_q.log" "$TEST_ENV_DIR/xfs_q_ls.json" 2>/dev/null || true
  exit 1
fi
# (1b) Negative guard: regular-file source must NOT unlink a symlink at dest_file.
setup_mock_env
xfs_neg_canary="$OUTSIDE_DIR/xfs_neg_canary.txt"
printf 'neg-canary-intact\n' > "$xfs_neg_canary"
xfs_neg_src="$MOCK_HOME/.cache/xfs_neg_q"
mkdir -p "$xfs_neg_src/sub"
printf 'regular-source\n' > "$xfs_neg_src/sub/reg.txt"
touch -d '10 days ago' "$xfs_neg_src/sub/reg.txt"
cat > "$TEST_ENV_DIR/xfs_neg_q.conf" <<'EOF'
safe|Xfs Neg Q|$HOME/.cache/xfs_neg_q|Regular source with symlink at dest|7||
EOF
cat > "$TEST_ENV_DIR/bin/python3" <<EOF
#!/usr/bin/env bash
src="\${@: -2:1}" dest="\${!#}"
if [[ "\$*" == *"# payload-move-noreplace"* && "\$src" == */sub/reg.txt ]]; then
  ln -s "$xfs_neg_canary" "\$dest"
  exit 3
fi
real_py=\$(PATH="\${PATH#"\$TEST_ENV_DIR/bin:"}" command -v python3)
exec "\$real_py" "\$@"
EOF
cat > "$TEST_ENV_DIR/bin/mv" <<'XFS_NEG_MV'
#!/usr/bin/env bash
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == */sub/reg.txt ]]; then
  echo "mv: cannot move '${@: -2:1}' to '${!#}': Invalid cross-device link" >&2
  exit 1
fi
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
exec "$real_mv" "$@"
XFS_NEG_MV
chmod +x "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
xfs_neg_ok=true
run_test_case "Unprivileged Aged Quarantine Keeps Unexpected Dest Symlink For Regular Source" 1 "xfs_neg_q.log" \
  --config "$TEST_ENV_DIR/xfs_neg_q.conf" --clean --trash --force --no-sudo || xfs_neg_ok=false
rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
xfs_neg_sess=$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -mindepth 1 -maxdepth 1 -type d -print -quit 2>/dev/null || true)
if [[ "$xfs_neg_ok" != true || -z "$xfs_neg_sess" ]] \
   || [[ ! -L "$xfs_neg_sess/0_Xfs_Neg_Q/sub/reg.txt" ]] \
   || ! grep -qx 'regular-source' "$xfs_neg_src/sub/reg.txt" \
   || ! grep -qx 'neg-canary-intact' "$xfs_neg_canary"; then
  echo -e "${RED}FAIL: unprivileged aged quarantine unlinked an unexpected dest symlink when source was a regular file.${NC}"
  cat "$TEST_ENV_DIR/xfs_neg_q.log" 2>/dev/null || true
  exit 1
fi
# (2) Unprivileged cross-fs aged restore of a symlink: removes copied link & rolls back backup.
setup_mock_env
xfs_uid=$(id -u)
xfs_gid=$(id -g)
xfs_ur_canary="$OUTSIDE_DIR/xfs_ur_canary.txt"
printf 'ur-canary\n' > "$xfs_ur_canary"
xfs_ur_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-02-01_00-00-01"
xfs_ur_orig="$MOCK_HOME/.cache/xfs_ur_orig"
mkdir -p "$xfs_ur_sess/0_UrLink/sub" "$xfs_ur_orig/sub"
ln -s "$xfs_ur_canary" "$xfs_ur_sess/0_UrLink/sub/old_link"
printf 'orig-before-ur\n' > "$xfs_ur_orig/sub/old_link"
printf 'aged|0_UrLink|%s|false|%s|%s\n' "$xfs_ur_orig" "$xfs_uid" "$xfs_gid" > "$xfs_ur_sess/quarantine.meta"
cat > "$TEST_ENV_DIR/bin/python3" <<'XFS_UR_PY'
#!/usr/bin/env bash
src="${@: -2:1}" dest="${!#}"
if [[ "$*" == *"# payload-move-noreplace"* && "$src" == */0_UrLink/sub/old_link ]]; then
  /usr/bin/cp -P -- "$src" "$dest"
  exit 3
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
XFS_UR_PY
cat > "$TEST_ENV_DIR/bin/mv" <<'XFS_UR_MV'
#!/usr/bin/env bash
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == */0_UrLink/sub/old_link ]]; then
  echo "mv: cannot move '${@: -2:1}' to '${!#}': Invalid cross-device link" >&2
  exit 1
fi
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
exec "$real_mv" "$@"
XFS_UR_MV
chmod +x "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
xfs_ur_ok=true
run_test_case "Unprivileged Aged Restore Removes Copied Partial Symlink And Rolls Back" 1 "xfs_ur.log" \
  --restore 2026-02-01_00-00-01 --backup-conflicts || xfs_ur_ok=false
rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
if [[ "$xfs_ur_ok" != true ]] \
   || grep -qF 'Warning: skipping cleanup of partial restore copy' "$TEST_ENV_DIR/xfs_ur.log" \
   || [[ -L "$xfs_ur_orig/sub/old_link" ]] \
   || ! grep -qx 'orig-before-ur' "$xfs_ur_orig/sub/old_link" \
   || [[ ! -L "$xfs_ur_sess/0_UrLink/sub/old_link" ]] \
   || ! grep -qx 'ur-canary' "$xfs_ur_canary"; then
  echo -e "${RED}FAIL: unprivileged aged restore failed to clean up copied partial symlink or roll back backup.${NC}"
  cat "$TEST_ENV_DIR/xfs_ur.log" 2>/dev/null || true
  exit 1
fi
# (2b) Negative guard: unprivileged aged restore of regular file refuses symlink at dest.
xfs_ur_neg_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-02-01_00-00-02"
xfs_ur_neg_orig="$MOCK_HOME/.cache/xfs_ur_neg_orig"
mkdir -p "$xfs_ur_neg_sess/0_UrReg/sub" "$xfs_ur_neg_orig/sub"
printf 'staged-reg\n' > "$xfs_ur_neg_sess/0_UrReg/sub/reg.txt"
printf 'aged|0_UrReg|%s|false|%s|%s\n' "$xfs_ur_neg_orig" "$xfs_uid" "$xfs_gid" > "$xfs_ur_neg_sess/quarantine.meta"
cat > "$TEST_ENV_DIR/bin/python3" <<EOF
#!/usr/bin/env bash
src="\${@: -2:1}" dest="\${!#}"
if [[ "\$*" == *"# payload-move-noreplace"* && "\$src" == */0_UrReg/sub/reg.txt ]]; then
  ln -s "$xfs_ur_canary" "\$dest"
  exit 3
fi
real_py=\$(PATH="\${PATH#"\$TEST_ENV_DIR/bin:"}" command -v python3)
exec "\$real_py" "\$@"
EOF
cat > "$TEST_ENV_DIR/bin/mv" <<'XFS_UR_NEG_MV'
#!/usr/bin/env bash
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == */0_UrReg/sub/reg.txt ]]; then
  echo "mv: cannot move '${@: -2:1}' to '${!#}': Invalid cross-device link" >&2
  exit 1
fi
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
exec "$real_mv" "$@"
XFS_UR_NEG_MV
chmod +x "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
xfs_ur_neg_ok=true
run_test_case "Unprivileged Aged Restore Refuses Unexpected Dest Symlink For Regular Source" 1 "xfs_ur_neg.log" \
  --restore 2026-02-01_00-00-02 || xfs_ur_neg_ok=false
rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
if [[ "$xfs_ur_neg_ok" != true ]] \
   || ! grep -qF 'Warning: skipping cleanup of partial restore copy' "$TEST_ENV_DIR/xfs_ur_neg.log" \
   || [[ ! -L "$xfs_ur_neg_orig/sub/reg.txt" ]] \
   || ! grep -qx 'ur-canary' "$xfs_ur_canary"; then
  echo -e "${RED}FAIL: unprivileged aged restore unlinked an unexpected dest symlink when source was regular.${NC}"
  cat "$TEST_ENV_DIR/xfs_ur_neg.log" 2>/dev/null || true
  exit 1
fi
# (3) Privileged cross-fs aged restore of a symlink: removes copied link & rolls back backup.
xfs_pr_canary="$OUTSIDE_DIR/xfs_pr_canary.txt"
printf 'pr-canary\n' > "$xfs_pr_canary"
xfs_pr_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-02-01_00-00-03"
xfs_pr_orig="$OUTSIDE_DIR/xfs_pr_orig"
mkdir -p "$xfs_pr_sess/0_PrLink/sub" "$xfs_pr_orig/sub"
ln -s "$xfs_pr_canary" "$xfs_pr_sess/0_PrLink/sub/old_link"
printf 'orig-before-pr\n' > "$xfs_pr_orig/sub/old_link"
printf 'aged|0_PrLink|%s|true|%s|%s\n' "$xfs_pr_orig" "$xfs_uid" "$xfs_gid" > "$xfs_pr_sess/quarantine.meta"
cat > "$TEST_ENV_DIR/bin/python3" <<'XFS_PR_PY'
#!/usr/bin/env bash
src="${@: -2:1}" dest="${!#}"
if [[ "$*" == *"# payload-move-noreplace"* && "$src" == */0_PrLink/sub/old_link ]]; then
  /usr/bin/cp -P -- "$src" "$dest"
  exit 3
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
XFS_PR_PY
chmod +x "$TEST_ENV_DIR/bin/python3"
xfs_pr_ok=true
run_test_case "Privileged Aged Restore Removes Copied Partial Symlink And Rolls Back" 1 "xfs_pr.log" \
  --restore 2026-02-01_00-00-03 --backup-conflicts || xfs_pr_ok=false
rm -f "$TEST_ENV_DIR/bin/python3"
if [[ "$xfs_pr_ok" != true ]] \
   || grep -qF 'Warning: skipping cleanup of partial restore copy' "$TEST_ENV_DIR/xfs_pr.log" \
   || [[ -L "$xfs_pr_orig/sub/old_link" ]] \
   || ! grep -qx 'orig-before-pr' "$xfs_pr_orig/sub/old_link" \
   || [[ ! -L "$xfs_pr_sess/0_PrLink/sub/old_link" ]] \
   || ! grep -qx 'pr-canary' "$xfs_pr_canary"; then
  echo -e "${RED}FAIL: privileged aged restore failed to clean up copied partial symlink or roll back backup.${NC}"
  cat "$TEST_ENV_DIR/xfs_pr.log" 2>/dev/null || true
  exit 1
fi
# (3b) Negative guard: privileged aged restore of a symlink still refuses a swapped ancestor.
xfs_pr_anc_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-02-01_00-00-04"
xfs_pr_anc_canary="$OUTSIDE_DIR/xfs_pr_anc_canary"
xfs_pr_anc_parent="$MOCK_HOME/xfs_pr_anc_parent"
xfs_pr_anc_orig="$xfs_pr_anc_parent/root"
mkdir -p "$xfs_pr_anc_sess/0_PrAnc/sub" "$xfs_pr_anc_canary/root/sub" "$xfs_pr_anc_orig/sub"
ln -s "$xfs_pr_canary" "$xfs_pr_anc_sess/0_PrAnc/sub/old_link"
ln -s "$xfs_pr_canary" "$xfs_pr_anc_canary/root/sub/old_link"
printf 'aged|0_PrAnc|%s|true|%s|%s\n' "$xfs_pr_anc_orig" "$xfs_uid" "$xfs_gid" > "$xfs_pr_anc_sess/quarantine.meta"
cat > "$TEST_ENV_DIR/bin/python3" <<'XFS_PR_ANC_PY'
#!/usr/bin/env bash
src="${@: -2:1}" dest="${!#}"
if [[ "$*" == *"# payload-move-noreplace"* && "$src" == */0_PrAnc/sub/old_link ]]; then
  /usr/bin/cp -P -- "$src" "$dest"
  /usr/bin/mv -T -- "$XFS_ANC_PARENT" "${XFS_ANC_PARENT}.aside"
  ln -s -- "$XFS_ANC_CANARY" "$XFS_ANC_PARENT"
  exit 3
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
XFS_PR_ANC_PY
chmod +x "$TEST_ENV_DIR/bin/python3"
xfs_pr_anc_sudo="$TEST_ENV_DIR/xfs_pr_anc.sudo"
: > "$xfs_pr_anc_sudo"
xfs_pr_anc_ok=true
MOCK_SUDO_LOG="$xfs_pr_anc_sudo" XFS_ANC_PARENT="$xfs_pr_anc_parent" XFS_ANC_CANARY="$xfs_pr_anc_canary" \
  run_test_case "Privileged Aged Restore Symlink Cleanup Still Refuses Swapped Ancestor" 1 "xfs_pr_anc.log" \
    --restore 2026-02-01_00-00-04 || xfs_pr_anc_ok=false
rm -f "$TEST_ENV_DIR/bin/python3"
if [[ "$xfs_pr_anc_ok" != true ]] \
   || ! grep -qF 'Warning: skipping cleanup of partial restore copy' "$TEST_ENV_DIR/xfs_pr_anc.log" \
   || grep -q '^rm -f ' "$xfs_pr_anc_sudo" \
   || [[ ! -L "$xfs_pr_anc_canary/root/sub/old_link" ]]; then
  echo -e "${RED}FAIL: privileged aged restore symlink cleanup acted through a swapped symlinked ancestor.${NC}"
  cat "$TEST_ENV_DIR/xfs_pr_anc.log" "$xfs_pr_anc_sudo" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: quarantine preserves partial links and completed restores retain their rollback guards.${NC}"

if [[ "$EUID" -ne 0 ]]; then
  echo -e "\n${BOLD}Test Case: Privileged Aged Quarantine Move Exit Codes (10, 11, 13, 14)${NC}"

  # Exit 10a: staging subdirectory replaced by a symlink before mv.
  setup_mock_env
  q10_canary="$OUTSIDE_DIR/q10_canary"
  q10_src="$MOCK_HOME/.cache/priv_q10"
  mkdir -p "$q10_canary" "$q10_src/sub"
  printf 'q10-old\n' > "$q10_src/sub/old.txt"
  touch -d '10 days ago' "$q10_src/sub/old.txt"
  chmod 000 "$q10_src"
  cat > "$TEST_ENV_DIR/priv_q10.conf" <<'EOF'
safe|Priv Q10|$HOME/.cache/priv_q10|Privileged aged staging symlink race|7||
EOF
  q10_marker="$TEST_ENV_DIR/q10_planted"
  q10_log="$TEST_ENV_DIR/q10.sudo"
  : > "$q10_log"
  cat > "$TEST_ENV_DIR/hook_q10.sh" <<EOF
#!/usr/bin/env bash
if [[ ! -f "$q10_marker" && "\${1:-}" == bash && "\${2:-}" == -c && "\${6:-}" == *"/sub/old.txt" ]]; then
  : > "$q10_marker"
  ln -s "$q10_canary" "\${7}/sub"
fi
EOF
  chmod +x "$TEST_ENV_DIR/hook_q10.sh"
  q10_ok=true
  MOCK_SUDO_UNLOCK_PATH="$q10_src" MOCK_SUDO_LOG="$q10_log" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_q10.sh" \
    run_test_case "Privileged Aged Quarantine Exit 10 (Staging Symlink)" 1 "priv_q10.log" \
      --config "$TEST_ENV_DIR/priv_q10.conf" --clean --trash --force || q10_ok=false
  chmod 755 "$q10_src" 2>/dev/null || true
  if [[ "$q10_ok" != true || ! -f "$q10_marker" ]] \
     || ! grep -qF "has a symlink or non-directory component" "$TEST_ENV_DIR/priv_q10.log" \
     || ! grep -qx 'q10-old' "$q10_src/sub/old.txt" \
     || [[ -e "$q10_canary/old.txt" ]] \
     || [[ -n "$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -name old.txt 2>/dev/null)" ]] \
     || grep -qE '^chown ' "$q10_log"; then
    echo -e "${RED}FAIL: quarantine_privileged_aged_move exit 10 (staging symlink) did not refuse cleanly.${NC}"
    cat "$TEST_ENV_DIR/priv_q10.log" "$q10_log" 2>/dev/null || true
    exit 1
  fi

  # Exit 10b: staging subdirectory blocked by a regular file before mv.
  setup_mock_env
  q10b_src="$MOCK_HOME/.cache/priv_q10b"
  mkdir -p "$q10b_src/sub"
  printf 'q10b-old\n' > "$q10b_src/sub/old.txt"
  touch -d '10 days ago' "$q10b_src/sub/old.txt"
  chmod 000 "$q10b_src"
  cat > "$TEST_ENV_DIR/priv_q10b.conf" <<'EOF'
safe|Priv Q10b|$HOME/.cache/priv_q10b|Privileged aged staging non-dir race|7||
EOF
  q10b_marker="$TEST_ENV_DIR/q10b_planted"
  q10b_log="$TEST_ENV_DIR/q10b.sudo"
  : > "$q10b_log"
  cat > "$TEST_ENV_DIR/hook_q10b.sh" <<EOF
#!/usr/bin/env bash
if [[ ! -f "$q10b_marker" && "\${1:-}" == bash && "\${2:-}" == -c && "\${6:-}" == *"/sub/old.txt" ]]; then
  : > "$q10b_marker"
  printf 'blocker\n' > "\${7}/sub"
fi
EOF
  chmod +x "$TEST_ENV_DIR/hook_q10b.sh"
  q10b_ok=true
  MOCK_SUDO_UNLOCK_PATH="$q10b_src" MOCK_SUDO_LOG="$q10b_log" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_q10b.sh" \
    run_test_case "Privileged Aged Quarantine Exit 10 (Staging Non-Dir)" 1 "priv_q10b.log" \
      --config "$TEST_ENV_DIR/priv_q10b.conf" --clean --trash --force || q10b_ok=false
  chmod 755 "$q10b_src" 2>/dev/null || true
  if [[ "$q10b_ok" != true || ! -f "$q10b_marker" ]] \
     || ! grep -qF "has a symlink or non-directory component" "$TEST_ENV_DIR/priv_q10b.log" \
     || ! grep -qx 'q10b-old' "$q10b_src/sub/old.txt" \
     || [[ -n "$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -name old.txt 2>/dev/null)" ]] \
     || grep -qE '^chown ' "$q10b_log"; then
    echo -e "${RED}FAIL: quarantine_privileged_aged_move exit 10 (staging non-dir) did not refuse cleanly.${NC}"
    cat "$TEST_ENV_DIR/priv_q10b.log" "$q10b_log" 2>/dev/null || true
    exit 1
  fi

  # Exit 11: target root swapped for a symlink after outer check and find.
  setup_mock_env
  q11_canary="$OUTSIDE_DIR/q11_canary"
  q11_src="$MOCK_HOME/.cache/priv_q11"
  mkdir -p "$q11_canary/sub" "$q11_src/sub"
  printf 'q11-secret\n' > "$q11_canary/sub/old.txt"
  printf 'q11-old\n' > "$q11_src/sub/old.txt"
  touch -d '10 days ago' "$q11_src/sub/old.txt"
  chmod 000 "$q11_src"
  cat > "$TEST_ENV_DIR/priv_q11.conf" <<'EOF'
safe|Priv Q11|$HOME/.cache/priv_q11|Privileged aged target root swap race|7||
EOF
  q11_marker="$TEST_ENV_DIR/q11_swapped"
  q11_log="$TEST_ENV_DIR/q11.sudo"
  : > "$q11_log"
  cat > "$TEST_ENV_DIR/hook_q11.sh" <<EOF
#!/usr/bin/env bash
if [[ ! -f "$q11_marker" && "\${1:-}" == bash && "\${2:-}" == -c && "\${6:-}" == *"/sub/old.txt" ]]; then
  : > "$q11_marker"
  chmod 700 "\$5"
  /usr/bin/mv -T -- "\$5" "\${5}.bak"
  ln -s "$q11_canary" "\$5"
fi
EOF
  chmod +x "$TEST_ENV_DIR/hook_q11.sh"
  q11_ok=true
  MOCK_SUDO_UNLOCK_PATH="$q11_src" MOCK_SUDO_LOG="$q11_log" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_q11.sh" \
    run_test_case "Privileged Aged Quarantine Exit 11 (Target Root Swapped)" 1 "priv_q11.log" \
      --config "$TEST_ENV_DIR/priv_q11.conf" --clean --trash --force || q11_ok=false
  chmod 755 "${q11_src}.bak" "$q11_src" 2>/dev/null || true
  q11_sess=$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -mindepth 1 -maxdepth 1 -type d -print -quit 2>/dev/null || true)
  if [[ "$q11_ok" != true || ! -f "$q11_marker" || -z "$q11_sess" ]] \
     || grep -q '^pending-aged|' "$q11_sess/quarantine.meta" \
     || [[ -e "$q11_sess/0_Priv_Q11" || -L "$q11_sess/0_Priv_Q11" ]] \
     || [[ -e "$q11_sess/.aged-manifest.0_Priv_Q11" || -L "$q11_sess/.aged-manifest.0_Priv_Q11" ]] \
     || [[ -n $(find "$q11_sess" -mindepth 1 ! -name quarantine.meta -print -quit) ]] \
     || ! grep -qF "changed since analysis; leaving remaining files" "$TEST_ENV_DIR/priv_q11.log" \
     || ! grep -qx 'q11-secret' "$q11_canary/sub/old.txt" \
     || ! grep -qx 'q11-old' "${q11_src}.bak/sub/old.txt" \
     || grep -qE '^chown ' "$q11_log"; then
    echo -e "${RED}FAIL: quarantine_privileged_aged_move exit 11 (root swap) did not refuse cleanly or left staging/metadata artifacts.${NC}"
    cat "$TEST_ENV_DIR/priv_q11.log" "$q11_log" 2>/dev/null || true
    exit 1
  fi

  # Exit 13: destination leaf already exists (collision) before mv.
  setup_mock_env
  q13_src="$MOCK_HOME/.cache/priv_q13"
  mkdir -p "$q13_src/sub"
  printf 'q13-old\n' > "$q13_src/sub/old.txt"
  touch -d '10 days ago' "$q13_src/sub/old.txt"
  chmod 000 "$q13_src"
  cat > "$TEST_ENV_DIR/priv_q13.conf" <<'EOF'
safe|Priv Q13|$HOME/.cache/priv_q13|Privileged aged dest collision race|7||
EOF
  q13_marker="$TEST_ENV_DIR/q13_collided"
  q13_log="$TEST_ENV_DIR/q13.sudo"
  : > "$q13_log"
  cat > "$TEST_ENV_DIR/hook_q13.sh" <<EOF
#!/usr/bin/env bash
if [[ ! -f "$q13_marker" && "\${1:-}" == bash && "\${2:-}" == -c && "\${6:-}" == *"/sub/old.txt" ]]; then
  : > "$q13_marker"
  mkdir -p "\${7}/sub"
  printf 'preexisting-dest\n' > "\$8"
fi
EOF
  chmod +x "$TEST_ENV_DIR/hook_q13.sh"
  q13_ok=true
  MOCK_SUDO_UNLOCK_PATH="$q13_src" MOCK_SUDO_LOG="$q13_log" MOCK_SUDO_BEFORE="$TEST_ENV_DIR/hook_q13.sh" \
    run_test_case "Privileged Aged Quarantine Exit 13 (Dest Collision)" 1 "priv_q13.log" \
      --config "$TEST_ENV_DIR/priv_q13.conf" --clean --trash --force || q13_ok=false
  chmod 755 "$q13_src" 2>/dev/null || true
  q13_sess=$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -mindepth 1 -maxdepth 1 -type d -print -quit 2>/dev/null || true)
  if [[ "$q13_ok" != true || ! -f "$q13_marker" || -z "$q13_sess" ]] \
     || ! grep -qF "already exists or has a symlinked/non-directory ancestor" "$TEST_ENV_DIR/priv_q13.log" \
     || ! grep -qx 'q13-old' "$q13_src/sub/old.txt" \
     || ! grep -qx 'preexisting-dest' "$q13_sess/0_Priv_Q13/sub/old.txt" \
     || ! grep -q '^pending-aged|' "$q13_sess/quarantine.meta" \
     || grep -qE '^chown ' "$q13_log"; then
    echo -e "${RED}FAIL: quarantine_privileged_aged_move exit 13 (dest collision) overwrote dest or failed to refuse.${NC}"
    cat "$TEST_ENV_DIR/priv_q13.log" "$q13_log" 2>/dev/null || true
    exit 1
  fi

  # Exit 14a: failed cross-fs mv of a regular file keeps both copies and their mapping.
  setup_mock_env
  q14_src="$MOCK_HOME/.cache/priv_q14"
  mkdir -p "$q14_src/sub"
  printf 'q14-intact\n' > "$q14_src/sub/old.txt"
  touch -d '10 days ago' "$q14_src/sub/old.txt"
  chmod 000 "$q14_src"
  cat > "$TEST_ENV_DIR/priv_q14.conf" <<'EOF'
safe|Priv Q14|$HOME/.cache/priv_q14|Privileged aged failed cross-fs mv regular file|7||
EOF
  cat > "$TEST_ENV_DIR/bin/python3" <<'Q14_PY'
#!/usr/bin/env bash
src="${@: -2:1}" dest="${!#}"
if [[ "$*" == *"# payload-move-noreplace"* && "$src" == */priv_q14/sub/old.txt ]]; then
  printf 'partial' > "$dest"
  exit 3
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
Q14_PY
  chmod +x "$TEST_ENV_DIR/bin/python3"
  q14_ok=true
  MOCK_SUDO_UNLOCK_PATH="$q14_src" \
    run_test_case "Privileged Aged Quarantine Exit 14 (Partial Regular File Preserved)" 1 "priv_q14.log" \
      --config "$TEST_ENV_DIR/priv_q14.conf" --clean --trash --force || q14_ok=false
  rm -f "$TEST_ENV_DIR/bin/python3"
  chmod 755 "$q14_src" 2>/dev/null || true
  q14_sess=$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -mindepth 1 -maxdepth 1 -type d -print -quit 2>/dev/null || true)
  if [[ "$q14_ok" != true || -z "$q14_sess" ]] \
     || ! grep -qx partial "$q14_sess/0_Priv_Q14/sub/old.txt" \
     || ! grep -q '^pending-aged|' "$q14_sess/quarantine.meta" \
     || grep -qF "Warning: could not remove partial quarantine copy" "$TEST_ENV_DIR/priv_q14.log" \
     || ! grep -qx 'q14-intact' "$q14_src/sub/old.txt"; then
    echo -e "${RED}FAIL: quarantine_privileged_aged_move exit 14 lost a partial regular-file copy or its mapping.${NC}"
    cat "$TEST_ENV_DIR/priv_q14.log" 2>/dev/null || true
    exit 1
  fi

  # Exit 14b: failed cross-fs mv of a symlink keeps the copied leaf link and its mapping.
  setup_mock_env
  q14l_canary="$OUTSIDE_DIR/q14l_canary.txt"
  printf 'q14l-canary\n' > "$q14l_canary"
  q14l_src="$MOCK_HOME/.cache/priv_q14l"
  mkdir -p "$q14l_src/sub"
  ln -s "$q14l_canary" "$q14l_src/sub/old_link"
  touch -h -d '10 days ago' "$q14l_src/sub/old_link"
  chmod 000 "$q14l_src"
  cat > "$TEST_ENV_DIR/priv_q14l.conf" <<'EOF'
safe|Priv Q14L|$HOME/.cache/priv_q14l|Privileged aged failed cross-fs mv symlink|7||
EOF
  cat > "$TEST_ENV_DIR/bin/python3" <<'Q14L_PY'
#!/usr/bin/env bash
src="${@: -2:1}" dest="${!#}"
if [[ "$*" == *"# payload-move-noreplace"* && "$src" == */priv_q14l/sub/old_link ]]; then
  /usr/bin/cp -P -- "$src" "$dest"
  exit 3
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
Q14L_PY
  chmod +x "$TEST_ENV_DIR/bin/python3"
  q14l_ok=true
  MOCK_SUDO_UNLOCK_PATH="$q14l_src" \
    run_test_case "Privileged Aged Quarantine Exit 14 (Partial Symlink Preserved)" 1 "priv_q14l.log" \
      --config "$TEST_ENV_DIR/priv_q14l.conf" --clean --trash --force || q14l_ok=false
  rm -f "$TEST_ENV_DIR/bin/python3"
  chmod 755 "$q14l_src" 2>/dev/null || true
  q14l_sess=$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -mindepth 1 -maxdepth 1 -type d -print -quit 2>/dev/null || true)
  q14l_ls_ok=true
  if [[ -n "$q14l_sess" ]]; then
    HOME="$MOCK_HOME" "$CLEANER_SH" --list-sessions --json > "$TEST_ENV_DIR/q14l_ls.json" 2>/dev/null || q14l_ls_ok=false
    python3 - "$TEST_ENV_DIR/q14l_ls.json" "$(basename "$q14l_sess")" <<'PY' || q14l_ls_ok=false
import json, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
by_ts = {s["timestamp"]: s for s in data["sessions"]}
s = by_ts[sys.argv[2]]
assert s["unrecorded_entry_count"] == 0, s
assert s["problem_record_count"] == 1, s
assert s["healthy"] is False, s
PY
  fi
  if [[ "$q14l_ok" != true || "$q14l_ls_ok" != true || -z "$q14l_sess" || ! -L "$q14l_sess/0_Priv_Q14L/sub/old_link" ]] \
     || grep -qF "Warning: could not remove partial quarantine copy" "$TEST_ENV_DIR/priv_q14l.log" \
     || [[ ! -L "$q14l_src/sub/old_link" ]] \
     || ! grep -qx 'q14l-canary' "$q14l_canary"; then
    echo -e "${RED}FAIL: quarantine_privileged_aged_move exit 14 lost a copied partial symlink or damaged the canary.${NC}"
    cat "$TEST_ENV_DIR/priv_q14l.log" "$TEST_ENV_DIR/q14l_ls.json" 2>/dev/null || true
    exit 1
  fi

  # Exit 14c (negative guard): regular-file source refuses to unlink a symlink at dest_file.
  setup_mock_env
  q14n_canary="$OUTSIDE_DIR/q14n_canary.txt"
  printf 'q14n-canary\n' > "$q14n_canary"
  q14n_src="$MOCK_HOME/.cache/priv_q14n"
  mkdir -p "$q14n_src/sub"
  printf 'q14n-reg\n' > "$q14n_src/sub/old.txt"
  touch -d '10 days ago' "$q14n_src/sub/old.txt"
  chmod 000 "$q14n_src"
  cat > "$TEST_ENV_DIR/priv_q14n.conf" <<'EOF'
safe|Priv Q14N|$HOME/.cache/priv_q14n|Privileged aged regular source with dest symlink|7||
EOF
  cat > "$TEST_ENV_DIR/bin/python3" <<EOF
#!/usr/bin/env bash
src="\${@: -2:1}" dest="\${!#}"
if [[ "\$*" == *"# payload-move-noreplace"* && "\$src" == */priv_q14n/sub/old.txt ]]; then
  ln -s "$q14n_canary" "\$dest"
  exit 3
fi
real_py=\$(PATH="\${PATH#"\$TEST_ENV_DIR/bin:"}" command -v python3)
exec "\$real_py" "\$@"
EOF
  chmod +x "$TEST_ENV_DIR/bin/python3"
  q14n_ok=true
  MOCK_SUDO_UNLOCK_PATH="$q14n_src" \
    run_test_case "Privileged Aged Quarantine Exit 14 Keeps Unexpected Dest Symlink For Regular Source" 1 "priv_q14n.log" \
      --config "$TEST_ENV_DIR/priv_q14n.conf" --clean --trash --force || q14n_ok=false
  rm -f "$TEST_ENV_DIR/bin/python3"
  chmod 755 "$q14n_src" 2>/dev/null || true
  q14n_sess=$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -mindepth 1 -maxdepth 1 -type d -print -quit 2>/dev/null || true)
  if [[ "$q14n_ok" != true || -z "$q14n_sess" ]] \
     || [[ ! -L "$q14n_sess/0_Priv_Q14N/sub/old.txt" ]] \
     || ! grep -qx 'q14n-reg' "$q14n_src/sub/old.txt" \
     || ! grep -qx 'q14n-canary' "$q14n_canary"; then
    echo -e "${RED}FAIL: quarantine_privileged_aged_move unlinked an unexpected dest symlink when source was regular.${NC}"
    cat "$TEST_ENV_DIR/priv_q14n.log" 2>/dev/null || true
    exit 1
  fi

  # A failed cross-fs move must never even attempt a partial-copy rm.
  setup_mock_env
  q15_src="$MOCK_HOME/.cache/priv_q15"
  mkdir -p "$q15_src/sub"
  printf 'q15-intact\n' > "$q15_src/sub/old.txt"
  touch -d '10 days ago' "$q15_src/sub/old.txt"
  chmod 000 "$q15_src"
  cat > "$TEST_ENV_DIR/priv_q15.conf" <<'EOF'
safe|Priv Q15|$HOME/.cache/priv_q15|Privileged aged failed partial-copy rm|7||
EOF
  cat > "$TEST_ENV_DIR/bin/python3" <<'Q15_PY'
#!/usr/bin/env bash
src="${@: -2:1}" dest="${!#}"
if [[ "$*" == *"# payload-move-noreplace"* && "$src" == */priv_q15/sub/old.txt ]]; then
  printf 'partial' > "$dest"
  exit 3
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
Q15_PY
  cat > "$TEST_ENV_DIR/bin/rm" <<'Q15_RM'
#!/usr/bin/env bash
for arg in "$@"; do
  case "$arg" in
    */0_Priv_Q15/sub/old.txt) touch "$TEST_ENV_DIR/unexpected-rm"; exit 1 ;;
  esac
done
exec /usr/bin/rm "$@"
Q15_RM
  chmod +x "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/rm"
  q15_ok=true
  MOCK_SUDO_UNLOCK_PATH="$q15_src" \
    run_test_case "Privileged Aged Quarantine Never Removes A Partial Copy" 1 "priv_q15.log" \
      --config "$TEST_ENV_DIR/priv_q15.conf" --clean --trash --force || q15_ok=false
  rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/rm"
  chmod 755 "$q15_src" 2>/dev/null || true
  q15_sess=$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -mindepth 1 -maxdepth 1 -type d -print -quit 2>/dev/null || true)
  if [[ "$q15_ok" != true || -z "$q15_sess" ]] \
     || [[ -e "$TEST_ENV_DIR/unexpected-rm" ]] \
     || ! grep -qx partial "$q15_sess/0_Priv_Q15/sub/old.txt" \
     || ! grep -qF "manual inspection" "$TEST_ENV_DIR/priv_q15.log" \
     || ! grep -qx 'q15-intact' "$q15_src/sub/old.txt" \
     || ! grep -q '^pending-aged|' "$q15_sess/quarantine.meta"; then
    echo -e "${RED}FAIL: quarantine_privileged_aged_move attempted removal or lost the pending mapping.${NC}"
    cat "$TEST_ENV_DIR/priv_q15.log" 2>/dev/null || true
    exit 1
  fi
  echo -e "${GREEN}PASS: quarantine_privileged_aged_move exit codes 10, 11, 13, and 14 are enforced and tested.${NC}"
fi

