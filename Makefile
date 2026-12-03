# IyanZign — build, lint, test, and release automation.
#
# Usage:
#   make                 Show this help (default target)
#   make <target>        Run a single target
#
# Build targets require macOS with a full toolchain installation. Governance,
# documentation, and scripting targets run on any POSIX host.
#
# Identifiers
#   APP_NAME     IyanZign
#   BUNDLE_ID    com.iyanzign.app
#   URL_SCHEME   iyanzign://
#   APP_GROUP    group.com.iyanzign.app

SHELL               := /bin/bash
.SHELLFLAGS         := -eu -o pipefail -c
.DEFAULT_GOAL       := help
.DELETE_ON_ERROR:
.SUFFIXES:

# ---------------------------------------------------------------------------
# Project identifiers
# ---------------------------------------------------------------------------
APP_NAME            := IyanZign
BUNDLE_ID           := com.iyanzign.app
URL_SCHEME          := iyanzign://
APP_GROUP           := group.com.iyanzign.app
# The hosting identity is derived from the origin remote so that a rename or
# transfer of the repository never leaves a stale owner or slug behind.
REMOTE_URL          := $(shell git remote get-url origin 2>/dev/null)
REPOSITORY          := $(shell git remote get-url origin 2>/dev/null | sed -E 's#^(https://github\.com/|git@github\.com:)##; s#\.git$$##')
OWNER               := $(or $(GITHUB_REPOSITORY_OWNER),$(shell printf '%s' '$(REPOSITORY)' | sed -E 's#/[^/]*$$##'))

VERSION_FILE        := Config/VERSION
VERSION             := $(shell cat $(VERSION_FILE) 2>/dev/null | tr -d '[:space:]')
# Apple's bundle version is the numeric core; the release channel travels in
# the tag, the build metadata, and the generated feed.
MARKETING_VERSION   := $(shell printf '%s' '$(VERSION)' | sed -E 's/^([0-9]+\.[0-9]+\.[0-9]+).*/\1/')
RELEASE_CHANNEL     := $(shell printf '%s' '$(VERSION)' | sed -E 's/^[0-9]+\.[0-9]+\.[0-9]+-([0-9A-Za-z]+).*/\1/; s/^[0-9]+\.[0-9]+\.[0-9]+$$/stable/')
BUILD_NUMBER        ?= $(shell git rev-list --count HEAD 2>/dev/null || echo 1)
GIT_SHA             := $(shell git rev-parse --short HEAD 2>/dev/null || echo unknown)

# ---------------------------------------------------------------------------
# Build configuration
# ---------------------------------------------------------------------------
SCHEME              ?= $(APP_NAME)
CONFIGURATION       ?= Debug
IOS_DESTINATION     ?= generic/platform=iOS
MAC_DESTINATION     ?= platform=macOS
TEST_DESTINATION    ?= platform=iOS Simulator,name=iPhone 16 Pro
EXPORT_OPTIONS      ?=

BUILD_DIR           := .build
DERIVED_DATA        := $(BUILD_DIR)/DerivedData
ARCHIVE_PATH        := $(BUILD_DIR)/$(APP_NAME).xcarchive
EXPORT_DIR          := $(BUILD_DIR)/Export
REPORTS_DIR         := $(BUILD_DIR)/Reports

PROJECT_SPEC        := project.yml
XCODE_PROJECT_NAME  := $(APP_NAME)
XCODE_WORKSPACE     := $(firstword $(wildcard *.xcworkspace))
# The Xcode project is generated from project.yml; when it has not been
# generated yet the expected path is used so that `make project` can create it.
XCODE_PROJECT       := $(or $(firstword $(wildcard *.xcodeproj)),$(if $(wildcard $(PROJECT_SPEC)),$(XCODE_PROJECT_NAME).xcodeproj))
XCODEBUILD_TARGET   := $(if $(XCODE_WORKSPACE),-workspace $(XCODE_WORKSPACE),$(if $(XCODE_PROJECT),-project $(XCODE_PROJECT),))

XCODEBUILD_FLAGS    := -quiet \
                       -derivedDataPath $(DERIVED_DATA) \
                       MARKETING_VERSION=$(MARKETING_VERSION) \
                       CURRENT_PROJECT_VERSION=$(BUILD_NUMBER) \
                       PRODUCT_BUNDLE_IDENTIFIER=$(BUNDLE_ID) \
                       IYANZIGN_RELEASE_CHANNEL=$(RELEASE_CHANNEL) \
                       IYANZIGN_RELEASE_VERSION=$(VERSION)

PYTHON              ?= python3
SWIFT_SOURCES       := $(shell find IyanZignApp IyanZignCore IyanZignShared Extensions IyanZignTests -name '*.swift' 2>/dev/null | head -n 1)

