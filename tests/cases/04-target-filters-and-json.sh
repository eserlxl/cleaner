# shellcheck shell=bash
# SPDX-License-Identifier: GPL-3.0-or-later
# shellcheck source=tests/lib/harness.sh
[[ -n "${CLEANER_TEST_HARNESS_LOADED:-}" ]] || source "$(dirname "${BASH_SOURCE[0]}")/../lib/harness.sh"
# --only-target: scoped cleanup by config target NAME (invent tier).
echo -e "\n${BOLD}Test Case: Only Target Dry Run Filter${NC}"
setup_mock_env
if run_test_case "Only Target Dry Run" 0 "only_target_dry.log" \
     --debug --config "$TEST_ENV_DIR/test_cleaner.conf" --only-target NPM --dry-run; then
  if grep -q "NPM Cache" "$TEST_ENV_DIR/only_target_dry.log" \
     && ! grep -q "Yarn Cache" "$TEST_ENV_DIR/only_target_dry.log"; then
    echo -e "${GREEN}PASS: --only-target NPM shows NPM Cache only.${NC}"
  else
    echo -e "${RED}FAIL: --only-target did not filter to NPM Cache only.${NC}"
    cat "$TEST_ENV_DIR/only_target_dry.log"
    exit 1
  fi
else
  exit 1
fi

if run_test_case "Only Target Comma List Dry Run" 0 "only_target_comma_dry.log" \
     --debug --config "$TEST_ENV_DIR/test_cleaner.conf" --only-target "NPM,Yarn" --dry-run; then
  if grep -q "NPM Cache" "$TEST_ENV_DIR/only_target_comma_dry.log" \
     && grep -q "Yarn Cache" "$TEST_ENV_DIR/only_target_comma_dry.log" \
     && ! grep -q "Gemini Temp" "$TEST_ENV_DIR/only_target_comma_dry.log" \
     && ! grep -q "Aurman Cache" "$TEST_ENV_DIR/only_target_comma_dry.log"; then
    echo -e "${GREEN}PASS: --only-target NPM,Yarn shows NPM Cache and Yarn Cache only.${NC}"
  else
    echo -e "${RED}FAIL: --only-target NPM,Yarn did not filter to NPM Cache and Yarn Cache only.${NC}"
    cat "$TEST_ENV_DIR/only_target_comma_dry.log"
    exit 1
  fi
else
  exit 1
fi

echo -e "\n${BOLD}Test Case: Only Target Comma List Env${NC}"
setup_mock_env
LINUX_CLEANER_ONLY_TARGET="NPM,Yarn" PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --debug --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run \
  < /dev/null > "$TEST_ENV_DIR/env_only_target_comma.log" 2>&1 || true
if grep -q "NPM Cache" "$TEST_ENV_DIR/env_only_target_comma.log" \
   && grep -q "Yarn Cache" "$TEST_ENV_DIR/env_only_target_comma.log" \
   && ! grep -q "Gemini Temp" "$TEST_ENV_DIR/env_only_target_comma.log" \
   && ! grep -q "Aurman Cache" "$TEST_ENV_DIR/env_only_target_comma.log"; then
  echo -e "${GREEN}PASS: LINUX_CLEANER_ONLY_TARGET=NPM,Yarn shows NPM Cache and Yarn Cache only.${NC}"
else
  echo -e "${RED}FAIL: LINUX_CLEANER_ONLY_TARGET=NPM,Yarn did not filter targets.${NC}"
  cat "$TEST_ENV_DIR/env_only_target_comma.log"
  exit 1
fi

if run_test_case "Only Target Empty Token Rejected" 1 "only_target_empty_token.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --only-target "NPM,," --dry-run; then
  if grep -q "empty pattern" "$TEST_ENV_DIR/only_target_empty_token.log"; then
    echo -e "${GREEN}PASS: --only-target with an empty token exits 1 and reports empty pattern.${NC}"
  else
    echo -e "${RED}FAIL: --only-target empty token did not report empty pattern.${NC}"
    cat "$TEST_ENV_DIR/only_target_empty_token.log"
    exit 1
  fi
else
  exit 1
fi

echo -e "\n${BOLD}Test Case: Only Target No Match${NC}"
if run_test_case "Only Target No Match" 1 "only_target_nomatch.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --only-target no_such_target_xyz --dry-run; then
  if grep -q "matches '--only-target no_such_target_xyz'" "$TEST_ENV_DIR/only_target_nomatch.log"; then
    echo -e "${GREEN}PASS: --only-target with no matching NAME exits 1.${NC}"
  else
    echo -e "${RED}FAIL: --only-target no-match did not report the empty match.${NC}"
    cat "$TEST_ENV_DIR/only_target_nomatch.log"
    exit 1
  fi
else
  exit 1
fi

echo -e "\n${BOLD}Test Case: Only Target Of A Wildcard Row With No Matches Exits 0${NC}"
if ! python3 - "$CLEANER_SH" <<'PY'; then
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

cleaner = sys.argv[1]
root = Path(tempfile.mkdtemp(prefix="test_only_target_zero_glob_"))
try:
    home = root / "home"
    home.mkdir()
    empty_opt = root / "opt_empty"
    empty_opt.mkdir()
    npm_dir = home / ".npm"
    npm_dir.mkdir()
    (npm_dir / "pkg.tgz").write_text("npm payload\n", encoding="utf-8")

    cfg = root / "zero_glob.conf"
    cfg.write_text(
        f"safe|NPM Cache|{npm_dir}|npm|0||\n"
        f"medium|C++ Build|{empty_opt}/**/build*|cxx builds|0||filter:cxx_build\n",
        encoding="utf-8",
    )

    state_dir = root / "state" / "linux-cleaner"
    state_dir.mkdir(parents=True)
    (state_dir / "last-report.txt").write_text(
        "Saved: 2026-01-01T00:00:00\n"
        "Result: cleaned=0 skipped=0 failed=1\n"
        "Failed target: C++ Build\n",
        encoding="utf-8",
    )

    env = {
        "HOME": str(home),
        "XDG_CONFIG_HOME": str(root / ".config"),
        "XDG_CACHE_HOME": str(root / ".cache"),
        "XDG_STATE_HOME": str(root / "state"),
        "PATH": os.environ["PATH"],
        "TMPDIR": os.environ.get("TMPDIR", "/tmp"),
        "NO_COLOR": "1",
    }

    def run_cmd(*args):
        return subprocess.run(
            [cleaner, "--config", str(cfg), *args],
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )

    r_dry = run_cmd("--dry-run", "--risk", "medium", "--only-target", "C++ Build")
    assert r_dry.returncode == 0, r_dry
    assert "No config target NAME matches" not in r_dry.stderr, r_dry.stderr

    r_dry_json = run_cmd("--dry-run", "--risk", "medium", "--only-target", "C++ Build", "--json")
    assert r_dry_json.returncode == 0, r_dry_json
    doc = json.loads(r_dry_json.stdout)
    assert doc["targets"] == [] and doc["total_reclaimable_bytes"] == 0 and doc["would_skip"] == "nothing_to_clean", doc

    r_exact = run_cmd("--dry-run", "--risk", "medium", "--only-target-exact", "C++ Build")
    assert r_exact.returncode == 0, r_exact

    r_excl = run_cmd("--dry-run", "--risk", "medium", "--exclude-target", "NPM")
    assert r_excl.returncode == 0, r_excl

    r_retry = run_cmd("--dry-run", "--risk", "medium", "--retry-failed")
    assert r_retry.returncode == 0, r_retry

    r_list = run_cmd("--list-targets", "--only-target", "C++ Build")
    assert r_list.returncode == 0, r_list

    r_list_json = run_cmd("--list-targets", "--only-target", "C++ Build", "--json")
    assert r_list_json.returncode == 0, r_list_json
    assert json.loads(r_list_json.stdout)["targets"] == [], r_list_json.stdout

    r_clean = run_cmd("--clean", "--force", "--risk", "medium", "--only-target", "C++ Build")
    assert r_clean.returncode == 0, r_clean
    assert (npm_dir / "pkg.tgz").exists(), "unselected NPM Cache must remain untouched"

    r_bad = run_cmd("--dry-run", "--only-target", "No Such Target")
    assert r_bad.returncode == 1 and "No config target NAME matches '--only-target No Such Target'" in r_bad.stderr, r_bad
finally:
    shutil.rmtree(root, ignore_errors=True)
PY
  echo -e "${RED}FAIL: zero-match wildcard --only-target checks failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --only-target on a zero-match wildcard/filter row exits 0 while unknown NAMEs still fail.${NC}"

echo -e "\n${BOLD}Test Case: Zero-Match Expandable Row With Selection Filters${NC}"
if ! python3 - "$CLEANER_SH" <<'PY'; then
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

cleaner = sys.argv[1]
root = Path(tempfile.mkdtemp(prefix="test_zero_expandable_filters_"))
try:
    home = root / "home"
    home.mkdir()
    empty_opt = root / "opt_empty"
    empty_opt.mkdir()
    other_dir = root / "unrelated_tmp"
    other_dir.mkdir()
    non_build = root / "lit_non_build"
    non_build.mkdir()
    (non_build / "readme.txt").write_text("not a build dir\n", encoding="utf-8")
    npm_dir = home / ".npm"
    npm_dir.mkdir()
    (npm_dir / "pkg.tgz").write_text("npm payload\n", encoding="utf-8")

    cfg = root / "zero_filters.conf"
    cfg.write_text(
        f"safe|NPM Cache|{npm_dir}|npm|0||\n"
        f"safe|C++ Build Dirs|{empty_opt}/**/build*|cxx builds|14||filter:cxx_build\n"
        f"safe|Literal C++ Build|{non_build}|literal cxx build|14||filter:cxx_build\n",
        encoding="utf-8",
    )

    env = {
        "HOME": str(home),
        "XDG_CONFIG_HOME": str(root / ".config"),
        "XDG_CACHE_HOME": str(root / ".cache"),
        "XDG_STATE_HOME": str(root / "state"),
        "PATH": os.environ["PATH"],
        "TMPDIR": os.environ.get("TMPDIR", "/tmp"),
        "NO_COLOR": "1",
    }

    def run_cmd(*args):
        return subprocess.run(
            [cleaner, "--config", str(cfg), *args],
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )

    for label, extra in (
        ("skip-actions", ["--skip-actions"]),
        ("min-age", ["--min-age", "30"]),
        ("exclude-path-unrelated", ["--exclude-path", str(other_dir)]),
        ("combined", ["--skip-actions", "--min-age", "30", "--exclude-path", str(other_dir)]),
    ):
        r = run_cmd("--only-target-exact", "C++ Build Dirs", *extra, "--dry-run", "--json")
        assert r.returncode == 0, (label, r)
        doc = json.loads(r.stdout)
        assert doc["targets"] == [] and doc["would_skip"] == "nothing_to_clean", (label, doc)

    # Excluding the wildcard's own literal prefix still fails selection.
    r_excl_self = run_cmd("--only-target-exact", "C++ Build Dirs", "--exclude-path", str(empty_opt), "--dry-run")
    assert r_excl_self.returncode == 1 and "--exclude-path" in r_excl_self.stderr, r_excl_self

    r_excl_combo = run_cmd("--only-target-exact", "C++ Build Dirs", "--exclude-path", str(empty_opt), "--skip-actions", "--dry-run")
    assert r_excl_combo.returncode == 1 and "--exclude-path" in r_excl_combo.stderr, r_excl_combo

    # --only-path stays unchanged (requires an existing matching target).
    r_only_path = run_cmd("--only-target-exact", "C++ Build Dirs", "--only-path", str(other_dir), "--dry-run")
    assert r_only_path.returncode == 1 and "--only-path" in r_only_path.stderr, r_only_path

    # --list-targets honors the same rules for --skip-actions and --exclude-path.
    for extra in (["--skip-actions"], ["--exclude-path", str(other_dir)]):
        r_lt = run_cmd("--only-target-exact", "C++ Build Dirs", *extra, "--list-targets", "--json")
        assert r_lt.returncode == 0 and json.loads(r_lt.stdout)["targets"] == [], (extra, r_lt)
    r_lt_excl = run_cmd("--only-target-exact", "C++ Build Dirs", "--exclude-path", str(empty_opt), "--list-targets")
    assert r_lt_excl.returncode == 1 and "--exclude-path" in r_lt_excl.stderr, r_lt_excl

    # Literal filter:cxx_build row dropped by the filter behaves the same way.
    r_lit_ok = run_cmd(
        "--only-target-exact", "Literal C++ Build",
        "--skip-actions", "--min-age", "30", "--exclude-path", str(other_dir),
        "--dry-run", "--json",
    )
    assert r_lit_ok.returncode == 0 and json.loads(r_lit_ok.stdout)["targets"] == [], r_lit_ok
    r_lit_excl = run_cmd("--only-target-exact", "Literal C++ Build", "--exclude-path", str(non_build), "--dry-run")
    assert r_lit_excl.returncode == 1 and "--exclude-path" in r_lit_excl.stderr, r_lit_excl
finally:
    shutil.rmtree(root, ignore_errors=True)
PY
  echo -e "${RED}FAIL: zero-match expandable row selection filter checks failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: zero-match expandable rows honor --skip-actions, --min-age, and --exclude-path while failing when excluded.${NC}"

echo -e "\n${BOLD}Test Case: Exclude Path Removing Every Match Of A Wildcard Row Exits 1${NC}"
if ! python3 - "$CLEANER_SH" <<'PY'; then
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

cleaner = sys.argv[1]
root = Path(tempfile.mkdtemp(prefix="test_exclude_all_wildcard_matches_"))
try:
    home = root / "home"
    app_build = home / "src" / "app" / "build"
    app_build.mkdir(parents=True)
    (app_build / "obj.o").write_text("build artifact\n", encoding="utf-8")

    cxx_build = home / "cxx" / "app" / "build"
    cxx_build.mkdir(parents=True)
    (cxx_build / "CMakeCache.txt").write_text("CMAKE_BUILD_TYPE:STRING=Release\n", encoding="utf-8")

    cfg = root / "matched_wildcard.conf"
    cfg.write_text(f"safe|Builds|{home}/src/*/build|desc|0||\n", encoding="utf-8")

    cfg_cxx = root / "matched_cxx.conf"
    cfg_cxx.write_text(f"safe|C++ Builds|{home}/cxx/*/build|cxx|0||filter:cxx_build\n", encoding="utf-8")

    env = {
        "HOME": str(home),
        "XDG_CONFIG_HOME": str(root / ".config"),
        "XDG_CACHE_HOME": str(root / ".cache"),
        "XDG_STATE_HOME": str(root / "state"),
        "PATH": os.environ["PATH"],
        "TMPDIR": os.environ.get("TMPDIR", "/tmp"),
        "NO_COLOR": "1",
    }

    def run_cmd(conf, *args):
        return subprocess.run(
            [cleaner, "--config", str(conf), *args],
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )

    for label, extra in (
        ("dry-run", ["--dry-run"]),
        ("dry-run-json", ["--dry-run", "--json"]),
        ("dry-run-combo", ["--skip-actions", "--min-age", "0", "--dry-run"]),
        ("list-targets", ["--list-targets"]),
        ("list-targets-json", ["--list-targets", "--json"]),
    ):
        r = run_cmd(cfg, "--exclude-path", str(home / "src" / "app"), *extra)
        assert r.returncode == 1 and "--exclude-path" in r.stderr and "left no config targets to process" in r.stderr, (label, r)

    for label, extra in (
        ("cxx-dry-run", ["--dry-run"]),
        ("cxx-list-targets", ["--list-targets"]),
        ("cxx-list-targets-json", ["--list-targets", "--json"]),
    ):
        r_cxx = run_cmd(cfg_cxx, "--exclude-path", str(home / "cxx" / "app"), *extra)
        assert r_cxx.returncode == 1 and "--exclude-path" in r_cxx.stderr and "left no config targets to process" in r_cxx.stderr, (label, r_cxx)

    # Adding a second match outside --exclude-path keeps only that match.
    other_build = home / "src" / "other" / "build"
    other_build.mkdir(parents=True)
    (other_build / "obj.o").write_text("other artifact\n", encoding="utf-8")

    r_keep_dry = run_cmd(cfg, "--exclude-path", str(home / "src" / "app"), "--dry-run", "--json")
    assert r_keep_dry.returncode == 0, r_keep_dry
    dry_doc = json.loads(r_keep_dry.stdout)
    assert [t["path"] for t in dry_doc["targets"]] == [str(other_build.resolve())], dry_doc

    r_keep_lt = run_cmd(cfg, "--exclude-path", str(home / "src" / "app"), "--list-targets", "--json")
    assert r_keep_lt.returncode == 0, r_keep_lt
    lt_doc = json.loads(r_keep_lt.stdout)
    assert [t["path"] for t in lt_doc["targets"]] == [str(other_build)], lt_doc
finally:
    shutil.rmtree(root, ignore_errors=True)
PY
  echo -e "${RED}FAIL: --exclude-path removing every match of a wildcard row did not fail selection.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --exclude-path removing every match of a wildcard row exits 1 across dry-run and list-targets.${NC}"

echo -e "\n${BOLD}Test Case: Only Path With Exclude Path Ignores Out-Of-Scope Zero-Match Rows${NC}"
if ! python3 - "$CLEANER_SH" <<'PY'; then
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

