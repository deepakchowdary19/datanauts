-- Multi-unit requests and appointments. Preserve existing records and transfusion history.
ALTER TABLE user_blood_requests ADD COLUMN IF NOT EXISTS hospital_id BIGINT REFERENCES hospitals(hospital_id);
ALTER TABLE user_blood_requests ADD COLUMN IF NOT EXISTS quantity_requested INTEGER NOT NULL DEFAULT 1 CHECK (quantity_requested > 0);
ALTER TABLE user_blood_requests ADD COLUMN IF NOT EXISTS fulfilled_at TIMESTAMPTZ;
ALTER TABLE user_blood_requests ADD COLUMN IF NOT EXISTS appointment_at TIMESTAMPTZ;
ALTER TABLE user_blood_requests ADD COLUMN IF NOT EXISTS doctor_name TEXT;
ALTER TABLE donation_requests ADD COLUMN IF NOT EXISTS appointment_at TIMESTAMPTZ;
ALTER TABLE donation_requests ADD COLUMN IF NOT EXISTS doctor_name TEXT;

UPDATE user_blood_requests r SET hospital_id = COALESCE(
  (SELECT hospital_id FROM blood_units WHERE unit_id = r.unit_id),
  (SELECT hospital_id FROM donation_requests WHERE donation_request_id = r.donation_request_id)
) WHERE r.hospital_id IS NULL;
ALTER TABLE user_blood_requests ALTER COLUMN hospital_id SET NOT NULL;
UPDATE user_blood_requests r SET fulfilled_at = t.transfusion_date
FROM transfusions t WHERE r.transfusion_id = t.transfusion_id AND r.status = 'DONE' AND r.fulfilled_at IS NULL;

CREATE TABLE IF NOT EXISTS user_request_units (
  user_request_id BIGINT NOT NULL REFERENCES user_blood_requests(user_request_id),
  unit_id BIGINT NOT NULL REFERENCES blood_units(unit_id),
  state VARCHAR(10) NOT NULL CHECK (state IN ('RESERVED','ISSUED','RELEASED')),
  issued_at TIMESTAMPTZ,
  PRIMARY KEY (user_request_id, unit_id)
);
CREATE UNIQUE INDEX IF NOT EXISTS one_active_user_unit ON user_request_units(unit_id) WHERE state IN ('RESERVED','ISSUED');
INSERT INTO user_request_units(user_request_id, unit_id, state, issued_at)
SELECT r.user_request_id, COALESCE(r.unit_id, d.result_unit_id),
       CASE r.status WHEN 'DONE' THEN 'ISSUED' WHEN 'CANCELLED' THEN 'RELEASED' ELSE 'RESERVED' END,
       CASE WHEN r.status = 'DONE' THEN r.fulfilled_at END
FROM user_blood_requests r LEFT JOIN donation_requests d ON d.donation_request_id = r.donation_request_id
WHERE COALESCE(r.unit_id, d.result_unit_id) IS NOT NULL
ON CONFLICT (user_request_id, unit_id) DO NOTHING;

-- The existing single-unit function remains usable. Populate hospital and its mapping automatically.
CREATE OR REPLACE FUNCTION portal_request_hospital_default() RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.hospital_id IS NULL THEN
    IF NEW.unit_id IS NOT NULL THEN SELECT hospital_id INTO NEW.hospital_id FROM blood_units WHERE unit_id = NEW.unit_id;
    ELSIF NEW.donation_request_id IS NOT NULL THEN SELECT hospital_id INTO NEW.hospital_id FROM donation_requests WHERE donation_request_id = NEW.donation_request_id;
    END IF;
  END IF;
  RETURN NEW;
END; $$;
DROP TRIGGER IF EXISTS trg_portal_request_hospital ON user_blood_requests;
CREATE TRIGGER trg_portal_request_hospital BEFORE INSERT ON user_blood_requests FOR EACH ROW EXECUTE FUNCTION portal_request_hospital_default();

CREATE OR REPLACE FUNCTION portal_request_single_unit_default() RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.unit_id IS NOT NULL THEN
    INSERT INTO user_request_units(user_request_id, unit_id, state) VALUES (NEW.user_request_id, NEW.unit_id, 'RESERVED')
      ON CONFLICT (user_request_id, unit_id) DO NOTHING;
  END IF;
  RETURN NEW;
