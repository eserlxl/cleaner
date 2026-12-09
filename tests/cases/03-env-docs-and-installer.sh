# shellcheck shell=bash
# SPDX-License-Identifier: GPL-3.0-or-later
# shellcheck source=tests/lib/harness.sh
[[ -n "${CLEANER_TEST_HARNESS_LOADED:-}" ]] || source "$(dirname "${BASH_SOURCE[0]}")/../lib/harness.sh"

fixture_tags() {
  # An unpacked source tree may have no enclosing Git repository.
  if [[ -e "$1/.git" ]] || git -C "$1" rev-parse --git-dir >/dev/null 2>&1; then
    git -C "$1" tag --list --sort=refname 'v9.9.*'
  fi
}
checkout_tags_before=$(fixture_tags "$SCRIPT_DIR")

# LINUX_CLEANER_QUIET env mirrors --quiet for cron wrappers.
echo -e "\n${BOLD}Test Case: LINUX_CLEANER_QUIET Env${NC}"
setup_mock_env
LINUX_CLEANER_QUIET=1 PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run \
  < /dev/null > "$TEST_ENV_DIR/env_quiet.log" 2>&1 || true
if grep -q "Total potential space savings" "$TEST_ENV_DIR/env_quiet.log" \
   && ! grep -q '\[FOUND\]' "$TEST_ENV_DIR/env_quiet.log"; then
  echo -e "${GREEN}PASS: LINUX_CLEANER_QUIET enables quiet dry-run output.${NC}"
else
  echo -e "${RED}FAIL: LINUX_CLEANER_QUIET did not suppress status lines.${NC}"
  cat "$TEST_ENV_DIR/env_quiet.log"
  exit 1
fi

# LINUX_CLEANER_JSON env mirrors --json (dry-run only).
echo -e "\n${BOLD}Test Case: LINUX_CLEANER_JSON Env${NC}"
setup_mock_env
LINUX_CLEANER_JSON=1 PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run \
  < /dev/null > "$TEST_ENV_DIR/env_json.log" 2>&1 || true
if python3 -m json.tool < "$TEST_ENV_DIR/env_json.log" > "$TEST_ENV_DIR/env_json_parsed.out" 2>"$TEST_ENV_DIR/env_json_parse.err"; then
  echo -e "${GREEN}PASS: LINUX_CLEANER_JSON enables JSON dry-run output.${NC}"
else
  echo -e "${RED}FAIL: LINUX_CLEANER_JSON did not emit valid JSON.${NC}"
  cat "$TEST_ENV_DIR/env_json_parse.err"
  cat "$TEST_ENV_DIR/env_json.log"
  exit 1
fi

# LINUX_CLEANER_ONLY_TARGET env mirrors --only-target for cron wrappers.
echo -e "\n${BOLD}Test Case: LINUX_CLEANER_ONLY_TARGET Env${NC}"
setup_mock_env
LINUX_CLEANER_ONLY_TARGET=NPM PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --debug --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run \
  < /dev/null > "$TEST_ENV_DIR/env_only_target.log" 2>&1 || true
if grep -q "NPM Cache" "$TEST_ENV_DIR/env_only_target.log" \
   && ! grep -q "Gemini Temp" "$TEST_ENV_DIR/env_only_target.log"; then
  echo -e "${GREEN}PASS: LINUX_CLEANER_ONLY_TARGET filters to NPM Cache only.${NC}"
else
  echo -e "${RED}FAIL: LINUX_CLEANER_ONLY_TARGET did not filter targets.${NC}"
  cat "$TEST_ENV_DIR/env_only_target.log"
  exit 1
fi
# CLI --only-target overrides env when both are set.
LINUX_CLEANER_ONLY_TARGET=NPM PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --debug --config "$TEST_ENV_DIR/test_cleaner.conf" --only-target Gemini --dry-run \
  < /dev/null > "$TEST_ENV_DIR/env_only_target_cli.log" 2>&1 || true
if grep -q "Gemini Temp" "$TEST_ENV_DIR/env_only_target_cli.log" \
   && ! grep -q "NPM Cache" "$TEST_ENV_DIR/env_only_target_cli.log"; then
  echo -e "${GREEN}PASS: --only-target overrides LINUX_CLEANER_ONLY_TARGET.${NC}"
else
  echo -e "${RED}FAIL: CLI --only-target did not override LINUX_CLEANER_ONLY_TARGET.${NC}"
  cat "$TEST_ENV_DIR/env_only_target_cli.log"
  exit 1
fi

# LINUX_CLEANER_RISK env mirrors --risk for cron wrappers.
echo -e "\n${BOLD}Test Case: LINUX_CLEANER_RISK Env${NC}"
setup_mock_env
LINUX_CLEANER_RISK=medium PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --debug --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run \
  < /dev/null > "$TEST_ENV_DIR/env_risk.log" 2>&1 || true
if grep -q "Medium Risk Target" "$TEST_ENV_DIR/env_risk.log" \
   && ! grep -q "Danger Risk Target" < <(grep -v '^Hidden by risk:' "$TEST_ENV_DIR/env_risk.log"); then
  echo -e "${GREEN}PASS: LINUX_CLEANER_RISK=medium includes medium targets only.${NC}"
else
  echo -e "${RED}FAIL: LINUX_CLEANER_RISK did not set the risk ceiling.${NC}"
  cat "$TEST_ENV_DIR/env_risk.log"
  exit 1
fi
LINUX_CLEANER_RISK=medium PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --debug --config "$TEST_ENV_DIR/test_cleaner.conf" --risk safe --dry-run \
  < /dev/null > "$TEST_ENV_DIR/env_risk_cli.log" 2>&1 || true
if grep -q "NPM Cache" "$TEST_ENV_DIR/env_risk_cli.log" \
   && ! grep -q "Medium Risk Target" < <(grep -v '^Hidden by risk:' "$TEST_ENV_DIR/env_risk_cli.log"); then
  echo -e "${GREEN}PASS: --risk overrides LINUX_CLEANER_RISK.${NC}"
else
  echo -e "${RED}FAIL: CLI --risk did not override LINUX_CLEANER_RISK.${NC}"
  cat "$TEST_ENV_DIR/env_risk_cli.log"
  exit 1
fi

# LINUX_CLEANER_TRASH env mirrors --trash for cron wrappers.
echo -e "\n${BOLD}Test Case: LINUX_CLEANER_TRASH Env${NC}"
setup_mock_env
LINUX_CLEANER_TRASH=1 PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run \
  < /dev/null > "$TEST_ENV_DIR/env_trash.log" 2>&1 || true
if grep -q "Trash mode:.*ON" "$TEST_ENV_DIR/env_trash.log"; then
  echo -e "${GREEN}PASS: LINUX_CLEANER_TRASH enables trash/quarantine mode.${NC}"
else
  echo -e "${RED}FAIL: LINUX_CLEANER_TRASH did not enable trash mode.${NC}"
  cat "$TEST_ENV_DIR/env_trash.log"
  exit 1
fi

# NO_COLOR disables ANSI escapes for log-friendly cron output.
echo -e "\n${BOLD}Test Case: NO_COLOR Disables ANSI${NC}"
setup_mock_env
# shellcheck disable=SC2016  # The child shell expands the fixture paths.
NO_COLOR=1 PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" CLEANER_SH="$CLEANER_SH" \
  script -q -e -c 'test -t 1 && exec "$CLEANER_SH" --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run' /dev/null \
  < /dev/null > "$TEST_ENV_DIR/no_color.log" 2>&1 || {
    echo -e "${RED}FAIL: NO_COLOR terminal dry-run exited with status $?.${NC}"
    cat "$TEST_ENV_DIR/no_color.log"
    exit 1
  }
if ! grep -Fq 'Total potential space savings:' "$TEST_ENV_DIR/no_color.log"; then
  echo -e "${RED}FAIL: NO_COLOR terminal dry-run did not print its summary.${NC}"
  cat "$TEST_ENV_DIR/no_color.log"
  exit 1
elif grep -q $'\033' "$TEST_ENV_DIR/no_color.log"; then
  echo -e "${RED}FAIL: NO_COLOR=1 still emitted ANSI escape sequences.${NC}"
  cat "$TEST_ENV_DIR/no_color.log"
  exit 1
else
  echo -e "${GREEN}PASS: NO_COLOR suppresses ANSI color codes.${NC}"
fi

# LINUX_CLEANER_EXCLUDE env mirrors --exclude for cron wrappers.
echo -e "\n${BOLD}Test Case: LINUX_CLEANER_EXCLUDE Env${NC}"
setup_mock_env
echo "exclude this log" > "$MOCK_HOME/.npm/_cacache/excl1.log"
LINUX_CLEANER_EXCLUDE='*.log' PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/test_cleaner.conf" --force \
  < /dev/null > "$TEST_ENV_DIR/env_exclude.log" 2>&1 || true
if [[ ! -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]] \
   && [[ -f "$MOCK_HOME/.npm/_cacache/excl1.log" ]]; then
  echo -e "${GREEN}PASS: LINUX_CLEANER_EXCLUDE preserves matching files during clean.${NC}"
else
  echo -e "${RED}FAIL: LINUX_CLEANER_EXCLUDE did not apply exclusion patterns.${NC}"
  exit 1
fi

# LINUX_CLEANER_FORCE env mirrors --force for cron wrappers.
echo -e "\n${BOLD}Test Case: LINUX_CLEANER_FORCE Env${NC}"
setup_mock_env
LINUX_CLEANER_FORCE=1 PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/test_cleaner.conf" --only-target NPM \
  < /dev/null > "$TEST_ENV_DIR/env_force.log" 2>&1 || true
