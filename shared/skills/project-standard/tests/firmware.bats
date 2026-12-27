#!/usr/bin/env bats
# Firmware kinds (zephyr, espidf, pio, arm-gcc, circuitpython) against stub tools: every tool the
# kinds call (west, probe-rs, idf.py, pio, dfu-util, docker, ...) records its argv; nothing touches a
# device, the network, ~/.toolchains or ~/.secrets. secrets.sh is replaced by a stub that implements
# with-file ({} -> a temp file), exec and keygen.

load helpers

FW_KINDS="zephyr espidf pio arm-gcc circuitpython"

setup() {
  std_setup_env
  export STD_TOOLCHAINS="$BATS_TEST_TMPDIR/toolchains"
  # fake pinned SDKs: what the kinds look for before they run anything
  mkdir -p "$STD_TOOLCHAINS/ncs-v3.2.1/zephyr" "$STD_TOOLCHAINS/zephyr-sdk-0.17.4" "$STD_TOOLCHAINS/esp-idf-v5.5"
  : >"$STD_TOOLCHAINS/ncs-v3.2.1/zephyr/zephyr-env.sh"
  : >"$STD_TOOLCHAINS/esp-idf-v5.5/export.sh"
  # ... and set up, so a command does not run its part's setup first (std_ready): the NCS workspace updated with west in
  # its venv, the ESP-IDF tools installed for the targets the tests use, and the pio part fw's packages (a stamp dated
  # ahead of any platformio.ini a test writes). The tests of setup and of std_ready remove these.
  mkdir -p "$STD_TOOLCHAINS/ncs-v3.2.1/.venv/bin" "$BATS_TEST_TMPDIR/proj/fw/.pio"
  : >"$STD_TOOLCHAINS/ncs-v3.2.1/.std-updated"
  printf '#!/bin/sh\nexit 0\n' >"$STD_TOOLCHAINS/ncs-v3.2.1/.venv/bin/west"
  chmod +x "$STD_TOOLCHAINS/ncs-v3.2.1/.venv/bin/west"
  : >"$STD_TOOLCHAINS/esp-idf-v5.5/.std-installed-esp32c6"
  : >"$STD_TOOLCHAINS/esp-idf-v5.5/.std-installed-esp32s3"
  touch -t 209901010000 "$BATS_TEST_TMPDIR/proj/fw/.pio/.std-setup"
  for t in west probe-rs nrfutil openocd JLinkExe idf.py pio dfu-util st-flash docker esptool tio npx \
    arm-none-eabi-gcc arm-none-eabi-size cmake ninja; do
    stub_recorder "$t"
  done
  # objcopy makes the .bin it is asked for
  stub_cmd arm-none-eabi-objcopy 'printf "%s\n" "$@" >>"$STUB_LOG/arm-none-eabi-objcopy.argv"; : >"${@: -1}"'
  # no real serial ports on the test machine: the glob points into the temp dir
  export PORTS_DIR="$BATS_TEST_TMPDIR/dev"
  mkdir -p "$PORTS_DIR"
  # make reports physical paths (/private/var/... on macOS), so compare against those
  P="$(cd "$BATS_TEST_TMPDIR" && pwd -P)/proj"
}

# fwproject 'PARTS' 'more project.mk lines'
fwproject() {
  mkproject "$P" "PROJECT := demo
PARTS := $1
OTA_BUCKET := ota-bucket
STD_PORT_GLOB := $PORTS_DIR/cu.*
$2"
  for k in $FW_KINDS; do cp "$STD_TEMPLATES/kinds/$k.mk" "$P/make/kinds/"; done
  cat >"$P/make/bin/secrets.sh" <<'EOF'
#!/usr/bin/env bash
# test stub of secrets.sh: records the call, then does what the real one does for the command
printf '%s\n' "$*" >>"$STUB_LOG/secrets.calls"
cmd="$1"; shift
case "$cmd" in
  with-file)
    shift; shift
    tmp="$(mktemp)"; echo "KEY" >"$tmp"; printf '%s\n' "$tmp" >"$STUB_LOG/keyfile"
    args=(); for a in "$@"; do args+=("${a//\{\}/$tmp}"); done
    "${args[@]}"; rc=$?; rm -f "$tmp"; exit "$rc" ;;
  exec) shift 2; shift; exec "$@" ;;
  keygen) exit 0 ;;
  *) exit 0 ;;
esac
EOF
  chmod +x "$P/make/bin/secrets.sh"
  cd "$P"
  # each part started (std_started): the file its kind builds from, so its targets run; arm-gcc and circuitpython
  # tests write their own (CMakeLists.txt or Makefile picks the build system). FW_EMPTY=1 leaves the parts empty.
  local spec name kind dir
  if [ "${FW_EMPTY:-}" != 1 ]; then
    for spec in $1; do
      IFS=: read -r name kind dir <<<"$spec"
      dir="${dir:-$name}"
      case "$kind" in
        zephyr | espidf) mkdir -p "$dir"; [ -e "$dir/CMakeLists.txt" ] || : >"$dir/CMakeLists.txt" ;;
        pio) mkdir -p "$dir"; [ -e "$dir/platformio.ini" ] || : >"$dir/platformio.ini" ;;
      esac
    done
  fi
}

argv() { cat "$STUB_LOG/$1.argv" 2>/dev/null; }

zephyr_proj() {
  fwproject 'firmware:zephyr' 'firmware_BOARD := nrf9151dk/nrf9151/ns
firmware_CHIP := nRF9151_xxAA'
  mkdir -p firmware
  printf 'VERSION_MAJOR = 1\nVERSION_MINOR = 4\nPATCHLEVEL = 2\n' >firmware/VERSION
}

zephyr_built() {
  B="$P/firmware/build/nrf9151dk_nrf9151_ns"
  mkdir -p "$B"
  echo hex >"$B/merged.hex"
  echo zip >"$B/dfu_application.zip"
  FW_ENV="${1:-local}" fw_stamp "$B" merged.hex dfu_application.zip
}

# fw_stamp DIR FILE...: what a 1.12 build leaves in DIR for images the test made by hand: std-env (ENV $FW_ENV, default
# local, no defines) unless there is one, and std-env.sha256 with the sha256 of each FILE (relative to DIR)
fw_stamp() {
  local d="$1" f
  shift
  [ -f "$d/std-env" ] || printf 'env=%s\n\n' "${FW_ENV:-local}" >"$d/std-env"
  : >"$d/std-env.sha256"
  for f in "$@"; do printf '%s  %s\n' "$(shasum -a 256 "$d/$f" | cut -d' ' -f1)" "$f" >>"$d/std-env.sha256"; done
}

# --- zephyr ----------------------------------------------------------------------------------

@test "all firmware kinds parse together and list their targets in help" {
  fwproject 'firmware:zephyr esp:espidf fw2:pio iface:arm-gcc cpy:circuitpython' 'firmware_BOARD := nrf52840dk/nrf52840'
  run make help
  [ "$status" -eq 0 ]
  for t in firmware-build firmware-flash firmware-keygen firmware-recover esp-fuse-burn esp-fuse-lockdown \
    fw2-test iface-flash cpy-flash-files firmware-release firmware-ports firmware-reboot esp-partitions esp-fuse-show cpy-provision-device; do
    [[ "$output" == *"$t"* ]] || { echo "missing $t"; false; }
  done
}

@test "zephyr build passes BOARD, pristine auto and sysbuild, and signs with the key from the secrets repo" {
  zephyr_proj
  run make firmware-build
  [ "$status" -eq 0 ]
  a="$(argv west)"
  [[ "$a" == *$'build\n--pristine\nauto\n--sysbuild\n-b\nnrf9151dk/nrf9151/ns'* ]]
  [[ "$a" == *"$P/firmware/build/nrf9151dk_nrf9151_ns"* ]]
  [[ "$a" == *"-DSB_CONFIG_BOOTLOADER_MCUBOOT=y"* ]]
  # the {} placeholder became the temporary key file, which is gone afterwards
  key="$(cat "$STUB_LOG/keyfile")"
  [[ "$a" == *"-DSB_CONFIG_BOOT_SIGNATURE_KEY_FILE=\"$key\""* ]]
  [ ! -e "$key" ]
  grep -q '^with-file mcuboot -- west build' "$STUB_LOG/secrets.calls"
}

@test "zephyr BOARD= on the command line wins over the project setting" {
  zephyr_proj
  run make firmware-build BOARD=nrf52840dk/nrf52840
  [ "$status" -eq 0 ]
  [[ "$(argv west)" == *$'-b\nnrf52840dk/nrf52840'* ]]
  [[ "$(argv west)" == *"build/nrf52840dk_nrf52840"* ]]
}

@test "zephyr check builds with warnings as errors and needs no secrets" {
  zephyr_proj
  run make firmware-check
  [ "$status" -eq 0 ]
  [[ "$(argv west)" == *"-DEXTRA_CFLAGS=-Werror"* ]]
  [[ "$(argv west)" != *"CONFIG_COMPILER_WARNINGS_AS_ERRORS"* ]]
  [[ "$(argv west)" == *"build/check-nrf9151dk_nrf9151_ns"* ]]
  [[ "$(argv west)" != *"SIGNATURE_KEY_FILE"* ]]
  [ ! -f "$STUB_LOG/secrets.calls" ]
}

@test "zephyr build refuses without a board" {
  fwproject 'firmware:zephyr'
  run make firmware-build
  [ "$status" -ne 0 ]
  [[ "$output" == *"no board"* ]]
  [ ! -f "$STUB_LOG/west.argv" ]
}

@test "zephyr build refuses when the pinned NCS is not installed" {
  zephyr_proj
  run make firmware-build firmware_NCS=v9.9.9
  [ "$status" -ne 0 ]
  [[ "$output" == *"make firmware-setup"* ]]
}

# git that records its argv and, for a clone, makes the clone folder with a west.yml
zephyr_stub_git() {
  stub_cmd git 'printf "%s\n" "$@" >>"$STUB_LOG/git.argv"; printf -- "--\n" >>"$STUB_LOG/git.argv"
if [ "${1:-}" = -c ]; then shift 2; fi
if [ "${1:-}" = clone ]; then d="${@: -1}"; mkdir -p "$d"; : >"$d/west.yml"; fi
exit 0'
}

# A stand-in for the nRF Connect SDK toolchain image: its environment script sets ZEPHYR_SDK_INSTALL_DIR to an SDK
# of version 0.17.0 and leaves a mark each time it is sourced.
zephyr_image() {
  IMG="$BATS_TEST_TMPDIR/image"
  mkdir -p "$IMG/zephyr-sdk"
  echo 0.17.0 >"$IMG/zephyr-sdk/sdk_version"
  printf 'export ZEPHYR_SDK_INSTALL_DIR="%s/zephyr-sdk"\necho sourced >>"%s/sourced"\n' "$IMG" "$IMG" >"$IMG/toolchain-env.sh"
  echo "firmware_TOOLCHAIN_ENV := $IMG/toolchain-env.sh" >>make/project.mk
}

@test "zephyr setup in the nRF Connect SDK toolchain image uses its toolchain and fetches only a shallow NCS" {
  zephyr_proj
  rm -rf "$STD_TOOLCHAINS/ncs-v3.2.1/.std-updated" "$STD_TOOLCHAINS/ncs-v3.2.1/.venv"
  zephyr_image
  zephyr_stub_git
  for t in dtc gperf python3 pip curl; do stub_recorder "$t"; done
  rmdir "$STD_TOOLCHAINS/zephyr-sdk-0.17.4"
  echo 0.17.0 >"$STD_TOOLCHAINS/ncs-v3.2.1/zephyr/SDK_VERSION"
  run env -u ZEPHYR_SDK_INSTALL_DIR CI=true make firmware-setup
  [ "$status" -eq 0 ]
  [[ "$output" == *"toolchain of the nRF Connect SDK image ($IMG/toolchain-env.sh)"* ]]
  [[ "$output" == *"Zephyr SDK 0.17.0 of the image"* ]]
  [[ "$output" != *"asks for Zephyr SDK"* ]]
  [ -f "$IMG/sourced" ]
  ncs="$STD_TOOLCHAINS/ncs-v3.2.1"
  [[ "$(argv git)" == *$'clone\n-q\n--depth\n1\n--branch\nv3.2.1\nhttps://github.com/nrfconnect/sdk-nrf\n'"$ncs/nrf"* ]]
  [[ "$(argv west)" == *$'init\n-l\n'"$ncs/nrf"* ]]
  [[ "$(argv west)" == *$'update\n--narrow\n-o=--depth=1'* ]]
  [ -f "$ncs/.std-updated" ]
  # no venv, no pip, no SDK download
  [ ! -e "$ncs/.venv" ]
  [ ! -f "$STUB_LOG/python3.argv" ]
  [ ! -f "$STUB_LOG/pip.argv" ]
  [ ! -f "$STUB_LOG/curl.argv" ]
  [ ! -e "$STD_TOOLCHAINS/zephyr-sdk-0.17.4" ]
}

@test "zephyr setup in the image warns when NCS asks for another Zephyr SDK than the image has" {
  zephyr_proj
  zephyr_image
  zephyr_stub_git
  for t in dtc gperf; do stub_recorder "$t"; done
  echo 0.17.4 >"$STD_TOOLCHAINS/ncs-v3.2.1/zephyr/SDK_VERSION"
  run env -u ZEPHYR_SDK_INSTALL_DIR make firmware-setup
  [ "$status" -eq 0 ]
  [[ "$output" == *"NCS v3.2.1 asks for Zephyr SDK 0.17.4, the image has 0.17.0"* ]]
}

@test "zephyr setup with a restored NCS workspace (CI cache) fetches nothing" {
  zephyr_proj
  zephyr_image
  zephyr_stub_git
  for t in dtc gperf; do stub_recorder "$t"; done
  mkdir -p "$STD_TOOLCHAINS/ncs-v3.2.1/.west"
  : >"$STD_TOOLCHAINS/ncs-v3.2.1/.std-updated"
  run env -u ZEPHYR_SDK_INSTALL_DIR make firmware-setup
  [ "$status" -eq 0 ]
  [ ! -f "$STUB_LOG/git.argv" ]
  [ ! -f "$STUB_LOG/west.argv" ]
}

