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

app.get('/api/patients', asyncRoute(async (_req, res) => {
  const result = await pool.query(`
    SELECT
      p.patient_id,
      CONCAT(p.first_name, ' ', p.last_name) AS patient,
      p.blood_group,
      p.hospital_id,
      h.hospital_name
    FROM patients p
    JOIN hospitals h ON h.hospital_id = p.hospital_id
    ORDER BY p.last_name, p.first_name
  `);
  res.json(result.rows);
}));

app.get('/api/requests', asyncRoute(async (_req, res) => {
  const result = await pool.query(`
    SELECT
      br.request_id,
      CONCAT(p.first_name, ' ', p.last_name) AS patient,
      h.hospital_name,
      br.requested_blood_group,
      br.component_type,
      br.quantity_required,
      br.priority,
      br.status,
      br.request_date,
      COUNT(t.transfusion_id) FILTER (
        WHERE t.outcome = 'COMPLETED'
      )::int AS fulfilled_quantity
    FROM blood_requests br
    JOIN patients p ON p.patient_id = br.patient_id
    JOIN hospitals h ON h.hospital_id = br.hospital_id
    LEFT JOIN transfusions t ON t.request_id = br.request_id
    WHERE br.status <> 'CANCELLED'
    GROUP BY br.request_id, p.first_name, p.last_name, h.hospital_name
    ORDER BY
      CASE br.priority
        WHEN 'URGENT' THEN 1
        WHEN 'HIGH' THEN 2
        ELSE 3
      END,
      br.request_date DESC
  `);
  res.json(result.rows);
}));

app.post('/api/requests', asyncRoute(async (req, res) => {
  const {
    patientId,
    hospitalId,
    componentType = 'WHOLE_BLOOD',
    quantity,
    priority = 'NORMAL'
  } = req.body;

  if (
    ![patientId, hospitalId, quantity].every(Number.isInteger) ||
    patientId < 1 ||
    hospitalId < 1 ||
    quantity < 1
  ) {
    return res.status(400).json({
      error: 'Patient, hospital, and positive quantity are required.'
    });
  }

  const patientResult = await pool.query(
    'SELECT blood_group FROM patients WHERE patient_id = $1',
    [patientId]
  );

  if (!patientResult.rows[0]) {
    return res.status(404).json({ error: 'The selected patient was not found.' });
  }

  const patientBloodGroup = patientResult.rows[0].blood_group;

  const client = await pool.connect();

  try {
    await client.query('BEGIN');

    // 1. Create request
    const inserted = await client.query(`
      INSERT INTO blood_requests (
        patient_id,
        hospital_id,
        requested_blood_group,
        component_type,
        quantity_required,
        priority
      )
      VALUES ($1, $2, $3, $4, $5, $6)
      RETURNING request_id
    `, [patientId, hospitalId, patientBloodGroup, componentType, quantity, priority]);

    const requestId = inserted.rows[0].request_id;

    // 2. Automatically fulfill using existing database function
    await client.query(
      'SELECT fulfill_blood_request($1, $2)',
      [requestId, quantity]
    );

    // 3. Retrieve request status and fulfillment quantity
    const summaryResult = await client.query(`
      SELECT
        br.request_id AS "requestId",
        br.requested_blood_group AS "recipientGroup",
        br.component_type AS "componentType",
        br.quantity_required AS "quantityRequired",
        br.status AS "status",
        COUNT(t.unit_id) FILTER (
          WHERE t.outcome = 'COMPLETED'
        )::int AS "fulfilledQuantity"
      FROM blood_requests br
      LEFT JOIN transfusions t
        ON t.request_id = br.request_id
      WHERE br.request_id = $1
      GROUP BY br.request_id
    `, [requestId]);

    const summary = summaryResult.rows[0];

    // 4. Retrieve allocated blood units
    const unitsResult = await client.query(`
      SELECT
        bu.unit_code AS "unitCode",
        bu.blood_group AS "bloodGroup",
        bu.component_type AS "componentType",
        bu.expiry_date AS "expiryDate"
      FROM transfusions t
      JOIN blood_units bu
        ON bu.unit_id = t.unit_id
      WHERE t.request_id = $1
        AND t.outcome = 'COMPLETED'
      ORDER BY bu.expiry_date, bu.unit_code
    `, [requestId]);

    const fulfilledQuantity = Number(summary.fulfilledQuantity);
    const quantityRequired = Number(summary.quantityRequired);

    await client.query('COMMIT');

    res.status(201).json({
      ...summary,
      fulfilledQuantity,
      remainingQuantity: quantityRequired - fulfilledQuantity,
      allocatedUnits: unitsResult.rows
    });

  } catch (error) {
    await client.query('ROLLBACK');
    throw error;
  } finally {
    client.release();
  }
}));