END; $$;
DROP TRIGGER IF EXISTS trg_portal_request_single_unit ON user_blood_requests;
CREATE TRIGGER trg_portal_request_single_unit AFTER INSERT ON user_blood_requests FOR EACH ROW EXECUTE FUNCTION portal_request_single_unit_default();

CREATE OR REPLACE FUNCTION reserve_portal_quantity(p_type TEXT, p_source BIGINT, p_group TEXT, p_name TEXT, p_phone TEXT, p_client UUID, p_quantity INTEGER)
RETURNS BIGINT LANGUAGE plpgsql AS $$
DECLARE v_ids BIGINT[]; v_first BIGINT; v_id BIGINT; v_hospital BIGINT;
BEGIN
  IF p_client IS NULL OR p_quantity IS NULL OR p_quantity < 1 OR length(trim(p_name)) = 0 OR length(trim(p_phone)) = 0 THEN
    RAISE EXCEPTION 'Valid contact details and a positive quantity are required';
  END IF;
  IF p_type = 'donor' THEN
    IF p_quantity <> 1 THEN RAISE EXCEPTION 'A donor offer is for one unit'; END IF;
    v_id := reserve_user_blood_owned('donor', p_source, p_group, p_name, p_phone, p_client);
    RETURN v_id;
  ELSIF p_type <> 'inventory' THEN RAISE EXCEPTION 'Invalid blood option'; END IF;
  v_hospital := p_source;
  -- Skip rows held by other transactions; fail atomically if the full quantity cannot be locked.
  SELECT array_agg(unit_id ORDER BY expiry_date, unit_id) INTO v_ids FROM (
    SELECT bu.unit_id, bu.expiry_date FROM blood_units bu
    JOIN compatibility_rules cr ON cr.donor_blood_group = bu.blood_group
      AND cr.recipient_blood_group = p_group AND cr.component_type = bu.component_type AND cr.is_compatible
    WHERE bu.hospital_id = v_hospital AND bu.component_type = 'WHOLE_BLOOD'
      AND bu.status = 'AVAILABLE' AND bu.expiry_date >= CURRENT_DATE
    ORDER BY bu.expiry_date, bu.unit_id LIMIT p_quantity FOR UPDATE OF bu SKIP LOCKED
  ) locked;
  IF COALESCE(cardinality(v_ids), 0) <> p_quantity THEN
    RAISE EXCEPTION 'The requested quantity is no longer available; refresh and try again';
  END IF;
  v_first := v_ids[1];
  INSERT INTO user_blood_requests(requester_name, phone, recipient_group, unit_id, hospital_id, client_token, quantity_requested)
    VALUES(trim(p_name), trim(p_phone), p_group, v_first, v_hospital, p_client, p_quantity) RETURNING user_request_id INTO v_id;
  UPDATE blood_units SET status = 'RESERVED' WHERE unit_id = ANY(v_ids);
  INSERT INTO user_request_units(user_request_id, unit_id, state)
    SELECT v_id, unnest(v_ids), 'RESERVED' ON CONFLICT (user_request_id, unit_id) DO NOTHING;
  RETURN v_id;
END; $$;

