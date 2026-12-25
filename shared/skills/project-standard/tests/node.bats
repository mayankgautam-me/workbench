#!/usr/bin/env bats
bats_require_minimum_version 1.5.0
# The JavaScript side of 1.17: the package manager from the lockfile (npm, pnpm, Bun) and workspaces in common.mk, the setup
# stamp, the kinds js and app-electron, Bun under cloud-worker and web-pages, and the scaffold and audit of both kinds.
# Every package manager is a stub that records one line per call in $STUB_LOG/pm.log; nothing is installed, no network.
#   line format:  <tool> @<folder under the project root, . for the root> [arg] [arg] ... PORT=<PORT> CI=<CI>

load helpers

setup() {
  std_setup_env
  R="$(cd "$BATS_TEST_TMPDIR" && pwd -P)"
  P="$R/proj"
  export PROJ="$P"
  stub_pms
  unset TEST SCRIPT NOBUILD PLATFORM
}

# --- helpers -----------------------------------------------------------------------------------

# One stub for npm, pnpm, bun, bunx and npx. FAIL_ON in $STUB_LOG/fail makes a call whose arguments contain it exit 1.
# $STUB_LOG/files.<script> (one path per line) is what `run <script>` writes into the current folder, as a build does.
stub_pms() {
  local n
  for n in npm pnpm bun bunx npx; do
    cat >"$STUBS/$n" <<'EOF'
#!/bin/bash
n=${0##*/}
rel=$(pwd -P)
rel=${rel#"$PROJ"}
rel=${rel#/}
[ -n "$rel" ] || rel=.
{
  printf '%s @%s' "$n" "$rel"
  for a in "$@"; do printf ' [%s]' "$a"; done
  printf ' PORT=%s CI=%s\n' "${PORT:-}" "${CI:-}"
} >>"$STUB_LOG/pm.log"
if [ -s "$STUB_LOG/fail" ] && case " $* " in *"$(cat "$STUB_LOG/fail")"*) true ;; *) false ;; esac; then exit 1; fi
for a in "$@"; do
  if [ -f "$STUB_LOG/files.$a" ]; then
    while IFS= read -r f; do mkdir -p "$(dirname "$f")"; : >"$f"; done <"$STUB_LOG/files.$a"
  fi
done
exit 0
EOF
    chmod +x "$STUBS/$n"
  done
}

pmlog() { cat "$STUB_LOG/pm.log" 2>/dev/null || true; }

# has_pm REGEX / has_pmF TEXT: a call in the log matches; when none does, the log is printed
has_pm() {
  pmlog | grep -Eq -- "$1" && return 0
  echo "no call matching $1; the calls were:" >&2
  pmlog >&2
  return 1
}
has_pmF() {
  pmlog | grep -qF -- "$1" && return 0
  echo "no call containing $1; the calls were:" >&2
  pmlog >&2
  return 1
}

# no_pm_line REGEX: fail when a call matching REGEX was made (a bare `! grep` does not fail a bats test)
no_pm_line() {
  if pmlog | grep -Eq -- "$1"; then
    echo "unexpected call matching $1:" >&2
    pmlog >&2
    return 1
  fi
}

# pkg DIR 'json': DIR/package.json
pkg() {
  mkdir -p "$1"
  printf '%s\n' "$2" >"$1/package.json"
}

# mknode 'project.mk lines' : a project with the kinds js, app-electron, cloud-worker and web-pages available
mknode() {
  mkproject "$P" "PROJECT := demo
$1"
  local k
  for k in js app-electron cloud-worker web-pages; do cp "$STD_TEMPLATES/kinds/$k.mk" "$P/make/kinds/"; done
  cd "$P"
}

# older/newer FILE: set the modification time well in the past or in the future
older() { touch -t 202001010000 "$@"; }
newer() { touch -t 203001010000 "$@"; }

SCRIPTS_ALL='{"name":"web","scripts":{"dev":"x","check":"x","lint":"x","typecheck":"x","test":"x","build":"x","format":"x"}}'

# --- the package manager from the lockfile -------------------------------------------------------

@test "the lockfile picks the package manager: npm, pnpm, Bun (bun.lock and bun.lockb)" {
  mknode 'PARTS := a:js:a b:js:b c:js:c d:js:d e:js:e'
  local x
  for x in a b c d e; do pkg "$x" "$SCRIPTS_ALL"; done
  : >a/package-lock.json
  : >b/pnpm-lock.yaml
  : >c/bun.lock
  : >d/bun.lockb
  # no lockfile anywhere: npm runs the scripts, pnpm installs (as before 1.17)
  for x in a b c d e; do run make "$x-check"; [ "$status" -eq 0 ]; done
  run make --no-print-directory -n a-setup
  [[ "$output" == *"npm ci"* ]]
  run make --no-print-directory -n b-setup
  [[ "$output" == *"pnpm install"* ]]
  run make --no-print-directory -n c-setup
  [[ "$output" == *"bun install --frozen-lockfile"* ]]
  run make --no-print-directory -n d-setup
  [[ "$output" == *"bun install --frozen-lockfile"* ]]
  run make --no-print-directory -n e-setup
  [[ "$output" == *"pnpm install"* ]]
  has_pm '^npm @a \[run\] \[check\]'
  has_pm '^pnpm @b \[run\] \[check\]'
  has_pm '^bun @c \[run\] \[check\]'
  has_pm '^bun @d \[run\] \[check\]'
  has_pm '^npm @e \[run\] \[check\]'
}

@test "the install of each package manager runs in the part's folder and leaves the setup stamp" {
  mknode 'PARTS := a:js:a b:js:b c:js:c'
  local x
  for x in a b c; do pkg "$x" "$SCRIPTS_ALL"; done
  : >a/package-lock.json
  : >b/pnpm-lock.yaml
  : >c/bun.lock
  run make a-setup b-setup c-setup
  [ "$status" -eq 0 ]
  has_pm '^npm @a \[ci\]'
  has_pm '^pnpm @b \[install\]'
  has_pm '^bun @c \[install\] \[--frozen-lockfile\]'
  for x in a b c; do [ -f "$x/node_modules/.std-setup" ]; done
}

@test "a failed install leaves no stamp, so the next command installs again" {
  mknode 'PARTS := a:js:a'
  pkg a "$SCRIPTS_ALL"
  : >a/bun.lock
  printf 'install' >"$STUB_LOG/fail"
  run make a-setup
  [ "$status" -ne 0 ]
  [ ! -e a/node_modules/.std-setup ]
}

@test "a workspace member without a lockfile uses the lockfile and the install of the project root" {
  mknode 'PARTS := app:js:packages/app'
  pkg . '{"name":"root","private":true,"workspaces":["packages/*"]}'
  : >bun.lock
  pkg packages/app "$SCRIPTS_ALL"
  run make app-setup
  [ "$status" -eq 0 ]
  # one install at the root; the member's folder gets no node_modules
  has_pm '^bun @\. \[install\] \[--frozen-lockfile\]'
  [ -f node_modules/.std-setup ]
  [ ! -e packages/app/node_modules ]
  : >"$STUB_LOG/pm.log"
  run make app-check
  [ "$status" -eq 0 ]
  has_pm '^bun @packages/app \[run\] \[check\]'
  no_pm_line 'install'
}

@test "a pnpm-workspace.yaml makes the project root's pnpm-lock.yaml the member's lockfile" {
  mknode 'PARTS := app:js:packages/app'
  printf 'packages:\n  - packages/*\n' >pnpm-workspace.yaml
  : >pnpm-lock.yaml
  pkg packages/app "$SCRIPTS_ALL"
  run make app-setup
  [ "$status" -eq 0 ]
  has_pm '^pnpm @\. \[install\]'
  : >"$STUB_LOG/pm.log"
  run make app-build
  has_pm '^pnpm @packages/app \[run\] \[build\]'
}

@test "the lockfile at the root counts only for a workspace: another part keeps its own default" {
  mknode 'PARTS := app:js:packages/app'
  pkg . '{"name":"root","private":true}'
  : >bun.lock
  pkg packages/app "$SCRIPTS_ALL"
  run make --no-print-directory -n app-setup
  [[ "$output" != *"bun install"* ]]
  [[ "$output" == *"pnpm install"* ]]
  run make app-build
  [ "$status" -eq 0 ]
  has_pm '^npm @packages/app \[run\] \[build\]'
}

@test "a member that has its own lockfile keeps it, also inside a workspace" {
  mknode 'PARTS := app:js:packages/app'
  pkg . '{"name":"root","private":true,"workspaces":["packages/*"]}'
  : >bun.lock
  pkg packages/app "$SCRIPTS_ALL"
  : >packages/app/pnpm-lock.yaml
  run make app-setup
  [ "$status" -eq 0 ]
  has_pm '^pnpm @packages/app \[install\]'
  [ -f packages/app/node_modules/.std-setup ]
}

@test "the workspace's install is not repeated for the next member while it is newer than every input" {
  mknode 'PARTS := one:js:packages/one two:js:packages/two'
  pkg . '{"name":"root","private":true,"workspaces":["packages/*"]}'
  : >bun.lock
  pkg packages/one "$SCRIPTS_ALL"
  pkg packages/two "$SCRIPTS_ALL"
  run make one-setup two-setup
  [ "$status" -eq 0 ]
  [ "$(pmlog | grep -c '^bun @\. \[install\]')" -eq 1 ]
  [[ "$output" == *"two: the workspace's packages are up to date"* ]]
}

@test "a member's own package.json changed after the root install installs again" {
  mknode 'PARTS := one:js:packages/one'
  pkg . '{"name":"root","private":true,"workspaces":["packages/*"]}'
  : >bun.lock
  pkg packages/one "$SCRIPTS_ALL"
  run make one-setup
  [ "$status" -eq 0 ]
  older node_modules/.std-setup
  older package.json bun.lock
  newer packages/one/package.json
  : >"$STUB_LOG/pm.log"
  run make one-setup
  [ "$status" -eq 0 ]
  has_pm '^bun @\. \[install\]'
}

# --- setup on demand: the stamp ------------------------------------------------------------------

@test "a command on a part that was never set up installs first, then runs; the second command does not install" {
  mknode 'PARTS := web:js:web'
  pkg web "$SCRIPTS_ALL"
  : >web/bun.lock
  run make web-check
  [ "$status" -eq 0 ]
  [[ "$output" == *"web: not set up yet, running make web-setup first"* ]]
  first_install=$(pmlog | grep -n '^bun @web \[install\]' | head -n 1 | cut -d: -f1)
  first_run=$(pmlog | grep -n '^bun @web \[run\]' | head -n 1 | cut -d: -f1)
  [ -n "$first_install" ] && [ -n "$first_run" ] && [ "$first_install" -lt "$first_run" ]
  : >"$STUB_LOG/pm.log"
  run make web-check
  [ "$status" -eq 0 ]
  no_pm_line 'install'
}

@test "a lockfile or package.json newer than the stamp makes the part not ready" {
  mknode 'PARTS := web:js:web'
  pkg web "$SCRIPTS_ALL"
  : >web/pnpm-lock.yaml
  run make web-setup
  [ "$status" -eq 0 ]
  : >"$STUB_LOG/pm.log"
  run make web-build
  no_pm_line 'install'
  touch -t 202001010000 web/node_modules/.std-setup web/package.json
  touch -t 202101010000 web/pnpm-lock.yaml
  run make web-build
  [ "$status" -eq 0 ]
  has_pm '^pnpm @web \[install\]'
  : >"$STUB_LOG/pm.log"
  # and once more: the install made a new stamp
  run make web-build
  no_pm_line 'install'
}

@test "an install made by hand counts: npm's .package-lock.json and pnpm's .modules.yaml are stamps too" {
  mknode 'PARTS := a:js:a b:js:b'
  pkg a "$SCRIPTS_ALL"
  pkg b "$SCRIPTS_ALL"
  : >a/package-lock.json
  : >b/pnpm-lock.yaml
  mkdir -p a/node_modules b/node_modules
  : >a/node_modules/.package-lock.json
  : >b/node_modules/.modules.yaml
  older a/package-lock.json a/package.json b/pnpm-lock.yaml b/package.json
  run make a-build b-build
  [ "$status" -eq 0 ]
  no_pm_line 'install|ci'
}

@test "a part without a package.json is ready, so a command does not install first; its check then says what is missing" {
  mknode 'PARTS := web:js:web'
  mkdir -p web
  : >web/bun.lock
  run make web-check
  [ "$status" -ne 0 ]
  [[ "$output" == *"none of the scripts"* ]]
  no_pm_line 'install'
  [ ! -e web/node_modules ]
}

@test "the root verbs fan out to the parts and each part is set up on its own" {
  mknode 'PARTS := a:js:a b:js:b'
  pkg a "$SCRIPTS_ALL"
  pkg b "$SCRIPTS_ALL"
  : >a/bun.lock
  : >b/package-lock.json
  run make setup
  [ "$status" -eq 0 ]
  has_pm '^bun @a \[install\]'
  has_pm '^npm @b \[ci\]'
}

# --- kind js ---------------------------------------------------------------------------------------

@test "js check runs check then test when package.json has check, with CI=1, and says what it runs" {
  mknode 'PARTS := web:js:web'
  pkg web "$SCRIPTS_ALL"
  : >web/bun.lock
  run make web-check
  [ "$status" -eq 0 ]
  [[ "$output" == *"> web: check"* && "$output" == *"> web: test"* ]]
  has_pm '^bun @web \[run\] \[check\] PORT= CI=1$'
  has_pm '^bun @web \[run\] \[test\] PORT= CI=1$'
  no_pm_line '\[lint\]|\[typecheck\]'
}

@test "js check without a check script runs lint, typecheck and test, skipping silently a missing one of them" {
  mknode 'PARTS := web:js:web'
  pkg web '{"scripts":{"lint":"x","test":"x"}}'
  : >web/pnpm-lock.yaml
  run make web-check
  [ "$status" -eq 0 ]
  has_pm '^pnpm @web \[run\] \[lint\]'
  has_pm '^pnpm @web \[run\] \[test\]'
  no_pm_line '\[typecheck\]'
}

@test "js check fails when none of its scripts exists: a gate that runs nothing is not a gate" {
  mknode 'PARTS := web:js:web'
  pkg web '{"scripts":{"build":"x"}}'
  run make web-check
  [ "$status" -ne 0 ]
  [[ "$output" == *"none of the scripts"* ]]
  no_pm_line '\[run\]'
}

@test "js check fails when the script it is told to run does not exist, and runs nothing before the missing one" {
  mknode 'PARTS := web:js:web
web_CHECK := lint nosuch test'
  pkg web '{"scripts":{"lint":"x","test":"x"}}'
  run make web-check
  [ "$status" -ne 0 ]
  [[ "$output" == *"web_CHECK names nosuch"* ]]
  no_pm_line '\[test\]'
}

@test "js check stops at the first failing script and fails" {
  mknode 'PARTS := web:js:web'
  pkg web "$SCRIPTS_ALL"
  printf 'run check' >"$STUB_LOG/fail"
  run make web-check
  [ "$status" -ne 0 ]
  no_pm_line '\[test\]'
}

@test "js test: npm gets -- before the flag of TEST=, pnpm and Bun do not; no test script is a note" {
  mknode 'PARTS := a:js:a b:js:b c:js:c'
  pkg a "$SCRIPTS_ALL"
  pkg b "$SCRIPTS_ALL"
  pkg c '{"scripts":{"build":"x"}}'
  : >a/package-lock.json
  : >b/bun.lock
  run make a-test b-test TEST=somename
  [ "$status" -eq 0 ]
  has_pm '^npm @a \[run\] \[test\] \[--\] \[-t\] \[somename\]'
  has_pm '^bun @b \[run\] \[test\] \[-t\] \[somename\]'
  run make c-test
  [ "$status" -eq 0 ]
  [[ "$output" == *"no test script"* ]]
}

@test "js test passes TEST= as one argument: shell metacharacters in it are not executed" {
  mknode 'PARTS := web:js:web'
  pkg web "$SCRIPTS_ALL"
  : >web/bun.lock
  run make web-test "TEST=x; touch $R/pwned-test; \$\$(touch $R/pwned-sub) \`touch $R/pwned-tick\` 'q\" z"
  [ "$status" -eq 0 ]
  [ ! -e "$R/pwned-test" ] && [ ! -e "$R/pwned-sub" ] && [ ! -e "$R/pwned-tick" ]
  has_pmF "[-t] [x; touch $R/pwned-test; \$(touch $R/pwned-sub) \`touch $R/pwned-tick\` 'q\" z]"
}

@test "js script passes SCRIPT= as one argument: shell metacharacters in it are not executed; it is required" {
  mknode 'PARTS := web:js:web'
  pkg web "$SCRIPTS_ALL"
  : >web/bun.lock
  run make web-script
  [ "$status" -ne 0 ]
  [[ "$output" == *"SCRIPT= is required"* ]]
  no_pm_line '\[run\]'
  run make web-script "SCRIPT=build; touch $R/pwned-script; \$\$(touch $R/pwned-sub) \`touch $R/pwned-tick\` 'q\" z"
  [ ! -e "$R/pwned-script" ] && [ ! -e "$R/pwned-sub" ] && [ ! -e "$R/pwned-tick" ]
  has_pmF "bun @web [run] [build; touch $R/pwned-script; \$(touch $R/pwned-sub) \`touch $R/pwned-tick\` 'q\" z]"
  # the old name is gone
  : >"$STUB_LOG/pm.log"
  run make web-run SCRIPT=build
  [ "$status" -ne 0 ]
  no_pm_line '\[run\]'
}

@test "js dev: only locally, PORT is PORT_BASE plus the offset, the dev args follow (npm: after --)" {
  mknode 'PARTS := a:js:a b:js:b
PORT_BASE := 8100
a_PORT_OFFSET := 3
a_DEV_ARGS = --port $(a_PORT)'
  pkg a "$SCRIPTS_ALL"
  pkg b "$SCRIPTS_ALL"
  : >a/package-lock.json
  : >b/bun.lock
  run make a-dev b-dev
  [ "$status" -eq 0 ]
  has_pm '^npm @a \[run\] \[dev\] \[--\] \[--port\] \[8103\] PORT=8103'
  has_pm '^bun @b \[run\] \[dev\] PORT=8100'
  : >"$STUB_LOG/pm.log"
  run make a-dev ENV=staging
  [ "$status" -ne 0 ]
  [[ "$output" == *"a-dev runs locally"* ]]
  no_pm_line '\[dev\]'
}

@test "js dev runs without the secrets unless <part>_DEV_SECRETS=1, then under secrets.sh exec --env local" {
  mknode 'PARTS := web:js:web'
  pkg web "$SCRIPTS_ALL"
  : >web/bun.lock
  stub_cmd secrets-stub 'true'
  printf '#!/bin/bash\necho "secrets $*" >>"$STUB_LOG/secrets.log"\nif [ "$1" = exec ]; then while [ "$1" != -- ]; do shift; done; shift; exec "$@"; fi\n' >make/bin/secrets.sh
  run make web-dev
  [ "$status" -eq 0 ]
  [ ! -e "$STUB_LOG/secrets.log" ]
  run make web-dev web_DEV_SECRETS=1
  [ "$status" -eq 0 ]
  grep -q '^secrets exec .*--env local' "$STUB_LOG/secrets.log"
  pmlog | tail -n 1 | grep -q '^bun @web \[run\] \[dev\] PORT=8000'
}

@test "js build, format and e2e: the script of that name, or a note that there is none" {
  mknode 'PARTS := web:js:web'
  pkg web '{"scripts":{"build":"x","fmt":"x","test:e2e":"x"}}'
  : >web/pnpm-lock.yaml
  run make web-build web-format web-test-e2e
  [ "$status" -eq 0 ]
  has_pm '^pnpm @web \[run\] \[build\]'
  has_pm '^pnpm @web \[run\] \[fmt\]'
  has_pm '^pnpm @web \[run\] \[test:e2e\]'
  pkg web '{"scripts":{}}'
  : >"$STUB_LOG/pm.log"
  run make web-build web-format web-test-e2e
  [ "$status" -eq 0 ]
  [[ "$output" == *"no build script"* && "$output" == *"no format script"* && "$output" == *"no test:e2e script"* ]]
  no_pm_line '\[run\]'
}

@test "js clean removes the build folders of <part>_OUT inside the part, and refuses one that points outside it" {
  mknode 'PARTS := web:js:web
web_OUT := dist build'
  pkg web "$SCRIPTS_ALL"
  mkdir -p web/dist web/build web/keep
  : >web/dist/a
  run make web-clean
  [ "$status" -eq 0 ]
  [ ! -e web/dist ] && [ ! -e web/build ] && [ -d web/keep ]
  local bad
  for bad in '../proj' '/tmp' '.' 'a/../..'; do
    mkdir -p web/dist
    run make web-clean "web_OUT=$bad"
    [ "$status" -ne 0 ]
    [[ "$output" == *"is not a folder inside web"* ]]
    [ -d web/dist ] && [ -f web/package.json ]
  done
  [ -d "$P/make" ]
}

@test "js <part>_TEST_E2E replaces the test:e2e script" {
  mknode 'PARTS := web:js:web
web_TEST_E2E := echo "e2e $$PART" >>e2e.log'
  pkg web '{"scripts":{"test:e2e":"x"}}'
  : >web/bun.lock
  run make web-test-e2e
  [ "$status" -eq 0 ]
  grep -qx 'e2e web' e2e.log
  no_pm_line '\[test:e2e\]'
}

@test "js distclean also removes node_modules of the part" {
  mknode 'PARTS := web:js:web'
  pkg web "$SCRIPTS_ALL"
  mkdir -p web/node_modules/x web/dist
  run make web-distclean
  [ "$status" -eq 0 ]
  [ ! -e web/node_modules ] && [ ! -e web/dist ]
}

@test "js doctor reads only: it names the package manager of the lockfile, and the missing one" {
  mknode 'PARTS := web:js:web'
  pkg web "$SCRIPTS_ALL"
  : >web/bun.lock
  run make web-doctor
  [[ "$output" == *"web: bun"* ]]
  [ "$status" -eq 0 ]
  rm -f "$STUBS/bun"
  run env PATH="$STUBS:/usr/bin:/bin:$(dirname "$(command -v node)")" make web-doctor
  [ "$status" -ne 0 ]
  [[ "$output" == *"bun not found"* ]]
  [ ! -e web/node_modules ]
}

@test "js version is none until the first bump, which writes <dir>/VERSION; the Release has notes and no files" {
  mknode 'PARTS := web:js:web'
  pkg web "$SCRIPTS_ALL"
  git init -q -b main .
  git init -q --bare -b main "$R/remote.git"
  git remote add origin "$R/remote.git"
  printf '# Changelog\n\n## [Unreleased]\n\n### Added\n\n- a thing\n' >web/CHANGELOG.md
  git add -A && git commit -qm start
  run make web-version
  [[ "$output" == *"none yet"* ]]
  run make web-bump LEVEL=minor
  [ "$status" -eq 0 ]
  [ "$(cat web/VERSION)" = 0.1.0 ]
  git tag | grep -qx 'web-v0.1.0'
  run make web-version
  [[ "$output" == *"web 0.1.0"* ]]
  run make web-release-assets
  [ "$status" -eq 0 ]
  [[ "$output" == *"no release files"* ]]
  [ ! -d web/release ]
}

# --- kind app-electron -----------------------------------------------------------------------------

# elpkg SCRIPT...: desk/package.json with one key per line, as npm writes it (release.sh reads the version line by line)
elpkg() {
  local s sep='' body=''
  for s in "$@"; do body="$body$sep    \"$s\": \"x\""; sep=$',\n'; done
  printf '{\n  "name": "desk",\n  "version": "1.2.0",\n  "scripts": {\n%s\n  }\n}\n' "$body" >"$P/${EL_DIR:-desk}/package.json"
}

# uname_is NAME: the host is NAME for the scripts (macOS and Linux and Git Bash builds can then all be tested here)
uname_is() {
  stub_cmd uname 'if [ "$1" = -s ]; then echo '"$1"'; else exec /usr/bin/uname "$@"; fi'
}

mkelectron() {
  mknode "PARTS := desk:app-electron:desk
$1"
  mkdir -p desk
  elpkg dev lint typecheck test build dist
  : >desk/bun.lock
  mkdir -p desk/release
}

@test "electron check, test, build and script use the lockfile's package manager like js; build is unsigned" {
  mkelectron ''
  run make desk-check
  [ "$status" -eq 0 ]
  has_pm '^bun @desk \[run\] \[lint\]'
  has_pm '^bun @desk \[run\] \[typecheck\]'
  has_pm '^bun @desk \[run\] \[test\] PORT= CI=1'
  run make desk-build
  [ "$status" -eq 0 ]
  has_pm '^bun @desk \[run\] \[build\]'
  run make desk-script "SCRIPT=dist; touch $R/pwned \$\$(touch $R/pwned2)"
  [ ! -e "$R/pwned" ] && [ ! -e "$R/pwned2" ]
  has_pmF "bun @desk [run] [dist; touch $R/pwned \$(touch $R/pwned2)]"
}

@test "electron dev runs locally only" {
  mkelectron ''
  run make desk-dev ENV=production
  [ "$status" -ne 0 ]
  [[ "$output" == *"desk-dev runs locally"* ]]
  no_pm_line '\[dev\]'
  run make desk-dev
  [ "$status" -eq 0 ]
  has_pm '^bun @desk \[run\] \[dev\]'
}

@test "electron doctor warns when electron's own binary was not downloaded (Bun skips its postinstall)" {
  mkelectron ''
  mkdir -p desk/node_modules/electron
  run make desk-doctor
  [[ "$output" == *"the Electron binary is not downloaded"* ]]
  [[ "$output" == *"trustedDependencies"* ]]
  mkdir -p desk/node_modules/electron/dist
  run make desk-doctor
  [[ "$output" != *"the Electron binary is not downloaded"* ]]
}

@test "electron setup downloads Electron's binary when it is missing, but not in CI" {
  mkelectron ''
  mkdir -p desk/node_modules/electron
  echo 'require("fs").mkdirSync("dist")' >desk/node_modules/electron/install.js
  CI=true run make desk-setup
  [ "$status" -eq 0 ]
  [ ! -d desk/node_modules/electron/dist ]
  run env -u CI make desk-setup
  [ "$status" -eq 0 ]
  [ -d desk/node_modules/electron/dist ]
}

@test "electron platform commands: package runs the installer script; run opens the unpacked app; old run is gone" {
  mkelectron ''
  uname_is Darwin
  stub_cmd open 'echo "open $*" >>"$STUB_LOG/open.log"'
  build_files dist release/Desk-1.2.0.dmg
  run make desk-macos-package
  [ "$status" -eq 0 ]
  [[ "$output" == *"desk: the macos files are in desk/release/<version>"* ]] || false
  has_pm '^bun @desk \[run\] \[dist\]'
  mkdir -p desk/release/mac-arm64/Desk.app
  run make desk-macos-run
  [ "$status" -eq 0 ]
  grep -qx 'open release/mac-arm64/Desk.app' "$STUB_LOG/open.log" || false
  uname_is Linux
  mkdir -p desk/release/linux-unpacked
  printf '#!/bin/bash\necho ran >>"$STUB_LOG/open.log"\n' >desk/release/linux-unpacked/desk
  chmod +x desk/release/linux-unpacked/desk
  run make desk-linux-run desk_PLATFORMS=linux
  [ "$status" -eq 0 ]
  grep -qx ran "$STUB_LOG/open.log" || false
  uname_is Darwin
  run make desk-run SCRIPT=dev
  [ "$status" -ne 0 ]
  run make desk-linux-build
  [ "$status" -ne 0 ]
  run make help
  [[ "$output" == *"desk-macos-package"* ]] || false
  [[ "$output" != *"desk-linux-"* && "$output" != *"desk-macos-release"* ]] || false
  run make desk-stop
  [[ "$output" == *"desk: nothing is running"* ]] || false
}

@test "electron version is the version of package.json, and bump rewrites it there only" {
  mkelectron ''
  printf '{\n  "name": "desk",\n  "version": "1.2.0",\n  "dependencies": {\n    "version": "9.9.9"\n  },\n  "scripts": {"dist": "x"}\n}\n' >desk/package.json
  git init -q -b main .
  printf '# Changelog\n\n## [Unreleased]\n\n### Added\n\n- a thing\n' >desk/CHANGELOG.md
  git add -A && git commit -qm start
  run make desk-version
  [[ "$output" == *"desk 1.2.0"* ]]
  run make desk-bump LEVEL=patch
  [ "$status" -eq 0 ]
  grep -q '^  "version": "1.2.1",$' desk/package.json
  grep -q '^    "version": "9.9.9"$' desk/package.json
  [ ! -e desk/VERSION ]
  git tag | grep -qx 'desk-v1.2.1'
  run make desk-version
  [[ "$output" == *"desk 1.2.1"* ]]
}

@test "electron bump refuses a package.json without a top-level version and changes nothing" {
  mkelectron ''
  pkg desk '{"name":"desk","scripts":{"dist":"x"}}'
  git init -q -b main .
  printf '# Changelog\n\n## [Unreleased]\n\n### Added\n\n- a thing\n' >desk/CHANGELOG.md
  git add -A && git commit -qm start
  run make desk-bump LEVEL=patch
  [ "$status" -ne 0 ]
  [ -z "$(git tag)" ]
  [ "$(git rev-list --count HEAD)" -eq 1 ]
}

# build_files PLATFORM-SCRIPT FILE...: what `run dist` writes into the part's folder
build_files() {
  local s=$1
  shift
  printf '%s\n' "$@" >"$STUB_LOG/files.$s"
}

@test "release-assets linux: the installers the build wrote, named <part>-<version>-<platform>.<ext>, with SHA256SUMS" {
  mkelectron ''
  uname_is Linux
  build_files dist release/Desk-1.2.0.AppImage release/desk_1.2.0_amd64.deb release/desk-1.2.0.x86_64.rpm release/builder-debug.yml
  run make desk-release-assets PLATFORM=linux-amd64
  [ "$status" -eq 0 ]
  ls desk/release/1.2.0 | sort >"$BATS_TEST_TMPDIR/names"
  grep -qx 'desk-1.2.0-linux-amd64.AppImage' "$BATS_TEST_TMPDIR/names"
  grep -qx 'desk-1.2.0-linux-amd64.deb' "$BATS_TEST_TMPDIR/names"
  grep -qx 'desk-1.2.0-linux-amd64.rpm' "$BATS_TEST_TMPDIR/names"
  grep -qx 'SHA256SUMS-linux-amd64' "$BATS_TEST_TMPDIR/names"
  ! grep -q 'builder-debug' "$BATS_TEST_TMPDIR/names"
  has_pm '^bun @desk \[run\] \[dist\]'
}

@test "release-assets does not pick up the installers of an earlier build, nor of an earlier version's folder" {
  mkelectron ''
  uname_is Linux
  # an installer from before, and the folder of the last release
  : >desk/release/Desk-1.1.0.AppImage
  mkdir -p desk/release/1.1.0
  : >desk/release/1.1.0/desk-1.1.0-linux-amd64.deb
  older desk/release/Desk-1.1.0.AppImage desk/release/1.1.0/desk-1.1.0-linux-amd64.deb
  build_files dist release/Desk-1.2.0.AppImage
  run make desk-release-assets PLATFORM=linux-amd64
  [ "$status" -eq 0 ]
  [ "$(ls desk/release/1.2.0 | grep -c AppImage)" -eq 1 ]
  [ -f desk/release/1.2.0/desk-1.2.0-linux-amd64.AppImage ]
  [ ! -e desk/release/1.2.0/desk-1.2.0-linux-amd64.deb ]
}

@test "release-assets fails when the build wrote no new installer, although an old one is in the folder" {
  mkelectron ''
  uname_is Linux
  : >desk/release/Desk-1.1.0.AppImage
  older desk/release/Desk-1.1.0.AppImage
  run make desk-release-assets PLATFORM=linux-amd64
  [ "$status" -ne 0 ]
  [[ "$output" == *"no installer (AppImage deb rpm)"* ]]
  [ ! -e desk/release/1.2.0/desk-1.2.0-linux-amd64.AppImage ]
}

@test "release-assets NOBUILD=1 builds nothing and collects what is there" {
  mkelectron ''
  uname_is Linux
  : >desk/release/Desk-1.2.0.AppImage
  older desk/release/Desk-1.2.0.AppImage
  run make desk-release-assets PLATFORM=linux-amd64 NOBUILD=1
  [ "$status" -eq 0 ]
  [ -f desk/release/1.2.0/desk-1.2.0-linux-amd64.AppImage ]
  no_pm_line '\[run\]'
}

@test "release-assets macos: the architecture is kept in the name, and a second file of the same architecture is refused" {
  mkelectron ''
  uname_is Darwin
  build_files dist release/Desk-1.2.0-arm64.dmg release/Desk-1.2.0-x64.dmg release/Desk-1.2.0-arm64-mac.zip release/Desk-1.2.0-universal.dmg
  run make desk-release-assets PLATFORM=macos
  [ "$status" -eq 0 ]
  ls desk/release/1.2.0 >"$BATS_TEST_TMPDIR/names"
  grep -qx 'desk-1.2.0-macos-arm64.dmg' "$BATS_TEST_TMPDIR/names"
  grep -qx 'desk-1.2.0-macos-x64.dmg' "$BATS_TEST_TMPDIR/names"
  grep -qx 'desk-1.2.0-macos-universal.dmg' "$BATS_TEST_TMPDIR/names"
  grep -qx 'desk-1.2.0-macos-arm64.zip' "$BATS_TEST_TMPDIR/names"
  # two files that would get one name
  rm -rf desk/release
  mkdir -p desk/release
  build_files dist release/a/Desk-1.2.0.dmg release/b/Desk-1.2.0.dmg
  run make desk-release-assets PLATFORM=macos
  [ "$status" -ne 0 ]
  [[ "$output" == *"two files would be desk-1.2.0-macos.dmg"* ]]
}

@test "release-assets macos without the production secrets is unsigned and says so; the build gets signing off" {
  mkelectron ''
  uname_is Darwin
  stub_cmd envrec 'true'
  # env is the one the script runs: record the variable through a package manager stub that notes it
  printf '#!/bin/bash\necho "CSC=${CSC_IDENTITY_AUTO_DISCOVERY:-unset}" >>"$STUB_LOG/csc.log"\nmkdir -p release; : >release/Desk-1.2.0.dmg\n' >"$STUBS/bun"
  chmod +x "$STUBS/bun"
  run make desk-release-assets PLATFORM=macos
  [ "$status" -eq 0 ]
  [[ "$output" == *"no production secrets: the macOS build is unsigned and not notarised"* ]]
  grep -qx 'CSC=false' "$STUB_LOG/csc.log"
}

@test "release-assets refuses a platform this host cannot build, and an unknown platform, before building" {
  mkelectron ''
  uname_is Darwin
  run make desk-release-assets PLATFORM=linux-amd64
  [ "$status" -ne 0 ]
  [[ "$output" == *"built on a Linux runner"* ]]
  run make desk-release-assets PLATFORM=windows-x64
  [ "$status" -ne 0 ]
  [[ "$output" == *"Git Bash on Windows"* ]]
  uname_is Linux
  run make desk-release-assets PLATFORM=macos
  [ "$status" -ne 0 ]
  [[ "$output" == *"is built on a Mac"* ]]
  run make desk-release-assets PLATFORM=beos
  [ "$status" -ne 0 ]
  [[ "$output" == *"PLATFORM=beos"* ]]
  no_pm_line '\[run\]'
}

@test "release-assets needs a dist, make or package script, or the one named in <part>_DIST" {
  mkelectron ''
  uname_is Linux
  elpkg test
  run make desk-release-assets PLATFORM=linux-amd64
  [ "$status" -ne 0 ]
  [[ "$output" == *"no dist, make or package script"* ]]
  elpkg make package
  build_files make out/make/Desk-1.2.0.AppImage
  run make desk-release-assets PLATFORM=linux-amd64
  [ "$status" -eq 0 ]
  has_pm '^bun @desk \[run\] \[make\]'
  elpkg make pack
  build_files pack release/Desk-1.2.0.deb
  : >"$STUB_LOG/pm.log"
  run make desk-release-assets PLATFORM=linux-amd64 desk_DIST=pack 'desk_DIST_ARGS=--publish never'
  [ "$status" -eq 0 ]
  has_pm '^bun @desk \[run\] \[pack\] \[--publish\] \[never\]'
}

@test "release-assets windows under Git Bash without the signing key builds unsigned and says so" {
  mkelectron ''
  uname_is MINGW64_NT-10.0
  build_files dist release/Desk-1.2.0.exe release/Desk-1.2.0.msi
  run make desk-release-assets PLATFORM=windows-x64
  [ "$status" -eq 0 ]
  [[ "$output" == *"no keys/windows-codesign in the secrets: the Windows build is unsigned"* ]]
  [ -f desk/release/1.2.0/desk-1.2.0-windows-x64.exe ]
  [ -f desk/release/1.2.0/desk-1.2.0-windows-x64.msi ]
}

@test "release-assets of a workspace member runs its dist script from the member's folder with the root's package manager" {
  mknode 'PARTS := desk:app-electron:apps/desk'
  uname_is Linux
  pkg . '{"name":"root","private":true,"workspaces":["apps/*"]}'
  : >pnpm-lock.yaml
  EL_DIR=apps/desk
  mkdir -p apps/desk
  elpkg dev lint typecheck test build dist
  build_files dist release/Desk-1.2.0.AppImage
  run make desk-release-assets PLATFORM=linux-amd64
  [ "$status" -eq 0 ]
  has_pm '^pnpm @\. \[install\]'
  has_pm '^pnpm @apps/desk \[run\] \[dist\]'
  [ -f apps/desk/release/1.2.0/desk-1.2.0-linux-amd64.AppImage ]
}

# --- Bun under cloud-worker and web-pages -----------------------------------------------------------

@test "cloud-worker with a bun.lock runs tsc and vitest through bunx --no-install, never npx" {
  mknode 'PARTS := api:cloud-worker:cloud/api'
  pkg cloud/api '{"name":"api","devDependencies":{"wrangler":"4"}}'
  : >cloud/api/bun.lock
  : >cloud/api/tsconfig.json
  run make api-check
  [ "$status" -eq 0 ]
  has_pm '^bunx @cloud/api \[--no-install\] \[tsc\] \[--noEmit\]'
  has_pm '^bunx @cloud/api \[--no-install\] \[vitest\] \[run\]'
  has_pm '^bun @cloud/api \[install\] \[--frozen-lockfile\]'
  no_pm_line '^npx '
}

@test "cloud-worker and web-pages: pnpm uses pnpm exec, no lockfile keeps npx --no-install" {
  mknode 'PARTS := api:cloud-worker:cloud/api site:web-pages:cloud/site'
  pkg cloud/api '{"name":"api"}'
  pkg cloud/site '{"name":"site"}'
  : >cloud/site/vite.config.ts
  : >cloud/api/pnpm-lock.yaml
  run make api-test site-build
  [ "$status" -eq 0 ]
  has_pm '^pnpm @cloud/api \[exec\] \[vitest\] \[run\]'
  has_pm '^npx @cloud/site \[--no-install\] \[vite\] \[build\]'
}

@test "web-pages in a Bun workspace uses the root's lockfile: bunx, and the root's install" {
  mknode 'PARTS := site:web-pages:sites/site'
  pkg . '{"name":"root","private":true,"workspaces":["sites/*"]}'
  : >bun.lock
  pkg sites/site '{"name":"site"}'
  : >sites/site/vite.config.ts
  run make site-build
  [ "$status" -eq 0 ]
  has_pm '^bun @\. \[install\] \[--frozen-lockfile\]'
  has_pm '^bunx @sites/site \[--no-install\] \[vite\] \[build\]'
  no_pm_line '^npx |^pnpm '
}

@test "web-pages in a workspace finds wrangler in the root's node_modules/.bin when the member has none" {
  mknode 'PARTS := site:web-pages:sites/site'
  pkg . '{"name":"root","private":true,"workspaces":["sites/*"]}'
  : >bun.lock
  pkg sites/site '{"name":"site"}'
  printf '#!/bin/bash\necho "wrangler-root $*" >>"$STUB_LOG/wrangler.log"\n' >wr
  mkdir -p node_modules/.bin
  mv wr node_modules/.bin/wrangler
  chmod +x node_modules/.bin/wrangler
  run make --no-print-directory -n site-dev
  [[ "$output" == *"$P/node_modules/.bin/wrangler"* ]]
  [[ "$output" != *"$P/sites/site/node_modules/.bin/wrangler"* ]] || [[ "$output" == *'[ -x "'* ]]
}

# --- a project that pins Bun, and the corners of setup (1.17) -------------------------------------

@test "no lockfile: a mise.toml that pins bun (and not pnpm) makes Bun the package manager, with an unfrozen install" {
  mknode 'PARTS := web:js:web'
  pkg web "$SCRIPTS_ALL"
  printf '[tools]\nnode = "22"\nbun = "1"\n' >mise.toml
  run make web-setup
  [ "$status" -eq 0 ]
  has_pm '^bun @web \[install\] PORT='
  ! has_pm 'frozen-lockfile' 2>/dev/null
  run make web-check
  has_pm '^bun @web \[run\] \[check\]'
}

@test "no lockfile: a mise.toml that pins pnpm, or both, or neither, does not make it Bun" {
  mknode 'PARTS := web:js:web'
  pkg web "$SCRIPTS_ALL"
  printf '[tools]\nbun = "1"\npnpm = "10"\n' >mise.toml
  run make --no-print-directory -n web-setup
  [[ "$output" == *"pnpm install"* && "$output" != *"bun install"* ]]
  rm mise.toml
  run make --no-print-directory -n web-setup
  [[ "$output" == *"pnpm install"* && "$output" != *"bun install"* ]]
  # a lockfile wins over the pin
  printf '[tools]\nbun = "1"\n' >mise.toml
  : >web/package-lock.json
  run make --no-print-directory -n web-setup
  [[ "$output" == *"npm ci"* ]]
}

@test "setup of a part without a package.json says so and installs nothing, leaving no stamp" {
  mknode 'PARTS := web:js:web'
  mkdir -p web
  : >web/bun.lock
  run make web-setup
  [ "$status" -eq 0 ]
  [[ "$output" == *"no package.json yet"* ]]
  no_pm_line 'install'
  [ ! -e web/node_modules ]
}

@test "a package.json that cannot be read stops the command loudly instead of counting as having no scripts" {
  mknode 'PARTS := web:js:web'
  mkdir -p web
  printf '{ "scripts": {\n' >web/package.json
  : >web/bun.lock
  mkdir -p web/node_modules
  touch web/node_modules/.std-setup
  run make web-check
  [ "$status" -ne 0 ]
  [[ "$output" == *"cannot read the scripts of web/package.json"* ]]
  no_pm_line '\[run\]'
  run make web-build
  [ "$status" -ne 0 ]
  no_pm_line '\[run\]'
}

@test "distclean of a workspace member removes the root's setup stamp too, so the next command installs again" {
  mknode 'PARTS := app:js:packages/app'
  pkg . '{"name":"root","private":true,"workspaces":["packages/*"]}'
  : >bun.lock
  pkg packages/app "$SCRIPTS_ALL"
  run make app-setup
  [ -f node_modules/.std-setup ]
  run make app-distclean
  [ "$status" -eq 0 ]
  [ ! -e node_modules/.std-setup ] && [ ! -e packages/app/node_modules ]
  : >"$STUB_LOG/pm.log"
  run make app-build
  [ "$status" -eq 0 ]
  has_pm '^bun @\. \[install\]'
}

# an installer build that records the variables it can see
stub_build_env() {
  printf '#!/bin/bash\n{ echo "GH=${GH_TOKEN-unset} GHT=${GITHUB_TOKEN-unset} SOPS=${SOPS_AGE_KEY-unset} TOKEN=${LARAVEL_CLOUD_TOKEN-unset}"; } >>"$STUB_LOG/build.env"\nmkdir -p release; : >release/Desk-1.2.0.${STUB_EXT:-AppImage}\n' >"$STUBS/bun"
  chmod +x "$STUBS/bun"
}

@test "an installer build does not see GH_TOKEN, GITHUB_TOKEN or the CI key of the shell" {
  mkelectron ''
  uname_is Linux
  stub_build_env
  run env GH_TOKEN=gh-secret GITHUB_TOKEN=gh-secret2 SOPS_AGE_KEY=age-secret make desk-release-assets PLATFORM=linux-amd64
  [ "$status" -eq 0 ]
  grep -qx 'GH=unset GHT=unset SOPS=unset TOKEN=unset' "$STUB_LOG/build.env"
  uname_is Darwin
  STUB_EXT=dmg
  export STUB_EXT
  rm -f "$STUB_LOG/build.env"
  run env GH_TOKEN=gh-secret GITHUB_TOKEN=gh-secret2 make desk-release-assets PLATFORM=macos
  [ "$status" -eq 0 ]
  grep -qx 'GH=unset GHT=unset SOPS=unset TOKEN=unset' "$STUB_LOG/build.env"
}

@test "make -n of an electron release prints the plan and runs no build" {
  mkelectron ''
  uname_is Linux
  run make -n desk-release-assets PLATFORM=linux-amd64
  [ "$status" -eq 0 ]
  no_pm_line '\[run\]'
  [ ! -d desk/release/1.2.0 ]
}

# --- scaffold and audit ------------------------------------------------------------------------------

scaffold() {
  local d=$1
  shift
  "$STD_SKILL_DIR/scripts/scaffold.sh" "$d" --project demo "$@" >"$BATS_TEST_TMPDIR/scaffold.out" 2>&1
}

sa_setup() {
  export STD_CONFIG="$BATS_TEST_TMPDIR/config"
  export SECRETS_DIR="$BATS_TEST_TMPDIR/secrets"
  unset CI_TEMPLATES_REPO CI_TEMPLATES_PROJECT GITHUB_OWNER GITLAB_GROUP KICAD_LIBRARY_PROJECT
  mkdir -p "$STD_CONFIG"
  printf 'GITHUB_OWNER := example-owner\n' >"$STD_CONFIG/config.mk"
}

@test "scaffold: a js part and an electron part get the folder of their group, Bun in mise.toml and their own settings" {
  sa_setup
  d="$R/new"
  scaffold "$d" --part web:js --part desk:app-electron
  grep -q '^PARTS := ' "$d/make/project.mk"
  grep -q '^  web:js' "$d/make/project.mk"
  grep -q 'desk:app-electron:app' "$d/make/project.mk"
  grep -q '^node = "22"$' "$d/mise.toml"
  grep -q '^bun = "1"$' "$d/mise.toml"
  [ "$(grep -c '^node = ' "$d/mise.toml")" -eq 1 ]
  grep -q '# web_CI_PATHS' "$d/make/project.mk"
  grep -q '# desk_DIST' "$d/make/project.mk"
  grep -q '^web_PORT_OFFSET := ' "$d/make/project.mk"
  [ -f "$d/make/kinds/js.mk" ] && [ -f "$d/make/kinds/app-electron.mk" ]
  [ ! -f "$d/make/kinds/laravel-go.mk" ]
  grep -q 'node_modules/' "$d/.gitignore"
}

@test "scaffold: the lockfile of the project decides the package manager line of mise.toml" {
  sa_setup
  local lock line
  for lock in "pnpm-lock.yaml|pnpm = \"10\"" "package-lock.json|" "bun.lock|bun = \"1\"" "bun.lockb|bun = \"1\""; do
    d="$R/new-${lock%%|*}"
    mkdir -p "$d"
    : >"$d/${lock%%|*}"
    line=${lock#*|}
    scaffold "$d" --force --part web:js
    if [ -n "$line" ]; then
      grep -qxF "$line" "$d/mise.toml"
    else
      ! grep -Eq '^(bun|pnpm) = ' "$d/mise.toml"
    fi
    if [ "${lock%%|*}" != pnpm-lock.yaml ]; then ! grep -q '^pnpm = ' "$d/mise.toml"; fi
  done
}

@test "scaffold: a lockfile in the part's folder counts as well as one at the root" {
  sa_setup
  d="$R/new"
  mkdir -p "$d/packages/ui"
  : >"$d/packages/ui/pnpm-lock.yaml"
  scaffold "$d" --force --part ui:js:packages/ui
  grep -qxF 'pnpm = "10"' "$d/mise.toml"
}

# scaffold_mk DIR 'extra project.mk lines' PART...: a project whose project.mk (kept by the scaffold) already has the lines
scaffold_mk() {
  local d=$1 extra=$2 spec parts=() i
  shift 2
  rm -rf "$d"
  mkdir -p "$d/make"
  printf 'PROJECT := demo\nPARTS := \\\n' >"$d/make/project.mk"
  for spec in "$@"; do printf '  %s \\\n' "$spec" >>"$d/make/project.mk"; parts+=(--part "$spec"); done
  printf '\n%s\n' "$extra" >>"$d/make/project.mk"
  "$STD_SKILL_DIR/scripts/scaffold.sh" "$d" --force --project demo "${parts[@]}" >"$BATS_TEST_TMPDIR/scaffold.out" 2>&1
}

@test "scaffold: <part>_CI_PATHS and the root's package files make the part's CI job run, and its LFS files come along" {
  sa_setup
  d="$R/new"
  mkdir -p "$d"
  : >"$d/bun.lock"
  printf '{"name":"root","workspaces":["packages/*"]}\n' >"$d/package.json"
  rm -rf "$d.keep"
  # the root files must exist before the scaffold reads them: scaffold_mk starts from an empty folder, so keep them aside
  cp -R "$d" "$d.keep"
  scaffold_mk "$d" 'web_CI_PATHS := packages/ui packages/shared/' web:js:apps/web desk:app-electron:apps/desk api:cloud-worker:cloud/api
  cp "$d.keep/bun.lock" "$d.keep/package.json" "$d/"
  rm -rf "$d/.github"
  "$STD_SKILL_DIR/scripts/scaffold.sh" "$d" --force --project demo --part web:js:apps/web --part desk:app-electron:apps/desk --part api:cloud-worker:cloud/api >/dev/null
  local w="$d/.github/workflows/checks.yml"
  line=$(grep "changed 'apps/web'" "$w")
  [[ "$line" == *"'packages/ui'"* && "$line" == *"'packages/shared'"* ]]
  [[ "$line" == *"'package.json'"* && "$line" == *"'bun.lock'"* ]]
  [[ "$line" != *"pnpm-lock.yaml"* ]]
  # a part without CI_PATHS watches its folder and the root package files only
  line=$(grep "changed 'apps/desk'" "$w")
  [[ "$line" != *"packages/ui"* && "$line" == *"'bun.lock'"* ]]
  # the folders of the packages come along as Git LFS paths, in the part's own job of both workflows only
  grep -q "lfs_paths: 'packages/ui/\*\*,packages/shared/\*\*'" "$w"
  grep -q "lfs_paths: 'packages/ui/\*\*,packages/shared/\*\*'" "$d/.github/workflows/release.yml"
  [ "$(grep -c 'lfs_paths:' "$w")" -eq 1 ]
}

@test "scaffold: _CI_PATHS must be folders of the project, never a path with .. or an option or shell text" {
  sa_setup
  local bad accepted=""
  for bad in '../x' 'a/../b' "'; touch $R/pwned" '$(touch x)' '-rf' '/abs'; do
    run scaffold_mk "$R/new" "web_CI_PATHS := ok/dir $bad" web:js
    if [ "$status" -eq 0 ]; then accepted="$accepted [$bad]"; fi
    [ ! -e "$R/pwned" ]
  done
  # a value that is refused stops the scaffold with a status; a message with status 0 and a broken workflow is not a refusal
  [ -z "$accepted" ] || { echo "scaffold exited 0 for:$accepted" >&2; return 1; }
}

@test "scaffold: a refused _CI_PATHS value leaves no workflow with an empty list of paths" {
  sa_setup
  run scaffold_mk "$R/new" "web_CI_PATHS := ../x" web:js
  if [ -f "$R/new/.github/workflows/checks.yml" ]; then
    ! grep -q 'if changed ;' "$R/new/.github/workflows/checks.yml"
  fi
}

@test "scaffold: the DEV_ARGS line it suggests works once uncommented (the port is known when make runs the recipe)" {
  sa_setup
  d="$R/new"
  scaffold "$d" --part web:js
  # the suggestion, exactly as written, with the comment sign removed
  sed -i.bak 's/^# \(web_DEV_ARGS = .*\)$/\1/' "$d/make/project.mk"
  rm -f "$d/make/project.mk.bak"
  grep -q '^web_DEV_ARGS' "$d/make/project.mk"
  pkg "$d/web" '{"scripts":{"dev":"x"}}'
  : >"$d/web/pnpm-lock.yaml"
  mkdir -p "$d/web/node_modules"
  touch "$d/web/node_modules/.std-setup"
  run make -C "$d" --no-print-directory web-dev
  [ "$status" -eq 0 ]
  has_pm '\[dev\] \[--port\] \[[0-9]+\]'
}

@test "scaffold: the electron part's release.yml job builds each platform, makes no store upload and no production deploy" {
  sa_setup
  d="$R/new"
  scaffold "$d" --part desk:app-electron
  [ -f "$d/.github/workflows/release.yml" ]
  grep -q 'app-electron.yml@v1.22' "$d/.github/workflows/release.yml"
  ! grep -q 'confirm: production' "$d/.github/workflows/release.yml"
  ! grep -q 'store:' "$d/.github/workflows/release.yml"
}

@test "scaffold: the electron part's secrets rows are the signing ones, never the store upload ones" {
  sa_setup
  d="$R/new"
  scaffold "$d" --part desk:app-electron
  local row
  for row in APPLE_API_KEY APPLE_API_ISSUER appstore-api-key windows-codesign WINDOWS_CERT_PASSWORD; do
    grep -Eq "^$row[[:space:]]" "$d/secrets.schema"
  done
  ! grep -Eq '^(play-service-account|android-keystore|APPLE_SIGNING_IDENTITY)[[:space:]]' "$d/secrets.schema"
  ! grep -Eq '^LARAVEL_CLOUD_TOKEN[[:space:]]' "$d/secrets.schema"
  # the rows are optional: nothing is required to build unsigned
  grep -E '^(APPLE_API_KEY|windows-codesign)[[:space:]]' "$d/secrets.schema" | grep -q ' no '
}

@test "scaffold: a js-only project has no secrets rows of the app or Laravel kinds" {
  sa_setup
  d="$R/new"
  scaffold "$d" --part web:js
  ! grep -Eq '^(APPLE_API_KEY|windows-codesign|LARAVEL_CLOUD_TOKEN)[[:space:]]' "$d/secrets.schema"
}

@test "scaffold: a js part's job in checks.yml needs no secrets; the release job does not deploy" {
  sa_setup
  d="$R/new"
  scaffold "$d" --part web:js
  grep -q 'js.yml@v1.22' "$d/.github/workflows/checks.yml"
  ! grep -q 'SECRETS_DEPLOY_KEY' "$d/.github/workflows/checks.yml"
  ! grep -q 'deploy_staging' "$d/.github/workflows/checks.yml"
  ! grep -q 'confirm: production' "$d/.github/workflows/release.yml"
}

@test "scaffold refuses --production-only for a js and an electron part: they have no staging" {
  sa_setup
  run "$STD_SKILL_DIR/scripts/scaffold.sh" "$R/x1" --project demo --part web:js --production-only web
  [ "$status" -ne 0 ]
  run "$STD_SKILL_DIR/scripts/scaffold.sh" "$R/x2" --project demo --part desk:app-electron --production-only desk
  [ "$status" -ne 0 ]
}

@test "audit: a fresh scaffold with a js and an electron part is clean, in git too" {
  sa_setup
  d="$R/new"
  scaffold "$d" --part web:js --part desk:app-electron
  run "$STD_SKILL_DIR/scripts/audit.sh" "$d"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *clean* ]]
  git -C "$d" init -q -b main
  git -C "$d" add -A
  git -C "$d" commit -q -m scaffold
  run "$STD_SKILL_DIR/scripts/audit.sh" "$d" --json
  [ "$status" -eq 0 ]
  [[ "$output" == *'"findings":[]'* ]]
}

