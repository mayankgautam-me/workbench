#!/usr/bin/env bash
# Builds dist/ and packs dist/workbench-panels.vsix. No network, no node_modules: only bun (from
# PATH, or the one inside RSCode) and zip.
set -euo pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
cd -- "$here"

bun=$(command -v bun || true)
[[ -n $bun ]] || bun=/Applications/RSCode.app/Contents/MacOS/bun
[[ -x $bun ]] || { echo "build.sh: bun not found (PATH, or RSCode in /Applications)" >&2; exit 1; }

rm -rf dist
mkdir dist
"$bun" build src/extension.ts --target=node --format=cjs --external vscode --outfile=dist/extension.js
for page in graph map; do
  "$bun" build "src/webview/$page.ts" --target=browser --format=iife --minify --outfile="dist/$page.js"
done
cp src/webview/page.css dist/page.css

stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
mkdir -p "$stage/extension/dist" "$stage/extension/media"
cp package.json "$stage/extension/package.json"
cp README.md "$stage/extension/readme.md"
cp dist/extension.js dist/graph.js dist/map.js dist/page.css "$stage/extension/dist/"
cp media/*.svg "$stage/extension/media/"
"$bun" scripts/manifest.ts package.json "$stage"

vsix=$here/dist/workbench-panels.vsix
# From inside the folder, so that names in the archive start at its top.
(cd -- "$stage" && zip -q -X -D -r "$vsix" extension.vsixmanifest '[Content_Types].xml' extension)
echo "packed dist/workbench-panels.vsix"
