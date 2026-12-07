# shellcheck shell=bash
# SPDX-License-Identifier: GPL-3.0-or-later
# shellcheck source=tests/lib/harness.sh
[[ -n "${CLEANER_TEST_HARNESS_LOADED:-}" ]] || source "$(dirname "${BASH_SOURCE[0]}")/../lib/harness.sh"

for race in full aged aged-sudo backup rollback; do
  setup_mock_env
  race_session=2026-03-12_00-00-00
  race_dir="$MOCK_HOME/.cache/linux-cleaner/quarantine/$race_session"
  race_target="$MOCK_HOME/target"
  race_payload="$race_dir/payload"
  mkdir -p "$race_dir"
  race_type=full race_sudo=false
  race_src="$race_payload" race_dest="$race_target"
  race_args=()
  if [[ "$race" == aged* ]]; then
    race_type=aged
    mkdir -p "$race_payload"
    race_src="$race_payload/leaf" race_dest="$race_target/leaf"
  fi
  if [[ "$race" == aged-sudo ]]; then
    race_sudo=true
    # Root rollback must not prune the late directory as empty staging.
    printf 'existing\n' > "$race_target"
    race_args=(--backup-conflicts)
    ln -s missing "$race_src"
  else
    [[ "$race" != aged ]] || mkdir "$race_target"
    printf 'quarantined\n' > "$race_src"
  fi
  race_from="$race_src" race_to="$race_dest"
  race_backup="$race_dest.pre-restore-$race_session"
  if [[ "$race" == backup || "$race" == rollback ]]; then
    printf 'existing\n' > "$race_dest"
    race_args=(--backup-conflicts)
    if [[ "$race" == backup ]]; then
      race_from="$race_dest" race_to="$race_backup"
    else
      race_from="$race_backup"
    fi
  fi
  race_record="$race_type|payload|$race_target|$race_sudo|$(id -u)|$(id -g)"
  printf '%s\n' "$race_record" > "$race_dir/quarantine.meta"
  cat > "$TEST_ENV_DIR/bin/python3" <<'RACE_PY'
