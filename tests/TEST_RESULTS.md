# Automated test results

Recorded on 2026-12-06 using `./tests/run_tests.sh` against an isolated PostgreSQL 16 database and Node 22 API container initialized with the project SQL scripts. The run used the working tree, including the then-uncommitted appointment and demo-data changes, based on commit `4a9d8b6`.

| Test | Result | Evidence from the run |
|---|---|---|
| Database CRUD and constraints | PASS | Valid insert, update and delete; duplicate email, invalid blood group and missing hospital rejected |
| Availability and geography | PASS | Incompatible and expired units excluded; near and far results ordered correctly |
| Donor offer lifecycle | PASS | Pending offer visible until claimed |
| Report aggregation | PASS | Monthly counts are not multiplied by joins; zero-stock groups appear |
| Low-stock demo | PASS | Three sample hospital/group combinations appear below the default threshold with consistent expiry dates |
| Management scenarios | PASS | Completion, cancellation, screening, expiry, replacement, compatibility and rollback |
| Large synthetic dataset | PASS | Major-table sample counts and historical links verified |
| Concurrent completion | PASS | Concurrent blood and donation completions each produce exactly one issue or donation |
| Multi-unit portal | PASS | Concurrent reservations, insufficient stock, appointments, fulfillment, cancellation and donor offers |
| Donation appointments | PASS | Competing bookings, configured daily limit, cancellation, history and appointment gating |
| Expiry allocation | PASS | Earliest-expiry selection and rollback of an invalid reschedule |

The suite completed with exit code 0. These are functional SQL and API integration results. They do not measure query performance or replace browser UI testing. To reproduce the run, start Docker and execute `./tests/run_tests.sh` from the project root.
