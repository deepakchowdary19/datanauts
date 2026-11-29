import React, { useEffect, useState } from 'react';
import { createRoot } from 'react-dom/client';
import './styles.css';
import UserPortal from './UserPortal.jsx';
import ManagementRequests from './ManagementRequests.jsx';

const API = import.meta.env.VITE_API_URL || 'http://localhost:4000/api';

function App() {
  const [dashboard, setDashboard] = useState({});
  const [inventory, setInventory] = useState([]);
  const [expiring, setExpiring] = useState([]);
  const [error, setError] = useState('');

  async function load() {
    try {
      const responses = await Promise.all(['dashboard', 'inventory', 'expiring-units'].map(path => fetch(`${API}/${path}`)));
      if (responses.some(response => !response.ok)) throw new Error('Could not load management data.');
      const [summary, units, expiry] = await Promise.all(responses.map(response => response.json()));
      setDashboard(summary); setInventory(units); setExpiring(expiry); setError('');
    } catch (err) { setError(`Could not load management data: ${err.message}`); }
  }
  useEffect(() => { load(); }, []);

  return <main>
    <header><div><p className="eyebrow">BLOOD BANK</p><h1>Management dashboard</h1><p className="muted">Manage blood and donation requests and monitor inventory.</p></div></header>
    {error && <div className="error" role="alert">{error}</div>}
    <section className="metrics">
      {[['Available units', dashboard.available_units], ['Pending blood requests', dashboard.pending_blood_requests], ['Pending donations', dashboard.pending_donation_requests], ['Transfusions', dashboard.transfusions]].map(([label, value]) => <article className="metric" key={label}><span>{label}</span><strong>{value ?? '—'}</strong></article>)}
    </section>
    <ManagementRequests onChange={load} />
    <section className="grid">
      <article className="card"><h2>Inventory by blood group</h2><div className="bars">{inventory.map(row => <div className="bar-row" key={row.blood_group}><b>{row.blood_group}</b><div><i style={{width:`${Math.min(100, row.available_units * 20)}%`}} /></div><span>{row.available_units}</span></div>)}</div></article>
      <article className="card"><h2>Expiring within 7 days</h2>{expiring.length ? <table><thead><tr><th>Unit</th><th>Group</th><th>Expiry</th></tr></thead><tbody>{expiring.map(u => <tr key={u.unit_code}><td>{u.unit_code}</td><td>{u.blood_group}</td><td>{String(u.expiry_date).slice(0, 10)}</td></tr>)}</tbody></table> : <p className="muted">No units currently flagged.</p>}</article>
    </section>
  </main>;
}

createRoot(document.getElementById('root')).render(window.location.pathname.replace(/\/$/, '') === '/user' ? <UserPortal /> : <App />);
