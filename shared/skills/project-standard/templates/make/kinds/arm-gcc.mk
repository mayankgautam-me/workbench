# project-standard v1.26 (managed: refresh with the project-standard skill, put project changes in make/local.mk)
#
# Kind arm-gcc: a bare-metal arm-none-eabi firmware part (CubeMX export, libopencm3, own Makefile).
#
# make/project.mk declares it as   <name>:arm-gcc[:<dir>]   and sets <name>_PROBE and, for
# probe-rs, <name>_CHIP. The part's own CMakeLists.txt or Makefile does the compiling; this kind
# gives it the standard commands and the flashing, debugging and release around it.

# Its GitHub Release files are a build for production only: release-assets and github-release refuse any other ENV
# (1.20, std_release_env in common.mk).
STD_RELEASE_ENV_arm-gcc := production

# --- shared firmware helpers --------------------------------------------------------------------
# The same block is in every firmware kind (zephyr, espidf, pio, arm-gcc, circuitpython); the first
# kind included defines it. Helpers are recursive variables expanded when a recipe runs, called as
# $(call name,part,dir,...). They are shell text: one line, `$$` for the shell, no `#`.
ifndef STD_FW_HELPERS
STD_FW_HELPERS := 1

# west build --pristine value (auto rebuilds from scratch only when the configuration changed)
PRISTINE ?= auto
# serial ports looked at when PORT= is not given
STD_PORT_GLOB ?= /dev/cu.usbmodem* /dev/cu.usbserial* /dev/cu.SLAB* /dev/ttyACM* /dev/ttyUSB*

# Shell prelude: strict mode, Tokyo Night colour on a TTY, say/ok/warn/bad/die/have/ports.
STD_FW_SH = set -euo pipefail; \
  if [ -t 1 ] && [ -z "$${NO_COLOR:-}" ]; then c_ok=$$'\033[38;2;158;206;106m'; c_warn=$$'\033[38;2;224;175;104m'; c_err=$$'\033[38;2;247;118;142m'; c_info=$$'\033[38;2;122;162;247m'; c_0=$$'\033[0m'; else c_ok=; c_warn=; c_err=; c_info=; c_0=; fi; \
  problems=0; \
  say() { printf '%s>%s %s\n' "$$c_info" "$$c_0" "$$*"; }; \
  ok() { printf '  %sok%s    %s\n' "$$c_ok" "$$c_0" "$$*"; }; \
  hint() { case "$$*" in *"brew install"*) bash "$(CURDIR)/$(STD_BIN)/packages.sh" translate "$$*" 2>/dev/null || printf '%s' "$$*";; *) printf '%s' "$$*";; esac; }; \
  warn() { printf '  %swarn%s  %s\n' "$$c_warn" "$$c_0" "$$(hint "$$*")"; }; \
  bad() { printf '  %smiss%s  %s\n' "$$c_err" "$$c_0" "$$(hint "$$*")"; problems=$$((problems + 1)); }; \
  die() { printf '%serror%s %s\n' "$$c_err" "$$c_0" "$$(hint "$$*")" >&2; exit 1; }; \
  have() { command -v "$$1" >/dev/null 2>&1; }; \
  ports() { ls -d $(STD_PORT_GLOB) 2>/dev/null || true; };

# Sets $$port: PORT= when given, else the only serial port connected; several or none is an error.
STD_FW_PORT = port="$(PORT)"; \
  if [ -z "$$port" ]; then \
    list=$$(ports); n=$$(printf '%s' "$$list" | grep -c . || true); \
    [ "$$n" -gt 0 ] || die "no serial port found (looked for $(STD_PORT_GLOB)): plug the board in or pass PORT=/dev/..."; \
    [ "$$n" -eq 1 ] || die "several serial ports, pick one with PORT=...: $$(echo $$list)"; \
    port="$$list"; \
  fi; \
  say "port $$port";

# Defines logged LOGFILE CMD...: runs an interactive CMD on a pseudo-terminal and keeps a copy of
# everything it prints in LOGFILE (script(1): BSD syntax on macOS, util-linux syntax elsewhere).
STD_FW_LOGGED = logged() { log="$$1"; shift; mkdir -p "$$(dirname "$$log")"; say "console log: $$log"; \
  if [ "$$(uname -s)" = Darwin ]; then script -q "$$log" "$$@"; else script -q -e -c "$$(printf '%q ' "$$@")" "$$log"; fi; };

# $(call std_fw_version_sh,dir): sets $$ver from dir/VERSION (Zephyr VERSION_MAJOR/... format or a
# plain first line) or dir/version.txt; empty when neither exists.
std_fw_version_sh = ver=; vf="$(CURDIR)/$(1)/VERSION"; [ -f "$$vf" ] || vf="$(CURDIR)/$(1)/version.txt"; \
  if [ -f "$$vf" ]; then \
    if grep -q '^VERSION_MAJOR' "$$vf"; then \
      ver=$$(sed -nE 's/^(VERSION_MAJOR|VERSION_MINOR|PATCHLEVEL)[[:space:]]*=[[:space:]]*([0-9]+).*/\2/p' "$$vf" | paste -sd. -); \
      x=$$(sed -nE 's/^EXTRAVERSION[[:space:]]*=[[:space:]]*([^[:space:]]+).*/\1/p' "$$vf"); [ -z "$$x" ] || ver="$$ver-$$x"; \
    else ver=$$(head -n 1 "$$vf" | tr -d '[:space:]'); fi; \
  fi;

# $(call std_fw_print_version,part,dir)
std_fw_print_version = $(STD_FW_SH) $(call std_fw_version_sh,$(2)) printf '%s %s\n' "$(1)" "$${ver:-unknown (no $(2)/VERSION)}"

# $(call std_fw_pin,VAR,VALUE): set VAR := VALUE in make/project.mk (rewrites the line or appends it).
std_fw_pin = pf=make/project.mk; [ -f "$$pf" ] || die "make/project.mk not found (run from the project root)"; \
  if grep -qE '^$(1)[[:space:]]*[:?]?=' "$$pf"; then \
    awk -v n='$(2)' '/^$(1)[[:space:]]*[:?]?=/ { sub(/=.*/, "= " n) } { print }' "$$pf" > "$$pf.tmp" && mv "$$pf.tmp" "$$pf"; \
  else printf '%s := %s\n' '$(1)' '$(2)' >> "$$pf"; fi; \
  ok "$(1) = $(2) in $$pf";

# Signing keys come from the secrets repo through `secrets.sh with-file NAME -- cmd ... {}` (a
# mode-600 temp file that is removed afterwards). SIGNING_KEY=path uses a local key file instead.
std_fw_secrets = PROJECT="$(PROJECT)" "$(abspath $(STD_BIN))/secrets.sh"
std_fw_with_key = $(if $(SIGNING_KEY),,$(std_fw_secrets) with-file $(1) --)
std_fw_keyarg = $(if $(SIGNING_KEY),$(abspath $(SIGNING_KEY)),{})
std_fw_key_file = $(SECRETS_DIR)/$(PROJECT)/keys/$(1).sops

