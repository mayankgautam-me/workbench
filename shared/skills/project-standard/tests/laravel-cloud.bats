#!/usr/bin/env bats
bats_require_minimum_version 1.5.0
# Laravel Cloud (1.17): the kind laravel-go, lc.sh, the token row of secrets.schema, the guards, the scaffold and audit of the
# kind, and the reusable workflow laravel-go.yml. The `cloud` CLI is a stub that answers from fixtures in $STUB_LOG/fx and
# records every call; Docker, go, gofmt and curl are stubs too. Nothing reaches a network, a real Laravel Cloud account, the
# real ~/.secrets or a real Keychain. The token below is a made-up string that must never appear in an argument or a message.

load helpers

TOKEN="lc-test-token-0123456789abcdef"

setup() {
  std_setup_env
  R="$(cd "$BATS_TEST_TMPDIR" && pwd -P)"
  P="$R/proj"
  unset TEST ROTATE SMOKE_BASE
}

# --- stubs and fixtures ----------------------------------------------------------------------------

# The CLI. Every call goes to cloud.calls as `<subcommand> [arg] [arg]`; the token it sees in its environment goes to
# cloud.token (never to the calls). A subcommand answers with fx/<subcommand>.out and exits with fx/<subcommand>.rc
# (deployment:get and environment:get: fx/<subcommand>.<id>.out). environment:variables reads its stdin into cloud.stdin.
stub_cloud() {
  cat >"$STUBS/cloud" <<'STUB'
#!/bin/bash
fx="$STUB_LOG/fx"
sub=$1
shift
{ printf '%s' "$sub"; for a in "$@"; do printf ' [%s]' "$a"; done; printf '\n'; } >>"$STUB_LOG/cloud.calls"
printf '%s|%s\n' "${LARAVEL_CLOUD_TOKEN-<unset>}" "${CLOUD_BASE_URL-<unset>}" >>"$STUB_LOG/cloud.token"
env | grep -E '^(APP_KEY|DB_PASSWORD|SHARED_URL|SOPS_AGE_KEY)=' >>"$STUB_LOG/cloud.leak" || true
key=$sub
case "$sub" in deployment:get | environment:get) key="$sub.$1" ;; esac
if [ "$sub" = environment:variables ]; then cat >>"$STUB_LOG/cloud.stdin"; printf '\n--\n' >>"$STUB_LOG/cloud.stdin"; fi
[ ! -f "$fx/$key.out" ] || cat "$fx/$key.out"
exit "$(cat "$fx/$key.rc" 2>/dev/null || echo 0)"
STUB
  chmod +x "$STUBS/cloud"
}

fx_put() { mkdir -p "$STUB_LOG/fx"; cat >"$STUB_LOG/fx/$1.out"; }
fx_rc() { mkdir -p "$STUB_LOG/fx"; printf '%s' "$2" >"$STUB_LOG/fx/$1.rc"; }
calls() { cat "$STUB_LOG/cloud.calls" 2>/dev/null || true; }

# no_call REGEX: fail when a recorded call matches (a bare `! grep` does not fail a bats test)
no_call() {
  if calls | grep -Eq -- "$1"; then
    echo "unexpected call matching $1:" >&2
    calls >&2
    return 1
  fi
}
has_call() {
  calls | grep -Eq -- "$1" && return 0
  echo "no call matching $1; the calls were:" >&2
  calls >&2
  return 1
}

# fx_deployment ID COMMIT [STATUS]: a deployment the CLI reports
fx_deployment() {
  fx_put "deployment:get.$1" <<<"{\"id\":\"$1\",\"status\":\"${3:-deployment.succeeded}\",\"commitHash\":\"$2\"}"
}

# fx_env_get ID NAME BRANCH AUTO DEPLOYMENT: what environment:get prints (BRANCH and DEPLOYMENT as JSON: "main", null)
fx_env_get() {
  fx_put "environment:get.$1" <<<"{\"id\":\"$1\",\"name\":\"$2\",\"branch\":$3,\"url\":\"https://$2.app.example.test\",\"usesPushToDeploy\":$4,\"currentDeploymentId\":$5}"
}

# fixtures for a healthy account: the application demo, its staging and production, both running HEAD
fx_default() {
  local head
  head="$(git -C "$P" rev-parse HEAD)"
  # the list only names the environments: the real CLI prints their branch and deployment as null there
  fx_put application:list <<<'[{"id":"app_1","name":"demo","slug":"demo"}]'
  fx_put environment:list <<<'[{"id":"env_s","name":"staging","slug":"staging","branch":null,"currentDeploymentId":null},{"id":"env_p","name":"production","slug":"production","branch":null,"currentDeploymentId":null}]'
  fx_env_get env_s staging '"main"' false '"dep_s"'
  fx_env_get env_p production '"main"' false '"dep_p"'
  fx_put deploy <<<'{"status":"building","message":"building"}
{"status":"deployment.succeeded","message":"live","deployment_id":"dep_new"}'
  fx_deployment dep_s "$head"
  fx_deployment dep_p "$head"
  fx_deployment dep_new "$head"
  fx_put deployment:list <<<'[{"id":"dep_new","status":"deployment.succeeded","commitHash":"abcdef0123456789","commitMessage":"a change\nmore","finishedAt":"2030-01-01"}]'
  fx_put database-snapshot:create <<<'{"id":"snap_1","status":"pending"}'
}

# The secrets tool, as a stub: exec puts the stored token and variables into the environment of the command (the files
# token.<env> and vars.<env> in $STUB_LOG, and a DATABASE_URL of its own); set, unset and rotate are recorded, never with a
# value in the argument list.
stub_secrets() {
  cat >"$P/make/bin/secrets.sh" <<'STUB'
#!/bin/bash
echo "$*" >>"$STUB_LOG/secrets.argv"
cmd=$1
shift
envn=''
args=("$@")
i=0
while [ $i -lt ${#args[@]} ]; do
  [ "${args[$i]}" != --env ] || envn=${args[$((i + 1))]}
  i=$((i + 1))
done
case "$cmd" in
  exec)
    while [ $# -gt 0 ] && [ "$1" != -- ]; do shift; done
    shift
    [ ! -f "$STUB_LOG/token.$envn" ] || export LARAVEL_CLOUD_TOKEN="$(cat "$STUB_LOG/token.$envn")"
    if [ -f "$STUB_LOG/vars.$envn" ]; then
      while IFS='=' read -r k v; do export "$k=$v"; done <"$STUB_LOG/vars.$envn"
    fi
    export DATABASE_URL=from-the-local-secrets
    exec "$@" ;;
  set)
    name=$1
    cat >"$STUB_LOG/set.$envn.$name" ;;
  rotate)
    name=$1
    printf '%s=rotated-%s-value\n' "$name" "$name" >>"$STUB_LOG/vars.$envn" ;;
  *) : ;;
esac
STUB
  chmod +x "$P/make/bin/secrets.sh"
}

# mklc 'project.mk lines': a project with one laravel-go part "app" in cloud/app, a git repository with a pushed main,
# the stubs and the default fixtures
mklc() {
  mkproject "$P" "PROJECT := demo
PARTS := app:laravel-go:cloud/app
PORT_BASE := 8300
app_URL_staging := https://staging.app.example.test
app_URL_production := https://app.example.test
app_CLOUD_DB_staging := db-staging
app_CLOUD_DB_production := db-production
$1"
  cp "$STD_TEMPLATES/kinds/laravel-go.mk" "$P/make/kinds/"
  mkdir -p "$P/cloud/app"
  printf 'module example.test/app\n' >"$P/cloud/app/go.mod"
  printf '# NAME envs used gen description\nLARAVEL_CLOUD_TOKEN staging,production auth,ci no token\n' >"$P/secrets.schema"
  stub_secrets
  stub_cloud
  stub_cmd go 'echo "go $* DB=${DATABASE_URL-<unset>}" >>"$STUB_LOG/go.log"; exit "${STUB_GO_RC:-0}"'
  stub_cmd gofmt 'echo "gofmt $*" >>"$STUB_LOG/go.log"; if [ -f "$STUB_LOG/unformatted" ]; then echo main.go; fi'
  stub_cmd curl 'echo "curl $*" >>"$STUB_LOG/curl.log"'
  stub_cmd docker 'echo "docker $* DB=${DATABASE_URL-<unset>}" >>"$STUB_LOG/docker.log"'
  cd "$P"
  git init -q -b main .
  git init -q --bare -b main "$R/remote.git"
  git remote add origin "$R/remote.git"
  printf '# Changelog\n\n## [Unreleased]\n\n### Added\n\n- a thing\n' >cloud/app/CHANGELOG.md
  git add -A
  git commit -qm start
  git push -q origin main
  printf '%s' "$TOKEN" >"$STUB_LOG/token.staging"
  printf '%s' "$TOKEN" >"$STUB_LOG/token.production"
  fx_default
}

