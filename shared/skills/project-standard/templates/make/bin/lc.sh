#!/usr/bin/env bash
# project-standard v1.21 (managed: refresh with the project-standard skill, put project changes in make/local.mk)
#
# lc.sh: the Laravel Cloud engine, as cf.sh is for Cloudflare (since 1.17). It drives Laravel's own CLI, `cloud`
# (npm @laravel/cloud-cli, pinned in mise.toml), and everything that talks to Laravel Cloud runs under
# `secrets.sh exec --env E`: the CLI reads LARAVEL_CLOUD_TOKEN from its environment, ahead of any token `cloud auth` stored
# on this machine, and writes it nowhere.
#
# Usage: lc.sh SUBCOMMAND [--project P] [--env E] [options]
#   login | logout | whoami                 the project's one API token, stored for staging and production
#   doctor                                  is the CLI there, is the token declared (read only, no network)
#   status | versions | logs                --part P --app A --cloud-env N
#   deploy                                  --part P --app A --cloud-env N
#   promote                                 the same, and --staging-env N: the environment whose commit goes to production
#   rollback                                says how: Laravel Cloud has none through its API
#   secrets [--rotate NAME]                 set the variables secrets.schema marks for lc; deploy to use them
#   backup --database CLUSTER               a snapshot of the database cluster, kept on Laravel Cloud
#   provision                               create what is missing, after showing it and asking (1.18; queue, scheduler,
#                                           domains and email 1.19)
#   wipe                                    staging only: copy the database here, then rebuild it empty (1.18)
#   destroy [--bucket-unbacked]             copy the database here, then delete what ENV has there (1.18)
#
# Only provision creates, only destroy deletes, and both ask on the terminal first; nothing else changes a setting. The
# application and the environment are always looked up first and then named by id, because `cloud deploy` without an
# application it can find goes on to create one.
#
# deploy is of a commit: Laravel Cloud takes the newest commit of the branch its environment follows, so HEAD must be
# committed, pushed and that newest commit, and the finished deployment must say it is HEAD.
# Environment: PROJECT, SECRETS_SCHEMA, STD_TTY (the login prompt only), LARAVEL_CLOUD_TOKEN (login takes it instead of
# prompting), STD_CLOUD_CLI (the CLI's command, default cloud), CONFIRM, SECRETS_DIR and STD_BACKUP_DIR (wipe and destroy),
# STD_LC_WAIT (seconds between two looks at something Laravel Cloud is still creating, default 5). Needs bash 3.2+, git, jq
# and the CLI; wipe and destroy also age and Docker.

set -euo pipefail

SELF_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=lib.sh
. "$SELF_DIR/lib.sh"

SECRETS_SH="$SELF_DIR/secrets.sh"
PROJECT="${PROJECT:-}"
SCHEMA="${SECRETS_SCHEMA:-secrets.schema}"
CLI="${STD_CLOUD_CLI:-cloud}"
SECRETS_DIR="${SECRETS_DIR:-$HOME/.secrets}"
BACKUP_ROOT="${STD_BACKUP_DIR:-$HOME/Backups}"
WAIT="${STD_LC_WAIT:-5}"
WAIT_TRIES=120
TOKEN_ENVS="staging production"
TOKENS_HELP="https://laravel.com/cloud/docs/api/authentication"

OPT_ENV="local"
OPT_PART=""
OPT_APP=""
OPT_CLOUD_ENV=""
OPT_STAGING_ENV=""
OPT_DATABASE=""
OPT_ROTATE=""
OPT_PART_DIR="."
OPT_REGION=""
OPT_BRANCH="main"
OPT_DB_TYPE=""
OPT_DB_VERSION=""
OPT_DB_PRESET=""
OPT_BUCKET=""
OPT_BUCKET_DISK="private"
OPT_BUCKET_JURISDICTION="default"
OPT_BUCKET_UNBACKED=0
OPT_BUILD_CMD=""
OPT_DEPLOY_CMD=""
OPT_START_CMD=""
OPT_WIPE_CMD=""
OPT_QUEUE=""
OPT_QUEUE_SIZE="mq.flex.256mb"
OPT_QUEUE_MAX="3"
OPT_SCHEDULER=""
OPT_DOMAINS=""
OPT_DOMAINS_DNS="dns_proxy"
OPT_MAIL_FROM=""
OPT_MAIL_NAME=""
CUR_SUB=""
ORIG_ARGS=()
# set by find_target
APP_ID="" ENV_ID="" ENV_BRANCH="" ENV_URL="" ENV_AUTO="" ENV_DEPLOYMENT=""

parse_args() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --project | --env | --part | --app | --cloud-env | --staging-env | --database | --rotate | --part-dir | --region | \
        --branch | --db-type | --db-version | --db-preset | --bucket | --bucket-disk | --bucket-jurisdiction | --build-cmd | \
        --deploy-cmd | --start-cmd | --wipe-cmd | --queue | --queue-size | --queue-max | --scheduler | --domains | \
        --domains-dns | --mail-from | --mail-name)
        [ $# -ge 2 ] || die "$1 needs a value"
        case "$1" in
          --project) PROJECT="$2" ;;
          --env) OPT_ENV="$2" ;;
          --part) OPT_PART="$2" ;;
          --app) OPT_APP="$2" ;;
          --cloud-env) OPT_CLOUD_ENV="$2" ;;
          --staging-env) OPT_STAGING_ENV="$2" ;;
          --database) OPT_DATABASE="$2" ;;
          --rotate) OPT_ROTATE="$2" ;;
          --part-dir) OPT_PART_DIR="$2" ;;
          --region) OPT_REGION="$2" ;;
          --branch) OPT_BRANCH="$2" ;;
          --db-type) OPT_DB_TYPE="$2" ;;
          --db-version) OPT_DB_VERSION="$2" ;;
          --db-preset) OPT_DB_PRESET="$2" ;;
          --bucket) OPT_BUCKET="$2" ;;
          --bucket-disk) OPT_BUCKET_DISK="$2" ;;
          --bucket-jurisdiction) OPT_BUCKET_JURISDICTION="$2" ;;
          --build-cmd) OPT_BUILD_CMD="$2" ;;
          --deploy-cmd) OPT_DEPLOY_CMD="$2" ;;
          --start-cmd) OPT_START_CMD="$2" ;;
          --wipe-cmd) OPT_WIPE_CMD="$2" ;;
          --queue) OPT_QUEUE="$2" ;;
          --queue-size) OPT_QUEUE_SIZE="$2" ;;
          --queue-max) OPT_QUEUE_MAX="$2" ;;
          --scheduler) OPT_SCHEDULER="$2" ;;
          --domains) OPT_DOMAINS="$2" ;;
          --domains-dns) OPT_DOMAINS_DNS="$2" ;;
          --mail-from) OPT_MAIL_FROM="$2" ;;
          --mail-name) OPT_MAIL_NAME="$2" ;;
        esac
        shift 2 ;;
      --bucket-unbacked) OPT_BUCKET_UNBACKED=1; shift ;;
      *) die "unknown option: $1" ;;
    esac
  done
}

need_project() {
  [ -n "$PROJECT" ] || die "no project: pass --project P or set PROJECT"
  valid_name "$PROJECT" || die "invalid project name: $PROJECT"
}

need_remote_env() {
  case "$OPT_ENV" in
    staging | production) ;;
    local) die "this command needs ENV=staging or ENV=production (local has nothing on Laravel Cloud)" ;;
    *) die "invalid environment: $OPT_ENV (local, staging or production)" ;;
  esac
}

# a name or id that goes to the CLI as an argument: never empty, never an option
need_target_name() { # WHAT VALUE SETTING
  [ -n "$2" ] || die "no $1: set $3 in make/project.mk"
  case "$2" in -*) die "$3 := $2 is not a name (it starts with -)" ;; esac
}

need_cli() {
  command -v "$CLI" >/dev/null 2>&1 ||
    die "the Laravel Cloud CLI ($CLI) is not installed: \"npm:@laravel/cloud-cli\" in mise.toml, then mise install (or make setup)"
}

# ensure_creds   re-run this same command once under `secrets.sh exec`, so the token is in the environment and there is a
# single unlock per lc.sh command.
ensure_creds() {
  if [ -z "${LC_SH_INNER:-}" ]; then
    exec "$SECRETS_SH" exec --project "$PROJECT" --env "$OPT_ENV" -- env LC_SH_INNER=1 "$0" "$CUR_SUB" ${ORIG_ARGS[@]+"${ORIG_ARGS[@]}"}
  fi
  [ -n "${LARAVEL_CLOUD_TOKEN:-}" ] || die "no Laravel Cloud token stored for $OPT_ENV: make lc-login"
  # the other secrets stay in this shell (lc-secrets reads them from it): the CLI, git and jq get the token at most
  local name rest
  while read -r name rest || [ -n "$name" ]; do
    case "$name" in '' | '#'* | LARAVEL_CLOUD_TOKEN) continue ;; esac
    ! valid_env_name "$name" || export -n "${name?}"
  done <"$SCHEMA"
}

