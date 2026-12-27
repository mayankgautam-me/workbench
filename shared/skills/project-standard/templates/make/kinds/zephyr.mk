# project-standard v1.26 (managed: refresh with the project-standard skill, put project changes in make/local.mk)
#
# Kind zephyr: a Zephyr / nRF Connect SDK firmware part (west, sysbuild, MCUboot).
#
# make/project.mk declares it as   <name>:zephyr[:<dir>]   and sets at least <name>_BOARD.
# NCS and the Zephyr SDK are pinned per part and installed once into $(STD_TOOLCHAINS)/ncs-<ver> and
# $(STD_TOOLCHAINS)/zephyr-sdk-<ver>, shared across projects; two versions live side by side.
# Upstream Zephyr instead of NCS: set <name>_ZEPHYR := v4.3.0 (and no <name>_NCS). The workspace is then
# west init -m https://github.com/zephyrproject-rtos/zephyr --mr <ver> in $(STD_TOOLCHAINS)/zephyr-<ver>;
# everything else (venv, Zephyr SDK, build, flash, release) is the same. NCS stays the default.
# In the nRF Connect SDK toolchain image (CI) only the NCS source tree is fetched; see zephyr_image_env.
# The MCUboot signing key never touches the project: it is decrypted from the secrets repo into a
# temporary file for the one west build that signs (secrets.sh with-file), then removed.

# Its GitHub Release files are a build for production only: release-assets and github-release refuse any other ENV
# (1.20, std_release_env in common.mk).
STD_RELEASE_ENV_zephyr := production

# --- shared firmware helpers --------------------------------------------------------------------
# The same block is in every firmware kind (zephyr, espidf, pio, arm-gcc, circuitpython, silabs); the first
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

# --- zephyr helpers -----------------------------------------------------------------------------

zephyr_ncs_repo = https://github.com/nrfconnect/sdk-nrf
zephyr_upstream_repo = https://github.com/zephyrproject-rtos/zephyr
# 1 when the part builds on upstream Zephyr (<part>_ZEPHYR set), empty for NCS
zephyr_up = $(if $(strip $($(1)_ZEPHYR)),1)

# $(call zephyr_env,part): the pinned NCS + Zephyr SDK environment in the current shell.
zephyr_env = [ -f "$($(1)_NCS_DIR)/zephyr/zephyr-env.sh" ] || die "$($(1)_SRC) is not in $($(1)_NCS_DIR): run make $(1)-setup"; \
  $(call zephyr_image_env,$(1)) \
  export ZEPHYR_TOOLCHAIN_VARIANT=zephyr; \
  if [ -d "$($(1)_SDK_DIR)" ]; then export ZEPHYR_SDK_INSTALL_DIR="$($(1)_SDK_DIR)"; \
  elif [ ! -d "$${ZEPHYR_SDK_INSTALL_DIR:-/nonexistent}" ]; then die "Zephyr SDK $($(1)_ZEPHYR_SDK) is not in $($(1)_SDK_DIR): run make $(1)-setup"; fi; \
  set +eu; . "$($(1)_NCS_DIR)/zephyr/zephyr-env.sh"; \
  if [ -f "$($(1)_NCS_DIR)/.venv/bin/activate" ]; then . "$($(1)_NCS_DIR)/.venv/bin/activate"; fi; set -eu; \
  have west || die "west not found: run make $(1)-setup";

# Only signed when asked for and MCUboot is on.
zephyr_sign = $(and $(1),$(filter 1,$($(2)_MCUBOOT)))
zephyr_sysbuild = $(if $(filter 1,$($(1)_SYSBUILD)),--sysbuild,--no-sysbuild)
zephyr_mcuboot_args = $(if $(filter 1,$($(1)_MCUBOOT)),-DSB_CONFIG_BOOTLOADER_MCUBOOT=y)
zephyr_key_args = $(if $(call zephyr_sign,$(2),$(1)),'-DSB_CONFIG_BOOT_SIGNATURE_KEY_FILE="$(std_fw_keyarg)"')
zephyr_signer = $(if $(call zephyr_sign,$(2),$(1)),$(call std_fw_with_key,$($(1)_KEY)))
zephyr_probe_sel = $(if $($(1)_PROBE_ID),--probe "$($(1)_PROBE_ID)")
zephyr_need_chip = [ -n "$($(1)_CHIP)" ] || die "probe-rs needs the chip name: set $(1)_CHIP in make/project.mk (for example nRF9151_xxAA)";
zephyr_need_build = b="$($(1)_BUILD)"; [ -d "$$b" ] || die "no build in $$b: run make $(1)-build";
zephyr_domain = $(if $(filter 1,$($(1)_SYSBUILD)),--domain $($(1)_APP))

# The defines of ENV (std_fw_env_sh) go in as Zephyr's EXTRA_CPPFLAGS (cmake/extra_flags.cmake splits it as a
# UNIX_COMMAND list, so the single-quoted words of $$envflags survive), for the app image only: with sysbuild as
# <APP>_EXTRA_CPPFLAGS (zephyr_get reads the image's own variable first), so MCUboot is built without them.
zephyr_env_var = $(if $(filter 1,$($(1)_SYSBUILD)),$($(1)_APP)_)EXTRA_CPPFLAGS
# It is passed on every build, empty for an ENV without defines: it is a CMake cache variable, kept until it is set again.
# The images a build records (std_fw_env_stamp): what flash and release use, with and without sysbuild.
zephyr_image_list = merged.hex dfu_application.zip zephyr/zephyr.hex zephyr/zephyr.bin zephyr/zephyr.signed.bin zephyr/zephyr.signed.hex \
  $($(1)_APP)/zephyr/zephyr.hex $($(1)_APP)/zephyr/zephyr.bin $($(1)_APP)/zephyr/zephyr.signed.bin $($(1)_APP)/zephyr/zephyr.signed.hex