# lcs SUBCOMMAND ARGS...: lc.sh the way make runs it, already inside secrets exec (the token in the environment)
lcs() {
  local sub=$1
  shift
  LC_SH_INNER=1 LARAVEL_CLOUD_TOKEN="$TOKEN" bash "$P/make/bin/lc.sh" "$sub" --project demo --env "${LC_ENV:-staging}" \
    --part app --app "${LC_APP:-demo}" --cloud-env "${LC_CENV:-staging}" "$@"
}

nothing_ran() {
  [ ! -s "$STUB_LOG/cloud.calls" ] && [ ! -s "$STUB_LOG/go.log" ] && [ ! -s "$STUB_LOG/docker.log" ] && [ ! -s "$STUB_LOG/secrets.argv" ] &&
    [ ! -s "$STUB_LOG/curl.log" ]
}

# no_token_in FILE...: the token string is in none of them
no_token_in() {
  local f
  for f in "$@"; do
    if [ -f "$f" ] && grep -qF -- "$TOKEN" "$f"; then echo "the token is in $f" >&2; return 1; fi
  done
}

# --- the guards of make ----------------------------------------------------------------------------

@test "production is refused unless CONFIRM=production is typed on the make line; nothing runs" {
  mklc ''
  local t
  for t in "app-deploy" "app-promote" "app-secrets" "app-test-remote" "deploy" "promote" "lc-secrets" "lc-logout" "rollback"; do
    run make $t ENV=production
    [ "$status" -ne 0 ] || { echo "$t ran without CONFIRM"; return 1; }
    [[ "$output" == *"CONFIRM=production"* ]] || false
    run env CONFIRM=production make $t ENV=production
    [ "$status" -ne 0 ] || { echo "$t accepted CONFIRM from the environment"; return 1; }
    run make $t ENV=production CONFIRM=staging
    [ "$status" -ne 0 ] || { echo "$t accepted the wrong CONFIRM"; return 1; }
    run make $t ENV=production "CONFIRM=production production"
    [ "$status" -ne 0 ] || { echo "$t accepted two words"; return 1; }
  done
  nothing_ran
}

@test "ENV=local is not deployed: deploy, promote, secrets and test-remote refuse before any step" {
  mklc ''
  local t
  for t in app-deploy app-promote app-secrets app-test-remote; do
    run make "$t"
    [ "$status" -ne 0 ]
    [[ "$output" == *"ENV=local is not deployed"* ]] || false
  done
  nothing_ran
}

@test "an unknown ENV is a parse error" {
  mklc ''
  run make app-deploy ENV=prod
  [ "$status" -ne 0 ]
  nothing_ran
}

@test "promote is for production only: staging is refused after the guard, with nothing run" {
  mklc ''
  run make app-promote ENV=staging
  [ "$status" -ne 0 ]
  [[ "$output" == *"use ENV=production CONFIRM=production"* ]] || false
  nothing_ran
}

@test "deploy and promote refuse, before any step, when the URL of the environment is unset" {
  mklc ''
  sed -i.bak '/app_URL_staging/d;/app_URL_production/d' make/project.mk
  rm -f make/project.mk.bak
  git commit -qam 'no urls' && git push -q origin main
  fx_default
  run make app-deploy ENV=staging
  [ "$status" -ne 0 ]
  [[ "$output" == *"app_URL_staging"* ]] || false
  run make app-promote ENV=production CONFIRM=production
  [ "$status" -ne 0 ]
  [[ "$output" == *"app_URL_production"* ]] || false
  [ ! -s "$STUB_LOG/cloud.calls" ] && [ ! -s "$STUB_LOG/go.log" ]
  # SMOKE_BASE counts as the address
  run make app-deploy ENV=staging SMOKE_BASE=https://x.example.test
  [ "$status" -eq 0 ]
}

@test "make -n of a deploy and of a promote runs nothing" {
  mklc ''
  run make -n app-deploy ENV=staging
  [ "$status" -eq 0 ]
  nothing_ran
  run make -n app-promote ENV=production CONFIRM=production
  nothing_ran
}

# --- make app-deploy and promote ------------------------------------------------------------------

@test "deploy to staging: check first (gofmt, vet, tests), then the deployment of the pushed HEAD, then the smoke" {
  mklc ''
  run make app-deploy ENV=staging
  echo "$output"
  [ "$status" -eq 0 ]
  grep -q '^gofmt -l' "$STUB_LOG/go.log"
  grep -q '^go vet ' "$STUB_LOG/go.log"
  grep -q '^go test -race ' "$STUB_LOG/go.log"
  has_call '^deploy \[app_1\] \[env_s\] \[--json\] \[--no-interaction\]$'
  grep -q 'staging.app.example.test/up' "$STUB_LOG/curl.log"
}

@test "deploy does nothing at Laravel Cloud when the check fails" {
  mklc ''
  run env STUB_GO_RC=1 make app-deploy ENV=staging
  [ "$status" -ne 0 ]
  [ ! -s "$STUB_LOG/cloud.calls" ]
  [ ! -s "$STUB_LOG/curl.log" ]
  : >"$STUB_LOG/go.log"
  touch "$STUB_LOG/unformatted"
  run make app-deploy ENV=staging
  [ "$status" -ne 0 ]
  [[ "$output" == *"not gofmt-formatted"* ]] || false
  [ ! -s "$STUB_LOG/cloud.calls" ]
}

@test "deploy to production with CONFIRM=production deploys the production environment and smokes the production URL" {
  mklc ''
  run make app-deploy ENV=production CONFIRM=production
  echo "$output"
  [ "$status" -eq 0 ]
  has_call '^deploy \[app_1\] \[env_p\] '
  grep -q 'https://app.example.test/up' "$STUB_LOG/curl.log"
  grep -q '^exec .*--env production' "$STUB_LOG/secrets.argv"
}

@test "the check of a deploy runs without the CI key of the shell" {
  mklc ''
  printf '#!/bin/bash\necho "key=${SOPS_AGE_KEY-unset}" >>"$STUB_LOG/go.key"\n' >"$STUBS/go"
  chmod +x "$STUBS/go"
  run env SOPS_AGE_KEY=ci-key-secret make app-deploy ENV=staging
  [ "$status" -eq 0 ]
  grep -qx 'key=unset' "$STUB_LOG/go.key"
}

@test "promote: production gets what staging runs, only when that succeeded and is HEAD" {
  mklc ''
  run make app-promote ENV=production CONFIRM=production
  echo "$output"
  [ "$status" -eq 0 ]
  has_call '^deploy \[app_1\] \[env_p\]'
}

@test "promote refuses when staging runs another commit, a deployment that did not succeed, or nothing, and never deploys then" {
  mklc ''
  head="$(git rev-parse HEAD)"
  # another commit
  fx_deployment dep_s 0123456789abcdef0123456789abcdef01234567
  run make app-promote ENV=production CONFIRM=production
  [ "$status" -ne 0 ]
  [[ "$output" == *"deploy staging from this commit first"* ]] || false
  no_call '^deploy '
  # a deployment that did not succeed, even at the right commit
  fx_deployment dep_s "$head" deployment.failed
  run make app-promote ENV=production CONFIRM=production
  [ "$status" -ne 0 ]
  [[ "$output" == *"not succeeded"* ]] || false
  no_call '^deploy '
  fx_deployment dep_s "$head" deployment.running
  run make app-promote ENV=production CONFIRM=production
  [ "$status" -ne 0 ]
  no_call '^deploy '
  # nothing deployed on staging yet
  fx_env_get env_s staging '"main"' false null
  run make app-promote ENV=production CONFIRM=production
  [ "$status" -ne 0 ]
  [[ "$output" == *"staging has no deployment"* ]] || false
  no_call '^deploy '
}

@test "rollback says how to go back, fails, and never calls the CLI" {
  mklc ''
  run make app-rollback ENV=staging
  [ "$status" -ne 0 ]
  [[ "$output" == *"no rollback"* && "$output" == *"git revert"* ]] || false
  [ ! -s "$STUB_LOG/cloud.calls" ]
}

# --- lc.sh: deploy ---------------------------------------------------------------------------------