# the CLI sends the token to this address when it is set: only to Laravel Cloud's own
unset CLOUD_BASE_URL

# lc ARGS...   the CLI, never interactive: it prints JSON and asks nothing.
lc() { "$CLI" "$@" --no-interaction; }

# lc_json WHAT ARGS...   its JSON on stdout; on failure one line that says what failed and why.
lc_json() {
  local what="$1" out rc=0
  shift
  out="$(lc "$@" --json)" || rc=$?
  case "$rc" in
    0) ;;
    4) die "$what: Laravel Cloud does not accept the token (make lc-login stores a new one)" ;;
    *) die "$what failed (cloud exit $rc)" ;;
  esac
  printf '%s' "$out" | jq -e . >/dev/null 2>&1 || die "$what: the Laravel Cloud CLI printed no JSON"
  printf '%s' "$out"
}

# rows   a JSON list as one object per line, whether the CLI prints the list itself or wraps it in {"data": [...]}.
rows() { jq -c 'if type == "object" and has("data") then .data else . end | if type == "array" then .[] else . end'; }

# one_of WHAT NAME   from rows on stdin, the single one whose id, name or slug is NAME; refuses none and several.
one_of() {
  local what="$1" name="$2" all hit n
  all="$(cat)"
  hit="$(printf '%s\n' "$all" | jq -c --arg n "$name" 'select(.id == $n)')"
  [ -n "$hit" ] || hit="$(printf '%s\n' "$all" | jq -c --arg n "$name" 'select(.name == $n or .slug == $n)')"
  n="$(printf '%s' "$hit" | grep -c . || true)"
  case "$n" in
    1) printf '%s' "$hit" ;;
    0) die "Laravel Cloud has no $what \"$name\" for this token; it has: $(printf '%s\n' "$all" | jq -r '.name // empty' | sort | tr '\n' ' ')" ;;
    *) die "Laravel Cloud has $n ${what}s named \"$name\": use the id in make/project.mk" ;;
  esac
}

# find_environment NAME   the environment NAME of the application APP_ID, as one JSON object. The list resolves the name
# only: the CLI does not load the branch or the current deployment for it, and prints both as null. environment:get does.
find_environment() {
  local list env id
  list="$(lc_json "listing the environments of $OPT_APP" environment:list "$APP_ID" --fields=id,name,slug)" || exit 1
  env="$(printf '%s' "$list" | rows | one_of environment "$1")" || exit 1
  id="$(printf '%s' "$env" | jq -r .id)"
  env="$(lc_json "reading the environment $1" environment:get "$id" \
    --fields=id,name,branch,url,usesPushToDeploy,currentDeploymentId)" || exit 1
  printf '%s' "$env" | rows
}

# find_target   the application and the environment of --app and --cloud-env, by id.
find_target() {
  local list app env
  need_target_name "Laravel Cloud application" "$OPT_APP" "${OPT_PART}_CLOUD_APP"
  need_target_name "Laravel Cloud environment" "$OPT_CLOUD_ENV" "${OPT_PART}_CLOUD_ENV_$OPT_ENV"
  list="$(lc_json "listing the applications" application:list --fields=id,name,slug)" || exit 1
  app="$(printf '%s' "$list" | rows | one_of application "$OPT_APP")" || exit 1
  APP_ID="$(printf '%s' "$app" | jq -r .id)"
  env="$(find_environment "$OPT_CLOUD_ENV")" || exit 1
  ENV_ID="$(printf '%s' "$env" | jq -r .id)"
  ENV_BRANCH="$(printf '%s' "$env" | jq -r '.branch // empty')"
  ENV_URL="$(printf '%s' "$env" | jq -r '.url // empty')"
  ENV_AUTO="$(printf '%s' "$env" | jq -r '.usesPushToDeploy // false')"
  ENV_DEPLOYMENT="$(printf '%s' "$env" | jq -r '.currentDeploymentId // empty')"
}

# deployment_commit ID   the commit of a deployment, as Laravel Cloud reports it.
deployment_commit() {
  local d
  d="$(lc_json "reading the deployment $1" deployment:get "$1" --fields=id,status,commitHash)" || exit 1
  printf '%s' "$d" | rows | jq -r '.commitHash // empty'
}

# deployment_status ID   its status, such as deployment.succeeded.
deployment_status() {
  local d
  d="$(lc_json "reading the deployment $1" deployment:get "$1" --fields=id,status,commitHash)" || exit 1
  printf '%s' "$d" | rows | jq -r '.status // empty'
}

# same_commit A B   the same commit, when one of them may be abbreviated (7 characters at least).
same_commit() {
  [ "${#1}" -ge 7 ] && [ "${#2}" -ge 7 ] || return 1
  case "$1" in "$2"*) return 0 ;; esac
  case "$2" in "$1"*) return 0 ;; esac
  return 1
}

warn_auto() {
  [ "$ENV_AUTO" = true ] || return 0
  log_warn "push to deploy is on for $OPT_CLOUD_ENV: a push to $ENV_BRANCH goes live without make check. Turn it off with"
  log_warn "  cloud environment:update $ENV_ID --push-to-deploy=false   (or in the environment's settings)"
}

# --- the token ---

store_token() { # ENV TOKEN
  printf '%s' "$2" | "$SECRETS_SH" set LARAVEL_CLOUD_TOKEN --project "$PROJECT" --env "$1"
}

# lc-login: the token comes from LARAVEL_CLOUD_TOKEN when it is set, else from the terminal (hidden), else from stdin. It is
# tried first, in the environment of the CLI, and stored for staging and production only when it works.
cmd_login() {
  need_project
  need_cli
  need_cmd jq
  local token="${LARAVEL_CLOUD_TOKEN:-}" out names e
  declared_token || die "secrets.schema has no LARAVEL_CLOUD_TOKEN row: add it (project-standard reference/standard.md, section 5)"
  if [ -n "$token" ]; then
    log_info "using LARAVEL_CLOUD_TOKEN from the environment"
  elif [ -t 0 ] || [ -n "${STD_TTY:-}" ]; then
    printf 'Create an API token in the organization settings of Laravel Cloud, with an expiry: %s\n' "$TOKENS_HELP" >&2
    printf 'Laravel Cloud API token for %s (all environments), input hidden: ' "$PROJECT" >&2
    IFS= read -r -s token <"${STD_TTY:-/dev/tty}" || true
    printf '\n' >&2
  else
    IFS= read -r token || true
  fi
  [ -n "$token" ] || die "no token entered"
  out="$(LARAVEL_CLOUD_TOKEN="$token" lc_json "trying the token" application:list --fields=id,name)" || exit 1
  for e in $TOKEN_ENVS; do
    store_token "$e" "$token" || die "the token was not stored for $e; run make lc-login again"
  done
  token=""
  names="$(printf '%s' "$out" | rows | jq -r '.name // empty' | sort | tr '\n' ' ')"
  log_ok "token verified and stored for $PROJECT in staging and production (applications it sees: ${names:-none yet})"
}

cmd_logout() {
  need_project
  local e
  for e in $TOKEN_ENVS; do
    "$SECRETS_SH" unset LARAVEL_CLOUD_TOKEN --project "$PROJECT" --env "$e"
  done
  log_info "delete the token itself in the organization settings of Laravel Cloud: $TOKENS_HELP"
}

# lc-whoami: what the stored token reaches. Without a remote ENV it reads the production copy.
cmd_whoami() {
  need_project
  need_cli
  need_cmd jq
  [ "$OPT_ENV" != local ] || OPT_ENV=production
  # the re-run under secrets exec gets the environment chosen here
  ORIG_ARGS=(--project "$PROJECT" --env "$OPT_ENV")
  ensure_creds
  local out
  out="$(lc_json "listing the applications" application:list --fields=id,name,region)" || exit 1
  printf 'token:        works (the %s copy)\n' "$OPT_ENV"
  printf '%s' "$out" | rows | jq -r '"application:  \(.name)  \(.id)  \(.region // "")"'
}

# --- doctor ---

# declared_token   secrets.schema has the token's row.
declared_token() { grep -Eqs '^[[:space:]]*LARAVEL_CLOUD_TOKEN[[:space:]]' "$SCHEMA"; }

