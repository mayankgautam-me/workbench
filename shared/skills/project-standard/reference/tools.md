# What each part kind does

Every target a kind adds, and the tool it runs. `<part>` is the part's name from `make/project.mk`
(for example `firmware`, `hardware`, `cloud-api`), so `build` below is `make <part>-build`. The root
command (`make build`) runs the same verb in every part that has it. Targets marked *extra* are not
fanned out from the root; run them by their full name.

Rules that hold for every kind:

- `ENV=local|staging|production`, default `local`.
- Anything that touches production, and every destroy, wipe or reset, needs `CONFIRM=<env>` typed on
  the make command line; every app `release` (TestFlight, Play, the OTA bucket) needs
  `CONFIRM=production`. Erase and recover need `CONFIRM=erase`, fuse burns `CONFIRM=fuse`.
- Secrets reach a command only through its environment (`secrets.sh exec`), and signing keys through
  a temporary file that is removed when the command ends (`secrets.sh with-file`).
- Toolchains live in `~/.toolchains/<tool>-<version>`, shared by every project; versions are pinned
  per part in `make/project.mk`.
  `make teardown` and `make prune` (`standard.md` 4.1) remove the ones the standard installed and no project records.
- `doctor` only reads; it never changes anything.
- A part's commands run its `setup` first when the part is not ready (a millisecond check of files; `standard.md` 4.1,
  Setup on demand): `> <part>: not set up yet, running make <part>-setup first`. setup, doctor, clean, distclean,
  version and bump never do, and nothing that needs you is chained.
- A firmware, hardware or mechanical part with nothing in its folder yet is not started (`standard.md` 4.1, Parts not started
  yet): its setup, check, test and build (hardware: check and build) print `> <part>: not started yet (no <file> in <dir>): <verb> skipped` and
  exit 0, doctor warns, and flash, release, release-assets and github-release refuse. The file is `<part>_START`:
  `*.kicad_pro` (hardware), `*.PrjPcb` (altium), `*.FCStd` (mechanical), `CMakeLists.txt` (zephyr, espidf),
  `platformio.ini` (pio), `CMakeLists.txt` or `Makefile` (arm-gcc), `src` (circuitpython), `*.slcp` (silabs).
- Each part also has `<dir>/README.md`, `<dir>/CHANGELOG.md` and its kind's docs in `docs/<part>/`
  (`standard.md` §1, "Documents"): the scaffold writes them once, then they are the project's.
- Releases that upload OTA images (firmware kinds, app-android, app-tauri `CHANNEL=ota`) use `OTA_BUCKET` from
  `make/project.mk` (or `<part>_OTA_BUCKET`), the project's own R2 bucket. A project with an OTA bucket uses the
  Cloudflare token even with no Worker or Pages part: `cf-login` asks for Workers R2 Storage Edit, `cf-token-check`
  probes R2, and the scaffold writes the `CLOUDFLARE_*` rows of `secrets.schema`. `make cf-provision
  ENV=production CONFIRM=production` creates the bucket (each `<part>_OTA_BUCKET` too) when missing, and with
  `OTA_PUBLIC := r2dev` in `make/project.mk` turns on its public r2.dev URL and prints it; `cf-status` shows it.
  `cf-wipe` and `cf-destroy` never touch it (one bucket serves every env).

## Releases (every kind)

Every part of every kind has these three, besides the kind's own targets below (`standard.md` §4.12 has the
version source and the release files of each kind):

| Target | What it does |
|---|---|
| bump `LEVEL=patch\\|minor\\|major` or `VERSION=x.y.z` | Sets the version in the kind's own source, moves the CHANGELOG's Unreleased notes under it, commits those files and tags `<part>-v<version>` (annotated); prints the push command, never pushes. An empty Unreleased refuses (`FORCE=1` goes on). Root `make bump PART=<part>` |
| release-assets *extra* | Builds (unless `NOBUILD=1`), then copies the kind's release files into `<dir>/release/<version>/` with `SHA256SUMS` (`release.sh`); app kinds build the files of `PLATFORM` (default: this machine) and write `SHA256SUMS-<platform>` (since v8, `standard.md` 4.12). A firmware part needs `ENV=production` (any other is refused, 1.20) and checks the build it packages (`standard.md` 4.9) |
| github-release | In the release job of the tag `<part>-v<version>` (`release.yml`): release-assets, then create or update the GitHub Release `<part> <version>` with the CHANGELOG section and every file attached (`gh`). Nothing on another part's tag; refuses outside a tag run unless `FORCE=1` on a Mac. A firmware part needs `ENV=production` (1.20; the workflows pass it). No `CONFIRM` |


## Firmware

Per-environment defines (1.8), every kind that compiles C (zephyr, espidf, pio, arm-gcc, silabs):
`<part>_ENV_DEFINES_<env> := NAME=value NAME2="a string"` in `make/project.mk` makes `build`, `check`, `flash` and
`release` for `ENV=<env>` compile with those C defines (a double-quoted value stays a C string; no setting, no
defines). Each kind's way in: espidf idf.py `-D STD_ENV_DEFINES=<list>` plus the `CMakeLists.txt` block, pio
`PLATFORMIO_BUILD_FLAGS`, zephyr `<APP>_EXTRA_CPPFLAGS` (`EXTRA_CPPFLAGS` without sysbuild), arm-gcc `CFLAGS` /
`CXXFLAGS` (CMake) or `STD_ENV_CFLAGS` (its Makefile adds `CFLAGS += $(STD_ENV_CFLAGS)`), silabs appended to `CC` /
`CXX`. The build writes `std-env` (the env and its defines) into its build folder: a build for other defines, or
for another env (1.20; pio excepted), is made again from scratch, and `flash` / `release` / `release-assets` with
`NOBUILD=1` refuse one, by its defines or by the env its stamp names (1.20: a local build is never shipped as
production, even with the same defines; `standard.md` 4.9). A firmware part's `release-assets` and `github-release`
take only `ENV=production` (1.20).

One run per build folder (1.12): build, flash and release hold a lock on the build folder (a second run waits
`STD_FW_LOCK_WAIT=10` seconds, then stops naming the other run's pid; the lock of a run that was killed is taken
over). The build records its images' sha256 in `std-env.sha256`, and flash and release check them right before use.
A project's own OTA or upload target in `make/local.mk` calls, in its upload line before the upload,
`$(STD_FW_SH) $(call std_fw_image_check,<part>,$(<part>_BUILD),$(<part>_BUILD)/<app>.bin)`: the lock, the env check
and the image check; it sets `$$image_sha` (`standard.md` 4.9).

Commands every firmware kind has besides the ones in its table (1.21):