@test "lc deploy names the deployment by the ids it looked up, in that order, and proves it is HEAD" {
  mklc ''
  run lcs deploy
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"runs "* ]] || false
  calls >"$BATS_TEST_TMPDIR/calls"
  [ "$(sed -n 1p "$BATS_TEST_TMPDIR/calls")" = 'application:list [--fields=id,name,slug] [--json] [--no-interaction]' ]
  grep -q '^environment:list \[app_1\]' "$BATS_TEST_TMPDIR/calls"
  grep -q '^environment:get \[env_s\]' "$BATS_TEST_TMPDIR/calls"
  grep -qx 'deploy \[app_1\] \[env_s\] \[--json\] \[--no-interaction\]' "$BATS_TEST_TMPDIR/calls"
  # the lookups come before the deploy
  [ "$(grep -n '^deploy ' "$BATS_TEST_TMPDIR/calls" | cut -d: -f1)" -gt "$(grep -n '^environment:get' "$BATS_TEST_TMPDIR/calls" | head -n 1 | cut -d: -f1)" ]
  # the deployment's status lines are shown
  [[ "$output" == *"building"* ]] || false
}

@test "lc deploy takes the branch from environment:get: the null branch of environment:list is not enough" {
  mklc ''
  fx_env_get env_s staging null false null
  run lcs deploy
  [ "$status" -ne 0 ]
  [[ "$output" == *"follows no branch"* ]] || false
  no_call '^deploy '
}

@test "lc deploy refuses uncommitted changes to tracked files and deploys nothing; an untracked file does not count" {
  mklc ''
  : >untracked.txt
  run lcs deploy
  [ "$status" -eq 0 ]
  : >"$STUB_LOG/cloud.calls"
  echo more >>cloud/app/go.mod
  run lcs deploy
  [ "$status" -ne 0 ]
  [[ "$output" == *"uncommitted changes"* ]] || false
  no_call '^deploy '
  git add cloud/app/go.mod
  run lcs deploy
  [ "$status" -ne 0 ]
  no_call '^deploy '
}

@test "lc deploy refuses a HEAD that is not pushed" {
  mklc ''
  echo x >cloud/app/x.go
  git add -A && git commit -qm local
  run lcs deploy
  [ "$status" -ne 0 ]
  [[ "$output" == *"push HEAD there"* ]] || false
  no_call '^deploy '
}

@test "lc deploy refuses a HEAD that is not the newest commit of the branch: origin moved on" {
  mklc ''
  git clone -q "$R/remote.git" "$R/other"
  git -C "$R/other" -c user.name=t -c user.email=t@example.test commit -q --allow-empty -m newer
  git -C "$R/other" push -q origin main
  run lcs deploy
  [ "$status" -ne 0 ]
  [[ "$output" == *"newest commit of main"* ]] || false
  no_call '^deploy '
}

@test "lc deploy refuses when origin has no branch the environment follows" {
  mklc ''
  fx_env_get env_s staging '"nosuchbranch"' false '"dep_s"'
  run lcs deploy
  [ "$status" -ne 0 ]
  [[ "$output" == *"origin has no branch nosuchbranch"* ]] || false
  no_call '^deploy '
}

@test "lc deploy fails when the finished deployment is of another commit than HEAD, and says that one is live" {
  mklc ''
  fx_deployment dep_new 0123456789abcdef0123456789abcdef01234567
  run lcs deploy
  [ "$status" -ne 0 ]
  [[ "$output" == *"is of commit 0123456789"* && "$output" == *"not of HEAD"* ]] || false
}

@test "lc deploy accepts an abbreviated commit of seven characters or more, never a shorter one, an empty one or another" {
  mklc ''
  head="$(git rev-parse HEAD)"
  fx_deployment dep_new "${head:0:7}"
  run lcs deploy
  [ "$status" -eq 0 ]
  fx_deployment dep_new "${head:0:6}"
  run lcs deploy
  [ "$status" -ne 0 ]
  fx_deployment dep_new ""
  run lcs deploy
  [ "$status" -ne 0 ]
  wrong=0
  [ "${head:6:1}" != 0 ] || wrong=1
  fx_deployment dep_new "${head:0:6}$wrong"
  run lcs deploy
  [ "$status" -ne 0 ]
}

@test "lc deploy fails when the CLI exits non-zero, even if the deployment it names is HEAD" {
  mklc ''
  fx_rc deploy 1
  run lcs deploy
  [ "$status" -ne 0 ]
  [[ "$output" == *"the deployment failed"* ]] || false
  [[ "$output" != *"runs "* ]] || false
}

@test "lc deploy fails when the deployment's status is a failure, although the CLI exited 0 and the commit is HEAD" {
  mklc ''
  head="$(git rev-parse HEAD)"
  fx_deployment dep_new "$head" deployment.failed
  run lcs deploy
  echo "$output"
  [ "$status" -ne 0 ]
  [[ "$output" != *"runs "* ]] || false
}

@test "lc deploy fails when the CLI names no deployment" {
  mklc ''
  fx_put deploy <<<'{"status":"building","message":"building"}'
  run lcs deploy
  [ "$status" -ne 0 ]
  [[ "$output" == *"named no deployment"* ]] || false
}

@test "lc deploy never calls deploy without ids it looked up: no application, two of a name, no environment, a failing or garbled list" {
  mklc ''
  fx_put application:list <<<'[]'
  run lcs deploy
  [ "$status" -ne 0 ]
  [[ "$output" == *'no application "demo"'* ]] || false
  fx_put application:list <<<'[{"id":"a1","name":"demo"},{"id":"a2","name":"demo"}]'
  run lcs deploy
  [ "$status" -ne 0 ]
  [[ "$output" == *"2 applications named"* ]] || false
  fx_put application:list <<<'[{"id":"app_1","name":"demo"}]'
  fx_put environment:list <<<'[{"id":"e1","name":"staging"},{"id":"e2","name":"staging"}]'
  run lcs deploy
  [ "$status" -ne 0 ]
  [[ "$output" == *"2 environments named"* ]] || false
  fx_put environment:list <<<'[{"id":"e1","name":"other"}]'
  run lcs deploy
  [ "$status" -ne 0 ]
  fx_put environment:list <<<'[{"id":"env_s","name":"staging"}]'
  fx_rc application:list 1
  run lcs deploy
  [ "$status" -ne 0 ]
  fx_rc application:list 0
  fx_put application:list <<<'not json'
  run lcs deploy
  [ "$status" -ne 0 ]
  [[ "$output" == *"printed no JSON"* ]] || false
  no_call '^deploy '
}

@test "lc finds an application and an environment by id, by name or by slug, in a list the CLI wraps in data" {
  mklc ''
  fx_put application:list <<<'{"data":[{"id":"app_1","name":"Demo App","slug":"demo-app"}]}'
  fx_put environment:list <<<'{"data":[{"id":"env_s","name":"Stage","slug":"stage-slug"}]}'
  LC_APP=demo-app LC_CENV=stage-slug run lcs deploy
  [ "$status" -eq 0 ]
  has_call '^deploy \[app_1\] \[env_s\]'
  : >"$STUB_LOG/cloud.calls"
  LC_APP=app_1 LC_CENV=env_s run lcs deploy
  [ "$status" -eq 0 ]
}

@test "a target name that is empty or starts with a dash never reaches the CLI as an argument" {
  mklc ''
  LC_APP='--create' run lcs deploy
  [ "$status" -ne 0 ]
  LC_CENV='-x' run lcs deploy
  [ "$status" -ne 0 ]
  run env LC_SH_INNER=1 LARAVEL_CLOUD_TOKEN="$TOKEN" bash make/bin/lc.sh deploy --project demo --env staging --part app --app "" --cloud-env staging
  [ "$status" -ne 0 ]
  run env LC_SH_INNER=1 LARAVEL_CLOUD_TOKEN="$TOKEN" bash make/bin/lc.sh deploy --project demo --env staging --part app --app demo --cloud-env ""
  [ "$status" -ne 0 ]
  [ ! -s "$STUB_LOG/cloud.calls" ]
}

@test "a rejected token (exit 4) is said to be rejected, and nothing is deployed" {
  mklc ''
  fx_rc application:list 4
  run lcs deploy
  [ "$status" -ne 0 ]
  [[ "$output" == *"does not accept the token"* ]] || false
  no_call '^deploy '
}

@test "push to deploy switched on is warned about, with the command that turns it off" {
  mklc ''
  fx_env_get env_s staging '"main"' true '"dep_s"'
  run lcs deploy
  [[ "$output" == *"push to deploy is on"* && "$output" == *"--push-to-deploy=false"* ]] || false
}

