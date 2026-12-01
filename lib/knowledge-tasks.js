import {githubBudget,createMemoryBudget} from './github-budget.js';
// Per-process record of GitHub's own quota (no count of our own; the shared budget counts).
export const processQuota=createMemoryBudget({budget:1e9});
// Public, explicitly allowlisted engineering metadata. No tokens, bodies, author
// identities, comments, business data or user-controlled URLs are collected.
const definitions=[
 ['nexus','hdnkabour-gif/nexus','issues',5,'Cross-session coordination','coordinator'],
 ['nexus','hdnkabour-gif/nexus','issues',10,'Authentication review','independent-reviewer'],
 ['nexus','hdnkabour-gif/nexus','issues',11,'Read-only provider integration','executor'],
 ['nexus','hdnkabour-gif/nexus','issues',13,'Recovery evidence','executor'],
 ['nexus','hdnkabour-gif/nexus','pulls',29,'Knowledge Center V1','executor'],
 ['nexus','hdnkabour-gif/nexus','pulls',30,'Knowledge Center V2','executor'],
 ['nexus','hdnkabour-gif/nexus','issues',14,'Evidence-grounded provider gateway','executor'],
 ['pneu-mouhim','hdnkabour-gif/Pneumatiques-MOUHIM','pulls',31,'Durable private documents','executor'],
 ['pneu-mouhim','hdnkabour-gif/Pneumatiques-MOUHIM','pulls',32,'Owner-approved invoice numbering','executor'],
 ['rent-car','hdnkabour-gif/rent-car-app','issues',21,'Cross-session handoff','coordinator'],
 ['alloservix','hdnkabour-gif/Alloservix','issues',31,'Service request launch gate','executor'],
 ['pneu-mouhim','hdnkabour-gif/Pneumatiques-MOUHIM','pulls',27,'Unified release candidate','independent-reviewer'],
 ['rent-car','hdnkabour-gif/rent-car-app','pulls',37,'Release review','independent-reviewer'],
 ['tijara-os','hdnkabour-gif/tijara-os','pulls',23,'Independent privacy review','independent-reviewer'],
 ['tijara-os','hdnkabour-gif/tijara-os','pulls',25,'Shop modules and drain-mode review','independent-reviewer'],
 ['pneu-mouhim','hdnkabour-gif/Pneumatiques-MOUHIM','pulls',34,'Commercial release candidate','coordinator'],
 ['pneu-mouhim','hdnkabour-gif/Pneumatiques-MOUHIM','pulls',40,'R2 metadata compatibility','executor'],
 ['rent-car','hdnkabour-gif/rent-car-app','pulls',41,'Commercial release candidate','coordinator'],
 ['rent-car','hdnkabour-gif/rent-car-app','pulls',43,'Persistent storage readiness','executor'],
 ['nexus','hdnkabour-gif/nexus','pulls',40,'V3 commercial release','coordinator'],
 ['nexus','hdnkabour-gif/nexus','pulls',42,'V3 runtime role separation','independent-reviewer'],
 ['nexus','hdnkabour-gif/nexus','pulls',43,'V4 live control center increment','executor']
];
export const TASKS=Object.freeze(definitions.map(([app_id,repo,type,number,title,role])=>Object.freeze({app_id,repo,type,number,title,role})));
const sha=v=>typeof v==='string'&&/^[a-f0-9]{40}$/.test(v)?v:null;
const stamp=v=>typeof v==='string'&&Number.isFinite(Date.parse(v))?new Date(v).toISOString():null;
const link=t=>'https://github.com/'+t.repo+'/'+(t.type==='pulls'?'pull':'issues')+'/'+t.number;
function unknown(task,at,reason='unavailable'){return Object.freeze({...task,source_url:link(task),state:'UNKNOWN',reason,observed_at:at,updated_at:null,head_sha:null,merged:null});}
export async function readTask(task,{fetchImpl=fetch,now=()=>Date.now(),onRateLimit=()=>{}}={}){
 const at=new Date(now()).toISOString();
 // Identity must come from the static allowlist; never accept arbitrary objects.
 if(!TASKS.includes(task))throw new Error('task_not_allowlisted');
 try{
  const r=await fetchImpl('https://api.github.com/repos/'+task.repo+'/'+task.type+'/'+task.number,{
   method:'GET',redirect:'error',cache:'no-store',
   headers:{Accept:'application/vnd.github+json','X-GitHub-Api-Version':'2022-11-28'},
   signal:AbortSignal.timeout(5000)
  });
  const remaining=r.headers?.get?.('x-ratelimit-remaining'),reset=r.headers?.get?.('x-ratelimit-reset');
  if(/^\d+$/.test(remaining??'')&&/^\d+$/.test(reset??''))onRateLimit({remaining:Number(remaining),reset:Number(reset)});
  if(!r.ok)return unknown(task,at);
  const raw=await r.json();
  if(raw?.number!==task.number||raw.html_url!==link(task)||!['open','closed'].includes(raw.state)||!stamp(raw.updated_at))return unknown(task,at);
  if(task.type==='pulls'&&(typeof raw.merged!=='boolean'||!sha(raw.head?.sha)))return unknown(task,at);
  return Object.freeze({...task,source_url:link(task),
   state:task.type==='pulls'&&raw.merged?'MERGED':raw.state.toUpperCase(),
   observed_at:at,updated_at:stamp(raw.updated_at),
   head_sha:task.type==='pulls'?sha(raw.head?.sha):null,
   merged:task.type==='pulls'?raw.merged:null
  });
 }catch{return unknown(task,at);}
}
/**
 * Reads the allowlisted tasks within the shared GitHub budget (lib/github-budget.js): the whole batch
 * is reserved first; if it does not fit, or the budget store is unavailable, NO request is made and
 * every task is UNKNOWN with reason "budget". GitHub's reported remaining and reset time are recorded,
 * so every process stops before GitHub's limit and resumes at GitHub's real reset time.
 */
