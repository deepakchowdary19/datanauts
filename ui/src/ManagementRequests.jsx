import React, { useCallback, useEffect, useState } from 'react';
import './management.css';

const API = import.meta.env.VITE_API_URL || 'http://localhost:4000/api';
async function api(path, options) {
  const response = await fetch(`${API}${path}`, options);
  const body = await response.json();
  if (!response.ok) throw new Error(body.error || 'Request failed.');
  return body;
}

export default function ManagementRequests({ onChange }) {
  const [data, setData] = useState({ blood: [], donations: [] });
  const [editing, setEditing] = useState(null);
  const [replacements, setReplacements] = useState([]);
  const [form, setForm] = useState({ dateOfBirth: '', expiryDate: '', screened: false, volume: '', unitId: '' });
  const [notice, setNotice] = useState('');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    try { setData(await api('/management/requests')); setError(''); } catch (e) { setError(e.message); }
  }, []);
  useEffect(() => { load(); }, [load]);

  async function openForm(type, id, action) {
    setError(''); setNotice(''); setForm({ dateOfBirth: '', expiryDate: '', screened: false, volume: '', unitId: '' });
    setEditing({ type, id, action });
    if (action === 'replace') {
      try { setReplacements(await api(`/management/requests/${id}/replacements`)); }
      catch (e) { setError(e.message); }
    }
  }
  async function run(type, id, action, body = {}) {
    setBusy(true); setError(''); setNotice('');
    try {
      await api(`/management/${type}/${id}/${action}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) });
      setEditing(null); setNotice(`Request #${id} ${action === 'complete' ? 'completed' : action === 'cancel' ? 'cancelled' : 'updated'}.`);
      await load(); onChange();
    } catch (e) { await load(); setError(e.message); }
    finally { setBusy(false); }
  }
  function submit(event) {
    event.preventDefault();
    const body = editing.action === 'replace' ? { unitId: Number(form.unitId) }
      : editing.type === 'donations' ? { dateOfBirth: form.dateOfBirth, expiryDate: form.expiryDate, screened: form.screened }
      : { dateOfBirth: form.dateOfBirth, volume: Number(form.volume) };
    run(editing.type, editing.id, editing.action, body);
  }
  const isEditing = (type, id) => editing?.type === type && editing?.id === Number(id);
  function editor(type, id) {
    if (!isEditing(type, id)) return null;
    return <form className="management-form" onSubmit={submit}>
      {editing.action === 'replace' ? <label>Replacement unit<select required value={form.unitId} onChange={e => setForm({ ...form, unitId: e.target.value })}><option value="">Select an available unit</option>{replacements.map(u => <option key={u.unit_id} value={u.unit_id}>{u.unit_code} · {u.blood_group} · expires {String(u.expiry_date).slice(0, 10)}</option>)}</select>{!replacements.length && <small>No compatible units are available at this hospital.</small>}</label> : <>
        <label>{type === 'donations' ? 'Donor' : 'Patient'} date of birth<input type="date" required value={form.dateOfBirth} onChange={e => setForm({ ...form, dateOfBirth: e.target.value })} /></label>
        {type === 'donations' ? <><label>Blood unit expiry date<input type="date" required value={form.expiryDate} onChange={e => setForm({ ...form, expiryDate: e.target.value })} /></label><label className="screening"><input type="checkbox" checked={form.screened} onChange={e => setForm({ ...form, screened: e.target.checked })} required /> Screening approved</label></> : <label>Transfusion volume (mL)<input type="number" min="1" step="1" required value={form.volume} onChange={e => setForm({ ...form, volume: e.target.value })} /></label>}
      </>}
      <div className="management-actions"><button disabled={busy || (editing.action === 'replace' && !replacements.length)}>{editing.action === 'replace' ? 'Save replacement' : 'Confirm fulfillment'}</button><button type="button" className="management-secondary" onClick={() => setEditing(null)}>Close</button></div>
    </form>;
  }
  return <section className="card portal-management"><div className="management-heading"><div><h2>Requests</h2><p className="muted">Review and fulfill blood and donation requests.</p></div><button className="management-secondary" onClick={() => { load(); onChange(); }}>Refresh requests</button></div>
    {error && <div className="error" role="alert">{error}</div>}{notice && <div className="notice" role="status">{notice}</div>}
    <div className="management-columns"><div><h3>Blood requests</h3>{!data.blood.length && <p className="muted">No blood requests yet.</p>}{data.blood.map(r => <article className="management-item" key={r.user_request_id}>
      <div className="management-item-title"><strong>#{r.user_request_id} · {r.requester_name}</strong><span className={`management-status ${r.status.toLowerCase()}`}>{r.status}</span></div>
      <p>{r.recipient_group} · {r.hospital_name}<br />{r.phone} · {r.source_type === 'donor' ? 'Donor offer' : 'Inventory'}{r.unit_code ? ` · ${r.unit_code}` : ''}</p>
      {r.attention && <p className="management-attention">{r.attention}</p>}
      {r.status === 'PENDING' && <div className="management-actions"><button disabled={busy} onClick={() => openForm('blood', Number(r.user_request_id), 'complete')}>Fulfill</button><button disabled={busy} className="management-secondary" onClick={() => openForm('blood', Number(r.user_request_id), 'replace')}>Replace unit</button><button disabled={busy} className="management-secondary" onClick={() => run('blood', Number(r.user_request_id), 'cancel')}>Cancel request</button></div>}
      {editor('blood', Number(r.user_request_id))}</article>)}</div>
    <div><h3>Donation requests</h3>{!data.donations.length && <p className="muted">No donation requests yet.</p>}{data.donations.map(d => <article className="management-item" key={d.donation_request_id}>
      <div className="management-item-title"><strong>#{d.donation_request_id} · {d.donor_name}</strong><span className={`management-status ${d.status.toLowerCase()}`}>{d.status}</span></div><p>{d.blood_group} · {d.hospital_name}<br />{d.phone}{d.claimed ? ' · Requested by a recipient' : ''}</p>
      {d.status === 'PENDING' && <div className="management-actions"><button disabled={busy} onClick={() => openForm('donations', Number(d.donation_request_id), 'complete')}>Fulfill donation</button><button disabled={busy} className="management-secondary" onClick={() => run('donations', Number(d.donation_request_id), 'cancel')}>Cancel donation</button></div>}
      {editor('donations', Number(d.donation_request_id))}</article>)}</div></div>
  </section>;
}