# $(call std_fw_keygen,part,keyname,type): create the key in the secrets repo, never overwrite one.
std_fw_keygen = $(STD_FW_SH) f="$(call std_fw_key_file,$(2))"; \
  [ ! -e "$$f" ] || die "signing key $(2) already exists ($$f): not overwriting it. Rotating it on purpose is a secrets.sh rotate job, and devices signed with the old key need a probe to move."; \
  say "creating signing key $(2) ($(3)) in the secrets repo"; \
  $(std_fw_secrets) keygen $(2) --type $(3); \
  ok "key $(2) stored encrypted in $$f"; \
  say "it is backed up with the secrets repo. Devices that boot images signed with it accept only images signed with it.";

# $(call std_fw_key_check,part,keyname): doctor line for a signing key.
std_fw_key_check = if [ -n "$(SIGNING_KEY)" ]; then if [ -f "$(SIGNING_KEY)" ]; then ok "signing key $(SIGNING_KEY) (SIGNING_KEY)"; else bad "SIGNING_KEY=$(SIGNING_KEY) does not exist"; fi; \
  elif [ -f "$(call std_fw_key_file,$(2))" ]; then ok "signing key $(2) in the secrets repo"; \
  else bad "signing key $(2) missing from $(SECRETS_DIR)/$(PROJECT)/keys: make $(1)-keygen (or restore it)"; fi;

# $(call std_fw_ports_check): doctor line for serial ports.
std_fw_ports_check = n=$$(ports | grep -c . || true); \
  if [ -n "$(PORT)" ]; then if [ -e "$(PORT)" ]; then ok "port $(PORT)"; else bad "PORT=$(PORT) does not exist"; fi; \
  elif [ "$$n" -eq 1 ]; then ok "serial port $$(ports)"; \
  elif [ "$$n" -gt 1 ]; then warn "several serial ports, pass PORT=: $$(echo $$(ports))"; \
  else warn "no serial port connected (fine unless you flash or monitor over serial)"; fi;

# $(call std_fw_doctor_end,part)
std_fw_doctor_end = if [ "$$problems" -eq 0 ]; then ok "$(1) ready"; else die "$(1): $$problems problem(s), fixes above"; fi

# In a tag pipeline (CI_COMMIT_TAG set) only a <part>-v* tag releases the part; locally always true.
std_fw_tag_ok = case "$${GITHUB_REF_NAME:-$${CI_COMMIT_TAG:-}}" in ""|$(1)-v*) true;; *) false;; esac

# $(call std_fw_release_gate,part) (1.21): starts <part>-release and ends in &&, so the release sits on the same shell line. In
# this order: a tag of another part has nothing to do here (exit 0), CHANNEL=ota was typed on the command line (std_channel),
# and there is an OTA bucket. Without a bucket nothing can be published, so the release fails instead of only saying so.
std_fw_release_gate = if ! { $(call std_fw_tag_ok,$(1)); }; then echo "$(1): tag $${GITHUB_REF_NAME:-$${CI_COMMIT_TAG:-}} is not a $(1) release, nothing to do"; exit 0; fi; \
  $(call std_channel,$(1),ota) && { [ -n "$(strip $($(1)_OTA_BUCKET))" ] || { echo "error $(1): no OTA bucket, so nothing was published: set OTA_BUCKET (or $(1)_OTA_BUCKET) in make/project.mk" >&2; exit 1; }; } &&

# Refuses releases outside staging and production (the OTA store is remote).
std_fw_remote_env = $(STD_FW_SH) case "$(ENV)" in staging|production) ;; *) die "release uploads to the OTA store: run it with ENV=staging or ENV=production";; esac

# $(call std_fw_release,part,dir,object-name), after $(STD_FW_SH) and f=FILE: uploads FILE to the
# OTA bucket as <prefix>/<ver>/<name> and <prefix>/latest/<name> (and stable/ with PROMOTE=1),
# through wrangler under `secrets.sh exec --env ENV`, then runs <part>_RELEASE_HOOK when set.
std_fw_release = $(call std_fw_version_sh,$(2)) \
  [ -n "$$ver" ] || die "no version: write it to $(2)/VERSION"; \
  [ -f "$$f" ] || die "$$f not found: the build did not produce it"; \
  bucket="$($(1)_OTA_BUCKET)"; [ -n "$$bucket" ] || die "no OTA bucket: set OTA_BUCKET (or $(1)_OTA_BUCKET) in make/project.mk"; \
  pfx="$($(1)_OTA_PREFIX)"; key="$$pfx/$$ver/$(3)"; \
  set -- "$$bucket/$$key" "$$bucket/$$pfx/latest/$(3)"; \
  if [ "$(PROMOTE)" = 1 ]; then set -- "$$@" "$$bucket/$$pfx/stable/$(3)"; fi; \
  sha=$$({ sha256sum "$$f" 2>/dev/null || shasum -a 256 "$$f"; } | cut -d' ' -f1); \
  [ -z "$${image_sha:-}" ] || [ "$$sha" = "$$image_sha" ] || die "$$f is not the image its check passed (sha256 $$sha, the build recorded $$image_sha): nothing was uploaded"; \
  say "release $(1) $$ver to $$bucket/$$pfx ($(ENV)), sha256 $$sha"; \
  $(std_fw_secrets) exec --env $(ENV) -- bash -c 'set -euo pipefail; f="$$1"; shift; for k in "$$@"; do $($(1)_WRANGLER) r2 object put "$$k" --file "$$f" --remote; done' _ "$$f" "$$@"; \
  for k in "$$@"; do ok "uploaded $$k"; done; \
  export VERSION="$$ver" SHA256="$$sha" OTA_BUCKET="$$bucket" OTA_KEY="$$key" OTA_FILE="$$f"; \
  $(call $(if $($(1)_RELEASE_HOOK),std_fw_release_hook,std_fw_noop),$(1))
std_fw_release_hook = say "running $(1)_RELEASE_HOOK"; $($(1)_RELEASE_HOOK)
std_fw_noop = :

# $(call std_fw_provision,part): SERIAL= is required; runs <part>_PROVISION (a shell command line
# from make/project.mk, with SERIAL, PART, PORT and PROBE exported). Without one it fails (1.21): a flash alone sets up no unit.
std_fw_provision = $(STD_FW_SH) $(if $(strip $($(1)_PROVISION)),,die "$(1)_PROVISION is not set: set it in make/project.mk to the command that sets up one unit (it gets SERIAL PART PORT PROBE); make $(1)-flash only flashes";) serial="$(SERIAL)"; \
  [ -n "$$serial" ] || die "SERIAL= is required: the serial number of the device being provisioned"; \
  case "$$serial" in *[!A-Za-z0-9._-]*) die "SERIAL=$$serial: letters, digits, dot, dash and underscore only";; esac; \
  export SERIAL="$$serial" PART="$(1)" PORT="$(PORT)" PROBE="$(PROBE)"; \
  say "provisioning $(1) serial $$serial"; \
  $($(1)_PROVISION)

# $(call std_fw_hook,part,VAR,what): run the shell command line in VAR or explain that it is unset.
std_fw_hook = $(STD_FW_SH) $(call $(if $($(2)),std_fw_hook_run,std_fw_hook_missing),$(1),$(2),$(3))
std_fw_hook_run = say "running $(2)"; $($(2))
std_fw_hook_missing = die "$(3): set $(2) in make/project.mk to the command that does it for this board"

