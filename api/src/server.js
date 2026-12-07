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
      (SELECT COUNT(*) FROM user_blood_requests WHERE status = 'PENDING') AS pending_blood_requests,
      (SELECT COUNT(*) FROM donation_requests WHERE status = 'PENDING') AS pending_donation_requests,
      (SELECT COUNT(*) FROM blood_units WHERE status IN ('AVAILABLE', 'RESERVED') AND expiry_date BETWEEN CURRENT_DATE AND CURRENT_DATE + INTERVAL '7 days') AS expiring_soon,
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
    WHERE status IN ('AVAILABLE', 'RESERVED') AND expiry_date BETWEEN CURRENT_DATE AND CURRENT_DATE + INTERVAL '7 days'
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

const bloodGroups = new Set(['O-','O+','A-','A+','B-','B+','AB-','AB+']);

app.get('/api/user/hospitals', asyncRoute(async (_req, res) => {
  const { rows } = await pool.query(`SELECT hospital_id, hospital_name, city, state
    FROM hospitals WHERE latitude IS NOT NULL AND longitude IS NOT NULL ORDER BY hospital_name`);
  res.json(rows);
}));

app.get('/api/user/availability', asyncRoute(async (req, res) => {
  const { bloodGroup, location } = req.query;
  if (!bloodGroups.has(bloodGroup)) return res.status(400).json({ error: 'Select a valid blood group.' });
  let lat, lon;
  if (location && typeof location === 'string') {
    const { rows } = await pool.query(`SELECT latitude, longitude FROM hospitals
      WHERE latitude IS NOT NULL AND longitude IS NOT NULL
      AND (lower(city) = lower($1) OR lower(hospital_name) = lower($1)) LIMIT 1`, [location.trim()]);
    if (!rows.length) return res.status(400).json({ error: 'Location not found. Enter a listed hospital or city.' });
    ({ latitude: lat, longitude: lon } = rows[0]);
  } else {
    lat = Number(req.query.lat); lon = Number(req.query.lon);
    if (!req.query.lat || !req.query.lon || !Number.isFinite(lat) || !Number.isFinite(lon) || Math.abs(lat) > 90 || Math.abs(lon) > 180)
      return res.status(400).json({ error: 'Provide a valid location.' });
  }
  const { rows } = await pool.query('SELECT * FROM find_nearby_blood_options($1, $2, $3)',
    [bloodGroup, lat, lon]);
  res.json(rows);
}));

// A random browser token is used only to group this demo's requests; it is not an account.
function clientToken(req, res, next) {
  const token = req.get('X-Client-Token');
  if (!token || !/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(token))
    return res.status(400).json({ error: 'A valid browser identifier is required.' });
  req.clientToken = token;
  next();
}

app.get('/api/user/my-requests', clientToken, asyncRoute(async (req, res) => {
  const { rows } = await pool.query(`
    SELECT 'blood' AS request_type, ur.user_request_id AS request_id, ur.status,
           ur.recipient_group AS blood_group, ur.created_at, to_char(ur.visit_date, 'YYYY-MM-DD') AS visit_date,
           h.hospital_name, h.address, h.city, h.state,
           CASE WHEN ur.unit_id IS NOT NULL THEN 'inventory' ELSE 'donor' END AS source_type, pm.attention,
           ur.quantity_requested, ur.appointment_at, ur.doctor_name, COALESCE(hds.time_zone, 'America/Los_Angeles') AS hospital_time_zone
    FROM user_blood_requests ur
    JOIN portal_blood_management pm ON pm.user_request_id = ur.user_request_id
    LEFT JOIN blood_units bu ON bu.unit_id = ur.unit_id
    LEFT JOIN donation_requests dr ON dr.donation_request_id = ur.donation_request_id
    JOIN hospitals h ON h.hospital_id = COALESCE(bu.hospital_id, dr.hospital_id)
    LEFT JOIN hospital_donation_settings hds ON hds.hospital_id = h.hospital_id
    WHERE ur.client_token = $1::uuid
    UNION ALL
    SELECT 'donation', dr.donation_request_id, dr.status, dr.blood_group, dr.created_at,
           to_char(dr.visit_date, 'YYYY-MM-DD'), h.hospital_name, h.address, h.city, h.state, NULL, NULL, 1, dr.appointment_at, dr.doctor_name, COALESCE(hds.time_zone, 'America/Los_Angeles')
    FROM donation_requests dr JOIN hospitals h ON h.hospital_id = dr.hospital_id
    LEFT JOIN hospital_donation_settings hds ON hds.hospital_id = h.hospital_id
    WHERE dr.client_token = $1::uuid
    ORDER BY created_at DESC, request_id DESC`, [req.clientToken]);
  res.json(rows);
}));