# $(call zephyr_west_build,part,dir,build-dir,sign,extra-cmake-args)
zephyr_west_build = $(STD_FW_SH) $(call zephyr_env,$(1)) \
  board="$($(1)_B)"; [ -n "$$board" ] || die "no board: set $(1)_BOARD in make/project.mk or pass BOARD=..."; \
  $(call std_fw_env_sh,$(1)) $(call std_fw_lock,$(3),make $(1)-build) $(call std_fw_env_fresh,$(1),$(3),rm -rf "$(3)") \
  say "west build $(1) for $$board into $(3)$(if $(call zephyr_sign,$(4),$(1)), signed with $(if $(SIGNING_KEY),$(SIGNING_KEY),$($(1)_KEY)))"; $(std_fw_env_say) \
  envargs=("-D$(call zephyr_env_var,$(1))=$$envflags"); \
  cd "$(CURDIR)/$(2)"; \
  $(call zephyr_signer,$(1),$(4)) west build --pristine $(PRISTINE) $(call zephyr_sysbuild,$(1)) -b "$$board" -d "$(3)" -s . $($(1)_WEST_ARGS) -- \
    $(call zephyr_mcuboot_args,$(1)) $(call zephyr_key_args,$(1),$(4)) $($(1)_CMAKE_ARGS) $(5) $${envargs[@]+"$${envargs[@]}"}; \
  $(call std_fw_env_stamp,$(3),$(call zephyr_image_list,$(1))) \
  ok "built $(3)"

zephyr_twister = $(STD_FW_SH) \
  if [ ! -d "$(CURDIR)/$(2)/tests" ]; then say "$(1): no $(2)/tests, no twister run"; \
  elif [ "$$(uname -s)" != Linux ]; then warn "$(1): native_sim tests run on Linux only (CI runs them)"; \
  else $(call zephyr_env,$(1)) cd "$(CURDIR)/$(2)"; west twister -T tests -p native_sim --inline-logs -O "$(CURDIR)/$(2)/build/twister"; fi

# The nRF Connect SDK toolchain image (ghcr.io/nrfconnect/sdk-nrf-toolchain, the CI container) is recognised by its
# environment script, <part>_TOOLCHAIN_ENV (default /opt/toolchain-env.sh): where that file exists, the image's
# toolchain (its python with the NCS requirements, west, cmake, ninja, the Zephyr SDK) is used as it is, with no
# venv, no pip and no SDK download; only the NCS source tree is fetched. The image's BASH_ENV sources the script in
# every bash unless ZEPHYR_SDK_INSTALL_DIR is set; zephyr_image_env does the same where it did not run.
zephyr_image_env = if [ -f "$($(1)_TOOLCHAIN_ENV)" ] && [ -z "$${ZEPHYR_SDK_INSTALL_DIR:-}" ]; then set +eu; . "$($(1)_TOOLCHAIN_ENV)"; set -eu; fi;

# Elsewhere: a venv with west (and below the NCS python requirements) in the NCS folder, and the pinned Zephyr SDK.
zephyr_setup_venv = \
  if [ ! -x "$$ncs/.venv/bin/west" ] && ! { [ -n "$${CI:-}" ] && have west; }; then \
    say "python venv with west in $$ncs/.venv"; mkdir -p "$$ncs"; $($(1)_PYTHON) -m venv "$$ncs/.venv"; "$$ncs/.venv/bin/pip" install -q --upgrade pip west; fi; \
  west="$$ncs/.venv/bin/west"; [ -x "$$west" ] || west=west;

# The SDK's own setup.sh downloads each toolchain with wget and stops without it, so setup asks for wget before anything
# is downloaded. setup.sh runs in the .partial folder: $$sdk appears only when it is complete. An SDK that an older
# version left without its toolchains gets them.
# $(call zephyr_sdk_lacks,part) prints the SDK_TOOLCHAINS that $(1)_SDK_DIR does not have, in <sdk>/<name> or, from SDK
# 1.0 on, <sdk>/gnu/<name>; nothing for a folder without a setup.sh, which could not add them.
zephyr_sdk_lacks = if [ -f "$($(1)_SDK_DIR)/setup.sh" ]; then for t in $($(1)_SDK_TOOLCHAINS); do \
  [ -d "$($(1)_SDK_DIR)/$$t" ] || [ -d "$($(1)_SDK_DIR)/gnu/$$t" ] || echo "$$t"; done; fi

zephyr_need_wget = lacks=$$($(call zephyr_sdk_lacks,$(1))); \
  if [ -n "$$lacks" ] || { [ ! -d "$$sdk" ] && [ ! -d "$${ZEPHYR_SDK_INSTALL_DIR:-/nonexistent}" ]; }; then \
    have wget || die "wget not found, the Zephyr SDK downloads its toolchains with it: brew install wget"; fi;

zephyr_setup_sdk = \
  if [ -d "$$sdk" ]; then \
    for t in $$lacks; do say "Zephyr SDK $$sdk has no $$t, installing it"; "$$sdk/setup.sh" -t "$$t"; done; \
    ok "Zephyr SDK $$sdk"; \
  elif [ -d "$${ZEPHYR_SDK_INSTALL_DIR:-/nonexistent}" ]; then ok "Zephyr SDK from the environment ($$ZEPHYR_SDK_INSTALL_DIR)"; \
  else \
    $(STD_TC) sdk-begin "$$sdk" || true; \
    os=$$(uname -s | tr '[:upper:]' '[:lower:]'); if [ "$$os" = darwin ]; then os=macos; fi; \
    arch=$$(uname -m); if [ "$$arch" = arm64 ]; then arch=aarch64; fi; \
    url="https://github.com/zephyrproject-rtos/sdk-ng/releases/download/v$($(1)_ZEPHYR_SDK)/zephyr-sdk-$($(1)_ZEPHYR_SDK)_$${os}-$${arch}_minimal.tar.xz"; \
    say "Zephyr SDK $($(1)_ZEPHYR_SDK) from $$url"; tmp="$$sdk.partial"; rm -rf "$$tmp"; mkdir -p "$$tmp"; \
    curl -fsSL --retry 3 "$$url" | tar xJ -C "$$tmp"; new="$$tmp/zephyr-sdk-$($(1)_ZEPHYR_SDK)"; \
    for t in $($(1)_SDK_TOOLCHAINS); do "$$new/setup.sh" -t "$$t"; done; \
    mv "$$new" "$$sdk"; rmdir "$$tmp"; \
  fi; \

