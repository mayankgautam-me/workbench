#!/bin/bash
# macOS settings for this Mac: Dock, Finder, keyboard, look, screenshots, TextEdit, Terminal.
#
#   bash macos/defaults.sh           apply them, then restart Dock, Finder and SystemUIServer
#   bash macos/defaults.sh --check   list each setting that differs; exit 1 if any does
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
mode="${1:-apply}"
profile="Tokyo Night"

# domain | key | type | value
settings=(
  # Dock: compact, fast, editable app pins, no recent-app section.
  "com.apple.dock|orientation|string|bottom"
  "com.apple.dock|autohide|bool|true"
  "com.apple.dock|autohide-delay|float|0"
  "com.apple.dock|autohide-time-modifier|float|0.25"
  "com.apple.dock|tilesize|int|42"
  "com.apple.dock|magnification|bool|false"
  "com.apple.dock|largesize|int|56"
  "com.apple.dock|mineffect|string|scale"
  "com.apple.dock|show-recents|bool|false"
  "com.apple.dock|show-process-indicators|bool|true"
  "com.apple.dock|minimize-to-application|bool|true"
  "com.apple.dock|launchanim|bool|true"
  "com.apple.dock|scroll-to-open|bool|true"
  "com.apple.dock|showhidden|bool|true"
  "com.apple.dock|static-only|bool|false"
  "com.apple.dock|single-app|bool|false"
  "com.apple.dock|size-immutable|bool|true"
  "com.apple.dock|position-immutable|bool|true"
  "com.apple.dock|contents-immutable|bool|false"
  # Mission Control and Hot Corners.
  "com.apple.dock|expose-animation-duration|float|0.15"
  "com.apple.dock|expose-group-apps|bool|true"
  "com.apple.dock|mru-spaces|bool|false"
  "com.apple.dock|enterMissionControlByTopWindowDrag|bool|false"
  "com.apple.dock|wvous-tl-corner|int|3"
  "com.apple.dock|wvous-tr-corner|int|12"
  "com.apple.dock|wvous-bl-corner|int|11"
  "com.apple.dock|wvous-br-corner|int|4"
  "com.apple.dock|wvous-tl-modifier|int|0"
  "com.apple.dock|wvous-tr-modifier|int|0"
  "com.apple.dock|wvous-bl-modifier|int|0"
  "com.apple.dock|wvous-br-modifier|int|0"
  # Native tiling requires separate Spaces (takes effect after login).
  "com.apple.spaces|spans-displays|bool|false"
  "com.apple.WindowManager|EnableTilingByEdgeDrag|bool|true"
  "com.apple.WindowManager|EnableTopTilingByEdgeDrag|bool|true"
  "com.apple.WindowManager|EnableTilingOptionAccelerator|bool|true"
  "com.apple.WindowManager|EnableTiledWindowMargins|bool|false"
  "com.apple.WindowManager|HideDesktop|bool|true"
  "com.apple.WindowManager|StandardHideDesktopIcons|bool|true"
  "com.apple.WindowManager|EnableStandardClickToShowDesktop|bool|false"
  # Finder: List view, filename extensions visible, hidden files hidden.
  "com.apple.finder|AppleShowAllFiles|bool|false"
  "NSGlobalDomain|AppleShowAllExtensions|bool|true"
  "com.apple.finder|ShowPathbar|bool|true"
  "com.apple.finder|ShowStatusBar|bool|false"
  "com.apple.finder|ShowSidebar|bool|true"
  "com.apple.finder|ShowTabView|bool|true"
  "com.apple.finder|ShowPreviewPane|bool|false"
  "com.apple.finder|FXPreferredViewStyle|string|Nlsv"
  "com.apple.finder|FXPreferredGroupBy|string|None"
  "com.apple.finder|FXArrangeGroupViewBy|string|None"
  "com.apple.finder|_FXSortFoldersFirst|bool|true"
  "com.apple.finder|_FXSortFoldersFirstOnDesktop|bool|true"
  "com.apple.finder|FXDefaultSearchScope|string|SCcf"
  "com.apple.finder|NewWindowTarget|string|PfHm"
  "com.apple.finder|FinderSpawnTab|bool|true"
  "com.apple.finder|AppleWindowTabbingMode|string|always"
  "com.apple.finder|_FXShowPosixPathInTitle|bool|true"
  "com.apple.finder|SidebarWidth2|float|225"
  "com.apple.finder|FK_SidebarWidth2|float|225"
  "com.apple.finder|WarnOnEmptyTrash|bool|false"
  "com.apple.finder|ShowExternalHardDrivesOnDesktop|bool|false"
  "com.apple.finder|ShowHardDrivesOnDesktop|bool|false"
  "com.apple.finder|ShowRemovableMediaOnDesktop|bool|false"
  "com.apple.desktopservices|DSDontWriteNetworkStores|bool|true"
  # Keyboard and typing.
  "NSGlobalDomain|KeyRepeat|int|2"
  "NSGlobalDomain|InitialKeyRepeat|int|12"
  "NSGlobalDomain|AppleKeyboardUIMode|int|3"
  "NSGlobalDomain|ApplePressAndHoldEnabled|bool|false"
  "NSGlobalDomain|NSAutomaticSpellingCorrectionEnabled|bool|false"
  "NSGlobalDomain|NSAutomaticQuoteSubstitutionEnabled|bool|false"
  "NSGlobalDomain|NSAutomaticDashSubstitutionEnabled|bool|false"
  # Trackpad, spring-loaded folders and gestures (both built-in and Bluetooth).
  "NSGlobalDomain|com.apple.mouse.tapBehavior|int|0"
  "NSGlobalDomain|com.apple.trackpad.scaling|float|0.875"   # pointer speed
  "NSGlobalDomain|com.apple.springing.enabled|bool|true"
  "NSGlobalDomain|com.apple.springing.delay|float|0.5"
  # System responsiveness and dialogs.
  "NSGlobalDomain|NSAutomaticWindowAnimationsEnabled|bool|false"
  "NSGlobalDomain|NSWindowResizeTime|float|0.15"
  "NSGlobalDomain|NSNavPanelExpandedStateForSaveMode|bool|true"
  "NSGlobalDomain|NSNavPanelExpandedStateForSaveMode2|bool|true"
  "NSGlobalDomain|PMPrintingExpandedStateForPrint|bool|true"
  "NSGlobalDomain|PMPrintingExpandedStateForPrint2|bool|true"
  # Look and screenshots. Screenshots copy to clipboard; recordings save to disk.
  "NSGlobalDomain|AppleInterfaceStyle|string|Dark"
  "NSGlobalDomain|AppleAccentColor|int|5"   # purple
  "com.apple.menuextra.clock|IsAnalog|bool|true"
  "com.apple.screencapture|type|string|png"
  "com.apple.screencapture|disable-shadow|bool|true"
  "com.apple.screencapture|show-thumbnail|bool|false"
  "com.apple.screencapture|name|string|Screenshot"
  "com.apple.screencapture|target|string|clipboard"   # the key screencaptureui reads; target-screenshot alone is ignored
  "com.apple.screencapture|target-screenshot|string|clipboard"
  "com.apple.screencapture|target-screenrecording|string|file"
  "com.apple.screencapture|location|string|$HOME/Pictures/Screenshots"
  "com.apple.screencapture|location-screenshot|string|$HOME/Pictures/Screenshots"
  "com.apple.screencapture|location-screenrecording|string|$HOME/Pictures/Screenshots"
  # TextEdit opens plain text.
  "com.apple.TextEdit|RichText|bool|false"
  # Terminal profile (imported below when missing).
  "com.apple.Terminal|Default Window Settings|string|$profile"
  "com.apple.Terminal|Startup Window Settings|string|$profile"
)
for trackpad in com.apple.AppleMultitouchTrackpad com.apple.driver.AppleBluetoothMultitouch.trackpad; do
  settings+=(
    "$trackpad|Clicking|bool|false"   # tap to click off
    "$trackpad|TrackpadThreeFingerDrag|bool|false"
    "$trackpad|TrackpadThreeFingerVertSwipeGesture|int|2"
    "$trackpad|TrackpadThreeFingerHorizSwipeGesture|int|2"
    "$trackpad|TrackpadFourFingerVertSwipeGesture|int|2"
    "$trackpad|TrackpadFourFingerHorizSwipeGesture|int|2"
  )
