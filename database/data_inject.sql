-- Sample inventory for the blood-bank project.
-- Adds 48 available and 3 expired whole-blood units, with one donor and
-- donation per unit. Existing units are never reset, replaced, or deleted.
-- Safe to run again: sample identifiers are stable and inserts skip existing rows.
-- The three sample hospitals from 02_seed.sql must already exist.
BEGIN;
SELECT pg_advisory_xact_lock(hashtext('blood_bank_data_inject'));

DO $$
BEGIN
  IF (SELECT count(*) FROM hospitals WHERE hospital_name IN
      ('SJSU Medical Center', 'Bay Area General Hospital', 'South Valley Hospital')) <> 3 THEN
    RAISE EXCEPTION 'Run 02_seed.sql first: the three sample hospitals are required';
  END IF;
END;
$$;

CREATE TEMP TABLE sample_inventory ON COMMIT DROP AS
WITH sample_hospitals(hospital_name, hospital_code, hospital_no) AS (
  VALUES ('SJSU Medical Center', 'SJ', 1),
         ('Bay Area General Hospital', 'SF', 2),
         ('South Valley Hospital', 'SC', 3)
), groups(blood_group, group_code, group_no) AS (
  VALUES ('O-', 'OM', 1), ('O+', 'OP', 2), ('A-', 'AM', 3), ('A+', 'AP', 4),
         ('B-', 'BM', 5), ('B+', 'BP', 6), ('AB-', 'ABM', 7), ('AB+', 'ABP', 8)
)
SELECT h.hospital_id, sh.hospital_code, sh.hospital_no,
       g.blood_group, g.group_no, v.variant,
       'inventory-demo-' || lower(sh.hospital_code) || '-' || lower(g.group_code) || '-' || v.variant || '@example.invalid' AS email,
       'INV-DEMO-' || sh.hospital_code || '-' || g.group_code || '-' || v.variant AS unit_code,
       CASE WHEN v.variant = 3 THEN CURRENT_DATE - 25 ELSE CURRENT_DATE - 12 END AS collection_date,
       CASE WHEN v.variant = 3 THEN CURRENT_DATE - 1
            WHEN v.variant = 1 THEN CURRENT_DATE + (1 + (g.group_no + sh.hospital_no) % 7)
            ELSE CURRENT_DATE + (14 + (g.group_no + sh.hospital_no) % 7) END AS expiry_date,
       CASE WHEN v.variant = 3 THEN 'EXPIRED' ELSE 'AVAILABLE' END AS unit_status
FROM sample_hospitals sh
JOIN hospitals h ON h.hospital_name = sh.hospital_name
CROSS JOIN groups g
CROSS JOIN generate_series(1, 3) AS v(variant)
WHERE v.variant <= 2 OR g.blood_group = 'O+';

-- Fail rather than attaching a unit to a conflicting donor record.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM sample_inventory s JOIN donors d ON d.email = s.email
             WHERE d.blood_group <> s.blood_group) THEN
    RAISE EXCEPTION 'A sample donor email exists with a different blood group';
  END IF;
END;
$$;

INSERT INTO donors (first_name, last_name, date_of_birth, email, blood_group)
SELECT 'Demo', 'Donor ' || hospital_code || '-' || group_no || '-' || variant,
       DATE '1990-01-01' - (hospital_no * 31 + group_no * 137 + variant * 13),
       email, blood_group
FROM sample_inventory
ON CONFLICT (email) DO NOTHING;

INSERT INTO donations (donor_id, hospital_id, donation_date, screening_status, notes)
SELECT d.donor_id, s.hospital_id, s.collection_date, 'APPROVED', 'INVENTORY-DEMO:' || s.unit_code
FROM sample_inventory s
JOIN donors d ON d.email = s.email
WHERE NOT EXISTS (
  SELECT 1 FROM donations existing
  WHERE existing.donor_id = d.donor_id AND existing.hospital_id = s.hospital_id
    AND existing.notes = 'INVENTORY-DEMO:' || s.unit_code
);

INSERT INTO blood_units (donation_id, hospital_id, unit_code, blood_group, component_type, collection_date, expiry_date, status)
SELECT donation.donation_id, s.hospital_id, s.unit_code, s.blood_group, 'WHOLE_BLOOD',
       s.collection_date, s.expiry_date, s.unit_status
FROM sample_inventory s
JOIN donors d ON d.email = s.email
JOIN donations donation ON donation.donor_id = d.donor_id AND donation.hospital_id = s.hospital_id
  AND donation.notes = 'INVENTORY-DEMO:' || s.unit_code
ON CONFLICT (unit_code) DO NOTHING;

COMMIT;
