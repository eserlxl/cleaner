#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# POSIX-sh installer for the Linux Cache and Temp File Cleaner.
# Mirrors the Makefile install/uninstall; honors PREFIX and DESTDIR.
set -eu

PREFIX="${PREFIX-/usr/local}"
DESTDIR="${DESTDIR:-}"
BINDIR="${BINDIR-$PREFIX/bin}"
SYSCONFDIR="${SYSCONFDIR-/etc}"
MANDIR="${MANDIR-$PREFIX/share/man}"
DATADIR="${DATADIR-$PREFIX/share}"
SYSTEMDUSERUNITDIR="${SYSTEMDUSERUNITDIR-$PREFIX/lib/systemd/user}"
BINNAME="${BINNAME-cleaner}"
PKGNAME="${PKGNAME-linux-cleaner}"
UNITS="linux-cleaner-clean.service linux-cleaner-clean.timer linux-cleaner-retention.service linux-cleaner-retention.timer linux-cleaner-monitor.service linux-cleaner-monitor.timer"

usage() {
  echo "Usage: $0 [install|uninstall]"
  echo "Vars: PREFIX (=$PREFIX) DESTDIR BINDIR SYSCONFDIR MANDIR DATADIR SYSTEMDUSERUNITDIR BINNAME (=$BINNAME) PKGNAME (=$PKGNAME)"
}

do_install() {
  SRC_DIR="$(CDPATH='' cd -- "$(dirname "$0")" && pwd)"
  install -d "$DESTDIR$BINDIR"
  install -m 0755 "$SRC_DIR/cleaner.sh" "$DESTDIR$BINDIR/$BINNAME"
  install -d "$DESTDIR$SYSCONFDIR/$PKGNAME"
  if [ -f "$DESTDIR$SYSCONFDIR/$PKGNAME/cleaner.conf" ]; then
    echo "Existing config found; installing cleaner.conf.example instead."
    install -m 0644 "$SRC_DIR/cleaner.conf" "$DESTDIR$SYSCONFDIR/$PKGNAME/cleaner.conf.example"
  else
    install -m 0644 "$SRC_DIR/cleaner.conf" "$DESTDIR$SYSCONFDIR/$PKGNAME/cleaner.conf"
  fi
  install -d "$DESTDIR$MANDIR/man1"
  install -m 0644 "$SRC_DIR/cleaner.1" "$DESTDIR$MANDIR/man1/$BINNAME.1"
  install -d "$DESTDIR$DATADIR/licenses/$PKGNAME"
  install -m 0644 "$SRC_DIR/LICENSE" "$DESTDIR$DATADIR/licenses/$PKGNAME/LICENSE"
  install -d "$DESTDIR$DATADIR/$PKGNAME"
  install -m 0644 "$SRC_DIR/examples/linux-cleaner.env.example" "$DESTDIR$DATADIR/$PKGNAME/linux-cleaner.env.example"
  install -d "$DESTDIR$SYSTEMDUSERUNITDIR"
  for unit in $UNITS; do
    install -m 0644 "$SRC_DIR/examples/systemd/$unit" "$DESTDIR$SYSTEMDUSERUNITDIR/$unit"
  done
  install -d "$DESTDIR$DATADIR/bash-completion/completions"
  install -m 0644 "$SRC_DIR/completions/cleaner.bash" "$DESTDIR$DATADIR/bash-completion/completions/$BINNAME"
  install -d "$DESTDIR$DATADIR/zsh/site-functions"
  install -m 0644 "$SRC_DIR/completions/_cleaner" "$DESTDIR$DATADIR/zsh/site-functions/_$BINNAME"
  install -d "$DESTDIR$DATADIR/fish/vendor_completions.d"
  install -m 0644 "$SRC_DIR/completions/cleaner.fish" "$DESTDIR$DATADIR/fish/vendor_completions.d/$BINNAME.fish"
  # The shipped completions register cleaner and cleaner.sh; a renamed command needs its own.
  if [ "$BINNAME" != cleaner ]; then
    printf 'complete -F _cleaner %s\n' "$BINNAME" >> "$DESTDIR$DATADIR/bash-completion/completions/$BINNAME"
    { printf '#compdef %s cleaner cleaner.sh\n' "$BINNAME"; tail -n +2 "$SRC_DIR/completions/_cleaner"; } \
      > "$DESTDIR$DATADIR/zsh/site-functions/_$BINNAME"
    printf 'complete -c %s -w cleaner\n' "$BINNAME" >> "$DESTDIR$DATADIR/fish/vendor_completions.d/$BINNAME.fish"
    # The shipped services run "cleaner"; point them at the renamed command.
    for unit in linux-cleaner-clean.service linux-cleaner-retention.service linux-cleaner-monitor.service; do
      sed -i "s|^ExecStart=/usr/bin/env cleaner |ExecStart=/usr/bin/env $BINNAME |" "$DESTDIR$SYSTEMDUSERUNITDIR/$unit"
    done
  fi
  echo "Installed $BINNAME to $DESTDIR$BINDIR"
}

