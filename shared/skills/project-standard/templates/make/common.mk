# project-standard v1.26 (managed: refresh with the project-standard skill, put project changes in make/local.mk)
#
# The stage commands, the same in every project. GNU make 3.81 compatible (macOS /usr/bin/make):
# no .ONESHELL, .SHELLFLAGS, $(file), .RECIPEPREFIX, undefine, != or ::=.
#
# Order in this file: variables, guard and fan-out macros, help registration, kinds and parts,
# root targets, then make/local.mk. Recipe lines below start with a tab.

SHELL := /bin/bash
.DEFAULT_GOAL := help

# --- variables ---------------------------------------------------------------------------------

# A stray ENV from the shell (a POSIX startup-file variable) must not break make: ignore it unless valid.
ifeq ($(origin ENV),environment)
ifeq ($(filter local staging production,$(ENV)),)
ENV := local
endif
endif
ENV ?= local
ifeq ($(filter local staging production,$(ENV)),)
$(error ENV=$(ENV) is not valid: use local, staging or production)
endif

CONFIRM ?=
PART ?=
STD_TOOLCHAINS ?= $(HOME)/.toolchains
STD_CONFIG ?= $(HOME)/.config/project-standard
STD_BIN ?= make/bin
SECRETS_SCHEMA ?= $(CURDIR)/secrets.schema
# OTA_BUCKET belongs to the project (make/project.mk): each project has its own Cloudflare token and
# account, and CI reads project.mk, never the user config. A value in config.mk (v5 and earlier) is ignored.
STD_OTA_BUCKET_PROJECT := $(OTA_BUCKET)
# CI_TEMPLATES_REPO set in make/project.mk wins over the user config (1.7).
STD_CI_TEMPLATES_REPO_PROJECT := $(CI_TEMPLATES_REPO)
# KICAD_LIBRARY_PROJECT (owner/name of the shared KiCad library) set in make/project.mk wins over the user config too.
STD_KICAD_LIBRARY_PROJECT_P := $(KICAD_LIBRARY_PROJECT)
# (a sub-make reads both from its parent's environment, with the parent's word for where they came from)
STD_KICAD_LIBRARY_PROJECT_FROM := $(if $(filter file,$(origin KICAD_LIBRARY_PROJECT)),make/project.mk,$(if $(filter environment,$(origin KICAD_LIBRARY_PROJECT)),$(or $(STD_KICAD_LIBRARY_PROJECT_FROM),environment),$(origin KICAD_LIBRARY_PROJECT)))
# ALTIUM_LIBRARY_PROJECT (owner/name of the shared Altium library, the submodule of an altium part) the same way (1.4).
STD_ALTIUM_LIBRARY_PROJECT_P := $(ALTIUM_LIBRARY_PROJECT)
STD_ALTIUM_LIBRARY_PROJECT_FROM := $(if $(filter file,$(origin ALTIUM_LIBRARY_PROJECT)),make/project.mk,$(if $(filter environment,$(origin ALTIUM_LIBRARY_PROJECT)),$(or $(STD_ALTIUM_LIBRARY_PROJECT_FROM),environment),$(origin ALTIUM_LIBRARY_PROJECT)))
# DOCKER_REGISTRY follows the project's owner like the secrets repo (ghcr.io/<owner, lowercase>). A value from
# make/project.mk or the environment wins; the user config's is its own owner's and never reaches another owner's project.
STD_P_DOCKER_REGISTRY := $(DOCKER_REGISTRY)
STD_P_DOCKER_REGISTRY_FROM := $(origin DOCKER_REGISTRY)
STD_P_DOCKER_REGISTRY_PARENT := $(STD_DOCKER_REGISTRY_FROM)
DOCKER_REGISTRY :=
# The secrets repo follows the project's GitHub owner (1.8). SECRETS_DIR and SECRETS_REMOTE from make/project.mk or
# the environment, and GITHUB_OWNER from the environment, are captured with their origin and cleared, so what config.mk
# sets is known apart (config.mk assigns with :=); all three are resolved below. The command line wins over everything.
STD_P_GITHUB_OWNER := $(GITHUB_OWNER)
STD_P_GITHUB_OWNER_FROM := $(origin GITHUB_OWNER)
STD_P_SECRETS_DIR := $(SECRETS_DIR)
STD_P_SECRETS_DIR_FROM := $(origin SECRETS_DIR)
STD_P_SECRETS_REMOTE := $(SECRETS_REMOTE)
STD_P_SECRETS_REMOTE_FROM := $(origin SECRETS_REMOTE)
GITHUB_OWNER :=
SECRETS_DIR :=
SECRETS_REMOTE :=
-include $(STD_CONFIG)/config.mk
STD_CONFIG_OWNER := $(GITHUB_OWNER)
STD_CONFIG_SECRETS_DIR := $(SECRETS_DIR)
STD_CONFIG_SECRETS_REMOTE := $(SECRETS_REMOTE)
STD_CONFIG_DOCKER_REGISTRY := $(DOCKER_REGISTRY)
ifneq ($(OTA_BUCKET),$(STD_OTA_BUCKET_PROJECT))
$(warning OTA_BUCKET in $(STD_CONFIG)/config.mk is ignored since project-standard v6: set OTA_BUCKET in make/project.mk and remove it from config.mk)
OTA_BUCKET := $(STD_OTA_BUCKET_PROJECT)
endif
# GITHUB_OWNER is the GitHub account (a User, or an Org) that owns the project's repos: <owner>/<project> and
# <owner>/secrets are private. It is the project's own owner (1.8): in GitHub Actions GITHUB_REPOSITORY_OWNER (or the
# owner part of GITHUB_REPOSITORY), else the owner of the git remote origin when it is on github.com
# (https://github.com/<owner>/<repo>, git@github.com:<owner>/<repo>, ssh://git@github.com/<owner>/<repo>), else, with
# no GitHub origin yet, the user config's (~/.config/project-standard/config.mk), else the environment's. git runs
# once per make run (a sub-make reads the exported result), and only when the project root holds .git (a folder, or
# a worktree's file); without one there is simply no origin.
# STD_OWNER_FROM says where it came from (ci, origin, config); the user config's owner is the default owner.
# The same call gives the repository's name, STD_ORIGIN_REPO (without .git): the images' source label links to it.
ifeq ($(origin STD_ORIGIN_OWNER),undefined)
STD_ORIGIN_SLUG := $(if $(wildcard $(CURDIR)/.git),$(shell git remote get-url origin 2>/dev/null | sed -n -E 's%^(https?://([^@/]*@)?github\.com/|ssh://git@github\.com/|git@github\.com:)([A-Za-z0-9][A-Za-z0-9-]*)/([A-Za-z0-9._-]+)/?$$%\3 \4%p' | awk '{ sub(/\.git$$/, "", $$2); print tolower($$1), $$2 }'))
STD_ORIGIN_OWNER := $(word 1,$(STD_ORIGIN_SLUG))
STD_ORIGIN_REPO := $(word 2,$(STD_ORIGIN_SLUG))
endif
STD_ORIGIN_REPO ?=
export STD_ORIGIN_OWNER STD_ORIGIN_REPO
ifeq ($(strip $(STD_CONFIG_OWNER)),)
ifeq ($(STD_P_GITHUB_OWNER_FROM),environment)
STD_CONFIG_OWNER := $(STD_P_GITHUB_OWNER)
endif
endif
STD_CI_OWNER := $(or $(GITHUB_REPOSITORY_OWNER),$(if $(findstring /,$(GITHUB_REPOSITORY)),$(firstword $(subst /, ,$(GITHUB_REPOSITORY)))))
ifneq ($(strip $(STD_CI_OWNER)),)
GITHUB_OWNER := $(STD_CI_OWNER)
STD_OWNER_FROM := ci
else ifneq ($(strip $(STD_ORIGIN_OWNER)),)
GITHUB_OWNER := $(STD_ORIGIN_OWNER)
STD_OWNER_FROM := origin
else
GITHUB_OWNER := $(STD_CONFIG_OWNER)
STD_OWNER_FROM := $(if $(strip $(STD_CONFIG_OWNER)),config)
endif
ifeq ($(origin GITHUB_OWNER),command line)
STD_OWNER_FROM := command line
# config.mk could not set it: read the default owner from the file itself
STD_CONFIG_OWNER := $(shell sed -n -E 's/^[[:space:]]*GITHUB_OWNER[[:space:]]*[:?]?=[[:space:]]*([^[:space:]]*).*/\1/p' "$(STD_CONFIG)/config.mk" 2>/dev/null | tail -n 1)
endif
# One secrets repo per owner (reference/standard.md 5.1), the same rule for every owner: SECRETS_DIR ~/.secrets-<owner>,
# SECRETS_REMOTE https://github.com/<owner>/secrets.git. The environment or make/project.mk win (a last-resort override;
# write it with ?= so CI's SECRETS_DIR still wins). The user config's SECRETS_REMOTE is its own owner's repo and never
# reaches a project of another owner; its SECRETS_DIR is used only when there is no owner at all (else ~/.secrets, as
# before 1.8). SECRETS_DEFAULT_DIR is the user config's owner's checkout, the first place a new secrets repo copies the
# Macs' recipients from (make secrets-init); secrets.sh then looks at the other ~/.secrets-* on this Mac.
STD_SAME_OWNER := $(if $(filter-out $(STD_CONFIG_OWNER),$(GITHUB_OWNER)),,1)
SECRETS_DEFAULT_DIR ?= $(if $(strip $(STD_CONFIG_OWNER)),$(HOME)/.secrets-$(strip $(STD_CONFIG_OWNER)))
ifneq ($(strip $(if $(filter environment file,$(STD_P_SECRETS_DIR_FROM)),$(STD_P_SECRETS_DIR))),)
SECRETS_DIR := $(STD_P_SECRETS_DIR)
else ifneq ($(strip $(GITHUB_OWNER)),)
SECRETS_DIR := $(HOME)/.secrets-$(strip $(GITHUB_OWNER))
else
SECRETS_DIR := $(or $(STD_CONFIG_SECRETS_DIR),$(HOME)/.secrets)
endif
ifneq ($(strip $(if $(filter environment file,$(STD_P_SECRETS_REMOTE_FROM)),$(STD_P_SECRETS_REMOTE))),)
SECRETS_REMOTE := $(STD_P_SECRETS_REMOTE)
else ifneq ($(and $(STD_SAME_OWNER),$(strip $(STD_CONFIG_SECRETS_REMOTE))),)
SECRETS_REMOTE := $(STD_CONFIG_SECRETS_REMOTE)
else ifneq ($(strip $(GITHUB_OWNER)),)
SECRETS_REMOTE := https://github.com/$(GITHUB_OWNER)/secrets.git
else
SECRETS_REMOTE :=
endif
# std_lc TEXT: TEXT in lowercase (no shell; ghcr.io refuses capitals in an image name).
std_lc = $(subst A,a,$(subst B,b,$(subst C,c,$(subst D,d,$(subst E,e,$(subst F,f,$(subst G,g,$(subst H,h,$(subst I,i,$(subst J,j,$(subst K,k,$(subst L,l,$(subst M,m,$(subst N,n,$(subst O,o,$(subst P,p,$(subst Q,q,$(subst R,r,$(subst S,s,$(subst T,t,$(subst U,u,$(subst V,v,$(subst W,w,$(subst X,x,$(subst Y,y,$(subst Z,z,$(1)))))))))))))))))))))))))))
# DOCKER_REGISTRY: make/project.mk or the environment, else the user config's when the project is its owner's, else
# ghcr.io/<owner> (lowercase). STD_DOCKER_REGISTRY_FROM says which (doctor prints it).
ifneq ($(strip $(if $(filter environment file command line,$(STD_P_DOCKER_REGISTRY_FROM)),$(STD_P_DOCKER_REGISTRY))),)
DOCKER_REGISTRY := $(STD_P_DOCKER_REGISTRY)
STD_DOCKER_REGISTRY_FROM := $(if $(filter file,$(STD_P_DOCKER_REGISTRY_FROM)),make/project.mk,$(if $(filter environment,$(STD_P_DOCKER_REGISTRY_FROM)),$(or $(STD_P_DOCKER_REGISTRY_PARENT),environment),$(STD_P_DOCKER_REGISTRY_FROM)))
else ifneq ($(and $(STD_SAME_OWNER),$(strip $(STD_CONFIG_DOCKER_REGISTRY))),)
DOCKER_REGISTRY := $(STD_CONFIG_DOCKER_REGISTRY)
STD_DOCKER_REGISTRY_FROM := config
else ifneq ($(strip $(GITHUB_OWNER)),)
DOCKER_REGISTRY := ghcr.io/$(call std_lc,$(strip $(GITHUB_OWNER)))
STD_DOCKER_REGISTRY_FROM := owner
else
DOCKER_REGISTRY :=
STD_DOCKER_REGISTRY_FROM :=
endif
# KICAD_LIBRARY_PROJECT (owner/name): make/project.mk, else the user config, else <owner>/kicad-library. ci-setup puts
# the KiCad deploy key there; a hardware part with <part>_LIBRARY := local needs none.
ifneq ($(strip $(STD_KICAD_LIBRARY_PROJECT_P)),)
KICAD_LIBRARY_PROJECT := $(strip $(STD_KICAD_LIBRARY_PROJECT_P))
else ifneq ($(strip $(KICAD_LIBRARY_PROJECT)),)
STD_KICAD_LIBRARY_PROJECT_FROM := config
else
KICAD_LIBRARY_PROJECT := $(if $(strip $(GITHUB_OWNER)),$(strip $(GITHUB_OWNER))/kicad-library)
STD_KICAD_LIBRARY_PROJECT_FROM := owner
endif
# ALTIUM_LIBRARY_PROJECT (owner/name): make/project.mk, else the user config, else <owner>/altium-library. An altium
# part's setup adds it as the submodule ALTIUM_LIBRARY; ci-setup puts the Altium deploy key there (1.4).
ifneq ($(strip $(STD_ALTIUM_LIBRARY_PROJECT_P)),)
ALTIUM_LIBRARY_PROJECT := $(strip $(STD_ALTIUM_LIBRARY_PROJECT_P))
else ifneq ($(strip $(ALTIUM_LIBRARY_PROJECT)),)
STD_ALTIUM_LIBRARY_PROJECT_FROM := config
else
ALTIUM_LIBRARY_PROJECT := $(if $(strip $(GITHUB_OWNER)),$(strip $(GITHUB_OWNER))/altium-library)
STD_ALTIUM_LIBRARY_PROJECT_FROM := owner
endif
# CI_TEMPLATES_REPO (owner/name) is the repository of the reusable workflows, independent of GITHUB_OWNER (1.7):
# make/project.mk, else the user config, else the public mayankgautam-me/ci-templates. CI_TEMPLATES_PROJECT is ignored.
ifneq ($(strip $(STD_CI_TEMPLATES_REPO_PROJECT)),)
CI_TEMPLATES_REPO := $(STD_CI_TEMPLATES_REPO_PROJECT)
endif
CI_TEMPLATES_REPO ?= mayankgautam-me/ci-templates
PORT_BASE ?= 8000

