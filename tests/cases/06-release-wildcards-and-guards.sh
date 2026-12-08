# shellcheck shell=bash
# SPDX-License-Identifier: GPL-3.0-or-later
# shellcheck source=tests/lib/harness.sh
[[ -n "${CLEANER_TEST_HARNESS_LOADED:-}" ]] || source "$(dirname "${BASH_SOURCE[0]}")/../lib/harness.sh"
# 57. Test Case: release-notes extraction. This decides what a published release SAYS,
# and a published release cannot be cleanly un-published — so it must be tested, not
# left as inline awk inside a workflow where nothing covers it.
echo -e "\n${BOLD}Test Case: Release Notes Extraction${NC}"
rn_sh="$SCRIPT_DIR/release-notes.sh"
rn_ver=$("$CLEANER_SH" --version | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)
rn_out="$TEST_ENV_DIR/notes.md"
rn_ec=0
"$rn_sh" extract "$rn_ver" > "$rn_out" 2>&1 || rn_ec=$?
if [[ $rn_ec -eq 0 ]] && [[ -s "$rn_out" ]] \
   && ! grep -q '^## \[' "$rn_out" \
   && ! grep -qE '^\[[^]]+\]: https?://' "$rn_out"; then
  echo -e "${GREEN}PASS: extracted the $rn_ver section without the [Unreleased] heading above it or the link footer below it.${NC}"
else
  echo -e "${RED}FAIL: release-notes extraction returned the wrong block (ec=$rn_ec).${NC}"
  cat "$rn_out"
  exit 1
fi

# A version with no changelog section must FAIL, never publish an empty-bodied release.
rn_ec=0
"$rn_sh" extract 9.9.9 > "$TEST_ENV_DIR/notes_missing.md" 2>&1 || rn_ec=$?
if [[ $rn_ec -ne 0 ]] && grep -q "no changelog section found" "$TEST_ENV_DIR/notes_missing.md"; then
  echo -e "${GREEN}PASS: a missing changelog section exits non-zero instead of publishing empty notes.${NC}"
else
  echo -e "${RED}FAIL: a missing changelog section did not fail (ec=$rn_ec).${NC}"
  cat "$TEST_ENV_DIR/notes_missing.md"
  exit 1
fi

# The release workflow must actually call the tested script, not carry its own copy.
if grep -q "release-notes.sh extract" "$SCRIPT_DIR/.github/workflows/release.yml" \
   && ! grep -q "printf 'Release %s" "$SCRIPT_DIR/.github/workflows/release.yml"; then
  echo -e "${GREEN}PASS: release.yml calls release-notes.sh and carries no empty-notes fallback.${NC}"
else
  echo -e "${RED}FAIL: release.yml does not use release-notes.sh, or still has the empty-notes fallback.${NC}"
  exit 1
fi

# GitHub Actions tag triggers use glob patterns rather than regexes ('+' is literal).
if grep -qE "^[[:space:]]*-[[:space:]]*'v\[0-9\]\*\.\[0-9\]\*\.\[0-9\]\*'[[:space:]]*$" "$SCRIPT_DIR/.github/workflows/release.yml" \
   && ! grep -qE "^[[:space:]]*-[[:space:]]*'.*\[0-9\]\+" "$SCRIPT_DIR/.github/workflows/release.yml" \
   && grep -qF "Validate release tag format" "$SCRIPT_DIR/.github/workflows/release.yml" \
   && grep -qF '^v[0123456789]+\.[0123456789]+\.[0123456789]+$' "$SCRIPT_DIR/.github/workflows/release.yml"; then
  echo -e "${GREEN}PASS: release.yml uses a glob tag filter and validates exact vX.Y.Z tag format.${NC}"
else
  echo -e "${RED}FAIL: release.yml tag trigger uses regex '+' or lacks vX.Y.Z tag validation.${NC}"
  exit 1
fi

# CHANGELOG env override must read an alternate file, not only the default beside the script.
rn_alt="$TEST_ENV_DIR/alt-changelog.md"
cp "$SCRIPT_DIR/CHANGELOG.md" "$rn_alt"
rn_alt_ec=0
CHANGELOG="$rn_alt" "$rn_sh" extract "$rn_ver" > "$TEST_ENV_DIR/notes_alt.md" 2>&1 || rn_alt_ec=$?
if [[ $rn_alt_ec -eq 0 ]] && cmp -s "$rn_out" "$TEST_ENV_DIR/notes_alt.md"; then
  echo -e "${GREEN}PASS: release-notes.sh honors the CHANGELOG env override.${NC}"
else
  echo -e "${RED}FAIL: CHANGELOG env override did not extract the same block (ec=$rn_alt_ec).${NC}"
  cat "$TEST_ENV_DIR/notes_alt.md"
  exit 1
fi

# roll moves the [Unreleased] entries under a dated version heading and rewrites the
# link footer; the rolled section must round-trip through extract unchanged, and every
# refusal must leave the changelog byte-identical.
echo -e "\n${BOLD}Test Case: Release Notes Roll${NC}"
# A self-contained fixture: the repository's own [Unreleased] is empty right after
# every real release, so rolling a copy of it would fail the suite on that day.
rn_roll="$TEST_ENV_DIR/roll-changelog.md"
rn_base="https://example.invalid/owner/repo"
write_roll_fixture() {
  local unreleased="$1"
  {
    printf '# Changelog\n\n## [Unreleased]\n\n%s\n## [1.0.0] - 2026-01-01\n\n### Added\n\n- First release.\n\n' "$unreleased"
    printf '[Unreleased]: %s/compare/v1.0.0...HEAD\n[1.0.0]: %s/releases/tag/v1.0.0\n' "$rn_base" "$rn_base"
  } > "$rn_roll"
  chmod 0644 "$rn_roll"
}
write_roll_fixture $'### Fixed\n\n- A bullet that quotes the heading ## [9.9.9] in its text.\n'
CHANGELOG="$rn_roll" "$rn_sh" extract Unreleased > "$TEST_ENV_DIR/roll_before.md"
rn_roll_ec=0
CHANGELOG="$rn_roll" "$rn_sh" roll 9.9.9 2026-01-02 > "$TEST_ENV_DIR/roll.log" 2>&1 || rn_roll_ec=$?
CHANGELOG="$rn_roll" "$rn_sh" extract 9.9.9 > "$TEST_ENV_DIR/roll_after.md" 2>&1 || rn_roll_ec=$?
if [[ $rn_roll_ec -ne 0 ]] \
   || ! cmp -s "$TEST_ENV_DIR/roll_before.md" "$TEST_ENV_DIR/roll_after.md" \
   || ! grep -qxF '## [9.9.9] - 2026-01-02' "$rn_roll" \
   || [[ "$(awk '/^## \[Unreleased\]/ {f = 1; next} f && /^## \[/ {exit} f && NF {n++} END {print n + 0}' "$rn_roll")" -ne 0 ]] \
   || [[ "$(grep -c '^\[Unreleased\]: ' "$rn_roll")" -ne 1 ]] \
   || ! grep -qxF "[Unreleased]: $rn_base/compare/v9.9.9...HEAD" "$rn_roll" \
   || ! grep -qxF "[9.9.9]: $rn_base/releases/tag/v9.9.9" "$rn_roll" \
   || ! grep -qxF "[1.0.0]: $rn_base/releases/tag/v1.0.0" "$rn_roll" \
   || [[ "$(stat -c %a "$rn_roll")" != 644 ]]; then
  echo -e "${RED}FAIL: release-notes.sh roll did not move [Unreleased] under 9.9.9 with a rewritten footer (ec=$rn_roll_ec).${NC}"
  cat "$TEST_ENV_DIR/roll.log" "$TEST_ENV_DIR/roll_after.md"
  exit 1
fi
roll_refused() {
  local args="$1" expect="$2" ec=0
  cp "$rn_roll" "$TEST_ENV_DIR/roll_snapshot.md"
  # shellcheck disable=SC2086
  CHANGELOG="$rn_roll" "$rn_sh" roll $args > "$TEST_ENV_DIR/roll_bad.log" 2>&1 || ec=$?
  if [[ $ec -eq 0 ]] || ! grep -qF "$expect" "$TEST_ENV_DIR/roll_bad.log" \
     || ! cmp -s "$rn_roll" "$TEST_ENV_DIR/roll_snapshot.md"; then
    echo -e "${RED}FAIL: release-notes.sh roll $args was not refused cleanly (ec=$ec).${NC}"
    cat "$TEST_ENV_DIR/roll_bad.log"
    exit 1
  fi
}
roll_refused "9.9.9 2026-01-02" "already has a section"
roll_refused "9.9.10 2026-01-02" "has no entries to roll"
write_roll_fixture $'### Added\n'
roll_refused "9.9.10 2026-01-02" "has no entries to roll"
write_roll_fixture $'- An entry.\n'
roll_refused "9.9 2026-01-02" "is not X.Y.Z"
roll_refused "9.9.11 02-01-2026" "is not YYYY-MM-DD"
roll_refused "9.9.11 2026-02-31" "is not YYYY-MM-DD"
# A changelog missing the [Unreleased] compare link or heading, or no changelog at all,
# is refused before anything is written.
write_roll_fixture $'- An entry.\n'
sed -i '/^\[Unreleased\]: /d' "$rn_roll"
roll_refused "9.9.11 2026-01-02" "link found in"
write_roll_fixture $'- An entry.\n'
sed -i 's/^## \[Unreleased\]$/## Unreleased/' "$rn_roll"
roll_refused "9.9.11 2026-01-02" "has no entries to roll"
# Merge-conflict marker lines must be refused cleanly by both roll and extract without touching CHANGELOG.
for rn_marker in "<<<<<<< HEAD" "=======" ">>>>>>> topic"; do
  write_roll_fixture $'- An entry.\n'"${rn_marker}"$'\n'
  roll_refused "9.9.11 2026-01-02" "merge-conflict markers"
  rn_cm_ec=0
  CHANGELOG="$rn_roll" "$rn_sh" extract 1.0.0 > "$TEST_ENV_DIR/extract_cm.out" 2> "$TEST_ENV_DIR/extract_cm.err" || rn_cm_ec=$?
  if [[ $rn_cm_ec -ne 1 ]] || [[ -s "$TEST_ENV_DIR/extract_cm.out" ]] \
     || ! grep -qF "Error:" "$TEST_ENV_DIR/extract_cm.err" \
     || ! grep -qF "merge-conflict markers" "$TEST_ENV_DIR/extract_cm.err"; then
    echo -e "${RED}FAIL: release-notes.sh extract did not refuse conflict marker '$rn_marker' cleanly (ec=$rn_cm_ec).${NC}"
    cat "$TEST_ENV_DIR/extract_cm.out" "$TEST_ENV_DIR/extract_cm.err"
    exit 1
  fi
done
write_roll_fixture $'- An entry.\n'
rn_nofile_ec=0
CHANGELOG="$TEST_ENV_DIR/no-such-changelog.md" "$rn_sh" roll 9.9.11 2026-01-02 > "$TEST_ENV_DIR/roll_nofile.log" 2>&1 || rn_nofile_ec=$?
if [[ $rn_nofile_ec -ne 1 ]] || ! grep -qF "changelog not found" "$TEST_ENV_DIR/roll_nofile.log" \
   || [[ -e "$TEST_ENV_DIR/no-such-changelog.md" ]]; then
  echo -e "${RED}FAIL: release-notes.sh roll without a changelog was not refused cleanly (ec=$rn_nofile_ec).${NC}"
  cat "$TEST_ENV_DIR/roll_nofile.log"
  exit 1
fi
# Explicit empty date, missing version, and extra positional args must fail cleanly without touching CHANGELOG.
cp "$rn_roll" "$TEST_ENV_DIR/roll_snapshot.md"
rn_empty_date_ec=0
CHANGELOG="$rn_roll" "$rn_sh" roll 9.9.11 "" > "$TEST_ENV_DIR/roll_empty_date.log" 2>&1 || rn_empty_date_ec=$?
if [[ $rn_empty_date_ec -ne 1 ]] || ! grep -qF "is not YYYY-MM-DD" "$TEST_ENV_DIR/roll_empty_date.log" \
   || ! cmp -s "$rn_roll" "$TEST_ENV_DIR/roll_snapshot.md"; then
  echo -e "${RED}FAIL: release-notes.sh roll accepted explicit empty date '' (ec=$rn_empty_date_ec).${NC}"
  cat "$TEST_ENV_DIR/roll_empty_date.log"
  exit 1
fi
rn_roll_noarg_ec=0
CHANGELOG="$rn_roll" "$rn_sh" roll > "$TEST_ENV_DIR/roll_noarg.log" 2>&1 || rn_roll_noarg_ec=$?
if [[ $rn_roll_noarg_ec -ne 1 ]] || ! grep -q "requires a version argument" "$TEST_ENV_DIR/roll_noarg.log"; then
  echo -e "${RED}FAIL: release-notes.sh roll without version was not rejected cleanly (ec=$rn_roll_noarg_ec).${NC}"
  cat "$TEST_ENV_DIR/roll_noarg.log"
  exit 1
fi
rn_roll_extra_ec=0
CHANGELOG="$rn_roll" "$rn_sh" roll 9.9.11 2026-01-02 extra > "$TEST_ENV_DIR/roll_extra.log" 2>&1 || rn_roll_extra_ec=$?
if [[ $rn_roll_extra_ec -ne 1 ]] || ! grep -q "Usage:" "$TEST_ENV_DIR/roll_extra.log" \
   || ! cmp -s "$rn_roll" "$TEST_ENV_DIR/roll_snapshot.md"; then
  echo -e "${RED}FAIL: release-notes.sh roll accepted extra positional argument (ec=$rn_roll_extra_ec).${NC}"
  cat "$TEST_ENV_DIR/roll_extra.log"
  exit 1
fi
rn_extract_extra_ec=0
CHANGELOG="$rn_roll" "$rn_sh" extract 1.0.0 extra > "$TEST_ENV_DIR/extract_extra.log" 2>&1 || rn_extract_extra_ec=$?
if [[ $rn_extract_extra_ec -ne 1 ]] || ! grep -q "Usage:" "$TEST_ENV_DIR/extract_extra.log"; then
  echo -e "${RED}FAIL: release-notes.sh extract accepted extra positional argument (ec=$rn_extract_extra_ec).${NC}"
  cat "$TEST_ENV_DIR/extract_extra.log"
  exit 1
fi
rn_help_extra_ec=0
"$rn_sh" --help extra > "$TEST_ENV_DIR/help_extra.log" 2>&1 || rn_help_extra_ec=$?
if [[ $rn_help_extra_ec -ne 1 ]] || ! grep -q "Usage:" "$TEST_ENV_DIR/help_extra.log"; then
  echo -e "${RED}FAIL: release-notes.sh --help accepted extra positional argument (ec=$rn_help_extra_ec).${NC}"
  cat "$TEST_ENV_DIR/help_extra.log"
  exit 1
fi
if grep -qiE '^tr_TR\.utf-?8$' < <(locale -a 2>/dev/null); then
  cp "$rn_roll" "$TEST_ENV_DIR/roll_tr.md"
  rn_tr_bad_ec=0
  LC_ALL=tr_TR.UTF-8 CHANGELOG="$TEST_ENV_DIR/roll_tr.md" "$rn_sh" roll $'9.9.\xd9\xa1' 2026-01-02 > "$TEST_ENV_DIR/roll_tr_bad.log" 2>&1 || rn_tr_bad_ec=$?
  if [[ $rn_tr_bad_ec -ne 1 ]] || ! cmp -s "$TEST_ENV_DIR/roll_tr.md" "$TEST_ENV_DIR/roll_snapshot.md"; then
    echo -e "${RED}FAIL: release-notes.sh roll accepted non-ASCII digit under LC_ALL=tr_TR.UTF-8 (ec=$rn_tr_bad_ec).${NC}"
    cat "$TEST_ENV_DIR/roll_tr_bad.log"
    exit 1
  fi
  if ! LC_ALL=tr_TR.UTF-8 CHANGELOG="$TEST_ENV_DIR/roll_tr.md" "$rn_sh" roll 9.9.11 2026-01-02 > "$TEST_ENV_DIR/roll_tr_ok.log" 2>&1 \
     || ! LC_ALL=tr_TR.UTF-8 CHANGELOG="$TEST_ENV_DIR/roll_tr.md" "$rn_sh" extract 9.9.11 > "$TEST_ENV_DIR/extract_tr_ok.log" 2>&1 \
     || ! grep -qF -- "- An entry." "$TEST_ENV_DIR/extract_tr_ok.log"; then
    echo -e "${RED}FAIL: release-notes.sh roll/extract failed under LC_ALL=tr_TR.UTF-8.${NC}"
    cat "$TEST_ENV_DIR/roll_tr_ok.log" "$TEST_ENV_DIR/extract_tr_ok.log"
    exit 1
  fi
fi
# An unreadable changelog (mode 0000) must fail cleanly with Error and exit 1 (no raw awk/grep Permission denied).
if [[ "$EUID" -ne 0 ]]; then
  chmod 000 "$rn_roll"
  rn_unreadable_ec=0
  CHANGELOG="$rn_roll" "$rn_sh" roll 9.9.12 2026-01-03 > "$TEST_ENV_DIR/roll_unreadable.out" 2> "$TEST_ENV_DIR/roll_unreadable.err" || rn_unreadable_ec=$?
  rn_ext_unreadable_ec=0
  CHANGELOG="$rn_roll" "$rn_sh" extract 1.0.0 > "$TEST_ENV_DIR/extract_unreadable.out" 2> "$TEST_ENV_DIR/extract_unreadable.err" || rn_ext_unreadable_ec=$?
  chmod 0644 "$rn_roll"
  if [[ $rn_unreadable_ec -ne 1 ]] || [[ -s "$TEST_ENV_DIR/roll_unreadable.out" ]] \
     || ! grep -qF "Error:" "$TEST_ENV_DIR/roll_unreadable.err" \
     || ! grep -qF "not readable" "$TEST_ENV_DIR/roll_unreadable.err" \
     || grep -qi "Permission denied" "$TEST_ENV_DIR/roll_unreadable.err" \
     || [[ "$(wc -l < "$TEST_ENV_DIR/roll_unreadable.err")" -ne 1 ]]; then
    echo -e "${RED}FAIL: release-notes.sh roll did not fail cleanly on unreadable changelog (ec=$rn_unreadable_ec).${NC}"
    cat "$TEST_ENV_DIR/roll_unreadable.out" "$TEST_ENV_DIR/roll_unreadable.err"
    exit 1
  fi
  if [[ $rn_ext_unreadable_ec -ne 1 ]] || [[ -s "$TEST_ENV_DIR/extract_unreadable.out" ]] \
     || ! grep -qF "Error:" "$TEST_ENV_DIR/extract_unreadable.err" \
     || ! grep -qF "not readable" "$TEST_ENV_DIR/extract_unreadable.err" \
     || grep -qi "Permission denied" "$TEST_ENV_DIR/extract_unreadable.err" \
     || [[ "$(wc -l < "$TEST_ENV_DIR/extract_unreadable.err")" -ne 1 ]]; then
    echo -e "${RED}FAIL: release-notes.sh extract did not fail cleanly on unreadable changelog (ec=$rn_ext_unreadable_ec).${NC}"
    cat "$TEST_ENV_DIR/extract_unreadable.out" "$TEST_ENV_DIR/extract_unreadable.err"
    exit 1
  fi
fi
# A version is a literal section label: regex metacharacters match no section.
if CHANGELOG="$rn_roll" "$rn_sh" extract '1.0.[05]' > "$TEST_ENV_DIR/extract_regex.md" 2>&1; then
  echo -e "${RED}FAIL: release-notes.sh extract treated '1.0.[05]' as a regular expression.${NC}"
  cat "$TEST_ENV_DIR/extract_regex.md"
  exit 1
fi
echo -e "${GREEN}PASS: release-notes.sh roll rolls [Unreleased] into a dated section that round-trips through extract, and refuses bad input without touching the changelog.${NC}"