# The NCS workspace: sdk-nrf at the pinned tag cloned with depth 1 as the manifest repo, then a narrow, depth-1
# west update. .std-updated marks a finished update, so a workspace restored from a CI cache is used as it is.
zephyr_setup = $(STD_FW_SH) ncs="$($(1)_NCS_DIR)"; sdk="$($(1)_SDK_DIR)"; image=; mkdir -p "$(STD_TOOLCHAINS)"; \
  if [ -f "$($(1)_TOOLCHAIN_ENV)" ]; then image=1; $(call zephyr_image_env,$(1)) \
    say "toolchain of the nRF Connect SDK image ($($(1)_TOOLCHAIN_ENV)): no venv, no Zephyr SDK download"; \
    for t in west cmake ninja dtc gperf git; do have $$t || die "$$t not found in the toolchain of $($(1)_TOOLCHAIN_ENV)"; done; \
    [ -d "$${ZEPHYR_SDK_INSTALL_DIR:-/nonexistent}" ] || die "$($(1)_TOOLCHAIN_ENV) sets no ZEPHYR_SDK_INSTALL_DIR"; \
  fi; \
  for t in cmake ninja dtc gperf git; do have $$t || die "$$t not found: brew install $$t (the Brewfile has it)"; done; \
  if [ -z "$$image" ]; then $(call zephyr_need_wget,$(1)) fi; \
  $(STD_TC) sdk-begin "$$ncs" || true; \
  if [ -n "$$image" ]; then west=west; else { $(call zephyr_setup_venv,$(1)) }; fi; \
  if [ ! -d "$$ncs/.west" ]; then { $(call $(if $(call zephyr_up,$(1)),zephyr_init_upstream,zephyr_init_ncs),$(1)) }; fi; \
  if [ ! -f "$$ncs/.std-updated" ]; then say "west update (shallow) in $$ncs"; (cd "$$ncs" && "$$west" update --narrow -o=--depth=1) && touch "$$ncs/.std-updated"; fi; \
  if [ -x "$$ncs/.venv/bin/pip" ] && [ ! -f "$$ncs/.venv/.std-requirements" ]; then say "python requirements of $(if $(call zephyr_up,$(1)),zephyr,zephyr and nrf and mcuboot)"; \
    "$$ncs/.venv/bin/pip" install -q -r "$$ncs/zephyr/scripts/requirements.txt" $(if $(call zephyr_up,$(1)),,-r "$$ncs/nrf/scripts/requirements.txt" -r "$$ncs/bootloader/mcuboot/scripts/requirements.txt") && touch "$$ncs/.venv/.std-requirements"; fi; \
  want=$$(cat "$$ncs/zephyr/SDK_VERSION" 2>/dev/null || true); \
  if [ -n "$$image" ]; then \
    got=$$(cat "$$ZEPHYR_SDK_INSTALL_DIR/sdk_version" 2>/dev/null || true); ok "Zephyr SDK $${got:-?} of the image ($$ZEPHYR_SDK_INSTALL_DIR)"; \
    if [ -n "$$want" ] && [ -n "$$got" ] && [ "$$want" != "$$got" ]; then warn "$($(1)_SRC) asks for Zephyr SDK $$want, the image has $$got"; fi; \
  else { $(call zephyr_setup_sdk,$(1)) }; \
    if [ -n "$$want" ] && [ "$$want" != "$($(1)_ZEPHYR_SDK)" ]; then warn "$($(1)_SRC) asks for Zephyr SDK $$want, $(1)_ZEPHYR_SDK is $($(1)_ZEPHYR_SDK)"; fi; \
    $(STD_TC) sdk-use "$$ncs" "$$sdk" || true; \
  fi; \
  ok "$(1): $(if $(call zephyr_up,$(1)),Zephyr $($(1)_ZEPHYR),nRF Connect SDK $($(1)_NCS)) in $$ncs"

# The manifest of the workspace, before its first west update. NCS: sdk-nrf at the pinned tag, cloned with depth 1.
zephyr_init_ncs = say "west init nRF Connect SDK $($(1)_NCS) in $$ncs (shallow)"; mkdir -p "$$ncs"; \
  [ -f "$$ncs/nrf/west.yml" ] || git -c advice.detachedHead=false clone -q --depth 1 --branch "$($(1)_NCS)" $(zephyr_ncs_repo) "$$ncs/nrf"; \
  "$$west" init -l "$$ncs/nrf";
# Upstream Zephyr: west clones the zephyr manifest repo at the pinned tag into $$ncs/zephyr.
zephyr_init_upstream = say "west init Zephyr $($(1)_ZEPHYR) in $$ncs"; mkdir -p "$$ncs"; \
  "$$west" init -m $(zephyr_upstream_repo) --mr "$($(1)_ZEPHYR)" "$$ncs";

# Ready for std_ready, the same conditions zephyr_setup leaves: the NCS workspace of the pinned version is updated
# (.std-updated), and the toolchain is reachable: the nRF Connect SDK image's (TOOLCHAIN_ENV, CI), or the venv's west
# with the python requirements installed (in CI, a west on PATH) and the pinned Zephyr SDK with its toolchains
# (or ZEPHYR_SDK_INSTALL_DIR).
zephyr_ready = ncs="$($(1)_NCS_DIR)"; [ -f "$$ncs/.std-updated" ] || exit 1; \
  if [ -f "$($(1)_TOOLCHAIN_ENV)" ]; then exit 0; fi; \
  [ -x "$$ncs/.venv/bin/west" ] || { [ -n "$${CI:-}" ] && command -v west; } || exit 1; \
  [ ! -x "$$ncs/.venv/bin/pip" ] || [ -f "$$ncs/.venv/.std-requirements" ] || exit 1; \
  if [ -d "$($(1)_SDK_DIR)" ]; then [ -z "$$($(call zephyr_sdk_lacks,$(1)))" ]; else [ -d "$${ZEPHYR_SDK_INSTALL_DIR:-/nonexistent}" ]; fi

