# project-standard v1.15 (managed: refresh with the project-standard skill, put project changes in make/local.mk)
#
# Kind app-xcode: a native Swift or SwiftUI app built with xcodebuild (iOS, iPadOS or macOS), or a macOS command line tool.
# Needs a Mac with Xcode, not only the command line tools. Its CI jobs need a macOS runner.
#
# make/project.mk declares it as   <name>:app-xcode:<dir>   and may set, per part:
#   <name>_SCHEME       the shared scheme to build           (default: the part name)
#   <name>_SIM          simulator device name                (default: iPhone 17 Pro)
#   <name>_ASC_KEY_ID   App Store Connect API key id         (release)
#   <name>_ASC_ISSUER   App Store Connect issuer id          (release)
#   <name>_CHECK_LINT   0: <name>-check runs no SwiftLint and no compile check of its own; the project's own checks are
#                       prerequisites of <name>-check in make/local.mk (1.15)
#   <name>_PLATFORM     ios or macos                         (default: ios) (1.15)
# and with <name>_PLATFORM := macos, an app or a command line tool for the Mac (1.15):
#   <name>_DEST         the xcodebuild destination           (default: platform=macOS,arch=arm64)
#   <name>_PROCESS      the product and process name         (default: the scheme): dev launches it, logs follows it
#   <name>_DEV_ARGS     what dev passes to the product       (default: none)
# TARGET and PLATFORM are then macos unless given. archive and release (TestFlight) exist only with <name>_ASC_KEY_ID.
# These are read while this file loads, so they go in make/project.mk: make/local.mk is too late for them.
#
# Command line:  TARGET=ios|macos (build, default <name>_PLATFORM)
#
# The workspace or project is found in <dir>. Export options are read from <dir>/ExportOptions.plist.
# The App Store API key comes from keys/appstore-api-key through `secrets.sh with-file` as a temp file.

# app_xcode_mac part: non-empty for a part with <part>_PLATFORM := macos (1.15).
app_xcode_mac = $(filter macos,$($(1)_PLATFORM))
# app_xcode_macos part: non-empty when this run builds for macOS: a macos part unless TARGET=ios, an ios part with TARGET=macos.
app_xcode_macos = $(if $(call app_xcode_mac,$(1)),$(if $(filter ios,$(TARGET)),,macos),$(filter macos,$(TARGET)))

# GitHub Release assets, built on a Mac (since v8; reference/standard.md 4.12). The archive is <part>_PLATFORM (ios) unless
# PLATFORM is given on the command line or in the environment. A macos part archives through the internal <part>-archive-run,
# because its <part>-archive needs an App Store key (1.15). The debug symbols of the archive go in as <name>-<version>-<platform>-dSYMs.zip;
# for ios the TestFlight build number goes to the Release notes. No ipa in the Release (TestFlight is make <name>-release).
# The archive runs first unless NOBUILD=1.
app_xcode_release_assets = set -euo pipefail; $(call std_rel_begin,$(1),app-xcode,$(2)) plat=$(if $(filter file,$(origin PLATFORM)),$(if $(call app_xcode_mac,$(1)),macos,ios),$(PLATFORM)); cd "$(CURDIR)/$(2)"; \
  case "$$plat" in \
    ios | macos) \
      [ "$$(uname -s)" = Darwin ] || { echo "$(1): PLATFORM=$$plat is built on a Mac" >&2; exit 1; }; \
      $(if $(NOBUILD),,$(MAKE) -C "$(CURDIR)" --no-print-directory $(1)-archive$(if $(call app_xcode_mac,$(1)),-run) TARGET=$$plat;) \
      arch="$(CURDIR)/$(2)/build/$(1).xcarchive"; \
      [ -d "$$arch/dSYMs" ] || { echo "$(1): no $$arch/dSYMs: run make $(1)-archive" >&2; exit 1; }; \
      zipdir "$$arch/dSYMs" "$(1)-$$ver-$$plat-dSYMs.zip"; \
      if [ "$$plat" = ios ]; then \
        bn=$$(/usr/libexec/PlistBuddy -c 'Print :ApplicationProperties:CFBundleVersion' "$$arch/Info.plist"); \
        printf 'ios: TestFlight build %s (version %s)\n' "$$bn" "$$ver" >"$(CURDIR)/$(2)/release/$$ver.build-note"; \
      fi ;; \
    *) echo "$(1): PLATFORM=$$plat is not ios or macos" >&2; exit 1 ;; \
  esac; \
  $(std_rel_end_plat)

