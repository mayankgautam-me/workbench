# project-standard v1.22 (managed: refresh with the project-standard skill, put project changes in make/local.mk)
#
# Kind web-pages: a static site, an Astro site, a Vite app or a Next.js static export, served by Cloudflare Pages.
#
# make/project.mk declares it as   <name>:web-pages:<dir>   and may set, per part:
#   <name>_PAGES         Pages project name            (default PROJECT-<name>)
#   <name>_OUT           build output, from the root   (default <dir>/out for next, <dir>/dist for astro and vite, <dir> for static)
#   <name>_PORT_OFFSET   dev port is PORT_BASE + offset (default 0)
#   <name>_HEALTH        path checked by smoke         (default /)
#   <name>_URL_<env>     public URL in that env        (staging, production)
#   <name>_ACCESS_HOST   Cloudflare Access (make <name>-access, 1.7): the host it guards (default: the custom domain
#                        of env.<ENV> in wrangler.jsonc; <name>_ACCESS_HOST_<env> for one env)
#   <name>_ACCESS_PATH   the path under it (default: empty, the whole host)
#   <name>_ACCESS_EMAIL_DOMAINS, <name>_ACCESS_EMAILS   who may sign in: email domains and single addresses (spaces)
#   <name>_ACCESS_SESSION   the application's session duration (default 24h)
#
# Since 1.21 also: <name>_SERVE (what make <name>-serve runs; default: the preview, start or serve script of
# package.json) and the hooks <name>_GENERATE, _GENERATE_CHECK, _LOAD_DATA and _TEST_E2E (commands run from the root).
#
# The framework comes from the files: astro.config.mjs/.js/.ts/.cjs is astro, next.config.* is next, vite.config.* is
# vite, anything else is static. astro check runs in <name>-check when @astrojs/check is in the part's package.json.
# A wrangler.jsonc without pages_build_output_dir in the part dir makes it a static-assets Worker instead of a Pages project:
# assets.directory is the build output, env.<name> blocks name the Worker of each env, its routes put it on a custom
# domain, and workers_dev: false with preview_urls: false leave that domain its only address (Pages cannot turn off
# *.pages.dev). deploy runs wrangler deploy --env ENV from the part dir; provision has nothing to create.
# The part's package.json pins wrangler. Deploys to ENV=staging go to the Pages preview branch
# "staging"; ENV=production goes to the production branch "main" and needs CONFIRM=production.
# Secrets reach wrangler through `secrets.sh exec` only. Package binaries run through the part's package manager:
# `pnpm exec` with pnpm-lock.yaml, `bunx --no-install` with bun.lock (the part's own lockfile or, in a workspace, the
# project root's), else `npx --no-install` (<name>_EXEC overrides it).

# Releases: <name>-bump sets <dir>/VERSION and tags <name>-v<version>; make release-push sends the tag, and that tag's
# workflow (release.yml) checks, builds and deploys production (make <name>-deploy ENV=production CONFIRM=production),
# then makes the GitHub Release (<name>-github-release) with the CHANGELOG notes only, no files. A push to main deploys
# staging (the Pages preview branch) unless the part is production-only.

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