if [[ ! -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
  echo -e "${GREEN}PASS: LINUX_CLEANER_FORCE enables non-interactive clean.${NC}"
else
  echo -e "${RED}FAIL: LINUX_CLEANER_FORCE did not perform a real clean.${NC}"
  cat "$TEST_ENV_DIR/env_force.log"
  exit 1
fi

# LINUX_CLEANER_YES_DANGER env mirrors --yes-danger for unattended danger-tier cron.
echo -e "\n${BOLD}Test Case: LINUX_CLEANER_YES_DANGER Env${NC}"
setup_mock_env
LINUX_CLEANER_YES_DANGER=1 LINUX_CLEANER_FORCE=1 LINUX_CLEANER_RISK=danger PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/test_cleaner.conf" --only-target "Danger Risk" \
  < /dev/null > "$TEST_ENV_DIR/env_yes_danger.log" 2>&1 || true
if [[ ! -d "$MOCK_HOME/.cache/danger_test" ]]; then
  echo -e "${GREEN}PASS: LINUX_CLEANER_YES_DANGER enables danger-tier unattended clean.${NC}"
else
  echo -e "${RED}FAIL: LINUX_CLEANER_YES_DANGER did not clean danger target.${NC}"
  cat "$TEST_ENV_DIR/env_yes_danger.log"
  exit 1
fi

# 32. Test Case: Config resolution order (explicit -c, XDG user config, dev fallback)
setup_mock_env
mkdir -p "$MOCK_HOME/.config/linux-cleaner"
# shellcheck disable=SC2016  # literal $HOME is intentional; the tool expands it at runtime
printf 'safe|XDG Only Target|$HOME/.cache/aurman|d|0||\n' > "$MOCK_HOME/.config/linux-cleaner/cleaner.conf"
run_cleaner_env() {  # run the cleaner with controlled HOME + unset XDG, capture output
  local log="$1"; shift
  env -u XDG_CONFIG_HOME HOME="$MOCK_HOME" PATH="$TEST_ENV_DIR/bin:$PATH" "$CLEANER_SH" "$@" < /dev/null > "$TEST_ENV_DIR/$log" 2>&1
}
# (a) Explicit -c wins over any resolved default
run_cleaner_env "cfg_c.log" --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run
if grep -q "Config file: $TEST_ENV_DIR/test_cleaner.conf" "$TEST_ENV_DIR/cfg_c.log" && ! grep -q "XDG Only Target" "$TEST_ENV_DIR/cfg_c.log"; then
  echo -e "${GREEN}PASS: Explicit -c overrides the resolved default config.${NC}"
else
  echo -e "${RED}FAIL: Explicit -c did not win.${NC}"; cat "$TEST_ENV_DIR/cfg_c.log"; exit 1
fi
# (b) XDG user config used when no -c (XDG_CONFIG_HOME unset -> $HOME/.config)
run_cleaner_env "cfg_xdg.log" --dry-run
if grep -q "Config file: $MOCK_HOME/.config/linux-cleaner/cleaner.conf" "$TEST_ENV_DIR/cfg_xdg.log"; then
  echo -e "${GREEN}PASS: XDG user config resolved when no -c is given.${NC}"
else
  echo -e "${RED}FAIL: XDG user config was not resolved.${NC}"; cat "$TEST_ENV_DIR/cfg_xdg.log"; exit 1
fi
# (c) Dev-checkout fallback when no XDG/system config exists
rm -rf "$MOCK_HOME/.config/linux-cleaner"
if [[ -f /etc/linux-cleaner/cleaner.conf ]]; then
  echo -e "${GREEN}PASS: Dev-fallback assertion skipped (a system config is installed at /etc/linux-cleaner).${NC}"
else
  run_cleaner_env "cfg_dev.log" --dry-run
  if grep -q "Config file: $SCRIPT_DIR/cleaner.conf" "$TEST_ENV_DIR/cfg_dev.log"; then
    echo -e "${GREEN}PASS: Dev-checkout config beside the script resolved as fallback.${NC}"
  else
    echo -e "${RED}FAIL: Dev-checkout fallback did not resolve.${NC}"; cat "$TEST_ENV_DIR/cfg_dev.log"; exit 1
  fi
fi
# Note: the /etc/linux-cleaner rung is not hermetically testable without touching a real system path.

# LINUX_CLEANER_CONFIG env selects config without -c; CLI -c still wins.
echo -e "\n${BOLD}Test Case: LINUX_CLEANER_CONFIG Env${NC}"
setup_mock_env
mkdir -p "$MOCK_HOME/.config/linux-cleaner"
# shellcheck disable=SC2016
printf 'safe|Env Config Target|$HOME/.cache/aurman|d|0||\n' > "$MOCK_HOME/.config/linux-cleaner/cleaner.conf"
LINUX_CLEANER_CONFIG="$TEST_ENV_DIR/test_cleaner.conf" \
  env -u XDG_CONFIG_HOME HOME="$MOCK_HOME" PATH="$TEST_ENV_DIR/bin:$PATH" \
  "$CLEANER_SH" --debug --dry-run < /dev/null > "$TEST_ENV_DIR/env_config.log" 2>&1 || true
if grep -q "Config file: $TEST_ENV_DIR/test_cleaner.conf" "$TEST_ENV_DIR/env_config.log" \
   && grep -q "NPM Cache" "$TEST_ENV_DIR/env_config.log" \
   && ! grep -q "Env Config Target" "$TEST_ENV_DIR/env_config.log"; then
  echo -e "${GREEN}PASS: LINUX_CLEANER_CONFIG selects the env config path without -c.${NC}"
else
  echo -e "${RED}FAIL: LINUX_CLEANER_CONFIG did not select the env config.${NC}"
  cat "$TEST_ENV_DIR/env_config.log"
  exit 1
fi
LINUX_CLEANER_CONFIG="$MOCK_HOME/.config/linux-cleaner/cleaner.conf" \
  env -u XDG_CONFIG_HOME HOME="$MOCK_HOME" PATH="$TEST_ENV_DIR/bin:$PATH" \
  "$CLEANER_SH" --debug --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run \
  < /dev/null > "$TEST_ENV_DIR/env_config_cli.log" 2>&1 || true
if grep -q "Config file: $TEST_ENV_DIR/test_cleaner.conf" "$TEST_ENV_DIR/env_config_cli.log" \
   && ! grep -q "Env Config Target" "$TEST_ENV_DIR/env_config_cli.log"; then
  echo -e "${GREEN}PASS: --config overrides LINUX_CLEANER_CONFIG.${NC}"
else
  echo -e "${RED}FAIL: --config did not override LINUX_CLEANER_CONFIG.${NC}"
  cat "$TEST_ENV_DIR/env_config_cli.log"
  exit 1
fi

echo -e "\n${BOLD}Test Case: Documented Runtime and Gate Prerequisites${NC}"
check_documented_tools() {
  local doc=$1 heading=$2 section tool
  shift 2
  section=$(awk -v heading="$heading" '/^##+ / {sub(/^#+ /, ""); show = ($0 == heading)} show' "$SCRIPT_DIR/$doc")
  for tool in "$@"; do
    if ! grep -Fqiw -- "$tool" <<< "$section"; then
      printf 'FAIL: %s (%s) is missing %s\n' "$doc" "$heading" "$tool" >&2
      return 1
    fi
  done
}
check_documented_tools README.md Installation awk sed
check_documented_tools docs/installation.md 'Supported platforms and requirements' awk sed
check_documented_tools README.md Development git python3
check_documented_tools CONTRIBUTING.md 'Development gates' shellcheck git python3 grep cmp diff pgrep flock script setsid getconf locale strace
check_documented_tools CONTRIBUTING.md 'Optional integration checks' zsh fish fakeroot groff mandoc man
echo -e "${GREEN}PASS: runtime and gate prerequisites are documented.${NC}"

# 33. Test Case: the man page and CLI reference document every show_usage short and long option (drift guard)
setup_mock_env
help_out="$TEST_ENV_DIR/help_flags.txt"
HOME="$MOCK_HOME" PATH="$TEST_ENV_DIR/bin:$PATH" "$CLEANER_SH" --help > "$help_out" 2>&1
echo -e "\n${BOLD}Test Case: Man Page Option Consistency${NC}"
if opt_drift=$(python3 - "$help_out" "$SCRIPT_DIR/cleaner.1" "$SCRIPT_DIR/docs/cli-reference.md" << 'OPTPY'
import re, sys

help_file, man_file, ref_file = sys.argv[1:]
LOW = "abcdefghijklmnopqrstuvwxyz"
LET = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"
FLAG_RE = re.compile(rf'(?:^|[\s",])(--[{LOW}][{LOW}-]*|-[{LET}])(?=$|[\s",])')
USAGE_RE = re.compile(rf'^  (?:(-[{LET}]), )?(--[{LOW}][{LOW}-]*)(?:$| )')

usage_opts = set()
in_usage_opts = False
for line in open(help_file, encoding="utf-8"):
    if line.strip() == "Options:":
        in_usage_opts = True
        continue
    if in_usage_opts:
        m = USAGE_RE.match(line)
        if m:
            if m.group(1):
                usage_opts.add(m.group(1))
            usage_opts.add(m.group(2))

man_lines = open(man_file, encoding="utf-8").read().splitlines()
man_opts = set()
in_man_opts = False
for i, line in enumerate(man_lines):
    if line == ".SH OPTIONS":
        in_man_opts = True
        continue
    if in_man_opts and line.startswith(".SH "):
        break
    if in_man_opts and i > 0 and man_lines[i - 1] == ".TP":
        unesc = line.replace(r"\-", "-")
        if re.match(r"^\.B[RI]?\s", unesc):
            for tok in FLAG_RE.findall(unesc):
                man_opts.add(tok)

ref_opts = set()
in_ref_opts = False
for line in open(ref_file, encoding="utf-8"):
    s = line.rstrip("\n")
    if s == "## Options":
        in_ref_opts = True
        continue
    if in_ref_opts and s.startswith("## "):
        break
    if in_ref_opts:
        m = re.match(r"^- \*\*`([^`]+)`\*\*:", s)
        if m:
            for tok in FLAG_RE.findall(m.group(1)):
                ref_opts.add(tok)

errors = []
if not usage_opts:
    errors.append("no options parsed from --help")
for label, got in (("cleaner.1 .SH OPTIONS", man_opts), ("docs/cli-reference.md ## Options", ref_opts)):
    missing = sorted(usage_opts - got)
    extra = sorted(got - usage_opts)
    if missing:
        errors.append(f"{label} missing: {' '.join(missing)}")
    if extra:
        errors.append(f"{label} extra: {' '.join(extra)}")
if errors:
    print("\n".join(errors))
    sys.exit(1)
OPTPY
); then
  echo -e "${GREEN}PASS: cleaner.1 (.SH OPTIONS) and docs/cli-reference.md (## Options) match every short and long --help option.${NC}"
else
  echo -e "${RED}FAIL: Option documentation drifted from --help:${NC}"
  echo "$opt_drift"
  exit 1
fi

# Set equality between CLEANER_KNOWN_ENV_KEYS in cleaner.sh, .TP/.B entries in cleaner.1's
# ENVIRONMENT section, and the env tables of docs/cli-reference.md and docs/env-automation-contract.md.
echo -e "\n${BOLD}Test Case: Man Page Env Var Parity${NC}"
if env_drift=$(python3 - "$CLEANER_SH" "$SCRIPT_DIR/cleaner.1" "$SCRIPT_DIR/docs/cli-reference.md" "$SCRIPT_DIR/docs/env-automation-contract.md" "$SCRIPT_DIR/README.md" << 'ENVPY'
import re, sys

cleaner_file, man_file, ref_file, contract_file, readme_file = sys.argv[1:]
ENV_CLS = "[ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_]+"
ENV_RE = re.compile(rf"LINUX_CLEANER_{ENV_CLS}")

cleaner_text = open(cleaner_file, encoding="utf-8").read()
m = re.search(r"^readonly -a CLEANER_KNOWN_ENV_KEYS=\((.*?)\)", cleaner_text, re.M | re.S)
known_keys = set(ENV_RE.findall(m.group(1))) if m else set()

man_lines = open(man_file, encoding="utf-8").read().splitlines()
man_keys = set()
in_env = False
for i, line in enumerate(man_lines):
    if line == ".SH ENVIRONMENT":
        in_env = True
        continue
    if in_env and line.startswith(".SH "):
        break
    if in_env and i > 0 and man_lines[i - 1] == ".TP":
        mm = re.match(rf"^\.B (LINUX_CLEANER_{ENV_CLS})$", line)
        if mm:
            man_keys.add(mm.group(1))

ref_keys = set()
in_ref_env = False
for line in open(ref_file, encoding="utf-8"):
    s = line.rstrip("\n")
    if s == "## Environment variables":
        in_ref_env = True
        continue
    if in_ref_env and s.startswith("## "):
        break
    if in_ref_env:
        mm = re.match(rf"^\|\s*`(LINUX_CLEANER_{ENV_CLS})`\s*\|", s)
        if mm:
            ref_keys.add(mm.group(1))

contract_keys = set()
for line in open(contract_file, encoding="utf-8"):
    mm = re.match(rf"^\|\s*`(LINUX_CLEANER_{ENV_CLS})`\s*\|", line)
    if mm:
        contract_keys.add(mm.group(1))

readme_keys = set(ENV_RE.findall(open(readme_file, encoding="utf-8").read()))

errors = []
if not known_keys:
    errors.append("no keys parsed from CLEANER_KNOWN_ENV_KEYS")
for label, got in (
    ("cleaner.1 .SH ENVIRONMENT", man_keys),
    ("docs/cli-reference.md env table", ref_keys),
    ("docs/env-automation-contract.md env table", contract_keys),
):
    missing = sorted(known_keys - got)
    extra = sorted(got - known_keys)
    if missing:
        errors.append(f"{label} missing: {' '.join(missing)}")
    if extra:
        errors.append(f"{label} extra: {' '.join(extra)}")
unknown_readme = sorted(readme_keys - known_keys)
if unknown_readme:
    errors.append(f"README.md unknown env vars: {' '.join(unknown_readme)}")
if errors:
    print("\n".join(errors))
    sys.exit(1)
ENVPY
); then
  echo -e "${GREEN}PASS: CLEANER_KNOWN_ENV_KEYS, cleaner.1 ENVIRONMENT, docs/cli-reference.md, and docs/env-automation-contract.md match exactly.${NC}"
else
  echo -e "${RED}FAIL: Environment variable documentation drifted from CLEANER_KNOWN_ENV_KEYS:${NC}"
  echo "$env_drift"
  exit 1
fi

# Value-taking options named by show_usage, require_non_option_value, cleaner.1, and docs/cli-reference.md.
echo -e "\n${BOLD}Test Case: Value-taking Options Doc Parity${NC}"
vt_expected=$(awk '
  /^show_usage\(\)/ { in_usage = 1; next }
  in_usage && /^EOF$/ { exit }
  in_usage {
    line = $0
    if (line ~ /^  (-[[:alpha:]], )?--[[:lower:]][[:lower:][:digit:]-]* [[:upper:]]/) {
      sub(/^  /, "", line)
      if (line ~ /^-[[:alpha:]], /) {
        print substr(line, 1, 2)
        sub(/^-[[:alpha:]], /, "", line)
      }
      sub(/ .*/, "", line)
      print line
    }
  }
' "$CLEANER_SH" | sort -u)
vt_parser=$(awk '
  function emit(    n, i, p) {
    if (lab == "") return
    n = split(lab, p, "|")
    for (i = 1; i <= n; i++) if (p[i] ~ /^-/) print p[i]
  }
  /^[[:space:]]*(--?[[:alnum:]-]+(\|--?[[:alnum:]-]+)*)\)[[:space:]]*$/ {
    lab = $0
    sub(/^[[:space:]]+/, "", lab)
    sub(/\)[[:space:]]*$/, "", lab)
  }
  /require_non_option_value/ && !/require_non_option_value\(\)/ { hit = 1 }
  /^[[:space:]]*;;[[:space:]]*$/ {
    if (hit) emit()
    lab = ""
    hit = 0
  }
' "$CLEANER_SH" | sort -u)
vt_man=$(awk '
  $0 == "Value-taking options" { p = 1 }
  p && /^\.SH / { exit }
  p { print }
' "$SCRIPT_DIR/cleaner.1" | sed 's/\\-/-/g')
vt_man=${vt_man%%refuse*}
vt_man_flags=$(printf '%s\n' "$vt_man" | awk '
  {
    s = $0
    while (match(s, /(^|[^[:alnum:]-])(--[[:lower:]][[:lower:][:digit:]-]*|-[[:alpha:]])($|[^[:alnum:]-])/)) {
      tok = substr(s, RSTART, RLENGTH)
      sub(/^[^-]+/, "", tok)
      sub(/[^[:alnum:]-]+$/, "", tok)
      print tok
      s = substr(s, RSTART + RLENGTH - 1)
    }
  }
' | sort -u || true)
vt_doc=$(grep -m1 '^Value-taking options' "$SCRIPT_DIR/docs/cli-reference.md" || true)
vt_doc=${vt_doc%%refuse*}
vt_doc_flags=$(printf '%s\n' "$vt_doc" | awk '
  {
    s = $0
    while (match(s, /(^|[^[:alnum:]-])(--[[:lower:]][[:lower:][:digit:]-]*|-[[:alpha:]])($|[^[:alnum:]-])/)) {
      tok = substr(s, RSTART, RLENGTH)
      sub(/^[^-]+/, "", tok)
      sub(/[^[:alnum:]-]+$/, "", tok)
      print tok
      s = substr(s, RSTART + RLENGTH - 1)
    }
  }
' | sort -u || true)
vt_fail=""
if [[ -z "$vt_expected" ]] || [[ $(printf '%s\n' "$vt_expected" | wc -l) -le 20 ]]; then
  vt_fail+=" show_usage"
fi
if [[ "$vt_parser" != "$vt_expected" ]]; then
  vt_fail+=" require_non_option_value"
fi
if [[ "$vt_man_flags" != "$vt_expected" ]]; then
  vt_fail+=" cleaner.1"
fi
if [[ "$vt_doc_flags" != "$vt_expected" ]]; then
  vt_fail+=" cli-reference.md"
fi
if [[ -z "$vt_fail" ]]; then
  echo -e "${GREEN}PASS: require_non_option_value, cleaner.1, and docs/cli-reference.md name the same value-taking options.${NC}"
else
  echo -e "${RED}FAIL: value-taking options differ from the declared contract:$vt_fail${NC}"
  exit 1
fi

# 33c. Test Case: cleaner.sh's dry-run Next: replay options (next_args) and cleanup
# Prometheus gauge names (# TYPE lines in write_cleanup_metrics) match cleaner.1,
# docs/cli-reference.md, and docs/env-automation-contract.md.
echo -e "\n${BOLD}Test Case: Dry-Run Next Options And Cleanup Metrics Doc Parity${NC}"
if contract_drift=$(python3 - "$CLEANER_SH" "$SCRIPT_DIR/cleaner.1" "$SCRIPT_DIR/docs/cli-reference.md" "$SCRIPT_DIR/docs/env-automation-contract.md" <<'CONTRACT_PY'
import re, sys

cleaner_p, man_p, cli_p, env_p = sys.argv[1:]
cleaner = open(cleaner_p, encoding="utf-8").read()
man = open(man_p, encoding="utf-8").read()
cli = open(cli_p, encoding="utf-8").read()
env = open(env_p, encoding="utf-8").read()

drift = []

code_next = sorted(set(re.findall(r"next_args\+=\((--[a-z0-9-]+)", cleaner)))
man_clean = man.replace(r"\:", "").replace(r"\-", "-")
m_man_next = re.search(r"When the preview used\b.*?\(from the command line", man_clean, re.S)
man_next = sorted(set(re.findall(r"--[a-z][a-z0-9-]*", m_man_next.group(0)))) if m_man_next else []
m_cli_next = re.search(r"When the preview used\b.*?\(from the command line", cli, re.S)
cli_next = sorted(set(re.findall(r"--[a-z][a-z0-9-]*", m_cli_next.group(0)))) if m_cli_next else []

if not code_next:
    drift.append("cleaner.sh next_args empty")
if man_next != code_next:
    drift.append(f"cleaner.1 Next: options {man_next} != cleaner.sh {code_next}")
if cli_next != code_next:
    drift.append(f"docs/cli-reference.md Next: options {cli_next} != cleaner.sh {code_next}")

m_wcm = re.search(r"^write_cleanup_metrics\(\)\s*\{.*?^\}", cleaner, re.M | re.S)
code_metrics = sorted(set(re.findall(r"# TYPE (linux_cleaner_[a-z0-9_]+)\s+gauge", m_wcm.group(0)))) if m_wcm else []
m_man_met = re.search(r"^\.B LINUX_CLEANER_METRICS_FILE\n.*?(?=^\.TP\b|^\.SH\b)", man_clean, re.M | re.S)
man_metrics = sorted(set(re.findall(r"\blinux_cleaner_[a-z0-9_]+\b", m_man_met.group(0)))) if m_man_met else []
m_cli_met = re.search(r"^\|\s*`LINUX_CLEANER_METRICS_FILE`\s*\|.*$", cli, re.M)
cli_metrics = sorted(set(re.findall(r"\blinux_cleaner_[a-z0-9_]+\b", m_cli_met.group(0)))) if m_cli_met else []
m_env_met = re.search(r"^\|\s*`LINUX_CLEANER_METRICS_FILE`\s*\|.*$", env, re.M)
env_metrics = sorted(set(re.findall(r"\blinux_cleaner_[a-z0-9_]+\b", m_env_met.group(0)))) if m_env_met else []

if not code_metrics:
    drift.append("cleaner.sh write_cleanup_metrics gauges empty")
if man_metrics != code_metrics:
    drift.append(f"cleaner.1 LINUX_CLEANER_METRICS_FILE {man_metrics} != cleaner.sh {code_metrics}")
if cli_metrics != code_metrics:
    drift.append(f"docs/cli-reference.md LINUX_CLEANER_METRICS_FILE {cli_metrics} != cleaner.sh {code_metrics}")
if env_metrics != code_metrics:
    drift.append(f"docs/env-automation-contract.md LINUX_CLEANER_METRICS_FILE {env_metrics} != cleaner.sh {code_metrics}")

if drift:
    print("\n".join(drift))
    sys.exit(1)
CONTRACT_PY
); then
  echo -e "${GREEN}PASS: dry-run Next: options and cleanup Prometheus gauges match across cleaner.sh, cleaner.1, and docs.${NC}"
else
  echo -e "${RED}FAIL: contract parity drift detected:${NC}"
  printf '%s\n' "$contract_drift"
  exit 1
fi

# 34. Test Case: CHANGELOG top released version matches --version, and so does
# the man page (RELEASING.md pre-release gate). AUR pkgver is not tracked;
# aurgen aur takes it from the v* tag.
setup_mock_env
changelog_version=$(grep -oE '^## \[[0-9]+\.[0-9]+\.[0-9]+\]' "$SCRIPT_DIR/CHANGELOG.md" | head -1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+')
tool_version=$(HOME="$MOCK_HOME" PATH="$TEST_ENV_DIR/bin:$PATH" "$CLEANER_SH" --version | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)
echo -e "\n${BOLD}Test Case: Changelog/Version Consistency${NC}"
if [[ -n "$changelog_version" && "$changelog_version" == "$tool_version" ]]; then
  echo -e "${GREEN}PASS: CHANGELOG top version ($changelog_version) matches --version ($tool_version).${NC}"
else
  echo -e "${RED}FAIL: CHANGELOG version '$changelog_version' != --version '$tool_version'.${NC}"
  exit 1
fi
man_th_version=$(sed -n '1s/.*"linux-cleaner \([^"]*\)".*/\1/p' "$SCRIPT_DIR/cleaner.1")
if [[ "$man_th_version" == "$tool_version" ]]; then
  echo -e "${GREEN}PASS: cleaner.1 .TH version ($man_th_version) matches --version ($tool_version).${NC}"
else
  echo -e "${RED}FAIL: cleaner.1 .TH version '$man_th_version' != --version '$tool_version'.${NC}"
  exit 1
fi
# The .TH date must be the release date of the version it names (RELEASING.md step 2).
man_th_date=$(sed -n '1s/^\.TH CLEANER 1 "\([0-9]\{4\}-[0-9]\{2\}-[0-9]\{2\}\)" .*/\1/p' "$SCRIPT_DIR/cleaner.1")
changelog_version_date=$(LC_ALL=C awk -v v="$tool_version" '
  index($0, "## [" v "] - ") == 1 {
    d = substr($0, length("## [" v "] - ") + 1)
    if (d ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/) print d
    exit
  }' "$SCRIPT_DIR/CHANGELOG.md")
if [[ -n "$man_th_date" && -n "$changelog_version_date" && "$man_th_date" == "$changelog_version_date" ]]; then
  echo -e "${GREEN}PASS: cleaner.1 .TH date ($man_th_date) matches the CHANGELOG [$tool_version] date ($changelog_version_date).${NC}"
else
  echo -e "${RED}FAIL: cleaner.1 .TH date '$man_th_date' != CHANGELOG [$tool_version] date '$changelog_version_date'.${NC}"
  exit 1
fi
if ! LC_ALL=C grep -qE '^(<<<<<<< |=======$|>>>>>>> )' "$SCRIPT_DIR/CHANGELOG.md"; then
  echo -e "${GREEN}PASS: CHANGELOG.md carries no merge-conflict markers.${NC}"
else
  echo -e "${RED}FAIL: CHANGELOG.md contains merge-conflict marker lines.${NC}"
  exit 1
fi

# Count the '- ' entries stranded under CHANGELOG's [Unreleased] heading. A release cut
# while this is non-zero silently drops them: release.yml builds its notes by extracting
# only the tagged version's section, so anything still under [Unreleased] never ships.
unreleased_entry_count() {
  awk '/^## \[Unreleased\]/{f=1;next} f&&/^## \[/{exit} f&&/^- /{c++} END{print c+0}' "$1"
}

# 35. Test Case: version/tag/changelog three-way consistency + the release-notes guard
setup_mock_env
echo -e "\n${BOLD}Test Case: Version/Tag/Changelog Consistency${NC}"
git_tag=$(git -C "$SCRIPT_DIR" describe --tags --exact-match --match 'v[0-9]*' 2>/dev/null || true)
if [[ -z "$git_tag" || -n "$(git --no-optional-locks -C "$SCRIPT_DIR" status --porcelain --untracked-files=no 2>/dev/null)" ]]; then
  echo -e "${GREEN}PASS (not applicable): working tree is not a clean v* release tag; the three-way check applies only on a tagged release.${NC}"
else
  tag_version="${git_tag#v}"
  changelog_version=$(grep -oE '^## \[[0-9]+\.[0-9]+\.[0-9]+\]' "$SCRIPT_DIR/CHANGELOG.md" | head -1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+')
  tool_version=$(HOME="$MOCK_HOME" PATH="$TEST_ENV_DIR/bin:$PATH" "$CLEANER_SH" --version | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)
  if [[ "$tag_version" == "$changelog_version" && "$changelog_version" == "$tool_version" ]]; then
    echo -e "${GREEN}PASS: tag ($tag_version), CHANGELOG ($changelog_version), and --version ($tool_version) all agree.${NC}"
  else
    echo -e "${RED}FAIL: version mismatch — tag='$tag_version' changelog='$changelog_version' --version='$tool_version'.${NC}"
    exit 1
  fi
  # A tagged release must not leave entries stranded under [Unreleased] — they would
  # be silently dropped from the published notes, irreversibly.
  stranded=$(unreleased_entry_count "$SCRIPT_DIR/CHANGELOG.md")
  if [[ "$stranded" -eq 0 ]]; then
    echo -e "${GREEN}PASS: no entries stranded under [Unreleased] at tag $git_tag.${NC}"
  else
    echo -e "${RED}FAIL: tagging $git_tag would silently drop $stranded [Unreleased] entry(ies) from the release notes. Roll them into the ${tag_version} section first.${NC}"
    exit 1
  fi
fi

# The guard above only runs on a tagged HEAD — which is never, on an ordinary commit.
# So prove its assertion actually works on EVERY run, against fixtures. A check that
# has never executed is not a gate. (Fixtures only: no git repo is created, no tag is
# ever made, so this can never touch the real repository.)
echo -e "\n${BOLD}Test Case: Stranded [Unreleased] Entries Are Detected${NC}"
cat << 'EOF' > "$TEST_ENV_DIR/cl_stranded.md"
## [Unreleased]

### Added
- an entry that would be dropped
- and another

## [1.0.0] - 2020-01-01

### Added
- already shipped
EOF
cat << 'EOF' > "$TEST_ENV_DIR/cl_rolled.md"
## [Unreleased]

## [1.0.0] - 2020-01-01

### Added
- already shipped
EOF
stranded_n=$(unreleased_entry_count "$TEST_ENV_DIR/cl_stranded.md")
rolled_n=$(unreleased_entry_count "$TEST_ENV_DIR/cl_rolled.md")
if [[ "$stranded_n" -eq 2 && "$rolled_n" -eq 0 ]]; then
  echo -e "${GREEN}PASS: the release guard detects stranded [Unreleased] entries (2) and a rolled changelog (0).${NC}"
else
  echo -e "${RED}FAIL: the release guard miscounts (stranded=$stranded_n expected 2, rolled=$rolled_n expected 0).${NC}"
  exit 1
fi
matrix_unreleased_count() {
  awk '/^## Unreleased/{f=1;next} f&&/^## /{exit} f&&/^\| U-[0-9]+/{c++} END{print c+0}' "$1"
}
# release-notes.sh roll only moves rows under "## Unreleased", so an unreleased row
# filed under a shipped inventory would stay misattributed to that release forever.
# U-numbers are assigned in order, so every shipped row must be numbered below the
# smallest Unreleased row; print each shipped row ID that is not.
matrix_misfiled_rows() {
  awk '
    /^## / {
      sec = ""
      if ($0 ~ /^## Unreleased[[:space:]]*$/) sec = "u"
      else if ($0 ~ /^## .* shipped feature inventory[[:space:]]*$/) sec = "s"
      next
    }
    sec != "" && /^\| U-[0-9]+ / {
      n = $0; sub(/^\| U-/, "", n); sub(/[^0-9].*$/, "", n); n += 0
      if (sec == "u") { if (umin == "" || n < umin) umin = n }
      else shipped[++ns] = n
    }
    END {
      if (umin == "") exit
      for (i = 1; i <= ns; i++) if (shipped[i] >= umin) print "U-" shipped[i]
    }
  ' "$1"
}
if [[ "$(unreleased_entry_count "$SCRIPT_DIR/CHANGELOG.md")" -eq 0 ]] \
   && [[ "$(matrix_unreleased_count "$SCRIPT_DIR/docs/test-coverage-matrix.md")" -ne 0 ]]; then
  echo -e "${RED}FAIL: docs/test-coverage-matrix.md still has Unreleased rows while CHANGELOG.md [Unreleased] is empty.${NC}"
  exit 1
fi
echo -e "\n${BOLD}Test Case: Coverage Matrix Unreleased Rows Filed Under Unreleased${NC}"
cat << 'EOF' > "$TEST_ENV_DIR/matrix_misfiled.md"
## Unreleased

| ID | Feature | Test case |
|----|---------|-----------|
| U-5 | unreleased | Case |

## 1.0.0 shipped feature inventory

| ID | Feature | Test case |
|----|---------|-----------|
| U-4 | shipped | Case |
| U-9 | filed under the wrong release | Case |
EOF
cat << 'EOF' > "$TEST_ENV_DIR/matrix_ordered.md"
## Unreleased

| ID | Feature | Test case |
|----|---------|-----------|
| U-5 | unreleased | Case |
| U-9 | unreleased | Case |

## 1.0.0 shipped feature inventory

| ID | Feature | Test case |
|----|---------|-----------|
| U-4 | shipped | Case |
EOF
misfiled_fixture=$(matrix_misfiled_rows "$TEST_ENV_DIR/matrix_misfiled.md")
ordered_fixture=$(matrix_misfiled_rows "$TEST_ENV_DIR/matrix_ordered.md")
if [[ "$misfiled_fixture" != "U-9" || -n "$ordered_fixture" ]]; then
  echo -e "${RED}FAIL: the matrix placement guard misreports (misfiled='$misfiled_fixture' expected 'U-9', ordered='$ordered_fixture' expected empty).${NC}"
  exit 1
fi
misfiled_rows=$(matrix_misfiled_rows "$SCRIPT_DIR/docs/test-coverage-matrix.md")
if [[ -n "$misfiled_rows" ]]; then
  echo -e "${RED}FAIL: docs/test-coverage-matrix.md files unreleased row(s) under a shipped feature inventory: ${misfiled_rows//$'\n'/, }. Move them to the Unreleased table.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: the matrix placement guard flags a fixture's misfiled U-9, accepts an ordered fixture, and finds no unreleased row under a shipped inventory.${NC}"
assert_fixture_tags_unchanged() {
  local current_tags
  current_tags=$(fixture_tags "$1") || return 1
  if [[ "$current_tags" != "$2" ]]; then
    echo -e "${RED}FAIL: the fixture changed the v9.9.* tags in $1.${NC}" >&2
    return 1
  fi
}

echo -e "\n${BOLD}Test Case: Fixture Tag Leak Detection${NC}"
tag_repo="$TEST_ENV_DIR/tag-guard.git"
git init -q --bare "$tag_repo"
tag_target=$(git --git-dir="$tag_repo" mktree < /dev/null)
git --git-dir="$tag_repo" tag v9.9.1 "$tag_target"
tags_before=$(fixture_tags "$tag_repo")
assert_fixture_tags_unchanged "$tag_repo" "$tags_before"
git --git-dir="$tag_repo" tag v9.9.2 "$tag_target"
if assert_fixture_tags_unchanged "$tag_repo" "$tags_before" 2>/dev/null; then
  echo -e "${RED}FAIL: the tag guard accepted the newly created v9.9.2 tag.${NC}"
  exit 1
fi
assert_fixture_tags_unchanged "$SCRIPT_DIR" "$checkout_tags_before"
echo -e "${GREEN}PASS: the tag guard accepts a pre-existing release tag and detects a new tag.${NC}"

# 37. Test Case: apt/dnf/zypper actions invoke their exact commands (and no other manager)
setup_mock_env
for manager in apt dnf zypper apk; do
  mkdir -p "$OUTSIDE_DIR/$manager"
  printf 'package\n' > "$OUTSIDE_DIR/$manager/pkg"
done
cat << EOF > "$TEST_ENV_DIR/aptdnf_config.conf"
medium|APT Clean|$OUTSIDE_DIR/apt|Mock APT cache|0||action:apt_clean
medium|DNF Clean|$OUTSIDE_DIR/dnf|Mock DNF cache|0||action:dnf_clean
medium|Zypper Clean|$OUTSIDE_DIR/zypper|Mock Zypper cache|0||action:zypper_clean
medium|APK Clean|$OUTSIDE_DIR/apk|Mock APK cache|0||action:apk_clean
EOF
if run_test_case "Cross-Distro Actions" 0 "aptdnf.log" --config "$TEST_ENV_DIR/aptdnf_config.conf" --clean --force --risk medium; then
  if grep -q "Mock apt-get called with: clean" "$TEST_ENV_DIR/aptdnf.log" && \
     grep -q "Mock dnf called with: clean all" "$TEST_ENV_DIR/aptdnf.log" && \
     grep -q "Mock zypper called with: clean -a" "$TEST_ENV_DIR/aptdnf.log" && \
     grep -q "Mock apk called with: cache clean" "$TEST_ENV_DIR/aptdnf.log" && \
     ! grep -q "Mock pacman called" "$TEST_ENV_DIR/aptdnf.log" && \
     ! grep -q "Mock paccache called" "$TEST_ENV_DIR/aptdnf.log"; then
    echo -e "${GREEN}PASS: apt/dnf/zypper/apk actions ran their exact commands; no other manager was called.${NC}"
  else
    echo -e "${RED}FAIL: apt/dnf/zypper/apk actions did not invoke their exact commands.${NC}"
    cat "$TEST_ENV_DIR/aptdnf.log"
    exit 1
  fi
else
  exit 1
fi

# paccache has its own default cache when invoked without --cachedir.
setup_mock_env
paccache_dir="$OUTSIDE_DIR/named cache"
paccache_default="$TEST_ENV_DIR/default cache"
mkdir -p "$paccache_dir" "$paccache_default"
printf 'default package\n' > "$paccache_default/old.pkg.tar.zst"
ln -s "$OUTSIDE_DIR" "$MOCK_HOME/cache-root"
cat > "$TEST_ENV_DIR/bin/paccache" <<'MOCK_PACCACHE'
#!/usr/bin/env bash
cache="$TEST_ENV_DIR/default cache"
if (( $# != 1 )); then
  [[ $# == 3 && $2 == --cachedir && $3 == "$TEST_ENV_DIR/outside_dir/named cache" ]] || exit 1
  cache="$3"
fi
rm -- "$cache/old.pkg.tar.zst"
MOCK_PACCACHE
for keep in 1 2 3; do
  truncate -s "$((keep * 4096))" "$paccache_dir/old.pkg.tar.zst"
  for cache in "$paccache_dir" "$paccache_default"; do
    printf 'keep\n' > "$cache/version-$keep.pkg.tar.zst"
  done
  cat > "$TEST_ENV_DIR/paccache.conf" <<EOF
medium|Pacman Cache|$MOCK_HOME/cache-root/named cache|Package cache|0||action:paccache_keep$keep
EOF
  before=$(du -sb -- "$paccache_dir" | cut -f1)
  run_test_case "Paccache Keep $keep Prunes Only the Configured Cache" 0 "paccache.log" \
    --config "$TEST_ENV_DIR/paccache.conf" --clean --force --risk medium
  after=$(du -sb -- "$paccache_dir" | cut -f1)
  if [[ -e "$paccache_dir/old.pkg.tar.zst" || ! -f "$paccache_dir/version-$keep.pkg.tar.zst" || ! -f "$paccache_default/old.pkg.tar.zst" ]] \
     || ! grep -qxF "Accounted bytes: quarantined=0 permanent=$((before - after))" "$XDG_STATE_HOME/linux-cleaner/last-report.txt"; then
    echo -e "${RED}FAIL: paccache keep $keep pruned the wrong cache or credited the wrong size change.${NC}"
    cat "$TEST_ENV_DIR/paccache.log"
    exit 1
  fi
done

# 38. Test Case: a package-cache action safely degrades when its manager is absent
setup_mock_env
rm -f "$TEST_ENV_DIR/bin/dnf"   # simulate a host without dnf
echo -e "\n${BOLD}Test Case: Cross-Distro Safe Degradation${NC}"
if command -v dnf >/dev/null 2>&1; then
  echo -e "${GREEN}PASS (skipped): a real dnf is installed on this host; cannot simulate its absence.${NC}"
else
  cat << EOF > "$TEST_ENV_DIR/degrade_config.conf"
medium|DNF Clean|$OUTSIDE_DIR|Mock DNF cache|0||action:dnf_clean
EOF
  if run_test_case "Cross-Distro Degradation" 0 "degrade.log" --config "$TEST_ENV_DIR/degrade_config.conf" --clean --force --risk medium; then
    if grep -qi "not available on this platform" "$TEST_ENV_DIR/degrade.log" && \
       ! grep -q "command not found" "$TEST_ENV_DIR/degrade.log" && \
       ! grep -q "Mock dnf called" "$TEST_ENV_DIR/degrade.log"; then
      echo -e "${GREEN}PASS: dnf action skipped cleanly when dnf is absent (non-fatal, no command-not-found).${NC}"
    else
      echo -e "${RED}FAIL: dnf action did not degrade safely when dnf is absent.${NC}"
      cat "$TEST_ENV_DIR/degrade.log"
      exit 1
    fi
  else
    exit 1
  fi
fi

# Parallel absent-zypper degradation for action:zypper_clean.
setup_mock_env
rm -f "$TEST_ENV_DIR/bin/zypper"
echo -e "\n${BOLD}Test Case: Zypper Safe Degradation${NC}"
if command -v zypper >/dev/null 2>&1; then
  echo -e "${GREEN}PASS (skipped): a real zypper is installed on this host; cannot simulate its absence.${NC}"
else
  cat << EOF > "$TEST_ENV_DIR/zypper_degrade.conf"
medium|Zypper Clean|$OUTSIDE_DIR|Mock Zypper cache|0||action:zypper_clean
EOF
  if run_test_case "Zypper Degradation" 0 "zypper_degrade.log" --config "$TEST_ENV_DIR/zypper_degrade.conf" --clean --force --risk medium; then
    if grep -qi "not available on this platform" "$TEST_ENV_DIR/zypper_degrade.log" && \
       ! grep -q "command not found" "$TEST_ENV_DIR/zypper_degrade.log" && \
       ! grep -q "Mock zypper called" "$TEST_ENV_DIR/zypper_degrade.log"; then
      echo -e "${GREEN}PASS: zypper action skipped cleanly when zypper is absent (non-fatal, no command-not-found).${NC}"
    else
      echo -e "${RED}FAIL: zypper action did not degrade safely when zypper is absent.${NC}"
      cat "$TEST_ENV_DIR/zypper_degrade.log"
      exit 1
    fi
  else
    exit 1
  fi
fi

# Parallel absent-apk degradation for action:apk_clean.
setup_mock_env
rm -f "$TEST_ENV_DIR/bin/apk"
echo -e "\n${BOLD}Test Case: Apk Safe Degradation${NC}"
if command -v apk >/dev/null 2>&1; then
  echo -e "${GREEN}PASS (skipped): a real apk is installed on this host; cannot simulate its absence.${NC}"
else
  cat << EOF > "$TEST_ENV_DIR/apk_degrade.conf"
medium|APK Clean|$OUTSIDE_DIR|Mock APK cache|0||action:apk_clean
EOF
  if run_test_case "Apk Degradation" 0 "apk_degrade.log" --config "$TEST_ENV_DIR/apk_degrade.conf" --clean --force --risk medium; then
    if grep -qi "not available on this platform" "$TEST_ENV_DIR/apk_degrade.log" && \
       ! grep -q "command not found" "$TEST_ENV_DIR/apk_degrade.log" && \
       ! grep -q "Mock apk called" "$TEST_ENV_DIR/apk_degrade.log"; then
      echo -e "${GREEN}PASS: apk action skipped cleanly when apk is absent (non-fatal, no command-not-found).${NC}"
    else
      echo -e "${RED}FAIL: apk action did not degrade safely when apk is absent.${NC}"
      cat "$TEST_ENV_DIR/apk_degrade.log"
      exit 1
    fi
  else
    exit 1
  fi
fi

# 39. Test Case: action:pacman_clean invokes 'pacman -Sc --noconfirm'
setup_mock_env
cat << EOF > "$TEST_ENV_DIR/pacman_clean_config.conf"
medium|Pacman Purge|$OUTSIDE_DIR|Mock pacman purge|0||action:pacman_clean
EOF
if run_test_case "Pacman Clean Action" 0 "pacman_clean.log" --config "$TEST_ENV_DIR/pacman_clean_config.conf" --clean --force --risk medium; then
  if grep -q "Mock pacman called with: -Sc --noconfirm" "$TEST_ENV_DIR/pacman_clean.log"; then
    echo -e "${GREEN}PASS: action:pacman_clean invoked 'pacman -Sc --noconfirm'.${NC}"
  else
    echo -e "${RED}FAIL: pacman_clean did not invoke the expected command.${NC}"
    cat "$TEST_ENV_DIR/pacman_clean.log"
    exit 1
  fi
else
  exit 1
fi

# 40. Test Case: trash-mode predefined action shows the irreversibility warning
setup_mock_env
trash_action_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
trash_action_prior="$trash_action_qbase/2020-01-01_00-00-00"
trash_action_restore="$MOCK_HOME/.cache/restored_action_prior"
mkdir -p "$trash_action_prior/0_Action_Prior"
echo "prior payload" > "$trash_action_prior/0_Action_Prior/payload"
printf 'full|0_Action_Prior|%s|false|%s|%s\n' \
  "$trash_action_restore" "$(id -u)" "$(id -g)" > "$trash_action_prior/quarantine.meta"
cat << EOF > "$TEST_ENV_DIR/trash_action_config.conf"
medium|Paccache Trash|$OUTSIDE_DIR|Mock paccache under trash|0||action:paccache_keep1
EOF
if MOCK_PACCACHE_PRUNE="$OUTSIDE_DIR/outside.txt" run_test_case "Trash Action Warning" 0 "trash_action.log" --config "$TEST_ENV_DIR/trash_action_config.conf" --trash --force --risk medium; then
  trash_action_session_count=$(find "$trash_action_qbase" -mindepth 1 -maxdepth 1 -type d | wc -l)
  if grep -q "bypass quarantine and run directly (irreversible deletion)" "$TEST_ENV_DIR/trash_action.log" \
     && grep -qxF "Mock paccache called with: -rk1 --cachedir $OUTSIDE_DIR" "$TEST_ENV_DIR/trash_action.log" \
     && grep -q "Total space quarantined: 0 B; permanently reclaimed by actions:" "$TEST_ENV_DIR/trash_action.log" \
     && ! grep -q "permanently reclaimed by actions: 0 B" "$TEST_ENV_DIR/trash_action.log" \
     && [[ "$trash_action_session_count" -eq 1 ]] \
     && [[ -d "$trash_action_prior" ]]; then
    echo -e "${GREEN}PASS: trash-mode predefined action used the mock, warned, reported irreversible bytes, and created no empty session.${NC}"
  else
    echo -e "${RED}FAIL: trash-mode action did not use the mock, warn, or preserve the sole prior session.${NC}"
    cat "$TEST_ENV_DIR/trash_action.log"
    exit 1
  fi
else
  exit 1
fi

if run_test_case "Restore Prior Session After Trash Action" 0 "trash_action_restore.log" --restore latest \
   && grep -qx "prior payload" "$trash_action_restore/payload" \
   && [[ ! -d "$trash_action_prior" ]]; then
  echo -e "${GREEN}PASS: action-only trash run left the prior latest session restorable.${NC}"
else
  echo -e "${RED}FAIL: action-only trash run hid the prior restorable session.${NC}"
  cat "$TEST_ENV_DIR/trash_action_restore.log"
  exit 1
fi

setup_mock_env
mixed_trash_target="$MOCK_HOME/.cache/mixed_trash_target"
mkdir -p "$mixed_trash_target"
echo quarantined > "$mixed_trash_target/payload"
mixed_quarantine_bytes=$(du -sb "$mixed_trash_target" | cut -f1)
mixed_action_bytes=$(du -sb "$OUTSIDE_DIR" | cut -f1)
cat << EOF > "$TEST_ENV_DIR/mixed_trash_action.conf"
medium|Paccache Mixed|$OUTSIDE_DIR|Mock paccache under trash|0||action:paccache_keep1
safe|Mixed Quarantine|$mixed_trash_target|Mock path quarantine|0||
EOF
if MOCK_PACCACHE_PRUNE="$OUTSIDE_DIR/outside.txt" run_test_case "Mixed Trash and Action Summary" 0 "mixed_trash_action.log" \
     --config "$TEST_ENV_DIR/mixed_trash_action.conf" --trash --force --risk medium; then
  mixed_quarantined=$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -name payload -print -quit)
  if [[ ! -e "$mixed_trash_target" && -n "$mixed_quarantined" ]] \
     && grep -q "Total space quarantined:" "$TEST_ENV_DIR/mixed_trash_action.log" \
     && grep -q "; permanently reclaimed by actions:" "$TEST_ENV_DIR/mixed_trash_action.log" \
     && ! grep -q "Total space quarantined: 0 B" "$TEST_ENV_DIR/mixed_trash_action.log" \
     && ! grep -q "permanently reclaimed by actions: 0 B" "$TEST_ENV_DIR/mixed_trash_action.log"; then
    echo -e "${GREEN}PASS: mixed trash/action summary reports both nonzero amounts separately.${NC}"
  else
    echo -e "${RED}FAIL: mixed trash/action summary combined or omitted one amount.${NC}"
    cat "$TEST_ENV_DIR/mixed_trash_action.log"
    exit 1
  fi
else
  exit 1
fi

# The action credits only what left its directory.
mixed_action_bytes=$((mixed_action_bytes - $(du -sb "$OUTSIDE_DIR" | cut -f1)))
if ! run_test_case "Report JSON Mixed Trash Action Bytes" 0 "mixed_report.json" --report --json \
   || ! python3 - "$TEST_ENV_DIR/mixed_report.json" "$mixed_quarantine_bytes" "$mixed_action_bytes" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert (d["quarantined_bytes"], d["permanent_bytes"]) == tuple(map(int, sys.argv[2:])), d
PY
then
  echo -e "${RED}FAIL: saved report lost the mixed quarantine/action byte split.${NC}"
  exit 1
fi

# 41. Test Case: GNU-userland guard (transparent on GNU, refuses on non-GNU)
setup_mock_env
# (a) On this GNU host, a normal --force clean succeeds with no refusal
if run_test_case "GNU Guard Transparent" 0 "gnu_transparent.log" --config "$TEST_ENV_DIR/test_cleaner.conf" --force; then
  if ! grep -q "GNU coreutils are required" "$TEST_ENV_DIR/gnu_transparent.log"; then
    echo -e "${GREEN}PASS: GNU-userland guard is transparent on a GNU host.${NC}"
  else
    echo -e "${RED}FAIL: GNU guard refused on a GNU host.${NC}"
    cat "$TEST_ENV_DIR/gnu_transparent.log"
    exit 1
  fi
else
  exit 1
fi
# (b) Shadow stat with a -c-rejecting stub -> --force must refuse and delete nothing
setup_mock_env
# shellcheck disable=SC2016  # literal $1/$@ are the stub's own positionals
printf '#!/bin/sh\ncase "$1" in -c) exit 1;; esac; exec /usr/bin/stat "$@"\n' > "$TEST_ENV_DIR/bin/stat"
chmod +x "$TEST_ENV_DIR/bin/stat"
if run_test_case "GNU Guard Refuses" 1 "gnu_refuse.log" --config "$TEST_ENV_DIR/test_cleaner.conf" --force; then
  if grep -q "GNU coreutils are required" "$TEST_ENV_DIR/gnu_refuse.log" && \
     [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
    echo -e "${GREEN}PASS: GNU guard refused --force on a non-GNU userland; nothing was deleted.${NC}"
  else
    echo -e "${RED}FAIL: GNU guard did not refuse or deleted files on a non-GNU userland.${NC}"
    cat "$TEST_ENV_DIR/gnu_refuse.log"
    exit 1
  fi
else
  echo -e "${RED}FAIL: non-GNU --force did not exit 1.${NC}"
  exit 1
fi
# (b2) An mv without -T (old BusyBox, BSD) fails the probe: state files are published with mv -T.
setup_mock_env
# shellcheck disable=SC2016  # literal $a/$@ are the stub's own positionals
printf '#!/bin/sh\nfor a in "$@"; do case "$a" in --) break;; -*T*) exit 1;; esac; done; exec /usr/bin/mv "$@"\n' > "$TEST_ENV_DIR/bin/mv"
chmod +x "$TEST_ENV_DIR/bin/mv"
if run_test_case "GNU Guard Refuses mv Without -T" 1 "gnu_refuse_mv.log" --config "$TEST_ENV_DIR/test_cleaner.conf" --force; then
  if grep -q "GNU coreutils are required" "$TEST_ENV_DIR/gnu_refuse_mv.log" && \
     [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
    echo -e "${GREEN}PASS: GNU guard refused --force with an mv lacking -T; nothing was deleted.${NC}"
  else
    echo -e "${RED}FAIL: GNU guard missed an mv without -T or deleted files.${NC}"
    cat "$TEST_ENV_DIR/gnu_refuse_mv.log"
    exit 1
  fi
else
  echo -e "${RED}FAIL: --force with an mv lacking -T did not exit 1.${NC}"
  exit 1
fi
rm -f "$TEST_ENV_DIR/bin/mv"
# (c) Non-GNU userland refuses before a skipped --min-reclaim cleanup can run quarantine retention
setup_mock_env
gnu_skip_qbase="$MOCK_HOME/.cache/linux-cleaner/quarantine"
gnu_skip_old_sess="$gnu_skip_qbase/2020-01-01_00-00-00"
mkdir -p "$gnu_skip_old_sess/0_Old_Target"
printf 'old-quarantined\n' > "$gnu_skip_old_sess/0_Old_Target/old.txt"
printf 'full|0_Old_Target|%s/.cache/old_target|false|%s|%s\n' \
  "$MOCK_HOME" "$(id -u)" "$(id -g)" > "$gnu_skip_old_sess/quarantine.meta"
touch -d "10 days ago" "$gnu_skip_old_sess"
# shellcheck disable=SC2016  # literal $1/$@ are the stub's own positionals
printf '#!/bin/sh\ncase "$1" in -c) exit 1;; esac; exec /usr/bin/stat "$@"\n' > "$TEST_ENV_DIR/bin/stat"
chmod +x "$TEST_ENV_DIR/bin/stat"
if run_test_case "GNU Guard Refuses Before Skipped Cleanup Retention" 1 "gnu_refuse_skip_retention.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --clean --force --min-reclaim 999T --trash-keep-days 0; then
  if grep -q "GNU coreutils are required" "$TEST_ENV_DIR/gnu_refuse_skip_retention.log" && \
     [[ -d "$gnu_skip_old_sess" ]]; then
    echo -e "${GREEN}PASS: GNU guard refused --min-reclaim skip before retention on a non-GNU userland; quarantine session was preserved.${NC}"
  else
    echo -e "${RED}FAIL: GNU guard did not refuse or purged quarantine session on a non-GNU userland.${NC}"
    cat "$TEST_ENV_DIR/gnu_refuse_skip_retention.log"
    exit 1
  fi
else
  echo -e "${RED}FAIL: non-GNU skipped cleanup with retention did not exit 1.${NC}"
  exit 1
fi
# (d) An unwritable temporary directory still refuses, but names TMPDIR instead of a non-GNU userland.
setup_mock_env
if TMPDIR="$TEST_ENV_DIR/gnu_missing_tmpdir" run_test_case "GNU Guard Refuses Without A Writable Temporary Directory" 1 \
     "gnu_refuse_tmpdir.log" --config "$TEST_ENV_DIR/test_cleaner.conf" --clean --force; then
  if grep -q "cannot create a temporary directory for the GNU userland check; set TMPDIR to a writable directory" \
       "$TEST_ENV_DIR/gnu_refuse_tmpdir.log" && \
     ! grep -q "GNU coreutils are required" "$TEST_ENV_DIR/gnu_refuse_tmpdir.log" && \
     [[ -f "$MOCK_HOME/.npm/_cacache/cache1.txt" ]]; then
    echo -e "${GREEN}PASS: GNU guard refused --force without a writable TMPDIR, named the temporary directory, and deleted nothing.${NC}"
  else
    echo -e "${RED}FAIL: GNU guard misreported an unwritable TMPDIR as a non-GNU userland or deleted files.${NC}"
    cat "$TEST_ENV_DIR/gnu_refuse_tmpdir.log"
    exit 1
  fi
else
  echo -e "${RED}FAIL: --force without a writable TMPDIR did not exit 1.${NC}"
  exit 1
fi

# 42. Test Case: action_required_binary maps each action to the binary its arm invokes
setup_mock_env
arb_fn=$(awk '/^action_required_binary\(\) \{/,/^\}/' "$CLEANER_SH")
arb_script="$TEST_ENV_DIR/arb_probe.sh"
# shellcheck disable=SC2016  # literal $1 is intentional: the probe script's own positional
{ echo "$arb_fn"; echo 'action_required_binary "$1"'; } > "$arb_script"
arb() { bash "$arb_script" "$1"; }
echo -e "\n${BOLD}Test Case: Action Required Binary Mapping${NC}"
arb_ok=true
[[ "$(arb action:paccache_keep1)" == "paccache" ]] || arb_ok=false
[[ "$(arb action:paccache_keep3)" == "paccache" ]] || arb_ok=false
[[ "$(arb action:pacman_clean)" == "pacman" ]] || arb_ok=false
[[ "$(arb action:apt_clean)" == "apt-get" ]] || arb_ok=false
[[ "$(arb action:dnf_clean)" == "dnf" ]] || arb_ok=false
[[ "$(arb action:zypper_clean)" == "zypper" ]] || arb_ok=false
[[ "$(arb action:apk_clean)" == "apk" ]] || arb_ok=false
[[ "$(arb action:uv_cache_prune)" == "uv" ]] || arb_ok=false
[[ "$(arb action:pnpm_store_prune)" == "pnpm" ]] || arb_ok=false
[[ "$(arb action:hf_cache_prune)" == "hf" ]] || arb_ok=false
[[ "$(arb action:nix_store_gc)" == "nix-store" ]] || arb_ok=false
[[ "$(arb action:flatpak_unused)" == "flatpak" ]] || arb_ok=false
[[ -z "$(arb action:trash_expire)" ]] || arb_ok=false
[[ -z "$(arb action:bogus)" ]] || arb_ok=false
if [[ "$arb_ok" == true ]]; then
  echo -e "${GREEN}PASS: paccache actions require 'paccache' (not 'pacman'); apt/dnf/zypper/apk map to their real binaries.${NC}"
else
  echo -e "${RED}FAIL: action_required_binary returned an unexpected binary.${NC}"
  exit 1
fi

# 43. Test Case: opt-in log refuses a symlinked leaf that escapes $HOME
setup_mock_env
ext_target="$OUTSIDE_DIR/exfil.log"
ln -s "$ext_target" "$MOCK_HOME/planted.log"   # the log leaf is a symlink pointing outside HOME
cat << EOF > "$TEST_ENV_DIR/log_symlink_config.conf"
safe|NPM Cache|\$HOME/.npm/_cacache|Mock NPM cache|0||
EOF
if run_test_case "Log Symlink Leaf Refused" 0 "log_symlink.log" --config "$TEST_ENV_DIR/log_symlink_config.conf" --force --log "$MOCK_HOME/planted.log"; then
  if grep -qi "Refusing to write log outside" "$TEST_ENV_DIR/log_symlink.log" && [[ ! -f "$ext_target" ]]; then
    echo -e "${GREEN}PASS: opt-in log refused a symlinked leaf escaping HOME; nothing written outside HOME.${NC}"
  else
    echo -e "${RED}FAIL: opt-in log followed a symlinked leaf outside HOME.${NC}"
    cat "$TEST_ENV_DIR/log_symlink.log"
    exit 1
  fi
else
  exit 1
fi

# 44. Test Case: $HOME/$USER expand only as whole tokens (no substring over-expansion)
setup_mock_env
cat << EOF > "$TEST_ENV_DIR/token_expand.conf"
safe|Prefixed HOME Token|\$HOMEDATA/x|Must stay literal, not \$HOME-expanded|0||
safe|Real HOME Target|\$HOME/.cache/aurman|Real target that must still expand|0||
EOF
if run_test_case "Whole-Token HOME/USER Expansion" 0 "token_expand.log" --debug --config "$TEST_ENV_DIR/token_expand.conf" --dry-run; then
  # The prefixed token must be left literal ('$HOMEDATA' present verbatim) and
  # must NOT be over-expanded to <mock_home>DATA.
  # shellcheck disable=SC2016  # literal $HOMEDATA is intentional; it must NOT expand
  if grep -qF '$HOMEDATA' "$TEST_ENV_DIR/token_expand.log" \
     && ! grep -qF "${MOCK_HOME}DATA" "$TEST_ENV_DIR/token_expand.log"; then
    echo -e "${GREEN}PASS: \$HOMEDATA left literal; only whole \$HOME/\$USER tokens expand.${NC}"
  else
    echo -e "${RED}FAIL: \$HOME substring was over-expanded inside \$HOMEDATA.${NC}"
    cat "$TEST_ENV_DIR/token_expand.log"
    exit 1
  fi
else
  exit 1
fi

# 44b. Test Case: XDG base-directory placeholders ($XDG_CACHE_HOME, $XDG_CONFIG_HOME,
# $XDG_DATA_HOME, $XDG_STATE_HOME) expand as whole tokens when absolute, fall back
# to spec defaults when unset or relative, and leave longer token names literal.
# The dry-run JSON reports each target's expanded, canonical path.
xdg_target_path() {
  python3 -c 'import json, sys
d = json.load(open(sys.argv[1]))
print([t["path"] for t in d["targets"] if t["name"] == sys.argv[2]][0])' "$1" "$2"
}
setup_mock_env
mkdir -p "$TEST_ENV_DIR/xdg_cache_dir/xdg_probe"
printf 'probe\n' > "$TEST_ENV_DIR/xdg_cache_dir/xdg_probe/f.txt"
cat << 'XDGCONF' > "$TEST_ENV_DIR/xdg_probe.conf"
safe|XDG Probe|$XDG_CACHE_HOME/xdg_probe|xdg placeholder|0||
safe|XDG Longer|$HOME/$XDG_CACHE_HOMEX/zz|longer token stays literal|0||
XDGCONF
xdg_def_expected="$(realpath -m "$MOCK_HOME/.cache/xdg_probe")"
for xdg_case in absolute unset relative; do
  echo -e "\n${BOLD}Test Case: XDG Cache Placeholder ($xdg_case)${NC}"
  xdg_log="$TEST_ENV_DIR/xdg_${xdg_case}.json"
  xdg_ec=0
  case "$xdg_case" in
    absolute)
      xdg_expected="$(realpath -m "$TEST_ENV_DIR/xdg_cache_dir/xdg_probe")"
      XDG_CACHE_HOME="$TEST_ENV_DIR/xdg_cache_dir" PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
        "$CLEANER_SH" --config "$TEST_ENV_DIR/xdg_probe.conf" --dry-run --json \
        < /dev/null > "$xdg_log" 2>&1 || xdg_ec=$?
      ;;
    unset)
      xdg_expected="$xdg_def_expected"
      env -u XDG_CACHE_HOME PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
        "$CLEANER_SH" --config "$TEST_ENV_DIR/xdg_probe.conf" --dry-run --json \
        < /dev/null > "$xdg_log" 2>&1 || xdg_ec=$?
      ;;
    relative)
      xdg_expected="$xdg_def_expected"
      XDG_CACHE_HOME=rel PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
        "$CLEANER_SH" --config "$TEST_ENV_DIR/xdg_probe.conf" --dry-run --json \
        < /dev/null > "$xdg_log" 2>&1 || xdg_ec=$?
      ;;
  esac
  # shellcheck disable=SC2016  # the literal $XDG_CACHE_HOMEX must not expand
  if [[ $xdg_ec -eq 0 ]] \
     && [[ "$(xdg_target_path "$xdg_log" "XDG Probe")" == "$xdg_expected" ]] \
     && [[ "$(xdg_target_path "$xdg_log" "XDG Longer")" == *'/$XDG_CACHE_HOMEX/zz' ]]; then
    echo -e "${GREEN}PASS: \$XDG_CACHE_HOME ($xdg_case) resolved to '$xdg_expected' and \$XDG_CACHE_HOMEX stayed literal.${NC}"
  else
    echo -e "${RED}FAIL: \$XDG_CACHE_HOME ($xdg_case) did not resolve to '$xdg_expected' (ec=$xdg_ec).${NC}"
    cat "$xdg_log"
    exit 1
  fi
done

# 44c. Test Case: mixed placeholders expand while unknown tokens stay literal.
setup_mock_env
mixed_expected="$MOCK_HOME/mixed-cache/\$NOTAVAR"
mkdir -p "$mixed_expected"
cat << EOF > "$TEST_ENV_DIR/mixed_tokens.conf"
safe|Mixed Tokens|\$HOME\$XDG_CACHE_HOME/\$NOTAVAR|Mixed placeholders|0||
EOF
if XDG_CACHE_HOME=/mixed-cache run_test_case "Mixed Placeholder Expansion" 0 "mixed_tokens.json" \
     --config "$TEST_ENV_DIR/mixed_tokens.conf" --dry-run --json; then
  if [[ "$(xdg_target_path "$TEST_ENV_DIR/mixed_tokens.json" "Mixed Tokens")" == "$mixed_expected" ]]; then
    echo -e "${GREEN}PASS: \$HOME and \$XDG_CACHE_HOME expanded exactly; \$NOTAVAR stayed literal.${NC}"
  else
    echo -e "${RED}FAIL: mixed placeholders did not expand to '$mixed_expected'.${NC}"
    cat "$TEST_ENV_DIR/mixed_tokens.json"
    exit 1
  fi
else
  exit 1
fi

# 44d. Test Case: trim_to, the fork-free trim on the wildcard and list-targets hot paths.
echo -e "\n${BOLD}Test Case: trim_to Helper${NC}"
if (
  eval "$(sed -n '/^trim_to() {/,/^}/p' "$CLEANER_SH")"
  result=unchanged
  trim_to result $' \t inner  spaces \t '
  [[ "$result" == 'inner  spaces' ]] || exit 1
  trim_to result $' \t\n '
  [[ -z "$result" ]] || exit 1
  trim_to result ''
  [[ -z "$result" ]]
); then
  echo -e "${GREEN}PASS: trim_to trims surrounding whitespace, keeps inner spaces, and handles empty input.${NC}"
else
  echo -e "${RED}FAIL: trim_to did not trim like trim.${NC}"
  exit 1
fi

# 45. Test Case: --interactive per-target confirmation (y cleans, n skips)
setup_mock_env
cat << EOF > "$TEST_ENV_DIR/interactive.conf"
safe|Interactive Clean|\$HOME/.npm/_cacache|First target: answer yes|0||
safe|Interactive Skip|\$HOME/.cache/aurman|Second target: answer no|0||
EOF
echo -e "\n${BOLD}Test Case: Interactive Per-Target Confirmation${NC}"
inter_log="$TEST_ENV_DIR/interactive.log"
inter_ec=0
# Feed 'y' to the first per-target prompt and 'n' to the second (stdin, not /dev/null).
printf 'y\nn\n' | PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/interactive.conf" --interactive > "$inter_log" 2>&1 || inter_ec=$?
if [[ $inter_ec -eq 0 ]] \
   && [[ ! -e "$MOCK_HOME/.npm/_cacache" ]] \
   && [[ -f "$MOCK_HOME/.cache/aurman/pkg1.tar.zst" ]] \
   && grep -qi "Skipping" "$inter_log" \
   && grep -q '^Result: cleaned=1 skipped=1 failed=0 ' "$inter_log"; then
  echo -e "${GREEN}PASS: --interactive cleaned the y-confirmed target and counted the n-declined one once as skipped.${NC}"
else
  echo -e "${RED}FAIL: --interactive per-target confirmation did not behave as expected (ec=$inter_ec).${NC}"
  cat "$inter_log"
  exit 1
fi

# 46. Test Case: restore tolerates a failing sudo chown (does not abort mid-loop)
setup_mock_env
qroot="$MOCK_HOME/.cache/linux-cleaner/quarantine"
qsession="$qroot/2020-01-01_00-00-00"
mkdir -p "$qsession"
echo "restored payload" > "$qsession/0_RootOwned"
# Record a full item as sudo-owned uid/gid 0; under the mock sudo, 'chown 0:0'
# fails with EPERM (running as a normal user), exercising the chown-failure path.
printf 'full|0_RootOwned|%s/.cache/restored_root|true|0|0\n' "$MOCK_HOME" > "$qsession/quarantine.meta"
if run_test_case "Restore Tolerates Chown Failure" 0 "restore_chown.log" --restore 2020-01-01_00-00-00; then
  if [[ -f "$MOCK_HOME/.cache/restored_root" ]]; then
    echo -e "${GREEN}PASS: restore completed despite a failing sudo chown; file was restored.${NC}"
  else
    echo -e "${RED}FAIL: restore did not place the file (chown-failure path aborted the restore).${NC}"
    cat "$TEST_ENV_DIR/restore_chown.log"
    exit 1
  fi
else
  exit 1
fi

# 47. Test Case: an unset USER/HOME cannot collapse a target path to CWD
setup_mock_env
echo -e "\n${BOLD}Test Case: Unset USER/HOME Robustness${NC}"
robust_conf="$TEST_ENV_DIR/robust.conf"
# A non-existent target so the resolved path is printed verbatim ("...does not
# exist."), letting us assert it stayed under HOME instead of collapsing to CWD.
# shellcheck disable=SC2016  # literal $HOME is intentional: the cleaner expands it, not the shell
printf 'safe|Robust Probe|$HOME/.cache/robust_probe_xyz|USER-unset resolution guard|0||\n' > "$robust_conf"
# (a) USER unset: expand_path_safe must not abort on an unbound $USER deref and
#     silently return "" (which canonicalize_physical would turn into $PWD).
robust_log="$TEST_ENV_DIR/robust_user.log"
robust_ec=0
env -u USER HOME="$MOCK_HOME" XDG_CONFIG_HOME="$TEST_ENV_DIR/nope" PATH="$TEST_ENV_DIR/bin:$PATH" \
  "$CLEANER_SH" --config "$robust_conf" --debug --dry-run < /dev/null > "$robust_log" 2>&1 || robust_ec=$?
if [[ $robust_ec -eq 0 ]] \
   && ! grep -qi "unbound variable" "$robust_log" \
   && grep -q "$MOCK_HOME/.cache/robust_probe_xyz" "$robust_log"; then
  echo -e "${GREEN}PASS: unset USER kept the target under HOME (no CWD collapse).${NC}"
else
  echo -e "${RED}FAIL: unset USER broke path resolution (ec=$robust_ec).${NC}"
  cat "$robust_log"
  exit 1
fi
# (b) HOME unset: HOME is the safety boundary, so the tool must refuse to run with
#     a clear error and a non-zero exit rather than crash cryptically.
home_log="$TEST_ENV_DIR/robust_home.log"
home_ec=0
env -u HOME PATH="$TEST_ENV_DIR/bin:$PATH" \
  "$CLEANER_SH" --config "$robust_conf" --dry-run < /dev/null > "$home_log" 2>&1 || home_ec=$?
if [[ $home_ec -ne 0 ]] && grep -qi "HOME is not set" "$home_log"; then
  echo -e "${GREEN}PASS: unset HOME is refused with a clear error and non-zero exit.${NC}"
else
  echo -e "${RED}FAIL: unset HOME was not refused cleanly (ec=$home_ec).${NC}"
  cat "$home_log"
  exit 1
fi
# (b2) Relative HOME: must be rejected cleanly before target or
#      XDG user-file resolution.
home_probe_dir="$TEST_ENV_DIR/home_boundary_probe"
rm -rf "$home_probe_dir"
mkdir -p "$home_probe_dir/relhome/.cache/x"
printf 'keep\n' > "$home_probe_dir/relhome/.cache/x/f"
home_probe_conf="$home_probe_dir/probe.conf"
# shellcheck disable=SC2016  # literal $HOME is intentional: the cleaner expands it, not the shell
printf 'safe|Home Probe|$HOME/.cache/x|d|0||\n' > "$home_probe_conf"
home_boundary_ok=true
for home_case_val in "relhome" "." "./relhome"; do
  for home_case_flag in "--dry-run" "--clean --force" "--doctor" "--init-config" "--init-env"; do
    home_case_log="$TEST_ENV_DIR/robust_home_invalid.log"
    home_case_ec=0
    if [[ "$home_case_flag" == "--init-env" ]]; then
      (
        cd "$home_probe_dir" || exit 99
        env -u XDG_CONFIG_HOME HOME="$home_case_val" PATH="$TEST_ENV_DIR/bin:$PATH" \
          "$CLEANER_SH" --init-env < /dev/null > "$home_case_log" 2>&1
      ) || home_case_ec=$?
    elif [[ "$home_case_flag" == "--init-config" ]]; then
      (
        cd "$home_probe_dir" || exit 99
        env -u XDG_CONFIG_HOME HOME="$home_case_val" PATH="$TEST_ENV_DIR/bin:$PATH" \
          "$CLEANER_SH" --init-config -c "$home_probe_conf" < /dev/null > "$home_case_log" 2>&1
      ) || home_case_ec=$?
    else
      read -r -a home_case_args <<< "$home_case_flag"
      (
        cd "$home_probe_dir" || exit 99
        env -u XDG_CONFIG_HOME HOME="$home_case_val" PATH="$TEST_ENV_DIR/bin:$PATH" \
          "$CLEANER_SH" --config "$home_probe_conf" "${home_case_args[@]}" < /dev/null > "$home_case_log" 2>&1
      ) || home_case_ec=$?
    fi
    if [[ $home_case_ec -ne 1 ]] || ! grep -qi "HOME must be an absolute path" "$home_case_log"; then
      echo -e "${RED}FAIL: invalid HOME boundary not rejected (ec=$home_case_ec, flags='$home_case_flag').${NC}"
      cat "$home_case_log"
      home_boundary_ok=false
      break 2
    fi
  done
done
if [[ "$home_boundary_ok" != true ]] \
   || [[ ! -f "$home_probe_dir/relhome/.cache/x/f" ]] \
   || [[ -e "$home_probe_dir/relhome/.config" ]] \
   || [[ -e "$home_probe_dir/.config" ]]; then
  echo -e "${RED}FAIL: relative HOME regression guard failed or touched $PWD paths.${NC}"
  rm -rf "$home_probe_dir"
  exit 1
fi
rm -rf "$home_probe_dir"
echo -e "${GREEN}PASS: relative HOME boundaries are refused with exit 1 across cleanup, doctor, init-config, and init-env.${NC}"

# 48. An attempted move keeps its durable mapping until it can be recovered.
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/qfail_test" "$MOCK_HOME/.cache/qfail_aged/sub" "$MOCK_HOME/.cache/qok_test"
echo "unmovable" > "$MOCK_HOME/.cache/qfail_test/data.txt"
echo "unmovable aged" > "$MOCK_HOME/.cache/qfail_aged/sub/data.txt"
touch -d "10 days ago" "$MOCK_HOME/.cache/qfail_aged/sub/data.txt"
echo "movable" > "$MOCK_HOME/.cache/qok_test/data.txt"
cat << 'EOF' > "$TEST_ENV_DIR/qfail.conf"
safe|Qfail Target|$HOME/.cache/qfail_test|Target whose quarantine move fails|0||
safe|Qfail Aged|$HOME/.cache/qfail_aged|Aged target whose quarantine move fails|5||
safe|Qok Target|$HOME/.cache/qok_test|Target that quarantines cleanly|0||
EOF
# Stub python3 and mv --no-copy payload moves so only qfail_test and qfail_aged fail; every other call passes through.
cat << 'EOF' > "$TEST_ENV_DIR/bin/python3"
#!/usr/bin/env bash
if [[ "$*" == *"# payload-move-noreplace"* ]]; then
  case "${@: -2:1}" in
    *qfail_test*|*qfail_aged*) exit 1 ;;
  esac
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
EOF
cat << 'EOF' > "$TEST_ENV_DIR/bin/mv"
#!/usr/bin/env bash
if [[ "$*" == *"--no-copy"* ]]; then
  case "${@: -2:1}" in
    *qfail_test*|*qfail_aged*)
      echo "mv: cannot move '${@: -2:1}' to '${!#}': Permission denied" >&2
      exit 1
      ;;
  esac
fi
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
exec "$real_mv" "$@"
EOF
chmod +x "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
# Exit 1: a failed move is a failed operation (cleaner.1 EXIT STATUS contract).
if run_test_case "Failed Quarantine Move Keeps Pending Mapping" 1 "qfail.log" \
     --config "$TEST_ENV_DIR/qfail.conf" --trash --force; then
  rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
  qmeta=$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -name quarantine.meta -print -quit 2>/dev/null)
  if [[ -f "$qmeta" ]] \
     && grep -q "^pending-full|.*qfail_test|" "$qmeta" \
     && grep -q "^pending-aged|.*qfail_aged|" "$qmeta" \
     && grep -q "^full|.*qok_test|" "$qmeta" \
     && [[ -f "$MOCK_HOME/.cache/qfail_test/data.txt" ]] \
     && [[ -f "$MOCK_HOME/.cache/qfail_aged/sub/data.txt" ]]; then
    echo -e "${GREEN}PASS: the failed full and aged moves kept their pending records and the files stayed in place.${NC}"
  else
    echo -e "${RED}FAIL: a failed quarantine move lost its pending mapping.${NC}"
    cat "$qmeta" 2>/dev/null
    cat "$TEST_ENV_DIR/qfail.log"
    exit 1
  fi
  if run_test_case "Restore After a Failed Quarantine Move" 1 "qfail_restore.log" --restore latest; then
    if grep -qx movable "$MOCK_HOME/.cache/qok_test/data.txt" \
       && grep -qx unmovable "$MOCK_HOME/.cache/qfail_test/data.txt" \
       && grep -qx 'unmovable aged' "$MOCK_HOME/.cache/qfail_aged/sub/data.txt" \
       && [[ $(grep -c '^pending-' "$qmeta") == 2 ]] && ! grep -q 'qok_test' "$qmeta" \
       && grep -q 'manual inspection' "$TEST_ENV_DIR/qfail_restore.log"; then
      echo -e "${GREEN}PASS: restore returned the completed sibling and retained both pending mappings.${NC}"
    else
      echo -e "${RED}FAIL: restore did not return the quarantined file.${NC}"
      cat "$TEST_ENV_DIR/qfail_restore.log"
      exit 1
    fi
  else
    exit 1
  fi
else
  rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
  exit 1
fi

# A cross-filesystem mv that fails mid-copy leaves a partial tree in the
# session. Both the source and the staged copy must remain under a pending row.
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/partial_q_src/nested"
printf 'keep-me\n' > "$MOCK_HOME/.cache/partial_q_src/keep.txt"
printf 'also-keep\n' > "$MOCK_HOME/.cache/partial_q_src/nested/other.txt"
cat << 'EOF' > "$TEST_ENV_DIR/partial_q.conf"
safe|Partial Target|$HOME/.cache/partial_q_src|Whole target whose quarantine copy stops mid-way|0||
EOF
# Stub python3 payload move so only this target leaves a partial copy and fails.
# Every other call passes through to the real python3. The stub sits first on PATH.
cat << 'EOF' > "$TEST_ENV_DIR/bin/python3"
#!/usr/bin/env bash
src="${@: -2:1}" dest="${!#}"
if [[ "$*" == *"# payload-move-noreplace"* && "$dest" == *"/.cache/linux-cleaner/quarantine/"*/* ]]; then
  case "$src" in
    */.cache/partial_q_src)
      mkdir -p -- "$dest"
      cp -- "$src/keep.txt" "$dest/keep.txt"
      exit 3
      ;;
  esac
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
EOF
cat << 'EOF' > "$TEST_ENV_DIR/bin/mv"
#!/usr/bin/env bash
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == */.cache/partial_q_src && "${!#}" == *"/.cache/linux-cleaner/quarantine/"*/* ]]; then
  echo "mv: cannot move '${@: -2:1}' to '${!#}': Invalid cross-device link" >&2
  exit 1
fi
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
exec "$real_mv" "$@"
EOF
chmod +x "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
partial_q_ok=true
if ! run_test_case "Partial Quarantine Copy Preserved" 1 "partial_q.log" \
     --config "$TEST_ENV_DIR/partial_q.conf" --clean --force --trash; then
  partial_q_ok=false
fi
rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
partial_src="$MOCK_HOME/.cache/partial_q_src"
partial_base="$MOCK_HOME/.cache/linux-cleaner/quarantine"
partial_session=""
partial_left=""
partial_meta_hit=""
if [[ -d "$partial_base" ]]; then
  partial_session=$(find "$partial_base" -mindepth 1 -maxdepth 1 -type d -print -quit)
fi
if [[ -n "$partial_session" ]]; then
  partial_left=$(find "$partial_session" -mindepth 1 -maxdepth 1 ! -name quarantine.meta -print -quit)
  if [[ -f "$partial_session/quarantine.meta" ]]; then
    partial_meta_hit=$(grep -F 'partial_q_src' "$partial_session/quarantine.meta" || true)
  fi
fi
if [[ "$partial_q_ok" == true ]] \
   && [[ -d "$partial_src" && -f "$partial_src/keep.txt" && -f "$partial_src/nested/other.txt" ]] \
   && grep -qx 'keep-me' "$partial_src/keep.txt" \
   && grep -qx 'also-keep' "$partial_src/nested/other.txt" \
   && [[ "$partial_meta_hit" == pending-full\|* ]] && grep -qx keep-me "$partial_left/keep.txt"; then
  echo -e "${GREEN}PASS: a failed whole-target quarantine move preserved both copies and their mapping.${NC}"
else
  echo -e "${RED}FAIL: partial quarantine copy, source, or mapping was lost.${NC}"
  echo "session=${partial_session:-<none>} leftover=${partial_left:-<none>} meta=${partial_meta_hit:-<none>}"
  find "$partial_src" -print 2>/dev/null || true
  if [[ -n "$partial_session" ]]; then
    find "$partial_session" -print
    if [[ -f "$partial_session/quarantine.meta" ]]; then
      cat "$partial_session/quarantine.meta"
    fi
  fi
  cat "$TEST_ENV_DIR/partial_q.log"
  exit 1
fi

# GNU mv copies the whole tree, then removes the source. When that removal fails
# part-way, the session copy is the only copy of what was already removed, so it
# must be kept (with a warning), never deleted.
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/lost_q_src"
printf 'only-copy\n' > "$MOCK_HOME/.cache/lost_q_src/gone.txt"
printf 'still-here\n' > "$MOCK_HOME/.cache/lost_q_src/stays.txt"
printf 'safe|Lost Target|%s/.cache/lost_q_src|Whole target whose source removal fails part-way|0||\n' "$MOCK_HOME" > "$TEST_ENV_DIR/lost_q.conf"
cat << 'LOST_PY' > "$TEST_ENV_DIR/bin/python3"
#!/usr/bin/env bash
src="${@: -2:1}" dest="${!#}"
if [[ "$*" == *"# payload-move-noreplace"* && "$dest" == *"/.cache/linux-cleaner/quarantine/"*/* ]]; then
  case "$src" in
    */.cache/lost_q_src)
      cp -a -- "$src" "$dest"
      rm -f -- "$src/gone.txt"
      exit 3
      ;;
  esac
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
LOST_PY
cat << 'LOST_MV' > "$TEST_ENV_DIR/bin/mv"
#!/usr/bin/env bash
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == */.cache/lost_q_src && "${!#}" == *"/.cache/linux-cleaner/quarantine/"*/* ]]; then
  echo "mv: cannot move '${@: -2:1}' to '${!#}': Invalid cross-device link" >&2
  exit 1
fi
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
exec "$real_mv" "$@"
LOST_MV
chmod +x "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
lost_q_ok=true
run_test_case "Partial Quarantine Copy Kept When Source Lost Files" 1 "lost_q.log" \
  --config "$TEST_ENV_DIR/lost_q.conf" --clean --force --trash || lost_q_ok=false
rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
lost_q_copy=$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -name gone.txt -print -quit 2>/dev/null || true)
if [[ "$lost_q_ok" == true && -n "$lost_q_copy" ]] \
   && grep -qx 'only-copy' "$lost_q_copy" \
   && grep -qF "kept partial quarantine copy" "$TEST_ENV_DIR/lost_q.log" \
   && [[ -f "$MOCK_HOME/.cache/lost_q_src/stays.txt" ]]; then
  echo -e "${GREEN}PASS: a failed move whose source already lost files keeps the session copy.${NC}"
else
  echo -e "${RED}FAIL: a failed move deleted the only copy of files already removed from the source.${NC}"
  cat "$TEST_ENV_DIR/lost_q.log" 2>/dev/null || true
  exit 1
fi

# In an aged (file-by-file) quarantine move, a cross-filesystem mv that fails
# mid-copy leaves a truncated file in the recorded staging directory while the
# source is intact. A pending aged row must preserve the entire staging tree.
setup_mock_env
aged_partial_src="$MOCK_HOME/.cache/aged_partial_src"
mkdir -p "$aged_partial_src/nested"
printf 'good-old-content\n' > "$aged_partial_src/good.txt"
printf 'full-intact-content\n' > "$aged_partial_src/nested/partial.txt"
touch -d '10 days ago' "$aged_partial_src/good.txt" "$aged_partial_src/nested/partial.txt"
cat << 'EOF' > "$TEST_ENV_DIR/aged_partial_q.conf"
safe|Aged Partial Target|$HOME/.cache/aged_partial_src|Aged target whose file mv fails mid-copy|7||
EOF
cat << 'AGED_PARTIAL_PY' > "$TEST_ENV_DIR/bin/python3"
#!/usr/bin/env bash
src="${@: -2:1}" dest="${!#}"
if [[ "$*" == *"# payload-move-noreplace"* && "$dest" == *"/.cache/linux-cleaner/quarantine/"*/* ]]; then
  case "$src" in
    */.cache/aged_partial_src/nested/partial.txt)
      printf 'full' > "$dest"
      exit 3
      ;;
  esac
fi
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
exec "$real_py" "$@"
AGED_PARTIAL_PY
cat << 'AGED_PARTIAL_MV' > "$TEST_ENV_DIR/bin/mv"
#!/usr/bin/env bash
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == */.cache/aged_partial_src/nested/partial.txt && "${!#}" == *"/.cache/linux-cleaner/quarantine/"*/* ]]; then
  echo "mv: cannot move '${@: -2:1}' to '${!#}': Invalid cross-device link" >&2
  exit 1
fi
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
exec "$real_mv" "$@"
AGED_PARTIAL_MV
chmod +x "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
aged_partial_ok=true
if ! run_test_case "Aged Quarantine Keeps Partial Copy" 1 "aged_partial_q.log" \
     --config "$TEST_ENV_DIR/aged_partial_q.conf" --clean --force --trash; then
  aged_partial_ok=false
fi
rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
aged_partial_base="$MOCK_HOME/.cache/linux-cleaner/quarantine"
aged_partial_session=""
aged_partial_left=""
if [[ -d "$aged_partial_base" ]]; then
  aged_partial_session=$(find "$aged_partial_base" -mindepth 1 -maxdepth 1 -type d -print -quit)
fi
if [[ -n "$aged_partial_session" ]]; then
  aged_partial_left=$(find "$aged_partial_session" -name 'partial.txt' -print -quit)
fi
# Find order can leave good.txt on either side of the failed move. Snapshot
# its location before restore and require that exact copy to survive.
aged_good="$aged_partial_src/good.txt"
[[ -e "$aged_good" ]] || aged_good="$aged_partial_session/0_Aged_Partial_Target/good.txt"
if [[ "$aged_partial_ok" != true || -z "$aged_partial_left" ]] \
   || ! grep -q '^pending-aged|' "$aged_partial_session/quarantine.meta" \
   || ! cp "$aged_partial_session/quarantine.meta" "$TEST_ENV_DIR/aged.before" \
   || ! run_test_case "Restore Keeps Ambiguous Aged Target" 1 "aged_partial_restore.log" \
        --restore "${aged_partial_session##*/}" --backup-conflicts \
   || ! cmp -s "$aged_partial_session/quarantine.meta" "$TEST_ENV_DIR/aged.before" \
   || ! grep -qx full "$aged_partial_left" || ! grep -qx good-old-content "$aged_good" \
   || ! grep -qx full-intact-content "$aged_partial_src/nested/partial.txt" \
   || [[ -n $(find "$aged_partial_src" -name '*.pre-restore-*' -print -quit) ]] \
   || ! grep -q 'manual inspection' "$TEST_ENV_DIR/aged_partial_restore.log"; then
  echo "FAIL: ambiguous aged recovery changed a file or lost its mapping."
  exit 1
fi

# An unwritable recovery file must stop the move before the source changes.
setup_mock_env
qmeta_recorded="$MOCK_HOME/.cache/qmeta_recorded"
qmeta_unrecorded="$MOCK_HOME/.cache/qmeta_unrecorded"
mkdir -p "$qmeta_recorded" "$qmeta_unrecorded"
echo "recorded payload" > "$qmeta_recorded/data.txt"
echo "unrecorded payload" > "$qmeta_unrecorded/data.txt"
cat << 'EOF' > "$TEST_ENV_DIR/qmeta_fail.conf"
safe|Recorded Sibling|$HOME/.cache/qmeta_recorded|Target recorded before metadata failure|0||
safe|Unrecorded Empty|$HOME/.cache/qmeta_unrecorded|Empty target whose metadata append fails|0||
EOF
# After the first payload moves, refuse the second append to the same metadata.
cat << 'EOF' > "$TEST_ENV_DIR/bin/python3"
#!/usr/bin/env bash
real_py=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v python3)
"$real_py" "$@" || exit $?
if [[ "$*" == *"# payload-move-noreplace"* && "${@: -2:1}" == */qmeta_recorded ]]; then
  dest="${!#}"
  chmod u-w "${dest%/*}/quarantine.meta"
fi
EOF
cat << 'EOF' > "$TEST_ENV_DIR/bin/mv"
#!/usr/bin/env bash
real_mv=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v mv)
"$real_mv" "$@" || exit $?
if [[ "$*" == *"--no-copy"* && "${@: -2:1}" == */qmeta_recorded ]]; then
  dest="${!#}"
  chmod u-w "${dest%/*}/quarantine.meta"