cleaner = sys.argv[1]
root = Path(tempfile.mkdtemp(prefix="test_only_path_exclude_zero_match_"))
try:
    home = root / "home"
    npm_dir = home / ".npm"
    cacache = npm_dir / "_cacache"
    cacache.mkdir(parents=True)
    (cacache / "entry.tgz").write_text("npm payload\n", encoding="utf-8")

    empty_opt = root / "opt_empty"
    empty_opt.mkdir()
    lit_non_build = root / "lit_non_build"
    lit_non_build.mkdir()
    (lit_non_build / "readme.txt").write_text("not a build dir\n", encoding="utf-8")
    unrelated = root / "unrelated"
    unrelated.mkdir()

    cfg = root / "only_exclude.conf"
    cfg.write_text(
        f"safe|NPM Cache|{npm_dir}|npm|0||\n"
        f"medium|C++ Build|{empty_opt}/**/build*|cxx builds|14||filter:cxx_build\n"
        f"safe|Literal C++ Build|{lit_non_build}|literal cxx build|14||filter:cxx_build\n",
        encoding="utf-8",
    )

    env = {
        "HOME": str(home),
        "XDG_CONFIG_HOME": str(root / ".config"),
        "XDG_CACHE_HOME": str(root / ".cache"),
        "XDG_STATE_HOME": str(root / "state"),
        "PATH": os.environ["PATH"],
        "TMPDIR": os.environ.get("TMPDIR", "/tmp"),
        "NO_COLOR": "1",
    }

    def run_cmd(*args):
        return subprocess.run(
            [cleaner, "--config", str(cfg), *args],
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )

    for label, extra in (
        ("dry-run", ["--dry-run"]),
        ("dry-run-json", ["--dry-run", "--json"]),
        ("dry-run-medium", ["--dry-run", "--risk", "medium"]),
        ("dry-run-combo", ["--dry-run", "--skip-actions", "--min-age", "30"]),
        ("list-targets", ["--list-targets"]),
        ("list-targets-json", ["--list-targets", "--json"]),
    ):
        r = run_cmd("--only-path", str(npm_dir), "--exclude-path", str(cacache), *extra)
        assert r.returncode == 1 and "--exclude-path" in r.stderr and "left no config targets to process" in r.stderr, (label, r)

    # An unrelated --exclude-path keeps the in-scope NPM Cache target.
    r_ok_dry = run_cmd("--only-path", str(npm_dir), "--exclude-path", str(unrelated), "--dry-run", "--json")
    assert r_ok_dry.returncode == 0, r_ok_dry
    dry_doc = json.loads(r_ok_dry.stdout)
    assert [t["name"] for t in dry_doc["targets"]] == ["NPM Cache"], dry_doc

    r_ok_lt = run_cmd("--only-path", str(npm_dir), "--exclude-path", str(unrelated), "--list-targets", "--json")
    assert r_ok_lt.returncode == 0, r_ok_lt
    lt_doc = json.loads(r_ok_lt.stdout)
    assert [t["name"] for t in lt_doc["targets"]] == ["NPM Cache"], lt_doc
finally:
    shutil.rmtree(root, ignore_errors=True)
PY
  echo -e "${RED}FAIL: --only-path with --exclude-path let out-of-scope zero-match rows pass selection.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --only-path with --exclude-path ignores out-of-scope zero-match expandable rows.${NC}"

echo -e "\n${BOLD}Test Case: Only Target With Restore Rejected${NC}"
if run_test_case "Only Target With Restore Rejected" 1 "only_target_norestore.log" \
     --restore latest --only-target NPM; then
  if grep -q "only-target applies only to cleanup" "$TEST_ENV_DIR/only_target_norestore.log"; then
    echo -e "${GREEN}PASS: --only-target with --restore is rejected.${NC}"
  else
    echo -e "${RED}FAIL: --only-target with --restore was not rejected.${NC}"
    cat "$TEST_ENV_DIR/only_target_norestore.log"
    exit 1
  fi
else
  exit 1
fi

if ! run_test_case "Only Target With List Targets" 0 "only_target_list.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --only-target NPM --list-targets \
   || ! grep -q $'NPM Cache\tsafe\t' "$TEST_ENV_DIR/only_target_list.log"; then
  echo -e "${RED}FAIL: --only-target did not filter configured inventory.${NC}"
  exit 1
fi

echo -e "\n${BOLD}Test Case: Only Target Missing Pattern Argument${NC}"
if run_test_case "Only Target Missing Pattern" 1 "only_target_noarg.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --only-target; then
  if grep -q "only-target requires a pattern argument" "$TEST_ENV_DIR/only_target_noarg.log"; then
    echo -e "${GREEN}PASS: bare --only-target is rejected with a clear error.${NC}"
  else
    echo -e "${RED}FAIL: missing --only-target pattern was not rejected cleanly.${NC}"
    cat "$TEST_ENV_DIR/only_target_noarg.log"
    exit 1
  fi
else
  exit 1
fi

echo -e "\n${BOLD}Test Case: Only Target With List Sessions Rejected${NC}"
if run_test_case "Only Target With List Sessions Rejected" 1 "only_target_nolistsess.log" \
     --list-sessions --only-target NPM; then
  if grep -q "only-target applies only to cleanup" "$TEST_ENV_DIR/only_target_nolistsess.log"; then
    echo -e "${GREEN}PASS: --only-target with --list-sessions is rejected.${NC}"
  else
    echo -e "${RED}FAIL: --only-target with --list-sessions was not rejected.${NC}"
    cat "$TEST_ENV_DIR/only_target_nolistsess.log"
    exit 1
  fi
else
  exit 1
fi

echo -e "\n${BOLD}Test Case: Only Target With Purge Sessions Rejected${NC}"
if run_test_case "Only Target With Purge Rejected" 1 "only_target_nopurge.log" \
     --purge-sessions all --only-target NPM; then
  if grep -q "only-target applies only to cleanup" "$TEST_ENV_DIR/only_target_nopurge.log"; then
    echo -e "${GREEN}PASS: --only-target with --purge-sessions is rejected.${NC}"
  else
    echo -e "${RED}FAIL: --only-target with --purge-sessions was not rejected.${NC}"
    cat "$TEST_ENV_DIR/only_target_nopurge.log"
    exit 1
  fi
else
  exit 1
fi

# --exclude-target: skip matching NAMEs (inverse of --only-target).
echo -e "\n${BOLD}Test Case: Exclude Target Dry Run Filter${NC}"
if run_test_case "Exclude Target Dry Run" 0 "exclude_target_dry.log" \
     --debug --config "$TEST_ENV_DIR/test_cleaner.conf" --exclude-target NPM --dry-run; then
  if ! grep -q "NPM Cache" "$TEST_ENV_DIR/exclude_target_dry.log" \
     && grep -q "Gemini Temp" "$TEST_ENV_DIR/exclude_target_dry.log"; then
    echo -e "${GREEN}PASS: --exclude-target NPM skips NPM Cache and keeps Gemini Temp.${NC}"
  else
    echo -e "${RED}FAIL: --exclude-target did not skip NPM Cache as expected.${NC}"
    cat "$TEST_ENV_DIR/exclude_target_dry.log"
    exit 1
  fi
else
  exit 1
fi

if run_test_case "Exclude Target Comma List Dry Run" 0 "exclude_target_comma_dry.log" \
     --debug --config "$TEST_ENV_DIR/test_cleaner.conf" --exclude-target "NPM,Yarn" --dry-run; then
  if ! grep -q "NPM Cache" "$TEST_ENV_DIR/exclude_target_comma_dry.log" \
     && ! grep -q "Yarn Cache" "$TEST_ENV_DIR/exclude_target_comma_dry.log" \
     && grep -q "Gemini Temp" "$TEST_ENV_DIR/exclude_target_comma_dry.log"; then
    echo -e "${GREEN}PASS: --exclude-target NPM,Yarn skips NPM Cache and Yarn Cache and keeps Gemini Temp.${NC}"
  else
    echo -e "${RED}FAIL: --exclude-target NPM,Yarn did not skip both targets as expected.${NC}"
    cat "$TEST_ENV_DIR/exclude_target_comma_dry.log"
    exit 1
  fi
else
  exit 1
fi

echo -e "\n${BOLD}Test Case: Exclude Target Leaves Nothing${NC}"
if run_test_case "Exclude Target Leaves Nothing" 1 "exclude_target_all.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --only-target NPM --exclude-target NPM --dry-run; then
  if grep -q "left no config targets to process" "$TEST_ENV_DIR/exclude_target_all.log"; then
    echo -e "${GREEN}PASS: --exclude-target with --only-target leaving nothing exits 1.${NC}"
  else
    echo -e "${RED}FAIL: combined only/exclude empty set did not error clearly.${NC}"
    cat "$TEST_ENV_DIR/exclude_target_all.log"
    exit 1
  fi
else
  exit 1
fi

echo -e "\n${BOLD}Test Case: Exclude Target With Restore Rejected${NC}"
if run_test_case "Exclude Target With Restore Rejected" 1 "exclude_target_norestore.log" \
     --restore latest --exclude-target NPM; then
  if grep -q "exclude-target applies only to cleanup" "$TEST_ENV_DIR/exclude_target_norestore.log"; then
    echo -e "${GREEN}PASS: --exclude-target with --restore is rejected.${NC}"
  else
    echo -e "${RED}FAIL: --exclude-target with --restore was not rejected.${NC}"
    cat "$TEST_ENV_DIR/exclude_target_norestore.log"
    exit 1
  fi
else
  exit 1
fi

if ! run_test_case "Exclude Target With List Targets" 0 "exclude_target_list.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --exclude-target NPM --list-targets \
   || grep -q $'NPM Cache\tsafe\t' "$TEST_ENV_DIR/exclude_target_list.log"; then
  echo -e "${RED}FAIL: --exclude-target did not filter configured inventory.${NC}"
  exit 1
fi

echo -e "\n${BOLD}Test Case: LINUX_CLEANER_EXCLUDE_TARGET Env${NC}"
setup_mock_env
LINUX_CLEANER_EXCLUDE_TARGET=NPM PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --debug --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run \
  < /dev/null > "$TEST_ENV_DIR/env_exclude_target.log" 2>&1 || true
if ! grep -q "NPM Cache" "$TEST_ENV_DIR/env_exclude_target.log" \
   && grep -q "Gemini Temp" "$TEST_ENV_DIR/env_exclude_target.log"; then
  echo -e "${GREEN}PASS: LINUX_CLEANER_EXCLUDE_TARGET skips NPM Cache.${NC}"
else
  echo -e "${RED}FAIL: LINUX_CLEANER_EXCLUDE_TARGET did not filter targets.${NC}"
  cat "$TEST_ENV_DIR/env_exclude_target.log"
  exit 1
fi

