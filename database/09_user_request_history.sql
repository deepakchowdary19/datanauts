-- A browser identifier links new requests to the same browser between visits.
ALTER TABLE user_blood_requests ADD COLUMN IF NOT EXISTS client_token UUID;
ALTER TABLE donation_requests ADD COLUMN IF NOT EXISTS client_token UUID;
ALTER TABLE user_blood_requests ADD COLUMN IF NOT EXISTS visit_date DATE NOT NULL DEFAULT CURRENT_DATE;
ALTER TABLE donation_requests ADD COLUMN IF NOT EXISTS visit_date DATE NOT NULL DEFAULT CURRENT_DATE;
CREATE INDEX IF NOT EXISTS user_blood_requests_client_idx ON user_blood_requests(client_token);
CREATE INDEX IF NOT EXISTS donation_requests_client_idx ON donation_requests(client_token);

-- The existing reservation function and owner assignment run in the same transaction.
CREATE OR REPLACE FUNCTION reserve_user_blood_owned(
  p_type TEXT, p_source BIGINT, p_group TEXT, p_name TEXT, p_phone TEXT, p_client UUID
) RETURNS BIGINT LANGUAGE plpgsql AS $$
DECLARE v_id BIGINT;
BEGIN
  IF p_client IS NULL THEN RAISE EXCEPTION 'Missing browser identifier' USING ERRCODE = '22023'; END IF;
  v_id := reserve_user_blood(p_type, p_source, p_group, p_name, p_phone);
  UPDATE user_blood_requests SET client_token = p_client WHERE user_request_id = v_id;
  RETURN v_id;
END;
$$;
