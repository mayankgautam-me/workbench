#!/usr/bin/env bash
# commands.sh: find what a standard project still calls by an old or unknown make command name. Read-only.
#
#   commands.sh <dir> [--records]
#
# 1. In the tracked docs, scripts, workflows and make files: every `make <name>` the project does not have. The real
#    names come from make itself, the new name from reference/commands.tsv. In Markdown only code is read; in other files
#    a name counts at the start of a command, or anywhere when it begins with a part's name. CHANGELOG.md and PLAN.md are
#    history, not instructions: they are skipped, and so is what make/project.mk lists in HISTORY_DOCS := <file or folder/> ...
# 2. In make/local.mk: a target that has a standard name (in the table, under its old name), a target with a `## `
#    description that make/project.mk does not declare as the project's own (LOCAL_GROUPS := <first word> ...,
#    LOCAL_COMMANDS := <name> ...), and a recipe line that holds both $(MAKE) and a guarded action: make -n runs it.
#
# --records prints severity, path, message and fix, one finding per line, separated by US (octal 037), for audit.sh.
# Exit 0 when there is nothing to report, 1 when there is, 2 on bad usage or when make cannot read the project.
set -euo pipefail

SKILL_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
readonly SKILL_DIR
readonly TABLE="$SKILL_DIR/reference/commands.tsv"
readonly US=$'\037'

DIR=''
RECORDS=0
for a in "$@"; do
  case $a in
    --records) RECORDS=1 ;;
    -*) DIR='' && break ;;
    *) DIR=$a ;;
  esac
done
[[ -n $DIR && -d $DIR ]] || {
  echo "usage: commands.sh <dir> [--records]" >&2
  exit 2
}
[[ -f "$DIR/make/common.mk" && -f "$DIR/make/project.mk" ]] || {
  echo "commands.sh: $DIR is not a standard project (no make/common.mk)" >&2
  exit 2
}
[[ -f $TABLE ]] || {
  echo "commands.sh: $TABLE is missing" >&2
  exit 2
}
DIR=$(cd "$DIR" && pwd)

