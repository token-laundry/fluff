PREFIX ?= $(HOME)/.local
APP_DIR ?= /Applications
DERIVED := build/DerivedData
APP := build/Fluff.app

.PHONY: build test project app install release-local clean

build:
	swift build

test:
	swift test

project:
	xcodegen generate --quiet

app: project
	xcodebuild -project Fluff.xcodeproj -scheme FluffApp -configuration Release \
		-destination 'generic/platform=macOS' -derivedDataPath $(DERIVED) -quiet build
	rm -rf $(APP)
	cp -R $(DERIVED)/Build/Products/Release/Fluff.app $(APP)
	swift build -c release --product fluff
	./scripts/embed-cli.sh .build/release/fluff $(APP)
	@echo "Built $(APP)"

# The CLI reads its rule catalog from ../share/fluff/rules next to its bin directory.
# The directory is replaced whole, so a rule removed from the catalog goes away.
install: app
	swift build -c release --product fluff
	rm -rf "$(APP_DIR)/Fluff.app"
	cp -R $(APP) "$(APP_DIR)/Fluff.app"
	mkdir -p "$(PREFIX)/bin"
	cp .build/release/fluff "$(PREFIX)/bin/fluff"
	rm -rf "$(PREFIX)/share/fluff/rules"
	mkdir -p "$(PREFIX)/share/fluff/rules"
	cp Sources/FluffKit/Resources/rules/*.json "$(PREFIX)/share/fluff/rules/"
	@echo "Installed Fluff.app to $(APP_DIR), fluff to $(PREFIX)/bin and its rules to $(PREFIX)/share/fluff"

# Builds the release artifacts into build/dist, as the release workflow does.
release-local:
	scripts/release-build.sh

clean:
	rm -rf .build build Fluff.xcodeproj
