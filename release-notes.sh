#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later

# Release-notes helper for CHANGELOG.md (Keep a Changelog format).
#
#   release-notes.sh extract <version>         Print that version's changelog section.
#   release-notes.sh roll <version> [<date>]   Move the [Unreleased] entries under a new
#                                              "## [<version>] - <date>" heading, rewrite
#                                              the compare/tag link footer, and roll any
#                                              Unreleased rows in docs/test-coverage-matrix.md
#                                              (or COVERAGE_MATRIX) into the release inventory.
#
# This lives as a tracked, tested script rather than as inline awk inside the release
# workflow: an extractor embedded in YAML is covered by no test, and this one decides
# what a published release says.

set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHANGELOG="${CHANGELOG:-$SCRIPT_DIR/CHANGELOG.md}"

usage() {
  echo "Usage: $(basename "$0") extract <version> | roll <version> [<YYYY-MM-DD>]" >&2
}

check_readable_file() {
  local path="$1" label="$2"
  if [[ ! -f "$path" ]]; then
    echo "Error: $label not found at '$path'." >&2
    exit 1
  fi
  if [[ ! -r "$path" ]]; then
    echo "Error: $label at '$path' is not readable." >&2
    exit 1
  fi
  # Refuse unresolved git merge-conflict markers before extracting or rewriting.
  local conflict_rc=0
  LC_ALL=C grep -qE '^(<<<<<<< |=======$|>>>>>>> )' "$path" 2>/dev/null || conflict_rc=$?
  if [[ "$conflict_rc" -eq 0 ]]; then
    echo "Error: '$path' contains merge-conflict markers." >&2
    exit 1
  elif [[ "$conflict_rc" -ne 1 ]]; then
    echo "Error: could not read '$path'." >&2
    exit 1
  fi
}

check_changelog_file() {
  check_readable_file "$CHANGELOG" "changelog"
}

save_changelog_for_rollback() {
  local backup="$1"
  # Retain the original inode, including any other links to it. A standalone
  # file can also be saved on filesystems without hard links.
  ln -fPT -- "$CHANGELOG" "$backup" 2>/dev/null && return 0
  [[ "$(stat -c %h -- "$CHANGELOG")" == 1 ]] && cp -aT -- "$CHANGELOG" "$backup"
}

# Print the changelog block for <version>. The block ends at the next '## [' heading,
# at the trailing link-definition footer ('[1.0.0]: https://...'), or at EOF. The footer
# stop is not cosmetic: a link definition does not start with '## [', so an extractor
# that stops only on headings drags the whole footer into the newest release's notes.
extract() {
  local version="$1"

  check_changelog_file

  local notes
  notes=$(awk -v ver="$version" '
    # Literal match: a version is a section label, not a regular expression.
    index($0, "## [" ver "]") == 1 { inblk = 1; next }
    inblk && /^## \[/          { exit }
    inblk && /^\[[^]]+\]: /    { exit }
    inblk                      { print }
  ' "$CHANGELOG")

  # No section for this version. Fail loudly: a release published with an empty body is
  # worse than a release that refused to publish, and it cannot be un-published cleanly.
  if [[ -z "${notes//[[:space:]]/}" ]]; then
    echo "Error: no changelog section found for version '$version' in '$CHANGELOG'." >&2
    exit 1
  fi

  printf '%s\n' "$notes"
}

