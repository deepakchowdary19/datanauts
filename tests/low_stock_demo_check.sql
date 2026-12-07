-- Fresh disposable database only: verify the seeded demo uses real report results.
\set ON_ERROR_STOP on
DO $$
DECLARE matched INTEGER; inconsistent INTEGER;
BEGIN
  SELECT count(*) INTO matched FROM hospital_stock_report
  WHERE available_units < 3 AND (
    (hospital_name='SJSU Medical Center' AND blood_group='A-') OR
    (hospital_name='Bay Area General Hospital' AND blood_group='B-') OR
    (hospital_name='South Valley Hospital' AND blood_group='A+'));
  IF matched <> 3 THEN RAISE EXCEPTION 'Expected three seeded low-stock groups, found %', matched; END IF;
  SELECT count(*) INTO inconsistent FROM blood_units b JOIN donations d USING(donation_id)
  JOIN hospitals h ON h.hospital_id=b.hospital_id
  WHERE b.unit_code LIKE 'SCALE-A-%' AND b.status='EXPIRED' AND (
    (h.hospital_name='SJSU Medical Center' AND b.blood_group='A-') OR
    (h.hospital_name='Bay Area General Hospital' AND b.blood_group='B-') OR
    (h.hospital_name='South Valley Hospital' AND b.blood_group='A+'))
    AND (b.collection_date<>d.donation_date OR b.expiry_date>=CURRENT_DATE);
  IF inconsistent <> 0 THEN RAISE EXCEPTION 'Found % inconsistent low-stock demo units', inconsistent; END IF;
  RAISE NOTICE 'PASS DB-05: low-stock demo groups and synthetic expiry dates';
END; $$;