fi
EOF
chmod +x "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"

qmeta_failure_reported=true
if ! run_test_case "Quarantine Metadata Write Failure" 1 "qmeta_fail.log" \
     --config "$TEST_ENV_DIR/qmeta_fail.conf" --trash --force; then
  qmeta_failure_reported=false
fi
rm -f "$TEST_ENV_DIR/bin/python3" "$TEST_ENV_DIR/bin/mv"
qmeta_file=$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -name quarantine.meta -print -quit 2>/dev/null)
qmeta_session=$(dirname "$qmeta_file")
chmod u+w "$qmeta_file"
cp "$qmeta_file" "$TEST_ENV_DIR/qmeta.before"

qmeta_failure_state=true
if [[ ! -f "$qmeta_file" ]] \
   || ! grep -qF "|$qmeta_recorded|" "$qmeta_file" \
   || grep -qF "|$qmeta_unrecorded|" "$qmeta_file" \
   || [[ -e "$qmeta_session/1_Unrecorded_Empty" ]] \
   || ! grep -qx 'unrecorded payload' "$qmeta_unrecorded/data.txt" \
   || ! grep -q "Failed to move some files" "$TEST_ENV_DIR/qmeta_fail.log"; then
  qmeta_failure_state=false
fi

# Exercise both shell-glob blind spots explicitly: an empty unrecorded target
# and a hidden unrecorded entry as found in a legacy session.
mkdir -- "$qmeta_session/1_Unrecorded_Empty"
cp -- "$qmeta_unrecorded/data.txt" "$qmeta_session/.hidden-unrecorded"
if ! run_test_case "Unrecorded Inventory After Metadata Append Failure" 0 "qmeta_inventory.json" --list-sessions --json \
   || ! python3 - "$TEST_ENV_DIR/qmeta_inventory.json" <<'QMETA_INVENTORY'
