# project-standard v1.19 (managed: refresh with the project-standard skill, put project changes in make/local.mk)
#
# Kind laravel-go: a Laravel Go application (go.mod requires go.laravel.com) with its services in Docker for development and
# tests, deployed to Laravel Cloud (since 1.17). A plain Go service or CLI is the kind go.
#
# make/project.mk declares it as   <name>:laravel-go:<dir>   and may set, per part:
#   <name>_PKG              main package                                 (default: .)
#   <name>_BIN              the binary make <name>-build writes          (default: bin/<name>)
#   <name>_PORT_OFFSET      dev port is PORT_BASE + offset               (default 0; exported to the process as PORT)
#   <name>_DEV_CMD          what make <name>-dev runs in <dir>           (default: go run <PKG>; a live reloader, for example)
#   <name>_COMPOSE          the compose file of its services             (default: the first of <dir>/compose.yaml, infra/compose.yaml,
#                           compose.yaml; "none" when they run some other way)
#   <name>_COMPOSE_PROJECT  the Docker Compose project                   (default: PROJECT-<name>, so two projects whose compose
#                           files sit in folders of the same name do not share containers and data)
#   <name>_SERVICES         the services dev and the tests start         (default: postgres; they need a healthcheck)
#   <name>_TEST_DATABASE_URL  the test database                          (no default: tests then run without a DATABASE_URL)
#   <name>_HEALTH           health path smoke checks                     (default: /up)
#   <name>_URL_<env>        public URL in that env                       (staging, production)
#   <name>_CLOUD_APP        the application's name or id on Laravel Cloud   (default: PROJECT)
#   <name>_CLOUD_ENV_<env>  the name or id of its environment there      (default: staging, production)
#   <name>_CLOUD_DB_<env>   its database cluster there (name or id; for provision, wipe and destroy <project>-<env>[-...])
#   and for make <name>-provision, wipe and destroy (1.18):
#   <name>_CLOUD_REGION     where the application and the database are   (no default: cloud region:list)
#   <name>_CLOUD_BRANCH_<env>  the branch the environment follows        (default: main)
#   <name>_CLOUD_DB_TYPE, _CLOUD_DB_VERSION  the engine of a new cluster (default: neon_serverless_postgres, the newest)
#   <name>_CLOUD_DB_PRESET_<env>  its size                               (default: dev for staging, prod for production)
#   <name>_CLOUD_BUCKET_<env>  a private bucket, named <project>-<env>[-...]  (default: none)
#   <name>_CLOUD_BUCKET_DISK, _CLOUD_BUCKET_JURISDICTION                 (default: private, default; or eu, us)
#   <name>_CLOUD_DEPLOY     the deploy command of a new environment      (default: ./app migrate --force)
#   <name>_CLOUD_BUILD, _CLOUD_START  its build and start commands       (default: what Laravel Cloud detects)
#   <name>_CLOUD_QUEUE_<env>  a managed queue, such as <project>-<env>-queue (1.19; default: none; at most 39 characters)
#   <name>_CLOUD_QUEUE_SIZE, _CLOUD_QUEUE_MAX  its size and most workers (default: mq.flex.256mb, 3; it scales down to none)
#   <name>_CLOUD_SCHEDULER_<env>  yes turns the scheduler on             (1.19; default: left as it is)
#   <name>_CLOUD_DOMAINS_<env>  its host names, the primary one first    (1.19; default: none)
#   <name>_CLOUD_DOMAINS_DNS  how they are on Cloudflare                 (default: dns_proxy; or dns, none)
#   <name>_CLOUD_MAIL_FROM_<env>  the sender address, through Resend     (1.19; default: none; its domain verified there first)
#   <name>_CLOUD_MAIL_NAME  the sender's name                            (default: the application's)
#   <name>_CLOUD_WIPE_CMD   what rebuilds the database of staging        (default: ./app migrate:fresh --force)
#   <name>_CI_PATHS         more folders whose change runs its CI job    (read by scaffold.sh)
#
# Laravel Cloud builds from the Git repository: it deploys the newest commit of the branch its environment follows, with the
# build, deploy and start commands set there. So make <name>-deploy (lc.sh) refuses uncommitted or unpushed work, starts the
# deployment of that branch, waits for it, and fails when what was deployed is not HEAD. Turn push-to-deploy off there, or
# a push goes live without make check. Only the application's root directory is on the running machines: a deploy command
# cannot call a script above it. Migrations run there as the deploy command (./app migrate --force), never from here.
# Laravel Cloud has no rollback through its API: make <name>-rollback says what to do instead.
#
# dev and migrate take DATABASE_URL from the local secrets only, never from your shell.
# The tests get DATABASE_URL from STD_TEST_DATABASE_URL (the CI job's Postgres) or <name>_TEST_DATABASE_URL, never from the
# secrets, and one set in your shell is removed: a test run cannot reach a real database by accident.
#
# Releases: <name>-bump sets <dir>/VERSION and tags <name>-v<version>; that tag's workflow checks, builds and deploys
# production, then makes the GitHub Release with the CHANGELOG notes, no files: what it releases is the deploy.