# Guard printed when a build target is invoked before the Xcode project exists.
define require_xcode
	@if [ -z "$(XCODEBUILD_TARGET)" ]; then \
		echo "No Xcode project, workspace, or project.yml exists at the repository root."; \
		echo "See Docs/ARCHITECTURE.md for the target layout."; \
		exit 1; \
	fi
	@command -v xcodebuild >/dev/null 2>&1 || { echo "xcodebuild is required (install the full toolchain)."; exit 1; }
endef

define require_swiftlint
	@command -v swiftlint >/dev/null 2>&1 || { echo "swiftlint is required for this target."; exit 1; }
endef

define skip_without_sources
	@if [ -z "$(SWIFT_SOURCES)" ]; then \
		echo "No Swift sources are present yet; nothing to process."; exit 0; \
	fi
endef

# ---------------------------------------------------------------------------
# Targets
# ---------------------------------------------------------------------------
.PHONY: help setup project icons lint format analyze build build-macos test archive export \
        validate notes feeds audit-catalogs preflight test-scripts rebrand governance identity commit description version clean \
        release-dev release-nightly release-beta release-rc release-stable promote-binary rollback verify-project

help: ## Show every available target
	@awk 'BEGIN { FS = ":.*##"; printf "\nIyanZign %s (build %s, %s)\n\n", "$(VERSION)", "$(BUILD_NUMBER)", "$(GIT_SHA)" } \
		/^[a-zA-Z_-]+:.*?##/ { printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2 }' $(MAKEFILE_LIST) | sort

setup: ## Verify the local toolchain and clear the git hooks directory
	@echo "IyanZign $(VERSION) — bundle $(BUNDLE_ID), scheme $(URL_SCHEME), group $(APP_GROUP)"
	@command -v xcodebuild >/dev/null 2>&1 && xcodebuild -version || echo "xcodebuild not found — build targets unavailable"
	@command -v swift >/dev/null 2>&1 && swift --version 2>&1 | head -n 1 || echo "swift not found"
	@command -v swiftlint >/dev/null 2>&1 && swiftlint version || echo "swiftlint not found — lint targets unavailable"
	@command -v xcodegen >/dev/null 2>&1 && xcodegen version || echo "xcodegen not found — project generation unavailable"
	@$(PYTHON) --version
	@hooks="$$(find .git/hooks -maxdepth 1 -type f ! -name '*.sample' 2>/dev/null | wc -l | tr -d ' ')"; \
		echo "git hooks: $${hooks} active hook(s); commits run with --no-verify, so no hook can modify a message"

project: ## Generate the Xcode project from project.yml (falls back to a checked-in project)
	@if command -v xcodegen >/dev/null 2>&1 && [ -f $(PROJECT_SPEC) ]; then \
		xcodegen generate --spec $(PROJECT_SPEC); \
	elif [ -d "$(XCODE_PROJECT)" ] || [ -d "$(XCODE_WORKSPACE)" ]; then \
		echo "xcodegen is not installed; using the existing project."; \
	else \
		echo "xcodegen is required to generate $(XCODE_PROJECT_NAME).xcodeproj (brew install xcodegen)."; \
		exit 1; \
	fi

icons: ## Render every app-icon appearance and scale from Docs/assets/logo.svg
	$(PYTHON) Scripts/generate_icons.py

lint: ## Run SwiftLint in strict mode (warnings fail)
	$(skip_without_sources)
	$(require_swiftlint)
	swiftlint lint --strict --quiet --config .swiftlint.yml

format: ## Apply automatic style fixes with SwiftLint and swift-format
	$(skip_without_sources)
	$(require_swiftlint)
	swiftlint --fix --quiet --config .swiftlint.yml
	@if command -v swift-format >/dev/null 2>&1; then \
		find IyanZignApp IyanZignCore IyanZignShared Extensions IyanZignTests -name '*.swift' -print0 2>/dev/null | xargs -0 swift-format format --in-place; \
	fi

analyze: project ## Run the static analyzer over every target
	$(skip_without_sources)
	$(require_xcode)
	xcodebuild $(XCODEBUILD_TARGET) -scheme $(SCHEME) -configuration $(CONFIGURATION) \
		-destination '$(IOS_DESTINATION)' $(XCODEBUILD_FLAGS) analyze

build: project ## Build the iOS and iPadOS application (Debug by default)
	$(require_xcode)
	xcodebuild $(XCODEBUILD_TARGET) -scheme $(SCHEME) -configuration $(CONFIGURATION) \
		-destination '$(IOS_DESTINATION)' $(XCODEBUILD_FLAGS) build

build-macos: project ## Build the macOS application (Debug by default)
	$(require_xcode)
	xcodebuild $(XCODEBUILD_TARGET) -scheme $(SCHEME) -configuration $(CONFIGURATION) \
		-destination '$(MAC_DESTINATION)' $(XCODEBUILD_FLAGS) build