import json, sys
sessions = json.load(open(sys.argv[1]))["sessions"]
assert len(sessions) == 1 and sessions[0]["unrecorded_entry_count"] == 2, sessions
assert len(sessions[0]["targets"]) == 1, sessions
QMETA_INVENTORY
then
  exit 1
fi
if ! run_test_case "Unrecorded Inventory Human After Metadata Append Failure" 0 "qmeta_inventory.log" --list-sessions \
   || ! grep -q 'Unrecorded entries: 2' "$TEST_ENV_DIR/qmeta_inventory.log" \
   || ! cmp -s "$TEST_ENV_DIR/qmeta.before" "$qmeta_file" \
   || [[ ! -d "$qmeta_session/1_Unrecorded_Empty" ]] \
   || ! grep -qx 'unrecorded payload' "$qmeta_session/.hidden-unrecorded"; then
  exit 1
fi
qmeta_restore_refused=true
if ! run_test_case "Restore Preserves Unrecorded Quarantine Payload" 1 "qmeta_restore.log" \
     --restore latest; then
  qmeta_restore_refused=false
fi

if [[ "$qmeta_failure_reported" == true && "$qmeta_failure_state" == true \
      && "$qmeta_restore_refused" == true ]] \
   && [[ -f "$qmeta_recorded/data.txt" ]] \
   && grep -qx "recorded payload" "$qmeta_recorded/data.txt" \
   && [[ -d "$qmeta_session/1_Unrecorded_Empty" ]] \
   && [[ -f "$qmeta_session/.hidden-unrecorded" ]] \
   && grep -qx "unrecorded payload" "$qmeta_session/.hidden-unrecorded" \
   && cmp -s "$TEST_ENV_DIR/qmeta.before" "$qmeta_file" \
   && grep -qi "unrecorded quarantine payload" "$TEST_ENV_DIR/qmeta_restore.log" \
   && ! grep -q "Restoration complete" "$TEST_ENV_DIR/qmeta_restore.log"; then
  echo -e "${GREEN}PASS: metadata write failure was reported and unrecorded payload blocked session retirement.${NC}"
