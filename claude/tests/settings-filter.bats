#!/usr/bin/env bats
# claude/settings-filter.jq: the git clean filter that keeps app-written parts out of claude/settings.json.

setup() {
  repo="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  filter="$repo/claude/settings-filter.jq"
  d="$BATS_TEST_TMPDIR"
  own_cmd='bash ~/.claude/hooks/detect-project.sh'
  cat >"$d/clean.json" <<JSON
{
  "hooks": {
    "SessionStart": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "$own_cmd",
            "timeout": 3
          }
        ]
      }
    ]
  },
  "extraKnownMarketplaces": {
    "claude-code-workflows": {
      "source": {
        "source": "github",
        "repo": "wshobson/agents"
      }
    }
  }
}
JSON
  # The same file after the plugin CLI wrote into it.
  jq --arg home "$HOME" '
    .extraKnownMarketplaces["local-mods"] = {source: {source: "directory", path: ($home + "/.claude/mods")}}
  ' "$d/clean.json" >"$d/written.json"
}

@test "a file with nothing app-written passes through byte for byte" {
  run jq -f "$filter" "$d/clean.json"
  [ "$status" -eq 0 ]
  [ "$output" = "$(cat "$d/clean.json")" ]
}

@test "the committed settings.json passes through byte for byte" {
  git -C "$repo" show HEAD:claude/settings.json >"$d/head.json"
  run jq -f "$filter" "$d/head.json"
  [ "$output" = "$(cat "$d/head.json")" ]
}

@test "the local-mods marketplace is removed, the rest kept" {
  run jq -f "$filter" "$d/written.json"
  [ "$status" -eq 0 ]
  [ "$output" = "$(cat "$d/clean.json")" ]
  [[ "$output" != *"$HOME"* ]]
}

@test "hooks and a status line pass through" {
  jq '.statusLine = {type: "command", command: "~/.claude/statusline.sh"}' "$d/written.json" >"$d/own-status.json"
  out="$(jq -f "$filter" "$d/own-status.json")"
  [ "$(jq -r '.statusLine.command' <<<"$out")" = "~/.claude/statusline.sh" ]
  [ "$(jq -r '.hooks.SessionStart[0].hooks[0].command' <<<"$out")" = "$own_cmd" ]
}

@test "through git: the filter keeps the written parts out of the commit and git sees no change" {
  g="$d/repo"
  mkdir -p "$g/claude"
  git -C "$g" init -q
  git -C "$g" config user.email t@example.invalid
  git -C "$g" config user.name t
  cp "$filter" "$g/claude/settings-filter.jq"
  cp "$repo/.gitattributes" "$g/.gitattributes"
  git -C "$g" config filter.claude-settings.clean 'jq -f claude/settings-filter.jq'
  cp "$d/clean.json" "$g/claude/settings.json"
  git -C "$g" add -A
  git -C "$g" commit -q -m base
  cp "$d/written.json" "$g/claude/settings.json"
  # run from a subfolder: the filter's relative path still resolves
  [ -z "$(cd "$g/claude" && git diff --name-only)" ]
  git -C "$g" add claude/settings.json
  [ -z "$(git -C "$g" diff --cached --name-only)" ]
  [ "$(git -C "$g" show HEAD:claude/settings.json)" = "$(cat "$d/clean.json")" ]
}
