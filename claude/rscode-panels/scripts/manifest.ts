// Writes the two files that make a folder a VSIX, from package.json: the same parts vsce writes
// for an extension like this one. Usage: bun scripts/manifest.ts <package.json> <stage folder>

import { readFileSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'

const [source, stage] = process.argv.slice(2)
if (!source || !stage) throw new Error('usage: manifest.ts <package.json> <stage folder>')
const pkg = JSON.parse(readFileSync(source, 'utf8')) as {
  name: string; displayName: string; description: string; version: string; publisher: string
  engines: { vscode: string }; categories: string[]; extensionKind: string[]
}
const x = (s: string) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;').replace(/'/g, '&apos;')
const property = (id: string, value: string) => `      <Property Id="Microsoft.VisualStudio.${id}" Value="${x(value)}" />`

writeFileSync(join(stage, 'extension.vsixmanifest'), `<?xml version="1.0" encoding="utf-8"?>
<PackageManifest Version="2.0.0" xmlns="http://schemas.microsoft.com/developer/vsx-schema/2011" xmlns:d="http://schemas.microsoft.com/developer/vsx-schema-design/2011">
  <Metadata>
    <Identity Language="en-US" Id="${x(pkg.name)}" Version="${x(pkg.version)}" Publisher="${x(pkg.publisher)}" />
    <DisplayName>${x(pkg.displayName)}</DisplayName>
    <Description xml:space="preserve">${x(pkg.description)}</Description>
    <Tags></Tags>
    <Categories>${x(pkg.categories.join(','))}</Categories>
    <GalleryFlags>Public</GalleryFlags>
    <Properties>
${[
  property('Code.Engine', pkg.engines.vscode),
  property('Code.ExtensionDependencies', ''),
  property('Code.ExtensionPack', ''),
  property('Code.ExtensionKind', pkg.extensionKind.join(',')),
  property('Code.LocalizedLanguages', ''),
  property('Code.EnabledApiProposals', ''),
  property('Code.ExecutesCode', 'true'),
  property('Services.GitHubFlavoredMarkdown', 'true'),
  property('Services.Content.Pricing', 'Free'),
].join('\n')}
    </Properties>
  </Metadata>
  <Installation>
    <InstallationTarget Id="Microsoft.VisualStudio.Code" />
  </Installation>
  <Dependencies />
  <Assets>
    <Asset Type="Microsoft.VisualStudio.Code.Manifest" Path="extension/package.json" Addressable="true" />
    <Asset Type="Microsoft.VisualStudio.Services.Content.Details" Path="extension/readme.md" Addressable="true" />
  </Assets>
</PackageManifest>
`)
const types = { '.json': 'application/json', '.vsixmanifest': 'text/xml', '.md': 'text/markdown', '.js': 'application/javascript', '.css': 'text/css', '.svg': 'image/svg+xml' }
writeFileSync(join(stage, '[Content_Types].xml'), `<?xml version="1.0" encoding="utf-8"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">${Object.entries(types).map(([ext, type]) => `<Default Extension="${ext}" ContentType="${type}"/>`).join('')}</Types>
`)
