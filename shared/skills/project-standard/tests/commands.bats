#!/usr/bin/env bats
# The command names (1.21): the shared pieces every kind uses (channel, Docker, platforms, parallel dev), the table
# reference/commands.tsv against the kinds, and scripts/commands.sh. bash 3.2 does not fail a test on a false [[ ]] that is
# not its last line, so each one ends with || false.

load helpers

TABLE="$BATS_TEST_DIRNAME/../reference/commands.tsv"

setup() {
  std_setup_env
  P="$BATS_TEST_TMPDIR/p"
}

# a project whose kind "app-x" has a release, a build and two platforms
channel_project() {
  mkproject "$P" 'PROJECT := demo
PARTS := app:app-x
'"${1:-}"
  mkkind "$P" app-x 'define kind_app-x
$(eval $(1)_PLATFORMS ?= ios android)
$(call std_verb,$(1),release,release,Release $(1))
$(call std_verb,$(1),build,deploy,Build $(1))
$(foreach q,$($(1)_PLATFORMS),$(call std_platform,$(1),$(q),build,Build for $(q),TARGET=$(q))$(newline))
$(1)-release:
	@$$(call std_channel,$(1),testflight play) && $$(call std_confirm,production) && echo RELEASED $$(CHANNEL)
$(1)-build:
	@echo BUILD $$(TARGET) $$(DEVICE)
$(1)-up:
	@$$(std_docker); echo UP
endef'
  cd "$P"
}

@test "std_channel: only a listed CHANNEL typed on the command line passes" {
  channel_project
  run make app-release CONFIRM=production
  [ "$status" -ne 0 ]
  [[ "$output" == *"app-release needs CHANNEL="*"testflight play"* ]] || false
  CHANNEL=play run make app-release CONFIRM=production
  [ "$status" -ne 0 ]
  run make app-release CONFIRM=production CHANNEL=other
  [ "$status" -ne 0 ]
  run make app-release CONFIRM=production CHANNEL="play testflight"
  [ "$status" -ne 0 ]
  [[ "$output" != *"RELEASED"* ]] || false
  run make app-release CHANNEL=play
  [ "$status" -ne 0 ]
  [[ "$output" == *"CONFIRM=production"* ]] || false
  run make app-release CONFIRM=production CHANNEL=play
  [ "$status" -eq 0 ]
  [[ "$output" == *"RELEASED play"* ]] || false
}

@test "std_docker: no daemon stops the command with what to open" {
  channel_project
  stub_cmd docker 'exit 1'
  run make app-up
  [ "$status" -ne 0 ]
  [[ "$output" == *"Docker is not running: open OrbStack"* ]] || false
  [[ "$output" != *"UP"* ]] || false
  stub_cmd docker 'exit 0'
  run make app-up
  [ "$status" -eq 0 ]
  [[ "$output" == *"UP"* ]] || false
}

@test "platform commands: one per declared platform, in help, passing on what was typed, only on the right machine" {
  channel_project
  stub_cmd uname 'echo Darwin'
  run make app-ios-build DEVICE=phone
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"BUILD ios phone"* ]] || false
  run make help
  [[ "$output" == *"app-ios-build"* && "$output" == *"app-android-build"* && "$output" != *"app-macos-build"* ]] || false
  run make app-macos-build
  [ "$status" -ne 0 ]
  stub_cmd uname 'echo Linux'
  run make app-ios-build
  [ "$status" -ne 0 ]
  [[ "$output" == *"ios needs a Mac"* ]] || false
  [[ "$output" != *"BUILD"* ]] || false
}

@test "an unknown platform, and a part named like another part's platform, are errors" {
  channel_project 'app_PLATFORMS := ios watch'
  run make help
  [ "$status" -ne 0 ]
  [[ "$output" == *"'watch' is not one of"* ]] || false
  mkproject "$P" 'PROJECT := demo
PARTS := app:app-x app-macos:app-x'
  run make help
  [ "$status" -ne 0 ]
  [[ "$output" == *"clash"* ]] || false
}

@test "a go or docker part keeps its own meaning of _PLATFORMS; its stop and clean end well with Docker off" {
  mkproject "$P" 'PROJECT := demo
PARTS := svc:go:svc img:docker:img
svc_PLATFORMS := linux/amd64
svc_COMPOSE := compose.yaml
img_PLATFORMS := linux/amd64
DOCKER_REGISTRY := ghcr.io/example'
  cp "$STD_TEMPLATES/kinds/go.mk" "$STD_TEMPLATES/kinds/docker.mk" "$P/make/kinds/"
  mkdir -p "$P/svc" "$P/img"
  touch "$P/compose.yaml" "$P/img/compose.yaml"
  cd "$P"
  stub_cmd docker '[ "$1" != info ] || exit 1; echo "docker $*" >>"$STUB_LOG/docker"'
  stub_cmd lsof 'exit 1'
  run make help
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  run make stop
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"svc: Docker is not running: no services to stop"* ]] || false
  run make img-clean
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"img: Docker is not running"* ]] || false
  [ ! -f "$STUB_LOG/docker" ] || { cat "$STUB_LOG/docker"; false; }
}

