---
name: workbench-spreadsheets
description: Create, inspect, edit and validate local XLSX and CSV spreadsheets, formulas, tables and charts using a provider-neutral Python toolchain.
---

# Spreadsheets

Use `~/.local/share/workbench/office-venv/bin/python` with `openpyxl` for XLSX and Python's `csv` module for CSV. Inspect workbook structure without recalculating formulas:
```sh
"$HOME/.local/share/workbench/office-venv/bin/python" "$HOME/.workbench/shared/office/office.py" inspect file.xlsx
```

- Preserve the source; distinguish numeric, date, string, formula and blank cells. Use typed cells, readable headers, number formats, sensible column widths, freeze panes and correct table/chart references where appropriate.
- Use formulas instead of hardcoded derived values when the user needs a living workbook. Verify references and independently calculate representative expected values. openpyxl does not calculate formulas; cached values may be absent or stale. Do not claim recalculation unless an actual spreadsheet engine ran.
- Preserve sheets and styles when editing. Warn before changing complex macros, external links, pivot tables or unsupported objects. Do not run macros or follow external data sources.
- For CSV exported from untrusted data, preserve semantics and guard against unintended spreadsheet formula execution when opening it in spreadsheet software.
- Reopen the output, verify required sheets, cells, formulas, totals and chart ranges. Inspect rendered output when available; report visual/recalculation limitations.