-- Complete a pending donation, reserving the resulting unit if an offer was claimed.
CREATE OR REPLACE FUNCTION complete_portal_donation(p_id BIGINT, p_birth DATE, p_expiry DATE, p_screened BOOLEAN)
RETURNS BIGINT LANGUAGE plpgsql AS $$
DECLARE d donation_requests%ROWTYPE; v_donor BIGINT; v_donation BIGINT; v_unit BIGINT; v_request BIGINT;
BEGIN
  SELECT * INTO d FROM donation_requests WHERE donation_request_id = p_id FOR UPDATE;
  IF NOT FOUND OR d.status <> 'PENDING' THEN RAISE EXCEPTION 'Donation request is not pending'; END IF;
  IF p_birth IS NULL OR p_birth > CURRENT_DATE THEN RAISE EXCEPTION 'Enter a valid donor date of birth'; END IF;
  IF p_expiry IS NULL OR p_expiry <= CURRENT_DATE THEN RAISE EXCEPTION 'Expiry date must be after today'; END IF;
  IF p_screened IS DISTINCT FROM TRUE THEN RAISE EXCEPTION 'Confirm the donation screening before completion'; END IF;
  SELECT user_request_id INTO v_request FROM user_blood_requests WHERE donation_request_id = p_id AND status = 'PENDING' FOR UPDATE;
  INSERT INTO donors (first_name, last_name, date_of_birth, phone, blood_group)
    VALUES (d.donor_name, '', p_birth, d.phone, d.blood_group) RETURNING donor_id INTO v_donor;
  INSERT INTO donations (donor_id, hospital_id, donation_date, screening_status)
    VALUES (v_donor, d.hospital_id, CURRENT_DATE, 'APPROVED') RETURNING donation_id INTO v_donation;
  INSERT INTO blood_units (donation_id, hospital_id, unit_code, blood_group, component_type, collection_date, expiry_date, status)
    VALUES (v_donation, d.hospital_id, 'PORTAL-DONATION-' || p_id, d.blood_group, 'WHOLE_BLOOD', CURRENT_DATE, p_expiry,
            CASE WHEN v_request IS NOT NULL THEN 'RESERVED' ELSE 'AVAILABLE' END) RETURNING unit_id INTO v_unit;
  UPDATE donation_requests SET status = 'DONE', result_unit_id = v_unit WHERE donation_request_id = p_id;
  IF v_request IS NOT NULL THEN INSERT INTO user_request_units(user_request_id, unit_id, state) VALUES(v_request, v_unit, 'RESERVED'); END IF;
  RETURN v_unit;
END; $$;

-- Issue all reserved units together; no transfusion record is created by this workflow.
CREATE OR REPLACE FUNCTION fulfill_portal_request(p_id BIGINT)
RETURNS INTEGER LANGUAGE plpgsql AS $$
DECLARE r user_blood_requests%ROWTYPE; v_offer BIGINT; v_bad INTEGER; v_count INTEGER;
BEGIN
  SELECT donation_request_id INTO v_offer FROM user_blood_requests WHERE user_request_id = p_id;
  IF v_offer IS NOT NULL THEN PERFORM 1 FROM donation_requests WHERE donation_request_id = v_offer FOR UPDATE; END IF;
  SELECT * INTO r FROM user_blood_requests WHERE user_request_id = p_id FOR UPDATE;
  IF NOT FOUND OR r.status <> 'PENDING' THEN RAISE EXCEPTION 'Blood request is not pending'; END IF;
  IF r.donation_request_id IS DISTINCT FROM v_offer THEN RAISE EXCEPTION 'Blood source changed; refresh and retry'; END IF;
  PERFORM 1 FROM blood_units bu JOIN user_request_units ru ON ru.unit_id = bu.unit_id
    WHERE ru.user_request_id = p_id AND ru.state = 'RESERVED' ORDER BY bu.unit_id FOR UPDATE OF bu;
  SELECT COUNT(*), COUNT(*) FILTER (WHERE bu.status <> 'RESERVED' OR bu.expiry_date < CURRENT_DATE
      OR bu.hospital_id <> r.hospital_id OR NOT EXISTS (SELECT 1 FROM compatibility_rules cr
        WHERE cr.donor_blood_group = bu.blood_group AND cr.recipient_blood_group = r.recipient_group
          AND cr.component_type = bu.component_type AND cr.is_compatible))
    INTO v_count, v_bad FROM user_request_units ru JOIN blood_units bu ON bu.unit_id = ru.unit_id
    WHERE ru.user_request_id = p_id AND ru.state = 'RESERVED';
  IF v_count <> r.quantity_requested OR v_bad > 0 THEN
    RAISE EXCEPTION 'Not all requested units are reserved and valid; select a replacement or wait for the donor';
  END IF;
  UPDATE blood_units SET status = 'USED' WHERE unit_id IN
    (SELECT unit_id FROM user_request_units WHERE user_request_id = p_id AND state = 'RESERVED');
  UPDATE user_request_units SET state = 'ISSUED', issued_at = CURRENT_TIMESTAMP WHERE user_request_id = p_id AND state = 'RESERVED';
  UPDATE user_blood_requests SET status = 'DONE', fulfilled_at = CURRENT_TIMESTAMP WHERE user_request_id = p_id;
  RETURN v_count;
