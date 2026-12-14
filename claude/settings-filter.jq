# Git clean filter for claude/settings.json (.gitattributes names it; bootstrap.sh sets filter.claude-settings.clean).
# ~/.claude/settings.json links to this repo, and apps write into it. The committed copy leaves out
# the local-mods marketplace, which `claude plugin marketplace add` writes with this Mac's home path;
# bootstrap.sh claude registers it on each Mac.
# Everything else passes through unchanged, in jq's formatting, which is the file's own.
if (.extraKnownMarketplaces | type) == "object" then del(.extraKnownMarketplaces["local-mods"]) else . end