app.get('/api/user/hospitals/:id/donation-slots', asyncRoute(async (req, res) => {
  const hospitalId = Number(req.params.id);
  if (!Number.isSafeInteger(hospitalId) || hospitalId < 1) return res.status(400).json({ error: 'Invalid hospital.' });
  const { rows } = await pool.query('SELECT * FROM available_donation_slots($1)', [hospitalId]);
  res.json(rows);
}));

app.post('/api/user/donation-requests', clientToken, asyncRoute(async (req, res) => {
  const { name, phone, bloodGroup, hospitalId, appointmentAt } = req.body;
  if (typeof name !== 'string' || !name.trim() || typeof phone !== 'string' || !phone.trim() ||
      !bloodGroups.has(bloodGroup) || !Number.isSafeInteger(hospitalId) || hospitalId < 1 ||
      typeof appointmentAt !== 'string' || Number.isNaN(Date.parse(appointmentAt)))
    return res.status(400).json({ error: 'Name, phone, blood group, hospital and an appointment are required.' });
  const { rows } = await pool.query('SELECT book_donation_appointment($1,$2,$3,$4,$5::uuid,$6::timestamptz) AS donation_request_id',
    [name, phone, bloodGroup, hospitalId, req.clientToken, appointmentAt]);
  res.status(201).json({ ...rows[0], status: 'PENDING' });
}));

app.post('/api/user/blood-requests', clientToken, asyncRoute(async (req, res) => {
  const { name, phone, bloodGroup, sourceType, sourceId, quantity } = req.body;
  if (typeof name !== 'string' || !name.trim() || typeof phone !== 'string' || !phone.trim() ||
      !bloodGroups.has(bloodGroup) || !['inventory', 'donor'].includes(sourceType) || !Number.isSafeInteger(sourceId) || sourceId < 1 || !Number.isSafeInteger(quantity) || quantity < 1)
    return res.status(400).json({ error: 'Name, phone, blood group, and a valid option are required.' });
  const { rows } = await pool.query('SELECT reserve_portal_quantity($1, $2, $3, $4, $5, $6::uuid, $7) AS request_id',
    [sourceType, sourceId, bloodGroup, name.trim(), phone.trim(), req.clientToken, quantity]);
  res.status(201).json({ requestId: rows[0].request_id, status: 'PENDING' });
}));

function hospitalFilter(req, res, next) {
  const raw = req.query.hospitalId;
  if (raw === undefined || raw === '') { req.hospitalFilter = null; return next(); }
  const id = Number(raw);
  if (!Number.isSafeInteger(id) || id < 1) return res.status(400).json({ error: 'Invalid hospital.' });
  req.hospitalFilter = id; next();
}

app.get('/api/management/hospitals', asyncRoute(async (_req, res) => {
  const { rows } = await pool.query(`SELECT h.hospital_id, h.hospital_name, h.city, h.state, h.address,
    COALESCE(s.available_units,0)::int AS available_units, COALESCE(s.reserved_units,0)::int AS reserved_units,
    COALESCE(s.expiring_soon,0)::int AS expiring_soon
    FROM hospitals h LEFT JOIN (SELECT hospital_id,
      COUNT(*) FILTER (WHERE status='AVAILABLE' AND expiry_date>=CURRENT_DATE) AS available_units,
      COUNT(*) FILTER (WHERE status='RESERVED' AND expiry_date>=CURRENT_DATE) AS reserved_units,
      COUNT(*) FILTER (WHERE status IN ('AVAILABLE','RESERVED') AND expiry_date BETWEEN CURRENT_DATE AND CURRENT_DATE+7) AS expiring_soon
      FROM blood_units GROUP BY hospital_id) s ON s.hospital_id=h.hospital_id ORDER BY h.hospital_name`);
  res.json(rows);
}));

app.get('/api/management/hospitals/:id/inventory', asyncRoute(async (req, res) => {
  const id=Number(req.params.id);
  if (!Number.isSafeInteger(id) || id < 1) return res.status(400).json({ error:'Invalid hospital.' });
  const { rows } = await pool.query(`SELECT bu.unit_id, bu.unit_code, bu.blood_group, bu.component_type,
    bu.status, bu.collection_date, bu.expiry_date, d.screening_status
    FROM blood_units bu JOIN donations d ON d.donation_id=bu.donation_id
    WHERE bu.hospital_id=$1 ORDER BY
      CASE WHEN bu.status='AVAILABLE' AND bu.expiry_date>=CURRENT_DATE THEN 0
           WHEN bu.status='RESERVED' AND bu.expiry_date>=CURRENT_DATE THEN 1 ELSE 2 END,
      bu.expiry_date, bu.unit_id`, [id]);
  res.json(rows);
}));