END; $$;

-- Compatibility wrapper for older callers; the new workflow no longer creates transfusions.
CREATE OR REPLACE FUNCTION complete_portal_blood_request(p_id BIGINT, p_birth DATE, p_volume INTEGER)
RETURNS BIGINT LANGUAGE plpgsql AS $$
BEGIN
  RETURN fulfill_portal_request(p_id);
END; $$;

CREATE OR REPLACE FUNCTION cancel_portal_blood_request(p_id BIGINT) RETURNS VOID LANGUAGE plpgsql AS $$
DECLARE r user_blood_requests%ROWTYPE; v_offer BIGINT;
BEGIN
  SELECT donation_request_id INTO v_offer FROM user_blood_requests WHERE user_request_id = p_id;
  IF v_offer IS NOT NULL THEN PERFORM 1 FROM donation_requests WHERE donation_request_id = v_offer FOR UPDATE; END IF;
  SELECT * INTO r FROM user_blood_requests WHERE user_request_id = p_id FOR UPDATE;
  IF NOT FOUND OR r.status <> 'PENDING' THEN RAISE EXCEPTION 'Blood request is not pending'; END IF;
  IF r.donation_request_id IS DISTINCT FROM v_offer THEN RAISE EXCEPTION 'Blood source changed; refresh and retry'; END IF;
  UPDATE blood_units SET status = CASE WHEN expiry_date < CURRENT_DATE THEN 'EXPIRED' ELSE 'AVAILABLE' END
    WHERE status = 'RESERVED' AND unit_id IN (SELECT unit_id FROM user_request_units WHERE user_request_id = p_id AND state = 'RESERVED');
  UPDATE user_request_units SET state = 'RELEASED' WHERE user_request_id = p_id AND state = 'RESERVED';
  UPDATE user_blood_requests SET status = 'CANCELLED' WHERE user_request_id = p_id;
END; $$;

CREATE OR REPLACE FUNCTION replace_portal_blood_unit(p_id BIGINT, p_unit_id BIGINT) RETURNS VOID LANGUAGE plpgsql AS $$
DECLARE r user_blood_requests%ROWTYPE; v_offer BIGINT; v_old BIGINT; u blood_units%ROWTYPE;
BEGIN
  SELECT donation_request_id INTO v_offer FROM user_blood_requests WHERE user_request_id = p_id;
  IF v_offer IS NOT NULL THEN PERFORM 1 FROM donation_requests WHERE donation_request_id = v_offer FOR UPDATE; END IF;
  SELECT * INTO r FROM user_blood_requests WHERE user_request_id = p_id FOR UPDATE;
  IF NOT FOUND OR r.status <> 'PENDING' THEN RAISE EXCEPTION 'Blood request is not pending'; END IF;
  IF r.donation_request_id IS DISTINCT FROM v_offer THEN RAISE EXCEPTION 'Blood source changed; refresh and retry'; END IF;
  SELECT ru.unit_id INTO v_old FROM user_request_units ru JOIN blood_units bu ON bu.unit_id = ru.unit_id
    WHERE ru.user_request_id = p_id AND ru.state = 'RESERVED'
    ORDER BY (bu.status <> 'RESERVED' OR bu.expiry_date < CURRENT_DATE) DESC, bu.unit_id LIMIT 1;
  PERFORM 1 FROM blood_units WHERE unit_id IN (v_old, p_unit_id) ORDER BY unit_id FOR UPDATE;
  SELECT * INTO u FROM blood_units WHERE unit_id = p_unit_id;
  IF NOT FOUND OR u.status <> 'AVAILABLE' OR u.expiry_date < CURRENT_DATE OR u.hospital_id <> r.hospital_id THEN
    RAISE EXCEPTION 'Replacement must be an available, unexpired unit at the same hospital'; END IF;
  IF NOT EXISTS (SELECT 1 FROM compatibility_rules cr WHERE cr.donor_blood_group = u.blood_group
    AND cr.recipient_blood_group = r.recipient_group AND cr.component_type = u.component_type AND cr.is_compatible) THEN
    RAISE EXCEPTION 'Replacement unit is not compatible'; END IF;
  IF v_old IS NOT NULL THEN
    UPDATE blood_units SET status = CASE WHEN expiry_date < CURRENT_DATE THEN 'EXPIRED' ELSE 'AVAILABLE' END WHERE unit_id = v_old AND status = 'RESERVED';
    UPDATE user_request_units SET state = 'RELEASED' WHERE user_request_id = p_id AND unit_id = v_old;
  END IF;
  UPDATE blood_units SET status = 'RESERVED' WHERE unit_id = p_unit_id;
  INSERT INTO user_request_units(user_request_id, unit_id, state) VALUES(p_id, p_unit_id, 'RESERVED')
    ON CONFLICT (user_request_id, unit_id) DO UPDATE SET state = 'RESERVED', issued_at = NULL;
  UPDATE user_blood_requests SET unit_id = CASE WHEN unit_id IS NULL OR unit_id = v_old THEN p_unit_id ELSE unit_id END,
    donation_request_id = NULL WHERE user_request_id = p_id;