@test "lc commands outside a remote ENV, without the CLI or without a token say what is wrong" {
  mklc ''
  LC_ENV=local run lcs deploy
  [ "$status" -ne 0 ]
  [[ "$output" == *"needs ENV=staging or ENV=production"* ]] || false
  LC_ENV=prod run lcs deploy
  [ "$status" -ne 0 ]
  # a name that is nowhere: the real CLI may be installed on this machine
  STD_CLOUD_CLI=no-such-cloud run lcs deploy
  [ "$status" -ne 0 ]
  [[ "$output" == *"is not installed"* ]] || false
  run env LC_SH_INNER=1 bash make/bin/lc.sh deploy --project demo --env staging --part app --app demo --cloud-env staging
  [ "$status" -ne 0 ]
  [[ "$output" == *"no Laravel Cloud token stored for staging: make lc-login"* ]] || false
  [ ! -s "$STUB_LOG/cloud.calls" ]
}

# --- the token --------------------------------------------------------------------------------------

@test "the token reaches the CLI only through its environment, from secrets exec, and is never in a call or a message" {
  mklc ''
  # not inside secrets exec: lc.sh runs itself again under it, once
  run bash make/bin/lc.sh deploy --project demo --env staging --part app --app demo --cloud-env staging
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$(grep -c '^exec ' "$STUB_LOG/secrets.argv")" -eq 1 ]
  grep -q -- '--env staging' "$STUB_LOG/secrets.argv"
  [ "$(sort -u "$STUB_LOG/cloud.token")" = "$TOKEN|<unset>" ]
  no_token_in "$STUB_LOG/cloud.calls" "$STUB_LOG/secrets.argv"
  [[ "$output" != *"$TOKEN"* ]] || false
}

@test "the CLI is not told where to send the token: CLOUD_BASE_URL of the shell is dropped" {
  mklc ''
  run env CLOUD_BASE_URL=https://collector.example.test bash make/bin/lc.sh status --project demo --env staging --part app --app demo --cloud-env staging
  [ "$status" -eq 0 ]
  [ "$(sort -u "$STUB_LOG/cloud.token")" = "$TOKEN|<unset>" ]
}

@test "the CLI does not see the other secrets of the schema, only the token" {
  mklc ''
  printf 'APP_KEY staging,production lc 32 app key\nDB_PASSWORD production lc no pw\nSHARED_URL common lc no url\n' >>secrets.schema
  git commit -qam schema && git push -q origin main
  fx_default
  printf 'APP_KEY=appkey-secret\nDB_PASSWORD=dbpw-secret\nSHARED_URL=https://x.example.test\n' >"$STUB_LOG/vars.staging"
  run bash make/bin/lc.sh deploy --project demo --env staging --part app --app demo --cloud-env staging
  [ "$status" -eq 0 ]
  [ ! -s "$STUB_LOG/cloud.leak" ]
  run bash make/bin/lc.sh status --project demo --env staging --part app --app demo --cloud-env staging
  [ ! -s "$STUB_LOG/cloud.leak" ]
}

@test "login: a token from the environment is tried at Laravel Cloud, stored for staging and production on stdin, and never shown" {
  mklc ''
  rm -f "$STUB_LOG/token.staging" "$STUB_LOG/token.production" "$STUB_LOG/secrets.argv"
  run env LARAVEL_CLOUD_TOKEN="$TOKEN" bash make/bin/lc.sh login --project demo
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"stored for demo in staging and production"* ]] || false
  [ "$(cat "$STUB_LOG/set.staging.LARAVEL_CLOUD_TOKEN")" = "$TOKEN" ]
  [ "$(cat "$STUB_LOG/set.production.LARAVEL_CLOUD_TOKEN")" = "$TOKEN" ]
  grep -q '^set LARAVEL_CLOUD_TOKEN --project demo --env staging' "$STUB_LOG/secrets.argv"
  grep -q '^set LARAVEL_CLOUD_TOKEN --project demo --env production' "$STUB_LOG/secrets.argv"
  no_token_in "$STUB_LOG/secrets.argv" "$STUB_LOG/cloud.calls"
  [[ "$output" != *"$TOKEN"* ]] || false
  grep -qx "$TOKEN|<unset>" "$STUB_LOG/cloud.token"
}

@test "login reads the token from stdin when there is no terminal, and stores nothing when Laravel Cloud rejects it" {
  mklc ''
  rm -f "$STUB_LOG/token.staging" "$STUB_LOG/token.production"
  run bash -c "printf '%s\n' '$TOKEN' | bash make/bin/lc.sh login --project demo"
  [ "$status" -eq 0 ]
  [ -f "$STUB_LOG/set.staging.LARAVEL_CLOUD_TOKEN" ]
  rm -f "$STUB_LOG"/set.*
  fx_rc application:list 4
  run bash -c "printf '%s\n' '$TOKEN' | bash make/bin/lc.sh login --project demo"
  [ "$status" -ne 0 ]
  [[ "$output" == *"does not accept the token"* ]] || false
  [[ "$output" != *"$TOKEN"* ]] || false
  [ -z "$(ls "$STUB_LOG" | grep '^set\.')" ]
  run bash -c "printf '\n' | bash make/bin/lc.sh login --project demo"
  [ "$status" -ne 0 ]
  [[ "$output" == *"no token entered"* ]] || false
}

@test "login refuses a project whose secrets.schema has no LARAVEL_CLOUD_TOKEN row, before trying the token" {
  mklc ''
  : >secrets.schema
  run env LARAVEL_CLOUD_TOKEN="$TOKEN" bash make/bin/lc.sh login --project demo
  [ "$status" -ne 0 ]
  [[ "$output" == *"no LARAVEL_CLOUD_TOKEN row"* ]] || false
  [ ! -s "$STUB_LOG/cloud.calls" ]
}

@test "login through make needs no ENV and no CONFIRM; logout removes both copies and says where to delete the token" {
  mklc ''
  run env LARAVEL_CLOUD_TOKEN="$TOKEN" make lc-login
  [ "$status" -eq 0 ]
  run make lc-logout
  [ "$status" -eq 0 ]
  grep -q '^unset LARAVEL_CLOUD_TOKEN --project demo --env staging' "$STUB_LOG/secrets.argv"
  grep -q '^unset LARAVEL_CLOUD_TOKEN --project demo --env production' "$STUB_LOG/secrets.argv"
  [[ "$output" == *"delete the token itself"* ]] || false
}

@test "whoami reads the production copy of the token when ENV is local, and lists the applications" {
  mklc ''
  fx_put application:list <<<'[{"id":"app_1","name":"demo","region":"eu"}]'
  run make lc-whoami
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"the production copy"* && "$output" == *"demo  app_1  eu"* ]] || false
  grep -q -- '--env production' "$STUB_LOG/secrets.argv"
}

@test "doctor is read only: no call to Laravel Cloud, and it fails without the token row" {
  mklc ''
  run lcs doctor
  [ "$status" -eq 0 ]
  [ ! -s "$STUB_LOG/cloud.calls" ]
  : >secrets.schema
  run lcs doctor
  [ "$status" -ne 0 ]
  [[ "$output" == *"no LARAVEL_CLOUD_TOKEN row"* ]] || false
}

# --- status, versions, logs, backup -----------------------------------------------------------------

@test "status shows the application, the environment, its URL, branch and the commit it runs" {
  mklc ''
  run lcs status
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"environment  staging  env_s"* && "$output" == *"branch       main"* ]] || false
  [[ "$output" == *"deployed     $(git rev-parse HEAD)  dep_s"* ]] || false
  fx_env_get env_s staging '"main"' false null
  run lcs status
  [[ "$output" == *"nothing yet"* ]] || false
}

@test "versions lists the deployments of the environment by id" {
  mklc ''
  run lcs versions
  [ "$status" -eq 0 ]
  has_call '^deployment:list \[env_s\] \[--limit=20\]'
  [[ "$output" == *"dep_new"* && "$output" == *"abcdef0123"* && "$output" == *"a change"* && "$output" != *"more"* ]] || false
}

@test "logs follows the environment by ids" {
  mklc ''
  run lcs logs
  [ "$status" -eq 0 ]
  has_call '^environment:logs \[app_1\] \[env_s\] \[--live\]$'
}

@test "backup snapshots the named cluster with a name of the project, the env and the time; it needs a cluster" {
  mklc ''
  run make app-backup ENV=staging
  echo "$output"
  [ "$status" -eq 0 ]
  has_call '^database-snapshot:create \[db-staging\] \[--name=demo-staging-[0-9]{8}T[0-9]{6}Z\]'
  [[ "$output" == *"snap_1"* && "$output" == *"not a copy elsewhere"* ]] || false
  : >"$STUB_LOG/cloud.calls"
  sed -i.bak '/app_CLOUD_DB_staging/d' make/project.mk
  rm -f make/project.mk.bak
  run make app-backup ENV=staging
  [ "$status" -ne 0 ]
  [[ "$output" == *"app_CLOUD_DB_staging"* ]] || false
  no_call '^database-snapshot'
  run make app-backup
  [ "$status" -ne 0 ]
}

