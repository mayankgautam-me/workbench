import { assert, test } from 'orca/testing'
import { parseExecutionMetrics } from './execution'
test('execution metrics whitelist providers and event counts without accepting strings or metadata',()=>{
 const result=parseExecutionMetrics({schema:1,providers:{claude:{at:42,last:'tool_after',counts:{tool_before:3,tool_after:2,secret:'redacted',child_start:-1}},unknown:{at:42,counts:{tool_after:3}},codex:{at:30,last:'secret',counts:{turn_end:1,tool_after:'5'}}}})
 assert.deepEqual(result,[{provider:'claude',at:42,last:'tool_after',counts:{tool_before:3,tool_after:2}},{provider:'codex',at:30,last:null,counts:{turn_end:1}}])
 assert.deepEqual(parseExecutionMetrics({schema:2,providers:{}}),[])
})