cmd_doctor() {
  local bad=0
  if command -v "$CLI" >/dev/null 2>&1; then log_ok "Laravel Cloud CLI ($CLI)"
  else log_warn "the Laravel Cloud CLI ($CLI) is missing: \"npm:@laravel/cloud-cli\" in mise.toml, then mise install"; fi
  if declared_token; then log_ok "secrets.schema declares LARAVEL_CLOUD_TOKEN"
  else log_err "secrets.schema has no LARAVEL_CLOUD_TOKEN row: the deploys read it from there"; bad=1; fi
  return "$bad"
}

# --- an environment ---

begin() {
  need_project
  need_remote_env
  need_cli
  need_cmd jq
  ensure_creds
}

cmd_status() {
  begin
  local commit=""
  find_target
  printf 'application  %s  %s\n' "$OPT_APP" "$APP_ID"
  printf 'environment  %s  %s\n' "$OPT_CLOUD_ENV" "$ENV_ID"
  printf 'url          %s\n' "${ENV_URL:-none}"
  printf 'branch       %s\n' "${ENV_BRANCH:-unknown}"
  if [ -n "$ENV_DEPLOYMENT" ]; then
    commit="$(deployment_commit "$ENV_DEPLOYMENT")" || exit 1
    printf 'deployed     %s  %s\n' "${commit:-unknown commit}" "$ENV_DEPLOYMENT"
  else
    printf 'deployed     nothing yet\n'
  fi
  warn_auto
}

cmd_versions() {
  begin
  local list
  find_target
  list="$(lc_json "listing the deployments" deployment:list "$ENV_ID" --limit=20 --fields=id,status,commitHash,commitMessage,finishedAt)" || exit 1
  printf '%s' "$list" | rows |
    jq -r '[.finishedAt // "-", .status, (.commitHash // "-")[0:10], .id, ((.commitMessage // "") | split("\n")[0])] | join("  ")'
}

cmd_logs() {
  begin
  find_target
  # the CLI's own output: it follows until it is interrupted
  exec "$CLI" environment:logs "$APP_ID" "$ENV_ID" --live
}

# deployable_head   HEAD, when Laravel Cloud would deploy exactly it: nothing uncommitted, and the newest commit of the branch.
deployable_head() {
  local head remote
  need_cmd git
  head="$(git rev-parse HEAD 2>/dev/null)" || die "not a git repository with a commit: Laravel Cloud deploys from the repository"
  [ -z "$(git status --porcelain --untracked-files=no)" ] ||
    die "there are uncommitted changes: Laravel Cloud deploys what is pushed, not this folder. Commit and push, or stash them"
  [ -n "$ENV_BRANCH" ] || die "the environment $OPT_CLOUD_ENV follows no branch: set one in its settings"
  remote="$(git ls-remote origin "refs/heads/$ENV_BRANCH" | cut -f1)" || die "cannot read the branch $ENV_BRANCH of origin"
  [ -n "$remote" ] || die "origin has no branch $ENV_BRANCH, which the environment $OPT_CLOUD_ENV follows"
  [ "$remote" = "$head" ] ||
    die "HEAD is $(printf '%.10s' "$head") and $ENV_BRANCH on origin is at $(printf '%.10s' "$remote"): Laravel Cloud deploys the newest commit of $ENV_BRANCH, so push HEAD there, or check out that commit"
  printf '%s' "$head"
}

# run_deploy HEAD   start the deployment, show each status as it comes, and prove it deployed HEAD.
run_deploy() {
  local head="$1" log rc=0 id commit st
  log="$(mktemp)"
  # shellcheck disable=SC2064 # the file's name now, not when the trap runs
  trap "rm -f '$log'" EXIT
  log_info "deploying $(printf '%.10s' "$head") to $OPT_APP / $OPT_CLOUD_ENV on Laravel Cloud"
  lc deploy "$APP_ID" "$ENV_ID" --json | tee "$log" | while IFS= read -r line; do
    printf '%s' "$line" | jq -r '"  \(.status // "")  \(.message // "")"' 2>/dev/null || printf '  %s\n' "$line"
  done || rc=$?
  id="$(jq -r 'select(type == "object") | .deployment_id // empty' "$log" 2>/dev/null | tail -n 1 || true)"
  if [ "$rc" != 0 ]; then
    [ -z "$id" ] || log_info "its log: cloud deployment:logs $id"
    die "the deployment failed (cloud exit $rc); what ran before it still serves"
  fi
  [ -n "$id" ] || die "the CLI named no deployment, so it is not known which commit is live: make $OPT_PART-status ENV=$OPT_ENV"
  # the CLI's exit code alone is not trusted
  st="$(deployment_status "$id")" || exit 1
  [ "$st" = deployment.succeeded ] ||
    die "the deployment $id is ${st:-of unknown status}, not succeeded; its log: cloud deployment:logs $id"
  commit="$(deployment_commit "$id")" || exit 1
  same_commit "$commit" "$head" ||
    die "the deployment $id is of commit ${commit:-unknown}, not of HEAD $head: $ENV_BRANCH moved meanwhile. That commit is live now; deploy again from it, or push the one you want"
  log_ok "$OPT_APP / $OPT_CLOUD_ENV runs $(printf '%.10s' "$head") ($id)"
}

cmd_deploy() {
  begin
  local head
  find_target
  warn_auto
  head="$(deployable_head)" || exit 1
  run_deploy "$head"
}

# promote: production gets the commit that staging runs, and only when that is HEAD.
cmd_promote() {
  begin
  local head st dep commit
  [ "$OPT_ENV" = production ] || die "promote deploys to production"
  need_target_name "staging environment" "$OPT_STAGING_ENV" "${OPT_PART}_CLOUD_ENV_staging"
  find_target
  warn_auto
  head="$(deployable_head)" || exit 1
  st="$(find_environment "$OPT_STAGING_ENV")" || exit 1
  dep="$(printf '%s' "$st" | jq -r '.currentDeploymentId // empty')"
  [ -n "$dep" ] || die "staging has no deployment: make $OPT_PART-deploy ENV=staging first"
  st="$(deployment_status "$dep")" || exit 1
  [ "$st" = deployment.succeeded ] || die "the staging deployment $dep is ${st:-of unknown status}, not succeeded: make $OPT_PART-deploy ENV=staging first"
  commit="$(deployment_commit "$dep")" || exit 1
  same_commit "$commit" "$head" ||
    die "staging runs ${commit:-an unknown commit} and HEAD is $head: deploy staging from this commit first"
  run_deploy "$head"
}

# The CLI and the API have no rollback; the dashboard's reaches one earlier deployment. Never a success: nothing was done.
cmd_rollback() {
  log_err "Laravel Cloud has no rollback in its CLI or API, so make cannot do it. Either"
  log_info "  in the dashboard: the environment $OPT_CLOUD_ENV of $OPT_APP, Deployments, roll back; or"
  log_info "  git revert the commit, push it, and make $OPT_PART-deploy ENV=$OPT_ENV (production: CONFIRM=production)"
  log_info "neither undoes a migration: those stay applied"
  return 1
}

# --- variables and the database ---

# lc_variable_names ENV   names the schema marks as used by lc for ENV (or common), never the token.
lc_variable_names() {
  [ -f "$SCHEMA" ] || die "no secrets.schema ($SCHEMA)"
  local name envs used _rest
  while read -r name envs used _rest || [ -n "$name" ]; do
    case "$name" in '' | '#'* | LARAVEL_CLOUD_TOKEN) continue ;; esac
    case "$envs" in keys) continue ;; esac
    valid_env_name "$name" || die "secrets.schema: bad name '$name'"
    case ",$used," in *,lc,*) ;; *) continue ;; esac
    case ",$envs," in *,"$1",* | *,common,*) printf '%s\n' "$name" ;; esac
  done <"$SCHEMA"
}

cmd_secrets() {
  need_project
  need_remote_env
  local list names="" n missing="" count=0
  if [ -n "$OPT_ROTATE" ]; then
    valid_env_name "$OPT_ROTATE" || die "invalid secret name: $OPT_ROTATE"
    # assigned first, so a bad schema name stops here
    list="$(lc_variable_names "$OPT_ENV")" || exit 1
    has_match "$list" -Fx -- "$OPT_ROTATE" || die "$OPT_ROTATE is not marked for lc in $SCHEMA for $OPT_ENV"
    # rotate before the environment is loaded, so the new value is the one that gets set
    [ -n "${LC_SH_INNER:-}" ] || "$SECRETS_SH" rotate "$OPT_ROTATE" --project "$PROJECT" --env "$OPT_ENV"
    names="$OPT_ROTATE"
  else
    names="$(lc_variable_names "$OPT_ENV")" || exit 1
  fi
  if [ -z "$names" ]; then
    log_info "no variables are marked for lc in $SCHEMA for $OPT_ENV"
    return 0
  fi
  begin
  for n in $names; do [ -n "${!n:-}" ] || missing="$missing $n"; done
  [ -z "$missing" ] || die "missing in the secrets for $OPT_ENV:$missing (make secrets-set)"
  find_target
  for n in $names; do
    # the value goes in on stdin: never an argument, never a file
    printf '%s' "${!n}" | lc environment:variables "$ENV_ID" --action=set --key="$n" --json >/dev/null || die "could not set $n ($count set before it)"
    count=$((count + 1))
  done
  log_ok "set $count variable(s) in $OPT_APP / $OPT_CLOUD_ENV; the running app sees them after the next deploy"
}