define kind_laravel-go
$(1)_PKG ?= .
$(1)_BIN ?= bin/$(1)
$(1)_PORT_OFFSET ?= 0
$(1)_PORT := $(shell expr $(PORT_BASE) + $(or $($(1)_PORT_OFFSET),0))
$(1)_DEV_CMD ?= go run $$($(1)_PKG)
$(1)_COMPOSE ?= $(firstword $(wildcard $(2)/compose.yaml infra/compose.yaml compose.yaml) none)
$(1)_COMPOSE_PROJECT ?= $(PROJECT)-$(1)
$(1)_SERVICES ?= postgres
$(1)_HEALTH ?= /up
$(1)_CLOUD_APP ?= $(PROJECT)
$(1)_CLOUD_ENV_staging ?= staging
$(1)_CLOUD_ENV_production ?= production
$(1)_CLOUD_BRANCH_staging ?= main
$(1)_CLOUD_BRANCH_production ?= main
$(1)_CLOUD_DB_TYPE ?= neon_serverless_postgres
$(1)_CLOUD_DB_PRESET_staging ?= dev
$(1)_CLOUD_DB_PRESET_production ?= prod
$(1)_CLOUD_BUCKET_DISK ?= private
$(1)_CLOUD_BUCKET_JURISDICTION ?= default
$(1)_CLOUD_QUEUE_SIZE ?= mq.flex.256mb
$(1)_CLOUD_QUEUE_MAX ?= 3
$(1)_CLOUD_DOMAINS_DNS ?= dns_proxy
$(1)_CLOUD_DEPLOY ?= ./app migrate --force
$(1)_CLOUD_WIPE_CMD ?= ./app migrate:fresh --force
$(1)_SEC := $(CURDIR)/$(STD_BIN)/secrets.sh
$(1)_LC := $(CURDIR)/$(STD_BIN)/lc.sh
$(1)_LC_ARGS = --part $(1) --env "$$(ENV)" --app "$$($(1)_CLOUD_APP)" --cloud-env "$$($(1)_CLOUD_ENV_$$(ENV))"
# the database and the bucket of ENV, for provision, wipe and destroy
$(1)_LC_DATA = --database "$$($(1)_CLOUD_DB_$$(ENV))" --bucket "$$($(1)_CLOUD_BUCKET_$$(ENV))"
$(1)_DC = docker compose -p "$$($(1)_COMPOSE_PROJECT)" -f "$$($(1)_COMPOSE)"
$(1)_HAS_DC = $$(filter-out none,$$($(1)_COMPOSE))
# starts the services and waits until they are healthy; nothing without a compose file or services
$(1)_UP = $$(if $$(and $$($(1)_HAS_DC),$$(strip $$($(1)_SERVICES))),$$($(1)_DC) up -d --wait $$($(1)_SERVICES),true)
# the environment of the tests: the test database, or none at all; in CI the job's own Postgres, so no services are started
$(1)_TEST_DB = $$(or $$(STD_TEST_DATABASE_URL),$$($(1)_TEST_DATABASE_URL))
$(1)_TEST_ENV = env -u DATABASE_URL $$(if $$($(1)_TEST_DB),DATABASE_URL='$$($(1)_TEST_DB)')
$(1)_TEST_UP = $$(if $$(STD_TEST_DATABASE_URL),true,$$(if $$($(1)_TEST_DATABASE_URL),$$($(1)_UP),true))
.PHONY: $(1)-setup $(1)-doctor $(1)-services $(1)-dev $(1)-stop $(1)-status $(1)-logs $(1)-migrate $(1)-reset $(1)-check $(1)-test $(1)-format $(1)-build $(1)-smoke $(1)-test-remote $(1)-deploy $(1)-promote $(1)-versions $(1)-rollback $(1)-secrets $(1)-backup $(1)-provision $(1)-wipe $(1)-destroy $(1)-version $(1)-clean

$(call std_verb,$(1),setup,setup,Download the Go modules)
$(1)-setup:
	@cd $(2) && go mod download

