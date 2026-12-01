import { assert, test } from 'orca/testing'
import { CARD_CLEARANCE, LINE_SPACING, planConnections, crossingCuts, type Box, type Connection, type Point, type RoutedConnection } from './routing'
type Segment={a:Point;b:Point;route:string;index:number;horizontal:boolean}
const dep=(id:string,from:string,to:string):Connection=>({id,from,to,kind:'dependency'})
const trail=(id:string,from:string,to:string):Connection=>({id,from,to,kind:'trail'})
function geometry(rows:string[][],edges:Connection[],width:number){
 const layout=planConnections(rows,edges,width,170,44,14);let y=14
 rows.forEach((row,r)=>{for(const id of row){const b=layout.boxes.get(id)!;b.y=y;b.h=100}y+=100+layout.gapAfter(r)})
 return {layout,routes:layout.routes()}
}
function segments(routes:RoutedConnection[]):Segment[]{return routes.flatMap(r=>r.points.slice(1).map((b,i)=>({a:r.points[i],b,route:r.id,index:i,horizontal:r.points[i][1]===b[1]})).filter(s=>s.a[0]!==s.b[0]||s.a[1]!==s.b[1]))}
function distance(s:Segment,b:Box):number{
 const loX=Math.min(s.a[0],s.b[0]),hiX=Math.max(s.a[0],s.b[0]),loY=Math.min(s.a[1],s.b[1]),hiY=Math.max(s.a[1],s.b[1]);return Math.hypot(Math.max(0,b.x-hiX,loX-b.x-b.w),Math.max(0,b.y-hiY,loY-b.y-b.h))
}
function verifyClearance(boxes:Map<string,Box>,routes:RoutedConnection[]){
 const all=segments(routes),byId=new Map(routes.map(r=>[r.id,r]))
 for(const s of all){const r=byId.get(s.route)!;for(const [id,b] of boxes){if(id===r.from&&s.index===0||id===r.to&&s.index===r.points.length-2)continue;assert.ok(distance(s,b)>=CARD_CLEARANCE-0.001,`${s.route} segment ${s.index} too near ${id}: ${distance(s,b)}`)}}
 for(let i=0;i<all.length;i++)for(let j=i+1;j<all.length;j++){
  const a=all[i],b=all[j];if(a.route===b.route||a.horizontal!==b.horizontal)continue
  const along=a.horizontal?0:1,across=1-along,alo=Math.min(a.a[along],a.b[along]),ahi=Math.max(a.a[along],a.b[along]),blo=Math.min(b.a[along],b.b[along]),bhi=Math.max(b.a[along],b.b[along]);if(Math.max(alo,blo)>=Math.min(ahi,bhi))continue
  assert.ok(Math.abs(a.a[across]-b.a[across])>=LINE_SPACING-0.001,`${a.route} and ${b.route} share a parallel track`)
 }
}
test('mixed dependency and agent routes keep independent lanes, ports and card clearance',()=>{
 const rows=[['a','b','c'],['d','e'],['f','g'],['h']]
 const edges=[dep('1','a','d'),dep('2','a','e'),dep('3','b','d'),dep('4','a','h'),dep('5','c','f'),dep('6','d','e'),dep('7','g','a'),trail('8','a','h'),trail('9','a','h'),trail('10','e','b'),trail('11','h','c')]
 const {layout,routes}=geometry(rows,edges,900);assert.equal(routes.length,edges.length);verifyClearance(layout.boxes,routes)
 const reverse=routes.find(r=>r.id==='7')!,g=layout.boxes.get('g')!,a=layout.boxes.get('a')!;assert.equal(reverse.points[0][1],g.y);assert.equal(reverse.points.at(-1)?.[1],a.y+a.h)
 const first=routes.find(r=>r.id==='1')!,second=routes.find(r=>r.id==='2')!;assert.ok(Math.abs(first.points[0][0]-second.points[0][0])>=LINE_SPACING)
})
test('dense connections grow the drawing rather than squeezing ports',()=>{
 const {layout,routes}=geometry([['a'],['b']],Array.from({length:24},(_,i)=>trail(`t${i}`,'a','b')),280)
 assert.ok(layout.width>280);assert.equal(routes.length,24);verifyClearance(layout.boxes,routes)
})
test('perpendicular crossings cut the earlier line without creating false joins',()=>{
 const routes:RoutedConnection[]=[{...dep('horizontal','a','b'),points:[[0,40],[100,40]]},{...trail('vertical','c','d'),points:[[50,0],[50,80]]}]
 assert.deepEqual(crossingCuts(routes).get('horizontal'),[[50,40]]);assert.equal(crossingCuts(routes).has('vertical'),false)
})