app.get('/api/management/appointments', hospitalFilter, asyncRoute(async (req,res) => {
  const { rows } = await pool.query(`SELECT * FROM (
    SELECT 'blood' AS request_type, r.user_request_id AS request_id, r.requester_name AS person,
      r.recipient_group AS blood_group, r.quantity_requested, r.hospital_id, h.hospital_name,
      r.appointment_at, r.doctor_name, r.status
    FROM user_blood_requests r JOIN hospitals h ON h.hospital_id=r.hospital_id WHERE r.status='PENDING'
    UNION ALL
    SELECT 'donation', d.donation_request_id, d.donor_name, d.blood_group, 1, d.hospital_id,
      h.hospital_name, d.appointment_at, d.doctor_name, d.status
    FROM donation_requests d JOIN hospitals h ON h.hospital_id=d.hospital_id WHERE d.status='PENDING'
  ) a WHERE ($1::bigint IS NULL OR a.hospital_id=$1)
    ORDER BY a.appointment_at ASC NULLS LAST, a.hospital_name, a.request_id`, [req.hospitalFilter]);
  res.json(rows);
}));

app.get('/api/reports/low-stock', hospitalFilter, asyncRoute(async (req,res) => {
  const threshold = req.query.threshold === undefined ? 3 : Number(req.query.threshold);
  if (!Number.isSafeInteger(threshold) || threshold < 1 || threshold > 1000)
    return res.status(400).json({error:'Threshold must be between 1 and 1000.'});
  const {rows}=await pool.query(`SELECT * FROM hospital_stock_report
    WHERE ($1::bigint IS NULL OR hospital_id=$1) AND available_units < $2
    ORDER BY available_units, hospital_name, blood_group`, [req.hospitalFilter,threshold]);
  res.json(rows);
}));

app.get('/api/reports/analytics', hospitalFilter, asyncRoute(async (req,res) => {
  const {rows}=await pool.query(`WITH monthly AS (
    SELECT month, SUM(units_received)::int AS units_received, SUM(units_issued)::int AS units_issued,
      SUM(blood_requests)::int AS blood_requests, SUM(donation_requests)::int AS donation_requests
    FROM hospital_monthly_activity WHERE ($1::bigint IS NULL OR hospital_id=$1) GROUP BY month
  ) SELECT *, LAG(units_received) OVER(ORDER BY month) AS previous_received,
    LAG(units_issued) OVER(ORDER BY month) AS previous_issued FROM monthly ORDER BY month DESC`, [req.hospitalFilter]);
  res.json(rows);
}));

app.get('/api/reports/donors', hospitalFilter, asyncRoute(async (req,res) => {
  const [leaders, trend, upcoming]=await Promise.all([
    pool.query(`SELECT * FROM donor_contribution_report WHERE ($1::bigint IS NULL OR hospital_id=$1)
      ORDER BY donations DESC, units DESC, donor_id`,[req.hospitalFilter]),
    pool.query(`SELECT h.hospital_name, date_trunc('month',d.donation_date)::date AS month, COUNT(*)::int AS donations
      FROM donations d JOIN hospitals h ON h.hospital_id=d.hospital_id
      WHERE ($1::bigint IS NULL OR d.hospital_id=$1) GROUP BY h.hospital_name,date_trunc('month',d.donation_date)::date
      ORDER BY month DESC,h.hospital_name LIMIT 36`,[req.hospitalFilter]),
    pool.query(`SELECT d.donor_name, d.blood_group, d.appointment_at, d.doctor_name, h.hospital_name
      FROM donation_requests d JOIN hospitals h ON h.hospital_id=d.hospital_id
      WHERE d.status='PENDING' AND ($1::bigint IS NULL OR d.hospital_id=$1)
      ORDER BY d.appointment_at NULLS LAST,d.created_at DESC`,[req.hospitalFilter])
  ]); res.json({leaders:leaders.rows,trend:trend.rows,upcoming:upcoming.rows});
}));

app.get('/api/reports/fulfillment', hospitalFilter, asyncRoute(async (req,res) => {
  const [summary, waiting]=await Promise.all([
    pool.query(`SELECT * FROM hospital_fulfillment_report WHERE ($1::bigint IS NULL OR hospital_id=$1) ORDER BY hospital_name`,[req.hospitalFilter]),
    pool.query(`SELECT *, ROUND((EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP-created_at))/3600)::numeric,1) AS hours_waiting
      FROM portal_blood_management WHERE status='PENDING' AND ($1::bigint IS NULL OR hospital_id=$1)
      ORDER BY created_at`,[req.hospitalFilter])
  ]); res.json({summary:summary.rows,waiting:waiting.rows});
}));