export async function readTasksWithinBudget(tasks,{fetchImpl=fetch,now=()=>Date.now(),budget,local=null}){
 let granted=false;
 try{granted=await budget.reserve(tasks.length)&&(!local||await local.reserve(tasks.length));}catch{granted=false;}
 if(!granted){const at=new Date(now()).toISOString();return tasks.map(t=>unknown(t,at,'budget'));}
 // Keep GitHub's lowest reported remaining for its window and its real reset time.
 let low=null;
 const rows=await Promise.all(tasks.map(t=>readTask(t,{fetchImpl,now,onRateLimit:x=>{if(!low||x.reset>low.reset||(x.reset===low.reset&&x.remaining<low.remaining))low=x;}})));
 if(low){
  // The in-process guard always records it (cannot fail); if the shared store cannot, this process still
  // obeys GitHub's figures and the failure is reported (rows.rateLimitRecorded=false), never swallowed.
  if(local)await local.observe(low);
  try{await budget.observe(low);rows.rateLimitRecorded=true;}catch{rows.rateLimitRecorded=false;}
 }
 return rows;
}
// Single-flight, bounded per-process cache. Refreshes on authorized page access,
// not a background scheduler. UNKNOWN also cached to avoid retry storms.
export function createTaskReader({fetchImpl=fetch,now=()=>Date.now(),ttlMs=15*60*1000,budget=()=>githubBudget(),local=null}={}){
 let cache=null,expires=0,pending=null;
 return async function read(){
  if(cache&&now()<expires)return cache;
  if(pending)return pending;
  pending=readTasksWithinBudget(TASKS,{fetchImpl,now,budget:budget(),local}).then(rows=>{
   cache=Object.freeze(rows);expires=now()+ttlMs;return cache;
  }).finally(()=>{pending=null;});
  return pending;
 };
}
export const readKnowledgeTasks=createTaskReader({local:processQuota});