zephyr_doctor = $(STD_FW_SH) say "$(1): zephyr, $($(1)_SRC), Zephyr SDK $($(1)_ZEPHYR_SDK), probe $($(1)_P)"; \
  if [ -f "$($(1)_TOOLCHAIN_ENV)" ]; then $(call zephyr_image_env,$(1)) ok "toolchain of the nRF Connect SDK image ($($(1)_TOOLCHAIN_ENV))"; fi; \
  for t in cmake ninja dtc gperf; do if have $$t; then ok "$$t"; else bad "$$t: brew install $$t"; fi; done; \
  if [ -f "$($(1)_NCS_DIR)/zephyr/zephyr-env.sh" ]; then ok "$(firstword $($(1)_SRC)) $($(1)_NCS_DIR)"; else bad "$($(1)_SRC) missing: make $(1)-setup"; fi; \
  if [ -x "$($(1)_NCS_DIR)/.venv/bin/west" ] || have west; then ok "west"; else bad "west missing: make $(1)-setup"; fi; \
  lacks=$$($(call zephyr_sdk_lacks,$(1))); \
  if [ -n "$$lacks" ]; then bad "Zephyr SDK $($(1)_ZEPHYR_SDK) has no "$$lacks": make $(1)-setup"; \
  elif [ -d "$($(1)_SDK_DIR)" ] || [ -d "$${ZEPHYR_SDK_INSTALL_DIR:-/nonexistent}" ]; then ok "Zephyr SDK $($(1)_ZEPHYR_SDK)"; else bad "Zephyr SDK $($(1)_ZEPHYR_SDK) missing: make $(1)-setup"; fi; \
  $(call std_doctor_started,$(1),$(2)) \
  if [ -n "$($(1)_B)" ]; then ok "board $($(1)_B)"; else bad "no board: set $(1)_BOARD in make/project.mk"; fi; \
  case "$($(1)_P)" in \
    probe-rs) if have probe-rs; then ok "probe-rs"; else bad "probe-rs: brew install probe-rs-tools"; fi; \
      if [ -z "$($(1)_CHIP)" ]; then bad "probe-rs needs $(1)_CHIP (for example nRF9151_xxAA)"; fi; \
      if have probe-rs; then if [ "$$(probe-rs list 2>/dev/null | grep -c '\[' || true)" != 0 ]; then ok "probe connected"; else warn "no debug probe connected"; fi; fi;; \
    jlink) if have JLinkExe; then ok "J-Link"; else bad "J-Link: brew install --cask segger-jlink"; fi;; \
    openocd) if have openocd; then ok "openocd"; else bad "openocd: brew install openocd"; fi; \
      if [ -z "$($(1)_OPENOCD_ARGS)" ]; then warn "$(1)_OPENOCD_ARGS is empty (west runner defaults apply)"; fi;; \
    nrfutil) if have nrfutil; then ok "nrfutil"; else bad "nrfutil: install it from Nordic (nrfutil) and add the device command"; fi;; \
    commander) if have commander; then ok "Simplicity Commander"; else bad "commander (Simplicity Commander) not on PATH: install it from Silicon Labs"; fi;; \
    *) bad "PROBE=$($(1)_P): use probe-rs, jlink, openocd, nrfutil or commander";; \
  esac; \
  if [ "$($(1)_MCUBOOT)" = 1 ]; then $(call std_fw_key_check,$(1),$($(1)_KEY)) fi; \
  if have tio; then ok "tio (monitor)"; else warn "tio missing, needed by make $(1)-monitor: brew install tio"; fi; \
  $(std_fw_ports_check) \
  $(call std_fw_doctor_end,$(1))

zephyr_update = $(STD_FW_SH) \
  if [ -n "$(TO)" ]; then $(call std_fw_pin,$(1)_$(if $(call zephyr_up,$(1)),ZEPHYR,NCS),$(TO)) $(if $(SDK),$(call std_fw_pin,$(1)_ZEPHYR_SDK,$(SDK))) $(MAKE) --no-print-directory $(1)-setup; \
  else say "$(1): $($(1)_SRC), Zephyr SDK $($(1)_ZEPHYR_SDK). Latest $(if $(call zephyr_up,$(1)),Zephyr,nRF Connect SDK) releases:"; \
    git ls-remote --tags --refs $(if $(call zephyr_up,$(1)),$(zephyr_upstream_repo),$(zephyr_ncs_repo)) 'v*' | sed 's|.*refs/tags/||' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$$' | sort -V | tail -n 5; \
    say "pin one with make $(1)-update TO=vX.Y.Z [SDK=0.17.x] (the SDK the release asks for is in zephyr/SDK_VERSION), then commit make/project.mk"; fi

zephyr_flash = $(STD_FW_SH) $(call zephyr_need_build,$(1)) $(call std_fw_lock,$$b,make $(1)-flash) $(call std_fw_env_check,$(1),$$b) \
  hex="$$b/merged.hex"; [ -f "$$hex" ] || hex="$$b/zephyr/zephyr.hex"; \
  case "$($(1)_P)" in \
    probe-rs) $(call zephyr_need_chip,$(1)) \
      probe-rs download --chip "$($(1)_CHIP)" $(call zephyr_probe_sel,$(1)) --verify --binary-format hex "$$hex"; \
      probe-rs reset --chip "$($(1)_CHIP)" $(call zephyr_probe_sel,$(1));; \
    jlink|openocd|nrfutil) $(call zephyr_env,$(1)) west flash --skip-rebuild -d "$$b" -r "$($(1)_P)" $($(1)_FLASH_ARGS);; \
    commander) $(call zephyr_env,$(1)) west flash --skip-rebuild -d "$$b" -r silabs_commander $($(1)_FLASH_ARGS);; \
    *) die "PROBE=$($(1)_P): zephyr flashes with probe-rs, jlink, openocd, nrfutil or commander";; \
  esac; \
  ok "flashed $$hex"

