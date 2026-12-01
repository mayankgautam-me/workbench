// Minimal Node typings for the trusted-worker surface; Orca's generated panel TS config
// intentionally does not include @types/node. Keep this scoped to the APIs we call.
declare module 'node:fs/promises' {
  export function realpath(path:string):Promise<string>
  export function stat(path:string):Promise<{isFile():boolean;size:number}>
  export function readFile(path:string,encoding:'utf8'):Promise<string>
  export function mkdtemp(prefix:string):Promise<string>
  export function writeFile(path:string,data:string):Promise<void>
  export function symlink(target:string,path:string):Promise<void>
  export function rm(path:string,options:{recursive:boolean;force:boolean}):Promise<void>
}
declare module 'node:path' { export function join(...paths:string[]):string }
declare module 'node:child_process' {
  export function execFile(file:string,args:string[],options:{cwd:string;timeout:number;maxBuffer:number;encoding:'utf8'},callback:(err:Error|null,stdout:string)=>void):unknown
}

declare module 'node:os' { export function tmpdir():string; export function homedir():string }
