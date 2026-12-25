#!/usr/bin/env bats
bats_require_minimum_version 1.5.0
# Laravel Cloud, creating and deleting (1.18): make <part>-provision, -wipe and -destroy. The `cloud` CLI is a stub that keeps
# a small account in $STUB_LOG/acct and records every call; Docker is a stub that plays pg_dump and pg_restore. age is real,
# with throwaway keys. Nothing reaches a network or a real Laravel Cloud account.

load helpers

setup() {
  std_setup_env
  R="$(cd "$BATS_TEST_TMPDIR" && pwd -P)"
  P="$R/proj"
  A="$STUB_LOG/acct"
  export STD_BACKUP_DIR="$R/backups" STD_LC_WAIT=0
  unset CI GITHUB_ACTIONS CONFIRM BUCKET_UNBACKED
  mkaccount
}

stub_cloud() {
  cat >"$STUBS/cloud" <<'STUB'
#!/bin/bash
A="$STUB_LOG/acct"
sub=$1
shift
{ printf '%s' "$sub"; for a in "$@"; do printf ' [%s]' "$a"; done; printf '\n'; } >>"$STUB_LOG/cloud.calls"
opt() { local a; for a in "${args[@]}"; do case "$a" in "--$1="*) printf '%s' "${a#*=}" ;; esac; done; }
args=("$@")
if [ -f "$A/fail.$sub" ]; then cat "$A/fail.$sub" >&2; exit 5; fi
if [ -s "$A/busy.$sub" ]; then
  sed -i.bak 1d "$A/busy.$sub"
  echo '{"error":"The database is already being updated"}' >&2
  exit 5
fi
put() { cat >"$A/$1.json"; }
edit() { jq -c "${@:2}" "$A/$1.json" >"$A/tmp" && mv "$A/tmp" "$A/$1.json"; }
case "$sub" in
  application:list) jq -c . "$A/apps.json" ;;
  application:create)
    edit apps --arg n "$(opt name)" --arg r "$(opt region)" '. + [{id: "app_new", name: $n, slug: $n, region: $r}]'
    edit envs '. + [{id: "env_default", name: "main", app: "app_new", usesPushToDeploy: true, bucketIds: []}]'
    echo '{"id":"app_new"}' ;;
  application:delete) edit apps --arg i "$1" 'map(select(.id != $i))'; echo '"Application deleted."' ;;
  environment:list) jq -c --arg a "$1" 'map(select(.app == $a) | {id, name, slug: .name, databaseSchemaId: null})' "$A/envs.json" ;;
  environment:get) jq -c --arg i "$1" '.[] | select(.id == $i)' "$A/envs.json" ;;
  environment:create)
    edit envs --arg a "$1" --arg n "$(opt name)" '. + [{id: ("env_" + $n), name: $n, app: $a, usesPushToDeploy: true, bucketIds: []}]'
    echo "{\"id\":\"env_$(opt name)\"}" ;;
  environment:update)
    n="$(opt name)"
    [ -z "$n" ] || edit envs --arg i "$1" --arg n "$n" 'map(if .id == $i then .name = $n else . end)'
    echo '{}' ;;
  environment:delete) edit envs --arg i "$1" 'map(select(.id != $i))'; echo '"Environment deleted."' ;;
  database-cluster:list) jq -c 'map(del(.connection))' "$A/clusters.json" ;;
  database-cluster:get)
    # the password is masked unless asked for, as by the real CLI
    f='.'
    case " $* " in *" --show-sensitive "*) ;; *) f='if .connection then .connection.password = "*****" else . end' ;; esac
    jq -c --arg i "$1" ".[] | select(.id == \$i) | $f" "$A/clusters.json" ;;
  database-cluster:create)
    edit clusters --arg n "$(opt name)" --arg r "$(opt region)" --arg t "$(opt type)" \
      '. + [{id: "db_new", name: $n, region: $r, type: $t, version: "18", status: "available"}]'
    echo '[{"id":7,"name":"main"}]' >"$A/schemas.db_new.json"
    echo '{"id":"db_new"}' ;;
  database-cluster:delete) edit clusters --arg i "$1" 'map(select(.id != $i))'; echo '"ok"' ;;
  database:list) cat "$A/schemas.$1.json" 2>/dev/null || echo '[]' ;;
  database:create) echo '{"id":8}' ;;
  bucket:list) jq -c . "$A/buckets.json" ;;
  bucket:create) edit buckets --arg n "$(opt name)" '. + [{id: "fls_new", name: $n}]'; echo '{"id":"fls_new"}' ;;
  bucket:delete) edit buckets --arg i "$1" 'map(select(.id != $i))'; echo '"ok"' ;;
  instance:list) jq -c . "$A/instances.json" ;;
  instance:update) edit instances --arg i "$1" 'map(if .id == $i then .usesScheduler = true else . end)'; echo '{}' ;;
  domain:list) jq -c . "$A/domains.json" ;;
  domain:create)
    edit domains --arg n "$(opt name)" '. + [{id: ("dom_" + $n), name: $n, hostnameStatus: "pending", sslStatus: "pending", originStatus: "pending",
      dnsRecords: {ssl: [{type: "CNAME", name: ("_acme-challenge." + $n), value: ($n + ".dcv.example.test")}], origin: null,
        origin_cname: {type: "CNAME", name: $n, value: "to.example.test"}, dcv: {type: "CNAME", name: ("_acme-challenge." + $n), value: ($n + ".dcv.example.test")}}}]'
    echo '{}' ;;
  environment:primary-domain) edit envs --arg i "$1" --arg d "$(opt domain)" 'map(if .id == $i then .primaryDomainId = $d else . end)'; echo '{}' ;;
  resend:domains) jq -c . "$A/resend.json" ;;
  resend:attach) edit envs --arg i "$1" 'map(if .id == $i then .resend = {id: "r1"} else . end)'; echo '{}' ;;
  bucket-key:list) echo '[{"id":"key_ro","name":"ro","permission":"read_only"},{"id":"key_rw","name":"rw","permission":"read_write"}]' ;;
  command:run)
    # a line per status, then the finished command, as the real CLI; it exits 1 when the command failed
    jq -c '{command_id: .id, status, message: "m"}' "$A/command.json"
    jq -c . "$A/command.json"
    jq -e '.status == "command.success"' "$A/command.json" >/dev/null || exit 1 ;;
  *) echo "unexpected $sub" >&2; exit 2 ;;