@test "zephyr setup outside the image makes a venv with west and the NCS python requirements" {
  zephyr_proj
  rm -rf "$STD_TOOLCHAINS/ncs-v3.2.1/.std-updated" "$STD_TOOLCHAINS/ncs-v3.2.1/.venv"
  echo "firmware_TOOLCHAIN_ENV := $BATS_TEST_TMPDIR/no-image/toolchain-env.sh" >>make/project.mk
  zephyr_stub_git
  for t in dtc gperf; do stub_recorder "$t"; done
  stub_recorder pip
  stub_cmd python3 'printf "%s\n" "$@" >>"$STUB_LOG/python3.argv"; mkdir -p "$3/bin"; cp "$STUBS/west" "$STUBS/pip" "$3/bin/"'
  run env -u ZEPHYR_SDK_INSTALL_DIR make firmware-setup
  [ "$status" -eq 0 ]
  [[ "$output" != *"toolchain of the nRF Connect SDK image"* ]]
  ncs="$STD_TOOLCHAINS/ncs-v3.2.1"
  [[ "$(argv python3)" == *$'-m\nvenv\n'"$ncs/.venv"* ]]
  [[ "$(argv pip)" == *$'install\n-q\n--upgrade\npip\nwest'* ]]
  [[ "$(argv pip)" == *"$ncs/nrf/scripts/requirements.txt"* ]]
  [[ "$(argv west)" == *$'init\n-l\n'"$ncs/nrf"* ]]
  [[ "$output" == *"Zephyr SDK $STD_TOOLCHAINS/zephyr-sdk-0.17.4"* ]]
}

# A Zephyr SDK to download: curl gives an archive whose setup.sh makes the toolchain folder. Like the real one it stops
# without wget; SDK_FAIL=1 makes it fail later. NOWGET is PATH without the folders that have a wget.
zephyr_sdk_download() {
  local src="$BATS_TEST_TMPDIR/sdk-src" d IFS
  zephyr_proj
  echo "firmware_TOOLCHAIN_ENV := $BATS_TEST_TMPDIR/no-image/toolchain-env.sh" >>make/project.mk
  zephyr_stub_git
  for d in dtc gperf; do stub_recorder "$d"; done
  SDK="$STD_TOOLCHAINS/zephyr-sdk-0.17.4"
  rmdir "$SDK"
  mkdir -p "$src/zephyr-sdk-0.17.4"
  cat >"$src/zephyr-sdk-0.17.4/setup.sh" <<'EOF'
#!/bin/bash
cd "$(dirname "$0")" || exit 1
command -v wget >/dev/null || exit 91
[ -z "${SDK_FAIL:-}" ] || exit 20
mkdir -p "$2"
EOF
  chmod +x "$src/zephyr-sdk-0.17.4/setup.sh"
  tar cJf "$BATS_TEST_TMPDIR/sdk.tar.xz" -C "$src" zephyr-sdk-0.17.4
  stub_cmd curl "echo curl >>'$STUB_LOG/curl.argv'; /bin/cat '$BATS_TEST_TMPDIR/sdk.tar.xz'"
  NOWGET=''
  IFS=:
  for d in $PATH; do [ -x "$d/wget" ] || NOWGET="$NOWGET${NOWGET:+:}$d"; done
}

@test "zephyr setup without wget stops before it downloads anything, and leaves no SDK behind" {
  zephyr_sdk_download
  run env -u ZEPHYR_SDK_INSTALL_DIR PATH="$NOWGET" make firmware-setup
  [ "$status" -ne 0 ] || false
  [[ "$output" == *"wget not found"*"brew install wget"* ]] || false
  [ ! -e "$SDK" ] || false
  [ ! -f "$STUB_LOG/curl.argv" ] || false
}

@test "zephyr setup puts the SDK in place only once its toolchains are in, and starts a failed one again" {
  zephyr_sdk_download
  stub_recorder wget
  run env -u ZEPHYR_SDK_INSTALL_DIR SDK_FAIL=1 make firmware-setup
  [ "$status" -ne 0 ] || false
  [ ! -e "$SDK" ] || false
  run env -u ZEPHYR_SDK_INSTALL_DIR make firmware-setup
  [ "$status" -eq 0 ] || false
  [ -d "$SDK/arm-zephyr-eabi" ] || false
  [ ! -e "$SDK.partial" ] || false
  [ "$(grep -c '^curl$' "$STUB_LOG/curl.argv")" -eq 2 ] || false
}

@test "zephyr: an SDK without its toolchain is not ready, doctor says so, and setup adds only the toolchain" {
  zephyr_sdk_download
  stub_recorder wget
  cp -R "$BATS_TEST_TMPDIR/sdk-src/zephyr-sdk-0.17.4" "$SDK"
  run env -u ZEPHYR_SDK_INSTALL_DIR make firmware-doctor
  [[ "$output" == *"Zephyr SDK 0.17.4 has no arm-zephyr-eabi: make firmware-setup"* ]] || false
  run env -u ZEPHYR_SDK_INSTALL_DIR make -n firmware-size
  [[ "$output" == *$'\n> firmware: not set up yet'* || "$output" == '> firmware: not set up yet'* ]] || false
  run env -u ZEPHYR_SDK_INSTALL_DIR make firmware-setup
  [ "$status" -eq 0 ] || false
  [ -d "$SDK/arm-zephyr-eabi" ] || false
  [ ! -f "$STUB_LOG/curl.argv" ] || false
  run env -u ZEPHYR_SDK_INSTALL_DIR make firmware-doctor
  [[ "$output" != *"has no arm-zephyr-eabi"* ]] || false
  # SDK 1.0 and later keep their toolchains in gnu/
  mkdir "$SDK/gnu"
  mv "$SDK/arm-zephyr-eabi" "$SDK/gnu/"
  run env -u ZEPHYR_SDK_INSTALL_DIR make firmware-doctor
  [[ "$output" != *"has no arm-zephyr-eabi"* ]] || false
}

@test "zephyr build in the image sources its environment when BASH_ENV did not" {
  zephyr_proj
  zephyr_image
  run env -u ZEPHYR_SDK_INSTALL_DIR make firmware-check
  [ "$status" -eq 0 ]
  [ -f "$IMG/sourced" ]
  rm -f "$IMG/sourced"
  run env ZEPHYR_SDK_INSTALL_DIR="$IMG/zephyr-sdk" make firmware-check
  [ "$status" -eq 0 ]
  [ ! -f "$IMG/sourced" ]
}

@test "firmware-flash PROBE=jlink uses the jlink runner on the existing build" {
  zephyr_proj
  zephyr_built
  run make firmware-flash PROBE=jlink NOBUILD=1
  [ "$status" -eq 0 ]
  [[ "$(argv west)" == *$'flash\n--skip-rebuild\n-d\n'"$B"$'\n-r\njlink'* ]]
  [ ! -f "$STUB_LOG/probe-rs.argv" ]
}

@test "firmware-flash builds first, then flashes merged.hex with probe-rs by default" {
  zephyr_proj
  zephyr_built
  run make firmware-flash
  [ "$status" -eq 0 ]
  [[ "$(argv west)" == *"--pristine"* ]]
  [[ "$(argv probe-rs)" == *$'download\n--chip\nnRF9151_xxAA\n--verify\n--binary-format\nhex\n'"$B/merged.hex"* ]]
  [[ "$(argv probe-rs)" == *$'reset\n--chip\nnRF9151_xxAA'* ]]
}

@test "probe-rs flash refuses without a chip name" {
  fwproject 'firmware:zephyr' 'firmware_BOARD := nrf52840dk/nrf52840'
  mkdir -p firmware/build/nrf52840dk_nrf52840
  run make firmware-flash NOBUILD=1
  [ "$status" -ne 0 ]
  [[ "$output" == *"firmware_CHIP"* ]]
  [ ! -f "$STUB_LOG/probe-rs.argv" ]
}

@test "erase without CONFIRM refuses and touches no probe" {
  zephyr_proj
  run make firmware-erase
  [ "$status" -ne 0 ]
  [[ "$output" == *"CONFIRM=erase"* ]]
  run make firmware-erase CONFIRM=production
  [ "$status" -ne 0 ]
  run make firmware-recover
  [ "$status" -ne 0 ]
  [ ! -f "$STUB_LOG/probe-rs.argv" ]
  [ ! -f "$STUB_LOG/nrfutil.argv" ]
}

@test "CONFIRM=erase in the environment is not enough" {
  zephyr_proj
  CONFIRM=erase run make firmware-erase
  [ "$status" -ne 0 ]
  [ ! -f "$STUB_LOG/probe-rs.argv" ]
}

@test "erase and recover with CONFIRM=erase use the probe" {
  zephyr_proj
  run make firmware-erase CONFIRM=erase
  [ "$status" -eq 0 ]
  [[ "$(argv probe-rs)" == *$'erase\n--chip\nnRF9151_xxAA'* ]]
  run make firmware-recover CONFIRM=erase PROBE=nrfutil
  [ "$status" -eq 0 ]
  [[ "$(argv nrfutil)" == *$'device\nrecover'* ]]
}

@test "recover runs the project's <part>_RECOVER hook when set" {
  zephyr_proj
  echo 'firmware_RECOVER = echo HOOK-RECOVER > $(CURDIR)/recover.out' >>make/project.mk
  run make firmware-recover CONFIRM=erase
  [ "$status" -eq 0 ]
  [ "$(cat recover.out)" = HOOK-RECOVER ]
  [ ! -f "$STUB_LOG/probe-rs.argv" ]
}

@test "keygen never overwrites an existing key" {
  zephyr_proj
  mkdir -p "$SECRETS_DIR/demo/keys"
  echo old >"$SECRETS_DIR/demo/keys/mcuboot.sops"
  run make firmware-keygen
  [ "$status" -ne 0 ]
  [[ "$output" == *"already exists"* ]]
  [ ! -f "$STUB_LOG/secrets.calls" ]
  [ "$(cat "$SECRETS_DIR/demo/keys/mcuboot.sops")" = old ]
}

@test "keygen creates a missing key through secrets.sh keygen with the right type" {
  zephyr_proj
  run make firmware-keygen
  [ "$status" -eq 0 ]
  grep -qx 'keygen mcuboot --type mcuboot-ecdsa-p256' "$STUB_LOG/secrets.calls"
}

@test "release with ENV=production without CONFIRM refuses and uploads nothing" {
  zephyr_proj
  zephyr_built
  run make firmware-release CHANNEL=ota ENV=production NOBUILD=1
  [ "$status" -ne 0 ]
  [[ "$output" == *"CONFIRM=production"* ]]
  [ ! -f "$STUB_LOG/npx.argv" ]
  [ ! -f "$STUB_LOG/secrets.calls" ]
}

@test "release refuses ENV=local" {
  zephyr_proj
  zephyr_built
  run make firmware-release CHANNEL=ota NOBUILD=1
  [ "$status" -ne 0 ]
  [[ "$output" == *"ENV=staging or ENV=production"* ]]
  [ ! -f "$STUB_LOG/npx.argv" ]
}

@test "release uploads <ver>/ and latest/ under secrets.sh exec, stable/ with PROMOTE=1" {
  zephyr_proj
  zephyr_built staging
  run make firmware-release CHANNEL=ota ENV=staging NOBUILD=1 PROMOTE=1
  [ "$status" -eq 0 ]
  grep -q '^exec --env staging -- bash -c' "$STUB_LOG/secrets.calls"
  a="$(argv npx)"
  [[ "$a" == *"ota-bucket/demo/firmware/staging/1.4.2/dfu_application.zip"* ]]
  [[ "$a" == *"ota-bucket/demo/firmware/staging/latest/dfu_application.zip"* ]]
  [[ "$a" == *"ota-bucket/demo/firmware/staging/stable/dfu_application.zip"* ]]
  [[ "$a" == *"$B/dfu_application.zip"* ]]
}

@test "in a tag pipeline release acts only on its own <part>-v* tag" {
  zephyr_proj
  zephyr_built staging
  CI_COMMIT_TAG=hardware-v3 run make firmware-release CHANNEL=ota ENV=staging NOBUILD=1
  [ "$status" -eq 0 ]
  [[ "$output" == *"not a firmware release"* ]]
  [ ! -f "$STUB_LOG/npx.argv" ]
  CI_COMMIT_TAG=firmware-v1.4.2 run make firmware-release CHANNEL=ota ENV=staging NOBUILD=1
  [ "$status" -eq 0 ]
  [[ "$(argv npx)" == *"1.4.2/dfu_application.zip"* ]]
}

@test "release with ENV=production CONFIRM=production goes through" {
  zephyr_proj
  zephyr_built production
  run make firmware-release CHANNEL=ota ENV=production CONFIRM=production NOBUILD=1
  [ "$status" -eq 0 ]
  [[ "$(argv npx)" == *"demo/firmware/production/1.4.2/dfu_application.zip"* ]]
  [[ "$(argv npx)" != *"stable/"* ]]
}

@test "no OTA bucket (no Cloudflare): every firmware kind's release fails and says what to set (1.21), and help leaves it out" {
  fwproject 'firmware:zephyr esp:espidf fw2:pio iface:arm-gcc cpy:circuitpython' 'firmware_BOARD := nrf52840dk/nrf52840
OTA_BUCKET :='
  for p in firmware esp fw2 iface cpy; do
    run make "$p-release" CHANNEL=ota ENV=production CONFIRM=production
    [ "$status" -ne 0 ] || { echo "$p: $output"; false; }
    [[ "$output" == *"error $p: no OTA bucket, so nothing was published: set OTA_BUCKET (or ${p}_OTA_BUCKET) in make/project.mk"* ]] || false
    # another part's tag is still nothing to do, bucket or not
    GITHUB_REF_NAME=other-v1.0.0 run make "$p-release" CHANNEL=ota ENV=production CONFIRM=production
    [ "$status" -eq 0 ] || { echo "$p: $output"; false; }
    [ "$output" = "$p: tag other-v1.0.0 is not a $p release, nothing to do" ]
  done
  # nothing built, nothing unlocked, nothing uploaded
  [ ! -f "$STUB_LOG/west.argv" ] && [ ! -f "$STUB_LOG/npx.argv" ] && [ ! -f "$STUB_LOG/secrets.calls" ]
  run make release CHANNEL=ota ENV=production CONFIRM=production
  [ "$status" -ne 0 ]
  [ ! -f "$STUB_LOG/npx.argv" ]
  run make help
  [ "$status" -eq 0 ]
  for p in firmware esp fw2 iface cpy; do
    [[ "$output" != *"$p-release "* ]] || { echo "$p-release is listed"; false; }
    [[ "$output" == *"$p-release-assets"* ]]
  done
  run make help ALL=1
  [[ "$output" == *"firmware-release "* ]]
}

