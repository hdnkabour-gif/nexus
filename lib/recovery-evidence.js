import registry from '../registry/recovery-evidence.v1.json' with {type:'json'};
// Dated evidence, not a claim of current production protection or live provider connectivity.
export function validateRecoveryEvidence(input){
 if(input?.schema_version!==1||input.classification!=='redacted_operational_evidence'||!Array.isArray(input.records)||input.records.length>100)throw Error('invalid_recovery_evidence');
 const seen=new Set();
 return Object.freeze(input.records.map(r=>{
  if(!r||typeof r.app_id!=='string'||typeof r.environment!=='string'||!/^[-a-z0-9]+$/.test(r.app_id)||!/^[-a-z0-9]+$/.test(r.environment)||!/^\d{4}-\d{2}-\d{2}$/.test(r.observed_on)||!Number.isFinite(Date.parse(r.observed_on))||!(/^[a-f0-9]{40}$/.test(r.revision))||r.restore!=='verified')throw Error('invalid_recovery_record');
  for(const k of ['scope','release','tests','blocker'])if(typeof r[k]!=='string'||!r[k].trim()||r[k].length>500)throw Error('invalid_recovery_record');
  for(const k of ['source','ci_source'])if(typeof r[k]!=='string'||!/^https:\/\/github\.com\/hdnkabour-gif\/[A-Za-z0-9_.-]+\/(actions\/runs\/\d+|pull\/\d+(#issuecomment-\d+)?)$/.test(r[k]))throw Error('invalid_recovery_source');
  const id=r.app_id+':'+r.environment+':'+r.observed_on;
  if(seen.has(id))throw Error('duplicate_recovery_evidence');
  seen.add(id);return Object.freeze({...r});
 }));
}
export const recoveryEvidence=validateRecoveryEvidence(registry);
export function recoveryFor(appId){return recoveryEvidence.filter(r=>r.app_id===appId);}
