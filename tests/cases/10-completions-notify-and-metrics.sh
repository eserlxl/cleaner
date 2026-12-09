# shellcheck shell=bash
# SPDX-License-Identifier: GPL-3.0-or-later
# shellcheck source=tests/lib/harness.sh
[[ -n "${CLEANER_TEST_HARNESS_LOADED:-}" ]] || source "$(dirname "${BASH_SOURCE[0]}")/../lib/harness.sh"
# Bash completion drift and functional test: completions/cleaner.bash must
# pass bash -n, include every --long option from --help, and complete options
# and value grammars in plain bash without bash-completion helpers.
echo -e "\n${BOLD}Test Case: Bash Completion Drift and Functional Check${NC}"
setup_mock_env
comp_file="$SCRIPT_DIR/completions/cleaner.bash"
zsh_comp_file="$SCRIPT_DIR/completions/_cleaner"
fish_comp_file="$SCRIPT_DIR/completions/cleaner.fish"
if [[ ! -f "$comp_file" ]] || ! bash -n "$comp_file"; then
  echo -e "${RED}FAIL: completions/cleaner.bash is missing or failed bash -n.${NC}"
  exit 1
fi
if [[ ! -f "$zsh_comp_file" ]]; then
  echo -e "${RED}FAIL: completions/_cleaner is missing.${NC}"
  exit 1
fi
if command -v zsh > /dev/null 2>&1 && ! zsh -n "$zsh_comp_file"; then
  echo -e "${RED}FAIL: completions/_cleaner failed zsh -n.${NC}"
  exit 1
fi
if [[ ! -f "$fish_comp_file" ]]; then
  echo -e "${RED}FAIL: completions/cleaner.fish is missing.${NC}"
  exit 1
fi
if command -v fish > /dev/null 2>&1 && ! fish -n "$fish_comp_file"; then
  echo -e "${RED}FAIL: completions/cleaner.fish failed fish -n.${NC}"
  exit 1
fi
comp_help_out="$TEST_ENV_DIR/comp_help_flags.txt"
HOME="$MOCK_HOME" PATH="$TEST_ENV_DIR/bin:$PATH" bash "$CLEANER_SH" --help > "$comp_help_out" 2>&1
bash_comp_opts="$TEST_ENV_DIR/bash_comp_opts.txt"
if ! (
  # The completion file is syntax-checked with bash -n above.
  # shellcheck source=/dev/null
  source "$comp_file"
  COMP_WORDS=(cleaner --)
  COMP_CWORD=1
  HOME="$MOCK_HOME" _cleaner
  printf '%s\n' "${COMPREPLY[@]}" > "$bash_comp_opts"
); then
  echo -e "${RED}FAIL: completions/cleaner.bash failed to complete 'cleaner --'.${NC}"
  exit 1
fi
comp_missing_flags=""
zsh_comp_missing_flags=""
fish_comp_missing_flags=""
while IFS= read -r flag; do
  [[ -z "$flag" ]] && continue
  grep -qxF -- "$flag" "$bash_comp_opts" || comp_missing_flags+=" $flag"
  grep -qE -- "^[[:space:]]*(('\([^']*\)')?\*?\{([^}]*,)?${flag}(,[^}]*)?\}'[-+=]?\[|'(\([^']*\))?\*?${flag}([-+=]?\[|'))" "$zsh_comp_file" || zsh_comp_missing_flags+=" $flag"
  grep -qE -- "(^|[[:space:]])-l[[:space:]]+${flag#--}($|[[:space:]])" "$fish_comp_file" || fish_comp_missing_flags+=" $flag"
done < <(grep -oE -- '--[abcdefghijklmnopqrstuvwxyz][abcdefghijklmnopqrstuvwxyz-]*' "$comp_help_out" | sort -u)
if [[ -n "$comp_missing_flags" ]]; then
  echo -e "${RED}FAIL: completions/cleaner.bash lacks --help options:$comp_missing_flags.${NC}"
  exit 1
fi
if [[ -n "$zsh_comp_missing_flags" ]]; then
  echo -e "${RED}FAIL: completions/_cleaner lacks --help options:$zsh_comp_missing_flags.${NC}"
  exit 1
fi
if [[ -n "$fish_comp_missing_flags" ]]; then
  echo -e "${RED}FAIL: completions/cleaner.fish lacks --help options:$fish_comp_missing_flags.${NC}"
  exit 1
fi

# show_usage is the single source of truth: every zsh and fish description must be
# its --help text (final period dropped), and each completion's value arity must match
# the --help placeholder. Static parsing, so the check runs without zsh or fish.
echo -e "\n${BOLD}Test Case: Completion Descriptions And Value Arity Match --help${NC}"
comp_arity_lists="$TEST_ENV_DIR/comp_arity_lists.txt"
comp_desc_rc=0
comp_desc_out=$(python3 - "$comp_help_out" "$zsh_comp_file" "$fish_comp_file" "$comp_file" "$comp_arity_lists" <<'COMP_DESC_PY'
import re
import shlex
import sys

help_path, zsh_path, fish_path, bash_path, lists_path = sys.argv[1:6]
opts = dict()
placeholders = dict()
last = None
with open(help_path, encoding="utf-8") as fh:
    for line in fh:
        line = line.rstrip("\n")
        m = re.match(r"^  (?:(-[A-Za-z]), )?(--[a-z][a-z-]*)(?: (\[[A-Z]+\]|[A-Z]+))?\s+(\S.*)$", line)
        if m:
            short, flag, arg, text = m.groups()
            if arg is None:
                arity = "none"
            elif arg.startswith("["):
                arity = "optional"
            else:
                arity = "required"
            opts[flag] = [short, arity, text]
            placeholders[flag] = arg
            last = flag
        elif last is not None and re.match(r"^ {3,}\S", line):
            opts[last][2] += " " + line.strip()
        else:
            last = None
failures = []
if len(opts) < 60:
    failures.append(f"help: parsed only {len(opts)} options from --help")


def expected_desc(flag):
    text = opts[flag][2]
    return text[:-1] if text.endswith(".") else text


zsh = dict()
zsh_lineno = dict()
zsh_specs = []
with open(zsh_path, encoding="utf-8") as fh:
    zsh_lines = fh.read().split("\n")
start = next((i for i, line in enumerate(zsh_lines) if line.strip() == "_arguments \\"), None)
if start is None:
    failures.append("zsh: no '_arguments \\' block found")
else:
    for lineno, line in enumerate(zsh_lines[start + 1:], start + 2):
        stripped = line.strip()
        more = stripped.endswith("\\")
        if more:
            stripped = stripped[:-1].rstrip()
        words = shlex.split(stripped)
        if len(words) != 1:
            failures.append(f"zsh: cannot parse spec line: {stripped}")
        else:
            word = words[0]
            if word.startswith("("):
                word = word[word.index(")") + 1:]
            m = re.match(r"^(\{[^}]*\}|--?[A-Za-z][A-Za-z-]*)\[([^]]*)\](.*)$", word, re.S)
            if not m:
                failures.append(f"zsh: cannot parse spec word: {word}")
            else:
                names = m.group(1).strip("{}").split(",")
                zsh_specs.append((names, lineno))
                for name in names:
                    zsh[name] = (m.group(2), m.group(3))
                    zsh_lineno[name] = lineno
        if not more:
            break

fish = dict()
fish_entries = []
with open(fish_path, encoding="utf-8") as fh:
    for lineno, line in enumerate(fh, 1):
        if not line.startswith("complete -c cleaner ") or not re.search(r" -[los] ", line):
            continue
        toks = shlex.split(line)
        entry = {"switches": set(), "desc": None, "long": None, "args": None, "line": lineno, "shorts": []}
        i = 3
        while i < len(toks):
            tok = toks[i]
            if tok in ("-l", "-o", "-s", "-d", "-a", "-n", "-w"):
                if tok == "-l":
                    entry["long"] = "--" + toks[i + 1]
                elif tok in ("-o", "-s"):
                    entry["shorts"].append((tok, "-" + toks[i + 1]))
                elif tok == "-d":
                    entry["desc"] = toks[i + 1]
                elif tok == "-a":
                    entry["args"] = toks[i + 1]
                i += 2
                continue
            entry["switches"].add(tok)
            i += 1
        fish_entries.append(entry)
        if entry["long"] is not None:
            fish[entry["long"]] = entry

value_set = set()
with open(lists_path, "w", encoding="utf-8") as out:
    for flag, (short, arity, _text) in opts.items():
        want = expected_desc(flag)
        names = [flag] + ([short] if short else [])
        if arity != "none":
            value_set.update(names)
        kind = {"required": "R", "optional": "O", "none": "N"}[arity]
        for name in names:
            out.write(f"{kind} {name}\n")
        if flag not in zsh:
            failures.append(f"zsh {flag}: no _arguments spec")
        else:
            desc, spec = zsh[flag]
            if desc != want:
                failures.append(f"zsh {flag}: description differs from --help: [{desc}] != [{want}]")
            if arity == "required" and not re.match(r"^:[^:]", spec):
                failures.append(f"zsh {flag}: required value needs a single ':' action, spec is [{spec}]")
            elif arity == "optional" and not spec.startswith("::"):
                failures.append(f"zsh {flag}: optional value needs a '::' action, spec is [{spec}]")
            elif arity == "none" and spec != "":
                failures.append(f"zsh {flag}: takes no value but spec is [{spec}]")
        if flag not in fish:
            failures.append(f"fish {flag}: no complete line")
        else:
            entry = fish[flag]
            if entry["desc"] != want:
                failures.append(f"fish {flag}: description differs from --help: [{entry['desc']}] != [{want}]")
            takes = bool(entry["switches"] & {"-x", "-r"})
            if arity != "none" and not takes:
                failures.append(f"fish {flag}: {arity} value but neither -x nor -r")
            elif arity == "none" and takes:
                failures.append(f"fish {flag}: takes no value but carries -x or -r")

with open(bash_path, encoding="utf-8") as fh:
    rejoin = [(n, line.strip()) for n, line in enumerate(fh, 1) if line.strip().startswith("-c|--config|-r|--risk")]
if len(rejoin) != 2:
    failures.append(f"bash: expected 2 ':'-rejoin case patterns, found {len(rejoin)}")
for lineno, pattern in rejoin:
    have = set(pattern.rstrip(")").split("|"))
    for name in sorted(value_set - have):
        failures.append(f"bash {name}: missing from the ':'-rejoin case pattern at completions/cleaner.bash:{lineno}")
    for name in sorted(have - value_set):
        failures.append(f"bash {name}: in the ':'-rejoin case pattern at completions/cleaner.bash:{lineno} but takes no value in --help")

# The bash completion is functionally tested: pin the zsh and fish file, word-list
# and session completions to the arms of its `case "$prev"` block.
with open(bash_path, encoding="utf-8") as fh:
    bash_lines = fh.read().split("\n")
arms = []
case_at = next((i for i, line in enumerate(bash_lines) if line.strip() == 'case "$prev" in'), None)
if case_at is None:
    failures.append("bash: no 'case \"$prev\" in' block found in completions/cleaner.bash")
else:
    case_indent = len(bash_lines[case_at]) - len(bash_lines[case_at].lstrip())
    arm = None
    closed = False
    for i in range(case_at + 1, len(bash_lines)):
        line = bash_lines[i]
        stripped = line.strip()
        if arm is None:
            if stripped == "esac" and len(line) - len(line.lstrip()) == case_indent:
                closed = True
                break
            m = re.match(r"^([^\s()]+)\)$", stripped)
            if m:
                arm = {"names": m.group(1).split("|"), "line": i + 1, "body": []}
                arms.append(arm)
            elif stripped:
                failures.append(f"bash: cannot parse case \"$prev\" arm at completions/cleaner.bash:{i + 1}: {stripped}")
        elif stripped == ";;":
            arm = None
        else:
            arm["body"].append(stripped)
    if not closed:
        failures.append("bash: case \"$prev\" block in completions/cleaner.bash has no esac")
file_arm = dict()
word_arm = dict()
for arm in arms:
    body = "\n".join(arm["body"])
    if "is_file_comp=true" in body:
        for name in arm["names"]:
            file_arm[name] = arm["line"]
    m = re.search(r'compgen -W "([^"]*)"', body)
    if m:
        for name in arm["names"]:
            word_arm[name] = (m.group(1).split(), arm["line"], body)
if not file_arm:
    failures.append("bash: no is_file_comp=true arm found in completions/cleaner.bash")

# (1) File-valued options: every FILE or [FILE] placeholder needs a bash file arm, and
# exactly the bash file set completes files in zsh (_files) and fish (-F).
help_file = set()
for flag, arg in placeholders.items():
    if arg in ("FILE", "[FILE]"):
        help_file.update([flag] + ([opts[flag][0]] if opts[flag][0] else []))
for name in sorted(help_file - set(file_arm)):
    failures.append(f"bash {name}: --help placeholder is FILE but no is_file_comp=true arm in completions/cleaner.bash names it")
file_set = set(file_arm) | help_file
for flag, (short, _arity, _text) in opts.items():
    for name in [flag] + ([short] if short else []):
        if name not in zsh:
            continue
        spec = zsh[name][1]
        loc = f"completions/_cleaner:{zsh_lineno[name]}"
        if name in file_set and not spec.endswith("_files"):
            failures.append(f"zsh {name}: completes files in completions/cleaner.bash but the action at {loc} does not end in _files, spec is [{spec}]")
        elif name not in file_set and spec.endswith("_files"):
            failures.append(f"zsh {name}: action at {loc} ends in _files but completions/cleaner.bash does not complete files for it, spec is [{spec}]")
    if flag in fish:
        loc = f"completions/cleaner.fish:{fish[flag]['line']}"
        has_f = "-F" in fish[flag]["switches"]
        if flag in file_set and not has_f:
            failures.append(f"fish {flag}: completes files in completions/cleaner.bash but the line at {loc} lacks -F")
        elif flag not in file_set and has_f:
            failures.append(f"fish {flag}: line at {loc} carries -F but completions/cleaner.bash does not complete files for it")

# (2) and (3) Word lists and session names: each shell offers the bash arm's compgen -W
# words, plus quarantine session names (SESSIONS) for the session options.
SESSIONS_WORD = '"${sessions[@]}"'


def zsh_words(spec):
    m = re.match(r"^::?[^:]*:(.*)$", spec, re.S)
    if not m:
        return None
    action = m.group(1)
    if action.startswith("(") and action.endswith(")"):
        return action[1:-1].split()
    if not (action.startswith("{") and action.endswith("}")):
        return None
    words = []
    for part in action[1:-1].split(";"):
        if " -- " not in part:
            return None
        for tok in part.split(" -- ", 1)[1].split():
            tok = "SESSIONS" if tok == SESSIONS_WORD else tok.replace("\\:", ":")
            if not re.match(r"^[A-Za-z0-9_:-]+$", tok):
                return None
            words.append(tok)
    return words


def word_diff(got, want):
    return f"missing [{' '.join(sorted(want - set(got)))}], extra [{' '.join(sorted(set(got) - want))}]"


session_opts = ("--restore", "--hold-session", "--release-session", "--purge-sessions")
word_opts = sorted(set(session_opts) | {"--risk", "--log-format"} | {n for n in word_arm if n.startswith("--")})
for flag in word_opts:
    if flag not in word_arm:
        failures.append(f"bash {flag}: no compgen -W arm in the case \"$prev\" block of completions/cleaner.bash")
        continue
    words, bash_line, body = word_arm[flag]
    ref = f"completions/cleaner.bash:{bash_line}"
    want = set(words)
    if flag in session_opts:
        want.add("SESSIONS")
        if SESSIONS_WORD not in body:
            failures.append(f"bash {flag}: arm at {ref} does not add session names")
    if flag in zsh:
        spec = zsh[flag][1]
        loc = f"completions/_cleaner:{zsh_lineno[flag]}"
        got = zsh_words(spec)
        if got is None:
            failures.append(f"zsh {flag}: cannot read a word list from the action at {loc}, spec is [{spec}]")
        elif set(got) != want:
            failures.append(f"zsh {flag}: words at {loc} differ from {ref}: {word_diff(got, want)}")
    if flag in fish:
        loc = f"completions/cleaner.fish:{fish[flag]['line']}"
        if fish[flag]["args"] is None:
            failures.append(f"fish {flag}: line at {loc} has no -a word list")
        else:
            got = ["SESSIONS" if tok == "(__cleaner_sessions)" else tok for tok in fish[flag]["args"].split()]
            if set(got) != want:
                failures.append(f"fish {flag}: words at {loc} differ from {ref}: {word_diff(got, want)}")

# The bash --purge-sessions words are the selectors its --help text lists: latest,
# all and each NAME: of NAME:PLACEHOLDER (timestamp stands for SESSIONS).
if "--purge-sessions" in opts and "--purge-sessions" in word_arm:
    lists = [g for g in re.findall(r"\(([^()]*)\)", opts["--purge-sessions"][2]) if "," in g]
    if len(lists) != 1:
        failures.append(f"help --purge-sessions: expected one parenthesized selector list, found {len(lists)}")
    else:
        help_sel = set()
        for item in lists[0].split(","):
            item = item.strip()
            if item.startswith("or "):
                item = item[3:]
            sm = re.match(r"^([a-z][a-z-]*):[A-Z]+$", item)
            if sm:
                help_sel.add(sm.group(1) + ":")
            elif item == "timestamp":
                continue
            elif re.match(r"^[a-z]+$", item):
                help_sel.add(item)
            else:
                failures.append(f"help --purge-sessions: cannot parse selector [{item}]")
        for word in ("latest", "all"):
            if word not in help_sel:
                failures.append(f"help --purge-sessions: selector list lacks {word}")
        words, bash_line, _body = word_arm["--purge-sessions"]
        if set(words) != help_sel:
            failures.append(f"bash --purge-sessions: compgen -W words at completions/cleaner.bash:{bash_line} differ from the --help selectors: {word_diff(words, help_sel)}")

# Option names: each completion offers exactly the --help long options and short
# aliases, so a removed, misspelled or re-lettered flag cannot linger in one shell.
help_short = {flag: short for flag, (short, _arity, _text) in opts.items()}
help_long_of = {short: flag for flag, short in help_short.items() if short}
help_names = set(opts) | set(help_long_of)

# (1) bash: the words of the `local opts="..."` string.
bash_opts = dict()
opts_at = next((i for i, line in enumerate(bash_lines) if line.strip().startswith('local opts="')), None)
if opts_at is None:
    failures.append("bash: no 'local opts=\"' list found in completions/cleaner.bash")
else:
    rest = bash_lines[opts_at].split('"', 1)[1]
    closed = False
    for i in range(opts_at, len(bash_lines)):
        text = rest if i == opts_at else bash_lines[i]
        if '"' in text:
            text = text.split('"', 1)[0]
            closed = True
        for word in text.split():
            bash_opts.setdefault(word, i + 1)
        if closed:
            break
    if not closed:
        failures.append(f"bash: 'local opts=\"' list at completions/cleaner.bash:{opts_at + 1} is never closed")
    for word in sorted(set(bash_opts) - help_names):
        failures.append(f"bash {word}: offered in the opts list at completions/cleaner.bash:{bash_opts[word]} but not a --help option")
    for name in sorted(help_names - set(bash_opts)):
        failures.append(f"bash {name}: --help option missing from the opts list at completions/cleaner.bash:{opts_at + 1}")

# (2) zsh: the _arguments spec names, and each {-x,--flag} short is that flag's --help short.
if start is not None:
    for name in sorted(set(zsh) - help_names):
        failures.append(f"zsh {name}: spec at completions/_cleaner:{zsh_lineno[name]} is not a --help option")
    for name in sorted(help_names - set(zsh)):
        failures.append(f"zsh {name}: --help option has no _arguments spec in completions/_cleaner")
for names, lineno in zsh_specs:
    loc = f"completions/_cleaner:{lineno}"
    longs = [n for n in names if n.startswith("--")]
    shorts = [n for n in names if not n.startswith("--")]
    if len(longs) != 1:
        failures.append(f"zsh {','.join(names)}: spec at {loc} must name exactly one long option")
        continue
    flag = longs[0]
    if flag not in opts:
        continue
    want = help_short[flag]
    for short in shorts:
        if short != want:
            failures.append(f"zsh {flag}: spec at {loc} offers short {short} but --help gives {want or 'none'}")
    if want and want not in shorts and zsh_lineno.get(want) != lineno:
        failures.append(f"zsh {flag}: spec at {loc} lacks its --help short {want}")

# (3) fish: the -l names, and each line's -o short is its flag's --help short.
fish_longs = dict()
for entry in fish_entries:
    loc = f"completions/cleaner.fish:{entry['line']}"
    flag = entry["long"]
    if flag is not None:
        fish_longs.setdefault(flag, loc)
    for kind, short in entry["shorts"]:
        if kind != "-o":
            failures.append(f"fish {short}: line at {loc} declares the short with -s; use -o (cleaner rejects bundled short options)")
    got = [short for _kind, short in entry["shorts"]]
    if flag is None:
        if got:
            failures.append(f"fish {' '.join(got)}: line at {loc} declares a short option without -l")
        continue
    if flag not in opts:
        continue
    want = help_short[flag]
    for short in got:
        if short != want:
            failures.append(f"fish {flag}: line at {loc} offers short {short} but --help gives {want or 'none'}")
    if want and want not in got:
        failures.append(f"fish {flag}: line at {loc} lacks its --help short -o {want[1:]}")
for flag in sorted(set(fish_longs) - set(opts)):
    failures.append(f"fish {flag}: line at {fish_longs[flag]} is not a --help option")
for flag in sorted(set(opts) - set(fish_longs)):
    failures.append(f"fish {flag}: --help option has no -l line in completions/cleaner.fish")
for failure in failures:
    print(failure)
sys.exit(1 if failures else 0)
COMP_DESC_PY
) || comp_desc_rc=$?
if [[ "$comp_desc_rc" -ne 0 ]]; then
  echo -e "${RED}FAIL: completion descriptions or value arity drifted from --help:${NC}"
  printf '  %s\n' "$comp_desc_out"
  exit 1
fi
# Functional bash check from an empty directory, so file-valued options offer nothing:
# a value option must never offer an option name as its value, and a flag without a
# value (or --log, whose FILE is optional) must let the next option complete.
comp_empty_cwd="$TEST_ENV_DIR/comp_empty_cwd"
mkdir -p "$comp_empty_cwd"
comp_arity_failed=$(
  cd "$comp_empty_cwd" || exit 1
  # The completion file is syntax-checked with bash -n above.
  # shellcheck source=/dev/null
  source "$comp_file"
  comp_required_count=0
  comp_none_count=0
  while read -r comp_kind comp_opt; do
    case "$comp_kind" in
      R)
        comp_required_count=$((comp_required_count + 1))
        for comp_cur in "" -; do
          COMP_WORDS=(cleaner "$comp_opt" "$comp_cur")
          COMP_CWORD=2
          HOME="$MOCK_HOME" _cleaner 2> /dev/null
          for comp_reply in "${COMPREPLY[@]}"; do
            if [[ "$comp_reply" == -* ]]; then
              printf ' bash %s(value "%s" offered %s)' "$comp_opt" "$comp_cur" "$comp_reply"
              break
            fi
          done
        done
        ;;
      N|O)
        [[ "$comp_kind" == N ]] && comp_none_count=$((comp_none_count + 1))
        COMP_WORDS=(cleaner "$comp_opt" --dry)
        COMP_CWORD=2
        HOME="$MOCK_HOME" _cleaner 2> /dev/null
        [[ "${COMPREPLY[*]}" == "--dry-run" ]] || printf ' bash %s(--dry gave "%s")' "$comp_opt" "${COMPREPLY[*]}"
        ;;
    esac
  done < "$comp_arity_lists"
  (( comp_required_count > 0 && comp_none_count > 0 )) || printf ' arity-lists(empty: %s required, %s none)' "$comp_required_count" "$comp_none_count"
)
if [[ -n "$comp_arity_failed" ]]; then
  echo -e "${RED}FAIL: bash completion value arity does not match --help:$comp_arity_failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: zsh and fish descriptions equal --help, and zsh, fish and bash value arity matches each --help placeholder.${NC}"
