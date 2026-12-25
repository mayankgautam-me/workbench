# project-standard v1.21 (managed: refresh with the project-standard skill, put project changes in make/local.mk)
#
# Kind app-electron: an Electron desktop app, packaged by electron-builder or Electron Forge through the scripts of its own
# package.json (since 1.17).
#
# make/project.mk declares it as   <name>:app-electron:<dir>   and may set, per part:
#   <name>_CHECK       the scripts make <name>-check runs, in order    (default: check, else lint and typecheck; then test)
#   <name>_DIST        the script that writes the installers           (default: the first of dist, make, package)
#   <name>_DIST_ARGS   arguments for it                                (default: none)
#   <name>_OUT         folders the installers land in, relative to <dir> (default: release dist out/make; searched at any depth)
#   <name>_TEST_FLAG   the test runner's flag for TEST=<pattern>       (default: -t)
#   <name>_CI_PATHS    more folders whose change runs its CI job: the workspace packages it uses (read by scaffold.sh)
#   <name>_PLATFORMS   of macos linux windows (default: macos) (1.21)
#   <name>_APPS        where macos-install copies the app               (default: /Applications)
#
# Per platform (1.21): make <part>-<platform>-<verb>: dev, run (the unpacked app in <name>_OUT, else build then the start
# script), build, package (the release-assets installers) and on macos install and logs. make <part>-script SCRIPT=<name>
# runs any other script of package.json.
#
# The package manager comes from the lockfile (npm, pnpm or Bun), the part's own or, for a workspace member, the project root's:
# see "JavaScript packages" in common.mk. Electron downloads its binary in a postinstall script: Bun runs one only for the
# packages in trustedDependencies of the package.json that holds the lockfile, so electron belongs there. Outside CI,
# setup downloads the binary itself when it is missing (node <electron package>/install.js) (1.21).
#
# Signing, when the production secrets exist (else the build is unsigned and says so), in the names electron-builder reads:
#   macOS     the Developer ID of the keychain; notarised with keys/appstore-api-key, APPLE_API_KEY (the key id) and
#             APPLE_API_ISSUER. The key is handed over as a temp file: APPLE_API_KEY is then its path and APPLE_API_KEY_ID the id
#   Windows   keys/windows-codesign as a temp file in WIN_CSC_LINK, WINDOWS_CERT_PASSWORD (staging) in WIN_CSC_KEY_PASSWORD
# The build never sees the GitHub token: electron-builder publishes on its own when it finds one on a tag, and make does that.
# An Electron Forge project reads the same variables in its forge config.
#
# Version: "version" in <dir>/package.json, set by make <name>-bump. There is no store upload: the installers are the files of
# the GitHub Release.

