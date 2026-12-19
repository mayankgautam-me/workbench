#!/usr/bin/env bash
# project-standard v1.17 (managed: refresh with the project-standard skill, put project changes in make/local.mk)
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
#
# What it never does: create an application or an environment (`cloud ship`, or the dashboard, once), delete anything, or
# change a setting. The application and the environment are always looked up first and then named by id, because `cloud deploy`
# without an application it can find goes on to create one.
#
# deploy is of a commit: Laravel Cloud takes the newest commit of the branch its environment follows, so HEAD must be
# committed, pushed and that newest commit, and the finished deployment must say it is HEAD.
# Environment: PROJECT, SECRETS_SCHEMA, STD_TTY (the login prompt only), LARAVEL_CLOUD_TOKEN (login takes it instead of
# prompting), STD_CLOUD_CLI (the CLI's command, default cloud). Needs bash 3.2+, git, jq and the CLI.

set -euo pipefail

SELF_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=lib.sh
. "$SELF_DIR/lib.sh"

SECRETS_SH="$SELF_DIR/secrets.sh"
PROJECT="${PROJECT:-}"
SCHEMA="${SECRETS_SCHEMA:-secrets.schema}"
CLI="${STD_CLOUD_CLI:-cloud}"
TOKEN_ENVS="staging production"
TOKENS_HELP="https://laravel.com/cloud/docs/api/authentication"

OPT_ENV="local"
OPT_PART=""
OPT_APP=""
OPT_CLOUD_ENV=""
OPT_STAGING_ENV=""
OPT_DATABASE=""
OPT_ROTATE=""
CUR_SUB=""
ORIG_ARGS=()
# set by find_target
APP_ID="" ENV_ID="" ENV_BRANCH="" ENV_URL="" ENV_AUTO="" ENV_DEPLOYMENT=""

parse_args() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --project | --env | --part | --app | --cloud-env | --staging-env | --database | --rotate)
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
        esac
        shift 2 ;;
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

usage() { sed -n '4,22p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

main() {
  CUR_SUB="${1:-}"
  [ $# -eq 0 ] || shift
  ORIG_ARGS=("$@")
  case "$CUR_SUB" in
    login | logout | whoami | doctor | status | versions | logs | deploy | promote | rollback | secrets | backup)
      parse_args "$@"
      "cmd_$CUR_SUB" ;;
    '' | -h | --help | help) usage ;;
    *) usage >&2; die "unknown subcommand: $CUR_SUB" ;;
  esac
}

main "$@"