@test "a part's own <part>_OTA_BUCKET publishes it without the project's OTA_BUCKET, and help lists it" {
  zephyr_proj
  zephyr_built staging
  printf 'OTA_BUCKET :=\nfirmware_OTA_BUCKET := own-bucket\n' >>make/project.mk
  run make firmware-release CHANNEL=ota ENV=staging NOBUILD=1
  [ "$status" -eq 0 ]
  [[ "$(argv npx)" == *"own-bucket/demo/firmware/staging/1.4.2/dfu_application.zip"* ]]
  run make help
  [[ "$output" == *"firmware-release "* ]]
}

@test "provision needs SERIAL and runs the <part>_PROVISION hook with SERIAL exported" {
  zephyr_proj
  echo 'firmware_PROVISION = echo "provisioned $$SERIAL" > $(CURDIR)/prov.out' >>make/project.mk
  run make firmware-provision-device
  [ "$status" -ne 0 ]
  [[ "$output" == *"SERIAL= is required"* ]]
  run make firmware-provision-device 'SERIAL=a;rm'
  [ "$status" -ne 0 ]
  run make firmware-provision-device SERIAL=CG-0042
  [ "$status" -eq 0 ]
  [ "$(cat prov.out)" = "provisioned CG-0042" ]
}

@test "version reads the Zephyr VERSION file" {
  zephyr_proj
  run make firmware-version
  [ "$status" -eq 0 ]
  [ "$output" = "firmware 1.4.2" ]
}

@test "doctor names what is missing and fails" {
  fwproject 'firmware:zephyr' 'firmware_NCS := v9.9.9'
  run make firmware-doctor
  [ "$status" -ne 0 ]
  [[ "$output" == *"NCS v9.9.9 missing: make firmware-setup"* ]]
  [[ "$output" == *"no board"* ]]
  [[ "$output" == *"signing key mcuboot missing"* ]]
}

# --- ports --------------------------------------------------------------------------------------

@test "monitor port detection: none and several are errors that name PORT=" {
  zephyr_proj
  run make firmware-monitor
  [ "$status" -ne 0 ]
  [[ "$output" == *"no serial port found"* ]]
  : >"$PORTS_DIR/cu.usbmodem1"
  : >"$PORTS_DIR/cu.usbmodem2"
  run make firmware-monitor
  [ "$status" -ne 0 ]
  [[ "$output" == *"several serial ports"* ]]
  [[ "$output" == *"cu.usbmodem1"* ]]
  [ ! -f "$STUB_LOG/tio.argv" ]
}

@test "monitor uses the only port and logs to build/monitor.log" {
  zephyr_proj
  : >"$PORTS_DIR/cu.usbmodem1"
  stub_cmd script 'printf "%s\n" "$@" >"$STUB_LOG/script.argv"'
  run make firmware-monitor
  [ "$status" -eq 0 ]
  a="$(cat "$STUB_LOG/script.argv")"
  [[ "$a" == *"$P/firmware/build/monitor.log"* ]]
  [[ "$a" == *$'tio\n-b\n115200\n'"$PORTS_DIR/cu.usbmodem1"* ]]
}

# --- espidf -------------------------------------------------------------------------------------

esp_proj() {
  fwproject 'esp:espidf' "$1"
  mkdir -p esp
  echo 2.1.0 >esp/version.txt
}

@test "espidf build passes the target, its build dir and its sdkconfig" {
  esp_proj
  run make esp-build TARGET=esp32s3
  [ "$status" -eq 0 ]
  a="$(argv idf.py)"
  [[ "$a" == *$'-B\n'"$P/esp/build/esp32s3"* ]]
  [[ "$a" == *"SDKCONFIG=$P/esp/sdkconfig.esp32s3"* ]]
  [[ "$a" == *"IDF_TARGET=esp32s3"* ]]
  [[ "$a" == *$'\nbuild\n'* ]]
}

@test "espidf flash refuses an encrypted part on a fresh chip without FIRST=1" {
  esp_proj 'esp_FLASH_ENCRYPTION := 1'
  mkdir -p esp/build/esp32c6
  fw_stamp esp/build/esp32c6
  stub_cmd python 'echo "SPI_BOOT_CRYPT_CNT (BLOCK0)   Enables flash encryption = Disable (0b000) R/W"; echo "KEY_PURPOSE_0 (BLOCK0)  = USER (0) R/W"'
  : >"$PORTS_DIR/cu.usbmodem1"
  run make esp-flash NOBUILD=1
  [ "$status" -ne 0 ]
  [[ "$output" == *"FIRST=1"* ]]
  [[ "$(argv idf.py)" != *"flash"* ]]
  run make esp-flash NOBUILD=1 FIRST=1
  [ "$status" -eq 0 ]
  [[ "$(argv idf.py)" == *$'bootloader-flash\nflash'* ]]
}

@test "espidf flash refuses FIRST=1 on a half burned chip and uses encrypted-flash once encryption is on" {
  esp_proj 'esp_FLASH_ENCRYPTION := 1'
  mkdir -p esp/build/esp32c6
  fw_stamp esp/build/esp32c6
  : >"$PORTS_DIR/cu.usbmodem1"
  stub_cmd python 'echo "SPI_BOOT_CRYPT_CNT (BLOCK0) = Disable (0b000) R/W"; echo "KEY_PURPOSE_1 (BLOCK0) = XTS_AES_128_KEY (4) R/-"'
  run make esp-flash NOBUILD=1 FIRST=1
  [ "$status" -ne 0 ]
  [[ "$output" == *"interrupted first boot"* ]]
  stub_cmd python 'echo "SPI_BOOT_CRYPT_CNT (BLOCK0) = Enable (0b001) R/W"; echo "KEY_PURPOSE_1 (BLOCK0) = XTS_AES_128_KEY (4) R/-"'
  run make esp-flash NOBUILD=1
  [ "$status" -eq 0 ]
  [[ "$(argv idf.py)" == *"encrypted-flash"* ]]
}

@test "espidf eFuse burns need CONFIRM=fuse and erase needs CONFIRM=erase" {
  esp_proj
  stub_recorder python
  : >"$PORTS_DIR/cu.usbmodem1"
  run make esp-fuse-burn EFUSE='DIS_USB_JTAG 1'
  [ "$status" -ne 0 ]
  run make esp-fuse-burn EFUSE='DIS_USB_JTAG 1' CONFIRM=erase
  [ "$status" -ne 0 ]
  run make esp-fuse-lockdown
  [ "$status" -ne 0 ]
  run make esp-erase
  [ "$status" -ne 0 ]
  [ ! -f "$STUB_LOG/python.argv" ]
  run make esp-fuse-burn EFUSE='DIS_USB_JTAG 1' CONFIRM=fuse
  [ "$status" -eq 0 ]
  [[ "$(argv python)" == *$'--do-not-confirm\nburn_efuse\nDIS_USB_JTAG\n1'* ]]
  run make esp-fuse-lockdown CONFIRM=fuse
  [ "$status" -ne 0 ]
  [[ "$output" == *"esp_LOCKDOWN_EFUSES"* ]]
}

@test "espidf keygen asks for a secure boot v2 key" {
  esp_proj
  run make esp-keygen
  [ "$status" -eq 0 ]
  grep -qx 'keygen secure-boot --type espsecure-v2' "$STUB_LOG/secrets.calls"
}

# --- pio ----------------------------------------------------------------------------------------

@test "pio build and check use the env; check runs pio check and the native tests" {
  fwproject 'fw:pio' 'fw_PIO_ENV := esp32dev'
  mkdir -p fw
  printf '[env:esp32dev]\nboard = esp32dev\n[env:native]\nplatform = native\n' >fw/platformio.ini
  run make fw-build
  [ "$status" -eq 0 ]
  [[ "$(argv pio)" == *$'run\n-d\n'"$P/fw"$'\n-e\nesp32dev'* ]]
  run make fw-check
  [ "$status" -eq 0 ]
  [[ "$(argv pio)" == *$'check\n-d\n'"$P/fw"* ]]
  [[ "$(argv pio)" == *$'test\n-d\n'"$P/fw"$'\n-e\nnative'* ]]
}

@test "pio flash uploads to the only port, PIO_ENV= on the command line wins" {
  fwproject 'fw:pio' 'fw_PIO_ENV := esp32dev'
  mkdir -p fw
  : >"$PORTS_DIR/cu.usbserial-1"
  run make fw-flash PIO_ENV=esp32s3
  [ "$status" -eq 0 ]
  [[ "$(argv pio)" == *$'-e\nesp32s3\n-t\nupload\n--upload-port\n'"$PORTS_DIR/cu.usbserial-1"* ]]
}

# One env per board: default_envs = rev3, rev4 is one image per board revision, and the rev-4 image
# on a rev-3 board overloads its LDO. Board targets refuse unless exactly one env is selected.
pio_two_revs() {
  fwproject 'fw:pio' "${1:-}"
  mkdir -p fw
  printf '[platformio]\ndefault_envs = rev3, rev4\n\n[env]\nframework = arduino\n[env:rev3]\nboard = b3\n[env:rev4]\nboard = b4\n[env:native]\nplatform = native\n' >fw/platformio.ini
  : >"$PORTS_DIR/cu.usbserial-1"
  stub_cmd script 'printf "%s\n" "$@" >"$STUB_LOG/script.argv"'
}

@test "pio board targets refuse when default_envs names several envs and say how to pick one" {
  pio_two_revs
  local t
  rm -f "$STUB_LOG/script.argv"
  for t in fw-flash 'fw-erase CONFIRM=erase' fw-monitor fw-debug 'fw-provision-device SERIAL=CD-1'; do
    rm -f "$STUB_LOG/pio.argv"
    # shellcheck disable=SC2086
    run make $t
    [ "$status" -ne 0 ] || { echo "$t did not refuse"; return 1; }
    [[ "$output" == *"${t%% *} talks to one board but fw/platformio.ini selects 2 envs (rev3 rev4)"* ]] || { echo "$t: $output"; return 1; }
    [[ "$output" == *"PIO_ENV=<env>"* && "$output" == *"fw_PIO_ENV in make/project.mk"* ]]
    [ ! -f "$STUB_LOG/pio.argv" ] || { echo "$t ran pio: $(argv pio)"; return 1; }
    [ ! -f "$STUB_LOG/script.argv" ] || { echo "$t ran the monitor"; return 1; }
  done
  # the root verb fans out to the same refusal
  run make flash
  [ "$status" -ne 0 ]
  [ ! -f "$STUB_LOG/pio.argv" ]
}

@test "pio build, check and clean still run every default env" {
  pio_two_revs
  run make fw-build
  [ "$status" -eq 0 ]
  [[ "$(argv pio)" == $'run\n-d\n'"$P/fw"$'\n--' ]]
  rm -f "$STUB_LOG/pio.argv"
  run make fw-clean
  [ "$status" -eq 0 ]
  [[ "$(argv pio)" != *$'\n-e\n'* ]]
}

@test "pio board targets run for the env PIO_ENV= or <part>_PIO_ENV picks" {
  pio_two_revs
  run make fw-flash PIO_ENV=rev3
  [ "$status" -eq 0 ]
  [[ "$(argv pio)" == *$'-e\nrev3\n-t\nupload\n--upload-port\n'"$PORTS_DIR/cu.usbserial-1"* ]]
  [[ "$(argv pio)" != *rev4* ]]
  rm -f "$STUB_LOG/pio.argv"
  run make fw-erase CONFIRM=erase PIO_ENV=rev4
  [ "$status" -eq 0 ]
  [[ "$(argv pio)" == $'run\n-d\n'"$P/fw"$'\n-e\nrev4\n-t\nerase\n--' ]]
  rm -f "$STUB_LOG/pio.argv"
  run make fw-monitor PIO_ENV=rev3
  [ "$status" -eq 0 ]
  [[ "$(cat "$STUB_LOG/script.argv")" == *$'pio\ndevice\nmonitor\n-d\n'"$P/fw"$'\n-e\nrev3\n-p\n'"$PORTS_DIR/cu.usbserial-1"* ]]
  rm -f "$STUB_LOG/pio.argv"
  run make fw-debug PIO_ENV=rev3
  [ "$status" -eq 0 ]
  [[ "$(argv pio)" == *$'debug\n-d\n'"$P/fw"$'\n-e\nrev3\n'* ]]
  # erase still needs CONFIRM before anything else
  rm -f "$STUB_LOG/pio.argv"
  run make fw-erase PIO_ENV=rev3
  [ "$status" -ne 0 ]
  [ ! -f "$STUB_LOG/pio.argv" ]
  # project.mk setting
  echo 'fw_PIO_ENV := rev4' >>make/project.mk
  rm -f "$STUB_LOG/pio.argv"
  run make fw-flash
  [ "$status" -eq 0 ]
  [[ "$(argv pio)" == *$'-e\nrev4\n-t\nupload'* ]]
  # several envs in PIO_ENV are refused too
  rm -f "$STUB_LOG/pio.argv"
  run make fw-flash 'PIO_ENV=rev3,rev4'
  [ "$status" -ne 0 ]
  [[ "$output" == *"names several envs"* ]]
  [ ! -f "$STUB_LOG/pio.argv" ]
}

@test "pio provision-device runs for one env and hands it to the hook; without a hook it fails and flashes nothing" {
  pio_two_revs
  run make fw-provision-device SERIAL=CD-1 PIO_ENV=rev3
  [ "$status" -ne 0 ]
  [[ "$output" == *"fw_PROVISION is not set"* ]]
  [ ! -f "$STUB_LOG/pio.argv" ]
  echo 'fw_PROVISION = echo "$$SERIAL $$PIO_ENV" > $(CURDIR)/prov.out' >>make/project.mk
  run make fw-provision-device SERIAL=CD-2 PIO_ENV=rev4
  [ "$status" -eq 0 ]
  [ "$(cat prov.out)" = "CD-2 rev4" ]
}

