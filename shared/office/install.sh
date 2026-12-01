#!/bin/zsh
# Install only the pinned local office libraries, isolated from project runtimes.
set -euo pipefail
here="${0:A:h}"
venv="$HOME/.local/share/workbench/office-venv"
mode="${1:-apply}"
if [[ $mode == --check ]]; then
  [[ -x "$venv/bin/python" ]] || { print -u2 "Office environment missing"; exit 1; }
  "$venv/bin/python" "$here/office.py" check
  exit $?
fi
[[ $mode == apply ]] || { print -u2 "usage: install.sh [--check]"; exit 2; }
if [[ ! -x "$venv/bin/python" ]]; then
  python3 -m venv "$venv"
fi
if ! "$venv/bin/python" "$here/office.py" check >/dev/null 2>&1; then
  "$venv/bin/python" -m pip install --require-virtualenv --disable-pip-version-check -r "$here/requirements.lock"
fi
"$venv/bin/python" -m pip check
"$venv/bin/python" "$here/office.py" check
