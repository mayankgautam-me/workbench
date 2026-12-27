---
name: project-standard
description: One set of `make` commands per stage of work (setup, dev, test, Cloudflare, Laravel Cloud, secrets, deploy, CI, firmware, hardware, mechanical, apps, release), the same in every project. Use when starting a new project or asked to "set up a project", to "make this project standard", to adopt, update or audit an existing project against the standard, when asked which make command does something, and for secrets, Cloudflare tokens and resources, Laravel Cloud deploys, CI, firmware flashing, KiCad, Altium or FreeCAD workflow questions in a project whose make/common.mk says "project-standard".
---

# Project standard

Every project gets the same commands: `make <verb>` for the whole project, `make <part>-<verb>`
for one part. The full spec (stages, commands, secrets, CI, Cloudflare token permissions, a new
Mac) is `reference/standard.md` in this skill; read the section you need before answering a
question about it. `reference/tools.md` lists every target of every part kind and the tool it runs.
`reference/mechanical.md` is the layout of a FreeCAD part and its `share.json`: read it before making or changing an enclosure.
`reference/contract.md` is how the pieces fit together, for changing the skill.

Skill folder: `~/.agents/skills/project-standard` (below: `$SKILL`).

Pick the mode from the request. If a folder is not standard and the user did not ask to adopt it,
offer adopt; never change it silently.

## new: a new project

1. Ask, with options (AskUserQuestion when available):
   - the project name (lowercase, `-` allowed) and the folder (default `~/Projects/<name>`);
   - the GitHub owner of its repository. Offer the user config's `GITHUB_OWNER` (`~/.config/project-standard/config.mk`,
     the default owner), the organizations `gh api user/orgs --jq '.[].login'` lists, and the personal account
     `gh api user --jq .login`. The owner decides the secrets repo: `<owner>/secrets`, checked out at `~/.secrets-<owner>` for
     every owner (`reference/standard.md` 5.1);
   - the parts, each as a name and a kind. Offer the kinds grouped:
     firmware `zephyr`, `espidf`, `pio`, `arm-gcc`, `circuitpython`, `silabs`; hardware `hardware` (KiCad),
     `altium`; mechanical `mechanical` (FreeCAD); cloud `cloud-worker`, `web-pages`, `laravel-go` (Laravel Cloud); apps `app-flutter`,
     `app-tauri`, `app-electron`, `app-xcode`, `app-android`; services `docker`, `go`, `python`; a JavaScript package or front end
     that another part serves `js`. Each part's folder is its kind's folder
     (`firmware/`, `hardware/`, `mechanical/`, `cloud/`, `web/`, `app/`), or, when the project has several parts of that kind,
     `<kind folder>/<part>/` for each, several firmware parts named for their chips (`firmware/nrf9151/`, `firmware/stm32f042/`): `reference/standard.md` section 1. For firmware ask the board (and the MCU family when it
     is not obvious from the board; a SiWx917 is `silabs` on the Simplicity SDK, or `zephyr` with `<part>_ZEPHYR` on
     upstream Zephyr). For a KiCad board ask whether it uses the shared KiCad library or its own (`<part>_LIBRARY :=
     local`). An Altium board takes its parts from the shared Altium library, a git submodule at
     `hardware/altium-library` (`ALTIUM_LIBRARY`, from `ALTIUM_LIBRARY_PROJECT`, default `<owner>/altium-library`): the
     scaffold only documents it, and `make <part>-setup` adds it. For every `cloud-worker` and `web-pages` part ask whether it has a staging
     environment (a push to main deploys it) or is production-only (only its tag deploys): never assume either.
     For every `web-pages` part ask its custom domain (production; staging is `<label>-staging.<zone>`): the site is a
     static-assets Worker on that domain, its only address (no `*.workers.dev`, no preview URLs). Use Cloudflare Pages
     only when the user asks for it (`--pages <part>`); never offer Pages as the default.
     For a `laravel-go` part ask the same staging question, and its URLs (`<part>_URL_<env>`). The user stores
     the token (`make lc-login`) and runs `make <part>-provision ENV=<env>` in a terminal: it lists what it will create, which
     costs money, and asks. Never run it for them: `reference/standard.md` 4.5, Laravel Cloud, and the part's README.
     Ask whether a cloud part sits behind Cloudflare Access (who may sign in: email domains, addresses); if so, set its
     `<part>_ACCESS_*` and `CF_TOKEN_PERMS := access`, and after the first deploy run `make <part>-access ENV=<env>`.
     When firmware talks to a cloud part, its per-environment values (server URL, ...) go in
     `<part>_ENV_DEFINES_<env>` (C defines for `make <part>-build ENV=<env>`; `reference/standard.md` 4.9).
2. Run the scaffold (no network, no git):
   ```sh
   $SKILL/scripts/scaffold.sh <dir> --project <name> --part <name>:<kind>[:<dir>] ...
   ```
   Add `--domain <part>=<host>` for each web-pages part (without it the route is a `CHANGE-ME` placeholder the audit
   reports), `--pages <part>` only for a site the user asked to put on Pages, `--port-base N` only if the user wants
   fixed ports, and `--production-only <part>` (repeatable) for a
   cloud-worker, web-pages or laravel-go part that has no staging: its CI gets no deploy-staging job (a push to main deploys
   nothing for it), and a new Worker's `wrangler.jsonc` has no `env.staging`. Every cloud-worker, web-pages and laravel-go part
   deploys production on its tag `<part>-v<version>` (`make <part>-bump`, then `make release-push`, which asks
   first), then gets a GitHub Release with the CHANGELOG notes only; a hotfix by hand is `release.yml` from the
   Actions tab with the part and confirm `production`, or `make <part>-deploy ENV=production CONFIRM=production`.