ifeq ($(strip $(PROJECT)),)
$(error PROJECT is not set: put PROJECT := <name> in make/project.mk)
endif

export PROJECT PORT_BASE SECRETS_DIR SECRETS_DEFAULT_DIR STD_CONFIG SECRETS_REMOTE GITHUB_OWNER STD_OWNER_FROM STD_CONFIG_OWNER OTA_BUCKET DOCKER_REGISTRY
export STD_DOCKER_REGISTRY_FROM KICAD_LIBRARY_PROJECT STD_KICAD_LIBRARY_PROJECT_FROM
export ALTIUM_LIBRARY_PROJECT STD_ALTIUM_LIBRARY_PROJECT_FROM
export CI_TEMPLATES_REPO STD_TOOLCHAINS SECRETS_SCHEMA

STD_LIB := . $(STD_BIN)/lib.sh
# Whether a smoke check of ENV goes through Cloudflare Access: staging or production, with the Access service token declared in
# secrets.schema (CF_ACCESS_CLIENT_ID). Then the smoke runs under secrets.sh exec so smoke_get can send it; otherwise as before.
std_smoke_access = $(and $(filter staging production,$(ENV)),$(shell grep -qE '^CF_ACCESS_CLIENT_ID[[:space:]]' secrets.schema 2>/dev/null && echo yes))
STD_SECRETS := bash $(STD_BIN)/secrets.sh
STD_CF := bash $(STD_BIN)/cf.sh
STD_LC := bash $(STD_BIN)/lc.sh
# toolchain.sh: the usage record, the installed ledger, make teardown and make prune. Absolute, with the project root named,
# because the kinds call it from inside a part's folder (since v17).
STD_TC := STD_PROJECT_DIR="$(CURDIR)" bash $(CURDIR)/$(STD_BIN)/toolchain.sh
STD_RELEASE := bash $(STD_BIN)/release.sh
# the same, absolute: the helpers of the app kinds cd into their part before they call it (since v8)
STD_RELEASE_ABS := bash $(CURDIR)/$(STD_BIN)/release.sh
# The platform a release-assets or github-release run builds (since v8): macos on a Mac, linux-amd64 or linux-arm64
# on Linux, windows under Git Bash. A CI job sets PLATFORM in its variables; a Mac also builds ios and android
# (PLATFORM=ios FORCE=1 make <part>-github-release). See reference/standard.md 4.12.
STD_HOST_PLATFORM := $(shell $(STD_RELEASE) host-platform)
PLATFORM ?= $(STD_HOST_PLATFORM)
# std_has_env ENV: the env file of ENV exists in the secrets repo on this machine (names are not checked here).
std_has_env = $(wildcard $(SECRETS_DIR)/$(PROJECT)/$(1).env.sops)
# std_secret_prefix ENV: the command prefix that runs a build with ENV's secrets in its environment, or nothing when
# ENV has no secrets here (the build then runs unsigned; the helper says so).
std_secret_prefix = $(if $(call std_has_env,$(1)),bash $(CURDIR)/$(STD_BIN)/secrets.sh exec --env $(1) --,)
# std_apple_prefix: the production secrets (std_secret_prefix), and the App Store key of keys/appstore-api-key as the file
# APPLE_API_KEY_PATH (notarisation) when the secrets hold it. The command follows the prefix.
std_apple_prefix = $(call std_secret_prefix,production) $(if $(wildcard $(SECRETS_DIR)/$(PROJECT)/keys/appstore-api-key.sops),bash $(CURDIR)/$(STD_BIN)/secrets.sh with-file appstore-api-key -- sh -c 'export APPLE_API_KEY_PATH="$$1"; shift; exec "$$@"' sh {} ,)

# The Android SDK the app kinds install into (1.10): ANDROID_HOME, else ANDROID_SDK_ROOT, from the environment, else
# ~/Library/Android/sdk on a Mac (where Android Studio puts it) and ~/Android/Sdk elsewhere.
STD_ANDROID_HOME := $(or $(ANDROID_HOME),$(ANDROID_SDK_ROOT),$(if $(filter Darwin,$(shell uname -s)),$(HOME)/Library/Android/sdk,$(HOME)/Android/Sdk))
# std_android_sdk PACKAGES : shell text that installs the SDK packages (sdkmanager names such as platforms;android-36, or
# the android CLI's, platforms/android-36) into STD_ANDROID_HOME and accepts their licences. It uses the android CLI of
# cmdline-tools (android sdk install, which replaces the deprecated sdkmanager) when that is on PATH, else sdkmanager
# from PATH or the SDK's cmdline-tools/latest. Packages already installed are left as they are.
std_android_sdk = set -euo pipefail; sdk="$(STD_ANDROID_HOME)"; mkdir -p "$$sdk"; \
  pk=$$(printf '%s\n' $(foreach p,$(1),'$(p)') | tr ';' '/' | tr '\n' ' '); \
  if command -v android >/dev/null 2>&1 && [ "$$(android --no-metrics sdk install --help 2>/dev/null | grep -c 'Installs SDK packages' || true)" != 0 ]; then \
    echo "android sdk install $$pk into $$sdk"; android --no-metrics --sdk="$$sdk" sdk install $$pk; \
  else \
    sm=$$(command -v sdkmanager 2>/dev/null || true); \
    if [ -z "$$sm" ] && [ -x "$$sdk/cmdline-tools/latest/bin/sdkmanager" ]; then sm="$$sdk/cmdline-tools/latest/bin/sdkmanager"; fi; \
    [ -n "$$sm" ] || { . "$(CURDIR)/$(STD_BIN)/lib.sh"; log_err "no android CLI and no sdkmanager: brew install --cask android-commandlinetools"; exit 1; }; \
    echo "no android CLI: using the deprecated sdkmanager $$sm"; \
    yes | "$$sm" --sdk_root="$$sdk" --licenses >/dev/null 2>&1 || true; \
    "$$sm" --sdk_root="$$sdk" $$(printf '%s\n' $$pk | tr '/' ';' | tr '\n' ' '); \
  fi

# Every verb a kind may fan out. `bump` and `github-release` act on one part (root `make bump PART=...`).
STD_VERBS := doctor setup update dev stop status logs reset check test test-e2e test-device format \
  build deploy smoke test-remote preview promote versions rollback release version bump github-release clean distclean \
  flash erase monitor debug

# --- helpers -----------------------------------------------------------------------------------

empty :=
space := $(empty) $(empty)
define newline


endef

# --- guard integrity ---------------------------------------------------------------------------
# A guard trusts CONFIRM only when it was typed on the make command line, and it only protects the shell
# line it shares with its action. Refuse the ways around both, before anything else is read:
#  - make -i / --ignore-errors lets a failed guard line carry on with the next recipe line;
#  - MAKEFLAGS='CONFIRM=...' in the environment makes make treat CONFIRM as a command line variable.
# The second is found by looking at the argv of the make process itself (/proc on Linux, ps on macOS):
# MAKEFLAGS cannot be told apart from the command line from inside make (4.x even rewrites it).
ifneq ($(filter -i --ignore-errors,$(MAKEFLAGS)),)
$(error make -i / --ignore-errors is refused: it would skip failed guards)
endif
ifneq ($(findstring i,$(filter-out -% %=%,$(firstword $(MAKEFLAGS)))),)
$(error make -i / --ignore-errors is refused: it would skip failed guards)
endif
ifeq ($(MAKELEVEL),0)
ifeq ($(origin CONFIRM),command line)
STD_ARGV := $(shell if [ -r /proc/$$PPID/cmdline ]; then tr '\0' ' ' </proc/$$PPID/cmdline; else ps -o args= -p $$PPID 2>/dev/null; fi)
ifeq ($(strip $(STD_ARGV)),)
$(error cannot read the make command line to check where CONFIRM came from; run make from a shell where ps works)
endif
ifeq ($(findstring $(space)CONFIRM=,$(space)$(STD_ARGV)),)
$(error CONFIRM did not come from the make command line (MAKEFLAGS in the environment?); type CONFIRM=<value> after make)
endif
endif
endif

std_name = $(word 1,$(subst :, ,$(1)))
std_kind = $(word 2,$(subst :, ,$(1)))
std_dir  = $(or $(word 3,$(subst :, ,$(1))),$(word 1,$(subst :, ,$(1))))

# Help entries are stored as group|target|description with spaces turned into __SP__ (a make list
# cannot hold spaces). Descriptions must not contain commas, pipes or dollar signs.
STD_HELP =
# Targets help leaves out unless ALL=1 (a kind adds the ones that do nothing in this project: a firmware part's
# release without an OTA bucket). A root verb is listed only while one of its parts is not hidden.
STD_HELP_HIDE :=

# std_verb part,verb,group,description : register <part>-<verb> for the root fan-out and for help.
define std_verb
STD_VERB_$(2) += $(1)-$(2)
STD_HELP += $(subst $(space),__SP__,$(3)|$(1)-$(2)|$(4))
endef

# std_extra part,target-suffix,group,description : help only, no fan-out.
define std_extra
STD_HELP += $(subst $(space),__SP__,$(3)|$(1)-$(2)|$(4))
endef