@test "audit: a js part may sit in any folder, since it is often a package of a workspace" {
  sa_setup
  d="$R/new"
  scaffold "$d" --part web:js:packages/ui --part core:js:libs/core --part desk:app-electron:app
  run "$STD_SKILL_DIR/scripts/audit.sh" "$d"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *clean* ]]
}

@test "audit: an electron part still belongs in app/, and shares it only with a subfolder of its own" {
  sa_setup
  scaffold "$R/b" --part desk:app-electron:weird/place --part web:js:web
  run "$STD_SKILL_DIR/scripts/audit.sh" "$R/b"
  [ "$status" -eq 1 ]
  [[ "$output" == *"layout"*"weird/place"*"outside app/"* ]]
  scaffold "$R/c" --part desk:app-electron:app --part more:app-electron:app2
  run "$STD_SKILL_DIR/scripts/audit.sh" "$R/c"
  [ "$status" -eq 1 ]
  [[ "$output" == *"shares app/ with other parts and needs its own subfolder app/desk"* ]]
}

@test "audit: the kinds' templates of a project that has the new kinds are current, an old header is reported as outdated" {
  sa_setup
  d="$R/new"
  scaffold "$d" --part web:js --part desk:app-electron
  sed -i.bak '1s/v1\.22/v1.16/' "$d/make/kinds/js.mk"
  rm -f "$d/make/kinds/js.mk.bak"
  run "$STD_SKILL_DIR/scripts/audit.sh" "$d"
  [ "$status" -eq 1 ]
  [[ "$output" == *"kinds/js.mk"* ]]
}

