-- Appointment capacity and fulfillment rules. Existing requests are preserved.
BEGIN;
CREATE TABLE IF NOT EXISTS hospital_donation_settings (
  hospital_id BIGINT PRIMARY KEY REFERENCES hospitals(hospital_id),
  daily_limit INTEGER NOT NULL DEFAULT 8 CHECK (daily_limit BETWEEN 1 AND 24),
  opening_hour INTEGER NOT NULL DEFAULT 9 CHECK (opening_hour BETWEEN 0 AND 23),
  closing_hour INTEGER NOT NULL DEFAULT 17 CHECK (closing_hour BETWEEN 1 AND 24),
  time_zone TEXT NOT NULL DEFAULT 'America/Los_Angeles',
  CHECK (opening_hour < closing_hour),
  CHECK (daily_limit <= closing_hour - opening_hour)
);
INSERT INTO hospital_donation_settings(hospital_id) SELECT hospital_id FROM hospitals ON CONFLICT DO NOTHING;
CREATE OR REPLACE FUNCTION create_hospital_donation_settings() RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO hospital_donation_settings(hospital_id) VALUES(NEW.hospital_id) ON CONFLICT DO NOTHING;
  RETURN NEW;
END; $$;
DROP TRIGGER IF EXISTS trg_hospital_donation_settings ON hospitals;
CREATE TRIGGER trg_hospital_donation_settings AFTER INSERT ON hospitals FOR EACH ROW EXECUTE FUNCTION create_hospital_donation_settings();

CREATE INDEX IF NOT EXISTS idx_donation_booked_slots ON donation_requests(hospital_id, appointment_at) WHERE status IN ('PENDING','DONE') AND appointment_at IS NOT NULL;

-- A hospital's advisory transaction lock serializes all bookings and reschedules.
-- Existing historical appointments are preserved; cancelled slots become available again.
CREATE OR REPLACE FUNCTION enforce_donation_appointment() RETURNS TRIGGER LANGUAGE plpgsql AS $$
DECLARE cfg hospital_donation_settings%ROWTYPE; local_time TIMESTAMP; booked INTEGER;
BEGIN
  IF NEW.appointment_at IS NULL OR NEW.status = 'CANCELLED' THEN RETURN NEW; END IF;
  IF TG_OP = 'UPDATE' AND NEW.appointment_at IS NOT DISTINCT FROM OLD.appointment_at
     AND NEW.hospital_id = OLD.hospital_id AND OLD.status IN ('PENDING','DONE') THEN RETURN NEW; END IF;
  IF NEW.status <> 'PENDING' THEN RETURN NEW; END IF;
  PERFORM pg_advisory_xact_lock(20701, hashint8(NEW.hospital_id));
  SELECT * INTO cfg FROM hospital_donation_settings WHERE hospital_id=NEW.hospital_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Donation schedule is not configured for this hospital'; END IF;
  local_time := NEW.appointment_at AT TIME ZONE cfg.time_zone;
  IF NEW.appointment_at <= CURRENT_TIMESTAMP OR local_time::date > (CURRENT_TIMESTAMP AT TIME ZONE cfg.time_zone)::date + 13
     OR EXTRACT(minute FROM local_time) <> 0 OR EXTRACT(second FROM local_time) <> 0
     OR EXTRACT(hour FROM local_time) < cfg.opening_hour OR EXTRACT(hour FROM local_time) >= cfg.closing_hour THEN
    RAISE EXCEPTION 'Select an available future donation appointment in the next 14 days';
  END IF;
  IF EXISTS (SELECT 1 FROM donation_requests d WHERE d.hospital_id=NEW.hospital_id
      AND d.appointment_at=NEW.appointment_at AND d.status IN ('PENDING','DONE')
      AND d.donation_request_id IS DISTINCT FROM NEW.donation_request_id) THEN
    RAISE EXCEPTION 'This appointment is no longer available; select another time';
  END IF;
  SELECT COUNT(*) INTO booked FROM donation_requests d WHERE d.hospital_id=NEW.hospital_id
    AND d.status IN ('PENDING','DONE') AND (d.appointment_at AT TIME ZONE cfg.time_zone)::date=local_time::date
    AND d.donation_request_id IS DISTINCT FROM NEW.donation_request_id;
  IF booked >= cfg.daily_limit THEN RAISE EXCEPTION 'This day is fully booked; select another appointment'; END IF;
  RETURN NEW;