# extract without a version argument must fail with a clear error.
rn_noarg_ec=0
"$rn_sh" extract > "$TEST_ENV_DIR/notes_noarg.md" 2>&1 || rn_noarg_ec=$?
if [[ $rn_noarg_ec -ne 0 ]] && grep -q "requires a version argument" "$TEST_ENV_DIR/notes_noarg.md"; then
  echo -e "${GREEN}PASS: release-notes.sh extract rejects a missing version argument.${NC}"
else
  echo -e "${RED}FAIL: missing extract argument was not rejected cleanly (ec=$rn_noarg_ec).${NC}"
  cat "$TEST_ENV_DIR/notes_noarg.md"
  exit 1
fi

rn_help_ec=0
"$rn_sh" --help > "$TEST_ENV_DIR/rn_help.log" 2>&1 || rn_help_ec=$?
if [[ $rn_help_ec -eq 0 ]] \
   && grep -q "Usage:" "$TEST_ENV_DIR/rn_help.log" \
   && grep -q "extract" "$TEST_ENV_DIR/rn_help.log"; then
  echo -e "${GREEN}PASS: release-notes.sh --help prints usage and exits 0.${NC}"
else
  echo -e "${RED}FAIL: release-notes.sh --help did not print expected usage (ec=$rn_help_ec).${NC}"
  cat "$TEST_ENV_DIR/rn_help.log"
  exit 1
fi

rn_bad_ec=0
"$rn_sh" not-a-command > "$TEST_ENV_DIR/rn_bad.log" 2>&1 || rn_bad_ec=$?
if [[ $rn_bad_ec -ne 0 ]] && grep -q "Usage:" "$TEST_ENV_DIR/rn_bad.log"; then
  echo -e "${GREEN}PASS: release-notes.sh rejects unknown subcommands with usage and exit 1.${NC}"
else
  echo -e "${RED}FAIL: release-notes.sh accepted or silently ignored an unknown subcommand (ec=$rn_bad_ec).${NC}"
  cat "$TEST_ENV_DIR/rn_bad.log"
  exit 1
fi

rn_nofile_ec=0
CHANGELOG="$TEST_ENV_DIR/no-such-changelog.md" "$rn_sh" extract 1.0.0 \
  > "$TEST_ENV_DIR/rn_nofile.log" 2>&1 || rn_nofile_ec=$?
if [[ $rn_nofile_ec -ne 0 ]] && grep -q "changelog not found" "$TEST_ENV_DIR/rn_nofile.log"; then
  echo -e "${GREEN}PASS: release-notes.sh rejects a missing CHANGELOG file.${NC}"
else
  echo -e "${RED}FAIL: missing CHANGELOG file was not rejected cleanly (ec=$rn_nofile_ec).${NC}"
  cat "$TEST_ENV_DIR/rn_nofile.log"
  exit 1
fi

# 58. Test Case: the shellcheck file list lives only in the Makefile's SHELLCHECK_FILES.
# The list was once restated in nine places and drifted; every documented or CI lint
# step now runs `make lint`, and every tracked shell file must be on that one list.
echo -e "\n${BOLD}Test Case: ShellCheck Single Source${NC}"
# Print SHELLCHECK_FILES from a Makefile, one name per line, following continuations.
shellcheck_files_from() {
  awk '
    /^SHELLCHECK_FILES[[:space:]]*=/ { on = 1; sub(/^[^=]*=/, "") }
    on { line = $0; cont = sub(/\\[[:space:]]*$/, "", line); printf "%s ", line; if (!cont) exit }
  ' "$1" | tr -s ' \t' '\n' | sed '/^$/d'
}
# Print tracked files that shellcheck can lint: shell extensions, the pacman
# scriptlet, the PKGBUILD, and sh/bash shebang scripts.
tracked_shell_files() {
  local f
  git -C "$SCRIPT_DIR" ls-files | while IFS= read -r f; do
    case "$f" in
      *.sh|*.bash|*.install|PKGBUILD|*/PKGBUILD) printf '%s\n' "$f" ;;
      *) grep -qE '^#!.*[/ ](ba)?sh([[:space:]]|$)' < <(head -n1 "$SCRIPT_DIR/$f" 2>/dev/null) && printf '%s\n' "$f" ;;
    esac
  done | sort -u
}
sc_drift=""
for f in README.md CONTRIBUTING.md RELEASING.md docs/DOC_REVIEW_CHECKLIST.md docs/contract-baseline.md \
         .github/workflows/ci.yml .github/workflows/release.yml; do
  if ! grep -qF 'make lint' "$SCRIPT_DIR/$f" || grep -qE 'shellcheck +[A-Za-z0-9_./-]+\.(sh|bash|install)([[:space:]]|$)|shellcheck +.*PKGBUILD' "$SCRIPT_DIR/$f"; then
    sc_drift+=" $f(not make lint)"
  fi
done
shellcheck_covered_files_from() {
  shellcheck_files_from "$1"
  local pat
  while IFS= read -r pat; do
    (cd "$SCRIPT_DIR" && compgen -G "$pat" || printf '%s\n' "$pat")
  done < <(awk '
    /^SHELLCHECK_TEST_FILES[[:space:]]*=/ { on = 1; sub(/^[^=]*=/, "") }
    on { line = $0; cont = sub(/\\[[:space:]]*$/, "", line); printf "%s ", line; if (!cont) exit }
  ' "$1" | tr -s ' \t' '\n' | sed '/^$/d')
}
if ! grep -qx $'\tshellcheck $(SHELLCHECK_FILES)' "$SCRIPT_DIR/Makefile" \
   || ! grep -qF $'for f in $(SHELLCHECK_TEST_FILES); do shellcheck -x "$$f"' "$SCRIPT_DIR/Makefile"; then
  sc_drift+=" Makefile(lint recipe)"
fi
# Only in a checkout of this repo: a release tarball unpacked inside another git
# tree (an AUR helper's clone) would list none of its files and fail the fixture.
if [[ "$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel 2>/dev/null)" == "$(cd "$SCRIPT_DIR" && pwd -P)" ]]; then
  missing=$(comm -23 <(tracked_shell_files) <(shellcheck_covered_files_from "$SCRIPT_DIR/Makefile" | sort -u) | tr '\n' ' ')
  [[ -z "$missing" ]] || sc_drift+=" SHELLCHECK_FILES(missing: ${missing% })"
  # Prove the check reads the list: dropping one tracked file from it must be caught.
  sed 's| completions/cleaner.bash||' "$SCRIPT_DIR/Makefile" > "$TEST_ENV_DIR/Makefile.drift"
  if [[ -z "$(comm -23 <(tracked_shell_files) <(shellcheck_covered_files_from "$TEST_ENV_DIR/Makefile.drift" | sort -u))" ]]; then
    sc_drift+=" Makefile-fixture(drift not detected)"
  fi
fi
if [[ -z "$sc_drift" ]]; then
  echo -e "${GREEN}PASS: every lint step runs make lint, and SHELLCHECK_FILES names every tracked shell file.${NC}"
else
  echo -e "${RED}FAIL: shellcheck list drift:$sc_drift${NC}"
  exit 1
fi

# 58a. Test Case: the Makefile pre-release gate runs the runbook validator before the
# lint step and test suite, keeping release verification aligned with make check.
echo -e "\n${BOLD}Test Case: Makefile Pre-Release Gate Parity${NC}"
check_prerelease_makefile() {
  local mf="$1"
  if ! awk '
    /^pre-release:[[:space:]]*/ {
      in_pre = 1
      if ($0 ~ /(^|[[:space:]])check-runbook-examples[[:space:]]+lint([[:space:]]|$)/) step = 2
      next
    }
    in_pre && /^[^[:space:]#]/ { in_pre = 0 }
    in_pre && /^\t/ {
      sub(/^\t+/, "")
      if (step == 2 && $0 == "bash test_cleaner.sh") step = 3
    }
    END { exit (step == 3 ? 0 : 1) }
  ' "$mf"; then
    return 1
  fi
  if command -v make > /dev/null 2>&1; then
    local plan
    if [[ "$mf" == "$SCRIPT_DIR/Makefile" ]]; then
      plan=$(make -n --no-print-directory -C "$SCRIPT_DIR" pre-release 2>/dev/null) || return 1
    else
      plan=$(make -n --no-print-directory -C "$SCRIPT_DIR" -f "$mf" pre-release 2>/dev/null) || return 1
    fi
    printf '%s\n' "$plan" | awk -v lint_line="shellcheck $(shellcheck_files_from "$mf" | tr '\n' ' ' | sed 's/ $//')" '
      step == 0 && /(^|[[:space:]])scripts\/validate-runbook-examples\.sh([[:space:]]|$)/ { step = 1; next }
      step == 1 && $0 == lint_line { step = 2; next }
      step == 2 && $0 == "bash test_cleaner.sh" { step = 3; next }
      END { exit (step == 3 ? 0 : 1) }
    ' || return 1
  fi
  return 0
}
pr_drift=""
if ! check_prerelease_makefile "$SCRIPT_DIR/Makefile"; then
  pr_drift+=" Makefile(missing or out-of-order pre-release steps)"
fi
sed '/^pre-release:/s/ check-runbook-examples//' "$SCRIPT_DIR/Makefile" > "$TEST_ENV_DIR/Makefile.prerelease.drift"
if check_prerelease_makefile "$TEST_ENV_DIR/Makefile.prerelease.drift"; then
  pr_drift+=" Makefile-fixture(drift not detected)"
fi
if [[ -z "$pr_drift" ]]; then
  echo -e "${GREEN}PASS: Makefile pre-release gate runs check-runbook-examples, shellcheck, and test_cleaner.sh in order.${NC}"
else
  echo -e "${RED}FAIL: Makefile pre-release gate drift —$pr_drift${NC}"
  exit 1
fi

# 58b. Test Case: the configuration guide's quoted --check-config output names the real
# target count of the shipped cleaner.conf. The number drifted once already (44 vs 45)
# when a target was added without touching the docs.
echo -e "\n${BOLD}Test Case: Config Guide Target Count${NC}"
readme_count=$(grep -m1 -oE '^# -> OK: [0-9]+ targets in cleaner\.conf$' "$SCRIPT_DIR/docs/configuration.md" | grep -oE '[0-9]+')
real_count=$("$CLEANER_SH" --config "$SCRIPT_DIR/cleaner.conf" --check-config 2>/dev/null \
  | grep -oE '^OK: [0-9]+ targets' | grep -oE '[0-9]+')
if [[ -n "$readme_count" && "$readme_count" == "$real_count" ]]; then
  echo -e "${GREEN}PASS: docs/configuration.md quotes the real target count ($real_count).${NC}"
else
  echo -e "${RED}FAIL: docs/configuration.md quotes '${readme_count}' targets but cleaner.conf has '${real_count}'.${NC}"
  exit 1
fi

# 58c. Test Case: every "Cannot be combined with" list for a mode flag, in docs/cli-reference.md and
# cleaner.1, names the partners cleaner.sh refuses. These lists have drifted
# three times as guards gained partners; running every pair keeps them honest.
echo -e "\n${BOLD}Test Case: Mode Flag Exclusion Docs Parity${NC}"
mkdir -p "$TEST_ENV_DIR/mx_path" "$TEST_ENV_DIR/mx_home" "$TEST_ENV_DIR/mx_xdg" "$TEST_ENV_DIR/mx_state"
: > "$TEST_ENV_DIR/mx_empty.excl"
: > "$TEST_ENV_DIR/mx_empty.env"
cat > "$TEST_ENV_DIR/mx_cleaner.conf" << 'MXCONF'
# RISK|NAME|PATH|DESCRIPTION|MIN_AGE_DAYS|CHECK_PROCESSES|ACTION
safe|NPM Cache|$HOME/.npm/_cacache|Mock NPM cache|0||
safe|Other Cache|$HOME/.cache/other|Mock other cache|0||
MXCONF
mx_flags=(--restore --purge-sessions --list-sessions --hold-session --release-session --list-targets --check-config --report --check-health
  --init-config --init-env --doctor --exclude-from --skip-actions --no-sudo --only-target --only-target-exact --retry-failed --exclude-target --exclude-target-exact --only-path --exclude-path --min-reclaim --max-reclaim --min-free --min-free-path --free-goal --min-interval --min-age --action-timeout --max-duration --trash-keep-days --trash-max-size --trash-keep-latest --trash-free-goal --notify --fail-fast --show-matches --exit-code
  --clean --force --interactive --dry-run --json --yes-danger)
mx_args() {
  case "$1" in
    --config) echo "--config $TEST_ENV_DIR/mx_cleaner.conf" ;;
    --env-file) echo "--env-file $TEST_ENV_DIR/mx_empty.env" ;;
    --exclude) echo "--exclude *.tmp" ;;
    --lock-wait) echo "--lock-wait 5" ;;
    --log) echo "--log" ;;
    --log-max-size) echo "--log-max-size 1M" ;;
    --log-format) echo "--log-format json" ;;
    --restore) echo "--restore 20200101_000000" ;;
    --hold-session|--release-session) echo "$1 20200101_000000" ;;
    --purge-sessions) echo "--purge-sessions all" ;;
    --exclude-from) echo "--exclude-from $TEST_ENV_DIR/mx_empty.excl" ;;
    --only-target|--only-target-exact|--exclude-target|--exclude-target-exact) echo "$1 NPM" ;;
    --only-path|--exclude-path) echo "$1 $TEST_ENV_DIR/mx_path" ;;
    --min-reclaim) echo "--min-reclaim 1G" ;;
    --max-reclaim) echo "--max-reclaim 10G" ;;
    --min-free) echo "--min-free 1G" ;;
    --min-free-path) echo "--min-free-path $TEST_ENV_DIR/mx_path --min-free 1G" ;;
    --free-goal) echo "--free-goal 1G" ;;
    --min-interval) echo "--min-interval 3600" ;;
    --min-age) echo "--min-age 30" ;;
    --action-timeout) echo "--action-timeout 60" ;;
    --max-duration) echo "--max-duration 60" ;;
    --check-health) echo "--check-health 60 --report" ;;
    --trash-keep-days) echo "--trash-keep-days 3" ;;
    --trash-max-size) echo "--trash-max-size 1M" ;;
    --trash-keep-latest) echo "--trash-keep-latest 3" ;;
    --trash-free-goal) echo "--trash-free-goal 1G" ;;
    *) echo "$1" ;;
  esac
}
mx_subjects=(--exclude-from --skip-actions --no-sudo --only-target --only-target-exact --retry-failed --exclude-target --exclude-target-exact --only-path --exclude-path --min-reclaim --max-reclaim --min-free --min-free-path --free-goal --min-interval --min-age --action-timeout --max-duration --trash-keep-days --trash-max-size --trash-keep-latest --trash-free-goal --notify --fail-fast --list-targets
  --check-config --init-config --init-env --doctor --report --check-health --restore --purge-sessions --list-sessions --hold-session --release-session --show-matches --exit-code)
: > "$TEST_ENV_DIR/mx_refused.txt"
for mx_s in "${mx_subjects[@]}"; do
  mx_refused=""
  mx_partners=("${mx_flags[@]}")
  [[ "$mx_s" == --init-env ]] && mx_partners+=(--env-file --config --exclude --lock-wait --skip-if-locked --log --log-max-size --log-format --overlay)
  for mx_p in "${mx_partners[@]}"; do
    [[ "$mx_p" == "$mx_s" ]] && continue
    mx_ec=0
    # Run every pair in throwaway HOME/XDG dirs with an empty-target config so
    # --clean/--force/--init-config/--init-env pairs never mutate MOCK_HOME or state.
    # Omit the harness --config on --init-env pairs because CLI -c/--config is refused by --init-env.
    mx_home="$TEST_ENV_DIR/mx_home"
    mx_xdg="$TEST_ENV_DIR/mx_xdg"
    mx_state="$TEST_ENV_DIR/mx_state"
    mx_cfg=(--config "$TEST_ENV_DIR/mx_cleaner.conf")
    if [[ "$mx_s" == --init-env || "$mx_p" == --init-env || "$mx_s" == --init-config || "$mx_p" == --init-config ]]; then
      rm -rf "$mx_home" "$mx_xdg" "$mx_state"
      mkdir -p "$mx_home" "$mx_xdg" "$mx_state"
    fi
    if [[ "$mx_s" == --init-env || "$mx_p" == --init-env ]]; then
      mx_cfg=()
    fi
    # shellcheck disable=SC2046  # mx_args output is intentionally word-split into flag + value
    LINUX_CLEANER_CONFIG="$TEST_ENV_DIR/mx_cleaner.conf" \
      PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$mx_home" XDG_CONFIG_HOME="$mx_xdg" XDG_STATE_HOME="$mx_state" \
      "$CLEANER_SH" "${mx_cfg[@]}" $(mx_args "$mx_s") $(mx_args "$mx_p") \
      < /dev/null > "$TEST_ENV_DIR/mx_pair.log" 2>&1 || mx_ec=$?
    if [[ $mx_ec -ne 0 ]] && grep -qiE 'cannot be combined|applies only to' "$TEST_ENV_DIR/mx_pair.log"; then
      mx_refused+=" $mx_p"
    elif [[ "$mx_s" == --init-env && "$mx_p" == --overlay && $mx_ec -ne 0 ]] \
        && grep -qiF 'requires --init-config' "$TEST_ENV_DIR/mx_pair.log"; then
      mx_refused+=" $mx_p"
    elif [[ "$mx_p" == --json && $mx_ec -ne 0 ]] \
        && grep -qiF 'is valid only with' "$TEST_ENV_DIR/mx_pair.log"; then
      # --restore and --purge-sessions allow --json with --dry-run; count --json as
      # unconditionally excluded only when --dry-run --json is still refused by the same gate.
      mx_ec2=0
      # shellcheck disable=SC2046  # mx_args output is intentionally word-split into flag + value
      LINUX_CLEANER_CONFIG="$TEST_ENV_DIR/mx_cleaner.conf" \
        PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$mx_home" XDG_CONFIG_HOME="$mx_xdg" XDG_STATE_HOME="$mx_state" \
        "$CLEANER_SH" "${mx_cfg[@]}" $(mx_args "$mx_s") --dry-run --json \
        < /dev/null > "$TEST_ENV_DIR/mx_pair.log" 2>&1 || mx_ec2=$?
      if [[ $mx_ec2 -ne 0 ]] && grep -qiF 'is valid only with' "$TEST_ENV_DIR/mx_pair.log"; then
        mx_refused+=" $mx_p"
      fi
    fi
  done
  echo "$mx_s$mx_refused" >> "$TEST_ENV_DIR/mx_refused.txt"