# --min-reclaim / LINUX_CLEANER_MIN_RECLAIM: skip cleanup when planned reclaim is below threshold.
setup_mock_env
if run_test_case "Min Reclaim Above Total Skips" 0 "min_reclaim_skip.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --clean --force --min-reclaim 1T; then
  if grep -q "is below --min-reclaim 1T; nothing was cleaned." "$TEST_ENV_DIR/min_reclaim_skip.log" \
     && [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
    echo -e "${GREEN}PASS: --min-reclaim 1T skips cleanup and keeps files intact.${NC}"
  else
    echo -e "${RED}FAIL: --min-reclaim 1T did not skip cleanup or deleted files.${NC}"
    cat "$TEST_ENV_DIR/min_reclaim_skip.log"
    exit 1
  fi
else
  exit 1
fi

# A dry-run that found something names the command that applies the plan.
setup_mock_env
cat > "$TEST_ENV_DIR/next_hint_empty.conf" <<'NEXTHINT'
safe|Absent Target|$HOME/.cache/no_such_dir_for_hint|Missing target|0||
NEXTHINT
if run_test_case "Dry Run Next Step Hint" 0 "next_hint.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run \
   && grep -qF "Next: run 'cleaner --clean' to apply this plan" "$TEST_ENV_DIR/next_hint.log" \
   && run_test_case "Dry Run Next Step Hint Quiet" 0 "next_hint_quiet.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run --quiet \
   && ! grep -qF "Next: run" "$TEST_ENV_DIR/next_hint_quiet.log" \
   && run_test_case "Dry Run Next Step Hint Nothing To Clean" 0 "next_hint_empty.log" \
     --config "$TEST_ENV_DIR/next_hint_empty.conf" --dry-run \
   && ! grep -qF "Next: run" "$TEST_ENV_DIR/next_hint_empty.log"; then
  echo -e "${GREEN}PASS: a dry-run with something to clean names the apply command; --quiet and empty plans do not.${NC}"
else
  echo -e "${RED}FAIL: dry-run next-step hint did not match the plan or --quiet.${NC}"
  cat "$TEST_ENV_DIR/next_hint.log" "$TEST_ENV_DIR/next_hint_quiet.log" "$TEST_ENV_DIR/next_hint_empty.log" 2>/dev/null || true
  exit 1
fi

# The Next: command repeats the preview's config, risk, filters and age, so re-running it
# as a dry run plans exactly the previewed targets. Each option changes this plan when
# dropped. The spaced paths and the backslash in the exclude glob (still matching *.log)
# prove the printf %q quoting round-trips through the printed line.
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/space dir" "$MOCK_HOME/.cache/skip dir"
printf 'spaced\n' > "$MOCK_HOME/.cache/space dir/old.txt"
printf 'log\n' > "$MOCK_HOME/.cache/space dir/old.log"
touch -d '10 days ago' "$MOCK_HOME/.cache/space dir/old.txt" "$MOCK_HOME/.cache/space dir/old.log"
printf 'skip\n' > "$MOCK_HOME/.cache/skip dir/file.txt"
cat > "$TEST_ENV_DIR/next carry.conf" <<'NEXTCARRY'
safe|NPM Cache|$HOME/.npm/_cacache|Outside --only-path|0||
safe|Aurman Cache|$HOME/.cache/aurman|Too new for --min-age|0||
safe|Skip Spaced|$HOME/.cache/skip dir|Under --exclude-path|0||
medium|Medium Risk Target|$HOME/.cache/medium_test|Dropped by --exclude-target|0||
medium|Spaced Medium|$HOME/.cache/space dir|Needs --risk medium|0||
NEXTCARRY
next_carry_ok=false
if run_test_case "Dry Run Next Carries Filters" 0 "next_carry.log" \
     --config "$TEST_ENV_DIR/next carry.conf" --risk medium --exclude-target 'Medium Risk Target' \
     --only-path "$MOCK_HOME/.cache" --exclude-path "$MOCK_HOME/.cache/skip dir" \
     --exclude '*.lo\g' --min-age 1 --dry-run \
   && grep -qF "Next: run 'cleaner --clean' to apply this plan, repeating this preview's options (add --trash to quarantine instead of deleting):" "$TEST_ENV_DIR/next_carry.log"; then
  next_carry_line=$(grep -A1 -F "Next: run" "$TEST_ENV_DIR/next_carry.log" | tail -n 1)
  next_carry_argv=()
  eval "next_carry_argv=($next_carry_line)"
  if [[ "${next_carry_argv[0]:-}" == cleaner && "${next_carry_argv[1]:-}" == --clean ]] \
     && grep -qxF '*.lo\g' < <(printf '%s\n' "${next_carry_argv[@]}") \
     && grep -qxF "$TEST_ENV_DIR/next carry.conf" < <(printf '%s\n' "${next_carry_argv[@]}") \
     && run_test_case "Dry Run Next Carries Filters Replay" 0 "next_carry_replay.log" \
       "${next_carry_argv[@]:1}" --dry-run \
     && sed -n '/^Plan: /,/^$/p' "$TEST_ENV_DIR/next_carry.log" > "$TEST_ENV_DIR/next_carry.plan" \
     && sed -n '/^Plan: /,/^$/p' "$TEST_ENV_DIR/next_carry_replay.log" > "$TEST_ENV_DIR/next_carry_replay.plan" \
     && grep -qF "Targets: found=1 clean/missing=1 " "$TEST_ENV_DIR/next_carry.plan" \
     && grep -qF "  7 B medium Spaced Medium $MOCK_HOME/.cache/space dir (files > 1 days)" "$TEST_ENV_DIR/next_carry.plan" \
     && cmp -s "$TEST_ENV_DIR/next_carry.plan" "$TEST_ENV_DIR/next_carry_replay.plan"; then
    next_carry_ok=true
  fi
fi
# A bare preview keeps the plain hint; an env-enabled --trash is repeated and drops the note.
mkdir -p "$TEST_ENV_DIR/next-xdg/linux-cleaner"
cp "$TEST_ENV_DIR/test_cleaner.conf" "$TEST_ENV_DIR/next-xdg/linux-cleaner/cleaner.conf"
if [[ "$next_carry_ok" == true ]] \
   && XDG_CONFIG_HOME="$TEST_ENV_DIR/next-xdg" run_test_case "Dry Run Next Bare" 0 "next_bare.log" --dry-run \
   && grep -qxF "Next: run 'cleaner --clean' to apply this plan, or 'cleaner --clean --trash' to quarantine instead of deleting." "$TEST_ENV_DIR/next_bare.log" \
   && ! grep -qF "repeating this preview's options" "$TEST_ENV_DIR/next_bare.log" \
   && LINUX_CLEANER_TRASH=1 XDG_CONFIG_HOME="$TEST_ENV_DIR/next-xdg" run_test_case "Dry Run Next Env Trash" 0 "next_env_trash.log" --dry-run \
   && grep -qxF "Next: run 'cleaner --clean' to apply this plan, repeating this preview's options:" "$TEST_ENV_DIR/next_env_trash.log" \
   && grep -qxF "  cleaner --clean --trash" "$TEST_ENV_DIR/next_env_trash.log" \
   && XDG_CONFIG_HOME="$TEST_ENV_DIR/next-xdg" run_test_case "Dry Run Next Keep Days" 0 "next_keep_days.log" --trash --trash-keep-days 14 --dry-run \
   && grep -qxF "  cleaner --clean --trash --trash-keep-days 14" "$TEST_ENV_DIR/next_keep_days.log" \
   && XDG_CONFIG_HOME="$TEST_ENV_DIR/next-xdg" run_test_case "Dry Run Next Action Timeout" 0 "next_action_timeout.log" --action-timeout 600 --dry-run \
   && grep -qxF "  cleaner --clean --action-timeout 600" "$TEST_ENV_DIR/next_action_timeout.log" \
   && LINUX_CLEANER_ACTION_TIMEOUT=30 XDG_CONFIG_HOME="$TEST_ENV_DIR/next-xdg" run_test_case "Dry Run Next Explicit Zero Timeout" 0 "next_zero_timeout.log" --action-timeout 0 --dry-run \
   && grep -qxF "  cleaner --clean --action-timeout 0" "$TEST_ENV_DIR/next_zero_timeout.log" \
   && XDG_CONFIG_HOME="$TEST_ENV_DIR/next-xdg" run_test_case "Dry Run Next Max Duration" 0 "next_max_duration.log" --max-duration 600 --dry-run \
   && grep -qxF "  cleaner --clean --max-duration 600" "$TEST_ENV_DIR/next_max_duration.log" \
   && LINUX_CLEANER_MAX_DURATION=30 XDG_CONFIG_HOME="$TEST_ENV_DIR/next-xdg" run_test_case "Dry Run Next Explicit Zero Max Duration" 0 "next_zero_max_duration.log" --max-duration 0 --dry-run \
   && grep -qxF "  cleaner --clean --max-duration 0" "$TEST_ENV_DIR/next_zero_max_duration.log" \
   && LINUX_CLEANER_RISK=medium XDG_CONFIG_HOME="$TEST_ENV_DIR/next-xdg" run_test_case "Dry Run Next Explicit Safe Risk" 0 "next_safe_risk.log" --risk safe --dry-run \
   && grep -qxF "  cleaner --clean --risk safe" "$TEST_ENV_DIR/next_safe_risk.log" \
   && XDG_CONFIG_HOME="$TEST_ENV_DIR/next-xdg" run_test_case "Dry Run Next Min Reclaim" 0 "next_min_reclaim.log" --min-reclaim 1 --dry-run \
   && grep -qxF "  cleaner --clean --min-reclaim 1" "$TEST_ENV_DIR/next_min_reclaim.log" \
   && XDG_CONFIG_HOME="$TEST_ENV_DIR/next-xdg" run_test_case "Dry Run Next Max Reclaim" 0 "next_max_reclaim.log" --max-reclaim 1G --dry-run \
   && grep -qxF "  cleaner --clean --max-reclaim 1G" "$TEST_ENV_DIR/next_max_reclaim.log" \
   && XDG_CONFIG_HOME="$TEST_ENV_DIR/next-xdg" run_test_case "Dry Run Next Notify" 0 "next_notify.log" --notify --dry-run \
   && grep -qxF "  cleaner --clean --notify" "$TEST_ENV_DIR/next_notify.log" \
   && LINUX_CLEANER_NOTIFY=1 XDG_CONFIG_HOME="$TEST_ENV_DIR/next-xdg" run_test_case "Dry Run Next Env Notify" 0 "next_env_notify.log" --dry-run \
   && grep -qxF "  cleaner --clean --notify" "$TEST_ENV_DIR/next_env_notify.log" \
   && XDG_CONFIG_HOME="$TEST_ENV_DIR/next-xdg" run_test_case "Dry Run Next Lock Wait" 0 "next_lock_wait.log" --lock-wait 30 --dry-run \
   && grep -qxF "  cleaner --clean --lock-wait 30" "$TEST_ENV_DIR/next_lock_wait.log" \
   && LINUX_CLEANER_LOCK_WAIT=30 XDG_CONFIG_HOME="$TEST_ENV_DIR/next-xdg" run_test_case "Dry Run Next Env Lock Wait" 0 "next_env_lock_wait.log" --dry-run \
   && grep -qxF "  cleaner --clean --lock-wait 30" "$TEST_ENV_DIR/next_env_lock_wait.log" \
   && LINUX_CLEANER_LOCK_WAIT=30 XDG_CONFIG_HOME="$TEST_ENV_DIR/next-xdg" run_test_case "Dry Run Next Explicit Zero Lock Wait" 0 "next_zero_lock_wait.log" --lock-wait 0 --dry-run \
   && grep -qxF "  cleaner --clean --lock-wait 0" "$TEST_ENV_DIR/next_zero_lock_wait.log" \
   && XDG_CONFIG_HOME="$TEST_ENV_DIR/next-xdg" run_test_case "Dry Run Next Skip If Locked" 0 "next_skip_if_locked.log" --skip-if-locked --dry-run \
   && grep -qxF "  cleaner --clean --skip-if-locked" "$TEST_ENV_DIR/next_skip_if_locked.log" \
   && LINUX_CLEANER_SKIP_IF_LOCKED=1 XDG_CONFIG_HOME="$TEST_ENV_DIR/next-xdg" run_test_case "Dry Run Next Env Skip If Locked" 0 "next_env_skip_if_locked.log" --dry-run \
   && grep -qxF "  cleaner --clean --skip-if-locked" "$TEST_ENV_DIR/next_env_skip_if_locked.log" \
   && run_test_case "Dry Run Next Carries Filters JSON" 0 "next_carry_json.log" \
     --config "$TEST_ENV_DIR/next carry.conf" --risk medium --json --dry-run \
   && ! grep -qF "Next:" "$TEST_ENV_DIR/next_carry_json.log"; then
  echo -e "${GREEN}PASS: the dry-run Next: command repeats the preview's options and replays the same plan.${NC}"
else
  echo -e "${RED}FAIL: the dry-run Next: command did not reproduce the previewed plan.${NC}"
  cat "$TEST_ENV_DIR/next_carry.log" "$TEST_ENV_DIR/next_carry_replay.log" "$TEST_ENV_DIR/next_bare.log" \
    "$TEST_ENV_DIR/next_env_trash.log" "$TEST_ENV_DIR/next_carry_json.log" 2>/dev/null || true
  exit 1
fi

setup_mock_env
if run_test_case "Min Reclaim Dry Run Note" 0 "min_reclaim_dry.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run --min-reclaim 1T \
   && grep -qF "Below --min-reclaim 1T: a cleanup run would skip." "$TEST_ENV_DIR/min_reclaim_dry.log" \
   && ! grep -qF "Next: run" "$TEST_ENV_DIR/min_reclaim_dry.log" \
   && [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]] \
   && run_test_case "Min Reclaim Dry Run No Note" 0 "min_reclaim_dry_low.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run --min-reclaim 1K \
   && ! grep -qF "Below --min-reclaim" "$TEST_ENV_DIR/min_reclaim_dry_low.log" \
   && grep -qF "Next: run" "$TEST_ENV_DIR/min_reclaim_dry_low.log"; then
  echo -e "${GREEN}PASS: --dry-run notes a --min-reclaim skip only when the plan is below the threshold.${NC}"
else
  echo -e "${RED}FAIL: --dry-run --min-reclaim note did not match the threshold.${NC}"
  cat "$TEST_ENV_DIR/min_reclaim_dry.log" "$TEST_ENV_DIR/min_reclaim_dry_low.log" 2>/dev/null || true
  exit 1
fi

setup_mock_env
if run_test_case "Min Reclaim Below Total Cleans" 0 "min_reclaim_clean.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --clean --force --min-reclaim 1K; then
  if [[ ! -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
    echo -e "${GREEN}PASS: --min-reclaim 1K proceeds with cleanup when threshold is met.${NC}"
  else
    echo -e "${RED}FAIL: --min-reclaim 1K did not clean files.${NC}"
    cat "$TEST_ENV_DIR/min_reclaim_clean.log"
    exit 1
  fi
else
  exit 1
fi

echo -e "\n${BOLD}Test Case: Min Reclaim Env${NC}"
setup_mock_env
min_reclaim_env_ec=0
LINUX_CLEANER_MIN_RECLAIM=1T PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/test_cleaner.conf" --clean --force \
  < /dev/null > "$TEST_ENV_DIR/env_min_reclaim.log" 2>&1 || min_reclaim_env_ec=$?
if [[ "$min_reclaim_env_ec" -eq 0 ]] \
   && grep -q "is below --min-reclaim 1T; nothing was cleaned." "$TEST_ENV_DIR/env_min_reclaim.log" \
   && [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
  echo -e "${GREEN}PASS: LINUX_CLEANER_MIN_RECLAIM=1T skips cleanup and keeps files intact.${NC}"
else
  echo -e "${RED}FAIL: LINUX_CLEANER_MIN_RECLAIM=1T did not skip cleanup (ec=$min_reclaim_env_ec).${NC}"
  cat "$TEST_ENV_DIR/env_min_reclaim.log"
  exit 1
fi

if run_test_case "Min Reclaim Invalid Size" 1 "min_reclaim_invalid.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --min-reclaim 10X --dry-run; then
  if grep -q -- "--min-reclaim expects a size" "$TEST_ENV_DIR/min_reclaim_invalid.log"; then
    echo -e "${GREEN}PASS: --min-reclaim 10X is rejected with a clear error.${NC}"
  else
    echo -e "${RED}FAIL: --min-reclaim 10X did not report expected size error.${NC}"
    cat "$TEST_ENV_DIR/min_reclaim_invalid.log"
    exit 1
  fi
else
  exit 1
fi

if run_test_case "Min Reclaim Too Large" 1 "min_reclaim_too_large.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --min-reclaim 99999999999T --dry-run \
   && grep -q "is too large" "$TEST_ENV_DIR/min_reclaim_too_large.log" \
   && run_test_case "Min Reclaim Largest Fitting Size" 0 "min_reclaim_max.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --min-reclaim 8388607T --dry-run; then
  echo -e "${GREEN}PASS: --min-reclaim refuses a size that overflows 64-bit arithmetic and accepts the largest one that fits.${NC}"
else
  echo -e "${RED}FAIL: --min-reclaim overflow guard did not behave as expected.${NC}"
  cat "$TEST_ENV_DIR/min_reclaim_too_large.log" "$TEST_ENV_DIR/min_reclaim_max.log" 2>/dev/null || true
  exit 1
fi

if run_test_case "Min Reclaim With Restore Rejected" 1 "min_reclaim_norestore.log" \
     --min-reclaim 1G --restore latest; then
  if grep -q "min-reclaim applies only to cleanup" "$TEST_ENV_DIR/min_reclaim_norestore.log"; then
    echo -e "${GREEN}PASS: --min-reclaim with --restore is rejected.${NC}"
  else
    echo -e "${RED}FAIL: --min-reclaim with --restore was not rejected.${NC}"
    cat "$TEST_ENV_DIR/min_reclaim_norestore.log"
    exit 1
  fi
else
  exit 1
fi

# --max-reclaim / LINUX_CLEANER_MAX_RECLAIM: skip cleanup when planned reclaim exceeds ceiling.
echo -e "\n${BOLD}Test Case: Max Reclaim Gate (--max-reclaim / LINUX_CLEANER_MAX_RECLAIM)${NC}"
if ! python3 - "$CLEANER_SH" <<'MAX_RECLAIM_PY'; then
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

cleaner = sys.argv[1]
root = Path(tempfile.mkdtemp(prefix="test_max_reclaim_"))
try:
    home = root / "home"
    state_dir = root / "state"
    report_file = state_dir / "linux-cleaner" / "last-report.txt"
    cache_dir = home / ".cache" / "app"
    cache_dir.mkdir(parents=True)
    target_file = cache_dir / "f"
    target_file.write_text("ab\n", encoding="utf-8")

    cfg = root / "c.conf"
    cfg.write_text(f"safe|App Cache|{cache_dir}|app|0||\n", encoding="utf-8")

    base_env = {
        "HOME": str(home),
        "XDG_STATE_HOME": str(state_dir),
        "PATH": os.environ["PATH"],
        "TMPDIR": os.environ.get("TMPDIR", "/tmp"),
        "NO_COLOR": "1",
    }

    def run_cmd(*args, extra_env=None):
        env = dict(base_env)
        if extra_env:
            env.update(extra_env)
        return subprocess.run([cleaner, "--config", str(cfg), *args], env=env, capture_output=True, text=True, check=False)

    # Measure exact planned bytes first.
    r_base = run_cmd("--dry-run", "--json")
    assert r_base.returncode == 0, r_base
    planned = json.loads(r_base.stdout)["total_reclaimable_bytes"]
    assert planned > 1, planned

    # The largest count for each unit must match the measured bytes exactly.
    bindir = root / "bin"
    bindir.mkdir()
    du = bindir / "du"
    du.write_text("#!/usr/bin/env bash\nprintf '%s\\t%s\\n' \"$MOCK_DU_BYTES\" \"${!#}\"\n")
    du.chmod(0o755)
    for power, unit in enumerate(("", "K", "M", "G", "T")):
        multiplier = 1024 ** power
        limit = (2**63 - 1) // multiplier
        size = limit * multiplier
        spec = f"000{limit}{unit}"
        result = run_cmd("--dry-run", "--json", "--min-reclaim", spec, "--max-reclaim", spec,
                         extra_env={"PATH": str(bindir) + ":" + base_env["PATH"], "MOCK_DU_BYTES": str(size)})
        assert result.returncode == 0, result
        plan = json.loads(result.stdout)
        assert plan["targets"][0]["bytes"] == plan["total_reclaimable_bytes"] == size, plan
        assert plan["would_skip"] is None, plan
        overflow = run_cmd("--dry-run", "--max-reclaim", f"{limit + 1}{unit}")
        assert overflow.returncode == 1 and "is too large" in overflow.stderr, overflow

    # 1. Dry-run above max-reclaim: prints skip note, omits Next:, returns 0 under --exit-code, JSON would_skip="skipped_above_max_reclaim".
    r_dry_txt = run_cmd("--dry-run", "--max-reclaim", "1", "--exit-code")
    assert r_dry_txt.returncode == 0, r_dry_txt
    assert "Above --max-reclaim 1: a cleanup run would skip." in r_dry_txt.stdout, r_dry_txt.stdout
    assert "Next: run" not in r_dry_txt.stdout, r_dry_txt.stdout

    r_dry_json = run_cmd("--dry-run", "--json", "--max-reclaim", "1", "--exit-code")
    assert r_dry_json.returncode == 0, r_dry_json
    d_dry = json.loads(r_dry_json.stdout)
    assert d_dry["would_skip"] == "skipped_above_max_reclaim", d_dry

    # 2. Cleanup above max-reclaim (including 0 on positive plan): cleans nothing, saves report with zero accounted bytes, exits 0.
    for ceil_val in ("1", "0"):
        r_clean_skip = run_cmd("--clean", "--force", "--max-reclaim", ceil_val)
        assert r_clean_skip.returncode == 0, (ceil_val, r_clean_skip)
        assert f"exceeds --max-reclaim {ceil_val}; nothing was cleaned." in r_clean_skip.stdout, (ceil_val, r_clean_skip.stdout)
        assert target_file.exists(), "target file must survive max-reclaim skip"
        rep_txt = report_file.read_text(encoding="utf-8")
        assert f"Result: skipped above --max-reclaim {ceil_val}" in rep_txt, rep_txt
        assert "Accounted bytes: quarantined=0 permanent=0" in rep_txt, rep_txt
        r_rep_json = run_cmd("--report", "--json", "--check-health", "60")
        assert r_rep_json.returncode == 0, r_rep_json
        d_rep = json.loads(r_rep_json.stdout)
        assert d_rep["result"] == "skipped_above_max_reclaim", d_rep
        assert d_rep["quarantined_bytes"] == 0 and d_rep["permanent_bytes"] == 0, d_rep

    # 3. Env LINUX_CLEANER_MAX_RECLAIM skips when above ceiling; CLI --max-reclaim overrides env.
    r_env_skip = run_cmd("--clean", "--force", extra_env={"LINUX_CLEANER_MAX_RECLAIM": "1"})
    assert r_env_skip.returncode == 0 and target_file.exists(), r_env_skip
    assert "exceeds --max-reclaim 1; nothing was cleaned." in r_env_skip.stdout, r_env_skip.stdout

    # 4. Planned total equal to SIZE does not skip (dry-run exit 2 under --exit-code, would_skip=null, cleanup cleans).
    r_eq_json = run_cmd("--dry-run", "--json", "--max-reclaim", str(planned), "--exit-code")
    assert r_eq_json.returncode == 2, r_eq_json
    assert json.loads(r_eq_json.stdout)["would_skip"] is None, r_eq_json.stdout

    r_eq_clean = run_cmd("--clean", "--force", "--max-reclaim", str(planned), extra_env={"LINUX_CLEANER_MAX_RECLAIM": "1"})
    assert r_eq_clean.returncode == 0, r_eq_clean
    assert not target_file.exists(), "target should be cleaned when total == max-reclaim"

    # Re-seed and test below max-reclaim cleans.
    cache_dir.mkdir(parents=True, exist_ok=True)
    target_file.write_text("ab\n", encoding="utf-8")
    r_below_clean = run_cmd("--clean", "--force", "--max-reclaim", "1G")
    assert r_below_clean.returncode == 0 and not target_file.exists(), r_below_clean

    # 5. 0 on an empty plan does not skip as above-max-reclaim (it hits nothing_to_clean).
    r_empty_zero = run_cmd("--dry-run", "--json", "--max-reclaim", "0")
    assert r_empty_zero.returncode == 0, r_empty_zero
    assert json.loads(r_empty_zero.stdout)["would_skip"] == "nothing_to_clean", r_empty_zero.stdout

    # 6. Validation: --min-reclaim > --max-reclaim rejected at startup; invalid/overflowing size rejected; mode mutex rejected.
    r_conflict = run_cmd("--dry-run", "--min-reclaim", "2G", "--max-reclaim", "1G")
    assert r_conflict.returncode == 1 and "cannot exceed --max-reclaim" in r_conflict.stderr, r_conflict

    r_conflict_env = run_cmd("--dry-run", extra_env={"LINUX_CLEANER_MIN_RECLAIM": "500M", "LINUX_CLEANER_MAX_RECLAIM": "100M"})
    assert r_conflict_env.returncode == 1 and "cannot exceed --max-reclaim" in r_conflict_env.stderr, r_conflict_env

    r_bad_sz = run_cmd("--dry-run", "--max-reclaim", "10X")
    assert r_bad_sz.returncode == 1 and "--max-reclaim expects a size" in r_bad_sz.stderr, r_bad_sz

    r_ovf_sz = run_cmd("--dry-run", "--max-reclaim", "99999999999T")
    assert r_ovf_sz.returncode == 1 and "is too large" in r_ovf_sz.stderr, r_ovf_sz

    r_missing_arg = run_cmd("--max-reclaim")
    assert r_missing_arg.returncode == 1 and "--max-reclaim requires a size argument" in r_missing_arg.stderr, r_missing_arg

    r_mode_err = run_cmd("--max-reclaim", "1G", "--restore", "latest")
    assert r_mode_err.returncode == 1 and "--max-reclaim applies only to cleanup runs" in r_mode_err.stderr, r_mode_err

    # A partial du or find can report less than the ceiling, then cleanup can
    # unlock the hidden subtree. Only the fully measured target may be removed.
    if os.geteuid() != 0:
        control = home / "measurable"
        control.write_bytes(b"abc")
        rows = []
        locked_dirs = []
        try:
            for name, age, action in (("Whole", 0, ""), ("Aged", 7, ""),
                                      ("Filtered", 0, "exclude:*.keep"), ("Trash", 7, "action:trash_expire")):
                path = home / name
                payload = path
                if action == "action:trash_expire":
                    payload = path / "files" / "expired"
                    (path / "info").mkdir(parents=True)
                    (path / "info" / "expired.trashinfo").write_text("[Trash Info]\nDeletionDate=2000-01-01T00:00:00\n")
                locked = payload / "locked"
                locked.mkdir(parents=True)
                (payload / "visible").write_bytes(b"visible")
                with (locked / "hidden").open("wb") as f:
                    f.truncate(1024 * 1024)
                os.utime(payload / "visible", (1, 1))
                os.utime(locked / "hidden", (1, 1))
                locked_dirs.append(locked)
                locked.chmod(0)
                rows.append(f"safe|{name}|{path}|partial scan|{age}||{action}\n")
            cfg.write_text("".join(rows) + f"safe|Control|{control}|complete scan|0||\n")

            preview = run_cmd("--dry-run", "--json", "--max-reclaim", "64K")
            assert preview.returncode == 0, preview
            plan = json.loads(preview.stdout)
            assert plan["total_reclaimable_bytes"] == 3 and plan["would_skip"] is None, plan
            partial = [t for t in plan["targets"] if t["name"] != "Control"]
            assert len(partial) == len(locked_dirs), partial
            assert all((t["status"], t["reason"], t["bytes"]) == ("skipped", "incomplete size scan", 0) for t in partial), partial

            clean = run_cmd("--clean", "--force", "--json", "--max-reclaim", "64K")
            assert clean.returncode == 0, clean
            report = json.loads(clean.stdout)
            assert (report["cleaned"], report["skipped"], report["permanent_bytes"]) == (1, len(partial), 3), report
            assert not control.exists()
            for locked in locked_dirs:
                assert locked.stat().st_mode & 0o777 == 0 and (locked.parent / "visible").read_bytes() == b"visible", locked
        finally:
            for locked in locked_dirs:
                if locked.is_dir():
                    locked.chmod(0o700)
        assert all((locked / "hidden").stat().st_size == 1024 * 1024 for locked in locked_dirs)
        assert (home / "Trash" / "info" / "expired.trashinfo").is_file()
finally:
    shutil.rmtree(root, ignore_errors=True)
MAX_RECLAIM_PY
  echo -e "${RED}FAIL: Max Reclaim Gate checks failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --max-reclaim and LINUX_CLEANER_MAX_RECLAIM enforce the ceiling gate across dry-run, cleanup, report, and validation.${NC}"

# --min-free / LINUX_CLEANER_MIN_FREE: skip cleanup when home filesystem free space is at or above threshold.
write_min_free_df_stub() {
  cat > "$TEST_ENV_DIR/bin/df" <<MOCK_DF
#!/usr/bin/env bash
printf 'Avail\n%s\n' "$1"
MOCK_DF
  chmod +x "$TEST_ENV_DIR/bin/df"
}

setup_mock_env
write_min_free_df_stub 5368709120
if run_test_case "Min Free Above Threshold Skips" 0 "min_free_skip.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --clean --force --min-free 1G; then
  if grep -qF "is at or above --min-free 1G; nothing was cleaned." "$TEST_ENV_DIR/min_free_skip.log" \
     && [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]] \
     && grep -qF "Result: skipped at or above --min-free 1G" "$XDG_STATE_HOME/linux-cleaner/last-report.txt" \
     && run_test_case "Min Free Report JSON" 0 "min_free_report.json" --report --json \
     && python3 - "$TEST_ENV_DIR/min_free_report.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert d["result"] == "skipped_at_or_above_min_free", d
PY
  then
    echo -e "${GREEN}PASS: --min-free 1G skips cleanup when 5G is free and records skipped report.${NC}"
  else
    echo -e "${RED}FAIL: --min-free 1G did not skip cleanup, deleted files, or missed saved report.${NC}"
    cat "$TEST_ENV_DIR/min_free_skip.log" "$XDG_STATE_HOME/linux-cleaner/last-report.txt" 2>/dev/null || true
    exit 1
  fi
else
  exit 1
fi

setup_mock_env
write_min_free_df_stub 104857600
if run_test_case "Min Free Below Threshold Cleans" 0 "min_free_clean.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --clean --force --min-free 1G; then
  if [[ ! -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
    echo -e "${GREEN}PASS: --min-free 1G proceeds with cleanup when free space is below threshold.${NC}"
  else
    echo -e "${RED}FAIL: --min-free 1G did not clean files when free space was below threshold.${NC}"
    cat "$TEST_ENV_DIR/min_free_clean.log"
    exit 1
  fi
else
  exit 1
fi

setup_mock_env
write_min_free_df_stub 5368709120
if run_test_case "Min Free Zero Disables" 0 "min_free_zero.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --clean --force --min-free 0; then
  if [[ ! -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]] && ! grep -qF -- "--min-free" "$TEST_ENV_DIR/min_free_zero.log"; then
    echo -e "${GREEN}PASS: --min-free 0 disables the free-space gate and cleans normally.${NC}"
  else
    echo -e "${RED}FAIL: --min-free 0 skipped the cleanup instead of disabling the gate.${NC}"
    cat "$TEST_ENV_DIR/min_free_zero.log"
    exit 1
  fi
else
  exit 1
fi

setup_mock_env
printf '#!/usr/bin/env bash\nexit 1\n' > "$TEST_ENV_DIR/bin/df"
chmod +x "$TEST_ENV_DIR/bin/df"
if run_test_case "Min Free Unreadable Df" 0 "min_free_nodf.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --clean --force --min-free 1G; then
  if [[ ! -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]] \
     && grep -qF -- "cannot read free space on the filesystem holding HOME; --min-free 1G is ignored this run." "$TEST_ENV_DIR/min_free_nodf.log"; then
    echo -e "${GREEN}PASS: --min-free warns and cleans when free space cannot be read.${NC}"
  else
    echo -e "${RED}FAIL: --min-free did not warn or did not clean when df failed.${NC}"
    cat "$TEST_ENV_DIR/min_free_nodf.log"
    exit 1
  fi
else
  exit 1
fi

if run_test_case "Min Free Invalid Size" 1 "min_free_invalid.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --min-free bogus --dry-run; then
  if grep -q -- "--min-free expects a size" "$TEST_ENV_DIR/min_free_invalid.log"; then
    echo -e "${GREEN}PASS: --min-free bogus is rejected with a clear error.${NC}"
  else
    echo -e "${RED}FAIL: --min-free bogus did not report expected size error.${NC}"
    cat "$TEST_ENV_DIR/min_free_invalid.log"
    exit 1
  fi
else
  exit 1
fi

if run_test_case "Min Free With List Sessions Rejected" 1 "min_free_nolist.log" \
     --min-free 1G --list-sessions; then
  if grep -q "min-free applies only to cleanup" "$TEST_ENV_DIR/min_free_nolist.log"; then
    echo -e "${GREEN}PASS: --min-free with --list-sessions is rejected.${NC}"
  else
    echo -e "${RED}FAIL: --min-free with --list-sessions was not rejected.${NC}"
    cat "$TEST_ENV_DIR/min_free_nolist.log"
    exit 1
  fi
else
  exit 1
fi

echo -e "\n${BOLD}Test Case: Min Free Env${NC}"
setup_mock_env
write_min_free_df_stub 5368709120
min_free_env_ec=0
LINUX_CLEANER_MIN_FREE=1G PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/test_cleaner.conf" --clean --force \
  < /dev/null > "$TEST_ENV_DIR/env_min_free.log" 2>&1 || min_free_env_ec=$?
if [[ "$min_free_env_ec" -eq 0 ]] \
   && grep -qF "is at or above --min-free 1G; nothing was cleaned." "$TEST_ENV_DIR/env_min_free.log" \
   && [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]] \
   && grep -qF "Result: skipped at or above --min-free 1G" "$XDG_STATE_HOME/linux-cleaner/last-report.txt"; then
  echo -e "${GREEN}PASS: LINUX_CLEANER_MIN_FREE=1G skips cleanup and keeps files intact.${NC}"

# --min-free-path refuses a line feed, as --doctor does for LINUX_CLEANER_MIN_FREE_PATH.
echo -e "\n${BOLD}Test Case: Min Free Path Refuses A Line Feed${NC}"
setup_mock_env
mfp_dir="$TEST_ENV_DIR/mfp"$'\n'"x"
mkdir -p "$mfp_dir"
mfp_ec=0
HOME="$MOCK_HOME" "$CLEANER_SH" --dry-run --min-free 1G --min-free-path "$mfp_dir" </dev/null >/dev/null 2>&1 || mfp_ec=$?
rmdir "$mfp_dir"
if [[ "$mfp_ec" -ne 1 ]]; then
  echo -e "${RED}FAIL: --min-free-path accepted a path with a line feed (ec=$mfp_ec).${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: --min-free-path refuses a path with a line feed.${NC}"
else
  echo -e "${RED}FAIL: LINUX_CLEANER_MIN_FREE=1G did not skip cleanup (ec=$min_free_env_ec).${NC}"
  cat "$TEST_ENV_DIR/env_min_free.log"
  exit 1
fi

setup_mock_env
write_min_free_df_stub 5368709120
if run_test_case "Min Free Dry Run Note" 0 "min_free_dry.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run --min-free 1G \
   && grep -qF "Free space 5 GB is at or above --min-free 1G: a cleanup run would skip." "$TEST_ENV_DIR/min_free_dry.log" \
   && ! grep -qF "Next: run" "$TEST_ENV_DIR/min_free_dry.log" \
   && [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
  echo -e "${GREEN}PASS: --dry-run notes a --min-free skip when free space is at or above the threshold.${NC}"
else
  echo -e "${RED}FAIL: --dry-run --min-free note did not match the threshold.${NC}"
  cat "$TEST_ENV_DIR/min_free_dry.log" 2>/dev/null || true
  exit 1
fi
rm -f "$TEST_ENV_DIR/bin/df"

# Opposite pressure on HOME and the selected filesystem pins the probe argument.
write_min_free_path_df_stub() {
  cat > "$TEST_ENV_DIR/bin/df" <<MOCK_DF
#!/usr/bin/env bash
case "\${@: -1}" in
  "\$HOME") printf 'Avail\n%s\n' "$2" ;;
  "\$TEST_ENV_DIR/min free path")
    [[ "$1" != unreadable ]] || exit 1
    printf 'Avail\n%s\n' "$1"
    ;;
  *) printf 'Avail\n5368709120\n' ;;
esac
MOCK_DF
  chmod +x "$TEST_ENV_DIR/bin/df"
}

for min_free_direction in selected_low selected_high; do
  setup_mock_env
  min_free_path="$TEST_ENV_DIR/min free path"
  mkdir -p "$min_free_path"
  min_free_expected_exit=2
  min_free_home_exit=0
  min_free_expected_skip=null
  min_free_home_skip=skipped_at_or_above_min_free
  if [[ "$min_free_direction" == selected_low ]]; then
    write_min_free_path_df_stub 104857600 5368709120
  else
    write_min_free_path_df_stub 5368709120 104857600
    min_free_expected_exit=0
    min_free_home_exit=2
    min_free_expected_skip=skipped_at_or_above_min_free
    min_free_home_skip=null
  fi
  if ! run_test_case "Min Free Path $min_free_direction JSON Exit" "$min_free_expected_exit" "min_free_path.json" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --min-free 1G --min-free-path "$min_free_path" --json --exit-code \
     || ! run_test_case "Min Free Default HOME $min_free_direction" "$min_free_home_exit" "min_free_home.json" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --min-free 1G --json --exit-code \
     || ! LINUX_CLEANER_MIN_FREE=1G LINUX_CLEANER_MIN_FREE_PATH="$min_free_path" \
       run_test_case "Min Free Path Env $min_free_direction" "$min_free_expected_exit" "min_free_path_env.json" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --json --exit-code \
     || ! LINUX_CLEANER_MIN_FREE=10G LINUX_CLEANER_MIN_FREE_PATH="$MOCK_HOME" \
       run_test_case "Min Free Path CLI Overrides Env $min_free_direction" "$min_free_expected_exit" "min_free_path_override.json" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --min-free 1G --min-free-path "$min_free_path" --json --exit-code \
     || ! python3 - "$TEST_ENV_DIR" "$min_free_expected_skip" "$min_free_home_skip" <<'PY'
import json, pathlib, sys
root = pathlib.Path(sys.argv[1])
for name, expected in [("min_free_path.json", sys.argv[2]),
                       ("min_free_path_env.json", sys.argv[2]),
                       ("min_free_path_override.json", sys.argv[2]),
                       ("min_free_home.json", sys.argv[3])]:
    data = json.loads((root / name).read_text())
    assert data["would_skip"] == (None if expected == "null" else expected), data
PY
  then
    echo -e "${RED}FAIL: selected filesystem, HOME default, env override, JSON or exit code disagreed.${NC}"
    exit 1
  fi
  if ! run_test_case "Min Free Path Text $min_free_direction" "$min_free_expected_exit" "min_free_path_text.log" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --min-free 1G --min-free-path "$min_free_path" --exit-code; then
    exit 1
  fi
  if [[ "$min_free_direction" == selected_low ]]; then
    printf -v min_free_next '%q ' cleaner --clean --config "$TEST_ENV_DIR/test_cleaner.conf" --min-free 1G --min-free-path "$min_free_path"
    if ! grep -qxF "  ${min_free_next% }" "$TEST_ENV_DIR/min_free_path_text.log"; then
      echo -e "${RED}FAIL: Next: omitted or misquoted the selected filesystem or threshold.${NC}"
      exit 1
    fi
  elif ! grep -qF 'a cleanup run would skip.' "$TEST_ENV_DIR/min_free_path_text.log" \
       || grep -qF 'Next:' "$TEST_ENV_DIR/min_free_path_text.log"; then
    echo -e "${RED}FAIL: text preview did not skip on the selected filesystem.${NC}"
    exit 1
  fi
  if [[ ! -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]] \
     || ! run_test_case "Min Free Path Cleanup $min_free_direction" 0 "min_free_path_clean.log" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --min-free 1G --min-free-path "$min_free_path" --clean --force; then
    exit 1
  fi
  if [[ "$min_free_direction" == selected_low && -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]] \
     || [[ "$min_free_direction" == selected_high && ! -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
    echo -e "${RED}FAIL: cleanup followed HOME pressure instead of --min-free-path.${NC}"
    exit 1
  fi
done
echo -e "${GREEN}PASS: --min-free-path gates both directions, defaults to HOME, and agrees with env, JSON and --exit-code.${NC}"

setup_mock_env
min_free_path="$TEST_ENV_DIR/min free path"
mkdir -p "$min_free_path"
write_min_free_path_df_stub unreadable 5368709120
if ! run_test_case "Min Free Path Unreadable Preview" 2 "min_free_path_unreadable.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --min-free 1G --min-free-path "$min_free_path" --exit-code \
   || ! run_test_case "Min Free Path Unreadable Cleans" 0 "min_free_path_unreadable_clean.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --min-free 1G --min-free-path "$min_free_path" --clean --force \
   || ! grep -qF "cannot read free space on the filesystem holding $min_free_path; --min-free 1G is ignored this run." "$TEST_ENV_DIR/min_free_path_unreadable_clean.log" \
   || [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
  echo -e "${RED}FAIL: an unreadable explicit filesystem did not warn and proceed.${NC}"
  exit 1
fi

setup_mock_env
min_free_path="$TEST_ENV_DIR/min free path"
mkdir -p "$min_free_path"
touch "$min_free_path/file"
write_min_free_path_df_stub 5368709120 5368709120
if ! run_test_case "Min Free Path File Zero Disables" 0 "min_free_path_zero.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --min-free 0 --min-free-path "$min_free_path/file" --clean --force \
   || [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
  echo -e "${RED}FAIL: --min-free-path rejected an existing file or --min-free 0 failed to disable the gate.${NC}"
  exit 1
fi
for min_free_bad_path in relative/path "$TEST_ENV_DIR/missing"; do
  if ! run_test_case "Min Free Path Invalid $min_free_bad_path" 1 "min_free_path_bad.log" \
       --min-free 1G --min-free-path "$min_free_bad_path" \
     || ! grep -qF -- '--min-free-path requires an absolute existing path' "$TEST_ENV_DIR/min_free_path_bad.log" \
     || ! LINUX_CLEANER_MIN_FREE=1G LINUX_CLEANER_MIN_FREE_PATH="$min_free_bad_path" \
       run_test_case "Min Free Path Invalid Env $min_free_bad_path" 1 "min_free_path_bad_env.log" \
     || ! grep -qF -- '--min-free-path requires an absolute existing path' "$TEST_ENV_DIR/min_free_path_bad_env.log"; then
    echo -e "${RED}FAIL: CLI or env accepted an invalid min-free path.${NC}"
    exit 1
  fi
done
if ! run_test_case "Min Free Path Requires Threshold" 1 "min_free_path_requires.log" --min-free-path "$min_free_path" \
   || ! grep -qF -- '--min-free-path requires --min-free or --free-goal.' "$TEST_ENV_DIR/min_free_path_requires.log" \
   || ! LINUX_CLEANER_MIN_FREE_PATH="$min_free_path" \
     run_test_case "Min Free Path Env Requires Threshold" 1 "min_free_path_env_requires.log" \
   || ! grep -qF -- '--min-free-path requires --min-free or --free-goal.' "$TEST_ENV_DIR/min_free_path_env_requires.log" \
   || ! run_test_case "Min Free Path Missing Argument" 1 "min_free_path_missing.log" --min-free 1G --min-free-path \
   || ! grep -qF -- '--min-free-path requires a path argument.' "$TEST_ENV_DIR/min_free_path_missing.log"; then
  echo -e "${RED}FAIL: --min-free-path did not require a threshold and path argument.${NC}"
  exit 1
fi
for min_free_option_value in --dry-run -d; do
  if ! run_test_case "Min Free Path Refuses Option $min_free_option_value" 1 "min_free_path_option.log" \
       --force --min-free 1G --min-free-path "$min_free_option_value" \
     || ! grep -qF "Error: --min-free-path requires a value, got option '$min_free_option_value'." "$TEST_ENV_DIR/min_free_path_option.log"; then
    echo -e "${RED}FAIL: --min-free-path consumed a dry-run option as its path.${NC}"
    exit 1
  fi
done
rm -f "$TEST_ENV_DIR/bin/df"
# The cleanup cases above emptied the mock caches; later cases expect them populated.
setup_mock_env

# --quiet: minimal output for unattended cron runs.
echo -e "\n${BOLD}Test Case: Quiet Dry Run Output${NC}"
if run_test_case "Quiet Dry Run" 0 "quiet_dry.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --quiet --dry-run; then
  if grep -q "Total potential space savings" "$TEST_ENV_DIR/quiet_dry.log" \
     && ! grep -q '\[FOUND\]' "$TEST_ENV_DIR/quiet_dry.log" \
     && ! grep -q '\[BLOCKED\]' "$TEST_ENV_DIR/quiet_dry.log" \
     && ! grep -q 'Linux Cache & Temp File Cleaner' "$TEST_ENV_DIR/quiet_dry.log"; then
    echo -e "${GREEN}PASS: --quiet keeps totals and hides per-target status and header.${NC}"
  else
    echo -e "${RED}FAIL: --quiet did not suppress status lines or lost the total.${NC}"
    cat "$TEST_ENV_DIR/quiet_dry.log"
    exit 1
  fi
else
  exit 1
fi

# --json: machine-readable dry-run summary for wrappers and dashboards.
echo -e "\n${BOLD}Test Case: JSON Dry Run Output${NC}"
if run_test_case "JSON Dry Run" 0 "json_dry.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --json --dry-run; then
  if python3 -m json.tool < "$TEST_ENV_DIR/json_dry.log" > "$TEST_ENV_DIR/json_parsed.out" 2>"$TEST_ENV_DIR/json_parse.err"; then
    if grep -q '"total_reclaimable_bytes"' "$TEST_ENV_DIR/json_parsed.out" \
       && grep -q '"total_reclaimable_human"' "$TEST_ENV_DIR/json_parsed.out" \
       && grep -q '"size_human"' "$TEST_ENV_DIR/json_parsed.out" \
       && grep -q '"description": "Mock NPM cache"' "$TEST_ENV_DIR/json_parsed.out" \
       && grep -q '"min_age_days": "0"' "$TEST_ENV_DIR/json_parsed.out" \
       && grep -q '"NPM Cache"' "$TEST_ENV_DIR/json_parsed.out" \
       && grep -q '"id": "npm_cache"' "$TEST_ENV_DIR/json_parsed.out" \
       && grep -q '"status": "found"' "$TEST_ENV_DIR/json_parsed.out" \
       && grep -q '"size_at_run_time": false' "$TEST_ENV_DIR/json_parsed.out" \
       && grep -q '"reason": ""' "$TEST_ENV_DIR/json_parsed.out" \
       && grep -qF '"reason": "process '"'"'mock_running_proc'"'"' is active"' "$TEST_ENV_DIR/json_parsed.out" \
       && ! grep -q '\[FOUND\]' "$TEST_ENV_DIR/json_dry.log"; then
      echo -e "${GREEN}PASS: --json --dry-run emits valid JSON with target metadata.${NC}"
    else
      echo -e "${RED}FAIL: --json output missing expected fields or still has human status lines.${NC}"
      cat "$TEST_ENV_DIR/json_parsed.out"
      exit 1
    fi
  else
    echo -e "${RED}FAIL: --json output is not valid JSON.${NC}"
    cat "$TEST_ENV_DIR/json_parse.err"
    cat "$TEST_ENV_DIR/json_dry.log"
    exit 1
  fi
else
  exit 1
fi

# Record the shell that returned from each escape and from the serializer itself.
cat > "$TEST_ENV_DIR/trace_json_escape.bash" <<'EOF'
set -o functrace
trap 'case ${FUNCNAME[0]:-} in
  json_escape|emit_dry_run_json) echo "$BASHPID" >> "$TEST_ENV_DIR/json_escape.pids" ;;
esac' RETURN
EOF
BASH_ENV="$TEST_ENV_DIR/trace_json_escape.bash" run_test_case "Dry Run JSON Escapes In Process" 0 "json_escape_process.log" \
  --config "$TEST_ENV_DIR/test_cleaner.conf" --json --dry-run
if [[ $(sort -u "$TEST_ENV_DIR/json_escape.pids" | wc -l) -ne 1 ]]; then
  echo -e "${RED}FAIL: dry-run JSON escaping must run in the serializer's shell.${NC}"
  exit 1
fi

echo -e "\n${BOLD}Test Case: Duplicate JSON Target ID Allocation${NC}"
(
  # shellcheck source=/dev/null
  source <(awk '/^(target_name_slug_to|target_ids_to)\(\) \{/,/^}/' "$CLEANER_SH")
  ids=()
  target_ids_to ids Cache 'Cache 4' Cache 'Cache 2' CACHE 'Cache 2' Cache
  if [[ "${ids[*]}" != 'cache cache_4 cache_2 cache_2_2 cache_3 cache_2_3 cache_5' ]]; then
    echo "FAIL: unexpected target IDs with natural suffixes: ${ids[*]}"
    exit 1
  fi

  # Count executed shell commands so the growth check is independent of host speed.
  allocation_steps() (
    steps=0
    set -o functrace
    trap 'steps=$((steps + 1))' DEBUG
    target_ids_to ids "$@"
    echo "$steps"
  )
  names=()
  for ((i=0; i<32; i++)); do names+=(X); done
  single=$(allocation_steps "${names[@]}")
  double=$(allocation_steps "${names[@]}" "${names[@]}")
  if (( double > 3 * single )); then
    echo "FAIL: doubling equal names increased allocator steps from $single to $double."
    exit 1
  fi
)
echo -e "${GREEN}PASS: duplicate target IDs preserve suffix order and scale linearly.${NC}"

# JSON previews report cleanup gates in the same order as cleanup, including empty plans.
for json_gate_case in "Min Reclaim" "Max Reclaim" "Min Free" "Nothing To Clean" "Proceed" \
                      "Empty Min Reclaim" "Empty Max Reclaim" "Empty Min Free" "Runtime Sized"; do
  setup_mock_env
  mkdir -p "$MOCK_HOME/.cache/json_gate"
  printf 'cache\n' > "$MOCK_HOME/.cache/json_gate/file.txt"
  printf '%s\n' "safe|JSON Gate|\$HOME/.cache/json_gate|Gate preview|0||" > "$TEST_ENV_DIR/json_gate.conf"
  write_min_free_df_stub 1073741824
  json_gate_args=(--min-reclaim 0 --min-free 0)
  json_gate_expected=null
  case "$json_gate_case" in
    "Min Reclaim"|"Empty Min Reclaim")
      json_gate_args=(--min-reclaim 1G --min-free 1G)
      json_gate_expected=skipped_below_min_reclaim
      ;;
    "Max Reclaim")
      json_gate_args=(--min-reclaim 0 --max-reclaim 1 --min-free 1G)
      json_gate_expected=skipped_above_max_reclaim
      ;;
    "Empty Max Reclaim")
      json_gate_args=(--min-reclaim 0 --max-reclaim 0 --min-free 0)
      json_gate_expected=nothing_to_clean
      ;;
    "Min Free"|"Empty Min Free")
      json_gate_args=(--min-reclaim 0 --min-free 1G)
      json_gate_expected=skipped_at_or_above_min_free
      ;;
    "Nothing To Clean") json_gate_expected=nothing_to_clean ;;
    "Proceed")
      write_min_free_df_stub 536870912
      json_gate_args=(--min-reclaim 0 --min-free 1G)
      ;;
    "Runtime Sized")
      printf '%s\n' "safe|JSON Gate|\$HOME/.cache/json_gate|Gate preview|0||action:uv_cache_prune" > "$TEST_ENV_DIR/json_gate.conf"
      ;;
  esac
  case "$json_gate_case" in
    "Nothing To Clean"|"Empty "*) rm -rf "$MOCK_HOME/.cache/json_gate" ;;
  esac
  if ! run_test_case "JSON Would Skip $json_gate_case" 0 "json_gate.log" \
       --config "$TEST_ENV_DIR/json_gate.conf" --dry-run --json "${json_gate_args[@]}" \
     || ! python3 - "$TEST_ENV_DIR/json_gate.log" "$json_gate_expected" "$json_gate_case" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