esac
STUB
  chmod +x "$STUBS/cloud"
}

# mkaccount: an empty Laravel Cloud account and a project with one laravel-go part
mkaccount() {
  mkdir -p "$A"
  for f in apps envs clusters buckets domains resend; do echo '[]' >"$A/$f.json"; done
  echo '[{"id":"inst_1","name":"App","type":"app","usesScheduler":false}]' >"$A/instances.json"
  echo '{"id":"cmd_1","status":"command.success","output":"done"}' >"$A/command.json"
  mkproject "$P" "PROJECT := demo
PARTS := app:laravel-go:cloud/app
PORT_BASE := 8300
app_CLOUD_REGION := us-east-2
app_CLOUD_DB_staging := demo-staging
app_CLOUD_DB_production := demo-production
app_CLOUD_BUCKET_staging := demo-staging-files
app_CLOUD_BUCKET_production := demo-production-files"
  cp "$STD_TEMPLATES/kinds/laravel-go.mk" "$P/make/kinds/"
  mkdir -p "$P/cloud/app"
  printf 'module example.test/app\n' >"$P/cloud/app/go.mod"
  printf 'LARAVEL_CLOUD_TOKEN staging,production auth,ci no token\n' >"$P/secrets.schema"
  cat >"$P/make/bin/secrets.sh" <<'STUB'
#!/bin/bash
echo "$*" >>"$STUB_LOG/secrets.argv"
while [ $# -gt 0 ] && [ "$1" != -- ]; do shift; done
shift
LARAVEL_CLOUD_TOKEN=tok exec "$@"
STUB
  chmod +x "$P/make/bin/secrets.sh"
  stub_cloud
  stub_cmd docker 'printf "docker %s PW=%s\n" "$*" "${PGPASSWORD-}" >>"$STUB_LOG/docker.log"
case "$*" in
  info) exit "${STUB_DOCKER_RC:-0}" ;;
  *"pg_restore --list"*) grep -q "^PGDMP" ;;
  *pg_dump*) [ ! -f "$STUB_LOG/dump.fails" ] || exit 1; [ -f "$STUB_LOG/dump.empty" ] || echo "PGDMP of $*" ;;
esac'
  mkdir -p "$SECRETS_DIR/recipients/se"
  age-keygen -o "$R/key.txt" 2>/dev/null
  age-keygen -y "$R/key.txt" >"$SECRETS_DIR/recipients/se/mac.txt"
  cd "$P"
  git init -q -b main .
  git remote add origin git@github.com:example/demo.git
}

# full: the account has staging and production, each deployed, with its own cluster and bucket
full() {
  echo '[{"id":"app_1","name":"demo","slug":"demo","region":"us-east-2"}]' >"$A/apps.json"
  cat >"$A/envs.json" <<'J'
[{"id":"env_s","name":"staging","app":"app_1","branch":"main","usesPushToDeploy":false,"currentDeploymentId":"dep_1","databaseSchemaId":"11","bucketIds":["fls_s"]},
 {"id":"env_p","name":"production","app":"app_1","branch":"main","usesPushToDeploy":false,"currentDeploymentId":"dep_2","databaseSchemaId":"22","bucketIds":["fls_p"]}]
J
  cat >"$A/clusters.json" <<'J'
[{"id":"db_s","name":"demo-staging","type":"neon_serverless_postgres","version":"18","status":"available","region":"us-east-2","connection":{"hostname":"s.example.test","port":5432,"username":"u","password":"db-pass-s"}},
 {"id":"db_p","name":"demo-production","type":"neon_serverless_postgres","version":"18","status":"available","region":"us-east-2","connection":{"hostname":"p.example.test","port":5432,"username":"u","password":"db-pass-p"}}]
J
  echo '[{"id":11,"name":"main"}]' >"$A/schemas.db_s.json"
  echo '[{"id":22,"name":"main"},{"id":23,"name":"reports"}]' >"$A/schemas.db_p.json"
  echo '[{"id":"fls_s","name":"demo-staging-files"},{"id":"fls_p","name":"demo-production-files"}]' >"$A/buckets.json"
}

