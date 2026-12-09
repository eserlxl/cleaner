# Installation

How to install, upgrade, and uninstall `cleaner`, where it looks for its configuration, and what it needs at runtime. For the daily timer, see [Daily cleanup](../README.md#daily-cleanup).

## Installing

The tool is a single self-contained script. Run it directly from a checkout (`./cleaner.sh`) or install it system-wide with `make` or the POSIX-sh `install.sh` wrapper (`PREFIX` defaults to `/usr/local`, and `DESTDIR` is honored for staged packaging). Both installers copy the six systemd user units from `examples/systemd/` (mode `0644`) **without enabling them**:

| Variable | Default | Installs |
|----------|---------|----------|
| `PREFIX` | `/usr/local` | base install prefix |
| `BINDIR` | `$PREFIX/bin` | `cleaner.sh`, installed as `$BINDIR/$BINNAME` (`cleaner` by default) |
| `SYSCONFDIR` | `/etc` | system config at `$SYSCONFDIR/$PKGNAME/cleaner.conf`; the runtime's system-wide search location is fixed at `/etc/linux-cleaner/cleaner.conf`, so with another `SYSCONFDIR` or `PKGNAME` pass `--config` or set `LINUX_CLEANER_CONFIG` |
| `MANDIR` | `$PREFIX/share/man` | the `cleaner(1)` man page (`man1/$BINNAME.1`, `man1/cleaner.1` by default) |
| `DATADIR` | `$PREFIX/share` | `LICENSE` under `$DATADIR/licenses/$PKGNAME/`; environment template at `$DATADIR/$PKGNAME/linux-cleaner.env.example` (`PKGNAME=linux-cleaner` by default), bash completion at `$DATADIR/bash-completion/completions/cleaner` (`$BINNAME`), zsh completion at `$DATADIR/zsh/site-functions/_cleaner` (`_$BINNAME`), and fish completion at `$DATADIR/fish/vendor_completions.d/cleaner.fish` (`$BINNAME.fish`), all mode `0644` |
| `SYSTEMDUSERUNITDIR` | `$PREFIX/lib/systemd/user` | the six systemd user units (`linux-cleaner-clean`, `linux-cleaner-retention`, and `linux-cleaner-monitor` `.service` and `.timer`; mode `0644`, not enabled; with a renamed `BINNAME` the services run `/usr/bin/env $BINNAME`) |
| `BINNAME` | `cleaner` | installed command, man page, and completion basename (plain ASCII `[0-9A-Za-z._-]`, rejecting empty, `.`, `..`, leading `-`, and non-ASCII) |
| `PKGNAME` | `linux-cleaner` | package namespace under `$SYSCONFDIR` and `$DATADIR` (plain ASCII `[0-9A-Za-z._-]`, rejecting empty, `.`, `..`, leading `-`, and non-ASCII) |

```sh
sudo make install                   # install under /usr/local (default PREFIX)
sudo make install PREFIX=/usr        # install under /usr (standard distro layout)
make install DESTDIR=/tmp/stage      # stage into a packaging root
sudo ./install.sh install            # POSIX-sh alternative (honors PREFIX and DESTDIR)
systemctl --user disable --now linux-cleaner-clean.timer linux-cleaner-retention.timer linux-cleaner-monitor.timer  # before uninstall
sudo make uninstall                  # remove installed files, including a shipped cleaner.conf.example (system config is preserved)
systemctl --user daemon-reload       # after uninstall
```

The `systemctl --user` commands are per user: each user who enabled the timers runs them. Uninstall only removes files, so enabled-unit links and loaded timer state remain otherwise.

Run `cleaner --init-env` (or `cleaner --init-env --trash` to enable quarantine and 30-day retention immediately, adding `--risk LEVEL`, `--min-reclaim SIZE`, `--max-reclaim SIZE`, `--min-free SIZE`, `--free-goal SIZE`, `--min-interval SECONDS`, `--min-age DAYS`, `--action-timeout SECONDS`, `--max-duration SECONDS`, `--no-sudo`, `--notify`, `--fail-fast`, `-q`/`--quiet`, `--debug`, `--skip-actions`, `--lock-wait SECONDS`, `--skip-if-locked`, `--trash-keep-days DAYS`, `--trash-max-size SIZE`, `--trash-keep-latest N`, and `--trash-free-goal SIZE` to set `LINUX_CLEANER_RISK`, `LINUX_CLEANER_MIN_RECLAIM`, `LINUX_CLEANER_MAX_RECLAIM`, `LINUX_CLEANER_MIN_FREE`, `LINUX_CLEANER_FREE_GOAL`, `LINUX_CLEANER_MIN_INTERVAL`, `LINUX_CLEANER_MIN_AGE`, `LINUX_CLEANER_ACTION_TIMEOUT`, `LINUX_CLEANER_MAX_DURATION`, `LINUX_CLEANER_NO_SUDO=1`, `LINUX_CLEANER_NOTIFY=1`, `LINUX_CLEANER_FAIL_FAST=1`, `LINUX_CLEANER_QUIET=1`, `LINUX_CLEANER_DEBUG=1`, `LINUX_CLEANER_SKIP_ACTIONS=1`, `LINUX_CLEANER_LOCK_WAIT`, `LINUX_CLEANER_SKIP_IF_LOCKED=1`, `LINUX_CLEANER_TRASH_KEEP_DAYS` (replacing the 30-day default), `LINUX_CLEANER_TRASH_MAX_SIZE`, `LINUX_CLEANER_TRASH_KEEP_LATEST`, and `LINUX_CLEANER_TRASH_FREE_GOAL` in the same step, for example `cleaner --init-env --trash --risk medium --min-free 10G --no-sudo --notify` or the quarantine-only `cleaner --init-env --trash --skip-actions --trash-keep-days 14 --trash-max-size 5G --trash-keep-latest 7`; or manually copy `/usr/local/share/linux-cleaner/linux-cleaner.env.example`, or `/usr/share/linux-cleaner/linux-cleaner.env.example` with distro `PREFIX=/usr`, or `examples/linux-cleaner.env.example` from a checkout) to write `~/.config/linux-cleaner/env` without overwriting an existing file so you can customize the cleanup service. The installed `--init-env` command looks first in `$DATADIR/$PKGNAME` using the values chosen at installation. `DESTDIR` applies only during staging. Uninstall removes the shipped template and removes its directory only if empty; user environment copies, system config, and unrelated sibling files are preserved.

For Arch Linux, edit `aur/aurgen.install.yaml`, tag the release, and run `aurgen aur` (`pkgver` comes from the `v<version>` tag). Test with `aurgen local` or `aurgen test`, and publish with `aurgen aur-deploy`. The generated `package()` runs `make install DESTDIR="$pkgdir" PREFIX=/usr`, placing the command at `/usr/bin/cleaner` and the user units at `/usr/lib/systemd/user/`. See [RELEASING.md](../RELEASING.md#ordered-aur-packaging-checklist) and [docs/packager-handoff.md](packager-handoff.md).

A reinstall never overwrites an existing `/etc/linux-cleaner/cleaner.conf`; it writes `/etc/linux-cleaner/cleaner.conf.example` alongside it instead.

## Switching from `make install` to a package

`make uninstall` keeps `/etc/linux-cleaner/cleaner.conf`, which no package owns, so pacman then refuses to install with "exists in filesystem". After uninstalling, back up that file if you edited it, then move or remove it; the package installs its own copy and keeps your later edits (`backup=`). If the unit files are already gone, `systemctl --user disable --now` fails: run `systemctl --user stop linux-cleaner-clean.timer` (and the other timers you enabled), delete the stale `~/.config/systemd/user/timers.target.wants/linux-cleaner-*.timer` links, and run `systemctl --user daemon-reload`. Before re-enabling the timer, read the catch-up warning under [Daily cleanup](../README.md#daily-cleanup).

## Configuration file lookup

At runtime, the configuration file is resolved in this order:
1. `-c, --config FILE`
2. `LINUX_CLEANER_CONFIG`
3. `${XDG_CONFIG_HOME:-$HOME/.config}/linux-cleaner/cleaner.conf`
4. `/etc/linux-cleaner/cleaner.conf`
5. `cleaner.conf` beside the script (development checkout)

Steps 3-5 apply only when neither `-c, --config` nor `LINUX_CLEANER_CONFIG` names a file. When none of them exists, the error lists every searched location (`  searched: <path>` lines) and suggests `cleaner --doctor`; a file that exists but cannot be read is refused with `Error: Configuration file '<path>' is not readable`. Both exit `1` before any analysis. `cleaner --doctor` shows the file a run would use and whether it came from XDG, `/etc`, the checkout, or an explicit path, without needing the file to exist.

Run `cleaner --init-config --overlay` to create a thin `include|` user overlay over the active defaults, or `cleaner --init-config` to copy the full active config to `${XDG_CONFIG_HOME:-~/.config}/linux-cleaner/cleaner.conf` (neither overwrites), then edit it.

## Supported platforms and requirements

`cleaner` requires Linux with Bash 4.4 or later, GNU `coreutils`, GNU `findutils`, `awk`, and `sed`. On a non-GNU userland it refuses every real cleanup (`--clean`, `--force`, `--interactive`, or `LINUX_CLEANER_FORCE=1`, quarantine included) with an error while still allowing a best-effort `--dry-run` preview. Run `cleaner --doctor` to see which config file it would use, which GNU userland features and optional helpers it finds, and the systemd user timer states. This works without a config file and makes no changes.

| Requirement | Source | Notes |
|-------------|--------|-------|
| `bash` | `aur/aurgen.install.yaml` depends | Script interpreter, 4.4 or later (waits on process substitutions) |
| `findutils` | runtime | Uses `find -print0` and `-quit` for age filters and bounded wildcard discovery |
| `coreutils` | runtime | Uses GNU tools including `du -sb`, `stat -c`, `realpath`, and `mv -T` |
| `awk` (e.g. `gawk` or `mawk`) | runtime | Reads mount information and available disk space |
| `sed` | runtime | Strips terminal color codes from saved reports |
| `pgrep` (`procps`/`procps-ng`) | conditional runtime | Required for targets with `CHECK_PROCESSES`; missing or failed queries skip those targets before sizing, sudo or cleanup. Targets without process checks still work. |
| `pacman-contrib` | `aur/aurgen.install.yaml` optdepends | Required for `action:paccache_keep*` (`paccache` binary) |
| `notify-send` (`libnotify`) | `aur/aurgen.install.yaml` optdepends | Required for `--notify` / `LINUX_CLEANER_NOTIFY`; without it the cleanup runs and prints one warning |
| `sudo` | conditional runtime | Used by non-root users for paths that require elevated privileges and predefined system package-cache actions. See the [privilege matrix](safety.md#privilege-matrix) |
| `git` | `aur/aurgen.install.yaml` optdepends | Enables the git-tracked target guard; without it that guard is skipped and targets inside a Git work tree are cleaned like any other |
| `flock` (`util-linux`) | optional runtime | Takes the run lock. When unavailable, runs that can modify quarantine require Python 3 to acquire the same lock. A positive `--lock-wait` requires `flock`. |
| `python3` | conditional runtime | Quarantine (`--trash` or a `TRASH_POLICY=quarantine` row), `--restore`, and quarantine metadata rewrites need Python 3 or a GNU `mv` with `--no-copy`. With neither, each quarantine target fails before it moves with `Error: Safe no-replace payload move requires Python 3 or GNU mv --no-copy.` and the run exits 1. When present, Python 3 runs the descriptor-pinned mover for privileged moves and for moves the GNU `mv` fast path cannot take, and it takes the run lock when `flock` is missing. Mover rules: [safety model](safety.md#safety-model) item 12. |

The full test suite exercises Git, process detection, and locking with the real `git`, `pgrep`, and `flock` commands. For the complete contributor tool list, see [Development gates](../CONTRIBUTING.md#development-gates).
