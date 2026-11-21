-- Run in two psql sessions to demonstrate row-level locking.
BEGIN;
SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
SELECT unit_id, unit_code
FROM blood_units
WHERE status = 'AVAILABLE' AND blood_group = 'O-'
FOR UPDATE SKIP LOCKED;
UPDATE blood_units SET status = 'RESERVED' WHERE unit_id = 1;
-- COMMIT; or ROLLBACK;

-- Normal fulfillment transaction:
BEGIN;
SELECT fulfill_blood_request(1, 1);
COMMIT;