set_env() { jq -c --arg i "$1" "map(if .id == \$i then $2 else . end)" "$A/envs.json" >"$A/tmp" && mv "$A/tmp" "$A/envs.json"; }
calls() { cat "$STUB_LOG/cloud.calls" 2>/dev/null || true; }
has_call() { calls | grep -Eq -- "$1" || { echo "no call $1 in:" >&2; calls >&2; return 1; }; }
no_call() { if calls | grep -Eq -- "$1"; then echo "unexpected $1 in:" >&2; calls >&2; return 1; fi; }
no_change() { no_call '^[a-z-]+:(create|update|delete|run)'; }
no_backup() { [ -z "$(find "$STD_BACKUP_DIR" -type f 2>/dev/null)" ]; }


# --- provision --------------------------------------------------------------------------------------

@test "provision: an empty account gets a cluster, a bucket, an application and an environment, attached and with push-to-deploy off" {
  run tty_run staging make app-provision ENV=staging
  echo "$output"; calls
  [ "$status" -eq 0 ]
  [[ "$output" == *"costs money"* && "$output" == *"is ready"* ]] || false
  has_call '^database-cluster:create \[--name=demo-staging\] \[--type=neon_serverless_postgres\] \[--region=us-east-2\] \[--preset=dev\]'
  has_call '^bucket:create \[--name=demo-staging-files\] \[--visibility=private\]'
  has_call '^application:create \[--name=demo\] \[--repository=example/demo\] \[--source-provider=github\] \[--region=us-east-2\] \[--root-directory=cloud/app\]'
  # the environment a new application comes with becomes staging: no second one is left behind
  has_call '^environment:update \[env_default\] \[--name=staging\]'
  no_call '^environment:create'
  has_call '^environment:update \[env_default\] \[--branch=main\] \[--push-to-deploy=false\] \[--deploy-command=./app migrate --force\]'
  has_call '^environment:update \[env_default\] \[--database-id=7\]'
  has_call '^environment:update \[env_default\] \[--bucket-keys=key_rw:private:default\]'
  no_call '^[a-z-]+:delete'
  # every list is read whole: what is not seen would be created twice
  [ "$(calls | grep -E '^[a-z-]+:list' | grep -vc -- '--limit=0')" -eq 0 ]
}

@test "provision: a wrong answer, or no terminal, creates nothing" {
  run tty_run no make app-provision ENV=staging
  [ "$status" -ne 0 ]
  [[ "$output" == *"you typed 'no'"* ]] || false
  no_change
}

@test "provision: what exists is left alone, and no question is asked" {
  full
  run make app-provision ENV=staging
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"nothing to create"* ]] || false
  no_change
  set_env env_s '.usesPushToDeploy = true'
  run make app-provision ENV=staging
  [ "$status" -eq 0 ]
  [[ "$output" == *"push to deploy is on"* ]] || false
  no_change
}

@test "provision: a run that stopped halfway goes on: only the missing parts are created" {
  full
  echo '[{"id":"fls_p","name":"demo-production-files"}]' >"$A/buckets.json"
  set_env env_s 'del(.currentDeploymentId) | .databaseSchemaId = null | .bucketIds = []'
  run tty_run staging make app-provision ENV=staging
  echo "$output"; calls
  [ "$status" -eq 0 ]
  [ "$(calls | grep -cE ':create')" -eq 1 ]
  has_call '^bucket:create'
  has_call '^environment:update \[env_s\] \[--database-id=11\]'
}

@test "provision: a deployed environment keeps its settings when only its database is missing" {
  full
  set_env env_s '.databaseSchemaId = null'
  run tty_run staging make app-provision ENV=staging
  [ "$status" -eq 0 ]
  no_call 'push-to-deploy|deploy-command'
  has_call '--database-id=11'
}

@test "provision: an attachment is tried again while the database settles, and a real refusal stops it" {
  full
  set_env env_s '.databaseSchemaId = null'
  printf 'x\nx\n' >"$A/busy.environment:update"
  run tty_run staging make app-provision ENV=staging
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$(calls | grep -c '^environment:update')" -eq 3 ]
  : >"$STUB_LOG/cloud.calls"
  echo '{"error":"The database is in another region"}' >"$A/fail.environment:update"
  run tty_run staging make app-provision ENV=staging
  [ "$status" -ne 0 ]
  [[ "$output" == *"another region"* && "$output" == *"run make app-provision ENV=staging again"* ]] || false
  [ "$(calls | grep -c '^environment:update')" -eq 1 ]
}

@test "provision: refuses before asking: no region, another region, a name of another env, a database or bucket already there" {
  run make app-provision ENV=staging app_CLOUD_REGION=
  [ "$status" -ne 0 ]
  [[ "$output" == *"app_CLOUD_REGION"* ]] || false
  run make app-provision ENV=staging app_CLOUD_DB_staging=demo-production
  [ "$status" -ne 0 ]
  [[ "$output" == *"refused: the database cluster"* ]] || false
  full
  run make app-provision ENV=staging app_CLOUD_REGION=eu-west-2
  [ "$status" -ne 0 ]
  [[ "$output" == *"cannot be changed"* ]] || false
  set_env env_s '.databaseSchemaId = "99"'
  run make app-provision ENV=staging
  [ "$status" -ne 0 ]
  [[ "$output" == *"not in demo-staging"* ]] || false
  set_env env_s '.databaseSchemaId = "11" | .bucketIds = ["fls_other"]'
  run make app-provision ENV=staging
  [ "$status" -ne 0 ]
  [[ "$output" == *"already has another bucket"* ]] || false
  no_change
}

