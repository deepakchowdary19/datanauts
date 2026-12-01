-- Read-only validation after database/13_large_sample_data.sql has run.
\set ON_ERROR_STOP on
DO $$
DECLARE n INTEGER;
BEGIN
  SELECT COUNT(*) INTO n FROM donors WHERE email LIKE 'scale-demo-%@example.invalid';
  IF n < 1000 THEN RAISE EXCEPTION 'Expected 1,000 sample donors, found %', n; END IF;
  SELECT COUNT(*) INTO n FROM patients WHERE medical_record_number LIKE 'SCALE-PATIENT-%';
  IF n < 1000 THEN RAISE EXCEPTION 'Expected 1,000 sample patients, found %', n; END IF;
  SELECT COUNT(*) INTO n FROM donations WHERE notes LIKE 'SCALE-DEMO-%';
  IF n < 1000 THEN RAISE EXCEPTION 'Expected 1,000 sample donations, found %', n; END IF;
  SELECT COUNT(*) INTO n FROM blood_units WHERE unit_code LIKE 'SCALE-%';
  IF n < 1000 THEN RAISE EXCEPTION 'Expected 1,000 sample blood units, found %', n; END IF;
  SELECT COUNT(*) INTO n FROM blood_requests br JOIN patients p ON p.patient_id=br.patient_id
    WHERE p.medical_record_number LIKE 'SCALE-PATIENT-%';
  IF n < 1000 THEN RAISE EXCEPTION 'Expected 1,000 sample legacy blood requests, found %', n; END IF;
  SELECT COUNT(*) INTO n FROM transfusions WHERE notes='SCALE-DEMO historical record';
  IF n < 1000 THEN RAISE EXCEPTION 'Expected 1,000 sample transfusions, found %', n; END IF;
  SELECT COUNT(*) INTO n FROM donation_requests WHERE donor_name LIKE 'Demo Donor %' AND result_unit_id IS NOT NULL;
  IF n < 1000 THEN RAISE EXCEPTION 'Expected 1,000 sample donation requests, found %', n; END IF;
  SELECT COUNT(*) INTO n FROM user_blood_requests WHERE requester_name LIKE 'Demo Patient %' AND legacy_request_id IS NOT NULL;
  IF n < 1000 THEN RAISE EXCEPTION 'Expected 1,000 sample user blood requests, found %', n; END IF;
  SELECT COUNT(*) INTO n FROM user_request_units ru JOIN user_blood_requests r ON r.user_request_id=ru.user_request_id
    WHERE r.requester_name LIKE 'Demo Patient %' AND ru.state='ISSUED';
  IF n < 1000 THEN RAISE EXCEPTION 'Expected 1,000 sample issued-unit links, found %', n; END IF;
  SELECT COUNT(*) INTO n FROM user_blood_requests r JOIN transfusions t ON t.transfusion_id=r.transfusion_id
    JOIN blood_requests br ON br.request_id=t.request_id JOIN blood_units bu ON bu.unit_id=t.unit_id
    JOIN patients p ON p.patient_id=t.patient_id JOIN user_request_units ru ON ru.user_request_id=r.user_request_id AND ru.unit_id=bu.unit_id
    WHERE r.requester_name LIKE 'Demo Patient %' AND (r.hospital_id<>t.hospital_id OR br.patient_id<>p.patient_id
      OR r.recipient_group<>bu.blood_group OR ru.state<>'ISSUED' OR r.status<>'DONE');
  IF n <> 0 THEN RAISE EXCEPTION 'Found % inconsistent historic records', n; END IF;
  RAISE NOTICE 'PASS: scale data counts and linked historic request integrity';
END; $$;
