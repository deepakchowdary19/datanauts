-- Management actions for the user portal. Existing requests and data are preserved.
ALTER TABLE donation_requests ADD COLUMN IF NOT EXISTS result_unit_id BIGINT REFERENCES blood_units(unit_id);
ALTER TABLE user_blood_requests ADD COLUMN IF NOT EXISTS legacy_request_id BIGINT REFERENCES blood_requests(request_id);
ALTER TABLE user_blood_requests ADD COLUMN IF NOT EXISTS transfusion_id BIGINT REFERENCES transfusions(transfusion_id);

-- Complete a donation only after staff confirm the screening result and provide the collection details.
CREATE OR REPLACE FUNCTION complete_portal_donation(p_id BIGINT, p_birth DATE, p_expiry DATE, p_screened BOOLEAN)
RETURNS BIGINT LANGUAGE plpgsql AS $$
DECLARE d donation_requests%ROWTYPE; v_donor BIGINT; v_donation BIGINT; v_unit BIGINT; v_reserved BOOLEAN;
BEGIN
  SELECT * INTO d FROM donation_requests WHERE donation_request_id = p_id FOR UPDATE;
  IF NOT FOUND OR d.status <> 'PENDING' THEN RAISE EXCEPTION 'Donation request is not pending'; END IF;
  IF p_birth IS NULL OR p_birth > CURRENT_DATE THEN RAISE EXCEPTION 'Enter a valid donor date of birth'; END IF;
  IF p_expiry IS NULL OR p_expiry <= CURRENT_DATE THEN RAISE EXCEPTION 'Expiry date must be after today'; END IF;
  IF p_screened IS DISTINCT FROM TRUE THEN RAISE EXCEPTION 'Confirm the donation screening before completion'; END IF;
  SELECT EXISTS(SELECT 1 FROM user_blood_requests WHERE donation_request_id = p_id AND status = 'PENDING') INTO v_reserved;
  INSERT INTO donors (first_name, last_name, date_of_birth, phone, blood_group)
    VALUES (d.donor_name, '', p_birth, d.phone, d.blood_group) RETURNING donor_id INTO v_donor;
  INSERT INTO donations (donor_id, hospital_id, donation_date, screening_status)
    VALUES (v_donor, d.hospital_id, CURRENT_DATE, 'APPROVED') RETURNING donation_id INTO v_donation;
  INSERT INTO blood_units (donation_id, hospital_id, unit_code, blood_group, component_type, collection_date, expiry_date, status)
    VALUES (v_donation, d.hospital_id, 'PORTAL-DONATION-' || p_id, d.blood_group, 'WHOLE_BLOOD', CURRENT_DATE, p_expiry,
            CASE WHEN v_reserved THEN 'RESERVED' ELSE 'AVAILABLE' END) RETURNING unit_id INTO v_unit;
  UPDATE donation_requests SET status = 'DONE', result_unit_id = v_unit WHERE donation_request_id = p_id;
  RETURN v_unit;
END;
$$;

CREATE OR REPLACE FUNCTION cancel_portal_donation(p_id BIGINT)
RETURNS VOID LANGUAGE plpgsql AS $$
DECLARE d donation_requests%ROWTYPE;
BEGIN
  SELECT * INTO d FROM donation_requests WHERE donation_request_id = p_id FOR UPDATE;
  IF NOT FOUND OR d.status <> 'PENDING' THEN RAISE EXCEPTION 'Donation request is not pending'; END IF;
  UPDATE donation_requests SET status = 'CANCELLED' WHERE donation_request_id = p_id;
  -- Associated blood requests stay pending and are identified as needing attention in the view.
END;
$$;

-- Lock donor offer first (when applicable), then blood request, then unit.
CREATE OR REPLACE FUNCTION complete_portal_blood_request(p_id BIGINT, p_birth DATE, p_volume INTEGER)
RETURNS BIGINT LANGUAGE plpgsql AS $$
DECLARE r user_blood_requests%ROWTYPE; d donation_requests%ROWTYPE; u blood_units%ROWTYPE;
        v_offer BIGINT; v_patient BIGINT; v_request BIGINT; v_transfusion BIGINT;