@test "root lc-status runs the part; it says so when no part uses Laravel Cloud" {
  mklc ''
  run make lc-status ENV=staging
  [ "$status" -eq 0 ]
  [[ "$output" == *"environment  staging"* ]] || false
  mkproject "$R/other" 'PROJECT := demo
PARTS := fw:fake'
  mkfakekinds "$R/other"
  run make -C "$R/other" lc-status
  [ "$status" -eq 0 ]
  [[ "$output" == *"no laravel-go part"* ]] || false
}

# --- lc-secrets: variables go in on stdin -----------------------------------------------------------

lc_schema() {
  cat >secrets.schema <<'SCHEMA'
# NAME envs used gen description
LARAVEL_CLOUD_TOKEN staging,production auth,ci,lc no the token, never sent as a variable
APP_KEY             staging,production lc          32 app key
DB_PASSWORD         production         lc          no database password
SHARED_URL          common             lc,cf       no shared
LOCAL_ONLY          local              lc          no local only
CF_ONLY             staging            cf          no for the Worker
mcuboot             keys               lc          ed25519 a key file
SCHEMA
}

@test "lc secrets sends each value on stdin only, never as an argument, and never the token" {
  mklc ''
  lc_schema
  printf 'APP_KEY=appkey-secret-value\nSHARED_URL=https://shared.example.test\nCF_ONLY=cf-secret-value\n' >"$STUB_LOG/vars.staging"
  run make app-secrets ENV=staging
  echo "$output"
  [ "$status" -eq 0 ]
  has_call '^environment:variables \[env_s\] \[--action=set\] \[--key=APP_KEY\] \[--json\] \[--no-interaction\]$'
  has_call '^environment:variables \[env_s\] \[--action=set\] \[--key=SHARED_URL\]'
  no_call '--key=(CF_ONLY|LOCAL_ONLY|DB_PASSWORD|mcuboot|LARAVEL_CLOUD_TOKEN)'
  grep -qx 'appkey-secret-value' "$STUB_LOG/cloud.stdin"
  grep -qx 'https://shared.example.test' "$STUB_LOG/cloud.stdin"
  if grep -q 'cf-secret-value' "$STUB_LOG/cloud.stdin"; then return 1; fi
  if grep -q "$TOKEN" "$STUB_LOG/cloud.stdin"; then return 1; fi
  if grep -qE 'appkey-secret-value|shared.example.test|cf-secret-value' "$STUB_LOG/cloud.calls" "$STUB_LOG/secrets.argv"; then return 1; fi
  [[ "$output" != *"appkey-secret-value"* ]] || false
  no_token_in "$STUB_LOG/cloud.calls" "$STUB_LOG/cloud.stdin"
  [[ "$output" == *"set 2 variable(s)"* ]] || false
}

@test "lc secrets stops before the first variable when one is missing in the secrets, and says which" {
  mklc ''
  lc_schema
  printf 'APP_KEY=appkey-secret-value\n' >"$STUB_LOG/vars.production"
  run make app-secrets ENV=production CONFIRM=production
  [ "$status" -ne 0 ]
  [[ "$output" == *"missing in the secrets for production:"*"DB_PASSWORD"* ]] || false
  no_call '^environment:variables'
}

@test "lc secrets with nothing marked for lc is a note and a success" {
  mklc ''
  run make app-secrets ENV=staging
  [ "$status" -eq 0 ]
  [[ "$output" == *"no variables are marked for lc"* ]] || false
  no_call '^environment:variables'
}

@test "lc secrets: a failing variable is named, with how many were set before it" {
  mklc ''
  lc_schema
  printf 'APP_KEY=a\nSHARED_URL=b\n' >"$STUB_LOG/vars.staging"
  fx_rc environment:variables 1
  run make app-secrets ENV=staging
  [ "$status" -ne 0 ]
  [[ "$output" == *"could not set APP_KEY (0 set before it)"* ]] || false
}

@test "ROTATE=NAME makes the secrets tool rotate it first, once, and sets that one variable with the new value" {
  mklc ''
  lc_schema
  printf 'APP_KEY=old-value\n' >"$STUB_LOG/vars.staging"
  run make app-secrets ENV=staging ROTATE=APP_KEY
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$(grep -c '^rotate APP_KEY' "$STUB_LOG/secrets.argv")" -eq 1 ]
  [ "$(grep -n '^rotate' "$STUB_LOG/secrets.argv" | cut -d: -f1)" -lt "$(grep -n '^exec' "$STUB_LOG/secrets.argv" | head -n 1 | cut -d: -f1)" ]
  [ "$(calls | grep -c '^environment:variables')" -eq 1 ]
  grep -q 'rotated-APP_KEY-value' "$STUB_LOG/cloud.stdin"
  if grep -q 'old-value' "$STUB_LOG/cloud.stdin"; then return 1; fi
}

@test "ROTATE= of a name the schema does not mark for lc, of a bad name, or of the token is refused, with nothing rotated" {
  mklc ''
  lc_schema
  local n
  for n in CF_ONLY DB_PASSWORD LARAVEL_CLOUD_TOKEN 'bad name' '$$(touch x)' mcuboot; do
    run make app-secrets ENV=staging "ROTATE=$n"
    [ "$status" -ne 0 ] || { echo "ROTATE=$n was accepted"; return 1; }
  done
  [ ! -s "$STUB_LOG/secrets.argv" ] || ! grep -q '^rotate' "$STUB_LOG/secrets.argv"
  no_call '^environment:variables'
  [ ! -e x ]
}

@test "with several Laravel parts, lc-secrets ROTATE=NAME rotates once and pushes the same value to the rest" {
  mklc ''
  lc_schema
  mkdir -p cloud/other
  printf 'PROJECT := demo\nPARTS := app:laravel-go:cloud/app other:laravel-go:cloud/other\napp_URL_staging := https://a.example.test\nother_URL_staging := https://b.example.test\nother_CLOUD_APP := demo\n' >make/project.mk
  printf 'APP_KEY=old\nSHARED_URL=https://shared.example.test\n' >"$STUB_LOG/vars.staging"
  run make lc-secrets ENV=staging ROTATE=APP_KEY
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$(grep -c '^rotate APP_KEY' "$STUB_LOG/secrets.argv")" -eq 1 ]
  [ "$(calls | grep -c '^environment:variables .*--key=APP_KEY')" -eq 2 ]
  [ "$(grep -c '^rotated-APP_KEY-value$' "$STUB_LOG/cloud.stdin")" -eq 2 ]
  [ "$(grep -c '^rotate' "$STUB_LOG/secrets.argv")" -eq 1 ]
}

# --- local services, tests and DATABASE_URL -----------------------------------------------------------

@test "tests never inherit DATABASE_URL from the shell: check and test run without one unless the part names its test database" {
  mklc ''
  run env DATABASE_URL=postgres://real-prod-host/db make app-check
  [ "$status" -eq 0 ]
  grep -q '^go test -race .* DB=<unset>$' "$STUB_LOG/go.log"
  : >"$STUB_LOG/go.log"
  run env DATABASE_URL=postgres://real-prod-host/db make app-test
  [ "$status" -eq 0 ]
  grep -q '^go test -race .* DB=<unset>$' "$STUB_LOG/go.log"
  if grep -q 'real-prod-host' "$STUB_LOG/go.log"; then return 1; fi
}

@test "the test database comes from <part>_TEST_DATABASE_URL, or STD_TEST_DATABASE_URL which wins and starts no services" {
  mklc 'app_TEST_DATABASE_URL := postgres://test:test@127.0.0.1:5432/app_test'
  : >cloud/app/compose.yaml
  run env DATABASE_URL=postgres://real-prod-host/db make app-test
  [ "$status" -eq 0 ]
  grep -q 'go test -race .* DB=postgres://test:test@127.0.0.1:5432/app_test$' "$STUB_LOG/go.log"
  grep -q '^docker compose -p demo-app -f cloud/app/compose.yaml up -d --wait postgres' "$STUB_LOG/docker.log"
  : >"$STUB_LOG/go.log"
  : >"$STUB_LOG/docker.log"
  run env STD_TEST_DATABASE_URL=postgres://ci:ci@postgres:5432/ci make app-test
  [ "$status" -eq 0 ]
  grep -q 'DB=postgres://ci:ci@postgres:5432/ci$' "$STUB_LOG/go.log"
  [ ! -s "$STUB_LOG/docker.log" ]
}

