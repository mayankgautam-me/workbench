#!/usr/bin/env bash
# project-standard v1.21 (managed: refresh with the project-standard skill, put project changes in make/local.mk)
#
# dev.sh: run the dev command of several parts at the same time (root make dev, since 1.21).
#
#   dev.sh TARGET...      each TARGET is a make target; $MAKE (or make) runs it
#
# Every line a part prints starts with its name. Ctrl-C stops all of them. A part that fails stops the others, and its
# status is the exit status; one that ends well (a stack started in the background) leaves the rest running.
# Each part runs in a process group of its own (set -m), so stopping one stops the servers it started. Their input is
# /dev/null: a dev command that needs the keyboard is run alone (make <part>-dev).
set -uo pipefail

[ "$#" -gt 0 ] || { echo "dev.sh: no target given" >&2; exit 2; }
make_cmd=${MAKE:-make}
color=0
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then color=1; fi
width=0
for t in "$@"; do
  n=${t%-dev}
  if [ "${#n}" -gt "$width" ]; then width=${#n}; fi
done

# label NAME COLOR   prefix every line of stdin
label() {
  local line
  while IFS= read -r line || [ -n "$line" ]; do
    if [ "$color" = 1 ]; then
      printf '\033[38;2;%sm%-*s\033[0m  %s\n' "$2" "$width" "$1" "$line"
    else
      printf '%-*s  %s\n' "$width" "$1" "$line"
    fi
  done
}

colors=("122;162;247" "158;206;106" "224;175;104" "187;154;247" "125;207;255" "247;118;142")
pids=()
names=()

stop_all() {
  local p n alive
  trap '' INT TERM HUP
  for p in ${pids[@]+"${pids[@]}"}; do kill -TERM -- "-$p" 2>/dev/null; done
  n=0
  while [ "$n" -lt 20 ]; do
    alive=0
    for p in ${pids[@]+"${pids[@]}"}; do
      if kill -0 -- "-$p" 2>/dev/null; then alive=1; fi
    done
    [ "$alive" = 1 ] || return 0
    sleep 0.25
    n=$((n + 1))
  done
  for p in ${pids[@]+"${pids[@]}"}; do kill -KILL -- "-$p" 2>/dev/null; done
}
trap 'stop_all; exit 130' INT
trap 'stop_all; exit 143' TERM HUP

set -m
i=0
for t in "$@"; do
  n=${t%-dev}
  (
    set +m
    trap - INT TERM HUP
    "$make_cmd" --no-print-directory "$t" </dev/null 2>&1 | label "$n" "${colors[$((i % ${#colors[@]}))]}"
  ) &
  pids+=("$!")
  names+=("$n")
  i=$((i + 1))
done

while :; do
  left=0
  for i in "${!pids[@]}"; do
    [ -n "${names[$i]}" ] || continue
    p=${pids[$i]}
    if kill -0 "$p" 2>/dev/null; then
      left=$((left + 1))
      continue
    fi
    wait "$p"
    s=$?
    if [ "$s" -ne 0 ]; then
      echo "dev: ${names[$i]} stopped with status $s, stopping the others" >&2
      stop_all
      exit "$s"
    fi
    echo "dev: ${names[$i]} finished" >&2
    names[i]=''
  done
  [ "$left" -gt 0 ] || exit 0
  sleep 0.3
done
