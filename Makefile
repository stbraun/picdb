# PicDB build tasks. Run "make help" for an overview.

APP          := PicDB
APPDIR       ?= $(HOME)/Applications
PIPENV       := pipenv run
SOURCES      := picdb start_picdb.py
VERSION_FILE := .bumpversion.cfg
CURRENT      := $(shell sed -n 's/^current_version = \(.*\)/\1/p' $(VERSION_FILE))

# Test database, cleaned after every test run (see CLAUDE.md).
TEST_DB_USER ?= sb
TEST_DB_NAME ?= pictest
TEST_DB_PORT ?= 5432

# For "make bump": either VERSION=1.2.3, or PART=major|minor|patch.
VERSION ?=
PART    ?= patch

.PHONY: help deps run test cleardb lint build install uninstall docs bump clean \
        swift-build swift-test swift-run swift-app swift-install swift-uninstall \
        swift-bump swift-open swift-hash-all

help:
	@echo "make deps       install dependencies with pipenv (including dev)"
	@echo "make run        start PicDB (version $(CURRENT))"
	@echo "make test       run the tests, then clean the test database"
	@echo "make cleardb    remove test fixtures from $(TEST_DB_NAME)"
	@echo "make lint       run flake8 and pylint"
	@echo "make build      build dist/$(APP).app with PyInstaller"
	@echo "make install    build and copy $(APP).app to $(APPDIR)"
	@echo "make uninstall  remove $(APP).app from $(APPDIR)"
	@echo "make docs       build the HTML documentation"
	@echo "make bump       raise the version: PART=major|minor|patch (default patch)"
	@echo "                or set it: VERSION=1.2.3"
	@echo "make clean      remove build output, caches and reports"
	@echo "make swift-build  build the Swift port (swift/)"
	@echo "make swift-test   run the Swift tests, then clean the test database"
	@echo "make swift-run    start the Swift app (DB=name to override the database)"
	@echo "make swift-app    build swift/dist/$(APP).app (release, ad-hoc signed)"
	@echo "make swift-install  build it and install it as $(APPDIR)/$(APP).app,"
	@echo "                  replacing the Python app there (make install restores it)"
	@echo "make swift-uninstall  remove $(APPDIR)/$(APP).app"
	@echo "make swift-bump   raise the Swift app version: PART=major|minor|patch"
	@echo "                  (default patch) or VERSION=1.2.3; commits and tags"
	@echo "make swift-open   open the installed app on DB=name (default npix)"
	@echo "make swift-hash-all  hash all picture files of DB=name (default: configured)"

deps:
	pipenv install --dev

run:
	$(PIPENV) python start_picdb.py

# The database is cleaned even if tests fail; the test result is kept.
test:
	@$(PIPENV) pytest -q; status=$$?; \
	$(MAKE) --no-print-directory cleardb; \
	exit $$status

# Swift port (see swift/README.md). Its database tests use pictest, too.
swift-build:
	cd swift && swift build

swift-run:
	cd swift && swift run PicDB $(if $(DB),--db $(DB))

swift-app:
	swift/Scripts/build_app.sh

# Installs at the same place as the Python app (`make install`), replacing it.
swift-install: swift-app
	mkdir -p $(APPDIR)
	rm -rf $(APPDIR)/$(APP).app
	cp -R swift/dist/$(APP).app $(APPDIR)/
	@echo "Installed Swift $(APP) $$(sed -n 's/^MARKETING_VERSION = //p' swift/Config/Version.xcconfig) to $(APPDIR)"

swift-uninstall:
	rm -rf $(APPDIR)/$(APP).app

swift-open:
	swift/Scripts/open_picdb.sh $(DB)

# Replaces scripts/update_picture_hashes.py; PATH_PATTERN limits it (LIKE).
swift-hash-all:
	cd swift && swift run -c release picdb-tool hash-all $(DB) $(if $(PATH_PATTERN),--path '$(PATH_PATTERN)')

swift-bump:
	swift/Scripts/bump_version.sh $(if $(VERSION),$(VERSION),$(PART))

swift-test:
	@cd swift && swift test; status=$$?; cd ..; \
	$(MAKE) --no-print-directory cleardb; \
	exit $$status

cleardb:
	psql -q -U $(TEST_DB_USER) -d $(TEST_DB_NAME) -p $(TEST_DB_PORT) -f test/cleardb.sql

lint:
	$(PIPENV) flake8 --count --statistics $(SOURCES)
	$(PIPENV) pylint --rcfile=resrc/pylintrc $(SOURCES)

build:
	rm -rf dist/$(APP) dist/$(APP).app
	$(PIPENV) pyinstaller --noconfirm $(APP).spec

install: build
	mkdir -p $(APPDIR)
	rm -rf $(APPDIR)/$(APP).app
	cp -R dist/$(APP).app $(APPDIR)/
	@echo "Installed $(APP) $(CURRENT) to $(APPDIR)"

uninstall:
	rm -rf $(APPDIR)/$(APP).app

docs:
	$(MAKE) -C docs html

# bumpversion updates $(VERSION_FILE) and the files listed there, commits
# and tags the release. It refuses to run on a dirty working tree.
bump:
	@new="$(VERSION)"; \
	if [ -n "$$new" ]; then \
		if ! echo "$$new" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$$'; then \
			echo "usage: make bump [PART=major|minor|patch] or make bump VERSION=1.2.3"; exit 1; \
		fi; \
		if [ "$$new" = "$(CURRENT)" ]; then echo "Version is already $$new"; exit 1; fi; \
		$(PIPENV) bumpversion --new-version "$$new" --tag patch || exit 1; \
	else \
		case "$(PART)" in major|minor|patch) ;; \
			*) echo "usage: make bump [PART=major|minor|patch] or make bump VERSION=1.2.3"; exit 1;; \
		esac; \
		$(PIPENV) bumpversion --tag $(PART) || exit 1; \
	fi; \
	echo "Version $(CURRENT) -> $$(sed -n 's/^current_version = \(.*\)/\1/p' $(VERSION_FILE))"

clean:
	rm -rf build dist picdb.egg-info reports .coverage .pytest_cache docs/build swift/dist
	find picdb test scripts -name __pycache__ -type d -prune -exec rm -rf {} +
