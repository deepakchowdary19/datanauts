-- Run once on existing databases; also runs automatically on first Docker startup.
ALTER TABLE hospitals ADD COLUMN IF NOT EXISTS latitude DOUBLE PRECISION;
ALTER TABLE hospitals ADD COLUMN IF NOT EXISTS longitude DOUBLE PRECISION;
-- Approximate city coordinates for the sample hospitals.
UPDATE hospitals SET latitude = 37.3382, longitude = -121.8863 WHERE city = 'San Jose' AND latitude IS NULL;
UPDATE hospitals SET latitude = 37.7749, longitude = -122.4194 WHERE city = 'San Francisco' AND latitude IS NULL;
UPDATE hospitals SET latitude = 37.3541, longitude = -121.9552 WHERE city = 'Santa Clara' AND latitude IS NULL;

CREATE TABLE IF NOT EXISTS donation_requests (
  donation_request_id BIGSERIAL PRIMARY KEY,
  donor_name TEXT NOT NULL CHECK (length(trim(donor_name)) > 0),
  phone TEXT NOT NULL CHECK (length(trim(phone)) > 0),
  blood_group VARCHAR(3) NOT NULL CHECK (blood_group IN ('O-','O+','A-','A+','B-','B+','AB-','AB+')),
  hospital_id BIGINT NOT NULL REFERENCES hospitals(hospital_id),
  status VARCHAR(10) NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING','DONE','CANCELLED')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS user_blood_requests (
  user_request_id BIGSERIAL PRIMARY KEY,
  requester_name TEXT NOT NULL CHECK (length(trim(requester_name)) > 0),
  phone TEXT NOT NULL CHECK (length(trim(phone)) > 0),
  recipient_group VARCHAR(3) NOT NULL CHECK (recipient_group IN ('O-','O+','A-','A+','B-','B+','AB-','AB+')),
  unit_id BIGINT REFERENCES blood_units(unit_id),
  donation_request_id BIGINT REFERENCES donation_requests(donation_request_id),
  status VARCHAR(10) NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING','DONE','CANCELLED')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CHECK ((unit_id IS NOT NULL)::int + (donation_request_id IS NOT NULL)::int = 1)
);
CREATE UNIQUE INDEX IF NOT EXISTS user_request_active_unit ON user_blood_requests (unit_id) WHERE status = 'PENDING' AND unit_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS user_request_active_offer ON user_blood_requests (donation_request_id) WHERE status = 'PENDING' AND donation_request_id IS NOT NULL;

-- Lock the selected source and reserve it in the same transaction as the request.
CREATE OR REPLACE FUNCTION reserve_user_blood(p_type TEXT, p_source BIGINT, p_group TEXT, p_name TEXT, p_phone TEXT)
RETURNS BIGINT LANGUAGE plpgsql AS $$
DECLARE v_group TEXT; v_component TEXT; v_status TEXT; v_expiry DATE; v_id BIGINT;
BEGIN
  IF p_type = 'inventory' THEN
    SELECT blood_group, component_type, status, expiry_date INTO v_group, v_component, v_status, v_expiry
    FROM blood_units WHERE unit_id = p_source FOR UPDATE;
    IF NOT FOUND OR v_status <> 'AVAILABLE' OR v_expiry < CURRENT_DATE THEN
      RAISE EXCEPTION 'This blood option is no longer available' USING ERRCODE = 'P0001';
    END IF;
  ELSIF p_type = 'donor' THEN
    SELECT blood_group, status INTO v_group, v_status FROM donation_requests
    WHERE donation_request_id = p_source FOR UPDATE;
    v_component := 'WHOLE_BLOOD';
    IF NOT FOUND OR v_status <> 'PENDING' OR EXISTS (
      SELECT 1 FROM user_blood_requests WHERE donation_request_id = p_source AND status IN ('PENDING','DONE')
    ) THEN
      RAISE EXCEPTION 'This donor offer is no longer available' USING ERRCODE = 'P0001';
    END IF;
  ELSE
    RAISE EXCEPTION 'Invalid blood option' USING ERRCODE = 'P0001';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM compatibility_rules WHERE donor_blood_group = v_group
      AND recipient_blood_group = p_group AND component_type = v_component AND is_compatible) THEN
    RAISE EXCEPTION 'This option is not compatible with the requested group' USING ERRCODE = 'P0001';
  END IF;
  IF p_type = 'inventory' THEN UPDATE blood_units SET status = 'RESERVED' WHERE unit_id = p_source; END IF;
  INSERT INTO user_blood_requests (requester_name, phone, recipient_group, unit_id, donation_request_id)
  VALUES (trim(p_name), trim(p_phone), p_group,
          CASE WHEN p_type = 'inventory' THEN p_source END,
          CASE WHEN p_type = 'donor' THEN p_source END)
  RETURNING user_request_id INTO v_id;
  RETURN v_id;
END;
$$;
