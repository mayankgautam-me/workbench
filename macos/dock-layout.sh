#!/bin/bash
# Optional saved Dock layout. Run explicitly, then restart Dock; defaults.sh preserves pins.
set -euo pipefail
mode=${1:-apply}
if [[ $mode != apply && $mode != --check ]]; then
  echo "usage: bash $0 [--check]" >&2
  exit 2
fi

# Bundle IDs, standard install paths, and labels, in the desired order.
# Missing apps are skipped: the Brewfile is deliberately small.
apps=(
  'com.apple.Safari|/Applications/Safari.app|Safari'
  'com.apple.Terminal|/System/Applications/Utilities/Terminal.app|Terminal'
  'com.rokartur.rscode|/Applications/RSCode.app|RSCode'
  'com.apple.dt.Xcode|/Applications/Xcode.app|Xcode'
  'org.kicad.kicad|/Applications/KiCad/KiCad.app|KiCad'
  'org.freecad.FreeCAD|/Applications/FreeCAD.app|FreeCAD'
  'com.apple.mail|/System/Applications/Mail.app|Mail'
  'net.whatsapp.WhatsApp|/Applications/WhatsApp.app|WhatsApp'
  'ru.keepcoder.Telegram|/Applications/Telegram.app|Telegram'
  'com.sertacozercan.Kaset|/Applications/Kaset.app|Kaset'
  'com.apple.ScreenContinuity|/System/Applications/iPhone Mirroring.app|iPhone Mirroring'
  'com.apple.AppStore|/System/Applications/App Store.app|App Store'
  'com.apple.campo|/System/Applications/Siri AI.app|Siri'
  'com.apple.systempreferences|/System/Applications/System Settings.app|System Settings'
)
installed=()
for app in "${apps[@]}"; do
  IFS='|' read -r id path label <<< "$app"
  if [[ -d $path ]]; then
    installed+=("$app")
  elif [[ $mode == apply ]]; then
    printf 'macos: skipping Dock pin for missing app %s\n' "$label"
  fi
done

scratch=$(mktemp -d "${TMPDIR:-/tmp}/workbench-dock.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
current="$scratch/current.plist"
expected="$scratch/expected.plist"
read_plist() { /usr/bin/plutil -extract "$1" raw -o - "$2" 2>/dev/null; }

# Downloads: sorted by name (arrangement 1), shown as a folder (displayas 1), opened as a grid (showas 2).
# Compare semantic layout, ignoring host-specific bookmarks, GUIDs and file timestamps.
layout_matches() {
  defaults export com.apple.dock "$current" >/dev/null 2>&1 || return 1
  local count i app id path label url field expected_value
  count=$(read_plist persistent-apps "$current") || return 1
  [[ $count == "${#installed[@]}" ]] || return 1
  i=0
  for app in "${installed[@]}"; do
    IFS='|' read -r id path label <<< "$app"
    [[ $(read_plist "persistent-apps.$i.tile-type" "$current") == file-tile ]] || return 1
    [[ $(read_plist "persistent-apps.$i.tile-data.bundle-identifier" "$current") == "$id" ]] || return 1
    i=$((i+1))
  done
  [[ $(read_plist persistent-others "$current") == 1 ]] || return 1
  [[ $(read_plist persistent-others.0.tile-type "$current") == directory-tile ]] || return 1
  url=$(read_plist persistent-others.0.tile-data.file-data._CFURLString "$current") || return 1
  # The Dock normalizes POSIX paths into file URLs after its next launch.
  url=${url#file://}; url=${url%/}; url=${url//%20/ }
  [[ $url == "$HOME/Downloads" ]] || return 1
  for field in arrangement:1 displayas:1 showas:2; do
    expected_value=${field#*:}
    [[ $(read_plist "persistent-others.0.tile-data.${field%:*}" "$current") == "$expected_value" ]] || return 1
  done
}

if layout_matches; then exit 0; fi
if [[ $mode == --check ]]; then
  echo 'macos: Dock pinned apps or Downloads stack differ from the saved layout'
  exit 1
fi

/usr/bin/plutil -create xml1 "$expected"
/usr/bin/plutil -insert persistent-apps -array "$expected"
/usr/bin/plutil -insert persistent-others -array "$expected"
# Build plist data with native tools rather than interpolating paths into XML.
make_tile() {
  local key=$1 kind=$2 path=$3 label=$4
  /usr/bin/plutil -insert "$key" -dictionary "$expected"
  /usr/bin/plutil -insert "$key.tile-type" -string "$kind" "$expected"
  /usr/bin/plutil -insert "$key.tile-data" -dictionary "$expected"
  /usr/bin/plutil -insert "$key.tile-data.file-label" -string "$label" "$expected"
  /usr/bin/plutil -insert "$key.tile-data.file-data" -dictionary "$expected"
  /usr/bin/plutil -insert "$key.tile-data.file-data._CFURLString" -string "$path" "$expected"
  /usr/bin/plutil -insert "$key.tile-data.file-data._CFURLStringType" -integer 0 "$expected"
}
i=0
for app in "${installed[@]}"; do
  IFS='|' read -r id path label <<< "$app"
  key="persistent-apps.$i"
  make_tile "$key" file-tile "$path" "$label"
  /usr/bin/plutil -insert "$key.tile-data.bundle-identifier" -string "$id" "$expected"
  i=$((i+1))
done
mkdir -p "$HOME/Downloads"
make_tile persistent-others.0 directory-tile "$HOME/Downloads" Downloads
/usr/bin/plutil -insert persistent-others.0.tile-data.arrangement -integer 1 "$expected"
/usr/bin/plutil -insert persistent-others.0.tile-data.displayas -integer 1 "$expected"
/usr/bin/plutil -insert persistent-others.0.tile-data.showas -integer 2 "$expected"
for key in persistent-apps persistent-others; do
  value=$(/usr/bin/plutil -extract "$key" xml1 -o - "$expected")
  defaults write com.apple.dock "$key" "$value"
done