#!/usr/bin/env bash
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
  if [[ ${@: -2:1} == "$RACE_FROM" && ${!#} == "$RACE_TO" ]]; then
    if [[ "$RACE_PHASE" == aged-sudo ]]; then
      mkdir -- "$RACE_TO"
    else
      printf 'late arrival\n' > "$RACE_TO"
    fi
  elif [[ "$RACE_PHASE" == rollback && ${@: -2:1} == "$RACE_PAYLOAD" ]]; then
    exit 1
  fi
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
RACE_PY
  cat > "$TEST_ENV_DIR/bin/mv" <<'RACE_MV'
#!/usr/bin/env bash
if [[ "$*" == *"--no-copy"* ]]; then
  if [[ ${@: -2:1} == "$RACE_FROM" && ${!#} == "$RACE_TO" ]]; then
    printf 'late arrival\n' > "$RACE_TO"
  elif [[ "$RACE_PHASE" == rollback && ${@: -2:1} == "$RACE_PAYLOAD" ]]; then
    echo "mv: cannot move '${@: -2:1}' to '${!#}': Permission denied" >&2
    exit 1
  fi
fi
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
exec "$real_mv" "$@"
RACE_MV
  chmod +x "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
  RACE_FROM="$race_from" RACE_TO="$race_to" RACE_PHASE="$race" RACE_PAYLOAD="$race_payload" \
    run_test_case "Restore preserves a late destination ($race)" 1 restore-race.log \
      --restore "$race_session" "${race_args[@]}" --log "$MOCK_HOME/operations.log"
  rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
  race_ok=true
  if [[ "$race" == aged-sudo ]]; then
    [[ -d "$race_to" && "$(readlink -- "$race_src")" == missing ]] || race_ok=false
    grep -qx existing "$race_target.pre-restore-$race_session" || race_ok=false
  else
    grep -qx 'late arrival' "$race_to" || race_ok=false
    grep -qx quarantined "$race_src" || race_ok=false
  fi
  case "$race" in
    backup) grep -qx existing "$race_dest" || race_ok=false ;;
    rollback) grep -qx existing "$race_backup" || race_ok=false ;;
  esac
  if [[ "$race_ok" != true ]] || ! grep -Fxq "$race_record" "$race_dir/quarantine.meta" \
     || ! grep -Fq "path='$race_target' outcome=conflict" "$MOCK_HOME/operations.log"; then
    echo -e "${RED}FAIL: $race move lost data or failed to report the late destination as a conflict.${NC}"
    cat "$TEST_ENV_DIR/restore-race.log"
    exit 1
  fi
done

echo -e "\n${BOLD}Test Case: Restore Backup Conflicts Recovery${NC}"
if ! python3 - "$CLEANER_SH" <<'BACKUP_CONF_PY'
import json, os, pathlib, shutil, subprocess, tempfile, time, sys

cleaner = sys.argv[1]
tmp = pathlib.Path(tempfile.mkdtemp(prefix="cleaner-backup-conflicts-"))
try:
    base_env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}

    def make_env(name):
        h = tmp / name / "home"
        s = tmp / name / "state"
        h.mkdir(parents=True, exist_ok=True)
        env = dict(base_env)
        env.update(HOME=str(h), XDG_STATE_HOME=str(s), NO_COLOR="1")
        return h, env

    def run_cli(env, args):
        return subprocess.run(["bash", cleaner] + args, env=env, capture_output=True, text=True, timeout=20)

    # 1. --backup-conflicts requires --restore and fails pre-lock without mutating.
    h1, env1 = make_env("case1")
    t1 = h1 / ".cache/bc_req"
    t1.mkdir(parents=True)
    (t1 / "keep.txt").write_text("keep\n", encoding="utf-8")
    cfg1 = tmp / "case1.conf"
    cfg1.write_text(f"safe|Req|{t1}|req|0||\n", encoding="utf-8")
    for bad_args in (["--backup-conflicts"], ["--config", str(cfg1), "--clean", "--force", "--backup-conflicts"]):
        r = run_cli(env1, bad_args)
        assert r.returncode == 1 and "--restore" in r.stderr, (bad_args, r.returncode, r.stderr)
    assert (t1 / "keep.txt").read_text(encoding="utf-8") == "keep\n"
    assert not (h1 / ".cache/linux-cleaner/cleaner.lock").exists()

    # 2. Full target dry-run preview (with and without --backup-conflicts) + .pre-restore-<session>.1 collision safety.
    h2, env2 = make_env("case2")
    t2 = h2 / ".cache/bc_full"
    t2.mkdir(parents=True)
    (t2 / "old.txt").write_text("quarantined\n", encoding="utf-8")
    cfg2 = tmp / "case2.conf"
    cfg2.write_text(f"safe|FullTarget|{t2}|full|0||\n", encoding="utf-8")
    r_tr = run_cli(env2, ["--config", str(cfg2), "--clean", "--trash", "--force"])
    assert r_tr.returncode == 0, (r_tr.returncode, r_tr.stdout, r_tr.stderr)
    qbase2 = h2 / ".cache/linux-cleaner/quarantine"
    sess2 = sorted(p for p in qbase2.iterdir() if p.is_dir())[-1].name

    # Recreate conflicting directory AND pre-populate base backup file to force .1 suffix.
    t2.mkdir(parents=True)
    (t2 / "live.txt").write_text("live-data\n", encoding="utf-8")
    sentinel = h2 / f".cache/bc_full.pre-restore-{sess2}"
    sentinel.write_text("prior-backup\n", encoding="utf-8")

    # Baseline --dry-run --json without --backup-conflicts remains unchanged.
    dj_base = json.loads(run_cli(env2, ["--restore", sess2, "--dry-run", "--json"]).stdout)
    assert "backup_conflicts" not in dj_base and set(dj_base["counts"].keys()) == {
        "would_restore", "already_restored", "missing", "unknown_type", "conflict", "invalid_record"
    }, dj_base
    assert dj_base["counts"]["conflict"] == 1 and dj_base["records"][0]["status"] == "conflict", dj_base

    # Preview with --backup-conflicts reports would_backup_and_restore without mutating disk.
    dt_bc = run_cli(env2, ["--restore", sess2, "--backup-conflicts", "--dry-run"])
    assert dt_bc.returncode == 0 and f"would backup and restore  {t2}" in dt_bc.stdout, (dt_bc.returncode, dt_bc.stdout, dt_bc.stderr)
    dj_bc = json.loads(run_cli(env2, ["--restore", sess2, "--backup-conflicts", "--dry-run", "--json"]).stdout)
    assert dj_bc["backup_conflicts"] is True and dj_bc["counts"]["would_backup_and_restore"] == 1, dj_bc
    assert dj_bc["records"][0]["status"] == "would_backup_and_restore", dj_bc
    assert (t2 / "live.txt").read_text(encoding="utf-8") == "live-data\n"

    # Mutating restore backs up to .1, preserves sentinel, restores quarantined content, and retires session.
    r_bc = run_cli(env2, ["--restore", sess2, "--backup-conflicts"])
    assert r_bc.returncode == 0, (r_bc.returncode, r_bc.stdout, r_bc.stderr)
    assert (t2 / "old.txt").read_text(encoding="utf-8") == "quarantined\n"
    assert not (t2 / "live.txt").exists()
    assert sentinel.read_text(encoding="utf-8") == "prior-backup\n"
    bak1 = h2 / f".cache/bc_full.pre-restore-{sess2}.1"
    assert bak1.is_dir() and (bak1 / "live.txt").read_text(encoding="utf-8") == "live-data\n"
    assert not (qbase2 / sess2).exists()

    # 3. Post-backup rollback when the restore mv fails after moving the conflicting path aside.
    h3, env3 = make_env("case3")
    t3 = h3 / ".cache/bc_rollback"
    t3.mkdir(parents=True)
    (t3 / "old.txt").write_text("q-rb\n", encoding="utf-8")
    cfg3 = tmp / "case3.conf"
    cfg3.write_text(f"safe|RB|{t3}|rb|0||\n", encoding="utf-8")
    assert run_cli(env3, ["--config", str(cfg3), "--clean", "--trash", "--force"]).returncode == 0
    t3.mkdir(parents=True)
    (t3 / "live_keep.txt").write_text("must-survive\n", encoding="utf-8")

    wrapper_bin = tmp / "case3_bin"
    wrapper_bin.mkdir()
    real_py = sys.executable
    real_mv = shutil.which("mv")
    py_wrap = wrapper_bin / "python3"
    py_wrap.write_text(
        f"#!/usr/bin/env bash\n"
        f"if [[ \"$*\" == *'# payload-move-noreplace'* && \"${{@: -2:1}}\" == *'/quarantine/'* ]]; then exit 1; fi\n"
        f"exec {real_py!r} \"$@\"\n",
        encoding="utf-8",
    )
    py_wrap.chmod(0o755)
    mv_wrap = wrapper_bin / "mv"
    mv_wrap.write_text(
        f"#!/usr/bin/env bash\n"
        f"if [[ \"$*\" == *'--no-copy'* && \"${{@: -2:1}}\" == *'/quarantine/'* ]]; then\n"
        f"  echo \"mv: cannot move '${{@: -2:1}}' to '${{!#}}': Permission denied\" >&2\n"
        f"  exit 1\n"
        f"fi\n"
        f"exec {real_mv!r} \"$@\"\n",
        encoding="utf-8",
    )
    mv_wrap.chmod(0o755)
    env3_wrap = dict(env3)
    env3_wrap["PATH"] = f"{wrapper_bin}:{env3['PATH']}"
    r_rb = run_cli(env3_wrap, ["--restore", "latest", "--backup-conflicts"])
    assert r_rb.returncode == 1, (r_rb.returncode, r_rb.stdout, r_rb.stderr)
    assert "Rolled back pre-restore backup" in r_rb.stderr, r_rb.stderr
    assert (t3 / "live_keep.txt").read_text(encoding="utf-8") == "must-survive\n"
    assert not list((h3 / ".cache").glob("bc_rollback.pre-restore-*"))
    assert len(list((h3 / ".cache/linux-cleaner/quarantine").iterdir())) == 1

    # 4. Aged conflict backup (blocking regular file + leaf file collision) with --only composition.
    h4, env4 = make_env("case4")
    a4 = h4 / ".cache/bc_aged"
    s4 = h4 / ".cache/bc_sib"
    (a4 / "sub").mkdir(parents=True)
    s4.mkdir(parents=True)
    old_f1 = a4 / "sub/item.txt"
    old_f2 = a4 / "leaf.txt"
    old_f1.write_text("aged-sub\n", encoding="utf-8")
    old_f2.write_text("aged-leaf\n", encoding="utf-8")
    (s4 / "sib.txt").write_text("sib\n", encoding="utf-8")
    old_ts = time.time() - 10 * 86400
    os.utime(old_f1, (old_ts, old_ts))
    os.utime(old_f2, (old_ts, old_ts))
    cfg4 = tmp / "case4.conf"
    cfg4.write_text(f"safe|Aged|{a4}|aged|7||\nsafe|Sib|{s4}|sib|0||\n", encoding="utf-8")
    assert run_cli(env4, ["--config", str(cfg4), "--clean", "--trash", "--force"]).returncode == 0
    (a4 / "sub").rmdir()
    (a4 / "sub").write_text("blocking-file\n", encoding="utf-8")
    (a4 / "leaf.txt").write_text("live-leaf\n", encoding="utf-8")

    r_a4 = run_cli(env4, ["--restore", "latest", "--only", "bc_aged", "--backup-conflicts"])
    assert r_a4.returncode == 0, (r_a4.returncode, r_a4.stdout, r_a4.stderr)
    assert (a4 / "sub/item.txt").read_text(encoding="utf-8") == "aged-sub\n"
    assert (a4 / "leaf.txt").read_text(encoding="utf-8") == "aged-leaf\n"
    assert list(a4.glob("sub.pre-restore-*")) and list(a4.glob("leaf.txt.pre-restore-*"))
    assert not s4.exists()

    # 5. Symlink conflicts stay refused (never backed up or modified) across full, aged subdir, and aged leaf.
    h5, env5 = make_env("case5")
    fsym = h5 / ".cache/bc_fsym"
    asym = h5 / ".cache/bc_asym"
    ext = h5 / "external_keep"
    ext.mkdir(parents=True)
    (ext / "keep.txt").write_text("untouched\n", encoding="utf-8")
    fsym.mkdir(parents=True)
    (fsym / "f.txt").write_text("qf\n", encoding="utf-8")
    (asym / "dir").mkdir(parents=True)
    af = asym / "dir/a.txt"
    al = asym / "leaf.txt"
    af.write_text("qa\n", encoding="utf-8")
    al.write_text("ql\n", encoding="utf-8")
    os.utime(af, (old_ts, old_ts))
    os.utime(al, (old_ts, old_ts))
    cfg5 = tmp / "case5.conf"
    cfg5.write_text(f"safe|FSym|{fsym}|fs|0||\nsafe|ASym|{asym}|as|7||\n", encoding="utf-8")
    assert run_cli(env5, ["--config", str(cfg5), "--clean", "--trash", "--force"]).returncode == 0
    fsym.symlink_to(ext)
    (asym / "dir").rmdir()
    (asym / "dir").symlink_to(ext)
    al.symlink_to(ext / "keep.txt")

    dj5 = json.loads(run_cli(env5, ["--restore", "latest", "--backup-conflicts", "--dry-run", "--json"]).stdout)
    assert dj5["counts"]["conflict"] == 2 and dj5["counts"]["would_backup_and_restore"] == 0, dj5
    r5 = run_cli(env5, ["--restore", "latest", "--backup-conflicts"])
    assert r5.returncode == 1, (r5.returncode, r5.stdout, r5.stderr)
    assert fsym.is_symlink() and (asym / "dir").is_symlink() and al.is_symlink()
    assert (ext / "keep.txt").read_text(encoding="utf-8") == "untouched\n"
    assert not list((h5 / ".cache").glob("*.pre-restore-*"))
    assert not list(asym.glob("*.pre-restore-*"))

    # 6. Intermediate aged dir_backup rolls back atomically when nested file restore fails before populating dir.
    h6, env6 = make_env("case6")
    a6 = h6 / ".cache/bc_aged_rb"
    (a6 / "sub/deep").mkdir(parents=True)
    f6 = a6 / "sub/deep/item.txt"
    f6.write_text("aged-rb\n", encoding="utf-8")
    os.utime(f6, (old_ts, old_ts))
    cfg6 = tmp / "case6.conf"
    cfg6.write_text(f"safe|AgedRB|{a6}|ar|7||\n", encoding="utf-8")
    assert run_cli(env6, ["--config", str(cfg6), "--clean", "--trash", "--force"]).returncode == 0
    (a6 / "sub/deep").rmdir()
    (a6 / "sub").rmdir()
    (a6 / "sub").write_text("BLOCK_ORIGINAL\n", encoding="utf-8")
    q6_deep = next(p for p in (h6 / ".cache/linux-cleaner/quarantine").rglob("deep") if p.is_dir() and p.parent.name == "sub")
    os.chmod(q6_deep, 0o555)
    try:
        r6 = run_cli(env6, ["--restore", "latest", "--backup-conflicts"])
        assert r6.returncode == 1, (r6.returncode, r6.stdout, r6.stderr)
        assert (a6 / "sub").is_file()
        assert (a6 / "sub").read_text(encoding="utf-8") == "BLOCK_ORIGINAL\n"
        assert not list(a6.glob("sub.pre-restore-*"))
    finally:
        os.chmod(q6_deep, 0o755)

    # 7. Root aged_root_backup rolls back atomically on zero-file failure and stays intact on partial restore.
    h7, env7 = make_env("case7")
    a7 = h7 / ".cache/bc_aged_root_rb"
    (a7 / "sub").mkdir(parents=True)
    f7 = a7 / "sub/item.txt"
    f7.write_text("aged-root-rb\n", encoding="utf-8")
    os.utime(f7, (old_ts, old_ts))
    cfg7 = tmp / "case7.conf"
    cfg7.write_text(f"safe|AgedRootRB|{a7}|arrb|7||\n", encoding="utf-8")
    assert run_cli(env7, ["--config", str(cfg7), "--clean", "--trash", "--force"]).returncode == 0
    shutil.rmtree(a7)
    a7.write_text("ROOT_ORIG\n", encoding="utf-8")
    q7_sub = next(p for p in (h7 / ".cache/linux-cleaner/quarantine").rglob("sub") if p.is_dir())
    os.chmod(q7_sub, 0o555)
    try:
        r7 = run_cli(env7, ["--restore", "latest", "--backup-conflicts"])
        assert r7.returncode == 1, (r7.returncode, r7.stdout, r7.stderr)
        assert a7.is_file() and not a7.is_dir()
        assert a7.read_text(encoding="utf-8") == "ROOT_ORIG\n"
        assert not list((h7 / ".cache").glob("bc_aged_root_rb.pre-restore-*"))
    finally:
        os.chmod(q7_sub, 0o755)

    h8, env8 = make_env("case8")
    a8 = h8 / ".cache/bc_aged_partial"
    (a8 / "sub_fail").mkdir(parents=True)
    f8_ok = a8 / "a_ok.txt"
    f8_fail = a8 / "sub_fail/fail.txt"
    f8_ok.write_text("keep-me\n", encoding="utf-8")
    f8_fail.write_text("cannot-move\n", encoding="utf-8")
    os.utime(f8_ok, (old_ts, old_ts))
    os.utime(f8_fail, (old_ts, old_ts))
    cfg8 = tmp / "case8.conf"
    cfg8.write_text(f"safe|AgedRootPartial|{a8}|arp|7||\n", encoding="utf-8")
    assert run_cli(env8, ["--config", str(cfg8), "--clean", "--trash", "--force"]).returncode == 0
    shutil.rmtree(a8)
    a8.write_text("ROOT_ORIG_8\n", encoding="utf-8")
    q8_sub = next(p for p in (h8 / ".cache/linux-cleaner/quarantine").rglob("sub_fail") if p.is_dir())
    os.chmod(q8_sub, 0o555)
    try:
        r8 = run_cli(env8, ["--restore", "latest", "--backup-conflicts"])
        assert r8.returncode == 1, (r8.returncode, r8.stdout, r8.stderr)
        assert a8.is_dir() and (a8 / "a_ok.txt").read_text(encoding="utf-8") == "keep-me\n"
        assert not (a8 / "sub_fail").exists()
        baks8 = list((h8 / ".cache").glob("bc_aged_partial.pre-restore-*"))
        assert len(baks8) == 1 and baks8[0].read_text(encoding="utf-8") == "ROOT_ORIG_8\n"
    finally:
        os.chmod(q8_sub, 0o755)

    # 9. _backup_restore_conflict .1-.999 cap fails cleanly, keeps payload/record, and logs outcome=failed.
    h9, env9 = make_env("case9")
    sess9_name = "2026-03-11_00-00-00"
    sess9 = h9 / ".cache/linux-cleaner/quarantine" / sess9_name
    t9 = h9 / ".cache/bc_cap"
    t9.mkdir(parents=True)
    (t9 / "live.txt").write_text("live-cap\n", encoding="utf-8")
    (sess9 / "0_Cap").mkdir(parents=True)
    (sess9 / "0_Cap/old.txt").write_text("quarantined-cap\n", encoding="utf-8")
    meta9_line = f"full|0_Cap|{t9}|false|{os.getuid()}|{os.getgid()}\n"
    (sess9 / "quarantine.meta").write_text(meta9_line, encoding="utf-8")
    cap_base = h9 / ".cache" / f"bc_cap.pre-restore-{sess9_name}"
    cap_base.touch()
    for cap_i in range(1, 1000):
        (h9 / ".cache" / f"bc_cap.pre-restore-{sess9_name}.{cap_i}").touch()
    log9 = h9 / "restore_cap.log"
    r9 = run_cli(env9, ["--restore", sess9_name, "--backup-conflicts", "--log", str(log9)])
    assert r9.returncode == 1, (r9.returncode, r9.stdout, r9.stderr)
    assert f"Error: Too many existing pre-restore backups beside '{t9}'." in r9.stderr, r9.stderr
    assert (t9 / "live.txt").read_text(encoding="utf-8") == "live-cap\n"
    assert (sess9 / "0_Cap/old.txt").read_text(encoding="utf-8") == "quarantined-cap\n"
    assert (sess9 / "quarantine.meta").read_text(encoding="utf-8") == meta9_line
    assert not (h9 / ".cache" / f"bc_cap.pre-restore-{sess9_name}.1000").exists()
    log9_txt = log9.read_text(encoding="utf-8")
    assert f"mode=restore session='{sess9_name}' path='{t9}' outcome=failed" in log9_txt, log9_txt

    # 10. _backup_restore_conflict backup mv failure exits 1, keeps payload/record, and logs outcome=failed.
    h10, env10 = make_env("case10")
    sess10_name = "2026-03-12_00-00-00"
    sess10 = h10 / ".cache/linux-cleaner/quarantine" / sess10_name
    t10 = h10 / ".cache/bc_mvfail"
    t10.mkdir(parents=True)
    (t10 / "live.txt").write_text("live-mvfail\n", encoding="utf-8")
    (sess10 / "0_MvFail").mkdir(parents=True)
    (sess10 / "0_MvFail/old.txt").write_text("quarantined-mvfail\n", encoding="utf-8")
    meta10_line = f"full|0_MvFail|{t10}|false|{os.getuid()}|{os.getgid()}\n"
    (sess10 / "quarantine.meta").write_text(meta10_line, encoding="utf-8")
    mvfail_bin = tmp / "case10_bin"
    mvfail_bin.mkdir()
    mvfail_wrap = mvfail_bin / "python3"
    mvfail_wrap.write_text(
        f"#!/usr/bin/env bash\n"
        f"if [[ \"$*\" == *'# payload-move-noreplace'* && \"${{!#}}\" == *'.pre-restore-'* ]]; then exit 1; fi\n"
        f"exec {real_py!r} \"$@\"\n",
        encoding="utf-8",
    )
    mvfail_wrap.chmod(0o755)
    mvfail_mv_wrap = mvfail_bin / "mv"
    mvfail_mv_wrap.write_text(
        f"#!/usr/bin/env bash\n"
        f"if [[ \"$*\" == *'--no-copy'* && \"${{!#}}\" == *'.pre-restore-'* ]]; then\n"
        f"  echo \"mv: cannot move '${{@: -2:1}}' to '${{!#}}': Permission denied\" >&2\n"
        f"  exit 1\n"
        f"fi\n"
        f"exec {real_mv!r} \"$@\"\n",
        encoding="utf-8",
    )
    mvfail_mv_wrap.chmod(0o755)
    env10_wrap = dict(env10)
    env10_wrap["PATH"] = f"{mvfail_bin}:{env10['PATH']}"
    log10 = h10 / "restore_mvfail.log"
    r10 = run_cli(env10_wrap, ["--restore", sess10_name, "--backup-conflicts", "--log", str(log10)])
    assert r10.returncode == 1, (r10.returncode, r10.stdout, r10.stderr)
    assert f"Error: Failed to back up existing restore conflict '{t10}' to '{t10}.pre-restore-{sess10_name}'." in r10.stderr, r10.stderr
    assert (t10 / "live.txt").read_text(encoding="utf-8") == "live-mvfail\n"
    assert (sess10 / "0_MvFail/old.txt").read_text(encoding="utf-8") == "quarantined-mvfail\n"
    assert (sess10 / "quarantine.meta").read_text(encoding="utf-8") == meta10_line
    assert not list((h10 / ".cache").glob("bc_mvfail.pre-restore-*"))
    log10_txt = log10.read_text(encoding="utf-8")
    assert f"mode=restore session='{sess10_name}' path='{t10}' outcome=failed" in log10_txt, log10_txt

    # 11. Aged root _backup_restore_conflict .1-.999 cap fails cleanly, keeps payload/record, and logs outcome=failed.
    h11, env11 = make_env("case11")
    sess11_name = "2026-03-13_00-00-00"
    sess11 = h11 / ".cache/linux-cleaner/quarantine" / sess11_name
    t11 = h11 / ".cache/bc_aged_root_cap"
    t11.parent.mkdir(parents=True, exist_ok=True)
    t11.write_text("root-blocker-cap\n", encoding="utf-8")
    (sess11 / "0_AgedRootCap").mkdir(parents=True)
    (sess11 / "0_AgedRootCap/old.txt").write_text("quarantined-aged-root\n", encoding="utf-8")
    meta11_line = f"aged|0_AgedRootCap|{t11}|false|{os.getuid()}|{os.getgid()}\n"
    (sess11 / "quarantine.meta").write_text(meta11_line, encoding="utf-8")
    (h11 / ".cache" / f"bc_aged_root_cap.pre-restore-{sess11_name}").touch()
    for cap_i in range(1, 1000):
        (h11 / ".cache" / f"bc_aged_root_cap.pre-restore-{sess11_name}.{cap_i}").touch()
    log11 = h11 / "restore_aged_root_cap.log"
    r11 = run_cli(env11, ["--restore", sess11_name, "--backup-conflicts", "--log", str(log11)])
    assert r11.returncode == 1, (r11.returncode, r11.stdout, r11.stderr)
    assert f"Error: Too many existing pre-restore backups beside '{t11}'." in r11.stderr, r11.stderr
    assert t11.is_file() and t11.read_text(encoding="utf-8") == "root-blocker-cap\n"
    assert (sess11 / "0_AgedRootCap/old.txt").read_text(encoding="utf-8") == "quarantined-aged-root\n"
    assert (sess11 / "quarantine.meta").read_text(encoding="utf-8") == meta11_line
    assert not (h11 / ".cache" / f"bc_aged_root_cap.pre-restore-{sess11_name}.1000").exists()
    log11_txt = log11.read_text(encoding="utf-8")
    assert f"mode=restore session='{sess11_name}' path='{t11}' outcome=failed" in log11_txt, log11_txt

    # 12. Unprivileged aged intermediate directory operational failures (_backup_restore_conflict mv/cap and _restore_mkdir_components rc 1) log outcome=failed, not conflict.
    h12a, env12a = make_env("case12a")
    sess12a_name = "2026-03-14_00-00-00"
    sess12a = h12a / ".cache/linux-cleaner/quarantine" / sess12a_name
    t12a = h12a / ".cache/bc_aged_mid_mv"
    t12a.mkdir(parents=True)
    (t12a / "sub").write_text("dir-blocker-mv\n", encoding="utf-8")
    (sess12a / "0_AgedMidMv/sub").mkdir(parents=True)
    (sess12a / "0_AgedMidMv/sub/old.txt").write_text("quarantined-mid-mv\n", encoding="utf-8")
    meta12a_line = f"aged|0_AgedMidMv|{t12a}|false|{os.getuid()}|{os.getgid()}\n"
    (sess12a / "quarantine.meta").write_text(meta12a_line, encoding="utf-8")
    env12a_wrap = dict(env12a)
    env12a_wrap["PATH"] = f"{mvfail_bin}:{env12a['PATH']}"
    log12a = h12a / "restore_aged_mid_mv.log"
    r12a = run_cli(env12a_wrap, ["--restore", sess12a_name, "--backup-conflicts", "--log", str(log12a)])
    assert r12a.returncode == 1, (r12a.returncode, r12a.stdout, r12a.stderr)
    assert f"Error: Failed to back up existing restore conflict '{t12a}/sub' to '{t12a}/sub.pre-restore-{sess12a_name}'." in r12a.stderr, r12a.stderr
    assert (t12a / "sub").is_file() and (t12a / "sub").read_text(encoding="utf-8") == "dir-blocker-mv\n"
    assert (sess12a / "0_AgedMidMv/sub/old.txt").read_text(encoding="utf-8") == "quarantined-mid-mv\n"
    assert (sess12a / "quarantine.meta").read_text(encoding="utf-8") == meta12a_line
    assert not list(t12a.glob("sub.pre-restore-*"))
    log12a_txt = log12a.read_text(encoding="utf-8")
    assert f"mode=restore session='{sess12a_name}' path='{t12a}' outcome=failed" in log12a_txt, log12a_txt

    h12b, env12b = make_env("case12b")
    sess12b_name = "2026-03-14_00-00-01"
    sess12b = h12b / ".cache/linux-cleaner/quarantine" / sess12b_name
    t12b = h12b / ".cache/bc_aged_mid_cap"
    t12b.mkdir(parents=True)
    (t12b / "sub").write_text("dir-blocker-cap\n", encoding="utf-8")
    (sess12b / "0_AgedMidCap/sub").mkdir(parents=True)
    (sess12b / "0_AgedMidCap/sub/old.txt").write_text("quarantined-mid-cap\n", encoding="utf-8")
    meta12b_line = f"aged|0_AgedMidCap|{t12b}|false|{os.getuid()}|{os.getgid()}\n"
    (sess12b / "quarantine.meta").write_text(meta12b_line, encoding="utf-8")
    (t12b / f"sub.pre-restore-{sess12b_name}").touch()
    for cap_i in range(1, 1000):
        (t12b / f"sub.pre-restore-{sess12b_name}.{cap_i}").touch()
    log12b = h12b / "restore_aged_mid_cap.log"
    r12b = run_cli(env12b, ["--restore", sess12b_name, "--backup-conflicts", "--log", str(log12b)])
    assert r12b.returncode == 1, (r12b.returncode, r12b.stdout, r12b.stderr)
    assert f"Error: Too many existing pre-restore backups beside '{t12b}/sub'." in r12b.stderr, r12b.stderr
    assert (t12b / "sub").is_file() and (t12b / "sub").read_text(encoding="utf-8") == "dir-blocker-cap\n"
    assert (sess12b / "0_AgedMidCap/sub/old.txt").read_text(encoding="utf-8") == "quarantined-mid-cap\n"
    assert (sess12b / "quarantine.meta").read_text(encoding="utf-8") == meta12b_line
    assert not (t12b / f"sub.pre-restore-{sess12b_name}.1000").exists()
    log12b_txt = log12b.read_text(encoding="utf-8")
    assert f"mode=restore session='{sess12b_name}' path='{t12b}' outcome=failed" in log12b_txt, log12b_txt

    h12c, env12c = make_env("case12c")
    sess12c_name = "2026-03-14_00-00-02"
    sess12c = h12c / ".cache/linux-cleaner/quarantine" / sess12c_name
    t12c = h12c / ".cache/bc_aged_mid_mkdir"
    t12c.mkdir(parents=True)
    (t12c / "sub").write_text("dir-blocker-mkdir\n", encoding="utf-8")
    (sess12c / "0_AgedMidMkdir/sub").mkdir(parents=True)
    (sess12c / "0_AgedMidMkdir/sub/old.txt").write_text("quarantined-mid-mkdir\n", encoding="utf-8")
    meta12c_line = f"aged|0_AgedMidMkdir|{t12c}|false|{os.getuid()}|{os.getgid()}\n"
    (sess12c / "quarantine.meta").write_text(meta12c_line, encoding="utf-8")
    real_mkdir = shutil.which("mkdir")
    mkdirfail_bin = tmp / "case12c_bin"
    mkdirfail_bin.mkdir()
    mkdirfail_wrap = mkdirfail_bin / "mkdir"
    mkdirfail_wrap.write_text(
        f"#!/usr/bin/env bash\n"
        f"if [[ \"$*\" == *'{t12c}/sub'* ]]; then exit 1; fi\n"
        f"exec {real_mkdir!r} \"$@\"\n",
        encoding="utf-8",
    )
    mkdirfail_wrap.chmod(0o755)
    env12c_wrap = dict(env12c)
    env12c_wrap["PATH"] = f"{mkdirfail_bin}:{env12c['PATH']}"
    log12c = h12c / "restore_aged_mid_mkdir.log"
    r12c = run_cli(env12c_wrap, ["--restore", sess12c_name, "--backup-conflicts", "--log", str(log12c)])
    assert r12c.returncode == 1, (r12c.returncode, r12c.stdout, r12c.stderr)
    assert (t12c / "sub").is_file() and (t12c / "sub").read_text(encoding="utf-8") == "dir-blocker-mkdir\n"
    assert not list(t12c.glob("sub.pre-restore-*"))
    assert (sess12c / "0_AgedMidMkdir/sub/old.txt").read_text(encoding="utf-8") == "quarantined-mid-mkdir\n"
    assert (sess12c / "quarantine.meta").read_text(encoding="utf-8") == meta12c_line
    log12c_txt = log12c.read_text(encoding="utf-8")
    assert f"mode=restore session='{sess12c_name}' path='{t12c}' outcome=failed" in log12c_txt, log12c_txt

    # 13. Aged leaf _backup_restore_conflict backup mv failure exits 1, keeps payload/record, and logs outcome=failed.
    h13, env13 = make_env("case13")
    sess13_name = "2026-03-15_00-00-00"
    sess13 = h13 / ".cache/linux-cleaner/quarantine" / sess13_name
    t13 = h13 / ".cache/bc_aged_leaf_mv"
    t13.mkdir(parents=True)
    (t13 / "leaf.txt").write_text("live-leaf-mv\n", encoding="utf-8")
    (sess13 / "0_AgedLeafMv").mkdir(parents=True)
    (sess13 / "0_AgedLeafMv/leaf.txt").write_text("quarantined-leaf-mv\n", encoding="utf-8")
    meta13_line = f"aged|0_AgedLeafMv|{t13}|false|{os.getuid()}|{os.getgid()}\n"
    (sess13 / "quarantine.meta").write_text(meta13_line, encoding="utf-8")
    env13_wrap = dict(env13)
    env13_wrap["PATH"] = f"{mvfail_bin}:{env13['PATH']}"
    log13 = h13 / "restore_aged_leaf_mv.log"
    r13 = run_cli(env13_wrap, ["--restore", sess13_name, "--backup-conflicts", "--log", str(log13)])
    assert r13.returncode == 1, (r13.returncode, r13.stdout, r13.stderr)
    assert f"Error: Failed to back up existing restore conflict '{t13}/leaf.txt' to '{t13}/leaf.txt.pre-restore-{sess13_name}'." in r13.stderr, r13.stderr
    assert (t13 / "leaf.txt").read_text(encoding="utf-8") == "live-leaf-mv\n"
    assert (sess13 / "0_AgedLeafMv/leaf.txt").read_text(encoding="utf-8") == "quarantined-leaf-mv\n"
    assert (sess13 / "quarantine.meta").read_text(encoding="utf-8") == meta13_line
    assert not list(t13.glob("leaf.txt.pre-restore-*"))
    log13_txt = log13.read_text(encoding="utf-8")
    assert f"mode=restore session='{sess13_name}' path='{t13}' outcome=failed" in log13_txt, log13_txt
finally:
    shutil.rmtree(tmp, ignore_errors=True)
BACKUP_CONF_PY
then
  echo -e "${RED}FAIL: restore --backup-conflicts check failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --backup-conflicts backs up non-symlink conflicts safely, rolls back on restore failure, and still refuses symlinks.${NC}"

echo -e "\n${BOLD}Test Case: Restore Backup Conflicts Privileged${NC}"
_priv_sudo_moved() {
  awk -v s="$1" -v d="$2" 'index($0, "python3 -IBS -c exec(\"# payload-move-noreplace") == 1 && substr($0, length($0) - length(" -- " s " " d) + 1) == " -- " s " " d { found=1; exit } END { exit !found }' "$3"
}
# 1. Privileged full target backup created via sudo (including .1 collision suffix).
setup_mock_env
priv_uid=$(id -u)
priv_gid=$(id -g)
priv_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-10_00-00-00"
priv_full="$OUTSIDE_DIR/priv_bc_full"
mkdir -p "$priv_sess/0_Full" "$priv_full"
printf 'quarantined-full\n' > "$priv_sess/0_Full/old.txt"
printf 'live-full\n' > "$priv_full/live.txt"
printf 'prior-sentinel\n' > "${priv_full}.pre-restore-2026-03-10_00-00-00"
printf 'full|0_Full|%s|true|%s|%s\n' "$priv_full" "$priv_uid" "$priv_gid" > "$priv_sess/quarantine.meta"
priv_sudo_log="$TEST_ENV_DIR/priv_bc_full_ok.sudo"
: > "$priv_sudo_log"
export MOCK_SUDO_LOG="$priv_sudo_log"
priv_ok=true
run_test_case "Restore Backup Conflicts Privileged (full backup)" 0 "priv_bc_full_ok.log" \
  --restore 2026-03-10_00-00-00 --backup-conflicts || priv_ok=false
unset MOCK_SUDO_LOG
if [[ "$priv_ok" != true ]] \
   || ! grep -qx 'quarantined-full' "$priv_full/old.txt" \
   || [[ -e "$priv_full/live.txt" ]] \
   || ! grep -qx 'prior-sentinel' "${priv_full}.pre-restore-2026-03-10_00-00-00" \
   || [[ ! -d "${priv_full}.pre-restore-2026-03-10_00-00-00.1" ]] \
   || ! grep -qx 'live-full' "${priv_full}.pre-restore-2026-03-10_00-00-00.1/live.txt" \
   || [[ -d "$priv_sess" ]] \
   || ! grep -qxF -- '-n true' "$priv_sudo_log" \
   || ! grep -qxF -- "test -L $priv_full" "$priv_sudo_log" \
   || ! grep -qxF -- "test -e ${priv_full}.pre-restore-2026-03-10_00-00-00" "$priv_sudo_log" \
   || ! _priv_sudo_moved "$priv_full" "${priv_full}.pre-restore-2026-03-10_00-00-00.1" "$priv_sudo_log" \
   || ! _priv_sudo_moved "$priv_sess/0_Full" "$priv_full" "$priv_sudo_log"; then
  echo -e "${RED}FAIL: privileged full --backup-conflicts did not back up and restore through sudo.${NC}"
  cat "$TEST_ENV_DIR/priv_bc_full_ok.log" "$priv_sudo_log" 2>/dev/null || true
  exit 1
fi

# 2. Privileged full symlink destination refused through sudo without backing up.
setup_mock_env
priv_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-10_00-00-01"
priv_fsym="$OUTSIDE_DIR/priv_bc_fsym"
priv_ext="$OUTSIDE_DIR/priv_bc_ext"
mkdir -p "$priv_sess/0_FullSym" "$priv_ext"
printf 'quarantined-sym\n' > "$priv_sess/0_FullSym/old.txt"
printf 'untouched\n' > "$priv_ext/keep.txt"
ln -s "$priv_ext" "$priv_fsym"
printf 'full|0_FullSym|%s|true|%s|%s\n' "$priv_fsym" "$priv_uid" "$priv_gid" > "$priv_sess/quarantine.meta"
priv_sudo_log="$TEST_ENV_DIR/priv_bc_fsym.sudo"
: > "$priv_sudo_log"
export MOCK_SUDO_LOG="$priv_sudo_log"
priv_ok=true
run_test_case "Restore Backup Conflicts Privileged (full symlink refused)" 1 "priv_bc_fsym.log" \
  --restore 2026-03-10_00-00-01 --backup-conflicts || priv_ok=false
unset MOCK_SUDO_LOG
if [[ "$priv_ok" != true ]] \
   || ! grep -qF "is a symlink. Conflict detected, skipping." "$TEST_ENV_DIR/priv_bc_fsym.log" \
   || [[ ! -L "$priv_fsym" ]] \
   || ! grep -qx 'untouched' "$priv_ext/keep.txt" \
   || [[ -n "$(find "$OUTSIDE_DIR" -maxdepth 1 -name 'priv_bc_fsym.pre-restore-*')" ]] \
   || ! grep -qx 'quarantined-sym' "$priv_sess/0_FullSym/old.txt" \
   || ! grep -q '^full|0_FullSym|' "$priv_sess/quarantine.meta" \
   || ! grep -qxF -- '-n true' "$priv_sudo_log" \
   || ! grep -qxF -- "test -L $priv_fsym" "$priv_sudo_log" \
   || grep -qE '^(mv |python3 -IBS -c exec\("# payload-move-noreplace)' "$priv_sudo_log"; then
  echo -e "${RED}FAIL: privileged full --backup-conflicts did not refuse symlink destination through sudo.${NC}"
  cat "$TEST_ENV_DIR/priv_bc_fsym.log" "$priv_sudo_log" 2>/dev/null || true
  exit 1
fi

# 3. Privileged full rollback on failing mv restores the backup through sudo.
setup_mock_env
priv_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-10_00-00-02"
priv_frb="$OUTSIDE_DIR/priv_bc_full_rb"
mkdir -p "$priv_sess/0_FullRb" "$priv_frb"
printf 'quarantined-rb\n' > "$priv_sess/0_FullRb/old.txt"
printf 'must-survive\n' > "$priv_frb/live.txt"
printf 'full|0_FullRb|%s|true|%s|%s\n' "$priv_frb" "$priv_uid" "$priv_gid" > "$priv_sess/quarantine.meta"
priv_real_py=$(command -v python3)
cat > "$TEST_ENV_DIR/bin/python3" <<PRIV_PY_FULL_WRAP
#!/usr/bin/env bash
if [[ "\$*" == *"# payload-move-noreplace"* && "\${@: -2:1}" == *'/quarantine/'* ]]; then
  exit 1
fi
exec "$priv_real_py" "\$@"
PRIV_PY_FULL_WRAP
chmod +x "$TEST_ENV_DIR/bin/python3"
priv_sudo_log="$TEST_ENV_DIR/priv_bc_full_rb.sudo"
: > "$priv_sudo_log"
export MOCK_SUDO_LOG="$priv_sudo_log"
priv_ok=true
run_test_case "Restore Backup Conflicts Privileged (full rollback)" 1 "priv_bc_full_rb.log" \
  --restore 2026-03-10_00-00-02 --backup-conflicts || priv_ok=false
unset MOCK_SUDO_LOG
rm -f "$TEST_ENV_DIR/bin/python3"
if [[ "$priv_ok" != true ]] \
   || ! grep -qF "Rolled back pre-restore backup" "$TEST_ENV_DIR/priv_bc_full_rb.log" \
   || ! grep -qx 'must-survive' "$priv_frb/live.txt" \
   || [[ -e "${priv_frb}.pre-restore-2026-03-10_00-00-02" ]] \
   || ! grep -qx 'quarantined-rb' "$priv_sess/0_FullRb/old.txt" \
   || ! grep -q '^full|0_FullRb|' "$priv_sess/quarantine.meta" \
   || ! grep -qxF -- '-n true' "$priv_sudo_log" \
   || ! _priv_sudo_moved "$priv_frb" "${priv_frb}.pre-restore-2026-03-10_00-00-02" "$priv_sudo_log" \
   || ! _priv_sudo_moved "$priv_sess/0_FullRb" "$priv_frb" "$priv_sudo_log" \
   || ! _priv_sudo_moved "${priv_frb}.pre-restore-2026-03-10_00-00-02" "$priv_frb" "$priv_sudo_log"; then
  echo -e "${RED}FAIL: privileged full --backup-conflicts rollback on failing mv did not route through sudo.${NC}"
  cat "$TEST_ENV_DIR/priv_bc_full_rb.log" "$priv_sudo_log" 2>/dev/null || true
  exit 1
fi

# 4. Privileged aged backups created via sudo (root non-dir, intermediate non-dir, and leaf file).
setup_mock_env
priv_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-10_00-00-03"
priv_aroot="$OUTSIDE_DIR/priv_bc_aged_root"
priv_atree="$OUTSIDE_DIR/priv_bc_aged_tree"
mkdir -p "$priv_sess/0_AgedRoot" "$priv_sess/1_AgedTree/sub" "$priv_atree"
printf 'aged-root-q\n' > "$priv_sess/0_AgedRoot/item.txt"
printf 'aged-sub-q\n' > "$priv_sess/1_AgedTree/sub/item.txt"
printf 'aged-leaf-q\n' > "$priv_sess/1_AgedTree/leaf.txt"
printf 'root-blocker\n' > "$priv_aroot"
printf 'dir-blocker\n' > "$priv_atree/sub"
printf 'live-leaf\n' > "$priv_atree/leaf.txt"
printf 'aged|0_AgedRoot|%s|true|%s|%s\naged|1_AgedTree|%s|true|%s|%s\n' \
  "$priv_aroot" "$priv_uid" "$priv_gid" "$priv_atree" "$priv_uid" "$priv_gid" > "$priv_sess/quarantine.meta"
priv_sudo_log="$TEST_ENV_DIR/priv_bc_aged_ok.sudo"
: > "$priv_sudo_log"
export MOCK_SUDO_LOG="$priv_sudo_log"
priv_ok=true
run_test_case "Restore Backup Conflicts Privileged (aged backup)" 0 "priv_bc_aged_ok.log" \
  --restore 2026-03-10_00-00-03 --backup-conflicts || priv_ok=false
unset MOCK_SUDO_LOG
if [[ "$priv_ok" != true ]] \
   || [[ ! -d "$priv_aroot" ]] \
   || ! grep -qx 'aged-root-q' "$priv_aroot/item.txt" \
   || ! grep -qx 'root-blocker' "${priv_aroot}.pre-restore-2026-03-10_00-00-03" \
   || [[ ! -d "$priv_atree/sub" ]] \
   || ! grep -qx 'aged-sub-q' "$priv_atree/sub/item.txt" \
   || ! grep -qx 'dir-blocker' "$priv_atree/sub.pre-restore-2026-03-10_00-00-03" \
   || ! grep -qx 'aged-leaf-q' "$priv_atree/leaf.txt" \
   || ! grep -qx 'live-leaf' "$priv_atree/leaf.txt.pre-restore-2026-03-10_00-00-03" \
   || [[ -d "$priv_sess" ]] \
   || ! grep -qxF -- '-n true' "$priv_sudo_log" \
   || ! _priv_sudo_moved "$priv_aroot" "${priv_aroot}.pre-restore-2026-03-10_00-00-03" "$priv_sudo_log" \
   || ! _priv_sudo_moved "$priv_atree/sub" "$priv_atree/sub.pre-restore-2026-03-10_00-00-03" "$priv_sudo_log" \
   || ! _priv_sudo_moved "$priv_atree/leaf.txt" "$priv_atree/leaf.txt.pre-restore-2026-03-10_00-00-03" "$priv_sudo_log" \
   || ! _priv_sudo_moved "$priv_sess/0_AgedRoot/item.txt" "$priv_aroot/item.txt" "$priv_sudo_log" \
   || ! _priv_sudo_moved "$priv_sess/1_AgedTree/sub/item.txt" "$priv_atree/sub/item.txt" "$priv_sudo_log" \
   || ! _priv_sudo_moved "$priv_sess/1_AgedTree/leaf.txt" "$priv_atree/leaf.txt" "$priv_sudo_log"; then
  echo -e "${RED}FAIL: privileged aged --backup-conflicts did not back up and restore through sudo.${NC}"
  cat "$TEST_ENV_DIR/priv_bc_aged_ok.log" "$priv_sudo_log" 2>/dev/null || true
  exit 1
fi

# 5. Privileged aged symlink destinations refused via sudo (root, intermediate, and leaf).
setup_mock_env
priv_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-10_00-00-04"
priv_aext="$OUTSIDE_DIR/priv_bc_aged_ext"
priv_arsym="$OUTSIDE_DIR/priv_bc_aged_rsym"
priv_aisym="$OUTSIDE_DIR/priv_bc_aged_isym"
mkdir -p "$priv_sess/0_AgedRootSym" "$priv_sess/1_AgedInnerSym/dir" "$priv_aext" "$priv_aisym"
printf 'untouched\n' > "$priv_aext/keep.txt"
printf 'qa-root\n' > "$priv_sess/0_AgedRootSym/a.txt"
printf 'qa-dir\n' > "$priv_sess/1_AgedInnerSym/dir/a.txt"
printf 'qa-leaf\n' > "$priv_sess/1_AgedInnerSym/leaf.txt"
ln -s "$priv_aext" "$priv_arsym"
ln -s "$priv_aext" "$priv_aisym/dir"
ln -s "$priv_aext/keep.txt" "$priv_aisym/leaf.txt"
printf 'aged|0_AgedRootSym|%s|true|%s|%s\naged|1_AgedInnerSym|%s|true|%s|%s\n' \
  "$priv_arsym" "$priv_uid" "$priv_gid" "$priv_aisym" "$priv_uid" "$priv_gid" > "$priv_sess/quarantine.meta"
priv_sudo_log="$TEST_ENV_DIR/priv_bc_aged_sym.sudo"
: > "$priv_sudo_log"
export MOCK_SUDO_LOG="$priv_sudo_log"
priv_ok=true
run_test_case "Restore Backup Conflicts Privileged (aged symlink refused)" 1 "priv_bc_aged_sym.log" \
  --restore 2026-03-10_00-00-04 --backup-conflicts || priv_ok=false
unset MOCK_SUDO_LOG
if [[ "$priv_ok" != true ]] \
   || [[ ! -L "$priv_arsym" || ! -L "$priv_aisym/dir" || ! -L "$priv_aisym/leaf.txt" ]] \
   || ! grep -qx 'untouched' "$priv_aext/keep.txt" \
   || [[ -n "$(find "$OUTSIDE_DIR" -maxdepth 2 -name '*.pre-restore-*')" ]] \
   || ! grep -qx 'qa-root' "$priv_sess/0_AgedRootSym/a.txt" \
   || ! grep -qx 'qa-dir' "$priv_sess/1_AgedInnerSym/dir/a.txt" \
   || ! grep -qx 'qa-leaf' "$priv_sess/1_AgedInnerSym/leaf.txt" \
   || ! grep -qxF -- '-n true' "$priv_sudo_log" \
   || ! grep -qxF -- "test -L $priv_arsym" "$priv_sudo_log" \
   || ! grep -qF -- "$priv_aisym/dir/a.txt" "$priv_sudo_log" \
   || ! grep -qF -- "$priv_aisym/leaf.txt" "$priv_sudo_log" \
   || ! grep -qF -- "Restore destination path '$priv_aisym/dir' is a symlink. Conflict detected" "$TEST_ENV_DIR/priv_bc_aged_sym.log" \
   || ! grep -qF -- "Restore destination file '$priv_aisym/leaf.txt' is a symlink. Conflict detected" "$TEST_ENV_DIR/priv_bc_aged_sym.log" \
   || grep -qE '^(mv |python3 -IBS -c exec\("# payload-move-noreplace)' "$priv_sudo_log"; then
  echo -e "${RED}FAIL: privileged aged --backup-conflicts did not refuse symlink destinations through sudo.${NC}"
  cat "$TEST_ENV_DIR/priv_bc_aged_sym.log" "$priv_sudo_log" 2>/dev/null || true
  exit 1
fi

# 6. Privileged aged rollback on failing mv restores root, intermediate dir, and leaf backups via sudo.
setup_mock_env
priv_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-10_00-00-05"
priv_aroot_rb="$OUTSIDE_DIR/priv_bc_aged_root_rb"
priv_ainner_rb="$OUTSIDE_DIR/priv_bc_aged_inner_rb"
mkdir -p "$priv_sess/0_AgedRootRb/sub" "$priv_sess/1_AgedInnerRb/sub/deep" "$priv_ainner_rb"
printf 'aged-root-rb-q\n' > "$priv_sess/0_AgedRootRb/sub/item.txt"
printf 'aged-dir-rb-q\n' > "$priv_sess/1_AgedInnerRb/sub/deep/item.txt"
printf 'aged-leaf-rb-q\n' > "$priv_sess/1_AgedInnerRb/leaf.txt"
printf 'root-rb-orig\n' > "$priv_aroot_rb"
printf 'dir-rb-orig\n' > "$priv_ainner_rb/sub"
printf 'leaf-rb-orig\n' > "$priv_ainner_rb/leaf.txt"
printf 'aged|0_AgedRootRb|%s|true|%s|%s\naged|1_AgedInnerRb|%s|true|%s|%s\n' \
  "$priv_aroot_rb" "$priv_uid" "$priv_gid" "$priv_ainner_rb" "$priv_uid" "$priv_gid" > "$priv_sess/quarantine.meta"
priv_real_py=$(command -v python3)
cat > "$TEST_ENV_DIR/bin/python3" <<PRIV_PY_AGED_WRAP
#!/usr/bin/env bash
if [[ "\$*" == *"# payload-move-noreplace"* && "\${@: -2:1}" == *'/quarantine/'* ]]; then
  exit 1
fi
exec "$priv_real_py" "\$@"
PRIV_PY_AGED_WRAP
chmod +x "$TEST_ENV_DIR/bin/python3"
priv_sudo_log="$TEST_ENV_DIR/priv_bc_aged_rb.sudo"
: > "$priv_sudo_log"
export MOCK_SUDO_LOG="$priv_sudo_log"
priv_ok=true
run_test_case "Restore Backup Conflicts Privileged (aged rollback)" 1 "priv_bc_aged_rb.log" \
  --restore 2026-03-10_00-00-05 --backup-conflicts || priv_ok=false
unset MOCK_SUDO_LOG
rm -f "$TEST_ENV_DIR/bin/python3"
if [[ "$priv_ok" != true ]] \
   || [[ ! -f "$priv_aroot_rb" || -d "$priv_aroot_rb" ]] \
   || ! grep -qx 'root-rb-orig' "$priv_aroot_rb" \
   || [[ ! -f "$priv_ainner_rb/sub" || -d "$priv_ainner_rb/sub" ]] \
   || ! grep -qx 'dir-rb-orig' "$priv_ainner_rb/sub" \
   || [[ ! -f "$priv_ainner_rb/leaf.txt" ]] \
   || ! grep -qx 'leaf-rb-orig' "$priv_ainner_rb/leaf.txt" \
   || [[ -n "$(find "$OUTSIDE_DIR" -maxdepth 2 -name '*.pre-restore-*')" ]] \
   || ! grep -qx 'aged-root-rb-q' "$priv_sess/0_AgedRootRb/sub/item.txt" \
   || ! grep -qx 'aged-dir-rb-q' "$priv_sess/1_AgedInnerRb/sub/deep/item.txt" \
   || ! grep -qx 'aged-leaf-rb-q' "$priv_sess/1_AgedInnerRb/leaf.txt" \
   || ! grep -qxF -- '-n true' "$priv_sudo_log" \
   || ! _priv_sudo_moved "$priv_aroot_rb" "${priv_aroot_rb}.pre-restore-2026-03-10_00-00-05" "$priv_sudo_log" \
   || ! grep -qxF -- "find $priv_aroot_rb -mindepth 1 -depth -type d -empty -delete" "$priv_sudo_log" \
   || ! grep -qxF -- "rmdir -- $priv_aroot_rb" "$priv_sudo_log" \
   || ! _priv_sudo_moved "${priv_aroot_rb}.pre-restore-2026-03-10_00-00-05" "$priv_aroot_rb" "$priv_sudo_log" \
   || ! _priv_sudo_moved "$priv_ainner_rb/sub" "$priv_ainner_rb/sub.pre-restore-2026-03-10_00-00-05" "$priv_sudo_log" \
   || ! grep -qxF -- "find $priv_ainner_rb/sub -depth -type d -empty -delete" "$priv_sudo_log" \
   || ! _priv_sudo_moved "$priv_ainner_rb/sub.pre-restore-2026-03-10_00-00-05" "$priv_ainner_rb/sub" "$priv_sudo_log" \
   || ! _priv_sudo_moved "$priv_ainner_rb/leaf.txt" "$priv_ainner_rb/leaf.txt.pre-restore-2026-03-10_00-00-05" "$priv_sudo_log" \
   || ! _priv_sudo_moved "$priv_ainner_rb/leaf.txt.pre-restore-2026-03-10_00-00-05" "$priv_ainner_rb/leaf.txt" "$priv_sudo_log"; then
  echo -e "${RED}FAIL: privileged aged --backup-conflicts rollback on failing mv did not route through sudo.${NC}"
  cat "$TEST_ENV_DIR/priv_bc_aged_rb.log" "$priv_sudo_log" 2>/dev/null || true
  exit 1
fi

# 7. Privileged aged intermediate directory and leaf _backup_restore_conflict mv failure exits 1, keeps payload/meta, and logs outcome=failed.
setup_mock_env
priv_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-10_00-00-06"
priv_amid_fail="$OUTSIDE_DIR/priv_bc_aged_mid_fail"
priv_aleaf_fail="$OUTSIDE_DIR/priv_bc_aged_leaf_fail"
mkdir -p "$priv_sess/0_AgedMidFail/sub" "$priv_sess/1_AgedLeafFail" "$priv_amid_fail" "$priv_aleaf_fail"
printf 'aged-mid-fail-q\n' > "$priv_sess/0_AgedMidFail/sub/item.txt"
printf 'aged-leaf-fail-q\n' > "$priv_sess/1_AgedLeafFail/leaf.txt"
printf 'dir-blocker-priv\n' > "$priv_amid_fail/sub"
printf 'leaf-live-priv\n' > "$priv_aleaf_fail/leaf.txt"
priv_meta7="aged|0_AgedMidFail|${priv_amid_fail}|true|${priv_uid}|${priv_gid}
aged|1_AgedLeafFail|${priv_aleaf_fail}|true|${priv_uid}|${priv_gid}"
printf '%s\n' "$priv_meta7" > "$priv_sess/quarantine.meta"
priv_real_py=$(command -v python3)
cat > "$TEST_ENV_DIR/bin/python3" <<PRIV_PY_BAKFAIL_WRAP
#!/usr/bin/env bash
if [[ "\$*" == *"# payload-move-noreplace"* && "\${!#}" == *'.pre-restore-'* ]]; then
  exit 1
fi
exec "$priv_real_py" "\$@"
PRIV_PY_BAKFAIL_WRAP
chmod +x "$TEST_ENV_DIR/bin/python3"
priv_ops_log="$MOCK_HOME/priv_bc_aged_bakfail_ops.log"
priv_sudo_log="$TEST_ENV_DIR/priv_bc_aged_bakfail.sudo"
: > "$priv_sudo_log"
export MOCK_SUDO_LOG="$priv_sudo_log"
priv_ok=true
run_test_case "Restore Backup Conflicts Privileged (aged intermediate and leaf backup mv failure)" 1 "priv_bc_aged_bakfail.log" \
  --restore 2026-03-10_00-00-06 --backup-conflicts --log "$priv_ops_log" || priv_ok=false
unset MOCK_SUDO_LOG
rm -f "$TEST_ENV_DIR/bin/python3"
if [[ "$priv_ok" != true ]] \
   || ! grep -qF "Error: Failed to back up existing restore conflict '$priv_amid_fail/sub' to '$priv_amid_fail/sub.pre-restore-2026-03-10_00-00-06'." "$TEST_ENV_DIR/priv_bc_aged_bakfail.log" \
   || ! grep -qF "Error: Failed to back up existing restore conflict '$priv_aleaf_fail/leaf.txt' to '$priv_aleaf_fail/leaf.txt.pre-restore-2026-03-10_00-00-06'." "$TEST_ENV_DIR/priv_bc_aged_bakfail.log" \
   || [[ ! -f "$priv_amid_fail/sub" || -d "$priv_amid_fail/sub" ]] \
   || ! grep -qx 'dir-blocker-priv' "$priv_amid_fail/sub" \
   || [[ ! -f "$priv_aleaf_fail/leaf.txt" ]] \
   || ! grep -qx 'leaf-live-priv' "$priv_aleaf_fail/leaf.txt" \
   || [[ -n "$(find "$priv_amid_fail" "$priv_aleaf_fail" -maxdepth 1 -name '*.pre-restore-*')" ]] \
   || ! grep -qx 'aged-mid-fail-q' "$priv_sess/0_AgedMidFail/sub/item.txt" \
   || ! grep -qx 'aged-leaf-fail-q' "$priv_sess/1_AgedLeafFail/leaf.txt" \
   || [[ "$(cat "$priv_sess/quarantine.meta")" != "$priv_meta7" ]] \
   || ! grep -qF "mode=restore session='2026-03-10_00-00-06' path='$priv_amid_fail' outcome=failed" "$priv_ops_log" \
   || ! grep -qF "mode=restore session='2026-03-10_00-00-06' path='$priv_aleaf_fail' outcome=failed" "$priv_ops_log" \
   || ! grep -qxF -- '-n true' "$priv_sudo_log" \
   || ! _priv_sudo_moved "$priv_amid_fail/sub" "$priv_amid_fail/sub.pre-restore-2026-03-10_00-00-06" "$priv_sudo_log" \
   || ! _priv_sudo_moved "$priv_aleaf_fail/leaf.txt" "$priv_aleaf_fail/leaf.txt.pre-restore-2026-03-10_00-00-06" "$priv_sudo_log"; then
  echo -e "${RED}FAIL: privileged aged --backup-conflicts backup mv failure did not log outcome=failed cleanly.${NC}"
  cat "$TEST_ENV_DIR/priv_bc_aged_bakfail.log" "$priv_ops_log" "$priv_sudo_log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: privileged full and aged --backup-conflicts back up, refuse symlinks, and roll back through sudo.${NC}"

# A cross-filesystem restore mv under --backup-conflicts that fails mid-copy
# leaves a partial destination while the quarantined source is still intact.
# The partial copy must be removed so the pre-restore backup rolls back, the
# session keeps its record, and a retry restores cleanly.
echo -e "\n${BOLD}Test Case: Backup Conflicts Restore Rolls Back After Partial Copy${NC}"
# 1. Full directory target: provably redundant partial subset (matching type and exact bytes)
# is removed, backup rolls back, and retry restores cleanly.
setup_mock_env
pc_uid=$(id -u)
pc_gid=$(id -g)
pc_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-11_00-00-00"
pc_full="$MOCK_HOME/.cache/bc_partial_full"
mkdir -p "$pc_sess/0_FullPartial" "$pc_full"
printf 'quarantined-full-content\n' > "$pc_sess/0_FullPartial/payload.txt"
printf 'quarantined-other\n' > "$pc_sess/0_FullPartial/other.txt"
printf 'original-full-content\n' > "$pc_full/live.txt"
printf 'full|0_FullPartial|%s|false|%s|%s\n' "$pc_full" "$pc_uid" "$pc_gid" > "$pc_sess/quarantine.meta"
cat > "$TEST_ENV_DIR/bin/python3" <<'PC_FULL_PY'
#!/usr/bin/env bash
src="${@: -2:1}" dest="${!#}"
if [[ "$*" == *"# payload-move-noreplace"* && "$src" == */0_FullPartial ]]; then
  mkdir -p -- "$dest"
  cp -a -- "$src/payload.txt" "$dest/payload.txt"
  exit 3
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
PC_FULL_PY
cat > "$TEST_ENV_DIR/bin/mv" <<'PC_FULL_MV'
#!/usr/bin/env bash
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == */0_FullPartial ]]; then
  echo "mv: cannot move '${@: -2:1}' to '${!#}': Invalid cross-device link" >&2
  exit 1
fi
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
exec "$real_mv" "$@"
PC_FULL_MV
chmod +x "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
pc_ok=true
run_test_case "Backup Conflicts Restore Rolls Back After Partial Copy (full)" 1 "bc_partial_full_fail.log" \
  --restore 2026-03-11_00-00-00 --backup-conflicts || pc_ok=false
rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
if [[ "$pc_ok" != true ]] \
   || ! grep -qF "Rolled back pre-restore backup" "$TEST_ENV_DIR/bc_partial_full_fail.log" \
   || ! grep -qx 'original-full-content' "$pc_full/live.txt" \
   || [[ -e "$pc_full/payload.txt" ]] \
   || [[ -n "$(find "$MOCK_HOME/.cache" -maxdepth 1 -name 'bc_partial_full.pre-restore-*')" ]] \
   || ! grep -qx 'quarantined-full-content' "$pc_sess/0_FullPartial/payload.txt" \
   || ! grep -qx 'quarantined-other' "$pc_sess/0_FullPartial/other.txt" \
   || ! grep -q '^full|0_FullPartial|' "$pc_sess/quarantine.meta"; then
  echo -e "${RED}FAIL: full --backup-conflicts restore did not clean up partial copy and roll back.${NC}"
  cat "$TEST_ENV_DIR/bc_partial_full_fail.log" 2>/dev/null || true
  exit 1
fi
pc_ok=true
run_test_case "Backup Conflicts Restore Rolls Back After Partial Copy (full retry)" 0 "bc_partial_full_retry.log" \
  --restore 2026-03-11_00-00-00 --backup-conflicts || pc_ok=false
if [[ "$pc_ok" != true ]] \
   || ! grep -qx 'quarantined-full-content' "$pc_full/payload.txt" \
   || ! grep -qx 'quarantined-other' "$pc_full/other.txt" \
   || [[ -e "$pc_full/live.txt" ]] \
   || ! grep -qx 'original-full-content' "${pc_full}.pre-restore-2026-03-11_00-00-00/live.txt" \
   || [[ -d "$pc_sess" ]]; then
  echo -e "${RED}FAIL: full --backup-conflicts retry did not restore cleanly after partial-copy rollback.${NC}"
  cat "$TEST_ENV_DIR/bc_partial_full_retry.log" 2>/dev/null || true
  exit 1
fi

# 1b. Full directory target with truncated (non-identical) destination file:
# exact-byte redundancy cannot be proved, so both trees, the backup, and the mapping stay.
setup_mock_env
pc_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-11_00-00-09"
pc_trunc="$MOCK_HOME/.cache/bc_partial_trunc"
mkdir -p "$pc_sess/0_FullTrunc" "$pc_trunc"
printf 'quarantined-full-content\n' > "$pc_sess/0_FullTrunc/payload.txt"
printf 'quarantined-other\n' > "$pc_sess/0_FullTrunc/other.txt"
printf 'original-full-content\n' > "$pc_trunc/live.txt"
printf 'full|0_FullTrunc|%s|false|%s|%s\n' "$pc_trunc" "$pc_uid" "$pc_gid" > "$pc_sess/quarantine.meta"
cat > "$TEST_ENV_DIR/bin/python3" <<'PC_TRUNC_PY'
#!/usr/bin/env bash
src="${@: -2:1}" dest="${!#}"
if [[ "$*" == *"# payload-move-noreplace"* && "$src" == */0_FullTrunc ]]; then
  mkdir -p -- "$dest"
  printf 'quar' > "$dest/payload.txt"
  exit 3
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
PC_TRUNC_PY
cat > "$TEST_ENV_DIR/bin/mv" <<'PC_TRUNC_MV'
#!/usr/bin/env bash
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == */0_FullTrunc ]]; then
  echo "mv: cannot move '${@: -2:1}' to '${!#}': Invalid cross-device link" >&2
  exit 1