3. Fill what the scaffold left as a comment: the board settings in `make/project.mk`, and `OTA_BUCKET`
   (the project's own R2 bucket, in its Cloudflare account) when a part releases OTA. With `OTA_BUCKET` set the
   project uses Cloudflare even without a Worker or Pages part: add the `CLOUDFLARE_API_TOKEN` and
   `CLOUDFLARE_ACCOUNT_ID` rows to `secrets.schema` (the scaffold writes them itself when `make/project.mk` already
   sets an OTA bucket, as on adopt, and says so when a kept schema lacks them); `make cf-login` then asks for R2,
   and `make cf-provision ENV=production CONFIRM=production` creates the bucket. Add `OTA_PUBLIC := r2dev` first
   when apps download the images from the bucket's public r2.dev URL: `cf-provision` then turns it on and prints it.
4. The repository, before any secrets: the project's owner comes from its `origin`, and the secrets repo follows it.
   Show the commands and create the GitHub repository only after the user confirms (it is an outward action):
   ```sh
   git init -b main
   gh repo create <owner>/<name> --private --description "<one line: what the project is and its parts>"
   git remote add origin https://github.com/<owner>/<name>.git
   ```
   The description is the README's first sentence: a repository is never left without one (the audit warns). Do not
   commit yet; the first commit follows the Git rules (ask which branch; `main` here is fine only when the user picks
   it). Without a GitHub repository (the user declines), the owner and the secrets repo fall back to the user config's
   until `origin` is added; `make doctor` says so.
5. `make setup` (brew bundle, mise, SDKs, dependencies, hooks, LFS). Long: run it in the background
   and say so.
6. `make secrets-init`: creates `<name>/` in the project's secrets repo from `secrets.schema` and asks the user for
   each missing value in a hidden prompt. If the Mac is not enrolled yet, it says to run
   `make secrets-enroll` first; that and any Touch ID prompt are the user's to answer. For an owner whose secrets repo
   is not on this Mac yet it clones `<owner>/secrets`; when that repo does not exist, ask, then create it empty
   (`gh repo create <owner>/secrets --private --description "Encrypted secrets of <owner>'s projects (sops + age)"`):
   `secrets-init` then starts it with this Mac's and the other Macs' public recipients and the recovery key from
   another `~/.secrets-*` on this Mac, and pushes (`reference/standard.md` 5.2). A Mac that joins later runs `make secrets-enroll` in a
   project of that owner, then `make secrets-add-machine HOST=<mac>` there on an enrolled Mac (5.3).
7. `make doctor`, and report what it says is missing with the command that fixes each item. A `secrets.schema`
   row whose description starts with `optional:` (the app signing and store names, written only for the app kinds
   that read them) is a warning when missing, not a failure.
   CI reads the secrets repo and, with a hardware part, the KiCad library (with an altium part, the Altium library) with
   read-only deploy keys. Once the GitHub
   repository exists, tell the user to run `make ci-setup` (it prints no values): the CI age key (`make secrets-ci`), the
   deploy keys (made in `~/.ssh` when missing, added to the repositories), their repository secrets and the variables
   `SECRETS_REPO`, `KICAD_LIBRARY_REPO` and `ALTIUM_LIBRARY_REPO`. It is safe to run again. Do not run it yourself: it writes repository
   secrets. `make ci-setup-help` prints the same steps as commands to run by hand. A crate or tool that needs a system library in CI gets it from the
   repository variable `STD_APT_PACKAGES` (e.g. `libudev-dev` for hidapi). `make ci-local JOB=<job>` runs a job in Docker
   before pushing (partial: see `reference/standard.md` section 6).
8. `PLAN.md` is already in the map format with a `## <Part> {#id}` component per part and starter
   tasks; mark the scaffold task done and keep it current as work goes.
9. The scaffold wrote the documents, each with its headings and a one-line hint per section (`reference/standard.md`,
   "Documents"): `docs/README.md` (the index), `docs/architecture.md` (a Mermaid node per part: draw the links
   with the user), `docs/operations.md` with a cloud-worker, web-pages, laravel-go or docker part, `docs/references.md` (links
   to the datasheets and manuals, one line each, `- [Title (MPN) — Vendor](URL)`, under `##` headings), and per part
   `<dir>/README.md`, `<dir>/CHANGELOG.md` and the kind's docs in `docs/<part>/`. List them in the report; fill in
   what the user already said (purpose, protocol, board).
10. Report in a few lines: folder, parts, the docs created, the commands to start with (`make dev`, `make check`).

## adopt: bring an existing project onto the standard (on request, one project at a time)

Read-only until the user says yes.

1. Audit:
   ```sh
   $SKILL/scripts/audit.sh <dir>          # human; --json for parsing
   ```
2. Build the migration plan from the findings and show it:
   - **Parts**: a `name:kind[:dir]` per part, from the folders and their files (the
     `project-profile` hook output helps). Ask where the kind is unclear.
   - **Renames** to lowercase folders, parents first. macOS is case-insensitive, so each rename goes
     through a temporary name: `git mv Firmware Firmware.tmp && git mv Firmware.tmp firmware`.
     List what refers to the old paths (CI, scripts, KiCad project paths, Xcode, docs) and fix it in
     the same change.
   - **Old -> new command table** from the "targets today" list: every existing target, the standard
     command that replaces it (`make -C Firmware/Node flash` -> `make firmware-flash`), or
     "kept in make/local.mk" when it has no standard equivalent. Sub-Makefiles are removed once
     their targets are covered, except the Makefile an arm-gcc part builds through (audit leaves it alone).
   - **Owner and secrets repo**: the project's owner is its `origin`'s (`git remote get-url origin`), and its
     secrets repo `<owner>/secrets` at `~/.secrets-<owner>` (`reference/standard.md` 5.1). A pre-1.8 `~/.secrets` is
     moved by the user with the two commands of 5.4 (the secrets commands print them); never move it yourself. Name both in the plan. With no GitHub `origin`, ask the owner (as in new, step 1)
     and plan the repository the same way as new step 4 (confirm, `gh repo create`, `git remote add origin`) before
     any secret moves; a secrets repo the owner does not have yet is created empty and started by `secrets-init`.
   - **Origin not on GitHub** (the audit's `repo` error, for example a GitLab `origin`): the project moves to GitHub
     before any secrets, because its owner, secrets repo and CI follow the GitHub `origin`. Show the user the
     current remote and the steps, and run them only after the user confirms (it is an outward action):
     ```sh
     gh repo create <owner>/<name> --private --description "<one line from the README's first sentence>"
     git lfs fetch --all origin            # every LFS object of every ref, from the old host
     git remote rename origin gitlab       # the old remote stays, under its host's name
     git remote add origin https://github.com/<owner>/<name>.git
     git push origin --all && git push origin --tags
     git lfs push --all origin             # the LFS objects the push did not carry
     ```
     Then check on GitHub that the branches, tags and LFS files are there. Removing the old remote, or archiving the old
     project, is the user's decision.
   - **Altium boards** (kind `altium`): the board folder takes the standard layout (`reference/standard.md` section 1,
     4.10). `make <part>-layout` in the worktree, after the scaffold, prints the `git mv` commands and the
     `DocumentPath=` edits of the `.PrjPcb`; apply them there (the user closes Altium first; the `.PrjPcb` is text,
     the documents are LFS binaries moved as they are), then `make <part>-check` until it passes. Generated
     `outputs/` and `production/` leave the index with `git rm -r --cached`. The BOM is the OutJob's (in `outputs/`,
     1.5): a committed `bom/` folder goes, with the user's go-ahead, once the OutJob writes a BOM CSV.
   - **Secrets**: every tracked or local secret file (`.env*`, `.dev.vars`, `.prod.vars`, `secrets/`,
     `keys/`, `*.pem`, `*.p8`, `*.jks`, ...), which env and name each value moves to in
     `<project>/` of the project's secrets repo, and the `secrets.schema` lines that describe them. Never print a
     value: not in chat, not in a command line, not in a log.
   - **CI swap**: the jobs of the old `.gitlab-ci.yml` and the workflow jobs that replace them (what the scaffold
     generates: `checks.yml` and `release.yml`); a job with no template becomes a job of its own in `checks.yml`.
   - **JavaScript workspace** (one lockfile at the root, `workspaces` or `pnpm-workspace.yaml`): keep its folders and its
     lockfile. Each package that is developed, checked or released on its own is a part with its dir (`js`, `app-electron`,
     `web-pages` ...); list the others in `<part>_CI_PATHS` of the parts that use them. `make/project.mk` is read when the
     workflows are written: set `_CI_PATHS` first, then scaffold (or write the `changes` lines by hand).
   - **Laravel Cloud**: an existing application keeps its name (`<part>_CLOUD_APP`, `<part>_CLOUD_ENV_<env>`), and so do its
     cluster and bucket: `lc-wipe` and `lc-destroy` then stay refused unless they are named `<project>-<env>[-...]`. Its
     push-to-deploy goes off only when the user turns it off, after the first deploy from the workflows works. A root
     script that runs migrations goes: the deploy command runs inside the root directory.
   - **Staging**: for every `cloud-worker`, `web-pages` and `laravel-go` part, ask whether it has a staging environment or is
     production-only, even when the old setup had a preview or dev deploy: never assume either (`--production-only <part>`).
   - **Cloudflare Access**: an Access application made by hand (a `make/local.mk` target or a script) becomes the part's
     `<part>_ACCESS_*` settings and `make <part>-access ENV=<env> DRY=1`, then without `DRY` (`reference/standard.md`
     4.5); the hand-made target goes once it reports everything found.
   - **Web domain**: for every `web-pages` part, ask its custom domain (`--domain <part>=<host>`). An old Pages site
     becomes a static-assets Worker on that domain (the scaffold writes its `wrangler.jsonc` when the part has none;
     a Pages one with `pages_build_output_dir` must be replaced by hand); it stays on Pages only when the user says so
     (`--pages <part>`). The old Pages project is deleted by the user after the Worker serves the domain.
   - **Existing Cloudflare Workers** (most have production only and resource names that do not follow
     `<project>-<env>`): plan the `wrangler.jsonc` conversion below (the default for a Worker with no staging today is
     production-only; staging can be added later).
   - **Firmware with per-environment values** (a server URL or host chosen by `#ifdef`, a `-D` in a hand-written
     Makefile, CMake option or `build_flags` per env): they become `<part>_ENV_DEFINES_<env>` in `make/project.mk`
     (`reference/standard.md` 4.9), with the espidf `CMakeLists.txt` block or `CFLAGS += $(STD_ENV_CFLAGS)` in an
     arm-gcc Makefile.
   - **Documents**: where each existing doc goes in the layout (`reference/standard.md`, "Documents"), for
     example `docs/HID_PROTOCOL.md` -> `docs/firmware/protocol.md`, a board's bring-up notes ->
     `docs/hardware/bringup.md`, a part's changelog -> `<dir>/CHANGELOG.md` (Keep a Changelog headings). Content
     is kept as it is (`git mv`, then fix the links that pointed at the old path). Committed binary documents
     (PDF, DOCX, XLSX, PPTX ...; the audit's `docs` findings) leave the index with `git rm --cached` and stay in
     history; say which are generated (a release asset from now on), which are datasheets (the shared library),
     and which need a Markdown version.
   - Anything that needs the user's own decision: rotating keys that were in git (they stay in
     history), purging history, tokens to create.
3. Ask which branch the work goes into (stay on the current one, `main`, or a new branch such as
   `adopt-standard`), as the Git rules say. Never pick for the user.
4. Apply in a worktree (an agent with `isolation: "worktree"`, or `git worktree add`), never in the
   user's checkout:
   - renames; the document moves (before the scaffold, so it keeps them and adds only the missing docs);
     `scaffold.sh <worktree> --force --project ... --part ...` (managed files are written, files the project owns
     are kept, missing docs are added: a part folder that exists gets its README and CHANGELOG, never its starter
     code; an existing `.gitignore` gets the standard's missing CI and release lines appended: `.ci/`, the ci-local
     ones, each part's `release/`); merge the old README / AGENTS.md / CLAUDE.md / .gitignore content by hand (the `.gitignore`
     needs the binary documents block, and `.gitattributes` loses its `*.pdf` / `*.xlsx` LFS lines); `git rm --cached`
     the committed binary documents;
     a part's own `.gitignore` (SvelteKit's `app/.gitignore`, a KiCad folder's) goes into the root one: add the
     lines the root lacks (the scaffold's kind lines: `.svelte-kit/`, `vite.config.*.timestamp-*`,
     `hardware/production/`, ...) and delete the part's file when the root covers it. Generated files already
     tracked (the audit's `hardware` findings for `outputs/` and `production/`) leave the index with
     `git rm -r --cached <path>`;
     write `make/project.mk` and `make/local.mk`; the CI swap. Project-wide CI settings go once under the
     top-level `variables:` (`STD_APT_PACKAGES`, `KICAD_LIBRARY_REPO`), never repeated on each job.
   - LFS: once `.gitattributes` routes step / stp / wrl / fcstd to LFS, files already committed as plain
     blobs show as modified forever (`audit.sh` lists them, area `lfs`). Check that the repository accepts LFS (a push of an LFS object
     succeeds), then `git add --renormalize .` and commit it on its
     own as "Move the binaries already tracked into Git LFS". The old blobs stay in history (purging them is a
     history rewrite: the user's decision).
   - Deploy keys: the secrets repo and, with a hardware part, the KiCad library (with an altium part, the Altium
     library) need a read-only deploy key whose private half is the project's secret. Once the GitHub repository exists and the branch is pushed, the user runs
     `make ci-setup`; Claude does not create keys.
   - KiCad: before touching any `.kicad_*` file or renaming a folder that holds one, check KiCad
     does not have it open (`pgrep -x kicad`, and no `~*.lck` / `*.lck` next to the files). If it
     is open, stop and ask the user to close it. Never change footprints or net names.
   - Altium: the board's parts come from the shared Altium library, a submodule at `ALTIUM_LIBRARY` (default
     `hardware/altium-library`). The scaffold adds no submodule; with the user's go-ahead, `make <part>-setup` adds it
     (commit `.gitmodules` and the submodule on the adopt branch), and `make <part>-lib-check` lists the parts the
     board uses that the library does not have: report them, never rewrite the board's components or its own
     `library/` to fix them. A DbLib or library path the project already uses stays as it is until the user moves it
     to the submodule's `Library.DbLib` in Altium. The audit warns while the submodule is missing.
   - Existing Workers, per cloud-worker part, before the scaffold runs (it reads `wrangler.jsonc` to find
     production-only parts):
     1. Convert `wrangler.toml` to `wrangler.jsonc` (make and `cf.sh` read only jsonc or json); remove the toml.
     2. The top level becomes local: keep `name`, `main`, `compatibility_date`, flags; give the D1 / KV
        bindings placeholder ids (`"database_id": "local"`, KV `"id": "local"`); `cf-migrate` and `cf-seed`
        read the local bindings there. `make dev` runs `wrangler dev --env local`, and wrangler does not
        inherit bindings into an env, so repeat the same bindings (and the local vars) under `env.local`.
     3. Today's production config (bindings, vars, routes, custom domains, crons, Durable Objects and their
        migrations) moves under `env.production`. Set `env.production.name` to the existing Worker's name:
        without it wrangler deploys `<name>-production`, a new Worker, while the custom domains, routes and
        Durable Object data stay bound to the existing one.
     4. Keep the existing resource names and ids as they are: `cf-provision` finds D1, R2 and queues by their
        exact name and keeps a KV binding's filled-in id, so it creates nothing for them.
     5. No `env.staging` makes the part production-only (pass `--production-only <part>` to be explicit).
     6. Before the first deploy, and only with the user's go-ahead for the production unlocks:
        `make cf-login`, `make cf-backup ENV=production`, `make cf-status ENV=production`, and from the part's
        folder `pnpm exec wrangler deploy --env production --dry-run` (`npx --no-install` without pnpm-lock.yaml) under
        `make/bin/secrets.sh exec --env production --`; compare the bindings with the live Worker. The first
        real deploy is the user's `make <part>-deploy ENV=production CONFIRM=production`.
     7. `cf-wipe` and `cf-destroy` stay refused for names without the `<project>-<env>` prefix: that is
        intended for adopted resources, not something to fix by renaming. Durable Object storage is never in
        `cf-backup`.
   - Secrets: values go in through stdin so they never appear, for example
     `while IFS='=' read -r k v; do [ -n "$k" ] && printf '%s' "$v" | make secrets-set NAME="$k" ENV=staging; done < .dev.vars`
     (`secrets-set` reads stdin when it is not a TTY). Key files go to `keys/<name>.sops`, encrypted
     straight from the file with sops in the project's secrets repo (`make secrets-doctor` names it; see "Moving an existing key" in
     `reference/standard.md`). Then `git rm --cached` the files and delete the plain copies only after
     `make secrets-list` shows them.