# Move the [Unreleased] entries under "## [<version>] - <date>", rewrite the footer
# (moving the [Unreleased] compare link base to v<version> and adding the <version> tag
# link), and roll any Unreleased rows in docs/test-coverage-matrix.md (or COVERAGE_MATRIX)
# under "## <version> shipped feature inventory". Stage both rewrites before publishing,
# and keep the original changelog available until the matrix rename succeeds.
roll() {
  local version="$1" date base tmp backup=""
  local matrix_file="" roll_matrix=0 matrix_tmp=""
  if [[ $# -ge 2 ]]; then
    date="$2"
  else
    date=$(LC_ALL=C date +%F)
  fi

  if [[ ! "$version" =~ ^[0123456789]+\.[0123456789]+\.[0123456789]+$ ]]; then
    echo "Error: version '$version' is not X.Y.Z." >&2
    exit 1
  fi
  if [[ ! "$date" =~ ^[0123456789]{4}-[0123456789]{2}-[0123456789]{2}$ ]] || [[ "$(LC_ALL=C date -d "$date" +%F 2>/dev/null)" != "$date" ]]; then
    echo "Error: date '$date' is not YYYY-MM-DD." >&2
    exit 1
  fi
  check_changelog_file
  # Only grep's "no match" (1) may continue; 2 means the check itself failed.
  local dup_rc=0
  LC_ALL=C grep -q "^## \[${version//./\\.}\]" "$CHANGELOG" || dup_rc=$?
  if [[ "$dup_rc" -eq 0 ]]; then
    echo "Error: '$CHANGELOG' already has a section for version '$version'." >&2
    exit 1
  elif [[ "$dup_rc" -ne 1 ]]; then
    echo "Error: could not check '$CHANGELOG' for an existing '$version' section." >&2
    exit 1
  fi
  if ! base=$(LC_ALL=C sed -n 's|^\[Unreleased\]: \(.*\)/compare/v[0123456789][0123456789.]*\.\.\.HEAD$|\1|p;T;q' "$CHANGELOG") \
     || [[ -z "$base" ]]; then
    echo "Error: no '[Unreleased]: <url>/compare/v<version>...HEAD' link found in '$CHANGELOG'." >&2
    exit 1
  fi
  if ! awk '
    /^## \[Unreleased\]/ { inblk = 1; next }
    inblk && (/^## \[/ || /^\[[^]]+\]: /) { exit }
    inblk && NF && !/^#/ { found = 1; exit }
    END { exit !found }
  ' "$CHANGELOG"; then
    echo "Error: the [Unreleased] section of '$CHANGELOG' has no entries to roll." >&2
    exit 1
  fi

  # Compare the directory entry that mv will replace. A relative path can name
  # the repo changelog, while a linked fixture in another directory has its own entry.
  local changelog_name="${CHANGELOG##*/}"
  local changelog_dir="${CHANGELOG%"$changelog_name"}."
  if [[ -n "${COVERAGE_MATRIX+x}" ||
        ( "$changelog_name" == CHANGELOG.md && "$changelog_dir" -ef "$SCRIPT_DIR" ) ]]; then
    matrix_file="${COVERAGE_MATRIX-$SCRIPT_DIR/docs/test-coverage-matrix.md}"
    check_readable_file "$matrix_file" "coverage matrix"
    local mh_rc=0
    LC_ALL=C grep -qE '^## Unreleased[[:space:]]*$' "$matrix_file" || mh_rc=$?
    if [[ "$mh_rc" -eq 1 ]]; then
      echo "Error: no '## Unreleased' heading found in '$matrix_file'." >&2
      exit 1
    elif [[ "$mh_rc" -ne 0 ]]; then
      echo "Error: could not check '$matrix_file' for a '## Unreleased' heading." >&2
      exit 1
    fi
    local mdup_rc=0
    LC_ALL=C grep -q "^## ${version//./\\.} shipped feature inventory" "$matrix_file" || mdup_rc=$?
    if [[ "$mdup_rc" -eq 0 ]]; then
      echo "Error: '$matrix_file' already has a section for version '$version'." >&2
      exit 1
    elif [[ "$mdup_rc" -ne 1 ]]; then
      echo "Error: could not check '$matrix_file' for an existing '$version' section." >&2
      exit 1
    fi
    if LC_ALL=C awk '
      /^## Unreleased[[:space:]]*$/ { inblk = 1; next }
      inblk && /^## /               { exit }
      inblk && /^\| U-[0123456789]+/ { found = 1; exit }
      END { exit !found }
    ' "$matrix_file"; then
      roll_matrix=1
    fi
  fi

  if ! tmp=$(mktemp "$CHANGELOG.roll.XXXXXX"); then
    echo "Error: failed to rewrite '$CHANGELOG'." >&2
    exit 1
  fi
  if ! awk -v ver="$version" -v date="$date" -v base="$base" '
    /^## \[Unreleased\]/ { print; print ""; print "## [" ver "] - " date; next }
    /^\[Unreleased\]: / {
      print "[Unreleased]: " base "/compare/v" ver "...HEAD"
      print "[" ver "]: " base "/releases/tag/v" ver
      next
    }
    { print }
  ' "$CHANGELOG" > "$tmp" || ! chmod --reference="$CHANGELOG" -- "$tmp"; then
    rm -f -- "$tmp"
    echo "Error: failed to rewrite '$CHANGELOG'." >&2
    exit 1
  fi

  if [[ "$roll_matrix" -eq 1 ]]; then
    if ! matrix_tmp=$(mktemp "$matrix_file.roll.XXXXXX"); then
      rm -f -- "$tmp"
      echo "Error: failed to rewrite '$matrix_file'." >&2
      exit 1
    fi
    if ! LC_ALL=C awk -v ver="$version" '
      /^## Unreleased[[:space:]]*$/ && !rolled {
        rolled = 1
        print "## Unreleased"
        print ""
        print "No unreleased rows yet."
        print ""
        print "## " ver " shipped feature inventory"
        print ""
        print "Rows below moved here after the " ver " release; add new unreleased rows only while `[Unreleased]` in `CHANGELOG.md` still holds entries."
        next
      }
      { print }
    ' "$matrix_file" > "$matrix_tmp" || ! chmod --reference="$matrix_file" -- "$matrix_tmp"; then
      rm -f -- "$tmp" "$matrix_tmp"
      echo "Error: failed to rewrite '$matrix_file'." >&2
      exit 1
    fi
    if ! backup=$(mktemp -- "$CHANGELOG.rollback.XXXXXX") || ! save_changelog_for_rollback "$backup"; then
      rm -f -- "$tmp" "$matrix_tmp"
      [[ -n "$backup" ]] && rm -f -- "$backup"
      echo "Error: failed to back up '$CHANGELOG' before rolling." >&2
      exit 1
    fi
  fi

  if ! mv -fT -- "$tmp" "$CHANGELOG"; then
    rm -f -- "$tmp"
    [[ -n "$matrix_tmp" ]] && rm -f -- "$matrix_tmp" "$backup"
    echo "Error: failed to rewrite '$CHANGELOG'." >&2
    exit 1
  fi
  if [[ "$roll_matrix" -eq 1 ]]; then
    if ! mv -fT -- "$matrix_tmp" "$matrix_file"; then
      if ! mv -fT -- "$backup" "$CHANGELOG"; then
        echo "Error: failed to restore '$CHANGELOG'. Its original is saved at '$backup'." >&2
      fi
      rm -f -- "$matrix_tmp"
      echo "Error: failed to rewrite '$matrix_file'." >&2
      exit 1
    fi
    rm -f -- "$backup"
  fi
  echo "Rolled [Unreleased] into [$version] - $date in $CHANGELOG"
  if [[ "$roll_matrix" -eq 1 ]]; then
    echo "Rolled Unreleased rows into '$version shipped feature inventory' in $matrix_file"
  fi
}

case "${1:-}" in
  roll)
    if [[ $# -lt 2 || -z "$2" ]]; then
      echo "Error: roll requires a version argument." >&2
      usage
      exit 1
    fi
    if [[ $# -gt 3 ]]; then
      echo "Error: unexpected extra argument '$4'." >&2
      usage
      exit 1
    fi
    if [[ $# -eq 3 ]]; then
      roll "$2" "$3"
    else
      roll "$2"
    fi
    ;;
  extract)
    if [[ $# -lt 2 || -z "$2" ]]; then
      echo "Error: extract requires a version argument." >&2
      usage
      exit 1
    fi
    if [[ $# -gt 2 ]]; then
      echo "Error: unexpected extra argument '$3'." >&2
      usage
      exit 1
    fi
    extract "$2"
    ;;
  -h|--help|help)
    if [[ $# -ne 1 ]]; then
      echo "Error: unexpected extra argument '$2'." >&2
      usage
      exit 1
    fi
    usage
    ;;
  *)
    usage
    exit 1
    ;;
esac