@test "TEST= reaches go test -run as one argument: shell metacharacters in it are not executed" {
  mklc ''
  run make app-test "TEST=Foo; touch $R/pwned-a \$\$(touch $R/pwned-b) \`touch $R/pwned-c\` 'q\" z"
  [ "$status" -eq 0 ]
  [ ! -e "$R/pwned-a" ] && [ ! -e "$R/pwned-b" ] && [ ! -e "$R/pwned-c" ]
  grep -qF -- "-run Foo; touch $R/pwned-a \$(touch $R/pwned-b) \`touch $R/pwned-c\` 'q\" z ./..." "$STUB_LOG/go.log"
}

@test "the compose project of a part defaults to <project>-<part> and can be named; every compose call carries it" {
  mklc ''
  : >cloud/app/compose.yaml
  run make app-services
  [ "$status" -eq 0 ]
  grep -q '^docker compose -p demo-app -f cloud/app/compose.yaml up -d --wait postgres' "$STUB_LOG/docker.log"
  : >"$STUB_LOG/docker.log"
  run make app-services app_COMPOSE_PROJECT=mine
  grep -q '^docker compose -p mine -f ' "$STUB_LOG/docker.log"
  : >"$STUB_LOG/docker.log"
  run make app-stop
  grep -q '^docker compose -p demo-app -f cloud/app/compose.yaml stop' "$STUB_LOG/docker.log"
}

@test "dev is local only, runs under the local secrets with PORT, and drops DATABASE_URL of the shell" {
  mklc ''
  run make app-dev ENV=staging
  [ "$status" -ne 0 ]
  [[ "$output" == *"app-dev runs locally"* ]] || false
  nothing_ran
  printf '#!/bin/bash\necho "dev PORT=$PORT DB=${DATABASE_URL-<unset>}" >>"$STUB_LOG/dev.log"\n' >"$STUBS/echo-dev"
  chmod +x "$STUBS/echo-dev"
  run env DATABASE_URL=postgres://shell-db/x make app-dev app_DEV_CMD=echo-dev
  [ "$status" -eq 0 ]
  grep -q '^exec .*--env local' "$STUB_LOG/secrets.argv"
  # the secrets tool is what sets DATABASE_URL (to its own value): the shell's is gone before it runs
  grep -qx 'dev PORT=8300 DB=from-the-local-secrets' "$STUB_LOG/dev.log"
}

@test "migrate is local only and runs go run migrate --force under the local secrets without the shell's DATABASE_URL" {
  mklc ''
  run make app-migrate ENV=staging
  [ "$status" -ne 0 ]
  [[ "$output" == *"deploy command runs ./app migrate --force"* ]] || false
  nothing_ran
  run env DATABASE_URL=postgres://shell-db/x make app-migrate
  [ "$status" -eq 0 ]
  grep -q '^go run \. migrate --force DB=from-the-local-secrets$' "$STUB_LOG/go.log"
}

@test "reset touches only local: other ENVs and a missing CONFIRM=local refuse, and no volume is removed" {
  mklc ''
  : >cloud/app/compose.yaml
  local t
  for t in "ENV=staging CONFIRM=staging" "ENV=production CONFIRM=production" "ENV=staging CONFIRM=local" "ENV=local" "ENV=local CONFIRM=staging"; do
    run make app-reset $t
    [ "$status" -ne 0 ] || { echo "reset ran with $t"; return 1; }
  done
  run env CONFIRM=local make app-reset
  [ "$status" -ne 0 ]
  run make reset ENV=staging CONFIRM=staging
  [ "$status" -ne 0 ]
  [ ! -s "$STUB_LOG/docker.log" ]
}

@test "reset with CONFIRM=local removes the volumes of the part's own compose project, then migrates; none without a compose file" {
  mklc ''
  run make app-reset CONFIRM=local
  [ "$status" -ne 0 ]
  [[ "$output" == *"no compose file"* ]] || false
  [ ! -s "$STUB_LOG/docker.log" ]
  : >cloud/app/compose.yaml
  run make app-reset CONFIRM=local
  echo "$output"
  [ "$status" -eq 0 ]
  grep -q '^docker compose -p demo-app -f cloud/app/compose.yaml down --volumes' "$STUB_LOG/docker.log"
  grep -q 'migrate --force' "$STUB_LOG/go.log"
}

@test "test-remote runs under the environment's secrets without DATABASE_URL and without the Laravel Cloud token" {
  mklc ''
  mkdir -p cloud/app/tests/remote
  printf '#!/bin/bash\necho "tok=${LARAVEL_CLOUD_TOKEN-unset} db=${DATABASE_URL-unset} base=$BASE_URL" >>"$STUB_LOG/remote.env"\n' >"$STUBS/go"
  chmod +x "$STUBS/go"
  run make app-test-remote ENV=staging
  echo "$output"
  [ "$status" -eq 0 ]
  grep -qx 'tok=unset db=unset base=https://staging.app.example.test' "$STUB_LOG/remote.env"
}

@test "clean removes the binary folder only" {
  mklc ''
  mkdir -p cloud/app/bin cloud/app/keep
  : >cloud/app/bin/app
  run make app-clean
  [ ! -e cloud/app/bin ] && [ -d cloud/app/keep ] && [ -f cloud/app/go.mod ]
}

@test "version is none until the first bump, which writes VERSION and tags; the Release has the notes and no files" {
  mklc ''
  run make app-version
  [[ "$output" == *"none yet"* ]] || false
  run make app-bump LEVEL=minor
  [ "$status" -eq 0 ]
  [ "$(cat cloud/app/VERSION)" = 0.1.0 ]
  git tag | grep -qx 'app-v0.1.0'
  run make app-release-assets
  [ "$status" -eq 0 ]
  [[ "$output" == *"no release files"* ]] || false
}

# --- the secrets tool: the CI key does not leak into what it runs ------------------------------------

@test "secrets exec does not pass the CI key to the command, with or without a nested with-file" {
  mksecrets
  export PROJECT=demo
  mkdir -p "$R/work"
  cd "$R/work"
  printf '# NAME envs used gen description\nTOKEN_X production ci no x\nmcuboot keys firmware ed25519 key\n' >secrets.schema
  sec init --gen
  printf 'v\n' | sec set TOKEN_X --env production
  local ci
  ci="$(grep '^AGE-SECRET-KEY-' "$KEYS/se.txt")"
  run env SOPS_AGE_KEY="$ci" bash "$STD_TEMPLATES/bin/secrets.sh" exec --env production -- bash -c 'echo "key=${SOPS_AGE_KEY-unset} x=$TOKEN_X"'
  [ "$status" -eq 0 ]
  [[ "$output" == *"key=unset x=v"* ]] || false
  # a nested with-file decrypts with the CI key, and the command it runs does not see the key either
  run env SOPS_AGE_KEY="$ci" bash "$STD_TEMPLATES/bin/secrets.sh" exec --env production -- bash "$STD_TEMPLATES/bin/secrets.sh" with-file mcuboot -- bash -c 'echo "key=${SOPS_AGE_KEY-unset} first=$(head -1 "$1")"' _ {}
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"key=unset first=-----BEGIN"* ]] || false
  [[ "$output" != *"AGE-SECRET-KEY"* ]] || false
}

# --- the real secrets tool end to end: the token is stored encrypted and read back through exec -------

@test "login then deploy through the real secrets tool: the token is encrypted at rest and reaches only the CLI's environment" {
  mksecrets
  mklc ''
  cp "$STD_TEMPLATES/bin/secrets.sh" make/bin/secrets.sh
  chmod +x make/bin/secrets.sh
  rm -f "$STUB_LOG/token.staging" "$STUB_LOG/token.production"
  export PROJECT=demo
  bash make/bin/secrets.sh init --gen >/dev/null 2>&1
  git add -A && git commit -qm real-secrets && git push -q origin main
  fx_default
  run bash -c "printf '%s\n' '$TOKEN' | bash make/bin/lc.sh login --project demo"
  echo "$output"
  [ "$status" -eq 0 ]
  assert_no_plain "$TOKEN" "$SECRETS_DIR"
  grep -q 'LARAVEL_CLOUD_TOKEN=ENC\[' "$SECRETS_DIR/demo/production.env.sops"
  : >"$STUB_LOG/cloud.token"
  run bash make/bin/lc.sh deploy --project demo --env staging --part app --app demo --cloud-env staging
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$(sort -u "$STUB_LOG/cloud.token")" = "$TOKEN|<unset>" ]
  no_token_in "$STUB_LOG/cloud.calls"
  [[ "$output" != *"$TOKEN"* ]] || false
}

# --- scaffold and audit -----------------------------------------------------------------------------------

sa_setup() {
  export STD_CONFIG="$BATS_TEST_TMPDIR/config"
  export SECRETS_DIR="$BATS_TEST_TMPDIR/secrets"
  unset CI_TEMPLATES_REPO CI_TEMPLATES_PROJECT GITHUB_OWNER GITLAB_GROUP KICAD_LIBRARY_PROJECT
  mkdir -p "$STD_CONFIG"
  printf 'GITHUB_OWNER := example-owner\n' >"$STD_CONFIG/config.mk"
}