define kind_web-pages
$(1)_FRAMEWORK := $(if $(wildcard $(addprefix $(2)/astro.config.,mjs js ts cjs)),astro,$(if $(wildcard $(2)/next.config.*),next,$(if $(wildcard $(2)/vite.config.*),vite,static)))
$(1)_PAGES ?= $(PROJECT)-$(1)
# pages (wrangler pages deploy to the Pages project) or worker (a static-assets Worker: the part's wrangler.jsonc names it,
# its custom domain, and turns workers.dev and preview URLs off). A wrangler.jsonc without pages_build_output_dir makes it worker.
# A wrangler file that sets pages_build_output_dir (the scaffold writes one) is the Pages project's config: still pages.
$(1)_TARGET ?= $(if $(wildcard $(2)/wrangler.jsonc $(2)/wrangler.json),$(if $(shell grep -l pages_build_output_dir $(wildcard $(2)/wrangler.jsonc $(2)/wrangler.json) 2>/dev/null),pages,worker),pages)
$(1)_OUT ?= $(if $(wildcard $(addprefix $(2)/astro.config.,mjs js ts cjs)),$(2)/dist,$(if $(wildcard $(2)/next.config.*),$(2)/out,$(if $(wildcard $(2)/vite.config.*),$(2)/dist,$(2))))
$(1)_PORT_OFFSET ?= 0
$(1)_PORT := $(shell expr $(PORT_BASE) + $(or $($(1)_PORT_OFFSET),0))
$(1)_HEALTH ?= /
$(1)_SEC := $(CURDIR)/$(STD_BIN)/secrets.sh
$(1)_CF := $(CURDIR)/$(STD_BIN)/cf.sh
$(1)_ACCESS_SESSION ?= 24h
# the part's Cloudflare Access settings, for cf.sh access, access-check and access-doctor (read when the recipe runs)
$(1)_ACCESS_ARGS = --part $(1) --dir $(2) --host "$$(or $$($(1)_ACCESS_HOST_$$(ENV)),$$($(1)_ACCESS_HOST))" --path "$$($(1)_ACCESS_PATH)" --email-domains "$$($(1)_ACCESS_EMAIL_DOMAINS)" --emails "$$($(1)_ACCESS_EMAILS)" --session "$$($(1)_ACCESS_SESSION)"
$(1)_BRANCH := $(if $(filter production,$(ENV)),main,staging)
$(1)_EXEC ?= $$(call std_node_exec,$(2))
$(1)_LINT_CMD := $(if $(wildcard $(2)/biome.json),$$($(1)_EXEC) biome check .,$(if $(wildcard $(2)/eslint.config.*),$$($(1)_EXEC) eslint .,echo "lint skipped (no biome.json or eslint config)"))
.PHONY: $(1)-setup $(1)-dev $(1)-stop $(1)-serve $(1)-check $(1)-test $(1)-format $(1)-build $(1)-deploy $(1)-test-remote $(1)-smoke $(1)-provision $(1)-access $(1)-access-check $(1)-doctor $(1)-logs $(1)-status $(1)-versions $(1)-clean $(1)-distclean

$(call std_verb,$(1),setup,setup,Install the site packages with the package manager of the lockfile (npm or pnpm or Bun))
$(1)-setup:
	@if [ -f $(2)/package.json ]; then $$(call std_node_setup,$(2)); else echo "$(1): no package.json, nothing to install"; fi

# The commands that run the site's packages install them first when node_modules is missing or older than
# package.json or the lockfile (std_ready in common.mk). A site without package.json is always ready.
$(call std_ready,$(1),$(2),std_node_ready,dev serve check test format build deploy smoke test-remote provision $(if $(filter local,$(ENV)),,status) versions logs)

$(call std_verb,$(1),dev,dev,Run the framework dev server or wrangler pages dev on the part port)
$(1)-dev:
	@set -euo pipefail; \
	test "$(ENV)" = local || { echo "$(1)-dev runs locally, drop ENV=$(ENV)"; exit 1; }; \
	fw="$$($(1)_FRAMEWORK)"; \
	case "$$$$fw" in \
	  astro) cd $(2) && $$($(1)_EXEC) astro dev --port $$($(1)_PORT) --strictPort ;; \
	  next) cd $(2) && $$($(1)_EXEC) next dev --port $$($(1)_PORT) ;; \
	  vite) cd $(2) && $$($(1)_EXEC) vite --port $$($(1)_PORT) --strictPort ;; \
	  *) $$(call std_node_bin,$(2),wrangler) pages dev $$($(1)_OUT) --port $$($(1)_PORT) ;; \
	esac

$(call std_verb,$(1),stop,dev,Stop the dev or serve process of this project on the part port)
$(1)-stop:
	@$$(call std_stop_proc,$(1),wrangler.* pages dev .*--port $$($(1)_PORT)( |$$$$),$$($(1)_PORT)); \
	$$(call std_stop_port,$(1),$$($(1)_PORT))

$(call std_extra,$(1),serve,dev,Run the built site here: <part>_SERVE or the preview or start or serve script)
$(1)-serve:
	@$$(call std_serve,$(1),$(2))

$(call std_verb,$(1),check,test,Lint typecheck and unit tests of the site and astro check when @astrojs/check is installed)
$(1)-check:
	@set -euo pipefail; cd $(2); \
	if [ "$$($(1)_FRAMEWORK)" = astro ]; then \
	  if [ -f package.json ] && grep -q '"@astrojs/check"' package.json; then $$($(1)_EXEC) astro check; \
	  else echo "$(1): astro check skipped (@astrojs/check is not a dependency of $(2))"; fi; \
	fi; \
	if [ -f tsconfig.json ]; then $$($(1)_EXEC) tsc --noEmit; fi; \
	$$($(1)_LINT_CMD); \
	if ls vitest.config.* >/dev/null 2>&1; then $$($(1)_EXEC) vitest run --passWithNoTests; fi