BEGIN
  SELECT donation_request_id INTO v_offer FROM user_blood_requests WHERE user_request_id = p_id;
  IF v_offer IS NOT NULL THEN SELECT * INTO d FROM donation_requests WHERE donation_request_id = v_offer FOR UPDATE; END IF;
  SELECT * INTO r FROM user_blood_requests WHERE user_request_id = p_id FOR UPDATE;
  IF NOT FOUND OR r.status <> 'PENDING' THEN RAISE EXCEPTION 'Blood request is not pending'; END IF;
  IF r.donation_request_id IS DISTINCT FROM v_offer THEN RAISE EXCEPTION 'Blood source changed; refresh and retry'; END IF;
  IF p_birth IS NULL OR p_birth > CURRENT_DATE THEN RAISE EXCEPTION 'Enter a valid patient date of birth'; END IF;
  IF p_volume IS NULL OR p_volume <= 0 THEN RAISE EXCEPTION 'Enter a positive transfusion volume'; END IF;
  IF v_offer IS NOT NULL AND (d.status <> 'DONE' OR d.result_unit_id IS NULL) THEN
    RAISE EXCEPTION 'Donor has not completed an approved donation; select another unit or wait';
  END IF;
  SELECT * INTO u FROM blood_units WHERE unit_id = COALESCE(r.unit_id, d.result_unit_id) FOR UPDATE;
  IF NOT FOUND OR u.status <> 'RESERVED' OR u.expiry_date < CURRENT_DATE THEN
    RAISE EXCEPTION 'Reserved unit is unavailable or expired; select another unit';
  END IF;
  IF v_offer IS NOT NULL AND u.hospital_id <> d.hospital_id THEN
    RAISE EXCEPTION 'Donated unit belongs to a different hospital';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM compatibility_rules cr WHERE cr.donor_blood_group = u.blood_group
     AND cr.recipient_blood_group = r.recipient_group AND cr.component_type = u.component_type AND cr.is_compatible) THEN
    RAISE EXCEPTION 'Reserved unit is not compatible';
  END IF;
  IF EXISTS (SELECT 1 FROM transfusions WHERE unit_id = u.unit_id) THEN RAISE EXCEPTION 'Unit has already been transfused'; END IF;
  INSERT INTO patients (first_name, last_name, date_of_birth, medical_record_number, blood_group, hospital_id)
    VALUES (r.requester_name, '', p_birth, 'PORTAL-REQUEST-' || p_id, r.recipient_group, u.hospital_id) RETURNING patient_id INTO v_patient;
  INSERT INTO blood_requests (patient_id, hospital_id, requested_blood_group, component_type, quantity_required, status)
    VALUES (v_patient, u.hospital_id, r.recipient_group, u.component_type, 1, 'FULFILLED') RETURNING request_id INTO v_request;
  INSERT INTO transfusions (request_id, unit_id, patient_id, hospital_id, volume_ml)
    VALUES (v_request, u.unit_id, v_patient, u.hospital_id, p_volume) RETURNING transfusion_id INTO v_transfusion;
  UPDATE blood_units SET status = 'USED' WHERE unit_id = u.unit_id;
  UPDATE user_blood_requests SET status = 'DONE', legacy_request_id = v_request, transfusion_id = v_transfusion WHERE user_request_id = p_id;
  RETURN v_transfusion;
END;
$$;

CREATE OR REPLACE FUNCTION cancel_portal_blood_request(p_id BIGINT)
RETURNS VOID LANGUAGE plpgsql AS $$
DECLARE r user_blood_requests%ROWTYPE; d donation_requests%ROWTYPE; v_offer BIGINT; v_unit BIGINT;
BEGIN
  SELECT donation_request_id INTO v_offer FROM user_blood_requests WHERE user_request_id = p_id;
  IF v_offer IS NOT NULL THEN SELECT * INTO d FROM donation_requests WHERE donation_request_id = v_offer FOR UPDATE; END IF;
  SELECT * INTO r FROM user_blood_requests WHERE user_request_id = p_id FOR UPDATE;
  IF NOT FOUND OR r.status <> 'PENDING' THEN RAISE EXCEPTION 'Blood request is not pending'; END IF;
  IF r.donation_request_id IS DISTINCT FROM v_offer THEN RAISE EXCEPTION 'Blood source changed; refresh and retry'; END IF;
  v_unit := COALESCE(r.unit_id, d.result_unit_id);
  IF v_unit IS NOT NULL THEN
    UPDATE blood_units SET status = CASE WHEN expiry_date < CURRENT_DATE THEN 'EXPIRED' ELSE 'AVAILABLE' END
      WHERE unit_id = v_unit AND status = 'RESERVED';
  END IF;
  UPDATE user_blood_requests SET status = 'CANCELLED' WHERE user_request_id = p_id;
