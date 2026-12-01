-- Synthetic scale dataset: 1,000 donors, patients, historic requests and
-- transfusions, plus 1,000 current inventory units. Existing records are kept.
-- The historic transfusions model the old workflow; current portal fulfillment
-- does not create transfusion records. IDs and notes make reruns repeatable.
BEGIN;
SELECT pg_advisory_xact_lock(hashtext('blood_bank_large_sample_data'));

DO $$
BEGIN
  IF (SELECT COUNT(*) FROM hospitals WHERE hospital_name IN
      ('SJSU Medical Center', 'Bay Area General Hospital', 'South Valley Hospital')) <> 3 THEN
    RAISE EXCEPTION 'The three sample hospitals from 02_seed.sql are required';
  END IF;
END; $$;

CREATE TEMP TABLE large_sample ON COMMIT DROP AS
SELECT n AS sample_no,
  h.hospital_id,
  (ARRAY['O-','O+','A-','A+','B-','B+','AB-','AB+'])[1 + ((n - 1) % 8)] AS blood_group,
  'scale-demo-' || lpad(n::TEXT, 4, '0') || '@example.invalid' AS email,
  'SCALE-PATIENT-' || lpad(n::TEXT, 4, '0') AS mrn,
  'SCALE-H-' || lpad(n::TEXT, 4, '0') AS historical_code,
  'SCALE-A-' || lpad(n::TEXT, 4, '0') AS available_code
FROM generate_series(1, 1000) AS n
JOIN hospitals h ON h.hospital_name = (ARRAY['SJSU Medical Center','Bay Area General Hospital','South Valley Hospital'])[1 + ((n - 1) % 3)];

-- Stop on conflicting sample identifiers rather than attaching unrelated records.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM large_sample s JOIN donors d ON d.email=s.email WHERE d.blood_group <> s.blood_group)
    OR EXISTS (SELECT 1 FROM large_sample s JOIN patients p ON p.medical_record_number=s.mrn
               WHERE p.blood_group <> s.blood_group OR p.hospital_id <> s.hospital_id) THEN
    RAISE EXCEPTION 'A scale sample identifier already exists with conflicting details';
  END IF;
END; $$;

INSERT INTO donors(first_name,last_name,date_of_birth,phone,email,blood_group)
SELECT 'Demo', 'Donor ' || sample_no, DATE '1970-01-01' + ((sample_no * 7) % 10000),
       '555-DEMO-' || sample_no, email, blood_group FROM large_sample
ON CONFLICT(email) DO NOTHING;

INSERT INTO patients(first_name,last_name,date_of_birth,medical_record_number,blood_group,hospital_id)
SELECT 'Demo', 'Patient ' || sample_no, DATE '1960-01-01' + ((sample_no * 11) % 15000),
       mrn, blood_group, hospital_id FROM large_sample
ON CONFLICT(medical_record_number) DO NOTHING;

-- One historical and one recent donation per sample donor.
INSERT INTO donations(donor_id,hospital_id,donation_date,screening_status,notes)
SELECT d.donor_id,s.hospital_id,
  CASE WHEN kind='H' THEN CURRENT_DATE - (80 + s.sample_no % 300) ELSE CURRENT_DATE - (s.sample_no % 14) END,
  'APPROVED', 'SCALE-DEMO-' || kind || '-' || lpad(s.sample_no::TEXT,4,'0')
FROM large_sample s JOIN donors d ON d.email=s.email CROSS JOIN (VALUES ('H'),('A')) AS k(kind)
WHERE NOT EXISTS (SELECT 1 FROM donations old WHERE old.donor_id=d.donor_id AND old.hospital_id=s.hospital_id
  AND old.notes='SCALE-DEMO-' || kind || '-' || lpad(s.sample_no::TEXT,4,'0'));

INSERT INTO blood_units(donation_id,hospital_id,unit_code,blood_group,component_type,collection_date,expiry_date,status)
SELECT d.donation_id,s.hospital_id,CASE WHEN k.kind='H' THEN s.historical_code ELSE s.available_code END,
  s.blood_group,'WHOLE_BLOOD',d.donation_date,d.donation_date+35,
  CASE WHEN k.kind='H' THEN 'USED' ELSE 'AVAILABLE' END
FROM large_sample s JOIN donors donor ON donor.email=s.email CROSS JOIN (VALUES ('H'),('A')) AS k(kind)
JOIN donations d ON d.donor_id=donor.donor_id AND d.hospital_id=s.hospital_id
  AND d.notes='SCALE-DEMO-' || k.kind || '-' || lpad(s.sample_no::TEXT,4,'0')