fi
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
exec "$real_mv" "$@"
PC_TRUNC_MV
chmod +x "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
pc_ok=true
run_test_case "Backup Conflicts Restore Preserves Truncated Partial Full Copy" 1 "bc_partial_trunc_fail.log" \
  --restore 2026-03-11_00-00-09 --backup-conflicts || pc_ok=false
rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
if [[ "$pc_ok" != true ]] \
   || ! grep -qF "kept partial restore copy" "$TEST_ENV_DIR/bc_partial_trunc_fail.log" \
   || grep -qF "Rolled back pre-restore backup" "$TEST_ENV_DIR/bc_partial_trunc_fail.log" \
   || [[ "$(cat "$pc_trunc/payload.txt" 2>/dev/null || true)" != "quar" ]] \
   || ! grep -qx 'quarantined-full-content' "$pc_sess/0_FullTrunc/payload.txt" \
   || ! grep -qx 'quarantined-other' "$pc_sess/0_FullTrunc/other.txt" \
   || ! grep -qx 'original-full-content' "${pc_trunc}.pre-restore-2026-03-11_00-00-09/live.txt" \
   || ! grep -q '^full|0_FullTrunc|' "$pc_sess/quarantine.meta"; then
  echo -e "${RED}FAIL: full --backup-conflicts restore deleted a truncated partial copy whose bytes differed from quarantine.${NC}"
  cat "$TEST_ENV_DIR/bc_partial_trunc_fail.log" 2>/dev/null || true
  exit 1