done
if mx_drift=$(python3 - "$TEST_ENV_DIR/mx_refused.txt" "$SCRIPT_DIR/docs/cli-reference.md" "$SCRIPT_DIR/cleaner.1" "$SCRIPT_DIR/docs/cli-env-json-governance.md" "${mx_flags[@]}" << 'MXPY'
import re, sys
refused_file, readme, man, gov, *universe = sys.argv[1:]
universe = set(universe)
init_env_only = {'--env-file', '--config', '--exclude', '--lock-wait', '--skip-if-locked', '--log', '--log-max-size', '--log-format', '--overlay'}
FLAG_PAT = r'`(--[abcdefghijklmnopqrstuvwxyz-]+)`'
MAN_FLAG_RE = re.compile(r'\.BR? (\\-\\-[abcdefghijklmnopqrstuvwxyz\\-]+)')
def strip_parens(text):
    while True:
        new_text = re.sub(r'\([^()]*\)', '', text)
        if new_text == text:
            return text
        text = new_text
refused = {}
for line in open(refused_file):
    subj, *parts = line.split()
    refused[subj] = set(parts)
readme_text = open(readme).read()
man_lines = open(man).read().splitlines()
gov_bullets = {}
for line in open(gov).read().splitlines():
    if not line.startswith('- ') or ' vs ' not in line:
        continue
    lhs, rhs = line[2:].split(' vs ', 1)
    # Strip trailing/inline parenthetical notes listing compatible partners or examples.
    rhs = strip_parens(rhs)
    rhs_flags = set(re.findall(FLAG_PAT, rhs))
    for lhs_flag in re.findall(FLAG_PAT, lhs):
        gov_bullets[lhs_flag] = rhs_flags
# Six mode entries in cli-reference.md and cleaner.1 name only the refused mode flags
# (and --check-health) while each filter documents its own restriction; the remaining
# five modes and every governance-doc bullet give the full refused set.
mode_only_ref_docs = {'--restore', '--purge-sessions', '--list-sessions', '--list-targets', '--check-config', '--report'}
modes = mode_only_ref_docs | {'--hold-session', '--release-session', '--init-config', '--init-env', '--doctor'}
def ok(subj, got, want, exhaustive):
    if got is None:
        return False
    if exhaustive or subj not in mode_only_ref_docs:
        return got == want
    need = want & (modes | {'--check-health'})
    return need <= got <= want
drift = []
for subj, want in refused.items():
    subj_universe = universe | init_env_only if subj == '--init-env' else universe
    m = re.search(r'^- \*\*`' + re.escape(subj) + r'[ `].*?Cannot be combined with ([^.]+)\.', readme_text, re.M)
    got = set(re.findall(FLAG_PAT, strip_parens(m.group(1)))) & subj_universe if m else None
    if not ok(subj, got, want, False):
        drift.append(f"docs/cli-reference.md {subj}: documents {sorted(got) if got is not None else 'nothing'}, refuses {sorted(want)}")
    man_flag = subj.replace('-', r'\-')
    got = None
    for i, l in enumerate(man_lines):
        if l.startswith('.B ' + man_flag) and i > 0 and man_lines[i - 1] == '.TP':
            j = i + 1
            # The sentence may wrap as "... Cannot be" / "combined with".
            while j < len(man_lines) and man_lines[j] != '.TP' and 'Cannot be combined with' not in man_lines[j] \
                    and not man_lines[j].rstrip().endswith('Cannot be'):
                j += 1
            if j < len(man_lines) and man_lines[j] != '.TP':
                got = set()
                paren_depth = 0
                k = j + 1
                while k < len(man_lines) and man_lines[k] != '.TP' and not man_lines[k].startswith('.SH '):
                    line_k = man_lines[k]
                    if paren_depth == 0:
                        mm = MAN_FLAG_RE.match(line_k)
                        if mm:
                            got.add(mm.group(1).replace('\\-', '-'))
                    paren_depth += line_k.count('(') - line_k.count(')')
                    if paren_depth < 0:
                        paren_depth = 0
                    k += 1
                got &= subj_universe
            break
    if not ok(subj, got, want, False):
        drift.append(f"cleaner.1 {subj}: documents {sorted(got) if got is not None else 'nothing'}, refuses {sorted(want)}")
    gov_got = (gov_bullets[subj] & subj_universe) if subj in gov_bullets else None
    if not ok(subj, gov_got, want, True):
        drift.append(f"docs/cli-env-json-governance.md {subj}: documents {sorted(gov_got) if gov_got is not None else 'nothing'}, refuses {sorted(want)}")
print("\n".join(drift))
sys.exit(1 if drift else 0)
MXPY
); then
  echo -e "${GREEN}PASS: docs/cli-reference.md, cleaner.1, and docs/cli-env-json-governance.md list only and all of the refused combinations for ${#mx_subjects[@]} mode flags.${NC}"
else
  echo -e "${RED}FAIL: documented mode-flag exclusions drifted from cleaner.sh:${NC}"
  echo "$mx_drift"
  exit 1
fi

# The pair matrix above accepts any applies-only line. These cases pin the full
# parenthetical, including --check-config, and show that an inherited notify
# variable is not the --notify flag.
echo -e "\n${BOLD}Test Case: Check Config Filter Exclusion Messages${NC}"
for check_spec in \
  "Only Target With Check Config Rejected|only_target_check_config.log|--only-target|NPM" \
  "Exclude Target With Check Config Rejected|exclude_target_check_config.log|--exclude-target|NPM" \
  "Skip Actions With Check Config Rejected|skip_actions_check_config.log|--skip-actions|"
do
  IFS='|' read -r check_name check_log check_flag check_value <<< "$check_spec"
  check_args=("$check_flag")
  [[ -n "$check_value" ]] && check_args+=("$check_value")
  # --skip-actions also scaffolds LINUX_CLEANER_SKIP_ACTIONS=1, so --init-env leaves its list.
  check_expect="applies only to cleanup runs or --list-targets (not --restore, --purge-sessions, --list-sessions, --check-config, --report, --check-health, --init-config, --init-env, or --doctor)."
  check_count=eight
  if [[ "$check_flag" == --skip-actions ]]; then
    check_expect="applies only to cleanup runs, --list-targets, or --init-env (not --restore, --purge-sessions, --list-sessions, --check-config, --report, --check-health, --init-config, or --doctor)."
    check_count=seven
  fi
  if run_test_case "$check_name" 1 "$check_log" \
       "${check_args[@]}" --check-config; then
    if grep -qF "$check_expect" "$TEST_ENV_DIR/$check_log"; then
      echo -e "${GREEN}PASS: $check_flag with --check-config names the $check_count-mode list.${NC}"
    else
      echo -e "${RED}FAIL: $check_flag with --check-config omitted the $check_count-mode list.${NC}"
      cat "$TEST_ENV_DIR/$check_log"
      exit 1
    fi
  else
    exit 1
  fi
done
for check_spec in \
  "Min Reclaim With Check Config Rejected|min_reclaim_check_config.log|--min-reclaim|1G" \
  "Max Reclaim With Check Config Rejected|max_reclaim_check_config.log|--max-reclaim|10G" \
  "Min Free With Check Config Rejected|min_free_check_config.log|--min-free|1G" \
  "Min Free Path With Check Config Rejected|min_free_path_check_config.log|--min-free-path|$MOCK_HOME" \
  "Free Goal With Check Config Rejected|free_goal_check_config.log|--free-goal|1G" \
  "Min Age With Check Config Rejected|min_age_check_config.log|--min-age|7" \
  "Action Timeout With Check Config Rejected|action_timeout_check_config.log|--action-timeout|60" \
  "Max Duration With Check Config Rejected|max_duration_check_config.log|--max-duration|60" \
  "Trash Keep Days With Check Config Rejected|trash_keep_check_config.log|--trash-keep-days|7" \
  "Trash Max Size With Check Config Rejected|trash_max_size_check_config.log|--trash-max-size|1G" \
  "Trash Keep Latest With Check Config Rejected|trash_keep_latest_check_config.log|--trash-keep-latest|3" \
  "Trash Free Goal With Check Config Rejected|trash_free_goal_check_config.log|--trash-free-goal|1G" \
  "Notify With Check Config Rejected|notify_check_config.log|--notify|" \
  "Fail Fast With Check Config Rejected|fail_fast_check_config.log|--fail-fast|"
do
  IFS='|' read -r check_name check_log check_flag check_value <<< "$check_spec"
  if [[ -n "$check_value" ]]; then
    check_args=("$check_flag" "$check_value" --check-config)
  else
    check_args=("$check_flag" --check-config)
  fi
  [[ "$check_flag" == --min-free-path ]] && check_args+=(--min-free 1G)
  # --min-reclaim, --max-reclaim, --min-free, --free-goal, --min-age, --action-timeout,
  # --max-duration, --notify, --fail-fast, and the four retention flags also scaffold timer env keys, so
  # --init-env leaves their list.
  check_expect="applies only to cleanup runs (not --restore, --purge-sessions, --list-sessions, --list-targets, --check-config, --report, --check-health, --init-config, --init-env, or --doctor)."
  check_count=nine
  case "$check_flag" in
    --min-reclaim|--max-reclaim|--min-free|--free-goal|--min-age|--action-timeout|--max-duration|--notify|--fail-fast|--trash-keep-days|--trash-max-size|--trash-keep-latest|--trash-free-goal) check_init_env=true ;;
    *) check_init_env=false ;;
  esac
  if [[ "$check_init_env" == true ]]; then
    check_expect="applies only to cleanup runs or --init-env (not --restore, --purge-sessions, --list-sessions, --list-targets, --check-config, --report, --check-health, --init-config, or --doctor)."
    check_count=eight
  fi
  if run_test_case "$check_name" 1 "$check_log" "${check_args[@]}"; then
    if grep -qF "$check_expect" "$TEST_ENV_DIR/$check_log"; then
      echo -e "${GREEN}PASS: $check_flag with --check-config names the $check_count-mode list.${NC}"
    else
      echo -e "${RED}FAIL: $check_flag with --check-config omitted the $check_count-mode list.${NC}"
      cat "$TEST_ENV_DIR/$check_log"
      exit 1
    fi
  else
    exit 1
  fi
done

echo -e "\n${BOLD}Test Case: Check Config Inherited Notify${NC}"
setup_mock_env
check_notify_inherit_ec=0
LINUX_CLEANER_NOTIFY=1 \
  PATH="$TEST_ENV_DIR/bin:$PATH" \
  HOME="$MOCK_HOME" \
  "$CLEANER_SH" \
  --check-config \
  --config "$TEST_ENV_DIR/test_cleaner.conf" \
  < /dev/null \
  > "$TEST_ENV_DIR/check_config_notify_inherit.log" 2>&1 || check_notify_inherit_ec=$?
if [[ "$check_notify_inherit_ec" -eq 0 ]] \
   && grep -q '^OK: ' "$TEST_ENV_DIR/check_config_notify_inherit.log"; then
  echo -e "${GREEN}PASS: Check Config Inherited Notify exited 0.${NC}"
else
  echo -e "${RED}FAIL: Check Config Inherited Notify exited $check_notify_inherit_ec.${NC}"
  cat "$TEST_ENV_DIR/check_config_notify_inherit.log"
  exit 1
fi

# 59. Test Case: a wildcard PATH_EXPRESSION expands into one independently analyzed
# target per matching directory, through find rather than a shell glob or eval, and
# every match still passes the ordinary safety pipeline.
echo -e "\n${BOLD}Test Case: Wildcard Path Expansion${NC}"
mkdir -p "$MOCK_HOME/projects/alpha/build" \
         "$MOCK_HOME/projects/beta/build-asan" \
         "$MOCK_HOME/projects/gamma/src"
echo "artifact" > "$MOCK_HOME/projects/alpha/build/out.o"
echo "artifact" > "$MOCK_HOME/projects/beta/build-asan/out.o"
echo "source" > "$MOCK_HOME/projects/gamma/src/main.c"
cat > "$TEST_ENV_DIR/glob.conf" <<'GLOBCONF'
safe|Project Builds|$HOME/projects/*/build*|Per-project build output|0||
GLOBCONF

if run_test_case "Wildcard Expansion Listing" 0 "glob_list.log" \
     --list-targets --config "$TEST_ENV_DIR/glob.conf"; then
  glob_hits=$(grep -c "projects/.*/build" "$TEST_ENV_DIR/glob_list.log" || true)
  if [[ "$glob_hits" -eq 2 ]] \
     && grep -q "projects/alpha/build" "$TEST_ENV_DIR/glob_list.log" \
     && grep -q "projects/beta/build-asan" "$TEST_ENV_DIR/glob_list.log" \
     && ! grep -q "projects/gamma/src" "$TEST_ENV_DIR/glob_list.log" \
     && ! grep -q '\*' "$TEST_ENV_DIR/glob_list.log"; then
    echo -e "${GREEN}PASS: wildcard expanded to exactly the two matching build directories.${NC}"
  else
    echo -e "${RED}FAIL: wildcard expansion listed '$glob_hits' match(es); expected alpha/build and beta/build-asan only.${NC}"
    cat "$TEST_ENV_DIR/glob_list.log"
    exit 1
  fi
else
  exit 1
fi

# The same expansion must reach the analyzer, so each match is sized on its own.
if run_test_case "Wildcard Expansion Dry Run" 0 "glob_dry.log" --debug \
     --config "$TEST_ENV_DIR/glob.conf"; then
  if grep -q "FOUND.*Project Builds" "$TEST_ENV_DIR/glob_dry.log" \
     && [[ "$(grep -c 'FOUND.*Project Builds' "$TEST_ENV_DIR/glob_dry.log")" -eq 2 ]]; then
    echo -e "${GREEN}PASS: both expanded targets were analyzed separately in dry-run.${NC}"
  else
    echo -e "${RED}FAIL: dry-run did not analyze each expanded match as its own target.${NC}"
    cat "$TEST_ENV_DIR/glob_dry.log"
    exit 1
  fi
else
  exit 1
fi

# Substituted path bytes stay literal in ordinary rows, fixed-depth walks, and
# shared globstar walks, including substitutions after the first wildcard.
echo -e "\n${BOLD}Test Case: Literal Placeholder Values In Target Discovery${NC}"
python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'LITERAL_PLACEHOLDERS_PY'
import json, os, pathlib, subprocess, sys

cleaner, test_dir = sys.argv[1:]
user = "acct?*-$HOME"
for index, (name, decoy) in enumerate((("home-$USER", "home-" + user),
                                       ("home?", "homeX"), ("home*", "homeXYZ"))):
    root = pathlib.Path(test_dir) / f"placeholder-{index}"
    home, sibling = root / name, root / decoy
    cache = "xdg-$XDG_CONFIG_HOME"
    rows = [
        ("Literal", "$HOME/plain", "plain"),
        ("Fixed", "~/fixed/*/build", "fixed/app/build"),
        ("Fixed User", "$HOME/fixed/*/$USER-?", f"fixed/app/{user}-x"),
        ("Recursive", "$XDG_CACHE_HOME/**/logs", f"{cache}/a/b/logs"),
        ("User", "$XDG_CACHE_HOME/**/$USER-?", f"{cache}/a/b/{user}-x"),
    ]
    keep = [f"{cache}/a/b/acctXY-$HOME-x", f"{cache}/$USER/logs", "fixed/untrusted-$USER/build"]
    for tree in (home, sibling):
        for relative in [row[2] for row in rows] + keep:
            directory = tree / relative
            directory.mkdir(parents=True)
            (directory / "payload").write_text("fixture\n")
    config = root / "cleaner.conf"
    config.write_text("".join(f"safe|{label}|{expr}|Fixture|0||\n" for label, expr, _ in rows))
    env = dict(PATH=os.environ["PATH"], HOME=str(home), USER=user, XDG_CACHE_HOME=str(home / cache),
               XDG_STATE_HOME=str(root / "state"), TMPDIR=os.environ.get("TMPDIR", "/tmp"))
    def run(*args):
        return subprocess.run([cleaner, "--config", config, *args], env=env, check=True,
                              text=True, capture_output=True).stdout
    for mode in ("--list-targets", "--dry-run"):
        scope = ["--only-path", str(home)] if mode == "--list-targets" else []
        targets = json.loads(run(mode, "--json", *scope))["targets"]
        expected = [expr if mode == "--list-targets" and label == "Literal" else str(home / relative)
                    for label, expr, relative in rows]
        assert [target["path"] for target in targets] == expected, (name, mode, targets)
    run("--clean", "--force")
    for _, _, relative in rows:
        assert not (home / relative).exists(), (name, relative)
        assert (sibling / relative / "payload").is_file(), (sibling, relative)
    for relative in keep:
        assert (home / relative / "payload").is_file(), (name, relative)
print("PASS: inventory, preview and cleanup preserve literal HOME, XDG and USER values.")
LITERAL_PLACEHOLDERS_PY

# Count paths entering the shared sort so an unchanged inventory cannot hide an oversized cache.
shared_tree="$MOCK_HOME/shared-candidates"
mkdir -p "$shared_tree/z/build release" "$shared_tree/a/build debug" \
         "$shared_tree/z/.editor/logs" "$shared_tree/b/.other/logs" "$shared_tree/src"/part-{01..64}