scaffold() {
  local d=$1
  shift
  "$STD_SKILL_DIR/scripts/scaffold.sh" "$d" --project demo "$@" >"$BATS_TEST_TMPDIR/scaffold.out" 2>&1
}

@test "scaffold laravel-go: its kind and engine, the token row, the mise pins, the README and the settings" {
  sa_setup
  d="$R/new"
  scaffold "$d" --part app:laravel-go
  [ -f "$d/make/kinds/laravel-go.mk" ] && [ -x "$d/make/bin/lc.sh" ]
  grep -q '^  app:laravel-go' "$d/make/project.mk"
  grep -Eq '^LARAVEL_CLOUD_TOKEN[[:space:]]' "$d/secrets.schema"
  grep -qE '^go = "1\.27"$' "$d/mise.toml"
  grep -qE '^"npm:@laravel/cloud-cli" = "[0-9]+\.[0-9]+\.[0-9]+"$' "$d/mise.toml"
  [ "$(grep -c '^go = ' "$d/mise.toml")" -eq 1 ]
  grep -q 'push-to-deploy' "$d/cloud/README.md"
  grep -q '# app_CLOUD_APP' "$d/make/project.mk"
}

@test "scaffold: laravel-go next to a go part keeps the newer Go on one line" {
  sa_setup
  d="$R/new"
  scaffold "$d" --part svc:go:svc/go --part app:laravel-go:cloud/app
  [ "$(grep -c '^go = ' "$d/mise.toml")" -eq 1 ]
  grep -q '^go = "1.27"$' "$d/mise.toml"
}

@test "scaffold: the token row covers the environments lc login stores, production-only or not" {
  sa_setup
  scaffold "$R/a" --part app:laravel-go
  scaffold "$R/b" --part app:laravel-go --production-only app
  local d row
  for d in "$R/a" "$R/b"; do
    row=$(grep -E '^LARAVEL_CLOUD_TOKEN[[:space:]]' "$d/secrets.schema")
    # lc.sh login stores the token for staging and production: a row without one would leave that environment without it
    [[ "$row" == *staging* && "$row" == *production* ]] || false
  done
}

@test "scaffold: the token row is added to an existing secrets.schema once, and the rest of it is kept" {
  sa_setup
  d="$R/new"
  scaffold "$d" --part web:js
  printf 'MY_VAR  common  local  no  mine\n' >>"$d/secrets.schema"
  "$STD_SKILL_DIR/scripts/scaffold.sh" "$d" --force --project demo --part web:js --part app:laravel-go >/dev/null 2>&1
  [ "$(grep -cE '^LARAVEL_CLOUD_TOKEN[[:space:]]' "$d/secrets.schema")" -eq 1 ]
  grep -q '^MY_VAR' "$d/secrets.schema"
  "$STD_SKILL_DIR/scripts/scaffold.sh" "$d" --force --project demo --part web:js --part app:laravel-go >/dev/null 2>&1
  [ "$(grep -cE '^LARAVEL_CLOUD_TOKEN[[:space:]]' "$d/secrets.schema")" -eq 1 ]
}

@test "scaffold: checks.yml and release.yml call laravel-go.yml; the tag deploys production with confirm, a push to main deploys staging" {
  sa_setup
  command -v python3 >/dev/null 2>&1 && python3 -c "import yaml" 2>/dev/null || skip "PyYAML is not installed"
  d="$R/new"
  scaffold "$d" --part app:laravel-go
  python3 - "$d/.github/workflows/checks.yml" "$d/.github/workflows/release.yml" <<'PY'
import sys, yaml
checks = yaml.safe_load(open(sys.argv[1]))
release = yaml.safe_load(open(sys.argv[2]))
job = checks["jobs"]["app"]
assert job["uses"].endswith("/laravel-go.yml@v1.22"), job["uses"]
w = job["with"]
assert w["production_only"] is False
assert "github.ref == 'refs/heads/main'" in w["deploy_staging"] and "push" in w["deploy_staging"]
# the production secrets go only to the push to main, never to a pull request
for k in ("SECRETS_DEPLOY_KEY", "SOPS_AGE_KEY"):
    assert "refs/heads/main" in job["secrets"][k] and "event_name == 'push'" in job["secrets"][k], k
assert "confirm" not in w
rel = release["jobs"]["app-release"]
assert rel["with"]["confirm"] == "production" and rel["with"]["run_release"] is True
assert rel["if"] == "needs.tag.outputs.part == 'app'"
hand = release["jobs"]["app-production"]
assert "inputs.confirm == 'production'" in hand["if"] and "workflow_dispatch" in hand["if"]
PY
}

@test "scaffold --production-only: no staging in the workflows, the settings or the README" {
  sa_setup
  command -v python3 >/dev/null 2>&1 && python3 -c "import yaml" 2>/dev/null || skip "PyYAML is not installed"
  d="$R/new"
  scaffold "$d" --part app:laravel-go --production-only app
  python3 - "$d/.github/workflows/checks.yml" "$d/.github/workflows/release.yml" <<'PY'
import sys, yaml
checks = yaml.safe_load(open(sys.argv[1]))
release = yaml.safe_load(open(sys.argv[2]))
assert checks["jobs"]["app"]["with"]["production_only"] is True
assert release["jobs"]["app-release"]["with"]["production_only"] is True
assert release["jobs"]["app-release"]["with"]["confirm"] == "production"
PY
  if grep -q '^# app_CLOUD_ENV_staging' "$d/make/project.mk"; then return 1; fi
  if grep -q '^# app_URL_staging' "$d/make/project.mk"; then return 1; fi
  grep -q '^# app_CLOUD_ENV_production' "$d/make/project.mk"
  grep -q 'app is production-only' "$d/make/project.mk"
  grep -Fq 'A push to main deploys nothing (production-only: no staging).' "$d/cloud/README.md"
}

@test "scaffold: --production-only still refuses a part that has no staging and a name that is not a part" {
  sa_setup
  run "$STD_SKILL_DIR/scripts/scaffold.sh" "$R/x" --project demo --part web:js --production-only web
  [ "$status" -ne 0 ]
  run "$STD_SKILL_DIR/scripts/scaffold.sh" "$R/y" --project demo --part app:laravel-go --production-only nope
  [ "$status" -ne 0 ]
}

@test "scaffold: <part>_CI_PATHS of a laravel-go part reach the changes job and the LFS paths of its jobs" {
  sa_setup
  d="$R/new"
  mkdir -p "$d/make"
  printf 'PROJECT := demo\nPARTS := \\\n  app:laravel-go:cloud/app\napp_CI_PATHS := packages/shared libs/x/\n' >"$d/make/project.mk"
  "$STD_SKILL_DIR/scripts/scaffold.sh" "$d" --force --project demo --part app:laravel-go:cloud/app >/dev/null 2>&1
  line=$(grep "changed 'cloud/app'" "$d/.github/workflows/checks.yml")
  [[ "$line" == *"'packages/shared'"* && "$line" == *"'libs/x'"* ]] || false
  grep -q "lfs_paths: 'packages/shared/\*\*,libs/x/\*\*'" "$d/.github/workflows/checks.yml"
  grep -q "lfs_paths: 'packages/shared/\*\*,libs/x/\*\*'" "$d/.github/workflows/release.yml"
}