else
  echo -e "${RED}FAIL: metadata failure or restore retirement lost its quarantine recovery invariant.${NC}"
  cat "$TEST_ENV_DIR/qmeta_fail.log"
  cat "$TEST_ENV_DIR/qmeta_restore.log"
  exit 1
fi

# Failing the post-restore session verification probe must keep the session and preserve its mtime.
setup_mock_env
echo -e "\n${BOLD}Test Case: Restore Keeps Session When Verification Find Fails${NC}"
vf_sess="$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-03-01_00-00-00"
vf_dst="$MOCK_HOME/.cache/vf_restored"
mkdir -p "$vf_sess/0_Verify_Fail"
printf 'restored payload\n' > "$vf_sess/0_Verify_Fail/data.txt"
printf 'full|0_Verify_Fail|%s|false|%s|%s\n' "$vf_dst" "$(id -u)" "$(id -g)" > "$vf_sess/quarantine.meta"
touch -d '@1700000000' "$vf_sess"
vf_mtime_before=$(stat -c '%Y' "$vf_sess")
vf_real_find=$(command -v find)
mkdir -p "$TEST_ENV_DIR/vf_bin"
cat > "$TEST_ENV_DIR/vf_bin/find" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "$vf_sess" && "\$*" == *"-mindepth 1 -maxdepth 1 ! -name quarantine.meta"*"-print -quit"* ]]; then
  exit 1