touch "$shared_tree/src/build file"
# In a UTF-8 locale, the two bytes after "lo" below fill only one '?'.
shared_accent=$'\xc3\xa9'
if (( ${#shared_accent} == 1 )); then mkdir -p "$shared_tree/z/.editor/lo$shared_accent"; fi
cat > "$TEST_ENV_DIR/shared_candidates.conf" <<'SHARED_ROWS'
safe|Editor Logs|$HOME/shared-candidates/**/.editor/lo??|Editor logs|0||
safe|Builds|$HOME/shared-candidates/**/build *|Build output|0||
safe|Other Logs|$HOME/shared-candidates/**/.other/lo??|Other logs|0||
safe|Everything|$HOME/shared-candidates/**|All directories|0||
SHARED_ROWS
shared_real_sort=$(command -v sort)
cat > "$TEST_ENV_DIR/bin/sort" <<'TRACE_SORT'
#!/usr/bin/env bash
set -o pipefail
if [[ "$1" == -z ]]; then
  tee -a "$TEST_ENV_DIR/shared_candidates.nul" | "$REAL_SORT" "$@"
else
  exec "$REAL_SORT" "$@"
fi
TRACE_SORT
chmod +x "$TEST_ENV_DIR/bin/sort"
REAL_SORT="$shared_real_sort" run_test_case "Shared Globstar Leaf Candidates" 0 "shared_candidates.json" \
  --config "$TEST_ENV_DIR/shared_candidates.conf" --list-targets --json --exclude-target-exact Everything
rm -- "$TEST_ENV_DIR/bin/sort"
python3 - "$TEST_ENV_DIR" "$shared_tree" <<'SHARED_CANDIDATES_PY'
import json, os, pathlib, sys
test_dir, prefix = map(pathlib.Path, sys.argv[1:])
targets = json.loads((test_dir / "shared_candidates.json").read_bytes())["targets"]
expected = [("Editor Logs", "z/.editor/logs"), ("Builds", "a/build debug"),
            ("Builds", "z/build release"), ("Other Logs", "b/.other/logs")]
assert [(t["name"], str(pathlib.Path(t["path"]).relative_to(prefix))) for t in targets] == expected, targets
records = (test_dir / "shared_candidates.nul").read_bytes().split(b"\0")
candidates = [p for p in records if p.startswith(os.fsencode(prefix) + b"/")]
assert len(candidates) == len(expected), f"expected {len(expected)} shared candidates, got {len(candidates)}"
print("PASS: only matching leaf names enter the shared sort and inventory preserves row and path order.")
SHARED_CANDIDATES_PY

# Redundant slashes (trailing or doubled) in wildcard patterns must be collapsed and stripped.
mkdir -p "$MOCK_HOME/slashproj/app/build"
echo "artifact" > "$MOCK_HOME/slashproj/app/build/out.o"
cat > "$TEST_ENV_DIR/glob_slashes.conf" <<'GLOBSLASHES'
safe|Trailing Slash Glob|$HOME/slashproj/*/build*/|Trailing slash pattern|0||
safe|Double Slash Glob|$HOME/slashproj//*/build*|Double slash pattern|0||
GLOBSLASHES

if run_test_case "Wildcard Redundant Slashes Dry Run" 0 "glob_slashes_dry.log" --debug \
     --config "$TEST_ENV_DIR/glob_slashes.conf"; then
  if grep -q "FOUND.*Trailing Slash Glob" "$TEST_ENV_DIR/glob_slashes_dry.log" \
     && grep -qF "Double Slash Glob: skipped: duplicate of 'Trailing Slash Glob'." "$TEST_ENV_DIR/glob_slashes_dry.log"; then
    echo -e "${GREEN}PASS: both redundant slash patterns resolve to one planned target.${NC}"
  else
    echo -e "${RED}FAIL: dry-run did not recognize both redundant slash patterns as the same target.${NC}"
    cat "$TEST_ENV_DIR/glob_slashes_dry.log"
    exit 1
  fi
else
  exit 1
fi

if run_test_case "Wildcard Redundant Slashes Listing" 0 "glob_slashes_list.log" \
     --list-targets --config "$TEST_ENV_DIR/glob_slashes.conf"; then
  slash_target="$(realpath -m "$MOCK_HOME/slashproj/app/build")"
  if grep -qF "Trailing Slash Glob	safe	$slash_target	" "$TEST_ENV_DIR/glob_slashes_list.log" \
     && grep -qF "Double Slash Glob	safe	$slash_target	" "$TEST_ENV_DIR/glob_slashes_list.log"; then
    echo -e "${GREEN}PASS: redundant slash wildcard patterns listed expected target path.${NC}"
  else
    echo -e "${RED}FAIL: redundant slash wildcard patterns did not list expected target path.${NC}"
    cat "$TEST_ENV_DIR/glob_slashes_list.log"
    exit 1
  fi
else
  exit 1
fi

# A wildcard matching nothing is not an error — it simply contributes no target.
cat > "$TEST_ENV_DIR/glob_empty.conf" <<'GLOBEMPTY'
safe|Absent Builds|$HOME/projects/*/nosuchdir*|Nothing matches this|0||
GLOBEMPTY
if run_test_case "Wildcard No Match" 0 "glob_empty.log" \
     --config "$TEST_ENV_DIR/glob_empty.conf"; then
  echo -e "${GREEN}PASS: a wildcard matching nothing exits 0 without a target.${NC}"
else
  exit 1
fi

echo -e "\n${BOLD}Test Case: Partial Wildcard Discovery${NC}"
python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'PARTIAL_DISCOVERY_PY'
import json, os, pathlib, shutil, subprocess, sys

cleaner, test_dir = sys.argv[1:]
root = pathlib.Path(test_dir) / "partial-discovery"
home = root / "home"
prefix = home / "projects"
build, protected = (prefix / name / "build" for name in ("open", "keep"))
cache = prefix / "open" / "cache"
locked = prefix / "locked"
for directory in (build, protected, cache, locked / "nested", home / "empty"):
    directory.mkdir(parents=True)
    (directory / "payload").write_text("fixture\n")
config = root / "cleaner.conf"
config.write_text(
    f"protect|{protected}\n"
    "safe|Builds|$HOME/projects/*/build|Builds|0||\n"
    "safe|Logs|$HOME/projects/**/logs|Logs|0||\n"
    "safe|Caches|$HOME/projects/**/cache|Caches|0||\n"
    "safe|Absent|$HOME/absent/nested/*|Missing prefix|0||\n"
    "safe|Unmatched|$HOME/empty/missing*|No matches|0||\n"
    "safe|Nested|$HOME/projects/locked/nested/*|Hidden prefix|0||\n"
)
env = dict(PATH=os.environ["PATH"], HOME=str(home), LC_ALL="C", NO_COLOR="1", TMPDIR=os.environ.get("TMPDIR", "/tmp"))

def run(*args, warnings=()):
    p = subprocess.run([cleaner, "--config", config, *args], env=env, capture_output=True, text=True)
    assert p.returncode == 0, (args, p)
    lines = [line for line in p.stderr.splitlines() if line.startswith("Warning:")]
    assert len(lines) == len(warnings), (args, p.stderr)
    for line, (number, path) in zip(lines, warnings):
        assert "wildcard discovery incomplete" in line and f"{config}:{number} " in line and str(path) in line, line
    return json.loads(p.stdout) if "--json" in args else p.stdout

for name in ("Absent", "Unmatched"):
    preview = run("--dry-run", "--json", "--only-target-exact", name)
    assert preview["would_skip"] == "nothing_to_clean" and not preview.get("incomplete_discovery"), preview

locked.chmod(0)
try:
    if not os.access(locked, os.X_OK):
        # Builds uses a fixed-depth walk. Logs and Caches share a recursive one.
        warnings = [(2, locked), (3, locked), (4, locked), (7, locked)]
        inventory = run("--list-targets", "--json", warnings=warnings)
        assert {t["path"] for t in inventory["targets"]} == {str(build), str(protected), str(cache)}, inventory
        issues = inventory["incomplete_discovery"]
        assert len(issues) == len(warnings), issues
        assert all(f"{config}:{n} " in issue and str(path) in issue for issue, (n, path) in zip(issues, warnings)), issues
        plan = run("--dry-run", warnings=warnings)
        assert all(f"Wildcard discovery incomplete: {issue}" in plan for issue in issues), plan
        preview = run("--dry-run", "--json", warnings=warnings)
        assert preview["incomplete_discovery"] == issues and preview["would_skip"] is None, preview
        statuses = {t["path"]: t["status"] for t in preview["targets"]}
        assert statuses == {str(build): "found", str(protected): "protected", str(cache): "found"}, preview
        result = run("--force", "--json", warnings=warnings)
        assert result["cleaned"] == 2 and result["failed"] == 0 and result["incomplete_discovery"] == issues, result
        assert not build.exists() and not cache.exists() and (protected / "payload").is_file()
        saved = run("--report")
        assert result == run("--report", "--json") and all(issue in saved for issue in issues), saved

        select = ("--only-target-exact", "Nested")
        preview = run("--dry-run", "--json", "--exit-code", *select, warnings=[warnings[-1]])
        assert preview["would_skip"] == "discovery_incomplete" and preview["targets"] == [], preview
        result = run("--force", "--json", *select, warnings=[warnings[-1]])
        assert result["result"] == "discovery_incomplete" and result["incomplete_discovery"] == [issues[-1]], result
finally:
    locked.chmod(0o700)
assert (locked / "nested" / "payload").is_file()

# Either program can fail after writing part of a path. The fragment even
# names a real file, which a directory wildcard must never promote to a target.
fragment = prefix / "fragment" / "build"
fragment.parent.mkdir()
fragment.write_text("keep\n")
env["PATH"] = f"{root}:{env['PATH']}"
expected = {str(path) for path in (build, protected) if path.exists()}
for program in ("find", "sort"):
    env["REAL_TOOL"] = shutil.which(program)
    stub = root / program
    stub.write_text('#!/bin/sh\n"$REAL_TOOL" "$@" || exit 1\nprintf %s "$HOME/projects/fragment/build"\nexit 1\n')
    stub.chmod(0o755)
    inventory = run("--list-targets", "--json", "--only-target-exact", "Builds", warnings=[(2, prefix)])
    assert {t["path"] for t in inventory["targets"]} == expected and len(inventory["incomplete_discovery"]) == 1, inventory
    stub.unlink()
print("PASS: partial wildcard discovery reports affected rows and preserves complete, guarded matches.")
PARTIAL_DISCOVERY_PY

# A wildcard in the first component would make find walk the whole filesystem.
cat > "$TEST_ENV_DIR/glob_root.conf" <<'GLOBROOT'
safe|Root Wildcard|/*/build|Wildcard at the filesystem root|0||
safe|Root Dot|/./*/build|Root spelled with a dot|0||
safe|Root Climb|/tmp/../*/build|Root reached through ..|0||
GLOBROOT
if run_test_case "Wildcard Root Refusal" 0 "glob_root.log" \
     --list-targets --config "$TEST_ENV_DIR/glob_root.conf"; then
  if [[ "$(grep -c "wildcard must follow a literal directory" "$TEST_ENV_DIR/glob_root.log")" -eq 3 ]] \
     && grep -q '/\*/build' "$TEST_ENV_DIR/glob_root.log" \
     && ! grep -q '^Root ' "$TEST_ENV_DIR/glob_root.log"; then
    echo -e "${GREEN}PASS: root-level wildcards warn and produce no targets.${NC}"
  else
    echo -e "${RED}FAIL: expected warnings for all three root-level wildcards and no listed targets.${NC}"
    cat "$TEST_ENV_DIR/glob_root.log"
    exit 1
  fi
else
  exit 1
fi

# A "**" component spans several nesting levels, so one line covers a build
# directory class that occurs at more than one depth.
mkdir -p "$MOCK_HOME/deep/one/build" \
         "$MOCK_HOME/deep/one/two/build" \
         "$MOCK_HOME/deep/one/two/three/build-asan"
cat > "$TEST_ENV_DIR/glob_rec.conf" <<'GLOBREC'
safe|Nested Builds|$HOME/deep/**/build*|Build output at any nesting level|0||
GLOBREC
if run_test_case "Wildcard Recursive Expansion" 0 "glob_rec.log" \
     --list-targets --config "$TEST_ENV_DIR/glob_rec.conf"; then
  if grep -q "deep/one/build" "$TEST_ENV_DIR/glob_rec.log" \
     && grep -q "deep/one/two/build" "$TEST_ENV_DIR/glob_rec.log" \
     && grep -q "deep/one/two/three/build-asan" "$TEST_ENV_DIR/glob_rec.log"; then
    echo -e "${GREEN}PASS: one '**' pattern matched build directories at three different depths.${NC}"
  else
    echo -e "${RED}FAIL: '**' did not span nesting levels.${NC}"
    cat "$TEST_ENV_DIR/glob_rec.log"
    exit 1
  fi
else
  exit 1
fi

# A trailing wildcard must name the directory itself, not swallow the paths below
# it, and a build directory nested inside an already matched one must not become a
# second target -- cleaning the parent would delete what the child still refers to.
mkdir -p "$MOCK_HOME/deep/one/build/CMakeFiles/sub" \
         "$MOCK_HOME/deep/one/build/nested/build"
if run_test_case "Wildcard Recursive No Overlap" 0 "glob_overlap.log" \
     --list-targets --config "$TEST_ENV_DIR/glob_rec.conf"; then
  if ! grep -q "build/CMakeFiles" "$TEST_ENV_DIR/glob_overlap.log" \
     && ! grep -q "build/nested/build" "$TEST_ENV_DIR/glob_overlap.log" \
     && grep -q "deep/one/build" "$TEST_ENV_DIR/glob_overlap.log"; then
    echo -e "${GREEN}PASS: recursion matched the directory itself and pruned nested matches.${NC}"
  else
    echo -e "${RED}FAIL: recursive expansion emitted paths below an already matched directory.${NC}"
    cat "$TEST_ENV_DIR/glob_overlap.log"
    exit 1
  fi
else
  exit 1
fi

# Without "**" the fixed-depth rule must still hold, so the two forms stay distinct.
cat > "$TEST_ENV_DIR/glob_fixed.conf" <<'GLOBFIXED'
safe|Shallow Builds|$HOME/deep/*/build*|Build output one level down|0||
GLOBFIXED
if run_test_case "Wildcard Fixed Depth Unchanged" 0 "glob_fixed.log" \
     --list-targets --config "$TEST_ENV_DIR/glob_fixed.conf"; then
  if grep -q "deep/one/build" "$TEST_ENV_DIR/glob_fixed.log" \
     && ! grep -q "deep/one/two/build" "$TEST_ENV_DIR/glob_fixed.log"; then
    echo -e "${GREEN}PASS: a pattern without '**' still matches exactly one depth.${NC}"
  else
    echo -e "${RED}FAIL: a non-recursive pattern crossed nesting levels.${NC}"
    cat "$TEST_ENV_DIR/glob_fixed.log"
    exit 1
  fi
else
  exit 1
fi

# The recursion ceiling must actually bound the search: a directory below the
# documented limit is not matched, so a mistyped pattern cannot walk a deep tree.
glob_ceiling=$(grep -m1 '^GLOB_RECURSION_MAX_DEPTH=' "$CLEANER_SH" | cut -d= -f2)
if [[ ! "$glob_ceiling" =~ ^[0-9]+$ ]]; then
  echo -e "${RED}FAIL: could not read GLOB_RECURSION_MAX_DEPTH from cleaner.sh.${NC}"
  exit 1
fi
glob_too_deep="$MOCK_HOME/ceiling"
for _ in $(seq 1 "$((glob_ceiling + 1))"); do
  glob_too_deep="$glob_too_deep/d"
done
mkdir -p "$glob_too_deep/build" "$MOCK_HOME/ceiling/d/build"
cat > "$TEST_ENV_DIR/glob_ceiling.conf" <<'GLOBCEIL'
safe|Ceiling Builds|$HOME/ceiling/**/build|Build output under the recursion ceiling|0||
GLOBCEIL
if run_test_case "Wildcard Recursion Ceiling" 0 "glob_ceiling.log" \
     --list-targets --config "$TEST_ENV_DIR/glob_ceiling.conf"; then
  if grep -q "ceiling/d/build" "$TEST_ENV_DIR/glob_ceiling.log" \
     && ! grep -q "$glob_too_deep/build" "$TEST_ENV_DIR/glob_ceiling.log"; then
    echo -e "${GREEN}PASS: recursion stops at the documented ceiling of $glob_ceiling levels.${NC}"
  else
    echo -e "${RED}FAIL: recursion was not bounded by GLOB_RECURSION_MAX_DEPTH=$glob_ceiling.${NC}"
    cat "$TEST_ENV_DIR/glob_ceiling.log"
    exit 1
  fi
else
  exit 1
fi

# Preserve source trees and mixed-content parents alongside dedicated kit builds.
python3 - "$CLEANER_SH" "$TEST_ENV_DIR" <<'CXX_FILTER_PY'
import json, os, pathlib, subprocess, sys, tempfile
cleaner, test_dir = sys.argv[1:]
for wildcard in (True, False):
    with tempfile.TemporaryDirectory(prefix="cxx-build-filter-", dir=test_dir) as directory:
        root = pathlib.Path(directory)
        home = root / "home"
        projects = home / "projects"
        files = (
            "buildtools/CMakeLists.txt", "buildtools/src/main.c", "buildtools/build/CMakeCache.txt",
            "build-insource/CMakeLists.txt", "build-insource/CMakeCache.txt",
            "build-meson/meson.build", "build-meson/build.ninja",
            "build-linked/keep.c", "build-real/CMakeCache.txt",
            "build-multi/Release/CMakeCache.txt", "build-multi/Debug/build.ninja",
            "builds/kit/CMakeCache.txt", "builds/notes/design.txt",
            "build-loose/kit/CMakeCache.txt", "build-loose/.notes",
        )
        for name in files:
            path = projects / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text("fixture payload\n")
        commands = root / "compile_commands.json"
        commands.write_text("[]\n")
        link = projects / "build-linked/compile_commands.json"
        link.symlink_to(commands)
        config = root / "filter.conf"
        paths = ["$HOME/projects/build*"] if wildcard else [
            "$HOME/projects/" + name for name in
            ("buildtools", "build-insource", "build-meson", "build-linked", "build-real", "build-multi",
             "builds", "build-loose")
        ]
        config.write_text("".join(
            f"safe|Build Filter|{path}|Generated output only|0||filter:cxx_build\n" for path in paths
        ))
        env = dict(os.environ, HOME=str(home), XDG_STATE_HOME=str(root / "state"))
        args = [cleaner, "--config", str(config)]
        result = subprocess.run(args + ["--json", "--dry-run"], env=env, capture_output=True, text=True)
        assert result.returncode == 0, (result.stdout, result.stderr)
        targets = json.loads(result.stdout)["targets"]
        expected = {str(projects / name) for name in ("build-real", "build-multi")}
        assert {target["path"] for target in targets} == expected, (wildcard, targets)
        assert all(target["status"] == "found" for target in targets), targets
        result = subprocess.run(args + ["--clean", "--force"], env=env, capture_output=True, text=True)
        assert result.returncode == 0, (result.stdout, result.stderr)
        for name in files:
            if name.startswith(("build-real/", "build-multi/")):
                continue
            assert (projects / name).is_file(), (wildcard, name, result.stdout)
        assert link.is_symlink() and commands.is_file(), result.stdout
        assert all(not pathlib.Path(path).exists() for path in expected), result.stdout
print("PASS: Wildcard and literal C++ build filters preserve source roots, linked markers and mixed directories, and clean direct and multi-kit builds.")
CXX_FILTER_PY

# filter:cxx_build selects expanded matches by contents rather than by name, so a
# source directory whose name merely starts with "build" is excluded while a real
# build tree -- including a qmake layout whose marker sits one level down -- is kept.
mkdir -p "$MOCK_HOME/src/cmakeproj/build" \
         "$MOCK_HOME/src/qmakeproj/build/Desktop-Debug" \
         "$MOCK_HOME/src/libproj/builder"
# Non-empty on purpose: a target whose total size is 0 B is reported already clean
# and never deleted, so empty markers would not exercise the cleanup path below.
echo "CMAKE_CACHE_MAJOR_VERSION:INTERNAL=3" > "$MOCK_HOME/src/cmakeproj/build/CMakeCache.txt"
echo "QMAKE_STASH" > "$MOCK_HOME/src/qmakeproj/build/Desktop-Debug/.qmake.stash"
echo "module.exports = {}" > "$MOCK_HOME/src/libproj/builder/index.js"
cat > "$TEST_ENV_DIR/glob_filter.conf" <<'GLOBFILT'
safe|Filtered Builds|$HOME/src/**/build*|Real build trees only|0||filter:cxx_build
GLOBFILT
cat > "$TEST_ENV_DIR/glob_nofilter.conf" <<'GLOBNOFILT'
safe|Unfiltered Builds|$HOME/src/**/build*|Name matches only|0||
GLOBNOFILT
if run_test_case "Wildcard Build Marker Filter" 0 "glob_filter.log" \
     --list-targets --config "$TEST_ENV_DIR/glob_filter.conf"; then
  if grep -q "cmakeproj/build" "$TEST_ENV_DIR/glob_filter.log" \
     && grep -q "qmakeproj/build" "$TEST_ENV_DIR/glob_filter.log" \
     && ! grep -q "libproj/builder" "$TEST_ENV_DIR/glob_filter.log"; then
    echo -e "${GREEN}PASS: filter:cxx_build kept both build trees and excluded the source directory.${NC}"
  else
    echo -e "${RED}FAIL: filter:cxx_build selected the wrong directories.${NC}"
    cat "$TEST_ENV_DIR/glob_filter.log"
    exit 1
  fi
else
  exit 1
fi

# Without the token the behaviour must be unchanged, so the filter is opt-in only.
if run_test_case "Wildcard Filter Is Opt In" 0 "glob_nofilter.log" \
     --list-targets --config "$TEST_ENV_DIR/glob_nofilter.conf"; then
  if grep -q "libproj/builder" "$TEST_ENV_DIR/glob_nofilter.log"; then
    echo -e "${GREEN}PASS: the same pattern without the token still matches by name alone.${NC}"
  else
    echo -e "${RED}FAIL: name-only expansion changed when the filter token was absent.${NC}"
    cat "$TEST_ENV_DIR/glob_nofilter.log"
    exit 1
  fi
else
  exit 1
fi

# An unknown filter: token must be rejected exactly like an unknown action:.
cat > "$TEST_ENV_DIR/glob_badfilter.conf" <<'GLOBBAD'
safe|Bad Filter|$HOME/src/**/build*|Unknown filter token|0||filter:nosuchfilter
GLOBBAD
if run_test_case "Unknown Filter Token Rejected" 1 "glob_badfilter.log" \
     --check-config --config "$TEST_ENV_DIR/glob_badfilter.conf"; then
  if grep -q "Unknown action 'filter:nosuchfilter'" "$TEST_ENV_DIR/glob_badfilter.log"; then
    echo -e "${GREEN}PASS: an unknown filter token is rejected with a line-numbered error.${NC}"
  else
    echo -e "${RED}FAIL: an unknown filter token was not rejected.${NC}"
    cat "$TEST_ENV_DIR/glob_badfilter.log"
    exit 1
  fi
else
  exit 1
fi

# A filter token must never be executed as an action during a real cleanup.
if run_test_case "Filter Token Is Not An Action" 0 "glob_filter_clean.log" \
     --clean --force --config "$TEST_ENV_DIR/glob_filter.conf"; then
  if ! grep -q "Executing action" "$TEST_ENV_DIR/glob_filter_clean.log" \
     && ! grep -q "Unknown action" "$TEST_ENV_DIR/glob_filter_clean.log" \
     && [[ ! -f "$MOCK_HOME/src/cmakeproj/build/CMakeCache.txt" ]] \
     && [[ -f "$MOCK_HOME/src/libproj/builder/index.js" ]]; then
    echo -e "${GREEN}PASS: the filter token cleaned the build trees and never ran as an action.${NC}"
  else
    echo -e "${RED}FAIL: the filter token was treated as an action or cleaned the wrong directory.${NC}"
    cat "$TEST_ENV_DIR/glob_filter_clean.log"
    exit 1
  fi
else
  exit 1
fi

# Line numbers must survive expansion: an error after a wildcard line still cites
# its real physical line, not a position shifted by the expanded matches.
cat > "$TEST_ENV_DIR/glob_lineno.conf" <<'GLOBLINENO'
safe|Project Builds|$HOME/projects/*/build*|Per-project build output|0||
safe|Broken|$HOME/x|too few fields
GLOBLINENO
if run_test_case "Wildcard Line Number Fidelity" 1 "glob_lineno.log" \
     --check-config --config "$TEST_ENV_DIR/glob_lineno.conf"; then
  if grep -q ":2: expected 5-8 fields" "$TEST_ENV_DIR/glob_lineno.log"; then
    echo -e "${GREEN}PASS: config errors still cite the real source line after expansion.${NC}"
  else
    echo -e "${RED}FAIL: expansion shifted the reported config line number.${NC}"
    cat "$TEST_ENV_DIR/glob_lineno.log"
    exit 1
  fi
else
  exit 1
fi

# 60. Test Case: cmdline: guards a tool whose process name is not its own. A tool
# launched through a shared runtime runs as "electron" or "node", so exact-comm
# matching silently never fires and its data would be deleted while it is open.
echo -e "\n${BOLD}Test Case: Cmdline Process Guard${NC}"
mkdir -p "$MOCK_HOME/guarded"
echo "payload" > "$MOCK_HOME/guarded/data.txt"
cat > "$TEST_ENV_DIR/cmdline_guard.conf" <<'CMDGUARD'
safe|Cmdline Guarded|$HOME/guarded|Blocked while the runtime process lives|0|cmdline:mock_cmdline_proc|
CMDGUARD

# A real sibling process: not our ancestor, not our descendant, and genuinely alive.
sleep 60 &
mock_cmdline_pid=$!
echo "$mock_cmdline_pid" > "$TEST_ENV_DIR/mock_cmdline_pid"

if run_test_case "Blocked Process Pid" 0 "cmdline_block.log" \
     --config "$TEST_ENV_DIR/cmdline_guard.conf" --dry-run; then
  if grep -q "BLOCKED.*Cmdline Guarded.*'cmdline:mock_cmdline_proc'.* (pid $mock_cmdline_pid)$" "$TEST_ENV_DIR/cmdline_block.log" \
     && [[ -f "$MOCK_HOME/guarded/data.txt" ]]; then
    echo -e "${GREEN}PASS: a cmdline: token blocked the target and named its PID in the status line.${NC}"
  else
    echo -e "${RED}FAIL: the cmdline: token did not block the target.${NC}"
    cat "$TEST_ENV_DIR/cmdline_block.log"
    kill "$mock_cmdline_pid" 2>/dev/null || true
    exit 1
  fi
else
  kill "$mock_cmdline_pid" 2>/dev/null || true
  exit 1
fi

if ! run_test_case "Blocked Process Pid JSON" 0 "cmdline_block_json.log" \
     --config "$TEST_ENV_DIR/cmdline_guard.conf" --dry-run --json \
   || ! python3 - "$TEST_ENV_DIR/cmdline_block_json.log" <<'PY'
import json, sys
target, = json.load(open(sys.argv[1]))["targets"]
assert target["status"] == "blocked", target
assert target["reason"] == "process 'cmdline:mock_cmdline_proc' is active", target
PY
then
  echo -e "${RED}FAIL: the blocked target's JSON reason changed.${NC}"
  kill "$mock_cmdline_pid" 2>/dev/null || true
  exit 1
fi

# Once the process is gone the target must become cleanable again: a dead PID in the
# match set is not an application still running.
# wait reports 143 for a signalled job; tolerate it so set -e does not abort here.
kill "$mock_cmdline_pid" 2>/dev/null || true
wait "$mock_cmdline_pid" 2>/dev/null || true
echo "$mock_cmdline_pid" > "$TEST_ENV_DIR/mock_cmdline_pid"
if run_test_case "Cmdline Guard Releases" 0 "cmdline_release.log" --debug \
     --config "$TEST_ENV_DIR/cmdline_guard.conf"; then
  if grep -q "FOUND.*Cmdline Guarded" "$TEST_ENV_DIR/cmdline_release.log"; then
    echo -e "${GREEN}PASS: a dead PID in the match set does not block the target.${NC}"
  else
    echo -e "${RED}FAIL: the target stayed blocked after the process exited.${NC}"
    cat "$TEST_ENV_DIR/cmdline_release.log"
    exit 1
  fi
else
  exit 1
fi

# The pattern appearing in our own invocation, our invoking shell, or a live
# child spawned during the run must never block: pgrep -f matches all three,
# so _cmdline_match must filter the ancestry chain and _is_own_descendant while
# still blocking on an unrelated live sibling PID.
cat > "$TEST_ENV_DIR/cmdline_self.conf" <<'CMDSELF'
safe|mock_cmdline_proc|$HOME/guarded|Pattern appears in our own argv|0|cmdline:mock_cmdline_proc|
CMDSELF
cp "$TEST_ENV_DIR/bin/pgrep" "$TEST_ENV_DIR/pgrep.cmdline_self.bak"
cat > "$TEST_ENV_DIR/bin/pgrep" <<'PGREP_SELF'
#!/usr/bin/env bash
if [[ "$1" == "-f" ]]; then
  shift
  [[ "$1" == "--" ]] && shift
  if [[ "$1" == *mock_cmdline_proc* ]]; then
    parent_pid=$(cat "${TEST_ENV_DIR}/cmdline_self_parent_pid" 2>/dev/null || true)
    p=$$
    chain=()
    while [[ -n "$p" && "$p" != 0 ]]; do
      chain+=("$p")
      [[ "$p" == "$parent_pid" ]] && break
      p=$(awk '/^PPid:/{print $2}' "/proc/$p/status" 2>/dev/null)
    done
    n=${#chain[@]}
    # Walk from pgrep up to the test runner: is_process_running sits between
    # cleaner ($$) and _cmdline_match ($BASHPID), so it is a live child of
    # cleaner not covered by ancestry.
    if (( n < 5 )) || [[ "${chain[$((n - 1))]}" != "$parent_pid" ]]; then
      exit 2
    fi
    cleaner_pid="${chain[$((n - 2))]}"
    child_pid="${chain[$((n - 3))]}"
    printf '%s %s %s\n' "$cleaner_pid" "$parent_pid" "$child_pid" > "${TEST_ENV_DIR}/cmdline_self_emitted"
    printf '%s\n%s\n%s\n' "$cleaner_pid" "$parent_pid" "$child_pid"
    if [[ -r "${TEST_ENV_DIR}/mock_cmdline_pid" ]]; then
      cat "${TEST_ENV_DIR}/mock_cmdline_pid"
    fi
    exit 0
  fi
fi
exit 1
PGREP_SELF
chmod +x "$TEST_ENV_DIR/bin/pgrep"
rm -f "$TEST_ENV_DIR/mock_cmdline_pid" "$TEST_ENV_DIR/cmdline_self_emitted"
printf '%s\n' "$BASHPID" > "$TEST_ENV_DIR/cmdline_self_parent_pid"
cmdline_self_ok=true
if ! run_test_case "Cmdline Guard Ignores Self" 0 "cmdline_self.log" --debug \
     --config "$TEST_ENV_DIR/cmdline_self.conf" --only-target mock_cmdline_proc \
   || ! [[ -r "$TEST_ENV_DIR/cmdline_self_emitted" ]] \
   || ! read -r _cs_self _cs_parent _cs_child < "$TEST_ENV_DIR/cmdline_self_emitted" \
   || [[ ! "$_cs_self" =~ ^[[:digit:]]+$ || ! "$_cs_parent" =~ ^[[:digit:]]+$ || ! "$_cs_child" =~ ^[[:digit:]]+$ ]] \
   || [[ "$_cs_parent" != "$BASHPID" || "$_cs_self" == "$_cs_parent" || "$_cs_self" == "$_cs_child" || "$_cs_parent" == "$_cs_child" ]] \
   || ! grep -q "FOUND.*mock_cmdline_proc" "$TEST_ENV_DIR/cmdline_self.log" \
   || grep -q "BLOCKED.*mock_cmdline_proc" "$TEST_ENV_DIR/cmdline_self.log"; then
  cmdline_self_ok=false
fi
sleep 60 &
cmdline_ctrl_pid=$!
printf '%s\n' "$cmdline_ctrl_pid" > "$TEST_ENV_DIR/mock_cmdline_pid"
printf '%s\n' "$BASHPID" > "$TEST_ENV_DIR/cmdline_self_parent_pid"
if [[ "$cmdline_self_ok" == true ]]; then
  if ! run_test_case "Cmdline Guard Self Filter Control" 0 "cmdline_self_ctrl.log" --debug \
       --config "$TEST_ENV_DIR/cmdline_self.conf" --only-target mock_cmdline_proc \
     || ! grep -q "BLOCKED.*mock_cmdline_proc.*'cmdline:mock_cmdline_proc'.* (pid $cmdline_ctrl_pid)$" "$TEST_ENV_DIR/cmdline_self_ctrl.log" \
     || grep -q "FOUND.*mock_cmdline_proc" "$TEST_ENV_DIR/cmdline_self_ctrl.log" \
     || [[ ! -f "$MOCK_HOME/guarded/data.txt" ]]; then
    cmdline_self_ok=false
  fi
fi
kill "$cmdline_ctrl_pid" 2>/dev/null || true
wait "$cmdline_ctrl_pid" 2>/dev/null || true
mv "$TEST_ENV_DIR/pgrep.cmdline_self.bak" "$TEST_ENV_DIR/bin/pgrep"
rm -f "$TEST_ENV_DIR/mock_cmdline_pid" "$TEST_ENV_DIR/cmdline_self_parent_pid" "$TEST_ENV_DIR/cmdline_self_emitted"
if [[ "$cmdline_self_ok" == true ]]; then
  echo -e "${GREEN}PASS: cmdline guard ignores cleaner, its parent and its live child while blocking on an unrelated live PID.${NC}"
else
  echo -e "${RED}FAIL: cmdline guard self/ancestry/descendant filter or unrelated-PID control failed.${NC}"
  cat "$TEST_ENV_DIR/cmdline_self.log" 2>/dev/null || true
  cat "$TEST_ENV_DIR/cmdline_self_ctrl.log" 2>/dev/null || true
  exit 1
fi

# A bare token must keep matching comm exactly, so the two forms stay distinct.
cat > "$TEST_ENV_DIR/cmdline_bare.conf" <<'CMDBARE'
safe|Bare Token|$HOME/guarded|Exact comm match only|0|mock_running_proc|
CMDBARE
if run_test_case "Bare Token Still Matches Comm" 0 "cmdline_bare.log" \
     --config "$TEST_ENV_DIR/cmdline_bare.conf"; then
  if grep -q "BLOCKED.*Bare Token.*'mock_running_proc'" "$TEST_ENV_DIR/cmdline_bare.log" \
     && ! grep -q ' (pid ' "$TEST_ENV_DIR/cmdline_bare.log" \
     && [[ -f "$MOCK_HOME/guarded/data.txt" ]]; then
    echo -e "${GREEN}PASS: a successful pgrep with no output still blocks without a PID suffix.${NC}"
  else
    echo -e "${RED}FAIL: bare-token behaviour changed.${NC}"
    cat "$TEST_ENV_DIR/cmdline_bare.log"
    exit 1
  fi
else
  exit 1
fi

# A plain name may contain '.'. The kernel still stores only 15 characters, and
# pgrep -x refuses the longer form, so python3.13-debug must be compared as
# python3.13-debu. A space after "cmdline:" is not part of the pattern.
cp "$TEST_ENV_DIR/bin/pgrep" "$TEST_ENV_DIR/pgrep.default"
cat > "$TEST_ENV_DIR/bin/pgrep" <<'PGREP_TOKEN'
#!/usr/bin/env bash
[[ "${1:-}" == "-x" && "${2:-}" == "--" ]] && set -- "$1" "${@:3}"
# Record the pattern this stub actually searched for.
record_pattern() {
  printf '%s\n' "$1" >> "$TEST_ENV_DIR/pgrep_patterns"
}
if [[ "$1" == "-x" ]]; then
  record_pattern "$2"
  if [[ "$2" =~ ^[[:alnum:]._-]+$ ]] && (LC_ALL=C; (( ${#2} > 15 ))); then
    echo "pgrep: pattern that searches for process name longer than 15 characters will result in zero matches" >&2
    exit 1
  fi
  [[ "$2" == "python3.13-debu" ]]
  exit $?
fi
if [[ "$1" == "-f" ]]; then
  shift
  [[ "$1" == "--" ]] && shift
  record_pattern "$1"
  if [[ "$1" == "/some/path" && -r "${TEST_ENV_DIR:-}/mock_cmdline_pid" ]]; then
    cat "${TEST_ENV_DIR}/mock_cmdline_pid"
    exit 0
  fi
  exit 1
fi
exit 1
PGREP_TOKEN
chmod +x "$TEST_ENV_DIR/bin/pgrep"
mkdir -p "$MOCK_HOME/token-guard/dotted" "$MOCK_HOME/token-guard/spaced"
echo "payload" > "$MOCK_HOME/token-guard/dotted/data.txt"
echo "payload" > "$MOCK_HOME/token-guard/spaced/data.txt"
cat > "$TEST_ENV_DIR/token_forms.conf" <<'TOKENFORMS'
safe|Dotted Comm|$HOME/token-guard/dotted|Long plain name with a dot|0|python3.13-debug|
safe|Spaced Cmdline|$HOME/token-guard/spaced|Space after the cmdline colon|0|cmdline: /some/path|
TOKENFORMS
sleep 60 &
token_forms_pid=$!
echo "$token_forms_pid" > "$TEST_ENV_DIR/mock_cmdline_pid"
: > "$TEST_ENV_DIR/pgrep_patterns"
token_forms_ok=true
if ! run_test_case "Dotted Comm And Spaced Cmdline Block" 0 "token_forms.log" \
     --dry-run --config "$TEST_ENV_DIR/token_forms.conf" \
   || ! grep -q "BLOCKED.*Dotted Comm.*'python3.13-debug'" "$TEST_ENV_DIR/token_forms.log" \
   || ! grep -q "BLOCKED.*Spaced Cmdline.*'cmdline: /some/path'" "$TEST_ENV_DIR/token_forms.log" \
   || ! grep -qx 'python3.13-debu' "$TEST_ENV_DIR/pgrep_patterns" \
   || ! grep -qx '/some/path' "$TEST_ENV_DIR/pgrep_patterns" \
   || grep -qx 'python3.13-debug' "$TEST_ENV_DIR/pgrep_patterns" \
   || grep -q ' /some/path' "$TEST_ENV_DIR/pgrep_patterns"; then
  token_forms_ok=false
fi
: > "$TEST_ENV_DIR/pgrep_patterns"
if [[ "$token_forms_ok" == true ]] \
   && run_test_case "Dotted Comm And Spaced Cmdline Stay" 0 "token_forms_clean.log" \
        --clean --force --config "$TEST_ENV_DIR/token_forms.conf" \
   && grep -q "BLOCKED.*Dotted Comm.*'python3.13-debug'" "$TEST_ENV_DIR/token_forms_clean.log" \
   && grep -q "BLOCKED.*Spaced Cmdline.*'cmdline: /some/path'" "$TEST_ENV_DIR/token_forms_clean.log" \
   && [[ -f "$MOCK_HOME/token-guard/dotted/data.txt" ]] \
   && [[ -f "$MOCK_HOME/token-guard/spaced/data.txt" ]] \
   && grep -qx 'python3.13-debu' "$TEST_ENV_DIR/pgrep_patterns" \
   && grep -qx '/some/path' "$TEST_ENV_DIR/pgrep_patterns"; then
  echo -e "${GREEN}PASS: a dotted 16-character name and a spaced cmdline: token both block, and neither target is deleted.${NC}"
else
  token_forms_ok=false
  echo -e "${RED}FAIL: a dotted long name or a spaced cmdline: token did not block cleanup.${NC}"
  cat "$TEST_ENV_DIR/token_forms.log" "$TEST_ENV_DIR/token_forms_clean.log" "$TEST_ENV_DIR/pgrep_patterns" 2>/dev/null || true
fi
kill "$token_forms_pid" 2>/dev/null || true
wait "$token_forms_pid" 2>/dev/null || true
cp "$TEST_ENV_DIR/pgrep.default" "$TEST_ENV_DIR/bin/pgrep"
chmod +x "$TEST_ENV_DIR/bin/pgrep"
rm -f "$TEST_ENV_DIR/pgrep.default" "$TEST_ENV_DIR/mock_cmdline_pid"
if [[ "$token_forms_ok" != true ]]; then
  exit 1
fi

# An empty pattern after the prefix would match every process, so it is rejected.
cat > "$TEST_ENV_DIR/cmdline_empty.conf" <<'CMDEMPTY'
safe|Empty Pattern|$HOME/guarded|No pattern after the prefix|0|cmdline:|
CMDEMPTY
if run_test_case "Empty Cmdline Pattern Rejected" 1 "cmdline_empty.log" \
     --check-config --config "$TEST_ENV_DIR/cmdline_empty.conf"; then
  if grep -q "empty pattern after 'cmdline:'" "$TEST_ENV_DIR/cmdline_empty.log"; then
    echo -e "${GREEN}PASS: an empty cmdline: pattern is rejected with a line-numbered error.${NC}"
  else
    echo -e "${RED}FAIL: an empty cmdline: pattern was accepted.${NC}"
    cat "$TEST_ENV_DIR/cmdline_empty.log"
    exit 1
  fi
else
  exit 1
fi

# Query errors must preserve guarded targets before sizing, sudo, or actions.
python3 - "$CLEANER_SH" <<'PROCESS_QUERY_PY'
import json, os, pathlib, shutil, subprocess, sys, tempfile
with tempfile.TemporaryDirectory(prefix="cleaner-process-query-") as directory:
    root = pathlib.Path(directory)
    real_du = shutil.which("du")
    for mode in ("comm", "cmdline"):
        for query in ("error2", "error127", "partial-error", "later-error", "invalid-regex", "missing", "no-match", "active"):
            label = mode + " " + query
            print("Test Case: Process Query " + label, flush=True)
            case = root / (mode + "-" + query)
            home, bindir = case / "home", case / "bin"
            home.mkdir(parents=True); bindir.mkdir()
            trace = case / "calls"
            for tool in "bash basename cat dirname realpath sed du df awk tr id sort find stat date rm mktemp mkdir mv cp chmod rmdir cut grep flock true test".split():
                executable = shutil.which(tool)
                if executable:
                    (bindir / tool).symlink_to(executable)
            if query != "missing":
                (bindir / "pgrep").write_text('#!/bin/bash\n'
                    '[[ "${!#}" != absent ]] || exit 1\n'
                    'case "$PROCESS_QUERY" in\n'
                    ' error2|later-error) exit 2 ;;\n'
                    ' error127) exit 127 ;;\n'
                    ' partial-error) printf "%s\\n" "$PROCESS_PID"; exit 2 ;;\n'
                    ' invalid-regex) [[ "${!#}" == "[" ]] && exit 2; exit 0 ;;\n'
                    ' no-match) exit 1 ;;\n'
                    ' active) printf "%s\\n" "$PROCESS_PID"; exit 0 ;;\n'
                    'esac\n')
            for tool in ("uv", "apt-get", "sudo"):
                (bindir / tool).write_text('#!/bin/bash\nprintf "%s\\n" "${0##*/}" >> "$PROCESS_TRACE"\n'
                    + ('while [[ "${1:-}" == -* ]]; do shift; done\nexec "$@"\n' if tool == "sudo" else 'exit 0\n'))
            (bindir / "du").unlink()
            (bindir / "du").write_text('#!/bin/bash\nfor arg in "$@"; do\n'
                ' [[ "$arg" != "$HOME/guarded"* ]] || printf "guarded du\\n" >> "$PROCESS_TRACE"\n'
                'done\nexec "$PROCESS_REAL_DU" "$@"\n')
            for executable in bindir.iterdir():
                if not executable.is_symlink(): executable.chmod(0o755)
            token = "[" if query == "invalid-regex" else "guard_app"
            if mode == "cmdline": token = "cmdline:" + token
            if query == "later-error": token = "absent," + token
            config = case / "cleaner.conf"
            config.write_text("\n".join([
                f"safe|Guarded|$HOME/guarded|Guarded payload|0|{token}|",
                f"safe|Guarded User Action|$HOME/guarded-user|Guarded prune|0|{token}|action:uv_cache_prune",
                f"medium|Guarded System Action|$HOME/guarded-system|Guarded package cache|0|{token}|action:apt_clean",
                "safe|Ungated|$HOME/ungated|Independent payload|0||",
            ]) + "\n")
            for leaf in ("guarded", "guarded-user", "guarded-system", "ungated"):
                (home / leaf).mkdir(); (home / leaf / "payload").write_text("preserve\n")
            env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
            env.update(HOME=str(home), PATH=str(bindir), XDG_STATE_HOME=str(home / "state"), NO_COLOR="1",
                       PROCESS_QUERY=query, PROCESS_TRACE=str(trace), PROCESS_PID=str(os.getpid()),
                       PROCESS_REAL_DU=real_du)
            # A sibling PID exercises active cmdline matching without ancestry filtering.
            with subprocess.Popen(["/bin/sleep", "30"]) as active:
                if query == "active": env["PROCESS_PID"] = str(active.pid)
                try:
                    def run(flags):
                        result = subprocess.run([sys.argv[1], "--config", str(config), "--risk", "medium"] + flags,
                                                env=env, capture_output=True, text=True, timeout=15)
                        assert result.returncode == 0, (label, result)
                        return result.stdout
                    expected = "found" if query == "no-match" else "blocked" if query == "active" else "skipped"
                    data = json.loads(run(["--dry-run", "--json"]))
                    guarded = [target for target in data["targets"] if target["name"].startswith("Guarded")]
                    assert len(guarded) == 3 and all(t["status"] == expected for t in guarded), (label, data)
                    if expected == "skipped":
                        assert all(t["bytes"] == 0 and "process check failed" in t["reason"] and token.split(",")[-1] in t["reason"] for t in guarded), (label, guarded)
                        assert "process check failed" in run(["--dry-run"]), label
                    output = run(["--force"])
                    assert not (home / "ungated").exists(), (label, output)
                    if expected != "found":
                        assert all((home / leaf / "payload").read_text() == "preserve\n" for leaf in ("guarded", "guarded-user", "guarded-system")), label
                        if expected == "blocked":
                            # Preview and --force each du the ordinary path for the in-use estimate.
                            # Action rows stay unsized, and sudo/action binaries stay uncalled.
                            calls = trace.read_text()
                            assert calls == "guarded du\nguarded du\n", (label, calls)
                            assert all(target["bytes"] == 0 for target in guarded), (label, guarded)
                        else:
                            assert not trace.exists(), (label, trace.read_text() if trace.exists() else "")
                    else:
                        assert not (home / "guarded").exists(), label
                        calls = trace.read_text()
                        assert "uv\n" in calls and "apt-get\n" in calls and "sudo\n" in calls, calls
                finally:
                    active.terminate(); active.wait()
            print("PASS: Process Query " + label, flush=True)