$(call std_verb,$(1),test,test,Unit tests with vitest when a vitest config exists and TEST=pattern for one test)
$(1)-test:
	@if ls $(2)/vitest.config.* >/dev/null 2>&1; then cd $(2) && $$($(1)_EXEC) vitest run --passWithNoTests $(if $(TEST),-t '$(TEST)'); else echo "$(1): no vitest config, no unit tests"; fi

$(call std_verb,$(1),format,test,Rewrite formatting with biome when biome is configured)
$(1)-format:
	@cd $(2) && if [ -f biome.json ]; then $$($(1)_EXEC) biome format --write .; else echo "$(1): no biome.json, nothing to format"; fi

$(call std_verb,$(1),build,deploy,Build the site with the framework or copy the static files into OUT)
$(1)-build:
	@set -euo pipefail; \
	fw="$$($(1)_FRAMEWORK)"; \
	case "$$$$fw" in \
	  astro) cd $(2) && $$($(1)_EXEC) astro build ;; \
	  next) cd $(2) && $$($(1)_EXEC) next build ;; \
	  vite) cd $(2) && $$($(1)_EXEC) vite build ;; \
	  *) echo "$(1): static site, nothing to build" ;; \
	esac

# Every target that touches ENV=production starts its recipe line with a guard that shares the shell line
# with the action (never a recipe line of its own or a prerequisite: `make -i` would skip those).

$(call std_verb,$(1),deploy,deploy,Check build then deploy to ENV (Pages or the static-assets Worker) then smoke)
$(1)-deploy:
	@$$(call std_remote_guard,$(1)) && $(MAKE) --no-print-directory $(1)-check && $(MAKE) --no-print-directory $(1)-build && { set -euo pipefail; \
	if [ "$$($(1)_TARGET)" = worker ]; then \
	  ( cd $(2) && $$($(1)_SEC) exec --env $(ENV) -- $$(call std_node_bin,$(2),wrangler) deploy --env $(ENV) ); \
	else \
	  $$($(1)_SEC) exec --env $(ENV) -- $$(call std_node_bin,$(2),wrangler) pages deploy $$($(1)_OUT) --project-name $$($(1)_PAGES) --branch $$($(1)_BRANCH) --commit-hash "$$$$(git rev-parse HEAD 2>/dev/null || echo unknown)"; \
	fi; \
	$(MAKE) --no-print-directory $(1)-smoke; }

$(call std_verb,$(1),smoke,deploy,Fetch the health path and tests/smoke against the URL of ENV or SMOKE_BASE)
$(1)-smoke:
	@set -euo pipefail; \
	base="$(or $(SMOKE_BASE),$($(1)_URL_$(ENV)))"; \
	test -n "$$$$base" || { echo "$(1): no URL for $(ENV), set $(1)_URL_$(ENV) in make/project.mk"; exit 1; }; \
	$(if $(std_smoke_access),$$($(1)_SEC) exec --env $(ENV) -- bash -c '. $(STD_BIN)/lib.sh; smoke_get "$$$$0"' "$$$$base$$($(1)_HEALTH)",$(STD_LIB); smoke_get "$$$$base$$($(1)_HEALTH)"); \
	echo "$(1): health ok at $$$$base$$($(1)_HEALTH)"; \
	if [ -d $(2)/tests/smoke ]; then cd $(2) && BASE_URL="$$$$base" $$($(1)_EXEC) vitest run --passWithNoTests tests/smoke; fi

$(call std_verb,$(1),test-remote,deploy,Run tests/remote against the deployed ENV)
$(1)-test-remote:
	@$$(call std_remote_guard,$(1)) && { set -euo pipefail; \
	base="$($(1)_URL_$(ENV))"; \
	test -n "$$$$base" || { echo "$(1): set $(1)_URL_$(ENV) in make/project.mk"; exit 1; }; \
	test -d $(2)/tests/remote || { echo "$(1): no $(2)/tests/remote"; exit 1; }; \
	cd $(2) && $$($(1)_SEC) exec --env $(ENV) -- env BASE_URL="$$$$base" $$($(1)_EXEC) vitest run tests/remote; }

$(call std_extra,$(1),provision,cloudflare,Create the Pages project of this site in ENV when it is missing (a Worker site needs none))
$(1)-provision:
	@$$(call std_production_guard) && { set -euo pipefail; \
	if [ "$$($(1)_TARGET)" = worker ]; then echo "$(1): a static-assets Worker, nothing to provision: make $(1)-deploy creates it"; exit 0; fi; \
	out=$$$$($$($(1)_SEC) exec --env $(ENV) -- $$(call std_node_bin,$(2),wrangler) pages project create $$($(1)_PAGES) --production-branch main 2>&1) || { printf '%s\n' "$$$$out" | grep -qi 'already exists' || { printf '%s\n' "$$$$out"; exit 1; }; }; \
	echo "$(1): Pages project $$($(1)_PAGES) is ready"; }

