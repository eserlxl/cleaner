# shellcheck shell=bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Shared harness variables are consumed by test_cleaner.sh and tests/cases/*.sh.
# shellcheck disable=SC2034

# Automated test suite for refactored cleaner.sh

set -euo pipefail
umask 022

# Drop caller output paths, mock hooks and Git routing once, before fixture
# setup. Individual cases can then export the settings they exercise.
unset -v "${!LINUX_CLEANER_@}" "${!MOCK_@}" "${!GIT_@}" "${!XDG_@}" NO_COLOR

# Preserve UTF-8 character encoding while keeping harness [a-z]/[A-Z] ranges,
# sort order, and bash/coreutils diagnostics deterministic on hosts whose locale
# is e.g. tr_TR.UTF-8; explicit LC_ALL=tr_TR.UTF-8 test cases below still override
# LC_COLLATE=C and LC_MESSAGES=C.
if [[ -n "${LC_ALL:-}" ]]; then
  export LANG="$LC_ALL" LC_CTYPE="$LC_ALL"
  unset LC_ALL
fi
export LC_COLLATE=C LC_MESSAGES=C

# Find absolute path of the cleaner.sh directory
SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CLEANER_SH="$SCRIPT_DIR/cleaner.sh"

# Colors for test output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
BOLD='\033[1m'
NC='\033[0m'

# The caller supplies a scratch parent. Only the child created by mktemp is ours.
test_env_parent=${TEST_ENV_DIR:-$SCRIPT_DIR/test_env}
mkdir -p -- "$test_env_parent" || exit 1
test_run_dir=$(CDPATH='' cd -P -- "$test_env_parent/." && mktemp -d -- "$PWD/run.XXXXXXXX") || exit 1
exec {test_run_fd}<"$test_run_dir" || exit 1
readonly test_run_dir test_run_fd
export TEST_ENV_DIR="$test_run_dir"
MOCK_HOME="$TEST_ENV_DIR/mock_home"
# Direct fixture commands use the mock home and ignore system Git settings.
export HOME="$MOCK_HOME" GIT_CONFIG_NOSYSTEM=1
# Last-report state stays inside the disposable test env.
export XDG_STATE_HOME="$TEST_ENV_DIR/xdg-state"
OUTSIDE_DIR="$TEST_ENV_DIR/outside_dir"

# Pin the traversal to the opened directory and verify its name before reuse.
empty_test_dir() (
  cd -P -- "$1" || exit 1
  if [[ ! . -ef /proc/self/fd/$test_run_fd ]]; then
    printf 'Refusing to clean a different test directory: %s\n' "$1" >&2
    exit 1
  fi
  find . -xdev -mindepth 1 -delete && [[ . -ef "$1" ]]
)

cleanup() {
  echo -e "${BLUE}Cleaning up test environment...${NC}"
  empty_test_dir "$test_run_dir" && rmdir -- "$test_run_dir"
}
trap cleanup EXIT

echo -e "${BOLD}${BLUE}=== Running Refactored Cleaner Test Suite ===${NC}"