zephyr_erase = $(STD_FW_SH) \
  case "$($(1)_P)" in \
    probe-rs) $(call zephyr_need_chip,$(1)) probe-rs erase --chip "$($(1)_CHIP)" $(call zephyr_probe_sel,$(1));; \
    jlink|nrfutil) have nrfutil || die "nrfutil not found: install it from Nordic"; nrfutil device erase --all;; \
    openocd) [ -n "$($(1)_OPENOCD_ARGS)" ] || die "set $(1)_OPENOCD_ARGS to the interface and target -f files"; \
      openocd $($(1)_OPENOCD_ARGS) -c 'init; reset halt; flash erase_sector 0 0 last; shutdown';; \
    commander) have commander || die "commander (Simplicity Commander) not found: install it from Silicon Labs"; commander device masserase $(if $($(1)_DEVICE),--device "$($(1)_DEVICE)");; \
    *) die "PROBE=$($(1)_P): zephyr erases with probe-rs, jlink, openocd, nrfutil or commander";; \
  esac; \
  ok "$(1): chip erased"

# recover: <part>_RECOVER when set (for example an openocd script), else the probe's own unlock.
zephyr_recover = $(call $(if $($(1)_RECOVER),zephyr_recover_hook,zephyr_recover_builtin),$(1))
zephyr_recover_hook = $(call std_fw_hook,$(1),$(1)_RECOVER,recover)
zephyr_recover_builtin = $(STD_FW_SH) \
  case "$($(1)_P)" in \
    probe-rs) $(call zephyr_need_chip,$(1)) probe-rs erase --chip "$($(1)_CHIP)" $(call zephyr_probe_sel,$(1)) --allow-erase-all;; \
    jlink|nrfutil) have nrfutil || die "nrfutil not found: install it from Nordic"; nrfutil device recover;; \
    *) die "PROBE=$($(1)_P) has no built-in recover: set $(1)_RECOVER in make/project.mk";; \
  esac; \
  ok "$(1): chip unlocked and erased"

# reboot: a reset through the probe, with the tool the kind flashes or erases with. Nothing is written.
zephyr_reboot = $(STD_FW_SH) \
  case "$($(1)_P)" in \
    probe-rs) $(call zephyr_need_chip,$(1)) probe-rs reset --chip "$($(1)_CHIP)" $(call zephyr_probe_sel,$(1));; \
    jlink|nrfutil) have nrfutil || die "nrfutil not found: install it from Nordic"; nrfutil device reset;; \
    openocd) [ -n "$($(1)_OPENOCD_ARGS)" ] || die "set $(1)_OPENOCD_ARGS to the interface and target -f files"; \
      openocd $($(1)_OPENOCD_ARGS) -c 'init; reset run; shutdown';; \
    commander) have commander || die "commander (Simplicity Commander) not found: install it from Silicon Labs"; commander device reset $(if $($(1)_DEVICE),--device "$($(1)_DEVICE)");; \
    *) $(call std_fw_no_reboot,$(1),use probe-rs or jlink or openocd or nrfutil or commander);; \
  esac; \
  ok "$(1): restarted"

zephyr_debug = $(STD_FW_SH) $(call zephyr_need_build,$(1)) \
  elf="$$b/$($(1)_APP)/zephyr/zephyr.elf"; [ -f "$$elf" ] || elf="$$b/zephyr/zephyr.elf"; \
  case "$($(1)_P)" in \
    probe-rs) $(call zephyr_need_chip,$(1)) $(call zephyr_env,$(1)) \
      gdb="$${ZEPHYR_SDK_INSTALL_DIR:-}/arm-zephyr-eabi/bin/arm-zephyr-eabi-gdb"; [ -x "$$gdb" ] || gdb=arm-none-eabi-gdb; \
      probe-rs gdb --chip "$($(1)_CHIP)" $(call zephyr_probe_sel,$(1)) & srv=$$!; trap 'kill $$srv 2>/dev/null || true' EXIT; sleep 1; \
      "$$gdb" "$$elf" -ex 'target remote :1337';; \
    jlink|openocd) $(call zephyr_env,$(1)) west debug --skip-rebuild -d "$$b" -r "$($(1)_P)";; \
    *) die "PROBE=$($(1)_P): zephyr debugs with probe-rs, jlink or openocd";; \
  esac

zephyr_monitor = $(STD_FW_SH) $(STD_FW_PORT) $(STD_FW_LOGGED) \
  have $(firstword $($(1)_MONITOR)) || die "$(firstword $($(1)_MONITOR)) not found: brew install $(firstword $($(1)_MONITOR))"; \
  logged "$(CURDIR)/$(2)/build/monitor.log" $($(1)_MONITOR) "$$port"

# $(call zephyr_target,part,west-target...): a west build target on the existing build.
zephyr_target = $(STD_FW_SH) $(call zephyr_need_build,$(1)) $(call zephyr_env,$(1)) \
  for t in $(2); do west build -d "$$b" $(call zephyr_domain,$(1)) -t "$$t"; done

zephyr_release = $(STD_FW_SH) $(call std_fw_lock,$($(1)_BUILD),make $(1)-release) $(call std_fw_env_check,$(1),$($(1)_BUILD),$($(1)_BUILD)/dfu_application.zip) f="$($(1)_BUILD)/dfu_application.zip"; $(call std_fw_release,$(1),$(2),dfu_application.zip)

# GitHub Release assets of the build: the signed dfu_application.zip (OTA), merged.hex (MCUboot and the app, for
# factory programming), the signed app image, and the elf and map (debug symbols). Without sysbuild: zephyr.bin/hex.
zephyr_release_assets = $(STD_FW_SH) $(call zephyr_need_build,$(1)) $(call std_fw_assets_check,$(1),$$b) $(call std_rel_begin,$(1),zephyr,$(2)) \
  app="$$b/$($(1)_APP)/zephyr"; [ -d "$$app" ] || app="$$b/zephyr"; \
  if [ "$($(1)_MCUBOOT)" = 1 ]; then need "$$b/dfu_application.zip"; need "$$app/zephyr.signed.bin"; opt "$$app/zephyr.signed.hex"; \
  else opt "$$b/dfu_application.zip"; need "$$app/zephyr.bin"; fi; \
  put "$$b/merged.hex" || need "$$app/zephyr.hex"; \
  need "$$app/zephyr.elf"; opt "$$app/zephyr.map"; \
  $(std_rel_end)