5. Read the worktree's whole diff, run `make help`, `make doctor` and `make check` there, and
   `audit.sh` again: it should be clean, or every remaining finding explained.
6. Bring the work into the branch the user picked, remove the worktree, update `PLAN.md`, and
   give the GitHub repository a description (`gh repo create ... --description`, or `gh repo edit <owner>/<name>
   --description` for one that exists; one line from the README's first sentence). Then
   report: what changed, the command table, what still waits on the user (key rotation, history,
   the Cloudflare token: one per project, `make cf-login` opens the pre-filled dashboard form and stores it,
   `make secrets-ci`).

## update: refresh a standard project to the skill's current version

1. `audit.sh <dir>`; the `outdated` findings are what changes.
2. Ask which branch, then work in a worktree as in adopt.
3. Re-copy the managed files from `$SKILL/templates`: `Makefile`, `make/common.mk`, `make/bin/*.sh`,
   `make/kinds/<kind>.mk` (and the folder `make/kinds/<kind>/` where the kind has one) for the kinds in `PARTS`, `make/VERSION`. Never touch `make/project.mk` or
   `make/local.mk`. If a managed file was edited by hand (the diff shows project-specific lines),
   move those lines into `make/local.mk` first and say so.
4. In the workflows, set each `uses:` line to `<CI_TEMPLATES_REPO>/.github/workflows/<kind>.yml@v<n>`: the
   repository the audit names (`CI_TEMPLATES_REPO`, default `mayankgautam-me/ci-templates`, independent of
   `GITHUB_OWNER`; a line on the pre-1.7 `<owner>/ci-templates` is reported outdated) and the current version tag
   (`v` + `make/VERSION`); and add jobs for kinds that were added.
   From v1.25 to v1.26: re-copy the managed files (a new one, `make/bin/packages.sh`) and set every `uses:` line to `@v1.26`.
   Nothing else is required, and nothing changes on a Mac. On Arch, `make setup` needs a terminal to install packages: give the
   user the command it prints. A Brewfile line with another name on Arch needs a row in `packages.sh`'s table.
   From v1.24 to v1.25: re-copy the managed files and set every `uses:` line to `@v1.25`. With a zephyr part add
   `brew "wget"` to the `Brewfile`: the Zephyr SDK downloads its toolchains with it, and setup now stops without it.
   From v1.23 to v1.24: re-copy the managed files and set every `uses:` line to `@v1.24`. Nothing else is required, and nothing
   changes on a Mac. Only a project at 1.24 can open its secrets on Linux.
   From v1.22 to v1.23: re-copy the managed files (with a mechanical part also `make/kinds/mechanical/`) and set every `uses:` line
   to `@v1.23`. Only a mechanical part changes: `scaffold.sh --force` adds `docs/<part>/design.md` and `parts.md` (a doc that already
   says this, such as `enclosure.md`, is moved to that name with `git mv` first); add `uv = "0.9"` to `mise.toml` and
   `models/downloaded/` to `.gitignore`; `<part>-build` now writes to `outputs/build/`, so fix a script that reads `outputs/*.step`.
   Then offer a `share.json` (`reference/mechanical.md`). Scripts of the project's own that export STL, STEP, pictures or a PDF: write
   the `share.json` that gives the same, compare the two results page by page, and remove the scripts and their `make/local.mk`
   commands (and their `LOCAL_COMMANDS` names) only when the user agrees. A drawing script stays: `<part>_DRAW` in `make/project.mk`.
   From v1.21 to v1.22: re-copy the managed files and set every `uses:` line to `@v1.22`. Nothing else is required. New and
   optional: `<part>_RELEASED_WITH := <part>` for a js part that another part serves (then remove its release job, its `VERSION`
   and its place in the `latest` job, and move its Unreleased notes to that part's CHANGELOG), and `<part>_CI_CHECKED := yes`
   for a laravel-go part whose workflows deploy only a commit that has passed its check.
   From v1.20 to v1.21: command names change and the old ones are gone, so do it in one change: re-copy the managed files (a
   new one, `make/bin/dev.sh`), set every `uses:` line to `@v1.21`, then run `scripts/commands.sh <dir>` (the audit runs it
   too) and work until it reports nothing. It names every doc, script and workflow line that calls a command the project does
   not have, with the new name, and what to change in `make/local.mk`: an old name becomes the standard one; a command the
   kind now has goes, its extras moving to the kind's hook (`reference/tools.md`); a command that is really the project's own
   is declared in `make/project.mk` (`LOCAL_GROUPS := <first word>`, `LOCAL_COMMANDS := <name>`); a guarded line that holds
   `$(MAKE)` is split. `HISTORY_DOCS := docs/old/` keeps old write-ups out of the report. The installed app part is named
   `app`: renaming a part also renames its `<part>_*` settings in `make/project.mk` (a leftover one is ignored without a
   word), its folder in `docs/`, its jobs and tag pattern in both workflows, its component in `PLAN.md`, and any required
   check in the branch protection; ask first. Set `<part>_PLATFORMS`. Every call of `<part>-release`, by a person or a
   workflow, gets `CHANNEL=`.
   From v1.19 to v1.20: re-copy the managed files and set every `uses:` line to `@v1.20`. The firmware workflows now pass
   `ENV=production` to `<part>-github-release`. A firmware part (zephyr, espidf, pio, arm-gcc, circuitpython, silabs) makes
   its GitHub Release files from a production build only: `<part>-release-assets` and `<part>-github-release` refuse any
   other `ENV`, before they build, so from a Mac run `make <part>-github-release ENV=production FORCE=1` and
   `make <part>-release-assets ENV=production`. A flash, release or package of an existing build (`NOBUILD=1`) now also
   refuses a build whose stamp (`std-env`, first line) names another `ENV`, even with the same defines, and a build for
   another `ENV` is made again from scratch (expect one full rebuild when switching `ENV`). What a project must change: a
   target in `make/local.mk` that packages or uploads firmware release files (it calls `<part>-release-assets`,
   `<part>-github-release` or `<part>-release`, or copies a build into a Release or a bucket) passes `ENV=production`
   and builds for it, never on the default `ENV=local`; a release script or a note in the project's docs that says
   `make <part>-github-release FORCE=1` gets `ENV=production`. A project's own upload target that calls
   `std_fw_image_check` gets the `ENV` name check with no change. Then check that the part's last published image was
   not a local build: its `<build dir>/std-env` (or the CI log) says `env=production`.
   From v1.18 to v1.19: re-copy the managed files and set every `uses:` line to `@v1.19`. Nothing else is required. New for
   laravel-go: `lc-provision` also makes the queue, the scheduler, the domains and email. For what the user already made by
   hand, put its names in `make/project.mk` (`<part>_CLOUD_QUEUE_<env>`, `_SCHEDULER_`, `_DOMAINS_`, `_MAIL_FROM_`): it is found
   and left alone.
   From v1.17 to v1.18: re-copy the managed files and set every `uses:` line to `@v1.18`. Nothing else is required. New for
   laravel-go: `lc-provision`, `lc-wipe` and `lc-destroy`; name its database cluster and bucket `<project>-<env>` (or
   `<project>-<env>-...`), or the last two refuse. Never run them, or type their answers, for the user.
   From v1.16 to v1.17: re-copy the managed files (a new one, `make/bin/lc.sh`) and set every `uses:` line to `@v1.17`.
   Nothing else is required: npm and pnpm parts work as before. New and optional: the kinds `js`, `app-electron` and
   `laravel-go` (add the part, then the kind file, its jobs and its rows as for any new part: `scaffold.sh --force` writes
   what is missing, and a kept workflow needs the jobs by hand); Bun, and a workspace's lockfile at the project root (a
   `make/local.mk` workaround for either can go). `STD_NODE_SETUP` is gone: a `make/local.mk` that used it calls
   `$(call std_node_setup,<dir>)`. A project whose `local.mk` deploys to Laravel Cloud by hand: the part becomes
   `laravel-go`, and its token moves to `LARAVEL_CLOUD_TOKEN` with `make lc-login`.
   From v1.15 to v1.16: re-copy the managed files and set every `uses:` line to `@v1.16`. In `checks.yml` add the
   `all-checks` job at the end (it `needs:` every job, runs `if: always()` and fails when one failed or was cancelled; a
   project's own jobs, such as an audit job, go in its `needs:` too), and pass `SECRETS_DEPLOY_KEY` and `SOPS_AGE_KEY`
   only where they are needed: to Cloudflare kinds only on a push to main
   (`${{ github.event_name == 'push' && github.ref == 'refs/heads/main' && secrets.X || '' }}`), none to app-flutter.
   Branch protection can then require `all-checks` alone. Deploy, publish and store jobs now pull LFS files.
   From v1.14 to v1.15: re-copy the managed files and set every `uses:` line to `@v1.15`. An iOS part needs nothing else.
   New for app-xcode: `<part>-distclean`. A `<part>-distclean` of the project's own in `make/local.mk` now replaces the
   kind's recipe (make warns) and its `std_verb` line registers it twice: drop the `std_verb` line and the recipe, and
   keep extra removals as a prerequisite with another name (`<part>-distclean: <part>-clean-caches`). A `<part>_XREF`
   with `-derivedDataPath` added to it for clean goes: clean passes that option itself, and xcodebuild takes it once.
   A Mac app or command line tool: in `make/project.mk` set `<part>_PLATFORM := macos`, `<part>_PROCESS` when the
   product is not named like the scheme, and `<part>_DEV_ARGS`; then remove the project's `TARGET` / `PLATFORM`
   defaults from `make/project.mk`, and from `make/local.mk` its destinations, its own dev and logs, and what hid or
   blocked archive and release (absent without `<part>_ASC_KEY_ID`). Its own lint in a `<part>-check` prerequisite:
   `<part>_CHECK_LINT := 0` (check then runs nothing else, so the prerequisites must cover it). Its own
   `app_xcode_release_assets` stays. Homebrew tools in CI: `gh variable set STD_BREW_PACKAGES --body 'swiftlint shellcheck'`.
   From v1.11 to v1.12: re-copy the managed files and set every `uses:` line to `@v1.12`. Firmware builds now lock
   their build folder (a second run of the same folder waits, then stops), always pass the env's defines (an empty
   set clears a cached one) and record their images' sha256 (`std-env.sha256`), which flash and release check right
   before use. A project with its own OTA or upload target in `make/local.mk` (firmware uploaded to a server, a
   bucket or a fleet tool outside `make <part>-release`) must call the check in the recipe line that uploads, before
   the upload, so it ships only the image the build for that `ENV` made:
   `@$(STD_FW_SH) $(call std_fw_image_check,<part>,$(<part>_BUILD),$(<part>_BUILD)/<app>.bin) <upload ...>`
   (keep `<part>-build` a prerequisite; the check takes the lock for the rest of that line and sets `$$image_sha`;
   pio's folder is `<dir>/.pio/build/<env>`, arm-gcc's `$(<part>_OUT)`; `reference/standard.md` 4.9). Expect the
   first build of each folder to start from scratch, and rebuild before a `NOBUILD=1` release.
   From v1.10 to v1.11: re-copy the managed files and set every `uses:` line to `@v1.11`. Nothing else is required:
   `make secrets-import NAME= FILE= FORCE=1` now replaces an existing key (refused without `FORCE=1`), and
   `make secrets-list` no longer shows false `not in schema` rows.
   From v1.9 to v1.10: re-copy the managed files (a new one, `make/bin/store-ios.sh`) and set every `uses:` line to
   `@v1.10`. Nothing else is required: `make deploy` now checks and builds only the parts that deploy, kicad-cli runs
   without Homebrew's fontconfig warnings on macOS, and `make <part>-android-sdk` (app-flutter, app-android) installs
   SDK packages with the `android` CLI (sdkmanager as fallback); a project's own SDK target in `make/local.mk` can call
   it or be dropped. To upload a Flutter part to the stores on its tag (opt-in, internal track and TestFlight only):
   in `make/project.mk` set `<part>_STORE := android ios` (or one of them), `<part>_APP_ID` (the Play package name),
   `<part>_ASC_KEY_ID` and `<part>_ASC_ISSUER`, and `<part>_STORE_ARGS` (in `make/local.mk` when it uses its
   variables, such as the app's `--dart-define` flags of the production API); add `store: '<value>'` and
   `confirm: production` under `with:` of the part's job in `release.yml` (the audit says so; `scaffold.sh --force`
   writes them into a new file); keep `keys/android-upload-keystore`, `keys/play-service-account`,
   `keys/appstore-api-key` and the production values `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`,
   `ANDROID_KEY_PASSWORD` in the secrets repo, and have `android/app/build.gradle(.kts)` read `ANDROID_KEYSTORE_FILE`
   and the three values. The App Store Connect key needs the Admin role (Xcode creates the signing certificate and
   profile with it). The Mac flow is the same command: `make <part>-release TARGET=appbundle|ios CONFIRM=production`,
   so a project's own store targets in `make/local.mk` can become calls of it.
   From v1.8 to v1.9: re-copy the managed files and set every `uses:` line to `@v1.9`. A Flutter part gets
   `<part>_FLUTTER_VERSION := <x.y.z>` in `make/project.mk` (the version its `pubspec.yaml` needs; `flutter --version`)
   and `flutter_version: '<x.y.z>'` under `with:` of its jobs in `checks.yml` and `release.yml`: CI installs that
   Flutter instead of the old 3.44 image.
   From v1.7 to v1.8: re-copy the managed files and set every `uses:` line to `@v1.8`. A firmware part whose build
   should differ per env gets `<part>_ENV_DEFINES_<env>` (and, for espidf, the `CMakeLists.txt` block; for an arm-gcc
   Makefile, `CFLAGS += $(STD_ENV_CFLAGS)`), then `make <part>-build ENV=staging` to check it.
   From v1.6 to v1.7: re-copy the managed files and set every `uses:` line to `@v1.7`. A part behind Cloudflare Access
   can have it made by `make <part>-access ENV=<env>` (settings `<part>_ACCESS_*`, `CF_TOKEN_PERMS := access`; run with
   `DRY=1` first when the project made its Access by hand); `scaffold.sh --force` adds the `CF_ACCESS_CLIENT_*` rows.
   From v1.5 to v1.6: re-copy the managed files and set every `uses:` line to `@v1.6`. A cloud-worker or web-pages
   part behind Cloudflare Access whose `secrets.schema` declares `CF_ACCESS_CLIENT_ID` now passes its smoke with it.
   From v1.4 to v1.5: re-copy the managed files and set every `uses:` line to `@v1.5`. An altium part's BOM is now
   the one its OutJob writes (`<dir>/outputs/**/*BOM*.csv`, plus `.xlsx`), not `bom/<Board>_BOM.csv`: check that the
   OutJob has a CSV Bill of Materials output (`BOM` in its name) and `make <part>-build` passes after it ran, then,
   with the user's go-ahead, `git rm -r <dir>/bom` and commit. Until then check, doctor and the audit only warn.
   From v1.3 to v1.4: re-copy the managed files and set every `uses:` line to `@v1.4`. For an altium part, add
   `ALTIUM_LIBRARY_DEPLOY_KEY: ${{ secrets.ALTIUM_LIBRARY_DEPLOY_KEY }}` to its job's `secrets:` in `checks.yml`, run
   `scaffold.sh <worktree> --force` (it writes `docs/<part>/library.md` and adds `.venv/` to `.gitignore`), then, with the
   user's go-ahead, `make <part>-setup` adds the Altium library submodule (commit `.gitmodules` and it), and the user
   runs `make ci-setup` again for its deploy key and `ALTIUM_LIBRARY_REPO`.
   From v1.2 to v1.3: re-copy the managed files and set every `uses:` line to `@v1.3`. A silabs part gets the 1.3
   kind: `slc generate` without `--toolchain gcc` (it made WiseConnect's and the SDK's `toolchain_gcc` clash), and
   `POST_BUILD_EXE=<commander>` for the `.slcp`'s post-build. If the part publishes the `.rps` (an OTA bucket, or the
   release attaches it), add the two top-level lines `post_build:` and `  profile: wiseconnect_soc` to its `.slcp`
   (WiseConnect's own `.rps` step; it is not a component); ask before adding them to a project that does not publish
   one, since the build then needs Commander. 1.3 setup installs Simplicity Commander through slt
   (`commander/<part>_COMMANDER`, `1.25.0`): re-run `make <part>-setup` on each Mac (and the runners get it from their
   setup) to get it; a `<part>_SLT_INSTALL` in `make/project.mk` overrides the default, so add
   `commander/$(<part>_COMMANDER)` to it or remove it if it only repeats the old default.
   Remove a `<part>_SLC_ARGS := --toolchain gcc`, or a `POST_BUILD_EXE` in `make/local.mk`, that only worked around
   1.2. A `<dir>/tests/Makefile` (or `test/`) of a silabs part is no longer a sub-Makefile finding. Then run the audit:
   every `make` finding is a `make/project.mk` or `make/local.mk` assignment with a trailing `# comment`; list them and,
   with the user's go-ahead (both files are the project's, step 3), move each comment onto its own line above.
   From v1.1 to v1.2: re-copy the managed files, delete `make/bin/refs.sh` (a managed file 1.2 removed; `make
   refs-fetch` and `refs-check` are gone) and set every `uses:` line to `@v1.2`. Convert a `docs/references.md` table
   to links: one line per row, `- [Title (MPN) — Vendor](URL)`, under `##` headings (datasheets by category, then per
   vendor or module), keeping Title, Vendor and URL and dropping File and SHA256; remove the `references/` line (and
   its comment) from `.gitignore`, and delete a local `references/` folder only when the user says so.
   `scaffold.sh <worktree> --force` with the project's parts then adds what 1.2 needs and changes nothing else:
   `*.wrl` in `.gitattributes` with a hardware part, and with an altium part `*.PrjPcbVariants` (LFS, lockable),
   `*.PrjPcb -text` and `*.OutJob -text`. A project with no KiCad board may drop its `*.wrl` line. A `.PrjPcbVariants`
   already committed as a plain blob moves to LFS with `git add --renormalize .`, as in adopt; a `.PrjPcb` or `.OutJob`
   whose line ends git changed is put back from the Windows copy Altium saved.
   A silabs part gets the 1.2 fixes with its refreshed `make/kinds/silabs.mk`: in `make/project.mk` remove a
   `<part>_SLT_INSTALL := slc-cli wiseconnect/<ver>` and a `<part>_SLC_ARGS := --overwrite-all` that worked around them
   (both are now the defaults; keep any other SLC_ARGS), and pin `<part>_GCC` only when the SDK brings another GNU Arm
   toolchain than `12.2.rel1`. A `<part>-test` target in `make/local.mk` now clashes with the kind's: move its compile
   and run lines into `<dir>/tests/Makefile` (CC and BUILD_DIR come from the kind; outputs under `$(BUILD_DIR)` so
   `make <part>-clean` removes them), then delete the local target. (1.2 said Simplicity Commander was needed to build;
   1.3 corrects it: only a `.slcp` with a `post_build` needs it.)
   From v1.0 to v1.1: re-copy the managed files (the bin folder gains `refs.sh`, removed again in 1.2, and `ghcr.sh`) and set every `uses:`
   line to `@v1.1`. `scaffold.sh <worktree> --force` with the project's parts adds what 1.1 needs and changes nothing
   else (the 1.2 scaffold no longer adds `references/` to `.gitignore`): `docs/references.md`, `*.FCStd` (with a mechanical part) and Altium's LFS lines
   (with an altium part) in `.gitattributes`, and the missing docs of the new kinds. Add `library: local` by hand to the
   jobs of a hardware part that sets `<part>_LIBRARY := local` (an existing workflow is kept). A FreeCAD model already
   committed under `*.FCStd` was routed to LFS only on a Mac: `git add --renormalize .` after the new line, as in adopt.
   A docker part's images now go to `ghcr.io/<owner>` of the project's owner unless `make/project.mk` sets
   `DOCKER_REGISTRY`: say so when the old value came from the user config of another owner.
   From v6 to v7: add the documents (`scaffold.sh <worktree> --force` with the project's parts writes only the
   missing ones; move existing docs into the layout first, as in adopt), add the binary documents block to
   `.gitignore`, drop `*.pdf` and `*.xlsx` from `.gitattributes`, `git rm --cached` committed binary documents,
   and give the part components in `PLAN.md` their `docs/<part>/**` glob (the root component: `docs/*.md,
   docs/decisions/**, docs/images/**` instead of `docs/**`).
   From v7 to v8: nothing to rewrite for a v7 pipeline: its `<part>-gitlab-release` names of app-tauri, app-flutter, app-xcode and
   app-android still extend the hidden aliases the v8 templates keep. Update `ref:` to `v8` and the managed files as above. For
   the app parts, add the platform jobs with `scaffold.sh <worktree> --force` (it writes only the missing jobs), or copy the
   `<part>-gitlab-release-linux-amd64` / `-linux-arm64` (and `-windows` for Tauri) jobs by hand; then the Mac publishes macos,
   ios and android with `make <part>-gitlab-release FORCE=1 PLATFORM=...`. `audit.sh` reports a job that extends a name the
   templates removed as an error: fix that name first.
   From v8 to v9 (GitLab -> GitHub): `.gitlab-ci.yml` is replaced by `.github/workflows/checks.yml` and `release.yml`.
   `scaffold.sh <worktree> --force` writes the two workflows when they are missing; an existing one is kept, so move an
   old one aside first to regenerate it. Then the user runs, not Claude: `make ci-setup` (the CI age key, the deploy keys, and the
   repository variables `SECRETS_REPO`, `KICAD_LIBRARY_REPO` and, with an altium part, `ALTIUM_LIBRARY_REPO`); other variables with `gh variable set` (`STD_APT_PACKAGES` when needed, `MACOS_CI=true` only when macOS jobs should
   run); only for a private `CI_TEMPLATES_REPO`, access from the project's repositories on it (Settings > Actions >
   General > Access; the public default needs none); and, once the
   workflows are committed, `git rm .gitlab-ci.yml`. After that a tag runs `release.yml` and the GitHub Release. Old
   GitLab Releases and package registry files stay where they are. The `<part>-gitlab-release` alias is gone: rename it to `<part>-github-release` in every script and CI file.
   Releases (also v6 to v7): in `.gitlab-ci.yml` add a `<part>-gitlab-release` job per part (extends
   `.<kind>-gitlab-release`, `rules: [{ if: '$CI_COMMIT_TAG =~ /^<part>-v/' }]`), give every existing tag job of
   the part the same rule (`when: manual` kept on the publishing jobs), rename a hardware part's
   `<part>-release` job to `<part>-gitlab-release` and drop a docker part's `<part>-release` job (its GitLab
   Release job pushes the image); add `<dir>/release/` per part to `.gitignore`. A part with no version source yet
   gets its first with `make <part>-bump VERSION=x.y.z` when it is released.
   From v13 to v14: `docs/decisions/` is no longer part of the standard. An existing one can stay as the project's own
   docs (keep its line in `docs/README.md` and its glob in `PLAN.md`) or be removed; nothing else changes.
   From v15 to v16: `.github/workflows/ci.yml` is now `checks.yml` (the push and pull-request checks). Rename it with
     `git mv .github/workflows/ci.yml .github/workflows/checks.yml` and set its `name:` to `checks` (and its concurrency group to
     `checks-${{ github.ref }}`); `release.yml` keeps its name. `scaffold.sh --force` never writes a second one next to `ci.yml`.