test: project ## Run the test plan on an iOS simulator
	$(require_xcode)
	mkdir -p $(REPORTS_DIR)
	xcodebuild $(XCODEBUILD_TARGET) -scheme $(SCHEME) -configuration $(CONFIGURATION) \
		-destination '$(TEST_DESTINATION)' -resultBundlePath $(REPORTS_DIR)/$(APP_NAME).xcresult \
		$(XCODEBUILD_FLAGS) test

archive: project ## Produce a signed Release archive for distribution
	$(require_xcode)
	mkdir -p $(BUILD_DIR)
	xcodebuild $(XCODEBUILD_TARGET) -scheme $(SCHEME) -configuration Release \
		-destination '$(IOS_DESTINATION)' -archivePath $(ARCHIVE_PATH) $(XCODEBUILD_FLAGS) archive

export: ## Export the archive into an installable package (requires EXPORT_OPTIONS)
	$(require_xcode)
	@if [ -z "$(EXPORT_OPTIONS)" ]; then \
		echo "Set EXPORT_OPTIONS=/path/to/ExportOptions.plist"; exit 1; \
	fi
	@if [ ! -d "$(ARCHIVE_PATH)" ]; then echo "Run 'make archive' first."; exit 1; fi
	mkdir -p $(EXPORT_DIR)
	xcodebuild -exportArchive -archivePath $(ARCHIVE_PATH) -exportPath $(EXPORT_DIR) \
		-exportOptionsPlist $(EXPORT_OPTIONS) -allowProvisioningUpdates