PROCESS_QUERY_PY

# Excluding a whole single-file target must prevent the move/delete, even when
# another eligible target makes the total nonzero and enables the execution pass.
for exclusion_mode in delete trash; do
  setup_mock_env
  printf 'preserve exactly\n' > "$MOCK_HOME/keep.log"
  printf 'discard\n' > "$MOCK_HOME/discard.tmp"
  cat > "$TEST_ENV_DIR/excluded_file.conf" <<'EXCLUDEFILE'
safe|Excluded File|$HOME/keep.log|Must remain untouched|0||
safe|Eligible File|$HOME/discard.tmp|Sibling enables cleanup|0||
EXCLUDEFILE
  exclusion_args=()
  [[ "$exclusion_mode" == trash ]] && exclusion_args+=(--trash)
  if run_test_case "Excluded Single File ($exclusion_mode)" 0 "excluded_file.log" \
       --config "$TEST_ENV_DIR/excluded_file.conf" --force --exclude '*.log' "${exclusion_args[@]}" \
     && grep -qx 'preserve exactly' "$MOCK_HOME/keep.log" \
     && [[ ! -e "$MOCK_HOME/discard.tmp" ]]; then
    if [[ "$exclusion_mode" == trash ]]; then
      quarantine_meta=$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -name quarantine.meta)
      if grep -qF '/keep.log|' "$quarantine_meta" \
         || ! grep -qF '/discard.tmp|' "$quarantine_meta"; then
        echo -e "${RED}FAIL: quarantine did not preserve the single-file exclusion.${NC}"
        exit 1
      fi
    fi
    echo -e "${GREEN}PASS: excluded single file stays intact during $exclusion_mode while its sibling is cleaned.${NC}"
  else
    echo -e "${RED}FAIL: excluded single file was moved or deleted during $exclusion_mode.${NC}"
    cat "$TEST_ENV_DIR/excluded_file.log"
    exit 1
  fi