WORK=$(mktemp -d "${TMPDIR:-/tmp}/commands.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

# The database make builds from the project's files. The goal does not exist on purpose: with a real one, make would run
# the recipe lines that hold $(MAKE), even with -q.
# shellcheck disable=SC2016  # make reads these, not the shell
printf 'std-print-%%:\n\t@:\n$(info STD_PARTS=$(PARTS))$(info STD_LOCAL_GROUPS=$(LOCAL_GROUPS))$(info STD_LOCAL_COMMANDS=$(LOCAL_COMMANDS))$(info STD_HISTORY=$(HISTORY_DOCS))\n' >"$WORK/print.mk"
(
  cd "$DIR"
  unset MAKEFLAGS MFLAGS MAKELEVEL PART ENV CONFIRM
  LC_ALL=C make -pRrq -f Makefile -f "$WORK/print.mk" std-no-such-goal >"$WORK/db" 2>"$WORK/err"
) || true
grep -q '^STD_PARTS=' "$WORK/db" || {
  echo "commands.sh: make cannot read $DIR: $(head -3 "$WORK/err" | tr '\n' ' ')" >&2
  exit 2
}
awk '
  /^# Not a target/ { skip = 1; next }
  /^[A-Za-z0-9_][A-Za-z0-9_.%-]*::?([ \t]|$)/ {
    if (!skip) { n = $0; sub(/:.*/, "", n); print n }
  }
  /^\.PHONY:/ { for (i = 2; i <= NF; i++) print $i }
  { skip = 0 }
' "$WORK/db" | sort -u >"$WORK/targets"
sed -n 's/^STD_PARTS=//p' "$WORK/db" | head -1 | tr ' ' '\n' | awk -F: 'NF > 1 { print $1, $2 }' >"$WORK/parts"
{
  sed -n 's/^STD_LOCAL_GROUPS=//p' "$WORK/db" | head -1 | tr ' ' '\n' | sed '/^$/d;s/^/group /'
  sed -n 's/^STD_LOCAL_COMMANDS=//p' "$WORK/db" | head -1 | tr ' ' '\n' | sed '/^$/d;s/^/name /'
} >"$WORK/declared"

# The table with its groups and platforms written out: "new <name> <kind>" and "old <old name> <kind> <new name>".
awk -F'|' '
  /^#/ || NF < 2 { next }
  /^@/ { group[$1] = $2; next }
  {
    kinds = ""
    n = split($2, k, " ")
    for (i = 1; i <= n; i++) kinds = kinds " " ((k[i] in group) ? group[k[i]] : k[i])
    np = 1
    pf[1] = ""
    if (index($1, "<platform>")) np = split("macos ios android linux windows", pf, " ")
    nk = split(kinds, kk, " ")
    for (p = 1; p <= np; p++) {
      name = $1
      gsub(/<platform>/, pf[p], name)
      old = $4
      gsub(/<platform>/, pf[p], old)
      no = (old == "-") ? 0 : split(old, o, " ")
      for (i = 1; i <= nk; i++) {
        print "new", name, kk[i]
        for (j = 1; j <= no; j++) print "old", o[j], kk[i], name
      }
    }
  }
' "$TABLE" >"$WORK/table"

# The files to read.
(
  cd "$DIR"
  if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    git ls-files
  else
    find . -type f -not -path '*/node_modules/*' -not -path '*/.git/*' -not -path '*/build/*' | sed 's|^\./||'
  fi
) | awk -v history="$(sed -n 's/^STD_HISTORY=//p' "$WORK/db" | head -1)" '
  BEGIN { nh = split(history, h, " ") }
  { for (i = 1; i <= nh; i++) if ($0 == h[i] || (h[i] ~ /\/$/ && index($0, h[i]) == 1)) next }
  /(^|\/)(CHANGELOG|PLAN)\.md$/ || /(^|\/)(node_modules|vendor|third_party)\// { next }
  # the managed files are the standard itself, and make/bin only holds managed files
  $0 == "Makefile" || $0 == "make/common.mk" || /^make\/(kinds|bin)\// { next }
  /\.(md|sh|bash|zsh|mk|yml|yaml|js|mjs|cjs|ts|py|rb|ps1)$/ || /(^|\/)(Makefile|package\.json|Brewfile|Dockerfile)$/ { print }
' >"$WORK/files"

: >"$WORK/found"
cat >"$WORK/scan.awk" <<'AWK'
function load(   l, a, n) {
  while ((getline l < (work "/targets")) > 0) {
    if (index(l, "%")) { n = l; gsub(/\./, "\\.", n); sub(/%/, ".+", n); pattern[++np] = "^" n "$" }
    else target[l] = 1
  }
  while ((getline l < (work "/parts")) > 0) { split(l, a, " "); part[++nparts] = a[1]; kind[a[1]] = a[2] }
  while ((getline l < (work "/table")) > 0) {
    split(l, a, " ")
    if (a[1] == "new") isnew[a[2]] = 1
    else { isold[a[2]] = 1; map[a[2], a[3]] = a[4]; map[a[2], "*any"] = a[4] }
  }
}
function exists(n,   i) {
  if (n in target) return 1
  for (i = 1; i <= np; i++) if (n ~ pattern[i]) return 1
  return 0
}
# the part whose name begins n (the longest), or ""
function part_of(n,   i, best) {
  best = ""
  for (i = 1; i <= nparts; i++)
    if (index(n, part[i] "-") == 1 && length(part[i]) > length(best)) best = part[i]
  return best
}
function newname(verb, k) {
  if ((verb, k) in map) return map[verb, k]
  if ((verb, "*") in map) return map[verb, "*"]
  return ""
}
# what to use instead of n, or ""
function suggest(n,   p, v, w, i, out, c, rest) {
  p = part_of(n)
  if (p != "") {
    v = substr(n, length(p) + 2)
    w = newname(v, kind[p])
    if (w != "" && exists(p "-" w)) return "make " p "-" w
    return ""
  }
  for (i = 1; i <= nparts; i++) {
    w = newname(n, kind[part[i]])
    if (w != "" && exists(part[i] "-" w) && c < 3) { out = out (c ? " or " : "") "make " part[i] "-" w; c++ }
  }
  if (c) return out
  # a part that was renamed: the same command, or its new name, in another part
  rest = n
  while (index(rest, "-")) {
    sub(/^[^-]*-/, "", rest)
    for (i = 1; i <= nparts; i++) {
      w = newname(rest, kind[part[i]])
      if (!exists(part[i] "-" rest)) { if (w == "" || !exists(part[i] "-" w)) continue } else w = rest
      if (c < 3) { out = out (c ? " or " : "") "make " part[i] "-" w; c++ }
    }
    if (c) return out
  }
  return ""
}
function report(n, ln) {
  if (seen[FILENAME, n]++) return
  printf "%s%s%d%s%s%s%s\n", FILENAME, US, ln, US, n, US, suggest(n)
}
# words after make: options and VAR=value are passed over; the rest are targets until something else begins
function words(s, strict, ln,   a, n, i, w, stop) {
  n = split(s, a, /[ \t]+/)
  for (i = 1; i <= n; i++) {
    w = a[i]
    if (w == "") continue
    if (w == "-C" || w == "-f" || w ~ /^--directory/ || w ~ /^-C/) return
    if (w ~ /^-/ || w ~ /^[A-Za-z_][A-Za-z0-9_]*=/) continue
    stop = (w ~ /[;,.:)"'`|&]+$/)
    sub(/[;,.:)"'`|&]+$/, "", w)
    if (w !~ /^[a-z][a-z0-9_-]*[a-z0-9]$/) return
    if (!exists(w) && (strict == 0 || part_of(w) != "" || ((w in isold || index(w, "-")) && strict == 1))) report(w, ln)
    if (stop) return
  }
}
# every make call in a piece of code. start = 1: only a call at the start of a command counts in full
function calls(s, start, ln,   pre, strict) {
  while (match(s, /(^|[^A-Za-z0-9_.\/-])("?\$\(MAKE\)"?|"?\$\{?MAKE\}?"?|make)[ \t]+/)) {
    pre = substr(s, 1, RSTART)
    s = substr(s, RSTART + RLENGTH)
    if (!start) strict = 0
    else strict = (pre ~ /(^|[;&|({@"'`]|run:|then|do|else|exec|&&)[ \t]*$/ || pre ~ /^[ \t]*[-@+]*[ \t]*$/) ? 1 : 2
    words(s, strict, ln)
  }
}
BEGIN { load() }
FNR == 1 { fence = 0; md = (FILENAME ~ /\.md$/) }
md && /^[ \t>]*(```|~~~)/ { fence = !fence; next }
md && fence { line = $0; if (line ~ /^[ \t]*#/) next; sub(/[ \t]#.*/, "", line); calls(line, 0, FNR); next }
md {
  n = split($0, code, "`")
  for (c1 = 2; c1 <= n; c1 += 2) if (c1 < n || n % 2) calls(code[c1], 0, FNR)
  next
}
{
  line = $0
  comment = (line ~ /^[ \t]*(#|\/\/|\*)/)
  # the comments of project.mk are the standard's own examples
  if (comment && FILENAME == "make/project.mk") next
  if (comment) { sub(/^[ \t]*(#|\/\/|\*)+[ \t]*/, "x ", line) }
  calls(line, 1, FNR)
}
AWK
if [[ -s "$WORK/files" ]]; then
  (cd "$DIR" && tr '\n' '\0' <"$WORK/files" | xargs -0 awk -v work="$WORK" -v US="$US" -f "$WORK/scan.awk") >"$WORK/calls"
  while IFS="$US" read -r f ln name use; do
    printf 'warn%s%s%sline %s calls make %s, which this project does not have%s%s\n' "$US" "$f" "$US" "$ln" "$name" "$US" \
      "$([[ -n $use ]] && printf 'use %s' "$use" || printf 'see make help for the command that replaced it')" >>"$WORK/found"
  done <"$WORK/calls"
fi

# make/local.mk
if [[ -f "$DIR/make/local.mk" ]]; then
  cat >"$WORK/local.awk" <<'AWK'
function out(msg, fix) { printf "warn%s%s%s%s%s%s\n", US, "make/local.mk", US, msg, US, fix }
function mine(n,   g) {
  if (n in declared) return 1
  for (g in dgroup) if (n == g || index(n, g "-") == 1) return 1
  return 0
}
function check_name(n, ln, described,   p, v, w) {
  if (n in done_name || n ~ /[%$.]/) return
  done_name[n] = 1
  p = part_of(n)
  v = (p == "") ? n : substr(n, length(p) + 2)
  w = ""
  if (p != "") w = newname(v, kind[p])
  else if (!mine(n)) { w = suggest_any(n) }
  if (w != "" && !mine(n)) { out("line " ln ": " n " is an old name", "the standard name is " (p != "" ? p "-" w : w)); return }
  if (described && !(v in isnew) && !mine(n)) undeclared = undeclared (undeclared == "" ? "" : ", ") n
}
# the standard name of a target with no part in its name: with the part when only one can have it
function suggest_any(n,   i, w, c, one, name) {
  for (i = 1; i <= nparts; i++) { w = newname(n, kind[part[i]]); if (w != "") { c++; one = part[i] "-" w; name = w } }
  return c > 1 ? "<part>-" name : one
}
# a recipe line, its continuations joined: a guard, $(MAKE), and an action of its own
function check_line(s, ln,   a, n, i, w, act) {
  if (s !~ /\$[({]MAKE[)}]/ || s !~ /std_confirm|std_production_guard|std_remote_guard|std_channel|CONFIRM/) return
  gsub(/\$\(call std_(confirm|channel)[^)]*\)|\$\((std_production_guard|STD_LIB)\)|\$\(call std_remote_guard[^)]*\)/, "true", s)
  gsub(/&&|\|\|/, ";", s)
  n = split(s, a, /[;|{}]/)
  act = ""
  for (i = 1; i <= n; i++) {
    w = a[i]
    gsub(/^[ \t@+-]+|[ \t]+$/, "", w)
    while (w ~ /^(then|else|do|if|while|!|elif)[ \t]/) sub(/^[^ \t]+[ \t]+/, "", w)
    if (w == "" || w ~ /^(true|false|fi|done|echo|printf|exit|test|\[|cd|set|log_|die|for|case|esac|return|:|read)/ || w ~ /^[A-Za-z_][A-Za-z0-9_]*=[^ ]*$/ || w ~ /^\$[({]MAKE[)}]/) continue
    if (act == "") act = w
  }
  if (act != "") out("line " ln ": a guarded recipe line holds $(MAKE) and \"" substr(act, 1, 50) "\": make -n runs it for real", "put the $(MAKE) call on a recipe line of its own, or use $(STD_SUBMAKE)")
}
BEGIN {
  load()
  while ((getline l < (work "/declared")) > 0) { split(l, d, " "); if (d[1] == "group") dgroup[d[2]] = 1; else declared[d[2]] = 1 }
}
{
  if (cont) buf = buf " " $0
  else { buf = $0; first = FNR }
  if (buf ~ /\\$/) { sub(/\\$/, "", buf); cont = 1; next }
  cont = 0
}
buf ~ /^\t/ { check_line(buf, first); next }
buf ~ /^[a-z][A-Za-z0-9_ -]*::?([ \t]|$)/ && buf !~ /^[^:]*::?=/ {
  names = buf
  sub(/:.*/, "", names)
  assign = (buf ~ /^[^:]*:[ \t]*[A-Za-z_][A-Za-z0-9_]*[ \t]*[:?+]?=/)
  if (assign) next
  # a prerequisite added to a standard target is how a project extends it: only a target of its own is looked at
  m = split(names, nm, /[ \t]+/)
  for (i = 1; i <= m; i++) if (nm[i] != "") check_name(nm[i], first, buf ~ /## /)
}
END { if (undeclared != "") out("commands of the project's own that make/project.mk does not declare: " undeclared, "use the standard command when there is one (reference/commands.tsv), else declare them: LOCAL_GROUPS := <first word>, or LOCAL_COMMANDS := <name>") }
AWK
  # the functions of scan.awk, without its rules
  sed '/^BEGIN { load() }/,$d' "$WORK/scan.awk" >"$WORK/lib.awk"
  awk -v work="$WORK" -v US="$US" -f "$WORK/lib.awk" -f "$WORK/local.awk" "$DIR/make/local.mk" >>"$WORK/found"
fi

[[ -s "$WORK/found" ]] || {
  ((RECORDS == 1)) || echo "commands.sh: every make command named in the project exists"
  exit 0
}
if ((RECORDS == 1)); then
  cat "$WORK/found"
else
  while IFS="$US" read -r _ f msg fix; do printf '%s: %s; %s\n' "$f" "$msg" "$fix"; done <"$WORK/found"
fi
exit 1