fi

# 2. Aged leaf file conflict: provably redundant destination copy is removed, leaf backup rolls back, retry restores cleanly.
setup_mock_env
pc_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-11_00-00-01"
pc_aged="$MOCK_HOME/.cache/bc_partial_aged"
mkdir -p "$pc_sess/0_AgedPartial" "$pc_aged"
printf 'quarantined-aged-leaf\n' > "$pc_sess/0_AgedPartial/leaf.txt"
printf 'original-aged-leaf\n' > "$pc_aged/leaf.txt"
printf 'aged|0_AgedPartial|%s|false|%s|%s\n' "$pc_aged" "$pc_uid" "$pc_gid" > "$pc_sess/quarantine.meta"
cat > "$TEST_ENV_DIR/bin/python3" <<'PC_AGED_LEAF_PY'
#!/usr/bin/env bash
src="${@: -2:1}" dest="${!#}"
if [[ "$*" == *"# payload-move-noreplace"* && "$src" == */0_AgedPartial/leaf.txt ]]; then
  cp -a -- "$src" "$dest"
  exit 3
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
PC_AGED_LEAF_PY
cat > "$TEST_ENV_DIR/bin/mv" <<'PC_AGED_LEAF_MV'
#!/usr/bin/env bash
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == */0_AgedPartial/leaf.txt ]]; then
  echo "mv: cannot move '${@: -2:1}' to '${!#}': Invalid cross-device link" >&2
  exit 1
fi
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
exec "$real_mv" "$@"
PC_AGED_LEAF_MV
chmod +x "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
pc_ok=true
run_test_case "Backup Conflicts Restore Rolls Back After Partial Copy (aged leaf)" 1 "bc_partial_aged_fail.log" \
  --restore 2026-03-11_00-00-01 --backup-conflicts || pc_ok=false
rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
if [[ "$pc_ok" != true ]] \
   || ! grep -qF "Rolled back pre-restore backup" "$TEST_ENV_DIR/bc_partial_aged_fail.log" \
   || ! grep -qx 'original-aged-leaf' "$pc_aged/leaf.txt" \
   || [[ -n "$(find "$pc_aged" -maxdepth 1 -name 'leaf.txt.pre-restore-*')" ]] \
   || ! grep -qx 'quarantined-aged-leaf' "$pc_sess/0_AgedPartial/leaf.txt" \
   || ! grep -q '^aged|0_AgedPartial|' "$pc_sess/quarantine.meta"; then
  echo -e "${RED}FAIL: aged leaf --backup-conflicts restore did not clean up partial copy and roll back.${NC}"
  cat "$TEST_ENV_DIR/bc_partial_aged_fail.log" 2>/dev/null || true
  exit 1
fi
pc_ok=true
run_test_case "Backup Conflicts Restore Rolls Back After Partial Copy (aged leaf retry)" 0 "bc_partial_aged_retry.log" \
  --restore 2026-03-11_00-00-01 --backup-conflicts || pc_ok=false
if [[ "$pc_ok" != true ]] \
   || ! grep -qx 'quarantined-aged-leaf' "$pc_aged/leaf.txt" \
   || ! grep -qx 'original-aged-leaf' "$pc_aged/leaf.txt.pre-restore-2026-03-11_00-00-01" \
   || [[ -d "$pc_sess" ]]; then
  echo -e "${RED}FAIL: aged leaf --backup-conflicts retry did not restore cleanly after partial-copy rollback.${NC}"
  cat "$TEST_ENV_DIR/bc_partial_aged_retry.log" 2>/dev/null || true
  exit 1
fi

# 3. Privileged aged intermediate-dir conflict: provably redundant file removed through sudo so dir backup rolls back, retry restores cleanly.
setup_mock_env
pc_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-11_00-00-02"
pc_priv_aged="$OUTSIDE_DIR/bc_partial_priv_aged"
mkdir -p "$pc_sess/0_AgedPriv/sub" "$pc_priv_aged"
printf 'quarantined-priv-item\n' > "$pc_sess/0_AgedPriv/sub/item.txt"
printf 'original-priv-blocker\n' > "$pc_priv_aged/sub"
printf 'aged|0_AgedPriv|%s|true|%s|%s\n' "$pc_priv_aged" "$pc_uid" "$pc_gid" > "$pc_sess/quarantine.meta"
cat > "$TEST_ENV_DIR/bin/python3" <<'PC_AGED_PRIV_PY'
#!/usr/bin/env bash
src="${@: -2:1}" dest="${!#}"
if [[ "$*" == *"# payload-move-noreplace"* && "$src" == */0_AgedPriv/sub/item.txt ]]; then
  cp -a -- "$src" "$dest"
  exit 3
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
PC_AGED_PRIV_PY
chmod +x "$TEST_ENV_DIR/bin/python3"
pc_sudo_log="$TEST_ENV_DIR/bc_partial_priv.sudo"
: > "$pc_sudo_log"
export MOCK_SUDO_LOG="$pc_sudo_log"
pc_ok=true
run_test_case "Backup Conflicts Restore Rolls Back After Partial Copy (privileged aged dir)" 1 "bc_partial_priv_fail.log" \
  --restore 2026-03-11_00-00-02 --backup-conflicts || pc_ok=false
unset MOCK_SUDO_LOG
rm -f "$TEST_ENV_DIR/bin/python3"
if [[ "$pc_ok" != true ]] \
   || [[ ! -f "$pc_priv_aged/sub" || -d "$pc_priv_aged/sub" ]] \
   || ! grep -qx 'original-priv-blocker' "$pc_priv_aged/sub" \
   || [[ -n "$(find "$pc_priv_aged" -maxdepth 2 -name '*.pre-restore-*')" ]] \
   || ! grep -qx 'quarantined-priv-item' "$pc_sess/0_AgedPriv/sub/item.txt" \
   || ! grep -q '^aged|0_AgedPriv|' "$pc_sess/quarantine.meta" \
   || ! grep -qxF -- "rm -f -- $pc_priv_aged/sub/item.txt" "$pc_sudo_log" \
   || ! _priv_sudo_moved "$pc_priv_aged/sub.pre-restore-2026-03-11_00-00-02" "$pc_priv_aged/sub" "$pc_sudo_log"; then
  echo -e "${RED}FAIL: privileged aged --backup-conflicts restore did not clean up partial copy and roll back via sudo.${NC}"
  cat "$TEST_ENV_DIR/bc_partial_priv_fail.log" "$pc_sudo_log" 2>/dev/null || true
  exit 1
fi
pc_ok=true
run_test_case "Backup Conflicts Restore Rolls Back After Partial Copy (privileged aged retry)" 0 "bc_partial_priv_retry.log" \
  --restore 2026-03-11_00-00-02 --backup-conflicts || pc_ok=false
if [[ "$pc_ok" != true ]] \
   || ! grep -qx 'quarantined-priv-item' "$pc_priv_aged/sub/item.txt" \
   || ! grep -qx 'original-priv-blocker' "$pc_priv_aged/sub.pre-restore-2026-03-11_00-00-02" \
   || [[ -d "$pc_sess" ]]; then
  echo -e "${RED}FAIL: privileged aged --backup-conflicts retry did not restore cleanly after partial-copy rollback.${NC}"
  cat "$TEST_ENV_DIR/bc_partial_priv_retry.log" 2>/dev/null || true
  exit 1
fi

# 4. Full target whose quarantined source already lost a file keeps the partial destination and backup intact.
setup_mock_env
pc_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-11_00-00-03"
pc_lost="$MOCK_HOME/.cache/bc_partial_lost"
mkdir -p "$pc_sess/0_FullLost" "$pc_lost"
printf 'only-copy\n' > "$pc_sess/0_FullLost/only.txt"
printf 'stays\n' > "$pc_sess/0_FullLost/stays.txt"
printf 'original-live\n' > "$pc_lost/live.txt"
printf 'full|0_FullLost|%s|false|%s|%s\n' "$pc_lost" "$pc_uid" "$pc_gid" > "$pc_sess/quarantine.meta"
cat > "$TEST_ENV_DIR/bin/python3" <<'PC_LOST_PY'
#!/usr/bin/env bash
src="${@: -2:1}" dest="${!#}"
if [[ "$*" == *"# payload-move-noreplace"* && "$src" == */0_FullLost ]]; then
  cp -a -- "$src" "$dest"
  rm -f -- "$src/only.txt"
  exit 3
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
PC_LOST_PY
cat > "$TEST_ENV_DIR/bin/mv" <<'PC_LOST_MV'
#!/usr/bin/env bash
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == */0_FullLost ]]; then
  echo "mv: cannot move '${@: -2:1}' to '${!#}': Invalid cross-device link" >&2
  exit 1