# $(call std_fw_hooks,part,verbs) (1.21): the board commands only a project can write. For each verb whose setting
# <part>_<VAR> (STD_FW_HOOK_<verb>) is a shell command line in make/project.mk it declares <part>-<verb>, which runs that
# command through std_fw_hook. An unset one is no command at all: make says there is no rule for it and help does not list
# it. factory-reset needs CONFIRM=erase and flash-first CONFIRM=fuse. A test-device that replaces the firmware asks for it in
# its own setting: <part>_TEST_DEVICE = $(call std_confirm,erase) && ...
STD_FW_HOOK_factory-reset := FACTORY_RESET
STD_FW_HOOK_bootloader := BOOTLOADER
STD_FW_HOOK_partitions := PARTITIONS
STD_FW_HOOK_size-browse := SIZE_BROWSE
STD_FW_HOOK_flash-first := FLASH_FIRST
STD_FW_HOOK_test-device := TEST_DEVICE
STD_FW_HOOK_shell := SHELL
STD_FW_HOOK_SAY_factory-reset := Delete the user data and keep the firmware and needs CONFIRM=erase
STD_FW_HOOK_SAY_bootloader := Put the board in its update mode
STD_FW_HOOK_SAY_partitions := Print the flash layout
STD_FW_HOOK_SAY_size-browse := Show what takes the space in a browser
STD_FW_HOOK_SAY_flash-first := First write to a blank chip which may lock it and needs CONFIRM=fuse
STD_FW_HOOK_SAY_test-device := Run the tests on a real board
STD_FW_HOOK_SAY_shell := Open a shell in the build environment
STD_FW_HOOK_CONFIRM_factory-reset := erase
STD_FW_HOOK_CONFIRM_flash-first := fuse
define std_fw_hook_cmd
$(call $(if $(filter test-device,$(2)),std_verb,std_extra),$(1),$(2),firmware,$(STD_FW_HOOK_SAY_$(2)))
.PHONY: $(1)-$(2)
$(1)-$(2):
	@$(if $(STD_FW_HOOK_CONFIRM_$(2)),$$(call std_confirm,$(STD_FW_HOOK_CONFIRM_$(2))) && ){ $$(call std_fw_hook,$(1),$(1)_$(STD_FW_HOOK_$(2)),$(2)); }

endef
std_fw_hooks = $(foreach v,$(2),$(if $(strip $($(1)_$(STD_FW_HOOK_$(v)))),$(call std_fw_hook_cmd,$(1),$(v))))

# $(call std_fw_board,part,reboot-helper,dir,hook-verbs) (1.21): the board commands every firmware kind has: <part>-ports,
# <part>-reboot (the kind's own helper, called with part and dir) and the project's hooks among hook-verbs.
define std_fw_board
$(call std_extra,$(1),ports,firmware,List the serial ports and the debug probes read only)
$(call std_extra,$(1),reboot,firmware,Restart the board through PORT or the probe and write nothing)
.PHONY: $(1)-ports $(1)-reboot
$(1)-ports:
	@$$(call std_fw_ports_list,$(1))
$(1)-reboot:
	@$$(call $(2),$(1),$(3))

$(call std_fw_hooks,$(1),$(4))
endef

# $(call std_fw_ports_list,part): every serial port, then what each probe tool that is installed lists. Listing only: nothing
# here connects to a chip. J-Link and ST-Link probes come from probe-rs or nrfutil (JLinkExe and st-info touch the board).
std_fw_ports_list = $(STD_FW_SH) say "$(1): serial ports"; list=$$(ports); \
  if [ -n "$$list" ]; then printf '%s\n' "$$list" | sed 's/^/  /'; else warn "none (looked for $(STD_PORT_GLOB)): plug the board in"; fi; \
  for t in 'probe-rs list' 'nrfutil device list' 'dfu-util -l'; do have "$${t%% *}" || continue; \
    say "$$t"; $$t 2>&1 < /dev/null | sed 's/^/  /' || warn "$$t failed"; done
# The esptool arguments that restart an Espressif chip on $$port: it connects, reads the MAC and resets into the firmware.
STD_FW_ESPTOOL_RESET = -p "$$port" --after hard_reset --no-stub read_mac
# $(call std_fw_no_reboot,part,why)
std_fw_no_reboot = die "PROBE=$($(1)_P) cannot restart the board: $(2)"

# <part>_FLASH_ERASES (1.21): the PROBE values with which make <part>-flash erases the whole chip, its bootloader with it (for
# example openocd). std_fw_flash_refused,part is 1 when flash is to be refused: the PROBE is one of them and CONFIRM=erase was
# not typed. <part>-flash then has no prerequisite (no setup and no build), and std_fw_flash_guard,part, at the start of the
# shell line that flashes, refuses. Unset: both are empty.
std_fw_flash_refused = $(if $(filter $($(1)_FLASH_ERASES),$($(1)_P)),$(if $(and $(filter command line,$(origin CONFIRM)),$(filter erase,$(CONFIRM)),$(filter 1,$(words $(CONFIRM)))),,1))
std_fw_flash_guard = $(if $(call std_fw_flash_refused,$(1)),{ $(call std_refuse,flashing with PROBE=$($(1)_P) erases the whole chip and its bootloader with it ($(1)_FLASH_ERASES): this needs CONFIRM=erase on the make command line); };)

# Per-environment defines (1.8). <part>_ENV_DEFINES_<env> := NAME=value NAME2="a string" in make/project.mk, for env
# local, staging or production: C preprocessor defines that every compile of the part gets for ENV (make <part>-build
# ENV=staging; flash and release build first). Words split at spaces outside double quotes; a double-quoted value keeps
# its quotes, so it is a C string literal. No setting for ENV: no defines, the code's own defaults apply. A build
# records them in <build dir>/std-env (env=<ENV>, then one define per line): a build whose stamp differs from ENV's
# defines is made again from scratch, and a flash or release of such a build (NOBUILD=1) refuses.
# 1.12: a build folder that has no stamp is made again from scratch too, and the defines reach the build tool on every
# build, an empty set included (it clears a set a cache such as CMakeCache.txt kept). The build also records the sha256
# of the images it made (<build dir>/std-env.sha256), and std_fw_env_check compares them right before a flash or upload,
# so an image another build replaced is never shipped. Every build, flash and release holds the build folder's lock.
std_fw_env_defs = $(strip $($(1)_ENV_DEFINES_$(ENV)))
# $(call std_fw_env_sh,part): sets $$envdefs (one define per line, empty without a setting), $$envflags (each define as
# a single-quoted shell word '-DNAME=value', for a compiler run through a shell, a CMake UNIX_COMMAND list and
# PlatformIO's build flags) and $$envlist (the defines as a CMake list, ;-separated). A malformed setting stops.
std_fw_env_sh = envraw='$(subst ','\'',$(call std_fw_env_defs,$(1)))'; \
  envdefs=$$(printf '%s\n' "$$envraw" | awk '{ n = length($$0); w = ""; has = 0; q = 0; \
    for (i = 1; i <= n; i++) { c = substr($$0, i, 1); \
      if (c == "\\" && q && i < n) { w = w c substr($$0, i + 1, 1); i++; continue } \
      if (c == "\"") q = !q; \
      if (!q && (c == " " || c == "\t")) { if (has) print w; w = ""; has = 0; continue } \
      w = w c; has = 1 } \
    if (q) exit 3; if (has) print w }') || die "$(1)_ENV_DEFINES_$(ENV): a double quote is not closed"; \
  bad=$$(printf '%s\n' "$$envdefs" | grep -vE '^([A-Za-z_][A-Za-z0-9_]*(=.*)?)?$$' || true); \
  [ -z "$$bad" ] || die "$(1)_ENV_DEFINES_$(ENV): not NAME or NAME=value: $$(printf '%s\n' "$$bad" | paste -sd ' ' -)"; \
  envflags=$$(printf '%s\n' "$$envdefs" | awk 'NF { m = split($$0, p, "\047"); s = p[1]; for (j = 2; j <= m; j++) s = s "\047\\\047\047" p[j]; printf "%s\047-D%s\047", (k++ ? " " : ""), s }'); \
  envlist=$$(printf '%s\n' "$$envdefs" | paste -sd ';' -);
