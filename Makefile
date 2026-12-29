# Build, test and install MacToolbox. Needs Xcode and XcodeGen (brew install xcodegen).

APP        := MacToolbox
BUILD      := build
# ".noindex" keeps Spotlight from finding the built copy and listing it as a
# second MacToolbox.
DERIVED    := $(BUILD)/DerivedData.noindex
PRODUCT    := $(DERIVED)/Build/Products/Release/$(APP).app
DEST       := /Applications/$(APP).app
EXTENSION  := Contents/PlugIns/FinderExtension.appex
LSREGISTER := /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

# Every build is stamped with the date and time and the git commit, so any
# two copies can be told apart. "-modified" means uncommitted changes.
BUILD_NUMBER := $(shell date +%Y%m%d.%H%M%S)
COMMIT       := $(shell git rev-parse --short HEAD 2>/dev/null || echo none)$(shell git diff --quiet HEAD 2>/dev/null || echo -modified)

# Use Xcode even if xcode-select still points at the Command Line Tools.
export DEVELOPER_DIR ?= $(shell xcode-select -p | grep -q Xcode && xcode-select -p || echo /Applications/Xcode.app/Contents/Developer)

.PHONY: help project build test run install uninstall status clean release publish

help:
	@echo "make test       Run the tests. Changes nothing on the Mac"
	@echo "make build      Build $(APP).app into $(DERIVED)/"
	@echo "make install    Build, quit the running copy, replace the one in /Applications and open it"
	@echo "make run        Same as install"
	@echo "make status     Show which copies exist, which run, and their versions"
	@echo "make uninstall  Remove the app and its Finder extension. Settings are kept"
	@echo "make project    Make $(APP).xcodeproj, to work in Xcode"
	@echo "make release    Build the zip for GitHub Releases into build/release, signed without your Apple team"
	@echo "make publish    Release the version in Config/Base.xcconfig on GitHub: tags it, and GitHub builds it"

# Your own settings, made once: a place for your Apple team.
Config/Local.xcconfig:
	@printf '%s\n' \
	  '// Your own settings. Not committed.' \
	  '' \
	  '// Sign with your Apple ID so macOS remembers permissions between builds.' \
	  '// Sign in under Xcode > Settings > Accounts, then put your team ID here:' \
	  '// DEVELOPMENT_TEAM = ABCDE12345' \
	  '// CODE_SIGN_STYLE = Automatic' \
	  '// CODE_SIGN_IDENTITY = Apple Development' \
	  '' \
	  '// Someone building their own copy needs a different prefix, as bundle IDs are unique:' \
	  '// BUNDLE_PREFIX = com.example' > $@
	@echo "Made $@"

project: Config/Local.xcconfig
	xcodegen generate --quiet

# Xcode tells macOS about the app it builds. Make macOS forget it, so only the
# installed copy can be opened.
build: project
	xcodebuild -project $(APP).xcodeproj -scheme $(APP) -configuration Release \
	  -derivedDataPath $(DERIVED) -allowProvisioningUpdates -quiet build \
	  CURRENT_PROJECT_VERSION=$(BUILD_NUMBER) MTB_COMMIT=$(COMMIT)
	-@pluginkit -r "$(PRODUCT)/$(EXTENSION)" 2>/dev/null
	-@$(LSREGISTER) -u "$(PRODUCT)" 2>/dev/null
	@echo "Built $(APP) $$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$(PRODUCT)/Contents/Info.plist") (build $(BUILD_NUMBER), $(COMMIT))"

test:
	swift test --package-path Packages/Toolbox

install: build
	@scripts/mtb.sh install "$(PRODUCT)" "$(DEST)"

run: install

status:
	@scripts/mtb.sh status "$(PRODUCT)" "$(DEST)"

uninstall:
	@scripts/mtb.sh uninstall "$(DEST)"

# A copy to share. It's signed ad hoc, whatever Local.xcconfig says, so the
# download carries no Apple team ID or name. It isn't notarized either: see
# "Install" in README.md for how people open it.
RELEASE_DIR     := $(BUILD)/release
RELEASE_DERIVED := $(BUILD)/ReleaseData.noindex
RELEASE_APP     := $(RELEASE_DERIVED)/Build/Products/Release/$(APP).app

release: project
	@git diff --quiet HEAD || { echo "Commit first: a release is built from committed code."; exit 1; }
	xcodebuild -project $(APP).xcodeproj -scheme $(APP) -configuration Release \
	  -derivedDataPath $(RELEASE_DERIVED) -quiet build \
	  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= \
	  CURRENT_PROJECT_VERSION=$(BUILD_NUMBER) MTB_COMMIT=$(COMMIT)
	-@pluginkit -r "$(RELEASE_APP)/$(EXTENSION)" 2>/dev/null
	-@$(LSREGISTER) -u "$(RELEASE_APP)" 2>/dev/null
	codesign --verify --deep --strict "$(RELEASE_APP)"
	@codesign -dv "$(RELEASE_APP)" 2>&1 | grep -q 'TeamIdentifier=not set' || { echo "Signed with a team. Stopping."; exit 1; }
	@mkdir -p "$(RELEASE_DIR)"
	@version=$$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$(RELEASE_APP)/Contents/Info.plist"); \
	  name="$(APP)-$$version.zip"; \
	  ditto -c -k --sequesterRsrc --keepParent "$(RELEASE_APP)" "$(RELEASE_DIR)/$$name" && \
	  (cd "$(RELEASE_DIR)" && shasum -a 256 "$$name" > "$$name.sha256") && \
	  echo "Made $(RELEASE_DIR)/$$name (build $(BUILD_NUMBER), $(COMMIT))" && cat "$(RELEASE_DIR)/$$name.sha256"

# Publishes the version in Config/Base.xcconfig: tags it and pushes the tag.
# GitHub then builds, tests and releases it (.github/workflows/release.yml).
publish:
	@git diff --quiet HEAD || { echo "Commit first."; exit 1; }
	@git fetch -q origin
	@[ "$$(git rev-parse HEAD)" = "$$(git rev-parse '@{upstream}')" ] || { echo "Push main first, so GitHub has this commit."; exit 1; }
	@version=$$(sed -n 's/^MARKETING_VERSION = //p' Config/Base.xcconfig); \
	  if git rev-parse -q --verify "refs/tags/v$$version" >/dev/null; then \
	    echo "v$$version is already released. Raise MARKETING_VERSION in Config/Base.xcconfig first."; exit 1; fi; \
	  git tag -a "v$$version" -m "MacToolbox $$version" && git push -q origin "v$$version" && \
	  echo "Pushed v$$version. GitHub is building it: see the Actions tab, then Releases."

clean:
	rm -rf "$(BUILD)" Packages/Toolbox/.build "$(APP).xcodeproj"
