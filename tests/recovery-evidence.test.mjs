import test from 'node:test';
import assert from 'node:assert/strict';
import {recoveryEvidence,recoveryFor,validateRecoveryEvidence} from '../lib/recovery-evidence.js';
test('recovery evidence is dated and scoped; unknown apps stay unknown',()=>{
 assert.equal(recoveryEvidence.length,3);
 assert.equal(recoveryFor('tech-platform').length,0);
 assert.equal(recoveryFor('tijara-os').length,0);
 assert.match(recoveryFor('pneu-mouhim')[0].blocker,/Brevo/);
 assert.match(recoveryFor('nexus')[0].scope,/ACL replay excluded/);
});
test('unsafe source and duplicate evidence fail closed',()=>{
 const wrap=records=>({schema_version:1,classification:'redacted_operational_evidence',records});
 const row=recoveryEvidence[0];
 assert.throws(()=>validateRecoveryEvidence(wrap([{...row,source:'javascript:alert(1)'}])));
 assert.throws(()=>validateRecoveryEvidence(wrap([row,row])));
});
