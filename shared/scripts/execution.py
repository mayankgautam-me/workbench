#!/usr/bin/env python3
"""Install narrowly-scoped lifecycle and read-only MCP adapters. Backup existing config."""
import argparse
import copy
from datetime import datetime
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT=Path(__file__).resolve().parents[1]
HOME=Path.home()
BACKUP=HOME/".workbench-backup"/("execution-"+datetime.now().strftime("%Y%m%d-%H%M%S")+"-"+str(os.getpid()))
CLAUDE=Path(os.environ.get("CLAUDE_CONFIG_DIR",str(HOME/".claude")))
CODEX=Path(os.environ.get("CODEX_HOME",str(HOME/".codex")))
GEMINI=HOME/".gemini"
COPILOT=Path(os.environ.get("COPILOT_HOME",str(HOME/".copilot")))
OPENCODE=Path(os.environ.get("XDG_CONFIG_HOME",str(HOME/".config")))/"opencode"
NAME="workbench"
EVENTS={
 "claude":{"SessionStart":"session_start","SessionEnd":"session_end","UserPromptSubmit":"turn_start","Stop":"turn_end","PreToolUse":"tool_before","PostToolUse":"tool_after","PostToolUseFailure":"tool_error","SubagentStart":"child_start","SubagentStop":"child_end"},
 "codex":{"SessionStart":"session_start","SessionEnd":"session_end","UserPromptSubmit":"turn_start","Stop":"turn_end","PreToolUse":"tool_before","PostToolUse":"tool_after","SubagentStart":"child_start","SubagentStop":"child_end","Interrupt":"interrupt"},
 "gemini":{"SessionStart":"session_start","SessionEnd":"session_end","BeforeAgent":"turn_start","AfterAgent":"turn_end","BeforeTool":"tool_before","AfterTool":"tool_after"},
 "copilot":{"sessionStart":"session_start","sessionEnd":"session_end","userPromptSubmitted":"turn_start","agentStop":"turn_end","preToolUse":"tool_before","postToolUse":"tool_after","subagentStop":"child_end"},
}
def read(path):
    if not path.exists(): return {}
    data=json.loads(path.read_text())
    if not isinstance(data,dict): raise ValueError("Expected JSON object")
    return data
def write(path,data,old):
    if data==old and path.exists(): return
    if path.exists():
        if not path.is_relative_to(HOME): raise ValueError("Config outside home; not replacing")
        backup=BACKUP/path.relative_to(HOME)
        backup.parent.mkdir(parents=True,exist_ok=True,mode=0o700)
        shutil.copy2(path,backup); backup.chmod(0o600)
    target=path.resolve()
    target.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.NamedTemporaryFile(mode="w",dir=target.parent,delete=False) as f:
        json.dump(data,f,indent=2,ensure_ascii=False);f.write("\n");tmp=Path(f.name)
    tmp.chmod(0o600)
    os.replace(tmp,target)
def edit(path,update,apply):
    original=read(path); new=copy.deepcopy(original); update(new)
    matches=path.exists() and new==original
    if apply: write(path,new,original)
    return matches or apply
def command(provider,event):
    return f'python3 "$HOME/.workbench/shared/hooks/observe.py" {provider} {event}'
def hooks(data,provider):
    groups=data.setdefault("hooks",{})
    for name,event in EVENTS[provider].items():
        handlers=groups.setdefault(name,[])
        entry={"type":"command","command":command(provider,event),"timeout":3}
        if provider=="gemini": entry.update({"name":"workbench-"+event,"timeout":3000})
        group={"hooks":[entry]}
        if group not in handlers:
            # Only replace our exact command if a previous managed definition exists.
            if not any(any(h.get("command")==entry["command"] for h in g.get("hooks",[]) if isinstance(h,dict)) for g in handlers if isinstance(g,dict)):
                handlers.append(group)
def copilot_hooks(data):
    data.setdefault("version",1)
    groups=data.setdefault("hooks",{})
    for name,event in EVENTS["copilot"].items():
        entry={"type":"command","bash":command("copilot",event),"timeoutSec":2}
        if entry not in groups.setdefault(name,[]): groups[name].append(entry)
def server_entry():
    return {"command":"python3","args":[str(ROOT/"mcp/server.py")]}
def add_server(d,key,entry):
    servers=d.setdefault(key,{})
    if NAME in servers and servers[NAME]!=entry: raise ValueError("Existing workbench MCP server differs; kept unchanged")
    servers[NAME]=entry