fi
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
exec "$real_mv" "$@"
PC_LOST_MV
chmod +x "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
pc_ok=true
run_test_case "Backup Conflicts Restore Rolls Back After Partial Copy (keeps non-redundant full copy)" 1 "bc_partial_lost_fail.log" \
  --restore 2026-03-11_00-00-03 --backup-conflicts || pc_ok=false
rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
if [[ "$pc_ok" != true ]] \
   || ! grep -qF "kept partial restore copy" "$TEST_ENV_DIR/bc_partial_lost_fail.log" \
   || ! grep -qx 'only-copy' "$pc_lost/only.txt" \
   || ! grep -qx 'original-live' "${pc_lost}.pre-restore-2026-03-11_00-00-03/live.txt" \
   || ! grep -q '^full|0_FullLost|' "$pc_sess/quarantine.meta"; then
  echo -e "${RED}FAIL: full --backup-conflicts restore removed a partial copy holding files already gone from quarantine.${NC}"
  cat "$TEST_ENV_DIR/bc_partial_lost_fail.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: --backup-conflicts restore removes redundant partial copies, rolls back pre-restore backups, and retries cleanly.${NC}"

# A failed completed full restore that partially unlinks a source entry and
# recreates the same name with different bytes, symlink target, or entry type
# cannot prove redundancy: both trees and the recovery mapping must survive,
# and an ordinary retry must report a conflict and keep the mapping.
echo -e "\n${BOLD}Test Case: Failed Move Preserves Recreated Source Name${NC}"
# (a) Recreated regular file with different bytes of the same length, plus ordinary retry.
setup_mock_env
rec_uid=$(id -u)
rec_gid=$(id -g)
rec_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-11_00-00-04"
rec_orig="$MOCK_HOME/.cache/recreated_full_orig"
rec_ops_log="$MOCK_HOME/recreated_ops.log"
mkdir -p "$rec_sess/0_FullRecreated"
printf 'old-bytes\n' > "$rec_sess/0_FullRecreated/a"
printf 'keep-b\n' > "$rec_sess/0_FullRecreated/b"
rec_record="full|0_FullRecreated|$rec_orig|false|$rec_uid|$rec_gid"
printf '%s\n' "$rec_record" > "$rec_sess/quarantine.meta"
cat > "$TEST_ENV_DIR/bin/python3" <<'REC_FULL_PY'
#!/usr/bin/env bash
src="${@: -2:1}" dest="${!#}"
if [[ "$*" == *"# payload-move-noreplace"* && "$src" == */0_FullRecreated ]]; then
  cp -a -- "$src" "$dest"
  rm -f -- "$src/a"
  printf 'new-bytes\n' > "$src/a"
  exit 3
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
REC_FULL_PY
cat > "$TEST_ENV_DIR/bin/mv" <<'REC_FULL_MV'
#!/usr/bin/env bash
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == */0_FullRecreated ]]; then
  echo "mv: cannot move '${@: -2:1}' to '${!#}': Invalid cross-device link" >&2
  exit 1
fi
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
exec "$real_mv" "$@"
REC_FULL_MV
chmod +x "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
rec_ok=true
run_test_case "Failed Move Preserves Recreated Source Name (failed full restore)" 1 "rec_full_fail.log" \
  --restore 2026-03-11_00-00-04 --log "$rec_ops_log" || rec_ok=false
rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
if [[ "$rec_ok" != true ]] \
   || ! grep -qF "kept partial restore copy" "$TEST_ENV_DIR/rec_full_fail.log" \
   || ! grep -qx 'old-bytes' "$rec_orig/a" \
   || ! grep -qx 'new-bytes' "$rec_sess/0_FullRecreated/a" \
   || ! grep -qx 'keep-b' "$rec_orig/b" \
   || ! grep -qx 'keep-b' "$rec_sess/0_FullRecreated/b" \
   || ! grep -Fxq "$rec_record" "$rec_sess/quarantine.meta"; then
  echo -e "${RED}FAIL: failed full restore deleted old bytes when quarantine recreated a with different bytes.${NC}"
  cat "$TEST_ENV_DIR/rec_full_fail.log" 2>/dev/null || true
  exit 1
fi
rec_retry_ok=true
run_test_case "Failed Move Preserves Recreated Source Name (ordinary retry reports conflict)" 1 "rec_full_retry.log" \
  --restore 2026-03-11_00-00-04 --log "$rec_ops_log" || rec_retry_ok=false
if [[ "$rec_retry_ok" != true ]] \
   || ! grep -qF "already exists. Conflict detected, skipping." "$TEST_ENV_DIR/rec_full_retry.log" \
   || ! grep -qF "mode=restore session='2026-03-11_00-00-04' path='$rec_orig' outcome=conflict" "$rec_ops_log" \
   || ! grep -qx 'old-bytes' "$rec_orig/a" \
   || ! grep -qx 'new-bytes' "$rec_sess/0_FullRecreated/a" \
   || ! grep -qx 'keep-b' "$rec_orig/b" \
   || ! grep -qx 'keep-b' "$rec_sess/0_FullRecreated/b" \
   || ! grep -Fxq "$rec_record" "$rec_sess/quarantine.meta"; then
  echo -e "${RED}FAIL: ordinary retry after recreated source name did not report a conflict and preserve both trees and mapping.${NC}"
  cat "$TEST_ENV_DIR/rec_full_retry.log" "$rec_ops_log" 2>/dev/null || true
  exit 1
fi

# (b) Recreated symlink with different target (including trailing newline distinction).
setup_mock_env
rec_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-11_00-00-05"
rec_orig="$MOCK_HOME/.cache/recreated_sym_orig"
mkdir -p "$rec_sess/0_SymRecreated"
ln -s 'target-old' "$rec_sess/0_SymRecreated/a"
printf 'keep-b\n' > "$rec_sess/0_SymRecreated/b"
rec_record="full|0_SymRecreated|$rec_orig|false|$rec_uid|$rec_gid"
printf '%s\n' "$rec_record" > "$rec_sess/quarantine.meta"
cat > "$TEST_ENV_DIR/bin/python3" <<'REC_SYM_PY'
#!/usr/bin/env bash
src="${@: -2:1}" dest="${!#}"
if [[ "$*" == *"# payload-move-noreplace"* && "$src" == */0_SymRecreated ]]; then
  cp -a -- "$src" "$dest"
  rm -f -- "$src/a"
  ln -s $'target-old\n' "$src/a"
  exit 3
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
REC_SYM_PY
cat > "$TEST_ENV_DIR/bin/mv" <<'REC_SYM_MV'
#!/usr/bin/env bash
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == */0_SymRecreated ]]; then
  echo "mv: cannot move '${@: -2:1}' to '${!#}': Invalid cross-device link" >&2
  exit 1
fi
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
exec "$real_mv" "$@"
REC_SYM_MV
chmod +x "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
rec_ok=true
run_test_case "Failed Move Preserves Recreated Source Name (symlink target mismatch)" 1 "rec_sym_fail.log" \
  --restore 2026-03-11_00-00-05 || rec_ok=false
rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
rec_dest_link=$(readlink -- "$rec_orig/a" 2>/dev/null && printf '.' || true)
rec_src_link=$(readlink -- "$rec_sess/0_SymRecreated/a" 2>/dev/null && printf '.' || true)
if [[ "$rec_ok" != true ]] \
   || ! grep -qF "kept partial restore copy" "$TEST_ENV_DIR/rec_sym_fail.log" \
   || [[ "$rec_dest_link" != $'target-old\n.' || "$rec_src_link" != $'target-old\n\n.' ]] \
   || ! grep -qx 'keep-b' "$rec_orig/b" \
   || ! grep -qx 'keep-b' "$rec_sess/0_SymRecreated/b" \
   || ! grep -Fxq "$rec_record" "$rec_sess/quarantine.meta"; then
  echo -e "${RED}FAIL: failed full restore did not preserve symlink target mismatch.${NC}"
  cat "$TEST_ENV_DIR/rec_sym_fail.log" 2>/dev/null || true
  exit 1
fi

# (c) Recreated entry with different type (regular file replaced by symlink to identical bytes).
setup_mock_env
rec_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-11_00-00-06"
rec_orig="$MOCK_HOME/.cache/recreated_type_orig"
rec_ext="$OUTSIDE_DIR/rec_same_bytes.txt"
mkdir -p "$rec_sess/0_TypeRecreated"
printf 'same-bytes\n' > "$rec_sess/0_TypeRecreated/a"
printf 'same-bytes\n' > "$rec_ext"
printf 'keep-b\n' > "$rec_sess/0_TypeRecreated/b"
rec_record="full|0_TypeRecreated|$rec_orig|false|$rec_uid|$rec_gid"
printf '%s\n' "$rec_record" > "$rec_sess/quarantine.meta"
cat > "$TEST_ENV_DIR/bin/python3" <<REC_TYPE_PY
#!/usr/bin/env bash
src="\${@: -2:1}" dest="\${!#}"
if [[ "\$*" == *"# payload-move-noreplace"* && "\$src" == */0_TypeRecreated ]]; then
  cp -a -- "\$src" "\$dest"
  rm -f -- "\$src/a"
  ln -s "$rec_ext" "\$src/a"
  exit 3
fi
real_py=\$(PATH="\${PATH#"\$TEST_ENV_DIR/bin:"}" command -v python3)
exec "\$real_py" "\$@"
REC_TYPE_PY
cat > "$TEST_ENV_DIR/bin/mv" <<'REC_TYPE_MV'
#!/usr/bin/env bash
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == */0_TypeRecreated ]]; then
  echo "mv: cannot move '${@: -2:1}' to '${!#}': Invalid cross-device link" >&2
  exit 1
fi
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
exec "$real_mv" "$@"
REC_TYPE_MV
chmod +x "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
rec_ok=true
run_test_case "Failed Move Preserves Recreated Source Name (entry type mismatch)" 1 "rec_type_fail.log" \
  --restore 2026-03-11_00-00-06 || rec_ok=false
rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
if [[ "$rec_ok" != true ]] \
   || ! grep -qF "kept partial restore copy" "$TEST_ENV_DIR/rec_type_fail.log" \
   || [[ ! -f "$rec_orig/a" || -L "$rec_orig/a" ]] \
   || ! grep -qx 'same-bytes' "$rec_orig/a" \
   || [[ ! -L "$rec_sess/0_TypeRecreated/a" ]] \
   || ! grep -qx 'keep-b' "$rec_orig/b" \
   || ! grep -qx 'keep-b' "$rec_sess/0_TypeRecreated/b" \
   || ! grep -Fxq "$rec_record" "$rec_sess/quarantine.meta"; then
  echo -e "${RED}FAIL: failed full restore followed a symlink or failed to preserve entry type mismatch.${NC}"
  cat "$TEST_ENV_DIR/rec_type_fail.log" 2>/dev/null || true
  exit 1
fi

# (d) Single regular-file full target recreated with different bytes.
setup_mock_env
rec_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-11_00-00-07"
rec_orig="$MOCK_HOME/.cache/recreated_single_file"
mkdir -p "$rec_sess"
printf 'old-single\n' > "$rec_sess/0_SingleRecreated"
rec_record="full|0_SingleRecreated|$rec_orig|false|$rec_uid|$rec_gid"
printf '%s\n' "$rec_record" > "$rec_sess/quarantine.meta"
cat > "$TEST_ENV_DIR/bin/python3" <<'REC_SINGLE_PY'
#!/usr/bin/env bash
src="${@: -2:1}" dest="${!#}"
if [[ "$*" == *"# payload-move-noreplace"* && "$src" == */0_SingleRecreated ]]; then
  cp -a -- "$src" "$dest"
  rm -f -- "$src"
  printf 'new-single\n' > "$src"
  exit 3
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
REC_SINGLE_PY
cat > "$TEST_ENV_DIR/bin/mv" <<'REC_SINGLE_MV'
#!/usr/bin/env bash
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == */0_SingleRecreated ]]; then
  echo "mv: cannot move '${@: -2:1}' to '${!#}': Invalid cross-device link" >&2
  exit 1
fi
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
exec "$real_mv" "$@"
REC_SINGLE_MV
chmod +x "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
rec_ok=true
run_test_case "Failed Move Preserves Recreated Source Name (single-file full target)" 1 "rec_single_fail.log" \
  --restore 2026-03-11_00-00-07 || rec_ok=false
rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
if [[ "$rec_ok" != true ]] \
   || ! grep -qF "kept partial restore copy" "$TEST_ENV_DIR/rec_single_fail.log" \
   || ! grep -qx 'old-single' "$rec_orig" \
   || ! grep -qx 'new-single' "$rec_sess/0_SingleRecreated" \
   || ! grep -Fxq "$rec_record" "$rec_sess/quarantine.meta"; then
  echo -e "${RED}FAIL: failed full restore deleted single-file destination when source bytes changed.${NC}"
  cat "$TEST_ENV_DIR/rec_single_fail.log" 2>/dev/null || true
  exit 1
fi

# (e) Privileged full restore with recreated source name keeps both trees without rm -rf.
setup_mock_env
rec_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-11_00-00-08"
rec_orig="$OUTSIDE_DIR/recreated_priv_orig"
mkdir -p "$rec_sess/0_PrivRecreated"
printf 'old-priv\n' > "$rec_sess/0_PrivRecreated/a"
printf 'keep-priv-b\n' > "$rec_sess/0_PrivRecreated/b"
rec_record="full|0_PrivRecreated|$rec_orig|true|$rec_uid|$rec_gid"
printf '%s\n' "$rec_record" > "$rec_sess/quarantine.meta"
cat > "$TEST_ENV_DIR/bin/python3" <<'REC_PRIV_PY'
#!/usr/bin/env bash
src="${@: -2:1}" dest="${!#}"
if [[ "$*" == *"# payload-move-noreplace"* && "$src" == */0_PrivRecreated ]]; then
  cp -a -- "$src" "$dest"
  rm -f -- "$src/a"
  printf 'new-priv\n' > "$src/a"
  exit 3
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
REC_PRIV_PY
chmod +x "$TEST_ENV_DIR/bin/python3"
rec_sudo_log="$TEST_ENV_DIR/rec_priv.sudo"
: > "$rec_sudo_log"
export MOCK_SUDO_LOG="$rec_sudo_log"
rec_ok=true
run_test_case "Failed Move Preserves Recreated Source Name (privileged)" 1 "rec_priv_fail.log" \
  --restore 2026-03-11_00-00-08 || rec_ok=false
unset MOCK_SUDO_LOG
rm -f "$TEST_ENV_DIR/bin/python3"
if [[ "$rec_ok" != true ]] \
   || ! grep -qF "kept partial restore copy" "$TEST_ENV_DIR/rec_priv_fail.log" \
   || grep -q '^rm -rf ' "$rec_sudo_log" \
   || ! grep -qx 'old-priv' "$rec_orig/a" \
   || ! grep -qx 'new-priv' "$rec_sess/0_PrivRecreated/a" \
   || ! grep -qx 'keep-priv-b' "$rec_orig/b" \
   || ! grep -qx 'keep-priv-b' "$rec_sess/0_PrivRecreated/b" \
   || ! grep -Fxq "$rec_record" "$rec_sess/quarantine.meta"; then
  echo -e "${RED}FAIL: privileged failed full restore deleted destination when quarantine recreated a with different bytes.${NC}"
  cat "$TEST_ENV_DIR/rec_priv_fail.log" "$rec_sudo_log" 2>/dev/null || true
  exit 1
fi

# (f) Unprivileged aged restore: quarantined file replaced after publication keeps both copies, backup, and mapping.
setup_mock_env
rec_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-11_00-00-10"
rec_aged="$MOCK_HOME/.cache/recreated_aged_orig"
mkdir -p "$rec_sess/0_AgedRecreated/sub" "$rec_aged/sub"
printf 'old-aged-bytes\n' > "$rec_sess/0_AgedRecreated/sub/leaf.txt"
printf 'orig-aged-live\n' > "$rec_aged/sub/leaf.txt"
rec_record="aged|0_AgedRecreated|$rec_aged|false|$rec_uid|$rec_gid"
printf '%s\n' "$rec_record" > "$rec_sess/quarantine.meta"
cat > "$TEST_ENV_DIR/bin/python3" <<'REC_AGED_PY'
#!/usr/bin/env bash
src="${@: -2:1}" dest="${!#}"
if [[ "$*" == *"# payload-move-noreplace"* && "$src" == */0_AgedRecreated/sub/leaf.txt ]]; then
  cp -a -- "$src" "$dest"
  rm -f -- "$src"
  printf 'new-aged-bytes\n' > "$src"
  exit 3
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
REC_AGED_PY
cat > "$TEST_ENV_DIR/bin/mv" <<'REC_AGED_MV'
#!/usr/bin/env bash
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == */0_AgedRecreated/sub/leaf.txt ]]; then
  echo "mv: cannot move '${@: -2:1}' to '${!#}': Invalid cross-device link" >&2
  exit 1
fi
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
exec "$real_mv" "$@"
REC_AGED_MV
chmod +x "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
rec_ok=true
run_test_case "Failed Move Preserves Recreated Source Name (aged regular file)" 1 "rec_aged_fail.log" \
  --restore 2026-03-11_00-00-10 --backup-conflicts || rec_ok=false
rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
if [[ "$rec_ok" != true ]] \
   || ! grep -qF "kept partial restore copy" "$TEST_ENV_DIR/rec_aged_fail.log" \
   || ! grep -qx 'old-aged-bytes' "$rec_aged/sub/leaf.txt" \
   || ! grep -qx 'new-aged-bytes' "$rec_sess/0_AgedRecreated/sub/leaf.txt" \
   || ! grep -qx 'orig-aged-live' "$rec_aged/sub/leaf.txt.pre-restore-2026-03-11_00-00-10" \
   || ! grep -Fxq "$rec_record" "$rec_sess/quarantine.meta"; then
  echo -e "${RED}FAIL: failed unprivileged aged restore deleted published copy after quarantined file was replaced.${NC}"
  cat "$TEST_ENV_DIR/rec_aged_fail.log" 2>/dev/null || true
  exit 1
fi

# (g) Privileged aged restore: quarantined file replaced after publication keeps both copies without rm -f.
setup_mock_env
rec_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-11_00-00-11"
rec_aged="$OUTSIDE_DIR/recreated_aged_priv"
mkdir -p "$rec_sess/0_AgedPrivRec/sub" "$rec_aged/sub"
printf 'old-aged-priv\n' > "$rec_sess/0_AgedPrivRec/sub/leaf.txt"
rec_record="aged|0_AgedPrivRec|$rec_aged|true|$rec_uid|$rec_gid"
printf '%s\n' "$rec_record" > "$rec_sess/quarantine.meta"
cat > "$TEST_ENV_DIR/bin/python3" <<'REC_AGED_PRIV_PY'
#!/usr/bin/env bash
src="${@: -2:1}" dest="${!#}"
if [[ "$*" == *"# payload-move-noreplace"* && "$src" == */0_AgedPrivRec/sub/leaf.txt ]]; then
  cp -a -- "$src" "$dest"
  rm -f -- "$src"
  printf 'new-aged-priv\n' > "$src"
  exit 3
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
REC_AGED_PRIV_PY
chmod +x "$TEST_ENV_DIR/bin/python3"
rec_sudo_log="$TEST_ENV_DIR/rec_aged_priv.sudo"
: > "$rec_sudo_log"
export MOCK_SUDO_LOG="$rec_sudo_log"
rec_ok=true
run_test_case "Failed Move Preserves Recreated Source Name (privileged aged file)" 1 "rec_aged_priv_fail.log" \
  --restore 2026-03-11_00-00-11 || rec_ok=false