$(call std_verb,$(1),status,cloudflare,The local dev server or with ENV the Pages project or the Worker deployments)
$(1)-status:
	@if [ "$(ENV)" = local ]; then $$(call std_local_status,$(1),$$($(1)_PORT)); \
	elif [ "$$($(1)_TARGET)" = worker ]; then cd $(2) && $$($(1)_SEC) exec --env $(ENV) -- $$(call std_node_bin,$(2),wrangler) versions list --env $(ENV); \
	else $$($(1)_SEC) exec --env $(ENV) -- $$(call std_node_bin,$(2),wrangler) pages project list; fi

$(call std_verb,$(1),versions,deploy,List the recent Pages deployments of ENV)
$(1)-versions:
	@if [ "$$($(1)_TARGET)" = worker ]; then cd $(2) && $$($(1)_SEC) exec --env $(ENV) -- $$(call std_node_bin,$(2),wrangler) versions list --env $(ENV); \
	else $$($(1)_SEC) exec --env $(ENV) -- $$(call std_node_bin,$(2),wrangler) pages deployment list --project-name $$($(1)_PAGES); fi

$(call std_verb,$(1),logs,dev,Follow the Pages function logs of ENV)
$(1)-logs:
	@test "$(ENV)" != local || { echo "$(1): local logs stream in the make dev terminal, use ENV=staging or ENV=production"; exit 0; }
	@if [ "$$($(1)_TARGET)" = worker ]; then cd $(2) && $$($(1)_SEC) exec --env $(ENV) -- $$(call std_node_bin,$(2),wrangler) tail --env $(ENV) --format pretty; \
	else $$($(1)_SEC) exec --env $(ENV) -- $$(call std_node_bin,$(2),wrangler) pages deployment tail --project-name $$($(1)_PAGES); fi

# Cloudflare Access (1.7): the part's self-hosted application, its Allow and Service Auth policies and its service token,
# found or made by the name <project>-<env>-<part>; a new token's id and secret go into the secrets, the application's aud
# and the team domain into env.<ENV>.vars of wrangler.jsonc. DRY=1 reads only (no CONFIRM needed), ROTATE=1 gives the
# token a new secret. Needs CF_TOKEN_PERMS := access in make/project.mk.
$(call std_extra,$(1),access,cloudflare,Find or create the Access application and policies and service token of ENV (DRY=1 plan only; ROTATE=1 new token secret; CONFIRM=production))
$(1)-access:
	@$(if $(filter 1,$(DRY)),true,$$(call std_production_guard)) && $$($(1)_CF) access --env $(ENV) $$($(1)_ACCESS_ARGS)$(if $(filter 1,$(DRY)), --dry)$(if $(filter 1,$(ROTATE)), --rotate-token)

$(call std_extra,$(1),access-check,cloudflare,Read only: Access stops the health path of ENV without the service token and lets it through with it)
$(1)-access-check:
	@$$($(1)_CF) access-check --env $(ENV) $$($(1)_ACCESS_ARGS) --url-base "$($(1)_URL_$(ENV))" --health "$$($(1)_HEALTH)"

$(call std_verb,$(1),doctor,setup,Check the Access settings of the site read only (CF_TOKEN_PERMS and secrets.schema))
$(1)-doctor:
	@$$($(1)_CF) access-doctor $$($(1)_ACCESS_ARGS)

$(call std_verb,$(1),version,release,Site version from $(2)/VERSION)
$(1)-version:
	@printf '%s %s\n' "$(1)" "$$$$($$(STD_RELEASE) version --part $(1) --kind web-pages --part-dir $(2) 2>/dev/null || echo 'none yet (make $(1)-bump sets it)')"

$(call std_release,$(1),web-pages,$(2),,)

$(call std_hooks,$(1),$(1)-ready,)

$(call std_verb,$(1),clean,dev,Remove the build output of the site)
$(1)-clean:
	@rm -rf "$(2)/dist" "$(2)/out" "$(2)/.next"

$(call std_verb,$(1),distclean,dev,Remove the build output and the installed packages of the site)
$(1)-distclean: $(1)-clean
	@$$(call std_node_distclean,$(2))
endef