5. `make help`, `make doctor`, `make check`, `audit.sh`; read the diff; bring it in; report.

## audit: read-only report

Run `audit.sh <dir>` and report the findings grouped by area with their fixes, plus the targets list
for an unstandard project. Change nothing. Exit code 0 means standard and current.

## teardown and prune: undo setup, reclaim space

`make teardown` is the opposite of `make setup` for one project, `make prune` is the machine-wide sweep (details:
`reference/standard.md` 4.1). Both only **list** what they would remove, with sizes and a total. They remove with
`CONFIRM=teardown` / `CONFIRM=prune`, which only the user adds, after reading the list: show the list, ask, never type
the `CONFIRM`. What goes: the project's build and dependency folders and usage record, and shared mise versions, SDKs under
`~/.toolchains` and rustup targets that the standard installed (its ledger) and no other standard project records.
Homebrew packages are never removed; the reminder lists the Brewfile's. A tool version the user installed themselves is never
in the ledger. A project that is not on the standard has no record, so it could lose a version the standard installed:
mention that when the list holds one. `make setup` puts back what a teardown removed.

## Using a standard project

- Always use the make commands, from the project root. `make help` lists them by stage and by
  part; `make <part>-<verb>` addresses one part; `PART=<name>` restricts a root verb.
- `ENV` is `local` (default), `staging` or `production`. Anything that touches production (deploys,
  promote, and every app `<part>-release` to TestFlight, Play or the OTA bucket), and every destroy,
  wipe or reset, refuses to run unless `CONFIRM=<env>` is on the command line; app releases need
  `CONFIRM=production`. Chip erase and recover need `CONFIRM=erase`, eFuse burns `CONFIRM=fuse`.
  Claude asks the user before such a command and never adds `CONFIRM` on its own.
