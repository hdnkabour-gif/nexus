import Icon from '../../../components/icons';
import Status from '../../../components/status';
import {databaseConfigured,dbReady} from '../../../lib/db.js';
import {recoveryEvidence} from '../../../lib/recovery-evidence.js';
export const dynamic='force-dynamic';
const groups=[
 {heading:'المصدر والاستضافة',icon:'code',services:['GitHub / CI / Pull Requests','Railway / Deployments / Metrics','PostgreSQL / Database health','Redis / Queue / Scheduler']},
 {heading:'النسخ والبنية الخارجية',icon:'database',services:['S3 / Cloudflare R2','Railway Volumes / PITR','DNS / TLS / Domain','Cloudflare CDN / WAF']},
 {heading:'عمليات التطبيقات',icon:'plug',services:['Promo Livraison / Deliveries','Payments / Reconciliation','Mail / SMS / WhatsApp','OCR / Documents pipelines']},
 {heading:'الذكاء والتشخيص',icon:'brain',services:['OpenAI API','Claude API / Claude Code','OpenTelemetry / Logs / Traces','Security Scanning / SBOM']}
];
export default async function Integrations(){
 const database=databaseConfigured()&&await dbReady().catch(()=>false);
 const config={'GitHub / CI / Pull Requests':!!process.env.NEXUS_GITHUB_READ_TOKEN,'Railway / Deployments / Metrics':!!process.env.NEXUS_RAILWAY_READ_TOKEN};
 const statusFor=s=>s==='GitHub / CI / Pull Requests'&&!config[s]?{state:'warning',label:'قراءة عامة محدودة؛ تحقق لكل تطبيق'}:s==='PostgreSQL / Database health'&&database?{state:'connected',label:'قاعدة NEXUS متاحة'}:s==='S3 / Cloudflare R2'&&recoveryEvidence.length?{state:'warning',label:'أدلة مؤرخة فقط'}:config[s]?{state:'warning',label:'مجهز؛ يحتاج تحقق'}:{state:'not_connected'};
 return <><div className="page-header"><div><div className="eyebrow"><span className="eyebrow-line"/> EXTERNAL ECOSYSTEM · 007</div><h1>الخدمات <span className="gradient-text">الخارجية</span></h1><p className="subtitle">عقود ربط قابلة للتوسعة، مخصصة لكل تطبيق وبيئة، مع أقل الصلاحيات اللازمة.</p></div></div>
 <div className="notice-strip"><Icon name="shield" size={19}/><div><strong>حالة الربط لا تُعتبر ناجحة بمجرد وجود مفتاح.</strong><p>الاتصالات الحية ستعمل بعد توفير رموز قراءة مستقلة في Railway، دون نسخ الأسرار إلى GitHub أو واجهة المتصفح.</p></div></div>
 <div className="integration-grid">{groups.map(group=><section className="panel integration-group" key={group.heading}><div className="panel-head"><div className="group-head"><span className="group-head-icon"><Icon name={group.icon} size={21}/></span><h3>{group.heading}</h3></div></div>{group.services.map(s=><div className="integration-row" key={s}><span className="integration-dot"/><span>{s}</span><Status {...statusFor(s)}/></div>)}</section>)}</div>
 <div className="notice-strip"><Icon name="lock" size={19}/><div><strong>روابط التكوين الحساسة</strong><p>كل تكامل يحتاج تحديد الحساب والنطاق والصلاحيات والاختبارات. لا نستخدم حساب ChatGPT أو Claude الشخصي تلقائياً كمفتاح API.</p></div></div>
 </>;
}