# --- energy profiling ----------------------------------------------------------------------------
# The same block is in zephyr and silabs; the first kind included defines it.
ifndef STD_FW_POWER
STD_FW_POWER := 1
# $(call std_fw_power_summary,part,dir), after $$csv (time_s,current_mA,voltage_V) is written: the sample count, the
# duration, the average, minimum and maximum current (and the average power when the voltage is known), printed and
# kept in <dir>/build/power.txt.
std_fw_power_summary = [ -s "$$csv" ] || die "no samples in $$csv"; \
  awk -F, 'NR > 1 && $$2 != "" { n++; c = $$2 + 0; s += c; if (n == 1 || c < mn) mn = c; if (n == 1 || c > mx) mx = c; \
      if ($$3 != "") { v += $$3; nv++ }; t = $$1 } \
    END { if (!n) { print "no samples"; exit 1 }; printf "samples   %d over %.1f s\navg       %.4f mA\nmin       %.4f mA\nmax       %.4f mA\n", n, t, s / n, mn, mx; \
      if (nv) printf "voltage   %.3f V (avg)\npower     %.3f mW (avg)\n", v / nv, (s / n) * (v / nv) }' "$$csv" | tee "$${csv%.csv}.txt"; \
  ok "$(1): samples in $(2)/build/power.csv, summary in $(2)/build/power.txt"
endif

# The PPK2 capture (python ppk2-api by IRNAS): source meter at STD_PW_MV (or the ampere meter), the mean of each read
# written as one row, for STD_PW_SECONDS. Run as "$$py" -c "$$STD_PW_PPK2_PY" with the STD_PW_* variables set.
define STD_PW_PPK2_PY
import csv, os, sys, time
from ppk2_api.ppk2_api import PPK2_API
port = os.environ.get("STD_PW_PORT", "")
if not port:
    devs = [d[0] if isinstance(d, (list, tuple)) else d for d in PPK2_API.list_devices()]
    if len(devs) != 1:
        sys.stderr.write("error %d PPK2 connected %s: pass PORT=\n" % (len(devs), devs))
        sys.exit(1)
    port = devs[0]
mv = int(os.environ["STD_PW_MV"])
ampere = os.environ.get("STD_PW_MODE") == "ampere"
ppk = PPK2_API(port, timeout=1, write_timeout=1, exclusive=True)
ppk.get_modifiers()
ppk.set_source_voltage(mv)
if ampere:
    ppk.use_ampere_meter()
else:
    ppk.use_source_meter()
    ppk.toggle_DUT_power("ON")
ppk.start_measuring()
t0 = time.time()
end = t0 + float(os.environ["STD_PW_SECONDS"])
with open(os.environ["STD_PW_CSV"], "w", newline="") as f:
    w = csv.writer(f)
    w.writerow(["time_s", "current_mA", "voltage_V"])
    while time.time() < end:
        data = ppk.get_data()
        if data:
            r = ppk.get_samples(data)
            samples = r[0] if isinstance(r, tuple) else r
            if samples:
                w.writerow(["%.3f" % (time.time() - t0), "%.6f" % (sum(samples) / len(samples) / 1000.0), "" if ampere else "%.3f" % (mv / 1000.0)])
        time.sleep(0.01)
ppk.stop_measuring()
endef
export STD_PW_PPK2_PY

# The Joulescope capture (python joulescope, the pyjoulescope v1 API): STD_PW_SECONDS of contiguous data at STD_PW_RATE.
define STD_PW_JS_PY
import csv, os
import joulescope
dur = float(os.environ["STD_PW_SECONDS"])
rate = int(os.environ["STD_PW_RATE"])
with joulescope.scan_require_one(config="auto") as js:
    js.parameter_set("sampling_frequency", rate)
    data = js.read(contiguous_duration=dur)
with open(os.environ["STD_PW_CSV"], "w", newline="") as f:
    w = csv.writer(f)
    w.writerow(["time_s", "current_mA", "voltage_V"])
    for i, row in enumerate(data):
        w.writerow(["%.6f" % (i / rate), "%.6f" % (row[0] * 1000.0), "%.4f" % row[1]])
endef
export STD_PW_JS_PY

# $(call zephyr_power,part,dir): POWER=ppk2 (Nordic Power Profiler Kit II through ppk2-api) or joulescope, both through
# <part>_POWER_PYTHON; the samples go to <dir>/build/power.csv, then the summary.
zephyr_power = $(STD_FW_SH) out="$(CURDIR)/$(2)/build"; mkdir -p "$$out"; csv="$$out/power.csv"; \
  py="$($(1)_POWER_PYTHON)"; have "$$py" || die "$$py not found: set $(1)_POWER_PYTHON to the python that has the $($(1)_PW) package"; \
  export STD_PW_CSV="$$csv" STD_PW_SECONDS="$($(1)_PW_S)" STD_PW_RATE="$($(1)_POWER_RATE)" STD_PW_MV="$($(1)_POWER_MV)" STD_PW_MODE="$($(1)_POWER_MODE)" STD_PW_PORT="$(PORT)"; \
  case "$($(1)_PW)" in \
    ppk2) "$$py" -c 'import ppk2_api' >/dev/null 2>&1 || die "ppk2-api is not installed for $$py: $$py -m pip install ppk2-api (or set $(1)_POWER_PYTHON to a python that has it)"; \
      say "PPK2 $($(1)_POWER_MODE) meter at $($(1)_POWER_MV) mV for $($(1)_PW_S) s"; "$$py" -c "$$STD_PW_PPK2_PY";; \
    joulescope) "$$py" -c 'import joulescope' >/dev/null 2>&1 || die "joulescope is not installed for $$py: $$py -m pip install joulescope (or set $(1)_POWER_PYTHON to a python that has it)"; \
      say "Joulescope at $($(1)_POWER_RATE) Hz for $($(1)_PW_S) s"; "$$py" -c "$$STD_PW_JS_PY";; \
    *) die "POWER=$($(1)_PW): zephyr measures with ppk2 or joulescope";; \
  esac; \
  $(call std_fw_power_summary,$(1),$(2))


