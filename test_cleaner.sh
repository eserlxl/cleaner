#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later

# Automated test suite for refactored cleaner.sh

# shellcheck source=tests/lib/harness.sh
source "$(dirname "${BASH_SOURCE[0]}")/tests/lib/harness.sh"

for _test_case_file in "$SCRIPT_DIR"/tests/cases/[0-9][0-9]-*.sh; do
  # shellcheck source=/dev/null
  source "$_test_case_file"
done

echo -e "\n${BOLD}${GREEN}All refactored tests passed successfully!${NC}"
exit 0
