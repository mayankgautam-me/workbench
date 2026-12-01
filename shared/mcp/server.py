#!/usr/bin/env python3
"""Local, read-only MCP stdio server; no network, shell or arbitrary file reads."""
import json
from pathlib import Path
import shutil
import sys

ROOT = Path(__file__).resolve().parents[1]
ROLES = ("developer", "architect", "reviewer", "researcher", "tester")
TOOLS = [
    {"name":"capabilities","description":"List shared capabilities and locally installed provider CLIs.","inputSchema":{"type":"object","properties":{},"additionalProperties":False}},
    {"name":"role","description":"Read an approved shared development role.","inputSchema":{"type":"object","properties":{"name":{"type":"string","enum":list(ROLES)}},"required":["name"],"additionalProperties":False}},
    {"name":"workflow","description":"Read shared orchestration or handoff guidance.","inputSchema":{"type":"object","properties":{"name":{"type":"string","enum":["orchestration","handoff"]}},"required":["name"],"additionalProperties":False}},
]
for tool in TOOLS:
    tool["annotations"]={"readOnlyHint":True,"destructiveHint":False,"idempotentHint":True,"openWorldHint":False}

def call(name, args):
    if name == "capabilities" and not args:
        data=json.loads((ROOT/"capabilities.json").read_text())
        for provider in data["providers"].values():
            provider["installed"]=bool(shutil.which(provider["cli"]))
        data["orcaInstalled"]=bool(shutil.which("orca"))
        data["officeEnvironmentPresent"]=(Path.home()/".local/share/workbench/office-venv/bin/python").is_file()
        return json.dumps(data,indent=2)
    if name == "role" and args.get("name") in ROLES and len(args)==1:
        return (ROOT/"roles"/(args["name"]+".md")).read_text()
    if name == "workflow" and args.get("name") in ("orchestration","handoff") and len(args)==1:
        return (ROOT/"workflows"/("orchestration.md" if args["name"]=="orchestration" else "HANDOFF.template.md")).read_text()
    raise ValueError("Unknown tool or invalid arguments")

def handle(req):
    if not isinstance(req,dict) or req.get("jsonrpc")!="2.0":
        return {"jsonrpc":"2.0","id":None,"error":{"code":-32600,"message":"Invalid request"}}
    if "id" not in req:
        return None
    ident=req["id"]; method=req.get("method"); params=req.get("params",{})
    response={"jsonrpc":"2.0","id":ident}
    if method=="initialize":
        supported=("2024-11-05","2025-03-26","2025-06-18","2025-11-25")
        version=params.get("protocolVersion")
        result={"protocolVersion":version if version in supported else supported[-1],"capabilities":{"tools":{}},"serverInfo":{"name":"workbench","version":"1.0.0"}}
    elif method=="ping": result={}
    elif method=="tools/list": result={"tools":TOOLS}
    elif method=="tools/call":
        try:
            text=call(params.get("name"),params.get("arguments",{}))
            result={"content":[{"type":"text","text":text}],"isError":False}
        except (ValueError,TypeError,AttributeError):
            result={"content":[{"type":"text","text":"Invalid tool or arguments"}],"isError":True}
    else:
        return {**response,"error":{"code":-32601,"message":"Method not found"}}
    return {**response,"result":result}

if __name__=="__main__":
    for line in sys.stdin:
        try:
            if len(line)>65536: continue
            answer=handle(json.loads(line))
            if answer is not None: print(json.dumps(answer),flush=True)
        except (ValueError,TypeError,AttributeError):
            print(json.dumps({"jsonrpc":"2.0","id":None,"error":{"code":-32700,"message":"Invalid request"}}),flush=True)
