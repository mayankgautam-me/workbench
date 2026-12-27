#!/usr/bin/env python3
"""Interactive GitHub setup; never pull or overwrite existing repositories."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys

HOME = Path.home()
STATE = HOME / ".local/state/workbench/github-clones.json"
CONFIG = Path(__file__).resolve().parents[2] / "home/.config/git"
ALIASES = {"fabrolabs-innovations": "Fabrolabs", "i2sage-technologies": "I2Sage"}


def run(*args, **kwargs):
    return subprocess.run(args, check=True, text=True, **kwargs)


def output(*args):
    return run(*args, stdout=subprocess.PIPE).stdout.strip()


# `bootstrap.sh all` asks its questions at the start and sets these.
GUIDED = os.environ.get("WORKBENCH_GUIDED") == "1"
CLONE_ROOT = os.environ.get("WORKBENCH_CLONE_ROOT") if GUIDED else None


def confirm(message):
    if GUIDED:
        return True
    return sys.stdin.isatty() and input(message + " [y/N] ").strip().lower() in ("y", "yes")


def authenticated():
    return subprocess.run(["gh", "auth", "status", "--hostname", "github.com"],
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0


def auth(check=False):
    if not authenticated():
        if check or not confirm("Sign in to GitHub in your browser?"):
            raise ValueError("GitHub authentication required")
        run("gh", "auth", "login", "--hostname", "github.com", "--git-protocol", "https", "--web")
    helpers = subprocess.run(["git", "config", "--global", "--includes", "--get-all", "credential.https://github.com.helper"],
                             capture_output=True, text=True).stdout
    if "gh auth git-credential" not in helpers:
        if check:
            raise ValueError("GitHub credential helper missing")
        run("gh", "auth", "setup-git", "--hostname", "github.com")
    print("GitHub authentication and Git credential helper: OK")


def segment(value):
    if not re.fullmatch(r"[A-Za-z0-9_.-]+", value) or value in (".", ".."):
        raise ValueError("Invalid repository path segment")
    return value


def inventory():
    login = segment(output("gh", "api", "user", "--jq", ".login"))
    pages = json.loads(output("gh", "api", "--paginate", "--slurp",
                              "user/repos?affiliation=owner,collaborator,organization_member&visibility=all&per_page=100"))
    repos = set()
    folders = {}
    for page in pages:
        for item in page:
            owner, name = map(segment, (item["owner"]["login"], item["name"]))
            if name.lower() == "secrets" or (owner.lower() == login.lower() and name.lower() == "workbench"):
                continue
            folder = "Personal" if owner.lower() == login.lower() else ALIASES.get(owner.lower(), owner)
            previous = folders.setdefault(folder.casefold(), owner.lower())
            if previous != owner.lower():
                raise ValueError("Owner folder collision")
            repos.add((owner, name, folder))
    return login, sorted(repos)


def matches(dest, owner, name):
    if dest.is_symlink() or not (dest / ".git").exists():
        return False
    result = subprocess.run(["git", "-C", str(dest), "remote", "get-url", "origin"],
                            capture_output=True, text=True)
    remote = result.stdout.strip().removesuffix(".git").lower()
    return result.returncode == 0 and remote in {
        f"https://github.com/{owner}/{name}".lower(), f"git@github.com:{owner}/{name}".lower(),
        f"ssh://git@github.com/{owner}/{name}".lower()}



def checkout_ready(dest, owner, name, require_clean=False):
    """Check existing Git metadata without fetching, resetting or changing files."""
    if not matches(dest, owner, name):
        return False
    try:
        if output("git", "-C", str(dest), "rev-parse", "--is-inside-work-tree") != "true":
            return False
        if require_clean:
            # A failed clone may leave a valid origin but an incomplete checkout.
            # Only reconcile a command error when HEAD exists and tracked files are intact.
            output("git", "-C", str(dest), "rev-parse", "--verify", "HEAD")
            return not output("git", "--no-optional-locks", "-C", str(dest), "status", "--porcelain", "--untracked-files=no")
        return True
    except (OSError, subprocess.CalledProcessError):
        return False


def expected_email(owner, folder):
    if owner.lower() in ALIASES:
        return output("git", "config", "--file", str(CONFIG / folder.lower()), "user.email")
    return None


def email_matches(dest, email):
    if email is None:
        return True
    try:
        return output("git", "-C", str(dest), "config", "user.email") == email
    except (OSError, subprocess.CalledProcessError):
        return False

def clones(check=False):
    saved = json.loads(STATE.read_text()) if STATE.exists() else {}
    if check and not saved:
        print("note: repository cloning not configured")
        return
    if not check and not CLONE_ROOT and not sys.stdin.isatty():
        print("note: repository cloning skipped (interactive terminal required)")
        return
    login, repos = inventory()
    if check:
        if saved["login"].lower() != login.lower():
            raise ValueError("GitHub account differs from saved clone setup")
        root = Path(saved["root"])
    else:
        default = saved.get("root", str(HOME / "Projects"))
        chosen = CLONE_ROOT or input(f"Repository root [{default}]: ").strip() or default
        root = Path(chosen).expanduser().resolve()
        for folder in sorted({r[2] for r in repos}):
            print(f"  {folder}: {sum(r[2] == folder for r in repos)} repositories")
        if not confirm(f"Clone missing repositories into {root}?"):
            print("Repository cloning skipped")
            return
        STATE.parent.mkdir(parents=True, exist_ok=True)
        os.umask(0o077)
    # Preserve failed-clone markers for this root and account, so a later check
    # cannot mistake an incomplete Git directory for a successful clone.
    incomplete = set(saved.get("incomplete", [])) if (
        saved.get("root") == str(root) and saved.get("login", "").lower() == login.lower()
    ) else set()

    def save():
        if not check:
            state = {"root": str(root), "login": login}
            if incomplete:
                state["incomplete"] = sorted(incomplete)
            STATE.write_text(json.dumps(state) + "\n")

    save()
    failures = 0
    for owner, name, folder in repos:
        dest = root / folder / name
        label = f"{folder}/{name}"
        if (root / folder).is_symlink() or root.is_symlink():
            failures += 1
            print(f"  conflict: {folder} is a symlink")
            continue
        try:
            email = expected_email(owner, folder)
        except (OSError, subprocess.CalledProcessError) as exc:
            print(f"  {label}: could not read organization Git identity: {exc}", file=sys.stderr)
            failures += 1
            continue
        if checkout_ready(dest, owner, name, require_clean=label in incomplete):
            incomplete.discard(label)
            if not email_matches(dest, email):
                print(f"  {label}: Git email differs from the configured organization identity (existing checkout kept)")
                failures += 1
            continue
        if check or dest.exists() or dest.is_symlink():
            if label in incomplete:
                print(f"  {label}: previous clone failed; inspect the existing checkout, no files changed")
            else:
                print(f"  missing or conflicting checkout: {label}")
            failures += 1
            continue
        try:
            dest.parent.mkdir(parents=True, exist_ok=True)
            run("git", "clone", "--", f"https://github.com/{owner}/{name}.git", str(dest))
        except (OSError, subprocess.CalledProcessError) as exc:
            print(f"  {label}: clone command failed: {exc}", file=sys.stderr)
            if not checkout_ready(dest, owner, name, require_clean=True):
                incomplete.add(label)
                save()
                failures += 1
                continue
            print(f"  {label}: checkout verified despite clone command error")
        try:
            if email and not email_matches(dest, email):
                run("git", "-C", str(dest), "config", "--local", "user.email", email)
        except (OSError, subprocess.CalledProcessError) as exc:
            print(f"  {label}: Git identity configuration failed: {exc}", file=sys.stderr)
        if not checkout_ready(dest, owner, name) or not email_matches(dest, email):
            print(f"  {label}: checkout or Git identity verification failed")
            failures += 1
    save()
    print(f"Repository setup: {len(repos) - failures}/{len(repos)} available")
    if failures:
        raise ValueError("Some checkouts need attention; see the repository-specific messages above")


if __name__ == "__main__":
    try:
        {"auth": auth, "auth-check": lambda: auth(True), "clone": clones,
         "clone-check": lambda: clones(True)}[sys.argv[1]]()
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as exc:
        print(f"GitHub setup: {exc}", file=sys.stderr)
        sys.exit(1)