| Target | What it does |
|---|---|
| ports *extra* | Lists the serial ports, and the probes `probe-rs list`, `nrfutil device list` and `dfu-util -l` see when they are installed. Read only |
| reboot *extra* | Restarts the board: esptool on `PORT` for espidf, circuitpython and a pio part on an espressif platform; else a reset through `PROBE` with the kind's own tool. A `PROBE` that cannot (`dfu`, `uf2`, another pio platform) is refused |
| provision-device *extra* | Per-device setup, `SERIAL=`, through `<part>_PROVISION`; fails when that is not set (it was `provision` before 1.21, and then only flashed) |
| release | Needs `CHANNEL=ota` typed on the command line, besides `ENV=` and `CONFIRM=production` (1.21): `make <part>-release CHANNEL=ota ENV=production CONFIRM=production`. No OTA bucket: fails, naming `OTA_BUCKET`, and help leaves it out. A tag of another part: nothing to do, exit 0 |

Commands that exist only when `make/project.mk` sets their shell command line (unset: no such target, not in help):

| Setting | Target | Confirmation |
|---|---|---|
| `<part>_FACTORY_RESET` | factory-reset | `CONFIRM=erase` |
| `<part>_BOOTLOADER` | bootloader | |
| `<part>_PARTITIONS` | partitions (built in for espidf, where the setting replaces it) | |
| `<part>_SIZE_BROWSE` | size-browse | |
| `<part>_FLASH_FIRST` | flash-first (not circuitpython) | `CONFIRM=fuse` |
| `<part>_TEST_DEVICE` | test-device; when it replaces the firmware, start the setting with `$(call std_confirm,erase) &&` | |
| `<part>_SHELL` | shell (zephyr, espidf, circuitpython) | |

`<part>_FLASH_ERASES := openocd` lists the `PROBE` values whose flash erases the whole chip, bootloader included: for
those, `flash` needs `CONFIRM=erase` and refuses before it sets up or builds anything. Unset: flash asks for nothing.

### zephyr: Zephyr / nRF Connect SDK (west)