cmd_backup() {
  begin
  local name snap
  need_target_name "database cluster" "$OPT_DATABASE" "${OPT_PART}_CLOUD_DB_$OPT_ENV"
  name="$PROJECT-$OPT_ENV-$(date -u +%Y%m%dT%H%M%SZ)"
  snap="$(lc_json "taking the snapshot" database-snapshot:create "$OPT_DATABASE" --name="$name")" || exit 1
  log_ok "snapshot $name of $OPT_DATABASE started ($(printf '%s' "$snap" | rows | jq -r '"\(.id // "no id")  \(.status // "")"'))"
  log_info "it is kept on Laravel Cloud, in the same account as the database: it is not a copy elsewhere. Object storage is not in it"
}

# --- create, empty and delete (1.18) ---

# set by look: what Laravel Cloud has of this part and ENV, each an object as one JSON line, or empty
HAVE_APP="" HAVE_ENV="" HAVE_DB="" HAVE_BUCKET=""
# and of that environment, for provision: its instances and its domains, one JSON line each (1.19)
HAVE_INSTANCES="" HAVE_DOMAINS=""
# the databases of the cluster, one JSON line each, and the names of the application's other environments
DB_SCHEMAS="" OTHER_ENVS=""

# field JSON FILTER   one value of an object, empty when it is null or the object is empty.
field() { [ -z "$1" ] || printf '%s' "$1" | jq -r "($2) // empty"; }

# maybe_one WHAT NAME   as one_of, but nothing when there is none.
maybe_one() {
  local all
  all="$(cat)"
  [ -n "$(printf '%s\n' "$all" | jq -c --arg n "$2" 'select(.id == $n or .name == $n or .slug == $n)')" ] || return 0
  printf '%s\n' "$all" | one_of "$1" "$2"
}

# all_of WHAT ARGS...   every row of a list: the CLI stops at 1000 unless told otherwise, and what is not seen would be
# created a second time.
all_of() {
  local what="$1" out
  shift
  out="$(lc_json "$what" "$@" --limit=0)" || exit 1
  printf '%s' "$out" | rows
}

read_environment() { # ID
  local out
  out="$(lc_json "reading the environment $1" environment:get "$1" \
    --fields=id,name,branch,url,usesPushToDeploy,currentDeploymentId,databaseSchemaId,bucketIds,primaryDomainId,resend)" || exit 1
  printf '%s' "$out" | rows | jq -c .
}

# look   find the application, the environment, the cluster and the bucket of the settings, without changing anything.
look() {
  local list id
  need_target_name "Laravel Cloud application" "$OPT_APP" "${OPT_PART}_CLOUD_APP"
  need_target_name "Laravel Cloud environment" "$OPT_CLOUD_ENV" "${OPT_PART}_CLOUD_ENV_$OPT_ENV"
  [ -z "$OPT_DATABASE" ] || need_target_name "database cluster" "$OPT_DATABASE" "${OPT_PART}_CLOUD_DB_$OPT_ENV"
  [ -z "$OPT_BUCKET" ] || need_target_name bucket "$OPT_BUCKET" "${OPT_PART}_CLOUD_BUCKET_$OPT_ENV"
  list="$(all_of "listing the applications" application:list --fields=id,name,slug,region)" || exit 1
  HAVE_APP="$(printf '%s' "$list" | maybe_one application "$OPT_APP")" || exit 1
  if [ -n "$HAVE_APP" ]; then
    APP_ID="$(field "$HAVE_APP" .id)"
    list="$(all_of "listing the environments of $OPT_APP" environment:list "$APP_ID" --fields=id,name,slug)" || exit 1
    HAVE_ENV="$(printf '%s' "$list" | maybe_one environment "$OPT_CLOUD_ENV")" || exit 1
    ENV_ID="$(field "$HAVE_ENV" .id)"
    OTHER_ENVS="$(printf '%s' "$list" | jq -r --arg i "$ENV_ID" 'select(.id != $i) | .id')"
    if [ -n "$ENV_ID" ]; then
      HAVE_ENV="$(read_environment "$ENV_ID")" || exit 1
    fi
  fi
  if [ -n "$OPT_DATABASE" ]; then
    list="$(all_of "listing the database clusters" database-cluster:list --fields=id,name,type,version,status,region)" || exit 1
    HAVE_DB="$(printf '%s' "$list" | maybe_one "database cluster" "$OPT_DATABASE")" || exit 1
    id="$(field "$HAVE_DB" .id)"
    if [ -n "$id" ]; then
      DB_SCHEMAS="$(all_of "listing the databases of $OPT_DATABASE" database:list "$id" --fields=id,name)" || exit 1
    fi
  fi
  if [ -n "$OPT_BUCKET" ]; then
    list="$(all_of "listing the buckets" bucket:list --fields=id,name)" || exit 1
    HAVE_BUCKET="$(printf '%s' "$list" | maybe_one bucket "$OPT_BUCKET")" || exit 1
  fi
}

# of_env NAME   NAME says it belongs to this project and ENV: <project>-<env>, alone or followed by - or _ and more.
of_env() {
  case "$1" in "$PROJECT-$OPT_ENV" | "$PROJECT-$OPT_ENV"[-_]*) return 0 ;; esac
  return 1
}

# ours WHAT NAME   refuse a cluster or a bucket whose name does not say it belongs to this project and ENV.
ours() {
  of_env "$2" || die "refused: the $1 \"$2\" is not named $PROJECT-$OPT_ENV or $PROJECT-$OPT_ENV-...: it may belong to something else"
}

# has_schema ID   the database ID is one of the cluster's.
has_schema() { printf '%s' "$DB_SCHEMAS" | jq -e -s --arg i "$1" 'any(.[]; (.id | tostring) == $i)' >/dev/null; }

# has_bucket ENV_JSON ID   the bucket ID is attached to that environment.
has_bucket() { printf '%s' "$1" | jq -e --arg i "$2" '(.bucketIds // []) | index($i) != null' >/dev/null; }

# not_shared   refuse when another environment of the application uses the cluster or the bucket.
not_shared() {
  local id env db bucket
  bucket="$(field "$HAVE_BUCKET" .id)"
  for id in $OTHER_ENVS; do
    env="$(read_environment "$id")" || exit 1
    db="$(field "$env" .databaseSchemaId)"
    if [ -n "$db" ] && [ -n "$DB_SCHEMAS" ] && has_schema "$db"; then
      die "refused: the environment $(field "$env" .name) uses a database of $OPT_DATABASE too"
    fi
    if [ -n "$bucket" ] && has_bucket "$env" "$bucket"; then
      die "refused: the environment $(field "$env" .name) uses the bucket $OPT_BUCKET too"
    fi
  done
}

# origin_repo   owner/repo of the origin remote.
origin_repo() {
  local url host
  url="$(git remote get-url origin 2>/dev/null)" || die "no origin remote: Laravel Cloud deploys from the repository there"
  url="${url%.git}"
  case "$url" in
    *://*) url="${url#*://}"; host="${url%%/*}"; url="${url#*/}" ;;
    *:*) host="${url%%:*}"; url="${url#*:}" ;;
    *) die "cannot read owner/repo from the origin remote" ;;
  esac
  host="${host##*@}"
  host="${host%%:*}"
  # the host may be an alias of ~/.ssh/config
  case "$host" in
    github.com) ;;
    -*) host="" ;;
    *) host="$(ssh -G "$host" 2>/dev/null | awk '$1 == "hostname" { print $2; exit }')" || host="" ;;
  esac
  case "$host" in
    github.com | ssh.github.com) ;;
    *) die "the origin remote is not on GitHub: create the application in the dashboard, then run this again" ;;
  esac
  printf '%s' "$url"
}

# settled WHAT COMMAND...   COMMAND, again while Laravel Cloud says the database or the environment is still busy. What it
# prints shows only when it fails.
settled() {
  local what="$1" n=0 err rc
  shift
  while :; do
    rc=0
    err="$("$@" 2>&1)" || rc=$?
    [ "$rc" != 0 ] || return 0
    n=$((n + 1))
    if [ "$n" -ge "$WAIT_TRIES" ] || ! has_match "$err" -iE 'wait a few seconds|please wait|already being updated|try again shortly'; then
      printf '%s\n' "$err" >&2
      die "$what failed (cloud exit $rc). What was created stays; run make $OPT_PART-provision ENV=$OPT_ENV again to go on"
    fi
    [ "$n" != 1 ] || log_info "waiting for Laravel Cloud to finish creating"
    sleep "$WAIT"
  done
}

