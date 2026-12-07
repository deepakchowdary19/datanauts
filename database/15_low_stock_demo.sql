-- Create low-stock examples using only the synthetic SCALE-A inventory.
-- Selected demo units are made historical and expired, with their donation date
-- kept consistent. Real, reserved, issued and previously requested units are not changed.
-- On a fresh database, data_inject.sql later adds two available units per group.
BEGIN;
SELECT pg_advisory_xact_lock(hashtext('blood_bank_low_stock_demo'));

CREATE TEMP TABLE low_stock_demo_changed_donations (donation_id BIGINT PRIMARY KEY) ON COMMIT DROP;
WITH changed AS (
  UPDATE blood_units bu
  SET collection_date = CURRENT_DATE - 60,
      expiry_date = CURRENT_DATE - 25,
      status = 'EXPIRED'
  FROM donations d, donors donor, hospitals h
  WHERE bu.donation_id = d.donation_id AND d.donor_id = donor.donor_id AND bu.hospital_id = h.hospital_id
    AND ((h.hospital_name = 'SJSU Medical Center' AND bu.blood_group = 'A-')
      OR (h.hospital_name = 'Bay Area General Hospital' AND bu.blood_group = 'B-')
      OR (h.hospital_name = 'South Valley Hospital' AND bu.blood_group = 'A+'))
    AND bu.unit_code LIKE 'SCALE-A-%' AND d.notes LIKE 'SCALE-DEMO-A-%'
    AND donor.email LIKE 'scale-demo-%@example.invalid'
    AND bu.status = 'AVAILABLE' AND bu.expiry_date >= CURRENT_DATE
    AND (SELECT COUNT(*) FROM blood_units related WHERE related.donation_id = d.donation_id) = 1
    AND NOT EXISTS (SELECT 1 FROM user_request_units ru WHERE ru.unit_id = bu.unit_id)
    AND NOT EXISTS (SELECT 1 FROM user_blood_requests ur WHERE ur.unit_id = bu.unit_id)
    AND NOT EXISTS (SELECT 1 FROM transfusions t WHERE t.unit_id = bu.unit_id)
  RETURNING bu.donation_id
)
INSERT INTO low_stock_demo_changed_donations SELECT donation_id FROM changed;

UPDATE donations SET donation_date = CURRENT_DATE - 60
WHERE donation_id IN (SELECT donation_id FROM low_stock_demo_changed_donations);
COMMIT;