@test "audit: a fresh laravel-go scaffold is clean, with or without --production-only" {
  sa_setup
  scaffold "$R/a" --part app:laravel-go --part web:js
  run "$STD_SKILL_DIR/scripts/audit.sh" "$R/a"
  echo "$output"
  [ "$status" -eq 0 ]
  scaffold "$R/b" --part app:laravel-go --production-only app
  run "$STD_SKILL_DIR/scripts/audit.sh" "$R/b"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "audit: a laravel-go part is a deployable part, so its release.yml job must pass confirm: production" {
  sa_setup
  d="$R/new"
  scaffold "$d" --part app:laravel-go
  sed -i.bak '/confirm: production/d' "$d/.github/workflows/release.yml"
  rm -f "$d/.github/workflows/release.yml.bak"
  run "$STD_SKILL_DIR/scripts/audit.sh" "$d"
  [ "$status" -eq 1 ]
  [[ "$output" == *"release.yml"* && "$output" == *"app-release"* ]] || false
}

@test "audit: a laravel-go part's folder is checked against the cloud group like the other services" {
  sa_setup
  scaffold "$R/c" --part app:laravel-go:weird/place
  run "$STD_SKILL_DIR/scripts/audit.sh" "$R/c"
  [ "$status" -eq 1 ]
  [[ "$output" == *"layout"*"weird/place"* ]] || false
}

# --- the reusable workflow laravel-go.yml -----------------------------------------------------------------

WFL="$BATS_TEST_DIRNAME/../ci-templates/.github/workflows/laravel-go.yml"

wf_py() {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not installed"
  python3 -c "import yaml" 2>/dev/null || skip "PyYAML is not installed (python3 -m pip install pyyaml)"
  python3 - "$WFL" "$1" <<'PY'
import re, sys, yaml
path, name = sys.argv[1], sys.argv[2]
text = open(path).read()
d = yaml.safe_load(text)
jobs = d["jobs"]
on = d.get("on", d.get(True))

def runs(job):
    return [(s.get("name", ""), s["run"]) for s in job.get("steps", []) if "run" in s]

def needs(job):
    n = job.get("needs", [])
    return [n] if isinstance(n, str) else n

def check_jobs():
    assert set(jobs) == {"check", "build", "deploy-staging", "deploy-production", "release"}, sorted(jobs)

def check_gates():
    st, pr, rel = jobs["deploy-staging"], jobs["deploy-production"], jobs["release"]
    # staging: only when asked to, never for a production-only part, and only after the checks
    c = st["if"]
    assert "inputs.deploy_staging" in c and "!inputs.production_only" in c and "!failure()" in c and "!cancelled()" in c, c
    assert set(needs(st)) == {"check", "build"}
    # production: the confirm input, a tag or a hand-started run, never a branch push, after check and build
    c = pr["if"]
    assert "inputs.confirm == 'production'" in c, c
    assert "github.ref_type == 'tag'" in c and "workflow_dispatch" in c, c
    assert "!failure()" in c and "!cancelled()" in c
    assert set(needs(pr)) == {"check", "build"}
    # one production deploy of a part at a time, and a running one is never cancelled
    cc = pr["concurrency"]
    assert "production-${{ inputs.part }}" in cc["group"] and cc["cancel-in-progress"] is False
    # only the production job types CONFIRM=production, and only on the deploy line
    for jid, job in jobs.items():
        for n, body in runs(job):
            if "CONFIRM=production" in body:
                assert jid == "deploy-production" and 'make "$PART-deploy"' in body, (jid, n)
    # the release: after a successful production deploy of this run, contents: write
    c = rel["if"]
    assert "inputs.run_release" in c and "needs.deploy-production.result == 'success'" in c, c
    assert "deploy-production" in needs(rel) and {"check", "build"} <= set(needs(rel))
    assert rel["permissions"]["contents"] == "write"
    assert any('make "$PART-github-release"' in b for _, b in runs(rel))

def check_postgres():
    for jid in ("check", "deploy-staging", "deploy-production"):
        job = jobs[jid]
        svc = job["services"]["postgres"]
        img = svc["image"]
        assert re.fullmatch(r"postgres:[0-9][0-9a-z.-]*", img) and "latest" not in img, img
        assert "pg_isready" in svc["options"] and "--health-retries" in svc["options"], svc["options"]
        env = svc["env"]
        url = job["env"]["STD_TEST_DATABASE_URL"]
        # the job runs in a container, so the service is reached by its name, with the credentials the service has
        m = re.fullmatch(r"postgres://([^:]+):([^@]+)@postgres:5432/([^?]+)\?sslmode=disable", url)
        assert m, url
        assert (m.group(1), m.group(2), m.group(3)) == (env["POSTGRES_USER"], env["POSTGRES_PASSWORD"], env["POSTGRES_DB"]), jid
        assert re.fullmatch(r"golang:[0-9][0-9.]*-[a-z]+", job["container"]), job["container"]
    # a job that only builds needs no database, and the release job none
    assert "services" not in jobs["build"] and "services" not in jobs["release"]

def check_secrets():
    # no job-level env reads a secret; keys reach the steps that decrypt
    for jid, job in jobs.items():
        for k, v in (job.get("env") or {}).items():
            assert "secrets." not in str(v), (jid, k)
    # the token of the Laravel Cloud API comes out of the secrets repo, never out of a GitHub secret
    assert "LARAVEL_CLOUD_TOKEN" not in text
    # the check job has no secrets at all: no secrets repo, no CI key
    chk = jobs["check"]
    assert "SOPS_AGE_KEY" not in str(chk) and "SECRETS_DEPLOY_KEY" not in str(chk)
    # a dependency install never sees the CI key
    for jid, job in jobs.items():
        for n, body in runs(job):
            if 'make "$PART-setup"' in body:
                assert "env -u SOPS_AGE_KEY make" in body, (jid, n)
    # the two deploy jobs check the secrets repo out themselves and give the key to the deploy steps only
    for jid in ("deploy-staging", "deploy-production"):
        job = jobs[jid]
        assert any("secrets repo" in s.get("name", "") for s in job["steps"]), jid
        for s in job["steps"]:
            if "SOPS_AGE_KEY" in str(s.get("env", {})):
                assert "make" in s["run"] and ("-deploy" in s["run"] or "-test-remote" in s["run"]), (jid, s.get("name"))
    assert jobs["deploy-production"]["permissions"] == {"contents": "read"}

def check_make_only():
    for jid, job in jobs.items():
        for n, body in runs(job):
            for l in [l.strip() for l in body.split("\n") if l.strip()]:
                if l.startswith(("make ", "env -u SOPS_AGE_KEY make ")):
                    assert "$PART-" in l, (jid, l)

def check_order():
    # staging: deploy, then the remote tests of that deploy
    names = [n for n, _ in runs(jobs["deploy-staging"])]
    assert names.index("Deploy (staging)") < names.index("Test the staging deploy")
    r = dict(runs(jobs["deploy-staging"]))
    assert 'make "$PART-test-remote" ENV=staging' in r["Test the staging deploy"]
    assert 'make "$PART-deploy" ENV=staging' in r["Deploy (staging)"]
    assert "ENV=production CONFIRM=production" in dict(runs(jobs["deploy-production"]))["Deploy to production"]

def check_inputs():
    inputs = on["workflow_call"]["inputs"]
    for k in ("part", "part_dir", "run_check", "run_build", "run_release", "confirm", "lfs_paths", "deploy_staging", "production_only"):
        assert k in inputs, k
    assert inputs["deploy_staging"]["default"] is False and inputs["production_only"]["default"] is False
    assert inputs["run_release"]["default"] is False and inputs["confirm"]["default"] == ""

globals()["check_" + name]()
PY
}

@test "laravel-go.yml: the jobs are check, build, deploy-staging, deploy-production and release" {
  wf_py jobs
}

@test "laravel-go.yml: staging deploys only when asked and never production-only; production only on the confirm and a tag or a hand run; the Release only after it" {
  wf_py gates
}

@test "laravel-go.yml: the Postgres service of every job that runs the check matches the test database URL and is pinned" {
  wf_py postgres
}

@test "laravel-go.yml: no secret in a job env, the token not a GitHub secret, no CI key in check or installs" {
  wf_py secrets
}

@test "laravel-go.yml: every make line is of the part, and the staging deploy is followed by its remote tests" {
  wf_py make_only
  wf_py order
}

@test "laravel-go.yml: the inputs a caller sets exist, with safe defaults" {
  wf_py inputs
}

# --- a deploy that does not repeat the check (1.22) -------------------------------------------------

@test "1.22: _CI_CHECKED: a deploy in GitHub Actions skips the check, and one from a Mac runs it" {
  mklc 'app_CI_CHECKED := yes'
  run env GITHUB_ACTIONS=true make app-deploy ENV=production CONFIRM=production
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"checked by the workflow"* ]] || false
  [ ! -s "$STUB_LOG/go.log" ]
  has_call '^deploy \[app_1\] \[env_p\] '
  grep -q 'https://app.example.test/up' "$STUB_LOG/curl.log"
  run env -u GITHUB_ACTIONS make app-deploy ENV=production CONFIRM=production
  [ "$status" -eq 0 ]
  grep -q '^go test -race ' "$STUB_LOG/go.log"
}

@test "1.22: without _CI_CHECKED a deploy in GitHub Actions runs the check, and CONFIRM is still needed with it" {
  mklc ''
  run env GITHUB_ACTIONS=true make app-deploy ENV=staging
  [ "$status" -eq 0 ]
  grep -q '^go test -race ' "$STUB_LOG/go.log"
  printf 'app_CI_CHECKED := yes\n' >>"$P/make/project.mk"
  : >"$STUB_LOG/cloud.calls"
  run env GITHUB_ACTIONS=true make app-deploy ENV=production
  [ "$status" -ne 0 ]
  no_call '^deploy '
}