# --- the kind -----------------------------------------------------------------------------------
#
# Per-part settings (make/project.mk, <part>_<VAR>), with their defaults:
#   BOARD          board target, for example nrf9151dk/nrf9151/ns (BOARD= on the command line wins)
#   NCS            v3.2.1   nRF Connect SDK, in $(STD_TOOLCHAINS)/ncs-<ver>, shared across projects
#   ZEPHYR         (unset)  upstream Zephyr tag instead of NCS, for example v4.3.0, in $(STD_TOOLCHAINS)/zephyr-<ver>
#   ZEPHYR_SDK     0.17.4   Zephyr SDK, in $(STD_TOOLCHAINS)/zephyr-sdk-<ver>
#   SDK_TOOLCHAINS arm-zephyr-eabi   toolchains the SDK setup installs
#   TOOLCHAIN_ENV  /opt/toolchain-env.sh   environment script of the nRF Connect SDK toolchain image; where it
#                  exists (the CI container) setup and builds use the image's python, west and Zephyr SDK
#   SYSBUILD 1, MCUBOOT 1   sysbuild with MCUboot; the image is signed with the key KEY (mcuboot)
#                           from the secrets repo; SIGNING_KEY=path uses a local key file instead
#   APP            the app image name in a sysbuild build (default: the part dir's name)
#   PROBE          probe-rs  probe-rs, jlink, openocd, nrfutil or commander (Simplicity Commander through
#                  west's silabs_commander runner, for SiWx917; DEVICE is its --device for erase)
#   CHIP           probe-rs chip name, for example nRF9151_xxAA;  PROBE_ID  probe-rs --probe value
#   OPENOCD_ARGS   -f files for openocd erase;  FLASH_ARGS  extra west flash arguments
#   WEST_ARGS, CMAKE_ARGS   extra west build arguments, before and after `--`
#   ENV_DEFINES_<env>  C defines for ENV=<env> (local, staging, production), NAME=value words: the app image gets
#                  them as EXTRA_CPPFLAGS (<APP>_EXTRA_CPPFLAGS with sysbuild); check and build both
#   MONITOR        tio -b BAUD (BAUD 115200)
#   RECOVER        shell command for make <part>-recover (default: the probe's own unlock)
#   PROVISION      shell command for make <part>-provision-device SERIAL=... (unset: the command fails)
#   FACTORY_RESET, BOOTLOADER, PARTITIONS, SIZE_BROWSE, FLASH_FIRST, TEST_DEVICE, SHELL   shell commands,
#                  unset by default; each one that is set gives the part the command of that name (std_fw_hooks)
#   FLASH_ERASES   the PROBE values whose flash erases the whole chip, such as openocd: flash then needs CONFIRM=erase
#   OTA_BUCKET     $(OTA_BUCKET) from make/project.mk;  OTA_PREFIX  <project>/<part>/<env>;  WRANGLER  npx --yes wrangler@4
#   RELEASE_HOOK   shell command run after a release upload (VERSION SHA256 OTA_KEY OTA_FILE set)
#   POWER          ppk2     energy profiler for make <part>-power: ppk2 (ppk2-api) or joulescope (POWER= wins)
#   POWER_PYTHON   python3  the python with ppk2-api or joulescope;  POWER_S 10  seconds (DURATION= wins)
#   POWER_MV 3300, POWER_MODE source (or ampere), POWER_RATE 1000 Hz (joulescope)
# Builds go to <dir>/build/<board with / as _>; `make <part>-check` builds with warnings as errors
# into <dir>/build/check-<board> (MCUboot's own development key, no secrets) and runs twister on
# <dir>/tests with native_sim on Linux.

define kind_zephyr
# the part is started once its folder has its CMakeLists.txt (std_started in common.mk): until then setup, check and build
# skip it and flash and release refuse
$(1)_START ?= CMakeLists.txt
$(if $(and $(strip $($(1)_ZEPHYR)),$(filter file command line environment override,$(origin $(1)_NCS))),$(error $(1): set $(1)_ZEPHYR (upstream Zephyr) or $(1)_NCS (nRF Connect SDK) in make/project.mk, not both))
$(1)_ZEPHYR ?=
$(1)_NCS ?= v3.2.1
$(1)_ZEPHYR_SDK ?= 0.17.4
$(1)_SDK_TOOLCHAINS ?= arm-zephyr-eabi
$(1)_BOARD ?=
$(1)_SYSBUILD ?= 1
$(1)_MCUBOOT ?= 1
$(1)_KEY ?= mcuboot
$(1)_APP ?= $(notdir $(2))
$(1)_PROBE ?= probe-rs
$(1)_CHIP ?=
$(1)_PROBE_ID ?=
$(1)_OPENOCD_ARGS ?=
$(1)_FLASH_ARGS ?=
$(1)_WEST_ARGS ?=
$(1)_CMAKE_ARGS ?=
$(1)_PYTHON ?= python3
$(1)_TOOLCHAIN_ENV ?= /opt/toolchain-env.sh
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
# the west workspace: NCS, or upstream Zephyr when $(1)_ZEPHYR is set (the name is kept for CI and existing projects)
$(1)_NCS_DIR ?= $$(STD_TOOLCHAINS)/$$(if $$(strip $$($(1)_ZEPHYR)),zephyr-$$($(1)_ZEPHYR),ncs-$$($(1)_NCS))
$(1)_SRC = $$(if $$(strip $$($(1)_ZEPHYR)),Zephyr $$($(1)_ZEPHYR),NCS $$($(1)_NCS))
$(1)_DEVICE ?=
$(1)_POWER ?= ppk2
$(1)_POWER_PYTHON ?= python3
$(1)_POWER_S ?= 10
$(1)_POWER_MV ?= 3300
$(1)_POWER_MODE ?= source
$(1)_POWER_RATE ?= 1000
$(1)_PW = $$(or $$(POWER),$$($(1)_POWER))
$(1)_PW_S = $$(or $$(DURATION),$$($(1)_POWER_S))
$(1)_SDK_DIR ?= $$(STD_TOOLCHAINS)/zephyr-sdk-$$($(1)_ZEPHYR_SDK)
$(1)_B = $$(or $$(BOARD),$$($(1)_BOARD))
$(1)_P = $$(or $$(PROBE),$$($(1)_PROBE))
$(1)_BUILD = $$(CURDIR)/$(2)/build/$$(subst /,_,$$($(1)_B))
$(1)_CHECK_BUILD = $$(CURDIR)/$(2)/build/check-$$(subst /,_,$$($(1)_B))

