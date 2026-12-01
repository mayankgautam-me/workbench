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


def confirm(message):
    return sys.stdin.isatty() and input(message + " [y/N] ").strip().lower() in ("y", "yes")


def authenticated():
    return subprocess.run(["gh", "auth", "status", "--hostname", "github.com"],
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0


def auth(check=False):
    if not authenticated():
        if check or not confirm("Sign in to GitHub in your browser?"):
            raise ValueError("GitHub authentication required")
        run("gh", "auth", "login", "--hostname", "github.com", "--git-protocol", "https", "--web")
    helpers = subprocess.run(["git", "config", "--global", "--get-all", "credential.https://github.com.helper"],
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


def clones(check=False):
    saved = json.loads(STATE.read_text()) if STATE.exists() else {}
    if check and not saved:
        print("note: repository cloning not configured")
        return
    if not check and not sys.stdin.isatty():
        print("note: repository cloning skipped (interactive terminal required)")
        return
    login, repos = inventory()
    if check:
        if saved["login"].lower() != login.lower():
            raise ValueError("GitHub account differs from saved clone setup")
        root = Path(saved["root"])
    else:
        default = saved.get("root", str(HOME / "Projects"))
        root = Path(input(f"Repository root [{default}]: ").strip() or default).expanduser().resolve()
        for folder in sorted({r[2] for r in repos}):
            print(f"  {folder}: {sum(r[2] == folder for r in repos)} repositories")
        if not confirm(f"Clone missing repositories into {root}?"):
            print("Repository cloning skipped")
            return
        STATE.parent.mkdir(parents=True, exist_ok=True)
        os.umask(0o077)
        STATE.write_text(json.dumps({"root": str(root), "login": login}) + "\n")
    failures = 0
    for owner, name, folder in repos:
        dest = root / folder / name
        if (root / folder).is_symlink() or root.is_symlink():
            failures += 1
            print(f"  conflict: {folder} is a symlink")
            continue
        if matches(dest, owner, name):
            continue
        if check or dest.exists() or dest.is_symlink():
            print(f"  missing or conflicting checkout: {folder}/{name}")
            failures += 1
            continue
        try:
            dest.parent.mkdir(parents=True, exist_ok=True)
            run("git", "clone", "--", f"https://github.com/{owner}/{name}.git", str(dest))
            if owner.lower() in ALIASES:
                email = output("git", "config", "--file", str(CONFIG / folder.lower()), "user.email")
                run("git", "-C", str(dest), "config", "--local", "user.email", email)
        except (OSError, subprocess.CalledProcessError):
            failures += 1
    print(f"Repository setup: {len(repos) - failures}/{len(repos)} available")
    if failures:
        raise ValueError("Some checkouts need attention")


if __name__ == "__main__":
    try:
        {"auth": auth, "auth-check": lambda: auth(True), "clone": clones,
         "clone-check": lambda: clones(True)}[sys.argv[1]]()
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as exc:
        print(f"GitHub setup: {exc}", file=sys.stderr)
        sys.exit(1)
