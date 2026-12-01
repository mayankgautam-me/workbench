// Local Workbench aggregate metrics are advisory; they do not identify agents or sessions.
import { readFile, stat } from 'node:fs/promises'
import { homedir } from 'node:os'
import { join } from 'node:path'
import type { ExecutionMetrics } from '../protocol'
const providers=['claude','codex','gemini','opencode','copilot'] as const
const events=['session_start','session_end','turn_start','turn_end','tool_before','tool_after','tool_error','child_start','child_end','interrupt'] as const
export function parseExecutionMetrics(input:unknown):ExecutionMetrics[]{
 if(!input||typeof input!=='object')return []
 const state=input as {schema?:unknown;providers?:Record<string,unknown>}
 if(state.schema!==1||!state.providers||typeof state.providers!=='object')return []
 const result:ExecutionMetrics[]=[]
 for(const provider of providers){
  const raw=state.providers[provider] as {counts?:Record<string,unknown>;at?:unknown;last?:unknown}|undefined
  if(!raw||typeof raw!=='object'||!raw.counts||typeof raw.counts!=='object'||typeof raw.at!=='number'||!Number.isFinite(raw.at)||raw.at<0)continue
  const counts:ExecutionMetrics['counts']={}
  for(const event of events){const n=raw.counts[event];if(typeof n==='number'&&Number.isSafeInteger(n)&&n>=0)counts[event]=Math.min(n,2147483647)}
  const last=events.find(e=>e===raw.last)
  result.push({provider,counts,at:raw.at,last:last??null})
 }
 return result
}
export async function readExecutionMetrics():Promise<ExecutionMetrics[]>{
 try{
  const file=join(homedir(),'.local','state','workbench','execution.json')
  const info=await stat(file)
  if(!info.isFile()||info.size>65536)return []
  const raw=await readFile(file,'utf8');if(raw.length>65536)return []
  return parseExecutionMetrics(JSON.parse(raw))
 }catch{return []}
}