- Secrets are never written into the project: values reach a command through its environment only.
  New secret: a line in `secrets.schema`, then `make secrets-set NAME= ENV=` (the user types it).
  Staging and production secrets need Touch ID, or on Linux the passphrase of the computer's key, typed by the user in a
  terminal (a command you run has none: give it to them); local ones need neither.
- Project-only targets go in `make/local.mk` with a `## ` description; managed files are changed
  only through update.
- Docs are Markdown in git (`docs/README.md` indexes them): a line under `## [Unreleased]` in the part's
  `CHANGELOG.md` for each user-visible change, `docs/<part>/` updated with the interfaces it describes. Never commit
  a PDF, Word, Excel or PowerPoint file.
- `make help` lists only what the parts use; `make help ALL=1` lists every command.
- Releasing a part (since v7, `reference/standard.md` 4.12): its changes under `## [Unreleased]` in its `CHANGELOG.md`, then
  `make <part>-bump LEVEL=patch|minor|major` (or `VERSION=x.y.z`): the kind's version file, the CHANGELOG moved under the
  version, a commit `<part>: release <version>` and the tag `<part>-v<version>`; nothing pushed. A board (hardware,
  altium, mechanical) bumps with no `LEVEL` to its next revision, a number (`2` -> `3`) or, since 1.14, a letter
  (`VERSION=B` sets one, then `B` -> `C`, `Z` -> `AA`; tag `hardware-vB`). The user pushes the branch
  and the tags with `make release-push` (ask first): the branch, then each new release tag in its own push, because GitHub
  starts no workflow for the tags of a push that carries more than three. GitHub marks only one Release of the repository
  Latest: since v20 that is the Release `latest`, which holds the newest files of every part under names without the
  version (`release.yml`'s `latest` job runs `make <part>-release-latest`; `reference/standard.md` 4.12), and
  `make latest` lists each part's newest Release. The tag starts `release.yml`, whose release
  job runs `<part>-github-release`: the release files (`<part>-release-assets`, into `<dir>/release/<version>/` with
  `SHA256SUMS`) are attached to the GitHub Release `<part> <version>` with the CHANGELOG notes. Publishing to the OTA
  bucket, a store or production stays a manual `confirm` run of `release.yml` (`confirm` = `production`). From a Mac,
  `make <part>-github-release FORCE=1` (gh) makes a Release; a firmware part's needs `ENV=production` too (1.20: its
  release files are a production build only, `ENV=local` and `ENV=staging` are refused). Since v8 an app part's release is per platform: the Linux and
  Windows jobs of the tag add their files, and the Mac adds macos, ios and android with `PLATFORM=<x> FORCE=1`
  (`reference/standard.md` 4.12). Each platform writes its own `SHA256SUMS-<platform>`, and a Release created twice at once
  is updated, not refused.
- `OTA_BUCKET` lives in `make/project.mk` (since v6), not in the user config: update mode moves a value from
  `~/.config/project-standard/config.mk` into the project that uses it (config.mk's value is ignored, with a
  warning).
- Never run `wrangler login`. A project has one Cloudflare API token for all its environments:
  `make cf-login` (no `ENV`) opens the dashboard's token form pre-filled with the project name and the
  permissions its `wrangler.jsonc` files and its OTA bucket need and prints the zones to pick in it ("Specific zone"), verifies
  the pasted token (an account-owned token too, its account looked up when none is given), stores it for staging and production (never
  `common`), `make cf-logout` removes both, `make cf-whoami` shows it and says when the two copies differ.
  Token permissions: `reference/standard.md` section 7.
- `cf-*` commands provision, check and back up D1, KV, R2 and Queues (dead-letter queues included) only;
  Durable Objects and other bindings go to wrangler on deploy, and Durable Object storage is not backed up.
