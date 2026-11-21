import 'dotenv/config';
import express from 'express';
import cors from 'cors';
import { pool } from './db.js';

const app = express();
app.use(cors({ origin: process.env.UI_ORIGIN || 'http://localhost:5173' }));
app.use(express.json());

const asyncRoute = (handler) => (req, res, next) => Promise.resolve(handler(req, res, next)).catch(next);

app.get('/api/health', asyncRoute(async (_req, res) => {
  const result = await pool.query('SELECT CURRENT_TIMESTAMP AS database_time');
  res.json({ ok: true, databaseTime: result.rows[0].database_time });
}));

app.get('/api/dashboard', asyncRoute(async (_req, res) => {
  const result = await pool.query(`
    SELECT
      (SELECT COUNT(*) FROM donors) AS donors,
      (SELECT COUNT(*) FROM patients) AS patients,
      (SELECT COUNT(*) FROM blood_units WHERE status = 'AVAILABLE' AND expiry_date >= CURRENT_DATE) AS available_units,
      (SELECT COUNT(*) FROM blood_requests WHERE status IN ('PENDING','PARTIALLY_FULFILLED')) AS open_requests,
      (SELECT COUNT(*) FROM blood_units WHERE expiry_date BETWEEN CURRENT_DATE AND CURRENT_DATE + INTERVAL '7 days') AS expiring_soon,
      (SELECT COUNT(*) FROM transfusions) AS transfusions`);
  res.json(result.rows[0]);
}));

app.get('/api/inventory', asyncRoute(async (_req, res) => {
  const result = await pool.query(`
    SELECT bu.blood_group, COUNT(*)::int AS available_units
    FROM blood_units bu
    WHERE bu.status = 'AVAILABLE' AND bu.expiry_date >= CURRENT_DATE
    GROUP BY bu.blood_group ORDER BY bu.blood_group`);
  res.json(result.rows);
}));

app.get('/api/expiring-units', asyncRoute(async (_req, res) => {
  const result = await pool.query(`
    SELECT unit_code, blood_group, expiry_date, status
    FROM blood_units
    WHERE expiry_date BETWEEN CURRENT_DATE AND CURRENT_DATE + INTERVAL '7 days'
    ORDER BY expiry_date`);
  res.json(result.rows);
}));

app.get('/api/requests', asyncRoute(async (_req, res) => {
  const result = await pool.query(`
    SELECT br.request_id, p.first_name || ' ' || p.last_name AS patient,
           h.hospital_name, br.requested_blood_group, br.quantity_required,
           br.priority, br.status, br.request_date
    FROM blood_requests br
    JOIN patients p ON p.patient_id = br.patient_id
    JOIN hospitals h ON h.hospital_id = br.hospital_id
    ORDER BY br.request_date DESC LIMIT 50`);
  res.json(result.rows);
}));

app.post('/api/requests', asyncRoute(async (req, res) => {
  const { patientId, hospitalId, bloodGroup, componentType = 'WHOLE_BLOOD', quantity, priority = 'NORMAL' } = req.body;
  if (![patientId, hospitalId, quantity].every(Number.isInteger) || quantity < 1 || !bloodGroup) {
    return res.status(400).json({ error: 'patientId, hospitalId, bloodGroup, and positive integer quantity are required' });
  }
  const result = await pool.query(`
    INSERT INTO blood_requests (patient_id, hospital_id, requested_blood_group, component_type, quantity_required, priority)
    VALUES ($1, $2, $3, $4, $5, $6)
    RETURNING request_id, status`, [patientId, hospitalId, bloodGroup, componentType, quantity, priority]);
  res.status(201).json(result.rows[0]);
}));

app.post('/api/test/compatibility', asyncRoute(async (req, res) => {
  const { donorGroup, recipientGroup, componentType = 'WHOLE_BLOOD' } = req.body;
  const result = await pool.query(`
    SELECT COALESCE(is_compatible, false) AS is_compatible
    FROM compatibility_rules
    WHERE donor_blood_group = $1 AND recipient_blood_group = $2 AND component_type = $3`,
    [donorGroup, recipientGroup, componentType]);
  res.json({ donorGroup, recipientGroup, componentType, compatible: result.rows[0]?.is_compatible || false });
}));

app.post('/api/maintenance/expire', asyncRoute(async (_req, res) => {
  const result = await pool.query('SELECT expire_blood_units() AS expired_units');
  res.json(result.rows[0]);
}));

app.post('/api/requests/:id/fulfill', asyncRoute(async (req, res) => {
  const requestId = Number(req.params.id);
  const quantity = Number(req.body.quantity || 1);
  if (!Number.isInteger(requestId) || !Number.isInteger(quantity) || quantity < 1) {
    return res.status(400).json({ error: 'request id and positive quantity are required' });
  }
  const result = await pool.query('SELECT fulfill_blood_request($1, $2) AS reserved_units', [requestId, quantity]);
  res.json(result.rows[0]);
}));

app.use((error, _req, res, _next) => {
  console.error(error);
  res.status(500).json({ error: error.message || 'Internal server error' });
});

const port = Number(process.env.PORT || 4000);
app.listen(port, () => console.log(`API listening on http://localhost:${port}`));