| Target | What it does |
|---|---|
| doctor | Checks NCS, the Zephyr SDK, the probe, the signing key and the serial ports |
| setup | Installs the pinned NCS (or, with `<part>_ZEPHYR := v4.3.0`, upstream Zephyr: `west init -m` the zephyr repository at that tag, into `~/.toolchains/zephyr-<ver>`) and the Zephyr SDK into `~/.toolchains` (shallow `west init`, `west update`, SDK installer). In the nRF Connect SDK toolchain image (CI; recognised by `/opt/toolchain-env.sh`, `<part>_TOOLCHAIN_ENV`) it uses the image's python, west and Zephyr SDK and fetches only the NCS source tree, which the workflow caches per NCS version |
| update | Lists NCS (or Zephyr) releases, or pins `TO=vX.Y.Z [SDK=]` in `make/project.mk` and sets it up |
| check | Build with warnings as errors, plus `native_sim` tests on Linux |
| build | `west build --sysbuild --pristine auto -b $BOARD`, signed with the MCUboot key (Touch ID) |
| flash | Builds, then flashes with `PROBE=probe-rs\|jlink\|openocd\|nrfutil\|commander` (`NOBUILD=1` skips the build; `commander` is west's Silicon Labs Commander runner, for a SiWx917 on Zephyr) |
| erase | Erases the whole chip (`CONFIRM=erase`) |
| recover *extra* | Unlocks a protected chip by erasing it all (`CONFIRM=erase`) |
| monitor | Serial console on `PORT` (or the only port), also logged to `build/monitor.log` |
| debug | GDB on the built image through the probe |
| size *extra* | ROM and RAM report |
| config *extra* | menuconfig |
| keygen *extra* | Creates the MCUboot signing key in the secrets repo; never overwrites one |
| power *extra* | Current profile for `DURATION=` seconds with `POWER=ppk2` (Power Profiler Kit II, `ppk2-api`) or `joulescope`, through `<part>_POWER_PYTHON`: samples into `build/power.csv`, average, minimum and maximum (and power) printed and kept in `build/power.txt` |
| release | Signed `dfu_application.zip` to the OTA store (R2) as `<ver>/` and `latest/`; `PROMOTE=1` marks it stable; `CHANNEL=ota` |
| version | Version from `<dir>/VERSION` |
| clean / distclean | Remove the build output (toolchains are kept) |

### espidf: ESP-IDF (idf.py)

| Target | What it does |
|---|---|
| doctor | Checks ESP-IDF and its tools, the sdkconfig, the keys and the ports |
| setup | Installs the pinned ESP-IDF into `~/.toolchains/esp-idf-<ver>` (`install.sh <target>`) |
| update | Lists ESP-IDF releases, or pins `TO=vX.Y` and sets it up |
| check | Build with warnings as errors |
| build | `idf.py -B build/$TARGET -D SDKCONFIG=sdkconfig.$TARGET build` (signed when secure boot is on) |
| flash | Builds, then flashes with esptool; with flash encryption it reads the eFuses first and refuses a half-burned chip |
| erase | `esptool erase_flash` (`CONFIRM=erase`) |
| recover *extra* | The project's recovery hook for a partly burned chip |
| fuse-show *extra* | Prints the eFuse summary (read only) |
| fuse-burn *extra* | Burns `EFUSE='NAME VALUE'`, irreversible (`CONFIRM=fuse`) |
| fuse-lockdown *extra* | Burns the project's lockdown fuse list, irreversible (`CONFIRM=fuse`) |
| monitor | `idf.py monitor` on `PORT`, logged |
| debug | OpenOCD and GDB through idf.py |
| size *extra* | Size report per component |
| partitions *extra* | Prints the partition table (`idf.py partition-table`), or runs `<part>_PARTITIONS` |
| config *extra* | menuconfig for `sdkconfig.$TARGET` |
| keygen *extra* | Creates the Secure Boot v2 key in the secrets repo |
| release | App image to the OTA store as `<ver>/` and `latest/`; `PROMOTE=1` for stable; `CHANNEL=ota` |
| version / clean / distclean | Version from `VERSION`; remove build output |

### pio: PlatformIO

| Target | What it does |
|---|---|
| doctor | Checks pio, `platformio.ini` and the ports |
| setup | Installs the platforms and libraries of `platformio.ini` |
| update | Updates the platforms and libraries within `platformio.ini` |
| check | `pio check` static analysis, then the native host tests |
| test | `pio test -e native` (`TEST=pattern`) |
| build | `pio run -e $PIO_ENV`; without one, every env of `default_envs` |
| flash | `pio run -e <env> -t upload` on `PORT`, for one env (below) |
| erase | `pio run -e <env> -t erase` (`CONFIRM=erase`), for one env |
| monitor | `pio device monitor -e <env>`, logged |
| debug | `pio debug -e <env>` with GDB through the `debug_tool` of `platformio.ini` |
| size / config *extra* | RAM and flash use / menuconfig for ESP-IDF based envs |
| provision-device *extra* | Per-device setup, `SERIAL=`, for one env (exported as `PIO_ENV` to `<part>_PROVISION`) |
| release | Image to the OTA store as `<ver>/` and `latest/`; `CHANNEL=ota` |
| version / clean / distclean | Version; `pio run -t clean`; remove build output |

The env is `PIO_ENV=` from the command line, else `<part>_PIO_ENV` from `make/project.mk`. When neither is
set, build, check, size and clean run every env pio would (`default_envs`). The targets that talk to a board
(flash, erase, monitor, debug, provision-device) need exactly one: they take `PLATFORMIO_DEFAULT_ENVS` or the
`default_envs` of `platformio.ini` (commas, spaces, continuation lines and comments understood), else its
`[env:NAME]` sections, and refuse before running anything when that is more than one, naming the envs and
how to pick. `default_envs = rev3, rev4` is one image per board revision: uploading both to one board is
never what is meant.

### arm-gcc: bare arm-none-eabi (Makefile or CMake, libopencm3, CubeMX export)

| Target | What it does |
|---|---|
| doctor | Checks the cross compiler, the build system, the probe and the ports |
| setup | Checks the cross compiler (installed from the Brewfile) |
| check | Build with warnings as errors, or the part Makefile's `check` target |
| build | CMake, or the part's own Makefile |
| flash | Builds, then flashes with `PROBE=dfu\|stlink\|probe-rs\|openocd` |
| erase / recover *extra* | Whole-chip erase / unlock (`CONFIRM=erase`) |
| monitor / debug | Serial console, logged / GDB on the elf through the probe's GDB server |
| size *extra* | Section sizes of the elf |
| release | Binary to the OTA store as `<ver>/` and `latest/`; `CHANNEL=ota` |
| version / clean / distclean | Version; remove build output and fetched libraries |

### circuitpython: CircuitPython image built in Docker

| Target | What it does |
|---|---|
| doctor | Checks Docker (off: says to open OrbStack), the build image, the board and the `CIRCUITPY` volume |
| setup | Builds the Docker image that builds the pinned CircuitPython |
| check | Lints the Python code |
| build | Builds the CircuitPython firmware image for the board (no `ENV_DEFINES`: the code is Python, with no compile step) |
| flash | Flashes the image with esptool or UF2 |
| erase | Erases the whole flash, `CIRCUITPY` with it (`CONFIRM=erase`) |
| flash-files *extra* | Copies the code only to the `CIRCUITPY` volume |
| monitor | Serial REPL, logged |
| release | Image to the OTA store as `<ver>/` and `latest/`; `CHANNEL=ota` |
| version / clean / distclean | Version; remove build output |

### silabs: Silicon Labs Simplicity SDK and WiseConnect (slt, slc, Simplicity Commander)

| Target | What it does |
|---|---|
| doctor | Checks slt, slc, the pinned SDK, WiseConnect and GNU Arm toolchain (`<part>_GCC`, `12.2.rel1`), the `.slcp`'s `post_build` (`profile: wiseconnect_soc`, which makes the `.rps`; missing: a warning with an OTA bucket), Simplicity Commander (required when the `.slcp` has a post-build, else a warning; the fix it names is `make <part>-setup`), the probe, the signing key and the ports |
| setup | Installs the pinned slt (`<part>_SLT`) into `~/.toolchains/slt-<ver>`, and through it (`slt install slc-cli wiseconnect/<WISECONNECT> commander/<COMMANDER>`: the pinned versions, never the latest) slc, a Java runtime, the GNU Arm toolchain, the Simplicity SDK (`<part>_SDK`), WiseConnect (`<part>_WISECONNECT`) and Simplicity Commander (`<part>_COMMANDER`, `1.25.0`; empty: none) into `~/.silabs/slt`, then `slc signature trust` on the SDK and WiseConnect. A part already set up still gets Commander when none is found. The kind's Commander is `SILABS_COMMANDER`, else `commander` on `PATH`, else `SILABS_COMMANDER_PATHS`, else slt's (`Commander.app/Contents/MacOS/commander` on macOS). slt's packages are not in the toolchain ledger: teardown and prune leave them |
| update | Shows the pinned slt and SDK versions, or pins `TO= [SDK=] [WISECONNECT=]` in `make/project.mk` and sets them up |
| check | `slc generate` and the generated makefile with `-Werror`, into `build/check-<board>`; without Simplicity Commander the post-build (the `.rps`) is skipped with a warning. Then the host unit tests, as `test` (1.21) |
| test | Host unit tests: `make` in `<dir>/test/` (else `<dir>/tests/`) when it has a Makefile, with the Mac's `cc` (`<part>_TEST_CC`) and `BUILD_DIR=<dir>/build/test`; none: "no host tests", exit 0 |
| build | `slc generate --overwrite-all` (a makefile project; `<part>_SLC_OVERWRITE := 0` leaves the flag out) into `build/<board>` for `<part>_BOARD` (`brd4338a`, spaces stripped), no `--toolchain` (WiseConnect brings its own `toolchain_gcc`), then make with the pinned toolchain and `POST_BUILD_EXE=<Simplicity Commander>`: the `.slcp`'s `post_build: profile: wiseconnect_soc` makes the `.rps` (no post-build: no `.rps`; a post-build without Commander: refuses); signs the `.rps` with the key `silabs-m4` when `<part>_SIGN := 1` (Touch ID) |
| flash | Builds, then flashes with `PROBE=commander` (Simplicity Commander, the default) or `jlink` (`NOBUILD=1` skips the build) |
| erase | Mass erase with Simplicity Commander (`CONFIRM=erase`) |
| monitor | Serial console on the kit's J-Link VCOM port (or `PORT`), logged to `build/monitor.log` |
| debug | GDB on the built image through the J-Link GDB server |
| size *extra* | Section sizes of the built image |
| power *extra* | Commander's energy monitor (AEM) on the kit for `DURATION=` seconds: samples into `build/power.csv`, average, minimum and maximum printed and kept in `build/power.txt` |
| power-live *extra* | The AEM current and voltage streamed at `AEM_RATE_HZ` |
| power-avg *extra* | The average current over `AEM_WINDOW_MS`, from Simplicity Commander |
| keygen *extra* | Creates the SiWx917 M4 image signing key `silabs-m4` (ECDSA P-256) in the secrets repo; never overwrites one |
| release | The `.rps` image to the OTA store as `<ver>/` and `latest/`; `PROMOTE=1` marks it stable; `CHANNEL=ota`. No `.rps` (the `.slcp` has no `post_build`, or the build did not run it): refuses, naming the `.slcp` lines, uploading nothing |
| version / clean / distclean | Version from `VERSION`; remove `build/`, the host test build in `build/test` with it, never a test build elsewhere (distclean keeps the shared slt and SDK) |

## Hardware

### hardware: KiCad 10 (kicad-cli)

| Target | What it does |
|---|---|
| doctor | Checks kicad-cli, the library path variables (or, with `<part>_LIBRARY := local`, the board's own tables) and iBOM, and prints `KICAD_LIBRARY_PROJECT`; warns when KiCad has the board open |
| setup | Checks KiCad's library tables and path variables against `KICAD_LIBRARY_DIR` (unset: the library KiCad's `<prefix>_LIB_DIR` points at, from the `kicad_common.json` of the installed major); `APPLY=1` adds what is missing (after a backup). `<part>_LIBRARY := local`: checks that every entry of the board's `sym-lib-table` and `fp-lib-table` is inside the project (`${KIPRJMOD}`) and present, and writes nothing |
| new *extra* | Starts a board from the template, `NAME=`, `LAYERS=2\|4`, with JLCPCB design rules and stackup |
| check | ERC, and DRC with schematic parity; fails on violations. On macOS kicad-cli runs with a minimal `FONTCONFIG_FILE` (no Homebrew `Fontconfig warning` lines, 1.10). No `*.kicad_pro` yet: `> <part>: not started yet (no *.kicad_pro in <dir>): check skipped`, exit 0 |
| build | Gerbers, drill, positions, BOM, schematic PDF, STEP, WRL and the iBOM into `outputs/`. No `*.kicad_pro` yet: skipped the same way; release refuses |
| ibom *extra* | Interactive HTML BOM into `outputs/` |
| render *extra* | 3D renders of top and bottom into `outputs/` |
| bom-source *extra* | Hands sourcing and pricing to the `bom` skill |
| github-release | The board's GitHub Release (there is no `release` since 1.21): check, build, the JLCPCB fab zip (also `production/<Board>_v<rev>.zip`) and every output attached to the Release. The tag `<part>-v<rev>` comes from bump (since v7) |
| version | Board revision from `VERSION` or the title block |
| clean / distclean | Remove `outputs/`; a board downloads nothing, so both do the same |

`<part>_LIBRARY := local` also makes the scaffold write `library: local` on the part's CI jobs (`hardware.yml` then
checks out no KiCad library), and `ci-setup` skips the KiCad deploy key when every hardware part is local.

