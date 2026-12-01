#!/usr/bin/env bats
setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  unset CLAUDE_CONFIG_DIR CODEX_HOME COPILOT_HOME XDG_CONFIG_HOME
  export PYTHONDONTWRITEBYTECODE=1
}
@test "lifecycle observer never retains hook payloads and counts concurrent events" {
  printf '{"prompt":"PRIVATE-FIXTURE","tool_input":{"password":"PRIVATE-FIXTURE"}}' | python3 "$ROOT/shared/hooks/observe.py" claude tool_before
  for i in 1 2 3 4 5; do python3 "$ROOT/shared/hooks/observe.py" claude tool_after >/dev/null & done
  wait
  path="$HOME/.local/state/workbench/execution.json"
  [ "$(jq '.providers.claude.counts.tool_before' "$path")" = 1 ]
  [ "$(jq '.providers.claude.counts.tool_after' "$path")" = 5 ]
  ! grep -q PRIVATE-FIXTURE "$path"
  python3 "$ROOT/shared/hooks/observe.py" invalid tool_after
  [ "$(jq '.providers|length' "$path")" = 1 ]
}
@test "MCP handshake, role lookup and path traversal rejection" {
  run python3 "$ROOT/shared/mcp/server.py" <<'JSON'
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}
{"jsonrpc":"2.0","method":"notifications/initialized"}
{"jsonrpc":"2.0","id":2,"method":"tools/list"}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"role","arguments":{"name":"reviewer"}}}
{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"role","arguments":{"name":"../../secret"}}}
JSON
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | jq -s 'length')" = 4 ]
  [ "$(printf '%s\n' "$output" | jq -s '.[0].result.protocolVersion' -r)" = 2025-06-18 ]
  [ "$(printf '%s\n' "$output" | jq -s '.[1].result.tools|length')" = 3 ]
  [ "$(printf '%s\n' "$output" | jq -s '.[2].result.isError')" = false ]
  [ "$(printf '%s\n' "$output" | jq -s '.[3].result.isError')" = true ]
}
@test "adapter merges existing hooks and does not overwrite arbitrary MCP entries" {
  mkdir -p "$HOME/.claude" "$HOME/.codex" "$HOME/.gemini"
  printf '{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"existing"}]}]},"permissions":{"deny":["example"]}}' > "$HOME/.claude/settings.json"
  printf '{"hooks":{},"other":"preserved"}' > "$HOME/.codex/hooks.json"
  printf '{"mcpServers":{"private":{"command":"example"}}}' > "$HOME/.gemini/settings.json"
  # Do not contact or use real provider CLIs in the fixture.
  mkdir -p "$HOME/bin"
  python=$(command -v python3)
  export ROOT
  for cli in claude codex; do
    cat > "$HOME/bin/$cli" <<'MOCK'
#!/bin/bash
if [[ "$(basename "$0")" == codex ]]; then
  printf '{"transport":{"command":"python3","args":["%s/shared/mcp/server.py"]}}
' "$ROOT"
else
  printf 'Scope: User config
Command: python3
Args: %s/shared/mcp/server.py
' "$ROOT"
fi
MOCK
    chmod +x "$HOME/bin/$cli"
  done
  export PATH="$HOME/bin:$PATH"
  run "$python" "$ROOT/shared/scripts/execution.py" apply
  [ "$status" -eq 0 ]
  [ "$(jq '.hooks.SessionStart|length' "$HOME/.claude/settings.json")" = 2 ]
  [ "$(jq -r '.permissions.deny[0]' "$HOME/.claude/settings.json")" = example ]
  [ "$(jq -r '.mcpServers.private.command' "$HOME/.gemini/settings.json")" = example ]
  [ -L "$HOME/.config/opencode/plugins/workbench-lifecycle.ts" ]
  run "$python" "$ROOT/shared/scripts/execution.py" check
  [ "$status" -eq 0 ]
  run "$python" "$ROOT/shared/scripts/execution.py" apply
  [ "$status" -eq 0 ]
  [ "$(jq '.hooks.SessionStart|length' "$HOME/.claude/settings.json")" = 2 ]
}
@test "handoff template never overwrites an existing document" {
  run python3 "$ROOT/shared/scripts/execution.py" handoff --dest "$HOME/HANDOFF.md"
  [ "$status" -eq 0 ]
  grep -q 'Remaining work' "$HOME/HANDOFF.md"
  echo custom > "$HOME/HANDOFF.md"
  run python3 "$ROOT/shared/scripts/execution.py" handoff --dest "$HOME/HANDOFF.md"
  [ "$status" -ne 0 ]
  [ "$(cat "$HOME/HANDOFF.md")" = custom ]
}

@test "Codex session-start can inject neutral stack guidance without storing cwd" {
  mkdir -p "$HOME/project"
  echo module > "$HOME/project/go.mod"
  run bash -c "printf '{\"cwd\":\"%s\",\"prompt\":\"PRIVATE-FIXTURE\"}' '$HOME/project' | python3 '$ROOT/shared/hooks/observe.py' codex session_start"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Go services and go test"* ]]
  ! grep -Fq "$HOME/project" "$HOME/.local/state/workbench/execution.json"
  ! grep -q PRIVATE-FIXTURE "$HOME/.local/state/workbench/execution.json"
}
