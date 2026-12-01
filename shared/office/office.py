#!/usr/bin/env python3
"""Explicit local-file inspection and PDF preview. Never execute embedded content."""
import argparse
import csv
import importlib.metadata
import json
from pathlib import Path
import sys
import zipfile

ROOT = Path(__file__).resolve().parent
MAX_FILE = 128 * 1024 * 1024
MAX_EXPANDED = 512 * 1024 * 1024
MAX_TEXT = 12000

def checked_file(path):
    p = Path(path)
    if not p.is_file() or p.stat().st_size > MAX_FILE:
        raise ValueError("Input must be a regular file no larger than 128 MiB")
    if p.suffix.lower() in {".docx", ".xlsx", ".pptx"}:
        with zipfile.ZipFile(p) as archive:
            infos = archive.infolist()
            if len(infos) > 10000 or sum(x.file_size for x in infos) > MAX_EXPANDED:
                raise ValueError("Office archive exceeds inspection limits")
    return p

def inspect(path):
    p = checked_file(path)
    ext = p.suffix.lower()
    if ext == ".docx":
        from docx import Document
        d = Document(p)
        return {"format":"docx", "paragraphs":len(d.paragraphs), "tables":len(d.tables),
                "sections":len(d.sections), "text":"\n".join(x.text for x in d.paragraphs)[:MAX_TEXT]}
    if ext == ".xlsx":
        from openpyxl import load_workbook
        w = load_workbook(p, read_only=True, data_only=False, keep_links=False)
        try:
            return {"format":"xlsx", "sheets":[{"name":s.title,"rows":s.max_row,"columns":s.max_column,
                    "sample":[[str(c)[:300] if c is not None else None for c in row]
                              for row in s.iter_rows(max_row=min(s.max_row or 10,10),max_col=min(s.max_column or 12,12),values_only=True)]}
                    for s in w.worksheets[:30]],"formulaValues":"not recalculated"}
        finally:
            w.close()
    if ext == ".csv":
        with p.open(encoding="utf-8-sig",newline="") as f:
            import itertools
            rows = [[c[:300] for c in row[:20]] for row in itertools.islice(csv.reader(f),10)]
        return {"format":"csv","sample":rows}
    if ext == ".pptx":
        from pptx import Presentation
        d = Presentation(p)
        return {"format":"pptx","slides":len(d.slides),"width":d.slide_width,"height":d.slide_height,
                "sample":[{"slide":i+1,"text":"\n".join(s.text for s in slide.shapes if s.has_text_frame)[:2000]}
                          for i,slide in enumerate(d.slides) if i<20]}
    if ext == ".pdf":
        from pypdf import PdfReader
        reader = PdfReader(p)
        if reader.is_encrypted:
            raise ValueError("Encrypted PDF: supply an authorized decrypted copy")
        return {"format":"pdf","pages":len(reader.pages),
                "sample":[{"page":i+1,"text":(reader.pages[i].extract_text() or "")[:2000]}
                          for i in range(min(len(reader.pages),5))]}
    raise ValueError("Supported formats: DOCX, XLSX, CSV, PPTX, PDF")

def preview(path,page,output):
    import pypdfium2 as pdfium
    p=checked_file(path)
    if p.suffix.lower()!=".pdf": raise ValueError("Preview accepts PDF only")
    from pypdf import PdfReader
    if PdfReader(p).is_encrypted: raise ValueError("Encrypted PDF: supply an authorized decrypted copy")
    dest=Path(output)
    if dest.suffix.lower()!=".png": raise ValueError("Preview output must be PNG")
    with pdfium.PdfDocument(str(p)) as document:
        if not 1<=page<=len(document): raise ValueError("Page is out of range")
        pg=document[page-1]
        try:
            width,height=pg.get_size()
            if width<=0 or height<=0: raise ValueError("Invalid page size")
            scale=min(2,1600/max(width,height))
            bitmap=pg.render(scale=scale)
            try:
                # Exclusive output prevents accidentally replacing existing artifacts.
                with dest.open("xb") as f: bitmap.to_pil().save(f,format="PNG")
            finally: bitmap.close()
        finally: pg.close()
    return {"format":"png","page":page,"output":str(dest)}

def check():
    versions={}
    errors=[]
    for line in (ROOT/"requirements.lock").read_text().splitlines():
        if not line or line.startswith("#"): continue
        name,expected=line.split("==",1)
        try: actual=importlib.metadata.version(name)
        except importlib.metadata.PackageNotFoundError: actual=None
        versions[name]=actual
        if actual!=expected: errors.append(name)
    return {"ready":not errors,"versions":versions,"mismatches":errors}

def main():
    parser=argparse.ArgumentParser()
    sub=parser.add_subparsers(dest="command",required=True)
    i=sub.add_parser("inspect");i.add_argument("file")
    p=sub.add_parser("preview");p.add_argument("file");p.add_argument("--page",type=int,default=1);p.add_argument("--output",required=True)
    sub.add_parser("check")
    args=parser.parse_args()
    try:
        result=check() if args.command=="check" else inspect(args.file) if args.command=="inspect" else preview(args.file,args.page,args.output)
        print(json.dumps(result,ensure_ascii=False,indent=2))
        return 1 if args.command=="check" and not result["ready"] else 0
    except (OSError,ValueError,zipfile.BadZipFile,RuntimeError) as error:
        print(f"Office operation failed: {error}",file=sys.stderr)
        return 1
if __name__=="__main__":
    raise SystemExit(main())