done

# Whitespace is valid around config fields, and a literal path must obey its
# filter just as a wildcard does. Exercise the shared inventory/cleanup stream.
for filter_form in wildcard literal; do
  setup_mock_env
  mkdir -p "$MOCK_HOME/filter/build-source" "$MOCK_HOME/filter/build-real"
  printf 'source\n' > "$MOCK_HOME/filter/build-source/keep.c"
  printf 'generated\n' > "$MOCK_HOME/filter/build-real/CMakeCache.txt"
  if [[ "$filter_form" == wildcard ]]; then
    filter_paths=("\$HOME/filter/build-*")
  else
    filter_paths=("\$HOME/filter/build-source" "\$HOME/filter/build-real")
  fi
  printf 'safe|Filtered Build|%s|Only generated output|0|| filter:cxx_build \n' \
    "${filter_paths[@]}" > "$TEST_ENV_DIR/padded_filter.conf"
  for filter_output in human json; do
    filter_args=()
    [[ "$filter_output" == json ]] && filter_args+=(--json)
    if ! run_test_case "Build Filter Inventory ($filter_form $filter_output)" 0 "padded_filter.log" \
         --config "$TEST_ENV_DIR/padded_filter.conf" --list-targets "${filter_args[@]}" \
       || grep -q 'build-source' "$TEST_ENV_DIR/padded_filter.log" \
       || ! grep -q 'build-real' "$TEST_ENV_DIR/padded_filter.log"; then
      echo -e "${RED}FAIL: $filter_form inventory bypassed a padded build filter.${NC}"
      cat "$TEST_ENV_DIR/padded_filter.log"
      exit 1
    fi
  done
  if run_test_case "Build Filter Cleanup ($filter_form)" 0 "padded_filter_clean.log" \
       --config "$TEST_ENV_DIR/padded_filter.conf" --force \
     && grep -qx source "$MOCK_HOME/filter/build-source/keep.c" \
     && [[ ! -e "$MOCK_HOME/filter/build-real" ]]; then
    echo -e "${GREEN}PASS: $filter_form build filter preserves source and cleans generated output.${NC}"
  else
    echo -e "${RED}FAIL: $filter_form cleanup bypassed a padded build filter.${NC}"
    cat "$TEST_ENV_DIR/padded_filter_clean.log"
    exit 1
  fi
done

# Invalid wildcard records must be rejected even if they currently match nothing,
# before a valid sibling can be cleaned. All config consumers share this gate.
setup_mock_env
printf 'preserve\n' > "$MOCK_HOME/config-sentinel"
for invalid_record in \
  "safe|Absent|\$HOME/missing/*|Invalid age|nope||" \
  "safe|Absent|\$HOME/missing/*|Invalid action|0||filter:unknown" \
  "safe|Absent|\$HOME/missing/*|Extra field|0|||extra" \
  "safe|Absent|\$HOME/missing/*|Empty command pattern|0|cmdline:|"; do
  printf '%s\n' \
    "safe|Sentinel|\$HOME/config-sentinel|Must not be touched|0||" \
    '# Keep physical line numbering' "$invalid_record" > "$TEST_ENV_DIR/unmatched_invalid.conf"
  for validation_mode in check inventory json clean; do
    case "$validation_mode" in
      check) validation_args=(--check-config) ;;
      inventory) validation_args=(--list-targets) ;;
      json) validation_args=(--list-targets --json) ;;
      clean) validation_args=(--force) ;;
    esac
    if ! run_test_case "Unmatched Wildcard Validation ($validation_mode)" 1 "unmatched_invalid.log" \
         --config "$TEST_ENV_DIR/unmatched_invalid.conf" "${validation_args[@]}" \
       || ! grep -qF 'unmatched_invalid.conf:3:' "$TEST_ENV_DIR/unmatched_invalid.log" \
       || ! grep -qx preserve "$MOCK_HOME/config-sentinel"; then
      echo -e "${RED}FAIL: $validation_mode hid a malformed unmatched wildcard record.${NC}"
      cat "$TEST_ENV_DIR/unmatched_invalid.log"
      exit 1
    fi
  done
done
echo -e "${GREEN}PASS: all config consumers reject malformed unmatched wildcard records before mutation.${NC}"

# Brackets must not become character classes in wildcard target paths.
# shellcheck disable=SC2016  # literal $HOME is expanded by the cleaner
for bracket_path in '$HOME/src/*/file[1]' '$HOME/src/*/file1]' \
                    '$HOME/src/?/file[1' '$HOME/src/?/file1]'; do
  printf '# header\nsafe|Bracket|%s|d|0||\n' "$bracket_path" > "$TEST_ENV_DIR/bracket_wildcard.conf"
  for bracket_mode in --check-config --dry-run; do
    if ! run_test_case "Bracket Wildcard Validation ($bracket_mode $bracket_path)" 1 "bracket_wildcard.log" \
         --config "$TEST_ENV_DIR/bracket_wildcard.conf" "$bracket_mode" \
       || ! grep -qF "bracket_wildcard.conf:2: PATH cannot contain '[' or ']' in a wildcard path" \
         "$TEST_ENV_DIR/bracket_wildcard.log"; then
      echo -e "${RED}FAIL: $bracket_mode accepted a bracketed wildcard or omitted its line-numbered error.${NC}"
      cat "$TEST_ENV_DIR/bracket_wildcard.log"
      exit 1
    fi
  done
done
mkdir -p "$MOCK_HOME/src/app/file[1]" "$MOCK_HOME/src/app/file1"
# shellcheck disable=SC2016  # literal $HOME is expanded by the cleaner
printf 'safe|Bracket|$HOME/src/app/file[1]|d|0||\n' > "$TEST_ENV_DIR/bracket_literal.conf"
for bracket_mode in --check-config --dry-run; do
  if ! run_test_case "Literal Bracket Path ($bracket_mode)" 0 "bracket_literal.log" \
       --config "$TEST_ENV_DIR/bracket_literal.conf" "$bracket_mode"; then
    echo -e "${RED}FAIL: $bracket_mode rejected a literal bracketed path.${NC}"
    cat "$TEST_ENV_DIR/bracket_literal.log"
    exit 1
  fi
done
for bracket_mode in --list-targets --dry-run; do
  if ! run_test_case "Literal Bracket Path ($bracket_mode --json)" 0 "bracket_literal.log" \
       --config "$TEST_ENV_DIR/bracket_literal.conf" "$bracket_mode" --json \
     || ! python3 - "$TEST_ENV_DIR/bracket_literal.log" "$MOCK_HOME" <<'BRACKET_PATH_PY'
import json, sys
targets = json.load(open(sys.argv[1]))["targets"]
paths = [target["path"].replace("$HOME", sys.argv[2]) for target in targets]
assert paths == [sys.argv[2] + "/src/app/file[1]"], paths
BRACKET_PATH_PY
  then
    echo -e "${RED}FAIL: $bracket_mode selected a character-class sibling instead of the literal bracketed path.${NC}"
    cat "$TEST_ENV_DIR/bracket_literal.log"
    exit 1
  fi
done

mkdir -p "$MOCK_HOME/expanded/app[1]/cache" "$MOCK_HOME/expanded/app1/secrets"
printf 'preserve\n' > "$MOCK_HOME/expanded/app[1]/cache/sentinel"
printf 'preserve\n' > "$MOCK_HOME/expanded/app1/secrets/sentinel"
# shellcheck disable=SC2016  # literal $XDG_CACHE_HOME is expanded by the cleaner
printf '# header\nsafe|Bracket Expansion|$XDG_CACHE_HOME/*|d|0||\n' > "$TEST_ENV_DIR/bracket_expanded.conf"
for bracket_mode in --list-targets --dry-run --force; do
  if ! XDG_CACHE_HOME="$MOCK_HOME/expanded/app[1]" \
       run_test_case "Bracket Wildcard Validation (expanded $bracket_mode)" 0 "bracket_expanded.log" \
       --config "$TEST_ENV_DIR/bracket_expanded.conf" "$bracket_mode" \
     || ! grep -qF 'bracket_expanded.conf:2: skipping wildcard with bracket characters in expanded path' \
       "$TEST_ENV_DIR/bracket_expanded.log" \
     || grep -qF "$MOCK_HOME/expanded/app1/secrets" "$TEST_ENV_DIR/bracket_expanded.log" \
     || ! grep -qx preserve "$MOCK_HOME/expanded/app[1]/cache/sentinel" \
     || ! grep -qx preserve "$MOCK_HOME/expanded/app1/secrets/sentinel"; then
    echo -e "${RED}FAIL: $bracket_mode accepted an expanded bracketed wildcard or touched its sibling.${NC}"
    cat "$TEST_ENV_DIR/bracket_expanded.log"
    exit 1
  fi
done
echo -e "${GREEN}PASS: wildcard brackets are refused and literal bracketed paths remain valid.${NC}"

# --check-config validates definitions, never their current expansion or contents.
mkdir -p "$MOCK_HOME/count/a" "$MOCK_HOME/count/b"
printf '%s\n' \
  "safe|Existing Pattern|\$HOME/count/*|Two matches but one definition|0||" \
  "safe|Absent Pattern|\$HOME/absent/*|No matches but one definition|0||filter:cxx_build" \
  > "$TEST_ENV_DIR/raw_count.conf"
cat > "$TEST_ENV_DIR/bin/find" <<'NOFIND'
#!/usr/bin/env bash
printf 'called\n' >> "$TEST_ENV_DIR/check_config_find_called"
exit 99
NOFIND
chmod +x "$TEST_ENV_DIR/bin/find"
if run_test_case "Check Config Counts Definitions Without Traversal" 0 "raw_count.log" \
     --config "$TEST_ENV_DIR/raw_count.conf" --check-config \
   && grep -q '^OK: 2 targets in ' "$TEST_ENV_DIR/raw_count.log" \
   && [[ ! -e "$TEST_ENV_DIR/check_config_find_called" ]]; then
  echo -e "${GREEN}PASS: --check-config counts raw definitions and never invokes find.${NC}"
else
  echo -e "${RED}FAIL: --check-config traversed target paths or counted filesystem matches.${NC}"
  cat "$TEST_ENV_DIR/raw_count.log"
  exit 1
fi

# A discovered filename must not turn into a different config target. In
# particular, build?* must never emit the unmatched sibling named just build.
for transport_mode in delete trash; do
  setup_mock_env
  transport_names=($'build\nunrelated' 'build|field' 'build ' "build\$USER" $'build-escape\e[2J' 'build-back\slash')
  mkdir -p "$MOCK_HOME/transport/build" "$MOCK_HOME/transport/build-normal output"
  printf 'preserve\n' > "$MOCK_HOME/transport/build/keep"
  printf 'generated\n' > "$MOCK_HOME/transport/build-normal output/discard"
  for transport_name in "${transport_names[@]}"; do
    mkdir -p "$MOCK_HOME/transport/$transport_name"
    printf 'preserve\n' > "$MOCK_HOME/transport/$transport_name/keep"
  done
  cat > "$TEST_ENV_DIR/transport.conf" <<'TRANSPORT'
safe|Transport Target|$HOME/transport/build?*|Preserve directory identity|0||
safe|Escape Only|$HOME/transport/build-escape*|Unsafe match only|0||
safe|Backslash Only|$HOME/transport/build-back*|Unsafe match only|0||
TRANSPORT
  if ! run_test_case "Wildcard Path Identity Inventory ($transport_mode)" 0 "transport_list.log" \
       --config "$TEST_ENV_DIR/transport.conf" --list-targets \
     || [[ "$(grep -c '^Transport Target[[:space:]]' "$TEST_ENV_DIR/transport_list.log")" -ne 1 ]] \
     || grep -qE '^(Escape Only|Backslash Only)[[:space:]]' "$TEST_ENV_DIR/transport_list.log" \
     || grep -q $'\e' "$TEST_ENV_DIR/transport_list.log" \
     || ! grep -q 'build-normal output' "$TEST_ENV_DIR/transport_list.log" \
     || [[ "$(grep -cE 'transport.conf:[23]: skipping wildcard match that cannot be represented safely' "$TEST_ENV_DIR/transport_list.log")" -ne 2 ]]; then
    echo -e "${RED}FAIL: wildcard inventory changed a discovered directory name.${NC}"
    cat "$TEST_ENV_DIR/transport_list.log"
    exit 1
  fi
  if ! run_test_case "Wildcard Path Identity JSON ($transport_mode)" 0 "transport_json.log" \
       --config "$TEST_ENV_DIR/transport.conf" --dry-run --json \
     || grep -q $'\e' "$TEST_ENV_DIR/transport_json.log" \
     || [[ "$(grep -cE 'transport.conf:[23]: skipping wildcard match that cannot be represented safely' "$TEST_ENV_DIR/transport_json.log")" -ne 2 ]] \
     || ! python3 - "$TEST_ENV_DIR/transport_json.log" "$MOCK_HOME" <<'TRANSPORT_JSON'
import json, sys
with open(sys.argv[1]) as log:
    data = json.loads("".join(line for line in log if not line.startswith("Warning: ")))
assert [target["path"] for target in data["targets"]] == [
    sys.argv[2] + "/transport/build-normal output"
], data["targets"]
TRANSPORT_JSON
  then
    echo -e "${RED}FAIL: wildcard JSON included an unrepresentable path or emitted a control character.${NC}"
    cat "$TEST_ENV_DIR/transport_json.log"
    exit 1
  fi
  transport_args=()
  [[ "$transport_mode" == trash ]] && transport_args+=(--trash)
  if ! run_test_case "Wildcard Path Identity Cleanup ($transport_mode)" 0 "transport_clean.log" \
       --config "$TEST_ENV_DIR/transport.conf" --force "${transport_args[@]}" \
     || ! grep -qx preserve "$MOCK_HOME/transport/build/keep" \
     || [[ -e "$MOCK_HOME/transport/build-normal output" ]]; then
    echo -e "${RED}FAIL: wildcard cleanup acted on the wrong directory.${NC}"
    cat "$TEST_ENV_DIR/transport_clean.log"
    exit 1
  fi
  for transport_name in "${transport_names[@]}"; do
    if ! grep -qx preserve "$MOCK_HOME/transport/$transport_name/keep"; then
      echo -e "${RED}FAIL: an unrepresentable wildcard match was cleaned.${NC}"
      exit 1
    fi
  done
  echo -e "${GREEN}PASS: wildcard $transport_mode preserves unmatched and unrepresentable paths; ordinary spaces still work.${NC}"
done

# An absent package manager must not ask for sudo or block an ordinary sibling.
# A restricted PATH makes absence deterministic even when the host has dnf.
setup_mock_env
missing_action_bin="$TEST_ENV_DIR/missing_action_bin"
mkdir -p "$missing_action_bin"
for tool in bash basename cat dirname realpath sed du awk tr id sort find stat date rm mv mktemp; do
  ln -s "$(command -v "$tool")" "$missing_action_bin/$tool"
