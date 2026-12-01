---
name: workbench-tool-access
description: Choose equivalent available tools for browser, computer-use, cloud documents, image generation, provider help or status displays without assuming another provider's integrations exist.
---

# Capability-aware tool access

Use `python3 ~/.workbench/shared/scripts/execution.py check` or Workbench's read-only MCP capabilities tool to discover installed clients and configured adapters. This is discovery, not authorization or proof of a connected account.

- Browser and desktop: in Orca use existing `orca-cli` and `orca-computer-use` skills for authorized page inspection, screenshot or desktop interaction; do not duplicate their workflows. If unavailable, choose the active provider's equivalent, or report the missing capability.
- Local documents: use the Workbench documents, spreadsheets, presentations and PDF skills. For cloud documents or Google Workspace, prefer the user's connected adapter and ask before external writes; do not reuse credentials or copy private synced provider content. An authorized local export is a fallback.
- Images: if the active provider offers an image-generation tool, use it for requests requiring generated images, respecting the tool's scope. Otherwise use original code-native vector artwork when suitable or state that image generation is unavailable. Never claim a generated image was produced without a result.
- Documentation: use provider-specific official documentation when available; otherwise consult the relevant primary source. Status lines and native UI mods stay with their owning client; use Orca Agent Pod for shared observed metrics. Do not infer missing usage or model data.