$(call std_verb,$(1),doctor,setup,Check Go and Docker and the Laravel Cloud CLI read only)
$(1)-doctor:
	@bad=0; $(STD_LIB); \
	if command -v go >/dev/null 2>&1; then log_ok "$(1): $$$$(go version | cut -d' ' -f3)"; else log_err "$(1): go not found: pin it in mise.toml, then mise install"; bad=1; fi; \
	if grep -qs 'go\.laravel\.com' $(2)/go.mod; then log_ok "$(1): Laravel Go module in $(2)"; else log_warn "$(1): $(2)/go.mod does not require go.laravel.com: a plain Go service is the kind go"; fi; \
	if [ -n "$$($(1)_HAS_DC)" ]; then \
	  if docker info >/dev/null 2>&1; then log_ok "$(1): Docker runs ($$($(1)_COMPOSE))"; else log_warn "$(1): Docker is not running: dev and the database tests need it ($$($(1)_COMPOSE))"; fi; \
	else log_info "$(1): no compose file: start its services yourself"; fi; \
	[ -n "$$($(1)_TEST_DB)" ] || log_warn "$(1): no $(1)_TEST_DATABASE_URL in make/project.mk: tests that need a database do not get one"; \
	$$($(1)_LC) doctor || bad=1; exit $$$$bad

$(call std_extra,$(1),services,dev,Start the services of the part in Docker and wait until they are healthy)
$(1)-services:
	@$$($(1)_UP)

$(call std_verb,$(1),dev,dev,Start the services then run the app locally with the local secrets in the environment)
$(1)-dev:
	@set -euo pipefail; test "$(ENV)" = local || { echo "$(1)-dev runs locally, drop ENV=$(ENV)"; exit 1; }; \
	$$($(1)_UP); \
	cd $(2) && env -u DATABASE_URL $$($(1)_SEC) exec --env local -- env PORT=$$($(1)_PORT) $$($(1)_DEV_CMD)

$(call std_verb,$(1),stop,dev,Stop the app on the part port and its services; their data stays)
$(1)-stop:
	@pids=$$$$(lsof -ti tcp:$$($(1)_PORT) -sTCP:LISTEN 2>/dev/null || true); \
	if [ -n "$$$$pids" ]; then kill $$$$pids && echo "$(1): stopped port $$($(1)_PORT)"; else echo "$(1): nothing listening on port $$($(1)_PORT)"; fi; \
	$$(if $$($(1)_HAS_DC),$$($(1)_DC) stop,true)

$(call std_verb,$(1),status,laravel-cloud,The services locally or the Laravel Cloud environment of ENV and what it runs)
$(1)-status:
	@$$(if $$(filter local,$$(ENV)),$$(if $$($(1)_HAS_DC),$$($(1)_DC) ps,echo "$(1): no compose file"),$$($(1)_LC) status $$($(1)_LC_ARGS))

$(call std_verb,$(1),logs,dev,Follow the logs of the services locally or of the Laravel Cloud environment of ENV)
$(1)-logs:
	@$$(if $$(filter local,$$(ENV)),$$(if $$($(1)_HAS_DC),$$($(1)_DC) logs -f --tail 100,echo "$(1): no compose file"),$$($(1)_LC) logs $$($(1)_LC_ARGS))

$(call std_extra,$(1),migrate,dev,Run the migrations on the local database (on Laravel Cloud they are the deploy command))
$(1)-migrate:
	@set -euo pipefail; test "$(ENV)" = local || { echo "$(1)-migrate is local: on Laravel Cloud the deploy command runs ./app migrate --force with every deploy"; exit 1; }; \
	$$($(1)_UP); cd $(2) && env -u DATABASE_URL $$($(1)_SEC) exec --env local -- go run $$($(1)_PKG) migrate --force

# reset removes the volumes of the part's own compose file, so every service of that file starts empty again
$(call std_verb,$(1),reset,dev,Remove the local services with their data then start them and migrate again needs CONFIRM=local)
$(1)-reset:
	@test "$(ENV)" = local || { echo "$(1)-reset is for ENV=local only"; exit 1; }; $$(call std_confirm,local) && { set -euo pipefail; \
	test -n "$$($(1)_HAS_DC)" || { echo "$(1): no compose file, so nothing to reset: the database is yours to empty" >&2; exit 1; }; \
	$$($(1)_DC) down --volumes; $(MAKE) --no-print-directory $(1)-migrate; }