.PHONY: $(1)-release-run $(1)-doctor $(1)-setup $(1)-update $(1)-check $(1)-build $(1)-clean $(1)-distclean $(1)-flash $(1)-erase $(1)-monitor $(1)-debug $(1)-release $(1)-version $(1)-size $(1)-config $(1)-keygen $(1)-provision-device $(1)-recover $(1)-power

$(call std_verb,$(1),doctor,firmware,Check NCS and Zephyr SDK and probe and signing key and ports read only)
$(1)-doctor:
	@$$(call zephyr_doctor,$(1),$(2))

$(call std_verb,$(1),setup,firmware,Install $$($(1)_SRC) and Zephyr SDK $$($(1)_ZEPHYR_SDK) into $$(STD_TOOLCHAINS) shared)
$(1)-setup:
	@$$(call std_skip_unstarted,$(1),$(2),setup) $$(call zephyr_setup,$(1),$(2))

# The commands that run west or the Zephyr SDK set up the pinned NCS and SDK first when they are not ready (std_ready
# in common.mk). release and release-assets build through the targets below.
$(call std_ready,$(1),$(2),zephyr_ready,check build debug size config)
# flash has it too, on its own line: a flash that is refused (std_fw_flash_refused) sets nothing up.

$(call std_verb,$(1),update,firmware,List NCS or Zephyr releases or pin TO=vX.Y.Z [SDK=] in make/project.mk and set up)
$(1)-update:
	@$$(call zephyr_update,$(1),$(2))

$(call std_verb,$(1),check,firmware,Build with warnings as errors and run native_sim tests on Linux)
# -Werror through EXTRA_CFLAGS reaches Zephyr and the app, not the images built on their own: with
# CONFIG_COMPILER_WARNINGS_AS_ERRORS, NCS also passes -Werror to TF-M (every /ns board), whose own sources warn (v21).
$(1)-check:
	@$$(call std_skip_unstarted,$(1),$(2),check) $$(call zephyr_west_build,$(1),$(2),$$($(1)_CHECK_BUILD),,-DEXTRA_CFLAGS=-Werror)
	@$$(call std_started,$(1),$(2)) || exit 0; $$(call zephyr_twister,$(1),$(2))

$(call std_verb,$(1),build,firmware,Signed sysbuild build for $$($(1)_B) into $(2)/build)
$(1)-build:
	@$$(call std_skip_unstarted,$(1),$(2),build) $$(call zephyr_west_build,$(1),$(2),$$($(1)_BUILD),1,)

$(call std_verb,$(1),flash,firmware,Build then flash with PROBE= probe-rs jlink openocd nrfutil or commander and NOBUILD=1 to skip the build)
$(1)-flash: $$(if $$(call std_fw_flash_refused,$(1)),,$(1)-ready $$(if $$(NOBUILD),,$(1)-build))
	@$$(call std_fw_flash_guard,$(1)) $$(call std_refuse_unstarted,$(1),$(2),flash) $$(call zephyr_flash,$(1),$(2))

$(call std_verb,$(1),erase,firmware,Erase the whole chip and needs CONFIRM=erase)
$(1)-erase:
	@$$(call std_confirm,erase) && { $$(call zephyr_erase,$(1),$(2)); }

$(call std_extra,$(1),recover,firmware,Unlock a protected chip by erasing it all and needs CONFIRM=erase)
$(1)-recover:
	@$$(call std_confirm,erase) && { $$(call zephyr_recover,$(1)); }

$(call std_verb,$(1),monitor,firmware,Serial console on PORT or the only port and logged to $(2)/build/monitor.log)
$(1)-monitor:
	@$$(call zephyr_monitor,$(1),$(2))

$(call std_verb,$(1),debug,firmware,GDB on the built image through the probe)
$(1)-debug:
	@$$(call zephyr_debug,$(1),$(2))

$(call std_extra,$(1),size,firmware,ROM and RAM report of the build)
$(1)-size:
	@$$(call zephyr_target,$(1),rom_report ram_report)

$(call std_extra,$(1),config,firmware,menuconfig on the build)
$(1)-config:
	@$$(call zephyr_target,$(1),menuconfig)

$(call std_extra,$(1),keygen,firmware,Create the MCUboot signing key $$($(1)_KEY) in the secrets repo and never overwrite)
$(1)-keygen:
	@$$(call std_fw_keygen,$(1),$$($(1)_KEY),mcuboot-ecdsa-p256)

$(call std_extra,$(1),power,firmware,Current profile with POWER= ppk2 or joulescope for DURATION= seconds into $(2)/build/power.csv with avg min max)
$(1)-power:
	@$$(call zephyr_power,$(1),$(2))

$(call std_fw_board,$(1),zephyr_reboot,$(2),factory-reset bootloader partitions size-browse flash-first test-device shell)

$(call std_extra,$(1),provision-device,firmware,Per device setup SERIAL= through $(1)_PROVISION which make/project.mk sets)
$(1)-provision-device:
	@$$(call std_fw_provision,$(1))

$(call std_verb,$(1),release,release,Signed dfu_application.zip to the OTA store as ver and latest with CHANNEL=ota and ENV= and PROMOTE=1 for stable)
$(1)-release:
	@$$(call std_fw_release_gate,$(1)) $(MAKE) --no-print-directory $(1)-release-run

$(1)-release-run:
	@$$(call std_refuse_unstarted,$(1),$(2),release) $$(call std_channel,$(1),ota) && $$(std_production_guard) && { $$(std_fw_remote_env); } && $$(if $$(NOBUILD),true,$(MAKE) --no-print-directory $(1)-build) && { $$(call zephyr_release,$(1),$(2)); }

$(call std_verb,$(1),version,release,Firmware version from $(2)/VERSION)

$(call std_release,$(1),zephyr,$(2),zephyr_release_assets,build)
$(1)-version:
	@$$(call std_fw_print_version,$(1),$(2))

$(call std_verb,$(1),clean,firmware,Remove $(2)/build)
$(1)-clean:
	@rm -rf "$$(CURDIR)/$(2)/build"

$(call std_verb,$(1),distclean,firmware,Remove $(2)/build and keep the shared toolchains)
$(1)-distclean: $(1)-clean
endef