# after std_fw_env_sh: names the defines of ENV, when there are any
std_fw_env_say = [ -z "$$envdefs" ] || say "$(1): defines for ENV=$(ENV): $$(printf '%s\n' "$$envdefs" | paste -sd ' ' -)";
# $(call std_fw_env_old,build-dir): $$old (the defines its stamp records, empty without one) and $$oldenv (its ENV).
std_fw_env_old = old=; oldenv=; if [ -f "$(1)/std-env" ]; then old=$$(tail -n +2 "$(1)/std-env"); oldenv=$$(sed -n '1s/^env=//p' "$(1)/std-env"); fi;
# $(call std_fw_env_fresh,part,build-dir,wipe), after std_fw_env_sh and std_fw_lock, before a build: when the build in
# build-dir was made with other defines, or for another ENV (1.20: a cache in it may keep that ENV's settings, such as
# a debug overlay a project adds for local), or the folder holds files but no stamp (a cache in it may hold any
# defines), runs the shell command wipe, so it is made again. Then forgets the images it recorded: until the new build
# stamps them, a check refuses the folder (a build that fails or is stopped leaves none it would pass).
std_fw_env_fresh = $(call std_fw_env_old,$(2)) std_files=$$(ls -A "$(2)" 2>/dev/null || true); \
  if [ "$$old" != "$$envdefs" ] || { [ -f "$(2)/std-env" ] && [ "$$oldenv" != "$(ENV)" ]; } || { [ -n "$$std_files" ] && [ ! -f "$(2)/std-env" ]; }; then \
    if [ -f "$(2)/std-env" ] && [ "$$old" != "$$envdefs" ]; then say "$(1): the build in $(2) was made for ENV=$${oldenv:-unknown}, ENV=$(ENV) has other defines: building it again from scratch"; \
    elif [ -f "$(2)/std-env" ]; then say "$(1): the build in $(2) was made for ENV=$${oldenv:-unknown}, not ENV=$(ENV): building it again from scratch"; \
    elif [ -n "$$std_files" ]; then say "$(1): the build in $(2) has no ENV stamp (std-env): building it again from scratch"; fi; $(3); fi; \
  rm -f "$(2)/std-env.sha256";
