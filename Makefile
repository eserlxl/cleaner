# Makefile for the Linux Cache and Temp File Cleaner.
# Install paths derive from PREFIX and honor DESTDIR (see docs/installation.md).

# Export only the install variables the caller set. Defer $(value ...) until the
# := assignment so eval parses only the variable name. install.sh supplies defaults.
override install_vars := PREFIX DESTDIR BINDIR SYSCONFDIR MANDIR DATADIR SYSTEMDUSERUNITDIR BINNAME PKGNAME
$(foreach var,$(filter $(install_vars),$(.VARIABLES)),\
  $(eval override export $(var) := $$(value $(var))))

# Every non-test tracked shell file; make lint also lints the split test suite
# one file per process via SHELLCHECK_TEST_FILES.
SHELLCHECK_FILES = cleaner.sh install.sh release-notes.sh \
	scripts/validate-runbook-examples.sh completions/cleaner.bash
SHELLCHECK_TEST_FILES = test_cleaner.sh tests/lib/harness.sh tests/cases/*.sh

.PHONY: all help install uninstall install-man check-binname check-pkgname check-paths check check-package lint clean pre-release check-runbook-examples

all: help

help:
	@echo "Targets: install, uninstall, install-man, check, check-package, lint, clean, pre-release, check-runbook-examples"
	@sh ./install.sh --help

install uninstall install-man check-binname check-pkgname check-paths:
	@sh ./install.sh $@

check-runbook-examples:
	bash scripts/validate-runbook-examples.sh

check: check-runbook-examples
	bash test_cleaner.sh

# Package-time smoke test (the AUR check()): seconds, from an unpacked tarball, with
# no git, network, root, user environment or home writes. make check is the full suite.
check-package:
	bash -n cleaner.sh
	bash -n completions/cleaner.bash
	sh -n install.sh
	bash -n release-notes.sh
	bash -n scripts/validate-runbook-examples.sh
	@tmp=$$(mktemp -d) && trap 'rm -r "$$tmp"' EXIT && \
	for args in --version --help '--check-config --config cleaner.conf'; do \
		env -i PATH="$$PATH" HOME="$$tmp" LC_ALL=C bash cleaner.sh $$args > /dev/null || exit 1; \
	done && echo "check-package: OK"

clean:
	@echo "Nothing to clean."

lint:
	shellcheck $(SHELLCHECK_FILES)
	@for f in $(SHELLCHECK_TEST_FILES); do shellcheck -x "$$f" || exit 1; done

pre-release: check-runbook-examples lint
	bash test_cleaner.sh
