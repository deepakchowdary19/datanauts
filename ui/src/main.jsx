import React, { useEffect, useState } from 'react';
import { createRoot } from 'react-dom/client';
import './styles.css';

const API = import.meta.env.VITE_API_URL || 'http://localhost:4000/api';

function App() {
  const [dashboard, setDashboard] = useState({});
  const [inventory, setInventory] = useState([]);
  const [requests, setRequests] = useState([]);
  const [patients, setPatients] = useState([]);
  const [expiring, setExpiring] = useState([]);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [requestNotice, setRequestNotice] = useState('');

  const [requestResult, setRequestResult] = useState(null);
  const [submittingRequest, setSubmittingRequest] = useState(false);

  const [compatibleDonorGroups, setCompatibleDonorGroups] = useState([]);
  const [compatibilityLoading, setCompatibilityLoading] = useState(false);
  const [loading, setLoading] = useState(true);
  const [actionLoading, setActionLoading] = useState(false);
  const [requestPage, setRequestPage] = useState(1);
  const requestPageSize = 7;

  const [requestForm, setRequestForm] = useState({
    patientId: 1,
    hospitalId: 1,
    quantity: 1,
    priority: 'HIGH'
  });

  // Reload all dashboard data from the API.
  async function load() {
    setLoading(true);
    try {
      const paths = ['dashboard', 'inventory', 'requests', 'expiring-units', 'patients'];

      const responses = await Promise.all(
        paths.map(path => fetch(`${API}/${path}`))
      );

      const failedResponse = responses.find(response => !response.ok);

      if (failedResponse) {
        throw new Error(`API request failed (${failedResponse.status})`);
      }

      const [d, i, r, e, p] = await Promise.all(
        responses.map(response => response.json())
      );

      setDashboard(d);
      setInventory(i);
      setRequests(r);
      setExpiring(e);
      setPatients(p);
      setError('');
    } catch (err) {
      setError(`Could not load dashboard data: ${err.message}`);
    } finally {
      setLoading(false);
    }
  }

  useEffect(() => {
    load();
  }, []);

  useEffect(() => {
    setRequestPage(1);
  }, [requests.length]);

  async function loadCompatibleDonors(recipientGroup) {
  setCompatibilityLoading(true);
  setCompatibleDonorGroups([]);

  try {
    const params = new URLSearchParams({
      recipientGroup,
      componentType: 'WHOLE_BLOOD'
    });

    const response = await fetch(
      `${API}/compatibility/donors?${params.toString()}`
    );

    const data = await response.json();

    if (!response.ok) {
      throw new Error(data.error || 'Could not load compatible groups.');
    }

    setCompatibleDonorGroups(data.donorGroups || []);
  } catch (err) {
    setError(err.message);
  } finally {
    setCompatibilityLoading(false);
  }
}
  // Submit a request and automatically attempt fulfillment.
  async function createRequest(event) {
    event.preventDefault();

    setSubmittingRequest(true);
    setError('');
    setNotice('');
    setRequestNotice('');
    setRequestResult(null);

    try {
      const response = await fetch(`${API}/requests`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          ...requestForm,
          patientId: Number(requestForm.patientId),
          hospitalId: Number(requestForm.hospitalId),
          quantity: Number(requestForm.quantity)
        })
      });

      const data = await response.json();

      if (!response.ok) {
        throw new Error(data.error || 'Could not submit blood request.');
      }

      // Show the result immediately after the API responds.
      setRequestResult(data);

      await loadCompatibleDonors(data.recipientGroup);
      await load();

    } catch (err) {
      setError(err.message);
    } finally {
      setSubmittingRequest(false);
    }
  }

  async function fulfill(id) {
    setActionLoading(true);
    setError('');
    setNotice('');
    try {
      const response = await fetch(`${API}/requests/${id}/fulfill`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ quantity: 1 })
      });

      const data = await response.json();

      if (!response.ok) {
        throw new Error(data.error || 'Could not fulfill request.');
      }

      const reservedUnits = Number(data.reserved_units || 0);
      const statusLabel = String(data.status || 'updated').replaceAll('_', ' ');
      setRequestNotice(
        reservedUnits > 0
          ? `Request ${id}: 1 additional unit was fulfilled. Status: ${statusLabel}.`
          : `Request ${id}: no compatible available unit could be fulfilled. The request remains ${statusLabel.toLowerCase()}.`
      );
      await load();
    } catch (err) {
      setError(err.message);
    } finally {
      setActionLoading(false);
    }
  }

  async function expireUnits() {
    setActionLoading(true);
    setError('');
    try {
      const response = await fetch(`${API}/maintenance/expire`, {
        method: 'POST'
      });

      const data = await response.json();

      if (!response.ok) {
        throw new Error(data.error || 'Expiry procedure failed.');
      }

      setNotice(
        `Expiry procedure completed: ${data.expired_units} unit(s) marked expired.`
      );

      await load();
    } catch (err) {
      setError(err.message);
    } finally {
      setActionLoading(false);
    }
  }

  async function removeRequest(id) {
    const confirmed = window.confirm(
      `Remove request ${id}? It will be cancelled and removed from the active request list.`
    );

    if (!confirmed) return;

    setActionLoading(true);
    setError('');
    setRequestNotice('');

    try {
      const response = await fetch(`${API}/requests/${id}`, {
        method: 'DELETE'
      });
      const data = await response.json();

      if (!response.ok) {
        throw new Error(data.error || 'Could not remove request.');
      }

      setRequestNotice(`Request ${id} was removed from the active request list.`);
      await load();
    } catch (err) {
      setError(err.message);
    } finally {
      setActionLoading(false);
    }
  }

  function startNewRequest() {
    setRequestResult(null);
    setError('');
    setNotice('');
    setRequestNotice('');
  }

  const totalRequestPages = Math.max(
    1,
    Math.ceil(requests.length / requestPageSize)
  );
  const visibleRequestPage = Math.min(requestPage, totalRequestPages);
  const visibleRequests = requests.slice(
    (visibleRequestPage - 1) * requestPageSize,
    visibleRequestPage * requestPageSize
  );
  const selectedPatient = patients.find(
    patient => Number(patient.patient_id) === Number(requestForm.patientId)
  );

  return (
    <main>
      <header>
        <div>
          <p className="eyebrow">LOCAL BLOOD-BANK OPERATIONS</p>
          <h1>Inventory command center</h1>
          <p className="muted">
            PostgreSQL-backed visibility for safer blood allocation.
          </p>
        </div>

        <button onClick={load} disabled={loading}>
          {loading ? 'Loading...' : 'Refresh'}
        </button>
      </header>

      {error && (
        <div className="error">
          {error}
          <br />
          <small>Check that PostgreSQL and the API are running.</small>
        </div>
      )}

      {notice && <div className="notice">{notice}</div>}

      <section className="metrics">
        {[
          ['Available units', dashboard.available_units],
          ['Open requests', dashboard.open_requests],
          ['Expiring soon', dashboard.expiring_soon],
          ['Transfusions', dashboard.transfusions]
        ].map(([label, value]) => (
          <article className="metric" key={label}>
            <span>{label}</span>
            <strong>{value ?? '—'}</strong>
          </article>
        ))}
      </section>

      <section className="grid">
        <article className="card">
          <h2>Inventory by blood group</h2>

          <div className="bars">
            {inventory.length ? inventory.map(row => (
              <div className="bar-row" key={row.blood_group}>
                <b>{row.blood_group}</b>
                <div>
                  <i
                    style={{
                      width: `${Math.min(100, row.available_units * 20)}%`
                    }}
                  />
                </div>
                <span>{row.available_units}</span>
              </div>
            )) : <p className="muted">No available units found.</p>}
          </div>
        </article>

        <article className="card">
          <h2>Expiring within 7 days</h2>

          {expiring.length ? (
            <table>
              <thead>
                <tr>
                  <th>Unit</th>
                  <th>Group</th>
                  <th>Expiry</th>
                </tr>
              </thead>
              <tbody>
                {expiring.map(unit => (
                  <tr key={unit.unit_code}>
                    <td>{unit.unit_code}</td>
                    <td>{unit.blood_group}</td>
                    <td>{unit.expiry_date}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          ) : (
            <p className="muted">No units currently flagged.</p>
          )}
        </article>
      </section>

      <section className="card">
        <div className="section-heading">
          <h2>Blood requests</h2>
          <span className="pill">Transaction-safe fulfillment</span>
        </div>

        <p className="section-help">
          Use <strong>Fulfill 1</strong> to allocate one more compatible unit for a pending request.
          Remove requests that are no longer needed.
        </p>

        {requestNotice && (
          <div className="request-notice" role="status">
            {requestNotice}
          </div>
        )}

        <table>
          <thead>
            <tr>
              <th>Patient</th>
              <th>Hospital</th>
              <th>Group</th>
              <th>Priority</th>
              <th>Fulfilled</th>
              <th>Status</th>
              <th>Actions</th>
            </tr>
          </thead>

          <tbody>
            {visibleRequests.length ? visibleRequests.map(request => (
              <tr key={request.request_id}>
                <td>{request.patient}</td>
                <td>{request.hospital_name}</td>
                <td>{request.requested_blood_group}</td>
                <td>
                  <span className={`priority ${request.priority.toLowerCase()}`}>
                    {request.priority}
                  </span>
                </td>
                <td>
                  {request.fulfilled_quantity ?? 0} / {request.quantity_required}
                </td>
                <td>{request.status}</td>
                <td>
                  <div className="request-actions">
                    {['PENDING', 'PARTIALLY_FULFILLED'].includes(request.status) && (
                      <button
                        className="small"
                        onClick={() => fulfill(request.request_id)}
                        disabled={actionLoading}
                      >
                        Fulfill 1
                      </button>
                    )}
                    <button
                      className="small secondary-button"
                      onClick={() => removeRequest(request.request_id)}
                      disabled={actionLoading}
                    >
                      Remove
                    </button>
                  </div>
                </td>
              </tr>
            )) : (
              <tr><td colSpan="7" className="muted">No blood requests found.</td></tr>
            )}
          </tbody>
        </table>

        {requests.length > requestPageSize && (
          <div className="pagination" aria-label="Blood request pages">
            <button
              className="small pagination-button"
              onClick={() => setRequestPage(page => Math.max(1, page - 1))}
              disabled={visibleRequestPage === 1 || actionLoading}
            >
              Previous
            </button>
            <span>Page {visibleRequestPage} of {totalRequestPages}</span>
            <button
              className="small pagination-button"
              onClick={() => setRequestPage(page => Math.min(totalRequestPages, page + 1))}
              disabled={visibleRequestPage === totalRequestPages || actionLoading}
            >
              Next
            </button>
          </div>
        )}
      </section>

      <section className="card">
        <div className="section-heading">
          <h2>Scenario test lab</h2>
          <span className="pill">Blood request workflow</span>
        </div>

        {!requestResult ? (
          <div className="request-panel">
            <h3>Submit Blood Request</h3>
            <p className="muted">
              Select a patient and quantity. The patient&apos;s registered blood group is used automatically,
              then the system attempts to fulfill the request from compatible inventory.
            </p>

            <form onSubmit={createRequest} className="request-form">
              <label>
                Patient
                <select
                  value={requestForm.patientId}
                  onChange={e =>
                    setRequestForm({
                      ...requestForm,
                      patientId: e.target.value,
                      hospitalId: patients.find(
                        patient => Number(patient.patient_id) === Number(e.target.value)
                      )?.hospital_id || requestForm.hospitalId
                    })
                  }
                  required
                >
                  {patients.map(patient => (
                    <option key={patient.patient_id} value={patient.patient_id}>
                      {patient.patient} · {patient.blood_group}
                    </option>
                  ))}
                </select>
              </label>

              <label>
                Patient blood group
                <div className="readonly-field">
                  {selectedPatient?.blood_group || 'Select a patient'}
                </div>
              </label>

              <label>
                Quantity required
                <input
                  type="number"
                  min="1"
                  required
                  value={requestForm.quantity}
                  onChange={e =>
                    setRequestForm({
                      ...requestForm,
                      quantity: e.target.value
                    })
                  }
                />
              </label>

              <label>
                Priority
                <select
                  value={requestForm.priority}
                  onChange={e =>
                    setRequestForm({
                      ...requestForm,
                      priority: e.target.value
                    })
                  }
                >
                  <option value="NORMAL">Normal</option>
                  <option value="HIGH">High</option>
                  <option value="URGENT">Urgent</option>
                </select>
              </label>

              <button type="submit" disabled={submittingRequest}>
                {submittingRequest ? 'Processing request...' : 'Submit Blood Request'}
              </button>
            </form>
          </div>
        ) : (
          <div className="fulfillment-result">
  <h3>Fulfillment Result</h3>

  <p>
    Request <strong>#{requestResult.requestId}</strong> has been processed.
  </p>

  <div className="result-summary">
  <div>
    <span>Request status</span>
    <strong>
      {requestResult.status.replaceAll('_', ' ')}
    </strong>
  </div>

  <div>
    <span>Compatible donor groups</span>
    <strong>
      {compatibilityLoading
        ? 'Loading...'
        : compatibleDonorGroups.length > 0
          ? compatibleDonorGroups.join(', ')
          : 'None'}
    </strong>
  </div>

  <div>
    <span>Fulfilled</span>
    <strong>
      {requestResult.fulfilledQuantity} / {requestResult.quantityRequired}
    </strong>
  </div>

  <div>
    <span>Remaining</span>
    <strong>{requestResult.remainingQuantity}</strong>
  </div>
</div>

  <h3>Allocated Blood Units</h3>

  {requestResult.allocatedUnits?.length > 0 ? (
    <table>
      <thead>
        <tr>
          <th>Unit code</th>
          <th>Donor group</th>
          <th>Component</th>
          <th>Expiry date</th>
        </tr>
      </thead>

      <tbody>
        {requestResult.allocatedUnits.map(unit => (
          <tr key={unit.unitCode}>
            <td>{unit.unitCode}</td>
            <td>{unit.bloodGroup}</td>
            <td>{unit.componentType}</td>
            <td>{unit.expiryDate}</td>
          </tr>
        ))}
      </tbody>
    </table>
  ) : (
    <p className="muted">
      No eligible blood units were allocated to this request.
    </p>
  )}

  {requestResult.status === 'FULFILLED' && (
    <p className="result-message">
      All requested units have been fulfilled.
    </p>
  )}

  {requestResult.status === 'PARTIALLY_FULFILLED' && (
    <p className="result-message">
      The request was partially fulfilled.
      {requestResult.remainingQuantity} unit(s) remain outstanding.
    </p>
  )}

  {requestResult.status === 'PENDING' && (
    <p className="result-message">
      No units were allocated. The request remains pending.
    </p>
  )}

  <button onClick={startNewRequest}>
    Submit Another Request
  </button>
</div>
        )}

        <div className="actions">
          <h3>Maintenance scenarios</h3>
          <p>Run the database maintenance procedure to mark expired units unavailable.</p>
          <button onClick={expireUnits} disabled={actionLoading}>
            {actionLoading ? 'Processing...' : 'Expire old units'}
          </button>
        </div>
      </section>

      <footer>
        UI → Express API → local PostgreSQL · credentials never leave the server
      </footer>
    </main>
  );
}

createRoot(document.getElementById('root')).render(<App />);