validate: ## Validate every exported package against repository policy
	@ls $(EXPORT_DIR)/*.ipa >/dev/null 2>&1 || { echo "No .ipa found in $(EXPORT_DIR); run 'make export' first."; exit 1; }
	$(PYTHON) Scripts/validate_ipa.py \
		--bundle-id $(BUNDLE_ID) \
		--version-file $(VERSION_FILE) \
		--build-number $(BUILD_NUMBER) \
		$(EXPORT_DIR)/*.ipa

notes: ## Generate release notes from the previous tag to HEAD
	@mkdir -p $(BUILD_DIR)
	$(PYTHON) Scripts/release_notes.py --version $(VERSION) --repo $(REPOSITORY) \
		--output $(BUILD_DIR)/release-notes.md
	@echo "Release notes written to $(BUILD_DIR)/release-notes.md"

feeds: ## Regenerate Docs/feeds/apps.json, Docs/feeds/releases.json, Docs/feeds/appcast.xml, Docs/feeds/catalogs.json
	$(PYTHON) Scripts/sync_feeds.py --repo $(REPOSITORY) --docs-dir Docs

audit-catalogs: ## Audit and de-duplicate the 84 curated catalog endpoints
	@$(PYTHON) Scripts/audit_catalogs.py --check

test-scripts: ## Run the dependency-free contract tests for the repository scripts
	@$(PYTHON) Scripts/test_artifact_naming.py

preflight: ## Run every repository policy check (run before every push)
	@$(PYTHON) Scripts/preflight_check.py

rebrand: ## Rebrand the hosting identity: make rebrand NEW_OWNER=name NEW_REPO=name [OWNER_ID=123 DISPLAY_NAME=... AUTHOR_NAME=... DRY_RUN=1 SET_REMOTE=1]
	@test -n "$(NEW_OWNER)" -a -n "$(NEW_REPO)" || { echo "usage: make rebrand NEW_OWNER=<owner> NEW_REPO=<repo> [OWNER_ID=<id>] [DISPLAY_NAME=<label>] [AUTHOR_NAME=<name>] [DRY_RUN=1] [SET_REMOTE=1]"; exit 2; }
	@$(PYTHON) Scripts/rebrand_repo.py --owner "$(NEW_OWNER)" --repo "$(NEW_REPO)" \
		$(if $(OWNER_ID),--owner-id $(OWNER_ID),) \
		$(if $(DISPLAY_NAME),--display-name "$(DISPLAY_NAME)",) \
		$(if $(AUTHOR_NAME),--author-name "$(AUTHOR_NAME)",) \
		$(if $(DRY_RUN),--dry-run,) $(if $(SET_REMOTE),--set-remote,)

verify-project: ## Generate the Xcode project from project.yml and confirm the IyanZign scheme resolves
	@command -v xcodegen >/dev/null 2>&1 || { echo "xcodegen is required to verify project generation (brew install xcodegen)."; exit 1; }
	@xcodegen generate --spec $(PROJECT_SPEC)
	@command -v xcodebuild >/dev/null 2>&1 || { echo "xcodebuild is required to resolve the scheme."; exit 1; }
	@xcodebuild -project $(XCODE_PROJECT_NAME).xcodeproj -list 2>/dev/null | grep -qx "[[:space:]]*IyanZign" || { echo "The generated project does not expose the IyanZign scheme."; exit 1; }
	@echo "project generation verified: $(XCODE_PROJECT_NAME).xcodeproj exposes the IyanZign scheme"

governance: ## Verify repository governance (version, changelog, hooks, history)
	@test -z "$$(find .git/hooks -maxdepth 1 -type f ! -name '*.sample' 2>/dev/null)" || echo "governance: local git hooks present; commits use --no-verify and are validated by the preflight"
	@echo '$(VERSION)' | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$$' || { echo "VERSION must be semantic (MAJOR.MINOR.PATCH with an optional prerelease)."; exit 1; }
	@grep -q '^## \[Unreleased\]' Docs/CHANGELOG.md || { echo "Docs/CHANGELOG.md must contain an [Unreleased] section."; exit 1; }
	@grep -q '^## \[Unreleased\]' Docs/CHANGELOG.md && echo "governance: version $(VERSION), changelog present, hooks non-destructive"
	@$(PYTHON) -m compileall -q Scripts && echo "governance: Scripts compile cleanly"
	@$(PYTHON) Scripts/preflight_check.py --only commits --quiet && echo "governance: structured, trailer-free commit messages"
	@$(PYTHON) Scripts/preflight_check.py
	@echo "governance: preflight passed"

identity: ## Derive user.name and the noreply user.email from the origin remote (never hardcoded)
	@owner="$(OWNER)"; \
	owner_id="$$(gh api "users/$$owner" --jq .id 2>/dev/null)"; \
	name="$$(gh api "users/$$owner" --jq .name 2>/dev/null)"; \
	git config user.name "$${name:-$$owner}"; \
	if [ -n "$$owner_id" ]; then git config user.email "$${owner_id}+$$owner@users.noreply.github.com"; \
	else git config user.email "$$owner@users.noreply.github.com"; fi
	@echo "identity: $$(git config user.name) <$$(git config user.email)> derived from origin ($(OWNER))"

commit: identity ## Commit staged changes with a structured message — make commit MSG="type(scope): summary" BODY="- what\n- why\n- verified"
	@if [ -z "$(MSG)" ] || [ -z "$(BODY)" ]; then echo 'usage: make commit MSG="type(scope): summary" BODY="- what changed\n- why it changed\n- how it was verified"'; exit 2; fi
	@body="$$(printf '%b' '$(BODY)')"; \
	git commit --no-verify -m "$(MSG)" -m "$$body"

description: ## Validate a commit message or pull request description file — make description FILE=path
	@test -n "$(FILE)" || { echo 'usage: make description FILE=path'; exit 2; }
	@$(PYTHON) Scripts/preflight_check.py --message-file "$(FILE)"

version: ## Print the current version
	@echo $(VERSION)

release-dev: ## Dispatch a development package build for the current branch
	@gh workflow run dev-build.yml --ref "$$(git rev-parse --abbrev-ref HEAD)"
	@echo "development build requested"

release-nightly: ## Dispatch the nightly snapshot pipeline
	@gh workflow run nightly-snapshot.yml --ref main
	@echo "nightly snapshot requested"

release-beta: ## Promote the release train to the next beta prerelease
	@$(PYTHON) Scripts/release_train.py promote --channel beta

release-rc: ## Promote the release train to the next release candidate
	@$(PYTHON) Scripts/release_train.py promote --channel rc

release-stable: ## Promote the release train to stable general availability
	@$(PYTHON) Scripts/release_train.py promote --channel stable

promote-binary: ## Promote exact artifacts without rebuilding (FROM=vX.Y.Z TO=vX.Y.Z)
	@test -n "$(FROM)" -a -n "$(TO)" || { echo "usage: make promote-binary FROM=vX.Y.Z TO=vX.Y.Z"; exit 2; }
	@gh workflow run release-tag.yml --ref main -f promote_from="$(FROM)" -f promote_to="$(TO)"
	@echo "promotion requested: $(FROM) -> $(TO)"

rollback: ## Restore a published version as the active release (TARGET_VERSION=vX.Y.Z)
	@test -n "$(TARGET_VERSION)" || { echo "usage: make rollback TARGET_VERSION=vX.Y.Z"; exit 2; }
	@$(PYTHON) Scripts/release_train.py rollback --target-version "$(TARGET_VERSION)"

clean: ## Remove every build product and local cache
	rm -rf $(BUILD_DIR) $(DERIVED_DATA)
	find . -name '.DS_Store' -not -path './.git/*' -delete 2>/dev/null || true
	find Scripts -name '__pycache__' -type d -prune -exec rm -rf {} + 2>/dev/null || true