fi
exec "$vf_real_find" "\$@"
EOF
chmod +x "$TEST_ENV_DIR/vf_bin/find"
vf_ec=0
PATH="$TEST_ENV_DIR/vf_bin:$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" NO_COLOR=1 \
  "$CLEANER_SH" --restore 2026-03-01_00-00-00 < /dev/null > "$TEST_ENV_DIR/vf_restore.log" 2>&1 || vf_ec=$?
vf_mtime_after=$(stat -c '%Y' "$vf_sess" 2>/dev/null || echo missing)
if [[ "$vf_ec" -ne 1 ]] \
   || ! grep -qF "Error: Unable to verify quarantine session contents. The session and metadata have been kept for recovery at '$vf_sess'." "$TEST_ENV_DIR/vf_restore.log" \
   || grep -q "Restoration complete" "$TEST_ENV_DIR/vf_restore.log" \
   || [[ ! -d "$vf_sess" ]] \
   || [[ ! -f "$vf_sess/quarantine.meta" ]] \
   || [[ "$vf_mtime_after" != "$vf_mtime_before" ]] \
   || ! grep -qx 'restored payload' "$vf_dst/data.txt"; then
  echo -e "${RED}FAIL: failed session verification probe did not keep session and preserve mtime (ec=$vf_ec mtime=$vf_mtime_before->$vf_mtime_after).${NC}"
  cat "$TEST_ENV_DIR/vf_restore.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: failed quarantine session verification probe exits 1, keeps the session, and preserves its mtime.${NC}"

# 49. Test Case: both installers ship the same tree under DESTDIR, and uninstall
# removes what it shipped while preserving the system config. install.sh and the
# Makefile duplicate the layout independently, so nothing else catches them drifting.
setup_mock_env
echo -e "\n${BOLD}Test Case: Installer DESTDIR Smoke Test${NC}"
destroot="$TEST_ENV_DIR/destroot"
if ! DESTDIR="$destroot" PREFIX=/usr sh "$SCRIPT_DIR/install.sh" install \
     > "$TEST_ENV_DIR/install_sh.log" 2>&1; then
  echo -e "${RED}FAIL: install.sh install exited non-zero.${NC}"
  cat "$TEST_ENV_DIR/install_sh.log"
  exit 1
fi
install_ok=true
for asset in "usr/bin/cleaner" \
             "etc/linux-cleaner/cleaner.conf" \
             "usr/share/man/man1/cleaner.1" \
             "usr/share/linux-cleaner/linux-cleaner.env.example" \
             "usr/share/bash-completion/completions/cleaner" \
             "usr/share/zsh/site-functions/_cleaner" \
             "usr/share/fish/vendor_completions.d/cleaner.fish" \
             "usr/share/licenses/linux-cleaner/LICENSE"; do
  if [[ ! -f "$destroot/$asset" ]]; then
    echo -e "${RED}FAIL: install.sh did not ship '$asset'.${NC}"
    install_ok=false
  fi
done
if [[ "$(stat -c '%a' "$destroot/usr/bin/cleaner" 2>/dev/null)" != "755" ]]; then
  echo -e "${RED}FAIL: the installed cleaner binary is not mode 0755.${NC}"
  install_ok=false
fi
if ! cmp -s "$SCRIPT_DIR/examples/linux-cleaner.env.example" "$destroot/usr/share/linux-cleaner/linux-cleaner.env.example" \
   || [[ "$(stat -c '%a' "$destroot/usr/share/linux-cleaner/linux-cleaner.env.example" 2>/dev/null)" != 644 ]]; then
  echo -e "${RED}FAIL: install.sh did not ship the environment template unchanged with mode 0644.${NC}"
  install_ok=false
fi
if ! cmp -s "$SCRIPT_DIR/completions/cleaner.bash" "$destroot/usr/share/bash-completion/completions/cleaner" \
   || [[ "$(stat -c '%a' "$destroot/usr/share/bash-completion/completions/cleaner" 2>/dev/null)" != 644 ]]; then
  echo -e "${RED}FAIL: install.sh did not ship the bash completion file unchanged with mode 0644.${NC}"
  install_ok=false
fi
if ! cmp -s "$SCRIPT_DIR/completions/_cleaner" "$destroot/usr/share/zsh/site-functions/_cleaner" \
   || [[ "$(stat -c '%a' "$destroot/usr/share/zsh/site-functions/_cleaner" 2>/dev/null)" != 644 ]]; then
  echo -e "${RED}FAIL: install.sh did not ship the zsh completion file unchanged with mode 0644.${NC}"
  install_ok=false
fi
if ! cmp -s "$SCRIPT_DIR/completions/cleaner.fish" "$destroot/usr/share/fish/vendor_completions.d/cleaner.fish" \
   || [[ "$(stat -c '%a' "$destroot/usr/share/fish/vendor_completions.d/cleaner.fish" 2>/dev/null)" != 644 ]]; then
  echo -e "${RED}FAIL: install.sh did not ship the fish completion file unchanged with mode 0644.${NC}"
  install_ok=false
fi
if [[ "$install_ok" != true ]]; then
  exit 1
fi
echo -e "${GREEN}PASS: install.sh shipped all eight assets under DESTDIR with a 0755 binary and 0644 environment template and shell completions.${NC}"

# A renamed command (BINNAME) gets completions registered under its own name by both installers.
rename_installers=(install.sh)
command -v make >/dev/null 2>&1 && rename_installers+=(make)
for rename_installer in "${rename_installers[@]}"; do
  rename_root="$TEST_ENV_DIR/rename_$rename_installer"
  rm -rf "$rename_root"
  # An administrator's own unit sharing the prefix must not be rewritten.
  mkdir -p "$rename_root/usr/lib/systemd/user"
  printf 'ExecStart=/usr/bin/env cleaner --clean --force\n' > "$rename_root/usr/lib/systemd/user/linux-cleaner-custom.service"
  if [[ "$rename_installer" == install.sh ]]; then
    DESTDIR="$rename_root" PREFIX=/usr BINNAME=cache-cleaner sh "$SCRIPT_DIR/install.sh" install > "$TEST_ENV_DIR/rename_install.log" 2>&1
  else
    make -s -C "$SCRIPT_DIR" install DESTDIR="$rename_root" PREFIX=/usr BINNAME=cache-cleaner > "$TEST_ENV_DIR/rename_install.log" 2>&1
  fi
  rename_share="$rename_root/usr/share"
  if [[ "$(bash -c 'source "$1" && complete -p cache-cleaner' _ "$rename_share/bash-completion/completions/cache-cleaner" 2>/dev/null)" != "complete -F _cleaner cache-cleaner" ]] \
     || [[ "$(head -n 1 "$rename_share/zsh/site-functions/_cache-cleaner")" != "#compdef cache-cleaner cleaner cleaner.sh" ]] \
     || ! grep -qxF 'complete -c cache-cleaner -w cleaner' "$rename_share/fish/vendor_completions.d/cache-cleaner.fish" \
     || ! grep -q '^ExecStart=/usr/bin/env cache-cleaner ' "$rename_root/usr/lib/systemd/user/linux-cleaner-clean.service" \
     || ! grep -q '^ExecStart=/usr/bin/env cache-cleaner ' "$rename_root/usr/lib/systemd/user/linux-cleaner-retention.service" \
     || ! grep -q '^ExecStart=/usr/bin/env cache-cleaner ' "$rename_root/usr/lib/systemd/user/linux-cleaner-monitor.service" \
     || grep -q '^ExecStart=/usr/bin/env cleaner ' "$rename_root/usr/lib/systemd/user"/linux-cleaner-{clean,retention,monitor}.service \
     || ! grep -qxF 'ExecStart=/usr/bin/env cleaner --clean --force' "$rename_root/usr/lib/systemd/user/linux-cleaner-custom.service"; then
    echo -e "${RED}FAIL: $rename_installer BINNAME=cache-cleaner did not register completions or point the services at the renamed command.${NC}"
    cat "$TEST_ENV_DIR/rename_install.log"
    exit 1
  fi
  rm -rf "$rename_root"
done
echo -e "${GREEN}PASS: both installers register completions for a renamed BINNAME.${NC}"
# A failing step in the Makefile's renamed-BINNAME recipe must fail make, not report success.
if command -v make >/dev/null 2>&1; then
  rename_fail_root="$TEST_ENV_DIR/rename_make_fail"
  rm -rf "$rename_fail_root"
  # A directory where the zsh completion file belongs makes its redirect fail.
  mkdir -p "$rename_fail_root/usr/share/zsh/site-functions/_cache-cleaner"
  if make -s -C "$SCRIPT_DIR" install DESTDIR="$rename_fail_root" PREFIX=/usr BINNAME=cache-cleaner > "$TEST_ENV_DIR/rename_make_fail.log" 2>&1; then
    echo -e "${RED}FAIL: make install reported success although the renamed zsh completion could not be written.${NC}"
    cat "$TEST_ENV_DIR/rename_make_fail.log"
    exit 1
  fi
  rm -rf "$rename_fail_root"
  echo -e "${GREEN}PASS: make install fails when a renamed-BINNAME step fails.${NC}"
fi

# An unsafe BINNAME (space, slash, dot path) is refused before anything is written.
for unsafe_binname in 'cache cleaner' '../../escape' '..'; do
  for rename_installer in "${rename_installers[@]}"; do
    unsafe_root="$TEST_ENV_DIR/unsafe_binname"
    rm -rf "$unsafe_root"
    unsafe_rc=0
    if [[ "$rename_installer" == install.sh ]]; then
      DESTDIR="$unsafe_root" PREFIX=/usr BINNAME="$unsafe_binname" sh "$SCRIPT_DIR/install.sh" install > "$TEST_ENV_DIR/unsafe_binname.log" 2>&1 || unsafe_rc=$?
    else
      make -s -C "$SCRIPT_DIR" install DESTDIR="$unsafe_root" PREFIX=/usr BINNAME="$unsafe_binname" > "$TEST_ENV_DIR/unsafe_binname.log" 2>&1 || unsafe_rc=$?
    fi
    if [[ "$unsafe_rc" -eq 0 ]] || [[ -e "$unsafe_root" ]] || ! grep -qF 'must be a plain name' "$TEST_ENV_DIR/unsafe_binname.log"; then
      echo -e "${RED}FAIL: $rename_installer accepted BINNAME='$unsafe_binname' or wrote before refusing it.${NC}"
      cat "$TEST_ENV_DIR/unsafe_binname.log"
      exit 1
    fi
  done
done
echo -e "${GREEN}PASS: both installers refuse an unsafe BINNAME before writing anything.${NC}"

# Re-installing over an existing config must preserve it and ship .example instead.
DESTDIR="$destroot" PREFIX=/usr sh "$SCRIPT_DIR/install.sh" install \
  > "$TEST_ENV_DIR/install_sh2.log" 2>&1
if [[ -f "$destroot/etc/linux-cleaner/cleaner.conf.example" ]]; then
  echo -e "${GREEN}PASS: re-install preserved the existing config and shipped cleaner.conf.example.${NC}"
else
  echo -e "${RED}FAIL: re-install did not take the existing-config branch.${NC}"
  cat "$TEST_ENV_DIR/install_sh2.log"
  exit 1
fi

DESTDIR="$destroot" PREFIX=/usr sh "$SCRIPT_DIR/install.sh" uninstall \
  > "$TEST_ENV_DIR/uninstall_sh.log" 2>&1
if [[ ! -e "$destroot/usr/bin/cleaner" ]] \
   && [[ ! -e "$destroot/usr/share/man/man1/cleaner.1" ]] \
   && [[ ! -e "$destroot/usr/share/licenses/linux-cleaner/LICENSE" ]] \
   && [[ ! -e "$destroot/usr/share/linux-cleaner" ]] \
   && [[ ! -e "$destroot/usr/share/bash-completion/completions/cleaner" ]] \
   && [[ ! -e "$destroot/usr/share/bash-completion" ]] \
   && [[ ! -e "$destroot/usr/share/zsh/site-functions/_cleaner" ]] \
   && [[ ! -e "$destroot/usr/share/zsh" ]] \
   && [[ ! -e "$destroot/usr/share/fish/vendor_completions.d/cleaner.fish" ]] \
   && [[ ! -e "$destroot/usr/share/fish" ]] \
   && [[ ! -e "$destroot/etc/linux-cleaner/cleaner.conf.example" ]] \
   && [[ -f "$destroot/etc/linux-cleaner/cleaner.conf" ]]; then
  echo -e "${GREEN}PASS: uninstall removed the binary, man page, completions, license and shipped cleaner.conf.example but kept the config.${NC}"
else
  echo -e "${RED}FAIL: uninstall did not clean up correctly (or removed the system config).${NC}"
  cat "$TEST_ENV_DIR/uninstall_sh.log"
  exit 1
fi

clean_unit="$SCRIPT_DIR/examples/systemd/linux-cleaner-clean.service"
if grep -q -- '--trash' "$clean_unit" \
   || [[ "$(grep -c '^ExecStart=' "$clean_unit")" -ne 1 ]] \
   || [[ "$(grep -cxF 'ExecStart=/usr/bin/env cleaner --clean --force' "$clean_unit")" -ne 1 ]] \
   || [[ "$(grep -c '^EnvironmentFile=' "$clean_unit")" -ne 1 ]] \
   || [[ "$(grep -cxF 'EnvironmentFile=-%h/.config/linux-cleaner/env' "$clean_unit")" -ne 1 ]] \
   || grep -qE '^Environment=.*LINUX_CLEANER_' "$clean_unit"; then
  echo -e "${RED}FAIL: examples/systemd/linux-cleaner-clean.service does not match expected ExecStart, EnvironmentFile, and clean environment contract.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: examples/systemd/linux-cleaner-clean.service has exact ExecStart, EnvironmentFile, and no LINUX_CLEANER_ Environment= line.${NC}"

retention_unit="$SCRIPT_DIR/examples/systemd/linux-cleaner-retention.service"
if [[ "$(grep -c '^ExecStart=' "$retention_unit")" -ne 1 ]] \
   || [[ "$(grep -cxF 'ExecStart=/usr/bin/env cleaner --purge-sessions older-than:30 --force --lock-wait 3600' "$retention_unit")" -ne 1 ]] \
   || grep -qE '^(EnvironmentFile|Environment)=' "$retention_unit"; then
  echo -e "${RED}FAIL: examples/systemd/linux-cleaner-retention.service does not match the expected ExecStart (older-than:30, --force, --lock-wait 3600) and reads no env profile.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: examples/systemd/linux-cleaner-retention.service has the exact ExecStart (with --force) and no EnvironmentFile= or Environment= line.${NC}"