# GitHub Release assets, one set per PLATFORM, each built on its own host (reference/standard.md 4.12):
#   macos                     <name>-<version>-macos[-arm64|-x64|-universal].dmg and .zip
#   linux-amd64, linux-arm64  <name>-<version>-linux-<arch>.AppImage, .deb, .rpm
#   windows-x64, windows-arm64 (Git Bash)  <name>-<version>-windows-<arch>.exe, .msi
# NOBUILD=1 collects what is already built. Only files newer than the start of the build count when it builds, so an installer
# of an earlier version in the same folder is never attached.
app_electron_release_assets = set -euo pipefail; $(call std_rel_begin,$(1),app-electron,$(2)) cd "$(CURDIR)/$(2)"; \
  script="$($(1)_DIST)"; has() { $(call std_node_has,$(2),$$1); }; \
  if [ -z "$$script" ]; then for s in dist make package; do if has "$$s"; then script=$$s; break; fi; done; fi; \
  [ -n "$$script" ] && has "$$script" || { echo "$(1): no dist, make or package script in $(2)/package.json: add the one that writes the installers, or name it in $(1)_DIST" >&2; exit 1; }; \
  mark="$(CURDIR)/$(2)/release/.build-start"; mkdir -p "$(CURDIR)/$(2)/release"; \
  $(if $(NOBUILD),rm -f "$$mark",touch "$$mark"; sleep 1); \
  build() { env -u GH_TOKEN -u GITHUB_TOKEN "$$@" $($(1)_RUN) "$$script"$(if $($(1)_DIST_ARGS), $(call std_node_sep,$(2)) $($(1)_DIST_ARGS)); }; \
  case "$$plat" in \
    macos) \
      [ "$$(uname -s)" = Darwin ] || { echo "$(1): PLATFORM=macos is built on a Mac" >&2; exit 1; }; \
      exts="dmg zip"; \
      $(if $(NOBUILD),,$(if $(call std_has_env,production),build $(strip $(call std_apple_prefix)) sh -c 'if [ -n "$${APPLE_API_KEY_PATH:-}" ]; then APPLE_API_KEY_ID="$${APPLE_API_KEY:-}"; APPLE_API_KEY="$$APPLE_API_KEY_PATH"; export APPLE_API_KEY APPLE_API_KEY_ID; fi; exec "$$@"' sh,echo "$(1): no production secrets: the macOS build is unsigned and not notarised" >&2; build env -u SOPS_AGE_KEY CSC_IDENTITY_AUTO_DISCOVERY=false);) ;; \
    linux-amd64 | linux-arm64) \
      [ "$$(uname -s)" = Linux ] || { echo "$(1): PLATFORM=$$plat is built on a Linux runner (its CI job)" >&2; exit 1; }; \
      exts="AppImage deb rpm"; $(if $(NOBUILD),,build env -u SOPS_AGE_KEY;) ;; \
    windows-x64 | windows-arm64 | windows) \
      case "$$(uname -s)" in MINGW* | MSYS* | CYGWIN*) ;; *) echo "$(1): PLATFORM=$$plat is built under Git Bash on Windows" >&2; exit 1 ;; esac; \
      exts="exe msi"; \
      $(if $(NOBUILD),,if [ -f "$(SECRETS_DIR)/$(PROJECT)/keys/windows-codesign.sops" ]; then build bash "$(CURDIR)/$(STD_BIN)/secrets.sh" exec --env staging -- bash "$(CURDIR)/$(STD_BIN)/secrets.sh" with-file windows-codesign -- bash -c 'WIN_CSC_LINK="$$(cygpath -w "$$1")"; WIN_CSC_KEY_PASSWORD="$${WINDOWS_CERT_PASSWORD:-}"; export WIN_CSC_LINK WIN_CSC_KEY_PASSWORD; shift; exec "$$@"' sh {}; else echo "$(1): no keys/windows-codesign in the secrets: the Windows build is unsigned" >&2; build env -u SOPS_AGE_KEY; fi;) ;; \
    *) echo "$(1): PLATFORM=$$plat is not one of macos linux-amd64 linux-arm64 windows-x64 windows-arm64" >&2; exit 1 ;; \
  esac; \
  n=0; list="$$(mktemp)"; trap 'rm -f "$$list"' EXIT; \
  for d in $($(1)_OUT); do [ -d "$$d" ] || continue; for e in $$exts; do \
    find "$$d" -type f -name "*.$$e" ! -path '*-unpacked/*' ! -path '*.app/*' ! -path '*/node_modules/*' ! -path 'release/[0-9]*/*'; \
  done; done | sort -u >"$$list"; \
  while IFS= read -r f; do \
    if [ -f "$$mark" ] && ! [ "$$f" -nt "$$mark" ]; then continue; fi; \
    b=$$(basename "$$f"); e=$$(printf '%s' "$$b" | awk -F. '{ print $$NF }'); a=''; \
    case "$$plat" in macos) case "$$b" in *universal*) a=-universal ;; *arm64*) a=-arm64 ;; *x64*) a=-x64 ;; esac ;; esac; \
    name="$(1)-$$ver-$$plat$$a.$$e"; \
    [ ! -e "$$out/$$name" ] || { echo "$(1): two files would be $$name (one is $$f): give them different architectures in their names, or clean the output first" >&2; exit 1; }; \
    need "$$f" "$$name"; n=$$((n + 1)); \
  done <"$$list"; rm -f "$$mark"; \
  [ "$$n" -gt 0 ] || { echo "$(1): no installer ($$exts) in $($(1)_OUT) of $(2): does the $$script script write one for $$plat? A packaging config that writes into release/<version> needs another folder: make keeps the release files there" >&2; exit 1; }; \
  $(std_rel_end_plat)

# The product name of the app, read in the part's folder.
app_electron_name = node -p "const p = require('./package.json'); p.productName || (p.build && p.build.productName) || p.name"

# Download Electron's binary when its package is installed without it (not in CI: the builds there fetch their own).
app_electron_binary = if [ -z "$${CI:-}" ]; then for d in "$(CURDIR)/$(2)/node_modules/electron" "$(CURDIR)/node_modules/electron"; do \
  if [ -f "$$d/install.js" ]; then [ -d "$$d/dist" ] || { echo "$(1): downloading the Electron binary"; ( cd "$$d" && node install.js ); } || exit 1; break; fi; done; fi