$(call std_verb,$(1),check,test,gofmt and go vet and the race-enabled tests against the test database)
$(1)-check:
	@set -euo pipefail; $$($(1)_TEST_UP); cd $(2); \
	unformatted=$$$$(gofmt -l .); \
	test -z "$$$$unformatted" || { echo "$(1): not gofmt-formatted: $$$$unformatted"; exit 1; }; \
	go vet ./...; \
	$$($(1)_TEST_ENV) go test -race ./...

$(call std_verb,$(1),test,test,Race-enabled tests against the test database with TEST=pattern for one test)
$(1)-test:
	@set -euo pipefail; $$($(1)_TEST_UP); cd $(2); $$($(1)_TEST_ENV) go test -race $(if $(TEST),-run "$$$$TEST") ./...

$(call std_verb,$(1),format,test,Rewrite the formatting with gofmt)
$(1)-format:
	@cd $(2) && gofmt -w .

$(call std_verb,$(1),build,deploy,Build the binary as Laravel Cloud does for this machine)
$(1)-build:
	@cd $(2) && CGO_ENABLED=0 go build -trimpath -ldflags "-s -w" -o $$($(1)_BIN) $$($(1)_PKG)

$(call std_verb,$(1),smoke,deploy,Fetch the health path then run tests/smoke against the URL of ENV or SMOKE_BASE)
$(1)-smoke:
	@set -euo pipefail; \
	base="$(or $(SMOKE_BASE),$($(1)_URL_$(ENV)))"; \
	test -n "$$$$base" || { echo "$(1): no URL for $(ENV), set $(1)_URL_$(ENV) in make/project.mk"; exit 1; }; \
	$(if $(std_smoke_access),$$($(1)_SEC) exec --env $(ENV) -- bash -c '. $(STD_BIN)/lib.sh; smoke_get "$$$$0"' "$$$$base$$($(1)_HEALTH)",$(STD_LIB); smoke_get "$$$$base$$($(1)_HEALTH)"); \
	echo "$(1): health ok at $$$$base$$($(1)_HEALTH)"; \
	if [ -d $(2)/tests/smoke ]; then cd $(2) && env -u DATABASE_URL BASE_URL="$$$$base" go test -count=1 ./tests/smoke/...; fi

$(call std_verb,$(1),test-remote,deploy,Run tests/remote against the deployed ENV (none is fine))
$(1)-test-remote:
	@$$(call std_remote_guard,$(1)) && { set -euo pipefail; \
	base="$($(1)_URL_$(ENV))"; \
	test -n "$$$$base" || { echo "$(1): set $(1)_URL_$(ENV) in make/project.mk"; exit 1; }; \
	if [ ! -d $(2)/tests/remote ]; then echo "$(1): no $(2)/tests/remote, nothing to run"; exit 0; fi; \
	cd $(2) && $$($(1)_SEC) exec --env $(ENV) -- env -u DATABASE_URL -u LARAVEL_CLOUD_TOKEN BASE_URL="$$$$base" go test -count=1 ./tests/remote/...; }

$(call std_verb,$(1),deploy,deploy,Check then deploy the pushed HEAD to the Laravel Cloud environment of ENV then smoke)
$(1)-deploy:
	@$$(call std_remote_guard,$(1)) && { test -n "$($(1)_URL_$(ENV))$(SMOKE_BASE)" || { echo "$(1): no URL for $(ENV), so the deploy could not be checked: set $(1)_URL_$(ENV) in make/project.mk first"; exit 1; }; } && env -u SOPS_AGE_KEY $(MAKE) --no-print-directory $(1)-check && $$($(1)_LC) deploy $$($(1)_LC_ARGS) && $(MAKE) --no-print-directory $(1)-smoke

$(call std_verb,$(1),promote,deploy,Deploy to production the commit staging runs now (CONFIRM=production))
$(1)-promote:
	@$$(call std_remote_guard,$(1)) && { \
	test "$(ENV)" = production || { echo "$(1)-promote deploys to production, use ENV=production CONFIRM=production"; exit 1; }; } && \
	{ test -n "$($(1)_URL_production)$(SMOKE_BASE)" || { echo "$(1): no URL for production, so the deploy could not be checked: set $(1)_URL_production in make/project.mk first"; exit 1; }; } && $$($(1)_LC) promote $$($(1)_LC_ARGS) --staging-env "$$($(1)_CLOUD_ENV_staging)" && $(MAKE) --no-print-directory $(1)-smoke ENV=production

$(call std_verb,$(1),versions,deploy,List the deployments of ENV on Laravel Cloud)
$(1)-versions:
	@$$($(1)_LC) versions $$($(1)_LC_ARGS)