define kind_app-xcode
$(1)_SCHEME ?= $(1)
$(1)_SEC := $(CURDIR)/$(STD_BIN)/secrets.sh
$(1)_XREF := $(if $(wildcard $(2)/*.xcworkspace),-workspace $(firstword $(wildcard $(2)/*.xcworkspace)),-project $(firstword $(wildcard $(2)/*.xcodeproj)))
$(if $(filter-out ios macos,$($(1)_PLATFORM))$(word 2,$($(1)_PLATFORM)),$(error $(1)_PLATFORM := $($(1)_PLATFORM) in make/project.mk: use ios or macos))
ifeq ($(call app_xcode_mac,$(1)),macos)
$(1)_DEST ?= platform=macOS,arch=arm64
$(1)_BUILD_DEST = $(if $(call app_xcode_macos,$(1)),$$($(1)_DEST),generic/platform=iOS)
$(1)_PROCESS ?= $$($(1)_SCHEME)
$(if $(filter file,$(origin PLATFORM)),$(1)-release-assets: PLATFORM := macos)
else
$(1)_DEST := platform=iOS Simulator,name=$(or $($(1)_SIM),iPhone 17 Pro)
$(1)_BUILD_DEST := $(if $(filter macos,$(TARGET)),platform=macOS,generic/platform=iOS)
endif
.PHONY: $(1)-setup $(1)-dev $(1)-check $(1)-test $(1)-build $(1)-archive $(1)-archive-run $(1)-release $(1)-logs $(1)-version $(1)-clean $(1)-distclean

$(call std_verb,$(1),setup,setup,Resolve the Swift package dependencies)
$(1)-setup:
	@xcodebuild -resolvePackageDependencies $$($(1)_XREF) -scheme $$($(1)_SCHEME)

$(call std_verb,$(1),dev,dev,$(if $(call app_xcode_mac,$(1)),Build in Debug for this Mac then open the app or run the tool,Build for the simulator then install and launch it))
ifeq ($(call app_xcode_mac,$(1)),macos)
$(1)-dev:
	@xcodebuild build $$($(1)_XREF) -scheme $$($(1)_SCHEME) -configuration Debug -destination '$$($(1)_DEST)' -derivedDataPath $(2)/build/dd -quiet
	@p="$(2)/build/dd/Build/Products/Debug/$$($(1)_PROCESS)"; \
	if [ -d "$$$$p.app" ]; then open "$$$$p.app" $$(if $$($(1)_DEV_ARGS),--args $$($(1)_DEV_ARGS)); \
	elif [ -f "$$$$p" ] && [ -x "$$$$p" ]; then "$$$$p" $$($(1)_DEV_ARGS); \
	else echo "$(1): the build made no $$$$p.app and no $$$$p: set $(1)_PROCESS to the product name in make/project.mk" >&2; exit 1; fi
else
$(1)-dev:
	@set -euo pipefail; \
	xcrun simctl boot '$(or $($(1)_SIM),iPhone 17 Pro)' 2>/dev/null || true; \
	open -a Simulator; \
	xcodebuild build $$($(1)_XREF) -scheme $$($(1)_SCHEME) -destination '$$($(1)_DEST)' -derivedDataPath $(2)/build/dd; \
	app=$(2)/build/dd/Build/Products/Debug-iphonesimulator/$$($(1)_SCHEME).app; \
	xcrun simctl install booted "$$$$app"; \
	id=$$$$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$$$$app/Info.plist"); \
	xcrun simctl launch booted "$$$$id"
endif

$(call std_verb,$(1),check,test,$(if $(filter 0,$($(1)_CHECK_LINT)),The checks of make/local.mk,SwiftLint strict when a config and swiftlint exist then a compile check))
ifeq ($(strip $($(1)_CHECK_LINT)),0)
$(1)-check:
	@echo "$(1): $(1)_CHECK_LINT is 0: no SwiftLint or compile check besides make/local.mk"
else
$(1)-check:
	@set -euo pipefail; \
	if [ -f $(2)/.swiftlint.yml ] && command -v swiftlint >/dev/null 2>&1; then swiftlint lint --strict $(2); else echo "$(1): no swiftlint config or swiftlint, skipped"; fi; \
	xcodebuild build $$($(1)_XREF) -scheme $$($(1)_SCHEME) -destination '$$($(1)_DEST)' -derivedDataPath $(2)/build/dd -quiet
endif

$(call std_verb,$(1),test,test,Run the unit and UI tests on $(if $(call app_xcode_mac,$(1)),this Mac,the simulator))
$(1)-test:
	@xcodebuild test $$($(1)_XREF) -scheme $$($(1)_SCHEME) -destination '$$($(1)_DEST)' -derivedDataPath $(2)/build/dd -quiet

$(call std_verb,$(1),build,app,Compile in Release for TARGET ios or macos without signing$(if $(call app_xcode_mac,$(1)), (default macos)))
$(1)-build:
	@xcodebuild build $$($(1)_XREF) -scheme $$($(1)_SCHEME) -configuration Release -destination '$$($(1)_BUILD_DEST)' -derivedDataPath $(2)/build/dd CODE_SIGNING_ALLOWED=NO -quiet

$(if $(and $(call app_xcode_mac,$(1)),$(if $(strip $($(1)_ASC_KEY_ID)),,x)),,$(call std_extra,$(1),archive,release,Archive the Release build into build/ for the store))
ifeq ($(call app_xcode_mac,$(1))$(strip $($(1)_ASC_KEY_ID)),macos)
$(1)-archive $(1)-release:
	@echo "$(1): no App Store key: set $(1)_ASC_KEY_ID and $(1)_ASC_ISSUER in make/project.mk to archive and release to TestFlight" >&2; exit 1
# Internal, for release-assets: only the debug symbols are taken from this archive, so it needs no signing.
$(1)-archive-run:
	@xcodebuild archive $$($(1)_XREF) -scheme $$($(1)_SCHEME) -configuration Release -destination '$$($(1)_BUILD_DEST)' -derivedDataPath $(2)/build/dd -archivePath $(2)/build/$(1).xcarchive CODE_SIGNING_ALLOWED=NO -quiet
else
$(1)-archive-run: $(1)-archive
$(1)-archive:
	@xcodebuild archive $$($(1)_XREF) -scheme $$($(1)_SCHEME) -configuration Release -destination '$$($(1)_BUILD_DEST)' -archivePath $(2)/build/$(1).xcarchive -quiet

# Export the archive, then upload it to TestFlight with the App Store key handed over as a temp file.
$(if $(and $(call app_xcode_mac,$(1)),$(if $(strip $($(1)_ASC_KEY_ID)),,x)),,$(call std_verb,$(1),release,release,Archive export and upload to TestFlight with the App Store key))
$(1)-release:
	@$$(call std_confirm,production) && $(MAKE) --no-print-directory $(1)-archive
	@set -euo pipefail; $$(call std_confirm,production); \
	test -n "$($(1)_ASC_KEY_ID)" -a -n "$($(1)_ASC_ISSUER)" || { echo "$(1): set $(1)_ASC_KEY_ID and $(1)_ASC_ISSUER in make/project.mk"; exit 1; }; \
	test -f $(2)/ExportOptions.plist || { echo "$(1): $(2)/ExportOptions.plist is missing"; exit 1; }; \
	xcodebuild -exportArchive -archivePath $(2)/build/$(1).xcarchive -exportPath $(2)/build/export -exportOptionsPlist $(2)/ExportOptions.plist -quiet; \
	ipa=$$$$(ls $(2)/build/export/*.$(if $(and $(call app_xcode_mac,$(1)),$(call app_xcode_macos,$(1))),pkg,ipa) | sed -n 1p); \
	test -f "$$$$ipa" || { echo "$(1): no $(if $(and $(call app_xcode_mac,$(1)),$(call app_xcode_macos,$(1))),pkg,ipa) was exported"; exit 1; }; \
	$$(call std_confirm,production) && $$($(1)_SEC) with-file appstore-api-key -- sh -c 'd=$$$$(mktemp -d); trap "rm -rf \"$$$$d\"" EXIT; cp "$$$$1" "$$$$d/AuthKey_$($(1)_ASC_KEY_ID).p8"; API_PRIVATE_KEYS_DIR="$$$$d" xcrun altool --upload-app -f "$$$$2" --type $(if $(call app_xcode_macos,$(1)),$(if $(call app_xcode_mac,$(1)),macos,osx),ios) --apiKey "$($(1)_ASC_KEY_ID)" --apiIssuer "$($(1)_ASC_ISSUER)"' sh {} "$$$$ipa"
endif

$(call std_verb,$(1),logs,dev,$(if $(call app_xcode_mac,$(1)),Stream the unified log of the process on this Mac,Stream the log of the app from the booted simulator))
ifeq ($(call app_xcode_mac,$(1)),macos)
$(1)-logs:
	@/usr/bin/log stream --level debug --predicate 'process == "$$($(1)_PROCESS)"'
else
$(1)-logs:
	@xcrun simctl spawn booted log stream --level debug --predicate 'process == "$$($(1)_SCHEME)"'
endif

$(call std_verb,$(1),version,setup,Print the marketing version from the project)
$(1)-version:
	@cd $(2) && xcrun agvtool what-marketing-version -terse1

$(call std_release,$(1),app-xcode,$(2),app_xcode_release_assets,)

$(call std_verb,$(1),clean,dev,Clean the Xcode build and remove build output)
$(1)-clean:
	@xcodebuild clean $$($(1)_XREF) -scheme $$($(1)_SCHEME) -derivedDataPath $(2)/build/dd -quiet >/dev/null 2>&1 || true; rm -rf "$(2)/build"

$(call std_verb,$(1),distclean,dev,Remove the build output and a local DerivedData and keep release/)
$(1)-distclean: $(1)-clean
	@rm -rf "$(2)/DerivedData"
endef
