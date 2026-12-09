# shellcheck shell=bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Bash tab completion for cleaner / cleaner.sh.

_cleaner() {
  local IFS=$' \t\n'
  local cur prev idx
  COMPREPLY=()
  idx=$COMP_CWORD
  cur="${COMP_WORDS[idx]:-}"
  prev=""
  if (( idx > 0 )); then
    prev="${COMP_WORDS[idx - 1]}"
  fi

  # Rejoin "prefix:val" when COMP_WORDBREAKS splits on ':', '=' or '@' (e.g. older-than:7,
  # /dir:1/file, a=b.conf or user@host.conf); bash makes a run of them one word.
  local sep_chars="" sep_ch
  for sep_ch in : = @; do
    [[ "${COMP_WORDBREAKS:-}" == *"$sep_ch"* ]] && sep_chars+="$sep_ch"
  done
  local sep_run_re="^[${sep_chars}]+\$"
  if [[ -n "$sep_chars" ]]; then
    local -a had_ws=()
    if [[ -n "${COMP_LINE+x}" ]]; then
      local rest="$COMP_LINE" k w trimmed
      for (( k = 0; k <= idx; k++ )); do
        w="${COMP_WORDS[k]:-}"
        trimmed="${rest#"${rest%%[![:space:]]*}"}"
        if [[ "$trimmed" != "$rest" ]]; then
          had_ws[k]=true
          rest="$trimmed"
        fi
        if [[ -z "$w" ]]; then
          continue
        elif [[ "$rest" == "$w"* ]]; then
          rest="${rest#"$w"}"
        else
          had_ws=()
          break
        fi
      done
    fi

    if [[ "$cur" =~ $sep_run_re && $idx -ge 2 && "${had_ws[idx]:-false}" != true ]]; then
      if [[ -n "${COMP_LINE+x}" && ${#had_ws[@]} -gt 0 ]]; then
        cur="${COMP_WORDS[idx - 1]}${cur}"
        idx=$((idx - 1))
      else
        case "${COMP_WORDS[idx - 1]}" in
          -c|--config|-r|--risk|-e|--exclude|--exclude-from|--restore|--hold-session|--release-session|--purge-sessions|--only|--only-exact|--only-target|--only-target-exact|--exclude-target|--exclude-target-exact|--only-path|--exclude-path|--lock-wait|--check-health|--min-reclaim|--max-reclaim|--min-free|--min-free-path|--free-goal|--min-interval|--min-age|--action-timeout|--max-duration|--trash-keep-days|--trash-max-size|--trash-keep-latest|--trash-free-goal|--log|--log-max-size|--log-format|--env-file)
            if (( idx > 2 )) && [[ "${COMP_WORDS[idx - 2]}" =~ $sep_run_re ]]; then
              cur="${COMP_WORDS[idx - 1]}${cur}"
              idx=$((idx - 1))
            fi
            ;;
          *)
            cur="${COMP_WORDS[idx - 1]}${cur}"
            idx=$((idx - 1))
            ;;
        esac
      fi
    fi
    while (( idx >= 2 )) && [[ "${had_ws[idx]:-false}" != true && "${COMP_WORDS[idx - 1]}" =~ $sep_run_re ]]; do
      cur="${COMP_WORDS[idx - 1]}${cur}"
      idx=$((idx - 1))
      if (( idx >= 2 )) && [[ "${had_ws[idx]:-false}" != true ]]; then
        if [[ -z "${COMP_LINE+x}" || ${#had_ws[@]} -eq 0 ]]; then
          case "${COMP_WORDS[idx - 1]}" in
            -c|--config|-r|--risk|-e|--exclude|--exclude-from|--restore|--hold-session|--release-session|--purge-sessions|--only|--only-exact|--only-target|--only-target-exact|--exclude-target|--exclude-target-exact|--only-path|--exclude-path|--lock-wait|--check-health|--min-reclaim|--max-reclaim|--min-free|--min-free-path|--free-goal|--min-interval|--min-age|--action-timeout|--max-duration|--trash-keep-days|--trash-max-size|--trash-keep-latest|--trash-free-goal|--log|--log-max-size|--log-format|--env-file)
              if (( idx == 2 )) || [[ ! "${COMP_WORDS[idx - 2]}" =~ $sep_run_re ]]; then
                break
              fi
              ;;
          esac
        fi
        cur="${COMP_WORDS[idx - 1]}${cur}"
        idx=$((idx - 1))
      fi
    done
    prev=""
    if (( idx > 0 )); then
      prev="${COMP_WORDS[idx - 1]}"
    fi
  fi

  local -a sessions=()
  if [[ "$prev" == --restore || "$prev" == --purge-sessions || "$prev" == --hold-session || "$prev" == --release-session ]]; then
    local quarantine_dir="${HOME:-}/.cache/linux-cleaner/quarantine"
    if [[ -n "${HOME:-}" && "$cur" != */* && -d "$quarantine_dir" && ! -L "$quarantine_dir" ]]; then
      # A literal glob, not compgen -d: compgen dequotes the whole path, so a quote or
      # backslash in HOME would hide every session. Replies are shell-quoted so a
      # session name with a space stays one argument; a typed escaped prefix matches too.
      local session quoted
      local -a session_dirs=()
      local restore_nullglob restore_dotglob restore_failglob
      restore_nullglob=$(shopt -p nullglob || true)
      restore_dotglob=$(shopt -p dotglob || true)
      restore_failglob=$(shopt -p failglob || true)
      shopt -u failglob
      shopt -s nullglob dotglob
      session_dirs=("$quarantine_dir"/*)
      eval "$restore_nullglob"
      eval "$restore_dotglob"
      eval "$restore_failglob"
      for session in "${session_dirs[@]}"; do
        [[ -d "$session" && ! -L "$session" ]] || continue
        session="${session##*/}"
        [[ "$session" != *$'\n'* && "$session" != .cleaner-stage.* ]] || continue
        printf -v quoted '%q' "$session"
        [[ "$session" == "$cur"* || "$quoted" == "$cur"* ]] && sessions+=("$quoted")
      done
    fi
  fi

  local handled=true is_file_comp=false
  case "$prev" in
    -r|--risk)
      mapfile -t COMPREPLY < <(compgen -W "safe medium danger" -- "$cur")
      ;;
    --restore|--hold-session|--release-session)
      mapfile -t COMPREPLY < <(compgen -W "latest" -- "$cur")
      COMPREPLY+=("${sessions[@]}")
      ;;
    --purge-sessions)
      mapfile -t COMPREPLY < <(compgen -W "latest all older-than: max-size: free-goal: keep-latest:" -- "$cur")
      COMPREPLY+=("${sessions[@]}")
      if [[ ${#COMPREPLY[@]} -eq 1 && "${COMPREPLY[0]}" == *: ]]; then
        compopt -o nospace 2>/dev/null || true
      fi
      ;;
    --log)
      # The FILE argument is optional, so an option may follow directly.
      if [[ "$cur" != -* ]]; then
        is_file_comp=true
        compopt -o filenames 2>/dev/null || true
        mapfile -t COMPREPLY < <(compgen -f -- "$cur")
      else
        handled=false
      fi
      ;;
    --log-format)
      mapfile -t COMPREPLY < <(compgen -W "text json" -- "$cur")
      ;;
    -c|--config|--env-file|--exclude-from|--only-path|--exclude-path|--min-free-path)
      is_file_comp=true
      compopt -o filenames 2>/dev/null || true
      mapfile -t COMPREPLY < <(compgen -f -- "$cur")
      ;;
    -e|--exclude|--only|--only-exact|--only-target|--only-target-exact|--exclude-target|--exclude-target-exact|--lock-wait|--check-health|--min-reclaim|--max-reclaim|--min-free|--free-goal|--min-interval|--trash-keep-days|--trash-max-size|--trash-keep-latest|--trash-free-goal|--log-max-size|--min-age|--action-timeout|--max-duration)
      ;;
    *)
      handled=false
      ;;
  esac

  if [[ "$handled" != true ]]; then
    local opts="
      -c --config
      --env-file
      -d --dry-run
      --clean
      -i --interactive
      -f --force
      --yes-danger
      -t --trash
      -r --risk
      -e --exclude
      --exclude-from
      --list-sessions
      --report
      --check-health
      --history
      --list-targets
      --check-config
      --init-config
      --overlay
      --init-env
      --doctor
      --strict
      --restore
      --hold-session
      --release-session
      --only
      --only-exact
      --backup-conflicts
      --only-target
      --only-target-exact
      --retry-failed
      --exclude-target
      --exclude-target-exact
      --only-path
      --exclude-path
      --skip-actions
      --no-sudo
      --lock-wait
      --skip-if-locked
      --min-reclaim
      --max-reclaim
      --min-free
      --min-free-path
      --free-goal
      --min-interval
      --min-age
      --action-timeout
      --max-duration
      --trash-keep-days
      --trash-max-size
      --trash-keep-latest
      --trash-free-goal
      --purge-sessions
      --allow-outside-home
      --log
      --log-max-size
      --log-format
      -q --quiet
      --debug
      --show-matches
      --exit-code
      --notify
      --fail-fast
      --json
      -h --help
      -V --version
    "

    mapfile -t COMPREPLY < <(compgen -W "$opts" -- "$cur")
  fi

  # Replies replace only the text after the last unquoted, unescaped separator.
  if [[ -n "$sep_chars" && "$cur" == *["$sep_chars"]* ]]; then
    local pos=0 len=${#cur} ch next_ch quote="" last_colon=-1 deq="" prefix_deq="" bs="\\" tilde="~"
    while (( pos < len )); do
      ch="${cur:pos:1}"
      if [[ -z "$quote" ]]; then
        if [[ "$ch" == "$bs" ]]; then
          if (( pos + 1 < len )); then
            deq+="${cur:pos+1:1}"
            pos=$((pos + 2))
            continue
          fi
        elif [[ "$ch" == "'" || "$ch" == '"' ]]; then
          quote="$ch"
          pos=$((pos + 1))
          continue
        elif [[ "$sep_chars" == *"$ch"* ]]; then
          last_colon=$pos
          deq+="$ch"
          prefix_deq="$deq"
          pos=$((pos + 1))
          continue
        fi
      elif [[ "$quote" == "'" ]]; then
        if [[ "$ch" == "'" ]]; then
          quote=""
          pos=$((pos + 1))
          continue
        fi
      elif [[ "$quote" == '"' ]]; then
        if [[ "$ch" == '"' ]]; then
          quote=""
          pos=$((pos + 1))
          continue
        elif [[ "$ch" == "$bs" && $((pos + 1)) -lt $len ]]; then
          next_ch="${cur:pos+1:1}"
          if [[ "$next_ch" == '"' || "$next_ch" == "$bs" || "$next_ch" == '$' || "$next_ch" == '`' ]]; then
            deq+="$next_ch"
            pos=$((pos + 2))
            continue
          fi
        fi
      fi
      deq+="$ch"
      pos=$((pos + 1))
    done

    if (( last_colon >= 0 )); then
      local colon_prefix="${cur:0:last_colon+1}"
      local i full check_path
      for i in "${!COMPREPLY[@]}"; do
        full="${COMPREPLY[i]}"
        if [[ "$is_file_comp" == true && "$full" != */ ]]; then
          check_path="$full"
          if [[ -n "${HOME:-}" && "$check_path" == "$tilde/"* ]]; then
            check_path="$HOME/${check_path#"$tilde/"}"
          fi
          if [[ -d "$check_path" ]]; then
            full="${full}/"
          fi
        fi
        if [[ "$full" == "$prefix_deq"* ]]; then
          COMPREPLY[i]="${full#"$prefix_deq"}"
        else
          COMPREPLY[i]="${full#"$colon_prefix"}"
        fi
        # An empty reply would replace the typed separator with nothing.
        [[ -z "${COMPREPLY[i]}" ]] && unset 'COMPREPLY[i]'
      done
      if [[ "$is_file_comp" == true && ${#COMPREPLY[@]} -eq 1 && "${COMPREPLY[*]}" == */ ]]; then
        compopt -o nospace 2>/dev/null || true
      fi
    fi
  fi
}

complete -F _cleaner cleaner cleaner.sh