@test "the helper blocks repeated in several kinds are the same text in each" {
  local n f sum first
  for n in STD_RUN_HERE STD_UI STD_SERVICES; do
    first=''
    for f in "$STD_TEMPLATES"/kinds/*.mk; do
      grep -qx "ifndef $n" "$f" || continue
      sum=$(awk -v n="$n" '$0 == "ifndef " n { p = 1 } p { print } p && $0 == "endif" { exit }' "$f" | cksum)
      [ -n "$first" ] || first=$sum
      [ "$sum" = "$first" ] || { echo "$n differs in $f"; false; }
    done
    [ -n "$first" ]
  done
}

# two parts whose dev is the shell text given for each
dev_project() {
  mkproject "$P" 'PROJECT := demo
PARTS := api:dev-x web:dev-x
'"${3:-}"
  mkkind "$P" dev-x 'define kind_dev-x
$(call std_verb,$(1),dev,dev,Dev $(1))
$(1)-dev:
	@bash make/$(1).sh
endef'
  printf '%s\n' "$1" >"$P/make/api.sh"
  printf '%s\n' "$2" >"$P/make/web.sh"
  cd "$P"
}

@test "make dev runs the parts at the same time and names each line" {
  # each part waits for the other one: run one after the other, neither would end
  dev_project 'touch a; n=0; while [ ! -f b ] && [ $n -lt 50 ]; do sleep 0.1; n=$((n+1)); done; [ -f b ] && echo api-saw-web' \
    'touch b; n=0; while [ ! -f a ] && [ $n -lt 50 ]; do sleep 0.1; n=$((n+1)); done; [ -f a ] && echo web-saw-api'
  run make dev
  [ "$status" -eq 0 ]
  [[ "$output" == *"api  api-saw-web"* ]] || false
  [[ "$output" == *"web  web-saw-api"* ]] || false
}

@test "make dev: a part that fails stops the others, and its status is the exit status" {
  dev_project 'sleep 0.5; exit 1' 'echo $$ >web.pid; exec sleep 60'
  run make dev
  [ "$status" -ne 0 ]
  [[ "$output" == *"api stopped with status"* ]] || false
  run kill -0 "$(cat web.pid)"
  [ "$status" -ne 0 ]
}

@test "make dev: DEV_PARTS and PART= pick the parts, and make -n starts nothing" {
  dev_project 'echo API; touch ran' 'echo WEB; touch ran' 'DEV_PARTS := web'
  run make -n dev
  [ "$status" -eq 0 ]
  [ ! -f ran ]
  run make dev
  [ "$status" -eq 0 ]
  [[ "$output" == *"WEB"* && "$output" != *"API"* ]] || false
  run make dev PART=api
  [[ "$output" == *"API"* && "$output" != *"WEB"* ]] || false
}

# ---------------------------------------------------------------------------------------------
# the table

@test "commands.tsv: five fields a row, known kinds, no name that is also an old name of the same kind" {
  run awk -F'|' -v kinds=" $(cd "$STD_TEMPLATES/kinds" && ls *.mk | sed 's/\.mk$//' | tr '\n' ' ')" '
    /^#/ || /^$/ { next }
    /^@/ { g[$1] = 1; n = split($2, k, " "); for (i = 1; i <= n; i++) if (!index(kinds, " " k[i] " ")) print "unknown kind " k[i]; next }
    NF != 5 { print "not five fields: " $0; next }
    $2 != "*" { n = split($2, k, " "); for (i = 1; i <= n; i++) if (!(k[i] in g) && !index(kinds, " " k[i] " ")) print "unknown kind " k[i] " of " $1 }
    { name[$1]++; if (name[$1] > 1) print "twice: " $1 }
  ' "$TABLE"
  [ "$status" -eq 0 ]
  [ -z "$output" ] || { echo "$output"; false; }
}

@test "every command a kind declares is in commands.tsv for that kind" {
  local k f missing=''
  for f in "$STD_TEMPLATES"/kinds/*.mk; do
    k=$(basename "$f" .mk)
    # the names given to std_verb, std_extra, std_platform and std_platform_h, with a <platform> written that way
    while IFS= read -r name; do
      awk -F'|' -v n="$name" -v k="$k" '
        /^@/ { g[$1] = " " $2 " "; next }
        /^#/ || NF < 5 { next }
        $1 == n { if ($2 == "*") ok = 1; m = split($2, a, " "); for (i = 1; i <= m; i++) if (a[i] == k || ((a[i] in g) && index(g[a[i]], " " k " "))) ok = 1 }
        END { exit !ok }
      ' "$TABLE" || missing="$missing $k:$name"
    done < <(
      {
        grep -oE '\$\(call std_(verb|extra),\$\(1\),[a-z][a-z0-9-]*,' "$f" | sed -E 's/.*\$\(1\),//;s/,$//'
        grep -oE '\$\(call std_platform(_h)?,\$\(1\),[^,]+,[a-z][a-z0-9-]*,' "$f" | sed -E 's/.*,([a-z0-9-]+),$/<platform>-\1/'
      } | sed -E 's/^(macos|ios|android|linux|windows)-(setup|dev|run|build|install|package|upload|release|logs|boot)$/<platform>-\2/' | sort -u
    )
  done
  [ -z "$missing" ] || { echo "not in commands.tsv:$missing"; false; }
}

# ---------------------------------------------------------------------------------------------
# scripts/commands.sh

finder_project() {
  mkproject "$P" 'PROJECT := demo
PARTS := app:app-electron:app api:go:api
'"${1:-}"
  cp "$STD_TEMPLATES/kinds/app-electron.mk" "$STD_TEMPLATES/kinds/go.mk" "$P/make/kinds/"
  : >"$P/make/local.mk"
  mkdir -p "$P/docs" "$P/app" "$P/api"
  cd "$P"
}

@test "commands.sh: a project that names only its own commands is clean" {
  finder_project
  printf 'Run `make app-build`, then make sure it works.\n\n```sh\nmake help        # make nonsense\nmake app-check ENV=staging api-test\n```\n' >README.md
  run "$STD_SKILL_DIR/scripts/commands.sh" "$P"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}

@test "commands.sh: finds the old names in docs, scripts and workflows and says the new one" {
  finder_project
  printf 'Run `make desktop-build` or `make app-fmt`.\n' >docs/a.md
  printf '#!/bin/sh\n# make sure this works\nmake -C other old-thing\nmake --no-print-directory app-fmt\n' >run.sh
  mkdir -p .github/workflows && printf 'steps:\n  - run: make app-typecheck\n' >.github/workflows/x.yml
  printf 'make desktop-build\n' >CHANGELOG.md
  run "$STD_SKILL_DIR/scripts/commands.sh" "$P"
  [ "$status" -eq 1 ]
  [[ "$output" == *"docs/a.md: line 1 calls make desktop-build"*"use make app-build"* ]] || false
  [[ "$output" == *"docs/a.md: line 1 calls make app-fmt"*"use make app-format"* ]] || false
  [[ "$output" == *"run.sh: line 4 calls make app-fmt"* ]] || false
  [[ "$output" == *"x.yml: line 2 calls make app-typecheck"*"use make app-check"* ]] || false
  [[ "$output" != *"old-thing"* && "$output" != *"make sure"* && "$output" != *"CHANGELOG"* ]] || false
}

@test "commands.sh: HISTORY_DOCS are not read" {
  finder_project 'HISTORY_DOCS := docs/old/'
  mkdir -p docs/old
  printf '`make desktop-build`\n' >docs/old/a.md
  run "$STD_SKILL_DIR/scripts/commands.sh" "$P"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}

@test "commands.sh: local.mk with an old name, an undeclared command and a line make -n would run" {
  finder_project 'LOCAL_GROUPS := rig'
  cat >make/local.mk <<'EOF'
app-fmt: ## old name
	@echo x
rig-start: ## declared group
	@echo x
api-oddity: ## not declared
	@echo x
hidden-step:
	@echo x
api-push:
	@$(call std_confirm,production) && upload-it && $(MAKE) app-check
api-fine:
	@$(call std_confirm,production) && $(MAKE) app-check
app-check: hidden-step
EOF
  run "$STD_SKILL_DIR/scripts/commands.sh" "$P"
  [ "$status" -eq 1 ]
  [[ "$output" == *"app-fmt is an old name; the standard name is app-format"* ]] || false
  [[ "$output" == *"does not declare: api-oddity;"* ]] || false
  [[ "$output" == *"line 10: a guarded recipe line"*"upload-it"* ]] || false
  [[ "$output" != *"line 12"* && "$output" != *"hidden-step"* && "$output" != *"rig-start"* ]] || false
}

@test "commands.sh runs no recipe of the project, and refuses a folder that is not standard" {
  finder_project
  printf 'help:\n\t@$(MAKE) --version; touch ran\napi-x:\n\t@touch ran; $(MAKE) help\n' >>make/local.mk
  run "$STD_SKILL_DIR/scripts/commands.sh" "$P"
  [ ! -f ran ]
  mkdir -p "$BATS_TEST_TMPDIR/none"
  run "$STD_SKILL_DIR/scripts/commands.sh" "$BATS_TEST_TMPDIR/none"
  [ "$status" -eq 2 ]
}
