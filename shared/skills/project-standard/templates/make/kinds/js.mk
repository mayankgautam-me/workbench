# project-standard v1.22 (managed: refresh with the project-standard skill, put project changes in make/local.mk)
#
# Kind js: a JavaScript or TypeScript package that runs through the scripts of its own package.json (since 1.17): a web front
# end another part serves, an admin site, a component library, a shared package. A site that Cloudflare serves is web-pages, a
# Worker cloud-worker; this kind deploys nothing.
#
# make/project.mk declares it as   <name>:js:<dir>   and may set, per part:
#   <name>_CHECK         the scripts make <name>-check runs, in order    (default: check, else lint and typecheck; then test)
#   <name>_PORT_OFFSET   dev port is PORT_BASE + offset                  (default 0; exported to the dev script as PORT)
#   <name>_DEV_ARGS      arguments for the dev script                    (default: none; for Vite `= --port $(<name>_PORT)`, with = and not :=)
#   <name>_DEV_SECRETS   1 runs dev with the local secrets in its environment (default: without, a bundler can inline them)
#   <name>_OUT           folders the build writes, relative to <dir>     (default: dist)
#   <name>_TEST_FLAG     the test runner's flag for TEST=<pattern>       (default: -t)
#   <name>_SERVE        what make <name>-serve runs                      (default: the preview, start or serve script)
#   <name>_COMPOSE      Docker services it needs (with _COMPOSE_PROJECT and _SERVICES; default: none)
#   and the hooks <name>_GENERATE, _GENERATE_CHECK, _LOAD_DATA, _TEST_E2E (instead of the test:e2e script)
#   <name>_CI_PATHS      more folders whose change runs its CI job: the workspace packages it uses (read by scaffold.sh)
#
# The package manager comes from the lockfile (npm, pnpm or Bun), the part's own or, for a workspace member, the project root's:
# see "JavaScript packages" in common.mk. A script the package.json does not have is skipped with a line that says so, except
# when none of the check scripts is there: check then fails, because a gate that runs nothing is not a gate.
#
# Version: <dir>/VERSION, set by make <name>-bump. Its GitHub Release (tag <name>-v<version>) has the CHANGELOG notes, no files.
#   <name>_RELEASED_WITH  the part that serves this one, when it goes out inside that part's release (1.22): this part then has
#                         no version, CHANGELOG, release command or tag of its own; its changes go in that part's CHANGELOG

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

# js_released_with part,other : <part>_RELEASED_WITH must name another part, one that is released on its own.
js_released_with = $(if $(filter-out $(1),$(filter $(2),$(foreach p,$(PARTS),$(call std_name,$(p))))),$(if $($(2)_RELEASED_WITH),$(error $(1)_RELEASED_WITH: $(2) is itself released with $($(2)_RELEASED_WITH))),$(error $(1)_RELEASED_WITH: '$(2)' is not another part in PARTS))
# js_release part,dir : the version and release commands of a part that is released on its own
define js_release
.PHONY: $(1)-version
$(call std_verb,$(1),version,release,Package version from $(2)/VERSION)
$(1)-version:
	@printf '%s %s\n' "$(1)" "$$$$($$(STD_RELEASE) version --part $(1) --kind js --part-dir $(2) 2>/dev/null || echo 'none yet (make $(1)-bump sets it)')"

$(call std_release,$(1),js,$(2),,)
endef

define kind_js
$(1)_PORT_OFFSET ?= 0
$(1)_PORT := $(shell expr $(PORT_BASE) + $(or $($(1)_PORT_OFFSET),0))
$(1)_SEC := $(CURDIR)/$(STD_BIN)/secrets.sh
$(1)_RUN ?= $$(call std_node_run,$(2))
$(1)_OUT ?= dist
$(1)_TEST_FLAG ?= -t
.PHONY: $(1)-doctor $(1)-setup $(1)-dev $(1)-stop $(1)-check $(1)-test $(1)-test-e2e $(1)-status $(1)-serve $(1)-format $(1)-build $(1)-script $(1)-clean $(1)-distclean

$(call std_verb,$(1),doctor,setup,Check the package manager and the installed packages read only)
$(1)-doctor:
	@bad=0; $(STD_LIB); pm=$$(call std_node_pm,$(2)); \
	if [ -f $(2)/package.json ]; then log_ok "$(1): $(2)/package.json"; else log_err "$(1): no package.json in $(2)"; bad=1; fi; \
	for t in node $$$$pm; do \
	  if command -v $$$$t >/dev/null 2>&1; then log_ok "$(1): $$$$t"; else log_err "$(1): $$$$t not found: pin it in mise.toml, then mise install"; bad=1; fi; \
	done; \
	if ( $$(call std_node_ready,$(1),$(2)) ); then log_ok "$(1): packages installed"; else log_warn "$(1): packages missing or older than the lockfile: make $(1)-setup"; fi; \
	exit $$$$bad

$(call std_verb,$(1),setup,setup,Install the packages with the package manager of the lockfile (npm or pnpm or Bun))
$(1)-setup:
	@$$(call std_node_setup,$(2))

$(call std_ready,$(1),$(2),std_node_ready,dev serve check test test-e2e format build script)