# --- platforms of an installed app (1.21) ------------------------------------------------------
# An app part's commands per platform are <part>-<platform>-<verb>. <part>_PLATFORMS (make/project.mk) lists the ones the
# app has; a kind sets its default with $(eval $(1)_PLATFORMS ?= ...), before it reads it, and declares each command with
#   $(call std_platform,part,platform,verb,description,arguments)
# which makes <part>-<platform>-<verb> run make <part>-<verb> with those arguments (over the ones typed). A command with a
# recipe of its own uses std_platform_h (help and .PHONY only) and starts the recipe with $(call std_host,<platform>).
# Whatever is typed after make (DEVICE= CHANNEL= CONFIRM=) reaches the inner make as typed.
STD_PLATFORMS := macos ios android linux windows
std_host = $(if $(filter macos ios,$(1)),test "$$(uname -s)" = Darwin || { echo "error $(1) needs a Mac" >&2; exit 1; };,$(if $(filter linux,$(1)),test "$$(uname -s)" = Linux || { echo "error linux is built and run on a Linux machine" >&2; exit 1; };,$(if $(filter windows,$(1)),case "$$(uname -s)" in (MINGW*|MSYS*|CYGWIN*) ;; (*) echo "error windows is built and run under Git Bash on Windows" >&2; exit 1;; esac;)))
define std_platform_h
$(call std_extra,$(1),$(2)-$(3),app,$(4))
.PHONY: $(1)-$(2)-$(3)
endef
define std_platform
$(call std_platform_h,$(1),$(2),$(3),$(4))
$(1)-$(2)-$(3):
	@$$(call std_host,$(2)) $$(MAKE) --no-print-directory $(1)-$(3) $(5)
endef

# --- running, installing and stopping an app (1.21) ---------------------------------------------
# The dev process of a part, for <part>-stop. std_dev_record file: note the recipe's shell (its id and start time) in the
# file before it execs the dev command, so the id stays the dev command's. std_dev_stop part,file,path: stop that process
# and everything it started, and with a path every process whose command line starts with it. Never by app name, so an
# installed copy of the app is left alone. An id that now belongs to another process (another start time) is ignored.
std_dev_record = mkdir -p "$(dir $(1))" && { echo $$$$; ps -o lstart= -p $$$$ | tr -d ' '; } >"$(1)"
std_dev_stop = root=""; start=""; if [ -f "$(2)" ]; then { read -r root; read -r start; } <"$(2)" || true; fi; \
  [ -n "$$root" ] && [ -n "$$start" ] && [ "$$(ps -o lstart= -p "$$root" 2>/dev/null | tr -d ' ')" = "$$start" ] || root=""; \
  pids=$$(ps -A -o pid= -o ppid= -o command= 2>/dev/null | awk -v root="$$root" -v pre="$(3)" '{ id = $$1; par[id] = $$2; ids[++n] = id; sub(/^ *[0-9]+ +[0-9]+ +/, ""); if (pre != "" && index($$0, pre) == 1) want[id] = 1 } END { if (root != "") want[root] = 1; do { more = 0; for (i = 1; i <= n; i++) if (!(ids[i] in want) && (par[ids[i]] in want)) { want[ids[i]] = 1; more = 1 } } while (more); for (i = 1; i <= n; i++) if (ids[i] in want) printf "%s ", ids[i] }'); \
  rm -f "$(2)"; if [ -n "$$pids" ]; then kill $$pids 2>/dev/null || true; echo "$(1): stopped"; else echo "$(1): nothing is running"; fi
# std_mode part : the shell variable mode from MODE= (default debug).
std_mode = mode="$(or $(MODE),debug)"; case "$$mode" in (debug | profile | release) ;; (*) echo "$(1): MODE must be debug or profile or release" >&2; exit 1 ;; esac
# std_mac_install part,folder : copy the .app in the shell variable app into the folder, over the one installed there.
std_mac_install = [ -n "$$app" ] || { echo "$(1): no .app was built" >&2; exit 1; }; to="$(2)/$$(basename "$$app")"; rm -rf "$$to"; ditto "$$app" "$$to"; echo "$(1): installed $$to"
# std_ios_boot name : boot the simulator of that name (or id) and open the Simulator app.
std_ios_boot = xcrun simctl boot '$(1)' 2>/dev/null || true; open -a Simulator
# std_android_boot part : start the virtual device DEVICE= names, else the first one, in the background.
std_android_boot = emu=$$(command -v emulator || echo "$(STD_ANDROID_HOME)/emulator/emulator"); \
  [ -x "$$emu" ] || { echo "$(1): no Android emulator: install the SDK package emulator" >&2; exit 1; }; \
  avd="$(DEVICE)"; [ -n "$$avd" ] || avd=$$("$$emu" -list-avds | grep -v '^INFO' | sed -n 1p); \
  [ -n "$$avd" ] || { echo "$(1): no virtual device: create one in Android Studio or with avdmanager" >&2; exit 1; }; \
  nohup "$$emu" -avd "$$avd" >/dev/null 2>&1 & echo "$(1): starting the emulator $$avd"

# std_h group,target,description : help entry for a root target.
std_h = $(eval STD_HELP += $(subst $(space),__SP__,$(1)|$(2)|$(3)))

# The parts a root verb applies to, in PARTS order, restricted by PART= and by STD_ONLY= (a list of part names: the
# sub-makes of make deploy, so its check and build cover only the parts that deploy, 1.10).
std_sel = $(filter $(if $(STD_ONLY),$(addsuffix -$(1),$(STD_ONLY)),%),$(if $(PART),$(filter $(PART)-$(1),$(STD_VERB_$(1))),$(STD_VERB_$(1))))
# The names of the parts make deploy deploys (their kind has deploy: cloud-worker, web-pages, docker, laravel-go), restricted by PART=.
std_deploy_parts = $(patsubst %-deploy,%,$(call std_sel,deploy))

# A shell line that refuses with a message (exit 1).
std_refuse = $(STD_LIB); log_err "refused: $(1)"; exit 1

# Guards. A guard expands to a shell command that EXITS the recipe's shell with status 1 (and a message)
# unless it passes, when it is `true`. It protects only the shell line it is on, so it must share a line
# with the action: `@$(call std_confirm,x) && action`, or `guard; action` when the action holds several
# commands. A guard on a line of its own, or as a prerequisite, is skipped by `make -i` and by `-`/.IGNORE.
# std_confirm passes only when CONFIRM=<env> was typed on the make command line (not the environment).
std_confirm = $(if $(filter command line,$(origin CONFIRM)),$(if $(and $(filter $(1),$(CONFIRM)),$(filter 1,$(words $(CONFIRM)))),true,$(call std_refuse,CONFIRM has the wrong value; this needs CONFIRM=$(1))),$(call std_refuse,this needs CONFIRM=$(1) on the make command line))
std_production_guard = $(if $(filter production,$(ENV)),$(call std_confirm,production),true)
# std_remote_guard part : for the targets that deploy: refuse ENV=local, and production without CONFIRM.
std_remote_guard = { test "$(ENV)" != local || { echo "$(1): ENV=local is not deployed, use ENV=staging or ENV=production"; exit 1; }; } && $(std_production_guard)

# std_channel part,channels : refuse unless CHANNEL=<one of channels> was typed on the make command line (1.21). Every
# release that hands something to users starts with it, so CONFIRM alone, which scripts already pass, never publishes.
std_channel = $(if $(and $(filter command line,$(origin CHANNEL)),$(filter 1,$(words $(CHANNEL))),$(filter $(2),$(CHANNEL))),true,$(call std_refuse,$(1)-release needs CHANNEL= on the make command line; one of: $(2)))

# std_docker : shell text that ends the recipe's shell with a clear message when Docker is missing or off (1.21).
std_docker = { command -v docker >/dev/null 2>&1 || { . "$(CURDIR)/$(STD_BIN)/lib.sh"; log_err "docker not found: install OrbStack or Docker Desktop (brew install --cask orbstack)"; exit 1; }; docker info >/dev/null 2>&1 || { if [ "$$(uname -s)" = Linux ]; then echo "error Docker does not answer: start it (sudo systemctl start docker), and your user needs the docker group (sudo usermod -aG docker $$(id -un), then sign in again)" >&2; else echo "error Docker is not running: open OrbStack (or Docker Desktop), wait until it is ready, then run this again" >&2; fi; exit 1; }; }

# std_docker_or part,message : for what has nothing to do when Docker is off (stop, clean): say so and end well (1.21).
std_docker_or = { docker info >/dev/null 2>&1 || { echo "$(1): Docker is not running: $(2)"; exit 0; }; }

# std_need VAR : refuse unless VAR was given.
std_need = $(if $($(1)),true,$(call std_refuse,$(1)= is required))

# Fan out one verb over its parts (one sub-make per part, in PARTS order). Second argument: keep
# (carry on after a failure and exit 1 at the end). Third argument: extra make arguments.
define std_fan_loop
( $(STD_LIB); n=$(words $(call std_sel,$(1))); rc=0; \
  for t in $(call std_sel,$(1)); do \
    if [ "$$n" -gt 1 ]; then hdr "$$t"; fi; \
    $(MAKE) --no-print-directory $(3) "$$t" || { rc=$$?; [ "$(2)" = keep ] || exit "$$rc"; }; \
  done; exit "$$rc" )
endef
# A verb no part has fails (1.21): make stop that stops nothing must not look like it did. The verbs of STD_FAN_OPTIONAL are
# the ones a whole project is always asked for, where a part with nothing to do is fine: they only say so.
STD_FAN_OPTIONAL := doctor setup update check test build clean distclean format smoke version
std_fan = $(if $(call std_sel,$(1)),$(call std_fan_loop,$(1),$(2),$(3)),$(STD_LIB); $(if $(filter $(1),$(STD_FAN_OPTIONAL)),log_info "no part has '$(1)'",log_err "no part has '$(1)': nothing was done"; exit 2))

# The firmware verbs act on exactly one part.
std_single = $(if $(call std_sel,$(1)),$(if $(word 2,$(call std_sel,$(1))),$(STD_LIB); log_err "several parts have '$(1)'; pick one with PART=<part> or run one of: $(call std_sel,$(1))"; exit 2,$(MAKE) --no-print-directory $(call std_sel,$(1))),$(STD_LIB); log_err "no part has '$(1)'"; exit 2)

# cloud-worker parts (restricted by PART=) and their directories.
std_cf_dirs = $(foreach p,$(PARTS),$(if $(and $(filter cloud-worker,$(call std_kind,$(p))),$(if $(PART),$(filter $(PART),$(call std_name,$(p))),x)),$(call std_dir,$(p))))
std_cf_each = $(if $(strip $(std_cf_dirs)),for d in $(std_cf_dirs); do $(STD_CF) $(1) --project "$(PROJECT)" --env "$(ENV)" --dir "$$d" $(2) || exit $$?; done,$(STD_LIB); log_info "no cloud-worker part$(if $(PART), named $(PART))")
# The OTA bucket(s) of make/project.mk (cf.sh provision-ota, status-ota): project-wide, so they run after the parts,
# unless PART= picks a cloud-worker part. A project with no cloud-worker part and an OTA bucket skips the parts' line.
std_cf_ota = $(if $(and $(PART),$(strip $(std_cf_dirs))),true,$(STD_CF) $(1) --project "$(PROJECT)" --env "$(ENV)")
std_cf_parts = $(if $(or $(PART),$(strip $(std_cf_dirs)),$(if $(std_ota_any),,x)),$(call std_cf_each,$(1),$(2)),true)

# R2_UNBACKED=1 on the command line (not the environment) lets wipe/destroy go on although R2 objects are not in the backup.
STD_R2_FLAG = $(if $(filter command line,$(origin R2_UNBACKED)),$(if $(filter 1,$(R2_UNBACKED)),--r2-unbacked))
# BUCKET_UNBACKED=1, the same for a Laravel Cloud bucket and lc-destroy (1.18).
STD_BUCKET_FLAG = $(if $(filter command line,$(origin BUCKET_UNBACKED)),$(if $(filter 1,$(BUCKET_UNBACKED)),--bucket-unbacked))
# std_sq TEXT : TEXT as one single-quoted shell word, for a setting that is itself a command.
std_sq = '$(subst ','\'',$(1))'

