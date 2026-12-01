// Only the root PLAN.md and the names returned by read-only git ls-files are read.
// Worker-only. The browser panel receives parsed data, not filesystem access.
import { realpath, stat, readFile } from 'node:fs/promises'
import { execFile } from 'node:child_process'
import { join } from 'node:path'
import type { Area } from './types'
import { lintPlan, matchesGlob, parsePlan, UNPLANNED_AREA, type PlanProblem } from './core'

const MAX_PLAN = 256 * 1024
const MAX_COMPONENTS = 80
const GIT_CACHE_MS = 15_000
export type PlanResult = { status: 'ready' | 'missing' | 'invalid' | 'unavailable'; note?: string; root: string; areas: Area[]; problems: PlanProblem[] }
const fail = (status: PlanResult['status'], root: string, note: string, problems: PlanProblem[] = []): PlanResult => ({status,root,note,areas:[],problems})
function fileNames(root: string): Promise<string[] | undefined> {
  return new Promise(resolve=>execFile('git',['ls-files','-z','-co','--exclude-standard'],{cwd:root,timeout:5000,maxBuffer:2*1024*1024,encoding:'utf8'},(err,out)=>resolve(err?undefined:[...new Set(out.split('\0').filter((f:string)=>f&&!f.startsWith('.claude/')))])))
}
export class PlanReader {
  private git = new Map<string,{at:number;files:string[]|undefined}>()
  async read(path:string): Promise<PlanResult> {
    let root:string
    try{root=await realpath(path)}catch{return fail('unavailable',path,'This workspace folder is unavailable on the local host.')}
    let text:string
    try{
      const plan=join(root,'PLAN.md'), resolved=await realpath(plan)
      if(resolved!==plan) return fail('unavailable',root,'PLAN.md is a symlink; only a regular root plan is read.')
      const info=await stat(plan)
      if(!info.isFile()||info.size>MAX_PLAN)return fail('invalid',root,'PLAN.md must be a regular file of at most 256 KiB.')
      text=await readFile(plan,'utf8')
    }catch(error){return (error as {code?:string}).code==='ENOENT'?fail('missing',root,'No root PLAN.md. Create one using the Workbench project-map format.'):fail('unavailable',root,'PLAN.md could not be read.')}
    const parsed=parsePlan(text), seen=new Set<string>()
    const areas=parsed.filter(a=>{if(seen.has(a.path)||a.path===UNPLANNED_AREA)return false;seen.add(a.path);return true}).slice(0,MAX_COMPONENTS)
    if(!areas.length)return fail('invalid',root,'PLAN.md has no component headings of the form ## Name {#id}.',lintPlan(text).slice(0,100))
    let cached=this.git.get(root)
    if(!cached||Date.now()-cached.at>GIT_CACHE_MS){cached={at:Date.now(),files:await fileNames(root)};this.git.set(root,cached);if(this.git.size>32)this.git.delete(this.git.keys().next().value!)}
    const files=cached.files
    // First matching component owns a file, just as live tool attribution does.
    if(files){let unclaimed=0; for(const f of files){const a=areas.find(c=>(c.globs??[]).some(g=>matchesGlob(g,f)));if(a)a.files++;else unclaimed++}if(unclaimed)areas.push({path:UNPLANNED_AREA,title:'Unplanned files',files:unclaimed})}
    const problems=lintPlan(text,files).slice(0,100)
    if(parsed.length>MAX_COMPONENTS)problems.unshift({line:1,level:'note',text:`Only the first ${MAX_COMPONENTS} components are shown.`})
    // Keep the panel request bounded even for large plans; counts still reflect the whole plan.
    let budget=250
    for(const a of areas){if(a.taskList){a.taskList=a.taskList.slice(0,budget).map(t=>({...t,text:t.text.slice(0,500)}));budget-=a.taskList.length}if(a.title)a.title=a.title.slice(0,180);if(a.tech)a.tech=a.tech.slice(0,180);a.globs=a.globs?.slice(0,150);a.needs=a.needs?.slice(0,80)}
    return {status:'ready',root,areas,problems}
  }
}