if ! (
  # The completion file is syntax-checked with bash -n above.
  # shellcheck source=/dev/null
  source "$comp_file"
  COMP_WORDS=(cleaner -r "")
  COMP_CWORD=2
  HOME="$MOCK_HOME" _cleaner
  [[ "${COMPREPLY[*]}" == "safe medium danger" ]] || exit 1

  COMP_WORDS=(cleaner --log-format "")
  COMP_CWORD=2
  HOME="$MOCK_HOME" _cleaner
  [[ "${COMPREPLY[*]}" == "text json" ]] || exit 1

  COMP_WORDS=(cleaner --log-format j)
  COMP_CWORD=2
  HOME="$MOCK_HOME" _cleaner
  [[ "${COMPREPLY[*]}" == "json" ]] || exit 1

  COMP_WORDS=(cleaner --ri)
  COMP_CWORD=1
  HOME="$MOCK_HOME" _cleaner
  [[ "${COMPREPLY[*]}" == "--risk" ]] || exit 1

  COMP_WORDS=(cleaner --restore "")
  COMP_CWORD=2
  HOME="$MOCK_HOME" _cleaner
  [[ "${COMPREPLY[*]}" == "latest" ]] || exit 1

  COMP_WORDS=(cleaner --purge-sessions "")
  COMP_CWORD=2
  HOME="$MOCK_HOME" _cleaner
  [[ "${COMPREPLY[*]}" == "latest all older-than: max-size: free-goal: keep-latest:" ]] || exit 1

  echo -e "\n${BOLD}Test Case: Bash Quarantine Session Completion${NC}"
  mkdir -p "$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-10-18_12-34-56/nested" "$TEST_ENV_DIR/bash_sym_session_target"
  touch "$MOCK_HOME/.cache/linux-cleaner/quarantine/not-a-session"
  ln -s "$TEST_ENV_DIR/bash_sym_session_target" "$MOCK_HOME/.cache/linux-cleaner/quarantine/sym-session"
  bash_sym_home="$TEST_ENV_DIR/bash_sym_quarantine_home"
  rm -rf "$bash_sym_home"
  mkdir -p "$bash_sym_home/.cache/linux-cleaner"
  ln -s "$MOCK_HOME/.cache/linux-cleaner/quarantine" "$bash_sym_home/.cache/linux-cleaner/quarantine"
  for session_option in --restore --purge-sessions --hold-session --release-session; do
    COMP_CWORD=2
    COMP_WORDS=(cleaner "$session_option" "")
    HOME="$MOCK_HOME" _cleaner
    if [[ "$session_option" != --purge-sessions ]]; then
      [[ "${COMPREPLY[*]}" == "latest 2026-10-18_12-34-56" ]] || exit 1
    else
      [[ "${COMPREPLY[*]}" == "latest all older-than: max-size: free-goal: keep-latest: 2026-10-18_12-34-56" ]] || exit 1
    fi
    COMP_WORDS=(cleaner "$session_option" 2026-)
    HOME="$MOCK_HOME" _cleaner
    [[ "${COMPREPLY[*]}" == "2026-10-18_12-34-56" ]] || exit 1
    for skipped_prefix in missing not- sym-; do
      COMP_WORDS=(cleaner "$session_option" "$skipped_prefix")
      HOME="$MOCK_HOME" _cleaner
      [[ ${#COMPREPLY[@]} -eq 0 ]] || exit 1
    done
    COMP_WORDS=(cleaner "$session_option" "")
    HOME="$bash_sym_home" _cleaner
    if [[ "$session_option" != --purge-sessions ]]; then
      [[ "${COMPREPLY[*]}" == "latest" ]] || exit 1
    else
      [[ "${COMPREPLY[*]}" == "latest all older-than: max-size: free-goal: keep-latest:" ]] || exit 1
    fi
    COMP_WORDS=(cleaner "$session_option" 2026-)
    HOME="$bash_sym_home" _cleaner
    [[ ${#COMPREPLY[@]} -eq 0 ]] || exit 1
  done
  rm -rf "$bash_sym_home" "$TEST_ENV_DIR/bash_sym_session_target" "$MOCK_HOME/.cache/linux-cleaner/quarantine/sym-session"
  (
    shopt -s failglob
    shopt -u dotglob nullglob
    failglob_before=$(shopt -p failglob dotglob nullglob || true)
    failglob_home="$TEST_ENV_DIR/failglob_empty_home"
    mkdir -p "$failglob_home"
    COMP_WORDS=(cleaner --restore "")
    COMP_CWORD=2
    HOME="$failglob_home" _cleaner
    [[ "${COMPREPLY[*]}" == "latest" ]] || exit 1
    [[ "$(shopt -p failglob dotglob nullglob || true)" == "$failglob_before" ]] || exit 1

    # An existing empty quarantine directory triggers the literal glob under failglob:
    # selectors must still be offered and caller shopts must remain unchanged.
    mkdir -p "$failglob_home/.cache/linux-cleaner/quarantine"
    COMP_WORDS=(cleaner --restore "")
    COMP_CWORD=2
    HOME="$failglob_home" _cleaner
    [[ "${COMPREPLY[*]}" == "latest" ]] || exit 1
    [[ "$(shopt -p failglob dotglob nullglob || true)" == "$failglob_before" ]] || exit 1

    COMP_WORDS=(cleaner --purge-sessions "")
    COMP_CWORD=2
    HOME="$failglob_home" _cleaner
    [[ "${COMPREPLY[*]}" == "latest all older-than: max-size: free-goal: keep-latest:" ]] || exit 1
    [[ "$(shopt -p failglob dotglob nullglob || true)" == "$failglob_before" ]] || exit 1

    COMP_WORDS=(cleaner --restore "")
    COMP_CWORD=2
    HOME="$MOCK_HOME" _cleaner
    [[ "${COMPREPLY[*]}" == "latest 2026-10-18_12-34-56" ]] || exit 1
    [[ "$(shopt -p failglob dotglob nullglob || true)" == "$failglob_before" ]] || exit 1
    rm -rf "$failglob_home"
  ) || exit 1
  echo -e "${GREEN}PASS: bash completes immediate quarantine session names and preserves selectors with no quarantine directory.${NC}"

  COMP_WORDBREAKS=$' \t\n"\'><=;|&(:'
  COMP_WORDS=(cleaner --purge-sessions older-than :)
  COMP_CWORD=3
  HOME="$MOCK_HOME" _cleaner
  [[ ${#COMPREPLY[@]} -eq 0 ]] || exit 1

  COMP_WORDS=(cleaner --log --qu)
  COMP_CWORD=2
  HOME="$MOCK_HOME" _cleaner
  [[ "${COMPREPLY[*]}" == "--quiet" ]] || exit 1

  COMP_WORDS=(cleaner --log "$comp_file")
  COMP_CWORD=2
  HOME="$MOCK_HOME" _cleaner
  [[ "${COMPREPLY[*]}" == "$comp_file" ]] || exit 1

  COMP_WORDS=(cleaner --only-path "$comp_file")
  COMP_CWORD=2
  HOME="$MOCK_HOME" _cleaner
  [[ "${COMPREPLY[*]}" == "$comp_file" ]] || exit 1

  COMP_WORDS=(cleaner --min-age "")
  COMP_CWORD=2
  HOME="$MOCK_HOME" _cleaner
  [[ ${#COMPREPLY[@]} -eq 0 ]] || exit 1

  COMP_WORDS=(cleaner --action-timeout "")
  COMP_CWORD=2
  HOME="$MOCK_HOME" _cleaner
  [[ ${#COMPREPLY[@]} -eq 0 ]] || exit 1

  COMP_WORDS=(cleaner --max-duration "")
  COMP_CWORD=2
  HOME="$MOCK_HOME" _cleaner
  [[ ${#COMPREPLY[@]} -eq 0 ]] || exit 1

  COMP_WORDS=(cleaner --free-goal "")
  COMP_CWORD=2
  HOME="$MOCK_HOME" _cleaner
  [[ ${#COMPREPLY[@]} -eq 0 ]] || exit 1

  COMP_WORDS=(cleaner --min-interval "")
  COMP_CWORD=2
  HOME="$MOCK_HOME" _cleaner
  [[ ${#COMPREPLY[@]} -eq 0 ]] || exit 1

  # File-valued options must ask readline to treat replies as filenames, so a
  # directory gets a trailing slash and special characters are quoted.
  # shellcheck disable=SC2329  # invoked indirectly by _cleaner
  compopt() { compopt_calls+=("$*"); }
  for file_option in -c --config --env-file --exclude-from --log --only-path --exclude-path --min-free-path; do
    compopt_calls=()
    COMP_WORDS=(cleaner "$file_option" "$comp_file")
    COMP_CWORD=2
    HOME="$MOCK_HOME" _cleaner
    [[ " ${compopt_calls[*]} " == *" -o filenames "* ]] || exit 1
  done
  for word_option in -r --restore --check-health --log-format; do
    compopt_calls=()
    COMP_WORDS=(cleaner "$word_option" "")
    COMP_CWORD=2
    HOME="$MOCK_HOME" _cleaner
    [[ " ${compopt_calls[*]} " != *"filenames"* ]] || exit 1
  done
  # A seconds value follows --check-health: no option names, even after a dash.
  for seconds_prefix in "" -; do
    COMP_WORDS=(cleaner --report --check-health "$seconds_prefix")
    COMP_CWORD=3
    HOME="$MOCK_HOME" _cleaner
    [[ ${#COMPREPLY[@]} -eq 0 ]] || exit 1
  done
  unset -f compopt
); then
  echo -e "${RED}FAIL: completions/cleaner.bash functional completion check failed.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: completions/cleaner.bash passes bash -n, covers all --help options, and completes flags and values.${NC}"

echo -e "\n${BOLD}Test Case: Bash Completion Whitespace After Colon And IFS${NC}"
if ! (
  # shellcheck source=/dev/null
  source "$comp_file"
  COMP_WORDBREAKS=$' \t\n"\'><=;|&(:'

  COMP_LINE="cleaner --only foo: --dr"
  COMP_POINT=${#COMP_LINE}
  COMP_WORDS=(cleaner --only foo : --dr)
  COMP_CWORD=4
  HOME="$MOCK_HOME" _cleaner
  [[ "${COMPREPLY[*]}" == "--dry-run" ]] || exit 1

  COMP_LINE="cleaner --purge-sessions older-than: --dr"
  COMP_POINT=${#COMP_LINE}
  COMP_WORDS=(cleaner --purge-sessions older-than : --dr)
  COMP_CWORD=4
  HOME="$MOCK_HOME" _cleaner
  [[ "${COMPREPLY[*]}" == "--dry-run" ]] || exit 1

  COMP_LINE="cleaner --only foo: "
  COMP_POINT=${#COMP_LINE}
  COMP_WORDS=(cleaner --only foo : "")
  COMP_CWORD=4
  HOME="$MOCK_HOME" _cleaner
  [[ " ${COMPREPLY[*]} " == *" --dry-run "* ]] || exit 1

  COMP_LINE="cleaner --only foo :"
  COMP_POINT=${#COMP_LINE}
  COMP_WORDS=(cleaner --only foo :)
  COMP_CWORD=3
  HOME="$MOCK_HOME" _cleaner
  [[ ${#COMPREPLY[@]} -eq 0 ]] || exit 1

  COMP_LINE="cleaner --only -c:val"
  COMP_POINT=${#COMP_LINE}
  COMP_WORDS=(cleaner --only -c : val)
  COMP_CWORD=4
  HOME="$MOCK_HOME" _cleaner
  [[ ${#COMPREPLY[@]} -eq 0 ]] || exit 1

  unset COMP_LINE COMP_POINT
  for bad_ifs in ':' $'\n'; do
    IFS="$bad_ifs"
    COMP_WORDS=(cleaner --ri)
    COMP_CWORD=1
    HOME="$MOCK_HOME" _cleaner
    [[ ${#COMPREPLY[@]} -eq 1 && "${COMPREPLY[0]}" == "--risk" ]] || exit 1

    COMP_WORDS=(cleaner -r "")
    COMP_CWORD=2
    HOME="$MOCK_HOME" _cleaner
    [[ ${#COMPREPLY[@]} -eq 3 && "${COMPREPLY[0]}" == "safe" && "${COMPREPLY[1]}" == "medium" && "${COMPREPLY[2]}" == "danger" ]] || exit 1

    COMP_WORDS=(cleaner --purge-sessions ol)
    COMP_CWORD=2
    HOME="$MOCK_HOME" _cleaner
    [[ ${#COMPREPLY[@]} -eq 1 && "${COMPREPLY[0]}" == "older-than:" ]] || exit 1
  done
); then
  echo -e "${RED}FAIL: completions/cleaner.bash merged across whitespace after colon or failed under non-default IFS.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: completions/cleaner.bash respects whitespace boundaries after colons and isolates caller IFS.${NC}"

echo -e "\n${BOLD}Test Case: Bash Completion Tilde Escaped And Quoted Colon Paths${NC}"
if ! (
  comp_tilde_home="$TEST_ENV_DIR/comp_tilde_home"
  comp_colon_work="$TEST_ENV_DIR/comp_colon_work"
  rm -rf "$comp_tilde_home" "$comp_colon_work"
  mkdir -p "$comp_tilde_home/my:dir" "$comp_tilde_home/my dir:sub" "$comp_colon_work/dir with space" "$comp_colon_work/a:dir"
  : > "$comp_colon_work/dir with space/x:y z.conf"
  : > "$comp_colon_work/dir with space/x:y 2.conf"
  : > "$comp_colon_work/a:b1.conf"
  : > "$comp_colon_work/a:b2.conf"
  : > "$comp_colon_work/a:b:c1.conf"
  # Bash also splits COMP_WORDS on unquoted '=' and '@' (default COMP_WORDBREAKS).
  mkdir -p "$comp_colon_work/k=v dir"
  : > "$comp_colon_work/a=b1.conf"
  : > "$comp_colon_work/a=b2.conf"
  : > "$comp_colon_work/user@host.conf"
  : > "$comp_colon_work/k=v dir/x.conf"

  # Direct _cleaner check for tilde-prefixed colon directory trailing slash and nospace.
  # shellcheck source=/dev/null
  source "$comp_file"
  COMP_WORDBREAKS=$' \t\n"\'><=;|&(:'
  # shellcheck disable=SC2329  # invoked indirectly by _cleaner
  compopt() { colon_compopt_calls+=("$*"); }
  colon_compopt_calls=()
  tilde_tok='~'
  COMP_WORDS=(cleaner -c "${tilde_tok}/my" : d)
  COMP_LINE="cleaner -c ${tilde_tok}/my:d"
  COMP_POINT=${#COMP_LINE}
  COMP_CWORD=4
  HOME="$comp_tilde_home" _cleaner
  [[ "${COMPREPLY[*]}" == "dir/" ]] || exit 1
  [[ " ${colon_compopt_calls[*]} " == *" -o nospace "* ]] || exit 1
  unset -f compopt

  # Real interactive bash PTY check covering readline dequoting on escaped/quoted colons and ~/ dirs.
  python3 - "$comp_file" "$comp_tilde_home" "$comp_colon_work" <<'BASH_COLON_PTY'
import os, pathlib, pty, select, subprocess, sys, time

comp_file, comp_home, comp_work = sys.argv[1:]
master, slave = pty.openpty()
env = os.environ.copy()
env["TERM"] = "dumb"
env["PS1"] = "P> "
env["HOME"] = comp_home
env["INPUTRC"] = "/dev/null"
env["COMP_OUT"] = str(pathlib.Path(comp_work) / ".comp_out")
env["OPT_OUT"] = str(pathlib.Path(comp_work) / ".opt_out")
p = subprocess.Popen(
    ["bash", "--norc", "--noprofile", "-i"],
    cwd=comp_work,
    stdin=slave, stdout=slave, stderr=slave, env=env, close_fds=True,
)
os.close(slave)

def drain(timeout=0.35):
    end = time.time() + timeout
    while time.time() < end:
        r, _, _ = select.select([master], [], [], 0.05)
        if r:
            try:
                chunk = os.read(master, 4096)
            except OSError:
                break
            if not chunk:
                break
            end = time.time() + 0.05

try:
    drain(0.5)
    os.write(master, f'source "{comp_file}"\n'.encode())
    os.write(master, b'_wrap() { local _co=(); compopt() { _co+=("$*"); }; _cleaner; printf "%s\\n" "${_co[@]}" > "$OPT_OUT"; printf "%s\\n" "${COMPREPLY[@]}" > "$COMP_OUT"; }\ncomplete -F _wrap cleaner\n')
    drain(0.3)

    cases = [
        (b"cleaner -c ~/my:d", ["dir/"], "-o nospace"),
        (b"cleaner -c ~/my\\ dir:s", ["sub/"], "-o nospace"),
        (b"cleaner -c dir\\ with\\ space/x:y\\ z", ["y z.conf"], None),
        (b"cleaner -c dir\\ with\\ space/x:y", ["y 2.conf", "y z.conf"], None),
        (b'cleaner -c "a":b1', ["b1.conf"], None),
        (b'cleaner -c "dir with space/x:y', ["dir with space/x:y 2.conf", "dir with space/x:y z.conf"], None),
        (b"cleaner -c a\\:d", ["a:dir"], None),
        (b"cleaner -c a\\:b:c", ["c1.conf"], None),
        (b"cleaner -c a=b", ["b1.conf", "b2.conf"], None),
        (b"cleaner -c a=b1", ["b1.conf"], None),
        (b"cleaner -c user@h", ["host.conf"], None),
        (b"cleaner --only-path a=b", ["b1.conf", "b2.conf"], None),
        (b"cleaner -c k=v\\ dir/", ["v dir/x.conf"], None),
        (b'cleaner -c "a=b', ["a=b1.conf", "a=b2.conf"], None),
        (b"cleaner -c a\\=b", ["a=b1.conf", "a=b2.conf"], None),
    ]
    out_path = pathlib.Path(env["COMP_OUT"])
    opt_path = pathlib.Path(env["OPT_OUT"])
    for typed, exp_replies, exp_opt in cases:
        out_path.unlink(missing_ok=True)
        opt_path.unlink(missing_ok=True)
        os.write(master, typed + b"\t")
        deadline = time.time() + 5.0
        while not out_path.exists() and time.time() < deadline:
            drain(0.05)
        assert out_path.exists(), f"Timed out waiting for completion output on {typed!r}"
        replies = sorted(line for line in out_path.read_text(encoding="utf-8").splitlines() if line)
        assert replies == sorted(exp_replies), (typed, replies, exp_replies)
        if exp_opt:
            opts = opt_path.read_text(encoding="utf-8") if opt_path.exists() else ""
            assert exp_opt in opts, (typed, opts, exp_opt)
        os.write(master, b"\x15")
        drain(0.1)
finally:
    os.write(master, b"exit\n")
    drain(0.2)
    os.close(master)
    p.wait(timeout=5)
BASH_COLON_PTY
); then
  echo -e "${RED}FAIL: completions/cleaner.bash failed tilde, backslash-escaped, or quoted colon, '=' or '@' path completion.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: completions/cleaner.bash preserves directory slashes on ~/ colon paths and strips dequoted colon prefixes accurately.${NC}"

# All three names share a completion prefix. Only the spaced name is a valid session.
make_spaced_and_newline_sessions() {
  local base="$1/.cache/linux-cleaner/quarantine"
  mkdir -p "$base/my session" "$base/"$'my\nsplit' "$base/"$'my trailing\n'
}

# Zsh and fish completion functional test: the zsh --purge-sessions selectors must
# complete (an unescaped ':' in the _arguments spec made zsh report a parse error and
# offer nothing), the prefix selectors must not gain a trailing space, and fish must
# not offer file names for options whose value is a pattern, size or number.
echo -e "\n${BOLD}Test Case: Zsh and Fish Completion Functional Check${NC}"
setup_mock_env
mkdir -p "$TEST_ENV_DIR/comp_fn" "$TEST_ENV_DIR/comp_work"
cp "$SCRIPT_DIR/completions/_cleaner" "$TEST_ENV_DIR/comp_fn/_cleaner"
touch "$TEST_ENV_DIR/comp_work/comp_file.txt"
if command -v zsh > /dev/null 2>&1; then
  # Drive a real interactive zsh through zpty: type the line, press TAB, then a
  # widget writes $BUFFER to a file, so the result does not depend on screen output.
  cat > "$TEST_ENV_DIR/zsh_comp_probe.zsh" <<'ZSH_PROBE'
fndir=$1 out=$2 line=$3
zmodload zsh/zpty || exit 2
zpty z zsh -f -i
zpty -w z "fpath=($fndir \$fpath); autoload -U compinit; compinit -u -D 2>/dev/null"
zpty -w z "dumpbuf() { print -r -- \"<\$BUFFER>\" > ${(q)out} }; zle -N dumpbuf; bindkey '^X' dumpbuf"
zpty -w -n z "${line}"$'\t'$'\x18'
for i in {1..100}; do [[ -s $out ]] && break; sleep 0.1; done
zpty -d z
[[ -s $out ]]
ZSH_PROBE
  make_spaced_and_newline_sessions "$MOCK_HOME"
  zsh_comp_failed=""
  for zcase in "ol|<cleaner --purge-sessions older-than:>" "ma|<cleaner --purge-sessions max-size:>" \
               "fr|<cleaner --purge-sessions free-goal:>" "ke|<cleaner --purge-sessions keep-latest:>" \
               "la|<cleaner --purge-sessions latest >" "al|<cleaner --purge-sessions all >" \
               'my|<cleaner --purge-sessions my\ session >'; do
    rm -f "$TEST_ENV_DIR/zsh_comp.out"
    if ! HOME="$MOCK_HOME" timeout 20 zsh -f "$TEST_ENV_DIR/zsh_comp_probe.zsh" "$TEST_ENV_DIR/comp_fn" "$TEST_ENV_DIR/zsh_comp.out" \
           "cleaner --purge-sessions ${zcase%%|*}" > /dev/null 2>&1 \
       || [[ "$(cat "$TEST_ENV_DIR/zsh_comp.out")" != "${zcase#*|}" ]]; then
      zsh_comp_failed+=" ${zcase%%|*}->'$(cat "$TEST_ENV_DIR/zsh_comp.out" 2>/dev/null)'"
    fi
  done
  if [[ -n "$zsh_comp_failed" ]]; then
    echo -e "${RED}FAIL: zsh did not complete the --purge-sessions selectors:$zsh_comp_failed.${NC}"
    exit 1
  fi
  echo -e "${GREEN}PASS: zsh completes the --purge-sessions selectors, without a space after older-than:, max-size:, free-goal:, and keep-latest:.${NC}"
  echo -e "\n${BOLD}Test Case: Zsh Quarantine Session Completion${NC}"
  mkdir -p "$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-10-18_12-34-56/nested" "$TEST_ENV_DIR/zsh_sym_session_target"
  touch "$MOCK_HOME/.cache/linux-cleaner/quarantine/not-a-session"
  ln -s "$TEST_ENV_DIR/zsh_sym_session_target" "$MOCK_HOME/.cache/linux-cleaner/quarantine/sym-session"
  zsh_sym_home="$TEST_ENV_DIR/zsh_sym_quarantine_home"
  rm -rf "$zsh_sym_home"
  mkdir -p "$zsh_sym_home/.cache/linux-cleaner"
  ln -s "$MOCK_HOME/.cache/linux-cleaner/quarantine" "$zsh_sym_home/.cache/linux-cleaner/quarantine"
  for session_option in --restore --purge-sessions --hold-session --release-session; do
    rm -f "$TEST_ENV_DIR/zsh_comp.out"
    if ! HOME="$MOCK_HOME" timeout 20 zsh -f "$TEST_ENV_DIR/zsh_comp_probe.zsh" "$TEST_ENV_DIR/comp_fn" "$TEST_ENV_DIR/zsh_comp.out" \
           "cleaner $session_option 2026-" > /dev/null 2>&1 \
       || [[ "$(cat "$TEST_ENV_DIR/zsh_comp.out")" != "<cleaner $session_option 2026-10-18_12-34-56 >" ]]; then
      echo -e "${RED}FAIL: zsh did not complete a quarantine session name for $session_option.${NC}"
      exit 1
    fi
    for skipped_prefix in not- sym-; do
      rm -f "$TEST_ENV_DIR/zsh_comp.out"
      if ! HOME="$MOCK_HOME" timeout 20 zsh -f "$TEST_ENV_DIR/zsh_comp_probe.zsh" "$TEST_ENV_DIR/comp_fn" "$TEST_ENV_DIR/zsh_comp.out" \
             "cleaner $session_option $skipped_prefix" > /dev/null 2>&1 \
         || [[ "$(cat "$TEST_ENV_DIR/zsh_comp.out")" != "<cleaner $session_option $skipped_prefix>" ]]; then
        echo -e "${RED}FAIL: zsh completed non-session entry ($skipped_prefix) for $session_option: $(cat "$TEST_ENV_DIR/zsh_comp.out" 2>/dev/null).${NC}"
        exit 1
      fi
    done
    rm -f "$TEST_ENV_DIR/zsh_comp.out"
    if ! HOME="$zsh_sym_home" timeout 20 zsh -f "$TEST_ENV_DIR/zsh_comp_probe.zsh" "$TEST_ENV_DIR/comp_fn" "$TEST_ENV_DIR/zsh_comp.out" \
           "cleaner $session_option 2026-" > /dev/null 2>&1 \
       || [[ "$(cat "$TEST_ENV_DIR/zsh_comp.out")" != "<cleaner $session_option 2026->" ]]; then
      echo -e "${RED}FAIL: zsh followed symlinked quarantine base for $session_option: $(cat "$TEST_ENV_DIR/zsh_comp.out" 2>/dev/null).${NC}"
      exit 1
    fi
  done
  rm -rf "$zsh_sym_home" "$TEST_ENV_DIR/zsh_sym_session_target"
  echo -e "${GREEN}PASS: zsh completes real quarantine session directories only and refuses symlinked bases/sessions.${NC}"
else
  echo -e "${GREEN}PASS (skipped): zsh is not installed; cannot run the zsh completion check.${NC}"
fi
if command -v fish > /dev/null 2>&1; then
  echo -e "\n${BOLD}Test Case: Fish Quarantine Session Completion${NC}"
  rm -rf "$MOCK_HOME/.cache/linux-cleaner/quarantine" "$TEST_ENV_DIR/fish_sym_session_target" "$TEST_ENV_DIR/fish_real_quarantine"
  for session_layout in absent present symlink_base; do
    if [[ "$session_layout" == present ]]; then
      make_spaced_and_newline_sessions "$MOCK_HOME"
      mkdir -p "$MOCK_HOME/.cache/linux-cleaner/quarantine/2026-10-18_12-34-56/nested" "$TEST_ENV_DIR/fish_sym_session_target"
      touch "$MOCK_HOME/.cache/linux-cleaner/quarantine/not-a-session"
      ln -s "$TEST_ENV_DIR/fish_sym_session_target" "$MOCK_HOME/.cache/linux-cleaner/quarantine/sym-session"
    elif [[ "$session_layout" == symlink_base ]]; then
      rm -rf "$MOCK_HOME/.cache/linux-cleaner/quarantine"
      mkdir -p "$TEST_ENV_DIR/fish_real_quarantine/2026-10-18_12-34-56/nested" "$MOCK_HOME/.cache/linux-cleaner"
      ln -s "$TEST_ENV_DIR/fish_real_quarantine" "$MOCK_HOME/.cache/linux-cleaner/quarantine"
    fi
    # The single-quoted script is expanded by fish.
    # shellcheck disable=SC2016
    if ! HOME="$MOCK_HOME" XDG_CONFIG_HOME="$TEST_ENV_DIR/fish_cfg" XDG_DATA_HOME="$TEST_ENV_DIR/fish_data" \
         fish --no-config -c '
      source "$argv[1]"
      for option in --restore --purge-sessions --hold-session --release-session
        set expected latest
        if test "$option" = --purge-sessions
          set -a expected all older-than: max-size: free-goal: keep-latest:
        end
        if test "$argv[2]" = present
          set -a expected 2026-10-18_12-34-56 "my session"
        end
        set candidates (string split -f 1 \t -- (complete -C "cleaner $option "))
        test (count $candidates) -eq (count $expected); or exit 1
        for candidate in $expected
          contains -- "$candidate" $candidates; or exit 1
        end
        if test "$argv[2]" = present
          set candidates (string split -f 1 \t -- (complete -C "cleaner $option 2026-"))
          test "$candidates" = 2026-10-18_12-34-56; or exit 1
          test (count (complete -C "cleaner $option not-")) -eq 0; or exit 1
          test (count (complete -C "cleaner $option sym-")) -eq 0; or exit 1
        else if test "$argv[2]" = symlink_base
          test (count (complete -C "cleaner $option 2026-")) -eq 0; or exit 1
        end
      end
    ' -- "$fish_comp_file" "$session_layout"; then
      echo -e "${RED}FAIL: fish quarantine session completion failed with $session_layout quarantine directory.${NC}"
      exit 1
    fi
  done
  rm -rf "$MOCK_HOME/.cache/linux-cleaner/quarantine" "$TEST_ENV_DIR/fish_sym_session_target" "$TEST_ENV_DIR/fish_real_quarantine"
  echo -e "${GREEN}PASS: fish completes only real immediate quarantine directories and refuses symlinked bases/sessions.${NC}"
  fish_comp_failed=""
  for fcase in --exclude --only --only-exact --only-target --only-target-exact --exclude-target --exclude-target-exact --lock-wait --check-health \
               --min-reclaim --max-reclaim --min-free --free-goal --min-interval --min-age --action-timeout --max-duration --trash-keep-days --trash-max-size --trash-keep-latest --trash-free-goal --log-max-size; do
    if [[ -n "$(cd "$TEST_ENV_DIR/comp_work" && XDG_CONFIG_HOME="$TEST_ENV_DIR/fish_cfg" XDG_DATA_HOME="$TEST_ENV_DIR/fish_data" \
                 fish --no-config -c "set -p fish_complete_path $SCRIPT_DIR/completions; complete -C 'cleaner $fcase '" 2>&1)" ]]; then
      fish_comp_failed+=" $fcase"
    fi
  done
  # cleaner takes no positional arguments, so a bare word must not complete files.
  if grep -q 'comp_file.txt' < <(cd "$TEST_ENV_DIR/comp_work" && XDG_CONFIG_HOME="$TEST_ENV_DIR/fish_cfg" XDG_DATA_HOME="$TEST_ENV_DIR/fish_data" \
        fish --no-config -c "set -p fish_complete_path $SCRIPT_DIR/completions; complete -C 'cleaner '"); then
    fish_comp_failed+=" bare-argument(file offered)"
  fi
  for file_option in --config --env-file --exclude-from --log --min-free-path; do
    if ! grep -qx 'comp_file.txt' < <(cd "$TEST_ENV_DIR/comp_work" && XDG_CONFIG_HOME="$TEST_ENV_DIR/fish_cfg" XDG_DATA_HOME="$TEST_ENV_DIR/fish_data" \
            fish --no-config -c "set -p fish_complete_path $SCRIPT_DIR/completions; complete -C 'cleaner $file_option '"); then
      fish_comp_failed+=" $file_option(no file offered)"
    fi
  done
  if ! grep -qx 'comp_file.txt' < <(cd "$TEST_ENV_DIR/comp_work" && XDG_CONFIG_HOME="$TEST_ENV_DIR/fish_cfg" XDG_DATA_HOME="$TEST_ENV_DIR/fish_data" \
          fish --no-config -c "set -p fish_complete_path $SCRIPT_DIR/completions; complete -C 'cleaner --only-path '"); then
    fish_comp_failed+=" --only-path(no file offered)"
  fi
  # The flag-presence drift check cannot see a risk level dropped from the value list.
  if [[ "$(XDG_CONFIG_HOME="$TEST_ENV_DIR/fish_cfg" XDG_DATA_HOME="$TEST_ENV_DIR/fish_data" \
            fish --no-config -c "set -p fish_complete_path $SCRIPT_DIR/completions; complete -C 'cleaner --risk '" \
          | cut -f1 | sort | tr '\n' ' ')" != "danger medium safe " ]]; then
    fish_comp_failed+=" --risk(values)"
  fi
  if [[ "$(XDG_CONFIG_HOME="$TEST_ENV_DIR/fish_cfg" XDG_DATA_HOME="$TEST_ENV_DIR/fish_data" \
            fish --no-config -c "set -p fish_complete_path $SCRIPT_DIR/completions; complete -C 'cleaner --log-format '" \
          | cut -f1 | sort | tr '\n' ' ')" != "json text " ]]; then
    fish_comp_failed+=" --log-format(values)"
  fi
  if [[ -n "$fish_comp_failed" ]]; then
    echo -e "${RED}FAIL: fish completion offered file names for bare arguments or value options, none for --config/--log/--only-path, or the wrong --risk levels:$fish_comp_failed.${NC}"
    exit 1
  fi
  echo -e "${GREEN}PASS: fish offers no file names for bare arguments or pattern, size and number values, still offers files for --config, --log and --only-path, and completes every --risk level.${NC}"
else
  echo -e "${GREEN}PASS (skipped): fish is not installed; cannot run the fish completion check.${NC}"
fi

# Completion edge cases: bash quotes a session name that holds a space and still lists
# sessions when HOME contains a quote; fish never suggests bundled short options, which
# cleaner's exact-token parser rejects.
echo -e "\n${BOLD}Test Case: Completion Quoting And Short Options${NC}"
setup_mock_env
cq_home="$TEST_ENV_DIR/o'q home"
make_spaced_and_newline_sessions "$cq_home"
mkdir -p "$cq_home/.cache/linux-cleaner/quarantine/20260101-000000-1"
cq_out=$(HOME="$cq_home" bash -c 'source "$1"; for w in my "my\\ " 2026; do COMP_WORDS=(cleaner --restore "$w"); COMP_CWORD=2; COMP_LINE="cleaner --restore $w"; COMP_POINT=${#COMP_LINE}; _cleaner; printf "<%s>" "${COMPREPLY[@]}"; printf "\n"; done' _ "$SCRIPT_DIR/completions/cleaner.bash" 2>&1)
cq_expected=$'<my\\ session>\n<my\\ session>\n<20260101-000000-1>'
cq_fish_ok=true
if command -v fish > /dev/null 2>&1; then
  cq_fish=$(fish --no-config -c "set -p fish_complete_path $SCRIPT_DIR/completions; complete -C 'cleaner -d'" 2>&1 | cut -f1)
  [[ "$cq_fish" == "-d" ]] || cq_fish_ok=false
fi
if [[ "$cq_out" != "$cq_expected" || "$cq_fish_ok" != true ]]; then
  echo -e "${RED}FAIL: bash session completion quoting/HOME handling or fish short-option bundling is wrong.${NC}"
  printf 'bash:\n%s\nfish:\n%s\n' "$cq_out" "${cq_fish:-skipped}"
  exit 1
fi
echo -e "${GREEN}PASS: bash quotes spaced session names and survives a quoted HOME; fish offers no bundled short options.${NC}"

# The functional checks call _cleaner directly, so pin the shipped registrations:
# without them no shell loads the completions for `cleaner` or `./cleaner.sh`.
# install.sh rebuilds a renamed zsh file from `tail -n +2`, so line 1 must stay #compdef.
echo -e "\n${BOLD}Test Case: Completion Files Register cleaner And cleaner.sh${NC}"
reg_failed=""
reg_bash=$(bash --norc -c 'source "$1" && complete -p cleaner && complete -p cleaner.sh' _ "$comp_file" 2>&1) || true
[[ "$reg_bash" == $'complete -F _cleaner cleaner\ncomplete -F _cleaner cleaner.sh' ]] || reg_failed+=" bash"
reg_zsh=$(head -n 1 "$zsh_comp_file")
[[ "$reg_zsh" == "#compdef cleaner cleaner.sh" ]] || reg_failed+=" zsh"
reg_fish=$(command grep -cxF -- 'complete -c cleaner.sh -w cleaner' "$fish_comp_file") || true
[[ "$reg_fish" == 1 ]] || reg_failed+=" fish"
if [[ -n "$reg_failed" ]]; then
  echo -e "${RED}FAIL: the shipped completion files do not register cleaner and cleaner.sh for:$reg_failed.${NC}"
  printf 'bash:\n%s\nzsh line 1: %s\nfish registration lines: %s\n' "$reg_bash" "$reg_zsh" "$reg_fish"
  exit 1
fi
echo -e "${GREEN}PASS: the bash, zsh and fish completion files register cleaner and cleaner.sh.${NC}"

# zsh actions must hand _arguments' description options to compadd, or a matcher-list
# (oh-my-zsh enables case-insensitive matching by default) and group formats skip them.
echo -e "\n${BOLD}Test Case: Zsh Session Actions Pass Description Options${NC}"
zsh_compadd_total=$(grep -o 'compadd ' "$SCRIPT_DIR/completions/_cleaner" | wc -l)
# shellcheck disable=SC2016  # the literal ${expl[@]} text is what is searched for
zsh_compadd_expl=$(grep -o 'compadd "${expl\[@\]}"' "$SCRIPT_DIR/completions/_cleaner" | wc -l)
# shellcheck disable=SC2016  # the literal ${expl[@]} text is what is searched for
if [[ "$zsh_compadd_total" -eq 0 || "$zsh_compadd_total" -ne "$zsh_compadd_expl" ]] \
   || ! grep -q '{compadd "${expl\[@\]}" -- latest' "$SCRIPT_DIR/completions/_cleaner"; then
  echo -e "${RED}FAIL: a zsh compadd action in completions/_cleaner drops \"\${expl[@]}\".${NC}"
  printf 'compadd calls: %s, with expl: %s\n' "$zsh_compadd_total" "$zsh_compadd_expl"
  exit 1
fi
echo -e "${GREEN}PASS: zsh session actions pass \"\${expl[@]}\" to every compadd.${NC}"

# Match stderr directly: run_test_case merges it into stdout's log stream.
echo -e "\n${BOLD}Test Case: Journal Error Priority Line${NC}"
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/uv"
printf 'safe|UV Cache|%s/.cache/uv|Journal priority fixture|0||action:uv_cache_prune\n' "$MOCK_HOME" > "$TEST_ENV_DIR/journal.conf"
cat > "$TEST_ENV_DIR/bin/uv" <<'JOURNAL_UV'
#!/usr/bin/env bash
if [[ "${MOCK_JOURNAL_INTERRUPT:-false}" == true ]]; then
  kill -TERM "$PPID"
fi
exit "${MOCK_JOURNAL_UV_EXIT:-1}"
JOURNAL_UV
chmod +x "$TEST_ENV_DIR/bin/uv"
# stat_failure installs a failing stat stub, so it must stay the last case.
for journal_case in failed unset mismatched success early interrupted preview_due_text preview_due_json preview_skip_text preview_skip_json preview_invalid stat_failure; do
  journal_stderr="$TEST_ENV_DIR/journal_${journal_case}.err"
  : > "$journal_stderr"
  journal_stream=$(stat -L -c '%d:%i' "$journal_stderr")
  journal_expected_exit=1
  journal_expected_lines=1
  journal_expected_text='Cleanup failed: failed=1; targets: UV Cache;'
  journal_uv_exit=1
  journal_risk=safe
  journal_interrupt=false
  journal_args=(--clean --force)
  case "$journal_case" in
    unset) journal_expected_lines=0 ;;
    mismatched) journal_stream=0:0; journal_expected_lines=0 ;;
    success) journal_uv_exit=0; journal_expected_exit=0; journal_expected_lines=0 ;;
    early) journal_risk=bogus; journal_expected_text='Cleanup stopped with exit status 1' ;;
    preview_due_*|preview_skip_*)
      journal_args=(--exit-code)
      [[ "$journal_case" == *_json ]] && journal_args+=(--json)
      journal_expected_exit=2
      journal_expected_lines=0
      if [[ "$journal_case" == preview_skip_* ]]; then
        journal_args+=(--min-reclaim 1G)
        journal_expected_exit=0
      fi
      ;;
    preview_invalid)
      journal_args=(--exit-code)
      journal_risk=bogus
      journal_expected_text='Run stopped with exit status 1 before cleaning.'
      ;;
    interrupted)
      journal_interrupt=true
      journal_expected_exit=143
      journal_expected_text='Cleanup interrupted: SIGTERM'
      ;;
    stat_failure)
      journal_expected_lines=0
      cat > "$TEST_ENV_DIR/bin/stat" <<'JOURNAL_STAT'
#!/usr/bin/env bash
if [[ "$*" == *'/dev/fd/3'* ]]; then
  echo 'stat fixture failure' >&2
  exit 1
fi
real_stat=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v stat)
exec "$real_stat" "$@"
JOURNAL_STAT
      chmod +x "$TEST_ENV_DIR/bin/stat"
      ;;
  esac
  journal_exit=0
  (
    export JOURNAL_STREAM="$journal_stream"
    [[ "$journal_case" != unset ]] || unset JOURNAL_STREAM
    PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
      LINUX_CLEANER_RISK="$journal_risk" MOCK_JOURNAL_UV_EXIT="$journal_uv_exit" \
      MOCK_JOURNAL_INTERRUPT="$journal_interrupt" \
      "$CLEANER_SH" --config "$TEST_ENV_DIR/journal.conf" "${journal_args[@]}"
  ) < /dev/null > "$TEST_ENV_DIR/journal_${journal_case}.log" 2> "$journal_stderr" || journal_exit=$?
  if [[ "$journal_exit" -ne "$journal_expected_exit" ]] \
     || [[ "$(grep -c '^<3>linux-cleaner:' "$journal_stderr" || true)" -ne "$journal_expected_lines" ]] \
     || { [[ "$journal_expected_lines" -eq 1 ]] && ! grep -Fq "<3>linux-cleaner: $journal_expected_text" "$journal_stderr"; } \
     || grep -q 'stat fixture failure' "$journal_stderr"; then
    echo -e "${RED}FAIL: journal priority case $journal_case (exit=$journal_exit).${NC}"
    cat "$journal_stderr" "$TEST_ENV_DIR/journal_${journal_case}.log"
    exit 1
  fi
done
echo -e "${GREEN}PASS: journal errors match stderr, name failures once, and preserve exit statuses.${NC}"

# --notify / LINUX_CLEANER_NOTIFY: send a desktop notification summarizing the
# cleanup result via notify-send, pass --urgency=critical on failed targets,
# ignore dry-runs and runs without the option, tolerate failing/missing
# notifiers without changing exit status, and reject non-cleanup modes.
echo -e "\n${BOLD}Test Case: Notify Cleanup Result${NC}"
setup_mock_env
notify_log="$TEST_ENV_DIR/notify_calls.log"
export MOCK_NOTIFY_LOG="$notify_log"
export MOCK_NOTIFY_EXIT=0
# setup_mock_env rebuilds $TEST_ENV_DIR/bin, so each step reinstalls the stub.
write_notify_stub() {
  cat > "$TEST_ENV_DIR/bin/notify-send" <<'NOTIFY_STUB'
#!/usr/bin/env bash
printf '%s\n---\n' "$*" >> "${MOCK_NOTIFY_LOG:?}"
exit "${MOCK_NOTIFY_EXIT:-0}"
NOTIFY_STUB
  chmod +x "$TEST_ENV_DIR/bin/notify-send"
}
write_notify_stub

# 1. --clean --force --notify records one call whose body starts with "Result: cleaned=" and includes "Reclaimed:".
: > "$notify_log"
if ! run_test_case "Notify Cleanup Result (clean --notify)" 0 "notify_clean.log" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --clean --force --notify \
   || [[ "$(grep -c '^---$' "$notify_log" || true)" -ne 1 ]] \
   || ! grep -q '^--app-name=linux-cleaner linux-cleaner Result: cleaned=' "$notify_log" \
   || ! grep -q '^Reclaimed: ' "$notify_log" \
   || grep -q -- '--urgency=critical' "$notify_log"; then
  echo -e "${RED}FAIL: --clean --force --notify did not record exactly one normal notification with Result: cleaned= and Reclaimed:.${NC}"
  cat "$notify_log" "$TEST_ENV_DIR/notify_clean.log" 2>/dev/null || true
  exit 1
fi

# 2. A run with a failing target passes --urgency=critical.
setup_mock_env
export MOCK_NOTIFY_LOG="$notify_log"
export MOCK_NOTIFY_EXIT=0
write_notify_stub
cat > "$TEST_ENV_DIR/bin/uv" <<'FAIL_UV'
#!/usr/bin/env bash
exit 1
FAIL_UV
chmod +x "$TEST_ENV_DIR/bin/uv"
mkdir -p "$MOCK_HOME/.cache/uv"
printf 'safe|UV Cache|%s/.cache/uv|Failing UV cache|0||action:uv_cache_prune\n' "$MOCK_HOME" > "$TEST_ENV_DIR/notify_fail.conf"
: > "$notify_log"
if ! run_test_case "Notify Cleanup Result (failed target critical)" 1 "notify_fail.log" \
       --config "$TEST_ENV_DIR/notify_fail.conf" --clean --force --notify \
   || [[ "$(grep -c '^---$' "$notify_log" || true)" -ne 1 ]] \
   || ! grep -q '^--app-name=linux-cleaner --urgency=critical linux-cleaner Result: cleaned=0 skipped=0 failed=1 ' "$notify_log" \
   || ! grep -q '^Reclaimed: ' "$notify_log"; then
  echo -e "${RED}FAIL: failing cleanup with --notify did not pass --urgency=critical.${NC}"
  cat "$notify_log" "$TEST_ENV_DIR/notify_fail.log" 2>/dev/null || true
  exit 1
fi

# 3. --dry-run --notify and a run without the flag record nothing.
setup_mock_env
export MOCK_NOTIFY_LOG="$notify_log"
export MOCK_NOTIFY_EXIT=0
write_notify_stub
: > "$notify_log"
if ! run_test_case "Notify Cleanup Result (dry-run --notify)" 0 "notify_dry.log" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run --notify \
   || ! run_test_case "Notify Cleanup Result (clean without --notify)" 0 "notify_off.log" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --clean --force \
   || [[ -s "$notify_log" ]]; then
  echo -e "${RED}FAIL: --dry-run --notify or a run without --notify invoked notify-send.${NC}"
  cat "$notify_log" 2>/dev/null || true
  exit 1
fi

# 4. LINUX_CLEANER_NOTIFY=1 behaves like --notify.
setup_mock_env
export MOCK_NOTIFY_LOG="$notify_log"
export MOCK_NOTIFY_EXIT=0
write_notify_stub
: > "$notify_log"
notify_env_ec=0
LINUX_CLEANER_NOTIFY=1 PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/test_cleaner.conf" --clean --force \
  < /dev/null > "$TEST_ENV_DIR/notify_env.log" 2>&1 || notify_env_ec=$?
if [[ "$notify_env_ec" -ne 0 ]] \
   || [[ "$(grep -c '^---$' "$notify_log" || true)" -ne 1 ]] \
   || ! grep -q '^--app-name=linux-cleaner linux-cleaner Result: cleaned=' "$notify_log"; then
  echo -e "${RED}FAIL: LINUX_CLEANER_NOTIFY=1 did not send the expected notification (ec=$notify_env_ec).${NC}"
  cat "$notify_log" "$TEST_ENV_DIR/notify_env.log" 2>/dev/null || true
  exit 1
fi

# 5. A notify-send stub that exits 1 leaves the exit status 0.
setup_mock_env
export MOCK_NOTIFY_LOG="$notify_log"
export MOCK_NOTIFY_EXIT=1
cat > "$TEST_ENV_DIR/bin/notify-send" <<'NOTIFY_STUB'
#!/usr/bin/env bash
echo "simulated notifier error" >&2
printf '%s\n---\n' "$*" >> "${MOCK_NOTIFY_LOG:?}"
exit "${MOCK_NOTIFY_EXIT:-0}"
NOTIFY_STUB
chmod +x "$TEST_ENV_DIR/bin/notify-send"
: > "$notify_log"
if ! run_test_case "Notify Cleanup Result (stub exits 1)" 0 "notify_stub_fail.log" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --clean --force --notify \
   || [[ "$(grep -c '^---$' "$notify_log" || true)" -ne 1 ]] \
   || grep -q "simulated notifier error" "$TEST_ENV_DIR/notify_stub_fail.log"; then
  echo -e "${RED}FAIL: a failing notify-send stub changed the exit status or leaked output.${NC}"
  cat "$TEST_ENV_DIR/notify_stub_fail.log" 2>/dev/null || true
  exit 1
fi

# 6. --notify with --report exits 1.
if ! run_test_case "Notify Cleanup Result (--notify with --report rejected)" 1 "notify_report.log" \
       --notify --report \
   || ! grep -q "notify applies only to cleanup" "$TEST_ENV_DIR/notify_report.log"; then
  echo -e "${RED}FAIL: --notify with --report did not exit 1 with mode-exclusion error.${NC}"
  cat "$TEST_ENV_DIR/notify_report.log" 2>/dev/null || true
  exit 1
fi

# 7. An inherited LINUX_CLEANER_NOTIFY is ignored by non-cleanup modes.
: > "$notify_log"
for notify_mode in --report --list-sessions; do
  notify_mode_ec=0
  LINUX_CLEANER_NOTIFY=1 PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
    "$CLEANER_SH" "$notify_mode" < /dev/null > "$TEST_ENV_DIR/notify_mode.log" 2>&1 || notify_mode_ec=$?
  if [[ "$notify_mode_ec" -ne 0 || -s "$notify_log" ]]; then
    echo -e "${RED}FAIL: LINUX_CLEANER_NOTIFY=1 broke $notify_mode (ec=$notify_mode_ec) or notified.${NC}"
    cat "$TEST_ENV_DIR/notify_mode.log" "$notify_log" 2>/dev/null || true
    exit 1
  fi
done

# 8. --clean --force --notify --trash --trash-keep-days 0 with failing retention purge records one critical notification with "Retention failed: true".
setup_mock_env
export MOCK_NOTIFY_LOG="$notify_log"
export MOCK_NOTIFY_EXIT=0
write_notify_stub
notify_ret_old="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-01-01_00-00-00"
notify_ret_target="$MOCK_HOME/.cache/notify_ret_target"
mkdir -p "$notify_ret_old" "$notify_ret_target"
printf 'old payload\n' > "$notify_ret_old/payload"
printf 'full|payload|%s/prior|false|%s|%s\n' "$MOCK_HOME" "$(id -u)" "$(id -g)" > "$notify_ret_old/quarantine.meta"
touch -d '10 days ago' "$notify_ret_old"
printf 'target payload\n' > "$notify_ret_target/file"
printf 'safe|Notify Retention Target|%s|notify retention fixture|0||\n' "$notify_ret_target" > "$TEST_ENV_DIR/notify_retention.conf"
export MOCK_NOTIFY_RET_OLD="$notify_ret_old"
cat > "$TEST_ENV_DIR/bin/rm" <<'NOTIFY_RET_RM'
#!/usr/bin/env bash
for arg; do
  # Purge removes the payload entries before the session directory itself.
  [[ "$arg" == "$MOCK_NOTIFY_RET_OLD" || "$arg" == "$MOCK_NOTIFY_RET_OLD"/* ]] && exit 1
done
real_rm=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v rm)
exec "$real_rm" "$@"
NOTIFY_RET_RM
chmod +x "$TEST_ENV_DIR/bin/rm"
: > "$notify_log"
if ! run_test_case "Notify Cleanup Result (retention failure critical)" 1 "notify_retention.log" \
       --config "$TEST_ENV_DIR/notify_retention.conf" --clean --force --notify --trash --trash-keep-days 0 \
   || [[ "$(grep -c '^---$' "$notify_log" || true)" -ne 1 ]] \
   || ! grep -q '^--app-name=linux-cleaner --urgency=critical linux-cleaner Result: cleaned=1 skipped=0 failed=0 ' "$notify_log" \
   || ! grep -qx 'Retention failed: true' "$notify_log"; then
  unset MOCK_NOTIFY_RET_OLD
  echo -e "${RED}FAIL: --clean --force --notify --trash --trash-keep-days 0 with failing retention did not record one critical notification containing 'Retention failed: true'.${NC}"
  cat "$notify_log" "$TEST_ENV_DIR/notify_retention.log" 2>/dev/null || true
  exit 1
fi
unset MOCK_NOTIFY_RET_OLD

# 9. An interrupted cleanup with --notify records one critical notification containing "Interrupted:".
setup_mock_env
export MOCK_NOTIFY_LOG="$notify_log"
export MOCK_NOTIFY_EXIT=0
write_notify_stub
mkdir -p "$MOCK_HOME/.cache/notify_int_target"
printf 'payload\n' > "$MOCK_HOME/.cache/notify_int_target/a.txt"
printf 'safe|Notify Int Target|%s/.cache/notify_int_target|Interrupted notify fixture|0||\n' "$MOCK_HOME" > "$TEST_ENV_DIR/notify_int.conf"
cat > "$TEST_ENV_DIR/bin/rm" <<'NOTIFY_INT_RM'
#!/usr/bin/env bash
real_rm=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v rm)
for arg in "$@"; do
  case "$arg" in
    *notify_int_target*)
      "$real_rm" "$@"
      kill -TERM "$PPID"
      exit 0
      ;;
  esac
done
exec "$real_rm" "$@"
NOTIFY_INT_RM
chmod +x "$TEST_ENV_DIR/bin/rm"
: > "$notify_log"
if ! run_test_case "Notify Cleanup Result (interrupted critical)" 143 "notify_int.log" \
       --config "$TEST_ENV_DIR/notify_int.conf" --clean --force --notify \
   || [[ "$(grep -c '^---$' "$notify_log" || true)" -ne 1 ]] \
   || ! grep -q '^--app-name=linux-cleaner --urgency=critical linux-cleaner Result: cleaned=0 skipped=0 failed=0 ' "$notify_log" \
   || ! grep -qx 'Interrupted: SIGTERM before all targets finished' "$notify_log"; then
  echo -e "${RED}FAIL: interrupted cleanup with --notify did not record one critical notification containing 'Interrupted:'.${NC}"
  cat "$notify_log" "$TEST_ENV_DIR/notify_int.log" 2>/dev/null || true
  exit 1
fi

# 10. A run with notify-send absent from PATH and --notify prints "notify-send is not installed" once on stderr and exits 0.
setup_mock_env
notify_missing_bin="$TEST_ENV_DIR/notify_missing_bin"
mkdir -p "$notify_missing_bin"
for tool in bash basename cat dirname realpath sed du df awk tr id sort find stat date rm mktemp pgrep mkdir mv cp chmod rmdir cut grep flock timeout; do
  if command -v "$tool" >/dev/null 2>&1; then
    ln -s "$(command -v "$tool")" "$notify_missing_bin/$tool"
  fi
done
mkdir -p "$MOCK_HOME/.cache/notify_absent_target"
printf 'payload\n' > "$MOCK_HOME/.cache/notify_absent_target/file"
printf 'safe|Notify Absent Target|%s/.cache/notify_absent_target|Absent notify-send fixture|0||\n' "$MOCK_HOME" > "$TEST_ENV_DIR/notify_absent.conf"
notify_absent_ec=0
PATH="$notify_missing_bin" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/notify_absent.conf" --clean --force --notify \
  < /dev/null > "$TEST_ENV_DIR/notify_absent.out" 2> "$TEST_ENV_DIR/notify_absent.err" || notify_absent_ec=$?
if [[ "$notify_absent_ec" -ne 0 ]] \
   || [[ "$(grep -c 'notify-send is not installed' "$TEST_ENV_DIR/notify_absent.err" || true)" -ne 1 ]] \
   || grep -q 'notify-send is not installed' "$TEST_ENV_DIR/notify_absent.out"; then
  echo -e "${RED}FAIL: --notify without notify-send on PATH did not print 'notify-send is not installed' once on stderr and exit 0 (ec=$notify_absent_ec).${NC}"
  cat "$TEST_ENV_DIR/notify_absent.out" "$TEST_ENV_DIR/notify_absent.err" 2>/dev/null || true
  exit 1
fi

# 11. An opted-in cleanup that exits non-zero before reporting records one critical failure notification; dry-run records nothing.
setup_mock_env
export MOCK_NOTIFY_LOG="$notify_log"
export MOCK_NOTIFY_EXIT=0
write_notify_stub
: > "$notify_log"
notify_early_ec=0
LINUX_CLEANER_NOTIFY=1 LINUX_CLEANER_RISK=bogus PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/test_cleaner.conf" --clean --force \
  < /dev/null > "$TEST_ENV_DIR/notify_early.log" 2>&1 || notify_early_ec=$?
if [[ "$notify_early_ec" -ne 1 ]] \
   || [[ "$(grep -c '^---$' "$notify_log" || true)" -ne 1 ]] \
   || ! grep -q '^--app-name=linux-cleaner --urgency=critical linux-cleaner Cleanup stopped with exit status 1 before finishing; see journalctl --user -t linux-cleaner\.$' "$notify_log"; then
  echo -e "${RED}FAIL: LINUX_CLEANER_NOTIFY=1 LINUX_CLEANER_RISK=bogus --clean --force did not exit 1 and record one critical notification containing 'exit status 1' (ec=$notify_early_ec).${NC}"
  cat "$notify_log" "$TEST_ENV_DIR/notify_early.log" 2>/dev/null || true
  exit 1
fi
: > "$notify_log"
notify_early_dry_ec=0
LINUX_CLEANER_NOTIFY=1 LINUX_CLEANER_RISK=bogus PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run \
  < /dev/null > "$TEST_ENV_DIR/notify_early_dry.log" 2>&1 || notify_early_dry_ec=$?
if [[ "$notify_early_dry_ec" -ne 1 || -s "$notify_log" ]]; then
  echo -e "${RED}FAIL: LINUX_CLEANER_NOTIFY=1 LINUX_CLEANER_RISK=bogus --dry-run did not exit 1 silently without notification (ec=$notify_early_dry_ec).${NC}"
  cat "$notify_log" "$TEST_ENV_DIR/notify_early_dry.log" 2>/dev/null || true
  exit 1
fi

# 12. LINUX_CLEANER_PREVIEW_NOTIFY=1: a cleanup dry run (text or JSON) whose cleanup
# would run records one "Cleanup would reclaim" call without changing stdout or the exit
# status; a --min-reclaim skip records none; --dry-run --notify alone still records none.
setup_mock_env
export MOCK_NOTIFY_LOG="$notify_log"
export MOCK_NOTIFY_EXIT=0
write_notify_stub
preview_notify_body_re='^--app-name=linux-cleaner linux-cleaner Cleanup would reclaim [0-9]'
: > "$notify_log"
preview_notify_ec=0
LINUX_CLEANER_PREVIEW_NOTIFY=1 PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run \
  < /dev/null > "$TEST_ENV_DIR/preview_notify.out" 2> "$TEST_ENV_DIR/preview_notify.err" || preview_notify_ec=$?
if [[ "$preview_notify_ec" -ne 0 ]] \
   || [[ "$(grep -c '^---$' "$notify_log" || true)" -ne 1 ]] \
   || ! grep -q "$preview_notify_body_re" "$notify_log" \
   || ! grep -qx 'Preview: cleaner --dry-run; apply: cleaner --clean' "$notify_log" \
   || grep -q -- '--urgency=' "$notify_log" \
   || ! grep -q 'Dry-run mode active' "$TEST_ENV_DIR/preview_notify.out" \
   || [[ -s "$TEST_ENV_DIR/preview_notify.err" ]]; then
  echo -e "${RED}FAIL: LINUX_CLEANER_PREVIEW_NOTIFY=1 --dry-run did not exit 0 with exactly one 'Cleanup would reclaim' notification (ec=$preview_notify_ec).${NC}"
  cat "$notify_log" "$TEST_ENV_DIR/preview_notify.out" "$TEST_ENV_DIR/preview_notify.err" 2>/dev/null || true
  exit 1
fi
: > "$notify_log"
preview_notify_json_ec=0
LINUX_CLEANER_PREVIEW_NOTIFY=1 PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run --json \
  < /dev/null > "$TEST_ENV_DIR/preview_notify_json.out" 2> "$TEST_ENV_DIR/preview_notify_json.err" || preview_notify_json_ec=$?
if [[ "$preview_notify_json_ec" -ne 0 ]] \
   || [[ "$(grep -c '^---$' "$notify_log" || true)" -ne 1 ]] \
   || ! grep -q "$preview_notify_body_re" "$notify_log" \
   || ! python3 -c 'import json, sys; d = json.load(open(sys.argv[1])); assert isinstance(d, dict) and d["would_skip"] is None, d' \
        "$TEST_ENV_DIR/preview_notify_json.out" 2>/dev/null; then
  echo -e "${RED}FAIL: LINUX_CLEANER_PREVIEW_NOTIFY=1 --dry-run --json did not print one JSON object with would_skip null and record one notification (ec=$preview_notify_json_ec).${NC}"
  cat "$notify_log" "$TEST_ENV_DIR/preview_notify_json.out" "$TEST_ENV_DIR/preview_notify_json.err" 2>/dev/null || true
  exit 1
fi
: > "$notify_log"
preview_notify_skip_ec=0
LINUX_CLEANER_PREVIEW_NOTIFY=1 PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run --json --min-reclaim 1000T \
  < /dev/null > "$TEST_ENV_DIR/preview_notify_skip.out" 2>&1 || preview_notify_skip_ec=$?
if [[ "$preview_notify_skip_ec" -ne 0 || -s "$notify_log" ]] \
   || ! grep -q '"would_skip":"skipped_below_min_reclaim"' "$TEST_ENV_DIR/preview_notify_skip.out"; then
  echo -e "${RED}FAIL: LINUX_CLEANER_PREVIEW_NOTIFY=1 with --min-reclaim above the planned total notified or did not skip (ec=$preview_notify_skip_ec).${NC}"
  cat "$notify_log" "$TEST_ENV_DIR/preview_notify_skip.out" 2>/dev/null || true
  exit 1
fi
: > "$notify_log"
if ! run_test_case "Notify Cleanup Result (dry-run --notify without LINUX_CLEANER_PREVIEW_NOTIFY)" 0 "preview_notify_off.log" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run --notify \
   || [[ -s "$notify_log" ]]; then
  echo -e "${RED}FAIL: --dry-run --notify without LINUX_CLEANER_PREVIEW_NOTIFY invoked notify-send.${NC}"
  cat "$notify_log" 2>/dev/null || true
  exit 1
fi
# Without notify-send on PATH: one stderr warning naming the variable, exit status kept.
preview_notify_missing_bin="$TEST_ENV_DIR/preview_notify_missing_bin"
mkdir -p "$preview_notify_missing_bin"
for tool in bash basename cat dirname realpath sed du df awk tr id sort find stat date rm mktemp pgrep mkdir mv cp chmod rmdir cut grep flock timeout; do
  if command -v "$tool" >/dev/null 2>&1; then
    ln -s "$(command -v "$tool")" "$preview_notify_missing_bin/$tool"
  fi
done
mkdir -p "$MOCK_HOME/.cache/preview_notify_target"
printf 'payload\n' > "$MOCK_HOME/.cache/preview_notify_target/file"
printf 'safe|Preview Notify Target|%s/.cache/preview_notify_target|Absent notify-send preview fixture|0||\n' "$MOCK_HOME" > "$TEST_ENV_DIR/preview_notify_absent.conf"
preview_notify_missing_ec=0
LINUX_CLEANER_PREVIEW_NOTIFY=1 PATH="$preview_notify_missing_bin" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/preview_notify_absent.conf" --dry-run \
  < /dev/null > "$TEST_ENV_DIR/preview_notify_missing.out" 2> "$TEST_ENV_DIR/preview_notify_missing.err" || preview_notify_missing_ec=$?
if [[ "$preview_notify_missing_ec" -ne 0 ]] \
   || [[ "$(grep -c 'LINUX_CLEANER_PREVIEW_NOTIFY is set, but notify-send is not installed' "$TEST_ENV_DIR/preview_notify_missing.err" || true)" -ne 1 ]] \
   || grep -q 'notify-send is not installed' "$TEST_ENV_DIR/preview_notify_missing.out"; then
  echo -e "${RED}FAIL: LINUX_CLEANER_PREVIEW_NOTIFY=1 without notify-send did not warn once on stderr and exit 0 (ec=$preview_notify_missing_ec).${NC}"
  cat "$TEST_ENV_DIR/preview_notify_missing.out" "$TEST_ENV_DIR/preview_notify_missing.err" 2>/dev/null || true
  exit 1
fi
unset MOCK_NOTIFY_LOG MOCK_NOTIFY_EXIT
echo -e "${GREEN}PASS: --notify and LINUX_CLEANER_NOTIFY send result notifications safely and reject non-cleanup modes.${NC}"

# A finite sleep lets the regression fail even if timeout only sends TERM.
setup_mock_env
for desktop_helper in systemctl notify-send; do
  cat > "$TEST_ENV_DIR/bin/$desktop_helper" <<'DESKTOP_HELPER'
#!/usr/bin/env bash
trap '' TERM
printf '%s\n' "$$" > "$TEST_ENV_DIR/${0##*/}.pid"
sleep 8
: > "$TEST_ENV_DIR/${0##*/}.overran"
DESKTOP_HELPER
  chmod +x "$TEST_ENV_DIR/bin/$desktop_helper"
done
if ! run_test_case "TERM-Ignoring Desktop Helpers" 0 "desktop_helpers.log" \
       --config "$TEST_ENV_DIR/test_cleaner.conf" --only-target-exact "Aurman Cache" --clean --force --notify \
   || ! grep -q '^Result: cleaned=1 skipped=0 failed=0 ' "$TEST_ENV_DIR/desktop_helpers.log" \
   || grep -q 'Killed' "$TEST_ENV_DIR/desktop_helpers.log"; then
  echo -e "${RED}FAIL: timing out a desktop helper changed the cleanup result or leaked a kill diagnostic.${NC}"
  cat "$TEST_ENV_DIR/desktop_helpers.log"
  exit 1
fi
for desktop_helper in systemctl notify-send; do
  if ! read -r helper_pid < "$TEST_ENV_DIR/$desktop_helper.pid" \
     || [[ -e "/proc/$helper_pid/exe" || -e "$TEST_ENV_DIR/$desktop_helper.overran" ]]; then
    echo -e "${RED}FAIL: $desktop_helper did not run and stop within the timeout and grace period.${NC}"
    exit 1
  fi
done

# Fail-fast stops only after a failed target is accounted and logged. All
# payloads, retention sessions and command stubs stay in the disposable HOME.
echo -e "\n${BOLD}Test Case: Fail Fast Cleanup${NC}"
for ff_kind in delete move action; do
  for ff_enabled in true false; do
    setup_mock_env
    ff_first="$MOCK_HOME/.cache/uv"
    ff_later="$MOCK_HOME/.cache/fail_fast_later"
    ff_old="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-01-01_00-00-00"
    mkdir -p "$ff_first" "$ff_later" "$ff_old"
    printf 'first payload\n' > "$ff_first/file"
    printf 'later payload\n' > "$ff_later/file"
    printf 'recovery payload\n' > "$ff_old/payload"
    printf 'full|payload|%s/prior|false|%s|%s\n' "$MOCK_HOME" "$(id -u)" "$(id -g)" > "$ff_old/quarantine.meta"
    touch -d '10 days ago' "$ff_old"
    ff_cmd=""
    ff_args=()
    [[ "$ff_enabled" == true ]] && ff_args+=(--fail-fast)
    case "$ff_kind" in
      delete|move)
        ff_bin="rm"
        ff_match=""
        if [[ "$ff_kind" == move ]]; then
          # Same-filesystem unprivileged moves use mv --no-copy; EXDEV/fallback uses Python.
          ff_bin="python3"
          # shellcheck disable=SC2016
          ff_match='[[ "$*" == *"# payload-move-noreplace"* ]] || exec "$real_bin" "$@"'
          ff_args+=(--trash)
          cat > "$TEST_ENV_DIR/bin/mv" <<EOF
#!/usr/bin/env bash
real_mv=\$(PATH="\${PATH#"\$TEST_ENV_DIR/bin:"}" command -v mv)
if [[ "\$*" == *"--no-copy"* ]]; then
  for arg in "\$@"; do
    if [[ "\$arg" == "$ff_first" ]]; then
      echo "mv: cannot move '\${@: -2:1}' to '\${!#}': Permission denied" >&2
      exit 1
    fi
  done
fi
exec "\$real_mv" "\$@"
EOF
          chmod +x "$TEST_ENV_DIR/bin/mv"
        fi
        # Fail only this target, leaving report writes and retention functional.
        cat > "$TEST_ENV_DIR/bin/$ff_bin" <<EOF
#!/usr/bin/env bash
real_bin=\$(PATH="\${PATH#"\$TEST_ENV_DIR/bin:"}" command -v "$ff_bin")
$ff_match
for arg in "\$@"; do
  [[ "\$arg" == "$ff_first" ]] && exit 1
done
exec "\$real_bin" "\$@"
EOF
        chmod +x "$TEST_ENV_DIR/bin/$ff_bin"
        ;;
      action)
        ff_cmd=action:uv_cache_prune
        printf '#!/usr/bin/env bash\nexit 1\n' > "$TEST_ENV_DIR/bin/uv"
        chmod +x "$TEST_ENV_DIR/bin/uv"
        ;;
    esac
    printf 'safe|First|%s|first fixture|0||%s\nsafe|Later|%s|later fixture|0||\n' \
      "$ff_first" "$ff_cmd" "$ff_later" > "$TEST_ENV_DIR/fail_fast.conf"
    LINUX_CLEANER_FAIL_FAST=0 run_test_case "Fail Fast Cleanup ($ff_kind enabled=$ff_enabled)" 1 "fail_fast.log" \
      --config "$TEST_ENV_DIR/fail_fast.conf" --clean --force --trash-keep-days 1 \
      --log "$MOCK_HOME/ff-operations.log" "${ff_args[@]}" || exit 1
    ff_saved="$XDG_STATE_HOME/linux-cleaner/last-report.txt"
    if [[ ! -f "$ff_first/file" ]] \
       || ! grep -q "target='First'.*outcome=failed" "$MOCK_HOME/ff-operations.log" \
       || ! grep -qx 'Failed target: First' "$ff_saved"; then
      echo -e "${RED}FAIL: $ff_kind failure lost payload, log or exact failed-target accounting.${NC}"
      exit 1
    fi
    if [[ "$ff_enabled" == true ]]; then
      if [[ ! -f "$ff_later/file" || ! -f "$ff_old/payload" ]] \
         || ! grep -q 'Result: cleaned=0 skipped=0 failed=1 ' "$ff_saved" \
         || ! grep -qx 'Stopped early: --fail-fast after First; 1 targets not attempted' "$ff_saved" \
         || ! grep -qx 'Stopped early: --fail-fast after First; 1 targets not attempted' "$TEST_ENV_DIR/fail_fast.log" \
         || grep -q '^Retention failed:' "$ff_saved" \
         || grep -q "target='Later'" "$MOCK_HOME/ff-operations.log"; then
        echo -e "${RED}FAIL: --fail-fast after $ff_kind failure touched later work or lost the stop report.${NC}"
        exit 1
      fi
    elif [[ -e "$ff_later" || -e "$ff_old" ]] \
         || ! grep -q 'Result: cleaned=1 skipped=0 failed=1 ' "$ff_saved" \
         || grep -q '^Stopped early:' "$ff_saved" \
         || ! grep -qx 'Retention failed: false' "$ff_saved"; then
      echo -e "${RED}FAIL: cleanup without --fail-fast no longer continues targets and retention.${NC}"
      exit 1
    fi
    if ! run_test_case "Fail Fast Report JSON ($ff_kind enabled=$ff_enabled)" 0 "ff_report.json" --report --json \
       || ! python3 - "$TEST_ENV_DIR/ff_report.json" "$ff_enabled" <<'FF_JSON'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
expected = True if sys.argv[2] == "true" else None
assert d["fail_fast_stopped"] is expected, d
assert d["budget_stopped"] is None, d
FF_JSON
    then
      echo -e "${RED}FAIL: --report --json fail_fast_stopped drifted ($ff_kind enabled=$ff_enabled).${NC}"
      exit 1
    fi
  done
done

# Match notify's exact truthy set, including uppercase values on Turkish hosts;
# the inherited modifier also appears in the dry-run Next command.
setup_mock_env
for ff_value in 1 true TRUE yes YES 0 false; do
  ff_ec=0
  LINUX_CLEANER_FAIL_FAST="$ff_value" PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" \
    "$CLEANER_SH" --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run \
    < /dev/null > "$TEST_ENV_DIR/ff_env_preview.log" 2>&1 || ff_ec=$?
  ff_hint=false
  grep -q '^  cleaner --clean .*--fail-fast' "$TEST_ENV_DIR/ff_env_preview.log" && ff_hint=true
  ff_expected=true
  case "$ff_value" in 0|false) ff_expected=false ;; esac
  if [[ "$ff_ec" -ne 0 || "$ff_hint" != "$ff_expected" ]]; then
    echo -e "${RED}FAIL: LINUX_CLEANER_FAIL_FAST=$ff_value preview hint drifted.${NC}"
    exit 1
  fi
done
run_test_case "Fail Fast Cleanup (CLI preview)" 0 "ff_preview.log" \
  --config "$TEST_ENV_DIR/test_cleaner.conf" --dry-run --fail-fast || exit 1
grep -q '^  cleaner --clean .*--fail-fast' "$TEST_ENV_DIR/ff_preview.log" || exit 1

# The final target's failure still skips retention, with no remaining targets.
ff_old="$MOCK_HOME/.cache/linux-cleaner/quarantine/2020-01-01_00-00-00"
mkdir -p "$ff_old" "$MOCK_HOME/.cache/uv"
printf 'recovery\n' > "$ff_old/payload"
printf 'full|payload|%s/prior|false|%s|%s\n' "$MOCK_HOME" "$(id -u)" "$(id -g)" > "$ff_old/quarantine.meta"
touch -d '10 days ago' "$ff_old"
printf '#!/usr/bin/env bash\nexit 1\n' > "$TEST_ENV_DIR/bin/uv"
chmod +x "$TEST_ENV_DIR/bin/uv"
cat > "$TEST_ENV_DIR/bin/notify-send" <<'FF_NOTIFY'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$TEST_ENV_DIR/ff_notification.log"
FF_NOTIFY
chmod +x "$TEST_ENV_DIR/bin/notify-send"
printf 'safe|Last|%s/.cache/uv|last fixture|0||action:uv_cache_prune\n' "$MOCK_HOME" > "$TEST_ENV_DIR/ff_last.conf"
LINUX_CLEANER_FAIL_FAST=1 LINUX_CLEANER_METRICS_FILE="$MOCK_HOME/ff.prom" \
  run_test_case "Fail Fast Cleanup (inherited, final target)" 1 "ff_last.log" \
  --config "$TEST_ENV_DIR/ff_last.conf" --clean --force --notify --trash-keep-days 1 || exit 1
if [[ ! -f "$ff_old/payload" ]] \
   || ! grep -qx 'Stopped early: --fail-fast after Last; 0 targets not attempted' "$TEST_ENV_DIR/ff_last.log" \
   || [[ "$(grep -c '^--app-name=' "$TEST_ENV_DIR/ff_notification.log" || true)" -ne 1 ]] \
   || ! grep -q '^--app-name=linux-cleaner --urgency=critical linux-cleaner Result: cleaned=0 skipped=0 failed=1 ' "$TEST_ENV_DIR/ff_notification.log" \
   || ! grep -q '^Reclaimed:' "$TEST_ENV_DIR/ff_notification.log" \
   || grep -q '^Stopped early:' "$TEST_ENV_DIR/ff_notification.log" \
   || ! grep -qx 'linux_cleaner_last_run_success 0' "$MOCK_HOME/ff.prom" \
   || ! grep -qx 'linux_cleaner_targets{result="failed"} 1' "$MOCK_HOME/ff.prom" \
   || ! run_test_case "Fail Fast Cleanup (inherited, final target JSON)" 0 "ff_last_report.json" --report --json \
   || ! python3 - "$TEST_ENV_DIR/ff_last_report.json" <<'FF_LAST_JSON'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
assert d["fail_fast_stopped"] is True and d["budget_stopped"] is None, d
FF_LAST_JSON
then
  echo -e "${RED}FAIL: inherited fail-fast lost retention protection, notification, JSON or metrics accounting.${NC}"
  exit 1
fi

# Unsafe and process-blocked targets are skips; the later target still cleans.
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/ff_blocked" "$MOCK_HOME/.cache/ff_safe"
printf 'blocked\n' > "$MOCK_HOME/.cache/ff_blocked/file"
printf 'cleanable\n' > "$MOCK_HOME/.cache/ff_safe/file"
printf 'safe|Unsafe|/|unsafe fixture|0||\nsafe|Blocked|%s/.cache/ff_blocked|blocked fixture|0|mock_running_pr|\nsafe|Safe|%s/.cache/ff_safe|safe fixture|0||\n' \
  "$MOCK_HOME" "$MOCK_HOME" > "$TEST_ENV_DIR/ff_skips.conf"
run_test_case "Fail Fast Cleanup (safety skip and blocked target)" 0 "ff_skips.log" \
  --config "$TEST_ENV_DIR/ff_skips.conf" --clean --force --fail-fast || exit 1
if [[ ! -f "$MOCK_HOME/.cache/ff_blocked/file" || -e "$MOCK_HOME/.cache/ff_safe" ]] \
   || ! grep -q 'Result: cleaned=1 skipped=.*failed=0 ' "$TEST_ENV_DIR/ff_skips.log" \
   || grep -q '^Stopped early:' "$TEST_ENV_DIR/ff_skips.log" \
   || ! run_test_case "Fail Fast Cleanup (safety skip report JSON)" 0 "ff_skips_report.json" --report --json \
   || ! python3 - "$TEST_ENV_DIR/ff_skips_report.json" <<'FF_SKIPS_JSON'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
assert d["fail_fast_stopped"] is None and d["budget_stopped"] is None, d
FF_SKIPS_JSON
then
  echo -e "${RED}FAIL: --fail-fast stopped on a safety skip or blocked target.${NC}"
  exit 1
fi

# Mutating --clean --force --fail-fast --json reports fail_fast_stopped: true
# directly on stdout and matches --report --json while preserving later targets.
setup_mock_env
mkdir -p "$MOCK_HOME/.cache/uv" "$MOCK_HOME/.cache/ff_json_later"
printf 'first payload\n' > "$MOCK_HOME/.cache/uv/file"
printf 'later payload\n' > "$MOCK_HOME/.cache/ff_json_later/file"
printf '#!/usr/bin/env bash\nexit 1\n' > "$TEST_ENV_DIR/bin/uv"
chmod +x "$TEST_ENV_DIR/bin/uv"
printf 'safe|First|%s/.cache/uv|first fixture|0||action:uv_cache_prune\nsafe|Later|%s/.cache/ff_json_later|later fixture|0||\n' \
  "$MOCK_HOME" "$MOCK_HOME" > "$TEST_ENV_DIR/ff_json.conf"
ff_json_ec=0
HOME="$MOCK_HOME" PATH="$TEST_ENV_DIR/bin:$PATH" \
  "$CLEANER_SH" --config "$TEST_ENV_DIR/ff_json.conf" --clean --force --fail-fast --json \
  < /dev/null > "$TEST_ENV_DIR/ff_json.out" 2>"$TEST_ENV_DIR/ff_json.err" || ff_json_ec=$?
if [[ "$ff_json_ec" -ne 1 || ! -f "$MOCK_HOME/.cache/ff_json_later/file" ]] \
   || ! run_test_case "Fail Fast Mutating JSON Report Parity" 0 "ff_json_rep.json" --report --json \
   || ! cmp -s "$TEST_ENV_DIR/ff_json.out" "$TEST_ENV_DIR/ff_json_rep.json" \
   || ! python3 - "$TEST_ENV_DIR/ff_json.out" <<'FF_MUT_JSON'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
assert d["result"] == "completed" and d["failed"] == 1 and d["failed_targets"] == ["First"], d
assert d["fail_fast_stopped"] is True and d["budget_stopped"] is None, d
FF_MUT_JSON
then
  echo -e "${RED}FAIL: mutating --fail-fast --json did not emit fail_fast_stopped: true matching --report --json.${NC}"
  cat "$TEST_ENV_DIR/ff_json.out" "$TEST_ENV_DIR/ff_json.err" 2>/dev/null || true
  exit 1
fi

# Non-cleanable trailing rows (missing, already-clean, blocked, protected, unsafe,
# symlink) must not inflate the --fail-fast not-attempted count on either break site.
for ff_kind in delete action; do
  for ff_has_cleanable in true false; do
    setup_mock_env
    ff_first="$MOCK_HOME/.cache/uv"
    ff_clean="$MOCK_HOME/.cache/ff_empty_clean"
    ff_blocked="$MOCK_HOME/.cache/ff_blocked_after"
    ff_protected="$MOCK_HOME/.cache/ff_protected_after"
    ff_sym_target="$MOCK_HOME/.cache/ff_sym_target"
    ff_sym_link="$MOCK_HOME/.cache/ff_sym_link"
    ff_later="$MOCK_HOME/.cache/ff_cleanable_after"
    mkdir -p "$ff_first" "$ff_clean" "$ff_blocked" "$ff_protected" "$ff_sym_target"
    printf 'first payload\n' > "$ff_first/file"
    printf 'blocked payload\n' > "$ff_blocked/file"
    printf 'protected payload\n' > "$ff_protected/file"
    printf 'sym payload\n' > "$ff_sym_target/file"
    ln -s "$ff_sym_target" "$ff_sym_link"
    ff_cmd=""
    if [[ "$ff_kind" == delete ]]; then
      cat > "$TEST_ENV_DIR/bin/rm" <<EOF
#!/usr/bin/env bash
real_rm=\$(PATH="\${PATH#"\$TEST_ENV_DIR/bin:"}" command -v rm)
for arg in "\$@"; do
  [[ "\$arg" == "$ff_first" ]] && exit 1
done
exec "\$real_rm" "\$@"
EOF
      chmod +x "$TEST_ENV_DIR/bin/rm"
    else
      ff_cmd="action:uv_cache_prune"
      printf '#!/usr/bin/env bash\nexit 1\n' > "$TEST_ENV_DIR/bin/uv"
      chmod +x "$TEST_ENV_DIR/bin/uv"
    fi
    {
      printf 'protect|%s\n' "$ff_protected"
      printf 'safe|First|%s|first fixture|0||%s\n' "$ff_first" "$ff_cmd"
      printf 'safe|Missing|%s/.cache/ff_missing_after|missing fixture|0||\n' "$MOCK_HOME"
      printf 'safe|Already Clean|%s|empty clean fixture|0||\n' "$ff_clean"
      printf 'safe|Blocked|%s|blocked fixture|0|mock_running_pr|\n' "$ff_blocked"
      printf 'safe|Protected|%s|protected fixture|0||\n' "$ff_protected"
      printf 'safe|Unsafe|/|unsafe fixture|0||\n'
      printf 'safe|Symlink|%s|symlink fixture|0||\n' "$ff_sym_link"
      if [[ "$ff_has_cleanable" == true ]]; then
        mkdir -p "$ff_later"
        printf 'later payload\n' > "$ff_later/file"
        printf 'safe|Later|%s|cleanable fixture|0||\n' "$ff_later"
      fi
    } > "$TEST_ENV_DIR/ff_noncleanable.conf"
    ff_expected_count=0
    [[ "$ff_has_cleanable" == true ]] && ff_expected_count=1
    run_test_case "Fail Fast Counts Only Remaining Cleanable Targets ($ff_kind trailing_cleanable=$ff_has_cleanable)" 1 "ff_noncleanable.log" \
      --config "$TEST_ENV_DIR/ff_noncleanable.conf" --clean --force --fail-fast || exit 1
    ff_saved="$XDG_STATE_HOME/linux-cleaner/last-report.txt"
    if ! grep -qx "Targets: found=$((ff_expected_count + 1)) clean/missing=2 skipped=0 blocked=1 protected=1 unsafe/symlink=2 root=0" "$ff_saved" \
       || ! grep -qx "Stopped early: --fail-fast after First; ${ff_expected_count} targets not attempted" "$TEST_ENV_DIR/ff_noncleanable.log" \
       || ! grep -qx "Stopped early: --fail-fast after First; ${ff_expected_count} targets not attempted" "$ff_saved" \
       || ! grep -q '^Result: cleaned=0 skipped=0 failed=1 ' "$ff_saved" \
       || [[ "$ff_has_cleanable" == true && ! -f "$ff_later/file" ]] \
       || ! run_test_case "Fail Fast Non-Cleanable Report JSON ($ff_kind trailing_cleanable=$ff_has_cleanable)" 0 "ff_noncleanable.json" --report --json \
       || ! python3 - "$TEST_ENV_DIR/ff_noncleanable.json" <<'FF_NC_JSON'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
assert d["result"] == "completed" and (d["cleaned"], d["skipped"], d["failed"]) == (0, 0, 1), d
assert d["failed_targets"] == ["First"], d
assert d["fail_fast_stopped"] is True and d["budget_stopped"] is None, d
FF_NC_JSON
    then
      echo -e "${RED}FAIL: --fail-fast miscounted remaining cleanable targets ($ff_kind trailing_cleanable=$ff_has_cleanable).${NC}"
      cat "$TEST_ENV_DIR/ff_noncleanable.log" "$ff_saved" 2>/dev/null || true
      exit 1
    fi
  done
done

# Inherited automation defaults must not reject non-cleanup commands, including
# the hold/release guard; explicit combinations are covered by the pair matrix.
for ff_mode in --check-config --list-targets --list-sessions --report; do
  LINUX_CLEANER_FAIL_FAST=1 run_test_case "Fail Fast Cleanup (inherited $ff_mode)" 0 "ff_mode.log" \
    --config "$TEST_ENV_DIR/test_cleaner.conf" "$ff_mode" || exit 1
done
ff_session=2020-01-01_00-00-00
mkdir -p "$MOCK_HOME/.cache/linux-cleaner/quarantine/$ff_session"
for ff_mode in --hold-session --release-session; do
  LINUX_CLEANER_FAIL_FAST=1 run_test_case "Fail Fast Cleanup (inherited $ff_mode)" 0 "ff_hold.log" \
    "$ff_mode" "$ff_session" || exit 1
done
echo -e "${GREEN}PASS: fail-fast preserves later targets and retention after failures and ignores skips.${NC}"

# Confirmed manual cleanup prints a tip when linux-cleaner-clean.timer is
# installed but disabled; forced, quiet, failed, timer-enabled, and
# unit-absent/no-systemctl runs stay silent.
echo -e "\n${BOLD}Test Case: Daily Timer Tip${NC}"
setup_mock_env
timer_tip_line="Tip: run this cleanup daily with 'systemctl --user enable --now linux-cleaner-clean.timer'."
timer_tip_trash_line="The timer deletes permanently unless LINUX_CLEANER_TRASH=1 is set in ~/.config/linux-cleaner/env."
write_timer_tip_fixture() {
  mkdir -p "$MOCK_HOME/.cache/timer_tip_target"
  printf 'payload\n' > "$MOCK_HOME/.cache/timer_tip_target/file.txt"
  printf 'safe|Timer Tip Target|%s/.cache/timer_tip_target|Timer tip fixture|0||\n' "$MOCK_HOME" > "$TEST_ENV_DIR/timer_tip.conf"
}
write_systemctl_state_stub() {
  local state="$1" rc="$2"
  cat > "$TEST_ENV_DIR/bin/systemctl" <<EOF
#!/usr/bin/env bash
if [[ "\$*" == "--user is-enabled linux-cleaner-clean.timer" ]]; then
  echo "$state"
  exit $rc
fi
echo "unexpected: \$*" >&2
exit 2
EOF
  chmod +x "$TEST_ENV_DIR/bin/systemctl"
}

# 1. Default setup_mock_env stub (not-found, exit 4) prints no tip on confirmed --clean.
write_timer_tip_fixture
tip_nf_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/timer_tip.conf" --clean \
  < <(printf 'y\n') > "$TEST_ENV_DIR/timer_tip_nf.log" 2>&1 || tip_nf_ec=$?
if [[ "$tip_nf_ec" -ne 0 ]] || grep -qF "$timer_tip_line" "$TEST_ENV_DIR/timer_tip_nf.log"; then
  echo -e "${RED}FAIL: default not-found systemctl stub printed the daily timer tip or failed (ec=$tip_nf_ec).${NC}"
  cat "$TEST_ENV_DIR/timer_tip_nf.log" 2>/dev/null || true
  exit 1
fi

# 2. Stub printing disabled on confirmed --clean prints the tip exactly once.
write_systemctl_state_stub disabled 1
write_timer_tip_fixture
tip_dis_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/timer_tip.conf" --clean \
  < <(printf 'y\n') > "$TEST_ENV_DIR/timer_tip_disabled.log" 2>&1 || tip_dis_ec=$?
if [[ "$tip_dis_ec" -ne 0 ]] \
   || [[ "$(grep -cxF "$timer_tip_line" "$TEST_ENV_DIR/timer_tip_disabled.log" || true)" -ne 1 ]] \
   || grep -qF "$timer_tip_trash_line" "$TEST_ENV_DIR/timer_tip_disabled.log"; then
  echo -e "${RED}FAIL: confirmed --clean with disabled timer did not print the daily timer tip once or printed the trash warning (ec=$tip_dis_ec).${NC}"
  cat "$TEST_ENV_DIR/timer_tip_disabled.log" 2>/dev/null || true
  exit 1
fi

# 3. Stub printing enabled on confirmed --clean prints nothing.
write_systemctl_state_stub enabled 0
write_timer_tip_fixture
tip_en_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/timer_tip.conf" --clean \
  < <(printf 'y\n') > "$TEST_ENV_DIR/timer_tip_enabled.log" 2>&1 || tip_en_ec=$?
if [[ "$tip_en_ec" -ne 0 ]] || grep -qF "$timer_tip_line" "$TEST_ENV_DIR/timer_tip_enabled.log"; then
  echo -e "${RED}FAIL: confirmed --clean with enabled timer printed the daily timer tip or failed (ec=$tip_en_ec).${NC}"
  cat "$TEST_ENV_DIR/timer_tip_enabled.log" 2>/dev/null || true
  exit 1
fi

# 4. With disabled stub, --clean --force and confirmed --clean --quiet print nothing.
write_systemctl_state_stub disabled 1
write_timer_tip_fixture
if ! run_test_case "Daily Timer Tip (--force silent)" 0 "timer_tip_force.log" \
       --config "$TEST_ENV_DIR/timer_tip.conf" --clean --force \
   || grep -qF "$timer_tip_line" "$TEST_ENV_DIR/timer_tip_force.log"; then
  echo -e "${RED}FAIL: --clean --force with disabled timer printed the daily timer tip.${NC}"
  cat "$TEST_ENV_DIR/timer_tip_force.log" 2>/dev/null || true
  exit 1
fi
write_timer_tip_fixture
tip_quiet_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/timer_tip.conf" --clean --quiet \
  < <(printf 'y\n') > "$TEST_ENV_DIR/timer_tip_quiet.log" 2>&1 || tip_quiet_ec=$?
if [[ "$tip_quiet_ec" -ne 0 ]] || grep -qF "$timer_tip_line" "$TEST_ENV_DIR/timer_tip_quiet.log"; then
  echo -e "${RED}FAIL: confirmed --clean --quiet with disabled timer printed the daily timer tip or failed (ec=$tip_quiet_ec).${NC}"
  cat "$TEST_ENV_DIR/timer_tip_quiet.log" 2>/dev/null || true
  exit 1
fi

# 5. A failing target on confirmed --clean with disabled stub prints no tip.
cat > "$TEST_ENV_DIR/bin/uv" <<'FAIL_TIMER_UV'
#!/usr/bin/env bash
exit 1
FAIL_TIMER_UV
chmod +x "$TEST_ENV_DIR/bin/uv"
mkdir -p "$MOCK_HOME/.cache/uv"
printf 'safe|UV Cache|%s/.cache/uv|Failing UV cache|0||action:uv_cache_prune\n' "$MOCK_HOME" > "$TEST_ENV_DIR/timer_tip_fail.conf"
tip_fail_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/timer_tip_fail.conf" --clean \
  < <(printf 'y\n') > "$TEST_ENV_DIR/timer_tip_fail.log" 2>&1 || tip_fail_ec=$?
if [[ "$tip_fail_ec" -ne 1 ]] || grep -qF "$timer_tip_line" "$TEST_ENV_DIR/timer_tip_fail.log"; then
  echo -e "${RED}FAIL: failing confirmed --clean with disabled timer printed the daily timer tip or returned unexpected exit code (ec=$tip_fail_ec).${NC}"
  cat "$TEST_ENV_DIR/timer_tip_fail.log" 2>/dev/null || true
  exit 1
fi

# 6. Confirmed --clean --trash with disabled stub prints the tip and the env warning once each.
write_systemctl_state_stub disabled 1
write_timer_tip_fixture
tip_trash_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/timer_tip.conf" --clean --trash \
  < <(printf 'y\n') > "$TEST_ENV_DIR/timer_tip_trash.log" 2>&1 || tip_trash_ec=$?
if [[ "$tip_trash_ec" -ne 0 ]] \
   || [[ "$(grep -cxF "$timer_tip_line" "$TEST_ENV_DIR/timer_tip_trash.log" || true)" -ne 1 ]] \
   || [[ "$(grep -cxF "$timer_tip_trash_line" "$TEST_ENV_DIR/timer_tip_trash.log" || true)" -ne 1 ]]; then
  echo -e "${RED}FAIL: confirmed --clean --trash with disabled timer did not print the daily timer tip and trash warning once (ec=$tip_trash_ec).${NC}"
  cat "$TEST_ENV_DIR/timer_tip_trash.log" 2>/dev/null || true
  exit 1
fi

# 7. Declining all targets with --interactive on disabled stub cleans nothing and prints no tip.
write_systemctl_state_stub disabled 1
write_timer_tip_fixture
tip_interactive_ec=0
PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/timer_tip.conf" --clean --interactive \
  < <(printf 'n\n') > "$TEST_ENV_DIR/timer_tip_interactive.log" 2>&1 || tip_interactive_ec=$?
if [[ "$tip_interactive_ec" -ne 0 ]] || grep -qF "$timer_tip_line" "$TEST_ENV_DIR/timer_tip_interactive.log"; then
  echo -e "${RED}FAIL: --interactive declining targets printed the daily timer tip or failed (ec=$tip_interactive_ec).${NC}"
  cat "$TEST_ENV_DIR/timer_tip_interactive.log" 2>/dev/null || true
  exit 1
fi

# 8. Confirmed --clean with disabled stub but PATH lacking systemctl prints no tip.
write_systemctl_state_stub disabled 1
write_timer_tip_fixture
tip_nosys_bin="$TEST_ENV_DIR/tip_nosys_bin"
rm -rf "$tip_nosys_bin"
mkdir -p "$tip_nosys_bin"
for tool in bash basename cat dirname realpath sed du df awk tr id sort find stat date rm mktemp pgrep mkdir mv cp chmod rmdir cut grep flock timeout; do
  if command -v "$tool" >/dev/null 2>&1; then
    ln -s "$(command -v "$tool")" "$tip_nosys_bin/$tool"
  fi
done
for f in "$TEST_ENV_DIR/bin"/*; do
  if [[ -f "$f" && "$(basename "$f")" != "systemctl" && ! -e "$tip_nosys_bin/$(basename "$f")" ]]; then
    ln -s "$f" "$tip_nosys_bin/$(basename "$f")"
  fi
done
tip_nosys_ec=0
PATH="$tip_nosys_bin" HOME="$MOCK_HOME" "$CLEANER_SH" \
  --config "$TEST_ENV_DIR/timer_tip.conf" --clean \
  < <(printf 'y\n') > "$TEST_ENV_DIR/timer_tip_nosys.log" 2>&1 || tip_nosys_ec=$?
if [[ "$tip_nosys_ec" -ne 0 ]] || grep -qF "$timer_tip_line" "$TEST_ENV_DIR/timer_tip_nosys.log"; then
  echo -e "${RED}FAIL: confirmed --clean without systemctl on PATH printed the daily timer tip or failed (ec=$tip_nosys_ec).${NC}"
  cat "$TEST_ENV_DIR/timer_tip_nosys.log" 2>/dev/null || true
  exit 1
fi
rm -rf "$tip_nosys_bin"

echo -e "${GREEN}PASS: confirmed manual cleanup suggests enabling linux-cleaner-clean.timer only when disabled and silent otherwise.${NC}"

# Manual runs name the daily timer's state and the risk its env file sets; the
# unit's own journal-bound runs, --quiet, and absent units stay silent.
echo -e "\n${BOLD}Test Case: Daily Timer Note${NC}"
setup_mock_env
write_timer_tip_fixture
tn_env="$MOCK_HOME/.config/linux-cleaner/env"
rm -f "$tn_env"
tn_fail() {
  echo -e "${RED}FAIL: $1${NC}"
  cat "$TEST_ENV_DIR/$2" 2>/dev/null || true
  chmod 644 "$tn_env" 2>/dev/null || true
  exit 1
}
tn_count() { grep -c '^Daily timer:' "$TEST_ENV_DIR/$1" || true; }

# 1. Default not-found stub prints no note.
run_test_case "Daily Timer Note (unit absent)" 0 "timer_note_nf.log" \
  --config "$TEST_ENV_DIR/timer_tip.conf" --dry-run || exit 1
[[ "$(tn_count timer_note_nf.log)" -eq 0 ]] || tn_fail "absent timer unit printed a daily timer note." timer_note_nf.log

# 2. Disabled timer without an env file runs at the default risk.
write_systemctl_state_stub disabled 1
run_test_case "Daily Timer Note (disabled, no env)" 0 "timer_note_dis.log" \
  --config "$TEST_ENV_DIR/timer_tip.conf" --dry-run || exit 1
[[ "$(grep -cxF "Daily timer: disabled risk=safe env=none" "$TEST_ENV_DIR/timer_note_dis.log" || true)" -eq 1 ]] \
  || tn_fail "disabled timer without env file did not print its note once." timer_note_dis.log

# 3. Enabled timer: the last quoted assignment wins, as under EnvironmentFile=.
write_systemctl_state_stub enabled 0
mkdir -p "$(dirname "$tn_env")"
printf '# LINUX_CLEANER_RISK=danger\nLINUX_CLEANER_RISK=safe\n  LINUX_CLEANER_RISK="medium"\n' > "$tn_env"
run_test_case "Daily Timer Note (enabled, env risk)" 0 "timer_note_en.log" \
  --config "$TEST_ENV_DIR/timer_tip.conf" --dry-run || exit 1
[[ "$(grep -cxF "Daily timer: enabled risk=medium env=$tn_env" "$TEST_ENV_DIR/timer_note_en.log" || true)" -eq 1 ]] \
  || tn_fail "enabled timer did not report the env file's last risk once." timer_note_en.log
grep -qF "cleaner --env-file " "$TEST_ENV_DIR/timer_note_en.log" \
  || tn_fail "enabled timer note did not suggest previewing with --env-file." timer_note_en.log
grep -qxF "Plan: mode=dry-run risk=safe config=$TEST_ENV_DIR/timer_tip.conf" "$TEST_ENV_DIR/timer_note_en.log" \
  || tn_fail "the manual run picked up the timer env file's risk." timer_note_en.log
run_test_case "Daily Timer Note (enabled, with --env-file)" 0 "timer_note_envfile.log" \
  --config "$TEST_ENV_DIR/timer_tip.conf" --env-file "$tn_env" --dry-run || exit 1
[[ "$(grep -cxF "Daily timer: enabled risk=medium env=$tn_env" "$TEST_ENV_DIR/timer_note_envfile.log" || true)" -eq 1 ]] \
  || tn_fail "enabled timer with --env-file did not print its daily timer note once." timer_note_envfile.log
! grep -qF "preview with: cleaner --env-file" "$TEST_ENV_DIR/timer_note_envfile.log" \
  || tn_fail "daily timer note still printed --env-file hint when --env-file was already passed." timer_note_envfile.log
grep -qxF "Plan: mode=dry-run risk=medium config=$TEST_ENV_DIR/timer_tip.conf" "$TEST_ENV_DIR/timer_note_envfile.log" \
  || tn_fail "--env-file did not apply timer env risk to the manual preview." timer_note_envfile.log

# 4. An unreadable env file is reported, not guessed.
chmod 000 "$tn_env"
run_test_case "Daily Timer Note (unreadable env)" 0 "timer_note_unread.log" \
  --config "$TEST_ENV_DIR/timer_tip.conf" --dry-run || exit 1
chmod 644 "$tn_env"
[[ "$(grep -cxF "Daily timer: enabled risk=unknown env=$tn_env (not readable)" "$TEST_ENV_DIR/timer_note_unread.log" || true)" -eq 1 ]] \
  || tn_fail "unreadable env file was not reported in the daily timer note." timer_note_unread.log

# 5. --quiet prints no note.
run_test_case "Daily Timer Note (--quiet)" 0 "timer_note_quiet.log" \
  --config "$TEST_ENV_DIR/timer_tip.conf" --dry-run --quiet || exit 1
[[ "$(tn_count timer_note_quiet.log)" -eq 0 ]] || tn_fail "--quiet printed a daily timer note." timer_note_quiet.log

# 6. stderr bound to the journal (JOURNAL_STREAM matches its device:inode) prints no
# note; a JOURNAL_STREAM inherited by a terminal, naming another file, still does.
: > "$TEST_ENV_DIR/timer_note_journal.log"
tn_stream=$(stat -L -c '%d:%i' "$TEST_ENV_DIR/timer_note_journal.log")
JOURNAL_STREAM="$tn_stream" run_test_case "Daily Timer Note (journal stderr)" 0 "timer_note_journal.log" \
  --config "$TEST_ENV_DIR/timer_tip.conf" --dry-run || exit 1
[[ "$(tn_count timer_note_journal.log)" -eq 0 ]] || tn_fail "journal-bound run printed a daily timer note." timer_note_journal.log
JOURNAL_STREAM="$tn_stream" run_test_case "Daily Timer Note (inherited JOURNAL_STREAM)" 0 "timer_note_inherited.log" \
  --config "$TEST_ENV_DIR/timer_tip.conf" --dry-run || exit 1
[[ "$(tn_count timer_note_inherited.log)" -eq 1 ]] || tn_fail "terminal run with an inherited JOURNAL_STREAM lost the daily timer note." timer_note_inherited.log

rm -f "$tn_env"
echo -e "${GREEN}PASS: manual runs name the daily timer's state and env-file risk; unit, quiet, and unit-absent runs stay silent.${NC}"

# Preview from a shared config suggests initializing user config when none exists.
unset LINUX_CLEANER_CONFIG 2>/dev/null || true
setup_mock_env
tip_xdg="$TEST_ENV_DIR/init_tip_xdg"
rm -rf "$tip_xdg"
mkdir -p "$tip_xdg"
expected_tip="Customize: run 'cleaner --init-config --overlay' to keep the packaged defaults and add your rows in $tip_xdg/linux-cleaner/cleaner.conf (or 'cleaner --init-config' for a full editable copy)."
if XDG_CONFIG_HOME="$tip_xdg" run_test_case "Init Config Preview Tip" 0 "init_tip.log" \
     --dry-run \
   && [[ "$(grep -cxF "$expected_tip" "$TEST_ENV_DIR/init_tip.log" || true)" -eq 1 ]] \
   && [[ "$(grep -c "Customize: run 'cleaner --init-config" "$TEST_ENV_DIR/init_tip.log" || true)" -eq 1 ]] \
   && XDG_CONFIG_HOME="$tip_xdg" run_test_case "Init Config Preview Tip Explicit Config Control" 0 "init_tip_explicit.log" \
     -c "$TEST_ENV_DIR/test_cleaner.conf" --dry-run \
   && ! grep -qF "Customize: run 'cleaner --init-config" "$TEST_ENV_DIR/init_tip_explicit.log" \
   && LINUX_CLEANER_CONFIG="$TEST_ENV_DIR/test_cleaner.conf" XDG_CONFIG_HOME="$tip_xdg" \
     run_test_case "Init Config Preview Tip Env Config Control" 0 "init_tip_env.log" \
     --dry-run \
   && ! grep -qF "Customize: run 'cleaner --init-config" "$TEST_ENV_DIR/init_tip_env.log" \
   && XDG_CONFIG_HOME="$tip_xdg" run_test_case "Init Config Preview Tip Quiet Control" 0 "init_tip_quiet.log" \
     --dry-run --quiet \
   && ! grep -qF "Customize: run 'cleaner --init-config" "$TEST_ENV_DIR/init_tip_quiet.log" \
   && mkdir -p "$tip_xdg/linux-cleaner" \
   && cp "$TEST_ENV_DIR/test_cleaner.conf" "$tip_xdg/linux-cleaner/cleaner.conf" \
   && XDG_CONFIG_HOME="$tip_xdg" run_test_case "Init Config Preview Tip User Config Control" 0 "init_tip_user.log" \
     --dry-run \
   && ! grep -qF "Customize: run 'cleaner --init-config" "$TEST_ENV_DIR/init_tip_user.log"; then
  echo -e "${GREEN}PASS: preview from shared config suggests --init-config; controls suppress the tip.${NC}"
else
  echo -e "${RED}FAIL: init-config preview tip did not appear once or controls printed the tip.${NC}"
  cat "$TEST_ENV_DIR/init_tip.log" "$TEST_ENV_DIR/init_tip_explicit.log" "$TEST_ENV_DIR/init_tip_env.log" "$TEST_ENV_DIR/init_tip_quiet.log" "$TEST_ENV_DIR/init_tip_user.log" 2>/dev/null || true
  exit 1
fi
rm -rf "$tip_xdg"

# Preview metrics are opt-in, dry-run only, and keep last-cleanup metrics separate.
echo -e "\n${BOLD}Test Case: Prometheus Preview Metrics Dry Run${NC}"
setup_mock_env
preview_dir="$TEST_ENV_DIR/preview-metrics"
preview_file="$preview_dir/preview.prom"
mkdir -p "$preview_dir" "$MOCK_HOME/.cache/preview_target"
truncate -s 2049 "$MOCK_HOME/.cache/preview_target/file.txt"
printf 'safe|Preview Target|%s/.cache/preview_target/file.txt|Preview metrics test|0||\n' "$MOCK_HOME" > "$TEST_ENV_DIR/preview.conf"

for preview_format in text json; do
  preview_args=(--dry-run)
  [[ "$preview_format" == json ]] && preview_args+=(--json)
  if ! LINUX_CLEANER_PREVIEW_METRICS_FILE="$preview_file" \
       LINUX_CLEANER_METRICS_FILE="$preview_dir/cleanup.prom" \
       run_test_case "Prometheus Preview Metrics $preview_format" 0 "preview_$preview_format.log" \
         --config "$TEST_ENV_DIR/preview.conf" "${preview_args[@]}" \
     || ! python3 - "$preview_file" "$TEST_ENV_DIR/preview_$preview_format.log" "$preview_format" <<'PREVIEW_PY'
import json, pathlib, re, sys, time
path = pathlib.Path(sys.argv[1])
assert path.is_file() and not path.is_symlink()
lines = path.read_text(encoding="utf-8").splitlines()
gauges = dict(line.split() for line in lines if not line.startswith("#") and "{" not in line)
expected = {"linux_cleaner_preview_timestamp_seconds", "linux_cleaner_preview_reclaimable_bytes",
            "linux_cleaner_preview_would_skip"}
assert set(gauges) == expected, gauges
target_metric = "linux_cleaner_preview_target_reclaimable_bytes"
sample_re = re.compile(target_metric + r'\{id="([A-Za-z0-9_]+)",risk="([A-Za-z]+)"\} ([0-9]+)')
samples = []
for line in lines:
    if line.startswith("#") or "{" not in line:
        continue
    m = sample_re.fullmatch(line)
    assert m, line
    samples.append((m.group(1), m.group(2), int(m.group(3))))
assert len(samples) == 1 and samples[0][1] == "safe" and samples[0][2] == 2049, samples
assert f"# TYPE {target_metric} gauge" in lines, lines
assert any(line.startswith(f"# HELP {target_metric} ") for line in lines), lines
for name in expected:
    assert f"# TYPE {name} gauge" in lines, lines
    assert any(line.startswith(f"# HELP {name} ") for line in lines), lines
assert re.fullmatch(r"[1-9][0-9]*", gauges["linux_cleaner_preview_timestamp_seconds"])
assert abs(time.time() - int(gauges["linux_cleaner_preview_timestamp_seconds"])) < 60
assert gauges["linux_cleaner_preview_reclaimable_bytes"] == "2049", gauges
assert gauges["linux_cleaner_preview_would_skip"] == "0", gauges
if sys.argv[3] == "json":
    report = json.loads(pathlib.Path(sys.argv[2]).read_text(encoding="utf-8"))
    assert report["total_reclaimable_bytes"] == int(gauges["linux_cleaner_preview_reclaimable_bytes"])
    assert report["would_skip"] is None, report
    assert [(t["id"], t["risk"]) for t in report["targets"]] == [s[:2] for s in samples], (report, samples)
assert not list(path.parent.glob(".linux-cleaner-metrics.*"))
assert not (path.parent / "cleanup.prom").exists()
PREVIEW_PY
  then
    echo -e "${RED}FAIL: $preview_format preview metrics did not match the dry run.${NC}"
    exit 1
  fi
done

# A wildcard row that expands to two paths is one per-target series; a missing row reports 0.
mkdir -p "$MOCK_HOME/.cache/preview_wild_a" "$MOCK_HOME/.cache/preview_wild_b"
truncate -s 3000 "$MOCK_HOME/.cache/preview_wild_a/a.bin"
truncate -s 5000 "$MOCK_HOME/.cache/preview_wild_b/b.bin"
{
  printf 'safe|Preview Target|%s/.cache/preview_target/file.txt|Preview metrics test|0||\n' "$MOCK_HOME"
  printf 'safe|Preview Wild|%s/.cache/preview_wild_*|Preview wildcard test|0||\n' "$MOCK_HOME"
  printf 'Safe|Preview Missing|%s/.cache/preview_missing|Preview missing test|0||\n' "$MOCK_HOME"
  printf 'medium|Preview Hidden|%s/.cache/preview_hidden|Hidden by --risk|0||\n' "$MOCK_HOME"
  # A name is data: grouping must never evaluate it (bash arithmetic subscripts may).
  # shellcheck disable=SC2016 # the literal $(...) is the hostile name under test
  printf 'safe|Preview $(touch %s/preview_pwned) x]|%s/.cache/preview_hostile|Hostile name|0||\n' "$TEST_ENV_DIR" "$MOCK_HOME"
} > "$TEST_ENV_DIR/preview_wild.conf"
mkdir -p "$MOCK_HOME/.cache/preview_hostile"
truncate -s 700 "$MOCK_HOME/.cache/preview_hostile/h.bin"
rm -f "$preview_file" "$TEST_ENV_DIR/preview_pwned"
if ! LINUX_CLEANER_PREVIEW_METRICS_FILE="$preview_file" \
     run_test_case "Prometheus Preview Per-Target Wildcard" 0 "preview_wild.log" \
       --config "$TEST_ENV_DIR/preview_wild.conf" --dry-run --json \
   || [[ -e "$TEST_ENV_DIR/preview_pwned" ]] \
   || ! python3 - "$preview_file" "$TEST_ENV_DIR/preview_wild.log" <<'PREVIEW_WILD_PY'
import json, pathlib, re, sys
lines = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8").splitlines()
report = json.loads(pathlib.Path(sys.argv[2]).read_text(encoding="utf-8"))
target_metric = "linux_cleaner_preview_target_reclaimable_bytes"
sample_re = re.compile(target_metric + r'\{id="([A-Za-z0-9_]+)",risk="([A-Za-z]+)"\} ([0-9]+)')
samples = [sample_re.fullmatch(line).groups() for line in lines if line.startswith(target_metric + "{")]
assert len(samples) == sum(1 for line in lines if not line.startswith("#") and "{" in line), lines
total = int(dict(line.split() for line in lines if not line.startswith("#") and "{" not in line)
            ["linux_cleaner_preview_reclaimable_bytes"])
assert total == report["total_reclaimable_bytes"], (total, report)
names = [t["name"] for t in report["targets"]]
assert names.count("Preview Wild") == 2, names
assert report["hidden_by_risk"]["names"] == ["Preview Hidden"] and len(samples) == 4, (report, samples)
first = {}
for t in report["targets"]:
    first.setdefault(t["name"], t)
assert [(first[n]["id"], first[n]["risk"]) for n in first] == [s[:2] for s in samples], (report, samples)
values = {first[n]["id"]: int(s[2]) for n, s in zip(first, samples)}
wild_bytes = sum(t["bytes"] for t in report["targets"] if t["name"] == "Preview Wild")
assert wild_bytes >= 8000 and values[first["Preview Wild"]["id"]] == wild_bytes, (values, report)
assert values[first["Preview Target"]["id"]] == 2049, values
assert values[first["Preview Missing"]["id"]] == 0 and first["Preview Missing"]["risk"] == "Safe", values
hostile = [n for n in first if n.startswith("Preview $(touch ")]
assert len(hostile) == 1 and values[first[hostile[0]]["id"]] == 700, (first, values)
assert sum(values.values()) == total, (values, total)
PREVIEW_WILD_PY
then
  echo -e "${RED}FAIL: per-target preview metrics did not collapse the wildcard row or match the JSON preview.${NC}"
  exit 1
fi

# Threshold and nothing-to-clean verdicts must match the JSON preview.
for preview_gate in reclaim free empty; do
  # Each verdict must write its own file, never pass on the previous case's.
  rm -f "$preview_file"
  preview_args=(--config "$TEST_ENV_DIR/preview.conf" --dry-run --json)
  preview_bytes=2049
  case "$preview_gate" in
    reclaim) preview_args+=(--min-reclaim 1G) ;;
    free) preview_args+=(--min-free 1) ;;
    empty)
      printf '# No targets\n' > "$TEST_ENV_DIR/preview_empty.conf"
      preview_args=(--config "$TEST_ENV_DIR/preview_empty.conf" --dry-run --json)
      preview_bytes=0
      ;;
  esac
  if ! LINUX_CLEANER_PREVIEW_METRICS_FILE="$preview_file" \
       run_test_case "Prometheus Preview Skip $preview_gate" 0 "preview_skip.log" "${preview_args[@]}" \
     || ! grep -qx "linux_cleaner_preview_reclaimable_bytes $preview_bytes" "$preview_file" \
     || ! grep -qx 'linux_cleaner_preview_would_skip 1' "$preview_file" \
     || ! python3 -c 'import json,sys; assert json.load(open(sys.argv[1]))["would_skip"] is not None' "$TEST_ENV_DIR/preview_skip.log"; then
    echo -e "${RED}FAIL: preview skip metrics did not match $preview_gate verdict.${NC}"
    exit 1
  fi
done
rm -f "$preview_file"

for preview_bad_path in "relative-preview.prom" "$preview_dir/line"$'\n'"feed.prom" "$preview_dir/missing/preview.prom" "$preview_dir"; do
  if ! LINUX_CLEANER_PREVIEW_METRICS_FILE="$preview_bad_path" \
       run_test_case "Prometheus Preview Invalid Path" 0 "preview_invalid.log" \
         --config "$TEST_ENV_DIR/preview.conf" --dry-run \
     || ! grep -q 'Warning:' "$TEST_ENV_DIR/preview_invalid.log" \
     || [[ -e "$preview_file" ]] \
     || { [[ "$preview_bad_path" != "$preview_dir" ]] && [[ -e "$preview_bad_path" ]]; }; then
    echo -e "${RED}FAIL: invalid preview metrics path was not refused.${NC}"
    exit 1
  fi
done

printf 'keep target intact\n' > "$preview_dir/sentinel"
ln -s "$preview_dir/sentinel" "$preview_file"
ln -s "$preview_dir" "$TEST_ENV_DIR/preview-link"
for preview_bad_path in "$preview_file" "$TEST_ENV_DIR/preview-link/parent.prom"; do
  if ! LINUX_CLEANER_PREVIEW_METRICS_FILE="$preview_bad_path" \
       run_test_case "Prometheus Preview Symlink Refused" 0 "preview_symlink.log" \
         --config "$TEST_ENV_DIR/preview.conf" --dry-run \
     || ! grep -q 'Warning:.*symlink' "$TEST_ENV_DIR/preview_symlink.log" \
     || [[ ! -L "$preview_file" || -e "$preview_dir/parent.prom" ]] \
     || [[ "$(cat "$preview_dir/sentinel")" != 'keep target intact' ]]; then
    echo -e "${RED}FAIL: symlinked preview path was not refused safely.${NC}"
    exit 1
  fi
done
rm -f "$preview_file"
for preview_collision in absent existing; do
  [[ "$preview_collision" == existing ]] && cp "$preview_dir/sentinel" "$preview_file"
  if ! LINUX_CLEANER_PREVIEW_METRICS_FILE="$preview_file" LINUX_CLEANER_METRICS_FILE="$preview_file" \
       run_test_case "Prometheus Preview Collision $preview_collision" 0 "preview_collision.log" \
         --config "$TEST_ENV_DIR/preview.conf" --dry-run \
     || ! grep -q 'Warning:.*equals LINUX_CLEANER_METRICS_FILE' "$TEST_ENV_DIR/preview_collision.log" \
     || { [[ "$preview_collision" == absent ]] && [[ -e "$preview_file" ]]; } \
     || { [[ "$preview_collision" == existing ]] && ! cmp -s "$preview_file" "$preview_dir/sentinel"; }; then
    echo -e "${RED}FAIL: colliding preview path was not refused safely.${NC}"
    exit 1
  fi
done
# A second spelling of the same cleanup file is the same collision, existing or not.
for preview_alias in existing absent; do
  rm -f "$preview_file"
  [[ "$preview_alias" == existing ]] && cp "$preview_dir/sentinel" "$preview_file"
  if ! LINUX_CLEANER_PREVIEW_METRICS_FILE="$(dirname -- "$preview_file")//$(basename -- "$preview_file")" \
       LINUX_CLEANER_METRICS_FILE="$preview_file" \
       run_test_case "Prometheus Preview Collision alias $preview_alias" 0 "preview_collision.log" \
         --config "$TEST_ENV_DIR/preview.conf" --dry-run \
     || ! grep -q 'Warning:.*equals LINUX_CLEANER_METRICS_FILE' "$TEST_ENV_DIR/preview_collision.log" \
     || { [[ "$preview_alias" == existing ]] && ! cmp -s "$preview_file" "$preview_dir/sentinel"; } \
     || { [[ "$preview_alias" == absent ]] && [[ -e "$preview_file" ]]; }; then
    echo -e "${RED}FAIL: an aliased preview path ($preview_alias) overwrote the cleanup metrics file.${NC}"
    exit 1
  fi
done
rm -f "$preview_file"
unset LINUX_CLEANER_PREVIEW_METRICS_FILE
if ! run_test_case "Prometheus Preview Unset" 0 "preview_unset.log" --config "$TEST_ENV_DIR/preview.conf" --dry-run \
   || ! LINUX_CLEANER_PREVIEW_METRICS_FILE="$preview_file" \
     run_test_case "Prometheus Preview Force Ignored" 0 "preview_force.log" --config "$TEST_ENV_DIR/preview.conf" --force \
   || [[ -e "$preview_file" ]]; then
  echo -e "${RED}FAIL: unset preview variable or mutating cleanup wrote preview metrics.${NC}"
  exit 1
fi
for preview_mode in --list-targets --list-sessions --report --check-config; do
  if ! LINUX_CLEANER_PREVIEW_METRICS_FILE="$preview_file" \
       run_test_case "Prometheus Preview Ignored $preview_mode" 0 "preview_mode.log" \
         --config "$TEST_ENV_DIR/preview.conf" "$preview_mode" \
     || [[ -e "$preview_file" ]]; then
    echo -e "${RED}FAIL: $preview_mode wrote preview metrics.${NC}"
    exit 1
  fi
done
echo -e "${GREEN}PASS: preview metrics are dry-run only, match the plan, and reject unsafe or colliding paths.${NC}"

# LINUX_CLEANER_METRICS_FILE: write an atomic Prometheus node_exporter textfile
# at every cleanup exit matching last-report.txt, refuse relative/LF/symlinked
# paths with a warning without failing the run, and write nothing on dry-run,
# read-only modes, or when unset.
echo -e "\n${BOLD}Test Case: Prometheus Textfile Metrics${NC}"
setup_mock_env
metrics_dir="$TEST_ENV_DIR/metrics"
mkdir -p "$metrics_dir" "$MOCK_HOME/.cache/metrics_target"
metrics_file="$metrics_dir/linux_cleaner.prom"
metrics_quarantine="$MOCK_HOME/.cache/linux-cleaner/quarantine"
mkdir -p "$metrics_quarantine/2020-01-01_00-00-00" "$metrics_quarantine/2020-01-02_00-00-00"
truncate -s 16385 "$metrics_quarantine/2020-01-01_00-00-00/expired.txt"
truncate -s 8193 "$metrics_quarantine/2020-01-02_00-00-00/retained.txt"
touch -d '10 days ago' "$metrics_quarantine/2020-01-01_00-00-00"
truncate -s 2049 "$MOCK_HOME/.cache/metrics_target/file.txt"
cat > "$TEST_ENV_DIR/metrics.conf" <<EOF
safe|Metrics Target|$MOCK_HOME/.cache/metrics_target/file.txt|Metrics test target|0||
EOF

# 1. Completed run matches last-report.txt and measures all quarantine after retention.
if ! LINUX_CLEANER_METRICS_FILE="$metrics_file" \
     run_test_case "Prometheus Metrics Completed Run" 0 "metrics_completed.log" \
       --config "$TEST_ENV_DIR/metrics.conf" --clean --trash --force --trash-keep-days 7 \
   || ! run_test_case "Prometheus Metrics Completed Report JSON" 0 "metrics_completed.json" --report --json \
   || [[ -e "$metrics_quarantine/2020-01-01_00-00-00" || ! -f "$metrics_quarantine/2020-01-02_00-00-00/retained.txt" ]] \
   || ! python3 - "$metrics_file" "$TEST_ENV_DIR/metrics_completed.json" "$metrics_quarantine" <<'METRICS_PY'
import json, pathlib, re, subprocess, sys
text = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
report = json.loads(pathlib.Path(sys.argv[2]).read_text(encoding="utf-8"))
lines = text.splitlines()
assert "# HELP linux_cleaner_last_run_timestamp_seconds" in text
assert "# TYPE linux_cleaner_last_run_timestamp_seconds gauge" in lines
assert "# HELP linux_cleaner_last_run_success" in text
assert "# TYPE linux_cleaner_last_run_success gauge" in lines
assert "# HELP linux_cleaner_targets" in text
assert "# TYPE linux_cleaner_targets gauge" in lines
assert "# HELP linux_cleaner_reclaimed_bytes" in text
assert "# TYPE linux_cleaner_reclaimed_bytes gauge" in lines
assert "# HELP linux_cleaner_quarantine_bytes" in text
assert "# TYPE linux_cleaner_quarantine_bytes gauge" in lines
quarantine_bytes = int(subprocess.check_output(["du", "-sb", "--", sys.argv[3]]).split()[0])
assert f"linux_cleaner_quarantine_bytes {quarantine_bytes}" in lines, lines
assert quarantine_bytes > report["quarantined_bytes"], (quarantine_bytes, report)
assert any(re.match(r"^linux_cleaner_last_run_timestamp_seconds [1-9][0-9]*$", l) for l in lines), lines
assert "linux_cleaner_last_run_success 1" in lines, lines
assert f'linux_cleaner_targets{{result="cleaned"}} {report["cleaned"]}' in lines, (lines, report)
assert f'linux_cleaner_targets{{result="skipped"}} {report["skipped"]}' in lines, (lines, report)
assert f'linux_cleaner_targets{{result="failed"}} {report["failed"]}' in lines, (lines, report)
assert f'linux_cleaner_reclaimed_bytes{{kind="quarantined"}} {report["quarantined_bytes"]}' in lines, (lines, report)
assert f'linux_cleaner_reclaimed_bytes{{kind="permanent"}} {report["permanent_bytes"]}' in lines, (lines, report)
assert report["quarantined_bytes"] == 2049 and report["permanent_bytes"] == 0, report
assert "# HELP linux_cleaner_last_success_timestamp_seconds" in text
assert "# TYPE linux_cleaner_last_success_timestamp_seconds gauge" in lines
run_ts = [int(l.split()[1]) for l in lines if l.startswith("linux_cleaner_last_run_timestamp_seconds ")]
ok_ts = [int(l.split()[1]) for l in lines if re.fullmatch(r"linux_cleaner_last_success_timestamp_seconds [1-9][0-9]*", l)]
assert len(run_ts) == 1 and len(ok_ts) == 1 and abs(run_ts[0] - ok_ts[0]) <= 5, lines
assert not list(pathlib.Path(sys.argv[1]).parent.glob(".linux-cleaner-metrics.*"))
METRICS_PY
then
  echo -e "${RED}FAIL: completed cleanup did not write expected Prometheus metrics matching last-report.txt.${NC}"
  cat "$metrics_file" "$TEST_ENV_DIR/metrics_completed.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: completed cleanup writes Prometheus metrics matching last-report.txt.${NC}"

# 2. Nothing-to-clean exit writes 0 counts/bytes and success 1.
metrics_quarantine_bytes=$(du -sb -- "$metrics_quarantine" | cut -f1)
rm -f "$metrics_file"
if ! LINUX_CLEANER_METRICS_FILE="$metrics_file" \
     run_test_case "Prometheus Metrics Nothing To Clean" 0 "metrics_nothing.log" \
       --config "$TEST_ENV_DIR/metrics.conf" --clean --force \
   || ! grep -qx 'linux_cleaner_last_run_success 1' "$metrics_file" \
   || ! grep -qx 'linux_cleaner_targets{result="cleaned"} 0' "$metrics_file" \
   || ! grep -qx 'linux_cleaner_targets{result="skipped"} 0' "$metrics_file" \
   || ! grep -qx 'linux_cleaner_targets{result="failed"} 0' "$metrics_file" \
   || ! grep -qx 'linux_cleaner_reclaimed_bytes{kind="quarantined"} 0' "$metrics_file" \
   || ! grep -qx 'linux_cleaner_reclaimed_bytes{kind="permanent"} 0' "$metrics_file" \
   || ! grep -qx "linux_cleaner_quarantine_bytes $metrics_quarantine_bytes" "$metrics_file"; then
  echo -e "${RED}FAIL: nothing-to-clean exit did not write zeroed Prometheus metrics with success 1.${NC}"
  cat "$metrics_file" "$TEST_ENV_DIR/metrics_nothing.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: nothing-to-clean cleanup exit writes zeroed Prometheus metrics with success 1.${NC}"

# 3. Failed target writes linux_cleaner_last_run_success 0 and failed=1.
cat > "$TEST_ENV_DIR/bin/uv" <<'FAIL_METRICS_UV'
#!/usr/bin/env bash
exit 1
FAIL_METRICS_UV
chmod +x "$TEST_ENV_DIR/bin/uv"
mkdir -p "$MOCK_HOME/.cache/uv"
printf 'safe|UV Cache|%s/.cache/uv|Failing UV cache|0||action:uv_cache_prune\n' "$MOCK_HOME" > "$TEST_ENV_DIR/metrics_fail.conf"
rm -f "$metrics_file"
if ! LINUX_CLEANER_METRICS_FILE="$metrics_file" \
     run_test_case "Prometheus Metrics Failed Target" 1 "metrics_failed.log" \
       --config "$TEST_ENV_DIR/metrics_fail.conf" --clean --force \
   || ! grep -qx 'linux_cleaner_last_run_success 0' "$metrics_file" \
   || ! grep -qx 'linux_cleaner_targets{result="cleaned"} 0' "$metrics_file" \
   || ! grep -qx 'linux_cleaner_targets{result="failed"} 1' "$metrics_file"; then
  echo -e "${RED}FAIL: failed target cleanup did not write linux_cleaner_last_run_success 0 and failed=1.${NC}"
  cat "$metrics_file" "$TEST_ENV_DIR/metrics_failed.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: failed target cleanup writes linux_cleaner_last_run_success 0 and failed=1.${NC}"

# 3b. linux_cleaner_last_success_timestamp_seconds is the newest healthy history
# record's time: a failed run keeps it; it is absent without a timed healthy record.
metrics_history="$XDG_STATE_HOME/linux-cleaner/history.tsv"
metrics_ok_expected=$(date -d '2020-01-05T12:00:00' +%s)
# Newer records are unhealthy (failed=1) or malformed (seven fields).
printf '%s\n' \
  $'2020-01-04T12:00:00\tnothing_to_clean\t0\t0\t0\t0\t0\t0' \
  $'2020-01-05T12:00:00\tcompleted\t1\t0\t0\t3\t10\t0' \
  $'2020-01-06T12:00:00\tcompleted\t1\t0\t1\t3\t10\t0' \
  $'2020-01-07T12:00:00\tinterrupted\t0\t0\t0\t1\t0\t0' \
  $'2020-01-08T12:00:00\tcompleted\t1\t0\t0\t3\t10' > "$metrics_history"
rm -f "$metrics_file"
if ! LINUX_CLEANER_METRICS_FILE="$metrics_file" \
     run_test_case "Prometheus Metrics Failed Run Keeps Last Success" 1 "metrics_last_success_kept.log" \
       --config "$TEST_ENV_DIR/metrics_fail.conf" --clean --force \
   || ! grep -qx 'linux_cleaner_last_run_success 0' "$metrics_file" \
   || ! grep -qx '# TYPE linux_cleaner_last_success_timestamp_seconds gauge' "$metrics_file" \
   || ! grep -qx "linux_cleaner_last_success_timestamp_seconds $metrics_ok_expected" "$metrics_file" \
   || [[ "$(wc -l < "$metrics_history")" -ne 6 ]]; then
  echo -e "${RED}FAIL: a failed run did not keep the newest healthy history record as linux_cleaner_last_success_timestamp_seconds.${NC}"
  cat "$metrics_file" "$metrics_history" "$TEST_ENV_DIR/metrics_last_success_kept.log" 2>/dev/null || true
  exit 1
fi
# A newest healthy record without a time, a symlinked history, and a fresh state
# directory with only failed runs all omit the gauge; other gauges stay.
metrics_history_real="$TEST_ENV_DIR/metrics_history_real.tsv"
printf '%s\n' $'2020-01-05T12:00:00\tcompleted\t1\t0\t0\t3\t10\t0' > "$metrics_history_real"
for metrics_ok_case in unknown-time symlink fresh; do
  rm -rf "$XDG_STATE_HOME/linux-cleaner"
  case "$metrics_ok_case" in
    unknown-time)
      mkdir -p "$XDG_STATE_HOME/linux-cleaner"
      printf '%s\n' \
        $'2020-01-05T12:00:00\tcompleted\t1\t0\t0\t3\t10\t0' \
        $'-\tnothing_to_clean\t0\t0\t0\t0\t0\t0' > "$metrics_history"
      ;;
    symlink)
      mkdir -p "$XDG_STATE_HOME/linux-cleaner"
      ln -s "$metrics_history_real" "$metrics_history"
      ;;
  esac
  rm -f "$metrics_file"
  if ! LINUX_CLEANER_METRICS_FILE="$metrics_file" \
       run_test_case "Prometheus Metrics Last Success Absent ($metrics_ok_case)" 1 "metrics_last_success_absent.log" \
         --config "$TEST_ENV_DIR/metrics_fail.conf" --clean --force \
     || ! grep -qx 'linux_cleaner_last_run_success 0' "$metrics_file" \
     || ! grep -qx 'linux_cleaner_targets{result="failed"} 1' "$metrics_file" \
     || grep -q 'linux_cleaner_last_success_timestamp_seconds' "$metrics_file" \
     || [[ "$(cat "$metrics_history_real")" != $'2020-01-05T12:00:00\tcompleted\t1\t0\t0\t3\t10\t0' ]] \
     || { [[ "$metrics_ok_case" == fresh ]] && [[ "$(wc -l < "$metrics_history")" -ne 1 ]]; }; then
    echo -e "${RED}FAIL: linux_cleaner_last_success_timestamp_seconds was exported without a timed healthy history record ($metrics_ok_case).${NC}"
    cat "$metrics_file" "$metrics_history" "$TEST_ENV_DIR/metrics_last_success_absent.log" 2>/dev/null || true
    exit 1
  fi
done
rm -f "$metrics_history_real"
echo -e "${GREEN}PASS: linux_cleaner_last_success_timestamp_seconds keeps the newest healthy history time across a failed run and is absent without one.${NC}"

# 4. Invalid relative path or line feed warns and does not fail the run or write a file.
truncate -s 512 "$MOCK_HOME/.cache/metrics_target/file.txt"
rm -f "$metrics_file"
if ! LINUX_CLEANER_METRICS_FILE="relative/metrics.prom" \
     run_test_case "Prometheus Metrics Relative Path Warning" 0 "metrics_rel.log" \
       --config "$TEST_ENV_DIR/metrics.conf" --clean --force \
   || ! grep -q "Warning: LINUX_CLEANER_METRICS_FILE must be a literal absolute file path without line feeds" "$TEST_ENV_DIR/metrics_rel.log" \
   || [[ -e "relative/metrics.prom" ]]; then
  echo -e "${RED}FAIL: relative LINUX_CLEANER_METRICS_FILE did not warn and succeed without writing.${NC}"
  cat "$TEST_ENV_DIR/metrics_rel.log" 2>/dev/null || true
  exit 1
fi
if ! LINUX_CLEANER_METRICS_FILE="$metrics_file"$'\n/evil' \
     run_test_case "Prometheus Metrics Line Feed Warning" 0 "metrics_lf.log" \
       --config "$TEST_ENV_DIR/metrics.conf" --clean --force \
   || ! grep -q "Warning: LINUX_CLEANER_METRICS_FILE must be a literal absolute file path without line feeds" "$TEST_ENV_DIR/metrics_lf.log" \
   || [[ -e "$metrics_file" ]]; then
  echo -e "${RED}FAIL: line-feed LINUX_CLEANER_METRICS_FILE did not warn and succeed without writing.${NC}"
  cat "$TEST_ENV_DIR/metrics_lf.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: invalid relative or line-feed LINUX_CLEANER_METRICS_FILE warns without failing the run.${NC}"

# 5. Symlinked target path is refused with a warning without modifying the symlink destination.
metrics_Real="$TEST_ENV_DIR/metrics_real_target.txt"
printf 'keep target intact\n' > "$metrics_Real"
ln -s "$metrics_Real" "$metrics_file"
truncate -s 512 "$MOCK_HOME/.cache/metrics_target/file.txt"
if ! LINUX_CLEANER_METRICS_FILE="$metrics_file" \
     run_test_case "Prometheus Metrics Symlink Target Refused" 0 "metrics_symlink.log" \
       --config "$TEST_ENV_DIR/metrics.conf" --clean --force \
   || ! grep -q "Warning: refusing to write cleanup metrics; '$metrics_file' is a symlink" "$TEST_ENV_DIR/metrics_symlink.log" \
   || [[ ! -L "$metrics_file" ]] \
   || [[ "$(cat "$metrics_Real")" != "keep target intact" ]]; then
  echo -e "${RED}FAIL: symlinked LINUX_CLEANER_METRICS_FILE was not refused or modified the target.${NC}"
  cat "$TEST_ENV_DIR/metrics_symlink.log" "$metrics_Real" 2>/dev/null || true
  exit 1
fi
rm -f "$metrics_file" "$metrics_Real"
echo -e "${GREEN}PASS: symlinked LINUX_CLEANER_METRICS_FILE is refused with a warning and leaves the target untouched.${NC}"

# 6. Without LINUX_CLEANER_METRICS_FILE, or in dry-run / read-only modes, nothing is written.
truncate -s 512 "$MOCK_HOME/.cache/metrics_target/file.txt"
if ! LINUX_CLEANER_METRICS_FILE="$metrics_file" \
     run_test_case "Prometheus Metrics Dry Run Writes Nothing" 0 "metrics_dry.log" \
       --config "$TEST_ENV_DIR/metrics.conf" --dry-run \
   || ! LINUX_CLEANER_METRICS_FILE="$metrics_file" \
     run_test_case "Prometheus Metrics Read Only Modes Write Nothing" 0 "metrics_ro.log" \
       --report \
   || ! run_test_case "Prometheus Metrics Unset Writes Nothing" 0 "metrics_unset.log" \
       --config "$TEST_ENV_DIR/metrics.conf" --clean --force \
   || [[ -e "$metrics_file" ]]; then
  echo -e "${RED}FAIL: dry-run, read-only mode, or unset LINUX_CLEANER_METRICS_FILE wrote a metrics file.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: dry-run, read-only modes, and unset LINUX_CLEANER_METRICS_FILE write nothing.${NC}"

# 7. Early non-zero cleanup exit before saving report (e.g. quarantine session creation failure) overwrites stale metrics with success 0 and a current timestamp while preserving exit status.
mkdir -p "$MOCK_HOME/.cache/metrics_target"
truncate -s 512 "$MOCK_HOME/.cache/metrics_target/file.txt"
cat > "$metrics_file" <<'STALE_METRICS'
# HELP linux_cleaner_last_run_timestamp_seconds Unix timestamp of the last cleanup run.
# TYPE linux_cleaner_last_run_timestamp_seconds gauge
linux_cleaner_last_run_timestamp_seconds 100
# HELP linux_cleaner_last_run_success Whether the last cleanup run succeeded (1) or failed/was interrupted (0).
# TYPE linux_cleaner_last_run_success gauge
linux_cleaner_last_run_success 1
# HELP linux_cleaner_targets Number of targets processed in the last cleanup run by result.
# TYPE linux_cleaner_targets gauge
linux_cleaner_targets{result="cleaned"} 5
linux_cleaner_targets{result="skipped"} 0
linux_cleaner_targets{result="failed"} 0
# HELP linux_cleaner_reclaimed_bytes Accounted bytes reclaimed in the last cleanup run by kind.
# TYPE linux_cleaner_reclaimed_bytes gauge
linux_cleaner_reclaimed_bytes{kind="quarantined"} 2048
linux_cleaner_reclaimed_bytes{kind="permanent"} 0
STALE_METRICS
rm -rf "$MOCK_HOME/.cache/linux-cleaner/quarantine"
mkdir -p "$MOCK_HOME/.cache/linux-cleaner"
printf 'not a directory\n' > "$MOCK_HOME/.cache/linux-cleaner/quarantine"
early_metrics_before=$(date +%s)
if ! LINUX_CLEANER_METRICS_FILE="$metrics_file" \
     run_test_case "Prometheus Metrics Early Non-Zero Exit" 1 "metrics_early_fail.log" \
       --config "$TEST_ENV_DIR/metrics.conf" --clean --trash --force \
   || ! grep -qx 'linux_cleaner_last_run_success 0' "$metrics_file" \
   || ! grep -qx 'linux_cleaner_targets{result="cleaned"} 0' "$metrics_file" \
   || ! grep -qx 'linux_cleaner_targets{result="skipped"} 0' "$metrics_file" \
   || ! grep -qx 'linux_cleaner_targets{result="failed"} 0' "$metrics_file" \
   || ! grep -qx 'linux_cleaner_reclaimed_bytes{kind="quarantined"} 0' "$metrics_file" \
   || ! grep -qx 'linux_cleaner_reclaimed_bytes{kind="permanent"} 0' "$metrics_file" \
   || ! python3 - "$metrics_file" "$early_metrics_before" <<'EARLY_METRICS_PY'
import pathlib, re, sys, time
lines = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8").splitlines()
before = int(sys.argv[2])
after = int(time.time()) + 2
ts_lines = [l for l in lines if l.startswith("linux_cleaner_last_run_timestamp_seconds ")]
assert len(ts_lines) == 1, lines
m = re.match(r"^linux_cleaner_last_run_timestamp_seconds ([1-9][0-9]*)$", ts_lines[0])
assert m is not None, ts_lines
ts = int(m.group(1))
assert before <= ts <= after, (before, ts, after)
EARLY_METRICS_PY
then
  rm -f "$MOCK_HOME/.cache/linux-cleaner/quarantine"
  echo -e "${RED}FAIL: early non-zero cleanup exit did not record linux_cleaner_last_run_success 0 with a current timestamp.${NC}"
  cat "$metrics_file" "$TEST_ENV_DIR/metrics_early_fail.log" 2>/dev/null || true
  exit 1
fi
rm -f "$MOCK_HOME/.cache/linux-cleaner/quarantine"
echo -e "${GREEN}PASS: early non-zero cleanup exit records linux_cleaner_last_run_success 0 with a current timestamp.${NC}"

# 7b. A mutating --retry-failed run that finds no failed target in the saved report exits 1
# after the mutation lock and must overwrite stale metrics with success 0 and zero counts.
mkdir -p "$MOCK_HOME/.cache/metrics_target"
truncate -s 512 "$MOCK_HOME/.cache/metrics_target/file.txt"
if ! run_test_case "Prometheus Metrics Retry Failed Setup Run" 0 "metrics_retry_setup.log" \
       --config "$TEST_ENV_DIR/metrics.conf" --clean --force; then
  echo -e "${RED}FAIL: the successful cleanup before the --retry-failed metrics case failed.${NC}"
  cat "$TEST_ENV_DIR/metrics_retry_setup.log" 2>/dev/null || true
  exit 1
fi
cat > "$metrics_file" <<'STALE_RETRY_METRICS'
# HELP linux_cleaner_last_run_timestamp_seconds Unix timestamp of the last cleanup run.
# TYPE linux_cleaner_last_run_timestamp_seconds gauge
linux_cleaner_last_run_timestamp_seconds 100
# HELP linux_cleaner_last_run_success Whether the last cleanup run succeeded (1) or failed/was interrupted (0).
# TYPE linux_cleaner_last_run_success gauge
linux_cleaner_last_run_success 1
# HELP linux_cleaner_targets Number of targets processed in the last cleanup run by result.
# TYPE linux_cleaner_targets gauge
linux_cleaner_targets{result="cleaned"} 5
linux_cleaner_targets{result="skipped"} 2
linux_cleaner_targets{result="failed"} 1
# HELP linux_cleaner_reclaimed_bytes Accounted bytes reclaimed in the last cleanup run by kind.
# TYPE linux_cleaner_reclaimed_bytes gauge
linux_cleaner_reclaimed_bytes{kind="quarantined"} 2048
linux_cleaner_reclaimed_bytes{kind="permanent"} 4096
STALE_RETRY_METRICS
retry_metrics_before=$(date +%s)
if ! LINUX_CLEANER_METRICS_FILE="$metrics_file" \
     run_test_case "Prometheus Metrics Retry Failed Without Failed Targets" 1 "metrics_retry_none.log" \
       --config "$TEST_ENV_DIR/metrics.conf" --clean --force --retry-failed \
   || ! grep -q "found no failed targets" "$TEST_ENV_DIR/metrics_retry_none.log" \
   || ! grep -qx 'linux_cleaner_last_run_success 0' "$metrics_file" \
   || ! grep -qx 'linux_cleaner_targets{result="cleaned"} 0' "$metrics_file" \
   || ! grep -qx 'linux_cleaner_targets{result="skipped"} 0' "$metrics_file" \
   || ! grep -qx 'linux_cleaner_targets{result="failed"} 0' "$metrics_file" \
   || ! grep -qx 'linux_cleaner_reclaimed_bytes{kind="quarantined"} 0' "$metrics_file" \
   || ! grep -qx 'linux_cleaner_reclaimed_bytes{kind="permanent"} 0' "$metrics_file" \
   || ! python3 - "$metrics_file" "$retry_metrics_before" <<'RETRY_METRICS_PY'
import pathlib, re, sys, time
lines = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8").splitlines()
before = int(sys.argv[2])
after = int(time.time()) + 2
ts_lines = [l for l in lines if l.startswith("linux_cleaner_last_run_timestamp_seconds ")]
assert len(ts_lines) == 1, lines
m = re.match(r"^linux_cleaner_last_run_timestamp_seconds ([1-9][0-9]*)$", ts_lines[0])
assert m is not None, ts_lines
ts = int(m.group(1))
assert before <= ts <= after, (before, ts, after)
RETRY_METRICS_PY
then
  echo -e "${RED}FAIL: a mutating --retry-failed run without failed targets did not record linux_cleaner_last_run_success 0 with a current timestamp and zero counts.${NC}"
  cat "$metrics_file" "$TEST_ENV_DIR/metrics_retry_none.log" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: a mutating --retry-failed run without failed targets records linux_cleaner_last_run_success 0 with a current timestamp and zero counts.${NC}"

# 8. Absent quarantine is zero; failed measurements omit stale samples and preserve other gauges.
setup_mock_env
for metrics_size_case in absent failure partial malformed; do
  metrics_dir="$TEST_ENV_DIR/metrics"
  metrics_file="$metrics_dir/linux_cleaner.prom"
  mkdir -p "$metrics_dir"
  printf '# No targets\n' > "$TEST_ENV_DIR/metrics.conf"
  printf 'linux_cleaner_quarantine_bytes 999\n' > "$metrics_file"
  if [[ "$metrics_size_case" != absent ]]; then
    mkdir -p "$MOCK_HOME/.cache/linux-cleaner/quarantine"
    cat > "$TEST_ENV_DIR/bin/du" <<'METRICS_SIZE_DU'
#!/usr/bin/env bash
if [[ "${1:-}" == -sb && "${!#}" == "$HOME/.cache/linux-cleaner/quarantine" ]]; then
  case "$METRICS_DU_FAILURE" in
    partial) printf '12345\t%s\n' "${!#}" ;;
    malformed) printf 'not-a-size\t%s\n' "${!#}"; exit 0 ;;
  esac
  exit 23
fi
real_du=$(PATH="${PATH#"$TEST_ENV_DIR/bin:"}" command -v du)
exec "$real_du" "$@"
METRICS_SIZE_DU
    chmod +x "$TEST_ENV_DIR/bin/du"
  fi
  if ! METRICS_DU_FAILURE="$metrics_size_case" LINUX_CLEANER_METRICS_FILE="$metrics_file" \
       run_test_case "Prometheus Quarantine Size $metrics_size_case" 0 "metrics_size.log" \
         --config "$TEST_ENV_DIR/metrics.conf" --clean --force \
     || ! python3 - "$metrics_file" "$TEST_ENV_DIR/metrics_size.log" "$metrics_size_case" <<'METRICS_SIZE_PY'
import pathlib, re, sys
text = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
lines = text.splitlines()
log = pathlib.Path(sys.argv[2]).read_text(encoding="utf-8")
assert any(re.fullmatch(r"linux_cleaner_last_run_timestamp_seconds [1-9][0-9]*", l) for l in lines), lines
assert "linux_cleaner_last_run_success 1" in lines, lines
for result in ("cleaned", "skipped", "failed"):
    assert f'linux_cleaner_targets{{result="{result}"}} 0' in lines, lines
for kind in ("quarantined", "permanent"):
    assert f'linux_cleaner_reclaimed_bytes{{kind="{kind}"}} 0' in lines, lines
if sys.argv[3] == "absent":
    assert "# HELP linux_cleaner_quarantine_bytes" in text
    assert "# TYPE linux_cleaner_quarantine_bytes gauge" in lines
    assert "linux_cleaner_quarantine_bytes 0" in lines, lines
    assert "omitting linux_cleaner_quarantine_bytes" not in log, log
else:
    assert not any(l.startswith("linux_cleaner_quarantine_bytes ") for l in lines), lines
    assert "Warning: could not measure quarantine size" in log, log
    assert "omitting linux_cleaner_quarantine_bytes" in log, log
assert not list(pathlib.Path(sys.argv[1]).parent.glob(".linux-cleaner-metrics.*"))
METRICS_SIZE_PY
  then
    echo -e "${RED}FAIL: quarantine size $metrics_size_case exported incorrect metrics or changed cleanup status.${NC}"
    cat "$metrics_file" "$TEST_ENV_DIR/metrics_size.log" 2>/dev/null || true
    exit 1
  fi
  echo -e "${GREEN}PASS: quarantine size $metrics_size_case preserves cleanup status and existing gauges.${NC}"
  setup_mock_env
done

# Last-run duration matches the report elapsed seconds. An early exit that still
# writes metrics, before any result line, omits the sample.
echo -e "\n${BOLD}Test Case: Prometheus Last Run Duration${NC}"
setup_mock_env
duration_dir="$TEST_ENV_DIR/duration_metrics"
mkdir -p "$duration_dir" "$MOCK_HOME/.cache/duration_target"
duration_file="$duration_dir/linux_cleaner.prom"
truncate -s 2049 "$MOCK_HOME/.cache/duration_target/file.txt"
cat > "$TEST_ENV_DIR/duration.conf" <<EOF
safe|Duration Target|$MOCK_HOME/.cache/duration_target/file.txt|Duration test target|0||
EOF
if ! LINUX_CLEANER_METRICS_FILE="$duration_file" \
     run_test_case "Prometheus Duration Completed Run" 0 "duration_completed.log" \
       --config "$TEST_ENV_DIR/duration.conf" --clean --force \
   || ! run_test_case "Prometheus Duration Report JSON" 0 "duration_completed.json" --report --json \
   || ! python3 - "$duration_file" "$TEST_ENV_DIR/duration_completed.json" <<'DURATION_PY'
import json, pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
report = json.loads(pathlib.Path(sys.argv[2]).read_text(encoding="utf-8"))
lines = text.splitlines()
elapsed = report["elapsed_seconds"]
assert isinstance(elapsed, int) and elapsed >= 0, report
sample = f"linux_cleaner_last_run_duration_seconds {elapsed}"
perm = 'linux_cleaner_reclaimed_bytes{kind="permanent"} ' + str(report["permanent_bytes"])
assert perm in lines, (perm, lines, report)
perm_i = lines.index(perm)
help_line = "# HELP linux_cleaner_last_run_duration_seconds Elapsed seconds of the last cleanup run."
type_line = "# TYPE linux_cleaner_last_run_duration_seconds gauge"
assert lines[perm_i + 1] == help_line, lines
assert lines[perm_i + 2] == type_line, lines
assert lines[perm_i + 3] == sample, (sample, lines, report)
q_help = "# HELP linux_cleaner_quarantine_bytes Current quarantine size in bytes."
assert lines[perm_i + 4] == q_help, lines
assert "linux_cleaner_last_run_success 1" in lines, lines
assert f'linux_cleaner_targets{{result="cleaned"}} {report["cleaned"]}' in lines, (lines, report)
assert f'linux_cleaner_targets{{result="skipped"}} {report["skipped"]}' in lines, (lines, report)
assert f'linux_cleaner_targets{{result="failed"}} {report["failed"]}' in lines, (lines, report)
assert f'linux_cleaner_reclaimed_bytes{{kind="quarantined"}} {report["quarantined_bytes"]}' in lines, (lines, report)
DURATION_PY
then
  echo -e "${RED}FAIL: completed cleanup duration did not match the report elapsed seconds.${NC}"
  cat "$duration_file" "$TEST_ENV_DIR/duration_completed.log" "$TEST_ENV_DIR/duration_completed.json" 2>/dev/null || true
  exit 1
fi
echo -e "${GREEN}PASS: completed cleanup duration matches the report elapsed seconds.${NC}"

mkdir -p "$MOCK_HOME/.cache/duration_target"
truncate -s 512 "$MOCK_HOME/.cache/duration_target/file.txt"
rm -rf "$MOCK_HOME/.cache/linux-cleaner/quarantine"
mkdir -p "$MOCK_HOME/.cache/linux-cleaner"
printf 'not a directory\n' > "$MOCK_HOME/.cache/linux-cleaner/quarantine"
rm -f "$duration_file"
if ! LINUX_CLEANER_METRICS_FILE="$duration_file" \
     run_test_case "Prometheus Duration Early Exit" 1 "duration_early.log" \
       --config "$TEST_ENV_DIR/duration.conf" --clean --trash --force \
   || ! grep -qx 'linux_cleaner_last_run_success 0' "$duration_file" \
   || ! grep -qx 'linux_cleaner_targets{result="cleaned"} 0' "$duration_file" \
   || ! grep -qx 'linux_cleaner_reclaimed_bytes{kind="permanent"} 0' "$duration_file" \
   || grep -q 'linux_cleaner_last_run_duration_seconds' "$duration_file"; then
  rm -f "$MOCK_HOME/.cache/linux-cleaner/quarantine"
  echo -e "${RED}FAIL: early exit before a result line wrote a duration sample.${NC}"
  cat "$duration_file" "$TEST_ENV_DIR/duration_early.log" 2>/dev/null || true
  exit 1
fi
rm -f "$MOCK_HOME/.cache/linux-cleaner/quarantine"
echo -e "${GREEN}PASS: early exit before a result line omits the duration sample.${NC}"

# Compaction-incomplete Target result: metrics and newline-named quarantine dirs.
echo -e "\n${BOLD}Test Case: Prometheus Metrics Target Result And Newline Quarantine Sessions${NC}"
setup_mock_env
if ! python3 - "$CLEANER_SH" "$MOCK_HOME" "$TEST_ENV_DIR" <<'METRICS_REPAIR_PY'
import json, os, pathlib, re, shutil, subprocess, sys

cleaner, home, root = map(pathlib.Path, sys.argv[1:])
state = root / "metrics-repair-state"
metrics_dir = root / "metrics-repair-out"
bin_dir = root / "metrics-repair-bin"
state.mkdir(parents=True)
metrics_dir.mkdir(parents=True)
bin_dir.mkdir(parents=True)

base_env = dict(
    os.environ,
    HOME=str(home),
    XDG_STATE_HOME=str(state),
    PATH=f"{bin_dir}:{root / 'bin'}:{os.environ['PATH']}",
    NO_COLOR="1",
)

def parse_gauges(prom_path):
    lines = prom_path.read_text(encoding="utf-8").splitlines()
    return lines, dict(line.split(None, 1) for line in lines if line and not line.startswith("#"))

# 1. End-to-end compaction-incomplete cleanup: metrics match --report --json.
t1 = home / ".cache/mr_t1"
t2 = home / ".cache/mr_t2"
skip_git = home / ".cache/mr_skip_repo/.git"
fail_uv = home / ".cache/uv"
for d in (t1, t2, skip_git, fail_uv):
    d.mkdir(parents=True)
(t1 / "a.bin").write_bytes(b"A" * 65536)
(t2 / "b.bin").write_bytes(b"B" * 1024)
(skip_git / "HEAD").write_text("ref: refs/heads/main\n", encoding="utf-8")

real_py = shutil.which("python3")
real_mv = shutil.which("mv")
py_stub = bin_dir / "python3"
py_stub.write_text(
    f'#!/usr/bin/env bash\nif [[ "${{!#}}" == */quarantine.meta ]]; then exit 1; fi\nexec "{real_py}" "$@"\n',
    encoding="utf-8",
)
py_stub.chmod(0o755)
mv_stub = bin_dir / "mv"
mv_stub.write_text(
    f'#!/usr/bin/env bash\nif [[ "${{!#}}" == */quarantine.meta ]]; then exit 1; fi\nexec "{real_mv}" "$@"\n',
    encoding="utf-8",
)
mv_stub.chmod(0o755)
uv_stub = bin_dir / "uv"
uv_stub.write_text("#!/usr/bin/env bash\nexit 1\n", encoding="utf-8")
uv_stub.chmod(0o755)

comp_conf = root / "metrics-compaction.conf"
comp_conf.write_text(
    f"safe|T1|{t1}|t1|0||\n"
    f"safe|T2|{t2}|t2|0||\n"
    f"safe|SkipGit|{skip_git}|skip git|0||\n"
    f"safe|FailUV|{fail_uv}|fail uv|0||action:uv_cache_prune\n",
    encoding="utf-8",
)
comp_metrics = metrics_dir / "compaction.prom"
try:
    r_comp = subprocess.run(
        [str(cleaner), "--config", str(comp_conf), "--clean", "--trash", "--force"],
        env=base_env | {"LINUX_CLEANER_METRICS_FILE": str(comp_metrics)},
        stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=30,
    )
finally:
    py_stub.unlink(missing_ok=True)
    mv_stub.unlink(missing_ok=True)
    uv_stub.unlink(missing_ok=True)

assert r_comp.returncode == 1, r_comp
saved_report = (state / "linux-cleaner/last-report.txt").read_text(encoding="utf-8")
assert "Result: incomplete (quarantine metadata)\n" in saved_report, saved_report
assert "Target result: cleaned=2 skipped=1 failed=1 elapsed=" in saved_report, saved_report
r_rep = subprocess.run(
    [str(cleaner), "--report", "--json"],
    env=base_env, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=20,
)
assert r_rep.returncode == 0, r_rep
rep = json.loads(r_rep.stdout)
assert rep["result"] == "incomplete" and rep["target_result"] == "completed", rep
assert (rep["cleaned"], rep["skipped"], rep["failed"]) == (2, 1, 1), rep
assert isinstance(rep["elapsed_seconds"], int) and rep["elapsed_seconds"] >= 0, rep
comp_lines, comp_gauges = parse_gauges(comp_metrics)
assert comp_gauges["linux_cleaner_last_run_success"] == "0", comp_lines
assert comp_gauges['linux_cleaner_targets{result="cleaned"}'] == "2", comp_lines
assert comp_gauges['linux_cleaner_targets{result="skipped"}'] == "1", comp_lines
assert comp_gauges['linux_cleaner_targets{result="failed"}'] == "1", comp_lines
assert comp_gauges['linux_cleaner_reclaimed_bytes{kind="quarantined"}'] == str(rep["quarantined_bytes"]), (comp_lines, rep)
assert comp_gauges['linux_cleaner_reclaimed_bytes{kind="permanent"}'] == "0", comp_lines
assert "# TYPE linux_cleaner_last_run_duration_seconds gauge" in comp_lines, comp_lines
assert comp_gauges["linux_cleaner_last_run_duration_seconds"] == str(rep["elapsed_seconds"]), (comp_lines, rep)

# 1b-1e. Compaction-failure --clean --trash --force --json parity (standalone,
#        with --trash-keep-days provisional snapshot, and on SIGTERM) plus silent
#        stdout when exiting after provisional started / retention-pending writes.
def write_compaction_fail_stubs():
    py_stub.write_text(
        f'#!/usr/bin/env bash\nif [[ "${{!#}}" == */quarantine.meta ]]; then exit 1; fi\nexec "{real_py}" "$@"\n',
        encoding="utf-8",
    )
    py_stub.chmod(0o755)
    mv_stub.write_text(
        f'#!/usr/bin/env bash\nif [[ "${{!#}}" == */quarantine.meta ]]; then exit 1; fi\nexec "{real_mv}" "$@"\n',
        encoding="utf-8",
    )
    mv_stub.chmod(0o755)

def run_report_json(env_override=None):
    r_j = subprocess.run(
        [str(cleaner), "--report", "--json"],
        env=base_env | (env_override or {}),
        stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=20,
    )
    assert r_j.returncode == 0 and r_j.stderr == "", r_j
    return r_j.stdout

def run_with_pid(args, env_override=None):
    return subprocess.run(
        ["bash", "-c", 'export CLEANER_TEST_PID=$$; exec "$@"', "_", str(cleaner), *args],
        env=base_env | (env_override or {}),
        stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=30,
    )

q_base_comp = home / ".cache/linux-cleaner/quarantine"
report_file = state / "linux-cleaner/last-report.txt"

# 1b. Standalone compaction-failure --clean --trash --force --json.
shutil.rmtree(q_base_comp, ignore_errors=True)
for d in (t1, t2, skip_git, fail_uv):
    d.mkdir(parents=True, exist_ok=True)
(t1 / "a.bin").write_bytes(b"A" * 65536)
(t2 / "b.bin").write_bytes(b"B" * 1024)
(skip_git / "HEAD").write_text("ref: refs/heads/main\n", encoding="utf-8")
write_compaction_fail_stubs()
uv_stub.write_text("#!/usr/bin/env bash\nexit 1\n", encoding="utf-8")
uv_stub.chmod(0o755)
try:
    r_comp_json = subprocess.run(
        [str(cleaner), "--config", str(comp_conf), "--clean", "--trash", "--force", "--json"],
        env=base_env, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=30,
    )
finally:
    py_stub.unlink(missing_ok=True)
    mv_stub.unlink(missing_ok=True)
    uv_stub.unlink(missing_ok=True)

assert r_comp_json.returncode == 1, r_comp_json
assert r_comp_json.stdout.count("\n") == 1 and r_comp_json.stdout.startswith("{") and r_comp_json.stdout.endswith("}\n"), r_comp_json
rep_comp_json = run_report_json()
assert r_comp_json.stdout == rep_comp_json, (r_comp_json.stdout, rep_comp_json)
d_comp = json.loads(r_comp_json.stdout)
assert d_comp["result"] == "incomplete" and d_comp["target_result"] == "completed", d_comp
assert (d_comp["cleaned"], d_comp["skipped"], d_comp["failed"]) == (2, 1, 1), d_comp
assert d_comp["failed_target_ids"] == ["failuv"], d_comp
assert d_comp["quarantined_bytes"] > 0 and d_comp["permanent_bytes"] == 0, d_comp
assert isinstance(d_comp["elapsed_seconds"], int) and d_comp["elapsed_seconds"] >= 0, d_comp
assert d_comp["retention_failed"] is None and d_comp["interrupted"] is None, d_comp
saved_comp = report_file.read_text(encoding="utf-8")
assert "Result: incomplete (quarantine metadata)\n" in saved_comp, saved_comp
assert sum(1 for ln in saved_comp.splitlines() if ln.startswith("Target result: ")) == 1, saved_comp

# 1c. Compaction failure with --trash-keep-days --json: provisional snapshot keeps
#     one Target result: line during retention, and final stdout matches --report --json.
shutil.rmtree(q_base_comp, ignore_errors=True)
old_sess = q_base_comp / "2020-01-01_00-00-00"
old_sess.mkdir(parents=True)
(old_sess / "0_old").write_text("old\n", encoding="utf-8")
(old_sess / "quarantine.meta").write_text(f"full|0_old|{home / 'old_orig'}|0:0\n", encoding="utf-8")
os.utime(old_sess, (1577836800, 1577836800))

t_ret = home / ".cache/mr_ret"
t_ret.mkdir(parents=True, exist_ok=True)
(t_ret / "r.bin").write_bytes(b"R" * 4096)
ret_conf = root / "metrics-compaction-ret.conf"
ret_conf.write_text(f"safe|RetT1|{t_ret}|ret t1|0||\n", encoding="utf-8")
ret_snap = root / "compaction-retention-provisional.txt"
ret_snap.unlink(missing_ok=True)
ret_hook = root / "compaction-ret-hook.sh"
ret_hook.write_text(
    'if [[ $$ == "${CLEANER_TEST_PID:-}" ]]; then\n'
    '  set -T\n'
    f'  trap \'if [[ ${{FUNCNAME[0]:-}} == purge_quarantine_sessions && ! -e "{ret_snap}" ]]; then cp -- "{report_file}" "{ret_snap}"; fi\' DEBUG\n'
    'fi\n',
    encoding="utf-8",
)
write_compaction_fail_stubs()
try:
    r_ret_json = run_with_pid(
        ["--config", str(ret_conf), "--clean", "--trash", "--force", "--trash-keep-days", "7", "--json"],
        {"BASH_ENV": str(ret_hook)},
    )
finally:
    py_stub.unlink(missing_ok=True)
    mv_stub.unlink(missing_ok=True)

assert r_ret_json.returncode == 1, r_ret_json
assert ret_snap.is_file(), "provisional retention report was not snapshotted"
snap_text = ret_snap.read_text(encoding="utf-8")
assert "Result: incomplete (quarantine metadata; retention pending)\n" in snap_text, snap_text
snap_tr_lines = [ln for ln in snap_text.splitlines() if ln.startswith("Target result: ")]
assert len(snap_tr_lines) == 1 and snap_tr_lines[0].startswith("Target result: cleaned=1 skipped=0 failed=0 elapsed="), snap_text
snap_state = root / "compaction-snap-state"
(snap_state / "linux-cleaner").mkdir(parents=True, exist_ok=True)
(snap_state / "linux-cleaner/last-report.txt").write_text(snap_text, encoding="utf-8")
d_snap = json.loads(run_report_json({"XDG_STATE_HOME": str(snap_state)}))
assert d_snap["result"] == "incomplete" and d_snap["target_result"] == "completed", d_snap
assert (d_snap["cleaned"], d_snap["skipped"], d_snap["failed"]) == (1, 0, 0), d_snap
assert d_snap["retention_failed"] is None and d_snap["quarantined_bytes"] > 0 and d_snap["permanent_bytes"] == 0, d_snap
r_snap_health = subprocess.run(
    [str(cleaner), "--report", "--check-health", "60"],
    env=base_env | {"XDG_STATE_HOME": str(snap_state)},
    stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=20,
)
assert r_snap_health.returncode == 1 and "cleanup did not finish (killed or still running)" in r_snap_health.stderr, r_snap_health

assert r_ret_json.stdout.count("\n") == 1 and r_ret_json.stdout.startswith("{") and r_ret_json.stdout.endswith("}\n"), r_ret_json
rep_ret_json = run_report_json()
assert r_ret_json.stdout == rep_ret_json, (r_ret_json.stdout, rep_ret_json)
d_ret = json.loads(r_ret_json.stdout)
assert d_ret["result"] == "incomplete" and d_ret["target_result"] == "completed", d_ret
assert (d_ret["cleaned"], d_ret["skipped"], d_ret["failed"]) == (1, 0, 0), d_ret
assert d_ret["retention_failed"] is False and d_ret["interrupted"] is None, d_ret
assert d_ret["quarantined_bytes"] == d_snap["quarantined_bytes"] and d_ret["permanent_bytes"] == 0, (d_ret, d_snap)
assert not old_sess.exists(), "expired session should have been purged by --trash-keep-days"

# 1d. SIGTERM compaction-failure --clean --trash --force --json (signal-time compaction).
shutil.rmtree(q_base_comp, ignore_errors=True)
t_sig1 = home / ".cache/mr_sig1"
t_sig_uv = home / ".cache/mr_sig_uv"
for d in (t_sig1, t_sig_uv):
    d.mkdir(parents=True, exist_ok=True)
(t_sig1 / "s.bin").write_bytes(b"S" * 8192)
(t_sig_uv / "u.bin").write_bytes(b"U" * 1024)
sig_conf = root / "metrics-compaction-sig.conf"
sig_conf.write_text(
    f"safe|SigT1|{t_sig1}|sig t1|0||\n"
    f"safe|SigUV|{t_sig_uv}|sig uv|0||action:uv_cache_prune\n",
    encoding="utf-8",
)
write_compaction_fail_stubs()
uv_stub.write_text('#!/usr/bin/env bash\nkill -TERM "$CLEANER_TEST_PID"\nexit 0\n', encoding="utf-8")
uv_stub.chmod(0o755)
try:
    r_sig_json = run_with_pid(
        ["--config", str(sig_conf), "--clean", "--trash", "--force", "--json"],
    )
finally:
    py_stub.unlink(missing_ok=True)
    mv_stub.unlink(missing_ok=True)
    uv_stub.unlink(missing_ok=True)

assert r_sig_json.returncode == 143, r_sig_json
assert r_sig_json.stdout.count("\n") == 1 and r_sig_json.stdout.startswith("{") and r_sig_json.stdout.endswith("}\n"), r_sig_json
rep_sig_json = run_report_json()
assert r_sig_json.stdout == rep_sig_json, (r_sig_json.stdout, rep_sig_json)
d_sig = json.loads(r_sig_json.stdout)
assert d_sig["result"] == "incomplete" and d_sig["target_result"] == "completed", d_sig
assert d_sig["interrupted"] == "SIGTERM" and (d_sig["cleaned"], d_sig["skipped"], d_sig["failed"]) == (1, 0, 0), d_sig
assert d_sig["quarantined_bytes"] > 0 and d_sig["permanent_bytes"] == 0, d_sig
saved_sig = report_file.read_text(encoding="utf-8")
assert "Result: incomplete (quarantine metadata)\n" in saved_sig, saved_sig
assert "Interrupted: SIGTERM before all targets finished\n" in saved_sig, saved_sig
assert sum(1 for ln in saved_sig.splitlines() if ln.startswith("Target result: ")) == 1, saved_sig

# 1e. Provisional started and retention-pending writes still emit no stdout JSON
#     when the run exits before save_last_cleanup_report.
t_prov = home / ".cache/mr_prov"
prov_conf = root / "metrics-provisional.conf"
prov_conf.write_text(f"safe|ProvT1|{t_prov}|prov t1|0||\n", encoding="utf-8")

# 1e-i. Early exit after provisional started write (symlinked quarantine base).
shutil.rmtree(q_base_comp, ignore_errors=True)
q_symlink_target = root / "q-symlink-target"
q_symlink_target.mkdir(parents=True, exist_ok=True)
q_base_comp.parent.mkdir(parents=True, exist_ok=True)
q_base_comp.symlink_to(q_symlink_target)
t_prov.mkdir(parents=True, exist_ok=True)
(t_prov / "p.bin").write_bytes(b"P" * 2048)
try:
    r_prov_started = subprocess.run(
        [str(cleaner), "--config", str(prov_conf), "--clean", "--trash", "--force", "--json"],
        env=base_env, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=30,
    )
finally:
    if q_base_comp.is_symlink():
        q_base_comp.unlink()
assert r_prov_started.returncode == 1 and r_prov_started.stdout == "", r_prov_started
assert "Result: incomplete (started " in report_file.read_text(encoding="utf-8"), report_file.read_text(encoding="utf-8")

# 1e-ii. Early exit after provisional retention-pending write (exit inside purge).
shutil.rmtree(q_base_comp, ignore_errors=True)
t_prov.mkdir(parents=True, exist_ok=True)
(t_prov / "p.bin").write_bytes(b"P" * 2048)
prov_ret_hook = root / "provisional-ret-exit-hook.sh"
prov_ret_hook.write_text(
    'if [[ $$ == "${CLEANER_TEST_PID:-}" ]]; then\n'
    '  set -T\n'
    '  trap \'if [[ ${FUNCNAME[0]:-} == purge_quarantine_sessions ]]; then exit 1; fi\' DEBUG\n'
    'fi\n',
    encoding="utf-8",
)
r_prov_ret = run_with_pid(
    ["--config", str(prov_conf), "--clean", "--trash", "--force", "--trash-keep-days", "7", "--json"],
    {"BASH_ENV": str(prov_ret_hook)},
)
assert r_prov_ret.returncode == 1 and r_prov_ret.stdout == "", r_prov_ret
saved_prov_ret = report_file.read_text(encoding="utf-8")
assert "Result: incomplete (retention pending)\n" in saved_prov_ret, saved_prov_ret
assert "Target result: cleaned=1 skipped=0 failed=0 elapsed=" in saved_prov_ret, saved_prov_ret

# 2. Standalone write_cleanup_metrics extraction: exact Target result: elapsed=7s,
#    incomplete with failed=0, early-abort without Target result:, and precedence.
source = cleaner.read_text(encoding="utf-8")
m_wcm = re.search(r"^write_cleanup_metrics\(\)\s*\{.*?^\}", source, re.M | re.S)
assert m_wcm is not None
harness = root / "wcm_harness.sh"
harness.write_text(
    "#!/bin/bash\nset -euo pipefail\n"
    "write_metrics_textfile() { local f=$1; shift 3; printf '%s\\n' \"$@\" > \"$f\"; }\n"
    + m_wcm.group(0) + "\nwrite_cleanup_metrics\n",
    encoding="utf-8",
)
clean_home = root / "wcm_clean_home"
clean_home.mkdir()
unit_cases = [
    (
        "compaction_incomplete",
        "Result: incomplete (quarantine metadata)\nTarget result: cleaned=2 skipped=1 failed=1 elapsed=7s\nAccounted bytes: quarantined=65536 permanent=0",
        "true",
        {"success": "0", "cleaned": "2", "skipped": "1", "failed": "1", "duration": "7", "quarantined": "65536"},
    ),
    (
        "compaction_incomplete_zero_failed",
        "Result: incomplete (quarantine metadata)\nTarget result: cleaned=2 skipped=1 failed=0 elapsed=7s\nAccounted bytes: quarantined=65536 permanent=0",
        "false",
        {"success": "0", "cleaned": "2", "skipped": "1", "failed": "0", "duration": "7", "quarantined": "65536"},
    ),
    (
        "early_abort_incomplete",
        "Result: incomplete (started 2026-01-01T00:00:00)",
        "true",
        {"success": "0", "cleaned": "0", "skipped": "0", "failed": "0", "duration": None, "quarantined": "0"},
    ),
    (
        "result_precedence_over_target_result",
        "Result: cleaned=1 skipped=0 failed=0 elapsed=2s\nTarget result: cleaned=9 skipped=9 failed=9 elapsed=99s\nAccounted bytes: quarantined=0 permanent=512",
        "false",
        {"success": "1", "cleaned": "1", "skipped": "0", "failed": "0", "duration": "2", "quarantined": "0"},
    ),
]
for name, report_text, op_failed, exp in unit_cases:
    out_prom = metrics_dir / f"{name}.prom"
    res = subprocess.run(
        ["bash", str(harness)],
        env=dict(
            os.environ,
            HOME=str(clean_home),
            LINUX_CLEANER_METRICS_FILE=str(out_prom),
            RESULT_REPORT_TEXT=report_text,
            OPERATION_FAILED=op_failed,
        ),
        stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=20,
    )
    assert res.returncode == 0 and not res.stderr, (name, res)
    ulines, ugauges = parse_gauges(out_prom)
    assert ugauges["linux_cleaner_last_run_success"] == exp["success"], (name, ulines)
    assert ugauges['linux_cleaner_targets{result="cleaned"}'] == exp["cleaned"], (name, ulines)
    assert ugauges['linux_cleaner_targets{result="skipped"}'] == exp["skipped"], (name, ulines)
    assert ugauges['linux_cleaner_targets{result="failed"}'] == exp["failed"], (name, ulines)
    assert ugauges['linux_cleaner_reclaimed_bytes{kind="quarantined"}'] == exp["quarantined"], (name, ulines)
    if exp["duration"] is None:
        assert "linux_cleaner_last_run_duration_seconds" not in ugauges, (name, ulines)
    else:
        assert ugauges["linux_cleaner_last_run_duration_seconds"] == exp["duration"], (name, ulines)

# 3. Newline-named directories under quarantine/ are excluded from session, held,
#    and corrupted gauges to match --list-sessions and --doctor.
q_base = home / ".cache/linux-cleaner/quarantine"
shutil.rmtree(q_base, ignore_errors=True)
for bad_name in ("bad\nsession", "trailing\n"):
    bad_dir = q_base / bad_name
    bad_dir.mkdir(parents=True)
    (bad_dir / ".hold").touch()
    (bad_dir / "0_orphan").write_text("orphan\n", encoding="utf-8")

empty_conf = root / "metrics-empty.conf"
empty_conf.write_text("# empty\n", encoding="utf-8")
nl_metrics = metrics_dir / "newline.prom"

def assert_session_parity(exp_sessions, exp_held, exp_corrupted, conf=empty_conf, extra_args=()):
    r_run = subprocess.run(
        [str(cleaner), "--config", str(conf), "--clean", "--force", *extra_args],
        env=base_env | {"LINUX_CLEANER_METRICS_FILE": str(nl_metrics)},
        stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=20,
    )
    assert r_run.returncode == 0, r_run
    r_ls = subprocess.run(
        [str(cleaner), "--list-sessions", "--json"],
        env=base_env, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=20,
    )
    assert r_ls.returncode == 0, r_ls
    ls = json.loads(r_ls.stdout)
    r_doc = subprocess.run(
        [str(cleaner), "--config", str(empty_conf), "--doctor", "--json"],
        env=base_env, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=20,
    )
    assert r_doc.returncode == 0, r_doc
    doc_q = json.loads(r_doc.stdout)["quarantine"]
    nlines, ngauges = parse_gauges(nl_metrics)
    assert len(ls["sessions"]) == exp_sessions and ls["corrupted_count"] == exp_corrupted, ls
    assert (doc_q["session_count"], doc_q["held_count"], doc_q["corrupted_count"]) == (
        exp_sessions, exp_held, exp_corrupted
    ), doc_q
    assert ngauges["linux_cleaner_quarantine_sessions"] == str(exp_sessions), nlines
    assert ngauges["linux_cleaner_quarantine_held_sessions"] == str(exp_held), nlines
    assert ngauges["linux_cleaner_quarantine_corrupted_sessions"] == str(exp_corrupted), nlines
    assert isinstance(doc_q["total_bytes"], int), doc_q
    assert doc_q["total_bytes"] == int(ngauges["linux_cleaner_quarantine_bytes"]), (doc_q, nlines)

# 3a. Only newline-named directories present -> 0/0/0 across metrics, --list-sessions, --doctor.
assert_session_parity(0, 0, 0)

# 3b. Valid session alongside newline-named directories -> 1/0/0, then held -> 1/1/0.
valid_src = home / ".cache/mr_valid"
valid_src.mkdir(parents=True)
(valid_src / "payload.txt").write_text("ok\n", encoding="utf-8")
valid_conf = root / "metrics-valid.conf"
valid_conf.write_text(f"safe|Valid|{valid_src}|valid|0||\n", encoding="utf-8")
assert_session_parity(1, 0, 0, conf=valid_conf, extra_args=("--trash",))

r_hold = subprocess.run(
    [str(cleaner), "--hold-session", "latest"],
    env=base_env, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=20,
)
assert r_hold.returncode == 0, r_hold
assert_session_parity(1, 1, 0)
METRICS_REPAIR_PY
then
  echo -e "${RED}FAIL: compaction-incomplete Target result: or newline-named quarantine session metrics drifted.${NC}"
  exit 1
fi
echo -e "${GREEN}PASS: compaction-incomplete Target result: metrics and newline-named quarantine sessions match reports and session audits.${NC}"

echo -e "\n${BOLD}Test Case: Optional Outputs Preserve Reports, Quarantine And The Mutation Lock${NC}"
setup_mock_env
python3 - "$CLEANER_SH" "$MOCK_HOME" "$TEST_ENV_DIR" <<'OUTPUT_STATE_PY'
import fcntl, json, os, pathlib, subprocess, sys

cleaner, home, root = map(pathlib.Path, sys.argv[1:])
state = root / "output-state"
report = state / "linux-cleaner/last-report.txt"
lock = home / ".cache/linux-cleaner/cleaner.lock"
report.parent.mkdir(parents=True)
lock.parent.mkdir(parents=True)
(home / "state-alias").symlink_to(state)
(home / "cache-alias").symlink_to(home / ".cache")
report_alias = home / "state-alias/linux-cleaner/last-report.txt"
lock_alias = home / "cache-alias/linux-cleaner/cleaner.lock"
config = root / "outputs.conf"
targets = [home / "first", home / "second"]
config.write_text("".join(f"safe|{p.name}|{p}|output test|0||\n" for p in targets))
env = dict(os.environ, HOME=str(home), XDG_STATE_HOME=str(state), PATH=str(root / "bin") + ":" + os.environ["PATH"])

def run(*args, status=0, **settings):
    result = subprocess.run([cleaner, "--config", config, *args], env=env | settings,
                            stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=20)
    assert result.returncode == status, result
    return result

# A preview must not claim a reserved filename even before the first mutation.
for dest in (report_alias, lock_alias):
    preview = run("--dry-run", LINUX_CLEANER_PREVIEW_METRICS_FILE=dest)
    assert not dest.exists() and "refusing preview metrics" in preview.stderr, (dest, preview)

for target in targets:
    target.write_text("clean me\n")
lock.touch()
lock_stat = lock.stat()
cleanup = run("--force", "--log", lock_alias, "--log-max-size", "1", LINUX_CLEANER_METRICS_FILE=report_alias)
assert "refusing operation log" in cleanup.stderr and "refusing cleanup metrics" in cleanup.stderr, cleanup
assert json.loads(run("--report", "--json").stdout)["cleaned"] == 2
assert os.path.samestat(lock.stat(), lock_stat) and lock.stat().st_size == 0
assert not lock.with_name("cleaner.lock.1").exists()

# A preview takes no mutation lock of its own. The next cleaner must still contend.
with lock.open("rb") as holder:
    fcntl.flock(holder, fcntl.LOCK_EX | fcntl.LOCK_NB)
    preview = run("--dry-run", LINUX_CLEANER_PREVIEW_METRICS_FILE=lock_alias)
    contender = run("--force", status=1)
    assert "refusing preview metrics" in preview.stderr and "another linux-cleaner run is in progress" in contender.stderr
    assert os.path.samestat(lock.stat(), os.fstat(holder.fileno()))

meta = lock.parent / "quarantine/2026-01-01_00-00-00/quarantine.meta"
meta.parent.mkdir(parents=True)
meta.write_text("keep session metadata\n")
report_link = home / "report.prom"
os.link(report, report_link)
for dest in (report_link, meta):
    before, contents = dest.stat(), dest.read_bytes()
    preview = run("--dry-run", LINUX_CLEANER_PREVIEW_METRICS_FILE=dest)
    assert "refusing preview metrics" in preview.stderr and os.path.samestat(dest.stat(), before), (dest, preview)
    assert dest.read_bytes() == contents, dest

# Only the backup collides. A safe log with the same basename as the report still appends.
log = home / "last-report.txt"
backup = home / "last-report.txt.1"
log.write_text("prior log\n")
os.link(lock, backup)
targets[0].write_text("clean again\n")
cleanup = run("--force", "--log", log, "--log-max-size", "1")
assert "refusing log rotation" in cleanup.stderr and backup.samefile(lock), cleanup
history = log.read_text()
assert history.startswith("prior log\n") and "mode=delete" in history, history
OUTPUT_STATE_PY
echo -e "${GREEN}PASS: optional outputs preserve the saved report, quarantine metadata and lock contention.${NC}"