# --- releases (release.sh) ---------------------------------------------------------------------
# Every kind with a version calls $(call std_release,part,kind,dir,assets-helper,pre-steps) in its template. It
# registers <part>-bump and <part>-github-release (verbs) and <part>-release-assets (extra):
#   <part>-bump            LEVEL=patch|minor|major or VERSION=x.y.z: the kind's version file, the CHANGELOG, a commit
#                          and the tag <part>-v<version> (release.sh bump); nothing is pushed. A board (hardware, altium,
#                          mechanical) needs no LEVEL: its bump is the next revision, by number (2 -> 3) or, since 1.14,
#                          by letter (B -> C, Z -> AA); VERSION=B sets a letter revision (tag <part>-vB)
#   <part>-release-assets  runs <part>-<step> for each pre-step (unless NOBUILD=1), then the kind's assets helper, which
#                          fills <dir>/release/<version>/ and writes SHA256SUMS (std_rel_begin ... std_rel_end). A kind
#                          with no assets helper (cloud-worker, web-pages, laravel-go, js: they release a deploy or nothing) has no
#                          files: its Release carries the CHANGELOG notes only (release.sh create --notes-only)
#   <part>-github-release  in the release workflow of tag <part>-v<version> (FORCE=1 outside CI): release-assets, then
#                          create or update the GitHub Release (its files; the unlinked store bundles stay in the build
#                          folder for the workflow to upload as artifacts). No CONFIRM: it publishes to the project's
#                          own repo, not to production. From a Mac it also updates the latest Release.
#                          Both need ENV=production for a firmware part (1.20, STD_RELEASE_ENV_<kind> below).
#   <part>-release-latest  (since v20) copy the part's published Release (VERSION= or the current version) into the
#                          Release "latest", which holds the newest files of every part and carries GitHub's Latest
#                          badge; the release workflow's latest job runs it after the part's jobs
# FORCE counts only from the command line.
std_force = $(if $(and $(filter command line,$(origin FORCE)),$(filter 1,$(FORCE))),--force)
STD_BUMP_ARGS = $(if $(LEVEL),--level "$(LEVEL)") $(if $(filter command line,$(origin VERSION)),--version "$(VERSION)") $(std_force)
# A kind whose release files are a build for an ENV (the firmware kinds) sets STD_RELEASE_ENV_<kind> to the ENVs it may
# make them from: production (1.20). Its release-assets and github-release then refuse any other ENV before they build
# or package anything, so a development build (ENV=local, the default, which a project may give a debug console) never
# reaches a GitHub Release. A kind that does not set it (apps, boards, cloud) releases with any ENV, as before.
# $(call std_release_env,part,kind,target): that refusal as shell text, nothing for a kind without the setting. The case
# patterns carry both parentheses, for make's parser.
std_release_env = $(if $(strip $(STD_RELEASE_ENV_$(2))),case "$(ENV)" in ($(subst $(space),|,$(strip $(STD_RELEASE_ENV_$(2))))) ;; \
  (*) printf 'error %s: its release files are a build for ENV=%s and this is ENV=%s (ENV is local unless given: a development build): run make %s ENV=%s\n' "$(1)" "$(subst $(space), or ,$(strip $(STD_RELEASE_ENV_$(2))))" "$(ENV)" "$(1)-$(3)" "$(firstword $(STD_RELEASE_ENV_$(2)))" >&2; exit 1;; esac;)

# Shell text for an assets helper (expanded when the recipe runs; `$$` for the shell, no `#`):
# std_rel_begin part,kind,dir sets ver and out (an empty <dir>/release/<ver>) and defines
#   put FILE [NAME]    copy FILE into out as NAME (default: its name); non-zero when FILE is missing
#   need FILE [NAME]   put or fail;   opt FILE [NAME]   put or say it is skipped
#   zipdir DIR NAME    zip the content of DIR into out/NAME (release.sh zip)
# std_rel_end writes SHA256SUMS.
# (since v8) plat is PLATFORM, and need_glob / opt_glob take the first file a glob matches (the name is the second argument).
std_rel_begin = plat="$(PLATFORM)"; ver=$$($(STD_RELEASE_ABS) version --part $(1) --kind $(2) --part-dir $(3) --platform "$$plat"); \
  out="$(CURDIR)/$(3)/release/$$ver"; rm -rf "$$out"; mkdir -p "$$out"; \
  printf '> %s %s (%s): release assets into %s\n' "$(1)" "$$ver" "$$plat" "$(3)/release/$$ver"; \
  put() { if [ -f "$$1" ]; then an="$${2:-$$(basename "$$1")}"; cp "$$1" "$$out/$$an"; printf '  asset %s\n' "$$an"; else return 1; fi; }; \
  need() { put "$$@" || { printf 'error %s: %s not found (did the build make it?)\n' "$(1)" "$$1" >&2; exit 1; }; }; \
  opt() { put "$$@" || printf '  skip  %s (not built)\n' "$$(basename "$$1")"; }; \
  need_glob() { for f in $$1; do if [ -f "$$f" ]; then put "$$f" "$$2"; return 0; fi; done; printf 'error %s: no file matches %s (did the build make it?)\n' "$(1)" "$$1" >&2; exit 1; }; \
  opt_glob() { for f in $$1; do if [ -f "$$f" ]; then put "$$f" "$$2"; return 0; fi; done; printf '  skip  %s (not built)\n' "$$1"; }; \
  zipdir() { [ -d "$$1" ] || { printf 'error %s: %s not found\n' "$(1)" "$$1" >&2; exit 1; }; $(STD_RELEASE_ABS) zip --from "$$1" --to "$$out/$$2"; printf '  asset %s\n' "$$2"; };
std_rel_end = $(STD_RELEASE_ABS) sums --dir "$$out"
# For the kinds that build per platform (app-*): the sums file is SHA256SUMS-<platform>, so the next platform's job
# does not overwrite it. Every job adds its own files to the same GitHub Release.
std_rel_end_plat = $(STD_RELEASE_ABS) sums --dir "$$out" --platform "$$plat"

# The release workflow's release: gate (exit 3: another part's tag, nothing to do), assets, then the GitHub Release.
# The unlinked files (*.aab, *-mapping.txt) stay in the build folder; release.sh create names each one on its
# "unlinked:" line, and release.yml uploads them with actions/upload-artifact (retention 7 days).
# A kind with no assets helper (the 4th argument empty) makes a Release with the notes only. A firmware kind's ENV is
# checked after the gate (another part's tag still does nothing) and before release-assets (std_release_env).
std_github_release = set -euo pipefail; \
  ver=$$($(STD_RELEASE) version --part $(1) --kind $(2) --part-dir $(3)); \
  rc=0; $(STD_RELEASE) gate --part $(1) --version "$$ver" $(std_force) || rc=$$?; \
  if [ "$$rc" -eq 3 ]; then exit 0; elif [ "$$rc" -ne 0 ]; then exit "$$rc"; fi; \
  $(if $(4),$(call std_release_env,$(1),$(2),github-release) $(MAKE) --no-print-directory $(1)-release-assets;) \
  $(STD_RELEASE) create --part $(1) --kind $(2) --project "$(PROJECT)" --version "$$ver" \
    $(if $(4),--dir "$(3)/release/$$ver",--notes-only) --part-dir $(3) --build-note-file "$(3)/release/$$ver.build-note"

# std_release part,kind,dir,assets-helper,pre-steps
define std_release
$(call std_verb,$(1),bump,release,$(if $(filter hardware altium mechanical,$(2)),Set the next board revision (B to C or 2 to 3) or VERSION=<rev> such as B,Set the version with LEVEL=patch or minor or major or VERSION=x.y.z) then move the CHANGELOG Unreleased notes under it and commit and tag $(1)-v<version> without pushing)
$(call std_extra,$(1),release-assets,release,Collect the release files into $(3)/release/<version> with SHA256SUMS and build first unless NOBUILD=1)
$(call std_verb,$(1),github-release,release,In the release workflow of a $(1)-v tag: release-assets then the GitHub Release (FORCE=1 from a Mac))
$(call std_extra,$(1),release-latest,release,Copy the files of the $(1) Release (VERSION=x.y.z or the current version) into the Release latest that holds every part)
.PHONY: $(1)-bump $(1)-release-assets $(1)-github-release $(1)-release-latest
$(1)-bump:
	@$$(STD_RELEASE) bump --part $(1) --kind $(2) --part-dir $(3) $$(STD_BUMP_ARGS)
$(1)-release-assets:
	@$(if $(4),$$(call std_refuse_unstarted,$(1),$(3),release) set -euo pipefail; $$(call std_release_env,$(1),$(2),release-assets) $$(if $$(NOBUILD),,$(if $(5),$(MAKE) --no-print-directory $(addprefix $(1)-,$(5));)) $$(call $(4),$(1),$(3)),echo "$(1): no release files: its GitHub Release carries the CHANGELOG notes only")
$(1)-github-release:
	@$$(call std_github_release,$(1),$(2),$(3),$(4))
$(1)-release-latest:
	@set -euo pipefail; ver="$$(if $$(filter command line,$$(origin VERSION)),$$(VERSION))"; \
	  [ -n "$$$$ver" ] || ver=$$$$($$(STD_RELEASE) version --part $(1) --kind $(2) --part-dir $(3)); \
	  $$(STD_RELEASE) latest-sync --part $(1) --kind $(2) --project "$$(PROJECT)" --version "$$$$ver"
endef

# --- parts not started yet ---------------------------------------------------------------------
# A part is started once its folder has the file its kind builds from, <part>_START (set by the kind, a project may
# override it): hardware *.kicad_pro, zephyr and espidf CMakeLists.txt, pio platformio.ini, arm-gcc CMakeLists.txt or
# Makefile, circuitpython src. A part declared in make/project.mk with nothing in its folder yet is not started: its
# setup, check, test and build say so and succeed (so CI passes before the part is written), doctor warns, and its
# flash, release and release-assets refuse. A kind with no <part>_START is always started.
# $(call std_started,part,dir): shell test, true when one of <part>_START (globs, relative to dir) exists.
std_started = $(if $(strip $($(1)_START)),( cd "$(CURDIR)/$(2)" 2>/dev/null && for f in $($(1)_START); do [ -e "$$f" ] && exit 0; done; exit 1 ),true)
std_start_what = $(subst $(space), or ,$(strip $($(1)_START)))
# $(call std_skip_unstarted,part,dir,verb): shell text that, for a part not started, says so and ends the line with 0.
std_skip_unstarted = if ! $(call std_started,$(1),$(2)); then printf '> %s: not started yet (no %s in %s): %s skipped\n' "$(1)" "$(call std_start_what,$(1))" "$(2)" "$(3)"; exit 0; fi;
# $(call std_refuse_unstarted,part,dir,verb): shell text that, for a part not started, refuses with status 1.
std_refuse_unstarted = if ! $(call std_started,$(1),$(2)); then printf 'error %s: not started yet (no %s in %s): nothing to %s\n' "$(1)" "$(call std_start_what,$(1))" "$(2)" "$(3)" >&2; exit 1; fi;
# $(call std_doctor_started,part,dir): doctor's line for it (ok and warn come from the kind's shell prelude).
std_doctor_started = if $(call std_started,$(1),$(2)); then ok "project $(2)"; else warn "$(1): not started yet (no $(call std_start_what,$(1)) in $(2)): setup, check, test and build skip it, flash and release refuse"; fi;

# --- setup on demand ---------------------------------------------------------------------------
# A part's commands that need what its setup installs run that setup first when the part is not ready, so in a fresh
# clone `make cloud-logs ENV=production` installs the Worker's packages and then tails. A kind calls
#   $(call std_ready,part,dir,ready-helper,verbs)
# ready-helper is a helper called as $(call ready-helper,part,dir) when the recipe runs: shell text (`$$` for the shell)
# run in a subshell that exits 0 when the part is ready. It must be cheap and offline: files and their times, no network,
# no package manager. std_ready defines the internal target <part>-ready (not in help), which runs make <part>-setup
# when the test fails, and makes it a prerequisite of <part>-<verb> for each of verbs. The root verbs fan out to the
# part targets, so they chain too. Never chained: setup itself, doctor, clean, distclean, version, bump, and any setup
# that needs the user (secrets, CONFIRM, a probe, APPLY=1): such a kind calls no std_ready. CI runs <part>-setup
# first, after which the test passes and nothing more runs.
define std_ready
STD_READY += $(1)-ready
.PHONY: $(1)-ready
$(1)-ready:
	@if ! $$(call std_started,$(1),$(2)); then :; elif ( $$(call $(3),$(1),$(2)) ) >/dev/null 2>&1; then :; else printf '> %s: not set up yet, running make %s-setup first\n' "$(1)" "$(1)"; $$(MAKE) --no-print-directory $(1)-setup; fi
$(addprefix $(1)-,$(4)): $(1)-ready
endef

# $(call std_fresh,dir,stamps,inputs): exits 0 when one of the stamp files (paths in dir) exists and none of the input
# files is newer than it, else exits 1. A missing input does not count.
std_fresh = d="$(1)"; for s in $(2); do [ -f "$$d/$$s" ] || continue; fresh=1; \
  for i in $(3); do if [ "$$d/$$i" -nt "$$d/$$s" ]; then fresh=; fi; done; [ -z "$$fresh" ] || exit 0; done; exit 1

# make -n runs every recipe line that spells out $(MAKE), all of it. A line that also does something itself uses this name (in a
# kind's template, $(MAKE) expanded when the template is read), so a dry run stays one (1.17).
STD_SUBMAKE = $(MAKE)

