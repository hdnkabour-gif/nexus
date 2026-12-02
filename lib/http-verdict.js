// Pure, client-safe verdicts for HTTP reachability observations and dated runtime states.
// A reply is not application health: 404/410 and other client errors mean the expected application is
// not served at that host (for example a stopped Railway service); 5xx is a server error; 429 is
// inconclusive; 401/403 prove only that an application answered behind authentication.
export const RUNTIME_STATES=Object.freeze(['ACTIVE','SCHEDULED','STOPPED','FAILED','UNKNOWN']);

export function httpStateFromStatus(status){
 if(!Number.isInteger(status)||status<100||status>599)return 'unknown';
 if(status<400)return 'reachable';
 if(status===401||status===403)return 'reachable';
 if(status===429)return 'unknown';
 return 'unreachable';
}

// Older rows were saved when every status below 500 counted as reachable: the stored status code wins.
export function effectiveHttpState(o){
 if(!o)return 'unknown';
 if(o.status_code!==null&&o.status_code!==undefined&&o.status_code!=='')return httpStateFromStatus(Number(o.status_code));
 return ['reachable','unreachable','unknown'].includes(o.state)?o.state:'unknown';
}

export function normalizeRuntimeState(value){
 const s=String(value||'').toUpperCase();
 return RUNTIME_STATES.includes(s)?s:'UNKNOWN';
}

// Index of the dated resource inventory: app_id + environment (case-insensitive) -> runtime state.
export function runtimeStateIndex(records=[]){
 const index=new Map();
 for(const r of Array.isArray(records)?records:[]){
  if(!r||typeof r.app_id!=='string'||typeof r.environment!=='string')continue;
  index.set(r.app_id+'\u0000'+r.environment.trim().toLowerCase(),normalizeRuntimeState(r.runtime_state));
 }
 return (app_id,environment)=>index.get(app_id+'\u0000'+String(environment||'').trim().toLowerCase())||'UNKNOWN';
}

// tone: a Status component state; kind: what the observation counts as in summaries.
export function observationVerdict(o,runtimeState='UNKNOWN'){
 const runtime=normalizeRuntimeState(runtimeState);
 const fresh=o&&!o.stale;
 const http=fresh?effectiveHttpState(o):'unknown';
 if(runtime==='STOPPED'){
  if(http==='reachable')return {tone:'warning',label:'مسجل متوقفاً لكنه يستجيب',kind:'stopped'};
  return {tone:'not_connected',label:'متوقف عمداً',kind:'stopped'};
 }
 if(!o)return {tone:'unknown',label:'لم يتم الفحص',kind:'unknown'};
 if(o.stale)return {tone:'unknown',label:'نتيجة قديمة',kind:'unknown'};
 if(http==='reachable')return {tone:'connected',label:'ردّ HTTP',kind:'response'};
 if(http==='unreachable'){
  const code=Number(o.status_code);
  return {tone:'critical',label:Number.isInteger(code)?(code>=500?'خطأ خادم HTTP '+code:'التطبيق غير موجود/خطأ HTTP '+code):'خطأ HTTP',kind:'error'};
 }
 return {tone:'unknown',label:'تعذر الفحص',kind:'unknown'};
}

const RUNTIME_LABELS=Object.freeze({
 ACTIVE:{tone:'connected',label:'نشط (نشر ناجح)'},
 SCHEDULED:{tone:'healthy',label:'مهمة مجدولة'},
 STOPPED:{tone:'not_connected',label:'متوقف عمداً'},
 FAILED:{tone:'critical',label:'متعطل'},
 UNKNOWN:{tone:'unknown',label:'غير مؤكد'}
});
export function runtimeStateView(value){return RUNTIME_LABELS[normalizeRuntimeState(value)];}
