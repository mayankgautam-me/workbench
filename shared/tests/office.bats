#!/usr/bin/env bats
setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  PY="$HOME/.local/share/workbench/office-venv/bin/python"
  if [[ ! -x "$PY" ]]; then skip "Install portable office toolchain with bootstrap.sh agents-office"; fi
  P="$BATS_TEST_TMPDIR/artifacts"
  mkdir -p "$P"
}
@test "office dependencies match the lock and DOCX round trip is readable" {
  run "$PY" "$ROOT/shared/office/office.py" check
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -r .ready)" = true ]
  "$PY" -c 'import sys; from docx import Document; d=Document(); d.add_heading("Portable report",0); d.add_paragraph("Verified content"); d.add_table(rows=1,cols=2); d.save(sys.argv[1])' "$P/report.docx"
  run "$PY" "$ROOT/shared/office/office.py" inspect "$P/report.docx"
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq .tables)" = 1 ]
  [[ "$output" == *"Verified content"* ]]
}
@test "XLSX inspection preserves formulas and CSV reads data without evaluation" {
  "$PY" -c 'import sys; from openpyxl import Workbook; w=Workbook(); s=w.active; s.title="Metrics"; s.append(["Item","Value"]); s.append(["Total","=1+2"]); w.save(sys.argv[1])' "$P/report.xlsx"
  run "$PY" "$ROOT/shared/office/office.py" inspect "$P/report.xlsx"
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -r '.sheets[0].sample[1][1]')" = '=1+2' ]
  [[ "$output" == *"not recalculated"* ]]
  printf 'name,total\nfixture,5\n' > "$P/report.csv"
  run "$PY" "$ROOT/shared/office/office.py" inspect "$P/report.csv"
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -r '.sample[1][1]')" = 5 ]
}
@test "PPTX round trip retains slide text" {
  "$PY" -c 'import sys; from pptx import Presentation; r=Presentation(); s=r.slides.add_slide(r.slide_layouts[0]); s.shapes.title.text="Portable deck"; r.save(sys.argv[1])' "$P/deck.pptx"
  run "$PY" "$ROOT/shared/office/office.py" inspect "$P/deck.pptx"
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq .slides)" = 1 ]
  [[ "$output" == *"Portable deck"* ]]
}
@test "PDF round trip produces a readable preview and refuses overwrite" {
  "$PY" -c 'import sys; from reportlab.pdfgen.canvas import Canvas; c=Canvas(sys.argv[1]); c.drawString(72,700,"Portable PDF"); c.save()' "$P/report.pdf"
  run "$PY" "$ROOT/shared/office/office.py" inspect "$P/report.pdf"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Portable PDF"* ]]
  run "$PY" "$ROOT/shared/office/office.py" preview "$P/report.pdf" --page 1 --output "$P/preview.png"
  [ "$status" -eq 0 ]
  "$PY" -c 'import sys; from PIL import Image; im=Image.open(sys.argv[1]); assert im.format=="PNG" and max(im.size)<=1601' "$P/preview.png"
  run "$PY" "$ROOT/shared/office/office.py" preview "$P/report.pdf" --page 1 --output "$P/preview.png"
  [ "$status" -ne 0 ]
  run "$PY" "$ROOT/shared/office/office.py" preview "$P/report.pdf" --page 2 --output "$P/bad.png"
  [ "$status" -ne 0 ]
  [ ! -e "$P/bad.png" ]
}
@test "encrypted PDF is not accessed" {
  "$PY" -c 'import sys; from pypdf import PdfWriter; w=PdfWriter(); w.add_blank_page(width=100,height=100); w.encrypt("fixture"); w.write(sys.argv[1])' "$P/encrypted.pdf"
  run "$PY" "$ROOT/shared/office/office.py" inspect "$P/encrypted.pdf"
  [ "$status" -ne 0 ]
  [[ "$output" == *"Encrypted PDF"* ]]
  run "$PY" "$ROOT/shared/office/office.py" preview "$P/encrypted.pdf" --output "$P/encrypted.png"
  [ "$status" -ne 0 ]
  [ ! -e "$P/encrypted.png" ]
}