change() { # WHAT ARGS...   environment:update
  local what="$1"
  shift
  settled "$what" lc environment:update "$ENV_ID" "$@" --force --json
}

# --- queue, scheduler, domains and email (1.19) ---

# check_extras   the settings themselves, before anything is asked or created.
check_extras() {
  local d
  case "$OPT_DOMAINS" in *[!a-z0-9.\ -]*) die "${OPT_PART}_CLOUD_DOMAINS_$OPT_ENV := $OPT_DOMAINS: host names in small letters, with spaces between them" ;; esac
  OPT_MAIL_FROM="$(printf '%s' "$OPT_MAIL_FROM" | tr '[:upper:]' '[:lower:]')"
  if [ -n "$OPT_QUEUE" ]; then
    case "$OPT_QUEUE" in -* | *[!A-Za-z0-9_-]*) die "${OPT_PART}_CLOUD_QUEUE_$OPT_ENV := $OPT_QUEUE: only letters, digits, - and _" ;; esac
    [ "${#OPT_QUEUE}" -le 39 ] || die "${OPT_PART}_CLOUD_QUEUE_$OPT_ENV := $OPT_QUEUE is longer than 39 characters"
    case "$OPT_QUEUE_MAX" in '' | 0* | *[!0-9]*) die "${OPT_PART}_CLOUD_QUEUE_MAX := $OPT_QUEUE_MAX is not a number of workers" ;; esac
    case "$OPT_QUEUE_SIZE" in '' | *[!a-z0-9.-]*) die "${OPT_PART}_CLOUD_QUEUE_SIZE := $OPT_QUEUE_SIZE is not a size (cloud instance:sizes)" ;; esac
    need_cmd curl
  fi
  case "$OPT_SCHEDULER" in '' | yes) ;; *) die "${OPT_PART}_CLOUD_SCHEDULER_$OPT_ENV := $OPT_SCHEDULER: yes, or leave it out" ;; esac
  case "$OPT_DOMAINS_DNS" in dns_proxy | dns | none) ;; *) die "${OPT_PART}_CLOUD_DOMAINS_DNS := $OPT_DOMAINS_DNS: dns_proxy, dns or none" ;; esac
  for d in $OPT_DOMAINS; do
    case "$d" in
      -* | .* | *. | *..* | *[!a-z0-9.-]*) die "${OPT_PART}_CLOUD_DOMAINS_$OPT_ENV: \"$d\" is not a host name in small letters" ;;
      *.*) ;;
      *) die "${OPT_PART}_CLOUD_DOMAINS_$OPT_ENV: \"$d\" is not a full host name" ;;
    esac
  done
  if [ -n "$OPT_MAIL_FROM" ]; then
    case "$OPT_MAIL_FROM" in
      -* | @* | *@ | *@*@* | *[!A-Za-z0-9@._+-]*) die "${OPT_PART}_CLOUD_MAIL_FROM_$OPT_ENV := $OPT_MAIL_FROM is not an email address" ;;
      *@*.*) ;;
      *) die "${OPT_PART}_CLOUD_MAIL_FROM_$OPT_ENV := $OPT_MAIL_FROM is not an email address" ;;
    esac
  fi
}

read_instances() {
  HAVE_INSTANCES="$(all_of "listing the instances of $OPT_CLOUD_ENV" instance:list "$ENV_ID" --fields=id,name,type,usesScheduler)" || exit 1
}

read_domains() {
  HAVE_DOMAINS="$(all_of "listing the domains of $OPT_CLOUD_ENV" domain:list "$ENV_ID" \
    --fields=id,name,hostnameStatus,sslStatus,originStatus,dnsRecords)" || exit 1
}

# domain_of NAME   that domain of the environment as one JSON line, or nothing.
domain_of() { [ -z "$HAVE_DOMAINS" ] || printf '%s\n' "$HAVE_DOMAINS" | jq -c --arg n "$1" 'select(.name == $n)'; }

# connected DOMAIN_JSON   its DNS records are there and its certificate is made.
connected() {
  [ -n "$1" ] && printf '%s' "$1" | jq -e '[.hostnameStatus, .sslStatus, .originStatus] | all(. == "verified")' >/dev/null
}

# print_dns   the DNS records of every domain of the settings that is not connected yet.
print_dns() {
  local d one recs out=""
  for d in $OPT_DOMAINS; do
    one="$(domain_of "$d")"
    if [ -z "$one" ] || connected "$one"; then continue; fi
    recs="$(printf '%s' "$one" | jq -r '[.dnsRecords // {} | .. | objects | select(has("type") and has("name") and has("value"))]
      | unique[] | "  \(.type)  \(.name)  ->  \(.value)"')"
    if [ -z "$recs" ]; then
      log_warn "$d is not connected yet and Laravel Cloud lists no DNS records for it: look at it in the dashboard"
      continue
    fi
    out="$out$recs
"
  done
  [ -n "$out" ] || return 0
  printf 'DNS records to add where the domains are managed:\n%s' "$out" >&2
  if [ "$OPT_DOMAINS_DNS" = dns_proxy ]; then
    log_info "on Cloudflare: the _acme-challenge records DNS only, the hosts themselves proxied"
  fi
  log_info "then run make $OPT_PART-provision ENV=$OPT_ENV again: it makes ${OPT_DOMAINS%% *} the primary domain once it is connected"
}

# create_queue   the managed queue and its workers, through the API itself: cloud-cli 0.8.17 always sends worker options
# (tries, timeout) that Laravel Cloud refuses for a Laravel Go environment. curl gets the token on stdin, never as an argument.
create_queue() {
  local body out
  body="$(jq -nc --arg n "$OPT_QUEUE" --arg s "$OPT_QUEUE_SIZE" --argjson m "$OPT_QUEUE_MAX" '{name: $n, type: "managed_queue", size: $s,
    scaling_type: "custom", min_replicas: 0, max_replicas: $m,
    background_processes: [{type: "worker", processes: 1, config: {connection: "cloud", queue: $n}}]}')"
  out="$(printf 'header = "Authorization: Bearer %s"\n' "$LARAVEL_CLOUD_TOKEN" |
    curl -q -sS -m 60 -K - -X POST "https://cloud.laravel.com/api/environments/$ENV_ID/instances" \
      -H 'Accept: application/json' -H 'Content-Type: application/json' --data "$body" -w '\n%{http_code}')" || return 1
  case "${out##*$'\n'}" in 2??) return 0 ;; esac
  printf '%s' "${out%$'\n'*}" | jq -r '.message // .error // empty,
    (.errors // {} | to_entries[] | "  \(.key): \(.value | if type == "array" then join(" ") else tostring end)")' 2>/dev/null || true
  echo "HTTP ${out##*$'\n'}"
  return 1
}

# wait_available ID   until the database cluster can be used.
wait_available() {
  local n=0 st out
  while :; do
    out="$(lc_json "reading the database cluster" database-cluster:get "$1" --fields=id,status)" || exit 1
    st="$(printf '%s' "$out" | rows | jq -r '.status // empty')"
    [ "$st" != available ] || return 0
    n=$((n + 1))
    [ "$n" -lt "$WAIT_TRIES" ] || die "the database cluster $OPT_DATABASE is still ${st:-in an unknown state}; run make $OPT_PART-provision ENV=$OPT_ENV again later"
    [ "$n" != 1 ] || log_info "waiting for the database cluster $OPT_DATABASE ($st)"
    sleep "$WAIT"
  done
}

created_id() { # WHAT JSON
  local id
  id="$(printf '%s' "$2" | rows | jq -r '.id // empty')"
  [ -n "$id" ] || die "Laravel Cloud returned no id for the new $1: look in the dashboard before running this again"
  printf '%s' "$id"
}

# database_name   the project's name as a database name: 3 to 40 of a-z, 0-9 and _.
database_name() {
  local n
  n="$(printf '%s' "$PROJECT" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9_' '_' | cut -c1-37)"
  [ "${#n}" -ge 3 ] || n="${n}_db"
  printf '%s' "$n"
}