END; $$;

-- Keep the original view columns stable, then append quantity and appointment information.
CREATE OR REPLACE VIEW portal_blood_management AS
SELECT r.user_request_id, r.requester_name, r.phone, r.recipient_group, r.status, r.created_at,
       h.hospital_id, h.hospital_name,
       CASE WHEN r.unit_id IS NOT NULL THEN 'inventory' ELSE 'donor' END AS source_type,
       COALESCE(r.unit_id, d.result_unit_id) AS unit_id, u.unit_code, u.expiry_date,
       CASE WHEN r.status <> 'PENDING' THEN NULL
            WHEN r.donation_request_id IS NOT NULL AND d.status = 'CANCELLED' THEN 'Donor offer cancelled; choose a replacement unit.'
            WHEN r.donation_request_id IS NOT NULL AND d.status = 'PENDING' THEN 'Waiting for the donor to complete an approved donation.'
            WHEN (SELECT COUNT(*) FROM user_request_units ru JOIN blood_units bu ON bu.unit_id=ru.unit_id
                  WHERE ru.user_request_id=r.user_request_id AND ru.state='RESERVED' AND bu.status='RESERVED' AND bu.expiry_date>=CURRENT_DATE) < r.quantity_requested
              THEN 'Unit unavailable or expired; choose a replacement unit.'
            ELSE NULL END AS attention,
       r.quantity_requested, r.appointment_at, r.doctor_name, r.fulfilled_at
FROM user_blood_requests r
LEFT JOIN donation_requests d ON d.donation_request_id = r.donation_request_id
LEFT JOIN blood_units u ON u.unit_id = COALESCE(r.unit_id, d.result_unit_id)
JOIN hospitals h ON h.hospital_id = r.hospital_id;

CREATE OR REPLACE FUNCTION schedule_portal_appointment(p_type TEXT, p_id BIGINT, p_when TIMESTAMPTZ, p_doctor TEXT)
RETURNS VOID LANGUAGE plpgsql AS $$
BEGIN
  IF p_when IS NULL OR p_doctor IS NULL OR length(trim(p_doctor)) = 0 THEN
    RAISE EXCEPTION 'Appointment time and doctor are required'; END IF;
  IF p_type = 'blood' THEN
    UPDATE user_blood_requests SET appointment_at=p_when, doctor_name=trim(p_doctor)
      WHERE user_request_id=p_id AND status='PENDING';
  ELSIF p_type = 'donations' THEN
    UPDATE donation_requests SET appointment_at=p_when, doctor_name=trim(p_doctor)
      WHERE donation_request_id=p_id AND status='PENDING';
  ELSE RAISE EXCEPTION 'Invalid appointment type'; END IF;
  IF NOT FOUND THEN RAISE EXCEPTION 'Request is not pending'; END IF;
END; $$;