@test "provision: production needs CONFIRM=production on the make line; make -n does nothing; local is a note" {
  run tty_run production make lc-provision ENV=production
  [ "$status" -ne 0 ]
  [[ "$output" == *CONFIRM* ]] || false
  CONFIRM=production run tty_run production make app-provision ENV=production
  [ "$status" -ne 0 ]
  run make -n lc-provision ENV=staging
  [ "$status" -eq 0 ]
  run make app-provision
  [ "$status" -eq 0 ]
  [ -z "$(calls)" ]
  run tty_run production make lc-provision ENV=production CONFIRM=production
  [ "$status" -eq 0 ]
  has_call '--name=demo-production\].*--preset=prod'
}

@test "provision: a command with quotes and && reaches the CLI as one argument, and nothing in it runs here" {
  cat >>make/project.mk <<'MK'
app_CLOUD_BUILD := echo 'a b' && touch pwned; go build -o app .
MK
  run tty_run staging make app-provision ENV=staging
  [ "$status" -eq 0 ]
  calls | grep -F "[--build-command=echo 'a b' && touch pwned; go build -o app .]"
  [ ! -e pwned ] && [ ! -e cloud/app/pwned ]
}

# --- provision: queue, scheduler, domains and email (1.19) -------------------------------------------

# extras: the settings, and a curl that plays the API: it keeps its arguments and what it reads on stdin, and adds the queue
extras() {
  cat >>make/project.mk <<'MK'
app_CLOUD_QUEUE_staging := demo-staging-queue
app_CLOUD_SCHEDULER_staging := yes
app_CLOUD_DOMAINS_staging := app.example.test admin.example.test
app_CLOUD_MAIL_FROM_staging := hello@example.test
app_CLOUD_MAIL_NAME := Demo's app
MK
  stub_cmd curl 'for a in "$@"; do printf "[%s]" "$a"; done >>"$STUB_LOG/curl.argv"
cat >>"$STUB_LOG/curl.stdin"
if [ -s "$STUB_LOG/acct/curl.fails" ]; then sed -n 1p "$STUB_LOG/acct/curl.fails"; sed -i.bak 1d "$STUB_LOG/acct/curl.fails"; printf "422"; exit 0; fi
jq -c ". + [{id: \"q1\", name: \"demo-staging-queue\", type: \"managed_queue\"}]" "$STUB_LOG/acct/instances.json" >"$STUB_LOG/acct/tmp"
mv "$STUB_LOG/acct/tmp" "$STUB_LOG/acct/instances.json"
printf "{}\n201"'
}
verify_domains() {
  jq -c 'map(.hostnameStatus = "verified" | .sslStatus = "verified" | .originStatus = "verified" | .dnsRecords = {})' "$A/domains.json" >"$A/tmp"
  mv "$A/tmp" "$A/domains.json"
}

@test "provision: without the new settings nothing about queues, instances, domains or email is even read" {
  full
  run make app-provision ENV=staging
  [ "$status" -eq 0 ]
  no_call '^(instance|domain|resend):'
}

@test "provision: an empty account also gets the queue, the scheduler, the domains with their DNS records, and email when its domain is verified" {
  extras
  echo '[{"id":"r","name":"example.test","status":"verified"}]' >"$A/resend.json"
  run tty_run staging make app-provision ENV=staging
  echo "$output"; calls; cat "$STUB_LOG/curl.argv"
  [ "$status" -eq 0 ]
  has_call '^instance:update \[inst_1\] \[--uses-scheduler=true\] \[--force\]'
  has_call '^domain:create \[env_default\] \[--name=app.example.test\] .*\[--cloudflare-strategy=dns_proxy\] \[--allow-downtime=false\]'
  has_call '^domain:create \[env_default\] \[--name=admin.example.test\]'
  has_call "^resend:attach \\[env_default\\] \\[--from-address=hello@example.test\\] \\[--from-name=Demo's app\\]"
  grep -Fq '/api/environments/env_default/instances' "$STUB_LOG/curl.argv"
  grep -Fq '"name":"demo-staging-queue","type":"managed_queue","size":"mq.flex.256mb","scaling_type":"custom","min_replicas":0,"max_replicas":3' "$STUB_LOG/curl.argv"
  # no worker options, and the token on stdin only
  run grep -E 'tries|timeout|backoff|Bearer|tok' "$STUB_LOG/curl.argv"
  [ "$status" -ne 0 ]
  grep -Fxq 'header = "Authorization: Bearer tok"' "$STUB_LOG/curl.stdin"
  # not connected yet, so not the primary one
  no_call '^environment:primary-domain'
}