### altium: Altium Designer boards (the OutJob's outputs; nothing runs Altium)

| Target | What it does |
|---|---|
| doctor | Checks git-lfs, the layout, that the Altium binaries are in LFS, that the `.PrjPcb` and `.OutJob` are `-text` and that Altium's previews are ignored; names `ALTIUM_LIBRARY_PROJECT` (and where it came from) and warns when the library submodule is missing, not checked out or not at its pinned commit (behind it, or elsewhere), and when its tools are not installed; warns, never fails |
| setup | The shared Altium library (1.4): adds the submodule `ALTIUM_LIBRARY` (default `hardware/altium-library`) from `ALTIUM_LIBRARY_URL` when the project has none (commit `.gitmodules` and it), else `git submodule update --init` when it is not checked out (a checked-out library is never moved); then a venv in `<dir>/.venv` with the library's `tools/requirements.txt` (made again only when that file changes). Without a GitHub owner or `ALTIUM_LIBRARY_PROJECT` it only warns |
| lib-check *extra* | `tools/check.py project <dir>/<Board>.PrjPcb --root <library>` from `<dir>/.venv` (`WARN=1` adds `--warn`); fails on findings, and without the library checked out with the `git submodule update --init -- <ALTIUM_LIBRARY>` command |
| check | The `.PrjPcb` and every document it lists (`DocumentPath=` relative, inside the layout, present; a path into the Altium library, such as its DbLib, is accepted inside or outside the part folder), the layout (`<Board>.PrjPcb .SchDoc .PcbDoc .OutJob` at the root, `sheets/NN-Name.SchDoc` and `.Harness`, `library/<Board>.SchLib .PcbLib`, `library/models/*.step`; no `bom/`: a `bom/` folder left from 1.4 is a warning to remove it, since the BOM is the OutJob's), Markdown docs in `docs/<part>/`, Git LFS on the pointers (`.SchDoc .PcbDoc .SchLib .PcbLib .IntLib .Harness .PrjPcbVariants`, lockable) and the `-text` lines of the `.PrjPcb` and `.OutJob` (CRLF, byte-exact); then lib-check once the library is checked out (a submodule not checked out: a warning, the check skipped); fails on any violation. No `*.PrjPcb` yet: not started |
| layout *extra* | Prints the `git mv` commands and the `DocumentPath=` edits that move the project into the layout; moves nothing |
| build | Verifies the OutJob's outputs in `outputs/` (Gerber or ODB++, drill, pick and place, a BOM CSV `*BOM*.csv`, PDF), renders the Gerbers with gerbv when installed, and writes the fab zip `production/<Board>_v<rev>.zip` |
| bom-source *extra* | Hands the OutJob's BOM (`outputs/**/*BOM*.csv`) to the `bom` skill for sourcing and pricing; without one, says to run the OutJob in Altium first (1.5) |
| github-release | The board's GitHub Release from the outputs here (there is no `release` since 1.21). CI makes none: run `make <part>-github-release FORCE=1` where the outputs are |
| version | Board revision from `VERSION` |
| clean | Removes `outputs/`, which only the OutJob in Altium makes again (`make teardown` never removes it) |

`make <part>-lib-ref` (not in help) prints `path=` and `sha=` of the library's submodule for `altium.yml`, which checks
the library out there at that commit with the deploy key `ALTIUM_LIBRARY_DEPLOY_KEY` when `ALTIUM_LIBRARY_REPO` is set,
and pulls only its symbols and footprints from LFS. `make ci-setup` adds that key to `ALTIUM_LIBRARY_PROJECT` and sets
the variable whenever the project has an altium part.

## Mechanical

### mechanical: FreeCAD models (freecadcmd)

| Target | What it does |
|---|---|
| doctor | Checks freecadcmd (`FREECADCMD`, else on `PATH`, else in FreeCAD.app), git-lfs and that the models are in Git LFS; warns when `share` would miss uv or FreeCAD's window program |
| check | Opens every `*.FCStd` of the part (subfolders too) headless and recomputes it; checks Git LFS; fails on errors. No `*.FCStd` yet: not started |
| build | STEP and STL of every visible body or part into `outputs/build/<file>-<label>.step` / `.stl` |
| print | STL of the parts in the `print` list of `<dir>/share.json`, into `outputs/share/stl/` |
| share | PDF drawings, STL, STEP and pictures into `outputs/share/` (freecadcmd, FreeCAD's window program without a window for the colours, then pyvista and reportlab through uv); works without a `share.json` too. Keys: `mechanical.md` |
| draw | Only with `<part>_DRAW := <command>`: draws the models from a script, with `PART` and `OUT` (`outputs/work/draw`) set |
| github-release | The STEP and STL exports and the `.FCStd` models attached to the GitHub Release (there is no `release` since 1.21) |
| version | Revision from `VERSION` |
| clean / distclean | Remove `outputs/`; nothing is downloaded, so both do the same |

## Cloud and web

Shared by every part that runs something (1.21; cloud-worker, web-pages, laravel-go, docker, go, python, js):

- **stop** stops only what listens on the part's port and belongs to this project (its working directory or command line
  is under the project folder). Anything else on the port is named and left running. Docker parts use `compose down`.
- **Hooks**, declared only when `make/project.mk` sets them: `<part>_GENERATE` (`<part>-generate`),
  `<part>_GENERATE_CHECK` (`<part>-generate-check`, also run by `<part>-check`), `<part>_LOAD_DATA` (`<part>-load-data`;
  `ENV=production` needs `CONFIRM=production`) and `<part>_TEST_E2E` (`<part>-test-e2e`). Each is a command run from the
  project root with `PART`, `ENV` and `PORT` set.
- **`<part>_UI := <folder>`** (cloud-worker, laravel-go, docker, go, python), a JavaScript dashboard the part serves:
  setup installs its packages, check runs its `check` script (else `lint` and `typecheck`), build builds it before the
  part, `<part>-dev-ui` runs its `dev` script, distclean removes its `node_modules`.
- **`<part>_COMPOSE`** (cloud-worker, go, python, js; with `_COMPOSE_PROJECT`, default `<project>-<part>`, and
  `_SERVICES`, default all): `<part>-services` starts them, dev starts them first, stop stops them and keeps the data.
- Every command that needs Docker says to open OrbStack when Docker is off.

### cloud-worker: Cloudflare Worker (wrangler, D1, KV, R2, Queues, Durable Objects)

| Target | What it does |
|---|---|
| setup / doctor | `npm ci` or `pnpm install`; checks the packages and the pinned wrangler, and for a part with Access settings `CF_TOKEN_PERMS` and the `CF_ACCESS_CLIENT_*` rows of `secrets.schema` |
| dev | Applies local D1 migrations, then `wrangler dev` on the part's port with the local secrets in its environment |
| stop | Stops this project's `wrangler dev` on the part's port |
| logs | `wrangler tail` of the deployed Worker in `ENV` |
| status | `ENV=local`: whether the dev server listens, and its URL; else declared bindings (dead-letter queues included) against what exists in `ENV` |
| check / test / format | Typecheck, lint, vitest (`TEST=pattern`); biome formatting when configured |
| build | Bundles with `wrangler deploy --dry-run` into `dist/` |
| deploy | check, build, migrate, `wrangler deploy --env $ENV`, then smoke. A production-only part (no `env.staging`) deploys this way with `ENV=production CONFIRM=production`; its `ENV=staging` is refused. In CI: staging on a push to main (with staging), production on the part's tag |
| smoke | Health check, then `tests/smoke`, against the URL of `ENV` |
| test-remote | `tests/remote` against the deployed `ENV` |
| preview | `wrangler versions upload`, then smoke on the preview URL |
| promote | Deploys to production the code that passed on staging (`CONFIRM=production`); only for parts with staging, by hand (CI deploys production on the tag instead) |
| versions / rollback | Lists deployed versions / rolls `ENV` back to the previous one |
| migrate *extra* | D1 migrations, local or remote by `ENV` |
| seed *extra* | Loads seed SQL into local or staging; production refused |
| provision *extra* | Creates the missing D1, KV, R2 and Queues of `ENV` (consumer queues and dead-letter queues too) and writes their ids back into `wrangler.jsonc` |
| secrets *extra* | Pushes the secrets the schema marks `cf` with `wrangler secret bulk` (`ROTATE=NAME` replaces one) |
| backup *extra* | D1 export and every KV value into an encrypted archive in `~/Backups/<project>/`; R2 bucket info only. **Durable Object storage is not backed up** |
| wipe *extra* | Backs up, then deletes the data and keeps the resources (`CONFIRM=<env>`) |
| destroy *extra* | Backs up, then deletes the Worker and resources of `ENV` (`CONFIRM=<env>`; production also asks you to type the project name). Deleting the Worker deletes its Durable Object storage too |
| access *extra* | Finds or makes the part's Cloudflare Access for `ENV` (1.7): the self-hosted application `<project>-<env>-<part>` on `<part>_ACCESS_HOST` (default: the env's custom domain) and `<part>_ACCESS_PATH`, its Allow policy (`<part>_ACCESS_EMAIL_DOMAINS`, `<part>_ACCESS_EMAILS`, synced every run) and Service Auth policy, the service token (a new one's id and secret into the env's secrets, never shown; `ROTATE=1` a new secret), and `ACCESS_AUD` / `ACCESS_TEAM_DOMAIN` in `env.<ENV>.vars` of `wrangler.jsonc`. `DRY=1` prints the plan. Needs `CF_TOKEN_PERMS := access`; production needs `CONFIRM=production` |
| access-check *extra* | Read only: the health path of `ENV` without the service token is stopped by Access (redirect to `*.cloudflareaccess.com`, 401 or 403), with it gets through |
| reset | Wipes the local D1 and KV state, then migrates and seeds again (`CONFIRM=local`) |
| version | From `VERSION` (bump creates it). The tag `<part>-v<version>` deploys production in CI, then makes the GitHub Release with the CHANGELOG notes only (no files) |
| clean / distclean | Build output / plus installed packages |

