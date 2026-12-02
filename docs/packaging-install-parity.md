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

`make install`, `make uninstall`, and `make install-man` export each supplied variable's unexpanded value to `install.sh`. Quote directory arguments in the calling shell to preserve literal characters, for example `make install 'PREFIX=/opt/Cleaner $tools'`. GNU Make skips leading whitespace after a command-line `=`. An environment assignment preserves that whitespace.

The installer validates every name and directory before writing or removing files, including the man page under parallel Make. The `check-binname`, `check-pkgname`, and `check-paths` targets run the corresponding installer checks individually.

- `BINNAME` and `PKGNAME` must be plain ASCII basenames (`[A-Za-z0-9._-]`, not empty, `.`, `..`, or leading `-`).
- `PREFIX`, `BINDIR`, `SYSCONFDIR`, `MANDIR`, `DATADIR`, and `SYSTEMDUSERUNITDIR` must be non-empty absolute paths (starting with `/`). Explicit empty values are rejected rather than falling back to defaults so a misconfigured invocation (such as `BINDIR="" make uninstall`) cannot collapse paths to `/` or act on `$PWD`; `DESTDIR` may remain empty.
- When `DESTDIR` is non-empty, each of those six paths must also omit `..` components. For example, `BINDIR=/../bin` would place the command outside the staging directory.

Aligned on HEAD.