unset MOCK_SUDO_LOG
rm -f "$TEST_ENV_DIR/bin/python3"
if [[ "$rec_ok" != true ]] \
   || ! grep -qF "kept partial restore copy" "$TEST_ENV_DIR/rec_aged_priv_fail.log" \
   || grep -q '^rm -f ' "$rec_sudo_log" \
   || ! grep -qx 'old-aged-priv' "$rec_aged/sub/leaf.txt" \
   || ! grep -qx 'new-aged-priv' "$rec_sess/0_AgedPrivRec/sub/leaf.txt" \
   || ! grep -Fxq "$rec_record" "$rec_sess/quarantine.meta"; then
  echo -e "${RED}FAIL: failed privileged aged restore deleted published copy after quarantined file was replaced.${NC}"
  cat "$TEST_ENV_DIR/rec_aged_priv_fail.log" "$rec_sudo_log" 2>/dev/null || true
  exit 1
fi

# (h) Aged restore: quarantined symlink replaced with different target after publication keeps both symlinks.
setup_mock_env
rec_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-11_00-00-12"
rec_aged="$MOCK_HOME/.cache/recreated_aged_sym"
mkdir -p "$rec_sess/0_AgedSymRec/sub" "$rec_aged/sub"
ln -s '/nonexistent-aged-old' "$rec_sess/0_AgedSymRec/sub/link"
rec_record="aged|0_AgedSymRec|$rec_aged|false|$rec_uid|$rec_gid"
printf '%s\n' "$rec_record" > "$rec_sess/quarantine.meta"
cat > "$TEST_ENV_DIR/bin/python3" <<'REC_AGED_SYM_PY'
#!/usr/bin/env bash
src="${@: -2:1}" dest="${!#}"
if [[ "$*" == *"# payload-move-noreplace"* && "$src" == */0_AgedSymRec/sub/link ]]; then
  cp -P -- "$src" "$dest"
  rm -f -- "$src"
  ln -s '/nonexistent-aged-new' "$src"
  exit 3
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
REC_AGED_SYM_PY
cat > "$TEST_ENV_DIR/bin/mv" <<'REC_AGED_SYM_MV'
#!/usr/bin/env bash
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == */0_AgedSymRec/sub/link ]]; then
  echo "mv: cannot move '${@: -2:1}' to '${!#}': Invalid cross-device link" >&2
  exit 1
fi
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
exec "$real_mv" "$@"
REC_AGED_SYM_MV
chmod +x "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
rec_ok=true
run_test_case "Failed Move Preserves Recreated Source Name (aged symlink target)" 1 "rec_aged_sym_fail.log" \
  --restore 2026-03-11_00-00-12 || rec_ok=false
rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
rec_dest_sym=$(readlink -- "$rec_aged/sub/link" 2>/dev/null || true)
rec_src_sym=$(readlink -- "$rec_sess/0_AgedSymRec/sub/link" 2>/dev/null || true)
if [[ "$rec_ok" != true ]] \
   || ! grep -qF "kept partial restore copy" "$TEST_ENV_DIR/rec_aged_sym_fail.log" \
   || [[ "$rec_dest_sym" != "/nonexistent-aged-old" || "$rec_src_sym" != "/nonexistent-aged-new" ]] \
   || ! grep -Fxq "$rec_record" "$rec_sess/quarantine.meta"; then
  echo -e "${RED}FAIL: failed aged restore deleted published symlink when quarantined symlink target changed.${NC}"
  cat "$TEST_ENV_DIR/rec_aged_sym_fail.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: failed full and aged restores preserve both copies and recovery mapping whenever redundancy cannot be proved.${NC}"

# --- U-177: --trash-max-size and LINUX_CLEANER_TRASH_MAX_SIZE inline quarantine size-budget retention ---
echo -e "\n${BOLD}Test Case: TrashMaxSizeRetention${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$SCRIPT_DIR/completions/cleaner.bash" <<'TRASH_MAX_PY'
import json, os, pathlib, re, shutil, stat, subprocess, sys, tempfile, time

cleaner, bash_comp = sys.argv[1:]
tmp = pathlib.Path(tempfile.mkdtemp(prefix="cleaner-tmax-"))
try:
    def base_env(home, state):
        env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
        env["HOME"] = str(home)
        env["XDG_STATE_HOME"] = str(state)
        env["NO_COLOR"] = "1"
        return env

    def run_cli(env, args):
        return subprocess.run(
            ["bash", cleaner] + args,
            env=env,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=30,
        )

    def make_session(qbase, name, size_bytes, age_days=0, hold=False):
        sdir = qbase / name / "t"
        sdir.mkdir(parents=True, exist_ok=True)
        payload = sdir / "blob.bin"
        with open(payload, "wb") as f:
            f.truncate(size_bytes)
        if hold:
            (qbase / name / ".hold").write_text("", encoding="utf-8")
        if age_days > 0:
            ts = time.time() - age_days * 86400
            os.utime(qbase / name, (ts, ts))
        return qbase / name

    # 1. Dry-run purges nothing, replays --trash-max-size in Next:, and held sessions count toward budget while staying skipped.
    h1 = tmp / "h1"
    s1 = tmp / "s1"
    tgt1 = h1 / "cache1"
    tgt1.mkdir(parents=True)
    with open(tgt1 / "cur.bin", "wb") as f:
        f.truncate(2048)
    q1 = h1 / ".cache/linux-cleaner/quarantine"
    old_s = make_session(q1, "2026-01-01_00-00-00", 8192)
    held_s = make_session(q1, "2026-01-02_00-00-00", 8192, hold=True)
    new_s = make_session(q1, "2026-01-03_00-00-00", 8192)
    cfg1 = tmp / "c1.conf"
    cfg1.write_text(f"safe|C1|{tgt1}|cache|0||\n", encoding="utf-8")
    env1 = base_env(h1, s1)

    dr1 = run_cli(env1, ["--config", str(cfg1), "--dry-run", "--trash", "--trash-max-size", "16K"])
    assert dr1.returncode == 0, dr1
    assert "--trash-max-size 16K" in dr1.stdout, dr1.stdout
    assert old_s.is_dir() and held_s.is_dir() and new_s.is_dir()

    # After cleaning C1 (~2K quarantined, total ~26K across 4 sessions), 16K budget must purge old_s + held_s (skipped -> kept)
    # Wait: total of new_sess + new_s <= 16K, held_s skipped with note, old_s purged!
    met1 = tmp / "metrics1.prom"
    res1 = run_cli(env1 | {"LINUX_CLEANER_METRICS_FILE": str(met1)},
                   ["--config", str(cfg1), "--clean", "--force", "--trash", "--trash-max-size", "16K"])
    assert res1.returncode == 0, res1
    assert "Retention failed: false" in res1.stdout, res1.stdout
    assert "Skipping held session 2026-01-02_00-00-00" in res1.stdout, res1.stdout
    assert not old_s.exists()
    assert held_s.is_dir() and new_s.is_dir()
    rep1 = (s1 / "linux-cleaner/last-report.txt").read_text(encoding="utf-8")
    assert "\nRetention failed: false" in rep1, rep1
    mtxt = met1.read_text(encoding="utf-8")
    mq = re.search(r"^linux_cleaner_quarantine_bytes (\d+)$", mtxt, re.M)
    assert mq and int(mq.group(1)) > 0, mtxt

    # 2. Composition with --trash-keep-days and nothing-to-clean skipped cleanup path + LINUX_CLEANER_TRASH_MAX_SIZE + CLI override.
    h2 = tmp / "h2"
    s2 = tmp / "s2"
    tgt2 = h2 / "empty_tgt"
    tgt2.mkdir(parents=True)
    q2 = h2 / ".cache/linux-cleaner/quarantine"
    expired = make_session(q2, "2026-01-01_00-00-00", 8192, age_days=10)
    mid = make_session(q2, "2026-01-02_00-00-00", 8192, age_days=1)
    fresh = make_session(q2, "2026-01-03_00-00-00", 8192, age_days=0)
    cfg2 = tmp / "c2.conf"
    cfg2.write_text(f"safe|Empty|{tgt2}|empty|0||\n", encoding="utf-8")
    env2 = base_env(h2, s2)
    # Invalid ambient env must be overridden cleanly by valid CLI --trash-max-size 12K.
    res2 = run_cli(env2 | {"LINUX_CLEANER_TRASH_MAX_SIZE": "bogus"},
                   ["--config", str(cfg2), "--clean", "--force", "--trash-keep-days", "5", "--trash-max-size", "12K"])
    assert res2.returncode == 0, res2
    assert not expired.exists() and not mid.exists() and fresh.is_dir()
    assert res2.stdout.count("Retention failed: false") == 1, res2.stdout

    # Min-reclaim skip must also invoke env retention. The recreated session
    # has an earlier local name but is now the newest and fits the entire budget.
    (tgt2 / "small.txt").write_text("hi\n", encoding="utf-8")
    time.sleep(1)  # Separate creation times on filesystems with whole-second timestamps.
    recreated = make_session(q2, "2026-01-01_00-00-00", 16384)
    budget = subprocess.check_output(["du", "-sb", str(recreated)], text=True).split()[0]
    res2_skip = run_cli(env2 | {"LINUX_CLEANER_TRASH_MAX_SIZE": budget},
                        ["--config", str(cfg2), "--clean", "--force", "--min-reclaim", "1G"])
    assert res2_skip.returncode == 0, res2_skip
    assert recreated.is_dir() and not fresh.exists(), res2_skip.stdout
    assert (tgt2 / "small.txt").is_file()

    # Fail-fast must skip inline --trash-max-size retention when cleanup fails.
    h3 = tmp / "h3"
    s3 = tmp / "s3"
    (h3 / "bin").mkdir(parents=True)
    uv_dir = h3 / ".cache/uv"
    uv_dir.mkdir(parents=True)
    fail_bin = h3 / "bin/uv"
    fail_bin.write_text("#!/usr/bin/env bash\nexit 1\n", encoding="utf-8")
    os.chmod(fail_bin, 0o755)
    q3 = h3 / ".cache/linux-cleaner/quarantine"
    q3_sess = make_session(q3, "2026-01-01_00-00-00", 16384)
    cfg3 = tmp / "c3.conf"
    cfg3.write_text(f"safe|Fail|{uv_dir}|fail|0||action:uv_cache_prune\n", encoding="utf-8")
    env3 = base_env(h3, s3)
    env3["PATH"] = f"{h3 / 'bin'}:{env3['PATH']}"
    res3 = run_cli(env3, ["--config", str(cfg3), "--clean", "--force", "--fail-fast", "--trash-max-size", "0"])
    assert res3.returncode == 1, res3
    assert q3_sess.is_dir(), "fail-fast must skip inline --trash-max-size retention"

    # 3. Validation, Turkish locale non-ASCII digit rejection, --only-path / mode exclusions.
    bad_empty = run_cli(env1, ["--config", str(cfg1), "--trash-max-size"])
    assert bad_empty.returncode == 1
    bad_val = run_cli(env1, ["--config", str(cfg1), "--trash-max-size", "bad"])
    assert bad_val.returncode == 1 and "--trash-max-size expects a size" in bad_val.stderr
    bad_ovf = run_cli(env1, ["--config", str(cfg1), "--trash-max-size", "99999999999T"])
    assert bad_ovf.returncode == 1 and "is too large" in bad_ovf.stderr
    bad_only_path = run_cli(env1, ["--config", str(cfg1), "--only-path", str(h1), "--trash-max-size", "1G"])
    assert bad_only_path.returncode == 1 and "--only-path applies only" in bad_only_path.stderr
    bad_env_only = run_cli(env1 | {"LINUX_CLEANER_ONLY_PATH": str(h1), "LINUX_CLEANER_TRASH_MAX_SIZE": "1G"},
                           ["--config", str(cfg1), "--dry-run"])
    assert bad_env_only.returncode == 1 and "--only-path applies only" in bad_env_only.stderr
    bad_env_sz = run_cli(env1 | {"LINUX_CLEANER_TRASH_MAX_SIZE": "bad"}, ["--config", str(cfg1), "--dry-run"])
    assert bad_env_sz.returncode == 1 and "--trash-max-size expects a size" in bad_env_sz.stderr

    # Symlinked quarantine base must record Retention failed: true and exit 1 under --trash-max-size.
    h3b = tmp / "h3b"
    s3b = tmp / "s3b"
    t3b = h3b / "tgt"
    t3b.mkdir(parents=True)
    (t3b / "f.bin").write_text("x", encoding="utf-8")
    (h3b / ".cache/linux-cleaner").mkdir(parents=True)
    sym_q_target = tmp / "sym_q_target"
    sym_q_target.mkdir()
    (h3b / ".cache/linux-cleaner/quarantine").symlink_to(sym_q_target)
    cfg3b = tmp / "c3b.conf"
    cfg3b.write_text(f"safe|T3b|{t3b}|t3b|0||\n", encoding="utf-8")
    r3b = run_cli(base_env(h3b, s3b), ["--config", str(cfg3b), "--clean", "--force", "--trash-max-size", "1K"])
    assert r3b.returncode == 1, r3b
    assert "Retention failed: true" in r3b.stdout, r3b.stdout
    assert "\nRetention failed: true" in (s3b / "linux-cleaner/last-report.txt").read_text(encoding="utf-8")

    # Turkish locale check when available.
    locales = subprocess.run(["locale", "-a"], capture_output=True, text=True).stdout
    if re.search(r"^tr_TR\.utf-?8$", locales, re.M | re.I):
        tr_res = run_cli(env1 | {"LC_ALL": "tr_TR.UTF-8"},
                         ["--config", str(cfg1), "--trash-max-size", "\u0661M", "--dry-run"])
        assert tr_res.returncode == 1 and "--trash-max-size expects a size" in tr_res.stderr

    # 4. --doctor awareness: valid LINUX_CLEANER_TRASH_MAX_SIZE satisfies quarantine retention without false WARN;
    # invalid or --only-path-combined values warn cleanly in env and monitor.env.
    h4 = tmp / "h4"
    s4 = tmp / "s4"
    (h4 / "bin").mkdir(parents=True)
    doc_env_dir = h4 / ".config/linux-cleaner"
    doc_env_dir.mkdir(parents=True)
    sc4 = h4 / "bin/systemctl"
    sc4.write_text(
        "#!/usr/bin/env bash\n"
        "if [[ \"${1:-}\" == \"--user\" && \"${2:-}\" == \"is-enabled\" ]]; then\n"
        "  case \"${3:-}\" in\n"
        "    linux-cleaner-clean.timer) echo enabled; exit 0 ;;\n"
        "    *) echo disabled; exit 1 ;;\n"
        "  esac\n"
        "fi\n"
        "exit 1\n",
        encoding="utf-8",
    )
    os.chmod(sc4, 0o755)
    env4 = base_env(h4, s4)
    env4["PATH"] = f"{h4 / 'bin'}:{env4['PATH']}"

    (doc_env_dir / "env").write_text("LINUX_CLEANER_TRASH=1\nLINUX_CLEANER_TRASH_MAX_SIZE=10G\n", encoding="utf-8")
    d4_ok = run_cli(env4, ["--config", str(cfg1), "--doctor", "--json"])
    assert d4_ok.returncode == 0, d4_ok
    j4_ok = json.loads(d4_ok.stdout)
    assert j4_ok["quarantine_retention"]["warn"] is False, j4_ok
    assert j4_ok["daily_timer_plan"]["status"] == "ok", j4_ok

    (doc_env_dir / "env").write_text("LINUX_CLEANER_TRASH=1\nLINUX_CLEANER_ONLY_PATH=/tmp\nLINUX_CLEANER_TRASH_MAX_SIZE=bad\n", encoding="utf-8")
    (doc_env_dir / "monitor.env").write_text("LINUX_CLEANER_ONLY_PATH=/tmp\nLINUX_CLEANER_TRASH_MAX_SIZE=5G\n", encoding="utf-8")
    d4_bad = run_cli(env4, ["--config", str(cfg1), "--doctor", "--json"])
    assert d4_bad.returncode == 0, d4_bad
    j4_bad = json.loads(d4_bad.stdout)
    assert j4_bad["quarantine_retention"]["warn"] is True, j4_bad
    assert set(j4_bad["daily_timer_plan"]["problems"]) == {"only-path with trash-max-size", "invalid trash-max-size"}, j4_bad
    assert j4_bad["monitor_env"]["status"] == "conflict", j4_bad

    # 5. Bash completion does not treat --trash-max-size values as filenames.
    comp_check = subprocess.run(
        ["bash", "-c", f'source "{bash_comp}"; compopt() {{ compopt_calls+=("$*"); }}; compopt_calls=(); COMP_WORDS=(cleaner --trash-max-size ""); COMP_CWORD=2; _cleaner; [[ " ${{compopt_calls[*]}} " != *"filenames"* && ${{#COMPREPLY[@]}} -eq 0 ]]'],
        capture_output=True, text=True, timeout=15
    )
    assert comp_check.returncode == 0, comp_check
finally:
    shutil.rmtree(tmp, ignore_errors=True)
TRASH_MAX_PY
then
  echo -e "${RED}FAIL: --trash-max-size retention check failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --trash-max-size and LINUX_CLEANER_TRASH_MAX_SIZE enforce quarantine size-budget retention, parity, and doctor diagnostics.${NC}"

echo -e "\n${BOLD}Test Case: LogMaxSizeRotation${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$SCRIPT_DIR/completions/cleaner.bash" <<'LOG_MAX_PY'
import os, pathlib, re, shutil, subprocess, sys, tempfile