@test "pio board targets take the only env: one default_envs, or one [env:*] without default_envs" {
  fwproject 'fw:pio'
  mkdir -p fw
  : >"$PORTS_DIR/cu.usbserial-1"
  # default_envs with continuation lines, comments and one name
  printf '[platformio]\nsrc_dir = src ; comment\ndefault_envs =\n    rev4 ; the new board\n# rev3\nlib_dir = lib\n[env:rev3]\n[env:rev4]\n' >fw/platformio.ini
  run make fw-flash
  [ "$status" -eq 0 ]
  [[ "$output" == *"fw-flash: env rev4 (the only one in fw/platformio.ini)"* ]]
  [[ "$(argv pio)" == *$'-e\nrev4\n-t\nupload'* ]]
  # continuation lines that add a second env: refused
  printf '[platformio]\ndefault_envs =\n    rev3,\n    rev4\n[env:rev3]\n[env:rev4]\n' >fw/platformio.ini
  rm -f "$STUB_LOG/pio.argv"
  run make fw-flash
  [ "$status" -ne 0 ]
  [[ "$output" == *"selects 2 envs (rev3 rev4)"* ]]
  [ ! -f "$STUB_LOG/pio.argv" ]
  # no default_envs: the [env:*] sections count ([env] is not one)
  printf '[env]\nframework = arduino\n[env:only]\nboard = x\n' >fw/platformio.ini
  run make fw-flash
  [ "$status" -eq 0 ]
  [[ "$(argv pio)" == *$'-e\nonly\n-t\nupload'* ]]
  printf '[env:a]\n[env:native]\n' >fw/platformio.ini
  rm -f "$STUB_LOG/pio.argv"
  run make fw-flash
  [ "$status" -ne 0 ]
  [[ "$output" == *"selects 2 envs (a native)"* ]]
  [ ! -f "$STUB_LOG/pio.argv" ]
  # PLATFORMIO_DEFAULT_ENVS overrides default_envs, as it does for pio
  printf '[platformio]\ndefault_envs = a\n[env:a]\n[env:b]\n' >fw/platformio.ini
  run env PLATFORMIO_DEFAULT_ENVS=a,b make fw-flash
  [ "$status" -ne 0 ]
  [[ "$output" == *"PLATFORMIO_DEFAULT_ENVS selects 2 envs (a b)"* ]]
  # no platformio.ini and no env: refused
  rm -f fw/platformio.ini "$STUB_LOG/pio.argv"
  run make fw-flash
  [ "$status" -ne 0 ]
  [ ! -f "$STUB_LOG/pio.argv" ]
}

@test "pio: every board target resolves its one env on the line of its action" {
  local mk="$STD_TEMPLATES/kinds/pio.mk" h
  for h in pio_flash pio_monitor pio_debug pio_provision pio_board_run; do
    grep -qE "^$h = .*pio_one_env" "$mk" || { echo "$h does not start with pio_one_env"; return 1; }
  done
  grep -qF '@$$(call std_confirm,erase) && { $$(call pio_board_run,$(1),$(2),$(1)-erase,-t erase); }' "$mk"
  grep -qF '@$$(call pio_provision,$(1),$(2))' "$mk"
  # no board target is left on the all-envs pio_e
  ! grep -E '^pio_(flash|monitor|debug|provision|board_run) ' "$mk" | grep -qF 'call pio_e,'
}

# --- arm-gcc ------------------------------------------------------------------------------------

@test "arm-gcc builds through the part Makefile and flashes the bin with dfu-util" {
  fwproject 'iface:arm-gcc' 'iface_DFU_ID := 1209:da42,0483:df11'
  mkdir -p iface/build
  printf '.PHONY: build\nbuild:\n\t@echo "BUILT with $(PREFIX)" > build.out\n\t@touch build/iface.elf\n' >iface/Makefile
  run make iface-flash PROBE=dfu
  [ "$status" -eq 0 ]
  [ "$(cat iface/build.out)" = "BUILT with arm-none-eabi-" ]
  [[ "$(argv dfu-util)" == *$'-d\n1209:da42,0483:df11\n-a\n0\n-s\n0x08000000:leave\n-D\n'"$P/iface/build/iface.bin"* ]]
}

@test "arm-gcc erase refuses without CONFIRM and dfu has no erase" {
  fwproject 'iface:arm-gcc' 'iface_PROBE := dfu'
  run make iface-erase
  [ "$status" -ne 0 ]
  run make iface-erase CONFIRM=erase
  [ "$status" -ne 0 ]
  [[ "$output" == *"no erase"* ]]
  run make iface-erase CONFIRM=erase PROBE=stlink
  [ "$status" -eq 0 ]
  [[ "$(argv st-flash)" == *"erase"* ]]
}

# --- circuitpython ------------------------------------------------------------------------------

@test "circuitpython builds in Docker for the board and flash-files copies src to the volume" {
  fwproject 'cpy:circuitpython' "cpy_BOARD := pianni_orphea
cpy_VOLUME := $BATS_TEST_TMPDIR/CIRCUITPY"
  mkdir -p cpy/src cpy/boards/pianni_orphea cpy/build
  echo 'print(1)' >cpy/src/code.py
  : >cpy/build/firmware.bin
  run make cpy-build
  [ "$status" -eq 0 ]
  a="$(argv docker)"
  [[ "$a" == *$'run\n--rm\n-v\n'"$P/cpy/build:/out"* ]]
  [[ "$a" == *"$P/cpy/boards/pianni_orphea:/circuitpython/ports/espressif/boards/pianni_orphea"* ]]
  [[ "$a" == *"BOARD=pianni_orphea"* ]]
  # the image's own user can write build/ on Linux (v35): the folder is open to everyone
  [[ "$(stat -f %Lp cpy/build 2>/dev/null || stat -c %a cpy/build)" == 777 ]]
  run make cpy-flash-files
  [ "$status" -ne 0 ]
  [[ "$output" == *"not mounted"* ]]
  mkdir -p "$BATS_TEST_TMPDIR/CIRCUITPY"
  run make cpy-flash-files
  [ "$status" -eq 0 ]
  [ "$(cat "$BATS_TEST_TMPDIR/CIRCUITPY/code.py")" = 'print(1)' ]
}

@test "the root deploy verb never runs the circuitpython copy" {
  fwproject 'cpy:circuitpython' "cpy_BOARD := x
cpy_VOLUME := $BATS_TEST_TMPDIR/CIRCUITPY"
  run make -pn 2>/dev/null
  [[ "$output" != *"STD_VERB_deploy := cpy-flash-files"* ]]
  [[ "$output" != *"STD_VERB_deploy = cpy-flash-files"* ]]
}

# --- setup on demand (std_ready) ---------------------------------------------------------------

@test "zephyr: a part whose NCS workspace is not set up runs setup before check, once; the image toolchain counts as ready" {
  zephyr_proj
  zephyr_image
  zephyr_stub_git
  for t in dtc gperf; do stub_recorder "$t"; done
  ncs="$STD_TOOLCHAINS/ncs-v3.2.1"
  rm -rf "$ncs/.std-updated" "$ncs/.venv"
  run env -u ZEPHYR_SDK_INSTALL_DIR make firmware-check
  [ "$status" -eq 0 ]
  [[ "$output" == *"> firmware: not set up yet, running make firmware-setup first"* ]]
  [[ "$(argv west)" == *$'update\n--narrow\n-o=--depth=1'*$'build\n'* ]]
  [ -f "$ncs/.std-updated" ]
  rm -f "$STUB_LOG/west.argv" "$STUB_LOG/git.argv"
  run env -u ZEPHYR_SDK_INSTALL_DIR make firmware-build
  [ "$status" -eq 0 ]
  [[ "$output" != *"not set up yet"* ]]
  [[ "$(argv west)" == *$'build\n'* ]]
  [[ "$(argv west)" != *$'update\n'* ]]
  [ ! -f "$STUB_LOG/git.argv" ]
  # setup, doctor, clean and version are never chained, and erase (a probe, CONFIRM) is not either
  rm -f "$ncs/.std-updated"
  for t in doctor clean version erase; do
    run env -u ZEPHYR_SDK_INSTALL_DIR make "firmware-$t"
    [[ "$output" != *"not set up yet"* ]]
  done
  [ ! -f "$STUB_LOG/git.argv" ]
}

@test "zephyr outside the image is ready only with the venv's west, its requirements and the pinned SDK" {
  zephyr_proj
  ncs="$STD_TOOLCHAINS/ncs-v3.2.1"
  rm -rf "$ncs/.venv"
  echo "firmware_TOOLCHAIN_ENV := $BATS_TEST_TMPDIR/no-image/toolchain-env.sh" >>make/project.mk
  # make -n prints the ready recipe too: count only the message it prints when it sets up
  ready() { make -n firmware-size 2>&1 | grep -c '^> firmware: not set up yet' || true; }
  mkdir -p "$ncs/.venv/bin"
  : >"$ncs/.std-updated"
  [ "$(ready)" -eq 1 ]
  cp "$STUBS/west" "$ncs/.venv/bin/west"
  [ "$(ready)" -eq 0 ]
  cp "$STUBS/west" "$ncs/.venv/bin/pip"
  [ "$(ready)" -eq 1 ]
  : >"$ncs/.venv/.std-requirements"
  [ "$(ready)" -eq 0 ]
  rmdir "$STD_TOOLCHAINS/zephyr-sdk-0.17.4"
  [ "$(ready)" -eq 1 ]
  ZEPHYR_SDK_INSTALL_DIR="$STD_TOOLCHAINS" run make -n firmware-size
  [[ "$output" != *"> firmware: not set up yet"* ]]
}

@test "pio: a fresh part installs its packages before build, once, and again after platformio.ini changes" {
  fwproject 'fw:pio' 'fw_PIO_ENV := esp32dev'
  rm -rf fw/.pio
  mkdir -p fw
  printf '[env:esp32dev]\nboard = esp32dev\n' >fw/platformio.ini
  run make fw-build
  [ "$status" -eq 0 ]
  [[ "$output" == *"> fw: not set up yet, running make fw-setup first"* ]]
  [[ "$(argv pio)" == $'pkg\ninstall\n-d\n'"$P/fw"$'\n-e\nesp32dev\n--\nrun\n'* ]]
  [ -f fw/.pio/.std-setup ]
  rm -f "$STUB_LOG/pio.argv"
  run make fw-check
  [ "$status" -eq 0 ]
  [[ "$output" != *"not set up yet"* ]]
  [[ "$(argv pio)" != *$'pkg\n'* ]]
  touch -t 200001010000 fw/.pio/.std-setup
  rm -f "$STUB_LOG/pio.argv"
  run make fw-size
  [ "$status" -eq 0 ]
  [[ "$(argv pio)" == $'pkg\ninstall\n'* ]]
  # never chained: setup, doctor, clean, distclean, version
  touch -t 200001010000 fw/.pio/.std-setup
  for t in doctor clean distclean version; do
    rm -f "$STUB_LOG/pio.argv"
    run make "fw-$t"
    [[ "$output" != *"not set up yet"* ]]
    [[ "$(argv pio)" != *$'pkg\n'* ]]
  done
  rm -f "$STUB_LOG/pio.argv"
  run make fw-setup
  [ "$status" -eq 0 ]
  [[ "$output" != *"not set up yet"* ]]
  [ "$(grep -c '^pkg$' "$STUB_LOG/pio.argv")" -eq 1 ]
}

@test "arm-gcc, whose setup only checks the cross compiler, chains no setup" {
  fwproject 'mcu:arm-gcc'
  mkdir -p mcu
  run make -n mcu-build
  [[ "$output" != *"not set up yet"* ]]
  [[ "$output" != *"mcu-setup"* ]]
}

@test "a zephyr part not started yet (no CMakeLists.txt): setup, check and build skip with exit 0 and run no west; flash and release refuse" {
  FW_EMPTY=1 zephyr_proj
  [ ! -e firmware/CMakeLists.txt ]
  # not set up either: a started part would run setup first (std_ready), this one does not
  rm -f "$STD_TOOLCHAINS/ncs-v3.2.1/.std-updated"
  for v in setup check build; do
    run make "firmware-$v"
    [ "$status" -eq 0 ]
    [[ "$output" == *"> firmware: not started yet (no CMakeLists.txt in firmware): $v skipped"* ]]
    [[ "$output" != *"not set up yet"* ]]
  done
  [ ! -f "$STUB_LOG/west.argv" ]
  run make firmware-doctor
  [[ "$output" == *"warn"*"firmware: not started yet (no CMakeLists.txt in firmware)"* ]]
  run make firmware-flash
  [ "$status" -ne 0 ]
  [[ "$output" == *"firmware: not started yet (no CMakeLists.txt in firmware): nothing to flash"* ]]
  run make firmware-release CHANNEL=ota ENV=staging
  [ "$status" -ne 0 ]
  [[ "$output" == *"nothing to release"* ]]
  run make firmware-release-assets
  [ "$status" -ne 0 ]
  [[ "$output" == *"firmware: not started yet (no CMakeLists.txt in firmware): nothing to release"* ]]
  [ ! -f "$STUB_LOG/west.argv" ] && [ ! -f "$STUB_LOG/npx.argv" ] && [ ! -d firmware/release ]
}

@test "the other firmware kinds skip check, test and build of a part not started yet and refuse its flash" {
  FW_EMPTY=1 fwproject 'esp:espidf fw:pio iface:arm-gcc cpy:circuitpython' 'cpy_BOARD := adafruit_feather_esp32s3'
  rm -f "$P/fw/platformio.ini"
  for p in esp:CMakeLists.txt fw:platformio.ini "iface:CMakeLists.txt or Makefile" cpy:src; do
    part="${p%%:*}" what="${p#*:}"
    for v in check build; do
      run make "$part-$v"
      [ "$status" -eq 0 ]
      [[ "$output" == *"> $part: not started yet (no $what in $part): $v skipped"* ]]
    done
    run make "$part-flash" NOBUILD=1
    [ "$status" -ne 0 ]
    [[ "$output" == *"$part: not started yet (no $what in $part): nothing to flash"* ]]
  done
  run make fw-test
  [ "$status" -eq 0 ]
  [[ "$output" == *"> fw: not started yet (no platformio.ini in fw): test skipped"* ]]
  for t in idf.py pio cmake arm-none-eabi-gcc docker; do [ ! -f "$STUB_LOG/$t.argv" ] || { echo "$t ran"; false; }; done
}

# --- zephyr: upstream Zephyr, Simplicity Commander, energy profiling --------------------------

