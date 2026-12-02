# Install path parity

| installation.md row | Makefile | install.sh | aurgen package() |
|------------|----------|------------|---------------------|
| bin/cleaner | BINDIR, BINNAME | install | make install |
| man | MANDIR, BINNAME | install | make install |
| config | SYSCONFDIR, PKGNAME | install | make install |
| license | DATADIR, PKGNAME | install | make install |
| environment template (`$DATADIR/$PKGNAME/linux-cleaner.env.example`, mode 0644; user copies preserved on uninstall) | DATADIR, PKGNAME | install | make install |
| bash completion (`$DATADIR/bash-completion/completions/$BINNAME`, mode 0644) | DATADIR, BINNAME | install | make install |
| zsh completion (`$DATADIR/zsh/site-functions/_$BINNAME`, mode 0644) | DATADIR, BINNAME | install | make install |
| fish completion (`$DATADIR/fish/vendor_completions.d/$BINNAME.fish`, mode 0644) | DATADIR, BINNAME | install | make install |
| systemd user units (`linux-cleaner-clean`, `linux-cleaner-retention`, and `linux-cleaner-monitor` `.service` and `.timer` under `/usr/lib/systemd/user` when `PREFIX=/usr`, mode 0644, not enabled; services run `$BINNAME`) | SYSTEMDUSERUNITDIR, BINNAME | install | make install |

## Variable validation guards

Both `Makefile` (`check-binname`, `check-pkgname`, `check-paths`) and `install.sh` (`check_binname`, `check_pkgname`, `check_paths`) validate install variables before touching the filesystem on `install` and `uninstall` (and `install-man` in `Makefile`):

- `BINNAME` and `PKGNAME` must be plain ASCII basenames (`[A-Za-z0-9._-]`, not empty, `.`, `..`, or leading `-`).
- `PREFIX`, `BINDIR`, `SYSCONFDIR`, `MANDIR`, `DATADIR`, and `SYSTEMDUSERUNITDIR` must be non-empty absolute paths (starting with `/`). Explicit empty values are rejected rather than falling back to defaults so a misconfigured invocation (such as `BINDIR="" make uninstall`) cannot collapse paths to `/` or act on `$PWD`; `DESTDIR` may remain empty.
- When `DESTDIR` is non-empty, each of those six paths must also omit `..` components. For example, `BINDIR=/../bin` would place the command outside the staging directory.

Aligned on HEAD.