Account-level commands, at the root only: `cf-login`, `cf-logout`, `cf-whoami`, `cf-token-check`
(one API token per project, stored in the secrets repo for staging and production; `cf-login` and
`cf-logout` need no `ENV`). `cf-login` opens the dashboard's token form pre-filled with the project name and
the permissions its `wrangler.jsonc` files and its OTA bucket (`OTA_BUCKET`: R2) need, prints the URL, the list and the zones to pick in the form
("Specific zone": the link cannot preset zones), then takes the pasted token (`CF_NO_BROWSER=1` prints only;
`CLOUDFLARE_API_TOKEN` in the environment skips the form). Enter at the account id prompt looks the account up
from the token, account-owned (`cfat_`) tokens included.

Managed bindings: D1, KV, R2 and Queues (producers, the queues consumers read, and their dead-letter
queues) are provisioned, shown by `status`, backed up (D1 and KV data; R2 bucket info) and name-checked by
wipe and destroy. Every other binding (Durable Objects, `send_email`, Workers AI, `unsafe` rate limits,
Workflows, Containers, service bindings, Access) is passed to wrangler on deploy and is not provisioned,
checked or backed up.

### web-pages: static, Astro, Vite or Next export sites (a static-assets Worker on its custom domain; Pages when asked for)

The framework comes from the part's files: `astro.config.mjs`/`.js`/`.ts`/`.cjs` is Astro, `next.config.*` Next,
`vite.config.*` Vite, anything else static. The output folder (`<part>_OUT`) defaults to `<dir>/dist` for Astro and
Vite, `<dir>/out` for Next, `<dir>` for a static site. Package binaries run through the package
manager of the lockfile (npm, pnpm, or Bun since 1.17; a workspace member: the project root's lockfile).

| Target | What it does |
|---|---|
| setup | Installs the site packages |
| dev | Framework dev server (Astro: `astro dev --port <port> --strictPort`), or `wrangler pages dev`, on the part's port |
| stop | Stops this project's dev or serve process on the part's port |
| serve *extra* | `<part>_SERVE`, else the `preview`, `start` or `serve` script of `package.json`, locally with `PORT` |
| check / test / format | Astro: `astro check` when `@astrojs/check` is in the part's `package.json` (else a note that it is skipped); then lint, typecheck, vitest; biome formatting |
| build | Framework build (Astro: `astro build` into `dist/`), or copies the static files into the output folder |
| deploy | check, build, `wrangler pages deploy` to the staging preview branch or to production, then smoke. With a `wrangler.jsonc` without `pages_build_output_dir` in the part dir the site is a static-assets Worker instead: `wrangler deploy --env $ENV` from the part dir (its custom domain the only address with `workers_dev` and `preview_urls` off), and provision has nothing to create. In CI: staging on a push to main, production on the part's tag. A production-only site (`scaffold.sh --production-only`) has no staging CI job |
| smoke / test-remote | Health path and `tests/smoke` / `tests/remote` against `ENV` |
| provision *extra* | Creates the Pages project for `ENV` when missing |
| access / access-check *extra* | As for cloud-worker: the site's Cloudflare Access for `ENV` (`<part>_ACCESS_*`; a Pages site gets no `ACCESS_AUD` vars), and the read-only check that Access guards it |
| doctor | For a site with Access settings: `CF_TOKEN_PERMS` and the `CF_ACCESS_CLIENT_*` rows of `secrets.schema` (1.7) |
| status / versions / logs | `ENV=local`: whether something listens, and the URL; else the Pages project / recent deployments / Pages Functions logs |
| version | From `VERSION` (bump creates it). The tag deploys production in CI, then makes the GitHub Release with the CHANGELOG notes only (no files) |
| clean / distclean | Build output / plus packages |

### laravel-go: a Laravel Go application on Laravel Cloud (1.17)

| Target | What it does |
|---|---|
| setup / doctor | `go mod download` / Go, the `go.laravel.com` module, Docker, the test database setting, the `cloud` CLI and the token row |
| services *extra* | Starts `<part>_SERVICES` (default `postgres`) of the compose file and waits until they are healthy. The compose project is `<part>_COMPOSE_PROJECT` (default `<project>-<part>`); a project that ran the file under another name sets that name to keep its volumes |
| dev / stop | services, then `<part>_DEV_CMD` (default `go run .`) with the local secrets and `PORT` / stops the app and the services, data kept |
| migrate *extra* / reset | `migrate --force` on the local database / removes the compose volumes, starts again and migrates (`CONFIRM=local`) |
| check / test / format | gofmt, `go vet`, `go test -race` / the tests (`TEST=pattern`) / gofmt. `DATABASE_URL` is the test database or nothing, never the shell's or a secret |
| build | The binary into `bin/`, with Laravel Cloud's flags |
| deploy | check, then the pushed HEAD to the environment of `ENV`, waits for it, then smoke. Refuses first without `<part>_URL_<env>`. In CI: staging on a push to main, production on the part's tag |
| promote | deploy to production, only when staging runs HEAD (`CONFIRM=production`) |
| versions / status / logs | Deployments / the environment and its commit (local: the services) / its logs (local: the services') |
| rollback | Says how: Laravel Cloud has no rollback in its CLI or API |
| secrets *extra* / backup *extra* | Sets the `lc` variables of `ENV` / a database snapshot kept on Laravel Cloud |
| provision / wipe / destroy *extra* | Creates what `ENV` is missing on Laravel Cloud / empties staging's database / deletes what `ENV` has there; the last two copy the database to this Mac first (1.18, `standard.md` 4.5) |
| smoke / test-remote | `<part>_HEALTH` (default `/up`), then Go tests in `<dir>/tests/smoke` / `<dir>/tests/remote`, which get `BASE_URL` |
| version / clean | From `VERSION` / removes `bin/` |

`<part>_CI_CHECKED := yes` (1.22): in GitHub Actions `deploy` does not run `check` again. Only for a project whose workflows deploy nothing but a commit that already passed it; from a Mac `deploy` always checks.

## Apps

Every app part has the same per-platform commands, `make <part>-<platform>-<verb>`, for each platform in `<part>_PLATFORMS` (1.21). Only what the kind's tool can do is declared, so `make help` lists exactly what the part has.

| Verb | What it does |
|---|---|
| dev / build | The part's `dev` / `build` for that platform (`DEVICE=` picks where) |
| run | Build and start without the dev server (`MODE=debug\|profile\|release` where the tool has it; default debug) |
| install | Build and install on a device (`DEVICE=`) or copy the app to `<part>_APPS` (default `/Applications`) |
| package | The signed store file, or on a desktop the installers; uploads nothing |
| upload / release | Upload what package made / package then upload: `CHANNEL=` and `CONFIRM=production` |
| logs / boot / setup | Follow the log / start a simulator or emulator / build tools (`android-setup`) |

`CHANNEL=testflight` is iOS (and macOS for app-xcode); `play` or `ota` is Android (app-flutter: `play` only). `<part>-release` needs it too. `<part>-stop` stops only what this part's `dev` started. `<part>-android-pair PAIR=host:port` pairs a phone.

| Kind | Default `<part>_PLATFORMS` | Allowed | Notes |
|---|---|---|---|
| app-flutter | `ios android` | macos ios android linux windows | install: ios, android, macos; upload and release: ios, android |
| app-tauri | `macos`, plus `ios` / `android` when `src-tauri/gen/apple` / `gen/android` exist | macos ios android linux windows | install and logs: macos, ios, android; upload and release: ios, android |
| app-electron | `macos` | macos linux windows | install and logs: macos; no store upload |
| app-xcode | `<part>_PLATFORM` (`ios`, or `macos`) | that one | a Mac part has package, upload and release only with `<part>_ASC_KEY_ID` |
| app-android | `android` | android | |

### app-flutter

| Target | What it does |
|---|---|
| setup / doctor | `flutter pub get`, `pod install` / `flutter doctor` |
| dev | `flutter run` with hot reload on `DEVICE`; `TARGET=ios\|android` without `DEVICE` takes the first such device |
| check / test / format | `dart format` check, `flutter analyze`, `flutter test` / `dart format`; only the part's own Dart files (git: tracked and new, not ignored), never `build/` or `.dart_tool/` (1.9) |
| build | `TARGET=apk\|appbundle\|ios\|macos\|linux\|web`, release mode |
| release | `CHANNEL=testflight` with `TARGET=ios`: `flutter build ios --config-only`, then `make/bin/store-ios.sh --no-upload` (`xcodebuild archive` and `-exportArchive` with `-allowProvisioningUpdates` and the App Store Connect key: automatic signing) and `altool --upload-app`. `CHANNEL=play` with `TARGET=appbundle` (default): the bundle signed with `keys/android-upload-keystore` when the secrets hold it, then `fastlane supply` to the track `TRACK` (internal) without metadata. Both add `<part>_STORE_ARGS`. `CONFIRM=production`. In CI on the part's tag with `<part>_STORE` (1.10) |
| android-setup | `android sdk install` of `<part>_ANDROID_PACKAGES` (default `platform-tools`) into `ANDROID_HOME`, else the deprecated `sdkmanager`; `flutter config --android-sdk` (1.10) |
| stop / devices *extra* | Stops this part's `flutter run` / lists devices and emulators |
| logs | App log from the Android device or the iOS simulator |
| version / clean / distclean | From `pubspec.yaml`; `flutter clean` |

### app-tauri

| Target | What it does |
|---|---|
| doctor | cargo with clippy and rustfmt (mise pins `rust = { version = "...", components = "clippy,rustfmt" }`), and the part's package manager |
| setup | Front-end packages and Rust crates |
| dev | `tauri dev` for `TARGET=host\|ios\|android` |
| check / test / format | `svelte-kit sync` (SvelteKit) then svelte-check, and `cargo clippy -D warnings` / cargo and vitest tests / `cargo fmt` |
| build | `TARGET=host\|ios\|android\|linux` (Linux in Docker, with pnpm when the part has `pnpm-lock.yaml`), `BUNDLE=apk\|aab` for Android |
| release | `CHANNEL=testflight` for iOS, `play` or `ota` (R2) for Android (`CONFIRM=production`, checked before the build) |
| logs / version / clean / distclean | Device log; version from `tauri.conf.json`; build output |

### app-electron: Electron (1.17)

| Target | What it does |
|---|---|
| setup / doctor | The packages, and outside CI Electron's binary when it is missing / node, the package manager, the packages, and whether the binary is there |
| dev / build / script *extra* | The `dev` script / the `build` script, unsigned / any other one, `SCRIPT=<name>`. `<platform>-run` starts the unpacked app in `<part>_OUT`, else builds and runs the `start` script |
| check / test / format | `<part>_CHECK`, else the scripts `check`, or `lint` and `typecheck`; then `test` / `test` with `TEST=pattern` / `format` or `fmt` |
| release-assets | `PLATFORM=`: runs `<part>_DIST` (default the first of `dist`, `make`, `package`), then collects the installers it wrote from `<part>_OUT`. Signed and notarised when the secrets hold the keys, else unsigned with a line that says so. The packager gets no GitHub token, so it never publishes by itself, and its output goes to another folder than `release/<version>/`, where make keeps the release files |
| version / clean / distclean | From `package.json` / the output folders / plus the part's `node_modules` |

### app-xcode: Swift / SwiftUI

| Target | What it does |
|---|---|
| setup | Resolves the Swift packages |
| dev | Builds for the simulator, installs and launches. macos: builds Debug into `<dir>/build/dd`, then `open`s `<part>_PROCESS`.app or runs the tool `<part>_PROCESS`, with `<part>_DEV_ARGS` |
| check / test | SwiftLint (strict, when configured) and a compile check / unit and UI tests on the simulator (macos: on this Mac). `<part>_CHECK_LINT := 0`: check is only what `make/local.mk` adds as its prerequisites (1.15) |
| build | Release build for `TARGET=ios\|macos` (default the part's platform), unsigned |
| archive *extra* | Release archive into `build/`. macos: only with `<part>_ASC_KEY_ID`, as release |
| release | Archive, export and upload to TestFlight with the App Store key (`CHANNEL=testflight CONFIRM=production`). macos: the `.pkg`, only with `<part>_ASC_KEY_ID` (else not in help, and refused) |
| logs / version | Simulator log stream (macos: the unified log of the process `<part>_PROCESS`); marketing version |
| clean / distclean | `xcodebuild clean` on `<dir>/build/dd`, and removes `<dir>/build` / plus `<dir>/DerivedData`; `<dir>/release` stays (distclean 1.15) |

Settings in `make/project.mk` (not `make/local.mk`: they are read before it):

| Setting | Default | Meaning |
|---|---|---|
| `<part>_PLATFORM` | `ios` | `macos`: a Mac app or command line tool (1.15); `TARGET` and `PLATFORM` are then macos unless given (`TARGET=ios` still builds iOS) |
| `<part>_DEST` | `platform=macOS,arch=arm64` | macos only: the xcodebuild destination |
| `<part>_PROCESS` | the scheme | macos only: the product and process name, for dev and logs |
| `<part>_DEV_ARGS` | none | macos only: the arguments dev passes |
| `<part>_CHECK_LINT` | on | `0`: check runs no SwiftLint and no compile check of its own (1.15) |
| `<part>_SCHEME`, `<part>_SIM` | the part name, `iPhone 17 Pro` | the shared scheme; the simulator |
| `<part>_ASC_KEY_ID`, `<part>_ASC_ISSUER` | none | the App Store Connect key, for release |

### app-android: Kotlin / Gradle (phone or Wear OS)

| Target | What it does |
|---|---|
| setup | Checks the Gradle wrapper and fetches dependencies |
| dev | Installs the debug build on `DEVICE` or the emulator and launches it |
| check / test | Gradle lint / local unit tests |
| build | Assembles the APK for `BUILD_TYPE` |
| release | Signed release to the R2 OTA channel (`CHANNEL=ota`: APK and `latest.json`) or to Play (`CHANNEL=play`) (`CONFIRM=production`) |
| android-setup | `android sdk install` of `<part>_ANDROID_PACKAGES` (default `platform-tools`) into `ANDROID_HOME`, else the deprecated `sdkmanager` (1.10) |
| devices *extra* / android-pair / stop | Lists devices / pairs a phone over wireless debugging / force-stops `<part>_APP_ID` on the device |
| logs / version / clean / distclean | adb logcat for the app; `versionName`; Gradle clean and caches |

## Services

### docker: images and compose

| Target | What it does |
|---|---|
| setup / doctor | Creates the buildx builder and, on ghcr.io, logs docker in with gh's token (`make/bin/ghcr.sh`; not in CI) / checks the Docker daemon, buildx, the ghcr.io login, the `write:packages` scope of gh's token, and where `DOCKER_REGISTRY` came from |
| dev / stop / logs / status | `docker compose up` with local secrets in its environment / down (volumes kept) / logs / services |
| services *extra* | Starts `<part>_SERVICES` (default all) of the compose file and waits until they are healthy |
| reset | Removes the compose volumes (`CONFIRM=local`) |
| check | hadolint (when installed) and `docker compose config` |
| build | Multi-arch buildx build for `PLATFORMS`, no push; with the OCI labels `org.opencontainers.image.source` (the repository), `.revision`, `.version` and `.created` |
| release | Needs `CHANNEL=registry` on the make line, for `ENV=staging` too. Builds and pushes to `DOCKER_REGISTRY` (`ghcr.io/<owner>`, the project's owner in lowercase), tagged with the git sha, `ENV`, and `<version>` on the tag `<part>-v<version>`; the labels (and the same annotations on the index) link the package to the repository, so it inherits the repository's access |
| prune-images *extra* | Lists the image's versions in ghcr.io that are untagged or tagged only with git shas and older than `KEEP_DAYS` (30); `CONFIRM=prune` deletes them |
| version | From `VERSION` (bump creates it) |
| clean / distclean | Removes the local image of this commit (the stack and volumes stay) / and the dashboard's packages |

### go

| Target | What it does |
|---|---|
| setup / dev | `go mod download` / runs the service with local secrets |
| stop / status | Stops this project's process on the part's port / whether something listens, and the URL |
| check / test / format | gofmt, `go vet`, `go test -race` / race tests / gofmt |
| build | Binary for this machine into `bin/` |
| release-assets | check, then static binaries for `PLATFORMS` (linux and darwin, amd64 and arm64) with checksums into `dist/`, collected into `release/<version>` |
| version / clean / distclean | From `VERSION` / remove binaries / and the dashboard's packages (never the Go module cache) |

### js: a package or front end run by its own scripts (1.17)

| Target | What it does |
|---|---|
| setup / doctor | The packages, from the part's lockfile or the workspace's / node, the package manager, the packages |
| dev / stop / status | The `dev` script with `PORT` (and `<part>_DEV_ARGS`); the local secrets only with `<part>_DEV_SECRETS := 1` / stops this project's process on that port / whether something listens, and the URL |
| serve *extra* | `<part>_SERVE`, else the `preview`, `start` or `serve` script |
| check / test / test-e2e / format | `<part>_CHECK`, else the scripts `check`, or `lint` and `typecheck`; then `test`. With none of them it fails / `test` with `TEST=pattern` / `test:e2e` / `format` or `fmt` |
| build / script *extra* | The `build` script / any other one, `SCRIPT=<name>` |
| version / clean / distclean | From `VERSION` / `<part>_OUT` (default `dist`) / plus the part's `node_modules` |

`<part>_RELEASED_WITH := <other part>` (1.22) is for a front end or package that goes out inside another part's release, such as the web app a backend serves. The part then has no `version`, `bump`, `github-release` or `release-*` command, no release job and no CHANGELOG: its changes go in the other part's CHANGELOG.

### python

| Target | What it does |
|---|---|
| setup / dev | `uv` virtual environment from `uv.lock` / runs the module with local secrets |
| stop / status | Stops this project's process on the part's port / whether something listens, and the URL |
| check / test / format | ruff format and lint, then pytest / pytest / ruff format and fixes |
| build / release | sdist and wheel into `dist/` / check, build, checksums and upload to PyPI; needs `CHANNEL=pypi CONFIRM=production` |
| version / clean / distclean | From `pyproject.toml` / caches / and the virtual environment |

## Project-wide commands (every project)

| Command | What it does |
|---|---|
| help | Every command, grouped by stage, then by part |
| doctor, setup, update | Base tools (Brewfile, mise, git-lfs, hooks), then every part |
| hooks | Pre-commit hook: gitleaks, LFS check, files over 5 MB |
| dev, stop, status, logs, reset | The local stack, across parts |
| check, test, test-e2e, test-device, format | Across parts |
| build, deploy, smoke, test-remote, preview, promote, versions, rollback, release | Across parts, by `ENV` |
| flash, erase, monitor, debug | On the only firmware part, or `PART=` |
| version / bump `PART= LEVEL=` / github-release `PART=` | Versions of every part / release one part: version, CHANGELOG, commit, tag / its GitHub Release (the tag run does it) |
| cf-login, cf-logout, cf-whoami, cf-token-check | The project's one Cloudflare token (stored for staging and production); cf-login opens the pre-filled token form |
| cf-provision, cf-status, cf-migrate, cf-seed, cf-secrets, cf-backup, cf-wipe, cf-destroy | Cloudflare resources, per environment (cf-provision and cf-status also the project's OTA bucket) |
| lc-login, lc-logout, lc-whoami, lc-provision, lc-status, lc-secrets, lc-backup, lc-wipe, lc-destroy | Laravel Cloud, with a laravel-go part: its one API token, and per environment its resources, status, variables and a database snapshot (1.17; provision, wipe and destroy 1.18) |
| secrets-init, -set, -import, -edit, -list, -check, -keygen, -rotate, -ci, -enroll, -recovery, -add-machine, -remove-machine, -sync, -doctor | The project's encrypted secrets repo: one per GitHub owner, the owner of the project's `origin` (`~/.secrets-<owner>`); secrets-init clones it, or starts it from an empty remote with the Macs' and the recovery recipients |
| ci-lint, ci-status, ci-logs, ci-run | `actionlint`; `gh run list` and `gh run view` on the current branch; `gh workflow run checks.yml` |
| ci-local `JOB=` | One job of `checks.yml` in Docker with `act`; no `JOB` lists them. Partial: the reusable workflows come from the public `CI_TEMPLATES_REPO` with no token (`GITHUB_TOKEN` only for a private one); some steps may not run here |
| ci-setup | Sets up CI once: the CI age key (secrets-ci), the read-only deploy keys (made in ~/.ssh when missing, added to the project's secrets repo, the KiCad library `KICAD_LIBRARY_PROJECT` unless every hardware part is `<part>_LIBRARY := local`, and with an altium part the Altium library `ALTIUM_LIBRARY_PROJECT`), their repo secrets, and the variables SECRETS_REPO (owner/name of SECRETS_REMOTE), KICAD_LIBRARY_REPO and ALTIUM_LIBRARY_REPO; warns only when `CI_TEMPLATES_REPO` is not public (it then needs Settings > Actions > General > Access); safe to run again; no values |
| ci-setup-help | Prints the commands ci-setup runs, for you to run by hand; no values |
| clean, distclean | Build output / plus project-local dependencies |
