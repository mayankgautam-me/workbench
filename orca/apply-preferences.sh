#!/bin/zsh
# Apply orca/preferences.json to Orca's profile while Orca is closed, or compare with --check.
# Only the keys in the preset change; accounts, projects, sessions and plugins are never touched.
set -euo pipefail
umask 077
config="${0:A:h}/preferences.json"
cli="${ORCA_CLI_COMMAND:-}"
if [[ -z $cli ]]; then
  cli=$(command -v orca || true)
fi
[[ -n $cli ]] || cli=/Applications/Orca.app/Contents/Resources/bin/orca
command -v jq >/dev/null || { print -u2 "Install jq with bootstrap.sh apps first."; exit 1; }
command -v sqlite3 >/dev/null || { print -u2 "sqlite3 is required."; exit 1; }
[[ -x $cli ]] || { print -u2 "Orca CLI not found."; exit 1; }

# Do not rely on cached paths, and don't expose the exported profile's contents.
info=$("$cli" profile state exports --profile-id local-default --json)
db=$(jq -er 'select(.ok) | .result.databaseFile' <<< "$info")
data=$(jq -er 'select(.ok) | .result.dataFile' <<< "$info")

validate() {
  jq -e --slurpfile cfg "$config" '
    . as $profile | $cfg[0] as $c |
    ($c | keys | sort) == ["settings", "ui"] and
    all($c | to_entries[]; . as $section |
      ($profile[$section.key] | type) == "object" and
      all($section.value | to_entries[]; . as $entry |
        ($profile[$section.key] | has($entry.key)) and
        ($profile[$section.key][$entry.key] | type) == ($entry.value | type)))
  ' >/dev/null
}

# Applying is offline-only. Check before touching SQLite, whose WAL sidecars
# may disappear when the app quits.
mode=${1:-}
if [[ -n $mode && $mode != --check ]]; then
  print -u2 "Usage: bootstrap.sh orca-preferences [--check]"
  exit 2
fi
running=false
if pgrep -x Orca >/dev/null; then
  running=true
fi
if [[ $mode != --check && $running == true ]]; then
  print -u2 "Quit Orca fully (Cmd+Q) before applying preferences; no data was changed."
  exit 1
fi

# Confirm every configured key and type against the actual profile before any migration.
query="SELECT json_group_object(domain,json(payload)) FROM profile_state_documents WHERE domain IN ('settings','ui');"
if [[ -f $db ]]; then
  if [[ $running == true ]]; then
    current=$(sqlite3 -readonly "$db" "$query") || {
      print -u2 "Unable to read the active Orca profile. Quit Orca and retry --check."
      exit 1
    }
  else
    # A WAL-mode database can require writable SHM/journal files even for a SELECT.
    # Copy the stopped database and any remaining WAL into a private writable
    # directory, so SQLite can recover/checkpoint the copy without changing Orca.
    snapshot=$(mktemp -d "${TMPDIR:-/tmp}/orca-preferences.XXXXXXXX")
    trap 'rm -r -- "$snapshot"' EXIT
    cp "$db" "$snapshot/profile-state.db"
    if [[ -f $db-wal ]]; then
      cp "$db-wal" "$snapshot/profile-state.db-wal"
    fi
    current=$(sqlite3 "$snapshot/profile-state.db" "$query") || {
      print -u2 "Unable to read a copy of the offline Orca profile; no data was changed."
      exit 1
    }
    rm -r -- "$snapshot"
    trap - EXIT
  fi
elif [[ -f $data ]]; then
  current=$(jq -c '{settings,ui}' "$data")
else
  print -u2 "No initialized Orca profile. Open Orca once, then quit it."
  exit 1
fi
if ! validate <<< "$current"; then
  print -u2 "Preferences schema differs; refusing to change this Orca version."
  exit 1
fi
if jq -e --slurpfile cfg "$config" '. as $p | all($cfg[0] | to_entries[]; . as $s | all($s.value | to_entries[]; . as $v | $p[$s.key][$v.key] == $v.value))' <<< "$current" >/dev/null; then
  print "Orca preferences already match the Workbench preset."
  exit 0
fi
if [[ $mode == --check ]]; then
  print "Orca preferences differ from the Workbench preset."
  exit 1
fi
if pgrep -x Orca >/dev/null; then
  print -u2 "Quit Orca fully (Cmd+Q) before applying preferences; no data was changed."
  exit 1
fi

# Orca's recovery CLI exports its SQLite state to JSON and archives the database first.
# It independently refuses while any Orca runtime is active. The database is never edited here.
if [[ -f $db ]]; then
  "$cli" profile state rollback --latest-json --profile-id local-default --json | jq -e 'select(.ok) | {ok, result: "Profile exported and archived by Orca"}'
fi
[[ -f $data ]] || { print -u2 "Orca did not produce its profile JSON."; exit 1; }
validate < "$data" || { print -u2 "Export schema differs; original state was archived by Orca."; exit 1; }
# Keep a private exact copy of the export, separate from the tracked preset.
backup="$HOME/.workbench-backup/orca-preferences-$(date +%Y%m%d-%H%M%S)-$$"
mkdir -p "$backup"
cp -p "$data" "$backup/orca-data.json"
file=$(mktemp "${data:h}/.workbench-preferences.XXXXXX")
trap '[[ ! -e $file ]] || rm -f "$file"' EXIT
jq --slurpfile cfg "$config" '.settings += $cfg[0].settings | .ui += $cfg[0].ui' "$data" > "$file"
chmod 600 "$file"
mv "$file" "$data"
# Make the edited JSON the profile Orca imports on its next start (Orca archives both copies first).
"$cli" profile state rollback --current-json --profile-id local-default --json | jq -e 'select(.ok) | {ok, result: "Edited JSON selected; Orca imports it on its next start"}'
print "Preset applied. Start Orca to import it."
print "Private backup: $backup"
