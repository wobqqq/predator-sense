SHELL := /bin/bash

RUN := docker compose run --rm --quiet-pull
SHELLCHECK := $(RUN) shellcheck
BATS := HOST_UID=$(shell id -u) HOST_GID=$(shell id -g) $(RUN) bats
FEDORA := $(RUN) fedora
PYTHON := $(RUN) python

PYTHON_SCRIPTS := bin/predator-kb-usb
SCRIPTS := install.sh uninstall.sh $(filter-out $(PYTHON_SCRIPTS),$(wildcard bin/*)) $(wildcard scripts/*.sh) tests/helpers.bash

.PHONY: lint test build ready

lint:
	$(SHELLCHECK) -S style $(SCRIPTS) $(wildcard tests/*.bats)
	@for f in $(SCRIPTS); do bash -n "$$f" || exit 1; done

test:
	$(BATS) tests
	$(PYTHON) python3 -B tests/test_kb_usb.py

build:
	$(FEDORA) bash scripts/build-driver.sh

ready: lint test build
