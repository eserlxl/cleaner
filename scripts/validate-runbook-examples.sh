#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
export LC_ALL=C
ROOT="$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)"
HELP="$("$ROOT/cleaner.sh" --help)"
MAN="$ROOT/cleaner.1"

# Plain grep, captured through command substitution: a missing tool or unreadable
# source must abort under set -e rather than leave an empty list that checks nothing.
flags="$(grep -rh -- 'cleaner ' "$ROOT/RUNBOOK.md" "$ROOT/examples" "$ROOT/aur/aurgen.install.yaml" \
  | grep -oE -- '--[[:alnum:]][[:alnum:]_-]*' | sort -u)"
if [[ -z "$flags" ]]; then
  echo "no cleaner flags found in RUNBOOK.md, examples, or aur/aurgen.install.yaml"
  exit 1
fi
# Whole names only: a truncated --action must not pass because --action-timeout exists.
help_flags="$(grep -oE -- '--[[:alnum:]][[:alnum:]_-]*' <<< "$HELP" | sort -u)"
while read -r f; do
  grep -qxF -- "$f" <<< "$help_flags" || { echo "missing in help: $f"; exit 1; }
done <<< "$flags"

# Env mirrors named in operator examples must appear in the man ENVIRONMENT section.
# Accept lowercase ASCII too (explicit class for tr_TR) so mistyped keys fail instead of dropping/truncating.
env_names="$(grep -rhoE 'LINUX_CLEANER_[ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_]+' \
  "$ROOT/RUNBOOK.md" "$ROOT/examples" "$ROOT/aur/aurgen.install.yaml" | sort -u)"
man_env_names="$(
  in_env=0
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" == ".SH ENVIRONMENT" ]]; then
      in_env=1
      continue
    fi
    if [[ "$in_env" -eq 1 ]]; then
      case "$line" in
        '.SH'|'.SH '*) break ;;
        '.B LINUX_CLEANER_'*)
          name="${line#.B }"
          if [[ "$name" =~ ^LINUX_CLEANER_[ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_]+$ ]]; then
            printf '%s\n' "$name"
          fi
          ;;
      esac
    fi
  done < "$MAN" | sort -u
)"
while read -r env_name; do
  [[ -z "$env_name" ]] && continue
  grep -qxF -- "$env_name" <<< "$man_env_names" || { echo "missing in cleaner.1: $env_name"; exit 1; }
done <<< "$env_names"