# lc-provision: creates only what the settings name and Laravel Cloud does not have. What exists keeps its settings, except
# that an environment nothing was ever deployed to gets those of make/project.mk, so a run that stopped halfway can go on.
cmd_provision() {
  need_project
  if [ "$OPT_ENV" = local ]; then
    log_info "local needs no provisioning: its services run in Docker"
    return 0
  fi
  begin
  local plan="" region repo="" out id fresh=0 db_id="" bucket_id="" key="" attached="" want_db=0 want_bucket=0 new_app=0
  local want_queue=0 want_scheduler=0 new_domains="" primary="" want_mail=0 mail_note="" d
  local args=()
  check_extras
  look
  region="$(field "$HAVE_APP" .region)"
  if [ -n "$region" ] && [ -n "$OPT_REGION" ] && [ "$region" != "$OPT_REGION" ]; then
    die "the application $OPT_APP is in $region, and ${OPT_PART}_CLOUD_REGION is $OPT_REGION: a region cannot be changed"
  fi
  region="${region:-$OPT_REGION}"
  db_id="$(field "$HAVE_DB" .id)"
  bucket_id="$(field "$HAVE_BUCKET" .id)"
  if [ -z "$region" ]; then
    die "no region: set ${OPT_PART}_CLOUD_REGION in make/project.mk (cloud region:list), the same for the app and its database"
  fi
  if [ -n "$db_id" ] && [ "$(field "$HAVE_DB" .region)" != "$region" ]; then
    die "the database cluster $OPT_DATABASE is in $(field "$HAVE_DB" .region) and the application in $region: they must be in the same one"
  fi

  if [ -n "$OPT_DATABASE" ] && [ -z "$db_id" ]; then
    ours "database cluster" "$OPT_DATABASE"
    plan="$plan  database cluster  $OPT_DATABASE  ($OPT_DB_TYPE ${OPT_DB_VERSION:-newest}, preset $OPT_DB_PRESET, $region)
"
  fi
  if [ -n "$OPT_BUCKET" ] && [ -z "$bucket_id" ]; then
    ours bucket "$OPT_BUCKET"
    plan="$plan  bucket            $OPT_BUCKET  (private, jurisdiction $OPT_BUCKET_JURISDICTION)
"
  fi
  if [ -z "$APP_ID" ]; then
    repo="$(origin_repo)" || exit 1
    plan="$plan  application       $OPT_APP  (from $repo, folder $OPT_PART_DIR, $region)
"
  fi
  [ -n "$ENV_ID" ] || plan="$plan  environment       $OPT_CLOUD_ENV  (branch $OPT_BRANCH)
"
  if [ -z "$(field "$HAVE_ENV" .currentDeploymentId)" ]; then
    fresh=1
    plan="$plan  settings of $OPT_CLOUD_ENV: branch $OPT_BRANCH, push-to-deploy off, deploy command \"$OPT_DEPLOY_CMD\"
"
  fi
  if [ -n "$OPT_DATABASE" ]; then
    attached="$(field "$HAVE_ENV" .databaseSchemaId)"
    if [ -z "$attached" ]; then
      want_db=1
      plan="$plan  attach $OPT_DATABASE to $OPT_CLOUD_ENV
"
    elif [ -z "$db_id" ] || ! has_schema "$attached"; then
      die "$OPT_CLOUD_ENV already has a database that is not in $OPT_DATABASE: set ${OPT_PART}_CLOUD_DB_$OPT_ENV to its cluster, or detach it first"
    fi
  fi
  if [ -n "$OPT_BUCKET" ]; then
    if [ -z "$(field "$HAVE_ENV" '.bucketIds[0]?')" ]; then
      want_bucket=1
      plan="$plan  attach $OPT_BUCKET to $OPT_CLOUD_ENV as the default disk \"$OPT_BUCKET_DISK\"
"
    elif [ -z "$bucket_id" ] || ! has_bucket "$HAVE_ENV" "$bucket_id"; then
      # attaching replaces the whole list, so it is left to a person
      die "$OPT_CLOUD_ENV already has another bucket: attach $OPT_BUCKET in the dashboard, or take it out of make/project.mk"
    fi
  fi
  if [ -n "$ENV_ID" ] && [ -n "$OPT_QUEUE$OPT_SCHEDULER" ]; then read_instances; fi
  if [ -n "$ENV_ID" ] && [ -n "$OPT_DOMAINS" ]; then read_domains; fi
  if [ -n "$OPT_SCHEDULER" ] && [ "$(printf '%s' "$HAVE_INSTANCES" | jq -s 'any(.[]; .type == "app" and .usesScheduler == true)')" != true ]; then
    want_scheduler=1
    plan="$plan  scheduler         on, in the app instance of $OPT_CLOUD_ENV
"
  fi
  if [ -n "$OPT_QUEUE" ]; then
    out="$(printf '%s' "$HAVE_INSTANCES" | jq -r 'select(.type == "managed_queue") | .name' | tr '\n' ' ')"
    if [ -z "$out" ]; then
      want_queue=1
      plan="$plan  queue             $OPT_QUEUE  ($OPT_QUEUE_SIZE, 0 to $OPT_QUEUE_MAX workers)
"
    else
      case " $out" in
        *" $OPT_QUEUE "*) ;;
        *) die "$OPT_CLOUD_ENV already has another queue (${out% }): set ${OPT_PART}_CLOUD_QUEUE_$OPT_ENV to it, or delete it first" ;;
      esac
    fi
  fi
  for d in $OPT_DOMAINS; do
    [ -z "$(domain_of "$d")" ] || continue
    case " $new_domains " in *" $d "*) continue ;; esac
    new_domains="$new_domains $d"
    plan="$plan  domain            $d  (its DNS records are shown at the end)
"
  done
  if [ -n "$OPT_DOMAINS" ]; then
    d="${OPT_DOMAINS%% *}"
    id="$(field "$(domain_of "$d")" .id)"
    if [ -z "$(field "$HAVE_ENV" .primaryDomainId)" ]; then
      if connected "$(domain_of "$d")"; then
        primary="$id"
        plan="$plan  primary domain    $d
