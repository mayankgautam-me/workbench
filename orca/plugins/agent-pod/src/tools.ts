// Turns an agent's observed call into a safe, short display label.
import { redact } from './project-map/core'

type Json = string | number | boolean | null | Json[] | { [key: string]: Json }

const MAX = 32

function clip(text: string): string {
  const oneLine = text.replace(/\s+/g, ' ').trim()
  return oneLine.length > MAX ? `${oneLine.slice(0, MAX - 1)}…` : oneLine
}

function baseName(path: string): string {
  const parts = path.split(/[\\/]/).filter(Boolean)
  return parts[parts.length - 1] ?? path
}

/** `mcp__github__create_issue` reads as `create_issue`; built-in names stay as they are. */
export function shortToolName(tool: string): string {
  if (tool.startsWith('mcp__')) {
    const parts = tool.split('__')
    return parts[parts.length - 1] || tool
  }
  return tool
}

function field(input: Json, name: string): string | null {
  if (input && typeof input === 'object' && !Array.isArray(input)) {
    const value = input[name]
    if (typeof value === 'string' && value.trim()) return value
  }
  return null
}

/** The part of a tool call worth showing: a file name, a command, a pattern or a host. */
export function toolDetail(input: Json | undefined): string | null {
  if (input === undefined || input === null) return null
  const path = field(input, 'file_path') ?? field(input, 'notebook_path') ?? field(input, 'path')
  if (path) return clip(baseName(path))
  const command = field(input, 'command') ?? field(input, 'cmd')
  if (command) return clip(redact(command))
  const pattern = field(input, 'pattern') ?? field(input, 'query')
  if (pattern) return clip(pattern)
  const url = field(input, 'url')
  if (url) {
    try {
      return clip(new URL(url).hostname)
    } catch {
      return clip(redact(url))
    }
  }
  const description = field(input, 'description') ?? field(input, 'subagent_type')
  if (description) return clip(redact(description))
  return null
}