cleaner, bash_comp = sys.argv[1:]
tmp = pathlib.Path(tempfile.mkdtemp(prefix="cleaner-lmax-"))
try:
    def base_env(home, state):
        env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
        env["HOME"] = str(home)
        env["XDG_STATE_HOME"] = str(state)
        env["NO_COLOR"] = "1"
        return env

    def run_cli(env, args):
        return subprocess.run(
            ["bash", cleaner] + args,
            env=env,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=30,
        )

    # 1. Rotation threshold (wc -c >= SIZE), multi-rollover replacement of .1 without .2, and active log growth bound.
    h1 = tmp / "h1"
    s1 = tmp / "s1"
    t1 = h1 / "cache1"
    t2 = h1 / "cache2"
    t1.mkdir(parents=True)
    t2.mkdir(parents=True)
    (t1 / "a.bin").write_text("a" * 32, encoding="utf-8")
    (t2 / "b.bin").write_text("b" * 32, encoding="utf-8")
    cfg1 = tmp / "c1.conf"
    cfg1.write_text(f"safe|T1|{t1}|t1|0||\nsafe|T2|{t2}|t2|0||\n", encoding="utf-8")
    env1 = base_env(h1, s1)
    log1 = h1 / "ops.log"
    log1.write_text("GEN0 " + ("x" * 300) + "\n", encoding="utf-8")

    r1 = run_cli(env1, ["--config", str(cfg1), "--clean", "--force", "--log", str(log1), "--log-max-size", "256"])
    assert r1.returncode == 0, r1
    assert (h1 / "ops.log.1").is_file()
    assert "GEN0" in (h1 / "ops.log.1").read_text(encoding="utf-8")
    cur1 = log1.read_text(encoding="utf-8")
    assert "GEN0" not in cur1 and cur1.count("mode=delete") == 2
    assert len(cur1.encode("utf-8")) < 512

    # Subsequent run exceeding threshold replaces .1 cleanly without creating .2.
    t1.mkdir(parents=True, exist_ok=True)
    (t1 / "c.bin").write_text("c" * 32, encoding="utf-8")
    log1_prev = log1.read_text(encoding="utf-8") + ("y" * 200) + "\n"
    log1.write_text(log1_prev, encoding="utf-8")
    r1b = run_cli(env1, ["--config", str(cfg1), "--clean", "--force", "--log", str(log1), "--log-max-size", "256"])
    assert r1b.returncode == 0, r1b
    assert not (h1 / "ops.log.2").exists()
    bak1 = (h1 / "ops.log.1").read_text(encoding="utf-8")
    assert "GEN0" not in bak1 and "y" * 200 in bak1

    # 2. Size 0 disables rotation even when log is huge; LINUX_CLEANER_LOG + LINUX_CLEANER_LOG_MAX_SIZE + CLI override.
    t1.mkdir(parents=True, exist_ok=True)
    (t1 / "d.bin").write_text("d" * 32, encoding="utf-8")
    log2 = h1 / ".cache/linux-cleaner/operations.log"
    log2.parent.mkdir(parents=True, exist_ok=True)
    log2.write_text("KEEP0 " + ("z" * 600) + "\n", encoding="utf-8")
    r2_zero = run_cli(
        env1 | {"LINUX_CLEANER_LOG": str(log2), "LINUX_CLEANER_LOG_MAX_SIZE": "0"},
        ["--config", str(cfg1), "--clean", "--force"],
    )
    assert r2_zero.returncode == 0, r2_zero
    assert not (h1 / ".cache/linux-cleaner/operations.log.1").exists()
    assert "KEEP0" in log2.read_text(encoding="utf-8")

    # CLI overrides bogus ambient LINUX_CLEANER_LOG_MAX_SIZE cleanly and rotates default LINUX_CLEANER_LOG target.
    t1.mkdir(parents=True, exist_ok=True)
    (t1 / "e.bin").write_text("e" * 32, encoding="utf-8")
    r2_ovr = run_cli(
        env1 | {"LINUX_CLEANER_LOG": str(log2), "LINUX_CLEANER_LOG_MAX_SIZE": "bogus"},
        ["--config", str(cfg1), "--clean", "--force", "--log-max-size", "128"],
    )
    assert r2_ovr.returncode == 0, r2_ovr
    assert (h1 / ".cache/linux-cleaner/operations.log.1").is_file()
    assert "KEEP0" in (h1 / ".cache/linux-cleaner/operations.log.1").read_text(encoding="utf-8")

    # 3. Rotation also works under --restore and --purge-sessions.
    h3 = tmp / "h3"
    s3 = tmp / "s3"
    t3 = h3 / "trash_tgt"
    t3.mkdir(parents=True)
    (t3 / "keep.txt").write_text("hello", encoding="utf-8")
    cfg3 = tmp / "c3.conf"
    cfg3.write_text(f"safe|Q|{t3}|q|0||\n", encoding="utf-8")
    env3 = base_env(h3, s3)
    log3 = h3 / "restore.log"
    assert run_cli(env3, ["--config", str(cfg3), "--clean", "--force", "--trash"]).returncode == 0
    log3.write_text("PRE_RESTORE " + ("r" * 300) + "\n", encoding="utf-8")
    rr = run_cli(env3, ["--restore", "latest", "--log", str(log3), "--log-max-size", "128"])
    assert rr.returncode == 0, rr
    assert (h3 / "restore.log.1").is_file() and "PRE_RESTORE" in (h3 / "restore.log.1").read_text(encoding="utf-8")
    assert "mode=restore" in log3.read_text(encoding="utf-8")

    t3.mkdir(parents=True, exist_ok=True)
    (t3 / "keep2.txt").write_text("world", encoding="utf-8")
    assert run_cli(env3, ["--config", str(cfg3), "--clean", "--force", "--trash"]).returncode == 0
    log3.write_text("PRE_PURGE " + ("p" * 300) + "\n", encoding="utf-8")
    rp = run_cli(env3, ["--purge-sessions", "latest", "--force", "--log", str(log3), "--log-max-size", "128"])
    assert rp.returncode == 0, rp
    assert "PRE_PURGE" in (h3 / "restore.log.1").read_text(encoding="utf-8")
    assert "mode=purge" in log3.read_text(encoding="utf-8")

    # 4. Symlink refusal on both active log and .1 backup target (including directory at .1), non-fatal warning.
    h4 = tmp / "h4"
    s4 = h4 / "state"
    t4 = h4 / "sym_tgt"
    t4.mkdir(parents=True)
    (t4 / "f.bin").write_text("x", encoding="utf-8")
    cfg4 = tmp / "c4.conf"
    cfg4.write_text(f"safe|S|{t4}|s|0||\n", encoding="utf-8")
    env4 = base_env(h4, s4)

    real_in_home = h4 / "real.log"
    real_in_home.write_text("ORIG " + ("s" * 300) + "\n", encoding="utf-8")
    sym_active = h4 / "active.log"
    sym_active.symlink_to(real_in_home)
    rs1 = run_cli(env4, ["--config", str(cfg4), "--clean", "--force", "--log", str(sym_active), "--log-max-size", "64"])
    assert rs1.returncode == 0, rs1
    assert "refusing to rotate symlinked log" in rs1.stderr
    assert sym_active.is_symlink() and not (h4 / "active.log.1").exists()
    assert "mode=delete" in real_in_home.read_text(encoding="utf-8")

    t4.mkdir(parents=True, exist_ok=True)
    (t4 / "f2.bin").write_text("y", encoding="utf-8")
    outside = tmp / "outside_sentinel.txt"
    outside.write_text("DO_NOT_OVERWRITE\n", encoding="utf-8")
    plain_log = h4 / "plain.log"
    plain_log.write_text("PLAIN " + ("q" * 300) + "\n", encoding="utf-8")
    (h4 / "plain.log.1").symlink_to(outside)
    rs2 = run_cli(env4, ["--config", str(cfg4), "--clean", "--force", "--log", str(plain_log), "--log-max-size", "64"])
    assert rs2.returncode == 0, rs2
    assert "refusing to rotate log to unsafe backup path" in rs2.stderr
    assert (h4 / "plain.log.1").is_symlink()
    assert outside.read_text(encoding="utf-8") == "DO_NOT_OVERWRITE\n"
    assert "mode=delete" in plain_log.read_text(encoding="utf-8")

    # Directory at <log>.1 must warn and stay intact; mode-0200 append-only log must emit zero stderr noise.
    t4.mkdir(parents=True, exist_ok=True)
    (t4 / "f3.bin").write_text("z", encoding="utf-8")
    dir_log = h4 / "dirlog.log"
    dir_log.write_text("DIRLOG " + ("d" * 300) + "\n", encoding="utf-8")
    (h4 / "dirlog.log.1/keep").mkdir(parents=True)
    (h4 / "dirlog.log.1/keep/item").write_text("KEEP\n", encoding="utf-8")
    rs3 = run_cli(env4, ["--config", str(cfg4), "--clean", "--force", "--log", str(dir_log), "--log-max-size", "64"])
    assert rs3.returncode == 0, rs3
    assert "refusing to rotate log to unsafe backup path" in rs3.stderr
    assert (h4 / "dirlog.log.1/keep/item").read_text(encoding="utf-8") == "KEEP\n"
    assert "mode=delete" in dir_log.read_text(encoding="utf-8")

    t4.mkdir(parents=True, exist_ok=True)
    (t4 / "f4.bin").write_text("w", encoding="utf-8")
    os.chmod(dir_log, 0o200)
    rs4 = run_cli(env4, ["--config", str(cfg4), "--clean", "--force", "--log", str(dir_log), "--log-max-size", "64"])
    os.chmod(dir_log, 0o600)
    assert rs4.returncode == 0, rs4
    assert rs4.stderr == "", f"unexpected stderr on 0200 append-only log: {rs4.stderr!r}"
    assert dir_log.read_text(encoding="utf-8").count("mode=delete") >= 2

    # A FIFO without a reader disables logging while cleanup completes.
    fifo = h4 / "fifo.log.1"
    os.mkfifo(fifo)
    t4.mkdir()
    (t4 / "item").write_text("clean me\n")
    rf = run_cli(env4, ["--config", str(cfg4), "--clean", "--force", "--log", str(fifo)])
    assert rf.returncode == 0 and "logging disabled" in rf.stderr, rf
    assert fifo.is_fifo() and not t4.exists()

    # Rotation must also preserve a FIFO at .1 and keep appending to the active log.
    active = h4 / "fifo.log"
    active.write_text("existing log\n")
    t4.mkdir()
    (t4 / "item").write_text("clean me\n")
    rf = run_cli(env4, ["--config", str(cfg4), "--clean", "--force", "--log", str(active), "--log-max-size", "1"])
    assert rf.returncode == 0 and "refusing to rotate log to unsafe backup path" in rf.stderr, rf
    assert fifo.is_fifo() and active.read_text().startswith("existing log\n") and "mode=delete" in active.read_text()

    # 5. Validation errors: missing/empty value, missing --log/LINUX_CLEANER_LOG, invalid size, overflow, tr_TR.UTF-8 digit.
    miss_sz = run_cli(env1, ["--config", str(cfg1), "--log", "--log-max-size"])
    assert miss_sz.returncode == 1 and "--log-max-size requires a size argument" in miss_sz.stderr, miss_sz
    empty_sz = run_cli(env1, ["--config", str(cfg1), "--log", "--log-max-size", ""])
    assert empty_sz.returncode == 1 and "--log-max-size requires a size argument" in empty_sz.stderr, empty_sz
    empty_ovr = run_cli(env1 | {"LINUX_CLEANER_LOG_MAX_SIZE": "1M"}, ["--config", str(cfg1), "--log", "--log-max-size", "", "--dry-run"])
    assert empty_ovr.returncode == 1 and "--log-max-size requires a size argument" in empty_ovr.stderr, empty_ovr
    no_log = run_cli(env1, ["--config", str(cfg1), "--log-max-size", "1M"])
    assert no_log.returncode == 1 and "--log-max-size requires --log" in no_log.stderr
    bad_env_only = run_cli(env1 | {"LINUX_CLEANER_LOG_MAX_SIZE": "1M"}, ["--config", str(cfg1), "--dry-run"])
    assert bad_env_only.returncode == 1 and "--log-max-size requires --log" in bad_env_only.stderr
    bad_sz = run_cli(env1, ["--config", str(cfg1), "--log", "--log-max-size", "bad"])
    assert bad_sz.returncode == 1 and "--log-max-size expects a size" in bad_sz.stderr
    ovf_sz = run_cli(env1, ["--config", str(cfg1), "--log", "--log-max-size", "99999999999T"])
    assert ovf_sz.returncode == 1 and "is too large" in ovf_sz.stderr

    locales = subprocess.run(["locale", "-a"], capture_output=True, text=True).stdout
    if re.search(r"^tr_TR\.utf-?8$", locales, re.M | re.I):
        tr_res = run_cli(env1 | {"LC_ALL": "tr_TR.UTF-8"},
                         ["--config", str(cfg1), "--log", "--log-max-size", "\u0661M", "--dry-run"])
        assert tr_res.returncode == 1 and "--log-max-size expects a size" in tr_res.stderr

    # 6. Bash completion does not treat --log-max-size values as filenames.
    comp_check = subprocess.run(
        ["bash", "-c", f'source "{bash_comp}"; compopt() {{ compopt_calls+=("$*"); }}; compopt_calls=(); COMP_WORDS=(cleaner --log-max-size ""); COMP_CWORD=2; _cleaner; [[ " ${{compopt_calls[*]}} " != *"filenames"* && ${{#COMPREPLY[@]}} -eq 0 ]]'],
        capture_output=True, text=True, timeout=15
    )
    assert comp_check.returncode == 0, comp_check
finally:
    shutil.rmtree(tmp, ignore_errors=True)
LOG_MAX_PY
then
  echo -e "${RED}FAIL: --log-max-size rotation check failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --log-max-size and LINUX_CLEANER_LOG_MAX_SIZE rotate logs safely under \$HOME, refuse symlinks, and pass parity.${NC}"

echo -e "\n${BOLD}Test Case: LogFormatNDJSON${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'LOG_FMT_PY'
import json, os, pathlib, re, shutil, subprocess, sys, tempfile

