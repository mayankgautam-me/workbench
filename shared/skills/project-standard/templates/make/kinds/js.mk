# project-standard v1.18 (managed: refresh with the project-standard skill, put project changes in make/local.mk)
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
#   <name>_CI_PATHS      more folders whose change runs its CI job: the workspace packages it uses (read by scaffold.sh)
#
# The package manager comes from the lockfile (npm, pnpm or Bun), the part's own or, for a workspace member, the project root's:
# see "JavaScript packages" in common.mk. A script the package.json does not have is skipped with a line that says so, except
# when none of the check scripts is there: check then fails, because a gate that runs nothing is not a gate.
#
# Version: <dir>/VERSION, set by make <name>-bump. Its GitHub Release (tag <name>-v<version>) has the CHANGELOG notes, no files.

define kind_js
$(1)_PORT_OFFSET ?= 0
$(1)_PORT := $(shell expr $(PORT_BASE) + $(or $($(1)_PORT_OFFSET),0))
$(1)_SEC := $(CURDIR)/$(STD_BIN)/secrets.sh
$(1)_RUN ?= $$(call std_node_run,$(2))
$(1)_OUT ?= dist
$(1)_TEST_FLAG ?= -t
.PHONY: $(1)-doctor $(1)-setup $(1)-dev $(1)-stop $(1)-check $(1)-test $(1)-test-e2e $(1)-format $(1)-build $(1)-run $(1)-version $(1)-clean $(1)-distclean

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

$(call std_ready,$(1),$(2),std_node_ready,dev check test test-e2e format build run)

$(call std_verb,$(1),dev,dev,Run the dev script with PORT set to the part port)
$(1)-dev:
	@set -euo pipefail; \
	test "$(ENV)" = local || { echo "$(1)-dev runs locally, drop ENV=$(ENV)"; exit 1; }; \
	cd $(2) && $(if $(filter 1,$($(1)_DEV_SECRETS)),$$($(1)_SEC) exec --env local -- )env PORT=$$($(1)_PORT) $$($(1)_RUN) dev$$(if $$($(1)_DEV_ARGS), $$(call std_node_sep,$(2)) $$($(1)_DEV_ARGS))

$(call std_verb,$(1),stop,dev,Stop the process listening on the part port)
$(1)-stop:
	@pids=$$$$(lsof -ti tcp:$$($(1)_PORT) -sTCP:LISTEN 2>/dev/null || true); \
	if [ -n "$$$$pids" ]; then kill $$$$pids && echo "$(1): stopped port $$($(1)_PORT)"; else echo "$(1): nothing listening on port $$($(1)_PORT)"; fi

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

$(call std_verb,$(1),test-e2e,test,Run the test:e2e script when package.json has one)
$(1)-test-e2e:
	@set -euo pipefail; if $$(call std_node_has,$(2),test:e2e); then cd $(2) && $$($(1)_RUN) test:e2e; else echo "$(1): no test:e2e script in $(2)/package.json"; fi

$(call std_verb,$(1),format,test,Rewrite formatting with the format or fmt script)
$(1)-format:
	@set -euo pipefail; for s in format fmt; do \
	  if $$(call std_node_has,$(2),$$$$s); then cd $(2); $$($(1)_RUN) $$$$s; exit 0; fi; \
	done; echo "$(1): no format script in $(2)/package.json, nothing to format"

$(call std_verb,$(1),build,dev,Run the build script)
$(1)-build:
	@set -euo pipefail; if $$(call std_node_has,$(2),build); then cd $(2) && $$($(1)_RUN) build; else echo "$(1): no build script in $(2)/package.json, nothing to build"; fi

# SCRIPT reaches the shell through its environment, never as text make pastes into the recipe.
$(call std_extra,$(1),run,dev,Run any other script of package.json: SCRIPT=<name>)
$(1)-run:
	@$$(call std_need,SCRIPT) && cd $(2) && $$($(1)_RUN) "$$$$SCRIPT"

$(call std_verb,$(1),version,release,Package version from $(2)/VERSION)
$(1)-version:
	@printf '%s %s\n' "$(1)" "$$$$($$(STD_RELEASE) version --part $(1) --kind js --part-dir $(2) 2>/dev/null || echo 'none yet (make $(1)-bump sets it)')"

$(call std_release,$(1),js,$(2),,)

$(call std_verb,$(1),clean,dev,Remove the build output)
$(1)-clean:
	@cd $(2) && for d in $$($(1)_OUT); do case "$$$$d" in "" | . | /* | *..*) echo "$(1): $(1)_OUT: $$$$d is not a folder inside $(2)" >&2; exit 1 ;; esac; rm -rf "./$$$$d"; done

$(call std_verb,$(1),distclean,dev,Remove the build output and the installed packages)
$(1)-distclean: $(1)-clean
	@$$(call std_node_distclean,$(2))
endef