# Defines std_sha FILE: its sha256 (sha256sum, else shasum).
std_fw_sha_fn = std_sha() { { sha256sum "$$1" 2>/dev/null || shasum -a 256 "$$1"; } | cut -d' ' -f1; };
# $(call std_fw_env_stamp,build-dir,images), after a build and its signing: std-env (the ENV and its defines) and
# std-env.sha256, a line "<sha256>  <path>" for each of images (shell words, relative to build-dir or absolute) that is
# there. std-env.sha256 is written last, so a folder with one holds a finished build.
std_fw_env_stamp = mkdir -p "$(1)"; $(std_fw_sha_fn) std_dir="$(1)"; : > "$$std_dir/std-env.sha256.tmp"; \
  for std_img in $(2); do case "$$std_img" in /*) std_f="$$std_img";; *) std_f="$$std_dir/$$std_img";; esac; \
    if [ -f "$$std_f" ]; then printf '%s  %s\n' "$$(std_sha "$$std_f")" "$${std_img\#"$$std_dir/"}" >> "$$std_dir/std-env.sha256.tmp"; fi; done; \
  printf 'env=%s\n%s\n' "$(ENV)" "$$envdefs" > "$$std_dir/std-env"; mv "$$std_dir/std-env.sha256.tmp" "$$std_dir/std-env.sha256";
# $(call std_fw_env_check,part,build-dir[,image]): right before a flash or an upload, after std_fw_lock on build-dir (in
# the same shell as the flash or upload, so no build can change the folder in between). Refuses a build made with other
# defines than ENV's, one made for another ENV (1.20: the ENV its stamp names, so a local build is never shipped as a
# production one even when the two have the same defines), and one whose recorded images are not the files there now
# (another build replaced them). With
# image (a file of the build, relative to build-dir or absolute), the build must have recorded it: a build from before
# 1.12, or one that failed or still runs, has no record and is refused. Sets $$image_sha to the image's sha256, which
# std_fw_release compares with what it uploads. A project's own OTA or upload target calls it the same way (SKILL.md).
std_fw_env_check = $(call std_fw_env_sh,$(1)) $(call std_fw_env_old,$(2)) \
  [ "$$old" = "$$envdefs" ] || die "the build in $(2) was made for ENV=$${oldenv:-unknown}, and $(1)_ENV_DEFINES_$(ENV) differs: build it again with ENV=$(ENV) (without NOBUILD=1)"; \
  $(std_fw_sha_fn) std_dir="$(2)"; std_rec="$$std_dir/std-env.sha256"; image_sha=; \
  $(if $(3),[ -f "$$std_rec" ] || die "the build in $(2) has no record of its images (std-env.sha256; a build from before 1.12 or one that failed or is still running): build it again with ENV=$(ENV) (without NOBUILD=1)";) \
  [ "$$oldenv" = "$(ENV)" ] || die "the build in $(2) was made for ENV=$${oldenv:-unknown}, not ENV=$(ENV): build it again with ENV=$(ENV) (without NOBUILD=1)"; \
  if [ -f "$$std_rec" ]; then while read -r std_h std_p; do [ -n "$$std_p" ] || continue; \
    case "$$std_p" in /*) std_f="$$std_p";; *) std_f="$$std_dir/$$std_p";; esac; \
    [ -f "$$std_f" ] || die "$$std_f is gone since the build that recorded it: build it again with ENV=$(ENV)"; \
    [ "$$(std_sha "$$std_f")" = "$$std_h" ] || die "$$std_f is not the image the build for ENV=$${oldenv:-unknown} made (another build changed it): build it again with ENV=$(ENV), one build per folder at a time"; \
  done < "$$std_rec"; fi; \
  $(if $(3),std_img="$(3)"; std_img="$${std_img\#"$$std_dir/"}"; image_sha=$$(awk -v p="$$std_img" '{ h = $$1; sub(/^[^ ]+  /, "") } $$0 == p { print h; exit }' "$$std_rec"); \
    [ -n "$$image_sha" ] || die "$(3) is not an image the build in $(2) recorded: build it again with ENV=$(ENV)";)

# Build-folder locks (1.12). A build, flash or release holds a lock on its build folder from before its ENV check to
# its stamp, flash or upload, so two runs never use one folder at once (two ENVs into one folder once shipped one ENV's
# image as the other's). A second run waits up to STD_FW_LOCK_WAIT seconds, then stops and names the run that holds it.
# The lock is a directory in TMPDIR named after the folder's path, with the pid of the shell holding it; it goes when
# that shell exits, and one whose pid is gone (a run that was killed) is taken over. A make run started inside the
# holding shell shares it (STD_FW_LOCKED, exported).
STD_FW_LOCK_WAIT ?= 10
# Defines std_fw_lock_take DIR WHAT, std_fw_unlock (all the locks the shell holds) and std_fw_alive PID.
STD_FW_LOCK_FN = std_fw_unlock() { for std_l in $${std_fw_lockdirs[@]+"$${std_fw_lockdirs[@]}"}; do rm -rf "$$std_l"; done; std_fw_lockdirs=(); }; \
  std_fw_alive() { std_e=$$(kill -0 "$$1" 2>&1) && return 0; case "$$std_e" in *ermitted*) return 0;; esac; return 1; }; \
  std_fw_lock_take() { std_d="$$1"; case "$$std_d" in /*) ;; *) std_d="$$PWD/$$std_d";; esac; std_d="$${std_d%/}"; \
    case ":$${STD_FW_LOCKED:-}:" in *":$$std_d:"*) return 0;; esac; \
    std_l="$${TMPDIR:-/tmp}"; std_l="$${std_l%/}/std-fw-lock-$$(printf '%s' "$$std_d" | cksum | tr ' ' -)"; std_w=0; \
    while ! mkdir "$$std_l" 2>/dev/null; do \
      std_p=$$(cat "$$std_l/pid" 2>/dev/null || true); \
      if [ -n "$$std_p" ] && ! std_fw_alive "$$std_p"; then \
        if mv "$$std_l" "$$std_l.stale.$$$$" 2>/dev/null; then \
          if [ "$$(cat "$$std_l.stale.$$$$/pid" 2>/dev/null || true)" = "$$std_p" ]; then warn "$$std_d: taking over the lock of pid $$std_p, which is gone (a run that was stopped)"; rm -rf "$$std_l.stale.$$$$"; \
          else mv "$$std_l.stale.$$$$" "$$std_l" 2>/dev/null || rm -rf "$$std_l.stale.$$$$"; fi; fi; continue; fi; \
      if [ -z "$$std_p" ] && [ "$$std_w" -ge 2 ]; then warn "$$std_d: taking over a lock that holds no pid ($$std_l)"; rm -rf "$$std_l"; continue; fi; \
      [ "$$std_w" -lt "$(STD_FW_LOCK_WAIT)" ] || die "$$std_d is in use by another run: pid $${std_p:-unknown} ($$(cat "$$std_l/what" 2>/dev/null || echo unknown)). Two builds or uploads in one build folder at once mix their images: wait for it to finish, then run this again. If no process $${std_p:-} is running, remove $$std_l"; \
      [ "$$std_w" -gt 0 ] || say "$$std_d is in use by pid $${std_p:-unknown} ($$(cat "$$std_l/what" 2>/dev/null || echo unknown)): waiting up to $(STD_FW_LOCK_WAIT)s"; \
      sleep 1; std_w=$$((std_w + 1)); \
    done; \
    printf '%s\n' "$$$$" > "$$std_l/pid"; printf '%s\n' "$$2" > "$$std_l/what"; \
    std_fw_lockdirs+=("$$std_l"); export STD_FW_LOCKED="$${STD_FW_LOCKED:+$$STD_FW_LOCKED:}$$std_d"; \
    trap 'std_fw_unlock' EXIT; trap 'std_fw_unlock; exit 130' INT; trap 'std_fw_unlock; exit 143' TERM HUP; };
# $(call std_fw_lock,build-dir,what): takes build-dir's lock for the rest of the shell; what (make <target> ENV=...) is
# shown to a run that has to wait. A trap on EXIT set after it replaces its own: such a trap calls std_fw_unlock.
std_fw_lock = $(STD_FW_LOCK_FN) std_fw_lock_take "$(1)" "$(2) ENV=$(ENV)";
# $(call std_fw_image_check,part,build-dir,image): for a project's own OTA or upload target (make/local.mk). In the
# recipe line that uploads, after $(STD_FW_SH) and before the upload: takes build-dir's lock for the rest of that shell
# (std_fw_lock: no build can replace the image until the upload is done), then std_fw_env_check with image: the build
# was made for ENV's defines and image is the file it recorded. Sets $$image_sha (its sha256).
std_fw_image_check = $(call std_fw_lock,$(2),make $(or $(MAKECMDGOALS),$(1) upload)) $(call std_fw_env_check,$(1),$(2),$(3))
# $(call std_fw_assets_check,part,build-dir) (1.20): in a kind's release-assets helper, before it copies a file: the
# same check for what a GitHub Release gets. build-dir's lock for the rest of the shell, a record of its images (a
# finished build), then std_fw_env_check: the build was made for ENV (std_release lets only production through) and
# its images are the ones it recorded.
std_fw_assets_check = $(call std_fw_lock,$(2),make $(1)-release-assets) \
  [ -f "$(2)/std-env.sha256" ] || die "the build in $(2) has no record of its images (std-env.sha256; a build from before 1.12 or one that failed or is still running): build it again with ENV=$(ENV) (without NOBUILD=1)"; \
  $(call std_fw_env_check,$(1),$(2))

endif

# --- arm-gcc helpers ----------------------------------------------------------------------------

armgcc_need_gcc = have $($(1)_PREFIX)gcc || die "$($(1)_PREFIX)gcc not found: brew install --cask gcc-arm-embedded (or set $(1)_PREFIX)";
armgcc_need_chip = [ -n "$($(1)_CHIP)" ] || die "probe-rs needs the chip name: set $(1)_CHIP in make/project.mk (for example STM32F042G6Ux)";
armgcc_need_ocd = [ -n "$($(1)_OPENOCD_ARGS)" ] || die "set $(1)_OPENOCD_ARGS to the interface and target -f files";
armgcc_probe_sel = $(if $($(1)_PROBE_ID),--probe "$($(1)_PROBE_ID)")
# a sub-make of the part's own Makefile, without this make's command line variables
armgcc_submake = MAKEFLAGS= MAKELEVEL= $(MAKE) --no-print-directory -C "$(CURDIR)/$(2)" $($(1)_MAKE_ARGS)
armgcc_has_target = grep -qE '^$(3):' "$(CURDIR)/$(2)/Makefile" 2>/dev/null

# The defines of ENV (std_fw_env_sh), as single-quoted shell words -DNAME=value ($$envflags): a CMake project gets
# them in CFLAGS and CXXFLAGS, which CMake reads when it configures a new build folder (the env stamp makes a new
# one whenever they change); a Makefile project gets them as STD_ENV_CFLAGS in its environment, and its Makefile must
# add them to what it compiles with (CFLAGS += $(STD_ENV_CFLAGS)): the build stops when the Makefile never names it.
# The Makefile's clean target (else removing the output folder) starts over when they change.
armgcc_wipe = if $(call armgcc_has_target,$(1),$(2),clean); then $(call armgcc_submake,$(1),$(2)) clean; else rm -rf "$($(1)_OUT)"; fi

# $(call armgcc_build,part,dir,check): CMake (Ninja) when the dir has CMakeLists.txt, else its Makefile.
armgcc_build = $(STD_FW_SH) $(call armgcc_need_gcc,$(1)) d="$(CURDIR)/$(2)"; $(call std_fw_env_sh,$(1)) \
  if [ -f "$$d/CMakeLists.txt" ]; then \
    tc="$($(1)_TOOLCHAIN_FILE)"; if [ -z "$$tc" ] && [ -f "$$d/cmake/gcc-arm-none-eabi.cmake" ]; then tc="$$d/cmake/gcc-arm-none-eabi.cmake"; fi; \
    out="$($(1)_OUT)$(if $(3),-check)"; $(call std_fw_lock,$$out,make $(1)-$(if $(3),check,build)) $(call std_fw_env_fresh,$(1),$$out,rm -rf "$$out") \
    say "cmake $(1) into $$out"; $(std_fw_env_say) \
    if [ -n "$$envflags" ]; then export CFLAGS="$$envflags$${CFLAGS:+ $$CFLAGS}" CXXFLAGS="$$envflags$${CXXFLAGS:+ $$CXXFLAGS}"; fi; \
    cmake -S "$$d" -B "$$out" -G Ninja $$( [ -z "$$tc" ] || printf -- '-DCMAKE_TOOLCHAIN_FILE=%s' "$$tc" ) $($(1)_CMAKE_ARGS) $(if $(3),-DCMAKE_COMPILE_WARNING_AS_ERROR=ON); \
    cmake --build "$$out"; \
  elif [ -f "$$d/Makefile" ]; then \
    out="$($(1)_OUT)"; \
    if [ -n "$$envdefs" ] && ! grep -q 'STD_ENV_CFLAGS' "$$d/Makefile"; then die "$(1)_ENV_DEFINES_$(ENV) is set but $(2)/Makefile never uses STD_ENV_CFLAGS, so the build would leave the defines out: add CFLAGS += \$$(STD_ENV_CFLAGS) (reference/standard.md 4.9)"; fi; \
    $(call std_fw_lock,$$out,make $(1)-$(if $(3),check,build)) $(call std_fw_env_fresh,$(1),$$out,$(call armgcc_wipe,$(1),$(2))) $(std_fw_env_say) \
    export STD_ENV_CFLAGS="$$envflags"; \
    if [ -n "$(3)" ] && $(call armgcc_has_target,$(1),$(2),check); then say "make -C $(2) check"; $(call armgcc_submake,$(1),$(2)) check; \
    else tgt="$($(1)_MAKE_TARGET)"; if [ -z "$$tgt" ] && $(call armgcc_has_target,$(1),$(2),build); then tgt=build; fi; \
      say "make -C $(2) $$tgt"; $(call armgcc_submake,$(1),$(2)) $$tgt; fi; \
  else die "no CMakeLists.txt or Makefile in $(2)"; fi; \
  $(if $(3),$(call std_fw_env_stamp,$$out,),$(call armgcc_artifacts,$(1),$(2)) $(call std_fw_env_stamp,$$out,"$$elf" "$$bin") ok "built $$elf and $$(basename "$$bin")";) \
  ok "built $(1)"

# Sets $$elf and $$bin (made with objcopy when missing or older than the elf).
armgcc_artifacts = out="$($(1)_OUT)"; elf="$($(1)_ELF)"; \
  if [ -z "$$elf" ]; then elf=$$(find "$$out" -maxdepth 2 -name '*.elf' 2>/dev/null | head -n 2); \
    [ -n "$$elf" ] || die "no .elf in $$out: run make $(1)-build (or set $(1)_ELF)"; \
    [ "$$(printf '%s\n' "$$elf" | wc -l | tr -d ' ')" = 1 ] || die "several .elf files in $$out: set $(1)_ELF"; \
  else elf="$(CURDIR)/$(2)/$$elf"; fi; \
  bin="$($(1)_BIN)"; if [ -z "$$bin" ]; then bin="$${elf%.elf}.bin"; else bin="$(CURDIR)/$(2)/$$bin"; fi; \
  if [ ! -f "$$bin" ] || [ "$$elf" -nt "$$bin" ]; then $($(1)_PREFIX)objcopy -O binary "$$elf" "$$bin"; fi;

armgcc_fail_hint = { $(if $($(1)_FLASH_HINT),warn "$($(1)_FLASH_HINT)";) exit 1; }

armgcc_flash = $(STD_FW_SH) $(call std_fw_lock,$($(1)_OUT),make $(1)-flash) $(call armgcc_artifacts,$(1),$(2)) $(call std_fw_env_check,$(1),$($(1)_OUT),$$bin) \
  case "$($(1)_P)" in \
    dfu) have dfu-util || die "dfu-util not found: brew install dfu-util"; \
      dfu-util $(if $($(1)_DFU_ID),-d $($(1)_DFU_ID)) -a $($(1)_DFU_ALT) -s $($(1)_FLASH_ADDR):leave -D "$$bin" || $(call armgcc_fail_hint,$(1));; \
    stlink) have st-flash || die "st-flash not found: brew install stlink"; st-flash --reset write "$$bin" $($(1)_FLASH_ADDR) || $(call armgcc_fail_hint,$(1));; \
    probe-rs) $(call armgcc_need_chip,$(1)) probe-rs download --chip "$($(1)_CHIP)" $(call armgcc_probe_sel,$(1)) --verify "$$elf" || $(call armgcc_fail_hint,$(1)); \
      probe-rs reset --chip "$($(1)_CHIP)" $(call armgcc_probe_sel,$(1));; \
    openocd) $(call armgcc_need_ocd,$(1)) openocd $($(1)_OPENOCD_ARGS) -c "program \"$$elf\" verify reset exit" || $(call armgcc_fail_hint,$(1));; \
    *) die "PROBE=$($(1)_P): arm-gcc flashes with dfu, stlink, probe-rs or openocd";; \
  esac; \
  ok "flashed $$elf"

armgcc_erase = $(STD_FW_SH) \
  case "$($(1)_P)" in \
    stlink) st-flash erase;; \
    probe-rs) $(call armgcc_need_chip,$(1)) probe-rs erase --chip "$($(1)_CHIP)" $(call armgcc_probe_sel,$(1));; \
    openocd) $(call armgcc_need_ocd,$(1)) openocd $($(1)_OPENOCD_ARGS) -c 'init; reset halt; flash erase_sector 0 0 last; shutdown';; \
    *) die "PROBE=$($(1)_P) has no erase here: use PROBE=stlink, probe-rs or openocd";; \
  esac; \
  ok "$(1): chip erased"

armgcc_recover = $(call $(if $($(1)_RECOVER),armgcc_recover_hook,armgcc_recover_builtin),$(1))
armgcc_recover_hook = $(call std_fw_hook,$(1),$(1)_RECOVER,recover)
armgcc_recover_builtin = $(STD_FW_SH) \
  case "$($(1)_P)" in \
    stlink) st-flash --connect-under-reset erase;; \
    probe-rs) $(call armgcc_need_chip,$(1)) probe-rs erase --chip "$($(1)_CHIP)" $(call armgcc_probe_sel,$(1)) --allow-erase-all;; \
    *) die "PROBE=$($(1)_P) has no built-in recover: set $(1)_RECOVER in make/project.mk";; \
  esac; \
  ok "$(1): chip unlocked and erased"

# reboot: a reset through the probe. A board in DFU mode has no command for it: its flash ends in :leave, which starts it.
armgcc_reboot = $(STD_FW_SH) \
  case "$($(1)_P)" in \
    stlink) have st-flash || die "st-flash not found: brew install stlink"; st-flash reset;; \
    probe-rs) $(call armgcc_need_chip,$(1)) probe-rs reset --chip "$($(1)_CHIP)" $(call armgcc_probe_sel,$(1));; \
    openocd) $(call armgcc_need_ocd,$(1)) openocd $($(1)_OPENOCD_ARGS) -c 'init; reset run; shutdown';; \
    *) $(call std_fw_no_reboot,$(1),use PROBE=stlink or probe-rs or openocd or press reset);; \
  esac; \
  ok "$(1): restarted"

armgcc_debug = $(STD_FW_SH) $(call armgcc_artifacts,$(1),$(2)) gdb="$($(1)_PREFIX)gdb"; have "$$gdb" || gdb=gdb-multiarch; \
  case "$($(1)_P)" in \
    probe-rs) $(call armgcc_need_chip,$(1)) probe-rs gdb --chip "$($(1)_CHIP)" $(call armgcc_probe_sel,$(1)) & srv=$$!; gport=1337;; \
    openocd) $(call armgcc_need_ocd,$(1)) openocd $($(1)_OPENOCD_ARGS) & srv=$$!; gport=3333;; \
    stlink) st-util & srv=$$!; gport=4242;; \
    *) die "PROBE=$($(1)_P): arm-gcc debugs with probe-rs, openocd or stlink";; \
  esac; \
  trap 'kill $$srv 2>/dev/null || true' EXIT; sleep 1; "$$gdb" "$$elf" -ex "target extended-remote :$$gport"

armgcc_monitor = $(STD_FW_SH) $(STD_FW_PORT) $(STD_FW_LOGGED) \
  have $(firstword $($(1)_MONITOR)) || die "$(firstword $($(1)_MONITOR)) not found: brew install $(firstword $($(1)_MONITOR))"; \
  logged "$(CURDIR)/$(2)/build/monitor.log" $($(1)_MONITOR) "$$port"

armgcc_size = $(STD_FW_SH) $(call armgcc_artifacts,$(1),$(2)) $($(1)_PREFIX)size "$$elf"

armgcc_doctor = $(STD_FW_SH) say "$(1): arm-gcc, probe $($(1)_P)"; \
  if have $($(1)_PREFIX)gcc; then ok "$$($($(1)_PREFIX)gcc --version | sed -n 1p)"; else bad "$($(1)_PREFIX)gcc: brew install --cask gcc-arm-embedded (or set $(1)_PREFIX)"; fi; \
  if [ -f "$(CURDIR)/$(2)/CMakeLists.txt" ]; then ok "CMake project"; for t in cmake ninja; do if have $$t; then ok "$$t"; else bad "$$t: brew install $$t"; fi; done; \
  elif [ -f "$(CURDIR)/$(2)/Makefile" ]; then ok "Makefile project"; else $(call std_doctor_started,$(1),$(2)) fi; \
  case "$($(1)_P)" in \
    dfu) if have dfu-util; then ok "dfu-util"; else bad "dfu-util: brew install dfu-util"; fi;; \
    stlink) if have st-flash; then ok "st-flash"; else bad "st-flash: brew install stlink"; fi;; \
    probe-rs) if have probe-rs; then ok "probe-rs"; else bad "probe-rs: brew install probe-rs-tools"; fi; if [ -z "$($(1)_CHIP)" ]; then bad "probe-rs needs $(1)_CHIP"; fi;; \
    openocd) if have openocd; then ok "openocd"; else bad "openocd: brew install openocd"; fi; if [ -z "$($(1)_OPENOCD_ARGS)" ]; then bad "set $(1)_OPENOCD_ARGS"; fi;; \
    *) bad "PROBE=$($(1)_P): use dfu, stlink, probe-rs or openocd";; \
  esac; \
  $(std_fw_ports_check) \
  $(call std_fw_doctor_end,$(1))

armgcc_clean = $(STD_FW_SH) \
  if [ -f "$(CURDIR)/$(2)/Makefile" ] && [ ! -f "$(CURDIR)/$(2)/CMakeLists.txt" ] && $(call armgcc_has_target,$(1),$(2),$(3)); then $(call armgcc_submake,$(1),$(2)) $(3); \
  else rm -rf "$($(1)_OUT)" "$($(1)_OUT)-check"; fi

armgcc_release = $(STD_FW_SH) $(call std_fw_lock,$($(1)_OUT),make $(1)-release) $(call armgcc_artifacts,$(1),$(2)) $(call std_fw_env_check,$(1),$($(1)_OUT),$$bin) f="$$bin"; $(call std_fw_release,$(1),$(2),$(1).bin)

# GitHub Release assets: the .bin, .hex (made with objcopy when the build has none), .elf and .map of the build.
armgcc_release_assets = $(STD_FW_SH) $(call std_fw_lock,$($(1)_OUT),make $(1)-release-assets) $(call armgcc_artifacts,$(1),$(2)) $(call std_fw_assets_check,$(1),$($(1)_OUT)) $(call std_rel_begin,$(1),arm-gcc,$(2)) \
  hex="$${elf%.elf}.hex"; if [ ! -f "$$hex" ] && have $($(1)_PREFIX)objcopy; then $($(1)_PREFIX)objcopy -O ihex "$$elf" "$$hex"; fi; \
  need "$$bin"; opt "$$hex"; need "$$elf"; opt "$${elf%.elf}.map"; \
  $(std_rel_end)

# --- the kind -----------------------------------------------------------------------------------
#
# A bare arm-none-eabi project in the part dir: a CMakeLists.txt (CubeMX CMake export, built with
# Ninja into <dir>/build) or its own Makefile (libopencm3, CubeMX Makefile export).
# Per-part settings (make/project.mk, <part>_<VAR>), with their defaults:
#   PREFIX          arm-none-eabi-   cross compiler prefix (brew install --cask gcc-arm-embedded)
#   TOOLCHAIN_FILE  CMake toolchain file (default <dir>/cmake/gcc-arm-none-eabi.cmake when present)
#   CMAKE_ARGS      extra CMake arguments;  MAKE_ARGS  PREFIX=<PREFIX>;  MAKE_TARGET  build when the Makefile has one, else its default goal
#   BUILD_DIR       build      output dir in the part dir;  ELF, BIN  image paths in the part dir
#                              (default: the only .elf in the output dir, and that name with .bin)
#   PROBE           probe-rs   dfu, stlink, probe-rs or openocd (PROBE= on the command line wins)
#   CHIP, PROBE_ID  probe-rs chip and probe;  OPENOCD_ARGS  openocd -f files
#   DFU_ID          vid:pid[,vid:pid] for dfu-util -d;  DFU_ALT 0;  FLASH_ADDR 0x08000000
#   FLASH_HINT      printed when a flash fails (for example how to get the board into DFU)
#   MONITOR         tio -b BAUD (BAUD 115200);  RECOVER, PROVISION, OTA_*, WRANGLER, RELEASE_HOOK
#   FACTORY_RESET, BOOTLOADER, PARTITIONS, SIZE_BROWSE, FLASH_FIRST, TEST_DEVICE   shell commands,
#                  unset by default; each one that is set gives the part the command of that name (std_fw_hooks)
#   FLASH_ERASES   the PROBE values whose flash erases the whole chip, such as openocd: flash then needs CONFIRM=erase
#   ENV_DEFINES_<env>  C defines for ENV=<env> (local, staging, production), NAME=value words: CFLAGS and CXXFLAGS
#                   of a CMake project; STD_ENV_CFLAGS for a Makefile project, whose Makefile adds
#                   CFLAGS += $(STD_ENV_CFLAGS) (the build stops when it never names it)
# `make <part>-check` builds with warnings as errors (CMake), or runs the Makefile's check target.

define kind_arm-gcc
# the part is started once its folder has a CMakeLists.txt or Makefile (std_started in common.mk): until then setup, check and build
# skip it and flash and release refuse
$(1)_START ?= CMakeLists.txt Makefile
$(1)_PREFIX ?= arm-none-eabi-
$(1)_TOOLCHAIN_FILE ?=
$(1)_CMAKE_ARGS ?=
$(1)_MAKE_ARGS ?= PREFIX=$$($(1)_PREFIX)
$(1)_MAKE_TARGET ?=
$(1)_BUILD_DIR ?= build
$(1)_ELF ?=
$(1)_BIN ?=
$(1)_PROBE ?= probe-rs
$(1)_CHIP ?=
$(1)_PROBE_ID ?=
$(1)_OPENOCD_ARGS ?=
$(1)_DFU_ID ?=
$(1)_DFU_ALT ?= 0
$(1)_FLASH_ADDR ?= 0x08000000
$(1)_FLASH_HINT ?=
$(1)_BAUD ?= 115200
$(1)_MONITOR ?= tio -b $$($(1)_BAUD)
$(1)_RECOVER ?=
$(1)_PROVISION ?=
$(1)_OTA_BUCKET ?= $$(OTA_BUCKET)
# no OTA bucket (no Cloudflare in the project): <part>-release fails (1.21), and help leaves it out
STD_HELP_HIDE += $$(if $$(strip $$($(1)_OTA_BUCKET)),,$(1)-release)
$(1)_OTA_PREFIX ?= $$(PROJECT)/$(1)/$$(ENV)
$(1)_WRANGLER ?= npx --yes wrangler@4
$(1)_RELEASE_HOOK ?=
$(1)_P = $$(or $$(PROBE),$$($(1)_PROBE))
$(1)_OUT = $$(CURDIR)/$(2)/$$($(1)_BUILD_DIR)

.PHONY: $(1)-release-run $(1)-doctor $(1)-setup $(1)-check $(1)-build $(1)-clean $(1)-distclean $(1)-flash $(1)-erase $(1)-monitor $(1)-debug $(1)-release $(1)-version $(1)-size $(1)-provision-device $(1)-recover

$(call std_verb,$(1),doctor,firmware,Check the cross compiler and build system and probe and ports read only)
$(1)-doctor:
	@$$(call armgcc_doctor,$(1),$(2))

$(call std_verb,$(1),setup,firmware,Check the cross compiler which comes from the Brewfile)
$(1)-setup:
	@$$(call std_skip_unstarted,$(1),$(2),setup) $$(STD_FW_SH) $$(call armgcc_need_gcc,$(1)) ok "$(1): $$($(1)_PREFIX)gcc found"

$(call std_verb,$(1),check,firmware,Build with warnings as errors or the Makefile check target)
$(1)-check:
	@$$(call std_skip_unstarted,$(1),$(2),check) $$(call armgcc_build,$(1),$(2),1)

$(call std_verb,$(1),build,firmware,Build with CMake or the part Makefile)
$(1)-build:
	@$$(call std_skip_unstarted,$(1),$(2),build) $$(call armgcc_build,$(1),$(2),)

$(call std_verb,$(1),flash,firmware,Build then flash with PROBE= dfu stlink probe-rs or openocd and NOBUILD=1 to skip the build)
$(1)-flash: $$(if $$(call std_fw_flash_refused,$(1)),,$$(if $$(NOBUILD),,$(1)-build))
	@$$(call std_fw_flash_guard,$(1)) $$(call std_refuse_unstarted,$(1),$(2),flash) $$(call armgcc_flash,$(1),$(2))

$(call std_verb,$(1),erase,firmware,Erase the whole chip and needs CONFIRM=erase)
$(1)-erase:
	@$$(call std_confirm,erase) && { $$(call armgcc_erase,$(1),$(2)); }

$(call std_extra,$(1),recover,firmware,Unlock a protected chip by erasing it all and needs CONFIRM=erase)
$(1)-recover:
	@$$(call std_confirm,erase) && { $$(call armgcc_recover,$(1)); }

$(call std_verb,$(1),monitor,firmware,Serial console on PORT or the only port and logged to $(2)/build/monitor.log)
$(1)-monitor:
	@$$(call armgcc_monitor,$(1),$(2))

$(call std_verb,$(1),debug,firmware,GDB on the elf through the probe gdb server)
$(1)-debug:
	@$$(call armgcc_debug,$(1),$(2))

$(call std_extra,$(1),size,firmware,Section sizes of the elf)
$(1)-size:
	@$$(call armgcc_size,$(1),$(2))

$(call std_fw_board,$(1),armgcc_reboot,$(2),factory-reset bootloader partitions size-browse flash-first test-device)

$(call std_extra,$(1),provision-device,firmware,Per device setup SERIAL= through $(1)_PROVISION which make/project.mk sets)
$(1)-provision-device:
	@$$(call std_fw_provision,$(1))

$(call std_verb,$(1),release,release,Binary to the OTA store as ver and latest with CHANNEL=ota and ENV= and PROMOTE=1 for stable)
$(1)-release:
	@$$(call std_fw_release_gate,$(1)) $(MAKE) --no-print-directory $(1)-release-run

$(1)-release-run:
	@$$(call std_refuse_unstarted,$(1),$(2),release) $$(call std_channel,$(1),ota) && $$(std_production_guard) && { $$(std_fw_remote_env); } && $$(if $$(NOBUILD),true,$(MAKE) --no-print-directory $(1)-build) && { $$(call armgcc_release,$(1),$(2)); }

$(call std_verb,$(1),version,release,Firmware version from $(2)/VERSION)

$(call std_release,$(1),arm-gcc,$(2),armgcc_release_assets,build)
$(1)-version:
	@$$(call std_fw_print_version,$(1),$(2))

$(call std_verb,$(1),clean,firmware,Remove the build output)
$(1)-clean:
	@$$(call armgcc_clean,$(1),$(2),clean)

$(call std_verb,$(1),distclean,firmware,Remove the build output and fetched libraries through the Makefile distclean)
$(1)-distclean:
	@$$(call armgcc_clean,$(1),$(2),distclean)
endef
