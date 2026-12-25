# project-standard v1.22 (managed: refresh with the project-standard skill, put project changes in make/local.mk)
#
# Kind go: a Go module with one main package (a service or a CLI).
#
# make/project.mk declares it as   <name>:go:<dir>   and may set, per part:
#   <name>_PKG          main package to build and run      (default: ./cmd/<name>)
#   <name>_BIN          binary path inside the module      (default: bin/<name>)
#   <name>_PORT_OFFSET  dev port is PORT_BASE + offset     (default 0; exported to the process as PORT)
#   <name>_PLATFORMS    os/arch list release builds        (default: linux and darwin, amd64 and arm64)
#   <name>_COMPOSE      Docker services it needs           (with _COMPOSE_PROJECT and _SERVICES; default: none)
#   <name>_UI, and the hooks <name>_GENERATE, _GENERATE_CHECK, _LOAD_DATA and _TEST_E2E (1.21: see reference/tools.md)
#
# The Go toolchain comes from mise.toml (go = "...") through the root setup. dev runs with the local
# secrets in the environment. release-assets first runs the check, then cross-compiles static binaries for PLATFORMS
# into dist/ with a sha256 file, named from the VERSION file of the module (which make <name>-bump sets). The GitHub
# Release (<name>-github-release, on the tag <name>-v<version>) attaches those binaries.

# GitHub Release assets: the binaries <part>-cross-build cross-compiles, <part>-<version>-<os>-<arch>.
go_release_assets = set -euo pipefail; $(call std_rel_begin,$(1),go,$(2)) \
  bins=0; for f in "$(CURDIR)/$(2)/dist/$(1)-$$ver-"*-*; do [ -f "$$f" ] || continue; put "$$f"; bins=$$((bins + 1)); done; \
  [ "$$bins" -gt 0 ] || { echo "$(1): no binaries of $$ver in $(2)/dist: run make $(1)-release-assets without NOBUILD=1" >&2; exit 1; }; \
  $(std_rel_end)

# --- run here (1.21) ---------------------------------------------------------------------------
# The same block in the kinds cloud-worker web-pages laravel-go docker go python js; the first one read defines it.
ifndef STD_RUN_HERE
STD_RUN_HERE := 1