@test "provision: each DNS record is printed once, again on the next run, and then the first domain becomes the primary one" {
  full
  extras
  run tty_run staging make app-provision ENV=staging
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | grep -c 'CNAME  _acme-challenge.app.example.test  ->  app.example.test.dcv.example.test')" -eq 1 ]
  [[ "$output" == *"CNAME  admin.example.test  ->  to.example.test"* ]] || false
  [[ "$output" == *"example.test is not a verified sending domain"* ]] || false
  no_call '^resend:attach'
  # nothing is missing now: no question, no change, the records again
  : >"$STUB_LOG/cloud.calls"
  run make app-provision ENV=staging
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"nothing to create"* && "$output" == *"_acme-challenge.admin.example.test"* ]] || false
  no_change
  no_call '^environment:primary-domain'
  [ "$(grep -c POST "$STUB_LOG/curl.argv")" -eq 1 ]
  # connected: one thing to do
  verify_domains
  run tty_run staging make app-provision ENV=staging
  echo "$output"
  [ "$status" -eq 0 ]
  has_call '^environment:primary-domain \[env_s\] \[--domain=dom_app.example.test\]'
  no_change
  [[ "$output" != *"DNS records"* ]] || false
  # and then nothing
  : >"$STUB_LOG/cloud.calls"
  run make app-provision ENV=staging
  [ "$status" -eq 0 ]
  [[ "$output" == *"nothing to create"* ]] || false
  no_call '^environment:primary-domain'
}

@test "provision: only what is missing of them is made" {
  full
  extras
  echo '[{"id":"inst_1","name":"App","type":"app","usesScheduler":true},{"id":"q1","name":"demo-staging-queue","type":"managed_queue"}]' >"$A/instances.json"
  echo '[{"id":"dom_1","name":"app.example.test","hostnameStatus":"verified","sslStatus":"verified","originStatus":"pending"}]' >"$A/domains.json"
  set_env env_s '.resend = {"id":"r1"}'
  run tty_run staging make app-provision ENV=staging
  echo "$output"; calls
  [ "$status" -eq 0 ]
  [ "$(calls | grep -cE ':(create|update|attach|primary-domain)')" -eq 1 ]
  has_call '^domain:create \[env_s\] \[--name=admin.example.test\]'
  [ ! -e "$STUB_LOG/curl.argv" ]
}

@test "provision: a primary domain someone chose is left alone, with a warning" {
  full
  extras
  echo '[{"id":"dom_1","name":"app.example.test","hostnameStatus":"verified","sslStatus":"verified","originStatus":"verified"},{"id":"dom_2","name":"admin.example.test"}]' >"$A/domains.json"
  set_env env_s '.primaryDomainId = "dom_2"'
  run make app-provision ENV=staging app_CLOUD_QUEUE_staging= app_CLOUD_SCHEDULER_staging= app_CLOUD_MAIL_FROM_staging=
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"another primary domain than app.example.test"* ]] || false
  no_call '^environment:primary-domain'
}

@test "provision: the queue is tried again while the environment is busy; a refusal says why and stops" {
  full
  extras
  echo '{"message":"Please wait a few seconds"}' >"$A/curl.fails"
  run tty_run staging make app-provision ENV=staging app_CLOUD_DOMAINS_staging= app_CLOUD_MAIL_FROM_staging=
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$(grep -o POST "$STUB_LOG/curl.argv" | grep -c .)" -eq 2 ]
  echo '[{"id":"inst_1","name":"App","type":"app","usesScheduler":true}]' >"$A/instances.json"
  echo '{"message":"Your plan has no more queues","errors":{"size":["is not valid"]}}' >"$A/curl.fails"
  run tty_run staging make app-provision ENV=staging
  echo "$output"
  [ "$status" -ne 0 ]
  [[ "$output" == *"no more queues"* && "$output" == *"size: is not valid"* && "$output" == *"creating the queue demo-staging-queue failed"* ]] || false
  [[ "$output" != *"Bearer"* ]] || false
  no_call '^domain:create'
}

@test "provision: nothing in the new settings runs here" {
  full
  extras
  cat >>make/project.mk <<'MK'
app_CLOUD_DOMAINS_staging := $$(touch pwned).example.test
app_CLOUD_MAIL_FROM_staging := `touch pwned`@example.test
app_CLOUD_REGION := $$(touch pwned)
MK
  run tty_run staging make app-provision ENV=staging
  [ "$status" -ne 0 ]
  run tty_run staging make app-provision ENV=staging app_CLOUD_DOMAINS_staging=
  [ "$status" -ne 0 ]
  run tty_run staging make app-provision ENV=staging app_CLOUD_DOMAINS_staging= app_CLOUD_MAIL_FROM_staging=
  [ "$status" -ne 0 ]
  [ ! -e pwned ]
  no_change
}

@test "provision: a domain that waits without records is said, with no empty list; the sender's domain is compared in small letters" {
  full
  extras
  echo '[{"id":"dom_1","name":"app.example.test","hostnameStatus":"pending","dnsRecords":{}}]' >"$A/domains.json"
  echo '[{"id":"r","name":"example.test","status":"verified"}]' >"$A/resend.json"
  run tty_run staging make app-provision ENV=staging app_CLOUD_DOMAINS_staging=app.example.test app_CLOUD_MAIL_FROM_staging=Hello@Example.test
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"app.example.test is not connected yet"* && "$output" != *"DNS records to add"* ]] || false
  has_call '^resend:attach \[env_s\] \[--from-address=hello@example.test\]'
}

