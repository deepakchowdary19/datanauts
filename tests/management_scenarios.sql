-- Run against a disposable database with migrations through 14_appointment_capacity.sql.
-- All fixture changes are rolled back at the end.
\set ON_ERROR_STOP on
BEGIN;
DO $$
DECLARE h BIGINT; h2 BIGINT; donor BIGINT; donation BIGINT; u1 BIGINT; u2 BIGINT; u3 BIGINT; u4 BIGINT;
        bad BIGINT; other_hospital BIGINT; dr BIGINT; dr2 BIGINT; dr3 BIGINT;
        r BIGINT; r2 BIGINT; r3 BIGINT; r4 BIGINT; r5 BIGINT; tr BIGINT; unit BIGINT; message TEXT;
BEGIN
  INSERT INTO hospitals(hospital_name,address,city,state) VALUES('Scenario Test Hospital','Test address','Test city','CA') RETURNING hospital_id INTO h;
  INSERT INTO hospitals(hospital_name,address,city,state) VALUES('Scenario Other Hospital','Test address','Test city','CA') RETURNING hospital_id INTO h2;
  INSERT INTO donors(first_name,last_name,date_of_birth,blood_group) VALUES('Fixture','Donor','1990-01-01','O-') RETURNING donor_id INTO donor;
  INSERT INTO donations(donor_id,hospital_id) VALUES(donor,h) RETURNING donation_id INTO donation;
  INSERT INTO blood_units(donation_id,hospital_id,unit_code,blood_group,collection_date,expiry_date)
    VALUES(donation,h,'SCENARIO-1','O-',CURRENT_DATE-1,CURRENT_DATE+10) RETURNING unit_id INTO u1;
  INSERT INTO blood_units(donation_id,hospital_id,unit_code,blood_group,collection_date,expiry_date)
    VALUES(donation,h,'SCENARIO-2','O-',CURRENT_DATE-1,CURRENT_DATE+10) RETURNING unit_id INTO u2;
  INSERT INTO blood_units(donation_id,hospital_id,unit_code,blood_group,collection_date,expiry_date)
    VALUES(donation,h,'SCENARIO-3','O-',CURRENT_DATE-1,CURRENT_DATE+10) RETURNING unit_id INTO u3;
  INSERT INTO blood_units(donation_id,hospital_id,unit_code,blood_group,collection_date,expiry_date)
    VALUES(donation,h,'SCENARIO-4','O-',CURRENT_DATE-1,CURRENT_DATE+10) RETURNING unit_id INTO u4;
  INSERT INTO blood_units(donation_id,hospital_id,unit_code,blood_group,collection_date,expiry_date)
    VALUES(donation,h,'SCENARIO-BAD','B+',CURRENT_DATE-1,CURRENT_DATE+10) RETURNING unit_id INTO bad;
  INSERT INTO blood_units(donation_id,hospital_id,unit_code,blood_group,collection_date,expiry_date)
    VALUES(donation,h2,'SCENARIO-OTHER-HOSPITAL','O-',CURRENT_DATE-1,CURRENT_DATE+10) RETURNING unit_id INTO other_hospital;

  -- Inventory request completion and duplicate completion.
  r := reserve_user_blood('inventory',u1,'A+','Fixture patient','555');
  IF (SELECT status FROM portal_blood_management WHERE user_request_id=r) <> 'PENDING' THEN RAISE EXCEPTION 'Pending request not visible'; END IF;
  UPDATE user_blood_requests SET appointment_at=CURRENT_TIMESTAMP,doctor_name='Test doctor' WHERE user_request_id=r;
  tr := fulfill_portal_request(r);
  IF (SELECT status FROM user_blood_requests WHERE user_request_id=r) <> 'DONE'
    OR (SELECT status FROM blood_units WHERE unit_id=u1) <> 'USED'
    OR (SELECT count(*) FROM user_request_units WHERE unit_id=u1 AND state='ISSUED') <> 1
    OR (SELECT count(*) FROM transfusions WHERE unit_id=u1) <> 0 THEN RAISE EXCEPTION 'Inventory completion failed'; END IF;
  BEGIN PERFORM fulfill_portal_request(r); RAISE EXCEPTION 'Duplicate completion incorrectly succeeded';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM = 'Duplicate completion incorrectly succeeded' THEN RAISE; END IF; END;

  -- Cancel returns a reserved unit to inventory.
  r2 := reserve_user_blood('inventory',u2,'A+','Cancel patient','555');
  PERFORM cancel_portal_blood_request(r2);
  IF (SELECT status FROM blood_units WHERE unit_id=u2) <> 'AVAILABLE' OR (SELECT status FROM user_blood_requests WHERE user_request_id=r2) <> 'CANCELLED'
    THEN RAISE EXCEPTION 'Cancellation failed to release unit'; END IF;

  -- Compatibility is rechecked at fulfillment, even if inventory data changed later.
  r5 := reserve_user_blood('inventory',u2,'A+','Compatibility patient','555');
  UPDATE user_blood_requests SET appointment_at=CURRENT_TIMESTAMP,doctor_name='Test doctor' WHERE user_request_id=r5;
  UPDATE blood_units SET blood_group='B+' WHERE unit_id=u2;
  BEGIN PERFORM fulfill_portal_request(r5); RAISE EXCEPTION 'Incompatible transfusion incorrectly completed';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM = 'Incompatible transfusion incorrectly completed' THEN RAISE; END IF; END;
  IF (SELECT status FROM user_blood_requests WHERE user_request_id=r5) <> 'PENDING' THEN RAISE EXCEPTION 'Incompatible completion changed request'; END IF;
  UPDATE blood_units SET blood_group='O-' WHERE unit_id=u2;
  PERFORM cancel_portal_blood_request(r5);

  -- Donor offer must be collected and screened before recipient completion.
  INSERT INTO donation_requests(donor_name,phone,blood_group,hospital_id) VALUES('Fixture donor','555','O-',h) RETURNING donation_request_id INTO dr;
  PERFORM schedule_portal_appointment('donations',dr,(SELECT appointment_at FROM available_donation_slots(h) LIMIT 1),'Test doctor');
  r3 := reserve_user_blood('donor',dr,'A+','Donor recipient','555');
  UPDATE user_blood_requests SET appointment_at=CURRENT_TIMESTAMP,doctor_name='Test doctor' WHERE user_request_id=r3;
  BEGIN PERFORM fulfill_portal_request(r3); RAISE EXCEPTION 'Uncollected donor offer incorrectly completed';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM = 'Uncollected donor offer incorrectly completed' THEN RAISE; END IF; END;
  BEGIN PERFORM complete_portal_donation(dr,'1990-01-01',CURRENT_DATE+10,FALSE); RAISE EXCEPTION 'Unscreened donation incorrectly completed';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM = 'Unscreened donation incorrectly completed' THEN RAISE; END IF; END;
  unit := complete_portal_donation(dr,'1990-01-01',CURRENT_DATE+10,TRUE);
  IF (SELECT status FROM blood_units WHERE unit_id=unit) <> 'RESERVED' THEN RAISE EXCEPTION 'Donor unit not reserved'; END IF;
  PERFORM fulfill_portal_request(r3);
  IF (SELECT status FROM user_blood_requests WHERE user_request_id=r3) <> 'DONE' THEN RAISE EXCEPTION 'Donor-backed fulfillment failed'; END IF;
  BEGIN PERFORM complete_portal_donation(dr,'1990-01-01',CURRENT_DATE+10,TRUE); RAISE EXCEPTION 'Duplicate donation incorrectly completed';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM = 'Duplicate donation incorrectly completed' THEN RAISE; END IF; END;

  -- A cancelled donor marks the recipient as needing attention, then staff replace the unit.
  INSERT INTO donation_requests(donor_name,phone,blood_group,hospital_id) VALUES('Cancel donor','555','O-',h) RETURNING donation_request_id INTO dr2;
  r4 := reserve_user_blood('donor',dr2,'A+','Waiting patient','555');
  PERFORM cancel_portal_donation(dr2);
  SELECT attention INTO message FROM portal_blood_management WHERE user_request_id=r4;
  IF message NOT LIKE '%cancelled%' OR (SELECT status FROM user_blood_requests WHERE user_request_id=r4) <> 'PENDING'
    THEN RAISE EXCEPTION 'Cancelled donor was not flagged'; END IF;
  BEGIN PERFORM replace_portal_blood_unit(r4,bad); RAISE EXCEPTION 'Incompatible replacement incorrectly accepted';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM = 'Incompatible replacement incorrectly accepted' THEN RAISE; END IF; END;
  BEGIN PERFORM replace_portal_blood_unit(r4,other_hospital); RAISE EXCEPTION 'Wrong hospital replacement incorrectly accepted';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM = 'Wrong hospital replacement incorrectly accepted' THEN RAISE; END IF; END;
  PERFORM replace_portal_blood_unit(r4,u3);
  IF (SELECT status FROM blood_units WHERE unit_id=u3) <> 'RESERVED' OR (SELECT attention FROM portal_blood_management WHERE user_request_id=r4) IS NOT NULL
    THEN RAISE EXCEPTION 'Replacement failed'; END IF;
  UPDATE user_blood_requests SET appointment_at=CURRENT_TIMESTAMP,doctor_name='Test doctor' WHERE user_request_id=r4;
  -- An expired reserved unit cannot be used, even before expiry maintenance runs.
  UPDATE blood_units SET collection_date=CURRENT_DATE-3, expiry_date=CURRENT_DATE-1 WHERE unit_id=u3;
  BEGIN PERFORM fulfill_portal_request(r4); RAISE EXCEPTION 'Expired unit incorrectly completed';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM = 'Expired unit incorrectly completed' THEN RAISE; END IF; END;
  IF (SELECT attention FROM portal_blood_management WHERE user_request_id=r4) IS NULL THEN RAISE EXCEPTION 'Expired unit was not flagged'; END IF;
  PERFORM replace_portal_blood_unit(r4,u4);
  PERFORM fulfill_portal_request(r4);

  -- Demonstrate rollback: none of a completed donation survives an exception.
  INSERT INTO donation_requests(donor_name,phone,blood_group,hospital_id) VALUES('Rollback donor','555','O-',h) RETURNING donation_request_id INTO dr3;
  PERFORM schedule_portal_appointment('donations',dr3,(SELECT appointment_at FROM available_donation_slots(h) LIMIT 1),'Test doctor');
  BEGIN PERFORM complete_portal_donation(dr3,'1990-01-01',CURRENT_DATE+10,TRUE); RAISE EXCEPTION 'test rollback';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'test rollback' THEN RAISE; END IF; END;
  IF (SELECT status FROM donation_requests WHERE donation_request_id=dr3) <> 'PENDING'
      OR EXISTS (SELECT 1 FROM blood_units WHERE unit_code='PORTAL-DONATION-'||dr3)
    THEN RAISE EXCEPTION 'Rollback did not restore donation state'; END IF;
  RAISE NOTICE 'PASS: management completion, cancellation, donor offer, screening, expiry, replacement, compatibility, hospital, duplicate actions, and rollback';
END;
$$;
ROLLBACK;