@test "zephyr upstream: <part>_ZEPHYR sets up west init -m zephyr --mr <ver> in toolchains/zephyr-<ver> with only zephyr's requirements" {
  zephyr_proj
  echo 'firmware_ZEPHYR := v4.3.0' >>make/project.mk
  echo "firmware_TOOLCHAIN_ENV := $BATS_TEST_TMPDIR/no-image/toolchain-env.sh" >>make/project.mk
  zephyr_stub_git
  for t in dtc gperf; do stub_recorder "$t"; done
  stub_recorder pip
  stub_cmd python3 'printf "%s\n" "$@" >>"$STUB_LOG/python3.argv"; mkdir -p "$3/bin"; cp "$STUBS/west" "$STUBS/pip" "$3/bin/"'
  ws="$STD_TOOLCHAINS/zephyr-v4.3.0"
  run env -u ZEPHYR_SDK_INSTALL_DIR make firmware-setup
  [ "$status" -eq 0 ]
  [[ "$(argv west)" == *$'init\n-m\nhttps://github.com/zephyrproject-rtos/zephyr\n--mr\nv4.3.0\n'"$ws"$'\n'* ]]
  [[ "$(argv west)" == *$'update\n--narrow\n-o=--depth=1'* ]]
  [[ "$(argv west)" != *$'init\n-l'* ]]
  [ ! -f "$STUB_LOG/git.argv" ]
  [[ "$(argv pip)" == *"$ws/zephyr/scripts/requirements.txt"* ]]
  [[ "$(argv pip)" != *"nrf/scripts"* ]]
  [ -f "$ws/.std-updated" ]
  [ ! -e "$STD_TOOLCHAINS/ncs-v3.2.1/.west" ]
  [[ "$output" == *"firmware: Zephyr v4.3.0 in $ws"* ]]
}

@test "zephyr upstream: build, doctor and help use the Zephyr workspace; NCS and ZEPHYR together are refused" {
  zephyr_proj
  echo 'firmware_ZEPHYR := v4.3.0' >>make/project.mk
  ws="$STD_TOOLCHAINS/zephyr-v4.3.0"
  # the workspace set up (std_ready), so nothing here runs a real setup
  mkdir -p "$ws/zephyr" "$ws/.venv/bin"
  : >"$ws/zephyr/zephyr-env.sh"
  : >"$ws/.std-updated"
  cp "$STUBS/west" "$ws/.venv/bin/west"
  rm -f "$STUB_LOG/west.argv"
  run make firmware-build
  [ "$status" -eq 0 ]
  [[ "$output" != *"not set up yet"* ]]
  [[ "$(argv west)" == *$'build\n--pristine\nauto'* ]]
  run make firmware-doctor
  [[ "$output" == *"firmware: zephyr, Zephyr v4.3.0, Zephyr SDK 0.17.4"* ]]
  [[ "$output" == *"Zephyr $ws"* ]]
  run make help
  [[ "$output" == *"Install Zephyr v4.3.0 and Zephyr SDK"* ]]
  echo 'firmware_NCS := v3.2.1' >>make/project.mk
  run make firmware-build
  [ "$status" -ne 0 ]
  [[ "$output" == *"set firmware_ZEPHYR (upstream Zephyr) or firmware_NCS (nRF Connect SDK) in make/project.mk, not both"* ]]
}

@test "zephyr upstream: update lists Zephyr tags and pins TO= into <part>_ZEPHYR" {
  zephyr_proj
  echo 'firmware_ZEPHYR := v4.2.0' >>make/project.mk
  stub_cmd git 'printf "%s\n" "$@" >>"$STUB_LOG/git.argv"; [ "$1" = ls-remote ] && printf "x\trefs/tags/v4.3.0\nx\trefs/tags/v4.2.0\nx\trefs/tags/v4.3.0-rc1\n"; exit 0'
  run make firmware-update
  [ "$status" -eq 0 ]
  [[ "$(argv git)" == *"https://github.com/zephyrproject-rtos/zephyr"* ]]
  [[ "$output" == *"v4.3.0"* ]]
  [[ "$output" != *"rc1"* ]]
  # the v4.3.0 workspace already there, so the setup that follows the pin fetches nothing
  ws="$STD_TOOLCHAINS/zephyr-v4.3.0"
  mkdir -p "$ws/.west" "$ws/.venv/bin"
  : >"$ws/.std-updated"
  cp "$STUBS/west" "$ws/.venv/bin/west"
  for t in dtc gperf; do stub_recorder "$t"; done
  run env -u ZEPHYR_SDK_INSTALL_DIR make firmware-update TO=v4.3.0 firmware_TOOLCHAIN_ENV=/nonexistent/toolchain-env.sh
  [ "$status" -eq 0 ]
  [[ "$output" == *"firmware: Zephyr v4.3.0 in $ws"* ]]
  grep -q '^firmware_ZEPHYR = v4.3.0' make/project.mk || grep -q '^firmware_ZEPHYR := v4.3.0' make/project.mk
  ! grep -q '^firmware_NCS' make/project.mk
}

@test "zephyr PROBE=commander flashes through west's silabs_commander runner and erases with commander" {
  zephyr_proj
  zephyr_built
  stub_recorder commander
  run make firmware-flash PROBE=commander NOBUILD=1
  [ "$status" -eq 0 ]
  [[ "$(argv west)" == *$'flash\n--skip-rebuild\n-d\n'"$B"$'\n-r\nsilabs_commander'* ]]
  run make firmware-erase PROBE=commander CONFIRM=erase firmware_DEVICE=SiWG917M111MGTBA
  [ "$status" -eq 0 ]
  [[ "$(argv commander)" == $'device\nmasserase\n--device\nSiWG917M111MGTBA'* ]]
}

@test "zephyr power: a clear install hint when the profiler's python package is missing" {
  zephyr_proj
  stub_cmd python3 'exit 1'
  run make firmware-power
  [ "$status" -ne 0 ]
  [[ "$output" == *"ppk2-api is not installed for python3: python3 -m pip install ppk2-api"* ]]
  run make firmware-power POWER=joulescope
  [ "$status" -ne 0 ]
  [[ "$output" == *"joulescope is not installed for python3: python3 -m pip install joulescope"* ]]
  run make firmware-power POWER=otii
  [ "$status" -ne 0 ]
  [[ "$output" == *"POWER=otii: zephyr measures with ppk2 or joulescope"* ]]
}

@test "zephyr power with a PPK2: the capture script gets its settings, then the summary of build/power.csv" {
  zephyr_proj
  # a python that "has" ppk2-api: the capture writes the CSV it is told to, with the settings it got
  stub_cmd python3 'if [ "$2" = "import ppk2_api" ]; then exit 0; fi
printf "%s\n" "$STD_PW_SECONDS $STD_PW_MV $STD_PW_MODE $STD_PW_PORT" >"$STUB_LOG/pw.env"
case "$2" in *PPK2_API*) ;; *) exit 3;; esac
printf "time_s,current_mA,voltage_V\n0.01,1.5,3.3\n0.02,0.5,3.3\n" >"$STD_PW_CSV"'
  run make firmware-power DURATION=3 PORT=/dev/cu.usbmodemPPK
  [ "$status" -eq 0 ]
  [ "$(cat "$STUB_LOG/pw.env")" = "3 3300 source /dev/cu.usbmodemPPK" ]
  [[ "$output" == *"avg       1.0000 mA"* ]]
  [[ "$output" == *"max       1.5000 mA"* ]]
  [ -f firmware/build/power.txt ]
}

# --- per-environment defines (1.8) -----------------------------------------------------------------
# <part>_ENV_DEFINES_<env> in make/project.mk: the build for ENV gets them as C defines, quoting intact; the build
# records them in <build dir>/std-env, so a build for other defines is made again and a NOBUILD flash or release of
# one refuses.

ENV_STAGING='CLOUD_URL="wss://api-staging.example.com/d/ws" LOG_LEVEL=3 GREETING="hello world" MSG="it'"'"'s ok" DEBUG_UI'
ENV_PRODUCTION='CLOUD_URL="wss://api.example.com/d/ws" LOG_LEVEL=1'

# split WORDS the way a shell, shlex and CMake's UNIX_COMMAND do, one word per line
shell_split() { eval "set -- $1"; printf '%s\n' "$@"; }

# the defines every quoting test expects for ENV_STAGING, one per line
staging_defines() {
  printf '%s\n' '-DCLOUD_URL="wss://api-staging.example.com/d/ws"' '-DLOG_LEVEL=3' '-DGREETING="hello world"' \
    "-DMSG=\"it's ok\"" '-DDEBUG_UI'
}

envdef_zephyr() {
  fwproject 'firmware:zephyr' "firmware_BOARD := nrf9151dk/nrf9151/ns
firmware_CHIP := nRF9151_xxAA
firmware_ENV_DEFINES_staging := $ENV_STAGING
firmware_ENV_DEFINES_production := $ENV_PRODUCTION"
  mkdir -p firmware
  printf 'VERSION_MAJOR = 1\nVERSION_MINOR = 4\nPATCHLEVEL = 2\n' >firmware/VERSION
  B="$P/firmware/build/nrf9151dk_nrf9151_ns"
}