def gemini_config(d):
    hooks(d,"gemini")
    add_server(d,"mcpServers",server_entry())
def copilot_mcp(d):
    add_server(d,"mcpServers",{"type":"local",**server_entry(),"tools":["capabilities","role","workflow"]})
def opencode_config(d):
    mcp=d.setdefault("mcp",{})
    if any(isinstance(v,dict) and "type" in v for k,v in mcp.items() if k!="servers"):
        raise ValueError("Existing OpenCode V1 MCP configuration; use native CLI when installed")
    add_server(mcp,"servers",{"type":"local","command":["python3",str(ROOT/"mcp/server.py")],"codemode":False})
def mcp_cli(provider,apply):
    cli=shutil.which(provider)
    if not cli:return "CLI missing"
    get=subprocess.run([cli,"mcp","get",NAME]+(["--json"] if provider=="codex" else []),capture_output=True,text=True,timeout=15)
    if get.returncode==0:
        expected=str(ROOT/"mcp/server.py")
        if provider=="codex":
            try:
                transport=json.loads(get.stdout).get("transport",{})
                matches=transport.get("command")=="python3" and transport.get("args")==[expected]
            except (ValueError,TypeError,AttributeError): matches=False
        else:
            matches=expected in get.stdout and "User config" in get.stdout and "Command: python3" in get.stdout
        return "configured (existing; native approval applies)" if matches else "needs review: existing workbench server differs; kept unchanged"
    if not apply:return "not configured"
    args=[cli,"mcp","add"]
    if provider=="claude":args+=["--scope","user"]
    args += [NAME,"--","python3",str(ROOT/"mcp/server.py")]
    result=subprocess.run(args,capture_output=True,text=True,timeout=20)
    return "configured" if result.returncode==0 else "registration failed"
def plugin_link(apply):
    dest=OPENCODE/"plugins/workbench-lifecycle.ts";source=ROOT/"hooks/opencode.ts"
    if dest.exists() or dest.is_symlink():
        return dest.is_symlink() and dest.resolve()==source
    if apply:
        dest.parent.mkdir(parents=True,exist_ok=True);dest.symlink_to(source)
    return apply
def run(apply):
    out={}
    specs=[("claude",CLAUDE/"settings.json",lambda d:hooks(d,"claude")),
           ("codex",CODEX/"hooks.json",lambda d:hooks(d,"codex")),
           ("gemini",GEMINI/"settings.json",gemini_config),
           ("copilot",COPILOT/"hooks/workbench.json",copilot_hooks),
           ("copilot-mcp",COPILOT/"mcp-config.json",copilot_mcp),
           ("opencode",OPENCODE/"opencode.json",opencode_config)]
    for name,path,fn in specs:
        try:
            if name=="opencode" and (OPENCODE/"opencode.jsonc").exists():
                raise ValueError("Existing JSONC config; not overwritten")
            out[name]= "configured" if edit(path,fn,apply) else "missing or drift"
        except (ValueError,OSError,TypeError,KeyError,AttributeError) as e:
            out[name]="needs review: "+str(e)
    out["opencode-hooks"]="configured" if plugin_link(apply) else "missing or conflict"
    for p in ("claude","codex"):
        try: out[p+"-mcp"]=mcp_cli(p,apply)
        except (OSError,subprocess.TimeoutExpired):out[p+"-mcp"]="unavailable"
    cap=json.loads((ROOT/"capabilities.json").read_text())
    return {"providers":{k:{**v,"installed":bool(shutil.which(v["cli"]))} for k,v in cap["providers"].items()},"orcaInstalled":bool(shutil.which("orca")),"officeEnvironmentPresent":(HOME/".local/share/workbench/office-venv/bin/python").is_file(),"adapters":out,"note":"Configured is not runtime verification; restart clients and review native hook permissions."}

if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("mode",choices=["apply","check","handoff"])
    parser.add_argument("--dest",type=Path)
    args=parser.parse_args()
    if args.mode=="handoff":
        if args.dest is None: parser.error("handoff requires --dest")
        try:
            with args.dest.open("x") as output:
                output.write((ROOT/"workflows/HANDOFF.template.md").read_text())
        except FileExistsError: parser.error("Destination exists; not overwritten")
        print("Handoff template created; fill only the approved project context.")
        sys.exit(0)
    result=run(args.mode=="apply")
    print(json.dumps(result,indent=2))
    if any(not value.startswith("configured") and value != "CLI missing" for value in result["adapters"].values()): sys.exit(1)
