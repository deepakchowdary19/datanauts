-- Behavior and integrity cases. Run only against a disposable migrated database.
-- All fixtures are rolled back. ON_ERROR_STOP makes every failed assertion fail psql.
\set ON_ERROR_STOP on
BEGIN;
DO $$
DECLARE
  h_near BIGINT; h_far BIGINT; donor BIGINT; donation_near BIGINT; donation_far BIGINT;
  unit_near BIGINT; unit_far BIGINT; expired_unit BIGINT; offer BIGINT; request BIGINT;
  distance_near DOUBLE PRECISION; distance_far DOUBLE PRECISION; n INTEGER;
  report hospital_monthly_activity%ROWTYPE;
BEGIN
  INSERT INTO hospitals(hospital_name,address,city,state,latitude,longitude)
    VALUES('SQL Test Near','Test','Test','CA',0,0.01) RETURNING hospital_id INTO h_near;
  INSERT INTO hospitals(hospital_name,address,city,state,latitude,longitude)
    VALUES('SQL Test Far','Test','Test','CA',0,1) RETURNING hospital_id INTO h_far;

  -- CRUD and constraints: a valid donor is inserted, updated and then deleted.
  INSERT INTO donors(first_name,last_name,date_of_birth,blood_group,email)
    VALUES('Before','Fixture','1990-01-01','O-','sql-behavior@example.invalid') RETURNING donor_id INTO donor;
  UPDATE donors SET first_name='After' WHERE donor_id=donor;
  IF (SELECT first_name FROM donors WHERE donor_id=donor) <> 'After' THEN RAISE EXCEPTION 'CRUD update failed'; END IF;
  BEGIN
    INSERT INTO donors(first_name,last_name,date_of_birth,blood_group,email)
      VALUES('Duplicate','Fixture','1990-01-01','O-','sql-behavior@example.invalid');
    RAISE EXCEPTION 'Duplicate email was accepted';
  EXCEPTION WHEN unique_violation THEN NULL; END;
  BEGIN
    INSERT INTO donors(first_name,last_name,date_of_birth,blood_group) VALUES('Invalid','Fixture','1990-01-01','X+');
    RAISE EXCEPTION 'Invalid blood group was accepted';
  EXCEPTION WHEN check_violation THEN NULL; END;
  BEGIN
    INSERT INTO donations(donor_id,hospital_id) VALUES(donor,-999999);
    RAISE EXCEPTION 'Missing hospital was accepted';
  EXCEPTION WHEN foreign_key_violation THEN NULL; END;
  DELETE FROM donors WHERE donor_id=donor;
  IF EXISTS(SELECT 1 FROM donors WHERE donor_id=donor) THEN RAISE EXCEPTION 'CRUD delete failed'; END IF;
  RAISE NOTICE 'PASS DB-01: CRUD, unique, check and foreign-key constraints';

  INSERT INTO donors(first_name,last_name,date_of_birth,blood_group)
    VALUES('Geographic','Fixture','1990-01-01','O-') RETURNING donor_id INTO donor;
  INSERT INTO donations(donor_id,hospital_id) VALUES(donor,h_near) RETURNING donation_id INTO donation_near;
  INSERT INTO donations(donor_id,hospital_id) VALUES(donor,h_far) RETURNING donation_id INTO donation_far;
  INSERT INTO blood_units(donation_id,hospital_id,unit_code,blood_group,collection_date,expiry_date)
    VALUES(donation_near,h_near,'SQL-NEAR-1','O-',CURRENT_DATE,CURRENT_DATE+10) RETURNING unit_id INTO unit_near;
  INSERT INTO blood_units(donation_id,hospital_id,unit_code,blood_group,collection_date,expiry_date)
    VALUES(donation_far,h_far,'SQL-FAR-1','O-',CURRENT_DATE-2,CURRENT_DATE+10) RETURNING unit_id INTO unit_far;
  INSERT INTO blood_units(donation_id,hospital_id,unit_code,blood_group,collection_date,expiry_date)
    VALUES(donation_near,h_near,'SQL-INCOMPATIBLE','B+',CURRENT_DATE,CURRENT_DATE+10);
  INSERT INTO blood_units(donation_id,hospital_id,unit_code,blood_group,collection_date,expiry_date,status)
    VALUES(donation_near,h_near,'SQL-EXPIRED','O-',CURRENT_DATE-10,CURRENT_DATE-1,'AVAILABLE') RETURNING unit_id INTO expired_unit;
  IF (SELECT status FROM blood_units WHERE unit_id=expired_unit) <> 'EXPIRED' THEN RAISE EXCEPTION 'Expiry trigger failed'; END IF;
  SELECT available_units INTO n FROM find_nearby_blood_options('A+',0,0) WHERE hospital_id=h_near AND source_type='inventory';
  IF n IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'Expired or incompatible units affected availability: %', n; END IF;
  SELECT distance_km INTO distance_near FROM find_nearby_blood_options('A+',0,0) WHERE hospital_id=h_near AND source_type='inventory';
  SELECT distance_km INTO distance_far FROM find_nearby_blood_options('A+',0,0) WHERE hospital_id=h_far AND source_type='inventory';
  IF distance_near IS NULL OR distance_far IS NULL OR distance_near >= distance_far OR distance_near > 2 OR distance_far < 100 THEN
    RAISE EXCEPTION 'Geographic distances are incorrect: near %, far %', distance_near, distance_far;
  END IF;
  IF (SELECT MIN(ordinality) FROM find_nearby_blood_options('A+',0,0) WITH ORDINALITY f WHERE hospital_id=h_near)
     >= (SELECT MIN(ordinality) FROM find_nearby_blood_options('A+',0,0) WITH ORDINALITY f WHERE hospital_id=h_far) THEN
    RAISE EXCEPTION 'Geographic options are not ordered nearest first'; END IF;
  RAISE NOTICE 'PASS DB-02: expiry trigger, compatible stock, distance and nearest-first ordering';

  -- A donor offer is visible only while it remains unclaimed.
  INSERT INTO donation_requests(donor_name,phone,blood_group,hospital_id)
    VALUES('Offer fixture','555','O-',h_near) RETURNING donation_request_id INTO offer;
  IF NOT EXISTS(SELECT 1 FROM find_nearby_blood_options('A+',0,0) WHERE source_type='donor' AND source_id=offer)
    THEN RAISE EXCEPTION 'Available donor offer is missing'; END IF;
  request := reserve_user_blood('donor',offer,'A+','Fixture requester','555');
  IF EXISTS(SELECT 1 FROM find_nearby_blood_options('A+',0,0) WHERE source_type='donor' AND source_id=offer)
    THEN RAISE EXCEPTION 'Claimed donor offer remains visible'; END IF;
  RAISE NOTICE 'PASS DB-03: claimed donor offers are removed from availability';

  -- Several sources in one month must not multiply the counts after joining.
  INSERT INTO donation_requests(donor_name,phone,blood_group,hospital_id) VALUES('Second offer','555','O-',h_near);
  INSERT INTO blood_units(donation_id,hospital_id,unit_code,blood_group,collection_date,expiry_date)
    VALUES(donation_near,h_near,'SQL-NEAR-2','O-',CURRENT_DATE,CURRENT_DATE+10);
  SELECT * INTO report FROM hospital_monthly_activity WHERE hospital_id=h_near AND month=date_trunc('month',CURRENT_DATE)::date;
  IF report.units_received IS DISTINCT FROM (3 + CASE WHEN date_trunc('month',CURRENT_DATE-10) = date_trunc('month',CURRENT_DATE) THEN 1 ELSE 0 END) OR report.blood_requests IS DISTINCT FROM 1
    OR report.donation_requests IS DISTINCT FROM 2 OR report.units_issued IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'Monthly aggregation has wrong counts: received %, blood requests %, donation requests %, issued %',
      report.units_received,report.blood_requests,report.donation_requests,report.units_issued;
  END IF;
  SELECT available_units INTO n FROM hospital_stock_report WHERE hospital_id=h_far AND blood_group='AB+';
  IF n IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'Zero-stock blood group is missing or incorrect'; END IF;
  RAISE NOTICE 'PASS DB-04: monthly reports avoid join multiplication and include zero-stock groups';
END; $$;
ROLLBACK;