# Every unit tags its journal output, so `journalctl --user -t linux-cleaner` finds all three.
for unit_file in "$SCRIPT_DIR"/examples/systemd/*.service; do
  if [[ "$(grep -c '^SyslogIdentifier=linux-cleaner$' "$unit_file")" -ne 1 ]]; then
    echo -e "${RED}FAIL: $(basename "$unit_file") lacks exactly one SyslogIdentifier=linux-cleaner line.${NC}"
    exit 1
  fi
  for priority_line in 'Nice=19' 'IOSchedulingClass=idle'; do
    if [[ "$(grep -cx "$priority_line" "$unit_file")" -ne 1 ]]; then
      echo -e "${RED}FAIL: $(basename "$unit_file") lacks exactly one $priority_line line.${NC}"
      exit 1
    fi
  done
  # Oneshot units default to an infinite start timeout; a hung run would stall the timer.
  if [[ "$(grep -c '^TimeoutStartSec=' "$unit_file")" -ne 1 ]] \
     || [[ "$(grep -cx 'TimeoutStartSec=2h' "$unit_file")" -ne 1 ]]; then
    echo -e "${RED}FAIL: $(basename "$unit_file") lacks exactly one TimeoutStartSec=2h line (the documented two-hour start timeout).${NC}"
    exit 1
  fi
done
echo -e "${GREEN}PASS: every systemd service tags its journal output as linux-cleaner, runs at idle priority, and bounds its run time.${NC}"

# The three shipped timers decide when cleanup, monitor and retention run: pin each
# schedule, catch-up, target unit and install target, and refuse unlisted timers.
declare -A timer_calendar=(
  [clean]='*-*-* 03:00:00'
  [monitor]='*-*-* 00,06,12,18:00:00'
  [retention]='Sun *-*-* 04:00:00'
)
for timer_file in "$SCRIPT_DIR"/examples/systemd/*.timer; do
  timer_stem="$(basename "$timer_file" .timer)"
  timer_stem="${timer_stem#linux-cleaner-}"
  if [[ -z "${timer_calendar[$timer_stem]:-}" ]]; then
    echo -e "${RED}FAIL: unexpected timer $(basename "$timer_file"); add it to the timer schedule check.${NC}"
    exit 1
  fi
done
for timer_stem in "${!timer_calendar[@]}"; do
  timer_file="$SCRIPT_DIR/examples/systemd/linux-cleaner-$timer_stem.timer"
  if [[ ! -f "$timer_file" || ! -f "$SCRIPT_DIR/examples/systemd/linux-cleaner-$timer_stem.service" ]]; then
    echo -e "${RED}FAIL: linux-cleaner-$timer_stem timer or its service is missing.${NC}"
    exit 1
  fi
  for timer_line in "OnCalendar=${timer_calendar[$timer_stem]}" 'Persistent=true' \
                    "Unit=linux-cleaner-$timer_stem.service" 'WantedBy=timers.target'; do
    if [[ "$(grep -cxF -- "$timer_line" "$timer_file")" -ne 1 ]]; then
      echo -e "${RED}FAIL: $(basename "$timer_file") lacks exactly one '$timer_line' line.${NC}"
      exit 1
    fi
  done
  for timer_key in OnCalendar Persistent Unit WantedBy; do
    if [[ "$(grep -c "^$timer_key=" "$timer_file")" -ne 1 ]]; then
      echo -e "${RED}FAIL: $(basename "$timer_file") has other than one $timer_key= line.${NC}"
      exit 1
    fi
  done
done
echo -e "${GREEN}PASS: the three systemd timers pin OnCalendar, Persistent=true, Unit= and WantedBy=timers.target, and no other timer ships.${NC}"

# Mutating runs share one lock, so the retention unit must queue behind a
# cleanup that Persistent=true catch-up starts at the same moment.
if [[ "$(grep -c '^After=linux-cleaner-clean.service$' "$SCRIPT_DIR/examples/systemd/linux-cleaner-retention.service")" -ne 1 ]]; then
  echo -e "${RED}FAIL: linux-cleaner-retention.service is not ordered after linux-cleaner-clean.service.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: the retention unit is ordered after the cleanup unit.${NC}"

# The retention unit reads no env profile, so its own command line must wait for a
# cleanup that still holds the lock, within its two-hour start timeout.
retention_wait=$(sed -n 's/^ExecStart=.* --lock-wait \([0-9][0-9]*\)\( .*\)\{0,1\}$/\1/p' "$SCRIPT_DIR/examples/systemd/linux-cleaner-retention.service")
if [[ -z "$retention_wait" ]] || (( 10#$retention_wait <= 0 || 10#$retention_wait >= 7200 )); then
  echo -e "${RED}FAIL: linux-cleaner-retention.service does not wait for the run lock within its start timeout (got '${retention_wait}').${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: the retention unit waits up to ${retention_wait}s for the run lock.${NC}"

if command -v make > /dev/null 2>&1; then
  freshroot="$TEST_ENV_DIR/freshroot"
  makeroot="$TEST_ENV_DIR/makeroot"
  DESTDIR="$freshroot" PREFIX=/usr sh "$SCRIPT_DIR/install.sh" install > /dev/null 2>&1
  make -C "$SCRIPT_DIR" install DESTDIR="$makeroot" PREFIX=/usr \
    > "$TEST_ENV_DIR/make_install.log" 2>&1
  if diff <(cd "$freshroot" && find . -type f | sort) \
          <(cd "$makeroot" && find . -type f | sort) > "$TEST_ENV_DIR/drift.log" 2>&1; then
    echo -e "${GREEN}PASS: make install and install.sh ship an identical file tree.${NC}"
  else
    echo -e "${RED}FAIL: install.sh and the Makefile install target have drifted.${NC}"
    cat "$TEST_ENV_DIR/drift.log"
    exit 1
  fi
  units_ok=true
  for unit in linux-cleaner-clean.service linux-cleaner-clean.timer \
              linux-cleaner-retention.service linux-cleaner-retention.timer \
              linux-cleaner-monitor.service linux-cleaner-monitor.timer; do
    unit_path="$makeroot/usr/lib/systemd/user/$unit"
    if [[ ! -f "$unit_path" ]] || [[ "$(stat -c '%a' "$unit_path" 2>/dev/null)" != "644" ]]; then
      echo -e "${RED}FAIL: make install did not ship '$unit' mode 644.${NC}"
      units_ok=false
    fi
  done
  if [[ "$units_ok" != true ]]; then
    exit 1
  fi
  if ! cmp -s "$SCRIPT_DIR/examples/linux-cleaner.env.example" "$makeroot/usr/share/linux-cleaner/linux-cleaner.env.example" \
     || [[ "$(stat -c '%a' "$makeroot/usr/share/linux-cleaner/linux-cleaner.env.example" 2>/dev/null)" != 644 ]]; then
    echo -e "${RED}FAIL: make install did not ship the environment template unchanged with mode 0644.${NC}"
    exit 1
  fi
  if ! cmp -s "$SCRIPT_DIR/completions/cleaner.bash" "$makeroot/usr/share/bash-completion/completions/cleaner" \
     || [[ "$(stat -c '%a' "$makeroot/usr/share/bash-completion/completions/cleaner" 2>/dev/null)" != 644 ]]; then
    echo -e "${RED}FAIL: make install did not ship the bash completion file unchanged with mode 0644.${NC}"
    exit 1
  fi
  if ! cmp -s "$SCRIPT_DIR/completions/_cleaner" "$makeroot/usr/share/zsh/site-functions/_cleaner" \
     || [[ "$(stat -c '%a' "$makeroot/usr/share/zsh/site-functions/_cleaner" 2>/dev/null)" != 644 ]]; then
    echo -e "${RED}FAIL: make install did not ship the zsh completion file unchanged with mode 0644.${NC}"
    exit 1
  fi
  if ! cmp -s "$SCRIPT_DIR/completions/cleaner.fish" "$makeroot/usr/share/fish/vendor_completions.d/cleaner.fish" \
     || [[ "$(stat -c '%a' "$makeroot/usr/share/fish/vendor_completions.d/cleaner.fish" 2>/dev/null)" != 644 ]]; then
    echo -e "${RED}FAIL: make install did not ship the fish completion file unchanged with mode 0644.${NC}"
    exit 1
  fi
  echo -e "${GREEN}PASS: make install shipped six systemd user units and shell completions mode 644.${NC}"
  unmakeroot="$TEST_ENV_DIR/unmakeroot"
  make -C "$SCRIPT_DIR" install DESTDIR="$unmakeroot" PREFIX=/usr \
    > "$TEST_ENV_DIR/make_install_for_uninstall.log" 2>&1
  make -C "$SCRIPT_DIR" uninstall DESTDIR="$unmakeroot" PREFIX=/usr \
    > "$TEST_ENV_DIR/make_uninstall.log" 2>&1
  units_removed=true
  for unit in linux-cleaner-clean.service linux-cleaner-clean.timer \
              linux-cleaner-retention.service linux-cleaner-retention.timer \
              linux-cleaner-monitor.service linux-cleaner-monitor.timer; do
    if [[ -e "$unmakeroot/usr/lib/systemd/user/$unit" ]]; then
      units_removed=false
    fi
  done
  if [[ ! -e "$unmakeroot/usr/bin/cleaner" ]] \
     && [[ ! -e "$unmakeroot/usr/share/man/man1/cleaner.1" ]] \
     && [[ ! -e "$unmakeroot/usr/share/licenses/linux-cleaner/LICENSE" ]] \
     && [[ ! -e "$unmakeroot/usr/share/linux-cleaner" ]] \
     && [[ ! -e "$unmakeroot/usr/share/bash-completion/completions/cleaner" ]] \
     && [[ ! -e "$unmakeroot/usr/share/bash-completion" ]] \
     && [[ ! -e "$unmakeroot/usr/share/zsh/site-functions/_cleaner" ]] \
     && [[ ! -e "$unmakeroot/usr/share/zsh" ]] \
     && [[ ! -e "$unmakeroot/usr/share/fish/vendor_completions.d/cleaner.fish" ]] \
     && [[ ! -e "$unmakeroot/usr/share/fish" ]] \
     && [[ -f "$unmakeroot/etc/linux-cleaner/cleaner.conf" ]] \
     && [[ "$units_removed" == true ]]; then
    echo -e "${GREEN}PASS: make uninstall removed the binary, man page, completions, license, and systemd user units but kept the config.${NC}"
  else
    echo -e "${RED}FAIL: make uninstall did not clean up correctly (or removed the system config).${NC}"
    cat "$TEST_ENV_DIR/make_uninstall.log"
    exit 1
  fi

  for template_installer in sh make; do
    echo -e "\n${BOLD}Test Case: Environment Template Custom Paths ($template_installer)${NC}"
    template_root="$TEST_ENV_DIR/template-$template_installer"
    template_data="$template_root/custom/share/custom-cleaner"
    template_config="$template_root/etc/custom-cleaner/cleaner.conf"
    template_user_env="$MOCK_HOME/.config/linux-cleaner/env"
    template_command=(sh "$SCRIPT_DIR/install.sh")
    [[ "$template_installer" == make ]] && template_command=(make -s -C "$SCRIPT_DIR")
    HOME="$MOCK_HOME" DESTDIR="$template_root" PREFIX=/usr DATADIR=/custom/share PKGNAME=custom-cleaner \
      "${template_command[@]}" install > "$TEST_ENV_DIR/template-$template_installer.log" 2>&1
    if ! cmp -s "$SCRIPT_DIR/examples/linux-cleaner.env.example" "$template_data/linux-cleaner.env.example" \
       || [[ "$(stat -c %a "$template_data/linux-cleaner.env.example" 2>/dev/null)" != 644 ]]; then
      echo -e "${RED}FAIL: $template_installer ignored the custom environment template path, bytes, or mode.${NC}"
      exit 1
    fi
    mkdir -p "$(dirname "$template_user_env")"
    cp "$SCRIPT_DIR/examples/linux-cleaner.env.example" "$template_user_env"
    printf 'user config\n' > "$template_config"
    printf 'keep\n' > "$template_data/keep"
    HOME="$MOCK_HOME" DESTDIR="$template_root" PREFIX=/usr DATADIR=/custom/share PKGNAME=custom-cleaner \
      "${template_command[@]}" uninstall >> "$TEST_ENV_DIR/template-$template_installer.log" 2>&1
    if [[ -e "$template_data/linux-cleaner.env.example" ]] \
       || ! grep -qx keep "$template_data/keep" || ! grep -qx 'user config' "$template_config" \
       || ! cmp -s "$SCRIPT_DIR/examples/linux-cleaner.env.example" "$template_user_env"; then
      echo -e "${RED}FAIL: $template_installer uninstall removed user files or kept the shipped environment template.${NC}"
      exit 1
    fi
    rm "$template_data/keep"
    HOME="$MOCK_HOME" DESTDIR="$template_root" PREFIX=/usr DATADIR=/custom/share PKGNAME=custom-cleaner \
      "${template_command[@]}" uninstall >> "$TEST_ENV_DIR/template-$template_installer.log" 2>&1
    if [[ -e "$template_data" ]]; then
      echo -e "${RED}FAIL: $template_installer uninstall kept the empty template directory.${NC}"
      exit 1
    fi
    echo -e "${GREEN}PASS: $template_installer honors custom template paths and preserves user files on uninstall.${NC}"

    echo -e "\n${BOLD}Test Case: Installed Timer Template Lookup ($template_installer)${NC}"
    runtime_prefix="$TEST_ENV_DIR/deployed-$template_installer"
    runtime_datadir="$runtime_prefix/timer 'data' & \$files"
    runtime_stage="$TEST_ENV_DIR/stage-$template_installer"
    runtime_home="$TEST_ENV_DIR/home-$template_installer"
    DESTDIR="$runtime_stage" PREFIX="$runtime_prefix" DATADIR="$runtime_datadir" PKGNAME=custom-cleaner \
      "${template_command[@]}" install > "$TEST_ENV_DIR/runtime-$template_installer.log" 2>&1
    mv -- "$runtime_stage$runtime_prefix" "$runtime_prefix"
    runtime_template="$runtime_datadir/custom-cleaner/linux-cleaner.env.example"
    # Distinguish the deployed template from both the checkout fallback and any host copy.
    mkdir -p "$runtime_home" "$runtime_prefix/bin/examples"
    cp -- "$runtime_template" "$runtime_prefix/bin/examples/"
    printf '\n# deployed template\n' >> "$runtime_template"
    if grep -Fq -- "$runtime_stage" "$runtime_prefix/bin/cleaner" \
       || ! HOME="$runtime_home" "$runtime_prefix/bin/cleaner" --init-env >> "$TEST_ENV_DIR/runtime-$template_installer.log" 2>&1 \
       || ! cmp -s -- "$runtime_template" "$runtime_home/.config/linux-cleaner/env"; then
      echo -e "${RED}FAIL: $template_installer embedded DESTDIR or --init-env missed its installed template.${NC}"
      cat "$TEST_ENV_DIR/runtime-$template_installer.log"
      exit 1
    fi
    echo -e "${GREEN}PASS: --init-env copied the deployed $template_installer template.${NC}"
  done
else
  echo -e "${GREEN}PASS (skipped): make is not installed; cannot cross-check the Makefile tree.${NC}"
fi

# install.sh --help must print usage and exit cleanly (cold-frontier CLI path).
echo -e "\n${BOLD}Test Case: install.sh --help${NC}"
install_help_ec=0
sh "$SCRIPT_DIR/install.sh" --help > "$TEST_ENV_DIR/install_help.log" 2>&1 || install_help_ec=$?
if [[ $install_help_ec -eq 0 ]] \
   && grep -q "Usage:" "$TEST_ENV_DIR/install_help.log" \
   && grep -qE 'install\|uninstall' "$TEST_ENV_DIR/install_help.log"; then
  echo -e "${GREEN}PASS: install.sh --help prints usage and exits 0.${NC}"
else
  echo -e "${RED}FAIL: install.sh --help did not print expected usage (ec=$install_help_ec).${NC}"
  cat "$TEST_ENV_DIR/install_help.log"
  exit 1
fi

# Unknown subcommands must fail after printing usage.
echo -e "\n${BOLD}Test Case: install.sh unknown subcommand${NC}"
install_bad_ec=0
sh "$SCRIPT_DIR/install.sh" not-a-command > "$TEST_ENV_DIR/install_bad.log" 2>&1 || install_bad_ec=$?
if [[ $install_bad_ec -ne 0 ]] && grep -q "Usage:" "$TEST_ENV_DIR/install_bad.log"; then
  echo -e "${GREEN}PASS: install.sh rejects unknown subcommands with usage and exit 1.${NC}"

# An exported CDPATH makes `cd DIR` print DIR, which a `$(cd ... && pwd)` would capture
# twice. install.sh run by a relative path must still find its own source tree.
echo -e "\n${BOLD}Test Case: Install Ignores An Exported CDPATH${NC}"
setup_mock_env
cdp_root="$TEST_ENV_DIR/cdpath_root"
cdp_ec=0
(cd "$SCRIPT_DIR/.." && CDPATH=.:/tmp DESTDIR="$cdp_root" PREFIX=/usr \
  sh "$(basename "$SCRIPT_DIR")/install.sh" install) </dev/null >"$TEST_ENV_DIR/cdpath.log" 2>&1 || cdp_ec=$?
if [[ "$cdp_ec" -ne 0 || ! -x "$cdp_root/usr/bin/cleaner" ]]; then
  echo -e "${RED}FAIL: install.sh run by a relative path with CDPATH exported did not install (ec=$cdp_ec).${NC}"
  cat "$TEST_ENV_DIR/cdpath.log"
  exit 1
fi
echo -e "${GREEN}PASS: install.sh resolves its source tree with CDPATH exported.${NC}"
else
  echo -e "${RED}FAIL: install.sh accepted or silently ignored an unknown subcommand (ec=$install_bad_ec).${NC}"
  cat "$TEST_ENV_DIR/install_bad.log"
  exit 1
fi

# 50. Test Case: a failed permanent delete must exit non-zero (cleaner.1 EXIT
# STATUS: "non-zero on ... a failed operation"), while a clean run still exits 0,
# so an unattended cron run can detect a cleanup that did not happen.
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/rmfail_test"
echo "undeletable" > "$MOCK_HOME/.cache/rmfail_test/data.txt"
cat << 'EOF' > "$TEST_ENV_DIR/rmfail.conf"
safe|Rmfail Target|$HOME/.cache/rmfail_test|Target whose delete fails|0||
EOF
cat << 'EOF' > "$TEST_ENV_DIR/bin/rm"
#!/usr/bin/env bash
for a in "$@"; do
  case "$a" in
    *rmfail_test*) exit 1 ;;
  esac
done
real_rm=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v rm)
exec "$real_rm" "$@"
EOF
chmod +x "$TEST_ENV_DIR/bin/rm"
if run_test_case "Failed Delete Exits Non-Zero" 1 "rmfail.log" \
     --config "$TEST_ENV_DIR/rmfail.conf" --clean --force; then
  rm -f "$TEST_ENV_DIR/bin/rm"
  if grep -q "Failed to delete" "$TEST_ENV_DIR/rmfail.log" \
     && grep -q "One or more targets failed to clean" "$TEST_ENV_DIR/rmfail.log" \
     && [[ -f "$MOCK_HOME/.cache/rmfail_test/data.txt" ]]; then
    echo -e "${GREEN}PASS: a failed delete exited 1 and said so; the file is still there.${NC}"
  else
    echo -e "${RED}FAIL: a failed delete did not report the failure properly.${NC}"
    cat "$TEST_ENV_DIR/rmfail.log"
    exit 1
  fi
else
  rm -f "$TEST_ENV_DIR/bin/rm"
  echo -e "${RED}FAIL: a failed delete did not exit 1 (silent failure).${NC}"
  exit 1
fi

setup_mock_env
mkdir -p "$MOCK_HOME/.cache/rmfail_test"
echo "undeletable" > "$MOCK_HOME/.cache/rmfail_test/data.txt"
: > "$MOCK_HOME/.cache/zero_byte.bin"
cat << 'EOF' > "$TEST_ENV_DIR/outcome.conf"
safe|Rmfail Target|$HOME/.cache/rmfail_test|Target whose delete fails|0||
safe|Zero Byte Target|$HOME/.cache/zero_byte.bin|Empty file target|0||
EOF
cat << 'EOF' > "$TEST_ENV_DIR/bin/rm"
#!/usr/bin/env bash
for a in "$@"; do
  case "$a" in
    *rmfail_test*) exit 1 ;;
  esac
done
real_rm=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v rm)
exec "$real_rm" "$@"
EOF
chmod +x "$TEST_ENV_DIR/bin/rm"
if run_test_case "Log Records Failed And Zero-Byte Outcomes" 1 "outcome_log.log" \
     --config "$TEST_ENV_DIR/outcome.conf" --clean --force \
     --log "$MOCK_HOME/.cache/linux-cleaner/outcome.log"; then
  rm -f "$TEST_ENV_DIR/bin/rm"
  outcome_log="$MOCK_HOME/.cache/linux-cleaner/outcome.log"
  if [[ -f "$outcome_log" ]] \
     && grep -q "mode=delete .*target='Rmfail Target'.* outcome=failed" "$outcome_log" \
     && grep -q "mode=delete .*target='Zero Byte Target'.* outcome=success" "$outcome_log" \
     && ! grep -q "outcome=attempted" "$outcome_log"; then
    echo -e "${GREEN}PASS: log records failed and zero-byte delete outcomes as failed/success.${NC}"
  else
    echo -e "${RED}FAIL: log did not record the expected failed and zero-byte delete outcomes.${NC}"
    cat "$TEST_ENV_DIR/outcome_log.log"
    cat "$outcome_log" 2>/dev/null
    exit 1
  fi
else
  rm -f "$TEST_ENV_DIR/bin/rm"
  echo -e "${RED}FAIL: log records failed and zero-byte outcomes run did not exit 1 (silent failure).${NC}"
  exit 1
fi

# Control: the same config with a working rm must still exit 0.
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/rmfail_test"
echo "deletable" > "$MOCK_HOME/.cache/rmfail_test/data.txt"
cat << 'EOF' > "$TEST_ENV_DIR/rmfail.conf"
safe|Rmfail Target|$HOME/.cache/rmfail_test|Target whose delete now succeeds|0||
EOF
if run_test_case "Successful Delete Still Exits Zero" 0 "rmok.log" \
     --config "$TEST_ENV_DIR/rmfail.conf" --clean --force; then
  if [[ ! -e "$MOCK_HOME/.cache/rmfail_test" ]]; then
    echo -e "${GREEN}PASS: a successful cleanup still exits 0 and removed the target.${NC}"
  else
    echo -e "${RED}FAIL: the control run did not delete the target.${NC}"
    cat "$TEST_ENV_DIR/rmok.log"
    exit 1
  fi
else
  exit 1
fi

# 51. Test Case: --list-sessions shows what each session actually holds, so an
# irreversible purge (or a restore) can be decided on sight.
setup_mock_env
if run_test_case "Quarantine for Content Listing" 0 "list_content_setup.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --trash --force --yes-danger; then
  if run_test_case "List Sessions Shows Contents" 0 "list_content.log" --list-sessions; then
    if grep -qE '^\s+(full|aged)\s+.*/\.npm/_cacache' "$TEST_ENV_DIR/list_content.log"; then
      echo -e "${GREEN}PASS: --list-sessions listed a quarantined target's type and original path.${NC}"
    else
      echo -e "${RED}FAIL: --list-sessions did not show the session's contents.${NC}"
      cat "$TEST_ENV_DIR/list_content.log"
      exit 1
    fi
  else
    exit 1
  fi
else
  exit 1
fi

# 52. Test Case: the irreversible purge confirmation names the targets it would
# destroy, not just a session size -- and declining still purges nothing.
setup_mock_env
if run_test_case "Quarantine for Purge Preview" 0 "purge_preview_setup.log" \
     --config "$TEST_ENV_DIR/test_cleaner.conf" --trash --force --yes-danger; then
  # stdin is /dev/null, so the [y/N] prompt is declined.
  if run_test_case "Purge Preview Names Targets" 0 "purge_preview.log" --purge-sessions all; then
    if grep -qE '^\s+(full|aged)\s+.*/\.npm/_cacache' "$TEST_ENV_DIR/purge_preview.log" \
       && grep -q "This cannot be undone" "$TEST_ENV_DIR/purge_preview.log" \
       && grep -q "No sessions were purged" "$TEST_ENV_DIR/purge_preview.log" \
       && [[ -d "$MOCK_HOME/.cache/linux-cleaner/quarantine" ]]; then
      echo -e "${GREEN}PASS: the purge confirmation named the targets it would destroy; declining purged nothing.${NC}"
    else
      echo -e "${RED}FAIL: the purge confirmation did not name its targets.${NC}"
      cat "$TEST_ENV_DIR/purge_preview.log"
      exit 1
    fi
  else
    exit 1
  fi
else
  exit 1
fi

# 53. Test Case: the shipped man page must render without roff diagnostics. The
# option-coverage test only greps cleaner.1 for flag tokens, so a broken macro or
# an unterminated font escape would ship a garbled page with nothing failing.
echo -e "\n${BOLD}Test Case: Man Page Renders Cleanly${NC}"
man_err="$TEST_ENV_DIR/man_render.err"
man_out="$TEST_ENV_DIR/man_render.out"
man_ec=0
# groff first: it renders and warns without a pager or locale noise on stderr,
# so an empty stderr is a trustworthy signal. man -l is the fallback.
if command -v groff > /dev/null 2>&1; then
  groff -man -ww -Tutf8 "$SCRIPT_DIR/cleaner.1" > "$man_out" 2> "$man_err" || man_ec=$?
elif command -v mandoc > /dev/null 2>&1; then
  mandoc -T ascii "$SCRIPT_DIR/cleaner.1" > "$man_out" 2> "$man_err" || man_ec=$?
elif command -v man > /dev/null 2>&1; then
  man --warnings -E UTF-8 -l "$SCRIPT_DIR/cleaner.1" > "$man_out" 2> "$man_err" || man_ec=$?
else
  man_ec=-1
fi
if [[ $man_ec -eq -1 ]]; then
  echo -e "${GREEN}PASS (skipped): no roff formatter (man/groff/mandoc) on PATH.${NC}"