done

# What `defaults read` prints for a value of this type.
shown() {
  case "$1|$2" in
    bool\|true) echo 1 ;;
    bool\|false) echo 0 ;;
    *) echo "$2" ;;
  esac
}

# Float preferences may be serialized with different precision or trailing zeros.
matches() {
  if [[ "$1" == float ]]; then
    awk -v have="$2" -v want="$3" 'BEGIN {
      if (have !~ /^-?[0-9]+([.][0-9]+)?$/) exit 1
      d = have - want; if (d < 0) d = -d; exit (d > 0.00001)
    }'
  else
    [[ "$2" == "$3" ]]
  fi
}

finder_view_keys=(StandardViewSettings FK_StandardViewSettings FK_DefaultListViewSettings)
check_finder_views() {
  local key have want failed=0
  for key in "${finder_view_keys[@]}"; do
    want=$(defaults read "$here/finder-views" "$key") || return 1
    have=$(defaults read com.apple.finder "$key" 2>/dev/null || true)
    if [[ "$have" != "$want" ]]; then
      printf 'macos: Finder %s differs from saved view defaults\n' "$key"
      failed=1
    fi
  done
  return "$failed"
}

if [[ "$mode" == --check ]]; then
  diff=0
  for s in "${settings[@]}"; do
    IFS='|' read -r domain key type value <<<"$s"
    want="$(shown "$type" "$value")"
    have="$(defaults read "$domain" "$key" 2>/dev/null || echo '(unset)')"
    if ! matches "$type" "$have" "$want"; then
      printf 'macos: %s %s is %s, want %s\n' "$domain" "$key" "$have" "$want"
      diff=1
    fi
  done
  check_finder_views || diff=1
  # Dock pins are user-managed, not preference drift.
  exit "$diff"
