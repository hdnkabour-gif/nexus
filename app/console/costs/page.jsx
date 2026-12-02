import inventory from '../../../registry/resource-inventory.v1.json';
import Icon from '../../../components/icons';
import Status from '../../../components/status';
export const dynamic='force-dynamic';
export default function Costs(){
 const rows=inventory.records;
 const services=rows.reduce((n,r)=>n+r.services,0);
 const storage=rows.reduce((n,r)=>n+r.provisioned_volume_mb,0);
 return <><div className="page-header"><div><div className="eyebrow">RESOURCES & COSTS / 010</div><h1>الموارد <span className="gradient-text">والتكاليف</span></h1><p className="subtitle">جرد مؤرخ للبيئات المصرح بها. الاستهلاك الفعلي والفاتورة غير متاحين قبل الربط بمصدر مالي للقراءة فقط.</p></div></div>
 <div className="backup-metrics"><div className="mini-metric"><span>البيئات</span><strong>{rows.length}</strong></div><div className="mini-metric"><span>الخدمات المسجلة</span><strong>{services}</strong></div><div className="mini-metric"><span>التخزين المحجوز MB</span><strong>{storage.toLocaleString('en-US')}</strong></div></div>
 <section className="panel"><div className="panel-head"><div><span className="section-eyebrow">DATED RESOURCE INVENTORY</span><h3>استهلاك الموارد — جرد وليس فاتورة</h3></div><Status state="warning" label="2026-12-01"/></div>
 <div className="os-table-wrap"><table className="os-matrix"><thead><tr><th>المشروع / البيئة</th><th>الخدمات</th><th>المجدولة</th><th>Volumes MB</th><th>تغييرات معلقة</th></tr></thead><tbody>{rows.map(r=><tr key={r.app_id+':'+r.project_name+':'+r.environment}><td dir="ltr">{r.project_name}<small> · {r.environment}</small></td><td>{r.services}</td><td>{r.scheduled}</td><td>{r.provisioned_volume_mb}</td><td>{r.pending_changes}</td></tr>)}</tbody></table></div></section>
 <div className="notice-strip"><Icon name="alert" size={19}/><div><strong>تكلفة الشهر: غير مؤكدة</strong><p>حجم التخزين المحجوز لا يساوي حجم الاستهلاك. خدمات Cron ليست خوادم دائمة. لا تُستنتج تكلفة من عدد الخدمات، ولا تُحسب موارد 2M غير المصرح بمراقبتها.</p><a href="https://railway.com/account/usage" target="_blank" rel="noopener noreferrer">مراجعة الاستهلاك في Railway ↗</a></div></div></>;
}