# --- a js part released with another one (1.22) ----------------------------------------------------

@test "1.22: a js part with _RELEASED_WITH has no version or release command, and its other commands work" {
  mknode 'PARTS := web:js:web lib:js:lib
web_RELEASED_WITH := lib'
  pkg web "$SCRIPTS_ALL"
  pkg lib "$SCRIPTS_ALL"
  local v
  for v in version bump release-assets github-release release-latest; do
    run make "web-$v"
    [ "$status" -ne 0 ]
    [[ "$output" == *"No rule to make target"* ]] || false
  done
  run make web-check
  [ "$status" -eq 0 ]
  run make --no-print-directory version
  [ "$status" -eq 0 ]
  [[ "$output" == *"lib none yet"* ]] || false
  [[ "$output" != *"web "* ]] || false
  # one part is left that has a bump, so the root command needs no PART=
  run make --no-print-directory -n bump LEVEL=patch
  [[ "$output" == *"lib-bump"* ]] || false
}

@test "1.22: _RELEASED_WITH must name another part that is released on its own" {
  mknode 'PARTS := web:js:web lib:js:lib
web_RELEASED_WITH := nothing'
  run make help
  [ "$status" -ne 0 ]
  [[ "$output" == *"web_RELEASED_WITH: 'nothing' is not another part in PARTS"* ]] || false
  mknode 'PARTS := web:js:web lib:js:lib
web_RELEASED_WITH := web'
  run make help
  [ "$status" -ne 0 ]
  mknode 'PARTS := web:js:web lib:js:lib
web_RELEASED_WITH := lib
lib_RELEASED_WITH := web'
  run make help
  [ "$status" -ne 0 ]
  [[ "$output" == *"is itself released with"* ]] || false
}