fi

if [[ "$mode" != apply ]]; then
  echo "usage: bash $0 [--check]" >&2
  exit 2
fi

mkdir -p "$HOME/Pictures/Screenshots"

# Opening a .terminal file imports the profile (and opens one window with it).
if ! grep -q "\"$profile\" =" <<<"$(defaults read com.apple.Terminal "Window Settings" 2>/dev/null)"; then
  open "$here/$profile.terminal"
  sleep 2
fi

failed=()
for s in "${settings[@]}"; do
  IFS='|' read -r domain key type value <<<"$s"
  defaults write "$domain" "$key" "-$type" "$value" 2>/dev/null || failed+=("$domain $key")
done

# Restore just the view-option dictionaries, not the complete Finder domain.
for key in "${finder_view_keys[@]}"; do
  value=$(/usr/bin/plutil -extract "$key" xml1 -o - "$here/finder-views.plist")
  defaults write com.apple.finder "$key" "$value" || failed+=("com.apple.finder $key")
done
# Preserve the user-managed pinned apps and stacks. dock-layout.sh is opt-in.

killall Dock Finder SystemUIServer 2>/dev/null || true
echo "macOS settings applied. Log out and back in for keyboard, trackpad, accent colour, clock, Spaces and network browsing changes."

# A sandboxed app's settings (TextEdit's) can only be written by a program macOS lets reach
# other apps' data: run this from Terminal and allow it when asked.
if (( ${#failed[@]} )); then
  echo "Not written (run 'bash macos/defaults.sh' from Terminal and allow access to the app's data):"
  printf '  %s\n' "${failed[@]}"
  exit 1
fi