"
      fi
    elif [ "$(field "$HAVE_ENV" .primaryDomainId)" != "$id" ]; then
      log_warn "$OPT_CLOUD_ENV has another primary domain than $d: change it in the dashboard if that is not meant"
    fi
  fi
  if [ -n "$OPT_MAIL_FROM" ] && [ -z "$(field "$HAVE_ENV" .resend)" ]; then
    out="$(all_of "listing the sending domains of Resend" resend:domains --fields=id,name,status)" || exit 1
    if [ "$(printf '%s' "$out" | jq -s --arg n "${OPT_MAIL_FROM#*@}" 'any(.[]; .name == $n and .status == "verified")')" = true ]; then
      want_mail=1
      plan="$plan  email             Resend, from $OPT_MAIL_FROM
"
    else
      mail_note="email is not set up: ${OPT_MAIL_FROM#*@} is not a verified sending domain of Resend yet. Connect Resend in the dashboard, verify the domain, then run this again"
    fi
  fi
  if [ -z "$plan" ]; then
    log_ok "everything is there for $OPT_APP / $OPT_CLOUD_ENV; nothing to create"
    [ -z "$mail_note" ] || log_warn "$mail_note"
    print_dns
    warn_auto_of "$HAVE_ENV"
    return 0
  fi

  printf 'To do on Laravel Cloud for %s:\n%s' "$OPT_ENV" "$plan" >&2
  printf 'What is created there costs money from then on.\n' >&2
  confirm_typed "$OPT_ENV" "Type $OPT_ENV to do this:"

  # the slow and the refusable ones first: a wrong region or type stops before there is an application
  if [ -n "$OPT_DATABASE" ] && [ -z "$db_id" ]; then
    args=(--name="$OPT_DATABASE" --type="$OPT_DB_TYPE" --region="$region" --preset="$OPT_DB_PRESET")
    [ -z "$OPT_DB_VERSION" ] || args+=(--db-version="$OPT_DB_VERSION")
    out="$(lc_json "creating the database cluster $OPT_DATABASE" database-cluster:create "${args[@]}")" || exit 1
    db_id="$(created_id "database cluster" "$out")" || exit 1
    log_ok "created the database cluster $OPT_DATABASE ($db_id)"
  fi
  if [ -n "$OPT_BUCKET" ] && [ -z "$bucket_id" ]; then
    out="$(lc_json "creating the bucket $OPT_BUCKET" bucket:create --name="$OPT_BUCKET" --visibility=private \
      --jurisdiction="$OPT_BUCKET_JURISDICTION" --key-name="$PROJECT-$OPT_ENV" --key-permission=read_write)" || exit 1
    bucket_id="$(created_id bucket "$out")" || exit 1
    log_ok "created the bucket $OPT_BUCKET ($bucket_id)"
  fi
  if [ -z "$APP_ID" ]; then
    args=(--name="$OPT_APP" --repository="$repo" --source-provider=github --region="$region")
    [ "$OPT_PART_DIR" = . ] || args+=(--root-directory="$OPT_PART_DIR")
    [ -z "$OPT_BUILD_CMD" ] || args+=(--build-command="$OPT_BUILD_CMD")
    out="$(lc_json "creating the application $OPT_APP" application:create "${args[@]}")" || exit 1
    APP_ID="$(created_id application "$out")" || exit 1
    new_app=1
    log_ok "created the application $OPT_APP ($APP_ID)"
  fi
  if [ -z "$ENV_ID" ]; then
    # a new application comes with one environment, under a name Laravel Cloud picks: it becomes the one wanted here. Left
    # alone it would deploy on push, and keep the application alive after destroy
    out="$(all_of "listing the environments of $OPT_APP" environment:list "$APP_ID" --fields=id,name,slug)" || exit 1
    id="$(printf '%s' "$out" | maybe_one environment "$OPT_CLOUD_ENV")" || exit 1
    ENV_ID="$(field "$id" .id)"
    if [ -z "$ENV_ID" ] && [ "$new_app" = 1 ] && [ "$(printf '%s' "$out" | grep -c . || true)" = 1 ]; then
      ENV_ID="$(field "$out" .id)"
      change "naming the environment $OPT_CLOUD_ENV" --name="$OPT_CLOUD_ENV"
    fi
    if [ -z "$ENV_ID" ]; then
      out="$(lc_json "creating the environment $OPT_CLOUD_ENV" environment:create "$APP_ID" --name="$OPT_CLOUD_ENV" --branch="$OPT_BRANCH")" || exit 1
      ENV_ID="$(created_id environment "$out")" || exit 1
    fi
    log_ok "created the environment $OPT_CLOUD_ENV ($ENV_ID)"
  fi
  if [ "$fresh" = 1 ]; then
    args=(--branch="$OPT_BRANCH" --push-to-deploy=false --deploy-command="$OPT_DEPLOY_CMD")
    [ -z "$OPT_BUILD_CMD" ] || args+=(--build-command="$OPT_BUILD_CMD")
    [ -z "$OPT_START_CMD" ] || args+=(--start-command="$OPT_START_CMD")
    change "setting up $OPT_CLOUD_ENV" "${args[@]}"
    log_ok "set the branch, the commands and push-to-deploy off in $OPT_CLOUD_ENV"
  fi
  if [ "$want_db" = 1 ]; then
    wait_available "$db_id"
    DB_SCHEMAS="$(all_of "listing the databases of $OPT_DATABASE" database:list "$db_id" --fields=id,name)" || exit 1
    case "$(printf '%s' "$DB_SCHEMAS" | grep -c . || true)" in
      0)
        out="$(lc_json "creating the database in $OPT_DATABASE" database:create "$db_id" --name="$(database_name)")" || exit 1
        id="$(created_id database "$out")" || exit 1 ;;
      1) id="$(printf '%s' "$DB_SCHEMAS" | jq -r .id)" ;;
      *) die "$OPT_DATABASE has several databases: attach the right one to $OPT_CLOUD_ENV in the dashboard" ;;
    esac
    change "attaching the database" --database-id="$id"
    log_ok "attached $OPT_DATABASE to $OPT_CLOUD_ENV"
  fi
  if [ "$want_bucket" = 1 ]; then
    out="$(all_of "listing the keys of $OPT_BUCKET" bucket-key:list "$bucket_id" --fields=id,name,permission)" || exit 1
    key="$(printf '%s' "$out" | jq -r -s '[.[] | select(.permission == "read_write")][0].id // empty')"
    [ -n "$key" ] || die "the bucket $OPT_BUCKET has no read_write key: add one in the dashboard, then run this again"
    change "attaching the bucket" --bucket-keys="$key:$OPT_BUCKET_DISK:default"
    log_ok "attached $OPT_BUCKET to $OPT_CLOUD_ENV"
  fi
  if [ "$want_scheduler" = 1 ]; then
    read_instances
    id="$(printf '%s' "$HAVE_INSTANCES" | jq -r -s '[.[] | select(.type == "app")][0].id // empty')"
    [ -n "$id" ] || die "$OPT_CLOUD_ENV has no app instance yet: run make $OPT_PART-provision ENV=$OPT_ENV again in a minute"
    settled "turning the scheduler on" lc instance:update "$id" --uses-scheduler=true --force --json
    log_ok "turned the scheduler on in $OPT_CLOUD_ENV"
  fi
  if [ "$want_queue" = 1 ]; then
    settled "creating the queue $OPT_QUEUE" create_queue
    log_ok "created the queue $OPT_QUEUE"
  fi
  for d in $new_domains; do
    settled "adding the domain $d" lc domain:create "$ENV_ID" --name="$d" --www-redirect=none --wildcard-enabled=false \
      --cloudflare-strategy="$OPT_DOMAINS_DNS" --allow-downtime=false --json
    log_ok "added the domain $d"
  done
  if [ -n "$primary" ]; then
    settled "setting the primary domain" lc environment:primary-domain "$ENV_ID" --domain="$primary" --json
    log_ok "made ${OPT_DOMAINS%% *} the primary domain"
  fi
  if [ "$want_mail" = 1 ]; then
    args=(--from-address="$OPT_MAIL_FROM")
    [ -z "$OPT_MAIL_NAME" ] || args+=(--from-name="$OPT_MAIL_NAME")
    settled "attaching Resend" lc resend:attach "$ENV_ID" "${args[@]}" --json
    log_ok "attached Resend to $OPT_CLOUD_ENV, sending from $OPT_MAIL_FROM"
  fi
  log_ok "$OPT_APP / $OPT_CLOUD_ENV is ready"
  [ -z "$mail_note" ] || log_warn "$mail_note"
  if [ -n "$OPT_DOMAINS" ]; then
    read_domains
    print_dns
  fi
  log_info "next: make $OPT_PART-secrets ENV=$OPT_ENV, then make $OPT_PART-deploy ENV=$OPT_ENV"
  log_info "not done here, set them in the dashboard when the app needs them: cache, WebSockets, instance size"
}

warn_auto_of() { # ENV_JSON
  ENV_AUTO="$(field "$1" .usesPushToDeploy)"
  ENV_BRANCH="$(field "$1" .branch)"
  warn_auto
}

# pg ARGS...   a Postgres client of the server's own version, in Docker. The password goes in through the environment.
pg() { docker run --rm -i -e PGPASSWORD -e PGSSLMODE=require "postgres:$PG_MAJOR-alpine" "$@"; }

# need_copy   what copy_databases needs, checked before anything is asked or changed.
need_copy() {
  need_cmd age
  need_cmd tar
  need_cmd docker
  docker info >/dev/null 2>&1 || die "Docker is not running: open OrbStack (or Docker Desktop), wait until it is ready, then run this again"
  case "$(field "$HAVE_DB" .type)" in
    *postgres*) ;;
    *) die "refused: $OPT_DATABASE is $(field "$HAVE_DB" .type), and only Postgres can be copied here first. Copy it yourself and use the dashboard" ;;
  esac
  [ -n "$DB_SCHEMAS" ] || log_warn "$OPT_DATABASE holds no database, so there is nothing to copy"
}

# copy_databases   every database of the cluster, dumped, read back, and encrypted to the enrolled Macs and the recovery key
# in BACKUP_ROOT. A snapshot is not enough for destroy: snapshots belong to the cluster and go with it.
copy_databases() {
  [ -n "$DB_SCHEMAS" ] || return 0
  local out host port user name stage rcpt dest n=0 names
  out="$(lc_json "reading the connection of $OPT_DATABASE" database-cluster:get "$(field "$HAVE_DB" .id)" \
    --fields=id,version,connection --show-sensitive)" || exit 1
  out="$(printf '%s' "$out" | rows)"
  PG_MAJOR="$(printf '%s' "$out" | jq -r '(.version // "") | tostring | split(".")[0]')"
  case "$PG_MAJOR" in '' | *[!0-9]*) die "the Postgres version of $OPT_DATABASE is not known, so it cannot be copied" ;; esac
  host="$(printf '%s' "$out" | jq -r '.connection.hostname // .connection.host // empty')"
  port="$(printf '%s' "$out" | jq -r '.connection.port // 5432')"
  user="$(printf '%s' "$out" | jq -r '.connection.username // empty')"
  PGPASSWORD="$(printf '%s' "$out" | jq -r '.connection.password // empty')"
  out=""
  export PGPASSWORD
  if [ -z "$host" ] || [ -z "$user" ] || [ -z "$PGPASSWORD" ]; then
    die "Laravel Cloud gave no full connection for $OPT_DATABASE, so it cannot be copied"
  fi
  rcpt="$(recipient_file "$OPT_ENV")" || exit 1
  stage="$(umask 077 && mktemp -d "${TMPDIR:-/tmp}/std-backup.XXXXXXXX")"
  # shellcheck disable=SC2064 # the names now, not when the trap runs
  trap "rm -rf -- '$stage' '$rcpt'" EXIT
  names="$(printf '%s' "$DB_SCHEMAS" | jq -r .name)"
  for name in $names; do
    case "$name" in -* | *[!A-Za-z0-9_-]*) die "unexpected database name: $name" ;; esac
    log_info "copying the database $name"
    pg pg_dump -h "$host" -p "$port" -U "$user" -d "$name" -Fc </dev/null >"$stage/$name.dump" || die "pg_dump of $name failed; nothing was changed"
    pg pg_restore --list <"$stage/$name.dump" >/dev/null || die "the copy of $name cannot be read back; nothing was changed"
    n=$((n + 1))
  done
  unset PGPASSWORD
  mkdir -p "$BACKUP_ROOT/$PROJECT"
  chmod 700 "$BACKUP_ROOT/$PROJECT"
  dest="$BACKUP_ROOT/$PROJECT/$OPT_ENV-$OPT_PART-db-$(date +%Y%m%d-%H%M%S).tar.age"
  tar -C "$stage" -cf - . | age -R "$rcpt" -o "$dest.tmp" || { rm -f "$dest.tmp"; die "encrypting the copy failed; nothing was changed"; }
  mv "$dest.tmp" "$dest"
  rm -rf -- "$stage" "$rcpt"
  log_ok "copied $n database(s), encrypted: $dest"
}