$(call std_verb,$(1),dev,dev,Run the dev script with PORT set to the part port)
$(1)-dev:
	@set -euo pipefail; \
	test "$(ENV)" = local || { echo "$(1)-dev runs locally, drop ENV=$(ENV)"; exit 1; }; \
	$$(call std_up,$(1)); \
	cd $(2) && $(if $(filter 1,$($(1)_DEV_SECRETS)),$$($(1)_SEC) exec --env local -- )env PORT=$$($(1)_PORT) $$($(1)_RUN) dev$$(if $$($(1)_DEV_ARGS), $$(call std_node_sep,$(2)) $$($(1)_DEV_ARGS))

$(call std_verb,$(1),stop,dev,Stop the process of this project on the part port and its services)
$(1)-stop:
	@$$(call std_stop_port,$(1),$$($(1)_PORT)); $$(call std_down,$(1))

$(call std_verb,$(1),status,dev,Whether the dev or serve process listens on the part port)
$(1)-status:
	@$$(if $$(filter local,$$(ENV)),$$(call std_local_status,$(1),$$($(1)_PORT)),echo "$(1): deploys nothing: its status is for ENV=local")

$(call std_extra,$(1),serve,dev,Run the built package here: <part>_SERVE or the preview or start or serve script)
$(1)-serve:
	@$$(call std_serve,$(1),$(2))

# CI=1: vitest and its kin run once instead of watching the files when make runs in a terminal.
$(call std_verb,$(1),check,test,Run the check scripts of package.json: check or else lint and typecheck; then test)
$(1)-check:
	@set -euo pipefail; has() { $$(call std_node_has,$(2),$$$$1); }; \
	list="$$($(1)_CHECK)"; given="$$$$list"; \
	if [ -z "$$$$list" ]; then if has check; then list="check test"; else list="lint typecheck test"; fi; fi; \
	ran=0; cd $(2); \
	for s in $$$$list; do \
	  if has "$$$$s"; then printf '> %s: %s\n' "$(1)" "$$$$s"; CI=1 $$($(1)_RUN) "$$$$s"; ran=1; \
	  elif [ -n "$$$$given" ]; then echo "$(1): $(1)_CHECK names $$$$s and $(2)/package.json has no such script" >&2; exit 1; fi; \
	done; \
	[ "$$$$ran" = 1 ] || { echo "$(1): none of the scripts $$$$list is in $(2)/package.json: add one, or name yours in $(1)_CHECK (make/project.mk)" >&2; exit 1; }

$(call std_verb,$(1),test,test,Run the test script once with TEST=pattern for one test)
$(1)-test:
	@set -euo pipefail; if $$(call std_node_has,$(2),test); then cd $(2) && CI=1 $$($(1)_RUN) test$(if $(TEST), $$(call std_node_sep,$(2)) $$($(1)_TEST_FLAG) "$$$$TEST"); \
	else echo "$(1): no test script in $(2)/package.json, no unit tests"; fi

$(call std_verb,$(1),test-e2e,test,Run <part>_TEST_E2E or the test:e2e script when package.json has one)
$(1)-test-e2e:
	@$$(if $$($(1)_TEST_E2E),$$(call std_sh,$(1),TEST_E2E),set -euo pipefail; if $$(call std_node_has,$(2),test:e2e); then cd $(2) && $$($(1)_RUN) test:e2e; else echo "$(1): no test:e2e script in $(2)/package.json"; fi)

$(call std_verb,$(1),format,test,Rewrite formatting with the format or fmt script)
$(1)-format:
	@set -euo pipefail; for s in format fmt; do \
	  if $$(call std_node_has,$(2),$$$$s); then cd $(2); $$($(1)_RUN) $$$$s; exit 0; fi; \
	done; echo "$(1): no format script in $(2)/package.json, nothing to format"

$(call std_verb,$(1),build,dev,Run the build script)
$(1)-build:
	@set -euo pipefail; if $$(call std_node_has,$(2),build); then cd $(2) && $$($(1)_RUN) build; else echo "$(1): no build script in $(2)/package.json, nothing to build"; fi

# SCRIPT reaches the shell through its environment, never as text make pastes into the recipe.
$(call std_extra,$(1),script,dev,Run any other script of package.json: SCRIPT=<name>)
$(1)-script:
	@$$(call std_need,SCRIPT) && cd $(2) && $$($(1)_RUN) "$$$$SCRIPT"

$(if $(strip $($(1)_RELEASED_WITH)),$(call js_released_with,$(1),$(strip $($(1)_RELEASED_WITH))),$(call js_release,$(1),$(2)))

$(call std_verb,$(1),clean,dev,Remove the build output)
$(1)-clean:
	@cd $(2) && for d in $$($(1)_OUT); do case "$$$$d" in "" | . | /* | *..*) echo "$(1): $(1)_OUT: $$$$d is not a folder inside $(2)" >&2; exit 1 ;; esac; rm -rf "./$$$$d"; done

$(call std_verb,$(1),distclean,dev,Remove the build output and the installed packages)
$(1)-distclean: $(1)-clean
	@$$(call std_node_distclean,$(2))

$(if $(call std_compose,$(1)),$(call std_services,$(1)))
$(call std_hooks,$(1),$(1)-ready,has-e2e)
endef
