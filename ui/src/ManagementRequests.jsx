import React, { useCallback, useEffect, useState } from 'react';
import './management.css';

const API = import.meta.env.VITE_API_URL || 'http://localhost:4000/api';
async function api(path, options) {
  const response = await fetch(`${API}${path}`, options);
  const body = await response.json();
  if (!response.ok) throw new Error(body.error || 'Request failed.');
  return body;
}

export default function ManagementRequests({ onChange, hospitalId }) {
  const [data, setData] = useState({ blood: [], donations: [] });
  const [editing, setEditing] = useState(null);
  const [replacements, setReplacements] = useState([]);
  const [form, setForm] = useState({ dateOfBirth: '', expiryDate: '', screened: false, unitId: '', appointmentAt: '', doctorName: '' });
  const [notice, setNotice] = useState('');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const [visibleBlood, setVisibleBlood] = useState(10);
  const [visibleDonations, setVisibleDonations] = useState(10);

  const load = useCallback(async () => {
    try { setData(await api('/management/requests')); setError(''); } catch (e) { setError(e.message); }
  }, []);
  useEffect(() => { load(); }, [load]);
  useEffect(() => { setVisibleBlood(10); setVisibleDonations(10); }, [hospitalId]);
  const blood = data.blood.filter(r => !hospitalId || String(r.hospital_id) === String(hospitalId));
  const donations = data.donations.filter(d => !hospitalId || String(d.hospital_id) === String(hospitalId));

  async function openForm(type, id, action) {
    setError(''); setNotice(''); setForm({ dateOfBirth: '', expiryDate: '', screened: false, unitId: '', appointmentAt: '', doctorName: '' });
    setEditing({ type, id, action });
    if (action === 'replace') {
      setReplacements([]);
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
      : editing.action === 'schedule' ? { appointmentAt: new Date(form.appointmentAt).toISOString(), doctorName: form.doctorName }
      : { dateOfBirth: form.dateOfBirth, expiryDate: form.expiryDate, screened: form.screened };
    run(editing.type, editing.id, editing.action, body);
  }
  const isEditing = (type, id) => editing?.type === type && editing?.id === Number(id);
  function editor(type, id) {
    if (!isEditing(type, id)) return null;
    return <form className="management-form" onSubmit={submit}>
      {editing.action === 'replace' ? <label>Replacement unit<select required value={form.unitId} onChange={e => setForm({ ...form, unitId: e.target.value })}><option value="">Select an available unit</option>{replacements.map(u => <option key={u.unit_id} value={u.unit_id}>{u.unit_code} · {u.blood_group} · expires {String(u.expiry_date).slice(0, 10)}</option>)}</select>{!replacements.length && <small>No compatible units are available at this hospital.</small>}</label> : editing.action === 'schedule' ? <><label>Appointment date and time<input type="datetime-local" required value={form.appointmentAt} onChange={e => setForm({ ...form, appointmentAt: e.target.value })} /></label><label>Doctor name<input required value={form.doctorName} onChange={e => setForm({ ...form, doctorName: e.target.value })} /></label></> : <>
        <label>Donor date of birth<input type="date" required value={form.dateOfBirth} onChange={e => setForm({ ...form, dateOfBirth: e.target.value })} /></label>
        <label>Blood unit expiry date<input type="date" required value={form.expiryDate} onChange={e => setForm({ ...form, expiryDate: e.target.value })} /></label><label className="screening"><input type="checkbox" checked={form.screened} onChange={e => setForm({ ...form, screened: e.target.checked })} required /> Screening approved</label>
      </>}
      <div className="management-actions"><button disabled={busy || (editing.action === 'replace' && !replacements.length)}>{editing.action === 'replace' ? 'Save replacement' : editing.action === 'schedule' ? 'Save appointment' : 'Confirm fulfillment'}</button><button type="button" className="management-secondary" onClick={() => setEditing(null)}>Close</button></div>
    </form>;
  }
  return <section className="card portal-management"><div className="management-heading"><div><h2>Requests</h2><p className="muted">Review and fulfill blood and donation requests.</p></div><button className="management-secondary" onClick={() => { load(); onChange(); }}>Refresh requests</button></div>
    {error && <div className="error" role="alert">{error}</div>}{notice && <div className="notice" role="status">{notice}</div>}
    <div className="management-columns"><div><h3>Blood requests</h3>{!blood.length && <p className="muted">No blood requests yet.</p>}{blood.slice(0, visibleBlood).map(r => <article className="management-item" key={r.user_request_id}>
      <div className="management-item-title"><strong>#{r.user_request_id} · {r.requester_name}</strong><span className={`management-status ${r.status.toLowerCase()}`}>{r.status}</span></div>
      <p>{r.recipient_group} · {r.quantity_requested} {Number(r.quantity_requested) === 1 ? 'unit' : 'units'} · {r.hospital_name}<br />{r.phone} · {r.source_type === 'donor' ? 'Donor offer' : 'Inventory'}{r.unit_code ? ` · ${r.unit_code}` : ''}</p>
      <p>{r.appointment_at ? `${new Date(r.appointment_at).toLocaleString()} · ${r.doctor_name}` : 'Appointment not scheduled'}</p>
      {r.attention && <p className="management-attention">{r.attention}</p>}
      {r.status === 'PENDING' && <div className="management-actions"><button disabled={busy || !r.appointment_at} title={!r.appointment_at ? 'Schedule an appointment first' : undefined} onClick={() => run('blood', Number(r.user_request_id), 'complete')}>Fulfill</button><button disabled={busy} className="management-secondary" onClick={() => openForm('blood', Number(r.user_request_id), 'schedule')}>Schedule</button><button disabled={busy} className="management-secondary" onClick={() => openForm('blood', Number(r.user_request_id), 'replace')}>Replace unit</button><button disabled={busy} className="management-secondary" onClick={() => run('blood', Number(r.user_request_id), 'cancel')}>Cancel request</button></div>}
      {editor('blood', Number(r.user_request_id))}</article>)}{blood.length > 10 && <div className="load-more-bar"><span>Showing {Math.min(visibleBlood,blood.length)} of {blood.length}</span>{visibleBlood < blood.length && <button type="button" onClick={() => setVisibleBlood(n => n + 10)}>Show more</button>}{visibleBlood > 10 && <button type="button" onClick={() => setVisibleBlood(10)}>Show less</button>}</div>}</div>
    <div><h3>Donation requests</h3>{!donations.length && <p className="muted">No donation requests yet.</p>}{donations.slice(0, visibleDonations).map(d => <article className="management-item" key={d.donation_request_id}>
      <div className="management-item-title"><strong>#{d.donation_request_id} · {d.donor_name}</strong><span className={`management-status ${d.status.toLowerCase()}`}>{d.status}</span></div><p>{d.blood_group} · {d.hospital_name}<br />{d.phone}{d.claimed ? ' · Requested by a recipient' : ''}</p><p>{d.appointment_at ? `${new Date(d.appointment_at).toLocaleString()}${d.doctor_name ? ` · ${d.doctor_name}` : ''}` : 'Appointment not scheduled'}</p>
      {d.status === 'PENDING' && <div className="management-actions"><button disabled={busy || !d.appointment_at} title={!d.appointment_at ? 'Schedule an appointment first' : undefined} onClick={() => openForm('donations', Number(d.donation_request_id), 'complete')}>Fulfill donation</button><button disabled={busy} className="management-secondary" onClick={() => openForm('donations', Number(d.donation_request_id), 'schedule')}>Schedule</button><button disabled={busy} className="management-secondary" onClick={() => run('donations', Number(d.donation_request_id), 'cancel')}>Cancel donation</button></div>}
      {editor('donations', Number(d.donation_request_id))}</article>)}{donations.length > 10 && <div className="load-more-bar"><span>Showing {Math.min(visibleDonations,donations.length)} of {donations.length}</span>{visibleDonations < donations.length && <button type="button" onClick={() => setVisibleDonations(n => n + 10)}>Show more</button>}{visibleDonations > 10 && <button type="button" onClick={() => setVisibleDonations(10)}>Show less</button>}</div>}</div></div>
  </section>;
}