@test "provision: wrong values and another queue are refused before asking" {
  full
  extras
  for o in app_CLOUD_QUEUE_staging=a.b "app_CLOUD_QUEUE_staging=$(printf 'q%.0s' {1..40})" app_CLOUD_QUEUE_MAX=many app_CLOUD_QUEUE_SIZE= "app_CLOUD_DOMAINS_staging=*" app_CLOUD_SCHEDULER_staging=on \
    app_CLOUD_DOMAINS_staging=https://a.example.test app_CLOUD_DOMAINS_staging=localhost app_CLOUD_DOMAINS_DNS=x app_CLOUD_MAIL_FROM_staging=example.test; do
    run tty_run staging make app-provision ENV=staging "$o"
    echo "$o: $output"
    [ "$status" -ne 0 ]
    [[ "$output" == *"app_CLOUD_"* ]] || false
  done
  echo '[{"id":"q9","name":"other","type":"managed_queue"}]' >"$A/instances.json"
  run tty_run staging make app-provision ENV=staging
  [ "$status" -ne 0 ]
  [[ "$output" == *"already has another queue (other)"* ]] || false
  no_change
  [ ! -e "$STUB_LOG/curl.argv" ]
}

# --- wipe -------------------------------------------------------------------------------------------

@test "wipe: staging only, with CONFIRM=staging on the make line" {
  full
  for a in "" "ENV=production CONFIRM=production" "ENV=production CONFIRM=staging" "ENV=staging" "ENV=staging CONFIRM=production"; do
    for t in app-wipe lc-wipe; do
      # shellcheck disable=SC2086 # several words
      run make $t $a
      [ "$status" -ne 0 ]
      [[ "$output" == *"ENV=staging only"* || "$output" == *CONFIRM* ]] || false
    done
  done
  run env CONFIRM=staging make app-wipe ENV=staging
  [ "$status" -ne 0 ]
  # the script itself refuses too
  CONFIRM=production run bash make/bin/lc.sh wipe --project demo --env production --part app --app demo --cloud-env production --database demo-production --wipe-cmd x
  [ "$status" -ne 0 ]
  [[ "$output" == *"staging only"* ]] || false
  [ -z "$(calls)" ]
}

@test "wipe: copies the database, encrypted, then runs the app's command on staging; nothing is deleted" {
  full
  run make lc-wipe ENV=staging CONFIRM=staging
  echo "$output"; calls
  [ "$status" -eq 0 ]
  has_call '^command:run \[env_s\] \[--cmd=./app migrate:fresh --force\]'
  no_call ':(create|update|delete)'
  local b
  b="$(echo "$STD_BACKUP_DIR/demo/"staging-app-db-*.tar.age)"
  [ -f "$b" ]
  age -d -i "$R/key.txt" "$b" | tar -xOf - ./main.dump | grep -q '^PGDMP'
  # the password goes in through the environment, never as an argument, and is not shown; the client is the server's version
  grep -q 'postgres:18-alpine pg_dump -h s.example.test -p 5432 -U u -d main -Fc PW=db-pass-s' "$STUB_LOG/docker.log"
  [[ "$output" != *db-pass* ]] || false
  no_call db-pass
  assert_no_files "$TMPDIR"
}

@test "wipe: no copy, no wipe: a failed dump, one that cannot be read back, no Docker, no recipients" {
  full
  touch "$STUB_LOG/dump.fails"
  run make app-wipe ENV=staging CONFIRM=staging
  [ "$status" -ne 0 ]
  rm "$STUB_LOG/dump.fails"
  touch "$STUB_LOG/dump.empty"
  run make app-wipe ENV=staging CONFIRM=staging
  [ "$status" -ne 0 ]
  [[ "$output" == *"cannot be read back"* ]] || false
  rm "$STUB_LOG/dump.empty"
  STUB_DOCKER_RC=1 run make app-wipe ENV=staging CONFIRM=staging
  [ "$status" -ne 0 ]
  [[ "$output" == *"Docker is not running: open OrbStack"* ]] || false
  rm "$SECRETS_DIR/recipients/se/mac.txt"
  run make app-wipe ENV=staging CONFIRM=staging
  [ "$status" -ne 0 ]
  no_change
  no_backup
  assert_no_files "$TMPDIR"
}

@test "wipe: refuses when staging's settings point at something else" {
  full
  # the environment, or the cluster, of production
  run make app-wipe ENV=staging CONFIRM=staging app_CLOUD_ENV_staging=production
  [ "$status" -ne 0 ]
  run make app-wipe ENV=staging CONFIRM=staging app_CLOUD_DB_staging=demo-production
  [ "$status" -ne 0 ]
  # staging runs on production's database
  set_env env_s '.databaseSchemaId = "22"'
  run make app-wipe ENV=staging CONFIRM=staging
  [ "$status" -ne 0 ]
  [[ "$output" == *"is not in demo-staging"* ]] || false
  # production runs on staging's
  set_env env_s '.databaseSchemaId = "11"'
  set_env env_p '.databaseSchemaId = "11"'
  run make app-wipe ENV=staging CONFIRM=staging
  [ "$status" -ne 0 ]
  [[ "$output" == *"production uses a database of demo-staging too"* ]] || false
  no_change
  no_backup
}

@test "wipe: a command that fails on Laravel Cloud is a failure, with its output" {
  full
  echo '{"id":"cmd_1","status":"command.failure","output":"boom"}' >"$A/command.json"
  run make app-wipe ENV=staging CONFIRM=staging
  [ "$status" -ne 0 ]
  [[ "$output" == *boom* && "$output" == *"did not succeed"* ]] || false
}

