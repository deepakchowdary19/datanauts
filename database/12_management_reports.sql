-- Management reports. Counts of available units exclude expired stock.
CREATE OR REPLACE VIEW hospital_stock_report AS
WITH blood_groups(blood_group) AS (
  VALUES ('O-'),('O+'),('A-'),('A+'),('B-'),('B+'),('AB-'),('AB+')
)
SELECT h.hospital_id, h.hospital_name, bg.blood_group,
       COUNT(bu.unit_id) FILTER (WHERE bu.status = 'AVAILABLE' AND bu.expiry_date >= CURRENT_DATE)::int AS available_units,
       COUNT(bu.unit_id) FILTER (WHERE bu.status = 'RESERVED' AND bu.expiry_date >= CURRENT_DATE)::int AS reserved_units,
       COUNT(bu.unit_id) FILTER (WHERE bu.status IN ('AVAILABLE','RESERVED') AND bu.expiry_date BETWEEN CURRENT_DATE AND CURRENT_DATE + 7)::int AS expiring_soon,
       COUNT(bu.unit_id) FILTER (WHERE bu.status = 'EXPIRED' OR (bu.status IN ('AVAILABLE','RESERVED') AND bu.expiry_date < CURRENT_DATE))::int AS expired_units
FROM hospitals h CROSS JOIN blood_groups bg
LEFT JOIN blood_units bu ON bu.hospital_id = h.hospital_id
  AND bu.blood_group = bg.blood_group AND bu.component_type = 'WHOLE_BLOOD'
GROUP BY h.hospital_id, h.hospital_name, bg.blood_group;

-- Separate aggregate prevents a donor's donation count from multiplying when it produces multiple units.
CREATE OR REPLACE VIEW donor_contribution_report AS
WITH unit_totals AS (
  SELECT d.donor_id, d.hospital_id, COUNT(DISTINCT d.donation_id)::int AS donations,
         COUNT(bu.unit_id)::int AS units, MAX(d.donation_date) AS last_donation
  FROM donations d LEFT JOIN blood_units bu ON bu.donation_id = d.donation_id
  GROUP BY d.donor_id, d.hospital_id
)
SELECT donor.donor_id, donor.first_name, donor.last_name, donor.blood_group,
       h.hospital_id, h.hospital_name, totals.donations, totals.units, totals.last_donation,
       DENSE_RANK() OVER (PARTITION BY h.hospital_id ORDER BY totals.donations DESC, totals.units DESC) AS hospital_rank
FROM unit_totals totals JOIN donors donor ON donor.donor_id = totals.donor_id
JOIN hospitals h ON h.hospital_id = totals.hospital_id;

-- One inventory option per hospital, plus one option per unclaimed donor offer.
CREATE OR REPLACE FUNCTION find_nearby_blood_options(p_group TEXT, p_lat DOUBLE PRECISION, p_lon DOUBLE PRECISION)
RETURNS TABLE(source_type TEXT, source_id BIGINT, hospital_id BIGINT, blood_group VARCHAR,
  hospital_name VARCHAR, city VARCHAR, state CHAR(2), distance_km DOUBLE PRECISION, available_units BIGINT)
LANGUAGE SQL STABLE AS $$
WITH inventory AS (
  SELECT h.hospital_id, h.hospital_name, h.city, h.state, h.latitude, h.longitude, COUNT(*)::bigint AS available_units
  FROM hospitals h JOIN blood_units bu ON bu.hospital_id = h.hospital_id
  JOIN compatibility_rules cr ON cr.donor_blood_group = bu.blood_group AND cr.recipient_blood_group = p_group
    AND cr.component_type = bu.component_type AND cr.is_compatible
  WHERE bu.status = 'AVAILABLE' AND bu.expiry_date >= CURRENT_DATE AND bu.component_type = 'WHOLE_BLOOD'
  GROUP BY h.hospital_id
), options AS (
  SELECT 'inventory'::TEXT AS source_type, i.hospital_id AS source_id, i.hospital_id, p_group::VARCHAR AS blood_group,
    i.hospital_name, i.city, i.state, i.latitude, i.longitude, i.available_units FROM inventory i
  UNION ALL
  SELECT 'donor'::TEXT, dr.donation_request_id, h.hospital_id, dr.blood_group,
    h.hospital_name, h.city, h.state, h.latitude, h.longitude, 1::BIGINT
  FROM donation_requests dr JOIN hospitals h ON h.hospital_id = dr.hospital_id
  JOIN compatibility_rules cr ON cr.donor_blood_group = dr.blood_group AND cr.recipient_blood_group = p_group
    AND cr.component_type = 'WHOLE_BLOOD' AND cr.is_compatible
  WHERE dr.status = 'PENDING' AND NOT EXISTS (SELECT 1 FROM user_blood_requests r
    WHERE r.donation_request_id = dr.donation_request_id AND r.status IN ('PENDING','DONE'))
)
SELECT o.source_type, o.source_id, o.hospital_id, o.blood_group, o.hospital_name, o.city, o.state,
  6371 * acos(least(1.0, greatest(-1.0, sin(radians(p_lat)) * sin(radians(o.latitude))
    + cos(radians(p_lat)) * cos(radians(o.latitude)) * cos(radians(o.longitude - p_lon))))) AS distance_km,
  o.available_units