elif [[ $man_ec -eq 0 ]] && [[ ! -s "$man_err" ]] && [[ -s "$man_out" ]] \
     && grep -q "NAME" "$man_out"; then
  echo -e "${GREEN}PASS: cleaner.1 renders with no roff diagnostics.${NC}"
else
  echo -e "${RED}FAIL: cleaner.1 did not render cleanly (ec=$man_ec).${NC}"
  cat "$man_err"
  exit 1
fi

# 54. Test Case: the shipped default config must target caches and temp files only.
# $HOME/.config is configuration and persistent state (e.g. a browser's per-site
# IndexedDB storage) -- a target there is data loss, not reclamation, and the example in
# docs/configuration.md rates that class "danger". The default every install receives must not carry one.
#
# Rejection is the default. A leaf name is exempted only when what it names is
# regenerated by the application on demand -- a cache tree, or an artifact rebuilt
# from a pristine copy that sits beside it -- and never when it stores anything the
# user would miss. rootfs.img is the second kind: the local-agent VM image rebuilds
# from the rootfs.img.zst next to it, losing no project or session data.
# Electron editors keep genuine throwaway caches under $HOME/.config (per-build V8
# compiled-code and WASM caches, rotated log directories), so the name, not the
# parent directory, decides. Adding a name here widens what every install may
# delete: justify it by what the directory holds, not by how large it is.
# Deliberately NOT exempt: User/History, whose entries.json records a resource path
# and edit history per file -- an editor recovery feature, i.e. exactly the state
# class this guard exists to protect.
config_cache_names="|CachedData|logs|Cache|Code Cache|component_crx_cache|GPUPersistentCache|rootfs.img|"
config_offenders=""
while IFS='|' read -r c_risk _ c_path _; do
  c_risk="${c_risk#"${c_risk%%[![:space:]]*}"}"
  [[ -z "$c_risk" || "$c_risk" == \#* ]] && continue
  case "$c_path" in
    */.config/*)
      # Exempt only an allowlisted leaf name; every other .config path still fails.
      c_leaf="${c_path##*/}"
      case "$config_cache_names" in
        *"|$c_leaf|"*) ;;
        *) config_offenders+=" $c_path" ;;
      esac
      ;;
  esac
done < "$SCRIPT_DIR/cleaner.conf"
if [[ -z "$config_offenders" ]]; then
  echo -e "${GREEN}PASS: the shipped config targets no \$HOME/.config state path (allowlisted caches only).${NC}"
else
  echo -e "${RED}FAIL: the shipped config targets configuration/state, not cache:$config_offenders${NC}"
  exit 1
fi

# The allowlist must stay narrow: prove it still rejects a state path under
# $HOME/.config rather than having been widened into a blanket exemption.
guard_probe_offenders=""
for guard_probe in "\$HOME/.config/Cursor/User/History" \
                   "\$HOME/.config/Cursor/User/globalStorage" \
                   "\$HOME/.config/Cursor/CachedData"; do
  probe_leaf="${guard_probe##*/}"
  case "$config_cache_names" in
    *"|$probe_leaf|"*) ;;
    *) guard_probe_offenders+=" $guard_probe" ;;
  esac
done
if [[ "$guard_probe_offenders" == " \$HOME/.config/Cursor/User/History \$HOME/.config/Cursor/User/globalStorage" ]]; then
  echo -e "${GREEN}PASS: the .config allowlist exempts cache leaves only and still rejects state paths.${NC}"
else
  echo -e "${RED}FAIL: the .config allowlist no longer rejects state paths (rejected:$guard_probe_offenders).${NC}"
  exit 1
fi

# 55. Test Case: age-based quarantine retention (--purge-sessions older-than:DAYS).
# This is what makes trash mode viable unattended: a cron '--trash --force' would
# otherwise accumulate one session per run forever.
setup_mock_env
ret_qb="$MOCK_HOME/.cache/linux-cleaner/quarantine"
mkdir -p "$ret_qb/2020-01-01_00-00-00" "$ret_qb/2099-12-31_23-59-59"
echo old > "$ret_qb/2020-01-01_00-00-00/payload"
echo new > "$ret_qb/2099-12-31_23-59-59/payload"
# Age only the first session; the second keeps its fresh mtime.
touch -d '60 days ago' "$ret_qb/2020-01-01_00-00-00"
if run_test_case "Purge Older-Than Retention" 0 "purge_older.log" \
     --purge-sessions older-than:30 --force; then
  if [[ ! -d "$ret_qb/2020-01-01_00-00-00" && -d "$ret_qb/2099-12-31_23-59-59" ]]; then
    echo -e "${GREEN}PASS: older-than:30 purged the aged session and kept the fresh one.${NC}"
  else
    echo -e "${RED}FAIL: older-than:30 did not purge selectively.${NC}"
    cat "$TEST_ENV_DIR/purge_older.log"
    exit 1
  fi
else
  exit 1
fi

# A retention run that matches nothing is a success for a cron wrapper, not an error.
if run_test_case "Purge Older-Than No Match" 0 "purge_older_none.log" \
     --purge-sessions older-than:30 --force; then
  if grep -q "No quarantine sessions older than 30 day" "$TEST_ENV_DIR/purge_older_none.log" \
     && [[ -d "$ret_qb/2099-12-31_23-59-59" ]]; then
    echo -e "${GREEN}PASS: a retention run matching nothing exits 0 and purges nothing.${NC}"
  else
    echo -e "${RED}FAIL: a no-match retention run did not behave as expected.${NC}"
    cat "$TEST_ENV_DIR/purge_older_none.log"
    exit 1
  fi
else
  exit 1
fi

# A malformed day count is a hard error, not a silently-ignored selector.
if run_test_case "Purge Older-Than Invalid Days" 1 "purge_older_bad.log" \
     --purge-sessions older-than:abc --force; then
  if grep -q "Invalid day count" "$TEST_ENV_DIR/purge_older_bad.log" \
     && [[ -d "$ret_qb/2099-12-31_23-59-59" ]]; then
    echo -e "${GREEN}PASS: a malformed day count exits 1 and purges nothing.${NC}"
  else
    echo -e "${RED}FAIL: a malformed day count was not rejected cleanly.${NC}"
    cat "$TEST_ENV_DIR/purge_older_bad.log"
    exit 1
  fi
else
  exit 1
fi

# Retention purge when no quarantine directory exists (initial clean state or delete mode).
setup_mock_env
rm -rf "$MOCK_HOME/.cache/linux-cleaner/quarantine"
if run_test_case "Retention Purge Without Quarantine Dir" 0 "purge_older_no_quarantine.log" \
     --purge-sessions older-than:30 --force; then
  if grep -q "No quarantine sessions older than 30 day(s)." "$TEST_ENV_DIR/purge_older_no_quarantine.log"; then
    echo -e "${GREEN}PASS: older-than retention succeeds when quarantine directory does not exist.${NC}"
  else
    echo -e "${RED}FAIL: older-than retention without quarantine dir did not report expected message.${NC}"
    cat "$TEST_ENV_DIR/purge_older_no_quarantine.log"
    exit 1
  fi
else
  exit 1
fi

if run_test_case "Invalid Retention Days Without Quarantine Dir" 1 "purge_older_no_quarantine_bad.log" \
     --purge-sessions older-than:abc --force; then
  if grep -q "Invalid day count" "$TEST_ENV_DIR/purge_older_no_quarantine_bad.log"; then
    echo -e "${GREEN}PASS: invalid retention days without quarantine dir exits 1 and rejects cleanly.${NC}"
  else
    echo -e "${RED}FAIL: invalid retention days without quarantine dir was not rejected cleanly.${NC}"
    cat "$TEST_ENV_DIR/purge_older_no_quarantine_bad.log"
    exit 1
  fi
else
  exit 1
fi

# 56. Test Case: --restore --only PATTERN returns a single target and leaves the
# rest quarantined with a consistent quarantine.meta -- so a later full restore of
# the same session still succeeds (the invariant the failed-move fix established).
setup_mock_env
cat << 'EOF' > "$TEST_ENV_DIR/only.conf"
safe|Yarn Cache|$HOME/.cache/yarn|yarn cache|0||
safe|NPM Cache|$HOME/.npm/_cacache|npm cache|0||
EOF
if run_test_case "Quarantine for Selective Restore" 0 "only_setup.log" \
     --config "$TEST_ENV_DIR/only.conf" --trash --force; then
  if run_test_case "Restore Only One Target" 0 "only_restore.log" \
       --restore latest --only "/.cache/yarn"; then
    only_meta=$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -name quarantine.meta -print -quit 2>/dev/null)
    if [[ -f "$MOCK_HOME/.cache/yarn/yarn-cache.json" ]] \
       && [[ ! -e "$MOCK_HOME/.npm/_cacache" ]] \
       && [[ -f "$only_meta" ]] \
       && ! grep -q "/.cache/yarn" "$only_meta" \
       && grep -q "_cacache" "$only_meta"; then
      echo -e "${GREEN}PASS: --only restored just the matching target; the rest stayed quarantined and the meta is consistent.${NC}"
    else
      echo -e "${RED}FAIL: --only did not restore selectively or left inconsistent metadata.${NC}"
      cat "$TEST_ENV_DIR/only_restore.log"
      cat "$only_meta" 2>/dev/null
      exit 1
    fi
    # The session must still be fully restorable afterwards.
    if run_test_case "Full Restore After Selective Restore" 0 "only_rest2.log" --restore latest; then
      if [[ -e "$MOCK_HOME/.npm/_cacache" ]]; then
        echo -e "${GREEN}PASS: a later full restore of the same session succeeded and returned the remaining target.${NC}"
      else
        echo -e "${RED}FAIL: the remaining target was not restored by the follow-up full restore.${NC}"
        cat "$TEST_ENV_DIR/only_rest2.log"
        exit 1
      fi
    else
      echo -e "${RED}FAIL: a full restore after a selective restore did not exit 0 (session left inconsistent).${NC}"
      cat "$TEST_ENV_DIR/only_rest2.log"
      exit 1
    fi
  else
    exit 1
  fi
else
  exit 1
fi

# A partial restore must keep the session's original retention age so older-than
# still purges the remaining quarantined targets on schedule.
setup_mock_env
cat << 'EOF' > "$TEST_ENV_DIR/only_age.conf"
safe|Yarn Cache|$HOME/.cache/yarn|yarn cache|0||
safe|NPM Cache|$HOME/.npm/_cacache|npm cache|0||
EOF
if run_test_case "Quarantine for Partial Restore Retention Age" 0 "only_age_setup.log" \
     --config "$TEST_ENV_DIR/only_age.conf" --trash --force; then
  only_age_sess=$(find "$MOCK_HOME/.cache/linux-cleaner/quarantine" -mindepth 1 -maxdepth 1 -type d | sort | tail -n 1)
  touch -d '40 days ago' "$only_age_sess"
  only_age_mtime_before=$(stat -c %Y "$only_age_sess")
  if run_test_case "Partial Restore Keeps Session Retention Age" 0 "only_age_restore.log" \
       --restore latest --only "/.cache/yarn"; then
    only_age_mtime_after=$(stat -c %Y "$only_age_sess")
    if [[ "$only_age_mtime_after" == "$only_age_mtime_before" ]] \
       && [[ -f "$MOCK_HOME/.cache/yarn/yarn-cache.json" ]] \
       && [[ -d "$only_age_sess" ]]; then
      echo -e "${GREEN}PASS: partial restore kept the session's 40-day mtime.${NC}"
    else
      echo -e "${RED}FAIL: partial restore reset session mtime ($only_age_mtime_before -> $only_age_mtime_after).${NC}"
      cat "$TEST_ENV_DIR/only_age_restore.log"
      exit 1
    fi
    if run_test_case "Purge Older-Than After Partial Restore" 0 "only_age_purge.log" \
         --purge-sessions older-than:30 --force; then
      if [[ ! -d "$only_age_sess" ]]; then
        echo -e "${GREEN}PASS: older-than:30 purged the 40-day session after a partial restore.${NC}"
      else
        echo -e "${RED}FAIL: older-than:30 did not purge the 40-day session after a partial restore.${NC}"
        cat "$TEST_ENV_DIR/only_age_purge.log"
        exit 1
      fi
    else
      exit 1
    fi
  else
    exit 1
  fi
else
  exit 1
fi

# A pattern matching nothing must fail loudly rather than "succeed" having done nothing.
setup_mock_env
cat << 'EOF' > "$TEST_ENV_DIR/only.conf"
safe|Yarn Cache|$HOME/.cache/yarn|yarn cache|0||
safe|NPM Cache|$HOME/.npm/_cacache|npm cache|0||
EOF
if run_test_case "Quarantine for No-Match Only" 0 "only_nomatch_setup.log" \
     --config "$TEST_ENV_DIR/only.conf" --trash --force; then
  if run_test_case "Restore Only No Match" 1 "only_nomatch.log" \
       --restore latest --only "no_such_target_xyz"; then
    if grep -q "matches '--only no_such_target_xyz'" "$TEST_ENV_DIR/only_nomatch.log"; then
      echo -e "${GREEN}PASS: an --only pattern matching nothing exits 1 and restores nothing.${NC}"
    else
      echo -e "${RED}FAIL: a no-match --only did not report the empty match.${NC}"
      cat "$TEST_ENV_DIR/only_nomatch.log"
      exit 1
    fi
  else
    exit 1
  fi
else
  exit 1
fi

# --only without --restore is a usage error, not a silently ignored flag.
if run_test_case "Only Without Restore Rejected" 1 "only_norestore.log" \
     --config "$TEST_ENV_DIR/only.conf" --only yarn --dry-run; then
  if grep -q "only requires --restore" "$TEST_ENV_DIR/only_norestore.log"; then
    echo -e "${GREEN}PASS: --only without --restore is rejected with a clear error.${NC}"
  else
    echo -e "${RED}FAIL: --only without --restore was not rejected.${NC}"
    cat "$TEST_ENV_DIR/only_norestore.log"
    exit 1
  fi
else
  exit 1
fi

python3 - "$CLEANER_SH" <<'RESTORE_EXACT_PY'
import hashlib, json, os, pathlib, subprocess, sys, tempfile
cleaner = sys.argv[1]
with tempfile.TemporaryDirectory(prefix="cleaner-restore-exact-") as directory:
    root = pathlib.Path(directory)
    home, bindir, guards = root / "home", root / "bin", root / "guards"
    short, sibling = home / "caches/cache", home / "caches/cache-copy"
    literal = home / "literal/space [*?], comma/cache"
    for path in (short, sibling, literal):
        path.mkdir(parents=True)
        (path / "payload").write_text(str(path) + "\n")
    config = root / "fixture.conf"
    config.write_text("safe|Short|$HOME/caches/cache|short|0||\n"
                      "safe|Sibling|$HOME/caches/cache-copy|sibling|0||\n"
                      "safe|Literal|$HOME/literal/*/cache|literal path|0||\n")
    bindir.mkdir()
    guards.mkdir()
    trace = root / "forbidden-calls"
    for name in ("sudo", "uv", "pnpm", "hf"):
        path = bindir / name
        path.write_text('#!/bin/sh\nprintf "%s\\n" "$0" >> "$RESTORE_TRACE"\nexit 99\n')
        path.chmod(0o755)
    (guards / "flock").write_text('#!/bin/sh\nprintf "flock\\n" >> "$RESTORE_TRACE"\nexit 99\n')
    (guards / "flock").chmod(0o755)
    env = {k: v for k, v in os.environ.items() if not k.startswith(("LINUX_CLEANER_", "XDG_"))}
    env.update(HOME=str(home), XDG_STATE_HOME=str(home / "state"), NO_COLOR="1",
               PATH=str(bindir) + ":" + env["PATH"], RESTORE_TRACE=str(trace))
    def snapshot():
        return {str(p.relative_to(home)): (p.lstat().st_mode, os.readlink(p) if p.is_symlink()
                else hashlib.sha256(p.read_bytes()).hexdigest() if p.is_file() else None) for p in home.rglob("*")}
    def run(label, args, error=None, prelock=False):
        print("Test Case: Restore Exact " + label, flush=True)
        before = snapshot()
        current = env | ({"PATH": str(guards) + ":" + env["PATH"]} if prelock else {})
        result = subprocess.run([cleaner, "--config", str(config)] + args, env=current, cwd=home,
                                capture_output=True, text=True, timeout=20)
        assert result.returncode == (1 if error else 0), (label, result)
        if error:
            assert error in result.stderr and snapshot() == before, (label, result)
        assert not trace.exists(), (label, "privilege/action/early-lock call")
        print("PASS: Restore Exact " + label, flush=True)
        return result
    for label, args, error in [
        ("missing argument", ["--restore", "latest", "--only-exact"], "requires a path argument"),
        ("empty argument", ["--restore", "latest", "--only-exact", ""], "requires a path argument"),
        ("requires restore", ["--only-exact", str(short), "--clean", "--force"], "--only-exact requires --restore"),
        ("mixed substring first", ["--restore", "latest", "--only", "cache", "--only-exact", str(short)], "cannot be combined"),
        ("mixed exact first", ["--restore", "latest", "--only-exact", str(short), "--only", "cache"], "cannot be combined"),
    ]:
        run(label, args, error, prelock=True)
    run("quarantine prefix siblings", ["--clean", "--trash", "--force"])
    inventory = json.loads(run("inventory paths", ["--list-sessions", "--json"]).stdout)
    session = home / ".cache/linux-cleaner/quarantine" / inventory["sessions"][0]["timestamp"]
    assert {t["path"] for t in inventory["sessions"][0]["targets"]} == {str(short), str(sibling), str(literal)}
    for label, value in (("no match", str(home / "missing")), ("argument not trimmed", str(short) + " "),
                         ("no normalization", str(short) + "/"), ("no expansion", "$HOME/caches/cache"),
                         ("no wildcards", str(short) + "*"), ("no comma list", str(short) + "," + str(sibling))):
        run(label, ["--restore", "latest", "--only-exact", value], "matches '--only-exact ")
    run("shorter original path", ["--restore", "latest", "--only-exact", str(short)])
    assert (short / "payload").read_text() == str(short) + "\n" and not sibling.exists() and not literal.exists()
    meta = session / "quarantine.meta"
    pending = [line.split("|") for line in meta.read_text().splitlines()]
    assert {r[2] for r in pending} == {str(sibling), str(literal)}
    assert all((session / r[1] / "payload").read_text() == r[2] + "\n" for r in pending)
    run("full after shorter path", ["--restore", "latest"])
    assert not session.exists() and all((p / "payload").read_text() == str(p) + "\n" for p in (short, sibling, literal))
    run("quarantine literal path", ["--clean", "--trash", "--force"])
    run("literal and repeated exact last wins", ["--restore", "latest", "--only-exact", str(short), "--only-exact", str(literal)])
    assert (literal / "payload").is_file() and not short.exists() and not sibling.exists()
    run("full after literal path", ["--restore", "latest"])
    run("quarantine substring compatibility", ["--clean", "--trash", "--force"])
    run("substring and repeated last wins", ["--restore", "latest", "--only", "absent", "--only", str(short)])
    assert (short / "payload").is_file() and (sibling / "payload").is_file() and not literal.exists()
    run("full after substring", ["--restore", "latest"])
    relative_session = home / ".cache/linux-cleaner/quarantine/2099-01-01_00-00-00"
    relative_session.mkdir(parents=True)
    (relative_session / "payload").write_text("relative fixture\n")
    (relative_session / "quarantine.meta").write_text(f"full|payload|relative-cache|false|{os.getuid()}|{os.getgid()}\n")
    # A relative ORIGINAL_PATH is never written by cleaner; restore refuses it as malformed.
    run("literal relative stored path refused", ["--restore", "latest", "--only-exact", "relative-cache"],
        error="invalid original path 'relative-cache'")
    assert not (home / "relative-cache").exists() and (relative_session / "payload").is_file()
RESTORE_EXACT_PY

echo -e "\n${BOLD}Test Case: LINUX_CLEANER_JSON Refuses Interactive Cleanup${NC}"
LINUX_CLEANER_JSON=1 PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/test_cleaner.conf" --interactive \
  < /dev/null > "$TEST_ENV_DIR/json_env_nodry.log" 2>&1 || json_env_ec=$?
if [[ ${json_env_ec:-0} -ne 0 ]] \
   && grep -q "json is valid only with a cleanup run (--dry-run preview, or --clean/--force without --interactive)" "$TEST_ENV_DIR/json_env_nodry.log"; then
  echo -e "${GREEN}PASS: LINUX_CLEANER_JSON on an --interactive cleanup is rejected.${NC}"
else
  echo -e "${RED}FAIL: LINUX_CLEANER_JSON enabled JSON on an --interactive cleanup (ec=${json_env_ec:-0}).${NC}"
  cat "$TEST_ENV_DIR/json_env_nodry.log"
  exit 1
fi

