import type { AgentOverview, PodAgent } from '../protocol'

const ink = {working:'#79bafa',done:'#69e0ae',needs:'#ffc477',idle:'#60778c'}
const safe = (s:string)=>s.replace(/[\x00-\x08\x0b\x0c\x0e-\x1f]/g,'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&apos;'})[c]!)
const short=(s:string,n:number)=>safe(s.length>n?s.slice(0,n-1)+'…':s)
const signal=(a:PodAgent)=>a.state==='working'?ink.working:a.state==='done'?ink.done:ink.needs
/** An illustrated workstation with actual reported activity, not an inferred agent roster. */
export function stationArt(a:PodAgent,d:AgentOverview|undefined,show:boolean):string {
 const c=signal(a),working=a.state==='working',waiting=a.state==='waiting'||a.state==='blocked'
 const shell=a.agent==='claude'?'#d5a58b':a.agent==='codex'?'#98c7bf':a.agent==='opencode'?'#a4a9d9':'#a7bdcd'
 const calls=d?.calls??[], current=calls.find(x=>x.state==='in-flight'), last=current??calls[0]??a.tools.at(-1)
 const screen=waiting?'INPUT NEEDED':a.state==='done'?'COMPLETE':last?last.tool.toUpperCase():'PROCESSING'
 const sub=show&&last?.detail?last.detail:working?'LIVE SESSION':waiting?'PAUSED':'STANDBY'
 const child=(d?.delegations??[]).slice(0,3).map((x,i)=>{
  const y=58+i*29, led=x.state==='reported-running'?ink.working:x.state==='reported-complete'?ink.done:x.state==='failed'||!x.childId?ink.needs:ink.idle
  return `<g data-child="${x.childId?'reported':'request'}"><title>${safe(x.label)} · ${x.childId?'Reported child':'Unconfirmed delegation'}</title><path d="M210 105 H228 V${y+9} H247" fill="none" stroke="${led}" stroke-width="1.2" stroke-dasharray="${x.childId?'none':'3 3'}"/><path d="M247 ${y+18}l6 5h32l5-5" fill="#0e1b29" stroke="#3f596d"/><rect x="247" y="${y}" width="38" height="18" rx="3" fill="#152c40" stroke="${led}"/><path d="M252 ${y+5}h13m-13 4h8" stroke="${led}" opacity=".65"/><circle cx="278" cy="${y+9}" r="2.5" fill="${x.childId?led:'none'}" stroke="${led}"/></g>`
 }).join('')
 const tasks=(d?.tasks??[]).slice(0,6).map((t,i)=>{const tc=t.state==='working'?ink.working:t.state==='done'?ink.done:t.state==='blocked'?ink.needs:ink.idle;return `<g data-task="${t.state}"><title>${safe(t.title)}</title><rect x="${34+i*12}" y="146" width="9" height="13" rx="2" fill="${tc}" opacity=".9"/></g>`}).join('')
 const jobs=(d?.jobs??[]).slice(0,3).map((j,i)=>{const jc=j.status==='running'?ink.working:j.status==='done'?ink.done:j.status==='failed'?ink.needs:ink.idle;return `<g data-job="${j.status}"><title>${safe(j.kind)}</title><rect x="249" y="${144+i*10}" width="33" height="8" rx="2" fill="#213a50" stroke="#435a6d"/><circle cx="275" cy="${148+i*10}" r="2" fill="${jc}"/></g>`}).join('')
 return `<svg class="station-art" xmlns="http://www.w3.org/2000/svg" viewBox="0 0 320 205" aria-hidden="true">
 <ellipse cx="160" cy="157" rx="131" ry="30" fill="#080f1c" opacity=".5"/>
 <!-- Physical bay enclosure, intentionally decorative and not a data source. -->
 <path d="M13 130 13 70 154 6 154 66Z" fill="#182c3e" stroke="#4c667b"/>
 <path d="M154 6 307 65 307 125 154 66Z" fill="#101f31" stroke="#4c667b"/>
 <path d="M13 70 154 6 307 65" fill="none" stroke="#8aabc1" stroke-width="1.4"/>
 <path d="M25 73 145 19V59L25 113Z" fill="#0b1725" stroke="#35536a"/>
 <path d="M32 79 139 31 M32 88 139 40 M32 97 139 49" stroke="#436a85" opacity=".38"/>
 <path d="M169 19 292 67V78L169 30Z" fill="#0a1624" stroke="#365467"/>
 <path d="M177 25 284 67" stroke="#70abc8" stroke-width="2" opacity=".65"/>
 <path d="M13 118 154 54 307 114" stroke="#496d85" stroke-dasharray="5 5" opacity=".7" fill="none"/>
 <path d="M13 130 154 66 307 125 168 193 13 140Z" fill="#111e2d" stroke="#35516a"/>
 <path d="M13 130 154 66 307 125 168 184Z" fill="#24394c" stroke="#4b6176"/>
 <path d="M24 132 168 181 296 127" stroke="#8aa8ba" stroke-width="1" stroke-dasharray="3 6" opacity=".4" fill="none"/>
 <path d="M13 130 168 184 307 125 M168 184v9" fill="none" stroke="${c}" stroke-opacity=".5"/>
 <path d="M44 116 199 170 M76 101 230 155 M108 87 260 141 M47 142 187 79 M87 156 226 94 M128 171 266 109" stroke="#567388" opacity=".27" fill="none"/>
 <path d="M78 98 78 132 86 136 86 102 M204 117v29l8-4v-29" fill="#0e1b29" stroke="#476176" stroke-width="2"/>
 <path d="M67 88 131 58 231 97 166 129 67 96Z" fill="#16283b" stroke="#678095"/>
 <path d="M67 88 131 58 231 97 166 121Z" fill="#526b7c" stroke="#8298a8"/>
 <path d="M67 88 166 121 231 97" stroke="#c1d1dc" stroke-opacity=".6" fill="none"/>
 <path d="M73 94 166 126 226 103" stroke="${c}" stroke-opacity=".5" fill="none"/>
 <!-- A small desk terminal and control pad. -->
 <path d="M79 84 95 77 110 83 94 91Z" fill="#1c3043" stroke="#a2b8c7"/>
 <path d="M84 84 95 80 103 83 94 87Z" fill="${c}" opacity=".65"/>
 <path d="M148 89 163 82 181 89 166 97Z" fill="#1a293a" stroke="#93a9b8"/>
 <path d="M165 90V78" stroke="#98aabd" stroke-width="5"/>
 <rect x="120" y="38" width="92" height="45" rx="5" fill="#0b1522" stroke="#8198ac" stroke-width="2"/>
 <rect x="125" y="43" width="82" height="35" rx="2" fill="#142c40"/>
 <path d="M128 74h75" stroke="${c}" opacity=".55"/>
 <text x="130" y="55" fill="${c}" font-size="8" font-family="monospace" font-weight="bold">${short(screen,15)}</text>
 <text x="130" y="65" fill="#b3c7d9" font-size="6.7" font-family="monospace">${short(sub,20)}</text>
 <path class="${working?'ops-scanning':''}" d="M130 71h28" stroke="${c}" stroke-width="2" stroke-linecap="round"/>
 <path d="M153 100 177 89 201 98 176 110Z" fill="#24384b" stroke="#b2c3d0"/>
 <path d="M160 98l23 8m-17-10 23 8m-17-10 23 8" stroke="#8297a8" stroke-width="1"/>
 <ellipse cx="122" cy="129" rx="31" ry="11" fill="#0c1726" opacity=".7"/>
 <path d="M106 139v10m32-14v10" stroke="#7891a7" stroke-width="4" stroke-linecap="round"/>
 <path d="M100 104 Q95 124 107 138 L139 140 Q146 125 138 108Z" fill="#263b50" stroke="#57748a" stroke-width="2"/>
 <path d="M111 101 Q119 94 132 101 L140 124 Q125 135 107 124Z" fill="${shell}" stroke="#d3e0eb"/>
 <path d="M113 121l-9 8" stroke="${shell}" stroke-width="7" stroke-linecap="round"/>
 <path class="${working?'ops-arm':''}" d="${waiting?'M133 117l12-13 5-15':a.state==='done'?'M133 117l-1 13':'M133 117l15-15'}" fill="none" stroke="${shell}" stroke-width="7" stroke-linecap="round"/>
 <g class="${working?'ops-bob':''}"><rect x="103" y="73" width="37" height="30" rx="11" fill="${shell}" stroke="#e2edf4" stroke-width="1.5"/><rect x="110" y="80" width="28" height="15" rx="5" fill="#122b40"/><path d="${a.state==='done'?'M116 87l2-2 3 2m6 0 2-2 3 2':'M116 87h5m6 0h5'}" fill="none" stroke="${c}" stroke-width="3" stroke-linecap="round"/><path d="M121 73v-6" stroke="#c2d5e4" stroke-width="2"/><circle cx="121" cy="65" r="3" fill="${c}"/></g>
 <g><path d="M224 90v-26" stroke="#8296a7" stroke-width="3"/><circle class="${waiting||working?'ops-beacon':''}" cx="224" cy="60" r="10" fill="${c}" opacity=".18"/><circle cx="224" cy="60" r="4.5" fill="${c}"/></g>
 ${child}${tasks}${jobs}
 ${(d?.tasks.length??0)>6?'<text x="110" y="156" font-size="8" fill="#c4d8e8">+</text>':''}
 ${(d?.delegations.length??0)>3?'<text x="289" y="120" font-size="9" fill="#c4d8e8">+</text>':''}
 ${(d?.jobs.length??0)>3?'<text x="289" y="172" font-size="9" fill="#c4d8e8">+</text>':''}
 </svg>`
}