app.get('/api/compatibility/donors', asyncRoute(async (req, res) => {
  const { recipientGroup, componentType = 'WHOLE_BLOOD' } = req.query;
  if (!recipientGroup) {
    return res.status(400).json({ error: 'recipientGroup is required'});
  }
  const result = await pool.query(`
    SELECT donor_blood_group
    FROM compatibility_rules
    WHERE recipient_blood_group = $1 AND component_type = $2 AND is_compatible = TRUE
    ORDER BY donor_blood_group`, 
    [recipientGroup, componentType]);
  res.json({ donorGroups: result.rows.map(row => row.donor_blood_group)});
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
  const quantity = Number(req.body?.quantity ?? 1);

  if (!Number.isInteger(requestId) || requestId < 1 || !Number.isInteger(quantity) || quantity < 1) {
    return res.status(400).json({ error: 'A valid request ID and positive quantity are required.' });
  }

  const client = await pool.connect();

  try {
    await client.query('BEGIN');

    const reservedResult = await client.query(
      'SELECT fulfill_blood_request($1, $2) AS reserved_units',
      [requestId, quantity]
    );

    const summaryResult = await client.query(`
      SELECT
        br.request_id AS "requestId",
        br.requested_blood_group AS "recipientGroup",
        br.component_type AS "componentType",
        br.quantity_required AS "quantityRequired",
        br.status,
        COUNT(t.transfusion_id) FILTER (
          WHERE t.outcome = 'COMPLETED'
        )::int AS "fulfilledQuantity"
      FROM blood_requests br
      LEFT JOIN transfusions t ON t.request_id = br.request_id
      WHERE br.request_id = $1
      GROUP BY br.request_id
    `, [requestId]);

    if (!summaryResult.rows[0]) {
      return res.status(404).json({ error: `Request ${requestId} was not found.` });
    }

    const summary = summaryResult.rows[0];
    const fulfilledQuantity = Number(summary.fulfilledQuantity);
    const quantityRequired = Number(summary.quantityRequired);

    await client.query('COMMIT');

    res.json({
      requestId,
      reserved_units: Number(reservedResult.rows[0].reserved_units),
      status: summary.status,
      fulfilledQuantity,
      remainingQuantity: quantityRequired - fulfilledQuantity
    });
  } catch (error) {
    await client.query('ROLLBACK');
    throw error;
  } finally {
    client.release();
  }
}));

app.delete('/api/requests/:id', asyncRoute(async (req, res) => {
  const requestId = Number(req.params.id);

  if (!Number.isInteger(requestId) || requestId < 1) {
    return res.status(400).json({ error: 'A valid request ID is required.' });
  }

  const result = await pool.query(`
    UPDATE blood_requests
    SET status = 'CANCELLED'
    WHERE request_id = $1
      AND status IN ('PENDING', 'PARTIALLY_FULFILLED')
    RETURNING request_id
  `, [requestId]);

  if (!result.rows[0]) {
    const existing = await pool.query(
      'SELECT status FROM blood_requests WHERE request_id = $1',
      [requestId]
    );

    if (!existing.rows[0]) {
      return res.status(404).json({ error: `Request ${requestId} was not found.` });
    }

    return res.status(409).json({
      error: 'Only pending or partially fulfilled requests can be removed.'
    });
  }

  res.json({ requestId, status: 'CANCELLED' });
}));

app.use((error, _req, res, _next) => {
  console.error(error);
  res.status(500).json({ error: error.message || 'Internal server error' });
});

const port = Number(process.env.PORT || 4000);
app.listen(port, () => console.log(`API listening on http://localhost:${port}`));