END; $$;
DROP TRIGGER IF EXISTS trg_donation_appointment ON donation_requests;
CREATE TRIGGER trg_donation_appointment BEFORE INSERT OR UPDATE OF appointment_at, hospital_id, status ON donation_requests
FOR EACH ROW EXECUTE FUNCTION enforce_donation_appointment();

-- Return only free hourly slots on days below capacity, with lighter days first.
CREATE OR REPLACE FUNCTION available_donation_slots(p_hospital BIGINT)
RETURNS TABLE(appointment_at TIMESTAMPTZ, local_date TEXT, local_time TEXT, time_zone TEXT, booked BIGINT, daily_limit INTEGER)
LANGUAGE SQL STABLE AS $$
WITH cfg AS (SELECT * FROM hospital_donation_settings WHERE hospital_id=p_hospital),
days AS (SELECT c.*, ((CURRENT_TIMESTAMP AT TIME ZONE c.time_zone)::date + n)::date AS day
         FROM cfg c CROSS JOIN generate_series(0,13) n),
slots AS (SELECT d.*, (d.day + make_interval(hours => hour)) AT TIME ZONE d.time_zone AS starts_at
          FROM days d CROSS JOIN LATERAL generate_series(d.opening_hour,d.closing_hour-1) hour),
traffic AS (SELECT s.*, (SELECT COUNT(*) FROM donation_requests dr WHERE dr.hospital_id=s.hospital_id
             AND dr.status IN ('PENDING','DONE') AND (dr.appointment_at AT TIME ZONE s.time_zone)::date=s.day) AS day_count
           FROM slots s)
SELECT t.starts_at,to_char(t.day,'YYYY-MM-DD'),to_char(t.starts_at AT TIME ZONE t.time_zone,'HH24:MI'),t.time_zone,t.day_count,t.daily_limit
FROM traffic t WHERE t.starts_at > CURRENT_TIMESTAMP AND t.day_count < t.daily_limit
 AND NOT EXISTS (SELECT 1 FROM donation_requests d WHERE d.hospital_id=t.hospital_id AND d.appointment_at=t.starts_at AND d.status IN ('PENDING','DONE'))
ORDER BY t.day_count,t.day,t.starts_at;
$$;

CREATE OR REPLACE FUNCTION book_donation_appointment(p_name TEXT,p_phone TEXT,p_group TEXT,p_hospital BIGINT,p_client UUID,p_when TIMESTAMPTZ)
RETURNS BIGINT LANGUAGE plpgsql AS $$
DECLARE v_id BIGINT;
BEGIN
  IF p_when IS NULL THEN RAISE EXCEPTION 'Select an available donation appointment'; END IF;
  INSERT INTO donation_requests(donor_name,phone,blood_group,hospital_id,client_token,appointment_at,visit_date)
  VALUES(trim(p_name),trim(p_phone),p_group,p_hospital,p_client,p_when,
    (p_when AT TIME ZONE COALESCE((SELECT time_zone FROM hospital_donation_settings WHERE hospital_id=p_hospital),'America/Los_Angeles'))::date)
  RETURNING donation_request_id INTO v_id;
  RETURN v_id;
END; $$;