expected = None if sys.argv[2] == "null" else sys.argv[2]
assert d["would_skip"] == expected, d
if sys.argv[3] == "Runtime Sized":
    assert d["total_reclaimable_bytes"] == 0, d
    assert d["targets"][0]["size_at_run_time"] is True, d
PY
  then
    echo -e "${RED}FAIL: JSON would_skip did not match $json_gate_case.${NC}"
    cat "$TEST_ENV_DIR/json_gate.log"
    exit 1
  fi
  echo -e "${GREEN}PASS: JSON would_skip matches $json_gate_case.${NC}"
  for exit_format in text json; do
    for exit_modifier in false true; do
      exit_args=(--config "$TEST_ENV_DIR/json_gate.conf" "${json_gate_args[@]}")
      [[ "$exit_format" == json ]] && exit_args+=(--json --dry-run)
      [[ "$exit_modifier" == true ]] && exit_args+=(--exit-code)
      exit_expected=0
      if [[ "$exit_modifier" == true && "$json_gate_expected" == null ]]; then
        exit_expected=2
      fi
      if ! run_test_case "Preview Exit Code $json_gate_case $exit_format $exit_modifier" "$exit_expected" "exit_code.log" "${exit_args[@]}" \
         || grep -q -- '--exit-code' < <(grep -A1 '^Next:' "$TEST_ENV_DIR/exit_code.log"); then
        echo -e "${RED}FAIL: preview exit status or Next command differed for $json_gate_case.${NC}"
        exit 1
      fi
      if [[ "$exit_format" == json ]] && ! python3 - "$TEST_ENV_DIR/exit_code.log" "$json_gate_expected" <<'EXIT_CODE_PY'