ON CONFLICT(unit_code) DO NOTHING;

-- Historic requests and transfusions share the same patient, hospital and group.
INSERT INTO blood_requests(patient_id,hospital_id,requested_blood_group,component_type,quantity_required,priority,status,request_date)
SELECT p.patient_id,s.hospital_id,s.blood_group,'WHOLE_BLOOD',1,'NORMAL','FULFILLED',d.donation_date::timestamptz + INTERVAL '1 day'
FROM large_sample s JOIN patients p ON p.medical_record_number=s.mrn
JOIN blood_units bu ON bu.unit_code=s.historical_code JOIN donations d ON d.donation_id=bu.donation_id
WHERE NOT EXISTS (SELECT 1 FROM blood_requests r WHERE r.patient_id=p.patient_id AND r.hospital_id=s.hospital_id
                  AND r.request_date=d.donation_date::timestamptz + INTERVAL '1 day');

INSERT INTO transfusions(request_id,unit_id,patient_id,hospital_id,transfusion_date,volume_ml,outcome,notes)
SELECT r.request_id,bu.unit_id,p.patient_id,s.hospital_id,r.request_date + INTERVAL '2 hours',450,'COMPLETED','SCALE-DEMO historical record'
FROM large_sample s JOIN patients p ON p.medical_record_number=s.mrn
JOIN blood_units bu ON bu.unit_code=s.historical_code JOIN donations d ON d.donation_id=bu.donation_id
JOIN blood_requests r ON r.patient_id=p.patient_id AND r.hospital_id=s.hospital_id
  AND r.request_date=d.donation_date::timestamptz + INTERVAL '1 day'
ON CONFLICT(unit_id) DO NOTHING;

-- The historic offer links back to the unit that the donation produced.
INSERT INTO donation_requests(donor_name,phone,blood_group,hospital_id,status,created_at,visit_date,result_unit_id,appointment_at,doctor_name)
SELECT 'Demo Donor ' || s.sample_no,'555-DEMO-' || s.sample_no,s.blood_group,s.hospital_id,'DONE',
  d.donation_date::timestamptz - INTERVAL '1 day',d.donation_date,bu.unit_id,d.donation_date::timestamptz + INTERVAL '9 hours','Demo clinician'
FROM large_sample s JOIN blood_units bu ON bu.unit_code=s.historical_code JOIN donations d ON d.donation_id=bu.donation_id
WHERE NOT EXISTS (SELECT 1 FROM donation_requests old WHERE old.result_unit_id=bu.unit_id);

CREATE TEMP TABLE large_new_requests(user_request_id BIGINT PRIMARY KEY, transfusion_id BIGINT NOT NULL) ON COMMIT DROP;
WITH inserted AS (
  INSERT INTO user_blood_requests(requester_name,phone,recipient_group,unit_id,status,created_at,visit_date,
                                  hospital_id,quantity_requested,fulfilled_at,appointment_at,doctor_name,legacy_request_id,transfusion_id)
  SELECT 'Demo Patient ' || s.sample_no,'555-DEMO-' || s.sample_no,s.blood_group,bu.unit_id,'DONE',r.request_date,
    r.request_date::date,s.hospital_id,1,t.transfusion_date,t.transfusion_date,'Demo clinician',r.request_id,t.transfusion_id
  FROM large_sample s JOIN patients p ON p.medical_record_number=s.mrn JOIN blood_units bu ON bu.unit_code=s.historical_code
  JOIN transfusions t ON t.unit_id=bu.unit_id JOIN blood_requests r ON r.request_id=t.request_id AND r.patient_id=p.patient_id
  WHERE NOT EXISTS (SELECT 1 FROM user_blood_requests old WHERE old.legacy_request_id=r.request_id)
  RETURNING user_request_id, transfusion_id
)
INSERT INTO large_new_requests SELECT user_request_id, transfusion_id FROM inserted;

-- The insert trigger records an initial reservation. Only for newly inserted
-- historical requests, set the already-completed issue state and issue time.
UPDATE user_request_units ru SET state='ISSUED',issued_at=t.transfusion_date
FROM large_new_requests n JOIN transfusions t ON t.transfusion_id=n.transfusion_id
WHERE ru.user_request_id=n.user_request_id AND ru.unit_id=t.unit_id AND ru.state='RESERVED';

COMMIT;