# --- JavaScript packages (npm, pnpm, Bun) ------------------------------------------------------
# The package manager comes from the lockfile: package-lock.json is npm, pnpm-lock.yaml pnpm, bun.lock (or bun.lockb) Bun.
# The lockfile is the part's own or, for a member of a workspace (1.17: the root package.json has "workspaces", or there
# is a pnpm-workspace.yaml), the one at the project root. One install at the root then serves every member, whose folder
# holds no lockfile. With no lockfile anywhere it is Bun when mise.toml pins Bun and not pnpm (a new js or app-electron
# project), else pnpm for the install and npx for the commands, as before 1.17.
# These take the part's folder and are expanded when a recipe runs, so a lockfile added later counts.
STD_NODE_LOCKS := package-lock.json pnpm-lock.yaml bun.lock bun.lockb
STD_NODE_WS := $(if $(or $(wildcard pnpm-workspace.yaml),$(if $(wildcard package.json),$(shell grep -l '"workspaces"' package.json 2>/dev/null))),1)
STD_NODE_NEW := $(if $(and $(wildcard mise.toml),$(shell grep -E '^[[:space:]]*bun[[:space:]]*=' mise.toml),$(if $(shell grep -E '^[[:space:]]*pnpm[[:space:]]*=' mise.toml),,x)),bun)
std_node_locks_in = $(notdir $(wildcard $(addprefix $(1)/,$(STD_NODE_LOCKS))))
# std_node_dir: where the part's packages are installed: its folder, or . for a workspace member.
std_node_dir = $(if $(call std_node_locks_in,$(1)),$(1),$(if $(and $(STD_NODE_WS),$(call std_node_locks_in,.)),.,$(1)))
std_node_locks = $(call std_node_locks_in,$(call std_node_dir,$(1)))
# std_node_pm: npm, pnpm or bun. std_node_exec: the prefix that runs a package's binary from the part's folder and never
# downloads one. std_node_run: the one that runs a script of its package.json; npm wants -- (std_node_sep) before the
# arguments of that script, pnpm and Bun hand them on as they are.
std_node_pm = $(if $(filter pnpm-lock.yaml,$(call std_node_locks,$(1))),pnpm,$(if $(filter package-lock.json,$(call std_node_locks,$(1))),npm,$(if $(filter bun.lock bun.lockb,$(call std_node_locks,$(1))),bun,$(or $(STD_NODE_NEW),npm))))
std_node_exec = $(if $(filter pnpm,$(call std_node_pm,$(1))),pnpm exec,$(if $(filter bun,$(call std_node_pm,$(1))),bunx --no-install,npx --no-install))
std_node_run = $(call std_node_pm,$(1)) run
std_node_sep = $(if $(filter npm,$(call std_node_pm,$(1))),--)
# std_node_has dir,script: shell test, true when the package.json of dir has that script (node reads it: every package
# manager here needs it). It ends the recipe when that cannot be told (no node, a broken package.json): "no such script"
# would let a check or a build pass that never ran.
std_node_has = { node -e 'const s = require(process.argv[1]).scripts || {}; process.exit(s[process.argv[2]] ? 0 : 3)' "$(CURDIR)/$(1)/package.json" "$(2)"; case $$? in 0) true ;; 3) false ;; *) echo "cannot read the scripts of $(1)/package.json: is node installed (mise install), and the file there and valid?" >&2; exit 1 ;; esac; }
# std_node_bin dir,name: the path of a package's binary for a recipe that runs at the project root: in the part's own
# node_modules, else (a workspace hoists it) in the project root's.
std_node_bin = $(if $(filter .,$(call std_node_dir,$(1))),"$$(if [ -x "$(CURDIR)/$(1)/node_modules/.bin/$(2)" ]; then echo "$(CURDIR)/$(1)"; else echo "$(CURDIR)"; fi)/node_modules/.bin/$(2)","$(CURDIR)/$(1)/node_modules/.bin/$(2)")
# std_node_ready part,dir: the part is ready when its packages were installed after the last change to its package.json
# and the lockfile (a workspace member: also the root package.json): the stamp its setup leaves (node_modules/.std-setup),
# or the one npm or pnpm writes itself (an install by hand counts too; not in a workspace, whose root stamp says nothing of
# a member's own node_modules). No package.json: nothing to install, ready.
std_node_fresh = $(call std_fresh,$(call std_node_dir,$(1)),node_modules/.std-setup $(if $(filter .,$(call std_node_dir,$(1))),,node_modules/.package-lock.json node_modules/.modules.yaml),package.json $(STD_NODE_LOCKS) $(if $(filter .,$(call std_node_dir,$(1))),$(1)/package.json))
std_node_ready = [ -f "$(2)/package.json" ] || exit 0; $(call std_node_fresh,$(2))
# std_node_setup dir: the install and its stamp, in a subshell of its own, for a recipe that runs at the project root. A
# workspace member whose root install is newer than every input is left alone: the setup of each member would repeat it.
std_node_install = $(if $(filter package-lock.json,$(call std_node_locks,$(1))),npm ci,$(if $(filter bun.lock bun.lockb,$(call std_node_locks,$(1))),bun install --frozen-lockfile,$(if $(filter bun,$(call std_node_pm,$(1))),bun install,pnpm install)))
std_node_setup = if [ ! -f "$(CURDIR)/$(1)/package.json" ]; then echo "$(1): no package.json yet, no packages to install"; else $(if $(filter .,$(call std_node_dir,$(1))),if ( $(call std_node_fresh,$(1)) ); then echo "$(1): the workspace's packages are up to date"; else )( cd "$(CURDIR)/$(call std_node_dir,$(1))" && $(call std_node_install,$(1)) && mkdir -p node_modules && touch node_modules/.std-setup )$(if $(filter .,$(call std_node_dir,$(1))),; fi); fi
# std_node_distclean dir: a member's node_modules holds links the root install made, so the root's stamp goes too and the next
# setup installs again.
std_node_distclean = rm -rf "$(CURDIR)/$(1)/node_modules"$(if $(filter .,$(call std_node_dir,$(1))), && rm -f "$(CURDIR)/node_modules/.std-setup")
# --- end of JavaScript packages ---

# --- help registration (root commands come first inside each group) -----------------------------