import json, sys
expected = None if sys.argv[2] == "null" else sys.argv[2]
assert json.load(open(sys.argv[1]))["would_skip"] == expected
EXIT_CODE_PY
      then
        echo -e "${RED}FAIL: --exit-code changed the JSON preview verdict.${NC}"
        exit 1
      fi
      case "$json_gate_case" in
        "Nothing To Clean"|"Empty "*) ;;
        *)
          if [[ ! -f "$MOCK_HOME/.cache/json_gate/file.txt" ]]; then
            echo -e "${RED}FAIL: --exit-code preview removed the target.${NC}"
            exit 1
          fi
          ;;
      esac
    done
  done
done
rm -f "$TEST_ENV_DIR/bin/df"

printf 'invalid|Exit Code|%s/.cache/json_gate|Invalid risk|0||\n' "$MOCK_HOME" > "$TEST_ENV_DIR/exit_code_invalid.conf"
for exit_format in text json; do
  exit_args=(--exit-code --config "$TEST_ENV_DIR/exit_code_invalid.conf")
  [[ "$exit_format" == json ]] && exit_args+=(--json)
  if ! run_test_case "Preview Exit Code Invalid Config $exit_format" 1 "exit_code_invalid.log" "${exit_args[@]}"; then
    exit 1
  fi
done

# Target names with quotes, backslashes, and C0 controls must still produce valid JSON.
echo -e "\n${BOLD}Test Case: JSON Escaping Special Target Names${NC}"
printf '%s\n' $'safe|Türkçe Cache "quoted" \\\\name\b\f\v\001|$HOME/.cache/json_escape_test|Adversarial name chars|0||' \
  > "$TEST_ENV_DIR/json_escape.conf"
mkdir -p "$MOCK_HOME/.cache/json_escape_test"
echo "payload" > "$MOCK_HOME/.cache/json_escape_test/file.txt"
if run_test_case "JSON Escaping Special Target Names" 0 "json_escape.log" \
     --config "$TEST_ENV_DIR/json_escape.conf" --json --dry-run; then
  if python3 -m json.tool < "$TEST_ENV_DIR/json_escape.log" > "$TEST_ENV_DIR/json_escape_parsed.out" 2>"$TEST_ENV_DIR/json_escape_parse.err"; then
    if python3 - "$TEST_ENV_DIR/json_escape.conf" "$TEST_ENV_DIR/json_escape_parsed.out" << 'PY'
import json, sys
data = json.load(open(sys.argv[2]))
# Config NAME includes two literal backslashes and representative C0 controls.
expected = 'Türkçe Cache "quoted" \\\\name\b\f\v\x01'
if data["targets"][0]["name"] != expected:
    raise SystemExit(1)
PY
    then
      echo -e "${GREEN}PASS: --json --dry-run escapes special characters in target names.${NC}"
    else
      echo -e "${RED}FAIL: escaped target name missing from parsed JSON.${NC}"
      cat "$TEST_ENV_DIR/json_escape_parsed.out"
      exit 1
    fi
  else
    echo -e "${RED}FAIL: --json output with special target names is not valid JSON.${NC}"
    cat "$TEST_ENV_DIR/json_escape_parse.err"
    cat "$TEST_ENV_DIR/json_escape.log"
    exit 1
  fi
else
  exit 1
fi

echo -e "\n${BOLD}Test Case: JSON UTF-8 With Invalid Filename And Config Bytes${NC}"
python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'JSON_UTF8_PY'
import json, os, subprocess, sys
from pathlib import Path

