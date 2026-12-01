import React, { useCallback, useEffect, useRef, useState } from 'react';
import ManagementRequests from './ManagementRequests.jsx';
import './dashboard.css';

const API = import.meta.env.VITE_API_URL || 'http://localhost:4000/api';
const tabs = [['overview','Overview'], ['low-stock','Low stock'], ['analytics','Analytics'], ['donors','Donors'], ['fulfillment','Request fulfillment']];
async function get(path) {
  const response = await fetch(`${API}${path}`);
  const data = await response.json();
  if (!response.ok) throw new Error(data.error || 'Unable to load data.');
  return data;
}
function date(value) { return value ? new Date(`${String(value).slice(0, 10)}T00:00:00Z`).toLocaleDateString(undefined, { timeZone: 'UTC' }) : '—'; }
function when(value) { return value ? new Date(value).toLocaleString() : 'Not scheduled'; }
function Table({columns, rows, empty='No records found.'}) {
  const [visible, setVisible] = useState(10);
  useEffect(() => { setVisible(10); }, [rows]);
  if (!rows.length) return <p className="muted report-empty">{empty}</p>;
  return <><div className="table-wrap"><table className="report-table"><thead><tr>{columns.map(c => <th key={c.label}>{c.label}</th>)}</tr></thead><tbody>{rows.slice(0, visible).map((row, i) => <tr key={i}>{columns.map(c => <td key={c.label}>{c.render ? c.render(row) : row[c.key] ?? '—'}</td>)}</tr>)}</tbody></table></div>{rows.length > 10 && <div className="load-more-bar"><span>Showing {Math.min(visible, rows.length)} of {rows.length}</span>{visible < rows.length && <button type="button" onClick={() => setVisible(n => n + 10)}>Show more</button>}{visible > 10 && <button type="button" onClick={() => setVisible(10)}>Show less</button>}</div>}</>;
}
export default function ManagementDashboard() {
  const [tab,setTab]=useState('overview');
  const [hospitalId,setHospitalId]=useState('');
  const [threshold,setThreshold]=useState(3);
  const [data,setData]=useState({hospitals:[],appointments:[],low:[],analytics:[],donors:{leaders:[],trend:[],upcoming:[]},fulfillment:{summary:[],waiting:[]},inventory:[]});
  const [error,setError]=useState(''); const [loading,setLoading]=useState(true);
  const loadVersion=useRef(0);
  const load=useCallback(async () => {
    const version=++loadVersion.current; setLoading(true);
    try {
      const filter = hospitalId ? `hospitalId=${encodeURIComponent(hospitalId)}` : '';
      const suffix = filter ? `?${filter}` : '';
      const [hospitals,appointments,low,analytics,donors,fulfillment,inventory]=await Promise.all([
        get('/management/hospitals'),get(`/management/appointments${suffix}`),get(`/reports/low-stock?${filter ? filter+'&' : ''}threshold=${threshold}`),
        get(`/reports/analytics${suffix}`),get(`/reports/donors${suffix}`),get(`/reports/fulfillment${suffix}`),
        hospitalId ? get(`/management/hospitals/${hospitalId}/inventory`) : Promise.resolve([])
      ]);
      if (version===loadVersion.current) { setData({hospitals,appointments,low,analytics,donors,fulfillment,inventory}); setError(''); }
    } catch(e) { if (version===loadVersion.current) setError(e.message); } finally { if (version===loadVersion.current) setLoading(false); }
  },[hospitalId,threshold]);
  useEffect(()=>{ load(); },[load,tab]);
  const hospital=data.hospitals.find(h=>String(h.hospital_id)===String(hospitalId));
  const names={overview:'Overview','low-stock':'Low stock',analytics:'Analytics',donors:'Donors',fulfillment:'Request fulfillment'};
  return <div className="management-shell">
    <aside className="side-nav"><div className="brand"><span className="brand-mark">✚</span><div><strong>Blood Bank</strong><small>MANAGEMENT</small></div></div><nav aria-label="Management sections">{tabs.map(([id,label],i)=><button key={id} className={tab===id?'active':''} aria-current={tab===id?'page':undefined} onClick={()=>setTab(id)}><span className="nav-icon">{['▦','◫','▥','♙','✓'][i]}</span>{label}</button>)}</nav><p className="side-note">Hospital operations<br /><span>Inventory & requests</span></p></aside>
    <main className="management-main"><header className="dashboard-head"><div><p className="dashboard-eyebrow">HOSPITAL OPERATIONS</p><h1>{names[tab]}</h1><p className="muted">{tab==='overview'?'Monitor stock and upcoming appointments.':'Explore hospital activity and manage requests.'}</p></div><div className="dashboard-tools"><label>Hospital<select value={hospitalId} onChange={e=>setHospitalId(e.target.value)}><option value="">All hospitals</option>{data.hospitals.map(h=><option key={h.hospital_id} value={h.hospital_id}>{h.hospital_name}</option>)}</select></label><button className="refresh-button" onClick={load} disabled={loading}>Refresh</button></div></header>
    {error && <div className="error" role="alert">{error}</div>}
    {tab==='overview' && <>
      <div className="report-title"><div><h2>Hospitals</h2><p className="muted">Select a hospital to inspect its inventory.</p></div></div>
      <div className="hospital-grid">{data.hospitals.filter(h=>!hospitalId||String(h.hospital_id)===String(hospitalId)).map(h=><button className={`hospital-card ${String(h.hospital_id)===hospitalId?'chosen':''}`} key={h.hospital_id} onClick={()=>setHospitalId(String(h.hospital_id))}><span className="hospital-city">{h.city}, {h.state}</span><strong>{h.hospital_name}</strong><span className="hospital-count"><b>{h.available_units}</b> available units</span><span className="hospital-meta">{h.reserved_units} reserved · {h.expiring_soon} expiring soon</span></button>)}</div>
      {hospital && <section className="report-card"><div className="report-title"><div><h2>{hospital.hospital_name} inventory</h2><p className="muted">Available and reserved units first, ordered by expiry.</p></div><button className="text-button" onClick={()=>setHospitalId('')}>View all hospitals</button></div><Table columns={[{label:'Unit',key:'unit_code'},{label:'Group',key:'blood_group'},{label:'Component',key:'component_type'},{label:'Status',key:'status'},{label:'Collected',render:r=>date(r.collection_date)},{label:'Expires',render:r=>date(r.expiry_date)}]} rows={data.inventory} /></section>}
      <section className="report-card"><div className="report-title"><div><h2>Appointments and pending requests</h2><p className="muted">Scheduled visits appear first; unscheduled requests are listed below.</p></div></div><Table rows={data.appointments} empty="No pending appointments or requests." columns={[{label:'Type',render:r=>r.request_type==='blood'?'Blood':'Donation'},{label:'Name',key:'person'},{label:'Hospital',key:'hospital_name'},{label:'Units',key:'quantity_requested'},{label:'Date & time',render:r=>when(r.appointment_at)},{label:'Doctor',render:r=>r.doctor_name||'Unassigned'}]} /></section>
    </>}
    {tab==='low-stock' && <section className="report-card"><div className="report-title"><div><h2>Low stock by hospital</h2><p className="muted">Whole blood groups with fewer available units than the selected threshold, including zero.</p></div><label className="report-filter">Threshold<select value={threshold} onChange={e=>setThreshold(Number(e.target.value))}>{[1,2,3,5,10].map(n=><option value={n} key={n}>{n} units</option>)}</select></label></div><Table rows={data.low} empty="No blood groups are below this threshold." columns={[{label:'Hospital',key:'hospital_name'},{label:'Blood group',key:'blood_group'},{label:'Available',key:'available_units'},{label:'Reserved',key:'reserved_units'},{label:'Expiring soon',key:'expiring_soon'},{label:'Expired',key:'expired_units'}]} /></section>}
    {tab==='analytics' && <section className="report-card"><div className="report-title"><div><h2>Monthly activity</h2><p className="muted">The last 12 months of inventory inflow, recorded portal issues, and request traffic.</p></div></div><div className="activity-chart" aria-label="Inventory received and issued by month"><div className="chart-legend"><span><i className="legend-received" />Received</span><span><i className="legend-issued" />Issued</span></div>{data.analytics.slice(0,6).reverse().map(row=>{const max=Math.max(1,...data.analytics.slice(0,6).flatMap(item=>[item.units_received,item.units_issued]));return <div className="activity-row" key={row.month}><span>{new Date(row.month).toLocaleDateString(undefined,{month:'short',timeZone:'UTC'})}</span><div className="activity-bars"><div className="received-bar" style={{width:`${row.units_received/max*100}%`}} title={`${row.units_received} units received`} /><div className="issued-bar" style={{width:`${row.units_issued/max*100}%`}} title={`${row.units_issued} units issued`} /></div><span>{row.units_received} / {row.units_issued}</span></div>})}</div><Table rows={data.analytics} columns={[{label:'Month',render:r=>new Date(r.month).toLocaleDateString(undefined,{month:'short',year:'numeric',timeZone:'UTC'})},{label:'Units received',key:'units_received'},{label:'Units issued',key:'units_issued'},{label:'Blood requests',key:'blood_requests'},{label:'Donation requests',key:'donation_requests'},{label:'Previous month issued',render:r=>r.previous_issued ?? '—'}]} /><p className="report-note">Inflow is based on unit collection dates. Outflow uses recorded portal issue times; older direct transfusions without a linked portal request are excluded.</p></section>}
    {tab==='donors' && <><section className="report-card"><div className="report-title"><div><h2>Upcoming donor visits</h2><p className="muted">Pending donation requests; management can assign a date and doctor under Request fulfillment.</p></div></div><Table rows={data.donors.upcoming} columns={[{label:'Donor',key:'donor_name'},{label:'Group',key:'blood_group'},{label:'Hospital',key:'hospital_name'},{label:'Appointment',render:r=>when(r.appointment_at)},{label:'Doctor',render:r=>r.doctor_name||'Unassigned'}]} /></section>
      <section className="report-card"><div className="report-title"><div><h2>Donor contributions</h2><p className="muted">Donations and units by donor and hospital, ranked within each hospital.</p></div></div><Table rows={data.donors.leaders} columns={[{label:'Rank',key:'hospital_rank'},{label:'Donor',render:r=>`${r.first_name} ${r.last_name}`.trim()},{label:'Hospital',key:'hospital_name'},{label:'Group',key:'blood_group'},{label:'Donations',key:'donations'},{label:'Units',key:'units'},{label:'Last donation',render:r=>date(r.last_donation)}]} /></section>
      <section className="report-card"><h2>Donation trends</h2><Table rows={data.donors.trend} columns={[{label:'Month',render:r=>new Date(r.month).toLocaleDateString(undefined,{month:'short',year:'numeric',timeZone:'UTC'})},{label:'Hospital',key:'hospital_name'},{label:'Donations',key:'donations'}]} /></section></>}
    {tab==='fulfillment' && <><section className="report-card"><div className="report-title"><div><h2>Request outcomes</h2><p className="muted">Fulfillment rate uses completed and cancelled requests; average time uses requests with a recorded fulfillment time.</p></div></div><Table rows={data.fulfillment.summary} columns={[{label:'Hospital',key:'hospital_name'},{label:'Pending',key:'pending'},{label:'Fulfilled',key:'fulfilled'},{label:'Cancelled',key:'cancelled'},{label:'Fulfilled %',render:r=>r.fulfillment_rate===null?'—':`${r.fulfillment_rate}%`},{label:'Avg. hours',render:r=>r.avg_hours??'—'}]} /></section>
      <section className="report-card"><h2>Pending requests by waiting time</h2><Table rows={data.fulfillment.waiting} columns={[{label:'Request',render:r=>`#${r.user_request_id}`},{label:'Hospital',key:'hospital_name'},{label:'Group',key:'recipient_group'},{label:'Units',key:'quantity_requested'},{label:'Waiting hours',key:'hours_waiting'},{label:'Status',render:r=>r.attention||'Reserved'}]} /></section><ManagementRequests hospitalId={hospitalId} onChange={load} /></>}
    </main>
  </div>;
}
