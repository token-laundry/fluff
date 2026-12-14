PREFIX ?= $(HOME)/.local
APP_DIR ?= /Applications
DERIVED := build/DerivedData
APP := build/LintTrap.app

.PHONY: build test project app install release-local clean

build:
	swift build

test:
	swift test

project:
	xcodegen generate --quiet

app: project
	xcodebuild -project LintTrap.xcodeproj -scheme LintTrapApp -configuration Release \
		-destination 'generic/platform=macOS' -derivedDataPath $(DERIVED) -quiet build
	rm -rf $(APP)
	cp -R $(DERIVED)/Build/Products/Release/LintTrap.app $(APP)
	swift build -c release --product linttrap
	./scripts/embed-cli.sh .build/release/linttrap $(APP)
	@echo "Built $(APP)"

# The CLI reads its rule catalog from ../share/linttrap/rules next to its bin directory.
# The directory is replaced whole, so a rule removed from the catalog goes away.
install: app
	swift build -c release --product linttrap
	rm -rf "$(APP_DIR)/LintTrap.app"
	cp -R $(APP) "$(APP_DIR)/LintTrap.app"
	mkdir -p "$(PREFIX)/bin"
	cp .build/release/linttrap "$(PREFIX)/bin/linttrap"
	rm -rf "$(PREFIX)/share/linttrap/rules"
	mkdir -p "$(PREFIX)/share/linttrap/rules"
	cp Sources/LintTrapKit/Resources/rules/*.json "$(PREFIX)/share/linttrap/rules/"
	@echo "Installed LintTrap.app to $(APP_DIR), linttrap to $(PREFIX)/bin and its rules to $(PREFIX)/share/linttrap"

# Builds the release artifacts into build/dist, as the release workflow does.
release-local:
	scripts/release-build.sh

clean:
	rm -rf .build build LintTrap.xcodeproj