@test "1.22: scaffold and audit: a js part released with another has no release job and no CHANGELOG" {
  sa_setup
  d="$R/new"
  mkdir -p "$d/make"
  scaffold "$R/plain" --part web:js:web --part lib:js:lib
  cp "$R/plain/make/project.mk" "$d/make/project.mk"
  printf 'web_RELEASED_WITH := lib\n' >>"$d/make/project.mk"
  scaffold "$d" --force --part web:js:web --part lib:js:lib
  [ ! -e "$d/web/CHANGELOG.md" ]
  [ -e "$d/lib/CHANGELOG.md" ]
  grep -q 'make lib-bump' "$d/web/README.md"
  grep -q '^  lib-release:' "$d/.github/workflows/release.yml"
  run grep -q 'web-release' "$d/.github/workflows/release.yml"
  [ "$status" -ne 0 ]
  grep -q '^  web:' "$d/.github/workflows/checks.yml"
  run "$STD_SKILL_DIR/scripts/audit.sh" "$d"
  echo "$output"
  [ "$status" -eq 0 ]
  # without the setting the same tree misses both
  sed -i.bak '/_RELEASED_WITH/d' "$d/make/project.mk"
  run "$STD_SKILL_DIR/scripts/audit.sh" "$d"
  [[ "$output" == *"no release job for part web (js)"* ]] || false
  [[ "$output" == *"web/CHANGELOG.md: missing"* ]] || false
}

@test "audit: one job in checks.yml that runs make <part>-check counts as the job of each part it names" {
  sa_setup
  d="$R/new"
  scaffold "$d" --part web:js:web --part lib:js:lib
  printf 'name: checks\non: [push]\njobs:\n  checks:\n    runs-on: ubuntu-24.04\n    steps:\n      - run: make web-check\n      # make lib-check\n' >"$d/.github/workflows/checks.yml"
  run "$STD_SKILL_DIR/scripts/audit.sh" "$d"
  [[ "$output" != *"no checks job for part web"* ]] || false
  # a comment is not a check
  [[ "$output" == *"no checks job for part lib (js)"* ]] || false
}
