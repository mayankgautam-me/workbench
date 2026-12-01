// Orthogonal, lane-based routing shared by dependency edges and moving agents.
// Distances are in logical SVG pixels; the drawing is never shrunk to fit an overcrowded graph.
export const CARD_CLEARANCE = 22
export const LINE_SPACING = 16
export const CROSSING_CLEARANCE = 15
export type Point = [number, number]
export type Box = { x: number; y: number; w: number; h: number; row: number }
export type Connection = { id: string; from: string; to: string; kind: 'dependency' | 'trail' }
export type RoutedConnection = Connection & { points: Point[] }
type Port = { key: string; card: string; gap: number; idealCard: string }
type Edge = Connection & { upper: string; lower: string; reversed: boolean; firstGap: number; lastGap: number; side: 'left' | 'right' | null; sideIndex: number }
export type ConnectionPlan = {
  width: number; padLeft: number; padRight: number; boxes: Map<string, Box>;
  gapAfter: (row: number) => number; bottomPadding: (row: number) => number;
  routes: () => RoutedConnection[]
}

/** Every edge has independent ports, horizontal lanes and (for long skips) a side lane.
 * Ports sharing a gap are allocated on one global lattice, not separately per card, so
 * overlapping vertical runs from opposite rows can never coincide or squeeze together.
 */
export function planConnections(rows: readonly (readonly string[])[], connections: readonly Connection[], requestedWidth: number, minCardWidth: number, gapX: number, padding: number): ConnectionPlan {
  const rowOf = new Map<string, number>(), centerOf = new Map<string, number>()
  rows.forEach((row,r)=>row.forEach((id,i)=>{rowOf.set(id,r);centerOf.set(id,(i+.5)/row.length)}))
  const edges:Edge[]=[];let left=0,right=0
  const lanes=rows.map(()=>[] as string[]), ports=rows.map(()=>[] as Port[])
  const ids=new Set<string>()
  for(const c of connections){
    const f=rowOf.get(c.from),t=rowOf.get(c.to)
    if(f===undefined||t===undefined||c.from===c.to||ids.has(c.id))continue
    ids.add(c.id)
    const reversed=f>t,upper=reversed?c.to:c.from,lower=reversed?c.from:c.to
    const firstGap=Math.min(f,t),lastGap=f===t?firstGap:Math.max(f,t)-1
    let side:Edge['side']=null,sideIndex=0
    if(lastGap>firstGap){
      const center=((centerOf.get(upper)??.5)+(centerOf.get(lower)??.5))/2
      // Prefer the nearest outside edge; break central ties toward the less crowded margin.
      side=center<.42?'left':center>.58?'right':left<=right?'left':'right'
      sideIndex=side==='left'?left++:right++
    }
    const e={...c,upper,lower,reversed,firstGap,lastGap,side,sideIndex};edges.push(e)
    lanes[firstGap].push(c.id);if(lastGap!==firstGap)lanes[lastGap].push(c.id)
    ports[firstGap].push({key:`${c.id}:a`,card:upper,gap:firstGap,idealCard:lower})
    ports[lastGap].push({key:`${c.id}:b`,card:lower,gap:lastGap,idealCard:upper})
  }
  const margin=(count:number)=>count?padding+CARD_CLEARANCE+LINE_SPACING*(count-1):padding
  const padLeft=margin(left),padRight=margin(right)
  const maxCols=Math.max(1,...rows.map(r=>r.length))
  let width=Math.max(requestedWidth,padLeft+padRight+maxCols*minCardWidth+(maxCols-1)*gapX)
  const boxes=new Map<string,Box>(), assigned=new Map<string,number>()
  const maxPorts=Math.max(0,...ports.map(p=>p.length))
  // This upper bound gives every card enough lattice slots for every port in a gap. It is
  // only needed for extremely dense graphs; common graphs retain their requested width.
  const guaranteed=padLeft+padRight+maxCols*Math.max(minCardWidth,2*CARD_CLEARANCE+(maxPorts+2)*LINE_SPACING)+(maxCols-1)*gapX
  const place=()=>{
    boxes.clear();assigned.clear()
    rows.forEach((row,r)=>{const w=Math.floor((width-padLeft-padRight-(row.length-1)*gapX)/row.length);row.forEach((id,i)=>boxes.set(id,{x:padLeft+i*(w+gapX),y:0,w,h:0,row:r}))})
    for(const gap of ports){
      const ranges=gap.map(p=>{const b=boxes.get(p.card)!,other=boxes.get(p.idealCard)!;return{p,lo:Math.ceil((b.x+CARD_CLEARANCE)/LINE_SPACING),hi:Math.floor((b.x+b.w-CARD_CLEARANCE)/LINE_SPACING),ideal:Math.round((other.x+other.w/2)/LINE_SPACING)}})
        .sort((a,b)=>a.hi-b.hi||a.lo-b.lo||a.ideal-b.ideal)
      const used=new Set<number>()
      // Earliest-deadline, first-free matching is complete for intervals on a lattice.
      for(const r of ranges){let slot=r.lo;while(slot<=r.hi&&used.has(slot))slot++;if(slot>r.hi)return false;used.add(slot);assigned.set(r.p.key,slot*LINE_SPACING)}
      // Move each port toward its opposite card where a free slot exists. Moving to a
      // free slot cannot invalidate the matching and gives short, centered connections.
      for(const r of ranges){const old=assigned.get(r.p.key)!/LINE_SPACING;used.delete(old);const target=Math.max(r.lo,Math.min(r.hi,r.ideal));let chosen=old
        for(let d=0;d<=Math.max(target-r.lo,r.hi-target);d++){const a=target-d,b=target+d;if(a>=r.lo&&!used.has(a)){chosen=a;break}if(b<=r.hi&&!used.has(b)){chosen=b;break}}
        used.add(chosen);assigned.set(r.p.key,chosen*LINE_SPACING)
      }
    }
    return true
  }
  while(!place()){
    if(width>=guaranteed)throw new Error('Cannot allocate separated project-map ports')
    width=Math.min(guaranteed,Math.ceil(width*1.25+LINE_SPACING))
  }
  const gapAfter=(row:number)=>2*CARD_CLEARANCE+Math.max(0,(lanes[row]?.length??0)-1)*LINE_SPACING
  const bottomPadding=(row:number)=>lanes[row]?.length?CARD_CLEARANCE+(lanes[row].length-1)*LINE_SPACING+CARD_CLEARANCE:padding
  const trackY=(row:number,id:string)=>{const b=boxes.get(rows[row][0])!;return b.y+b.h+CARD_CLEARANCE+LINE_SPACING*lanes[row].indexOf(id)}
  const routes=():RoutedConnection[]=>edges.map(e=>{
    const f=boxes.get(e.upper)!,t=boxes.get(e.lower)!,x1=assigned.get(`${e.id}:a`)!,x2=assigned.get(`${e.id}:b`)!
    const y1=f.y+f.h,y2=f.row===t.row?t.y+t.h:t.y,first=trackY(e.firstGap,e.id)
    let points:Point[]
    if(e.side){const side=e.side==='left'?padLeft-CARD_CLEARANCE-e.sideIndex*LINE_SPACING:width-padRight+CARD_CLEARANCE+e.sideIndex*LINE_SPACING;const last=trackY(e.lastGap,e.id);points=[[x1,y1],[x1,first],[side,first],[side,last],[x2,last],[x2,y2]]}
    else points=[[x1,y1],[x1,first],[x2,first],[x2,y2]]
    return {id:e.id,from:e.from,to:e.to,kind:e.kind,points:e.reversed?points.reverse():points}
  })
  return {width,padLeft,padRight,boxes,gapAfter,bottomPadding,routes}
}

