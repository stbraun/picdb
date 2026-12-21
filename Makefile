# PicDB build tasks. Run "make help" for an overview.
# The app is a Swift package in swift/ (see README.md).

APP          := PicDB
APPDIR       ?= $(HOME)/Applications
BINDIR       ?= $(HOME)/.local/bin
TOOL         := picdb-tool
VERSION_FILE := swift/Config/Version.xcconfig
CURRENT      := $(shell sed -n 's/^MARKETING_VERSION = //p' $(VERSION_FILE))

# Test database, cleaned after every test run (see CLAUDE.md).
TEST_DB_USER ?= sb
TEST_DB_NAME ?= pictest
TEST_DB_PORT ?= 5432

# For "make bump": either VERSION=1.2.3, or PART=major|minor|patch.
VERSION ?=
PART    ?= patch

.PHONY: help build run test cleardb app install uninstall open hash-all verify-hashes measure-all recognize-text face-model content-models bump clean

help:
	@echo "make build      build the Swift package (debug)"
	@echo "make run        start PicDB from the sources (DB=name overrides the database)"
	@echo "make test       run the tests, then clean the test database"
	@echo "make cleardb    remove test fixtures (UT_*) from $(TEST_DB_NAME)"
	@echo "make app        build swift/dist/$(APP).app (release, ad-hoc signed)"
	@echo "make install    build it and install it as $(APPDIR)/$(APP).app,"
	@echo "                and $(TOOL) as $(BINDIR)/$(TOOL)"
	@echo "make uninstall  remove $(APPDIR)/$(APP).app and $(BINDIR)/$(TOOL)"
	@echo "make open       open the installed app on DB=name (default mypics)"
	@echo "make hash-all   hash all picture files of DB=name (default: configured);"
	@echo "                PATH_PATTERN='%/2024/%' limits it"
	@echo "make verify-hashes  list pictures whose file differs from the stored hash"
	@echo "                (DB=name, PATH_PATTERN as for hash-all; changes nothing)"
	@echo "make measure-all  store file and picture sizes of all pictures (DB=name,"
	@echo "                PATH_PATTERN as for hash-all; MISSING=1: only those without)"
	@echo "make recognize-text  store the text found in pictures (DB=name, PATH_PATTERN"
	@echo "                as for hash-all; skips pictures analyzed before)"
	@echo "make face-model install the face recognition model on this Mac"
	@echo "                (MODEL=path: copy a compiled model instead of downloading)"
	@echo "make content-models install the models for the filter by content"
	@echo "                (MODELS=directory: copy compiled models instead of downloading)"
	@echo "make bump       raise the version ($(CURRENT)): PART=major|minor|patch"
	@echo "                (default patch) or VERSION=1.2.3; commits and tags"
	@echo "make clean      remove build output"

build:
	cd swift && swift build

run:
	cd swift && swift run PicDB $(if $(DB),--db $(DB))

# The database is cleaned even if tests fail; the test result is kept.
test:
	@cd swift && swift test; status=$$?; cd ..; \
	$(MAKE) --no-print-directory cleardb; \
	exit $$status

cleardb:
	psql -q -U $(TEST_DB_USER) -d $(TEST_DB_NAME) -p $(TEST_DB_PORT) -f test/cleardb.sql

app:
	swift/Scripts/build_app.sh

install: app
	mkdir -p $(APPDIR)
	rm -rf $(APPDIR)/$(APP).app
	cp -R swift/dist/$(APP).app $(APPDIR)/
	@echo "Installed $(APP) $(CURRENT) to $(APPDIR)"
	cd swift && swift build -c release --product $(TOOL)
	mkdir -p $(BINDIR)
	install -m 755 "$$(cd swift && swift build -c release --show-bin-path)/$(TOOL)" $(BINDIR)/$(TOOL)
	# Hardened runtime, as for the app (see build_app.sh): the tool reads the same password.
	codesign --force --sign "$${PICDB_SIGN_IDENTITY:--}" --options runtime --timestamp=none $(BINDIR)/$(TOOL)
	@echo "Installed $(TOOL) to $(BINDIR)"

uninstall:
	rm -rf $(APPDIR)/$(APP).app
	rm -f $(BINDIR)/$(TOOL)

open:
	swift/Scripts/open_picdb.sh $(DB)

hash-all:
	cd swift && swift run -c release picdb-tool hash-all $(DB) $(if $(PATH_PATTERN),--path '$(PATH_PATTERN)')

# Exit status 1 only means modified pictures were found (listed above).
verify-hashes:
	cd swift && swift run -c release picdb-tool verify-hashes $(DB) $(if $(PATH_PATTERN),--path '$(PATH_PATTERN)') \
		|| [ $$? -eq 1 ]

measure-all:
	cd swift && swift run -c release picdb-tool measure-all $(DB) $(if $(PATH_PATTERN),--path '$(PATH_PATTERN)') \
		$(if $(MISSING),--missing)

recognize-text:
	cd swift && swift run -c release picdb-tool recognize-text $(DB) $(if $(PATH_PATTERN),--path '$(PATH_PATTERN)')

face-model:
	scripts/fetch_face_model.sh $(if $(MODEL),"$(MODEL)")

content-models:
	scripts/fetch_content_models.sh $(if $(MODELS),"$(MODELS)")

# Changes $(VERSION_FILE), commits and tags vX.Y.Z. Refuses to run on a
# dirty working tree.
bump:
	swift/Scripts/bump_version.sh $(if $(VERSION),$(VERSION),$(PART))

# Also removes leftovers of the former Python build (build/, dist/, reports/).
clean:
	rm -rf swift/dist build dist picdb.egg-info reports .pytest_cache docs/build
	cd swift && swift package clean
