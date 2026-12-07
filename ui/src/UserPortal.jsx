import React, { useEffect, useState } from 'react';
import './user.css';

const API = import.meta.env.VITE_API_URL || 'http://localhost:4000/api';
const groups = ['O-', 'O+', 'A-', 'A+', 'B-', 'B+', 'AB-', 'AB+'];
const tokenKey = 'blood-portal-client-token';
function getClientToken() {
  let token = localStorage.getItem(tokenKey);
  if (!token) { token = crypto.randomUUID(); localStorage.setItem(tokenKey, token); }
  return token;
}
async function api(path, options) {
  const response = await fetch(`${API}${path}`, { ...options, headers: { ...options?.headers, 'X-Client-Token': getClientToken() } });
  const data = await response.json();
  if (!response.ok) throw new Error(data.error || 'Something went wrong.');
  return data;
}
const post = (body) => ({ method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) });

export default function UserPortal() {
  const [hospitals, setHospitals] = useState([]);
  const [myRequests, setMyRequests] = useState(null);
  const [group, setGroup] = useState('A+');
  const [locationMode, setLocationMode] = useState('current');
  const [location, setLocation] = useState('');
  const [results, setResults] = useState(null);
  const [visibleResults, setVisibleResults] = useState(10);
  const [visibleRequests, setVisibleRequests] = useState(10);
  const [selected, setSelected] = useState(null);
  const [quantity, setQuantity] = useState(1);
  const [searchParams, setSearchParams] = useState(null);
  const [requester, setRequester] = useState({ name: '', phone: '' });
  const [donor, setDonor] = useState({ name: '', phone: '', bloodGroup: 'O-', hospitalId: '', appointmentDate: '', appointmentAt: '' });
  const [slots, setSlots] = useState([]);
  const [slotsLoading, setSlotsLoading] = useState(false);
  const [message, setMessage] = useState('');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    if (!donor.hospitalId) { setSlots([]); return; }
    let cancelled = false;
    setSlotsLoading(true); setSlots([]);
    api(`/user/hospitals/${donor.hospitalId}/donation-slots`)
      .then(rows => { if (!cancelled) setSlots(rows); })
      .catch(e => { if (!cancelled) setError(e.message); })
      .finally(() => { if (!cancelled) setSlotsLoading(false); });
    return () => { cancelled = true; };
  }, [donor.hospitalId]);
  useEffect(() => { setVisibleResults(10); }, [results]);
  useEffect(() => { setVisibleRequests(10); }, [myRequests]);

  async function loadRequests() {
    try { setMyRequests(await api('/user/my-requests')); }
    catch (e) { setError(`Could not load your requests: ${e.message}`); }
  }
  useEffect(() => {
    api('/user/hospitals').then(setHospitals).catch(e => setError(e.message));
    loadRequests();
  }, []);

  async function search(event) {
    event?.preventDefault(); setError(''); setMessage(''); setSelected(null); setResults(null); setBusy(true);
    try {
      let params;
      if (locationMode === 'manual') {
        if (!location.trim()) throw new Error('Enter a city or hospital.');
        params = new URLSearchParams({ bloodGroup: group, location: location.trim() });
      } else {
        if (!navigator.geolocation) throw new Error('Location is unavailable. Choose a manual location.');
        const pos = await new Promise((resolve, reject) => navigator.geolocation.getCurrentPosition(resolve, reject, { timeout: 10000 }));
        params = new URLSearchParams({ bloodGroup: group, lat: pos.coords.latitude, lon: pos.coords.longitude });
      }
      setResults(await api(`/user/availability?${params}`)); setSearchParams(params.toString());
    } catch (e) { setError(e.message || 'Could not get your location. Choose a manual location.'); }
    finally { setBusy(false); }
  }

  async function requestBlood(event) {
    event.preventDefault(); setError(''); setMessage(''); setBusy(true);
    try {
      const data = await api('/user/blood-requests', post({ ...requester, bloodGroup: group, sourceType: selected.source_type, sourceId: Number(selected.source_id), quantity: Number(quantity) }));
      setSelected(null); setMessage(`Blood request #${data.requestId} is pending. ${quantity} unit(s) reserved.`);
      try { setResults(await api(`/user/availability?${searchParams}`)); } catch { setResults(null); }
      await loadRequests();
    } catch (e) { setError(e.message); if (e.message.includes('no longer available')) { setSelected(null); try { setResults(await api(`/user/availability?${searchParams}`)); } catch { setResults(null); } } }
    finally { setBusy(false); }
  }

  async function donate(event) {
    event.preventDefault(); setError(''); setMessage(''); setBusy(true);
    try {
      const data = await api('/user/donation-requests', post({ ...donor, hospitalId: Number(donor.hospitalId) }));
      setDonor({ name: '', phone: '', bloodGroup: 'O-', hospitalId: '', appointmentDate: '', appointmentAt: '' });
      setMessage(`Donation request #${data.donation_request_id} is pending. Your appointment is reserved at your chosen hospital.`);
      await loadRequests();
    } catch (e) { setError(e.message); if (donor.hospitalId) { try { setSlots(await api(`/user/hospitals/${donor.hospitalId}/donation-slots`)); setDonor(d => ({ ...d, appointmentDate: '', appointmentAt: '' })); } catch {} } }
    finally { setBusy(false); }
  }

  return <main className="user-portal">
    <header className="user-header"><div><p className="eyebrow">BLOOD DONATION & INVENTORY</p><h1>Find or donate blood</h1><p className="muted">Search nearby options or offer a donation at a hospital.</p></div><a className="management-link" href="/">Management view</a></header>
    {error && <div className="error" role="alert">{error}</div>}{message && <div className="notice" role="status">{message}</div>}
    <div className="portal-layout">
      <section className="card search-card"><p className="portal-kicker">FIND BLOOD</p><h2>Check blood availability</h2><p className="muted">Search inventory and pending donor offers near you.</p>
        <form onSubmit={search} className="portal-form">
          <label>Recipient blood group<select value={group} onChange={e => { setGroup(e.target.value); setResults(null); setSelected(null); }}>{groups.map(g => <option key={g}>{g}</option>)}</select></label>
          <label>Location<select value={locationMode} onChange={e => { setLocationMode(e.target.value); setResults(null); setSelected(null); }}><option value="current">Current location</option><option value="manual">Enter location manually</option></select></label>
          {locationMode === 'manual' && <label>City or hospital<input value={location} onChange={e => setLocation(e.target.value)} placeholder="e.g. San Jose" required /><small>Use a city or hospital from the sample data.</small></label>}
          <button disabled={busy}>{busy ? 'Please wait…' : 'Search availability'}</button>
        </form>
        {results && <div className="result-section"><h3>Nearby options <span>{results.length}</span></h3>{!results.length && <p className="muted">No matching options found. Try again later.</p>}
          {results.slice(0, visibleResults).map(row => {
            const isSelected = selected?.source_type === row.source_type && selected?.source_id === row.source_id;
            const formId = `request-${row.source_type}-${row.source_id}`;
            return <article className="result" key={`${row.source_type}-${row.source_id}`}>
              <div className="result-summary">
                <div><strong>{row.hospital_name}</strong><p>{row.city}, {row.state} · {Number(row.distance_km).toFixed(1)} km away</p><span className="result-type">{row.source_type === 'inventory' ? 'Compatible inventory' : 'Pending donor offer'} · {row.available_units} {Number(row.available_units) === 1 ? 'unit' : 'units'} available</span></div>
                <button type="button" disabled={busy} aria-expanded={isSelected} aria-controls={isSelected ? formId : undefined} onClick={() => { setSelected(isSelected ? null : row); setQuantity(1); setError(''); setMessage(''); }}>{isSelected ? 'Close' : 'Request blood'}</button>
              </div>
              {isSelected && <form id={formId} onSubmit={requestBlood} className="portal-form request-form"><h3>Request at {row.hospital_name}</h3><p className="muted">All requested units will be reserved at this hospital.</p><label>Units needed<input type="number" min="1" max={Number(row.available_units)} step="1" value={quantity} onChange={e => setQuantity(e.target.value)} required /></label><label>Your name<input autoFocus value={requester.name} onChange={e => setRequester({ ...requester, name: e.target.value })} required /></label><label>Phone number<input type="tel" value={requester.phone} onChange={e => setRequester({ ...requester, phone: e.target.value })} required /></label><div className="portal-actions"><button disabled={busy}>Submit request</button><button type="button" className="secondary" onClick={() => setSelected(null)}>Cancel</button></div></form>}
            </article>;
          })}
          {results.length > 10 && <div className="load-more-bar"><span>Showing {Math.min(visibleResults,results.length)} of {results.length}</span>{visibleResults < results.length && <button type="button" onClick={() => setVisibleResults(n => n + 10)}>Show more</button>}{visibleResults > 10 && <button type="button" onClick={() => setVisibleResults(10)}>Show less</button>}</div>}
        </div>}
      </section>
      <section className="card donate-card"><p className="portal-kicker">GIVE BLOOD</p><h2>Donate blood</h2><p className="muted">Choose a hospital and an available appointment. Less busy days appear first.</p><form onSubmit={donate} className="portal-form"><label>Your name<input value={donor.name} onChange={e => setDonor({ ...donor, name: e.target.value })} required /></label><label>Phone number<input type="tel" value={donor.phone} onChange={e => setDonor({ ...donor, phone: e.target.value })} required /></label><label>Your blood group<select value={donor.bloodGroup} onChange={e => setDonor({ ...donor, bloodGroup: e.target.value })}>{groups.map(g => <option key={g}>{g}</option>)}</select></label><label>Hospital<select value={donor.hospitalId} onChange={e => setDonor({ ...donor, hospitalId: e.target.value, appointmentDate: '', appointmentAt: '' })} required><option value="">Select a hospital</option>{hospitals.map(h => <option key={h.hospital_id} value={h.hospital_id}>{h.hospital_name} · {h.city}</option>)}</select></label>{donor.hospitalId && <label>Available date<select required value={donor.appointmentDate} disabled={slotsLoading || !slots.length} onChange={e => setDonor({ ...donor, appointmentDate: e.target.value, appointmentAt: '' })}><option value="">{slotsLoading ? 'Loading dates…' : slots.length ? 'Select a date' : 'No appointments available in the next 14 days'}</option>{slots.filter((slot, index) => slots.findIndex(day => day.local_date === slot.local_date) === index).map(slot => <option key={slot.local_date} value={slot.local_date}>{slot.local_date} · {slot.daily_limit - Number(slot.booked)} slots left</option>)}</select></label>}{donor.appointmentDate && <label>Available time<select required value={donor.appointmentAt} onChange={e => setDonor({ ...donor, appointmentAt: e.target.value })}><option value="">Select a time</option>{slots.filter(slot => slot.local_date === donor.appointmentDate).map(slot => <option key={slot.appointment_at} value={slot.appointment_at}>{slot.local_time} ({slot.time_zone})</option>)}</select></label>}<button disabled={busy || slotsLoading || !donor.appointmentAt}>Submit donation request</button></form></section>
    </div>
    <section className="card my-requests" aria-labelledby="my-requests-title">
      <div className="my-requests-heading"><div><p className="portal-kicker">YOUR ACTIVITY</p><h2 id="my-requests-title">My requests</h2><p className="muted">Your blood and donation requests on this browser.</p></div><button type="button" className="secondary" onClick={loadRequests}>Refresh requests</button></div>
      {myRequests === null ? <p className="muted">Loading requests…</p> : myRequests.length === 0 ? <p className="muted">You haven't made any requests yet.</p> : <div className="request-list">{myRequests.slice(0, visibleRequests).map(request => <article className="my-request" key={`${request.request_type}-${request.request_id}`}>
        <div className="my-request-top"><div><strong>{request.request_type === 'blood' ? 'Blood request' : 'Donation request'} #{request.request_id}</strong><p className="request-meta">{request.blood_group} · {request.quantity_requested} {Number(request.quantity_requested) === 1 ? 'unit' : 'units'} {request.source_type ? `· ${request.source_type === 'inventory' ? 'Inventory' : 'Pending donor offer'}` : ''}</p></div><span className={`request-status status-${request.status.toLowerCase()}`}>{request.status}</span></div>
        <p className="request-location"><strong>{request.hospital_name}</strong><br />{request.address}, {request.city}, {request.state}</p>
        {request.status === 'PENDING' && <>{request.attention && <p className="visit-message">{request.attention} Please contact the hospital.</p>}<p className="visit-message">{request.appointment_at ? `Appointment: ${new Date(request.appointment_at).toLocaleString(undefined, { timeZone: request.hospital_time_zone, timeZoneName: 'short' })}${request.doctor_name ? ` · ${request.doctor_name}` : ''}` : 'Appointment not yet scheduled. The hospital will assign a time and doctor.'}</p></>}
      </article>)}</div>}
      {myRequests && myRequests.length > 10 && <div className="load-more-bar"><span>Showing {Math.min(visibleRequests,myRequests.length)} of {myRequests.length}</span>{visibleRequests < myRequests.length && <button type="button" onClick={() => setVisibleRequests(n => n + 10)}>Show more</button>}{visibleRequests > 10 && <button type="button" onClick={() => setVisibleRequests(10)}>Show less</button>}</div>}
    </section>
  </main>;
}