# The commands of one platform of the part (part, dir, platform).
define app_electron_platform
$(call std_platform,$(1),$(3),dev,Run the dev script on $(3),)
$(call std_platform,$(1),$(3),build,Run the build script on $(3) (unsigned),)
$(call std_platform_h,$(1),$(3),run,Start the unpacked $(3) app of $(1)_OUT or else build and run the start script)
$(1)-$(3)-run:
	@$$(call std_host,$(3)) set -euo pipefail; cd $(2); app=''; \
	for d in $$($(1)_OUT); do [ -d "$$$$d" ] || continue; \
	  app=$$$$($(if $(filter macos,$(3)),find "$$$$d" -maxdepth 2 -type d -name '*.app',$(if $(filter linux,$(3)),find "$$$$d" -maxdepth 2 -type f -path '*linux*-unpacked/*' -name "$$$$(node -p "require('./package.json').name")",find "$$$$d" -maxdepth 2 -type f -path '*win*-unpacked/*' -name '*.exe' ! -name elevate.exe)) | sed -n 1p); \
	  [ -z "$$$$app" ] || break; done; \
	if [ -n "$$$$app" ]; then echo "$(1): starting $$$$app"; $(if $(filter macos,$(3)),open "$$$$app","./$$$$app"); \
	elif $$(call std_node_has,$(2),start); then if $$(call std_node_has,$(2),build); then CSC_IDENTITY_AUTO_DISCOVERY=false $$($(1)_RUN) build; fi; $$($(1)_RUN) start; \
	else echo "$(1): no unpacked app in $$($(1)_OUT) and no start script: make $(1)-$(3)-package first" >&2; exit 1; fi
$(call std_platform_h,$(1),$(3),package,Run the installer script and collect the $(3) files into release/)
$(1)-$(3)-package:
	@$$(call std_host,$(3)) $$(MAKE) --no-print-directory $(1)-release-assets PLATFORM=$(if $(filter macos,$(3)),macos,$(if $(filter windows,$(3)),windows,$$(STD_HOST_PLATFORM)))
	@echo "$(1): the $(3) files are in $(2)/release/<version>"
ifeq ($(3),macos)
$(call std_platform_h,$(1),macos,install,Package then copy the app to $(1)_APPS)
$(1)-macos-install:
	@$$(call std_host,macos) $$(MAKE) --no-print-directory $(1)-macos-package
	@set -euo pipefail; cd $(2); app=''; for d in $$($(1)_OUT); do [ -d "$$$$d" ] || continue; app=$$$$(find "$$$$d" -maxdepth 2 -type d -name '*.app' | sed -n 1p); [ -z "$$$$app" ] || break; done; \
	$$(call std_mac_install,$(1),$$($(1)_APPS))
$(call std_platform_h,$(1),macos,logs,Stream the unified log of the app on this Mac)
$(1)-macos-logs:
	@$$(call std_host,macos) cd $(2) && n=$$$$($$(app_electron_name)) && /usr/bin/log stream --level debug --predicate "process == \"$$$$n\""
endif

endef

define kind_app-electron
$(1)_SEC := $(CURDIR)/$(STD_BIN)/secrets.sh
$(1)_RUN ?= $$(call std_node_run,$(2))
$(1)_OUT ?= release dist out/make
$(1)_TEST_FLAG ?= -t
$(1)_APPS ?= /Applications
$(eval $(1)_PLATFORMS ?= macos)
$(if $(filter-out macos linux windows,$($(1)_PLATFORMS)),$(error $(1)_PLATFORMS: app-electron has macos linux windows))
.PHONY: $(1)-doctor $(1)-setup $(1)-dev $(1)-stop $(1)-check $(1)-test $(1)-format $(1)-build $(1)-script $(1)-version $(1)-clean $(1)-distclean

$(call std_verb,$(1),doctor,setup,Check the package manager and the installed packages and Electron itself read only)
$(1)-doctor:
	@bad=0; $(STD_LIB); pm=$$(call std_node_pm,$(2)); \
	if [ -f $(2)/package.json ]; then log_ok "$(1): $(2)/package.json"; else log_err "$(1): no package.json in $(2)"; bad=1; fi; \
	for t in node $$$$pm; do \
	  if command -v $$$$t >/dev/null 2>&1; then log_ok "$(1): $$$$t"; else log_err "$(1): $$$$t not found: pin it in mise.toml, then mise install"; bad=1; fi; \
	done; \
	if ( $$(call std_node_ready,$(1),$(2)) ); then log_ok "$(1): packages installed"; else log_warn "$(1): packages missing or older than the lockfile: make $(1)-setup"; fi; \
	e=""; for d in "$(CURDIR)/$(2)" "$(CURDIR)"; do if [ -d "$$$$d/node_modules/electron" ]; then e="$$$$d/node_modules/electron"; break; fi; done; \
	if [ -n "$$$$e" ] && [ ! -d "$$$$e/dist" ]; then log_warn "$(1): the Electron binary is not downloaded: make $(1)-setup downloads it (or name electron in trustedDependencies and install again)"; fi; \
	exit $$$$bad

