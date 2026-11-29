-- Geographic search runs entirely in PostgreSQL using hospital coordinates.
CREATE OR REPLACE FUNCTION find_nearby_blood(
  p_recipient_group TEXT,
  p_latitude DOUBLE PRECISION,
  p_longitude DOUBLE PRECISION
)
RETURNS TABLE (
  source_type TEXT,
  source_id BIGINT,
  blood_group VARCHAR,
  hospital_name VARCHAR,
  city VARCHAR,
  state CHAR(2),
  distance_km DOUBLE PRECISION
)
LANGUAGE SQL STABLE AS $$
  WITH sources AS (
    SELECT 'inventory'::TEXT AS source_type, bu.unit_id AS source_id, bu.blood_group,
           h.hospital_name, h.city, h.state, h.latitude, h.longitude
    FROM blood_units bu
    JOIN hospitals h ON h.hospital_id = bu.hospital_id
    JOIN compatibility_rules cr ON cr.donor_blood_group = bu.blood_group
      AND cr.recipient_blood_group = p_recipient_group
      AND cr.component_type = bu.component_type AND cr.is_compatible
    WHERE bu.status = 'AVAILABLE' AND bu.expiry_date >= CURRENT_DATE
      AND bu.component_type = 'WHOLE_BLOOD'
    UNION ALL
    SELECT 'donor'::TEXT, dr.donation_request_id, dr.blood_group,
           h.hospital_name, h.city, h.state, h.latitude, h.longitude
    FROM donation_requests dr
    JOIN hospitals h ON h.hospital_id = dr.hospital_id
    JOIN compatibility_rules cr ON cr.donor_blood_group = dr.blood_group
      AND cr.recipient_blood_group = p_recipient_group
      AND cr.component_type = 'WHOLE_BLOOD' AND cr.is_compatible
    WHERE dr.status = 'PENDING' AND NOT EXISTS (
      SELECT 1 FROM user_blood_requests ur
      WHERE ur.donation_request_id = dr.donation_request_id AND ur.status IN ('PENDING','DONE')
    )
  )
  SELECT s.source_type, s.source_id, s.blood_group, s.hospital_name, s.city, s.state,
    6371 * acos(least(1.0, greatest(-1.0,
      sin(radians(p_latitude)) * sin(radians(s.latitude))
      + cos(radians(p_latitude)) * cos(radians(s.latitude))
      * cos(radians(s.longitude - p_longitude))))) AS distance_km
  FROM sources s
  WHERE s.latitude IS NOT NULL AND s.longitude IS NOT NULL
  ORDER BY distance_km, s.hospital_name, s.source_type, s.source_id;
$$;