/** A perpendicular crossing is sometimes topologically unavoidable. Cut a small gap in
 * the lower-priority/earlier wire at the crossing, without erasing the background grid.
 * Each path remains individually traceable; parallel lines never need a crossing mask.
 */
export function crossingCuts(routes: readonly RoutedConnection[]): Map<string,Point[]> {
  type Segment={route:number;constant:number;lo:number;hi:number}
  const horizontal:Segment[]=[],vertical:Segment[]=[]
  routes.forEach((route,idx)=>{for(let i=1;i<route.points.length;i++){const [x,y]=route.points[i-1],[u,v]=route.points[i];if(x===u&&y!==v)vertical.push({route:idx,constant:x,lo:Math.min(y,v),hi:Math.max(y,v)});else if(y===v&&x!==u)horizontal.push({route:idx,constant:y,lo:Math.min(x,u),hi:Math.max(x,u)})}})
  horizontal.sort((a,b)=>a.constant-b.constant)
  const cuts=new Map<string,Point[]>(),seen=new Set<string>()
  const lower=(y:number)=>{let lo=0,hi=horizontal.length;while(lo<hi){const m=(lo+hi)>>1;if(horizontal[m].constant<y)lo=m+1;else hi=m}return lo}
  for(const v of vertical){for(let i=lower(v.lo);i<horizontal.length&&horizontal[i].constant<=v.hi;i++){
    const h=horizontal[i];if(h.route===v.route||v.constant<h.lo||v.constant>h.hi)continue
    const earlier=routes[Math.min(h.route,v.route)].id,key=JSON.stringify([earlier,v.constant,h.constant]);if(seen.has(key))continue;seen.add(key)
    const a=cuts.get(earlier)??[];a.push([v.constant,h.constant]);cuts.set(earlier,a)
  }}
  return cuts
}
