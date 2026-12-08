# Action registry governance

Mandatory touch points when adding a new predefined `action:*` token.

## Checklist

1. **Parse-time `case` and `MIN_AGE_DAYS` rules** — Add the token to the allowed `CUSTOM_ACTION` enumeration in `validate_config_file()` in `cleaner.sh`; every cleanup, `--list-targets`, and `--check-config` run validates records there first, so it is the only parse-time list. By default `validate_config_file()` rejects positive `MIN_AGE_DAYS` on any `action:*` row (requiring `0` or empty because external commands ignore file age); if the new action genuinely honors age, add its explicit branch before the generic `action:*` check (as `action:trash_expire` does, requiring `MIN_AGE_DAYS > 0`).
2. **Execution `case`** — Add an explicit command arm in the execution `case` (no shell interpolation of config strings).
3. **`action_required_binary()`** — Map the action to its required binary for skip-when-absent behavior.
4. **User-level actions only** — For an action that runs as the invoking user (no root), add it to `action_is_user_level()` and `action_display_command()` and do not prefix its execution arm with `sudo`. Without the first, the tool treats the action as root-only and skips it in unprivileged timer runs; the second supplies the command shown in its `--debug` FOUND line. Pass the target's configured path to the command (as `--cache-dir "$path"` does for uv) so the pruned cache is the one the tool checks and measures.
5. **docs/configuration.md, `cleaner.1`, and `docs/safety.md`** — Add the token to the action list and cross-walk table in `docs/configuration.md` (with an irreversible **WARNING** if the command is destructive), add it to the predefined `CUSTOM_ACTION` enumerated whitelist in `cleaner.1`'s `CONFIGURATION` section, and add it to the appropriate row (system package-cache vs user-level actions) in `docs/safety.md`'s privilege matrix.
6. **`run_test_case` and `docs/hermetic-test-guards.md`** — Add a hermetic test with stub binary under mock `$HOME`, and if a new binary stub is added to `setup_mock_env` in `tests/lib/harness.sh`, update the stub list in `docs/hermetic-test-guards.md`.
7. **CHANGELOG** — `[Unreleased]` **Added** entry naming the new action.
8. **SemVer** — Classify as **minor** (additive registry entry).

## Anti-patterns

- **Shell interpolation** of config-supplied command strings — never allowed.
- **Generic `action:custom`** channel — rejected by design.
- **Silent skip without message** when binary is absent — must log skip reason.

## Cross-references

| Function | Location |
|----------|----------|
| `action_required_binary()` | `cleaner.sh` |
| `action_is_user_level()` | `cleaner.sh` |
| `action_display_command()` | `cleaner.sh` |
| Parse-time validation | `validate_config_file()` in `cleaner.sh` |
| Execution dispatch | `cleaner.sh` action runner |
| Hermetic tests | `tests/cases/*.sh` (run by `test_cleaner.sh`; `Predefined Action`, `Cross-Distro Actions`, etc.) |

See [contract-semver-taxonomy.md](contract-semver-taxonomy.md) for bump classification.