# Setup mock directory structure and populate test files
setup_mock_env() {
  empty_test_dir "$TEST_ENV_DIR" || return 1
  
  echo -e "${BLUE}Setting up mock directory structure...${NC}"
  mkdir -p "$MOCK_HOME/.npm/_cacache"
  mkdir -p "$MOCK_HOME/.gemini/tmp"
  mkdir -p "$MOCK_HOME/.cache/aurman"
  mkdir -p "$MOCK_HOME/.cache/yarn"
  mkdir -p "$MOCK_HOME/.cache/medium_test"
  mkdir -p "$MOCK_HOME/.cache/danger_test"
  mkdir -p "$MOCK_HOME/tilde~test"
  mkdir -p "$OUTSIDE_DIR"
  
  # Create a mock bin directory for stubs (like pgrep)
  mkdir -p "$TEST_ENV_DIR/bin"
  cat << 'EOF' > "$TEST_ENV_DIR/bin/pgrep"
#!/usr/bin/env bash
# Mock pgrep command
# -x matches the whole process name as a regular expression, like the real pgrep.
# The mocked binary is "mock_running_proc", but the kernel stores only its first 15
# bytes, and real pgrep refuses a plain -x pattern longer than that.
# "-x -- NAME" is the same as "-x NAME": drop the end-of-options marker.
if [[ "$1" == "-x" && "${2:-}" == "--" ]]; then
  set -- "$1" "${@:3}"
fi
if [[ "$1" == "-x" && "$2" =~ ^[[:alnum:]._-]+$ ]] && (LC_ALL=C; (( ${#2} > 15 ))); then
  echo "pgrep: pattern that searches for process name longer than 15 characters will result in zero matches" >&2
  exit 1
fi
if [[ "$1" == "-x" && "mock_running_pr" =~ ^($2)$ ]]; then
  exit 0
fi
# -f matches the full command line. Answer with the PID of a real process the suite
# started, so the caller's liveness and ancestry checks see a genuine sibling rather
# than a fabricated number.
if [[ "$1" == "-f" ]]; then
  shift
  [[ "$1" == "--" ]] && shift
  if [[ "$1" == *mock_cmdline_proc* && -r "${TEST_ENV_DIR:-}/mock_cmdline_pid" ]]; then
    cat "${TEST_ENV_DIR}/mock_cmdline_pid"
    exit 0
  fi
  exit 1
fi
exit 1
EOF
  chmod +x "$TEST_ENV_DIR/bin/pgrep"

  cat << 'EOF' > "$TEST_ENV_DIR/bin/sudo"
#!/usr/bin/env bash
# Mock sudo command

# Optional call log, so a test can prove whether sudo was invoked (including -n / -v probes).
if [[ -n "${MOCK_SUDO_LOG:-}" ]]; then
  printf '%s\n' "$*" >> "$MOCK_SUDO_LOG"
fi

# Handle flags
while [[ $# -gt 0 ]]; do
  case "$1" in
    -n|-v)
      exit 0
      ;;
    *)
      break
      ;;
  esac
done

# Test-only privilege shim: make an unreadable target accessible when the
# cleaner reaches it through its sudo branch.
if [[ -n "${MOCK_SUDO_UNLOCK_PATH:-}" && "${1:-}" == "find" ]]; then
  chmod u+rwx "$MOCK_SUDO_UNLOCK_PATH"
fi

# Test-only race hook: an executable that runs with the privileged command's
# arguments just before it, so a test can swap a user-owned path for a symlink
# at the moment a real user (or same-user malware) could.
if [[ -n "${MOCK_SUDO_BEFORE:-}" && -x "$MOCK_SUDO_BEFORE" ]]; then
  "$MOCK_SUDO_BEFORE" "$@"
fi

exec "$@"
EOF
  chmod +x "$TEST_ENV_DIR/bin/sudo"
 
  cat << 'EOF' > "$TEST_ENV_DIR/bin/paccache"
#!/usr/bin/env bash
# Mock paccache command; MOCK_PACCACHE_PRUNE names a file it prunes, as a real
# keep-N run removes old packages, so the action has bytes to credit.
echo "Mock paccache called with: $@"
[[ -n "${MOCK_PACCACHE_PRUNE:-}" ]] && rm -f -- "$MOCK_PACCACHE_PRUNE"
exit 0
EOF
  chmod +x "$TEST_ENV_DIR/bin/paccache"

  cat << 'EOF' > "$TEST_ENV_DIR/bin/pacman"
#!/usr/bin/env bash
# Mock pacman command
echo "Mock pacman called with: $@"
exit 0
EOF
  chmod +x "$TEST_ENV_DIR/bin/pacman"

  # Cross-distro package-manager mocks (apt/apt-get/dnf/zypper/apk), same template as above.
  local _mgr
  for _mgr in apt apt-get dnf zypper apk; do
    cat > "$TEST_ENV_DIR/bin/$_mgr" << EOF
#!/usr/bin/env bash
# Mock $_mgr command
echo "Mock $_mgr called with: \$@"
exit 0
EOF
    chmod +x "$TEST_ENV_DIR/bin/$_mgr"
  done

  # User-level prune action mocks (uv, pnpm, hf, nix-store, flatpak)
  local _uact
  for _uact in uv pnpm hf nix-store flatpak; do
    cat > "$TEST_ENV_DIR/bin/$_uact" << EOF
#!/usr/bin/env bash
# Mock $_uact command
if [[ -n "\${MOCK_USER_ACTION_LOG:-}" ]]; then
  printf '%s %s\n' "$_uact" "\$*" >> "\$MOCK_USER_ACTION_LOG"
fi
echo "Mock $_uact called with: \$@"
exit 0
EOF
    chmod +x "$TEST_ENV_DIR/bin/$_uact"
  done

  cat << 'EOF' > "$TEST_ENV_DIR/bin/systemctl"
#!/usr/bin/env bash
# Mock systemctl command
echo "not-found"
exit 4
EOF
  chmod +x "$TEST_ENV_DIR/bin/systemctl"

  # Create dummy files
  echo "dummy npm cache" > "$MOCK_HOME/.npm/_cacache/cache1.txt"
  truncate -s 2M "$MOCK_HOME/.npm/_cacache/cache1.txt"
  echo "dummy aurman pkg" > "$MOCK_HOME/.cache/aurman/pkg1.tar.zst"
  echo "dummy yarn cache" > "$MOCK_HOME/.cache/yarn/yarn-cache.json"
  echo "dummy medium" > "$MOCK_HOME/.cache/medium_test/medium.txt"
  echo "dummy danger" > "$MOCK_HOME/.cache/danger_test/danger.txt"
  echo "dummy file outside home" > "$OUTSIDE_DIR/outside.txt"
  echo "should not be affected by tilde expansion" > "$MOCK_HOME/tilde~test/backup.txt"
  
  # Create files with specific modification times for age filter tests
  # Note: touch -d requires date/GNU format. On Linux:
  touch -d "10 days ago" "$MOCK_HOME/.gemini/tmp/old_file.tmp"
  touch -d "2 days ago" "$MOCK_HOME/.gemini/tmp/new_file.tmp"
  
  # Create nested symlinks with specific times to test age filter on symlinks
  ln -s "$MOCK_HOME/.npm/_cacache/cache1.txt" "$MOCK_HOME/.gemini/tmp/old_link.tmp"
  touch -h -d "10 days ago" "$MOCK_HOME/.gemini/tmp/old_link.tmp"
  
  ln -s "$MOCK_HOME/.npm/_cacache/cache1.txt" "$MOCK_HOME/.gemini/tmp/new_link.tmp"
  touch -h -d "2 days ago" "$MOCK_HOME/.gemini/tmp/new_link.tmp"

  # Setup a bad symlink (Symlink Guard test)
  # bad_symlink itself points to OUTSIDE_DIR
  ln -s "$OUTSIDE_DIR" "$MOCK_HOME/bad_symlink"

  # Create test configuration file (pipe-delimited)
  cat << EOF > "$TEST_ENV_DIR/test_cleaner.conf"
# RISK|NAME|PATH|DESCRIPTION|MIN_AGE_DAYS|CHECK_PROCESSES|ACTION
safe|NPM Cache|\$HOME/.npm/_cacache|Mock NPM cache|0|node,npm|
safe|Gemini Temp|\$HOME/.gemini/tmp|Mock Gemini temporary files|7|gemini|
safe|Aurman Cache|\$HOME/.cache/aurman|Mock Aurman package cache|0|aurman|
safe|Yarn Cache|\$HOME/.cache/yarn|Mock Yarn package cache|0|mock_running_proc|
safe|Tilde Tilde Test|\$HOME/tilde~test|Tilde character in name test|0||
safe|Symlink Danger|\$HOME/bad_symlink|Symlink pointing to outside dir|0||
safe|Outside HOME Target|$OUTSIDE_DIR|Target outside HOME boundary|0||
medium|Medium Risk Target|\$HOME/.cache/medium_test|Mock medium risk|0||
danger|Danger Risk Target|\$HOME/.cache/danger_test|Mock danger risk|0||
EOF
}

# Run a test and output result
run_test_case() {
  local test_name="$1"
  local expected_exit="$2"
  local log_filename="$3"
  shift 3
  
  echo -e "\n${BOLD}Test Case: $test_name${NC}"
  
  # Export mock HOME and prepend mock bin to PATH so cleaner uses the mocked pgrep
  local exit_code=0
  PATH="$TEST_ENV_DIR/bin:$PATH" HOME="$MOCK_HOME" "$CLEANER_SH" "$@" < /dev/null > "$TEST_ENV_DIR/$log_filename" 2>&1 || exit_code=$?
  
  if [[ $exit_code -ne $expected_exit ]]; then
    echo -e "${RED}FAIL: Expected exit code $expected_exit, got $exit_code${NC}"
    echo "--- Log Output ---"
    cat "$TEST_ENV_DIR/$log_filename"
    return 1
  fi
  
  return 0
}

CLEANER_TEST_HARNESS_LOADED=1