do_uninstall() {
  rm -f "$DESTDIR$BINDIR/$BINNAME"
  rm -f "$DESTDIR$MANDIR/man1/$BINNAME.1"
  rm -f "$DESTDIR$SYSCONFDIR/$PKGNAME/cleaner.conf.example"
  rm -f "$DESTDIR$DATADIR/licenses/$PKGNAME/LICENSE"
  rmdir "$DESTDIR$DATADIR/licenses/$PKGNAME" 2>/dev/null || true
  rm -f "$DESTDIR$DATADIR/$PKGNAME/linux-cleaner.env.example"
  rmdir "$DESTDIR$DATADIR/$PKGNAME" 2>/dev/null || true
  rm -f "$DESTDIR$DATADIR/bash-completion/completions/$BINNAME"
  rmdir "$DESTDIR$DATADIR/bash-completion/completions" 2>/dev/null || true
  rmdir "$DESTDIR$DATADIR/bash-completion" 2>/dev/null || true
  rm -f "$DESTDIR$DATADIR/zsh/site-functions/_$BINNAME"
  rmdir "$DESTDIR$DATADIR/zsh/site-functions" 2>/dev/null || true
  rmdir "$DESTDIR$DATADIR/zsh" 2>/dev/null || true
  rm -f "$DESTDIR$DATADIR/fish/vendor_completions.d/$BINNAME.fish"
  rmdir "$DESTDIR$DATADIR/fish/vendor_completions.d" 2>/dev/null || true
  rmdir "$DESTDIR$DATADIR/fish" 2>/dev/null || true
  for unit in $UNITS; do
    rm -f "$DESTDIR$SYSTEMDUSERUNITDIR/$unit"
  done
  rmdir "$DESTDIR$SYSTEMDUSERUNITDIR" 2>/dev/null || true
  echo "Uninstalled $BINNAME (system config preserved)"
}

# BINNAME becomes a file name and a completion registration: a plain basename only,
# so it cannot leave DESTDIR or register extra command names.
check_binname() {
  case "$BINNAME" in
    ''|.|..|-*|*[!0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ._-]*)
      echo "Error: BINNAME '$BINNAME' must be a plain name of ASCII letters, digits, '.', '_' or '-'." >&2
      exit 1
      ;;
  esac
}

# PKGNAME becomes directory components under SYSCONFDIR and DATADIR: a plain basename only,
# so it cannot escape DESTDIR during install or uninstall.
check_pkgname() {
  case "$PKGNAME" in
    ''|.|..|-*|*[!0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ._-]*)
      echo "Error: PKGNAME '$PKGNAME' must be a plain name of ASCII letters, digits, '.', '_' or '-'." >&2
      exit 1
      ;;
  esac
}

# Install directory variables must be absolute so an empty or relative value
# cannot collapse $DESTDIR$BINDIR/$BINNAME into /cleaner or touch $PWD.
check_paths() {
  for pair in \
    "PREFIX=$PREFIX" \
    "BINDIR=$BINDIR" \
    "SYSCONFDIR=$SYSCONFDIR" \
    "MANDIR=$MANDIR" \
    "DATADIR=$DATADIR" \
    "SYSTEMDUSERUNITDIR=$SYSTEMDUSERUNITDIR"; do
    var="${pair%%=*}"
    val="${pair#*=}"
    case "$val" in
      /*) ;;
      *)
        printf "Error: %s '%s' must be a non-empty absolute path.\n" "$var" "$val" >&2
        exit 1
        ;;
    esac
    if [ -n "$DESTDIR" ]; then
      case "$val/" in
        */../*)
          printf "Error: %s '%s' must not contain '..' components when DESTDIR is set.\n" "$var" "$val" >&2
          exit 1
          ;;
      esac
    fi
  done
}

if [ "$#" -gt 1 ] || { [ "$#" -eq 1 ] && [ -z "$1" ]; }; then
  usage
  exit 1
fi

case "${1:-install}" in
  install) check_binname; check_pkgname; check_paths; do_install ;;
  uninstall) check_binname; check_pkgname; check_paths; do_uninstall ;;
  -h|--help|help) usage ;;
  *) usage; exit 1 ;;
esac