$(call std_verb,$(1),rollback,deploy,Say how to roll ENV back: Laravel Cloud has no rollback through its API)
$(1)-rollback:
	@$$($(1)_LC) rollback $$($(1)_LC_ARGS)

$(call std_extra,$(1),secrets,laravel-cloud,Set the variables the schema marks for lc in the Laravel Cloud environment of ENV and ROTATE=NAME to replace one)
$(1)-secrets:
	@$$(call std_remote_guard,$(1)) && $$($(1)_LC) secrets $$($(1)_LC_ARGS) $(if $(ROTATE),--rotate "$$$$ROTATE")

$(call std_extra,$(1),backup,laravel-cloud,Take a snapshot of the database cluster of ENV on Laravel Cloud (it stays there))
$(1)-backup:
	@$$($(1)_LC) backup $$($(1)_LC_ARGS) --database "$$($(1)_CLOUD_DB_$$(ENV))"

$(call std_extra,$(1),provision,laravel-cloud,Create what ENV is missing on Laravel Cloud after showing it and asking: database; bucket; application; environment; queue; scheduler; domains; email)
$(1)-provision:
	@$$(call std_production_guard) && $$($(1)_LC) provision $$($(1)_LC_ARGS) $$($(1)_LC_DATA) --part-dir "$(2)" --region $$(call std_sq,$$($(1)_CLOUD_REGION)) --branch $$(call std_sq,$$($(1)_CLOUD_BRANCH_$$(ENV))) --db-type $$(call std_sq,$$($(1)_CLOUD_DB_TYPE)) --db-version $$(call std_sq,$$($(1)_CLOUD_DB_VERSION)) --db-preset $$(call std_sq,$$($(1)_CLOUD_DB_PRESET_$$(ENV))) --bucket-disk $$(call std_sq,$$($(1)_CLOUD_BUCKET_DISK)) --bucket-jurisdiction $$(call std_sq,$$($(1)_CLOUD_BUCKET_JURISDICTION)) --build-cmd $$(call std_sq,$$($(1)_CLOUD_BUILD)) --deploy-cmd $$(call std_sq,$$($(1)_CLOUD_DEPLOY)) --start-cmd $$(call std_sq,$$($(1)_CLOUD_START)) --queue $$(call std_sq,$$($(1)_CLOUD_QUEUE_$$(ENV))) --queue-size $$(call std_sq,$$($(1)_CLOUD_QUEUE_SIZE)) --queue-max $$(call std_sq,$$($(1)_CLOUD_QUEUE_MAX)) --scheduler $$(call std_sq,$$($(1)_CLOUD_SCHEDULER_$$(ENV))) --domains $$(call std_sq,$$(strip $$($(1)_CLOUD_DOMAINS_$$(ENV)))) --domains-dns $$(call std_sq,$$($(1)_CLOUD_DOMAINS_DNS)) --mail-from $$(call std_sq,$$($(1)_CLOUD_MAIL_FROM_$$(ENV))) --mail-name $$(call std_sq,$$($(1)_CLOUD_MAIL_NAME))

$(call std_extra,$(1),wipe,laravel-cloud,Staging only: copy the database to this Mac then rebuild it empty (needs CONFIRM=staging))
$(1)-wipe:
	@test "$(ENV)" = staging || { echo "$(1)-wipe is for ENV=staging only"; exit 1; }; $$(call std_confirm,staging) && $$($(1)_LC) wipe $$($(1)_LC_ARGS) $$($(1)_LC_DATA) --wipe-cmd $$(call std_sq,$$($(1)_CLOUD_WIPE_CMD))

$(call std_extra,$(1),destroy,laravel-cloud,Copy the database to this Mac then delete what ENV has on Laravel Cloud (needs CONFIRM=<env> and the project name typed; a bucket needs BUCKET_UNBACKED=1))
$(1)-destroy:
	@test "$(ENV)" != local || { echo "$(1)-destroy: local has nothing on Laravel Cloud"; exit 1; }; $$(call std_confirm,$(ENV)) && $$($(1)_LC) destroy $$($(1)_LC_ARGS) $$($(1)_LC_DATA) $(STD_BUCKET_FLAG)

$(call std_verb,$(1),version,release,App version from $(2)/VERSION)
$(1)-version:
	@printf '%s %s\n' "$(1)" "$$$$($$(STD_RELEASE) version --part $(1) --kind laravel-go --part-dir $(2) 2>/dev/null || echo 'none yet (make $(1)-bump sets it)')"

$(call std_release,$(1),laravel-go,$(2),,)

$(call std_verb,$(1),clean,dev,Remove the binary)
$(1)-clean:
	@rm -rf "$(2)/bin"
endef