cleaner, test_env = sys.argv[1:]
tmp = pathlib.Path(tempfile.mkdtemp(dir=test_env, prefix="cleaner-lfmt-"))
iso_re = re.compile(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}$")
try:
    def base_env(home, state, extra_path=None):
        env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
        env["HOME"] = str(home)
        env["XDG_CONFIG_HOME"] = str(home / ".config")
        env["XDG_CACHE_HOME"] = str(home / ".cache")
        env["XDG_DATA_HOME"] = str(home / ".local/share")
        env["XDG_STATE_HOME"] = str(state)
        env["NO_COLOR"] = "1"
        if extra_path:
            env["PATH"] = f"{extra_path}:{env.get('PATH', '')}"
        return env

    def run_cli(env, args):
        return subprocess.run(
            ["bash", cleaner] + args,
            env=env,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=30,
        )

    def parse_ndjson(path):
        raw_lines = path.read_text(encoding="utf-8").splitlines()
        assert raw_lines, f"expected non-empty NDJSON log at {path}"
        objs = []
        for ln in raw_lines:
            obj = json.loads(ln)
            assert isinstance(obj, dict), obj
            assert iso_re.match(obj["timestamp"]), obj
            assert obj["ts"] == obj["timestamp"], obj
            for req in ("mode", "action", "outcome", "target", "id", "path", "bytes"):
                assert req in obj, (req, obj)
            objs.append(obj)
        return objs

    # 1. Default text and explicit --log-format text stay byte-identical (not JSON).
    h1 = tmp / "h1"
    s1 = tmp / "s1"
    f_def = h1 / "cache_def" / "a.txt"
    f_def.parent.mkdir(parents=True)
    f_def.write_text("hello", encoding="utf-8")
    cfg1 = tmp / "c1.conf"
    cfg1.write_text(f"safe|Default Cache|{f_def}|desc|0||\n", encoding="utf-8")
    env1 = base_env(h1, s1)
    log_def = h1 / "default.log"
    log_txt = h1 / "text.log"

    r_def = run_cli(env1, ["--config", str(cfg1), "--clean", "--force", "--log", str(log_def)])
    assert r_def.returncode == 0, r_def
    f_def.write_text("hello", encoding="utf-8")
    r_txt = run_cli(env1, ["--config", str(cfg1), "--clean", "--force", "--log", str(log_txt), "--log-format", "text"])
    assert r_txt.returncode == 0, r_txt
    def_line = log_def.read_text(encoding="utf-8").strip()
    txt_line = log_txt.read_text(encoding="utf-8").strip()
    assert def_line.split(" ", 1)[1] == f"mode=delete risk=safe target='Default Cache' path='{f_def}' outcome=success", def_line
    assert txt_line.split(" ", 1)[1] == def_line.split(" ", 1)[1], (def_line, txt_line)

    # 2. --log-format json escapes quotes, apostrophes, backslashes, tabs and produces accurate id/bytes under tr_TR.UTF-8.
    h2 = tmp / "h2"
    s2 = tmp / "s2"
    special_dir = h2 / "app's \"cache\" dir"
    special_dir.mkdir(parents=True)
    special_file = special_dir / "f.bin"
    special_file.write_text("hello", encoding="utf-8")
    special_name = 'I App\'s "Cache"\\Tab\tName'
    cfg2 = tmp / "c2.conf"
    cfg2.write_text(f"safe|{special_name}|{special_file}|desc|0||\n", encoding="utf-8")
    env2 = base_env(h2, s2)
    locales = subprocess.run(["locale", "-a"], capture_output=True, text=True).stdout
    if re.search(r"^tr_TR\.utf-?8$", locales, re.M | re.I):
        env2["LC_ALL"] = "tr_TR.UTF-8"
    log_j = h2 / "ops.jsonl"
    r_j = run_cli(env2, ["--config", str(cfg2), "--clean", "--force", "--log", str(log_j), "--log-format", "json"])
    assert r_j.returncode == 0, r_j
    objs2 = parse_ndjson(log_j)
    assert len(objs2) == 1, objs2
    o = objs2[0]
    assert o["mode"] == "delete" and o["action"] == "delete" and o["outcome"] == "success", o
    assert o["risk"] == "safe" and o["target"] == special_name and o["id"] == "i_app_s_cache_tab_name", o
    assert o["path"] == str(special_file) and o["bytes"] == 5, o

    # 3. Quarantine, restore, and purge all emit valid NDJSON through the same file.
    h3 = tmp / "h3"
    s3 = tmp / "s3"
    t3 = h3 / "q_target"
    t3.mkdir(parents=True)
    (t3 / "payload.txt").write_text("1234567", encoding="utf-8")
    cfg3 = tmp / "c3.conf"
    cfg3.write_text(f"safe|Quar Target|{t3}|desc|0||\n", encoding="utf-8")
    env3 = base_env(h3, s3)
    log3 = h3 / "lifecycle.jsonl"

    rq = run_cli(env3, ["--config", str(cfg3), "--clean", "--force", "--trash", "--log", str(log3), "--log-format", "json"])
    assert rq.returncode == 0, rq
    rr = run_cli(env3, ["--restore", "latest", "--log", str(log3), "--log-format", "json"])
    assert rr.returncode == 0, rr
    rq2 = run_cli(env3, ["--config", str(cfg3), "--clean", "--force", "--trash", "--log", str(log3), "--log-format", "json"])
    assert rq2.returncode == 0, rq2
    q_sessions = sorted((h3 / ".cache" / "linux-cleaner" / "quarantine").iterdir())
    assert len(q_sessions) == 1, q_sessions
    expected_purge_bytes = int(subprocess.check_output(["du", "-sb", "--", str(q_sessions[0])], text=True).split()[0])
    rp = run_cli(env3, ["--purge-sessions", "latest", "--force", "--log", str(log3), "--log-format", "json"])
    assert rp.returncode == 0, rp

    objs3 = parse_ndjson(log3)
    assert [x["mode"] for x in objs3] == ["quarantine", "restore", "quarantine", "purge"], objs3
    assert objs3[0]["target"] == "Quar Target" and objs3[0]["id"] == "quar_target" and objs3[0]["path"] == str(t3)
    assert isinstance(objs3[0]["bytes"], int) and objs3[0]["bytes"] >= 7 and objs3[0].get("session")
    assert objs3[1]["target"] is None and objs3[1]["id"] is None and objs3[1]["path"] == str(t3) and objs3[1]["bytes"] is None
    assert objs3[1]["outcome"] == "success" and objs3[1].get("session")
    assert objs3[3]["target"] is None and objs3[3]["id"] is None and objs3[3]["path"] is None
    assert isinstance(objs3[3]["bytes"], int) and objs3[3]["bytes"] == expected_purge_bytes and objs3[3]["bytes"] >= 7, objs3[3]
    assert objs3[3]["outcome"] == "success" and objs3[3].get("session") == q_sessions[0].name

    # Text log format keeps purge lines unchanged even though purge passes --bytes.
    t3.mkdir(parents=True, exist_ok=True)
    (t3 / "payload.txt").write_text("1234567", encoding="utf-8")
    rq3 = run_cli(env3, ["--config", str(cfg3), "--clean", "--force", "--trash"])
    assert rq3.returncode == 0, rq3
    q_sessions_txt = sorted((h3 / ".cache" / "linux-cleaner" / "quarantine").iterdir())
    assert len(q_sessions_txt) == 1, q_sessions_txt
    log3_txt = h3 / "purge_text.log"
    rp_txt = run_cli(env3, ["--purge-sessions", "latest", "--force", "--log", str(log3_txt), "--log-format", "text"])
    assert rp_txt.returncode == 0, rp_txt
    purge_txt_line = log3_txt.read_text(encoding="utf-8").strip()
    assert purge_txt_line.split(" ", 1)[1] == f"mode=purge session='{q_sessions_txt[0].name}' outcome=success", purge_txt_line

    # 4. Predefined action (success + failure), root-skip (non-root), and SIGTERM interruption emit valid NDJSON.
    h4 = tmp / "h4"
    s4 = tmp / "s4"
    bin4 = tmp / "bin4"
    uv_dir = h4 / "uv_cache"
    for d in (bin4, uv_dir):
        d.mkdir(parents=True)
    uv_stub = bin4 / "uv"
    uv_stub.write_text("#!/usr/bin/env bash\nexit 0\n", encoding="utf-8")
    os.chmod(uv_stub, 0o755)
    cfg4 = tmp / "c4.conf"
    cfg4.write_text(f"safe|UV Cache|{uv_dir}|uv|0||action:uv_cache_prune\n", encoding="utf-8")
    env4 = base_env(h4, s4, extra_path=bin4)
    log4 = h4 / "actions.jsonl"

    ra_ok = run_cli(env4, ["--config", str(cfg4), "--clean", "--force", "--log", str(log4), "--log-format", "json"])
    assert ra_ok.returncode == 0, ra_ok
    log4_txt = h4 / "actions_text.log"
    ra_ok_txt = run_cli(env4, ["--config", str(cfg4), "--clean", "--force", "--log", str(log4_txt), "--log-format", "text"])
    assert ra_ok_txt.returncode == 0, ra_ok_txt
    assert log4_txt.read_text(encoding="utf-8").splitlines()[0].split(" ", 1)[1] == (
        f"mode=action risk=safe target='UV Cache' path='{uv_dir}' action=action:uv_cache_prune outcome=success"
    ), log4_txt.read_text(encoding="utf-8")
    uv_stub.write_text("#!/usr/bin/env bash\nexit 1\n", encoding="utf-8")
    os.chmod(uv_stub, 0o755)
    ra_fail = run_cli(env4, ["--config", str(cfg4), "--clean", "--force", "--log", str(log4), "--log-format", "json"])
    assert ra_fail.returncode == 1, ra_fail
    objs4 = parse_ndjson(log4)
    assert len(objs4) == 2, objs4
    assert objs4[0]["mode"] == "action" and objs4[0]["action"] == "action:uv_cache_prune" and objs4[0]["outcome"] == "success"
    assert objs4[0]["target"] == "UV Cache" and objs4[0]["id"] == "uv_cache" and isinstance(objs4[0]["bytes"], int)
    assert objs4[1]["mode"] == "action" and objs4[1]["action"] == "action:uv_cache_prune" and objs4[1]["outcome"] == "failed"
    assert objs4[1]["bytes"] is None

    if os.geteuid() != 0:
        apt_stub = bin4 / "apt-get"
        apt_stub.write_text("#!/usr/bin/env bash\nexit 0\n", encoding="utf-8")
        os.chmod(apt_stub, 0o755)
        cfg_root = tmp / "c_root.conf"
        cfg_root.write_text("medium|APT Cache|/var/cache/apt/archives|apt|0||action:apt_clean\n", encoding="utf-8")
        log_root = h4 / "root_skip.jsonl"
        r_rs = run_cli(env4, ["--config", str(cfg_root), "--risk", "medium", "--no-sudo", "--clean", "--force", "--log", str(log_root), "--log-format", "json"])
        assert r_rs.returncode == 0, r_rs
        assert log_root.is_file(), r_rs
        rs_objs = parse_ndjson(log_root)
        assert any(
            x["mode"] == "action"
            and x["action"] == "action:apt_clean"
            and x["outcome"] == "skipped"
            and x.get("reason") == "requires-root"
            and x["id"] == "apt_cache"
            and x["bytes"] is None
            for x in rs_objs
        ), rs_objs

        # Root-skipped action:* targets log mode=action + action:* + reason=requires-root in both
        # JSON and text formats (even under --trash), while ordinary root-skipped targets keep
        # mode=delete or mode=quarantine unchanged.
        ord_root = h4 / "ord_needs_root"
        ord_q_root = h4 / "ord_policy_root"
        for d in (ord_root, ord_q_root):
            d.mkdir(parents=True)
            (d / "secret.txt").write_text("secret\n", encoding="utf-8")
            os.chmod(d, 0o000)
        try:
            apt_path = os.path.realpath("/var/cache/apt/archives")
            cfg_root_mix = tmp / "c_root_mix.conf"
            cfg_root_mix.write_text(
                "medium|APT Cache|/var/cache/apt/archives|apt|0||action:apt_clean\n"
                f"safe|Ordinary Root|{ord_root}|unreadable|0||\n"
                f"safe|Policy Root|{ord_q_root}|unreadable|0|||quarantine\n",
                encoding="utf-8",
            )
            for use_trash, ord_mode in ((False, "delete"), (True, "quarantine")):
                trash_args = ["--trash"] if use_trash else []
                suffix = "trash" if use_trash else "notrash"
                log_mix_j = h4 / f"root_mix_{suffix}.jsonl"
                r_mj = run_cli(
                    env4,
                    ["--config", str(cfg_root_mix), "--risk", "medium", "--no-sudo", "--clean", "--force", *trash_args, "--log", str(log_mix_j), "--log-format", "json"],
                )
                assert r_mj.returncode == 0, (suffix, r_mj)
                mix_objs = parse_ndjson(log_mix_j)
                by_id = {x["id"]: x for x in mix_objs}
                assert set(by_id) == {"apt_cache", "ordinary_root", "policy_root"}, (suffix, mix_objs)
                assert by_id["apt_cache"]["mode"] == "action" and by_id["apt_cache"]["action"] == "action:apt_clean", (suffix, by_id["apt_cache"])
                assert by_id["apt_cache"]["outcome"] == "skipped" and by_id["apt_cache"].get("reason") == "requires-root" and by_id["apt_cache"]["bytes"] is None, (suffix, by_id["apt_cache"])
                assert by_id["ordinary_root"]["mode"] == ord_mode and by_id["ordinary_root"]["action"] == ord_mode, (suffix, by_id["ordinary_root"])
                assert by_id["ordinary_root"]["outcome"] == "skipped" and by_id["ordinary_root"].get("reason") == "requires-root" and by_id["ordinary_root"]["bytes"] is None, (suffix, by_id["ordinary_root"])
                assert by_id["policy_root"]["mode"] == "quarantine" and by_id["policy_root"]["action"] == "quarantine", (suffix, by_id["policy_root"])
                assert by_id["policy_root"]["outcome"] == "skipped" and by_id["policy_root"].get("reason") == "requires-root" and by_id["policy_root"]["bytes"] is None, (suffix, by_id["policy_root"])

                log_mix_t = h4 / f"root_mix_{suffix}.log"
                r_mt = run_cli(
                    env4,
                    ["--config", str(cfg_root_mix), "--risk", "medium", "--no-sudo", "--clean", "--force", *trash_args, "--log", str(log_mix_t), "--log-format", "text"],
                )
                assert r_mt.returncode == 0, (suffix, r_mt)
                txt_bodies = [ln.split(" ", 1)[1] for ln in log_mix_t.read_text(encoding="utf-8").splitlines()]
                assert txt_bodies == [
                    f"mode=action risk=medium target='APT Cache' path='{apt_path}' action=action:apt_clean outcome=skipped reason=requires-root",
                    f"mode={ord_mode} risk=safe target='Ordinary Root' path='{ord_root}' outcome=skipped reason=requires-root",
                    f"mode=quarantine risk=safe target='Policy Root' path='{ord_q_root}' outcome=skipped reason=requires-root",
                ], (suffix, txt_bodies)
                assert "quarantine" not in txt_bodies[0], (suffix, txt_bodies[0])

            # Cleanup-loop root-skip (sudo succeeds during analysis, then fails before execution)
            # also logs mode=action and action:apt_clean with reason=requires-root even under --trash.
            bin_late = tmp / "bin_late_sudo"
            bin_late.mkdir(parents=True)
            apt_stub_late = bin_late / "apt-get"
            apt_stub_late.write_text("#!/usr/bin/env bash\nexit 0\n", encoding="utf-8")
            os.chmod(apt_stub_late, 0o755)
            late_sudo_stub = bin_late / "sudo"
            late_sudo_stub.write_text(
                "#!/usr/bin/env bash\n"
                "if [[ \"${1:-}\" == \"-n\" && \"${2:-}\" == \"true\" ]]; then\n"
                "  if [[ -f \"$LATE_SUDO_MARK\" ]]; then\n"
                "    exit 1\n"
                "  fi\n"
                "  : > \"$LATE_SUDO_MARK\"\n"
                "  exit 0\n"
                "fi\n"
                "[[ \"${1:-}\" == \"--\" ]] && shift\n"
                "exec \"$@\"\n",
                encoding="utf-8",
            )
            os.chmod(late_sudo_stub, 0o755)
            apt_late_dir = h4 / "apt_late_archives"
            apt_late_dir.mkdir(parents=True)
            (apt_late_dir / "pkg.deb").write_bytes(b"x" * 1024)
            cfg_late = tmp / "c_root_late.conf"
            cfg_late.write_text(f"medium|APT Late|{apt_late_dir}|apt|0||action:apt_clean\n", encoding="utf-8")
            env_late = base_env(h4, s4, extra_path=bin_late)
            for fmt, log_name in (("json", "root_late.jsonl"), ("text", "root_late.log")):
                mark = tmp / f"late_sudo_mark_{fmt}"
                mark.unlink(missing_ok=True)
                log_late = h4 / log_name
                r_late = run_cli(
                    env_late | {"LATE_SUDO_MARK": str(mark)},
                    ["--config", str(cfg_late), "--risk", "medium", "--clean", "--force", "--trash", "--log", str(log_late), "--log-format", fmt],
                )
                assert r_late.returncode == 0, (fmt, r_late)
                assert mark.is_file(), (fmt, r_late)
                if fmt == "json":
                    late_objs = parse_ndjson(log_late)
                    assert len(late_objs) == 1, late_objs
                    lo = late_objs[0]
                    assert lo["mode"] == "action" and lo["action"] == "action:apt_clean" and lo["outcome"] == "skipped", lo
                    assert lo.get("reason") == "requires-root" and lo["id"] == "apt_late" and lo["bytes"] is None, lo
                else:
                    late_lines = [ln.split(" ", 1)[1] for ln in log_late.read_text(encoding="utf-8").splitlines()]
                    assert late_lines == [
                        f"mode=action risk=medium target='APT Late' path='{apt_late_dir}' action=action:apt_clean outcome=skipped reason=requires-root"
                    ], late_lines
        finally:
            for d in (ord_root, ord_q_root):
                if d.exists():
                    os.chmod(d, 0o700)

    uv_stub.write_text("#!/usr/bin/env bash\nkill -TERM \"$PPID\"\nexit 0\n", encoding="utf-8")
    os.chmod(uv_stub, 0o755)
    log_sig = h4 / "sig.jsonl"
    r_sig = run_cli(env4, ["--config", str(cfg4), "--clean", "--force", "--log", str(log_sig), "--log-format", "json"])
    assert r_sig.returncode == 143, r_sig
    sig_objs = parse_ndjson(log_sig)
    assert any(x["mode"] == "run" and x["outcome"] == "interrupted" and x.get("signal") == "SIGTERM" and x["bytes"] is None for x in sig_objs), sig_objs

    # 5. LINUX_CLEANER_LOG_FORMAT env mirror, CLI override, and --log-max-size rotation with JSON.
    h5 = tmp / "h5"
    s5 = tmp / "s5"
    t5 = h5 / "rot_tgt"
    t5.mkdir(parents=True)
    (t5 / "a").write_text("abc", encoding="utf-8")
    cfg5 = tmp / "c5.conf"
    cfg5.write_text(f"safe|Rot Target|{t5}|desc|0||\n", encoding="utf-8")
    env5 = base_env(h5, s5)
    log5 = h5 / "rot.jsonl"
    r_env = run_cli(
        env5 | {"LINUX_CLEANER_LOG": str(log5), "LINUX_CLEANER_LOG_FORMAT": "json"},
        ["--config", str(cfg5), "--clean", "--force"],
    )
    assert r_env.returncode == 0, r_env
    assert len(parse_ndjson(log5)) == 1
    # Rotation with --log-max-size keeps both .1 and active log valid NDJSON; CLI overrides bogus env.
    t5.mkdir(parents=True, exist_ok=True)
    (t5 / "b").write_text("defg", encoding="utf-8")
    r_rot = run_cli(
        env5 | {"LINUX_CLEANER_LOG": str(log5), "LINUX_CLEANER_LOG_FORMAT": "bogus"},
        ["--config", str(cfg5), "--clean", "--force", "--log-format", "json", "--log-max-size", "64"],
    )
    assert r_rot.returncode == 0, r_rot
    assert (h5 / "rot.jsonl.1").is_file()
    assert len(parse_ndjson(h5 / "rot.jsonl.1")) == 1
    assert len(parse_ndjson(log5)) == 1
    # CLI --log-format text overrides LINUX_CLEANER_LOG_FORMAT=json.
    t5.mkdir(parents=True, exist_ok=True)
    (t5 / "c").write_text("hi", encoding="utf-8")
    log5_txt = h5 / "ovr_txt.log"
    r_ovr_txt = run_cli(
        env5 | {"LINUX_CLEANER_LOG_FORMAT": "json"},
        ["--config", str(cfg5), "--clean", "--force", "--log", str(log5_txt), "--log-format", "text"],
    )
    assert r_ovr_txt.returncode == 0, r_ovr_txt
    assert "mode=delete risk=safe target='Rot Target'" in log5_txt.read_text(encoding="utf-8")

    # 6. Validation errors all exit 1.
    for bad_args, bad_env, expected_err in [
        (["--config", str(cfg1), "--log", "--log-format"], {}, "--log-format requires a format argument"),
        (["--config", str(cfg1), "--log", "--log-format", ""], {}, "--log-format requires a format argument"),
        (["--config", str(cfg1), "--log", "--log-format", "--dry-run"], {}, "requires a value, got option"),
        (["--config", str(cfg1), "--dry-run", "--log-format", "json"], {}, "--log-format requires --log"),
        (["--config", str(cfg1), "--dry-run", "--log-format", "text"], {}, "--log-format requires --log"),
        (["--config", str(cfg1), "--dry-run"], {"LINUX_CLEANER_LOG_FORMAT": "json"}, "--log-format requires --log"),
        (["--config", str(cfg1), "--log", "--log-format", "bad", "--dry-run"], {}, "--log-format expects 'text' or 'json'"),
        (["--config", str(cfg1), "--log", "--log-format", "JSON", "--dry-run"], {}, "--log-format expects 'text' or 'json'"),
        (["--config", str(cfg1), "--log", "--log-format", "TEXT", "--dry-run"], {}, "--log-format expects 'text' or 'json'"),
        (["--config", str(cfg1), "--dry-run"], {"LINUX_CLEANER_LOG": str(h1 / "x.log"), "LINUX_CLEANER_LOG_FORMAT": "ndjson"}, "--log-format expects 'text' or 'json'"),
    ]:
        rb = run_cli(env1 | bad_env, bad_args)
        assert rb.returncode == 1 and expected_err in rb.stderr, (bad_args, bad_env, rb)
finally:
    shutil.rmtree(tmp, ignore_errors=True)
LOG_FMT_PY
then
  echo -e "${RED}FAIL: --log-format NDJSON audit log check failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --log-format text|json and LINUX_CLEANER_LOG_FORMAT emit valid NDJSON, preserve default text output, rotate cleanly, and validate inputs.${NC}"


# Privileged Restore Pins Both Parents: swap a user-owned parent for a symlink right before the
# privileged Python mover starts (after every shell pre-check), once on the destination side and
# once on the source (session) side. The mover opens both parent chains with O_NOFOLLOW, so it must
# refuse: the canary trees stay untouched and the payload and mapping stay in quarantine.
setup_mock_env
pp_uid=$(id -u)
pp_gid=$(id -g)
cat > "$TEST_ENV_DIR/pp_hook.sh" <<'PP_HOOK'
#!/usr/bin/env bash
if [[ "${1:-}" == "python3" && "$*" == *"# payload-move-noreplace"* && ! -e "$PP_SWAPPED" ]]; then
  : > "$PP_SWAPPED"
  mv -T -- "$PP_SWAP_DIR" "${PP_SWAP_DIR}.aside"
  ln -s -- "$PP_CANARY" "$PP_SWAP_DIR"
fi
PP_HOOK
chmod +x "$TEST_ENV_DIR/pp_hook.sh"
for pp_side in dest src; do
  pp_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-03-0${#pp_side}_00-00-00"
  pp_canary="$OUTSIDE_DIR/pp_canary_$pp_side"
  pp_parent="$MOCK_HOME/pp_parent_$pp_side"
  mkdir -p "$pp_session/0_PinPayload" "$pp_canary" "$pp_parent"
  printf 'pin-payload\n' > "$pp_session/0_PinPayload/item.txt"
  printf 'full|0_PinPayload|%s/target|true|%s|%s\n' "$pp_parent" "$pp_uid" "$pp_gid" > "$pp_session/quarantine.meta"
  if [[ "$pp_side" == dest ]]; then
    pp_swap_dir="$pp_parent"
  else
    # Source side: the canary holds a decoy with the payload's name; root must not move it.
    mkdir -p "$pp_canary/0_PinPayload"
    printf 'root-decoy\n' > "$pp_canary/0_PinPayload/item.txt"
    cp -p -- "$pp_session/quarantine.meta" "$pp_canary/quarantine.meta"
    pp_swap_dir="$pp_session"
  fi
  pp_swapped="$TEST_ENV_DIR/pp_swapped_$pp_side"
  rm -f "$pp_swapped"
  export MOCK_SUDO_BEFORE="$TEST_ENV_DIR/pp_hook.sh" PP_SWAPPED="$pp_swapped" \
    PP_SWAP_DIR="$pp_swap_dir" PP_CANARY="$pp_canary"
  pp_ok=true
  run_test_case "Privileged Restore Pins Both Parents ($pp_side)" 1 "pp_restore_$pp_side.log" \
    --restore "${pp_session##*/}" || pp_ok=false
  unset MOCK_SUDO_BEFORE PP_SWAPPED PP_SWAP_DIR PP_CANARY
  pp_real_session="$pp_session"
  [[ "$pp_side" == src ]] && pp_real_session="${pp_session}.aside"
  if [[ "$pp_ok" != true || ! -e "$pp_swapped" ]] \
     || [[ -e "$pp_canary/target" ]] \
     || ! grep -qx 'pin-payload' "$pp_real_session/0_PinPayload/item.txt" \
     || ! grep -q '^full|0_PinPayload|' "$pp_real_session/quarantine.meta" \
     || { [[ "$pp_side" == src ]] && ! grep -qx 'root-decoy' "$pp_canary/0_PinPayload/item.txt"; } \
     || { [[ "$pp_side" == src ]] && [[ -e "$pp_parent/target" ]]; } \
     || { [[ "$pp_side" == dest ]] && [[ -e "${pp_parent}.aside/target" ]]; }; then
    echo -e "${RED}FAIL: privileged restore followed a swapped $pp_side parent or lost the payload/mapping.${NC}"
    cat "$TEST_ENV_DIR/pp_restore_$pp_side.log" 2>/dev/null || true
    ls -la "$pp_canary" "$pp_parent" "${pp_parent}.aside" 2>/dev/null || true
    exit 1
  fi
done
echo -e "${GREEN}PASS: privileged restore refuses a symlink swapped in for the destination or source parent right before the mover runs.${NC}"