FROM options o WHERE o.latitude IS NOT NULL AND o.longitude IS NOT NULL
ORDER BY distance_km, o.hospital_name, o.source_type, o.source_id;
$$;

-- Aggregate each source separately before joining, avoiding fan-out and double counting.
CREATE OR REPLACE VIEW hospital_monthly_activity AS
WITH months AS (SELECT generate_series(date_trunc('month',CURRENT_DATE) - INTERVAL '11 months',
                                      date_trunc('month',CURRENT_DATE), INTERVAL '1 month')::date AS month),
inflow AS (SELECT hospital_id, date_trunc('month',collection_date)::date AS month, count(*)::int AS units_received
           FROM blood_units GROUP BY hospital_id, date_trunc('month',collection_date)::date),
outflow AS (SELECT bu.hospital_id, date_trunc('month',ru.issued_at)::date AS month, count(*)::int AS units_issued
            FROM user_request_units ru JOIN blood_units bu ON bu.unit_id=ru.unit_id
            WHERE ru.state='ISSUED' AND ru.issued_at IS NOT NULL GROUP BY bu.hospital_id,date_trunc('month',ru.issued_at)::date),
blood_traffic AS (SELECT hospital_id, date_trunc('month',created_at)::date AS month, count(*)::int AS blood_requests
                  FROM user_blood_requests GROUP BY hospital_id,date_trunc('month',created_at)::date),
donation_traffic AS (SELECT hospital_id, date_trunc('month',created_at)::date AS month, count(*)::int AS donation_requests
                     FROM donation_requests GROUP BY hospital_id,date_trunc('month',created_at)::date)
SELECT h.hospital_id, h.hospital_name, m.month, COALESCE(i.units_received,0) AS units_received,
       COALESCE(o.units_issued,0) AS units_issued, COALESCE(b.blood_requests,0) AS blood_requests,
       COALESCE(d.donation_requests,0) AS donation_requests
FROM hospitals h CROSS JOIN months m
LEFT JOIN inflow i ON i.hospital_id=h.hospital_id AND i.month=m.month
LEFT JOIN outflow o ON o.hospital_id=h.hospital_id AND o.month=m.month
LEFT JOIN blood_traffic b ON b.hospital_id=h.hospital_id AND b.month=m.month
LEFT JOIN donation_traffic d ON d.hospital_id=h.hospital_id AND d.month=m.month;

CREATE OR REPLACE VIEW hospital_fulfillment_report AS
SELECT h.hospital_id, h.hospital_name,
  COUNT(r.user_request_id) FILTER (WHERE r.status='PENDING')::int AS pending,
  COUNT(r.user_request_id) FILTER (WHERE r.status='DONE')::int AS fulfilled,
  COUNT(r.user_request_id) FILTER (WHERE r.status='CANCELLED')::int AS cancelled,
  ROUND(AVG(EXTRACT(EPOCH FROM (r.fulfilled_at-r.created_at))/3600) FILTER
    (WHERE r.status='DONE' AND r.fulfilled_at IS NOT NULL)::numeric, 1) AS avg_hours,
  ROUND(100.0 * COUNT(r.user_request_id) FILTER (WHERE r.status='DONE') /
    NULLIF(COUNT(r.user_request_id) FILTER (WHERE r.status IN ('DONE','CANCELLED')),0), 1) AS fulfillment_rate
FROM hospitals h LEFT JOIN user_blood_requests r ON r.hospital_id=h.hospital_id
GROUP BY h.hospital_id, h.hospital_name;

-- Supporting indexes for the report and allocation predicates.
CREATE INDEX IF NOT EXISTS idx_portal_requests_hospital_status ON user_blood_requests(hospital_id, status, created_at);
CREATE INDEX IF NOT EXISTS idx_donation_requests_hospital_status ON donation_requests(hospital_id, status, appointment_at);
CREATE INDEX IF NOT EXISTS idx_request_units_issue_time ON user_request_units(issued_at) WHERE state = 'ISSUED';
CREATE INDEX IF NOT EXISTS idx_units_available_hospital_group_expiry ON blood_units(hospital_id, blood_group, expiry_date) WHERE status = 'AVAILABLE';