done
rm "$TEST_ENV_DIR/bin/dnf"
cat > "$TEST_ENV_DIR/bin/sudo" <<'NOAUTH'
#!/usr/bin/env bash
printf 'called\n' >> "$TEST_ENV_DIR/unexpected_sudo"
exit 1
NOAUTH
chmod +x "$TEST_ENV_DIR/bin/sudo"
cat > "$TEST_ENV_DIR/missing_action.conf" <<'MISSING_ACTION'
safe|Absent Manager|$HOME/.cache/aurman|Unavailable manager|0||action:dnf_clean
safe|Ordinary Cache|$HOME/.npm/_cacache|No privileges needed|0||
MISSING_ACTION
if ! PATH="$missing_action_bin" run_test_case "Absent Action JSON Without Sudo" 0 "missing_action_json.log" \
     --config "$TEST_ENV_DIR/missing_action.conf" --dry-run --json \
   || ! grep -q '"bytes":0,"size_human":"0 B","status":"skipped"' "$TEST_ENV_DIR/missing_action_json.log" \
   || ! PATH="$missing_action_bin" run_test_case "Absent Action Cleanup Without Sudo" 0 "missing_action.log" \
     --config "$TEST_ENV_DIR/missing_action.conf" --force \
   || [[ -e "$TEST_ENV_DIR/unexpected_sudo" || -e "$MOCK_HOME/.npm/_cacache" ]] \
   || [[ ! -f "$MOCK_HOME/.cache/aurman/pkg1.tar.zst" ]] \
   || ! grep -q "'dnf' not available" "$TEST_ENV_DIR/missing_action.log"; then
  echo -e "${RED}FAIL: an absent action requested sudo, broke preview, or blocked ordinary cleanup.${NC}"
  cat "$TEST_ENV_DIR"/missing_action*.log
  exit 1
fi
echo -e "${GREEN}PASS: absent actions skip before sudo and ordinary sibling cleanup succeeds.${NC}"

setup_mock_env
mkdir -p "$MOCK_HOME/.cache/reason_found" "$MOCK_HOME/.cache/reason_blocked"
printf 'found\n' > "$MOCK_HOME/.cache/reason_found/item.txt"
printf 'blocked\n' > "$MOCK_HOME/.cache/reason_blocked/item.txt"
missing_action_bin="$TEST_ENV_DIR/missing_action_bin"
mkdir -p "$missing_action_bin"
for tool in bash basename cat dirname realpath sed du awk tr id sort find stat date rm mv mktemp; do
  ln -s "$(command -v "$tool")" "$missing_action_bin/$tool"
done
ln -s "$TEST_ENV_DIR/bin/pgrep" "$missing_action_bin/pgrep"
rm -f "$TEST_ENV_DIR/bin/dnf"
cat > "$TEST_ENV_DIR/skip_reasons_json.conf" <<'SKIP_REASONS_JSON'
safe|Reason Found|$HOME/.cache/reason_found|Ordinary found target|0||
safe|Reason Blocked|$HOME/.cache/reason_blocked|Blocked by active process|0|mock_running_proc|
safe|Reason Missing Bin|$HOME/.cache/aurman|Missing binary action|0||action:dnf_clean
SKIP_REASONS_JSON
if ! PATH="$missing_action_bin" run_test_case "Dry Run JSON Reports Skip Reasons" 0 "skip_reasons_json.log" \
     --config "$TEST_ENV_DIR/skip_reasons_json.conf" --dry-run --json \
   || ! python3 - "$TEST_ENV_DIR/skip_reasons_json.log" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
by_name = {t["name"]: t for t in data["targets"]}
assert by_name["Reason Found"]["status"] == "found", by_name["Reason Found"]
assert by_name["Reason Found"]["reason"] == "", by_name["Reason Found"]
assert by_name["Reason Blocked"]["status"] == "blocked", by_name["Reason Blocked"]
assert by_name["Reason Blocked"]["reason"] == "process 'mock_running_proc' is active", by_name["Reason Blocked"]
assert by_name["Reason Missing Bin"]["status"] == "skipped", by_name["Reason Missing Bin"]
assert by_name["Reason Missing Bin"]["reason"].endswith("not available"), by_name["Reason Missing Bin"]
PY
then
  echo -e "${RED}FAIL: --dry-run --json did not report expected skip and block reasons.${NC}"
  cat "$TEST_ENV_DIR/skip_reasons_json.log"
  exit 1
fi
echo -e "${GREEN}PASS: --dry-run --json reports empty reason for found and exact reasons for blocked and skipped targets.${NC}"

# Process-substitution discovery must propagate a partial find failure. Exercise
# both ownership branches without using real sudo or host permission assumptions.
for traversal_sudo in false true; do
  setup_mock_env
  cat > "$TEST_ENV_DIR/bin/find" <<'PARTIAL_FIND'
#!/usr/bin/env bash
if [[ "$1" == "${MOCK_FIND_FAIL_ROOT:-}" && " $* " == *' -print0 '* ]]; then
  printf '%s\0' "$1/first"
  exit 1
fi
real_find=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v find)
exec "$real_find" "$@"
PARTIAL_FIND
  chmod +x "$TEST_ENV_DIR/bin/find"
  traversal_target="$MOCK_HOME/.cache/traversal"
  mkdir -p "$traversal_target"
  printf 'first\n' > "$traversal_target/first"
  printf 'second\n' > "$traversal_target/second"
  touch -d '10 days ago' "$traversal_target/first" "$traversal_target/second"
  printf 'safe|Traversal|%s|Partial traversal|7||\n' "$traversal_target" > "$TEST_ENV_DIR/traversal.conf"
  [[ "$traversal_sudo" == true ]] && chmod u-r "$traversal_target"
  if ! MOCK_SUDO_UNLOCK_PATH="$traversal_target" MOCK_FIND_FAIL_ROOT="$traversal_target" \
       run_test_case "Trash Traversal Failure ($traversal_sudo)" 1 "traversal_trash.log" \
       --config "$TEST_ENV_DIR/traversal.conf" --trash --force; then
    chmod u+r "$traversal_target"
    exit 1
  fi
  chmod u+r "$traversal_target"
  traversal_meta=$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -name quarantine.meta -print -quit)
  traversal_session=$(dirname "$traversal_meta")
  [[ -f "$traversal_session/0_Traversal/first" && -f "$traversal_target/second" ]] \
    && grep -q "Failed to move some files" "$TEST_ENV_DIR/traversal_trash.log" || exit 1

  # An incomplete scan left this target pending. Simulate a completed aged
  # record for the independent selective restore traversal failure below.
  grep -q '^pending-aged|' "$traversal_meta" || exit 1
  sed -i -E 's/^pending-aged\|(([^|]*\|){4}[^|]*)\|.*$/aged|\1/' "$traversal_meta"
  grep -q '^aged|' "$traversal_meta" || exit 1
  mv "$traversal_target/second" "$traversal_session/0_Traversal/second"
  printf 'sibling\n' > "$traversal_session/1_Sibling"
  printf 'full|1_Sibling|%s|false|%s|%s\n' \
    "$MOCK_HOME/.cache/unmatched_sibling" "$(id -u)" "$(id -g)" >> "$traversal_meta"
  cp "$traversal_meta" "$TEST_ENV_DIR/traversal.meta.before"
  if ! MOCK_FIND_FAIL_ROOT="$traversal_session/0_Traversal" run_test_case "Selective Restore Traversal Failure ($traversal_sudo)" 1 "traversal_restore.log" \
       --restore latest --only /.cache/traversal \
     || ! cmp -s "$traversal_meta" "$TEST_ENV_DIR/traversal.meta.before" \
     || [[ ! -f "$traversal_session/0_Traversal/second" || ! -f "$traversal_target/first" ]]; then
    echo -e "${RED}FAIL: failed traversal discarded payload or recovery metadata.${NC}"
    exit 1
  fi
  if ! run_test_case "Restore Traversal Failure Retry ($traversal_sudo)" 0 "traversal_retry.log" --restore latest \
     || [[ ! -f "$traversal_target/second" || -d "$traversal_session" ]]; then
    echo -e "${RED}FAIL: retry after a traversal failure did not recover the session.${NC}"
    exit 1
  fi
  echo -e "${GREEN}PASS: partial trash/restore traversal fails and preserves retryable state ($traversal_sudo).${NC}"
done

setup_mock_env
purge_failure_base="$MOCK_HOME/.cache/linux-cleaner/quarantine"
mkdir -p "$purge_failure_base/2000-01-01_00-00-00"
printf 'preserve\n' > "$purge_failure_base/2000-01-01_00-00-00/payload"
cat > "$TEST_ENV_DIR/bin/find" <<'PURGE_FIND'
#!/usr/bin/env bash
printf '%s/2000-01-01_00-00-00\n' "$1"
exit 1
PURGE_FIND
chmod +x "$TEST_ENV_DIR/bin/find"
for purge_selector in all latest older-than:30 max-size:1G; do
  if ! run_test_case "Purge Enumeration Failure ($purge_selector)" 1 "purge_find_failure.log" \
       --purge-sessions "$purge_selector" --force \
     || ! grep -q 'Failed to enumerate' "$TEST_ENV_DIR/purge_find_failure.log" \
     || ! grep -qx preserve "$purge_failure_base/2000-01-01_00-00-00/payload"; then
    echo -e "${RED}FAIL: purge deleted a partial enumeration or reported success.${NC}"
    exit 1
  fi
done
echo -e "${GREEN}PASS: all purge selectors refuse failed session enumeration without deletion.${NC}"

# A rejected build* source parent must not hide a valid nested build directory;
# accepted parents must still suppress descendant targets, even across siblings.
for filtered_mode in delete trash; do
  setup_mock_env
  filtered_root="$MOCK_HOME/filtered-projects"
  mkdir -p "$filtered_root/app/builder/source/build" \
    "$filtered_root/lib/build/build-inner" "$filtered_root/lib/build-other"
  printf 'source\n' > "$filtered_root/app/builder/source/keep.cpp"
  for build_dir in app/builder/source/build lib/build lib/build/build-inner lib/build-other; do
    printf 'generated\n' > "$filtered_root/$build_dir/CMakeCache.txt"
  done
  cat > "$TEST_ENV_DIR/filtered_nested.conf" <<'FILTERED_NESTED'
safe|Filtered Nested Build|$HOME/filtered-projects/**/build*|Generated build trees only|0||filter:cxx_build
FILTERED_NESTED
  if ! run_test_case "Filtered Nested Build Inventory ($filtered_mode)" 0 "filtered_nested_list.log" \
       --config "$TEST_ENV_DIR/filtered_nested.conf" --list-targets \
     || [[ "$(grep -c '^Filtered Nested Build[[:space:]]' "$TEST_ENV_DIR/filtered_nested_list.log")" -ne 3 ]] \
     || ! grep -qF "$filtered_root/app/builder/source/build" "$TEST_ENV_DIR/filtered_nested_list.log" \
     || grep -qF 'build-inner' "$TEST_ENV_DIR/filtered_nested_list.log"; then
    echo -e "${RED}FAIL: filtered discovery hid a nested build or emitted overlapping targets.${NC}"
    cat "$TEST_ENV_DIR/filtered_nested_list.log"
    exit 1
  fi
  filtered_args=()
  [[ "$filtered_mode" == trash ]] && filtered_args+=(--trash)
  if ! run_test_case "Filtered Nested Build Cleanup ($filtered_mode)" 0 "filtered_nested_clean.log" \
       --config "$TEST_ENV_DIR/filtered_nested.conf" --force "${filtered_args[@]}" \
     || ! grep -qx source "$filtered_root/app/builder/source/keep.cpp" \
     || [[ -e "$filtered_root/app/builder/source/build" || -e "$filtered_root/lib/build" \
           || -e "$filtered_root/lib/build-other" ]]; then
    echo -e "${RED}FAIL: filtered cleanup missed generated output or removed source files.${NC}"
    cat "$TEST_ENV_DIR/filtered_nested_clean.log"
    exit 1
  fi
  echo -e "${GREEN}PASS: filtered recursive $filtered_mode discovers nested builds without overlap or source loss.${NC}"
done

# An incomplete target size skips the target. Human session listing remains
# best-effort; JSON must reject a session that du cannot fully measure.
setup_mock_env
unreadable_root="$MOCK_HOME/.cache/partly-unreadable"
unreadable_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-01-01_00-00-00"
mkdir -p "$unreadable_root/locked" "$unreadable_session/0_x/locked"
printf 'readable\n' > "$unreadable_root/readable.txt"
printf 'hidden\n' > "$unreadable_root/locked/hidden.txt"
touch -d '10 days ago' "$unreadable_root/readable.txt"
printf 'full|0_x|%s/gone|false|%s|%s\n' "$MOCK_HOME" "$(id -u)" "$(id -g)" > "$unreadable_session/quarantine.meta"
chmod 000 "$unreadable_root/locked" "$unreadable_session/0_x/locked"
cat > "$TEST_ENV_DIR/unreadable.conf" <<'UNREADABLE'
safe|Partly Unreadable|$HOME/.cache/partly-unreadable|partly unreadable cache|0||
UNREADABLE
cat > "$TEST_ENV_DIR/unreadable_aged.conf" <<'UNREADABLE'
safe|Partly Unreadable Aged|$HOME/.cache/partly-unreadable|partly unreadable cache|5||
UNREADABLE
unreadable_ok=true
if du -sb -- "$unreadable_root" > /dev/null 2>&1; then
  unreadable_whole_pattern='FOUND.*Partly Unreadable ([1-9]'
  unreadable_aged_pattern='FOUND.*Partly Unreadable Aged'
else
  unreadable_whole_pattern='SKIP.*Partly Unreadable: skipped: incomplete size scan'
  unreadable_aged_pattern='SKIP.*Partly Unreadable Aged: skipped: incomplete size scan'
fi
if ! run_test_case "Partly Unreadable Dry Run" 0 "unreadable_dry.log" --debug --config "$TEST_ENV_DIR/unreadable.conf" \
   || grep -q 'syntax error' "$TEST_ENV_DIR/unreadable_dry.log" \
   || ! grep -q "$unreadable_whole_pattern" "$TEST_ENV_DIR/unreadable_dry.log"; then
  unreadable_ok=false
fi
if ! run_test_case "Partly Unreadable JSON" 0 "unreadable_json.log" --config "$TEST_ENV_DIR/unreadable.conf" --dry-run --json \
   || ! python3 -m json.tool "$TEST_ENV_DIR/unreadable_json.log" > /dev/null 2>&1; then
  unreadable_ok=false
fi
if ! run_test_case "Partly Unreadable Aged Dry Run" 0 "unreadable_aged.log" --debug --config "$TEST_ENV_DIR/unreadable_aged.conf" \
   || ! grep -q "$unreadable_aged_pattern" "$TEST_ENV_DIR/unreadable_aged.log"; then
  unreadable_ok=false
fi
if ! run_test_case "Partly Unreadable Session List" 0 "unreadable_sessions.log" --list-sessions \
   || ! grep -q '2026-01-01_00-00-00' "$TEST_ENV_DIR/unreadable_sessions.log"; then
  unreadable_ok=false
fi
unreadable_json_exit=0
if ! du -sb -- "$unreadable_session" > /dev/null 2>&1; then
  unreadable_json_exit=1
fi
if ! run_test_case "Partly Unreadable Session JSON" "$unreadable_json_exit" "unreadable_sessions_json.log" --list-sessions --json; then
  unreadable_ok=false
elif [[ "$unreadable_json_exit" -eq 0 ]]; then
  python3 -m json.tool "$TEST_ENV_DIR/unreadable_sessions_json.log" > /dev/null 2>&1 || unreadable_ok=false
elif ! grep -q 'Failed to measure quarantine session' "$TEST_ENV_DIR/unreadable_sessions_json.log"; then
  unreadable_ok=false
fi
chmod u+rwx "$unreadable_root/locked" "$unreadable_session/0_x/locked"
if [[ "$unreadable_ok" != true ]]; then
  echo -e "${RED}FAIL: partly unreadable target estimates or strict session sizes behaved incorrectly.${NC}"
  cat "$TEST_ENV_DIR"/unreadable_*.log
  exit 1
fi
echo -e "${GREEN}PASS: target estimates and JSON session listing require a complete size; human session listing tolerates unreadable paths.${NC}"

# A sudo-required action stays in the preview when du reports a partial count.
setup_mock_env
cat > "$TEST_ENV_DIR/root_preview.conf" <<'ROOT_PREVIEW'
safe|Pacman Cache (Keep 1)|$HOME/.cache/aurman|Package cache|0||action:paccache_keep1
ROOT_PREVIEW
printf '#!/bin/sh\nexit 1\n' > "$TEST_ENV_DIR/bin/sudo"
cat > "$TEST_ENV_DIR/bin/du" <<'PARTIAL_DU'
#!/bin/sh
printf '17\t%s\n' "$3"
exit 1
PARTIAL_DU
chmod +x "$TEST_ENV_DIR/bin/du"
if ! run_test_case "Sudo-Required Preview With Incomplete Size" 0 "root_preview.log" \
     --config "$TEST_ENV_DIR/root_preview.conf" --dry-run \
   || ! grep -qF '[ROOT] Pacman Cache (Keep 1): Requires sudo; size is unavailable in dry-run.' "$TEST_ENV_DIR/root_preview.log" \
   || ! run_test_case "Sudo-Required Preview With Incomplete Size (JSON)" 0 "root_preview_json.log" \
     --config "$TEST_ENV_DIR/root_preview.conf" --dry-run --json \
   || ! python3 - "$TEST_ENV_DIR/root_preview_json.log" <<'PY'
import json, sys
plan = json.load(open(sys.argv[1]))
target, = plan["targets"]
assert (target["status"], target["bytes"]) == ("root", 0), target
assert plan["total_reclaimable_bytes"] == 0 and plan["would_skip"] is None, plan
PY
then
  echo -e "${RED}FAIL: sudo-required preview lost the target or counted a partial size.${NC}"
  cat "$TEST_ENV_DIR"/root_preview*.log
  exit 1
fi
echo -e "${GREEN}PASS: sudo-required preview reports ROOT and counts zero bytes after an incomplete scan.${NC}"

# A CHECK_PROCESSES token carrying glob characters must reach pgrep verbatim,
# whatever files exist in the directory the cleaner is started from.
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/glob-guarded" "$TEST_ENV_DIR/glob-cwd"
printf 'data\n' > "$MOCK_HOME/.cache/glob-guarded/cache.bin"
: > "$TEST_ENV_DIR/glob-cwd/mock_running_p.decoy"
cat > "$TEST_ENV_DIR/glob_guard.conf" <<'GLOB_GUARD'
safe|Glob Guarded|$HOME/.cache/glob-guarded|glob-bearing process token|0|mock_running_p.*|
GLOB_GUARD
if ! (cd "$TEST_ENV_DIR/glob-cwd" && run_test_case "Glob Process Token" 0 "glob_guard.log" \
        --config "$TEST_ENV_DIR/glob_guard.conf") \
   || ! grep -qF "BLOCKED" "$TEST_ENV_DIR/glob_guard.log" \
   || ! grep -qF "'mock_running_p.*'" "$TEST_ENV_DIR/glob_guard.log"; then
  echo -e "${RED}FAIL: a glob-bearing CHECK_PROCESSES token was expanded against the working directory.${NC}"
  cat "$TEST_ENV_DIR/glob_guard.log"
  exit 1
fi
echo -e "${GREEN}PASS: process guard token is not glob-expanded against the working directory.${NC}"

# The runbook validator must not depend on ripgrep, and must fail (not pass
# vacuously) when an example names a flag that --help does not document.
setup_mock_env
validator_bin="$TEST_ENV_DIR/validator-bin"
validator_copy="$TEST_ENV_DIR/validator-copy"
mkdir -p "$validator_bin" "$validator_copy/scripts" "$validator_copy/aur"
for tool in bash dirname basename cat grep sort; do
  ln -s "$(type -P "$tool")" "$validator_bin/$tool"
done
cp -R "$SCRIPT_DIR/cleaner.sh" "$SCRIPT_DIR/cleaner.1" "$SCRIPT_DIR/RUNBOOK.md" "$SCRIPT_DIR/examples" "$validator_copy/"
cp "$SCRIPT_DIR/aur/aurgen.install.yaml" "$validator_copy/aur/"
cp "$SCRIPT_DIR/scripts/validate-runbook-examples.sh" "$validator_copy/scripts/"
validator_rc=0
env -i HOME="$MOCK_HOME" PATH="$validator_bin" bash "$SCRIPT_DIR/scripts/validate-runbook-examples.sh" \
  > "$TEST_ENV_DIR/validator_ok.log" 2>&1 || validator_rc=$?