END;
$$;

-- Reassign a pending request to a compatible available unit at the same hospital.
CREATE OR REPLACE FUNCTION replace_portal_blood_unit(p_id BIGINT, p_unit_id BIGINT)
RETURNS VOID LANGUAGE plpgsql AS $$
DECLARE r user_blood_requests%ROWTYPE; d donation_requests%ROWTYPE; u blood_units%ROWTYPE;
        v_offer BIGINT; v_old BIGINT; v_hospital BIGINT;
BEGIN
  SELECT donation_request_id INTO v_offer FROM user_blood_requests WHERE user_request_id = p_id;
  IF v_offer IS NOT NULL THEN SELECT * INTO d FROM donation_requests WHERE donation_request_id = v_offer FOR UPDATE; END IF;
  SELECT * INTO r FROM user_blood_requests WHERE user_request_id = p_id FOR UPDATE;
  IF NOT FOUND OR r.status <> 'PENDING' THEN RAISE EXCEPTION 'Blood request is not pending'; END IF;
  IF r.donation_request_id IS DISTINCT FROM v_offer THEN RAISE EXCEPTION 'Blood source changed; refresh and retry'; END IF;
  v_old := COALESCE(r.unit_id, d.result_unit_id);
  IF r.unit_id IS NOT NULL THEN SELECT hospital_id INTO v_hospital FROM blood_units WHERE unit_id = r.unit_id;
  ELSE v_hospital := d.hospital_id; END IF;
  -- Lock both units in ID order to avoid deadlocks between competing replacements.
  PERFORM 1 FROM blood_units WHERE unit_id IN (v_old, p_unit_id) ORDER BY unit_id FOR UPDATE;
  SELECT * INTO u FROM blood_units WHERE unit_id = p_unit_id;
  IF NOT FOUND OR u.status <> 'AVAILABLE' OR u.expiry_date < CURRENT_DATE OR u.hospital_id <> v_hospital THEN
    RAISE EXCEPTION 'Replacement must be an available, unexpired unit at the same hospital';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM compatibility_rules cr WHERE cr.donor_blood_group = u.blood_group
     AND cr.recipient_blood_group = r.recipient_group AND cr.component_type = u.component_type AND cr.is_compatible) THEN
    RAISE EXCEPTION 'Replacement unit is not compatible';
  END IF;
  IF v_old IS NOT NULL THEN
    UPDATE blood_units SET status = CASE WHEN expiry_date < CURRENT_DATE THEN 'EXPIRED' ELSE 'AVAILABLE' END
      WHERE unit_id = v_old AND status = 'RESERVED';
  END IF;
  UPDATE blood_units SET status = 'RESERVED' WHERE unit_id = p_unit_id;
  UPDATE user_blood_requests SET unit_id = p_unit_id, donation_request_id = NULL WHERE user_request_id = p_id;
END;
$$;

CREATE OR REPLACE VIEW portal_blood_management AS
SELECT r.user_request_id, r.requester_name, r.phone, r.recipient_group, r.status, r.created_at,
       h.hospital_id, h.hospital_name,
       CASE WHEN r.unit_id IS NOT NULL THEN 'inventory' ELSE 'donor' END AS source_type,
       COALESCE(r.unit_id, d.result_unit_id) AS unit_id, u.unit_code, u.expiry_date,
       CASE WHEN r.status <> 'PENDING' THEN NULL
            WHEN r.donation_request_id IS NOT NULL AND d.status = 'CANCELLED' THEN 'Donor offer cancelled; choose a replacement unit.'
            WHEN r.donation_request_id IS NOT NULL AND d.status = 'PENDING' THEN 'Waiting for the donor to complete an approved donation.'
            WHEN u.unit_id IS NULL OR u.status <> 'RESERVED' OR u.expiry_date < CURRENT_DATE THEN 'Unit unavailable or expired; choose a replacement unit.'
            ELSE NULL END AS attention
FROM user_blood_requests r
LEFT JOIN donation_requests d ON d.donation_request_id = r.donation_request_id
LEFT JOIN blood_units u ON u.unit_id = COALESCE(r.unit_id, d.result_unit_id)
LEFT JOIN blood_units initial_unit ON initial_unit.unit_id = r.unit_id
JOIN hospitals h ON h.hospital_id = COALESCE(initial_unit.hospital_id, d.hospital_id);