# --- destroy ----------------------------------------------------------------------------------------

@test "destroy: needs CONFIRM=<env> on the make line and the project name typed, staging too, and never runs in CI" {
  full
  for a in "" "ENV=staging" "ENV=staging CONFIRM=production" "ENV=production" "ENV=production CONFIRM=staging"; do
    for t in app-destroy lc-destroy; do
      # shellcheck disable=SC2086 # several words
      run tty_run demo make $t $a BUCKET_UNBACKED=1
      [ "$status" -ne 0 ]
      [[ "$output" == *CONFIRM* || "$output" == *"local has nothing"* ]] || false
    done
  done
  run make app-destroy CONFIRM=local
  [ "$status" -ne 0 ]
  [ -z "$(calls)" ]
  CI=true run tty_run demo make app-destroy ENV=staging CONFIRM=staging BUCKET_UNBACKED=1
  [ "$status" -ne 0 ]
  [[ "$output" == *"CI cannot destroy"* ]] || false
  run tty_run staging make app-destroy ENV=staging CONFIRM=staging BUCKET_UNBACKED=1
  [ "$status" -ne 0 ]
  [[ "$output" == *"you typed 'staging'"* ]] || false
  no_change
  no_backup
}

@test "destroy: a CONFIRM left in the shell does not count, only one typed on the make line" {
  full
  for t in app-destroy lc-destroy; do
    CONFIRM=staging run tty_run demo make $t ENV=staging BUCKET_UNBACKED=1
    [ "$status" -ne 0 ]
    [[ "$output" == *"on the make command line"* ]] || false
  done
  [ -z "$(calls)" ]
  no_backup
}

@test "destroy: copies first, then deletes the environment, its cluster and its bucket, and nothing of the other env" {
  full
  run tty_run demo make lc-destroy ENV=production CONFIRM=production BUCKET_UNBACKED=1
  echo "$output"; calls
  [ "$status" -eq 0 ]
  [ "$(calls | grep -E ':delete')" = "$(printf '%s\n' 'environment:delete [env_p] [--force] [--json] [--no-interaction]' \
    'database-cluster:delete [db_p] [--force] [--json] [--no-interaction]' 'bucket:delete [fls_p] [--force] [--json] [--no-interaction]')" ]
  age -d -i "$R/key.txt" "$STD_BACKUP_DIR/demo/"production-app-db-*.tar.age | tar -tf - | grep -q reports.dump
  [[ "$output" == *"main reports"* ]] || false
  assert_no_files "$TMPDIR"
}

@test "destroy: the application goes with its only environment" {
  full
  jq -c 'map(select(.id == "env_s"))' "$A/envs.json" >"$A/tmp" && mv "$A/tmp" "$A/envs.json"
  run tty_run demo make app-destroy ENV=staging CONFIRM=staging BUCKET_UNBACKED=1
  [ "$status" -eq 0 ]
  has_call '^application:delete \[app_1\]'
  no_call '^environment:delete'
}

@test "destroy: a bucket needs BUCKET_UNBACKED=1 on the make line, not in the environment" {
  full
  BUCKET_UNBACKED=1 run tty_run demo make app-destroy ENV=staging CONFIRM=staging
  [ "$status" -ne 0 ]
  [[ "$output" == *"BUCKET_UNBACKED=1"* ]] || false
  no_change
}

@test "destroy: no copy, no delete" {
  full
  touch "$STUB_LOG/dump.fails"
  run tty_run demo make app-destroy ENV=staging CONFIRM=staging BUCKET_UNBACKED=1
  [ "$status" -ne 0 ]
  no_change
  rm "$STUB_LOG/dump.fails"
  jq -c 'map(.type = "laravel_mysql")' "$A/clusters.json" >"$A/tmp" && mv "$A/tmp" "$A/clusters.json"
  run tty_run demo make app-destroy ENV=staging CONFIRM=staging BUCKET_UNBACKED=1
  [ "$status" -ne 0 ]
  [[ "$output" == *"only Postgres"* ]] || false
  no_change
}

@test "destroy: refuses names of another env and what another environment uses" {
  full
  for o in app_CLOUD_DB_staging=demo-production app_CLOUD_BUCKET_staging=demo-production-files app_CLOUD_ENV_staging=production; do
    run tty_run demo make app-destroy ENV=staging CONFIRM=staging BUCKET_UNBACKED=1 "$o"
    [ "$status" -ne 0 ]
    [[ "$output" == *refused* ]] || false
  done
  set_env env_p '.bucketIds = ["fls_s"]'
  run tty_run demo make app-destroy ENV=staging CONFIRM=staging BUCKET_UNBACKED=1
  [ "$status" -ne 0 ]
  [[ "$output" == *"production uses the bucket"* ]] || false
  no_change
}

