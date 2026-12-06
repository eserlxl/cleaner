# Hermetic test guards

Drift guards run after mock `$HOME` setup with stubbed binaries. `setup_mock_env` in `tests/lib/harness.sh` (sourced by `test_cleaner.sh` and `tests/cases/*.sh`) stubs `sudo`, `pgrep`, `systemctl`, `paccache`, `pacman`, the package managers `apt`, `apt-get`, `dnf`, `zypper`, and `apk`, and the user-level prune tools `uv`, `pnpm`, `hf`, `nix-store`, and `flatpak`; this is the one list of them, so update it when a stub is added. Guards must not require root or network.

Execution order: drift guards run after `setup_mock_env` and are interleaved with the feature test cases rather than grouped at the end; find them by heading in the guard catalog.

`make check` requirements: beyond the standard runtime tools, the suite requires `git`, Python 3.9+, `pgrep`, `flock`, `script`, `setsid`, `getconf`, `locale`, and `strace` with `ptrace` allowed for child processes (required by `Cross-Filesystem Move Preserves Late Rival Destination` to inject `renameat2` `EXDEV`/`EINVAL`/`ENOSYS` errors). See [Development gates](../CONTRIBUTING.md#development-gates) for the full contributor tool list.

See `docs/test-coverage-matrix.md` for the guard catalog.