# lc-wipe: the app's own command rebuilds the database on the running staging. Never production.
cmd_wipe() {
  need_project
  [ "$OPT_ENV" = staging ] || die "refused: wipe is for staging only"
  require_confirm staging
  [ -n "$OPT_WIPE_CMD" ] || die "no wipe command: set ${OPT_PART}_CLOUD_WIPE_CMD in make/project.mk"
  need_target_name "database cluster" "$OPT_DATABASE" "${OPT_PART}_CLOUD_DB_$OPT_ENV"
  begin
  local attached out rc=0
  look
  [ -n "$ENV_ID" ] || die "Laravel Cloud has no environment $OPT_CLOUD_ENV of $OPT_APP"
  [ -n "$HAVE_DB" ] || die "Laravel Cloud has no database cluster $OPT_DATABASE"
  ours "database cluster" "$(field "$HAVE_DB" .name)"
  env_is_ours
  [ -n "$(field "$HAVE_ENV" .currentDeploymentId)" ] || die "nothing is deployed to $OPT_CLOUD_ENV, so there is no app to rebuild the database"
  attached="$(field "$HAVE_ENV" .databaseSchemaId)"
  if [ -z "$attached" ] || ! has_schema "$attached"; then
    die "refused: the database of $OPT_CLOUD_ENV is not in $OPT_DATABASE"
  fi
  not_shared
  need_copy
  copy_databases
  # one JSON line per change of status, then the finished command as the last one
  out="$(lc command:run "$ENV_ID" --cmd="$OPT_WIPE_CMD" --json | tail -n 1)" || rc=$?
  if [ "$rc" != 0 ] || [ "$(printf '%s' "$out" | jq -r '.status // empty' 2>/dev/null)" != command.success ]; then
    printf '%s' "$out" | jq -r '.output // empty' >&2 2>/dev/null || true
    die "\"$OPT_WIPE_CMD\" did not succeed on $OPT_CLOUD_ENV (cloud exit $rc): the database may be half rebuilt. The copy above is from before it"
  fi
  log_ok "rebuilt the database of $OPT_CLOUD_ENV empty ($OPT_WIPE_CMD)"
  [ -z "$(field "$HAVE_ENV" '.bucketIds[0]?')" ] || log_warn "the files in its bucket are still there: empty it in the dashboard"
}

# env_is_ours   the environment's name says which ENV it is: a setting that points staging at production stops here.
env_is_ours() {
  local name
  name="$(field "$HAVE_ENV" .name)"
  case "$name" in "$OPT_ENV" | *"-$OPT_ENV") return 0 ;; esac
  of_env "$name" || die "refused: the environment is named \"$name\", which does not say it is $OPT_ENV"
}

# lc-destroy: the environment, its database cluster and its bucket; the application too when it has no other environment.
cmd_destroy() {
  need_project
  need_remote_env
  require_confirm "$OPT_ENV"
  [ -z "${CI:-}${GITHUB_ACTIONS:-}" ] || die "refused: CI cannot destroy anything on Laravel Cloud"
  begin
  local db_id bucket_id attached
  look
  db_id="$(field "$HAVE_DB" .id)"
  bucket_id="$(field "$HAVE_BUCKET" .id)"
  if [ -z "$ENV_ID$db_id$bucket_id" ]; then
    log_ok "Laravel Cloud has nothing of $OPT_APP / $OPT_CLOUD_ENV; nothing to delete"
    return 0
  fi
  [ -z "$ENV_ID" ] || env_is_ours
  [ -z "$db_id" ] || ours "database cluster" "$(field "$HAVE_DB" .name)"
  [ -z "$bucket_id" ] || ours bucket "$(field "$HAVE_BUCKET" .name)"
  not_shared
  if [ -n "$bucket_id" ] && [ "$OPT_BUCKET_UNBACKED" != 1 ]; then
    die "refused: the files in the bucket $OPT_BUCKET are not copied here and would be gone. Copy them yourself first (for example with rclone), then repeat with BUCKET_UNBACKED=1 on the command line"
  fi
  [ -z "$db_id" ] || need_copy

  printf 'To delete on Laravel Cloud, for good:\n' >&2
  if [ -n "$ENV_ID" ] && [ -z "$OTHER_ENVS" ]; then
    printf '  application       %s  (%s is its only environment)\n' "$OPT_APP" "$OPT_CLOUD_ENV" >&2
  elif [ -n "$ENV_ID" ]; then
    printf '  environment       %s of %s\n' "$OPT_CLOUD_ENV" "$OPT_APP" >&2
  fi
  [ -z "$db_id" ] || printf '  database cluster  %s, its snapshots and its databases: %s\n' "$OPT_DATABASE" "$(printf '%s' "$DB_SCHEMAS" | jq -r .name | tr '\n' ' ')" >&2
  [ -z "$bucket_id" ] || printf '  bucket            %s and every file in it (not copied)\n' "$OPT_BUCKET" >&2
  attached="$(field "$HAVE_ENV" .databaseSchemaId)"
  if [ -n "$attached" ] && { [ -z "$db_id" ] || ! has_schema "$attached"; }; then
    log_warn "the database $OPT_CLOUD_ENV uses is not in ${OPT_PART}_CLOUD_DB_$OPT_ENV: it stays, and keeps costing"
  fi
  # asked in this process, after the unlock, on the terminal only: an environment variable cannot answer it
  confirm_typed "$PROJECT" "Type the project name ($PROJECT) to destroy $OPT_ENV:"
  [ -z "$db_id" ] || copy_databases

  # the first failure stops it: what is left is still there, and a second run goes on from it
  if [ -n "$ENV_ID" ] && [ -z "$OTHER_ENVS" ]; then
    lc application:delete "$APP_ID" --force --json >/dev/null || die "could not delete the application $OPT_APP; nothing was deleted"
    log_ok "deleted the application $OPT_APP"
  elif [ -n "$ENV_ID" ]; then
    lc environment:delete "$ENV_ID" --force --json >/dev/null || die "could not delete the environment $OPT_CLOUD_ENV; nothing was deleted"
    log_ok "deleted the environment $OPT_CLOUD_ENV"
  fi
  if [ -n "$db_id" ]; then
    lc database-cluster:delete "$db_id" --force --json >/dev/null || die "could not delete the database cluster $OPT_DATABASE: it and what is listed after it are still there. Run this again"
    log_ok "deleted the database cluster $OPT_DATABASE"
  fi
  if [ -n "$bucket_id" ]; then
    lc bucket:delete "$bucket_id" --force --json >/dev/null || die "could not delete the bucket $OPT_BUCKET: it is still there. Run this again"
    log_ok "deleted the bucket $OPT_BUCKET"
  fi
  log_ok "destroyed $OPT_ENV of $OPT_PART on Laravel Cloud"
  log_info "caches, WebSocket clusters and DNS records are not touched: delete them where they are"
}

usage() { sed -n '4,21p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

main() {
  CUR_SUB="${1:-}"
  [ $# -eq 0 ] || shift
  ORIG_ARGS=("$@")
  case "$CUR_SUB" in
    login | logout | whoami | doctor | status | versions | logs | deploy | promote | rollback | secrets | backup | provision | wipe | destroy)
      parse_args "$@"
      "cmd_$CUR_SUB" ;;
    '' | -h | --help | help) usage ;;
    *) usage >&2; die "unknown subcommand: $CUR_SUB" ;;
  esac
}

main "$@"