@test "1.8 zephyr: build ENV=staging passes its defines as the app image's EXTRA_CPPFLAGS, quoting intact" {
  envdef_zephyr
  run make firmware-build ENV=staging
  [ "$status" -eq 0 ]
  [[ "$output" == *"defines for ENV=staging"* ]] || false
  # one west argument, for the app image only (sysbuild): <APP>_EXTRA_CPPFLAGS
  line="$(argv west | grep '^-Dfirmware_EXTRA_CPPFLAGS=')"
  [ "$line" = "-Dfirmware_EXTRA_CPPFLAGS='-DCLOUD_URL=\"wss://api-staging.example.com/d/ws\"' '-DLOG_LEVEL=3' '-DGREETING=\"hello world\"' '-DMSG=\"it'\\''s ok\"' '-DDEBUG_UI'" ]
  # Zephyr splits it as a UNIX_COMMAND list: each define comes out whole
  [ "$(shell_split "${line#*=}")" = "$(staging_defines)" ]
  if argv west | grep -q '^-DEXTRA_CPPFLAGS='; then false; fi
  [ "$(head -n 1 "$B/std-env")" = "env=staging" ]
  [ "$(sed -n 2p "$B/std-env")" = 'CLOUD_URL="wss://api-staging.example.com/d/ws"' ]
}

@test "1.8 zephyr: without sysbuild the defines are EXTRA_CPPFLAGS, the check build gets them too" {
  envdef_zephyr
  printf 'firmware_SYSBUILD := 0\n' >>make/project.mk
  run make firmware-check ENV=production
  [ "$status" -eq 0 ]
  argv west | grep -qxF -- "-DEXTRA_CPPFLAGS='-DCLOUD_URL=\"wss://api.example.com/d/ws\"' '-DLOG_LEVEL=1'"
  [ "$(head -n 1 "$P/firmware/build/check-nrf9151dk_nrf9151_ns/std-env")" = "env=production" ]
}

@test "1.8: no ENV_DEFINES for ENV defines nothing (the code's defaults), in every firmware kind; 1.12: an empty set clears a cached one" {
  envdef_zephyr
  run make firmware-build
  [ "$status" -eq 0 ]
  # 1.12: the empty set goes to the build, so a CMake cache that kept another ENV's defines loses them
  [ "$(argv west | grep -c 'EXTRA_CPPFLAGS')" = 1 ]
  argv west | grep -qx -- '-Dfirmware_EXTRA_CPPFLAGS='
  [[ "$output" != *"defines for ENV"* ]] || false
  [ "$(cat "$B/std-env")" = "env=local" ]

  fwproject 'esp:espidf' 'esp_ENV_DEFINES_production := N=1'
  run make esp-build
  [ "$status" -eq 0 ]
  # a CMakeLists.txt that does not apply STD_ENV_DEFINES gets none (CMake would warn of an unused variable)
  if argv idf.py | grep -q 'STD_ENV_DEFINES'; then false; fi

  fwproject 'fw:pio' 'fw_PIO_ENV := esp32dev
fw_ENV_DEFINES_staging := N=1'
  printf '[env:esp32dev]\nboard = esp32dev\n' >fw/platformio.ini
  stub_cmd pio 'printf "%s\n" "${PLATFORMIO_BUILD_FLAGS-unset}" >>"$STUB_LOG/pio.flags"'
  run make fw-build
  [ "$status" -eq 0 ]
  [ "$(cat "$STUB_LOG/pio.flags")" = unset ]
}

@test "1.8 zephyr: a build for other defines is made again from scratch; the same defines keep it" {
  envdef_zephyr
  run make firmware-build ENV=staging
  [ "$status" -eq 0 ]
  : >"$B/marker"
  run make firmware-build ENV=staging
  [ "$status" -eq 0 ]
  [ -f "$B/marker" ]
  run make firmware-build ENV=production
  [ "$status" -eq 0 ]
  [[ "$output" == *"was made for ENV=staging, ENV=production has other defines: building it again from scratch"* ]] || false
  [ ! -e "$B/marker" ]
  [ "$(head -n 1 "$B/std-env")" = "env=production" ]
}

@test "1.8 zephyr: release and flash with NOBUILD=1 refuse a build made for another ENV's defines" {
  envdef_zephyr
  run make firmware-build ENV=staging
  [ "$status" -eq 0 ]
  echo zip >"$B/dfu_application.zip"
  echo hex >"$B/merged.hex"
  fw_stamp "$B" merged.hex dfu_application.zip
  run make firmware-release CHANNEL=ota ENV=production CONFIRM=production NOBUILD=1
  [ "$status" -ne 0 ]
  [[ "$output" == *"was made for ENV=staging, and firmware_ENV_DEFINES_production differs: build it again with ENV=production"* ]] || false
  [ ! -f "$STUB_LOG/npx.argv" ]
  run make firmware-flash ENV=production NOBUILD=1
  [ "$status" -ne 0 ]
  [ ! -f "$STUB_LOG/probe-rs.argv" ]
  # the ENV it was built for goes through
  run make firmware-release CHANNEL=ota ENV=staging NOBUILD=1
  [ "$status" -eq 0 ]
  [[ "$(argv npx)" == *"demo/firmware/staging/1.4.2/dfu_application.zip"* ]] || false
  run make firmware-flash ENV=staging NOBUILD=1
  [ "$status" -eq 0 ]
  [[ "$(argv probe-rs)" == *"$B/merged.hex"* ]] || false
}

@test "1.8 zephyr: release without NOBUILD builds for its ENV first, so it ships that ENV's defines" {
  envdef_zephyr
  run make firmware-build ENV=staging
  [ "$status" -eq 0 ]
  # the stub west makes no image: put one where the rebuild for production leaves it
  stub_cmd west 'printf "%s\n" "$@" >>"$STUB_LOG/west.argv"; d=; p=; for a in "$@"; do [ "$p" = -d ] && d="$a"; p="$a"; done; [ -z "$d" ] || { mkdir -p "$d"; echo zip >"$d/dfu_application.zip"; }'
  run make firmware-release CHANNEL=ota ENV=production CONFIRM=production
  [ "$status" -eq 0 ]
  [ "$(head -n 1 "$B/std-env")" = "env=production" ]
  argv west | grep -qxF -- "-Dfirmware_EXTRA_CPPFLAGS='-DCLOUD_URL=\"wss://api.example.com/d/ws\"' '-DLOG_LEVEL=1'"
  [[ "$(argv npx)" == *"demo/firmware/production/1.4.2/dfu_application.zip"* ]] || false
}

@test "1.8: a build from before 1.8 (no stamp) counts as one without defines; 1.12: without a record of its images it is not released" {
  envdef_zephyr
  zephyr_built
  rm -f "$B/std-env" "$B/std-env.sha256"
  run make firmware-release CHANNEL=ota ENV=staging NOBUILD=1
  [ "$status" -ne 0 ]
  [[ "$output" == *"was made for ENV=unknown"* ]] || false
  printf 'firmware_ENV_DEFINES_staging :=\n' >>make/project.mk
  run make firmware-release CHANNEL=ota ENV=staging NOBUILD=1
  [ "$status" -ne 0 ]
  [[ "$output" == *"has no record of its images (std-env.sha256; a build from before 1.12"* ]] || false
  [ ! -f "$STUB_LOG/npx.argv" ]
  # 1.20: the stamp's ENV must be the one released
  fw_stamp "$B" dfu_application.zip
  run make firmware-release CHANNEL=ota ENV=staging NOBUILD=1
  [ "$status" -ne 0 ]
  [[ "$output" == *"was made for ENV=local, not ENV=staging"* ]] || false
  rm -f "$B/std-env"
  FW_ENV=staging fw_stamp "$B" dfu_application.zip
  run make firmware-release CHANNEL=ota ENV=staging NOBUILD=1
  [ "$status" -eq 0 ]
}

@test "1.20: NOBUILD release, flash and std_fw_image_check refuse a build stamped for another ENV, even with the same (no) defines" {
  zephyr_proj
  # a local build: no defines, like production's (the shape of a debug build shipped as production)
  zephyr_built
  cat >make/local.mk <<'EOF'
.PHONY: firmware-ota
firmware-ota:
	@$(STD_FW_SH) $(call std_fw_image_check,firmware,$(firmware_BUILD),$(firmware_BUILD)/dfu_application.zip) echo "$(ENV) $$image_sha" >>"$$STUB_LOG/ota.log"
EOF
  run make firmware-release CHANNEL=ota ENV=production CONFIRM=production NOBUILD=1
  [ "$status" -ne 0 ]
  [[ "$output" == *"the build in $B was made for ENV=local, not ENV=production: build it again with ENV=production (without NOBUILD=1)"* ]] || false
  run make firmware-release CHANNEL=ota ENV=staging NOBUILD=1
  [ "$status" -ne 0 ]
  [[ "$output" == *"was made for ENV=local, not ENV=staging"* ]] || false
  [ ! -f "$STUB_LOG/npx.argv" ]
  [ ! -f "$STUB_LOG/secrets.calls" ]
  run make firmware-ota ENV=production NOBUILD=1
  [ "$status" -ne 0 ]
  [[ "$output" == *"was made for ENV=local, not ENV=production"* ]] || false
  [ ! -f "$STUB_LOG/ota.log" ]
  run make firmware-flash ENV=production NOBUILD=1
  [ "$status" -ne 0 ]
  [ ! -f "$STUB_LOG/probe-rs.argv" ]
  # flashing the local build with ENV=local (the default) still works
  run make firmware-flash NOBUILD=1
  [ "$status" -eq 0 ]
  [[ "$(argv probe-rs)" == *"$B/merged.hex"* ]] || false
  rm -f "$STUB_LOG/probe-rs.argv"
  run make firmware-flash ENV=local NOBUILD=1
  [ "$status" -eq 0 ]
  [[ "$(argv probe-rs)" == *"$B/merged.hex"* ]] || false
  # a production build goes to production
  rm -f "$B/std-env"
  FW_ENV=production fw_stamp "$B" merged.hex dfu_application.zip
  run make firmware-release CHANNEL=ota ENV=production CONFIRM=production NOBUILD=1
  [ "$status" -eq 0 ]
  [[ "$(argv npx)" == *"demo/firmware/production/1.4.2/dfu_application.zip"* ]] || false
  run make firmware-ota ENV=production NOBUILD=1
  [ "$status" -eq 0 ]
  [ "$(cat "$STUB_LOG/ota.log")" = "production $(shasum -a 256 "$B/dfu_application.zip" | cut -d' ' -f1)" ]
}

@test "1.20 zephyr: a build for another ENV is made again from scratch, even with the same (no) defines" {
  zephyr_proj
  B="$P/firmware/build/nrf9151dk_nrf9151_ns"
  run make firmware-build
  [ "$status" -eq 0 ]
  [ "$(head -n 1 "$B/std-env")" = env=local ]
  : >"$B/marker"
  run make firmware-build
  [ "$status" -eq 0 ]
  [ -f "$B/marker" ]
  run make firmware-build ENV=production
  [ "$status" -eq 0 ]
  [[ "$output" == *"the build in $B was made for ENV=local, not ENV=production: building it again from scratch"* ]] || false
  [ ! -e "$B/marker" ]
  [ "$(head -n 1 "$B/std-env")" = env=production ]
}

@test "1.8: a malformed ENV_DEFINES setting stops the build" {
  envdef_zephyr
  printf 'firmware_ENV_DEFINES_local := URL="wss://x\n' >>make/project.mk
  run make firmware-build
  [ "$status" -ne 0 ]
  [[ "$output" == *"firmware_ENV_DEFINES_local: a double quote is not closed"* ]] || false
  printf 'firmware_ENV_DEFINES_local := 1BAD=2 -DX=1\n' >>make/project.mk
  run make firmware-build
  [ "$status" -ne 0 ]
  [[ "$output" == *"not NAME or NAME=value: 1BAD=2 -DX=1"* ]] || false
  [ ! -f "$STUB_LOG/west.argv" ]
}

@test "1.8 espidf: the defines go to idf.py as the CMake list STD_ENV_DEFINES; the build needs the CMakeLists block" {
  esp_proj "esp_ENV_DEFINES_staging := $ENV_STAGING"
  run make esp-build ENV=staging
  [ "$status" -ne 0 ]
  [[ "$output" == *"esp/CMakeLists.txt does not apply STD_ENV_DEFINES"* ]] || false
  [ ! -f "$STUB_LOG/idf.py.argv" ]
  cat >esp/CMakeLists.txt <<'EOF'
cmake_minimum_required(VERSION 3.16)
include($ENV{IDF_PATH}/tools/cmake/project.cmake)
foreach(std_define IN LISTS STD_ENV_DEFINES)
  idf_build_set_property(COMPILE_DEFINITIONS "${std_define}" APPEND)
endforeach()
project(esp)
EOF
  run make esp-build ENV=staging
  [ "$status" -eq 0 ]
  [[ "$(argv idf.py)" == *$'\n-D\nSTD_ENV_DEFINES=CLOUD_URL="wss://api-staging.example.com/d/ws";LOG_LEVEL=3;GREETING="hello world";MSG="it\'s ok";DEBUG_UI\nbuild\n'* ]] || false
  [ "$(head -n 1 esp/build/esp32c6/std-env)" = "env=staging" ]
  # a flash of it for another ENV refuses without building
  : >"$PORTS_DIR/cu.usbmodem1"
  run make esp-flash ENV=production NOBUILD=1
  [ "$status" -ne 0 ]
  [[ "$output" == *"was made for ENV=staging"* ]] || false
  [[ "$(argv idf.py)" != *$'\nflash'* ]] || false
  # a value with ; cannot be a CMake list item
  printf 'esp_ENV_DEFINES_local := A="x;y"\n' >>make/project.mk
  run make esp-build
  [ "$status" -ne 0 ]
  [[ "$output" == *"cannot hold a ;"* ]] || false
}

@test "1.8 pio: every pio command gets the defines in PLATFORMIO_BUILD_FLAGS, split like shlex; release checks the stamp" {
  fwproject 'fw:pio' "fw_PIO_ENV := esp32dev
fw_ENV_DEFINES_staging := $ENV_STAGING
fw_ENV_DEFINES_production := $ENV_PRODUCTION"
  printf '[env:esp32dev]\nboard = esp32dev\n' >fw/platformio.ini
  echo 1.0.0 >fw/VERSION
  stub_cmd pio 'printf "%s\n" "$@" >>"$STUB_LOG/pio.argv"; printf "%s\n" "${PLATFORMIO_BUILD_FLAGS-unset}" >>"$STUB_LOG/pio.flags"; mkdir -p "$PWD/fw/.pio/build/esp32dev"; echo bin >"$PWD/fw/.pio/build/esp32dev/firmware.bin"'
  PLATFORMIO_BUILD_FLAGS='-DFROM_ENV=1' run make fw-build ENV=staging
  [ "$status" -eq 0 ]
  flags="$(cat "$STUB_LOG/pio.flags")"
  # what was in the environment stays, first
  [ "$(shell_split "$flags" | head -n 1)" = "-DFROM_ENV=1" ]
  [ "$(shell_split "$flags" | tail -n +2)" = "$(staging_defines)" ]
  if command -v python3 >/dev/null 2>&1; then
    [ "$(python3 -c 'import shlex, sys; print("\n".join(shlex.split(sys.argv[1])))' "$flags" | tail -n +2)" = "$(staging_defines)" ]
  fi
  [ "$(head -n 1 fw/.pio/build/esp32dev/std-env)" = "env=staging" ]
  run make fw-release CHANNEL=ota ENV=production CONFIRM=production NOBUILD=1
  [ "$status" -ne 0 ]
  [[ "$output" == *"was made for ENV=staging"* ]] || false
  [ ! -f "$STUB_LOG/npx.argv" ]
  # an upload builds, with the defines of its ENV, and stamps the env it built
  : >"$PORTS_DIR/cu.usbserial-1"
  rm -f "$STUB_LOG/pio.flags"
  run make fw-flash ENV=production
  [ "$status" -eq 0 ]
  [ "$(shell_split "$(cat "$STUB_LOG/pio.flags")")" = "$(printf '%s\n' '-DCLOUD_URL="wss://api.example.com/d/ws"' '-DLOG_LEVEL=1')" ]
  [ "$(head -n 1 fw/.pio/build/esp32dev/std-env)" = "env=production" ]
  run make fw-release CHANNEL=ota ENV=production CONFIRM=production NOBUILD=1
  [ "$status" -eq 0 ]
}

@test "1.8 arm-gcc Makefile: STD_ENV_CFLAGS reaches the compiler through the project's Makefile, quoting intact" {
  fwproject 'iface:arm-gcc' "iface_PROBE := dfu
iface_ENV_DEFINES_staging := $ENV_STAGING
iface_ENV_DEFINES_production := $ENV_PRODUCTION"
  mkdir -p iface/build
  printf '.PHONY: build clean\nbuild:\n\t@touch build/iface.elf\nclean:\n\t@rm -f build/iface.elf build/iface.bin\n' >iface/Makefile
  run make iface-build ENV=staging
  [ "$status" -ne 0 ]
  [[ "$output" == *"iface/Makefile never uses STD_ENV_CFLAGS"* ]] || false
  printf '.PHONY: build clean\nCFLAGS += -O2 $(STD_ENV_CFLAGS)\nbuild:\n\t@arm-none-eabi-gcc $(CFLAGS) -c main.c\n\t@touch build/iface.elf\nclean:\n\t@echo CLEANED >>clean.log\n' >iface/Makefile
  run make iface-build ENV=staging
  [ "$status" -eq 0 ]
  [ "$(argv arm-none-eabi-gcc | sed -n '2,6p')" = "$(staging_defines)" ]
  [ "$(head -n 1 iface/build/std-env)" = "env=staging" ]
  # no stamp before (a build from before 1.8, or none): the Makefile's clean ran first
  [ "$(cat iface/clean.log)" = CLEANED ]
  rm -f iface/clean.log
  run make iface-build ENV=staging
  [ "$status" -eq 0 ]
  [ ! -f iface/clean.log ]
  # another ENV: the Makefile's clean first, then the build with that ENV's defines
  run make iface-flash ENV=production
  [ "$status" -eq 0 ]
  [ "$(cat iface/clean.log)" = CLEANED ]
  argv arm-none-eabi-gcc | grep -qx -- '-DCLOUD_URL="wss://api.example.com/d/ws"'
  [ "$(head -n 1 iface/build/std-env)" = "env=production" ]
  run make iface-flash ENV=staging NOBUILD=1
  [ "$status" -ne 0 ]
  [[ "$output" == *"was made for ENV=production"* ]] || false
}

@test "1.8 arm-gcc CMake: the defines are in CFLAGS and CXXFLAGS when CMake configures a new build folder" {
  fwproject 'iface:arm-gcc' "iface_ENV_DEFINES_staging := $ENV_STAGING"
  mkdir -p iface
  : >iface/CMakeLists.txt
  stub_cmd cmake 'printf "%s\n" "$@" >>"$STUB_LOG/cmake.argv"; if [ "$1" = --build ]; then mkdir -p "$2"; : >"$2/iface.elf"; else printf "%s\n" "${CFLAGS-unset}|${CXXFLAGS-unset}" >>"$STUB_LOG/cmake.flags"; fi'
  CFLAGS=-Os run make iface-build ENV=staging
  [ "$status" -eq 0 ]
  f="$(cat "$STUB_LOG/cmake.flags")"
  [ "$(shell_split "${f%%|*}")" = "$(staging_defines; echo -Os)" ]
  [ "$(shell_split "${f#*|}")" = "$(staging_defines)" ]
  [ "$(head -n 1 iface/build/std-env)" = "env=staging" ]
  rm -f "$STUB_LOG/cmake.flags"
  run make iface-build
  [ "$status" -eq 0 ]
  [[ "$(cat "$STUB_LOG/cmake.flags")" != *-D* ]] || false
  [ "$(cat iface/build/std-env)" = "env=local" ]
}

@test "1.8: the shared firmware helper block (env defines among them) is the same in every firmware kind" {
  ref="$(awk '/^ifndef STD_FW_HELPERS/,/^endif/' "$STD_TEMPLATES/kinds/espidf.mk")"
  [[ "$ref" == *"std_fw_flash_guard ="* && "$ref" == *"define std_fw_board"* ]] || false
  [[ $ref == *"std_fw_env_sh = "* ]] || false
  for k in zephyr pio arm-gcc circuitpython silabs; do
    [ "$(awk '/^ifndef STD_FW_HELPERS/,/^endif/' "$STD_TEMPLATES/kinds/$k.mk")" = "$ref" ] || { echo "differs: $k"; false; }
  done
}

# --- one build per folder, images checked before use (1.12) ---------------------------------------
# Two runs of different ENVs in one build folder once shipped staging's image as production's: the folder is locked
# from the ENV check to the stamp, flash or upload; an empty define set clears a cached one; the stamp records the
# images' sha256 and a flash, release or a project's own OTA target checks them right before use.

# the top CMakeLists.txt block that applies STD_ENV_DEFINES (reference/standard.md 4.9)
esp_cmakelists() {
  cat >esp/CMakeLists.txt <<'EOF'
cmake_minimum_required(VERSION 3.16)
include($ENV{IDF_PATH}/tools/cmake/project.cmake)
foreach(std_define IN LISTS STD_ENV_DEFINES)
  idf_build_set_property(COMPILE_DEFINITIONS "${std_define}" APPEND)
endforeach()
project(esp)
EOF
}

# An idf.py that behaves like CMake's cache: -D STD_ENV_DEFINES=... is kept in the build folder's CMakeCache.txt
# until it is passed again, and the app image says which defines it was built with. With IDF_HOLD set to a file, it
# says it started (IDF_HOLD.in) and waits while the file is there.
fake_idf() {
  stub_cmd idf.py 'printf "%s\n" "$@" >>"$STUB_LOG/idf.py.argv"
b=; p=; def=unset
for a in "$@"; do
  [ "$p" = -B ] && b="$a"
  if [ "$p" = -D ]; then case "$a" in STD_ENV_DEFINES=*) def="${a#STD_ENV_DEFINES=}" ;; esac; fi
  p="$a"
done
mkdir -p "$b/bootloader"
[ "$def" = unset ] || printf "%s\n" "$def" >"$b/CMakeCache.txt"
if [ -n "${IDF_HOLD:-}" ]; then : >"$IDF_HOLD.in"; while [ -e "$IDF_HOLD" ]; do sleep 0.1; done; fi
printf "app built with [%s]\n" "$(cat "$b/CMakeCache.txt" 2>/dev/null)" >"$b/esp.bin"
echo boot >"$b/bootloader/bootloader.bin"
printf "{\"app_bin\": \"esp.bin\"}\n" >"$b/project_description.json"'
}

# the lock directory of a build folder, as std_fw_lock names it
fw_lockdir() { printf '%s/std-fw-lock-%s' "${TMPDIR%/}" "$(printf '%s' "$1" | cksum | tr ' ' -)"; }

@test "1.12 espidf: a build for an ENV without defines clears the defines the CMake cache kept" {
  esp_proj 'esp_ENV_DEFINES_staging := CLOUD_URL="wss://api-staging.example.com/d/ws"'
  esp_cmakelists
  fake_idf
  E="$P/esp/build/esp32c6"
  run make esp-build ENV=staging
  [ "$status" -eq 0 ]
  [ "$(cat "$E/esp.bin")" = 'app built with [CLOUD_URL="wss://api-staging.example.com/d/ws"]' ]
  # what the race of 1.11 left: a stamp saying production's (empty) set over a cache holding staging's
  printf 'env=production\n\n' >"$E/std-env"
  : >"$E/marker"
  run make esp-build ENV=production
  [ "$status" -eq 0 ]
  [ -f "$E/marker" ]
  # the empty set is passed, so the cache loses staging's defines (1.11 passed nothing and built staging's image)
  [ "$(argv idf.py | grep -c '^STD_ENV_DEFINES=$')" = 1 ]
  [ "$(cat "$E/esp.bin")" = 'app built with []' ]
  [ "$(head -n 1 "$E/std-env")" = env=production ]
  grep -qx "$(shasum -a 256 "$E/esp.bin" | cut -d' ' -f1)  esp.bin" "$E/std-env.sha256"
  grep -q '  bootloader/bootloader.bin$' "$E/std-env.sha256"
  # the lock is gone after the run
  [ ! -e "$(fw_lockdir "$E")" ]
}

@test "1.12: a build folder that holds files but no stamp is made again from scratch; an empty one is kept" {
  esp_proj
  fake_idf
  E="$P/esp/build/esp32c6"
  mkdir -p "$E"
  echo 'CLOUD_URL="wss://old"' >"$E/CMakeCache.txt"
  run make esp-build
  [ "$status" -eq 0 ]
  [[ "$output" == *"the build in $E has no ENV stamp (std-env): building it again from scratch"* ]] || false
  [ "$(cat "$E/esp.bin")" = 'app built with []' ]
  [ "$(cat "$E/std-env")" = env=local ]
  # an iface/build an arm-gcc Makefile expects stays when it is empty
  fwproject 'iface:arm-gcc' ''
  mkdir -p iface/build
  printf '.PHONY: build\nbuild:\n\t@touch build/iface.elf\n' >iface/Makefile
  run make iface-build
  [ "$status" -eq 0 ]
  [[ "$output" != *"no ENV stamp"* ]] || false
  grep -q '  iface.bin$' iface/build/std-env.sha256
}

@test "1.12: two runs never use one build folder at once: the second waits, then stops naming the first" {
  esp_proj 'esp_ENV_DEFINES_staging := CLOUD_URL="wss://api-staging.example.com/d/ws"'
  esp_cmakelists
  fake_idf
  E="$P/esp/build/esp32c6"
  : >"$PORTS_DIR/cu.usbmodem1"
  export IDF_HOLD="$BATS_TEST_TMPDIR/hold"
  : >"$IDF_HOLD"
  make esp-build ENV=staging >"$BATS_TEST_TMPDIR/first.log" 2>&1 3>&- &
  first=$!
  for _ in $(seq 1 100); do [ -e "$IDF_HOLD.in" ] && break; sleep 0.1; done
  [ -e "$IDF_HOLD.in" ]
  STD_FW_LOCK_WAIT=1 run make esp-build ENV=production
  [ "$status" -ne 0 ]
  [[ "$output" == *"$E is in use by pid "*" (make esp-build ENV=staging): waiting up to 1s"* ]] || false
  [[ "$output" == *"$E is in use by another run: pid "*" (make esp-build ENV=staging). Two builds or uploads in one build folder at once mix their images"* ]] || false
  # the second run never reached idf.py
  [ "$(argv idf.py | grep -c '^build$')" = 1 ]
  # a flash and a release of the folder wait for it too
  STD_FW_LOCK_WAIT=0 run make esp-flash ENV=staging NOBUILD=1
  [ "$status" -ne 0 ]
  [[ "$output" == *"is in use by another run"* ]] || false
  [[ "$(argv idf.py)" != *$'\nflash'* ]] || false
  STD_FW_LOCK_WAIT=0 run make esp-release CHANNEL=ota ENV=staging NOBUILD=1
  [ "$status" -ne 0 ]
  [[ "$output" == *"is in use by another run"* ]] || false
  [ ! -f "$STUB_LOG/npx.argv" ]
  # once the first one is done, a run that waits goes on
  (sleep 1; rm -f "$IDF_HOLD") 3>&- &
  STD_FW_LOCK_WAIT=30 run make esp-build ENV=production
  [ "$status" -eq 0 ]
  wait "$first"
  grep -q "built $E" "$BATS_TEST_TMPDIR/first.log"
  [ "$(argv idf.py | grep -c '^build$')" = 2 ]
  [ "$(head -n 1 "$E/std-env")" = env=production ]
  [ "$(cat "$E/esp.bin")" = 'app built with []' ]
  [ ! -e "$(fw_lockdir "$E")" ]
}

@test "1.12: a lock whose run is gone is taken over; a live one is not; a failed build lets go of its lock" {
  esp_proj
  fake_idf
  E="$P/esp/build/esp32c6"
  L="$(fw_lockdir "$E")"
  sh -c 'exit 0' &
  dead=$!
  wait "$dead"
  mkdir "$L"
  echo "$dead" >"$L/pid"
  echo 'make esp-build ENV=staging' >"$L/what"
  STD_FW_LOCK_WAIT=0 run make esp-build
  [ "$status" -eq 0 ]
  [[ "$output" == *"$E: taking over the lock of pid $dead, which is gone (a run that was stopped)"* ]] || false
  [ ! -e "$L" ]
  sleep 30 3>&- &
  live=$!
  mkdir "$L"
  echo "$live" >"$L/pid"
  echo 'make esp-release ENV=production' >"$L/what"
  STD_FW_LOCK_WAIT=0 run make esp-build
  kill "$live"
  [ "$status" -ne 0 ]
  [[ "$output" == *"in use by another run: pid $live (make esp-release ENV=production)"*"If no process $live is running, remove $L"* ]] || false
  [ -d "$L" ]
  rm -rf "$L"
  stub_cmd idf.py 'exit 2'
  run make esp-build
  [ "$status" -ne 0 ]
  [ ! -e "$L" ]
}

@test "1.12: std_fw_image_check in a project's own OTA target: the image of ENV's build, unchanged, under the lock" {
  esp_proj 'esp_ENV_DEFINES_staging := CLOUD_URL="wss://api-staging.example.com/d/ws"'
  esp_cmakelists
  fake_idf
  E="$P/esp/build/esp32c6"
  cat >make/local.mk <<'EOF'
.PHONY: esp-ota
esp-ota: $(if $(NOBUILD),,esp-build)
	@$(STD_FW_SH) $(call std_fw_image_check,esp,$(esp_BUILD),$(esp_BUILD)/esp.bin) say "upload sha256 $$image_sha"; echo "$(ENV) $$image_sha" >>"$$STUB_LOG/ota.log"
EOF
  run make esp-ota ENV=staging
  [ "$status" -eq 0 ]
  [ "$(cat "$STUB_LOG/ota.log")" = "staging $(shasum -a 256 "$E/esp.bin" | cut -d' ' -f1)" ]
  rm -f "$STUB_LOG/ota.log"
  # staging's build uploaded as production
  run make esp-ota ENV=production NOBUILD=1
  [ "$status" -ne 0 ]
  [[ "$output" == *"the build in $E was made for ENV=staging, and esp_ENV_DEFINES_production differs"* ]] || false
  # the image changed after the build that recorded it (another build, say)
  echo 'app built with [CLOUD_URL="wss://other"]' >"$E/esp.bin"
  run make esp-ota ENV=staging NOBUILD=1
  [ "$status" -ne 0 ]
  [[ "$output" == *"$E/esp.bin is not the image the build for ENV=staging made (another build changed it)"* ]] || false
  # a build with no record of its images (one that failed or still runs, or one from before 1.12)
  rm -f "$E/std-env.sha256"
  run make esp-ota ENV=staging NOBUILD=1
  [ "$status" -ne 0 ]
  [[ "$output" == *"the build in $E has no record of its images"* ]] || false
  [ ! -f "$STUB_LOG/ota.log" ]
  # the lock: while another run holds the folder the upload does not start
  run make esp-ota ENV=staging
  [ "$status" -eq 0 ]
  rm -f "$STUB_LOG/ota.log"
  sleep 30 3>&- &
  live=$!
  mkdir "$(fw_lockdir "$E")"
  echo "$live" >"$(fw_lockdir "$E")/pid"
  STD_FW_LOCK_WAIT=0 run make esp-ota ENV=staging NOBUILD=1
  kill "$live"
  [ "$status" -ne 0 ]
  [[ "$output" == *"in use by another run: pid $live"* ]] || false
  [ ! -f "$STUB_LOG/ota.log" ]
}

@test "1.12: a release checks the recorded image right before the upload and uploads only that one" {
  envdef_zephyr
  stub_cmd west 'printf "%s\n" "$@" >>"$STUB_LOG/west.argv"; d=; p=; for a in "$@"; do [ "$p" = -d ] && d="$a"; p="$a"; done; [ -z "$d" ] || { mkdir -p "$d"; echo "zip for $*" >"$d/dfu_application.zip"; }'
  run make firmware-build ENV=staging
  [ "$status" -eq 0 ]
  grep -q '  dfu_application.zip$' "$B/std-env.sha256"
  run make firmware-release CHANNEL=ota ENV=staging NOBUILD=1
  [ "$status" -eq 0 ]
  [[ "$output" == *"sha256 $(shasum -a 256 "$B/dfu_application.zip" | cut -d' ' -f1)"* ]] || false
  rm -f "$STUB_LOG/npx.argv"
  echo other >"$B/dfu_application.zip"
  run make firmware-release CHANNEL=ota ENV=staging NOBUILD=1
  [ "$status" -ne 0 ]
  [[ "$output" == *"$B/dfu_application.zip is not the image the build for ENV=staging made"* ]] || false
  [ ! -f "$STUB_LOG/npx.argv" ]
}

# --- 1.21: one set of command names -------------------------------------------------------------

@test "1.21: the old names are gone, with no alias" {
  fwproject 'firmware:zephyr esp:espidf fw:pio iface:arm-gcc cpy:circuitpython' 'firmware_BOARD := nrf52840dk/nrf52840'
  for t in esp-fuse-summary cpy-deploy firmware-provision esp-provision fw-provision iface-provision cpy-provision; do
    run make "$t" SERIAL=CD-1
    [ "$status" -ne 0 ]
    [[ "$output" == *"No rule to make target"* ]] || { echo "$t: $output"; false; }
  done
}

@test "1.21: espidf fuse-show reads the eFuses and partitions prints the table through idf.py, or runs the project's hook" {
  esp_proj
  stub_recorder python
  : >"$PORTS_DIR/cu.usbmodem1"
  run make esp-fuse-show
  [ "$status" -eq 0 ]
  [[ "$(argv python)" == *$'espefuse\n--chip\nesp32c6\n-p\n'"$PORTS_DIR/cu.usbmodem1"$'\nsummary\n--' ]] || false
  run make esp-partitions
  [ "$status" -eq 0 ]
  [[ "$(argv idf.py)" == *$'\npartition-table\n--' ]] || false
  rm "$STUB_LOG/idf.py.argv"
  run make esp-partitions 'esp_PARTITIONS=echo OWN-TABLE'
  [ "$status" -eq 0 ]
  [[ "$output" == *"OWN-TABLE"* ]] || false
  [ ! -f "$STUB_LOG/idf.py.argv" ]
}

@test "1.21: release needs CHANNEL=ota typed on the command line in every firmware kind, and uploads nothing without it" {
  fwproject 'firmware:zephyr esp:espidf fw:pio iface:arm-gcc cpy:circuitpython' 'firmware_BOARD := nrf52840dk/nrf52840
fw_PIO_ENV := rev3'
  mkdir -p iface cpy/src
  : >iface/CMakeLists.txt
  for p in firmware esp fw iface cpy; do
    for a in '' CHANNEL=store 'CHANNEL=ota store'; do
      run make "$p-release" ENV=production CONFIRM=production ${a:+"$a"}
      [ "$status" -ne 0 ]
      [[ "$output" == *"$p-release needs CHANNEL= on the make command line; one of: ota"* ]] || { echo "$p $a: $output"; false; }
    done
    CHANNEL=ota run make "$p-release" ENV=production CONFIRM=production
    [ "$status" -ne 0 ]
    # the inner target has the guard too
    run make "$p-release-run" ENV=production CONFIRM=production
    [ "$status" -ne 0 ]
    [[ "$output" == *"needs CHANNEL="* ]] || false
    run make "$p-release" CHANNEL=ota ENV=production
    [ "$status" -ne 0 ]
    [[ "$output" == *"CONFIRM=production"* ]] || { echo "$p: $output"; false; }
  done
  [ -z "$(ls "$STUB_LOG")" ]
}

@test "1.21: make -n of release, flash and the hooks runs nothing" {
  fwproject 'firmware:zephyr esp:espidf fw:pio iface:arm-gcc cpy:circuitpython' 'firmware_BOARD := nrf52840dk/nrf52840
firmware_CHIP := nRF52840_xxAA
fw_PIO_ENV := rev3
esp_FLASH_FIRST = idf.py first
esp_PROVISION = $(MAKE) esp-flash'
  for p in firmware esp fw iface cpy; do
    run make -n "$p-release" CHANNEL=ota CONFIRM=production ENV=production
    [ "$status" -eq 0 ] || { echo "$p: $output"; false; }
    run make -n "$p-flash"
    [ "$status" -eq 0 ] || { echo "$p: $output"; false; }
    run make -n "$p-reboot"
    [ "$status" -eq 0 ]
  done
  run make -n esp-flash-first CONFIRM=fuse
  [ "$status" -eq 0 ]
  run make -n esp-provision-device SERIAL=CD-1
  [ "$status" -eq 0 ]
  rm -f "$STUB_LOG/docker.argv" # cpy-ready asks whether the image exists, through a line make -n runs
  [ -z "$(ls "$STUB_LOG")" ] || { ls "$STUB_LOG"; false; }
}

@test "1.21: provision-device fails in every kind when <part>_PROVISION is not set, and flashes nothing" {
  fwproject 'firmware:zephyr esp:espidf iface:arm-gcc cpy:circuitpython' 'firmware_BOARD := nrf52840dk/nrf52840'
  for p in firmware esp iface cpy; do
    run make "$p-provision-device" SERIAL=CD-1
    [ "$status" -ne 0 ]
    [[ "$output" == *"${p}_PROVISION is not set: set it in make/project.mk"* ]] || { echo "$p: $output"; false; }
  done
  [ -z "$(ls "$STUB_LOG")" ]
}

@test "1.21: ports lists every serial port and what the probe tools see, and none is fine" {
  fwproject 'firmware:zephyr esp:espidf fw:pio iface:arm-gcc cpy:circuitpython'
  for p in firmware esp fw iface cpy; do
    run make "$p-ports"
    [ "$status" -eq 0 ]
    [[ "$output" == *"none (looked for"* ]] || false
  done
  rm -f "$STUB_LOG"/*.argv
  : >"$PORTS_DIR/cu.usbmodem1"
  : >"$PORTS_DIR/cu.usbmodem2"
  echo '[0]: J-Link (VID: 1366)' >"$STUB_LOG/probe-rs.out"
  echo 1 >"$STUB_LOG/dfu-util.rc"
  run make iface-ports
  [ "$status" -eq 0 ]
  [[ "$output" == *"$PORTS_DIR/cu.usbmodem1"*"$PORTS_DIR/cu.usbmodem2"*"[0]: J-Link"*"dfu-util -l failed"* ]] || false
  [ "$(argv probe-rs)" = $'list\n--' ]
  [ "$(argv nrfutil)" = $'device\nlist\n--' ]
  [ "$(argv dfu-util)" = $'-l\n--' ]
  [ ! -f "$STUB_LOG/st-flash.argv" ] && [ ! -f "$STUB_LOG/JLinkExe.argv" ]
}

@test "1.21: reboot restarts through the probe in zephyr and arm-gcc, and a probe that cannot is refused" {
  fwproject 'firmware:zephyr iface:arm-gcc' 'firmware_CHIP := nRF9151_xxAA
firmware_OPENOCD_ARGS := -f z.cfg
firmware_DEVICE := SiWG917
iface_CHIP := STM32F042G6Ux
iface_PROBE_ID := 0483:3748
iface_OPENOCD_ARGS := -f i.cfg'
  stub_recorder commander
  check() { # part probe tool argv
    rm -f "$STUB_LOG"/*.argv
    run make "$1-reboot" "PROBE=$2"
    [ "$status" -eq 0 ] || { echo "$1 $2: $output"; return 1; }
    [ "$(argv "$3")" = "$4"$'\n--' ] || { echo "$1 $2: $(argv "$3")"; return 1; }
    [ "$(ls "$STUB_LOG" | grep -c argv)" -eq 1 ] || return 1
  }
  check firmware probe-rs probe-rs $'reset\n--chip\nnRF9151_xxAA'
  check firmware jlink nrfutil $'device\nreset'
  check firmware nrfutil nrfutil $'device\nreset'
  check firmware openocd openocd $'-f\nz.cfg\n-c\ninit; reset run; shutdown'
  check firmware commander commander $'device\nreset\n--device\nSiWG917'
  check iface probe-rs probe-rs $'reset\n--chip\nSTM32F042G6Ux\n--probe\n0483:3748'
  check iface stlink st-flash reset
  check iface openocd openocd $'-f\ni.cfg\n-c\ninit; reset run; shutdown'
  rm -f "$STUB_LOG"/*.argv
  for t in 'iface-reboot PROBE=dfu' 'firmware-reboot PROBE=dfu'; do
    # shellcheck disable=SC2086
    run make $t
    [ "$status" -ne 0 ]
    [[ "$output" == *"PROBE=dfu cannot restart the board"* ]] || false
  done
  [ -z "$(find "$STUB_LOG" -name "*.argv")" ]
}

@test "1.21: reboot of an Espressif board uses esptool on the only port; several ports stop; other boards are refused" {
  fwproject 'esp:espidf fw:pio cpy:circuitpython'
  stub_recorder python
  : >"$PORTS_DIR/cu.usbmodem1"
  tail=$'-p\n'"$PORTS_DIR/cu.usbmodem1"$'\n--after\nhard_reset\n--no-stub\nread_mac\n--'
  run make esp-reboot
  [ "$status" -eq 0 ]
  [ "$(argv python)" = $'-m\nesptool\n--chip\nesp32c6\n'"$tail" ]
  run make cpy-reboot
  [ "$status" -eq 0 ]
  [ "$(argv esptool)" = $'--chip\nesp32s3\n'"$tail" ]
  rm "$STUB_LOG/esptool.argv"
  printf '[env:a]\nplatform = espressif32@6.9.0\n' >fw/platformio.ini
  run make fw-reboot
  [ "$status" -eq 0 ]
  [ "$(argv esptool)" = "$tail" ]
  rm -f "$STUB_LOG"/*.argv
  : >"$PORTS_DIR/cu.usbmodem2"
  for p in esp cpy fw; do
    run make "$p-reboot"
    [ "$status" -ne 0 ]
    [[ "$output" == *"several serial ports"* ]] || { echo "$p: $output"; false; }
  done
  rm "$PORTS_DIR/cu.usbmodem2"
  printf '[env:a]\nplatform = ststm32\n' >fw/platformio.ini
  for t in fw-reboot 'cpy-reboot PROBE=uf2' 'esp-reboot PROBE=jlink' 'fw-reboot PROBE=stlink'; do
    # shellcheck disable=SC2086
    run make $t
    [ "$status" -ne 0 ]
    [[ "$output" == *"cannot restart the board"* ]] || { echo "$t: $output"; false; }
  done
  [ ! -f "$STUB_LOG/python.argv" ] && [ ! -f "$STUB_LOG/esptool.argv" ]
}

@test "1.21: factory-reset, bootloader, partitions, size-browse, flash-first, test-device and shell exist only when the project sets them" {
  fwproject 'firmware:zephyr esp:espidf fw:pio iface:arm-gcc cpy:circuitpython' 'firmware_BOARD := nrf52840dk/nrf52840'
  cp make/project.mk project.mk.unset
  run make help ALL=1
  unset_help="$output"
  for p in firmware esp fw iface cpy; do
    for h in factory-reset:FACTORY_RESET bootloader:BOOTLOADER partitions:PARTITIONS size-browse:SIZE_BROWSE \
      flash-first:FLASH_FIRST test-device:TEST_DEVICE shell:SHELL; do
      t="$p-${h%%:*}"
      [ "$t" != esp-partitions ] || continue
      run make "$t" CONFIRM=erase
      [ "$status" -ne 0 ]
      [[ "$output" == *"No rule to make target"* ]] || { echo "$t: $output"; false; }
      [[ "$unset_help" != *"$t "* ]] || { echo "$t is in help"; false; }
      # the kinds that do not have the command do not take the setting either
      case "$t" in cpy-flash-first | fw-shell | iface-shell) want=no ;; *) want=yes ;; esac
      cp project.mk.unset make/project.mk
      printf '%s_%s = echo "HOOK %s, $$PORT"\n' "$p" "${h#*:}" "$t" >>make/project.mk
      case "${h%%:*}" in factory-reset) c=erase ;; flash-first) c=fuse ;; *) c='' ;; esac
      if [ "$want" = yes ] && [ -n "$c" ]; then
        run make "$t"
        [ "$status" -ne 0 ]
        [[ "$output" == *"CONFIRM=$c"* && "$output" != *HOOK* ]] || { echo "$t: $output"; false; }
        run make "$t" CONFIRM=production
        [ "$status" -ne 0 ]
        [[ "$output" != *HOOK* ]] || false
      fi
      run make "$t" PORT=/dev/x ${c:+CONFIRM=$c}
      if [ "$want" = yes ]; then
        [ "$status" -eq 0 ] || { echo "$t: $output"; false; }
        [[ "$output" == *"HOOK $t, /dev/x"* ]] || { echo "$t: $output"; false; }
        run make help ALL=1
        [[ "$output" == *"$t "* ]] || { echo "$t is not in help"; false; }
      else
        [ "$status" -ne 0 ]
        [[ "$output" == *"No rule to make target"* ]] || { echo "$t: $output"; false; }
      fi
      cp project.mk.unset make/project.mk
    done
  done
}

@test "1.21: several hooks of one part are all declared, a failing hook fails, and the root test-device reaches it" {
  zephyr_proj
  printf 'firmware_FACTORY_RESET = echo RESET\nfirmware_BOOTLOADER = false\nfirmware_TEST_DEVICE = $(call std_confirm,erase) && echo ON-BOARD\nfirmware_SHELL = echo SHELL-HERE\n' >>make/project.mk
  run make firmware-factory-reset CONFIRM=erase
  [ "$status" -eq 0 ]
  run make firmware-shell
  [[ "$output" == *"SHELL-HERE"* ]] || false
  run make firmware-bootloader
  [ "$status" -ne 0 ]
  run make test-device
  [ "$status" -ne 0 ]
  [[ "$output" == *"CONFIRM=erase"* && "$output" != *ON-BOARD* ]] || false
  run make test-device CONFIRM=erase
  [ "$status" -eq 0 ]
  [[ "$output" == *ON-BOARD* ]] || false
}

@test "1.21: <part>_FLASH_ERASES: a flash that erases the chip refuses before setup and build without CONFIRM=erase, in every kind" {
  fwproject 'firmware:zephyr esp:espidf fw:pio iface:arm-gcc cpy:circuitpython' 'firmware_BOARD := nrf52840dk/nrf52840
firmware_FLASH_ERASES := openocd jlink
esp_FLASH_ERASES := esptool
fw_FLASH_ERASES := pio
iface_FLASH_ERASES := openocd
cpy_FLASH_ERASES := esptool
cpy_BOARD := x'
  mkdir -p iface cpy/src
  printf 'build:\n\t@echo BUILT-IFACE\n' >iface/Makefile
  # not set up either: a refused flash installs nothing
  rm -rf "$STD_TOOLCHAINS/ncs-v3.2.1/.std-updated" "$STD_TOOLCHAINS/esp-idf-v5.5" fw/.pio
  for t in 'firmware-flash PROBE=openocd' esp-flash fw-flash 'iface-flash PROBE=openocd' cpy-flash; do
    for c in '' CONFIRM=production; do
      # shellcheck disable=SC2086
      run make $t $c
      [ "$status" -ne 0 ]
      [[ "$output" == *"erases the whole chip and its bootloader with it (${t%%-*}_FLASH_ERASES): this needs CONFIRM=erase"* ]] || { echo "$t: $output"; false; }
      [[ "$output" != *"not set up yet"* && "$output" != *BUILT-IFACE* ]] || { echo "$t: $output"; false; }
    done
    # make -i does not get past the guard either: it is on the line that flashes
    # shellcheck disable=SC2086
    run make -i $t
    # shellcheck disable=SC2086
    CONFIRM=erase run make $t
    [ "$status" -ne 0 ]
  done
  [ -z "$(ls "$STUB_LOG")" ] || { ls "$STUB_LOG"; false; }
}

@test "1.21: <part>_FLASH_ERASES: CONFIRM=erase flashes, and a PROBE that is not listed needs none" {
  fwproject 'iface:arm-gcc' 'iface_FLASH_ERASES := openocd
iface_OPENOCD_ARGS := -f i.cfg
iface_CHIP := STM32F042G6Ux'
  mkdir -p iface/build
  printf '.PHONY: build\nbuild:\n\t@mkdir -p build; touch build/iface.elf\n' >iface/Makefile
  run make iface-flash PROBE=openocd CONFIRM=erase
  [ "$status" -eq 0 ]
  [[ "$(argv openocd)" == *'program "'"$P/iface/build/iface.elf"'" verify reset exit'* ]] || false
  run make iface-flash
  [ "$status" -eq 0 ]
  [[ "$(argv probe-rs)" == *"download"* ]] || false
}

@test "1.21: circuitpython says to open OrbStack when Docker is off, in setup, build and doctor" {
  fwproject 'cpy:circuitpython' 'cpy_BOARD := x'
  mkdir -p cpy/src
  stub_cmd docker 'exit 1'
  for v in setup build doctor; do
    run make "cpy-$v"
    [ "$status" -ne 0 ]
    [[ "$output" == *"Docker is not running: open OrbStack"* ]] || { echo "$v: $output"; false; }
  done
}