# Shell text that defines `ours PID`: true for a process of this project, one whose working directory or command line is
# under the project folder. Whatever else holds a part's port (another project, a container) is left alone.
std_ours_fn = root=$$(pwd -P); ours() { local c a; c=$$(lsof -a -p "$$1" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p'); case "$$c/" in ("$$root"/*) return 0 ;; esac; a=" $$(ps -o command= -p "$$1" 2>/dev/null)"; case "$$a" in (*[\ =]"$$root"/* | *[\ =]"$(CURDIR)"/*) return 0 ;; esac; return 1; };
# std_stop_port part,port
std_stop_port = $(std_ours_fn) seen=; for p in $$(lsof -ti tcp:$(2) -sTCP:LISTEN 2>/dev/null); do seen=1; if ours "$$p"; then kill "$$p" && echo "$(1): stopped port $(2)"; else echo "$(1): port $(2) is held by a program outside this project (pid $$p), left alone"; fi; done; [ -n "$$seen" ] || echo "$(1): nothing listening on port $(2)"
# std_stop_proc part,pattern,port : wrangler dev itself, which would outlive the server it started
std_stop_proc = $(std_ours_fn) for p in $$(pgrep -f "$(2)" 2>/dev/null); do if ours "$$p" && kill "$$p" 2>/dev/null; then echo "$(1): stopped wrangler dev on port $(3)"; sleep 1; fi; done
# std_local_status part,port
std_local_status = if [ -n "$$(lsof -ti tcp:$(2) -sTCP:LISTEN 2>/dev/null)" ]; then echo "$(1): listening on port $(2): http://localhost:$(2)"; else echo "$(1): nothing listening on port $(2) (http://localhost:$(2))"; fi

# std_sh part,SETTING : run the command in <part>_<SETTING> from the project root with PART, ENV and PORT set.
std_sh = PART="$(1)" ENV="$(ENV)" PORT="$($(1)_PORT)" bash -c $(call std_sq,$($(1)_$(2)))

# Project hooks, declared only when make/project.mk sets them.
# std_hook part,verb,SETTING,group,description,prerequisites
define std_hook
$(call std_verb,$(1),$(2),$(4),$(5))
.PHONY: $(1)-$(2)
$(1)-$(2): $(6)
	@$(if $(filter LOAD_DATA,$(3)),$$(call std_production_guard) && )$$(call std_sh,$(1),$(3))
endef
# std_hooks part,prerequisites,has-own-test-e2e
define std_hooks
$(if $($(1)_GENERATE),$(call std_hook,$(1),generate,GENERATE,test,Rewrite the generated code,$(2)))
$(if $($(1)_GENERATE_CHECK),$(call std_hook,$(1),generate-check,GENERATE_CHECK,test,Fail when the generated code is out of date,$(2)))
$(if $($(1)_GENERATE_CHECK),$(1)-check: $(1)-generate-check)
$(if $($(1)_LOAD_DATA),$(call std_hook,$(1),load-data,LOAD_DATA,dev,Load real reference data (safe to repeat; CONFIRM=production for production),$(2)))
$(if $($(1)_TEST_E2E),$(if $(3),,$(call std_hook,$(1),test-e2e,TEST_E2E,test,A full journey on this machine,$(2))))
endef

# std_serve part,dir : <part>_SERVE, else the script preview, start or serve of package.json.
std_serve = test "$(ENV)" = local || { echo "$(1)-serve runs locally, drop ENV=$(ENV)"; exit 1; }; $(if $($(1)_SERVE),$(call std_sh,$(1),SERVE),$(call std_serve_script,$(1),$(2)))
std_serve_script = if [ -f "$(2)/package.json" ]; then for s in preview start serve; do if $(call std_node_has,$(2),$$s); then cd "$(2)" && PORT="$($(1)_PORT)" $(call std_node_run,$(2)) "$$s"; exit $$?; fi; done; fi; echo "$(1): nothing to serve: add a preview or start or serve script to $(2)/package.json or set $(1)_SERVE in make/project.mk" >&2; exit 1
endif

# --- the dashboard a part serves (1.21) --------------------------------------------------------
# The same block in the kinds cloud-worker laravel-go docker go python.
ifndef STD_UI
STD_UI := 1

# <part>_UI: a JavaScript dashboard the part serves, a folder from the project root with its own package.json.
std_ui_ready = [ -f "$(1)/package.json" ] || { echo "no package.json in $(1) (the _UI folder of make/project.mk)" >&2; exit 1; }; if ! ( $(call std_node_fresh,$(1)) ); then $(call std_node_setup,$(1)); fi
define std_ui
$(if $(call std_dir_bad,$($(1)_UI)),$(error $(1)_UI: '$($(1)_UI)' must be a folder inside the project))
$(call std_extra,$(1),dev-ui,dev,Run only the dev script of the dashboard the part serves)
.PHONY: $(1)-dev-ui std-ui-setup-$(1) std-ui-check-$(1) std-ui-build-$(1) std-ui-distclean-$(1)
$(1)-setup: std-ui-setup-$(1)
$(1)-check: std-ui-check-$(1)
$(1)-build: std-ui-build-$(1)
$(1)-distclean: std-ui-distclean-$(1)
std-ui-setup-$(1):
	@$$(call std_node_setup,$$($(1)_UI))
std-ui-check-$(1):
	@set -euo pipefail; $$(call std_ui_ready,$$($(1)_UI)); has() { $$(call std_node_has,$$($(1)_UI),$$$$1); }; \
	list="lint typecheck"; if has check; then list=check; fi; ran=0; cd $$($(1)_UI); \
	for s in $$$$list; do if has "$$$$s"; then printf '> %s: %s\n' "$$($(1)_UI)" "$$$$s"; CI=1 $$(call std_node_run,$$($(1)_UI)) "$$$$s"; ran=1; fi; done; \
	[ "$$$$ran" = 1 ] || { echo "$(1): no check or lint or typecheck script in $$($(1)_UI)/package.json" >&2; exit 1; }
std-ui-build-$(1):
	@set -euo pipefail; $$(call std_ui_ready,$$($(1)_UI)); \
	if $$(call std_node_has,$$($(1)_UI),build); then cd $$($(1)_UI) && $$(call std_node_run,$$($(1)_UI)) build; else echo "$(1): no build script in $$($(1)_UI)/package.json"; fi
std-ui-distclean-$(1):
	@$$(call std_node_distclean,$$($(1)_UI))
$(1)-dev-ui:
	@set -euo pipefail; test "$$(ENV)" = local || { echo "$(1)-dev-ui runs locally, drop ENV=$$(ENV)"; exit 1; }; \
	$$(call std_ui_ready,$$($(1)_UI)); cd $$($(1)_UI) && $$(call std_node_run,$$($(1)_UI)) dev
endef

endif

# --- Docker services of a part (1.21) ----------------------------------------------------------
# The same block in the kinds cloud-worker go python js.
ifndef STD_SERVICES
STD_SERVICES := 1

# <part>_COMPOSE: Docker services the part needs (none, or unset: no services). std_up and std_down are true without it.
std_compose = $(filter-out none,$($(1)_COMPOSE))
std_dc = docker compose -p "$(or $($(1)_COMPOSE_PROJECT),$(PROJECT)-$(1))" -f "$($(1)_COMPOSE)"
std_up = $(if $(call std_compose,$(1)),$(std_docker) && $(call std_dc,$(1)) up -d --wait $($(1)_SERVICES),true)
std_down = $(if $(call std_compose,$(1)),$(call std_docker_or,$(1),no services to stop) && $(call std_dc,$(1)) stop,true)
define std_services
$(call std_extra,$(1),services,dev,Start the Docker services of the part and wait until they are healthy)
.PHONY: $(1)-services
$(1)-services:
	@$$(call std_up,$(1))
endef

endif

define kind_go
$(1)_PKG ?= ./cmd/$(1)
$(1)_PLATFORMS ?= linux/amd64 linux/arm64 darwin/amd64 darwin/arm64
$(1)_BIN ?= bin/$(1)
$(1)_PORT_OFFSET ?= 0
$(1)_PORT := $(shell expr $(PORT_BASE) + $(or $($(1)_PORT_OFFSET),0))
$(1)_SEC := $(CURDIR)/$(STD_BIN)/secrets.sh
.PHONY: $(1)-setup $(1)-dev $(1)-check $(1)-test $(1)-format $(1)-build $(1)-cross-build $(1)-stop $(1)-status $(1)-version $(1)-clean $(1)-distclean

$(call std_verb,$(1),setup,setup,Download the Go modules)
$(1)-setup:
	@cd $(2) && go mod download

$(call std_verb,$(1),dev,dev,Run the service locally with the local secrets in the environment)
$(1)-dev:
	@set -euo pipefail; test "$(ENV)" = local || { echo "$(1)-dev runs locally, drop ENV=$(ENV)"; exit 1; }; \
	$$(call std_up,$(1)); \
	cd $(2) && $$($(1)_SEC) exec --env local -- env PORT=$$($(1)_PORT) go run $$($(1)_PKG)

$(call std_verb,$(1),stop,dev,Stop the process of this project on the part port and its services)
$(1)-stop:
	@$$(call std_stop_port,$(1),$$($(1)_PORT)); $$(call std_down,$(1))

$(call std_verb,$(1),status,dev,Whether the service listens on the part port)
$(1)-status:
	@$$(if $$(filter local,$$(ENV)),$$(call std_local_status,$(1),$$($(1)_PORT)),echo "$(1): deploys nothing: its status is for ENV=local")

$(call std_verb,$(1),check,test,gofmt vet and the race-enabled tests)
$(1)-check:
	@set -euo pipefail; cd $(2); \
	unformatted=$$$$(gofmt -l .); \
	test -z "$$$$unformatted" || { echo "$(1): not gofmt-formatted: $$$$unformatted"; exit 1; }; \
	go vet ./...; \
	go test -race ./...

$(call std_verb,$(1),test,test,Race-enabled unit tests with TEST=pattern for one test)
$(1)-test:
	@cd $(2) && go test -race $(if $(TEST),-run '$(TEST)') ./...

$(call std_verb,$(1),format,test,Rewrite the formatting with gofmt)
$(1)-format:
	@cd $(2) && gofmt -w .

$(call std_verb,$(1),build,deploy,Build the binary for this machine into the bin directory)
$(1)-build:
	@cd $(2) && CGO_ENABLED=0 go build -o $$($(1)_BIN) $$($(1)_PKG)

# the build of release-assets: every platform into dist/ (make <name>-build is for this machine)
$(1)-cross-build:
	@set -euo pipefail; cd $(2); \
	ver=$$$$(cat VERSION 2>/dev/null || echo dev); \
	mkdir -p dist; \
	for p in $$($(1)_PLATFORMS); do os=$$$$(dirname "$$$$p"); arch=$$$$(basename "$$$$p"); \
	  CGO_ENABLED=0 GOOS=$$$$os GOARCH=$$$$arch go build -trimpath -ldflags "-s -w -X main.version=$$$$ver" -o dist/$(1)-$$$$ver-$$$$os-$$$$arch $$($(1)_PKG); \
	done; \
	( cd dist && { sha256sum $(1)-$$$$ver-*-* 2>/dev/null || shasum -a 256 $(1)-$$$$ver-*-*; } > $(1)-$$$$ver.sha256 ); \
	ls -1 dist

$(call std_release,$(1),go,$(2),go_release_assets,check cross-build)

$(call std_verb,$(1),version,setup,Print the version from the VERSION file)
$(1)-version:
	@cat $(2)/VERSION 2>/dev/null || echo "dev"

$(call std_verb,$(1),clean,dev,Remove the binaries and the release output)
$(1)-clean:
	@rm -rf "$(2)/bin" "$(2)/dist"

# the Go module cache is shared by every project on this Mac and stays
$(call std_verb,$(1),distclean,dev,Clean and remove the packages of the dashboard; the shared Go module cache stays)
$(1)-distclean: $(1)-clean

$(if $(call std_compose,$(1)),$(call std_services,$(1)))
$(if $($(1)_UI),$(call std_ui,$(1)))
$(call std_hooks,$(1),,)
endef
