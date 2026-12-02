import {collectGitHubRepo,collectRailwayProject} from '../packages/monitor-core/src/providers.mjs';
import {getApp} from './data.js';
import {githubBudget} from './github-budget.js';
export async function inspectLiveMetadata(appId){
 const app=getApp(appId);
 if(!app)return null;
 if(app.app_id==='tech-platform')return {app_id:appId,github:{status:'not_connected',message:'Employer authorization required'},railway:{status:'not_connected',message:'Employer authorization required'},observed_at:new Date().toISOString(),note:'Restricted project; no provider request made.'};
 const githubToken=process.env.NEXUS_GITHUB_READ_TOKEN;
 const railwayToken=process.env.NEXUS_RAILWAY_READ_TOKEN;
 const publicApp=['pneu-mouhim','rent-car','amanzine','alloservix','tijara-os','nexus'].includes(appId);
 let github={status:'not_connected',message:'Dedicated read-only GitHub credential required'};
 if(githubToken||publicApp){
  try{
   const budget=githubBudget();
   if(!await budget.reserve(1)) github={status:'unknown',message:'GitHub shared request budget unavailable or exhausted'};
   else{
    const data=await collectGitHubRepo({repository:app.repository,token:githubToken,allowAnonymous:publicApp,onRateLimit:x=>budget.observe(x)});
    github={status:'connected',checked_at:new Date().toISOString(),data,access:githubToken?'configured_token':'public_anonymous'};
   }
  }catch{github={status:'unknown',message:'GitHub read-only probe failed'};}
 }
 const selected=app.railway_projects[0];
 const railway = !railwayToken || !selected
  ? {status:'not_connected',message:'Dedicated scoped Railway API credential required'}
  : await collectRailwayProject({projectId:selected.id,token:railwayToken}).then(data=>({status:'connected',checked_at:new Date().toISOString(),data})).catch(()=>({status:'unknown',message:'Railway scoped metadata probe failed'}));
 return {app_id:app.app_id,github,railway,observed_at:new Date().toISOString(),note:'Metadata connectivity only. Not proof of app health or backups.'};
}