CREATE OR REPLACE FUNCTION complete_portal_donation(p_id BIGINT, p_birth DATE, p_expiry DATE, p_screened BOOLEAN)
RETURNS BIGINT LANGUAGE plpgsql AS $$
DECLARE d donation_requests%ROWTYPE; v_donor BIGINT; v_donation BIGINT; v_unit BIGINT; v_request BIGINT;
BEGIN
  SELECT * INTO d FROM donation_requests WHERE donation_request_id = p_id FOR UPDATE;
  IF NOT FOUND OR d.status <> 'PENDING' THEN RAISE EXCEPTION 'Donation request is not pending'; END IF;
  IF d.appointment_at IS NULL THEN RAISE EXCEPTION 'Schedule an appointment before completing the donation'; END IF;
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

CREATE OR REPLACE FUNCTION fulfill_portal_request(p_id BIGINT)
RETURNS INTEGER LANGUAGE plpgsql AS $$
DECLARE r user_blood_requests%ROWTYPE; v_offer BIGINT; v_bad INTEGER; v_count INTEGER;
BEGIN
  SELECT donation_request_id INTO v_offer FROM user_blood_requests WHERE user_request_id = p_id;
  IF v_offer IS NOT NULL THEN PERFORM 1 FROM donation_requests WHERE donation_request_id = v_offer FOR UPDATE; END IF;
  SELECT * INTO r FROM user_blood_requests WHERE user_request_id = p_id FOR UPDATE;
  IF NOT FOUND OR r.status <> 'PENDING' THEN RAISE EXCEPTION 'Blood request is not pending'; END IF;
  IF r.donation_request_id IS DISTINCT FROM v_offer THEN RAISE EXCEPTION 'Blood source changed; refresh and retry'; END IF;
  IF r.appointment_at IS NULL THEN RAISE EXCEPTION 'Schedule an appointment before fulfilling the blood request'; END IF;
  PERFORM 1 FROM blood_units bu JOIN user_request_units ru ON ru.unit_id = bu.unit_id
    WHERE ru.user_request_id = p_id AND ru.state = 'RESERVED' ORDER BY bu.unit_id FOR UPDATE OF bu;
  SELECT COUNT(*), COUNT(*) FILTER (WHERE bu.status <> 'RESERVED' OR bu.expiry_date < GREATEST(CURRENT_DATE, (r.appointment_at AT TIME ZONE COALESCE((SELECT time_zone FROM hospital_donation_settings WHERE hospital_id=r.hospital_id), 'America/Los_Angeles'))::date)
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
  IF NOT FOUND OR u.status <> 'AVAILABLE' OR u.expiry_date < GREATEST(CURRENT_DATE, COALESCE((r.appointment_at AT TIME ZONE COALESCE((SELECT time_zone FROM hospital_donation_settings WHERE hospital_id=r.hospital_id), 'America/Los_Angeles'))::date, CURRENT_DATE)) OR u.hospital_id <> r.hospital_id THEN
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

CREATE OR REPLACE FUNCTION schedule_portal_appointment(p_type TEXT,p_id BIGINT,p_when TIMESTAMPTZ,p_doctor TEXT)
RETURNS VOID LANGUAGE plpgsql AS $$
DECLARE r user_blood_requests%ROWTYPE; v_offer BIGINT; v_ids BIGINT[]; v_date DATE;
BEGIN
  IF p_when IS NULL OR p_doctor IS NULL OR length(trim(p_doctor))=0 THEN RAISE EXCEPTION 'Appointment time and doctor are required'; END IF;
  IF p_type='donations' THEN
    UPDATE donation_requests SET appointment_at=p_when,doctor_name=trim(p_doctor),
      visit_date=(p_when AT TIME ZONE COALESCE((SELECT time_zone FROM hospital_donation_settings WHERE hospital_id=donation_requests.hospital_id),'America/Los_Angeles'))::date
      WHERE donation_request_id=p_id AND status='PENDING';
    IF NOT FOUND THEN RAISE EXCEPTION 'Request is not pending'; END IF;
    RETURN;
  ELSIF p_type <> 'blood' THEN RAISE EXCEPTION 'Invalid appointment type'; END IF;
  SELECT donation_request_id INTO v_offer FROM user_blood_requests WHERE user_request_id=p_id;
  IF v_offer IS NOT NULL THEN PERFORM 1 FROM donation_requests WHERE donation_request_id=v_offer FOR UPDATE; END IF;
  SELECT * INTO r FROM user_blood_requests WHERE user_request_id=p_id FOR UPDATE;
  IF NOT FOUND OR r.status <> 'PENDING' THEN RAISE EXCEPTION 'Request is not pending'; END IF;
  IF r.donation_request_id IS DISTINCT FROM v_offer THEN RAISE EXCEPTION 'Blood source changed; refresh and retry'; END IF;
  v_date := (p_when AT TIME ZONE COALESCE((SELECT time_zone FROM hospital_donation_settings WHERE hospital_id=r.hospital_id),'America/Los_Angeles'))::date;
  IF v_date < CURRENT_DATE THEN RAISE EXCEPTION 'Appointment must not be in the past'; END IF;
  -- A donor offer must remain tied to the selected donor until collected.
  IF r.donation_request_id IS NULL THEN
    PERFORM 1 FROM blood_units bu JOIN user_request_units ru ON ru.unit_id=bu.unit_id
      WHERE ru.user_request_id=p_id AND ru.state='RESERVED' ORDER BY bu.unit_id FOR UPDATE OF bu;
    SELECT array_agg(unit_id ORDER BY expiry_date,unit_id) INTO v_ids FROM (
      SELECT bu.unit_id,bu.expiry_date FROM blood_units bu
      JOIN compatibility_rules cr ON cr.donor_blood_group=bu.blood_group AND cr.recipient_blood_group=r.recipient_group
        AND cr.component_type=bu.component_type AND cr.is_compatible
      WHERE bu.hospital_id=r.hospital_id AND bu.component_type='WHOLE_BLOOD'
        AND bu.expiry_date >= GREATEST(CURRENT_DATE,v_date)
        AND (bu.status='AVAILABLE' OR (bu.status='RESERVED' AND EXISTS
          (SELECT 1 FROM user_request_units ru WHERE ru.user_request_id=p_id AND ru.unit_id=bu.unit_id AND ru.state='RESERVED')))
      ORDER BY bu.expiry_date,bu.unit_id LIMIT r.quantity_requested FOR UPDATE OF bu SKIP LOCKED
    ) choices;
    IF COALESCE(cardinality(v_ids),0) <> r.quantity_requested THEN
      RAISE EXCEPTION 'Not enough compatible units remain valid through the appointment date'; END IF;
    UPDATE blood_units SET status=CASE WHEN expiry_date<CURRENT_DATE THEN 'EXPIRED' ELSE 'AVAILABLE' END
      WHERE unit_id IN (SELECT unit_id FROM user_request_units WHERE user_request_id=p_id AND state='RESERVED') AND NOT(unit_id=ANY(v_ids));
    UPDATE user_request_units SET state='RELEASED' WHERE user_request_id=p_id AND state='RESERVED' AND NOT(unit_id=ANY(v_ids));
    UPDATE blood_units SET status='RESERVED' WHERE unit_id=ANY(v_ids);
    INSERT INTO user_request_units(user_request_id,unit_id,state)
      SELECT p_id,unnest(v_ids),'RESERVED' ON CONFLICT(user_request_id,unit_id) DO UPDATE SET state='RESERVED',issued_at=NULL;
    UPDATE user_blood_requests SET unit_id=v_ids[1] WHERE user_request_id=p_id;
  END IF;
  UPDATE user_blood_requests SET appointment_at=p_when,doctor_name=trim(p_doctor),visit_date=v_date WHERE user_request_id=p_id;
END; $$;
COMMIT;