cleaner, test_env = sys.argv[1:]
home = Path(test_env) / "json-utf8"
home.mkdir()
target = home / os.fsdecode(b"cache-\xff")
sibling = home / "cache-\ufffd"
target.write_bytes(b"clean")
sibling.write_bytes(b"keep")
name = "Café 雪 😀".encode() + b"\xff"
display_name = "Café 雪 😀\ufffd"
invalid = [b"\x80", b"\xc0\xaf", b"\xe0\x9f\xbf", b"\xed\xa0\x80",
           b"\xf0\x8f\xbf\xbf", b"\xf4\x90\x80\x80", b"\xe2\x82"]
valid = "\u0800\ud7ff\ue000\U00010000\U0010ffff"
description = b"/".join(invalid) + valid.encode()
display_description = "/".join("\ufffd" * len(seq) for seq in invalid) + valid
config = home / "cleaner.conf"
config.write_bytes(b"|".join([b"safe", name, os.fsencode(target), description, b"0||\n"]))
state = home / ".local/state/linux-cleaner"
state.mkdir(parents=True)
(state / "last-report.txt").write_bytes(b"Result: cleaned=0 skipped=0 failed=1\nFailed target: " + name + b"\n")
env = dict(os.environ, HOME=str(home), XDG_STATE_HOME=str(state.parent))

def read_json(*args, **env_overrides):
    res = subprocess.run([cleaner, "--config", config, "--json", *args],
                         env=env | env_overrides, capture_output=True, timeout=30)
    assert res.returncode == 0, res.stderr
    return json.loads(res.stdout.decode("utf-8"))

for doc in (read_json("--list-targets", LC_ALL="C"), read_json("--dry-run")):
    row, = doc["targets"]
    assert (row["name"], row["path"], row["description"]) == (display_name, str(sibling), display_description), row
assert read_json("--report")["failed_targets"] == [display_name]

log = home / "operations.ndjson"
assert read_json("--force", "--trash", "--retry-failed", "--log", log, "--log-format", "json")["cleaned"] == 1
assert not target.exists() and sibling.read_bytes() == b"keep"
event, = [json.loads(line) for line in log.read_text(encoding="utf-8").splitlines()]
assert (event["target"], event["path"], event["outcome"]) == (display_name, str(sibling), "success"), event
preview = read_json("--restore", "latest", "--only-exact", target, "--dry-run")
record, = preview["records"]
assert record["original_path"] == str(sibling) and record["status"] == "would_restore", record
JSON_UTF8_PY
echo -e "${GREEN}PASS: JSON preserves Unicode and quarantine uses the original filename bytes.${NC}"

if run_test_case "JSON Refuses Interactive Cleanup" 1 "json_nodry.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --json --interactive; then
  if grep -q "json is valid only with a cleanup run (--dry-run preview, or --clean/--force without --interactive)" "$TEST_ENV_DIR/json_nodry.log"; then
    echo -e "${GREEN}PASS: --json with --interactive is rejected.${NC}"
  else
    echo -e "${RED}FAIL: --json with --interactive was not rejected.${NC}"
    cat "$TEST_ENV_DIR/json_nodry.log"
    exit 1
  fi
else
  exit 1
fi

# --json on a mutating cleanup run: stdout carries only the run's own --report --json
# object, danger targets are skipped instead of prompting, and --interactive stays refused.
echo -e "\n${BOLD}Test Case: JSON Mutating Cleanup Run${NC}"
if ! python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'JSON_CLEAN_RUN_PY'; then
import json, os, pathlib, shutil, subprocess, sys

cleaner, test_env = sys.argv[1:]
root = pathlib.Path(test_env) / "json_clean_run"
shutil.rmtree(root, ignore_errors=True)
home, state = root / "home", root / "state"
safe_dir, danger_dir = home / ".cache/jsafe", home / ".cache/jdanger"
conf = root / "c.conf"
root.mkdir(parents=True)
conf.write_text(f"safe|JSafe|{safe_dir}|safe fixture|0||\ndanger|JDanger|{danger_dir}|danger fixture|0||\n", encoding="utf-8")
env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_", "JOURNAL_STREAM"))}
env.update(HOME=str(home), XDG_STATE_HOME=str(state))


def fill():
    for d in (safe_dir, danger_dir):
        d.mkdir(parents=True, exist_ok=True)
        (d / "payload").write_text("payload\n", encoding="utf-8")


def run(args, extra=None, stdin=subprocess.DEVNULL, data=None):
    kw = {"input": data} if data is not None else {"stdin": stdin}
    return subprocess.run(["bash", cleaner, "--config", str(conf), *args], env=env | (extra or {}),
                          capture_output=True, text=True, timeout=60, **kw)


def report():
    rep = run(["--report", "--json"])
    assert rep.returncode == 0 and rep.stderr == "", rep
    return rep.stdout


# Danger row without --yes-danger: skipped with a stderr note, never prompted.
fill()
res = run(["--clean", "--force", "--risk", "danger", "--json"])
assert res.returncode == 0, res
assert res.stdout.count("\n") == 1 and res.stdout.endswith("}\n"), res
data = json.loads(res.stdout)
assert res.stdout == report(), (res.stdout, report())
assert data["result"] == "completed" and data["cleaned"] == 1 and data["skipped"] == 1 and data["failed"] == 0, data
assert data["permanent_bytes"] > 0 and data["quarantine_session"] is None, data
assert not safe_dir.exists() and (danger_dir / "payload").is_file(), "danger target cleaned without --yes-danger"
assert "Skipping danger target 'JDanger'" in res.stderr and "add --yes-danger" in res.stderr, res.stderr
assert "Clean anyway?" not in res.stderr + res.stdout, res
# Human lines moved to stderr instead of being lost or mixed into stdout.
assert "Result: cleaned=1 skipped=1 failed=0" in res.stderr and "Cleanup finished!" in res.stderr, res.stderr
# The saved report keeps the plan, as a text run's does, though --json never shows it.
saved = (state / "linux-cleaner/last-report.txt").read_text(encoding="utf-8")
assert "\nPlan: mode=clean risk=danger " in saved and "Plan: mode=" not in res.stderr, saved

# --yes-danger cleans it; the env mirror enables the same result object.
fill()
res = run(["--force", "--risk", "danger", "--yes-danger"], {"LINUX_CLEANER_JSON": "1"})
assert res.returncode == 0 and res.stdout == report(), res
assert json.loads(res.stdout)["cleaned"] == 2 and not danger_dir.exists(), res

# Quarantine with inline retention: still one object, retention outcome included.
fill()
res = run(["--force", "--trash", "--trash-keep-latest", "1", "--json"])
assert res.returncode == 0 and res.stdout == report(), res
data = json.loads(res.stdout)
assert data["retention_failed"] is False and data["quarantined_bytes"] > 0, data
assert data["quarantine_session"] and pathlib.Path(data["quarantine_session"]).is_dir(), data
assert "Retention failed: false" in res.stderr, res.stderr

# A skip gate still saves and prints its own result.
res = run(["--force", "--json"])
assert res.returncode == 0 and json.loads(res.stdout)["result"] == "nothing_to_clean" and res.stdout == report(), res

# A declined --clean summary saves nothing, so stdout stays empty (no older run's object).
fill()
before = report()
res = run(["--clean", "--json"], data="n\n")
assert res.returncode == 0 and res.stdout == "" and "Cleanup aborted." in res.stderr, res
assert (safe_dir / "payload").is_file() and report() == before, "declined run changed data or the report"

# --interactive stays refused before any mutation; --interactive --dry-run stays a preview.
for args, extra in ((["--interactive", "--json"], {}), (["--interactive"], {"LINUX_CLEANER_JSON": "1"})):
    res = run(args, extra)
    assert res.returncode == 1 and res.stdout == "" and "json is valid only with a cleanup run" in res.stderr, (args, res)
assert (safe_dir / "payload").is_file() and report() == before, "refused run changed data or the report"
res = run(["--interactive", "--dry-run", "--json"])
assert res.returncode == 0 and "total_reclaimable_bytes" in json.loads(res.stdout), res
assert (safe_dir / "payload").is_file(), "preview mutated data"

# Without --json the text run is unchanged: human result on stdout.
res = run(["--force"])
assert res.returncode == 0 and "Cleanup finished!" in res.stdout and "Result: cleaned=1" in res.stdout, res
assert not res.stdout.lstrip().startswith("{"), res

shutil.rmtree(root)
print("PASS: --json on a mutating cleanup prints only that run's --report --json object", flush=True)
JSON_CLEAN_RUN_PY
  echo -e "${RED}FAIL: JSON Mutating Cleanup Run failed.${NC}"
  exit 1
fi

# --json on a cleanup run that exits nonzero (a failed target, or a SIGTERM mid-run)
# still prints exactly one object: the saved report's --report --json.
for json_nonzero_case in "JSON Mutating Cleanup Run Failed Target" "JSON Mutating Cleanup Run Interrupted"; do
echo -e "\n${BOLD}Test Case: ${json_nonzero_case}${NC}"
if ! python3 - "$CLEANER_SH" "$TEST_ENV_DIR" "$json_nonzero_case" <<'JSON_CLEAN_NONZERO_PY'; then
import json, os, pathlib, shutil, signal, subprocess, sys, time

cleaner, test_env, case = sys.argv[1:]
case = case.removeprefix("JSON Mutating Cleanup Run ")
root = pathlib.Path(test_env) / "json_clean_nonzero"
shutil.rmtree(root, ignore_errors=True)
home, state, stub_bin = root / "home", root / "state", root / "bin"
safe_dir, uv_dir = home / ".cache/jnz_safe", home / ".cache/jnz_uv"
marker = root / "uv-started"
conf = root / "c.conf"
for d in (safe_dir, uv_dir, stub_bin):
    d.mkdir(parents=True)
(safe_dir / "payload").write_text("payload\n", encoding="utf-8")
(uv_dir / "payload").write_text("payload\n", encoding="utf-8")
conf.write_text(f"safe|JNZ Safe|{safe_dir}|safe fixture|0||\n"
                f"safe|JNZ UV Cache|{uv_dir}|uv fixture|0||action:uv_cache_prune\n", encoding="utf-8")
if case == "Failed Target":
    stub = "#!/usr/bin/env bash\nexit 1\n"
else:
    # Slow action: mark the start, then stay busy long enough for the signal to land.
    stub = f"#!/usr/bin/env bash\n: > '{marker}'\nsleep 5\nexit 0\n"
(stub_bin / "uv").write_text(stub, encoding="utf-8")
(stub_bin / "uv").chmod(0o755)
env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_", "JOURNAL_STREAM"))}
env.update(HOME=str(home), XDG_STATE_HOME=str(state), PATH=f"{stub_bin}:{env.get('PATH', '')}")
cmd = ["bash", cleaner, "--config", str(conf), "--clean", "--force", "--json"]

if case == "Failed Target":
    res = subprocess.run(cmd, env=env, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=60)
    rc, out, err = res.returncode, res.stdout, res.stderr
    expected_rc = 1
else:
    proc = subprocess.Popen(cmd, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE, text=True)
    deadline = time.monotonic() + 30
    while not marker.exists():
        assert proc.poll() is None, ("cleaner exited before the slow action started", proc.communicate())
        assert time.monotonic() < deadline, "slow uv stub never started"
        time.sleep(0.05)
    proc.send_signal(signal.SIGTERM)
    out, err = proc.communicate(timeout=60)
    rc = proc.returncode
    expected_rc = 143

assert rc == expected_rc, (rc, out, err)
assert out.count("\n") == 1 and out.startswith("{") and out.endswith("}\n"), (out, err)
data = json.loads(out)
rep = subprocess.run(["bash", cleaner, "--config", str(conf), "--report", "--json"], env=env,
                     stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=60)
assert rep.returncode == 0 and rep.stderr == "", rep
assert out == rep.stdout, (out, rep.stdout)
if case == "Failed Target":
    assert data["failed"] >= 1 and data["failed_target_ids"] == ["jnz_uv_cache"], data
    assert data["interrupted"] is None, data
else:
    assert data["interrupted"] == "SIGTERM", data
shutil.rmtree(root)
print(f"PASS: --json on a nonzero cleanup run ({case}) prints only that run's --report --json object", flush=True)
JSON_CLEAN_NONZERO_PY
  echo -e "${RED}FAIL: ${json_nonzero_case} failed.${NC}"
  exit 1
fi
done

# Restore, purge, and check-config are not JSON output modes. They leave the
# default DRY_RUN flag true, so the partner guard must reject them explicitly
# before restore/purge can mutate quarantine state.
setup_mock_env
json_qsession="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-01-01_00-00-00"
json_restore_dest="$MOCK_HOME/.cache/json-restore-dest"
mkdir -p "$json_qsession"
echo "quarantined" > "$json_qsession/payload"
printf 'full|payload|%s|false|%s|%s\n' \
  "$json_restore_dest" "$(id -u)" "$(id -g)" > "$json_qsession/quarantine.meta"

if run_test_case "Dry Run With Restore Preview" 0 "dry_run_restore.log" \
     --restore 2020-01-01_00-00-00 --dry-run; then
  if grep -Fxq "would restore  $json_restore_dest" "$TEST_ENV_DIR/dry_run_restore.log" \
     && grep -Fxq "Dry-run: nothing restored." "$TEST_ENV_DIR/dry_run_restore.log" \
     && [[ -f "$json_qsession/payload" && ! -e "$json_restore_dest" ]]; then
    echo -e "${GREEN}PASS: explicit --dry-run previews restore without moving quarantined data.${NC}"
  else
    echo -e "${RED}FAIL: explicit --dry-run with restore mutated data or returned the wrong error.${NC}"
    cat "$TEST_ENV_DIR/dry_run_restore.log"
    exit 1
  fi
else
  exit 1
fi

if run_test_case "Dry Run With Purge Preview" 0 "dry_run_purge.log" \
     --purge-sessions 2020-01-01_00-00-00 --force --dry-run; then
  if grep -Fxq "=== Would purge Quarantine Sessions ===" "$TEST_ENV_DIR/dry_run_purge.log" \
     && grep -qE '^  2020-01-01_00-00-00  size=.' "$TEST_ENV_DIR/dry_run_purge.log" \
     && ! grep -q 'Permanently delete\|Purged ' "$TEST_ENV_DIR/dry_run_purge.log" \
     && [[ -f "$json_qsession/payload" ]]; then
    echo -e "${GREEN}PASS: explicit --dry-run previews purge without deleting the session.${NC}"
  else
    echo -e "${RED}FAIL: explicit --dry-run with purge mutated data or returned the wrong preview.${NC}"
    cat "$TEST_ENV_DIR/dry_run_purge.log"
    exit 1
  fi
else
  exit 1
fi

if run_test_case "Dry Run Before Restore Preview" 0 "dry_run_before_restore.log" \
     --dry-run --restore 2020-01-01_00-00-00 \
   && run_test_case "Dry Run Before Purge Preview" 0 "dry_run_before_purge.log" \
     --force --dry-run --purge-sessions 2020-01-01_00-00-00; then
  if grep -Fxq "would restore  $json_restore_dest" "$TEST_ENV_DIR/dry_run_before_restore.log" \
     && grep -Fxq "Dry-run: nothing restored." "$TEST_ENV_DIR/dry_run_before_restore.log" \
     && grep -Fxq "=== Would purge Quarantine Sessions ===" "$TEST_ENV_DIR/dry_run_before_purge.log" \
     && grep -qE '^  2020-01-01_00-00-00  size=.' "$TEST_ENV_DIR/dry_run_before_purge.log" \
     && ! grep -q 'Permanently delete\|Purged ' "$TEST_ENV_DIR/dry_run_before_purge.log" \
     && [[ -f "$json_qsession/payload" && ! -e "$json_restore_dest" ]]; then
    echo -e "${GREEN}PASS: explicit --dry-run previews restore and purge in either mode-argument position.${NC}"
  else
    echo -e "${RED}FAIL: reverse-position --dry-run restore/purge mutated quarantined data.${NC}"
    exit 1
  fi
else
  exit 1
fi

# Restore previews preserve payload, recovery metadata, retention age, and lock state.
python3 - "$CLEANER_SH" <<'RESTORE_PREVIEW_PY'
import hashlib, os, pathlib, subprocess, sys, tempfile