$(call std_verb,$(1),setup,setup,Install the packages with the package manager of the lockfile (npm or pnpm or Bun))
$(1)-setup:
	@$$(call std_node_setup,$(2))
	@$$(call app_electron_binary,$(1),$(2))

$(call std_ready,$(1),$(2),std_node_ready,dev check test format build script $(addsuffix -run,$($(1)_PLATFORMS)))
# release-assets builds too, unless NOBUILD=1 (then it only collects what is built)
$(1)-release-assets: $$(if $$(NOBUILD),,$(1)-ready)

$(call std_verb,$(1),dev,dev,Run the dev script: the app in development)
$(1)-dev:
	@test "$(ENV)" = local || { echo "$(1)-dev runs locally, drop ENV=$(ENV)"; exit 1; }; cd $(2) && $$(call std_dev_record,node_modules/.std-dev.pid) && exec $$($(1)_RUN) dev

$(call std_verb,$(1),stop,dev,Stop the dev script that this part's dev started)
$(1)-stop:
	@$$(call std_dev_stop,$(1),$(2)/node_modules/.std-dev.pid,)

# CI=1: vitest and its kin run once instead of watching the files when make runs in a terminal.
$(call std_verb,$(1),check,test,Run the check scripts of package.json: check or else lint and typecheck; then test)
$(1)-check:
	@set -euo pipefail; has() { $$(call std_node_has,$(2),$$$$1); }; \
	list="$$($(1)_CHECK)"; given="$$$$list"; \
	if [ -z "$$$$list" ]; then if has check; then list="check test"; else list="lint typecheck test"; fi; fi; \
	ran=0; cd $(2); \
	for s in $$$$list; do \
	  if has "$$$$s"; then printf '> %s: %s\n' "$(1)" "$$$$s"; CI=1 $$($(1)_RUN) "$$$$s"; ran=1; \
	  elif [ -n "$$$$given" ]; then echo "$(1): $(1)_CHECK names $$$$s and $(2)/package.json has no such script" >&2; exit 1; fi; \
	done; \
	[ "$$$$ran" = 1 ] || { echo "$(1): none of the scripts $$$$list is in $(2)/package.json: add one, or name yours in $(1)_CHECK (make/project.mk)" >&2; exit 1; }

$(call std_verb,$(1),test,test,Run the test script once with TEST=pattern for one test)
$(1)-test:
	@set -euo pipefail; if $$(call std_node_has,$(2),test); then cd $(2) && CI=1 $$($(1)_RUN) test$(if $(TEST), $$(call std_node_sep,$(2)) $$($(1)_TEST_FLAG) "$$$$TEST"); \
	else echo "$(1): no test script in $(2)/package.json, no unit tests"; fi

$(call std_verb,$(1),format,test,Rewrite formatting with the format or fmt script)
$(1)-format:
	@set -euo pipefail; for s in format fmt; do \
	  if $$(call std_node_has,$(2),$$$$s); then cd $(2); $$($(1)_RUN) $$$$s; exit 0; fi; \
	done; echo "$(1): no format script in $(2)/package.json, nothing to format"

$(call std_verb,$(1),build,app,Run the build script: the app for this machine (unsigned))
$(1)-build:
	@set -euo pipefail; if $$(call std_node_has,$(2),build); then cd $(2) && CSC_IDENTITY_AUTO_DISCOVERY=false $$($(1)_RUN) build; else echo "$(1): no build script in $(2)/package.json, nothing to build"; fi

# SCRIPT reaches the shell through its environment, never as text make pastes into the recipe.
$(call std_extra,$(1),script,dev,Run any other script of package.json: SCRIPT=<name>)
$(1)-script:
	@$$(call std_need,SCRIPT) && cd $(2) && $$($(1)_RUN) "$$$$SCRIPT"

$(call std_verb,$(1),version,release,App version from $(2)/package.json)
$(1)-version:
	@printf '%s %s\n' "$(1)" "$$$$($$(STD_RELEASE) version --part $(1) --kind app-electron --part-dir $(2) 2>/dev/null || echo 'none yet (make $(1)-bump sets it)')"

$(call std_release,$(1),app-electron,$(2),app_electron_release_assets,)

$(foreach q,$($(1)_PLATFORMS),$(call app_electron_platform,$(1),$(2),$(q)))

$(call std_verb,$(1),clean,dev,Remove the build output)
$(1)-clean:
	@cd $(2) && for d in $$($(1)_OUT); do case "$$$$d" in "" | . | /* | *..*) echo "$(1): $(1)_OUT: $$$$d is not a folder inside $(2)" >&2; exit 1 ;; esac; rm -rf "./$$$$d"; done

$(call std_verb,$(1),distclean,dev,Remove the build output and the installed packages)
$(1)-distclean: $(1)-clean
	@$$(call std_node_distclean,$(2))
endef
