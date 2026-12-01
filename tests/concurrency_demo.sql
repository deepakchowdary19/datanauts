-- Read-only locking demonstration. Run the SELECT in two psql sessions on a
-- disposable database. The second session waits until the first commits or rolls back.
BEGIN;
SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
SELECT unit_id, unit_code, status
FROM blood_units
WHERE status = 'AVAILABLE' AND expiry_date >= CURRENT_DATE
ORDER BY unit_id
LIMIT 1
FOR UPDATE;
-- Leave this transaction open while the second session runs its SELECT.
-- Finish with COMMIT or ROLLBACK; neither changes stock in this demo.