@test "destroy: stops at the first failure and a second run goes on; with nothing left it says so" {
  full
  echo '{"error":"no"}' >"$A/fail.database-cluster:delete"
  run tty_run demo make app-destroy ENV=staging CONFIRM=staging BUCKET_UNBACKED=1
  [ "$status" -ne 0 ]
  [[ "$output" == *"Run this again"* ]] || false
  no_call '^bucket:delete'
  rm "$A/fail.database-cluster:delete"
  run tty_run demo make app-destroy ENV=staging CONFIRM=staging BUCKET_UNBACKED=1
  [ "$status" -eq 0 ]
  [ "$(calls | grep -c '^environment:delete')" -eq 1 ]
  has_call '^bucket:delete \[fls_s\]'
  : >"$STUB_LOG/cloud.calls"
  run make app-destroy ENV=staging CONFIRM=staging BUCKET_UNBACKED=1
  [ "$status" -eq 0 ]
  [[ "$output" == *"nothing to delete"* ]] || false
  no_change
}

@test "make -n of provision, wipe and destroy runs nothing" {
  full
  run make -n lc-wipe ENV=staging CONFIRM=staging
  [ "$status" -eq 0 ]
  run make -n lc-destroy ENV=production CONFIRM=production BUCKET_UNBACKED=1
  [ "$status" -eq 0 ]
  [ -z "$(calls)" ]
  no_backup
}

# --- guards that only one thing can trip, each with everything else in order ------------------------

@test "destroy and wipe: an environment whose name is not ENV's is refused, even when it is the only one and uses ENV's data" {
  full
  jq -c 'map(select(.id == "env_p") | .databaseSchemaId = "11" | .bucketIds = ["fls_s"])' "$A/envs.json" >"$A/tmp" && mv "$A/tmp" "$A/envs.json"
  run tty_run demo make app-destroy ENV=staging CONFIRM=staging BUCKET_UNBACKED=1 app_CLOUD_ENV_staging=production
  [ "$status" -ne 0 ]
  [[ "$output" == *"does not say it is staging"* ]] || false
  run make app-wipe ENV=staging CONFIRM=staging app_CLOUD_ENV_staging=production
  [ "$status" -ne 0 ]
  [[ "$output" == *"does not say it is staging"* ]] || false
  no_change
  no_backup
}

@test "destroy and wipe: a cluster or bucket of another project is refused, also when its id is in the settings" {
  full
  jq -c 'map(if .id == "db_s" then .name = "other-staging" else . end)' "$A/clusters.json" >"$A/tmp" && mv "$A/tmp" "$A/clusters.json"
  for n in other-staging db_s; do
    run tty_run demo make app-destroy ENV=staging CONFIRM=staging BUCKET_UNBACKED=1 "app_CLOUD_DB_staging=$n"
    [ "$status" -ne 0 ]
    [[ "$output" == *'the database cluster "other-staging" is not named demo-staging'* ]] || false
    run make app-wipe ENV=staging CONFIRM=staging "app_CLOUD_DB_staging=$n"
    [ "$status" -ne 0 ]
    [[ "$output" == *'the database cluster "other-staging" is not named demo-staging'* ]] || false
  done
  full
  jq -c 'map(if .id == "fls_s" then .name = "demo-stagingx" else . end)' "$A/buckets.json" >"$A/tmp" && mv "$A/tmp" "$A/buckets.json"
  run tty_run demo make app-destroy ENV=staging CONFIRM=staging BUCKET_UNBACKED=1 app_CLOUD_BUCKET_staging=fls_s
  [ "$status" -ne 0 ]
  [[ "$output" == *'the bucket "demo-stagingx" is not named demo-staging'* ]] || false
  no_change
  no_backup
}

@test "wipe: refuses a staging that was never deployed" {
  full
  set_env env_s '.currentDeploymentId = null'
  run make app-wipe ENV=staging CONFIRM=staging
  [ "$status" -ne 0 ]
  [[ "$output" == *"nothing is deployed"* ]] || false
  no_change
}

@test "the script asks for CONFIRM itself, without make" {
  full
  for c in wipe destroy; do
    run tty_run demo bash make/bin/lc.sh "$c" --project demo --env staging --part app --app demo --cloud-env staging \
      --database demo-staging --bucket demo-staging-files --bucket-unbacked --wipe-cmd x
    [ "$status" -ne 0 ]
    [[ "$output" == *"CONFIRM=staging is required"* ]] || false
  done
  [ -z "$(calls)" ]
}

@test "provision: a cluster without a database gets one with a valid name; a repository elsewhere is refused before asking" {
  full
  set_env env_s '.databaseSchemaId = null'
  echo '[]' >"$A/schemas.db_s.json"
  run tty_run staging make app-provision ENV=staging
  [ "$status" -eq 0 ]
  has_call '^database:create \[db_s\] \[--name=demo\]'
  has_call '--database-id=8'
  echo '[]' >"$A/apps.json"
  git remote set-url origin https://gitlab.com/example/demo.git
  : >"$STUB_LOG/cloud.calls"
  run make app-provision ENV=staging
  [ "$status" -ne 0 ]
  [[ "$output" == *"not on GitHub"* ]] || false
  # an ssh alias is looked up
  stub_cmd ssh 'echo "hostname ${STUB_SSH_HOST}"'
  git remote set-url origin git@work:example/demo.git
  STUB_SSH_HOST=git.example.test run make app-provision ENV=staging
  [ "$status" -ne 0 ]
  [[ "$output" == *"not on GitHub"* ]] || false
  no_change
  STUB_SSH_HOST=github.com run tty_run staging make app-provision ENV=staging
  [ "$status" -eq 0 ]
  has_call '--repository=example/demo'
}
