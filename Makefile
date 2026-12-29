# The app's commands — a menu so nobody has to remember the xcodebuild lines. No logic here.

PROJECT := JamoMoa.xcodeproj
DEST    := platform=macOS
KIT     := Packages/JamoMoaKit
# Command-line builds use their own DerivedData: Xcode and xcodebuild writing one build database at once
# corrupt it.
DERIVED := build/DerivedData

.PHONY: help test app-test build check
.DEFAULT_GOAL := help

help:  ## List the commands
	@awk 'BEGIN{FS=":.*## "} /^[a-z][a-z-]*:.*## /{printf "  \033[36m%-12s\033[0m %s\n",$$1,$$2}' $(MAKEFILE_LIST)

# Domain · DataLayer · Presentation. The app isn't launched.
test:  ## The layers' tests (no app launched)
	swift test --package-path $(KIT)

# What only works inside the app — its own types, AppKit's live menus.
app-test:  ## Tests hosted by the app (it launches briefly)
	xcodebuild -project $(PROJECT) -derivedDataPath $(DERIVED) -scheme JamoMoa -destination '$(DEST)' test

build:  ## Build the app
	xcodebuild -project $(PROJECT) -derivedDataPath $(DERIVED) -scheme JamoMoa -destination '$(DEST)' build

check:  ## What the compiler can't hold — layers, project file, sandbox, catalogs (after build)
	@python3 scripts/check.py