// All state-changing management operations run as atomic PostgreSQL functions.
app.get('/api/management/requests', asyncRoute(async (_req, res) => {
  const [blood, donations] = await Promise.all([
    pool.query(`SELECT * FROM portal_blood_management ORDER BY (status = 'PENDING') DESC, created_at DESC, user_request_id DESC`),
    pool.query(`SELECT dr.donation_request_id, dr.donor_name, dr.phone, dr.blood_group, dr.status,
      dr.created_at, dr.appointment_at, dr.doctor_name, h.hospital_id, h.hospital_name,
      EXISTS (SELECT 1 FROM user_blood_requests ur WHERE ur.donation_request_id = dr.donation_request_id
        AND ur.status = 'PENDING') AS claimed
      FROM donation_requests dr JOIN hospitals h ON h.hospital_id = dr.hospital_id
      ORDER BY (dr.status = 'PENDING') DESC, dr.created_at DESC, dr.donation_request_id DESC`)
  ]);
  res.json({ blood: blood.rows, donations: donations.rows });
}));

app.get('/api/management/requests/:id/replacements', asyncRoute(async (req, res) => {
  const id = Number(req.params.id);
  if (!Number.isSafeInteger(id) || id < 1) return res.status(400).json({ error: 'Invalid request ID.' });
  const { rows } = await pool.query(`SELECT bu.unit_id, bu.unit_code, bu.blood_group, bu.expiry_date
    FROM portal_blood_management r JOIN blood_units bu ON bu.hospital_id = r.hospital_id
    JOIN compatibility_rules cr ON cr.donor_blood_group = bu.blood_group
      AND cr.recipient_blood_group = r.recipient_group AND cr.component_type = bu.component_type AND cr.is_compatible
    WHERE r.user_request_id = $1 AND r.status = 'PENDING' AND bu.status = 'AVAILABLE'
      AND bu.expiry_date >= GREATEST(CURRENT_DATE, COALESCE((r.appointment_at AT TIME ZONE COALESCE((SELECT time_zone FROM hospital_donation_settings WHERE hospital_id=r.hospital_id), 'America/Los_Angeles'))::date, CURRENT_DATE))
    ORDER BY bu.expiry_date, bu.unit_id`, [id]);
  res.json(rows);
}));

app.post('/api/management/:type/:id/:action', asyncRoute(async (req, res) => {
  const id = Number(req.params.id);
  if (!Number.isSafeInteger(id) || id < 1) return res.status(400).json({ error: 'Invalid request ID.' });
  const { type, action } = req.params;
  let query, params;
  if (type === 'donations' && action === 'complete') {
    const { dateOfBirth, expiryDate, screened } = req.body;
    if (!dateOfBirth || !expiryDate || screened !== true) return res.status(400).json({ error: 'Date of birth, expiry date and screening confirmation are required.' });
    query = 'SELECT complete_portal_donation($1, $2::date, $3::date, $4)'; params = [id, dateOfBirth, expiryDate, screened];
  } else if (type === 'blood' && action === 'complete') {
    query = 'SELECT fulfill_portal_request($1)'; params = [id];
  } else if (action === 'schedule' && ['blood','donations'].includes(type)) {
    const { appointmentAt, doctorName } = req.body;
    if (typeof appointmentAt !== 'string' || Number.isNaN(Date.parse(appointmentAt)) || typeof doctorName !== 'string' || !doctorName.trim())
      return res.status(400).json({ error: 'Appointment time and doctor are required.' });
    query = 'SELECT schedule_portal_appointment($1, $2, $3::timestamptz, $4)'; params = [type, id, appointmentAt, doctorName];
  } else if (type === 'blood' && action === 'replace') {
    const { unitId } = req.body;
    if (!Number.isSafeInteger(unitId) || unitId < 1) return res.status(400).json({ error: 'Select a replacement unit.' });
    query = 'SELECT replace_portal_blood_unit($1, $2)'; params = [id, unitId];
  } else if (action === 'cancel' && type === 'blood') {
    query = 'SELECT cancel_portal_blood_request($1)'; params = [id];
  } else if (action === 'cancel' && type === 'donations') {
    query = 'SELECT cancel_portal_donation($1)'; params = [id];
  } else return res.status(404).json({ error: 'Unknown management action.' });
  await pool.query(query, params);
  res.json({ ok: true });
}));

app.use((error, _req, res, _next) => {
  if (error.code === 'P0001' || error.code === '23505') return res.status(409).json({ error: error.message });
  if (['23503', '23514', '22007', '22008'].includes(error.code)) return res.status(400).json({ error: 'Invalid request details.' });
  console.error(error);
  res.status(500).json({ error: error.message || 'Internal server error' });
});

const port = Number(process.env.PORT || 4000);
app.listen(port, () => console.log(`API listening on http://localhost:${port}`));