cleaner = sys.argv[1]
with tempfile.TemporaryDirectory(prefix="cleaner-restore-preview-") as directory:
    root = pathlib.Path(directory)
    home = root / "home"
    config = root / "cleaner.conf"
    names = ("conflict", "ready", "already", "missing")
    for name in names:
        target = home / name
        target.mkdir(parents=True)
        (target / "payload").write_text(name + "\n")
    config.write_text("".join(f"safe|{name}|$HOME/{name}|preview|0||\n" for name in names))
    env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
    env.update(HOME=str(home), XDG_STATE_HOME=str(home / "state"), NO_COLOR="1")
    result = subprocess.run([cleaner, "--config", str(config), "--trash", "--force"],
                            env=env, capture_output=True, text=True, timeout=20)
    assert result.returncode == 0, result
    session, = (home / ".cache/linux-cleaner/quarantine").iterdir()
    meta = session / "quarantine.meta"
    records = [line.split("|") for line in meta.read_text().splitlines() if line and not line.startswith("#")]
    assert len(records) == len(names), records
    for record in records:
        if pathlib.Path(record[2]).name in ("already", "missing"):
            payload = session / record[1]
            (payload / "payload").unlink()
            payload.rmdir()
        record[3] = "true"  # Privileged records must never invoke sudo during preview.
    for name in ("conflict", "already"):
        (home / name).mkdir()
        (home / name / "new-data").write_text("keep destination\n")
    expected = {name: status for name, status in zip(names, ("conflict", "would restore", "already restored", "missing"))}
    for name, status in (("aged-ready", "would restore"), ("aged-conflict", "conflict"),
                         ("aged-symlink", "conflict"), ("aged-parent-symlink", "conflict"),
                         ("aged-file-root", "conflict"), ("aged-file-parent", "conflict"),
                         ("aged-complete", "already restored")):
        staging = session / name
        staging.mkdir()
        original = home / name
        if name != "aged-complete":
            (staging / "nested").mkdir()
            (staging / "nested/file").write_text("old data\n")
        if name == "aged-conflict":
            (original / "nested").mkdir(parents=True)
            (original / "nested/file").write_text("new data\n")
        elif name == "aged-symlink":
            original.symlink_to(home / "absent", target_is_directory=True)
        elif name == "aged-parent-symlink":
            original.mkdir()
            (original / "nested").symlink_to(home / "absent", target_is_directory=True)
        elif name == "aged-file-root":
            original.write_text("a file where the target directory was\n")
        elif name == "aged-file-parent":
            original.mkdir()
            (original / "nested").write_text("a file where a parent directory is needed\n")
        record_type = "aged-restored" if name == "aged-complete" else "aged"
        records.append([record_type, name, str(original), "true", str(os.getuid()), str(os.getgid())])
        expected[name] = status
    (home / "bogus").mkdir()
    (session / "bogus").mkdir()
    records.append(["bogus", "bogus", str(home / "bogus"), "true", str(os.getuid()), str(os.getgid())])
    expected["bogus"] = "unknown type"
    # A missing payload is reported before an unknown type, as the real restore does.
    records.append(["bogus", "bogus-gone", str(home / "bogus-gone"), "true", str(os.getuid()), str(os.getgid())])
    expected["bogus-gone"] = "missing"
    meta.write_text("\n".join("|".join(record) for record in records) + "\n")
    os.utime(session, (1577836800, 1577836800))
    lock = home / ".cache/linux-cleaner/cleaner.lock"
    lock.unlink(missing_ok=True)
    bindir = root / "bin"
    bindir.mkdir()
    trace = root / "forbidden-calls"
    for command in ("sudo", "mv", "cp", "rm", "mkdir", "rmdir", "chown", "touch", "mktemp", "flock"):
        stub = bindir / command
        stub.write_text('#!/bin/sh\nprintf "%s\\n" "$0" >> "$RESTORE_PREVIEW_TRACE"\nexit 99\n')
        stub.chmod(0o755)
    env.update(PATH=str(bindir) + ":" + env["PATH"], RESTORE_PREVIEW_TRACE=str(trace))

    def snapshot(path):
        listing = subprocess.check_output(["find", str(path), "-printf", "%P|%y|%m|%s|%T@|%l\n"])
        checksums = {str(p.relative_to(path)): hashlib.sha256(p.read_bytes()).hexdigest()
                     for p in path.rglob("*") if p.is_file() and not p.is_symlink()}
        return sorted(listing.splitlines()), checksums

    before = snapshot(home)
    meta_before, mtime_before = meta.read_bytes(), session.stat().st_mtime_ns
    cases = [
        ("all outcomes after trash", ["--restore", "latest", "--dry-run"], expected, 0),
        ("dry-run first", ["--dry-run", "--restore", session.name], expected, 0),
        ("substring selector", ["--restore", "latest", "--dry-run", "--only", "ready"],
         {name: status for name, status in expected.items() if "ready" in str(home / name)}, 0),
        ("exact selector", ["--restore", "latest", "--dry-run", "--only-exact", str(home / "ready")],
         {"ready": "would restore"}, 0),
        ("unmatched selector", ["--restore", "latest", "--dry-run", "--only-exact", str(home / "absent")], {}, 1),
    ]
    for label, args, selected, status in cases:
        result = subprocess.run([cleaner, "--log", str(home / "preview.log")] + args,
                                env=env, capture_output=True, text=True, timeout=20)
        assert result.returncode == status, (label, result)
        lines = result.stdout.splitlines()
        outcomes = [line for line in lines if line.startswith(("would restore  ", "conflict  ", "already restored  ", "missing  ", "unknown type  "))]
        assert sorted(outcomes) == sorted(f"{value}  {home / name}" for name, value in selected.items()), (label, result)
        if status == 0:
            assert lines[-1] == "Dry-run: nothing restored.", (label, result)
        else:
            assert "No quarantined target" in result.stderr, (label, result)
        assert snapshot(home) == before, (label, "tree listing or checksums changed")
        assert meta.read_bytes() == meta_before, (label, "metadata bytes changed")
        assert session.stat().st_mtime_ns == mtime_before, (label, "session mtime changed")
        assert not lock.exists() and not trace.exists(), (label, "lock or mutation call")
        print("PASS: Restore Preview " + label, flush=True)

    # A fresh HOME has no cleanup-created lock to reuse.
    fresh = root / "fresh-home"
    fresh_session = fresh / ".cache/linux-cleaner/quarantine" / session.name
    fresh_session.mkdir(parents=True)
    (fresh_session / "payload").write_text("keep quarantined\n")
    (fresh_session / "quarantine.meta").write_text(f"full|payload|{fresh}/destination|true|0|0\n")
    fresh_before = snapshot(fresh)
    result = subprocess.run([cleaner, "--restore", "latest", "--dry-run", "--lock-wait", "1"],
                            env=env | {"HOME": str(fresh)}, capture_output=True, text=True, timeout=20)
    assert result.returncode == 0 and f"would restore  {fresh}/destination" in result.stdout, result
    assert snapshot(fresh) == fresh_before and not trace.exists(), "fresh HOME changed or mutation tool called"
    assert not (fresh / ".cache/linux-cleaner/cleaner.lock").exists(), "preview created a lock"
    print("PASS: Restore Preview Fresh HOME Has No Lock", flush=True)
RESTORE_PREVIEW_PY

if run_test_case "JSON With Restore Rejected" 1 "json_restore.log" \
     --restore 2020-01-01_00-00-00 --json; then
  if grep -q "json is valid only" "$TEST_ENV_DIR/json_restore.log" \
     && [[ -f "$json_qsession/payload" && ! -e "$json_restore_dest" ]]; then
    echo -e "${GREEN}PASS: --restore with --json was rejected before moving quarantined data.${NC}"
  else
    echo -e "${RED}FAIL: --restore with --json mutated data or returned the wrong error.${NC}"
    cat "$TEST_ENV_DIR/json_restore.log"
    exit 1
  fi
else
  exit 1
fi

echo -e "\n${BOLD}Test Case: Restore Dry Run JSON Preview${NC}"
if ! python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'RESTORE_DRY_JSON_PY'; then
import fcntl, json, os, pathlib, subprocess, sys

cleaner, test_env = sys.argv[1:]
te = pathlib.Path(test_env)
home = te / "restore_json_home"
q_base = home / ".cache/linux-cleaner/quarantine"
sess = q_base / "2026-01-01_00-00-00"
sess.mkdir(parents=True, exist_ok=True)

# 1. would_restore (full)
(sess / "full_ok").mkdir(parents=True, exist_ok=True)
(sess / "full_ok/f.txt").write_text("ok\n", encoding="utf-8")
dest_ok = home / "dest_ok"

# 2. conflict (full target already exists at dest)
(sess / "full_conf").mkdir(parents=True, exist_ok=True)
(sess / "full_conf/f.txt").write_text("conf\n", encoding="utf-8")
dest_conf = home / "dest_conf"
dest_conf.mkdir(parents=True, exist_ok=True)

# 3. already_restored (full missing in session while dest exists) and aged-restored
dest_already = home / "dest_already"
dest_already.mkdir(parents=True, exist_ok=True)
dest_aged_done = home / "dest_aged_done"

# 4. missing (full payload absent in session and dest)
dest_missing = home / "dest_missing"

# 5. unknown_type
(sess / "weird_0").write_text("weird\n", encoding="utf-8")
dest_unknown = home / "dest_unknown"

# 6. invalid_record (traversal relative path & bogus use_sudo)
dest_bad = home / "dest_bad"

meta = sess / "quarantine.meta"
meta.write_text(
    "\n".join([
        f"full|full_ok|{dest_ok}|false||",
        f"full|full_conf|{dest_conf}|false||",
        f"full|full_done|{dest_already}|false||",
        f"aged-restored|aged_done|{dest_aged_done}|false||",
        f"full|full_miss|{dest_missing}|true|0|0",
        f"alien|weird_0|{dest_unknown}|false||",
        f"full|../escape|{dest_bad}|maybe||",
    ]) + "\n",
    encoding="utf-8",
)
fixed_ts = 1767225600
os.utime(sess, (fixed_ts, fixed_ts))

env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
env["HOME"] = str(home)

def snap_dir():
    out = {}
    for p in sorted(home.rglob("*")):
        rel = str(p.relative_to(home))
        out[rel] = ("d", p.stat().st_mtime_ns) if p.is_dir() else ("f", p.read_bytes(), p.stat().st_mtime_ns)
    return out

before = snap_dir()

# Check --dry-run --json, LINUX_CLEANER_JSON=1, and inherited LINUX_CLEANER_FORCE=1 with --dry-run.
for args, extra in (
    (["--restore", "latest", "--dry-run", "--json"], {}),
    (["--restore", "2026-01-01_00-00-00", "--dry-run"], {"LINUX_CLEANER_JSON": "1"}),
    (["--restore", "latest", "--dry-run", "--json"], {"LINUX_CLEANER_FORCE": "1"}),
):
    res = subprocess.run(["bash", cleaner] + args, env=env | extra, capture_output=True, text=True, timeout=20)
    assert res.returncode == 0 and res.stderr == "", (args, extra, res)
    d = json.loads(res.stdout)
    assert d["session"] == "2026-01-01_00-00-00", d
    assert d["session_mtime"] == fixed_ts and d["held"] is False, d
    assert d["unrecorded_entry_count"] == 0, d
    assert d["problem_record_count"] == 3 and d["healthy"] is False, d
    assert d["selector"] is None and d["selector_mode"] is None, d
    assert d["counts"] == {
        "would_restore": 1,
        "already_restored": 2,
        "missing": 1,
        "unknown_type": 1,
        "conflict": 1,
        "invalid_record": 1,
    }, d
    statuses = [r["status"] for r in d["records"]]
    assert statuses == [
        "would_restore",
        "conflict",
        "already_restored",
        "already_restored",
        "missing",
        "unknown_type",
        "invalid_record",
    ], statuses
    assert d["records"][4]["use_sudo"] is True, d["records"][4]
    assert d["records"][6]["use_sudo"] is None, d["records"][6]
    assert d["records"][0]["relative_path"] == "full_ok", d["records"][0]
    assert not (home / ".cache/linux-cleaner/cleaner.lock").exists()

assert snap_dir() == before, "restore JSON preview modified home state or session mtime"

# Held session status and selector filtering (--only & --only-exact), plus locklessness under active flock.
(sess / ".hold").write_text("", encoding="utf-8")
os.utime(sess, (fixed_ts, fixed_ts))
lock = home / ".cache/linux-cleaner/cleaner.lock"
lock.write_text("held externally\n", encoding="utf-8")

def snap_quarantine():
    out = {}
    for p in sorted(q_base.rglob("*")):
        rel = str(p.relative_to(q_base))
        out[rel] = ("d", p.stat().st_mtime_ns) if p.is_dir() else ("f", p.read_bytes(), p.stat().st_mtime_ns)
    return out

before_q = snap_quarantine()
with lock.open("r+") as fh:
    fcntl.flock(fh, fcntl.LOCK_EX | fcntl.LOCK_NB)
    res_only = subprocess.run(
        ["bash", cleaner, "--restore", "latest", "--only", "dest_ok", "--dry-run", "--json", "--lock-wait", "1"],
        env=env, capture_output=True, text=True, timeout=20,
    )
    assert res_only.returncode == 0 and res_only.stderr == "", res_only
    d_only = json.loads(res_only.stdout)
    assert d_only["held"] is True and d_only["selector"] == "dest_ok" and d_only["selector_mode"] == "--only", d_only
    assert d_only["problem_record_count"] == 3 and d_only["healthy"] is False, d_only
    assert len(d_only["records"]) == 1 and d_only["records"][0]["status"] == "would_restore", d_only

    res_exact = subprocess.run(
        ["bash", cleaner, "--restore", "latest", "--only-exact", str(dest_conf), "--dry-run", "--json"],
        env=env, capture_output=True, text=True, timeout=20,
    )
    assert res_exact.returncode == 0 and res_exact.stderr == "", res_exact
    d_exact = json.loads(res_exact.stdout)
    assert d_exact["selector"] == str(dest_conf) and d_exact["selector_mode"] == "--only-exact", d_exact
    assert d_exact["counts"]["conflict"] == 1 and len(d_exact["records"]) == 1, d_exact

    res_none = subprocess.run(
        ["bash", cleaner, "--restore", "latest", "--only-exact", str(home / "no_match"), "--dry-run", "--json"],
        env=env, capture_output=True, text=True, timeout=20,
    )
    assert res_none.returncode == 1 and res_none.stdout == "" and "matches" in res_none.stderr, res_none

    # Mutating --restore combinations still reject --json.
    for bad_args, extra in (
        (["--restore", "latest", "--dry-run", "--force", "--json"], {}),
        (["--restore", "latest", "--dry-run", "--clean", "--json"], {}),
        (["--restore", "latest", "--json"], {}),
        (["--restore", "latest"], {"LINUX_CLEANER_JSON": "1"}),
    ):
        res_bad = subprocess.run(["bash", cleaner] + bad_args, env=env | extra, capture_output=True, text=True, timeout=20)
        assert res_bad.returncode == 1 and res_bad.stdout == "" and "json is valid only" in res_bad.stderr, (bad_args, extra, res_bad)

assert snap_quarantine() == before_q, "restore JSON preview under flock modified quarantine state or mtime"

# Clean session text preview prints date=<mtime> and held in the header and no unrecorded warning;
# unrecorded payload entries are exposed in both JSON (unrecorded_entry_count) and text mode before the closing note.
def strip_ansi(s):
    import re
    return re.sub(r"\x1b\[[0-9;]*m", "", s)

def fmt_mdate(p):
    return subprocess.check_output(["stat", "-c", "%y", str(p)], text=True).split(".")[0]

res_txt_clean = subprocess.run(
    ["bash", cleaner, "--restore", "latest", "--dry-run"],
    env=env, capture_output=True, text=True, timeout=20,
)
assert res_txt_clean.returncode == 0, res_txt_clean
assert "unrecorded" not in res_txt_clean.stdout.lower(), res_txt_clean.stdout
txt_clean_lines = res_txt_clean.stdout.splitlines()
assert strip_ansi(txt_clean_lines[0]) == f"=== Restoring from Quarantine Session: 2026-01-01_00-00-00  date={fmt_mdate(sess)}  held ===", txt_clean_lines[0]
assert any("Warning: 3 problem record(s) in this session" in l for l in txt_clean_lines), txt_clean_lines
assert txt_clean_lines[-1] == "Dry-run: nothing restored.", txt_clean_lines

(sess / "stray_payload.bin").write_text("unrecorded\n", encoding="utf-8")
(sess / ".hidden_stray").mkdir()
os.utime(sess, (fixed_ts, fixed_ts))
before_unrec = snap_quarantine()

res_unrec_json = subprocess.run(
    ["bash", cleaner, "--restore", "latest", "--dry-run", "--json"],
    env=env, capture_output=True, text=True, timeout=20,
)
assert res_unrec_json.returncode == 0 and res_unrec_json.stderr == "", res_unrec_json
d_unrec = json.loads(res_unrec_json.stdout)
assert d_unrec["unrecorded_entry_count"] == 2 and d_unrec["problem_record_count"] == 3 and d_unrec["healthy"] is False and d_unrec["counts"]["would_restore"] == 1, d_unrec

res_unrec_only = subprocess.run(
    ["bash", cleaner, "--restore", "latest", "--only", "dest_ok", "--dry-run", "--json"],
    env=env, capture_output=True, text=True, timeout=20,
)
assert res_unrec_only.returncode == 0 and res_unrec_only.stderr == "", res_unrec_only
d_unrec_only = json.loads(res_unrec_only.stdout)
assert d_unrec_only["unrecorded_entry_count"] == 2 and d_unrec_only["problem_record_count"] == 3 and d_unrec_only["healthy"] is False, d_unrec_only

res_unrec_txt = subprocess.run(
    ["bash", cleaner, "--restore", "latest", "--dry-run"],
    env=env, capture_output=True, text=True, timeout=20,
)
assert res_unrec_txt.returncode == 0, res_unrec_txt
unrec_lines = res_unrec_txt.stdout.splitlines()
assert any("Warning: 2 unrecorded quarantine payload entry(s)" in l for l in unrec_lines), unrec_lines
assert any("Warning: 3 problem record(s) in this session" in l for l in unrec_lines), unrec_lines
assert unrec_lines[-1] == "Dry-run: nothing restored.", unrec_lines
assert snap_quarantine() == before_unrec, "restore preview with unrecorded entries modified quarantine state"

