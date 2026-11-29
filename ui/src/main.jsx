import React, { useEffect, useState } from 'react';
import { createRoot } from 'react-dom/client';
import './styles.css';

const API = import.meta.env.VITE_API_URL || 'http://localhost:4000/api';

function App() {
  const [dashboard, setDashboard] = useState({});
  const [inventory, setInventory] = useState([]);
  const [requests, setRequests] = useState([]);
  const [expiring, setExpiring] = useState([]);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [compatibility, setCompatibility] = useState({ donorGroup: 'O-', recipientGroup: 'AB+', componentType: 'WHOLE_BLOOD' });
  const [requestForm, setRequestForm] = useState({ patientId: 1, hospitalId: 1, bloodGroup: 'A+', quantity: 1, priority: 'HIGH' });

  async function load() {
    try {
      const [d, i, r, e] = await Promise.all(['dashboard','inventory','requests','expiring-units'].map((path) => fetch(`${API}/${path}`).then(x => x.json())));
      setDashboard(d); setInventory(i); setRequests(r); setExpiring(e); setError('');
    } catch (err) { setError(`Could not connect to API: ${err.message}`); }
  }
  useEffect(() => { load(); }, []);

  async function fulfill(id) {
    const response = await fetch(`${API}/requests/${id}/fulfill`, { method: 'POST', headers: {'Content-Type':'application/json'}, body: JSON.stringify({ quantity: 1 }) });
    const data = await response.json();
    setNotice(response.ok ? `Request ${id}: reserved ${data.reserved_units} unit(s).` : data.error);
    load();
  }

  async function expireUnits() {
    const response = await fetch(`${API}/maintenance/expire`, { method: 'POST' });
    const data = await response.json();
    setNotice(response.ok ? `Expiry procedure completed: ${data.expired_units} unit(s) marked expired.` : data.error);
    load();
  }

  async function checkCompatibility(event) {
    event.preventDefault();
    const response = await fetch(`${API}/test/compatibility`, { method: 'POST', headers: {'Content-Type':'application/json'}, body: JSON.stringify(compatibility) });
    const data = await response.json();
    setNotice(`${data.donorGroup} → ${data.recipientGroup}: ${data.compatible ? 'COMPATIBLE' : 'NOT COMPATIBLE'}`);
  }

  async function createRequest(event) {
    event.preventDefault();
    const response = await fetch(`${API}/requests`, { method: 'POST', headers: {'Content-Type':'application/json'}, body: JSON.stringify({ ...requestForm, patientId: Number(requestForm.patientId), hospitalId: Number(requestForm.hospitalId), quantity: Number(requestForm.quantity) }) });
    const data = await response.json();
    setNotice(response.ok ? `Created request ${data.request_id}.` : data.error);
    if (response.ok) load();
  }

  return <main>
    <header><div><p className="eyebrow">LOCAL BLOOD-BANK OPERATIONS</p><h1>Inventory command center</h1><p className="muted">PostgreSQL-backed visibility for safer blood allocation.</p></div><button onClick={load}>Refresh data</button></header>
    {error && <div className="error">{error}<br/><small>Start PostgreSQL, the API, and confirm api/.env.</small></div>}
    {notice && <div className="notice">{notice}</div>}
    <section className="metrics">
      {[['Available units', dashboard.available_units], ['Open requests', dashboard.open_requests], ['Expiring soon', dashboard.expiring_soon], ['Transfusions', dashboard.transfusions]].map(([label, value]) => <article className="metric" key={label}><span>{label}</span><strong>{value ?? '—'}</strong></article>)}
    </section>
    <section className="grid">
      <article className="card"><h2>Inventory by blood group</h2><div className="bars">{inventory.map(row => <div className="bar-row" key={row.blood_group}><b>{row.blood_group}</b><div><i style={{width:`${Math.min(100, row.available_units * 20)}%`}} /></div><span>{row.available_units}</span></div>)}</div></article>
      <article className="card"><h2>Expiring within 7 days</h2>{expiring.length ? <table><thead><tr><th>Unit</th><th>Group</th><th>Expiry</th></tr></thead><tbody>{expiring.map(u => <tr key={u.unit_code}><td>{u.unit_code}</td><td>{u.blood_group}</td><td>{u.expiry_date}</td></tr>)}</tbody></table> : <p className="muted">No units currently flagged.</p>}</article>
    </section>
    <section className="card"><div className="section-heading"><h2>Blood requests</h2><span className="pill">Transaction-safe fulfillment</span></div><table><thead><tr><th>Patient</th><th>Hospital</th><th>Group</th><th>Priority</th><th>Status</th><th /></tr></thead><tbody>{requests.map(r => <tr key={r.request_id}><td>{r.patient}</td><td>{r.hospital_name}</td><td>{r.requested_blood_group}</td><td><span className={`priority ${r.priority.toLowerCase()}`}>{r.priority}</span></td><td>{r.status}</td><td>{['PENDING','PARTIALLY_FULFILLED'].includes(r.status) && <button className="small" onClick={() => fulfill(r.request_id)}>Fulfill 1</button>}</td></tr>)}</tbody></table></section>
    <section className="card"><div className="section-heading"><h2>Scenario test lab</h2><span className="pill">Try the project rules from the browser</span></div><div className="test-grid"><form onSubmit={checkCompatibility}><h3>Compatibility check</h3><label>Donor group<select value={compatibility.donorGroup} onChange={e => setCompatibility({...compatibility, donorGroup:e.target.value})}>{groups.map(g => <option key={g}>{g}</option>)}</select></label><label>Recipient group<select value={compatibility.recipientGroup} onChange={e => setCompatibility({...compatibility, recipientGroup:e.target.value})}>{groups.map(g => <option key={g}>{g}</option>)}</select></label><button>Run compatibility test</button></form><form onSubmit={createRequest}><h3>Create test request</h3><label>Patient ID<input type="number" min="1" value={requestForm.patientId} onChange={e => setRequestForm({...requestForm, patientId:e.target.value})}/></label><label>Hospital ID<input type="number" min="1" value={requestForm.hospitalId} onChange={e => setRequestForm({...requestForm, hospitalId:e.target.value})}/></label><label>Blood group<select value={requestForm.bloodGroup} onChange={e => setRequestForm({...requestForm, bloodGroup:e.target.value})}>{groups.map(g => <option key={g}>{g}</option>)}</select></label><label>Quantity<input type="number" min="1" value={requestForm.quantity} onChange={e => setRequestForm({...requestForm, quantity:e.target.value})}/></label><button>Create request</button></form><div className="actions"><h3>Maintenance scenarios</h3><p>Run the expiry procedure or fulfill the first pending request using database transactions.</p><button onClick={expireUnits}>Expire old units</button><button onClick={() => fulfill(1)}>Fulfill request 1</button></div></div></section>
    <footer>UI → Express API → local PostgreSQL · credentials never leave the server</footer>
  </main>;
}

const groups = ['O-','O+','A-','A+','B-','B+','AB-','AB+'];

createRoot(document.getElementById('root')).render(<App />);