printf '\n    cleaner --no-such-flag\n' >> "$validator_copy/RUNBOOK.md"
validator_bad_rc=0
env -i HOME="$MOCK_HOME" PATH="$validator_bin" bash "$validator_copy/scripts/validate-runbook-examples.sh" \
  > "$TEST_ENV_DIR/validator_bad.log" 2>&1 || validator_bad_rc=$?
# A truncated flag or env name must fail too, even though a longer real name contains it.
cp "$SCRIPT_DIR/RUNBOOK.md" "$validator_copy/RUNBOOK.md"
printf '\n    cleaner --action\n' >> "$validator_copy/RUNBOOK.md"
validator_trunc_rc=0
env -i HOME="$MOCK_HOME" PATH="$validator_bin" bash "$validator_copy/scripts/validate-runbook-examples.sh" \
  > "$TEST_ENV_DIR/validator_trunc.log" 2>&1 || validator_trunc_rc=$?
cp "$SCRIPT_DIR/RUNBOOK.md" "$validator_copy/RUNBOOK.md"
printf '\n    cleaner --dry-run2\n' >> "$validator_copy/RUNBOOK.md"
validator_suffix_rc=0
env -i HOME="$MOCK_HOME" PATH="$validator_bin" bash "$validator_copy/scripts/validate-runbook-examples.sh" \
  > "$TEST_ENV_DIR/validator_suffix.log" 2>&1 || validator_suffix_rc=$?
cp "$SCRIPT_DIR/RUNBOOK.md" "$validator_copy/RUNBOOK.md"
printf '\n    LINUX_CLEANER_ACTION_TIME=5 cleaner --dry-run\n' >> "$validator_copy/RUNBOOK.md"
validator_env_rc=0
env -i HOME="$MOCK_HOME" PATH="$validator_bin" bash "$validator_copy/scripts/validate-runbook-examples.sh" \
  > "$TEST_ENV_DIR/validator_env.log" 2>&1 || validator_env_rc=$?
if [[ "$validator_rc" -ne 0 || "$validator_bad_rc" -eq 0 || "$validator_trunc_rc" -eq 0 || "$validator_env_rc" -eq 0 || "$validator_suffix_rc" -eq 0 ]] \
   || ! grep -qF 'missing in help: --dry-run2' "$TEST_ENV_DIR/validator_suffix.log" \
   || ! grep -qF 'missing in help: --no-such-flag' "$TEST_ENV_DIR/validator_bad.log" \
   || ! grep -qF 'missing in help: --action' "$TEST_ENV_DIR/validator_trunc.log" \
   || ! grep -qF 'missing in cleaner.1: LINUX_CLEANER_ACTION_TIME' "$TEST_ENV_DIR/validator_env.log"; then
  echo -e "${RED}FAIL: runbook validator needs ripgrep or passed an undocumented flag.${NC}"
  cat "$TEST_ENV_DIR/validator_ok.log" "$TEST_ENV_DIR/validator_bad.log" "$TEST_ENV_DIR/validator_trunc.log" "$TEST_ENV_DIR/validator_env.log" 2>/dev/null
  exit 1
fi
echo -e "${GREEN}PASS: runbook validator runs without ripgrep and rejects an undocumented flag.${NC}"
if grep -qiE '^tr_TR\.utf-?8$' < <(locale -a 2>/dev/null); then
  validator_tr_ok_rc=0
  env -i HOME="$MOCK_HOME" PATH="$validator_bin" LC_ALL=tr_TR.UTF-8 \
    bash "$SCRIPT_DIR/scripts/validate-runbook-examples.sh" \
    > "$TEST_ENV_DIR/validator_tr_ok.log" 2>&1 || validator_tr_ok_rc=$?
  validator_tr_env_rc=0
  env -i HOME="$MOCK_HOME" PATH="$validator_bin" LC_ALL=tr_TR.UTF-8 \
    bash "$validator_copy/scripts/validate-runbook-examples.sh" \
    > "$TEST_ENV_DIR/validator_tr_env.log" 2>&1 || validator_tr_env_rc=$?
  if [[ "$validator_tr_ok_rc" -ne 0 || "$validator_tr_env_rc" -eq 0 ]] \
     || ! grep -qxF 'missing in cleaner.1: LINUX_CLEANER_ACTION_TIME' "$TEST_ENV_DIR/validator_tr_env.log"; then
    echo -e "${RED}FAIL: runbook validator truncated env var name under LC_ALL=tr_TR.UTF-8.${NC}"
    cat "$TEST_ENV_DIR/validator_tr_ok.log" "$TEST_ENV_DIR/validator_tr_env.log" 2>/dev/null
    exit 1
  fi
  echo -e "${GREEN}PASS: runbook validator preserves LINUX_CLEANER_ACTION_TIME under LC_ALL=tr_TR.UTF-8.${NC}"
fi

# Top-level system directories outside the original list stay UNSAFE even with
# --allow-outside-home. Dry-run only: a regression here must never delete a real
# system directory.
setup_mock_env
root_from_home=$(realpath --relative-to="$MOCK_HOME" /)
cat > "$TEST_ENV_DIR/system_dirs.conf" <<SYSTEM_DIRS
safe|Top Opt|/opt|top-level system directory|0||
safe|Top Tmp|/tmp/|top-level system directory|0||
safe|Top Mnt|\$HOME/$root_from_home/mnt|dot-dot alias of a system directory|0||
SYSTEM_DIRS
if ! run_test_case "Top-Level System Directories" 0 "system_dirs.log" \
       --config "$TEST_ENV_DIR/system_dirs.conf" --dry-run --allow-outside-home \
   || [[ "$(grep -c 'UNSAFE' "$TEST_ENV_DIR/system_dirs.log")" -ne 3 ]]; then
  echo -e "${RED}FAIL: a top-level system directory was not blocked.${NC}"
  cat "$TEST_ENV_DIR/system_dirs.log"
  exit 1
fi
echo -e "${GREEN}PASS: top-level system directories are UNSAFE even with --allow-outside-home.${NC}"

# Restore and purge outcomes reach the opt-in operation log; without --log no
# log file is created.
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/logged-target"
printf 'cached\n' > "$MOCK_HOME/.cache/logged-target/item.bin"
cat > "$TEST_ENV_DIR/logged.conf" <<'LOGGED'
safe|Logged Target|$HOME/.cache/logged-target|log coverage target|0||
LOGGED
ops_log="$MOCK_HOME/.cache/linux-cleaner/operations.log"
rm -f "$ops_log"
log_ok=true
if ! run_test_case "Log Trash For Restore" 0 "log_trash1.log" --config "$TEST_ENV_DIR/logged.conf" --clean --trash --force \
   || ! run_test_case "Log Restore" 0 "log_restore.log" --restore latest --log \
   || [[ ! -f "$MOCK_HOME/.cache/logged-target/item.bin" ]] \
   || ! run_test_case "Log Trash For Purge" 0 "log_trash2.log" --config "$TEST_ENV_DIR/logged.conf" --clean --trash --force \
   || ! run_test_case "Log Purge" 0 "log_purge.log" --purge-sessions latest --force --log; then
  log_ok=false
fi
if [[ "$log_ok" != true ]] \
   || [[ "$(grep -c "mode=restore .*path='$MOCK_HOME/.cache/logged-target' outcome=success" "$ops_log" 2>/dev/null)" -ne 1 ]] \
   || [[ "$(grep -c "mode=purge session='.*' outcome=success" "$ops_log" 2>/dev/null)" -ne 1 ]] \
   || [[ "$(wc -l < "$ops_log")" -ne 2 ]]; then
  echo -e "${RED}FAIL: purge/restore outcomes were not logged exactly once each.${NC}"
  cat "$ops_log" "$TEST_ENV_DIR"/log_*.log 2>/dev/null
  exit 1
fi
rm -f "$ops_log"
mkdir -p "$MOCK_HOME/.cache/logged-target"
printf 'cached\n' > "$MOCK_HOME/.cache/logged-target/item.bin"
if ! run_test_case "Unlogged Trash" 0 "log_trash3.log" --config "$TEST_ENV_DIR/logged.conf" --clean --trash --force \
   || ! run_test_case "Unlogged Purge" 0 "log_purge2.log" --purge-sessions latest --force \
   || [[ -e "$ops_log" ]]; then
  echo -e "${RED}FAIL: a purge without --log wrote an operation log.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: purge and restore outcomes are logged only when logging is enabled.${NC}"

# A sudo-owned aged record restores file by file through sudo, restores what it
# can, and leaves a conflicting file (and its record) in quarantine.
setup_mock_env
aged_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-02-02_00-00-00"
aged_dest="$MOCK_HOME/.cache/aged-root-dest"
mkdir -p "$aged_session/0_Aged/sub" "$aged_dest"
printf 'new\n' > "$aged_session/0_Aged/sub/new.txt"
printf 'quarantined\n' > "$aged_session/0_Aged/clash.txt"
printf 'existing\n' > "$aged_dest/clash.txt"
printf 'aged|0_Aged|%s|true|%s|%s\n' "$aged_dest" "$(id -u)" "$(id -g)" > "$aged_session/quarantine.meta"
export MOCK_SUDO_LOG="$TEST_ENV_DIR/sudo_calls.log"
: > "$MOCK_SUDO_LOG"
aged_restore_ok=true
run_test_case "Sudo Aged Restore" 1 "sudo_aged_restore.log" --restore 2020-02-02_00-00-00 || aged_restore_ok=false
unset MOCK_SUDO_LOG
if [[ "$aged_restore_ok" != true ]] \
   || ! grep -qx 'new' "$aged_dest/sub/new.txt" \
   || ! grep -qx 'existing' "$aged_dest/clash.txt" \
   || ! grep -qx 'quarantined' "$aged_session/0_Aged/clash.txt" \
   || ! grep -q '^aged|0_Aged|' "$aged_session/quarantine.meta" \
   || ! grep -qE '^(mv |python3 -IBS -c exec\("# payload-move-noreplace).*new\.txt' "$TEST_ENV_DIR/sudo_calls.log" \
   || ! grep -q 'Conflict detected' "$TEST_ENV_DIR/sudo_aged_restore.log"; then
  echo -e "${RED}FAIL: sudo-owned aged restore did not route through sudo or mishandled a conflict.${NC}"
  cat "$TEST_ENV_DIR/sudo_aged_restore.log" "$TEST_ENV_DIR/sudo_calls.log"
  exit 1
fi
echo -e "${GREEN}PASS: sudo-owned aged restore moves files through sudo and keeps conflicts quarantined.${NC}"

# A privileged aged restore chowns every directory it creates (including
# missing ancestors above the target root) to the record's uid:gid, leaving
# pre-existing directories and ancestors untouched.
setup_mock_env
aged_own_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-02-03_00-00-00"
aged_own_existing="$OUTSIDE_DIR/aged_own_existing"
aged_own_missing_parent="$OUTSIDE_DIR/aged_own_missing_parent"
aged_own_missing="$aged_own_missing_parent/aged_root"
mkdir -p \
  "$aged_own_session/0_AgedExisting/kept/new_sub/deep" \
  "$aged_own_session/0_AgedExisting/blocked/nested" \
  "$aged_own_session/1_AgedMissing/sub" \
  "$aged_own_existing/kept"
printf 'leaf1\n' > "$aged_own_session/0_AgedExisting/kept/new_sub/deep/leaf1.txt"
printf 'leaf2\n' > "$aged_own_session/0_AgedExisting/blocked/nested/leaf2.txt"
printf 'blocker\n' > "$aged_own_existing/blocked"
printf 'leaf3\n' > "$aged_own_session/1_AgedMissing/sub/leaf3.txt"
printf 'aged|0_AgedExisting|%s|true|33|33\naged|1_AgedMissing|%s|true|33|33\n' \
  "$aged_own_existing" "$aged_own_missing" > "$aged_own_session/quarantine.meta"
aged_own_sudo_log="$TEST_ENV_DIR/aged_own_sudo.log"
: > "$aged_own_sudo_log"
cat > "$TEST_ENV_DIR/bin/chown" <<'AGED_OWN_CHOWN'
#!/usr/bin/env bash
if [[ -n "${MOCK_SUDO_LOG:-}" ]]; then
  printf 'chown %s\n' "$*" >> "$MOCK_SUDO_LOG"
fi
exec /usr/bin/chown "$@"
AGED_OWN_CHOWN
chmod +x "$TEST_ENV_DIR/bin/chown"
export MOCK_SUDO_LOG="$aged_own_sudo_log"
aged_own_ok=true
run_test_case "Privileged Aged Restore Owns Recreated Directories" 0 "aged_own_restore.log" \
  --restore 2020-02-03_00-00-00 --backup-conflicts || aged_own_ok=false
unset MOCK_SUDO_LOG
rm -f "$TEST_ENV_DIR/bin/chown"
if [[ "$aged_own_ok" != true ]] \
   || ! grep -qx 'leaf1' "$aged_own_existing/kept/new_sub/deep/leaf1.txt" \
   || ! grep -qx 'leaf2' "$aged_own_existing/blocked/nested/leaf2.txt" \
   || ! grep -qx 'blocker' "$aged_own_existing/blocked.pre-restore-2020-02-03_00-00-00" \
   || ! grep -qx 'leaf3' "$aged_own_missing/sub/leaf3.txt" \
   || [[ -e "$aged_own_session" ]] \
   || ! grep -qxF -- "chown -h 33:33 -- $aged_own_existing/kept/new_sub" "$aged_own_sudo_log" \
   || ! grep -qxF -- "chown -h 33:33 -- $aged_own_existing/kept/new_sub/deep" "$aged_own_sudo_log" \
   || ! grep -qxF -- "chown -h 33:33 -- $aged_own_existing/blocked" "$aged_own_sudo_log" \
   || ! grep -qxF -- "chown -h 33:33 -- $aged_own_existing/blocked/nested" "$aged_own_sudo_log" \
   || ! grep -qxF -- "chown -h 33:33 -- $aged_own_missing_parent" "$aged_own_sudo_log" \
   || ! grep -qxF -- "chown -h 33:33 -- $aged_own_missing" "$aged_own_sudo_log" \
   || ! grep -qxF -- "chown -h 33:33 -- $aged_own_missing/sub" "$aged_own_sudo_log" \
   || awk -v p="$aged_own_existing" '$0 ~ /^chown / && substr($0, length($0) - length(p)) == " " p { found = 1 } END { exit !found }' "$aged_own_sudo_log" \
   || awk -v p="$aged_own_existing/kept" '$0 ~ /^chown / && substr($0, length($0) - length(p)) == " " p { found = 1 } END { exit !found }' "$aged_own_sudo_log" \
   || awk -v p="$OUTSIDE_DIR" '$0 ~ /^chown / && substr($0, length($0) - length(p)) == " " p { found = 1 } END { exit !found }' "$aged_own_sudo_log"; then
  echo -e "${RED}FAIL: privileged aged restore did not chown recreated directories or touched existing directories.${NC}"
  cat "$TEST_ENV_DIR/aged_own_restore.log" "$aged_own_sudo_log" 2>/dev/null || true
  exit 1
fi
# The recreated directories are handed to the owner only after every file is moved
# (an earlier chown would let that user swap a child for a symlink under root's
# writes), and deepest first, so each path still runs through root-owned parents.
if ! python3 - "$aged_own_sudo_log" "$aged_own_existing" "$aged_own_missing" "$aged_own_missing_parent" <<'AGED_OWN_ORDER_PY'; then
import sys
log, existing, missing, missing_parent = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
lines = open(log, encoding="utf-8").read().split("\n")
created = [existing + "/kept/new_sub", existing + "/kept/new_sub/deep", existing + "/blocked",
           existing + "/blocked/nested", missing_parent, missing, missing + "/sub"]
pos = {d: lines.index("chown -h 33:33 -- " + d) for d in created}
def last_mv_into(root):
    return max(i for i, l in enumerate(lines) if l.startswith(("mv ", 'python3 -IBS -c exec("# payload-move-noreplace')) and l.split(" ")[-1].startswith(root))
for d, p in pos.items():
    root = existing if d.startswith(existing + "/") else missing
    assert p > last_mv_into(root), (d, p, last_mv_into(root))
assert pos[existing + "/kept/new_sub/deep"] < pos[existing + "/kept/new_sub"], pos
assert pos[missing + "/sub"] < pos[missing] < pos[missing_parent], pos
assert pos[existing + "/blocked/nested"] < pos[existing + "/blocked"], pos
AGED_OWN_ORDER_PY
  echo -e "${RED}FAIL: privileged aged restore chowned a recreated directory before its files were moved, or a parent before its child.${NC}"
  cat "$aged_own_sudo_log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: privileged aged restore chowns recreated directories to the recorded owner and leaves existing directories untouched.${NC}"

# A failed privileged aged restore rolls a backed-up original back into a path it
# had created; the deferred chown must not hand that original to the record owner.
setup_mock_env
aged_roll_session="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-02-05_00-00-00"
aged_roll_root="$OUTSIDE_DIR/aged_roll_root"
aged_roll_mid="$OUTSIDE_DIR/aged_roll_mid"
mkdir -p "$aged_roll_session/0_AgedRoll" "$aged_roll_session/1_AgedRollMid/blk" "$aged_roll_mid"
printf 'payload\n' > "$aged_roll_session/0_AgedRoll/failme.txt"
printf 'payload\n' > "$aged_roll_session/1_AgedRollMid/blk/failme.txt"
printf 'root original\n' > "$aged_roll_root"
printf 'mid original\n' > "$aged_roll_mid/blk"
printf 'aged|0_AgedRoll|%s|true|33|33\naged|1_AgedRollMid|%s|true|33|33\n' \
  "$aged_roll_root" "$aged_roll_mid" > "$aged_roll_session/quarantine.meta"
cat > "$TEST_ENV_DIR/bin/python3" <<'AGED_ROLL_PY'
#!/usr/bin/env bash
if [[ "$*" == *"# payload-move-noreplace"* && "${@: -2:1}" == */failme.txt ]]; then
  exit 1
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
AGED_ROLL_PY
chmod +x "$TEST_ENV_DIR/bin/python3"
aged_roll_log="$TEST_ENV_DIR/aged_roll_sudo.log"
: > "$aged_roll_log"
cat > "$TEST_ENV_DIR/bin/chown" <<'AGED_ROLL_CHOWN'
#!/usr/bin/env bash
if [[ -n "${MOCK_SUDO_LOG:-}" ]]; then
  printf 'chown %s\n' "$*" >> "$MOCK_SUDO_LOG"
fi
exec /usr/bin/chown "$@"
AGED_ROLL_CHOWN
chmod +x "$TEST_ENV_DIR/bin/chown"
export MOCK_SUDO_LOG="$aged_roll_log"
aged_roll_ok=true
run_test_case "Privileged Aged Restore Rollback Keeps Original Ownership" 1 "aged_roll_restore.log" \
  --restore 2020-02-05_00-00-00 --backup-conflicts || aged_roll_ok=false
unset MOCK_SUDO_LOG
rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/chown"
if [[ "$aged_roll_ok" != true ]] \
   || ! grep -qx 'root original' "$aged_roll_root" \
   || ! grep -qx 'mid original' "$aged_roll_mid/blk" \
   || ! grep -q "Rolled back pre-restore backup .* to '$aged_roll_root'" "$TEST_ENV_DIR/aged_roll_restore.log" \
   || ! grep -q "Rolled back pre-restore backup .* to '$aged_roll_mid/blk'" "$TEST_ENV_DIR/aged_roll_restore.log" \
   || grep -qxF -- "chown -h 33:33 -- $aged_roll_root" "$aged_roll_log" \
   || grep -qxF -- "chown -h 33:33 -- $aged_roll_mid/blk" "$aged_roll_log"; then
  echo -e "${RED}FAIL: a rolled-back original was chowned to the record owner or not restored.${NC}"
  cat "$TEST_ENV_DIR/aged_roll_restore.log" "$aged_roll_log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: a failed privileged aged restore rolls originals back without chowning them.${NC}"