$(call std_h,setup,help,This list)
$(call std_h,setup,doctor,Check tools; pins; secrets and every part; print the fix for what is wrong)
$(call std_h,setup,setup,Install brew and mise tools; each part's dependencies; git hooks and git-lfs)
$(call std_h,setup,update,Bump the pinned SDKs and tools on purpose; then run setup)
$(call std_h,setup,hooks,Install the pre-commit hook: gitleaks; LFS check; large files over 5 MB)
$(call std_h,setup,teardown,Undo setup for this project: lists with sizes; CONFIRM=teardown removes its folders and record and the shared tools no other project records; Homebrew stays)
$(call std_h,setup,prune,Machine wide: lists with sizes; CONFIRM=prune removes shared tools and SDKs no project records; stale records; the pnpm store)
$(call std_h,dev,dev,Start every part together with its name before each line (PART=<part> for one; DEV_PARTS in make/project.mk picks them))
$(call std_h,dev,stop,Stop what dev started)
$(call std_h,dev,status,Show what is running and the state of local data)
$(call std_h,dev,logs,Follow the logs of the running parts)
$(call std_h,dev,reset,Wipe local state and re-migrate (needs CONFIRM=local))
$(call std_h,dev,build,Build every part)
$(call std_h,dev,clean,Remove build output)
$(call std_h,dev,distclean,Remove build output and project-local dependencies)
$(call std_h,test,check,The gate before every commit and in CI: format check; lint; types; unit tests)
$(call std_h,test,test,Unit tests (TEST=<pattern> for one))
$(call std_h,test,test-e2e,End-to-end tests against make dev)
$(call std_h,test,test-device,Flash the connected board and assert on its serial output)
$(call std_h,test,format,Rewrite formatting)
$(call std_h,cloudflare,cf-login,Verify the project API token and store it for staging and production (no ENV needed))
$(call std_h,cloudflare,cf-logout,Remove the token from staging and production and print where to revoke it)
$(call std_h,cloudflare,cf-whoami,Account; the token status and expiry; says when the staging and production copies differ)
$(call std_h,cloudflare,cf-token-check,Check the project token reaches every API its Workers and Pages sites and OTA bucket use (default: the production copy))
$(call std_h,cloudflare,cf-provision,Create the missing D1; KV; R2 and Queues (dead-letter queues too) and write ids back; and the OTA bucket)
$(call std_h,cloudflare,cf-status,Declared against existing resources; the OTA bucket and its r2.dev URL)
$(call std_h,cloudflare,cf-migrate,Apply D1 migrations)
$(call std_h,cloudflare,cf-migrate-list,List D1 migrations)
$(call std_h,cloudflare,cf-seed,Load seed data into local or staging (never production))
$(call std_h,cloudflare,cf-secrets,Push the cf secrets with wrangler secret bulk (ROTATE=NAME for one new value))
$(call std_h,cloudflare,cf-backup,Encrypted backup of D1 and of every KV key with its value into the Backups folder (R2: info only; Durable Objects: not backed up))
$(call std_h,cloudflare,cf-wipe,Back up; then delete the data and keep the resources (needs CONFIRM=<env>; R2 needs R2_UNBACKED=1))
$(call std_h,cloudflare,cf-destroy,Back up; then delete the resources of ENV (needs CONFIRM=<env>; R2 needs R2_UNBACKED=1))
$(call std_h,laravel-cloud,lc-login,Verify the project API token and store it for staging and production (no ENV needed))
$(call std_h,laravel-cloud,lc-logout,Remove the token from staging and production and say where to delete it)
$(call std_h,laravel-cloud,lc-whoami,Try the stored token and list the applications it reaches)
$(call std_h,laravel-cloud,lc-status,The services locally or the environment of ENV on Laravel Cloud: branch; URL; the commit it runs)
$(call std_h,laravel-cloud,lc-secrets,Set the variables secrets.schema marks for lc in ENV (ROTATE=NAME for one new value); deploy to use them)
$(call std_h,laravel-cloud,lc-provision,Show what ENV is missing on Laravel Cloud then ask and create it (database; bucket; application; environment; queue; scheduler; domains; email))
$(call std_h,laravel-cloud,lc-backup,Snapshot the database cluster of ENV (kept on Laravel Cloud; object storage is not in it))
$(call std_h,laravel-cloud,lc-wipe,Staging only: copy the database to this Mac; then rebuild it empty (needs CONFIRM=staging))
$(call std_h,laravel-cloud,lc-destroy,Copy the database to this Mac; then delete what ENV has there (needs CONFIRM=<env>; a bucket needs BUCKET_UNBACKED=1))
$(call std_h,secrets,secrets-init,Create this project's secrets from secrets.schema (GEN=1 generates values))
$(call std_h,secrets,secrets-set,Set one value: NAME=<name> ENV=<env>; hidden prompt)
$(call std_h,secrets,secrets-import,Import a key file (NAME= FILE=) or a dotenv file (FILE= ENV=); FORCE=1 replaces what exists)
$(call std_h,secrets,secrets-edit,Edit the values of ENV=local or common in sops (staging and production: secrets-set))
$(call std_h,secrets,secrets-list,Names; environments and users; no values)
$(call std_h,secrets,secrets-check,Missing names; wrong recipients; tracked secret files; gitleaks)
$(call std_h,secrets,secrets-keygen,Generate a signing key into the secrets: NAME=<name> TYPE=<type>)
$(call std_h,secrets,secrets-rotate,New value for NAME= in ENV=; then push it with cf-secrets or lc-secrets)
$(call std_h,secrets,secrets-ci,Create the CI key and store it as the GitHub Actions secret SOPS_AGE_KEY of the project repo)
$(call std_h,secrets,secrets-enroll,New Mac: clone the secrets repo and create this Mac's identities)
$(call std_h,secrets,secrets-recovery,Create the offline recovery key (shown once; FORCE=1 replaces it))
$(call std_h,secrets,secrets-add-machine,Let a new Mac decrypt: HOST=<host>)
$(call std_h,secrets,secrets-remove-machine,Revoke a Mac: HOST=<host>; lists the values to rotate)
$(call std_h,secrets,secrets-sync,Pull the secrets repo now)
$(call std_h,secrets,secrets-doctor,Check the secrets tools and identities)
$(call std_h,deploy,deploy,check and build the parts that deploy; deploy them; smoke (production needs CONFIRM=production))
$(call std_h,deploy,smoke,Health and smoke tests against the deployed URLs)
$(call std_h,deploy,test-remote,Full deployed test suite (production needs CONFIRM=production))
$(call std_h,deploy,preview,Upload a version and smoke test its preview URL)
$(call std_h,deploy,promote,Deploy to production what passed on staging (needs CONFIRM=production))
$(call std_h,deploy,versions,List the deployed versions)
$(call std_h,deploy,rollback,Roll back to the previous version (production needs CONFIRM=production))
$(call std_h,ci,ci-lint,Lint the workflows in .github/workflows with actionlint)
$(call std_h,ci,ci-status,Pipeline status of the current branch)
$(call std_h,ci,ci-logs,Log of the failed job of the current branch)
$(call std_h,ci,ci-run,Start checks.yml on the current branch (it needs workflow_dispatch))
$(call std_h,ci,ci-local,Run one job of the CI workflow here in Docker with act: JOB=<job> (no JOB lists them))
$(call std_h,ci,ci-setup,Set up CI once: the CI age key and read-only deploy keys and the repo secrets and variables (prints no values))
$(call std_h,ci,ci-setup-help,Print the commands that set the CI secrets and deploy keys for you to run (no values))
$(call std_h,firmware,flash,Flash the one part that can (PART=<part> when there are several))
$(call std_h,firmware,erase,Erase the chip (needs CONFIRM=erase) )
$(call std_h,firmware,monitor,Serial console)
$(call std_h,firmware,debug,Open GDB through the probe)
$(call std_h,release,release,Publish the parts where they go (OTA store; app stores; image registry))
$(call std_h,release,version,Show each part's version)
$(call std_h,release,bump,Release one part: LEVEL=patch or minor or major (or VERSION=x.y.z) PART=<part>; commits and tags <part>-v<version>)
$(call std_h,release,latest,The newest published Release of each part (PART=<part> for one); GitHub marks only one Release Latest)
$(call std_h,release,release-push,Push the branch then each new release tag on its own (GitHub ignores the tags of a push with more than three))
$(call std_h,release,github-release,The GitHub Release of one part (its tag pipeline runs it; FORCE=1 PART=<part> from a Mac))

# --- kinds and parts ---------------------------------------------------------------------------

STD_KINDS := $(sort $(foreach p,$(PARTS),$(call std_kind,$(p))))
STD_PART_NAMES := $(foreach p,$(PARTS),$(call std_name,$(p)))
STD_PARTS_TXT := $(foreach p,$(PARTS),$(call std_name,$(p))($(call std_kind,$(p))))

$(foreach p,$(PARTS),$(if $(call std_kind,$(p)),,$(error PARTS entry '$(p)' must be name:kind[:dir])))
# A part's folder is a path inside the project: relative, no .. and no leading - or / (since v17). Recipes and make teardown
# remove things under it. (It need not exist yet: a new part's folder is made by its first command.)
std_dir_bad = $(or $(filter /% -%,$(1)),$(findstring /../,/$(1)/))
$(foreach p,$(PARTS),$(if $(call std_dir_bad,$(call std_dir,$(p))),$(error part $(call std_name,$(p)): its folder '$(call std_dir,$(p))' must be inside the project: relative, no .., no leading / or -)))
$(foreach k,$(STD_KINDS),$(if $(wildcard make/kinds/$(k).mk),,$(error part kind '$(k)' has no make/kinds/$(k).mk)))
ifneq ($(words $(STD_PART_NAMES)),$(words $(sort $(STD_PART_NAMES))))
$(error two parts in PARTS have the same name)
endif
ifneq ($(PART),)
ifeq ($(filter $(PART),$(STD_PART_NAMES)),)
$(error PART=$(PART) is not a part; the parts are: $(STD_PART_NAMES))
endif
endif

# An app's platform commands and a device's commands are <part>-<platform>-<verb> and <part>-device-<verb>, so no part may be
# named so that two commands would be the same one (1.21).
$(foreach p,$(STD_PART_NAMES),$(foreach q,$(STD_PLATFORMS) device,$(if $(filter $(p)-$(q),$(STD_PART_NAMES)),$(error parts '$(p)' and '$(p)-$(q)' clash: $(p)-$(q)-<verb> is a command of $(p); rename one))))
# Only for an app: a docker or a go part uses <part>_PLATFORMS for what it builds for, such as linux/amd64.
$(foreach e,$(PARTS),$(if $(filter app-%,$(call std_kind,$(e))),$(foreach q,$($(call std_name,$(e))_PLATFORMS),$(if $(filter $(q),$(STD_PLATFORMS)),,$(error $(call std_name,$(e))_PLATFORMS: '$(q)' is not one of $(STD_PLATFORMS))))))

# The folders of a part that its distclean (or clean, for a kind without distclean) removes, per kind: what make teardown lists
# with their sizes (since v17). It mirrors the recipes in make/kinds/<kind>.mk, which do the removing.
STD_DIRS_app-android := .gradle app/build
STD_DIRS_app-electron := node_modules dist out
STD_DIRS_app-flutter := .dart_tool build
STD_DIRS_app-tauri := node_modules dist dist-release dist-linux src-tauri/target
STD_DIRS_app-xcode := build DerivedData
STD_DIRS_arm-gcc := build
STD_DIRS_circuitpython := build
STD_DIRS_cloud-worker := node_modules dist
STD_DIRS_espidf := build managed_components
STD_DIRS_go := bin dist
STD_DIRS_hardware := outputs
STD_DIRS_js := node_modules dist
STD_DIRS_laravel-go := bin
STD_DIRS_mechanical := outputs
STD_DIRS_pio := .pio build .platformio
STD_DIRS_python := .venv dist build .pytest_cache .ruff_cache
STD_DIRS_silabs := build
STD_DIRS_web-pages := node_modules dist out .next
STD_DIRS_zephyr := build
# docker removes images, no folders. altium only its .venv (the Altium library's tools, 1.4): its outputs/ come only from
# the OutJob in Altium (on Windows), so teardown never removes them (make <part>-clean does, when asked for by name).
STD_DIRS_altium := .venv
std_part_dirs = $(foreach d,$(STD_DIRS_$(call std_kind,$(1))) release $(if $(filter hardware altium,$(call std_kind,$(1))),production),$(call std_dir,$(1))/$(d))
# release/ (every part: make <part>-release-assets) and production/ (hardware, altium: fab zips) are local copies of what
# each GitHub Release keeps; no distclean removes them, so teardown does, after the distcleans.
STD_TEARDOWN_RELEASE_DIRS = $(foreach p,$(PARTS),$(call std_dir,$(p))/release $(if $(filter hardware altium,$(call std_kind,$(p))),$(call std_dir,$(p))/production))
# a workspace's packages are installed at the project root (1.17): the root distclean removes them, after the parts'
STD_WS_MODULES := $(if $(STD_NODE_WS),node_modules)
STD_TEARDOWN_DIRS = $(foreach p,$(PARTS),$(call std_part_dirs,$(p))) $(STD_WS_MODULES)
# the clean of each part whose kind has no distclean; not altium's (it would remove the OutJob's outputs/)
std_teardown_clean_only = $(foreach p,$(PARTS),$(if $(filter altium,$(call std_kind,$(p))),,$(if $(filter $(call std_name,$(p))-distclean,$(STD_VERB_distclean)),,$(filter $(call std_name,$(p))-clean,$(STD_VERB_clean)))))

include $(foreach k,$(STD_KINDS),make/kinds/$(k).mk)

$(foreach p,$(PARTS),$(if $(filter undefined,$(origin kind_$(call std_kind,$(p)))),$(error kind '$(call std_kind,$(p))' defines no template kind_$(call std_kind,$(p)))))
$(foreach p,$(PARTS),$(eval $(call kind_$(call std_kind,$(p)),$(call std_name,$(p)),$(call std_dir,$(p)))))

.PHONY: $(foreach v,$(STD_VERBS),$(STD_VERB_$(v)))

# --- root targets ------------------------------------------------------------------------------

# Which root entries `make help` lists: only those that do something in this project (`make help ALL=1` lists
# every one; the targets themselves always exist). The rule, table-driven:
#   STD_HELP_ALWAYS          always listed;
#   STD_HELP_NEED_<n>        listed when PARTS has one of the kinds in STD_HELP_KINDS_<n> (the cloud and res entries
#                            also when OTA_BUCKET or a <part>_OTA_BUCKET is set: the OTA uploads use the project token,
#                            cf-provision creates the bucket and cf-status checks it);
#   any other root verb      listed when a part has that verb (STD_VERB_<verb>: deploy, promote, flash, release...);
#   everything else          listed (secrets, ci, and every part's own entries).
STD_HELP_ALWAYS := help doctor setup update hooks build clean distclean check format
STD_HELP_NEEDS := cloud res worker laravel
STD_HELP_NEED_cloud := cf-login cf-logout cf-whoami cf-token-check
STD_HELP_KINDS_cloud := cloud-worker web-pages
STD_HELP_NEED_res := cf-provision cf-status
STD_HELP_KINDS_res := cloud-worker
STD_HELP_NEED_worker := cf-migrate cf-migrate-list cf-seed cf-secrets cf-backup cf-wipe cf-destroy
STD_HELP_KINDS_worker := cloud-worker
STD_HELP_NEED_laravel := lc-login lc-logout lc-whoami lc-provision lc-status lc-secrets lc-backup lc-wipe lc-destroy
STD_HELP_KINDS_laravel := laravel-go
std_help_need = $(firstword $(foreach n,$(STD_HELP_NEEDS),$(if $(filter $(1),$(STD_HELP_NEED_$(n))),$(n))))
# an OTA bucket set for the project or a part (the firmware and app kinds default <part>_OTA_BUCKET to OTA_BUCKET)
std_ota_any = $(strip $(OTA_BUCKET) $(foreach p,$(STD_PART_NAMES),$($(p)_OTA_BUCKET)))
std_help_kinds = $(filter $(STD_HELP_KINDS_$(1)),$(STD_KINDS))$(if $(filter cloud res,$(1)),$(std_ota_any))
std_help_show = $(or $(filter 1,$(ALL)),$(if $(filter $(1),$(STD_HELP_HIDE)),,$(or $(filter $(1),$(STD_HELP_ALWAYS)),$(if $(call std_help_need,$(1)),$(call std_help_kinds,$(call std_help_need,$(1))),$(if $(filter $(1),$(STD_VERBS)),$(filter-out $(STD_HELP_HIDE),$(STD_VERB_$(1))),x)))))

export STD_HELP_TXT
define STD_HELP_TXT
$(foreach h,$(STD_HELP),$(if $(call std_help_show,$(word 2,$(subst |, ,$(h)))),$(subst __SP__, ,$(h))$(newline)))
endef

.PHONY: help
help:
	@{ printf '%s\n' "$$STD_HELP_TXT"; $(STD_LIB); std_local_help make/local.mk; } | { $(STD_LIB); std_help_render "$(PROJECT)" "$(ENV)" "$(STD_PARTS_TXT)"; }

.PHONY: doctor
doctor:
	@rc=0; $(STD_LIB); doctor_project || rc=1; $(call std_fan,doctor,keep) || rc=1; $(STD_SECRETS) doctor --project "$(PROJECT)" || rc=1; exit $$rc

# setup writes this project's usage record (what it uses from the shared machine) and, for what it installs there, the
# ledger: see toolchain.sh and make teardown. The record only grows while a setup runs and is replaced by the new one in the
# last line, which a failed setup never reaches; a setup of one part (PART=) only adds.
.PHONY: setup
setup:
	@$(STD_LIB); \
	$(if $(PART),,$(STD_TC) record-begin; ) \
	bash $(STD_BIN)/packages.sh install Brewfile || log_warn "not every tool of the Brewfile is installed; make doctor lists them"; \
	if [ -f mise.toml ]; then if command -v mise >/dev/null 2>&1; then $(STD_TC) mise-install; else log_warn "mise not found; skipped mise.toml"; fi; fi
	@$(call std_fan,setup)
	@$(STD_LIB); \
	if git rev-parse --git-dir >/dev/null 2>&1; then \
	  $(STD_SUBMAKE) --no-print-directory hooks; \
	  if command -v git-lfs >/dev/null 2>&1; then git lfs install --local >/dev/null; else log_warn "git-lfs not found (brew install git-lfs)"; fi; \
	fi
	@$(if $(PART),true,$(STD_TC) record-commit)

.PHONY: update
update:
	@$(call std_fan,update)
	@$(MAKE) --no-print-directory setup

.PHONY: hooks
hooks:
	@bash $(STD_BIN)/lib.sh install-hook

# teardown and prune only list what they would remove, with sizes. Removing needs CONFIRM=teardown or CONFIRM=prune on the
# command line. They remove what the standard installed (the ledger) and no project records any more, never a Homebrew
# package. std-teardown-clean is the project's part of teardown: every part's distclean, and clean where a kind has no
# distclean. It is not a command: teardown runs it.
.PHONY: teardown prune std-teardown-clean
teardown:
	@$(if $(CONFIRM),$(call std_confirm,teardown) && )$(STD_TC) teardown $(if $(CONFIRM),--remove )--dirs "$(STD_TEARDOWN_DIRS)" --brewfile Brewfile --clean-cmd '$(STD_SUBMAKE) --no-print-directory std-teardown-clean'
prune:
	@$(if $(CONFIRM),$(call std_confirm,prune) && )$(STD_TC) prune $(if $(CONFIRM),--remove)
std-teardown-clean:
	@rc=0; $(if $(STD_VERB_distclean),$(call std_fan,distclean,keep) || rc=1;) for t in $(std_teardown_clean_only); do $(MAKE) --no-print-directory $$t || rc=1; done; for d in $(STD_TEARDOWN_RELEASE_DIRS) $(STD_WS_MODULES); do rm -rf "$(CURDIR)/$$d" || rc=1; done; exit $$rc

# dev runs its parts at the same time (1.21, make/bin/dev.sh). DEV_PARTS names them; unset, it is every part with a dev
# command. One part runs as it is, with the terminal its own.
.PHONY: dev stop status logs
std_dev = $(if $(and $(DEV_PARTS),$(if $(PART),,x)),$(filter $(addsuffix -dev,$(DEV_PARTS)),$(call std_sel,dev)),$(call std_sel,dev))
dev:
	@$(if $(word 2,$(std_dev)),MAKE="$(STD_SUBMAKE)" bash $(STD_BIN)/dev.sh $(std_dev),$(if $(std_dev),$(STD_SUBMAKE) --no-print-directory $(std_dev),$(call std_fan,dev)))
stop:
	@$(call std_fan,stop,keep)
status:
	@$(call std_fan,status,keep)
logs:
	@$(call std_fan,logs)

.PHONY: reset
reset:
	@$(call std_confirm,local) && { $(if $(filter-out local,$(ENV)),$(call std_refuse,reset only works on ENV=local),true); } && { $(call std_fan,reset); }

.PHONY: build clean distclean
build:
	@$(call std_fan,build)
clean:
	@$(call std_fan,clean)
distclean:
	@$(call std_fan,distclean)
	@$(if $(and $(STD_WS_MODULES),$(if $(PART),,x)),rm -rf ./node_modules,true)

.PHONY: check test test-e2e test-device format
check:
	@$(call std_fan,check)
test:
	@$(call std_fan,test)
test-e2e:
	@$(call std_fan,test-e2e)
test-device:
	@$(call std_fan,test-device)
format:
	@$(call std_fan,format)

.PHONY: deploy smoke test-remote preview promote versions rollback
# check and build only the parts that deploy (STD_ONLY=): firmware, apps and boards are not built for a deploy (1.10). The
# root check and build still run, so prerequisites make/local.mk adds to them still run too.
deploy:
	@$(call std_production_guard) && $(if $(strip $(std_deploy_parts)),$(MAKE) --no-print-directory check STD_ONLY="$(std_deploy_parts)" && $(MAKE) --no-print-directory build STD_ONLY="$(std_deploy_parts)" && { $(call std_fan,deploy); } && $(MAKE) --no-print-directory smoke,$(call std_fan,deploy))
smoke:
	@$(call std_fan,smoke)
test-remote:
	@$(call std_production_guard) && { $(call std_fan,test-remote); }
preview:
	@$(call std_production_guard) && { $(call std_fan,preview); }
promote:
	@$(call std_confirm,production) && { $(call std_fan,promote,,ENV=production); }
versions:
	@$(call std_fan,versions)
rollback:
	@$(call std_production_guard) && { $(call std_fan,rollback); }

.PHONY: release version bump github-release release-push latest
release:
	@$(call std_fan,release)
version:
	@$(call std_fan,version)
# A release belongs to one part: bump and github-release run for PART= (or the only part that has them).
bump:
	@$(call std_single,bump)
github-release:
	@$(call std_single,github-release)
release-push:
	@$(STD_RELEASE) push
latest:
	@$(STD_RELEASE) latest $(if $(PART),--part $(PART))

.PHONY: flash erase monitor debug
flash:
	@$(call std_single,flash)
erase:
	@$(call std_confirm,erase) && { $(call std_single,erase); }
monitor:
	@$(call std_single,monitor)
debug:
	@$(call std_single,debug)

# Cloudflare (cf.sh runs under the secrets for ENV; one call per cloud-worker part)
.PHONY: cf-login cf-logout cf-whoami cf-token-check cf-provision cf-status cf-migrate cf-migrate-list
.PHONY: cf-seed cf-secrets cf-backup cf-wipe cf-destroy
# One token per project: login and logout act on the staging and the production copy whatever ENV is.
cf-login:
	@$(call std_production_guard) && $(STD_CF) login --project "$(PROJECT)"
cf-logout:
	@$(call std_production_guard) && $(STD_CF) logout --project "$(PROJECT)"
cf-whoami:
	@$(STD_CF) whoami --project "$(PROJECT)"
cf-token-check:
	@$(STD_CF) token-check --project "$(PROJECT)" --env "$(ENV)"
# The cf commands that run each Worker's own wrangler set up the parts that are not ready first (std_ready).
$(addprefix cf-,provision status migrate migrate-list seed secrets backup wipe destroy): $(filter $(STD_READY),$(foreach p,$(PARTS),$(if $(and $(filter cloud-worker,$(call std_kind,$(p))),$(if $(PART),$(filter $(PART),$(call std_name,$(p))),x)),$(call std_name,$(p))-ready)))
cf-provision:
	@$(call std_production_guard) && { $(call std_cf_parts,provision); } && $(call std_cf_ota,provision-ota)
cf-status:
	@rc=0; ( $(call std_cf_parts,status) ) || rc=1; $(call std_cf_ota,status-ota) || rc=1; exit $$rc
cf-migrate:
	@$(call std_production_guard) && $(call std_cf_each,migrate)
cf-migrate-list:
	@$(call std_cf_each,migrate,--list)
cf-seed:
	@$(call std_production_guard) && $(call std_cf_each,seed)
cf-secrets:
	@$(call std_production_guard) && $(call std_cf_each,secrets,$(if $(ROTATE),--rotate "$$ROTATE"))
cf-backup:
	@$(call std_cf_each,backup)
cf-wipe:
	@$(call std_confirm,$(ENV)) && $(call std_cf_each,wipe,$(STD_R2_FLAG))
cf-destroy:
	@$(call std_confirm,$(ENV)) && $(call std_cf_each,destroy,$(STD_R2_FLAG))

# Laravel Cloud (lc.sh, 1.17): the project's one token, and for every part that deploys there (kind laravel-go) its own
# <part>-status, <part>-secrets, <part>-backup, <part>-provision, <part>-wipe and <part>-destroy (the last three 1.18). The deploy commands are the same as for every other part.
.PHONY: lc-login lc-logout lc-whoami lc-provision lc-status lc-secrets lc-backup lc-wipe lc-destroy
std_lcl_parts = $(foreach p,$(PARTS),$(if $(and $(filter laravel-go,$(call std_kind,$(p))),$(if $(PART),$(filter $(PART),$(call std_name,$(p))),x)),$(call std_name,$(p))))
std_lcl_each = $(if $(strip $(std_lcl_parts)),for p in $(std_lcl_parts); do $(MAKE) --no-print-directory "$$p-$(1)" || exit $$?; done,$(STD_LIB); log_info "no laravel-go part$(if $(PART), named $(PART))")
lc-login:
	@$(STD_LC) login --project "$(PROJECT)"
lc-logout:
	@$(call std_production_guard) && $(STD_LC) logout --project "$(PROJECT)"
lc-whoami:
	@$(STD_LC) whoami --project "$(PROJECT)" --env "$(ENV)"
lc-status:
	@$(call std_lcl_each,status)
lc-secrets:
	@$(call std_production_guard) && $(if $(and $(ROTATE),$(word 2,$(std_lcl_parts))),$(STD_SUBMAKE) --no-print-directory $(firstword $(std_lcl_parts))-secrets && for p in $(wordlist 2,99,$(std_lcl_parts)); do $(STD_SUBMAKE) --no-print-directory "$$p-secrets" ROTATE= || exit $$?; done,$(call std_lcl_each,secrets))
lc-backup:
	@$(call std_lcl_each,backup)
lc-provision:
	@$(call std_production_guard) && { $(call std_lcl_each,provision); }
lc-wipe:
	@test "$(ENV)" = staging || { echo "lc-wipe is for ENV=staging only"; exit 1; }; $(call std_confirm,staging) && { $(call std_lcl_each,wipe); }
lc-destroy:
	@$(call std_confirm,$(ENV)) && { $(call std_lcl_each,destroy); }

# Secrets (secrets.sh; values never go through make)
.PHONY: secrets-init secrets-set secrets-import secrets-edit secrets-list secrets-check secrets-keygen secrets-rotate
.PHONY: secrets-ci secrets-enroll secrets-recovery secrets-add-machine secrets-remove-machine secrets-sync secrets-doctor
secrets-init:
	@$(STD_SECRETS) init --project "$(PROJECT)" $(if $(GEN),--gen)
secrets-set:
	@$(call std_production_guard) && $(call std_need,NAME) && $(STD_SECRETS) set "$$NAME" --project "$(PROJECT)" --env "$(ENV)"
secrets-import:
	@$(call std_production_guard) && $(call std_need,FILE) && $(if $(filter command line,$(origin ENV)),$(STD_SECRETS) import --file "$$FILE" --project "$(PROJECT)" --env "$(ENV)" $(std_force),$(call std_need,NAME) && $(STD_SECRETS) import "$$NAME" --file "$$FILE" --project "$(PROJECT)" $(std_force))
secrets-edit:
	@$(call std_production_guard) && $(STD_SECRETS) edit --project "$(PROJECT)" --env "$(ENV)"
secrets-list:
	@$(STD_SECRETS) list --project "$(PROJECT)"
secrets-check:
	@$(STD_SECRETS) check --project "$(PROJECT)"
secrets-keygen:
	@$(call std_need,NAME)
	@$(STD_SECRETS) keygen "$$NAME" --project "$(PROJECT)" $(if $(TYPE),--type "$$TYPE")
secrets-rotate:
	@$(call std_production_guard) && $(call std_need,NAME) && $(STD_SECRETS) rotate "$$NAME" --project "$(PROJECT)" --env "$(ENV)"
secrets-ci:
	@$(STD_SECRETS) ci --project "$(PROJECT)"
secrets-enroll:
	@$(STD_SECRETS) enroll
secrets-recovery:
	@$(STD_SECRETS) recovery $(if $(filter 1,$(FORCE)),--force)
secrets-add-machine:
	@$(call std_need,HOST)
	@$(STD_SECRETS) add-machine "$$HOST" --project "$(PROJECT)"
secrets-remove-machine:
	@$(call std_need,HOST)
	@$(STD_SECRETS) remove-machine "$$HOST" --project "$(PROJECT)"
secrets-sync:
	@$(STD_SECRETS) sync
secrets-doctor:
	@$(STD_SECRETS) doctor --project "$(PROJECT)"

# GitHub Actions (gh; actionlint lints the workflows; act runs one job here)
.PHONY: ci-lint ci-status ci-logs ci-run ci-local ci-setup ci-setup-help
STD_NEED_GH := command -v gh >/dev/null 2>&1 || { $(STD_LIB); log_err "gh not found (brew install gh, then gh auth login)"; exit 1; }
STD_NEED_ACTIONLINT := command -v actionlint >/dev/null 2>&1 || { $(STD_LIB); log_err "actionlint not found (brew install actionlint)"; exit 1; }
ci-lint:
	@$(STD_NEED_ACTIONLINT); actionlint
ci-status:
	@$(STD_NEED_GH); gh run list --branch "$$(git branch --show-current)" --limit 5
ci-logs:
	@$(STD_NEED_GH); b="$$(git branch --show-current)"; \
	id=$$(gh run list --branch "$$b" --status failure --limit 1 --json databaseId --jq '.[0].databaseId // empty' 2>/dev/null || true); \
	if [ -n "$$id" ]; then gh run view "$$id" --log-failed; else \
	  id=$$(gh run list --branch "$$b" --limit 1 --json databaseId --jq '.[0].databaseId // empty' 2>/dev/null || true); \
	  [ -n "$$id" ] || { echo "no workflow run on GitHub for $$b" >&2; exit 1; }; \
	  gh run view "$$id" --log; fi
ci-run:
	@$(STD_NEED_GH); gh workflow run checks.yml --ref "$$(git branch --show-current)"

# Everything CI needs, in one run you start: the CI age key (secrets-ci), a read-only deploy key for the secrets repo
# (the project's, SECRETS_REMOTE, whose owner/name is also the variable SECRETS_REPO)
# and, with a hardware part, for the KiCad library, with an altium part for the Altium library (made in ~/.ssh when
# missing, added to the repo when not there yet,
# its private half stored as the repo secret), and the repository variables. Safe to run again: what exists is kept,
# the secrets and variables are set again. It prints no values. The GitHub repository must exist first. The reusable
# workflows' repository (CI_TEMPLATES_REPO) is public and needs no setting; it warns only when that repo is private.
ci-setup:
	@$(STD_NEED_GH); $(STD_LIB); owner="$(GITHUB_OWNER)"; \
	[ -n "$$owner" ] || die "GITHUB_OWNER is not set: add the GitHub remote origin (git remote add origin https://github.com/<owner>/$(PROJECT).git), or put GITHUB_OWNER := <your GitHub account> in $(STD_CONFIG)/config.mk"; \
	repo="$$owner/$(PROJECT)"; \
	gh repo view "$$repo" >/dev/null 2>&1 || die "no GitHub repository $$repo: create it first (gh repo create $$repo --private --description \"...\")"; \
	command -v ssh-keygen >/dev/null 2>&1 || die "ssh-keygen not found"; \
	$(STD_SUBMAKE) --no-print-directory secrets-ci || exit 1; \
	mkdir -p "$$HOME/.ssh" && chmod 700 "$$HOME/.ssh"; \
	deploy_key() { \
	  f="$$HOME/.ssh/$(PROJECT)-ci-$$1"; \
	  if [ -f "$$f" ]; then log_info "deploy key $$f exists"; \
	  else ssh-keygen -q -t ed25519 -N '' -C "$(PROJECT)-ci-$$1" -f "$$f" || die "ssh-keygen failed"; log_ok "created $$f"; fi; \
	  pub="$$(cut -d' ' -f1,2 "$$f.pub")"; \
	  if [ "$$(gh repo deploy-key list --repo "$$2" --json key -q '.[].key' 2>/dev/null | grep -cxF "$$pub" || true)" != 0 ]; then log_info "its public key is already a deploy key of $$2"; \
	  else gh repo deploy-key add "$$f.pub" --repo "$$2" --title "$(PROJECT)-ci-read-only" >/dev/null || die "could not add the deploy key to $$2"; \
	    log_ok "read-only deploy key added to $$2"; fi; \
	  gh secret set "$$3" --repo "$$repo" <"$$f" || die "could not set the secret $$3 of $$repo"; \
	  log_ok "secret $$3 of $$repo set"; \
	}; \
	srepo="$$(github_repo_slug "$(SECRETS_REMOTE)")"; \
	[ -n "$$srepo" ] || die "SECRETS_REMOTE '$(SECRETS_REMOTE)' is not a GitHub repository: the CI jobs clone the secrets repo from GitHub"; \
	deploy_key secrets "$$srepo" SECRETS_DEPLOY_KEY; \
	gh variable set SECRETS_REPO --repo "$$repo" --body "$$srepo" && log_ok "variable SECRETS_REPO of $$repo set ($$srepo)"; \
	if [ -n "$(std_hw_shared_lib)" ]; then \
	  klib="$(KICAD_LIBRARY_PROJECT)"; [ -n "$$klib" ] || klib="$$owner/kicad-library"; \
	  deploy_key kicad "$$klib" KICAD_LIBRARY_DEPLOY_KEY; \
	  gh variable set KICAD_LIBRARY_REPO --repo "$$repo" --body "$$klib" && log_ok "variable KICAD_LIBRARY_REPO of $$repo set ($$klib)"; \
	elif echo " $(STD_KINDS) " | grep -q ' hardware '; then log_info "every hardware part uses its own library (<part>_LIBRARY := local): no KiCad library deploy key"; \
	fi; \
	if [ -n "$(std_altium_parts)" ]; then \
	  alib="$(ALTIUM_LIBRARY_PROJECT)"; [ -n "$$alib" ] || alib="$$owner/altium-library"; \
	  deploy_key altium "$$alib" ALTIUM_LIBRARY_DEPLOY_KEY; \
	  gh variable set ALTIUM_LIBRARY_REPO --repo "$$repo" --body "$$alib" && log_ok "variable ALTIUM_LIBRARY_REPO of $$repo set ($$alib)"; \
	fi; \
	vis=$$(gh repo view "$(CI_TEMPLATES_REPO)" --json visibility -q .visibility 2>/dev/null || true); \
	case "$$vis" in PRIVATE | INTERNAL) log_warn "CI_TEMPLATES_REPO $(CI_TEMPLATES_REPO) is not public: on it, Settings > Actions > General > Access must allow the repositories of $$owner";; esac; \
	log_ok "CI for $$repo is set up: make ci-run starts the checks"

# The hardware parts that use the shared KiCad library (not <part>_LIBRARY := local): non-empty when CI needs its deploy key.
std_hw_shared_lib = $(strip $(foreach p,$(PARTS),$(if $(filter hardware,$(call std_kind,$(p))),$(if $(filter local,$($(call std_name,$(p))_LIBRARY)),,$(call std_name,$(p))))))
# The altium parts: non-empty when CI needs the Altium library's deploy key (their check runs the library's check, 1.4).
std_altium_parts = $(strip $(foreach p,$(PARTS),$(if $(filter altium,$(call std_kind,$(p))),$(call std_name,$(p)))))

# The commands make ci-setup runs, printed for you to run by hand instead. They print no values; the keys stay
# in ~/.ssh and in the GitHub secrets. GITHUB_OWNER is the project's (its origin); the secrets repo is SECRETS_REMOTE.
ci-setup-help:
	@$(STD_LIB); owner="$(GITHUB_OWNER)"; \
	if [ -z "$$owner" ]; then log_warn "GITHUB_OWNER is not set: add the GitHub remote origin, or put GITHUB_OWNER := <your GitHub account> in $(STD_CONFIG)/config.mk, then run this again"; owner='<owner>'; fi; \
	srepo="$$(github_repo_slug "$(SECRETS_REMOTE)")"; [ -n "$$srepo" ] || srepo="$$owner/secrets"; \
	printf '%s\n' "# CI setup for $(PROJECT). Run these yourself, in this order." ""; \
	printf '%s\n' "# 1. the age key the CI jobs decrypt with: stored as the secret SOPS_AGE_KEY of $$owner/$(PROJECT)" \
	  "make secrets-ci" ""; \
	printf '%s\n' "# 2. a read-only deploy key for the secrets repo (the CI jobs clone it with it)" \
	  "ssh-keygen -t ed25519 -N '' -C $(PROJECT)-ci-secrets -f ~/.ssh/$(PROJECT)-ci-secrets" \
	  "gh repo deploy-key add ~/.ssh/$(PROJECT)-ci-secrets.pub --repo $$srepo --title $(PROJECT)-ci-read-only" \
	  "gh secret set SECRETS_DEPLOY_KEY --repo $$owner/$(PROJECT) < ~/.ssh/$(PROJECT)-ci-secrets" ""; \
	klib="$(KICAD_LIBRARY_PROJECT)"; [ -n "$$klib" ] || klib="$$owner/kicad-library"; \
	if [ -n "$(std_hw_shared_lib)" ]; then \
	  printf '%s\n' "# 3. the same for the shared KiCad library $$klib (the hardware jobs clone it; it is a private repo)" \
	    "ssh-keygen -t ed25519 -N '' -C $(PROJECT)-ci-kicad -f ~/.ssh/$(PROJECT)-ci-kicad" \
	    "gh repo deploy-key add ~/.ssh/$(PROJECT)-ci-kicad.pub --repo $$klib --title $(PROJECT)-ci-read-only" \
	    "gh secret set KICAD_LIBRARY_DEPLOY_KEY --repo $$owner/$(PROJECT) < ~/.ssh/$(PROJECT)-ci-kicad" ""; \
	fi; \
	alib="$(ALTIUM_LIBRARY_PROJECT)"; [ -n "$$alib" ] || alib="$$owner/altium-library"; \
	if [ -n "$(std_altium_parts)" ]; then \
	  printf '%s\n' "# 3b. the same for the shared Altium library $$alib (the altium jobs check its submodule out with it)" \
	    "ssh-keygen -t ed25519 -N '' -C $(PROJECT)-ci-altium -f ~/.ssh/$(PROJECT)-ci-altium" \
	    "gh repo deploy-key add ~/.ssh/$(PROJECT)-ci-altium.pub --repo $$alib --title $(PROJECT)-ci-read-only" \
	    "gh secret set ALTIUM_LIBRARY_DEPLOY_KEY --repo $$owner/$(PROJECT) < ~/.ssh/$(PROJECT)-ci-altium" ""; \
	fi; \
	printf '%s\n' "# 4. repository variables (names, not secrets) the workflows read" \
	  "gh variable set SECRETS_REPO --repo $$owner/$(PROJECT) --body $$srepo"; \
	if [ -n "$(std_hw_shared_lib)" ]; then \
	  printf '%s\n' "gh variable set KICAD_LIBRARY_REPO --repo $$owner/$(PROJECT) --body $$klib"; \
	fi; \
	if [ -n "$(std_altium_parts)" ]; then \
	  printf '%s\n' "gh variable set ALTIUM_LIBRARY_REPO --repo $$owner/$(PROJECT) --body $$alib"; \
	fi; \
	if [ "$(CI_TEMPLATES_REPO)" != mayankgautam-me/ci-templates ]; then \
	  printf '%s\n' "" "# Only if CI_TEMPLATES_REPO ($(CI_TEMPLATES_REPO)) is private: on it, Settings > Actions > General > Access" \
	    "# must allow the repositories of $$owner (the public default needs nothing)"; \
	fi; \
	printf '%s\n' "" "# Then check the workflows: make ci-lint, and one job here: make ci-local JOB=<job>"

# One job of .github/workflows/$(CI_LOCAL_WORKFLOW) on this machine, in Docker, with act. Jobs run as linux/amd64
# (CI_LOCAL_PLATFORM), like GitHub's hosted Linux runners: some images (kicad/kicad) have no arm64 build, and on Apple
# Silicon Docker emulates amd64. CI_LOCAL_PLATFORM= (empty) uses the machine's own. act fetches the reusable workflows
# from CI_TEMPLATES_REPO (public: no token needed; GITHUB_TOKEN in the environment only when it is private, and for
# jobs that call the GitHub API), and the job's secrets from .secrets in the project
# root (in .gitignore: it can hold secrets). JOB unset lists the jobs.
CI_LOCAL_PLATFORM ?= linux/amd64
CI_LOCAL_WORKFLOW ?= checks.yml
ci-local:
	@$(STD_LIB); \
	command -v act >/dev/null 2>&1 || die "act not found (brew install act, or make setup)"; \
	$(std_docker); \
	[ "$$(git rev-parse --git-dir 2>/dev/null)" = "$$(git rev-parse --git-common-dir 2>/dev/null)" ] || die "this is a git worktree: its .git points outside the folder, so git inside the job's container fails; run make ci-local from a normal clone"; \
	wf=".github/workflows/$(CI_LOCAL_WORKFLOW)"; \
	[ -f "$$wf" ] || die "no $$wf (CI_LOCAL_WORKFLOW names the workflow file)"; \
	arch=''; if [ -n "$(CI_LOCAL_PLATFORM)" ]; then arch="--container-architecture $(CI_LOCAL_PLATFORM)"; fi; \
	if [ -z "$$JOB" ]; then act -W "$$wf" $$arch -l; log_info "run one with make ci-local JOB=<job>"; exit 0; fi; \
	act -W "$$wf" $$arch -j "$$JOB"

# The project's own targets come last, so they can add to or replace the above.
-include make/local.mk
