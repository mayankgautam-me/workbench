# Git clean filter for claude/settings.json (.gitattributes names it; bootstrap.sh sets filter.claude-settings.clean).
# ~/.claude/settings.json links to this repo, and apps write into it. The committed copy leaves out:
#  - Orca's hooks and status line: hook groups or a status line that run ~/.orca/agent-hooks scripts.
#    Orca adds them again on each Mac when it starts.
#  - the local-mods marketplace, which `claude plugin marketplace add` writes with this Mac's home path.
#    bootstrap.sh claude registers it on each Mac.
# Everything else passes through unchanged, in jq's formatting, which is the file's own.
def orca: type == "string" and test("/\\.orca/agent-hooks/");
(if (.hooks | type) == "object" then
   .hooks |= (with_entries(.value |= map(select(any(.hooks[]?; .command | orca) | not)))
              | with_entries(select(.value | length > 0)))
 else . end)
| (if (.statusLine.command | orca) then del(.statusLine) else . end)
| (if (.extraKnownMarketplaces | type) == "object" then del(.extraKnownMarketplaces["local-mods"]) else . end)