# Healthy session reports problem_record_count=0, healthy=true, and no problem warning in text mode.
sess_ok = q_base / "2026-01-02_00-00-00"
(sess_ok / "ok_item").mkdir(parents=True, exist_ok=True)
(sess_ok / "ok_item/f.txt").write_text("healthy\n", encoding="utf-8")
(sess_ok / "quarantine.meta").write_text(f"full|ok_item|{home / 'dest_healthy'}|false||\n", encoding="utf-8")
res_ok_json = subprocess.run(
    ["bash", cleaner, "--restore", "2026-01-02_00-00-00", "--dry-run", "--json"],
    env=env, capture_output=True, text=True, timeout=20,
)
assert res_ok_json.returncode == 0 and res_ok_json.stderr == "", res_ok_json
d_ok = json.loads(res_ok_json.stdout)
assert d_ok["problem_record_count"] == 0 and d_ok["healthy"] is True and d_ok["unrecorded_entry_count"] == 0, d_ok
res_ok_txt = subprocess.run(
    ["bash", cleaner, "--restore", "2026-01-02_00-00-00", "--dry-run"],
    env=env, capture_output=True, text=True, timeout=20,
)
assert res_ok_txt.returncode == 0 and res_ok_txt.stderr == "", res_ok_txt
ok_txt_lines = res_ok_txt.stdout.splitlines()
assert strip_ansi(ok_txt_lines[0]) == f"=== Restoring from Quarantine Session: 2026-01-02_00-00-00  date={fmt_mdate(sess_ok)} ===", ok_txt_lines[0]
assert "problem record" not in res_ok_txt.stdout.lower() and "corrupted" not in res_ok_txt.stdout.lower(), res_ok_txt.stdout
assert ok_txt_lines[-1] == "Dry-run: nothing restored.", res_ok_txt.stdout
print("PASS: Restore Dry Run JSON Preview handles all statuses, holds, selectors, unrecorded entries, health audit, and mutating rejections", flush=True)
RESTORE_DRY_JSON_PY
  echo -e "${RED}FAIL: Restore Dry Run JSON Preview failed.${NC}"
  exit 1
fi

if LINUX_CLEANER_JSON=1 run_test_case "JSON Env With Purge Rejected" 1 "json_purge.log" \
     --purge-sessions 2020-01-01_00-00-00 --force; then
  if grep -q "json is valid only" "$TEST_ENV_DIR/json_purge.log" \
     && [[ -d "$json_qsession" ]]; then
    echo -e "${GREEN}PASS: LINUX_CLEANER_JSON blocked purge before deleting the session.${NC}"
  else
    echo -e "${RED}FAIL: LINUX_CLEANER_JSON did not block purge before mutation.${NC}"
    cat "$TEST_ENV_DIR/json_purge.log"
    exit 1
  fi
else
  exit 1
fi

echo -e "\n${BOLD}Test Case: Check Config JSON Output${NC}"
if ! python3 - "$CLEANER_SH" "$SCRIPT_DIR/cleaner.conf" "$TEST_ENV_DIR" "$MOCK_HOME" <<'CHECK_CFG_JSON_PY'; then
import json, os, pathlib, shutil, subprocess, sys

cleaner, shipped_conf, test_env, home = sys.argv[1:]
te = pathlib.Path(test_env)
work = te / "check_cfg_json"
work.mkdir(parents=True, exist_ok=True)
home_p = pathlib.Path(home)

base_env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
base_env.update(HOME=home, XDG_CONFIG_HOME=str(work / "empty_xdg"))

def run_cc(args, extra_env=None, cmd=cleaner, cwd=None):
    env = dict(base_env)
    if extra_env:
        env.update(extra_env)
    return subprocess.run(
        ["bash", cmd, "--check-config"] + args,
        env=env,
        cwd=cwd,
        capture_output=True,
        text=True,
        timeout=20,
    )

# 1. Shipped cleaner.conf (46 targets, explicit relative path)
res_ship = run_cc(["--config", "cleaner.conf", "--json"], cwd=str(pathlib.Path(cleaner).parent))
assert res_ship.returncode == 0 and res_ship.stderr == "", res_ship
d_ship = json.loads(res_ship.stdout)
assert d_ship["valid"] is True and d_ship["status"] == "ok", d_ship
assert d_ship["config_file"] == "cleaner.conf" and d_ship["source"] == "explicit", d_ship
assert d_ship["targets_count"] == 46 and d_ship["protect_count"] == 0, d_ship
assert d_ship["include_files"] == ["cleaner.conf"] and d_ship["searched"] == [], d_ship
assert d_ship["error"] is None and d_ship["error_file"] is None and d_ship["error_line"] is None, d_ship

# 2. XDG discovery + LINUX_CLEANER_JSON=1 + diamond includes + protect lines
xdg_root = work / "xdg"
xdg_dir = xdg_root / "linux-cleaner"
xdg_dir.mkdir(parents=True, exist_ok=True)
shared_inc = work / "shared.conf"
inc_a = work / "inc_a.conf"
inc_b = work / "inc_b.conf"
xdg_conf = xdg_dir / "cleaner.conf"
shared_inc.write_text("protect|$HOME/shared_keep\nsafe|Shared Target|$HOME/s|desc|0||\n", encoding="utf-8")
inc_a.write_text(f"include|{shared_inc}\nsafe|Target A|$HOME/a|desc|0||\n", encoding="utf-8")
inc_b.write_text(f"include|{shared_inc}\n# comment only\n", encoding="utf-8")
xdg_conf.write_text(
    f"include|{inc_a}\ninclude|{inc_b}\nprotect|$HOME/top_keep\nmedium|Top Target|$HOME/t|desc|7||\n",
    encoding="utf-8",
)

for args, extra in (
    (["--json"], {"XDG_CONFIG_HOME": str(xdg_root)}),
    ([], {"XDG_CONFIG_HOME": str(xdg_root), "LINUX_CLEANER_JSON": "1"}),
):
    res_xdg = run_cc(args, extra_env=extra)
    assert res_xdg.returncode == 0 and res_xdg.stderr == "", res_xdg
    d_xdg = json.loads(res_xdg.stdout)
    assert d_xdg["valid"] is True and d_xdg["status"] == "ok", d_xdg
    assert d_xdg["source"] == "XDG" and d_xdg["config_file"] == str(xdg_conf), d_xdg
    assert d_xdg["targets_count"] == 4 and d_xdg["protect_count"] == 3, d_xdg
    assert d_xdg["include_files"] == [str(xdg_conf), str(inc_a), str(shared_inc), str(inc_b)], d_xdg
    assert d_xdg["searched"] == [str(xdg_conf)], d_xdg
    assert d_xdg["error"] is None and d_xdg["error_file"] is None and d_xdg["error_line"] is None, d_xdg

# Naming a discovery candidate through the CLI or environment skips the search.
for args, env, path in (
    (["--config", shipped_conf], {}, shipped_conf),
    ([], {"XDG_CONFIG_HOME": str(xdg_root), "LINUX_CLEANER_CONFIG": str(xdg_conf)}, str(xdg_conf)),
):
    res = run_cc([*args, "--json"], env)
    assert res.returncode == 0 and res.stderr == "", res
    selected = json.loads(res.stdout)
    assert selected["config_file"] == path and selected["source"] == "explicit" and selected["searched"] == [], selected

# Non-JSON text mode remains unchanged.
res_txt = run_cc(["--config", str(xdg_conf)])
assert res_txt.returncode == 0 and res_txt.stdout == f"OK: 4 targets in {xdg_conf}\n", res_txt

# 3. Checkout fallback source when XDG and /etc are absent
if not pathlib.Path("/etc/linux-cleaner/cleaner.conf").exists():
    res_chk = run_cc(["--json"])
    assert res_chk.returncode == 0 and res_chk.stderr == "", res_chk
    d_chk = json.loads(res_chk.stdout)
    assert d_chk["valid"] is True and d_chk["source"] == "checkout", d_chk
    assert d_chk["targets_count"] == 46 and len(d_chk["searched"]) == 3, d_chk

    no_chk_dir = work / "no_checkout"
    no_chk_dir.mkdir(parents=True, exist_ok=True)
    isolated_cleaner = no_chk_dir / "cleaner.sh"
    shutil.copy2(cleaner, isolated_cleaner)
    res_miss_disc = run_cc(["--json"], cmd=str(isolated_cleaner))
    assert res_miss_disc.returncode == 1 and res_miss_disc.stderr == "", res_miss_disc
    d_md = json.loads(res_miss_disc.stdout)
    assert d_md["valid"] is False and d_md["status"] == "not_found" and d_md["source"] == "checkout", d_md
    assert len(d_md["searched"]) == 3 and d_md["error_line"] is None and "not found" in d_md["error"], d_md

# 4. Explicit missing config (not_found) & unreadable config (not_readable)
missing_cfg = work / "does_not_exist.conf"
res_miss = run_cc(["--config", str(missing_cfg), "--json"])
assert res_miss.returncode == 1 and res_miss.stderr == "", res_miss
d_miss = json.loads(res_miss.stdout)
assert d_miss["valid"] is False and d_miss["status"] == "not_found", d_miss
assert d_miss["source"] == "explicit" and d_miss["config_file"] == str(missing_cfg), d_miss
assert d_miss["targets_count"] == 0 and d_miss["protect_count"] == 0, d_miss
assert d_miss["include_files"] == [] and d_miss["searched"] == [], d_miss
assert d_miss["error_file"] == str(missing_cfg) and d_miss["error_line"] is None, d_miss
assert "not found" in d_miss["error"], d_miss

if os.geteuid() != 0:
    unr_cfg = work / "unreadable.conf"
    unr_cfg.write_text("safe|U|$HOME/u|desc|0||\n", encoding="utf-8")
    unr_cfg.chmod(0)
    try:
        res_unr = run_cc(["--config", str(unr_cfg), "--json"])
        assert res_unr.returncode == 1 and res_unr.stderr == "", res_unr
        d_unr = json.loads(res_unr.stdout)
        assert d_unr["valid"] is False and d_unr["status"] == "not_readable", d_unr
        assert d_unr["config_file"] == str(unr_cfg) and d_unr["source"] == "explicit", d_unr
        assert d_unr["include_files"] == [] and d_unr["error_file"] == str(unr_cfg) and d_unr["error_line"] is None, d_unr
        assert "not readable" in d_unr["error"], d_unr
    finally:
        unr_cfg.chmod(0o644)

# 5. Schema error inside included file & include-walk error
bad_child = work / "bad_child.conf"
bad_child.write_text("# header\nsafe|Bad||desc|0||\n", encoding="utf-8")
bad_top = work / "bad_top.conf"
bad_top.write_text(f"safe|Good|$HOME/g|desc|0||\ninclude|{bad_child}\n", encoding="utf-8")
res_inv = run_cc(["--config", str(bad_top), "--json"])
assert res_inv.returncode == 1 and res_inv.stderr == "", res_inv
d_inv = json.loads(res_inv.stdout)
assert d_inv["valid"] is False and d_inv["status"] == "invalid", d_inv
assert d_inv["targets_count"] == 0 and d_inv["protect_count"] == 0, d_inv
assert d_inv["include_files"] == [str(bad_top), str(bad_child)], d_inv
assert d_inv["error_file"] == str(bad_child) and d_inv["error_line"] == 2, d_inv
assert "PATH (field 3) is empty" in d_inv["error"] and "\x1b" not in d_inv["error"], d_inv

bad_inc = work / "bad_inc.conf"
bad_inc.write_text("safe|Good|$HOME/g|desc|0||\ninclude|/nonexistent/check_cfg_sub.conf\n", encoding="utf-8")
res_bi = run_cc(["--config", str(bad_inc), "--json"])
assert res_bi.returncode == 1 and res_bi.stderr == "", res_bi
d_bi = json.loads(res_bi.stdout)
assert d_bi["valid"] is False and d_bi["status"] == "invalid", d_bi
assert d_bi["include_files"] == [str(bad_inc)], d_bi
assert d_bi["error_file"] == str(bad_inc) and d_bi["error_line"] == 2, d_bi
assert "does not exist" in d_bi["error"] and "\x1b" not in d_bi["error"], d_bi

# 6. Unknown risk error attribution preserves file & line without stderr leak
bad_risk = work / "bad_risk.conf"
bad_risk.write_text("bogus|BadRisk|$HOME/r|desc|0||\n", encoding="utf-8")
res_br = run_cc(["--config", str(bad_risk), "--json"])
assert res_br.returncode == 1 and res_br.stderr == "", res_br
d_br = json.loads(res_br.stdout)
assert d_br["valid"] is False and d_br["status"] == "invalid", d_br
assert d_br["error_file"] == str(bad_risk) and d_br["error_line"] == 1, d_br
assert "Unknown risk level" in d_br["error"] and "\x1b" not in d_br["error"], d_br

assert not (home_p / ".cache/linux-cleaner/cleaner.lock").exists(), "--check-config --json created a lock"
print("PASS: Check Config JSON Output covers valid, includes, protect, sources, not_found, not_readable, and invalid errors", flush=True)
CHECK_CFG_JSON_PY
  echo -e "${RED}FAIL: Check Config JSON Output failed.${NC}"
  exit 1
fi

if run_test_case "Force Overrides Earlier Dry Run for Purge" 0 "dry_run_force_purge.log" \
     --dry-run --purge-sessions 2020-01-01_00-00-00 --force; then
  if [[ ! -d "$json_qsession" ]]; then
    echo -e "${GREEN}PASS: a later --force preserves cleanup-flag precedence for purge.${NC}"
  else
    echo -e "${RED}FAIL: a later --force did not override the earlier --dry-run for purge.${NC}"
    cat "$TEST_ENV_DIR/dry_run_force_purge.log"
    exit 1
  fi
else
  exit 1
fi

# The command a preview suggests must ask before it deletes, even when the previewed
# --env-file holds LINUX_CLEANER_FORCE=1 as the daily timer's does.
echo -e "\n${BOLD}Test Case: Dry Run Next Asks Despite Forced Env File${NC}"
next_force="$TEST_ENV_DIR/next-force"
mkdir -p "$next_force/home" "$next_force/cache"
echo keep > "$next_force/cache/file"
mkdir -p "$next_force/odd"
echo keep > "$next_force/odd/file"
printf 'safe|Forced|%s/cache|Forced profile|0||\nsafe|-f|%s/odd|Named like an option|0||\n' "$next_force" "$next_force" > "$next_force/c.conf"
printf 'LINUX_CLEANER_FORCE=1\nLINUX_CLEANER_MIN_AGE=0\nLINUX_CLEANER_NO_SUDO=1\n' > "$next_force/forced.env"
printf 'LINUX_CLEANER_NO_SUDO=1\n' > "$next_force/asking.env"
next_force_run() {
  HOME="$next_force/home" XDG_CONFIG_HOME="$next_force/home/.config" XDG_STATE_HOME="$next_force/home/.local/state" "$CLEANER_SH" "$@"
}
next_force_run --config "$next_force/c.conf" --env-file "$next_force/forced.env" --dry-run > "$next_force/forced.log" 2>&1
next_force_run --config "$next_force/c.conf" --env-file "$next_force/asking.env" --dry-run > "$next_force/asking.log" 2>&1
LINUX_CLEANER_FORCE=1 next_force_run --config "$next_force/c.conf" --dry-run > "$next_force/ambient.log" 2>&1
LINUX_CLEANER_FORCE=1 next_force_run --config "$next_force/c.conf" --force --dry-run > "$next_force/typed.log" 2>&1
next_force_run --config "$next_force/c.conf" --env-file "$next_force/forced.env" --only-target-exact -f --dry-run > "$next_force/odd.log" 2>&1
next_force_line=$(grep -A1 -F "Next: run" "$next_force/forced.log" | tail -n 1)
next_force_argv=()
eval "next_force_argv=($next_force_line)"
next_force_replay=0
printf 'n\nn\n' | next_force_run "${next_force_argv[@]:1}" > "$next_force/replay.log" 2>&1 || next_force_replay=$?
if [[ "$next_force_replay" -eq 0 && -f "$next_force/cache/file" ]] \
   && [[ "${next_force_argv[2]:-}" == --env-file && "${next_force_argv[3]:-}" == "$next_force/forced.env" && "${next_force_argv[-1]}" == --interactive ]] \
   && grep -qF "Clean target 'Forced'" "$next_force/replay.log" \
   && grep -qF "Result: cleaned=0 skipped=2 failed=0" "$next_force/replay.log" \
   && grep -qF -- "--clean --env-file " "$next_force/asking.log" \
   && ! grep -qF -- "--interactive" "$next_force/typed.log" \
   && [[ "$(grep -A1 -F "Next: run" "$next_force/odd.log" | tail -n 1)" == *" --only-target-exact -f --interactive" ]] \
   && ! grep -qF -- "--interactive" "$next_force/asking.log" \
   && [[ "$(grep -A1 -F "Next: run" "$next_force/ambient.log" | tail -n 1)" == *" --interactive" ]]; then
  echo -e "${GREEN}PASS: the suggested command asks first when force comes from the environment.${NC}"
else
  echo -e "${RED}FAIL: the suggested command deletes without asking (replay rc=$next_force_replay).${NC}"
  cat "$next_force/forced.log" "$next_force/replay.log" "$next_force/asking.log" "$next_force/ambient.log"
  exit 1
fi
